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
  CAGradientLayer* _light;
  XNWelcomeNavigationButton* _back;
  NSArray<XNWelcomeNavigationButton*>* _buttons;
}

- (instancetype)initWithFrame:(NSRect)frame
                        title:(NSString*)title
                     subtitle:(NSString*)subtitle
                      choices:(NSArray<NSString*>*)choices {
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
  const BOOL stacked = choices.count > 2;
  _intro = [[NSView alloc] initWithFrame:self.bounds];
  _intro.wantsLayer = YES;
  [self addSubview:_intro];
  _back = [[XNWelcomeNavigationButton alloc] initWithTitle:@"←  Back" style:XNWelcomeButtonLink];
  [_back setFrameOrigin:NSMakePoint(38, NSHeight(frame) - 36 - NSHeight(_back.frame))];
  _back.accessibilityLabel = @"Back";
  _back.target = self;
  _back.action = @selector(back:);
  [_intro addSubview:_back];
  // The heading shrinks until it fits the pane.
  CGFloat size = 46;
  NSFont* heading = nil;
  for (; size >= 28; size -= 2) {
    heading = [NSFont fontWithName:@"Poppins-SemiBold" size:size] ?:
        [NSFont systemFontOfSize:size weight:NSFontWeightSemibold];
    if ([title sizeWithAttributes:@{NSFontAttributeName : heading}].width <= NSWidth(frame) - 100) break;
  }
  const CGFloat top = stacked ? 340 : 270;
  Centered(_intro, title, heading, 1, top, 68);
  Centered(_intro, subtitle, [NSFont systemFontOfSize:17], 0.76, top - 34, 24);

  _choices = [[NSView alloc] initWithFrame:self.bounds];
  _choices.wantsLayer = YES;
  [self addSubview:_choices];
  NSMutableArray<XNWelcomeNavigationButton*>* buttons = [NSMutableArray array];
  for (NSString* text in choices) {
    const BOOL first = buttons.count == 0;
    XNWelcomeButtonStyle style = first ? XNWelcomeButtonStart : stacked ? XNWelcomeButtonPrimary : XNWelcomeButtonLink;
    XNWelcomeNavigationButton* button = [[XNWelcomeNavigationButton alloc] initWithTitle:text style:style];
    button.target = self;
    button.action = @selector(choose:);
    [_choices addSubview:button];
    [buttons addObject:button];
  }
  _buttons = buttons;
  if (stacked) {
    // One column, centred, the first on top.
    CGFloat y = top - 100;
    for (XNWelcomeNavigationButton* button in _buttons) {
      [button setFrameOrigin:NSMakePoint((NSWidth(frame) - NSWidth(button.frame)) / 2, y)];
      y -= NSHeight(button.frame) + 14;
    }
  } else {
    // One centred row: the answer we hope for, then the polite way out.
    const CGFloat gap = 14;
    CGFloat row = gap * (_buttons.count - 1);
    for (NSView* button in _buttons) row += NSWidth(button.frame);
    CGFloat x = (NSWidth(frame) - row) / 2;
    const CGFloat y = 150;
    for (XNWelcomeNavigationButton* button in _buttons) {
      [button setFrameOrigin:NSMakePoint(x, y + (NSHeight(_buttons[0].frame) - NSHeight(button.frame)) / 2)];
      x = NSMaxX(button.frame) + gap;
    }
  }
  NSView* previous = _back;
  for (XNWelcomeNavigationButton* button in _buttons) {
    previous.nextKeyView = button;
    previous = button;
  }
  previous.nextKeyView = _back;
  self.nextKeyView = _buttons.firstObject;
  return self;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)setPreselectedIndex:(NSInteger)index {
  _preselectedIndex = index;
  if (index >= 0 && index < (NSInteger)_buttons.count) self.nextKeyView = _buttons[index];
}

- (void)back:(id)sender { self.onBack(); }

- (void)choose:(XNWelcomeAction*)sender {
  NSUInteger index = [_buttons indexOfObjectIdenticalTo:(XNWelcomeNavigationButton*)sender];
  if (index != NSNotFound && self.onChoose) self.onChoose((NSInteger)index);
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
  [_buttons.firstObject accessibilityPerformPress];
}
@end

// "Am I your favorite?": the two-answer page on the generic picker.
@implementation XNWelcomeDefaultPicker {
  XNWelcomeChoicePicker* _picker;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  _picker = [[XNWelcomeChoicePicker alloc] initWithFrame:self.bounds
                                                   title:@"Am I your favorite?"
                                                subtitle:@"Make Xenon your default browser."
                                                 choices:@[ @"You are my favorite", @"I'm juggling a few right now" ]];
  __weak XNWelcomeDefaultPicker* weakSelf = self;
  _picker.onBack = ^{ weakSelf.onBack(); };
  _picker.onChoose = ^(NSInteger index) { weakSelf.onChoose(index == 0); };
  [self addSubview:_picker];
  self.nextKeyView = _picker.nextKeyView;
  return self;
}

- (BOOL)acceptsFirstResponder { return YES; }
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion {
  [_picker setReveal:progress reduceMotion:reduceMotion];
}
- (void)previewStep:(int)step { [_picker previewStep:step]; }
@end
