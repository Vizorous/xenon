// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_mock_page_view.h"

#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

namespace {

NSString* const kHeliumURL = @"https://github.com/imputnet/helium";

// CSS linear-gradient(141deg, ...) expressed as an NSGradient angle in a
// flipped view: direction (sin a, -cos a) with +y pointing down.
CGFloat CSSAngleToFlipped(CGFloat css) {
  CGFloat rad = css * M_PI / 180.0;
  return atan2(-cos(rad), sin(rad)) * 180.0 / M_PI;
}

void DrawText(NSString* text, CGFloat x, CGFloat y, NSFont* font,
              NSColor* color) {
  [text drawAtPoint:NSMakePoint(x, y)
      withAttributes:@{
        NSFontAttributeName : font,
        NSForegroundColorAttributeName : color,
      }];
}

NSSize TextSize(NSString* text, NSFont* font) {
  return [text sizeWithAttributes:@{NSFontAttributeName : font}];
}

NSFont* F(CGFloat size, NSFontWeight weight) {
  return [XNTheme fontOfSize:size weight:weight];
}

NSBezierPath* TopRoundedRect(NSRect r, CGFloat radius) {
  // Flipped view: minY is the visual top.
  NSBezierPath* p = [NSBezierPath bezierPath];
  [p moveToPoint:NSMakePoint(NSMinX(r), NSMaxY(r))];
  [p lineToPoint:NSMakePoint(NSMinX(r), NSMinY(r) + radius)];
  [p appendBezierPathWithArcWithCenter:NSMakePoint(NSMinX(r) + radius,
                                                   NSMinY(r) + radius)
                                radius:radius
                            startAngle:180
                              endAngle:270];
  [p lineToPoint:NSMakePoint(NSMaxX(r) - radius, NSMinY(r))];
  [p appendBezierPathWithArcWithCenter:NSMakePoint(NSMaxX(r) - radius,
                                                   NSMinY(r) + radius)
                                radius:radius
                            startAngle:270
                              endAngle:360];
  [p lineToPoint:NSMakePoint(NSMaxX(r), NSMaxY(r))];
  [p closePath];
  return p;
}

}  // namespace

@implementation XNMockPageView {
  NSRect _downloadButtonRect;
  // What the page was last drawn for: a model change that re-assigns the
  // same tab with the same content does not redraw it.
  NSString* _shownURL;
  NSString* _shownTitle;
  NSColor* _shownColor;
}

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)isOpaque {
  return YES;
}

- (void)setTab:(XNTab*)tab {
  NSString* url = tab.url;
  NSString* title = tab.title;
  NSColor* color = tab.faviconColor;
  auto same = [](id a, id b) { return a == b || [a isEqual:b]; };
  if (tab == _tab && same(url, _shownURL) && same(title, _shownTitle) &&
      same(color, _shownColor)) {
    return;
  }
  _tab = tab;
  _shownURL = [url copy];
  _shownTitle = [title copy];
  _shownColor = color;
  self.needsDisplay = YES;
}

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  self.needsDisplay = YES;
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
  BOOL dark = XNIsDarkAppearance(self.effectiveAppearance);
  NSColor* page = dark ? XNHex(0x0d1117, 1) : NSColor.whiteColor;
  [page setFill];
  NSRectFill(self.bounds);
  _downloadButtonRect = NSZeroRect;

  if (!_tab || _tab.isNewTabPage) {
    [self drawNewTabPage:dark];
  } else if ([_tab.url isEqualToString:kHeliumURL]) {
    [self drawHeliumPage:dark];
  } else {
    [self drawGenericPage:dark];
  }
}

- (void)drawHero:(NSRect)rect colors:(NSArray<NSColor*>*)colors {
  CGFloat locations[] = {0, 0.26923, 0.53846, 0.76923};
  NSGradient* gradient =
      [[NSGradient alloc] initWithColors:colors
                             atLocations:locations
                              colorSpace:NSColorSpace.sRGBColorSpace];
  [gradient drawInRect:rect angle:CSSAngleToFlipped(141)];
}

// Pixel-faithful version of the Figma "Web contents" frame.
- (void)drawHeliumPage:(BOOL)dark {
  CGFloat W = NSWidth(self.bounds);
  [self drawHero:NSMakeRect(0, 0, W, 420)
          colors:@[
            XNHex(0xff7eb3, 1), XNHex(0x7a5cff, 1), XNHex(0x24c6dc, 1),
            XNHex(0x5bf29b, 1)
          ]];

  NSColor* white = NSColor.whiteColor;
  NSColor* white90 = [white colorWithAlphaComponent:0.9];
  DrawText(@"◆ Xenon", 40, 26, F(16, NSFontWeightBold), white);
  NSString* nav = @"Product      Download      Docs      Blog";
  NSFont* navFont = F(13, NSFontWeightMedium);
  DrawText(nav, W - 75 - TextSize(nav, navFont).width, 28, navFont, white90);

  DrawText(@"A calmer browser.", 40, 150, F(56, NSFontWeightBold), white);
  DrawText(@"Private by default. Fast. Native on macOS.", 40, 226,
           F(20, NSFontWeightRegular), white90);

  _downloadButtonRect = NSMakeRect(40, 290, 160, 44);
  [white setFill];
  [[NSBezierPath bezierPathWithRoundedRect:_downloadButtonRect
                                   xRadius:22
                                   yRadius:22] fill];
  NSFont* btnFont = F(15, NSFontWeightSemibold);
  NSSize btn = TextSize(@"Download", btnFont);
  DrawText(@"Download", NSMidX(_downloadButtonRect) - btn.width / 2,
           NSMidY(_downloadButtonRect) - btn.height / 2, btnFont,
           XNHex(0x1d1d1f, 1));

  NSColor* heading = dark ? XNHex(0xf0f6fc, 1) : XNHex(0x1f2328, 1);
  NSColor* muted = dark ? XNHex(0x9198a1, 1) : XNHex(0x59636e, 1);
  DrawText(@"Latest release", 40, 470, F(22, NSFontWeightSemibold), heading);
  DrawText(@"helium 0.21.1.1 — Chromium 148, faster tab restore, new spaces "
           @"sidebar.",
           40, 506, F(14, NSFontWeightRegular), muted);

  struct Card {
    NSString* title;
    uint32_t color;
  };
  const Card cards[] = {
      {@"Spaces", 0xffd6a5},
      {@"Native controls", 0xcaffbf},
      {@"Privacy", 0xbdb2ff},
  };
  CGFloat gap = 24;
  CGFloat cardW = floor((W - 80 - 2 * gap) / 3);
  NSColor* cardFill = dark ? XNHex(0x161b22, 1) : XNHex(0xf6f8fa, 1);
  NSColor* cardBorder = dark ? XNRGBA(255, 255, 255, 0.08)
                             : XNRGBA(0, 0, 0, 0.08);
  for (int i = 0; i < 3; ++i) {
    NSRect r = NSMakeRect(40 + i * (cardW + gap), 560, cardW, 260);
    NSBezierPath* card = [NSBezierPath bezierPathWithRoundedRect:r
                                                         xRadius:14
                                                         yRadius:14];
    [cardFill setFill];
    [card fill];
    [XNHex(cards[i].color, dark ? 0.35 : 1) setFill];
    [TopRoundedRect(NSMakeRect(NSMinX(r), NSMinY(r), cardW, 150), 14) fill];
    [cardBorder setStroke];
    NSBezierPath* border =
        [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 0.5, 0.5)
                                        xRadius:13.5
                                        yRadius:13.5];
    border.lineWidth = 1;
    [border stroke];
    DrawText(cards[i].title, NSMinX(r) + 20, 730, F(15, NSFontWeightSemibold),
             heading);
    DrawText(@"Short description of the feature goes here.", NSMinX(r) + 20,
             756, F(13, NSFontWeightRegular), muted);
  }
}

- (void)drawGenericPage:(BOOL)dark {
  CGFloat W = NSWidth(self.bounds);
  NSColor* base = [_tab.faviconColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  NSColor* deep = [base blendedColorWithFraction:0.55
                                         ofColor:XNHex(0x1d1d3f, 1)];
  NSColor* light = [base blendedColorWithFraction:0.45
                                          ofColor:NSColor.whiteColor];
  NSColor* mid = [base blendedColorWithFraction:0.2 ofColor:XNHex(0x7a5cff, 1)];
  [self drawHero:NSMakeRect(0, 0, W, 300)
          colors:@[ light, base, mid, deep ]];

  NSColor* white = NSColor.whiteColor;
  NSURL* url = [NSURL URLWithString:_tab.url];
  DrawText([@"◆ " stringByAppendingString:url.host ?: @"site"], 40, 26,
           F(16, NSFontWeightBold), white);
  DrawText(_tab.title, 40, 120, F(44, NSFontWeightBold), white);
  DrawText(_tab.url, 40, 180, F(16, NSFontWeightRegular),
           [white colorWithAlphaComponent:0.85]);

  NSColor* heading = dark ? XNHex(0xf0f6fc, 1) : XNHex(0x1f2328, 1);
  NSColor* line = dark ? XNRGBA(255, 255, 255, 0.08) : XNRGBA(0, 0, 0, 0.06);
  DrawText(@"Content", 40, 340, F(22, NSFontWeightSemibold), heading);
  [line setFill];
  CGFloat y = 384;
  const CGFloat widths[] = {0.92, 0.85, 0.6, 0.0, 0.88, 0.95, 0.7, 0.0,
                            0.9,  0.5};
  for (CGFloat w : widths) {
    if (w > 0) {
      [[NSBezierPath
          bezierPathWithRoundedRect:NSMakeRect(40, y, (W - 80) * w, 12)
                            xRadius:6
                            yRadius:6] fill];
    }
    y += w > 0 ? 24 : 20;
  }
}

- (void)drawNewTabPage:(BOOL)dark {
  NSRect b = self.bounds;
  NSFont* font = F(44, NSFontWeightBold);
  NSString* word = @"Xenon";
  NSSize s = TextSize(word, font);
  NSColor* ink = dark ? XNRGBA(255, 255, 255, 0.35) : XNRGBA(29, 29, 31, 0.3);
  CGFloat top = NSMidY(b) - s.height;
  DrawText(word, NSMidX(b) - s.width / 2, top, font, ink);
  NSFont* hintFont = F(13, NSFontWeightRegular);
  NSString* hint = @"Start typing in the address bar — ⌘L";
  NSSize hs = TextSize(hint, hintFont);
  DrawText(hint, NSMidX(b) - hs.width / 2, top + s.height + 8, hintFont,
           dark ? XNRGBA(255, 255, 255, 0.45) : XNHex(0x6e6e73, 1));
}

- (void)resetCursorRects {
  if (!NSIsEmptyRect(_downloadButtonRect)) {
    [self addCursorRect:_downloadButtonRect cursor:NSCursor.pointingHandCursor];
  }
}

- (void)mouseUp:(NSEvent*)event {
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  if (NSPointInRect(p, _downloadButtonRect) && _onNavigate) {
    _onNavigate(@"https://github.com/imputnet/helium/releases");
  }
}

@end
