// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon browser window (Figma 1:60 light / 1:133 dark):
//
//   ┌ NSVisualEffectView (UnderWindowBackground, behind-window) + tint ───┐
//   │ ┌ sidebar glass ┐ ┌ web contents (r=12) ─────────────────────────┐ │
//   │ │ ● ● ●         │ │      ╭ toolbar bubble (glass capsule) ╮      │ │
//   │ │ Work ⌄        │ │      ╰────────────────────────────────╯      │ │
//   │ │ ▢ ▢ ▢ ▢       │ │                                              │ │
//   │ │ tabs…         │ │            page renders under the bubble     │ │
//   │ │ • • •       + │ │                                              │ │
//   │ └───────────────┘ └──────────────────────────────────────────────┘ │
//   └────────────────────────────────────────────────────────────────────┘

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_WINDOW_CONTROLLER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_WINDOW_CONTROLLER_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"

NS_ASSUME_NONNULL_BEGIN

@class XNBrowserModel;
@class XNCommandBar;
@class XNSidebarView;
@class XNToolbarBubbleView;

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

@interface XNBrowserWindowController : NSWindowController <XNBrowserCommands>
- (instancetype)initWithModel:(XNBrowserModel*)model;
// Test-only: NSWindow subclass used for new windows (nil = NSWindow).
@property(class, nonatomic, nullable) Class windowClassForTesting;
@property(nonatomic, readonly) XNBrowserModel* model;
@property(nonatomic, readonly) XNSidebarView* sidebar;
@property(nonatomic, readonly) XNToolbarBubbleView* toolbar;
// The open floating command bar (Cmd+T / Cmd+L), or nil.
@property(nonatomic, readonly, nullable) XNCommandBar* commandBar;
- (void)dismissCommandBar;
// Window corner radius, and the concentric radius of the sidebar / web
// contents (window radius - kXNChromeInset, min 4).
@property(nonatomic, readonly) CGFloat windowCornerRadius;
@property(nonatomic, readonly) CGFloat chromeCornerRadius;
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
// The floating toggle shown next to the traffic lights while hidden.
@property(nonatomic, readonly) NSView* floatingToggle;
// Re-evaluates peek state from the pointer: left-edge hot zone slides the
// sidebar in; leaving it hides it after 0.3s. Tracking areas call this;
// tests inject XNBoxView.testPointerLocationInWindow.
- (void)updatePeekFromPointer;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_WINDOW_CONTROLLER_H_
