// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Pathfinder's suggestion popup: a small Liquid Glass pill under the omnibox,
// "Open in <Profile>?" [Switch] [Not now] [...]. It never takes focus, hides
// itself after a few seconds unless the pointer is over it, and its parent
// (XNBrowserWindowController) dismisses it on navigation away, outside click
// and Esc.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_PATHFINDER_POPUP_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_PATHFINDER_POPUP_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

NS_ASSUME_NONNULL_BEGIN

extern const NSTimeInterval kXNPathfinderPopupAnimationDuration;  // 0.25
extern const NSTimeInterval kXNPathfinderPopupAutoDismiss;        // 8
extern const NSTimeInterval kXNPathfinderToastAutoDismiss;        // 6

@interface XNPathfinderPopupView : NSView
- (instancetype)initWithSuggestion:(XNPathfinderSuggestion*)suggestion;
@property(nonatomic, readonly) XNPathfinderSuggestion* suggestion;
@property(nonatomic, readonly) XNGlassView* glass;
@property(nonatomic, readonly) NSTextField* titleLabel;
@property(nonatomic, readonly) XNBoxView* avatar;
// nil when not offered for the suggestion's kind.
@property(nonatomic, readonly, nullable) NSButton* switchButton;
@property(nonatomic, readonly, nullable) NSButton* notNowButton;
@property(nonatomic, readonly, nullable) NSButton* undoButton;
@property(nonatomic, readonly, nullable) NSButton* checkOthersButton;
@property(nonatomic, readonly, nullable) NSButton* optionsButton;
// "Always for this site", "Don't ask again for this site", other profiles.
@property(nonatomic, readonly) NSMenu* optionsMenu;
// Seconds until it hides itself (default 8, toast 6). The timer starts in
// -startAutoDismiss and restarts while the pointer is over the popup.
@property(nonatomic) NSTimeInterval autoDismissInterval;
@property(nonatomic, readonly, getter=isHovered) BOOL hovered;
// Called once when the popup is done (button, timeout, Esc, ...): the owner
// removes the view.
@property(nonatomic, copy, nullable) void (^onFinished)(void);
- (void)startAutoDismiss;
// The timer's action (tests call it): hides unless hovered.
- (void)autoDismissFired;
- (void)performSwitch;
- (void)performNotNow;
// The onboarding tour's staged popup (xn_tour.h): labelled "Example", never
// hides itself, Switch only plays a short animation and calls |onDemoSwitch|
// (no navigation, no callbacks of the suggestion).
@property(nonatomic, getter=isDemo) BOOL demo;
@property(nonatomic, copy, nullable) void (^onDemoSwitch)(void);
// Dismiss without a user decision (navigation away, outside click, Esc).
- (void)dismiss;
// Spring / fade in (0.25s); immediate under Reduce Motion.
- (void)animateIn;
// YES when the pointer (test location or the real one) is over the popup.
- (BOOL)pointerInside;
// Tests: -1 follow the system, 0 force off, 1 force on.
@property(class, nonatomic) NSInteger reduceMotionOverride;
+ (BOOL)reduceMotion;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_PATHFINDER_POPUP_H_
