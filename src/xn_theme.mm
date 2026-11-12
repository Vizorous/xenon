// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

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
  return XNDynamicColor(XNHex(0x1d1d1f, 1), NSColor.whiteColor);
}
+ (NSColor*)secondaryText {
  return XNDynamicColor(XNHex(0x6e6e73, 1), XNHex(0x98989d, 1));
}
+ (NSColor*)textWithAlpha:(CGFloat)alpha {
  return Ink(alpha);
}

+ (NSColor*)windowTint {
  return XNDynamicColor(XNRGBA(242, 242, 247, 0.5), XNRGBA(28, 28, 30, 0.55));
}
+ (NSColor*)sidebarHairline {
  return Ink(0.1);
}
+ (NSColor*)toolbarSeparator {
  return XNDynamicColor(XNRGBA(0, 0, 0, 0.12), XNRGBA(255, 255, 255, 0.12));
}
+ (NSColor*)tabActiveFill {
  return XNDynamicColor(XNRGBA(255, 255, 255, 0.85),
                        XNRGBA(255, 255, 255, 0.16));
}
+ (NSColor*)tabActiveShadow {
  return XNDynamicColor(XNRGBA(0, 0, 0, 0.08), XNRGBA(0, 0, 0, 0.3));
}
+ (NSColor*)selectionGlassTint {
  return XNDynamicColor(XNRGBA(255, 255, 255, 0.35),
                        XNRGBA(255, 255, 255, 0.10));
}
+ (NSColor*)tabHoverFill {
  return XNDynamicColor(XNRGBA(255, 255, 255, 0.45),
                        XNRGBA(255, 255, 255, 0.08));
}
+ (NSColor*)pinnedTileFill {
  return XNDynamicColor(XNRGBA(255, 255, 255, 0.6),
                        XNRGBA(255, 255, 255, 0.08));
}
+ (NSColor*)pinnedTileHoverFill {
  return XNDynamicColor(XNRGBA(255, 255, 255, 0.85),
                        XNRGBA(255, 255, 255, 0.14));
}
+ (NSColor*)omniboxFill {
  return XNDynamicColor(XNRGBA(255, 255, 255, 0.18),
                        XNRGBA(255, 255, 255, 0.05));
}
+ (NSColor*)iconHoverFill {
  return XNDynamicColor(XNRGBA(0, 0, 0, 0.06), XNRGBA(255, 255, 255, 0.1));
}
+ (NSColor*)webContentsShadow {
  return XNDynamicColor(XNRGBA(0, 0, 0, 0.1), XNRGBA(0, 0, 0, 0.5));
}
+ (NSColor*)spaceDotActive {
  return Ink(1);
}
+ (NSColor*)spaceDotInactive {
  return Ink(0.35);
}
+ (NSColor*)privateWindowTint {
  return XNRGBA(30, 22, 48, 0.82);
}
+ (NSColor*)privateGlassTint {
  return XNRGBA(96, 70, 170, 0.22);
}

+ (NSColor*)accent {
  return XNHex(0x0a84ff, 1);
}
+ (NSColor*)destructive {
  return XNHex(0xff3b30, 1);
}
+ (NSColor*)fieldFill {
  return XNDynamicColor(NSColor.whiteColor, XNRGBA(255, 255, 255, 0.08));
}
+ (NSColor*)fieldBorder {
  return XNDynamicColor(XNRGBA(0, 0, 0, 0.12), XNRGBA(255, 255, 255, 0.16));
}
+ (NSColor*)fieldPlaceholder {
  return XNDynamicColor(XNHex(0x8e8e93, 1), XNRGBA(255, 255, 255, 0.4));
}
+ (NSColor*)galleryBackground {
  return XNDynamicColor(XNHex(0xf5f5f7, 1), XNHex(0x1c1c1e, 1));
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
        [NSColor.secondaryLabelColor set];
        NSRectFillUsingOperation(r, NSCompositingOperationSourceIn);
        return YES;
      }];
  [image setTemplate:NO];
  PlaceholderCache()[key] = image;
  return image;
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
