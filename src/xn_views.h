// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Small building-block views shared by every Xenon surface.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_VIEWS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_VIEWS_H_

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
// UI timers must also run during tracking and live resize. A run loop retains
// its timers, so stop repeating when the view or controller goes away.
template <typename Owner>
NSTimer* XNCommonTimer(Owner* _Nonnull owner, NSTimeInterval interval, BOOL repeats,
                       void (^tick)(Owner* _Nonnull, NSTimer*)) {
  __weak id weak = owner;
  NSTimer* timer = [NSTimer timerWithTimeInterval:interval repeats:repeats block:^(NSTimer* t) {
    Owner* live = weak;
    if (live) tick(live, t);
    else [t invalidate];
  }];
  [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
  return timer;
}
#endif

// Shadow on a dedicated layer outside a rounded glass surface.
void XNLayoutOuterShadow(CALayer* shadow, CGRect bounds, CGFloat pad, CGFloat corner,
                         CGFloat blur, CGSize offset, NSColor* color);

// Opacity of the resting (unselected) glass behind favorite tiles.
static const CGFloat kXNRestGlassAlpha = 0.3;

// Flipped, layer-backed rectangle. Colors may be dynamic; they are resolved
// in -updateLayer, which AppKit re-runs on every appearance change.
typedef NS_ENUM(NSInteger, XNPressStyle) {
  XNPressStyleGrow,    // Eases out to kXNPressedScale, springs back.
  XNPressStyleShrink,  // Eases to kXNPressedShrinkScale, springs back.
};

@interface XNBoxView : NSView
@property(nonatomic, strong, nullable) NSColor* fillColor;
// Drawn aspect-fit over the fill (e.g. a real favicon).
@property(nonatomic, strong, nullable) NSImage* contentsImage;
@property(nonatomic, strong, nullable) NSColor* borderColor;
@property(nonatomic) CGFloat borderWidth;
@property(nonatomic) CGFloat cornerRadius;
// Which corners |cornerRadius| rounds. The layer's geometry is flipped like
// the view (MaxY = bottom edge). Default: all four.
@property(nonatomic) CACornerMask maskedCorners;
// When YES the corner radius tracks min(width, height) / 2.
@property(nonatomic) BOOL capsule;
@property(nonatomic) BOOL clipsContent;
@property(nonatomic, strong, nullable) NSColor* shadowColor;
@property(nonatomic) CGFloat shadowRadius;
@property(nonatomic) CGFloat shadowOffsetY;  // Positive = down.
// Lets a click on empty box area drag the window.
@property(nonatomic) BOOL draggable;
// Optional click handler (fires on mouseUp inside).
@property(nonatomic, copy, nullable) void (^onClick)(NSEvent* event);
// Button-press feedback for clickable boxes: grows to kXNPressedScale on
// mouse-down (ease-out), settles back on mouse-up or when the drag leaves the box.
@property(nonatomic) BOOL pressEffect;
// Grow (default, 1.06x) or shrink (0.97x "button click") press.
@property(nonatomic) XNPressStyle pressStyle;
// Ends the current click without firing |onClick|: the press springs back
// and the coming mouse-up is ignored (a drag took the gesture over).
- (void)cancelMouseTracking;
// Back to a neutral interaction state without animating or calling back:
// not hovered, not pressed (scale and glass bloom dropped). For views reused
// by a table (`-prepareForReuse`).
- (void)resetInteractionState;
// Subclass hook, called in the same CATransaction as the press animation.
- (void)pressShownDidChange:(BOOL)shown;
// View scaled by the press effect; nil = the box itself.
@property(nonatomic, weak, nullable) NSView* pressScaleView;
// Hover tracking. |hoverFillColor| replaces fillColor while hovered.
@property(nonatomic, strong, nullable) NSColor* hoverFillColor;
@property(nonatomic, readonly) BOOL hovered;
// Recomputes |hovered| of |root| and all descendant XNBoxViews from the
// current pointer location. Call after content moves under a stationary
// pointer (scrolling).
+ (void)refreshHoverInViewTree:(NSView*)root;
// Test-only: when not NAN, hover uses this window-coordinate point instead
// of the real cursor (and the window need not be key on screen).
@property(class, nonatomic) NSPoint testPointerLocationInWindow;
@property(nonatomic, copy, nullable) void (^onHoverChanged)(BOOL hovered);
@end

// Soft colour pools over the plain backdrop (no space background), where the
// sidebar and the strip sit: something for their Liquid Glass to blur and
// refract, like a wallpaper behind a Finder sidebar. Light pastels or deep
// tones per appearance; never takes clicks. Also behind the Settings window's
// glass card.
@interface XNBackdropWashView : NSView
@end

// Flipped plain container (scroll view documents, overlays).
@interface XNFlippedView : NSView
@end

// Liquid Glass surface. Uses NSGlassEffectView on macOS 26+, and falls back
// to an NSVisualEffectView popover material on older systems.
@interface XNGlassView : NSView
@property(nonatomic) CGFloat cornerRadius;
@property(nonatomic, strong, nullable) NSColor* tintColor;
// Content hosted on the glass. Sized to fill the glass. Always a sibling
// above every glass / blur view (never inside the glass), so the glass never
// dims, tints or blurs the text and icons: glass is background only.
@property(nonatomic, strong, nullable) NSView* contentView;
// When YES the glass never receives mouse events (decorative highlight).
@property(nonatomic) BOOL passthrough;
// The NSGlassEffectView (macOS 26+) or fallback NSVisualEffectView.
@property(nonatomic, readonly) NSView* effectView;
// YES: Clear glass style instead of Regular (ignored once |strength| is set).
@property(nonatomic) BOOL glassStyleClear;
// 0...1, Clear (0) to Regular (1) glass (default 0.5). The first assignment
// switches to two stacked glass views (Clear below, Regular above with
// alpha = strength) and hosts |contentView| as a sibling above both, so the
// content stays opaque. No effect below macOS 26.
@property(nonatomic) CGFloat strength;
// 0...1 backdrop blur (default 0): a within-window NSVisualEffectView at
// alpha = blur blurs whatever is behind the glass (page, space background),
// clipped to |cornerRadius|. It sits under the glass views; |contentView|
// stays sharp above. At 0 the blur view is removed.
@property(nonatomic) CGFloat blur;
// The backdrop blur view while |blur| > 0, else nil (tests).
@property(nonatomic, readonly, nullable) NSView* blurView;
// Moves tint, strength and blur to the new values over |duration| seconds by
// interpolating all three every frame (tint in sRGB RGBA), so a space switch
// blends continuously and never snaps at the end. The final values are set
// exactly (a dynamic tint stays dynamic). |duration| <= 0: immediate. A new
// call restarts from the values currently shown.
- (void)animateTintColor:(nullable NSColor*)tint
                strength:(CGFloat)strength
                    blur:(CGFloat)blur
                duration:(NSTimeInterval)duration;
// YES while an animateTintColor: transition is running.
@property(nonatomic, readonly) BOOL tintAnimating;
// The Space's colours laid out as its background shows them (flat, diagonal
// gradient or blended blobs), drawn over the glass at |alpha|, aligned with
// |layoutTintReference| (the real background view, window-sized) so the
// tint continues the colours behind the glass instead of one flat average.
// No points or alpha 0: nothing shows.
@property(nonatomic, weak, nullable) NSView* layoutTintReference;
- (void)setLayoutTintPoints:(nullable NSArray<NSColor*>*)points
                      alpha:(CGFloat)alpha
                   animated:(BOOL)animated;
// Live blend of the layout tint between two Spaces (swipe / slide), by
// |progress| 0..1, like the flat tint and the background: same structure
// interpolates the colours in place, else |to| fades in over |from|.
- (void)blendLayoutTintFromPoints:(nullable NSArray<NSColor*>*)fromPoints
                            alpha:(CGFloat)fromAlpha
                         toPoints:(nullable NSArray<NSColor*>*)toPoints
                            alpha:(CGFloat)toAlpha
                         progress:(CGFloat)progress;
// Ends a blend: the overlay shows its own points again (call before
// -setLayoutTintPoints:alpha:animated: lands on the real values).
- (void)endLayoutTintBlend;
// The overlay's view (tests), nil until a tint was set.
@property(nonatomic, readonly, nullable) NSView* layoutTintView;
@end

// lerp(a, b, t) in sRGB RGBA, resolved under |appearance| (dynamic colours
// are fine). A nil colour is the other one at alpha 0 (no hue shift); both
// nil gives nil.
NSColor* _Nullable XNLerpColor(NSColor* _Nullable a, NSColor* _Nullable b,
                               CGFloat t, NSAppearance* appearance);

// Gives a SHOWN NSPopover the shared Xenon material, the command bar's plain
// default glass: laid under the content in place of the system popover glass
// (hidden), rounded like it. Safe to call again; no effect when the popover is not shown.
void XNApplyCommandBarMaterialToPopover(NSPopover* popover);

// YES when real Liquid Glass (NSGlassEffectView) is available (macOS 26+).
BOOL XNLiquidGlassAvailable(void);

// A box whose selected state is drawn as real Liquid Glass: an XNGlassView
// with the box's corner radius sits behind the content. Below macOS 26 the
// caller falls back to a flat fill (see |usesGlassSelection|).
@interface XNSelectableBoxView : XNBoxView
@property(nonatomic) BOOL selected;
// Glass tint while selected. Dynamic colors are fine.
@property(nonatomic, strong, nullable) NSColor* selectedTint;
@property(class, readonly) BOOL usesGlassSelection;
// YES: the selection / press glass uses the Clear style (set before first
// use).
@property(nonatomic) BOOL glassStyleClear;
// YES: a dimmer Clear glass is always shown behind the content as the
// resting background (tiles); selection / press glass blooms above it.
@property(nonatomic) BOOL restingGlass;
// The resting glass view (nil before |restingGlass| is set, or below macOS
// 26). Drawn at |kXNRestGlassAlpha|, far fainter than selected / hover.
@property(nonatomic, readonly, nullable) NSView* restingGlassView;
// The glass highlight behind the content; nil until first needed, hidden
// when not selected (or pressed). Always nil below macOS 26.
@property(nonatomic, readonly, nullable) NSView* selectionView;
// Fades the (already selected) highlight in over 0.2s; setSelected: alone
// fades only when toggled on a live view.
- (void)fadeInSelection;
// Sets |selected| and its glass / fill state at once, with no fade, whether
// or not the view is in a window (reused table rows).
- (void)setSelectedImmediately:(BOOL)selected;
// Glass blooms in with the press (same transaction, duration and curve as
// the scale); a cancelled press fades it out again unless selected.
@property(nonatomic) BOOL glassOnPress;
@end

// Single-line label that clips instead of truncating with "…". When the text
// overflows, the last |fadeLength| points fade to transparent through a
// gradient mask. Re-evaluated on resize and on text / font changes.
@interface XNFadingLabel : NSView
- (instancetype)initWithText:(NSString*)text
                        font:(NSFont*)font
                       color:(NSColor*)color;
@property(nonatomic, copy) NSString* stringValue;
@property(nonatomic, strong) NSFont* font;
@property(nonatomic, strong) NSColor* textColor;
@property(nonatomic) CGFloat fadeLength;  // Default 24.
@property(nonatomic, readonly) BOOL fading;  // Whether the mask is active.
@end

// Single-line text field that never wraps: long text scrolls horizontally
// and fades out over |fadeLength| points at the edge it continues past (the
// trailing edge, and the leading one while scrolled). Re-evaluated on text,
// selection, scroll and size changes, while editing and at rest.
@interface XNEdgeFadeTextField : NSTextField
@property(nonatomic) CGFloat fadeLength;  // Default 28.
@property(nonatomic, readonly) BOOL fadesLeadingEdge;
@property(nonatomic, readonly) BOOL fadesTrailingEdge;
- (void)updateEdgeFade;
// Insertion point colour while editing (nil: the system's). Applied to the
// shared field editor on focus and restored when editing ends.
@property(nonatomic, strong, nullable) NSColor* caretColor;
- (void)applyCaretColor;
@end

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

// Thin page-load progress line with a glowing comet head, drawn on the seam
// along the bottom edge of the toolbar strip, inside it (a subview of the
// strip; never over the page). Transparent to events and clipped to its own
// bounds. The view is |kXNLoadingBarHeight| tall; the line is flush with its
// bottom edge and the glow is clipped to the strip.
extern const CGFloat kXNLoadingBarHeight;   // 10
extern const CGFloat kXNLoadingBarLineHeight;  // 1.5
extern const NSTimeInterval kXNLoadingBarFadeDuration;  // 0.3

@interface XNLoadingBarView : NSView
// Shows |loading| / |progress| (0...1) of the thing identified by |key| (the
// tab). A different key snaps to its state (no animation, switching tabs);
// the same key animates: progress glides, loading -> not loading runs the
// head to the end, then fades out.
- (void)showLoading:(BOOL)loading progress:(double)progress forKey:(nullable id)key;
// Advances the animation by |dt| seconds (a 60Hz timer calls it while active;
// tests call it directly).
- (void)stepBy:(NSTimeInterval)dt;
// Visible: loading, running to the end, or fading.
@property(nonatomic, readonly) BOOL active;
// The current Space's first colour; nil = the default accent (purple). The
// line, head and glow use it, nudged in lightness when it is too close to
// the strip background in the current appearance (see -renderedColor).
@property(nonatomic, strong, nullable) NSColor* barColor;
// The colour actually drawn for the current appearance.
@property(nonatomic, readonly) NSColor* renderedColor;
@property(nonatomic, readonly) double displayedProgress;
@property(nonatomic, readonly) double targetProgress;
// Opacity 0...1 (fades from 1 over |kXNLoadingBarFadeDuration| after the end).
@property(nonatomic, readonly) CGFloat fadeAlpha;
// Finished and running to the end / fading.
@property(nonatomic, readonly, getter=isFinishing) BOOL finishing;
// The line and the head, in the view's coordinates.
@property(nonatomic, readonly) NSRect lineRect;
@property(nonatomic, readonly) NSPoint headCenter;
// Stops the timer (tests drive stepBy: themselves).
@property(nonatomic) BOOL manualStepping;
// Hides the bar regardless of state (page fullscreen).
@property(nonatomic) BOOL suppressed;
@end

// Press scale shared by every pressable item.
static const CGFloat kXNPressedScale = 1.06;
static const CGFloat kXNPressedShrinkScale = 0.97;
// Press feedback about the view's centre. YES: eases out to kXNPressedScale (0.15s).
// NO: settles to 1 (smooth CASpringAnimation <=0.35s). Key "xn.press".
void XNSetPressed(NSView* view, BOOL pressed, XNPressStyle style);
// Duration of the press ease (scale and glass bloom share it and the curve).
CFTimeInterval XNPressDuration(XNPressStyle style);

// Shorthand for activating constraints.
void XNActivate(NSArray<NSLayoutConstraint*>* constraints);
// Pins all edges and returns the bottom constraint for adjustable overhangs.
NSLayoutConstraint* XNPinEdges(NSView* view, NSView* container, NSEdgeInsets insets);
// Fixed-size constraint helpers.
void XNSetSize(NSView* view, CGFloat width, CGFloat height);
// Setters that touch AppKit only when the value differs. A model change
// re-applies the same tooltip / visibility / constant on every refresh and each
// call would invalidate display or layout.
void XNSetToolTipIfChanged(NSView* view, NSString* _Nullable tip);
void XNSetHiddenIfChanged(NSView* view, BOOL hidden);
void XNSetConstantIfChanged(NSLayoutConstraint* constraint, CGFloat constant);
// The small grey text colour of popovers and bubbles: exactly the command
// bar's "Search or enter address" placeholder colour (text at 38%), dynamic for
// light / dark.
NSColor* XNSecondaryTextColor(void);

// Popup text: pure black (light) / white (dark) at |alpha|, in place of the
// system greys, which are hard to read on the popups' glass.
NSColor* XNPopupInkColor(CGFloat alpha);
NSColor* XNPopupSecondaryTextColor(void);  // 0.8: subtitles, secondary labels, glyphs.
NSColor* XNPopupTertiaryTextColor(void);   // 0.65: hints, placeholders, footers.

// The backdrop behind every in-window popup: dark appearance darkens (black
// 35%), light appearance lightens (white 35%).
NSColor* XNPopupScrimColor(void);

// Full-size scrim for a popup that is not already inside a full-size view of
// its own. It never takes clicks: the popup's own outside-click handling
// stays in charge. Fades in and out in 0.15s; resolves its colour against the
// window's (system) appearance.
@interface XNPopupScrimView : NSView
// Adds a scrim over |host|, below |sibling| (a subview of |host|) or above
// everything when nil, and fades it in.
+ (XNPopupScrimView*)showInHost:(NSView*)host belowView:(nullable NSView*)sibling;
// Fades in (0.15s); also called by the helper above.
- (void)fadeIn;
// Fades out (0.15s) and removes it. A nil scrim is fine.
+ (void)hide:(nullable XNPopupScrimView*)scrim;
@end

// OKLab shared by gradients, the colour disc and Space appearance. Inputs
// and outputs are encoded sRGB. Gamut fitting preserves hue and lightness.
void XNSRGBToOKLab(double r, double g, double b, double* lab);
void XNOKLabToSRGB(double L, double a, double b, double* rgb);
double XNGamutLimit(double L, double a, double b, double upper);

// Smooth 3-colour diagonal stops: |first| -> |primary| over [0, plateauStart],
// the primary alone over the middle, |primary| -> |last| over the last
// [1 - plateauStart, 1]. Each transition is interpolated in OKLab with a
// smoothstep ease over 10 steps, so there are no visible bands.
void XNGradientStops(NSColor* primary, NSColor* first, NSColor* last, CGFloat plateauStart,
                     NSArray<NSColor*>* _Nullable* _Nonnull colors,
                     NSArray<NSNumber*>* _Nullable* _Nonnull locations);

// A flexible spacer for stack views.
NSView* XNFlexibleSpacer(void);
// 1pt wide / tall rule using XNTheme.toolbarSeparator.
XNBoxView* XNVerticalRule(CGFloat height, NSColor* color);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_VIEWS_H_
