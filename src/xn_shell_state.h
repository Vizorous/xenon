// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// One Xenon window's shell state (docs/xenon-shell-plan.md): whether the
// sidebar is docked, whether it peeks on hover, whether it is peeking now.
// Every Space's chrome in the window reads the same instance, so switching
// Spaces or swiping never changes it. The docked / peek choices persist in
// their own file; each new window starts from the last saved values.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SHELL_STATE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SHELL_STATE_H_

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Posted on every change. object = the state.
extern NSNotificationName const XNShellStateDidChangeNotification;

@interface XNShellState : NSObject

// Where the saved values live (Chromium: <user data dir>/Xenon Shell State);
// nil keeps them in memory (standalone). Set before the first window.
@property(class, nonatomic, copy, nullable) NSURL* fileURL;
// Settings: what new windows start with. Setting one also applies it to every
// open window.
@property(class, nonatomic) BOOL defaultSidebarVisible;
@property(class, nonatomic) BOOL defaultPeekEnabled;

// Docked. Fullscreen never docks, whatever this says.
@property(nonatomic, readonly) BOOL sidebarVisible;
// A hidden sidebar slides in when the pointer hits the left edge.
@property(nonatomic) BOOL peekEnabled;
// The hidden sidebar is slid out over the page.
@property(nonatomic) BOOL peeking;
// One change, so the views never draw the half-way state (pinning a peeking
// sidebar open is "visible, not peeking" at once).
- (void)setSidebarVisible:(BOOL)visible peeking:(BOOL)peeking;

@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SHELL_STATE_H_
