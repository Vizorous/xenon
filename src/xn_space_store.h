// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// One-way data flow between a Space's engine and the views
// (docs/xenon-shell-plan.md): the UI sends a command to the engine
// (xn_space_engine.h), Chromium applies it, the engine emits an XNSpaceEvent,
// the Space's XNSpaceStore applies it and announces the change, the views
// redraw from the store. Changes Chromium makes by itself (links,
// window.open, extensions, crashes, background loads) take the same path.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_STORE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_STORE_H_

#import <Foundation/Foundation.h>

@class XNDownloadItem;
@class XNExtensionAction;
@class XNSpace;
@class XNTab;

NS_ASSUME_NONNULL_BEGIN

// What the store announces after applying an event; object = the engine.
// Structure: anything (rows, order, current Space, active tab, favorites,
// archive). Tabs: only the content (title, icon, loading, ...) of
// userInfo[@"tabs"]. LoadProgress: userInfo[@"tab"]'s |loadProgress|.
extern NSNotificationName const XNSpaceStoreDidChangeNotification;
extern NSNotificationName const XNSpaceStoreTabsDidChangeNotification;
extern NSNotificationName const XNSpaceStoreLoadProgressDidChangeNotification;
extern NSNotificationName const XNSpaceStoreExtensionsDidChangeNotification;
extern NSNotificationName const XNSpaceStoreDownloadsDidChangeNotification;

typedef NS_ENUM(NSInteger, XNSpaceEventKind) {
  XNSpaceEventStructure,
  // The engine re-read its state and nothing visible changed (a registry
  // save, another member's rows): the store takes it without announcing.
  XNSpaceEventRefresh,
  XNSpaceEventTabs,
  XNSpaceEventLoadProgress,
  XNSpaceEventExtensions,
  XNSpaceEventDownloads,
};

// A change reported by an engine. Only the fields of its kind are read.
@interface XNSpaceEvent : NSObject
@property(nonatomic) XNSpaceEventKind kind;
// Structure, Refresh: the Space state as it is now.
@property(nonatomic, copy) NSArray<XNSpace*>* spaces;
@property(nonatomic) NSInteger currentSpaceIndex;
@property(nonatomic, copy) NSArray<XNTab*>* favorites;
@property(nonatomic, strong, nullable) XNTab* activeTab;
@property(nonatomic, copy) NSArray<XNTab*>* archivedTabs;
// Tabs, LoadProgress: the tabs whose content changed.
@property(nonatomic, copy) NSArray<XNTab*>* tabs;
// Extensions / Downloads: the new list.
@property(nonatomic, copy) NSArray<XNExtensionAction*>* extensionActions;
@property(nonatomic, copy) NSArray<XNDownloadItem*>* downloads;
@end

// What the views draw for one engine. Changed only by -apply:, which only the
// engine calls; the views read it and send commands to the engine. Engines
// keep emitting while their Space is hidden, so every store stays current.
@interface XNSpaceStore : NSObject
// |engine| is the object of the store's notifications.
- (instancetype)initWithEngine:(id)engine NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, readonly) NSArray<XNSpace*>* spaces;
@property(nonatomic, readonly) NSInteger currentSpaceIndex;
@property(nonatomic, readonly, nullable) XNSpace* currentSpace;
// The current Space's favorite tiles (each Space has its own list).
@property(nonatomic, readonly) NSArray<XNTab*>* favorites;
// The selected favorite when one is showing, else the current Space's active
// tab; nil in the empty state.
@property(nonatomic, readonly, nullable) XNTab* activeTab;
// |activeTab| when it is a favorite.
@property(nonatomic, readonly, nullable) XNTab* selectedFavorite;
// Archived tabs, most recent first.
@property(nonatomic, readonly) NSArray<XNTab*>* archivedTabs;
// Pinned first (in pin order), then the rest by name.
@property(nonatomic, readonly) NSArray<XNExtensionAction*>* extensionActions;
// Recent downloads, newest first.
@property(nonatomic, readonly) NSArray<XNDownloadItem*>* downloads;

- (void)apply:(XNSpaceEvent*)event;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_STORE_H_
