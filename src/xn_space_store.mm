// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_space_store.h"

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

NSNotificationName const XNSpaceStoreDidChangeNotification = @"XNSpaceStoreDidChangeNotification";
NSNotificationName const XNSpaceStoreTabsDidChangeNotification =
    @"XNSpaceStoreTabsDidChangeNotification";
NSNotificationName const XNSpaceStoreLoadProgressDidChangeNotification =
    @"XNSpaceStoreLoadProgressDidChangeNotification";
NSNotificationName const XNSpaceStoreExtensionsDidChangeNotification =
    @"XNSpaceStoreExtensionsDidChangeNotification";
NSNotificationName const XNSpaceStoreDownloadsDidChangeNotification =
    @"XNSpaceStoreDownloadsDidChangeNotification";
NSNotificationName const XNSpaceStorePermissionPromptDidChangeNotification =
    @"XNSpaceStorePermissionPromptDidChangeNotification";
NSNotificationName const XNSpaceListDidChangeNotification = @"XNSpaceListDidChangeNotification";

@implementation XNSpaceEvent
@end

@implementation XNSpaceStore {
  __weak id _engine;
  NSMutableSet<NSString*>* _completedDownloads;
  NSMutableOrderedSet<NSString*>* _previous;
  NSMutableArray<XNHistoryEntry*>* _visits;
  NSMutableArray<XNTab*>* _recent;  // Most recent first; may hold closed tabs.
}

- (instancetype)initWithEngine:(id)engine {
  if ((self = [super init])) {
    _engine = engine;
    _previous = [NSMutableOrderedSet orderedSet];
    _visits = [NSMutableArray array];
    _favorites = @[];
    _archivedTabs = @[];
    _extensionActions = @[];
    _downloads = @[];
  }
  return self;
}

- (void)markDownloadsSeen {
  _hasUnseenDownloads = NO;
}

- (NSArray<XNHistoryEntry*>*)history {
  return _visits;
}

- (void)recordVisit:(NSString*)url title:(NSString*)title color:(NSColor*)color {
  if ([url isEqualToString:XNNewTabURL]) return;
  NSUInteger index = [_visits indexOfObjectPassingTest:^BOOL(XNHistoryEntry* e, NSUInteger, BOOL*) {
    return [e.url isEqualToString:url];
  }];
  if (index != NSNotFound) [_visits removeObjectAtIndex:index];
  XNHistoryEntry* entry = [[XNHistoryEntry alloc] init];
  entry.url = url;
  entry.title = title;
  entry.date = [NSDate date];
  entry.faviconColor = color;
  [_visits insertObject:entry atIndex:0];
  if (_visits.count > 200) [_visits removeLastObject];
}

- (XNTab*)previousLoadedTabExcluding:(XNTab*)excluded {
  if (!_previous.count) return nil;
  XNTab* best = nil;
  NSUInteger rank = NSNotFound;
  for (XNTab* tab in _space.tabs) {
    if (tab == excluded || tab.unloaded || !tab.itemID) continue;
    NSUInteger index = [_previous indexOfObject:tab.itemID];
    if (index == 0) return tab;
    if (index < rank) {
      rank = index;
      best = tab;
    }
  }
  return best;
}

- (BOOL)canArchiveTab:(XNTab*)tab {
  return tab && !tab.pinned && !tab.isFavorite && !tab.isNewTabPage && [_space.tabs containsObject:tab];
}

- (NSArray<XNTab*>*)inactiveTabsOlderThan:(NSTimeInterval)interval {
  if (interval <= 0) return @[];
  NSDate* cutoff = [NSDate dateWithTimeIntervalSinceNow:-interval];
  NSMutableArray* stale = [NSMutableArray array];
  for (XNTab* tab in _space.tabs) {
    if (!tab.pinned && tab != _activeTab && [tab.lastActiveDate compare:cutoff] == NSOrderedAscending) {
      [stale addObject:tab];
    }
  }
  return stale;
}

- (NSArray<XNTab*>*)recentTabs {
  NSMutableSet* live = [NSMutableSet setWithArray:_space.tabs];
  [live addObjectsFromArray:_favorites];
  NSMutableArray* open = [NSMutableArray arrayWithCapacity:_recent.count];
  for (XNTab* tab in _recent) {
    if ([live containsObject:tab]) [open addObject:tab];
  }
  return open;
}

- (void)recordActiveTab {
  if (!_recent && _space) {
    // A tab's last activity is stamped when it is shown and when it is left,
    // so for every tab but the shown one it is when it was last left.
    NSMutableArray<XNTab*>* seed = [_space.tabs mutableCopy];
    [seed addObjectsFromArray:_favorites];
    [seed sortWithOptions:NSSortStable
          usingComparator:^NSComparisonResult(XNTab* a, XNTab* b) {
            return [b.lastActiveDate ?: NSDate.distantPast
                compare:a.lastActiveDate ?: NSDate.distantPast];
          }];
    _recent = seed;
  }
  if (!_activeTab || _recent.firstObject == _activeTab) {
    return;
  }
  [_recent removeObjectIdenticalTo:_activeTab];
  [_recent insertObject:_activeTab atIndex:0];
  // With many open tabs, prune only when closed entries can justify a scan.
  if (_recent.count > _space.tabs.count + _favorites.count + 64) {
    [_recent setArray:self.recentTabs];
  }
}

- (XNTab*)selectedFavorite {
  return _activeTab.isFavorite ? _activeTab : nil;
}

- (void)apply:(XNSpaceEvent*)event {
  NSNotificationName name = nil;
  NSDictionary* info = nil;
  switch (event.kind) {
    case XNSpaceEventStructure:
      name = XNSpaceStoreDidChangeNotification;
      [[fallthrough]];
    case XNSpaceEventRefresh:
      _space = event.space;
      _favorites = event.favorites ?: @[];
      if (_activeTab != event.activeTab) {
        if (!_activeTab.isFavorite && _activeTab.itemID && [_space.tabs containsObject:_activeTab]) {
          [_previous removeObject:_activeTab.itemID];
          [_previous insertObject:_activeTab.itemID atIndex:0];
          if (_previous.count > 50) [_previous removeObjectAtIndex:50];
        }
        if (event.activeTab.itemID) [_previous removeObject:event.activeTab.itemID];
        _activeTab = event.activeTab;
      }
      _archivedTabs = event.archivedTabs ?: @[];
      [self recordActiveTab];
      break;
    case XNSpaceEventTabs:
      name = XNSpaceStoreTabsDidChangeNotification;
      info = @{@"tabs" : event.tabs ?: @[]};
      break;
    case XNSpaceEventLoadProgress:
      if (!event.tabs.count) return;
      name = XNSpaceStoreLoadProgressDidChangeNotification;
      info = @{@"tab" : event.tabs.firstObject};
      break;
    case XNSpaceEventExtensions:
      name = XNSpaceStoreExtensionsDidChangeNotification;
      _extensionActions = event.extensionActions ?: @[];
      break;
    case XNSpaceEventDownloads: {
      name = XNSpaceStoreDownloadsDidChangeNotification;
      _downloads = event.downloads ?: @[];
      // Initial history is already seen. Subsequent completions belong to this
      // space even while another space owns the toolbar.
      BOOL primed = _completedDownloads != nil;
      if (!primed) _completedDownloads = [NSMutableSet set];
      NSUInteger previous = _completedDownloads.count;
      for (XNDownloadItem* item in _downloads) {
        if (item.state == XNDownloadStateComplete) [_completedDownloads addObject:item.identifier];
      }
      if (primed && _completedDownloads.count > previous) _hasUnseenDownloads = YES;
      break;
    }
    case XNSpaceEventPermissionPrompt:
      name = XNSpaceStorePermissionPromptDidChangeNotification;
      _permissionPrompt = event.permissionPrompt;
      break;
  }
  if (name) {
    [NSNotificationCenter.defaultCenter postNotificationName:name object:_engine userInfo:info];
  }
}

@end
