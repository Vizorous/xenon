// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Everything Xenon keeps for a profile, in Xenon's own file: its space,
// folders, favorites, pinned and unpinned tabs (with their order) and
// Recently Archived. One per Profile, shared by all its windows. Chromium
// bookmarks, Chromium pinned tabs and Chromium session restore are not used:
// normal windows are not recorded by Chromium's session service at all
// (xenon::OwnsNormalWindowSessions()), this file is the only source.
//
// Items (favorites and tabs) carry only what an unloaded sidebar row needs:
// URL, title, favicon (URL + a small PNG), folder, pin, order (array order)
// and the last time they were active (auto-archive). No back / forward
// history. At launch they are rows without a WebContents; a WebContents is
// created only when one is clicked, and it keeps its item current while it
// navigates (see XNChromiumBrowserModel).
//
// Windows (Arc model): the space, folders and favorites belong to the profile
// and show in every window. Each tab item belongs to one window at runtime
// (|owner|, never saved). At launch every saved tab is unowned and the first
// window adopts them all; later windows start empty. A window closed by the
// user drops its tabs unless it is the profile's last window (then they stay
// unowned and the next window adopts them); quitting keeps everything.
//
// Spaces are profiles (xn_space_registry.h): a persistent state is its
// profile's one Space, bound to that Space's registry id when the state is
// made. Files written before (version < 4) may hold several spaces: the
// bound one stays, records of any other space are dropped (the registry moved
// those Spaces to their own profiles before any state was read, see
// xenon::SplitSharedProfileStates), and an unmarked file's only space takes
// the bound id. Records still name their space on disk (a version 4 reader
// keeps only its own space's records); in memory everything is the one space.
//
// Persistence: `<profile dir>/Xenon State`, JSON (schema version 4), written
// atomically and debounced by base::ImportantFileWriter on one BLOCK_SHUTDOWN
// sequence shared by every profile (so the registry's migration runs before
// any read), read asynchronously at first use. Version 1 files (spaces,
// favorites, archive, and tab records tied to Chromium's session) are
// migrated: spaces, favorites, archive and pinned tabs are kept; unpinned tab
// records are dropped. Off-the-record and guest profiles get an in-memory
// state that is never written.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_

#import <AppKit/AppKit.h>

#include <string>
#include <vector>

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

// A folder of favorites or of pinned tabs. Saved and loaded; no UI yet.
// Items point at it with |folderID|.
@interface XNStoredFolder : NSObject
@property(nonatomic, copy) NSString* identifier;  // uuid.
@property(nonatomic, copy) NSString* name;
@property(nonatomic) BOOL inFavorites;  // Else among the pinned tabs.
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
@end

@class XNProfileState;
typedef void (^XNProfileStateLoadHook)(XNProfileState* state);

@interface XNProfileState : NSObject
// The profile's state (created on first use; starts reading the file).
+ (XNProfileState*)stateForProfile:(Profile*)profile;
// The state of |profile| if it was created already (no file read started).
+ (nullable XNProfileState*)existingStateForProfile:(Profile*)profile;
- (instancetype)init NS_UNAVAILABLE;
// Called on the UI thread right after a persistent state's file was read,
// before XNProfileStateDidLoadNotification. The space registry takes a new
// Space's look from it there.
+ (void)setLoadHook:(nullable XNProfileStateLoadHook)hook;

@property(nonatomic, readonly) BOOL loaded;
@property(nonatomic, readonly) BOOL persistent;
// The profile directory's base name (nil for an in-memory state).
@property(nonatomic, readonly, copy, nullable) NSString* profileDir;
// The profile's one space. Persistent states carry their registry id (0
// when there is no registry); private ones are "Private" / "Guest".
@property(nonatomic, readonly) XNStoredSpace* space;

@property(nonatomic, readonly) NSMutableArray<XNStoredFolder*>* folders;
- (nullable XNStoredFolder*)folderWithID:(nullable NSString*)identifier;
// Favorites, in tile order.
@property(nonatomic, readonly) NSMutableArray<XNStoredItem*>* favorites;
- (nullable XNStoredItem*)favoriteWithID:(nullable NSString*)identifier;
// Pinned and unpinned tabs of every window. A window lists the ones it owns,
// pinned first, in this array's order.
@property(nonatomic, readonly) NSMutableArray<XNStoredItem*>* tabs;
- (nullable XNStoredItem*)tabWithID:(nullable NSString*)identifier;
// Newest first, capped at 50.
@property(nonatomic, readonly) NSMutableArray<XNStoredArchivedTab*>* archive;

// The window models of this profile that are alive (weak).
@property(nonatomic, readonly) NSHashTable* windowModels;

// Structural change (space, favorites, archive, ownership): saves and posts
// XNProfileStateDidChangeNotification.
- (void)changed;
// Saves (debounced), no notification (tab items).
- (void)setNeedsSave;
// Writes a pending save now (window closing).
- (void)flush;
// Back to an empty space (same id and look), no folders / favorites / tabs /
// archive.
- (void)resetForTesting;
// The JSON that would be written now.
- (NSString*)serializedForTesting;
// Replaces everything with |json| as if it had been read from the file
// (migration test). Items from the data are unowned.
- (void)loadSerializedForTesting:(NSString*)json;
@end

namespace xenon {

// Starts loading the profile's state as early as possible (the layout hook,
// before the window's first tab).
void PrepareProfileState(Profile* profile);

// Makes Google the default search engine of |profile| when nobody chose one
// (no user-selected default, not managed by policy or an extension): Helium's
// own fallback is DuckDuckGo. Runs once the profile's search engines are
// loaded; a later choice in Settings sticks (it is a user value).
// xn_chromium_profiles.mm.
void EnsureGoogleDefaultSearch(Profile* profile);

// A new random id.
std::string NewItemID();

// One Space of a profile that backed several (phase F) moving to its own
// profile directory: its records are copied out of |from|'s `Xenon State`.
struct StateSplit {
  base::FilePath from;
  base::FilePath to;
  int space_id = 0;
};
// Writes each split's seed `Xenon State` (that space, its tabs, pins,
// folders, favorites and archived tabs; never cookies) into |to|, unless
// |to| has a state already, first thing on the state sequence: before any
// profile's state is read or written. The source keeps the records until its
// own state drops them.
void SplitSharedProfileStates(std::vector<StateSplit> splits);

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
