// Xenon's Space colour controls, copied unchanged from
// build/src/chrome/browser/ui/cocoa/xenon/xn_dialogs.h (colour disc, scheme
// selector, preset carousel) so the welcome lab uses the real pickers.
// Keep in sync by re-copying; do not fork the behaviour here.
#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// xn_views.h / xn_space_pattern.h helpers the controls use.
void XNSRGBToOKLab(double r, double g, double b, double* lab);
void XNOKLabToSRGB(double L, double a, double b, double* rgb);
double XNGamutLimit(double L, double a, double b, double upper);
void XNGradientStops(NSColor* primary, NSColor* first, NSColor* last, CGFloat plateauStart,
                     NSArray<NSColor*>* _Nullable* _Nonnull colors,
                     NSArray<NSNumber*>* _Nullable* _Nonnull locations);
NSColor* XNDefaultSpaceColor(void);

// xn_views.h
// Circular 32pt borderless icon button with a hover fill. Mirrors the round
// glyph buttons in the toolbar bubble.
@interface XNIconButton : NSButton
+ (instancetype)buttonWithSymbol:(NSString*)symbol
                       pointSize:(CGFloat)pointSize
                           alpha:(CGFloat)alpha
                          target:(nullable id)target
                          action:(nullable SEL)action;
+ (instancetype)buttonWithImage:(NSImage*)image
                         target:(nullable id)target
                         action:(nullable SEL)action;
// Tint for enabled / disabled states.
@property(nonatomic, strong) NSColor* enabledTint;
@property(nonatomic, strong) NSColor* disabledTint;
@property(nonatomic) CGFloat diameter;  // Default 32.
// Hover/press background: 0 = circle, >0 = continuous-corner squircle radius.
@property(nonatomic) CGFloat squircleRadius;
// >0: the button (and its hover/press pill) is this tall instead of
// |diameter|; the width stays |diameter|.
@property(nonatomic) CGFloat pillHeight;
- (void)setSymbol:(NSString*)symbol pointSize:(CGFloat)pointSize;
@end


// OKLCH colour wheel: angle = hue, radius = chroma (centre grey, rim 0.33),
// drawn at the active point's lightness with out-of-gamut chroma clamped to
// sRGB. A lightness slider sits below the wheel. Up to 3 draggable knobs, one
// active; colours are emitted as sRGB NSColors.
typedef NS_ENUM(NSInteger, XNColorScheme) {
  XNColorSchemeMonochromatic = 0,       // 1 colour
  XNColorSchemeComplementary,           // primary, +180
  XNColorSchemeSplitComplementary,      // primary, +180 -/+ spread (150 / 210)
  XNColorSchemeAnalogous,               // primary, +spread, -spread (30)
  XNColorSchemeTriadic,                 // primary, +120, +240
  XNColorSchemeCustom,                  // free points (none of the above)
};

@interface XNColorDiscView : NSView
// Hue offsets (radians) from the primary for |scheme|; |spread| in degrees is
// used by Split-Complementary and Analogous.
// Presets: dictionaries with name, scheme (XNColorScheme) and lightness. Colours
// are Monochromatic (hue in degrees, chroma, spread). Gradients are the 12 web
// gradients: Custom scheme with "points" (chroma, hue degrees; primary first).
// Every point of a preset shares its lightness.
+ (NSArray<NSDictionary*>*)gradientPresets;  // 12
+ (NSArray<NSDictionary*>*)colorPresets;     // 40
// The row shown: 10 vivid colours, the 12 gradients, the other 30 colours.
+ (NSArray<NSDictionary*>*)orderedPresets;     // 52
+ (NSArray<NSColor*>*)colorsForPreset:(NSDictionary*)preset;
// Applies scheme, primary and lightness; the knobs glide and onChange fires.
- (void)applyPreset:(NSDictionary*)preset;
+ (NSArray<NSNumber*>*)hueOffsetsForScheme:(XNColorScheme)scheme spread:(CGFloat)spread;
// Point 0 is the primary. Setting a scheme rebuilds the other points from the
// primary's hue/chroma and the shared lightness, and notifies. |points| set
// from outside derive the scheme (Custom when none fits).
@property(nonatomic) XNColorScheme scheme;
@property(nonatomic, readonly) CGFloat schemeSpread;  // Degrees.
// Preferred view height (wheel + slider) for any width of ~268.
+ (CGFloat)preferredHeight;
// Colour at a point of the unit wheel (-1...1 each axis, +y up) at |lightness|.
+ (NSColor*)colorForLightness:(CGFloat)lightness unitPoint:(NSPoint)p;
// Unit-wheel point (hue, chroma) of a colour; lightness is not part of it.
+ (NSPoint)unitPointForColor:(NSColor*)color;
// OKLab/OKLCH helpers (hue in radians). The colour is gamut-clamped sRGB.
+ (NSColor*)colorWithOKLCHLightness:(CGFloat)L chroma:(CGFloat)C hue:(CGFloat)h;
+ (void)getOKLCHForColor:(NSColor*)color
               lightness:(CGFloat*)L
                  chroma:(CGFloat*)C
                     hue:(CGFloat*)h;
@property(nonatomic, copy) NSArray<NSColor*>* points;  // 1...3
@property(nonatomic) NSInteger activeIndex;
// Called on every change from the user (drag or programmatic hook).
@property(nonatomic, copy, nullable) void (^onChange)(void);
// Moves the active puck to |p| on the unit disc (clamped) and notifies.
- (void)moveActivePuckToUnitPoint:(NSPoint)p;
// Colour of the cached bitmap at |p| on the unit disc, for tests.
- (NSColor*)renderedColorAtUnitPoint:(NSPoint)p;
// Lightness (0...1) of the active point; setting it notifies.
@property(nonatomic, readonly) CGFloat activeLightness;
- (void)setActiveLightness:(CGFloat)lightness;
@property(nonatomic, readonly) NSView* lightnessSlider;
// Centre of puck |index| in the view's coordinates.
- (NSPoint)centerOfPuckAtIndex:(NSInteger)index;
@end

// Icon-only radio group for the colour scheme: a rounded track, 5 template-icon
// buttons and a pill that glides to the selected one (no glide with Reduce
// Motion). -1 selects none (a Custom colour set).
@interface XNSchemeSelector : NSControl
@property(nonatomic) NSInteger selectedSegment;
@property(nonatomic, readonly) NSInteger segmentCount;
// The Space colour the pill takes (nil: neutral).
@property(nonatomic, strong, nullable) NSColor* tintColor;
- (NSImage*)imageForSegment:(NSInteger)i;
- (NSString*)labelForSegment:(NSInteger)i;  // Always empty: icons only.
- (NSString*)toolTipForSegment:(NSInteger)i;
@end

// One row holding every preset swatch (gradient chips or single-colour
// dots) with hover, press and selection states and one accessibility radio
// button per swatch. XNSwatchCarousel shows it a page at a time.
// Items: the colours of a preset, primary first. Gradient chips draw a true
// 45 degree top-left to bottom-right blend in equal bands: colour 2, the
// primary, colour 3 (two colours: the secondary at both ends).
@interface XNSwatchGridView : NSView
@property(nonatomic, copy) NSArray<NSArray<NSColor*>*>* items;
@property(nonatomic, copy) NSArray<NSString*>* names;
@property(nonatomic) NSInteger selectedIndex;  // -1: none.
@property(nonatomic, readonly) NSInteger itemCount;
- (NSRect)rectForIndex:(NSInteger)i;  // A swatch's unscaled frame in the strip.
@property(nonatomic, copy, nullable) void (^onPick)(NSInteger index);
- (void)pickItemAtIndex:(NSInteger)index;
@end

// A paged one-row carousel of swatches with previous / next chevron buttons
// (disabled at the ends). The page slides (no slide with Reduce Motion);
// a horizontal trackpad swipe pages too.
@interface XNSwatchCarousel : NSView
- (instancetype)initWithGrid:(XNSwatchGridView*)grid
                     perPage:(NSInteger)perPage
                        noun:(NSString*)noun
                       width:(CGFloat)width;
@property(nonatomic, readonly) XNSwatchGridView* grid;
@property(nonatomic) NSInteger page;
@property(nonatomic, readonly) NSInteger pageCount;
@property(nonatomic, readonly) NSInteger itemsPerPage;
@property(nonatomic, readonly) CGFloat pageWidth;  // Strip offset per page.
@property(nonatomic, readonly) NSButton* previousButton;
@property(nonatomic, readonly) NSButton* nextButton;
- (void)setPage:(NSInteger)page animated:(BOOL)animated;
- (void)showSelectedPage;
@end


NS_ASSUME_NONNULL_END
