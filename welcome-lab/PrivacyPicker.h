#pragma once

#import <AppKit/AppKit.h>

// Third welcome view: Helium's privacy choices, as its own onboarding offers
// them (the Xenon services consent toggles and the default search engine),
// with Helium's wording.
@interface PrivacyPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
@property(nonatomic, copy) void (^onContinue)(void);
// Helium pref name without the "helium." prefix -> enabled, for every toggle.
@property(nonatomic, readonly) NSDictionary<NSString*, NSNumber*>* services;
// Search engine keyword: duckduckgo, google, kagi, ...
@property(nonatomic, readonly) NSString* searchEngine;
// Nil arguments start from the defaults: every service on (as in Helium) and DuckDuckGo.
- (instancetype)initWithFrame:(NSRect)frame
                     services:(NSDictionary<NSString*, NSNumber*>*)services
                 searchEngine:(NSString*)engine;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
// Closes the search menu; NO when it was not open (Esc goes back instead).
- (BOOL)closeMenu;
// Scripted demo for --preview-interaction: step 0...2, the last presses Continue.
- (void)previewStep:(int)step;
@end
