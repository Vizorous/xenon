// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Xenon design tokens. Values come straight from the Figma file
// "Xenon Browser UI" (b5CMmMjQxkL7akpreopuc3): light + dark browser window,
// native AppKit atoms and the dialog bubble.
//
// Every color is a dynamic NSColor that resolves against the drawing
// appearance, so views pick up light/dark switches without extra plumbing.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_THEME_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_THEME_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// sRGB color from 0-255 components.
NSColor* XNRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a);
// sRGB color from 0xRRGGBB.
NSColor* XNHex(uint32_t hex, CGFloat alpha);
// Color that picks |light| or |dark| based on the current drawing appearance.
NSColor* XNDynamicColor(NSColor* light, NSColor* dark);
// Default insertion point on the current macOS release.
NSColor* XNDefaultCaretColor(void);
// YES if |appearance| (or the current drawing appearance when nil) is dark.
BOOL XNIsDarkAppearance(NSAppearance* _Nullable appearance);
// Text / glyph colour for an opaque |fill|: white where it reads (contrast 2.7
// or better, as macOS does on blue, purple, pink, red and graphite), else dark.
// A dynamic |fill| resolves in the current drawing appearance.
NSColor* XNInkOnColor(NSColor* fill);

@interface XNTheme : NSObject

// Text.
@property(class, readonly) NSColor* primaryText;     // #1d1d1f / white
@property(class, readonly) NSColor* secondaryText;   // #6e6e73 / #98989d
// Primary text color at |alpha| in both appearances (Figma uses
// rgba(29,29,31,a) in light and rgba(255,255,255,a) in dark).
+ (NSColor*)textWithAlpha:(CGFloat)alpha;

// Chrome surfaces.
@property(class, readonly) NSColor* windowTint;       // backdrop tint
// Opaque base at the bottom of the window backdrop (and the window's own
// background): the chrome glass refracts only the window's content, never
// the desktop or other apps behind the window.
@property(class, readonly) NSColor* windowBase;
@property(class, readonly) NSColor* sidebarHairline;  // tab list separator
@property(class, readonly) NSColor* toolbarSeparator; // 1x18 dividers
@property(class, readonly) NSColor* tabActiveFill;
@property(class, readonly) NSColor* tabActiveShadow;
// Tint of the Liquid Glass behind selected tabs / tiles / space emojis.
@property(class, readonly) NSColor* selectionGlassTint;
@property(class, readonly) NSColor* tabHoverFill;
@property(class, readonly) NSColor* pinnedTileFill;
// Unselected favorite tile at rest (no-glass fallback): far subtler.
@property(class, readonly) NSColor* pinnedTileRestFill;
@property(class, readonly) NSColor* pinnedTileHoverFill;
@property(class, readonly) NSColor* omniboxFill;
@property(class, readonly) NSColor* iconHoverFill;
@property(class, readonly) NSColor* webContentsShadow;
@property(class, readonly) NSColor* spaceDotActive;
@property(class, readonly) NSColor* spaceDotInactive;
// Private (incognito / guest) windows: always dark, with a violet tint on
// the window backdrop and the glass surfaces.
@property(class, readonly) NSColor* privateWindowTint;
@property(class, readonly) NSColor* privateGlassTint;

// Controls.
@property(class, readonly) NSColor* accent;       // macOS accent colour
// Ink on a solid accent fill, resolved now: ask while drawing, not once.
@property(class, readonly) NSColor* inkOnAccent;
@property(class, readonly) NSColor* destructive;  // #ff3b30
@property(class, readonly) NSColor* fieldFill;
@property(class, readonly) NSColor* fieldBorder;
@property(class, readonly) NSColor* fieldPlaceholder;
@property(class, readonly) NSColor* galleryBackground;

// Fonts. Figma uses Inter as a stand-in; natively we use the system font.
+ (NSFont*)fontOfSize:(CGFloat)size weight:(NSFontWeight)weight;

// SF Symbol image at |pointSize| / |weight|, or nil if unavailable.
+ (nullable NSImage*)symbol:(NSString*)name
                  pointSize:(CGFloat)pointSize
                     weight:(NSFontWeight)weight;

// Non-template rounded-square swatch, used for placeholder favicons and
// extension icons (Figma draws these as flat colored squares).
+ (NSImage*)swatchWithColor:(NSColor*)color
                       size:(CGFloat)size
               cornerRadius:(CGFloat)radius;

// Real-browser mode (Helium): placeholder favicons are a neutral "globe"
// symbol in secondary colour instead of coloured swatches. Off in the
// standalone app (mock look).
@property(class, nonatomic) BOOL symbolPlaceholders;
// Non-template globe in secondary label colour (re-tints per appearance),
// the "no favicon" placeholder.
// Cached per size and appearance: the same object comes back for the same
// size / appearance.
+ (NSImage*)globePlaceholderWithSize:(CGFloat)size;
// |image| (a glyph placeholder) rebuilt for |appearance|; other images unchanged.
+ (NSImage*)placeholderRefreshed:(NSImage*)image appearance:(NSAppearance*)appearance;
// For the appearance a view is shown in (the app's may differ).
+ (NSImage*)globePlaceholderWithSize:(CGFloat)size
                          appearance:(NSAppearance*)appearance;
// Same idea for an extension without an icon (puzzle piece).
+ (NSImage*)puzzlePlaceholderWithSize:(CGFloat)size;
// How many placeholder images were built (tests: cache hits build none).
+ (NSUInteger)placeholderBuildCount;

@end

// Foreground appearance: only text and glyph colours follow the Space
// background's luminance (Aqua = dark ink on a light background, DarkAqua =
// light ink on a dark one, nil = the system's); surfaces, glass and
// separators keep the system appearance. The chrome root holds it
// (-xn_setForegroundRoot:); leaf text / icon views below get it as their own
// .appearance, and custom-drawn views resolve their glyph and text colours
// under -xn_foregroundDrawingAppearance while drawing fills in
// -xn_systemDrawingAppearance.
@interface NSView (XNForeground)
// The nearest ancestor-or-self root's appearance; nil without a root.
@property(nonatomic, readonly, nullable) NSAppearance* xn_foregroundAppearance;
// For drawing text and glyphs: the foreground, else the view's own.
@property(nonatomic, readonly) NSAppearance* xn_foregroundDrawingAppearance;
// For drawing fills, separators and shadows: the window's (system) one.
@property(nonatomic, readonly) NSAppearance* xn_systemDrawingAppearance;
// Makes this view the root of |appearance| and applies it to the subtree. Views
// below that are roots themselves (a Space's sidebar page) keep their own.
- (void)xn_setForegroundRoot:(nullable NSAppearance*)appearance;
// Same, but does nothing when this view is a root of |appearance| already.
- (void)xn_updateForegroundRoot:(nullable NSAppearance*)appearance;
// Applies the current foreground to this view and its subtree (a view just
// added, a row whose "follows the system" state changed).
- (void)xn_syncForeground;
@end

// Optional hooks of views in the chrome.
@protocol XNForegroundView <NSObject>
@optional
// YES: a leaf drawing glyphs / text itself (e.g. an icon button): it gets the
// foreground as its appearance; it must draw its fills in
// -xn_systemDrawingAppearance.
- (BOOL)xn_isForegroundLeaf;
// YES: this view and its subtree keep the system appearance (text over an
// opaque system fill, e.g. the active tab row).
- (BOOL)xn_followsSystemForeground;
// The foreground changed (custom-drawn views re-render).
- (void)xn_foregroundDidChange;
@end

// Convenience: non-editable, non-selectable single line label.
NSTextField* XNLabel(NSString* text, NSFont* font, NSColor* color);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_THEME_H_
