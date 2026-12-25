// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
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
@class XNSpace;
@class XNFolder;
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

// Shared pointer, keyboard and accessibility behavior of rows and tiles.
@interface XNSidebarItemView : XNSelectableBoxView
@property(nonatomic, readonly) XNTab* tab;
@property(nonatomic, readonly) XNTabMediaControlsView* mediaControls;
@property(nonatomic) BOOL keyFocused;
@property(nonatomic, copy, nullable) NSMenu* _Nullable (^menuProvider)(void);
// Fired once when a press moves more than 4pt (drag-to-reorder); the press
// is cancelled and no click follows. |start| is the mouse-down point.
@property(nonatomic, copy, nullable) void (^onDragBegin)(NSEvent* event,
                                                         NSPoint startInWindow);
@end

// One vertical tab row. Figma component "SidebarTab" (1:58):
// 16pt favicon, 13pt fading title, 10pt radius, Liquid Glass when active.
// Also used for the pinned section.
@interface XNSidebarTabRow : XNSidebarItemView
- (instancetype)initWithTab:(XNTab*)tab active:(BOOL)active;
// Table reuse: the row is positioned by its table (no Auto Layout height),
// and a recycled row is re-pointed at another tab, clean (unhovered,
// unpressed, no glass unless |active|, no ghost).
- (void)useFrameLayout;
- (void)configureWithTab:(XNTab*)tab active:(BOOL)active;
@property(nonatomic) BOOL active;
// The hover close button (an X; a minus on pinned rows: closes the page, the
// tab stays pinned). Tests.
@property(nonatomic, readonly) NSButton* closeButton;
@property(nonatomic, copy, nullable) void (^onSelect)(void);
@property(nonatomic, copy, nullable) void (^onClose)(void);
// A click with Cmd or Shift held (selection changes; the tab is not opened).
@property(nonatomic, copy, nullable) void (^onModifiedClick)(NSEvent* event);
// Nesting inside folders (0 = not in a folder): indents the favicon and title.
@property(nonatomic) NSInteger depth;
// Part of a multi-tab selection: |selectionShade| fill and outline.
@property(nonatomic) BOOL multiSelected;
// The Space's main colour, lighter or darker: what selection is drawn with.
// nil (the Space has no colour): neutral.
@property(nonatomic, strong, nullable) NSColor* selectionShade;
// The tab closed; the row is fading out.
@property(nonatomic) BOOL leaving;
// The "shadow" left in a dragged tab's slot: ~30% opacity, no glass.
@property(nonatomic) BOOL ghost;
// Accessibility: the row is ONE VoiceOver element: label = tab title, role =
// row, value = "selected, pinned, playing audio, muted" (what applies),
// press = select, custom actions = Close Tab (+ Mute / Pause when shown).
@end

// One folder row of the pinned section (Arc model): a disclosure chevron, a
// folder icon and the name, indented by its depth. Click toggles open /
// closed; the name edits in place. One VoiceOver element: outline row (its
// level, expanded / collapsed state, press = toggle, custom actions Rename /
// New Subfolder / Delete).
@interface XNSidebarFolderRow : XNSidebarItemView
@property(nonatomic, readonly, nullable) XNFolder* folder;
@property(nonatomic, readonly) NSInteger depth;
@property(nonatomic, readonly) BOOL expanded;
@property(nonatomic, readonly) NSString* title;
// The in-place name field while renaming, else nil.
@property(nonatomic, readonly, nullable) NSTextField* renameField;
@property(nonatomic) BOOL ghost;
// A dragged tab / folder would land inside this folder.
@property(nonatomic) BOOL dropHighlighted;
@property(nonatomic, copy, nullable) void (^onToggle)(void);
@property(nonatomic, copy, nullable) void (^onRename)(NSString* name);
@property(nonatomic, readonly) NSView* chevron;
- (void)beginRename;
- (void)endRenameCommitting:(BOOL)commit;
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
// |view| is a "+ New Tab" row or inside one.
- (BOOL)viewIsInNewTabRow:(nullable NSView*)view;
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
// The space menu's "Delete Space" (the window confirms first).
@property(nonatomic, copy, nullable) void (^onDeleteSpace)(void);
// The space menu's "Manage Spaces…" (the window opens Settings on the pane
// that lists the Spaces).
@property(nonatomic, copy, nullable) void (^onManageSpaces)(void);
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
// The text appearance of |space| (nil: the system's). Each Space's page keeps its
// own while pages slide; only the chrome around them blends. Unset: the pages
// follow the chrome (private windows).
@property(nonatomic, copy, nullable) NSAppearance* _Nullable (^foregroundForSpace)(XNSpace* space);
// Applies it again to the pages (background, text colour or system mode changed).
- (void)syncPageForegrounds;
// Share one idle timer for sidebar pages and toolbar previews. Return YES
// if a preview was prepared and another idle turn may be needed.
@property(nonatomic, copy, nullable) BOOL (^prepareSlidePreview)(void);
- (void)scheduleSlidePrebuild;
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
// Tab closes that animated so far. Tests.
@property(nonatomic, readonly) NSUInteger closeAnimationCount;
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
// The space context menu (right-click on the space header or on empty
// sidebar background): Edit Space…, New Folder, Manage Spaces…, Delete Space.
// Nil in a private window.
- (nullable NSMenu*)spaceMenu;

#pragma mark Folders (pinned section)
// The visible row / its menu (tests).
- (nullable XNSidebarFolderRow*)visibleRowForFolder:(XNFolder*)folder;
- (NSMenu*)contextMenuForFolder:(XNFolder*)folder;
// The menu for a right-click on |tab|: acts on the selection when |tab| is
// part of it, else on |tab| alone.
- (NSMenu*)contextMenuForTab:(XNTab*)tab;
// A new folder (in |parent|, nil = top level of the pinned section) holding
// |tabs| (pinned by that), opened, with its name in edit. Returns it.
- (nullable XNFolder*)createFolderWithTabs:(NSArray<XNTab*>*)tabs
                                    parent:(nullable XNFolder*)parent;
// The folder whose name is being edited, if any.
@property(nonatomic, readonly, nullable) XNFolder* renamingFolder;
// Asks before removing a folder that has contents; |confirm| (tests) answers
// instead of the sheet.
@property(nonatomic, copy, nullable) BOOL (^folderDeleteConfirmation)(XNFolder* folder);
- (void)deleteFolder:(XNFolder*)folder;
@property(nonatomic, readonly, nullable) XNFolder* keyboardFocusedFolder;
- (BOOL)showsKeyboardFocusRingForFolder:(XNFolder*)folder;
// Tests: puts the keyboard focus ring on |folder|'s row.
- (void)focusKeyboardOnFolder:(XNFolder*)folder;

#pragma mark Tab selection (multi-select)
// Plain click: one tab (also the anchor). Shift: anchor to the clicked row.
// Cmd: toggles one row (it becomes the anchor). Cmd+Shift: adds the
// anchor-to-row range. Rows are the visible ones, in order (collapsed
// folder contents are skipped). Esc / a plain click clear it. With no
// selection the active tab counts as the selected one and the anchor.
@property(nonatomic, readonly) NSArray<XNTab*>* selectedTabs;
@property(nonatomic, readonly, nullable) XNTab* selectionAnchor;
- (void)clickTab:(XNTab*)tab modifiers:(NSEventModifierFlags)modifiers;
- (void)clearTabSelection;
// Cmd+W / "Close Tab" with several tabs selected closes them all (YES); NO
// when fewer than two are selected.
- (BOOL)closeSelectedTabs;
// Tests: a folder row drag in progress.
@property(nonatomic, readonly) BOOL folderDragActive;
// The folder a tab / folder drag would drop into, or nil (a gap between rows).
@property(nonatomic, readonly, nullable) XNFolder* tabDragTargetFolder;
// The window offers every event here first; YES = consumed (drags, mouse-up
// and Esc while a tab or favorite drag runs).
- (BOOL)handleTabDragEvent:(NSEvent*)event;
// Whether the footer space switcher has collapsed to dots (valid after layout).
@property(nonatomic, readonly) BOOL spaceSwitcherCollapsed;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SIDEBAR_VIEW_H_
