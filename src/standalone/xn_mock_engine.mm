// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/standalone/xn_mock_engine.h"

#import <QuartzCore/QuartzCore.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"

namespace {

NSString* const kArchiveIntervalDefaultsKey = @"XNArchiveInterval";
// Fake page load time so the loading UI (throbber, stop button) is visible.
constexpr NSTimeInterval kFakeLoadSeconds = 0.7;

NSString* TitleForURL(NSString* url) {
  static NSDictionary<NSString*, NSString*>* known = @{
    @"https://github.com/imputnet/helium" : @"imputnet/helium — GitHub",
    @"https://developer.apple.com/design/liquid-glass" : @"Liquid Glass — Apple Developer",
    @"https://source.chromium.org/chromium" : @"Chromium Code Search",
    @"https://www.figma.com/design/xenon" : @"Figma — Xenon Browser UI",
    @"https://news.ycombinator.com" : @"Hacker News",
    @"https://www.youtube.com" : @"YouTube",
    @"https://mail.google.com" : @"Gmail",
    @"https://github.com" : @"GitHub",
    @"https://discord.com/app" : @"Discord",
  };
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

XNTab* Tab(NSString* url) {
  XNTab* tab = url ? [XNTab tabWithTitle:TitleForURL(url) url:url faviconColor:XNFaviconColorForURL(url)]
                   : [XNTab tabWithTitle:@"New Tab" url:XNNewTabURL faviconColor:XNHex(0x8e8e93, 1)];
  tab.itemID = NSUUID.UUID.UUIDString;
  return tab;
}

XNTab* Favorite(NSString* url) {
  XNTab* tab = Tab(url);
  tab.isFavorite = YES;
  tab.homeURL = tab.url;
  tab.homeTitle = tab.title;
  return tab;
}

NSString* Trimmed(NSString* s) {
  return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

}  // namespace

@interface XNMockWindow ()
- (void)addEngine:(XNMockEngine*)engine;
- (void)showEngine:(XNMockEngine*)engine;
- (void)removeEngine:(XNMockEngine*)engine;
- (void)moveEngine:(XNMockEngine*)engine toIndex:(NSInteger)index;
- (void)listChanged;
- (void)settingsChanged;
- (void)recordCommand:(XNBrowserCommand)command;
- (void)recordSettingsPage:(nullable NSString*)subpage profile:(nullable NSString*)profileID;
- (void)recordMakeDefaultBrowser;
@end

@interface XNMockEngine ()
- (instancetype)initWithName:(NSString*)name emoji:(NSString*)emoji NS_DESIGNATED_INITIALIZER;
@property(nonatomic, copy, nullable) NSString* profileName;
- (void)notify;
@end

#pragma mark - XNMockWindow

@implementation XNMockWindow {
  NSMutableArray<XNMockEngine*>* _engines;
  NSInteger _shown;
  NSInteger _lastSpaceID;
  NSMutableArray<NSNumber*>* _commands;
}

- (instancetype)init {
  if ((self = [super init])) {
    _engines = [NSMutableArray array];
    _commands = [NSMutableArray array];
    _mockDefaultBrowserState = XNDefaultBrowserStateNotDefault;
    _activeZoomPercent = 100;
  }
  return self;
}

- (NSArray<XNMockEngine*>*)engines {
  return _engines;
}

- (XNMockEngine*)shownEngine {
  return _engines[_shown];
}

- (NSArray<XNSpace*>*)spaces {
  return [_engines valueForKey:@"space"];
}

- (NSInteger)currentSpaceIndex {
  return _shown;
}

- (XNMockEngine*)engineForSpace:(XNSpace*)space {
  for (XNMockEngine* engine in _engines) {
    if (engine.space == space) {
      return engine;
    }
  }
  return nil;
}

- (XNMockEngine*)engineForProfile:(NSString*)profileID {
  for (XNMockEngine* engine in _engines) {
    if ([engine.space.profileIdentifier isEqualToString:profileID]) {
      return engine;
    }
  }
  return nil;
}

- (void)addEngine:(XNMockEngine*)engine {
  engine.space.identifier = ++_lastSpaceID;
  [_engines addObject:engine];
}

// As XNWindowHost: the one shell rebinds; the Space it leaves keeps its state.
- (void)showEngine:(XNMockEngine*)engine {
  const NSUInteger index = [_engines indexOfObjectIdenticalTo:engine];
  if (index == NSNotFound) {
    return;
  }
  _shown = (NSInteger)index;
  _shell.shellState.spaceID = engine.space.identifier;
  _shell.model = engine;
}

- (void)removeEngine:(XNMockEngine*)engine {
  const NSUInteger index = [_engines indexOfObjectIdenticalTo:engine];
  if (index == NSNotFound || _engines.count < 2) {
    return;
  }
  XNMockEngine* shown = self.shownEngine;
  if (shown == engine) {
    shown = _engines[index > 0 ? index - 1 : 1];  // The previous, else the next.
  }
  [_engines removeObjectAtIndex:index];
  _shown = (NSInteger)[_engines indexOfObjectIdenticalTo:shown];
  _shell.model = shown;
  [self listChanged];
}

- (void)moveEngine:(XNMockEngine*)engine toIndex:(NSInteger)index {
  const NSUInteger from = [_engines indexOfObjectIdenticalTo:engine];
  const NSInteger to = MAX(0, MIN(index, (NSInteger)_engines.count - 1));
  if (from == NSNotFound || (NSInteger)from == to) {
    return;
  }
  XNMockEngine* shown = self.shownEngine;
  [_engines removeObjectAtIndex:from];
  [_engines insertObject:engine atIndex:to];
  _shown = (NSInteger)[_engines indexOfObjectIdenticalTo:shown];
  [self listChanged];
}

- (void)listChanged {
  [NSNotificationCenter.defaultCenter postNotificationName:XNSpaceListDidChangeNotification
                                                    object:self];
}

- (void)settingsChanged {
  for (XNMockEngine* engine in _engines) {
    [NSNotificationCenter.defaultCenter
        postNotificationName:XNBrowserModelSettingsDidChangeNotification
                      object:engine];
  }
}

- (void)setStartupBehavior:(XNStartupBehavior)behavior {
  if (behavior != XNStartupBehaviorOther && behavior != _startupBehavior) {
    _startupBehavior = behavior;
    [self settingsChanged];
  }
}

- (NSArray<NSNumber*>*)executedBrowserCommands {
  return _commands;
}

- (void)recordCommand:(XNBrowserCommand)command {
  [_commands addObject:@(command)];
}

- (void)recordSettingsPage:(NSString*)subpage profile:(NSString*)profileID {
  _lastOpenedSettingsPage = [subpage copy];
  _lastOpenedSettingsProfile = [profileID copy];
  if (_onOpenSettings) {
    _onOpenSettings(subpage);
  }
}

- (void)recordMakeDefaultBrowser {
  ++_makeDefaultBrowserCount;
  _mockDefaultBrowserState = XNDefaultBrowserStateDefault;
}

@end

#pragma mark - XNMockEngine

@implementation XNMockEngine {
  NSMutableArray<NSString*>* _recordedCalls;
  NSArray<NSString*>* _prefetchedFavicons;
  // Strong: a window lives as long as any of its engines (tests hold one).
  XNMockWindow* _window;
  // Tabs paused by -togglePlayPauseForTab: that were audible (resuming makes
  // them audible again).
  NSHashTable<XNTab*>* _silencedByPause;
  // The stand-in profile's cookies and settings.
  NSMutableDictionary<NSString*, NSString*>* _cookies;
  XNProfileSettings* _profileSettings;
  NSString* _profileEmoji;
  NSMutableArray<XNExtensionAction*>* _extensions;
  NSMutableArray<XNDownloadItem*>* _downloads;
}

+ (instancetype)sampleEngine {
  XNMockWindow* window = [[XNMockWindow alloc] init];
  XNMockEngine* work = [self engineInWindow:window name:@"Work" emoji:@"💼"];
  [work->_space.tabs addObjectsFromArray:@[
    Tab(@"https://github.com/imputnet/helium"), Tab(@"https://www.figma.com/design/xenon"),
    Tab(@"https://developer.apple.com/design/liquid-glass"),
    Tab(@"https://source.chromium.org/chromium"), Tab(@"https://news.ycombinator.com"),
    Tab(@"https://www.youtube.com")
  ]];
  work->_space.tabs[0].faviconColor = XNHex(0x24292f, 1);
  work->_space.tabs[0].bookmarked = YES;
  work->_space.tabs[0].pinned = YES;
  work->_space.tabs[1].pinned = YES;
  [work->_space.tabs[0].backStack addObject:@"https://github.com"];
  [work->_space.favorites addObjectsFromArray:@[
    Favorite(@"https://mail.google.com"), Favorite(@"https://github.com"),
    Favorite(@"https://www.youtube.com"), Favorite(@"https://discord.com/app")
  ]];
  XNMockEngine* personal = [self engineInWindow:window name:@"Personal" emoji:@"🏠"];
  [personal->_space.tabs
      addObjectsFromArray:@[ Tab(@"https://news.ycombinator.com"), Tab(@"https://www.youtube.com") ]];
  XNMockEngine* research = [self engineInWindow:window name:@"Research" emoji:@"🔬"];
  [research->_space.tabs addObject:Tab(@"https://source.chromium.org/chromium")];
  for (XNMockEngine* engine in window.engines) {
    engine->_space.activeIndex = 0;
    [engine notify];
  }
  return work;
}

+ (instancetype)emptyEngine {
  XNMockWindow* window = [[XNMockWindow alloc] init];
  XNMockEngine* work = [self engineInWindow:window name:@"Work" emoji:@"💼"];
  [work->_space.favorites
      addObjectsFromArray:[self sampleEngine]->_space.favorites];
  [work->_space.tabs addObject:Tab(nil)];
  work->_space.activeIndex = 0;
  [work notify];
  return work;
}

+ (instancetype)privateEngine {
  XNMockEngine* engine = [self engineInWindow:[[XNMockWindow alloc] init]
                                         name:@"Private"
                                        emoji:@"🕶️"];
  engine->_privateWindow = YES;
  engine->_space.profileIdentifier = nil;
  [engine->_space.tabs addObject:Tab(nil)];
  engine->_space.activeIndex = 0;
  [engine notify];
  return engine;
}

+ (instancetype)engineInWindow:(XNMockWindow*)window name:(NSString*)name emoji:(NSString*)emoji {
  XNMockEngine* engine = [[XNMockEngine alloc] initWithName:name emoji:emoji];
  engine->_window = window;
  [window addEngine:engine];
  return engine;
}

- (instancetype)initWithName:(NSString*)name emoji:(NSString*)emoji {
  if ((self = [super init])) {
    _space.name = name;
    _space.emoji = emoji;
    _space.profileIdentifier =
        [NSString stringWithFormat:@"mock-profile-%@", name.lowercaseString];
    _silencedByPause = [NSHashTable weakObjectsHashTable];
    _cookies = [NSMutableDictionary dictionary];
    [self populateExtensionsAndDownloads];
    // The store only learns these from events.
    [self emit:XNSpaceEventExtensions tabs:@[]];
    [self emit:XNSpaceEventDownloads tabs:@[]];
    for (NSString* arg in NSProcessInfo.processInfo.arguments) {
      if ([arg hasPrefix:@"--archive-after="]) {
        _archiveOverride = @([[arg substringFromIndex:16] doubleValue]);
      }
    }
  }
  return self;
}

- (XNMockWindow*)window {
  return _window;
}

- (id<XNSpaceList>)spaceList {
  return _window;
}

- (XNTab*)activeTab {
  if (_space.selectedFavorite) {
    return _space.selectedFavorite;
  }
  return [self rowActiveTab];
}

- (XNTab*)rowActiveTab {
  NSInteger i = _space.activeIndex;
  return i >= 0 && i < (NSInteger)_space.tabs.count ? _space.tabs[i] : nil;
}

// Every change that can move the active tab funnels through here.
- (void)notify {
  [self trackActiveTab:self.activeTab];
  [self emit:XNSpaceEventStructure tabs:@[]];
}

- (void)foldersChanged {
  [self notify];
}

- (void)pinTabs:(NSArray<XNTab*>*)tabs folderID:(NSString*)folderID atIndex:(NSInteger)index {
  XNTab* active = [self rowActiveTab];
  [_space.tabs removeObjectsInArray:tabs];
  for (XNTab* tab in tabs) {
    tab.pinned = YES;
    tab.folderID = folderID;
  }
  [_space.tabs insertObjects:tabs atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(index, tabs.count)]];
  _space.activeIndex = active ? (NSInteger)[_space.tabs indexOfObjectIdenticalTo:active] : -1;
  [self notify];
}

// The Space's look changed: its store and the window's list.
- (void)lookChanged {
  [self notify];
  [_window listChanged];
}

- (NSArray<XNDownloadItem*>*)downloads {
  return _downloads;
}

#pragma mark Archive

- (NSTimeInterval)archiveInterval {
  if (_archiveOverride) return _archiveOverride.doubleValue;
  return _privateWindow ? [self storedArchiveInterval] : self.profileSettings.archiveInterval;
}

- (void)setArchiveInterval:(NSTimeInterval)interval {
  _archiveOverride = nil;
  [NSUserDefaults.standardUserDefaults setDouble:MAX(0, interval)
                                          forKey:kArchiveIntervalDefaultsKey];
  self.profileSettings.archiveInterval = MAX(0, interval);
}

// The value a profile starts with (NSUserDefaults).
- (NSTimeInterval)storedArchiveInterval {
  NSNumber* stored =
      [NSUserDefaults.standardUserDefaults objectForKey:kArchiveIntervalDefaultsKey];
  return stored ? stored.doubleValue : XNArchiveIntervalDefault;
}

- (void)archiveTabs:(NSArray<XNTab*>*)tabs {
  if (tabs.count == 1 && [self rowActiveTab]) {
    [self takeOutTab:tabs.firstObject];
  } else {
    XNTab* active = [self rowActiveTab];
    [_space.tabs removeObjectsInArray:tabs];
    NSUInteger index = active ? [_space.tabs indexOfObjectIdenticalTo:active] : NSNotFound;
    _space.activeIndex = index == NSNotFound ? -1 : (NSInteger)index;
    tabs = [tabs sortedArrayUsingComparator:^NSComparisonResult(XNTab* a, XNTab* b) {
      return [b.lastActiveDate compare:a.lastActiveDate];
    }];
  }
  [_archivedTabs replaceObjectsInRange:NSMakeRange(0, 0) withObjectsFromArray:tabs];
  if (_archivedTabs.count > kXNMaxArchivedTabs) {
    [_archivedTabs removeObjectsInRange:NSMakeRange(kXNMaxArchivedTabs,
                                                    _archivedTabs.count - kXNMaxArchivedTabs)];
  }
  [self notify];
}

- (void)restoreArchivedTabAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_archivedTabs.count) {
    return;
  }
  XNTab* tab = _archivedTabs[index];
  [_archivedTabs removeObjectAtIndex:index];
  [_space.tabs addObject:tab];
  _space.activeIndex = _space.tabs.count - 1;
  _space.selectedFavorite = nil;
  [self notify];
}

#pragma mark Stand-in profiles

// A deleted Space's profile (cookie jar) went with its engine.
- (NSDictionary<NSString*, NSString*>*)cookiesForSpace:(XNSpace*)space {
  XNMockEngine* engine = [_window engineForSpace:space];
  return engine ? [engine->_cookies copy] : @{};
}

- (void)setCookie:(NSString*)name value:(NSString*)value inSpace:(XNSpace*)space {
  XNMockEngine* engine = [_window engineForSpace:space];
  if (engine && name.length) {
    engine->_cookies[name] = value ?: @"";
  }
}

#pragma mark Spaces

- (void)selectSpaceAtIndex:(NSInteger)index {
  if (index >= 0 && index < (NSInteger)_window.engines.count) {
    [_window showEngine:_window.engines[index]];
  }
}

- (id<XNBrowserModelProtocol>)modelForSpaceAtIndex:(NSInteger)index {
  return (index >= 0 && index < (NSInteger)_window.engines.count) ? _window.engines[index] : nil;
}

// A new Space is a new profile: a new engine with a New Tab page, shown.
- (XNProfileInfo*)createSpace:(NSString*)name emoji:(NSString*)emoji withProfile:(BOOL)profile {
  XNMockEngine* engine = [XNMockEngine engineInWindow:_window name:name
                                              emoji:emoji.length ? emoji : (profile ? @"👤" : @"✨")];
  if (profile) {
    engine.profileName = name;
    engine->_profileEmoji = emoji.length ? emoji : nil;
  }
  engine->_space.profileIdentifier =
      [NSString stringWithFormat:@"mock-profile-%@", NSUUID.UUID.UUIDString];
  [engine addNewTabWithURL:nil];
  [_window listChanged];
  [_window showEngine:engine];
  return profile ? [engine profileInfo] : nil;
}

- (BOOL)canDeleteSpace:(XNSpace*)space {
  return !_privateWindow && [_window engineForSpace:space] && _window.engines.count > 1;
}

// Its engine goes, with its tabs, favorites, archive and profile (cookies).
- (void)deleteSpace:(XNSpace*)space {
  if ([self canDeleteSpace:space]) {
    [_window removeEngine:[_window engineForSpace:space]];
  }
}

- (BOOL)canMoveSpace:(XNSpace*)space by:(NSInteger)delta {
  const NSUInteger at = [_window.engines indexOfObject:[_window engineForSpace:space]];
  return !_privateWindow && at != NSNotFound && (NSInteger)at + delta >= 0 &&
         (NSInteger)at + delta < (NSInteger)_window.engines.count;
}

- (void)moveSpace:(XNSpace*)space toIndex:(NSInteger)index {
  if (XNMockEngine* engine = _privateWindow ? nil : [_window engineForSpace:space]) {
    [_window moveEngine:engine toIndex:index];
  }
}

- (void)customizeSpace:(XNSpace*)space name:(NSString*)name emoji:(NSString*)emoji {
  XNMockEngine* owner = [_window engineForSpace:space];
  if (!owner) {
    return;
  }
  if (Trimmed(name).length) {
    space.name = Trimmed(name);
  }
  if (emoji.length) {
    space.emoji = emoji;
  }
  [owner lookChanged];
}

- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                       seed:(uint32_t)seed
                   forSpace:(XNSpace*)space {
  [self recordCall:[NSString stringWithFormat:@"setBackgroundPoints %lu", (unsigned long)points.count]];
  XNMockEngine* owner = _privateWindow ? nil : [_window engineForSpace:space];
  if (!owner) {
    return;
  }
  space.backgroundPoints = XNCleanBackgroundPoints(points);
  space.patternID = XNCleanPatternID(patternID);
  space.patternOpacity = XNCleanPatternOpacity(opacity);
  space.backgroundSeed = XNCleanBackgroundSeed(seed);
  [owner lookChanged];
}

- (void)setGlassLevel:(CGFloat)glassLevel panelBlur:(CGFloat)panelBlur forSpace:(XNSpace*)space {
  XNMockEngine* owner = _privateWindow ? nil : [_window engineForSpace:space];
  if (!owner) {
    return;
  }
  space.glassLevel = XNCleanGlassLevel(glassLevel);
  space.panelBlur = XNCleanPanelBlur(panelBlur);
  [owner lookChanged];
}

- (void)setTextStyle:(XNSpaceTextStyle)style forSpace:(XNSpace*)space {
  XNMockEngine* owner = _privateWindow ? nil : [_window engineForSpace:space];
  if (!owner) {
    return;
  }
  space.textStyle = style;
  [owner lookChanged];
}

- (void)renameSpace:(XNSpace*)space to:(NSString*)name {
  XNMockEngine* owner = [_window engineForSpace:space];
  if (owner && Trimmed(name).length) {
    space.name = Trimmed(name);
    [owner lookChanged];
  }
}

- (void)setPinnedCollapsed:(BOOL)collapsed forSpace:(XNSpace*)space {
  space.pinnedCollapsed = collapsed;
}

#pragma mark Tabs

- (void)selectTab:(XNTab*)tab {
  if ([_space.favorites containsObject:tab]) {
    [self selectFavorite:tab];
    return;
  }
  NSUInteger i = [_space.tabs indexOfObjectIdenticalTo:tab];
  if (i == NSNotFound) {
    // A tab of another Space (the command bar's open tabs): that Space.
    for (XNMockEngine* engine in _window.engines) {
      if (engine != self && [engine->_space.tabs containsObject:tab]) {
        [engine selectTab:tab];
        [_window showEngine:engine];
      }
    }
    return;
  }
  [self showTab:tab];
}

- (void)showTab:(XNTab*)tab {
  if (!tab.unloaded && tab == self.activeTab) return;
  _space.selectedFavorite = nil;
  tab.unloaded = NO;
  _space.activeIndex = [_space.tabs indexOfObjectIdenticalTo:tab];
  [self notify];
}

// The fake page's look: its colour wash and title. The New Tab page and
// unloaded tabs have none (the switcher shows its placeholder).
- (void)thumbnailForTab:(XNTab*)tab completion:(void (^)(NSImage*))completion {
  if (tab.isNewTabPage || tab.unloaded) {
    completion(nil);
    return;
  }
  NSColor* color = tab.faviconColor;
  NSString* title = tab.title;
  completion([NSImage imageWithSize:NSMakeSize(320, 200)
                            flipped:NO
                     drawingHandler:^BOOL(NSRect rect) {
                       [[color colorWithAlphaComponent:0.35] setFill];
                       NSRectFill(rect);
                       [title drawAtPoint:NSMakePoint(16, 160)
                           withAttributes:@{NSFontAttributeName : [NSFont boldSystemFontOfSize:18]}];
                       return YES;
                     }]);
}

- (XNTab*)addNewTabWithURL:(NSString*)url {
  XNTab* tab = Tab(url);
  const NSInteger top = _space.pinnedCount;  // The first unpinned row.
  [_space.tabs insertObject:tab atIndex:top];
  _space.activeIndex = top;
  _space.selectedFavorite = nil;
  [self notify];
  return tab;
}

- (XNTab*)appendBackgroundTabWithURL:(NSString*)url {
  XNTab* tab = Tab(url);
  [_space.tabs addObject:tab];
  [self notify];
  return tab;
}

- (void)openNewTabWithInput:(NSString*)input {
  [self addNewTabWithURL:nil];
  [self navigateActiveTabTo:input];
}

// Closing a pinned tab only unloads it (it stays in the pinned section,
// dimmed); anything else is removed. If the closed tab was the shown one, the
// most recent history tab takes over, else the Space is empty (no tab
// selected, no new tab opened).
- (void)closeRow:(XNTab*)tab {
  XNTab* shown = [self rowActiveTab];
  if (tab.pinned) {
    if (tab.unloaded) {
      return;  // Nothing to close.
    }
    tab.unloaded = YES;
  } else {
    [_space.tabs removeObjectIdenticalTo:tab];
  }
  if (tab == shown) {
    XNTab* next = [_store previousLoadedTabExcluding:tab];
    _space.activeIndex = next ? (NSInteger)[_space.tabs indexOfObject:next] : -1;
  } else if (shown) {
    _space.activeIndex = (NSInteger)[_space.tabs indexOfObject:shown];
  }
  [self notify];
}

- (void)closeRows:(NSArray<XNTab*>*)tabs keeping:(XNTab*)keep {
  [_space.tabs removeObjectsInArray:tabs];
  keep.unloaded = NO;
  _space.activeIndex = [_space.tabs indexOfObjectIdenticalTo:keep];
  _space.selectedFavorite = nil;
  [self notify];
}

- (void)duplicateRow:(XNTab*)source atIndex:(NSInteger)index {
  XNTab* copy = [XNTab tabWithTitle:source.title url:source.url faviconColor:source.faviconColor];
  copy.itemID = NSUUID.UUID.UUIDString;
  copy.bookmarked = source.bookmarked;
  [copy.backStack addObjectsFromArray:source.backStack];
  [copy.forwardStack addObjectsFromArray:source.forwardStack];
  // The copy is unpinned: after a pinned source it starts the unpinned section.
  NSInteger at = source.pinned ? _space.pinnedCount : index + 1;
  [_space.tabs insertObject:copy atIndex:at];
  _space.activeIndex = at;
  _space.selectedFavorite = nil;
  [self notify];
}

- (void)placeLocalTab:(XNTab*)tab pinned:(BOOL)pinned atIndex:(NSInteger)index {
  [self placeTab:tab pinned:pinned atIndex:index];
  [self notify];
}

// Puts |tab| (a row of this Space, or a new one) at |index| of its pinned /
// unpinned section; the active row stays active.
- (NSInteger)placeTab:(XNTab*)tab pinned:(BOOL)pinned atIndex:(NSInteger)index {
  XNTab* active = [self rowActiveTab];
  [_space.tabs removeObjectIdenticalTo:tab];
  tab.pinned = pinned;
  if (!pinned || ![_space folderWithID:tab.folderID]) tab.folderID = nil;
  NSInteger pinnedCount = _space.pinnedCount;
  index = pinned ? MIN(MAX(index, 0), pinnedCount)
                 : MIN(MAX(index, pinnedCount), (NSInteger)_space.tabs.count);
  [_space.tabs insertObject:tab atIndex:index];
  _space.activeIndex = active ? (NSInteger)[_space.tabs indexOfObjectIdenticalTo:active] : -1;
  return index;
}

// The row goes as a moved-away tab does: the active row, else its neighbour.
- (void)takeOutTab:(XNTab*)tab {
  NSUInteger from = [_space.tabs indexOfObjectIdenticalTo:tab];
  XNTab* active = [self rowActiveTab];
  [_space.tabs removeObjectAtIndex:from];
  NSInteger left = _space.tabs.count;
  if (active && active != tab) {
    _space.activeIndex = (NSInteger)[_space.tabs indexOfObjectIdenticalTo:active];
  } else {
    _space.activeIndex = left ? MIN((NSInteger)from, left - 1) : -1;
  }
}

- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned {
  if (spaceIndex < 0 || spaceIndex >= (NSInteger)_window.engines.count ||
      ![_space.tabs containsObject:tab]) {
    return;
  }
  XNMockEngine* dst = _window.engines[spaceIndex];
  if (dst == self) {
    [self placeLocalTab:tab pinned:pinned atIndex:index];
    return;
  }
  // Another Space is another profile: the page is reopened there (same URL,
  // title and icon; a fresh page with no history).
  XNTab* reopened = [XNTab tabWithTitle:tab.title url:tab.url faviconColor:tab.faviconColor];
  reopened.itemID = NSUUID.UUID.UUIDString;
  reopened.favicon = tab.favicon;
  [self takeOutTab:tab];
  [self notify];
  dst->_space.activeIndex = [dst placeTab:reopened pinned:pinned atIndex:index];
  dst->_space.selectedFavorite = nil;
  [dst notify];
  [_window showEngine:dst];
}

// Two normal windows' engines of the same stand-in profile: a live page never
// changes profile.
- (BOOL)canMoveTab:(XNTab*)tab toModel:(id<XNBrowserModelProtocol>)target {
  if (target == self || ![(id)target isKindOfClass:XNMockEngine.class] || _privateWindow ||
      target.privateWindow || ![_space.tabs containsObject:tab]) {
    return NO;
  }
  NSString* targetProfile = ((XNMockEngine*)target)->_space.profileIdentifier;
  return [_space.profileIdentifier isEqualToString:targetProfile];
}

- (XNTab*)moveTab:(XNTab*)tab
          toModel:(id<XNBrowserModelProtocol>)target
            index:(NSInteger)index
           pinned:(BOOL)pinned {
  if (![self canMoveTab:tab toModel:target]) {
    return nil;
  }
  XNMockEngine* other = (XNMockEngine*)target;
  [self takeOutTab:tab];
  other->_space.activeIndex = [other placeTab:tab pinned:pinned atIndex:index];
  other->_space.selectedFavorite = nil;
  [self notify];
  [other notify];
  return tab;
}

#pragma mark Favorites

- (void)selectFavorite:(XNTab*)favorite {
  if ([_space.favorites containsObject:favorite] && favorite != _space.selectedFavorite) {
    _space.selectedFavorite = favorite;
    [self notify];
  }
}

- (void)closeSelectedFavorite {
  XNTab* fav = _space.selectedFavorite;
  if (!fav) {
    return;
  }
  XNTab* next = [self rowAfterClosingFavorite];
  _space.activeIndex = next ? (NSInteger)[_space.tabs indexOfObjectIdenticalTo:next] : -1;
  fav.url = fav.homeURL ?: fav.url;
  fav.title = fav.homeTitle ?: fav.title;
  fav.loading = NO;
  fav.bookmarked = NO;
  [fav.backStack removeAllObjects];
  [fav.forwardStack removeAllObjects];
  _space.selectedFavorite = nil;
  [self notify];
}

- (id)convertTabToFavorite:(XNTab*)tab {
  BOOL wasActive = tab == self.activeTab;
  [self takeOutTab:tab];
  tab.pinned = NO;
  tab.isFavorite = YES;
  tab.homeURL = tab.url;
  tab.homeTitle = tab.title;
  if (wasActive) _space.selectedFavorite = tab;
  return tab;
}

- (void)removeFavorite:(XNTab*)favorite {
  if (![_space.favorites containsObject:favorite]) {
    return;
  }
  [_space.favorites removeObjectIdenticalTo:favorite];
  favorite.isFavorite = NO;
  if (_space.selectedFavorite == favorite) {
    // The open page stays, as a normal tab.
    _space.selectedFavorite = nil;
    [_space.tabs addObject:favorite];
    _space.activeIndex = _space.tabs.count - 1;
  }
  [self notify];
}

- (NSMutableArray*)favoriteRecords {
  return _space.favorites;
}

- (void)favoritesChanged {
  [self notify];
}

#pragma mark Navigation

- (void)startFakeLoadForTab:(XNTab*)tab {
  tab.loading = YES;
  tab.loadProgress = 0.1;
  __weak XNMockEngine* weakSelf = self;
  __weak XNTab* weakTab = tab;
  const CFTimeInterval start = CACurrentMediaTime();
  // Progress rises (eased) to 0.9 over the fake load, then the load ends.
  NSTimer* fakeTimer = [NSTimer
      timerWithTimeInterval:1.0 / 30
                    repeats:YES
                      block:^(NSTimer* timer) {
                        XNTab* t = weakTab;
                        XNMockEngine* me = weakSelf;
                        if (!t || !t.loading || !me) {
                          [timer invalidate];
                          return;
                        }
                        double f = (CACurrentMediaTime() - start) / kFakeLoadSeconds;
                        if (f >= 1) {
                          [timer invalidate];
                          t.loading = NO;
                          t.loadProgress = 1;
                          [me notify];
                          return;
                        }
                        t.loadProgress = 0.1 + 0.8 * (1 - (1 - f) * (1 - f));
                        [me emit:XNSpaceEventLoadProgress tabs:@[ t ]];
                      }];
  [NSRunLoop.mainRunLoop addTimer:fakeTimer forMode:NSRunLoopCommonModes];
}

- (void)loadURL:(NSString*)url intoTab:(XNTab*)tab {
  tab.url = url;
  tab.title = TitleForURL(url);
  NSColor* color = XNFaviconColorForURL(url);
  [_store recordVisit:url title:tab.title color:color];
  if (!tab.isFavorite) {  // A favorite tile keeps its icon.
    tab.faviconColor = color;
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
  NSString* url = XNURLForInput(input);
  if (!url) {
    return;
  }
  XNTab* tab = self.activeTab ?: [self addNewTabWithURL:nil];
  if (!tab.isNewTabPage) {
    [tab.backStack addObject:tab.url];
  }
  [tab.forwardStack removeAllObjects];
  [self loadURL:url intoTab:tab];
  [self notify];
}

- (void)goBack {
  [self navigateHistoryForward:NO];
}

- (void)goForward {
  [self navigateHistoryForward:YES];
}

- (void)navigateHistoryForward:(BOOL)forward {
  XNTab* tab = self.activeTab;
  NSMutableArray* from = forward ? tab.forwardStack : tab.backStack;
  if (!from.count) return;
  [forward ? tab.backStack : tab.forwardStack addObject:tab.url];
  NSString* url = from.lastObject;
  [from removeLastObject];
  [self loadURL:url intoTab:tab];
  [self notify];
}

- (void)reload {
  XNTab* tab = self.activeTab;
  if (tab && !tab.isNewTabPage) {
    [self startFakeLoadForTab:tab];
    [self notify];
  }
}

- (void)stopLoading {
  XNTab* tab = self.activeTab;
  if (tab.loading) {
    tab.loading = NO;
    tab.loadProgress = 0;
    [self notify];
  }
}

- (void)toggleBookmarkOnActiveTab {
  XNTab* tab = self.activeTab;
  if (tab && !tab.isNewTabPage) {
    tab.bookmarked = !tab.bookmarked;
    [self notify];
  }
}

#pragma mark Media controls

// A content-only change of |tab|: its row refreshes (a favorite's tile goes
// through the full reload).
- (void)mediaChangedForTab:(XNTab*)tab {
  if (tab.isFavorite) {
    [self notify];
  } else {
    [self emit:XNSpaceEventTabs tabs:@[ tab ]];
  }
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

#pragma mark Page info, extensions, downloads

- (void)populateExtensionsAndDownloads {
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
  _downloads = [NSMutableArray arrayWithArray:@[ running, done ]];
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
  [rest sortUsingComparator:^NSComparisonResult(XNExtensionAction* a, XNExtensionAction* b) {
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

- (void)openDownload:(XNDownloadItem*)item {
}

- (void)showDownloadInFinder:(XNDownloadItem*)item {
}

- (void)cancelDownload:(XNDownloadItem*)item {
  if (item.state == XNDownloadStateInProgress) {
    item.state = XNDownloadStateCancelled;
    [self emit:XNSpaceEventDownloads tabs:@[]];
  }
}

- (void)openDownloadsPage {
  [self addNewTabWithURL:@"chrome://downloads"];
}

#pragma mark Settings and browser menu commands

- (BOOL)showLoadingBar {
  return YES;
}

- (nullable NSURL*)dataFolderURL {
  return nil;
}

- (void)checkDefaultBrowser:(void (^)(XNDefaultBrowserState))completion {
  completion(_window.mockDefaultBrowserState);
}

- (void)makeDefaultBrowser:(void (^)(XNDefaultBrowserState))completion {
  [self recordCall:@"makeDefaultBrowser"];
  [_window recordMakeDefaultBrowser];
  completion(_window.mockDefaultBrowserState);
}

- (XNStartupBehavior)startupBehavior {
  return _window.startupBehavior;
}

- (void)setStartupBehavior:(XNStartupBehavior)behavior {
  _window.startupBehavior = behavior;
}

- (BOOL)startupBehaviorManaged {
  return _window.mockStartupBehaviorManaged;
}

// Browser-wide (shared by every mock engine, as Chromium's local state).
static NSMutableDictionary<XNBrowserSettingKey, id>* MockBrowserSettings() {
  static NSMutableDictionary* settings;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    settings = [@{
      XNBrowserSettingHeliumServices : @YES,
      XNBrowserSettingExtensionProxy : @YES,
      XNBrowserSettingBangs : @YES,
      XNBrowserSettingFilterLists : @YES,
      XNBrowserSettingServicesInstance : @"",
      XNBrowserSettingGlobalPrivacyControl : @NO,
      XNBrowserSettingFingerprintNoise : @YES,
      XNBrowserSettingHistorySuggestions : @YES,
      XNBrowserSettingBookmarkSuggestions : @YES,
      XNBrowserSettingCrashReporting : @(XNCrashReportingModeAsk),
    } mutableCopy];
  });
  return settings;
}

- (id)browserSettingValue:(XNBrowserSettingKey)key {
  return MockBrowserSettings()[key];
}

- (void)setBrowserSetting:(XNBrowserSettingKey)key value:(id)value {
  [self recordCall:[NSString stringWithFormat:@"setBrowserSetting %@=%@", key, value]];
  if (!MockBrowserSettings()[key] || !value || [MockBrowserSettings()[key] isEqual:value]) {
    return;
  }
  MockBrowserSettings()[key] = value;
  [NSNotificationCenter.defaultCenter postNotificationName:XNBrowserSettingsDidChangeNotification
                                                    object:nil];
}

- (BOOL)isBrowserSettingManaged:(XNBrowserSettingKey)key {
  return NO;
}

- (void)openSettingsPage:(NSString*)subpage {
  [_window recordSettingsPage:subpage profile:nil];
}

- (NSInteger)activeZoomPercent {
  return _window.activeZoomPercent;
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
  [_window recordCommand:command];
  switch (command) {
    case XNBrowserCommandNewTab:
      [self addNewTabWithURL:nil];
      break;
    case XNBrowserCommandZoomIn:
      _window.activeZoomPercent = MIN(500, _window.activeZoomPercent + 10);
      break;
    case XNBrowserCommandZoomOut:
      _window.activeZoomPercent = MAX(25, _window.activeZoomPercent - 10);
      break;
    case XNBrowserCommandZoomReset:
      _window.activeZoomPercent = 100;
      break;
    case XNBrowserCommandSettings:
      [self openSettingsPage:nil];
      break;
    default:
      break;
  }
}

- (NSDictionary<NSNumber*, NSMenuItem*>*)browserMenuItems {
  return @{};
}

- (id<XNAutocompleteSession>)makeAutocompleteSession {
  return nil;
}

- (NSImage*)faviconForPageURL:(NSString*)url completion:(void (^)(NSImage* image))completion {
  return nil;
}

// Stub: no network in the standalone app.
- (void)prefetchFaviconsForPageURLs:(NSArray<NSString*>*)urls
                         completion:(void (^)(NSInteger stored))completion {
  _prefetchedFavicons = [(_prefetchedFavicons ?: @[]) arrayByAddingObjectsFromArray:urls ?: @[]];
  if (completion) {
    dispatch_async(dispatch_get_main_queue(), ^{
      completion(0);
    });
  }
}

- (void)recordCall:(NSString*)call {
  if (!_recordedCalls) _recordedCalls = [NSMutableArray array];
  [_recordedCalls addObject:call];
}

- (NSArray<NSString*>*)recordedCalls {
  return [_recordedCalls copy] ?: @[];
}

- (BOOL)addTabToFavorites:(XNTab*)tab atIndex:(NSInteger)index {
  [self recordCall:[NSString stringWithFormat:@"addTabToFavorites %@", tab.url]];
  return [super addTabToFavorites:tab atIndex:index];
}

- (NSArray<NSString*>*)prefetchedFaviconURLs {
  return _prefetchedFavicons ?: @[];
}

#pragma mark Profiles (one per Space)

- (XNProfileInfo*)profileInfo {
  XNProfileInfo* info = [[XNProfileInfo alloc] init];
  info.identifier = _space.profileIdentifier;
  info.name = self.profileName ?: _space.name;
  info.emoji = _profileEmoji ?: _space.emoji;
  return info;
}

- (NSArray<XNProfileInfo*>*)profiles {
  NSMutableArray* out = [NSMutableArray array];
  if (!_privateWindow) {
    for (XNMockEngine* engine in _window.engines) [out addObject:engine.profileInfo];
  }
  return out;
}

- (BOOL)canRemoveProfile:(NSString*)profileID {
  return !_privateWindow && _window.engines.count > 1 && [_window engineForProfile:profileID];
}

// The Delete Space flow (the profile's data with it). Settings edits the
// window's shown engine from then on.
- (id<XNBrowserModelProtocol>)removeProfile:(NSString*)profileID {
  if ([self canRemoveProfile:profileID]) {
    [self deleteSpace:[_window engineForProfile:profileID]->_space];
    [_window.shownEngine notify];  // As Chromium's registry: profile pickers refresh.
  }
  return _window.shownEngine;
}

- (void)renameProfile:(NSString*)profileID to:(NSString*)name {
  XNMockEngine* engine = [_window engineForProfile:profileID];
  if (engine && Trimmed(name).length) {
    engine.profileName = Trimmed(name);
    [engine lookChanged];
  }
}

// The profile's settings (created with the defaults).
- (XNProfileSettings*)profileSettings {
  if (!_profileSettings) {
    _profileSettings = [[XNProfileSettings alloc] init];
    _profileSettings.profileID = _space.profileIdentifier ?: @"";
    _profileSettings.searchEngines = XNSortedSearchEngines(@[
      [XNSearchEngineInfo engineWithIdentifier:@"google.com" name:@"Google"],
      [XNSearchEngineInfo engineWithIdentifier:@"duckduckgo.com" name:@"DuckDuckGo"],
      [XNSearchEngineInfo engineWithIdentifier:@"bing.com" name:@"Bing"],
      [XNSearchEngineInfo engineWithIdentifier:@"search.brave.com" name:@"Brave"],
      [XNSearchEngineInfo engineWithIdentifier:@"ecosia.org" name:@"Ecosia"],
    ]);
    _profileSettings.defaultSearchEngineID = @"duckduckgo.com";
    _profileSettings.archiveInterval = [self storedArchiveInterval];
    _profileSettings.downloadDirectory = [NSSearchPathForDirectoriesInDomains(
        NSDownloadsDirectory, NSUserDomainMask, YES) firstObject];
  }
  return _profileSettings;
}

// Runs |block| with |profileID|'s engine (nil + error when the profile
// cannot be "loaded"), at once or on the next run-loop turn.
- (void)withProfile:(NSString*)profileID
                 do:(void (^)(XNMockEngine* _Nullable engine, NSString* _Nullable error))block {
  XNMockWindow* window = _window;
  void (^run)(void) = ^{
    XNMockEngine* engine = [window engineForProfile:profileID];
    if (!engine || [window.failingProfileIDs containsObject:profileID]) {
      block(nil, @"This profile could not be loaded. Try again, or restart Xenon.");
      return;
    }
    block(engine, nil);
  };
  if (window.asyncProfileLoading) {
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
                 do:^(XNMockEngine* engine, NSString* error) {
                   completion([engine.profileSettings copy], error);
                 }];
}

- (void)setProfileSetting:(XNProfileSettingKey)key
                    value:(id)value
               forProfile:(NSString*)profileID
               completion:(XNProfileSettingsCompletion)completion {
  [self recordCall:[NSString stringWithFormat:@"setProfileSetting %ld=%@", (long)key, value]];
  [self withProfile:profileID
                 do:^(XNMockEngine* engine, NSString* error) {
                   XNProfileSettings* record = engine.profileSettings;
                   switch (key) {
                     case XNProfileSettingDefaultSearchEngine:
                       for (XNSearchEngineInfo* e in record.searchEngines) {
                         if ([e.identifier isEqual:value]) {
                           record.defaultSearchEngineID = value;
                         }
                       }
                       break;
                     case XNProfileSettingSearchSuggest:
                       record.searchSuggestEnabled = [value boolValue];
                       break;
                     case XNProfileSettingArchiveInterval:
                       if (!engine) break;
                       engine->_archiveOverride = nil;
                       record.archiveInterval = MAX(0, [value doubleValue]);
                       [NSNotificationCenter.defaultCenter
                           postNotificationName:XNBrowserModelSettingsDidChangeNotification
                                         object:engine];
                       break;
                     case XNProfileSettingDownloadDirectory:
                       if ([value isKindOfClass:NSString.class] && [value length]) {
                         record.downloadDirectory = value;
                       }
                       break;
                   }
                   if (completion) {
                     completion([record copy], error);
                   }
                 }];
}

- (void)openSettingsPage:(NSString*)subpage forProfile:(NSString*)profileID {
  if (XNMockEngine* engine = [_window engineForProfile:profileID]) {
    [_window showEngine:engine];
    [_window recordSettingsPage:subpage profile:profileID];
  }
}

@end
