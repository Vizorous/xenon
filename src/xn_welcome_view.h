// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_VIEW_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"

NS_ASSUME_NONNULL_BEGIN

// First-launch welcome: a full-window overlay with a drifting plasma field,
// an ignited "xenon lamp" orb and Liquid Glass cards. Four steps: Welcome
// ("It's a brand new journey, across the internet."), Look (light / dark /
// system), Privacy (Helium services, filter lists, GPC, fingerprint noise), Ready. Pure UI, no
// Chromium types: the owner supplies the callbacks and removes the view in
// |onFinish|. The overlay is always dark; the picked look applies to the
// browser behind it.
@interface XNWelcomeView : NSView
// A look was picked (called on every pick, the user may change their mind).
@property(nonatomic, copy, nullable) void (^onAppearance)(XNAppearanceChoice choice);
// A privacy switch was flipped (|key| is an XNBrowserSettingKey).
@property(nonatomic, copy, nullable) void (^onPrivacy)(NSString* key, BOOL on);
// Last step finished or skipped. The view has faded out already.
@property(nonatomic, copy, nullable) void (^onFinish)(void);

// Preselected choices (the current ones).
@property(nonatomic) XNAppearanceChoice appearanceChoice;
// Current values of the privacy switches, by XNBrowserSettingKey (NSNumber BOOL).
@property(nonatomic, copy) NSDictionary<NSString*, NSNumber*>* privacyValues;
// Tests: flips the privacy switch at |index| as a click would.
- (void)setPrivacySwitchAtIndex:(NSInteger)index on:(BOOL)on;

// 0 Welcome, 1 Look, 2 Privacy, 3 Ready.
@property(nonatomic, readonly) NSInteger step;
@property(class, readonly) NSInteger stepCount;
// Moves to |step| (no animation when |animated| is NO).
- (void)goToStep:(NSInteger)step animated:(BOOL)animated;
- (void)advance;
- (void)back;
// Plays the ignition. Call once the view is in a window.
- (void)beginIntro;
// Fades out and calls |onFinish|; |animated| NO calls it at once.
- (void)finishAnimated:(BOOL)animated;

// Tests: the title / tagline now shown, and the plasma layer count.
@property(nonatomic, readonly) NSString* titleText;
@property(nonatomic, readonly) NSString* subtitleText;
@property(nonatomic, readonly) NSUInteger plasmaLayerCount;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_VIEW_H_
