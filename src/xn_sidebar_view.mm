// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>
#include <functional>
#include <utility>
#include <vector>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

const CGFloat kXNSidebarWidth = 248;

namespace {

// Figma 1:62: pt 14, px 10, pb 12, gap 12.
constexpr CGFloat kPadTop = 14;
constexpr CGFloat kPadSide = 10;
// A tab dragged over the favorites: the drop box extends this far beyond the
// tiles on every side, so the tiles never touch its edge (and it stays
// inside the sidebar padding).
constexpr CGFloat kFavDropPad = 6;
constexpr CGFloat kFavTileHeight = 40;
constexpr CGFloat kFavTileGap = 8;

// Tiles per row for |n| favorites in a box |width| wide: at most
// M = floor((W + gap) / (H + gap)) per row (never narrower than square),
// R = ceil(n / M) rows, C = ceil(n / R) per row (balanced), the last row
// holding the rest. Every row then shares the full width equally.
NSArray<NSNumber*>* XNFavoriteRowCounts(NSUInteger n, CGFloat width) {
  NSMutableArray<NSNumber*>* counts = [NSMutableArray array];
  if (n == 0) {
    return counts;
  }
  const NSUInteger m = std::max<NSUInteger>(
      1, (NSUInteger)floor((width + kFavTileGap) / (kFavTileHeight + kFavTileGap)));
  const NSUInteger rows = (n + m - 1) / m;
  const NSUInteger per = (n + rows - 1) / rows;
  NSUInteger left = n;
  while (left > 0) {
    const NSUInteger k = std::min(per, left);
    [counts addObject:@(k)];
    left -= k;
  }
  return counts;
}
constexpr CGFloat kPadBottom = 12;
constexpr CGFloat kSectionGap = 12;
constexpr CGFloat kTabRowHeight = 34;
constexpr CGFloat kTabRowGap = 4;
// Footer (Figma 1:104): 8pt dots with a 10pt gap; emoji mode is 15pt glyphs
// in 24pt hit targets.
constexpr CGFloat kFooterHeight = 24;
constexpr CGFloat kFooterGap = 8;  // Between a footer button and the switcher.
constexpr CGFloat kDot = 8;
constexpr CGFloat kDotGap = 10;
constexpr CGFloat kEmojiPointSize = 10.5;
constexpr CGFloat kEmojiTarget = 17;
// Comfortable gap between emojis; shrinks to the minimum before the switcher
// collapses to dots.
constexpr CGFloat kEmojiGap = 16;
constexpr CGFloat kEmojiMinGap = 4;
constexpr CGFloat kUnselectedEmojiAlpha = 0.45;
// Title trailing inset with / without the close button showing.
// Each folder level indents rows this far (capped at kMaxIndentDepth levels).
constexpr CGFloat kFolderIndent = 14;
constexpr NSInteger kMaxIndentDepth = 5;
constexpr CGFloat kTitleInsetWithClose = 28;
constexpr CGFloat kTitleInsetNoClose = 10;
// Space swipe.
constexpr CGFloat kEdgeFade = 9;             // Soft fade at clipped page edges.
constexpr CGFloat kSwipeGap = 20;            // Between side-by-side pages.
constexpr CGFloat kSwipeDecideDistance = 3;
constexpr CGFloat kSwipeDeadZone = 2.5;       // Below this a release is jitter.
constexpr CFTimeInterval kMouseDebounce = 0.15;
// A committed slide tells the model it is nearly there once the page has this
// fraction of a pitch left (the last, slow part of the spring), so the window
// can crossfade its page while the sidebar settles.
constexpr CGFloat kSlideNearEndFraction = 0.06;
constexpr CGFloat kSwipeSpringOmega = 28;     // Critically damped, ~0.23s.
constexpr CGFloat kSwipeRubber = 0.55;
// Tab drag-to-reorder.
constexpr CGFloat kDragThreshold = 4;
constexpr CGFloat kDragLiftScale = 1.03;
constexpr CFTimeInterval kDragLiftDuration = 0.15;
constexpr CFTimeInterval kDragLandDuration = 0.2;
constexpr CGFloat kDragGhostAlpha = 0.3;
constexpr CGFloat kDragEdgeZone = 14;           // Pointer-to-edge distance.
constexpr CFTimeInterval kDragEdgeDwell = 0.5;  // Edge hold before a switch.
constexpr CFTimeInterval kDragGlowFadeOut = 0.12;
constexpr CGFloat kDragGlowWidth = 30;
constexpr CGFloat kDragBall = 6;
constexpr CGFloat kDragLine = 2;
// Balls sit just outside the row edges, bracketing the slot.
constexpr CGFloat kDragBallOutset = 5;
constexpr CGFloat kDragAutoScrollZone = 32;
constexpr CGFloat kDragAutoScrollSpeed = 520;  // pt/s at the edge.

// Real favicon when the model has one, else the colour swatch.
// In the real browser a missing favicon is a neutral globe, never a swatch.
void ShowFavicon(XNBoxView* view, XNTab* tab) {
  if (!tab.favicon && XNTheme.symbolPlaceholders) {
    view.contentsImage =
        [XNTheme globePlaceholderWithSize:16 appearance:view.effectiveAppearance];
    view.fillColor = nil;
    return;
  }
  view.contentsImage = tab.favicon;
  view.fillColor = tab.favicon ? nil : tab.faviconColor;
}

// Row updates re-apply the same text on every model change.
void SetTextIfChanged(NSTextField* field, NSString* text) {
  NSString* value = text ?: @"";
  if (![field.stringValue isEqualToString:value]) {
    field.stringValue = value;
  }
}

// Every live sidebar (drop targets of a tab dragged out of another window).
NSHashTable* AllSidebars() {
  static NSHashTable* sidebars = [NSHashTable weakObjectsHashTable];
  return sidebars;
}

BOOL gTestIgnoresOtherApps = NO;

}  // namespace

NSArray<NSNumber*>* XNFavoriteRowCountsForTesting(NSUInteger n, CGFloat width) {
  return XNFavoriteRowCounts(n, width);
}

#pragma mark - XNTabMediaControlsView

namespace {

// Row buttons: 18pt targets with a 2pt gap; tile badges: 14pt in the top
// corners, 2pt in.
constexpr CGFloat kMediaRowDiameter = 18;
constexpr CGFloat kMediaRowGap = 2;
constexpr CGFloat kMediaTileDiameter = 14;
constexpr CGFloat kMediaTileInset = 2;
constexpr CFTimeInterval kMediaInDuration = 0.18;
constexpr CFTimeInterval kMediaOutDuration = 0.14;
constexpr CGFloat kMediaStartScale = 0.6;

// A scale of |scale| about the centre of a |size| square layer (NSView
// layers are anchored at their origin).
CATransform3D MediaScale(CGFloat scale, CGFloat size) {
  CATransform3D t = CATransform3DMakeTranslation(size / 2, size / 2, 0);
  t = CATransform3DScale(t, scale, scale, 1);
  return CATransform3DTranslate(t, -size / 2, -size / 2, 0);
}

}  // namespace

// Keyboard focus ring: a 2pt accent outline over a row / tile. It never takes
// the pointer.
@interface XNFocusRingView : NSView
@property(nonatomic) CGFloat radius;
@end
static NSUInteger gAccessibilityValueChanges = 0;
NSUInteger XNSidebarAccessibilityValueChangeCount(void) {
  return gAccessibilityValueChanges;
}

@implementation XNFocusRingView
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
- (BOOL)isAccessibilityElement {
  return NO;
}
- (BOOL)wantsUpdateLayer {
  return YES;
}
- (void)updateLayer {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    self.layer.borderColor = NSColor.keyboardFocusIndicatorColor.CGColor;
  }];
  self.layer.borderWidth = 2;
  self.layer.cornerRadius = _radius;
}
- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  self.needsDisplay = YES;
}
@end

static XNFocusRingView* FocusRingOf(NSView* host) {
  for (NSView* v in host.subviews) {
    if ([v isKindOfClass:XNFocusRingView.class]) return (XNFocusRingView*)v;
  }
  return nil;
}

static void XNSetFocusRing(NSView* host, BOOL on, CGFloat radius) {
  XNFocusRingView* ring = FocusRingOf(host);
  if (!on) {
    ring.hidden = YES;
    return;
  }
  if (!ring) {
    ring = [[XNFocusRingView alloc] initWithFrame:host.bounds];
    ring.wantsLayer = YES;
    ring.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    ring.translatesAutoresizingMaskIntoConstraints = YES;
    [host addSubview:ring];
  }
  ring.radius = radius;
  ring.hidden = NO;
  ring.frame = host.bounds;
  ring.needsDisplay = YES;
}

static BOOL XNHasFocusRing(NSView* host) {
  XNFocusRingView* ring = FocusRingOf(host);
  return ring && !ring.hidden;
}

@implementation XNTabMediaControlsView {
  XNIconButton* _mute;
  XNIconButton* _playPause;
  NSLayoutConstraint* _width;          // Rows only.
  NSLayoutConstraint* _playTrailing;   // Rows only.
  NSUInteger _muteGeneration;
  NSUInteger _playGeneration;
}

- (instancetype)initCompact:(BOOL)compact {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _compact = compact;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    const CGFloat d = compact ? kMediaTileDiameter : kMediaRowDiameter;
    const CGFloat pt = compact ? 7.5 : 9.5;
    _mute = [XNIconButton buttonWithSymbol:@"speaker.wave.2.fill"
                                 pointSize:pt
                                     alpha:0.6
                                    target:self
                                    action:@selector(muteClicked:)];
    _playPause = [XNIconButton buttonWithSymbol:@"pause.fill"
                                      pointSize:pt
                                          alpha:0.6
                                         target:self
                                         action:@selector(playPauseClicked:)];
    for (XNIconButton* b in @[ _playPause, _mute ]) {
      b.diameter = d;
      b.hidden = YES;
      [self addSubview:b];
    }
    if (compact) {
      XNActivate(@[
        [_playPause.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                                 constant:kMediaTileInset],
        [_playPause.topAnchor constraintEqualToAnchor:self.topAnchor
                                             constant:kMediaTileInset],
        [_mute.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                             constant:-kMediaTileInset],
        [_mute.topAnchor constraintEqualToAnchor:self.topAnchor
                                        constant:kMediaTileInset],
      ]);
    } else {
      _width = [self.widthAnchor constraintEqualToConstant:0];
      _playTrailing = [_playPause.trailingAnchor
          constraintEqualToAnchor:self.trailingAnchor];
      XNActivate(@[
        _width,
        _playTrailing,
        [self.heightAnchor constraintEqualToConstant:d],
        [_mute.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_mute.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_playPause.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      ]);
    }
    [self applyMuted:NO];
    [self applyPlayback:XNMediaPlaybackStatePlaying];
  }
  return self;
}

- (NSButton*)muteButton {
  return _mute;
}

- (NSButton*)playPauseButton {
  return _playPause;
}

- (CGFloat)contentWidth {
  if (_compact) {
    return 0;
  }
  const NSInteger n = (_muteShown ? 1 : 0) + (_playPauseShown ? 1 : 0);
  return n ? n * kMediaRowDiameter + (n - 1) * kMediaRowGap : 0;
}

- (void)applyMuted:(BOOL)muted {
  [_mute setSymbol:muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill"
         pointSize:_compact ? 7.5 : 9.5];
  NSString* label = muted ? @"Unmute Tab" : @"Mute Tab";
  if (![_mute.toolTip isEqualToString:label]) {
    _mute.toolTip = label;
    _mute.accessibilityLabel = label;
  }
}

- (void)applyPlayback:(XNMediaPlaybackState)state {
  const BOOL paused = state == XNMediaPlaybackStatePausedByUser;
  [_playPause setSymbol:paused ? @"play.fill" : @"pause.fill"
              pointSize:_compact ? 7.5 : 9.5];
  NSString* label = paused ? @"Play Media" : @"Pause Media";
  if (![_playPause.toolTip isEqualToString:label]) {
    _playPause.toolTip = label;
    _playPause.accessibilityLabel = label;
  }
}

// Shows / hides |button|: a fade + scale from / to kMediaStartScale, or at
// once. |generation| drops the completion of a superseded fade-out.
- (void)setButton:(XNIconButton*)button
            shown:(BOOL)shown
         animated:(BOOL)animated
       generation:(NSUInteger*)generation {
  const NSUInteger gen = ++*generation;
  CALayer* layer = button.layer;
  [layer removeAnimationForKey:@"xn.mediaScale"];
  const CGFloat d = button.diameter;
  if (!animated) {
    button.alphaValue = 1;
    layer.transform = CATransform3DIdentity;
    XNSetHiddenIfChanged(button, !shown);
    return;
  }
  CABasicAnimation* scale = [CABasicAnimation animationWithKeyPath:@"transform"];
  scale.fromValue = [NSValue
      valueWithCATransform3D:shown ? MediaScale(kMediaStartScale, d) : CATransform3DIdentity];
  scale.toValue = [NSValue
      valueWithCATransform3D:shown ? CATransform3DIdentity : MediaScale(kMediaStartScale, d)];
  scale.duration = shown ? kMediaInDuration : kMediaOutDuration;
  scale.timingFunction =
      [CAMediaTimingFunction functionWithName:shown ? kCAMediaTimingFunctionEaseOut
                                                    : kCAMediaTimingFunctionEaseIn];
  if (shown) {
    if (button.hidden) {
      button.alphaValue = 0;
      button.hidden = NO;
    }
    layer.transform = CATransform3DIdentity;
    [layer addAnimation:scale forKey:@"xn.mediaScale"];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
      context.duration = kMediaInDuration;
      button.animator.alphaValue = 1;
    }];
    return;
  }
  if (button.hidden) {
    return;
  }
  scale.fillMode = kCAFillModeForwards;
  scale.removedOnCompletion = NO;
  [layer addAnimation:scale forKey:@"xn.mediaScale"];
  __weak XNIconButton* weakButton = button;
  __weak XNTabMediaControlsView* weakSelf = self;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = kMediaOutDuration;
    button.animator.alphaValue = 0;
  }];
  // A timer in the common modes, not the group's completion handler or
  // dispatch_after: it also fires in nested run loops (event tracking, tests).
  NSTimer* timer = [NSTimer
      timerWithTimeInterval:kMediaOutDuration
                    repeats:NO
                      block:^(NSTimer*) {
        XNTabMediaControlsView* strong = weakSelf;
        XNIconButton* b = weakButton;
        if (!strong || !b) return;
        const NSUInteger now =
            b == strong->_mute ? strong->_muteGeneration : strong->_playGeneration;
        if (now != gen) return;  // Shown again since.
        [b.layer removeAnimationForKey:@"xn.mediaScale"];
        b.layer.transform = CATransform3DIdentity;
        b.hidden = YES;
        b.alphaValue = 1;
      }];
  [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

- (void)updateForTab:(XNTab*)tab animated:(BOOL)animated {
  animated = animated && ![XNSidebarView reduceMotion];
  const BOOL mute = tab.showsMuteControl;
  const BOOL play = tab.showsPlaybackControl;
  if (mute) {
    [self applyMuted:tab.muted];
  }
  if (play) {
    [self applyPlayback:tab.mediaPlaybackState];
  }
  const CGFloat oldWidth = self.contentWidth;
  if (mute != _muteShown) {
    _muteShown = mute;
    [self setButton:_mute shown:mute animated:animated generation:&_muteGeneration];
  }
  if (play != _playPauseShown) {
    _playPauseShown = play;
    [self setButton:_playPause shown:play animated:animated generation:&_playGeneration];
  }
  if (!_compact) {
    XNSetConstantIfChanged(_playTrailing,
                           _muteShown ? -(kMediaRowDiameter + kMediaRowGap) : 0);
    XNSetConstantIfChanged(_width, self.contentWidth);
  }
  if (self.contentWidth != oldWidth && _onContentWidthChanged) {
    _onContentWidthChanged();
  }
}

// Only a shown button takes a click; the rest of the view is transparent
// (the row / tile under it gets it).
- (NSView*)hitTest:(NSPoint)point {
  NSPoint p = [self convertPoint:point fromView:self.superview];
  for (XNIconButton* b in @[ _mute, _playPause ]) {
    const BOOL shown = b == _mute ? _muteShown : _playPauseShown;
    if (shown && !b.hidden && NSPointInRect([b convertPoint:p fromView:self], b.bounds)) {
      return b;
    }
  }
  return nil;
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

- (void)muteClicked:(id)sender {
  if (_onToggleMute) {
    _onToggleMute();
  }
}

- (void)playPauseClicked:(id)sender {
  if (_onTogglePlayPause) {
    _onTogglePlayPause();
  }
}

@end

#pragma mark - XNSidebarTabRow

@implementation XNSidebarItemView {
  NSPoint _dragStart;
  BOOL _dragArmed;
 @protected
  XNTab* _tab;
  XNTabMediaControlsView* _media;
  NSString* _postedValue;
}

@synthesize tab = _tab;
@synthesize mediaControls = _media;

- (void)prepareForReuse {
  [super prepareForReuse];
  _dragArmed = NO;
}

- (BOOL)canBeginDrag {
  return YES;
}

- (void)mouseDown:(NSEvent*)event {
  _dragStart = event.locationInWindow;
  _dragArmed = self.canBeginDrag && _onDragBegin != nil;
  [super mouseDown:event];
}

- (void)mouseDragged:(NSEvent*)event {
  [super mouseDragged:event];
  if (!_dragArmed) {
    return;
  }
  NSPoint p = event.locationInWindow;
  if (hypot(p.x - _dragStart.x, p.y - _dragStart.y) > kDragThreshold) {
    _dragArmed = NO;
    [self cancelMouseTracking];
    if (_onDragBegin) _onDragBegin(event, _dragStart);
  }
}

- (void)mouseUp:(NSEvent*)event {
  _dragArmed = NO;
  [super mouseUp:event];
}

- (BOOL)isAccessibilityElement {
  return YES;
}

- (NSArray*)accessibilityChildren {
  return @[];
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
  return _menuProvider ? _menuProvider() : nil;
}

- (id)accessibilityValue {
  NSMutableArray* state = [NSMutableArray array];
  if (self.isAccessibilitySelected) [state addObject:@"selected"];
  if (_tab.pinned) [state addObject:@"pinned"];
  if (_tab.muted) {
    [state addObject:@"muted"];
  } else if (_tab.audible) {
    [state addObject:@"playing audio"];
  }
  return [state componentsJoinedByString:@", "];
}

// The tab mutates before the view hears about it. Compare with the last
// value announced to VoiceOver, not a second read of the live model.
- (void)postAccessibilityValueChangeIfNeeded {
  NSString* value = [self accessibilityValue];
  if (_postedValue && ![_postedValue isEqualToString:value]) {
    ++gAccessibilityValueChanges;
    NSAccessibilityPostNotification(self, NSAccessibilityValueChangedNotification);
  }
  _postedValue = value;
}

- (void)setKeyFocused:(BOOL)keyFocused {
  XNSetFocusRing(self, keyFocused, 10);
}

- (BOOL)keyFocused {
  return XNHasFocusRing(self);
}

@end

@implementation XNSidebarTabRow {
  XNBoxView* _favicon;
  NSProgressIndicator* _spinner;
  XNFadingLabel* _title;
  XNIconButton* _close;
  BOOL _closeIsMinus;  // Pinned rows: "close but keep pinned".
  NSLayoutConstraint* _mediaTrailing;
  NSLayoutConstraint* _titleTrailing;
  NSLayoutConstraint* _heightConstraint;
  NSLayoutConstraint* _faviconLeading;
  BOOL _spinning;
}

- (instancetype)initWithTab:(XNTab*)tab active:(BOOL)active {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _tab = tab;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.cornerRadius = 10;
    self.pressEffect = YES;
    self.pressStyle = XNPressStyleShrink;
    self.glassOnPress = YES;
    self.glassStyleClear = YES;
    self.shadowRadius = 1.5;
    self.shadowOffsetY = 1;
    self.selectedTint = XNTheme.selectionGlassTint;
    self.toolTip = tab.url;

    _favicon = [[XNBoxView alloc] init];
    ShowFavicon(_favicon, tab);
    _favicon.cornerRadius = 4;
    XNSetSize(_favicon, 16, 16);
    [self addSubview:_favicon];

    _spinner = XNCreateThrobber();
    [_spinner stopAnimation:nil];
    [self addSubview:_spinner];

    _title = [[XNFadingLabel alloc]
        initWithText:tab.title
                font:[XNTheme fontOfSize:13 weight:NSFontWeightRegular]
               color:[XNTheme textWithAlpha:0.85]];
    [self addSubview:_title];

    _close = [XNIconButton buttonWithSymbol:@"xmark"
                                  pointSize:9
                                      alpha:0.6
                                     target:self
                                     action:@selector(closeClicked:)];
    _close.diameter = 18;
    _close.toolTip = @"Close Tab";
    _close.hidden = YES;
    [self addSubview:_close];

    // Play / pause and mute, left of the close button.
    _media = [[XNTabMediaControlsView alloc] initCompact:NO];
    __weak XNSidebarTabRow* weakRow = self;
    _media.onToggleMute = ^{
      XNSidebarTabRow* row = weakRow;
      if (row.onToggleMute) row.onToggleMute();
    };
    _media.onTogglePlayPause = ^{
      XNSidebarTabRow* row = weakRow;
      if (row.onTogglePlayPause) row.onTogglePlayPause();
    };
    _media.onContentWidthChanged = ^{
      [weakRow xn_layoutTrailing];
    };
    [self addSubview:_media];
    _mediaTrailing = [_media.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                                           constant:-6];

    _heightConstraint = [self.heightAnchor constraintEqualToConstant:kTabRowHeight];
    _heightConstraint.active = YES;
    _faviconLeading = [_favicon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                                             constant:10];
    XNActivate(@[
      _faviconLeading,
      [_favicon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_spinner.centerXAnchor constraintEqualToAnchor:_favicon.centerXAnchor],
      [_spinner.centerYAnchor constraintEqualToAnchor:_favicon.centerYAnchor],
      [_title.leadingAnchor constraintEqualToAnchor:_favicon.trailingAnchor
                                           constant:8],
      [_title.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_close.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                            constant:-6],
      [_close.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      _mediaTrailing,
      [_media.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]);
    [_media updateForTab:tab animated:NO];
    // The title always ends before the close button when it is visible
    // (6 + 18 + 4 from the edge), and gets the room back when it is hidden.
    _titleTrailing = [_title.trailingAnchor
        constraintEqualToAnchor:self.trailingAnchor
                       constant:-kTitleInsetNoClose];
    _titleTrailing.active = YES;

    __weak XNSidebarTabRow* weakSelf = self;
    self.onHoverChanged = ^(BOOL hovered) {
      [weakSelf refreshState];
    };
    self.onClick = ^(NSEvent* event) {
      XNSidebarTabRow* row = weakSelf;
      const NSEventModifierFlags mods =
          event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift);
      if (mods && row.onModifiedClick) {
        row.onModifiedClick(event);
        return;
      }
      if (row.onSelect) {
        row.onSelect();
      }
    };
    self.active = active;
    _postedValue = [self accessibilityValue];  // Construction announces nothing.
  }
  return self;
}

- (void)setDepth:(NSInteger)depth {
  depth = MAX(0, depth);
  if (_depth == depth) return;
  _depth = depth;
  XNSetConstantIfChanged(_faviconLeading, 10 + MIN(depth, kMaxIndentDepth) * kFolderIndent);
}

- (void)setMultiSelected:(BOOL)multiSelected {
  if (_multiSelected == multiSelected) return;
  _multiSelected = multiSelected;
  [self refreshState];
  [self postAccessibilityValueChangeIfNeeded];
}

// Table rows get their frame from the table, not from Auto Layout.
- (void)useFrameLayout {
  _heightConstraint.active = NO;
  self.translatesAutoresizingMaskIntoConstraints = YES;
}

// A clean slate for reuse: not hovered, not pressed, not glassed, not a ghost.
- (void)prepareForReuse {
  [super prepareForReuse];
  _ghost = NO;
  _active = NO;
  _multiSelected = NO;
  self.depth = 0;
  self.alphaValue = 1;
  [self setSelectedImmediately:NO];
  XNSetHiddenIfChanged(_close, YES);
  [_media updateForTab:nil animated:NO];
  [self xn_setSpinning:NO];
}



// The media buttons sit left of the close button when it shows (else at the
// row's edge); the title ends before whatever is visible on the right.
- (void)xn_layoutTrailing {
  const BOOL closeVisible = !_close.hidden;
  const CGFloat mediaWidth = _media.contentWidth;
  const CGFloat mediaInset = closeVisible ? kTitleInsetWithClose - 2 : 6;
  XNSetConstantIfChanged(_mediaTrailing, -mediaInset);
  CGFloat titleInset = closeVisible ? kTitleInsetWithClose : kTitleInsetNoClose;
  if (mediaWidth > 0) {
    titleInset = mediaInset + mediaWidth + 4;
  }
  XNSetConstantIfChanged(_titleTrailing, -titleInset);
}

- (NSButton*)closeButton {
  return _close;
}

#pragma mark Accessibility



- (NSAccessibilityRole)accessibilityRole {
  return NSAccessibilityRowRole;
}

- (NSString*)accessibilityLabel {
  return _tab.title ?: @"";
}

- (NSString*)accessibilityHelp {
  return _tab.url;
}

- (BOOL)isAccessibilitySelected {
  return _active || _multiSelected;
}

// Outline level (rows inside folders are nested).
- (NSInteger)accessibilityDisclosureLevel {
  return _depth;
}

- (NSAccessibilitySubrole)accessibilitySubrole {
  return NSAccessibilityOutlineRowSubrole;
}



- (BOOL)accessibilityPerformPress {
  if (!_onSelect) {
    return NO;
  }
  _onSelect();
  return YES;
}

- (BOOL)accessibilityPerformDelete {
  if (!_onClose) {
    return NO;
  }
  _onClose();
  return YES;
}

- (NSArray<NSAccessibilityCustomAction*>*)accessibilityCustomActions {
  NSMutableArray* actions = [NSMutableArray array];
  __weak XNSidebarTabRow* weakSelf = self;
  [actions addObject:[[NSAccessibilityCustomAction alloc]
                         initWithName:@"Close Tab"
                              handler:^BOOL {
                                XNSidebarTabRow* row = weakSelf;
                                if (row.onClose) row.onClose();
                                return row.onClose != nil;
                              }]];
  if (_tab.showsMuteControl) {
    [actions addObject:[[NSAccessibilityCustomAction alloc]
                           initWithName:_tab.muted ? @"Unmute Tab" : @"Mute Tab"
                                handler:^BOOL {
                                  XNSidebarTabRow* row = weakSelf;
                                  if (row.onToggleMute) row.onToggleMute();
                                  return row.onToggleMute != nil;
                                }]];
  }
  if (_tab.showsPlaybackControl) {
    BOOL playing = _tab.mediaPlaybackState == XNMediaPlaybackStatePlaying;
    [actions addObject:[[NSAccessibilityCustomAction alloc]
                           initWithName:playing ? @"Pause Media" : @"Play Media"
                                handler:^BOOL {
                                  XNSidebarTabRow* row = weakSelf;
                                  if (row.onTogglePlayPause) row.onTogglePlayPause();
                                  return row.onTogglePlayPause != nil;
                                }]];
  }
  return actions;
}





- (void)xn_setSpinning:(BOOL)spinning {
  if (_spinning == spinning) {
    return;
  }
  _spinning = spinning;
  if (spinning) {
    [_spinner startAnimation:nil];
  } else {
    [_spinner stopAnimation:nil];
  }
}

// Re-targets a recycled row at |tab|, with no fade (it is a different tab).
- (void)configureWithTab:(XNTab*)tab active:(BOOL)active {
  [self prepareForReuse];
  self.keyFocused = NO;
  _tab = tab;
  XNSetToolTipIfChanged(self, tab.url);
  _title.stringValue = tab.title;
  ShowFavicon(_favicon, tab);
  [_media updateForTab:tab animated:NO];
  _active = active;
  [self setSelectedImmediately:active];
  [self refreshState];
  _postedValue = [self accessibilityValue];  // A different tab: no change to announce.
}

// The globe placeholder is cached per appearance: pick the other one.
- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  if (_tab && !_tab.favicon) {
    ShowFavicon(_favicon, _tab);
  }
}

- (void)updateFromTab {
  XNSetToolTipIfChanged(self, _tab.url);
  _title.stringValue = _tab.title;
  ShowFavicon(_favicon, _tab);
  [_media updateForTab:_tab animated:self.window != nil];
  [self refreshState];
  [self postAccessibilityValueChangeIfNeeded];
}

- (void)setActive:(BOOL)active {
  if (_active == active) {
    return;  // Model changes re-apply the same state to every visible row.
  }
  _active = active;
  [self refreshState];
  [self postAccessibilityValueChangeIfNeeded];
}

- (void)setGhost:(BOOL)ghost {
  if (_ghost == ghost) {
    return;
  }
  _ghost = ghost;
  self.alphaValue = ghost ? kDragGhostAlpha : 1;
  [self refreshState];
}

- (BOOL)canBeginDrag {
  return !_ghost;
}

- (void)refreshState {
  BOOL hovered = self.hovered;
  if (_ghost) {
    // The dragged tab's "shadow": same footprint, faint fill, no glass.
    self.selected = NO;
    self.fillColor = [XNTheme textWithAlpha:0.12];
    self.shadowColor = nil;
    XNSetHiddenIfChanged(_close, YES);
    [self xn_layoutTrailing];
    return;
  }
  self.selected = _active;
  self.borderColor = _multiSelected ? [XNTheme.accent colorWithAlphaComponent:0.7] : nil;
  self.borderWidth = _multiSelected ? 1.5 : 0;
  if (_active) {
    // Real glass on macOS 26+, flat fill + shadow below that.
    BOOL glass = XNSelectableBoxView.usesGlassSelection;
    self.fillColor = glass ? nil : XNTheme.tabActiveFill;
    self.shadowColor = glass ? nil : XNTheme.tabActiveShadow;
    _title.font = [XNTheme fontOfSize:13 weight:NSFontWeightMedium];
    _title.textColor = XNTheme.primaryText;
  } else {
    self.fillColor = _multiSelected ? [XNTheme.accent colorWithAlphaComponent:0.22]
                                    : (hovered ? XNTheme.tabHoverFill : nil);
    self.shadowColor = nil;
    _title.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
    _title.textColor = [XNTheme textWithAlpha:0.85];
  }
  // A pinned tab's close button is a minus (it closes the page, the tab stays
  // pinned); a closed pinned tab is dimmed and has nothing left to close.
  const BOOL pinned = _tab.pinned;
  if (pinned != _closeIsMinus) {
    _closeIsMinus = pinned;
    [_close setSymbol:pinned ? @"minus" : @"xmark" pointSize:pinned ? 10 : 9];
    _close.toolTip = pinned ? @"Close Tab (stays pinned)" : @"Close Tab";
    _close.accessibilityLabel = _close.toolTip;
  }
  const BOOL closedPinned = pinned && _tab.unloaded;
  if (closedPinned && !_active) {
    _title.textColor = [XNTheme textWithAlpha:0.5];
  }
  BOOL closeVisible = (hovered || _active) && !closedPinned;
  XNSetHiddenIfChanged(_close, !closeVisible);
  [self xn_layoutTrailing];
  BOOL loading = _tab.loading;
  XNSetHiddenIfChanged(_favicon, loading);
  [self xn_setSpinning:loading];
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  [self refreshState];
}

- (void)closeClicked:(id)sender {
  if (_onClose) {
    _onClose();
  }
}

- (void)otherMouseUp:(NSEvent*)event {
  // Middle click closes, like every browser.
  if (event.buttonNumber == 2 && _onClose) {
    _onClose();
    return;
  }
  [super otherMouseUp:event];
}



@end

#pragma mark - Favorite tile

@interface XNFavoriteTile : XNSidebarItemView
- (instancetype)initWithTab:(XNTab*)tab selected:(BOOL)selected;
- (void)updateFromTab:(XNTab*)tab;
@end

@implementation XNFavoriteTile {
  XNBoxView* _icon;
}

// The tile itself takes every click (its icon is decorative), except on a
// shown media badge.
- (NSView*)hitTest:(NSPoint)point {
  NSPoint p = [self convertPoint:point fromView:self.superview];
  if (!NSPointInRect(p, self.bounds)) {
    return nil;
  }
  NSView* badge = [_media hitTest:p];
  return badge ?: self;
}

- (NSAccessibilityRole)accessibilityRole {
  return NSAccessibilityButtonRole;
}

- (NSString*)accessibilityLabel {
  return _tab.title.length ? _tab.title : (_tab.homeTitle ?: @"");
}

- (BOOL)isAccessibilitySelected {
  return self.selected;
}

- (BOOL)accessibilityPerformPress {
  if (!self.onClick) {
    return NO;
  }
  self.onClick((NSEvent* _Nonnull)NSApp.currentEvent);  // The handlers ignore the event.
  return YES;
}

- (void)setSelected:(BOOL)selected {
  [super setSelected:selected];
  self.fillColor = XNSelectableBoxView.usesGlassSelection
                       ? nil
                       : (selected ? XNTheme.pinnedTileFill
                                   : XNTheme.pinnedTileRestFill);
  [self postAccessibilityValueChangeIfNeeded];
}

- (void)updateFromTab:(XNTab*)tab {
  _tab = tab;
  XNSetToolTipIfChanged(self, tab.title);
  ShowFavicon(_icon, tab);
  [_media updateForTab:tab animated:self.window != nil];
  [self postAccessibilityValueChangeIfNeeded];
}

- (instancetype)initWithTab:(XNTab*)tab selected:(BOOL)selected {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _tab = tab;
    self.cornerRadius = 10;
    self.pressEffect = YES;
    self.pressStyle = XNPressStyleShrink;
    self.glassOnPress = YES;
    self.glassStyleClear = YES;
    self.restingGlass = YES;
    self.hoverFillColor = XNTheme.pinnedTileHoverFill;
    self.selectedTint = XNTheme.selectionGlassTint;
    self.toolTip = tab.title;
    // Tiles rest on Clear Liquid Glass; selection / press blooms more glass
    // above it. The flat fill is the macOS < 26 fallback.
    self.selected = selected;
    self.fillColor = XNSelectableBoxView.usesGlassSelection
                         ? nil
                         : (selected ? XNTheme.pinnedTileFill
                                     : XNTheme.pinnedTileRestFill);
    _postedValue = [self accessibilityValue];  // Construction announces nothing.
    // Height fixed; the width comes from the row (equal shares of the full
    // box width), never narrower than square.
    XNActivate(@[
      [self.heightAnchor constraintEqualToConstant:kFavTileHeight],
      [self.widthAnchor constraintGreaterThanOrEqualToConstant:kFavTileHeight],
    ]);
    XNBoxView* icon = [[XNBoxView alloc] init];
    _icon = icon;
    ShowFavicon(icon, tab);
    icon.cornerRadius = 5;
    XNSetSize(icon, 18, 18);
    [self addSubview:icon];
    XNActivate(@[
      [icon.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
      [icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]);
    _media = [[XNTabMediaControlsView alloc] initCompact:YES];
    [self addSubview:_media];
    XNPinEdges(_media, self, NSEdgeInsetsZero);
    [_media updateForTab:tab animated:NO];
  }
  return self;
}
@end

#pragma mark - Space switcher

// One entry of the footer space switcher: an emoji with a small hit target
// (selection is shown by opacity only, no background), or a plain dot in
// collapsed mode.
@interface XNSpaceItemView : XNSelectableBoxView
- (instancetype)initWithSpace:(XNSpace*)space;
@property(nonatomic) BOOL dotMode;
@property(nonatomic) BOOL current;
// 0...1 emphasis (1 = current); setCurrent: snaps it. Used for live swipes.
@property(nonatomic) CGFloat emphasis;
// Drag to reorder: fired once when a press moves more than 4pt (the click is
// cancelled), then with each drag / the mouse-up (|ended|).
@property(nonatomic, copy, nullable) void (^onReorderDrag)(NSEvent* event, BOOL ended);
@property(nonatomic, readonly) BOOL reordering;
@end

@implementation XNSpaceItemView {
  NSTextField* _emoji;
  XNBoxView* _dot;
  NSPoint _pressStart;
  BOOL _pressArmed;
}

- (void)mouseDown:(NSEvent*)event {
  _pressStart = event.locationInWindow;
  _pressArmed = _onReorderDrag != nil;
  [super mouseDown:event];
}

- (void)mouseDragged:(NSEvent*)event {
  if (_reordering) {
    _onReorderDrag(event, NO);
    return;
  }
  [super mouseDragged:event];
  NSPoint p = event.locationInWindow;
  if (_pressArmed && hypot(p.x - _pressStart.x, p.y - _pressStart.y) > kDragThreshold) {
    _pressArmed = NO;
    _reordering = YES;
    [self cancelMouseTracking];
    _onReorderDrag(event, NO);
  }
}

- (void)mouseUp:(NSEvent*)event {
  _pressArmed = NO;
  if (_reordering) {
    _reordering = NO;
    _onReorderDrag(event, YES);
    return;
  }
  [super mouseUp:event];
}

- (instancetype)initWithSpace:(XNSpace*)space {
  if ((self = [super initWithFrame:NSZeroRect])) {
    self.toolTip = space.name;
    // VoiceOver and UI tests find the button by the Space's name (the emoji
    // alone says nothing).
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityButtonRole;
    self.accessibilityLabel = space.name;
    self.pressEffect = YES;
    _emoji = XNLabel(@"", [NSFont systemFontOfSize:kEmojiPointSize],
                     XNTheme.primaryText);
    XNSetIconLabel(_emoji, space.emoji);
    [self addSubview:_emoji];
    self.pressScaleView = _emoji;
    _dot = [[XNBoxView alloc] init];
    _dot.capsule = YES;
    XNSetSize(_dot, kDot, kDot);
    [self addSubview:_dot];
    XNActivate(@[
      [_emoji.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
      [_emoji.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_dot.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
      [_dot.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]);
    [self refresh];
  }
  return self;
}

- (void)setDotMode:(BOOL)dotMode {
  if (_dotMode == dotMode) {
    return;  // Every layout pass re-applies the mode.
  }
  _dotMode = dotMode;
  [self refresh];
}

- (void)setCurrent:(BOOL)current {
  CGFloat emphasis = current ? 1 : 0;
  if (_current == current && _emphasis == emphasis) {
    return;
  }
  _current = current;
  _emphasis = emphasis;
  [self refresh];
}

- (void)setEmphasis:(CGFloat)emphasis {
  if (_emphasis == emphasis) {
    return;
  }
  _emphasis = emphasis;
  [self refresh];
}

- (void)refresh {
  XNSetHiddenIfChanged(_emoji, _dotMode);
  XNSetHiddenIfChanged(_dot, !_dotMode);
  _dot.fillColor =
      _emphasis >= 0.5 ? XNTheme.spaceDotActive : XNTheme.spaceDotInactive;
  // Selection is opacity only: the current emoji is opaque, others dimmed.
  CGFloat alpha = kUnselectedEmojiAlpha + (1 - kUnselectedEmojiAlpha) * _emphasis;
  if (_emoji.alphaValue != alpha) {
    _emoji.alphaValue = alpha;
  }
}

@end

// Footer space switcher. Shows one emoji button per space; when they do not
// fit in the width it is given, collapses to the Figma dot style (8pt dots,
// gap shrinking to fit). Re-evaluated on every layout pass, so it follows
// window / sidebar resizes.
@interface XNSpaceSwitcherView : NSView
- (void)setSpaces:(NSArray<XNSpace*>*)spaces selectedIndex:(NSInteger)selected;
@property(nonatomic, copy, nullable) void (^onSelect)(NSInteger index);
// A dragged item was dropped: |from| moves to |to| (never equal).
@property(nonatomic, copy, nullable) void (^onMove)(NSInteger from, NSInteger to);
@property(nonatomic, readonly) BOOL collapsed;
// Live swipe: cross-fades the emphasis from |from| to |to| by |fraction|.
- (void)setSwipeFrom:(NSInteger)from to:(NSInteger)to fraction:(CGFloat)fraction;
@end

@implementation XNSpaceSwitcherView {
  NSArray<XNSpaceItemView*>* _items;
  NSString* _signature;
  NSInteger _selected;
  // Reorder drag: the dragged item follows the pointer, the others open a
  // gap at |_dragTarget|.
  XNSpaceItemView* _dragItem;
  NSInteger _dragFrom, _dragTarget;
  CGFloat _dragX;  // Pointer x in this view's coordinates.
  NSArray<NSNumber*>* _dragMids;  // Item centres (x) when the drag began.
}

- (void)xn_reorderItem:(XNSpaceItemView*)item index:(NSInteger)index event:(NSEvent*)event ended:(BOOL)ended {
  if (!_dragItem) {
    _dragItem = item;
    _dragFrom = _dragTarget = index;
    item.alphaValue = 0.75;
    NSMutableArray* mids = [NSMutableArray array];
    for (XNSpaceItemView* v in _items) {
      [mids addObject:@(NSMidX(v.frame))];
    }
    _dragMids = mids;
  }
  _dragX = [self convertPoint:event.locationInWindow fromView:nil].x;
  // The slot under the pointer: the number of other items left of it.
  NSInteger slot = 0;
  for (NSUInteger i = 0; i < _items.count; ++i) {
    if (_items[i] != item && _dragMids[i].doubleValue < _dragX) {
      ++slot;
    }
  }
  _dragTarget = slot;
  if (ended) {
    NSInteger from = _dragFrom, to = _dragTarget;
    _dragItem.alphaValue = 1;
    _dragItem = nil;
    self.needsLayout = YES;
    if (to != from && _onMove) {
      _onMove(from, to);
    }
    return;
  }
  self.needsLayout = YES;
  [self layoutSubtreeIfNeeded];
}

- (BOOL)isFlipped {
  return YES;
}

- (void)setSpaces:(NSArray<XNSpace*>*)spaces selectedIndex:(NSInteger)selected {
  BOOL selectionChanged = _selected != selected;
  _selected = selected;
  NSMutableString* signature = [NSMutableString string];
  for (XNSpace* space in spaces) {
    [signature appendFormat:@"%@\t%@\n", space.emoji, space.name];
  }
  if (![signature isEqualToString:_signature]) {
    _signature = signature;
    for (NSView* v in _items) {
      [v removeFromSuperview];
    }
    NSMutableArray* items = [NSMutableArray array];
    __weak XNSpaceSwitcherView* weakSelf = self;
    for (NSUInteger i = 0; i < spaces.count; ++i) {
      XNSpaceItemView* item = [[XNSpaceItemView alloc] initWithSpace:spaces[i]];
      item.translatesAutoresizingMaskIntoConstraints = YES;
      NSInteger index = i;
      item.onClick = ^(NSEvent* event) {
        if (weakSelf.onSelect) {
          weakSelf.onSelect(index);
        }
      };
      __weak XNSpaceItemView* weakItem = item;
      item.onReorderDrag = ^(NSEvent* event, BOOL ended) {
        XNSpaceItemView* strongItem = weakItem;
        if (strongItem) {
          [weakSelf xn_reorderItem:strongItem index:index event:event ended:ended];
        }
      };
      [self addSubview:item];
      [items addObject:item];
    }
    _items = items;
    selectionChanged = YES;
  }
  for (NSUInteger i = 0; i < _items.count; ++i) {
    _items[i].current = (NSInteger)i == selected;
  }
  if (selectionChanged) {
    self.needsLayout = YES;
  }
}

- (void)setSwipeFrom:(NSInteger)from to:(NSInteger)to fraction:(CGFloat)f {
  f = MAX(0, MIN(1, f));
  for (NSUInteger i = 0; i < _items.count; ++i) {
    CGFloat e = 0;
    if ((NSInteger)i == from) e = 1 - f;
    if ((NSInteger)i == to) e = from == to ? 1 : f;
    _items[i].emphasis = e;
  }
}

- (void)layout {
  [super layout];
  NSArray<XNSpaceItemView*>* items = _items;
  if (_dragItem) {
    // Preview order: the dragged item at its target slot.
    NSMutableArray* order = [_items mutableCopy];
    [order removeObjectIdenticalTo:_dragItem];
    [order insertObject:_dragItem atIndex:MIN((NSUInteger)_dragTarget, order.count)];
    items = order;
  }
  CGFloat n = items.count;
  CGFloat width = NSWidth(self.bounds);
  CGFloat height = NSHeight(self.bounds);
  // Emojis at the comfortable gap; the gap shrinks to the minimum first, and
  // only when even that does not fit do we collapse to dots.
  CGFloat emojiGap =
      n > 1 ? MIN(kEmojiGap, (width - n * kEmojiTarget) / (n - 1)) : kEmojiGap;
  _collapsed = emojiGap < kEmojiMinGap;
  if (!_collapsed) {
    CGFloat emojiPitch = kEmojiTarget + emojiGap;
    CGFloat emojiTotal = n * emojiPitch - emojiGap;
    CGFloat x = round((width - emojiTotal) / 2);
    for (XNSpaceItemView* item in items) {
      item.dotMode = NO;
      item.frame = NSMakeRect(round(x), round((height - kEmojiTarget) / 2),
                              kEmojiTarget, kEmojiTarget);
      x += emojiPitch;
    }
    [self xn_placeDraggedItem];
    return;
  }
  // Dots: 10pt gap when it fits, shrinking to 4pt for many spaces.
  CGFloat gap = n > 1 ? MIN(kDotGap, MAX(4, (width - n * kDot) / (n - 1)))
                      : kDotGap;
  CGFloat total = n * kDot + (n - 1) * gap;
  CGFloat x = (width - total) / 2 - gap / 2;
  for (XNSpaceItemView* item in items) {
    item.dotMode = YES;
    item.frame = NSMakeRect(round(x), round((height - kEmojiTarget) / 2),
                            kDot + gap, kEmojiTarget);
    x += kDot + gap;
  }
  [self xn_placeDraggedItem];
}

// The dragged item sits under the pointer, whatever slot it will land in.
- (void)xn_placeDraggedItem {
  if (!_dragItem) {
    return;
  }
  NSRect f = _dragItem.frame;
  f.origin.x = round(MAX(0, MIN(_dragX - NSWidth(f) / 2, NSWidth(self.bounds) - NSWidth(f))));
  _dragItem.frame = f;
}


@end

#pragma mark - Window controls

// Hosts the real close / miniaturize / zoom buttons inside the sidebar
// (Figma 1:63). Implements the informal hover-group hook AppKit queries so
// all three show their glyphs together when the pointer is over any of them.
@interface XNWindowControlsView : NSView
// Fullscreen: the system buttons are hidden and Xenon's own are shown.
- (void)setFullscreenStyle:(BOOL)fullscreen;
// The pointer (window coordinates) is over the group: all three glyphs show.
// Also driven by a mouse-moved monitor, so it never depends on the tracking
// area alone (which a covering view or a lost tracking pass can starve).
@property(nonatomic, readonly) BOOL mouseInside;
- (void)updateHoverFromWindowPoint:(NSPoint)windowPoint;
@end

// Fallback traffic light drawn by Xenon: AppKit hides the standalone system
// buttons in a fullscreen window, so fullscreen uses these instead.
@interface XNFallbackLightButton : NSButton
@property(nonatomic) NSInteger kind;  // NSWindowButton.
@property(nonatomic) BOOL groupHover;
@end

@implementation XNFallbackLightButton
- (instancetype)initWithKind:(NSInteger)kind {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 12, 12)])) {
    _kind = kind;
    self.bordered = NO;
    self.title = @"";
    self.focusRingType = NSFocusRingTypeNone;
    self.refusesFirstResponder = YES;
  }
  return self;
}
- (BOOL)isFlipped {
  return YES;
}
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}
- (void)setGroupHover:(BOOL)hover {
  _groupHover = hover;
  self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
  NSColor* fill = _kind == NSWindowCloseButton
                      ? [NSColor colorWithSRGBRed:1 green:0.37 blue:0.34 alpha:1]
                  : _kind == NSWindowMiniaturizeButton
                      ? [NSColor colorWithSRGBRed:1 green:0.74 blue:0.18 alpha:1]
                      : [NSColor colorWithSRGBRed:0.16 green:0.79 blue:0.25 alpha:1];
  NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
  [fill setFill];
  [[NSBezierPath bezierPathWithOvalInRect:r] fill];
  [[NSColor colorWithWhite:0 alpha:0.2] setStroke];
  [[NSBezierPath bezierPathWithOvalInRect:r] stroke];
  if (!_groupHover) {
    return;
  }
  [[NSColor colorWithWhite:0 alpha:0.55] setStroke];
  NSBezierPath* g = [NSBezierPath bezierPath];
  g.lineWidth = 1.2;
  g.lineCapStyle = NSLineCapStyleRound;
  CGFloat cx = NSMidX(self.bounds), cy = NSMidY(self.bounds);
  if (_kind == NSWindowCloseButton) {
    [g moveToPoint:NSMakePoint(cx - 2.2, cy - 2.2)];
    [g lineToPoint:NSMakePoint(cx + 2.2, cy + 2.2)];
    [g moveToPoint:NSMakePoint(cx + 2.2, cy - 2.2)];
    [g lineToPoint:NSMakePoint(cx - 2.2, cy + 2.2)];
  } else if (_kind == NSWindowMiniaturizeButton) {
    [g moveToPoint:NSMakePoint(cx - 2.6, cy)];
    [g lineToPoint:NSMakePoint(cx + 2.6, cy)];
  } else {
    // Exit fullscreen: two inward arrows.
    [g moveToPoint:NSMakePoint(cx - 2.5, cy - 0.5)];
    [g lineToPoint:NSMakePoint(cx - 0.5, cy - 0.5)];
    [g lineToPoint:NSMakePoint(cx - 0.5, cy - 2.5)];
    [g moveToPoint:NSMakePoint(cx + 2.5, cy + 0.5)];
    [g lineToPoint:NSMakePoint(cx + 0.5, cy + 0.5)];
    [g lineToPoint:NSMakePoint(cx + 0.5, cy + 2.5)];
  }
  [g stroke];
}
@end

@interface XNFullscreenLightsView : NSView
@end
@implementation XNFullscreenLightsView
- (BOOL)isFlipped {
  return YES;
}
- (BOOL)mouseDownCanMoveWindow {
  return YES;
}
@end


@implementation XNWindowControlsView {
  NSTrackingArea* _area;
  BOOL _mouseInside;
  NSArray<NSButton*>* _buttons;
  XNFullscreenLightsView* _fsLights;
  NSArray<XNFallbackLightButton*>* _fsButtons;
  id _moveMonitor;
}

- (BOOL)mouseInside {
  return _mouseInside;
}

- (void)updateHoverFromWindowPoint:(NSPoint)windowPoint {
  NSPoint p = [self convertPoint:windowPoint fromView:nil];
  BOOL inside = !self.hiddenOrHasHiddenAncestor && self.window &&
                NSPointInRect(p, NSMakeRect(0, -4, 66, 22));
  if (inside != _mouseInside) {
    [self setMouseInside:inside];
  }
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  if (_moveMonitor) {
    [NSEvent removeMonitor:_moveMonitor];
    _moveMonitor = nil;
  }
  if (!self.window) {
    return;
  }
  self.window.acceptsMouseMovedEvents = YES;
  __weak XNWindowControlsView* weakSelf = self;
  _moveMonitor = [NSEvent
      addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved | NSEventMaskMouseEntered |
                                           NSEventMaskMouseExited
                                   handler:^NSEvent*(NSEvent* e) {
                                     XNWindowControlsView* me = weakSelf;
                                     if (me && e.window == me.window) {
                                       [me updateHoverFromWindowPoint:e.locationInWindow];
                                     }
                                     return e;
                                   }];
}

- (void)dealloc {
  if (_moveMonitor) {
    [NSEvent removeMonitor:_moveMonitor];
  }
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    NSWindowStyleMask mask = NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable |
                             NSWindowStyleMaskResizable;
    NSMutableArray* buttons = [NSMutableArray array];
    for (NSNumber* kind in @[
           @(NSWindowCloseButton), @(NSWindowMiniaturizeButton),
           @(NSWindowZoomButton)
         ]) {
      NSButton* b = [NSWindow standardWindowButton:(NSWindowButton)kind.intValue
                                      forStyleMask:mask];
      if (b) {
        [self addSubview:b];
        [buttons addObject:b];
      }
    }
    _buttons = buttons;
    _fsLights = [[XNFullscreenLightsView alloc] initWithFrame:NSMakeRect(0, 0, 66, 18)];
    _fsLights.hidden = YES;
    NSMutableArray* fs = [NSMutableArray array];
    NSInteger i = 0;
    for (NSNumber* kind in @[
           @(NSWindowCloseButton), @(NSWindowMiniaturizeButton),
           @(NSWindowZoomButton)
         ]) {
      XNFallbackLightButton* b =
          [[XNFallbackLightButton alloc] initWithKind:kind.integerValue];
      b.frame = NSMakeRect(6 + 20 * i++, 0, 12, 12);
      b.target = self;
      b.action = @selector(fallbackClicked:);
      [_fsLights addSubview:b];
      [fs addObject:b];
    }
    _fsButtons = fs;
    [self addSubview:_fsLights];
  }
  return self;
}

- (void)setFullscreenStyle:(BOOL)fullscreen {
  _fsLights.hidden = !fullscreen;
  _fsLights.alphaValue = 1;
  for (NSButton* b in _buttons) {
    b.hidden = fullscreen;
  }
  for (XNFallbackLightButton* b in _fsButtons) {
    b.hidden = NO;
    b.alphaValue = 1;
  }
}

- (void)fallbackClicked:(XNFallbackLightButton*)sender {
  NSWindow* w = self.window;
  if (sender.kind == NSWindowCloseButton) {
    [w performClose:sender];
  } else if (sender.kind == NSWindowMiniaturizeButton) {
    // A fullscreen window cannot miniaturize directly: leave fullscreen first.
    if (w.styleMask & NSWindowStyleMaskFullScreen) {
      [w toggleFullScreen:sender];
    }
  } else {
    [w toggleFullScreen:sender];  // Green exits fullscreen.
  }
}

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)mouseDownCanMoveWindow {
  return YES;
}

- (void)layout {
  [super layout];
  _fsLights.frame = self.bounds;
  // Figma: 12pt circles at x = 6, 26, 46 (8pt gap), top-aligned in an 18pt
  // row. The system buttons carry a little padding around the circle.
  CGFloat x = 6;
  for (NSButton* b in _buttons) {
    NSSize s = b.frame.size;
    CGFloat dx = (s.width - 12) / 2;
    CGFloat dy = (s.height - 12) / 2;
    [b setFrameOrigin:NSMakePoint(x - dx, -dy)];
    x += 20;
  }
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_area) {
    [self removeTrackingArea:_area];
  }
  _area = [[NSTrackingArea alloc]
      initWithRect:NSMakeRect(0, -4, 66, 22)
           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
             owner:self
          userInfo:nil];
  [self addTrackingArea:_area];
}

- (void)setMouseInside:(BOOL)inside {
  _mouseInside = inside;
  for (NSButton* b in _buttons) {
    b.needsDisplay = YES;
    [b displayIfNeeded];
  }
  for (XNFallbackLightButton* b in _fsButtons) {
    b.groupHover = inside;
  }
}

- (void)mouseEntered:(NSEvent*)event {
  [self setMouseInside:YES];
}

- (void)mouseExited:(NSEvent*)event {
  [self setMouseInside:NO];
}

// Queried by the standard window button cells.
- (BOOL)_mouseInGroup:(NSButton*)button {
  return _mouseInside;
}
- (BOOL)mouseInGroup:(NSButton*)button {
  return _mouseInside;
}

@end

#pragma mark - Space header

// Small disclosure chevron; rotates -90 degrees when collapsed.
@interface XNChevronView : NSView
- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated;
@property(nonatomic, readonly) BOOL expanded;
@end

@implementation XNChevronView {
  CAShapeLayer* _shape;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _expanded = YES;
    _shape = [CAShapeLayer layer];
    _shape.fillColor = nil;
    _shape.lineWidth = 1.6;
    _shape.lineCap = kCALineCapRound;
    _shape.lineJoin = kCALineJoinRound;
    [self.layer addSublayer:_shape];
  }
  return self;
}

- (void)layout {
  [super layout];
  _shape.bounds = CGRectMake(0, 0, 10, 10);
  _shape.position = CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds));
  CGMutablePathRef path = CGPathCreateMutable();
  CGPathMoveToPoint(path, NULL, 2, 6.5);
  CGPathAddLineToPoint(path, NULL, 5, 3.5);
  CGPathAddLineToPoint(path, NULL, 8, 6.5);
  _shape.path = path;
  CGPathRelease(path);
  [self applyAngle];
  [self updateColor];
}

- (void)updateColor {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    self->_shape.strokeColor = [XNTheme textWithAlpha:0.5].CGColor;
  }];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self updateColor];
}

- (void)applyAngle {
  // The chevron points down (y is up in layer space): collapsed = right.
  _shape.transform = CATransform3DMakeRotation(_expanded ? 0 : M_PI_2, 0, 0, 1);
}

- (void)setExpanded:(BOOL)expanded animated:(BOOL)animated {
  if (_expanded == expanded) {
    return;
  }
  _expanded = expanded;
  CATransform3D old = _shape.transform;
  [self applyAngle];
  if (animated) {
    CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"transform"];
    a.fromValue = [NSValue valueWithCATransform3D:old];
    a.toValue = [NSValue valueWithCATransform3D:_shape.transform];
    a.duration = 0.2;
    a.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_shape addAnimation:a forKey:@"xn.rotate"];
  }
}

@end

@interface XNSpaceHeaderView : XNBoxView
@property(nonatomic, copy, nullable) NSMenu* _Nullable (^menuProvider)(void);
@property(nonatomic, readonly) NSTextField* emojiLabel;
@property(nonatomic, readonly) NSTextField* nameLabel;
@property(nonatomic, readonly) XNChevronView* chevronView;
@property(nonatomic) BOOL canExpand;
- (void)configureForSpace:(XNSpace*)space;
@end

@implementation XNSpaceHeaderView
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.cornerRadius = 6;
    NSFont* font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
    _emojiLabel = XNLabel(@"", font, XNTheme.primaryText);
    _emojiLabel.alphaValue = 0.75;
    _nameLabel = XNLabel(@"", font, [XNTheme textWithAlpha:0.58]);
    _chevronView = [[XNChevronView alloc] init];
    _chevronView.alphaValue = 0;
    [self addSubview:_nameLabel];
    [self addSubview:_emojiLabel];
    [self addSubview:_chevronView];
    XNActivate(@[
      [self.heightAnchor constraintEqualToConstant:28],
      [_emojiLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                                constant:6],
      [_emojiLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_nameLabel.leadingAnchor constraintEqualToAnchor:_emojiLabel.trailingAnchor
                                               constant:4],
      [_nameLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_nameLabel.trailingAnchor
          constraintLessThanOrEqualToAnchor:self.trailingAnchor
                                   constant:-6],
    ]);
    XNPinEdges(_chevronView, _emojiLabel, NSEdgeInsetsZero);
    __weak XNSpaceHeaderView* weakSelf = self;
    self.onHoverChanged = ^(BOOL) {
      [weakSelf updateHoverSwapAnimated:YES];
    };
  }
  return self;
}

- (void)configureForSpace:(XNSpace*)space {
  XNSetIconLabel(_emojiLabel, space.emoji);
  SetTextIfChanged(_nameLabel, space.name);
  _nameLabel.textColor = [XNTheme textWithAlpha:0.58];
  [_chevronView setExpanded:!space.pinnedCollapsed animated:NO];
  self.canExpand = space.pinnedCount > 0 || space.folders.count > 0;
  [self updateHoverSwapAnimated:NO];
}

- (void)setChevronExpanded:(BOOL)expanded {
  [_chevronView setExpanded:expanded animated:YES];
}

- (void)updateHoverSwapAnimated:(BOOL)animated {
  BOOL showChevron = self.hovered && _canExpand;
  CGFloat emojiAlpha = showChevron ? 0 : 0.75;
  CGFloat chevronAlpha = showChevron ? 1 : 0;
  if (!animated) {
    _emojiLabel.alphaValue = emojiAlpha;
    _chevronView.alphaValue = chevronAlpha;
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
    ctx.duration = 0.15;
    self->_emojiLabel.animator.alphaValue = emojiAlpha;
    self->_chevronView.animator.alphaValue = chevronAlpha;
  }];
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
  return _menuProvider ? _menuProvider() : nil;
}
@end

#pragma mark - Page host / tab scroll

// Holds the space-specific page (header + pinned + tab list). Clips exactly
// to its bounds (the sidebar's edge to edge content area) so sliding pages
// never show outside the glass, with a soft edge fade (kEdgeFade wide) that
// is only strong while pages move; at rest the mask is fully opaque, so
// nothing (text, overlay scroller) is dimmed. Swallows clicks while a swipe
// is in flight; the mask never affects hit testing.
@interface XNPageHostView : NSView
@property(nonatomic) BOOL blocksHits;
@property(nonatomic) BOOL edgeFadeActive;
@property(nonatomic, readonly) CAGradientLayer* edgeFadeMask;
@end

@implementation XNPageHostView

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.clipsToBounds = YES;
    self.layer.masksToBounds = YES;
    _edgeFadeMask = [CAGradientLayer layer];
    _edgeFadeMask.startPoint = CGPointMake(0, 0.5);
    _edgeFadeMask.endPoint = CGPointMake(1, 0.5);
    self.layer.mask = _edgeFadeMask;
    [self updateFadeColors];
  }
  return self;
}

- (void)setEdgeFadeActive:(BOOL)active {
  if (_edgeFadeActive == active) {
    return;
  }
  _edgeFadeActive = active;
  [self updateFadeColors];
}

- (void)updateFadeColors {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CGColorRef edge = [NSColor colorWithWhite:0 alpha:_edgeFadeActive ? 0 : 1].CGColor;
  CGColorRef solid = NSColor.blackColor.CGColor;
  _edgeFadeMask.colors = @[ (__bridge id)edge, (__bridge id)solid, (__bridge id)solid,
                    (__bridge id)edge ];
  [CATransaction commit];
}

- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _edgeFadeMask.frame = NSRectToCGRect(self.bounds);
  CGFloat w = MAX(NSWidth(self.bounds), 1);
  CGFloat f = MIN(kEdgeFade / w, 0.45);
  _edgeFadeMask.locations = @[ @0, @(f), @(1 - f), @1 ];
  [CATransaction commit];
}

- (NSView*)hitTest:(NSPoint)point {
  if (_blocksHits) {
    NSPoint p = [self convertPoint:point fromView:self.superview];
    return NSPointInRect(p, self.bounds) ? self : nil;
  }
  return [super hitTest:point];
}
@end

#pragma mark - Tab drag overlay

// Flipped overlay that never takes clicks (drag overlay, indicator).
@interface XNDragOverlayView : XNFlippedView
@end

@implementation XNDragOverlayView
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
@end

// Soft light at a sidebar edge while a dragged tab dwells there: a vertical
// strip, accent mixed with white at the edge, fading inward (and softly at
// the top and bottom).
@interface XNEdgeGlowView : NSView
- (instancetype)initWithSide:(int)side;  // -1 left, 1 right.
@end

@implementation XNEdgeGlowView {
  int _side;
  CAGradientLayer* _gradient;
  CAGradientLayer* _mask;
}

- (instancetype)initWithSide:(int)side {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _side = side;
    self.wantsLayer = YES;
    _gradient = [CAGradientLayer layer];
    _gradient.startPoint = CGPointMake(side < 0 ? 0 : 1, 0.5);
    _gradient.endPoint = CGPointMake(side < 0 ? 1 : 0, 0.5);
    _gradient.locations = @[ @0, @0.3, @1 ];
    _mask = [CAGradientLayer layer];
    _mask.startPoint = CGPointMake(0.5, 0);
    _mask.endPoint = CGPointMake(0.5, 1);
    _mask.colors = @[
      (id)NSColor.clearColor.CGColor, (id)NSColor.blackColor.CGColor,
      (id)NSColor.blackColor.CGColor, (id)NSColor.clearColor.CGColor
    ];
    _mask.locations = @[ @0, @0.12, @0.88, @1 ];
    _gradient.mask = _mask;
    [self.layer addSublayer:_gradient];
    self.alphaValue = 0;
    [self updateColors];
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (NSView*)hitTest:(NSPoint)point {
  return nil;
}

- (void)updateColors {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSColor* accent =
        [XNTheme.accent colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?:
        NSColor.systemBlueColor;
    NSColor* hot = [accent blendedColorWithFraction:0.45
                                            ofColor:NSColor.whiteColor] ?: accent;
    self->_gradient.colors = @[
      (id)[hot colorWithAlphaComponent:0.85].CGColor,
      (id)[accent colorWithAlphaComponent:0.3].CGColor,
      (id)[accent colorWithAlphaComponent:0].CGColor,
    ];
  }];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self updateColors];
}

- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _gradient.frame = NSRectToCGRect(self.bounds);
  _mask.frame = _gradient.bounds;
  [CATransaction commit];
}
@end

#pragma mark - Favorites empty state

// Placeholder shown where the favorite tiles go while there are none: a dashed
// squircle with a hint. Highlighted while a tab drag is over it.
// Never takes a click: the favorites drop highlight sits under the tiles.
@interface XNNoHitBoxView : XNBoxView
@end

@implementation XNNoHitBoxView
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
@end

@interface XNFavoritesEmptyView : NSView
@property(nonatomic) BOOL highlighted;
@end

@implementation XNFavoritesEmptyView
- (BOOL)isFlipped {
  return YES;
}
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
- (void)setHighlighted:(BOOL)highlighted {
  if (_highlighted != highlighted) {
    _highlighted = highlighted;
    self.needsDisplay = YES;
  }
}
- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:r
                                                         xRadius:12
                                                         yRadius:12];
    if (self->_highlighted) {
      [[XNTheme.accent colorWithAlphaComponent:0.2] setFill];
      [path fill];
      // Glass-like top sheen.
      [[NSColor.whiteColor colorWithAlphaComponent:0.12] setFill];
      [path fill];
    }
    NSColor* border = self->_highlighted
        ? [XNTheme.accent colorWithAlphaComponent:0.9]
        : [XNTheme.secondaryText colorWithAlphaComponent:0.45];
    [border setStroke];
    path.lineWidth = self->_highlighted ? 1.5 : 1;
    const CGFloat dash[2] = {4, 3};
    if (!self->_highlighted) {
      [path setLineDash:dash count:2 phase:0];
    }
    [path stroke];

    NSColor* fg = self->_highlighted ? XNTheme.primaryText : XNTheme.secondaryText;
    NSDictionary* attrs = @{
      NSFontAttributeName : [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
      NSForegroundColorAttributeName : fg,
    };
    NSString* text = self->_highlighted ? @"Drop to add to Favorites"
                                        : @"Drag tabs here for Favorites";
    NSSize ts = [text sizeWithAttributes:attrs];
    NSImage* icon = [NSImage imageWithSystemSymbolName:@"star"
                              accessibilityDescription:nil];
    icon = [icon imageWithSymbolConfiguration:
                     [NSImageSymbolConfiguration
                         configurationWithPointSize:12
                                             weight:NSFontWeightRegular]];
    NSSize is = icon.size;
    const CGFloat gap = 6;
    CGFloat total = is.width + gap + ts.width;
    CGFloat x = std::round((NSWidth(self.bounds) - total) / 2);
    CGFloat midY = NSMidY(self.bounds);
    NSImage* tinted = [icon copy];
    [tinted lockFocus];
    [fg set];
    NSRectFillUsingOperation(NSMakeRect(0, 0, is.width, is.height),
                             NSCompositingOperationSourceAtop);
    [tinted unlockFocus];
    [tinted drawInRect:NSMakeRect(x, midY - is.height / 2, is.width, is.height)
              fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver
              fraction:1
        respectFlipped:YES
                 hints:nil];
    [text drawAtPoint:NSMakePoint(x + is.width + gap, midY - ts.height / 2)
       withAttributes:attrs];
  }];
}
@end

#pragma mark - Virtualised tab list

// The scrolling list of one space page is a single view-based NSTableView:
// pinned rows, the separator, "+ New Tab" and the unpinned rows are all rows,
// so they scroll together and only the visible ones have views. Tab rows are
// recycled (XNSidebarTabRow -prepareForReuse). Model changes are applied as
// inserts / removes / moves against a row-identity snapshot; selection and
// content changes touch only the visible views.

namespace {

// Table geometry. Cells are inset by half the intercell spacing, so a 20pt
// horizontal spacing gives the 10pt side padding, and a 4pt vertical one the
// 4pt row gap (2pt of every row rect is gap above and below the cell).
constexpr CGFloat kListCellInsetY = 2;
constexpr CGFloat kSeparatorGap = 8;  // Cell edge to the 1pt rule (+ 4 gap = 12).

// The row identity is the tab itself, or one of the two fixed controls.
// No extra row objects or copied tab state are needed.
NSString* const kSeparatorRowID = @"xn.sep";
NSString* const kNewTabRowID = @"xn.new";

}  // namespace

// Rows draw nothing themselves (no selection, no background).
@interface XNListRowView : NSTableRowView
@end
@implementation XNListRowView
- (void)drawBackgroundInRect:(NSRect)dirtyRect {
}
- (void)drawSelectionInRect:(NSRect)dirtyRect {
}
- (void)drawSeparatorInRect:(NSRect)dirtyRect {
}
- (void)drawRect:(NSRect)dirtyRect {
}
- (BOOL)isOpaque {
  return NO;
}
// Nothing to draw, so never allocate a backing store or redraw: NSTableView
// invalidates every row view when rows are updated.
- (BOOL)wantsUpdateLayer {
  return YES;
}
- (void)updateLayer {
}
- (void)setNeedsDisplay:(BOOL)needsDisplay {
}
- (void)setNeedsDisplayInRect:(NSRect)invalidRect {
}
// Gaps between rows drag the window, like the old stack's gaps did.
- (BOOL)mouseDownCanMoveWindow {
  return YES;
}
@end

@interface XNSidebarView (XNKeyboard)
- (void)xn_keyboardFocusChanged:(BOOL)focused;
- (BOOL)xn_handleKeyDown:(NSEvent*)event;
- (BOOL)xn_mayTakeKeyboardFocus;
@end

// Never selects; Xenon draws its own highlight. The interactive list takes
// the keyboard focus (Tab into it, the Focus Sidebar shortcut) and hands
// the keys to the sidebar, which moves a focus ring.
@interface XNTabTable : NSTableView
@property(nonatomic, weak, nullable) XNSidebarView* keyboardSidebar;
@end
@implementation XNTabTable
- (void)mouseDown:(NSEvent*)event {
}
- (BOOL)acceptsFirstResponder {
  return _keyboardSidebar != nil;
}
- (BOOL)becomeFirstResponder {
  // Not the window's automatic first responder: only on request or Tab.
  if (![_keyboardSidebar xn_mayTakeKeyboardFocus]) return NO;
  BOOL ok = [super becomeFirstResponder];
  if (ok) [_keyboardSidebar xn_keyboardFocusChanged:YES];
  return ok;
}
- (BOOL)resignFirstResponder {
  BOOL ok = [super resignFirstResponder];
  if (ok) [_keyboardSidebar xn_keyboardFocusChanged:NO];
  return ok;
}
- (void)keyDown:(NSEvent*)event {
  if (![_keyboardSidebar xn_handleKeyDown:event]) {
    [self.nextResponder keyDown:event];
  }
}
- (NSAccessibilityRole)accessibilityRole {
  return NSAccessibilityTableRole;
}
- (BOOL)isOpaque {
  return NO;
}
- (BOOL)mouseDownCanMoveWindow {
  return YES;
}
- (void)drawBackgroundInClipRect:(NSRect)clipRect {
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
  return nil;
}
@end

// The 1pt hairline between pinned and unpinned tabs.
@interface XNSeparatorCell : NSView
@property(nonatomic) CGFloat topInset;
@end
@implementation XNSeparatorCell {
  XNBoxView* _rule;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _rule = [[XNBoxView alloc] init];
    _rule.fillColor = XNTheme.sidebarHairline;
    [self addSubview:_rule];
    _topInset = kSeparatorGap;
  }
  return self;
}
- (BOOL)isFlipped {
  return YES;
}
- (BOOL)mouseDownCanMoveWindow {
  return YES;
}
- (void)setTopInset:(CGFloat)topInset {
  _topInset = topInset;
  self.needsLayout = YES;
}
- (void)layout {
  [super layout];
  _rule.frame = NSMakeRect(0, _topInset, NSWidth(self.bounds), 1);
}
@end

// "+  New Tab" row.
@interface XNNewTabCell : XNBoxView
@end
@implementation XNNewTabCell
@end

#pragma mark - Folder row

@interface XNSidebarFolderRow () <NSTextFieldDelegate>
@property(nonatomic, copy, nullable) void (^onRenameEnd)(void);
@property(nonatomic, readwrite) NSInteger depth;
- (void)configureWithFolder:(XNFolder*)folder depth:(NSInteger)depth;
- (void)refreshFromFolderAnimated:(BOOL)animated;
@end

@implementation XNSidebarFolderRow {
  XNFolder* _folder;
  XNChevronView* _chevronView;
  NSImageView* _icon;
  XNFadingLabel* _title;
  NSTextField* _field;
  BOOL _ending;
  BOOL _ghost;
  BOOL _dropHighlighted;
  NSInteger _depth;
}

@synthesize folder = _folder;
@synthesize depth = _depth;
@synthesize ghost = _ghost;
@synthesize dropHighlighted = _dropHighlighted;

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.cornerRadius = 10;
    self.hoverFillColor = XNTheme.tabHoverFill;
    _chevronView = [[XNChevronView alloc] init];
    [self addSubview:_chevronView];
    _icon = [[NSImageView alloc] init];
    _icon.imageScaling = NSImageScaleProportionallyDown;
    NSImageSymbolConfiguration* config =
        [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
    _icon.image = [[NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil]
        imageWithSymbolConfiguration:config];
    _icon.contentTintColor = [XNTheme textWithAlpha:0.7];
    [self addSubview:_icon];
    _title = [[XNFadingLabel alloc] initWithText:@""
                                            font:[XNTheme fontOfSize:13 weight:NSFontWeightMedium]
                                           color:[XNTheme textWithAlpha:0.85]];
    [self addSubview:_title];
    __weak XNSidebarFolderRow* weakSelf = self;
    self.onClick = ^(NSEvent* event) {
      XNSidebarFolderRow* row = weakSelf;
      if (row.onToggle) row.onToggle();
    };
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (void)prepareForReuse {
  [super prepareForReuse];
  [self endRenameCommitting:NO];
  _ghost = NO;
  _dropHighlighted = NO;
  self.alphaValue = 1;
  [self refreshAppearance];
}

- (NSString*)title {
  return _folder.name ?: @"";
}

- (BOOL)expanded {
  return _folder && !_folder.collapsed;
}

- (NSView*)chevron {
  return _chevronView;
}

- (NSTextField*)renameField {
  return _field;
}

- (BOOL)canBeginDrag {
  return !_ghost && !_field;
}

- (void)configureWithFolder:(XNFolder*)folder depth:(NSInteger)depth {
  [self prepareForReuse];
  self.keyFocused = NO;
  _folder = folder;
  _depth = depth;
  [self refreshFromFolderAnimated:NO];
}

- (void)refreshFromFolderAnimated:(BOOL)animated {
  _title.stringValue = _folder.name ?: @"";
  [_chevronView setExpanded:self.expanded animated:animated && self.window != nil];
  [self refreshAppearance];
  self.needsLayout = YES;
  self.accessibilityLabel = _folder.name;
}

- (void)setDepth:(NSInteger)depth {
  if (_depth == depth) return;
  _depth = depth;
  self.needsLayout = YES;
}

- (void)setGhost:(BOOL)ghost {
  if (_ghost == ghost) return;
  _ghost = ghost;
  self.alphaValue = ghost ? kDragGhostAlpha : 1;
  [self refreshAppearance];
}

- (void)setDropHighlighted:(BOOL)highlighted {
  if (_dropHighlighted == highlighted) return;
  _dropHighlighted = highlighted;
  [self refreshAppearance];
}

- (void)refreshAppearance {
  if (_ghost) {
    self.fillColor = [XNTheme textWithAlpha:0.12];
  } else if (_dropHighlighted) {
    self.fillColor = [XNTheme.accent colorWithAlphaComponent:0.2];
  } else {
    self.fillColor = nil;
  }
  self.borderColor = _dropHighlighted ? [XNTheme.accent colorWithAlphaComponent:0.7] : nil;
  self.borderWidth = _dropHighlighted ? 1.5 : 0;
  NSString* symbol = self.expanded ? @"folder.fill" : @"folder";
  NSImageSymbolConfiguration* config =
      [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
  _icon.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]
      imageWithSymbolConfiguration:config];
}

- (void)layout {
  [super layout];
  const CGFloat x = 6 + MIN(_depth, kMaxIndentDepth) * kFolderIndent;
  const CGFloat h = NSHeight(self.bounds);
  _chevronView.frame = NSMakeRect(x, (h - 16) / 2, 16, 16);
  _icon.frame = NSMakeRect(x + 18, (h - 18) / 2, 18, 18);
  const CGFloat titleX = x + 18 + 18 + 6;
  _title.frame = NSMakeRect(titleX, 0, MAX(0, NSWidth(self.bounds) - titleX - 10), h);
  if (_field) _field.frame = NSMakeRect(titleX - 4, (h - 22) / 2, MAX(40, NSWidth(self.bounds) - titleX - 6), 22);
}

- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  if (!self.window) [self endRenameCommitting:NO];
}

#pragma mark Rename

- (void)beginRename {
  if (_field || !_folder) return;
  _field = [[NSTextField alloc] init];
  _field.stringValue = _folder.name ?: @"";
  _field.font = [XNTheme fontOfSize:13 weight:NSFontWeightMedium];
  _field.delegate = self;
  _field.bezeled = YES;
  _field.bezelStyle = NSTextFieldRoundedBezel;
  _field.focusRingType = NSFocusRingTypeNone;
  _field.accessibilityLabel = @"Folder Name";
  _title.hidden = YES;
  [self addSubview:_field];
  [self layoutSubtreeIfNeeded];
  [self.window makeFirstResponder:_field];
  // (not -selectText:, which ends editing first)
  NSText* editor = _field.currentEditor;
  editor.selectedRange = NSMakeRange(0, _field.stringValue.length);
}

- (void)endRenameCommitting:(BOOL)commit {
  if (!_field || _ending) return;
  _ending = YES;
  NSTextField* field = _field;
  NSString* value = field.stringValue;
  _field = nil;
  field.delegate = nil;
  const BOOL hadFocus = self.window.firstResponder == field.currentEditor ||
                        self.window.firstResponder == field;
  [field removeFromSuperview];
  _title.hidden = NO;
  if (hadFocus) [self.window makeFirstResponder:nil];
  _ending = NO;
  if (commit && _onRename) _onRename(value);
  if (_onRenameEnd) _onRenameEnd();
}

- (void)controlTextDidEndEditing:(NSNotification*)note {
  if (_ending || !_field) return;
  // Return commits (the movement is a text move), a click elsewhere commits.
  [self endRenameCommitting:YES];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)selector {
  if (selector == @selector(cancelOperation:)) {
    [self endRenameCommitting:NO];
    return YES;
  }
  if (selector == @selector(insertNewline:)) {
    [self endRenameCommitting:YES];
    return YES;
  }
  return NO;
}

#pragma mark Accessibility

- (NSAccessibilityRole)accessibilityRole {
  return NSAccessibilityRowRole;
}

- (NSAccessibilitySubrole)accessibilitySubrole {
  return NSAccessibilityOutlineRowSubrole;
}

- (NSString*)accessibilityLabel {
  return _folder.name ?: @"";
}

- (NSInteger)accessibilityDisclosureLevel {
  return _depth;
}

- (BOOL)isAccessibilityExpanded {
  return self.expanded;
}

- (void)setAccessibilityExpanded:(BOOL)expanded {
  if (expanded != self.expanded && _onToggle) _onToggle();
}

- (id)accessibilityValue {
  return self.expanded ? @"expanded" : @"collapsed";
}

- (BOOL)accessibilityPerformPress {
  if (!_onToggle) return NO;
  _onToggle();
  return YES;
}

- (BOOL)accessibilityPerformShowMenu {
  return NO;
}

- (void)setKeyFocused:(BOOL)keyFocused {
  XNSetFocusRing(self, keyFocused, 10);
}

- (BOOL)keyFocused {
  return XNHasFocusRing(self);
}

@end

@interface XNSidebarView ()
- (BOOL)xn_pinAnimationAllowed;
- (void)xn_setUpTabRow:(XNSidebarTabRow*)row;
- (void)xn_applyDragStateToRow:(XNSidebarTabRow*)row;
- (void)xn_applyKeyFocusToRow:(XNSidebarTabRow*)row;
- (void)xn_setUpFolderRow:(XNSidebarFolderRow*)row;
- (void)xn_applyDragStateToFolderRow:(XNSidebarFolderRow*)row;
- (void)xn_applyKeyFocusToFolderRow:(XNSidebarFolderRow*)row;
- (BOOL)xn_isTabMultiSelected:(XNTab*)tab;
- (XNBoxView*)makeNewTabRow;
@end

@interface XNTabList : NSObject <NSTableViewDataSource, NSTableViewDelegate>
- (instancetype)initWithSidebar:(XNSidebarView*)sidebar interactive:(BOOL)interactive;
@property(nonatomic, readonly) NSScrollView* scroll;
// Clips |scroll|'s top 2pt; this is what the page lays out.
@property(nonatomic, readonly) NSView* container;
@property(nonatomic, readonly) XNTabTable* table;
@property(nonatomic, readonly) NSInteger separatorRow;
- (nullable XNTab*)tabAtRow:(NSInteger)row;
- (nullable XNFolder*)folderAtRow:(NSInteger)row;
// Tab or folder (nil for the separator / "+ New Tab" rows).
- (nullable id)itemAtRow:(NSInteger)row;
- (NSInteger)depthAtRow:(NSInteger)row;
- (NSInteger)rowForFolder:(XNFolder*)folder;
- (nullable XNSidebarFolderRow*)visibleRowForFolder:(XNFolder*)folder;
- (NSArray<XNSidebarFolderRow*>*)visibleFolderRows;
// The tabs of the table's rows, top to bottom (collapsed contents absent).
- (NSArray<XNTab*>*)orderedTabs;
@property(nonatomic, readonly) NSUInteger rowViewsCreated;
@property(nonatomic, readonly) NSUInteger viewForRowCalls;
@property(nonatomic, readonly) NSUInteger reloadCount;
// Appends that skipped begin / endUpdates because no visible row was involved.
@property(nonatomic, readonly) NSUInteger offscreenAppendCount;
// Brings the table to |space|'s rows with the fewest row changes.
- (void)updateWithSpace:(XNSpace*)space
        selectedFavorite:(nullable XNTab*)favorite
                animated:(BOOL)animated;
- (NSInteger)rowForTab:(XNTab*)tab;
- (nullable XNSidebarTabRow*)visibleRowForTab:(XNTab*)tab;
- (NSArray<XNSidebarTabRow*>*)visibleTabRows;
// The row cell's rect in table coordinates (row rect minus the gap).
- (NSRect)cellRectForRow:(NSInteger)row;
@property(nonatomic, readonly) NSUInteger pinGhostCount;
@property(nonatomic, readonly) BOOL pinAnimationRunning;
@property(nonatomic, readonly) NSUInteger pinStartCount;
@end

namespace {

// Pin / unpin animation: one continuous ~0.25 s motion. The old row is
// snapshotted into a ghost layer that scales down and fades out in place
// (phase 1) while the table moves the real row, hidden, to its new slot and
// closes the list up (the table's own row animation, same duration); then the
// real row pops in at its new slot (scale up past 1, settle; phase 2).
constexpr CFTimeInterval kPinPhaseOut = 0.11;
constexpr CFTimeInterval kPinPhaseIn = 0.14;
constexpr CGFloat kPinShrinkScale = 0.6;
constexpr CGFloat kPinOvershoot = 1.08;
NSInteger gSidebarReduceOverride = -1;

CATransform3D PinCentredScale(NSRect bounds, CGFloat scale) {
  CGFloat cx = NSWidth(bounds) / 2, cy = NSHeight(bounds) / 2;
  CATransform3D t = CATransform3DMakeTranslation(cx, cy, 0);
  t = CATransform3DScale(t, scale, scale, 1);
  return CATransform3DTranslate(t, -cx, -cy, 0);
}

}  // namespace

// Never takes the pointer, so a ghost cannot swallow a click.
@interface XNPinGhostView : NSView
@end
@implementation XNPinGhostView
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
- (BOOL)isFlipped {
  return YES;
}
@end

@implementation XNTabList {
  __weak XNSidebarView* _sidebar;
  BOOL _interactive;
  NSArray* _items;
  NSArray<NSNumber*>* _depths;
  XNTab* _activeTab;
  BOOL _populated;
  NSUInteger _offscreenAppendCount;
  // Pin animation bookkeeping. |_pinGeneration| invalidates pending phases
  // when a newer update cancels the animation.
  NSMutableArray<XNPinGhostView*>* _pinGhosts;
  NSMutableArray<XNSidebarTabRow*>* _pinHiddenRows;
  NSUInteger _pinGeneration;
  NSUInteger _pinPendingPhases;
}

- (NSUInteger)pinGhostCount {
  return _pinGhosts.count;
}
- (BOOL)pinAnimationRunning {
  return _pinPendingPhases > 0 || _pinGhosts.count > 0;
}

// Stops any pin animation at once: ghosts go, hidden rows are shown, pending
// phases become no-ops. Idempotent; the layout is already final.
- (void)cancelPinAnimation {
  _pinGeneration++;
  _pinPendingPhases = 0;
  for (XNPinGhostView* g in _pinGhosts) {
    [g removeFromSuperview];
  }
  [_pinGhosts removeAllObjects];
  for (XNSidebarTabRow* r in _pinHiddenRows) {
    r.alphaValue = 1;
    [r.layer removeAnimationForKey:@"xn.pinIn"];
  }
  [_pinHiddenRows removeAllObjects];
}

// The snapshot of |row| as a ghost over the table at the row's current rect.
- (XNPinGhostView*)addGhostForRow:(NSView*)row {
  NSRect rect = [_table convertRect:row.bounds fromView:row];
  NSBitmapImageRep* rep = [row bitmapImageRepForCachingDisplayInRect:row.bounds];
  if (!rep || NSIsEmptyRect(rect)) return nil;
  [row cacheDisplayInRect:row.bounds toBitmapImageRep:rep];
  XNPinGhostView* ghost = [[XNPinGhostView alloc] initWithFrame:rect];
  ghost.wantsLayer = YES;
  CALayer* img = [CALayer layer];
  img.frame = ghost.bounds;
  img.contents = (__bridge id)rep.CGImage;
  img.contentsScale = _table.window.backingScaleFactor ?: 2;
  img.name = @"xn.pinGhost";
  [ghost.layer addSublayer:img];
  [_table addSubview:ghost positioned:NSWindowAbove relativeTo:nil];
  if (!_pinGhosts) _pinGhosts = [NSMutableArray array];
  [_pinGhosts addObject:ghost];
  return ghost;
}

- (void)startGhostOut:(XNPinGhostView*)ghost {
  CALayer* img = ghost.layer.sublayers.firstObject;
  CATransform3D small = PinCentredScale(ghost.bounds, kPinShrinkScale);
  CABasicAnimation* scale = [CABasicAnimation animationWithKeyPath:@"transform"];
  scale.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
  scale.toValue = [NSValue valueWithCATransform3D:small];
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @1;
  fade.toValue = @0;
  CAAnimationGroup* group = [CAAnimationGroup animation];
  group.animations = @[ scale, fade ];
  group.duration = kPinPhaseOut;
  group.timingFunction =
      [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
  group.fillMode = kCAFillModeForwards;
  group.removedOnCompletion = NO;
  img.transform = small;
  img.opacity = 0;
  [img addAnimation:group forKey:@"xn.pinOut"];
}

- (void)startRowPopIn:(XNSidebarTabRow*)row {
  row.alphaValue = 1;
  CALayer* layer = row.layer;
  if (!layer) return;
  CAKeyframeAnimation* scale = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
  scale.values = @[
    [NSValue valueWithCATransform3D:PinCentredScale(row.bounds, kPinShrinkScale)],
    [NSValue valueWithCATransform3D:PinCentredScale(row.bounds, kPinOvershoot)],
    [NSValue valueWithCATransform3D:CATransform3DIdentity],
  ];
  scale.keyTimes = @[ @0, @0.65, @1 ];
  scale.timingFunctions = @[
    [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
    [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
  ];
  CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  fade.fromValue = @0;
  fade.toValue = @1;
  fade.duration = kPinPhaseIn * 0.5;
  CAAnimationGroup* group = [CAAnimationGroup animation];
  group.animations = @[ scale, fade ];
  group.duration = kPinPhaseIn;
  layer.transform = CATransform3DIdentity;
  [layer addAnimation:group forKey:@"xn.pinIn"];
}

- (instancetype)initWithSidebar:(XNSidebarView*)sidebar interactive:(BOOL)interactive {
  if ((self = [super init])) {
    _sidebar = sidebar;
    _interactive = interactive;
    _items = [NSMutableArray array];

    _table = [[XNTabTable alloc] init];
    if (interactive) {
      _table.keyboardSidebar = sidebar;
      _table.accessibilityLabel = @"Tabs";
    }
    _table.headerView = nil;
    _table.style = NSTableViewStylePlain;
    _table.backgroundColor = NSColor.clearColor;
    _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _table.gridStyleMask = NSTableViewGridNone;
    _table.focusRingType = NSFocusRingTypeNone;
    _table.allowsColumnSelection = NO;
    _table.allowsTypeSelect = NO;
    _table.floatsGroupRows = NO;
    _table.usesAutomaticRowHeights = NO;
    _table.rowHeight = kTabRowHeight;
    _table.intercellSpacing = NSMakeSize(2 * kPadSide, kTabRowGap);
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@"xn.col"];
    column.minWidth = 0;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [_table addTableColumn:column];
    _table.dataSource = self;
    _table.delegate = self;

    _scroll = [[NSScrollView alloc] init];
    _scroll.drawsBackground = NO;
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.verticalScrollElasticity = NSScrollElasticityAllowed;
    _scroll.horizontalScrollElasticity = NSScrollElasticityNone;
    _scroll.contentView.drawsBackground = NO;
    _scroll.documentView = _table;

    // Each row rect carries 2pt of gap above its cell. The scroll view sits
    // 2pt above this container, which clips it: the first cell is flush with
    // the visible top edge, and its glass edge clips there, as it always did.
    _container = [[NSView alloc] init];
    _container.translatesAutoresizingMaskIntoConstraints = NO;
    _container.clipsToBounds = YES;
    [_container addSubview:_scroll];
    XNPinEdges(_scroll, _container, NSEdgeInsetsMake(-kListCellInsetY, 0, 0, 0));
  }
  return self;
}

- (id)itemAtRow:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)_items.count || row == _separatorRow || row == _separatorRow + 1) {
    return nil;
  }
  return _items[row];
}

- (XNTab*)tabAtRow:(NSInteger)row {
  id item = [self itemAtRow:row];
  return [item isKindOfClass:XNTab.class] ? item : nil;
}

- (XNFolder*)folderAtRow:(NSInteger)row {
  id item = [self itemAtRow:row];
  return [item isKindOfClass:XNFolder.class] ? item : nil;
}

- (NSInteger)depthAtRow:(NSInteger)row {
  return row >= 0 && row < (NSInteger)_depths.count ? _depths[row].integerValue : 0;
}

- (NSInteger)rowForFolder:(XNFolder*)folder {
  NSUInteger row = [_items indexOfObjectIdenticalTo:folder];
  return row == NSNotFound ? -1 : (NSInteger)row;
}

- (XNSidebarFolderRow*)visibleRowForFolder:(XNFolder*)folder {
  NSInteger r = [self rowForFolder:folder];
  if (r < 0) return nil;
  NSView* v = [_table viewAtColumn:0 row:r makeIfNecessary:NO];
  return [v isKindOfClass:XNSidebarFolderRow.class] ? (XNSidebarFolderRow*)v : nil;
}

- (NSArray<XNSidebarFolderRow*>*)visibleFolderRows {
  NSMutableArray* rows = [NSMutableArray array];
  NSRange vis = [_table rowsInRect:_table.visibleRect];
  for (NSUInteger r = vis.location; r < NSMaxRange(vis) && r < _items.count; ++r) {
    NSView* v = [_table viewAtColumn:0 row:r makeIfNecessary:NO];
    if ([v isKindOfClass:XNSidebarFolderRow.class]) [rows addObject:v];
  }
  return rows;
}

- (NSArray<XNTab*>*)orderedTabs {
  NSMutableArray* tabs = [NSMutableArray array];
  for (NSInteger r = 0; r < (NSInteger)_items.count; ++r) {
    if (XNTab* t = [self tabAtRow:r]) [tabs addObject:t];
  }
  return tabs;
}

- (NSRect)cellRectForRow:(NSInteger)row {
  return NSInsetRect([_table rectOfRow:row], 0, kListCellInsetY);
}

- (NSInteger)rowForTab:(XNTab*)tab {
  NSUInteger row = [_items indexOfObjectIdenticalTo:tab];
  return row == NSNotFound ? -1 : (NSInteger)row;
}

- (XNSidebarTabRow*)visibleRowForTab:(XNTab*)tab {
  NSInteger r = [self rowForTab:tab];
  if (r < 0) return nil;
  NSView* v = [_table viewAtColumn:0 row:r makeIfNecessary:NO];
  return [v isKindOfClass:XNSidebarTabRow.class] ? (XNSidebarTabRow*)v : nil;
}

- (NSArray<XNSidebarTabRow*>*)visibleTabRows {
  NSMutableArray* rows = [NSMutableArray array];
  NSRange vis = [_table rowsInRect:_table.visibleRect];
  for (NSUInteger r = vis.location; r < NSMaxRange(vis) && r < _items.count; ++r) {
    NSView* v = [_table viewAtColumn:0 row:r makeIfNecessary:NO];
    if ([v isKindOfClass:XNSidebarTabRow.class]) [rows addObject:v];
  }
  return rows;
}

#pragma mark Update

// Longest increasing subsequence of |a| (indices into |a|), O(n log n).
static std::vector<int> LongestIncreasing(const std::vector<int>& a) {
  std::vector<int> tails, tailIdx, prev(a.size(), -1);
  for (int i = 0; i < (int)a.size(); ++i) {
    auto it = std::lower_bound(tails.begin(), tails.end(), a[i]);
    int pos = (int)(it - tails.begin());
    if (it == tails.end()) {
      tails.push_back(a[i]);
      tailIdx.push_back(i);
    } else {
      *it = a[i];
      tailIdx[pos] = i;
    }
    prev[i] = pos > 0 ? tailIdx[pos - 1] : -1;
  }
  std::vector<int> out;
  for (int i = tails.empty() ? -1 : tailIdx.back(); i >= 0; i = prev[i]) {
    out.push_back(i);
  }
  std::reverse(out.begin(), out.end());
  return out;
}

- (void)updateWithSpace:(XNSpace*)space
        selectedFavorite:(XNTab*)favorite
                animated:(BOOL)animated {
  [self cancelPinAnimation];
  NSArray<XNTab*>* tabs = space.tabs;
  _activeTab = !favorite && space.activeIndex >= 0 && space.activeIndex < (NSInteger)tabs.count
                   ? tabs[space.activeIndex] : nil;
  const NSInteger oldSep = _separatorRow;
  const NSInteger pinned = space.pinnedCount;
  // The pinned rows: folders and their open contents, then loose pinned
  // tabs; a collapsed section keeps only the active pinned tab.
  NSArray* pinnedItems = space.pinnedCollapsed ? (_activeTab.pinned ? @[ _activeTab ] : @[])
                                               : [space pinnedRowItems];
  const NSInteger newSep = (NSInteger)pinnedItems.count;
  const BOOL newSepFirst = newSep == 0;
  NSArray* old = _items;

  auto itemForRow = [&](NSInteger row) -> id {
    if (row < newSep) return pinnedItems[row];
    return tabs[row - newSep - 2 + pinned];
  };
  const NSInteger count = (NSInteger)tabs.count - pinned + newSep + 2;
  NSMutableArray<NSNumber*>* depths = [NSMutableArray arrayWithCapacity:count];
  for (NSInteger i = 0; i < count; ++i) {
    [depths addObject:@(i < newSep && !space.pinnedCollapsed ? [space depthOfRowItem:pinnedItems[i]] : 0)];
  }
  _depths = depths;
  BOOL same = oldSep == newSep && count == (NSInteger)old.count;
  for (NSInteger i = 0; same && i < count; ++i) {
    if (i != newSep && i != newSep + 1) same = old[i] == itemForRow(i);
  }
  if (same) {
    [self refreshVisibleRows];
    return;
  }
  NSMutableArray* items = [NSMutableArray arrayWithCapacity:count];
  for (NSInteger i = 0; i < newSep; ++i) [items addObject:itemForRow(i)];
  [items addObject:kSeparatorRowID];
  [items addObject:kNewTabRowID];
  for (NSInteger i = newSep + 2; i < count; ++i) [items addObject:itemForRow(i)];
  if (!_populated) {
    _populated = YES;
    _items = items;
    _separatorRow = newSep;
    _reloadCount++;
    [_table reloadData];
    return;
  }

  // Row identity diff: removes (old indices), then moves, then inserts (new
  // indices), applied in that order.
  NSMapTable* oldIndex = [NSMapTable strongToStrongObjectsMapTable];
  for (NSUInteger i = 0; i < old.count; ++i) [oldIndex setObject:@(i) forKey:old[i]];
  NSMutableIndexSet* removes = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0, old.count)];
  NSMutableIndexSet* inserts = [NSMutableIndexSet indexSet];
  std::vector<id> keptOld, keptNew;
  for (NSUInteger i = 0; i < items.count; ++i) {
    if (NSNumber* previous = [oldIndex objectForKey:items[i]]) {
      [removes removeIndex:previous.unsignedIntegerValue];
      keptNew.push_back(items[i]);
    } else {
      [inserts addIndex:i];
    }
  }
  for (NSUInteger i = 0; i < old.count; ++i) {
    if (![removes containsIndex:i]) keptOld.push_back(old[i]);
  }
  // Moves among the survivors: the longest run already in order stays, every
  // other row is moved right after its predecessor in the new order.
  std::vector<std::pair<NSInteger, NSInteger>> moves;
  {
    if (keptOld != keptNew) {
      NSMapTable* newPos = [NSMapTable strongToStrongObjectsMapTable];
      for (size_t i = 0; i < keptNew.size(); ++i) {
        [newPos setObject:@(i) forKey:keptNew[i]];
      }
      std::vector<int> seq;
      for (id k : keptOld) seq.push_back([[newPos objectForKey:k] intValue]);
      std::vector<int> lis = LongestIncreasing(seq);
      std::vector<BOOL> settled(keptNew.size(), NO);
      for (int idx : lis) settled[seq[idx]] = YES;
      std::vector<id> cur = keptOld;
      for (size_t j = 0; j < keptNew.size(); ++j) {
        if (settled[j]) continue;
        id key = keptNew[j];
        NSInteger from = std::find(cur.begin(), cur.end(), key) - cur.begin();
        cur.erase(cur.begin() + from);
        NSInteger to = 0;
        if (j > 0) {
          to = (std::find(cur.begin(), cur.end(), keptNew[j - 1]) - cur.begin()) + 1;
        }
        cur.insert(cur.begin() + to, key);
        settled[j] = YES;
        if (from != to) moves.push_back({from, to});
      }
    }
  }

  // Rows that stay but switch between the pinned and unpinned section: a pin
  // or an unpin. Animated only when the row is on screen (and motion is on).
  NSMutableArray<XNTab*>* flipTabs = [NSMutableArray array];
  NSMutableArray<XNPinGhostView*>* flipGhosts = [NSMutableArray array];
  if (_interactive && _table.window && !removes.count && !inserts.count &&
      _sidebar && [_sidebar xn_pinAnimationAllowed]) {
    for (NSUInteger i = 0; i < items.count && flipTabs.count < 3; ++i) {
      if ((NSInteger)i == newSep || (NSInteger)i == newSep + 1) continue;
      NSNumber* oi = [oldIndex objectForKey:items[i]];
      if (!oi || (oi.integerValue < oldSep) == ((NSInteger)i < newSep)) continue;
      NSView* v = [_table viewAtColumn:0 row:oi.integerValue makeIfNecessary:NO];
      if (![v isKindOfClass:XNSidebarTabRow.class] ||
          !NSIntersectsRect(_table.visibleRect, [_table convertRect:v.bounds fromView:v])) {
        continue;
      }
      XNPinGhostView* g = [self addGhostForRow:v];
      if (!g) continue;
      [flipTabs addObject:items[i]];
      [flipGhosts addObject:g];
    }
  }
  const BOOL pinAnimate = flipTabs.count > 0;
  _items = items;
  BOOL sepFirstChanged = newSepFirst != (oldSep == 0);
  _separatorRow = newSep;
  // Rows appended below everything that is on screen: no view exists for
  // them and no existing row moves, so skip begin / endUpdates (AppKit
  // re-attaches and invalidates every visible row view for it).
  BOOL appendedOffscreen = NO;
  if (!removes.count && inserts.count && moves.empty() && !sepFirstChanged &&
      _table.window && old.count > 0 && inserts.firstIndex >= old.count) {
    NSRange visible = [_table rowsInRect:_table.visibleRect];
    appendedOffscreen = visible.length > 0 &&
                        inserts.firstIndex > NSMaxRange(visible) + 1;
  }
  if (appendedOffscreen) {
    _offscreenAppendCount++;
    [_table noteNumberOfRowsChanged];
  } else if (removes.count || inserts.count || !moves.empty()) {
    NSTableViewAnimationOptions outOpt =
        animated ? (NSTableViewAnimationEffectFade | NSTableViewAnimationSlideUp)
                 : NSTableViewAnimationEffectNone;
    NSTableViewAnimationOptions inOpt =
        animated ? (NSTableViewAnimationEffectFade | NSTableViewAnimationSlideDown)
                 : NSTableViewAnimationEffectNone;
    void (^apply)(void) = ^{
      [_table beginUpdates];
      if (removes.count) [_table removeRowsAtIndexes:removes withAnimation:outOpt];
      for (auto& m : moves) [_table moveRowAtIndex:m.first toIndex:m.second];
      if (inserts.count) [_table insertRowsAtIndexes:inserts withAnimation:inOpt];
      [_table endUpdates];
    };
    if (pinAnimate) {
      [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
        ctx.duration = kPinPhaseOut + kPinPhaseIn;
        ctx.allowsImplicitAnimation = YES;
        ctx.timingFunction =
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        apply();
      }];
    } else if (animated) {
      apply();
    } else {
      // No row animation: a zero-duration group makes moves land at once.
      [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
        ctx.duration = 0;
        ctx.allowsImplicitAnimation = NO;
        apply();
      }];
    }
  }
  if (sepFirstChanged) {
    [_table noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndex:newSep]];
    XNSeparatorCell* cell =
        (XNSeparatorCell*)[_table viewAtColumn:0 row:newSep makeIfNecessary:NO];
    if ([cell isKindOfClass:XNSeparatorCell.class]) {
      cell.topInset = newSepFirst ? 0 : kSeparatorGap;
    }
  }

  [self refreshVisibleRows];
  if (pinAnimate) {
    [self runPinAnimationForTabs:flipTabs ghosts:flipGhosts];
  }
}

- (void)refreshVisibleRows {
  // Content / selection changes only touch the views that exist.
  NSRange vis = [_table rowsInRect:_table.visibleRect];
  for (NSUInteger r = vis.location; r < NSMaxRange(vis) && r < _items.count; ++r) {
    if (XNFolder* folder = [self folderAtRow:r]) {
      NSView* fv = [_table viewAtColumn:0 row:r makeIfNecessary:NO];
      if ([fv isKindOfClass:XNSidebarFolderRow.class] &&
          ((XNSidebarFolderRow*)fv).folder == folder) {
        XNSidebarFolderRow* frow = (XNSidebarFolderRow*)fv;
        frow.depth = [self depthAtRow:r];
        [frow refreshFromFolderAnimated:YES];
        if (_interactive) [_sidebar xn_applyDragStateToFolderRow:frow];
      }
      continue;
    }
    XNTab* tab = [self tabAtRow:r];
    if (!tab) continue;
    NSView* v = [_table viewAtColumn:0 row:r makeIfNecessary:NO];
    if (![v isKindOfClass:XNSidebarTabRow.class]) continue;
    XNSidebarTabRow* row = (XNSidebarTabRow*)v;
    if (row.tab != tab) continue;
    row.depth = [self depthAtRow:r];
    [row updateFromTab];
    row.active = tab == _activeTab;
    if (_interactive) [_sidebar xn_applyDragStateToRow:row];
  }
}

- (void)runPinAnimationForTabs:(NSArray<XNTab*>*)tabs
                        ghosts:(NSArray<XNPinGhostView*>*)ghosts {
  _pinStartCount++;
  const NSUInteger generation = _pinGeneration;
  if (!_pinHiddenRows) _pinHiddenRows = [NSMutableArray array];
  for (XNTab* tab in tabs) {
    XNSidebarTabRow* row = [self visibleRowForTab:tab];
    if (row) {
      row.alphaValue = 0;
      [_pinHiddenRows addObject:row];
    }
  }
  for (XNPinGhostView* g in ghosts) {
    [self startGhostOut:g];
  }
  _pinPendingPhases = 2;
  __weak XNTabList* weakSelf = self;
  NSArray<XNTab*>* flipped = [tabs copy];
  // Timers (common modes), not dispatch_after: they also fire in nested run
  // loops (tests, event tracking). Phase 2: the ghosts are gone, the real rows
  // pop in.
  auto schedule = ^(CFTimeInterval delay, void (^block)(XNTabList*)) {
    NSTimer* timer = [NSTimer timerWithTimeInterval:delay
                                            repeats:NO
                                              block:^(NSTimer*) {
                                                XNTabList* strong = weakSelf;
                                                if (!strong || strong->_pinGeneration != generation) return;
                                                block(strong);
                                              }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
  };
  schedule(kPinPhaseOut, ^(XNTabList* strong) {
    for (XNPinGhostView* g in strong->_pinGhosts) [g removeFromSuperview];
    [strong->_pinGhosts removeAllObjects];
    for (XNTab* tab in flipped) {
      XNSidebarTabRow* row = [strong visibleRowForTab:tab];
      if (row) [strong startRowPopIn:row];
    }
    strong->_pinPendingPhases = 1;
  });
  schedule(kPinPhaseOut + kPinPhaseIn, ^(XNTabList* strong) {
    strong->_pinPendingPhases = 0;
    [strong->_pinHiddenRows removeAllObjects];
  });
}

#pragma mark NSTableView

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
  return (NSInteger)_items.count;
}

- (CGFloat)tableView:(NSTableView*)tableView heightOfRow:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)_items.count) return kTabRowHeight;
  return row == _separatorRow ? (row == 0 ? 0 : kSeparatorGap) + 1 + kSeparatorGap : kTabRowHeight;
}

- (BOOL)tableView:(NSTableView*)tableView shouldSelectRow:(NSInteger)row {
  return NO;
}

- (NSTableRowView*)tableView:(NSTableView*)tableView rowViewForRow:(NSInteger)row {
  XNListRowView* rv = [tableView makeViewWithIdentifier:@"xn.row" owner:nil];
  if (![rv isKindOfClass:XNListRowView.class]) {
    rv = [[XNListRowView alloc] init];
    rv.identifier = @"xn.row";
  }
  return rv;
}

- (NSView*)tableView:(NSTableView*)tableView
    viewForTableColumn:(NSTableColumn*)tableColumn
                   row:(NSInteger)row {
  _viewForRowCalls++;
  if (row < 0 || row >= (NSInteger)_items.count) return nil;
  if (XNFolder* folder = [self folderAtRow:row]) {
    XNSidebarFolderRow* fv = [tableView makeViewWithIdentifier:@"xn.folder" owner:nil];
    if (![fv isKindOfClass:XNSidebarFolderRow.class]) {
      fv = [[XNSidebarFolderRow alloc] initWithFrame:NSZeroRect];
      fv.identifier = @"xn.folder";
      if (_interactive) [_sidebar xn_setUpFolderRow:fv];
      _rowViewsCreated++;
    }
    [fv configureWithFolder:folder depth:[self depthAtRow:row]];
    if (_interactive) {
      [_sidebar xn_applyDragStateToFolderRow:fv];
      [_sidebar xn_applyKeyFocusToFolderRow:fv];
    }
    return fv;
  }
  if (XNTab* tab = [self tabAtRow:row]) {
    BOOL active = tab == _activeTab;
    XNSidebarTabRow* v = [tableView makeViewWithIdentifier:@"xn.tab" owner:nil];
    if (![v isKindOfClass:XNSidebarTabRow.class]) {
      v = [[XNSidebarTabRow alloc] initWithTab:tab active:active];
      v.identifier = @"xn.tab";
      [v useFrameLayout];
      if (_interactive) [_sidebar xn_setUpTabRow:v];
      _rowViewsCreated++;
    } else {
      [v configureWithTab:tab active:active];
    }
    v.depth = [self depthAtRow:row];
    if (_interactive) {
      [_sidebar xn_applyDragStateToRow:v];
      [_sidebar xn_applyKeyFocusToRow:v];
    }
    return v;
  }
  if (row == _separatorRow) {
    XNSeparatorCell* v = [tableView makeViewWithIdentifier:@"xn.sep" owner:nil];
    if (![v isKindOfClass:XNSeparatorCell.class]) {
      v = [[XNSeparatorCell alloc] initWithFrame:NSZeroRect];
      v.identifier = @"xn.sep";
    }
    v.topInset = row == 0 ? 0 : kSeparatorGap;
    return v;
  }
  XNBoxView* v = [tableView makeViewWithIdentifier:@"xn.new" owner:nil];
  if (![v isKindOfClass:XNNewTabCell.class]) {
    v = [_sidebar makeNewTabRow];
    v.identifier = @"xn.new";
  }
  return v;
}

@end

#pragma mark - XNSidebarView

// A neighbour page kept for the next Space slide (see -xn_prebuildPages).
@interface XNNeighbourPage : NSObject
@property(nonatomic, strong) NSView* page;
@property(nonatomic, strong) XNTabList* list;
@property(nonatomic, copy) NSString* fingerprint;
@end

@implementation XNNeighbourPage
@end

namespace {

// What a neighbour page shows of |space| (header, favorites, rows), at
// |width| in |appearance|: a kept page is reused only while this is unchanged.
NSString* XNNeighbourPageFingerprint(XNSpace* space, CGFloat width, NSAppearance* appearance) {
  NSMutableString* f = [NSMutableString stringWithFormat:@"%p|%ld|%@|%@|%d|%ld|%.1f|%@|%p", space,
                                                         (long)space.identifier, space.name,
                                                         space.emoji, space.pinnedCollapsed,
                                                         (long)space.activeIndex, width,
                                                         appearance.name, space.selectedFavorite];
  auto add = ^(XNTab* t) {
    [f appendFormat:@"|%p:%@:%@:%p:%p:%d%d%d%d%d%d%d%ld", t, t.title, t.url, t.favicon,
                    t.faviconColor, t.pinned, t.loading, t.audible, t.muted, t.unloaded,
                    t.isFavorite, t.isNewTabPage, (long)t.mediaPlaybackState];
  };
  [f appendString:@"|T"];
  for (XNTab* t in space.tabs) add(t);
  [f appendString:@"|F"];
  for (XNTab* t in space.favorites) add(t);
  return f;
}

}  // namespace

// Live and preview pages have identical geometry. Only the live page wires
// button actions and drag handlers. Keep unchanged rows and tiles in place.
@interface XNFavoritesGrid : XNBoxView
- (void)setTiles:(NSArray<NSView*>*)tiles;
@end

@implementation XNFavoritesGrid {
  NSStackView* _rows;
  NSArray<NSView*>* _tiles;
  CGFloat _layoutWidth;
}

- (instancetype)init {
  if ((self = [super initWithFrame:NSZeroRect])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.cornerRadius = 12;
    _rows = XNVStack(@[], kFavTileGap);
    [self addSubview:_rows];
    XNPinEdges(_rows, self, NSEdgeInsetsZero);
    self.postsFrameChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resized:)
                                               name:NSViewFrameDidChangeNotification object:self];
  }
  return self;
}

- (void)resized:(NSNotification*)note {
  if (_tiles.count && NSWidth(self.bounds) >= 1) [self setTiles:_tiles];
}

- (void)setTiles:(NSArray<NSView*>*)tiles {
  CGFloat width = NSWidth(self.bounds);
  if (width < 1) width = kXNSidebarWidth - 36;
  if (fabs(width - _layoutWidth) <= 0.5 && [_tiles isEqualToArray:tiles]) return;
  _layoutWidth = width;
  _tiles = [tiles copy];
  NSArray<NSNumber*>* counts = XNFavoriteRowCounts(tiles.count, width);
  while (_rows.arrangedSubviews.count > counts.count) {
    [_rows.arrangedSubviews.lastObject removeFromSuperview];
  }
  NSUInteger offset = 0;
  for (NSUInteger i = 0; i < counts.count; ++i) {
    if (i == _rows.arrangedSubviews.count) {
      NSStackView* row = XNHStack(@[], kFavTileGap);
      row.distribution = NSStackViewDistributionFillEqually;
      [_rows addArrangedSubview:row];
      [row.widthAnchor constraintEqualToAnchor:_rows.widthAnchor].active = YES;
    }
    NSStackView* row = (NSStackView*)_rows.arrangedSubviews[i];
    NSRange range = NSMakeRange(offset, counts[i].unsignedIntegerValue);
    NSArray* next = [tiles subarrayWithRange:range];
    if (![row.arrangedSubviews isEqualToArray:next]) {
      for (NSView* tile in row.arrangedSubviews) [tile removeFromSuperview];
      for (NSView* tile in next) [row addArrangedSubview:tile];
    }
    offset = NSMaxRange(range);
  }
}
@end

static NSStackView* SidebarPage(XNFavoritesGrid* grid, XNFavoritesEmptyView* empty,
                                NSView* header, XNTabList* list) {
  NSView* scroll = list.container;
  [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
  [scroll setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
  NSStackView* page = XNVStack(@[ grid, empty, header, scroll ], 6);
  page.alignment = NSLayoutAttributeCenterX;
  page.distribution = NSStackViewDistributionFill;
  [page setCustomSpacing:14 afterView:grid];
  [page setCustomSpacing:14 afterView:empty];
  empty.translatesAutoresizingMaskIntoConstraints = NO;
  [empty.heightAnchor constraintEqualToConstant:40].active = YES;
  for (NSView* view in @[ grid, empty, header ]) {
    [view.widthAnchor constraintEqualToAnchor:page.widthAnchor constant:-2 * kPadSide].active = YES;
  }
  [scroll.widthAnchor constraintEqualToAnchor:page.widthAnchor].active = YES;
  return page;
}

@implementation XNSidebarView {
  XNWindowControlsView* _windowControls;
  XNBoxView* _content;
  NSStackView* _stack;

  NSMapTable<XNTab*, XNFavoriteTile*>* _tiles;
  NSTrackingArea* _pointerArea;
  // Favorites: a box (drop highlight) around rows of up to 4 tiles.
  XNFavoritesGrid* _favoritesBox;
  XNBoxView* _favDropBox;  // Padded drop highlight around the tiles.
  BOOL _favDropShown;
  XNFavoritesEmptyView* _favoritesEmpty;  // Placeholder when there are none.
  XNTabList* _list;
  XNTabList* _neighbourList;
  id _kbFocus;  // XNTab or XNFolder: the focus ring target (valid while |_kbActive|).
  // Multi-tab selection (explicit only; empty = the active tab alone).
  NSMutableArray<XNTab*>* _selection;
  XNTab* _selAnchor;
  XNFolder* _renamingFolder;
  BOOL (^_folderDeleteConfirmation)(XNFolder* folder);
  BOOL _kbActive;
  BOOL _kbRequested;
  BOOL _animateNextListUpdate;
  BOOL _hoverRefreshQueued;
  BOOL _hoverReloadQueued;
  XNSpaceSwitcherView* _switcher;
  NSView* _newSpaceButton;

  // Space swipe.
  XNPageHostView* _pageHost;
  NSView* _pageMover;  // Carries the sublayerTransform; the host keeps the mask.
  NSView* _neighbourSlot;  // Fixed-frame parent; its sublayerTransform offsets the page.
  NSInteger _neighbourIndex;
  // Neighbour pages built ahead of a slide (idle time after a landing) or
  // kept from one, by Space id; reused while the Space shows the same rows
  // (fingerprint). Never in the view tree; dropped with their Space.
  NSMutableDictionary<NSNumber*, XNNeighbourPage*>* _pageCache;
  // The shown neighbour page's Space and what it showed when built.
  NSInteger _neighbourSpaceID;
  NSString* _neighbourFingerprint;
  NSTimer* _pagePrebuildTimer;
  CGFloat _swipeRaw;
  NSInteger _swipeTarget;  // -1 = none (rubber band / idle).
  int _axis;               // 0 undecided, 1 horizontal, 2 vertical.
  BOOL _gestureActive;
  BOOL _gestureOverScroll;
  BOOL _swallowMomentum;
  CGFloat _accX, _accY;
  NSMutableArray<NSEvent*>* _heldEvents;
  NSTimer* _animTimer;
  CGFloat _animX, _animV, _animTarget;
  NSInteger _animCommit;  // Index for geometry, -1 = spring back.
  NSInteger _destinationID;  // Commit by identity even if Spaces are reordered.
  CFTimeInterval _animLast;
  BOOL _animNearEndSent;  // The committed slide told it is nearly there.
  BOOL _committing;
  BOOL _suppressSwipeProgress;
  void (^_slideCompletion)(void);  // Runs when the next space slide has landed.
  CFTimeInterval _mouseLockUntil;  // Debounce for horizontal mouse scrolls.

  // Tab drag-to-reorder.
  XNTab* _dragTab;
  // |_dragTab|'s Space: an edge switch rebinds |_model| to the destination.
  __weak id<XNBrowserModelProtocol> _dragModel;
  XNSidebarTabRow* _dragGhost;
  XNSidebarTabRow* _landRow;
  XNDragOverlayView* _dragOverlay;
  NSView* _dragFloat;  // Moves with the pointer.
  NSView* _dragLift;   // Carries the lift scale and shadow.
  XNDragOverlayView* _dragIndicator;
  BOOL _indNoop;
  CGFloat _indAlphaTarget;
  XNBoxView* _dragLineView;
  NSArray<NSView*>* _dragBalls;
  XNEdgeGlowView* _glowL;
  XNEdgeGlowView* _glowR;
  NSTimer* _dragTimer;
  CFTimeInterval _dragLast, _dragLiftStart, _landStart;
  NSPoint _dragPointer;  // Window coordinates.
  NSPoint _dragGrab;     // Pointer offset inside the row at mouse-down.
  NSRect _dragRowFrame;  // Row frame at drag start (overlay coordinates).
  BOOL _dragging, _landing, _landDrop, _landFade;
  NSPoint _landFrom, _landTo;
  CGFloat _lift, _landFromLift;
  int _edgeSide;
  CGFloat _edgeProgress, _glowLA, _glowRA;
  BOOL _dropValid, _dropPinned, _indShown;
  // Folder context of a pinned drop: the folder the dragged tab / folder
  // lands in (nil = top level), whether the pointer is over a folder row
  // (drop into it) and, for a folder drag, the sibling it goes before.
  XNFolder* _dropContainer;
  BOOL _dropInto;
  XNFolder* _dropBeforeFolder;
  XNFolder* _dragFolder;
  XNSidebarFolderRow* _dragFolderGhost;
  XNSidebarFolderRow* _dropHighlightRow;
  CGFloat _indY, _indTargetY, _indX, _indW;
  // Tab drag over the favorites: drop = add to favorites at |_tabDragFavoriteIndex|.
  BOOL _dropFavorite;
  // Favorite tile drag (reorder within the favorites).
  XNFavoriteTile* _favDragTile;
  NSView* _favDragFloat;
  NSPoint _favDragGrab;
  BOOL _favDropInside;  // Pointer over the favorites: a drop reorders.
  // Cross-window drag. Source side: the other window's sidebar under the
  // pointer (it shows the copy and the gap; ours hides the copy).
  __weak XNSidebarView* _remote;
  // Target side: |_dragTab| belongs to |_dragSource|'s window; the source
  // feeds the pointer (it gets the mouse events) and asks for the drop.
  BOOL _dragExternal;
  __weak XNSidebarView* _dragSource;
}

+ (BOOL)testIgnoresOtherAppWindows {
  return gTestIgnoresOtherApps;
}

+ (void)setTestIgnoresOtherAppWindows:(BOOL)ignore {
  gTestIgnoresOtherApps = ignore;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, kXNSidebarWidth, 884)])) {
    [AllSidebars() addObject:self];
    _model = model;
    _neighbourIndex = -1;
    _swipeTarget = -1;
    _animCommit = -1;
    _heldEvents = [NSMutableArray array];
    NSPointerFunctionsOptions opts =
        NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality;
    _tiles = [NSMapTable mapTableWithKeyOptions:opts valueOptions:opts];
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _glassView = [[XNGlassView alloc] initWithFrame:self.bounds];
    _glassView.cornerRadius = 12;  // Window radius (16) - inset (4); see header.
    [self addSubview:_glassView];
    XNPinEdges(_glassView, self, NSEdgeInsetsZero);

    _content = [[XNBoxView alloc] initWithFrame:self.bounds];
    _content.draggable = YES;
    _glassView.contentView = _content;

    _stack = [[NSStackView alloc] init];
    _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    // Centered, with no side insets: padded children are `width - 2*pad`
    // (see addFullWidth:), while the tab list spans the sidebar edge to edge
    // so its overlay scroller hugs the sidebar's right edge.
    _stack.alignment = NSLayoutAttributeCenterX;
    _stack.spacing = kSectionGap;
    _stack.edgeInsets = NSEdgeInsetsMake(kPadTop, 0, kPadBottom, 0);
    _stack.distribution = NSStackViewDistributionFill;
    [_content addSubview:_stack];
    XNPinEdges(_stack, _content, NSEdgeInsetsZero);

    [self buildWindowControls];
    [self buildFavoritesRow];
    [self buildSpaceHeader];
    [self buildTabList];
    [self buildFooter];
    [self reload];
  }
  return self;
}

- (NSView*)hitTest:(NSPoint)point {
  return _clickThrough ? nil : [super hitTest:point];
}

// The sidebar's own cursor over its whole area (rows and fields keep theirs):
// the page's cursor rect underneath never shows through.
- (void)resetCursorRects {
  if (!_clickThrough) {
    [self addCursorRect:self.bounds cursor:NSCursor.arrowCursor];
  }
}

- (void)setClickThrough:(BOOL)clickThrough {
  if (_clickThrough != clickThrough) {
    _clickThrough = clickThrough;
    [self.window invalidateCursorRectsForView:self];
  }
}

- (CGFloat)cornerRadius {
  return _glassView.cornerRadius;
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
  _glassView.cornerRadius = cornerRadius;
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_pointerArea) {
    [self removeTrackingArea:_pointerArea];
  }
  _pointerArea = [[NSTrackingArea alloc]
      initWithRect:NSZeroRect
           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways |
                   NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_pointerArea];
}

- (void)mouseEntered:(NSEvent*)event {
  if (_onPointerMoved) _onPointerMoved();
}

- (void)mouseExited:(NSEvent*)event {
  if (_onPointerMoved) _onPointerMoved();
}

- (void)addFullWidth:(NSView*)view {
  [_stack addArrangedSubview:view];
  [view.widthAnchor constraintEqualToAnchor:_stack.widthAnchor
                                   constant:-2 * kPadSide]
      .active = YES;
}

- (void)setFullscreenTrafficLights:(BOOL)fullscreen {
  [_windowControls setFullscreenStyle:fullscreen];
}

- (void)buildWindowControls {
  XNWindowControlsView* controls = [[XNWindowControlsView alloc] init];
  _windowControls = controls;
  NSView* row = [[NSView alloc] init];
  row.translatesAutoresizingMaskIntoConstraints = NO;
  [row addSubview:controls];
  XNIconButton* toggle = [XNIconButton buttonWithSymbol:@"sidebar.left"
                                               pointSize:13
                                                   alpha:0.6
                                                  target:self
                                                  action:@selector(toggleClicked:)];
  // 28x22 pill (continuous corners), centred on the traffic lights.
  toggle.diameter = 28;
  toggle.pillHeight = 22;
  toggle.squircleRadius = 7;
  toggle.toolTip = @"Hide Sidebar";
  _toggleButton = toggle;
  [row addSubview:toggle];
  XNActivate(@[
    [row.heightAnchor constraintEqualToConstant:18],
    [controls.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
    [controls.topAnchor constraintEqualToAnchor:row.topAnchor],
    [controls.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
    [controls.widthAnchor constraintEqualToConstant:66],
    // Traffic-light circles are 12pt, top-aligned in the 18pt row.
    [toggle.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
    [toggle.centerYAnchor constraintEqualToAnchor:row.topAnchor
                                                constant:6],
  ]);
  [self addFullWidth:row];
}

- (void)toggleClicked:(id)sender {
  if (_onToggleSidebar) {
    _onToggleSidebar();
    return;
  }
  id target = self.window.windowController;
  [NSApp sendAction:@selector(toggleSidebar:) to:target from:sender];
}

- (void)buildSpaceHeader {
  // Pinned-section header below the favorites: "💼 Work ⌄". Click collapses
  // / expands the pinned tabs; right-click opens the space menu.
  XNSpaceHeaderView* header = [[XNSpaceHeaderView alloc] init];
  header.hoverFillColor = XNTheme.tabHoverFill;
  __weak XNSidebarView* weakSelf = self;
  header.onClick = ^(NSEvent* event) {
    [weakSelf togglePinnedCollapsed];
  };
  header.menuProvider = ^NSMenu* {
    return [weakSelf spaceMenu];
  };
  _spaceHeader = header;
  // The favorites, the header and the tab list make up the swipeable page
  // (see buildTabList).
}

- (void)xn_flushModelChanges {
  if (_flushModelChanges) {
    _flushModelChanges();
  }
}

- (void)togglePinnedCollapsed {
  XNSpace* space = _model.store.space;
  if (space.pinnedCount == 0 && space.folders.count == 0) {
    return;
  }
  // The pinned rows slide / fade away (or back) as table rows; the active
  // pinned row stays. A model reload inside the call consumes the flag.
  _animateNextListUpdate = YES;
  [_model setPinnedCollapsed:!space.pinnedCollapsed forSpace:space];
  [self xn_flushModelChanges];
  [(XNSpaceHeaderView*)_spaceHeader setChevronExpanded:!space.pinnedCollapsed];
  if (_animateNextListUpdate) {
    _animateNextListUpdate = NO;
    [_list updateWithSpace:_model.store.space
           selectedFavorite:_model.store.selectedFavorite
                   animated:YES];
  }
}

- (void)buildFavoritesRow {
  _favoritesBox = [[XNFavoritesGrid alloc] init];
  _favoritesEmpty = [[XNFavoritesEmptyView alloc] init];
  // The drop highlight lives under the stack (it never affects layout) and
  // extends |kFavDropPad| past the tiles.
  _favDropBox = [[XNNoHitBoxView alloc] init];
  _favDropBox.cornerRadius = 12 + kFavDropPad;
  _favDropBox.fillColor = [XNTheme.accent colorWithAlphaComponent:0.18];
  _favDropBox.borderColor = [XNTheme.accent colorWithAlphaComponent:0.6];
  _favDropBox.borderWidth = 1;
  _favDropBox.alphaValue = 0;
  [_content addSubview:_favDropBox positioned:NSWindowBelow relativeTo:_stack];
}

- (NSView*)favoritesEmptyView {
  return _favoritesEmpty;
}

- (NSView*)favoritesBoxView {
  return _favoritesBox;
}

- (NSView*)favoritesDropBoxView {
  return _favDropBox;
}

// The scrolling part of the sidebar: pinned tabs of the current space, the
// separator, "+ New Tab" and the unpinned tabs are all rows of one table, so
// they scroll together. Pinned only means "not auto-archived".
- (void)buildTabList {
  _list = [[XNTabList alloc] initWithSidebar:self interactive:YES];
  _tabListScrollView = _list.scroll;
  NSClipView* clip = _tabListScrollView.contentView;
  // Scrolling moves rows under a stationary pointer without mouse events, so
  // re-derive hover from the pointer position whenever the clip view scrolls.
  clip.postsBoundsChangedNotifications = YES;
  [NSNotificationCenter.defaultCenter
      addObserver:self
         selector:@selector(tabListScrolled:)
             name:NSViewBoundsDidChangeNotification
           object:clip];
  NSStackView* page = SidebarPage(_favoritesBox, _favoritesEmpty, _spaceHeader, _list);
  _pageHost = [[XNPageHostView alloc] initWithFrame:NSZeroRect];
  _pageMover = [[NSView alloc] init];
  _pageMover.translatesAutoresizingMaskIntoConstraints = NO;
  _pageMover.wantsLayer = YES;
  [_pageHost addSubview:_pageMover];
  XNPinEdges(_pageMover, _pageHost, NSEdgeInsetsZero);
  [_pageMover addSubview:page];
  XNPinEdges(page, _pageMover, NSEdgeInsetsZero);
  [_pageHost setContentHuggingPriority:1
                        forOrientation:NSLayoutConstraintOrientationVertical];
  [_pageHost setContentCompressionResistancePriority:
                 1
                                      forOrientation:
                                          NSLayoutConstraintOrientationVertical];
  // Edge to edge (not addFullWidth:), so the scroller sits at the sidebar edge.
  [_stack addArrangedSubview:_pageHost];
  [_pageHost.widthAnchor constraintEqualToAnchor:_stack.widthAnchor].active =
      YES;
  // The drop highlight hugs the favorites box (which lives in the page).
  XNPinEdges(_favDropBox, _favoritesBox,
             NSEdgeInsetsMake(-kFavDropPad, -kFavDropPad, -kFavDropPad, -kFavDropPad));
}

- (NSTableView*)tabListTable {
  return _list.table;
}

- (NSUInteger)tabListRowViewsCreated {
  return _list.rowViewsCreated;
}

- (NSUInteger)tabListViewForRowCalls {
  return _list.viewForRowCalls;
}

- (NSUInteger)tabListReloadCount {
  return _list.reloadCount;
}

- (NSUInteger)tabListOffscreenAppendCount {
  return _list.offscreenAppendCount;
}

- (XNSidebarTabRow*)visibleRowForTab:(XNTab*)tab {
  return [_list visibleRowForTab:tab];
}

- (NSUInteger)pinAnimationGhostCount {
  return _list.pinGhostCount + _neighbourList.pinGhostCount;
}

- (BOOL)pinAnimationRunning {
  return _list.pinAnimationRunning || _neighbourList.pinAnimationRunning;
}

- (NSUInteger)pinAnimationStartCount {
  return _list.pinStartCount + _neighbourList.pinStartCount;
}

+ (NSInteger)reduceMotionOverride {
  return gSidebarReduceOverride;
}

+ (void)setReduceMotionOverride:(NSInteger)override {
  gSidebarReduceOverride = override;
}

+ (BOOL)reduceMotion {
  if (gSidebarReduceOverride >= 0) return gSidebarReduceOverride == 1;
  return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

// No pin animation during a tab drag / its landing (the dragged row has its
// own placeholder handling), with Reduce Motion, or while a Space swipe moves
// the page.
- (BOOL)xn_pinAnimationAllowed {
  return ![XNSidebarView reduceMotion] && !_dragging && !_landing &&
         !_gestureActive;
}

// Wires a freshly created table row. The row is recycled for other tabs, so
// every handler resolves the tab (and its index) through the model when the
// click happens, never from a captured index. Nor from a captured model: the
// shell rebinds the sidebar to another Space's model on a switch and the
// recycled rows stay, so the model is the sidebar's current one at the click.
- (void)xn_setUpTabRow:(XNSidebarTabRow*)row {
  __weak XNSidebarView* weakSelf = self;
  __weak XNSidebarTabRow* weakRow = row;
  NSInteger (^indexOfTab)(void) = ^NSInteger {
    XNTab* t = weakRow.tab;
    NSUInteger idx = t ? [weakSelf.model.store.space.tabs indexOfObjectIdenticalTo:t]
                       : NSNotFound;
    return idx == NSNotFound ? -1 : (NSInteger)idx;
  };
  row.onSelect = ^{
    XNTab* t = weakRow.tab;
    if (t) [weakSelf clickTab:t modifiers:0];
  };
  row.onModifiedClick = ^(NSEvent* event) {
    XNTab* t = weakRow.tab;
    if (t) [weakSelf clickTab:t modifiers:event.modifierFlags];
  };
  row.onClose = ^{
    NSInteger idx = indexOfTab();
    if (idx >= 0) [weakSelf.model closeTabAtIndex:idx];  // Unpins pinned tabs.
  };
  // Media buttons act on the row's tab and never select it.
  row.onToggleMute = ^{
    id<XNBrowserModelProtocol> model = weakSelf.model;
    XNTab* t = weakRow.tab;
    if (t) {
      [model toggleMuteForTab:t];
    }
  };
  row.onTogglePlayPause = ^{
    id<XNBrowserModelProtocol> model = weakSelf.model;
    XNTab* t = weakRow.tab;
    if (t) {
      [model togglePlayPauseForTab:t];
    }
  };
  row.menuProvider = ^NSMenu* {
    XNTab* t = weakRow.tab;
    if (!t) return nil;
    // Right-clicking a row outside the selection selects just that row.
    if (![weakSelf xn_isTabMultiSelected:t]) [weakSelf xn_resetSelectionTo:t];
    return [weakSelf contextMenuForTab:t];
  };
  row.onDragBegin = ^(NSEvent* event, NSPoint start) {
    [weakSelf xn_beginTabDrag:weakRow event:event start:start];
  };
}

- (void)xn_setUpFolderRow:(XNSidebarFolderRow*)row {
  __weak XNSidebarView* weakSelf = self;
  __weak XNSidebarFolderRow* weakRow = row;
  row.onToggle = ^{
    XNFolder* f = weakRow.folder;
    if (f) [weakSelf xn_toggleFolder:f];
  };
  row.onRename = ^(NSString* name) {
    XNSidebarView* me = weakSelf;
    XNFolder* f = me->_renamingFolder ?: weakRow.folder;
    if (f) {
      [me.model renameFolder:f to:name];
      [me xn_flushModelChanges];
    }
  };
  row.onRenameEnd = ^{
    XNSidebarView* me = weakSelf;
    if (me) me->_renamingFolder = nil;
  };
  row.menuProvider = ^NSMenu* {
    XNFolder* f = weakRow.folder;
    return f ? [weakSelf contextMenuForFolder:f] : nil;
  };
  row.onDragBegin = ^(NSEvent* event, NSPoint start) {
    [weakSelf xn_beginFolderDrag:weakRow event:event start:start];
  };
}

- (void)xn_toggleFolder:(XNFolder*)folder {
  _animateNextListUpdate = YES;
  [_model setFolder:folder collapsed:!folder.collapsed];
  [self xn_flushModelChanges];
  if (_animateNextListUpdate) {
    _animateNextListUpdate = NO;
    [_list updateWithSpace:_model.store.space
           selectedFavorite:_model.store.selectedFavorite
                   animated:YES];
  }
  [self xn_pruneSelection];
}

- (void)xn_applyDragStateToFolderRow:(XNSidebarFolderRow*)row {
  const BOOL mine = _dragFolder && row.folder == _dragFolder;
  if ((_dragging || _landing) && mine) {
    row.ghost = YES;
    _dragFolderGhost = row;
  } else if (row.ghost) {
    row.ghost = NO;
  }
  row.dropHighlighted = _dragging && _dropInto && row.folder && row.folder == _dropContainer;
}

- (void)xn_applyKeyFocusToFolderRow:(XNSidebarFolderRow*)row {
  row.keyFocused = _kbActive && row.folder && row.folder == _kbFocus;
}

- (XNSidebarFolderRow*)visibleRowForFolder:(XNFolder*)folder {
  return [_list visibleRowForFolder:folder];
}

- (XNFolder*)renamingFolder {
  return _renamingFolder;
}

- (BOOL (^)(XNFolder*))folderDeleteConfirmation {
  return _folderDeleteConfirmation;
}

- (void)setFolderDeleteConfirmation:(BOOL (^)(XNFolder*))block {
  _folderDeleteConfirmation = [block copy];
}

- (BOOL)folderDragActive {
  return _dragFolder != nil && (_dragging || _landing);
}

- (XNFolder*)tabDragTargetFolder {
  return _dragging && _dropPinned ? _dropContainer : nil;
}

- (void)buildFooter {
  // Customize on the left, space switcher centred, "+" (new space) on
  // the right. The switcher fills the gap between the buttons, so it is
  // centred when the buttons are the same width, and gets the room to decide
  // between emojis and dots.
  NSView* footer = [[NSView alloc] init];
  footer.translatesAutoresizingMaskIntoConstraints = NO;

  XNIconButton* customize = [XNIconButton buttonWithSymbol:@"paintpalette"
                                                 pointSize:13
                                                     alpha:0.6
                                                    target:self
                                                    action:@selector(customizeSpace:)];
  customize.diameter = kFooterHeight;
  customize.toolTip = @"Customize Space";
  customize.accessibilityLabel = @"Customize Space";
  [footer addSubview:customize];
  _customizeButton = customize;

  _switcher = [[XNSpaceSwitcherView alloc] init];
  _switcher.translatesAutoresizingMaskIntoConstraints = NO;
  __weak XNSidebarView* weakSelf = self;
  _switcher.onMove = ^(NSInteger from, NSInteger to) {
    XNSidebarView* strongSelf = weakSelf;
    if (!strongSelf) return;
    id<XNBrowserModelProtocol> m = strongSelf.model;
    NSArray<XNSpace*>* spaces = m.spaceList.spaces;
    if (from >= 0 && from < (NSInteger)spaces.count) {
      [m moveSpace:spaces[from] toIndex:to];
    }
  };
  _switcher.onSelect = ^(NSInteger index) {
    [weakSelf animateToSpaceAtIndex:index];
  };
  [footer addSubview:_switcher];

  XNIconButton* add = [XNIconButton buttonWithSymbol:@"plus"
                                           pointSize:12
                                               alpha:0.6
                                              target:self
                                              action:@selector(newSpace:)];
  add.diameter = kFooterHeight;
  add.toolTip = @"New Space";
  [footer addSubview:add];
  _newSpaceButton = add;
  XNActivate(@[
    [footer.heightAnchor constraintEqualToConstant:kFooterHeight],
    [customize.leadingAnchor constraintEqualToAnchor:footer.leadingAnchor],
    [customize.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
    [add.trailingAnchor constraintEqualToAnchor:footer.trailingAnchor],
    [add.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
    [_switcher.leadingAnchor constraintEqualToAnchor:customize.trailingAnchor
                                            constant:kFooterGap],
    [_switcher.trailingAnchor constraintEqualToAnchor:add.leadingAnchor
                                             constant:-kFooterGap],
    [_switcher.topAnchor constraintEqualToAnchor:footer.topAnchor],
    [_switcher.bottomAnchor constraintEqualToAnchor:footer.bottomAnchor],
  ]);
  [self addFullWidth:footer];
}

#pragma mark Reload

- (void)tabListScrolled:(NSNotification*)note {
  if (_dragging || _landing) {
    return;  // No hover fills under a dragged tab (auto-scroll).
  }
  [XNBoxView refreshHoverInViewTree:_tabListScrollView.documentView];
  // Rows the scroll just pulled in are created after this notification.
  if (!_hoverRefreshQueued) {
    _hoverRefreshQueued = YES;
    __weak XNSidebarView* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
      XNSidebarView* strong = weakSelf;
      if (!strong) return;
      strong->_hoverRefreshQueued = NO;
      if (!strong->_dragging && !strong->_landing) {
        [XNBoxView refreshHoverInViewTree:strong->_tabListScrollView.documentView];
      }
    });
  }
}

- (void)reload {
  if (!_committing && _animTimer && _animCommit >= 0 && !_gestureActive) {
    // A slide that already decided its Space (a click, a shortcut, a swipe
    // released past the dead zone) lands now rather than being dropped: the
    // switch the user asked for happens even when the model changes
    // meanwhile (with Spaces as profiles, other Spaces' windows load in the
    // background).
    [self xn_finishAnimation];
  }
  if (!_committing) {
    [self xn_cancelSwipeImmediately];
  }
  [self xn_pruneKeptPages];
  [self scheduleSlidePrebuild];
  id<XNBrowserModelProtocol> model = _model;
  XNSpace* space = model.store.space;
  __weak XNSidebarView* weakSelf = self;

  // Favorite tiles, reused by tab identity. The selected favorite (if any)
  // shows the glass highlight; it fades in / out in place.
  XNTab* selectedFavorite = model.store.selectedFavorite;
  NSMutableArray<NSView*>* tileViews = [NSMutableArray array];
  NSMutableSet* liveFavorites = [NSMutableSet set];
  for (XNTab* favorite in model.store.favorites) {
    BOOL selected = favorite == selectedFavorite;
    XNFavoriteTile* tile = [_tiles objectForKey:favorite];
    if (!tile) {
      tile = [[XNFavoriteTile alloc] initWithTab:favorite selected:selected];
      __weak XNTab* weakFavorite = favorite;
      tile.onClick = ^(NSEvent* event) {
        XNTab* f = weakFavorite;
        // The sidebar's model at the click: tiles outlive a Space rebind.
        if (f) [weakSelf.model selectFavorite:f];
      };
      tile.menuProvider = ^NSMenu* {
        XNTab* f = weakFavorite;
        return f ? [weakSelf contextMenuForFavorite:f] : nil;
      };
      __weak XNFavoriteTile* weakTile = tile;
      tile.onDragBegin = ^(NSEvent* event, NSPoint start) {
        [weakSelf xn_beginFavoriteDrag:weakTile event:event start:start];
      };
      tile.mediaControls.onToggleMute = ^{
        id<XNBrowserModelProtocol> m = weakSelf.model;
        XNTab* f = weakFavorite;
        if (f) {
          [m toggleMuteForTab:f];
        }
      };
      tile.mediaControls.onTogglePlayPause = ^{
        id<XNBrowserModelProtocol> m = weakSelf.model;
        XNTab* f = weakFavorite;
        if (f) {
          [m togglePlayPauseForTab:f];
        }
      };
      [_tiles setObject:tile forKey:favorite];
    } else {
      [tile updateFromTab:favorite];
      tile.selected = selected;
    }
    tile.alphaValue = (_favoriteDragActive && tile == _favDragTile) ? kDragGhostAlpha : 1;
    [liveFavorites addObject:[NSValue valueWithNonretainedObject:favorite]];
    [tileViews addObject:tile];
  }
  [_favoritesBox setTiles:tileViews];
  {
    BOOL none = tileViews.count == 0;
    BOOL showEmpty = none && !model.privateWindow;
    _favoritesBox.hidden = none;
    _favoritesEmpty.hidden = !showEmpty;
    if (!showEmpty) _favoritesEmpty.highlighted = NO;
  }
  for (XNTab* key in [[_tiles keyEnumerator] allObjects]) {
    if (![liveFavorites containsObject:[NSValue valueWithNonretainedObject:key]]) {
      [_tiles removeObjectForKey:key];
    }
  }

  // Pinned tabs, the separator, "+ New Tab", then the unpinned ones: one
  // table, diffed by row identity (selection only toggles |active|).
  BOOL animate = _animateNextListUpdate;
  _animateNextListUpdate = NO;
  [_list updateWithSpace:space selectedFavorite:selectedFavorite animated:animate];
  [self xn_pruneSelection];

  [(XNSpaceHeaderView*)_spaceHeader configureForSpace:space];
  [self xn_syncKeyFocus];

  [_switcher setSpaces:model.spaceList.spaces selectedIndex:model.spaceList.currentSpaceIndex];
  // Private windows have one space: no switcher, no "+" (new space).
  const BOOL isPrivate = model.privateWindow;
  _switcher.hidden = isPrivate;
  _newSpaceButton.hidden = isPrivate;
  _customizeButton.hidden = isPrivate;
  self.needsLayout = YES;
  // Rebuilt rows start unhovered; once laid out, pick up the one (if any)
  // that ended up under the pointer. One pass for a burst of reloads.
  if (!_hoverReloadQueued) {
    _hoverReloadQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
      XNSidebarView* strong = weakSelf;
      if (!strong) return;
      strong->_hoverReloadQueued = NO;
      [strong tabListScrolled:nil];
    });
  }
}

// Only the content of |tabs| changed (the structure did not): refresh the
// rows that are on screen; off-screen rows are configured when scrolled in.
- (void)setModel:(id<XNBrowserModelProtocol>)model {
  _model = model;
  [self reload];
}

- (void)reloadTabs:(NSArray<XNTab*>*)tabs {
  NSSet* changed = [NSSet setWithArray:tabs];
  NSMutableArray<XNSidebarTabRow*>* rows = [[_list visibleTabRows] mutableCopy];
  [rows addObjectsFromArray:[_neighbourList visibleTabRows] ?: @[]];
  for (XNSidebarTabRow* row in rows) {
    if ([changed containsObject:row.tab]) {
      [row updateFromTab];
    }
  }
  for (XNTab* tab in tabs) {
    if (tab.isFavorite) {
      [[_tiles objectForKey:tab] updateFromTab:tab];
    }
  }
}

- (XNTabMediaControlsView*)mediaControlsForFavorite:(XNTab*)favorite {
  return [[_tiles objectForKey:favorite] mediaControls];
}

// "+   New Tab" (Figma 1:101: pl 12, 13pt @ 75%), first in the tab list.
- (XNBoxView*)makeNewTabRow {
  __weak XNSidebarView* weakSelf = self;
  XNBoxView* newTab = [[XNNewTabCell alloc] init];
  newTab.cornerRadius = 10;
  newTab.hoverFillColor = XNTheme.tabHoverFill;
  NSImageView* plus =
      [NSImageView imageViewWithImage:[XNTheme symbol:@"plus"
                                            pointSize:10
                                               weight:NSFontWeightRegular]];
  plus.translatesAutoresizingMaskIntoConstraints = NO;
  plus.contentTintColor = [XNTheme textWithAlpha:0.75];
  NSTextField* label =
      XNLabel(@"New Tab", [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
              [XNTheme textWithAlpha:0.75]);
  [newTab addSubview:plus];
  [newTab addSubview:label];
  XNActivate(@[
    [plus.leadingAnchor constraintEqualToAnchor:newTab.leadingAnchor
                                       constant:12],
    [plus.centerYAnchor constraintEqualToAnchor:newTab.centerYAnchor],
    [label.leadingAnchor constraintEqualToAnchor:plus.trailingAnchor
                                        constant:10],
    [label.centerYAnchor constraintEqualToAnchor:newTab.centerYAnchor],
  ]);
  newTab.onClick = ^(NSEvent* event) {
    XNSidebarView* strongSelf = weakSelf;
    if (strongSelf.onNewTab) {
      strongSelf.onNewTab();
    } else {
      [strongSelf.model addNewTabWithURL:nil];  // The model at the click.
    }
  };
  return newTab;
}

#pragma mark Space swipe

- (NSView*)spacePageClipView {
  return _pageHost;
}

- (BOOL)spacePageEdgeFadeActive {
  return _pageHost.edgeFadeActive;
}

- (BOOL)spaceSwipeActive {
  return _gestureActive && _axis == 1;
}

- (BOOL)spaceSwipeAnimating {
  return _animTimer != nil;
}

- (CGFloat)xn_pageWidth {
  return NSWidth(_pageHost.bounds);
}

- (NSView*)xn_buildPageForSpace:(XNSpace*)space list:(XNTabList* __strong*)outList {
  XNSpaceHeaderView* header = [[XNSpaceHeaderView alloc] init];
  [header configureForSpace:space];
  XNTabList* list = [[XNTabList alloc] initWithSidebar:self interactive:NO];
  [list updateWithSpace:space selectedFavorite:space.selectedFavorite animated:NO];
  *outList = list;
  XNFavoritesGrid* grid = [[XNFavoritesGrid alloc] init];
  XNFavoritesEmptyView* empty = [[XNFavoritesEmptyView alloc] init];
  NSMutableArray* tiles = [NSMutableArray array];
  for (XNTab* favorite in space.favorites) {
    [tiles addObject:[[XNFavoriteTile alloc] initWithTab:favorite
                                               selected:favorite == space.selectedFavorite]];
  }
  [grid setTiles:tiles];
  NSStackView* page = SidebarPage(grid, empty, header, list);
  grid.hidden = !tiles.count;
  empty.hidden = tiles.count || _model.privateWindow;
  page.translatesAutoresizingMaskIntoConstraints = YES;
  page.wantsLayer = YES;
  return page;
}

- (void)xn_removeNeighbour {
  // The page is kept for the next slide to its Space (the one just landed on,
  // or one a cancelled swipe showed).
  if (_spaceSwipeNeighbourPage && _neighbourFingerprint && _neighbourSpaceID) {
    [self xn_keepPage:_spaceSwipeNeighbourPage
                 list:_neighbourList
          fingerprint:_neighbourFingerprint
              spaceID:_neighbourSpaceID];
  }
  _neighbourFingerprint = nil;
  _neighbourSpaceID = 0;
  [_spaceSwipeNeighbourPage removeFromSuperview];
  [_neighbourSlot removeFromSuperview];
  _neighbourSlot = nil;
  _spaceSwipeNeighbourPage = nil;
  _neighbourList = nil;
  _neighbourIndex = -1;
}

// Positions the pages: the live page is shifted by |disp|; the page of space
// |neighbour| (or none, -1) sits one pitch away on the side it enters from.
- (void)xn_setDisplayOffset:(CGFloat)disp neighbour:(NSInteger)neighbour {
  CGFloat W = [self xn_pageWidth];
  CGFloat pitch = W + kSwipeGap;
  _spaceSwipeOffset = disp;
  _pageHost.blocksHits = disp != 0 || _gestureActive || _animTimer;
  _pageHost.edgeFadeActive = disp != 0 || neighbour >= 0;
  if (neighbour >= 0 && neighbour < (NSInteger)_model.spaceList.spaces.count &&
      neighbour != _model.spaceList.currentSpaceIndex) {
    if (!_spaceSwipeNeighbourPage || _neighbourIndex != neighbour) {
      [self xn_removeNeighbour];
      XNSpace* space = _model.spaceList.spaces[neighbour];
      XNNeighbourPage* kept = [self xn_takeKeptPageForSpace:space];
      if (kept) {
        _spaceSwipeNeighbourPage = kept.page;
        _neighbourList = kept.list;
        _neighbourFingerprint = kept.fingerprint;
      } else {
        _neighbourFingerprint = [self xn_fingerprintForSpace:space];
        _spaceSwipeNeighbourPage = [self xn_buildPageForSpace:space list:&_neighbourList];
      }
      _neighbourSpaceID = space.identifier;
      _neighbourIndex = neighbour;
      _neighbourSlot = [[NSView alloc] initWithFrame:_pageMover.bounds];
      _neighbourSlot.wantsLayer = YES;
      _neighbourSlot.clipsToBounds = NO;
      _neighbourSlot.layer.masksToBounds = NO;
      [_neighbourSlot addSubview:_spaceSwipeNeighbourPage];
      [_pageMover addSubview:_neighbourSlot];
    }
    CGFloat side = neighbour < _model.spaceList.currentSpaceIndex ? -1 : 1;
    // AppKit never draws a view that lies fully outside its superview, and
    // resets view layers' own transforms, so the page keeps frame == host
    // bounds and its slot's sublayerTransform carries the offset.
    _neighbourSlot.frame = _pageMover.bounds;
    _spaceSwipeNeighbourPage.frame = _neighbourSlot.bounds;
    [_spaceSwipeNeighbourPage layoutSubtreeIfNeeded];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _neighbourSlot.layer.sublayerTransform =
        CATransform3DMakeTranslation(side * pitch, 0, 0);
    [CATransaction commit];
  } else if (_spaceSwipeNeighbourPage) {
    [self xn_removeNeighbour];
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _pageMover.layer.sublayerTransform = CATransform3DMakeTranslation(disp, 0, 0);
  [CATransaction commit];
  NSInteger cur = _model.spaceList.currentSpaceIndex;
  [_switcher setSwipeFrom:cur
                       to:_spaceSwipeNeighbourPage ? _neighbourIndex : cur
                 fraction:_spaceSwipeNeighbourPage ? fabs(disp) / pitch : 0];
  if (_onSpaceSwipeProgress && !_suppressSwipeProgress) {
    _onSpaceSwipeProgress(cur, _spaceSwipeNeighbourPage ? _neighbourIndex : cur,
                          _spaceSwipeNeighbourPage ? MIN(1, fabs(disp) / pitch) : 0);
  }
}

#pragma mark Neighbour pages kept for the next slide

- (NSString*)xn_fingerprintForSpace:(XNSpace*)space {
  return XNNeighbourPageFingerprint(space, NSWidth(_pageMover.bounds),
                                    self.effectiveAppearance);
}

// |fingerprint|: what |page| showed when it was built.
- (void)xn_keepPage:(NSView*)page
               list:(XNTabList*)list
        fingerprint:(NSString*)fingerprint
            spaceID:(NSInteger)spaceID {
  if (!page || !list || !fingerprint || spaceID == 0) {
    return;
  }
  if (!_pageCache) {
    _pageCache = [NSMutableDictionary dictionary];
  }
  XNNeighbourPage* kept = [[XNNeighbourPage alloc] init];
  kept.page = page;
  kept.list = list;
  kept.fingerprint = fingerprint;
  _pageCache[@(spaceID)] = kept;
  [self scheduleSlidePrebuild];
}

// The kept page of |space| if it still shows what |space| has (else nil;
// either way the entry is gone: the page is about to be shown or is stale).
- (nullable XNNeighbourPage*)xn_takeKeptPageForSpace:(XNSpace*)space {
  if (space.identifier == 0) {
    return nil;
  }
  NSNumber* key = @(space.identifier);
  XNNeighbourPage* kept = _pageCache[key];
  if (!kept) {
    return nil;
  }
  [_pageCache removeObjectForKey:key];
  return [kept.fingerprint isEqualToString:[self xn_fingerprintForSpace:space]] ? kept : nil;
}

// Only the current Space and its neighbours keep a page; a deleted Space's
// page (and its tabs) goes at once.
- (void)xn_pruneKeptPages {
  if (!_pageCache.count) {
    return;
  }
  NSArray<XNSpace*>* spaces = _model.spaceList.spaces;
  const NSInteger cur = _model.spaceList.currentSpaceIndex;
  NSMutableSet<NSNumber*>* wanted = [NSMutableSet set];
  for (NSInteger i = cur - 1; i <= cur + 1; ++i) {
    if (i >= 0 && i < (NSInteger)spaces.count) {
      [wanted addObject:@(spaces[i].identifier)];
    }
  }
  for (NSNumber* key in _pageCache.allKeys) {
    if (![wanted containsObject:key]) {
      [_pageCache removeObjectForKey:key];
    }
  }
}

// Builds the neighbours' pages after the window settles (a landing, a model
// change), one per idle turn, so a slide's first frame only moves views.
- (void)scheduleSlidePrebuild {
  if (_pagePrebuildTimer || !self.window) {
    return;
  }
  __weak XNSidebarView* weakSelf = self;
  _pagePrebuildTimer = [NSTimer scheduledTimerWithTimeInterval:0.1
                                                       repeats:NO
                                                         block:^(NSTimer*) {
                                                           XNSidebarView* me = weakSelf;
                                                           if (me) {
                                                             me->_pagePrebuildTimer = nil;
                                                             [me xn_prebuildPages];
                                                           }
                                                         }];
  _pagePrebuildTimer.tolerance = 0.05;
}

- (void)xn_prebuildPages {
  if (!self.window || !self.window.visible) {
    return;  // Shown again: the next landing / model change schedules it.
  }
  if (_animTimer || _gestureActive || _dragging || _landing || _favoriteDragActive || _committing ||
      _spaceSwipeNeighbourPage || NSWidth(_pageMover.bounds) < 20) {
    [self scheduleSlidePrebuild];  // Busy: try again shortly.
    return;
  }
  [self xn_pruneKeptPages];
  NSArray<XNSpace*>* spaces = _model.spaceList.spaces;
  const NSInteger cur = _model.spaceList.currentSpaceIndex;
  for (NSInteger i : {cur - 1, cur + 1}) {
    if (i < 0 || i >= (NSInteger)spaces.count) {
      continue;
    }
    XNSpace* space = spaces[i];
    XNNeighbourPage* kept = _pageCache[@(space.identifier)];
    NSString* fingerprint = [self xn_fingerprintForSpace:space];
    if ([kept.fingerprint isEqualToString:fingerprint]) continue;
    XNTabList* list = nil;
    NSView* page = [self xn_buildPageForSpace:space list:&list];
    page.frame = _pageMover.bounds;
    [page layoutSubtreeIfNeeded];
    [self xn_keepPage:page list:list fingerprint:fingerprint spaceID:space.identifier];
    return;  // One page per turn; -xn_keepPage: schedules the next.
  }
  if (_prepareSlidePreview && _prepareSlidePreview()) [self scheduleSlidePrebuild];
}

- (void)testSwipeToRaw:(CGFloat)raw {
  _gestureActive = YES;
  _axis = 1;
  _swipeRaw = raw;
  [self xn_trackRaw];
}

- (void)testReleaseSwipe {
  [self xn_releaseGesture];
}

- (void)xn_stopTimer {
  [_animTimer invalidate];
  _animTimer = nil;
}

// Drops any swipe state without committing (model changed under us).
- (void)xn_cancelSwipeImmediately {
  [self xn_stopTimer];
  _gestureActive = NO;
  _axis = 0;
  [_heldEvents removeAllObjects];
  _swipeRaw = 0;
  _swipeTarget = -1;
  _animCommit = -1;
  _destinationID = 0;
  _slideCompletion = nil;
  if (_spaceSwipeOffset != 0 || _spaceSwipeNeighbourPage || _pageHost.blocksHits) {
    [self xn_setDisplayOffset:0 neighbour:-1];
  }
  _pageHost.blocksHits = NO;
}

static CGFloat Rubber(CGFloat raw, CGFloat W) {
  CGFloat x = fabs(raw);
  CGFloat d = (1 - 1 / (x * kSwipeRubber / W + 1)) * W;
  return raw < 0 ? -d : d;
}

- (BOOL)handleSpaceSwipeScrollEvent:(NSEvent*)e {
  if (_model.privateWindow) {
    return NO;  // One space: the wheel only scrolls the list.
  }
  if (_dragging || _landing) {
    return NO;  // Edge dwell switches spaces during a tab drag.
  }
  return [self xn_handleScroll:e];
}

- (BOOL)xn_handleScroll:(NSEvent*)e {
  if (e.type != NSEventTypeScrollWheel) {
    return NO;
  }
  NSEventPhase phase = e.phase;
  if (phase == NSEventPhaseNone && e.momentumPhase == NSEventPhaseNone) {
    return [self xn_handleMouseScroll:e];
  }
  if (!e.hasPreciseScrollingDeltas) {
    return NO;
  }
  if (e.momentumPhase != NSEventPhaseNone) {
    // Momentum after a swipe never moves the page (or scrolls the list).
    if (_swallowMomentum) {
      if (e.momentumPhase & (NSEventPhaseEnded | NSEventPhaseCancelled)) {
        _swallowMomentum = NO;
      }
      return YES;
    }
    return NO;
  }
  if (phase == NSEventPhaseNone) {
    return NO;  // Plain wheel / mouse.
  }
  if (phase & NSEventPhaseMayBegin) {
    return NO;
  }
  if (phase & NSEventPhaseBegan) {
    _swallowMomentum = NO;
    if (_animTimer && _animCommit >= 0) {
      [self xn_finishAnimation];  // Commit the previous switch first.
    } else if (_animTimer) {
      [self xn_stopTimer];  // Catch the springing page with the finger.
      _swipeRaw = _spaceSwipeOffset;
    }
    if (!_animTimer && _spaceSwipeOffset == 0) {
      _swipeRaw = 0;
    }
    _gestureActive = YES;
    _axis = 0;
    _accX = _accY = 0;
    [_heldEvents removeAllObjects];
    NSPoint p = [self.superview convertPoint:e.locationInWindow fromView:nil];
    NSView* hit = [self hitTest:p];
    _gestureOverScroll = hit && [hit isDescendantOf:_tabListScrollView];
    if (_swipeRaw != 0) {
      _axis = 1;  // Caught mid-spring: stays a swipe.
    }
  }
  if (!_gestureActive) {
    return NO;
  }
  BOOL ended = phase & (NSEventPhaseEnded | NSEventPhaseCancelled);
  if (_axis == 0) {
    _accX += e.scrollingDeltaX;
    _accY += e.scrollingDeltaY;
    [_heldEvents addObject:e];
    if (hypot(_accX, _accY) >= kSwipeDecideDistance || ended) {
      if (fabs(_accX) > fabs(_accY) && !(ended && hypot(_accX, _accY) < 1)) {
        _axis = 1;
        [_heldEvents removeAllObjects];
        _swipeRaw += _accX;
        [self xn_trackRaw];
      } else {
        _axis = 2;
        NSArray* held = [_heldEvents copy];
        [_heldEvents removeAllObjects];
        if (_gestureOverScroll) {
          // Replay what the list has not seen yet (all but |e| unless ended).
          for (NSEvent* h in held) {
            if (h != e) [_tabListScrollView scrollWheel:h];
          }
        }
        if (ended) {
          _gestureActive = NO;
          if (_gestureOverScroll) {
            [_tabListScrollView scrollWheel:e];
            return YES;
          }
          return YES;
        }
        return NO;  // |e| scrolls normally.
      }
    } else {
      return YES;  // Held until the axis is known.
    }
  } else if (_axis == 1) {
    _swipeRaw += e.scrollingDeltaX;
    [self xn_trackRaw];
  } else {
    if (ended) _gestureActive = NO;
    return NO;  // Vertical: the list scrolls.
  }
  if (ended) {
    [self xn_releaseGesture];
  }
  return YES;
}

// Horizontal mouse scrolls (tilt wheel, Shift+wheel, side scroll): one burst
// switches one space. Vertical wheel movement is left to the tab list.
- (BOOL)xn_handleMouseScroll:(NSEvent*)e {
  CGFloat dx = e.scrollingDeltaX, dy = e.scrollingDeltaY;
  if (dx == 0 && dy != 0 && (e.modifierFlags & NSEventModifierFlagShift)) {
    dx = dy;  // Shift+wheel when the system did not already swap the axes.
    dy = 0;
  }
  if (dx == 0 || fabs(dx) <= fabs(dy)) {
    return NO;
  }
  CFTimeInterval now = CACurrentMediaTime();
  if (_animTimer || _gestureActive || now < _mouseLockUntil) {
    return YES;  // Same burst (or busy): swallow.
  }
  _mouseLockUntil = now + kMouseDebounce;
  BOOL forward = dx < 0;
  if (XNShellState.invertMouseSpaceSwitch) {
    forward = !forward;  // Settings > General.
  }
  NSInteger target = _model.spaceList.currentSpaceIndex + (forward ? 1 : -1);
  if (target >= 0 && target < (NSInteger)_model.spaceList.spaces.count) {
    [self animateToSpaceAtIndex:target];
  }
  return YES;
}

- (void)xn_trackRaw {
  CGFloat W = [self xn_pageWidth];
  CGFloat pitch = W + kSwipeGap;
  NSInteger cur = _model.spaceList.currentSpaceIndex;
  NSInteger target = _swipeRaw > 0 ? cur - 1 : cur + 1;
  BOOL valid = _swipeRaw != 0 && target >= 0 &&
               target < (NSInteger)_model.spaceList.spaces.count;
  CGFloat disp;
  if (_swipeRaw == 0) {
    disp = 0;
  } else if (valid) {
    disp = MAX(-pitch, MIN(pitch, _swipeRaw));
  } else {
    disp = Rubber(_swipeRaw, W);
  }
  _swipeTarget = valid ? target : -1;
  [self xn_setDisplayOffset:disp neighbour:valid ? target : -1];
}

- (void)xn_releaseGesture {
  _gestureActive = NO;
  _swallowMomentum = YES;
  CGFloat pitch = [self xn_pageWidth] + kSwipeGap;
  CGFloat raw = _swipeRaw;
  _swipeRaw = 0;
  // Any real swipe switches to the neighbour in its direction; only jitter
  // (inside the dead zone) and the ends (no neighbour) return.
  if (_swipeTarget >= 0 && fabs(raw) >= kSwipeDeadZone) {
    [self xn_animateTo:(raw > 0 ? pitch : -pitch)
                commit:_swipeTarget];
  } else {
    [self xn_animateTo:0 commit:-1];
  }
}

- (void)xn_animateTo:(CGFloat)target commit:(NSInteger)commit {
  [self xn_stopTimer];
  _animTarget = target;
  _animCommit = commit;
  _animV = 0;
  _animNearEndSent = NO;
  _destinationID = commit >= 0 ? _neighbourSpaceID : 0;
  id<XNSpaceList> list = _model.spaceList;
  if (_destinationID && [list respondsToSelector:@selector(prewakeSpace:)]) {
    [list prewakeSpace:_destinationID];
  }
  _animX = _spaceSwipeOffset;
  _animLast = CACurrentMediaTime();
  _pageHost.blocksHits = YES;
  __weak XNSidebarView* weakSelf = self;
  _animTimer = [NSTimer timerWithTimeInterval:1.0 / 120
                                      repeats:YES
                                        block:^(NSTimer* t) {
                                          XNSidebarView* sidebar = weakSelf;
                                          if (sidebar && sidebar->_animTimer == t) [sidebar xn_tick];
                                        }];
  [NSRunLoop.mainRunLoop addTimer:_animTimer forMode:NSRunLoopCommonModes];
}

- (void)xn_tick {
  CFTimeInterval now = CACurrentMediaTime();
  CGFloat dt = MIN(now - _animLast, 1.0 / 20);
  _animLast = now;
  // Critically damped spring, exact step.
  CGFloat w = kSwipeSpringOmega;
  CGFloat e = _animX - _animTarget;
  CGFloat k = exp(-w * dt);
  CGFloat e1 = (e + (_animV + w * e) * dt) * k;
  CGFloat v1 = (_animV - w * (_animV + w * e) * dt) * k;
  _animX = _animTarget + e1;
  _animV = v1;
  BOOL commit = _animCommit >= 0;
  BOOL overshoot = commit && ((_animTarget > 0 && _animX >= _animTarget) ||
                              (_animTarget < 0 && _animX <= _animTarget));
  if (overshoot || (fabs(e1) < 0.4 && fabs(v1) < 8)) {
    [self xn_finishAnimation];
    return;
  }
  if (commit && !_animNearEndSent &&
      fabs(e1) <= kSlideNearEndFraction * [self xn_pageWidth]) {
    _animNearEndSent = YES;
    id<XNSpaceList> list = _model.spaceList;
    if ([list respondsToSelector:@selector(slideNearlyLandedAtSpace:)]) {
      [list slideNearlyLandedAtSpace:_destinationID];
    }
  }
  [self xn_setDisplayOffset:_animX
                  neighbour:commit ? _animCommit : _swipeTarget];
}

- (void)xn_finishAnimation {
  [self xn_stopTimer];
  NSInteger commit = -1;
  if (_animCommit >= 0 && _destinationID) {
    NSArray<XNSpace*>* spaces = _model.spaceList.spaces;
    for (NSUInteger i = 0; i < spaces.count; ++i) {
      if (spaces[i].identifier == _destinationID) {
        commit = (NSInteger)i;
        break;
      }
    }
  }
  void (^done)(void) = _slideCompletion;
  _slideCompletion = nil;
  _animCommit = -1;
  _destinationID = 0;
  _swipeTarget = -1;
  _swipeRaw = 0;
  _committing = YES;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (commit >= 0 && _onSpaceSwipeProgress) {
    // Land the colour blend exactly on the new space before the model
    // changes (the reset below must not blend back to the old one).
    _onSpaceSwipeProgress(_model.spaceList.currentSpaceIndex, commit, 1);
  }
  _suppressSwipeProgress = commit >= 0;
  [self xn_setDisplayOffset:0 neighbour:-1];
  _suppressSwipeProgress = NO;
  _pageHost.blocksHits = NO;
  if (commit >= 0) {
    [_model selectSpaceAtIndex:commit];
    [self xn_flushModelChanges];  // Reloads this sidebar.
  }
  [_switcher setSpaces:_model.spaceList.spaces selectedIndex:_model.spaceList.currentSpaceIndex];
  [self layoutSubtreeIfNeeded];
  [CATransaction commit];
  _committing = NO;
  _mouseLockUntil = CACurrentMediaTime() + kMouseDebounce;
  if (commit >= 0 && done) done();
}

- (void)animateToSpaceAtIndex:(NSInteger)index {
  [self animateToSpaceAtIndex:index completion:nil];
}

- (void)animateToSpaceAtIndex:(NSInteger)index completion:(void (^)(void))completion {
  if (_animTimer && _animCommit >= 0) {
    [self xn_finishAnimation];
  }
  NSInteger cur = _model.spaceList.currentSpaceIndex;
  if (index < 0 || index >= (NSInteger)_model.spaceList.spaces.count || index == cur) {
    if (completion) completion();
    return;
  }
  if (!self.window || [self xn_pageWidth] < 20 || _gestureActive) {
    [_model selectSpaceAtIndex:index];
    [self xn_flushModelChanges];
    if (completion) completion();
    return;
  }
  _slideCompletion = [completion copy];
  [self xn_stopTimer];
  CGFloat pitch = [self xn_pageWidth] + kSwipeGap;
  _swipeTarget = index;
  _swipeRaw = 0;
  [self xn_setDisplayOffset:0 neighbour:index];
  [self xn_animateTo:(index < cur ? pitch : -pitch) commit:index];
}

#pragma mark Tab drag

- (BOOL)tabDragActive {
  return _dragging;
}

- (BOOL)tabDragLanding {
  return _landing;
}

- (NSView*)tabDragOverlay {
  return _dragOverlay.superview ? _dragOverlay : nil;
}

- (NSView*)tabDragFloatingView {
  return _dragFloat;
}

- (XNSidebarTabRow*)tabDragGhostRow {
  return (_dragging || _landing) ? [_list visibleRowForTab:_dragTab] : nil;
}

- (NSView*)tabDragIndicator {
  return _dragIndicator;
}

- (NSArray<NSView*>*)tabDragIndicatorBalls {
  return _dragBalls ?: @[];
}

- (CGFloat)tabDragLeftGlow {
  return _glowLA;
}

- (CGFloat)tabDragRightGlow {
  return _glowRA;
}

- (BOOL)tabDragTargetPinned {
  return _dropPinned;
}

- (BOOL)tabDragTargetFavorites {
  return _dragging && _dropFavorite;
}

- (BOOL)tabDragExternalHover {
  return _dragging && _dragExternal;
}

- (XNSidebarView*)tabDragRemoteTarget {
  return _dragging ? _remote : nil;
}

// Rows of the dragged tab are its ghost while dragging (and while a cancelled
// copy flies back); after a drop the row waits invisible for the copy to land.
- (void)xn_applyDragStateToRow:(XNSidebarTabRow*)row {
  row.multiSelected = [self xn_isTabMultiSelected:row.tab];
  if ((_dragging || _landing) && row.tab == _dragTab) {
    if (_dragging || !_landDrop) {
      row.ghost = YES;
      _dragGhost = row;
    } else {
      row.ghost = NO;
      row.alphaValue = 0;
    }
  } else if (row.ghost) {
    row.ghost = NO;
  }
}

- (void)xn_ensureDragOverlay {
  if (!_dragOverlay) {
    _dragOverlay = [[XNDragOverlayView alloc] initWithFrame:_content.bounds];
    _dragOverlay.wantsLayer = YES;
    _dragOverlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _glowL = [[XNEdgeGlowView alloc] initWithSide:-1];
    _glowR = [[XNEdgeGlowView alloc] initWithSide:1];
    [_dragOverlay addSubview:_glowL];
    [_dragOverlay addSubview:_glowR];

    _dragIndicator = [[XNDragOverlayView alloc] initWithFrame:NSZeroRect];
    _dragIndicator.wantsLayer = YES;
    _dragIndicator.alphaValue = 0;
    _dragIndicator.layer.masksToBounds = NO;
    _dragIndicator.layer.shadowColor = NSColor.blackColor.CGColor;
    _dragIndicator.layer.shadowOpacity = 0.25;
    _dragIndicator.layer.shadowRadius = 1.5;
    _dragIndicator.layer.shadowOffset = CGSizeZero;
    _dragLineView = [[XNBoxView alloc] init];
    _dragLineView.fillColor = XNTheme.accent;
    _dragLineView.capsule = YES;
    [_dragIndicator addSubview:_dragLineView];
    NSMutableArray* balls = [NSMutableArray array];
    for (int i = 0; i < 2; ++i) {
      XNBoxView* ball = [[XNBoxView alloc] init];
      ball.fillColor = XNTheme.accent;
      ball.capsule = YES;
      [_dragIndicator addSubview:ball];
      [balls addObject:ball];
    }
    _dragBalls = balls;
    [_dragOverlay addSubview:_dragIndicator];
  }
  if (_dragOverlay.superview != _content) {
    _dragOverlay.frame = _content.bounds;
    [_content addSubview:_dragOverlay positioned:NSWindowAbove relativeTo:nil];
  }
}

// The floating copy: a selected-style Liquid Glass row (favicon + title).
- (void)xn_buildFloatForTab:(XNTab*)tab size:(NSSize)size {
  [self xn_buildFloatForTab:tab folder:nil size:size];
}

// |folder| (a folder drag): a folder icon and its name instead of a favicon.
- (void)xn_buildFloatForTab:(XNTab*)tab folder:(XNFolder*)folder size:(NSSize)size {
  [_dragFloat removeFromSuperview];
  NSRect bounds = NSMakeRect(0, 0, size.width, size.height);
  _dragFloat = [[NSView alloc] initWithFrame:bounds];
  _dragFloat.wantsLayer = YES;
  _dragFloat.layer.masksToBounds = NO;

  _dragLift = [[NSView alloc] initWithFrame:bounds];
  _dragLift.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  _dragLift.wantsLayer = YES;
  CALayer* lift = _dragLift.layer;
  lift.masksToBounds = NO;
  lift.shadowColor = NSColor.blackColor.CGColor;
  lift.shadowOpacity = 0;
  lift.shadowRadius = 10;
  lift.shadowOffset = CGSizeMake(0, -4);
  CGPathRef path = CGPathCreateWithRoundedRect(NSRectToCGRect(bounds), 10, 10, NULL);
  lift.shadowPath = path;
  CGPathRelease(path);
  [_dragFloat addSubview:_dragLift];

  _tabDragFloatingGlass = [[XNGlassView alloc] initWithFrame:bounds];
  _tabDragFloatingGlass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  _tabDragFloatingGlass.passthrough = YES;
  _tabDragFloatingGlass.cornerRadius = 10;
  _tabDragFloatingGlass.tintColor = XNTheme.selectionGlassTint;
  XNFlippedView* content = [[XNFlippedView alloc] initWithFrame:bounds];
  XNBoxView* favicon = [[XNBoxView alloc]
      initWithFrame:NSMakeRect(10, round((size.height - 16) / 2), 16, 16)];
  if (folder) {
    NSImageView* icon = [[NSImageView alloc]
        initWithFrame:NSMakeRect(9, round((size.height - 18) / 2), 18, 18)];
    icon.image = [NSImage imageWithSystemSymbolName:@"folder.fill" accessibilityDescription:nil];
    icon.contentTintColor = [XNTheme textWithAlpha:0.7];
    [content addSubview:icon];
  } else {
    ShowFavicon(favicon, tab);
    favicon.cornerRadius = 4;
    [content addSubview:favicon];
  }
  XNFadingLabel* title = [[XNFadingLabel alloc]
      initWithText:folder ? folder.name : tab.title
              font:[XNTheme fontOfSize:13 weight:NSFontWeightMedium]
             color:XNTheme.primaryText];
  title.translatesAutoresizingMaskIntoConstraints = YES;
  title.frame = NSMakeRect(34, 0, MAX(0, size.width - 44), size.height);
  title.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [content addSubview:title];
  _tabDragFloatingGlass.contentView = content;
  [_dragLift addSubview:_tabDragFloatingGlass];
  // Below the edge glows and the insertion line: the gap nearest the pointer
  // is always under the copy, and the line must stay visible.
  [_dragOverlay addSubview:_dragFloat positioned:NSWindowBelow relativeTo:_glowL];
}

- (void)xn_applyLift:(CGFloat)lift {
  _lift = lift;
  CGFloat scale = 1 + (kDragLiftScale - 1) * lift;
  CGFloat cx = NSMidX(_dragLift.bounds), cy = NSMidY(_dragLift.bounds);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _dragLift.layer.transform = CATransform3DTranslate(
      CATransform3DScale(CATransform3DMakeTranslation(cx, cy, 0), scale, scale, 1),
      -cx, -cy, 0);
  _dragLift.layer.shadowOpacity = 0.22 * lift;
  [CATransaction commit];
}

- (void)xn_beginTabDrag:(XNSidebarTabRow*)row
                  event:(NSEvent*)event
                  start:(NSPoint)start {
  if (_landing) {
    [self xn_endLanding];
  }
  if (_dragging || !row || !row.window || row.hidden || _gestureActive ||
      _animTimer) {
    return;
  }
  [self xn_ensureDragOverlay];
  [_content layoutSubtreeIfNeeded];
  _dragTab = row.tab;
  _dragModel = _model;
  _dragGhost = row;
  _dragging = YES;
  _landDrop = NO;
  _dragRowFrame = [_dragOverlay convertRect:row.bounds fromView:row];
  NSPoint s = [_dragOverlay convertPoint:start fromView:nil];
  _dragGrab = NSMakePoint(s.x - NSMinX(_dragRowFrame), s.y - NSMinY(_dragRowFrame));
  [self xn_buildFloatForTab:row.tab size:_dragRowFrame.size];
  _dragFloat.frame = _dragRowFrame;
  [self xn_applyLift:0];
  row.ghost = YES;
  _edgeSide = 0;
  _edgeProgress = _glowLA = _glowRA = 0;
  _indShown = NO;
  _dropValid = NO;
  _tabDragTargetBeforeTab = nil;
  _dragLiftStart = _dragLast = CACurrentMediaTime();
  _dragPointer = event.locationInWindow;
  [self xn_startDragTimer];
  [self xn_updateDrag];
  [self xn_layoutDragDecorations];
}

// A folder row dragged: same floating copy, ghost and drop gaps as a tab
// (xn_updateDropTarget), landing in another folder, a gap or the top level.
- (void)xn_beginFolderDrag:(XNSidebarFolderRow*)row
                     event:(NSEvent*)event
                     start:(NSPoint)start {
  if (_landing) {
    [self xn_endLanding];
  }
  if (_dragging || !row || !row.window || row.hidden || !row.folder || _gestureActive ||
      _animTimer) {
    return;
  }
  [self xn_ensureDragOverlay];
  [_content layoutSubtreeIfNeeded];
  _dragTab = nil;
  _dragFolder = row.folder;
  _dragModel = _model;
  _dragFolderGhost = row;
  _dragging = YES;
  _landDrop = NO;
  _dragRowFrame = [_dragOverlay convertRect:row.bounds fromView:row];
  NSPoint s = [_dragOverlay convertPoint:start fromView:nil];
  _dragGrab = NSMakePoint(s.x - NSMinX(_dragRowFrame), s.y - NSMinY(_dragRowFrame));
  [self xn_buildFloatForTab:nil folder:row.folder size:_dragRowFrame.size];
  _dragFloat.frame = _dragRowFrame;
  [self xn_applyLift:0];
  row.ghost = YES;
  _edgeSide = 0;
  _edgeProgress = _glowLA = _glowRA = 0;
  _indShown = NO;
  _dropValid = NO;
  _tabDragTargetBeforeTab = nil;
  _dropContainer = nil;
  _dropInto = NO;
  _dropBeforeFolder = nil;
  _dragLiftStart = _dragLast = CACurrentMediaTime();
  _dragPointer = event.locationInWindow;
  [self xn_startDragTimer];
  [self xn_updateDrag];
  [self xn_layoutDragDecorations];
}

- (void)xn_startDragTimer {
  [_dragTimer invalidate];
  __weak XNSidebarView* weakSelf = self;
  _dragTimer = [NSTimer timerWithTimeInterval:1.0 / 60
                                      repeats:YES
                                        block:^(NSTimer* t) {
                                          [weakSelf xn_dragTick];
                                        }];
  [NSRunLoop.mainRunLoop addTimer:_dragTimer forMode:NSRunLoopCommonModes];
}

#pragma mark Cross-window tab drag

// Source side: the sidebar of another window under |screenPoint| that takes
// the dragged tab. Our own window wins wherever it is (it is the front one:
// the press brought it there). Elsewhere the front-most of our windows at
// the point decides; nil when it has no sidebar there or another app's
// window covers the point.
- (XNSidebarView*)xn_remoteSidebarAtScreenPoint:(NSPoint)screenPoint {
  NSWindow* own = self.window;
  if (!own || !_dragTab || NSPointInRect(screenPoint, own.frame)) {
    return nil;
  }
  // Windows on other Spaces are not listed (nor reachable by the pointer);
  // tests list them all (their windows may sit on a Space the user left).
  for (NSNumber* number in [NSWindow
           windowNumbersWithOptions:gTestIgnoresOtherApps ? NSWindowNumberListAllSpaces : 0]) {
    NSWindow* w = [NSApp windowWithWindowNumber:number.integerValue];
    if (!w || w == own || !w.visible || w.miniaturized || w.ignoresMouseEvents ||
        w.alphaValue <= 0 || !NSPointInRect(screenPoint, w.frame)) {
      continue;
    }
    if (!gTestIgnoresOtherApps) {
      NSInteger top = [NSWindow windowNumberAtPoint:screenPoint belowWindowWithWindowNumber:0];
      if (top != 0 && ![NSApp windowWithWindowNumber:top]) {
        return nil;  // Another app's window is on top there.
      }
    }
    for (XNSidebarView* sidebar in AllSidebars()) {
      if (sidebar != self && sidebar.window == w) {
        return [sidebar xn_takesTab:_dragTab fromModel:_model atScreenPoint:screenPoint]
                   ? sidebar
                   : nil;
      }
    }
    return nil;
  }
  return nil;
}

// Target side: whether a tab of |model|'s window dropped at |screenPoint|
// would land here (visible sidebar under the point, idle, compatible model).
- (BOOL)xn_takesTab:(XNTab*)tab
           fromModel:(id<XNBrowserModelProtocol>)model
       atScreenPoint:(NSPoint)screenPoint {
  NSWindow* w = self.window;
  if (!w || !tab || self.hiddenOrHasHiddenAncestor || self.alphaValue <= 0 ||
      (_dragging && !_dragExternal) || _favoriteDragActive || _gestureActive) {
    return NO;
  }
  NSPoint p = [self convertPoint:[w convertPointFromScreen:screenPoint] fromView:nil];
  if (!NSPointInRect(p, self.bounds)) {
    return NO;
  }
  return [model canMoveTab:tab toModel:_model];
}

// Source side: follows the pointer across windows. Entering another
// window's sidebar hands it the copy; leaving it takes the copy back.
- (void)xn_updateRemoteTarget {
  if (!_dragging || _dragExternal) {
    return;
  }
  NSPoint screen = [self.window convertPointToScreen:_dragPointer];
  XNSidebarView* target = [self xn_remoteSidebarAtScreenPoint:screen];
  XNSidebarView* old = _remote;
  if (target != old) {
    [old xn_externalDragExit];
    _remote = target;
    [target xn_externalDragEnter:_dragTab
                          source:self
                            size:_dragRowFrame.size
                            grab:_dragGrab];
  }
  [target xn_externalDragMoveToScreenPoint:screen];
  _dragFloat.hidden = target != nil;
}

- (void)xn_externalDragEnter:(XNTab*)tab
                      source:(XNSidebarView*)source
                        size:(NSSize)size
                        grab:(NSPoint)grab {
  if (_landing) {
    [self xn_endLanding];
  }
  if (_dragging) {
    return;
  }
  [self xn_ensureDragOverlay];
  [_content layoutSubtreeIfNeeded];
  _dragExternal = YES;
  _dragSource = source;
  _dragTab = tab;
  _dragGhost = nil;
  _dragging = YES;
  _landDrop = NO;
  // Our row column; the source's row height and grab point.
  NSTableView* table = _list.table;
  CGFloat x = [_dragOverlay convertPoint:NSMakePoint(kPadSide, 0) fromView:table].x;
  CGFloat width = NSWidth(table.bounds) > 2 * kPadSide ? NSWidth(table.bounds) - 2 * kPadSide
                                                       : size.width;
  _dragRowFrame = NSMakeRect(x, 0, width, size.height);
  _dragGrab = NSMakePoint(MIN(grab.x, width), grab.y);
  [self xn_buildFloatForTab:tab size:_dragRowFrame.size];
  _dragFloat.frame = _dragRowFrame;
  [self xn_applyLift:1];  // Arrives lifted.
  _edgeSide = 0;
  _edgeProgress = _glowLA = _glowRA = 0;
  _indShown = NO;
  _dropValid = NO;
  _tabDragTargetBeforeTab = nil;
  _dragLast = CACurrentMediaTime();
  _dragLiftStart = _dragLast - kDragLiftDuration;
  [self xn_startDragTimer];
}

- (void)xn_externalDragMoveToScreenPoint:(NSPoint)screenPoint {
  if (!_dragging || !_dragExternal || !self.window) {
    return;
  }
  _dragPointer = [self.window convertPointFromScreen:screenPoint];
  [self xn_updateDrag];
  [self xn_layoutDragDecorations];
}

// The pointer left (or the drag was cancelled): the copy fades out here.
- (void)xn_externalDragExit {
  if (!_dragExternal) {
    return;
  }
  _dragExternal = NO;
  _dragSource = nil;
  if (!_dragging) {
    return;
  }
  _dragging = NO;
  _edgeSide = 0;
  _edgeProgress = 0;
  _landing = YES;
  _landDrop = NO;
  _landRow = nil;
  _landFade = YES;
  _landFrom = _landTo = _dragFloat.frame.origin;
  _landFromLift = _lift;
  _landStart = _dragLast = CACurrentMediaTime();
  [self xn_layoutDragDecorations];
}

// Index in |space|'s tabs (counted without |tab|) of the current drop gap.
- (NSInteger)xn_dropIndexInSpace:(XNSpace*)space excluding:(XNTab*)tab {
  NSMutableArray<XNTab*>* tabs = [space.tabs mutableCopy];
  if (tab) {
    [tabs removeObjectIdenticalTo:tab];
  }
  NSUInteger before = _tabDragTargetBeforeTab ? [tabs indexOfObjectIdenticalTo:_tabDragTargetBeforeTab] : NSNotFound;
  if (before != NSNotFound) {
    return (NSInteger)before;
  }
  if (_dropPinned) {
    NSInteger index = 0;
    while (index < (NSInteger)tabs.count && tabs[index].pinned) ++index;
    return index;
  }
  return (NSInteger)tabs.count;
}

// Target side, on the source's mouse-up: moves the tab into this window at
// the gap, then flies the copy into its new row. NO = refused (no gap, or
// the model said no); the copy fades out and the source flies back.
- (BOOL)xn_externalDragDrop {
  if (!_dragging || !_dragExternal) {
    return NO;
  }
  id<XNBrowserModelProtocol> sourceModel = _dragSource.model;
  if (_animTimer) {
    if (_animCommit >= 0) {
      [self xn_finishAnimation];
    } else {
      [self xn_cancelSwipeImmediately];
    }
  }
  [self layoutSubtreeIfNeeded];
  [self xn_updateDrag];
  XNTab* moved = nil;
  if (_dropValid && _indShown && sourceModel) {
    NSInteger index = [self xn_dropIndexInSpace:_model.store.space excluding:nil];
    moved = [sourceModel moveTab:_dragTab toModel:_model index:index pinned:_dropPinned];
    if (moved && _dropPinned) {
      [_model moveTabs:@[ moved ] toFolder:_dropContainer beforeTab:_tabDragTargetBeforeTab];
    }
  }
  if (!moved) {
    [self xn_externalDragExit];
    return NO;
  }
  _dragExternal = NO;
  _dragSource = nil;
  _dragging = NO;
  _edgeSide = 0;
  _edgeProgress = 0;
  _landing = YES;
  _landDrop = YES;
  _landRow = nil;
  _dragTab = moved;  // Its new row waits hidden for the copy.
  [self xn_flushModelChanges];
  [self layoutSubtreeIfNeeded];
  XNSidebarTabRow* row = [_list visibleRowForTab:moved];
  if (row && row.window && !row.hidden) {
    row.ghost = NO;
    row.alphaValue = 0;
    _landRow = row;
  }
  _landFrom = _dragFloat.frame.origin;
  _landFade = _landRow == nil;
  _landTo = _landFade ? _landFrom
                      : [_dragOverlay convertRect:_landRow.bounds fromView:_landRow].origin;
  _landFromLift = _lift;
  _landStart = _dragLast = CACurrentMediaTime();
  [self xn_layoutDragDecorations];
  return YES;
}

- (BOOL)handleTabDragEvent:(NSEvent*)event {
  if (_favoriteDragActive) {
    switch (event.type) {
      case NSEventTypeLeftMouseDragged:
        [self xn_updateFavoriteDrag:event.locationInWindow];
        return YES;
      case NSEventTypeLeftMouseUp:
        [self xn_updateFavoriteDrag:event.locationInWindow];
        [self xn_finishFavoriteDrag:YES];
        return YES;
      case NSEventTypeKeyDown:
        if (event.keyCode == 53) {  // Esc.
          [self xn_finishFavoriteDrag:NO];
        }
        return YES;
      case NSEventTypeKeyUp:
        return YES;
      default:
        return NO;
    }
  }
  switch (event.type) {
    case NSEventTypeLeftMouseDown:
      if (_landing) {
        [self xn_endLanding];  // A new click settles the previous drop now.
      }
      return NO;
    case NSEventTypeLeftMouseDragged:
      if (!_dragging || _dragExternal) return NO;
      _dragPointer = event.locationInWindow;
      [self xn_updateRemoteTarget];
      [self xn_updateDrag];
      [self xn_layoutDragDecorations];
      return YES;
    case NSEventTypeLeftMouseUp:
      if (!_dragging || _dragExternal) return NO;
      _dragPointer = event.locationInWindow;
      [self xn_updateRemoteTarget];
      [self xn_updateDrag];
      [self xn_finishTabDrag:YES];
      return YES;
    case NSEventTypeKeyDown:
      if (!_dragging || _dragExternal) return NO;
      if (event.keyCode == 53) {  // Esc.
        [self xn_finishTabDrag:NO];
      }
      return YES;
    case NSEventTypeKeyUp:
      return _dragging && !_dragExternal;
    default:
      return NO;
  }
}

// The space an edge dwell steps from: the one being slid to, if any.
- (NSInteger)xn_dragSpaceBase {
  return (_animTimer && _animCommit >= 0) ? _animCommit : _model.spaceList.currentSpaceIndex;
}

// Follows the pointer: moves the copy, finds the edge zone and the drop gap.
- (void)xn_updateDrag {
  if (!_dragging) {
    return;
  }
  if (_remote) {
    // Over another window's sidebar: it shows the copy and the gap.
    _dropValid = NO;
    _dropFavorite = NO;
    _indShown = NO;
    _edgeSide = 0;
    _edgeProgress = 0;
    return;
  }
  NSRect ob = _dragOverlay.bounds;
  NSPoint p = [_dragOverlay convertPoint:_dragPointer fromView:nil];
  CGFloat h = NSHeight(_dragRowFrame);
  // Mostly vertical: a little damped horizontal follow.
  CGFloat dx = p.x - (NSMinX(_dragRowFrame) + _dragGrab.x);
  CGFloat fx = NSMinX(_dragRowFrame) + MAX(-10, MIN(10, dx * 0.25));
  CGFloat fy = p.y - _dragGrab.y;
  fy = MAX(NSMinY(ob) - h / 2, MIN(NSMaxY(ob) - h / 2, fy));
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [_dragFloat setFrameOrigin:NSMakePoint(round(fx), round(fy))];
  [CATransaction commit];

  NSPoint sp = [self convertPoint:_dragPointer fromView:nil];
  CGFloat W = NSWidth(self.bounds);
  BOOL inside = sp.x >= -kDragEdgeZone && sp.x <= W + kDragEdgeZone &&
                sp.y >= 0 && sp.y <= NSHeight(self.bounds);
  int side = 0;
  if (inside) {
    if (sp.x <= kDragEdgeZone) {
      side = -1;
    } else if (sp.x >= W - kDragEdgeZone) {
      side = 1;
    }
  }
  if (side) {
    NSInteger target = [self xn_dragSpaceBase] + side;
    if (target < 0 || target >= (NSInteger)_model.spaceList.spaces.count) {
      side = 0;  // No neighbour that way: no glow, never fires.
    }
  }
  if (side != _edgeSide) {
    _edgeSide = side;
    _edgeProgress = 0;
  }
  _dropValid = inside;
  [self xn_updateDropTarget];
}

struct XNDropGap {
  CGFloat y;  // Document coordinates.
  BOOL pinned;
  __unsafe_unretained XNTab* before;  // nil = end of the section.
  __unsafe_unretained XNTab* prev;    // Row above the gap in its section.
  // Pinned section only: the folder the drop lands in (nil = top level), the
  // sibling folder a dragged folder goes before, a drop onto a folder row,
  // a drop that is refused (a folder into itself) or changes nothing, and the
  // nesting level of the insertion line.
  __unsafe_unretained XNFolder* container;
  __unsafe_unretained XNFolder* beforeFolder;
  BOOL into;
  BOOL invalid;
  BOOL noop;
  NSInteger indent;
};

// Where a tab drop adds a favorite (overlay coordinates, y down): the
// favorite tiles, or with none yet a 40pt zone just above the space header.
- (NSRect)xn_favoritesDropRect {
  if (_model.store.favorites.count) {
    return NSInsetRect([_dragOverlay convertRect:_favoritesBox.bounds
                                        fromView:_favoritesBox],
                       -(kFavDropPad + 2), -(kFavDropPad + 2));
  }
  return [_dragOverlay convertRect:_favoritesEmpty.bounds fromView:_favoritesEmpty];
}

// A dragged tab above the space header targets the favorites (if it can be
// one): sets |_dropFavorite| and the insertion index among the tiles.
- (BOOL)xn_updateFavoriteDropTarget {
  // Another window's tab only lands in the tab list.
  if (!_dragTab || _dragExternal || ![_model canAddTabToFavorites:_dragTab]) {
    return NO;
  }
  NSPoint p = [_dragOverlay convertPoint:_dragPointer fromView:nil];
  NSRect header = [_dragOverlay convertRect:_spaceHeader.bounds fromView:_spaceHeader];
  if (p.y > NSMinY(header) - 1) {
    return NO;
  }
  NSArray<XNTab*>* favorites = _model.store.favorites;
  NSInteger index = favorites.count;
  CGFloat best = CGFLOAT_MAX;
  for (NSUInteger i = 0; i < favorites.count; ++i) {
    XNFavoriteTile* tile = [_tiles objectForKey:favorites[i]];
    if (!tile.window) {
      continue;
    }
    NSRect r = [_dragOverlay convertRect:tile.bounds fromView:tile];
    CGFloat d = hypot(NSMidX(r) - p.x, NSMidY(r) - p.y);
    if (d < best) {
      best = d;
      index = p.x > NSMidX(r) ? (NSInteger)i + 1 : (NSInteger)i;
    }
  }
  _dropFavorite = YES;
  _tabDragFavoriteIndex = index;
  return YES;
}

- (void)xn_updateDropTarget {
  _dropContainer = nil;
  _dropInto = NO;
  _dropBeforeFolder = nil;
  [self xn_updateDropTargetInner];
  for (XNSidebarFolderRow* row in [_list visibleFolderRows]) {
    row.dropHighlighted = _dragging && _indShown && _dropInto && row.folder == _dropContainer;
  }
}

// The pinned-section gap nearest |py| (|hit| = the row under the pointer),
// aware of folders: a gap belongs to the folder level the pointer's x picks
// (rows nest one level deeper per kFolderIndent); the middle of a folder row
// drops into it.
- (XNDropGap)xn_pinnedGapAtY:(CGFloat)py hit:(NSInteger)hit sep:(NSInteger)sep {
  XNSpace* space = _model.store.space;
  NSTableView* table = _list.table;
  const BOOL flat = space.pinnedCollapsed;
  XNDropGap g = {};
  g.pinned = YES;
  if (sep == 0) {
    g.y = MAX(2, NSMinY([_list cellRectForRow:sep]) - kSectionGap / 2);
    return g;
  }
  const NSInteger row = std::clamp(hit, (NSInteger)0, sep - 1);
  NSRect rect = [table rectOfRow:row];
  CGFloat frac = NSHeight(rect) > 0 ? (py - NSMinY(rect)) / NSHeight(rect) : 0.5;
  frac = MAX(0, MIN(1, frac));
  id item = [_list itemAtRow:row];
  if (!flat && [item isKindOfClass:XNFolder.class]) {
    XNFolder* f = item;
    const BOOL ok = !_dragFolder || (f != _dragFolder && ![space folder:f isWithin:_dragFolder]);
    if (ok && frac >= 0.25 && frac <= 0.75) {
      g.into = YES;
      g.container = f;
      g.y = py;
      g.indent = [space depthOfFolder:f] + 1;
      return g;
    }
  }
  const NSInteger gap = row + (frac > 0.5 ? 1 : 0);
  id lower = gap < sep ? [_list itemAtRow:gap] : nil;
  id upper = gap > 0 ? [_list itemAtRow:gap - 1] : nil;
  auto containerOf = [&](id it) -> XNFolder* {
    if (flat || !it) return nil;
    if ([it isKindOfClass:XNFolder.class]) return [space parentOfFolder:it];
    XNTab* t = it;
    return t.pinned ? [space folderWithID:t.folderID] : nil;
  };
  XNFolder* lc = containerOf(lower);
  XNFolder* dc = nil;  // The deepest folder level the gap can belong to.
  if (!flat && upper) {
    if ([upper isKindOfClass:XNFolder.class]) {
      XNFolder* uf = upper;
      dc = uf.collapsed ? [space parentOfFolder:uf] : uf;
    } else {
      dc = containerOf(upper);
    }
  }
  XNFolder* chosen = lc;
  if (dc && dc != lc) {
    const CGFloat px = [table convertPoint:_dragPointer fromView:nil].x;
    const CGFloat level = (px - kPadSide - 22) / kFolderIndent;
    int guard = 0;
    for (XNFolder* f = dc; f && f != lc && guard < 64; f = [space parentOfFolder:f], ++guard) {
      if ([space depthOfFolder:f] + 1 <= level + 0.5) {
        chosen = f;
        break;
      }
    }
  }
  g.container = chosen;
  if (lower && containerOf(lower) == chosen) {
    if ([lower isKindOfClass:XNTab.class]) g.before = lower;
    else g.beforeFolder = lower;
  }
  g.prev = [upper isKindOfClass:XNTab.class] ? upper : nil;
  g.y = gap < sep ? NSMinY([table rectOfRow:gap]) : NSMaxY([table rectOfRow:sep - 1]);
  g.indent = flat ? 0 : (chosen ? [space depthOfFolder:chosen] + 1 : 0);
  if (_dragFolder) {
    g.invalid = chosen && [space folder:chosen isWithin:_dragFolder];
    g.noop = containerOf(_dragFolder) == chosen && (lower == _dragFolder || upper == _dragFolder);
  } else if (_dragTab) {
    g.noop = _dragTab.pinned && containerOf(_dragTab) == chosen &&
             (lower == _dragTab || upper == _dragTab);
  }
  return g;
}

- (void)xn_updateDropTargetInner {
  _dropFavorite = NO;
  if (!_dropValid || _animTimer) {
    _indShown = NO;
    return;
  }
  if ([self xn_updateFavoriteDropTarget]) {
    _indShown = NO;
    return;
  }
  NSTableView* table = _list.table;
  NSRect visible = _tabListScrollView.contentView.bounds;
  CGFloat py = [table convertPoint:_dragPointer fromView:nil].y;
  py = MAX(NSMinY(visible), MIN(NSMaxY(visible), py));

  // Gaps come from the table's row geometry (not from row views), so they
  // exist for rows that are scrolled out too. A row rect is the cell plus
  // half the 4pt gap on each side, so its edges are the gaps themselves.
  NSInteger count = table.numberOfRows;
  if (count < 2) {
    _indShown = NO;
    return;
  }
  NSInteger sep = _list.separatorRow;
  NSInteger hit = [table rowAtPoint:NSMakePoint(NSMidX(table.bounds), py)];
  if (hit < 0) hit = py <= 0 ? 0 : count - 1;
  // In each section only the edges of the row under the pointer (or the
  // closest end row) can win. Preserve the upper gap on exact ties.
  auto nearest = [&](NSInteger first, NSInteger end, BOOL pinned) -> XNDropGap {
    if (pinned) return [self xn_pinnedGapAtY:py hit:hit sep:sep];
    if (first == end) {
      CGFloat y = pinned ? MAX(2, NSMinY([_list cellRectForRow:sep]) - kSectionGap / 2)
                         : NSMaxY([table rectOfRow:sep + 1]);
      return {y, pinned, nil, nil, nil, nil, NO, NO, NO, 0};
    }
    NSInteger row = std::clamp(hit, first, end - 1);
    NSRect rect = [table rectOfRow:row];
    BOOL below = py > NSMidY(rect);
    NSInteger gap = row + below;
    return {below ? NSMaxY(rect) : NSMinY(rect), pinned,
            gap < end ? [_list tabAtRow:gap] : nil,
            gap > first ? [_list tabAtRow:gap - 1] : nil,
            nil, nil, NO, NO, NO, 0};
  };
  XNDropGap top = nearest(0, sep, YES);
  XNDropGap bottom = nearest(sep + 2, count, NO);
  const auto& best = fabs(top.y - py) <= fabs(bottom.y - py) ? top : bottom;
  _dropPinned = best.pinned;
  _tabDragTargetBeforeTab = best.before;
  _dropContainer = best.container;
  _dropInto = best.into;
  _dropBeforeFolder = best.beforeFolder;
  if (best.pinned) {
    _indNoop = best.noop || best.into;  // Into a folder: the row highlights, no line.
  } else {
    _indNoop = _dragTab && (best.before == _dragTab || best.prev == _dragTab);
  }
  if (best.invalid) {
    _indShown = NO;
    return;
  }
  NSRect clipInOverlay = [_dragOverlay convertRect:_list.container.bounds
                                          fromView:_list.container];
  const CGFloat inset = MIN(best.indent, kMaxIndentDepth + 1) * kFolderIndent;
  NSPoint at = [_dragOverlay convertPoint:NSMakePoint(kPadSide + inset, best.y) fromView:table];
  _indX = at.x;
  _indW = NSWidth(table.bounds) - 2 * kPadSide - inset;
  _indTargetY = MAX(NSMinY(clipInOverlay) + 1, MIN(NSMaxY(clipInOverlay) - 1, at.y));
  if (!_indShown) {
    _indY = _indTargetY;
    _indShown = YES;
  }
}

- (void)xn_layoutDragDecorations {
  NSRect ob = _dragOverlay.bounds;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _glowL.frame = NSMakeRect(0, 0, kDragGlowWidth, NSHeight(ob));
  _glowR.frame = NSMakeRect(NSWidth(ob) - kDragGlowWidth, 0, kDragGlowWidth, NSHeight(ob));
  _glowL.alphaValue = _glowLA;
  _glowR.alphaValue = _glowRA;
  CGFloat span = _indW + 2 * kDragBallOutset;  // Ball centre to ball centre.
  _dragIndicator.frame =
      NSMakeRect(_indX - kDragBallOutset - kDragBall / 2, _indY - kDragBall / 2,
                 span + kDragBall, kDragBall);
  _dragLineView.frame = NSMakeRect(kDragBall / 2, (kDragBall - kDragLine) / 2,
                                   span, kDragLine);
  if (_dragBalls.count == 2) {
    _dragBalls[0].frame = NSMakeRect(0, 0, kDragBall, kDragBall);
    _dragBalls[1].frame = NSMakeRect(span, 0, kDragBall, kDragBall);
  }
  [CATransaction commit];
  // Favorites drop target: tint the tiles' box, or show the "drop" zone.
  BOOL favoriteTarget = _dragging && _dropFavorite;
  BOOL emptyFavorites = _model.store.favorites.count == 0;
  BOOL dropShown = favoriteTarget && !emptyFavorites;
  if (dropShown != _favDropShown) {
    _favDropShown = dropShown;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.12;
      self->_favDropBox.animator.alphaValue = dropShown ? 1 : 0;
    }];
  }
  if (_dragging) {
    // See-through over the favorites, so the tint / drop zone shows.
    _dragFloat.alphaValue = favoriteTarget ? 0.55 : 1;
  }
  _favoritesEmpty.highlighted = favoriteTarget && emptyFavorites;
  CGFloat alphaTarget = (_dragging && _indShown && !_indNoop) ? 0.8 : 0;
  if (alphaTarget != _indAlphaTarget) {
    _indAlphaTarget = alphaTarget;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.1;
      self->_dragIndicator.animator.alphaValue = alphaTarget;
    }];
  }
}

- (void)xn_autoScroll:(CGFloat)dt {
  if (!_dropValid || _animTimer) {
    return;
  }
  NSClipView* clip = _tabListScrollView.contentView;
  NSRect b = clip.bounds;
  NSPoint pc = [clip convertPoint:_dragPointer fromView:nil];
  CGFloat top = clip.isFlipped ? pc.y - NSMinY(b) : NSMaxY(b) - pc.y;
  CGFloat bottom = NSHeight(b) - top;
  CGFloat v = 0;
  if (top < kDragAutoScrollZone) {
    v = -MIN(2.0, (kDragAutoScrollZone - top) / kDragAutoScrollZone);
  } else if (bottom < kDragAutoScrollZone) {
    v = MIN(2.0, (kDragAutoScrollZone - bottom) / kDragAutoScrollZone);
  }
  if (v == 0) {
    return;
  }
  CGFloat maxY = MAX(0, NSHeight(_tabListScrollView.documentView.frame) - NSHeight(b));
  CGFloat y = MAX(0, MIN(maxY, NSMinY(b) + v * kDragAutoScrollSpeed * dt));
  if (fabs(y - NSMinY(b)) < 0.01) {
    return;
  }
  [clip scrollToPoint:NSMakePoint(NSMinX(b), y)];
  [_tabListScrollView reflectScrolledClipView:clip];
}

- (void)xn_dragTick {
  if (_dragExternal && _dragging) {
    // The source went away or stopped without telling us: let go.
    XNSidebarView* source = _dragSource;
    if (!source || !source->_dragging || source->_remote != self) {
      [self xn_externalDragExit];
    }
  }
  CFTimeInterval now = CACurrentMediaTime();
  CGFloat dt = MIN(now - _dragLast, 0.05);
  _dragLast = now;
  CGFloat fade = dt / kDragGlowFadeOut;
  _glowLA = (_dragging && _edgeSide == -1) ? _edgeProgress : MAX(0, _glowLA - fade);
  _glowRA = (_dragging && _edgeSide == 1) ? _edgeProgress : MAX(0, _glowRA - fade);
  if (_landing) {
    CGFloat t = MIN(1, (now - _landStart) / kDragLandDuration);
    CGFloat e = 1 - pow(1 - t, 3);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_dragFloat setFrameOrigin:NSMakePoint(_landFrom.x + (_landTo.x - _landFrom.x) * e,
                                           _landFrom.y + (_landTo.y - _landFrom.y) * e)];
    if (_landFade) {
      _dragFloat.alphaValue = 1 - e;
    }
    [CATransaction commit];
    [self xn_applyLift:_landFromLift * (1 - e)];
    [self xn_layoutDragDecorations];
    if (t >= 1) {
      [self xn_endLanding];
    }
    return;
  }
  if (!_dragging) {
    [_dragTimer invalidate];
    _dragTimer = nil;
    return;
  }
  CGFloat t = MIN(1, (now - _dragLiftStart) / kDragLiftDuration);
  [self xn_applyLift:1 - pow(1 - t, 3)];
  [self xn_autoScroll:dt];
  if (_edgeSide != 0) {
    _edgeProgress += dt / kDragEdgeDwell;
    if (_edgeProgress >= 1) {
      // Held long enough: slide to the neighbour; holding on repeats.
      NSInteger target = [self xn_dragSpaceBase] + _edgeSide;
      _edgeProgress = 0;
      if (target >= 0 && target < (NSInteger)_model.spaceList.spaces.count) {
        [self animateToSpaceAtIndex:target];
      }
    }
    if (_edgeSide == -1) _glowLA = _edgeProgress;
    if (_edgeSide == 1) _glowRA = _edgeProgress;
  }
  [self xn_updateDrag];
  if (_indShown) {
    CGFloat k = 1 - exp(-dt / 0.03);  // ~0.1s to settle.
    _indY += (_indTargetY - _indY) * k;
    if (fabs(_indTargetY - _indY) < 0.25) {
      _indY = _indTargetY;
    }
  }
  [self xn_layoutDragDecorations];
}

// Drop (or cancel): commit the move, then fly the copy into its slot.
- (void)xn_finishTabDrag:(BOOL)drop {
  if (!_dragging || _dragExternal) {
    return;
  }
  if (_animTimer) {
    if (_animCommit >= 0) {
      [self xn_finishAnimation];
    } else {
      [self xn_cancelSwipeImmediately];
    }
  }
  if (XNSidebarView* remote = _remote) {
    // Over another window's sidebar: it decides and lands the copy there.
    _remote = nil;
    BOOL moved = drop && [remote xn_externalDragDrop];
    if (!drop) {
      [remote xn_externalDragExit];
    }
    if (moved) {
      [self xn_endLanding];  // Our copy is hidden; the row leaves with the tab.
      [self xn_flushModelChanges];
      return;
    }
    _dragFloat.hidden = NO;  // Refused: fly back from the edge.
  }
  [self layoutSubtreeIfNeeded];
  [self xn_updateDrag];
  BOOL toFavorites = drop && _dropValid && _dropFavorite;
  BOOL commit = drop && _dropValid && (_indShown || toFavorites);
  _dragging = NO;
  _edgeSide = 0;
  _edgeProgress = 0;
  _landing = YES;
  _landDrop = commit;
  _landRow = nil;
  XNTab* tab = _dragTab;
  NSRect favoriteLanding = NSZeroRect;
  if (toFavorites) {
    NSInteger index = _tabDragFavoriteIndex;
    if ([_model addTabToFavorites:tab atIndex:index]) {
      [self xn_flushModelChanges];
      [self layoutSubtreeIfNeeded];
      NSArray<XNTab*>* favorites = _model.store.favorites;
      NSInteger at = MIN(MAX(index, (NSInteger)0), (NSInteger)favorites.count - 1);
      XNFavoriteTile* tile = at >= 0 ? [_tiles objectForKey:favorites[at]] : nil;
      if (tile.window) {
        favoriteLanding = [_dragOverlay convertRect:tile.bounds fromView:tile];
      }
    }
  } else if (commit && _dragFolder) {
    // A folder lands in another folder / a gap; a cycle was refused already.
    [_model moveFolder:_dragFolder toParent:_dropContainer beforeFolder:_dropBeforeFolder];
    [self xn_flushModelChanges];
    [self layoutSubtreeIfNeeded];
  } else if (commit) {
    NSArray<XNTab*>* group = [self xn_dragGroupForTab:tab];
    if ([group containsObject:_tabDragTargetBeforeTab]) _tabDragTargetBeforeTab = nil;
    if (_dropPinned && _dragModel == _model) {
      // Pinned (into a folder or a loose pinned slot); pins unpinned tabs.
      [_model moveTabs:group toFolder:_dropContainer beforeTab:_tabDragTargetBeforeTab];
    } else {
      for (XNTab* t in group) {
        NSInteger index = [self xn_dropIndexInSpace:_model.store.space excluding:t];
        // Reloads; the tab's row (reused, or new in another space) waits hidden.
        [_dragModel moveTab:t
                    toSpace:_model.spaceList.currentSpaceIndex
                      index:index
                     pinned:_dropPinned];
      }
    }
    [self xn_flushModelChanges];
    [self layoutSubtreeIfNeeded];
    XNSidebarTabRow* row = [_list visibleRowForTab:tab];
    if (row && row.window && !row.hidden) {
      row.ghost = NO;
      row.alphaValue = 0;
      _landRow = row;
    }
  } else {
    XNSidebarTabRow* ghost = [_list visibleRowForTab:tab];
    if (ghost.window && !ghost.hidden) {
      _landRow = ghost;  // Fly back to the ghost.
    }
  }
  _landFrom = _dragFloat.frame.origin;
  _landFade = _landRow == nil;
  _landTo = _landFade ? _landFrom
                      : [_dragOverlay convertRect:_landRow.bounds fromView:_landRow].origin;
  if (!NSIsEmptyRect(favoriteLanding)) {
    // Shrink-free flight into the new tile, fading out.
    NSSize size = _dragFloat.frame.size;
    _landTo = NSMakePoint(NSMidX(favoriteLanding) - size.width / 2,
                          NSMidY(favoriteLanding) - size.height / 2);
  }
  _landFromLift = _lift;
  _landStart = _dragLast = CACurrentMediaTime();
  [self xn_layoutDragDecorations];
}

// The tabs a drag of |tab| moves: the multi-tab selection when |tab| is in it
// (visual order), else |tab| alone.
- (NSArray<XNTab*>*)xn_dragGroupForTab:(XNTab*)tab {
  if (!tab) return @[];
  NSArray<XNTab*>* selection = [self selectedTabs];
  if (selection.count > 1 && [selection containsObject:tab] && _dragModel == _model) {
    return selection;
  }
  return @[ tab ];
}

- (void)xn_endLanding {
  if (XNSidebarView* remote = _remote) {
    _remote = nil;
    [remote xn_externalDragExit];
  }
  _dragExternal = NO;
  _dragSource = nil;
  [_dragTimer invalidate];
  _dragTimer = nil;
  BOOL wasActive = _dragging || _landing;
  _dragging = NO;
  _landing = NO;
  _dragTab = nil;
  _dragFolder = nil;
  _dropContainer = nil;
  _dropInto = NO;
  _dropBeforeFolder = nil;
  _tabDragTargetBeforeTab = nil;
  _dropFavorite = NO;
  _indShown = NO;
  _edgeSide = 0;
  _glowLA = _glowRA = 0;
  for (XNSidebarFolderRow* r in [_list visibleFolderRows]) {
    r.ghost = NO;
    r.dropHighlighted = NO;
    r.alphaValue = 1;
  }
  _dragFolderGhost.ghost = NO;
  _dragFolderGhost = nil;
  [_dragFloat removeFromSuperview];
  _dragFloat = nil;
  _dragLift = nil;
  _tabDragFloatingGlass = nil;
  // The ghost / landing row may have been recycled while the list scrolled:
  // clear every row view that still shows drag state.
  for (XNSidebarTabRow* r in [_list visibleTabRows]) {
    if (r.ghost || r.alphaValue != 1) {
      r.ghost = NO;
      r.alphaValue = 1;
    }
  }
  for (XNSidebarTabRow* r in @[ _dragGhost ?: (id)NSNull.null,
                                _landRow ?: (id)NSNull.null ]) {
    if ((id)r == NSNull.null) continue;
    r.ghost = NO;
    r.alphaValue = 1;
  }
  _dragGhost = nil;
  _landRow = nil;
  [self xn_layoutDragDecorations];
  [_dragOverlay removeFromSuperview];
  if (wasActive) {
    [self tabListScrolled:nil];
    if (_onPointerMoved) _onPointerMoved();
  }
}

#pragma mark Favorite drag

// Press-and-move on a tile: a snapshot follows the pointer, the tile stays as
// a ghost; the drop moves the favorite to the tile slot nearest the pointer.
- (void)xn_beginFavoriteDrag:(XNFavoriteTile*)tile
                       event:(NSEvent*)event
                       start:(NSPoint)start {
  if (_dragging || _landing || _favoriteDragActive || !tile.window || _gestureActive ||
      _animTimer) {
    return;
  }
  NSUInteger from = [_model.store.favorites indexOfObjectIdenticalTo:tile.tab];
  if (from == NSNotFound) {
    return;
  }
  [self xn_ensureDragOverlay];
  [_content layoutSubtreeIfNeeded];
  _favoriteDragActive = YES;
  _favDragTile = tile;
  _tabDragFavoriteIndex = (NSInteger)from;
  NSRect r = [_dragOverlay convertRect:tile.bounds fromView:tile];
  NSPoint s = [_dragOverlay convertPoint:start fromView:nil];
  _favDragGrab = NSMakePoint(s.x - NSMinX(r), s.y - NSMinY(r));
  NSBitmapImageRep* rep = [tile bitmapImageRepForCachingDisplayInRect:tile.bounds];
  [tile cacheDisplayInRect:tile.bounds toBitmapImageRep:rep];
  NSImage* image = [[NSImage alloc] initWithSize:tile.bounds.size];
  [image addRepresentation:rep];
  NSImageView* copy = [NSImageView imageViewWithImage:image];
  copy.imageScaling = NSImageScaleNone;
  copy.frame = r;
  copy.wantsLayer = YES;
  copy.layer.masksToBounds = NO;
  copy.layer.shadowColor = NSColor.blackColor.CGColor;
  copy.layer.shadowOpacity = 0.22;
  copy.layer.shadowRadius = 8;
  copy.layer.shadowOffset = CGSizeMake(0, -3);
  copy.layer.cornerRadius = 10;
  copy.layer.backgroundColor = XNTheme.pinnedTileFill.CGColor;
  _favDragFloat = copy;
  [_dragOverlay addSubview:copy];
  tile.alphaValue = kDragGhostAlpha;
  [self xn_updateFavoriteDrag:event.locationInWindow];
}

- (void)xn_updateFavoriteDrag:(NSPoint)pointInWindow {
  if (!_favoriteDragActive) {
    return;
  }
  NSPoint p = [_dragOverlay convertPoint:pointInWindow fromView:nil];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [_favDragFloat setFrameOrigin:NSMakePoint(round(p.x - _favDragGrab.x),
                                            round(p.y - _favDragGrab.y))];
  [CATransaction commit];
  // Released away from the favorites, the drag is cancelled.
  NSRect zone = NSInsetRect(
      [_dragOverlay convertRect:_favoritesBox.bounds fromView:_favoritesBox], -16, -16);
  _favDropInside = NSPointInRect(p, zone);
  NSArray<XNTab*>* favorites = _model.store.favorites;
  CGFloat best = CGFLOAT_MAX;
  for (NSUInteger i = 0; i < favorites.count; ++i) {
    XNFavoriteTile* tile = [_tiles objectForKey:favorites[i]];
    if (!tile.window) {
      continue;
    }
    NSRect r = [_dragOverlay convertRect:tile.bounds fromView:tile];
    CGFloat d = hypot(NSMidX(r) - p.x, NSMidY(r) - p.y);
    if (d < best) {
      best = d;
      _tabDragFavoriteIndex = (NSInteger)i;
    }
  }
}

- (void)xn_finishFavoriteDrag:(BOOL)drop {
  if (!_favoriteDragActive) {
    return;
  }
  XNFavoriteTile* tile = _favDragTile;
  _favoriteDragActive = NO;
  _favDragTile = nil;
  [_favDragFloat removeFromSuperview];
  _favDragFloat = nil;
  tile.alphaValue = 1;
  if (!_dragging && !_landing) {
    [_dragOverlay removeFromSuperview];
  }
  NSUInteger from = [_model.store.favorites indexOfObjectIdenticalTo:tile.tab];
  if (drop && _favDropInside && from != NSNotFound &&
      (NSInteger)from != _tabDragFavoriteIndex) {
    [_model moveFavoriteAtIndex:from toIndex:_tabDragFavoriteIndex];
    [self xn_flushModelChanges];
  }
}

#pragma mark Menus

- (NSMenu*)contextMenuForFavorite:(XNTab*)favorite {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Favorite"];
  __weak id<XNBrowserModelProtocol> model = _model;
  __weak XNTab* weakFavorite = favorite;
  void (^add)(NSString*, void (^)(void)) = ^(NSString* title, void (^block)(void)) {
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title
                                                  action:@selector(xn_runBlock:)
                                           keyEquivalent:@""];
    item.target = self;
    item.representedObject = [block copy];
    [menu addItem:item];
  };
  add(@"Open in New Tab", ^{
    XNTab* f = weakFavorite;
    if (f) [model openFavoriteInNewTab:f];
  });
  add(@"Copy Link", ^{
    XNTab* f = weakFavorite;
    NSString* url = f.url.length && ![f.url isEqualToString:XNNewTabURL]
                        ? f.url
                        : f.homeURL;
    if (url.length) {
      [NSPasteboard.generalPasteboard clearContents];
      [NSPasteboard.generalPasteboard setString:url forType:NSPasteboardTypeString];
    }
  });
  [menu addItem:NSMenuItem.separatorItem];
  add(@"Remove from Favorites", ^{
    XNTab* f = weakFavorite;
    if (f) [model removeFavorite:f];
  });
  return menu;
}

- (NSMenu*)contextMenuForTabAtIndex:(NSInteger)index {
  NSArray<XNTab*>* tabs = _model.store.space.tabs;
  if (index < 0 || index >= (NSInteger)tabs.count) return [[NSMenu alloc] initWithTitle:@"Tab"];
  return [self contextMenuForTab:tabs[index]];
}

// Adds a block-backed item.
- (NSMenuItem*)xn_addItem:(NSString*)title to:(NSMenu*)menu block:(void (^)(void))block {
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title
                                                action:@selector(xn_runBlock:)
                                         keyEquivalent:@""];
  item.target = self;
  item.representedObject = [block copy];
  [menu addItem:item];
  return item;
}

- (void)xn_closeTabs:(NSArray<XNTab*>*)tabs {
  // Highest index first; a tab's index is looked up each time.
  NSArray<XNTab*>* sorted = [tabs sortedArrayUsingComparator:^NSComparisonResult(XNTab* a, XNTab* b) {
    NSUInteger ia = [_model.store.space.tabs indexOfObjectIdenticalTo:a];
    NSUInteger ib = [_model.store.space.tabs indexOfObjectIdenticalTo:b];
    return ia < ib ? NSOrderedDescending : (ia > ib ? NSOrderedAscending : NSOrderedSame);
  }];
  for (XNTab* t in sorted) {
    NSUInteger i = [_model.store.space.tabs indexOfObjectIdenticalTo:t];
    if (i != NSNotFound) [_model closeTabAtIndex:(NSInteger)i];
  }
  [_selection removeAllObjects];
  [self xn_flushModelChanges];
}

// "Add to Folder" entries: every folder under |parent|, depth first, indented.
- (void)xn_addFolderItemsOf:(XNFolder*)parent to:(NSMenu*)sub targets:(NSArray<XNTab*>*)targets {
  XNSpace* space = _model.store.space;
  __weak XNSidebarView* weakSelf = self;
  for (XNFolder* f in [space childFoldersOf:parent]) {
    __weak XNFolder* weakFolder = f;
    NSMenuItem* item = [self xn_addItem:f.name to:sub block:^{
      XNSidebarView* me = weakSelf;
      XNFolder* folder = weakFolder;
      if (me && folder) {
        [me.model moveTabs:targets toFolder:folder beforeTab:nil];
        [me xn_flushModelChanges];
      }
    }];
    item.indentationLevel = MIN([space depthOfFolder:f], 4);
    BOOL all = YES;
    for (XNTab* t in targets) all &= t.pinned && [space folderWithID:t.folderID] == f;
    item.state = all ? NSControlStateValueOn : NSControlStateValueOff;
    [self xn_addFolderItemsOf:f to:sub targets:targets];
  }
}

- (NSMenu*)contextMenuForTab:(XNTab*)clicked {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Tab"];
  menu.autoenablesItems = NO;
  __weak id<XNBrowserModelProtocol> model = _model;
  __weak XNSidebarView* weakSelf = self;
  XNSpace* space = _model.store.space;
  NSArray<XNTab*>* selection = [self selectedTabs];
  NSArray<XNTab*>* targets = selection.count > 1 && [selection containsObject:clicked]
                                 ? selection
                                 : @[ clicked ];
  const NSUInteger n = targets.count;
  NSString* noun = n > 1 ? [NSString stringWithFormat:@"%lu Tabs", (unsigned long)n] : @"Tab";
  NSInteger index = (NSInteger)[space.tabs indexOfObjectIdenticalTo:clicked];
  if (n == 1) {
    [self xn_addItem:@"New Tab Below" to:menu block:^{
      [model addNewTabWithURL:nil];
      [model moveTabAtIndex:model.store.space.tabs.count - 1
                    toIndex:MIN(index + 1, (NSInteger)model.store.space.tabs.count - 1)];
    }];
  }
  // Pin / Unpin: all pinned -> unpin; else pin (those not yet pinned).
  BOOL allPinned = YES;
  for (XNTab* t in targets) allPinned &= t.pinned;
  NSArray<XNTab*>* pinTargets = targets;
  [self xn_addItem:allPinned ? (n > 1 ? @"Unpin Tabs" : @"Unpin Tab") : (n > 1 ? @"Pin Tabs" : @"Pin Tab")
                to:menu
             block:^{
    for (XNTab* t in pinTargets) {
      NSUInteger i = [model.store.space.tabs indexOfObjectIdenticalTo:t];
      if (i != NSNotFound && t.pinned == allPinned) [model togglePinAtIndex:(NSInteger)i];
    }
  }];
  if (n == 1) {
    [self xn_addItem:@"Duplicate" to:menu block:^{
      [model duplicateTabAtIndex:index];
    }];
    __weak XNTab* weakTab = clicked;
    if (!_model.privateWindow) {  // Private windows have no favorites.
      NSMenuItem* fav = [self xn_addItem:@"Add to Favorites" to:menu block:^{
        XNTab* t = weakTab;
        if (t) [model addTabToFavorites:t atIndex:-1];
      }];
      fav.enabled = [_model canAddTabToFavorites:clicked];
    }
  }
  [menu addItem:NSMenuItem.separatorItem];
  // Folders: an existing one (indented like the tree), or a new one that
  // takes the tabs.
  NSMenuItem* addTo = [[NSMenuItem alloc] initWithTitle:@"Add to Folder"
                                                 action:nil
                                          keyEquivalent:@""];
  NSMenu* sub = [[NSMenu alloc] initWithTitle:@"Add to Folder"];
  sub.autoenablesItems = NO;
  [self xn_addFolderItemsOf:nil to:sub targets:targets];
  if (sub.numberOfItems) [sub addItem:NSMenuItem.separatorItem];
  [self xn_addItem:@"New Folder" to:sub block:^{
    [weakSelf createFolderWithTabs:targets parent:nil];
  }];
  addTo.submenu = sub;
  [menu addItem:addTo];
  [self xn_addItem:n > 1 ? [NSString stringWithFormat:@"New Folder with %lu Tabs", (unsigned long)n]
                         : @"New Folder with Tab"
                to:menu
             block:^{
    [weakSelf createFolderWithTabs:targets parent:nil];
  }];
  BOOL anyInFolder = NO;
  for (XNTab* t in targets) anyInFolder |= t.pinned && [space folderWithID:t.folderID] != nil;
  if (anyInFolder) {
    [self xn_addItem:@"Remove from Folder" to:menu block:^{
      [model moveTabs:targets toFolder:nil beforeTab:nil];
      [weakSelf xn_flushModelChanges];
    }];
  }
  if (n == 1) {
    [menu addItem:NSMenuItem.separatorItem];
    [self xn_addItem:@"Move Up" to:menu block:^{
      [model moveTabAtIndex:index toIndex:index - 1];
    }];
    [self xn_addItem:@"Move Down" to:menu block:^{
      [model moveTabAtIndex:index toIndex:index + 1];
    }];
  }
  [menu addItem:NSMenuItem.separatorItem];
  [self xn_addItem:n > 1 ? [NSString stringWithFormat:@"Close %@", noun] : @"Close Tab"
                to:menu
             block:^{
    if (n > 1) {
      [weakSelf xn_closeTabs:targets];
    } else {
      [model closeTabAtIndex:index];
    }
  }];
  if (n == 1) {
    [self xn_addItem:@"Close Other Tabs" to:menu block:^{
      [model closeOtherTabsExceptIndex:index];
    }];
    // Below = later in the list: only unpinned tabs go (pinned rows are above
    // the unpinned ones, favorites are not in the list).
    NSMenuItem* below = [self xn_addItem:@"Close Tabs Below" to:menu block:^{
      [weakSelf xn_closeTabsBelowIndex:index];
    }];
    below.enabled = [self xn_hasClosableTabsBelowIndex:index];
  }
  return menu;
}

#pragma mark Folders

- (NSMenu*)contextMenuForFolder:(XNFolder*)folder {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Folder"];
  menu.autoenablesItems = NO;
  __weak XNSidebarView* weakSelf = self;
  __weak XNFolder* weakFolder = folder;
  [self xn_addItem:@"Rename" to:menu block:^{
    XNFolder* f = weakFolder;
    if (f) [weakSelf xn_beginRenameFolder:f];
  }];
  [self xn_addItem:@"New Subfolder" to:menu block:^{
    XNFolder* f = weakFolder;
    if (f) [weakSelf createFolderWithTabs:@[] parent:f];
  }];
  [menu addItem:NSMenuItem.separatorItem];
  [self xn_addItem:@"Delete Folder" to:menu block:^{
    XNFolder* f = weakFolder;
    if (f) [weakSelf deleteFolder:f];
  }];
  return menu;
}

// Starts editing |folder|'s name in its row (scrolls it into view).
- (void)xn_beginRenameFolder:(XNFolder*)folder {
  if (_renamingFolder && _renamingFolder != folder) {
    [[_list visibleRowForFolder:_renamingFolder] endRenameCommitting:YES];
  }
  [self xn_flushModelChanges];
  [self layoutSubtreeIfNeeded];
  NSInteger r = [_list rowForFolder:folder];
  if (r < 0) return;
  [_list.table scrollRowToVisible:r];
  [self layoutSubtreeIfNeeded];
  NSView* v = [_list.table viewAtColumn:0 row:r makeIfNecessary:YES];
  if (![v isKindOfClass:XNSidebarFolderRow.class]) return;
  _renamingFolder = folder;
  [(XNSidebarFolderRow*)v beginRename];
}

- (XNFolder*)createFolderWithTabs:(NSArray<XNTab*>*)tabs parent:(XNFolder*)parent {
  XNSpace* space = _model.store.space;
  if (space.pinnedCollapsed) {
    [_model setPinnedCollapsed:NO forSpace:space];
    [(XNSpaceHeaderView*)_spaceHeader setChevronExpanded:YES];
  }
  for (XNFolder* a = parent; a; a = [space parentOfFolder:a]) {
    if (a.collapsed) [_model setFolder:a collapsed:NO];
  }
  XNFolder* folder = [_model createFolderNamed:@"New Folder" parent:parent];
  if (!folder) return nil;
  if (tabs.count) [_model moveTabs:tabs toFolder:folder beforeTab:nil];
  [_selection removeAllObjects];
  [self xn_flushModelChanges];
  [self xn_applySelectionToRows];
  [self xn_beginRenameFolder:folder];
  return folder;
}

// Removes the folder, not what is in it: its tabs and subfolders move up
// into its parent (the pinned list at the top level). Asks first when it
// holds anything.
- (void)deleteFolder:(XNFolder*)folder {
  XNSpace* space = _model.store.space;
  if (![space.folders containsObject:folder]) return;
  const NSUInteger tabs = [space allTabsInFolder:folder].count;
  const NSUInteger subs = [space folderCountInFolder:folder];
  __weak XNSidebarView* weakSelf = self;
  void (^doDelete)(void) = ^{
    XNSidebarView* me = weakSelf;
    if (!me || ![me.model.store.space.folders containsObject:folder]) return;
    if (me->_renamingFolder == folder) {
      [[me->_list visibleRowForFolder:folder] endRenameCommitting:NO];
    }
    [me.model deleteFolder:folder];
    [me xn_flushModelChanges];
    [me xn_pruneSelection];
  };
  if (!tabs && !subs) {
    doDelete();
    return;
  }
  if (_folderDeleteConfirmation) {
    if (_folderDeleteConfirmation(folder)) doDelete();
    return;
  }
  XNFolder* parent = [space parentOfFolder:folder];
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Delete the folder “%@”?", folder.name];
  NSMutableArray* parts = [NSMutableArray array];
  if (tabs) [parts addObject:[NSString stringWithFormat:@"%lu tab%@", (unsigned long)tabs, tabs == 1 ? @"" : @"s"]];
  if (subs) [parts addObject:[NSString stringWithFormat:@"%lu folder%@", (unsigned long)subs, subs == 1 ? @"" : @"s"]];
  alert.informativeText = [NSString
      stringWithFormat:@"Its %@ move up into %@. Nothing is closed.",
                       [parts componentsJoinedByString:@" and "],
                       parent ? [NSString stringWithFormat:@"“%@”", parent.name] : @"the pinned tabs"];
  alert.alertStyle = NSAlertStyleWarning;
  NSButton* del = [alert addButtonWithTitle:@"Delete Folder"];
  del.hasDestructiveAction = YES;
  del.keyEquivalent = @"";
  NSButton* cancel = [alert addButtonWithTitle:@"Cancel"];
  cancel.keyEquivalent = @"\r";
  if (!self.window) return;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse response) {
                  if (response == NSAlertFirstButtonReturn) doDelete();
                }];
  del.keyEquivalent = @"";
  cancel.keyEquivalent = @"\r";
}

#pragma mark Selection

- (NSArray<XNTab*>*)xn_effectiveSelection {
  if (_selection.count) {
    NSArray<XNTab*>* visual = [_list orderedTabs];
    return [_selection sortedArrayUsingComparator:^NSComparisonResult(XNTab* a, XNTab* b) {
      NSUInteger ia = [visual indexOfObjectIdenticalTo:a], ib = [visual indexOfObjectIdenticalTo:b];
      return ia < ib ? NSOrderedAscending : (ia > ib ? NSOrderedDescending : NSOrderedSame);
    }];
  }
  XNTab* active = _model.store.selectedFavorite ? nil : _model.store.activeTab;
  return active && [[_list orderedTabs] containsObject:active] ? @[ active ] : @[];
}

- (NSArray<XNTab*>*)selectedTabs {
  return [self xn_effectiveSelection];
}

- (XNTab*)selectionAnchor {
  NSArray<XNTab*>* visual = [_list orderedTabs];
  if (_selAnchor && [visual containsObject:_selAnchor]) return _selAnchor;
  XNTab* active = _model.store.selectedFavorite ? nil : _model.store.activeTab;
  return active && [visual containsObject:active] ? active : nil;
}

- (BOOL)xn_isTabMultiSelected:(XNTab*)tab {
  return _selection.count > 1 && [_selection containsObject:tab];
}

- (void)xn_resetSelectionTo:(XNTab*)tab {
  [_selection removeAllObjects];
  _selAnchor = tab;
  [self xn_applySelectionToRows];
}

- (void)xn_applySelectionToRows {
  for (XNSidebarTabRow* row in [_list visibleTabRows]) {
    row.multiSelected = [self xn_isTabMultiSelected:row.tab];
  }
}

// Drops tabs that are no longer rows (closed, moved, folder collapsed).
- (void)xn_pruneSelection {
  if (!_selection.count) return;
  NSArray<XNTab*>* visual = [_list orderedTabs];
  NSMutableArray* keep = [NSMutableArray array];
  for (XNTab* t in _selection) {
    if ([visual containsObject:t]) [keep addObject:t];
  }
  if (keep.count != _selection.count) [_selection setArray:keep];
  if (_selection.count < 2) [_selection removeAllObjects];
  [self xn_applySelectionToRows];
}

- (void)clearTabSelection {
  [_selection removeAllObjects];
  [self xn_applySelectionToRows];
}

- (void)clickTab:(XNTab*)tab modifiers:(NSEventModifierFlags)flags {
  const BOOL cmd = (flags & NSEventModifierFlagCommand) != 0;
  const BOOL shift = (flags & NSEventModifierFlagShift) != 0;
  NSArray<XNTab*>* visual = [_list orderedTabs];
  const NSUInteger ti = [visual indexOfObjectIdenticalTo:tab];
  if (ti == NSNotFound) return;
  if (!_selection) _selection = [NSMutableArray array];
  if (!cmd && !shift) {
    [self xn_resetSelectionTo:tab];
    NSUInteger idx = [_model.store.space.tabs indexOfObjectIdenticalTo:tab];
    if (idx != NSNotFound) [_model selectTabAtIndex:(NSInteger)idx];
    return;
  }
  NSMutableArray<XNTab*>* base = [[self xn_effectiveSelection] mutableCopy];
  XNTab* anchor = [self selectionAnchor] ?: tab;
  if (shift) {
    const NSUInteger ai = [visual indexOfObjectIdenticalTo:anchor];
    const NSUInteger lo = MIN(ai, ti), hi = MAX(ai, ti);
    NSMutableArray<XNTab*>* range = [NSMutableArray array];
    for (NSUInteger i = lo; i <= hi; ++i) [range addObject:visual[i]];
    if (cmd) {
      for (XNTab* t in range) {
        if (![base containsObject:t]) [base addObject:t];
      }
    } else {
      base = range;
    }
    _selAnchor = anchor;
  } else {
    if ([base containsObject:tab]) {
      [base removeObjectIdenticalTo:tab];
    } else {
      [base addObject:tab];
    }
    _selAnchor = tab;
  }
  [_selection setArray:base];
  [self xn_applySelectionToRows];
}

- (BOOL)closeSelectedTabs {
  if (_selection.count < 2) return NO;
  NSArray<XNTab*>* tabs = [self xn_effectiveSelection];
  if (tabs.count < 2) return NO;
  [self xn_closeTabs:tabs];
  [self xn_applySelectionToRows];
  return YES;
}

- (BOOL)spaceSwitcherCollapsed {
  return _switcher.collapsed;
}

- (NSMenu*)settingsMenu {
  // The app menu (formerly the toolbar's "⋯"). Items are nil-targeted and
  // dispatch through the responder chain.
  NSMenu* menu = XNCreateAppMenu();
  // Nil-targeted items resolve against the *key* window's responder chain,
  // which may not be this window (e.g. it isn't key yet). Target this
  // window's controller explicitly for every command it handles.
  [self xn_retargetMenu:menu to:[self xn_commandTarget]];
  return menu;
}

// The window's Xenon controller: its windowController standalone; attached to
// a Chromium window the controller is in the responder chain instead.
- (id)xn_commandTarget {
  Class cls = NSClassFromString(@"XNBrowserWindowController");
  id wc = self.window.windowController;
  if ([wc isKindOfClass:cls]) {
    return wc;
  }
  for (NSResponder* r = self.window.nextResponder; r; r = r.nextResponder) {
    if ([r isKindOfClass:cls]) {
      return r;
    }
  }
  return wc;
}

- (void)xn_retargetMenu:(NSMenu*)menu to:(id)controller {
  if (!controller) {
    return;
  }
  for (NSMenuItem* item in menu.itemArray) {
    if (item.submenu) {
      [self xn_retargetMenu:item.submenu to:controller];
    } else if (!item.target && item.action &&
               [controller respondsToSelector:item.action]) {
      item.target = controller;
    }
  }
}

// Right-click on the space header or on empty sidebar background (rows with
// their own menus keep them). The space list, Move Left / Right and New Space
// are not here: the footer's space strip switches, drags to reorder and has
// the "+" button, and Settings > Appearance lists, reorders and adds Spaces.
- (NSMenu*)spaceMenu {
  if (_model.privateWindow) {
    return nil;
  }
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Space"];
  menu.autoenablesItems = NO;
  NSMenuItem* edit = [[NSMenuItem alloc] initWithTitle:@"Edit Space…"
                                                action:@selector(customizeSpace:)
                                         keyEquivalent:@""];
  edit.target = self;
  [menu addItem:edit];
  [menu addItem:NSMenuItem.separatorItem];
  NSMenuItem* folder = [[NSMenuItem alloc] initWithTitle:@"New Folder"
                                                  action:@selector(newFolder:)
                                           keyEquivalent:@""];
  folder.target = self;
  [menu addItem:folder];
  [menu addItem:NSMenuItem.separatorItem];
  NSMenuItem* manage = [[NSMenuItem alloc] initWithTitle:@"Manage Spaces…"
                                                  action:@selector(manageSpaces:)
                                           keyEquivalent:@""];
  manage.target = self;
  [menu addItem:manage];
  [menu addItem:NSMenuItem.separatorItem];
  NSMenuItem* del = [[NSMenuItem alloc] initWithTitle:@"Delete Space"
                                               action:@selector(deleteSpace:)
                                        keyEquivalent:@""];
  del.target = self;
  del.enabled = [_model canDeleteSpace:_model.store.space];
  [menu addItem:del];
  return menu;
}

// Empty sidebar background: the space menu.
- (NSMenu*)menuForEvent:(NSEvent*)event {
  return [self spaceMenu];
}

- (void)newFolder:(id)sender {
  [self createFolderWithTabs:@[] parent:nil];
}

- (void)manageSpaces:(id)sender {
  if (_onManageSpaces) {
    _onManageSpaces();
  }
}

- (BOOL)xn_hasClosableTabsBelowIndex:(NSInteger)index {
  NSArray<XNTab*>* tabs = _model.store.space.tabs;
  for (NSInteger i = index + 1; i < (NSInteger)tabs.count; ++i) {
    if (!tabs[i].pinned) {
      return YES;
    }
  }
  return NO;
}

// Closes every unpinned tab after |index| (last first, so indexes hold).
- (void)xn_closeTabsBelowIndex:(NSInteger)index {
  for (NSInteger i = (NSInteger)_model.store.space.tabs.count - 1; i > index; --i) {
    if (i < (NSInteger)_model.store.space.tabs.count && !_model.store.space.tabs[i].pinned) {
      [_model closeTabAtIndex:i];
    }
  }
}

- (void)moveSpaceLeft:(id)sender {
  [self xn_moveCurrentSpaceBy:-1];
}

- (void)moveSpaceRight:(id)sender {
  [self xn_moveCurrentSpaceBy:1];
}

- (void)xn_moveCurrentSpaceBy:(NSInteger)delta {
  XNSpace* space = _model.store.space;
  if (![_model canMoveSpace:space by:delta]) {
    return;
  }
  [_model moveSpace:space toIndex:_model.spaceList.currentSpaceIndex + delta];
}

- (void)deleteSpace:(id)sender {
  if (_onDeleteSpace) {
    _onDeleteSpace();
  }
}

- (void)spaceMenuItemChosen:(NSMenuItem*)item {
  [_model selectSpaceAtIndex:item.tag];
}

- (void)customizeSpace:(id)sender {
  if (_onCustomizeSpace) {
    _onCustomizeSpace();
  }
}

- (void)newSpace:(id)sender {
  if (_onNewSpace) {
    _onNewSpace();
    return;
  }
  [_model addSpaceNamed:[NSString stringWithFormat:@"Space %lu",
                                                   _model.spaceList.spaces.count + 1]];
}

#pragma mark Keyboard navigation

- (NSView*)keyboardTarget {
  return _list.table;
}

- (XNTab*)keyboardFocusedTab {
  return _kbActive && [_kbFocus isKindOfClass:XNTab.class] ? _kbFocus : nil;
}

- (XNFolder*)keyboardFocusedFolder {
  return _kbActive && [_kbFocus isKindOfClass:XNFolder.class] ? _kbFocus : nil;
}

- (void)focusKeyboardOnFolder:(XNFolder*)folder {
  [self focusKeyboard];
  [self xn_moveKeyFocusTo:folder];
}

- (BOOL)showsKeyboardFocusRingForFolder:(XNFolder*)folder {
  return [_list visibleRowForFolder:folder].keyFocused;
}

- (BOOL)showsKeyboardFocusRingForTab:(XNTab*)tab {
  if (tab.isFavorite) {
    return [_tiles objectForKey:tab].keyFocused;
  }
  return [_list visibleRowForTab:tab].keyFocused;
}

// Focusable items in order: favorites, then the visible rows (folders and
// pinned tabs, then unpinned; a collapsed pinned section is not in the list).
// XNTab or XNFolder.
- (NSArray*)xn_keyboardTabs {
  NSMutableArray* tabs = [NSMutableArray arrayWithArray:_model.store.favorites];
  for (NSInteger row = 0; row < _list.table.numberOfRows; ++row) {
    if (id item = [_list itemAtRow:row]) [tabs addObject:item];
  }
  return tabs;
}

// 0 favorites, 1 pinned (folders too), 2 tabs.
- (NSInteger)xn_sectionOfTab:(id)item {
  if ([item isKindOfClass:XNFolder.class]) return 1;
  XNTab* tab = item;
  return tab.isFavorite ? 0 : (tab.pinned ? 1 : 2);
}

- (void)focusKeyboard {
  if (!self.window || self.hidden) {
    return;
  }
  _kbRequested = YES;
  [self.window makeFirstResponder:_list.table];
  _kbRequested = NO;
}

- (BOOL)xn_mayTakeKeyboardFocus {
  NSEvent* e = NSApp.currentEvent;
  return _kbRequested || (e.type == NSEventTypeKeyDown && e.keyCode == 48);
}

- (void)xn_keyboardFocusChanged:(BOOL)focused {
  _kbActive = focused;
  if (focused) {
    XNTab* start = _model.store.selectedFavorite ?: _model.store.activeTab;
    NSArray* tabs = [self xn_keyboardTabs];
    _kbFocus = [tabs containsObject:start] ? start : tabs.firstObject;
  }
  [self xn_syncKeyFocus];
}

- (void)xn_applyKeyFocusToRow:(XNSidebarTabRow*)row {
  row.keyFocused = _kbActive && row.tab && row.tab == _kbFocus;
}

// Puts the ring on the focused tab's row / tile (and nowhere else); repairs
// the focus when its tab went away.
- (void)xn_syncKeyFocus {
  if (_kbActive) {
    NSArray* tabs = [self xn_keyboardTabs];
    if (![tabs containsObject:_kbFocus]) {
      XNTab* active = _model.store.selectedFavorite ?: _model.store.activeTab;
      _kbFocus = [tabs containsObject:active] ? active : tabs.firstObject;
    }
  }
  for (XNTab* key in [[_tiles keyEnumerator] allObjects]) {
    [_tiles objectForKey:key].keyFocused = _kbActive && key == _kbFocus;
  }
  for (XNSidebarTabRow* row in [_list visibleTabRows]) {
    [self xn_applyKeyFocusToRow:row];
  }
  for (XNSidebarFolderRow* row in [_list visibleFolderRows]) {
    [self xn_applyKeyFocusToFolderRow:row];
  }
}

- (void)xn_moveKeyFocusTo:(id)item {
  if (!item) {
    return;
  }
  _kbFocus = item;
  NSInteger row = 0;
  if ([item isKindOfClass:XNFolder.class]) {
    row = [_list rowForFolder:item];
  } else {
    XNTab* tab = item;
    row = tab.isFavorite ? -1 : [_list rowForTab:tab];
  }
  if (row >= 0) {
    [_list.table scrollRowToVisible:row];
  }
  [self xn_syncKeyFocus];
}

- (void)xn_activateKeyFocus {
  if ([_kbFocus isKindOfClass:XNFolder.class]) {
    [self xn_toggleFolder:_kbFocus];
    return;
  }
  XNTab* tab = _kbFocus;
  if (!tab) {
    return;
  }
  if (tab.isFavorite) {
    [_model selectFavorite:tab];
    return;
  }
  NSUInteger index = [_model.store.space.tabs indexOfObjectIdenticalTo:tab];
  if (index != NSNotFound) {
    [_model selectTabAtIndex:(NSInteger)index];
  }
}

- (BOOL)closeKeyboardFocusedTab {
  XNTab* tab = _kbActive && [_kbFocus isKindOfClass:XNTab.class] ? _kbFocus : nil;
  if (!tab || tab.isFavorite) {
    return NO;
  }
  NSUInteger index = [_model.store.space.tabs indexOfObjectIdenticalTo:tab];
  if (index == NSNotFound) {
    return NO;
  }
  // The ring moves to the next row (else the previous one) first.
  NSArray* tabs = [self xn_keyboardTabs];
  NSUInteger at = [tabs indexOfObjectIdenticalTo:tab];
  id next = at + 1 < tabs.count ? tabs[at + 1] : (at > 0 ? tabs[at - 1] : nil);
  [_model closeTabAtIndex:(NSInteger)index];
  if (self.flushModelChanges) {
    self.flushModelChanges();
  }
  // Closing the active tab may hand the first responder to the page.
  if (self.window.firstResponder != _list.table) {
    [self focusKeyboard];
  }
  [self xn_moveKeyFocusTo:next];
  return YES;
}

- (BOOL)xn_handleKeyDown:(NSEvent*)event {
  const NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask &
                                    (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                     NSEventModifierFlagOption | NSEventModifierFlagShift);
  const BOOL shift = mods == NSEventModifierFlagShift;
  NSArray* tabs = [self xn_keyboardTabs];
  NSUInteger at = _kbFocus ? [tabs indexOfObjectIdenticalTo:_kbFocus] : NSNotFound;
  switch (event.keyCode) {
    case 124:    // Right: open the focused folder.
    case 123: {  // Left: close it (else jump to the folder that holds the row).
      if (mods) return NO;
      XNSpace* space = _model.store.space;
      if ([_kbFocus isKindOfClass:XNFolder.class]) {
        XNFolder* f = _kbFocus;
        if (event.keyCode == 124 && f.collapsed) {
          [self xn_toggleFolder:f];
          return YES;
        }
        if (event.keyCode == 123 && !f.collapsed) {
          [self xn_toggleFolder:f];
          return YES;
        }
        if (event.keyCode == 123) {
          if (XNFolder* up = [space parentOfFolder:f]) [self xn_moveKeyFocusTo:up];
        }
        return YES;
      }
      if (event.keyCode == 123 && [_kbFocus isKindOfClass:XNTab.class]) {
        XNTab* t = _kbFocus;
        if (XNFolder* up = t.pinned ? [space folderWithID:t.folderID] : nil) {
          [self xn_moveKeyFocusTo:up];
          return YES;
        }
      }
      return NO;
    }
    case 126:  // Up.
    case 125: {  // Down.
      if (mods) return NO;
      if (!tabs.count) return YES;
      NSInteger delta = event.keyCode == 126 ? -1 : 1;
      NSInteger to = at == NSNotFound ? 0 : (NSInteger)at + delta;
      to = MAX(0, MIN(to, (NSInteger)tabs.count - 1));
      [self xn_moveKeyFocusTo:tabs[to]];
      return YES;
    }
    case 36:
    case 76:  // Return / Enter.
      if (mods) return NO;
      [self xn_activateKeyFocus];
      return YES;
    case 51:
    case 117:  // Delete / forward delete.
      if (mods) return NO;
      if ([_kbFocus isKindOfClass:XNFolder.class]) {
        [self deleteFolder:_kbFocus];
      } else if (![self closeSelectedTabs]) {
        [self closeKeyboardFocusedTab];
      }
      return YES;
    case 53:  // Esc: clear a multi-tab selection, else give the focus back.
      if (mods) return NO;
      if (_selection.count) {
        [self clearTabSelection];
        return YES;
      }
      [self.window makeFirstResponder:nil];
      return YES;
    case 48: {  // Tab / Shift-Tab: next / previous section.
      if (mods && !shift) return NO;
      NSInteger section = at == NSNotFound ? -1 : [self xn_sectionOfTab:tabs[at]];
      NSInteger step = shift ? -1 : 1;
      for (NSInteger s = section + step; s >= 0 && s <= 2; s += step) {
        for (id t in tabs) {
          if ([self xn_sectionOfTab:t] == s) {
            // Backwards: the section's first row, like forwards.
            [self xn_moveKeyFocusTo:t];
            return YES;
          }
        }
      }
      // No section left that way: leave the sidebar.
      if (shift) {
        [self.window selectPreviousKeyView:nil];
      } else {
        [self.window selectNextKeyView:nil];
      }
      return YES;
    }
    default:
      return NO;
  }
}

- (void)xn_runBlock:(NSMenuItem*)item {
  void (^block)(void) = item.representedObject;
  if (block) {
    block();
  }
}

@end
