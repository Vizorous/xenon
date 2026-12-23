// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The welcome's choices applied through Xenon's model (XNBrowserModelProtocol):
// no NSUserDefaults, nothing Chromium-specific. See xn_welcome.h.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"

NSString* XNWelcomeSearchEngineID(NSString* keyword, NSArray<NSString*>* engineIDs) {
  if (!keyword.length) {
    return nil;
  }
  NSString* key = keyword.lowercaseString;
  NSString* prefix = [key stringByAppendingString:@"."];
  NSString* inner = [NSString stringWithFormat:@".%@.", key];
  for (NSString* engine in engineIDs) {
    if ([engine.lowercaseString isEqualToString:key]) {
      return engine;
    }
  }
  for (NSString* engine in engineIDs) {
    NSString* e = engine.lowercaseString;
    if ([e hasPrefix:prefix] || [e containsString:inner]) {
      return engine;
    }
  }
  return nil;
}

NSArray<NSString*>* XNSearchEngineKeywords(void) {
  return @[ @"duckduckgo", @"google", @"kagi", @"startpage", @"brave", @"ecosia", @"qwant", @"bing" ];
}

NSArray<XNSearchEngineInfo*>* XNSortedSearchEngines(NSArray<XNSearchEngineInfo*>* engines) {
  NSMutableArray<XNSearchEngineInfo*>* rest = [[engines sortedArrayUsingComparator:^NSComparisonResult(
                                                            XNSearchEngineInfo* a, XNSearchEngineInfo* b) {
    const NSComparisonResult byName = [a.name localizedCaseInsensitiveCompare:b.name];
    return byName != NSOrderedSame ? byName : [a.identifier compare:b.identifier];
  }] mutableCopy];
  NSMutableArray<XNSearchEngineInfo*>* sorted = [NSMutableArray array];
  for (NSString* keyword in XNSearchEngineKeywords()) {
    NSString* match = XNWelcomeSearchEngineID(keyword, [rest valueForKey:@"identifier"]);
    for (NSUInteger i = 0; match && i < rest.count; ++i) {
      if ([rest[i].identifier isEqualToString:match]) {
        [sorted addObject:rest[i]];
        [rest removeObjectAtIndex:i];
        break;
      }
    }
  }
  [sorted addObjectsFromArray:rest];
  return sorted;
}

@implementation XNWelcomeRedirect
+ (instancetype)redirectWithHost:(NSString*)host profileID:(NSString*)profileID {
  XNWelcomeRedirect* redirect = [[XNWelcomeRedirect alloc] init];
  redirect->_host = [host copy];
  redirect->_profileID = [profileID copy];
  return redirect;
}
- (NSString*)description {
  return [NSString stringWithFormat:@"%@>%@", _host, _profileID];
}
@end

NSString* XNWelcomeRedirectHost(NSString* input) {
  NSString* text = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!text.length || [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
    return nil;
  }
  if (![text containsString:@"://"]) {
    // "mailto:someone@example.com" is not a site.
    if ([text containsString:@"@"]) return nil;
    text = [@"https://" stringByAppendingString:text];
  }
  NSURLComponents* parts = [NSURLComponents componentsWithString:text];
  NSString* scheme = parts.scheme.lowercaseString;
  if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
    return nil;
  }
  NSString* host = parts.host;
  if (@available(macOS 13.0, *)) {
    host = parts.encodedHost;  // Punycode, as a navigation's URL has it.
  }
  host = host.lowercaseString;
  if ([host hasSuffix:@"."]) host = [host substringToIndex:host.length - 1];
  if ([host hasPrefix:@"www."] && [[host substringFromIndex:4] containsString:@"."]) {
    host = [host substringFromIndex:4];
  }
  NSString* const kSite = @"([a-z0-9_]([a-z0-9_-]*[a-z0-9_])?\\.)+[a-z][a-z0-9-]*[a-z0-9]";
  return [[NSPredicate predicateWithFormat:@"SELF MATCHES %@", kSite] evaluateWithObject:host ?: @""] ? host : nil;
}

NSString* XNWelcomeRedirectPattern(NSString* host) {
  return [NSString stringWithFormat:@"^https?://([^/?#@]*@)?([^/?#@:]*\\.)?%@\\.?(:[0-9]+)?([/?#]|$)",
                                    [NSRegularExpression escapedPatternForString:host]];
}

static void ApplyPathfinder(XNWelcomeChoices* choices, XNPathfinderStore* store) {
  if (choices.pathfinderEnabled) store.enabled = choices.pathfinderEnabled.boolValue;
  if (choices.checkAccessAcrossProfiles) store.smartCheckEnabled = choices.checkAccessAcrossProfiles.boolValue;
  // Each goes on top, the more specific host last, so it matches first.
  NSArray<XNWelcomeRedirect*>* redirects = [choices.redirects
      sortedArrayWithOptions:NSSortStable
             usingComparator:^NSComparisonResult(XNWelcomeRedirect* a, XNWelcomeRedirect* b) {
               return [@([a.host componentsSeparatedByString:@"."].count)
                   compare:@([b.host componentsSeparatedByString:@"."].count)];
             }];
  for (XNWelcomeRedirect* redirect in redirects) {
    if (![store profileWithID:redirect.profileID]) continue;
    NSString* pattern = XNWelcomeRedirectPattern(redirect.host);
    BOOL present = NO;
    for (XNPathfinderRule* rule in store.rules) {
      present |= rule.mode == XNPathfinderMatchModeRegex && rule.action == XNPathfinderActionAuto &&
                 [rule.pattern isEqualToString:pattern] &&
                 [rule.targetProfileID isEqualToString:redirect.profileID];
    }
    if (present) continue;
    [store insertRule:[XNPathfinderRule ruleWithPattern:pattern
                                                   mode:XNPathfinderMatchModeRegex
                                          targetProfile:redirect.profileID
                                                 action:XNPathfinderActionAuto]
              atIndex:0];
  }
}

void XNApplyWelcomeChoices(XNWelcomeChoices* choices, id<XNBrowserModelProtocol> model) {
  if (!choices || !model) {
    return;
  }
  XNApplyAppearance(choices.appearance);

  // The same store, shell state and profile setting Settings writes.
  ApplyPathfinder(choices, XNPathfinderStore.shared);
  if (choices.sidebarPeek) {
    XNShellState.defaultPeekEnabled = choices.sidebarPeek.boolValue;
  }

  XNSpace* space = model.store.space;
  if (space && choices.spaceColors.count) {
    [model setBackgroundPoints:choices.spaceColors
                     patternID:space.patternID ?: @"none"
                patternOpacity:space.patternOpacity
                      forSpace:space];
  }

  // The connection first: turning it on records the consent the others need.
  NSArray<XNBrowserSettingKey>* known = XNBrowserSettingKeys();
  NSNumber* connection = choices.heliumServices[XNBrowserSettingHeliumServices];
  if (connection) {
    [model setBrowserSetting:XNBrowserSettingHeliumServices value:@(connection.boolValue)];
  }
  for (NSString* key in choices.heliumServices) {
    if (![key isEqualToString:XNBrowserSettingHeliumServices] && [known containsObject:key]) {
      [model setBrowserSetting:key value:@(choices.heliumServices[key].boolValue)];
    }
  }

  NSString* profileID = space.profileIdentifier;
  if (profileID.length && !model.privateWindow) {
    if (choices.archiveInterval) {
      [model setProfileSetting:XNProfileSettingArchiveInterval
                         value:choices.archiveInterval
                    forProfile:profileID
                    completion:nil];
    }
    NSString* keyword = choices.searchEngine.length ? choices.searchEngine : @"duckduckgo";
    __weak id<XNBrowserModelProtocol> weakModel = model;
    [model loadSettingsForProfile:profileID
                       completion:^(XNProfileSettings* settings, NSString* error) {
                         NSMutableArray<NSString*>* ids = [NSMutableArray array];
                         for (XNSearchEngineInfo* engine in settings.searchEngines) {
                           [ids addObject:engine.identifier];
                         }
                         NSString* engineID = XNWelcomeSearchEngineID(keyword, ids);
                         if (!engineID || settings.searchEngineManaged ||
                             [settings.defaultSearchEngineID isEqualToString:engineID]) {
                           return;
                         }
                         [weakModel setProfileSetting:XNProfileSettingDefaultSearchEngine
                                                value:engineID
                                           forProfile:profileID
                                           completion:nil];
                       }];
  }

  if (space && !model.privateWindow && choices.appURLs.count) {
    XNTab* shown = space.selectedFavorite;
    XNTab* active = (space.activeIndex >= 0 && space.activeIndex < (NSInteger)space.tabs.count)
                        ? space.tabs[space.activeIndex]
                        : nil;
    NSMutableSet<NSString*>* present = [NSMutableSet set];
    for (XNTab* favorite in space.favorites) {
      if (favorite.url) [present addObject:favorite.url];
    }
    for (NSString* url in choices.appURLs) {
      if ((NSInteger)space.favorites.count >= kXNMaxFavorites) {
        break;
      }
      if ([present containsObject:url]) {
        continue;
      }
      XNTab* tab = [model addNewTabWithURL:url];
      if (tab && [model addTabToFavorites:tab atIndex:-1]) {
        [present addObject:url];
      }
    }
    // The page shown before stays shown (adding selects each new favorite).
    if (shown) {
      [model selectFavorite:shown];
    } else if (active) {
      [model selectTab:active];
    }
  }

  if (choices.makeDefaultBrowser) {
    [model makeDefaultBrowser:^(XNDefaultBrowserState state){
    }];
  }
}
