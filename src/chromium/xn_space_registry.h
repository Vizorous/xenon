// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The Spaces of this user data dir. A Space is a Chromium profile: its own
// cookies, storage, logins, history, passwords and extensions. The list
// (order, name, emoji, background, pattern, glass, blur, pinned-collapsed and
// the profile directory behind each Space) belongs to no profile, so it lives
// in local state (`xenon.spaces`, a JSON string):
//
//   {"version": 1, "next_id": N,
//    "spaces": [{"id", "name", "emoji", "profile", "bg_points",
//                "bg_pattern", "bg_pattern_opacity", "bg_seed", "glass_level",
//                "panel_blur", "pinned_collapsed"}, ...],
//    "profiles": {"<profile dir>": {"name", "emoji"}, ...}}
//
// "profiles" (optional, Settings > Profiles) holds a profile's own display
// name and emoji once set (renamed, or added from the Profiles pane);
// without one a profile is shown under its first Space's name.
//
// Each profile's own `Xenon State` (xn_profile_state.h) holds that Space's
// tabs, pins, folders, favorites and archive, bound to the registry id.
//
// - A normal profile that opens a Xenon window and is not a Space yet becomes
//   one (appended; the existing "Default" profile is the first Space of an
//   upgraded user data dir).
// - New Space: a new profile directory (ProfileManager's next "Profile N"),
//   created on first use, named after the Space in the profile list.
// - Delete Space: the entry goes, then the profile is scheduled for deletion
//   (ProfileManager deletes its directory: cookies and data are gone). The
//   last Space is never deleted.
// - Migration: a profile whose state still had several spaces is split when
//   its state is read (see xn_profile_state.h); the split-off spaces are
//   added after their old profile's Space here, then the profile state's
//   marker is cleared once local state is committed.
// Incognito / guest windows have no registry Space (one fixed private space).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SPACE_REGISTRY_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SPACE_REGISTRY_H_

#import <AppKit/AppKit.h>

#include "base/files/file_path.h"

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"

class Profile;

NS_ASSUME_NONNULL_BEGIN

// Posted when Spaces are added, removed, reordered or changed (name, emoji,
// background...). object = the registry.
extern NSNotificationName const XNSpaceRegistryDidChangeNotification;

@interface XNSpaceRegistry : NSObject
// Created on first use (reads local state; installs the profile state load
// hook). Nil before local state exists.
+ (nullable XNSpaceRegistry*)shared;
- (instancetype)init NS_UNAVAILABLE;

// In order. Never empty once a normal window has opened.
@property(nonatomic, readonly) NSArray<XNStoredSpace*>* spaces;
- (nullable XNStoredSpace*)spaceWithID:(NSInteger)identifier;
- (nullable XNStoredSpace*)spaceForProfileDir:(nullable NSString*)dir;
// |profile|'s Space; a normal profile that is not one yet is registered
// (appended, provisional until its state is read). Nil for incognito /
// guest / system profiles.
- (nullable XNStoredSpace*)spaceForProfile:(Profile*)profile;
// A new Space backed by a new profile directory (created by the first window
// that needs it, see -loadProfileForSpace:completion:). Appended.
- (XNStoredSpace*)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji;
// Removes the Space and schedules its profile (and all its data) for
// deletion. Never the last Space. Windows react to the change notification
// (they leave and close the Space's browser windows) before the profile is
// deleted.
- (BOOL)removeSpace:(NSInteger)identifier;
// Saves and posts XNSpaceRegistryDidChangeNotification.
- (void)changed;
// Saves only (pinned-collapsed: the sidebar animates it itself).
- (void)setNeedsSave;

// The profile directory of |space|.
- (base::FilePath)profilePathForSpace:(XNStoredSpace*)space;
// The loaded profile of |space|, or nullptr.
- (nullable Profile*)loadedProfileForSpace:(XNStoredSpace*)space;
// Loads (creating it when needed) |space|'s profile, then calls |completion|
// on the UI thread (nullptr when it could not be loaded). The profile list
// shows it under the Space's name.
- (void)loadProfileForSpace:(XNStoredSpace*)space
                 completion:(void (^)(Profile* _Nullable profile))completion;

// Profiles (Settings > Profiles). Profile directories in Space order, each
// once.
@property(nonatomic, readonly) NSArray<NSString*>* profileDirs;
// The Spaces backed by profile |dir| (phase 1: one).
- (NSArray<XNStoredSpace*>*)spacesForProfileDir:(NSString*)dir;
// |dir|'s own display name, else its first Space's name.
- (nullable NSString*)displayNameForProfileDir:(NSString*)dir;
// |dir|'s own emoji (nil: none set).
- (nullable NSString*)emojiForProfileDir:(NSString*)dir;
// Sets |dir|'s display name and emoji (nil / blank: unchanged), saves, names
// the profile in Chromium's profile list and posts the change notification.
- (void)setDisplayName:(nullable NSString*)name
                 emoji:(nullable NSString*)emoji
         forProfileDir:(NSString*)dir;

// Self-test: profile directories scheduled for deletion by -removeSpace:.
@property(nonatomic, readonly) NSArray<NSString*>* deletedProfileDirs;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SPACE_REGISTRY_H_
