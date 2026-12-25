// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import <objc/runtime.h>
#include <cmath>
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

NSColor* XNRGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
  return [NSColor colorWithSRGBRed:r / 255.0
                             green:g / 255.0
                              blue:b / 255.0
                             alpha:a];
}

NSColor* XNHex(uint32_t hex, CGFloat alpha) {
  return XNRGBA((hex >> 16) & 0xff, (hex >> 8) & 0xff, hex & 0xff, alpha);
}

BOOL XNIsDarkAppearance(NSAppearance* appearance) {
  NSAppearance* a = appearance ?: NSAppearance.currentDrawingAppearance;
  NSAppearanceName match = [a bestMatchFromAppearancesWithNames:@[
    NSAppearanceNameAqua, NSAppearanceNameDarkAqua
  ]];
  return [match isEqualToString:NSAppearanceNameDarkAqua];
}

NSColor* XNDefaultCaretColor(void) {
  if (@available(macOS 14.0, *)) return NSColor.textInsertionPointColor;
  return NSColor.controlAccentColor;
}

NSColor* XNInkOnColor(NSColor* fill) {
  NSColor* c = [fill colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  if (!c) {
    return NSColor.whiteColor;
  }
  auto linear = [](CGFloat v) { return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4); };
  const CGFloat luminance = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) +
                            0.0722 * linear(c.blueComponent);
  return 1.05 / (luminance + 0.05) >= 2.7 ? NSColor.whiteColor : XNHex(0x1d1d1f, 1);
}

NSColor* XNDynamicColor(NSColor* light, NSColor* dark) {
  return [NSColor colorWithName:nil
                dynamicProvider:^NSColor*(NSAppearance* appearance) {
                  return XNIsDarkAppearance(appearance) ? dark : light;
                }];
}

static NSColor* Ink(CGFloat a) {
  return XNDynamicColor(XNRGBA(29, 29, 31, a), XNRGBA(255, 255, 255, a));
}

@implementation XNTheme

+ (NSColor*)primaryText {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNHex(0x1d1d1f, 1), NSColor.whiteColor);
  });
  return color;
}
+ (NSColor*)secondaryText {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNHex(0x6e6e73, 1), XNHex(0x98989d, 1));
  });
  return color;
}
// Interned per alpha: callers compare colors with -isEqual: (dynamic colors
// are only equal to themselves) to skip redundant AppKit updates.
+ (NSColor*)textWithAlpha:(CGFloat)alpha {
  static NSMutableDictionary<NSNumber*, NSColor*>* cache;
  if (!cache) {
    cache = [NSMutableDictionary dictionary];
  }
  NSNumber* key = @(alpha);
  NSColor* color = cache[key];
  if (!color) {
    color = Ink(alpha);
    cache[key] = color;
  }
  return color;
}

+ (NSColor*)windowBase {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    // Roughly the old behind-window blur (UnderWindowBackground) over a
    // neutral desktop, so windowTint on top lands where it did.
    color = XNDynamicColor(XNRGBA(226, 226, 232, 1), XNRGBA(24, 24, 27, 1));
  });
  return color;
}

+ (NSColor*)windowTint {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(242, 242, 247, 0.5), XNRGBA(28, 28, 30, 0.55));
  });
  return color;
}
+ (NSColor*)sidebarHairline {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = Ink(0.1);
  });
  return color;
}
+ (NSColor*)toolbarSeparator {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(0, 0, 0, 0.12), XNRGBA(255, 255, 255, 0.12));
  });
  return color;
}
+ (NSColor*)tabActiveFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.51),
                        XNRGBA(255, 255, 255, 0.096));
  });
  return color;
}
+ (NSColor*)tabActiveShadow {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(0, 0, 0, 0.08), XNRGBA(0, 0, 0, 0.3));
  });
  return color;
}
+ (NSColor*)selectionGlassTint {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.21),
                        XNRGBA(255, 255, 255, 0.06));
  });
  return color;
}
+ (NSColor*)tabHoverFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.30),
                        XNRGBA(255, 255, 255, 0.05));
  });
  return color;
}
+ (NSColor*)pinnedTileFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.36),
                        XNRGBA(255, 255, 255, 0.048));
  });
  return color;
}
// Unselected favorite tile at rest (macOS < 26 fallback): much subtler than
// the selected fill.
+ (NSColor*)pinnedTileRestFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.22),
                        XNRGBA(255, 255, 255, 0.035));
  });
  return color;
}
+ (NSColor*)pinnedTileHoverFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.85),
                        XNRGBA(255, 255, 255, 0.14));
  });
  return color;
}
+ (NSColor*)omniboxFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(255, 255, 255, 0.18),
                        XNRGBA(255, 255, 255, 0.05));
  });
  return color;
}
+ (NSColor*)iconHoverFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(0, 0, 0, 0.06), XNRGBA(255, 255, 255, 0.1));
  });
  return color;
}
+ (NSColor*)webContentsShadow {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(0, 0, 0, 0.1), XNRGBA(0, 0, 0, 0.5));
  });
  return color;
}
+ (NSColor*)spaceDotActive {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = Ink(1);
  });
  return color;
}
+ (NSColor*)spaceDotInactive {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = Ink(0.35);
  });
  return color;
}
+ (NSColor*)privateWindowTint {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNRGBA(30, 22, 48, 0.82);
  });
  return color;
}
+ (NSColor*)privateGlassTint {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNRGBA(96, 70, 170, 0.22);
  });
  return color;
}

+ (NSColor*)accent {
  // The user's System Settings accent, so Xenon matches the rest of macOS.
  // AppKit has been seen to hand back nil here (a crash in a drawRect that put
  // it in an attributes dictionary), so fall back to the system blue.
  return NSColor.controlAccentColor ?: NSColor.systemBlueColor;
}
+ (NSColor*)inkOnAccent {
  return XNInkOnColor(XNTheme.accent);
}
+ (NSColor*)destructive {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNHex(0xff3b30, 1);
  });
  return color;
}
+ (NSColor*)fieldFill {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(NSColor.whiteColor, XNRGBA(255, 255, 255, 0.08));
  });
  return color;
}
+ (NSColor*)fieldBorder {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNRGBA(0, 0, 0, 0.12), XNRGBA(255, 255, 255, 0.16));
  });
  return color;
}
+ (NSColor*)fieldPlaceholder {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNHex(0x8e8e93, 1), XNRGBA(255, 255, 255, 0.4));
  });
  return color;
}
+ (NSColor*)galleryBackground {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNHex(0xf5f5f7, 1), XNHex(0x1c1c1e, 1));
  });
  return color;
}

+ (NSFont*)fontOfSize:(CGFloat)size weight:(NSFontWeight)weight {
  return [NSFont systemFontOfSize:size weight:weight];
}

+ (NSImage*)symbol:(NSString*)name
         pointSize:(CGFloat)pointSize
            weight:(NSFontWeight)weight {
  NSImage* image = [NSImage imageWithSystemSymbolName:name
                             accessibilityDescription:name];
  if (!image) {
    return nil;
  }
  NSImageSymbolConfiguration* config =
      [NSImageSymbolConfiguration configurationWithPointSize:pointSize
                                                      weight:weight];
  return [image imageWithSymbolConfiguration:config];
}

static BOOL gSymbolPlaceholders = NO;
+ (BOOL)symbolPlaceholders {
  return gSymbolPlaceholders;
}
+ (void)setSymbolPlaceholders:(BOOL)v {
  gSymbolPlaceholders = v;
}

// Placeholders are cached per (kind, size, appearance): a row update must not
// allocate an image (each drawingHandler image keeps its own bitmap cache).
static NSMutableDictionary<NSString*, NSImage*>* PlaceholderCache() {
  static NSMutableDictionary* cache = [NSMutableDictionary dictionary];
  return cache;
}
static NSUInteger gPlaceholderBuilds = 0;
static char kPlaceholderInfoKey;

+ (NSUInteger)placeholderBuildCount {
  return gPlaceholderBuilds;
}

+ (NSImage*)cachedGlyphPlaceholder:(NSString*)symbol
                              size:(CGFloat)size
                        appearance:(NSAppearance*)appearance
                       glyphScale:(CGFloat)scale
                            weight:(NSFontWeight)weight {
  NSString* key = [NSString stringWithFormat:@"%@|%g|%d", symbol, size,
                                             XNIsDarkAppearance(appearance)];
  NSImage* cached = PlaceholderCache()[key];
  if (cached) {
    return cached;
  }
  gPlaceholderBuilds++;
  NSImage* glyph = [self symbol:symbol pointSize:size * scale weight:weight];
  // Resolved now, under the appearance this cache entry is for: the drawing
  // handler runs later and may run under another appearance, which made the
  // globe white on pale light-mode rows when the app appearance was
  // overridden.
  __block NSColor* tint = NSColor.secondaryLabelColor;
  [(appearance ?: NSApp.effectiveAppearance) performAsCurrentDrawingAppearance:^{
    tint = [NSColor.secondaryLabelColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
               ?: NSColor.secondaryLabelColor;
  }];
  NSImage* image = [NSImage
       imageWithSize:NSMakeSize(size, size)
             flipped:NO
      drawingHandler:^BOOL(NSRect rect) {
        if (!glyph) {
          return YES;
        }
        NSSize gs = glyph.size;
        NSRect r = NSMakeRect(NSMidX(rect) - gs.width / 2,
                              NSMidY(rect) - gs.height / 2, gs.width, gs.height);
        [glyph drawInRect:r];
        [tint set];
        NSRectFillUsingOperation(r, NSCompositingOperationSourceIn);
        return YES;
      }];
  [image setTemplate:NO];
  objc_setAssociatedObject(image, &kPlaceholderInfoKey,
                           @{@"symbol" : symbol, @"size" : @(size), @"scale" : @(scale),
                             @"weight" : @(weight)},
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  PlaceholderCache()[key] = image;
  return image;
}

+ (NSImage*)placeholderRefreshed:(NSImage*)image appearance:(NSAppearance*)appearance {
  NSDictionary* info = image ? objc_getAssociatedObject(image, &kPlaceholderInfoKey) : nil;
  if (!info) {
    return image;
  }
  return [self cachedGlyphPlaceholder:info[@"symbol"]
                                 size:[info[@"size"] doubleValue]
                           appearance:appearance
                           glyphScale:[info[@"scale"] doubleValue]
                               weight:[info[@"weight"] doubleValue]];
}

+ (NSImage*)globePlaceholderWithSize:(CGFloat)size {
  return [self globePlaceholderWithSize:size appearance:NSApp.effectiveAppearance];
}

+ (NSImage*)globePlaceholderWithSize:(CGFloat)size
                          appearance:(NSAppearance*)appearance {
  return [self cachedGlyphPlaceholder:@"globe"
                                 size:size
                           appearance:appearance
                           glyphScale:0.92
                               weight:NSFontWeightRegular];
}

+ (NSImage*)puzzlePlaceholderWithSize:(CGFloat)size {
  return [self cachedGlyphPlaceholder:@"puzzlepiece.extension"
                                 size:size
                           appearance:NSApp.effectiveAppearance
                           glyphScale:0.85
                               weight:NSFontWeightRegular];
}

+ (NSImage*)swatchWithColor:(NSColor*)color
                       size:(CGFloat)size
               cornerRadius:(CGFloat)radius {
  NSImage* image =
      [NSImage imageWithSize:NSMakeSize(size, size)
                     flipped:NO
              drawingHandler:^BOOL(NSRect rect) {
                [color setFill];
                [[NSBezierPath bezierPathWithRoundedRect:rect
                                                 xRadius:radius
                                                 yRadius:radius] fill];
                return YES;
              }];
  [image setTemplate:NO];
  return image;
}

@end

NSTextField* XNLabel(NSString* text, NSFont* font, NSColor* color) {
  NSTextField* label = [NSTextField labelWithString:text];
  label.font = font;
  label.textColor = color;
  label.lineBreakMode = NSLineBreakByTruncatingTail;
  label.translatesAutoresizingMaskIntoConstraints = NO;
  return label;
}

#pragma mark - Foreground appearance

@interface XNForegroundHolder : NSObject
@property(nonatomic, strong, nullable) NSAppearance* appearance;
@end
@implementation XNForegroundHolder
@end

static const void* kForegroundHolderKey = &kForegroundHolderKey;

static XNForegroundHolder* ForegroundHolderOf(NSView* view) {
  for (NSView* v = view; v; v = v.superview) {
    XNForegroundHolder* holder = objc_getAssociatedObject(v, kForegroundHolderKey);
    if (holder) {
      return holder;
    }
  }
  return nil;
}

static BOOL SameAppearance(NSAppearance* a, NSAppearance* b) {
  return a == b || [a.name isEqual:b.name];
}

static void ApplyForeground(NSView* view, NSAppearance* fg) {
  if ([view respondsToSelector:@selector(xn_followsSystemForeground)] &&
      [(id<XNForegroundView>)view xn_followsSystemForeground]) {
    fg = nil;
  }
  BOOL leaf = [view isKindOfClass:NSTextField.class] ||
              [view isKindOfClass:NSImageView.class] ||
              ([view respondsToSelector:@selector(xn_isForegroundLeaf)] &&
               [(id<XNForegroundView>)view xn_isForegroundLeaf]);
  if (leaf && !SameAppearance(view.appearance, fg)) {
    view.appearance = fg;
  }
  if ([view respondsToSelector:@selector(xn_foregroundDidChange)]) {
    [(id<XNForegroundView>)view xn_foregroundDidChange];
  }
  for (NSView* sub in view.subviews) {
    if (!objc_getAssociatedObject(sub, kForegroundHolderKey)) {
      ApplyForeground(sub, fg);
    }
  }
}

@implementation NSView (XNForeground)

- (NSAppearance*)xn_foregroundAppearance {
  return ForegroundHolderOf(self).appearance;
}

- (NSAppearance*)xn_foregroundDrawingAppearance {
  for (NSView* v = self; v; v = v.superview) {
    if ([v respondsToSelector:@selector(xn_followsSystemForeground)] &&
        [(id<XNForegroundView>)v xn_followsSystemForeground]) {
      return self.xn_systemDrawingAppearance;
    }
    XNForegroundHolder* holder = objc_getAssociatedObject(v, kForegroundHolderKey);
    if (holder) {
      return holder.appearance ?: self.xn_systemDrawingAppearance;
    }
  }
  return self.effectiveAppearance;
}

- (NSAppearance*)xn_systemDrawingAppearance {
  return self.window.effectiveAppearance ?: NSApp.effectiveAppearance;
}

- (void)xn_setForegroundRoot:(NSAppearance*)appearance {
  XNForegroundHolder* holder = objc_getAssociatedObject(self, kForegroundHolderKey);
  if (!holder) {
    holder = [[XNForegroundHolder alloc] init];
    objc_setAssociatedObject(self, kForegroundHolderKey, holder,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  holder.appearance = appearance;
  ApplyForeground(self, appearance);
}

- (void)xn_updateForegroundRoot:(NSAppearance*)appearance {
  XNForegroundHolder* holder = objc_getAssociatedObject(self, kForegroundHolderKey);
  if (!holder || !SameAppearance(holder.appearance, appearance)) {
    [self xn_setForegroundRoot:appearance];
  }
}

- (void)xn_syncForeground {
  // Without a root every view already has the system appearance. A root on the
  // system's still applies: a reused row may carry another Space's colours.
  XNForegroundHolder* holder = ForegroundHolderOf(self);
  if (!holder) {
    return;
  }
  NSAppearance* fg = holder.appearance;
  for (NSView* v = self.superview; v; v = v.superview) {
    if ([v respondsToSelector:@selector(xn_followsSystemForeground)] &&
        [(id<XNForegroundView>)v xn_followsSystemForeground]) {
      fg = nil;
      break;
    }
  }
  ApplyForeground(self, fg);
}

@end

