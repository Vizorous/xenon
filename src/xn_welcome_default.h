// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_

#import <AppKit/AppKit.h>

// Last welcome view: "Am I your favorite?", asking to make Xenon the default
// browser. Either answer finishes the welcome.
@class XNWelcomeChoicePicker;
@interface XNWelcomeDefaultPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
// YES: make Xenon the default browser. NO: not now.
@property(nonatomic, copy) void (^onChoose)(BOOL makeDefault);
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: presses "You are my favorite".
- (void)previewStep:(int)step;
@end

// A welcome page with a title, a line under it and N answers. Two answers sit
// in one centred row (the hoped-for one as the start button, the other as a
// link); three or more stack as glass buttons. Any answer calls |onChoose|
// with its index.
@interface XNWelcomeChoicePicker : NSView
- (instancetype)initWithFrame:(NSRect)frame
                        title:(NSString*)title
                     subtitle:(NSString*)subtitle
                      choices:(NSArray<NSString*>*)choices;
@property(nonatomic, copy) void (^onBack)(void);
@property(nonatomic, copy) void (^onChoose)(NSInteger index);
// The answer that takes the focus ring first (a hint, nothing is chosen).
@property(nonatomic) NSInteger preselectedIndex;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: presses the first answer.
- (void)previewStep:(int)step;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
