// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Dialog bubbles and the native controls gallery.
//  - XNSavePasswordBubbleView: Figma 1:206 "Dialog bubble (NSGlassEffectView)"
//  - XNControlsGalleryWindowController: Figma 1:2 "Native controls (AppKit)"

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_icon_picker.h"

NS_ASSUME_NONNULL_BEGIN

// Generic glass dialog bubble: 340pt wide, r=20, 20pt padding, 14pt gap.
@interface XNDialogBubbleView : NSView
- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views;
- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views
                                width:(CGFloat)width;
@property(nonatomic, readonly) NSStackView* stack;
// Short horizontal shake, used to reject invalid input.
- (void)shake;
@end

@interface XNSavePasswordBubbleView : XNDialogBubbleView
- (instancetype)initWithUsername:(NSString*)username
                        password:(NSString*)password;
// Called with YES when saved, NO when cancelled.
@property(nonatomic, copy, nullable) void (^onFinish)(BOOL saved);
@property(nonatomic, readonly) NSView* initialFirstResponder;
@end

// Transparent overlay that hosts a bubble anchored to a view and dismisses
// on outside click or Escape.
@interface XNBubbleOverlayView : NSView
- (instancetype)initWithBubble:(NSView*)bubble;
@property(nonatomic, readonly) NSView* bubble;
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
// Positions the bubble so its top-right sits under |anchorRect| (in the
// overlay's coordinate space).
- (void)anchorBelowRect:(NSRect)anchorRect;
@end

// Rounded, translucent single-line field (no opaque dark fill): a faint
// label-colour wash with a hairline border that turns accent when editing.
@interface XNGlassTextField : NSTextField
@property(nonatomic, readonly) BOOL focused;
// Focus ring, caret and selection colour (nil: the accent / system).
@property(nonatomic, strong, nullable) NSColor* tintColor;
@end

// Icon choice button: shows the current icon (an emoji or an SF Symbol, see
// xn_space_icon.h); a click opens an NSPopover with the full emoji and
// SF Symbol picker (search, categories, skin tones). There is no free-text
// entry.
@interface XNEmojiPickerButton : NSButton
// Focus ring colour (nil: the accent).
@property(nonatomic, strong, nullable) NSColor* tintColor;
// A short curated set (the picker's suggestions).
+ (NSArray<NSString*>*)emojiChoices;
// The persisted icon string: an emoji, or "sf:<symbol name>".
@property(nonatomic, copy) NSString* emoji;
// Called after the user picks an icon.
@property(nonatomic, copy, nullable) void (^onChange)(NSString* emoji);
@property(nonatomic, readonly, nullable) NSPopover* pickerPopover;
// The popover's content (built on first use).
@property(nonatomic, readonly) XNIconPickerView* pickerView;
- (void)showPicker;
// What picking does: set |emoji|, close, notify.
- (void)selectEmoji:(NSString*)emoji;
@end

// Accessory view of the "New Space" alert: a 220pt name field and a compact
// emoji field, laid out with plain frames (a stack view without a width
// constraint collapsed the name field to ~20pt). Factored out of the modal so
// tests can check the layout and the result mapping.
@interface XNNewSpaceForm : NSView
- (instancetype)initWithDefaultEmoji:(NSString*)defaultEmoji
                   placeholderName:(NSString*)placeholder;
@property(nonatomic, readonly) NSTextField* nameField;
@property(nonatomic, readonly) XNEmojiPickerButton* emojiButton;
// Typed name, or the placeholder when empty.
@property(nonatomic, readonly) NSString* resolvedName;
// The emoji chosen in the picker (the default until one is picked).
@property(nonatomic, readonly) NSString* resolvedEmoji;
// Installs the form as |alert|'s accessory view, makes the name field the
// initial first responder and lays the alert out.
- (void)installInAlert:(NSAlert*)alert;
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
- (instancetype)initWithFrame:(NSRect)frame
                        icons:(NSArray<NSImage*>*)icons
                        names:(NSArray<NSString*>*)names
                        label:(NSString*)label;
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

// Content of the Customize Space popover: name, emoji, colour disc with up to
// 3 gradient points, pattern (style) grid, Shuffle and intensity. Background
// edits are reported live through |onBackgroundChanged|.
@interface XNCustomizeSpacePanel : NSView
- (instancetype)initWithSpace:(XNSpace*)space;
@property(nonatomic, readonly) NSTextField* nameField;
@property(nonatomic, readonly) XNEmojiPickerButton* emojiButton;
@property(nonatomic, readonly) XNColorDiscView* disc;
// The Space colour the fields and slider knobs take (nil: none chosen yet).
@property(nonatomic, readonly, nullable) NSColor* spaceTint;
@property(nonatomic, readonly) NSArray<NSButton*>* pointButtons;  // Per point.
// Icon-only scheme selector (5 segments; none selected for a Custom set).
@property(nonatomic, readonly) XNSchemeSelector* schemeControl;
// "Dark text" / "Light text" toggle right of the scheme selector (the two
// form one centred group). Shows the Space's explicit choice, else what auto
// picks for the current colours (|autoTextStyle|); a click is an override.
@property(nonatomic, readonly) XNSchemeSelector* textStyleControl;
@property(nonatomic, readonly) XNSpaceTextStyle explicitTextStyle;
@property(nonatomic, copy, nullable) XNSpaceTextStyle (^autoTextStyle)(
    NSArray<NSColor*>* points, CGFloat glassLevel);
// A click (dark / light) or a recolour (auto) changed the choice.
@property(nonatomic, copy, nullable) void (^onTextStyleChanged)(XNSpaceTextStyle style);
// Preset swatches: one carousel of 10 vivid colours, 10 gradients and 30 more colours (the one matching the
// current colours is selected).
@property(nonatomic, readonly) XNSwatchGridView* presetGrid;
@property(nonatomic, readonly) XNSwatchCarousel* presetCarousel;
@property(nonatomic, readonly) NSArray<NSButton*>* patternButtons;  // 14.
// New seed for the generated pattern (disabled for "none").
@property(nonatomic, readonly) NSSlider* intensitySlider;
@property(nonatomic, readonly) NSString* resolvedEmoji;
// Current background choice. Empty points until a colour is first touched.
@property(nonatomic, readonly) NSArray<NSColor*>* points;
@property(nonatomic, readonly) NSString* patternID;
@property(nonatomic, readonly) CGFloat patternOpacity;
// The pattern seed: the Space's, a new one after Shuffle, and a new one when
// a legacy (seed 0) Space picks another style.
@property(nonatomic, readonly) uint32_t seed;
@property(nonatomic, copy, nullable) void (^onBackgroundChanged)(
    NSArray<NSColor*>* points, NSString* patternID, CGFloat opacity, uint32_t seed);
// "Glass" slider (0...1, Clear to Regular) and "Blur" slider (0...1, panel
// backdrop blur); both reported live through |onLookChanged|.
@property(nonatomic, readonly) NSSlider* glassSlider;
@property(nonatomic, readonly) CGFloat glassLevel;
@property(nonatomic, readonly) NSSlider* blurSlider;
@property(nonatomic, readonly) CGFloat panelBlur;
@property(nonatomic, copy, nullable) void (^onLookChanged)(CGFloat glassLevel,
                                                           CGFloat panelBlur);
// Esc / Return in the name field: close the popover (edits are kept).
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
- (void)selectPatternAtIndex:(NSInteger)index;
@end

@interface XNControlsGalleryWindowController : NSWindowController
+ (instancetype)sharedController;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_
