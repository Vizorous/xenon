// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Everything Xenon keeps for a profile, in Xenon's own file: spaces, folders,
// favorites, pinned and unpinned tabs (with their order), the current space
// and Recently Archived. One per Profile, shared by all its windows. Chromium
// bookmarks, Chromium pinned tabs and Chromium session restore are not used:
// normal windows are not recorded by Chromium's session service at all
// (xenon::OwnsNormalWindowSessions()), this file is the only source.
//
// Items (favorites and tabs) carry only what an unloaded sidebar row needs:
// URL, title, favicon (URL + a small PNG), space, folder, pin, order (array
// order) and the last time they were active (auto-archive). No back / forward
// history. At launch they are rows without a WebContents; a WebContents is
// created only when one is clicked, and it keeps its item current while it
// navigates (see XNChromiumBrowserModel).
//
// Windows (Arc model): spaces, folders and favorites belong to the profile and
// show in every window. Each tab item belongs to one window at runtime
// (|owner|, never saved). At launch every saved tab is unowned and the first
// window adopts them all; later windows start empty. A window closed by the
// user drops its tabs unless it is the profile's last window (then they stay
// unowned and the next window adopts them); quitting keeps everything.
//
// Spaces are profiles (see xn_space_registry.h): a persistent state holds
// the spaces its profile backs (one, or several when Spaces share the
// profile), bound to the registry's ids (|boundSpaceIDs|). Every item,
// favorite, folder and archived tab carries its space's id, so the windows
// of the profile (one per Space in a Xenon window) each list their own
// space's records. A bound file is marked ("bound": true) and is never
// split; a space it holds that the registry no longer lists for this
// profile (deleted while the profile was not loaded) is dropped with its
// records when the state is bound.
// A file written before that (several spaces in one profile, not marked)
// is split when it is read: the first space stays, every other one
// is written as the seed `Xenon State` of a new profile directory (its tab
// items, pins, folders, favorites and archive; never cookies), listed in
// |migratedSpaces| until the registry has saved them, and the original file
// is copied to `Xenon State.pre-spaces-backup` first.
//
// Persistence: `<profile dir>/Xenon State`, JSON (schema version 2), written
// atomically and debounced by base::ImportantFileWriter on a BLOCK_SHUTDOWN
// sequence, read asynchronously at first use. Version 1 files (spaces,
// favorites, archive, and tab records tied to Chromium's session) are
// migrated: spaces, favorites, archive and pinned tabs are kept; unpinned tab
// records are dropped. Off-the-record and guest profiles get an in-memory
// state that is never written.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_

#import <AppKit/AppKit.h>

#include <string>

#include "base/files/file_path.h"
#include "base/values.h"

class Profile;

NS_ASSUME_NONNULL_BEGIN

// Posted when spaces / favorites / archive / tab ownership change (object =
// the state), so every window of the profile rebuilds.
extern NSNotificationName const XNProfileStateDidChangeNotification;
// Posted once the file has been read (object = the state).
extern NSNotificationName const XNProfileStateDidLoadNotification;

@interface XNStoredSpace : NSObject
@property(nonatomic) NSInteger identifier;
@property(nonatomic, copy) NSString* name;
@property(nonatomic, copy) NSString* emoji;
// Window background: 0...3 "#RRGGBB" strings, XNSpacePattern id, strength.
@property(nonatomic, copy) NSArray<NSString*>* backgroundHexes;
@property(nonatomic, copy) NSString* patternID;
@property(nonatomic) CGFloat patternOpacity;
// "bg_seed": the generated pattern's seed; 0 (missing) = the old tiled look.
@property(nonatomic) uint32_t backgroundSeed;
@property(nonatomic) CGFloat glassLevel;      // 0...1, default 0.75.
@property(nonatomic) CGFloat panelBlur;       // 0...1, default 0.75.
@property(nonatomic) BOOL pinnedCollapsed;
// Registry only (xn_space_registry.h): the profile directory (base name in
// the user data dir) that backs the space. Nil inside a profile's state.
@property(nonatomic, copy, nullable) NSString* profileDir;
// Registry only, never saved: registered before its profile's state was read
// (name / emoji / background are taken from the state once it is).
@property(nonatomic) BOOL provisional;
@end

// A folder of favorites (spaceID 0) or of a space's pinned tabs. Saved and
// loaded; no UI yet. Items point at it with |folderID|.
@interface XNStoredFolder : NSObject
@property(nonatomic, copy) NSString* identifier;  // uuid.
@property(nonatomic, copy) NSString* name;
@property(nonatomic) NSInteger spaceID;  // 0 = the favorites area.
@property(nonatomic, copy, nullable) NSString* parentID;  // Nested folders.
@property(nonatomic) BOOL collapsed;
@end

// A favorite, pinned tab or unpinned tab.
@interface XNStoredItem : NSObject
@property(nonatomic, copy) NSString* identifier;  // uuid.
@property(nonatomic, copy) NSString* url;  // XNNewTabURL for the New Tab page.
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy, nullable) NSString* faviconURL;
// A small PNG (32px) of the favicon, so unloaded rows show the real icon.
@property(nonatomic, copy, nullable) NSData* faviconPNG;
// |faviconPNG| decoded (cached; not saved).
@property(nonatomic, readonly, nullable) NSImage* faviconImage;
@property(nonatomic) NSInteger spaceID;               // A favorite's owner too.
@property(nonatomic, copy, nullable) NSString* folderID;
@property(nonatomic) BOOL pinned;                     // Tabs only.
@property(nonatomic, strong) NSDate* lastActive;
// Runtime only, never saved: the window model listing this tab (nil =
// unowned: adopted by the next window) and whether it is that window's
// active tab (saved with "now" as its last-active time).
@property(nonatomic, weak, nullable) id owner;
@property(nonatomic) BOOL active;
@end

@interface XNStoredArchivedTab : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, copy, nullable) NSString* faviconURL;
@property(nonatomic, copy, nullable) NSData* faviconPNG;
@property(nonatomic, strong) NSDate* date;  // Last active.
// The space it was archived from (0 = unknown: kept when a space is deleted).
@property(nonatomic) NSInteger spaceID;
@end

@class XNProfileState;
typedef void (^XNProfileStateLoadHook)(XNProfileState* state);

@interface XNProfileState : NSObject
// The profile's state (created on first use; starts reading the file).
+ (XNProfileState*)stateForProfile:(Profile*)profile;
// The state of |profile| if it was created already (no file read started).
+ (nullable XNProfileState*)existingStateForProfile:(Profile*)profile;
- (instancetype)init NS_UNAVAILABLE;
// Called on the UI thread right after a persistent state's file was read
// (and split), before XNProfileStateDidLoadNotification. The space registry
// binds the state to its space there.
+ (void)setLoadHook:(nullable XNProfileStateLoadHook)hook;

@property(nonatomic, readonly) BOOL loaded;
@property(nonatomic, readonly) BOOL persistent;
// The profile directory's base name (nil for an in-memory state).
@property(nonatomic, readonly, copy, nullable) NSString* profileDir;
// The registry ids of the Spaces this profile backs, in registry order
// (empty = not bound: private windows). Setting it rebinds the state:
// - a space whose id is listed stays;
// - not bound before (the in-memory default, a 1:1 or pre-spaces file): the
//   first unlisted space takes the first listed id that has no space yet
//   (with all its records: the 1:1 binding), records of any other unknown
//   space go to the first listed Space;
// - bound before (a marked file, or bound in this run) and at least one
//   space still listed: an unlisted space was removed from this profile, so
//   it goes with its tabs, favorites, folders and archived tabs (their ids
//   land in |removedItemIDs|; windows close their pages);
// - a listed id without a space gets an empty one.
// The current space falls back to the first listed id.
@property(nonatomic, copy) NSArray<NSNumber*>* boundSpaceIDs;
// The first of |boundSpaceIDs| (0 = not bound). Setting it binds that one
// Space (= @[id]).
@property(nonatomic) NSInteger boundSpaceID;
// Spaces split off this profile's file (see the top of this file), with
// |profileDir| set, until -clearMigratedSpaces (the registry saved them).
@property(nonatomic, readonly) NSArray<XNStoredSpace*>* migratedSpaces;
- (void)clearMigratedSpaces;
// Space |spaceID|'s records (its space, tabs, pins, folders, favorites and
// archived tabs; never cookies) written as the seed `Xenon State` of profile
// directory |dir| (next to this profile's; created when missing, an existing
// state file is never overwritten), then |completion| on the UI thread (NO:
// not written). This state keeps the records until it is rebound without
// the space. Moving a Space to a new profile (xn_space_registry.h).
- (void)writeSeedOfSpace:(NSInteger)spaceID
            toProfileDir:(NSString*)dir
              completion:(void (^)(BOOL written))completion;

// Always at least one space.
@property(nonatomic, readonly) NSArray<XNStoredSpace*>* spaces;
- (nullable XNStoredSpace*)spaceWithID:(NSInteger)identifier;
- (XNStoredSpace*)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji;
// Deletes |spaceID| from the profile: the space, its favorites, its tab items
// (pinned and not) and the archived tabs from it. Never the last space. The
// ids of every removed tab / favorite item are in |removedItemIDs| so that any
// window still showing a page for one closes it. Current space moves to the
// previous (else next) one if it was this one. Saves and notifies.
- (BOOL)removeSpace:(NSInteger)spaceID;
@property(nonatomic, readonly) NSSet<NSString*>* removedItemIDs;
// Last current space of any window (the start space after a restart).
@property(nonatomic) NSInteger currentSpaceID;

@property(nonatomic, readonly) NSMutableArray<XNStoredFolder*>* folders;
- (nullable XNStoredFolder*)folderWithID:(nullable NSString*)identifier;
// Favorites of every space, in tile order; an item's spaceID is the space that owns it (its list is those, in this order).
@property(nonatomic, readonly) NSMutableArray<XNStoredItem*>* favorites;
- (nullable XNStoredItem*)favoriteWithID:(nullable NSString*)identifier;
// Pinned and unpinned tabs of every space and window. A window lists the
// ones it owns, per space, pinned first, in this array's order.
@property(nonatomic, readonly) NSMutableArray<XNStoredItem*>* tabs;
- (nullable XNStoredItem*)tabWithID:(nullable NSString*)identifier;
// Newest first, capped at 50.
@property(nonatomic, readonly) NSMutableArray<XNStoredArchivedTab*>* archive;

// The window models of this profile that are alive (weak).
@property(nonatomic, readonly) NSHashTable* windowModels;

// Structural change (spaces, favorites, archive, ownership): saves and posts
// XNProfileStateDidChangeNotification.
- (void)changed;
// Saves (debounced), no notification (tab items, current space).
- (void)setNeedsSave;
// Writes a pending save now (window closing).
- (void)flush;
// Back to one empty "Home" space, no folders / favorites / tabs / archive.
- (void)resetForTesting;
// The JSON that would be written now.
- (NSString*)serializedForTesting;
// Replaces everything with |json| as if it had been read from the file
// (migration test). Items from the data are unowned. Never splits: extra
// spaces of |json| stay in memory (nothing is written for them).
- (void)loadSerializedForTesting:(NSString*)json;
@end

namespace xenon {

// Starts loading the profile's state as early as possible (the layout hook,
// before the window's first tab).
void PrepareProfileState(Profile* profile);

// A new random id.
std::string NewItemID();

// A registry / state space record as JSON and back ("profile" carries
// |profileDir| when set). Nil for a dict without a positive id.
base::DictValue SpaceToDict(XNStoredSpace* space);
XNStoredSpace* _Nullable SpaceFromDict(const base::DictValue& dict);

// Test: reads |path| exactly like the profile's own load does. An unparsable
// file is first copied to `Xenon State.corrupt-<timestamp>` next to it (the
// newest three are kept) so the next save does not destroy it.
std::string ReadStateFileForTesting(const base::FilePath& path);

}  // namespace xenon

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_
