// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"

#import <QuartzCore/QuartzCore.h>

#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

const NSTimeInterval kXNPathfinderPopupAnimationDuration = 0.25;
const NSTimeInterval kXNPathfinderPopupAutoDismiss = 8;
const NSTimeInterval kXNPathfinderToastAutoDismiss = 6;

static NSInteger gReduceOverride = -1;

@implementation XNPathfinderPopupView {
  NSTimer* _timer;
  BOOL _finished;
}

// Popup text follows the system appearance (its glass), not the Space's text colour.
- (BOOL)xn_followsSystemForeground {
  return YES;
}

+ (NSInteger)reduceMotionOverride { return gReduceOverride; }
+ (void)setReduceMotionOverride:(NSInteger)v { gReduceOverride = v; }
+ (BOOL)reduceMotion {
  if (gReduceOverride >= 0) {
    return gReduceOverride == 1;
  }
  return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

- (instancetype)initWithSuggestion:(XNPathfinderSuggestion*)s {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 360, 48)])) {
    _suggestion = s;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Pathfinder suggestion";
    // Always light text on a dark Space-coloured glass, whatever the page.
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _autoDismissInterval = s.kind == XNPathfinderSuggestionKindAuto ? kXNPathfinderToastAutoDismiss
                                                                    : kXNPathfinderPopupAutoDismiss;
    [self build];
  }
  return self;
}

// AppKit may replace the backing layer when the popup joins a window.
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  CALayer* layer = self.layer;
  layer.masksToBounds = NO;
  layer.shadowColor = NSColor.blackColor.CGColor;
  layer.shadowOpacity = 0.22;
  layer.shadowRadius = 14;
  layer.shadowOffset = CGSizeMake(0, -4);
}

// A labelled group, so VoiceOver (and UI automation) finds the suggestion; its
// buttons stay its children.
- (BOOL)isAccessibilityElement { return YES; }

- (BOOL)isHovered { return [self pointerInside]; }

- (void)build {
  XNPathfinderProfile* t = _suggestion.target;
  _glass = [[XNGlassView alloc] init];
  _glass.translatesAutoresizingMaskIntoConstraints = NO;
  _glass.cornerRadius = 24;
  _glass.strength = 0.75;
  _glass.blur = 0.5;
  // The Space colour, darkened so white text keeps its contrast on any page.
  _glass.tintColor = [[t.color blendedColorWithFraction:0.6 ofColor:NSColor.blackColor]
                         colorWithAlphaComponent:0.85];
  [self addSubview:_glass];
  XNPinEdges(_glass, self, NSEdgeInsetsZero);

  NSView* content = [[NSView alloc] init];
  content.translatesAutoresizingMaskIntoConstraints = NO;
  _glass.contentView = content;

  _avatar = [[XNBoxView alloc] init];
  _avatar.translatesAutoresizingMaskIntoConstraints = NO;
  _avatar.fillColor = t.color;
  _avatar.capsule = YES;
  NSTextField* glyph = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightSemibold],
                              // A Space without a colour of its own gets the accent.
                              [t.color isEqual:XNTheme.accent] ? XNTheme.inkOnAccent : NSColor.whiteColor);
  XNSetIconLabel(glyph, t.glyph);
  glyph.translatesAutoresizingMaskIntoConstraints = NO;
  [_avatar addSubview:glyph];
  XNActivate(@[
    [glyph.centerXAnchor constraintEqualToAnchor:_avatar.centerXAnchor],
    [glyph.centerYAnchor constraintEqualToAnchor:_avatar.centerYAnchor],
    [_avatar.widthAnchor constraintEqualToConstant:28],
    [_avatar.heightAnchor constraintEqualToConstant:28],
  ]);

  NSString* text;
  switch (_suggestion.kind) {
    case XNPathfinderSuggestionKindAuto: text = [NSString stringWithFormat:@"Opened in %@", t.name]; break;
    case XNPathfinderSuggestionKindSmart: text = [NSString stringWithFormat:@"%@ can open this. Switch?", t.name]; break;
    default: text = [NSString stringWithFormat:@"Open in %@?", t.name];
  }
  _titleLabel = XNLabel(text, [XNTheme fontOfSize:13 weight:NSFontWeightMedium], XNTheme.primaryText);
  _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

  NSMutableArray<NSView*>* items = [NSMutableArray arrayWithObjects:_avatar, _titleLabel, XNFlexibleSpacer(), nil];
  if (_suggestion.kind == XNPathfinderSuggestionKindAuto) {
    _undoButton = XNCreateSecondaryButton(@"Undo", self, @selector(undoClicked:));
    _undoButton.accessibilityLabel = @"Undo";
    [items addObject:_undoButton];
  } else {
    if (_suggestion.offersCheckOthers) {
      _checkOthersButton = XNCreateSecondaryButton(@"Check other profiles", self, @selector(checkOthersClicked:));
      [items addObject:_checkOthersButton];
    }
    _notNowButton = XNCreateSecondaryButton(@"Not now", self, @selector(notNowClicked:));
    _notNowButton.accessibilityLabel = @"Not now";
    _switchButton = XNCreatePrimaryButton(@"Switch", self, @selector(switchClicked:));
    _switchButton.keyEquivalent = @"";
    // Liquid Glass tinted with the Space's colour, not a solid accent fill.
    if (@available(macOS 26.0, *)) {
      _switchButton.tintProminence = NSTintProminenceSecondary;
      _switchButton.bezelColor = t.color;
    }
    _switchButton.accessibilityLabel = [NSString stringWithFormat:@"Switch to %@", t.name];
    [items addObjectsFromArray:@[ _notNowButton, _switchButton ]];
  }
  [self buildMenu];
  if (_optionsMenu.numberOfItems > 0) {
    _optionsButton = [NSButton buttonWithImage:[XNTheme symbol:@"ellipsis" pointSize:13 weight:NSFontWeightSemibold]
                                  target:self
                                  action:@selector(optionsClicked:)];
    _optionsButton.bordered = NO;
    _optionsButton.translatesAutoresizingMaskIntoConstraints = NO;
    _optionsButton.toolTip = @"More options";
    _optionsButton.accessibilityLabel = @"More options";
    [items addObject:_optionsButton];
  }
  NSStackView* row = [NSStackView stackViewWithViews:items];
  row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  row.alignment = NSLayoutAttributeCenterY;
  row.spacing = 8;
  row.edgeInsets = NSEdgeInsetsMake(0, 10, 0, 12);
  row.translatesAutoresizingMaskIntoConstraints = NO;
  [content addSubview:row];
  XNPinEdges(row, content, NSEdgeInsetsZero);
  [row layoutSubtreeIfNeeded];
  const CGFloat width = MAX(320, MIN(560, ceil(row.fittingSize.width)));
  XNActivate(@[
    [self.heightAnchor constraintEqualToConstant:48],
    [self.widthAnchor constraintEqualToConstant:width],
  ]);
}

- (void)buildMenu {
  _optionsMenu = [[NSMenu alloc] initWithTitle:@"Pathfinder"];
  _optionsMenu.autoenablesItems = NO;
  XNPathfinderSuggestion* s = _suggestion;
  NSString* host = s.host.length ? s.host : @"this site";
  if (s.onAlways) {
    NSMenuItem* i = [_optionsMenu addItemWithTitle:[NSString stringWithFormat:@"Always open %@ in %@", host, s.target.name]
                                     action:@selector(alwaysClicked:)
                              keyEquivalent:@""];
    i.target = self;
  }
  if (s.onNever) {
    NSMenuItem* i = [_optionsMenu addItemWithTitle:[NSString stringWithFormat:@"Don't ask again for %@", host]
                                     action:@selector(neverClicked:)
                              keyEquivalent:@""];
    i.target = self;
  }
  if (s.otherTargets.count) {
    [_optionsMenu addItem:NSMenuItem.separatorItem];
    for (XNPathfinderProfile* p in s.otherTargets) {
      NSMenuItem* i = [_optionsMenu addItemWithTitle:[NSString stringWithFormat:@"Open in %@", p.name]
                                       action:@selector(otherProfileClicked:)
                                keyEquivalent:@""];
      i.target = self;
      i.representedObject = p;
    }
  }
}

#pragma mark Behaviour

- (BOOL)pointerInside {
  NSWindow* w = self.window;
  if (!w) {
    return NO;
  }
  NSPoint p = std::isnan(XNBoxView.testPointerLocationInWindow.x)
                  ? [w convertPointFromScreen:NSEvent.mouseLocation]
                  : XNBoxView.testPointerLocationInWindow;
  return NSPointInRect([self convertPoint:p fromView:nil], self.bounds);
}

- (void)startAutoDismiss {
  [_timer invalidate];
  if (_autoDismissInterval <= 0) {
    return;
  }
  __weak XNPathfinderPopupView* weakSelf = self;
  _timer = [NSTimer scheduledTimerWithTimeInterval:_autoDismissInterval
                                           repeats:NO
                                             block:^(NSTimer*) { [weakSelf autoDismissFired]; }];
}

- (void)autoDismissFired {
  if (_finished) {
    return;
  }
  if ([self pointerInside]) {
    [self startAutoDismiss];  // Hovered: stay, check again later.
    return;
  }
  [self dismiss];
}

- (void)finish {
  if (_finished) {
    return;
  }
  _finished = YES;
  [_timer invalidate];
  _timer = nil;
  if (_onFinished) {
    _onFinished();
  }
}

- (void)dismiss { [self finish]; }

- (void)setDemo:(BOOL)demo {
  _demo = demo;
  if (!demo) return;
  _autoDismissInterval = 0;
  [_timer invalidate];
  _timer = nil;
  _titleLabel.stringValue = [_titleLabel.stringValue stringByAppendingString:@" · Example"];
}

// The demo's Switch: a short press animation, then the tour hears about it.
- (void)performDemoSwitch {
  if (![XNPathfinderPopupView reduceMotion] && self.layer) {
    CASpringAnimation* spring = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
    spring.fromValue = @1.0;
    spring.toValue = @0.94;
    spring.autoreverses = YES;
    spring.duration = 0.25;
    [self.layer addAnimation:spring forKey:@"xn.pathfinder.demo"];
  }
  void (^done)(void) = _onDemoSwitch;
  [self finish];
  if (done) done();
}

- (void)performSwitch {
  if (_demo) {
    [self performDemoSwitch];
    return;
  }
  void (^cb)(XNPathfinderProfile*) = _suggestion.onSwitch;
  XNPathfinderProfile* t = _suggestion.target;
  [self finish];
  if (cb) cb(t);
}

- (void)performNotNow {
  if (_demo) {
    [self finish];
    return;
  }
  void (^cb)(void) = _suggestion.onNotNow;
  [self finish];
  if (cb) cb();
}

- (void)switchClicked:(id)sender { [self performSwitch]; }
- (void)notNowClicked:(id)sender { [self performNotNow]; }

- (void)undoClicked:(id)sender {
  void (^cb)(void) = _suggestion.onUndo;
  [self finish];
  if (cb) cb();
}

- (void)checkOthersClicked:(id)sender {
  void (^cb)(void) = _suggestion.onCheckOthers;
  [self finish];
  if (cb) cb();
}

- (void)alwaysClicked:(id)sender {
  void (^cb)(XNPathfinderProfile*) = _suggestion.onAlways;
  XNPathfinderProfile* t = _suggestion.target;
  [self finish];
  if (cb) cb(t);
}

- (void)neverClicked:(id)sender {
  void (^cb)(void) = _suggestion.onNever;
  [self finish];
  if (cb) cb();
}

- (void)otherProfileClicked:(NSMenuItem*)sender {
  void (^cb)(XNPathfinderProfile*) = _suggestion.onSwitch;
  XNPathfinderProfile* p = sender.representedObject;
  [self finish];
  if (cb && p) cb(p);
}

- (void)optionsClicked:(NSButton*)sender {
  [_timer invalidate];  // A menu is up: hold the popup.
  [_optionsMenu popUpMenuPositioningItem:nil
                       atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4)
                           inView:sender];
  if (!_finished) {
    [self startAutoDismiss];
  }
}

- (void)keyDown:(NSEvent*)event {
  if (event.keyCode == 36 || event.keyCode == 76) {  // Return / Enter.
    if (_switchButton) [self performSwitch];
    else if (_undoButton) [_undoButton performClick:nil];
    return;
  }
  if (event.keyCode == 53) {  // Esc.
    [self dismiss];
    return;
  }
  [super keyDown:event];
}

- (BOOL)acceptsFirstResponder { return NO; }  // Never takes focus.

- (void)animateIn {
  if ([XNPathfinderPopupView reduceMotion] || !self.layer) {
    self.alphaValue = 1;
    return;
  }
  self.alphaValue = 0;
  CALayer* layer = self.layer;
  CASpringAnimation* spring = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
  spring.fromValue = @0.94;
  spring.toValue = @1;
  spring.damping = 14;
  spring.mass = 1;
  spring.stiffness = 220;
  spring.duration = kXNPathfinderPopupAnimationDuration;
  spring.removedOnCompletion = YES;
  [layer addAnimation:spring forKey:@"xn.pathfinder.in"];
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* c) {
    c.duration = kXNPathfinderPopupAnimationDuration;
    self.animator.alphaValue = 1;
  }];
}

- (void)dealloc {
  [_timer invalidate];
}

@end
