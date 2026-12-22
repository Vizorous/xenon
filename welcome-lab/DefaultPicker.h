#pragma once

#import <AppKit/AppKit.h>

// Last welcome view: "Am I your favorite?", asking to make Xenon the default
// browser. Either answer finishes the welcome.
@interface DefaultPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
// YES: make Xenon the default browser. NO: not now.
@property(nonatomic, copy) void (^onChoose)(BOOL makeDefault);
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Scripted demo for --preview-interaction: presses "You are my favorite".
- (void)previewStep:(int)step;
@end
