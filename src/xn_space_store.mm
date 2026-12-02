// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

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
}

- (instancetype)initWithEngine:(id)engine {
  if ((self = [super init])) {
    _engine = engine;
    _favorites = @[];
    _archivedTabs = @[];
    _extensionActions = @[];
    _downloads = @[];
  }
  return self;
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
      _activeTab = event.activeTab;
      _archivedTabs = event.archivedTabs ?: @[];
      break;
    case XNSpaceEventTabs:
      name = XNSpaceStoreTabsDidChangeNotification;
      info = @{@"tabs" : event.tabs ?: @[]};
      break;
    case XNSpaceEventLoadProgress:
      name = XNSpaceStoreLoadProgressDidChangeNotification;
      info = @{@"tab" : event.tabs.firstObject};
      break;
    case XNSpaceEventExtensions:
      name = XNSpaceStoreExtensionsDidChangeNotification;
      _extensionActions = event.extensionActions ?: @[];
      break;
    case XNSpaceEventDownloads:
      name = XNSpaceStoreDownloadsDidChangeNotification;
      _downloads = event.downloads ?: @[];
      break;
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
