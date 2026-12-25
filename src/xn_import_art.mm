// Copyright 2026 The Xenon Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_import_art.h"

#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"

NSArray<NSString*>* XNImportBrowserNames(void) {
  return @[
    @"Arc", @"Dia", @"Chrome", @"Brave", @"Edge", @"Opera", @"Opera GX", @"Vivaldi", @"Chromium", @"Helium",
    @"Firefox", @"Zen", @"Safari"
  ];
}

NSImage* XNImportBrowserLogo(NSString* name) {
  if (![XNImportBrowserNames() containsObject:name]) return nil;
  NSString* file = [name isEqualToString:@"Opera GX"] ? @"opera" : name.lowercaseString;
  NSString* path = XNWelcomeResourcePath(file, @"png", @"BrowserIcons");
  NSImage* image = path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
  image.size = NSMakeSize(64, 64);
  return image;
}

@implementation XNImportButton
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)accessibilityPerformPress {
  if (!self.enabled) return NO;
  [self performClick:nil];
  return YES;
}
- (void)drawRect:(NSRect)dirty {
  NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
  NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2];
  NSColor* accent = _accentForTesting ?: XNTheme.accent;
  NSColor* fill = _primary ? accent : [XNTheme textWithAlpha:0.08];
  if (self.isHighlighted)
    fill = [fill blendedColorWithFraction:0.2 ofColor:NSColor.blackColor] ?: fill;
  [fill setFill];
  [path fill];
  NSColor* ink = _primary ? XNInkOnColor(accent) : XNTheme.primaryText;
  NSDictionary* attrs = @{
    NSFontAttributeName : [XNTheme fontOfSize:13 weight:NSFontWeightMedium],
    NSForegroundColorAttributeName : ink
  };
  NSSize size = [self.title sizeWithAttributes:attrs];
  [self.title drawAtPoint:NSMakePoint(NSMidX(self.bounds) - size.width / 2, NSMidY(self.bounds) - size.height / 2)
           withAttributes:attrs];
  if (!self.enabled) {
    [[NSColor.windowBackgroundColor colorWithAlphaComponent:0.55] setFill];
    [path fill];
  }
}
@end
