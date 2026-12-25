// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_search_menu.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

#include <algorithm>
#include <cmath>

namespace {

constexpr CGFloat kRowInset = 6;     // Menu padding around the rows.
constexpr CGFloat kRowPad = 9;       // Row padding.
constexpr CGFloat kMenuRadius = 20;
constexpr CGFloat kMenuMaxHeight = 430;

NSColor* White(CGFloat opacity) { return [NSColor colorWithWhite:1 alpha:opacity]; }
NSColor* Sky(CGFloat opacity) {
  return [NSColor colorWithSRGBRed:0.60 green:0.82 blue:1 alpha:opacity];
}

NSColor* CategoryColor(int category) {
  switch (category) {
    case 0: return [NSColor colorWithSRGBRed:0.48 green:0.86 blue:0.62 alpha:1];
    case 1: return [NSColor colorWithSRGBRed:1 green:0.80 blue:0.42 alpha:1];
    default: return [NSColor colorWithSRGBRed:1 green:0.55 blue:0.52 alpha:1];
  }
}

NSTextField* Text(NSString* text, NSFont* font, CGFloat alpha) {
  NSTextField* label = [NSTextField labelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  [label setAccessibilityElement:NO];
  return label;
}

NSTextField* Wrapping(NSString* text, NSFont* font, CGFloat alpha, CGFloat width) {
  NSTextField* label = [NSTextField wrappingLabelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  label.preferredMaxLayoutWidth = width;
  label.selectable = NO;
  [label setAccessibilityElement:NO];
  // fittingSize can stop a line short; measure the wrapped cell instead.
  [label setFrameSize:NSMakeSize(width, std::ceil([label.cell cellSizeForBounds:
      NSMakeRect(0, 0, width, CGFLOAT_MAX)].height))];
  return label;
}

bool ReduceMotion() { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

// Scale about |pivot| (fractions of the layer's bounds) for a layer-backed view.
CGAffineTransform ScaleAbout(CALayer* layer, CGPoint pivot, CGFloat scale) {
  const CGPoint anchor = layer.anchorPoint;
  return CGAffineTransformMake(scale, 0, 0, scale,
      (1 - scale) * (pivot.x - anchor.x) * NSWidth(layer.bounds),
      (1 - scale) * (pivot.y - anchor.y) * NSHeight(layer.bounds));
}

NSView* GlassBackground(NSRect frame, CGFloat radius, BOOL clear) {
  if (@available(macOS 26.0, *)) {
    NSGlassEffectView* glass = [[NSGlassEffectView alloc] initWithFrame:frame];
    glass.style = clear ? NSGlassEffectViewStyleClear : NSGlassEffectViewStyleRegular;
    glass.cornerRadius = radius;
    glass.wantsLayer = YES;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    [glass setAccessibilityElement:NO];
    return glass;
  }
  NSVisualEffectView* blur = [[NSVisualEffectView alloc] initWithFrame:frame];
  blur.material = NSVisualEffectMaterialHUDWindow;
  blur.state = NSVisualEffectStateActive;
  blur.wantsLayer = YES;
  blur.layer.cornerRadius = radius;
  return blur;
}

}  // namespace

NSString* XNWelcomeSearchCategoryText(int category) {
  static NSString* const kText[] = {
      @"A privacy-first search engine which doesn't profile or track you.",
      @"Transparent, but not privacy-focused. Offers better privacy than mainstream search engines.",
      @"A mainstream search engine which collects extensive personal data.",
  };
  return kText[std::clamp(category, 0, 2)];
}

NSString* XNWelcomeSearchCategoryName(int category) {
  static NSString* const kName[] = {@"Private", @"Partly private", @"Not private"};
  return kName[std::clamp(category, 0, 2)];
}

NSImageView* XNWelcomeSearchEngineLogo(NSString* keyword, CGFloat size) {
  NSString* path = XNWelcomeResourcePath(keyword, @"svg", @"SearchIcons");
  NSImage* image = path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
  NSImageView* logo = [NSImageView imageViewWithImage:image ?: [NSImage imageWithSystemSymbolName:@"magnifyingglass"
                                                                          accessibilityDescription:nil]];
  logo.imageScaling = NSImageScaleProportionallyUpOrDown;
  logo.frame = NSMakeRect(0, 0, size, size);
  logo.wantsLayer = YES;
  logo.layer.cornerRadius = std::round(size * 0.25);
  logo.layer.cornerCurve = kCACornerCurveContinuous;
  logo.layer.masksToBounds = YES;
  logo.layer.backgroundColor = White(0.1).CGColor;
  [logo setAccessibilityElement:NO];
  return logo;
}

// A small tinted capsule with the privacy status; Helium's full sentence as tooltip.
static NSView* SearchStatusPill(int category) {
  NSTextField* text = Text(XNWelcomeSearchCategoryName(category), [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold], 1);
  text.textColor = CategoryColor(category);
  // Measure the glyphs and leave slack for the label cell's own inset, so nothing clips.
  NSSize size = [text.stringValue sizeWithAttributes:@{NSFontAttributeName: text.font}];
  size.width = std::ceil(size.width) + 6;
  size.height = std::ceil(text.intrinsicContentSize.height);
  NSView* pill = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width + 12, 17)];
  pill.wantsLayer = YES;
  pill.layer.backgroundColor = [CategoryColor(category) colorWithAlphaComponent:0.16].CGColor;
  pill.layer.cornerRadius = 8.5;
  text.frame = NSMakeRect(6, (17 - size.height) / 2, size.width, size.height);
  [pill addSubview:text];
  pill.toolTip = XNWelcomeSearchCategoryText(category);
  return pill;
}

NSImage* XNWelcomeSearchCategoryIcon(int category, CGFloat size) {
  static NSString* const kSymbol[] = {@"checkmark.shield.fill", @"exclamationmark.shield.fill",
                                      @"xmark.shield.fill"};
  NSImage* image = [NSImage imageWithSystemSymbolName:kSymbol[std::clamp(category, 0, 2)]
                             accessibilityDescription:XNWelcomeSearchCategoryText(category)];
  NSImageSymbolConfiguration* config =
      [[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightSemibold]
          configurationByApplyingConfiguration:[NSImageSymbolConfiguration
                                                   configurationWithHierarchicalColor:CategoryColor(category)]];
  return [image imageWithSymbolConfiguration:config];
}

#pragma mark - Edge fade

@interface XNWelcomeEdgeFade : NSObject
@property(nonatomic, weak) NSScrollView* scroll;
@property(nonatomic) CGFloat length;
@property(nonatomic, strong) CAGradientLayer* mask;
- (void)update;
@end

@implementation XNWelcomeEdgeFade
- (void)update {
  NSScrollView* scroll = _scroll;
  if (!scroll) return;
  const NSRect visible = scroll.contentView.documentVisibleRect;
  const NSRect content = scroll.documentView.frame;
  const CGFloat height = std::max<CGFloat>(1, NSHeight(scroll.bounds));
  // Distance left to scroll past each edge, in a flipped document (top = minY).
  const BOOL flipped = scroll.documentView.isFlipped;
  const CGFloat aboveTop = flipped ? NSMinY(visible) - NSMinY(content) : NSMaxY(content) - NSMaxY(visible);
  const CGFloat belowBottom = flipped ? NSMaxY(content) - NSMaxY(visible) : NSMinY(visible) - NSMinY(content);
  const CGFloat top = std::clamp(aboveTop, 0.0, _length) / height;
  const CGFloat bottom = std::clamp(belowBottom, 0.0, _length) / height;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _mask.frame = scroll.layer.bounds;
  // NSScrollView's layer is flipped: the gradient runs top (0) to bottom (1).
  id clear = (__bridge id)NSColor.clearColor.CGColor;
  id solid = (__bridge id)NSColor.blackColor.CGColor;
  _mask.colors = @[top > 0 ? clear : solid, solid, solid, bottom > 0 ? clear : solid];
  _mask.locations = @[@0, @(std::max<CGFloat>(top, 0.001)), @(std::min<CGFloat>(1 - bottom, 0.999)), @1];
  [CATransaction commit];
}
- (void)changed:(NSNotification*)note { [self update]; }
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
@end

void XNWelcomeInstallEdgeFade(NSScrollView* scroll, CGFloat length) {
  scroll.wantsLayer = YES;
  XNWelcomeEdgeFade* fade = [[XNWelcomeEdgeFade alloc] init];
  fade.scroll = scroll;
  fade.length = length;
  fade.mask = [CAGradientLayer layer];
  fade.mask.startPoint = CGPointMake(0.5, 0);
  fade.mask.endPoint = CGPointMake(0.5, 1);
  scroll.layer.mask = fade.mask;
  scroll.contentView.postsBoundsChangedNotifications = YES;
  scroll.postsFrameChangedNotifications = YES;
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserver:fade selector:@selector(changed:) name:NSViewBoundsDidChangeNotification
               object:scroll.contentView];
  [center addObserver:fade selector:@selector(changed:) name:NSViewFrameDidChangeNotification object:scroll];
  static char kFadeKey;
  objc_setAssociatedObject(scroll, &kFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [fade update];
}

#pragma mark - Menu

@interface XNWelcomeSearchMenuRow : XNWelcomeAction
@property(nonatomic, copy) NSString* keyword;
@property(nonatomic) BOOL selected;
@property(nonatomic, copy) void (^onKey)(NSEvent* event);
@end

@implementation XNWelcomeSearchMenuRow {
  CALayer* _fill;
  NSImageView* _check;
}

- (instancetype)initWithWidth:(CGFloat)width engine:(NSDictionary*)engine {
  const int category = [engine[@"category"] intValue];
  const CGFloat textX = kRowPad + 40, textWidth = width - textX - kRowPad - 22;
  NSTextField* name = Text(engine[@"name"], [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold], 1);
  NSTextField* desc = Wrapping(engine[@"desc"], [NSFont systemFontOfSize:11.5], 0.64, textWidth);
  const CGFloat nameHeight = name.intrinsicContentSize.height;
  const CGFloat height = kRowPad + nameHeight + 2 + NSHeight(desc.frame) + kRowPad;
  if ((self = [super initWithFrame:NSMakeRect(0, 0, width, height)])) {
    _keyword = engine[@"keyword"];
    self.accessibilityRole = NSAccessibilityMenuItemRole;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@. %@ %@", engine[@"name"],
                               XNWelcomeSearchCategoryText(category), engine[@"desc"]];
    _fill = [CALayer layer];
    _fill.frame = self.bounds;
    _fill.cornerRadius = 13;
    _fill.cornerCurve = kCACornerCurveContinuous;
    [self.layer addSublayer:_fill];
    NSImageView* logo = XNWelcomeSearchEngineLogo(engine[@"keyword"], 28);
    [logo setFrameOrigin:NSMakePoint(kRowPad + 2, height - kRowPad - 28 - 1)];
    [self addSubview:logo];
    // Glyph width plus slack for the label cell's inset; intrinsic size alone clipped the last letters.
    const CGFloat nameWidth = std::ceil([name.stringValue sizeWithAttributes:@{NSFontAttributeName: name.font}].width) + 6;
    name.frame = NSMakeRect(textX, height - kRowPad - nameHeight, nameWidth, nameHeight);
    [self addSubview:name];
    NSView* pill = SearchStatusPill(category);
    [pill setFrameOrigin:NSMakePoint(NSMaxX(name.frame) + 7, NSMidY(name.frame) - NSHeight(pill.frame) / 2)];
    [self addSubview:pill];
    [desc setFrameOrigin:NSMakePoint(textX, NSMinY(name.frame) - 2 - NSHeight(desc.frame))];
    [self addSubview:desc];
    _check = [NSImageView imageViewWithImage:
        [[NSImage imageWithSystemSymbolName:@"checkmark" accessibilityDescription:nil]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12
                                                                                         weight:NSFontWeightBold]]];
    _check.contentTintColor = Sky(1);
    _check.frame = NSMakeRect(width - kRowPad - 16, height - kRowPad - 17, 16, 16);
    [self addSubview:_check];
    [self refresh];
  }
  return self;
}

- (void)setSelected:(BOOL)selected {
  _selected = selected;
  self.accessibilityValue = selected ? @"selected" : @"";
  _check.hidden = !selected;
  [self refresh];
}

- (void)refresh {
  [CATransaction begin];
  [CATransaction setAnimationDuration:0.12];
  _fill.backgroundColor = (self.hovered ? White(self.trackingPress ? 0.14 : 0.1)
                           : _selected ? Sky(0.1) : NSColor.clearColor).CGColor;
  [CATransaction commit];
}

- (void)keyDown:(NSEvent*)event {
  if (_onKey) _onKey(event);
  else [super keyDown:event];
}
@end

@interface XNWelcomeSearchMenuCatcher : NSView
@property(nonatomic, copy) void (^onClick)(void);
@end
@implementation XNWelcomeSearchMenuCatcher
- (NSView*)hitTest:(NSPoint)point { return NSPointInRect([self convertPoint:point fromView:self.superview], self.bounds) ? self : nil; }
- (void)mouseDown:(NSEvent*)event { if (_onClick) _onClick(); }
@end

@interface XNWelcomeSearchMenuList : NSView
@end
@implementation XNWelcomeSearchMenuList
- (BOOL)isFlipped { return YES; }
@end

@implementation XNWelcomeSearchMenu {
  NSArray<NSDictionary*>* _engines;
  NSView* _surface;
  NSView* _glass;
  NSImageView* _icon;  // The chosen engine's logo.
  NSTextField* _name;
  XNWelcomeSearchMenuCatcher* _catcher;
  NSView* _panel;
  NSArray<XNWelcomeSearchMenuRow*>* _rows;
  BOOL _closing;
}

- (instancetype)initWithFrame:(NSRect)frame engines:(NSArray<NSDictionary*>*)engines selected:(NSString*)keyword {
  if ((self = [super initWithFrame:frame])) {
    _engines = [engines copy];
    self.accessibilityRole = NSAccessibilityPopUpButtonRole;
    self.accessibilityLabel = @"Search engine";
    _surface = [[NSView alloc] initWithFrame:self.bounds];
    _surface.wantsLayer = YES;
    [self addSubview:_surface];
    _glass = GlassBackground(self.bounds, 12, YES);
    _glass.alphaValue = 0.34;
    [_surface addSubview:_glass];
    _icon = XNWelcomeSearchEngineLogo(@"", 20);
    [_icon setFrameOrigin:NSMakePoint(10, (NSHeight(frame) - 20) / 2)];
    [_surface addSubview:_icon];
    _name = Text(@"", [NSFont systemFontOfSize:14 weight:NSFontWeightMedium], 1);
    _name.frame = NSMakeRect(38, (NSHeight(frame) - 18) / 2, NSWidth(frame) - 70, 18);
    [_surface addSubview:_name];
    NSImageView* chevron = [NSImageView imageViewWithImage:
        [[NSImage imageWithSystemSymbolName:@"chevron.up.chevron.down" accessibilityDescription:nil]
            imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:11
                                                                                         weight:NSFontWeightSemibold]]];
    chevron.contentTintColor = White(0.7);
    chevron.frame = NSMakeRect(NSWidth(frame) - 28, (NSHeight(frame) - 16) / 2, 16, 16);
    [_surface addSubview:chevron];
    self.target = self;
    self.action = @selector(toggle:);
    self.selectedKeyword = keyword;
  }
  return self;
}

- (NSDictionary*)engineFor:(NSString*)keyword {
  for (NSDictionary* e in _engines) {
    if ([e[@"keyword"] isEqual:keyword]) return e;
  }
  return _engines.firstObject;
}

- (void)setSelectedKeyword:(NSString*)keyword {
  NSDictionary* engine = [self engineFor:keyword];
  _selectedKeyword = [engine[@"keyword"] copy];
  _icon.image = XNWelcomeSearchEngineLogo(_selectedKeyword, 20).image;
  _name.stringValue = engine[@"name"];
  self.accessibilityValue = engine[@"name"];
  for (XNWelcomeSearchMenuRow* row in _rows) row.selected = [row.keyword isEqual:_selectedKeyword];
}

- (BOOL)isOpen { return _panel != nil && !_closing; }

- (void)toggle:(id)sender {
  if (self.isOpen) [self close];
  else [self open];
}

- (void)refresh {
  const BOOL down = self.hovered && self.trackingPress, over = self.hovered || self.isOpen;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = down ? 0.11 : 0.19;
    self->_glass.animator.alphaValue = down ? 0.28 : over ? 0.44 : 0.34;
  }];
  if (ReduceMotion()) return;
  CALayer* layer = _surface.layer;
  CABasicAnimation* motion = [CABasicAnimation animationWithKeyPath:@"transform"];
  motion.fromValue = [NSValue valueWithCATransform3D:(layer.presentationLayer ?: layer).transform];
  motion.duration = down ? 0.11 : 0.19;
  motion.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  layer.affineTransform = ScaleAbout(layer, CGPointMake(0.5, 0.5), down ? 0.97 : over ? 1.012 : 1);
  [layer addAnimation:motion forKey:@"press"];
}

- (void)keyDown:(NSEvent*)event {
  NSString* key = event.charactersIgnoringModifiers;
  if ([key isEqualToString:@"\r"] || [key isEqualToString:@" "] ||
      (key.length && ([key characterAtIndex:0] == NSDownArrowFunctionKey ||
                      [key characterAtIndex:0] == NSUpArrowFunctionKey))) {
    [self open];
  } else {
    [super keyDown:event];
  }
}

// The menu grows out of the control on a spring; the rows follow one by one.
- (void)open {
  NSView* host = _host;
  if (!host || self.isOpen) return;
  if (_panel) [self tearDown];
  const NSRect button = [host convertRect:self.bounds fromView:self];
  const CGFloat width = std::max<CGFloat>(NSWidth(button) + 150, 400);

  XNWelcomeSearchMenuList* list = [[XNWelcomeSearchMenuList alloc] initWithFrame:NSZeroRect];
  NSMutableArray<XNWelcomeSearchMenuRow*>* rows = [NSMutableArray array];
  CGFloat y = kRowInset;
  __weak XNWelcomeSearchMenu* weakSelf = self;
  for (NSDictionary* engine in _engines) {
    XNWelcomeSearchMenuRow* row = [[XNWelcomeSearchMenuRow alloc] initWithWidth:width - 2 * kRowInset engine:engine];
    [row setFrameOrigin:NSMakePoint(kRowInset, y)];
    row.selected = [row.keyword isEqual:_selectedKeyword];
    row.target = self;
    row.action = @selector(pick:);
    row.onKey = ^(NSEvent* event) { [weakSelf rowKey:event]; };
    [list addSubview:row];
    [rows addObject:row];
    y += NSHeight(row.frame) + 2;
  }
  _rows = rows;
  [list setFrameSize:NSMakeSize(width, y + kRowInset - 2)];
  const CGFloat height = std::min(NSHeight(list.frame), kMenuMaxHeight);
  // Centre the menu on the control, kept inside the host.
  NSRect frame = NSMakeRect(NSMinX(button) - 10, NSMidY(button) - height / 2, width, height);
  frame.origin.y = std::clamp(frame.origin.y, 30.0, NSHeight(host.bounds) - height - 30);
  frame.origin.x = std::clamp(frame.origin.x, 20.0, NSWidth(host.bounds) - width - 20);

  _catcher = [[XNWelcomeSearchMenuCatcher alloc] initWithFrame:host.bounds];
  _catcher.onClick = ^{ [weakSelf close]; };
  [host addSubview:_catcher];
  _panel = [[NSView alloc] initWithFrame:frame];
  _panel.wantsLayer = YES;
  // AppKit owns a view's layer shadow: set it through NSShadow.
  NSShadow* shadow = [[NSShadow alloc] init];
  shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.35];
  shadow.shadowBlurRadius = 24;
  shadow.shadowOffset = NSMakeSize(0, -8);
  _panel.shadow = shadow;
  [_panel addSubview:GlassBackground(_panel.bounds, kMenuRadius, NO)];
  NSView* tint = [[NSView alloc] initWithFrame:_panel.bounds];
  tint.wantsLayer = YES;
  tint.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.18].CGColor;
  tint.layer.cornerRadius = kMenuRadius;
  tint.layer.cornerCurve = kCACornerCurveContinuous;
  [_panel addSubview:tint];
  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:_panel.bounds];
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.scrollerStyle = NSScrollerStyleOverlay;
  scroll.autohidesScrollers = YES;
  scroll.documentView = list;
  [_panel addSubview:scroll];
  [host addSubview:_panel];
  for (XNWelcomeSearchMenuRow* row in rows) {
    if (row.selected) [row scrollRectToVisible:NSInsetRect(row.bounds, 0, -kRowInset)];
  }
  XNWelcomeInstallEdgeFade(scroll, 22);
  [self refresh];

  const CGPoint pivot = CGPointMake((NSMidX(button) - NSMinX(frame)) / width,
                                    std::clamp((NSMidY(button) - NSMinY(frame)) / height, 0.0, 1.0));
  CALayer* layer = _panel.layer;
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @0;
  fade.duration = 0.16;
  [layer addAnimation:fade forKey:@"open.fade"];
  if (!ReduceMotion()) {
    CASpringAnimation* grow = [CASpringAnimation animationWithKeyPath:@"transform"];
    grow.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(
        CGAffineTransformScale(ScaleAbout(layer, pivot, 0.86), 1, 0.9))];
    grow.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    grow.mass = 1;
    grow.stiffness = 320;
    grow.damping = 26;
    grow.duration = grow.settlingDuration;
    [layer addAnimation:grow forKey:@"open.grow"];
    const CFTimeInterval now = [layer convertTime:CACurrentMediaTime() fromLayer:nil];
    NSInteger i = 0;
    for (XNWelcomeSearchMenuRow* row in rows) {
      CAAnimationGroup* group = [CAAnimationGroup animation];
      CABasicAnimation* appear = [CABasicAnimation animationWithKeyPath:@"opacity"];
      appear.fromValue = @0;
      appear.toValue = @1;
      CABasicAnimation* slide = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
      slide.fromValue = @(-6);
      slide.toValue = @0;
      group.animations = @[appear, slide];
      group.duration = 0.22;
      group.beginTime = now + 0.04 + 0.025 * i++;
      group.fillMode = kCAFillModeBackwards;
      group.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
      [row.layer addAnimation:group forKey:@"open.row"];
    }
  }
  for (XNWelcomeSearchMenuRow* row in rows) {
    if (row.selected) [self.window makeFirstResponder:row];
  }
}

- (BOOL)close {
  if (!self.isOpen) return NO;
  _closing = YES;
  NSView* panel = _panel;
  CALayer* layer = panel.layer;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{ [self tearDown]; }];
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.toValue = @0;
  fade.duration = 0.14;
  fade.fillMode = kCAFillModeForwards;
  fade.removedOnCompletion = NO;
  [layer addAnimation:fade forKey:@"close.fade"];
  if (!ReduceMotion()) {
    CABasicAnimation* shrink = [CABasicAnimation animationWithKeyPath:@"transform"];
    shrink.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(
        ScaleAbout(layer, CGPointMake(0.5, 0.5), 0.96))];
    shrink.duration = 0.14;
    shrink.fillMode = kCAFillModeForwards;
    shrink.removedOnCompletion = NO;
    shrink.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    [layer addAnimation:shrink forKey:@"close.shrink"];
  }
  [CATransaction commit];
  [_catcher removeFromSuperview];
  _catcher = nil;
  [self.window makeFirstResponder:self];
  [self refresh];
  return YES;
}

- (void)tearDown {
  [_panel removeFromSuperview];
  _panel = nil;
  _rows = nil;
  _closing = NO;
}

- (void)pick:(XNWelcomeSearchMenuRow*)row {
  self.selectedKeyword = row.keyword;
  if (_onChange) _onChange();
  // Let the row's press show before the menu folds away.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [self close];
  });
}

- (void)rowKey:(NSEvent*)event {
  NSString* key = event.charactersIgnoringModifiers;
  const unichar c = key.length ? [key characterAtIndex:0] : 0;
  NSInteger index = [_rows indexOfObjectIdenticalTo:(XNWelcomeSearchMenuRow*)self.window.firstResponder];
  if (c == NSDownArrowFunctionKey || c == NSUpArrowFunctionKey) {
    const NSInteger next = std::clamp<NSInteger>(index + (c == NSDownArrowFunctionKey ? 1 : -1), 0,
                                                 (NSInteger)_rows.count - 1);
    [self.window makeFirstResponder:_rows[next]];
    [_rows[next] scrollRectToVisible:NSInsetRect(_rows[next].bounds, 0, -kRowInset)];
  } else if ((c == '\r' || c == ' ') && index != NSNotFound) {
    [_rows[index] accessibilityPerformPress];
  } else if (c == 0x1b) {
    [self close];
  }
}
@end
