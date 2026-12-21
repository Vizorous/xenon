// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Per-space window background: a flat colour, a 2-point diagonal gradient or a
// 3-point mesh-like blend, with an optional pattern on top. The pattern is one
// non-repeating image per Space generated from the Space's seed
// (xn_space_generator.h); Spaces saved before I9 (seed 0) keep their old
// tileable pattern drawn natively with CoreGraphics. No assets.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_PATTERN_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_PATTERN_H_

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Pattern ids.
extern NSString* const XNPatternNone;
extern NSString* const XNPatternGrain;
extern NSString* const XNPatternNoise;  // Generated only (I9).
extern NSString* const XNPatternDots;
extern NSString* const XNPatternGrid;
extern NSString* const XNPatternLines;
extern NSString* const XNPatternWaves;
extern NSString* const XNPatternTopography;
extern NSString* const XNPatternBlobs;  // Generated only (I9).
extern NSString* const XNPatternHexagons;
extern NSString* const XNPatternChecker;
extern NSString* const XNPatternZigzag;
extern NSString* const XNPatternPlus;
extern NSString* const XNPatternStars;

// Returns nil for a stale selection. Preserve legacy tiles until the user
// chooses a different non-empty pattern.
NSString* _Nullable XNSelectPattern(NSInteger index, NSString* current,
                                   uint32_t* seed, CGFloat* opacity);

@interface XNSpacePattern : NSObject
// All ids, "none" first.
+ (NSArray<NSString*>*)allPatternIDs;
+ (BOOL)isValidPatternID:(NSString*)patternID;
+ (NSString*)displayNameForPattern:(NSString*)patternID;
// Preview of |patternID| over a neutral tile, |size| in points: the
// generated style (fixed seed), what a pick or a Shuffle shows.
+ (NSImage*)thumbnailForPattern:(NSString*)patternID size:(NSSize)size;
// Legacy tile size in points (0 for none and generated-only styles).
+ (CGSize)tileSizeForPattern:(NSString*)patternID;
// Tile image (cached per id / ink / scale) for tests and thumbnails.
+ (nullable CGImageRef)tileImageForPattern:(NSString*)patternID
                                       ink:(NSColor*)ink
                                     scale:(CGFloat)scale;
@end

// Colour / hex helpers (sRGB "#RRGGBB").
NSString* XNHexStringForColor(NSColor* color);
NSColor* _Nullable XNColorFromHexString(NSString* hex);
// The default Space colour: the logo tile blue #213A69, OKLCH L 0.3545, chroma
// 0.0876, hue 261.84 degrees. New Spaces and the first Space of a fresh
// profile store it; the picker shows it as is. Backgrounds adapt it to the
// appearance (dark: as picked; light: lightened, see kMixLight).
NSColor* XNDefaultSpaceColor(void);
// Spaces saved with the old default (periwinkle #8AADF2) load as the new
// default; any other hex is returned unchanged.
NSString* XNMigratedSpaceHex(NSString* hex);

// Fills its bounds with the space background and keeps it in sync with the
// appearance. Wide-open: put it behind the chrome.
// The cross-fade: layer animation key and duration (tests).
extern NSString* const kXNSpaceCrossfadeKey;
static const NSTimeInterval kXNSpaceCrossfadeDuration = 0.25;

@interface XNSpaceBackgroundView : NSView
// 0 points: hidden. 1: flat. 2: linear diagonal gradient. 3: three radial
// blobs blended. More than 3 are ignored.
@property(nonatomic, copy) NSArray<NSColor*>* points;
@property(nonatomic, copy) NSString* patternID;
// 0...1: pattern strength.
@property(nonatomic) CGFloat patternOpacity;
// The Space's pattern seed (0 = legacy tile for styles that had one).
@property(nonatomic, readonly) uint32_t patternSeed;
// 0...1: Liquid Glass strength, shapes -glassTintColor. Default 0.5.
@property(nonatomic) CGFloat glassLevel;
// 0...1 (default 1): multiplies the pattern layers' strength; the swipe
// overlay blend uses it to fade the covered background's pattern out.
@property(nonatomic) CGFloat patternFade;
// Re-applies everything; the change animates (0.25s) when |animated|, there
// was a background before, and Reduce Motion is off: same colour structure
// interpolates the colours and cross-fades the patterns (old out, new in);
// another structure cross-fades the renders; a background appearing or going
// away fades in / out (patterned <-> plain never cuts). The first set never
// animates.
- (void)setPoints:(NSArray<NSColor*>*)points
        patternID:(NSString*)patternID
   patternOpacity:(CGFloat)opacity
         animated:(BOOL)animated;
// Same with the Space's seed (the call above keeps seed 0). A generated
// pattern renders off the main thread at the view's size bucket (cached);
// until it is ready the previous image stays (same style) or nothing shows,
// then it fades in. Resizing crops / reveals the cached image (top-left
// anchored) and only re-renders, debounced, when it no longer covers.
- (void)setPoints:(NSArray<NSColor*>*)points
        patternID:(NSString*)patternID
   patternOpacity:(CGFloat)opacity
             seed:(uint32_t)seed
         animated:(BOOL)animated;
// Space-swipe blend: shows lerp(from, to, progress) in place, no animation
// (the caller drives |progress| 0...1 every frame): colours lerp, patterns
// of the same id lerp their strength, different patterns cross-fade (old
// strength * (1 - progress) out, new * progress in). Only when both specs have
// the colour structure currently built (same point count, a background shown,
// |fromPattern| is the pattern shown); returns NO and changes nothing
// otherwise. progress 0 shows |from| exactly. The next setPoints: re-applies
// the real values.
- (BOOL)blendFromPoints:(NSArray<NSColor*>*)fromPoints
              patternID:(NSString*)fromPattern
                opacity:(CGFloat)fromOpacity
               toPoints:(NSArray<NSColor*>*)toPoints
              patternID:(NSString*)toPattern
                opacity:(CGFloat)toOpacity
               progress:(CGFloat)progress;
// Same with seeds: a pattern is identified by (id, seed); two different ones
// cross-fade.
- (BOOL)blendFromPoints:(NSArray<NSColor*>*)fromPoints
              patternID:(NSString*)fromPattern
                opacity:(CGFloat)fromOpacity
                   seed:(uint32_t)fromSeed
               toPoints:(NSArray<NSColor*>*)toPoints
              patternID:(NSString*)toPattern
                opacity:(CGFloat)toOpacity
                   seed:(uint32_t)toSeed
               progress:(CGFloat)progress;
// The glass tint for |points| at |level| (what -glassTintColor returns for a
// view showing them), without needing a view.
// Alpha of the layout tint over the glass (the Space's colours as the
// background lays them out): what the flat tint lacks to reach the strength
// seen at 90 % glass, none at Clear. Add to the flat tint of the same level.
+ (CGFloat)layoutTintAlphaForGlassLevel:(CGFloat)level;
+ (nullable NSColor*)glassTintForPoints:(NSArray<NSColor*>*)points
                             glassLevel:(CGFloat)level;
// Layers, for tests.
@property(nonatomic, readonly) CALayer* colorLayer;    // Flat / gradient host.
@property(nonatomic, readonly) CALayer* patternLayer;  // Nil-contents when none.
@property(nonatomic, readonly) BOOL hasBackground;
// Tests: the visible strength of |patternID| (0...1 of the layer opacity,
// times this view's alpha and fade; 0 while hidden): what a frame sample of
// the pattern would show. Reads the presentation values, so a running
// animation counts. Sums the primary and the cross-fade pattern layer.
- (CGFloat)effectivePatternAlphaForPattern:(NSString*)patternID;
// Tests: the cross-fade partner pattern layer.
@property(nonatomic, readonly) CALayer* patternLayerB;
// Tests: YES when the primary pattern layer shows a generated image; its
// image (nil while rendering / legacy) and that image's size in points.
@property(nonatomic, readonly) BOOL patternIsGenerated;
@property(nonatomic, readonly, nullable) CGImageRef generatedPatternImage;
@property(nonatomic, readonly) CGSize generatedPatternImageSize;
// Tests: re-renders requested by resizes (after the debounce).
@property(nonatomic, readonly) NSUInteger resizeRenderCount;
// The background's average colour (washed like the background, per
// appearance), faint: lightly tints the sidebar / strip Liquid Glass while
// the space has a background. Nil without one. Same object until points
// change.
@property(nonatomic, readonly, nullable) NSColor* glassTintColor;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_PATTERN_H_
