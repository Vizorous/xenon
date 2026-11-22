// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Per-space window background: a flat colour, a 2-point diagonal gradient or a
// 3-point mesh-like blend, with an optional tileable pattern drawn natively
// with CoreGraphics on top. No assets.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_PATTERN_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_PATTERN_H_

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Pattern ids.
extern NSString* const XNPatternNone;
extern NSString* const XNPatternGrain;
extern NSString* const XNPatternDots;
extern NSString* const XNPatternGrid;
extern NSString* const XNPatternLines;
extern NSString* const XNPatternWaves;
extern NSString* const XNPatternTopography;
extern NSString* const XNPatternHexagons;
extern NSString* const XNPatternChecker;
extern NSString* const XNPatternZigzag;
extern NSString* const XNPatternPlus;
extern NSString* const XNPatternStars;

@interface XNSpacePattern : NSObject
// All ids, "none" first.
+ (NSArray<NSString*>*)allPatternIDs;
+ (BOOL)isValidPatternID:(NSString*)patternID;
+ (NSString*)displayNameForPattern:(NSString*)patternID;
// Preview of |patternID| over a neutral tile, |size| in points.
+ (NSImage*)thumbnailForPattern:(NSString*)patternID size:(NSSize)size;
// Tile size in points (0 for none).
+ (CGSize)tileSizeForPattern:(NSString*)patternID;
// Tile image (cached per id / ink / scale) for tests and thumbnails.
+ (nullable CGImageRef)tileImageForPattern:(NSString*)patternID
                                       ink:(NSColor*)ink
                                     scale:(CGFloat)scale;
@end

// Colour / hex helpers (sRGB "#RRGGBB").
NSString* XNHexStringForColor(NSColor* color);
NSColor* _Nullable XNColorFromHexString(NSString* hex);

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
// 0...1: Liquid Glass strength, shapes -glassTintColor. Default 0.5.
@property(nonatomic) CGFloat glassLevel;
// Re-applies everything; the swap cross-fades (0.25s) when |animated|, there
// was a background before, and Reduce Motion is off. The first set never
// animates.
- (void)setPoints:(NSArray<NSColor*>*)points
        patternID:(NSString*)patternID
   patternOpacity:(CGFloat)opacity
         animated:(BOOL)animated;
// Space-swipe blend: shows lerp(from, to, progress) in place, no animation
// (the caller drives |progress| 0...1 every frame). Only when both specs have
// the layer structure currently built (same point count, same pattern id, a
// background shown); returns NO and changes nothing otherwise. progress 0
// shows |from| exactly. The next setPoints: re-applies the real values.
- (BOOL)blendFromPoints:(NSArray<NSColor*>*)fromPoints
              patternID:(NSString*)fromPattern
                opacity:(CGFloat)fromOpacity
               toPoints:(NSArray<NSColor*>*)toPoints
              patternID:(NSString*)toPattern
                opacity:(CGFloat)toOpacity
               progress:(CGFloat)progress;
// The glass tint for |points| at |level| (what -glassTintColor returns for a
// view showing them), without needing a view.
+ (nullable NSColor*)glassTintForPoints:(NSArray<NSColor*>*)points
                             glassLevel:(CGFloat)level;
// Layers, for tests.
@property(nonatomic, readonly) CALayer* colorLayer;    // Flat / gradient host.
@property(nonatomic, readonly) CALayer* patternLayer;  // Nil-contents when none.
@property(nonatomic, readonly) BOOL hasBackground;
// The background's average colour (washed like the background, per
// appearance), faint: lightly tints the sidebar / strip Liquid Glass while
// the space has a background. Nil without one. Same object until points
// change.
@property(nonatomic, readonly, nullable) NSColor* glassTintColor;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_PATTERN_H_
