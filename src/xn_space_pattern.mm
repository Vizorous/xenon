// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"

#import <QuartzCore/QuartzCore.h>

#include <cmath>
#include <algorithm>
#include <cstdint>

#import "chrome/browser/ui/cocoa/xenon/xn_space_generator.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

// A CATransition is always stored under this key, whatever key it is added with.
NSString* const kXNSpaceCrossfadeKey = kCATransition;
// The fade of a whole background in or out (plain <-> patterned).
static NSString* const kXNSpaceFadeKey = @"xnSpaceFade";
NSString* const XNPatternNone = @"none";
NSString* const XNPatternGrain = @"grain";
NSString* const XNPatternNoise = @"noise";
NSString* const XNPatternDots = @"dots";
NSString* const XNPatternGrid = @"grid";
NSString* const XNPatternLines = @"lines";
NSString* const XNPatternWaves = @"waves";
NSString* const XNPatternTopography = @"topography";
NSString* const XNPatternBlobs = @"blobs";
NSString* const XNPatternHexagons = @"hexagons";
NSString* const XNPatternChecker = @"checker";
NSString* const XNPatternZigzag = @"zigzag";
NSString* const XNPatternPlus = @"plus";
NSString* const XNPatternStars = @"stars";

namespace {

// Pattern strength 1.0 maps to this layer opacity: subtle even at full.
constexpr CGFloat kMaxPatternAlpha = 0.34;
// Dark: picked colour darkened 30% toward black in OKLab. Light: as picked.
constexpr CGFloat kMixLight = 0;
constexpr CGFloat kMixDark = 0.30;

struct PatternInfo {
  NSString* const* id;
  const char* name;
  CGFloat tile;
  CGFloat tileHeight;  // 0 = square.
};

const PatternInfo kPatterns[] = {
    {&XNPatternNone, "None", 0, 0},
    {&XNPatternGrain, "Grain", 128, 0},
    {&XNPatternNoise, "Noise", 0, 0},
    {&XNPatternDots, "Dots", 20, 0},
    {&XNPatternGrid, "Grid", 32, 0},
    {&XNPatternLines, "Lines", 16, 0},
    {&XNPatternWaves, "Waves", 48, 0},
    {&XNPatternTopography, "Topography", 160, 0},
    {&XNPatternBlobs, "Blobs", 0, 0},
    {&XNPatternHexagons, "Hexagons", 40, 70},
    {&XNPatternChecker, "Checker", 40, 0},
    {&XNPatternZigzag, "Zigzag", 32, 0},
    {&XNPatternPlus, "Plus", 28, 0},
    {&XNPatternStars, "Stars", 120, 0},
};

const PatternInfo* InfoFor(NSString* pid) {
  for (const auto& p : kPatterns) {
    if ([*p.id isEqualToString:pid]) {
      return &p;
    }
  }
  return nullptr;
}

// Small deterministic generator, so tiles look the same on every run.
struct Rng {
  uint64_t s;
  uint32_t next() {
    s = s * 6364136223846793005ULL + 1442695040888963407ULL;
    return static_cast<uint32_t>(s >> 33);
  }
  CGFloat unit() { return next() / 2147483648.0; }
};

CGColorRef Ink(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGFloat c[] = {r, g, b, a};
  CGColorRef color = CGColorCreate(cs, c);
  CGColorSpaceRelease(cs);
  return (CGColorRef)CFAutorelease(color);
}

// Draws |fn| at the 9 neighbouring offsets so shapes crossing a tile edge
// wrap and the tile is seamless.
template <typename F>
void Wrapped(CGContextRef ctx, CGFloat t, F fn) {
  for (int dx = -1; dx <= 1; ++dx) {
    for (int dy = -1; dy <= 1; ++dy) {
      CGContextSaveGState(ctx);
      CGContextTranslateCTM(ctx, dx * t, dy * t);
      fn();
      CGContextRestoreGState(ctx);
    }
  }
}

void DrawStar(CGContextRef ctx, CGPoint c, CGFloat r, int points, CGFloat inner) {
  CGContextBeginPath(ctx);
  for (int i = 0; i < points * 2; ++i) {
    CGFloat rad = (i % 2 == 0) ? r : r * inner;
    CGFloat a = -M_PI_2 + i * M_PI / points;
    CGPoint p = CGPointMake(c.x + rad * cos(a), c.y + rad * sin(a));
    if (i == 0) {
      CGContextMoveToPoint(ctx, p.x, p.y);
    } else {
      CGContextAddLineToPoint(ctx, p.x, p.y);
    }
  }
  CGContextClosePath(ctx);
  CGContextFillPath(ctx);
}

CGFloat Field(CGFloat u, CGFloat v) {
  const CGFloat tp = 2 * M_PI;
  return sin(tp * u) + sin(tp * v) + 0.7 * sin(tp * (u + v)) +
         0.45 * sin(tp * (2 * u - v));
}

void DrawContours(CGContextRef ctx, CGFloat t) {
  constexpr int N = 64;
  const CGFloat step = t / N;
  static const CGFloat levels[] = {-1.8, -1.1, -0.4, 0.3, 1.0, 1.7, 2.4};
  CGContextSetLineWidth(ctx, 1.1);
  CGContextSetLineCap(ctx, kCGLineCapRound);
  for (CGFloat level : levels) {
    CGContextBeginPath(ctx);
    for (int i = 0; i < N; ++i) {
      for (int j = 0; j < N; ++j) {
        CGFloat u0 = (CGFloat)i / N, u1 = (CGFloat)(i + 1) / N;
        CGFloat v0 = (CGFloat)j / N, v1 = (CGFloat)(j + 1) / N;
        CGFloat f00 = Field(u0, v0) - level, f10 = Field(u1, v0) - level;
        CGFloat f11 = Field(u1, v1) - level, f01 = Field(u0, v1) - level;
        int idx = (f00 > 0) | ((f10 > 0) << 1) | ((f11 > 0) << 2) | ((f01 > 0) << 3);
        if (idx == 0 || idx == 15) {
          continue;
        }
        auto lerp = [](CGFloat a, CGFloat b) { return a / (a - b); };
        CGFloat x = i * step, y = j * step;
        CGPoint bottom = CGPointMake(x + step * lerp(f00, f10), y);
        CGPoint right = CGPointMake(x + step, y + step * lerp(f10, f11));
        CGPoint top = CGPointMake(x + step * lerp(f01, f11), y + step);
        CGPoint left = CGPointMake(x, y + step * lerp(f00, f01));
        auto seg = [&](CGPoint a, CGPoint b) {
          CGContextMoveToPoint(ctx, a.x, a.y);
          CGContextAddLineToPoint(ctx, b.x, b.y);
        };
        switch (idx) {
          case 1: case 14: seg(left, bottom); break;
          case 2: case 13: seg(bottom, right); break;
          case 3: case 12: seg(left, right); break;
          case 4: case 11: seg(right, top); break;
          case 5: seg(left, top); seg(bottom, right); break;
          case 10: seg(left, bottom); seg(right, top); break;
          case 6: case 9: seg(bottom, top); break;
          case 7: case 8: seg(left, top); break;
        }
      }
    }
    CGContextStrokePath(ctx);
  }
}

// Draws one tile of |pid| in a |t|-point square, y up, in the current ink.
void DrawTile(CGContextRef ctx, NSString* pid, CGFloat t, CGFloat th) {
  if ([pid isEqualToString:XNPatternDots]) {
    CGContextFillEllipseInRect(ctx, CGRectMake(t / 2 - 1.3, t / 2 - 1.3, 2.6, 2.6));
  } else if ([pid isEqualToString:XNPatternGrid]) {
    CGContextFillRect(ctx, CGRectMake(0, 0, t, 1));
    CGContextFillRect(ctx, CGRectMake(0, 0, 1, t));
  } else if ([pid isEqualToString:XNPatternLines]) {
    CGContextSetLineWidth(ctx, 1);
    Wrapped(ctx, t, [&] {
      CGContextMoveToPoint(ctx, 0, 0);
      CGContextAddLineToPoint(ctx, t, t);
      CGContextStrokePath(ctx);
    });
  } else if ([pid isEqualToString:XNPatternWaves]) {
    CGContextSetLineWidth(ctx, 1.2);
    for (int row = 0; row < 2; ++row) {
      CGFloat base = t * (0.25 + 0.5 * row);
      CGContextBeginPath(ctx);
      for (int i = 0; i <= 48; ++i) {
        CGFloat x = t * i / 48;
        CGFloat y = base + 5 * sin(2 * M_PI * x / t);
        if (i == 0) CGContextMoveToPoint(ctx, x, y);
        else CGContextAddLineToPoint(ctx, x, y);
      }
      CGContextStrokePath(ctx);
    }
  } else if ([pid isEqualToString:XNPatternTopography]) {
    DrawContours(ctx, t);
  } else if ([pid isEqualToString:XNPatternHexagons]) {
    // Pointy-top hexagon lattice, seamless in a 40 x 70 tile (two rows).
    const CGFloat w = t, side = w / 1.7320508, rowH = th / 2;
    const CGFloat sy = rowH / (1.5 * side);
    CGContextSetLineWidth(ctx, 1);
    for (int iy = -1; iy <= 3; ++iy) {
      for (int ix = -1; ix <= 2; ++ix) {
        CGFloat cx = ix * w + ((iy & 1) ? w / 2 : 0);
        CGFloat cy = iy * rowH;
        CGContextBeginPath(ctx);
        for (int i = 0; i < 6; ++i) {
          CGFloat ang = M_PI / 6 + i * M_PI / 3;
          CGFloat px = cx + side * cos(ang), py = cy + side * sy * sin(ang);
          if (i == 0) CGContextMoveToPoint(ctx, px, py);
          else CGContextAddLineToPoint(ctx, px, py);
        }
        CGContextClosePath(ctx);
        CGContextStrokePath(ctx);
      }
    }
  } else if ([pid isEqualToString:XNPatternChecker]) {
    CGFloat h = t / 2;
    CGContextFillRect(ctx, CGRectMake(0, 0, h, h));
    CGContextFillRect(ctx, CGRectMake(h, h, h, h));
  } else if ([pid isEqualToString:XNPatternZigzag]) {
    CGContextSetLineWidth(ctx, 1.2);
    CGContextSetLineJoin(ctx, kCGLineJoinMiter);
    for (int row = 0; row < 2; ++row) {
      CGFloat base = t * (0.25 + 0.5 * row);
      CGContextBeginPath(ctx);
      for (int i = 0; i <= 4; ++i) {
        CGFloat x = t * i / 4;
        CGFloat y = base + ((i & 1) ? 5 : -5);
        if (i == 0) CGContextMoveToPoint(ctx, x, y);
        else CGContextAddLineToPoint(ctx, x, y);
      }
      CGContextStrokePath(ctx);
    }
  } else if ([pid isEqualToString:XNPatternPlus]) {
    CGFloat c = t / 2, a = 3.5;
    CGContextFillRect(ctx, CGRectMake(c - a, c - 0.5, 2 * a, 1));
    CGContextFillRect(ctx, CGRectMake(c - 0.5, c - a, 1, 2 * a));
  } else if ([pid isEqualToString:XNPatternStars]) {
    // Confetti: stars, dots and short dashes at seeded positions.
    Rng rng{0x5eed1234abcdULL};
    for (int i = 0; i < 9; ++i) {
      CGPoint c = CGPointMake(rng.unit() * t, rng.unit() * t);
      CGFloat r = 2 + rng.unit() * 3;
      int kind = i % 3;
      Wrapped(ctx, t, [&] {
        if (kind == 0) {
          DrawStar(ctx, c, r + 1, 4, 0.38);
        } else if (kind == 1) {
          CGContextFillEllipseInRect(ctx, CGRectMake(c.x - r / 2, c.y - r / 2, r, r));
        } else {
          CGContextSetLineWidth(ctx, 1.2);
          CGContextSetLineCap(ctx, kCGLineCapRound);
          CGContextMoveToPoint(ctx, c.x - r, c.y - r / 2);
          CGContextAddLineToPoint(ctx, c.x + r, c.y + r / 2);
          CGContextStrokePath(ctx);
        }
      });
    }
  }
}

}  // namespace

void XNDrawPatternTileShapes(CGContextRef ctx, NSString* patternID, CGFloat tile,
                             CGFloat tileHeight) {
  DrawTile(ctx, patternID, tile, tileHeight ?: tile);
}

namespace {

// 128x128 white noise, wrap-around by construction, cached.
CGImageRef GrainImage(CGFloat scale, bool darkInk) {
  static NSMutableDictionary<NSString*, id>* cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    cache = [NSMutableDictionary dictionary];
  });
  NSString* key = [NSString stringWithFormat:@"%g-%d", scale, darkInk];
  id existing = cache[key];
  if (existing) {
    return (__bridge CGImageRef)existing;
  }
  const size_t n = (size_t)(128 * scale);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(nullptr, n, n, 8, 0, cs,
                                           kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(cs);
  uint8_t* data = (uint8_t*)CGBitmapContextGetData(ctx);
  size_t stride = CGBitmapContextGetBytesPerRow(ctx);
  Rng rng{0x6a09e667f3bcc908ULL};
  uint8_t v = darkInk ? 0 : 255;
  for (size_t y = 0; y < n; ++y) {
    for (size_t x = 0; x < n; ++x) {
      uint8_t a = (uint8_t)(rng.next() & 0xff);
      uint8_t* p = data + y * stride + x * 4;
      p[0] = p[1] = p[2] = (uint8_t)((v * a) / 255);
      p[3] = a;
    }
  }
  CGImageRef image = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  cache[key] = (__bridge_transfer id)image;
  return image;
}

void RGBOf(NSColor* c, CGFloat* r, CGFloat* g, CGFloat* b) {
  NSColor* s = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  *r = s ? s.redComponent : 0;
  *g = s ? s.greenComponent : 0;
  *b = s ? s.blueComponent : 0;
}

bool IsLight(NSColor* c) {
  CGFloat r, g, b;
  RGBOf(c, &r, &g, &b);
  return 0.299 * r + 0.587 * g + 0.114 * b > 0.5;
}

}  // namespace

@implementation XNSpacePattern

+ (NSArray<NSString*>*)allPatternIDs {
  NSMutableArray* ids = [NSMutableArray array];
  for (const auto& p : kPatterns) {
    [ids addObject:*p.id];
  }
  return ids;
}

+ (BOOL)isValidPatternID:(NSString*)patternID {
  return InfoFor(patternID) != nullptr;
}

+ (NSString*)displayNameForPattern:(NSString*)patternID {
  const PatternInfo* info = InfoFor(patternID);
  return info ? @(info->name) : @"None";
}

+ (CGSize)tileSizeForPattern:(NSString*)patternID {
  const PatternInfo* info = InfoFor(patternID);
  return CGSizeMake(info ? info->tile : 0,
                    info ? (info->tileHeight ?: info->tile) : 0);
}

+ (CGImageRef)tileImageForPattern:(NSString*)patternID
                              ink:(NSColor*)ink
                            scale:(CGFloat)scale {
  const PatternInfo* info = InfoFor(patternID);
  if (!info || info->tile <= 0) {
    return nil;
  }
  if ([patternID isEqualToString:XNPatternGrain]) {
    return GrainImage(scale, !IsLight(ink));
  }
  static NSMutableDictionary<NSString*, id>* cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    cache = [NSMutableDictionary dictionary];
  });
  CGFloat r, g, b;
  RGBOf(ink, &r, &g, &b);
  NSString* key = [NSString stringWithFormat:@"%@-%g-%.2f-%.2f-%.2f", patternID,
                                             scale, r, g, b];
  id existing = cache[key];
  if (existing) {
    return (__bridge CGImageRef)existing;
  }
  const CGFloat t = info->tile;
  const CGFloat th = info->tileHeight ?: t;
  const size_t n = (size_t)lround(t * scale), nh = (size_t)lround(th * scale);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(nullptr, n, nh, 8, 0, cs,
                                           kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(cs);
  CGContextScaleCTM(ctx, scale, scale);
  CGContextSetAllowsAntialiasing(ctx, true);
  CGContextSetShouldAntialias(ctx, true);
  CGColorRef color = Ink(r, g, b, 1);
  CGContextSetFillColorWithColor(ctx, color);
  CGContextSetStrokeColorWithColor(ctx, color);
  DrawTile(ctx, patternID, t, info->tileHeight ?: t);
  CGImageRef image = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  cache[key] = (__bridge_transfer id)image;
  return (__bridge CGImageRef)cache[key];
}

+ (NSImage*)thumbnailForPattern:(NSString*)patternID size:(NSSize)size {
  // Rendered once: the generator at a fixed seed over a neutral colour. The
  // patterns are designed for window-sized canvases, so render a canvas 3x the
  // thumbnail (same aspect) at 3x pixels and let the drawing handler
  // downsample it; rendering at thumbnail size would show a few cells blown
  // up, and upscaling a small bitmap would be pixelated.
  constexpr CGFloat kZoomOut = 3;  // Canvas points per thumbnail point.
  const CGSize canvas = CGSizeMake(size.width * kZoomOut, size.height * kZoomOut);
  CGImageRef generated = [XNSpaceGenerator
      createImageForStyle:patternID
                     seed:0x7A11u
                   points:@[ [NSColor colorWithSRGBRed:0.35 green:0.4 blue:0.55 alpha:1] ]
                     dark:NO
                     size:canvas
                    scale:3];
  id held = (__bridge_transfer id)generated;
  return [NSImage
       imageWithSize:size
             flipped:NO
      drawingHandler:^BOOL(NSRect rect) {
        [[NSColor colorWithSRGBRed:0.93 green:0.94 blue:0.97 alpha:1] setFill];
        NSRectFill(rect);
        CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
        if (held) {
          CGContextSaveGState(ctx);
          CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
          CGContextSetAlpha(ctx, 0.85);
          CGContextDrawImage(ctx, rect, (__bridge CGImageRef)held);
          CGContextRestoreGState(ctx);
        }
        return YES;
      }];
}

@end

NSString* XNHexStringForColor(NSColor* color) {
  CGFloat r, g, b;
  RGBOf(color, &r, &g, &b);
  return [NSString stringWithFormat:@"#%02X%02X%02X", (int)lround(r * 255),
                                    (int)lround(g * 255), (int)lround(b * 255)];
}

NSColor* XNColorFromHexString(NSString* hex) {
  NSString* s = [hex hasPrefix:@"#"] ? [hex substringFromIndex:1] : hex;
  if (s.length != 6) {
    return nil;
  }
  unsigned value = 0;
  if (![[NSScanner scannerWithString:s] scanHexInt:&value]) {
    return nil;
  }
  return [NSColor colorWithSRGBRed:((value >> 16) & 0xff) / 255.0
                             green:((value >> 8) & 0xff) / 255.0
                              blue:(value & 0xff) / 255.0
                             alpha:1];
}

// A pattern layer. Legacy (seed 0 tiles): draws the cached tile image over
// its whole bounds. Generated: |contents| is the Space's generated image,
// framed from the host's top-left (see -layoutPatternLayer:).
@interface XNTiledPatternLayer : CALayer
@property(nonatomic, copy) NSString* patternID;
@property(nonatomic, strong) NSColor* ink;
@property(nonatomic) uint32_t seed;
@property(nonatomic) BOOL generated;
// Generated: the wanted picture and the one |contents| shows.
@property(nonatomic, copy, nullable) NSString* specKey;
@property(nonatomic, copy, nullable) NSString* imageSpecKey;
@property(nonatomic, copy) NSArray<NSColor*>* points;
@property(nonatomic) BOOL dark;
@property(nonatomic) CGSize imageSize;  // Points.
@property(nonatomic) CGFloat imageScale;
@property(nonatomic, copy, nullable) NSString* pendingKey;  // A render on the way.
@property(nonatomic) NSUInteger resizeToken;  // Debounced re-render.
@property(nonatomic) BOOL resizeScheduled;
@end

@implementation XNTiledPatternLayer
- (instancetype)init {
  if ((self = [super init])) {
    self.needsDisplayOnBoundsChange = YES;
    self.anchorPoint = CGPointZero;
    _patternID = XNPatternNone;
    _points = @[];
  }
  return self;
}

- (void)display {
  // A generated image is set as |contents|; never replace it with a draw.
  if (_generated) {
    return;
  }
  [super display];
}

- (void)drawInContext:(CGContextRef)ctx {
  if (_generated || [_patternID isEqualToString:XNPatternNone] || !_ink) {
    return;
  }
  CGFloat scale = self.contentsScale > 0 ? self.contentsScale : 2;
  CGImageRef tile = [XNSpacePattern tileImageForPattern:_patternID
                                                    ink:_ink
                                                  scale:scale];
  if (!tile) {
    return;
  }
  CGSize ts = [XNSpacePattern tileSizeForPattern:_patternID];
  // Anchor tiles at the top-left like a CSS background.
  CGContextTranslateCTM(ctx, 0, fmod(self.bounds.size.height, ts.height));
  CGContextDrawTiledImage(ctx, CGRectMake(0, 0, ts.width, ts.height), tile);
}
@end

// (pattern, seed) as one identity: what a layer shows; "none" without one.
static NSString* PatternIdentity(NSString* pid, uint32_t seed) {
  if (!pid.length || [pid isEqualToString:XNPatternNone]) {
    return XNPatternNone;
  }
  return [NSString stringWithFormat:@"%@#%u", pid, seed];
}

// Appearance adaptation in OKLab: lightness moves toward black (dark) or white
// (light) by |t|, so the regular text and glass tokens stay readable on every
// colour, while the chroma (a, b) is mostly kept (scaled by 1 - 0.35 t) so the
// background holds more of its colour at the same darkness. A result outside
// sRGB loses chroma at fixed lightness and hue until it fits.
static void SRGBToOKLab(double r, double g, double b, double lab[3]) {
  auto dec = [](double v) { return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4); };
  double lr = dec(r), lg = dec(g), lb = dec(b);
  double l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
  double m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
  double ss = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
  lab[0] = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * ss;
  lab[1] = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * ss;
  lab[2] = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * ss;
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

// darken=NO: only the default-colour swap, no darkening (glass/UI tints).
static NSColor* AdaptOKLab(NSColor* c, BOOL dark, BOOL darken = YES) {
  if (dark && [XNHexStringForColor(c) isEqualToString:XNHexStringForColor(XNDefaultSpaceColor())]) {
    c = XNDefaultSpaceColorForDark(YES);  // The default colour's dark counterpart.
  }
  CGFloat r, g, b;
  RGBOf(c, &r, &g, &b);
  const double t = !darken ? 0 : dark ? kMixDark : kMixLight;
  if (t <= 0) {
    // No adaptation: the colour as picked (alpha 0.94 as before).
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:0.94];
  }
  double lab[3];
  SRGBToOKLab(r, g, b, lab);
  const double L = lab[0] + ((dark ? 0.0 : 1.0) - lab[0]) * t;
  const double chroma = 1 - 0.35 * t;
  auto fits = [&](double k, double rgb[3]) {
    OKLabToLinear(L, lab[1] * chroma * k, lab[2] * chroma * k, rgb);
    const double eps = 1e-5;
    return rgb[0] >= -eps && rgb[0] <= 1 + eps && rgb[1] >= -eps && rgb[1] <= 1 + eps &&
           rgb[2] >= -eps && rgb[2] <= 1 + eps;
  };
  double rgb[3];
  double k = 1;
  if (!fits(1, rgb)) {
    double lo = 0, hi = 1;
    for (int i = 0; i < 20; ++i) {
      double mid = (lo + hi) / 2;
      (fits(mid, rgb) ? lo : hi) = mid;
    }
    k = lo;
    fits(k, rgb);
  }
  double out[3];
  for (int i = 0; i < 3; ++i) {
    double v = std::min(1.0, std::max(0.0, rgb[i]));
    out[i] = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055;
  }
  return [NSColor colorWithSRGBRed:out[0] green:out[1] blue:out[2] alpha:0.94];
}

NSColor* XNDefaultSpaceColorForDark(BOOL dark) {
  static NSColor* colors[2];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (int d = 0; d < 2; ++d) {
      // Light: periwinkle, OKLCH 0.75 / 0.1076 / 263.1. Dark: the owner's logo
      // tile blue, sRGB (33, 58, 105) = #213A69 = OKLCH 0.3545 / 0.0876 / 261.84.
      const double h = (d ? 261.84 : 263.1) * M_PI / 180, C = d ? 0.0876 : 0.1076,
                   L = d ? 0.3545 : 0.75;
      double rgb[3];
      OKLabToLinear(L, C * cos(h), C * sin(h), rgb);
      double out[3];
      for (int i = 0; i < 3; ++i) {
        double v = std::min(1.0, std::max(0.0, rgb[i]));  // In gamut at both lightnesses.
        out[i] = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055;
      }
      colors[d] = [NSColor colorWithSRGBRed:out[0] green:out[1] blue:out[2] alpha:1];
    }
  });
  return colors[dark ? 1 : 0];
}

NSColor* XNDefaultSpaceColor(void) {
  return XNDefaultSpaceColorForDark(NO);
}

static NSColor* AdaptedColor(NSColor* c, BOOL dark) {
  return AdaptOKLab(c, dark, NO);
}

@implementation XNSpaceBackgroundView {
  CALayer* _root;
  CALayer* _fadeHost;   // Colour + pattern layers: fades a whole background in / out.
  CALayer* _colorLayer;
  CALayer* _patternHost;  // The pattern layers: |patternFade| (swipe overlay blend).
  XNTiledPatternLayer* _patternLayer;   // The current pattern.
  XNTiledPatternLayer* _patternLayerB;  // The cross-fade partner: the other pattern.
  CGFloat _patternFade;
  NSUInteger _fadeToken;
  NSArray<NSColor*>* _points;
  NSString* _patternID;
  CGFloat _patternOpacity;
  NSString* _appliedKey;
  NSColor* _glassTint;
  NSString* _glassTintKey;
  CGFloat _glassLevel;
  BOOL _shownBackground;  // The last applied state had a background.
  NSUInteger _builtPointCount;  // Points the colour layers were built for.
  NSString* _builtPatternID;
  uint32_t _patternSeed;
  // What the primary pattern layer was built for (identity = id + seed).
  uint32_t _builtSeed;
  NSArray<NSColor*>* _builtPoints;
  NSUInteger _resizeRenderCount;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _points = @[];
    _patternID = XNPatternNone;
    _patternOpacity = 0.75;
    _glassLevel = 0.75;
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
    self.layer.masksToBounds = YES;
    _patternFade = 1;
    _fadeHost = [CALayer layer];
    _colorLayer = [CALayer layer];
    _patternHost = [CALayer layer];
    _patternLayer = [[XNTiledPatternLayer alloc] init];
    _patternLayerB = [[XNTiledPatternLayer alloc] init];
    _patternLayerB.hidden = YES;
    [self.layer addSublayer:_fadeHost];
    [_fadeHost addSublayer:_colorLayer];
    [_fadeHost addSublayer:_patternHost];
    [_patternHost addSublayer:_patternLayer];
    [_patternHost addSublayer:_patternLayerB];
    self.hidden = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;
  }
  return self;
}

- (BOOL)isFlipped {
  return NO;
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;
}

- (CALayer*)colorLayer {
  return _colorLayer;
}

- (CALayer*)patternLayer {
  return _patternLayer;
}

- (CALayer*)patternLayerB {
  return _patternLayerB;
}

- (BOOL)hasBackground {
  return _points.count > 0;
}

- (uint32_t)patternSeed {
  return _patternSeed;
}

- (BOOL)patternIsGenerated {
  return _patternLayer.generated && !_patternLayer.hidden;
}

- (CGImageRef)generatedPatternImage {
  return _patternLayer.generated ? (__bridge CGImageRef)_patternLayer.contents : nil;
}

- (CGSize)generatedPatternImageSize {
  return _patternLayer.generated && _patternLayer.contents ? _patternLayer.imageSize
                                                          : CGSizeZero;
}

- (NSUInteger)resizeRenderCount {
  return _resizeRenderCount;
}

- (CGFloat)effectivePatternAlphaForPattern:(NSString*)patternID {
  if (self.hidden) {
    return 0;
  }
  CGFloat sum = 0;
  for (XNTiledPatternLayer* l in @[ _patternLayer, _patternLayerB ]) {
    CALayer* pres = l.presentationLayer ?: l;
    if (!l.hidden && [l.patternID isEqualToString:patternID]) {
      sum += pres.opacity / kMaxPatternAlpha;
    }
  }
  // -alphaValue is the root layer's opacity.
  CALayer* rootPres = self.layer.presentationLayer ?: self.layer;
  CALayer* hostPres = _patternHost.presentationLayer ?: _patternHost;
  CALayer* fadePres = _fadeHost.presentationLayer ?: _fadeHost;
  return sum * rootPres.opacity * hostPres.opacity * fadePres.opacity;
}

- (CGFloat)patternFade {
  return _patternFade;
}

- (void)setPatternFade:(CGFloat)fade {
  _patternFade = std::min<CGFloat>(1, std::max<CGFloat>(0, fade));
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _patternHost.opacity = _patternFade;
  [CATransaction commit];
}

- (CGFloat)glassLevel {
  return _glassLevel;
}

- (void)setGlassLevel:(CGFloat)level {
  _glassLevel = std::min<CGFloat>(1, std::max<CGFloat>(0, level));
  _glassTintKey = nil;
}

// Tint alpha: 0.04 (clear) ... 0.16 (default, level 0.75) ... 0.5 (frosted).
static CGFloat GlassTintAlphaForLevel(CGFloat level) {
  return level <= 0.75 ? 0.04 + 0.12 * (level / 0.75)
                       : 0.16 + 0.34 * ((level - 0.75) / 0.25);
}

+ (CGFloat)layoutTintAlphaForGlassLevel:(CGFloat)level {
  level = std::min<CGFloat>(1, std::max<CGFloat>(0, level));
  const CGFloat target = GlassTintAlphaForLevel(0.9);
  const CGFloat lacking = std::max<CGFloat>(0, target - GlassTintAlphaForLevel(level));
  return lacking * std::min<CGFloat>(1, level / 0.75);
}

+ (NSColor*)glassTintForPoints:(NSArray<NSColor*>*)points glassLevel:(CGFloat)level {
  if (!points.count) {
    return nil;
  }
  level = std::min<CGFloat>(1, std::max<CGFloat>(0, level));
  NSColor* (^average)(BOOL) = ^NSColor*(BOOL dark) {
    CGFloat r = 0, g = 0, b = 0;
    for (NSColor* p in points) {
      CGFloat pr, pg, pb;
      RGBOf(AdaptedColor(p, dark), &pr, &pg, &pb);
      r += pr;
      g += pg;
      b += pb;
    }
    const CGFloat n = points.count;
    return [NSColor colorWithSRGBRed:r / n
                               green:g / n
                                blue:b / n
                               alpha:GlassTintAlphaForLevel(level)];
  };
  return XNDynamicColor(average(NO), average(YES));
}

- (NSColor*)glassTintColor {
  if (!_points.count) {
    return nil;
  }
  NSString* key =
      [NSString stringWithFormat:@"%@|%.3f", [self keyOfPoints], _glassLevel];
  if (![key isEqualToString:_glassTintKey]) {
    _glassTint = [XNSpaceBackgroundView glassTintForPoints:_points glassLevel:_glassLevel];
    _glassTintKey = key;
  }
  return _glassTint;
}

- (NSArray<NSColor*>*)points {
  return _points;
}

- (NSString*)patternID {
  return _patternID;
}

- (CGFloat)patternOpacity {
  return _patternOpacity;
}

- (void)setPoints:(NSArray<NSColor*>*)points {
  [self setPoints:points
            patternID:_patternID
       patternOpacity:_patternOpacity
                 seed:_patternSeed
             animated:NO];
}

- (void)setPatternID:(NSString*)patternID {
  [self setPoints:_points
            patternID:patternID
       patternOpacity:_patternOpacity
                 seed:_patternSeed
             animated:NO];
}

- (void)setPatternOpacity:(CGFloat)opacity {
  [self setPoints:_points
            patternID:_patternID
       patternOpacity:opacity
                 seed:_patternSeed
             animated:NO];
}

- (void)setPoints:(NSArray<NSColor*>*)points
        patternID:(NSString*)patternID
   patternOpacity:(CGFloat)opacity
         animated:(BOOL)animated {
  [self setPoints:points patternID:patternID patternOpacity:opacity seed:0 animated:animated];
}

- (void)setPoints:(NSArray<NSColor*>*)points
        patternID:(NSString*)patternID
   patternOpacity:(CGFloat)opacity
             seed:(uint32_t)seed
         animated:(BOOL)animated {
  _patternSeed = seed;
  NSArray* pts = points.count > 3 ? [points subarrayWithRange:NSMakeRange(0, 3)]
                                  : (points ?: @[]);
  NSString* pid = [XNSpacePattern isValidPatternID:patternID ?: @""] ? patternID
                                                                      : XNPatternNone;
  CGFloat op = std::min<CGFloat>(1, std::max<CGFloat>(0, opacity));
  _points = [pts copy];
  _patternID = [pid copy];
  _patternOpacity = op;
  [self applyAnimated:animated];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self applyAnimated:NO];
}

- (void)viewDidChangeBackingProperties {
  [super viewDidChangeBackingProperties];
  CGFloat s = self.window.backingScaleFactor ?: 2;
  _colorLayer.contentsScale = s;
  for (XNTiledPatternLayer* l in @[ _patternLayer, _patternLayerB ]) {
    if (l.generated) {
      // Keeps the image it has (framed in points) until the new scale's is
      // ready.
      if (!l.hidden && l.imageScale != s) {
        [self loadPatternImageForLayer:l];
      }
    } else {
      l.contentsScale = s;
      [l setNeedsDisplay];
    }
  }
}

- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CGRect b = self.layer.bounds;
  _fadeHost.frame = b;
  _colorLayer.frame = b;
  _patternHost.frame = b;
  [self layoutPatternLayer:_patternLayer];
  [self layoutPatternLayer:_patternLayerB];
  for (CALayer* l in _colorLayer.sublayers) {
    l.frame = _colorLayer.bounds;
    if ([l isKindOfClass:CAGradientLayer.class]) {
      ConfigureDiagonal((CAGradientLayer*)l, _colorLayer.bounds.size);
    }
  }
  [CATransaction commit];
}

#pragma mark Generated pattern images

- (CGFloat)patternScale {
  return self.window.backingScaleFactor ?: (NSScreen.mainScreen.backingScaleFactor ?: 2);
}

// Legacy: the whole host. Generated: the image at its own size from the
// host's top-left (larger images crop: resizing within the bucket never
// re-renders); an image that does not cover the host is scaled up to cover
// it and a re-render of the new size is scheduled (debounced).
- (void)layoutPatternLayer:(XNTiledPatternLayer*)layer {
  const CGRect b = _patternHost.bounds;
  if (!layer.generated || !layer.contents || layer.imageSize.width <= 0) {
    layer.frame = b;
    if (layer.generated && !layer.hidden && !layer.contents && !layer.pendingKey &&
        b.size.width > 0 && b.size.height > 0) {
      [self loadPatternImageForLayer:layer];
    }
    return;
  }
  const CGFloat w = b.size.width, h = b.size.height;
  const CGFloat iw = layer.imageSize.width, ih = layer.imageSize.height;
  CGFloat k = 1;
  const BOOL covers = iw + 0.5 >= w && ih + 0.5 >= h;
  if (!covers) {
    k = std::max(w / iw, h / ih);
  }
  layer.frame = CGRectMake(0, h - ih * k, iw * k, ih * k);
  if (!covers && !layer.hidden && !layer.resizeScheduled) {
    layer.resizeScheduled = YES;
    const NSUInteger token = ++layer.resizeToken;
    __weak XNSpaceBackgroundView* weakSelf = self;
    __weak XNTiledPatternLayer* weakLayer = layer;
    // A timer (common modes): also fires during live resize.
    NSTimer* timer = [NSTimer
        timerWithTimeInterval:0.15
                      repeats:NO
                        block:^(NSTimer*) {
                          XNSpaceBackgroundView* me = weakSelf;
                          XNTiledPatternLayer* l = weakLayer;
                          if (!me || !l || l.resizeToken != token) {
                            return;
                          }
                          l.resizeScheduled = NO;
                          if (l.generated && !l.hidden) {
                            ++me->_resizeRenderCount;
                            [me loadPatternImageForLayer:l];
                          }
                        }];
    [NSRunLoop.currentRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
  }
}

- (void)setImage:(CGImageRef)image
            size:(CGSize)size
           scale:(CGFloat)scale
         specKey:(NSString*)key
         onLayer:(XNTiledPatternLayer*)layer
            fade:(BOOL)fade {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (fade && self.window &&
      !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    CATransition* t = [CATransition animation];
    t.type = kCATransitionFade;
    t.duration = 0.2;
    [layer addAnimation:t forKey:@"xnPatternImage"];
  }
  layer.contents = (__bridge id)image;
  layer.contentsScale = scale;
  layer.imageSize = size;
  layer.imageScale = scale;
  layer.imageSpecKey = key;
  [self layoutPatternLayer:layer];
  [CATransaction commit];
}

// Shows the layer's wanted picture: a cached image that covers the host at
// the current scale at once; otherwise a cached one of another size scaled
// meanwhile, and a background render.
- (void)loadPatternImageForLayer:(XNTiledPatternLayer*)layer {
  NSString* key = layer.specKey;
  const CGSize need = _patternHost.bounds.size;
  if (!layer.generated || !key || need.width <= 0 || need.height <= 0) {
    return;
  }
  const CGFloat scale = [self patternScale];
  CGSize size = CGSizeZero;
  CGImageRef image = [XNSpaceGenerator cachedImageForSpecKey:key
                                                    covering:need
                                                       scale:scale
                                                   imageSize:&size];
  if (image) {
    if (image != (__bridge CGImageRef)layer.contents) {
      [self setImage:image size:size scale:scale specKey:key onLayer:layer fade:NO];
    }
    return;
  }
  if (![layer.imageSpecKey isEqualToString:key]) {
    CGFloat otherScale = scale;
    image = [XNSpaceGenerator anyCachedImageForSpecKey:key
                                             imageSize:&size
                                                 scale:&otherScale];
    if (image) {
      [self setImage:image size:size scale:otherScale specKey:key onLayer:layer fade:NO];
    }
  }
  if ([layer.pendingKey isEqualToString:key]) {
    return;
  }
  layer.pendingKey = key;
  __weak XNSpaceBackgroundView* weakSelf = self;
  __weak XNTiledPatternLayer* weakLayer = layer;
  [XNSpaceGenerator
      requestImageForStyle:layer.patternID
                      seed:layer.seed
                    points:layer.points
                      dark:layer.dark
                      size:need
                     scale:scale
                completion:^(CGImageRef img, CGSize imgSize, CGFloat imgScale) {
                  XNSpaceBackgroundView* me = weakSelf;
                  XNTiledPatternLayer* l = weakLayer;
                  if (!me || !l || ![l.pendingKey isEqualToString:key]) {
                    return;
                  }
                  l.pendingKey = nil;
                  if (!img || !l.generated || ![l.specKey isEqualToString:key]) {
                    return;
                  }
                  // A new picture (another seed / colours, or nothing yet)
                  // fades in; a bigger render of the same one swaps in place.
                  const BOOL fade = ![l.imageSpecKey isEqualToString:key];
                  [me setImage:img
                          size:imgSize
                         scale:imgScale
                       specKey:key
                       onLayer:l
                          fade:fade];
                }];
}

// Appearance adaptation (OKLab; see AdaptOKLab).
- (NSColor*)adapted:(NSColor*)c dark:(BOOL)dark {
  return AdaptOKLab(c, dark);
}

// Colours for the current points, adapted to the appearance.
- (NSArray<NSColor*>*)adaptedPoints:(NSArray<NSColor*>*)points {
  BOOL dark = XNIsDarkAppearance(self.effectiveAppearance);
  NSMutableArray<NSColor*>* c = [NSMutableArray array];
  for (NSColor* p in points) {
    [c addObject:[self adapted:p dark:dark]];
  }
  return c;
}

static void AnimateLayerValue(CALayer* layer, NSString* keyPath, id to,
                              NSTimeInterval duration) {
  if (duration <= 0) {
    [layer removeAnimationForKey:[@"xnColor:" stringByAppendingString:keyPath]];
    [layer setValue:to forKeyPath:keyPath];
    return;
  }
  id from = [layer.presentationLayer valueForKeyPath:keyPath]
                ?: [layer valueForKeyPath:keyPath];
  [layer setValue:to forKeyPath:keyPath];
  if (!from || !to) {
    return;
  }
  CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:keyPath];
  a.fromValue = from;
  a.toValue = to;
  a.duration = duration;
  a.timingFunction =
      [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  [layer addAnimation:a forKey:[@"xnColor:" stringByAppendingString:keyPath]];
}

// Same layer structure (point count, pattern): every colour layer animates
// old -> new continuously (no cross-fade, no end-of-animation switch).
- (void)interpolateColorLayersOver:(NSTimeInterval)duration {
  [self setColorLayersForPoints:_points duration:duration];
}

// Stops of the diagonal: colour 2 (top-left), the primary, colour 3
// (bottom-right); with two points colour 2 is both ends. OKLab-smoothed, the
// primary dominant over the middle with the boundaries feathered wide.
static NSArray* DiagonalStops(NSArray<NSColor*>* c) {
  NSColor* first = c.count > 1 ? c[1] : c[0];
  NSColor* last = c.count > 2 ? c[2] : first;
  NSArray<NSColor*>* colors;
  NSArray<NSNumber*>* locations;
  XNGradientStops(c[0], first, last, 0.3, &colors, &locations);
  NSMutableArray* cg = [NSMutableArray array];
  for (NSColor* x in colors) {
    [cg addObject:(id)x.CGColor];
  }
  return cg;
}

static NSArray* DiagonalLocations() {
  NSArray<NSColor*>* colors;
  NSArray<NSNumber*>* locations;
  XNGradientStops(NSColor.blackColor, NSColor.blackColor, NSColor.blackColor, 0.3, &colors,
                  &locations);
  return locations;
}

// The corner-to-corner diagonal of the actual frame (about 29.4 degrees on a
// 16:9 view): a CAGradientLayer's unit-square gradient runs top-left to
// bottom-right and is stretched to the layer, so the colour at the top-left
// corner is colour 2 and at the bottom-right colour 3, whatever the aspect.
// Layer coordinates are y-up here, so the top-left is (0, 1).
static void ConfigureDiagonal(CAGradientLayer* g, CGSize) {
  g.startPoint = CGPointMake(0, 1);
  g.endPoint = CGPointMake(1, 0);
}

// Colour layers for |points| (same structure as built): animated over
// |duration|, or set directly when it is 0.
- (void)setColorLayersForPoints:(NSArray<NSColor*>*)points
                       duration:(NSTimeInterval)duration {
  NSArray<NSColor*>* c = [self adaptedPoints:points];
  NSArray<CALayer*>* subs = _colorLayer.sublayers;
  if (c.count == 1) {
    AnimateLayerValue(_colorLayer, @"backgroundColor", (id)c[0].CGColor, duration);
  } else if (c.count >= 2 && subs.count == 1) {
    AnimateLayerValue(_colorLayer, @"backgroundColor", (id)c[0].CGColor, duration);
    AnimateLayerValue(subs[0], @"colors", DiagonalStops(c), duration);
  }
}

- (void)rebuildColorLayers {
  for (CALayer* l in [_colorLayer.sublayers copy]) {
    [l removeFromSuperlayer];
  }
  _colorLayer.backgroundColor = nil;
  BOOL dark = XNIsDarkAppearance(self.effectiveAppearance);
  NSMutableArray<NSColor*>* c = [NSMutableArray array];
  for (NSColor* p in _points) {
    [c addObject:[self adapted:p dark:dark]];
  }
  if (c.count == 0) {
    return;
  }
  CGRect b = _colorLayer.bounds;
  if (c.count == 1) {
    _colorLayer.backgroundColor = c[0].CGColor;
  } else {
    // 2 or 3 points: one real 45 degree diagonal, colour 2 at the top-left,
    // the primary over the middle 50%, colour 3 (or colour 2 again) at the
    // bottom-right. The primary also sits underneath as the base colour.
    _colorLayer.backgroundColor = c[0].CGColor;
    CAGradientLayer* g = [CAGradientLayer layer];
    g.frame = b;
    g.colors = DiagonalStops(c);
    g.locations = DiagonalLocations();
    ConfigureDiagonal(g, b.size);
    [_colorLayer addSublayer:g];
  }
}

static NSColor* LerpSRGB(NSColor* a, NSColor* b, CGFloat t) {
  NSColor* x = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: a;
  NSColor* y = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: b;
  return [NSColor colorWithSRGBRed:x.redComponent + (y.redComponent - x.redComponent) * t
                             green:x.greenComponent + (y.greenComponent - x.greenComponent) * t
                              blue:x.blueComponent + (y.blueComponent - x.blueComponent) * t
                             alpha:x.alphaComponent + (y.alphaComponent - x.alphaComponent) * t];
}

// Opacity of |layer| as it is on screen now (a running animation counts).
static float OnScreenOpacity(CALayer* layer) {
  return layer.animationKeys.count && layer.presentationLayer
             ? layer.presentationLayer.opacity
             : layer.opacity;
}

// Opacity |from| -> |to| over |duration| (the model value is |to| at once).
// Callers run inside a disabled-actions transaction.
static void FadeLayer(CALayer* layer, NSString* key, float from, float to,
                      NSTimeInterval duration) {
  [layer removeAnimationForKey:key];
  layer.opacity = to;
  if (duration <= 0 || from == to) {
    return;
  }
  CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"opacity"];
  a.fromValue = @(from);
  a.toValue = @(to);
  a.duration = duration;
  a.timingFunction =
      [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  [layer addAnimation:a forKey:key];
}

// Points |layer| at |pid| / |seed| (colours |points|). Legacy tiles draw
// now, in the current transaction (a late async draw shows as a flash).
// Generated: a cached image shows at once, else it renders off the main
// thread and fades in; |keepStale| keeps the image the layer shows meanwhile
// when it is the same style (Shuffle, colour or appearance edits cross-fade
// old -> new instead of blinking). Hidden for none.
- (void)showPattern:(NSString*)pid
               seed:(uint32_t)seed
             points:(NSArray<NSColor*>*)points
            onLayer:(XNTiledPatternLayer*)layer
          keepStale:(BOOL)keepStale {
  const BOOL dark = XNIsDarkAppearance(self.effectiveAppearance);
  const BOOL none = [pid isEqualToString:XNPatternNone];
  const BOOL wasHidden = layer.hidden;
  if (none) {
    layer.patternID = XNPatternNone;
    layer.hidden = YES;
    return;
  }
  if (![XNSpaceGenerator usesGeneratorForStyle:pid seed:seed]) {
    NSColor* ink = dark ? NSColor.whiteColor : NSColor.blackColor;
    if (layer.generated) {
      [layer removeAnimationForKey:@"xnPatternImage"];
      layer.generated = NO;
      layer.contents = nil;
      layer.specKey = nil;
      layer.imageSpecKey = nil;
      layer.pendingKey = nil;
      layer.patternID = XNPatternNone;
      layer.frame = _patternHost.bounds;
    }
    if (![layer.patternID isEqualToString:pid] || ![layer.ink isEqual:ink]) {
      layer.patternID = pid;
      layer.ink = ink;
      layer.contentsScale = self.window.backingScaleFactor ?: 2;
      [layer setNeedsDisplay];
      [layer displayIfNeeded];
    }
    layer.seed = seed;
    layer.hidden = NO;
    return;
  }
  NSString* key = [XNSpaceGenerator specKeyForStyle:pid seed:seed points:points dark:dark];
  const BOOL sameStyle = layer.generated && [layer.patternID isEqualToString:pid];
  if (!layer.generated) {
    layer.generated = YES;
    layer.contents = nil;
    layer.imageSpecKey = nil;
  }
  if (!(keepStale && sameStyle && !wasHidden) && ![layer.imageSpecKey isEqualToString:key]) {
    [layer removeAnimationForKey:@"xnPatternImage"];
    layer.contents = nil;
    layer.imageSpecKey = nil;
  }
  layer.patternID = pid;
  layer.seed = seed;
  layer.points = points ?: @[];
  layer.dark = dark;
  layer.specKey = key;
  layer.hidden = NO;
  [self loadPatternImageForLayer:layer];
  [self layoutPatternLayer:layer];
}

// The partner layer carries the pattern that is not the current one.
- (void)clearPatternPartner {
  [_patternLayerB removeAnimationForKey:@"xnPattern"];
  _patternLayerB.hidden = YES;
  _patternLayerB.opacity = 0;
}

// Bring the whole background to full strength again; returns the on-screen
// fade it had (1 when none was running). Stops a pending hide.
- (float)cancelBackgroundFade {
  ++_fadeToken;
  const float current = OnScreenOpacity(_fadeHost);
  [_fadeHost removeAnimationForKey:kXNSpaceFadeKey];
  _fadeHost.opacity = 1;
  return current;
}

- (BOOL)blendFromPoints:(NSArray<NSColor*>*)fa
              patternID:(NSString*)pa
                opacity:(CGFloat)oa
               toPoints:(NSArray<NSColor*>*)fb
              patternID:(NSString*)pb
                opacity:(CGFloat)ob
               progress:(CGFloat)p {
  return [self blendFromPoints:fa
                     patternID:pa
                       opacity:oa
                          seed:0
                      toPoints:fb
                     patternID:pb
                       opacity:ob
                          seed:0
                      progress:p];
}

- (BOOL)blendFromPoints:(NSArray<NSColor*>*)fa
              patternID:(NSString*)pa
                opacity:(CGFloat)oa
                   seed:(uint32_t)sa
               toPoints:(NSArray<NSColor*>*)fb
              patternID:(NSString*)pb
                opacity:(CGFloat)ob
                   seed:(uint32_t)sb
               progress:(CGFloat)p {
  NSUInteger n = std::min<NSUInteger>(3, fa.count);
  NSString* ida = [XNSpacePattern isValidPatternID:pa ?: @""] ? pa : XNPatternNone;
  NSString* idb = [XNSpacePattern isValidPatternID:pb ?: @""] ? pb : XNPatternNone;
  NSString* keyA = PatternIdentity(ida, sa);
  NSString* keyB = PatternIdentity(idb, sb);
  // The colour structure must match; the patterns may differ (their layers
  // cross-fade by |progress| like the colours).
  if (self.hidden || n == 0 || n != std::min<NSUInteger>(3, fb.count) ||
      n != _builtPointCount || ![keyA isEqual:PatternIdentity(_builtPatternID, _builtSeed)]) {
    return NO;
  }
  p = std::min<CGFloat>(1, std::max<CGFloat>(0, p));
  NSMutableArray<NSColor*>* pts = [NSMutableArray array];
  for (NSUInteger i = 0; i < n; ++i) {
    [pts addObject:LerpSRGB(fa[i], fb[i], p)];
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self.layer removeAnimationForKey:kXNSpaceCrossfadeKey];
  [self cancelBackgroundFade];
  [self setColorLayersForPoints:pts duration:0];
  [_patternLayer removeAnimationForKey:@"xnColor:opacity"];
  [_patternLayerB removeAnimationForKey:@"xnPattern"];
  if ([keyA isEqual:keyB]) {
    _patternLayer.opacity = (oa + (ob - oa) * p) * kMaxPatternAlpha;
    [self clearPatternPartner];
  } else {
    // Old pattern out, new one in.
    _patternLayer.opacity = oa * (1 - p) * kMaxPatternAlpha;
    [self showPattern:idb seed:sb points:fb onLayer:_patternLayerB keepStale:NO];
    _patternLayerB.opacity = ob * p * kMaxPatternAlpha;
    _patternLayerB.hidden = _patternLayerB.hidden || p <= 0;
  }
  [CATransaction commit];
  return YES;
}

// Same colour structure: interpolates the colours in place and moves the
// pattern layers to the new pattern: same pattern, its strength; otherwise the
// old pattern fades out on the partner layer while the new one fades in.
- (void)interpolateToCurrentOver:(NSTimeInterval)d
                      oldPattern:(NSString*)oldPattern
                         oldSeed:(uint32_t)oldSeed
                       oldPoints:(NSArray<NSColor*>*)oldPoints {
  [self interpolateColorLayersOver:d];
  const float target = _patternOpacity * kMaxPatternAlpha;
  const float shown = OnScreenOpacity(_patternLayer);
  if ([PatternIdentity(oldPattern, oldSeed) isEqual:PatternIdentity(_patternID, _patternSeed)]) {
    // Same picture (colours may differ: a generated one re-renders in place).
    [self showPattern:_patternID
                 seed:_patternSeed
               points:_points
              onLayer:_patternLayer
            keepStale:YES];
    AnimateLayerValue(_patternLayer, @"opacity", @(target), d);
    return;
  }
  [_patternLayer removeAnimationForKey:@"xnColor:opacity"];
  [self showPattern:oldPattern seed:oldSeed points:oldPoints onLayer:_patternLayerB keepStale:NO];
  FadeLayer(_patternLayerB, @"xnPattern", _patternLayerB.hidden ? 0 : shown, 0, d);
  [self showPattern:_patternID seed:_patternSeed points:_points onLayer:_patternLayer keepStale:NO];
  FadeLayer(_patternLayer, @"xnColor:opacity", 0, target, d);
}

- (void)applyAnimated:(BOOL)animated {
  BOOL has = _points.count > 0;
  NSString* key = [NSString stringWithFormat:@"%@|%@#%u|%.3f|%d|%d", [self keyOfPoints],
                                             _patternID, _patternSeed, _patternOpacity,
                                             XNIsDarkAppearance(self.effectiveAppearance),
                                             (int)self.hidden];
  if ([key isEqualToString:_appliedKey]) {
    return;
  }
  const BOOL hadAny = _appliedKey != nil;
  const NSUInteger oldCount = _builtPointCount;
  NSString* oldPattern = _builtPatternID;
  const uint32_t oldSeed = _builtSeed;
  NSArray<NSColor*>* oldPoints = _builtPoints ?: @[];
  // On screen before this change (a fade-out in progress still shows it).
  const BOOL wasVisible = hadAny && !self.hidden && oldCount > 0;
  _appliedKey = key;
  _shownBackground = has;
  const BOOL canAnimate =
      animated && hadAny && self.window &&
      !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  const NSTimeInterval d = kXNSpaceCrossfadeDuration;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  const float fadeWas = [self cancelBackgroundFade];
  [CATransaction commit];
  // Same structure: interpolate the colours (and cross-fade the patterns) in
  // place instead of cross-fading two renders.
  if (canAnimate && has && wasVisible && oldCount == _points.count) {
    [self.layer removeAnimationForKey:kXNSpaceCrossfadeKey];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self interpolateToCurrentOver:d
                        oldPattern:oldPattern
                           oldSeed:oldSeed
                         oldPoints:oldPoints];
    // A fade-out this interrupts comes back to full.
    FadeLayer(_fadeHost, kXNSpaceFadeKey, fadeWas, 1, d);
    [CATransaction commit];
    _builtPatternID = [_patternID copy];
    _builtSeed = _patternSeed;
    _builtPoints = [_points copy];
    return;
  }
  // Fading out to no background: the old one stays up and fades, then goes.
  if (canAnimate && !has && wasVisible) {
    [self.layer removeAnimationForKey:kXNSpaceCrossfadeKey];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    FadeLayer(_fadeHost, kXNSpaceFadeKey, fadeWas, 0, d);
    [CATransaction commit];
    const NSUInteger token = _fadeToken;
    __weak XNSpaceBackgroundView* weakSelf = self;
    // A timer (not a main-queue block): it also fires in nested run loops.
    [NSTimer scheduledTimerWithTimeInterval:d + 0.03
                                    repeats:NO
                                      block:^(NSTimer*) {
                                        XNSpaceBackgroundView* me = weakSelf;
                                        if (me && me->_fadeToken == token &&
                                            me->_points.count == 0) {
                                          [me finishFadeOut];
                                        }
                                      }];
    return;
  }
  _builtPointCount = _points.count;
  _builtPatternID = [_patternID copy];
  _builtSeed = _patternSeed;
  _builtPoints = [_points copy];
  // Cross-fade old -> new when the colour structure changes (colour layers and
  // pattern together: a transition on the root layer blends the whole old
  // render into the new one, so nothing flashes). Not on the first set, not
  // when there was nothing to fade from or to, and not under Reduce Motion.
  if (canAnimate && has && wasVisible) {
    CATransition* fade = [CATransition animation];
    fade.type = kCATransitionFade;
    fade.duration = d;
    fade.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [self.layer addAnimation:fade forKey:kXNSpaceCrossfadeKey];
  } else {
    [self.layer removeAnimationForKey:kXNSpaceCrossfadeKey];
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.hidden = !has;
  [self rebuildColorLayers];
  [self clearPatternPartner];
  [_patternLayer removeAnimationForKey:@"xnColor:opacity"];
  if (!_patternLayer.generated) {
    _patternLayer.patternID = XNPatternNone;  // Forces the redraw below.
  }
  [self showPattern:has ? _patternID : XNPatternNone
               seed:_patternSeed
             points:_points
            onLayer:_patternLayer
          keepStale:YES];
  _patternLayer.opacity = has ? _patternOpacity * kMaxPatternAlpha : 0;
  // Nothing before: the new background fades in from nothing.
  if (canAnimate && has && !wasVisible) {
    FadeLayer(_fadeHost, kXNSpaceFadeKey, 0, 1, d);
  }
  [CATransaction commit];
  [self setNeedsLayout:YES];
}

// End of a fade-out to nothing: hides the view and clears the layers.
- (void)finishFadeOut {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self cancelBackgroundFade];
  _builtPointCount = 0;
  _builtPatternID = XNPatternNone;
  _builtSeed = 0;
  _builtPoints = @[];
  self.hidden = YES;
  [self rebuildColorLayers];
  [self clearPatternPartner];
  [self showPattern:XNPatternNone seed:0 points:@[] onLayer:_patternLayer keepStale:NO];
  _patternLayer.opacity = 0;
  [CATransaction commit];
}

- (NSString*)keyOfPoints {
  NSMutableArray* hex = [NSMutableArray array];
  for (NSColor* p in _points) {
    [hex addObject:XNHexStringForColor(p)];
  }
  return [hex componentsJoinedByString:@","];
}

@end
