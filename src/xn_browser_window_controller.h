// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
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

NS_ASSUME_NONNULL_BEGIN

// The Delete Space confirmation's text: a Space is its own browser profile,
// so its cookies and site data are erased with it.
extern NSString* const XNDeleteSpaceWarning;

@protocol XNBrowserModelProtocol;
@class XNSpace;
@class XNNewSpaceForm;
// The Delete Space text for |space|: XNDeleteSpaceWarning, or (its profile
// backs other Spaces) one saying the profile's cookies and logins stay.
NSString* XNDeleteSpaceWarningFor(id<XNBrowserModelProtocol> model, XNSpace* space);
@class XNCommandBar;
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
@class XNPathfinderPopupView;
@class XNPathfinderSuggestion;

// The browser window: offers scroll events over the sidebar to the space
// swipe recogniser before AppKit routes them (NSScrollView stops scrolling
// properly when its subtree overrides -scrollWheel:).
@interface XNBrowserWindow : NSWindow
@property(nonatomic, copy, nullable) BOOL (^scrollInterceptor)(NSEvent* event, NSPoint pointInWindow);
// Offered every event first (sidebar tab drags take mouse drags / ups and
// Esc, wherever the pointer is). YES = consumed.
@property(nonatomic, copy, nullable) BOOL (^eventInterceptor)(NSEvent* event);
@end

// Gap between the window edge, the sidebar and the web contents (8pt).
extern const CGFloat kXNChromeInset;
// The window's actual corner radius, read at runtime (`_cornerRadius`;
// 16pt on macOS 26/27 for this style); 16 if unavailable.
CGFloat XNWindowCornerRadius(NSWindow* window);

// How much chrome the window shows.
typedef NS_ENUM(NSInteger, XNChromeMode) {
  // Docked / hidden sidebar, toolbar strip, inset rounded page.
  XNChromeModeNormal,
  // Window fullscreen (⌃⌘F, green button): the page fills the screen edge to
  // edge (no insets, square corners); the sidebar is hidden and peeks from
  // the left edge; the strip slides in from the top edge on hover.
  XNChromeModeBrowserFullscreen,
  // Page fullscreen (HTML5 requestFullscreen, video): only the page, no
  // Xenon chrome and no peek / reveal.
  XNChromeModeContentFullscreen,
};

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
// Same, for a Chromium content view that is not |window|'s contentView: a
// Space living in its Xenon window host's one window (chromium/
// xn_window_host.h). The Xenon chrome goes right above |contentView| in the
// window's frame view.
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model
             attachedToWindow:(NSWindow*)window
                  contentView:(nullable NSView*)contentView;
@property(nonatomic, readonly, getter=isAttached) BOOL attached;
// Chromium's content view this chrome sits on (attached mode).
@property(nonatomic, readonly, nullable) NSView* chromiumContentView;
// One window for every Space: a hidden Space's chrome is hidden, ignores the
// window's events and leaves the responder chain (the shown Space's chrome
// handles them).
@property(nonatomic) BOOL memberHidden;
// Attached: the window backdrop covers the page area (the Space's own
// background and glass) instead of showing the page through its hole. Set
// while the shown page has no frame yet (launch, a new window, a page that
// was slow to wake), so the window never shows a see-through hole.
@property(nonatomic) BOOL pageHoleClosed;
// The Xenon chrome view (backdrop, sidebar, strip), a sibling above the
// member's page view. Nil before the views are built.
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
@property(nonatomic, readonly) id<XNBrowserModelProtocol> model;
@property(nonatomic, readonly) XNSidebarView* sidebar;
@property(nonatomic, readonly) XNToolbarBubbleView* toolbar;
// The page-load progress line on the strip / page seam.
@property(nonatomic, readonly) XNLoadingBarView* loadingBar;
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
// The empty state (no shown tab): the space background instead of the page.
@property(nonatomic, readonly) NSView* emptyStateView;
@property(nonatomic, readonly) BOOL emptyStateVisible;
// The empty state's Liquid Glass (tint, strength, blur follow the space like
// the sidebar's and the strip's).
@property(nonatomic, readonly) XNGlassView* emptyStateGlass;
- (BOOL)sidebarOwnsPointerAtWindowPoint:(NSPoint)windowPoint;
// The window-level event interceptor (YES = consumed).
- (BOOL)interceptEvent:(NSEvent*)event;
// Outside-click dismiss of the Customize popover (test hooks).
@property(nonatomic, readonly) BOOL customizeOutsideDismissArmed;
- (void)handleCustomizeOutsideMouseDown:(NSEvent*)event;
- (void)customizeCurrentSpace;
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
// Chromium: a Space switch shows another member's controller. A peeked hidden
// sidebar of |other| (pointer still inside it) carries over: this one peeks
// at once, |other| closes its peek without animation.
// Re-reads the browser-wide settings (sidebar visible / peek) and applies them
// now: a Space switch shows a controller that may have missed a change.
- (void)syncSettingsFromModel;
- (void)adoptPeekFromController:(XNBrowserWindowController*)other;
- (void)endPeekImmediately;
// Puts the chrome root above every sibling in its superview (the sidebar and
// its shadow stay the topmost layer; members' page views share the parent).
- (void)raiseChromeRoot;
// The floating toggle shown next to the traffic lights while hidden.
@property(nonatomic, readonly) NSView* floatingToggle;
// Re-evaluates peek state from the pointer: left-edge hot zone slides the
// sidebar in; leaving it hides it after 0.3s. Tracking areas call this;
// tests inject XNBoxView.testPointerLocationInWindow.
- (void)updatePeekFromPointer;
// The pointer watch (local mouse monitor + 10Hz timer) runs only while
// peeking or while the strip is revealed; a tick re-evaluates both.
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
@property(nonatomic, readonly, nullable) XNPermissionPromptView* permissionPromptView;
@property(nonatomic, readonly, nullable) XNPermissionPrompt* permissionPrompt;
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
// Outside-click dismissal (the local monitor calls it; test hook).
- (void)handlePathfinderOutsideMouseDown:(NSEvent*)event;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_WINDOW_CONTROLLER_H_
