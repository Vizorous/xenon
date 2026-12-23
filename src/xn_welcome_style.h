// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_STYLE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_STYLE_H_

#import <AppKit/AppKit.h>

// Style welcome view (after Privacy, Xenon goodies and the import choice): the window colours (Xenon's colour disc, scheme
// selector and presets: one to three points, solid to mesh) and the
// appearance (automatic, light or dark).
@interface XNWelcomeStylePicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
@property(nonatomic, copy) void (^onContinue)(void);
// Fires on every colour change, with the points primary first.
@property(nonatomic, copy) void (^onColorsChanged)(NSArray<NSColor*>* points);
@property(nonatomic, readonly) NSArray<NSColor*>* points;
// "#RRGGBB" per point, primary first; one, two or three entries.
@property(nonatomic, readonly) NSArray<NSString*>* colors;
// "system", "light" or "dark".
@property(nonatomic, readonly) NSString* appearanceName;
// The default colours: lavender with teal and coral, Analogous.
+ (NSArray<NSColor*>*)defaultPoints;
// Nil arguments start from the default style.
- (instancetype)initWithFrame:(NSRect)frame
                       colors:(NSArray<NSString*>*)colors
                   appearance:(NSString*)appearance;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: step 0...3, the last presses Continue.
- (void)previewStep:(int)step;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_STYLE_H_
