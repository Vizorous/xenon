// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_view.h"

#import <QuartzCore/QuartzCore.h>

#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {

constexpr NSInteger kStepCount = 4;
constexpr CGFloat kPrivacyRowHeight = 58;
constexpr NSInteger kPrivacyRowCount = 4;
constexpr CGFloat kMarkIntroSize = 232;
constexpr CGFloat kMarkIntroRadius = 78;
constexpr CGFloat kMarkSmallSize = 72;
constexpr CGFloat kMarkSmallRadius = 24;
constexpr CGFloat kCardWidth = 556;
constexpr CGFloat kCardPadding = 28;
constexpr CGFloat kTileHeight = 150;
constexpr CGFloat kTileGap = 16;
constexpr CGFloat kButtonHeight = 46;

NSColor* White(CGFloat a) {
  return [NSColor colorWithWhite:1 alpha:a];
}

// Runs |block| after |delay| on the main run loop (a timer, so a spun test
// run loop stays alive until it fires).
void After(NSTimeInterval delay, void (^block)(void)) {
  [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer*) {
    block();
  }];
}

// Frame-positioned label (XNLabel is for constraints).
NSTextField* WLabel(NSString* text, NSFont* font, NSColor* color) {
  NSTextField* label = XNLabel(text, font, color);
  label.translatesAutoresizingMaskIntoConstraints = YES;
  return label;
}

CGColorRef CG(uint32_t hex, CGFloat alpha) {
  return XNHex(hex, alpha).CGColor;
}

// Soft round sprite for the drifting motes.
CGImageRef MoteImage() {
  static CGImageRef image = nullptr;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const size_t size = 32;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(nullptr, size, size, 8, 0, space,
                                             kCGImageAlphaPremultipliedLast);
    CGFloat comps[] = {1, 1, 1, 1, 1, 1, 1, 0};
    CGFloat locs[] = {0, 1};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, comps, locs, 2);
    CGContextDrawRadialGradient(ctx, gradient, CGPointMake(size / 2, size / 2), 0,
                                CGPointMake(size / 2, size / 2), size / 2, 0);
    image = CGBitmapContextCreateImage(ctx);
    CGGradientRelease(gradient);
    CGContextRelease(ctx);
    CGColorSpaceRelease(space);
  });
  return image;
}

CAGradientLayer* RadialLayer(NSArray* colors, NSArray<NSNumber*>* locations, CGFloat size) {
  CAGradientLayer* layer = [CAGradientLayer layer];
  layer.type = kCAGradientLayerRadial;
  layer.colors = colors;
  layer.locations = locations;
  layer.startPoint = CGPointMake(0.5, 0.5);
  layer.endPoint = CGPointMake(1, 1);
  layer.bounds = CGRectMake(0, 0, size, size);
  return layer;
}


// Eases with a small overshoot at the end (the pane settles like liquid).
CGFloat EaseOutBack(CGFloat t) {
  const CGFloat c1 = 1.15, c3 = c1 + 1;
  const CGFloat u = t - 1;
  return 1 + c3 * u * u * u + c1 * u * u;
}

CGFloat EaseOutCubic(CGFloat t) {
  const CGFloat u = 1 - t;
  return 1 - u * u * u;
}

// Calls |step| with 0...1 every frame for |duration| seconds (a timer, so a
// spun test run loop drives it), then |done|.
void Animate(NSTimeInterval duration, void (^step)(CGFloat t), void (^done)(void)) {
  const CFTimeInterval start = CACurrentMediaTime();
  [NSTimer scheduledTimerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer* timer) {
    const CGFloat t = duration <= 0 ? 1 : MIN(1, (CACurrentMediaTime() - start) / duration);
    step(t);
    if (t >= 1) {
      [timer invalidate];
      if (done) {
        done();
      }
    }
  }];
}

}  // namespace


// ---------------------------------------------------------------------------
// The X mark drawn as liquid glass: a bright gradient body, a specular sheen
// across the top, a thin rim and a soft glow, all clipped to one X path.
// ---------------------------------------------------------------------------

@interface XNWelcomeGlyphView : NSView
// Hides the glyph (a pin-point mask); -revealWithDuration: grows it open.
- (void)prepareReveal;
- (void)revealWithDuration:(NSTimeInterval)duration;
- (void)showAtOnce;
@end

@implementation XNWelcomeGlyphView {
  CAShapeLayer* _glow;
  CAGradientLayer* _fill;
  CAShapeLayer* _fillMask;
  CAGradientLayer* _sheen;
  CAShapeLayer* _sheenMask;
  CAShapeLayer* _rim;
  CAShapeLayer* _reveal;
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (!self) {
    return nil;
  }
  self.wantsLayer = YES;
  self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  _glow = [CAShapeLayer layer];
  _glow.fillColor = CG(0x8FA0FF, 0.02);
  _glow.shadowColor = CG(0x8FA0FF, 1);
  _glow.shadowOpacity = 0.85;
  _glow.shadowRadius = 14;
  _glow.shadowOffset = CGSizeZero;
  [self.layer addSublayer:_glow];

  _fill = [CAGradientLayer layer];
  _fill.startPoint = CGPointMake(0.5, 1);
  _fill.endPoint = CGPointMake(0.5, 0);
  _fill.colors = @[ (__bridge id)CG(0xFFFFFF, 0.96), (__bridge id)CG(0xD3DAFF, 0.88),
                    (__bridge id)CG(0x9AA9FF, 0.78), (__bridge id)CG(0xB58CFF, 0.72) ];
  _fill.locations = @[ @0, @0.4, @0.78, @1 ];
  _fillMask = [CAShapeLayer layer];
  _fill.mask = _fillMask;
  [self.layer addSublayer:_fill];

  _sheen = [CAGradientLayer layer];
  _sheen.startPoint = CGPointMake(0.5, 1);
  _sheen.endPoint = CGPointMake(0.5, 0.45);
  _sheen.colors = @[ (__bridge id)CG(0xFFFFFF, 0.9), (__bridge id)CG(0xFFFFFF, 0) ];
  _sheenMask = [CAShapeLayer layer];
  _sheen.mask = _sheenMask;
  [self.layer addSublayer:_sheen];

  _rim = [CAShapeLayer layer];
  _rim.fillColor = nil;
  _rim.strokeColor = CG(0xFFFFFF, 0.7);
  _rim.lineWidth = 1.2;
  [self.layer addSublayer:_rim];

  _reveal = [CAShapeLayer layer];
  _reveal.fillColor = NSColor.blackColor.CGColor;
  self.layer.mask = _reveal;
  return self;
}

- (CGPathRef)xPathForSize:(CGFloat)s CF_RETURNS_RETAINED {
  const CGFloat inset = 0.26 * s;
  const CGFloat width = 0.17 * s;
  CGMutablePathRef a = CGPathCreateMutable();
  CGPathMoveToPoint(a, nullptr, inset, inset);
  CGPathAddLineToPoint(a, nullptr, s - inset, s - inset);
  CGMutablePathRef b = CGPathCreateMutable();
  CGPathMoveToPoint(b, nullptr, s - inset, inset);
  CGPathAddLineToPoint(b, nullptr, inset, s - inset);
  CGPathRef barA = CGPathCreateCopyByStrokingPath(a, nullptr, width, kCGLineCapRound, kCGLineJoinRound, 4);
  CGPathRef barB = CGPathCreateCopyByStrokingPath(b, nullptr, width, kCGLineCapRound, kCGLineJoinRound, 4);
  // One outline: the two bars merged, so rim and sheen show no crossing seam.
  CGPathRef x = CGPathCreateCopyByUnioningPath(barA, barB, false);
  CGPathRelease(a);
  CGPathRelease(b);
  CGPathRelease(barA);
  CGPathRelease(barB);
  return x;
}

- (CGRect)squareBounds {
  const CGFloat s = MIN(NSWidth(self.bounds), NSHeight(self.bounds));
  return CGRectMake((NSWidth(self.bounds) - s) / 2, (NSHeight(self.bounds) - s) / 2, s, s);
}

- (CGPathRef)revealPathForRadius:(CGFloat)r CF_RETURNS_RETAINED {
  const CGPoint c = CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds));
  return CGPathCreateWithEllipseInRect(CGRectMake(c.x - r, c.y - r, 2 * r, 2 * r), nullptr);
}

- (CGFloat)fullRevealRadius {
  return hypot(NSWidth(self.bounds), NSHeight(self.bounds)) / 2 + 4;
}

- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  const CGRect sq = [self squareBounds];
  CGPathRef x = [self xPathForSize:sq.size.width];
  for (CALayer* l in @[ _glow, _fill, _sheen, _rim ]) {
    l.frame = sq;
  }
  _fillMask.frame = _fill.bounds;
  _sheenMask.frame = _sheen.bounds;
  _fillMask.path = x;
  _sheenMask.path = x;
  _glow.path = x;
  _glow.shadowPath = x;
  _rim.path = x;
  CGPathRelease(x);
  _sheen.frame = CGRectMake(sq.origin.x, sq.origin.y + sq.size.height * 0.42, sq.size.width, sq.size.height * 0.58);
  _sheenMask.frame = CGRectMake(0, -sq.size.height * 0.42, sq.size.width, sq.size.height);
  _reveal.frame = self.layer.bounds;
  if (!_reveal.animationKeys.count && _reveal.path == nullptr) {
    CGPathRef full = [self revealPathForRadius:[self fullRevealRadius]];
    _reveal.path = full;
    CGPathRelease(full);
  }
  [CATransaction commit];
}

- (void)prepareReveal {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CGPathRef tiny = [self revealPathForRadius:0.5];
  _reveal.path = tiny;
  CGPathRelease(tiny);
  [CATransaction commit];
}

- (void)revealWithDuration:(NSTimeInterval)duration {
  CGPathRef full = [self revealPathForRadius:[self fullRevealRadius]];
  CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"path"];
  grow.fromValue = (__bridge id)_reveal.path;
  grow.toValue = (__bridge id)full;
  grow.duration = duration;
  grow.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2 :0.8 :0.2 :1];
  _reveal.path = full;
  [_reveal addAnimation:grow forKey:@"reveal"];
  CGPathRelease(full);
}

- (void)showAtOnce {
  [_reveal removeAllAnimations];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CGPathRef full = [self revealPathForRadius:[self fullRevealRadius]];
  _reveal.path = full;
  CGPathRelease(full);
  [CATransaction commit];
}

@end

// ---------------------------------------------------------------------------
// Plasma field + ripples. Plain unflipped layer host, so layer coordinates are
// bottom-up and independent of the flipped welcome view above it.
// ---------------------------------------------------------------------------

@interface XNWelcomePlasmaView : NSView
@property(nonatomic, readonly) NSUInteger plasmaLayerCount;
- (instancetype)initWithFrame:(NSRect)frame animated:(BOOL)animated;
// Light ripples spreading from the centre at |y| (from the top edge) across
// the whole field, starting after |delay|.
- (void)rippleFromTop:(CGFloat)y delay:(CFTimeInterval)delay;
- (void)stopMotion;
@end

@implementation XNWelcomePlasmaView {
  CAGradientLayer* _base;
  NSMutableArray<CAGradientLayer*>* _blobs;
  NSMutableArray<NSValue*>* _blobAnchors;
  CAEmitterLayer* _motes;
  CAGradientLayer* _vignette;
  BOOL _animated;
}

- (instancetype)initWithFrame:(NSRect)frame animated:(BOOL)animated {
  self = [super initWithFrame:frame];
  if (!self) {
    return nil;
  }
  _animated = animated;
  self.wantsLayer = YES;
  self.layer.masksToBounds = YES;
  self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  _base = [CAGradientLayer layer];
  // Top to bottom (layer is unflipped: first colour at startPoint).
  _base.colors = @[ (__bridge id)CG(0x04051A, 1), (__bridge id)CG(0x0A0F33, 1),
                    (__bridge id)CG(0x140F3E, 1) ];
  _base.startPoint = CGPointMake(0.5, 1);
  _base.endPoint = CGPointMake(0.5, 0);
  [self.layer addSublayer:_base];

  // Plasma: big additive colour pools that drift and breathe.
  struct Blob {
    uint32_t hex;
    CGFloat alpha, size, fx, fy, period, radius;
  };
  const Blob blobs[] = {
      {0x213A69, 0.95, 1000, 0.50, 0.50, 41, 90},   // Xenon logo blue, the deep body
      {0x6C7DFF, 0.60, 780, 0.24, 0.70, 26, 150},   // Periwinkle lamp glow
      {0x9B5CFF, 0.52, 720, 0.80, 0.72, 31, 170},   // Violet
      {0x2EC8FF, 0.36, 660, 0.62, 0.16, 37, 130},   // Ionised cyan
      {0xFF4FA3, 0.24, 560, 0.12, 0.14, 29, 120},   // Magenta fringe
  };
  _blobs = [NSMutableArray array];
  _blobAnchors = [NSMutableArray array];
  NSInteger n = 0;
  for (const Blob& b : blobs) {
    CAGradientLayer* blob = RadialLayer(
        @[ (__bridge id)CG(b.hex, b.alpha), (__bridge id)CG(b.hex, b.alpha * 0.42),
           (__bridge id)CG(b.hex, 0) ],
        @[ @0, @0.45, @1 ], b.size);
    blob.compositingFilter = @"plusL";
    [self.layer addSublayer:blob];
    [_blobs addObject:blob];
    [_blobAnchors addObject:[NSValue valueWithPoint:NSMakePoint(b.fx, b.fy)]];
    if (animated) {
      // Drift on an ellipse, relative to the resting position, so a resize
      // never leaves a stale absolute path behind.
      CAKeyframeAnimation* drift = [CAKeyframeAnimation animationWithKeyPath:@"position"];
      drift.path = CGPathCreateWithEllipseInRect(
          CGRectMake(-b.radius, -b.radius * 0.7, b.radius * 2, b.radius * 1.4), nullptr);
      drift.additive = YES;
      drift.duration = b.period;
      drift.repeatCount = HUGE_VALF;
      drift.calculationMode = kCAAnimationPaced;
      drift.timeOffset = n * 7;
      [blob addAnimation:drift forKey:@"drift"];
      CABasicAnimation* breathe = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
      breathe.fromValue = @0.92;
      breathe.toValue = @1.12;
      breathe.duration = b.period * 0.37;
      breathe.autoreverses = YES;
      breathe.repeatCount = HUGE_VALF;
      breathe.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
      [blob addAnimation:breathe forKey:@"breathe"];
    }
    ++n;
  }

  if (animated) {
    _motes = [CAEmitterLayer layer];
    _motes.emitterShape = kCAEmitterLayerRectangle;
    _motes.renderMode = kCAEmitterLayerAdditive;
    CAEmitterCell* cell = [CAEmitterCell emitterCell];
    cell.contents = (__bridge id)MoteImage();
    cell.birthRate = 7;
    cell.lifetime = 16;
    cell.velocity = 14;
    cell.velocityRange = 9;
    cell.emissionLongitude = M_PI_2;
    cell.emissionRange = 0.5;
    cell.scale = 0.16;
    cell.scaleRange = 0.12;
    cell.alphaSpeed = -0.045;
    cell.color = CG(0xC9D2FF, 0.65);
    _motes.emitterCells = @[ cell ];
    [self.layer addSublayer:_motes];
  }

  _vignette = RadialLayer(
      @[ (__bridge id)CG(0x000000, 0), (__bridge id)CG(0x000000, 0), (__bridge id)CG(0x02030F, 0.7) ],
      @[ @0, @0.55, @1 ], 100);
  [self.layer addSublayer:_vignette];

  return self;
}

- (NSUInteger)plasmaLayerCount {
  return _blobs.count;
}

- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  NSRect b = self.bounds;
  _base.frame = b;
  [_blobs enumerateObjectsUsingBlock:^(CAGradientLayer* blob, NSUInteger i, BOOL*) {
    NSPoint f = self->_blobAnchors[i].pointValue;
    blob.position = CGPointMake(f.x * b.size.width, f.y * b.size.height);
  }];
  _motes.frame = b;
  _motes.emitterPosition = CGPointMake(b.size.width / 2, 0);
  _motes.emitterSize = CGSizeMake(b.size.width, 1);
  _vignette.bounds = CGRectMake(0, 0, b.size.width * 1.5, b.size.height * 1.5);
  _vignette.position = CGPointMake(b.size.width / 2, b.size.height / 2);
  [CATransaction commit];
}

- (void)rippleFromTop:(CGFloat)y delay:(CFTimeInterval)delay {
  if (!_animated) {
    return;
  }
  const CGPoint c = CGPointMake(NSMidX(self.bounds), NSHeight(self.bounds) - y);
  const CGFloat base = 240;
  const CGFloat maxScale = hypot(NSWidth(self.bounds), NSHeight(self.bounds)) / base * 1.1;
  NSMutableArray<CALayer*>* made = [NSMutableArray array];
  for (int i = 0; i < 3; ++i) {
    // A crisp bright crest and a wide, faint swell travelling with it.
    for (int pass = 0; pass < 2; ++pass) {
      CAShapeLayer* ring = [CAShapeLayer layer];
      ring.bounds = CGRectMake(0, 0, base, base);
      ring.position = c;
      ring.path = CGPathCreateWithEllipseInRect(CGRectInset(ring.bounds, 20, 20), nullptr);
      ring.fillColor = nil;
      ring.strokeColor = pass == 0 ? CG(0xDDE3FF, 0.9 - 0.2 * i) : CG(0x8FA0FF, 0.16);
      ring.lineWidth = pass == 0 ? 2.4 - 0.5 * i : 34;
      if (pass == 0) {
        ring.shadowColor = CG(0x9AA8FF, 1);
        ring.shadowOpacity = 1;
        ring.shadowRadius = 9;
        ring.shadowOffset = CGSizeZero;
      }
      ring.compositingFilter = @"plusL";
      ring.opacity = 0;
      CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
      grow.fromValue = @0.05;
      grow.toValue = @(maxScale);
      CAKeyframeAnimation* fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
      fade.values = @[ @0, @1, @0.7, @0 ];
      fade.keyTimes = @[ @0, @0.08, @0.5, @1 ];
      CAAnimationGroup* group = [CAAnimationGroup animation];
      group.animations = @[ grow, fade ];
      group.duration = 2.4;
      group.beginTime = CACurrentMediaTime() + delay + i * 0.24;
      group.fillMode = kCAFillModeBackwards;
      group.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.15 :0.6 :0.3 :1];
      [ring addAnimation:group forKey:@"ripple"];
      [self.layer addSublayer:ring];
      [made addObject:ring];
    }
  }
  After(delay + 3.4, ^{
    for (CALayer* l in made) {
      [l removeFromSuperlayer];
    }
  });
}

- (void)stopMotion {
  _motes.birthRate = 0;
}

- (BOOL)isOpaque {
  return YES;
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;
}

@end

// ---------------------------------------------------------------------------

@interface XNWelcomeView ()
@end

@implementation XNWelcomeView {
  BOOL _animated;
  XNWelcomePlasmaView* _plasma;
  XNGlassView* _card;
  NSTextField* _title;
  NSTextField* _subtitle;
  NSArray<NSView*>* _pages;  // One content view per step (nil-less; empty for 0 and 3).
  NSArray<XNSelectableBoxView*>* _lookTiles;
  XNBoxView* _primary;
  NSTextField* _primaryLabel;
  XNBoxView* _skip;
  XNBoxView* _backButton;
  NSArray<XNBoxView*>* _dots;
  NSArray<NSSwitch*>* _privacySwitches;
  XNGlassView* _mark;
  XNWelcomeGlyphView* _glyph;
  NSRect _markTarget;
  CGFloat _markTargetRadius;
  CGFloat _markRadius;
  NSInteger _markToken;
  NSInteger _introToken;
  BOOL _introPlaying;
  NSInteger _step;
  BOOL _transitioning;
  BOOL _finished;
}

+ (NSInteger)stepCount {
  return kStepCount;
}

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

- (BOOL)mouseDownCanMoveWindow {
  return YES;
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (!self) {
    return nil;
  }
  _animated = ![XNSidebarView reduceMotion];
  _appearanceChoice = XNAppearanceChoiceSystem;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  self.wantsLayer = YES;
  self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  _plasma = [[XNWelcomePlasmaView alloc] initWithFrame:self.bounds animated:_animated];
  [self addSubview:_plasma];

  _mark = [[XNGlassView alloc] initWithFrame:NSMakeRect(0, 0, kMarkIntroSize, kMarkIntroSize)];
  _mark.cornerRadius = kMarkIntroRadius;
  _markRadius = kMarkIntroRadius;
  _mark.tintColor = [NSColor colorWithSRGBRed:0.45 green:0.5 blue:1 alpha:0.16];
  _mark.strength = 0.6;
  _mark.passthrough = YES;
  _glyph = [[XNWelcomeGlyphView alloc] initWithFrame:_mark.bounds];
  _mark.contentView = _glyph;
  [self addSubview:_mark];

  _card = [[XNGlassView alloc] initWithFrame:NSMakeRect(0, 0, kCardWidth, 200)];
  _card.cornerRadius = 38;
  _card.tintColor = [NSColor colorWithSRGBRed:0.42 green:0.47 blue:1 alpha:0.10];
  _card.strength = 0.55;
  _card.passthrough = YES;
  _card.alphaValue = 0;
  [self addSubview:_card];

  _title = WLabel(@"", [XNTheme fontOfSize:44 weight:NSFontWeightSemibold], NSColor.whiteColor);
  _title.alignment = NSTextAlignmentCenter;
  [self addSubview:_title];
  _subtitle = WLabel(@"", [XNTheme fontOfSize:17 weight:NSFontWeightRegular], White(0.66));
  _subtitle.alignment = NSTextAlignmentCenter;
  _subtitle.maximumNumberOfLines = 2;
  _subtitle.cell.wraps = YES;
  [self addSubview:_subtitle];

  [self buildPages];

  __weak XNWelcomeView* weakSelf = self;
  _primary = [self glassButtonWithTitle:@"Begin" prominent:YES label:&_primaryLabel];
  _primary.onClick = ^(NSEvent*) {
    [weakSelf advance];
  };
  [self addSubview:_primary];

  _skip = [self textButtonWithTitle:@"Skip"];
  _skip.onClick = ^(NSEvent*) {
    [weakSelf finishAnimated:YES];
  };
  [self addSubview:_skip];
  _backButton = [self textButtonWithTitle:@"Back"];
  _backButton.onClick = ^(NSEvent*) {
    [weakSelf back];
  };
  [self addSubview:_backButton];

  NSMutableArray* dots = [NSMutableArray array];
  for (NSInteger i = 0; i < kStepCount; ++i) {
    XNBoxView* dot = [[XNBoxView alloc] initWithFrame:NSMakeRect(0, 0, 7, 7)];
    dot.cornerRadius = 3.5;
    dot.fillColor = White(0.28);
    [self addSubview:dot];
    [dots addObject:dot];
  }
  _dots = dots;

  [self goToStep:0 animated:NO];
  return self;
}

// --- Building blocks -------------------------------------------------------

- (XNBoxView*)glassButtonWithTitle:(NSString*)title
                         prominent:(BOOL)prominent
                             label:(NSTextField* __strong*)outLabel {
  XNBoxView* box = [[XNBoxView alloc] initWithFrame:NSMakeRect(0, 0, 180, kButtonHeight)];
  box.capsule = YES;
  box.pressEffect = YES;
  box.pressStyle = XNPressStyleShrink;
  XNGlassView* glass = [[XNGlassView alloc] initWithFrame:box.bounds];
  glass.cornerRadius = kButtonHeight / 2;
  glass.passthrough = YES;
  glass.tintColor = prominent ? [NSColor colorWithSRGBRed:0.45 green:0.52 blue:1 alpha:0.55]
                              : White(0.08);
  glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [box addSubview:glass];
  NSTextField* label = WLabel(title, [XNTheme fontOfSize:16 weight:NSFontWeightSemibold],
                               NSColor.whiteColor);
  label.alignment = NSTextAlignmentCenter;
  label.frame = NSMakeRect(0, (kButtonHeight - 20) / 2, 180, 20);
  label.autoresizingMask = NSViewWidthSizable;
  [box addSubview:label];
  if (outLabel) {
    *outLabel = label;
  }
  return box;
}

- (XNBoxView*)textButtonWithTitle:(NSString*)title {
  XNBoxView* box = [[XNBoxView alloc] initWithFrame:NSMakeRect(0, 0, 68, 30)];
  box.capsule = YES;
  box.hoverFillColor = White(0.10);
  NSTextField* label = WLabel(title, [XNTheme fontOfSize:14 weight:NSFontWeightMedium], White(0.7));
  label.alignment = NSTextAlignmentCenter;
  label.frame = NSMakeRect(0, 6, 68, 18);
  [box addSubview:label];
  return box;
}

- (XNSelectableBoxView*)tileOfSize:(NSSize)size {
  XNSelectableBoxView* tile = [[XNSelectableBoxView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
  tile.cornerRadius = 24;
  tile.glassStyleClear = YES;
  tile.restingGlass = YES;
  tile.selectedTint = [NSColor colorWithSRGBRed:0.5 green:0.56 blue:1 alpha:0.32];
  tile.fillColor = White(0.045);
  tile.borderColor = White(0.13);
  tile.borderWidth = 0.5;
  tile.hoverFillColor = White(0.09);
  tile.pressEffect = YES;
  tile.pressStyle = XNPressStyleShrink;
  return tile;
}

- (NSTextField*)tileLabel:(NSString*)text size:(CGFloat)size weight:(NSFontWeight)weight alpha:(CGFloat)alpha
                    frame:(NSRect)frame {
  NSTextField* label = WLabel(text, [XNTheme fontOfSize:size weight:weight], White(alpha));
  label.alignment = NSTextAlignmentCenter;
  label.frame = frame;
  return label;
}

// Little window drawing used as the look preview.
- (XNBoxView*)previewWithLight:(uint32_t)lightHex dark:(uint32_t)darkHex split:(BOOL)split dark:(BOOL)dark {
  XNBoxView* box = [[XNBoxView alloc] initWithFrame:NSMakeRect(0, 0, 104, 64)];
  box.cornerRadius = 12;
  box.clipsContent = YES;
  box.borderColor = White(0.18);
  box.borderWidth = 0.5;
  auto piece = ^XNBoxView*(NSRect frame, uint32_t page, uint32_t side) {
    XNBoxView* p = [[XNBoxView alloc] initWithFrame:frame];
    p.fillColor = XNHex(page, 1);
    XNBoxView* strip = [[XNBoxView alloc] initWithFrame:NSMakeRect(0, 0, 26, frame.size.height)];
    strip.fillColor = XNHex(side, 1);
    [p addSubview:strip];
    for (int i = 0; i < 3; ++i) {
      XNBoxView* row = [[XNBoxView alloc] initWithFrame:NSMakeRect(5, 10 + i * 10, 16, 5)];
      row.cornerRadius = 2.5;
      row.fillColor = XNHex(page, 1);
      row.alphaValue = 0.8;
      [strip addSubview:row];
    }
    return p;
  };
  if (split) {
    XNBoxView* a = piece(NSMakeRect(0, 0, 52, 64), lightHex, 0xDDE1F4);
    XNBoxView* b = piece(NSMakeRect(-26, 0, 78, 64), darkHex, 0x262B4A);
    XNBoxView* clip = [[XNBoxView alloc] initWithFrame:NSMakeRect(52, 0, 52, 64)];
    clip.clipsContent = YES;
    [clip addSubview:b];
    [box addSubview:a];
    [box addSubview:clip];
  } else {
    [box addSubview:piece(box.bounds, dark ? darkHex : lightHex, dark ? 0x262B4A : 0xDDE1F4)];
  }
  return box;
}

- (void)buildPages {
  NSMutableArray<NSView*>* pages = [NSMutableArray array];
  [pages addObject:[[NSView alloc] initWithFrame:NSZeroRect]];

  // Step 1: Look.
  NSView* look = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kCardWidth, kTileHeight + 2 * kCardPadding)];
  look.wantsLayer = YES;
  NSArray* names = @[ @"System", @"Light", @"Dark" ];
  NSMutableArray* lookTiles = [NSMutableArray array];
  const CGFloat lookW = (kCardWidth - 2 * kCardPadding - 2 * kTileGap) / 3;
  for (NSInteger i = 0; i < 3; ++i) {
    XNSelectableBoxView* tile = [self tileOfSize:NSMakeSize(lookW, kTileHeight)];
    tile.frame = NSMakeRect(kCardPadding + i * (lookW + kTileGap), kCardPadding, lookW, kTileGap + kTileHeight - kTileGap);
    XNBoxView* preview = [self previewWithLight:0xF4F5FB dark:0x15182D split:i == 0 dark:i == 2];
    preview.frame = NSMakeRect((lookW - 104) / 2, 26, 104, 64);
    [tile addSubview:preview];
    [tile addSubview:[self tileLabel:names[i] size:15 weight:NSFontWeightSemibold alpha:0.95
                               frame:NSMakeRect(0, 104, lookW, 20)]];
    const XNAppearanceChoice choice = static_cast<XNAppearanceChoice>(i);
    __weak XNWelcomeView* weakSelf = self;
    tile.onClick = ^(NSEvent*) {
      weakSelf.appearanceChoice = choice;
      if (weakSelf.onAppearance) {
        weakSelf.onAppearance(choice);
      }
    };
    [look addSubview:tile];
    [lookTiles addObject:tile];
  }
  _lookTiles = lookTiles;
  [pages addObject:look];

  // Step 2: Privacy.
  const CGFloat privacyH = kPrivacyRowCount * kPrivacyRowHeight + 2 * 14;
  NSView* privacy = [[XNBoxView alloc] initWithFrame:NSMakeRect(0, 0, kCardWidth, privacyH)];  // Flipped.
  privacy.wantsLayer = YES;
  struct Row {
    NSString *key, *title, *caption;
  };
  const Row rows[] = {
      {XNBrowserSettingHeliumServices, @"Helium services", @"Filter lists, bang shortcuts and extension proxy"},
      {XNBrowserSettingFilterLists, @"Block ads and trackers", @"Keep filter lists up to date"},
      {XNBrowserSettingGlobalPrivacyControl, @"Global Privacy Control", @"Tell sites not to sell or share your data"},
      {XNBrowserSettingFingerprintNoise, @"Fingerprint protection", @"Add noise so your device is harder to track"},
  };
  NSMutableArray* switches = [NSMutableArray array];
  for (NSInteger i = 0; i < kPrivacyRowCount; ++i) {
    const CGFloat y = 14 + i * kPrivacyRowHeight;
    NSTextField* title = WLabel(rows[i].title, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold], White(0.95));
    title.frame = NSMakeRect(kCardPadding, y + 9, kCardWidth - 2 * kCardPadding - 70, 20);
    NSTextField* caption = WLabel(rows[i].caption, [XNTheme fontOfSize:12.5 weight:NSFontWeightRegular], White(0.55));
    caption.frame = NSMakeRect(kCardPadding, y + 30, kCardWidth - 2 * kCardPadding - 70, 18);
    [privacy addSubview:title];
    [privacy addSubview:caption];
    NSSwitch* toggle = [[NSSwitch alloc] initWithFrame:NSMakeRect(kCardWidth - kCardPadding - 42, y + 15, 42, 28)];
    toggle.state = NSControlStateValueOff;
    toggle.target = self;
    toggle.action = @selector(privacySwitchChanged:);
    toggle.tag = i;
    [privacy addSubview:toggle];
    [switches addObject:toggle];
    if (i < kPrivacyRowCount - 1) {
      NSView* line = [[NSView alloc] initWithFrame:NSMakeRect(kCardPadding, y + kPrivacyRowHeight - 0.5,
                                                              kCardWidth - 2 * kCardPadding, 0.5)];
      line.wantsLayer = YES;
      line.layer.backgroundColor = White(0.10).CGColor;
      [privacy addSubview:line];
    }
  }
  _privacySwitches = switches;
  [pages addObject:privacy];

  [pages addObject:[[NSView alloc] initWithFrame:NSZeroRect]];
  _pages = pages;
  for (NSView* page in _pages) {
    page.alphaValue = 0;
    [self addSubview:page];
  }
}

// --- State -----------------------------------------------------------------

- (NSInteger)step {
  return _step;
}

- (NSString*)titleText {
  return _title.stringValue;
}

- (NSString*)subtitleText {
  return _subtitle.stringValue;
}

- (NSUInteger)plasmaLayerCount {
  return _plasma.plasmaLayerCount;
}

- (void)setAppearanceChoice:(XNAppearanceChoice)choice {
  _appearanceChoice = choice;
  [_lookTiles enumerateObjectsUsingBlock:^(XNSelectableBoxView* tile, NSUInteger i, BOOL*) {
    tile.selected = static_cast<NSInteger>(i) == static_cast<NSInteger>(choice);
  }];
}

+ (NSArray<NSString*>*)privacyKeys {
  return @[ XNBrowserSettingHeliumServices, XNBrowserSettingFilterLists, XNBrowserSettingGlobalPrivacyControl,
            XNBrowserSettingFingerprintNoise ];
}

- (void)setPrivacyValues:(NSDictionary<NSString*, NSNumber*>*)values {
  _privacyValues = [values copy];
  [self syncPrivacySwitches];
}

- (void)syncPrivacySwitches {
  NSArray* keys = [XNWelcomeView privacyKeys];
  for (NSInteger i = 0; i < static_cast<NSInteger>(_privacySwitches.count); ++i) {
    _privacySwitches[i].state = [_privacyValues[keys[i]] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
  }
}

- (void)setPrivacySwitchAtIndex:(NSInteger)index on:(BOOL)on {
  if (index < 0 || index >= static_cast<NSInteger>(_privacySwitches.count)) {
    return;
  }
  _privacySwitches[index].state = on ? NSControlStateValueOn : NSControlStateValueOff;
  [self privacySwitchChanged:_privacySwitches[index]];
}

- (void)privacySwitchChanged:(NSSwitch*)sender {
  NSArray* keys = [XNWelcomeView privacyKeys];
  const BOOL on = sender.state == NSControlStateValueOn;
  NSMutableDictionary* values = [(_privacyValues ?: @{}) mutableCopy];
  values[keys[sender.tag]] = @(on);
  _privacyValues = values;
  if (_onPrivacy) {
    _onPrivacy(keys[sender.tag], on);
  }
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  if (self.window) {
    [self setAppearanceChoice:_appearanceChoice];
    [self syncPrivacySwitches];
    [self.window makeFirstResponder:self];
  }
}

// --- Content per step ------------------------------------------------------

- (NSString*)titleForStep:(NSInteger)step {
  switch (step) {
    case 0: return @"Welcome to Xenon";
    case 1: return @"Make it yours";
    case 2: return @"Your privacy";
    default: return @"You're all set";
  }
}

- (NSString*)subtitleForStep:(NSInteger)step {
  switch (step) {
    case 0: return @"It\u2019s a brand new journey, across the internet.";
    case 1: return @"Pick a look. You can change it any time in Settings.";
    case 2: return @"Choose what Xenon may do. All of it can change later in Settings.";
    default: return @"Spaces, glass and Pathfinder are ready. Press \u2318T to go anywhere.";
  }
}

- (NSString*)buttonForStep:(NSInteger)step {
  switch (step) {
    case 0: return @"Begin";
    case 3: return @"Start browsing";
    default: return @"Continue";
  }
}

// Vertical scale for short windows.
- (CGFloat)squeeze {
  return MAX(0.7, MIN(1, NSHeight(self.bounds) / 780));
}

- (void)layout {
  [super layout];
  _plasma.frame = self.bounds;
  [self applyLayoutForStep:_step orbDuration:0 animatedViews:NO];
}

// Places everything for |step|. Orb and card glide (|orbDuration|); text and
// page frames are set directly.
- (void)applyLayoutForStep:(NSInteger)step orbDuration:(CFTimeInterval)orbDuration animatedViews:(BOOL)animatedViews {
  const CGFloat k = [self squeeze];
  const CGFloat w = NSWidth(self.bounds);
  const CGFloat h = NSHeight(self.bounds);
  const CGFloat cx = w / 2;
  const BOOL intro = step == 0;
  const BOOL last = step == kStepCount - 1;
  const BOOL hasCard = step == 1 || step == 2;

  const CGFloat orbY = intro ? MAX(170, h * 0.34) : 112 * k;
  const CGFloat markSize = intro ? kMarkIntroSize : kMarkSmallSize;
  _markTarget = NSMakeRect(cx - markSize / 2, orbY - markSize / 2, markSize, markSize);
  _markTargetRadius = intro ? kMarkIntroRadius : kMarkSmallRadius;
  if (!_introPlaying) {
    [self moveMarkToTargetWithDuration:orbDuration];
  }

  _title.font = [XNTheme fontOfSize:intro ? 46 : 34 weight:NSFontWeightSemibold];
  const CGFloat titleTop = intro ? orbY + kMarkIntroSize / 2 + 30 : 196 * k;
  _title.frame = NSMakeRect(40, titleTop, w - 80, intro ? 56 : 42);
  const CGFloat subTop = NSMaxY(_title.frame) + (intro ? 6 : 2);
  _subtitle.font = [XNTheme fontOfSize:intro ? 19 : 16.5 weight:NSFontWeightRegular];
  _subtitle.frame = NSMakeRect(cx - 270, subTop, 540, 48);

  const CGFloat cardTop = NSMaxY(_subtitle.frame) + 28 * k;
  const CGFloat cardH = step == 2 ? kPrivacyRowCount * kPrivacyRowHeight + 28 : kTileHeight + 2 * kCardPadding;
  NSRect cardFrame = NSMakeRect(cx - kCardWidth / 2, cardTop, kCardWidth, cardH);
  CGFloat buttonTop;
  if (hasCard) {
    buttonTop = NSMaxY(cardFrame) + 30 * k;
  } else if (last) {
    buttonTop = NSMaxY(_subtitle.frame) + 34 * k;
  } else {
    buttonTop = NSMaxY(_subtitle.frame) + 40;
  }
  _card.frame = cardFrame;

  for (NSInteger i = 0; i < static_cast<NSInteger>(_pages.count); ++i) {
    NSView* page = _pages[i];
    page.frame = NSMakeRect(cardFrame.origin.x, cardTop, kCardWidth, i == 2 ? kPrivacyRowCount * kPrivacyRowHeight + 28 : kTileHeight + 2 * kCardPadding);
  }

  _primary.frame = NSMakeRect(cx - 90, buttonTop, 180, kButtonHeight);
  _primaryLabel.stringValue = [self buttonForStep:step];
  _skip.frame = NSMakeRect(w - 68 - 24, 22, 68, 30);
  _backButton.frame = NSMakeRect(24, 22, 68, 30);
  _skip.hidden = last;
  _backButton.hidden = step == 0;

  // Progress dots, bottom centre; the current one is a long capsule.
  const CGFloat gap = 9;
  CGFloat total = 0;
  for (NSInteger i = 0; i < kStepCount; ++i) {
    total += (i == step ? 22 : 7) + (i ? gap : 0);
  }
  CGFloat x = cx - total / 2;
  const CGFloat dotsY = h - 42;
  for (NSInteger i = 0; i < kStepCount; ++i) {
    const CGFloat dw = i == step ? 22 : 7;
    XNBoxView* dot = _dots[i];
    dot.frame = NSMakeRect(x, dotsY, dw, 7);
    dot.fillColor = i == step ? White(0.92) : White(0.28);
    x += dw + gap;
  }
}

- (void)goToStep:(NSInteger)step animated:(BOOL)animated {
  step = MAX(0, MIN(kStepCount - 1, step));
  if (_finished || (animated && _transitioning)) {
    return;
  }
  [self endIntro];
  const NSInteger old = _step;
  if (!animated || old == step) {
    _step = step;
    [self applyLayoutForStep:step orbDuration:0 animatedViews:NO];
    [self showContentForStep:step];
    return;
  }
  _transitioning = YES;
  _step = step;
  const BOOL motion = _animated;
  __weak XNWelcomeView* weakSelf = self;
  // Out: text, old page and the card fade. The second phase is timed, not
  // tied to the animation's completion (an occluded window never completes).
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
    ctx.duration = motion ? 0.18 : 0;
    self->_title.animator.alphaValue = 0;
    self->_subtitle.animator.alphaValue = 0;
    self->_pages[old].animator.alphaValue = 0;
    self->_primary.animator.alphaValue = 0;
    if (step != 1 && step != 2) {
      self->_card.animator.alphaValue = 0;
    }
  }];
  After(motion ? 0.2 : 0, ^{
    XNWelcomeView* strong = weakSelf;
    if (!strong) {
      return;
    }
    [strong applyLayoutForStep:step orbDuration:motion ? 0.85 : 0 animatedViews:YES];
    [strong showContentForStep:step];
    strong->_transitioning = NO;
  });
}

// Fades the content of |step| in (or sets it at once without motion).
- (void)showContentForStep:(NSInteger)step {
  _title.stringValue = [self titleForStep:step];
  _subtitle.stringValue = [self subtitleForStep:step];
  const BOOL card = step == 1 || step == 2;
  const BOOL motion = _animated && self.window;
  NSArray<NSView*>* shown = @[ _title, _subtitle, _pages[step], _primary ];
  for (NSInteger i = 0; i < static_cast<NSInteger>(_pages.count); ++i) {
    _pages[i].hidden = i != step;  // Hidden pages must not catch clicks.
  }
  if (!motion) {
    for (NSView* v in shown) {
      v.alphaValue = 1;
    }
    _card.alphaValue = card ? 1 : 0;
    for (NSInteger i = 0; i < static_cast<NSInteger>(_pages.count); ++i) {
      _pages[i].alphaValue = i == step ? 1 : 0;
    }
    return;
  }
  for (NSInteger i = 0; i < static_cast<NSInteger>(_pages.count); ++i) {
    if (i != step) {
      _pages[i].alphaValue = 0;
    }
  }
  NSTimeInterval delay = 0;
  for (NSView* v in shown) {
    [self reveal:v delay:delay];
    delay += 0.07;
  }
  if (card) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.5;
      self->_card.animator.alphaValue = 1;
    }];
  }
}

// Fades |view| in while it rises 14pt into its frame.
- (void)reveal:(NSView*)view delay:(NSTimeInterval)delay {
  const NSRect target = view.frame;
  view.alphaValue = 0;
  view.frame = NSOffsetRect(target, 0, 14);
  After(delay, ^{
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.55;
      ctx.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22 :1 :0.36 :1];
      view.animator.alphaValue = 1;
      view.animator.frame = target;
    }];
  });
}

- (void)advance {
  if (_step >= kStepCount - 1) {
    [self finishAnimated:YES];
  } else {
    [self goToStep:_step + 1 animated:YES];
  }
}

- (void)back {
  if (_step > 0) {
    [self goToStep:_step - 1 animated:YES];
  }
}

// Glides the glass mark to its target frame and corner radius.
- (void)moveMarkToTargetWithDuration:(CFTimeInterval)duration {
  const NSInteger token = ++_markToken;
  const NSRect target = _markTarget;
  const CGFloat targetRadius = _markTargetRadius;
  if (duration <= 0 || !_animated || !self.window) {
    _mark.frame = target;
    _mark.cornerRadius = targetRadius;
    _markRadius = targetRadius;
    return;
  }
  const NSRect from = _mark.frame;
  const CGFloat fromRadius = _markRadius;
  __weak XNWelcomeView* weakSelf = self;
  Animate(duration, ^(CGFloat t) {
    XNWelcomeView* strong = weakSelf;
    if (!strong || strong->_markToken != token) {
      return;
    }
    const CGFloat e = EaseOutCubic(t);
    strong->_mark.frame = NSMakeRect(from.origin.x + (target.origin.x - from.origin.x) * e,
                                     from.origin.y + (target.origin.y - from.origin.y) * e,
                                     from.size.width + (target.size.width - from.size.width) * e,
                                     from.size.height + (target.size.height - from.size.height) * e);
    strong->_markRadius = fromRadius + (targetRadius - fromRadius) * e;
    strong->_mark.cornerRadius = strong->_markRadius;
  }, nil);
}

// Skips the rest of the opening sequence: the mark and glyph show at once.
- (void)endIntro {
  if (!_introPlaying) {
    return;
  }
  _introPlaying = NO;
  ++_introToken;
  _mark.alphaValue = 1;
  [_glyph showAtOnce];
  [self moveMarkToTargetWithDuration:0];
}

- (void)beginIntro {
  if (!_animated) {
    return;
  }
  // 1. Ripples spread from the middle across the background.
  // 2. A glass pane swells out of the ripple's origin.
  // 3. The X is revealed inside it, as liquid glass.
  // 4. Title, tagline and button.
  _introPlaying = YES;
  const NSInteger token = ++_introToken;
  const NSPoint centre = NSMakePoint(NSMidX(_markTarget), NSMidY(_markTarget));
  const NSRect target = _markTarget;
  const CGFloat targetRadius = _markTargetRadius;
  const CGFloat pin = 14;
  ++_markToken;
  _mark.alphaValue = 0;
  _mark.frame = NSMakeRect(centre.x - pin / 2, centre.y - pin / 2, pin, pin);
  _mark.cornerRadius = pin / 2;
  _markRadius = pin / 2;
  [_glyph prepareReveal];
  [_plasma rippleFromTop:centre.y delay:0.15];

  __weak XNWelcomeView* weakSelf = self;
  After(0.6, ^{
    XNWelcomeView* strong = weakSelf;
    if (!strong || strong->_introToken != token) {
      return;
    }
    Animate(1.15, ^(CGFloat t) {
      XNWelcomeView* s2 = weakSelf;
      if (!s2 || s2->_introToken != token) {
        return;
      }
      const CGFloat e = EaseOutBack(t);
      const CGFloat size = pin + (target.size.width - pin) * e;
      s2->_mark.frame = NSMakeRect(centre.x - size / 2, centre.y - size / 2, size, size);
      s2->_markRadius = MAX(2, pin / 2 + (targetRadius - pin / 2) * e);
      s2->_mark.cornerRadius = s2->_markRadius;
      s2->_mark.alphaValue = MIN(1, t * 5);
    }, nil);
  });
  After(1.55, ^{
    XNWelcomeView* strong = weakSelf;
    if (strong && strong->_introToken == token) {
      [strong->_glyph revealWithDuration:1.1];
    }
  });
  After(2.9, ^{
    XNWelcomeView* strong = weakSelf;
    if (strong && strong->_introToken == token) {
      strong->_introPlaying = NO;
      [strong moveMarkToTargetWithDuration:0];
    }
  });
  NSArray<NSView*>* order = @[ _title, _subtitle, _primary ];
  NSTimeInterval delay = 2.05;
  for (NSView* v in order) {
    [self reveal:v delay:delay];
    delay += 0.4;
  }
}

- (void)finishAnimated:(BOOL)animated {
  if (_finished) {
    return;
  }
  _finished = YES;
  [_plasma stopMotion];
  void (^done)(void) = ^{
    if (self->_onFinish) {
      self->_onFinish();
    }
  };
  if (!animated || !_animated) {
    done();
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
    ctx.duration = 0.7;
    ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    self.animator.alphaValue = 0;
  } completionHandler:done];
}

// --- Events ----------------------------------------------------------------

- (void)keyDown:(NSEvent*)event {
  switch (event.keyCode) {
    case 36:   // Return
    case 76:   // Enter
    case 49:   // Space
    case 124:  // Right
      [self advance];
      break;
    case 123:  // Left
      [self back];
      break;
    case 53:  // Esc
      [self finishAnimated:YES];
      break;
    default:
      [super keyDown:event];
  }
}

// The overlay swallows everything meant for the browser below.
- (void)rightMouseDown:(NSEvent*)event {
}
- (void)otherMouseDown:(NSEvent*)event {
}
- (void)scrollWheel:(NSEvent*)event {
}

@end
