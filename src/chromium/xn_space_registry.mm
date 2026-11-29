// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"

#include <algorithm>
#include <optional>
#include <string>

#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/delete_profile_helper.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_metrics.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "components/prefs/pref_service.h"

NSNotificationName const XNSpaceRegistryDidChangeNotification =
    @"XNSpaceRegistryDidChangeNotification";

namespace {

constexpr int kRegistryVersion = 1;

std::string Str(NSString* s) {
  return s ? base::SysNSStringToUTF8(s) : std::string();
}

NSString* DirOf(Profile* profile) {
  return base::SysUTF8ToNSString(profile->GetPath().BaseName().AsUTF8Unsafe());
}

// The profile list (chrome://settings/manageProfile, Pathfinder) shows a
// Space's profile under the Space's name.
void NameProfile(const base::FilePath& path, NSString* name) {
  ProfileManager* pm = g_browser_process->profile_manager();
  ProfileAttributesEntry* entry =
      pm ? pm->GetProfileAttributesStorage().GetProfileAttributesWithPath(path)
         : nullptr;
  std::u16string wanted = base::SysNSStringToUTF16(name);
  if (entry && !wanted.empty() && entry->GetLocalProfileName() != wanted) {
    entry->SetLocalProfileName(wanted, /*is_default_name=*/false);
  }
}

}  // namespace

@implementation XNSpaceRegistry {
  NSMutableArray<XNStoredSpace*>* _spaces;
  NSInteger _nextID;
  NSMutableArray<NSString*>* _deletedProfileDirs;
  // Profile dir -> {"name", "emoji"} (see the header).
  NSMutableDictionary<NSString*, NSDictionary<NSString*, NSString*>*>* _profileInfo;
  // Space ids, most recently shown first ("recent").
  NSMutableArray<NSNumber*>* _recent;
}

+ (XNSpaceRegistry*)shared {
  static XNSpaceRegistry* shared = nil;
  if (!shared) {
    if (!g_browser_process || !g_browser_process->local_state() ||
        !g_browser_process->profile_manager()) {
      return nil;
    }
    shared = [[XNSpaceRegistry alloc] initFromLocalState];
    __weak XNSpaceRegistry* weak = shared;
    [XNProfileState setLoadHook:^(XNProfileState* state) {
      [weak profileStateLoaded:state];
    }];
  }
  return shared;
}

- (instancetype)initFromLocalState {
  if ((self = [super init])) {
    _spaces = [NSMutableArray array];
    _deletedProfileDirs = [NSMutableArray array];
    _profileInfo = [NSMutableDictionary dictionary];
    _recent = [NSMutableArray array];
    const std::string json =
        g_browser_process->local_state()->GetString(xenon::xprefs::kSpaces);
    std::optional<base::DictValue> root =
        json.empty() ? std::nullopt
                     : base::JSONReader::ReadDict(json, base::JSON_PARSE_RFC);
    if (root) {
      if (const base::ListValue* list = root->FindList("spaces")) {
        for (const base::Value& v : *list) {
          const base::DictValue* d = v.GetIfDict();
          XNStoredSpace* space = d ? xenon::SpaceFromDict(*d) : nil;
          // Several Spaces may name the same profile (shared profiles).
          if (!space.profileDir.length || [self spaceWithID:space.identifier]) {
            continue;
          }
          [_spaces addObject:space];
          _nextID = std::max(_nextID, space.identifier);
        }
      }
      _nextID = std::max<NSInteger>(_nextID, root->FindInt("next_id").value_or(0));
      if (const base::DictValue* profiles = root->FindDict("profiles")) {
        for (const auto [dir, value] : *profiles) {
          const base::DictValue* d = value.GetIfDict();
          if (!d || ![self spaceForProfileDir:base::SysUTF8ToNSString(dir)]) {
            continue;
          }
          NSMutableDictionary* info = [NSMutableDictionary dictionary];
          if (const std::string* name = d->FindString("name"); name && !name->empty()) {
            info[@"name"] = base::SysUTF8ToNSString(*name);
          }
          if (const std::string* emoji = d->FindString("emoji"); emoji && !emoji->empty()) {
            info[@"emoji"] = base::SysUTF8ToNSString(*emoji);
          }
          if (info.count) {
            _profileInfo[base::SysUTF8ToNSString(dir)] = info;
          }
        }
      }
      if (const base::ListValue* recent = root->FindList("recent")) {
        for (const base::Value& v : *recent) {
          std::optional<int> sid = v.GetIfInt();
          if (sid && [self spaceWithID:*sid] && ![_recent containsObject:@(*sid)]) {
            [_recent addObject:@(*sid)];
          }
        }
      }
    }
  }
  return self;
}

- (NSArray<XNStoredSpace*>*)spaces {
  return _spaces;
}

- (NSArray<NSString*>*)deletedProfileDirs {
  return _deletedProfileDirs;
}

- (XNStoredSpace*)spaceWithID:(NSInteger)identifier {
  for (XNStoredSpace* space in _spaces) {
    if (space.identifier == identifier) {
      return space;
    }
  }
  return nil;
}

- (XNStoredSpace*)spaceForProfileDir:(NSString*)dir {
  NSArray<XNStoredSpace*>* spaces = [self spacesForProfileDir:dir];
  if (spaces.count < 2) {
    return spaces.firstObject;
  }
  for (NSNumber* sid in _recent) {
    for (XNStoredSpace* space in spaces) {
      if (space.identifier == sid.integerValue) {
        return space;
      }
    }
  }
  return spaces.firstObject;
}

- (BOOL)space:(NSInteger)identifier isBackedByProfile:(Profile*)profile {
  XNStoredSpace* space = [self spaceWithID:identifier];
  return space && profile && !profile->IsOffTheRecord() &&
         [space.profileDir isEqualToString:DirOf(profile)];
}

- (NSString*)profileDirForSpaceID:(NSInteger)identifier {
  return [self spaceWithID:identifier].profileDir;
}

- (NSArray<NSNumber*>*)recentSpaceIDs {
  return [_recent copy];
}

- (void)noteSpaceShown:(NSInteger)identifier {
  if (![self spaceWithID:identifier] ||
      (_recent.count && _recent.firstObject.integerValue == identifier)) {
    return;
  }
  [_recent removeObject:@(identifier)];
  [_recent insertObject:@(identifier) atIndex:0];
  [self setNeedsSave];
}

- (void)bindState:(XNProfileState*)state {
  if (!state.persistent || !state.profileDir.length) {
    return;
  }
  NSArray<NSNumber*>* ids = [self spaceIDsForProfileDir:state.profileDir];
  if (!ids.count || [ids isEqualToArray:state.boundSpaceIDs]) {
    return;  // No Space (the profile is being deleted), or bound already.
  }
  state.boundSpaceIDs = ids;
}

// Every loaded profile's state follows its Spaces (added, removed, moved).
- (void)bindLoadedStates {
  ProfileManager* pm = g_browser_process->profile_manager();
  if (!pm) {
    return;
  }
  for (NSString* dir in self.profileDirs) {
    Profile* profile = pm->GetProfileByPath(
        pm->user_data_dir().Append(base::FilePath::FromUTF8Unsafe(Str(dir))));
    if (XNProfileState* state =
            profile ? [XNProfileState existingStateForProfile:profile] : nil) {
      [self bindState:state];
    }
  }
}

- (XNStoredSpace*)spaceForProfile:(Profile*)profile {
  if (!profile || profile->IsOffTheRecord() || profile->IsGuestSession() ||
      profile->IsSystemProfile()) {
    return nil;
  }
  NSString* dir = DirOf(profile);
  if (XNStoredSpace* space = [self spaceForProfileDir:dir]) {
    return space;
  }
  XNStoredSpace* space = [self registerProfileDir:dir];
  XNProfileState* state = [XNProfileState existingStateForProfile:profile];
  if (state.loaded) {
    [self profileStateLoaded:state];
  } else {
    [self changed];
  }
  return space;
}

// A profile that is not a Space yet (the existing "Default" of an upgraded
// user data dir, a profile created elsewhere) becomes one, appended. Its
// name, emoji and background come from its state once that is read.
- (XNStoredSpace*)registerProfileDir:(NSString*)dir {
  XNStoredSpace* space = [[XNStoredSpace alloc] init];
  space.identifier = ++_nextID;
  space.profileDir = dir;
  space.name = _spaces.count ? @"Space" : @"Home";
  space.emoji = _spaces.count ? @"✨" : @"🏠";
  space.provisional = YES;
  [_spaces addObject:space];
  return space;
}

- (void)adoptStateLook:(XNProfileState*)state into:(XNStoredSpace*)space {
  XNStoredSpace* own = state.spaces.firstObject;
  if (own) {
    space.name = own.name;
    space.emoji = own.emoji;
    space.backgroundHexes = own.backgroundHexes;
    space.patternID = own.patternID;
    space.patternOpacity = own.patternOpacity;
    space.backgroundSeed = own.backgroundSeed;
    space.glassLevel = own.glassLevel;
    space.panelBlur = own.panelBlur;
    space.pinnedCollapsed = own.pinnedCollapsed;
  }
  space.provisional = NO;
}

// A persistent profile state was read (and split, if it held several
// spaces): its Space takes the look of a provisional entry, the split-off
// spaces are registered right after it, and the state is bound to its id.
- (void)profileStateLoaded:(XNProfileState*)state {
  if (!state.profileDir.length) {
    return;
  }
  // Profiles become Spaces when a normal window opens for them
  // (-spaceForProfile:, which then calls this if the state was read first).
  // A provisional Space is the only one of its profile.
  NSArray<XNStoredSpace*>* backed = [self spacesForProfileDir:state.profileDir];
  XNStoredSpace* own = backed.firstObject;
  if (!own) {
    return;
  }
  if (own.provisional) {
    [self adoptStateLook:state into:own];
  }
  NSArray<XNStoredSpace*>* migrated = [state.migratedSpaces copy];
  NSUInteger at = [_spaces indexOfObjectIdenticalTo:backed.lastObject] + 1;
  for (XNStoredSpace* record in migrated) {
    if ([self spaceForProfileDir:record.profileDir]) {
      continue;  // Registered by an earlier run.
    }
    XNStoredSpace* space = xenon::SpaceFromDict(xenon::SpaceToDict(record));
    if ([self spaceWithID:space.identifier] || space.identifier <= 0) {
      space.identifier = _nextID + 1;
    }
    _nextID = std::max(_nextID, space.identifier);
    [_spaces insertObject:space atIndex:std::min(at, (NSUInteger)_spaces.count)];
    ++at;
  }
  [self bindState:state];
  [self changed];
  if (migrated.count) {
    // The split-off spaces are in local state for good once it is written;
    // only then does the profile's marker go.
    __weak XNProfileState* weakState = state;
    g_browser_process->local_state()->CommitPendingWrite(base::BindOnce(^{
      [weakState clearMigratedSpaces];
    }));
  }
}

- (XNStoredSpace*)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji {
  return [self addSpaceNamed:name emoji:emoji profileDir:nil];
}

- (XNStoredSpace*)addSpaceNamed:(NSString*)name
                          emoji:(NSString*)emoji
                     profileDir:(NSString*)dir {
  ProfileManager* pm = g_browser_process->profile_manager();
  XNStoredSpace* space = [[XNStoredSpace alloc] init];
  space.identifier = ++_nextID;
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  space.name = trimmed.length ? trimmed : @"Space";
  space.emoji = emoji.length ? emoji : @"✨";
  if (dir.length && [self spacesForProfileDir:dir].count) {
    space.profileDir = dir;  // Shares that profile (its loaded state is bound in -changed).
  } else {
    base::FilePath path = pm->GenerateNextProfileDirectoryPath();
    space.profileDir = base::SysUTF8ToNSString(path.BaseName().AsUTF8Unsafe());
  }
  [_spaces addObject:space];
  [self changed];
  return space;
}

// After the windows reacted: Chromium closes whatever is still open for
// the profile, destroys it and deletes its directory (cookies, storage,
// logins, history, passwords, extensions).
- (void)scheduleDeletionOfProfileDir:(NSString*)dir {
  const base::FilePath path = g_browser_process->profile_manager()->user_data_dir().Append(
      base::FilePath::FromUTF8Unsafe(Str(dir)));
  [_deletedProfileDirs addObject:dir];
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(^{
        ProfileManager* pm = g_browser_process->profile_manager();
        if (!pm) {
          return;
        }
        pm->GetDeleteProfileHelper().MaybeScheduleProfileForDeletion(
            path, base::DoNothing(), ProfileMetrics::DELETE_PROFILE_SETTINGS);
      }));
}

- (BOOL)removeSpace:(NSInteger)identifier {
  XNStoredSpace* space = [self spaceWithID:identifier];
  if (!space || _spaces.count < 2) {
    return NO;
  }
  [_spaces removeObjectIdenticalTo:space];
  [_recent removeObject:@(identifier)];
  // The profile's last Space: the profile and its data go too. Otherwise its
  // other Spaces keep it; the Space's records leave its state (-changed binds
  // it without the Space).
  const BOOL lastOfProfile = [self spacesForProfileDir:space.profileDir].count == 0;
  if (lastOfProfile) {
    [_profileInfo removeObjectForKey:space.profileDir];
  }
  [self changed];  // Windows leave the Space and close its browsers now.
  g_browser_process->local_state()->CommitPendingWrite();
  if (lastOfProfile) {
    [self scheduleDeletionOfProfileDir:space.profileDir];
  }
  return YES;
}

- (BOOL)removeSpacesOfProfileDir:(NSString*)dir {
  NSArray<XNStoredSpace*>* doomed = [self spacesForProfileDir:dir];
  if (!doomed.count || doomed.count >= _spaces.count) {
    return NO;  // Never the last Space.
  }
  for (XNStoredSpace* space in doomed) {
    [_spaces removeObjectIdenticalTo:space];
    [_recent removeObject:@(space.identifier)];
  }
  [_profileInfo removeObjectForKey:dir];
  [self changed];
  g_browser_process->local_state()->CommitPendingWrite();
  [self scheduleDeletionOfProfileDir:dir];
  return YES;
}

- (BOOL)canMoveSpaceToNewProfile:(NSInteger)identifier {
  XNStoredSpace* space = [self spaceWithID:identifier];
  if (!space || [self spacesForProfileDir:space.profileDir].count < 2) {
    return NO;
  }
  Profile* profile = [self loadedProfileForSpace:space];
  XNProfileState* state = profile ? [XNProfileState existingStateForProfile:profile] : nil;
  return state.loaded && state.persistent && [state spaceWithID:identifier] != nil;
}

- (void)moveSpaceToNewProfile:(NSInteger)identifier
                   completion:(void (^)(NSString* dir))completion {
  void (^done)(NSString*) = [completion copy];
  if (!done) {
    done = ^(NSString*) {
    };
  }
  if (![self canMoveSpaceToNewProfile:identifier]) {
    done(nil);
    return;
  }
  XNStoredSpace* space = [self spaceWithID:identifier];
  XNProfileState* state =
      [XNProfileState existingStateForProfile:[self loadedProfileForSpace:space]];
  ProfileManager* pm = g_browser_process->profile_manager();
  NSString* dir = base::SysUTF8ToNSString(
      pm->GenerateNextProfileDirectoryPath().BaseName().AsUTF8Unsafe());
  NSString* from = [space.profileDir copy];
  __weak XNSpaceRegistry* weakSelf = self;
  [state writeSeedOfSpace:identifier
             toProfileDir:dir
               completion:^(BOOL written) {
                 XNSpaceRegistry* me = weakSelf;
                 XNStoredSpace* moving = [me spaceWithID:identifier];
                 // Still there, still in its profile with another Space.
                 if (!written || !moving || ![moving.profileDir isEqualToString:from] ||
                     [me spacesForProfileDir:from].count < 2) {
                   done(nil);
                   return;
                 }
                 moving.profileDir = dir;
                 // The old profile's state drops the Space's records; windows
                 // replace the Space's browser with one of the new profile.
                 [me changed];
                 g_browser_process->local_state()->CommitPendingWrite();
                 done(dir);
               }];
}

- (BOOL)moveSpace:(NSInteger)identifier toIndex:(NSInteger)index {
  XNStoredSpace* space = [self spaceWithID:identifier];
  if (!space) {
    return NO;
  }
  const NSInteger from = (NSInteger)[_spaces indexOfObjectIdenticalTo:space];
  const NSInteger to = std::max<NSInteger>(0, std::min<NSInteger>(index, (NSInteger)_spaces.count - 1));
  if (to == from) {
    return NO;
  }
  [_spaces removeObjectAtIndex:from];
  [_spaces insertObject:space atIndex:to];
  [self changed];
  return YES;
}

- (void)setNeedsSave {
  base::DictValue root;
  root.Set("version", kRegistryVersion);
  root.Set("next_id", static_cast<int>(_nextID));
  base::ListValue list;
  for (XNStoredSpace* space in _spaces) {
    list.Append(xenon::SpaceToDict(space));
  }
  root.Set("spaces", std::move(list));
  if (_profileInfo.count) {
    base::DictValue profiles;
    for (NSString* dir in _profileInfo) {
      base::DictValue d;
      NSDictionary<NSString*, NSString*>* info = _profileInfo[dir];
      if (info[@"name"].length) {
        d.Set("name", Str(info[@"name"]));
      }
      if (info[@"emoji"].length) {
        d.Set("emoji", Str(info[@"emoji"]));
      }
      profiles.Set(Str(dir), std::move(d));
    }
    root.Set("profiles", std::move(profiles));
  }
  if (_recent.count) {
    base::ListValue recent;
    for (NSNumber* sid in _recent) {
      recent.Append(static_cast<int>(sid.integerValue));
    }
    root.Set("recent", std::move(recent));
  }
  std::string json;
  base::JSONWriter::Write(root, &json);
  g_browser_process->local_state()->SetString(xenon::xprefs::kSpaces, json);
}

- (void)changed {
  [self setNeedsSave];
  // Spaces (names, order, profile) live in Local State, which Chromium writes
  // lazily (about 10 s). A rename, new / deleted / moved Space must survive a
  // crash right after it, like the profile's Xenon State does (datasafety-kill).
  if (g_browser_process && g_browser_process->local_state()) {
    g_browser_process->local_state()->CommitPendingWrite();
  }
  // Keep the profile list's names in step (renames included).
  if (ProfileManager* pm = g_browser_process->profile_manager()) {
    for (XNStoredSpace* space in _spaces) {
      if (!space.provisional) {
        NameProfile([self profilePathForSpace:space],
                    [self displayNameForProfileDir:space.profileDir]);
      }
    }
    (void)pm;
  }
  [self bindLoadedStates];
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNSpaceRegistryDidChangeNotification
                    object:self];
}

- (base::FilePath)profilePathForSpace:(XNStoredSpace*)space {
  return g_browser_process->profile_manager()->user_data_dir().Append(
      base::FilePath::FromUTF8Unsafe(Str(space.profileDir)));
}

- (Profile*)loadedProfileForSpace:(XNStoredSpace*)space {
  ProfileManager* pm = g_browser_process->profile_manager();
  return pm ? pm->GetProfileByPath([self profilePathForSpace:space]) : nullptr;
}

- (void)loadProfileForSpace:(XNStoredSpace*)space
                 completion:(void (^)(Profile* profile))completion {
  ProfileManager* pm = g_browser_process->profile_manager();
  if (!pm || !space.profileDir.length) {
    completion(nullptr);
    return;
  }
  const base::FilePath path = [self profilePathForSpace:space];
  NSString* name = [[self displayNameForProfileDir:space.profileDir] copy];
  void (^done)(Profile*) = [completion copy];
  pm->CreateProfileAsync(path, base::BindOnce(^(Profile* profile) {
                           if (profile) {
                             NameProfile(path, name);
                           }
                           done(profile);
                         }));
}

#pragma mark Profiles

- (NSArray<NSString*>*)profileDirs {
  NSMutableArray<NSString*>* dirs = [NSMutableArray array];
  for (XNStoredSpace* space in _spaces) {
    if (space.profileDir.length && ![dirs containsObject:space.profileDir]) {
      [dirs addObject:space.profileDir];
    }
  }
  return dirs;
}

- (NSArray<NSNumber*>*)spaceIDsForProfileDir:(NSString*)dir {
  NSMutableArray<NSNumber*>* ids = [NSMutableArray array];
  for (XNStoredSpace* space in [self spacesForProfileDir:dir]) {
    [ids addObject:@(space.identifier)];
  }
  return ids;
}

- (NSUInteger)spaceCountForProfileDir:(NSString*)dir {
  return [self spacesForProfileDir:dir].count;
}

- (NSArray<XNStoredSpace*>*)spacesForProfileDir:(NSString*)dir {
  NSMutableArray<XNStoredSpace*>* out = [NSMutableArray array];
  for (XNStoredSpace* space in _spaces) {
    if (dir.length && [space.profileDir isEqualToString:dir]) {
      [out addObject:space];
    }
  }
  return out;
}

- (NSString*)displayNameForProfileDir:(NSString*)dir {
  NSString* own = dir.length ? _profileInfo[dir][@"name"] : nil;
  return own.length ? own : [self spacesForProfileDir:dir].firstObject.name;
}

- (NSString*)emojiForProfileDir:(NSString*)dir {
  NSString* own = dir.length ? _profileInfo[dir][@"emoji"] : nil;
  return own.length ? own : nil;
}

- (void)setDisplayName:(NSString*)name emoji:(NSString*)emoji forProfileDir:(NSString*)dir {
  if (![self spaceForProfileDir:dir]) {
    return;
  }
  NSMutableDictionary* info = [_profileInfo[dir] mutableCopy] ?: [NSMutableDictionary dictionary];
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (trimmed.length) {
    info[@"name"] = trimmed;
  }
  if (emoji.length) {
    info[@"emoji"] = emoji;
  }
  _profileInfo[dir] = info;
  [self changed];
}

@end
