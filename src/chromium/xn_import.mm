// Copyright 2026 The Xenon Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "xn_import.h"

#include <utility>

#include "base/functional/callback_helpers.h"
#include "base/strings/sys_string_conversions.h"
#include "base/time/time.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/helium_services/helium_services_helpers.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_types.h"
#include "content/public/browser/storage_partition.h"
#include "extensions/browser/extension_registry.h"
#include "net/cookies/canonical_cookie.h"
#include "net/cookies/cookie_options.h"
#include "services/network/public/mojom/cookie_manager.mojom.h"
#include "ui/gfx/native_ui_types.h"
#include "url/gurl.h"

#import "../xn_browser_model.h"
#import "../xn_pathfinder.h"
#import "../xn_space_icon.h"
#import "xn_chromium_browser_model.h"
#import "xn_import_reader.h"
#import "xn_space_registry.h"
#import "xn_welcome_install.h"
#import "xn_window_host.h"

namespace {
void AddPage(XNProfileState* state, NSDictionary* page, bool favorite, bool pinned) {
  XNStoredItem* item = [XNStoredItem new];
  item.url = page[@"url"];
  item.title = page[@"title"];
  item.folderID = [page[@"parent"] length] ? page[@"parent"] : nil;
  if (favorite && state.favorites.count < static_cast<NSUInteger>(kXNMaxFavorites)) {
    [state.favorites addObject:item];
  } else {
    if (state.tabs.count >= kXNMaxStoredTabs)
      return;
    item.pinned = pinned;
    if (pinned && state.tabs.count && !state.tabs.lastObject.pinned) {
      NSUInteger at =
          [state.tabs indexOfObjectPassingTest:^BOOL(XNStoredItem* row, NSUInteger idx, BOOL* stop) {
            return !row.pinned;
          }];
      [state.tabs insertObject:item atIndex:at];
    } else {
      [state.tabs addObject:item];
    }
  }
}

base::Time ChromiumTime(NSNumber* value) {
  int64_t micros = value.longLongValue;
  return micros > 0 ? base::Time::FromDeltaSinceWindowsEpoch(base::Microseconds(micros)) : base::Time();
}

// Writes through the profile's own cookie store, which encrypts with Xenon's
// key. Rows Chromium does not accept as canonical are skipped.
NSUInteger WriteCookies(Profile* profile, NSArray<NSDictionary*>* cookies) {
  if (!cookies.count)
    return 0;
  network::mojom::CookieManager* manager =
      profile->GetDefaultStoragePartition()->GetCookieManagerForBrowserProcess();
  if (!manager)
    return 0;
  net::CookieOptions options;
  options.set_include_httponly();
  options.set_same_site_cookie_context(net::CookieOptions::SameSiteCookieContext::MakeInclusive());
  options.set_do_not_update_access_time();
  NSUInteger written = 0;
  for (NSDictionary* row in cookies) {
    bool secure = [row[@"secure"] boolValue];
    std::string domain = base::SysNSStringToUTF8(row[@"host"]);
    std::string path = base::SysNSStringToUTF8(row[@"path"]);
    base::Time created = ChromiumTime(row[@"created"]);
    base::Time accessed = ChromiumTime(row[@"accessed"]);
    std::unique_ptr<net::CanonicalCookie> cookie = net::CanonicalCookie::FromStorage(
        base::SysNSStringToUTF8(row[@"name"]), base::SysNSStringToUTF8(row[@"value"]), domain, path, created,
        ChromiumTime(row[@"expires"]), accessed, accessed, secure, [row[@"httpOnly"] boolValue],
        static_cast<net::CookieSameSite>([row[@"sameSite"] intValue]), net::COOKIE_PRIORITY_DEFAULT,
        std::nullopt, secure ? net::CookieSourceScheme::kSecure : net::CookieSourceScheme::kNonSecure,
        secure ? 443 : 80, net::CookieSourceType::kOther, net::CanonicalCookieFromStorageCallSite::kCookieManager);
    if (!cookie)
      continue;
    std::string host = domain.starts_with(".") ? domain.substr(1) : domain;
    GURL source((secure ? "https://" : "http://") + host + path);
    if (!source.is_valid())
      continue;
    manager->SetCanonicalCookie(*cookie, source, options, base::DoNothing());
    ++written;
  }
  return written;
}

// Each host has its own tab rows, even though folders are profile-wide.
// Keep the whole import (including later Web Store links) in the host that
// opened the sheet. Welcome has no host, so use the first attached one.
void PublishImport(NSWindow* window, XNProfileState* state) {
  XNChromiumBrowserModel* first = nil;
  for (XNWindowHost* host in XNWindowHost.allHosts) {
    XNChromiumBrowserModel* member = [host modelForSpace:state.space.identifier];
    if (!member || ![state.windowModels containsObject:member])
      continue;
    if (host.hostWindow == window || [host proxyForSpace:host.shownSpaceID] == window) {
      first = member;
      break;
    }
    if (!first)
      first = member;
  }
  // With no window yet, the first model will adopt the saved rows on load.
  [first adoptRestoredTabs];
  [state changed];
  [state flush];
}

bool WriteSpace(NSWindow* window,
                XNImportSpace* plan,
                XNStoredSpace* target,
                XNProfileState* state,
                Profile* profile,
                BOOL routes,
                NSUInteger* cookies) {
  *cookies = WriteCookies(profile, plan.cookies);
  for (NSDictionary* row in plan.folders) {
    XNFolder* folder = [XNFolder new];
    folder.name = row[@"name"];
    folder.identifier = row[@"id"];
    folder.parentID = [row[@"parent"] length] ? row[@"parent"] : nil;
    [state.folders addObject:folder];
  }
  for (NSDictionary* page in plan.favorites)
    AddPage(state, page, true, true);
  for (NSDictionary* page in plan.pins)
    AddPage(state, page, false, true);
  for (NSDictionary* page in plan.tabs)
    AddPage(state, page, false, false);
  for (NSDictionary* row in plan.archive) {
    if (state.archive.count >= kXNMaxArchivedTabs)
      break;
    XNStoredArchivedTab* entry = [XNStoredArchivedTab new];
    entry.title = row[@"title"];
    entry.url = row[@"url"];
    entry.date = row[@"date"];
    [state.archive addObject:entry];
  }
  if (routes) {
    for (NSDictionary* route in plan.rules) {
      NSString* pattern = [NSRegularExpression escapedPatternForString:route[@"pattern"]];
      if ([route[@"exact"] boolValue])
        pattern = [NSString stringWithFormat:@"^%@$", pattern];
      XNPathfinderRule* rule = [XNPathfinderRule ruleWithPattern:pattern
                                                            mode:XNPathfinderMatchModeRegex
                                                   targetProfile:target.profileDir
                                                          action:XNPathfinderActionAsk];
      rule.targetProfileName = target.name;
      if (!rule.validityError)
        [XNPathfinderStore.shared addRule:rule];
    }
  }
  PublishImport(window, state);
  if (!plan.history.count)
    return true;
  history::HistoryService* service =
      HistoryServiceFactory::GetForProfile(profile, ServiceAccessType::EXPLICIT_ACCESS);
  if (!service)
    return false;
  history::URLRows visits;
  for (NSDictionary* row in plan.history) {
    GURL url(base::SysNSStringToUTF8(row[@"url"]));
    if (!url.SchemeIsHTTPOrHTTPS() || !url.is_valid())
      continue;
    history::URLRow visit(url);
    visit.set_title(base::SysNSStringToUTF16(row[@"title"]));
    visit.set_visit_count(MAX(1, [row[@"count"] intValue]));
    visit.set_last_visit(base::Time::FromNSDate(row[@"date"]));
    visits.push_back(std::move(visit));
  }
  service->AddPagesWithDetails(visits, history::SOURCE_OS_MIGRATION_IMPORTED);
  return true;
}

void AddReviewLinks(NSWindow* window, XNProfileState* state, NSArray* fallback) {
  if (fallback.count) {
    XNFolder* folder = [XNFolder new];
    folder.identifier = NSUUID.UUID.UUIDString;
    folder.name = @"Review extensions";
    [state.folders addObject:folder];
    for (NSString* key in fallback)
      AddPage(state, @{
        @"url" : xenon::WebStoreDetailURL(base::SysNSStringToUTF8(key)),
        @"title" : key,
        @"parent" : folder.identifier
      },
              false, true);
  }
  PublishImport(window, state);
}

// A profile can disappear while a prompt is open. Look it up again before
// each install. Never load executable code from another browser's directory.
void ReviewExtension(NSWindow* window,
                     XNStoredSpace* space,
                     NSArray<NSString*>* ids,
                     NSUInteger index,
                     NSMutableArray* fallback,
                     void (^done)(void)) {
  Profile* profile = [XNSpaceRegistry.shared loadedProfileForSpace:space];
  if (index == ids.count || !profile) {
    done();
    return;
  }
  if (!window.isVisible || !helium::ShouldAccessExtensionService(*profile->GetPrefs())) {
    [fallback addObjectsFromArray:[ids subarrayWithRange:NSMakeRange(index, ids.count - index)]];
    done();
    return;
  }
  NSString* key = ids[index];
  std::string extension = base::SysNSStringToUTF8(key);
  void (^advance)(void) = ^{
    dispatch_async(dispatch_get_main_queue(), ^{
      ReviewExtension(window, space, ids, index + 1, fallback, done);
    });
  };
  if (extensions::ExtensionRegistry::Get(profile)->GetInstalledExtension(extension)) {
    advance();
    return;
  }
  xenon::RequestWebStoreInstall(profile, gfx::NativeWindow(window), extension, ^(bool needs_store_page) {
    // A window closed meanwhile (the Welcome) aborts the prompt: keep the link.
    if (needs_store_page || !window.isVisible) [fallback addObject:key];
    advance();
  });
}

// Create profiles serially. Wait for the state read to finish so it cannot
// replace newly imported rows. Resolve the profile again after the wait.
void Next(NSWindow* window,
          NSArray<XNImportSpace*>* plans,
          NSUInteger index,
          BOOL routes,
          NSString* searchFallback,
          NSMutableArray* created,
          NSMutableArray* errors,
          void (^finish)(void)) {
  if (index == plans.count) {
    finish();
    return;
  }
  XNImportSpace* plan = plans[index];
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNStoredSpace* target = [registry addSpaceNamed:plan.name
                                            emoji:XNNormalizeIcon(plan.icon) ?: @""
                                      withProfile:YES];
  if (plan.colors.count) {
    target.backgroundHexes = plan.colors;
    [registry changed];
  }
  [registry
      loadProfileForSpace:target
               completion:^(Profile* profile) {
                 XNProfileState* state = profile ? [XNProfileState stateForProfile:profile] : nil;
                 void (^apply)(void) = ^{
                   Profile* current = [registry loadedProfileForSpace:target];
                   void (^advance)(void) = ^{
                     dispatch_async(dispatch_get_main_queue(), ^{
                       Next(window, plans, index + 1, routes, searchFallback, created, errors, finish);
                     });
                   };
                   if (!current || !state.loaded || !state.persistent ||
                       [registry spaceWithID:target.identifier] != target) {
                     [errors
                         addObject:[@"Could not load new profile for " stringByAppendingString:plan.name]];
                     advance();
                     return;
                   }
                   NSUInteger cookies = 0;
                   if (!WriteSpace(window, plan, target, state, current, routes, &cookies))
                     [errors addObject:[@"History unavailable for " stringByAppendingString:plan.name]];
                   if (plan.cookies.count)
                     [errors addObject:[NSString stringWithFormat:@"%@ received %lu of %lu cookies.",
                                                                  target.name, static_cast<unsigned long>(cookies),
                                                                  static_cast<unsigned long>(plan.cookies.count)]];
                   [created addObject:target];
                   NSMutableArray* fallback = [NSMutableArray array];
                   void (^review)(void) = ^{
                     ReviewExtension(window, target, plan.extensions, 0, fallback, ^{
                       if (fallback.count && [registry spaceWithID:target.identifier] == target) {
                         AddReviewLinks(window, state, fallback);
                         [errors
                             addObject:[NSString
                                           stringWithFormat:@"%@ has %lu Web Store links in Review extensions.",
                                                            target.name, fallback.count]];
                       }
                       advance();
                     });
                   };
                   // The source's engine if the new profile has it, else the
                   // Welcome's pick, else the profile's own default.
                   if (!plan.searchName && !searchFallback) {
                     review();
                     return;
                   }
                   XNSetImportedSearchEngine(
                       current, plan.searchKeyword, searchFallback, ^(BOOL kept, NSString* used) {
                         if (!kept && plan.searchName)
                           [errors addObject:used ? [NSString stringWithFormat:@"%@ uses %@; %@ was not available.",
                                                                               target.name, used, plan.searchName]
                                                  : [NSString stringWithFormat:
                                                        @"%@ keeps Xenon’s default search engine; %@ was not set.",
                                                        target.name, plan.searchName]];
                         review();
                       });
                 };
                 if (!state || state.loaded) {
                   apply();
                   return;
                 }
                 NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
                 __block id token =
                     [center addObserverForName:XNProfileStateDidLoadNotification
                                         object:state
                                          queue:nil
                                     usingBlock:^(NSNotification* note) {
                                       [NSNotificationCenter.defaultCenter removeObserver:token];
                                       token = nil;
                                       apply();
                                     }];
               }];
}
}  // namespace

void XNImportSpaces(NSWindow* window,
                    NSArray<XNImportSpace*>* spaces,
                    BOOL routes,
                    NSString* searchFallback,
                    void (^done)(NSArray<XNStoredSpace*>*, NSArray<NSString*>*)) {
  NSMutableArray* created = [NSMutableArray array];
  NSMutableArray* errors = [NSMutableArray array];
  Next(window, spaces, 0, routes, searchFallback, created, errors, ^{
    done(created, errors);
  });
}
