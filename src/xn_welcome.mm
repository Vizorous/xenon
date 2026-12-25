// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The first-launch welcome (xn_welcome.h), ported from the welcome lab. A
// water drop lands on the screen and its ripples bend whatever is on the
// display (other apps, text, desktop), without Screen Recording permission.
//
// Liquid Glass reads what is behind a window through Core Animation's private
// backdrop layer (CABackdropLayer): the window server composites everything
// under the layer and runs the layer's filters on it; the app never sees the
// pixels. One of those filters is "displacementMap". Measured on macOS 27.2:
//   output(p) = backdrop(p + (mask.rg - inputOffset) * inputAmount)  [points]
//   x right, y up; mask.b = blend with the undisplaced backdrop (1 = full);
//   the mask is stretched over the layer. inputOffset 0.5 = mid-grey is identity.
// The water starts radial. During the final stretch the crest becomes
// the boundary of an NSGlassEffectView, which stays after the water settles.
//
// Private API: CABackdropLayer (windowServerAware), CAFilter
// +filterWithType: (displacementMap, chromaticAberrationMap, variableBlur,
// gaussianBlur) with inputMaskImage / inputAmount / inputOffset /
// inputRadius. All in PrivateCA below; a missing class skips the welcome.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"

#import <AVFAudio/AVFAudio.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

#include <algorithm>
#include <cmath>
#include <vector>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_default.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_passwords.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_privacy.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_style.h"
#include "chrome/browser/ui/cocoa/xenon/xn_welcome_water.h"

namespace {

namespace PrivateCA {

// A layer showing the window server's composite of everything behind it.
CALayer* MakeBackdropLayer() {
  Class cls = NSClassFromString(@"CABackdropLayer");
  if (!cls) {
    return nil;
  }
  CALayer* layer = [cls layer];
  [layer setValue:@YES forKey:@"windowServerAware"];  // Include other apps.
  return layer;
}

// +[CAFilter filterWithType:].
id MakeFilter(NSString* type) {
  Class cls = NSClassFromString(@"CAFilter");
  return cls ? ((id (*)(id, SEL, id))objc_msgSend)(cls, @selector(filterWithType:), type) : nil;
}

}  // namespace PrivateCA

}  // namespace

static constexpr double kPaneW = 810, kPaneH = 510, kPaneRadius = 54;

// Use the native glass contour for every layer that paints up to the rim.
static void ClipToPane(CALayer* layer) {
  layer.cornerCurve = kCACornerCurveContinuous;
  layer.cornerRadius = kPaneRadius;
  layer.masksToBounds = YES;
}

static constexpr double kSettled = xn_water::Drop::duration;
static constexpr double kGreetingGlintStart = kSettled + 0.55;
static constexpr double kHelloEnd = kSettled + 1.35;
static constexpr double kLiftStart = kHelloEnd + 2.50;
static constexpr double kGreetingGlintEnd = kLiftStart - 0.10;
static constexpr double kLiftEnd = kLiftStart + 0.90;
static constexpr double kMarkStart = kLiftEnd + 0.20;
static constexpr double kTintEnd = kSettled + 1.65;
static constexpr double kMarkEnd = kMarkStart + 2.40;
static constexpr double kButtonStart = kMarkEnd + 0.70;
static constexpr double kButtonEnd = kButtonStart + 0.40;
static constexpr double kPickerDuration = 0.68;
static constexpr double kPressDelay = 0.18;
static const double kCell = 1.5;       // Points per mask pixel.
static const double kMaxShift = 24.0;  // Mask range: +-kMaxShift points.
static constexpr double kFrostRadius = 5.0;
static constexpr float kTintOpacity = 0.82f;
using xn_water::smooth;

// Zero speed and acceleration at both ends, with more time spent settling
// than accelerating. Keep the wave physics on their original timing curve.
static double XNWelcomeEase(double start, double end, double age) {
  const double t = std::clamp((age - start) / (end - start), 0.0, 1.0);
  return t * t * t * (20 + t * (-45 + t * (36 - 10 * t)));
}

// The pane's tint for a picked colour. Clear glass lifts what is under it, so
// go darker than the colour itself: the default #213A69 gives the original
// navy (#000D31 at the top, #00061E at the bottom).
static NSColor* PaneTint(NSColor* color, double depth) {
  CGFloat L, C, h;
  [XNColorDiscView getOKLCHForColor:color lightness:&L chroma:&C hue:&h];
  return [XNColorDiscView colorWithOKLCHLightness:L * depth chroma:C hue:h];
}

// Static projection from the panel onto the water. The small variation in
// path length is shared by the incident wave and the glass contact mask.
static double WaterDistance(double x, double y) {
  return std::hypot(x, y) * (1 + 0.011 * std::sin(x / 84 + y / 122) +
                           0.006 * std::sin(y / 52 - x / 148));
}

struct SurfacePoint {
  float nx, ny, radius, edgeWeight;
  int edgeRadius;
};

static SurfacePoint Project(double x, double y) {
  const double r = std::max(1e-6, std::hypot(x, y));
  // Nearest point on the rounded rim, in the outer band where the
  // projection is unique. Interior pixels use only the passing waves.
  const double cx = std::clamp(x, kPaneRadius - kPaneW / 2, kPaneW / 2 - kPaneRadius);
  const double cy = std::clamp(y, kPaneRadius - kPaneH / 2, kPaneH / 2 - kPaneRadius);
  const double d = std::hypot(x - cx, y - cy);
  const double scale = kPaneRadius / std::max(d, 1e-6);
  const double edge = WaterDistance(cx + (x - cx) * scale, cy + (y - cy) * scale);
  return {float(x / r), float(y / r), float(WaterDistance(x, y)),
          float(smooth(0, kPaneRadius - 8, d)), int(std::round(edge))};
}

// Small beads thrown off the impact crown. In a nearly overhead view
// their height changes the apparent size and position of the refracting
// lens. Each bead makes a short capillary wave when it lands.
struct Bead {
  double x, y, radius, airborne, landed;

  Bead(double age, double angle, double speed, double flight, double size) {
    const double t = std::clamp(age - 0.07, 0.0, flight);
    const double height = 0.5 * 1600 * t * (flight - t);
    const double distance = (12 + t * speed) * (1 + height / 460);
    x = distance * std::cos(angle);
    y = distance * std::sin(angle) + height * 0.24;
    radius = size * (1 + height / 220);
    airborne = smooth(0, 0.04, t) * smooth(0, 0.035, flight - t);
    landed = age - 0.07 - flight;
  }

  void refract(double px, double py, double& dx, double& dy, double& glint) const {
    const double u = px - x, v = py - y;
    const double r2 = u * u + v * v;
    if (landed >= 0) {
      if (landed >= 0.32) return;
      const double r = std::sqrt(r2);
      const double q = (r - 158 * landed) / (4 + 17 * landed);
      if (std::abs(q) > 3) return;
      const double shift = radius * q * std::exp(-q * q * 0.5) *
          smooth(0, 0.04, landed) * (1 - smooth(0.04, 0.32, landed)) / std::max(r, 1.0);
      dx += u * shift;
      dy += v * shift;
    } else if (airborne > 0 && r2 < 1.5 * radius * radius) {
      const double a = r2 / (radius * radius);
      const double opacity = airborne * (1 - smooth(0.64, 1.44, a));
      dx -= opacity * (dx + 1.55 * u);
      dy -= opacity * (dy + 1.55 * v);
      const double hx = u / radius + 0.34, hy = v / radius - 0.44;
      glint += opacity * (0.79 * std::exp(-11 * (hx * hx + hy * hy)) -
                         0.32 * a + 0.4 * smooth(0.18, 0.85, -v / radius));
    }
  }
};

// Vector geometry of AppIcon.icon/Assets/X (2).png and X (1).png.
// On the 2000 px canvas each cap extends 150 px from its centre.
// The rendered icon carries the descending stroke over the rising one.
static CGPathRef CreateXenonStroke(bool rising) {
  CGMutablePathRef axis = CGPathCreateMutable();
  CGPathMoveToPoint(axis, nullptr, 262, rising ? 262 : 1738);
  CGPathAddLineToPoint(axis, nullptr, 1738, rising ? 1738 : 262);
  CGPathRef bar = CGPathCreateCopyByStrokingPath(axis, nullptr, 300, kCGLineCapRound,
                                                kCGLineJoinRound, 4);
  CGPathRelease(axis);
  return bar;
}

// Feather the light independently of the refracting glass below it.
static CAShapeLayer* SoftRim(CGRect bounds, CGPathRef path, CGFloat width, CGFloat radius) {
  CAShapeLayer* edge = [CAShapeLayer layer];
  edge.frame = bounds;
  edge.contentsScale = 3;
  edge.path = path;
  edge.fillColor = nil;
  edge.strokeColor = NSColor.whiteColor.CGColor;
  edge.lineWidth = width;
  edge.lineJoin = kCALineJoinRound;
  id blur = PrivateCA::MakeFilter(@"gaussianBlur");
  if (blur) {
    [blur setValue:@(radius) forKey:@"inputRadius"];
    edge.filters = @[blur];
  }
  return edge;
}

enum class Stroke { Letter, Back, Front, Greeting };

// Derive a bevel from distance to the outline. This small static map bends
// the live backdrop along both sides of the stroke, including the counters.
static CALayer* GlassLettering(CGPathRef outlinePath, Stroke stroke = Stroke::Letter) {
  const bool greeting = stroke == Stroke::Greeting;
  const bool isX = stroke == Stroke::Back || stroke == Stroke::Front;
  const bool frontStroke = stroke == Stroke::Front;
  // Keep the greeting at its typeset size and normalize the logo variants.
  const CGRect ink = CGPathGetPathBoundingBox(outlinePath);
  const double fit = greeting ? 1 : 180 / ink.size.height;
  // Leave room for the greeting's blurred sweep above and below the ink.
  const double margin = greeting ? 8 : 2;
  const CGRect bounds = CGRectMake(0, 0, std::ceil(ink.size.width * fit) + 2 * margin,
                                  (greeting ? std::ceil(ink.size.height) : 180) + 2 * margin);
  const CGAffineTransform center = CGAffineTransformMake(fit, 0, 0, fit,
      CGRectGetMidX(bounds) - fit * CGRectGetMidX(ink), CGRectGetMidY(bounds) - fit * CGRectGetMidY(ink));
  CGPathRef path = CGPathCreateCopyByTransformingPath(outlinePath, &center);
  constexpr int scale = 3;
  const int w = bounds.size.width * scale, h = bounds.size.height * scale;
  std::vector<uint8_t> alpha(w * h);
  CGContextRef ctx = CGBitmapContextCreate(alpha.data(), w, h, 8, w, nullptr, kCGImageAlphaOnly);
  CGContextScaleCTM(ctx, scale, scale);
  CGContextAddPath(ctx, path);
  CGContextFillPath(ctx);
  CGContextRelease(ctx);

  // One-pixel exterior border keeps all samples valid at the extrema.
  const int stride = w + 2;
  std::vector<float> dist(stride * (h + 2));
  for (int y = 0; y < h; ++y) {
    for (int x = 0; x < w; ++x) {
      int j = (y + 1) * stride + x + 1;
      dist[j] = alpha[y*w+x] / 255.f + std::min({dist[j-1], dist[j-stride],
          dist[j-stride-1] + 0.4142f, dist[j-stride+1] + 0.4142f});
      if (!alpha[y*w+x]) dist[j] = 0;
    }
  }
  for (int j = h * stride + w; j > stride; --j) {
    dist[j] = std::min({dist[j], dist[j+1] + 1, dist[j+stride] + 1,
                        dist[j+stride-1] + 1.4142f, dist[j+stride+1] + 1.4142f});
  }
  NSMutableData* map = [NSMutableData dataWithLength:w*h*4];
  auto* pixels = static_cast<uint8_t*>(map.mutableBytes);
  for (int y = 0; y < h; ++y) {
    for (int x = 0; x < w; ++x) {
      int j = (y + 1) * stride + x + 1;
      const double depth = dist[j] / scale;
      const double nx = (dist[j+1] - dist[j-1]) * 0.5;
      const double ny = (dist[j-stride] - dist[j+stride]) * 0.5;
      // Keep the four junctions straight. Refracting the other bar's rim
      // here pulls its ends back into the crossing.
      const double transmission = frontStroke
          ? smooth(22, 38, std::hypot(x - w * 0.5, y - h * 0.5) / scale) : 1;
      const double bend = 104 * (1 - smooth(0, greeting ? 3 : 12, depth)) * transmission;
      *pixels++ = std::lround(128 + bend * nx);
      *pixels++ = std::lround(128 + bend * ny);
      *pixels++ = 255;
      *pixels++ = 255;
    }
  }
  CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)map);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate(w, h, 8, 32, w*4, space, kCGImageAlphaPremultipliedLast,
                                   provider, nullptr, true, kCGRenderingIntentDefault);
  CALayer* letter = [CALayer layer];
  letter.bounds = bounds;
  letter.shadowPath = path;
  if (greeting) {
    letter.shadowColor = [NSColor colorWithSRGBRed:0.84 green:0.93 blue:1 alpha:1].CGColor;
    letter.shadowOpacity = 0.44;
    letter.shadowOffset = CGSizeZero;
    letter.shadowRadius = 9;
  } else {
    letter.shadowOpacity = isX ? 0.30 : 0.29;
    letter.shadowOffset = CGSizeMake(0, isX ? -0.8 : -5);
    letter.shadowRadius = isX ? 1.3 : 10;
    if (isX) {
      letter.shadowColor = [NSColor colorWithSRGBRed:0.03 green:0.07 blue:0.16 alpha:1].CGColor;
    }
  }
  auto outline = [&]() {
    CAShapeLayer* shape = [CAShapeLayer layer];
    shape.frame = bounds;
    shape.path = path;
    shape.contentsScale = scale;
    return shape;
  };
  CALayer* lens = PrivateCA::MakeBackdropLayer();
  // Refract the pane under the letters (frost and tint), not the apps
  // behind the window: those read as flat grey through the face.
  [lens setValue:@NO forKey:@"windowServerAware"];
  lens.frame = bounds;
  lens.mask = outline();
  id filter = PrivateCA::MakeFilter(@"displacementMap");
  if (filter) {
    [filter setValue:[NSValue valueWithPoint:NSMakePoint(128.0 / 255, 128.0 / 255)] forKey:@"inputOffset"];
    [filter setValue:@(greeting ? 4 : frontStroke ? 22 * 0.87890625 : 22) forKey:@"inputAmount"];
    [filter setValue:(__bridge id)image forKey:@"inputMaskImage"];
    lens.filters = @[filter];
  }
  [letter addSublayer:lens];
  CGImageRelease(image);
  CGDataProviderRelease(provider);
  CGColorSpaceRelease(space);

  // Translucent face and a thin directional specular rim.
  auto shine = [&](NSArray* stops, CGFloat line) {
    CAGradientLayer* light = [CAGradientLayer layer];
    light.frame = bounds;
    light.startPoint = CGPointMake(0.08, 1);
    light.endPoint = CGPointMake(0.92, 0);
    light.colors = stops;
    CAShapeLayer* mask = outline();
    if (line > 0) {
      mask.fillColor = nil;
      mask.strokeColor = NSColor.whiteColor.CGColor;
      mask.lineWidth = line;
    }
    light.mask = mask;
    [letter addSublayer:light];
    return light;
  };
  auto white = [](CGFloat alpha) { return (__bridge id)[NSColor colorWithWhite:1 alpha:alpha].CGColor; };
  if (isX) {
    // Plain white glass: no sky-blue tint on the face, crossing or rim.
    // Overlay-blend the face so it lifts the pane colour under it instead of
    // washing it to grey; the rim stays plain white.
    // No extra highlight where the bars cross: the face stays even.
    CAGradientLayer* face = shine(@[white(0.78), white(0.55), white(0.68)], 0);
    face.compositingFilter = @"overlayBlendMode";
    // Overlay barely lifts a dark pane: a faint plain white adds the body.
    shine(@[white(0.13), white(0.09), white(0.11)], 0);
    CAGradientLayer* rim = shine(@[white(0.74), white(0.65), white(0.52), white(0.58)], 0.95);
    rim.startPoint = CGPointMake(0.5, 1);
    rim.endPoint = CGPointMake(0.5, 0);
    rim.locations = @[@0, @0.12, @0.88, @1];
  } else if (greeting) {
    shine(@[white(0.68), white(0.52), white(0.62), white(0.48), white(0.65)], 0);
    // Clip the diffuse light to the inside of each letter, including counters.
    CALayer* innerGlow = [CALayer layer];
    innerGlow.frame = bounds;
    innerGlow.mask = outline();
    [innerGlow addSublayer:SoftRim(bounds, path, 2.4, 1.4)];
    innerGlow.opacity = 0.15;
    [letter addSublayer:innerGlow];
  } else {
    shine(@[white(0.39), white(0.13), white(0.24), white(0.09), white(0.3)], 0);
    shine(@[white(0.98), white(0.24), white(0.8), white(0.2), white(0.93)], 1.35);
  }
  CGPathRelease(path);
  return letter;
}

static CALayer* CreateGreeting() {
  // Shape the entire line first so the refracting outline preserves Poppins
  // spacing, kerning and counters.
  NSFont* font = [NSFont fontWithName:@"Poppins-SemiBold" size:62] ?:
      [NSFont systemFontOfSize:62 weight:NSFontWeightSemibold];
  NSAttributedString* text = [[NSAttributedString alloc] initWithString:@"Hello there!"
                                                           attributes:@{NSFontAttributeName:font}];
  CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
  CGMutablePathRef path = CGPathCreateMutable();
  for (id item in (__bridge NSArray*)CTLineGetGlyphRuns(line)) {
    CTRunRef run = (__bridge CTRunRef)item;
    CTFontRef face = (CTFontRef)CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
    for (CFIndex i = 0; i < CTRunGetGlyphCount(run); ++i) {
      CGGlyph glyph;
      CGPoint pos;
      CTRunGetGlyphs(run, CFRangeMake(i, 1), &glyph);
      CTRunGetPositions(run, CFRangeMake(i, 1), &pos);
      CGAffineTransform offset = CGAffineTransformMakeTranslation(pos.x, pos.y);
      CGPathRef outline = CTFontCreatePathForGlyph(face, glyph, &offset);
      if (!outline) continue;
      CGPathAddPath(path, nullptr, outline);
      CGPathRelease(outline);
    }
  }
  CFRelease(line);
  CALayer* greeting = GlassLettering(path, Stroke::Greeting);
  CGPathRelease(path);
  return greeting;
}

static CAGradientLayer* RimGlint(CGRect bounds, CGPathRef path, CGFloat width, CGFloat radius) {
  CAGradientLayer* glint = [CAGradientLayer layer];
  glint.frame = bounds;
  glint.mask = SoftRim(bounds, path, width, radius);
  glint.opacity = 0;
  return glint;
}

static CAGradientLayer* AddGreetingGlint(CALayer* greeting) {
  // Clip after feathering the stroke so the highlight follows the inner edge
  // of each glyph, including the holes in the e and o. The halo stays still.
  CAShapeLayer* ink = [CAShapeLayer layer];
  ink.frame = greeting.bounds;
  ink.contentsScale = 3;
  ink.path = greeting.shadowPath;
  CALayer* clipped = [CALayer layer];
  clipped.frame = greeting.bounds;
  clipped.mask = ink;
  [greeting addSublayer:clipped];
  CAGradientLayer* glint = RimGlint(greeting.bounds, ink.path, 6.4, 0.85);
  [clipped addSublayer:glint];
  // A broad white core keeps the sweep visible over the luminous face.
  auto white = [](CGFloat a) { return (__bridge id)[NSColor colorWithWhite:1 alpha:a].CGColor; };
  glint.colors = @[white(0), white(0.18), white(0.88), white(1), white(0.88), white(0.18), white(0)];
  glint.locations = @[@0, @0.18, @0.38, @0.5, @0.62, @0.82, @1];
  return glint;
}

static CAGradientLayer* XenonGlint(CALayer* rear, CALayer* front) {
  // Join only the rim paths so the glints never catch the internal crossing.
  CGPathRef outline = CGPathCreateCopyByUnioningPath(rear.shadowPath, front.shadowPath, false);
  if (!outline) return nil;
  CAGradientLayer* glint = RimGlint(front.bounds, outline, 2.15, 0.4);
  CGPathRelease(outline);
  glint.type = kCAGradientLayerConic;
  glint.startPoint = CGPointMake(0.5, 0.5);
  auto white = [](CGFloat a) { return (__bridge id)[NSColor colorWithWhite:1 alpha:a].CGColor; };
  // Six distinct reflections share one rotation. Vary the lengths of
  // their tails and leave the seam in the dim gap between highlights.
  glint.colors = @[
    white(0.08), white(0.34), white(0.86), white(0.36), white(0.08),
    white(0.08), white(0.27), white(0.70), white(0.32), white(0.08),
    white(0.08), white(0.45), white(0.98), white(0.48), white(0.08),
    white(0.08), white(0.29), white(0.76), white(0.30), white(0.08),
    white(0.08), white(0.38), white(0.91), white(0.42), white(0.08),
    white(0.08), white(0.26), white(0.72), white(0.28), white(0.08)
  ];
  glint.locations = @[
    @0,    @0.047,  @0.080, @0.1075, @0.15,
    @0.17, @0.203,  @0.225, @0.247,  @0.28,
    @0.31, @0.3715, @0.410, @0.443,  @0.49,
    @0.50, @0.5375, @0.565, @0.587,  @0.62,
    @0.64, @0.692,  @0.725, @0.7525, @0.81,
    @0.83, @0.8825, @0.910, @0.932,  @1
  ];
  return glint;
}

static void UpdateXenonGlint(CAGradientLayer* glint, double t) {
  // Rotate the highlights clockwise in the unflipped canvas. The mask stays still.
  const double angle = M_PI_4 * (0.65 * t + 0.35 * smooth(0, 1, t));
  glint.endPoint = CGPointMake(0.5 - 0.5 * std::sin(angle), 0.5 - 0.5 * std::cos(angle));
  const double strength = 0.16 * smooth(0, 0.18, t) + 0.46 * smooth(0.08, 0.62, t);
  glint.opacity = strength * (1 - smooth(0.62, 1, t));
}

static void PositionGreeting(CALayer* greeting, CAGradientLayer* glint, CGPoint center,
                             double age, BOOL reduceMotion) {
  const double lift = reduceMotion ? 1 : XNWelcomeEase(kLiftStart, kLiftEnd, age);
  const double shrink = reduceMotion ? 1 : XNWelcomeEase(kLiftStart + 0.06, kLiftEnd, age);
  const double scale = 1 - 0.28 * shrink;
  greeting.position = CGPointMake(center.x, center.y + (kPaneH / 2 - 82) * lift);
  greeting.affineTransform = CGAffineTransformMakeScale(scale, scale);
  greeting.opacity = smooth(kSettled, kHelloEnd, age);

  // Let the letters become visible before the light reaches the top left.
  // Correct for the unit-square gradient stretching across the wide text.
  if (!reduceMotion && age > kGreetingGlintStart && age < kGreetingGlintEnd) {
    const double t = (age - kGreetingGlintStart) / (kGreetingGlintEnd - kGreetingGlintStart);
    const CGSize size = glint.bounds.size;
    const double tilt = std::tan(20 * M_PI / 180);
    // Clear both corners with the full band, including the faint tails.
    constexpr double halfBand = 28;
    const double travel = size.height + size.width * tilt + 2 * halfBand;
    const double y = 0.5 + (0.5 - t) * travel / size.height;
    const double slope = tilt * size.width / size.height;
    const double dy = halfBand / (size.height * (1 + slope * slope));
    const double dx = slope * dy;
    glint.startPoint = CGPointMake(0.5 - dx, y + dy);
    glint.endPoint = CGPointMake(0.5 + dx, y - dy);
    glint.opacity = 1;
  } else {
    glint.opacity = 0;
  }
}


// Borderless windows need to opt in to key and main status.
@interface XNWelcomeWindow : NSWindow
@property(nonatomic, copy) void (^onEscape)(void);
@property(nonatomic, copy) void (^onClose)(void);
@end

@implementation XNWelcomeWindow
- (BOOL)canBecomeKeyWindow {
  return YES;
}
- (BOOL)canBecomeMainWindow {
  return YES;
}
- (void)cancelOperation:(id)sender {
  self.onEscape();
}
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  NSString* key = event.charactersIgnoringModifiers;
  if ([key isEqualToString:@"\x1b"]) {
    self.onEscape();
    return YES;
  }
  if (event.modifierFlags & NSEventModifierFlagCommand) {
    if ([key isEqualToString:@"q"]) {
      [NSApp terminate:nil];
    } else if ([key isEqualToString:@"w"]) {
      self.onClose();
    }
    // Nothing else of the app's menu (Cmd+N, Cmd+T...) while it is open:
    // the browser window comes after the welcome.
    return YES;
  }
  return [super performKeyEquivalent:event];
}
@end

@implementation XNWelcomeChoices

+ (instancetype)defaultChoices {
  XNWelcomeChoices* choices = [[XNWelcomeChoices alloc] init];
  choices.appearance = XNAppearanceChoiceSystem;
  choices.spaceColors = [XNWelcomeStylePicker defaultPoints];
  NSMutableDictionary* services = [NSMutableDictionary dictionary];
  for (NSString* key in [XNWelcomePrivacyPicker serviceKeys]) {
    services[[@"helium." stringByAppendingString:key]] = @YES;  // As in Helium.
  }
  choices.heliumServices = services;
  choices.searchEngine = @"duckduckgo";
  choices.appURLs = @[];
  choices.tour = XNTourTrackNone;
  return choices;
}

- (NSString*)description {
  return [NSString stringWithFormat:@"<XNWelcomeChoices completed=%d appearance=%ld colors=%lu "
                                    @"services=%@ search=%@ "
                                    @"apps=%@ passwords=%@ default=%d tour=%ld>",
                                    _completed, (long)_appearance, (unsigned long)_spaceColors.count,
                                    _heliumServices, _searchEngine,
                                    _appURLs,
                                    _passwordManagerExtensionID, _makeDefaultBrowser, (long)_tour];
}

@end

@implementation XNWelcomeController {
  NSScreen* _screen;
  XNWelcomeWindow* _window;
  void (^_completion)(XNWelcomeChoices*);
  XNWelcomeChoices* _choices;
  CALayer* _backdrop;
  CALayer* _frost;
  CALayer* _shade;  // Soft light and shadow on the slopes.
  id _refract;
  id _chroma;  // chromaticAberrationMap: colour fringes where the light bends most.
  id _blur;  // variableBlur: blur strength from a mask, no uniform blur.
  CADisplayLink* _link;
  NSView* _glass;
  XNWelcomeNavigationButton* _startButton;
  XNWelcomeChoicePicker* _importPicker;
  NSView<XNWelcomeImportSteps>* _importSteps;  // Shown in _importPicker's place.
  XNWelcomeStylePicker* _style;
  XNWelcomePrivacyPicker* _privacy;
  XNWelcomeAppPicker* _picker;
  XNWelcomePasswordPicker* _passwords;
  XNWelcomeChoicePicker* _default;
  XNWelcomeChoicePicker* _tourPage;  // The last page: how much of a tour.
  NSArray<NSView*>* _pages;
  // The import in the steps shown runs (in the background).
  BOOL _importStarted;
  // What has been imported so far, and what it was before the running import.
  BOOL _imported, _sidebarImported, _wasImported, _wasSidebarImported;
  // Page zero is the greeting. _page eases towards _target and
  // starts moving at _moveAfter (age), after a forward press settles.
  double _page, _lastAge, _moveAfter;
  int _target;
  double _finishAt;
  int _previewSteps;
  double _clickedAt;
  NSArray<CAGradientLayer*>* _tintAccents;  // The second and third colours.
  BOOL _reduceMotion, _introComplete, _quiet, _finished;
  CAGradientLayer* _tint;
  CALayer* _greeting;
  CAGradientLayer* _greetingGlint;
  CALayer* _monogram;
  CAGradientLayer* _xGlint;
  NSSize _size;
  CFTimeInterval _start;
  AVAudioPlayer* _dropSound;
  xn_water::Drop _drop;
  std::vector<SurfacePoint> _surface;
}

- (instancetype)initWithScreen:(NSScreen*)screen quiet:(BOOL)quiet {
  if ((self = [super init])) {
    _screen = screen;
    _quiet = quiet;
    _choices = [XNWelcomeChoices defaultChoices];
  }
  return self;
}

- (NSWindow*)window {
  return _window;
}

- (BOOL)finished {
  return _finished;
}

- (int)page {
  return _target;
}

- (BOOL)introComplete {
  return _introComplete;
}

- (NSView*)startButton {
  return _startButton;
}

- (NSView*)pageView {
  return _target ? _pages[_target - 1] : nil;
}

// Ends the welcome at once: no glass (an older macOS), or the window could
// not be placed. The browser comes up with the defaults.
- (void)abandon:(NSString*)why {
  NSLog(@"Xenon welcome skipped: %@", why);
  _finished = YES;
  void (^completion)(XNWelcomeChoices*) = _completion;
  _completion = nil;
  XNWelcomeChoices* choices = _choices;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (completion) {
      completion(choices);
    }
  });
}

- (void)showWithCompletion:(void (^)(XNWelcomeChoices*))completion {
  if (_window || _finished) {
    return;
  }
  _completion = [completion copy];
  XNWelcomeRegisterFonts();
  NSScreen* screen = _screen ?: NSScreen.mainScreen ?: NSScreen.screens.firstObject;
  _size = NSMakeSize(kPaneW, kPaneH);
  NSRect frame = NSMakeRect(std::round(NSMidX(screen.frame) - kPaneW / 2),
                            std::round(NSMidY(screen.frame) - kPaneH / 2), kPaneW, kPaneH);
  if (!screen || !NSContainsRect(screen.frame, NSInsetRect(frame, -32, -32))) {
    return [self abandon:@"no screen fits the pane"];
  }
  if (@available(macOS 26.0, *)) {
  } else {
    return [self abandon:@"needs macOS 26 glass"];
  }
  for (int j = 0; j < kPaneH / kCell; ++j) {
    for (int i = 0; i < kPaneW / kCell; ++i) {
      _surface.push_back(Project((i + 0.5) * kCell - kPaneW / 2, kPaneH / 2 - (j + 0.5) * kCell));
    }
  }

  _backdrop = PrivateCA::MakeBackdropLayer();
  _refract = PrivateCA::MakeFilter(@"displacementMap");
  _chroma = PrivateCA::MakeFilter(@"chromaticAberrationMap");
  [_chroma setValue:[NSValue valueWithPoint:NSMakePoint(128.0 / 255, 128.0 / 255)] forKey:@"inputOffset"];
  [_chroma setValue:@(2 * kMaxShift * 0.075) forKey:@"inputAmount"];
  _blur = PrivateCA::MakeFilter(@"variableBlur");
  [_blur setValue:@3.0 forKey:@"inputRadius"];
  if (!_backdrop || !_refract) {
    return [self abandon:@"CABackdropLayer / displacementMap filter not available"];
  }
  [_refract setValue:[NSValue valueWithPoint:NSMakePoint(128.0 / 255, 128.0 / 255)] forKey:@"inputOffset"];
  [_refract setValue:@(2 * kMaxShift) forKey:@"inputAmount"];

  frame = NSInsetRect(frame, -32, -32);
  _window = [[XNWelcomeWindow alloc] initWithContentRect:frame
                                               styleMask:NSWindowStyleMaskBorderless
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
  [_window setFrame:frame display:NO];
  _window.animationBehavior = NSWindowAnimationBehaviorNone;
  _window.level = NSFloatingWindowLevel;
  _window.opaque = NO;
  _window.backgroundColor = NSColor.clearColor;
  _window.hasShadow = NO;
  _window.ignoresMouseEvents = YES;
  _window.releasedWhenClosed = NO;
  _window.title = @"Welcome to Xenon";
  _window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary |
                               NSWindowCollectionBehaviorFullScreenAuxiliary;
  // Leave space outside the panel so the glass can sample past the rim.
  NSView* canvas = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
  canvas.wantsLayer = YES;
  _window.contentView = canvas;
  NSView* root = [[NSView alloc] initWithFrame:NSMakeRect(32, 32, _size.width, _size.height)];
  root.wantsLayer = YES;
  [canvas addSubview:root];
  ClipToPane(root.layer);
  // Keep the same unfiltered backdrop behind native glass throughout.
  // The separate water layer can now disappear without swapping filters.
  CALayer* clearBackdrop = PrivateCA::MakeBackdropLayer();
  clearBackdrop.frame = root.bounds;
  [root.layer addSublayer:clearBackdrop];
  _backdrop.hidden = YES;
  [root.layer addSublayer:_backdrop];
  // Soften the backdrop below the native glass, leaving its rim sharp.
  // Reveal the frost with the same mask as the glass, including at rest.
  id frostFilter = PrivateCA::MakeFilter(@"gaussianBlur");
  if (frostFilter) {
    [frostFilter setValue:@(kFrostRadius) forKey:@"inputRadius"];
    _frost = PrivateCA::MakeBackdropLayer();
    _frost.frame = root.bounds;
    _frost.filters = @[frostFilter];
    _frost.mask = [CALayer layer];
    _frost.mask.frame = root.bounds;
    [root.layer addSublayer:_frost];
  }
  // Tint the blurred backdrop behind NSGlassEffectView. The glass and
  // its specular rim keep their native material throughout the reveal.
  _tint = [CAGradientLayer layer];
  _tint.frame = root.bounds;
  // Compensate for the neutral lift of clear glass over the icon's navy gradient.
  _tint.startPoint = CGPointMake(0.5, 1);
  _tint.endPoint = CGPointMake(0.5, 0);
  _tint.colors = @[
    (__bridge id)[NSColor colorWithSRGBRed:0 green:13.0/255 blue:49.0/255 alpha:1].CGColor,
    (__bridge id)[NSColor colorWithSRGBRed:0 green:6.0/255 blue:30.0/255 alpha:1].CGColor
  ];
  NSMutableArray* accents = [NSMutableArray array];
  for (int i = 0; i < 2; ++i) {
    CAGradientLayer* accent = [CAGradientLayer layer];
    accent.type = kCAGradientLayerRadial;
    accent.frame = root.bounds;
    accent.opacity = 0;
    [_tint addSublayer:accent];
    [accents addObject:accent];
  }
  _tintAccents = accents;
  _tint.opacity = 0;
  [root.layer addSublayer:_tint];
  _shade = [CALayer layer];
  _shade.contentsGravity = kCAGravityResize;
  _shade.hidden = YES;
  // Keep the small moving luminance change visible above the glass blur.
  ClipToPane(_shade);
  _shade.zPosition = 1;
  [canvas.layer addSublayer:_shade];
  if (@available(macOS 26.0, *)) {
    NSGlassEffectView* glass = [[NSGlassEffectView alloc] initWithFrame:root.frame];
    glass.style = NSGlassEffectViewStyleClear;
    glass.hidden = YES;
    glass.wantsLayer = YES;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.cornerRadius = kPaneRadius;
    _glass = glass;
    [canvas addSubview:glass];
  }
  _monogram = [CALayer layer];
  _monogram.frame = canvas.bounds;
  _reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  // The Xenon mark: two glass bars, the descending one over the rising one.
  CALayer* rear = nil;
  for (bool rising : {true, false}) {
    CGPathRef stroke = CreateXenonStroke(rising);
    CALayer* bar = GlassLettering(stroke, rising ? Stroke::Back : Stroke::Front);
    CGPathRelease(stroke);
    if (rising) {
      rear = bar;
      // Feather the ends of the rear bar under the front stroke.
      // Mask its rim and shadow together so no diamond shows through.
      CAGradientLayer* join = [CAGradientLayer layer];
      join.frame = bar.bounds;
      join.startPoint = CGPointMake(0, 0);
      join.endPoint = CGPointMake(1, 1);
      const double span = std::hypot(bar.bounds.size.width, bar.bounds.size.height);
      const double halfWidth = 150 * 180.0 / 1776;
      const double inner = (halfWidth - 1) / span, outer = (halfWidth + 1) / span;
      id solid = (__bridge id)NSColor.blackColor.CGColor;
      id clear = (__bridge id)NSColor.clearColor.CGColor;
      join.colors = @[solid, clear, clear, solid];
      join.locations = @[@(0.5 - outer), @(0.5 - inner), @(0.5 + inner), @(0.5 + outer)];
      bar.mask = join;
    } else if (!_reduceMotion) {
      _xGlint = XenonGlint(rear, bar);
    }
    bar.position = CGPointMake(NSMidX(canvas.bounds), NSMidY(canvas.bounds));
    [_monogram addSublayer:bar];
  }
  _monogram.zPosition = 2;
  _monogram.opacity = 0;
  [canvas.layer addSublayer:_monogram];
  if (_xGlint) {
    _xGlint.position = _monogram.position;
    _xGlint.zPosition = 3;
    [canvas.layer addSublayer:_xGlint];
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self tintPane:[XNWelcomeStylePicker defaultPoints]];
  [CATransaction commit];
  _greeting = CreateGreeting();
  _greetingGlint = AddGreetingGlint(_greeting);
  _greeting.opacity = 0;
  _greeting.zPosition = 2;
  [canvas.layer addSublayer:_greeting];
  _startButton = [[XNWelcomeNavigationButton alloc] initWithTitle:@"Get Started" style:XNWelcomeButtonStart];
  _startButton.target = self;
  _startButton.action = @selector(getStarted:);
  _startButton.alphaValue = 0;
  _startButton.hidden = YES;
  [canvas addSubview:_startButton];
  __weak XNWelcomeController* weakSelf = self;
  _window.onEscape = ^{
    [weakSelf escape];
  };
  _window.onClose = ^{
    [weakSelf finishEarly];
  };

  // Prime the audio output before starting the ripple clock. The sound
  // belongs to the initial impact only, never to navigation back here.
  NSString* dropPath = _quiet ? nil : XNWelcomeResourcePath(@"WaterDrop", @"wav", nil);
  if (dropPath) {
    NSError* error = nil;
    _dropSound = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:dropPath] error:&error];
    if (![_dropSound prepareToPlay]) {
      NSLog(@"Xenon welcome: could not prepare water drop audio (%@)", error.localizedDescription);
      _dropSound = nil;
    }
  }
  if (_quiet) {
    [_window orderFrontRegardless];
  } else {
    [_window makeKeyAndOrderFront:nil];
  }

  _start = CACurrentMediaTime();
  [_dropSound play];
  _link = [root displayLinkWithTarget:self selector:@selector(tick:)];
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

// One colour fills the pane. A second blends in from the lower right; a
// third turns it into a mesh with the second at the lower left.
- (void)tintPane:(NSArray<NSColor*>*)points {
  _tint.colors = @[(__bridge id)PaneTint(points[0], 0.54).CGColor,
                   (__bridge id)PaneTint(points[0], 0.40).CGColor];
  for (NSUInteger i = 0; i < _tintAccents.count; ++i) {
    CAGradientLayer* accent = _tintAccents[i];
    NSColor* color = i + 1 < points.count ? points[i + 1] : nil;
    accent.opacity = color ? 1 : 0;
    if (!color) continue;
    const bool mesh = points.count >= 3;
    const CGPoint corner = i == 1 ? CGPointMake(1, 1) : mesh ? CGPointMake(0, 0) : CGPointMake(1, 0);
    accent.startPoint = corner;
    accent.endPoint = CGPointMake(corner.x + (corner.x ? -1 : 1) * (mesh ? 1.0 : 1.3),
                                  corner.y + (corner.y ? -1 : 1) * (mesh ? 1.0 : 1.3));
    NSColor* c = PaneTint(color, 0.50);
    accent.colors = @[(__bridge id)c.CGColor, (__bridge id)[c colorWithAlphaComponent:0].CGColor];
  }
}

- (void)escape {
  if (_window.attachedSheet) return;
  if (self.pageView == _privacy && [_privacy closeMenu]) return;
  // Once the import runs, Esc goes back a page like anywhere else.
  if (_importSteps && !_importStarted && self.pageView == _importPicker) {
    [_importSteps escape];
    return;
  }
  if (_clickedAt && _target > 0) [self goToPage:_target - 1];
  else if (!_clickedAt) [self finishEarly];
}

// Esc on the first view or Cmd+W: the welcome goes, only the defaults apply.
- (void)finishEarly {
  if (_finishAt || !_window || _window.attachedSheet || _importSteps.importing) return;
  [self removeImportSteps];
  _choices = [XNWelcomeChoices defaultChoices];  // Drops the picks made so far.
  _finishAt = CACurrentMediaTime() - _start;
  _window.ignoresMouseEvents = YES;
  _link.paused = NO;
}

- (void)goToPage:(int)page {
  if (_finishAt || !_clickedAt || page == _target || page < 0 || page > (int)_pages.count) return;
  if (_importSteps.importing) return;
  const double age = CACurrentMediaTime() - _start;
  // Forward presses finish their downstroke first; Back moves at once.
  _moveAfter = std::max(_moveAfter, page > _target ? age + kPressDelay : age);
  _target = page;
  _lastAge = age;
  [_window makeFirstResponder:_window];
  _window.ignoresMouseEvents = YES;
  _link.paused = NO;
}

- (void)finishWithApps:(NSArray<NSString*>*)identifiers {
  if (_finishAt || self.pageView != _picker) return;
  // Nil: "Skip for now".
  NSMutableArray<NSString*>* urls = [NSMutableArray array];
  for (NSString* identifier in identifiers) {
    NSString* url = [XNWelcomeAppPicker URLForApp:identifier];
    if (url && (NSInteger)urls.count < kXNMaxFavorites) [urls addObject:url];
  }
  _choices.appURLs = urls;
  if (urls.count && _onAppsPicked) _onAppsPicked([urls copy]);
  [self goToPage:_target + 1];
}

- (void)savePasswordManager {
  if (self.pageView != _passwords) return;
  _choices.passwordManagerExtensionID = _passwords.extensionId;
  [self goToPage:_target + 1];
}

- (void)finishWithDefault:(BOOL)makeDefault {
  if (_finishAt || self.pageView != _default) return;
  _choices.makeDefaultBrowser = makeDefault;
  [self goToPage:_target + 1];
}

// The last page: how much of a tour. Finishes the welcome.
- (void)finishWithTour:(NSInteger)index {
  if (_finishAt || self.pageView != _tourPage) return;
  _choices.tour = index == 0 ? XNTourTrackFull : index == 1 ? XNTourTrackArc : XNTourTrackNone;
  _choices.completed = YES;
  _finishAt = CACurrentMediaTime() - _start;
  _window.ignoresMouseEvents = YES;
  _link.paused = NO;
}

- (void)getStarted:(id)sender {
  if (_clickedAt) return;
  _clickedAt = CACurrentMediaTime() - _start;
  _startButton.enabled = NO;
  __weak XNWelcomeController* weakSelf = self;
  if (!_pages) {
    if (self.onImport && !_previewInteraction) {
      _importPicker = [[XNWelcomeChoicePicker alloc] initWithFrame:_glass.frame
                                                            title:@"Import data or start fresh?"
                                                         subtitle:@"Bring your tabs, folders and history with you. You can also import later."
                                                          choices:@[ @"Import from another browser", @"Start fresh" ]];
      _importPicker.onChoose = ^(NSInteger index) { [weakSelf chooseImport:index == 0]; };
    }
    _style = [[XNWelcomeStylePicker alloc] initWithFrame:_glass.frame colors:nil appearance:nil];
    _style.onContinue = ^{ [weakSelf saveStyle]; };
    _style.onColorsChanged = ^(NSArray<NSColor*>* points) { [weakSelf tintPane:points]; };
    _privacy = [[XNWelcomePrivacyPicker alloc] initWithFrame:_glass.frame services:nil searchEngine:nil];
    _privacy.onContinue = ^{ [weakSelf savePrivacy]; };
    _picker = [[XNWelcomeAppPicker alloc] initWithFrame:_glass.frame pinnedApps:@[]];
    _picker.onFinish = ^(NSArray<NSString*>* ids) { [weakSelf finishWithApps:ids]; };
    _passwords = [[XNWelcomePasswordPicker alloc] initWithFrame:_glass.frame extensionId:nil];
    _passwords.onContinue = ^{ [weakSelf savePasswordManager]; };
    _default = [[XNWelcomeChoicePicker alloc] initWithFrame:_glass.frame
                                                     title:@"Am I your favorite?"
                                                  subtitle:@"Make Xenon your default browser."
                                                   choices:@[ @"You are my favorite", @"I'm juggling a few right now" ]];
    _default.onChoose = ^(NSInteger index) { [weakSelf finishWithDefault:index == 0]; };
    _tourPage = [[XNWelcomeChoicePicker alloc] initWithFrame:_glass.frame
                                                       title:@"How should we show you around?"
                                                    subtitle:@"You can take the tour any time from the Help menu."
                                                     choices:@[ @"Teach me everything", @"I've used Arc",
                                                                @"Leave me alone, I know what I'm doing" ]];
    _tourPage.onChoose = ^(NSInteger index) { [weakSelf finishWithTour:index]; };

    NSMutableArray<NSView*>* all = [NSMutableArray arrayWithObjects:_style, _picker, _privacy, _passwords,
                                                                     _default, _tourPage, nil];
    if (_importPicker) [all insertObject:_importPicker atIndex:0];
    for (NSView* page in all) {
      ClipToPane(page.layer);
      [(id)page setOnBack:^{ [weakSelf goToPage:weakSelf.page - 1]; }];
      page.hidden = YES;
      [_window.contentView addSubview:page];
    }
    // With the import page, the rest follows from the choice made there.
    if (_importPicker) {
      _pages = @[ _importPicker ];
    } else {
      [self orderPages];
    }
  }
  _page = 0;
  _moveAfter = 0;
  [self goToPage:1];
}

// The pages for what was imported so far (see xn_welcome.h). Only pages after
// the import page change, and only while it is the one shown.
- (void)orderPages {
  NSMutableArray<NSView*>* pages = [NSMutableArray array];
  if (_importPicker) [pages addObject:_importPicker];
  if (!_imported) {
    [pages addObjectsFromArray:@[ _style, _picker, _privacy, _passwords ]];
  } else if (_sidebarImported) {
    [pages addObjectsFromArray:@[ _passwords, _privacy ]];
  } else {
    [pages addObjectsFromArray:@[ _passwords, _style, _picker, _privacy ]];
  }
  [pages addObjectsFromArray:@[ _default, _tourPage ]];
  _passwords.passwordsNotImported = _imported;
  for (NSView* page in _pages) {
    if (![pages containsObject:page]) page.hidden = YES;
  }
  _pages = pages;
}

- (void)chooseImport:(BOOL)shouldImport {
  if (_finishAt || self.pageView != _importPicker || _window.attachedSheet || _importSteps) return;
  if (!shouldImport) {
    // After an import this button reads "Continue".
    [self orderPages];
    [self goToPage:_target + 1];
    return;
  }
  __weak XNWelcomeController* weakSelf = self;
  NSView<XNWelcomeImportSteps>* steps = self.onImport(_window, _choices.searchEngine, ^(BOOL imported) {
    [weakSelf closeImport:imported];
  });
  if (!steps) return;
  steps.started = ^(NSString* browser) { [weakSelf importStarted:browser]; };
  steps.failed = ^BOOL { return [weakSelf importFailed]; };
  _importSteps = steps;
  [_importPicker setContent:steps];
}

- (void)importStarted:(NSString*)browser {
  if (!_importSteps || _finishAt) return;
  if (!_importStarted) {
    _importStarted = YES;
    _wasImported = _imported;
    _wasSidebarImported = _sidebarImported;
    _imported = YES;
    // Browsers with a sidebar of their own: their people need no Style or Apps.
    _sidebarImported |= [@[ @"Arc", @"Zen", @"Dia" ] containsObject:browser ?: @""];
    [self orderPages];
  }
  if (self.pageView == _importPicker) [self goToPage:_target + 1];
}

// Back to the import page, where the steps show what went wrong. From the
// greeting, "Get Started" leads there anyway.
- (BOOL)importFailed {
  if (_finishAt || _finished || !_window || !_importSteps) return NO;
  if (_clickedAt) [self goToPage:1];
  return YES;
}

- (void)removeImportSteps {
  if (!_importSteps) return;
  _importSteps = nil;
  _importStarted = NO;
  [_importPicker setContent:nil];
}

- (void)closeImport:(BOOL)imported {
  if (!_importSteps) return;
  // A started import that created nothing counts for nothing.
  if (_importStarted && !imported) {
    _imported = _wasImported;
    _sidebarImported = _wasSidebarImported;
  }
  [self removeImportSteps];
  [_window makeFirstResponder:self.pageView];
  NSAccessibilityPostNotification(_importPicker, NSAccessibilityLayoutChangedNotification);
  if (!imported) return;
  [_importPicker showImportComplete];
  if (self.pageView == _importPicker) [self goToPage:_target + 1];
}

- (void)saveStyle {
  if (!_style || self.pageView != _style) return;
  _choices.spaceColors = _style.points;
  NSString* name = _style.appearanceName;
  _choices.appearance = [name isEqualToString:@"light"]  ? XNAppearanceChoiceLight
                        : [name isEqualToString:@"dark"] ? XNAppearanceChoiceDark
                                                         : XNAppearanceChoiceSystem;
  [self goToPage:_target + 1];
}

// Helium records consent when its services page is passed (the model does
// when the services are turned on).
- (void)savePrivacy {
  if (self.pageView != _privacy) return;
  NSMutableDictionary<NSString*, NSNumber*>* services = [NSMutableDictionary dictionary];
  [_privacy.services enumerateKeysAndObjectsUsingBlock:^(NSString* key, NSNumber* on, BOOL*) {
    services[[@"helium." stringByAppendingString:key]] = on;
  }];
  _choices.heliumServices = services;
  _choices.searchEngine = _privacy.searchEngine ?: @"duckduckgo";
  [self goToPage:_target + 1];
}

// The settled pane takes clicks, so clicking it keeps the welcome focused
// instead of handing them to the app behind. The margin around the pane
// (glass sampling room) and the water before it settles stay click-through.
- (void)capturePointer:(double)age {
  NSPoint mouse = [_glass convertPoint:_window.mouseLocationOutsideOfEventStream fromView:nil];
  NSBezierPath* pane = [NSBezierPath bezierPathWithRoundedRect:_glass.bounds xRadius:kPaneRadius yRadius:kPaneRadius];
  _window.ignoresMouseEvents = !(_startButton.trackingPress || (age >= kSettled && [pane containsPoint:mouse]));
}

- (void)updateStartButton:(double)age {
  // Bring the label up to full contrast before the short lift finishes.
  const double reveal = XNWelcomeEase(kButtonStart, kButtonStart + 0.26, age);
  const double lift = _reduceMotion ? 1 : XNWelcomeEase(kButtonStart, kButtonEnd, age);
  NSPoint origin = NSMakePoint(NSMidX(_glass.frame) - NSWidth(_startButton.frame) / 2,
                               NSMinY(_glass.frame) + 40 - 10 * (1 - lift));
  if (!NSEqualPoints(origin, _startButton.frame.origin)) [_startButton setFrameOrigin:origin];
  if (_startButton.hidden) {
    _startButton.hidden = NO;
    if (!_reduceMotion && !_clickedAt && age < kButtonEnd) [_startButton pulseGlass];
  }
  _startButton.alphaValue = reveal;
  _startButton.enabled = reveal >= 0.9 && !_clickedAt;
  NSPoint mouse = [_startButton convertPoint:_window.mouseLocationOutsideOfEventStream fromView:nil];
  BOOL inside = [_startButton containsPoint:mouse];
  [self capturePointer:age];
  _startButton.pointerInside = _previewInteraction ? age >= kButtonEnd + 0.75 : inside;
  if (_previewInteraction && !_clickedAt && age >= kButtonEnd + 1.75) {
    [_startButton accessibilityPerformPress];
  }
}

- (void)tick:(CADisplayLink*)link {
  [self tickBody];
}

// Keep the native panel and tint in place while the foreground changes.
- (void)updatePages:(double)age {
  const double speed = 1 / (_reduceMotion ? 0.22 : kPickerDuration);
  const double step = std::max(0.0, age - std::max(_lastAge, _moveAfter)) * speed;
  _lastAge = age;
  _page = _page < _target ? std::min<double>(_target, _page + step) : std::max<double>(_target, _page - step);
  const double t = std::clamp(_page, 0.0, 1.0);
  // View k comes in over k-1...k (the first one with the welcome fade) and
  // leaves over the first 45% of k...k+1 while the next one waits for 40%.
  auto reveal = [&](int k) {
    if (_page <= k) {
      const double in = std::clamp(_page - (k - 1), 0.0, 1.0);
      return k == 1 ? in : std::clamp((in - 0.4) / 0.6, 0.0, 1.0);
    }
    return 1 - std::clamp((_page - k) / 0.45, 0.0, 1.0);
  };
  const bool moving = _page != _target || age < _moveAfter;

  if (t < 0.35) [self updateStartButton:age];
  _window.ignoresMouseEvents = moving;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  // Fade the opening mark out over the frosted pane. Back reverses it.
  const float mark = 1 - smooth(0, 0.38, t);
  _greeting.opacity = mark;
  _monogram.opacity = mark;
  _startButton.alphaValue = 1 - smooth(0, 0.32, t);
  _startButton.hidden = t >= 0.32;
  int index = 0;
  for (NSView* page in _pages) {
    const double progress = reveal(++index);
    if (progress == 0 && page.hidden) continue;
    page.hidden = progress == 0;
    [(id)page setReveal:progress reduceMotion:_reduceMotion];
  }
  [CATransaction commit];

  if (!moving) {
    if (_target == 0) {
      _clickedAt = 0;
      [self updateStartButton:age];
    } else if (!_previewInteraction) {
      // Input is event-driven. No display-link work while choosing.
      const BOOL steps = _importSteps && self.pageView == _importPicker;
      [_window makeFirstResponder:steps ? _importSteps : self.pageView];
      _link.paused = YES;
    }
  }
  if (_previewInteraction && _target > 0) {
    // Style steps (ending on Continue), app picks, privacy steps (ending on
    // Continue), then a password manager.
    static const double kSteps[] = {1.2, 1.9, 2.6, 3.3, 4.7, 5.2, 5.7, 8.4, 9.1, 9.8, 11.2, 12.2};
    const double elapsed = age - _clickedAt;
    if (_previewSteps < 12 && elapsed >= kSteps[_previewSteps]) {
      const int n = _previewSteps++;
      if (n < 4) [_style previewStep:n];
      else if (n < 7) [_picker previewSelection];
      else if (n < 10) [_privacy previewStep:n - 7];
      else [_passwords previewStep:n - 10];
    }
    if (elapsed >= 7.1 && self.pageView == _picker) [self finishWithApps:nil];
    if (elapsed >= 14.0 && self.pageView == _default) [_default previewStep:0];
    if (elapsed >= 16.6 && self.pageView == _tourPage) [_tourPage previewStep:0];  // Picks "Teach me everything".
  }
}

// The window faded out: close it and hand the choices back.
- (void)close {
  [_link invalidate];
  _link = nil;
  [_window orderOut:nil];
  [_window close];
  _finished = YES;
  void (^completion)(XNWelcomeChoices*) = _completion;
  _completion = nil;
  if (completion) {
    completion(_choices);
  }
}

- (void)tickBody {
  const double age = CACurrentMediaTime() - _start;
  if (_finishAt) {
    _window.alphaValue = 1 - smooth(kPressDelay, kPressDelay + 0.26, age - _finishAt);
    if (age >= _finishAt + kPressDelay + 0.26) {
      [self close];
    }
    return;
  }
  if (_clickedAt) {
    [self updatePages:age];
    return;
  }
  if (age >= kButtonStart) [self updateStartButton:age];
  else [self capturePointer:age];
  if (_introComplete) return;

  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  // A cumulative mask reveals only sections already reached by water.
  _glass.hidden = NO;
  if (age >= kSettled) {
    if (!_shade.hidden) {
      // Complete both masks in place, keeping the glass layer tree stable.
      _glass.layer.mask.contents = nil;
      _glass.layer.mask.backgroundColor = NSColor.whiteColor.CGColor;
      _frost.mask.contents = nil;
      _frost.mask.backgroundColor = NSColor.whiteColor.CGColor;
      _shade.hidden = _backdrop.hidden = YES;
    }
    PositionGreeting(_greeting, _greetingGlint, _monogram.position, age, _reduceMotion);
    _tint.opacity = kTintOpacity * smooth(kSettled, kTintEnd, age);
    const double t = std::clamp((age - kMarkStart) / (kMarkEnd - kMarkStart), 0.0, 1.0);
    if (_xGlint) UpdateXenonGlint(_xGlint, t);
    // Let the rim catch the light first. The X stays on the frosted,
    // tinted pane (no cutout), so its translucent face shows that colour.
    _monogram.opacity = smooth(_xGlint ? 0.10 : 0.0, 1, t);
    if (age >= kMarkEnd) {
      _introComplete = YES;
      _window.level = NSNormalWindowLevel;
    }
    [CATransaction commit];
    return;
  }

  const Bead spray[] = {
      {age, 0.41, 143, 0.31, 3.5}, {age, 1.82, 111, 0.39, 4.4},
      {age, 2.13, 161, 0.25, 2.1}, {age, 3.29, 155, 0.28, 2.9},
      {age, 4.52, 129, 0.26, 2.4}, {age, 5.47, 156, 0.42, 3.8}};
  const Bead* beads = spray;
  const auto profile = _drop.at(age);
  const xn_water::Sample* wave = profile.data();
  const SurfacePoint* points = _surface.data();
  // Let the glass grow inward as more of the perimeter absorbs the drop.
  // The short side receives the first crest well before the corners.
  const double absorbed = (profile[255].arrived + 2 * profile[330].arrived +
                           2 * profile[405].arrived + profile[455].arrived) / 6;
  const double interior = smooth(0.08, 1, absorbed);
  const double x0 = 0, y0 = 0, x1 = _size.width, y1 = _size.height;
  const int cols = x1 / kCell, rows = y1 / kCell;
  NSMutableData* mask = [NSMutableData dataWithLength:(size_t)cols * rows * 4];
  uint8_t* mp = static_cast<uint8_t*>(mask.mutableBytes);
  NSMutableData* blurMask = [NSMutableData dataWithLength:(size_t)cols * rows * 4];
  uint8_t* bp = static_cast<uint8_t*>(blurMask.mutableBytes);
  NSMutableData* shade = [NSMutableData dataWithLength:(size_t)cols * rows * 4];
  uint8_t* sp = static_cast<uint8_t*>(shade.mutableBytes);
  NSMutableData* reveal = [NSMutableData dataWithLength:(size_t)cols * rows * 4];
  uint8_t* alpha = static_cast<uint8_t*>(reveal.mutableBytes);
  dispatch_apply(rows, DISPATCH_APPLY_AUTO, ^(size_t j) {
    uint8_t* m = mp + j * cols * 4;
    uint8_t* sh = sp + j * cols * 4;
    uint8_t* bl = bp + j * cols * 4;
    for (int i = 0; i < cols; ++i, m += 4, sh += 4, bl += 4) {
      const auto& p = points[j * cols + i];
      const int k = int(p.radius);
      const auto& a0 = wave[k];
      const auto& a1 = wave[k+1];
      const double f = p.radius - k;
      const double sv = a0.shift + f * (a1.shift - a0.shift);
      const double focus = a0.focus + f * (a1.focus - a0.focus);
      double dx = sv * p.nx, dy = sv * p.ny, glint = 0;
      if (age < 0.82 && p.radius < 158) {
        const double x = (i + 0.5) * kCell - kPaneW / 2;
        const double y = kPaneH / 2 - (j + 0.5) * kCell;
        for (size_t n = 0; n < sizeof(spray) / sizeof(Bead); ++n) {
          beads[n].refract(x, y, dx, dy, glint);
        }
      }
      const double edge = smooth(0, 0.72, wave[p.edgeRadius].arrived);
      const double fill = interior * smooth(0.04, 0.95, a0.arrived);
      const double coverage = fill + p.edgeWeight * (edge - fill);
      alpha[4 * (j * cols + i) + 3] = std::lround(255 * coverage);
      // Sample towards higher water: crests magnify, troughs shrink.
      m[0] = static_cast<uint8_t>(std::lround(std::clamp(128.0 + dx / (2 * kMaxShift) * 255, 0.0, 255.0)));
      m[1] = static_cast<uint8_t>(std::lround(std::clamp(128.0 + dy / (2 * kMaxShift) * 255, 0.0, 255.0)));
      m[2] = 255;
      m[3] = 255;
      // Reflections of a broad sky and two soft light sources in the
      // tilted surface. Their highlights travel along the crests.
      const double lit = -0.56 * dx + 0.83 * dy;
      const double cross = 0.83 * dx + 0.56 * dy;
      const double key = std::exp(-0.5 * ((lit - 10) * (lit - 10) / 5 + cross * cross / 48));
      const double bounce = std::exp(-0.5 * ((lit + 9) * (lit + 9) / 4 + cross * cross / 22));
      const double tone = glint + (1 - coverage) * (0.060 * std::tanh(focus * 1.35) +
          lit * 0.0034 + (0.145 * key + 0.075 * bounce) * smooth(1, 5, std::abs(sv)));
      const uint8_t opacity = std::lround(255 * std::min(1.0, std::abs(tone)));
      sh[0] = sh[1] = sh[2] = tone > 0 ? opacity : 0;
      sh[3] = opacity;
      const uint8_t blur = static_cast<uint8_t>(std::lround(smooth(0.3, 2.4, -focus) * 0.52 * 255));
      bl[0] = bl[1] = bl[2] = bl[3] = blur;
    }
  });

  if (!_glass.layer.mask) {
    _glass.layer.mask = [CALayer layer];
    _glass.layer.mask.frame = _glass.bounds;
  }
  CGDataProviderRef revealProvider = CGDataProviderCreateWithCFData((__bridge CFDataRef)reveal);
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef revealImage = CGImageCreate(cols, rows, 8, 32, cols * 4, space, kCGImageAlphaPremultipliedLast,
                                        revealProvider, nullptr, true, kCGRenderingIntentDefault);
  _glass.layer.mask.contents = (__bridge id)revealImage;
  _frost.mask.contents = (__bridge id)revealImage;
  CGImageRelease(revealImage);
  CGDataProviderRelease(revealProvider);
  CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)mask);
  CGImageRef image = CGImageCreate(cols, rows, 8, 32, cols * 4, space,
                                   (CGBitmapInfo)kCGImageAlphaPremultipliedLast, provider, nullptr,
                                   true, kCGRenderingIntentDefault);
  CGDataProviderRelease(provider);
  CGColorSpaceRelease(space);
  CGImageRef blurImage = nullptr;
  if (_blur) {
    CGDataProviderRef blurProvider = CGDataProviderCreateWithCFData((__bridge CFDataRef)blurMask);
    CGColorSpaceRef blurSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    blurImage = CGImageCreate(cols, rows, 8, 32, cols * 4, blurSpace,
                              (CGBitmapInfo)kCGImageAlphaPremultipliedLast, blurProvider, nullptr,
                              true, kCGRenderingIntentDefault);
    CGDataProviderRelease(blurProvider);
    CGColorSpaceRelease(blurSpace);
  }
  CGDataProviderRef shadeProvider = CGDataProviderCreateWithCFData((__bridge CFDataRef)shade);
  CGColorSpaceRef shadeSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef shadeImage = CGImageCreate(cols, rows, 8, 32, cols * 4, shadeSpace,
                                        (CGBitmapInfo)kCGImageAlphaPremultipliedLast, shadeProvider,
                                        nullptr, true, kCGRenderingIntentDefault);
  CGDataProviderRelease(shadeProvider);
  CGColorSpaceRelease(shadeSpace);
  _shade.frame = CGRectMake(32 + x0, 32 + y0, x1 - x0, y1 - y0);
  _shade.contents = (__bridge id)shadeImage;
  _shade.hidden = NO;
  _backdrop.frame = CGRectMake(x0, y0, x1 - x0, y1 - y0);
  // Core Animation compares the new filter list against its previous
  // objects. Mutating an installed filter can leave the render server on
  // its first displacement map. Give each frame independent instances.
  id refract = [_refract copy];
  [refract setValue:(__bridge id)image forKey:@"inputMaskImage"];
  NSMutableArray* chain = [NSMutableArray arrayWithObject:refract];
  if (_chroma) {
    id chroma = [_chroma copy];
    [chroma setValue:(__bridge id)image forKey:@"inputMaskImage"];
    [chain addObject:chroma];
  }
  if (blurImage) {
    id blur = [_blur copy];
    [blur setValue:(__bridge id)blurImage forKey:@"inputMaskImage"];
    [chain addObject:blur];
  }
  _backdrop.filters = chain;
  _backdrop.hidden = NO;
  [CATransaction commit];
  CGImageRelease(image);
  if (blurImage) {
    CGImageRelease(blurImage);
  }
  CGImageRelease(shadeImage);
}
@end
