// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Xenon browser window (Figma 1:60 light / 1:133 dark):
//
//   ┌ opaque base (windowBase) + space background / tint + wash ──────────┐
//   │ ╭ sidebar glass ╮ ╭ toolbar strip (glass, 36pt, r=12 on top) ────╮ │
//   │ │ ● ● ●         │ ├────────────────────────────────────────────────┤ │
//   │ │ Work ⌄        │ │ web contents (r=12 at the bottom)            │ │
//   │ │ ▢ ▢ ▢ ▢       │ │                                              │ │
//   │ │ tabs…         │ │                                              │ │
//   │ │ • • •       + │ │                                              │ │
//   │ └───────────────┘ └──────────────────────────────────────────────┘ │
//   └────────────────────────────────────────────────────────────────────┘

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_WINDOW_CONTROLLER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_WINDOW_CONTROLLER_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"

NS_ASSUME_NONNULL_BEGIN

// The Delete Space confirmation's text: a Space is its own browser profile,
// so its cookies and site data are erased with it.
extern NSString* const XNDeleteSpaceWarning;

@protocol XNBrowserModelProtocol;
@class XNSpace;
@class XNNewSpaceForm;
@class XNCommandBar;
@class XNTabSwitcher;
@class XNSidebarView;
@class XNCustomizeSpacePanel;
@class XNSpace;
@class XNSpaceBackgroundView;
@class XNGlassView;
@class XNToolbarBubbleView;
@class XNLoadingBarView;
@class XNFindBarView;
@class XNPermissionPrompt;
@class XNPermissionPromptView;
@class XNLinkPeekView;
@class XNPathfinderPopupView;
@class XNPathfinderSuggestion;

// The browser window: offers scroll events over the sidebar to the space
// swipe recogniser before AppKit routes them (NSScrollView stops scrolling
// properly when its subtree overrides -scrollWheel:).
@interface XNBrowserWindow : NSWindow
// Offered every event first (sidebar tab drags take mouse drags / ups and
// Esc, wherever the pointer is). YES = consumed.
@property(nonatomic, copy, nullable) BOOL (^eventInterceptor)(NSEvent* event);
@end

// Gap between the window edge, the sidebar and the web contents (8pt).
extern const CGFloat kXNChromeInset;
// The window's actual corner radius, read at runtime (`_cornerRadius`;
// 16pt on macOS 26/27 for this style); 16 if unavailable.
CGFloat XNWindowCornerRadius(NSWindow* window);

@interface XNBrowserWindowController : NSWindowController <XNBrowserCommands>
// Standalone: creates and owns its own Xenon window.
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
// Chromium: attaches the Xenon chrome to an existing window (the browser
// window owned by views::NativeWidgetMac) without creating a window, setting
// its contentView or becoming its delegate. All Xenon views live in one
// pass-through host view added to the window's frame view directly above the
// contentView (Chromium's BridgedContentView), so web contents NSViews that
// Chromium later adds to its contentView can never cover the sidebar or the
// toolbar. The backdrop has a rounded hole over |webContentsFrame|, where the
// page (drawn by Chromium's compositor) shows through and receives events.
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model
             attachedToWindow:(NSWindow*)window;
// With |shared|, |window| is a Xenon window host's (chromium/xn_window_host.h):
// its content view holds every Space's page and the chrome goes on top of
// them inside it. This one view set is the window's shell: a Space switch
// sets |model| to that Space's engine.
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model
                   shellState:(XNShellState*)shellState
             attachedToWindow:(NSWindow*)window
                       shared:(BOOL)shared;
@property(nonatomic, readonly, getter=isAttached) BOOL attached;
// Attached: the window backdrop covers the page area (the Space's own
// background and glass) instead of showing the page through its hole. Set
// while the shown page has no frame yet (launch, a new window, a page that
// was slow to wake), so the window never shows a see-through hole.
@property(nonatomic) BOOL pageHoleClosed;
// The Xenon chrome view (backdrop, sidebar, strip), above the page views.
@property(nonatomic, readonly, nullable) NSView* chromeRootView;
// Insets of the web contents area from the window's content edges (the
// sidebar is part of the leading inset while docked).
@property(nonatomic, readonly) NSEdgeInsets webContentsInsets;
// Attached mode: called when |webContentsInsets| changed (sidebar shown or
// hidden), so the host can move its web contents.
@property(nonatomic, copy, nullable) void (^onWebContentsInsetsChanged)(void);
// Attached mode: removes every Xenon view, observer and event monitor from
// the window. Called before the host window goes away.
- (void)detach;
// Test-only: NSWindow subclass used for new windows (nil = NSWindow).
@property(class, nonatomic, nullable) Class windowClassForTesting;
// The engine of the Space the views show; they draw its store and send it
// their commands. Setting another one rebinds every view to it and closes
// what belonged to the previous one (command bar, bubbles, find bar,
// permission prompt, Pathfinder popup, Customize popover).
@property(nonatomic) id<XNBrowserModelProtocol> model;
@property(nonatomic, readonly) XNSidebarView* sidebar;
@property(nonatomic, readonly) XNToolbarBubbleView* toolbar;
// The page-load progress line on the strip / page seam.
@property(nonatomic, readonly) XNLoadingBarView* loadingBar;
// The recent-tab switcher (⌃⇥, xn_tab_switcher.h).
@property(nonatomic, readonly) XNTabSwitcher* tabSwitcher;
// The open floating command bar (Cmd+T / Cmd+L), or nil.
@property(nonatomic, readonly, nullable) XNCommandBar* commandBar;
- (void)dismissCommandBar;
// Window corner radius, and the concentric radius of the sidebar / web
// contents (window radius - kXNChromeInset, min 4).
@property(nonatomic, readonly) CGFloat windowCornerRadius;
@property(nonatomic, readonly) CGFloat chromeCornerRadius;
// The current space's background view (behind the sidebar and the page
// hole; hidden while the space has none). Tests.
@property(nonatomic, readonly) XNSpaceBackgroundView* spaceBackgroundView;
// YES while a click / model Space switch blends the colours (one driver).
@property(nonatomic, readonly) BOOL spaceColorTransitionActive;
// Tests: the neighbour background shown during a swipe blend (nil until one).
@property(nonatomic, readonly, nullable) XNSpaceBackgroundView* blendOverlayView;
// Soft colour pools on the backdrop behind the glass, shown only without a
// space background (and never in private windows). Tests.
@property(nonatomic, readonly) NSView* backdropWashView;
// The opaque base at the bottom of the window backdrop (under the space
// background, tint and wash): the glass refracts only the window's own
// content, never what lies behind the window. Tests.
@property(nonatomic, readonly) NSView* backdropBaseView;
// The open Customize Space popover's content, nil when closed. Tests.
@property(nonatomic, readonly, nullable) XNCustomizeSpacePanel* customizePanel;
- (void)closeCustomizePanel;
// Attached only: the view that makes Chromium's contentView hit test answer
// "not the page" over the visible sidebar (nil standalone). Test hooks.
@property(nonatomic, readonly, nullable) NSView* pointerShield;
// Drags the visible sidebar's width (docked or peeking); hidden otherwise.
@property(nonatomic, readonly) NSView* sidebarResizeHandle;
// The empty state (no shown tab): the space background instead of the page.
@property(nonatomic, readonly) NSView* emptyStateView;
@property(nonatomic, readonly) BOOL emptyStateVisible;
// The empty state's Liquid Glass (tint, strength, blur follow the space like
// the sidebar's and the strip's).
@property(nonatomic, readonly) XNGlassView* emptyStateGlass;
// During a Space slide (tests): the neighbour Space's top bar controls laid
// over the real ones (nil at rest), whether the empty state is blended with a
// page, and how much of the page hole the backdrop covers (-1 standalone).
@property(nonatomic, readonly, nullable) XNToolbarBubbleView* toolbarBlendContents;
@property(nonatomic, readonly) BOOL emptyStateBlending;
@property(nonatomic, readonly) CGFloat backdropHoleFill;
- (BOOL)sidebarOwnsPointerAtWindowPoint:(NSPoint)windowPoint;
// The window-level event interceptor (YES = consumed).
- (BOOL)interceptEvent:(NSEvent*)event;
// Outside-click dismiss of the Customize popover (test hooks).
@property(nonatomic, readonly) BOOL customizeOutsideDismissArmed;
- (void)handleCustomizeOutsideMouseDown:(NSEvent*)event;
- (void)customizeCurrentSpace;
// The space menu's "Manage Spaces…": opens Settings on the Spaces pane (tests).
- (void)showSpacesSettings:(nullable id)sender;
// Delete Space…: the confirmation sheet (nil when none), and the confirmed
// deletion (slides to the neighbour space first). Tests.
@property(nonatomic, readonly, nullable) NSAlert* deleteSpaceAlert;
// New Space…: the sheet and its form while it is up (tests).
@property(nonatomic, readonly, nullable) NSAlert* spaceCreationAlert;
@property(nonatomic, readonly, nullable) XNNewSpaceForm* spaceCreationForm;
- (void)deleteSpace:(nullable id)sender;
- (void)performDeleteSpace:(XNSpace*)space;
// Shadow under the sidebar, visible only while peeking (tests).
@property(nonatomic, readonly) NSView* sidebarShadowView;
// The titlebar's own traffic lights (always hidden; the sidebar hosts its
// own). Never the sidebar's buttons.
@property(nonatomic, readonly) NSArray<NSButton*>* titlebarButtons;
// Where the web contents NSView goes once connected to Chromium.
@property(nonatomic, readonly) NSView* webContentsContainer;
// YES when the sidebar is docked.
@property(nonatomic, readonly, getter=isSidebarVisible) BOOL sidebarVisible;
// YES while a hidden sidebar is slid out as an overlay (hover-to-peek).
@property(nonatomic, readonly, getter=isSidebarPeeking) BOOL sidebarPeeking;
@property(nonatomic, readonly) XNShellState* shellState;
// The floating toggle shown next to the traffic lights while hidden.
@property(nonatomic, readonly) NSView* floatingToggle;
// Re-evaluates peek state from the pointer: left-edge hot zone slides the
// sidebar in; leaving it hides it after 0.3s. Tracking areas call this;
// tests inject XNBoxView.testPointerLocationInWindow.
- (void)updatePeekFromPointer;
// The motion monitor tracks visible peek/reveal. Fullscreen shares its
// timer to detect entry into the menu bar while the strip is hidden.
@property(nonatomic, readonly, getter=isPointerWatchActive) BOOL pointerWatchActive;
- (void)tickPointerWatch;
// Tests: behaves as browser fullscreen without a real fullscreen Space.
- (void)setTreatAsWindowFullscreenForTesting:(BOOL)fullscreen;

#pragma mark Coalesced reloads
// Model change notifications are merged into one window / sidebar / toolbar
// reload per run-loop pass, run before that pass's Core Animation commit. This
// runs the pending one now (no-op when none is pending). Call it before
// inspecting the UI right after a model change; tests use it instead of
// spinning the run loop.
- (void)flushPendingReload;
+ (void)flushAllPendingReloads;
@property(nonatomic, readonly) BOOL reloadPending;
// Number of coalesced reloads that have run (test counter).
@property(nonatomic, readonly) NSUInteger reloadFlushCount;

#pragma mark Fullscreen
@property(nonatomic, readonly) XNChromeMode chromeMode;
// Attached: YES while the page (not the browser) is fullscreen. Asked on
// every fullscreen change; nil = never (standalone).
@property(nonatomic, copy, nullable) BOOL (^contentFullscreenProvider)(void);
// Re-evaluates the chrome mode from the window's fullscreen state and
// |contentFullscreenProvider|. Window fullscreen notifications call it; the
// host calls it when the content fullscreen state changes.
- (void)updateFullscreenState;
// Browser fullscreen: YES while the toolbar strip is slid in.
@property(nonatomic, readonly, getter=isToolbarRevealed) BOOL toolbarRevealed;
// Browser fullscreen: pointer at the top edge reveals the strip; leaving the
// strip hides it after 0.3s. A tracking area and a poll call this; tests
// inject XNBoxView.testPointerLocationInWindow.
- (void)updateToolbarRevealFromPointer;
// Radius of the page's bottom corners: |chromeCornerRadius|, 0 in
// fullscreen (edge to edge).
@property(nonatomic, readonly) CGFloat contentsCornerRadius;
// Cmd+1...8: the n-th tab of the current space in sidebar order (pinned,
// then unpinned; favorites never count); 9 = the last one.
- (void)selectTabWithNumber:(NSInteger)number;
// Screen rects (AppKit screen coordinates) of the toolbar controls Chromium
// bubbles anchor at when Chromium itself opens them (page info, permission
// prompts, zoom, keyboard-triggered extension popups). NSZeroRect when the
// toolbar is not on screen.
// The lock icon (the URL field, then the strip, when there is no lock).
@property(nonatomic, readonly) NSRect lockScreenRect;
// The rightmost toolbar control (downloads): app-menu style bubbles.
@property(nonatomic, readonly) NSRect trailingToolbarScreenRect;
// The button of extension action |identifier| (the puzzle button when the
// action is not pinned to the strip).
- (NSRect)extensionButtonScreenRectForIdentifier:(NSString*)identifier;
// Moves the active tab by |delta| places within its pinned / unpinned
// section of the current space (Chromium's Move Tab Next / Previous).
- (void)moveActiveTabBy:(NSInteger)delta;
// Closes the current space's tabs after / except the active one (Chromium's
// Close Tabs to the Right / Close Other Tabs; never other spaces' tabs).
- (void)closeTabsToTheRightOfActive;
- (void)closeOtherTabsInSpace;
// Focus Sidebar (Ctrl+Cmd+T): shows the sidebar when hidden and puts the
// keyboard focus ring on the active tab (see XNSidebarView keyboard navigation).
- (void)focusSidebar:(nullable id)sender;
// A private window (incognito / guest model): dark, violet-tinted glass.
@property(nonatomic, readonly, getter=isPrivateWindow) BOOL privateWindow;

#pragma mark Find bar
// The find bar capsule (top-right of the page, under the strip), created on
// first use; nil before. Driven by the Chromium bridge's FindBar (or by a mock
// in the standalone app).
@property(nonatomic, readonly, nullable) XNFindBarView* findBarView;
@property(nonatomic, readonly, getter=isFindBarVisible) BOOL findBarVisible;
- (XNFindBarView*)showFindBarAnimated:(BOOL)animated;
- (void)hideFindBarAnimated:(BOOL)animated;
// Moves the capsule left, away from the active match (|rect|: the match in
// the page's own coordinates, top left origin; empty = none).
- (void)setFindBarAvoidRect:(NSRect)rect;

#pragma mark Permission prompt
// Shows |prompt|: a glass popover under the lock, or (quiet) only a chip in
// the strip whose click opens it. Replaces the previous one; callbacks run
// only for user action, never for -hidePermissionPrompt.
- (void)showPermissionPrompt:(XNPermissionPrompt*)prompt;
- (void)hidePermissionPrompt;
// Re-anchors the popover under the lock (window resized, fullscreen).
- (void)repositionPermissionPrompt;
// Tab-modal cards, each over its own page (|prompt.pageModal|; the page's
// rect is prompt.anchorRectInScreen), with the page's clicks swallowed. The
// permission popover steps aside while one is up. The caller owns the request:
// it hides the card when its tab goes away. |focus|: take the keyboard (Cancel).
- (nullable XNPermissionPromptView*)showPageModal:(XNPermissionPrompt*)prompt
                                           focus:(BOOL)focus;
- (void)hidePageModal:(XNPermissionPromptView*)view;
- (void)repositionPageModals;
@property(nonatomic, readonly) NSArray<XNPermissionPromptView*>* pageModalViews;
@property(nonatomic, readonly, nullable) XNPermissionPromptView* permissionPromptView;
@property(nonatomic, readonly, nullable) XNPermissionPrompt* permissionPrompt;

// Peek (xn_link_peek_view.h): the card over the page. One at a time; showing
// another replaces it. Removing it only takes the view out (its owner, the
// Chromium bridge, keeps the page). A rebind to another engine removes a
// peek whose owner is not that engine.
- (void)showLinkPeek:(XNLinkPeekView*)peek
     fromWindowPoint:(NSPoint)point
            animated:(BOOL)animated;
- (void)removeLinkPeek:(XNLinkPeekView*)peek animated:(BOOL)animated;
@property(nonatomic, readonly, nullable) XNLinkPeekView* linkPeek;
// Opens the popover of a quiet prompt (the chip does this when clicked).
- (void)openPermissionBubble;

#pragma mark Pathfinder
// Shows Pathfinder's suggestion pill just below the omnibox (replacing any
// shown one). It does not take focus; it hides itself after a few seconds
// unless hovered, on navigation away, outside click and Esc; Return switches
// when focus is not in the page. In browser fullscreen it keeps the toolbar
// revealed while shown.
- (XNPathfinderPopupView*)showPathfinderSuggestion:(XNPathfinderSuggestion*)suggestion;
- (void)hidePathfinderSuggestion;
@property(nonatomic, readonly, nullable) XNPathfinderPopupView* pathfinderPopup;
// Re-anchors under the omnibox (window resized, toolbar moved).
- (void)repositionPathfinderPopup;
// Outside-click dismissal in the window event handler.
- (void)handlePathfinderOutsideMouseDown:(NSEvent*)event;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_WINDOW_CONTROLLER_H_
