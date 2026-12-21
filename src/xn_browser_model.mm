// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

#include <algorithm>

NSString* const XNNewTabURL = @"xenon://newtab";

NSNotificationName const XNBrowserModelSettingsDidChangeNotification =
    @"XNBrowserModelSettingsDidChangeNotification";

XNBrowserSettingKey const XNBrowserSettingHeliumServices = @"helium.services.enabled";
XNBrowserSettingKey const XNBrowserSettingExtensionProxy = @"helium.services.ext_proxy";
XNBrowserSettingKey const XNBrowserSettingBangs = @"helium.services.bangs";
XNBrowserSettingKey const XNBrowserSettingFilterLists = @"helium.services.ublock_assets";
XNBrowserSettingKey const XNBrowserSettingServicesInstance = @"helium.services.origin_override";
XNBrowserSettingKey const XNBrowserSettingGlobalPrivacyControl = @"helium.global_privacy_control";
XNBrowserSettingKey const XNBrowserSettingFingerprintNoise = @"helium.noise.enabled";
XNBrowserSettingKey const XNBrowserSettingHistorySuggestions =
    @"helium.omnibox.autocomplete.history_enabled";
XNBrowserSettingKey const XNBrowserSettingBookmarkSuggestions =
    @"helium.omnibox.autocomplete.bookmark_enabled";
XNBrowserSettingKey const XNBrowserSettingCrashReporting = @"helium.crash_reporting.mode";
NSNotificationName const XNBrowserSettingsDidChangeNotification = @"XNBrowserSettingsDidChangeNotification";

NSArray<XNBrowserSettingKey>* XNBrowserSettingKeys(void) {
  return @[
    XNBrowserSettingHeliumServices, XNBrowserSettingExtensionProxy, XNBrowserSettingBangs,
    XNBrowserSettingFilterLists, XNBrowserSettingServicesInstance, XNBrowserSettingGlobalPrivacyControl,
    XNBrowserSettingFingerprintNoise, XNBrowserSettingHistorySuggestions,
    XNBrowserSettingBookmarkSuggestions, XNBrowserSettingCrashReporting
  ];
}

const NSTimeInterval XNArchiveIntervalDefault = 12 * 60 * 60;
const NSInteger kXNMaxFavorites = 12;

namespace {

NSColor* ColorForHost(NSString* host) {
  static NSArray<NSColor*>* palette;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    palette = @[
      XNHex(0x0a84ff, 1), XNHex(0x34c759, 1), XNHex(0xff9f0a, 1),
      XNHex(0xaf52de, 1), XNHex(0xff375f, 1), XNHex(0x5ac8fa, 1),
      XNHex(0x5856d6, 1), XNHex(0xffcc00, 1)
    ];
  });
  NSUInteger h = 0;
  for (NSUInteger i = 0; i < host.length; ++i) {
    h = h * 31 + [host characterAtIndex:i];
  }
  return palette[h % palette.count];
}

NSString* NormalizeInput(NSString* input) {
  NSString* text = [input stringByTrimmingCharactersInSet:
                              NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (text.length == 0) {
    return nil;
  }
  if ([text containsString:@"://"]) {
    return text;
  }
  BOOL looksLikeHost = ![text containsString:@" "] &&
                       ([text containsString:@"."] ||
                        [text hasPrefix:@"localhost"]);
  if (looksLikeHost) {
    return [@"https://" stringByAppendingString:text];
  }
  NSString* q = [text stringByAddingPercentEncodingWithAllowedCharacters:
                          NSCharacterSet.URLQueryAllowedCharacterSet];
  return [@"https://duckduckgo.com/?q=" stringByAppendingString:q];
}

}  // namespace

BOOL XNInputLooksLikeURL(NSString* input) {
  NSString* text = [input stringByTrimmingCharactersInSet:
                              NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (text.length == 0) {
    return NO;
  }
  return [text containsString:@"://"] ||
         (![text containsString:@" "] &&
          ([text containsString:@"."] || [text hasPrefix:@"localhost"]));
}

NSString* XNURLForInput(NSString* input) {
  return NormalizeInput(input);
}

static const struct {
  const char* name;
  CGFloat r, g, b;
} kSpaceColors[] = {
    {"Red", 0.96, 0.36, 0.36},    {"Orange", 0.98, 0.60, 0.25},
    {"Yellow", 0.96, 0.80, 0.28}, {"Green", 0.35, 0.78, 0.48},
    {"Teal", 0.30, 0.76, 0.76},   {"Blue", 0.33, 0.55, 0.96},
    {"Purple", 0.62, 0.46, 0.95}, {"Pink", 0.95, 0.46, 0.72},
};

NSInteger XNSpaceColorCount(void) {
  return (NSInteger)(sizeof(kSpaceColors) / sizeof(kSpaceColors[0]));
}

NSColor* XNSpaceColorForIndex(NSInteger index) {
  if (index < 1 || index > XNSpaceColorCount()) {
    return nil;
  }
  const auto& c = kSpaceColors[index - 1];
  return [NSColor colorWithSRGBRed:c.r green:c.g blue:c.b alpha:1];
}

NSArray<NSColor*>* XNCleanBackgroundPoints(NSArray<NSColor*>* points) {
  NSMutableArray* clean = [NSMutableArray array];
  for (NSColor* c in points) {
    NSColor* s = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (s && clean.count < 3) {
      [clean addObject:s];
    }
  }
  return clean;
}

NSString* XNCleanPatternID(NSString* patternID) {
  return patternID.length && [XNSpacePattern isValidPatternID:patternID]
             ? patternID
             : @"none";
}

CGFloat XNCleanPatternOpacity(CGFloat opacity) {
  return std::min<CGFloat>(1, std::max<CGFloat>(0, opacity));
}

uint32_t XNCleanBackgroundSeed(long long seed) {
  return seed > 0 && seed <= 0x7fffffffLL ? static_cast<uint32_t>(seed) : 0;
}

NSDictionary<NSString*, id>* XNSpaceLookDictionary(XNSpace* space) {
  NSMutableDictionary<NSString*, id>* d = [NSMutableDictionary dictionary];
  if (space.backgroundPoints.count) {
    NSMutableArray<NSString*>* hexes = [NSMutableArray array];
    for (NSColor* c in space.backgroundPoints) {
      [hexes addObject:XNHexStringForColor(c)];
    }
    d[@"bg_points"] = hexes;
    d[@"bg_pattern"] = space.patternID ?: @"none";
    d[@"bg_pattern_opacity"] = @(space.patternOpacity);
    d[@"bg_seed"] = @(space.backgroundSeed);
  }
  d[@"glass_level"] = @(space.glassLevel);
  d[@"panel_blur"] = @(space.panelBlur);
  return d;
}

void XNApplySpaceLookDictionary(XNSpace* space, NSDictionary<NSString*, id>* d) {
  NSMutableArray<NSColor*>* points = [NSMutableArray array];
  id list = d[@"bg_points"];
  if ([list isKindOfClass:NSArray.class]) {
    for (id hex in list) {
      NSColor* c = [hex isKindOfClass:NSString.class] ? XNColorFromHexString(XNMigratedSpaceHex(hex)) : nil;
      if (c) {
        [points addObject:c];
      }
    }
  }
  space.backgroundPoints = XNCleanBackgroundPoints(points);
  id pattern = d[@"bg_pattern"];
  space.patternID = XNCleanPatternID([pattern isKindOfClass:NSString.class] ? pattern : nil);
  id opacity = d[@"bg_pattern_opacity"];
  space.patternOpacity = XNCleanPatternOpacity(
      [opacity isKindOfClass:NSNumber.class] ? [opacity doubleValue] : 0.75);
  // No "bg_seed": saved before seeds; 0 keeps the old tiled look.
  id seed = d[@"bg_seed"];
  space.backgroundSeed =
      XNCleanBackgroundSeed([seed isKindOfClass:NSNumber.class] ? [seed longLongValue] : 0);
  id glass = d[@"glass_level"];
  space.glassLevel =
      XNCleanGlassLevel([glass isKindOfClass:NSNumber.class] ? [glass doubleValue] : 0.75);
  id blur = d[@"panel_blur"];
  space.panelBlur =
      XNCleanPanelBlur([blur isKindOfClass:NSNumber.class] ? [blur doubleValue] : 0.75);
}

CGFloat XNCleanGlassLevel(CGFloat level) {
  return std::min<CGFloat>(1, std::max<CGFloat>(0, level));
}

CGFloat XNCleanPanelBlur(CGFloat blur) {
  return std::min<CGFloat>(1, std::max<CGFloat>(0, blur));
}

NSString* XNSpaceColorNameForIndex(NSInteger index) {
  if (index < 1 || index > XNSpaceColorCount()) {
    return @"None";
  }
  return @(kSpaceColors[index - 1].name);
}

NSColor* XNFaviconColorForURL(NSString* url) {
  return ColorForHost([NSURL URLWithString:url].host ?: url);
}

#pragma mark - XNHistoryEntry

@implementation XNHistoryEntry
@end

#pragma mark - XNTab

@implementation XNTab

+ (instancetype)tabWithTitle:(NSString*)title
                         url:(NSString*)url
                faviconColor:(NSColor*)color {
  XNTab* tab = [[XNTab alloc] init];
  tab.title = title;
  tab.url = url;
  tab.faviconColor = color;
  return tab;
}

- (instancetype)init {
  if ((self = [super init])) {
    _backStack = [NSMutableArray array];
    _forwardStack = [NSMutableArray array];
    _lastActiveDate = [NSDate date];
  }
  return self;
}

- (BOOL)isNewTabPage {
  return [_url isEqualToString:XNNewTabURL];
}

- (void)setUrl:(NSString*)url {
  _url = [url copy];
  if ([_url isEqualToString:XNNewTabURL]) {
    _securityState = XNSecurityStateNone;
  } else if ([_url hasPrefix:@"https://"]) {
    _securityState = XNSecurityStateSecure;
  } else if ([_url hasPrefix:@"http://"]) {
    _securityState = XNSecurityStateWarning;
  } else {
    _securityState = XNSecurityStateNeutral;
  }
}

- (BOOL)canGoBack {
  return _canGoBack || _backStack.count > 0;
}

- (BOOL)canGoForward {
  return _canGoForward || _forwardStack.count > 0;
}

- (BOOL)showsMuteControl {
  // A muted tab keeps its control (the way back to sound) after it falls silent.
  return _audible || _muted;
}

- (BOOL)showsPlaybackControl {
  return _mediaPlaybackState != XNMediaPlaybackStateNone;
}

@end

#pragma mark - XNExtensionAction / XNDownloadItem

@implementation XNExtensionAction
@end

@implementation XNDownloadItem

- (instancetype)init {
  if ((self = [super init])) {
    _timeRemaining = -1;
  }
  return self;
}

- (double)fraction {
  if (_state == XNDownloadStateComplete) {
    return 1;
  }
  if (_totalBytes <= 0) {
    return -1;
  }
  return MIN(1.0, MAX(0.0, (double)_receivedBytes / (double)_totalBytes));
}

@end

#pragma mark - XNSpace

@implementation XNSpace

- (instancetype)init {
  if ((self = [super init])) {
    _tabs = [NSMutableArray array];
    _favorites = [NSMutableArray array];
    _activeIndex = -1;
    _emoji = @"✨";
    _backgroundPoints = @[];
    _patternID = @"none";
    _patternOpacity = 0.75;
    _glassLevel = 0.75;
    _panelBlur = 0.75;
  }
  return self;
}

- (NSInteger)pinnedCount {
  NSInteger n = 0;
  for (XNTab* tab in _tabs) {
    if (!tab.pinned) {
      break;
    }
    ++n;
  }
  return n;
}

@end

#pragma mark - Profiles

NSString* const XNProfilePagePrivacy = @"privacy";
NSString* const XNProfilePagePasswords = @"passwords";
NSString* const XNProfilePagePayments = @"payments";
NSString* const XNProfilePageNotifications = @"content/notifications";
NSString* const XNProfilePageClearBrowsingData = @"clearBrowserData";
NSString* const XNProfilePageSearchEngines = @"searchEngines";

@implementation XNProfileInfo

- (instancetype)init {
  if ((self = [super init])) {
    _identifier = @"";
    _name = @"";
  }
  return self;
}

@end

@implementation XNSearchEngineInfo

+ (instancetype)engineWithIdentifier:(NSString*)identifier name:(NSString*)name {
  XNSearchEngineInfo* e = [[XNSearchEngineInfo alloc] init];
  e.identifier = identifier;
  e.name = name;
  return e;
}

@end

@implementation XNProfileSettings

- (instancetype)init {
  if ((self = [super init])) {
    _profileID = @"";
    _searchEngines = @[];
    _searchSuggestEnabled = YES;
    _archiveInterval = XNArchiveIntervalDefault;
  }
  return self;
}

- (id)copyWithZone:(NSZone*)zone {
  XNProfileSettings* c = [[XNProfileSettings alloc] init];
  c.profileID = _profileID;
  c.searchEngines = _searchEngines;
  c.defaultSearchEngineID = _defaultSearchEngineID;
  c.searchEngineManaged = _searchEngineManaged;
  c.searchSuggestEnabled = _searchSuggestEnabled;
  c.archiveInterval = _archiveInterval;
  c.downloadDirectory = _downloadDirectory;
  return c;
}

@end
