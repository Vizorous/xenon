// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_link_peek_view.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

namespace {
constexpr CGFloat kWidthFraction = 0.88;
constexpr CGFloat kHeightFraction = 0.97;
constexpr CGFloat kStripHeight = 28;
// Gap between the card and the page area's top / bottom edge.
constexpr CGFloat kEdgeGap = 6;
constexpr CGFloat kCardRadius = 12;
constexpr NSTimeInterval kOpenDuration = 0.25;
constexpr NSTimeInterval kCloseDuration = 0.2;
// The card's scale at the click point (open start, close end).
constexpr CGFloat kOriginScale = 0.06;

CGPathRef CreateRoundedRectPath(NSRect r, CGFloat radius) {
  return CGPathCreateWithRoundedRect(NSRectToCGRect(r), radius, radius, nullptr);
}
}  // namespace

@implementation XNLinkPeekView {
  NSView* _shadowView;
  CAShapeLayer* _shadowMask;
  NSView* _stripClip;  // Clips the glass to the card's top (square bottom).
  XNGlassView* _glass;
  NSView* _stripContent;
  XNIconButton* _close;
  XNIconButton* _expand;
  XNIconButton* _copy;
  XNIconButton* _back;
  XNIconButton* _forward;
  NSTextField* _hostLabel;
  NSTextField* _titleLabel;
  NSProgressIndicator* _spinner;
  XNGlassView* _closeGlass;  // Round frosted backs of the side buttons.
  XNGlassView* _expandGlass;
  NSView* _contentClip;  // Standalone: hosts |contentView| in the hole.
  NSRect _lastPageWindowRect;
  NSUInteger _swallowed;
  BOOL _animating;
  NSPoint _origin;
}

+ (CGFloat)widthFraction {
  return kWidthFraction;
}
+ (CGFloat)heightFraction {
  return kHeightFraction;
}
+ (CGFloat)stripHeight {
  return kStripHeight;
}
+ (NSTimeInterval)openDuration {
  return kOpenDuration;
}
+ (NSTimeInterval)closeDuration {
  return kCloseDuration;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Peek";
    _host = @"";
    _title = @"";
    _url = @"";
    _lastPageWindowRect = NSZeroRect;
    _origin = NSMakePoint(NAN, NAN);
    _cardInsets = NSEdgeInsetsMake(kEdgeGap, 0, kEdgeGap, 0);

    // Soft shadow around the card, masked to outside it so it never darkens
    // the peek page.
    _shadowView = [[NSView alloc] init];
    _shadowView.wantsLayer = YES;
    _shadowView.layer.shadowColor = NSColor.blackColor.CGColor;
    _shadowView.layer.shadowOpacity = 0.38;
    _shadowView.layer.shadowRadius = 28;
    _shadowView.layer.shadowOffset = CGSizeMake(0, 10);
    _shadowView.layer.backgroundColor = NSColor.clearColor.CGColor;
    _shadowMask = [CAShapeLayer layer];
    _shadowMask.fillRule = kCAFillRuleEvenOdd;
    _shadowView.layer.mask = _shadowMask;
    [self addSubview:_shadowView];

    // The strip: the shared Xenon glass, top corners of the card.
    _stripClip = [[XNFlippedView alloc] init];
    _stripClip.wantsLayer = YES;
    _stripClip.layer.masksToBounds = YES;
    [self addSubview:_stripClip];
    _glass = [[XNGlassView alloc] init];
    _glass.cornerRadius = kCardRadius;
    // Frosted, not clear: full Regular glass over a full backdrop blur.
    _glass.strength = 1;
    _glass.blur = 1;
    [_stripClip addSubview:_glass];
    _stripContent = [[XNFlippedView alloc] init];
    [_stripClip addSubview:_stripContent];

    auto button = ^XNIconButton*(NSString* symbol, CGFloat size, NSString* tip, SEL action) {
      XNIconButton* b = [XNIconButton buttonWithSymbol:symbol
                                             pointSize:size
                                                 alpha:0.8
                                                target:self
                                                action:action];
      b.diameter = 22;
      b.toolTip = tip;
      b.accessibilityLabel = tip;
      return b;
    };
    _close = button(@"xmark", 14, @"Close Peek (⌘W)", @selector(closeClicked:));
    _back = button(@"chevron.left", 12, @"Back", @selector(backClicked:));
    _forward = button(@"chevron.right", 12, @"Forward", @selector(forwardClicked:));
    _copy = button(@"link", 12, @"Copy Link", @selector(copyClicked:));
    _expand = button(@"arrow.up.left.and.arrow.down.right", 14, @"Open in New Tab",
                     @selector(expandClicked:));
    _back.enabled = NO;
    _forward.enabled = NO;

    _hostLabel = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightSemibold],
                         XNTheme.primaryText);
    _hostLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _hostLabel.accessibilityLabel = @"Peek host";
    _titleLabel = XNLabel(@"", [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
                          XNTheme.secondaryText);
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    for (NSTextField* l in @[ _hostLabel, _titleLabel ]) {
      [l setContentCompressionResistancePriority:200
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
      [l setContentHuggingPriority:200
                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    [_hostLabel setContentCompressionResistancePriority:300
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
    _spinner = [[NSProgressIndicator alloc] init];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    XNSetSize(_spinner, 14, 14);

    NSStackView* left = [NSStackView stackViewWithViews:@[ _back, _forward ]];
    left.spacing = 2;
    NSStackView* middle = [NSStackView stackViewWithViews:@[ _spinner, _hostLabel, _titleLabel ]];
    middle.spacing = 8;
    NSStackView* right = [NSStackView stackViewWithViews:@[ _copy ]];
    right.spacing = 2;
    for (NSStackView* s in @[ left, middle, right ]) {
      s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
      s.alignment = NSLayoutAttributeCenterY;
      s.translatesAutoresizingMaskIntoConstraints = NO;
      [_stripContent addSubview:s];
    }
    // Close and expand: round frosted buttons stacked just outside the card's
    // right edge (placed in -layout).
    auto sideGlass = ^XNGlassView*() {
      XNGlassView* g = [[XNGlassView alloc] init];
      g.cornerRadius = 16;
      g.strength = 1;
      g.blur = 1;
      [self addSubview:g];
      return g;
    };
    _closeGlass = sideGlass();
    _expandGlass = sideGlass();
    for (XNIconButton* b in @[ _close, _expand ]) {
      b.diameter = 32;
      [self addSubview:b];
    }
    NSLayoutConstraint* centred =
        [middle.centerXAnchor constraintEqualToAnchor:_stripContent.centerXAnchor];
    centred.priority = NSLayoutPriorityDefaultHigh;
    XNActivate(@[
      [left.leadingAnchor constraintEqualToAnchor:_stripContent.leadingAnchor constant:6],
      [left.centerYAnchor constraintEqualToAnchor:_stripContent.centerYAnchor],
      [right.trailingAnchor constraintEqualToAnchor:_stripContent.trailingAnchor constant:-6],
      [right.centerYAnchor constraintEqualToAnchor:_stripContent.centerYAnchor],
      [middle.centerYAnchor constraintEqualToAnchor:_stripContent.centerYAnchor],
      centred,
      [middle.leadingAnchor constraintGreaterThanOrEqualToAnchor:left.trailingAnchor constant:12],
      [middle.trailingAnchor constraintLessThanOrEqualToAnchor:right.leadingAnchor constant:-12],
    ]);
  }
  return self;
}

- (BOOL)isOpaque {
  return NO;
}

#pragma mark Geometry

- (void)setCardInsets:(NSEdgeInsets)insets {
  if (insets.top == _cardInsets.top && insets.bottom == _cardInsets.bottom) {
    return;
  }
  _cardInsets = insets;
  self.needsLayout = YES;
}

- (NSRect)cardRect {
  const NSRect b = self.bounds;
  const CGFloat w = std::round(NSWidth(b) * kWidthFraction);
  const CGFloat top = std::max<CGFloat>(0, _cardInsets.top);
  const CGFloat h = std::max<CGFloat>(0, NSHeight(b) - top - std::max<CGFloat>(0, _cardInsets.bottom));
  return NSMakeRect(std::round(NSMidX(b) - w / 2), top, w, h);
}

- (NSRect)pageRect {
  NSRect card = self.cardRect;
  card.origin.y += kStripHeight;
  card.size.height = MAX(0, card.size.height - kStripHeight);
  return card;
}

- (NSRect)pageRectInWindow {
  return self.window ? [self convertRect:self.pageRect toView:nil] : NSZeroRect;
}

- (NSView*)strip {
  return _stripClip;
}
- (NSButton*)closeButton {
  return _close;
}
- (NSButton*)expandButton {
  return _expand;
}
- (NSButton*)copyLinkButton {
  return _copy;
}
- (NSButton*)backButton {
  return _back;
}
- (NSButton*)forwardButton {
  return _forward;
}
- (NSTextField*)hostLabel {
  return _hostLabel;
}
- (NSUInteger)swallowedEventCount {
  return _swallowed;
}
- (BOOL)animating {
  return _animating;
}

- (void)layout {
  [super layout];
  const NSRect card = self.cardRect;
  const NSRect page = self.pageRect;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];

  // The shadow layer is the card's size; its mask keeps only what is
  // outside the card (the layer's own coordinates).
  _shadowView.frame = card;
  const NSRect local = NSMakeRect(0, 0, NSWidth(card), NSHeight(card));
  CGPathRef localCard = CreateRoundedRectPath(local, kCardRadius);
  _shadowView.layer.shadowPath = localCard;
  _shadowMask.frame = NSRectToCGRect(NSInsetRect(local, -120, -120));
  CGMutablePathRef outside = CGPathCreateMutable();
  CGPathAddRect(outside, nullptr, CGRectMake(0, 0, NSWidth(local) + 240, NSHeight(local) + 240));
  CGAffineTransform shift = CGAffineTransformMakeTranslation(120, 120);
  CGPathAddPath(outside, &shift, localCard);
  _shadowMask.path = outside;
  CGPathRelease(outside);
  CGPathRelease(localCard);
  [CATransaction commit];

  // Strip: the card's top, rounded on top only (the glass is drawn taller
  // and clipped, so its bottom corners stay square against the page).
  _stripClip.frame = NSMakeRect(NSMinX(card), NSMinY(card), NSWidth(card), kStripHeight);
  _glass.frame = NSMakeRect(0, 0, NSWidth(card), kStripHeight + 2 * kCardRadius);
  _stripContent.frame = NSMakeRect(0, 0, NSWidth(card), kStripHeight);
  {
    // The glass draws past masksToBounds: a mask layer clips it for real
    // (top corners round, bottom square against the page).
    CAShapeLayer* mask = [CAShapeLayer layer];
    const CGRect b = CGRectMake(0, 0, NSWidth(card), kStripHeight);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRect(path, nullptr, CGRectMake(0, 0, b.size.width, b.size.height));
    CGPathRef rounded = CreateRoundedRectPath(
        NSMakeRect(0, 0, b.size.width, b.size.height + 2 * kCardRadius), kCardRadius);
    CGPathRelease(path);
    // A layer-backed view's layer coordinates are its view coordinates
    // (measured: a flipped view inside a flipped view has geometryFlipped NO
    // yet its sublayers run y-down, so testing geometryFlipped put the round
    // corners at the bottom). Mirror only when the view itself runs y-up.
    if (!_stripClip.isFlipped) {
      // Layer y runs up here: mirror so the rounded corners are the top ones.
      CGAffineTransform flip = CGAffineTransformMake(1, 0, 0, -1, 0, b.size.height);
      CGPathRef mirrored = CGPathCreateCopyByTransformingPath(rounded, &flip);
      CGPathRelease(rounded);
      rounded = mirrored;
    }
    mask.path = rounded;
    CGPathRelease(rounded);
    mask.frame = b;
    _stripClip.layer.mask = mask;
  }
  {
    // A little below the card's top, 8pt right of its edge.
    const CGFloat d = 32;
    const CGFloat x = NSMaxX(card) + 8;
    const CGFloat y = NSMinY(card) + 14;
    _close.frame = _closeGlass.frame = NSMakeRect(x, y, d, d);
    _expand.frame = _expandGlass.frame = NSMakeRect(x, y + d + 6, d, d);
  }

  if (_contentClip) {
    _contentClip.frame = page;
  }
  const NSRect inWindow = self.pageRectInWindow;
  if (!NSEqualRects(inWindow, _lastPageWindowRect)) {
    _lastPageWindowRect = inWindow;
    if (_onPageFrameChange && self.window) {
      _onPageFrameChange(inWindow);
    }
  }
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  _lastPageWindowRect = NSZeroRect;
  self.needsLayout = YES;
}

- (void)setFrameSize:(NSSize)size {
  [super setFrameSize:size];
  self.needsLayout = YES;
}

#pragma mark Content

- (void)setHost:(NSString*)host {
  _host = [host copy] ?: @"";
  _hostLabel.stringValue = _host;
}

- (void)setTitle:(NSString*)title {
  _title = [title copy] ?: @"";
  // The host alone when the title only repeats it.
  _titleLabel.stringValue = [_title isEqualToString:_host] ? @"" : _title;
  _titleLabel.hidden = _titleLabel.stringValue.length == 0;
}

- (void)setUrl:(NSString*)url {
  _url = [url copy] ?: @"";
  _copy.enabled = _url.length > 0;
}

- (void)setCanGoBack:(BOOL)canGoBack {
  _canGoBack = canGoBack;
  _back.enabled = canGoBack;
}

- (void)setCanGoForward:(BOOL)canGoForward {
  _canGoForward = canGoForward;
  _forward.enabled = canGoForward;
}

- (void)setLoading:(BOOL)loading {
  if (_loading == loading) {
    return;
  }
  _loading = loading;
  if (loading) {
    [_spinner startAnimation:nil];
  } else {
    [_spinner stopAnimation:nil];
  }
}

- (void)setContentView:(NSView*)contentView {
  [_contentView removeFromSuperview];
  _contentView = contentView;
  if (!contentView) {
    [_contentClip removeFromSuperview];
    _contentClip = nil;
    return;
  }
  if (!_contentClip) {
    _contentClip = [[NSView alloc] init];
    _contentClip.wantsLayer = YES;
    _contentClip.layer.masksToBounds = YES;
    _contentClip.layer.cornerRadius = kCardRadius;
    // Bottom corners only (the strip is above).
    _contentClip.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    [self addSubview:_contentClip positioned:NSWindowBelow relativeTo:_stripClip];
  }
  contentView.frame = _contentClip.bounds;
  contentView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [_contentClip addSubview:contentView];
  self.needsLayout = YES;
}

#pragma mark Buttons

- (void)closeClicked:(id)sender {
  if (_onClose) {
    _onClose();
  }
}

- (void)expandClicked:(id)sender {
  if (_onExpand) {
    _onExpand();
  }
}

- (void)backClicked:(id)sender {
  if (_onBack) {
    _onBack();
  }
}

- (void)forwardClicked:(id)sender {
  if (_onForward) {
    _onForward();
  }
}

- (void)copyClicked:(id)sender {
  if (_url.length == 0) {
    return;
  }
  NSPasteboard* pb = NSPasteboard.generalPasteboard;
  [pb clearContents];
  [pb setString:_url forType:NSPasteboardTypeString];
  NSURL* url = [NSURL URLWithString:_url];
  if (url) {
    [pb writeObjects:@[ url ]];
  }
  if (_onCopyLink) {
    _onCopyLink();
  }
}

#pragma mark Events

// Everything but the page hole is ours: the dimmed page never gets a click,
// a scroll or a hover. The hole passes through to the peek page (Chromium)
// or holds the standalone content view.
- (NSView*)hitTest:(NSPoint)point {
  if (self.hidden || self.alphaValue <= 0) {
    return nil;
  }
  const NSPoint local = [self convertPoint:point fromView:self.superview];
  if (!NSPointInRect(local, self.bounds)) {
    return nil;
  }
  if (NSPointInRect(local, self.pageRect)) {
    if (_contentClip) {
      return [super hitTest:point];
    }
    return nil;
  }
  NSView* hit = [super hitTest:point];
  if (hit && hit != self && hit != _shadowView && ([hit isDescendantOf:_stripClip] || hit == _close || hit == _expand ||
                [hit isDescendantOf:_close] || [hit isDescendantOf:_expand])) {
    return hit;
  }
  return self;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (void)mouseDown:(NSEvent*)event {
  ++_swallowed;
}
- (void)rightMouseDown:(NSEvent*)event {
  ++_swallowed;
}
- (void)otherMouseDown:(NSEvent*)event {
  ++_swallowed;
}
- (void)mouseUp:(NSEvent*)event {
}
- (void)rightMouseUp:(NSEvent*)event {
}
- (void)otherMouseUp:(NSEvent*)event {
}
- (void)mouseDragged:(NSEvent*)event {
}
- (void)scrollWheel:(NSEvent*)event {
  ++_swallowed;
}
- (void)cursorUpdate:(NSEvent*)event {
  [NSCursor.arrowCursor set];
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
  return nil;
}

#pragma mark Animation

- (NSPoint)originPoint {
  return _origin;
}

// Every view of the card (strip, page, shadow, side buttons): they scale
// together about the card.
- (NSArray<NSView*>*)cardViews {
  NSMutableArray<NSView*>* views = [NSMutableArray
      arrayWithObjects:_stripClip, _shadowView, _closeGlass, _expandGlass, _close, _expand, nil];
  if (_contentClip) {
    [views addObject:_contentClip];
  }
  return views;
}

// |v|'s layer transform that puts the card shrunk to kOriginScale with its
// centre on |_origin| (or the card centre). Layer-backed views anchor at
// their origin, so it is built in each view's own coordinates.
- (CATransform3D)originTransformFor:(NSView*)v {
  const NSRect card = self.cardRect;
  const NSPoint centre = NSMakePoint(NSMidX(card), NSMidY(card));
  const NSPoint to = std::isnan(_origin.x) ? centre : _origin;
  const NSPoint c = [v convertPoint:centre fromView:self];
  const NSPoint p = [v convertPoint:to fromView:self];
  CATransform3D t = CATransform3DMakeTranslation(-c.x, -c.y, 0);
  t = CATransform3DConcat(t, CATransform3DMakeScale(kOriginScale, kOriginScale, 1));
  return CATransform3DConcat(t, CATransform3DMakeTranslation(p.x, p.y, 0));
}

- (void)resetAnimations {
  [self.layer removeAnimationForKey:@"xnPeekFade"];
  for (NSView* v in self.cardViews) {
    [v.layer removeAnimationForKey:@"xnPeekGrow"];
  }
  _animating = NO;
}

- (void)animateInFromPoint:(NSPoint)point {
  [self layoutSubtreeIfNeeded];
  [self resetAnimations];
  _animating = YES;
  _origin = point;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    self->_animating = NO;
    if (self->_onAnimationEnd) {
      self->_onAnimationEnd();
    }
  }];
  CAMediaTimingFunction* easeOut = [CAMediaTimingFunction functionWithControlPoints:0.2:0.9:0.3:1];
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @0;
  fade.toValue = @1;
  fade.duration = kOpenDuration * 0.6;
  fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  [self.layer addAnimation:fade forKey:@"xnPeekFade"];
  for (NSView* v in self.cardViews) {
    CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"transform"];
    grow.fromValue = [NSValue valueWithCATransform3D:[self originTransformFor:v]];
    grow.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    grow.duration = kOpenDuration;
    grow.timingFunction = easeOut;
    [v.layer addAnimation:grow forKey:@"xnPeekGrow"];
  }
  [CATransaction commit];
}

- (void)animateOutWithCompletion:(void (^)(void))completion {
  [self layoutSubtreeIfNeeded];
  [self resetAnimations];
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    if (completion) {
      completion();
    }
  }];
  CAMediaTimingFunction* easeIn = [CAMediaTimingFunction functionWithControlPoints:0.4:0:0.8:0.6];
  // Held at the end (shrunk, transparent) until the view is removed;
  // -resetAnimations drops it when shown again.
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @1;
  fade.toValue = @0;
  fade.beginTime = CACurrentMediaTime() + kCloseDuration * 0.35;
  fade.duration = kCloseDuration * 0.65;
  fade.timingFunction = easeIn;
  fade.fillMode = kCAFillModeBoth;
  fade.removedOnCompletion = NO;
  [self.layer addAnimation:fade forKey:@"xnPeekFade"];
  for (NSView* v in self.cardViews) {
    CABasicAnimation* shrink = [CABasicAnimation animationWithKeyPath:@"transform"];
    shrink.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    shrink.toValue = [NSValue valueWithCATransform3D:[self originTransformFor:v]];
    shrink.duration = kCloseDuration;
    shrink.timingFunction = easeIn;
    shrink.fillMode = kCAFillModeForwards;
    shrink.removedOnCompletion = NO;
    [v.layer addAnimation:shrink forKey:@"xnPeekGrow"];
  }
  [CATransaction commit];
}

@end
