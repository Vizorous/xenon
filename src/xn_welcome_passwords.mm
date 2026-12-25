// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_passwords.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_search_menu.h"
#include "chrome/browser/ui/cocoa/xenon/xn_welcome_water.h"

namespace {

constexpr CGFloat kColumn = 430;  // Left edge of the list.
constexpr CGFloat kColumnWidth = 340;
constexpr CGFloat kRowPad = 12;
constexpr CGFloat kLogo = 32;

NSColor* White(CGFloat opacity) { return [NSColor colorWithWhite:1 alpha:opacity]; }

NSTextField* Label(NSView* parent, NSString* text, NSFont* font, CGFloat alpha, NSRect frame) {
  NSTextField* label = [NSTextField labelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  label.frame = frame;
  [parent addSubview:label];
  return label;
}

NSTextField* Wrapping(NSString* text, NSFont* font, CGFloat alpha, CGFloat width) {
  NSTextField* label = [NSTextField wrappingLabelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  label.preferredMaxLayoutWidth = width;
  label.selectable = NO;
  [label setFrameSize:NSMakeSize(width, std::ceil([label.cell cellSizeForBounds:
      NSMakeRect(0, 0, width, CGFLOAT_MAX)].height))];
  return label;
}

// Helium's list (components/helium_onboarding/src/lib/password-managers.ts),
// in its order, with its descriptions (helium_onboarding_strings.grdp,
// branded Xenon in this tree). iCloud Passwords is offered on macOS.
struct Manager {
  NSString* icon;
  NSString* name;
  NSString* extensionId;
  NSString* desc;
};

[[clang::no_destroy]] const Manager kManagers[] = {
    {@"protonpass", @"Proton Pass", @"ghmbeldphafepmbegfdlkpapadhbakde",
     @"Secure and privacy-focused password manager with open-source clients. Stores data only in Europe. "
     @"Free with an optional paid plan."},
    {@"bitwarden", @"Bitwarden", @"nngceckbapebfimnlniiiahkandclblb",
     @"Secure and the most popular open-source password manager. Offers data storage in Europe or US. "
     @"Free with an optional paid plan. Can be self-hosted."},
    {@"onepassword", @"1Password", @"aeblfdkhhhdcdjpifhhbdiojplfjncoa",
     @"Popular, paid, and closed-source password manager. Offers data storage in Europe or US. May not "
     @"work correctly with Xenon without extra configuration."},
    {@"keepassxc", @"KeePassXC", @"oboonakemofpalcgghocfoadofidjkkk",
     @"Free, local, and open-source password manager for advanced users. Requires technical knowledge to "
     @"set up and use. Cannot sync without extra software."},
    {@"dashlane", @"Dashlane", @"fdjamakpfbbddfjaooikfcpapjohcfmg",
     @"Popular, paid, and closed-source password manager. Stores data in Europe. Known for aggressive "
     @"upselling tactics."},
    {@"icloudpasswords", @"iCloud Passwords", @"pejdijmoenmkgeppbflobdenhhabjlaj",
     @"Free and closed-source password manager by Apple. Nags about using Safari, requires "
     @"re-authentication on browser restart, and can't generate passwords."},
};

NSImageView* ManagerLogo(NSString* icon) {
  NSString* path = XNWelcomeResourcePath(icon, @"png", @"PasswordIcons");
  NSImageView* view = [NSImageView imageViewWithImage:[[NSImage alloc] initWithContentsOfFile:path] ?: [NSImage new]];
  view.imageScaling = NSImageScaleProportionallyUpOrDown;
  view.frame = NSMakeRect(0, 0, kLogo, kLogo);
  view.wantsLayer = YES;
  view.layer.cornerRadius = 8;
  view.layer.cornerCurve = kCACornerCurveContinuous;
  view.layer.masksToBounds = YES;
  return view;
}

}  // namespace

// "Add" pill on each card. Picked, it fills white and reads "Added".
@interface XNWelcomePasswordAddPill : XNWelcomeAction
@property(nonatomic) BOOL picked;
@property(nonatomic, copy) NSString* name;
@property(nonatomic) NSInteger index;
@end

@implementation XNWelcomePasswordAddPill {
  CALayer* _fill;
  CATextLayer* _text;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  _fill = [CALayer layer];
  _fill.frame = self.bounds;
  _fill.cornerRadius = NSHeight(frame) / 2;
  _fill.cornerCurve = kCACornerCurveContinuous;
  _fill.borderWidth = 1;
  [self.layer addSublayer:_fill];
  _text = [CATextLayer layer];
  _text.alignmentMode = kCAAlignmentCenter;
  _text.contentsScale = 2;
  _text.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
  _text.fontSize = 12;
  _text.frame = CGRectMake(0, (NSHeight(frame) - 15) / 2 - 1, NSWidth(frame), 15);
  [self.layer addSublayer:_text];
  [self refresh];
  return self;
}

- (void)setPicked:(BOOL)picked {
  _picked = picked;
  [self refresh];
}

- (void)refresh {
  [CATransaction begin];
  [CATransaction setAnimationDuration:0.16];
  _fill.backgroundColor = (_picked ? White(self.hovered ? 0.86 : 0.94) : White(self.hovered ? 0.2 : 0.12)).CGColor;
  _fill.borderColor = White(_picked ? 0 : 0.14).CGColor;
  _text.string = _picked ? @"✓ Added" : @"Add";
  _text.foregroundColor = (_picked ? [NSColor colorWithWhite:0.1 alpha:1] : White(1)).CGColor;
  [CATransaction commit];
}

- (NSString*)accessibilityLabel {
  return [NSString stringWithFormat:@"%@ %@", _picked ? @"Remove" : @"Add", _name];
}
@end

@interface XNWelcomePasswordList : NSView
@end
@implementation XNWelcomePasswordList
- (BOOL)isFlipped { return YES; }
@end

@implementation XNWelcomePasswordPicker {
  NSView* _intro;
  CAGradientLayer* _light;
  XNWelcomeNavigationButton* _back;
  XNWelcomeNavigationButton* _continue;
  NSTextField* _status;
  NSTextField* _explanation;
  NSMutableArray<XNWelcomePasswordAddPill*>* _pills;
  NSMutableArray<NSView*>* _cards;
  NSInteger _picked;
}

- (instancetype)initWithFrame:(NSRect)frame extensionId:(NSString*)extensionId {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  _picked = -1;
  _light = [CAGradientLayer layer];
  _light.type = kCAGradientLayerRadial;
  _light.frame = self.bounds;
  _light.startPoint = CGPointMake(0.74, 0.5);
  _light.endPoint = CGPointMake(1.2, 1.3);
  _light.colors = @[(__bridge id)White(0.06).CGColor, (__bridge id)White(0).CGColor];
  [self.layer addSublayer:_light];

  _intro = [[NSView alloc] initWithFrame:self.bounds];
  _intro.wantsLayer = YES;
  [self addSubview:_intro];
  _back = [[XNWelcomeNavigationButton alloc] initWithTitle:@"←  Back" style:XNWelcomeButtonLink];
  [_back setFrameOrigin:NSMakePoint(38, NSHeight(frame) - 36 - NSHeight(_back.frame))];
  _back.accessibilityLabel = @"Back";
  _back.target = self;
  _back.action = @selector(back:);
  [_intro addSubview:_back];

  NSFont* heading = [NSFont fontWithName:@"Poppins-SemiBold" size:36] ?:
      [NSFont systemFontOfSize:36 weight:NSFontWeightSemibold];
  NSFont* body = [NSFont systemFontOfSize:16];
  Label(_intro, @"I don't keep", heading, 1, NSMakeRect(48, 356, 370, 54));
  Label(_intro, @"your secrets.", heading, 1, NSMakeRect(48, 313, 370, 54));
  _explanation = Wrapping(@"", body, 0.76, 360);
  [_intro addSubview:_explanation];
  self.passwordsNotImported = NO;

  // What happens next, in one line under the text.
  _status = Wrapping(@"", [NSFont systemFontOfSize:12.5], 0.6, 340);
  [_intro addSubview:_status];

  _continue = [[XNWelcomeNavigationButton alloc] initWithTitle:@"Continue" style:XNWelcomeButtonPrimary];
  [_continue setFrameOrigin:NSMakePoint(50, 134 - NSHeight(_continue.frame))];
  _continue.target = self;
  _continue.action = @selector(next:);
  [_intro addSubview:_continue];

  Label(self, @"Pick a password manager", [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold], 1,
        NSMakeRect(kColumn + 2, 440, kColumnWidth, 20));

  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:
      NSMakeRect(kColumn, 30, kColumnWidth + 12, 440 - 12 - 30)];
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.scrollerStyle = NSScrollerStyleOverlay;
  scroll.autohidesScrollers = YES;
  scroll.automaticallyAdjustsContentInsets = NO;
  scroll.contentInsets = NSEdgeInsetsMake(0, 0, 8, 0);
  [self addSubview:scroll];

  XNWelcomePasswordList* rows = [[XNWelcomePasswordList alloc] initWithFrame:NSMakeRect(0, 0, kColumnWidth, 10)];
  _pills = [NSMutableArray array];
  _cards = [NSMutableArray array];
  CGFloat y = 0;
  NSInteger index = 0;
  for (const Manager& manager : kManagers) {
    const CGFloat textX = kRowPad + kLogo + 10;
    const CGFloat pillWidth = 74;
    const CGFloat textWidth = kColumnWidth - textX - kRowPad;
    NSTextField* title = Label(nil, manager.name, [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], 1,
                               NSZeroRect);
    [title sizeToFit];
    NSTextField* desc = Wrapping(manager.desc, [NSFont systemFontOfSize:11.5], 0.6, textWidth);
    const CGFloat top = std::max<CGFloat>(NSHeight(title.frame), 24);
    const CGFloat height = kRowPad + top + 4 + NSHeight(desc.frame) + kRowPad;
    NSView* card = [[NSView alloc] initWithFrame:NSMakeRect(0, y, kColumnWidth, height)];
    card.wantsLayer = YES;
    card.layer.backgroundColor = White(0.055).CGColor;
    card.layer.cornerRadius = 14;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 1.5;
    card.layer.borderColor = White(0).CGColor;
    NSImageView* logo = ManagerLogo(manager.icon);
    [logo setFrameOrigin:NSMakePoint(kRowPad, height - kRowPad - kLogo + 4)];
    [card addSubview:logo];
    [title setFrameOrigin:NSMakePoint(textX, height - kRowPad - top + (top - NSHeight(title.frame)) / 2)];
    [card addSubview:title];
    [desc setFrameOrigin:NSMakePoint(textX, height - kRowPad - top - 4 - NSHeight(desc.frame))];
    [card addSubview:desc];
    XNWelcomePasswordAddPill* pill = [[XNWelcomePasswordAddPill alloc] initWithFrame:
        NSMakeRect(kColumnWidth - kRowPad - pillWidth, height - kRowPad - 24, pillWidth, 24)];
    pill.name = manager.name;
    pill.index = index;
    pill.target = self;
    pill.action = @selector(pick:);
    [card addSubview:pill];
    [rows addSubview:card];
    [_pills addObject:pill];
    [_cards addObject:card];
    if ([extensionId isEqualToString:manager.extensionId]) _picked = index;
    y += height + 8;
    ++index;
  }
  [rows setFrameSize:NSMakeSize(kColumnWidth, y)];
  scroll.documentView = rows;
  XNWelcomeInstallEdgeFade(scroll, 28);
  [self update:NO];

  _back.nextKeyView = _pills.firstObject;
  for (NSUInteger i = 0; i + 1 < _pills.count; ++i) _pills[i].nextKeyView = _pills[i + 1];
  _pills.lastObject.nextKeyView = _continue;
  _continue.nextKeyView = _back;
  self.nextKeyView = _pills.firstObject;
  return self;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)setPasswordsNotImported:(BOOL)notImported {
  _passwordsNotImported = notImported;
  _explanation.stringValue = notImported
      ? @"Your passwords weren’t imported. Xenon is based on Helium, which disables Chromium’s "
        @"built-in password saving, so bring them over with a third-party password manager."
      : @"Xenon is based on Helium, which disables Chromium’s built-in password saving. "
        @"For security, we recommend a third-party password manager to save and autofill your passwords.";
  [_explanation setFrameSize:NSMakeSize(360, std::ceil([_explanation.cell cellSizeForBounds:
      NSMakeRect(0, 0, 360, CGFLOAT_MAX)].height))];
  [_explanation setFrameOrigin:NSMakePoint(49, 307 - NSHeight(_explanation.frame))];
}

- (void)back:(id)sender { self.onBack(); }
- (void)next:(id)sender { self.onContinue(); }

- (NSString*)extensionId { return _picked < 0 ? nil : kManagers[_picked].extensionId; }

// One at a time: Add picks it, pressing Added again clears it.
- (void)pick:(XNWelcomePasswordAddPill*)sender {
  _picked = _picked == sender.index ? -1 : sender.index;
  [self update:YES];
}

- (void)update:(BOOL)animated {
  for (NSUInteger i = 0; i < _pills.count; ++i) {
    const BOOL on = (NSInteger)i == _picked;
    _pills[i].picked = on;
    [CATransaction begin];
    [CATransaction setDisableActions:!animated];
    _cards[i].layer.borderColor = White(on ? 0.5 : 0).CGColor;
    _cards[i].layer.backgroundColor = White(on ? 0.09 : 0.055).CGColor;
    [CATransaction commit];
  }
  NSString* text = _picked < 0
      ? @"No rush. You can add one from the Web Store any time."
      : [NSString stringWithFormat:@"%@ will be installed the first time you open Xenon.",
                                   kManagers[_picked].name];
  _status.stringValue = text;
  [_status setFrameSize:NSMakeSize(340, std::ceil([_status.cell cellSizeForBounds:
      NSMakeRect(0, 0, 340, CGFLOAT_MAX)].height))];
  [_status setFrameOrigin:NSMakePoint(49, 200 - NSHeight(_status.frame))];
  [_continue setTitle:_picked < 0 ? @"Skip for now" : @"Continue"];
}

- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion {
  _light.opacity = progress;
  _intro.alphaValue = reduceMotion ? progress : xn_water::smooth(0.20, 0.78, progress);
  if (!reduceMotion) [_intro setFrameOrigin:NSMakePoint(0, -10 * (1 - _intro.alphaValue))];
  const CGFloat p = reduceMotion ? progress : xn_water::smooth(0.30, 0.85, progress);
  for (NSView* view in self.subviews) {
    if (view == _intro) continue;
    view.alphaValue = p;
    if (!reduceMotion) view.layer.affineTransform = CGAffineTransformMakeTranslation(12 * (1 - p), -8 * (1 - p));
  }
}

- (void)previewStep:(int)step {
  if (step == 0) {
    [_pills[1] accessibilityPerformPress];
  } else {
    [_continue accessibilityPerformPress];
  }
}
@end
