// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"

#include <algorithm>
#include <optional>
#include <string>
#include <vector>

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
      [self splitSharedProfiles];
    }
  }
  return self;
}

// Phase F let Spaces share a profile. Each profile keeps its first Space;
// every other one moves to a directory of its own with its records, queued
// ahead of every profile state read (xenon::SplitSharedProfileStates). The
// directory is named after the Space id, so a run cut short before local
// state was saved splits into the same one again.
- (void)splitSharedProfiles {
  std::vector<xenon::StateSplit> splits;
  NSMutableSet<NSString*>* dirs = [NSMutableSet set];
  for (XNStoredSpace* space in _spaces) {
    if ([dirs containsObject:space.profileDir]) {
      const base::FilePath from = [self profilePathForSpace:space];
      space.profileDir = [NSString stringWithFormat:@"Space %ld", (long)space.identifier];
      splits.push_back({from, [self profilePathForSpace:space], static_cast<int>(space.identifier)});
    }
    [dirs addObject:space.profileDir];
  }
  if (splits.empty()) {
    return;
  }
  xenon::SplitSharedProfileStates(std::move(splits));
  [self setNeedsSave];
  g_browser_process->local_state()->CommitPendingWrite();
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
  for (XNStoredSpace* space in _spaces) {
    if (dir.length && [space.profileDir isEqualToString:dir]) {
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
  XNStoredSpace* own = state.space;
  space.name = own.name;
  space.emoji = own.emoji;
  space.backgroundHexes = own.backgroundHexes;
  space.patternID = own.patternID;
  space.patternOpacity = own.patternOpacity;
  space.backgroundSeed = own.backgroundSeed;
  space.glassLevel = own.glassLevel;
  space.panelBlur = own.panelBlur;
  space.textStyle = own.textStyle;
  space.pinnedCollapsed = own.pinnedCollapsed;
  space.provisional = NO;
}

// A persistent profile state was read: a provisional Space takes its look.
- (void)profileStateLoaded:(XNProfileState*)state {
  XNStoredSpace* own = [self spaceForProfileDir:state.profileDir];
  if (own.provisional) {
    [self adoptStateLook:state into:own];
    [self changed];
  }
}

- (XNStoredSpace*)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji withProfile:(BOOL)profile {
  XNStoredSpace* space = [[XNStoredSpace alloc] init];
  space.identifier = ++_nextID;
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  space.name = trimmed.length ? trimmed : @"Space";
  space.emoji = emoji.length ? emoji : (profile ? @"👤" : @"✨");
  space.backgroundHexes = @[ XNHexStringForColor(XNDefaultSpaceColor()) ];  // The default colour.
  space.profileDir = base::SysUTF8ToNSString(g_browser_process->profile_manager()
                                                 ->GenerateNextProfileDirectoryPath()
                                                 .BaseName()
                                                 .AsUTF8Unsafe());
  if (profile) {
    _profileInfo[space.profileDir] = emoji.length ? @{@"name": space.name, @"emoji": emoji}
                                                  : @{@"name": space.name};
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
  [_profileInfo removeObjectForKey:space.profileDir];
  [self changed];  // Windows leave the Space and close its browsers now.
  [self scheduleDeletionOfProfileDir:space.profileDir];
  return YES;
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
  for (XNStoredSpace* space in _spaces) {
    if (!space.provisional) {
      NameProfile([self profilePathForSpace:space],
                  [self displayNameForProfileDir:space.profileDir]);
    }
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
  return [_spaces valueForKey:@"profileDir"];
}

- (NSString*)displayNameForProfileDir:(NSString*)dir {
  NSString* own = dir.length ? _profileInfo[dir][@"name"] : nil;
  return own.length ? own : [self spaceForProfileDir:dir].name;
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
