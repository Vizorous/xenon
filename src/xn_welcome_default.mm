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

@implementation XNWelcomeDefaultPicker {
  NSView* _intro;
  NSView* _choices;
  CAGradientLayer* _light;
  XNWelcomeNavigationButton* _back;
  XNWelcomeNavigationButton* _favorite;
  XNWelcomeNavigationButton* _later;
}

- (instancetype)initWithFrame:(NSRect)frame {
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
  Centered(_intro, @"Am I your favorite?", heading, 1, 270, 68);
  Centered(_intro, @"Make Xenon your default browser.", [NSFont systemFontOfSize:17], 0.76, 236, 24);

  _choices = [[NSView alloc] initWithFrame:self.bounds];
  _choices.wantsLayer = YES;
  [self addSubview:_choices];
  _favorite = [[XNWelcomeNavigationButton alloc] initWithTitle:@"You are my favorite" style:XNWelcomeButtonStart];
  _favorite.target = self;
  _favorite.action = @selector(choose:);
  _later = [[XNWelcomeNavigationButton alloc] initWithTitle:@"I'm juggling a few right now" style:XNWelcomeButtonLink];
  _later.target = self;
  _later.action = @selector(choose:);
  // One centred row: the answer we hope for, then the polite way out.
  const CGFloat gap = 14;
  const CGFloat row = NSWidth(_favorite.frame) + gap + NSWidth(_later.frame);
  const CGFloat y = 150;
  [_favorite setFrameOrigin:NSMakePoint((NSWidth(frame) - row) / 2, y)];
  [_later setFrameOrigin:NSMakePoint(NSMaxX(_favorite.frame) + gap,
                                     NSMidY(_favorite.frame) - NSHeight(_later.frame) / 2)];
  [_choices addSubview:_favorite];
  [_choices addSubview:_later];

  _back.nextKeyView = _favorite;
  _favorite.nextKeyView = _later;
  _later.nextKeyView = _back;
  self.nextKeyView = _favorite;
  return self;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)back:(id)sender { self.onBack(); }

- (void)choose:(XNWelcomeAction*)sender {
  self.onChoose(sender == _favorite);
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
  [_favorite accessibilityPerformPress];
}
@end
