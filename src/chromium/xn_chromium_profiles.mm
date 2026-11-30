// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Settings > Profiles for the Chromium model (XNBrowserModelProtocol's
// profiles API). A profile is a Chromium profile directory; the Space
// registry (xn_space_registry.h) knows which Spaces it backs (one or more:
// shared profiles) and its display name / emoji. Per-profile settings are read from and
// written to THAT profile's prefs, never the key window's: the profile is
// loaded first when it is not (as Pathfinder's profile switch does), and a
// failure is reported to the pane as an inline error.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"

#include <algorithm>
#include <string>

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/chrome_pages.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"

namespace {

NSString* const kLoadError =
    @"This profile could not be loaded, so its settings cannot be changed right now. "
    @"Try again, or restart Xenon.";

TemplateURLService* TemplateURLsOf(Profile* profile) {
  ChromeAutocompleteProviderClient client(profile);
  return client.GetTemplateURLService();
}

// Reads |profile|'s per-profile settings.
XNProfileSettings* ReadSettings(Profile* profile, NSString* dir) {
  XNProfileSettings* s = [[XNProfileSettings alloc] init];
  s.profileID = dir;
  PrefService* prefs = profile->GetPrefs();
  s.archiveInterval = prefs->GetInteger(xenon::xprefs::kArchiveAfterSeconds);
  s.searchSuggestEnabled = prefs->GetBoolean(::prefs::kSearchSuggestEnabled);
  if (DownloadPrefs* downloads = DownloadPrefs::FromBrowserContext(profile)) {
    s.downloadDirectory = base::SysUTF8ToNSString(downloads->DownloadPath().value());
  }
  if (TemplateURLService* turls = TemplateURLsOf(profile)) {
    NSMutableArray<XNSearchEngineInfo*>* engines = [NSMutableArray array];
    const TemplateURL* dsp = turls->GetDefaultSearchProvider();
    bool hasDefault = false;
    for (TemplateURL* t : turls->GetTemplateURLs()) {
      if (!turls->ShowInDefaultList(t) && t != dsp) {
        continue;
      }
      hasDefault |= t == dsp;
      [engines addObject:[XNSearchEngineInfo
                             engineWithIdentifier:base::SysUTF16ToNSString(t->keyword())
                                             name:base::SysUTF16ToNSString(t->short_name())]];
    }
    if (dsp && !hasDefault) {
      [engines insertObject:[XNSearchEngineInfo
                                engineWithIdentifier:base::SysUTF16ToNSString(dsp->keyword())
                                                name:base::SysUTF16ToNSString(dsp->short_name())]
                    atIndex:0];
    }
    s.searchEngines = engines;
    s.defaultSearchEngineID = dsp ? base::SysUTF16ToNSString(dsp->keyword()) : nil;
    s.searchEngineManaged =
        turls->is_default_search_managed() || turls->IsExtensionControlledDefaultSearch();
  }
  return s;
}

// Calls |done| with the profile at |path| once its search engines are loaded
// (or after ~5 s); nullptr when it went away meanwhile.
void WhenTemplateURLsLoaded(const base::FilePath& path,
                            int tries_left,
                            void (^done)(Profile* _Nullable profile)) {
  ProfileManager* pm = g_browser_process->profile_manager();
  Profile* profile = pm ? pm->GetProfileByPath(path) : nullptr;
  TemplateURLService* turls = profile ? TemplateURLsOf(profile) : nullptr;
  if (!turls || turls->loaded() || tries_left <= 0) {
    done(profile);
    return;
  }
  turls->Load();
  // |path| may refer into a Profile (or a temporary): the retry keeps its own copy.
  const base::FilePath path_copy = path;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, base::BindOnce(^{
        WhenTemplateURLsLoaded(path_copy, tries_left - 1, done);
      }),
      base::Milliseconds(100));
}

}  // namespace

@implementation XNChromiumBrowserModel (XNProfiles)

#pragma mark Profiles

- (NSArray<XNProfileInfo*>*)profiles {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (self.privateWindow || !registry) {
    return @[];
  }
  NSMutableArray<XNProfileInfo*>* out = [NSMutableArray array];
  for (NSString* dir in registry.profileDirs) {
    NSArray<XNStoredSpace*>* spaces = [registry spacesForProfileDir:dir];
    XNProfileInfo* info = [[XNProfileInfo alloc] init];
    info.identifier = dir;
    info.name = [registry displayNameForProfileDir:dir] ?: dir;
    info.emoji = [registry emojiForProfileDir:dir] ?: spaces.firstObject.emoji;
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (XNStoredSpace* space in spaces) {
      [names addObject:space.name ?: @""];
    }
    info.spaceNames = names;
    [out addObject:info];
  }
  return out;
}

// A new profile and its first Space: the New Space flow (a new profile
// directory, created by the window host for the new Space's Browser; the
// window switches to it), then the profile's own name and emoji.
- (XNProfileInfo*)addProfileNamed:(NSString*)name emoji:(NSString*)emoji {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (self.privateWindow || !self.ownSpaceID || !registry) {
    return nil;
  }
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!trimmed.length) {
    trimmed = @"Profile";
  }
  NSSet<NSString*>* before = [NSSet setWithArray:registry.profileDirs];
  [self addSpaceNamed:trimmed emoji:emoji.length ? emoji : @"👤"];
  NSString* added = nil;
  for (NSString* dir in registry.profileDirs) {
    if (![before containsObject:dir]) {
      added = dir;
    }
  }
  if (!added) {
    return nil;
  }
  [registry setDisplayName:trimmed emoji:emoji forProfileDir:added];
  for (XNProfileInfo* info in self.profiles) {
    if ([info.identifier isEqualToString:added]) {
      return info;
    }
  }
  return nil;
}

- (BOOL)canRemoveProfile:(NSString*)profileID {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  return !self.privateWindow && self.ownSpaceID && registry &&
         registry.profileDirs.count > 1 && [registry spaceForProfileDir:profileID] != nil;
}

// The Delete Space flow for each of its Spaces (the registry removes the
// entry, the window host leaves and closes the Space's Browser, Chromium
// deletes the profile directory). When this model's own Space goes, Settings
// moves on to the model of a Space that stays, in the same window.
- (id<XNBrowserModelProtocol>)removeProfile:(NSString*)profileID {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (![self canRemoveProfile:profileID]) {
    return self;
  }
  NSArray<XNStoredSpace*>* doomed = [registry spacesForProfileDir:profileID];
  if (doomed.count >= registry.spaces.count) {
    return self;  // Never every Space.
  }
  BOOL ownGoes = NO;
  for (XNStoredSpace* space in doomed) {
    ownGoes |= space.identifier == self.ownSpaceID;
  }
  id<XNBrowserModelProtocol> next = self;
  if (ownGoes) {
    next = nil;
    XNWindowHost* host = [XNWindowHost hostOfModel:self];
    NSMutableArray<XNStoredSpace*>* candidates = [NSMutableArray array];
    // The Space the window will show (the host's next one), then any other.
    if (XNStoredSpace* shown = [registry spaceWithID:host.shownSpaceID];
        shown && ![shown.profileDir isEqualToString:profileID]) {
      [candidates addObject:shown];
    }
    [candidates addObjectsFromArray:registry.spaces];
    for (XNStoredSpace* space in candidates) {
      if (![space.profileDir isEqualToString:profileID]) {
        if (XNChromiumBrowserModel* model = [host modelForSpace:space.identifier]) {
          next = model;
          break;
        }
      }
    }
  }
  // Every Space of the profile at once (one change: windows leave and close
  // them), then the profile directory is deleted.
  [registry removeSpacesOfProfileDir:profileID];
  return next;
}

- (BOOL)canMoveSpaceToNewProfile:(XNSpace*)space {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  return !self.privateWindow && self.ownSpaceID && registry && space &&
         [registry canMoveSpaceToNewProfile:space.identifier];
}

// The Space moves to a new profile directory (the registry writes its
// records as the new profile's seed state, then points the Space at it; the
// window host replaces the Space's Browser with one of the new profile).
- (void)addProfileNamed:(NSString*)name
                  emoji:(NSString*)emoji
            movingSpace:(XNSpace*)space
             completion:(void (^)(XNProfileInfo*))completion {
  void (^done)(XNProfileInfo*) = [completion copy];
  if (!done) {
    done = ^(XNProfileInfo*) {
    };
  }
  if (!space) {
    done([self addProfileNamed:name emoji:emoji]);
    return;
  }
  if (![self canMoveSpaceToNewProfile:space]) {
    done(nil);
    return;
  }
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!trimmed.length) {
    trimmed = @"Profile";
  }
  NSString* glyph = [emoji copy];
  __weak XNChromiumBrowserModel* weakSelf = self;
  [XNSpaceRegistry.shared
      moveSpaceToNewProfile:space.identifier
                 completion:^(NSString* dir) {
                   XNChromiumBrowserModel* me = weakSelf;
                   if (!dir || !me) {
                     done(nil);
                     return;
                   }
                   [XNSpaceRegistry.shared setDisplayName:trimmed
                                                    emoji:glyph
                                            forProfileDir:dir];
                   XNProfileInfo* added = nil;
                   for (XNProfileInfo* info in me.profiles) {
                     if ([info.identifier isEqualToString:dir]) {
                       added = info;
                     }
                   }
                   done(added);
                 }];
}

- (NSInteger)mostRecentSpaceIndexForProfile:(NSString*)profileID {
  XNStoredSpace* space = [XNSpaceRegistry.shared spaceForProfileDir:profileID];
  NSArray<XNSpace*>* spaces = self.spaces;
  for (NSUInteger i = 0; space && i < spaces.count; ++i) {
    if (spaces[i].identifier == space.identifier) {
      return (NSInteger)i;
    }
  }
  return -1;
}

- (void)renameProfile:(NSString*)profileID to:(NSString*)name {
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!trimmed.length || self.privateWindow) {
    return;
  }
  [XNSpaceRegistry.shared setDisplayName:trimmed emoji:nil forProfileDir:profileID];
}

// Runs |block| with |profileID|'s loaded Profile (loading it first), or with
// nullptr and the user-visible error.
- (void)withProfile:(NSString*)profileID
                 do:(void (^)(Profile* _Nullable profile, NSString* _Nullable error))block {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNStoredSpace* space = [registry spaceForProfileDir:profileID];
  if (!space || self.privateWindow) {
    block(nullptr, kLoadError);
    return;
  }
  if (Profile* loaded = [registry loadedProfileForSpace:space]) {
    block(loaded, nil);
    return;
  }
  void (^done)(Profile*, NSString*) = [block copy];
  [registry loadProfileForSpace:space
                     completion:^(Profile* profile) {
                       done(profile, profile ? nil : kLoadError);
                     }];
}

- (void)loadSettingsForProfile:(NSString*)profileID
                    completion:(XNProfileSettingsCompletion)completion {
  XNProfileSettingsCompletion done = [completion copy];
  [self withProfile:profileID
                 do:^(Profile* profile, NSString* error) {
                   if (!profile) {
                     done(nil, error);
                     return;
                   }
                   WhenTemplateURLsLoaded(profile->GetPath(), 50, ^(Profile* ready) {
                     if (ready) {
                       done(ReadSettings(ready, profileID), nil);
                     } else {
                       done(nil, kLoadError);
                     }
                   });
                 }];
}

- (void)setProfileSetting:(XNProfileSettingKey)key
                    value:(id)value
               forProfile:(NSString*)profileID
               completion:(XNProfileSettingsCompletion)completion {
  XNProfileSettingsCompletion done = [completion copy];
  [self withProfile:profileID
                 do:^(Profile* profile, NSString* error) {
                   if (!profile) {
                     if (done) {
                       done(nil, error);
                     }
                     return;
                   }
                   NSString* failure = nil;
                   PrefService* prefs = profile->GetPrefs();
                   switch (key) {
                     case XNProfileSettingArchiveInterval:
                       prefs->SetInteger(xenon::xprefs::kArchiveAfterSeconds,
                                         static_cast<int>(std::max(0.0, [value doubleValue])));
                       break;
                     case XNProfileSettingSearchSuggest:
                       prefs->SetBoolean(::prefs::kSearchSuggestEnabled, [value boolValue]);
                       break;
                     case XNProfileSettingDownloadDirectory: {
                       NSString* path = [value isKindOfClass:NSString.class] ? value : nil;
                       DownloadPrefs* downloads = DownloadPrefs::FromBrowserContext(profile);
                       if (prefs->IsManagedPreference(::prefs::kDownloadDefaultDirectory)) {
                         failure = @"The download location is set by your administrator.";
                       } else if (!path.length || !downloads) {
                         failure = @"That folder cannot be used for downloads.";
                       } else {
                         downloads->SetDownloadPath(
                             base::FilePath(base::SysNSStringToUTF8(path)));
                       }
                       break;
                     }
                     case XNProfileSettingDefaultSearchEngine: {
                       TemplateURLService* turls = TemplateURLsOf(profile);
                       NSString* keyword = [value isKindOfClass:NSString.class] ? value : nil;
                       TemplateURL* engine =
                           turls && keyword.length
                               ? turls->GetTemplateURLForKeyword(base::SysNSStringToUTF16(keyword))
                               : nullptr;
                       if (!turls || !turls->loaded()) {
                         failure = @"Search engines are still loading. Try again.";
                       } else if (turls->is_default_search_managed() ||
                                  turls->IsExtensionControlledDefaultSearch()) {
                         failure = @"The search engine is set by your administrator or an extension.";
                       } else if (!engine || !turls->CanMakeDefault(engine)) {
                         failure = @"That search engine cannot be the default.";
                       } else {
                         turls->SetUserSelectedDefaultSearchProvider(engine);
                       }
                       break;
                     }
                   }
                   if (done) {
                     done(failure ? nil : ReadSettings(profile, profileID), failure);
                   }
                 }];
}

// The page opens in the profile's most recently shown Space's own Browser (a
// member of this window), and the window switches to that Space. A profile with no member
// here (another window, a private window) uses Chromium's own lookup.
- (void)openSettingsPage:(NSString*)subpage forProfile:(NSString*)profileID {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNStoredSpace* space = [registry spaceForProfileDir:profileID];
  if (!space || !subpage.length) {
    return;
  }
  XNWindowHost* host = [XNWindowHost hostOfModel:self];
  XNChromiumBrowserModel* target = [host modelForSpace:space.identifier];
  if (target) {
    xenon::XenonWindow* shown = host.shownWindow;
    XNChromiumBrowserModel* switcher = shown ? shown->model() : self;
    NSArray<XNSpace*>* spaces = switcher.spaces;
    for (NSUInteger i = 0; i < spaces.count; ++i) {
      if (spaces[i].identifier == space.identifier) {
        [switcher selectSpaceAtIndex:(NSInteger)i];
        break;
      }
    }
    [target openSettingsPage:subpage];
    return;
  }
  NSString* page = [subpage copy];
  [self withProfile:profileID
                 do:^(Profile* profile, NSString* error) {
                   if (profile) {
                     chrome::ShowSettingsSubPageForProfile(profile,
                                                           base::SysNSStringToUTF8(page));
                   }
                 }];
}

@end
