// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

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

NSArray<NSNumber*>* XNArchiveIntervalChoices(void) {
  return @[ @(12 * 3600), @(24 * 3600), @(7 * 86400), @(30 * 86400), @0 ];
}

NSArray<NSString*>* XNArchiveIntervalTitles(void) {
  return @[ @"12 hours", @"24 hours", @"7 days", @"30 days", @"Never" ];
}
const NSInteger kXNMaxFavorites = 12;
const NSUInteger kXNMaxArchivedTabs = 50;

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

NSString* XNSpaceTextStyleName(XNSpaceTextStyle style) {
  return style == XNSpaceTextStyleDark ? @"dark" : style == XNSpaceTextStyleLight ? @"light" : nil;
}

XNSpaceTextStyle XNSpaceTextStyleFromName(id name) {
  if ([name isEqual:@"dark"]) return XNSpaceTextStyleDark;
  if ([name isEqual:@"light"]) return XNSpaceTextStyleLight;
  return XNSpaceTextStyleAuto;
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
  if (NSString* text = XNSpaceTextStyleName(space.textStyle)) {
    d[@"text_style"] = text;
  }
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
  space.textStyle = XNSpaceTextStyleFromName(d[@"text_style"]);  // Missing: auto.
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

@implementation XNFolder
@end

@implementation XNSpace

- (instancetype)init {
  if ((self = [super init])) {
    _tabs = [NSMutableArray array];
    _folders = [NSMutableArray array];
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

@implementation XNSpace (Folders)

- (XNFolder*)folderWithID:(NSString*)identifier {
  if (!identifier.length) return nil;
  for (XNFolder* f in self.folders) {
    if ([f.identifier isEqualToString:identifier]) return f;
  }
  return nil;
}

- (XNFolder*)parentOfFolder:(XNFolder*)folder {
  XNFolder* parent = [self folderWithID:folder.parentID];
  return parent == folder ? nil : parent;
}

- (NSArray<XNFolder*>*)childFoldersOf:(XNFolder*)parent {
  NSMutableArray* out = [NSMutableArray array];
  for (XNFolder* f in self.folders) {
    if ([self parentOfFolder:f] == parent) [out addObject:f];
  }
  return out;
}

- (NSArray<XNTab*>*)pinnedTabsInFolder:(XNFolder*)folder {
  NSMutableArray* out = [NSMutableArray array];
  for (XNTab* tab in self.tabs) {
    if (!tab.pinned) break;
    if ([self folderWithID:tab.folderID] == folder) [out addObject:tab];
  }
  return out;
}

- (NSInteger)depthOfFolder:(XNFolder*)folder {
  NSInteger depth = 0;
  XNFolder* f = [self parentOfFolder:folder];
  NSInteger limit = self.folders.count;
  while (f && depth < limit) {
    ++depth;
    f = [self parentOfFolder:f];
  }
  return depth;
}

- (BOOL)folder:(XNFolder*)folder isWithin:(XNFolder*)ancestor {
  NSUInteger remaining = self.folders.count;
  for (XNFolder* f = folder; f && remaining; f = [self parentOfFolder:f], --remaining) {
    if (f == ancestor) return YES;
  }
  return NO;
}

- (NSSet<NSString*>*)subtreeIDsForFolder:(XNFolder*)folder {
  // The folder-only traversal includes collapsed children in preorder.
  NSMutableArray<NSNumber*>* depths = [NSMutableArray array];
  NSArray<XNFolder*>* order = [self pinnedItemsWithDepths:depths foldersOnly:YES];
  NSMutableSet* ids = [NSMutableSet setWithObject:folder.identifier];
  NSUInteger start = [order indexOfObjectIdenticalTo:folder];
  if (start == NSNotFound) return ids;
  for (NSUInteger i = start + 1; i < order.count && depths[i].integerValue > depths[start].integerValue; ++i) {
    [ids addObject:order[i].identifier];
  }
  return ids;
}

- (NSArray*)pinnedRowItems {
  return [self pinnedItemsWithDepths:nil foldersOnly:NO];
}

- (NSArray*)pinnedItemsWithDepths:(NSMutableArray<NSNumber*>*)depths foldersOnly:(BOOL)foldersOnly {
  if (!self.folders.count) {
    if (foldersOnly) return @[];
    NSInteger count = self.pinnedCount;
    for (NSInteger i = 0; i < count; ++i) [depths addObject:@0];
    return [self.tabs subarrayWithRange:NSMakeRange(0, count)];
  }

  // A fresh index reflects in-place reparenting and sibling reordering.
  // Append tabs last so every folder's child folders precede its tabs.
  NSMutableArray* roots = [NSMutableArray array];
  NSMutableDictionary<NSString*, NSMutableArray*>* children = [NSMutableDictionary dictionary];
  for (XNFolder* f in self.folders) children[f.identifier] = [NSMutableArray array];
  for (XNFolder* f in self.folders) {
    NSMutableArray* parent = f.parentID ? children[f.parentID] : nil;
    if (parent == children[f.identifier]) parent = nil;
    [parent ?: roots addObject:f];
  }
  if (!foldersOnly) {
    for (XNTab* tab in self.tabs) {
      if (!tab.pinned) break;
      NSMutableArray* parent = tab.folderID ? children[tab.folderID] : nil;
      [parent ?: roots addObject:tab];
    }
  }

  NSMutableArray* rows = [NSMutableArray array];
  auto append = [&](auto& visit, NSArray* items, NSInteger depth) -> void {
    for (id item in items) {
      [rows addObject:item];
      [depths addObject:@(depth)];
      if (![item isKindOfClass:XNFolder.class]) continue;
      XNFolder* folder = item;
      if (foldersOnly || !folder.collapsed) visit(visit, children[folder.identifier], depth + 1);
    }
  };
  append(append, roots, 0);
  return rows;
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

#pragma mark - Shared tab commands

// Both concrete engines implement the remaining Space operations.
@interface XNTabEngine (SpaceProvider) <XNSpaceEngine>
@end

@implementation XNTabEngine

@synthesize store = _store;
@synthesize space = _space;
@synthesize privateWindow = _privateWindow;

- (instancetype)init {
  if ((self = [super init])) {
    _store = [[XNSpaceStore alloc] initWithEngine:self];
    _space = [[XNSpace alloc] init];
    _archivedTabs = [NSMutableArray array];
    __weak XNTabEngine* weakSelf = self;
    _archiveTimer = [NSTimer scheduledTimerWithTimeInterval:30 repeats:YES block:^(NSTimer*) {
      [weakSelf archiveInactiveTabs];
    }];
  }
  return self;
}

- (void)dealloc {
  [_archiveTimer invalidate];
}

- (void)archiveInactiveTabs {
  NSArray* inactive = [_store inactiveTabsOlderThan:self.archiveInterval];
  if (inactive.count) [self archiveTabs:inactive];
}

- (void)archiveTab:(XNTab*)tab {
  if ([_store canArchiveTab:tab]) [self archiveTabs:@[ tab ]];
}

- (void)emit:(XNSpaceEventKind)kind tabs:(NSArray<XNTab*>*)tabs {
  XNSpaceEvent* event = [[XNSpaceEvent alloc] init];
  event.kind = kind;
  switch (kind) {
    case XNSpaceEventStructure:
    case XNSpaceEventRefresh:
      event.space = _space;
      event.favorites = _space.favorites;
      event.activeTab = self.activeTab;
      event.archivedTabs = _archivedTabs;
      break;
    case XNSpaceEventTabs:
    case XNSpaceEventLoadProgress:
      event.tabs = tabs;
      break;
    case XNSpaceEventExtensions:
      event.extensionActions = self.extensionActions;
      break;
    case XNSpaceEventDownloads:
      event.downloads = self.downloads;
      break;
    case XNSpaceEventPermissionPrompt:
      event.permissionPrompt = _permissionPrompt;
      break;
  }
  [_store apply:event];
}

- (NSArray<XNHistoryEntry*>*)history {
  return _store.history;
}

- (XNTab*)rowAtIndex:(NSInteger)index {
  return index >= 0 && index < (NSInteger)_space.tabs.count ? _space.tabs[index] : nil;
}

- (NSDate*)trackActiveTab:(XNTab*)tab {
  if (tab == _trackedActive) return nil;
  NSDate* now = [NSDate date];
  _trackedActive.lastActiveDate = now;
  tab.lastActiveDate = now;
  _trackedActive = tab;
  return now;
}

- (XNTab*)rowAfterClosingFavorite {
  XNTab* previous = [_store previousLoadedTabExcluding:nil] ?: [self rowAtIndex:_space.activeIndex];
  if (previous && !previous.unloaded) return previous;
  for (XNTab* tab in _space.tabs) {
    if (!tab.unloaded) return tab;
  }
  return nil;
}

- (void)selectTabAtIndex:(NSInteger)index {
  if (XNTab* tab = [self rowAtIndex:index]) [self showTab:tab];
}

- (void)closeTabAtIndex:(NSInteger)index {
  if (XNTab* tab = [self rowAtIndex:index]) [self closeRow:tab];
}

- (void)closeOtherTabsExceptIndex:(NSInteger)index {
  XNTab* keep = [self rowAtIndex:index];
  if (!keep) return;
  // Snapshot identities before activating the survivor. Opening an unloaded
  // row can replace the initial New Tab page and shift every subsequent index.
  NSMutableArray* others = [NSMutableArray array];
  for (XNTab* tab in _space.tabs) {
    if (tab != keep && !tab.pinned) [others addObject:tab];
  }
  [self closeRows:others keeping:keep];
}

// A close can synchronously reorder rows. Only close original targets still
// in this space. A "below" command also spares tabs pinned during a close.
- (void)closeFromIndex:(NSInteger)start selection:(NSSet<XNTab*>*)selection {
  NSArray<XNTab*>* order = [_space.tabs copy];
  for (NSInteger i = (NSInteger)order.count - 1; i >= start; --i) {
    XNTab* tab = order[i];
    if (selection ? ![selection containsObject:tab] : tab.pinned) continue;
    BOOL unchanged = i < (NSInteger)_space.tabs.count && _space.tabs[i] == tab;
    if (unchanged || [_space.tabs containsObject:tab]) [self closeRow:tab];
  }
}

- (void)closeTabs:(NSArray<XNTab*>*)tabs {
  [self closeFromIndex:0 selection:[NSSet setWithArray:tabs]];
}

- (void)closeTabsBelowIndex:(NSInteger)index {
  if ([self rowAtIndex:index]) [self closeFromIndex:MAX(_space.pinnedCount, index + 1) selection:nil];
}

- (void)duplicateTabAtIndex:(NSInteger)index {
  if (XNTab* tab = [self rowAtIndex:index]) [self duplicateRow:tab atIndex:index];
}

- (void)selectAdjacentTab:(NSInteger)delta {
  NSInteger n = _space.tabs.count;
  NSInteger row = _space.selectedFavorite ? -1 : _space.activeIndex;
  if (!n || (n == 1 && row == 0)) return;
  // With no selected row, enter the list at the first or last tab.
  [self selectTabAtIndex:row < 0 ? (delta > 0 ? 0 : n - 1) : (row + delta + n) % n];
}

- (void)selectNextTab { [self selectAdjacentTab:1]; }
- (void)selectPreviousTab { [self selectAdjacentTab:-1]; }

- (void)moveTabAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  XNTab* tab = [self rowAtIndex:from];
  if (!tab) return;
  NSInteger n = _space.tabs.count;
  NSInteger boundary = _space.pinnedCount;
  to = tab.pinned ? std::clamp<NSInteger>(to, 0, boundary - 1) : std::clamp(to, boundary, n - 1);
  if (from != to) [self placeLocalTab:tab pinned:tab.pinned atIndex:to];
}

- (void)togglePinAtIndex:(NSInteger)index {
  XNTab* tab = [self rowAtIndex:index];
  if (!tab) return;
  // Destination indices exclude the moving row. Both operations land
  // immediately at the boundary of the two sections.
  [self placeLocalTab:tab pinned:!tab.pinned atIndex:_space.pinnedCount - tab.pinned];
}

- (void)togglePinOnActiveTab {
  XNTab* tab = self.activeTab;
  if (tab && !tab.isFavorite) [self togglePinAtIndex:[_space.tabs indexOfObjectIdenticalTo:tab]];
}

#pragma mark Folders

- (XNFolder*)createFolderNamed:(NSString*)name parent:(XNFolder*)parent {
  if (parent && [_space folderWithID:parent.identifier] != parent) parent = nil;
  NSString* trimmed = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  XNFolder* folder = [[XNFolder alloc] init];
  folder.identifier = NSUUID.UUID.UUIDString.lowercaseString;
  folder.name = trimmed.length ? trimmed : @"New Folder";
  folder.parentID = parent.identifier;
  [_space.folders addObject:folder];
  [self foldersChanged];
  return folder;
}

- (void)renameFolder:(XNFolder*)folder to:(NSString*)name {
  NSString* trimmed = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (![_space.folders containsObject:folder] || !trimmed.length ||
      [folder.name isEqualToString:trimmed]) {
    return;
  }
  folder.name = trimmed;
  [self foldersChanged];
}

- (void)setFolder:(XNFolder*)folder collapsed:(BOOL)collapsed {
  if (![_space.folders containsObject:folder] || folder.collapsed == collapsed) return;
  folder.collapsed = collapsed;
  [self foldersChanged];
}

- (void)deleteFolder:(XNFolder*)folder {
  if (![_space.folders containsObject:folder]) return;
  NSString* up = [_space parentOfFolder:folder].identifier;
  for (XNFolder* child in _space.folders) {
    if ([child.parentID isEqualToString:folder.identifier]) child.parentID = up;
  }
  for (XNTab* tab in _space.tabs) {
    if (tab.pinned && [tab.folderID isEqualToString:folder.identifier]) tab.folderID = up;
  }
  [_space.folders removeObjectIdenticalTo:folder];
  [self foldersChanged];
}

- (BOOL)moveFolder:(XNFolder*)folder toParent:(XNFolder*)parent beforeFolder:(XNFolder*)before {
  if (![_space.folders containsObject:folder]) return NO;
  if (parent && ([_space folderWithID:parent.identifier] != parent || [_space folder:parent isWithin:folder])) {
    return NO;
  }
  if (before == folder && [_space parentOfFolder:folder] == parent) return YES;
  [_space.folders removeObjectIdenticalTo:folder];
  folder.parentID = parent.identifier;
  NSUInteger at = before && [_space parentOfFolder:before] == parent
                      ? [_space.folders indexOfObjectIdenticalTo:before] : NSNotFound;
  [_space.folders insertObject:folder atIndex:at == NSNotFound ? _space.folders.count : at];
  [self foldersChanged];
  return YES;
}

- (void)moveTabs:(NSArray<XNTab*>*)tabs toFolder:(XNFolder*)folder beforeTab:(XNTab*)before {
  // A folder menu or drag can outlive the destination.
  if (folder && ![_space.folders containsObject:folder]) return;
  NSMutableOrderedSet* moving = [NSMutableOrderedSet orderedSetWithArray:tabs];
  [moving intersectSet:[NSSet setWithArray:_space.tabs]];
  if (!moving.count) return;

  NSInteger pinned = 0, index = -1;
  for (XNTab* tab in _space.tabs) {
    if (!tab.pinned) break;
    if ([moving containsObject:tab]) continue;
    BOOL inside = folder ? [tab.folderID isEqualToString:folder.identifier] : !tab.folderID.length;
    if (inside && tab == before) {
      index = pinned;
      break;
    }
    ++pinned;
    if (folder && inside) index = pinned;
  }
  [self pinTabs:moving.array folderID:folder.identifier atIndex:index < 0 ? pinned : index];
}

- (BOOL)canAddTabToFavorites:(XNTab*)tab {
  return !_privateWindow && tab && !tab.isFavorite && !tab.isNewTabPage &&
         _store.space.favorites.count < (NSUInteger)kXNMaxFavorites && [_store.space.tabs containsObject:tab];
}

- (BOOL)addTabToFavorites:(XNTab*)tab atIndex:(NSInteger)index {
  if (![self canAddTabToFavorites:tab]) return NO;
  id record = [self convertTabToFavorite:tab];
  if (!record) return NO;
  NSMutableArray* records = self.favoriteRecords;
  [records insertObject:record atIndex:MIN((NSUInteger)index, records.count)];
  [self favoritesChanged];
  return YES;
}

- (XNTab*)openFavoriteInNewTab:(XNTab*)favorite {
  NSString* url = favorite.url.length ? favorite.url : favorite.homeURL;
  return url.length && [_space.favorites containsObject:favorite] ? [self addNewTabWithURL:url] : nil;
}

- (void)moveFavoriteAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  NSMutableArray* records = self.favoriteRecords;
  if (from < 0 || from >= (NSInteger)records.count) return;
  to = std::clamp<NSInteger>(to, 0, records.count - 1);
  if (from == to) return;
  id record = records[from];
  [records removeObjectAtIndex:from];
  [records insertObject:record atIndex:to];
  [self favoritesChanged];
}

- (void)addSpaceNamed:(NSString*)name {
  [self addSpaceNamed:name emoji:@"✨"];
}

- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji {
  if (!_privateWindow) [self createSpace:name emoji:emoji withProfile:NO];
}

- (XNProfileInfo*)addProfileNamed:(NSString*)name emoji:(NSString*)emoji {
  if (_privateWindow) return nil;
  NSString* trimmed = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  return [self createSpace:trimmed.length ? trimmed : @"Profile" emoji:emoji withProfile:YES];
}

- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                   forSpace:(XNSpace*)space {
  [self setBackgroundPoints:points patternID:patternID patternOpacity:opacity
                       seed:space.backgroundSeed forSpace:space];
}

@end
