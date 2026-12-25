// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"

#import <objc/runtime.h>

#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <algorithm>
#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

const CGFloat kXNToolbarHeight = 36;
const NSUInteger kXNMaxToolbarExtensions = 3;

namespace {

// Strip metrics: 28pt buttons and a 26pt omnibox capsule, 5pt from the
// strip's top and bottom edges.
constexpr CGFloat kButtonSize = 28;
constexpr CGFloat kOmniboxHeight = 26;
// Extension action buttons: 30 x 28 with a 19pt icon; the badge counter is a
// 12pt pill (8.5pt font, 3pt side padding) at the icon's bottom-right.
constexpr CGFloat kExtensionButtonWidth = 30;
constexpr CGFloat kExtensionButtonHeight = 28;
constexpr CGFloat kExtensionIconSize = 19;
constexpr CGFloat kBadgeHeight = 12;
constexpr CGFloat kBadgePadding = 3;
constexpr CGFloat kBadgeFontSize = 8.5;

// Header, content rows and footer share the same spacing in both menus.
NSStackView* PopoverList(NSString* title, NSMutableArray<NSView*>* rows, NSString* empty,
                         NSButton* footer) {
  NSView* header = XNLabel(title, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
                           XNTheme.primaryText);
  if (!rows.count) {
    [rows addObject:XNLabel(empty, [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
                            XNSecondaryTextColor())];
  }
  [rows insertObject:header atIndex:0];
  [rows addObject:footer];
  NSStackView* stack = XNVStack(rows, 4);
  [stack setCustomSpacing:12 afterView:header];
  [stack setCustomSpacing:12 afterView:rows[rows.count - 2]];
  for (NSView* v in rows) {
    if (v != header) {
      [v.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
  }
  return stack;
}

XNSelectableBoxView* PopoverRow(NSString* identifier, BOOL clickable) {
  XNSelectableBoxView* row = [[XNSelectableBoxView alloc] init];
  row.translatesAutoresizingMaskIntoConstraints = NO;
  row.cornerRadius = 10;
  row.identifier = identifier;
  if (clickable) {
    row.pressEffect = YES;
    row.pressStyle = XNPressStyleShrink;
    row.glassOnPress = YES;
    row.glassStyleClear = YES;
    row.hoverFillColor = XNTheme.tabHoverFill;
  }
  return row;
}

template <typename T>
T* ItemWithID(NSArray<T*>* items, NSString* identifier) {
  for (T* item in items) {
    if ([item.identifier isEqualToString:identifier]) return item;
  }
  return nil;
}

CATransform3D CentredScale(NSView* view, CGFloat scale) {
  CGFloat cx = NSWidth(view.bounds) / 2, cy = NSHeight(view.bounds) / 2;
  CATransform3D t = CATransform3DMakeTranslation(cx, cy, 0);
  t = CATransform3DScale(t, scale, scale, 1);
  return CATransform3DTranslate(t, -cx, -cy, 0);
}

// A quick springy pop: 1 -> 1.25 (ease-out), then an underdamped spring
// back to 1 (~0.3s in total).
void Bounce(NSView* view) {
  view.wantsLayer = YES;
  CALayer* layer = view.layer;
  if (!layer || NSIsEmptyRect(view.bounds)) {
    return;
  }
  CATransform3D big = CentredScale(view, 1.25);
  CABasicAnimation* up = [CABasicAnimation animationWithKeyPath:@"transform"];
  up.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
  up.toValue = [NSValue valueWithCATransform3D:big];
  up.duration = 0.08;
  up.timingFunction =
      [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  CASpringAnimation* down = [CASpringAnimation animationWithKeyPath:@"transform"];
  down.fromValue = [NSValue valueWithCATransform3D:big];
  down.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
  down.mass = 1;
  down.stiffness = 520;
  down.damping = 18;
  down.beginTime = up.duration;
  down.duration = MIN(down.settlingDuration, 0.32);
  CAAnimationGroup* group = [CAAnimationGroup animation];
  group.animations = @[ up, down ];
  group.duration = up.duration + down.duration;
  layer.transform = CATransform3DIdentity;
  [layer addAnimation:group forKey:@"xn.bounce"];
}

NSString* FormatBytes(int64_t bytes) {
  return [NSByteCountFormatter
      stringFromByteCount:bytes
               countStyle:NSByteCountFormatterCountStyleFile];
}

NSString* FormatRemaining(NSTimeInterval seconds) {
  if (seconds < 0) {
    return nil;
  }
  if (seconds < 60) {
    NSInteger s = std::max<NSInteger>(1, std::lround(seconds));
    return [NSString stringWithFormat:@"%ld second%@ left", (long)s,
                                      s == 1 ? @"" : @"s"];
  }
  NSInteger m = std::lround(seconds / 60);
  if (m < 60) {
    return [NSString stringWithFormat:@"%ld minute%@ left", (long)m,
                                      m == 1 ? @"" : @"s"];
  }
  NSInteger h = std::lround(seconds / 3600);
  return [NSString stringWithFormat:@"%ld hour%@ left", (long)h,
                                    h == 1 ? @"" : @"s"];
}

NSString* DownloadDetail(XNDownloadItem* item) {
  switch (item.state) {
    case XNDownloadStateInProgress: {
      NSString* sizes =
          item.totalBytes > 0
              ? [NSString stringWithFormat:@"%@ of %@",
                                           FormatBytes(item.receivedBytes),
                                           FormatBytes(item.totalBytes)]
              : FormatBytes(item.receivedBytes);
      if (item.paused) {
        return [sizes stringByAppendingString:@" — Paused"];
      }
      NSString* left = FormatRemaining(item.timeRemaining);
      return left ? [NSString stringWithFormat:@"%@ — %@", sizes, left] : sizes;
    }
    case XNDownloadStateComplete:
      return [NSString stringWithFormat:@"%@ — Done",
                                        FormatBytes(item.totalBytes > 0
                                                        ? item.totalBytes
                                                        : item.receivedBytes)];
    case XNDownloadStateCancelled:
      return @"Cancelled";
    case XNDownloadStateInterrupted:
      return @"Failed";
  }
  return @"";
}

NSImage* FileIcon(NSString* fileName) {
  NSString* ext = fileName.pathExtension;
  UTType* type = ext.length ? [UTType typeWithFilenameExtension:ext] : nil;
  return [NSWorkspace.sharedWorkspace iconForContentType:type ?: UTTypeData];
}

NSImage* ExtensionImage(XNExtensionAction* action, CGFloat size) {
  if (action.icon) {
    return action.icon;
  }
  if (XNTheme.symbolPlaceholders) {
    return [XNTheme puzzlePlaceholderWithSize:size];
  }
  return [XNTheme swatchWithColor:action.color ?: XNHex(0x8e8e93, 1)
                             size:size
                     cornerRadius:size / 4];
}

}  // namespace

#pragma mark - Small views

// Image view that never takes clicks (they go to the button below).
@interface XNPassthroughImageView : NSImageView
@end

@implementation XNPassthroughImageView
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
@end

#pragma mark - Extension badge

@implementation XNExtensionBadgeView

- (instancetype)initWithText:(NSString*)text
                   textColor:(NSColor*)textColor
                   fillColor:(NSColor*)fillColor {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _text = [text copy];
    _textColor = textColor;
    _fillColor = fillColor;
    _font = [XNTheme fontOfSize:kBadgeFontSize weight:NSFontWeightBold];
  }
  return self;
}

- (NSDictionary*)attributes {
  return @{NSFontAttributeName : _font, NSForegroundColorAttributeName : _textColor};
}

// Natural width: text plus padding, at least a circle.
- (CGFloat)preferredWidth {
  CGFloat text = ceil([_text sizeWithAttributes:[self attributes]].width);
  return MAX(kBadgeHeight, text + 2 * kBadgePadding);
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;  // Clicks go to the button.
}

- (void)drawRect:(NSRect)dirtyRect {
  NSRect r = self.bounds;
  [_fillColor setFill];
  [[NSBezierPath bezierPathWithRoundedRect:r
                                   xRadius:NSHeight(r) / 2
                                   yRadius:NSHeight(r) / 2] fill];
  NSDictionary* attrs = [self attributes];
  NSSize size = [_text sizeWithAttributes:attrs];
  NSRect textRect = NSMakeRect(NSMidX(r) - size.width / 2,
                               NSMidY(r) - size.height / 2, size.width, size.height);
  [_text drawInRect:NSIntegralRect(NSInsetRect(textRect, 0, 0)) withAttributes:attrs];
}

@end

// Extension action button. The badge is a subview inside the button's bounds
// (the button, the stack and the strip do not clip, and the badge is kept
// inside the bounds anyway).
@implementation XNExtensionButton {
  NSImage* _sourceIcon;
}

- (void)configureWithAction:(XNExtensionAction*)action {
  // Chromium reuses the same icon while its pixels are unchanged.
  if (!action.icon || _sourceIcon != action.icon) {
    _sourceIcon = action.icon;
    NSImage* image = [ExtensionImage(action, kExtensionIconSize) copy];
    image.size = NSMakeSize(kExtensionIconSize, kExtensionIconSize);
    self.image = image;
  }
  if (!_badgeView && !action.badgeText.length) return;
  NSColor* fill = action.badgeBackgroundColor ?: XNHex(0x1a73e8, 1);
  NSColor* text = action.badgeTextColor ?: XNHex(0xffffff, 1);
  if (_badgeView && action.badgeText.length && [_badgeView.text isEqualToString:action.badgeText] &&
      [_badgeView.textColor isEqual:text] && [_badgeView.fillColor isEqual:fill]) {
    return;
  }
  [_badgeView removeFromSuperview];
  _badgeView = nil;
  if (action.badgeText.length) {
    _badgeView = [[XNExtensionBadgeView alloc] initWithText:action.badgeText
                                                  textColor:text
                                                  fillColor:fill];
    [self addSubview:_badgeView];
  }
  self.needsLayout = YES;
}

- (void)layout {
  [super layout];
  if (!_badgeView) {
    return;
  }
  NSRect b = self.bounds;
  CGFloat width = MIN([_badgeView preferredWidth], NSWidth(b) - 2);
  CGFloat x = MAX(1, NSMaxX(b) - 1 - width);
  // Bottom edge of the icon area (the button may be flipped).
  CGFloat y = self.isFlipped ? NSHeight(b) - 1 - kBadgeHeight : 1;
  _badgeView.frame = NSMakeRect(x, y, width, kBadgeHeight);
}

@end

// Icon button whose glyph changes with a symbol transition (outline ->
// filled), drawn by a child image view. |-bounce| pops it (toggle feedback).
@interface XNToggleSymbolButton : XNIconButton
@property(nonatomic, readonly, copy) NSString* symbolName;
- (void)setSymbol:(NSString*)symbol
        pointSize:(CGFloat)pointSize
         animated:(BOOL)animated;
- (void)bounce;
@end

@implementation XNToggleSymbolButton {
  XNPassthroughImageView* _glyph;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _glyph = [[XNPassthroughImageView alloc] init];
    _glyph.translatesAutoresizingMaskIntoConstraints = NO;
    _glyph.imageScaling = NSImageScaleNone;
    [self addSubview:_glyph];
    XNActivate(@[
      [_glyph.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
      [_glyph.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]);
  }
  return self;
}

- (void)setSymbol:(NSString*)symbol pointSize:(CGFloat)pointSize {
  [self setSymbol:symbol pointSize:pointSize animated:NO];
}

- (void)setSymbol:(NSString*)symbol
        pointSize:(CGFloat)pointSize
         animated:(BOOL)animated {
  if (self.image) {
    self.image = nil;  // Drawn by |_glyph|.
  }
  if ([symbol isEqualToString:_symbolName]) {
    return;
  }
  _symbolName = [symbol copy];
  NSImage* image = [XNTheme symbol:symbol
                         pointSize:pointSize
                            weight:NSFontWeightMedium];
  [image setTemplate:YES];
  if (!animated || !_glyph.image) {
    _glyph.image = image;
    return;
  }
  if (@available(macOS 14.0, *)) {
    NSSymbolReplaceContentTransition* replace =
        [NSSymbolReplaceContentTransition replaceDownUpTransition];
    if (@available(macOS 15.0, *)) {
      // star <-> star.fill: the fill draws in (Magic Replace).
      [_glyph setSymbolImage:image
          withContentTransition:[NSSymbolReplaceContentTransition magicTransitionWithFallback:replace]];
    } else {
      [_glyph setSymbolImage:image withContentTransition:replace];
    }
  } else {
    _glyph.image = image;
  }
}

- (void)setContentTintColor:(NSColor*)color {
  // Toolbar reloads re-apply the same tint.
  if (!(color == self.contentTintColor || [color isEqual:self.contentTintColor])) {
    [super setContentTintColor:color];
  }
  if (!(color == _glyph.contentTintColor || [color isEqual:_glyph.contentTintColor])) {
    _glyph.contentTintColor = color;
  }
}

- (void)bounce {
  Bounce(self);
}

@end

// The downloads button: a progress ring around the glyph while downloading,
// a small dot once something finished (until the popover is opened).
@interface XNDownloadsButton : XNIconButton
@property(nonatomic, readonly) BOOL ringShown;
@property(nonatomic, readonly) BOOL badgeShown;
- (void)showRing:(BOOL)ring progress:(double)progress badge:(BOOL)badge;
@end

@implementation XNDownloadsButton {
  double _progress;  // < 0 indeterminate.
  CAShapeLayer* _track;
  CAShapeLayer* _ring;
  CALayer* _badge;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _track = [CAShapeLayer layer];
    _ring = [CAShapeLayer layer];
    for (CAShapeLayer* l in @[ _track, _ring ]) {
      l.fillColor = nil;
      l.lineWidth = 1.75;
      l.lineCap = kCALineCapRound;
      l.hidden = YES;
      [self.layer addSublayer:l];
    }
    _badge = [CALayer layer];
    _badge.hidden = YES;
    _badge.cornerRadius = 3;
    [self.layer addSublayer:_badge];
  }
  return self;
}

- (void)layout {
  [super layout];
  [self updateIndicators];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self updateIndicators];
}

- (void)showRing:(BOOL)ring progress:(double)progress badge:(BOOL)badge {
  if (_ringShown == ring && _progress == progress && _badgeShown == badge) return;
  if (_ringShown != ring) {
    _ringShown = ring;
    [self setSymbol:ring ? @"arrow.down" : @"arrow.down.circle" pointSize:ring ? 10 : 13];
  }
  _progress = progress;
  _badgeShown = badge;
  [self updateIndicators];
}

- (void)updateIndicators {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  NSRect b = self.bounds;
  CGFloat d = 19;
  CGRect circle = CGRectMake(NSMidX(b) - d / 2, NSMidY(b) - d / 2, d, d);
  // Starts at 12 o'clock and runs clockwise (layer space is not flipped).
  CGMutablePathRef path = CGPathCreateMutable();
  CGPathAddArc(path, nullptr, CGRectGetMidX(circle), CGRectGetMidY(circle),
               d / 2, M_PI_2, M_PI_2 - 2 * M_PI, true);
  __block CGColorRef ink = nil;
  __block CGColorRef faint = nil;
  __block CGColorRef accent = nil;
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    ink = CGColorRetain([XNTheme textWithAlpha:0.75].CGColor);
    faint = CGColorRetain([XNTheme textWithAlpha:0.15].CGColor);
    accent = CGColorRetain(XNTheme.accent.CGColor);
  }];
  _track.frame = self.layer.bounds;
  _ring.frame = self.layer.bounds;
  _track.path = path;
  _ring.path = path;
  CGPathRelease(path);
  _track.strokeColor = faint;
  _ring.strokeColor = ink;
  _track.hidden = !_ringShown;
  _ring.hidden = !_ringShown;
  BOOL indeterminate = _progress < 0;
  _ring.strokeStart = 0;
  _ring.strokeEnd = indeterminate ? 0.25 : MAX(0.04, MIN(1.0, _progress));
  if (_ringShown && indeterminate) {
    if (![_ring animationForKey:@"xn.spin"]) {
      CABasicAnimation* spin =
          [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
      spin.fromValue = @0;
      spin.toValue = @(-2 * M_PI);
      spin.duration = 1;
      spin.repeatCount = HUGE_VALF;
      _ring.anchorPoint = CGPointMake(0.5, 0.5);
      _ring.position = CGPointMake(NSMidX(b), NSMidY(b));
      [_ring addAnimation:spin forKey:@"xn.spin"];
    }
  } else {
    [_ring removeAnimationForKey:@"xn.spin"];
  }
  _badge.backgroundColor = accent;
  _badge.frame = CGRectMake(NSMidX(b) + 5, NSMidY(b) + 4, 6, 6);
  _badge.hidden = !_badgeShown || _ringShown;
  CGColorRelease(ink);
  CGColorRelease(faint);
  CGColorRelease(accent);
  [CATransaction commit];
}

@end

// The glass strip's content: empty strip area drags the window (Chromium's
// window is not movable by its background), double-click zooms.
@interface XNStripContentView : XNBoxView
@end

@implementation XNStripContentView
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}
- (void)mouseDown:(NSEvent*)event {
  if (event.clickCount == 2) {
    [self.window performZoom:nil];
    return;
  }
  [self.window performWindowDragWithEvent:event];
}
@end

#pragma mark - XNOmniboxView

@interface XNOmniboxView () <NSTextFieldDelegate>
@end

@implementation XNOmniboxView {
  id<XNBrowserModelProtocol> _model;
  XNBoxView* _pill;
  XNIconButton* _security;
  // One label: host (medium, primary) + path (regular, dim) as attributed
  // runs, so text layout spaces them and the path truncates first.
  NSTextField* _host;
  NSString* _urlHost;
  NSString* _urlRest;
  BOOL _urlPlaceholder;
  NSColor* _caretColor;
  NSTextField* _editor;
  XNToggleSymbolButton* _pin;
  NSString* _urlBeforeEditing;
  BOOL _selectingText;
  // Permission chip between the lock and the host (quiet permission prompts).
  NSLayoutConstraint* _hostAfterSecurity;
  NSLayoutConstraint* _hostAfterChip;
  void (^_chipHandler)(void);
  // Last shown state, to animate only real toggles on the same tab.
  __weak XNTab* _shownTab;
  BOOL _shownPinned;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _model = model;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _pill = [[XNBoxView alloc] init];
    _pill.capsule = YES;
    _pill.fillColor = XNTheme.omniboxFill;
    __weak XNOmniboxView* weakSelf = self;
    _pill.onClick = ^(NSEvent* event) {
      if (weakSelf.onOpenRequest) {
        weakSelf.onOpenRequest();
      } else {
        [weakSelf beginEditing];
      }
    };
    [self addSubview:_pill];
    XNPinEdges(_pill, self, NSEdgeInsetsZero);

    _security = [XNIconButton buttonWithSymbol:@"lock.fill"
                                     pointSize:10
                                         alpha:0.6
                                        target:self
                                        action:@selector(securityClicked:)];
    _security.diameter = 22;
    XNSetToolTipIfChanged(_security, @"View site information");
    [_pill addSubview:_security];

    _host = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightMedium],
                    XNTheme.primaryText);
    [_host setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                    forOrientation:
                                        NSLayoutConstraintOrientationHorizontal];
    [_pill addSubview:_host];

    _editor = [[NSTextField alloc] init];
    _editor.translatesAutoresizingMaskIntoConstraints = NO;
    _editor.bezeled = NO;
    _editor.bordered = NO;
    _editor.drawsBackground = NO;
    _editor.focusRingType = NSFocusRingTypeNone;
    _editor.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
    _editor.textColor = XNTheme.primaryText;
    _editor.usesSingleLineMode = YES;
    _editor.lineBreakMode = NSLineBreakByTruncatingTail;
    _editor.cell.scrollable = YES;
    _editor.placeholderAttributedString = [[NSAttributedString alloc]
        initWithString:@"Search or enter address"
            attributes:@{
              NSFontAttributeName : _editor.font,
              NSForegroundColorAttributeName : [XNTheme textWithAlpha:0.45],
            }];
    _editor.delegate = self;
    _editor.hidden = YES;
    [_pill addSubview:_editor];

    _pin = [XNToggleSymbolButton buttonWithSymbol:@"pin"
                                        pointSize:12
                                            alpha:0.6
                                           target:self
                                           action:@selector(pinClicked:)];
    _pin.diameter = 24;
    _pin.toolTip = @"Pin tab";
    [_pill addSubview:_pin];

    _permissionChip = [NSButton buttonWithTitle:@""
                               target:self
                               action:@selector(chipClicked:)];
    _permissionChip.translatesAutoresizingMaskIntoConstraints = NO;
    _permissionChip.bordered = NO;
    _permissionChip.imagePosition = NSImageLeft;
    _permissionChip.imageHugsTitle = YES;
    _permissionChip.wantsLayer = YES;
    _permissionChip.layer.cornerRadius = 10;
    _permissionChip.layer.cornerCurve = kCACornerCurveContinuous;
    _permissionChip.hidden = YES;
    _permissionChip.accessibilityLabel = @"Permission request";
    // Above the host / path labels (DefaultHigh): a long host truncates, the
    // chip never collapses to zero width.
    [_permissionChip setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh + 1
                                    forOrientation:
                                        NSLayoutConstraintOrientationHorizontal];
    [_pill addSubview:_permissionChip];
    _hostAfterSecurity =
        [_host.leadingAnchor constraintEqualToAnchor:_security.trailingAnchor
                                            constant:3];
    _hostAfterChip = [_host.leadingAnchor constraintEqualToAnchor:_permissionChip.trailingAnchor
                                                         constant:6];
    XNActivate(@[
      [self.heightAnchor constraintEqualToConstant:kOmniboxHeight],
      [_security.leadingAnchor constraintEqualToAnchor:_pill.leadingAnchor
                                              constant:3],
      [_security.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_permissionChip.leadingAnchor constraintEqualToAnchor:_security.trailingAnchor
                                          constant:2],
      [_permissionChip.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_permissionChip.heightAnchor constraintEqualToConstant:20],
      _hostAfterSecurity,
      [_host.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      // Host and path are one attributed label ("mail.google.com/mail/u/0/"),
      // so there is no gap or overlap between them.
      [_host.trailingAnchor
          constraintLessThanOrEqualToAnchor:_pin.leadingAnchor
                                   constant:-6],
      [_editor.leadingAnchor constraintEqualToAnchor:_host.leadingAnchor],
      [_editor.trailingAnchor constraintEqualToAnchor:_pin.leadingAnchor
                                             constant:-4],
      [_pin.trailingAnchor constraintEqualToAnchor:_pill.trailingAnchor
                                          constant:-3],
      [_pin.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_editor.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
    ]);
    [self setContentHuggingPriority:1
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:
                                       NSLayoutConstraintOrientationHorizontal];
    [self reload];
  }
  return self;
}

- (NSButton*)securityButton {
  return _security;
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self applyChipColors];
  if (_urlHost) {
    [self applyUrlText];
  }
}

- (void)applyChipColors {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    self->_permissionChip.layer.backgroundColor =
        [XNTheme.accent colorWithAlphaComponent:0.16].CGColor;
  }];
}

- (void)setPermissionChipWithSymbol:(NSString*)symbol
                               text:(NSString*)text
                            handler:(void (^)(void))handler {
  _chipHandler = [handler copy];
  NSImage* image = [XNTheme symbol:symbol
                         pointSize:11
                            weight:NSFontWeightMedium];
  _permissionChip.image = image;
  _permissionChip.contentTintColor = XNTheme.accent;
  _permissionChip.attributedTitle = [[NSAttributedString alloc]
      initWithString:[@" " stringByAppendingString:text]
          attributes:@{
            NSFontAttributeName : [XNTheme fontOfSize:11
                                               weight:NSFontWeightMedium],
            NSForegroundColorAttributeName : XNTheme.accent,
          }];
  _permissionChip.accessibilityLabel = text;
  _permissionChip.toolTip = text;
  [self applyChipColors];
  _permissionChip.hidden = NO;
  _hostAfterSecurity.active = NO;
  _hostAfterChip.active = YES;
  [self layoutSubtreeIfNeeded];
}

- (void)clearPermissionChip {
  _chipHandler = nil;
  if (_permissionChip.hidden) {
    return;
  }
  _permissionChip.hidden = YES;
  _hostAfterChip.active = NO;
  _hostAfterSecurity.active = YES;
  [self layoutSubtreeIfNeeded];
}

- (void)chipClicked:(id)sender {
  if (_chipHandler) {
    _chipHandler();
  }
}

- (NSButton*)pinButton {
  return _pin;
}

- (void)setSecuritySymbol:(NSString*)symbol tint:(NSColor*)tint {
  _securitySymbol = [symbol copy];
  [_security setSymbol:symbol pointSize:10];
  _security.enabledTint = tint;
  _security.disabledTint = tint;
}

- (void)setModel:(id<XNBrowserModelProtocol>)model {
  _model = model;
  [self reload];
}

// Rebuilds the label's attributed string only when text or style changed.
- (void)setUrlHost:(NSString*)host rest:(NSString*)rest placeholder:(BOOL)ph {
  _urlHost = [host copy];
  _urlRest = [rest copy];
  _urlPlaceholder = ph;
  [self applyUrlText];
}

- (void)applyUrlText {
  NSMutableParagraphStyle* para = [[NSMutableParagraphStyle alloc] init];
  para.lineBreakMode = NSLineBreakByTruncatingTail;
  NSDictionary* hostAttrs = @{
    NSFontAttributeName : [XNTheme fontOfSize:13
                                       weight:_urlPlaceholder
                                                  ? NSFontWeightRegular
                                                  : NSFontWeightMedium],
    NSForegroundColorAttributeName : _urlPlaceholder
        ? [XNTheme textWithAlpha:0.45]
        : XNTheme.primaryText,
    NSParagraphStyleAttributeName : para,
  };
  NSMutableAttributedString* text = [[NSMutableAttributedString alloc]
      initWithString:_urlHost ?: @""
          attributes:hostAttrs];
  if (_urlRest.length) {
    [text appendAttributedString:[[NSAttributedString alloc]
                                     initWithString:_urlRest
                                         attributes:@{
      NSFontAttributeName : [XNTheme fontOfSize:13
                                         weight:NSFontWeightRegular],
      NSForegroundColorAttributeName : [XNTheme textWithAlpha:0.5],
      NSParagraphStyleAttributeName : para,
    }]];
  }
  if (![_host.attributedStringValue isEqualToAttributedString:text]) {
    _host.attributedStringValue = text;
  }
}

- (void)reload {
  XNTab* tab = _model.store.activeTab;
  BOOL ntp = !tab || tab.isNewTabPage;
  NSString* host = @"";
  NSString* rest = @"";
  if (!ntp) {
    NSURLComponents* c = [NSURLComponents componentsWithString:tab.url];
    host = c.host.length ? c.host : tab.url;
    if ([host hasPrefix:@"www."]) {
      host = [host substringFromIndex:4];
    }
    NSMutableString* tail = [NSMutableString string];
    if (c.host.length && c.percentEncodedPath.length > 1) {
      [tail appendString:c.path];
    }
    if (c.host.length && c.query.length) {
      [tail appendFormat:@"?%@", c.query];
    }
    rest = tail;
  }
  // Reloads come with every model change: touch a field only when it differs.
  NSString* hostText = ntp ? @"Search or enter address" : host;
  [self setUrlHost:hostText rest:rest placeholder:ntp];

  XNSecurityState security = ntp ? XNSecurityStateNone : tab.securityState;
  switch (security) {
    case XNSecurityStateNone:
      [self setSecuritySymbol:@"magnifyingglass" tint:[XNTheme textWithAlpha:0.6]];
      XNSetToolTipIfChanged(_security, nil);
      break;
    case XNSecurityStateSecure:
      [self setSecuritySymbol:@"lock.fill" tint:[XNTheme textWithAlpha:0.6]];
      XNSetToolTipIfChanged(_security, @"Connection is secure");
      break;
    case XNSecurityStateNeutral:
      [self setSecuritySymbol:@"info.circle" tint:[XNTheme textWithAlpha:0.6]];
      XNSetToolTipIfChanged(_security, @"View site information");
      break;
    case XNSecurityStateWarning:
      [self setSecuritySymbol:@"exclamationmark.triangle"
                         tint:[XNTheme textWithAlpha:0.7]];
      XNSetToolTipIfChanged(_security, @"Not secure");
      break;
    case XNSecurityStateDangerous:
      [self setSecuritySymbol:@"exclamationmark.triangle.fill"
                         tint:XNTheme.destructive];
      XNSetToolTipIfChanged(_security, @"Dangerous site");
      break;
  }
  _security.enabled = !ntp;

  // Toggled glyphs fill in the primary text colour (white / near-black),
  // never the accent.
  BOOL sameTab = tab != nil && tab == _shownTab;
  _pin.enabled = tab != nil && !tab.isFavorite;  // Favorites can't be pinned.
  BOOL pinned = tab.pinned;
  BOOL animatePin = sameTab && pinned != _shownPinned;
  [_pin setSymbol:pinned ? @"pin.fill" : @"pin" pointSize:12 animated:animatePin];
  _pin.enabledTint = pinned ? XNTheme.primaryText : [XNTheme textWithAlpha:0.6];
  XNSetToolTipIfChanged(_pin, pinned ? @"Unpin tab" : @"Pin tab");

  if (animatePin) {
    [_pin bounce];
  }
  _shownTab = tab;
  _shownPinned = pinned;
}

- (void)securityClicked:(id)sender {
  XNTab* tab = _model.store.activeTab;
  if (!tab || tab.isNewTabPage) {
    return;
  }
  if (![_model showPageInfoAnchoredToView:_security] && _onShowMockPageInfo) {
    _onShowMockPageInfo(_security);
  }
}

- (void)pinClicked:(id)sender {
  [_model togglePinOnActiveTab];
}

#pragma mark Editing

- (void)beginEditing {
  if (_editing) {
    [self selectEditorText];
    return;
  }
  _editing = YES;
  XNTab* tab = _model.store.activeTab;
  _urlBeforeEditing = (tab && !tab.isNewTabPage) ? tab.url : @"";
  _editor.stringValue = _urlBeforeEditing;
  _editor.hidden = NO;
  _host.hidden = YES;
  [self setSecuritySymbol:@"magnifyingglass" tint:[XNTheme textWithAlpha:0.6]];
  [self.window makeFirstResponder:_editor];
  [self selectEditorText];
  [self applyCaretColor];
}

- (void)setCaretColor:(NSColor*)color {
  _caretColor = color;
  if (_editing) {
    [self applyCaretColor];
  }
}

- (void)applyCaretColor {
  if ([_editor.currentEditor isKindOfClass:NSTextView.class]) {
    ((NSTextView*)_editor.currentEditor).insertionPointColor =
        _caretColor ?: XNDefaultCaretColor();
  }
}

// -selectText: resigns and re-acquires the field editor, which posts
// NSControlTextDidEndEditing; that must not be mistaken for the user leaving
// the omnibox (it used to cancel editing right after it began).
- (void)selectEditorText {
  _selectingText = YES;
  [_editor selectText:nil];
  _selectingText = NO;
}

- (void)endEditing {
  if (!_editing) {
    return;
  }
  _editing = NO;
  if ([_editor.currentEditor isKindOfClass:NSTextView.class]) {
    ((NSTextView*)_editor.currentEditor).insertionPointColor = XNDefaultCaretColor();
  }
  _editor.hidden = YES;
  _host.hidden = NO;
  if (self.window.firstResponder == _editor.currentEditor) {
    [self.window makeFirstResponder:nil];
  }
  [self reload];
}

- (BOOL)control:(NSControl*)control
               textView:(NSTextView*)textView
    doCommandBySelector:(SEL)selector {
  if (selector == @selector(insertNewline:)) {
    NSString* input = _editor.stringValue;
    [self endEditing];
    [_model navigateActiveTabTo:input];
    return YES;
  }
  if (selector == @selector(cancelOperation:)) {
    [self endEditing];
    return YES;
  }
  return NO;
}

- (void)controlTextDidEndEditing:(NSNotification*)note {
  if (_selectingText) {
    return;
  }
  [self endEditing];
}

@end

#pragma mark - Popover content

// Hosts a plain view in a popover: 20pt margins (as XNDialogBubbleView), sized to fit at |width|.
// The view can be swapped while shown (live lists).
@interface XNPopoverContent : NSViewController
- (instancetype)initWithView:(NSView*)view width:(CGFloat)width;
- (void)replaceView:(NSView*)view;
@end

static const CGFloat kPopoverPad = 20;
static const CGFloat kPopoverRowHeight = 36;
// A downloads popover that opened by itself closes after this (as Chromium's).
static const NSTimeInterval kDownloadsAutoClose = 5;

// The hover wash over a native button, which has no hover look of its own.
// Never takes the clicks.
@interface XNButtonHoverView : XNBoxView
@end
@implementation XNButtonHoverView
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
@end

// A flat native macOS button (rounded bezel), full width of its column, lighter
// (darker in light mode) under the pointer.
static NSButton* FlatNativeButton(NSString* title, id target, SEL action) {
  NSButton* b = [NSButton buttonWithTitle:title target:target action:action];
  b.translatesAutoresizingMaskIntoConstraints = NO;
  b.bezelStyle = NSBezelStyleRounded;
  b.controlSize = NSControlSizeLarge;
  b.font = [XNTheme fontOfSize:13 weight:NSFontWeightMedium];
  b.accessibilityLabel = title;
  XNButtonHoverView* hover = [[XNButtonHoverView alloc] init];
  hover.translatesAutoresizingMaskIntoConstraints = NO;
  hover.capsule = XNLiquidGlassAvailable();
  hover.cornerRadius = 6;
  hover.hoverFillColor = XNDynamicColor(XNRGBA(0, 0, 0, 0.07), XNRGBA(255, 255, 255, 0.12));
  hover.accessibilityElement = NO;
  [b addSubview:hover];
  XNPinEdges(hover, b, NSEdgeInsetsZero);
  return b;
}

@implementation XNPopoverContent {
  NSView* _content;
  CGFloat _width;
}

- (instancetype)initWithView:(NSView*)view width:(CGFloat)width {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _content = view;
    _width = width;
  }
  return self;
}

- (void)loadView {
  self.view = [[XNFlippedView alloc]
      initWithFrame:NSMakeRect(0, 0, _width, 100)];
  [self install];
}

- (void)install {
  NSView* root = self.view;
  for (NSView* v in [root.subviews copy]) {
    [v removeFromSuperview];
  }
  [root addSubview:_content];
  _content.translatesAutoresizingMaskIntoConstraints = NO;
  XNActivate(@[
    [_content.leadingAnchor constraintEqualToAnchor:root.leadingAnchor
                                           constant:kPopoverPad],
    [_content.topAnchor constraintEqualToAnchor:root.topAnchor
                                       constant:kPopoverPad],
    [_content.widthAnchor constraintEqualToConstant:_width - 2 * kPopoverPad],
  ]);
  CGFloat height = std::ceil(_content.fittingSize.height) + 2 * kPopoverPad;
  NSSize size = NSMakeSize(_width, height);
  [root setFrameSize:size];
  self.preferredContentSize = size;
}

- (void)replaceView:(NSView*)view {
  _content = view;
  if (self.viewLoaded) {
    [self install];
  }
}

@end

#pragma mark - XNToolbarBubbleView

@interface XNToolbarBubbleView () <NSPopoverDelegate>
@end

@implementation XNToolbarBubbleView {
  id<XNBrowserModelProtocol> _model;
  NSView* _clip;
  NSLayoutConstraint* _glassOverhang;
  NSLayoutConstraint* _rowBottom;
  NSStackView* _row;  // Every control of the strip, on the glass.
  XNIconButton* _back;
  XNIconButton* _forward;
  XNIconButton* _reload;
  XNDownloadsButton* _downloads;
  XNIconButton* _more;
  XNIconButton* _puzzle;
  NSStackView* _extensionStack;
  NSArray<NSButton*>* _extensionButtons;
  NSArray* _extensionSignature;
  NSUInteger _reloadExtensionsCount;
  NSPopover* _popover;
  XNPopoverContent* _popoverContent;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  return [self initWithModel:model contentsOnly:NO];
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model contentsOnly:(BOOL)contentsOnly {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 800, kXNToolbarHeight)])) {
    _model = model;
    _contentsOnly = contentsOnly;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    NSView* content = self;
    if (!contentsOnly) {
      // Glass with only the top corners rounded: the glass is taller than
      // the strip by its radius and the clip view cuts off the bottom
      // corners (and the glass's bottom rim), so the square bottom edge
      // meets the page seamlessly.
      _clip = [[NSView alloc] initWithFrame:self.bounds];
      _clip.translatesAutoresizingMaskIntoConstraints = NO;
      _clip.wantsLayer = YES;
      _clip.layer.masksToBounds = YES;
      [self addSubview:_clip];
      XNPinEdges(_clip, self, NSEdgeInsetsZero);

      _glassView = [[XNGlassView alloc] initWithFrame:self.bounds];
      [_clip addSubview:_glassView];
      _glassOverhang = XNPinEdges(_glassView, _clip, NSEdgeInsetsZero);

      content = [[XNStripContentView alloc] initWithFrame:self.bounds];
      _glassView.contentView = content;
    }

    _back = [XNIconButton buttonWithSymbol:@"chevron.left"
                                 pointSize:13
                                     alpha:0.8
                                    target:self
                                    action:@selector(goBack:)];
    _back.toolTip = @"Back";
    _forward = [XNIconButton buttonWithSymbol:@"chevron.right"
                                    pointSize:13
                                        alpha:0.8
                                       target:self
                                       action:@selector(goForward:)];
    _forward.toolTip = @"Forward";
    _reload = [XNIconButton buttonWithSymbol:@"arrow.clockwise"
                                   pointSize:12
                                       alpha:0.8
                                      target:self
                                      action:@selector(reloadOrStop:)];
    _reload.toolTip = @"Reload";
    NSStackView* nav = XNHStack(@[ _back, _forward, _reload ], 0);

    _omnibox = [[XNOmniboxView alloc] initWithModel:model];
    __weak XNToolbarBubbleView* weakSelf = self;
    _omnibox.onShowMockPageInfo = ^(NSView* anchor) {
      [weakSelf showMockPageInfoFrom:anchor];
    };

    _extensionStack = XNHStack(@[], 0);
    _puzzle = [XNIconButton buttonWithSymbol:@"puzzlepiece.extension"
                                   pointSize:12
                                       alpha:0.7
                                      target:self
                                      action:@selector(showExtensionsMenu:)];
    _puzzle.toolTip = @"Extensions";
    NSStackView* extensions = XNHStack(@[ _extensionStack, _puzzle ], 0);

    _downloads = [XNDownloadsButton buttonWithSymbol:@"arrow.down.circle"
                                           pointSize:13
                                               alpha:0.75
                                              target:self
                                              action:@selector(showDownloads:)];
    _downloads.toolTip = @"Downloads";
    _more = [XNIconButton buttonWithSymbol:@"ellipsis"
                                 pointSize:13
                                     alpha:0.75
                                    target:self
                                    action:@selector(showAppMenu:)];
    _more.toolTip = @"More";
    for (XNIconButton* b in @[ _back, _forward, _reload, _puzzle,
                               _downloads, _more ]) {
      b.diameter = kButtonSize;
    }
    NSStackView* row = XNHStack(
        @[ nav, _omnibox, extensions, _downloads, _more ], 2);
    // No separator rules; extra spacing keeps the groups reading as groups.
    for (NSView* v in @[ nav, _omnibox, extensions ]) {
      [row setCustomSpacing:8 afterView:v];
    }
    row.edgeInsets = NSEdgeInsetsMake(0, 6, 0, 6);
    [row setHuggingPriority:NSLayoutPriorityDefaultHigh
             forOrientation:NSLayoutConstraintOrientationHorizontal];
    [content addSubview:row];
    _row = row;
    _rowBottom = XNPinEdges(row, content, NSEdgeInsetsZero);

    if (!contentsOnly) {
      self.cornerRadius = 12;
    }
    [self observeModel];
  }
  return self;
}

- (id<XNBrowserModelProtocol>)model {
  return _model;
}

- (void)setModel:(id<XNBrowserModelProtocol>)model {
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center removeObserver:self name:XNSpaceStoreExtensionsDidChangeNotification object:nil];
  [center removeObserver:self name:XNSpaceStoreDownloadsDidChangeNotification object:nil];
  _model = model;
  _omnibox.model = model;
  [self observeModel];
}

- (void)observeModel {
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserver:self
             selector:@selector(extensionsDidChange:)
                 name:XNSpaceStoreExtensionsDidChangeNotification
               object:_model];
  [center addObserver:self
             selector:@selector(downloadsDidChange:)
                 name:XNSpaceStoreDownloadsDidChangeNotification
               object:_model];
  [self reload];
  [self reloadExtensions];
  [self reloadDownloads];
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)setCornerRadius:(CGFloat)radius {
  _cornerRadius = radius;
  _glassView.cornerRadius = radius;
  _glassOverhang.constant = radius;
  _rowBottom.constant = -radius;
}

- (NSView*)hitTest:(NSPoint)point {
  return (_clickThrough || _contentsOnly) ? nil : [super hitTest:point];
}

- (CGFloat)contentsAlpha {
  return _row.alphaValue;
}

- (void)setContentsAlpha:(CGFloat)alpha {
  _row.alphaValue = alpha;
}

- (void)addContentsOverlay:(NSView*)overlay {
  NSView* content = _row.superview;
  if (!content || overlay.superview == content) {
    return;
  }
  [content addSubview:overlay positioned:NSWindowAbove relativeTo:_row];
  XNPinEdges(overlay, _row, NSEdgeInsetsZero);
}

- (NSArray<NSButton*>*)extensionButtons {
  return _extensionButtons ?: @[];
}

- (NSButton*)puzzleButton {
  return _puzzle;
}

- (NSButton*)downloadsButton {
  return _downloads;
}

- (NSButton*)moreButton {
  return _more;
}

- (BOOL)downloadsProgressShown {
  return _downloads.ringShown;
}

- (BOOL)downloadsBadgeShown {
  return _downloads.badgeShown;
}

- (void)reload {
  XNTab* tab = _model.store.activeTab;
  _back.enabled = tab.canGoBack;
  _forward.enabled = tab.canGoForward;
  BOOL loading = tab.loading;
  [_reload setSymbol:loading ? @"xmark" : @"arrow.clockwise" pointSize:12];
  XNSetToolTipIfChanged(_reload, loading ? @"Stop loading this page" : @"Reload");
  _reload.enabled = tab && !tab.isNewTabPage;
  if (!_omnibox.editing) {
    [_omnibox reload];
  }
}

#pragma mark Actions

- (void)goBack:(id)sender {
  [_model goBack];
}

// Share lives in the ⋯ menu (no toolbar button): the macOS share menu for
// the page's URL, after "Save Page As…"; disabled on a New Tab page.
- (NSMenu*)makeAppMenu {
  NSMenu* menu = XNCreateBrowserAppMenu(_model, _commandTarget);
  XNTab* tab = _model.store.activeTab;
  NSURL* url = tab && !tab.isNewTabPage ? [NSURL URLWithString:tab.url] : nil;
  NSMenuItem* share = nil;
  if (url) {
    NSSharingServicePicker* picker = [[NSSharingServicePicker alloc] initWithItems:@[ url ]];
    share = picker.standardShareMenuItem;
    share.title = @"Share";
    // The item does not own its picker: the menu keeps it alive.
    static char kSharePickerKey;
    objc_setAssociatedObject(menu, &kSharePickerKey, picker, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  } else {
    share = [[NSMenuItem alloc] initWithTitle:@"Share" action:nil keyEquivalent:@""];
    share.enabled = NO;
  }
  share.image = [NSImage imageWithSystemSymbolName:@"square.and.arrow.up" accessibilityDescription:nil];
  NSInteger save = [menu indexOfItemWithTitle:@"Save Page As…"];
  [menu insertItem:share atIndex:save >= 0 ? save + 1 : menu.numberOfItems];
  return menu;
}

// The 3-dot menu: Chromium's app menu commands plus the Xenon ones.
- (void)showAppMenu:(id)sender {
  [self closePopover];
  NSMenu* menu = [self makeAppMenu];
  if (_menuPresenter) {
    _menuPresenter(menu, _more);
    return;
  }
  [self.window makeKeyAndOrderFront:nil];
  const NSRect b = _more.bounds;
  [menu popUpMenuPositioningItem:nil
                      atLocation:NSMakePoint(NSMaxX(b) + 4 - menu.size.width,
                                             _more.isFlipped ? NSMaxY(b) + 4 : -4)
                          inView:_more];
}

- (void)goForward:(id)sender {
  [_model goForward];
}

- (void)reloadOrStop:(id)sender {
  if (_model.store.activeTab.loading) {
    [_model stopLoading];
  } else {
    [_model reload];
  }
}

+ (NSView*)popoverHostForContent:(NSView*)view width:(CGFloat)width {
  XNPopoverContent* c = [[XNPopoverContent alloc] initWithView:view width:width];
  NSView* host = c.view;
  objc_setAssociatedObject(host, "xn.popoverContent", c,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return host;
}

- (void)showPopoverWithView:(NSView*)view
                      width:(CGFloat)width
                 relativeTo:(NSView*)anchor
                       kind:(XNToolbarPopoverKind)kind {
  [self closePopover];
  NSPopover* popover = [[NSPopover alloc] init];
  popover.behavior = NSPopoverBehaviorTransient;
  popover.delegate = self;
  // Match the window (Chromium's window may not follow the app appearance).
  popover.appearance = anchor.effectiveAppearance;
  _popoverContent = [[XNPopoverContent alloc] initWithView:view width:width];
  popover.contentViewController = _popoverContent;
  _popover = popover;
  _popoverKind = kind;
  [popover showRelativeToRect:anchor.bounds
                       ofView:anchor
                preferredEdge:NSRectEdgeMaxY];
  XNApplyCommandBarMaterialToPopover(popover);
}

- (void)closePopover {
  NSPopover* popover = _popover;
  _popover = nil;
  _popoverContent = nil;
  _popoverKind = XNToolbarPopoverNone;
  [popover close];
}

- (void)popoverDidClose:(NSNotification*)note {
  if (note.object == _popover) {
    _popover = nil;
    _popoverContent = nil;
    _popoverKind = XNToolbarPopoverNone;
  }
}

- (void)replacePopoverView:(NSView*)view {
  [_popoverContent replaceView:view];
  _popover.contentSize = _popoverContent.preferredContentSize;
}

#pragma mark Page info (mock)

- (void)showMockPageInfoFrom:(NSView*)anchor {
  XNTab* tab = _model.store.activeTab;
  NSString* host = [NSURL URLWithString:tab.url].host ?: tab.url;
  BOOL secure = tab.securityState == XNSecurityStateSecure;
  NSTextField* title =
      XNLabel(host ?: @"", [XNTheme fontOfSize:13 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  NSTextField* state = XNLabel(
      secure ? @"Connection is secure" : @"Connection is not secure",
      [XNTheme fontOfSize:12 weight:NSFontWeightRegular], XNSecondaryTextColor());
  NSButton* cookies = XNCreateTextButton(@"Cookies and site data", nil, nil);
  NSButton* settings = XNCreateTextButton(@"Site settings", nil, nil);
  NSStackView* stack = XNVStack(
      @[ title, state, XNCreateSeparator(), cookies, settings ], 8);
  [self showPopoverWithView:stack
                      width:280
                 relativeTo:anchor
                       kind:XNToolbarPopoverPageInfo];
}

#pragma mark Extensions

// Pinned actions get buttons (pin order, at most kXNMaxToolbarExtensions);
// every action is listed in the puzzle menu.
- (NSArray<XNExtensionAction*>*)toolbarExtensions {
  NSMutableArray* shown = [NSMutableArray array];
  for (XNExtensionAction* a in _model.store.extensionActions) {
    if (a.pinned) [shown addObject:a];
    if (shown.count == kXNMaxToolbarExtensions) break;
  }
  return shown;
}

// Everything about the actions that the toolbar or the menu shows. The icon
// compares by identity (Chromium hands out the same image until it changes).
- (NSUInteger)extensionReloadCount {
  return _reloadExtensionsCount;
}

- (NSArray*)extensionSignature {
  NSMutableArray* sig = [NSMutableArray array];
  for (XNExtensionAction* a in _model.store.extensionActions) {
    [sig addObject:@[
      a.identifier ?: @"", a.name ?: @"", @(a.pinned), @(a.disabled),
      a.badgeText ?: NSNull.null, a.badgeTextColor ?: NSNull.null,
      a.badgeBackgroundColor ?: NSNull.null, a.color ?: NSNull.null,
      a.icon ?: NSNull.null
    ]];
  }
  return sig;
}

- (void)extensionsDidChange:(NSNotification*)note {
  [self reloadExtensions];
}

- (void)reloadExtensions {
  NSArray* signature = [self extensionSignature];
  if ([_extensionSignature isEqualToArray:signature]) return;
  _extensionSignature = signature;
  _reloadExtensionsCount++;
  NSArray<XNExtensionAction*>* actions = [self toolbarExtensions];
  NSMutableArray* buttons = [NSMutableArray array];
  // A button whose extension is still shown is kept and updated in place:
  // taking a view out of a window posts AppKit accessibility notifications
  // (destroyed) over a mach port, which crashed a process once (EXC_GUARD
  // INVALID_OPTIONS on port 0 in _NSAccessibilityRemoveAllObserversAnd-
  // SendDestroyedNotification). Only buttons whose extension left go.
  NSMutableDictionary<NSString*, XNExtensionButton*>* existing = [NSMutableDictionary dictionary];
  for (NSView* v in [_extensionStack.arrangedSubviews copy]) {
    NSString* ident = v.identifier;
    if ([v isKindOfClass:XNExtensionButton.class] && ident.length && !existing[ident]) {
      existing[ident] = (XNExtensionButton*)v;
    } else {
      [_extensionStack removeArrangedSubview:v];
      [v removeFromSuperview];
    }
  }
  NSUInteger position = 0;
  for (XNExtensionAction* action in actions) {
    XNExtensionButton* b = action.identifier ? existing[action.identifier] : nil;
    if (b) {
      [existing removeObjectForKey:action.identifier];
    } else {
      b = [[XNExtensionButton alloc] initWithFrame:NSZeroRect];
      b.target = self;
      b.action = @selector(extensionClicked:);
      b.imageScaling = NSImageScaleProportionallyDown;
      b.diameter = kExtensionButtonWidth;
      b.pillHeight = kExtensionButtonHeight;
      b.identifier = action.identifier;
    }
    [b configureWithAction:action];
    b.toolTip = action.name;
    // Disabled on this tab: greyed out.
    b.alphaValue = action.disabled ? 0.4 : 1.0;
    if ([_extensionStack.arrangedSubviews indexOfObjectIdenticalTo:b] != position) {
      // Reorder without removing the existing button from its window.
      if (b.superview == _extensionStack) [_extensionStack removeArrangedSubview:b];
      [_extensionStack insertArrangedSubview:b atIndex:position];
    }
    ++position;
    [buttons addObject:b];
  }
  for (XNExtensionButton* gone in existing.allValues) {
    [_extensionStack removeArrangedSubview:gone];
    [gone removeFromSuperview];
  }
  _extensionButtons = buttons;
  if (_popoverKind == XNToolbarPopoverExtensionsMenu) {
    [self replacePopoverView:[self extensionsMenuView]];
  }
}

- (XNExtensionAction*)actionWithIdentifier:(NSString*)identifier {
  return ItemWithID<XNExtensionAction>(_model.store.extensionActions, identifier);
}

- (void)runAction:(XNExtensionAction*)action anchor:(NSView*)anchor {
  if (!action) {
    return;
  }
  [self closePopover];
  if (![_model runExtensionAction:action anchorView:anchor]) {
    [self showMockExtensionPopup:action anchor:anchor];
  }
}

- (void)extensionClicked:(NSButton*)sender {
  [self runAction:[self actionWithIdentifier:sender.identifier] anchor:sender];
}

// Mock stand-in for an extension's popup (standalone).
- (void)showMockExtensionPopup:(XNExtensionAction*)action anchor:(NSView*)anchor {
  NSTextField* name =
      XNLabel(action.name, [XNTheme fontOfSize:13 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  NSTextField* site = XNLabel(
      [NSString stringWithFormat:@"Can read and change data on %@",
                                 [NSURL URLWithString:_model.store.activeTab.url].host
                                     ?: @"this site"],
      [XNTheme fontOfSize:11 weight:NSFontWeightRegular], XNSecondaryTextColor());
  NSTextField* allowLabel =
      XNLabel(@"Allow on this site",
              [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
              XNTheme.primaryText);
  NSSwitch* toggle = XNCreateToggle(YES, nil, nil);
  toggle.controlSize = NSControlSizeSmall;
  NSStackView* allowRow = XNHStack(@[ allowLabel, XNFlexibleSpacer(), toggle ], 8);
  NSButton* manage = XNCreateTextButton(@"Manage extension", self,
                                        @selector(manageExtensions:));
  NSStackView* stack =
      XNVStack(@[ name, site, XNCreateSeparator(), allowRow, manage ], 10);
  [allowRow.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
  [self showPopoverWithView:stack
                      width:280
                 relativeTo:anchor
                       kind:XNToolbarPopoverExtension];
}

- (NSView*)extensionsMenuView {
  NSMutableArray* rows = [NSMutableArray array];
  __weak XNToolbarBubbleView* weakSelf = self;
  for (XNExtensionAction* action in _model.store.extensionActions) {
    XNSelectableBoxView* row = PopoverRow(action.identifier, YES);
    NSString* identifier = action.identifier;
    row.onClick = ^(NSEvent* event) {
      XNToolbarBubbleView* strongSelf = weakSelf;
      if (!strongSelf) return;
      NSView* anchor = ItemWithID<NSButton>(strongSelf.extensionButtons, identifier) ?: strongSelf.puzzleButton;
      [strongSelf runAction:[strongSelf actionWithIdentifier:identifier] anchor:anchor];
    };
    NSImageView* icon = [NSImageView
        imageViewWithImage:ExtensionImage(action, kExtensionIconSize)];
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    icon.alphaValue = action.disabled ? 0.4 : 1.0;
    XNSetSize(icon, kExtensionIconSize, kExtensionIconSize);
    NSTextField* name =
        XNLabel(action.name, [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
                action.disabled ? XNSecondaryTextColor() : XNTheme.primaryText);
    name.lineBreakMode = NSLineBreakByTruncatingTail;
    [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:
                                       NSLayoutConstraintOrientationHorizontal];
    XNIconButton* pin =
        [XNIconButton buttonWithSymbol:action.pinned ? @"pin.fill" : @"pin"
                             pointSize:12
                                 alpha:0.6
                                target:self
                                action:@selector(extensionPinClicked:)];
    pin.diameter = 26;
    pin.identifier = action.identifier;
    pin.toolTip = action.pinned ? @"Unpin from toolbar" : @"Pin to toolbar";
    if (action.pinned) {
      pin.enabledTint = XNTheme.primaryText;
    }
    // Visible when pinned or while the row is hovered.
    BOOL pinned = action.pinned;
    pin.alphaValue = pinned ? 1 : 0;
    __weak XNIconButton* weakPin = pin;
    row.onHoverChanged = ^(BOOL hovered) {
      weakPin.animator.alphaValue = (pinned || hovered) ? 1 : 0;
    };
    NSStackView* line = XNHStack(@[ icon, name, XNFlexibleSpacer(), pin ], 10);
    line.edgeInsets = NSEdgeInsetsMake(0, 10, 0, 6);
    [row addSubview:line];
    XNPinEdges(line, row, NSEdgeInsetsZero);
    [row.heightAnchor constraintEqualToConstant:kPopoverRowHeight].active = YES;
    [rows addObject:row];
  }
  return PopoverList(@"Extensions", rows, @"No extensions installed",
                     FlatNativeButton(@"Manage Extensions", self, @selector(manageExtensions:)));
}

- (void)showExtensionsMenu:(id)sender {
  [self showPopoverWithView:[self extensionsMenuView]
                      width:320
                 relativeTo:_puzzle
                       kind:XNToolbarPopoverExtensionsMenu];
}

- (void)extensionPinClicked:(NSButton*)sender {
  XNExtensionAction* action = [self actionWithIdentifier:sender.identifier];
  if (action) {
    [_model setExtensionAction:action pinned:!action.pinned];
  }
}

- (void)manageExtensions:(id)sender {
  [self closePopover];
  [_model openExtensionsPage];
}

#pragma mark Downloads

- (void)downloadsDidChange:(NSNotification*)note {
  [self reloadDownloads];
  if (_popoverKind == XNToolbarPopoverDownloads) {
    [self replacePopoverView:[self downloadsView]];
  }
}

- (void)reloadDownloads {
  XNSpaceStore* store = _model.store;
  if (_popoverKind == XNToolbarPopoverDownloads) [store markDownloadsSeen];
  int64_t received = 0, total = 0;
  BOOL running = NO, unknown = NO;
  for (XNDownloadItem* item in store.downloads) {
    if (item.state != XNDownloadStateInProgress) continue;
    running = YES;
    received += item.receivedBytes;
    if (item.totalBytes > 0) total += item.totalBytes;
    else unknown = YES;
  }
  double progress = unknown || total <= 0 ? -1 : (double)received / total;
  [_downloads showRing:running progress:progress badge:store.hasUnseenDownloads];
  _downloads.toolTip =
      running ? [NSString stringWithFormat:@"Downloads — %@",
                                           progress < 0
                                               ? FormatBytes(received)
                                               : [NSString stringWithFormat:@"%.0f%%",
                                                      100.0 * progress]]
              : @"Downloads";
}

- (NSView*)downloadRowForItem:(XNDownloadItem*)item {
  BOOL complete = item.state == XNDownloadStateComplete;
  NSString* identifier = item.identifier;
  XNSelectableBoxView* row = PopoverRow(identifier, complete);
  if (complete) {
    __weak XNToolbarBubbleView* weakSelf = self;
    row.onClick = ^(NSEvent* event) {
      [weakSelf performDownloadAction:@selector(openDownload:)
                           identifier:identifier];
    };
    row.toolTip = @"Open";
  }
  NSImageView* icon = [NSImageView imageViewWithImage:FileIcon(item.fileName)];
  icon.imageScaling = NSImageScaleProportionallyUpOrDown;
  XNSetSize(icon, 24, 24);
  if (item.state == XNDownloadStateCancelled ||
      item.state == XNDownloadStateInterrupted) {
    icon.alphaValue = 0.45;
  }
  NSTextField* title =
      XNLabel(item.fileName, [XNTheme fontOfSize:13 weight:NSFontWeightMedium],
              XNTheme.primaryText);
  title.lineBreakMode = NSLineBreakByTruncatingMiddle;
  NSTextField* sub =
      XNLabel(DownloadDetail(item), [XNTheme fontOfSize:11 weight:NSFontWeightRegular],
              item.state == XNDownloadStateInterrupted ? XNTheme.destructive
                                                       : XNSecondaryTextColor());
  sub.lineBreakMode = NSLineBreakByTruncatingTail;
  NSMutableArray* lines = [NSMutableArray arrayWithObjects:title, sub, nil];
  NSProgressIndicator* bar = nil;
  if (item.state == XNDownloadStateInProgress) {
    double f = item.fraction;
    bar = XNCreateProgressBar(f < 0 ? 0 : f);
    bar.indeterminate = f < 0;
    bar.controlSize = NSControlSizeSmall;
    [lines addObject:bar];
  }
  NSStackView* text = XNVStack(lines, 2);
  text.alignment = NSLayoutAttributeLeading;
  [text setCustomSpacing:5 afterView:sub];
  for (NSView* t in lines) {
    [t setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                forOrientation:
                                    NSLayoutConstraintOrientationHorizontal];
  }
  [text setContentHuggingPriority:1
                   forOrientation:NSLayoutConstraintOrientationHorizontal];
  if (bar) {
    [bar.widthAnchor constraintEqualToAnchor:text.widthAnchor].active = YES;
  }
  NSMutableArray* views = [NSMutableArray arrayWithObjects:icon, text, nil];
  if (complete || item.state == XNDownloadStateInProgress) {
    XNIconButton* button = [XNIconButton buttonWithSymbol:complete ? @"magnifyingglass" : @"xmark.circle.fill"
                                                pointSize:complete ? 12 : 14
                                                    alpha:complete ? 0.6 : 0.5
                                                   target:self
                                                   action:complete ? @selector(revealDownloadClicked:)
                                                                   : @selector(cancelDownloadClicked:)];
    button.diameter = 26;
    button.toolTip = complete ? @"Show in Finder" : @"Cancel";
    button.identifier = identifier;
    [views addObject:button];
  }
  NSStackView* line = XNHStack(views, 12);
  line.distribution = NSStackViewDistributionFill;
  line.edgeInsets = NSEdgeInsetsMake(6, 10, 6, 8);
  [row addSubview:line];
  XNPinEdges(line, row, NSEdgeInsetsZero);
  [row.heightAnchor constraintGreaterThanOrEqualToConstant:kPopoverRowHeight]
      .active = YES;
  return row;
}

- (NSView*)downloadsView {
  NSMutableArray* rows = [NSMutableArray array];
  for (XNDownloadItem* item in _model.store.downloads) {
    if (rows.count == 6) break;
    [rows addObject:[self downloadRowForItem:item]];
  }
  return PopoverList(@"Downloads", rows, @"No downloads yet",
                     FlatNativeButton(@"Show all downloads", self, @selector(showAllDownloads:)));
}

- (void)showDownloads:(id)sender {
  [self showPopoverWithView:[self downloadsView]
                      width:360
                 relativeTo:_downloads
                       kind:XNToolbarPopoverDownloads];
  [self reloadDownloads];  // Clears the "finished" dot.
}

- (void)showDownloadsAfterCompletion {
  NSWindow* window = _downloads.window;
  // Another popover is open, or the button is not on screen: the finished dot
  // on the button is enough.
  if (_popover || !window.visible || window.miniaturized || !window.onActiveSpace ||
      _downloads.hiddenOrHasHiddenAncestor || NSIsEmptyRect(_downloads.visibleRect)) {
    return;
  }
  NSWindow* key = NSApp.keyWindow;
  NSResponder* focus = key.firstResponder;
  [self showDownloads:nil];
  // Not asked for by the user: typing stays where it was.
  if (key && NSApp.keyWindow != key) {
    [key makeKeyWindow];
    [key makeFirstResponder:focus];
  }
  [self scheduleAutoCloseOfPopover:_popover];
}

// Closes |popover| after a while, but not while the pointer is over it.
- (void)scheduleAutoCloseOfPopover:(NSPopover*)popover {
  __weak XNToolbarBubbleView* weakSelf = self;
  __weak NSPopover* weakPopover = popover;
  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kDownloadsAutoClose * NSEC_PER_SEC)),
      dispatch_get_main_queue(), ^{
        XNToolbarBubbleView* me = weakSelf;
        NSPopover* p = weakPopover;
        if (!me || !p || me->_popover != p) {
          return;
        }
        if (NSPointInRect(NSEvent.mouseLocation, p.contentViewController.view.window.frame)) {
          [me scheduleAutoCloseOfPopover:p];
        } else {
          [me closePopover];
        }
      });
}

- (void)performDownloadAction:(SEL)action identifier:(NSString*)identifier {
  XNDownloadItem* item = ItemWithID<XNDownloadItem>(_model.store.downloads, identifier);
  if (!item) {
    return;
  }
  if (action == @selector(openDownload:)) {
    [self closePopover];
    [_model openDownload:item];
  } else if (action == @selector(showDownloadInFinder:)) {
    [self closePopover];
    [_model showDownloadInFinder:item];
  } else if (action == @selector(cancelDownload:)) {
    [_model cancelDownload:item];
  }
}

- (void)cancelDownloadClicked:(NSButton*)sender {
  [self performDownloadAction:@selector(cancelDownload:)
                   identifier:sender.identifier];
}

- (void)revealDownloadClicked:(NSButton*)sender {
  [self performDownloadAction:@selector(showDownloadInFinder:)
                   identifier:sender.identifier];
}

- (void)showAllDownloads:(id)sender {
  [self closePopover];
  [_model openDownloadsPage];
}

@end
