// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The Xenon browser model. Views only talk to |XNBrowserModelProtocol|; it
// has two implementations:
//  - XNBrowserModel (below): in-memory mock used by the standalone app and the
//    UI tests (fake pages, fake loading, fake history).
//  - XNChromiumBrowserModel (chromium/xn_chromium_browser_model.h): wraps a
//    Browser's TabStripModel; only built in the Chromium GN target.
// XNTab / XNSpace / XNHistoryEntry are plain data shared by both.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString* const XNNewTabURL;
// Posted on any model change. object = the model.
extern NSNotificationName const XNBrowserModelDidChangeNotification;

// Archive interval choices (seconds); 0 means never.
extern const NSTimeInterval XNArchiveIntervalDefault;  // 12 hours.

@interface XNTab : NSObject
+ (instancetype)tabWithTitle:(NSString*)title
                         url:(NSString*)url
                faviconColor:(NSColor*)color;
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, strong) NSColor* faviconColor;
@property(nonatomic) BOOL loading;
@property(nonatomic) BOOL bookmarked;
// The real favicon (Chromium model). When nil, views draw |faviconColor|.
@property(nonatomic, strong, nullable) NSImage* favicon;
// Back / forward availability. The mock derives them from its stacks; the
// Chromium model sets them from the NavigationController.
@property(nonatomic) BOOL canGoBack;
@property(nonatomic) BOOL canGoForward;
// Pinned tabs live in the sidebar's pinned section. The model keeps them
// sorted to the front of their space's |tabs| array.
@property(nonatomic) BOOL pinned;
// Last time the tab became or stopped being the active tab (or its creation
// time). Drives auto-archiving of inactive unpinned tabs.
@property(nonatomic, strong) NSDate* lastActiveDate;
// Mock-only navigation stacks (the Chromium model leaves them empty).
@property(nonatomic, readonly) NSMutableArray<NSString*>* backStack;
@property(nonatomic, readonly) NSMutableArray<NSString*>* forwardStack;
@property(nonatomic, readonly) BOOL isNewTabPage;
// Favorite tabs live only as tiles at the top of the sidebar, shared by all
// spaces. They are never in a space's tab list, never pinned or archived.
@property(nonatomic) BOOL isFavorite;
// A favorite's original page; closing the favorite resets it to this.
@property(nonatomic, copy, nullable) NSString* homeURL;
@property(nonatomic, copy, nullable) NSString* homeTitle;
@end

@interface XNSpace : NSObject
// Stable id (Chromium model: the id tabs are tagged with). 0 in the mock.
@property(nonatomic) NSInteger identifier;
@property(nonatomic, copy) NSString* name;
// Single emoji shown in the sidebar space switcher and header.
@property(nonatomic, copy) NSString* emoji;
@property(nonatomic, readonly) NSMutableArray<XNTab*>* tabs;
// Number of leading tabs that are pinned.
@property(nonatomic, readonly) NSInteger pinnedCount;
@property(nonatomic) NSInteger activeIndex;  // -1 when empty.
// Whether the pinned section under the space header is collapsed.
@property(nonatomic) BOOL pinnedCollapsed;
@end

// A visited page, recorded on navigation.
@interface XNHistoryEntry : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, strong) NSDate* date;
@property(nonatomic, strong) NSColor* faviconColor;
@end

// YES when |input| reads as an address (has a scheme, or a dot and no space).
BOOL XNInputLooksLikeURL(NSString* input);
// The URL |input| navigates to (search URL for plain text); nil if blank.
NSString* _Nullable XNURLForInput(NSString* input);
// Stand-in favicon colour for |url|, stable per host.
NSColor* XNFaviconColorForURL(NSString* url);

// Everything the Xenon views need from a browser. Changes are announced with
// XNBrowserModelDidChangeNotification (object = the model).
@protocol XNBrowserModelProtocol <NSObject>


@property(nonatomic, readonly) NSArray<XNSpace*>* spaces;
// Favorite tiles at the top of the sidebar (shared by every space).
@property(nonatomic, readonly) NSArray<XNTab*>* favorites;
@property(nonatomic, readonly) NSInteger currentSpaceIndex;
@property(nonatomic, readonly) XNSpace* currentSpace;
// The selected favorite when one is showing, else the current space's
// active tab.
@property(nonatomic, readonly, nullable) XNTab* activeTab;
// The favorite currently shown (Arc semantics), or nil. Cleared by selecting
// a space tab or opening a new tab. Switching spaces KEEPS it, since
// favorites are global.
@property(nonatomic, readonly, nullable) XNTab* selectedFavorite;
// Shows |favorite|'s page. Touches no space's tab list.
- (void)selectFavorite:(XNTab*)favorite;
// Unloads the selected favorite (resets it to its home URL, history cleared),
// deselects it and returns to the space's active tab. The tile stays.
- (void)closeSelectedFavorite;

// Unpinned tabs that sat inactive for longer than |archiveInterval| are
// closed by a timer and kept here, most recent first (capped at 50).
@property(nonatomic, readonly) NSArray<XNTab*>* archivedTabs;
// Seconds of inactivity before an unpinned tab is archived; 0 = never.
// Persisted in NSUserDefaults (default 12 hours). The `--archive-after=<s>`
// launch argument overrides it until the setter is used.
@property(nonatomic) NSTimeInterval archiveInterval;
// Closes (archives) every stale unpinned, non-active tab in every space.
// Run by a timer; exposed for testing.
- (void)archiveInactiveTabs;
// Reopens an archived tab in the current space and selects it.
- (void)restoreArchivedTabAtIndex:(NSInteger)index;

// Visited pages, newest first, one entry per URL (max 200).
@property(nonatomic, readonly) NSArray<XNHistoryEntry*>* history;
// Makes |tab| the shown tab, switching space (or selecting the favorite) as
// needed. No-op for a tab that is no longer open.
- (void)selectTab:(XNTab*)tab;

- (void)selectSpaceAtIndex:(NSInteger)index;
- (void)addSpaceNamed:(NSString*)name;
- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji;
- (void)selectTabAtIndex:(NSInteger)index;
- (void)selectNextTab;
- (void)selectPreviousTab;
// Opens a tab in the current space (New Tab page when |url| is nil) and
// selects it. Returns the new tab (nil if it could not be opened).
- (nullable XNTab*)addNewTabWithURL:(nullable NSString*)url;
// Command bar Enter in new-tab mode: a new foreground tab navigated to
// |input| (URL or search terms) in one step.
- (void)openNewTabWithInput:(NSString*)input;
- (void)closeTabAtIndex:(NSInteger)index;
- (void)closeOtherTabsExceptIndex:(NSInteger)index;
- (void)duplicateTabAtIndex:(NSInteger)index;
- (void)moveTabAtIndex:(NSInteger)from toIndex:(NSInteger)to;
// Moves |tab| (from whichever space holds it) into space |spaceIndex| at
// |index| of that space's tab array counted without |tab|, pinned or
// unpinned; |index| is clamped to that section. Within one space the active
// tab stays active. Across spaces the source space picks a neighbour if |tab|
// was its active tab, and |tab| becomes the destination's active tab (the
// destination becomes the current space). Used by sidebar drag-to-reorder.
- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned;
// Pins / unpins and moves the tab to the end of the pinned section / the
// start of the unpinned section.
- (void)togglePinAtIndex:(NSInteger)index;

// Navigation on the active tab. |input| may be a URL or search terms.
- (void)navigateActiveTabTo:(NSString*)input;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stopLoading;
- (void)toggleBookmarkOnActiveTab;
- (void)togglePinOnActiveTab;

@end

// In-memory mock implementation (standalone app and UI tests).
@interface XNBrowserModel : NSObject <XNBrowserModelProtocol>
// Populated with the sample data shown in the Figma file.
+ (instancetype)sampleModel;
// One "Work" space with a single New Tab page, same pinned tiles.
+ (instancetype)emptyModel;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_
