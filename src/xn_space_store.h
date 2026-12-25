// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// One-way data flow between a Space's engine and the views
// (docs/xenon-shell-plan.md): the UI sends a command to the engine
// (xn_space_engine.h), Chromium applies it, the engine emits an XNSpaceEvent,
// the Space's XNSpaceStore applies it and announces the change, the views
// redraw from the store. Changes Chromium makes by itself (links,
// window.open, extensions, crashes, background loads) take the same path.
// A store holds exactly one Space; the shell lists every Space of its window
// (XNSpaceList), each read from its own store.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_STORE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_STORE_H_

#import <Foundation/Foundation.h>

@class NSColor;
@class XNHistoryEntry;
@class XNDownloadItem;
@class XNExtensionAction;
@class XNPermissionPrompt;
@class XNSpace;
@class XNTab;

NS_ASSUME_NONNULL_BEGIN

// What the store announces after applying an event; object = the engine.
// Structure: anything (the Space's look, rows, active tab, favorites,
// archive). Tabs: only the content (title, icon, loading, ...) of
// userInfo[@"tabs"]. LoadProgress: userInfo[@"tab"]'s |loadProgress|.
extern NSNotificationName const XNSpaceStoreDidChangeNotification;
extern NSNotificationName const XNSpaceStoreTabsDidChangeNotification;
extern NSNotificationName const XNSpaceStoreLoadProgressDidChangeNotification;
extern NSNotificationName const XNSpaceStoreExtensionsDidChangeNotification;
extern NSNotificationName const XNSpaceStoreDownloadsDidChangeNotification;
extern NSNotificationName const XNSpaceStorePermissionPromptDidChangeNotification;

typedef NS_ENUM(NSInteger, XNSpaceEventKind) {
  XNSpaceEventStructure,
  // The engine re-read its state and nothing visible changed (a registry
  // save): the store takes it without announcing.
  XNSpaceEventRefresh,
  XNSpaceEventTabs,
  XNSpaceEventLoadProgress,
  XNSpaceEventExtensions,
  XNSpaceEventDownloads,
  XNSpaceEventPermissionPrompt,
};

// A change reported by an engine. Only the fields of its kind are read.
@interface XNSpaceEvent : NSObject
@property(nonatomic) XNSpaceEventKind kind;
// Structure, Refresh: the Space state as it is now.
@property(nonatomic, strong) XNSpace* space;
@property(nonatomic, copy) NSArray<XNTab*>* favorites;
@property(nonatomic, strong, nullable) XNTab* activeTab;
@property(nonatomic, copy) NSArray<XNTab*>* archivedTabs;
// Tabs, LoadProgress: the tabs whose content changed.
@property(nonatomic, copy) NSArray<XNTab*>* tabs;
// Extensions / Downloads: the new list.
@property(nonatomic, copy) NSArray<XNExtensionAction*>* extensionActions;
@property(nonatomic, copy) NSArray<XNDownloadItem*>* downloads;
// PermissionPrompt: the page's pending request (nil: none).
@property(nonatomic, strong, nullable) XNPermissionPrompt* permissionPrompt;
@end

// What the views draw for one engine. Changed only by -apply:, which only the
// engine calls; the views read it and send commands to the engine. Engines
// keep emitting while their Space is hidden, so every store stays current.
@interface XNSpaceStore : NSObject
// |engine| is the object of the store's notifications.
- (instancetype)initWithEngine:(id)engine NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property(nonatomic, readonly, nullable) XNSpace* space;
// The Space's favorite tiles.
@property(nonatomic, readonly) NSArray<XNTab*>* favorites;
// The selected favorite when one is showing, else the Space's active tab;
// nil in the empty state.
@property(nonatomic, readonly, nullable) XNTab* activeTab;
// |activeTab| when it is a favorite.
@property(nonatomic, readonly, nullable) XNTab* selectedFavorite;
// Archived tabs, most recent first.
@property(nonatomic, readonly) NSArray<XNTab*>* archivedTabs;
// Pinned first (in pin order), then the rest by name.
@property(nonatomic, readonly) NSArray<XNExtensionAction*>* extensionActions;
// Recent downloads, newest first.
@property(nonatomic, readonly) NSArray<XNDownloadItem*>* downloads;
@property(nonatomic, readonly) BOOL hasUnseenDownloads;
- (void)markDownloadsSeen;
// The shown page's permission request, kept while the Space is hidden or not
// bound yet: the shell shows it whenever it shows this store.
@property(nonatomic, readonly, nullable) XNPermissionPrompt* permissionPrompt;
// The Space's tabs and favorites by last activation, most recent (the shown
// one) first; closed tabs drop out. Recorded from every event's |activeTab|,
// so any path that shows a tab counts. The first state seeds it from the
// tabs' |lastActiveDate| (saved in Xenon State), so a relaunch keeps the
// order.
@property(nonatomic, readonly) NSArray<XNTab*>* recentTabs;

// Page history and close fallback are separate from the switcher, which
// can also offer favorites and unloaded tabs from a previous session.
@property(nonatomic, readonly) NSArray<XNHistoryEntry*>* history;
- (void)recordVisit:(NSString*)url title:(NSString*)title color:(NSColor*)color;
- (nullable XNTab*)previousLoadedTabExcluding:(nullable XNTab*)excluded;
- (BOOL)canArchiveTab:(nullable XNTab*)tab;
- (NSArray<XNTab*>*)inactiveTabsOlderThan:(NSTimeInterval)interval;
- (void)apply:(XNSpaceEvent*)event;
@end

// Posted when the list's Spaces are added, removed, reordered or change
// their look; object = the list. (A Space whose engine comes or goes keeps
// its entry's look; a switch rebinds the shell, which reloads anyway.)
extern NSNotificationName const XNSpaceListDidChangeNotification;

// The Spaces a shell switches between, in order. Each entry is its own
// store's Space (the window host lists its engines' stores; an engine alone
// lists its own Space; the mock engine lists its spaces).
@protocol XNSpaceList <NSObject>
@property(nonatomic, readonly) NSArray<XNSpace*>* spaces;
// The Space the shell shows.
@property(nonatomic, readonly) NSInteger currentSpaceIndex;
// Window hosts with live pages use stable registry IDs throughout a slide.
// Standalone only blends its AppKit previews.
@optional
- (void)prewakeSpace:(NSInteger)spaceID;
- (void)slideNearlyLandedAtSpace:(NSInteger)spaceID;
- (void)slideFromSpace:(NSInteger)from toSpace:(NSInteger)to progress:(CGFloat)progress side:(NSInteger)side;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_STORE_H_
