// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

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
  XNPathfinderSuggestion* _suggestion;
  XNGlassView* _glass;
  NSTextField* _title;
  XNBoxView* _avatar;
  NSButton* _switch;
  NSButton* _notNow;
  NSButton* _undo;
  NSButton* _checkOthers;
  NSButton* _options;
  NSMenu* _menu;
  NSTimer* _timer;
  BOOL _finished;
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
    self.layer.masksToBounds = NO;
    self.layer.shadowColor = NSColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.22;
    self.layer.shadowRadius = 14;
    self.layer.shadowOffset = CGSizeMake(0, -4);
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

// A labelled group, so VoiceOver (and UI automation) finds the suggestion; its
// buttons stay its children.
- (BOOL)isAccessibilityElement { return YES; }

- (XNPathfinderSuggestion*)suggestion { return _suggestion; }
- (XNGlassView*)glass { return _glass; }
- (NSTextField*)titleLabel { return _title; }
- (XNBoxView*)avatar { return _avatar; }
- (NSButton*)switchButton { return _switch; }
- (NSButton*)notNowButton { return _notNow; }
- (NSButton*)undoButton { return _undo; }
- (NSButton*)checkOthersButton { return _checkOthers; }
- (NSButton*)optionsButton { return _options; }
- (NSMenu*)optionsMenu { return _menu; }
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
  NSTextField* glyph = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightSemibold], NSColor.whiteColor);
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
  _title = XNLabel(text, [XNTheme fontOfSize:13 weight:NSFontWeightMedium], XNTheme.primaryText);
  _title.lineBreakMode = NSLineBreakByTruncatingTail;

  NSMutableArray<NSView*>* items = [NSMutableArray arrayWithObjects:_avatar, _title, XNFlexibleSpacer(), nil];
  if (_suggestion.kind == XNPathfinderSuggestionKindAuto) {
    _undo = XNCreateSecondaryButton(@"Undo", self, @selector(undoClicked:));
    _undo.accessibilityLabel = @"Undo";
    [items addObject:_undo];
  } else {
    if (_suggestion.offersCheckOthers) {
      _checkOthers = XNCreateSecondaryButton(@"Check other profiles", self, @selector(checkOthersClicked:));
      [items addObject:_checkOthers];
    }
    _notNow = XNCreateSecondaryButton(@"Not now", self, @selector(notNowClicked:));
    _notNow.accessibilityLabel = @"Not now";
    _switch = XNCreatePrimaryButton(@"Switch", self, @selector(switchClicked:));
    _switch.keyEquivalent = @"";
    // Liquid Glass tinted with the Space's colour, not a solid accent fill.
    if (@available(macOS 26.0, *)) {
      _switch.tintProminence = NSTintProminenceSecondary;
      _switch.bezelColor = t.color;
    }
    _switch.accessibilityLabel = [NSString stringWithFormat:@"Switch to %@", t.name];
    [items addObjectsFromArray:@[ _notNow, _switch ]];
  }
  [self buildMenu];
  if (_menu.numberOfItems > 0) {
    _options = [NSButton buttonWithImage:[XNTheme symbol:@"ellipsis" pointSize:13 weight:NSFontWeightSemibold]
                                  target:self
                                  action:@selector(optionsClicked:)];
    _options.bordered = NO;
    _options.translatesAutoresizingMaskIntoConstraints = NO;
    _options.toolTip = @"More options";
    _options.accessibilityLabel = @"More options";
    [items addObject:_options];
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
  _menu = [[NSMenu alloc] initWithTitle:@"Pathfinder"];
  _menu.autoenablesItems = NO;
  XNPathfinderSuggestion* s = _suggestion;
  NSString* host = s.host.length ? s.host : @"this site";
  if (s.onAlways) {
    NSMenuItem* i = [_menu addItemWithTitle:[NSString stringWithFormat:@"Always open %@ in %@", host, s.target.name]
                                     action:@selector(alwaysClicked:)
                              keyEquivalent:@""];
    i.target = self;
  }
  if (s.onNever) {
    NSMenuItem* i = [_menu addItemWithTitle:[NSString stringWithFormat:@"Don't ask again for %@", host]
                                     action:@selector(neverClicked:)
                              keyEquivalent:@""];
    i.target = self;
  }
  if (s.otherTargets.count) {
    [_menu addItem:NSMenuItem.separatorItem];
    for (XNPathfinderProfile* p in s.otherTargets) {
      NSMenuItem* i = [_menu addItemWithTitle:[NSString stringWithFormat:@"Open in %@", p.name]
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

- (void)performSwitch {
  void (^cb)(XNPathfinderProfile*) = _suggestion.onSwitch;
  XNPathfinderProfile* t = _suggestion.target;
  [self finish];
  if (cb) cb(t);
}

- (void)performNotNow {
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
  [_menu popUpMenuPositioningItem:nil
                       atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4)
                           inView:sender];
  if (!_finished) {
    [self startAutoDismiss];
  }
}

- (void)keyDown:(NSEvent*)event {
  if (event.keyCode == 36 || event.keyCode == 76) {  // Return / Enter.
    if (_switch) [self performSwitch];
    else if (_undo) [_undo performClick:nil];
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
