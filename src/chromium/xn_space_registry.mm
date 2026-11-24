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
          if (!space.profileDir.length || [self spaceWithID:space.identifier] ||
              [self spaceForProfileDir:space.profileDir]) {
            continue;
          }
          [_spaces addObject:space];
          _nextID = std::max(_nextID, space.identifier);
        }
      }
      _nextID = std::max<NSInteger>(_nextID, root->FindInt("next_id").value_or(0));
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
  if (!dir.length) {
    return nil;
  }
  for (XNStoredSpace* space in _spaces) {
    if ([space.profileDir isEqualToString:dir]) {
      return space;
    }
  }
  return nil;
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
  XNStoredSpace* own = [self spaceForProfileDir:state.profileDir];
  if (!own) {
    return;
  }
  if (own.provisional) {
    [self adoptStateLook:state into:own];
  }
  NSArray<XNStoredSpace*>* migrated = [state.migratedSpaces copy];
  NSUInteger at = [_spaces indexOfObjectIdenticalTo:own] + 1;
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
  state.boundSpaceID = own.identifier;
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
  ProfileManager* pm = g_browser_process->profile_manager();
  XNStoredSpace* space = [[XNStoredSpace alloc] init];
  space.identifier = ++_nextID;
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  space.name = trimmed.length ? trimmed : @"Space";
  space.emoji = emoji.length ? emoji : @"✨";
  base::FilePath path = pm->GenerateNextProfileDirectoryPath();
  space.profileDir = base::SysUTF8ToNSString(path.BaseName().AsUTF8Unsafe());
  [_spaces addObject:space];
  [self changed];
  return space;
}

- (BOOL)removeSpace:(NSInteger)identifier {
  XNStoredSpace* space = [self spaceWithID:identifier];
  if (!space || _spaces.count < 2) {
    return NO;
  }
  [_spaces removeObjectIdenticalTo:space];
  [self changed];  // Windows leave the Space and close its browsers now.
  g_browser_process->local_state()->CommitPendingWrite();
  const base::FilePath path = [self profilePathForSpace:space];
  [_deletedProfileDirs addObject:space.profileDir];
  // After the windows reacted: Chromium closes whatever is still open for
  // the profile, destroys it and deletes its directory (cookies, storage,
  // logins, history, passwords, extensions).
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(^{
        ProfileManager* pm = g_browser_process->profile_manager();
        if (!pm) {
          return;
        }
        pm->GetDeleteProfileHelper().MaybeScheduleProfileForDeletion(
            path, base::DoNothing(), ProfileMetrics::DELETE_PROFILE_SETTINGS);
      }));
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
  std::string json;
  base::JSONWriter::Write(root, &json);
  g_browser_process->local_state()->SetString(xenon::xprefs::kSpaces, json);
}

- (void)changed {
  [self setNeedsSave];
  // Keep the profile list's names in step (renames included).
  if (ProfileManager* pm = g_browser_process->profile_manager()) {
    for (XNStoredSpace* space in _spaces) {
      if (!space.provisional) {
        NameProfile([self profilePathForSpace:space], space.name);
      }
    }
    (void)pm;
  }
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
  NSString* name = [space.name copy];
  void (^done)(Profile*) = [completion copy];
  pm->CreateProfileAsync(path, base::BindOnce(^(Profile* profile) {
                           if (profile) {
                             NameProfile(path, name);
                           }
                           done(profile);
                         }));
}

@end
