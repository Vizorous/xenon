// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Procedural, seeded Space backgrounds (I9). One non-repeating image per
// Space, rendered from (style, seed, colour points, appearance) instead of a
// repeating tile.
//
// Coordinates: every style is a pure function of the world point in points,
// measured from the window's TOP-LEFT corner (x right, y down), at a fixed
// feature scale that does not depend on the window size. An image of any
// size shows the top-left part of the same infinite picture, so resizing the
// window reveals or crops and never reshuffles. Pixels are rendered at
// |scale| (backing scale); the grain style is per device pixel, so it is only
// identical across sizes at the same scale.
//
// Seed: 1...0x7fffffff. Seed 0 is the "legacy" marker of Spaces saved before
// I9 (no `bg_seed`): their old tiled pattern keeps rendering through the old
// tile path, exactly as before, until the owner shuffles or picks another
// style (which assigns a seed). Styles without a legacy tile (noise, blobs)
// render seed 0 with kXNDefaultPatternSeed.
//
// Determinism: own integer hash + PCG32 generator, no rand(), no libc noise;
// the same inputs give the same bytes on every run and thread.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_GENERATOR_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_GENERATOR_H_

#import <AppKit/AppKit.h>

#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

// Seed used for seed-0 styles that never had a tile.
extern const uint32_t kXNDefaultPatternSeed;
// Size buckets (points): images are rendered for the window size rounded up
// to this, so resizing within a bucket only crops.
extern const CGFloat kXNPatternSizeBucket;

// The legacy tiles drawn in white on the current context (y up), used by the
// generator's lattice styles. Implemented in xn_space_pattern.mm.
void XNDrawPatternTileShapes(CGContextRef ctx,
                             NSString* patternID,
                             CGFloat tile,
                             CGFloat tileHeight);

@interface XNSpaceGenerator : NSObject

// YES when |style| had a repeating tile before I9 (all but noise / blobs).
+ (BOOL)styleHasLegacyTile:(NSString*)style;
// YES when (|style|, |seed|) renders through the generator (not "none" and
// not a legacy tile with seed 0).
+ (BOOL)usesGeneratorForStyle:(NSString*)style seed:(uint32_t)seed;
// The seed the generator uses for |seed| (0 -> kXNDefaultPatternSeed).
+ (uint32_t)effectiveSeed:(uint32_t)seed;
// A fresh random seed, never 0 (arc4random; the render itself is seeded).
+ (uint32_t)newSeed;
// |size| rounded up to kXNPatternSizeBucket on each axis (min one bucket).
+ (CGSize)bucketSizeForSize:(CGSize)size;
// Identity of a rendered picture without its size: style, seed, colours,
// appearance.
+ (NSString*)specKeyForStyle:(NSString*)style
                        seed:(uint32_t)seed
                      points:(NSArray<NSColor*>*)points
                        dark:(BOOL)dark;

// Renders synchronously on the calling thread (any thread). |size| in
// points, pixels = size * scale. Premultiplied sRGB RGBA, row 0 = top.
// Returns NULL for "none" / an unknown style / an empty size.
+ (nullable CGImageRef)createImageForStyle:(NSString*)style
                                      seed:(uint32_t)seed
                                    points:(NSArray<NSColor*>*)points
                                      dark:(BOOL)dark
                                      size:(CGSize)size
                                     scale:(CGFloat)scale
    CF_RETURNS_RETAINED;

// Cache (main thread). The smallest cached image of |specKey| at |scale|
// that covers |size|; counts a hit or a miss.
+ (nullable CGImageRef)cachedImageForSpecKey:(NSString*)specKey
                                    covering:(CGSize)size
                                       scale:(CGFloat)scale
                                   imageSize:(CGSize* _Nullable)outSize;
// Any cached image of |specKey| (largest), to show scaled while a new size
// renders. Does not count.
+ (nullable CGImageRef)anyCachedImageForSpecKey:(NSString*)specKey
                                      imageSize:(CGSize* _Nullable)outSize
                                          scale:(CGFloat* _Nullable)outScale;
// Renders the bucket of |size| on a background queue and caches it; the
// completion runs on the main thread (several requests for the same image
// share one render). Main thread.
+ (void)requestImageForStyle:(NSString*)style
                        seed:(uint32_t)seed
                      points:(NSArray<NSColor*>*)points
                        dark:(BOOL)dark
                        size:(CGSize)size
                       scale:(CGFloat)scale
                  completion:(void (^)(CGImageRef _Nullable image,
                                       CGSize imageSize,
                                       CGFloat scale))completion;

// Tests.
@property(class, nonatomic, readonly) NSUInteger cacheHits;
@property(class, nonatomic, readonly) NSUInteger cacheMisses;
@property(class, nonatomic, readonly) NSUInteger renderCount;
@property(class, nonatomic, readonly) NSUInteger pendingRenders;
// Milliseconds of the last background render.
@property(class, nonatomic, readonly) double lastRenderMilliseconds;
+ (void)resetCacheForTesting;
// Spins the main run loop until no render is pending (or |timeout|).
+ (BOOL)waitForRendersWithTimeout:(NSTimeInterval)timeout;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_GENERATOR_H_
