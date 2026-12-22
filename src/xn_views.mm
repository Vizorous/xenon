// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#include <array>
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"

void XNLayoutOuterShadow(CALayer* shadow, CGRect bounds, CGFloat pad, CGFloat corner,
                         CGFloat blur, CGSize offset, NSColor* color) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  shadow.frame = CGRectInset(bounds, -pad, -pad);
  shadow.shadowColor = color.CGColor;
  shadow.shadowOpacity = 1;
  shadow.shadowRadius = blur;
  shadow.shadowOffset = offset;
  CGRect local = CGRectMake(pad, pad, CGRectGetWidth(bounds), CGRectGetHeight(bounds));
  CGPathRef round = CGPathCreateWithRoundedRect(local, corner, corner, nullptr);
  if (!shadow.shadowPath || !CGPathEqualToPath(shadow.shadowPath, round)) {
    CAShapeLayer* mask = (CAShapeLayer*)shadow.mask ?: [CAShapeLayer layer];
    CGMutablePathRef outside = CGPathCreateMutable();
    CGPathAddRect(outside, nullptr, shadow.bounds);
    CGPathAddPath(outside, nullptr, round);
    mask.frame = shadow.bounds;
    mask.path = outside;
    mask.fillRule = kCAFillRuleEvenOdd;
    shadow.mask = mask;
    shadow.shadowPath = round;
    CGPathRelease(outside);
  }
  CGPathRelease(round);
  [CATransaction commit];
}

void XNActivate(NSArray<NSLayoutConstraint*>* constraints) {
  [NSLayoutConstraint activateConstraints:constraints];
}

NSLayoutConstraint* XNPinEdges(NSView* view, NSView* container, NSEdgeInsets insets) {
  view.translatesAutoresizingMaskIntoConstraints = NO;
  NSLayoutConstraint* bottom =
      [view.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-insets.bottom];
  XNActivate(@[
    [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:insets.left],
    [view.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-insets.right],
    [view.topAnchor constraintEqualToAnchor:container.topAnchor constant:insets.top],
    bottom,
  ]);
  return bottom;
}

static CATransform3D XNCentredScale(NSView* view, CGFloat scale) {
  // View layers keep their anchor point at the origin, so scale about the
  // centre with an explicit matrix.
  CGFloat cx = NSMidX(view.bounds), cy = NSMidY(view.bounds);
  return CATransform3DTranslate(
      CATransform3DScale(CATransform3DMakeTranslation(cx, cy, 0), scale, scale,
                         1),
      -cx, -cy, 0);
}

CFTimeInterval XNPressDuration(XNPressStyle style) {
  return style == XNPressStyleShrink ? 0.1 : 0.18;
}

void XNSetPressed(NSView* view, BOOL pressed, XNPressStyle style) {
  view.wantsLayer = YES;
  CALayer* layer = view.layer;
  if (!layer) {
    return;
  }
  // Always start from what is on screen so interrupted presses stay smooth.
  CALayer* shown = layer.presentationLayer ?: layer;
  CATransform3D from = shown.transform;
  CGFloat scale =
      style == XNPressStyleShrink ? kXNPressedShrinkScale : kXNPressedScale;
  CATransform3D to =
      pressed ? XNCentredScale(view, scale) : CATransform3DIdentity;
  layer.transform = to;
  CAAnimation* anim;
  if (pressed) {
    CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"transform"];
    grow.fromValue = [NSValue valueWithCATransform3D:from];
    grow.toValue = [NSValue valueWithCATransform3D:to];
    grow.duration = XNPressDuration(style);
    grow.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    anim = grow;
  } else {
    CASpringAnimation* spring =
        [CASpringAnimation animationWithKeyPath:@"transform"];
    spring.fromValue = [NSValue valueWithCATransform3D:from];
    spring.toValue = [NSValue valueWithCATransform3D:to];
    spring.mass = 1;
    spring.stiffness = 300;
    spring.damping = 34;  // ~critically damped (2*sqrt(300) = 34.6).
    spring.duration = MIN(spring.settlingDuration, 0.35);
    anim = spring;
  }
  [layer addAnimation:anim forKey:@"xn.press"];
}

void XNSetToolTipIfChanged(NSView* view, NSString* tip) {
  NSString* current = view.toolTip;
  if (current == tip || [current isEqualToString:tip]) {
    return;
  }
  view.toolTip = tip;
}

void XNSetHiddenIfChanged(NSView* view, BOOL hidden) {
  if (view.hidden != hidden) {
    view.hidden = hidden;
  }
}

void XNSetConstantIfChanged(NSLayoutConstraint* constraint, CGFloat constant) {
  if (constraint.constant != constant) {
    constraint.constant = constant;
  }
}

void XNSetSize(NSView* view, CGFloat width, CGFloat height) {
  view.translatesAutoresizingMaskIntoConstraints = NO;
  NSMutableArray* c = [NSMutableArray array];
  if (width >= 0) {
    [c addObject:[view.widthAnchor constraintEqualToConstant:width]];
  }
  if (height >= 0) {
    [c addObject:[view.heightAnchor constraintEqualToConstant:height]];
  }
  XNActivate(c);
}

NSView* XNFlexibleSpacer(void) {
  NSView* v = [[NSView alloc] init];
  v.translatesAutoresizingMaskIntoConstraints = NO;
  [v setContentHuggingPriority:1
                forOrientation:NSLayoutConstraintOrientationHorizontal];
  [v setContentHuggingPriority:1
                forOrientation:NSLayoutConstraintOrientationVertical];
  [v setContentCompressionResistancePriority:1
                              forOrientation:
                                  NSLayoutConstraintOrientationHorizontal];
  [v setContentCompressionResistancePriority:1
                              forOrientation:
                                  NSLayoutConstraintOrientationVertical];
  return v;
}

XNBoxView* XNVerticalRule(CGFloat height, NSColor* color) {
  XNBoxView* rule = [[XNBoxView alloc] init];
  rule.fillColor = color;
  XNSetSize(rule, 1, height);
  return rule;
}

// Tracking areas ignore view z-order: a view under a sibling that overlaps it
// (the peeking sidebar over the top bar) still gets enter / exit events. The
// pointer belongs to |view| only while a hit test at the event's point lands
// in its own subtree (or finds nothing to dispute it).
static BOOL XNEventCoveredByOtherView(NSView* view, NSEvent* event) {
  NSView* content = view.window.contentView;
  if (!content) {
    return NO;
  }
  NSView* hit = [content hitTest:[content.superview convertPoint:event.locationInWindow
                                                        fromView:nil]];
  return hit && ![hit isDescendantOf:view] && ![view isDescendantOf:hit];
}

#pragma mark - XNBoxView

@implementation XNBoxView {
  NSTrackingArea* _trackingArea;
  BOOL _mouseDownInside;
  BOOL _pressShown;
}

- (void)didAddSubview:(NSView*)subview {
  [super didAddSubview:subview];
  [subview xn_syncForeground];
}

- (void)setPressShown:(BOOL)shown {
  if (_pressShown == shown) {
    return;
  }
  _pressShown = shown;
  [CATransaction begin];
  XNSetPressed(_pressScaleView ?: self, shown, _pressStyle);
  [self pressShownDidChange:shown];
  [CATransaction commit];
}

- (void)pressShownDidChange:(BOOL)shown {
}

- (void)cancelMouseTracking {
  _mouseDownInside = NO;
  [self setPressShown:NO];
}

- (void)resetInteractionState {
  _mouseDownInside = NO;
  _hovered = NO;
  if (_pressShown) {
    _pressShown = NO;
    NSView* target = _pressScaleView ?: self;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [target.layer removeAnimationForKey:@"xn.press"];
    target.layer.transform = CATransform3DIdentity;
    [CATransaction commit];
  }
  self.needsDisplay = YES;
}

- (void)prepareForReuse {
  [super prepareForReuse];
  [self resetInteractionState];
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
    _maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                     kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)wantsUpdateLayer {
  return YES;
}

- (BOOL)mouseDownCanMoveWindow {
  return _draggable && !_onClick;
}

// Browsers act on the first click even when the window is inactive.
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return _onClick != nil;
}

// Setters redraw only on a real change: row updates re-set the same values
// on every model change.
#define XN_REDRAW_SETTER(Type, name, Name) \
  -(void)set##Name : (Type)value {         \
    if (_##name == value) {                \
      return;                              \
    }                                      \
    _##name = value;                       \
    self.needsDisplay = YES;               \
  }
#define XN_REDRAW_OBJECT_SETTER(Type, name, Name)      \
  -(void)set##Name : (Type)value {                     \
    if (_##name == value || [_##name isEqual:value]) { \
      return;                                          \
    }                                                  \
    _##name = value;                                   \
    self.needsDisplay = YES;                           \
  }

XN_REDRAW_OBJECT_SETTER(NSColor*, fillColor, FillColor)
XN_REDRAW_OBJECT_SETTER(NSImage*, contentsImage, ContentsImage)
XN_REDRAW_OBJECT_SETTER(NSColor*, borderColor, BorderColor)
XN_REDRAW_SETTER(CGFloat, borderWidth, BorderWidth)
XN_REDRAW_SETTER(CGFloat, cornerRadius, CornerRadius)
XN_REDRAW_SETTER(CACornerMask, maskedCorners, MaskedCorners)
XN_REDRAW_SETTER(BOOL, capsule, Capsule)
XN_REDRAW_SETTER(BOOL, clipsContent, ClipsContent)
XN_REDRAW_OBJECT_SETTER(NSColor*, shadowColor, ShadowColor)
XN_REDRAW_SETTER(CGFloat, shadowRadius, ShadowRadius)
XN_REDRAW_SETTER(CGFloat, shadowOffsetY, ShadowOffsetY)
XN_REDRAW_OBJECT_SETTER(NSColor*, hoverFillColor, HoverFillColor)

#undef XN_REDRAW_SETTER
#undef XN_REDRAW_OBJECT_SETTER

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  if (_capsule) {
    self.needsDisplay = YES;
  }
}

// Glyph placeholders are per-appearance bitmaps: swap on an appearance change.
- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self xn_foregroundDidChange];
}

// The glyph is a foreground: it follows the text colour, not the surfaces.
- (void)xn_foregroundDidChange {
  if (!_contentsImage) {
    return;
  }
  NSImage* fresh = [XNTheme placeholderRefreshed:_contentsImage
                                      appearance:self.xn_foregroundDrawingAppearance];
  if (fresh != _contentsImage) {
    self.contentsImage = fresh;
  }
}

- (void)updateLayer {
  CALayer* layer = self.layer;
  NSColor* fill = (_hovered && _hoverFillColor) ? _hoverFillColor : _fillColor;
  layer.backgroundColor = fill.CGColor;
  if (_contentsImage) {
    CGFloat scale = self.window ? self.window.backingScaleFactor : 2;
    layer.contents = [_contentsImage layerContentsForContentsScale:scale];
    layer.contentsScale = scale;
    layer.contentsGravity = kCAGravityResizeAspect;
  } else {
    layer.contents = nil;
  }
  layer.borderColor = _borderColor.CGColor;
  layer.borderWidth = _borderColor ? _borderWidth : 0;
  layer.cornerRadius =
      _capsule ? MIN(NSWidth(self.bounds), NSHeight(self.bounds)) / 2
               : _cornerRadius;
  layer.cornerCurve = kCACornerCurveContinuous;
  layer.maskedCorners = _maskedCorners;
  layer.masksToBounds = _clipsContent;
  if (_shadowColor && !_clipsContent) {
    layer.shadowColor = _shadowColor.CGColor;
    layer.shadowOpacity = 1;
    layer.shadowRadius = _shadowRadius;
    // Layer geometry is not flipped: negative y moves the shadow down.
    layer.shadowOffset = CGSizeMake(0, -_shadowOffsetY);
  } else {
    layer.shadowOpacity = 0;
  }
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_trackingArea) {
    [self removeTrackingArea:_trackingArea];
    _trackingArea = nil;
  }
  if (!_hoverFillColor && !_onHoverChanged) {
    return;
  }
  _trackingArea = [[NSTrackingArea alloc]
      initWithRect:NSZeroRect
           options:NSTrackingMouseEnteredAndExited |
                   NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_trackingArea];
}

- (void)setHovered:(BOOL)hovered {
  if (_hovered == hovered) {
    return;
  }
  _hovered = hovered;
  self.needsDisplay = YES;
  if (_onHoverChanged) {
    _onHoverChanged(hovered);
  }
}

static NSPoint gTestPointer = {NAN, NAN};

+ (NSPoint)testPointerLocationInWindow {
  return gTestPointer;
}

+ (void)setTestPointerLocationInWindow:(NSPoint)point {
  gTestPointer = point;
}

+ (void)refreshHoverInViewTree:(NSView*)root {
  if ([root isKindOfClass:XNBoxView.class]) {
    XNBoxView* box = (XNBoxView*)root;
    BOOL inside = NO;
    NSWindow* window = box.window;
    if (window.isKeyWindow && (box->_hoverFillColor || box->_onHoverChanged)) {
      NSPoint pointer = std::isnan(gTestPointer.x)
                            ? window.mouseLocationOutsideOfEventStream
                            : gTestPointer;
      NSPoint p = [box convertPoint:pointer fromView:nil];
      // visibleRect can extend past the view's own bounds when an ancestor
      // clip view is scrolled (every row then claimed the pointer).
      inside = NSPointInRect(p, NSIntersectionRect(box.visibleRect, box.bounds));
    }
    [box setHovered:inside];
  }
  for (NSView* sub in root.subviews) {
    [self refreshHoverInViewTree:sub];
  }
}

- (void)mouseEntered:(NSEvent*)event {
  [self setHovered:!XNEventCoveredByOtherView(self, event)];
}

- (void)mouseExited:(NSEvent*)event {
  [self setHovered:NO];
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self updateTrackingAreas];
  if (!self.window) {
    [self setHovered:NO];
  }
}

- (void)mouseDown:(NSEvent*)event {
  if (!_onClick) {
    [super mouseDown:event];
    return;
  }
  _mouseDownInside = YES;
  if (_pressEffect) {
    [self setPressShown:YES];
  }
}

- (void)mouseDragged:(NSEvent*)event {
  if (!_onClick || !_mouseDownInside) {
    [super mouseDragged:event];
    return;
  }
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  if (_pressEffect) {
    [self setPressShown:NSPointInRect(p, self.bounds)];
  }
}

- (void)mouseUp:(NSEvent*)event {
  if (!_onClick) {
    [super mouseUp:event];
    return;
  }
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  BOOL fire = _mouseDownInside && NSPointInRect(p, self.bounds);
  if (!_mouseDownInside && !_pressShown) {
    return;  // Tracking was cancelled (see -cancelMouseTracking).
  }
  _mouseDownInside = NO;
  // Select first so the glass that bloomed on press is kept, not faded out.
  if (fire) {
    _onClick(event);
  }
  [self setPressShown:NO];
}

@end

#pragma mark - XNFlippedView

@implementation XNFlippedView
- (BOOL)isFlipped {
  return YES;
}
- (void)didAddSubview:(NSView*)subview {
  [super didAddSubview:subview];
  [subview xn_syncForeground];
}
@end

#pragma mark - XNGlassView

@implementation XNGlassView {
  NSView* _effect;  // NSGlassEffectView or NSVisualEffectView.
  NSView* _clearEffect;  // Strength mode only: Clear glass under |_effect|.
  NSView* _blurView;  // While |_blur| > 0: backdrop blur under the glass.
  BOOL _glassStyleClear;
  CGFloat _strength;
  CGFloat _blur;
  NSTimer* _tintTimer;
  NSView* _layoutTintClip;  // Clips the overlay to the glass shape.
  XNSpaceBackgroundView* _layoutTint;
  // Blend only: the target Space's layout, faded in over |_layoutTint|.
  XNSpaceBackgroundView* _layoutTintBlend;
  BOOL _layoutTintBlending;
  NSMutableArray<NSView*>* _observedViews;
}

- (void)didAddSubview:(NSView*)subview {
  [super didAddSubview:subview];
  [subview xn_syncForeground];
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _strength = 0.5;
    if (@available(macOS 26.0, *)) {
      NSGlassEffectView* glass =
          [[NSGlassEffectView alloc] initWithFrame:self.bounds];
      glass.style = NSGlassEffectViewStyleRegular;
      _effect = glass;
    } else {
      NSVisualEffectView* vev =
          [[NSVisualEffectView alloc] initWithFrame:self.bounds];
      vev.material = NSVisualEffectMaterialPopover;
      vev.blendingMode = NSVisualEffectBlendingModeWithinWindow;
      vev.state = NSVisualEffectStateActive;
      vev.wantsLayer = YES;
      vev.layer.masksToBounds = YES;
      vev.layer.cornerCurve = kCACornerCurveContinuous;
      _effect = vev;
    }
    _effect.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addSubview:_effect];
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (NSView*)effectView {
  return _effect;
}

- (NSView*)hitTest:(NSPoint)point {
  return _passthrough ? nil : [super hitTest:point];
}

- (BOOL)glassStyleClear {
  return _glassStyleClear;
}

- (void)setGlassStyleClear:(BOOL)clear {
  _glassStyleClear = clear;
  if (@available(macOS 26.0, *)) {
    if (!_clearEffect) {
      ((NSGlassEffectView*)_effect).style =
          clear ? NSGlassEffectViewStyleClear : NSGlassEffectViewStyleRegular;
    }
  }
}

- (CGFloat)strength {
  return _strength;
}

- (void)setStrength:(CGFloat)strength {
  _strength = std::min<CGFloat>(1, std::max<CGFloat>(0, strength));
  if (@available(macOS 26.0, *)) {
    if (!_clearEffect) {
      NSGlassEffectView* clear =
          [[NSGlassEffectView alloc] initWithFrame:self.bounds];
      clear.style = NSGlassEffectViewStyleClear;
      clear.cornerRadius = _cornerRadius;
      clear.tintColor = _tintColor;
      clear.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
      _clearEffect = clear;
      NSGlassEffectView* regular = (NSGlassEffectView*)_effect;
      regular.style = NSGlassEffectViewStyleRegular;
      // Move the content out of the regular glass, above both.
      regular.contentView = nil;
      [self addSubview:clear positioned:NSWindowBelow relativeTo:_effect];
      if (_contentView) {
        [_contentView removeFromSuperview];
        [self addSubview:_contentView];
        // The glass pinned it with constraints (and turned off its
        // autoresizing mask); those are gone, so size it by frame again or it
        // collapses to its fitting size.
        _contentView.translatesAutoresizingMaskIntoConstraints = YES;
        _contentView.autoresizingMask =
            NSViewWidthSizable | NSViewHeightSizable;
        _contentView.frame = self.bounds;
      }
    }
    _effect.alphaValue = _strength;
  }
}

- (CGFloat)blur {
  return _blur;
}

- (NSView*)blurView {
  return _blurView;
}

- (void)setBlur:(CGFloat)blur {
  blur = std::min<CGFloat>(1, std::max<CGFloat>(0, blur));
  if (blur == _blur) {
    return;
  }
  _blur = blur;
  if (blur <= 0) {
    [_blurView removeFromSuperview];
    _blurView = nil;
    return;
  }
  if (!_blurView) {
    // A within-window blur of what the window composites behind the glass
    // (CALayer backgroundFilters do not render in a real window). Below the
    // glass, so the glass refracts the blurred backdrop and the content
    // (above the glass) stays sharp.
    NSVisualEffectView* v = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
    v.material = NSVisualEffectMaterialHUDWindow;
    v.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    v.state = NSVisualEffectStateActive;
    v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    v.wantsLayer = YES;
    v.layer.masksToBounds = YES;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.layer.cornerRadius = _cornerRadius;
    [self addSubview:v
          positioned:NSWindowBelow
          relativeTo:_clearEffect ? _clearEffect : _effect];
    _blurView = v;
  }
  // The blur radius is fixed; the slider fades it in.
  _blurView.alphaValue = blur;
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
  _cornerRadius = cornerRadius;
  _blurView.layer.cornerRadius = cornerRadius;
  _layoutTintClip.layer.cornerRadius = cornerRadius;
  if (@available(macOS 26.0, *)) {
    ((NSGlassEffectView*)_effect).cornerRadius = cornerRadius;
    ((NSGlassEffectView*)_clearEffect).cornerRadius = cornerRadius;
  } else {
    _effect.layer.cornerRadius = cornerRadius;
  }
}

- (void)setTintColor:(NSColor*)tintColor {
  if (_tintColor == tintColor || [_tintColor isEqual:tintColor]) {
    return;
  }
  _tintColor = tintColor;
  if (@available(macOS 26.0, *)) {
    ((NSGlassEffectView*)_effect).tintColor = tintColor;
    ((NSGlassEffectView*)_clearEffect).tintColor = tintColor;
  }
}

static void ResolvedRGBA(NSColor* color, NSAppearance* appearance, CGFloat out[4]);

NSColor* XNLerpColor(NSColor* a, NSColor* b, CGFloat t, NSAppearance* appearance) {
  if (!a && !b) {
    return nil;
  }
  CGFloat from[4], to[4];
  ResolvedRGBA(a, appearance, from);
  ResolvedRGBA(b, appearance, to);
  if (!a) {
    from[0] = to[0]; from[1] = to[1]; from[2] = to[2];
  }
  if (!b) {
    to[0] = from[0]; to[1] = from[1]; to[2] = from[2];
  }
  return [NSColor colorWithSRGBRed:from[0] + (to[0] - from[0]) * t
                             green:from[1] + (to[1] - from[1]) * t
                              blue:from[2] + (to[2] - from[2]) * t
                             alpha:from[3] + (to[3] - from[3]) * t];
}

- (BOOL)tintAnimating {
  return _tintTimer != nil;
}

static void ResolvedRGBA(NSColor* color, NSAppearance* appearance, CGFloat out[4]) {
  out[0] = out[1] = out[2] = out[3] = 0;
  if (!color) {
    return;
  }
  [appearance performAsCurrentDrawingAppearance:^{
    NSColor* c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (c) {
      [c getRed:&out[0] green:&out[1] blue:&out[2] alpha:&out[3]];
    }
  }];
}

- (void)animateTintColor:(NSColor*)tint
                strength:(CGFloat)strength
                    blur:(CGFloat)blur
                duration:(NSTimeInterval)duration {
  [_tintTimer invalidate];
  _tintTimer = nil;
  strength = std::min<CGFloat>(1, std::max<CGFloat>(0, strength));
  blur = std::min<CGFloat>(1, std::max<CGFloat>(0, blur));
  void (^finish)(XNGlassView*) = ^(XNGlassView* view) {
    view.tintColor = tint;
    view.strength = strength;
    view.blur = blur;
  };
  if (duration <= 0 || !self.window ||
      NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    finish(self);
    return;
  }
  NSAppearance* appearance = self.effectiveAppearance;
  std::array<CGFloat, 4> from, to;
  ResolvedRGBA(_tintColor, appearance, from.data());
  ResolvedRGBA(tint, appearance, to.data());
  // A missing tint is the other colour at alpha 0 (no hue shift).
  if (!_tintColor) {
    from[0] = to[0]; from[1] = to[1]; from[2] = to[2];
  }
  if (!tint) {
    to[0] = from[0]; to[1] = from[1]; to[2] = from[2];
  }
  const CGFloat fromStrength = _strength, fromBlur = _blur;
  const CFTimeInterval start = CACurrentMediaTime();
  _tintTimer = XNCommonTimer(self, 1.0 / 60, YES, ^(XNGlassView* me, NSTimer* timer) {
    CGFloat t = std::min<CGFloat>(1, (CACurrentMediaTime() - start) / duration);
    if (t >= 1) {
      [timer invalidate];
      me->_tintTimer = nil;
      finish(me);
      return;
    }
    CGFloat e = t * t * (3 - 2 * t);  // Ease in-out.
    auto mix = [&](CGFloat a, CGFloat b) { return a + (b - a) * e; };
    me.tintColor = [NSColor colorWithSRGBRed:mix(from[0], to[0])
                                       green:mix(from[1], to[1])
                                        blue:mix(from[2], to[2])
                                       alpha:mix(from[3], to[3])];
    me.strength = mix(fromStrength, strength);
    me.blur = mix(fromBlur, blur);
  });
}

- (void)dealloc {
  [_tintTimer invalidate];
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark Layout tint

- (NSView*)layoutTintView {
  return _layoutTintClip;
}

- (void)setLayoutTintReference:(NSView*)reference {
  _layoutTintReference = reference;
  [self observeGeometry];
  [self updateLayoutTintGeometry];
}

- (void)setLayoutTintPoints:(NSArray<NSColor*>*)points
                      alpha:(CGFloat)alpha
                   animated:(BOOL)animated {
  [self endLayoutTintBlend];
  const BOOL show = points.count > 0 && alpha > 0.001;
  if (!show && !_layoutTintClip) {
    return;
  }
  [self ensureLayoutTintClip];
  _layoutTintClip.layer.cornerRadius = _cornerRadius;
  if (points.count) {
    [_layoutTint setPoints:points patternID:@"none" patternOpacity:0 animated:animated && self.window != nil];
  }
  const CGFloat target = show ? std::min<CGFloat>(1, alpha) : 0;
  if (animated && self.window &&
      !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = kXNSpaceCrossfadeDuration;
      self->_layoutTintClip.animator.alphaValue = target;
    }];
  } else {
    _layoutTintClip.alphaValue = target;
  }
  [self updateLayoutTintGeometry];
}

- (void)ensureLayoutTintClip {
  if (!_layoutTintClip) {
    _layoutTintClip = [[NSView alloc] initWithFrame:self.bounds];
    _layoutTintClip.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _layoutTintClip.wantsLayer = YES;
    _layoutTintClip.layer.masksToBounds = YES;
    _layoutTintClip.layer.cornerCurve = kCACornerCurveContinuous;
    _layoutTintClip.layer.cornerRadius = _cornerRadius;
    _layoutTintClip.alphaValue = 0;
    _layoutTint = [[XNSpaceBackgroundView alloc] init];
    [_layoutTintClip addSubview:_layoutTint];
    // Above the glass, below the content.
    [self addSubview:_layoutTintClip positioned:NSWindowAbove relativeTo:_effect];
    [self observeGeometry];
  }
}

static CGFloat ClampedTintAlpha(NSArray<NSColor*>* points, CGFloat alpha) {
  return points.count ? std::min<CGFloat>(1, std::max<CGFloat>(0, alpha)) : 0;
}

- (void)blendLayoutTintFromPoints:(NSArray<NSColor*>*)fromPoints
                            alpha:(CGFloat)fromAlpha
                         toPoints:(NSArray<NSColor*>*)toPoints
                            alpha:(CGFloat)toAlpha
                         progress:(CGFloat)progress {
  const CGFloat a = ClampedTintAlpha(fromPoints, fromAlpha);
  const CGFloat b = ClampedTintAlpha(toPoints, toAlpha);
  if (a <= 0.001 && b <= 0.001 && !_layoutTintClip) {
    return;
  }
  [self ensureLayoutTintClip];
  progress = std::min<CGFloat>(1, std::max<CGFloat>(0, progress));
  // A fade from -setLayoutTintPoints: still running gives way to the blend.
  [_layoutTintClip.layer removeAllAnimations];
  _layoutTintBlending = YES;
  // Both have colours with one layout: the colours interpolate in place.
  if (fromPoints.count && toPoints.count &&
      [_layoutTint blendFromPoints:fromPoints
                         patternID:@"none"
                           opacity:0
                          toPoints:toPoints
                         patternID:@"none"
                           opacity:0
                          progress:progress]) {
    _layoutTintBlend.hidden = YES;
    _layoutTint.alphaValue = 1;
    _layoutTintClip.alphaValue = a + (b - a) * progress;
    return;
  }
  // Different layouts (or one side has none): |from| fades out while |to|
  // fades in, each at its own strength.
  if (fromPoints.count) {
    [_layoutTint setPoints:fromPoints patternID:@"none" patternOpacity:0 animated:NO];
  }
  if (!_layoutTintBlend) {
    _layoutTintBlend = [[XNSpaceBackgroundView alloc] init];
    [_layoutTintClip addSubview:_layoutTintBlend positioned:NSWindowAbove relativeTo:_layoutTint];
    [self updateLayoutTintGeometry];
  }
  if (toPoints.count) {
    [_layoutTintBlend setPoints:toPoints patternID:@"none" patternOpacity:0 animated:NO];
  }
  _layoutTintBlend.hidden = toPoints.count == 0;
  _layoutTintClip.alphaValue = 1;
  _layoutTint.alphaValue = a * (1 - progress);
  _layoutTintBlend.alphaValue = b * progress;
}

- (void)endLayoutTintBlend {
  if (!_layoutTintBlending) {
    return;
  }
  _layoutTintBlending = NO;
  // An in-place blend rewrote the layer colours: progress 0 puts the
  // overlay's own points back (its setPoints skips an unchanged key).
  NSArray<NSColor*>* own = _layoutTint.points;
  if (own.count) {
    [_layoutTint blendFromPoints:own
                       patternID:@"none"
                         opacity:0
                        toPoints:own
                       patternID:@"none"
                         opacity:0
                        progress:0];
  }
  _layoutTint.alphaValue = 1;
  _layoutTintBlend.hidden = YES;
  _layoutTintBlend.alphaValue = 1;
}

// Aligns the overlay with the reference view's window position.
- (void)updateLayoutTintGeometry {
  if (!_layoutTintClip) {
    return;
  }
  _layoutTintClip.frame = self.bounds;
  NSView* ref = _layoutTintReference;
  if (ref && self.window && ref.window == self.window) {
    _layoutTint.frame = [_layoutTintClip convertRect:ref.bounds fromView:ref];
  } else {
    _layoutTint.frame = self.bounds;
  }
  if (_layoutTintBlend) {
    _layoutTintBlend.frame = _layoutTint.frame;
  }
}

// The overlay follows the glass when the glass or any ancestor moves or
// resizes, and when the reference view resizes.
- (void)observeGeometry {
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  for (NSView* v in _observedViews) {
    [center removeObserver:self name:NSViewFrameDidChangeNotification object:v];
    [center removeObserver:self name:NSViewBoundsDidChangeNotification object:v];
  }
  _observedViews = [NSMutableArray array];
  if (!_layoutTintClip && !_layoutTintReference) {
    return;
  }
  NSMutableArray<NSView*>* views = [NSMutableArray array];
  for (NSView* v = self; v; v = v.superview) {
    [views addObject:v];
  }
  if (_layoutTintReference) {
    [views addObject:_layoutTintReference];
  }
  for (NSView* v in views) {
    v.postsFrameChangedNotifications = YES;
    v.postsBoundsChangedNotifications = YES;
    for (NSNotificationName name : {NSViewFrameDidChangeNotification, NSViewBoundsDidChangeNotification}) {
      [center addObserver:self selector:@selector(geometryChanged:) name:name object:v];
    }
    [_observedViews addObject:v];
  }
}

- (void)geometryChanged:(NSNotification*)note {
  [self updateLayoutTintGeometry];
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self observeGeometry];
  [self updateLayoutTintGeometry];
}

- (void)viewDidMoveToSuperview {
  [super viewDidMoveToSuperview];
  [self observeGeometry];
}

- (void)viewWillDraw {
  [super viewWillDraw];
  [self updateLayoutTintGeometry];
}

- (void)setContentView:(NSView*)contentView {
  if (_contentView == contentView) {
    return;
  }
  [_contentView removeFromSuperview];
  _contentView = contentView;
  if (!contentView) {
    return;
  }
  contentView.translatesAutoresizingMaskIntoConstraints = YES;
  contentView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  contentView.frame = self.bounds;
  // Always a sibling above every glass / blur view, never the glass's own
  // contentView: content hosted inside NSGlassEffectView is composited with
  // the glass (tinted, dimmed, vibrancy-adapted). Above it, text and icons
  // render as plain opaque views over the glass background.
  [self addSubview:contentView];
}

- (void)layout {
  [super layout];
  _effect.frame = self.bounds;
  _clearEffect.frame = self.bounds;
  _blurView.frame = self.bounds;
  _contentView.frame = _contentView.superview.bounds;
  [self updateLayoutTintGeometry];
}

@end

#pragma mark - XNSelectableBoxView

// OKLab (Bjorn Ottosson) mixing for smooth gradients.
void XNSRGBToOKLab(double red, double green, double blue, double* lab) {
  auto dec = [](double v) { return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4); };
  double r = dec(red), g = dec(green), b = dec(blue);
  double l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  double m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  double s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  lab[0] = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
  lab[1] = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  lab[2] = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
}

static void XNToOKLab(NSColor* c, double lab[4]) {
  NSColor* x = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: c;
  XNSRGBToOKLab(x.redComponent, x.greenComponent, x.blueComponent, lab);
  lab[3] = x.alphaComponent;
}

static void OKLabToLinear(double L, double a, double b, double rgb[3]) {
  double l_ = L + 0.3963377774 * a + 0.2158037573 * b;
  double m_ = L - 0.1055613458 * a - 0.0638541728 * b;
  double s_ = L - 0.0894841775 * a - 1.2914855480 * b;
  double l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_;
  rgb[0] = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
  rgb[1] = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
  rgb[2] = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
}

double XNGamutLimit(double L, double a, double b, double upper) {
  if (L <= 0 || L >= 1) return 0;
  auto fits = [&](double scale) {
    double rgb[3];
    OKLabToLinear(L, a * scale, b * scale, rgb);
    constexpr double eps = 1e-5;
    for (double v : rgb) {
      if (v < -eps || v > 1 + eps) return false;
    }
    return true;
  };
  if (fits(upper)) return upper;
  double lo = 0;
  for (int i = 0; i < 20; ++i) {
    double mid = (lo + upper) / 2;
    (fits(mid) ? lo : upper) = mid;
  }
  return lo;
}

void XNOKLabToSRGB(double L, double a, double b, double* out) {
  double rgb[3];
  OKLabToLinear(L, a, b, rgb);
  for (int i = 0; i < 3; ++i) {
    double v = std::min(1.0, std::max(0.0, rgb[i]));
    out[i] = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055;
  }
}

static NSColor* XNFromOKLab(const double lab[4]) {
  double out[3];
  XNOKLabToSRGB(lab[0], lab[1], lab[2], out);
  return [NSColor colorWithSRGBRed:out[0] green:out[1] blue:out[2] alpha:lab[3]];
}

void XNGradientStops(NSColor* primary, NSColor* first, NSColor* last, CGFloat plateauStart,
                     NSArray<NSColor*>** colors, NSArray<NSNumber*>** locations) {
  constexpr int kSteps = 10;
  double a[4], p[4], z[4];
  XNToOKLab(first, a);
  XNToOKLab(primary, p);
  XNToOKLab(last, z);
  NSMutableArray<NSColor*>* cs = [NSMutableArray array];
  NSMutableArray<NSNumber*>* ls = [NSMutableArray array];
  for (int side = 0; side < 2; ++side) {
    const double* from = side ? p : a;
    const double* to = side ? z : p;
    for (int i = 0; i <= kSteps; ++i) {
      double u = (double)i / kSteps;
      double t = u * u * (3 - 2 * u);  // Smoothstep: no visible bands.
      double lab[4];
      for (int k = 0; k < 4; ++k) {
        lab[k] = from[k] + (to[k] - from[k]) * t;
      }
      [cs addObject:XNFromOKLab(lab)];
      double span = plateauStart;
      double loc = side ? (1 - plateauStart) + span * u : span * u;
      [ls addObject:@(loc)];
    }
  }
  *colors = cs;
  *locations = ls;
}

NSColor* XNPopupInkColor(CGFloat alpha) {
  static NSMutableDictionary<NSNumber*, NSColor*>* cache;
  if (!cache) {
    cache = [NSMutableDictionary dictionary];
  }
  NSColor* color = cache[@(alpha)];
  if (!color) {
    color = XNDynamicColor([NSColor.blackColor colorWithAlphaComponent:alpha],
                           [NSColor.whiteColor colorWithAlphaComponent:alpha]);
    cache[@(alpha)] = color;
  }
  return color;
}

NSColor* XNPopupSecondaryTextColor(void) {
  return XNPopupInkColor(0.8);
}

NSColor* XNPopupTertiaryTextColor(void) {
  return XNPopupInkColor(0.65);
}

NSColor* XNSecondaryTextColor(void) {
  return XNPopupTertiaryTextColor();
}

NSColor* XNPopupScrimColor(void) {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    // Light: white (lightens); dark: black (darkens).
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.35), XNRGBA(0, 0, 0, 0.35));
  });
  return color;
}

@implementation XNPopupScrimView

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.accessibilityElement = NO;
    [self applyColor];
  }
  return self;
}

- (void)applyColor {
  [(self.window ? self.window.effectiveAppearance : NSApp.effectiveAppearance)
      performAsCurrentDrawingAppearance:^{
    self.layer.backgroundColor = XNPopupScrimColor().CGColor;
  }];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self applyColor];
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self applyColor];
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;
}

+ (XNPopupScrimView*)showInHost:(NSView*)host belowView:(NSView*)sibling {
  XNPopupScrimView* scrim = [[XNPopupScrimView alloc] initWithFrame:host.bounds];
  scrim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  if (sibling.superview == host) {
    [host addSubview:scrim positioned:NSWindowBelow relativeTo:sibling];
  } else {
    [host addSubview:scrim positioned:NSWindowAbove relativeTo:nil];
  }
  [scrim fadeIn];
  return scrim;
}

- (void)fadeIn {
  self.alphaValue = 0;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.15;
    self.animator.alphaValue = 1;
  }];
}

+ (void)hide:(XNPopupScrimView*)scrim {
  if (!scrim.superview) {
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.15;
    scrim.animator.alphaValue = 0;
  }];
  // A run-loop timer, not the animation's completion block (needs the render
  // server, never the case off-screen).
  [scrim performSelector:@selector(removeFromSuperview) withObject:nil afterDelay:0.15];
}

@end

void XNApplyCommandBarMaterialToPopover(NSPopover* popover) {
  NSView* content = popover.contentViewController.view;
  NSView* frameView = content.superview;  // NSPopoverFrame.
  if (!content.window || !frameView) {
    return;
  }
  for (NSView* v in frameView.subviews) {
    if ([v.identifier isEqualToString:@"xn.popoverMaterial"]) {
      return;
    }
  }
  // The system background: the frame's own glass view (the first subview that
  // is not the content). The material goes right above it.
  NSView* system = nil;
  for (NSView* v in frameView.subviews) {
    if (v != content && ![content isDescendantOf:v] &&
        [NSStringFromClass(v.class) containsString:@"Glass"]) {
      system = v;
      break;
    }
  }
  CGFloat radius = 20;
  @try {
    NSNumber* r = [system valueForKey:@"cornerRadius"];
    if ([r isKindOfClass:NSNumber.class] && r.doubleValue > 1) {
      radius = r.doubleValue;
    }
  } @catch (NSException*) {
  }
  // The shared Xenon material: plain default glass (as the command bar), zero
  // origin, laid under the content. The system popover glass beneath it is
  // hidden so the two do not stack.
  const NSRect zero = NSMakeRect(0, 0, NSWidth(frameView.bounds), NSHeight(frameView.bounds));
  XNGlassView* material = [[XNGlassView alloc] initWithFrame:zero];
  material.cornerRadius = radius;
  material.identifier = @"xn.popoverMaterial";
  material.passthrough = YES;
  material.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  if (system) {
    [frameView addSubview:material positioned:NSWindowAbove relativeTo:system];
    system.hidden = YES;
  } else {
    [frameView addSubview:material positioned:NSWindowBelow relativeTo:content];
  }
}

BOOL XNLiquidGlassAvailable(void) {
  if (@available(macOS 26.0, *)) {
    return YES;
  }
  return NO;
}

@implementation XNSelectableBoxView {
  XNGlassView* _glass;
  XNGlassView* _restGlass;
  BOOL _glassPressed;
  BOOL _glassStyleClear;
  BOOL _restingGlass;
}

- (BOOL)glassStyleClear {
  return _glassStyleClear;
}

- (void)setGlassStyleClear:(BOOL)clear {
  _glassStyleClear = clear;
  _glass.glassStyleClear = clear;
  _restGlass.glassStyleClear = clear;
}

- (BOOL)restingGlass {
  return _restingGlass;
}

- (NSView*)restingGlassView {
  return _restGlass;
}

- (void)setRestingGlass:(BOOL)resting {
  _restingGlass = resting;
  if (!resting || _restGlass || !XNSelectableBoxView.usesGlassSelection) {
    _restGlass.hidden = !resting;
    return;
  }
  _restGlass = [[XNGlassView alloc] initWithFrame:self.bounds];
  _restGlass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  _restGlass.passthrough = YES;
  _restGlass.glassStyleClear = YES;
  _restGlass.cornerRadius = self.cornerRadius;
  // Faint at rest: the unselected tile is only a hint of glass; hover,
  // press and selection bloom the full glass above it.
  _restGlass.alphaValue = kXNRestGlassAlpha;
  [self addSubview:_restGlass positioned:NSWindowBelow relativeTo:nil];
}

+ (BOOL)usesGlassSelection {
  return XNLiquidGlassAvailable();
}

- (XNGlassView*)ensureGlass {
  if (!_glass && XNSelectableBoxView.usesGlassSelection) {
    _glass = [[XNGlassView alloc] initWithFrame:self.bounds];
    _glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _glass.passthrough = YES;
    _glass.glassStyleClear = _glassStyleClear;
    _glass.cornerRadius = self.cornerRadius;
    _glass.tintColor = _selectedTint;
    _glass.hidden = YES;
    if (_restGlass) {
      [self addSubview:_glass positioned:NSWindowAbove relativeTo:_restGlass];
    } else {
      [self addSubview:_glass positioned:NSWindowBelow relativeTo:nil];
    }
  }
  return _glass;
}

- (NSView*)selectionView {
  return _glass;
}

// Fades the highlight layer from |from| to |to|.
static void XNFadeLayer(CALayer* layer, float from, float to,
                        CFTimeInterval duration) {
  layer.opacity = to;
  CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"opacity"];
  a.fromValue = @(from);
  a.toValue = @(to);
  a.duration = duration;
  a.timingFunction =
      [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  [layer addAnimation:a forKey:@"xn.fade"];
}

static float XNShownOpacity(CALayer* layer) {
  return (layer.presentationLayer ?: layer).opacity;
}

// Shows the glass and fades it to 1 from what is on screen (0 when it was
// hidden). No-op when it is already heading to 1.
- (void)bloomGlassWithDuration:(CFTimeInterval)duration {
  [self ensureGlass];
  if (!_glass) {
    return;
  }
  _glass.wantsLayer = YES;
  BOOL wasHidden = _glass.hidden;
  _glass.hidden = NO;
  CALayer* layer = _glass.layer;
  if (!wasHidden && layer.opacity == 1) {
    return;
  }
  XNFadeLayer(layer, wasHidden ? 0 : XNShownOpacity(layer), 1, duration);
}

- (void)fadeOutGlassWithDuration:(CFTimeInterval)duration {
  if (!_glass || _glass.hidden) {
    return;
  }
  _glass.wantsLayer = YES;
  XNFadeLayer(_glass.layer, XNShownOpacity(_glass.layer), 0, duration);
  __weak XNSelectableBoxView* weakSelf = self;
  [NSTimer scheduledTimerWithTimeInterval:duration + 0.02
                                   repeats:NO
                                     block:^(NSTimer* timer) {
    XNSelectableBoxView* s = weakSelf;
    if (s && !s->_selected && !s->_glassPressed) {
      s->_glass.hidden = YES;
    }
  }];
}

- (void)pressShownDidChange:(BOOL)shown {
  if (!_glassOnPress || !self.window ||
      !XNSelectableBoxView.usesGlassSelection) {
    return;
  }
  _glassPressed = shown;
  CFTimeInterval d = XNPressDuration(self.pressStyle);
  if (shown) {
    [self bloomGlassWithDuration:d];
  } else if (!_selected) {
    [self fadeOutGlassWithDuration:d];
  }
}

- (void)resetInteractionState {
  [super resetInteractionState];
  if (_glassPressed) {
    _glassPressed = NO;
  }
  [_glass.layer removeAnimationForKey:@"xn.fade"];
  [self.layer removeAnimationForKey:@"xn.selfade"];
}

- (void)setSelectedImmediately:(BOOL)selected {
  _selected = selected;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (selected) {
    [self ensureGlass];
  }
  _glass.hidden = !selected;
  if (_glass) {
    _glass.wantsLayer = YES;
    [_glass.layer removeAnimationForKey:@"xn.fade"];
    _glass.layer.opacity = 1;
  }
  [CATransaction commit];
  self.needsDisplay = YES;
}

- (void)setSelected:(BOOL)selected {
  BOOL changed = _selected != selected;
  _selected = selected;
  if (!changed && self.window) {
    return;  // Never disturb an in-flight fade.
  }
  if (!self.window) {
    // Initial state / offscreen: no animation.
    if (selected) {
      [self ensureGlass];
    }
    _glass.hidden = !selected;
    _glass.wantsLayer = YES;
    [_glass.layer removeAnimationForKey:@"xn.fade"];
    _glass.layer.opacity = 1;
    return;
  }
  if (!XNSelectableBoxView.usesGlassSelection) {
    // Flat fill fallback: cross-fade the redrawn fill.
    CATransition* t = [CATransition animation];
    t.type = kCATransitionFade;
    t.duration = selected ? 0.2 : 0.15;
    t.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [self.layer addAnimation:t forKey:@"xn.selfade"];
    return;
  }
  if (selected) {
    [self bloomGlassWithDuration:0.2];
  } else if (!_glassPressed) {
    [self fadeOutGlassWithDuration:0.15];
  }
}

- (void)fadeInSelection {
  if (!_selected) {
    return;
  }
  if (!XNSelectableBoxView.usesGlassSelection) {
    CATransition* t = [CATransition animation];
    t.type = kCATransitionFade;
    t.duration = 0.2;
    t.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [self.layer addAnimation:t forKey:@"xn.selfade"];
    return;
  }
  [self ensureGlass];
  _glass.wantsLayer = YES;
  _glass.hidden = NO;
  XNFadeLayer(_glass.layer, 0, 1, 0.2);
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
  [super setCornerRadius:cornerRadius];
  _glass.cornerRadius = cornerRadius;
  _restGlass.cornerRadius = cornerRadius;
}

- (void)setSelectedTint:(NSColor*)tint {
  _selectedTint = tint;
  _glass.tintColor = tint;
}

@end

#pragma mark - XNFadingLabel

@implementation XNFadingLabel {
  NSTextField* _label;
  CAGradientLayer* _mask;
  // The label's measured size: NSTextField re-measures (NSCell, string
  // cache) on every call, and every row asks on each constraint / layout
  // pass (200 rows: ~35% of a sidebar update). Invalidated by text / font.
  NSSize _textSize;
  BOOL _textSizeValid;
}

- (NSSize)measuredTextSize {
  if (!_textSizeValid) {
    _textSize = _label.intrinsicContentSize;
    _textSizeValid = YES;
  }
  return _textSize;
}

- (instancetype)initWithText:(NSString*)text
                        font:(NSFont*)font
                       color:(NSColor*)color {
  if ((self = [super initWithFrame:NSZeroRect])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.layer.masksToBounds = YES;
    _fadeLength = 24;
    _label = [NSTextField labelWithString:text];
    _label.font = font;
    _label.textColor = color;
    _label.lineBreakMode = NSLineBreakByClipping;
    _label.translatesAutoresizingMaskIntoConstraints = YES;
    [self addSubview:_label];
    [self setContentHuggingPriority:1
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:1
                                   forOrientation:
                                       NSLayoutConstraintOrientationHorizontal];
  }
  return self;
}

- (NSSize)intrinsicContentSize {
  return NSMakeSize(NSViewNoIntrinsicMetric, ceil([self measuredTextSize].height));
}

- (NSString*)stringValue {
  return _label.stringValue;
}

- (void)setStringValue:(NSString*)value {
  if ([_label.stringValue isEqualToString:value]) {
    return;
  }
  _label.stringValue = value;
  _textSizeValid = NO;
  self.needsLayout = YES;
}

- (NSFont*)font {
  return _label.font;
}

- (void)setFont:(NSFont*)font {
  if ([_label.font isEqual:font]) {
    return;  // Rows re-apply their style on every sidebar reload.
  }
  _label.font = font;
  _textSizeValid = NO;
  [self invalidateIntrinsicContentSize];
  self.needsLayout = YES;
}

- (NSColor*)textColor {
  return _label.textColor;
}

- (void)setTextColor:(NSColor*)color {
  if ([_label.textColor isEqual:color]) {
    return;
  }
  _label.textColor = color;
}

// Clicks on a row's title should work on an inactive window too, like the
// row itself (the plain NSView default would swallow the first click).
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return [self.superview acceptsFirstMouse:event];
}

- (void)setFadeLength:(CGFloat)length {
  _fadeLength = length;
  self.needsLayout = YES;
}

- (void)layout {
  [super layout];
  NSSize text = [self measuredTextSize];
  CGFloat w = NSWidth(self.bounds);
  CGFloat h = NSHeight(self.bounds);
  // Allow ~2pt for glyph overhang / right side bearing past the measured width.
  _label.frame = NSMakeRect(0, round((h - text.height) / 2), ceil(text.width) + 2,
                            ceil(text.height));
  _fading = ceil(text.width) > w + 0.5 && w > 0;
  // Only clip (and fade) when the text truly overflows; otherwise let the last
  // glyph's overhang draw.
  self.layer.masksToBounds = _fading;

  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (!_fading) {
    self.layer.mask = nil;
  } else {
    if (!_mask) {
      _mask = [CAGradientLayer layer];
      _mask.startPoint = CGPointMake(0, 0.5);
      _mask.endPoint = CGPointMake(1, 0.5);
      _mask.colors = @[
        (id)NSColor.blackColor.CGColor, (id)NSColor.blackColor.CGColor,
        (id)NSColor.clearColor.CGColor
      ];
    }
    CGFloat start = MAX(0, (w - _fadeLength) / w);
    _mask.locations = @[ @0, @(start), @1 ];
    _mask.frame = self.bounds;
    self.layer.mask = _mask;
  }
  [CATransaction commit];
}

@end

#pragma mark - XNIconButton

@implementation XNIconButton {
  NSTrackingArea* _trackingArea;
  BOOL _hovered;
  // The symbol currently shown (name + size), so an identical -setSymbol: is
  // a no-op instead of a new image and a redraw.
  NSString* _shownSymbol;
  CGFloat _shownSymbolSize;
  NSString* _axLabel;
}

// VoiceOver: an icon-only button reads its explicit label, else its tooltip
// ("Downloads"), never the SF Symbol name the image carries.
- (NSString*)accessibilityLabel {
  if (_axLabel.length) {
    return _axLabel;
  }
  return self.toolTip.length ? self.toolTip : [super accessibilityLabel];
}

- (void)setAccessibilityLabel:(NSString*)label {
  _axLabel = [label copy];
}

- (NSAccessibilityRole)accessibilityRole {
  return NSAccessibilityButtonRole;
}

+ (instancetype)buttonWithSymbol:(NSString*)symbol
                       pointSize:(CGFloat)pointSize
                           alpha:(CGFloat)alpha
                          target:(id)target
                          action:(SEL)action {
  XNIconButton* button = [[self alloc] initWithFrame:NSZeroRect];
  [button setSymbol:symbol pointSize:pointSize];
  button.enabledTint = [XNTheme textWithAlpha:alpha];
  button.target = target;
  button.action = action;
  button.toolTip = symbol;
  return button;
}

+ (instancetype)buttonWithImage:(NSImage*)image
                         target:(id)target
                         action:(SEL)action {
  XNIconButton* button = [[self alloc] initWithFrame:NSZeroRect];
  button.image = image;
  button.target = target;
  button.action = action;
  return button;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.bordered = NO;
    self.title = @"";
    self.imagePosition = NSImageOnly;
    self.imageScaling = NSImageScaleNone;
    [self setButtonType:NSButtonTypeMomentaryChange];
    self.wantsLayer = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _diameter = 32;
    _enabledTint = [XNTheme textWithAlpha:0.75];
    _disabledTint = [XNTheme textWithAlpha:0.35];
    self.contentTintColor = _enabledTint;
    XNActivate(@[
      [self.widthAnchor constraintEqualToConstant:32],
      [self.heightAnchor constraintEqualToConstant:32],
    ]);
  }
  return self;
}

- (void)setDiameter:(CGFloat)diameter {
  _diameter = diameter;
  [self updateSizeConstraints];
}

- (void)setPillHeight:(CGFloat)height {
  _pillHeight = height;
  [self updateSizeConstraints];
}

- (void)updateSizeConstraints {
  for (NSLayoutConstraint* c in self.constraints) {
    if (c.firstItem != self || c.secondItem) {
      continue;
    }
    if (c.firstAttribute == NSLayoutAttributeWidth) {
      c.constant = _diameter;
    } else if (c.firstAttribute == NSLayoutAttributeHeight) {
      c.constant = _pillHeight > 0 ? _pillHeight : _diameter;
    }
  }
}

- (void)setSymbol:(NSString*)symbol pointSize:(CGFloat)pointSize {
  if (self.image && _shownSymbol && [_shownSymbol isEqualToString:symbol] &&
      _shownSymbolSize == pointSize) {
    return;
  }
  NSImage* image = [XNTheme symbol:symbol
                         pointSize:pointSize
                            weight:NSFontWeightMedium];
  [image setTemplate:YES];
  self.image = image;
  _shownSymbol = [symbol copy];  // After -setImage: clears it.
  _shownSymbolSize = pointSize;
}

- (void)setImage:(NSImage*)image {
  if (image == self.image) {
    return;
  }
  if (image != self.image) {
    _shownSymbol = nil;  // Not a symbol we set (or a new one is coming).
  }
  [super setImage:image];
}

- (void)setEnabledTint:(NSColor*)tint {
  if (tint == _enabledTint || [tint isEqual:_enabledTint]) {
    return;
  }
  _enabledTint = tint;
  [self refreshTint];
}

- (void)setDisabledTint:(NSColor*)tint {
  if (tint == _disabledTint || [tint isEqual:_disabledTint]) {
    return;
  }
  _disabledTint = tint;
  [self refreshTint];
}

- (void)setEnabled:(BOOL)enabled {
  // Redraw only when the state really changes (toolbar reloads set it on
  // every model change).
  if (enabled == self.enabled) {
    return;
  }
  [super setEnabled:enabled];
  if (!enabled) {
    _hovered = NO;
  }
  [self refreshTint];
  self.needsDisplay = YES;
}

- (void)refreshTint {
  NSColor* tint = self.enabled ? _enabledTint : _disabledTint;
  if (tint != self.contentTintColor && ![tint isEqual:self.contentTintColor]) {
    self.contentTintColor = tint;
  }
}

// The frame is the pill: no NSButton alignment insets (which made a 22pt
// button 27pt tall).
- (NSEdgeInsets)alignmentRectInsets {
  return NSEdgeInsetsZero;
}

// Browser chrome acts on the first click even when the window is inactive
// (NSButton's default swallows it as an activation click).
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_trackingArea) {
    [self removeTrackingArea:_trackingArea];
  }
  _trackingArea = [[NSTrackingArea alloc]
      initWithRect:NSZeroRect
           options:NSTrackingMouseEnteredAndExited |
                   NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent*)event {
  _hovered = self.enabled && !XNEventCoveredByOtherView(self, event);
  self.needsDisplay = YES;
}

- (void)mouseExited:(NSEvent*)event {
  _hovered = NO;
  self.needsDisplay = YES;
}

- (void)setSquircleRadius:(CGFloat)radius {
  _squircleRadius = radius;
  [self updatePill];
}

- (void)updatePill {
  if (_squircleRadius <= 0) {
    self.layer.backgroundColor = nil;
    return;
  }
  self.layer.cornerRadius = _squircleRadius;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  // The glyph follows the foreground appearance; the pill is a surface.
  [self.xn_systemDrawingAppearance performAsCurrentDrawingAppearance:^{
    NSColor* fill = nil;
    if (self.cell.highlighted) {
      fill = [XNTheme textWithAlpha:0.12];
    } else if (self->_hovered) {
      fill = [XNTheme iconHoverFill];
    }
    self.layer.backgroundColor = fill ? fill.CGColor : nil;
  }];
}

- (BOOL)xn_isForegroundLeaf {
  return YES;
}

- (void)xn_foregroundDidChange {
  self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
  [self updatePill];
  if ((_hovered || self.cell.highlighted) && _squircleRadius <= 0) {
    [self.xn_systemDrawingAppearance performAsCurrentDrawingAppearance:^{
      NSColor* fill = self.cell.highlighted ? [XNTheme textWithAlpha:0.12]
                                            : [XNTheme iconHoverFill];
      [fill setFill];
      NSRect r = self.bounds;
      CGFloat radius = MIN(NSWidth(r), NSHeight(r)) / 2;
      [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius]
          fill];
    }];
  }
  [super drawRect:dirtyRect];
}

@end


#pragma mark - XNLoadingBarView

const CGFloat kXNLoadingBarHeight = 10;
const CGFloat kXNLoadingBarLineHeight = 1.5;
const NSTimeInterval kXNLoadingBarFadeDuration = 0.3;

namespace {
constexpr CGFloat kGlowDiameter = 10;  // 5pt radius
constexpr CGFloat kTailLength = 36;
constexpr double kMinShownProgress = 0.05;
}  // namespace

@implementation XNLoadingBarView {
  CALayer* _base;
  CAGradientLayer* _tail;
  CAGradientLayer* _tailGlow;
  CAGradientLayer* _glow;
  CALayer* _core;
  __weak id _key;
  NSTimer* _timer;
  CFTimeInterval _lastTick;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.masksToBounds = YES;
    self.hidden = YES;
    _fadeAlpha = 1;
    _base = [CALayer layer];
    _tailGlow = [CAGradientLayer layer];
    _tail = [CAGradientLayer layer];
    _glow = [CAGradientLayer layer];
    _core = [CALayer layer];
    for (CAGradientLayer* g in @[ _tailGlow, _tail ]) {
      g.startPoint = CGPointMake(0, 0.5);
      g.endPoint = CGPointMake(1, 0.5);
    }
    _glow.type = kCAGradientLayerRadial;
    _glow.startPoint = CGPointMake(0.5, 0.5);
    _glow.endPoint = CGPointMake(1, 1);
    _glow.locations = @[ @0, @0.25, @1 ];
    _core.cornerRadius = 1.5;
    for (CALayer* l in @[ _base, _tailGlow, _tail, _glow, _core ]) {
      [self.layer addSublayer:l];
    }
    [self updateColors];
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;  // Never intercepts clicks.
}

- (void)dealloc {
  [_timer invalidate];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self updateColors];
}

// The Space's first colour (else the accent), kept readable against the
// strip: in dark appearance it is lightened to a luminance of at least 0.45,
// in light appearance darkened to at most 0.72 (a blend toward white / black,
// hue kept). The default accent is lighter in dark mode as before.
- (NSColor*)renderedColor {
  __block NSColor* result = nil;
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    BOOL dark = XNIsDarkAppearance(nil);
    NSColor* custom = [self->_barColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (custom) {
      auto lum = [](NSColor* c) {
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent;
      };
      NSColor* c = custom;
      for (int i = 0; i < 12; ++i) {
        const CGFloat l = lum(c);
        if (dark && l < 0.45) {
          c = [c blendedColorWithFraction:0.12 ofColor:NSColor.whiteColor];
        } else if (!dark && l > 0.72) {
          c = [c blendedColorWithFraction:0.12 ofColor:NSColor.blackColor];
        } else {
          break;
        }
      }
      result = c;
      return;
    }
    NSColor* accent = [XNTheme.accent
        colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor* c = dark ? [accent blendedColorWithFraction:0.35
                                                 ofColor:NSColor.whiteColor]
                      : accent;
    result = c ?: XNTheme.accent;
  }];
  return result;
}

- (void)setBarColor:(NSColor*)color {
  _barColor = color;
  [self updateColors];
}

- (void)updateColors {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSColor* c = [self renderedColor];
    auto with = [&](CGFloat a) {
      return (id)[c colorWithAlphaComponent:a].CGColor;
    };
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self->_base.backgroundColor = [c colorWithAlphaComponent:0.5].CGColor;
    self->_tail.colors = @[ with(0), with(1) ];
    self->_tailGlow.colors = @[ with(0), with(0.3) ];
    self->_glow.colors = @[ with(1), with(0.6), with(0) ];
    self->_core.backgroundColor =
        [[c blendedColorWithFraction:0.6 ofColor:NSColor.whiteColor]
            colorWithAlphaComponent:1].CGColor;
    [CATransaction commit];
  }];
}

- (CGFloat)headX {
  return std::round(_displayedProgress * NSWidth(self.bounds) * 2) / 2;
}

- (NSRect)lineRect {
  // Along the bottom edge of the view (the strip's bottom edge).
  return NSMakeRect(0, NSHeight(self.bounds) - kXNLoadingBarLineHeight,
                    self.headX, kXNLoadingBarLineHeight);
}

- (NSPoint)headCenter {
  return NSMakePoint(self.headX, NSMidY(self.lineRect));
}

- (void)layout {
  [super layout];
  [self applyState];
}

- (void)applyState {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  const CGFloat H = NSHeight(self.bounds);
  const CGFloat hx = self.headX;
  const CGFloat lh = kXNLoadingBarLineHeight;
  const CGFloat tl = MIN(hx, kTailLength);
  const BOOL flipped = self.layer.isGeometryFlipped;
  // |y| is in view coordinates (y down); layers may be y-up.
  auto rect = [&](CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    return CGRectMake(x, flipped ? y : H - y - h, w, h);
  };
  const CGFloat lineY = H - lh;
  const CGFloat midY = lineY + lh / 2;
  _base.frame = rect(0, lineY, hx, lh);
  _tail.frame = rect(hx - tl, lineY, tl, lh);
  const CGFloat tg = 4;  // Soft halo around the tail.
  _tailGlow.frame = rect(hx - tl, midY - tg / 2, tl, tg);
  _tailGlow.cornerRadius = tg / 2;
  _glow.frame = rect(hx - kGlowDiameter / 2, midY - kGlowDiameter / 2,
                     kGlowDiameter, kGlowDiameter);
  _core.frame = rect(hx - 1.5, midY - 1.5, 3, 3);
  self.alphaValue = _fadeAlpha;
  self.hidden = !_active || _suppressed;
  [CATransaction commit];
}

- (void)deactivate {
  _active = NO;
  _finishing = NO;
  _displayedProgress = _targetProgress = 0;
  _fadeAlpha = 1;
  [_timer invalidate];
  _timer = nil;
  [self applyState];
}

- (void)startTimerIfNeeded {
  if (_timer || self.manualStepping || !_active) {
    return;
  }
  _lastTick = CACurrentMediaTime();
  _timer = XNCommonTimer(self, 1.0 / 60, YES, ^(XNLoadingBarView* strong, NSTimer*) {
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = MIN(now - strong->_lastTick, 0.1);
    strong->_lastTick = now;
    [strong stepBy:dt];
  });
}

- (void)showLoading:(BOOL)loading progress:(double)progress forKey:(id)key {
  progress = MIN(MAX(progress, 0), 1);
  const BOOL keyChanged = key != _key;
  _key = key;
  if (keyChanged) {  // Tab switch: show that tab's state at once.
    if (!loading) {
      [self deactivate];
      return;
    }
    _active = YES;
    _finishing = NO;
    _fadeAlpha = 1;
    _displayedProgress = _targetProgress = MAX(progress, kMinShownProgress);
    [self applyState];
    [self startTimerIfNeeded];
    return;
  }
  if (loading) {
    if (!_active || _finishing) {  // A new load: start over.
      _active = YES;
      _finishing = NO;
      _fadeAlpha = 1;
      _displayedProgress = 0;
      _targetProgress = 0;
    }
    _targetProgress = MAX(_targetProgress, MAX(progress, kMinShownProgress));
    [self applyState];
    [self startTimerIfNeeded];
  } else if (_active && !_finishing) {
    _finishing = YES;
    _targetProgress = 1;
    [self startTimerIfNeeded];
  }
}

- (void)stepBy:(NSTimeInterval)dt {
  if (!_active || dt <= 0) {
    return;
  }
  const BOOL wasAtEnd = _displayedProgress >= 1;
  const double delta = _targetProgress - _displayedProgress;
  if (delta > 0) {
    // Exponential glide with a minimum speed so it always arrives.
    const double glide = delta * (1 - std::exp(-5 * dt));
    const double minimum = MIN(delta, (_finishing ? 1.8 : 0.06) * dt);
    _displayedProgress += MAX(glide, minimum);
  }
  if (_finishing && !wasAtEnd && _displayedProgress >= 0.9995) {
    _displayedProgress = 1;  // Arrived: the fade starts on the next step.
    [self applyState];
    return;
  }
  if (_finishing && wasAtEnd) {
    _fadeAlpha -= dt / kXNLoadingBarFadeDuration;
    if (_fadeAlpha <= 0) {
      [self deactivate];
      return;
    }
  }
  [self applyState];
  if (!_finishing && std::abs(_targetProgress - _displayedProgress) < 1e-4) {
    [_timer invalidate];  // Settled until the next update.
    _timer = nil;
  }
}

- (void)setSuppressed:(BOOL)suppressed {
  _suppressed = suppressed;
  [self applyState];
}

- (void)setManualStepping:(BOOL)manualStepping {
  _manualStepping = manualStepping;
  if (manualStepping) {
    [_timer invalidate];
    _timer = nil;
  }
}

@end

#pragma mark - XNBackdropWashView

@implementation XNBackdropWashView {
  NSArray<CAGradientLayer*>* _pools;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
    NSMutableArray* pools = [NSMutableArray array];
    // Top-left (under the sidebar's top), top-right (the strip), bottom-left.
    const CGPoint centers[3] = {{0.06, 0.96}, {0.82, 1.0}, {0.04, 0.08}};
    for (int i = 0; i < 3; ++i) {
      CAGradientLayer* g = [CAGradientLayer layer];
      g.type = kCAGradientLayerRadial;
      g.locations = @[ @0, @0.5, @1 ];
      g.startPoint = centers[i];
      g.endPoint = CGPointMake(centers[i].x + 0.75, centers[i].y + 0.75);
      [self.layer addSublayer:g];
      [pools addObject:g];
    }
    _pools = pools;
    [self applyColors];
  }
  return self;
}
- (BOOL)isFlipped {
  return NO;
}
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
- (void)applyColors {
  const BOOL dark = XNIsDarkAppearance(self.effectiveAppearance);
  NSArray<NSColor*>* colors =
      dark ? @[ XNRGBA(72, 92, 160, 0.42), XNRGBA(122, 74, 128, 0.34),
                XNRGBA(46, 112, 112, 0.30) ]
           : @[ XNRGBA(170, 192, 240, 0.55), XNRGBA(232, 186, 216, 0.45),
                XNRGBA(178, 224, 212, 0.45) ];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSUInteger i = 0; i < _pools.count; ++i) {
    NSColor* c = colors[i];
    _pools[i].colors = @[
      (id)c.CGColor,
      (id)[c colorWithAlphaComponent:c.alphaComponent * 0.45].CGColor,
      (id)[c colorWithAlphaComponent:0].CGColor
    ];
  }
  [CATransaction commit];
}
- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self applyColors];
}
- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (CALayer* l in _pools) {
    l.frame = self.layer.bounds;
  }
  [CATransaction commit];
}
@end

#pragma mark - XNEdgeFadeTextField

@implementation XNEdgeFadeTextField {
  CAGradientLayer* _fadeMask;
  __weak NSTextView* _observedEditor;
  BOOL _updateQueued;
  NSColor* _caretColor;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    [self xn_setUpEdgeFade];
  }
  return self;
}

- (void)xn_setUpEdgeFade {
  _fadeLength = 28;
  self.wantsLayer = YES;
  self.usesSingleLineMode = YES;
  self.maximumNumberOfLines = 1;
  self.lineBreakMode = NSLineBreakByClipping;
  self.cell.wraps = NO;
  self.cell.scrollable = YES;
}

- (NSColor*)caretColor {
  return _caretColor;
}

- (void)setCaretColor:(NSColor*)color {
  if (_caretColor == color || [_caretColor isEqual:color]) {
    return;
  }
  _caretColor = color;
  [self applyCaretColor];
}

// The field editor is shared by every field of the window: colour it while
// this field edits, put the system colour back when it stops.
- (void)applyCaretColor {
  NSTextView* editor = [self.currentEditor isKindOfClass:NSTextView.class]
                           ? (NSTextView*)self.currentEditor
                           : nil;
  if (!editor) {
    return;
  }
  NSColor* want = _caretColor ?: NSColor.textInsertionPointColor;
  if (![editor.insertionPointColor isEqual:want]) {
    editor.insertionPointColor = want;
  }
  // Text selection: a tint of the same colour (readable on light and dark).
  NSDictionary* attrs = _caretColor
      ? @{NSBackgroundColorAttributeName : [_caretColor colorWithAlphaComponent:0.35],
          NSForegroundColorAttributeName : NSColor.textColor}
      : @{NSBackgroundColorAttributeName : NSColor.selectedTextBackgroundColor,
          NSForegroundColorAttributeName : NSColor.selectedTextColor};
  if (![editor.selectedTextAttributes isEqualToDictionary:attrs]) {
    editor.selectedTextAttributes = attrs;
  }
}

- (void)setFadeLength:(CGFloat)fadeLength {
  _fadeLength = fadeLength;
  [self updateEdgeFade];
}

- (void)setStringValue:(NSString*)stringValue {
  [super setStringValue:stringValue];
  [self queueEdgeFadeUpdate];
}

- (void)setFont:(NSFont*)font {
  [super setFont:font];
  [self queueEdgeFadeUpdate];
}

- (void)layout {
  [super layout];
  [self updateEdgeFade];
}

- (void)textDidBeginEditing:(NSNotification*)note {
  [super textDidBeginEditing:note];
  [self applyCaretColor];
  [self observeEditor];
  [self queueEdgeFadeUpdate];
}

- (void)textDidChange:(NSNotification*)note {
  [super textDidChange:note];
  [self observeEditor];
  [self queueEdgeFadeUpdate];
}

- (void)textDidEndEditing:(NSNotification*)note {
  // Back to the system colour for the next field using the shared editor.
  if ([self.currentEditor isKindOfClass:NSTextView.class]) {
    NSTextView* editor = (NSTextView*)self.currentEditor;
    editor.insertionPointColor = NSColor.textInsertionPointColor;
    editor.selectedTextAttributes = @{
      NSBackgroundColorAttributeName : NSColor.selectedTextBackgroundColor,
      NSForegroundColorAttributeName : NSColor.selectedTextColor
    };
  }
  [super textDidEndEditing:note];
  [self stopObservingEditor];
  [self queueEdgeFadeUpdate];
}

- (BOOL)becomeFirstResponder {
  BOOL ok = [super becomeFirstResponder];
  [self applyCaretColor];
  [self observeEditor];
  [self queueEdgeFadeUpdate];
  return ok;
}

// The field editor scrolls inside its clip view (caret moves, selection,
// typing at the end): follow its selection and the clip view's bounds.
- (void)observeEditor {
  NSTextView* editor = [self.currentEditor isKindOfClass:NSTextView.class] ? (NSTextView*)self.currentEditor : nil;
  if (!editor || editor == _observedEditor) {
    return;
  }
  [self stopObservingEditor];
  _observedEditor = editor;
  NSNotificationCenter* nc = NSNotificationCenter.defaultCenter;
  [nc addObserver:self
         selector:@selector(editorMoved:)
             name:NSTextViewDidChangeSelectionNotification
           object:editor];
  if ([editor.superview isKindOfClass:NSClipView.class]) {
    editor.superview.postsBoundsChangedNotifications = YES;
    [nc addObserver:self
           selector:@selector(editorMoved:)
               name:NSViewBoundsDidChangeNotification
             object:editor.superview];
  }
}

- (void)stopObservingEditor {
  NSTextView* editor = _observedEditor;
  if (!editor) {
    return;
  }
  NSNotificationCenter* nc = NSNotificationCenter.defaultCenter;
  [nc removeObserver:self name:NSTextViewDidChangeSelectionNotification object:editor];
  if (editor.superview) {
    [nc removeObserver:self name:NSViewBoundsDidChangeNotification object:editor.superview];
  }
  _observedEditor = nil;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)editorMoved:(NSNotification*)note {
  [self queueEdgeFadeUpdate];
}

// After the field editor has scrolled to the caret (it does so after the
// change that triggered us).
- (void)queueEdgeFadeUpdate {
  [self updateEdgeFade];
  if (_updateQueued) {
    return;
  }
  _updateQueued = YES;
  __weak XNEdgeFadeTextField* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNEdgeFadeTextField* s = weakSelf;
    if (s) {
      s->_updateQueued = NO;
      [s updateEdgeFade];
    }
  });
}

// The field editor's text layer is taller than the field (26.5 pt in a 21 pt
// field) and its clip view reaches 3 pt past the field on every side; the
// layer's bottom edge showed as a 1 px grey line under the text, exactly as
// wide as the text. Clip the editor to the field's own bounds.
- (void)trimEditorOverhang {
  NSTextView* editor = [self.currentEditor isKindOfClass:NSTextView.class] ? (NSTextView*)self.currentEditor : nil;
  NSView* clip = editor.superview;
  if (!editor || ![clip isKindOfClass:NSClipView.class]) {
    return;
  }
  clip.wantsLayer = YES;
  NSRect rect = [clip convertRect:self.bounds fromView:self];
  CALayer* mask = clip.layer.mask;
  if (!mask) {
    mask = [CALayer layer];
    mask.backgroundColor = NSColor.blackColor.CGColor;
  }
  if (!NSEqualRects(mask.frame, rect) || clip.layer.mask != mask) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = rect;
    clip.layer.mask = mask;
    [CATransaction commit];
  }
}

- (void)updateEdgeFade {
  [self trimEditorOverhang];
  BOOL leading = NO, trailing = NO;
  const CGFloat width = NSWidth(self.bounds);
  NSTextView* editor = [self.currentEditor isKindOfClass:NSTextView.class] ? (NSTextView*)self.currentEditor : nil;
  if (editor && [editor.superview isKindOfClass:NSClipView.class]) {
    NSRect visible = editor.superview.bounds;
    [editor.layoutManager ensureLayoutForTextContainer:editor.textContainer];
    NSRect used = [editor.layoutManager usedRectForTextContainer:editor.textContainer];
    const CGFloat contentRight = NSMinX(editor.frame) + editor.textContainerInset.width +
                                 editor.textContainer.lineFragmentPadding + NSMaxX(used);
    leading = NSMinX(visible) > 0.5;
    trailing = contentRight - NSMaxX(visible) > 0.5;
  } else if (self.stringValue.length && width > 0) {
    NSRect title = [self.cell titleRectForBounds:self.bounds];
    trailing = self.attributedStringValue.size.width > NSWidth(title) + 0.5;
  }
  const CGFloat f = width > 0 ? MIN(_fadeLength, width / 3) / width : 0;
  if (leading == _fadesLeadingEdge && trailing == _fadesTrailingEdge &&
      (!_fadeMask || CGRectEqualToRect(_fadeMask.frame, self.layer.bounds))) {
    return;
  }
  _fadesLeadingEdge = leading;
  _fadesTrailingEdge = trailing;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (!leading && !trailing) {
    self.layer.mask = nil;
    _fadeMask = nil;
  } else {
    if (!_fadeMask) {
      _fadeMask = [CAGradientLayer layer];
      _fadeMask.startPoint = CGPointMake(0, 0.5);
      _fadeMask.endPoint = CGPointMake(1, 0.5);
    }
    id clear = (id)NSColor.clearColor.CGColor;
    id black = (id)NSColor.blackColor.CGColor;
    _fadeMask.colors = @[ leading ? clear : black, black, black, trailing ? clear : black ];
    _fadeMask.locations = @[ @0, @(f), @(1 - f), @1 ];
    _fadeMask.frame = self.layer.bounds;
    self.layer.mask = _fadeMask;
  }
  [CATransaction commit];
}

@end

