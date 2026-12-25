// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"

#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#include "chrome/browser/ui/cocoa/xenon/xn_welcome_water.h"

namespace {
constexpr NSInteger kColumns = 4;
constexpr CGFloat kTile = 78;
constexpr CGFloat kLinkOpacity = 0.78;
constexpr double kPressDuration = 0.11;

struct App {
  NSString* identifier;
  NSString* title;
  CGFloat iconSize;
  NSString* url;  // What the favorite opens.
};

[[clang::no_destroy]] const App kApps[] = {
    {@"gmail", @"Gmail", 38, @"https://mail.google.com/"},
    {@"calendar", @"Calendar", 37, @"https://calendar.google.com/"},
    {@"drive", @"Drive", 40, @"https://drive.google.com/"},
    {@"youtube", @"YouTube", 42, @"https://www.youtube.com/"},
    {@"slack", @"Slack", 38, @"https://app.slack.com/"},
    {@"notion", @"Notion", 40, @"https://www.notion.so/"},
    {@"figma", @"Figma", 42, @"https://www.figma.com/"},
    {@"github", @"GitHub", 39, @"https://github.com/"},
    {@"instagram", @"Instagram", 38, @"https://www.instagram.com/"},
    {@"chatgpt", @"ChatGPT", 40, @"https://chatgpt.com/"},
    {@"claude", @"Claude", 41, @"https://claude.ai/"},
    {@"whatsapp", @"WhatsApp", 40, @"https://web.whatsapp.com/"},
};

NSColor* White(CGFloat opacity) {
  return [NSColor colorWithWhite:1 alpha:opacity];
}

NSColor* Sky(CGFloat opacity) {
  return [NSColor colorWithSRGBRed:0.60 green:0.82 blue:1 alpha:opacity];
}

NSTextField* Label(NSView* parent, NSString* text, NSFont* font,
                   CGFloat alpha, NSRect frame, NSTextAlignment alignment = NSTextAlignmentCenter) {
  NSTextField* label = [NSTextField labelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  label.alignment = alignment;
  label.frame = frame;
  [parent addSubview:label];
  return label;
}

}  // namespace

NSString* XNWelcomeResourcePath(NSString* name, NSString* type, NSString* folder) {
  NSString* directory = folder ? [@"Welcome" stringByAppendingPathComponent:folder] : @"Welcome";
  // In component builds this class lives in a dylib, but the assets are
  // still bundled in the browser framework. Standalone uses the app bundle.
  static NSBundle* resources;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSBundle* app = NSBundle.mainBundle;
    NSBundle* owner = [NSBundle bundleForClass:XNWelcomeAction.class];
    for (NSBundle* bundle in @[owner, app]) {
      if ([bundle pathForResource:@"Welcome" ofType:nil]) {
        resources = bundle;
        return;
      }
    }
    NSString* frameworks = app.privateFrameworksPath;
    for (NSString* entry in [NSFileManager.defaultManager contentsOfDirectoryAtPath:frameworks error:nil]) {
      if (![entry.pathExtension isEqual:@"framework"]) continue;
      NSBundle* bundle = [NSBundle bundleWithPath:[frameworks stringByAppendingPathComponent:entry]];
      if ([bundle pathForResource:@"Welcome" ofType:nil]) {
        resources = bundle;
        return;
      }
    }
  });
  return [resources pathForResource:name ofType:type inDirectory:directory];
}

void XNWelcomeRegisterFonts(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (NSString* face in @[ @"Poppins-Regular", @"Poppins-Medium", @"Poppins-SemiBold" ]) {
      NSString* path = XNWelcomeResourcePath(face, @"ttf", @"Fonts");
      if (path) {
        CTFontManagerRegisterFontsForURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                         kCTFontManagerScopeProcess, nullptr);
      }
    }
  });
}

@implementation XNWelcomeAction {
  BOOL _keyboardFocused;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.focusRingType = NSFocusRingTypeNone;
    [self setAccessibilityElement:YES];
    self.accessibilityRole = NSAccessibilityButtonRole;
    self.enabled = YES;
    [self addTrackingArea:[[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow |
                     NSTrackingInVisibleRect | NSTrackingEnabledDuringMouseDrag
               owner:self userInfo:nil]];
  }
  return self;
}

- (void)setEnabled:(BOOL)enabled {
  if (_enabled == enabled) return;
  _enabled = enabled;
  self.accessibilityEnabled = enabled;
  [self.window invalidateCursorRectsForView:self];
}
- (void)resetCursorRects {
  if (_enabled) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (NSView*)hitTest:(NSPoint)point {
  return _enabled && [super hitTest:point] ? self : nil;
}
- (void)refresh {}
- (BOOL)hovered { return _enabled && (_pointerInside || _keyboardFocused); }
- (void)setPointerInside:(BOOL)inside {
  if (_pointerInside == inside) return;
  _pointerInside = inside;
  [self refresh];
}
- (void)mouseEntered:(NSEvent*)event { self.pointerInside = YES; }
- (void)mouseExited:(NSEvent*)event { self.pointerInside = NO; }
- (BOOL)containsPoint:(NSPoint)point {
  return [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:8 yRadius:8] containsPoint:point];
}
- (void)mouseDown:(NSEvent*)event {
  _keyboardFocused = NO;
  _trackingPress = _enabled;
  _pointerInside = YES;
  [self refresh];
}
- (void)mouseUp:(NSEvent*)event {
  const BOOL tracking = _trackingPress;
  _trackingPress = NO;
  NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
  _pointerInside = [self containsPoint:point];
  if (tracking && _pointerInside) [self accessibilityPerformPress];
  [self refresh];
}
- (BOOL)accessibilityPerformPress {
  return _enabled && !self.hiddenOrHasHiddenAncestor && [NSApp sendAction:self.action to:self.target from:self];
}
- (BOOL)acceptsFirstResponder { return _enabled; }
// Keyboard navigation uses the existing hover treatment without an outer ring.
- (BOOL)becomeFirstResponder {
  if (![super becomeFirstResponder]) return NO;
  _keyboardFocused = NSApp.currentEvent.type == NSEventTypeKeyDown;
  if (_keyboardFocused) [self refresh];
  return YES;
}
- (BOOL)resignFirstResponder {
  if (![super resignFirstResponder]) return NO;
  if (_keyboardFocused) {
    _keyboardFocused = NO;
    [self refresh];
  }
  return YES;
}
- (void)keyDown:(NSEvent*)event {
  if ([event.charactersIgnoringModifiers isEqualToString:@" "] && !event.isARepeat) {
    [self accessibilityPerformPress];
  } else {
    [super keyDown:event];
  }
}
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  if (self.defaultAction && [event.charactersIgnoringModifiers isEqualToString:@"\r"] &&
      !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) {
    return [self accessibilityPerformPress];
  }
  return [super performKeyEquivalent:event];
}
@end

@interface XNWelcomeAppTile : XNWelcomeAction
@property(nonatomic) BOOL picked;
- (instancetype)initWithFrame:(NSRect)frame app:(const App&)app;
@end

@implementation XNWelcomeAppTile {
  CAGradientLayer* _face;
  NSImageView* _badge;
}

- (instancetype)initWithFrame:(NSRect)frame app:(const App&)app {
  if ((self = [super initWithFrame:frame])) {
    self.identifier = app.identifier;
    self.accessibilityRole = NSAccessibilityCheckBoxRole;
    self.accessibilityLabel = app.title;
    const CGFloat center = NSMidX(self.bounds);
    NSView* surface = [[NSView alloc] initWithFrame:
        NSMakeRect(center - kTile / 2, NSHeight(frame) - kTile, kTile, kTile)];
    surface.wantsLayer = YES;
    [self addSubview:surface];
    _face = [CAGradientLayer layer];
    _face.frame = surface.bounds;
    _face.cornerRadius = 22;
    _face.cornerCurve = kCACornerCurveContinuous;
    _face.startPoint = CGPointMake(0.38, 1);
    _face.endPoint = CGPointMake(0.62, 0);
    _face.colors = @[(__bridge id)White(0.11).CGColor, (__bridge id)White(0.035).CGColor];
    [surface.layer addSublayer:_face];

    NSString* path = XNWelcomeResourcePath(app.identifier, @"svg", @"AppIcons");
    NSImage* icon = [[NSImage alloc] initWithContentsOfFile:path];
    NSAssert(icon.isValid, @"Missing app artwork for %@", app.title);
    NSImageView* mark = [NSImageView imageViewWithImage:icon];
    mark.imageScaling = NSImageScaleProportionallyUpOrDown;
    mark.frame = NSInsetRect(surface.bounds, (kTile - app.iconSize) / 2, (kTile - app.iconSize) / 2);
    [mark setAccessibilityElement:NO];
    [surface addSubview:mark];
    NSTextField* caption = Label(self, app.title, [NSFont systemFontOfSize:13 weight:NSFontWeightMedium], 0.92,
                                 NSMakeRect(0, 0, NSWidth(frame), 18));
    [caption setAccessibilityElement:NO];

    NSImage* check = [NSImage imageWithSystemSymbolName:@"checkmark.circle.fill" accessibilityDescription:nil];
    _badge = [NSImageView imageViewWithImage:check];
    _badge.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:18 weight:NSFontWeightBold];
    _badge.contentTintColor = Sky(1);
    _badge.frame = NSMakeRect(NSMaxX(surface.frame) - 16, NSMaxY(surface.frame) - 17, 22, 22);
    _badge.wantsLayer = YES;
    _badge.layer.cornerRadius = 11;
    _badge.layer.backgroundColor = [NSColor colorWithSRGBRed:0.10 green:0.16 blue:0.29 alpha:1].CGColor;
    [_badge setAccessibilityElement:NO];
    [self addSubview:_badge];
    self.picked = NO;
  }
  return self;
}

- (void)setPicked:(BOOL)picked {
  _picked = picked;
  self.accessibilityValue = @(picked);
  _badge.hidden = !picked;
  if (picked && self.window && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    CABasicAnimation* appear = [CABasicAnimation animationWithKeyPath:@"opacity"];
    appear.fromValue = @0;
    appear.duration = 0.14;
    [_badge.layer addAnimation:appear forKey:@"select"];
  }
  [self refresh];
}

- (void)refresh {
  const BOOL over = self.hovered, down = over && self.trackingPress;
  [CATransaction begin];
  [CATransaction setAnimationDuration:0.14];
  _face.borderWidth = _picked ? 1.6 : 0.8;
  _face.borderColor = (_picked ? Sky(0.98) : White(over ? 0.46 : 0.17)).CGColor;
  _face.backgroundColor = (_picked ? Sky(over ? 0.29 : 0.21) : White(over ? 0.13 : 0.018)).CGColor;
  [CATransaction commit];
  if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    const CGFloat scale = down ? 0.94 : over ? 1.035 : 1;
    CALayer* tile = _face.superlayer;
    const CGPoint anchor = tile.anchorPoint;
    CGAffineTransform target = CGAffineTransformMake(scale, 0, 0, scale,
        (1 - scale) * (0.5 - anchor.x) * kTile, (1 - scale) * (0.5 - anchor.y) * kTile);
    CABasicAnimation* animation = [CABasicAnimation animationWithKeyPath:@"transform"];
    animation.fromValue = [NSValue valueWithCATransform3D:(tile.presentationLayer ?: tile).transform];
    animation.duration = down ? 0.08 : 0.16;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    tile.affineTransform = target;
    [tile addAnimation:animation forKey:@"press"];
  }
}
@end

@implementation XNWelcomeNavigationButton {
  NSView* _surface;
  NSView* _glass;
  NSTextField* _label;
  NSBezierPath* _hitArea;
  NSSize _padding;
  CGFloat _radius;
  CGFloat _glassOpacity;
  BOOL _holding, _pressed, _raised;
}

- (instancetype)initWithTitle:(NSString*)title style:(XNWelcomeButtonStyle)style {
  if ((self = [super initWithFrame:NSZeroRect])) {
    const BOOL start = style == XNWelcomeButtonStart;
    const BOOL link = style == XNWelcomeButtonLink;
    const CGFloat size = start ? 14 : 12;
    self.defaultAction = !link;
    _padding = link ? NSMakeSize(10, 9) : NSMakeSize(1.5 * size, 0.75 * size);
    _radius = start ? 12 : 10;
    _glassOpacity = start ? 0.34 : 0.25;
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _surface = [[NSView alloc] initWithFrame:NSZeroRect];
    _surface.wantsLayer = YES;
    [self addSubview:_surface];
    if (@available(macOS 26.0, *)) {
      if (!link) {
        NSGlassEffectView* glass = [[NSGlassEffectView alloc] initWithFrame:NSZeroRect];
        glass.style = NSGlassEffectViewStyleClear;
        glass.wantsLayer = YES;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.cornerRadius = _radius;
        glass.alphaValue = _glassOpacity;
        [glass setAccessibilityElement:NO];
        [_surface addSubview:glass];
        _glass = glass;
      }
    }
    NSFont* font = [NSFont fontWithName:@"Poppins-Regular" size:size] ?: [NSFont systemFontOfSize:size];
    _label = Label(_surface, @"", font, 1, NSZeroRect);
    _label.alphaValue = link ? kLinkOpacity : 1;
    [_label setAccessibilityElement:NO];
    [self setTitle:title];
  }
  return self;
}

- (void)setTitle:(NSString*)title {
  self.accessibilityLabel = title;
  _label.stringValue = self.defaultAction ? [title stringByAppendingString:@" →"] : title;
  const NSSize text = _label.intrinsicContentSize;
  [self setFrameSize:NSMakeSize(text.width + 2 * _padding.width, text.height + 2 * _padding.height)];
  _surface.frame = self.bounds;
  _glass.frame = self.bounds;
  _label.frame = NSInsetRect(self.bounds, _padding.width, _padding.height);
  _hitArea = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:_radius yRadius:_radius];
}

- (BOOL)containsPoint:(NSPoint)point { return [_hitArea containsPoint:point]; }

- (void)pulseGlass {
  // Add to the current glass opacity so hover and press still work during the reveal.
  CAKeyframeAnimation* pulse = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
  pulse.additive = YES;
  pulse.values = @[@0, @0.30, @0];
  pulse.keyTimes = @[@0, @0.32, @1];
  pulse.timingFunctions = @[
    [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
    [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]
  ];
  pulse.duration = 0.80;
  [_glass.layer addAnimation:pulse forKey:@"glassPulse"];
}

// Let quick clicks and Return complete the downstroke before easing back.
- (BOOL)accessibilityPerformPress {
  if (!self.enabled || self.hiddenOrHasHiddenAncestor || _holding) return NO;
  _holding = YES;
  [self refresh];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kPressDuration * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    self->_holding = NO;
    [self refresh];
  });
  return [super accessibilityPerformPress];
}

- (void)refresh {
  const BOOL pressed = _holding || (self.trackingPress && self.hovered);
  const BOOL raised = !pressed && self.hovered;
  if (pressed == _pressed && raised == _raised) return;
  _pressed = pressed;
  _raised = raised;

  const double duration = pressed ? kPressDuration : 0.19;
  CAMediaTimingFunction* timing = [CAMediaTimingFunction functionWithName:
      pressed ? kCAMediaTimingFunctionEaseInEaseOut : kCAMediaTimingFunctionEaseOut];
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = duration;
    context.timingFunction = timing;
    if (self->_glass) {
      self->_glass.animator.alphaValue = self->_glassOpacity + (pressed ? -0.05 : raised ? 0.07 : 0);
    } else {
      self->_label.animator.alphaValue = pressed ? 0.6 : raised ? 1 : kLinkOpacity;
    }
  }];

  // The hit target stays put. Start each new movement at the displayed
  // position, even if the previous hover or press is still in flight.
  CALayer* layer = _surface.layer;
  const BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  const CGFloat scale = reduce ? 1 : pressed ? 0.965 : raised ? 1.012 : 1;
  const CGFloat lift = reduce ? 0 : pressed ? -1 : raised ? 1 : 0;
  const CGPoint anchor = layer.anchorPoint;
  CABasicAnimation* motion = [CABasicAnimation animationWithKeyPath:@"transform"];
  motion.fromValue = [NSValue valueWithCATransform3D:(layer.presentationLayer ?: layer).transform];
  motion.duration = duration;
  motion.timingFunction = timing;
  layer.affineTransform = CGAffineTransformMake(scale, 0, 0, scale,
      (1 - scale) * (0.5 - anchor.x) * NSWidth(layer.bounds),
      (1 - scale) * (0.5 - anchor.y) * NSHeight(layer.bounds) + lift);
  [layer addAnimation:motion forKey:@"navigationPress"];
}
@end

@implementation XNWelcomeAppPicker {
  NSView* _intro;
  CAGradientLayer* _light;
  NSArray<XNWelcomeAppTile*>* _tiles;
  XNWelcomeNavigationButton* _back;
  XNWelcomeNavigationButton* _add;
  XNWelcomeNavigationButton* _skip;
  NSMutableOrderedSet<NSString*>* _chosen;
  BOOL _hasSavedPicks;
}

- (instancetype)initWithFrame:(NSRect)frame pinnedApps:(NSArray<NSString*>*)pinned {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  _light = [CAGradientLayer layer];
  _light.type = kCAGradientLayerRadial;
  _light.frame = self.bounds;
  _light.startPoint = CGPointMake(0.68, 0.58);
  _light.endPoint = CGPointMake(1.18, 1.32);
  _light.colors = @[
    (__bridge id)[NSColor colorWithSRGBRed:0.18 green:0.44 blue:0.86 alpha:0.26].CGColor,
    (__bridge id)[NSColor colorWithSRGBRed:0.12 green:0.30 blue:0.68 alpha:0].CGColor
  ];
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
  Label(_intro, @"Choose your", heading, 1, NSMakeRect(48, 291, 280, 54), NSTextAlignmentLeft);
  Label(_intro, @"favorite apps", heading, 1, NSMakeRect(48, 248, 280, 54), NSTextAlignmentLeft);
  Label(_intro, @"Pin them to your sidebar for", body, 0.76,
        NSMakeRect(49, 219, 275, 23), NSTextAlignmentLeft);
  Label(_intro, @"quick access.", body, 0.76,
        NSMakeRect(49, 197, 275, 23), NSTextAlignmentLeft);

  _add = [[XNWelcomeNavigationButton alloc] initWithTitle:@"Continue" style:XNWelcomeButtonPrimary];
  _add.target = self;
  _add.action = @selector(finish:);
  [_intro addSubview:_add];
  _skip = [[XNWelcomeNavigationButton alloc] initWithTitle:@"Skip for now" style:XNWelcomeButtonLink];
  _skip.target = self;
  _skip.action = @selector(finish:);
  [_intro addSubview:_skip];

  NSMutableArray<XNWelcomeAppTile*>* tiles = [NSMutableArray array];
  _chosen = [NSMutableOrderedSet orderedSetWithArray:pinned ?: @[]];
  NSMutableSet<NSString*>* available = [NSMutableSet set];
  NSView* previous = _back;
  for (const App& app : kApps) {
    NSInteger i = tiles.count;
    const CGFloat x = NSWidth(frame) - 406 + (i % kColumns) * 105;
    const CGFloat y = NSMidY(self.bounds) + (1 - i / kColumns) * 132;
    XNWelcomeAppTile* tile = [[XNWelcomeAppTile alloc] initWithFrame:NSMakeRect(x - 50, y - 53, 100, 106) app:app];
    tile.target = self;
    tile.action = @selector(toggle:);
    tile.picked = [_chosen containsObject:app.identifier];
    [available addObject:app.identifier];
    [self addSubview:tile];
    [tiles addObject:tile];
    previous.nextKeyView = tile;
    previous = tile;
  }
  _tiles = tiles;
  // Align the actions with the last row of icons, excluding their captions.
  const CGFloat iconCenter = NSMaxY(_tiles.lastObject.frame) - kTile / 2;
  [_add setFrameOrigin:NSMakePoint(50, iconCenter - NSHeight(_add.frame) / 2)];
  _tiles.lastObject.nextKeyView = _add;
  _add.nextKeyView = _skip;
  _skip.nextKeyView = _back;
  [_chosen intersectSet:available];
  _hasSavedPicks = _chosen.count > 0;
  self.nextKeyView = _back;
  [self updateAction];
  return self;
}

- (void)updateAction {
  NSUInteger count = _chosen.count;
  NSString* title = _hasSavedPicks ? @"Save changes" : @"Continue";
  if (!_hasSavedPicks && count) {
    title = count == 1 ? @"Add 1 app" : [NSString stringWithFormat:@"Add %lu apps", (unsigned long)count];
  }
  _add.enabled = count > 0 || _hasSavedPicks;
  _add.alphaValue = _add.enabled ? 1 : 0.58;
  [_add setTitle:title];
  // Keep Skip stationary as the selection count changes.
  [_skip setFrameOrigin:NSMakePoint(MAX(186, NSMaxX(_add.frame) + 8), NSMinY(_add.frame))];
}

- (void)toggle:(XNWelcomeAppTile*)tile {
  // Each pick becomes a favorite tile: never more than the sidebar holds.
  if (!tile.picked && (NSInteger)_chosen.count >= kXNMaxFavorites) {
    NSBeep();
    return;
  }
  tile.picked = !tile.picked;
  if (tile.picked) [_chosen addObject:tile.identifier];
  else [_chosen removeObject:tile.identifier];
  [self updateAction];
  NSAccessibilityPostNotification(tile, NSAccessibilityValueChangedNotification);
}

- (void)back:(id)sender { self.onBack(); }
- (void)finish:(XNWelcomeAction*)sender {
  self.onFinish(sender == _skip ? nil : _chosen.array);
}

- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent*)event {
  NSInteger step = 0;
  switch ([event.charactersIgnoringModifiers length] ? [event.charactersIgnoringModifiers characterAtIndex:0] : 0) {
    case NSLeftArrowFunctionKey: step = -1; break;
    case NSRightArrowFunctionKey: step = 1; break;
    case NSUpArrowFunctionKey: step = -kColumns; break;
    case NSDownArrowFunctionKey: step = kColumns; break;
    default: [super keyDown:event]; return;
  }
  NSInteger index = [_tiles indexOfObjectIdenticalTo:(XNWelcomeAppTile*)self.window.firstResponder];
  NSInteger next = index == NSNotFound ? 0 : index + step;
  if (next >= 0 && next < (NSInteger)_tiles.count) [self.window makeFirstResponder:_tiles[next]];
}

// Bring in the heading as the welcome mark fades, then stagger the icons.
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion {
  _light.opacity = progress;
  _intro.alphaValue = reduceMotion ? progress : xn_water::smooth(0.20, 0.78, progress);
  if (!reduceMotion) [_intro setFrameOrigin:NSMakePoint(0, -10 * (1 - _intro.alphaValue))];
  NSInteger i = 0;
  for (XNWelcomeAppTile* tile in _tiles) {
    double start = 0.24 + 0.05 * (i / kColumns + i % kColumns);
    CGFloat p = reduceMotion ? progress : xn_water::smooth(start, start + 0.51, progress);
    tile.alphaValue = p;
    if (!reduceMotion) {
      tile.layer.affineTransform = CGAffineTransformMakeTranslation(12 * (1 - p), -8 * (1 - p));
    }
    ++i;
  }
}

+ (NSString*)URLForApp:(NSString*)identifier {
  for (const App& app : kApps) {
    if ([app.identifier isEqualToString:identifier]) {
      return app.url;
    }
  }
  return nil;
}

- (void)previewSelection {
  for (int i : {0, 4, 9}) {
    XNWelcomeAppTile* tile = _tiles[i];
    if (!tile.picked) {
      [tile accessibilityPerformPress];
      return;
    }
  }
}
@end
