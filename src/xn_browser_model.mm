// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

#include <algorithm>

NSString* const XNNewTabURL = @"xenon://newtab";
// The sidebar visible / peek values of one browser: every model of that
// browser (one per Space / window) points at the same group.
@interface XNSidebarSettingsGroup : NSObject
@property(nonatomic) BOOL visible;
@property(nonatomic) BOOL peek;
@property(nonatomic, strong) NSHashTable<XNBrowserModel*>* models;
@end
@implementation XNSidebarSettingsGroup
- (instancetype)init {
  if ((self = [super init])) {
    _visible = YES;
    _peek = YES;
    _models = [NSHashTable weakObjectsHashTable];
  }
  return self;
}
@end

NSNotificationName const XNBrowserModelSettingsDidChangeNotification =
    @"XNBrowserModelSettingsDidChangeNotification";

const NSTimeInterval XNArchiveIntervalDefault = 12 * 60 * 60;
const NSInteger kXNMaxFavorites = 12;

namespace {

NSString* const kArchiveIntervalDefaultsKey = @"XNArchiveInterval";
constexpr NSTimeInterval kArchiveCheckSeconds = 30;
constexpr NSUInteger kMaxArchivedTabs = 50;

// Fake page load time so the loading UI (throbber, stop button) is visible.
constexpr NSTimeInterval kFakeLoadSeconds = 0.7;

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

NSString* TitleForURL(NSString* url) {
  static NSDictionary<NSString*, NSString*>* known;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    known = @{
      @"https://github.com/imputnet/helium" : @"imputnet/helium — GitHub",
      @"https://developer.apple.com/design/liquid-glass" :
          @"Liquid Glass — Apple Developer",
      @"https://source.chromium.org/chromium" : @"Chromium Code Search",
      @"https://www.figma.com/design/xenon" : @"Figma — Xenon Browser UI",
      @"https://news.ycombinator.com" : @"Hacker News",
      @"https://www.youtube.com" : @"YouTube",
      @"https://mail.google.com" : @"Gmail",
      @"https://github.com" : @"GitHub",
      @"https://discord.com/app" : @"Discord",
    };
  });
  if (known[url]) {
    return known[url];
  }
  NSURLComponents* c = [NSURLComponents componentsWithString:url];
  if ([c.host hasSuffix:@"duckduckgo.com"]) {
    for (NSURLQueryItem* item in c.queryItems) {
      if ([item.name isEqualToString:@"q"]) {
        return [NSString stringWithFormat:@"%@ at DuckDuckGo", item.value];
      }
    }
  }
  return c.host ?: url;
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
      NSColor* c = [hex isKindOfClass:NSString.class] ? XNColorFromHexString(hex) : nil;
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

@interface XNTab ()
- (XNTab*)copyTab;
@end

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

- (XNTab*)copyTab {
  XNTab* tab = [XNTab tabWithTitle:_title url:_url faviconColor:_faviconColor];
  tab.bookmarked = _bookmarked;  // A duplicate is never pinned.
  [tab.backStack addObjectsFromArray:_backStack];
  [tab.forwardStack addObjectsFromArray:_forwardStack];
  return tab;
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
    _tabHistory = [NSMutableArray array];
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
    _spaceNames = @[];
  }
  return self;
}

- (NSInteger)spaceCount {
  return (NSInteger)_spaceNames.count;
}

- (NSString*)spaceCountText {
  NSInteger n = self.spaceCount;
  return n == 1 ? @"1 Space" : [NSString stringWithFormat:@"%ld Spaces", (long)n];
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

#pragma mark - XNBrowserModel

BOOL XNIsPrivateModel(id<XNBrowserModelProtocol> model) {
  return [model respondsToSelector:@selector(isPrivateWindow)] &&
         model.privateWindow;
}

@interface XNBrowserModel ()
// The engine's live state: what its events report to |store|.
@property(nonatomic, readonly) NSArray<XNSpace*>* spaces;
@property(nonatomic, readonly) NSInteger currentSpaceIndex;
@property(nonatomic, readonly) XNSpace* currentSpace;
@property(nonatomic, readonly) NSArray<XNTab*>* favorites;
@property(nonatomic, readonly, nullable) XNTab* activeTab;
@property(nonatomic, readonly, nullable) XNTab* selectedFavorite;
@property(nonatomic, readonly) NSArray<XNTab*>* archivedTabs;
@property(nonatomic, readonly) NSArray<XNExtensionAction*>* extensionActions;
@property(nonatomic, readonly) NSArray<XNDownloadItem*>* downloads;
@end

@implementation XNBrowserModel {
  XNSpaceStore* _store;
  // Tabs paused by -togglePlayPauseForTab: that were audible (resuming makes
  // them audible again).
  NSHashTable<XNTab*>* _silencedByPause;
  // Stand-in profiles: space profile id -> cookie name -> value.
  NSMutableDictionary<NSString*, NSMutableDictionary<NSString*, NSString*>*>* _cookieJars;
  NSInteger _currentSpaceIndex;
  NSMutableArray<XNSpace*>* _spaces;
  NSMutableArray<XNTab*>* _archivedTabs;
  NSMutableArray<XNHistoryEntry*>* _history;
  // The tab last seen as active, to stamp |lastActiveDate| on changes.
  XNTab* _trackedActive;
  // Set by `--archive-after=`; wins over the persisted value.
  NSTimeInterval _archiveOverride;
  BOOL _hasArchiveOverride;
  NSMutableArray<XNExtensionAction*>* _extensions;
  NSMutableArray<XNDownloadItem*>* _downloads;
  // Settings (in memory; the archive interval is in NSUserDefaults).
  XNSidebarSettingsGroup* _settingsGroup;  // Shared by models of one browser.
  XNStartupBehavior _startupBehavior;
  NSMutableArray<NSNumber*>* _executedCommands;
  NSString* _lastOpenedSettingsPage;
  NSInteger _activeZoomPercent;
  // Stand-in profiles (one per space): display names, emoji and settings,
  // keyed by |profileIdentifier|.
  NSMutableDictionary<NSString*, NSString*>* _profileNames;
  NSMutableDictionary<NSString*, NSString*>* _profileEmojis;
  NSMutableDictionary<NSString*, XNProfileSettings*>* _profileSettings;
  NSString* _lastOpenedSettingsProfile;
  // Spaces, most recently shown first (shared profiles: a profile's "own"
  // Space is its most recent one).
  NSMutableArray<XNSpace*>* _recentSpaces;
}

@synthesize failingProfileIDs = _failingProfileIDs;
@synthesize asyncProfileLoading = _asyncProfileLoading;

+ (instancetype)sampleModel {
  XNBrowserModel* model = [[XNBrowserModel alloc] init];

  XNSpace* work = [[XNSpace alloc] init];
  work.name = @"Work";
  work.profileIdentifier = @"mock-profile-work";
  work.emoji = @"💼";
  [work.tabs addObjectsFromArray:@[
    [XNTab tabWithTitle:@"imputnet/helium — GitHub"
                    url:@"https://github.com/imputnet/helium"
           faviconColor:XNHex(0x24292f, 1)],
    [XNTab tabWithTitle:@"Figma — Xenon Browser UI"
                    url:@"https://www.figma.com/design/xenon"
           faviconColor:XNHex(0xa259ff, 1)],
    [XNTab tabWithTitle:@"Liquid Glass — Apple Developer"
                    url:@"https://developer.apple.com/design/liquid-glass"
           faviconColor:XNHex(0x0a84ff, 1)],
    [XNTab tabWithTitle:@"Chromium Code Search"
                    url:@"https://source.chromium.org/chromium"
           faviconColor:XNHex(0x4285f4, 1)],
    [XNTab tabWithTitle:@"Hacker News"
                    url:@"https://news.ycombinator.com"
           faviconColor:XNHex(0xff6600, 1)],
    [XNTab tabWithTitle:@"YouTube"
                    url:@"https://www.youtube.com"
           faviconColor:XNHex(0xff0000, 1)],
  ]];
  work.tabs[0].bookmarked = YES;
  work.tabs[0].pinned = YES;
  work.tabs[1].pinned = YES;
  [work.tabs[0].backStack addObject:@"https://github.com"];
  work.activeIndex = 0;

  XNSpace* personal = [[XNSpace alloc] init];
  personal.name = @"Personal";
  personal.profileIdentifier = @"mock-profile-personal";
  personal.emoji = @"🏠";
  [personal.tabs addObjectsFromArray:@[
    [XNTab tabWithTitle:@"Hacker News"
                    url:@"https://news.ycombinator.com"
           faviconColor:XNHex(0xff6600, 1)],
    [XNTab tabWithTitle:@"YouTube"
                    url:@"https://www.youtube.com"
           faviconColor:XNHex(0xff0000, 1)],
  ]];
  personal.activeIndex = 0;

  XNSpace* research = [[XNSpace alloc] init];
  research.name = @"Research";
  research.profileIdentifier = @"mock-profile-research";
  research.emoji = @"🔬";
  [research.tabs addObject:[XNTab tabWithTitle:@"Chromium Code Search"
                                           url:@"https://source.chromium.org/chromium"
                                  faviconColor:XNHex(0x4285f4, 1)]];
  research.activeIndex = 0;

  [model->_spaces addObjectsFromArray:@[ work, personal, research ]];
  [work.favorites addObjectsFromArray:@[
    [XNTab tabWithTitle:@"Gmail"
                    url:@"https://mail.google.com"
           faviconColor:XNHex(0xea4335, 1)],
    [XNTab tabWithTitle:@"GitHub"
                    url:@"https://github.com"
           faviconColor:XNHex(0x24292f, 1)],
    [XNTab tabWithTitle:@"YouTube"
                    url:@"https://www.youtube.com"
           faviconColor:XNHex(0xff0000, 1)],
    [XNTab tabWithTitle:@"Discord"
                    url:@"https://discord.com/app"
           faviconColor:XNHex(0x5865f2, 1)],
  ]];
  for (XNTab* fav in work.favorites) {
    fav.isFavorite = YES;
    fav.homeURL = fav.url;
    fav.homeTitle = fav.title;
  }
  [model emit:XNSpaceEventRefresh tabs:@[]];
  return model;
}

+ (instancetype)emptyModel {
  XNBrowserModel* sample = [self sampleModel];
  XNBrowserModel* model = [[XNBrowserModel alloc] init];
  XNSpace* work = [[XNSpace alloc] init];
  [work.favorites addObjectsFromArray:sample.spaces.firstObject.favorites];
  work.name = @"Work";
  work.profileIdentifier = @"mock-profile-work";
  work.emoji = @"💼";
  [model->_spaces addObject:work];
  [work.tabs addObject:[XNTab tabWithTitle:@"New Tab"
                                       url:XNNewTabURL
                              faviconColor:XNHex(0x8e8e93, 1)]];
  work.activeIndex = 0;
  [model emit:XNSpaceEventRefresh tabs:@[]];
  return model;
}

+ (instancetype)privateModel {
  XNBrowserModel* model = [[XNBrowserModel alloc] init];
  model->_privateWindow = YES;
  XNSpace* space = [[XNSpace alloc] init];
  space.name = @"Private";
  space.emoji = @"🕶️";
  [model->_spaces addObject:space];
  [space.tabs addObject:[XNTab tabWithTitle:@"New Tab"
                                        url:XNNewTabURL
                               faviconColor:XNHex(0x8e8e93, 1)]];
  space.activeIndex = 0;
  [model emit:XNSpaceEventRefresh tabs:@[]];
  return model;
}

- (instancetype)init {
  if ((self = [super init])) {
    _store = [[XNSpaceStore alloc] initWithEngine:self];
    _spaces = [NSMutableArray array];
    _archivedTabs = [NSMutableArray array];
    _settingsGroup = [[XNSidebarSettingsGroup alloc] init];
    [_settingsGroup.models addObject:self];
    _mockDefaultBrowserState = XNDefaultBrowserStateNotDefault;
    _executedCommands = [NSMutableArray array];
    _activeZoomPercent = 100;
    _profileNames = [NSMutableDictionary dictionary];
    _profileEmojis = [NSMutableDictionary dictionary];
    _profileSettings = [NSMutableDictionary dictionary];
    [self populateMockExtensionsAndDownloads];
    for (NSString* arg in NSProcessInfo.processInfo.arguments) {
      if ([arg hasPrefix:@"--archive-after="]) {
        _archiveOverride = [[arg substringFromIndex:16] doubleValue];
        _hasArchiveOverride = YES;
      }
    }
    __weak XNBrowserModel* weakSelf = self;
    [NSTimer scheduledTimerWithTimeInterval:kArchiveCheckSeconds
                                    repeats:YES
                                      block:^(NSTimer* timer) {
                                        if (weakSelf) {
                                          [weakSelf archiveInactiveTabs];
                                        } else {
                                          [timer invalidate];
                                        }
                                      }];
  }
  return self;
}

- (NSArray<XNTab*>*)archivedTabs {
  return _archivedTabs;
}

// The persisted value (NSUserDefaults), shared by profiles that never set
// their own.
- (NSTimeInterval)storedArchiveInterval {
  NSNumber* stored =
      [NSUserDefaults.standardUserDefaults objectForKey:kArchiveIntervalDefaultsKey];
  return stored ? stored.doubleValue : XNArchiveIntervalDefault;
}

// The current space's profile's value (each stand-in profile has its own once
// set, as Chromium's per-profile pref).
- (NSTimeInterval)archiveInterval {
  if (_hasArchiveOverride) {
    return _archiveOverride;
  }
  NSString* pid = _privateWindow ? nil : [self profileIDOfSpace:self.currentSpace];
  XNProfileSettings* own = pid ? _profileSettings[pid] : nil;
  return own ? own.archiveInterval : [self storedArchiveInterval];
}

- (void)setArchiveInterval:(NSTimeInterval)interval {
  _hasArchiveOverride = NO;
  [NSUserDefaults.standardUserDefaults setDouble:MAX(0, interval)
                                          forKey:kArchiveIntervalDefaultsKey];
  NSString* pid = _privateWindow ? nil : [self profileIDOfSpace:self.currentSpace];
  if (pid) {
    [self settingsRecordForProfile:pid].archiveInterval = MAX(0, interval);
  }
}

- (void)archiveInactiveTabs {
  NSTimeInterval interval = self.archiveInterval;
  if (interval <= 0) {
    return;
  }
  NSDate* cutoff = [NSDate dateWithTimeIntervalSinceNow:-interval];
  XNTab* active = [self spaceActiveTab];
  NSMutableArray<XNTab*>* archived = [NSMutableArray array];
  for (XNSpace* space in _spaces) {
    NSIndexSet* stale = [space.tabs indexesOfObjectsPassingTest:^BOOL(
                             XNTab* tab, NSUInteger, BOOL*) {
      return !tab.pinned && tab != active &&
             [tab.lastActiveDate compare:cutoff] == NSOrderedAscending;
    }];
    if (stale.count == 0) {
      continue;
    }
    // Keep the space's active tab selected (or its neighbour, when the
    // active tab of a background space is itself archived).
    NSInteger oldActive = space.activeIndex;
    NSInteger removedBefore =
        oldActive < 0 ? 0 : [stale countOfIndexesInRange:NSMakeRange(0, oldActive)];
    BOOL activeSurvives = oldActive >= 0 && ![stale containsIndex:oldActive];
    [archived addObjectsFromArray:[space.tabs objectsAtIndexes:stale]];
    [space.tabs removeObjectsAtIndexes:stale];
    for (XNTab* t in archived) {
      if (!t.archivedFromSpace) t.archivedFromSpace = space;
    }
    NSInteger count = space.tabs.count;
    if (count == 0 || oldActive < 0) {
      space.activeIndex = -1;
    } else {
      NSInteger next = oldActive - removedBefore;
      space.activeIndex = activeSurvives ? next : MIN(next, count - 1);
    }
  }
  if (archived.count == 0) {
    return;
  }
  [archived sortUsingComparator:^NSComparisonResult(XNTab* a, XNTab* b) {
    return [b.lastActiveDate compare:a.lastActiveDate];
  }];
  [_archivedTabs replaceObjectsInRange:NSMakeRange(0, 0)
                  withObjectsFromArray:archived];
  if (_archivedTabs.count > kMaxArchivedTabs) {
    [_archivedTabs removeObjectsInRange:NSMakeRange(
                                            kMaxArchivedTabs,
                                            _archivedTabs.count - kMaxArchivedTabs)];
  }
  [self notify];
}

- (void)archiveTab:(XNTab*)tab {
  if (tab.pinned || tab.isFavorite) {
    return;
  }
  for (XNSpace* space in _spaces) {
    NSUInteger index = [space.tabs indexOfObjectIdenticalTo:tab];
    if (index == NSNotFound) {
      continue;
    }
    [space.tabs removeObjectAtIndex:index];
    tab.archivedFromSpace = space;
    NSInteger count = space.tabs.count;
    if (count == 0) {
      space.activeIndex = -1;
    } else if (space.activeIndex > (NSInteger)index ||
               space.activeIndex >= count) {
      space.activeIndex = MIN(MAX(space.activeIndex - 1, 0), count - 1);
    }
    [_archivedTabs insertObject:tab atIndex:0];
    [self notify];
    return;
  }
}

- (void)restoreArchivedTabAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_archivedTabs.count) {
    return;
  }
  XNTab* tab = _archivedTabs[index];
  [_archivedTabs removeObjectAtIndex:index];
  tab.archivedFromSpace = nil;
  XNSpace* space = self.currentSpace;
  [space.tabs addObject:tab];
  space.activeIndex = space.tabs.count - 1;
  self.currentSpace.selectedFavorite = nil;
  [self notify];
}

- (NSArray<XNSpace*>*)spaces {
  return _spaces;
}

- (NSInteger)currentSpaceIndex {
  return _currentSpaceIndex;
}

// The current space's favorites (each space owns its own list).
- (NSArray<XNTab*>*)favorites {
  return self.currentSpace.favorites;
}

- (XNSpace*)currentSpace {
  return _spaces[_currentSpaceIndex];
}

- (XNTab*)selectedFavorite {
  return self.currentSpace.selectedFavorite;
}

- (XNTab*)spaceActiveTab {
  XNSpace* space = self.currentSpace;
  if (space.activeIndex < 0 || space.activeIndex >= (NSInteger)space.tabs.count) {
    return nil;
  }
  return space.tabs[space.activeIndex];
}

- (XNTab*)activeTab {
  if (self.currentSpace.selectedFavorite) {
    return self.currentSpace.selectedFavorite;
  }
  return [self spaceActiveTab];
}

- (void)notify {
  // Every change that can move the active tab funnels through here.
  [self noteCurrentSpaceShown];
  XNTab* active = self.activeTab;
  if (active != _trackedActive) {
    NSDate* now = [NSDate date];
    _trackedActive.lastActiveDate = now;
    active.lastActiveDate = now;
    [self recordTabHistoryFrom:_trackedActive to:active];
    _trackedActive = active;
  }
  [self emit:XNSpaceEventStructure tabs:@[]];
}

- (XNSpaceStore*)store {
  return _store;
}

// Reports the live state to the store (xn_space_store.h); it reads only what
// the event's kind changes.
- (void)emit:(XNSpaceEventKind)kind tabs:(NSArray<XNTab*>*)tabs {
  XNSpaceEvent* event = [[XNSpaceEvent alloc] init];
  event.kind = kind;
  event.spaces = _spaces;
  event.currentSpaceIndex = _currentSpaceIndex;
  event.favorites = self.favorites;
  event.activeTab = self.activeTab;
  event.archivedTabs = _archivedTabs;
  event.tabs = tabs;
  event.extensionActions = self.extensionActions;
  event.downloads = _downloads;
  [_store apply:event];
}

#pragma mark Tab history

// The tab that stops being shown goes to the front of its space's history
// (most recent first); the one that becomes shown leaves it.
- (void)recordTabHistoryFrom:(XNTab*)old to:(XNTab*)now {
  for (XNSpace* space in _spaces) {
    if (now) {
      [space.tabHistory removeObjectIdenticalTo:now];
    }
    if (old && !old.isFavorite && [space.tabs containsObject:old]) {
      [space.tabHistory removeObjectIdenticalTo:old];
      [space.tabHistory insertObject:old atIndex:0];
      if (space.tabHistory.count > 50) {
        [space.tabHistory removeLastObject];
      }
    }
  }
}

// The most recent history tab of |space| that is still open and loaded.
- (XNTab*)historyTabInSpace:(XNSpace*)space excluding:(XNTab*)excluded {
  for (XNTab* tab in space.tabHistory) {
    if (tab != excluded && !tab.unloaded && [space.tabs containsObject:tab]) {
      return tab;
    }
  }
  return nil;
}

#pragma mark Stand-in profiles

- (NSMutableDictionary<NSString*, NSString*>*)jarForSpace:(XNSpace*)space
                                                   create:(BOOL)create {
  NSString* key = space.profileIdentifier;
  if (!key) {
    return nil;
  }
  if (!_cookieJars) {
    _cookieJars = [NSMutableDictionary dictionary];
  }
  NSMutableDictionary* jar = _cookieJars[key];
  if (!jar && create) {
    jar = [NSMutableDictionary dictionary];
    _cookieJars[key] = jar;
  }
  return jar;
}

- (NSDictionary<NSString*, NSString*>*)cookiesForSpace:(XNSpace*)space {
  return [[self jarForSpace:space create:NO] copy] ?: @{};
}

- (void)setCookie:(NSString*)name value:(NSString*)value inSpace:(XNSpace*)space {
  if (name.length) {
    [self jarForSpace:space create:YES][name] = value ?: @"";
  }
}

#pragma mark Spaces

- (void)selectSpaceAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_spaces.count ||
      index == _currentSpaceIndex) {
    return;
  }
  _currentSpaceIndex = index;
  [self notify];
}

- (void)addSpaceNamed:(NSString*)name {
  [self addSpaceNamed:name emoji:@"✨"];
}

- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji {
  [self addSpaceNamed:name emoji:emoji profile:nil];
}

- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji profile:(NSString*)profileID {
  if (_privateWindow) {
    return;  // One space only.
  }
  XNSpace* space = [[XNSpace alloc] init];
  // In an existing (stand-in) profile: its cookie jar is shared. Else a new
  // profile.
  space.profileIdentifier =
      profileID.length && [self spaceOfProfile:profileID]
          ? [profileID copy]
          : [NSString stringWithFormat:@"mock-profile-%@", NSUUID.UUID.UUIDString];
  space.name = name;
  space.emoji = emoji.length ? emoji : @"✨";
  [_spaces addObject:space];
  _currentSpaceIndex = _spaces.count - 1;
  [self addNewTabWithURL:nil];
}

- (BOOL)canDeleteSpace:(XNSpace*)space {
  return !_privateWindow && space && [_spaces containsObject:space] && _spaces.count > 1;
}

- (void)deleteSpace:(XNSpace*)space {
  if (![self canDeleteSpace:space]) {
    return;
  }
  NSInteger index = (NSInteger)[_spaces indexOfObjectIdenticalTo:space];
  NSInteger current = _currentSpaceIndex;
  // Archived tabs that came from it go with it.
  NSIndexSet* gone = [_archivedTabs indexesOfObjectsPassingTest:^BOOL(XNTab* t, NSUInteger, BOOL*) {
    return t.archivedFromSpace == space;
  }];
  [_archivedTabs removeObjectsAtIndexes:gone];
  [_spaces removeObjectAtIndex:index];  // Tabs, pinned tabs, favorites with it.
  [_recentSpaces removeObjectIdenticalTo:space];
  if (space.profileIdentifier && ![self spaceOfProfile:space.profileIdentifier]) {
    // Its profile's last Space: the profile's data goes too.
    [_cookieJars removeObjectForKey:space.profileIdentifier];
  }
  if (index == current) {
    _currentSpaceIndex = index > 0 ? index - 1 : 0;  // Previous, else the next.
  } else if (index < current) {
    _currentSpaceIndex = current - 1;
  }
  [self notify];
}

- (BOOL)canMoveSpace:(XNSpace*)space by:(NSInteger)delta {
  if (_privateWindow || !space) {
    return NO;
  }
  NSInteger at = (NSInteger)[_spaces indexOfObjectIdenticalTo:space];
  return at != (NSInteger)NSNotFound && at + delta >= 0 &&
         at + delta < (NSInteger)_spaces.count;
}

- (void)moveSpace:(XNSpace*)space toIndex:(NSInteger)index {
  if (_privateWindow || !space) {
    return;
  }
  NSInteger from = (NSInteger)[_spaces indexOfObjectIdenticalTo:space];
  if (from == (NSInteger)NSNotFound) {
    return;
  }
  NSInteger to = MAX(0, MIN(index, (NSInteger)_spaces.count - 1));
  if (to == from) {
    return;
  }
  XNSpace* current = _spaces[_currentSpaceIndex];
  [_spaces removeObjectAtIndex:from];
  [_spaces insertObject:space atIndex:to];
  _currentSpaceIndex = (NSInteger)[_spaces indexOfObjectIdenticalTo:current];
  [self notify];
}

- (void)customizeSpace:(XNSpace*)space
                  name:(NSString*)name
                 emoji:(NSString*)emoji {
  if (![_spaces containsObject:space]) {
    return;
  }
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (trimmed.length) {
    space.name = trimmed;
  }
  if (emoji.length) {
    space.emoji = emoji;
  }
  [self notify];
}

- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                   forSpace:(XNSpace*)space {
  [self setBackgroundPoints:points
                  patternID:patternID
             patternOpacity:opacity
                       seed:space.backgroundSeed
                   forSpace:space];
}

- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                       seed:(uint32_t)seed
                   forSpace:(XNSpace*)space {
  if (![_spaces containsObject:space] || _privateWindow) {
    return;
  }
  space.backgroundPoints = XNCleanBackgroundPoints(points);
  space.patternID = XNCleanPatternID(patternID);
  space.patternOpacity = XNCleanPatternOpacity(opacity);
  space.backgroundSeed = XNCleanBackgroundSeed(seed);
  [self notify];
}

- (void)setGlassLevel:(CGFloat)glassLevel
            panelBlur:(CGFloat)panelBlur
             forSpace:(XNSpace*)space {
  if (![_spaces containsObject:space] || _privateWindow) {
    return;
  }
  space.glassLevel = XNCleanGlassLevel(glassLevel);
  space.panelBlur = XNCleanPanelBlur(panelBlur);
  [self notify];
}

- (void)renameSpace:(XNSpace*)space to:(NSString*)name {
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (trimmed.length == 0 || ![_spaces containsObject:space]) {
    return;
  }
  space.name = trimmed;
  [self notify];
}

#pragma mark Tabs

- (void)selectTabAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  if (index == space.activeIndex && !self.currentSpace.selectedFavorite) {
    return;
  }
  self.currentSpace.selectedFavorite = nil;
  space.tabs[index].unloaded = NO;  // A closed pinned tab reloads.
  space.activeIndex = index;
  [self notify];
}

- (void)selectNextTab {
  XNSpace* space = self.currentSpace;
  if (space.tabs.count < 2) {
    return;
  }
  [self selectTabAtIndex:(space.activeIndex + 1) % space.tabs.count];
}

- (void)selectPreviousTab {
  XNSpace* space = self.currentSpace;
  if (space.tabs.count < 2) {
    return;
  }
  NSInteger n = space.tabs.count;
  [self selectTabAtIndex:(space.activeIndex - 1 + n) % n];
}

- (XNTab*)addNewTabWithURL:(NSString*)url {
  XNTab* tab;
  if (url) {
    tab = [XNTab tabWithTitle:TitleForURL(url)
                          url:url
                 faviconColor:ColorForHost([NSURL URLWithString:url].host ?: url)];
  } else {
    tab = [XNTab tabWithTitle:@"New Tab"
                          url:XNNewTabURL
                 faviconColor:XNHex(0x8e8e93, 1)];
  }
  XNSpace* space = self.currentSpace;
  NSInteger insertAt = space.tabs.count;
  [space.tabs insertObject:tab atIndex:insertAt];
  space.activeIndex = insertAt;
  self.currentSpace.selectedFavorite = nil;
  [self notify];
  return tab;
}

- (void)openNewTabWithInput:(NSString*)input {
  [self addNewTabWithURL:nil];
  [self navigateActiveTabTo:input];
}

// Closing a pinned tab only unloads it (it stays in the pinned section,
// dimmed); anything else is removed. If the closed tab was the space's shown
// one, the most recent history tab takes over, else the space is empty (no
// tab selected, no new tab opened).
- (void)closeTabAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  XNTab* tab = space.tabs[index];
  XNTab* shown = [self spaceActiveTab];
  if (tab.pinned) {
    if (tab.unloaded) {
      return;  // Nothing to close.
    }
    tab.unloaded = YES;
  } else {
    [space.tabs removeObjectAtIndex:index];
    [space.tabHistory removeObjectIdenticalTo:tab];
  }
  if (tab == shown) {
    XNTab* next = [self historyTabInSpace:space excluding:tab];
    space.activeIndex = next ? (NSInteger)[space.tabs indexOfObject:next] : -1;
  } else if (shown) {
    space.activeIndex = (NSInteger)[space.tabs indexOfObject:shown];
  }
  [self notify];
}

- (void)closeOtherTabsExceptIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  XNTab* keep = space.tabs[index];
  NSIndexSet* kept = [space.tabs indexesOfObjectsPassingTest:^BOOL(
                          XNTab* tab, NSUInteger, BOOL*) {
    return tab == keep || tab.pinned;
  }];
  [space.tabs setArray:[space.tabs objectsAtIndexes:kept]];
  space.activeIndex = [space.tabs indexOfObject:keep];
  self.currentSpace.selectedFavorite = nil;
  [self notify];
}

- (void)duplicateTabAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  XNTab* source = space.tabs[index];
  XNTab* copy = [source copyTab];
  // The copy is unpinned, so it lands at the start of the unpinned section
  // when its source is pinned.
  NSInteger at = source.pinned ? space.pinnedCount : index + 1;
  [space.tabs insertObject:copy atIndex:at];
  space.activeIndex = at;
  self.currentSpace.selectedFavorite = nil;
  [self notify];
}

- (void)moveTabAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  XNSpace* space = self.currentSpace;
  NSInteger n = space.tabs.count;
  if (from < 0 || from >= n) {
    return;
  }
  XNTab* tab = space.tabs[from];
  // Tabs never cross the pinned / unpinned boundary.
  NSInteger pinned = space.pinnedCount;
  to = tab.pinned ? MIN(MAX(to, 0), pinned - 1) : MIN(MAX(to, pinned), n - 1);
  if (from == to) {
    return;
  }
  XNTab* active = [self spaceActiveTab];
  [space.tabs removeObjectAtIndex:from];
  [space.tabs insertObject:tab atIndex:to];
  space.activeIndex = [space.tabs indexOfObject:active];
  [self notify];
}

- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned {
  if (!tab || spaceIndex < 0 || spaceIndex >= (NSInteger)_spaces.count) {
    return;
  }
  XNSpace* src = nil;
  NSUInteger from = NSNotFound;
  for (XNSpace* s in _spaces) {
    from = [s.tabs indexOfObjectIdenticalTo:tab];
    if (from != NSNotFound) {
      src = s;
      break;
    }
  }
  if (!src) {
    return;
  }
  XNSpace* dst = _spaces[spaceIndex];
  XNTab* (^activeOf)(XNSpace*) = ^XNTab*(XNSpace* s) {
    return s.activeIndex >= 0 && s.activeIndex < (NSInteger)s.tabs.count
               ? s.tabs[s.activeIndex]
               : nil;
  };
  XNTab* srcActive = activeOf(src);
  [src.tabs removeObjectAtIndex:from];
  if (src != dst) {
    // Another space is another profile: the page is reopened there (same
    // URL, title and icon; a fresh page with no history).
    XNTab* reopened = [XNTab tabWithTitle:tab.title url:tab.url faviconColor:tab.faviconColor];
    reopened.favicon = tab.favicon;
    reopened.lastActiveDate = [NSDate date];
    tab = reopened;
  }
  tab.pinned = pinned;
  NSInteger pinnedCount = dst.pinnedCount;
  NSInteger n = dst.tabs.count;
  index = pinned ? MIN(MAX(index, 0), pinnedCount)
                 : MIN(MAX(index, pinnedCount), n);
  [dst.tabs insertObject:tab atIndex:index];
  if (src == dst) {
    src.activeIndex =
        srcActive ? (NSInteger)[src.tabs indexOfObjectIdenticalTo:srcActive] : -1;
  } else {
    NSInteger left = src.tabs.count;
    if (srcActive == tab || !srcActive) {
      src.activeIndex = left ? MIN((NSInteger)from, left - 1) : -1;
    } else {
      src.activeIndex = [src.tabs indexOfObjectIdenticalTo:srcActive];
    }
    dst.activeIndex = index;
    _currentSpaceIndex = spaceIndex;
    self.currentSpace.selectedFavorite = nil;
  }
  [self notify];
}

// Two normal (non-private) windows whose drop space is backed by the same
// stand-in profile as the tab's space: a live page never changes profile.
- (BOOL)canMoveTab:(XNTab*)tab toModel:(id<XNBrowserModelProtocol>)target {
  if (!tab || tab.isFavorite || target == self ||
      ![(id)target isKindOfClass:XNBrowserModel.class] || _privateWindow ||
      XNIsPrivateModel(target)) {
    return NO;
  }
  NSString* targetProfile = ((XNBrowserModel*)target).currentSpace.profileIdentifier;
  for (XNSpace* space in _spaces) {
    if ([space.tabs indexOfObjectIdenticalTo:tab] != NSNotFound) {
      return !space.profileIdentifier || !targetProfile ||
             [space.profileIdentifier isEqualToString:targetProfile];
    }
  }
  return NO;
}

- (XNTab*)moveTab:(XNTab*)tab
          toModel:(id<XNBrowserModelProtocol>)target
            space:(NSInteger)spaceIndex
            index:(NSInteger)index
           pinned:(BOOL)pinned {
  if (![self canMoveTab:tab toModel:target]) {
    return nil;
  }
  XNBrowserModel* other = (XNBrowserModel*)target;
  if (spaceIndex < 0 || spaceIndex >= (NSInteger)other->_spaces.count) {
    return nil;
  }
  XNSpace* src = nil;
  NSUInteger from = NSNotFound;
  for (XNSpace* s in _spaces) {
    from = [s.tabs indexOfObjectIdenticalTo:tab];
    if (from != NSNotFound) {
      src = s;
      break;
    }
  }
  // Leaves like a closed tab: the space's active tab, or its neighbour.
  XNTab* srcActive = src.activeIndex >= 0 && src.activeIndex < (NSInteger)src.tabs.count
                         ? src.tabs[src.activeIndex]
                         : nil;
  [src.tabs removeObjectAtIndex:from];
  NSInteger left = src.tabs.count;
  if (srcActive == tab || !srcActive) {
    src.activeIndex = left ? MIN((NSInteger)from, left - 1) : -1;
  } else {
    src.activeIndex = [src.tabs indexOfObjectIdenticalTo:srcActive];
  }

  XNSpace* dst = other->_spaces[spaceIndex];
  tab.pinned = pinned;
  NSInteger pinnedCount = dst.pinnedCount;
  NSInteger n = dst.tabs.count;
  index = pinned ? MIN(MAX(index, 0), pinnedCount) : MIN(MAX(index, pinnedCount), n);
  [dst.tabs insertObject:tab atIndex:index];
  dst.activeIndex = index;
  other->_currentSpaceIndex = spaceIndex;
  other.currentSpace.selectedFavorite = nil;
  [self notify];
  [other notify];
  return tab;
}

- (void)selectFavorite:(XNTab*)favorite {
  if (![self.currentSpace.favorites containsObject:favorite] || favorite == self.currentSpace.selectedFavorite) {
    return;
  }
  self.currentSpace.selectedFavorite = favorite;
  [self notify];
}

- (void)closeSelectedFavorite {
  XNTab* fav = self.currentSpace.selectedFavorite;
  if (!fav) {
    return;
  }
  fav.url = fav.homeURL ?: fav.url;
  fav.title = fav.homeTitle ?: fav.title;
  fav.loading = NO;
  fav.bookmarked = NO;
  [fav.backStack removeAllObjects];
  [fav.forwardStack removeAllObjects];
  self.currentSpace.selectedFavorite = nil;
  [self notify];
}

- (BOOL)canAddTabToFavorites:(XNTab*)tab {
  if (_privateWindow || !tab || tab.isFavorite || tab.isNewTabPage ||
      (NSInteger)self.currentSpace.favorites.count >= kXNMaxFavorites) {
    return NO;
  }
  for (XNSpace* space in _spaces) {
    if ([space.tabs indexOfObjectIdenticalTo:tab] != NSNotFound) {
      return YES;
    }
  }
  return NO;
}

- (BOOL)addTabToFavorites:(XNTab*)tab atIndex:(NSInteger)index {
  if (![self canAddTabToFavorites:tab]) {
    return NO;
  }
  BOOL wasActive = tab == self.activeTab;
  for (XNSpace* space in _spaces) {
    NSUInteger i = [space.tabs indexOfObjectIdenticalTo:tab];
    if (i == NSNotFound) {
      continue;
    }
    XNTab* active = space.activeIndex >= 0 && space.activeIndex < (NSInteger)space.tabs.count
                        ? space.tabs[space.activeIndex]
                        : nil;
    [space.tabs removeObjectAtIndex:i];
    NSInteger left = space.tabs.count;
    if (active && active != tab) {
      space.activeIndex = [space.tabs indexOfObjectIdenticalTo:active];
    } else {
      space.activeIndex = left ? MIN((NSInteger)i, left - 1) : -1;
    }
  }
  tab.pinned = NO;
  tab.isFavorite = YES;
  tab.homeURL = tab.url;
  tab.homeTitle = tab.title;
  if (index < 0 || index > (NSInteger)self.currentSpace.favorites.count) {
    index = self.currentSpace.favorites.count;
  }
  [self.currentSpace.favorites insertObject:tab atIndex:index];
  if (wasActive) {
    self.currentSpace.selectedFavorite = tab;
  }
  [self notify];
  return YES;
}

- (void)removeFavorite:(XNTab*)favorite {
  NSUInteger i = [self.currentSpace.favorites indexOfObjectIdenticalTo:favorite];
  if (i == NSNotFound) {
    return;
  }
  [self.currentSpace.favorites removeObjectAtIndex:i];
  favorite.isFavorite = NO;
  if (self.currentSpace.selectedFavorite == favorite) {
    // The open page stays, as a normal tab of the current space.
    self.currentSpace.selectedFavorite = nil;
    XNSpace* space = self.currentSpace;
    [space.tabs addObject:favorite];
    space.activeIndex = space.tabs.count - 1;
  }
  [self notify];
}

- (void)moveFavoriteAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  NSInteger n = self.currentSpace.favorites.count;
  if (from < 0 || from >= n) {
    return;
  }
  to = MIN(MAX(to, (NSInteger)0), n - 1);
  if (from == to) {
    return;
  }
  XNTab* tab = self.currentSpace.favorites[from];
  [self.currentSpace.favorites removeObjectAtIndex:from];
  [self.currentSpace.favorites insertObject:tab atIndex:to];
  [self notify];
}

- (XNTab*)openFavoriteInNewTab:(XNTab*)favorite {
  if (![self.currentSpace.favorites containsObject:favorite]) {
    return nil;
  }
  return [self addNewTabWithURL:favorite.url];
}

- (void)setPinnedCollapsed:(BOOL)collapsed forSpace:(XNSpace*)space {
  space.pinnedCollapsed = collapsed;
}

- (void)togglePinAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  XNTab* active = [self spaceActiveTab];
  XNTab* tab = space.tabs[index];
  [space.tabs removeObjectAtIndex:index];
  tab.pinned = !tab.pinned;
  // After removal, |pinnedCount| is both the end of the pinned section and
  // the start of the unpinned one.
  [space.tabs insertObject:tab atIndex:space.pinnedCount];
  space.activeIndex = active ? [space.tabs indexOfObject:active] : -1;
  [self notify];
}

#pragma mark Navigation

- (void)startFakeLoadForTab:(XNTab*)tab {
  tab.loading = YES;
  tab.loadProgress = 0.1;
  __weak XNBrowserModel* weakSelf = self;
  __weak XNTab* weakTab = tab;
  const CFTimeInterval start = CACurrentMediaTime();
  // Progress rises (eased) to 0.9 over the fake load, then the load ends.
  NSTimer* fakeTimer = [NSTimer timerWithTimeInterval:1.0 / 30
                                  repeats:YES
                                    block:^(NSTimer* timer) {
    XNTab* t = weakTab;
    XNBrowserModel* self2 = weakSelf;
    if (!t || !t.loading || !self2) {
      [timer invalidate];
      return;
    }
    double f = (CACurrentMediaTime() - start) / kFakeLoadSeconds;
    if (f >= 1) {
      [timer invalidate];
      t.loading = NO;
      t.loadProgress = 1;
      [self2 notify];
      return;
    }
    t.loadProgress = 0.1 + 0.8 * (1 - (1 - f) * (1 - f));
    [self2 emit:XNSpaceEventLoadProgress tabs:@[ t ]];
  }];
  [NSRunLoop.mainRunLoop addTimer:fakeTimer forMode:NSRunLoopCommonModes];
}

- (NSArray<XNHistoryEntry*>*)history {
  return _history ?: @[];
}

- (void)recordVisit:(NSString*)url title:(NSString*)title color:(NSColor*)color {
  if ([url isEqualToString:XNNewTabURL]) {
    return;
  }
  if (!_history) {
    _history = [NSMutableArray array];
  }
  for (XNHistoryEntry* e in [_history copy]) {
    if ([e.url isEqualToString:url]) {
      [_history removeObject:e];
    }
  }
  XNHistoryEntry* entry = [[XNHistoryEntry alloc] init];
  entry.url = url;
  entry.title = title;
  entry.date = [NSDate date];
  entry.faviconColor = color;
  [_history insertObject:entry atIndex:0];
  while (_history.count > 200) {
    [_history removeLastObject];
  }
}

- (void)selectTab:(XNTab*)tab {
  if ([self.currentSpace.favorites containsObject:tab]) {
    [self selectFavorite:tab];
    return;
  }
  for (NSUInteger s = 0; s < _spaces.count; ++s) {
    NSUInteger i = [_spaces[s].tabs indexOfObject:tab];
    if (i != NSNotFound) {
      _currentSpaceIndex = s;
      self.currentSpace.selectedFavorite = nil;
      tab.unloaded = NO;
      _spaces[s].activeIndex = i;
      [self notify];
      return;
    }
  }
}

- (void)loadURL:(NSString*)url intoTab:(XNTab*)tab {
  tab.url = url;
  tab.title = TitleForURL(url);
  [self recordVisit:url
              title:tab.title
              color:ColorForHost([NSURL URLWithString:url].host ?: url)];
  NSString* host = [NSURL URLWithString:url].host ?: url;
  if (!tab.isFavorite) {  // A favorite tile keeps its icon.
    tab.faviconColor = ColorForHost(host);
  }
  tab.bookmarked = NO;
  // A navigation ends the page's media (the mute state stays, as Chromium's
  // per-tab mute does).
  tab.audible = NO;
  tab.mediaPlaybackState = XNMediaPlaybackStateNone;
  [_silencedByPause removeObject:tab];
  [self startFakeLoadForTab:tab];
}

- (void)navigateActiveTabTo:(NSString*)input {
  XNTab* tab = self.activeTab;
  NSString* url = NormalizeInput(input);
  if (!url) {
    return;
  }
  if (!tab) {
    tab = [self addNewTabWithURL:nil];
  }
  if (!tab.isNewTabPage) {
    [tab.backStack addObject:tab.url];
  }
  [tab.forwardStack removeAllObjects];
  [self loadURL:url intoTab:tab];
  [self notify];
}

- (void)goBack {
  XNTab* tab = self.activeTab;
  if (!tab.backStack.count) {
    return;
  }
  [tab.forwardStack addObject:tab.url];
  NSString* url = tab.backStack.lastObject;
  [tab.backStack removeLastObject];
  [self loadURL:url intoTab:tab];
  [self notify];
}

- (void)goForward {
  XNTab* tab = self.activeTab;
  if (!tab.forwardStack.count) {
    return;
  }
  [tab.backStack addObject:tab.url];
  NSString* url = tab.forwardStack.lastObject;
  [tab.forwardStack removeLastObject];
  [self loadURL:url intoTab:tab];
  [self notify];
}

- (void)reload {
  XNTab* tab = self.activeTab;
  if (!tab || tab.isNewTabPage) {
    return;
  }
  [self startFakeLoadForTab:tab];
  [self notify];
}

- (void)stopLoading {
  XNTab* tab = self.activeTab;
  if (!tab.loading) {
    return;
  }
  tab.loading = NO;
  tab.loadProgress = 0;
  [self notify];
}

- (void)togglePinOnActiveTab {
  if (!self.currentSpace.selectedFavorite && self.activeTab) {
    [self togglePinAtIndex:self.currentSpace.activeIndex];
  }
}

- (void)toggleBookmarkOnActiveTab {
  XNTab* tab = self.activeTab;
  if (!tab || tab.isNewTabPage) {
    return;
  }
  tab.bookmarked = !tab.bookmarked;
  [self notify];
}

#pragma mark Media controls (mock)

// A content-only change of |tab|: its row refreshes (a favorite's tile goes
// through the full reload).
- (void)mediaChangedForTab:(XNTab*)tab {
  if (tab.isFavorite) {
    [self notify];
    return;
  }
  [self emit:XNSpaceEventTabs tabs:@[ tab ]];
}

- (void)setMediaForTab:(XNTab*)tab
               audible:(BOOL)audible
                 muted:(BOOL)muted
              playback:(XNMediaPlaybackState)playback {
  tab.audible = audible;
  tab.muted = muted;
  tab.mediaPlaybackState = playback;
  [_silencedByPause removeObject:tab];
  [self mediaChangedForTab:tab];
}

- (void)toggleMuteForTab:(XNTab*)tab {
  ++_toggleMuteCount;
  tab.muted = !tab.muted;
  [self mediaChangedForTab:tab];
}

- (void)togglePlayPauseForTab:(XNTab*)tab {
  ++_togglePlayPauseCount;
  if (!_silencedByPause) {
    _silencedByPause = [NSHashTable weakObjectsHashTable];
  }
  switch (tab.mediaPlaybackState) {
    case XNMediaPlaybackStatePlaying:
      tab.mediaPlaybackState = XNMediaPlaybackStatePausedByUser;
      if (tab.audible) {
        tab.audible = NO;
        [_silencedByPause addObject:tab];
      }
      break;
    case XNMediaPlaybackStatePausedByUser:
      tab.mediaPlaybackState = XNMediaPlaybackStatePlaying;
      if ([_silencedByPause containsObject:tab]) {
        tab.audible = YES;
        [_silencedByPause removeObject:tab];
      }
      break;
    case XNMediaPlaybackStateNone:
      return;
  }
  [self mediaChangedForTab:tab];
}

#pragma mark Page info, extensions, downloads (mock)

- (void)populateMockExtensionsAndDownloads {
  // Figma 3:42: three pinned extension actions (swatches), plus one that
  // only lives in the puzzle menu.
  struct {
    NSString* identifier;
    NSString* name;
    uint32_t color;
    BOOL pinned;
    NSString* badge;
  } const kExtensions[] = {
      {@"ublock", @"uBlock Origin", 0xe5322d, YES, @"999+"},
      {@"evergreen", @"Evergreen Notes", 0x2e7d32, YES, nil},
      {@"violet", @"Violet Reader", 0x7c4dff, YES, nil},
      {@"amber", @"Amber Translate", 0xff9f0a, NO, nil},
  };
  _extensions = [NSMutableArray array];
  for (const auto& e : kExtensions) {
    XNExtensionAction* action = [[XNExtensionAction alloc] init];
    action.identifier = e.identifier;
    action.name = e.name;
    action.color = XNHex(e.color, 1);
    action.pinned = e.pinned;
    if (e.badge) {
      action.badgeText = e.badge;
      action.badgeTextColor = XNHex(0xffffff, 1);
      action.badgeBackgroundColor = XNHex(0x1a73e8, 1);
    }
    [_extensions addObject:action];
  }
  _downloads = [NSMutableArray array];
  XNDownloadItem* running = [[XNDownloadItem alloc] init];
  running.identifier = @"mock-1";
  running.fileName = @"helium_0.21.1.1_arm64.dmg";
  running.receivedBytes = 112 * 1000 * 1000;
  running.totalBytes = 186 * 1000 * 1000;
  running.timeRemaining = 8;
  XNDownloadItem* done = [[XNDownloadItem alloc] init];
  done.identifier = @"mock-2";
  done.fileName = @"xenon-ui-spec.pdf";
  done.receivedBytes = done.totalBytes = 2400 * 1000;
  done.state = XNDownloadStateComplete;
  [_downloads addObjectsFromArray:@[ running, done ]];
}

- (BOOL)showPageInfoAnchoredToView:(NSView*)anchor {
  return NO;
}

- (NSArray<XNExtensionAction*>*)extensionActions {
  NSMutableArray* pinned = [NSMutableArray array];
  NSMutableArray* rest = [NSMutableArray array];
  for (XNExtensionAction* a in _extensions) {
    [(a.pinned ? pinned : rest) addObject:a];
  }
  [rest sortUsingComparator:^NSComparisonResult(XNExtensionAction* a,
                                                XNExtensionAction* b) {
    return [a.name localizedCaseInsensitiveCompare:b.name];
  }];
  return [pinned arrayByAddingObjectsFromArray:rest];
}

- (BOOL)runExtensionAction:(XNExtensionAction*)action anchorView:(NSView*)anchor {
  return NO;
}

- (void)setExtensionAction:(XNExtensionAction*)action pinned:(BOOL)pinned {
  if (action.pinned == pinned || ![_extensions containsObject:action]) {
    return;
  }
  // Newly pinned actions go to the end of the pinned list.
  [_extensions removeObject:action];
  action.pinned = pinned;
  [_extensions addObject:action];
  [self emit:XNSpaceEventExtensions tabs:@[]];
}

- (void)openExtensionsPage {
  [self addNewTabWithURL:@"chrome://extensions"];
}

- (NSArray<XNDownloadItem*>*)downloads {
  return _downloads;
}

- (void)openDownload:(XNDownloadItem*)item {
}

- (void)showDownloadInFinder:(XNDownloadItem*)item {
}

- (void)cancelDownload:(XNDownloadItem*)item {
  if (item.state != XNDownloadStateInProgress) {
    return;
  }
  item.state = XNDownloadStateCancelled;
  [self emit:XNSpaceEventDownloads tabs:@[]];
}

- (void)openDownloadsPage {
  [self addNewTabWithURL:@"chrome://downloads"];
}

#pragma mark Settings and browser menu commands

- (BOOL)sidebarVisibleSetting {
  return _settingsGroup.visible;
}

- (void)setSidebarVisibleSetting:(BOOL)visible {
  if (visible != _settingsGroup.visible) {
    _settingsGroup.visible = visible;
    for (XNBrowserModel* m in _settingsGroup.models.allObjects) {
      [m postSettingsChange];
    }
  }
}

- (BOOL)sidebarPeekEnabled {
  return _settingsGroup.peek;
}

- (void)setSidebarPeekEnabled:(BOOL)enabled {
  if (enabled != _settingsGroup.peek) {
    _settingsGroup.peek = enabled;
    for (XNBrowserModel* m in _settingsGroup.models.allObjects) {
      [m postSettingsChange];
    }
  }
}

- (void)shareSidebarSettingsWith:(XNBrowserModel*)other {
  if (!other || other->_settingsGroup == _settingsGroup) {
    return;
  }
  // |other| joins this model's group (and its values).
  [_settingsGroup.models addObject:other];
  other->_settingsGroup = _settingsGroup;
  [other postSettingsChange];
}

- (BOOL)showLoadingBar {
  return YES;
}

- (void)postSettingsChange {
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNBrowserModelSettingsDidChangeNotification
                    object:self];
}

- (void)checkDefaultBrowser:(void (^)(XNDefaultBrowserState))completion {
  completion(_mockDefaultBrowserState);
}

- (void)makeDefaultBrowser:(void (^)(XNDefaultBrowserState))completion {
  ++_makeDefaultBrowserCount;
  _mockDefaultBrowserState = XNDefaultBrowserStateDefault;
  completion(_mockDefaultBrowserState);
}

- (XNStartupBehavior)startupBehavior {
  return _startupBehavior;
}

- (void)setStartupBehavior:(XNStartupBehavior)behavior {
  if (behavior != XNStartupBehaviorOther && behavior != _startupBehavior) {
    _startupBehavior = behavior;
    [self postSettingsChange];
  }
}

- (BOOL)startupBehaviorManaged {
  return _mockStartupBehaviorManaged;
}

- (void)openSettingsPage:(NSString*)subpage {
  _lastOpenedSettingsPage = [subpage copy];
  if (_onOpenSettings) {
    _onOpenSettings(subpage);
  }
}

- (NSString*)lastOpenedSettingsPage {
  return _lastOpenedSettingsPage;
}

#pragma mark Profiles

// The stand-in profile of |space| (one per space; spaces made without one
// get a stable id on first use).
- (NSString*)profileIDOfSpace:(XNSpace*)space {
  if (!space) {
    return nil;
  }
  if (!space.profileIdentifier.length) {
    space.profileIdentifier =
        [NSString stringWithFormat:@"mock-profile-%@", NSUUID.UUID.UUIDString];
  }
  return space.profileIdentifier;
}

- (XNSpace*)spaceOfProfile:(NSString*)profileID {
  for (XNSpace* space in _spaces) {
    if ([[self profileIDOfSpace:space] isEqualToString:profileID]) {
      return space;
    }
  }
  return nil;
}

- (void)noteCurrentSpaceShown {
  XNSpace* current = _currentSpaceIndex >= 0 && _currentSpaceIndex < (NSInteger)_spaces.count
                         ? _spaces[(NSUInteger)_currentSpaceIndex]
                         : nil;
  if (!current || _privateWindow || (_recentSpaces.count && _recentSpaces.firstObject == current)) {
    return;
  }
  if (!_recentSpaces) {
    _recentSpaces = [NSMutableArray array];
  }
  [_recentSpaces removeObjectIdenticalTo:current];
  [_recentSpaces insertObject:current atIndex:0];
}

- (NSInteger)mostRecentSpaceIndexForProfile:(NSString*)profileID {
  if (!profileID.length || _privateWindow) {
    return -1;
  }
  [self noteCurrentSpaceShown];
  for (XNSpace* space in _recentSpaces) {
    NSUInteger i = [_spaces indexOfObjectIdenticalTo:space];
    if (i != NSNotFound && [[self profileIDOfSpace:space] isEqualToString:profileID]) {
      return (NSInteger)i;
    }
  }
  XNSpace* first = [self spaceOfProfile:profileID];
  return first ? (NSInteger)[_spaces indexOfObjectIdenticalTo:first] : -1;
}

- (BOOL)canMoveSpaceToNewProfile:(XNSpace*)space {
  if (_privateWindow || !space || [_spaces indexOfObjectIdenticalTo:space] == NSNotFound) {
    return NO;
  }
  NSString* pid = [self profileIDOfSpace:space];
  for (XNSpace* other in _spaces) {
    if (other != space && [[self profileIDOfSpace:other] isEqualToString:pid]) {
      return YES;
    }
  }
  return NO;
}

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
  // Tabs, pins and favorites stay on the Space object; its cookies stay with
  // the old profile (the new one starts with an empty jar).
  NSString* pid = [NSString stringWithFormat:@"mock-profile-%@", NSUUID.UUID.UUIDString];
  space.profileIdentifier = pid;
  _profileNames[pid] = trimmed;
  if (emoji.length) {
    _profileEmojis[pid] = emoji;
  }
  [self notify];
  XNProfileInfo* added = nil;
  for (XNProfileInfo* info in self.profiles) {
    if ([info.identifier isEqualToString:pid]) {
      added = info;
    }
  }
  done(added);
}

- (NSArray<XNProfileInfo*>*)profiles {
  if (_privateWindow) {
    return @[];
  }
  NSMutableArray<XNProfileInfo*>* out = [NSMutableArray array];
  NSMutableDictionary<NSString*, XNProfileInfo*>* byID = [NSMutableDictionary dictionary];
  for (XNSpace* space in _spaces) {
    NSString* pid = [self profileIDOfSpace:space];
    XNProfileInfo* info = byID[pid];
    if (!info) {
      info = [[XNProfileInfo alloc] init];
      info.identifier = pid;
      info.name = _profileNames[pid] ?: space.name ?: @"Profile";
      info.emoji = _profileEmojis[pid] ?: space.emoji;
      byID[pid] = info;
      [out addObject:info];
    }
    info.spaceNames = [info.spaceNames arrayByAddingObject:space.name ?: @""];
  }
  return out;
}

- (XNProfileInfo*)addProfileNamed:(NSString*)name emoji:(NSString*)emoji {
  if (_privateWindow) {
    return nil;
  }
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!trimmed.length) {
    trimmed = @"Profile";
  }
  [self addSpaceNamed:trimmed emoji:emoji.length ? emoji : @"👤"];
  NSString* pid = [self profileIDOfSpace:_spaces.lastObject];
  _profileNames[pid] = trimmed;
  if (emoji.length) {
    _profileEmojis[pid] = emoji;
  }
  for (XNProfileInfo* info in self.profiles) {
    if ([info.identifier isEqualToString:pid]) {
      return info;
    }
  }
  return nil;
}

- (BOOL)canRemoveProfile:(NSString*)profileID {
  return !_privateWindow && self.profiles.count > 1 && [self spaceOfProfile:profileID] != nil;
}

- (id<XNBrowserModelProtocol>)removeProfile:(NSString*)profileID {
  if (![self canRemoveProfile:profileID]) {
    return self;
  }
  // Its spaces go through the Delete Space flow (all of them; the profile's
  // data goes with the last).
  NSMutableArray<XNSpace*>* doomed = [NSMutableArray array];
  for (XNSpace* space in _spaces) {
    if ([[self profileIDOfSpace:space] isEqualToString:profileID]) {
      [doomed addObject:space];
    }
  }
  for (XNSpace* space in doomed) {
    if (_spaces.count > 1) {
      [self deleteSpace:space];
    }
  }
  [_profileNames removeObjectForKey:profileID];
  [_profileEmojis removeObjectForKey:profileID];
  [_profileSettings removeObjectForKey:profileID];
  return self;
}

- (void)renameProfile:(NSString*)profileID to:(NSString*)name {
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!trimmed.length || ![self spaceOfProfile:profileID]) {
    return;
  }
  _profileNames[profileID] = trimmed;
  [self notify];
}

// The stored settings of |profileID| (created with the defaults).
- (XNProfileSettings*)settingsRecordForProfile:(NSString*)profileID {
  XNProfileSettings* s = _profileSettings[profileID];
  if (!s) {
    s = [[XNProfileSettings alloc] init];
    s.profileID = profileID;
    s.searchEngines = @[
      [XNSearchEngineInfo engineWithIdentifier:@"google.com" name:@"Google"],
      [XNSearchEngineInfo engineWithIdentifier:@"duckduckgo.com" name:@"DuckDuckGo"],
      [XNSearchEngineInfo engineWithIdentifier:@"bing.com" name:@"Bing"],
      [XNSearchEngineInfo engineWithIdentifier:@"search.brave.com" name:@"Brave"],
      [XNSearchEngineInfo engineWithIdentifier:@"ecosia.org" name:@"Ecosia"],
    ];
    s.defaultSearchEngineID = @"duckduckgo.com";
    s.searchSuggestEnabled = YES;
    s.archiveInterval = [self storedArchiveInterval];
    s.downloadDirectory = [NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory,
                                                               NSUserDomainMask, YES) firstObject];
    _profileSettings[profileID] = s;
  }
  return s;
}

// Runs |block| with |profileID|'s settings record (nil + error when the
// profile cannot be "loaded"), at once or on the next turn.
- (void)withProfile:(NSString*)profileID
                 do:(void (^)(XNProfileSettings* _Nullable record, NSString* _Nullable error))block {
  __weak XNBrowserModel* weakSelf = self;
  void (^run)(void) = ^{
    XNBrowserModel* me = weakSelf;
    if (!me || ![me spaceOfProfile:profileID] || [me.failingProfileIDs containsObject:profileID]) {
      block(nil, @"This profile could not be loaded. Try again, or restart Xenon.");
      return;
    }
    block([me settingsRecordForProfile:profileID], nil);
  };
  if (_asyncProfileLoading) {
    // A run-loop turn, not the main queue (tests spin the run loop from
    // inside a main-queue block).
    [NSRunLoop.mainRunLoop performInModes:@[ NSRunLoopCommonModes ] block:run];
  } else {
    run();
  }
}

- (void)loadSettingsForProfile:(NSString*)profileID
                    completion:(XNProfileSettingsCompletion)completion {
  [self withProfile:profileID
                 do:^(XNProfileSettings* record, NSString* error) {
                   completion([record copy], error);
                 }];
}

- (void)setProfileSetting:(XNProfileSettingKey)key
                    value:(id)value
               forProfile:(NSString*)profileID
               completion:(XNProfileSettingsCompletion)completion {
  __weak XNBrowserModel* weakSelf = self;
  [self withProfile:profileID
                 do:^(XNProfileSettings* record, NSString* error) {
                   if (record) {
                     switch (key) {
                       case XNProfileSettingDefaultSearchEngine:
                         if ([value isKindOfClass:NSString.class]) {
                           for (XNSearchEngineInfo* e in record.searchEngines) {
                             if ([e.identifier isEqualToString:value]) {
                               record.defaultSearchEngineID = value;
                             }
                           }
                         }
                         break;
                       case XNProfileSettingSearchSuggest:
                         record.searchSuggestEnabled = [value boolValue];
                         break;
                       case XNProfileSettingArchiveInterval:
                         record.archiveInterval = MAX(0, [value doubleValue]);
                         if (weakSelf && [[weakSelf profileIDOfSpace:weakSelf.currentSpace]
                                             isEqualToString:profileID]) {
                           [weakSelf postSettingsChange];
                         }
                         break;
                       case XNProfileSettingDownloadDirectory:
                         if ([value isKindOfClass:NSString.class] && [value length]) {
                           record.downloadDirectory = value;
                         }
                         break;
                     }
                   }
                   if (completion) {
                     completion([record copy], error);
                   }
                 }];
}

- (void)openSettingsPage:(NSString*)subpage forProfile:(NSString*)profileID {
  // The profile's most recently shown Space (shared profiles).
  NSInteger index = [self mostRecentSpaceIndexForProfile:profileID];
  if (index < 0) {
    return;
  }
  [self selectSpaceAtIndex:index];
  _lastOpenedSettingsProfile = [profileID copy];
  [self openSettingsPage:subpage];
}

- (NSString*)lastOpenedSettingsProfile {
  return _lastOpenedSettingsProfile;
}

- (NSArray<NSNumber*>*)executedBrowserCommands {
  return _executedCommands;
}

- (NSInteger)activeZoomPercent {
  return _activeZoomPercent;
}

- (void)setActiveZoomPercent:(NSInteger)percent {
  _activeZoomPercent = percent;
}

- (BOOL)isBrowserCommandEnabled:(XNBrowserCommand)command {
  switch (command) {
    case XNBrowserCommandPrint:
    case XNBrowserCommandSavePage:
    case XNBrowserCommandFind:
      return self.activeTab && !self.activeTab.isNewTabPage;
    case XNBrowserCommandNewIncognitoWindow:
      return !_privateWindow;
    default:
      return YES;
  }
}

- (void)executeBrowserCommand:(XNBrowserCommand)command {
  [_executedCommands addObject:@(command)];
  switch (command) {
    case XNBrowserCommandNewTab:
      [self addNewTabWithURL:nil];
      break;
    case XNBrowserCommandZoomIn:
      _activeZoomPercent = MIN(500, _activeZoomPercent + 10);
      break;
    case XNBrowserCommandZoomOut:
      _activeZoomPercent = MAX(25, _activeZoomPercent - 10);
      break;
    case XNBrowserCommandZoomReset:
      _activeZoomPercent = 100;
      break;
    case XNBrowserCommandSettings:
      [self openSettingsPage:nil];
      break;
    default:
      break;
  }
}

@end
