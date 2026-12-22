// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_default.h"

#import <QuartzCore/QuartzCore.h>

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#include "chrome/browser/ui/cocoa/xenon/xn_welcome_water.h"

namespace {

NSTextField* Centered(NSView* parent, NSString* text, NSFont* font, CGFloat alpha, CGFloat y, CGFloat height) {
  NSTextField* label = [NSTextField labelWithString:text];
  label.font = font;
  label.textColor = [NSColor colorWithWhite:1 alpha:alpha];
  label.alignment = NSTextAlignmentCenter;
  label.frame = NSMakeRect(0, y, NSWidth(parent.bounds), height);
  [parent addSubview:label];
  return label;
}

}  // namespace

@implementation XNWelcomeChoicePicker {
  NSView* _intro;
  NSView* _choices;
  NSTextField* _title;
  NSTextField* _subtitle;
  CAGradientLayer* _light;
  XNWelcomeNavigationButton* _back;
  XNWelcomeNavigationButton* _primary;
  XNWelcomeNavigationButton* _secondary;
}

- (instancetype)initWithFrame:(NSRect)frame
                        title:(NSString*)title
                     subtitle:(NSString*)subtitle
                      primary:(NSString*)primary
                    secondary:(NSString*)secondary {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  _light = [CAGradientLayer layer];
  _light.type = kCAGradientLayerRadial;
  _light.frame = self.bounds;
  _light.startPoint = CGPointMake(0.5, 0.56);
  _light.endPoint = CGPointMake(1.15, 1.25);
  _light.colors = @[(__bridge id)[NSColor colorWithWhite:1 alpha:0.07].CGColor,
                    (__bridge id)[NSColor colorWithWhite:1 alpha:0].CGColor];
  [self.layer addSublayer:_light];

  // Centred, like the opening greeting.
  _intro = [[NSView alloc] initWithFrame:self.bounds];
  _intro.wantsLayer = YES;
  [self addSubview:_intro];
  _back = [[XNWelcomeNavigationButton alloc] initWithTitle:@"←  Back" style:XNWelcomeButtonLink];
  [_back setFrameOrigin:NSMakePoint(38, NSHeight(frame) - 36 - NSHeight(_back.frame))];
  _back.accessibilityLabel = @"Back";
  _back.target = self;
  _back.action = @selector(back:);
  [_intro addSubview:_back];
  NSFont* heading = [NSFont fontWithName:@"Poppins-SemiBold" size:46] ?:
      [NSFont systemFontOfSize:46 weight:NSFontWeightSemibold];
  _title = Centered(_intro, title, heading, 1, 270, 68);
  _subtitle = Centered(_intro, subtitle, [NSFont systemFontOfSize:17], 0.76, 236, 24);

  // The answer row must not intercept clicks on Back in the intro above.
  _choices = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), 220)];
  _choices.wantsLayer = YES;
  [self addSubview:_choices];
  _primary = [[XNWelcomeNavigationButton alloc] initWithTitle:primary style:XNWelcomeButtonStart];
  _primary.target = self;
  _primary.action = @selector(choose:);
  _secondary = [[XNWelcomeNavigationButton alloc] initWithTitle:secondary style:XNWelcomeButtonLink];
  _secondary.target = self;
  _secondary.action = @selector(choose:);
  [_choices addSubview:_primary];
  [_choices addSubview:_secondary];

  [self centerButtons];
  _back.nextKeyView = _primary;
  _primary.nextKeyView = _secondary;
  _secondary.nextKeyView = _back;
  self.nextKeyView = _primary;
  return self;
}

- (void)centerButtons {
  const CGFloat gap = 14;
  const CGFloat row = NSWidth(_primary.frame) + gap + NSWidth(_secondary.frame);
  [_primary setFrameOrigin:NSMakePoint((NSWidth(self.bounds) - row) / 2, 150)];
  [_secondary setFrameOrigin:NSMakePoint(NSMaxX(_primary.frame) + gap,
                                         NSMidY(_primary.frame) - NSHeight(_secondary.frame) / 2)];
}

- (void)showImportComplete {
  _title.stringValue = @"Data imported";
  _subtitle.stringValue = @"Importing again creates additional spaces.";
  [_secondary setTitle:@"Continue"];
  [self centerButtons];
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)back:(id)sender { self.onBack(); }

- (void)choose:(XNWelcomeAction*)sender {
  self.onChoose(sender == _primary);
}

- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion {
  _light.opacity = progress;
  _intro.alphaValue = reduceMotion ? progress : xn_water::smooth(0.20, 0.78, progress);
  if (!reduceMotion) [_intro setFrameOrigin:NSMakePoint(0, -10 * (1 - _intro.alphaValue))];
  const CGFloat p = reduceMotion ? progress : xn_water::smooth(0.36, 0.9, progress);
  _choices.alphaValue = p;
  if (!reduceMotion) [_choices setFrameOrigin:NSMakePoint(0, -10 * (1 - p))];
}

- (void)previewStep:(int)step {
  [_primary accessibilityPerformPress];
}
@end
