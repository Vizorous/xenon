// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_

#import <AppKit/AppKit.h>

// A welcome page with a title, a line under it and N answers (import,
// default browser, tour). Two answers sit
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
// Import page: after a finished import, "Data imported" and Continue in
// place of the second answer.
- (void)showImportComplete;
// Import page: |view| in place of the page's own content (Back included), sized
// to the page; nil brings the content back.
- (void)setContent:(NSView*)view;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: presses the first answer.
- (void)previewStep:(int)step;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_DEFAULT_H_
