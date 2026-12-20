// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Settings > Profiles for the Chromium model (XNBrowserModelProtocol's
// profiles API). A profile is a Chromium profile directory backing one
// Space; the Space registry (xn_space_registry.h) knows which, and the
// profile's display name / emoji. Per-profile settings are read from and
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
#include "chrome/browser/ui/singleton_tabs.h"
#include "chrome/common/webui_url_constants.h"
#include "url/gurl.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/chrome_pages.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/search_engines/default_search_manager.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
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

namespace xenon {

// Google's prepopulated engine id (template_url_prepopulate_data).
constexpr int kGooglePrepopulateID = 1;

void EnsureGoogleDefaultSearch(Profile* profile) {
  if (!profile || profile->IsOffTheRecord() || profile->IsGuestSession()) {
    return;
  }
  WhenTemplateURLsLoaded(profile->GetPath(), 50, ^(Profile* ready) {
    TemplateURLService* turls = ready ? TemplateURLsOf(ready) : nullptr;
    if (!turls || !turls->loaded()) {
      return;
    }
    // A choice the user made (Settings > Profiles, chrome://settings) is a
    // user value of the default-search pref: kept. So are policy and
    // extension defaults.
    if (ready->GetPrefs()->HasPrefPath(DefaultSearchManager::kDefaultSearchProviderDataPrefName) ||
        turls->is_default_search_managed() || turls->IsExtensionControlledDefaultSearch()) {
      return;
    }
    const TemplateURL* dsp = turls->GetDefaultSearchProvider();
    if (dsp && dsp->prepopulate_id() == kGooglePrepopulateID) {
      return;
    }
    turls->SetUserSelectedDefaultSearchProviderByPrepopulateId(kGooglePrepopulateID);
  });
}

}  // namespace xenon

@implementation XNChromiumBrowserModel (XNProfiles)

#pragma mark Profiles

- (NSArray<XNProfileInfo*>*)profiles {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (self.privateWindow || !registry) {
    return @[];
  }
  NSMutableArray<XNProfileInfo*>* out = [NSMutableArray array];
  for (XNStoredSpace* space in registry.spaces) {
    XNProfileInfo* info = [[XNProfileInfo alloc] init];
    info.identifier = space.profileDir;
    info.name = [registry displayNameForProfileDir:space.profileDir];
    info.emoji = [registry emojiForProfileDir:space.profileDir] ?: space.emoji;
    [out addObject:info];
  }
  return out;
}

// The New Space flow (a new profile directory, created by the window host
// for the new Space's Browser; the window switches to it), then the
// profile's own name and emoji.
- (XNProfileInfo*)addProfileNamed:(NSString*)name emoji:(NSString*)emoji {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (self.privateWindow || !registry) {
    return nil;
  }
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!trimmed.length) {
    trimmed = @"Profile";
  }
  [self addSpaceNamed:trimmed emoji:emoji.length ? emoji : @"👤"];
  NSString* added = registry.spaces.lastObject.profileDir;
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
  return !self.privateWindow && registry.spaces.count > 1 &&
         [registry spaceForProfileDir:profileID] != nil;
}

// The Delete Space flow (the registry removes the entry, the window host
// leaves and closes the Space's Browser, Chromium deletes the profile
// directory). When this model's own Space goes, Settings moves on to another
// Space's model in the same window: the one it shows, else any.
- (id<XNBrowserModelProtocol>)removeProfile:(NSString*)profileID {
  if (![self canRemoveProfile:profileID]) {
    return self;
  }
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNStoredSpace* doomed = [registry spaceForProfileDir:profileID];
  id<XNBrowserModelProtocol> next = self;
  if (doomed.identifier == self.spaceID) {
    XNWindowHost* host = [XNWindowHost hostOfModel:self];
    next = nil;
    for (NSNumber* sid in [@[ @(host.shownSpaceID) ]
             arrayByAddingObjectsFromArray:[registry.spaces valueForKey:@"identifier"]]) {
      XNChromiumBrowserModel* model = [host modelForSpace:sid.integerValue];
      if (model && model != self) {
        next = model;
        break;
      }
    }
  }
  [registry removeSpace:doomed.identifier];
  return next;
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

// The page opens in the profile's Space's Browser (a member of this
// window), and the window switches to that Space. A Space whose member is not
// loaded yet is loaded and shown first (the host waits for it), then the page
// opens in it. A profile with no Space in this window (another window group, a
// private window) opens the page in a window of that profile.
- (void)openSettingsPage:(NSString*)subpage forProfile:(NSString*)profileID {
  XNStoredSpace* space = [XNSpaceRegistry.shared spaceForProfileDir:profileID];
  if (!space || !subpage.length) {
    return;
  }
  XNWindowHost* host = [XNWindowHost hostOfModel:self];
  const NSInteger sid = space.identifier;
  if (XNChromiumBrowserModel* target = [host modelForSpace:sid]) {
    [host showSpace:sid];
    [target openSettingsPage:subpage];
    // The browser window comes in front of the Settings window.
    [target activateWindow];
    return;
  }
  if (host) {
    [host showSpace:sid];
    NSString* page = [subpage copy];
    const CFTimeInterval start = CACurrentMediaTime();
    __weak XNWindowHost* weakHost = host;
    [NSTimer scheduledTimerWithTimeInterval:0.1
                                    repeats:YES
                                      block:^(NSTimer* timer) {
                                        XNWindowHost* h = weakHost;
                                        XNChromiumBrowserModel* m = [h modelForSpace:sid];
                                        if (!h || CACurrentMediaTime() - start > 20) {
                                          [timer invalidate];
                                        } else if (m && h.shownSpaceID == sid) {
                                          [timer invalidate];
                                          [m openSettingsPage:page];
                                          [m activateWindow];
                                        }
                                      }];
    return;
  }
  NSString* page = [subpage copy];
  [self withProfile:profileID
                 do:^(Profile* profile, NSString* error) {
                   if (profile) {
                     const std::string name = base::SysNSStringToUTF8(page);
                     ShowSingletonTab(
                         profile, GURL(name == "passwords"
                                           ? std::string("chrome://password-manager")
                                           : std::string(chrome::kChromeUISettingsURL) + name));
                   }
                 }];
}

@end
