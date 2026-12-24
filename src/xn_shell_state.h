// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// One Xenon window's shell state (docs/xenon-shell-plan.md), owned by its one
// view set: the sidebar's docked / peek state, the chrome mode, the toolbar
// reveal, the Space the views show and the swipe position. A Space switch or
// a swipe landing rebinds the views to another Space's store and leaves
// everything else here as it is. Sidebar choices persist (in
// their own file); each new window starts from the last saved values.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SHELL_STATE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SHELL_STATE_H_

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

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

// Posted when the docked / peek state changes. object = the state.
extern NSNotificationName const XNShellStateDidChangeNotification;

@interface XNShellState : NSObject

// Where the saved values live (Chromium: <user data dir>/Xenon Shell State);
// nil keeps them in memory (standalone). Set before the first window.
@property(class, nonatomic, copy, nullable) NSURL* fileURL;
// Settings: what new windows start with. Setting one also applies it to every
// open window.
@property(class, nonatomic) BOOL defaultSidebarVisible;
// Shared across Spaces and windows. Any whole point from the minimum to the
// maximum; |sidebarWidths| are the menu's presets, in menu order. Setting
// outside the range does nothing.
@property(class, nonatomic, readonly) NSArray<NSNumber*>* sidebarWidths;
@property(class, nonatomic, readonly) NSInteger minSidebarWidth;
@property(class, nonatomic, readonly) NSInteger maxSidebarWidth;
@property(class, nonatomic) NSInteger sidebarWidth;
// A resize drag: |previewSidebarWidth:| applies to every window without
// writing the file, |saveSidebarWidth| writes it once at the end.
+ (void)previewSidebarWidth:(NSInteger)width;
+ (void)saveSidebarWidth;
@property(class, nonatomic) BOOL defaultPeekEnabled;
// A horizontal mouse scroll (tilt wheel, Shift+wheel) over the sidebar
// switches Spaces the other way. Read on every scroll; trackpad swipes keep
// following the fingers.
@property(class, nonatomic) BOOL invertMouseSpaceSwitch;
// Closing a window first says how many tabs close with it.
@property(class, nonatomic) BOOL warnsBeforeClosingWindow;

// Docked. Fullscreen never docks, whatever this says.
@property(nonatomic, readonly) BOOL sidebarVisible;
// A hidden sidebar slides in when the pointer hits the left edge.
@property(nonatomic) BOOL peekEnabled;
// The hidden sidebar is slid out over the page.
@property(nonatomic) BOOL peeking;
// One change, so the views never draw the half-way state (pinning a peeking
// sidebar open is "visible, not peeking" at once).
- (void)setSidebarVisible:(BOOL)visible peeking:(BOOL)peeking;

// Written by the views as they lay themselves out (no notification).
@property(nonatomic) XNChromeMode chromeMode;
// Browser fullscreen: the toolbar strip is slid in.
@property(nonatomic) BOOL toolbarRevealed;
// The Space the views are bound to (Chromium: its id; 0 standalone, where one
// engine holds every Space).
@property(nonatomic) NSInteger spaceID;
// A Space swipe or slide in flight: the index of the Space it reveals and how
// far it got (0...1); progress 0 at rest.
@property(nonatomic, readonly) NSInteger swipeTarget;
@property(nonatomic, readonly) CGFloat swipeProgress;
- (void)setSwipeTarget:(NSInteger)target progress:(CGFloat)progress;

@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SHELL_STATE_H_
