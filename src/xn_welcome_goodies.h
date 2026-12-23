// Copyright 2026 The Xenon Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_GOODIES_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_GOODIES_H_

#import <AppKit/AppKit.h>

@class XNWelcomeRedirect;

NS_ASSUME_NONNULL_BEGIN

// The welcome view after the search page: "Xenon goodies", a list of feature
// cards (Pathfinder, redirects, auto-archive, sidebar peek) and a small looping
// example of Pathfinder. It only collects choices: XNApplyWelcomeChoices
// writes them. The cards are listed once, in -initWithFrame:.
@interface XNWelcomeGoodiesPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
@property(nonatomic, copy) void (^onContinue)(void);
// Both start at Pathfinder's stored values.
@property(nonatomic, readonly) BOOL pathfinderEnabled;
@property(nonatomic, readonly) BOOL checkAccessAcrossProfiles;
// The filled, valid redirect rows in order; a site entered twice keeps the
// last. Empty while there is only one Space.
@property(nonatomic, readonly) NSArray<XNWelcomeRedirect*>* redirects;
// Nil until the person picks something: the stored setting is left alone.
@property(nonatomic, readonly, nullable) NSNumber* archiveInterval;
@property(nonatomic, readonly, nullable) NSNumber* sidebarPeek;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Ends editing and marks bad sites; NO when one is left to fix.
- (BOOL)commit;
// Ends a site field's editing; NO when none was being edited (Esc goes back).
- (BOOL)endEditing;
// Scripted demo for --preview-interaction: step 0 turns the access check on,
// 1 presses Continue.
- (void)previewStep:(int)step;
// Tests: the link in the example is moving.
@property(nonatomic, readonly) BOOL animating;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_GOODIES_H_
