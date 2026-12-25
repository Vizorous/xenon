// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_space_generator.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"

const uint32_t kXNDefaultPatternSeed = 0x2545F491u;
const CGFloat kXNPatternSizeBucket = 128;

namespace {

// ---------------------------------------------------------------------------
// Deterministic randomness (no rand(), no libc PRNG).

// Integer finaliser (lowbias32): a well mixed 32-bit hash.
inline uint32_t Mix(uint32_t x) {
  x ^= x >> 16;
  x *= 0x7feb352dU;
  x ^= x >> 15;
  x *= 0x846ca68bU;
  x ^= x >> 16;
  return x;
}

inline uint32_t Hash2(uint32_t seed, int32_t x, int32_t y) {
  return Mix(seed ^ Mix(static_cast<uint32_t>(x) * 0x9E3779B1U ^
                        Mix(static_cast<uint32_t>(y) + 0x632BE5ABU)));
}

inline float Unit(uint32_t h) {
  return static_cast<float>(h >> 8) * (1.0f / 16777216.0f);
}

// PCG32 (O'Neill): per-cell parameters.
struct Pcg32 {
  uint64_t state = 0;
  uint64_t inc = 0;
  explicit Pcg32(uint64_t seed, uint64_t seq = 0x5851F42Du) {
    inc = (seq << 1u) | 1u;
    next();
    state += seed;
    next();
  }
  uint32_t next() {
    uint64_t old = state;
    state = old * 6364136223846793005ULL + inc;
    uint32_t xorshifted = static_cast<uint32_t>(((old >> 18u) ^ old) >> 27u);
    uint32_t rot = static_cast<uint32_t>(old >> 59u);
    return (xorshifted >> rot) | (xorshifted << ((32u - rot) & 31u));
  }
  float unit() { return Unit(next()); }
  float range(float a, float b) { return a + (b - a) * unit(); }
};

// 2D gradient noise (Perlin), about -1...1, 8 gradient directions.
inline float Fade(float t) {
  return t * t * t * (t * (t * 6 - 15) + 10);
}

inline float Grad(uint32_t h, float dx, float dy) {
  static const float kG[8][2] = {{1, 0},          {-1, 0},         {0, 1},
                                 {0, -1},         {0.7071f, 0.7071f}, {-0.7071f, 0.7071f},
                                 {0.7071f, -0.7071f}, {-0.7071f, -0.7071f}};
  const float* g = kG[h & 7];
  return g[0] * dx + g[1] * dy;
}

float Perlin(uint32_t seed, float x, float y) {
  const float fx = std::floor(x), fy = std::floor(y);
  const int32_t ix = static_cast<int32_t>(fx), iy = static_cast<int32_t>(fy);
  const float dx = x - fx, dy = y - fy;
  const float n00 = Grad(Hash2(seed, ix, iy), dx, dy);
  const float n10 = Grad(Hash2(seed, ix + 1, iy), dx - 1, dy);
  const float n01 = Grad(Hash2(seed, ix, iy + 1), dx, dy - 1);
  const float n11 = Grad(Hash2(seed, ix + 1, iy + 1), dx - 1, dy - 1);
  const float u = Fade(dx), v = Fade(dy);
  const float a = n00 + (n10 - n00) * u;
  const float b = n01 + (n11 - n01) * u;
  return (a + (b - a) * v) * 1.4142f;
}

// Fractal sum of |octaves| rotated octaves, about -1...1.
float Fbm(uint32_t seed, float x, float y, int octaves) {
  float sum = 0, amp = 0.5f, norm = 0;
  for (int i = 0; i < octaves; ++i) {
    sum += amp * Perlin(seed + static_cast<uint32_t>(i) * 1013u, x, y);
    norm += amp;
    const float rx = 0.8f * x - 0.6f * y, ry = 0.6f * x + 0.8f * y;
    x = rx * 2.03f + 17.1f;
    y = ry * 2.03f + 5.3f;
    amp *= 0.5f;
  }
  return sum / norm;
}

inline float Smooth(float e0, float e1, float x) {
  float t = std::min(1.0f, std::max(0.0f, (x - e0) / (e1 - e0)));
  return t * t * (3 - 2 * t);
}

// ---------------------------------------------------------------------------
// Styles.

enum class Style {
  kNone,
  kGrain,
  kNoise,
  kDots,
  kGrid,
  kLines,
  kWaves,
  kTopography,
  kBlobs,
  kHexagons,
  kChecker,
  kZigzag,
  kPlus,
  kStars,
};

Style StyleFor(NSString* s) {
  static NSDictionary<NSString*, NSNumber*>* map;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    map = @{
      XNPatternGrain : @((int)Style::kGrain),
      XNPatternNoise : @((int)Style::kNoise),
      XNPatternDots : @((int)Style::kDots),
      XNPatternGrid : @((int)Style::kGrid),
      XNPatternLines : @((int)Style::kLines),
      XNPatternWaves : @((int)Style::kWaves),
      XNPatternTopography : @((int)Style::kTopography),
      XNPatternBlobs : @((int)Style::kBlobs),
      XNPatternHexagons : @((int)Style::kHexagons),
      XNPatternChecker : @((int)Style::kChecker),
      XNPatternZigzag : @((int)Style::kZigzag),
      XNPatternPlus : @((int)Style::kPlus),
      XNPatternStars : @((int)Style::kStars),
    };
  });
  NSNumber* n = s ? map[s] : nil;
  return n ? static_cast<Style>(n.intValue) : Style::kNone;
}

struct Rgb {
  float r = 0, g = 0, b = 0;
};

// Everything a render needs, plain data (built on the caller's thread).
struct Spec {
  Style style = Style::kNone;
  NSString* __strong styleID;  // For the lattice tiles.
  uint32_t seed = 1;
  int n = 1;
  Rgb ink[3];
};

void RGBOf(NSColor* c, float* r, float* g, float* b) {
  NSColor* s = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  *r = s ? static_cast<float>(s.redComponent) : 0.5f;
  *g = s ? static_cast<float>(s.greenComponent) : 0.5f;
  *b = s ? static_cast<float>(s.blueComponent) : 0.5f;
}

// The ink of a colour point: a deep shade of it in light appearance (the
// background is washed toward white), a light tint of it in dark.
Rgb InkFor(NSColor* point, bool dark) {
  float r, g, b;
  RGBOf(point, &r, &g, &b);
  Rgb o;
  if (dark) {
    o.r = r + (1 - r) * 0.6f;
    o.g = g + (1 - g) * 0.6f;
    o.b = b + (1 - b) * 0.6f;
  } else {
    o.r = r * 0.36f;
    o.g = g * 0.36f;
    o.b = b * 0.36f;
  }
  return o;
}

Spec MakeSpec(NSString* style, uint32_t seed, NSArray<NSColor*>* points, bool dark) {
  Spec s;
  s.style = StyleFor(style);
  s.styleID = [style copy];
  s.seed = [XNSpaceGenerator effectiveSeed:seed];
  s.n = static_cast<int>(std::min<NSUInteger>(3, points.count));
  if (s.n == 0) {
    s.n = 1;
    s.ink[0] = dark ? Rgb{1, 1, 1} : Rgb{0, 0, 0};
  } else {
    for (int i = 0; i < s.n; ++i) {
      s.ink[i] = InkFor(points[i], dark);
    }
  }
  return s;
}

// Ink at world point (x, y): the colour points spread over the picture by
// low-frequency seeded noise (soft regions of each colour).
Rgb ColourAt(const Spec& s, float x, float y) {
  if (s.n == 1) {
    return s.ink[0];
  }
  float w[3], sum = 0;
  for (int i = 0; i < s.n; ++i) {
    float v = 0.5f + 0.5f * Fbm(s.seed + 101u * (i + 1), x / 520.0f, y / 520.0f, 2);
    v = std::max(0.001f, v);
    w[i] = v * v * v * v;
    sum += w[i];
  }
  Rgb o;
  for (int i = 0; i < s.n; ++i) {
    o.r += s.ink[i].r * w[i] / sum;
    o.g += s.ink[i].g * w[i] / sum;
    o.b += s.ink[i].b * w[i] / sum;
  }
  return o;
}

CGColorSpaceRef SRGB() {
  static CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  return cs;
}

CGColorSpaceRef Gray() {
  static CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
  return cs;
}

// A low-resolution premultiplied RGBA image of |fn| sampled every |step|
// points on the world grid (sample (i, j) at (i * step, j * step)); draw it
// with DrawField so sample centres land on their world points.
template <typename F>
CGImageRef FieldImage(CGFloat w, CGFloat h, CGFloat step, F fn) CF_RETURNS_RETAINED {
  const size_t nx = static_cast<size_t>(std::ceil(w / step)) + 1;
  const size_t ny = static_cast<size_t>(std::ceil(h / step)) + 1;
  CGContextRef ctx = CGBitmapContextCreate(nullptr, nx, ny, 8, nx * 4, SRGB(),
                                           kCGImageAlphaPremultipliedLast);
  if (!ctx) {
    return nullptr;
  }
  uint8_t* data = static_cast<uint8_t*>(CGBitmapContextGetData(ctx));
  const size_t stride = CGBitmapContextGetBytesPerRow(ctx);
  for (size_t j = 0; j < ny; ++j) {
    uint8_t* row = data + j * stride;  // Row 0 is the top.
    for (size_t i = 0; i < nx; ++i) {
      float a = 1;
      Rgb c = fn(static_cast<float>(i * step), static_cast<float>(j * step), &a);
      a = std::min(1.0f, std::max(0.0f, a));
      uint8_t* p = row + i * 4;
      p[0] = static_cast<uint8_t>(std::lround(std::min(1.0f, c.r) * a * 255));
      p[1] = static_cast<uint8_t>(std::lround(std::min(1.0f, c.g) * a * 255));
      p[2] = static_cast<uint8_t>(std::lround(std::min(1.0f, c.b) * a * 255));
      p[3] = static_cast<uint8_t>(std::lround(a * 255));
    }
  }
  CGImageRef image = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return image;
}

// Draws a FieldImage over a |w| x |h| point canvas (y up, CTM in points).
void DrawField(CGContextRef ctx, CGImageRef field, CGFloat w, CGFloat h, CGFloat step) {
  if (!field) {
    return;
  }
  const CGFloat nx = CGImageGetWidth(field), ny = CGImageGetHeight(field);
  CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
  CGContextDrawImage(ctx,
                     CGRectMake(-step / 2, h + step / 2 - ny * step, nx * step, ny * step),
                     field);
}

// A gray mask canvas: black, shapes drawn in white, CTM in points, y up.
struct Mask {
  CGContextRef ctx = nullptr;
  size_t pw = 0, ph = 0;
  Mask(size_t w, size_t h, CGFloat scale) : pw(w), ph(h) {
    ctx = CGBitmapContextCreate(nullptr, w, h, 8, 0, Gray(), kCGImageAlphaNone);
    if (ctx) {
      CGContextSetGrayFillColor(ctx, 0, 1);
      CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
      CGContextScaleCTM(ctx, scale, scale);
      CGContextSetGrayFillColor(ctx, 1, 1);
      CGContextSetGrayStrokeColor(ctx, 1, 1);
      CGContextSetAllowsAntialiasing(ctx, true);
      CGContextSetShouldAntialias(ctx, true);
    }
  }
  ~Mask() {
    if (ctx) {
      CGContextRelease(ctx);
    }
  }
  CGImageRef image() const CF_RETURNS_RETAINED { return ctx ? CGBitmapContextCreateImage(ctx) : nullptr; }
};

void DrawStar(CGContextRef ctx, CGPoint c, CGFloat r, int points, CGFloat inner,
              CGFloat rotation) {
  CGContextBeginPath(ctx);
  for (int i = 0; i < points * 2; ++i) {
    CGFloat rad = (i % 2 == 0) ? r : r * inner;
    CGFloat a = rotation - M_PI_2 + i * M_PI / points;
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

// Contour lines of a seeded fractal field: the field is sampled on a 5 pt
// world grid and interpolated bilinearly per device pixel; a pixel's ink is
// its distance to the nearest contour level (|f - level| / |grad f|, in
// points) against the line's half width, anti-aliased over one pixel. Every
// fifth level is an index line, thicker. Written straight into the mask
// (row 0 = top), so the cost is per pixel, not per stroked segment, and every
// canvas size draws the same lines (world grid).
void DrawTopography(const Spec& s, uint8_t* mask, size_t stride, size_t pw, size_t ph,
                    CGFloat w, CGFloat h, CGFloat scale) {
  constexpr float kStep = 5, kScale = 300, kSpacing = 0.075f;
  constexpr float kThin = 0.5f, kThick = 0.85f;  // Half widths, points.
  const int nx = static_cast<int>(std::ceil(w / kStep)) + 2;
  const int ny = static_cast<int>(std::ceil(h / kStep)) + 2;
  std::vector<float> f(static_cast<size_t>(nx) * ny);
  for (int j = 0; j < ny; ++j) {
    for (int i = 0; i < nx; ++i) {
      f[j * nx + i] = Fbm(s.seed, (i * kStep) / kScale + 31.7f,
                          (j * kStep) / kScale + 11.3f, 4);
    }
  }
  const float inv = 1.0f / static_cast<float>(scale);
  const float sc = static_cast<float>(scale);
  for (size_t py = 0; py < ph; ++py) {
    const float y = (static_cast<float>(py) + 0.5f) * inv;
    const int j = std::min(ny - 2, static_cast<int>(y / kStep));
    const float ty = y / kStep - j;
    const float* r0 = &f[j * nx];
    const float* r1 = &f[(j + 1) * nx];
    uint8_t* row = mask + py * stride;
    for (size_t px = 0; px < pw; ++px) {
      const float x = (static_cast<float>(px) + 0.5f) * inv;
      const int i = std::min(nx - 2, static_cast<int>(x / kStep));
      const float tx = x / kStep - i;
      const float f00 = r0[i], f10 = r0[i + 1], f01 = r1[i], f11 = r1[i + 1];
      const float top = f00 + (f10 - f00) * tx;
      const float bottom = f01 + (f11 - f01) * tx;
      const float v = top + (bottom - top) * ty;
      const float gx = ((f10 - f00) + ((f11 - f01) - (f10 - f00)) * ty) / kStep;
      const float gy = (bottom - top) / kStep;
      const float g = std::sqrt(gx * gx + gy * gy) + 1e-6f;
      const float k = std::nearbyint(v / kSpacing);
      const float d = std::fabs(v - k * kSpacing) / g;  // Points.
      const int ki = static_cast<int>(k);
      const float half = (ki % 5 == 0) ? kThick : kThin;
      const float a = std::min(1.0f, std::max(0.0f, (half - d) * sc + 0.5f));
      row[px] = static_cast<uint8_t>(a * 255.0f + 0.5f);
    }
  }
}

// Flowing lines: one row every 26 pt (world rows), each with its own
// wavelength / amplitude / phase plus a slow noise drift, so no two rows and
// no two stretches of a row repeat.
void DrawWaves(const Spec& s, CGContextRef ctx, CGFloat w, CGFloat h) {
  constexpr float kRow = 26;
  CGContextSetLineWidth(ctx, 1.2);
  CGContextSetLineCap(ctx, kCGLineCapRound);
  CGContextSetLineJoin(ctx, kCGLineJoinRound);
  const int k0 = -1, k1 = static_cast<int>(std::ceil(h / kRow)) + 1;
  for (int k = k0; k <= k1; ++k) {
    Pcg32 r(Hash2(s.seed, k, 0x77));
    const float lambda = r.range(130, 300);
    const float amp = r.range(3, 8);
    const float phase = r.range(0, 6.2831853f);
    CGContextBeginPath(ctx);
    for (float x = -4; x <= w + 4; x += 4) {
      const float y = k * kRow + amp * std::sin(6.2831853f * x / lambda + phase) +
                      10 * Perlin(s.seed + 31u, x / 240.0f, k * 0.61f + 0.5f);
      if (x == -4) {
        CGContextMoveToPoint(ctx, x, h - y);
      } else {
        CGContextAddLineToPoint(ctx, x, h - y);
      }
    }
    CGContextStrokePath(ctx);
  }
}

// Confetti: stars, dots and dashes scattered in 46 pt world cells.
void DrawStars(const Spec& s, CGContextRef ctx, CGFloat w, CGFloat h) {
  constexpr float kCell = 46;
  const int nx = static_cast<int>(std::ceil(w / kCell)) + 1;
  const int ny = static_cast<int>(std::ceil(h / kCell)) + 1;
  CGContextSetLineWidth(ctx, 1.2);
  CGContextSetLineCap(ctx, kCGLineCapRound);
  for (int cy = -1; cy < ny; ++cy) {
    for (int cx = -1; cx < nx; ++cx) {
      Pcg32 r(Hash2(s.seed ^ 0x51u, cx, cy));
      if (r.unit() > 0.62f) {
        continue;
      }
      const CGFloat x = (cx + r.unit()) * kCell, y = (cy + r.unit()) * kCell;
      const CGFloat rad = r.range(2, 5);
      const uint32_t kind = r.next() % 3;
      const CGFloat rot = r.range(0, 6.2831853f);
      const CGPoint c = CGPointMake(x, h - y);
      if (kind == 0) {
        DrawStar(ctx, c, rad + 1, 4, 0.38, rot);
      } else if (kind == 1) {
        CGContextFillEllipseInRect(ctx, CGRectMake(c.x - rad / 2, c.y - rad / 2, rad, rad));
      } else {
        const CGFloat dx = rad * cos(rot), dy = rad * sin(rot);
        CGContextMoveToPoint(ctx, c.x - dx, c.y - dy);
        CGContextAddLineToPoint(ctx, c.x + dx, c.y + dy);
        CGContextStrokePath(ctx);
      }
    }
  }
}

// The old tile shapes laid over the whole canvas from the top-left, shifted
// by the seed (the alpha modulation in the colour field breaks the repeat).
void DrawLattice(const Spec& s, CGContextRef ctx, CGFloat w, CGFloat h, CGFloat scale) {
  CGSize ts = [XNSpacePattern tileSizeForPattern:s.styleID];
  if (ts.width <= 0) {
    return;
  }
  const size_t tw = static_cast<size_t>(std::lround(ts.width * scale));
  const size_t th = static_cast<size_t>(std::lround(ts.height * scale));
  Mask tile(tw, th, scale);
  if (!tile.ctx) {
    return;
  }
  XNDrawPatternTileShapes(tile.ctx, s.styleID, ts.width, ts.height);
  CGImageRef image = tile.image();
  Pcg32 r(s.seed, 0x1a77);
  const CGFloat ox = std::floor(r.unit() * ts.width);
  const CGFloat oy = std::floor(r.unit() * ts.height);
  // Tile boundaries at world x = ox + k * tw, world y = oy + k * th.
  const CGFloat px = std::fmod(ox, ts.width) - ts.width;
  const CGFloat py = std::fmod(h - oy, ts.height) - ts.height;
  CGContextDrawTiledImage(ctx, CGRectMake(px, py, ts.width, ts.height), image);
  CGImageRelease(image);
}

bool IsLattice(Style st) {
  switch (st) {
    case Style::kDots: case Style::kGrid: case Style::kLines: case Style::kHexagons:
    case Style::kChecker: case Style::kZigzag: case Style::kPlus:
      return true;
    default:
      return false;
  }
}

CGImageRef Render(const Spec& s, CGFloat w, CGFloat h, CGFloat scale) CF_RETURNS_RETAINED {
  if (s.style == Style::kNone || w <= 0 || h <= 0 || scale <= 0) {
    return nullptr;
  }
  const size_t pw = static_cast<size_t>(std::lround(w * scale));
  const size_t ph = static_cast<size_t>(std::lround(h * scale));
  CGContextRef ctx = CGBitmapContextCreate(nullptr, pw, ph, 8, 0, SRGB(),
                                           kCGImageAlphaPremultipliedLast);
  if (!ctx) {
    return nullptr;
  }
  CGContextScaleCTM(ctx, scale, scale);
  const Style st = s.style;
  if (st == Style::kNoise || st == Style::kBlobs) {
    // Smooth fields: sampled every 4 pt, upsampled with interpolation.
    constexpr CGFloat kStep = 4;
    CGImageRef field = nullptr;
    if (st == Style::kNoise) {
      // Layered noise: broad soft clouds plus a finer ridged layer.
      field = FieldImage(w, h, kStep, [&](float x, float y, float* a) {
        const float clouds = Smooth(-0.2f, 0.55f, Fbm(s.seed, x / 330.0f + 3.1f, y / 330.0f + 7.9f, 5));
        const float ridge = 1 - std::fabs(Fbm(s.seed + 9u, x / 120.0f + 1.7f, y / 120.0f + 2.9f, 3));
        const float r6 = ridge * ridge * ridge * ridge * ridge * ridge;
        *a = 0.5f * clouds + 0.38f * r6 * (0.4f + 0.6f * clouds);
        return ColourAt(s, x, y);
      });
    } else {
      // Blobs: soft organic shapes, one per 300 pt world cell (most cells),
      // each in one of the colour points.
      constexpr float kCell = 300;
      field = FieldImage(w, h, kStep, [&](float x, float y, float* a) {
        const int cx = static_cast<int>(std::floor(x / kCell));
        const int cy = static_cast<int>(std::floor(y / kCell));
        const float warp = 1 + 0.28f * Perlin(s.seed + 3u, x / 150.0f + 0.5f, y / 150.0f + 0.5f);
        float field_sum = 0;
        Rgb c;
        for (int dy = -1; dy <= 1; ++dy) {
          for (int dx = -1; dx <= 1; ++dx) {
            Pcg32 r(Hash2(s.seed ^ 0xB10Bu, cx + dx, cy + dy));
            if (r.unit() > 0.78f) {
              continue;
            }
            const float bx = (cx + dx + r.range(0.15f, 0.85f)) * kCell;
            const float by = (cy + dy + r.range(0.15f, 0.85f)) * kCell;
            const float rad = r.range(80, 175);
            const int idx = static_cast<int>(r.next() % static_cast<uint32_t>(s.n));
            const float d = std::hypot(x - bx, y - by) * warp / rad;
            const float v = std::exp(-1.6f * d * d);
            field_sum += v;
            c.r += s.ink[idx].r * v;
            c.g += s.ink[idx].g * v;
            c.b += s.ink[idx].b * v;
          }
        }
        if (field_sum <= 1e-5f) {
          *a = 0;
          return s.ink[0];
        }
        c.r /= field_sum;
        c.g /= field_sum;
        c.b /= field_sum;
        *a = 0.62f * Smooth(0.38f, 0.62f, field_sum) + 0.1f * std::min(1.0f, field_sum);
        return c;
      });
    }
    DrawField(ctx, field, w, h, kStep);
    if (field) {
      CGImageRelease(field);
    }
  } else {
    // Line / shape styles: a full-resolution gray mask, filled with the
    // colour field through it.
    Mask mask(pw, ph, scale);
    if (!mask.ctx) {
      CGContextRelease(ctx);
      return nullptr;
    }
    float floor_alpha = 1;  // Colour field alpha modulation (lattices).
    if (st == Style::kGrain) {
      // Per device pixel (world pixel from the top-left).
      CGContextFlush(mask.ctx);
      uint8_t* data = static_cast<uint8_t*>(CGBitmapContextGetData(mask.ctx));
      const size_t stride = CGBitmapContextGetBytesPerRow(mask.ctx);
      for (size_t y = 0; y < ph; ++y) {
        uint8_t* row = data + y * stride;
        const uint32_t rowHash = Mix(s.seed ^ Mix(static_cast<uint32_t>(y) + 0x632BE5ABU));
        for (size_t x = 0; x < pw; ++x) {
          row[x] = static_cast<uint8_t>(
              Mix(rowHash ^ (static_cast<uint32_t>(x) * 0x9E3779B1U)) & 0xff);
        }
      }
    } else if (st == Style::kTopography) {
      DrawTopography(s, static_cast<uint8_t*>(CGBitmapContextGetData(mask.ctx)),
                     CGBitmapContextGetBytesPerRow(mask.ctx), pw, ph, w, h, scale);
    } else if (st == Style::kWaves) {
      DrawWaves(s, mask.ctx, w, h);
    } else if (st == Style::kStars) {
      DrawStars(s, mask.ctx, w, h);
    } else if (IsLattice(st)) {
      DrawLattice(s, mask.ctx, w, h, scale);
      floor_alpha = 0.3f;
    }
    CGImageRef maskImage = mask.image();
    constexpr CGFloat kStep = 8;
    CGImageRef field = FieldImage(w, h, kStep, [&](float x, float y, float* a) {
      if (floor_alpha < 1) {
        *a = floor_alpha + (1 - floor_alpha) *
                               Smooth(-0.35f, 0.45f, Fbm(s.seed + 7u, x / 380.0f + 9.2f,
                                                         y / 380.0f + 4.4f, 3));
      }
      return ColourAt(s, x, y);
    });
    if (maskImage) {
      CGContextSaveGState(ctx);
      CGContextClipToMask(ctx, CGRectMake(0, 0, w, h), maskImage);
      DrawField(ctx, field, w, h, kStep);
      CGContextRestoreGState(ctx);
      CGImageRelease(maskImage);
    }
    if (field) {
      CGImageRelease(field);
    }
  }
  CGImageRef image = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return image;
}

// ---------------------------------------------------------------------------
// Cache (main thread).

constexpr size_t kCacheCostLimit = 192u * 1024 * 1024;

NSUInteger g_hits = 0, g_misses = 0, g_renders = 0;
double g_last_ms = 0;
size_t g_cacheCost = 0;

}  // namespace

@interface XNPatternCacheEntry : NSObject
@property(nonatomic, copy) NSString* specKey;
@property(nonatomic, strong) id image;  // CGImageRef.
@property(nonatomic) CGSize size;
@property(nonatomic) CGFloat scale;
@property(nonatomic) size_t cost;
@end

@implementation XNPatternCacheEntry
@end

namespace {

NSMutableArray<XNPatternCacheEntry*>* Cache() {
  static NSMutableArray<XNPatternCacheEntry*>* cache = [NSMutableArray array];
  return cache;
}

NSMutableDictionary<NSString*, NSMutableArray*>* InFlight() {
  static NSMutableDictionary<NSString*, NSMutableArray*>* inflight =
      [NSMutableDictionary dictionary];
  return inflight;
}

dispatch_queue_t RenderQueue() {
  static dispatch_queue_t q = dispatch_queue_create(
      "xenon.space-pattern-render",
      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                              QOS_CLASS_USER_INITIATED, 0));
  return q;
}

// Oldest first. Touch only on a real hit, not a temporary placeholder.
void Touch(XNPatternCacheEntry* entry) {
  NSMutableArray* cache = Cache();
  if (entry != cache.lastObject) {
    [cache removeObjectIdenticalTo:entry];
    [cache addObject:entry];
  }
}

void Insert(NSString* specKey, CGImageRef image, CGSize size, CGFloat scale) {
  NSMutableArray<XNPatternCacheEntry*>* cache = Cache();
  for (XNPatternCacheEntry* e in cache) {
    if ([e.specKey isEqualToString:specKey] && CGSizeEqualToSize(e.size, size) &&
        e.scale == scale) {
      Touch(e);
      return;
    }
  }
  XNPatternCacheEntry* e = [[XNPatternCacheEntry alloc] init];
  e.specKey = specKey;
  e.image = (__bridge id)image;
  e.size = size;
  e.scale = scale;
  e.cost = CGImageGetBytesPerRow(image) * CGImageGetHeight(image);
  [cache addObject:e];
  g_cacheCost += e.cost;
  while (g_cacheCost > kCacheCostLimit && cache.count > 1) {
    g_cacheCost -= cache.firstObject.cost;
    [cache removeObjectAtIndex:0];
  }
}

}  // namespace

@implementation XNSpaceGenerator

+ (BOOL)styleHasLegacyTile:(NSString*)style {
  return [XNSpacePattern isValidPatternID:style] &&
         ![style isEqualToString:XNPatternNone] &&
         ![style isEqualToString:XNPatternNoise] &&
         ![style isEqualToString:XNPatternBlobs];
}

+ (BOOL)usesGeneratorForStyle:(NSString*)style seed:(uint32_t)seed {
  if (![XNSpacePattern isValidPatternID:style ?: @""] ||
      [style isEqualToString:XNPatternNone]) {
    return NO;
  }
  return seed != 0 || ![self styleHasLegacyTile:style];
}

+ (uint32_t)effectiveSeed:(uint32_t)seed {
  return seed ? seed : kXNDefaultPatternSeed;
}

+ (uint32_t)newSeed {
  return arc4random_uniform(0x7ffffffe) + 1;
}

+ (CGSize)bucketSizeForSize:(CGSize)size {
  auto up = [](CGFloat v) {
    return std::max<CGFloat>(1, std::ceil(v / kXNPatternSizeBucket)) * kXNPatternSizeBucket;
  };
  return CGSizeMake(up(size.width), up(size.height));
}

+ (NSString*)specKeyForStyle:(NSString*)style
                        seed:(uint32_t)seed
                      points:(NSArray<NSColor*>*)points
                        dark:(BOOL)dark {
  NSMutableArray* hex = [NSMutableArray array];
  for (NSColor* p in points) {
    [hex addObject:XNHexStringForColor(p)];
  }
  return [NSString stringWithFormat:@"%@#%u|%@|%d", style, [self effectiveSeed:seed],
                                    [hex componentsJoinedByString:@","], (int)dark];
}

+ (CGImageRef)createImageForStyle:(NSString*)style
                             seed:(uint32_t)seed
                           points:(NSArray<NSColor*>*)points
                             dark:(BOOL)dark
                             size:(CGSize)size
                            scale:(CGFloat)scale {
  Spec s = MakeSpec(style, seed, points ?: @[], dark);
  return Render(s, size.width, size.height, scale);
}

+ (CGImageRef)cachedImageForSpecKey:(NSString*)specKey
                           covering:(CGSize)size
                              scale:(CGFloat)scale
                          imageSize:(CGSize*)outSize {
  XNPatternCacheEntry* best = nil;
  for (XNPatternCacheEntry* e in Cache()) {
    if (![e.specKey isEqualToString:specKey] || e.scale != scale ||
        e.size.width + 0.5 < size.width || e.size.height + 0.5 < size.height) {
      continue;
    }
    if (!best || e.size.width * e.size.height < best.size.width * best.size.height) {
      best = e;
    }
  }
  if (!best) {
    ++g_misses;
    return nil;
  }
  ++g_hits;
  Touch(best);
  if (outSize) {
    *outSize = best.size;
  }
  return (__bridge CGImageRef)best.image;
}

+ (CGImageRef)anyCachedImageForSpecKey:(NSString*)specKey
                             imageSize:(CGSize*)outSize
                                 scale:(CGFloat*)outScale {
  XNPatternCacheEntry* best = nil;
  for (XNPatternCacheEntry* e in Cache()) {
    if ([e.specKey isEqualToString:specKey] &&
        (!best || e.size.width * e.size.height > best.size.width * best.size.height)) {
      best = e;
    }
  }
  if (!best) {
    return nil;
  }
  if (outSize) {
    *outSize = best.size;
  }
  if (outScale) {
    *outScale = best.scale;
  }
  return (__bridge CGImageRef)best.image;
}

+ (void)requestImageForStyle:(NSString*)style
                        seed:(uint32_t)seed
                      points:(NSArray<NSColor*>*)points
                        dark:(BOOL)dark
                        size:(CGSize)size
                       scale:(CGFloat)scale
                  completion:(void (^)(CGImageRef, CGSize, CGFloat))completion {
  const CGSize bucket = [self bucketSizeForSize:size];
  NSString* specKey = [self specKeyForStyle:style seed:seed points:points dark:dark];
  NSString* full = [NSString stringWithFormat:@"%@|%gx%g@%g", specKey, bucket.width,
                                              bucket.height, scale];
  NSMutableDictionary<NSString*, NSMutableArray*>* inflight = InFlight();
  if (NSMutableArray* waiting = inflight[full]) {
    [waiting addObject:[completion copy]];
    return;
  }
  inflight[full] = [NSMutableArray arrayWithObject:[completion copy]];
  Spec spec = MakeSpec(style, seed, points ?: @[], dark);
  dispatch_async(RenderQueue(), ^{
    const CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    CGImageRef image = Render(spec, bucket.width, bucket.height, scale);
    const double ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
    id held = (__bridge_transfer id)image;
    // A run-loop block in common modes (not the main dispatch queue): it also
    // runs inside nested run loops (tests, menus, live resize).
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
      g_last_ms = ms;
      ++g_renders;
      CGImageRef img = (__bridge CGImageRef)held;
      if (img) {
        Insert(specKey, img, bucket, scale);
      }
      NSArray* blocks = InFlight()[full];
      [InFlight() removeObjectForKey:full];
      for (void (^b)(CGImageRef, CGSize, CGFloat) in blocks) {
        b(img, bucket, scale);
      }
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
  });
}

+ (NSUInteger)cacheHits {
  return g_hits;
}

+ (NSUInteger)cacheMisses {
  return g_misses;
}

+ (NSUInteger)renderCount {
  return g_renders;
}

+ (NSUInteger)pendingRenders {
  return InFlight().count;
}

+ (double)lastRenderMilliseconds {
  return g_last_ms;
}

+ (void)resetCacheForTesting {
  [Cache() removeAllObjects];
  g_cacheCost = 0;
  g_hits = g_misses = 0;
}

+ (BOOL)waitForRendersWithTimeout:(NSTimeInterval)timeout {
  NSDate* end = [NSDate dateWithTimeIntervalSinceNow:timeout];
  while (InFlight().count && end.timeIntervalSinceNow > 0) {
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode
                           beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  return InFlight().count == 0;
}

@end
