// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_LINK_PEEK_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_LINK_PEEK_VIEW_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

NS_ASSUME_NONNULL_BEGIN

// Arc-style Peek: a link opened over the current page in a large floating
// card (~88% of the page area's width, nearly the window's height, soft
// shadow, rounded) while the page behind stays visible, faded (the window
// controller shows the top bar and the page at 75% while a peek is open). A glass strip on top of the card shows the
// page's host and title with back / forward, copy link, open in a new tab
// (expand) and close (X).
//
// Only the X (or Cmd+W, the owner's call) closes it: a click on the dimmed
// page and Esc do nothing (owner choice, unlike Arc). The dimmed area
// swallows every pointer event so the page below never gets one.
//
// Pure UI: spans the window's height over the page area's width (the window
// controller pins it). The page shown in the card's page hole is its
// |contentView|: a mock page standalone, Chromium's web contents NSView (in a
// rounded container) in Helium. It is part of the card, so it scales with
// the open / close animation.
@interface XNLinkPeekView : XNFlippedView

// Strip text: |host| (bold) and |title| (secondary).
@property(nonatomic, copy) NSString* host;
@property(nonatomic, copy) NSString* title;
// The peek page's URL (copy link, Cmd+L text).
@property(nonatomic, copy) NSString* url;
@property(nonatomic) BOOL canGoBack;
@property(nonatomic) BOOL canGoForward;
@property(nonatomic) BOOL loading;

// Strip buttons.
@property(nonatomic, copy, nullable) void (^onClose)(void);
@property(nonatomic, copy, nullable) void (^onExpand)(void);
@property(nonatomic, copy, nullable) void (^onBack)(void);
@property(nonatomic, copy, nullable) void (^onForward)(void);
// After copy link put |url| on the general pasteboard.
@property(nonatomic, copy, nullable) void (^onCopyLink)(void);
// The page hole moved or resized (window coordinates). Chromium places the
// peek's web contents view there.
@property(nonatomic, copy, nullable) void (^onPageFrameChange)(NSRect windowRect);
// The page hole was clicked / scrolled in the dim area: never called with a
// handler that closes (tests count it).
@property(nonatomic, readonly) NSUInteger swallowedEventCount;

// The view hosted in the page hole (sized to it, bottom corners rounded).
@property(nonatomic, strong, nullable) NSView* contentView;

// Who owns the peek (the engine it was opened for); the controller drops a
// peek whose owner is not the bound engine. Not retained.
@property(nonatomic, weak, nullable) id owner;

// The card's distance from this view's top and bottom edges (the window
// controller puts it on the top bar's top and the page's bottom). Default:
// 6pt each; left / right are ignored.
@property(nonatomic) NSEdgeInsets cardInsets;
// The page behind the peek when it is not a view of the Xenon chrome
// (Chromium's content view): the window controller contracts, blurs and
// fades it with the top bar while the peek is open.
@property(nonatomic, weak, nullable) NSView* backgroundPageView;

// Card and page hole rects in this view's (flipped) coordinates.
@property(nonatomic, readonly) NSRect cardRect;
@property(nonatomic, readonly) NSRect pageRect;
// Window rect of the page hole.
@property(nonatomic, readonly) NSRect pageRectInWindow;
@property(nonatomic, readonly) NSView* strip;
@property(nonatomic, readonly) NSButton* closeButton;
@property(nonatomic, readonly) NSButton* expandButton;
@property(nonatomic, readonly) NSButton* copyLinkButton;
@property(nonatomic, readonly) NSButton* backButton;
@property(nonatomic, readonly) NSButton* forwardButton;
@property(nonatomic, readonly) NSTextField* hostLabel;

// Grow / fade in from |point| (this view's coordinates; NAN = the card's
// centre), which is kept as |originPoint|.
- (void)animateInFromPoint:(NSPoint)point;
// Shrink / fade back to |originPoint|, then |completion|. The view stays
// shrunk and transparent until removed or shown again.
- (void)animateOutWithCompletion:(nullable void (^)(void))completion;
// Drops a running open / close animation and its end state.
- (void)resetAnimations;
// Where the card grew from (this view's coordinates; NAN: its centre).
@property(nonatomic, readonly) NSPoint originPoint;
+ (NSTimeInterval)openDuration;
+ (NSTimeInterval)closeDuration;
// YES while the open animation runs (the page view stays hidden).
@property(nonatomic, readonly) BOOL animating;
@property(nonatomic, copy, nullable) void (^onAnimationEnd)(void);

// Fraction of the page area the card covers (tests: ~0.85...0.92).
+ (CGFloat)widthFraction;
+ (CGFloat)heightFraction;
+ (CGFloat)stripHeight;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_LINK_PEEK_VIEW_H_
