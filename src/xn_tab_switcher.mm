// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_tab_switcher.h"

#include <algorithm>
#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

const NSInteger kXNTabSwitcherMaxTabs = 6;

namespace {

NSTimeInterval gShowDelay = 0.18;

constexpr NSEventModifierFlags kHoldMask =
    NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand;
constexpr CGFloat kMaxCardWidth = 208;
constexpr CGFloat kCardInset = 8;
constexpr CGFloat kTitleHeight = 18;
constexpr CGFloat kGap = 10;
constexpr CGFloat kPanelPadding = 14;
constexpr CGFloat kPanelRadius = 22;
constexpr CGFloat kThumbAspect = 0.625;  // 16:10.

CATransform3D CentredScale(NSView* view, CGFloat scale) {
  CGFloat cx = NSMidX(view.bounds), cy = NSMidY(view.bounds);
  return CATransform3DTranslate(
      CATransform3DScale(CATransform3DMakeTranslation(cx, cy, 0), scale, scale, 1), -cx, -cy, 0);
}

}  // namespace

// The page preview, aspect-filled, on a faint placeholder (resolved per
// appearance in -updateLayer).
@interface XNTabSwitcherThumbnail : NSView
@property(nonatomic, strong, nullable) NSImage* image;
@end

@implementation XNTabSwitcherThumbnail
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.cornerRadius = 8;
    self.layer.masksToBounds = YES;
    self.layer.contentsGravity = kCAGravityResizeAspectFill;
  }
  return self;
}
- (BOOL)wantsUpdateLayer {
  return YES;
}
- (void)updateLayer {
  self.layer.backgroundColor = [XNTheme textWithAlpha:0.07].CGColor;
  self.layer.contents = _image;
}
- (void)setImage:(NSImage*)image {
  _image = image;
  self.needsDisplay = YES;
}
@end

@interface XNTabSwitcherCard ()
@property(nonatomic, readwrite) BOOL selected;
@property(nonatomic, readwrite) XNFadingLabel* titleLabel;
- (instancetype)initWithTab:(XNTab*)tab width:(CGFloat)width tint:(nullable NSColor*)tint;
- (void)setThumbnail:(nullable NSImage*)image;
@end

@implementation XNTabSwitcherCard {
  XNTabSwitcherThumbnail* _thumbnail;
  NSImageView* _placeholderIcon;
}
@synthesize titleLabel = _titleLabel;

- (instancetype)initWithTab:(XNTab*)tab width:(CGFloat)width tint:(NSColor*)tint {
  const CGFloat thumbWidth = width - 2 * kCardInset;
  const CGFloat thumbHeight = std::round(thumbWidth * kThumbAspect);
  if ((self = [super initWithFrame:NSMakeRect(0, 0, width,
                                              thumbHeight + kTitleHeight + 3 * kCardInset)])) {
    _tab = tab;
    _selectionColor = tint ?: XNTheme.accent;
    self.cornerRadius = 14;
    self.hoverFillColor = [XNTheme textWithAlpha:0.06];
    _thumbnail = [[XNTabSwitcherThumbnail alloc]
        initWithFrame:NSMakeRect(kCardInset, kCardInset, thumbWidth, thumbHeight)];
    [self addSubview:_thumbnail];

    NSImage* favicon = tab.favicon;
    if (!favicon) {
      favicon = XNTheme.symbolPlaceholders
                    ? [XNTheme globePlaceholderWithSize:32]
                    : [XNTheme swatchWithColor:tab.faviconColor size:32 cornerRadius:8];
    }
    _placeholderIcon = [NSImageView imageViewWithImage:favicon];
    _placeholderIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
    _placeholderIcon.frame = NSMakeRect(NSMidX(_thumbnail.frame) - 16, NSMidY(_thumbnail.frame) - 16, 32, 32);
    [self addSubview:_placeholderIcon];

    const CGFloat titleY = NSMaxY(_thumbnail.frame) + kCardInset;
    NSImageView* icon = [NSImageView imageViewWithImage:favicon];
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    icon.frame = NSMakeRect(kCardInset + 2, titleY + 1, 16, 16);
    [self addSubview:icon];
    // Long titles fade out at the trailing edge (no "..."), like sidebar rows.
    XNFadingLabel* title = [[XNFadingLabel alloc] initWithText:tab.title.length ? tab.title : tab.url
                                                          font:[XNTheme fontOfSize:12.5 weight:NSFontWeightMedium]
                                                         color:XNTheme.primaryText];
    title.translatesAutoresizingMaskIntoConstraints = YES;
    _titleLabel = title;
    title.frame = NSMakeRect(NSMaxX(icon.frame) + 6, titleY, width - NSMaxX(icon.frame) - 6 - kCardInset,
                             kTitleHeight);
    [self addSubview:title];

    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityButtonRole;
    self.accessibilityLabel = title.stringValue;
  }
  return self;
}

- (void)setSelected:(BOOL)selected {
  _selected = selected;
  self.fillColor = selected ? [_selectionColor colorWithAlphaComponent:0.2] : nil;
  self.borderColor = selected ? _selectionColor : nil;
  self.borderWidth = selected ? 2.5 : 0;
  self.accessibilitySelected = selected;
}

- (void)setThumbnail:(NSImage*)image {
  _thumbnail.image = image;
  _placeholderIcon.hidden = image != nil;
}

- (BOOL)showsThumbnail {
  return _thumbnail.image != nil;
}

// The card takes every click inside it (its labels and images do not).
- (NSView*)hitTest:(NSPoint)point {
  return [super hitTest:point] ? self : nil;
}

@end

// Covers the window while the panel is up: a click outside the panel cancels.
@interface XNTabSwitcherOverlay : XNFlippedView
@property(nonatomic, copy) void (^onOutsideClick)(void);
@property(nonatomic, weak) NSView* panel;
@end

@implementation XNTabSwitcherOverlay
- (void)mouseDown:(NSEvent*)event {
  if (!NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], _panel.frame)) {
    _onOutsideClick();
  }
}
@end

@implementation XNTabSwitcher {
  __weak NSView* _host;
  id<XNBrowserModelProtocol> _Nullable (^_modelProvider)(void);
  // The engine the session's tabs came from: a commit for another one is dropped.
  __weak id<XNBrowserModelProtocol> _model;
  NSEventModifierFlags _hold;
  NSTimer* _showTimer;
  XNTabSwitcherOverlay* _overlay;
  NSMutableArray<XNTabSwitcherCard*>* _cards;
}

+ (NSTimeInterval)showDelay {
  return gShowDelay;
}

+ (void)setShowDelay:(NSTimeInterval)delay {
  gShowDelay = delay;
}

- (instancetype)initWithHostView:(NSView*)host
                   modelProvider:(id<XNBrowserModelProtocol> (^)(void))modelProvider {
  if ((self = [super init])) {
    _host = host;
    _modelProvider = [modelProvider copy];
    _tabs = @[];
    _cards = [NSMutableArray array];
  }
  return self;
}

- (NSView*)panel {
  return _overlay;
}

- (NSArray<XNTabSwitcherCard*>*)cards {
  return [_cards copy];
}

- (void)stepBy:(NSInteger)step event:(NSEvent*)event {
  if (!_active) {
    id<XNBrowserModelProtocol> model = _modelProvider();
    NSArray<XNTab*>* recent = model.store.recentTabs;
    if (recent.count < 2) {
      return;
    }
    _tabs = [recent subarrayWithRange:NSMakeRange(0, MIN(recent.count, (NSUInteger)kXNTabSwitcherMaxTabs))];
    _model = model;
    _hold = event.modifierFlags & kHoldMask;
    _selectedIndex = step > 0 ? 1 : (NSInteger)_tabs.count - 1;
    _active = YES;
    if (!_hold) {
      [self commit];
      return;
    }
    __weak XNTabSwitcher* weakSelf = self;
    _showTimer = [NSTimer timerWithTimeInterval:gShowDelay
                                        repeats:NO
                                          block:^(NSTimer*) {
                                            [weakSelf showPanel];
                                          }];
    [NSRunLoop.currentRunLoop addTimer:_showTimer forMode:NSRunLoopCommonModes];
    return;
  }
  const NSInteger n = (NSInteger)_tabs.count;
  _selectedIndex = ((_selectedIndex + step) % n + n) % n;
  if (_overlay) {
    [self updateSelection];
  } else {
    [self showPanel];  // A second press while held: no need to wait.
  }
}

- (BOOL)handleEvent:(NSEvent*)event {
  if (!_active) {
    return NO;
  }
  switch (event.type) {
    case NSEventTypeFlagsChanged:
      if ((event.modifierFlags & _hold) != _hold) {
        [self commit];
      }
      return NO;
    case NSEventTypeKeyUp:
      return YES;
    case NSEventTypeKeyDown:
      break;
    default:
      return NO;
  }
  switch (event.keyCode) {
    case 53:  // Esc.
      [self cancel];
      return YES;
    case 36:
    case 76:  // Return, Enter.
      [self commit];
      return YES;
    case 123:  // ←
      [self stepBy:-1 event:event];
      return YES;
    case 124:  // →
      [self stepBy:1 event:event];
      return YES;
  }
  XNKeyCombo* combo = [XNKeyCombo comboWithEvent:event];
  XNShortcutStore* store = XNShortcutStore.shared;
  XNKeyCombo* next = [store comboForCommand:@"tab.recent.next"];
  XNKeyCombo* previous = [store comboForCommand:@"tab.recent.previous"];
  XNKeyCombo* nextShifted =
      next ? [XNKeyCombo comboWithModifiers:next.modifiers | NSEventModifierFlagShift key:next.key] : nil;
  if (combo && [combo isEqual:next]) {
    [self stepBy:1 event:event];
  } else if (combo && ([combo isEqual:previous] || [combo isEqual:nextShifted])) {
    [self stepBy:-1 event:event];
  }
  return YES;  // Nothing else reaches the page while the switcher is up.
}

- (void)commit {
  if (!_active) {
    return;
  }
  XNTab* tab = _tabs[_selectedIndex];
  id<XNBrowserModelProtocol> model = _model;
  [self close];
  if (model && model == _modelProvider()) {
    [model selectTab:tab];
  }
}

- (void)cancel {
  [self close];
}

- (void)close {
  [_showTimer invalidate];
  _showTimer = nil;
  [_overlay removeFromSuperview];
  _overlay = nil;
  [_cards removeAllObjects];
  _active = NO;
  _tabs = @[];
}

#pragma mark Panel

- (void)showPanel {
  [_showTimer invalidate];
  _showTimer = nil;
  NSView* host = _host;
  if (!_active || _overlay || !host) {
    return;
  }
  _panelShowCount++;
  XNTabSwitcherOverlay* overlay = [[XNTabSwitcherOverlay alloc] initWithFrame:host.bounds];
  overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  __weak XNTabSwitcher* weakSelf = self;
  overlay.onOutsideClick = ^{
    [weakSelf cancel];
  };
  _overlay = overlay;

  const NSInteger n = (NSInteger)_tabs.count;
  const CGFloat room = NSWidth(host.bounds) - 48 - 2 * kPanelPadding - (n - 1) * kGap;
  const CGFloat cardWidth = std::floor(std::max<CGFloat>(96, std::min(kMaxCardWidth, room / n)));
  NSView* panel = [[NSView alloc] init];
  panel.wantsLayer = YES;
  XNGlassView* glass = [[XNGlassView alloc] init];
  glass.cornerRadius = kPanelRadius;
  XNFlippedView* content = [[XNFlippedView alloc] init];
  glass.contentView = content;
  NSSize cardSize = NSZeroSize;
  id<XNBrowserModelProtocol> model = _model;
  NSColor* spaceColor = _spaceColorProvider ? _spaceColorProvider() : nil;
  for (NSInteger i = 0; i < n; ++i) {
    XNTabSwitcherCard* card = [[XNTabSwitcherCard alloc] initWithTab:_tabs[i] width:cardWidth tint:spaceColor];
    cardSize = card.frame.size;
    card.frameOrigin = NSMakePoint(kPanelPadding + i * (cardWidth + kGap), kPanelPadding);
    card.onClick = ^(NSEvent*) {
      [weakSelf pickCardAtIndex:i];
    };
    [content addSubview:card];
    [_cards addObject:card];
    __weak XNTabSwitcherCard* weakCard = card;
    [model thumbnailForTab:_tabs[i]
                completion:^(NSImage* image) {
                  [weakCard setThumbnail:image];
                }];
  }
  const NSSize size = NSMakeSize(2 * kPanelPadding + n * cardWidth + (n - 1) * kGap,
                                 2 * kPanelPadding + cardSize.height);
  panel.frame = NSMakeRect(std::round(NSMidX(host.bounds) - size.width / 2),
                           std::round(NSMidY(host.bounds) - size.height / 2), size.width, size.height);
  panel.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin;
  glass.frame = panel.bounds;
  glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [self addShadowToPanel:panel];
  [panel addSubview:glass];
  [overlay addSubview:panel];
  overlay.panel = panel;
  panel.accessibilityElement = YES;
  panel.accessibilityRole = NSAccessibilityGroupRole;
  panel.accessibilityLabel = @"Recent Tabs";
  [host addSubview:overlay];
  [self updateSelection];

  // Appears like the command bar; Reduce Motion: a fade only.
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @0;
  fade.toValue = @1;
  fade.duration = 0.15;
  [panel.layer addAnimation:fade forKey:@"xn.switcher.fade"];
  if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    CABasicAnimation* scale = [CABasicAnimation animationWithKeyPath:@"transform"];
    scale.fromValue = [NSValue valueWithCATransform3D:CentredScale(panel, 0.96)];
    scale.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    scale.duration = 0.15;
    scale.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [panel.layer addAnimation:scale forKey:@"xn.switcher.scale"];
  }
}

// A soft shadow outside the glass only (it would show through the glass).
- (void)addShadowToPanel:(NSView*)panel {
  const CGFloat pad = 80;
  CALayer* shadow = [CALayer layer];
  shadow.frame = NSInsetRect(panel.bounds, -pad, -pad);
  CGPathRef round = CGPathCreateWithRoundedRect(CGRectMake(pad, pad, NSWidth(panel.bounds), NSHeight(panel.bounds)),
                                                kPanelRadius, kPanelRadius, nullptr);
  CGMutablePathRef outside = CGPathCreateMutable();
  CGPathAddRect(outside, nullptr, shadow.bounds);
  CGPathAddPath(outside, nullptr, round);
  CAShapeLayer* mask = [CAShapeLayer layer];
  mask.frame = shadow.bounds;
  mask.path = outside;
  mask.fillRule = kCAFillRuleEvenOdd;
  shadow.mask = mask;
  shadow.shadowPath = round;
  [panel.effectiveAppearance performAsCurrentDrawingAppearance:^{
    shadow.shadowColor = XNDynamicColor(XNRGBA(0, 0, 0, 0.25), XNRGBA(0, 0, 0, 0.5)).CGColor;
  }];
  shadow.shadowOpacity = 1;
  shadow.shadowRadius = 24;
  shadow.shadowOffset = CGSizeMake(0, -10);
  [panel.layer addSublayer:shadow];
  CGPathRelease(round);
  CGPathRelease(outside);
}

- (void)updateSelection {
  for (NSUInteger i = 0; i < _cards.count; ++i) {
    _cards[i].selected = (NSInteger)i == _selectedIndex;
  }
}

- (void)pickCardAtIndex:(NSInteger)index {
  if (_active && index < (NSInteger)_tabs.count) {
    _selectedIndex = index;
    [self commit];
  }
}

@end
