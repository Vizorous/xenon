// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_PASSWORDS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_PASSWORDS_H_

#import <AppKit/AppKit.h>

// The welcome's password page: "I don't keep your secrets." Xenon has no built-in
// password manager, so this offers Helium's suggestions (the same list, logos
// and descriptions as Helium's onboarding). At most one can be picked; the
// browser installs it from the Web Store on first run.
@interface XNWelcomePasswordPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
@property(nonatomic, copy) void (^onContinue)(void);
// The picked manager's Web Store extension id, or nil for none.
@property(nonatomic, readonly) NSString* extensionId;
// After an import: the page says the passwords did not come along.
@property(nonatomic) BOOL passwordsNotImported;
// Nil starts with nothing picked.
- (instancetype)initWithFrame:(NSRect)frame extensionId:(NSString*)extensionId;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: step 0 picks one, 1 continues.
- (void)previewStep:(int)step;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_PASSWORDS_H_
