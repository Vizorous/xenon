// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_link_peek_view.h"

#import <QuartzCore/QuartzCore.h>

#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

namespace {
constexpr CGFloat kWidthFraction = 0.88;
constexpr CGFloat kHeightFraction = 0.90;
constexpr CGFloat kStripHeight = 36;
constexpr CGFloat kCardRadius = 12;
constexpr CGFloat kScrimAlpha = 0.24;
constexpr NSTimeInterval kOpenDuration = 0.22;
constexpr NSTimeInterval kCloseDuration = 0.14;

CGPathRef CreateRoundedRectPath(NSRect r, CGFloat radius) {
  return CGPathCreateWithRoundedRect(NSRectToCGRect(r), radius, radius, nullptr);
}
}  // namespace

@implementation XNLinkPeekView {
  CAShapeLayer* _scrim;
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
  NSView* _contentClip;  // Standalone: hosts |contentView| in the hole.
  NSRect _lastPageWindowRect;
  NSUInteger _swallowed;
  BOOL _animating;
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

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Peek";
    _host = @"";
    _title = @"";
    _url = @"";
    _lastPageWindowRect = NSZeroRect;

    // The page behind, dimmed except under the card (the peek page shows
    // through there, drawn below the Xenon chrome).
    _scrim = [CAShapeLayer layer];
    _scrim.fillRule = kCAFillRuleEvenOdd;
    _scrim.fillColor = [NSColor.blackColor colorWithAlphaComponent:kScrimAlpha].CGColor;
    [self.layer addSublayer:_scrim];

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
    [_stripClip addSubview:_glass];
    _stripContent = [[XNFlippedView alloc] init];
    [_stripClip addSubview:_stripContent];

    auto button = ^XNIconButton*(NSString* symbol, CGFloat size, NSString* tip, SEL action) {
      XNIconButton* b = [XNIconButton buttonWithSymbol:symbol
                                             pointSize:size
                                                 alpha:0.8
                                                target:self
                                                action:action];
      b.diameter = 28;
      b.toolTip = tip;
      b.accessibilityLabel = tip;
      return b;
    };
    _close = button(@"xmark", 12, @"Close Peek (⌘W)", @selector(closeClicked:));
    _back = button(@"chevron.left", 12, @"Back", @selector(backClicked:));
    _forward = button(@"chevron.right", 12, @"Forward", @selector(forwardClicked:));
    _copy = button(@"link", 12, @"Copy Link", @selector(copyClicked:));
    _expand = button(@"arrow.up.left.and.arrow.down.right", 12, @"Open in New Tab",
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

    NSStackView* left = [NSStackView stackViewWithViews:@[ _close, _back, _forward ]];
    left.spacing = 2;
    NSStackView* middle = [NSStackView stackViewWithViews:@[ _spinner, _hostLabel, _titleLabel ]];
    middle.spacing = 8;
    NSStackView* right = [NSStackView stackViewWithViews:@[ _copy, _expand ]];
    right.spacing = 2;
    for (NSStackView* s in @[ left, middle, right ]) {
      s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
      s.alignment = NSLayoutAttributeCenterY;
      s.translatesAutoresizingMaskIntoConstraints = NO;
      [_stripContent addSubview:s];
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

- (NSRect)cardRect {
  const NSRect b = self.bounds;
  const CGFloat w = std::round(NSWidth(b) * kWidthFraction);
  const CGFloat h = std::round(NSHeight(b) * kHeightFraction);
  return NSMakeRect(std::round(NSMidX(b) - w / 2), std::round(NSMidY(b) - h / 2), w, h);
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
  _scrim.frame = self.bounds;
  CGMutablePathRef scrim = CGPathCreateMutable();
  CGPathAddRect(scrim, nullptr, NSRectToCGRect(self.bounds));
  CGPathRef cardPath = CreateRoundedRectPath(card, kCardRadius);
  CGPathAddPath(scrim, nullptr, cardPath);
  _scrim.path = scrim;
  CGPathRelease(scrim);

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
  CGPathRelease(cardPath);
  [CATransaction commit];

  // Strip: the card's top, rounded on top only (the glass is drawn taller
  // and clipped, so its bottom corners stay square against the page).
  _stripClip.frame = NSMakeRect(NSMinX(card), NSMinY(card), NSWidth(card), kStripHeight);
  _glass.frame = NSMakeRect(0, 0, NSWidth(card), kStripHeight + 2 * kCardRadius);
  _stripContent.frame = NSMakeRect(0, 0, NSWidth(card), kStripHeight);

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
  if (hit && hit != self && hit != _shadowView && [hit isDescendantOf:_stripClip]) {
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

- (void)animateInFromPoint:(NSPoint)point {
  [self layoutSubtreeIfNeeded];
  _animating = YES;
  const NSRect card = self.cardRect;
  NSPoint from = std::isnan(point.x) ? NSMakePoint(NSMidX(card), NSMidY(card)) : point;
  // The card grows from a quarter of the way between the click and its
  // centre; the scrim fades in.
  const CGFloat dx = (from.x - NSMidX(card)) * 0.25;
  const CGFloat dy = (from.y - NSMidY(card)) * 0.25;
  // Layer-backed views anchor at their origin: scale about the card centre
  // (in each view's own coordinates).
  auto startFor = ^CATransform3D(NSView* v) {
    const NSPoint c = [v convertPoint:NSMakePoint(NSMidX(card), NSMidY(card)) fromView:self];
    CATransform3D t = CATransform3DMakeTranslation(-c.x, -c.y, 0);
    t = CATransform3DConcat(t, CATransform3DMakeScale(0.92, 0.92, 1));
    return CATransform3DConcat(t, CATransform3DMakeTranslation(c.x + dx, c.y + dy, 0));
  };

  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    self->_animating = NO;
    if (self->_onAnimationEnd) {
      self->_onAnimationEnd();
    }
  }];
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @0;
  fade.toValue = @1;
  fade.duration = kOpenDuration;
  fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  [self.layer addAnimation:fade forKey:@"xnPeekFade"];
  NSMutableArray<NSView*>* grown = [NSMutableArray arrayWithObjects:_stripClip, _shadowView, nil];
  if (_contentClip) {
    [grown addObject:_contentClip];
  }
  for (NSView* v in grown) {
    CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"transform"];
    grow.fromValue = [NSValue valueWithCATransform3D:startFor(v)];
    grow.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    grow.duration = kOpenDuration;
    grow.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2:0.9:0.3:1];
    [v.layer addAnimation:grow forKey:@"xnPeekGrow"];
  }
  [CATransaction commit];
}

- (void)animateOutWithCompletion:(void (^)(void))completion {
  _animating = NO;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = kCloseDuration;
    self.animator.alphaValue = 0;
  }
      completionHandler:^{
        if (completion) {
          completion();
        }
      }];
}

@end
