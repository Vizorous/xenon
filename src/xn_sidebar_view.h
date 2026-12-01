// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The spaces sidebar: one Liquid Glass panel (NSGlassEffectView, r=16)
// holding the window controls, space header, favorite tiles, pinned tabs,
// "+ New Tab", the vertical tab list and the footer (settings button, space
// switcher, new space). Figma nodes 1:62 / 1:135.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SIDEBAR_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SIDEBAR_VIEW_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

NS_ASSUME_NONNULL_BEGIN

@protocol XNBrowserModelProtocol;
@class XNTab;

// Per-row tile counts of |n| favorites in a box |width| wide.
NSArray<NSNumber*>* XNFavoriteRowCountsForTesting(NSUInteger n, CGFloat width);
extern const CGFloat kXNSidebarWidth;  // 248
// Test hook: how many AX value-changed notifications rows / tiles have posted.
extern NSUInteger XNSidebarAccessibilityValueChangeCount(void);

// A tab's media buttons: play / pause (when media plays or was paused from
// it) and mute (when the tab played sound recently; shows the muted state).
// Each button is its own click target (the row / tile under it is not
// selected), fades and scales in and out (instant with Reduce Motion) and
// has an accessibility label ("Pause Media" / "Play Media", "Mute Tab" /
// "Unmute Tab").
// Rows: the buttons sit side by side, right-aligned (play / pause, then
// mute). Favorite tiles (|compact|): smaller, in the top corners (play /
// pause left, mute right) so the favicon stays clear.
@interface XNTabMediaControlsView : NSView
- (instancetype)initCompact:(BOOL)compact;
@property(nonatomic, readonly) BOOL compact;
// Shows |tab|'s state; |animated| fades / scales the buttons that appear or
// go (ignored with Reduce Motion).
- (void)updateForTab:(nullable XNTab*)tab animated:(BOOL)animated;
@property(nonatomic, readonly) NSButton* muteButton;
@property(nonatomic, readonly) NSButton* playPauseButton;
// The target state (YES as soon as a button starts appearing, NO as soon as
// it starts going).
@property(nonatomic, readonly) BOOL muteShown;
@property(nonatomic, readonly) BOOL playPauseShown;
// Width the shown buttons take in a row (0 when none).
@property(nonatomic, readonly) CGFloat contentWidth;
@property(nonatomic, copy, nullable) void (^onToggleMute)(void);
@property(nonatomic, copy, nullable) void (^onTogglePlayPause)(void);
// Fired when |contentWidth| changes (the row moves its title).
@property(nonatomic, copy, nullable) void (^onContentWidthChanged)(void);
@end

// One vertical tab row. Figma component "SidebarTab" (1:58):
// 16pt favicon, 13pt fading title, 10pt radius, Liquid Glass when active.
// Also used for the pinned section.
@interface XNSidebarTabRow : XNSelectableBoxView
- (instancetype)initWithTab:(XNTab*)tab active:(BOOL)active;
@property(nonatomic, readonly) XNTab* tab;
// Table reuse: the row is positioned by its table (no Auto Layout height),
// and a recycled row is re-pointed at another tab, clean (unhovered,
// unpressed, no glass unless |active|, no ghost).
- (void)useFrameLayout;
- (void)configureWithTab:(XNTab*)tab active:(BOOL)active;
@property(nonatomic) BOOL active;
// The hover close button (an X; a minus on pinned rows: closes the page, the
// tab stays pinned). Tests.
@property(nonatomic, readonly) NSButton* closeButton;
// Play / pause and mute buttons (left of the close button).
@property(nonatomic, readonly) XNTabMediaControlsView* mediaControls;
@property(nonatomic, copy, nullable) void (^onToggleMute)(void);
@property(nonatomic, copy, nullable) void (^onTogglePlayPause)(void);
@property(nonatomic, copy, nullable) void (^onSelect)(void);
@property(nonatomic, copy, nullable) void (^onClose)(void);
@property(nonatomic, copy, nullable) NSMenu* _Nullable (^menuProvider)(void);
// Fired once when a press moves more than 4pt (drag-to-reorder); the press
// is cancelled and no click follows. |start| is the mouse-down point.
@property(nonatomic, copy, nullable) void (^onDragBegin)(NSEvent* event,
                                                         NSPoint startInWindow);
// The "shadow" left in a dragged tab's slot: ~30% opacity, no glass.
@property(nonatomic) BOOL ghost;
// Keyboard focus ring (sidebar keyboard navigation): a 2pt accent outline.
@property(nonatomic) BOOL keyFocused;
// Accessibility: the row is ONE VoiceOver element: label = tab title, role =
// row, value = "selected, pinned, playing audio, muted" (what applies),
// press = select, custom actions = Close Tab (+ Mute / Pause when shown).
@end

@class XNGlassView;

@interface XNSidebarView : NSView
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
// Setting another model (a Space switch) redraws the sidebar from its store.
@property(nonatomic) id<XNBrowserModelProtocol> model;
// The space-name header below the favorites; click collapses the pinned tabs.
@property(nonatomic, readonly) NSView* spaceHeader;
// Where the favorites go, directly below the traffic-lights row: the tile
// box when there are favorites, else the empty-state drop box (one of them is
// visible). Private windows show neither.
@property(nonatomic, readonly) NSView* favoritesBoxView;
// The drop highlight behind the favorite tiles: extends past them by a few
// points on every side and is visible only while a tab is dragged over the
// favorites (alpha 0 otherwise). Never takes clicks.
@property(nonatomic, readonly) NSView* favoritesDropBoxView;
@property(nonatomic, readonly) NSView* favoritesEmptyView;
// The "sidebar.left" button in the traffic-lights row.
@property(nonatomic, readonly) NSView* toggleButton;
// Fullscreen: shows Xenon's own traffic lights instead of the system ones
// (AppKit hides those in a fullscreen window); exactly one set is visible.
- (void)setFullscreenTrafficLights:(BOOL)fullscreen;
// Fired by |toggleButton|. The window controller sets it: attached to a
// Chromium window, the window's windowController is not Xenon's.
@property(nonatomic, copy, nullable) void (^onToggleSidebar)(void);
// Corner radius of the sidebar glass. The window controller sets it to the
// window's corner radius minus the chrome inset, so the corners are
// concentric. Docked and peeking use the same view (the peek shadow is a
// sibling view owned by the window controller).
@property(nonatomic) CGFloat cornerRadius;
// YES while the sidebar is hidden (slid out, not peeking): it takes no
// clicks, they reach what is below it (the page). The window controller sets it.
@property(nonatomic) BOOL clickThrough;
// The glass surface behind the sidebar content (tests).
@property(nonatomic, readonly) XNGlassView* glassView;
// Fired when the pointer enters or leaves the sidebar (tracking area).
@property(nonatomic, copy, nullable) void (^onPointerMoved)(void);
// Rebuilds rows from the model. Cheap enough for the mock data set.
- (void)reload;
// Content-only update of |tabs| (no structural change): refreshes their rows,
// the neighbour page's of a swipe included (another Space's store).
- (void)reloadTabs:(NSArray<XNTab*>*)tabs;
// Called by the window controller to request a new tab (focuses omnibox).
@property(nonatomic, copy, nullable) void (^onNewTab)(void);
// Keyboard navigation. Focusing the sidebar (|-focusKeyboard|, Tab into it,
// the "Focus Sidebar" shortcut) puts a focus ring on the active tab (or
// selected favorite). Up / Down move it through favorites, pinned and
// unpinned tabs; Return selects; Delete / Cmd+W close the focused tab;
// Tab / Shift-Tab jump between the favorites, pinned and tabs sections;
// Esc gives the focus back. Nil focus = the sidebar is not keyboard-focused.
@property(nonatomic, readonly, nullable) XNTab* keyboardFocusedTab;
- (void)focusKeyboard;
// Cmd+W while the sidebar has keyboard focus: closes the focused tab (YES), or
// NO when the focus is on a favorite / not in the sidebar (normal Close Tab).
- (BOOL)closeKeyboardFocusedTab;
// Tests: does |tab|'s row or tile show the focus ring?
- (BOOL)showsKeyboardFocusRingForTab:(XNTab*)tab;
// Tests: the table view that takes the keyboard focus.
@property(nonatomic, readonly) NSView* keyboardTarget;
// Runs the window's pending (coalesced) reload now. The sidebar calls it right
// after it mutates the model itself and then needs the reloaded rows (drag
// landing, space swipe commit, pinned collapse).
@property(nonatomic, copy, nullable) void (^flushModelChanges)(void);
@property(nonatomic, copy, nullable) void (^onNewSpace)(void);
// The footer "Customize Space" button (bottom left) and its action (the
// window edits the current space).
@property(nonatomic, readonly) NSView* customizeButton;
@property(nonatomic, copy, nullable) void (^onCustomizeSpace)(void);
// The space menu's "Delete Space…".
@property(nonatomic, copy, nullable) void (^onDeleteSpace)(void);
// The app / settings menu, retargeted at the window controller. Not shown
// in the footer any more (settings live in the toolbar); used by tests.
- (NSMenu*)settingsMenu;
// Switches space with the Arc-style slide (direction by index); the model
// changes when the animation finishes. Falls back to an instant switch when
// the sidebar is not laid out.
- (void)animateToSpaceAtIndex:(NSInteger)index;
// Same; |completion| runs once the slide has landed (at once when there is no
// slide, e.g. the same space).
- (void)animateToSpaceAtIndex:(NSInteger)index completion:(nullable void (^)(void))completion;
// Two-finger swipe state (also read by tests). |spaceSwipeOffset| is the
// displayed page offset in points (positive = pages move right, revealing the
// previous space); |spaceSwipeNeighbourPage| is the live neighbour page view.
@property(nonatomic, readonly) CGFloat spaceSwipeOffset;
@property(nonatomic, readonly, nullable) NSView* spaceSwipeNeighbourPage;
// The clipping host of the space pages (tests): masked to its bounds with a
// soft edge fade (a CAGradientLayer mask), edge fade active only while paging.
@property(nonatomic, readonly) NSView* spacePageClipView;
@property(nonatomic, readonly) BOOL spacePageEdgeFadeActive;
// Called every frame of a space swipe / slide (gesture, spring, click or key
// switch) with the current space, the neighbour being revealed (== from when
// none) and the progress |offset| / pitch in [0, 1]. A committed switch ends
// with progress 1 toward the new space before the model changes.
@property(nonatomic, copy, nullable)
    void (^onSpaceSwipeProgress)(NSInteger from, NSInteger to, CGFloat progress);
// Called once when a space slide commits to a Space (a click, a shortcut, a
// swipe released past its dead zone): the slide to |index| has just started.
// The Chromium model uses it to wake the incoming Space's page early.
@property(nonatomic, copy, nullable) void (^onSpaceSlideCommitted)(NSInteger index);
// Called once per committed slide when its page is nearly in place (the
// spring's slow end), just before the slide lands.
@property(nonatomic, copy, nullable) void (^onSpaceSlideNearEnd)(NSInteger index);
// Test hooks: track a raw swipe distance as a gesture would (positive moves
// toward the previous space), and release it.
- (void)testSwipeToRaw:(CGFloat)raw;
- (void)testReleaseSwipe;
@property(nonatomic, readonly) BOOL spaceSwipeActive;     // Tracking a gesture.
@property(nonatomic, readonly) BOOL spaceSwipeAnimating;  // Spring running.
// Offers a scroll-wheel event to the swipe recogniser; YES = consumed (a
// horizontal trackpad gesture). The window calls this for events over the
// sidebar before normal dispatch.
- (BOOL)handleSpaceSwipeScrollEvent:(NSEvent*)event;
// Drag-to-reorder. While a tab row is dragged, a Liquid Glass copy floats in
// an overlay above the sidebar content, the row stays as a ghost, and an
// insertion line with two handle balls marks the drop gap. Holding the
// pointer at the left / right edge for 0.5s moves to the neighbouring space.
@property(nonatomic, readonly) BOOL tabDragActive;      // Dragging (not landing).
@property(nonatomic, readonly) BOOL tabDragLanding;     // Drop / cancel flight.
@property(nonatomic, readonly, nullable) NSView* tabDragOverlay;
@property(nonatomic, readonly, nullable) NSView* tabDragFloatingView;
@property(nonatomic, readonly, nullable) XNGlassView* tabDragFloatingGlass;
@property(nonatomic, readonly, nullable) XNSidebarTabRow* tabDragGhostRow;
@property(nonatomic, readonly, nullable) NSView* tabDragIndicator;
// The indicator's two handle balls (left, right).
@property(nonatomic, readonly) NSArray<NSView*>* tabDragIndicatorBalls;
// Shown alpha of the left / right edge glow (0...1).
@property(nonatomic, readonly) CGFloat tabDragLeftGlow;
@property(nonatomic, readonly) CGFloat tabDragRightGlow;
// Current drop target: section and the tab it goes before (nil = section end).
@property(nonatomic, readonly) BOOL tabDragTargetPinned;
@property(nonatomic, readonly, nullable) XNTab* tabDragTargetBeforeTab;
// The dragged tab is over the favorites (drop = add to favorites at
// |tabDragFavoriteIndex|); the favorites are tinted, or a "drop" zone shows.
@property(nonatomic, readonly) BOOL tabDragTargetFavorites;
@property(nonatomic, readonly) NSInteger tabDragFavoriteIndex;
// A favorite tile is being dragged (reorder within the favorites).
@property(nonatomic, readonly) BOOL favoriteDragActive;
// Cross-window drag. A tab row dragged over another Xenon window's sidebar
// moves there on drop (same profile, normal windows; the model decides with
// -canMoveTab:toModel:). That sidebar shows the copy and the drop gap (and
// its edge dwell switches its spaces); the source keeps the ghost. A drop
// anywhere else flies back.
// Target side: another window's tab is held over this sidebar.
@property(nonatomic, readonly) BOOL tabDragExternalHover;
// Source side: the other window's sidebar under the pointer, or nil.
@property(nonatomic, readonly, nullable) XNSidebarView* tabDragRemoteTarget;
// Tests: do not refuse a target covered by another app's window (the
// self-test's windows are on screen, maybe under the user's windows).
@property(class, nonatomic) BOOL testIgnoresOtherAppWindows;
// The tab list is one virtualised NSTableView (pinned rows, separator,
// "+ New Tab" and tabs scroll together). Only visible rows have views.
@property(nonatomic, readonly) NSTableView* tabListTable;
@property(nonatomic, readonly) NSScrollView* tabListScrollView;
// Row views allocated / viewForRow calls / full reloads of the live table
// (tests: diffs must not recreate or reload unaffected rows).
@property(nonatomic, readonly) NSUInteger tabListRowViewsCreated;
@property(nonatomic, readonly) NSUInteger tabListViewForRowCalls;
@property(nonatomic, readonly) NSUInteger tabListReloadCount;
@property(nonatomic, readonly) NSUInteger tabListOffscreenAppendCount;
// Pin / unpin animation (tests). |pinAnimationGhostCount|: snapshot layers
// currently over the list (0 when idle); |pinAnimationRunning|: any phase
// still pending; |pinAnimationStartCount|: animations started so far.
@property(nonatomic, readonly) NSUInteger pinAnimationGhostCount;
@property(nonatomic, readonly) BOOL pinAnimationRunning;
@property(nonatomic, readonly) NSUInteger pinAnimationStartCount;
// Reduce Motion as the sidebar sees it. -1 follows the system setting, 0 / 1
// force off / on (tests).
+ (BOOL)reduceMotion;
+ (NSInteger)reduceMotionOverride;
+ (void)setReduceMotionOverride:(NSInteger)override;
// The visible row view of |tab| in the current space (nil = scrolled out).
- (nullable XNSidebarTabRow*)visibleRowForTab:(XNTab*)tab;
// The media buttons of |favorite|'s tile (nil when it has no tile).
- (nullable XNTabMediaControlsView*)mediaControlsForFavorite:(XNTab*)favorite;
// Right-click menus (tests): a favorite tile / a tab row of the current space.
- (NSMenu*)contextMenuForFavorite:(XNTab*)favorite;
- (NSMenu*)contextMenuForTabAtIndex:(NSInteger)index;
// The Spaces context menu (switcher / header): spaces, Move Space Left / Right,
// New Space, Delete Space; nil in a private window.
- (nullable NSMenu*)spaceMenu;
// The window offers every event here first; YES = consumed (drags, mouse-up
// and Esc while a tab or favorite drag runs).
- (BOOL)handleTabDragEvent:(NSEvent*)event;
// Whether the footer space switcher has collapsed to dots (valid after layout).
@property(nonatomic, readonly) BOOL spaceSwitcherCollapsed;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SIDEBAR_VIEW_H_
