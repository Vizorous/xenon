// Copyright 2026 The Xenon Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_goodies.h"

#import <QuartzCore/QuartzCore.h>

#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_search_menu.h"
#include "chrome/browser/ui/cocoa/xenon/xn_welcome_water.h"

namespace {

constexpr CGFloat kColumn = 430;  // Left edge of the feature list.
constexpr CGFloat kColumnWidth = 340;
constexpr CGFloat kPad = 12;
constexpr CGFloat kTextX = 40;  // Past a card's symbol.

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

NSView* Rounded(NSRect frame, CGFloat radius, CGFloat alpha) {
  NSView* view = [[NSView alloc] initWithFrame:frame];
  view.wantsLayer = YES;
  view.layer.backgroundColor = White(alpha).CGColor;
  view.layer.cornerRadius = radius;
  view.layer.cornerCurve = kCACornerCurveContinuous;
  return view;
}

NSImageView* Symbol(NSString* name, CGFloat size, NSRect frame) {
  NSImage* image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  NSImageView* view = [NSImageView imageViewWithImage:
      [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size
                                                                                         weight:NSFontWeightSemibold]]
                                          ?: [NSImage new]];
  view.contentTintColor = White(0.9);
  view.frame = frame;
  [view setAccessibilityElement:NO];
  return view;
}

}  // namespace

@interface XNWelcomeGoodiesFlipView : NSView
@end
@implementation XNWelcomeGoodiesFlipView
- (BOOL)isFlipped { return YES; }
@end

// One feature: symbol, title, a line, then its controls, laid out top-down.
@interface XNWelcomeFeatureCard : XNWelcomeGoodiesFlipView
@property(nonatomic) CGFloat contentY;  // Below the title and line.
// The card's controls in keyboard order.
@property(nonatomic, copy) NSArray<NSView*>* (^controls)(void);
@end
@implementation XNWelcomeFeatureCard
- (instancetype)initWithSymbol:(NSString*)symbol
                         title:(NSString*)title
                          line:(NSString*)line
                 trailingWidth:(CGFloat)trailing {
  if (!(self = [super initWithFrame:NSMakeRect(0, 0, kColumnWidth, 10)])) return nil;
  self.wantsLayer = YES;
  self.layer.backgroundColor = White(0.055).CGColor;
  self.layer.cornerRadius = 14;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  [self addSubview:Symbol(symbol, 14, NSMakeRect(kPad, kPad - 1, 20, 18))];
  const CGFloat width = kColumnWidth - kTextX - kPad - trailing;
  Label(self, title, [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], 1,
        NSMakeRect(kTextX - 2, kPad, width, 17));
  NSTextField* text = Wrapping(line, [NSFont systemFontOfSize:11.5], 0.6, width);
  [text setFrameOrigin:NSMakePoint(kTextX - 2, kPad + 19)];
  [self addSubview:text];
  _contentY = NSMaxY(text.frame) + 8;
  [self setFrameSize:NSMakeSize(kColumnWidth, NSMaxY(text.frame) + kPad)];
  return self;
}
@end

@interface XNWelcomeRedirectRow : XNWelcomeGoodiesFlipView
@property(nonatomic, readonly) NSTextField* field;
@property(nonatomic, readonly) NSPopUpButton* target;
@property(nonatomic, readonly) NSButton* remove;
@property(nonatomic) BOOL invalid;
@end
@implementation XNWelcomeRedirectRow {
  NSTextField* _error;
}
- (instancetype)init {
  if (!(self = [super initWithFrame:NSMakeRect(kPad, 0, kColumnWidth - 2 * kPad, 26)])) return nil;
  _field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 2, 132, 22)];
  _field.placeholderString = @"github.com";
  _field.font = [NSFont systemFontOfSize:12];
  _field.bezelStyle = NSTextFieldRoundedBezel;
  _field.cell.scrollable = YES;
  _field.cell.wraps = NO;
  _field.wantsLayer = YES;
  _field.layer.cornerRadius = 6;
  _field.accessibilityLabel = @"Site to redirect";
  [self addSubview:_field];
  [Label(self, @"→", [NSFont systemFontOfSize:13], 0.6, NSMakeRect(137, 4, 18, 18)) setAccessibilityElement:NO];
  _target = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(156, 1, 134, 24) pullsDown:NO];
  _target.controlSize = NSControlSizeSmall;
  _target.font = [NSFont systemFontOfSize:11.5];
  _target.accessibilityLabel = @"Space that opens it";
  [self addSubview:_target];
  _remove = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"minus.circle.fill"
                                                accessibilityDescription:@"Remove redirect"]
                               target:nil
                               action:nil];
  _remove.bordered = NO;
  _remove.contentTintColor = White(0.55);
  _remove.frame = NSMakeRect(294, 2, 22, 22);
  _remove.accessibilityLabel = @"Remove redirect";
  [self addSubview:_remove];
  _error = Label(self, @"Enter a site, like github.com", [NSFont systemFontOfSize:11], 1,
                 NSMakeRect(0, 27, 300, 15));
  _error.textColor = [NSColor colorWithSRGBRed:1 green:0.62 blue:0.6 alpha:1];
  _error.hidden = YES;
  return self;
}
- (void)setInvalid:(BOOL)invalid {
  _invalid = invalid;
  _error.hidden = !invalid;
  _field.layer.borderWidth = invalid ? 1.5 : 0;
  _field.layer.borderColor = [NSColor colorWithSRGBRed:1 green:0.45 blue:0.42 alpha:1].CGColor;
  _field.accessibilityHelp = invalid ? _error.stringValue : nil;
  [self setFrameSize:NSMakeSize(NSWidth(self.frame), invalid ? 44 : 26)];
}
@end

// The example: a docs.google.com link leaving "Personal" for "Work". Drawn
// with layers only, no network and no data of the person's.
@interface XNWelcomeGoodiesExample : NSView
@property(nonatomic) BOOL reduceMotion;
@property(nonatomic, readonly) BOOL animating;
- (void)update;
@end
@implementation XNWelcomeGoodiesExample {
  NSView* _link;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  self.layer.backgroundColor = White(0.055).CGColor;
  self.layer.cornerRadius = 14;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  Label(self, @"Example", [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold], 0.5,
        NSMakeRect(kPad - 2, NSHeight(frame) - 22, 80, 14));
  const CGFloat chipWidth = 96;
  NSArray<NSString*>* names = @[ @"Personal", @"Work" ];
  for (NSUInteger i = 0; i < names.count; ++i) {
    NSView* chip = Rounded(NSMakeRect(i ? NSWidth(frame) - kPad - chipWidth : kPad, 12, chipWidth, 28), 14,
                           i ? 0.22 : 0.1);
    NSTextField* name = Label(chip, names[i], [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], 1,
                              NSMakeRect(0, 6, chipWidth, 16));
    name.alignment = NSTextAlignmentCenter;
    [self addSubview:chip];
  }
  _link = Rounded(NSMakeRect(0, 50, 136, 26), 8, 0.92);
  [_link addSubview:Symbol(@"doc.text", 11, NSMakeRect(8, 5, 16, 16))];
  ((NSImageView*)_link.subviews.lastObject).contentTintColor = [NSColor colorWithWhite:0.15 alpha:1];
  Label(_link, @"docs.google.com", [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium], 1,
        NSMakeRect(26, 5, 108, 16)).textColor = [NSColor colorWithWhite:0.12 alpha:1];
  [self addSubview:_link];
  [self setAccessibilityElement:YES];
  self.accessibilityRole = NSAccessibilityImageRole;
  self.accessibilityLabel = @"Example: a docs.google.com link moves from the Personal Space to the Work Space.";
  [self update];
  return self;
}
// The link rests over "Work" (the final frame); the loop plays the way there.
- (void)update {
  const CGFloat from = 2, to = NSWidth(self.bounds) - NSWidth(_link.frame) - 2;
  [_link setFrameOrigin:NSMakePoint(to, 50)];
  CALayer* layer = _link.layer;
  [layer removeAnimationForKey:@"route"];
  _animating = !_reduceMotion && !self.hiddenOrHasHiddenAncestor && self.window != nil;
  if (!_animating) return;
  CAKeyframeAnimation* move = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
  move.values = @[ @(from - to), @(from - to), @0, @0 ];
  move.keyTimes = @[ @0, @0.25, @0.6, @1 ];
  CAMediaTimingFunction* ease = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  move.timingFunctions = @[ ease, ease, ease ];
  CAKeyframeAnimation* fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
  fade.values = @[ @0, @1, @1, @0 ];
  fade.keyTimes = @[ @0, @0.1, @0.9, @1 ];
  CAAnimationGroup* loop = [CAAnimationGroup animation];
  loop.animations = @[ move, fade ];
  loop.duration = 3.6;
  loop.repeatCount = HUGE_VALF;
  [layer addAnimation:loop forKey:@"route"];
}
- (void)viewDidHide {
  [super viewDidHide];
  [self update];
}
- (void)viewDidUnhide {
  [super viewDidUnhide];
  [self update];
}
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self update];
}
@end

@interface XNWelcomeGoodiesPicker () <NSTextFieldDelegate>
@end

@implementation XNWelcomeGoodiesPicker {
  NSView* _intro;
  CAGradientLayer* _light;
  XNWelcomeNavigationButton* _back;
  XNWelcomeNavigationButton* _continue;
  XNWelcomeGoodiesExample* _example;
  NSScrollView* _scroll;
  NSArray<XNWelcomeFeatureCard*>* _cards;
  NSSwitch* _enabled;
  NSSwitch* _accessCheck;
  NSTextField* _accessTitle;
  NSTextField* _privacyLine;
  XNWelcomeFeatureCard* _redirectCard;
  NSTextField* _oneSpace;
  NSMutableArray<XNWelcomeRedirectRow*>* _rows;
  XNWelcomeNavigationButton* _add;
  NSArray<XNPathfinderProfile*>* _spaces;
  NSPopUpButton* _archive;
  BOOL _archivePicked;
  NSSwitch* _peek;
  BOOL _peekPicked;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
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
  Label(_intro, @"Xenon", heading, 1, NSMakeRect(48, 356, 370, 54));
  Label(_intro, @"goodies.", heading, 1, NSMakeRect(48, 313, 370, 54));
  NSTextField* body = Wrapping(@"Small things we built because we wanted them. Change any of them later in "
                               @"Settings.", [NSFont systemFontOfSize:16], 0.76, 350);
  [body setFrameOrigin:NSMakePoint(49, 307 - NSHeight(body.frame))];
  [_intro addSubview:body];

  _example = [[XNWelcomeGoodiesExample alloc] initWithFrame:NSMakeRect(50, 108, 320, 108)];
  [_intro addSubview:_example];

  _continue = [[XNWelcomeNavigationButton alloc] initWithTitle:@"Continue" style:XNWelcomeButtonPrimary];
  [_continue setFrameOrigin:NSMakePoint(50, 84 - NSHeight(_continue.frame))];
  _continue.target = self;
  _continue.action = @selector(next:);
  [_intro addSubview:_continue];

  _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(kColumn, 30, kColumnWidth + 12, 440)];
  _scroll.drawsBackground = NO;
  _scroll.hasVerticalScroller = YES;
  _scroll.scrollerStyle = NSScrollerStyleOverlay;
  _scroll.autohidesScrollers = YES;
  _scroll.automaticallyAdjustsContentInsets = NO;
  _scroll.contentInsets = NSEdgeInsetsMake(0, 0, 8, 0);
  _scroll.accessibilityLabel = @"Xenon goodies";
  [self addSubview:_scroll];
  _scroll.documentView = [[XNWelcomeGoodiesFlipView alloc] initWithFrame:NSMakeRect(0, 0, kColumnWidth, 10)];

  // The features, in order.
  _cards = @[ [self pathfinderCard], [self redirectsCard], [self archiveCard], [self peekCard] ];
  for (XNWelcomeFeatureCard* card in _cards) [_scroll.documentView addSubview:card];
  [self reloadSpaces];
  XNWelcomeInstallEdgeFade(_scroll, 28);
  return self;
}

#pragma mark Cards

- (NSSwitch*)switchNamed:(NSString*)name on:(BOOL)on at:(NSPoint)topRight in:(NSView*)card {
  NSSwitch* toggle = [[NSSwitch alloc] init];
  toggle.controlSize = NSControlSizeSmall;
  [toggle sizeToFit];
  [toggle setFrameOrigin:NSMakePoint(topRight.x - NSWidth(toggle.frame), topRight.y)];
  toggle.state = on ? NSControlStateValueOn : NSControlStateValueOff;
  toggle.accessibilityLabel = name;
  toggle.target = self;
  toggle.action = @selector(toggled:);
  [card addSubview:toggle];
  return toggle;
}

- (XNWelcomeFeatureCard*)pathfinderCard {
  XNWelcomeFeatureCard* card = [[XNWelcomeFeatureCard alloc]
      initWithSymbol:@"signpost.right.and.left"
               title:@"Pathfinder"
                line:@"Opens links in the Space whose accounts belong to them."
       trailingWidth:0];
  XNPathfinderStore* store = XNPathfinderStore.shared;
  CGFloat y = card.contentY;
  auto row = [&](NSString* title, BOOL on, NSString* identifier) {
    _accessTitle = Label(card, title, [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium], 1,
                         NSMakeRect(kTextX - 2, y + 2, 230, 17));
    NSSwitch* toggle = [self switchNamed:title on:on at:NSMakePoint(kColumnWidth - kPad, y) in:card];
    toggle.identifier = identifier;
    y += 26;
    return toggle;
  };
  _enabled = row(@"Enable Pathfinder", store.enabled, @"pathfinder.enabled");
  _accessCheck = row(@"Check access across profiles", store.smartCheckEnabled, @"pathfinder.accessCheck");
  // As the notice in Settings > Links (xn_settings_pathfinder_view.mm) says.
  _privacyLine = Wrapping(@"For Google Docs, Sheets, Slides, Forms and Drive links this profile cannot open, "
                          @"the link is sent to Google with your other open profiles’ own sign-ins. No cookies "
                          @"are copied.", [NSFont systemFontOfSize:11], 0.55, kColumnWidth - kTextX - kPad);
  [_privacyLine setFrameOrigin:NSMakePoint(kTextX - 2, y - 2)];
  [card addSubview:_privacyLine];
  _accessCheck.accessibilityHelp = _privacyLine.stringValue;
  [self updateAccessCheck];
  [card setFrameSize:NSMakeSize(kColumnWidth, NSMaxY(_privacyLine.frame) + kPad)];
  __weak XNWelcomeGoodiesPicker* weakSelf = self;
  card.controls = ^NSArray<NSView*>* {
    XNWelcomeGoodiesPicker* picker = weakSelf;
    return picker ? @[ picker->_enabled, picker->_accessCheck ] : @[];
  };
  return card;
}

- (XNWelcomeFeatureCard*)redirectsCard {
  XNWelcomeFeatureCard* card = [[XNWelcomeFeatureCard alloc] initWithSymbol:@"arrow.triangle.branch"
                                                                      title:@"Redirects"
                                                                       line:@"Always open a site in the Space "
                                                                            @"you choose."
                                                              trailingWidth:0];
  _redirectCard = card;
  _rows = [NSMutableArray array];
  _oneSpace = Wrapping(@"Redirects need a second Space. Add them any time in Settings > Links.",
                       [NSFont systemFontOfSize:12], 0.8, kColumnWidth - kTextX - kPad);
  [card addSubview:_oneSpace];
  _add = [[XNWelcomeNavigationButton alloc] initWithTitle:@"+  Add redirect" style:XNWelcomeButtonLink];
  _add.accessibilityLabel = @"Add redirect";
  _add.target = self;
  _add.action = @selector(addRow:);
  [card addSubview:_add];
  __weak XNWelcomeGoodiesPicker* weakSelf = self;
  card.controls = ^NSArray<NSView*>* {
    XNWelcomeGoodiesPicker* picker = weakSelf;
    if (!picker || picker->_add.hidden) return @[];
    NSMutableArray<NSView*>* controls = [NSMutableArray array];
    for (XNWelcomeRedirectRow* row in picker->_rows) {
      [controls addObjectsFromArray:@[ row.field, row.target, row.remove ]];
    }
    [controls addObject:picker->_add];
    return controls;
  };
  return card;
}

- (XNWelcomeFeatureCard*)archiveCard {
  XNWelcomeFeatureCard* card = [[XNWelcomeFeatureCard alloc]
      initWithSymbol:@"archivebox"
               title:@"Auto-archive"
                line:@"Old tabs are tidied away. Pinned tabs are never archived."
       trailingWidth:0];
  const CGFloat y = card.contentY;
  Label(card, @"Archive tabs after", [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium], 1,
        NSMakeRect(kTextX - 2, y + 3, 150, 17));
  _archive = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(kColumnWidth - kPad - 116, y, 116, 24) pullsDown:NO];
  _archive.controlSize = NSControlSizeSmall;
  _archive.font = [NSFont systemFontOfSize:11.5];
  [_archive addItemsWithTitles:XNArchiveIntervalTitles()];
  [_archive selectItemAtIndex:[XNArchiveIntervalChoices() indexOfObject:@(XNArchiveIntervalDefault)]];
  _archive.accessibilityLabel = @"Archive tabs after";
  _archive.target = self;
  _archive.action = @selector(archivePicked:);
  [card addSubview:_archive];
  [card setFrameSize:NSMakeSize(kColumnWidth, y + 24 + kPad)];
  __weak XNWelcomeGoodiesPicker* weakSelf = self;
  card.controls = ^NSArray<NSView*>* {
    XNWelcomeGoodiesPicker* picker = weakSelf;
    return picker ? @[ picker->_archive ] : @[];
  };
  return card;
}

- (XNWelcomeFeatureCard*)peekCard {
  NSString* line = @"Peek at the hidden sidebar when the pointer hits the left edge";
  XNWelcomeFeatureCard* card = [[XNWelcomeFeatureCard alloc] initWithSymbol:@"sidebar.left"
                                                                      title:@"Sidebar peek"
                                                                       line:line
                                                              trailingWidth:48];
  _peek = [self switchNamed:line on:XNShellState.defaultPeekEnabled at:NSMakePoint(kColumnWidth - kPad, kPad)
                         in:card];
  _peek.identifier = @"sidebar.peek";
  __weak XNWelcomeGoodiesPicker* weakSelf = self;
  card.controls = ^NSArray<NSView*>* {
    XNWelcomeGoodiesPicker* picker = weakSelf;
    return picker ? @[ picker->_peek ] : @[];
  };
  return card;
}

#pragma mark Layout

- (void)layoutCards {
  // Redirect rows, or the one-Space line.
  const BOOL several = _spaces.count >= 2;
  _oneSpace.hidden = several;
  _add.hidden = !several;
  CGFloat y = _redirectCard.contentY;
  if (!several) {
    [_oneSpace setFrameOrigin:NSMakePoint(kTextX - 2, y)];
    y = NSMaxY(_oneSpace.frame);
  }
  for (XNWelcomeRedirectRow* row in _rows) {
    row.hidden = !several;
    if (!several) continue;
    [row setFrameOrigin:NSMakePoint(kPad, y)];
    y += NSHeight(row.frame) + 6;
  }
  if (several) {
    [_add setFrameOrigin:NSMakePoint(kTextX - 12, y - 4)];
    y += NSHeight(_add.frame) - 4;
  }
  [_redirectCard setFrameSize:NSMakeSize(kColumnWidth, y + (several ? 6 : kPad))];

  CGFloat top = 0;
  for (XNWelcomeFeatureCard* card in _cards) {
    [card setFrameOrigin:NSMakePoint(0, top)];
    top += NSHeight(card.frame) + 8;
  }
  [_scroll.documentView setFrameSize:NSMakeSize(kColumnWidth, top - 8)];
  // The edge fade follows the clip view's bounds.
  [NSNotificationCenter.defaultCenter postNotificationName:NSViewBoundsDidChangeNotification
                                                    object:_scroll.contentView];

  NSMutableArray<NSView*>* loop = [NSMutableArray arrayWithObject:_back];
  for (XNWelcomeFeatureCard* card in _cards) [loop addObjectsFromArray:card.controls()];
  [loop addObject:_continue];
  for (NSUInteger i = 0; i < loop.count; ++i) loop[i].nextKeyView = loop[(i + 1) % loop.count];
  self.nextKeyView = _back;
}

// The Spaces a redirect can name, as Pathfinder lists them now (the import
// page can add some between two visits).
- (void)reloadSpaces {
  _spaces = XNPathfinderStore.shared.profiles;
  for (XNWelcomeRedirectRow* row in _rows) [self fillTargets:row.target];
  [self layoutCards];
}

- (void)fillTargets:(NSPopUpButton*)popup {
  NSString* selected = popup.selectedItem.representedObject;
  [popup removeAllItems];
  for (XNPathfinderProfile* space in _spaces) {
    NSMenuItem* item = [[NSMenuItem alloc] init];
    XNSetMenuItemIcon(item, space.glyph, space.name);
    item.representedObject = space.identifier;
    [popup.menu addItem:item];
    if ([space.identifier isEqualToString:selected]) [popup selectItem:item];
  }
}

- (void)viewDidUnhide {
  [super viewDidUnhide];
  [self reloadSpaces];
}

#pragma mark Actions

- (BOOL)acceptsFirstResponder { return YES; }

- (void)back:(id)sender { self.onBack(); }
- (void)next:(id)sender { self.onContinue(); }

- (void)toggled:(NSSwitch*)sender {
  if (sender == _enabled) [self updateAccessCheck];
  if (sender == _peek) _peekPicked = YES;
}

// The access check needs Pathfinder on; its row dims with it.
- (void)updateAccessCheck {
  const BOOL on = _enabled.state == NSControlStateValueOn;
  _accessCheck.enabled = on;
  _accessTitle.alphaValue = on ? 1 : 0.4;
}

- (void)archivePicked:(id)sender { _archivePicked = YES; }

- (void)addRow:(id)sender {
  if (_spaces.count < 2) return;
  XNWelcomeRedirectRow* row = [[XNWelcomeRedirectRow alloc] init];
  row.field.delegate = self;
  row.field.target = self;
  row.field.action = @selector(fieldCommitted:);
  row.remove.target = self;
  row.remove.action = @selector(removeRow:);
  [self fillTargets:row.target];
  [_redirectCard addSubview:row];
  [_rows addObject:row];
  [self layoutCards];
  [row scrollRectToVisible:row.bounds];
  [self.window makeFirstResponder:row.field];
}

- (void)removeRow:(NSButton*)sender {
  XNWelcomeRedirectRow* row = (XNWelcomeRedirectRow*)sender.superview;
  [self.window makeFirstResponder:self];
  [row removeFromSuperview];
  [_rows removeObjectIdenticalTo:row];
  [self layoutCards];
}

// Marks |row| when it holds something that is no site.
- (BOOL)validateRow:(XNWelcomeRedirectRow*)row {
  NSString* text = [row.field.stringValue stringByTrimmingCharactersInSet:
      NSCharacterSet.whitespaceAndNewlineCharacterSet];
  const BOOL invalid = text.length && !XNWelcomeRedirectHost(text);
  if (invalid != row.invalid) {
    row.invalid = invalid;
    [self layoutCards];
  }
  return !invalid;
}

- (void)fieldCommitted:(NSTextField*)field { [self validateRow:(XNWelcomeRedirectRow*)field.superview]; }

- (void)controlTextDidEndEditing:(NSNotification*)note {
  NSTextField* field = note.object;
  if ([field.superview isKindOfClass:XNWelcomeRedirectRow.class]) {
    [self validateRow:(XNWelcomeRedirectRow*)field.superview];
  }
}

- (void)controlTextDidChange:(NSNotification*)note {
  XNWelcomeRedirectRow* row = (XNWelcomeRedirectRow*)[note.object superview];
  if ([row isKindOfClass:XNWelcomeRedirectRow.class] && row.invalid) {
    row.invalid = NO;
    [self layoutCards];
  }
}

- (XNWelcomeRedirectRow*)editedRow {
  NSResponder* first = self.window.firstResponder;
  for (XNWelcomeRedirectRow* row in _rows) {
    if (first == row.field || (row.field.currentEditor && first == row.field.currentEditor)) return row;
  }
  return nil;
}

- (BOOL)endEditing {
  if (![self editedRow]) return NO;
  [self.window makeFirstResponder:self];
  return YES;
}

// Return in a site field commits it; it must not reach Continue.
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  XNWelcomeRedirectRow* row = [self editedRow];
  if (row && [event.charactersIgnoringModifiers isEqualToString:@"\r"]) {
    [self.window makeFirstResponder:self];
    [self validateRow:row];
    return YES;
  }
  return [super performKeyEquivalent:event];
}

- (BOOL)commit {
  [self endEditing];
  XNWelcomeRedirectRow* bad = nil;
  for (XNWelcomeRedirectRow* row in _rows) {
    if (!row.hidden && ![self validateRow:row] && !bad) bad = row;
  }
  [bad scrollRectToVisible:bad.bounds];
  return !bad;
}

#pragma mark Choices

- (BOOL)pathfinderEnabled { return _enabled.state == NSControlStateValueOn; }
- (BOOL)checkAccessAcrossProfiles { return _accessCheck.state == NSControlStateValueOn; }

- (NSArray<XNWelcomeRedirect*>*)redirects {
  NSMutableArray<XNWelcomeRedirect*>* redirects = [NSMutableArray array];
  if (_spaces.count < 2) return redirects;
  for (XNWelcomeRedirectRow* row in _rows) {
    NSString* host = XNWelcomeRedirectHost(row.field.stringValue);
    NSString* target = row.target.selectedItem.representedObject;
    if (!host || !target) continue;
    for (XNWelcomeRedirect* earlier in [redirects copy]) {
      if ([earlier.host isEqualToString:host]) [redirects removeObject:earlier];
    }
    [redirects addObject:[XNWelcomeRedirect redirectWithHost:host profileID:target]];
  }
  return redirects;
}

- (NSNumber*)archiveInterval {
  const NSInteger index = _archive.indexOfSelectedItem;
  return _archivePicked && index >= 0 ? XNArchiveIntervalChoices()[index] : nil;
}

- (NSNumber*)sidebarPeek { return _peekPicked ? @(_peek.state == NSControlStateValueOn) : nil; }

#pragma mark Reveal

- (BOOL)animating { return _example.animating; }

- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion {
  if (_example.reduceMotion != reduceMotion) {
    _example.reduceMotion = reduceMotion;
    [_example update];
  }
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
    [_accessCheck performClick:nil];
  } else {
    [_continue accessibilityPerformPress];
  }
}
@end
