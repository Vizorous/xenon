// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_

#import <AppKit/AppKit.h>

// Last welcome view: "Am I your favorite?", asking to make Xenon the default
// browser. Either answer finishes the welcome.
@interface XNWelcomeDefaultPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
// YES: make Xenon the default browser. NO: not now.
@property(nonatomic, copy) void (^onChoose)(BOOL makeDefault);
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: presses "You are my favorite".
- (void)previewStep:(int)step;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
