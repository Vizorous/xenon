#pragma once

#import <AppKit/AppKit.h>

// Fifth welcome view: "I don't keep your secrets." Xenon has no built-in
// password manager, so this offers Helium's suggestions (the same list, logos
// and descriptions as Helium's onboarding). At most one can be picked; the
// browser installs it from the Web Store on first run.
@interface PasswordPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
@property(nonatomic, copy) void (^onContinue)(void);
// The picked manager's Web Store extension id, or nil for none.
@property(nonatomic, readonly) NSString* extensionId;
// Nil starts with nothing picked.
- (instancetype)initWithFrame:(NSRect)frame extensionId:(NSString*)extensionId;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: step 0 picks one, 1 continues.
- (void)previewStep:(int)step;
@end
