// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_style.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"
#include "chrome/browser/ui/cocoa/xenon/xn_welcome_water.h"

namespace {

constexpr CGFloat kColumn = 486;  // Left edge of the colour controls.
constexpr CGFloat kColumnWidth = 284;
constexpr CGFloat kCardWidth = 84, kCardHeight = 58, kCardGap = 12;

NSArray<NSString*>* AppearanceNames() { return @[@"system", @"light", @"dark"]; }
NSArray<NSString*>* AppearanceTitles() { return @[@"Auto", @"Light", @"Dark"]; }

NSColor* White(CGFloat opacity) { return [NSColor colorWithWhite:1 alpha:opacity]; }
NSColor* Sky(CGFloat opacity) {
  return [NSColor colorWithSRGBRed:0.60 green:0.82 blue:1 alpha:opacity];
}

NSTextField* Label(NSView* parent, NSString* text, NSFont* font, CGFloat alpha, NSRect frame,
                   NSTextAlignment alignment = NSTextAlignmentLeft) {
  NSTextField* label = [NSTextField labelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  label.alignment = alignment;
  label.frame = frame;
  [parent addSubview:label];
  return label;
}

NSString* Hex(NSColor* color) {
  NSColor* c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  return [NSString stringWithFormat:@"#%02X%02X%02X", (int)std::lround(c.redComponent * 255),
          (int)std::lround(c.greenComponent * 255), (int)std::lround(c.blueComponent * 255)];
}

NSColor* FromHex(NSString* hex) {
  unsigned value = 0;
  NSScanner* scanner = [NSScanner scannerWithString:hex.length == 7 ? [hex substringFromIndex:1] : @""];
  if (![hex hasPrefix:@"#"] || ![scanner scanHexInt:&value] || !scanner.atEnd) return nil;
  return [NSColor colorWithSRGBRed:((value >> 16) & 255) / 255.0 green:((value >> 8) & 255) / 255.0
                              blue:(value & 255) / 255.0 alpha:1];
}

// Light windows show the colours lifted towards white, as Xenon's
// backgrounds do in the light appearance.
NSColor* ForAppearance(NSColor* color, bool dark) {
  if (dark) return color;
  CGFloat L, C, h;
  [XNColorDiscView getOKLCHForColor:color lightness:&L chroma:&C hue:&h];
  return [XNColorDiscView colorWithOKLCHLightness:L + (0.93 - L) * 0.62 chroma:C * 0.7 hue:h];
}

// One colour: flat. Two: a diagonal blend. Three: two soft blobs over the primary.
void FillBackground(NSRect r, NSArray<NSColor*>* colors) {
  [colors[0] setFill];
  NSRectFill(r);
  if (colors.count == 2) {
    [[[NSGradient alloc] initWithStartingColor:colors[0] endingColor:colors[1]] drawInRect:r angle:-35];
  } else if (colors.count >= 3) {
    const CGFloat reach = std::hypot(r.size.width, r.size.height) * 0.78;
    for (int i = 1; i <= 2; ++i) {
      NSGradient* blob = [[NSGradient alloc] initWithStartingColor:colors[i]
                                                       endingColor:[colors[i] colorWithAlphaComponent:0]];
      NSPoint p = i == 1 ? NSMakePoint(NSMinX(r), NSMinY(r)) : NSMakePoint(NSMaxX(r), NSMaxY(r));
      [blob drawFromCenter:p radius:0 toCenter:p radius:reach options:0];
    }
  }
}

// A small browser window: the colours behind a sidebar and a page.
void DrawMiniWindow(NSRect r, NSArray<NSColor*>* points, bool dark) {
  NSMutableArray<NSColor*>* colors = [NSMutableArray array];
  for (NSColor* c in points) [colors addObject:ForAppearance(c, dark)];
  FillBackground(r, colors);
  NSColor* ink = dark ? White(0.42) : [NSColor colorWithWhite:0 alpha:0.24];
  const CGFloat side = std::round(r.size.width * 0.3);
  for (int i = 0; i < 3; ++i) {
    [ink setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(r) + 6, NSMaxY(r) - 11 - i * 7, side - 12, 3)
                                     xRadius:1.5 yRadius:1.5] fill];
  }
  NSRect page = NSMakeRect(NSMinX(r) + side, NSMinY(r) + 5, r.size.width - side - 5, r.size.height - 10);
  [(dark ? [NSColor colorWithWhite:0.12 alpha:1] : [NSColor colorWithWhite:0.99 alpha:1]) setFill];
  [[NSBezierPath bezierPathWithRoundedRect:page xRadius:4 yRadius:4] fill];
  NSColor* text = dark ? White(0.16) : [NSColor colorWithWhite:0 alpha:0.1];
  [text setFill];
  for (int i = 0; i < 2; ++i) {
    NSRect line = NSMakeRect(NSMinX(page) + 6, NSMaxY(page) - 10 - i * 7, (page.size.width - 12) * (i ? 0.6 : 1), 3);
    [[NSBezierPath bezierPathWithRoundedRect:line xRadius:1.5 yRadius:1.5] fill];
  }
}

}  // namespace

@interface XNWelcomeStyleDrawing : NSView
@property(nonatomic, copy) void (^draw)(NSRect bounds);
@end

@implementation XNWelcomeStyleDrawing
- (void)drawRect:(NSRect)rect {
  if (_draw) _draw(self.bounds);
}
@end

// An appearance choice: a small window above its name.
@interface XNWelcomeAppearanceCard : XNWelcomeAction
@property(nonatomic) BOOL selected;
@property(nonatomic, readonly) XNWelcomeStyleDrawing* picture;
@end

@implementation XNWelcomeAppearanceCard {
  NSView* _holder;
  CALayer* _ring;
}

- (instancetype)initWithFrame:(NSRect)frame title:(NSString*)title {
  if ((self = [super initWithFrame:frame])) {
    self.accessibilityRole = NSAccessibilityRadioButtonRole;
    self.accessibilityLabel = title;
    _holder = [[NSView alloc] initWithFrame:NSMakeRect(-3, NSHeight(frame) - kCardHeight - 3,
                                                       kCardWidth + 6, kCardHeight + 6)];
    _holder.wantsLayer = YES;
    [self addSubview:_holder];
    _picture = [[XNWelcomeStyleDrawing alloc] initWithFrame:NSMakeRect(3, 3, kCardWidth, kCardHeight)];
    _picture.wantsLayer = YES;
    _picture.layer.cornerRadius = 10;
    _picture.layer.cornerCurve = kCACornerCurveContinuous;
    _picture.layer.masksToBounds = YES;
    _picture.layer.borderWidth = 0.8;
    _picture.layer.borderColor = White(0.16).CGColor;
    [_holder addSubview:_picture];
    _ring = [CALayer layer];
    _ring.frame = _holder.bounds;
    _ring.cornerRadius = 13;
    _ring.cornerCurve = kCACornerCurveContinuous;
    [_holder.layer addSublayer:_ring];
    NSTextField* caption = Label(self, title, [NSFont systemFontOfSize:12 weight:NSFontWeightMedium], 0.86,
                                 NSMakeRect(0, 0, kCardWidth, 16), NSTextAlignmentCenter);
    [caption setAccessibilityElement:NO];
    [self refresh];
  }
  return self;
}

- (void)setSelected:(BOOL)selected {
  _selected = selected;
  self.accessibilityValue = @(selected);
  [self refresh];
}

- (void)refresh {
  const BOOL over = self.hovered, down = over && self.trackingPress;
  [CATransaction begin];
  [CATransaction setAnimationDuration:0.14];
  _ring.borderWidth = _selected ? 2 : 1;
  _ring.borderColor = (_selected ? Sky(0.98) : White(over ? 0.4 : 0)).CGColor;
  [CATransaction commit];
  if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
  const CGFloat scale = down ? 0.95 : over ? 1.03 : 1;
  CALayer* layer = _holder.layer;
  const CGPoint anchor = layer.anchorPoint;
  CABasicAnimation* animation = [CABasicAnimation animationWithKeyPath:@"transform"];
  animation.fromValue = [NSValue valueWithCATransform3D:(layer.presentationLayer ?: layer).transform];
  animation.duration = down ? 0.08 : 0.16;
  animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  layer.affineTransform = CGAffineTransformMake(scale, 0, 0, scale,
      (1 - scale) * (0.5 - anchor.x) * NSWidth(layer.bounds),
      (1 - scale) * (0.5 - anchor.y) * NSHeight(layer.bounds));
  [layer addAnimation:animation forKey:@"press"];
}
@end

@implementation XNWelcomeStylePicker {
  NSView* _intro;
  CAGradientLayer* _light;
  XNWelcomeNavigationButton* _back;
  XNWelcomeNavigationButton* _continue;
  NSArray<XNWelcomeAppearanceCard*>* _cards;
  NSInteger _appearance;
  XNColorDiscView* _disc;
  XNSchemeSelector* _scheme;
  XNSwatchGridView* _presets;
  XNSwatchCarousel* _carousel;
  NSArray<NSDictionary*>* _presetList;
  NSArray<NSView*>* _controls;  // Revealed in order after the heading.
}

- (instancetype)initWithFrame:(NSRect)frame
                       colors:(NSArray<NSString*>*)colors
                   appearance:(NSString*)appearance {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  _light = [CAGradientLayer layer];
  _light.type = kCAGradientLayerRadial;
  _light.frame = self.bounds;
  _light.startPoint = CGPointMake(0.72, 0.56);
  _light.endPoint = CGPointMake(1.2, 1.3);
  _light.colors = @[(__bridge id)White(0.07).CGColor, (__bridge id)White(0).CGColor];
  [self.layer addSublayer:_light];

  _intro = [[NSView alloc] initWithFrame:self.bounds];
  _intro.wantsLayer = YES;
  [self addSubview:_intro];
  _back = [[XNWelcomeNavigationButton alloc] initWithTitle:@"←  Back" style:XNWelcomeButtonLink];
  [_back setFrameOrigin:NSMakePoint(38, NSHeight(frame) - 36 - NSHeight(_back.frame))];
  _back.accessibilityLabel = @"Back";
  _back.target = self;
  _back.action = @selector(back:);
  [_intro addSubview:_back];

  NSFont* heading = [NSFont fontWithName:@"Poppins-SemiBold" size:36] ?:
      [NSFont systemFontOfSize:36 weight:NSFontWeightSemibold];
  NSFont* body = [NSFont systemFontOfSize:16];
  Label(_intro, @"Your browser,", heading, 1, NSMakeRect(48, 356, 400, 54));
  Label(_intro, @"your vibe", heading, 1, NSMakeRect(48, 313, 400, 54));
  Label(_intro, @"Style your browser with any color you like.", body, 0.76, NSMakeRect(49, 284, 380, 23));
  Label(_intro, @"Want a gradient? Tap a shape below the", body, 0.76, NSMakeRect(49, 262, 380, 23));
  Label(_intro, @"wheel to blend two or three colors.", body, 0.76, NSMakeRect(49, 240, 380, 23));

  NSMutableArray<XNWelcomeAppearanceCard*>* cards = [NSMutableArray array];
  NSInteger chosen = appearance ? [AppearanceNames() indexOfObject:appearance] : 0;
  _appearance = chosen == NSNotFound ? 0 : chosen;
  __weak XNWelcomeStylePicker* weakSelf = self;
  for (NSInteger i = 0; i < 3; ++i) {
    XNWelcomeAppearanceCard* card = [[XNWelcomeAppearanceCard alloc]
        initWithFrame:NSMakeRect(48 + i * (kCardWidth + kCardGap), 128, kCardWidth, kCardHeight + 22)
                title:AppearanceTitles()[i]];
    card.target = self;
    card.action = @selector(pickAppearance:);
    card.selected = i == _appearance;
    card.picture.draw = ^(NSRect r) {
      XNWelcomeStylePicker* me = weakSelf;
      if (!me) return;
      if (i != 0) {
        DrawMiniWindow(r, me->_disc.points, i == 2);
        return;
      }
      // Automatic: light on the left, dark on the right, split on the diagonal.
      DrawMiniWindow(r, me->_disc.points, false);
      [NSGraphicsContext saveGraphicsState];
      NSBezierPath* half = [NSBezierPath bezierPath];
      [half moveToPoint:NSMakePoint(NSMinX(r) + r.size.width * 0.62, NSMaxY(r))];
      [half lineToPoint:NSMakePoint(NSMaxX(r), NSMaxY(r))];
      [half lineToPoint:NSMakePoint(NSMaxX(r), NSMinY(r))];
      [half lineToPoint:NSMakePoint(NSMinX(r) + r.size.width * 0.38, NSMinY(r))];
      [half closePath];
      [half addClip];
      DrawMiniWindow(r, me->_disc.points, true);
      [NSGraphicsContext restoreGraphicsState];
    };
    [_intro addSubview:card];
    [cards addObject:card];
  }
  _cards = cards;

  _continue = [[XNWelcomeNavigationButton alloc] initWithTitle:@"Continue" style:XNWelcomeButtonPrimary];
  [_continue setFrameOrigin:NSMakePoint(50, 64)];
  _continue.target = self;
  _continue.action = @selector(next:);
  [_intro addSubview:_continue];

  // Xenon's own controls, wired the way its Customize Space panel wires them.
  _disc = [[XNColorDiscView alloc] initWithFrame:NSMakeRect(kColumn, 180, kColumnWidth,
                                                            [XNColorDiscView preferredHeight])];
  NSMutableArray<NSColor*>* saved = [NSMutableArray array];
  for (NSString* hex in colors) {
    NSColor* c = FromHex(hex);
    if (c && saved.count < 3) [saved addObject:c];
  }
  _disc.points = saved.count ? saved : [XNWelcomeStylePicker defaultPoints];
  _disc.onChange = ^{ [weakSelf colorsChanged]; };
  [self addSubview:_disc];

  _scheme = [[XNSchemeSelector alloc] initWithFrame:NSMakeRect(kColumn + (kColumnWidth - 174) / 2, 140, 174, 28)];
  _scheme.target = self;
  _scheme.action = @selector(schemeChanged:);
  [self addSubview:_scheme];

  _presetList = [XNColorDiscView orderedPresets];
  _presets = [[XNSwatchGridView alloc] initWithFrame:NSZeroRect];
  _presets.accessibilityLabel = @"Color and gradient presets";
  NSMutableArray* items = [NSMutableArray array];
  NSMutableArray* names = [NSMutableArray array];
  for (NSDictionary* preset in _presetList) {
    [items addObject:[XNColorDiscView colorsForPreset:preset]];
    [names addObject:preset[@"name"]];
  }
  _presets.items = items;
  _presets.names = names;
  // Size the strip to whole swatches: 6 per page, the edge insets and the
  // two 22pt chevrons (268pt, as in Xenon's panel). Any wider shows part of
  // the next page's first swatch.
  const NSInteger perPage = 6;
  const CGFloat stripWidth = perPage * (28 + 8) - 8 + 2 * 8 + 2 * 22;  // Stride 36, gap 8, edge inset 8.
  _carousel = [[XNSwatchCarousel alloc] initWithGrid:_presets perPage:perPage noun:@"presets" width:stripWidth];
  _carousel.frame = NSMakeRect(kColumn + (kColumnWidth - stripWidth) / 2, 82, stripWidth,
                               NSHeight(_carousel.frame));
  [self addSubview:_carousel];
  NSArray<NSDictionary*>* presetList = _presetList;
  _presets.onPick = ^(NSInteger i) {
    XNWelcomeStylePicker* me = weakSelf;
    [me->_disc applyPreset:presetList[i]];
  };
  _controls = @[_disc, _scheme, _carousel];

  _back.nextKeyView = _cards[0];
  _cards[0].nextKeyView = _cards[1];
  _cards[1].nextKeyView = _cards[2];
  _cards[2].nextKeyView = _disc;
  _disc.nextKeyView = _scheme;
  _scheme.nextKeyView = _carousel;
  _carousel.nextKeyView = _continue;
  _continue.nextKeyView = _back;
  self.nextKeyView = _back;
  [self refreshControls];
  return self;
}

// Lavender (OKLCH 0.748 / 0.150 / 304.7) with points 88 degrees either side,
// all at its lightness, so the disc reads the set as Analogous.
+ (NSArray<NSColor*>*)defaultPoints {
  const CGFloat L = 0.748, C = 0.150, hue = 304.7 * M_PI / 180, spread = 88 * M_PI / 180;
  return @[[XNColorDiscView colorWithOKLCHLightness:L chroma:C hue:hue],
           [XNColorDiscView colorWithOKLCHLightness:L chroma:C hue:hue + spread],
           [XNColorDiscView colorWithOKLCHLightness:L chroma:C hue:hue - spread]];
}

- (NSArray<NSColor*>*)points { return _disc.points; }

- (NSArray<NSString*>*)colors {
  NSMutableArray* hex = [NSMutableArray array];
  for (NSColor* c in _disc.points) [hex addObject:Hex(c)];
  return hex;
}

- (NSString*)appearanceName { return AppearanceNames()[_appearance]; }

- (BOOL)acceptsFirstResponder { return YES; }

- (void)back:(id)sender { self.onBack(); }
- (void)next:(id)sender { self.onContinue(); }

- (void)pickAppearance:(XNWelcomeAppearanceCard*)card {
  _appearance = [_cards indexOfObjectIdenticalTo:card];
  for (XNWelcomeAppearanceCard* c in _cards) {
    c.selected = c == card;
    NSAccessibilityPostNotification(c, NSAccessibilityValueChangedNotification);
  }
}

- (void)schemeChanged:(XNSchemeSelector*)sender {
  if (sender.selectedSegment >= 0) {
    _disc.scheme = (XNColorScheme)sender.selectedSegment;  // Notifies.
  }
}

- (void)colorsChanged {
  [self refreshControls];
  if (self.onColorsChanged) self.onColorsChanged(_disc.points);
}

// As XNCustomizeSpacePanel -refreshControls: the scheme selector follows the
// disc and takes the primary colour; a preset matching the colours is selected.
- (void)refreshControls {
  _scheme.tintColor = _disc.points.firstObject;
  _scheme.selectedSegment = _disc.scheme == XNColorSchemeCustom ? -1 : (NSInteger)_disc.scheme;
  NSInteger match = -1;
  NSArray<NSColor*>* now = _disc.points;
  for (NSUInteger i = 0; i < _presetList.count && match < 0; ++i) {
    NSArray<NSColor*>* c = [XNColorDiscView colorsForPreset:_presetList[i]];
    if (c.count != now.count) continue;
    BOOL same = YES;
    for (NSUInteger k = 0; k < c.count && same; ++k) {
      NSColor* a = [c[k] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      NSColor* b = [now[k] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      same = std::fabs(a.redComponent - b.redComponent) < 0.012 &&
             std::fabs(a.greenComponent - b.greenComponent) < 0.012 &&
             std::fabs(a.blueComponent - b.blueComponent) < 0.012;
    }
    if (same) match = i;
  }
  if (match != _presets.selectedIndex) {
    _presets.selectedIndex = match;
    [_carousel showSelectedPage];
  }
  for (XNWelcomeAppearanceCard* card in _cards) card.picture.needsDisplay = YES;
}

// Bring in the heading, then the controls left to right, as the app view does.
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion {
  _light.opacity = progress;
  _intro.alphaValue = reduceMotion ? progress : xn_water::smooth(0.20, 0.78, progress);
  if (!reduceMotion) [_intro setFrameOrigin:NSMakePoint(0, -10 * (1 - _intro.alphaValue))];
  NSInteger i = 0;
  for (NSView* view in _controls) {
    const double start = 0.24 + 0.08 * i++;
    const CGFloat p = reduceMotion ? progress : xn_water::smooth(start, start + 0.51, progress);
    view.alphaValue = p;
    if (!reduceMotion) view.layer.affineTransform = CGAffineTransformMakeTranslation(12 * (1 - p), -8 * (1 - p));
  }
}

- (void)previewStep:(int)step {
  switch (step) {
    case 0: _scheme.selectedSegment = XNColorSchemeAnalogous; [self schemeChanged:_scheme]; break;
    case 1: [_presets pickItemAtIndex:12]; break;
    case 2: [_cards[2] accessibilityPerformPress]; break;
    default: [_continue accessibilityPerformPress]; break;
  }
}
@end
