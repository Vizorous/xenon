// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon state that outlives a browser window, one per Profile: spaces, the
// current space, favorites, Recently Archived, and the tab -> space / pin /
// favorite mapping. Every window of the profile shares it (Arc model: spaces
// belong to the profile, each window shows its own current space and holds
// its own tabs).
//
// Persistence: `<profile dir>/Xenon State`, JSON, written atomically and
// debounced by base::ImportantFileWriter on a BLOCK_SHUTDOWN sequence, read
// asynchronously on that same sequence at first use. Off-the-record and guest
// profiles get an in-memory state that is never written.
//
// Tab identity across restarts: every tab gets a Xenon id (uuid) that is
// stamped on each of its NavigationEntries and serialized by Chromium's own
// session code through a registered sessions::ExtendedInfoHandler
// ("xenon_tab_id"). Session restore and tab restore (Cmd+Shift+T) hand it
// back on the restored entries; the model looks it up in |tabs| here.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_

#import <Foundation/Foundation.h>

#include <string>

class Profile;

namespace content {
class WebContents;
}

NS_ASSUME_NONNULL_BEGIN

// Posted when spaces / favorites / archive change (object = the state), so
// every window of the profile rebuilds.
extern NSNotificationName const XNProfileStateDidChangeNotification;
// Posted once the file has been read (object = the state).
extern NSNotificationName const XNProfileStateDidLoadNotification;

@interface XNStoredSpace : NSObject
@property(nonatomic) NSInteger identifier;
@property(nonatomic, copy) NSString* name;
@property(nonatomic, copy) NSString* emoji;
@property(nonatomic) BOOL pinnedCollapsed;
@end

@interface XNStoredFavorite : NSObject
@property(nonatomic, copy) NSString* identifier;  // uuid.
@property(nonatomic, copy) NSString* url;
@property(nonatomic, copy) NSString* title;
@end

@interface XNStoredArchivedTab : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, copy, nullable) NSString* faviconURL;
@property(nonatomic, strong) NSDate* date;  // Last active.
@end

// What Xenon knows about one tab (keyed by its Xenon id).
@interface XNStoredTab : NSObject
@property(nonatomic) NSInteger spaceID;
@property(nonatomic) BOOL pinned;
@property(nonatomic, copy, nullable) NSString* favoriteID;
// Last known page and position in its space (pinned fallback reopen).
@property(nonatomic, copy, nullable) NSString* url;
@property(nonatomic, copy, nullable) NSString* title;
@property(nonatomic) NSInteger order;
@property(nonatomic, strong) NSDate* seen;
@end

@interface XNProfileState : NSObject
// The profile's state (created on first use; starts reading the file).
+ (XNProfileState*)stateForProfile:(Profile*)profile;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, readonly) BOOL loaded;
@property(nonatomic, readonly) BOOL persistent;

// Always at least one space.
@property(nonatomic, readonly) NSArray<XNStoredSpace*>* spaces;
- (nullable XNStoredSpace*)spaceWithID:(NSInteger)identifier;
- (XNStoredSpace*)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji;
// Last current space of any window (the start space after a restart).
@property(nonatomic) NSInteger currentSpaceID;

@property(nonatomic, readonly) NSMutableArray<XNStoredFavorite*>* favorites;
- (nullable XNStoredFavorite*)favoriteWithID:(NSString*)identifier;
// Newest first, capped at 50.
@property(nonatomic, readonly) NSMutableArray<XNStoredArchivedTab*>* archive;
// Xenon tab id -> record.
@property(nonatomic, readonly) NSMutableDictionary<NSString*, XNStoredTab*>* tabs;

// Set once per profile per run when the first window has reopened pinned
// tabs that session restore did not bring back.
@property(nonatomic) BOOL startupReopenDone;

// Structural change (spaces, favorites, archive): saves and posts
// XNProfileStateDidChangeNotification.
- (void)changed;
// Saves (debounced), no notification (tab records, current space).
- (void)setNeedsSave;
// Writes a pending save now (window closing).
- (void)flush;
// Back to one empty "Home" space, no favorites / archive / tab records.
- (void)resetForTesting;
@end

namespace xenon {

// Registers the session "xenon_tab_id" handler (once) and starts loading the
// profile's state. Called as early as possible: before session restore
// creates the first window's tabs.
void PrepareProfileState(Profile* profile);

// The Xenon id stamped on |contents|' navigation entries ("" when none).
std::string GetStampedTabID(content::WebContents* contents);
// Stamps |id| on every entry of |contents| that does not carry it yet and
// tells the session service about the changed entries.
void StampTabID(content::WebContents* contents, const std::string& id);
// A new random id.
std::string NewTabID();

}  // namespace xenon

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PROFILE_STATE_H_
