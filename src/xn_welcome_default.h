// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_

#import <AppKit/AppKit.h>

// Two choices in the same layout for the import and default-browser pages.
@interface XNWelcomeChoicePicker : NSView
- (instancetype)initWithFrame:(NSRect)frame
                        title:(NSString*)title
                     subtitle:(NSString*)subtitle
                      primary:(NSString*)primary
                    secondary:(NSString*)secondary;
@property(nonatomic, copy) void (^onBack)(void);
@property(nonatomic, copy) void (^onChoose)(BOOL primary);
// Returning from Style after an import must not offer to start fresh.
- (void)showImportComplete;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: presses "You are my favorite".
- (void)previewStep:(int)step;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
