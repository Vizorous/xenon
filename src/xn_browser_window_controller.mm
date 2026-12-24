// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"

#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <iterator>
#include <vector>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_find_bar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_link_peek_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_mock_page_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tab_switcher.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {

// Both anchored prompts sit above the sidebar. Each computes its own offset
// from the page or toolbar and can be dismissed independently.
struct PopupAnchor {
  NSLayoutConstraint* leading;
  NSLayoutConstraint* top;

  void attach(NSView* popup, NSView* root, NSView* sidebar) {
    [root addSubview:popup positioned:NSWindowAbove relativeTo:sidebar];
    leading = [popup.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:300];
    top = [popup.topAnchor constraintEqualToAnchor:root.topAnchor constant:48];
    XNActivate(@[ top, leading ]);
  }

  void move(CGFloat x, CGFloat y) {
    XNSetConstantIfChanged(leading, x);
    XNSetConstantIfChanged(top, y);
  }
};

// One tab-modal card over its page: the scrim covers the page's rect.
struct PageModal {
  XNPermissionPromptView* view;
  XNPermissionScrimView* scrim;
  PopupAnchor anchor;
  NSLayoutConstraint* scrimLeading;
  NSLayoutConstraint* scrimTop;
  NSLayoutConstraint* scrimWidth;
  NSLayoutConstraint* scrimHeight;
};

void FadeIn(NSView* view) {
  view.alphaValue = 0;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.15;
    view.animator.alphaValue = 1;
  }];
}

// 8pt from the window edge to the sidebar and web contents, and 8pt between
// them. Corner radius is the window's (read at runtime) minus the inset, so
// the corners are concentric with the window's.
constexpr CGFloat kInset = 8;  // == kXNChromeInset.
constexpr CGFloat kFindBarMargin = 14;  // Find bar to the page's right edge.
constexpr CGFloat kMinChromeRadius = 4;
constexpr CGFloat kHotZoneWidth = 8;
// The sidebar's resize handle: the gap to the page plus this much of the
// sidebar.
constexpr CGFloat kResizeHandleOverlap = 2;
constexpr NSTimeInterval kSidebarToggleDuration = 0.25;
constexpr NSTimeInterval kSidebarPeekDuration = 0.25;
constexpr CGFloat kFloatingToggleSize = 24;
// Browser fullscreen: the strip slides in when the pointer is this close to
// the top edge, and stays while it is over the strip (plus this slack).
constexpr CGFloat kTopHotZoneHeight = 4;
constexpr CGFloat kRevealSlack = 10;
// A peeked sidebar stays open while the pointer is within this distance to
// the right of its edge or to the left of the window's edge. The left slack
// also opens a peek: when the window's left edge borders another display, a
// fast move crosses it without ever landing in the hot strip.
constexpr CGFloat kPeekKeepOpenMargin = 100;
constexpr NSTimeInterval kRevealDuration = 0.22;
constexpr NSTimeInterval kConcealDuration = 0.18;
constexpr NSTimeInterval kConcealDelay = 0.3;
// Carbon: the undocumented menu bar reveal event (fraction in 'rvlf'), as in
// chrome/browser/ui/cocoa/fullscreen/fullscreen_menubar_tracker.mm.
constexpr UInt32 kMenuBarRevealEventKind = 2004;

// Measured at runtime (`-[NSWindow _cornerRadius]`, also on NSThemeFrame)
// for this style (titled, full-size content, no toolbar): 16pt on macOS
// 26/27, matching a snapshot of the window's alpha mask. 16 is the fallback.
constexpr CGFloat kFallbackWindowCornerRadius = 16;

}  // namespace

const CGFloat kXNChromeInset = kInset;

// Layer corners of the bottom edge. XNBoxView is flipped and AppKit flips
// its layer's geometry too, so maxY is the bottom edge.
static const CACornerMask kXNBottomCorners =
    kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;

// The background behind an open peek: scale, opacity, blur, black dim.
static const CGFloat kXNPeekContraction = 0.98;
static const CGFloat kXNPeekBackgroundAlpha = 0.6;
static const CGFloat kXNPeekBlurRadius = 1.5;
static const CGFloat kXNPeekDimAlpha = 0.15;

// Black over the (contracted) top bar + page shape while a peek is open.
// Never takes a click.
@interface XNPeekDimView : XNFlippedView
- (void)setShape:(NSRect)rect radius:(CGFloat)radius;
@end

@implementation XNPeekDimView {
  CAShapeLayer* _shape;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _shape = [CAShapeLayer layer];
    _shape.fillColor = [NSColor colorWithWhite:0 alpha:kXNPeekDimAlpha].CGColor;
    [self.layer addSublayer:_shape];
    self.alphaValue = 0;
  }
  return self;
}
- (void)setShape:(NSRect)rect radius:(CGFloat)radius {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _shape.frame = self.layer.bounds;
  // Layer coordinates are the (flipped) view coordinates.
  const CGFloat r = std::min<CGFloat>(radius, std::min(NSWidth(rect), NSHeight(rect)) / 2);
  CGPathRef path =
      NSIsEmptyRect(rect) ? nullptr
                          : CGPathCreateWithRoundedRect(NSRectToCGRect(rect), r, r, nullptr);
  _shape.path = path;
  if (path) {
    CGPathRelease(path);
  }
  [CATransaction commit];
}
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
@end

CGFloat XNWindowCornerRadius(NSWindow* window) {
  SEL sel = NSSelectorFromString(@"_cornerRadius");
  if ([window respondsToSelector:sel]) {
    NSMethodSignature* sig = [window methodSignatureForSelector:sel];
    if (sig && strcmp(sig.methodReturnType, @encode(double)) == 0) {
      NSInvocation* inv = [NSInvocation invocationWithMethodSignature:sig];
      inv.selector = sel;
      [inv invokeWithTarget:window];
      double r = 0;
      [inv getReturnValue:&r];
      if (r > 0 && r < 64) {
        return r;
      }
    }
  }
  return kFallbackWindowCornerRadius;
}

// Soft drop shadow drawn only outside a rounded rect, so it never greys the
// glass it sits under. A sibling below the sidebar: a shadow on the
// sidebar's own layer would force the glass into an offscreen group.
@interface XNSidebarShadowView : NSView
@property(nonatomic) CGFloat cornerRadius;
@end

@implementation XNSidebarShadowView {
  CALayer* _shadow;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.masksToBounds = NO;
    _shadow = [CALayer layer];
    [self.layer addSublayer:_shadow];
  }
  return self;
}
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
- (void)setCornerRadius:(CGFloat)cornerRadius {
  _cornerRadius = cornerRadius;
  self.needsLayout = YES;
}
- (void)layout {
  [super layout];
  XNLayoutOuterShadow(_shadow, self.bounds, 60, _cornerRadius, 18, CGSizeMake(4, 0),
                      [NSColor colorWithWhite:0 alpha:0.28]);
}
@end

// Invisible full-height strip at the window's left edge. Tracking area only;
// never takes clicks.
@interface XNPeekHotZoneView : NSView
@property(nonatomic, copy) void (^onEnter)(void);
@end

@implementation XNPeekHotZoneView {
  NSTrackingArea* _area;
}
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_area) {
    [self removeTrackingArea:_area];
  }
  _area = [[NSTrackingArea alloc]
      initWithRect:NSZeroRect
           options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved |
                   NSTrackingActiveAlways | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_area];
}
- (void)mouseEntered:(NSEvent*)event {
  if (_onEnter) _onEnter();
}
- (void)mouseMoved:(NSEvent*)event {
  if (_onEnter) _onEnter();
}
@end

// The strip over the visible (docked or peeking) sidebar's trailing edge and
// the gap to the page: dragging it resizes the sidebar (XNShellState, so every window follows),
// saved once at mouse up. A double-click restores the default width.
@interface XNSidebarResizeHandle : NSView
@property(nonatomic, readonly) BOOL dragging;
@end

@implementation XNSidebarResizeHandle {
  CGFloat _startX;
  NSInteger _startWidth;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilitySplitterRole;
    self.accessibilityLabel = @"Resize Sidebar";
  }
  return self;
}
- (BOOL)mouseDownCanMoveWindow {
  return NO;
}
- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}
- (void)resetCursorRects {
  [self addCursorRect:self.bounds cursor:NSCursor.columnResizeCursor];
}
- (void)mouseDown:(NSEvent*)event {
  if (event.clickCount == 2) {
    _dragging = NO;
    XNShellState.sidebarWidth = static_cast<NSInteger>(kXNSidebarWidth);
    return;
  }
  _dragging = YES;
  _startX = event.locationInWindow.x;
  _startWidth = XNShellState.sidebarWidth;
}
// Always from the press, never from the last step: a drag passes through the
// snap and comes out under the pointer.
- (void)mouseDragged:(NSEvent*)event {
  if (!_dragging) {
    return;
  }
  const NSInteger width =
      [XNShellState snappedSidebarWidth:_startWidth + event.locationInWindow.x - _startX];
  if (width == static_cast<NSInteger>(kXNSidebarWidth) && XNShellState.sidebarWidth != width) {
    [NSHapticFeedbackManager.defaultPerformer
        performFeedbackPattern:NSHapticFeedbackPatternAlignment
               performanceTime:NSHapticFeedbackPerformanceTimeDefault];
  }
  [XNShellState previewSidebarWidth:width];
}
- (void)mouseUp:(NSEvent*)event {
  if (_dragging && XNShellState.sidebarWidth != _startWidth) {
    [XNShellState saveSidebarWidth];
  }
  _dragging = NO;
}
@end

// A box that never takes a click itself (only its subviews can): the web
// contents frame, so clicks reach the page underneath.
@interface XNPassthroughBoxView : XNBoxView
@end

@implementation XNPassthroughBoxView
- (NSView*)hitTest:(NSPoint)point {
  NSView* hit = [super hitTest:point];
  return hit == self ? nil : hit;
}
@end

// Attached mode: root of every Xenon view, added to the window's frame view
// above Chromium's contentView. Transparent to clicks itself, so anything not
// covered by a Xenon view falls through to Chromium.
@interface XNChromeHostView : XNFlippedView
@property(nonatomic, copy, nullable) void (^onLayout)(void);
// Pins the host to the frame view's actual bounds (see below).
- (void)syncToSuperview;
@end

@implementation XNChromeHostView {
  NSLayoutConstraint* _width;
  NSLayoutConstraint* _height;
}
// Always exactly the frame view's real bounds, by explicit constants. Pinned
// by autoresizing (or edge constraints) it followed the frame view's size in
// the window's layout engine, which AppKit leaves at the pre-fullscreen
// window size ("NSWindow-current-width", priority 500) in fullscreen: Xenon
// stayed at the old width while the window was the screen's.
- (void)viewDidMoveToSuperview {
  [super viewDidMoveToSuperview];
  NSView* superview = self.superview;
  if (!superview || _width) {
    return;
  }
  self.translatesAutoresizingMaskIntoConstraints = NO;
  _width = [self.widthAnchor constraintEqualToConstant:NSWidth(superview.bounds)];
  _height = [self.heightAnchor constraintEqualToConstant:NSHeight(superview.bounds)];
  XNActivate(@[
    _width, _height,
    [self.leadingAnchor constraintEqualToAnchor:superview.leadingAnchor],
    [self.topAnchor constraintEqualToAnchor:superview.topAnchor],
  ]);
}
- (void)syncToSuperview {
  NSView* superview = self.superview;
  if (!superview || !_width) {
    return;
  }
  const NSSize size = superview.bounds.size;
  if (_width.constant != size.width || _height.constant != size.height) {
    _width.constant = size.width;
    _height.constant = size.height;
  }
  if (!NSEqualSizes(self.frame.size, size)) {
    self.needsLayout = YES;
    [superview layoutSubtreeIfNeeded];
  }
}
- (void)resizeWithOldSuperviewSize:(NSSize)oldSize {
  [self syncToSuperview];
}
- (NSView*)hitTest:(NSPoint)point {
  NSView* hit = [super hitTest:point];
  return hit == self ? nil : hit;
}
- (void)layout {
  [super layout];
  NSView* superview = self.superview;
  if (superview && _width &&
      (_width.constant != NSWidth(superview.bounds) ||
       _height.constant != NSHeight(superview.bounds))) {
    _width.constant = NSWidth(superview.bounds);
    _height.constant = NSHeight(superview.bounds);
  }
  if (_onLayout) {
    _onLayout();
  }
}
@end

// Attached mode: the window backdrop with a rounded hole over the web
// contents. Above Chromium's contentView it hides whatever Chromium draws
// around the page (its own tab strip / toolbar, which are hidden anyway);
// inside the hole the page shows through and gets the clicks. A click on
// the backdrop itself drags the window (Chromium's window is not movable by
// its background).
@interface XNBackdropView : XNFlippedView
@property(nonatomic) NSRect holeRect;
// Radius of the hole's bottom corners; its top corners are square (the
// toolbar strip sits flush on top of the page).
@property(nonatomic) CGFloat holeRadius;
// How much of the backdrop still covers the hole (0: the page shows through,
// 1: closed). A Space slide between a page and an empty state blends it.
@property(nonatomic) CGFloat holeFill;
// |holeFill| eased over |duration| seconds (0: at once).
- (void)setHoleFill:(CGFloat)fill duration:(NSTimeInterval)duration;
// |holeRect| and |holeRadius|, the hole's shape eased over |duration|.
- (void)setHoleRect:(NSRect)rect radius:(CGFloat)radius duration:(NSTimeInterval)duration;
@end

@implementation XNBackdropView {
  CALayer* _mask;
  CAShapeLayer* _outside;  // Everything but the hole, opaque.
  CAShapeLayer* _fill;     // The hole, at |holeFill|.
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _mask = [CALayer layer];
    _outside = [CAShapeLayer layer];
    _outside.fillRule = kCAFillRuleEvenOdd;
    _fill = [CAShapeLayer layer];
    _fill.opacity = 0;
    [_mask addSublayer:_outside];
    [_mask addSublayer:_fill];
    self.layer.mask = _mask;
  }
  return self;
}
- (void)setHoleFill:(CGFloat)fill {
  fill = std::clamp(fill, (CGFloat)0, (CGFloat)1);
  if (fill == _holeFill) {
    return;
  }
  _holeFill = fill;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _fill.opacity = fill;
  [CATransaction commit];
}
- (void)setHoleFill:(CGFloat)fill duration:(NSTimeInterval)duration {
  const float from = _fill.presentationLayer ? _fill.presentationLayer.opacity : _fill.opacity;
  self.holeFill = fill;
  if (duration <= 0 || from == _fill.opacity) {
    return;
  }
  CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"opacity"];
  a.fromValue = @(from);
  a.toValue = @(_fill.opacity);
  a.duration = duration;
  a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  [_fill addAnimation:a forKey:@"xnHoleFill"];
}
- (void)setHoleRect:(NSRect)rect {
  _holeRect = rect;
  self.needsLayout = YES;
}
- (void)setHoleRect:(NSRect)rect radius:(CGFloat)radius duration:(NSTimeInterval)duration {
  if (NSEqualRects(rect, _holeRect) && radius == _holeRadius) {
    return;
  }
  CAShapeLayer* outsideNow = (CAShapeLayer*)_outside.presentationLayer ?: _outside;
  CAShapeLayer* fillNow = (CAShapeLayer*)_fill.presentationLayer ?: _fill;
  CGPathRef fromOutside = CGPathRetain(outsideNow.path);
  CGPathRef fromFill = CGPathRetain(fillNow.path);
  const BOOL wasEmpty = NSIsEmptyRect(_holeRect);
  _holeRect = rect;
  _holeRadius = radius;
  [self layout];  // The new paths, at once.
  if (duration > 0 && !wasEmpty && !NSIsEmptyRect(rect) && fromOutside && fromFill) {
    CAMediaTimingFunction* ease =
        [CAMediaTimingFunction functionWithControlPoints:0.2:0.9:0.3:1];
    for (CAShapeLayer* layer in @[ _outside, _fill ]) {
      CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"path"];
      a.fromValue = (__bridge id)(layer == _outside ? fromOutside : fromFill);
      a.toValue = (__bridge id)layer.path;
      a.duration = duration;
      a.timingFunction = ease;
      [layer addAnimation:a forKey:@"xnHoleShape"];
    }
  }
  CGPathRelease(fromOutside);
  CGPathRelease(fromFill);
}
- (void)setHoleRadius:(CGFloat)radius {
  _holeRadius = radius;
  self.needsLayout = YES;
}
- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _mask.frame = self.layer.bounds;
  _outside.frame = _mask.bounds;
  _fill.frame = _mask.bounds;
  CGMutablePathRef path = CGPathCreateMutable();
  CGMutablePathRef holePath = CGPathCreateMutable();
  CGPathAddRect(path, nullptr, self.layer.bounds);
  if (!NSIsEmptyRect(_holeRect)) {
    // The mask path is in the view's own (flipped, y down) coordinates, like
    // the sublayers of a flipped view. Converting it to y-up moved the hole
    // up by the toolbar strip height (top and bottom insets differ), hiding
    // the bottom of the page under the backdrop.
    const CGRect hole = NSRectToCGRect(_holeRect);
    const CGFloat r = std::min<CGFloat>(
        _holeRadius, std::min(hole.size.width, hole.size.height) / 2);
    // Square top (flush under the strip), rounded bottom.
    const CGFloat x0 = CGRectGetMinX(hole), x1 = CGRectGetMaxX(hole);
    const CGFloat top = CGRectGetMinY(hole), bottom = CGRectGetMaxY(hole);
    CGPathMoveToPoint(path, nullptr, x0, top);
    CGPathAddLineToPoint(path, nullptr, x1, top);
    CGPathAddArcToPoint(path, nullptr, x1, bottom, x1 - r, bottom, r);
    CGPathAddArcToPoint(path, nullptr, x0, bottom, x0, bottom - r, r);
    CGPathCloseSubpath(path);
    CGPathMoveToPoint(holePath, nullptr, x0, top);
    CGPathAddLineToPoint(holePath, nullptr, x1, top);
    CGPathAddArcToPoint(holePath, nullptr, x1, bottom, x1 - r, bottom, r);
    CGPathAddArcToPoint(holePath, nullptr, x0, bottom, x0, bottom - r, r);
    CGPathCloseSubpath(holePath);
  }
  _outside.path = path;
  _fill.path = holePath;
  CGPathRelease(path);
  CGPathRelease(holePath);
  [CATransaction commit];
}
- (NSView*)hitTest:(NSPoint)point {
  NSPoint p = [self convertPoint:point fromView:self.superview];
  if (!NSPointInRect(p, self.bounds) || NSPointInRect(p, _holeRect)) {
    return nil;
  }
  return self;  // The effect / tint subviews never take clicks.
}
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

@implementation XNBrowserWindow
- (void)sendEvent:(NSEvent*)event {
  if (_eventInterceptor && _eventInterceptor(event)) {
    return;
  }
  if (event.type == NSEventTypeScrollWheel && !event.windowNumber) {
    // Synthetic scroll events carry screen coordinates and no window.
    NSPoint p = [self convertPointFromScreen:event.locationInWindow];
    [[self.contentView.superview hitTest:p] scrollWheel:event];
    return;
  }
  [super sendEvent:event];
}
@end

// Topmost subview of Chromium's contentView: it only exists to make
// [contentView hitTest:] answer "not the page" over the visible sidebar (see
// -installPointerShield). Real events never reach it: the window hit-tests
// from the frame view, where the Xenon host is above this. The one exception
// is a point under a toolbar popover (another window): a press there that
// still lands in this window ends here, never in the page.
@interface XNPointerShieldView : NSView
@property(nonatomic, copy) BOOL (^ownsPoint)(NSPoint windowPoint);
@end

@implementation XNPointerShieldView
- (NSView*)hitTest:(NSPoint)point {
  NSPoint inWindow = [self.superview convertPoint:point toView:nil];
  return (_ownsPoint && _ownsPoint(inWindow)) ? self : nil;
}
// Swallowed: NSView would hand them up to Chromium's content view.
- (void)mouseDown:(NSEvent*)event {
}
- (void)mouseUp:(NSEvent*)event {
}
- (void)mouseDragged:(NSEvent*)event {
}
- (void)rightMouseDown:(NSEvent*)event {
}
- (void)rightMouseUp:(NSEvent*)event {
}
- (void)otherMouseDown:(NSEvent*)event {
}
- (void)otherMouseUp:(NSEvent*)event {
}
@end

// The colours of a Space as the chrome shows them, captured by value (the
// Space may be deleted while a transition runs).
@interface XNSpaceVisuals : NSObject
@property(nonatomic, copy) NSArray<NSColor*>* points;
@property(nonatomic, copy) NSString* pattern;
@property(nonatomic) CGFloat opacity;
@property(nonatomic) uint32_t seed;
@property(nonatomic) CGFloat level;
@property(nonatomic) CGFloat blur;
@property(nonatomic) XNSpaceTextStyle textStyle;
@property(nonatomic, strong, nullable) NSColor* loadingColor;
@end
@implementation XNSpaceVisuals
@end

@interface XNBrowserWindowController () <NSWindowDelegate>
- (void)menuBarRevealChanged:(CGFloat)fraction;
@end

// Defined under "Chrome appearance from the background".
static CGFloat XNTextValue(NSArray<NSColor*>* points, XNSpaceTextStyle style);
static NSAppearance* XNForegroundForLuminance(CGFloat luminance);

@implementation XNBrowserWindowController {
  // The view every Xenon view lives in: the window's contentView standalone,
  // an XNChromeHostView above Chromium's contentView when attached.
  NSPopover* _customizePopover;
  XNSpace* _customizeSpace;  // The space the popover edits.
  NSAlert* _deleteSpaceAlert;  // The confirmation sheet while it is up.
  NSAlert* _spaceCreationAlert;     // The New Space sheet while it is up.
  BOOL _shared;  // In a Xenon window host's window, on top of its pages.
  __weak NSWindow* _hostWindow;
  XNBackdropView* _backdropHole;  // Attached only.
  id _eventMonitor;               // Attached only.
  BOOL _sidebarSliding;           // The sidebar slide / fade is running.
  NSUInteger _slideGeneration;
  NSView* _pointerShield;         // Attached only: see -installPointerShield.

  NSMutableArray<id>* _windowObservers;
  NSEdgeInsets _reportedInsets;
  XNBoxView* _web;          // Shadow + rounded frame.
  XNBoxView* _webClip;      // Clips page content to r=12.
  XNLoadingBarView* _loadingBar;  // Inside the strip, along its bottom edge.
  XNMockPageView* _page;
  XNBoxView* _emptyState;   // No shown tab: the space background, no page.
  XNGlassView* _emptyGlass;  // Same glass as the sidebar and the strip.
  BOOL _emptyShown;          // Logical state (the fade may still run).
  NSUInteger _emptyFadeGeneration;
  // Space slide (-blendSpaceFrom:to:progress:): the neighbour Space's top bar
  // controls over the real ones, and the empty state blended by progress when
  // exactly one of the two Spaces shows it.
  // Stand-in strips built ahead for the neighbour Spaces (idle time after a
  // landing), hidden on the glass; a slide's first frame only shows one.
  // Only the current Space's neighbours keep one (each holds its model).
  NSMutableArray<XNToolbarBubbleView*>* _toolbarBlendSpares;
  // A command bar built ahead (idle time), hidden in the chrome: Cmd+T only
  // shows it.
  XNCommandBar* _spareCommandBar;
  NSTimer* _spareCommandBarTimer;
  CGFloat _emptyBlendWeight;  // The empty state's share of the page area.
  // While a peek is open the top bar and the page behind it contract,
  // fade, blur and darken (-setLinkPeekBackground:duration:).
  CGFloat _peekFade;      // Backdrop over the page hole (0.4 open, else 0).
  BOOL _peekContracted;
  NSUInteger _peekBackgroundGeneration;
  NSView* _peekDim;       // Black over the top bar + page shape.
  __weak NSView* _peekPageView;  // Chromium's content view, when contracted.
  NSLayoutConstraint* _sidebarLeading;
  NSLayoutConstraint* _sidebarWidth;
  NSLayoutConstraint* _webLeading;
  NSLayoutConstraint* _floatLeading;
  NSLayoutConstraint* _floatCenterY;
  XNPeekHotZoneView* _hotZone;
  XNSidebarResizeHandle* _resizeHandle;  // Shown while docked or peeking.
  XNIconButton* _floatToggle;
  // The window's sidebar docked / peek state, shared by every Space's chrome.
  XNBubbleOverlayView* _overlay;
  NSLayoutConstraint* _findBarTrailing;
  NSUInteger _findTransition;
  PopupAnchor _permissionAnchor;
  XNPermissionScrimView* _permissionScrim;  // element-anchored prompts only
  std::vector<PageModal> _pageModals;
  BOOL _permissionUnfocused;  // Reopened after a page modal.
  XNLinkPeekView* _linkPeek;  // Peek card over the page (one at a time).
  PopupAnchor _pathfinderAnchor;
  XNTab* _pfTab;
  NSString* _pfTabURL;
  XNSidebarShadowView* _sidebarShadow;
  // The real titlebar traffic lights, captured before the sidebar adds its
  // own: once the sidebar's buttons are in the window,
  // -standardWindowButton: may return THOSE, and hiding them made the
  // traffic lights vanish from the peeking sidebar.
  BOOL _windowFullscreen;       // Between will-enter and will-exit.
  BOOL _concealPending;
  CGFloat _menuBarFraction;     // Fullscreen menu bar reveal, 0...1.
  EventHandlerRef _menuBarHandler;
  NSTimer* _watchTimer;   // One 10Hz poll for peek and fullscreen reveal.
  id _watchMonitor;       // Local motion tracking while either is visible.
  NSLayoutConstraint* _toolbarTop;
  NSLayoutConstraint* _webTopToToolbar;
  NSLayoutConstraint* _webTopToRoot;
  NSLayoutConstraint* _webTrailing;
  NSLayoutConstraint* _webBottom;
  XNPeekHotZoneView* _topHotZone;
  XNBoxView* _tint;
  // One driver for every Space-switch colour transition (click / model
  // switch): background, glass tint, layout tint, wash, loading bar blend by
  // the same eased progress, like a swipe.
  NSTimer* _spaceDriver;
  CFTimeInterval _spaceDriverStart;
  XNSpaceVisuals* _driveFrom;
  XNSpaceVisuals* _driveTo;
  XNSpaceVisuals* _shownVisuals;  // What the chrome last landed on (or drives to).
  XNSpaceBackgroundView* _blendOverlay;  // Swipe blend: the neighbour's background.
  NSString* _spaceBackgroundSpace;  // Space the background was last shown for.
  XNBackdropWashView* _wash;
  // Model notifications are merged into one reload per run-loop pass (see
  // -scheduleReload).
  BOOL _fullReloadPending;
  NSMutableOrderedSet<XNTab*>* _pendingTabs;
  CFRunLoopObserverRef _reloadObserver;
  BOOL _observingSystemAppearance;
}

static Class gWindowClass;
static char kSystemAppearanceContext;

// Fullscreen menu bar: follows its reveal so the revealed strip sits right
// below it instead of under it.
static OSStatus XNMenuBarRevealHandler(EventHandlerCallRef handler,
                                       EventRef event,
                                       void* context) {
  XNBrowserWindowController* self =
      (__bridge XNBrowserWindowController*)context;
  CGFloat fraction = -1;
  if (GetEventKind(event) == kMenuBarRevealEventKind) {
    GetEventParameter(event, FOUR_CHAR_CODE('rvlf'), typeCGFloat, nullptr,
                      sizeof(CGFloat), nullptr, &fraction);
    if (fraction <= 0 || fraction >= 1) {
      fraction = -1;  // Other spaces send 0 / 1; trust shown / hidden.
    }
  } else {
    fraction = GetEventKind(event) == kEventMenuBarShown ? 1 : 0;
  }
  if (fraction >= 0) {
    [self menuBarRevealChanged:fraction];
  }
  return CallNextEventHandler(handler, event);
}

+ (Class)windowClassForTesting {
  return gWindowClass;
}

+ (void)setWindowClassForTesting:(Class)windowClass {
  gWindowClass = windowClass;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  NSWindow* window = [[(gWindowClass ?: XNBrowserWindow.class) alloc]
      initWithContentRect:NSMakeRect(0, 0, 1440, 900)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskResizable |
                          NSWindowStyleMaskFullSizeContentView
                  backing:NSBackingStoreBuffered
                    defer:NO];
  window.titlebarAppearsTransparent = YES;
  window.titleVisibility = NSWindowTitleHidden;
  window.movableByWindowBackground = YES;
  window.releasedWhenClosed = NO;
  window.minSize = NSMakeSize(820, 560);
  // Opaque background inside the rounded window shape (the window stays
  // non-opaque for its corners): nothing behind the window shows through.
  window.backgroundColor = XNTheme.windowBase;
  window.opaque = NO;
  window.tabbingMode = NSWindowTabbingModeDisallowed;
  window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary;

  if ((self = [super initWithWindow:window])) {
    _model = model;
    _shellState = [[XNShellState alloc] init];
    [self captureTitlebarButtons];
    window.delegate = self;
    [self buildViews];
    if ([window isKindOfClass:XNBrowserWindow.class]) {
      __weak XNBrowserWindowController* weakSelf = self;
      ((XNBrowserWindow*)window).eventInterceptor = ^BOOL(NSEvent* event) {
        return [weakSelf interceptEvent:event];
      };
    }
    [self setStandardWindowButtonsHidden:YES];
    [self observeStores];
    [self installSettingsObservation];
    [self reload];
    [window center];
  }
  return self;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model
             attachedToWindow:(NSWindow*)window {
  return [self initWithModel:model
                  shellState:[[XNShellState alloc] init]
            attachedToWindow:window
                      shared:NO];
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model
                   shellState:(XNShellState*)shellState
             attachedToWindow:(NSWindow*)window
                       shared:(BOOL)shared {
  // No window: the host owns |window|; -window is overridden below.
  if ((self = [super initWithWindow:nil])) {
    _model = model;
    _shellState = shellState;
    _attached = YES;
    _shared = shared;
    _hostWindow = window;
    _windowObservers = [NSMutableArray array];
    [self captureTitlebarButtons];
    [self buildViews];
    [self installAttachedObservers];
    [self setStandardWindowButtonsHidden:YES];
    [self observeStores];
    [self installSettingsObservation];
    [self reload];
  }
  return self;
}

// The current Space's store drives the views. Every other store's tab
// content reaches the sidebar too: a swipe draws the neighbour Space's live
// rows (title, audio). Only tabs of this window have rows, so the other
// windows' changes touch nothing.
- (void)observeStores {
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserver:self
             selector:@selector(modelDidChange:)
                 name:XNSpaceStoreDidChangeNotification
               object:_model];
  [center addObserver:self
             selector:@selector(modelLoadProgressChanged:)
                 name:XNSpaceStoreLoadProgressDidChangeNotification
               object:_model];
  [center addObserver:self
             selector:@selector(modelSettingsDidChange:)
                 name:XNBrowserModelSettingsDidChangeNotification
               object:_model];
  [center addObserver:self
             selector:@selector(modelTabsDidChange:)
                 name:XNSpaceStoreTabsDidChangeNotification
               object:nil];
  [center addObserver:self
             selector:@selector(modelDidChange:)
                 name:XNSpaceListDidChangeNotification
               object:_model.spaceList];
  [center addObserver:self
             selector:@selector(permissionPromptChanged:)
                 name:XNSpaceStorePermissionPromptDidChangeNotification
               object:_model];
}

// The bound Space's pending permission request (kept in its store while the
// shell showed another Space).
- (void)permissionPromptChanged:(NSNotification*)note {
  XNPermissionPrompt* wanted = _model.store.permissionPrompt;
  if (wanted == _permissionPrompt) {
    return;
  }
  if (wanted) {
    [self showPermissionPrompt:wanted];
  } else {
    [self hidePermissionPrompt];
  }
}

- (void)setModel:(id<XNBrowserModelProtocol>)model {
  if (model == _model) {
    return;
  }
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  for (NSNotificationName name in @[
         XNSpaceStoreDidChangeNotification, XNSpaceStoreLoadProgressDidChangeNotification,
         XNBrowserModelSettingsDidChangeNotification, XNSpaceStoreTabsDidChangeNotification,
         XNSpaceListDidChangeNotification, XNSpaceStorePermissionPromptDidChangeNotification
       ]) {
    [center removeObserver:self name:name object:nil];
  }
  // What the previous Space showed over its page is its own.
  [_tabSwitcher cancel];
  [self dismissCommandBar];
  [self dismissBubble];
  [_toolbar closePopover];
  [self closeCustomizePanel];
  [self hidePermissionPrompt];
  [self hidePathfinderSuggestion];
  [self hideFindBarAnimated:NO];
  // A peek belongs to its Space's Browser: it comes back when that Space is
  // bound again (the bridge re-shows it).
  if (_linkPeek && _linkPeek.owner != (id)model) {
    [self removeLinkPeek:_linkPeek animated:NO];
  }
  // A slide to this Space already blended the top bar's contents and the
  // empty state up to it (progress 1): the rebind lands on the same picture,
  // then the blend's stand-ins go (no fade after the slide).
  _model = model;
  _sidebar.model = model;
  _toolbar.model = model;
  [self observeStores];
  [self applySpaceBackground];
  [self finishReload];  // Both model setters already reloaded their controls.
  [self endContentsBlend];
  [self permissionPromptChanged:nil];
}

- (NSWindow*)window {
  return _attached ? _hostWindow : [super window];
}

- (void)setPageHoleClosed:(BOOL)closed {
  if (_pageHoleClosed == closed) {
    return;
  }
  _pageHoleClosed = closed;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self updateBackdropHole];
  [CATransaction commit];
}

- (NSEdgeInsets)webContentsInsets {
  if (_shellState.chromeMode != XNChromeModeNormal) {
    return NSEdgeInsetsZero;  // Edge to edge; the strip overlays the page.
  }
  // The page starts below the toolbar strip.
  return NSEdgeInsetsMake(kInset + kXNToolbarHeight, _webLeading.constant,
                          -_webBottom.constant, -_webTrailing.constant);
}

// The titlebar's own traffic lights, captured before the sidebar adds its
// own (see |_titlebarButtons|).
- (void)captureTitlebarButtons {
  NSMutableArray* titlebarButtons = [NSMutableArray array];
  for (NSWindowButton b :
       {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
    if (NSButton* button = [self.window standardWindowButton:b]) {
      [titlebarButtons addObject:button];
    }
  }
  _titlebarButtons = titlebarButtons;
}

// Attached mode stands in for what the standalone window gets from being the
// delegate (window notifications) and from XNBrowserWindow (event
// interception), and joins the responder chain right after the window so the
// nil-targeted Xenon menu items (gear menu) reach this controller.
- (void)installAttachedObservers {
  NSWindow* window = self.window;
  __weak XNBrowserWindowController* weakSelf = self;
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  void (^observe)(NSNotificationName, SEL) = ^(NSNotificationName name, SEL sel) {
    [self->_windowObservers
        addObject:[center addObserverForName:name
                                      object:window
                                       queue:nil
                                  usingBlock:^(NSNotification* note) {
                                    XNBrowserWindowController* strongSelf = weakSelf;
                                    if (strongSelf) {
                                      ((void (*)(id, SEL, id))[strongSelf
                                          methodForSelector:sel])(strongSelf, sel,
                                                                  note);
                                    }
                                  }]];
  };
  observe(NSWindowDidResizeNotification, @selector(windowDidResize:));
  observe(NSWindowDidResignKeyNotification, @selector(windowDidResignKey:));
  observe(NSWindowWillEnterFullScreenNotification,
          @selector(windowWillEnterFullScreen:));
  observe(NSWindowDidEnterFullScreenNotification,
          @selector(windowDidEnterFullScreen:));
  observe(NSWindowWillExitFullScreenNotification,
          @selector(windowWillExitFullScreen:));
  observe(NSWindowDidExitFullScreenNotification,
          @selector(windowDidExitFullScreen:));

  NSEventMask mask = NSEventMaskScrollWheel | NSEventMaskLeftMouseDown |
                     NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown |
                     NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp |
                     NSEventMaskKeyDown | NSEventMaskKeyUp | NSEventMaskFlagsChanged;
  _eventMonitor = [NSEvent
      addLocalMonitorForEventsMatchingMask:mask
                                   handler:^NSEvent*(NSEvent* event) {
                                     XNBrowserWindowController* strongSelf = weakSelf;
                                     if (!strongSelf || event.window != strongSelf.window) {
                                       return event;
                                     }
                                     return [strongSelf interceptEvent:event]
                                                ? nil
                                                : event;
                                   }];

  [self installPointerShield];

  self.nextResponder = window.nextResponder;
  window.nextResponder = self;
}

// Same routing as XNBrowserWindow -sendEvent: (standalone).
- (BOOL)interceptEvent:(NSEvent*)event {
  if (event.type == NSEventTypeLeftMouseDown) {
    [self handleCommandBarOutsideMouseDown:event];
  }
  if ([_sidebar handleTabDragEvent:event] || [_tabSwitcher handleEvent:event]) {
    return YES;
  }
  if (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown ||
      event.type == NSEventTypeOtherMouseDown) {
    [self handleCustomizeOutsideMouseDown:event];
    if (event.type != NSEventTypeOtherMouseDown) {
      [self handlePathfinderOutsideMouseDown:event];
    }
    return NO;
  }
  if (_pathfinderPopup && event.type == NSEventTypeKeyDown &&
      !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                               NSEventModifierFlagOption))) {
    if (event.keyCode == 53) {  // Esc.
      [_pathfinderPopup dismiss];
      return YES;
    }
    NSResponder* r = self.window.firstResponder;
    const BOOL inPage = r && ([NSStringFromClass(r.class) containsString:@"RenderWidgetHostView"] ||
                              [r isKindOfClass:NSText.class]);
    if ((event.keyCode == 36 || event.keyCode == 76) && !inPage &&
        (_pathfinderPopup.switchButton || _pathfinderPopup.undoButton)) {
      [_pathfinderPopup keyDown:event];
      return YES;
    }
  }
  // Settings > Shortcuts: a binding with Xenon priority runs before the
  // page sees the keys (Toggle Sidebar, Spaces, rebound commands...).
  if (event.type == NSEventTypeKeyDown && XNShortcutPerformKeyEvent(event)) {
    return YES;
  }
  if (event.type == NSEventTypeScrollWheel && _sidebar.spaceSwipeActive) {
    // A swipe under way gets all its events, wherever the pointer is now.
    return [_sidebar handleSpaceSwipeScrollEvent:event];
  }
  if (event.type == NSEventTypeScrollWheel && !_sidebar.hidden &&
      _sidebar.superview) {
    NSPoint p = event.windowNumber ? event.locationInWindow
                                   : [self.window convertPointFromScreen:event.locationInWindow];
    NSPoint local = [_sidebar convertPoint:p fromView:nil];
    if (NSPointInRect(local, _sidebar.bounds)) {
      return [_sidebar handleSpaceSwipeScrollEvent:event];
    }
  }
  return NO;
}

#pragma mark Pointer over the sidebar

// Why the page used to hover under a peeking or sliding sidebar: the Xenon
// chrome is a sibling ABOVE the window's contentView, and Chromium's
// RenderWidgetHostViewCocoa treats a mouse event (move, enter, exit, any)
// as its own unless [window.contentView hitTest:] returns something outside
// its subtree. That hit test never saw the sidebar, and the page's tracking
// area ignores views above it. So the page gets nothing while this shield (the
// topmost subview of the contentView) hit-tests to itself over the visible
// sidebar: Chromium then ignores the event, sends the page ONE mouse leave
// (clearing :hover and tooltips) and resets its cursor. Nothing is dropped or
// re-routed, so the sidebar's own views get every event exactly as before.
- (NSView*)pointerShield {
  return _pointerShield;
}

- (NSView*)sidebarResizeHandle {
  return _resizeHandle;
}

- (BOOL)sidebarOwnsPointerAtWindowPoint:(NSPoint)p {
  // A peek dims the page: outside its page hole the page below never takes
  // a pointer event (Chromium hit-tests the content view for hovers).
  if (_linkPeek.superview && !_linkPeek.hidden) {
    const NSPoint local = [_linkPeek convertPoint:p fromView:nil];
    if (NSPointInRect(local, _linkPeek.bounds) && !NSPointInRect(local, _linkPeek.pageRect)) {
      return YES;
    }
  }
  // A toolbar popover (puzzle, downloads) is its own window over the page:
  // the page never takes a pointer event at a point it covers.
  if ([self toolbarPopoverCoversWindowPoint:p]) {
    return YES;
  }
  // So does the tour's bubble.
  NSView* callout = [XNTourController controllerForWindow:self.window].callout;
  if (callout.superview && !callout.hidden &&
      NSPointInRect([callout convertPoint:p fromView:nil], callout.bounds)) {
    return YES;
  }
  // Pathfinder's popup floats over the page: it owns the pointer too.
  if (_pathfinderPopup.superview && !_pathfinderPopup.hidden &&
      NSPointInRect([_pathfinderPopup convertPoint:p fromView:nil], _pathfinderPopup.bounds)) {
    return YES;
  }
  // So does the command bar's panel; the page beside it stays live.
  if (_commandBar.superview &&
      NSPointInRect([_commandBar.panel convertPoint:p fromView:nil], _commandBar.panel.bounds)) {
    return YES;
  }
  // The empty state covers the (hidden) page: it owns the pointer too.
  if (!_emptyState.hidden && _emptyState.superview &&
      NSPointInRect([_emptyState convertPoint:p fromView:nil], _emptyState.bounds)) {
    return YES;
  }
  if (!_resizeHandle.hidden && _resizeHandle.superview &&
      NSPointInRect([_resizeHandle convertPoint:p fromView:nil], _resizeHandle.bounds)) {
    return YES;
  }
  if (_sidebar.clickThrough || _sidebar.hidden || !_sidebar.superview) {
    return NO;
  }
  return NSPointInRect([_sidebar convertPoint:p fromView:nil], _sidebar.bounds);
}

- (BOOL)toolbarPopoverCoversWindowPoint:(NSPoint)p {
  for (XNToolbarBubbleView* toolbar in @[ _toolbar ?: (id)NSNull.null, _toolbarBlendContents ?: (id)NSNull.null ]) {
    if (![toolbar isKindOfClass:XNToolbarBubbleView.class]) {
      continue;
    }
    NSView* content = toolbar.popover.shown ? toolbar.popover.contentViewController.view : nil;
    NSWindow* popoverWindow = content.window;
    if (!popoverWindow || !self.window) {
      continue;
    }
    const NSRect bubble = [popoverWindow convertRectToScreen:[content convertRect:content.bounds
                                                                           toView:nil]];
    if (NSPointInRect([self.window convertPointToScreen:p], bubble)) {
      return YES;
    }
  }
  return NO;
}

- (void)installPointerShield {
  if (!_attached || _pointerShield) {
    return;
  }
  NSView* content = self.window.contentView;
  XNPointerShieldView* shield = [[XNPointerShieldView alloc] initWithFrame:content.bounds];
  shield.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  __weak XNBrowserWindowController* weakSelf = self;
  shield.ownsPoint = ^BOOL(NSPoint windowPoint) {
    return [weakSelf sidebarOwnsPointerAtWindowPoint:windowPoint];
  };
  _pointerShield = shield;
  [self raisePointerShield];
}

// Keeps the shield above every page (Chromium may add views above it later),
// right under the chrome when that shares the content view.
- (void)raisePointerShield {
  NSView* shield = _pointerShield;
  NSView* content = self.window.contentView;
  NSView* above = _chromeRootView.superview == content ? _chromeRootView : nil;
  NSArray<NSView*>* views = content.subviews;
  const NSUInteger want = above ? [views indexOfObjectIdenticalTo:above] : views.count;
  if (shield && (shield.superview != content || want == 0 || views[want - 1] != shield)) {
    [content addSubview:shield positioned:above ? NSWindowBelow : NSWindowAbove relativeTo:above];
  }
}

- (void)detach {
  if (!_attached || !_chromeRootView) {
    return;
  }
  [self dismissCommandBar];
  [self dismissBubble];
  [self hidePermissionPrompt];
  while (!_pageModals.empty()) {
    [self hidePageModal:_pageModals.back().view];
  }
  [self hidePathfinderSuggestion];
  [self removeLinkPeek:_linkPeek animated:NO];
  _findBarVisible = NO;
  _findBarTrailing = nil;
  [_findBarView removeFromSuperview];
  _findBarView = nil;
  [self stopPointerWatch];
  [self stopFullscreenTracking];
  [_pointerShield removeFromSuperview];
  _pointerShield = nil;
  _contentFullscreenProvider = nil;
  if (_eventMonitor) {
    [NSEvent removeMonitor:_eventMonitor];
    _eventMonitor = nil;
  }
  for (id token in _windowObservers) {
    [NSNotificationCenter.defaultCenter removeObserver:token];
  }
  [_windowObservers removeAllObjects];
  [NSNotificationCenter.defaultCenter removeObserver:self];
  _fullReloadPending = NO;  // The views are going away: drop, don't run.
  [_pendingTabs removeAllObjects];
  [self flushPendingReload];
  for (NSResponder* r = self.window; r; r = r.nextResponder) {
    if (r.nextResponder == self) {
      r.nextResponder = self.nextResponder;
      break;
    }
  }
  self.nextResponder = nil;
  if (!_shared) {
    // Its own window (a private one). A Xenon window host's titlebar buttons
    // stay hidden.
    [self setStandardWindowButtonsHidden:NO];
  }
  [_tabSwitcher cancel];
  ((XNChromeHostView*)_chromeRootView).onLayout = nil;
  [_chromeRootView removeFromSuperview];
  _chromeRootView = nil;
  _onWebContentsInsetsChanged = nil;
}

// The backdrop hole shows the page; closed while the empty state shows (the
// window backdrop is the empty panel's background).
- (void)updateBackdropHole {
  if (_emptyStateBlending && !_pageHoleClosed) {
    // Between a page and an empty state: the backdrop covers the page by the
    // empty state's share, so the empty glass refracts the same mix.
    _backdropHole.holeRect = _web.frame;
    _backdropHole.holeFill = _emptyBlendWeight;
  } else {
    _backdropHole.holeRect = (_emptyShown || _pageHoleClosed) ? NSZeroRect : _web.frame;
    _backdropHole.holeFill = _peekFade;
  }
  _backdropHole.holeRadius = self.contentsCornerRadius;
  if (_peekContracted && !NSIsEmptyRect(_backdropHole.holeRect)) {
    _backdropHole.holeRect = [self peekContractedRect:_backdropHole.holeRect];
    _backdropHole.holeRadius = self.contentsCornerRadius * kXNPeekContraction;
  }
}

// Attached mode: keeps the backdrop hole on the web contents and tells the
// host when the web contents area moved.
- (void)rootDidLayout {
  [self repositionPermissionPrompt];
  [self updateBackdropHole];
  if (_linkPeek.superview) {
    [self updateLinkPeekGeometry];
  }
  // Chromium may show its titlebar buttons again (fullscreen, frame updates).
  // Page fullscreen keeps AppKit's own titlebar reveal (as Chromium does).
  [self setStandardWindowButtonsHidden:_shellState.chromeMode != XNChromeModeContentFullscreen];
  NSEdgeInsets insets = self.webContentsInsets;
  if (!NSEdgeInsetsEqual(insets, _reportedInsets)) {
    _reportedInsets = insets;
    if (_onWebContentsInsetsChanged) {
      _onWebContentsInsetsChanged();
    }
  }
}

- (void)observeValueForKeyPath:(NSString*)keyPath
                      ofObject:(id)object
                        change:(NSDictionary*)change
                       context:(void*)context {
  if (context == &kSystemAppearanceContext) {
    // The surfaces changed with the system mode: pick the text again.
    [self updateChromeAppearance];
    return;
  }
  [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)dealloc {
  if (_observingSystemAppearance) {
    [NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:&kSystemAppearanceContext];
    _observingSystemAppearance = NO;
  }
  if (_reloadObserver) {
    CFRunLoopObserverInvalidate(_reloadObserver);
    CFRelease(_reloadObserver);
    _reloadObserver = nullptr;
  }
  [self detach];
  [self stopPointerWatch];
  [self stopFullscreenTracking];
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark Views

- (void)buildViews {
  NSView* root;
  NSView* backdropParent;
  __weak XNBrowserWindowController* weakSelf = self;
  if (_attached) {
    // Shared: inside the host's content view, above every Space's page. Else
    // in the frame view, above Chromium's content view, so the views Chromium
    // adds to it later never cover the chrome.
    NSView* content = self.window.contentView;
    NSView* parent = _shared ? content : content.superview ?: content;
    XNChromeHostView* host = [[XNChromeHostView alloc] initWithFrame:parent.bounds];
    host.onLayout = ^{
      [weakSelf rootDidLayout];
    };
    [parent addSubview:host positioned:NSWindowAbove relativeTo:_shared ? nil : content];
    root = host;
    _backdropHole = [[XNBackdropView alloc] init];
    _backdropHole.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:_backdropHole];
    XNPinEdges(_backdropHole, root, NSEdgeInsetsZero);
    backdropParent = _backdropHole;
  } else {
    root = [[XNFlippedView alloc] init];
    self.window.contentView = root;
    backdropParent = root;
  }
  _chromeRootView = root;
  if (!_observingSystemAppearance) {
    _observingSystemAppearance = YES;
    [NSApp addObserver:self forKeyPath:@"effectiveAppearance" options:0
               context:&kSystemAppearanceContext];
  }
  _tabSwitcher = [[XNTabSwitcher alloc] initWithHostView:root
                                           modelProvider:^id<XNBrowserModelProtocol> {
                                             return weakSelf.model;
                                           }];
  _tabSwitcher.spaceColorProvider = ^NSColor* {
    return weakSelf.loadingBar.barColor;  // The Space's first colour.
  };

  // Window backdrop: an opaque base + Figma tint (1:61 / 1:134). Never a
  // behind-window blur: the glass panels refract what the window composites
  // under them, and anything see-through would let the desktop and other
  // apps' windows colour the glass (I8). Colours come only from the Space
  // background, the tint / wash and the page.
  XNBoxView* backdrop = [[XNBoxView alloc] init];
  backdrop.fillColor = XNTheme.windowBase;
  backdrop.draggable = YES;
  [backdropParent addSubview:backdrop];
  XNPinEdges(backdrop, backdropParent, NSEdgeInsetsZero);
  _backdropBaseView = backdrop;

  // The current space's background (colour / gradient / pattern), under the
  // tint; the tint is hidden while a space has one.
  _spaceBackgroundView = [[XNSpaceBackgroundView alloc] init];
  [backdropParent addSubview:_spaceBackgroundView];
  XNPinEdges(_spaceBackgroundView, backdropParent, NSEdgeInsetsZero);

  XNBoxView* tint = [[XNBoxView alloc] init];
  tint.fillColor = XNTheme.windowTint;
  tint.draggable = YES;
  [backdropParent addSubview:tint];
  XNPinEdges(tint, backdropParent, NSEdgeInsetsZero);
  _tint = tint;

  // No background: soft colour pools on the tint for the glass to refract.
  _wash = [[XNBackdropWashView alloc] init];
  _wash.translatesAutoresizingMaskIntoConstraints = NO;
  [backdropParent addSubview:_wash];
  XNPinEdges(_wash, backdropParent, NSEdgeInsetsZero);

  const CGFloat radius = self.chromeCornerRadius;

  // Sidebar.
  _sidebar = [[XNSidebarView alloc] initWithModel:_model];
  _sidebar.cornerRadius = radius;
  _sidebar.onNewTab = ^{
    [weakSelf newTab:nil];
  };
  _sidebar.onNewSpace = ^{
    [weakSelf newSpace:nil];
  };
  _sidebar.onCustomizeSpace = ^{
    [weakSelf customizeCurrentSpace];
  };
  _sidebar.onDeleteSpace = ^{
    [weakSelf deleteSpace:nil];
  };
  _sidebar.onManageSpaces = ^{
    [weakSelf showSpacesSettings:nil];
  };
  _sidebar.onSpaceSwipeProgress = ^(NSInteger from, NSInteger to, CGFloat progress) {
    [weakSelf blendSpaceFrom:from to:to progress:progress];
  };
  _sidebar.foregroundForSpace = ^NSAppearance*(XNSpace* space) {
    return XNForegroundForLuminance(XNTextValue(space.backgroundPoints, space.textStyle));
  };
  _sidebar.prepareSlidePreview = ^BOOL {
    return [weakSelf prepareSlidePreview];
  };
  _sidebar.onToggleSidebar = ^{
    [weakSelf toggleSidebar:nil];
  };
  [root addSubview:_sidebar];

  // Web contents frame (1:123): white, 0 4 16 shadow. The toolbar strip sits
  // flush on top of it, so only its bottom corners are rounded (concentric
  // radius); strip + page form one rounded container. Attached, it is only
  // the placeholder that positions the page (Chromium draws it below,
  // through the backdrop hole), so it has no shadow.
  _web = [[XNPassthroughBoxView alloc] init];
  _web.translatesAutoresizingMaskIntoConstraints = NO;
  _web.cornerRadius = radius;
  _web.maskedCorners = kXNBottomCorners;
  if (!_attached) {
    _web.shadowColor = XNTheme.webContentsShadow;
    _web.shadowRadius = 16;
    _web.shadowOffsetY = 4;
  }
  [root addSubview:_web];

  _webClip = [[XNPassthroughBoxView alloc] init];
  _webClip.cornerRadius = radius;
  _webClip.maskedCorners = kXNBottomCorners;
  _webClip.clipsContent = YES;
  [_web addSubview:_webClip];
  XNPinEdges(_webClip, _web, NSEdgeInsetsZero);

  if (!_attached) {
    _page = [[XNMockPageView alloc] init];
    _page.onNavigate = ^(NSString* url) {
      [weakSelf.model navigateActiveTabTo:url];
    };
    [_webClip addSubview:_page];
    XNPinEdges(_page, _webClip, NSEdgeInsetsZero);
  }

  // The empty state: shown instead of the page while no tab is shown (a space
  // with nothing open, the last tab closed). The space's own background (or
  // the plain window colour), no page content; swallows clicks.
  _emptyState = [[XNBoxView alloc] init];
  _emptyState.hidden = YES;
  _emptyState.accessibilityLabel = @"No tab open";
  [_webClip addSubview:_emptyState];
  XNPinEdges(_emptyState, _webClip, NSEdgeInsetsZero);
  // Liquid Glass over the window backdrop, like the sidebar and the strip: the
  // backdrop (space background, tint, wash, with every blend) is the window's
  // own, which shows through here because the page hole is closed while the
  // empty state is up (-updateBackdropHole), so the panel and the strip refract
  // exactly the same thing. Strength, blur and tint follow the space
  // (-chromeGlassViews). The glass reaches one corner radius ABOVE the panel:
  // the clip (page container, rounded bottom corners only) cuts it, so the top
  // edge is straight and flush with the strip while the bottom corners keep
  // the page container's radius.
  _emptyGlass = [[XNGlassView alloc] init];
  _emptyGlass.cornerRadius = radius;
  _emptyGlass.contentView = [[NSView alloc] init];
  [_emptyState addSubview:_emptyGlass];
  XNPinEdges(_emptyGlass, _emptyState, NSEdgeInsetsMake(-radius, 0, 0, 0));

  // Toolbar strip: attached to the top of the web contents, same width.
  _toolbar = [[XNToolbarBubbleView alloc] initWithModel:_model];
  _toolbar.commandTarget = self;
  _toolbar.cornerRadius = radius;
  [root addSubview:_toolbar];
  _toolbar.omnibox.onOpenRequest = ^{
    [weakSelf focusLocation:nil];
  };
  // The sidebar floats above the web contents when peeking. Its shadow is a
  // sibling just below it, shown only while peeking.
  _sidebarShadow = [[XNSidebarShadowView alloc] init];
  _sidebarShadow.cornerRadius = radius;
  _sidebarShadow.alphaValue = 0;
  [root addSubview:_sidebarShadow positioned:NSWindowAbove relativeTo:_toolbar];
  [root addSubview:_sidebar positioned:NSWindowAbove relativeTo:_sidebarShadow];
  _resizeHandle = [[XNSidebarResizeHandle alloc] init];
  _resizeHandle.hidden = YES;
  [root addSubview:_resizeHandle positioned:NSWindowAbove relativeTo:_sidebar];
  // The loading bar is a subview of the strip, along its bottom edge.
  _loadingBar = [[XNLoadingBarView alloc] init];
  _loadingBar.translatesAutoresizingMaskIntoConstraints = NO;
  [_toolbar addSubview:_loadingBar];
  _sidebar.onPointerMoved = ^{
    [weakSelf updatePeekFromPointer];
  };
  _sidebar.flushModelChanges = ^{
    [weakSelf flushPendingReload];
  };

  _hotZone = [[XNPeekHotZoneView alloc] init];
  _hotZone.translatesAutoresizingMaskIntoConstraints = NO;
  _hotZone.hidden = YES;
  _hotZone.onEnter = ^{
    [weakSelf updatePeekFromPointer];
  };
  [root addSubview:_hotZone];
  // Leaving the window is the last event a fast swipe past the left edge
  // produces; mouseExited: re-checks the peek from where the pointer landed.
  [root addTrackingArea:[[NSTrackingArea alloc]
                            initWithRect:NSZeroRect
                                 options:NSTrackingMouseEnteredAndExited |
                                         NSTrackingActiveAlways |
                                         NSTrackingInVisibleRect
                                   owner:self
                                userInfo:nil]];

  // Browser fullscreen: the top edge reveals the toolbar strip.
  _topHotZone = [[XNPeekHotZoneView alloc] init];
  _topHotZone.translatesAutoresizingMaskIntoConstraints = NO;
  _topHotZone.hidden = YES;
  _topHotZone.onEnter = ^{
    [weakSelf updateToolbarRevealFromPointer];
  };
  [root addSubview:_topHotZone];

  _floatToggle = [XNIconButton buttonWithSymbol:@"sidebar.left"
                                      pointSize:13
                                          alpha:0.6
                                         target:self
                                         action:@selector(toggleSidebar:)];
  _floatToggle.diameter = kFloatingToggleSize;
  _floatToggle.toolTip = @"Show Sidebar";
  _floatToggle.translatesAutoresizingMaskIntoConstraints = NO;
  _floatToggle.hidden = YES;
  [root addSubview:_floatToggle];
  _floatLeading = [_floatToggle.leadingAnchor
      constraintEqualToAnchor:root.leadingAnchor
                     constant:78];
  _floatCenterY = [_floatToggle.centerYAnchor
      constraintEqualToAnchor:root.topAnchor
                     constant:14];

  _sidebarWidth = [_sidebar.widthAnchor constraintEqualToConstant:XNShellState.sidebarWidth];
  _sidebarLeading = [_sidebar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor
                                                           constant:kInset];
  // The web contents do not follow the sidebar: peeking must not reflow them.
  _webLeading = [_web.leadingAnchor constraintEqualToAnchor:root.leadingAnchor
                                                   constant:kInset * 2 +
                                                            _sidebarWidth.constant];
  _webTrailing = [_web.trailingAnchor constraintEqualToAnchor:root.trailingAnchor
                                                     constant:-kInset];
  _webBottom = [_web.bottomAnchor constraintEqualToAnchor:root.bottomAnchor
                                                 constant:-kInset];
  _webTopToToolbar = [_web.topAnchor constraintEqualToAnchor:_toolbar.bottomAnchor];
  // Fullscreen: the page starts at the top edge; the strip overlays it.
  _webTopToRoot = [_web.topAnchor constraintEqualToAnchor:root.topAnchor];
  _toolbarTop = [_toolbar.topAnchor constraintEqualToAnchor:root.topAnchor
                                                   constant:kInset];
  XNPinEdges(_sidebarShadow, _sidebar, NSEdgeInsetsZero);
  XNActivate(@[
    _sidebarLeading,
    [_sidebar.topAnchor constraintEqualToAnchor:root.topAnchor constant:kInset],
    [_sidebar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor
                                          constant:-kInset],
    _sidebarWidth,
    [_resizeHandle.leadingAnchor constraintEqualToAnchor:_sidebar.trailingAnchor
                                               constant:-kResizeHandleOverlap],
    [_resizeHandle.widthAnchor constraintEqualToConstant:kResizeHandleOverlap + kInset],
    [_resizeHandle.topAnchor constraintEqualToAnchor:_sidebar.topAnchor],
    [_resizeHandle.bottomAnchor constraintEqualToAnchor:_sidebar.bottomAnchor],

    _webLeading,
    [_hotZone.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
    [_hotZone.topAnchor constraintEqualToAnchor:root.topAnchor],
    [_hotZone.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    [_hotZone.widthAnchor constraintEqualToConstant:kHotZoneWidth],
    _floatLeading,
    _floatCenterY,
    [_topHotZone.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
    [_topHotZone.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
    [_topHotZone.topAnchor constraintEqualToAnchor:root.topAnchor],
    [_topHotZone.heightAnchor constraintEqualToConstant:kTopHotZoneHeight],
    _webTrailing,
    _webTopToToolbar,
    _webBottom,

    [_loadingBar.leadingAnchor constraintEqualToAnchor:_toolbar.leadingAnchor],
    [_loadingBar.trailingAnchor constraintEqualToAnchor:_toolbar.trailingAnchor],
    [_loadingBar.bottomAnchor constraintEqualToAnchor:_toolbar.bottomAnchor],
    [_loadingBar.heightAnchor constraintEqualToConstant:kXNLoadingBarHeight],
    [_toolbar.leadingAnchor constraintEqualToAnchor:_web.leadingAnchor],
    [_toolbar.trailingAnchor constraintEqualToAnchor:_web.trailingAnchor],
    _toolbarTop,
    [_toolbar.heightAnchor constraintEqualToConstant:kXNToolbarHeight],
  ]);

  if (self.privateWindow) {
    [self applyPrivateStyle];
  }
  [self applySpaceBackground];
}

- (XNSpaceBackgroundView*)blendOverlayView {
  return _blendOverlay;
}

- (NSView*)backdropWashView {
  return _wash;
}

- (void)updateLoadingBarColor {
  XNSpace* space = _model.store.space;
  _loadingBar.barColor = (space && !self.privateWindow)
      ? XNCleanBackgroundPoints(space.backgroundPoints).firstObject
      : nil;
  [self updateCaretColors];
}

// Text cursors (command bar, inline URL editor) take the Space's colour, like
// the loading bar; nil (no colour / private window): the system's.
- (void)updateCaretColors {
  NSColor* color = _loadingBar.barColor;
  _toolbar.omnibox.caretColor = color;
  // The command bar's caret and selection: a shade of the Space's colour,
  // darker in light and lighter in dark, so they show on the glass.
  _commandBar.field.caretColor =
      color ? [NSColor colorWithName:nil
                     dynamicProvider:^NSColor*(NSAppearance* appearance) {
                       NSColor* base =
                           [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
                               ?: color;
                       return XNIsDarkAppearance(appearance)
                                  ? [base blendedColorWithFraction:0.45
                                                           ofColor:NSColor.whiteColor]
                                  : [base blendedColorWithFraction:0.4
                                                           ofColor:NSColor.blackColor];
                     }]
            : nil;
  _commandBar.spaceColor = color;
}

#pragma mark Chrome appearance from the background

static CGFloat XNLinearChannel(CGFloat v) {
  return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4);
}

// WCAG relative luminance of the average of |points| as picked. -1: no points.
static CGFloat XNBackgroundLuminance(NSArray<NSColor*>* points) {
  NSArray<NSColor*>* clean = XNCleanBackgroundPoints(points);
  if (!clean.count) {
    return -1;
  }
  CGFloat r = 0, g = 0, b = 0;
  for (NSColor* c in clean) {
    r += c.redComponent;
    g += c.greenComponent;
    b += c.blueComponent;
  }
  const CGFloat n = clean.count;
  return 0.2126 * XNLinearChannel(r / n) + 0.7152 * XNLinearChannel(g / n) +
         0.0722 * XNLinearChannel(b / n);
}

// Luminance of the surface the text sits on, not of the picked colour: the
// background seen through the sidebar glass in the SYSTEM appearance (light
// mode lightens it a lot: black reads as ~0.37, white ~0.89; dark mode keeps
// it close to as picked, black ~0.03, white ~0.43). Piecewise-linear table
// of (picked luminance -> measured luminance of the sidebar next to the Space
// title, standalone glass at the default 75% level), measured from pixels in
// both appearances; the toolbar's glass is a little brighter (about +0.05 to
// +0.1 in luminance), which moves the dark/light text flip by <0.05 in picked
// luminance, so one value serves both. The Glass and Blur sliders leave the
// text alone on purpose: only the Space's colours pick it.
static CGFloat XNSurfaceLuminance(NSArray<NSColor*>* points, BOOL dark) {
  const CGFloat in = XNBackgroundLuminance(points);
  if (in < 0) {
    return -1;
  }
  static const CGFloat kLight[][2] = {{0, 0.371}, {0.0124, 0.4515}, {0.14, 0.555},
                                      {0.214, 0.625}, {0.9123, 0.8544}, {1, 0.89}};
  static const CGFloat kDark[][2] = {{0, 0.0325}, {0.0124, 0.0604}, {0.14, 0.168},
                                     {0.214, 0.2}, {0.9123, 0.404}, {1, 0.4325}};
  const CGFloat (*table)[2] = dark ? kDark : kLight;
  const int count = 6;
  CGFloat out = table[count - 1][1];
  for (int i = 1; i < count; ++i) {
    if (in <= table[i][0]) {
      const CGFloat t = (in - table[i - 1][0]) / (table[i][0] - table[i - 1][0]);
      out = table[i - 1][1] + (table[i][1] - table[i - 1][1]) * t;
      break;
    }
  }
  return out;
}

static BOOL XNSystemIsDark() {
  return XNIsDarkAppearance(NSApp.effectiveAppearance);
}

// Light surface: dark text (Aqua). Picks by WCAG contrast: dark #1d1d1f
// (luminance 0.0123) vs white text, which meet at a luminance of ~0.206.
static const CGFloat kXNLightBackgroundLuminance = 0.206;

static NSAppearance* XNForegroundForLuminance(CGFloat luminance) {
  return luminance < 0 ? nil
      : [NSAppearance appearanceNamed:luminance > kXNLightBackgroundLuminance
                                          ? NSAppearanceNameAqua
                                          : NSAppearanceNameDarkAqua];
}

// Only the text and glyph colours follow the background (|xn_foregroundAppearance|
// on the chrome root, applied to the leaf text / icon views); surfaces, glass
// and separators stay in the system appearance.
- (void)applyChromeAppearanceForLuminance:(CGFloat)luminance {
  if (self.privateWindow || !_chromeRootView) {
    return;
  }
  NSAppearance* want = XNForegroundForLuminance(luminance);
  NSAppearance* have = _chromeRootView.xn_foregroundAppearance;
  if (have == want || [have.name isEqual:want.name]) {
    return;
  }
  [_chromeRootView xn_setForegroundRoot:want];
}

// The value the chrome's text follows: the surface luminance (auto), or
// the owner's choice as a luminance on its side of the threshold (dark text 1,
// light text 0). -1: no background and no choice (the system's text).
static CGFloat XNTextValue(NSArray<NSColor*>* points, XNSpaceTextStyle style) {
  if (style == XNSpaceTextStyleDark) return 1;
  if (style == XNSpaceTextStyleLight) return 0;
  return XNSurfaceLuminance(points, XNSystemIsDark());
}

- (void)updateChromeAppearance {
  XNSpace* space = _model.store.space;
  [self applyChromeAppearanceForLuminance:
      (space && !self.privateWindow)
          ? XNTextValue(space.backgroundPoints, space.textStyle)
          : -1];
  [_sidebar syncPageForegrounds];
}

// Appearance of the shared chrome (toolbar, footer) for a blend between two
// Spaces: the values mix while both have one, else the nearer Space decides.
// The Spaces' sidebar pages keep their own (-foregroundForSpace).
- (void)blendChromeAppearanceFrom:(XNSpaceVisuals*)a to:(XNSpaceVisuals*)b progress:(CGFloat)progress {
  const CGFloat la = XNTextValue(a.points, a.textStyle);
  const CGFloat lb = XNTextValue(b.points, b.textStyle);
  [self applyChromeAppearanceForLuminance:
      (la >= 0 && lb >= 0) ? la + (lb - la) * progress : (progress < 0.5 ? la : lb)];
}

// Shows the current space's background behind the sidebar and the chrome.
// A Space change (click / model) runs one driver that blends every colour
// together; a swipe / slide has blended them live already.
- (void)applySpaceBackground {
  XNSpace* space = _model.store.space;
  BOOL show = space && !self.privateWindow;
  NSString* spaceKey = [NSString stringWithFormat:@"%p", space];
  BOOL spaceChanged = ![spaceKey isEqualToString:_spaceBackgroundSpace];
  if (!spaceChanged && _shellState.swipeProgress > 0 &&
      (_sidebar.spaceSwipeActive || _sidebar.spaceSwipeAnimating)) {
    return;  // The swipe drives the colours and puts these back when it ends.
  }
  _spaceBackgroundSpace = spaceKey;
  XNSpaceVisuals* to = [self visualsOfSpace:space];
  XNSpaceVisuals* from = _spaceDriver ? _driveFrom : _shownVisuals;
  if (_spaceDriver) {
    // A running transition gives way: back on its start, then on from there.
    [self stopSpaceDriverLandingOn:from];
  }
  // A swipe / slide already blended the colours up to the new space (progress
  // 1): land on the real values without a second animation.
  BOOL blended = _shellState.swipeProgress > 0;
  if (blended) {
    [self endSpaceBlend];
  }
  const BOOL drive = spaceChanged && !blended && from && !self.privateWindow &&
                     self.window.visible &&
                     !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  if (drive) {
    _shownVisuals = to;
    [self startSpaceDriverFrom:from to:to];
    return;
  }
  [self updateLoadingBarColor];
  [self updateChromeAppearance];
  [_spaceBackgroundView setPoints:show ? space.backgroundPoints : @[]
                    patternID:show ? space.patternID : @"none"
               patternOpacity:show ? space.patternOpacity : 0
                         seed:show ? space.backgroundSeed : 0
                     animated:NO];
  _spaceBackgroundView.glassLevel = show ? space.glassLevel : 0.75;
  _shownVisuals = to;
  if (!self.privateWindow) {
    _tint.hidden = _spaceBackgroundView.hasBackground;
    _wash.hidden = _spaceBackgroundView.hasBackground;
    // Arc: the background tints the whole chrome. The sidebar and the strip
    // stay Liquid Glass over it (blurring and refracting its colours and
    // pattern), tinted with the same colours at the same places. No
    // background: the plain glass over the wash.
    // Blur slider: backdrop blur under the glass (page and background).
    CGFloat blur = show ? space.panelBlur : 0;
    for (XNGlassView* glass in [self chromeGlassViews]) {
      [glass animateTintColor:nil
                     strength:_spaceBackgroundView.glassLevel
                         blur:blur
                     duration:0];
      [self applyLayoutTintTo:glass animated:NO];
    }
  }
}

#pragma mark Space colour transition

- (BOOL)spaceColorTransitionActive {
  return _spaceDriver != nil;
}

// The visuals of |space| (nil: none) as the chrome shows them.
- (XNSpaceVisuals*)visualsOfSpace:(XNSpace*)space {
  BOOL show = space && !self.privateWindow;
  XNSpaceVisuals* v = [[XNSpaceVisuals alloc] init];
  v.points = show ? [space.backgroundPoints copy] : @[];
  v.pattern = show ? space.patternID : @"none";
  v.opacity = show ? space.patternOpacity : 0;
  v.seed = show ? space.backgroundSeed : 0;
  v.level = show ? space.glassLevel : 0.75;
  v.blur = show ? space.panelBlur : 0;
  v.textStyle = show ? space.textStyle : XNSpaceTextStyleAuto;
  v.loadingColor = show ? XNCleanBackgroundPoints(space.backgroundPoints).firstObject : nil;
  return v;
}

- (void)endSpaceBlend {
  [_shellState setSwipeTarget:-1 progress:0];
  _spaceBackgroundView.alphaValue = 1;
  _spaceBackgroundView.patternFade = 1;
  _blendOverlay.hidden = YES;
  _blendOverlay.alphaValue = 1;
  _wash.alphaValue = 1;
  _tint.alphaValue = 1;
  for (XNGlassView* glass in [self chromeGlassViews]) {
    [glass endLayoutTintBlend];
  }
}

- (void)startSpaceDriverFrom:(XNSpaceVisuals*)from to:(XNSpaceVisuals*)to {
  _driveFrom = from;
  _driveTo = to;
  _spaceDriverStart = CACurrentMediaTime();
  [self blendSpaceColorsFrom:from to:to progress:0];
  _spaceDriver = XNCommonTimer(self, 1.0 / 60, YES, ^(XNBrowserWindowController* me, NSTimer* timer) {
    if (me->_spaceDriver == timer) [me tickSpaceDriver];
    else [timer invalidate];
  });
}

- (void)tickSpaceDriver {
  const CGFloat t = (CACurrentMediaTime() - _spaceDriverStart) / kXNSpaceCrossfadeDuration;
  if (t >= 1) {
    [self stopSpaceDriverLandingOn:[self visualsOfSpace:_model.store.space]];
    return;
  }
  const CGFloat eased = t * t * (3 - 2 * t);
  [self blendSpaceColorsFrom:_driveFrom to:_driveTo progress:eased];
}

// Ends the driver and puts |visuals| on the chrome exactly, no animation.
- (void)stopSpaceDriverLandingOn:(XNSpaceVisuals*)visuals {
  [_spaceDriver invalidate];
  _spaceDriver = nil;
  _driveFrom = nil;
  _driveTo = nil;
  [self endSpaceBlend];
  [self landVisuals:visuals];
}

// Drives the chrome colours from |progress| (0...1) between two Spaces: glass
// tint, strength and blur of the sidebar and the strip, the layout tint over
// them, the background (in-place lerp when both share a layer structure, else
// a cross-fade of two backgrounds), the wash under it and the loading bar.
// Swipe and click switches both come through here.
- (void)blendSpaceColorsFrom:(XNSpaceVisuals*)a to:(XNSpaceVisuals*)b progress:(CGFloat)progress {
  progress = MIN(1, MAX(0, progress));
  [self blendChromeAppearanceFrom:a to:b progress:progress];
  NSAppearance* appearance = self.window.effectiveAppearance ?: NSApp.effectiveAppearance;
  _loadingBar.barColor = (a.loadingColor && b.loadingColor)
      ? XNLerpColor(a.loadingColor, b.loadingColor, progress, appearance)
      : (progress < 0.5 ? a.loadingColor : b.loadingColor);
  [self updateCaretColors];
  // Glass: strength, blur.
  CGFloat strength = a.level + (b.level - a.level) * progress;
  CGFloat blur = a.blur + (b.blur - a.blur) * progress;
  // The tint (the Space's colours as laid out over the glass) blends with
  // them, so it does not snap in when the switch lands.
  const CGFloat layoutA = [XNSpaceBackgroundView layoutTintAlphaForGlassLevel:a.level];
  const CGFloat layoutB = [XNSpaceBackgroundView layoutTintAlphaForGlassLevel:b.level];
  for (XNGlassView* glass in [self chromeGlassViews]) {
    [glass animateTintColor:nil strength:strength blur:blur duration:0];
    glass.layoutTintReference = _spaceBackgroundView;
    [glass blendLayoutTintFromPoints:a.points
                               alpha:layoutA
                            toPoints:b.points
                               alpha:layoutB
                            progress:progress];
  }
  // The wash under the background fades by how much background covers it.
  const BOOL fromHas = a.points.count > 0, toHas = b.points.count > 0;
  const CGFloat cover = (fromHas ? 1 : 0) + ((toHas ? 1 : 0) - (fromHas ? 1 : 0)) * progress;
  _wash.alphaValue = 1 - cover;
  _tint.alphaValue = 1 - cover;
  _wash.hidden = _tint.hidden = (1 - cover) < 0.002;
  // Background.
  if ([_spaceBackgroundView blendFromPoints:a.points
                              patternID:a.pattern
                                opacity:a.opacity
                                   seed:a.seed
                               toPoints:b.points
                              patternID:b.pattern
                                opacity:b.opacity
                                   seed:b.seed
                               progress:progress]) {
    _blendOverlay.hidden = YES;
    _spaceBackgroundView.alphaValue = 1;
    _spaceBackgroundView.patternFade = 1;
    return;
  }
  // Different structure: the neighbour's background fades in over the
  // current one by progress (or the current one fades out over the wash).
  if (!_blendOverlay) {
    _blendOverlay = [[XNSpaceBackgroundView alloc] init];
    [_spaceBackgroundView.superview addSubview:_blendOverlay
                                positioned:NSWindowAbove
                                relativeTo:_spaceBackgroundView];
    XNPinEdges(_blendOverlay, _spaceBackgroundView.superview, NSEdgeInsetsZero);
  }
  _blendOverlay.hidden = NO;
  [_blendOverlay setPoints:b.points patternID:b.pattern patternOpacity:b.opacity seed:b.seed animated:NO];
  _blendOverlay.glassLevel = b.level;
  _blendOverlay.alphaValue = toHas ? progress : 1;
  _spaceBackgroundView.alphaValue = toHas ? 1 : 1 - progress;
  // The overlay (almost opaque) covers the current background's pattern: fade
  // that pattern out with the blend too, so it ends at nothing, not at 6%.
  _spaceBackgroundView.patternFade = toHas ? 1 - progress : 1;
}

#pragma mark Space swipe blend

// Drives the chrome colours from the swipe progress (and slides the shell
// target and the contents). progress 0 puts the current space's exact values
// back.
- (void)blendSpaceFrom:(NSInteger)from to:(NSInteger)to progress:(CGFloat)progress {
  id<XNSpaceList> list = _model.spaceList;
  NSArray<XNSpace*>* spaces = list.spaces;
  BOOL sliding = !self.privateWindow && from != to && progress > 0 &&
                 (NSUInteger)from < spaces.count && (NSUInteger)to < spaces.count &&
                 spaces[from].identifier == _model.store.space.identifier;
  if ([list respondsToSelector:@selector(slideFromSpace:toSpace:progress:side:)]) {
    [list slideFromSpace:_model.store.space.identifier toSpace:sliding ? spaces[to].identifier : 0
               progress:sliding ? progress : 0 side:to > from ? 1 : -1];
  }
  if (!sliding) {
    if (_shellState.swipeProgress > 0) {
      [self endSpaceBlend];
      // Back on the current space exactly (cancel / rubber-band / settle).
      [self restoreCurrentSpaceVisuals];
    }
    [self endContentsBlend];
    return;
  }
  progress = MIN(1, progress);
  if (_spaceDriver) {
    // A transition still running lands first; the swipe goes on from there.
    [self stopSpaceDriverLandingOn:[self visualsOfSpace:_model.store.space]];
  }
  [_shellState setSwipeTarget:to progress:progress];
  [self blendContentsTo:to progress:progress];
  [self blendSpaceColorsFrom:[self visualsOfSpace:spaces[from]]
                          to:[self visualsOfSpace:spaces[to]]
                    progress:progress];
}

// The current space's own values, no animation.
- (void)restoreCurrentSpaceVisuals {
  [self landVisuals:[self visualsOfSpace:_model.store.space]];
}

// |v| on the chrome exactly, no animation.
- (void)landVisuals:(XNSpaceVisuals*)v {
  [self applyChromeAppearanceForLuminance:XNTextValue(v.points, v.textStyle)];
  _loadingBar.barColor = v.loadingColor;
  [self updateCaretColors];
  // The blend wrote the layer colours in place; progress 0 puts them back
  // exactly (the setPoints below skips an unchanged key).
  [_spaceBackgroundView blendFromPoints:v.points
                          patternID:v.pattern
                            opacity:v.opacity
                               seed:v.seed
                           toPoints:v.points
                          patternID:v.pattern
                            opacity:v.opacity
                               seed:v.seed
                           progress:0];
  [_spaceBackgroundView setPoints:v.points
                    patternID:v.pattern
               patternOpacity:v.opacity
                         seed:v.seed
                     animated:NO];
  _spaceBackgroundView.glassLevel = v.level;
  _tint.hidden = _spaceBackgroundView.hasBackground;
  _wash.hidden = _spaceBackgroundView.hasBackground;
  for (XNGlassView* glass in [self chromeGlassViews]) {
    [glass animateTintColor:nil
                   strength:_spaceBackgroundView.glassLevel
                       blur:v.blur
                   duration:0];
    [self applyLayoutTintTo:glass animated:NO];
  }
}

// The glass is tinted with the Space's colours laid out like its background
// (never one flat colour), aligned with the real background behind it.
- (void)applyLayoutTintTo:(XNGlassView*)glass animated:(BOOL)animated {
  glass.layoutTintReference = _spaceBackgroundView;
  NSArray<NSColor*>* points = _spaceBackgroundView.points;
  const CGFloat alpha =
      [XNSpaceBackgroundView layoutTintAlphaForGlassLevel:_spaceBackgroundView.glassLevel];
  [glass setLayoutTintPoints:_spaceBackgroundView.hasBackground ? points : @[]
                       alpha:alpha
                    animated:animated];
}

- (BOOL)isPrivateWindow {
  return _model.privateWindow;
}

// Incognito / guest: always dark, a deep violet backdrop tint and violet
// glass, so a private window is recognisable at a glance (Arc / Safari).
- (void)applyPrivateStyle {
  _chromeRootView.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  _tint.fillColor = XNTheme.privateWindowTint;
  _wash.hidden = YES;
  _sidebar.glassView.tintColor = XNTheme.privateGlassTint;
  _toolbar.glassView.tintColor = XNTheme.privateGlassTint;
}

- (NSView*)webContentsContainer {
  return _webClip;
}

- (CGFloat)windowCornerRadius {
  return XNWindowCornerRadius(self.window);
}

- (CGFloat)chromeCornerRadius {
  return std::max<CGFloat>(kMinChromeRadius, self.windowCornerRadius - kXNChromeInset);
}

- (CGFloat)contentsCornerRadius {
  return _shellState.chromeMode == XNChromeModeNormal ? self.chromeCornerRadius : 0;
}

- (NSView*)sidebarShadowView {
  return _sidebarShadow;
}

// Only the titlebar's own buttons; never the sidebar's traffic lights.
- (void)setStandardWindowButtonsHidden:(BOOL)hidden {
  for (NSButton* b in _titlebarButtons) {
    if (![b isDescendantOf:_sidebar]) {
      b.hidden = hidden;
    }
  }
}

#pragma mark Model

// Controllers with a reload scheduled (tests flush them all).
static NSHashTable<XNBrowserWindowController*>* PendingControllers() {
  static NSHashTable* table;
  if (!table) {
    table = [NSHashTable weakObjectsHashTable];
  }
  return table;
}

// The first model notification of a run-loop pass schedules ONE reload (window
// + sidebar + toolbar); later ones in the same pass merge into it. A one-shot
// run-loop observer fires it at the first loop activity after the current
// handler (before sources, timers, waiting or exit), with an order below Core
// Animation's commit observer (2000000), so the UI is updated before this
// pass's CA flush and display: never a frame late. Code that needs the new UI
// state sooner calls -flushPendingReload.
- (void)scheduleReload {
  if (_reloadPending) {
    return;
  }
  _reloadPending = YES;
  [PendingControllers() addObject:self];
  __weak XNBrowserWindowController* weakSelf = self;
  _reloadObserver = CFRunLoopObserverCreateWithHandler(
      kCFAllocatorDefault,
      kCFRunLoopEntry | kCFRunLoopBeforeTimers | kCFRunLoopBeforeSources |
          kCFRunLoopBeforeWaiting | kCFRunLoopExit,
      /*repeats=*/false, /*order=*/0,
      ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
        [weakSelf flushPendingReload];
      });
  CFRunLoopAddObserver(CFRunLoopGetMain(), _reloadObserver,
                       kCFRunLoopCommonModes);
}

- (void)flushPendingReload {
  if (!_reloadPending) {
    return;
  }
  _reloadPending = NO;
  [PendingControllers() removeObject:self];
  if (_reloadObserver) {
    CFRunLoopObserverInvalidate(_reloadObserver);
    CFRelease(_reloadObserver);
    _reloadObserver = nullptr;
  }
  const BOOL full = _fullReloadPending;
  NSArray<XNTab*>* tabs = [_pendingTabs.array copy];  // .array is a live proxy.
  _fullReloadPending = NO;
  [_pendingTabs removeAllObjects];
  ++_reloadFlushCount;
  if (full) {
    [self reload];
  } else if (tabs.count) {
    [self applyTabsChange:tabs];
  }
  XNTourNoteReload(self.window);
}

+ (void)flushAllPendingReloads {
  for (XNBrowserWindowController* c in PendingControllers().allObjects) {
    [c flushPendingReload];
  }
}

- (void)validatePathfinderSuggestion:(NSNotification*)note {
  if (!_pathfinderPopup || note.object != _model) {
    return;
  }
  XNTab* tab = _model.store.activeTab;
  // The suggestion can arrive before the model exposes its committed URL.
  if (tab != _pfTab || (tab.url != _pfTabURL && ![tab.url isEqualToString:_pfTabURL] &&
                        ![tab.url isEqualToString:_pathfinderPopup.suggestion.url])) {
    [_pathfinderPopup dismiss];
  }
}

- (void)modelDidChange:(NSNotification*)note {
  [self validatePathfinderSuggestion:note];
  [self applySpaceBackground];
  _fullReloadPending = YES;
  [self scheduleReload];
}

// Content-only change of some tabs: merged (unioned) into the pending reload.
- (void)modelTabsDidChange:(NSNotification*)note {
  [self validatePathfinderSuggestion:note];
  NSArray<XNTab*>* tabs = note.userInfo[@"tabs"];
  if (!tabs.count) {
    return;
  }
  if (!_pendingTabs) {
    _pendingTabs = [NSMutableOrderedSet orderedSet];
  }
  [_pendingTabs addObjectsFromArray:tabs];
  [self scheduleReload];
}

// Their rows, and the toolbar / loading bar / title only when the active tab
// is one of them.
- (void)applyTabsChange:(NSArray<XNTab*>*)tabs {
  [_sidebar reloadTabs:tabs];
  [self updateEmptyState];
  XNTab* active = _model.store.activeTab;
  if (!active || ![tabs containsObject:active]) {
    return;
  }
  [_toolbar reload];
  [self updateLoadingBar];
  if (_attached) {
    return;
  }
  [self syncStandalonePageToTab:active];
}

- (void)modelLoadProgressChanged:(NSNotification*)note {
  if (note.userInfo[@"tab"] == _model.store.activeTab) {
    [self updateLoadingBar];
  }
}

- (XNLoadingBarView*)loadingBar {
  return _loadingBar;
}

// Shows the active tab's load state (a different tab snaps to its state).
- (void)updateLoadingBar {
  XNTab* tab = _model.store.activeTab;
  // Helium's "Show progress bar" setting.
  [_loadingBar showLoading:_model.showLoadingBar && tab.loading
                  progress:tab.loadProgress
                    forKey:tab];
}

- (void)reload {
  [_sidebar reload];
  [_toolbar reload];
  [self finishReload];
}

- (void)finishReload {
  // A full reload covers whatever was merged so far.
  _fullReloadPending = NO;
  [_pendingTabs removeAllObjects];
  [self scheduleSpareCommandBar];
  [self updateLoadingBar];
  [self updateEmptyState];
  XNTab* tab = _model.store.activeTab;
  if (_attached) {
    return;  // Chromium owns the page and the window title.
  }
  [self syncStandalonePageToTab:tab];
}

// The glass surfaces that carry the space's tint, strength and blur.
- (NSArray<XNGlassView*>*)chromeGlassViews {
  return @[ _sidebar.glassView, _toolbar.glassView, _emptyGlass ];
}

- (XNGlassView*)emptyStateGlass {
  return _emptyGlass;
}

- (BOOL)emptyStateVisible {
  return _emptyShown;
}

- (NSView*)emptyStateView {
  return _emptyState;
}

// Shows the empty state exactly while no tab is shown (the model has no active
// tab). It covers the page; the sidebar stays usable.
- (void)updateEmptyState {
  BOOL empty = _model.store.activeTab == nil;
  if (_emptyShown == empty) {
    return;
  }
  _emptyShown = empty;
  const NSUInteger generation = ++_emptyFadeGeneration;
  if (_emptyStateBlending) {
    // A Space slide drives it: the rebind at its landing (or a change on
    // either side mid-slide) re-applies the blend, no fade of its own.
    [self applyEmptyBlend];
    return;
  }
  [self updateBackdropHole];
  const BOOL animate = self.window.visible && _emptyState.superview &&
                       !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  _page.hidden = empty;  // Standalone: the mock page is not under the glass.
  if (empty) {
    [self.window makeFirstResponder:nil];
    if (!animate) {
      _emptyState.alphaValue = 1;
      _emptyState.hidden = NO;
      return;
    }
    // Fade in over the page (the same 0.25s as the sidebar slide).
    if (_emptyState.hidden) {
      _emptyState.alphaValue = 0;
      _emptyState.hidden = NO;
      // Commit the transparent first frame, or AppKit jumps to the end.
      [_emptyState.window displayIfNeeded];
      [CATransaction flush];
    }
  } else if (!animate) {
    _emptyState.hidden = YES;
    _emptyState.alphaValue = 1;
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = kSidebarToggleDuration;
    self->_emptyState.animator.alphaValue = empty ? 1 : 0;
  }];
  // Hidden (no longer swallowing the pointer) only once fully faded out.
  XNCommonTimer(self, kSidebarToggleDuration + 0.05, NO, ^(XNBrowserWindowController* me, NSTimer*) {
    if (generation == me->_emptyFadeGeneration &&
        !me->_emptyShown) {
      me->_emptyState.hidden = YES;
      me->_emptyState.alphaValue = 1;
    }
  });
}

#pragma mark Space slide: top bar and empty state

// Every frame of a Space slide: the neighbour Space's top bar controls fade in
// over the real ones as they fade out (the glass is blended with the colours),
// and the empty state of whichever side shows one takes its share of the page
// area, all by |progress|. Reduce Motion: nothing here, the rebind snaps.
- (void)blendContentsTo:(NSInteger)to progress:(CGFloat)progress {
  id<XNBrowserModelProtocol> target = [_model modelForSpaceAtIndex:to];
  if (!target || target == _model ||
      NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    [self endContentsBlend];
    return;
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (_toolbarBlendContents.model != target) {
    [self retireToolbarBlend];
    XNToolbarBubbleView* ghost = [self takeToolbarBlendSpareForModel:target];
    if (ghost) {
      [ghost reload];  // Built a while ago: the Space's current page.
      ghost.hidden = NO;
    } else {
      ghost = [[XNToolbarBubbleView alloc] initWithModel:target contentsOnly:YES];
      ghost.alphaValue = 0;
      [_toolbar addContentsOverlay:ghost];
      [_toolbar layoutSubtreeIfNeeded];
    }
    _toolbarBlendContents = ghost;
  }
  _toolbarBlendContents.alphaValue = progress;
  _toolbar.contentsAlpha = 1 - progress;
  [CATransaction commit];
  [self blendEmptyStateTo:target progress:progress];
}

// Page <-> empty: the empty panel (and the backdrop behind it) fade over the
// page by the empty Space's share. Empty <-> empty: the panel stays, only its
// glass colours blend. Page <-> page: the window host blends the pages.
- (void)blendEmptyStateTo:(id<XNBrowserModelProtocol>)target progress:(CGFloat)progress {
  const BOOL toEmpty = target.store.activeTab == nil;
  if (toEmpty == _emptyShown) {
    if (_emptyStateBlending) {
      [self endEmptyBlend];
    }
    return;
  }
  _emptyStateBlending = YES;
  _emptyBlendWeight = _emptyShown ? 1 - progress : progress;
  if (!_attached && _emptyShown) {
    // Standalone: the incoming Space's page under the fading empty state.
    _page.tab = target.store.activeTab;
    _page.hidden = NO;
  }
  [self applyEmptyBlend];
}

- (void)applyEmptyBlend {
  ++_emptyFadeGeneration;  // A running fade's end must not hide it.
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [_emptyState.layer removeAnimationForKey:@"opacity"];
  _emptyState.hidden = NO;
  _emptyState.alphaValue = _emptyBlendWeight;
  [self updateBackdropHole];
  [CATransaction commit];
}

// The empty state as the bound Space has it, no fade.
- (void)endEmptyBlend {
  if (!_emptyStateBlending) {
    return;
  }
  _emptyStateBlending = NO;
  _emptyBlendWeight = 0;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [_emptyState.layer removeAnimationForKey:@"opacity"];
  _emptyState.alphaValue = 1;
  _emptyState.hidden = !_emptyShown;
  if (!_attached) {
    _page.hidden = _emptyShown;
    _page.tab = _model.store.activeTab;
  }
  [self updateBackdropHole];
  [CATransaction commit];
}

// Puts the top bar and the empty state back on the bound Space (cancel, or
// the landing's rebind).
- (void)endContentsBlend {
  [self retireToolbarBlend];
  _toolbar.contentsAlpha = 1;
  [self endEmptyBlend];
}

// The stand-in strip goes out of sight and is kept for a later slide to its
// Space (dropped by -pruneToolbarBlendSpares unless that Space is a
// neighbour of the shown one).
- (void)retireToolbarBlend {
  XNToolbarBubbleView* ghost = _toolbarBlendContents;
  if (!ghost) {
    return;
  }
  _toolbarBlendContents = nil;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  ghost.alphaValue = 0;
  ghost.hidden = YES;
  [CATransaction commit];
  if (!_toolbarBlendSpares) {
    _toolbarBlendSpares = [NSMutableArray array];
  }
  [_toolbarBlendSpares addObject:ghost];
  [_sidebar scheduleSlidePrebuild];
}

- (nullable XNToolbarBubbleView*)takeToolbarBlendSpareForModel:(id<XNBrowserModelProtocol>)model {
  for (XNToolbarBubbleView* ghost in _toolbarBlendSpares) {
    if (ghost.model == model && ghost.superview) {
      [_toolbarBlendSpares removeObject:ghost];
      return ghost;
    }
  }
  return nil;
}

// The current Space and both neighbours may keep a stand-in.
- (NSArray<id<XNBrowserModelProtocol>>*)slideModels {
  if (self.privateWindow) return @[];
  NSMutableArray* models = [NSMutableArray arrayWithObject:_model];
  NSInteger cur = _model.spaceList.currentSpaceIndex;
  NSInteger count = _model.spaceList.spaces.count;
  for (NSInteger i : {cur - 1, cur + 1}) {
    if (i < 0 || i >= count) continue;
    id model = [_model modelForSpaceAtIndex:i];
    if (model) [models addObject:model];
  }
  return models;
}

// Spares of Spaces that are neither shown nor neighbours (or gone) go, and
// with them the reference to their model.
- (void)pruneToolbarBlendSpares:(NSArray*)wanted {
  if (!_toolbarBlendSpares.count) {
    return;
  }
  NSMutableSet* seen = [NSMutableSet set];
  for (XNToolbarBubbleView* ghost in [_toolbarBlendSpares copy]) {
    id m = ghost.model;
    if (!m || ![wanted containsObject:m] || [seen containsObject:m] || !ghost.superview) {
      [ghost removeFromSuperview];
      [_toolbarBlendSpares removeObject:ghost];
    } else {
      [seen addObject:m];
    }
  }
}

- (BOOL)prepareSlidePreview {
  NSArray* models = [self slideModels];
  [self pruneToolbarBlendSpares:models];
  if (!_toolbar || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return NO;
  if (_toolbarBlendContents || _shellState.swipeProgress > 0) return YES;
  for (id<XNBrowserModelProtocol> m in models) {
    if (m == _model) continue;
    BOOL have = NO;
    for (XNToolbarBubbleView* ghost in _toolbarBlendSpares) {
      have |= ghost.model == m;
    }
    if (have) {
      continue;
    }
    XNToolbarBubbleView* ghost = [[XNToolbarBubbleView alloc] initWithModel:m contentsOnly:YES];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ghost.alphaValue = 0;
    ghost.hidden = YES;
    [_toolbar addContentsOverlay:ghost];
    [_toolbar layoutSubtreeIfNeeded];
    [CATransaction commit];
    if (!_toolbarBlendSpares) {
      _toolbarBlendSpares = [NSMutableArray array];
    }
    [_toolbarBlendSpares addObject:ghost];
    return YES;
  }
  return NO;
}

- (CGFloat)backdropHoleFill {
  return _backdropHole ? _backdropHole.holeFill : -1;
}

// Standalone only. Skips the page redraw, title and cursor-rect work when the
// tab is unchanged (a reload re-applies it on every model change).
- (void)syncStandalonePageToTab:(XNTab*)tab {
  XNTab* before = _page.tab;
  _page.tab = tab;
  NSString* title = tab.title ?: @"Xenon";
  if (![self.window.title isEqualToString:title]) {
    self.window.title = title;
  }
  if (before != tab) {
    [_page.window invalidateCursorRectsForView:_page];
  }
}

#pragma mark Commands

// Opens the floating command bar. |text| prefills (and selects) the field.
- (void)showCommandBarWithMode:(XNCommandBarMode)mode text:(NSString*)text {
  XNTourNoteAction(self.window, XNTourActionCommandBarOpened);
  [self dismissBubble];
  if (_commandBar) {
    _commandBar.mode = mode;
    _commandBar.queryText = text;
    [self updateCaretColors];
    [self.window makeFirstResponder:_commandBar.field];
    [_commandBar.field selectText:nil];
    [_commandBar.field applyCaretColor];
    return;
  }
  NSView* root = _chromeRootView;
  // Normally the spare built ahead (in the chrome, laid out, hidden): only
  // its session starts here. Else one is built now.
  XNCommandBar* bar = [self takeSpareCommandBar];
  if (bar) {
    if (root.subviews.lastObject != bar) {
      [root addSubview:bar positioned:NSWindowAbove relativeTo:nil];  // Over later overlays.
    }
    bar.hidden = NO;
    [bar prepareSession];
  } else {
    bar = [[XNCommandBar alloc] initWithModel:_model];
    [self addCommandBarView:bar];
  }
  bar.mode = mode;
  __weak XNBrowserWindowController* weakSelf = self;
  bar.onDismiss = ^{
    [weakSelf dismissCommandBar];
  };
  bar.onCommand = ^(NSString* name) {
    if ([name isEqualToString:@"deleteSpace"]) {
      [weakSelf deleteSpace:nil];
    } else if ([name isEqualToString:@"tour"]) {
      [weakSelf takeTour:nil];
    }
  };
  _commandBar = bar;
  [self updateCaretColors];
  [bar layoutSubtreeIfNeeded];
  // Centred on the browsing area (toolbar strip + page).
  bar.contentRect = [root
      convertRect:_shellState.chromeMode == XNChromeModeNormal
                      ? NSUnionRect(_toolbar.frame, _web.frame)
                      : _web.frame
           toView:bar];
  [bar presentWithText:text];
}

// Over the whole chrome, sized by its autoresizing mask (no constraints: no
// layout pass of the chrome when it comes or moves to the front).
- (void)addCommandBarView:(XNCommandBar*)bar {
  bar.translatesAutoresizingMaskIntoConstraints = YES;
  bar.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  bar.frame = _chromeRootView.bounds;
  [_chromeRootView addSubview:bar positioned:NSWindowAbove relativeTo:nil];
  [bar layoutSubtreeIfNeeded];
}

- (nullable XNCommandBar*)takeSpareCommandBar {
  XNCommandBar* bar = _spareCommandBar;
  _spareCommandBar = nil;
  if (bar && bar.superview != _chromeRootView) {
    [bar removeFromSuperview];  // No longer in the chrome.
    bar = nil;
  }
  bar.model = _model;  // The shown Space's (the spare outlives Space switches).
  return bar;
}

- (void)dropSpareCommandBar {
  [_spareCommandBar removeFromSuperview];
  _spareCommandBar = nil;
}

// After the window settles (shown, a bar dismissed, a Space switch): a bar
// for the next Cmd+T / Cmd+L, built and laid out off the key press.
- (void)scheduleSpareCommandBar {
  if (_spareCommandBarTimer || _spareCommandBar.superview == _chromeRootView || !_chromeRootView) {
    return;
  }
  __weak XNBrowserWindowController* weakSelf = self;
  _spareCommandBarTimer = [NSTimer scheduledTimerWithTimeInterval:0.4
                                                          repeats:NO
                                                            block:^(NSTimer*) {
                                                              XNBrowserWindowController* me = weakSelf;
                                                              if (me) {
                                                                me->_spareCommandBarTimer = nil;
                                                                [me buildSpareCommandBar];
                                                              }
                                                            }];
  _spareCommandBarTimer.tolerance = 0.1;
}

- (void)buildSpareCommandBar {
  if (!self.window.visible || !_model) {
    return;  // The next reload once shown schedules it again.
  }
  if (_commandBar || _toolbarBlendContents || _shellState.swipeProgress > 0) {
    [self scheduleSpareCommandBar];  // Busy: later.
    return;
  }
  if (_spareCommandBar.superview == _chromeRootView) {
    return;
  }
  [self dropSpareCommandBar];
  XNCommandBar* bar = [[XNCommandBar alloc] initDeferringSessionWithModel:_model];
  bar.hidden = YES;
  [self addCommandBarView:bar];
  _spareCommandBar = bar;
}

- (void)dismissCommandBar {
  XNCommandBar* bar = _commandBar;
  if (!bar) {
    return;
  }
  _commandBar = nil;
  [bar dismissAnimated];
  [self.window makeFirstResponder:nil];
  [self scheduleSpareCommandBar];
}

// A left press outside the command bar's panel closes the bar, then goes on to
// whatever is under it. The New Tab row is left to its own action, which
// toggles the bar (closed here, its click would open it again).
- (void)handleCommandBarOutsideMouseDown:(NSEvent*)event {
  if (!_commandBar || event.window != self.window) {
    return;
  }
  NSView* hit = [_chromeRootView hitTest:[_chromeRootView.superview
                                             convertPoint:event.locationInWindow
                                                 fromView:nil]];
  NSView* callout = [XNTourController controllerForWindow:self.window].callout;
  if ([hit isDescendantOf:_commandBar] || (callout && [hit isDescendantOf:callout]) ||
      [_sidebar viewIsInNewTabRow:hit]) {
    return;
  }
  [self dismissCommandBar];
}

- (void)newTab:(id)sender {
  if (_commandBar && _commandBar.mode == XNCommandBarModeNewTab) {
    [self dismissCommandBar];
    return;
  }
  [self showCommandBarWithMode:XNCommandBarModeNewTab text:@""];
}

- (void)newSpace:(id)sender {
  if (self.privateWindow) {
    return;  // Private windows have one space.
  }
  static NSArray<NSString*>* const kEmojis =
      @[ @"🚀", @"🎨", @"📚", @"🎧", @"🌱", @"🧪", @"🎮", @"☕️", @"✈️", @"🔥" ];
  NSString* defaultEmoji = kEmojis[arc4random_uniform((uint32_t)kEmojis.count)];

  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"New Space";
  alert.informativeText = @"Pick an emoji and give the space a name.";
  [alert addButtonWithTitle:@"Create"];
  [alert addButtonWithTitle:@"Cancel"];
  XNNewSpaceForm* form = [[XNNewSpaceForm alloc]
      initWithDefaultEmoji:defaultEmoji
           placeholderName:[NSString stringWithFormat:@"Space %lu",
                                                      _model.spaceList.spaces.count + 1]];
  [form installInAlert:alert];
  _spaceCreationAlert = alert;
  _spaceCreationForm = form;
  __weak XNBrowserWindowController* weakSelf = self;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse response) {
                  XNBrowserWindowController* me = weakSelf;
                  if (!me) return;
                  me->_spaceCreationAlert = nil;
                  me->_spaceCreationForm = nil;
                  if (response != NSAlertFirstButtonReturn) {
                    return;
                  }
                  [me.model addSpaceNamed:form.resolvedName emoji:form.resolvedEmoji];
                  [me.toolbar.omnibox beginEditing];
                }];
  [alert.window makeFirstResponder:form.nameField];
}

// Keyboard navigation of the sidebar: shows it when hidden, then puts the
// focus ring on the active tab.
- (void)focusSidebar:(id)sender {
  if (_shellState.chromeMode == XNChromeModeContentFullscreen) {
    return;
  }
  if (!self.sidebarVisible && !_shellState.peeking) {
    [self toggleSidebar:nil];
  }
  [_sidebar focusKeyboard];
}

- (void)closeTab:(id)sender {
  if (_commandBar) {
    [self dismissCommandBar];
    return;
  }
  if (_overlay) {
    [self dismissBubble];
    return;
  }
  // Several tabs selected in the sidebar: Cmd+W closes them all.
  if ([_sidebar closeSelectedTabs]) {
    return;
  }
  // The sidebar has keyboard focus on another tab: Cmd+W closes that one.
  XNTab* keyboardTab = _sidebar.keyboardFocusedTab;
  if (keyboardTab && keyboardTab != _model.store.activeTab && [_sidebar closeKeyboardFocusedTab]) {
    return;
  }
  if (_model.store.selectedFavorite) {
    [_model closeSelectedFavorite];  // Tile stays; back to the space's tab.
    return;
  }
  XNSpace* space = _model.store.space;
  if (space.tabs.count <= 1 && _model.spaceList.spaces.count == 1) {
    [self.window performClose:sender];
    return;
  }
  [_model closeTabAtIndex:space.activeIndex];
}

- (void)focusLocation:(id)sender {
  XNTab* tab = _model.store.activeTab;
  NSString* url = (tab && !tab.isNewTabPage) ? tab.url : @"";
  // Cmd+L acts on the peek's page while one is open (Enter navigates it).
  if (_linkPeek) {
    url = _linkPeek.url;
  }
  [self showCommandBarWithMode:XNCommandBarModeCurrentTab text:url];
}

- (void)goBack:(id)sender {
  [_model goBack];
}

- (void)goForward:(id)sender {
  [_model goForward];
}

- (void)reloadPage:(id)sender {
  [_model reload];
}

- (void)selectNextTab:(id)sender {
  [_model selectNextTab];
}

- (void)selectPreviousTab:(id)sender {
  [_model selectPreviousTab];
}

- (void)selectNextRecentTab:(id)sender {
  [_tabSwitcher stepBy:1 event:XNShortcutCurrentKeyEvent()];
  if (_tabSwitcher.active) XNTourNoteAction(self.window, XNTourActionSwitcherShown);
}

- (void)selectPreviousRecentTab:(id)sender {
  [_tabSwitcher stepBy:-1 event:XNShortcutCurrentKeyEvent()];
}

- (void)windowDidResignKey:(NSNotification*)notification {
  [_tabSwitcher cancel];
}

- (void)selectTabByNumber:(id)sender {
  [self selectTabWithNumber:[sender tag]];
}

- (void)selectTabWithNumber:(NSInteger)n {
  // The space's tabs are in sidebar order (pinned first); favorites are not
  // in it, so hidden favorite pages never count.
  NSInteger count = _model.store.space.tabs.count;
  if (count == 0 || n < 1) {
    return;
  }
  // ⌘9 always selects the last tab, as in Chrome.
  [_model selectTabAtIndex:n == 9 ? count - 1 : n - 1];
}

- (void)selectNextSpace:(id)sender {
  [_sidebar animateToSpaceAtIndex:_model.spaceList.currentSpaceIndex + 1];
}

- (void)selectPreviousSpace:(id)sender {
  [_sidebar animateToSpaceAtIndex:_model.spaceList.currentSpaceIndex - 1];
}

- (void)selectSpaceByNumber:(id)sender {
  NSInteger n = [sender tag];
  NSInteger count = _model.spaceList.spaces.count;
  // ⌃9 selects the last space, like ⌘9 for tabs.
  [_sidebar animateToSpaceAtIndex:n == 9 ? count - 1 : n - 1];
}

// Cmd+D / "Bookmark This Tab…": adds the bookmark. The star is gone, so a
// second press must not silently delete the bookmark it cannot show.
- (void)bookmarkPage:(id)sender {
  if (_model.store.activeTab.bookmarked) {
    return;
  }
  [_model toggleBookmarkOnActiveTab];
}

- (void)togglePinTab:(id)sender {
  [_model togglePinOnActiveTab];
}

- (void)archiveTab:(id)sender {
  XNTab* tab = _model.store.activeTab;
  if (tab) {
    [_model archiveTab:tab];
  }
}

- (void)searchTabs:(id)sender {
  // The command bar's suggestions include the open tabs; picking one switches.
  [self showCommandBarWithMode:XNCommandBarModeNewTab text:@""];
}

- (void)customizeCurrentSpace {
  XNSpace* space = _model.store.space;
  if (!space || self.privateWindow) {
    return;
  }
  if (_customizePopover.shown) {
    [self closeCustomizePanel];
    return;
  }
  XNCustomizeSpacePanel* panel = [[XNCustomizeSpacePanel alloc] initWithSpace:space];
  __weak XNBrowserWindowController* weakSelf = self;
  // Background and look apply (and persist) as they are edited; the name and
  // emoji are committed on every close (-closeCustomizePanel). No revert.
  panel.onBackgroundChanged = ^(NSArray<NSColor*>* points, NSString* patternID,
                                CGFloat opacity, uint32_t seed) {
    [weakSelf.model setBackgroundPoints:points
                              patternID:patternID
                         patternOpacity:opacity
                                   seed:seed
                               forSpace:space];
  };
  panel.autoTextStyle = ^XNSpaceTextStyle(NSArray<NSColor*>* points) {
    const CGFloat lum = XNSurfaceLuminance(points, XNSystemIsDark());
    if (lum < 0) {  // No colour: the system's text.
      return XNSystemIsDark() ? XNSpaceTextStyleLight : XNSpaceTextStyleDark;
    }
    return lum <= kXNLightBackgroundLuminance ? XNSpaceTextStyleLight : XNSpaceTextStyleDark;
  };
  panel.onTextStyleChanged = ^(XNSpaceTextStyle style) {
    [weakSelf.model setTextStyle:style forSpace:space];
  };
  panel.onLookChanged = ^(CGFloat glassLevel, CGFloat panelBlur) {
    [weakSelf.model setGlassLevel:glassLevel
                        panelBlur:panelBlur
                         forSpace:space];
  };
  panel.onDismiss = ^{
    [weakSelf closeCustomizePanel];
  };
  NSViewController* vc = [[NSViewController alloc] init];
  vc.view = panel;
  NSPopover* popover = [[NSPopover alloc] init];
  popover.behavior = NSPopoverBehaviorApplicationDefined;
  popover.contentViewController = vc;
  popover.contentSize = panel.frame.size;
  popover.appearance = self.window.effectiveAppearance;
  _customizePopover = popover;
  _customizePanel = panel;
  _customizeSpace = space;
  NSView* anchor = _sidebar.customizeButton;
  [popover showRelativeToRect:anchor.bounds
                       ofView:anchor
                preferredEdge:NSRectEdgeMaxX];
  XNApplyCommandBarMaterialToPopover(popover);
  [panel.window makeFirstResponder:panel.nameField];
  // Caret at the end, nothing selected (makeFirstResponder: selects all).
  if ([panel.nameField.currentEditor isKindOfClass:NSTextView.class]) {
    NSTextView* editor = (NSTextView*)panel.nameField.currentEditor;
    editor.selectedRange = NSMakeRange(editor.string.length, 0);
  }
}

- (BOOL)customizeOutsideDismissArmed {
  return _customizePanel && _customizePopover.shown;
}

// Dismisses the Customize popover (the edits stay, nothing reverts) for
// a mouse press in this window's own content. Presses in the popover, its
// emoji picker or the colour panel are other windows and never dismiss. A
// press on the Customize button is left to its toggle action.
- (void)handleCustomizeOutsideMouseDown:(NSEvent*)event {
  if (!self.customizeOutsideDismissArmed || event.window != self.window) {
    return;
  }
  NSView* hit = [self.window.contentView
      hitTest:[self.window.contentView.superview
                  convertPoint:event.locationInWindow
                      fromView:nil]];
  NSView* button = _sidebar.customizeButton;
  if (hit && button && [hit isDescendantOf:button]) {
    return;
  }
  [self closeCustomizePanel];
}

// Closes the popover and commits what it edited: the name and emoji (the
// background and look were applied live). Every way out comes through here.
- (void)closeCustomizePanel {
  NSPopover* popover = _customizePopover;
  XNCustomizeSpacePanel* panel = _customizePanel;
  XNSpace* space = _customizeSpace;
  _customizePopover = nil;
  _customizePanel = nil;
  _customizeSpace = nil;
  if (panel && space) {
    [_model customizeSpace:space
                      name:panel.nameField.stringValue
                     emoji:panel.resolvedEmoji];
  }
  [popover close];
  // The popover held a peek open; close it now if the pointer is outside.
  if (_shellState.peeking) {
    [self updatePeekFromPointer];
  }
}

NSString* const XNDeleteSpaceWarning =
    @"Its tabs (pinned ones too) will be closed and removed, with its archived tabs and favorites, and "
    @"its cookies, logins, history, passwords, extensions and other site data "
    @"will be erased. This cannot be undone.";
// Delete Space…: confirms (Delete is the destructive button), then slides to
// the neighbour space (previous, else next) and deletes the space once the
// slide has landed, so the usual slide and colour blend play.
- (void)deleteSpace:(id)sender {
  XNSpace* space = _model.store.space;
  if (!space || ![_model canDeleteSpace:space]) {
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Delete “%@”?", space.name];
  // Deleting a profile's last Space erases the profile's data; a Space
  // sharing its profile leaves the profile's data to the others.
  alert.informativeText = XNDeleteSpaceWarning;
  alert.alertStyle = NSAlertStyleWarning;
  NSButton* del = [alert addButtonWithTitle:@"Delete"];
  del.hasDestructiveAction = YES;
  del.keyEquivalent = @"";  // Cancel is the default button.
  NSButton* cancel = [alert addButtonWithTitle:@"Cancel"];
  cancel.keyEquivalent = @"\r";
  _deleteSpaceAlert = alert;
  __weak XNBrowserWindowController* weakSelf = self;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse response) {
                  XNBrowserWindowController* me = weakSelf;
                  if (!me) return;
                  me->_deleteSpaceAlert = nil;
                  if (response == NSAlertFirstButtonReturn) {
                    [me performDeleteSpace:space];
                  }
                }];
  // Set once the sheet has laid out (AppKit gives the first button Return
  // before): Cancel is the default, Delete needs a click.
  del.keyEquivalent = @"";
  cancel.keyEquivalent = @"\r";
}

// The confirmed deletion (also the test entry point).
- (void)performDeleteSpace:(XNSpace*)space {
  if (![_model canDeleteSpace:space]) {
    return;
  }
  NSInteger i = (NSInteger)[_model.spaceList.spaces indexOfObjectIdenticalTo:space];
  if (space != _model.store.space || !_sidebar.window) {
    [_model deleteSpace:space];
    return;
  }
  __weak XNBrowserWindowController* weakSelf = self;
  id<XNBrowserModelProtocol> model = _model;
  [_sidebar animateToSpaceAtIndex:i > 0 ? i - 1 : i + 1
                       completion:^{
                         if ([model canDeleteSpace:space]) [model deleteSpace:space];
                         [weakSelf.sidebar reload];
                       }];
}

- (NSAlert*)deleteSpaceAlert {
  return _deleteSpaceAlert;
}

- (NSAlert*)spaceCreationAlert {
  return _spaceCreationAlert;
}

- (void)renameSpace:(id)sender {
  XNSpace* space = _model.store.space;
  if (!space || self.privateWindow) {
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Rename Space";
  [alert addButtonWithTitle:@"Rename"];
  [alert addButtonWithTitle:@"Cancel"];
  NSTextField* field = [NSTextField textFieldWithString:space.name];
  field.frame = NSMakeRect(0, 0, 260, 24);
  alert.accessoryView = field;
  alert.window.initialFirstResponder = field;
  __weak XNBrowserWindowController* weakSelf = self;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse response) {
                  if (response == NSAlertFirstButtonReturn) {
                    [weakSelf.model renameSpace:space
                                             to:field.stringValue];
                  }
                }];
}

#pragma mark Bubble anchors and tab moves

static NSRect ScreenRectOf(NSView* view) {
  if (!view.window || view.hiddenOrHasHiddenAncestor) {
    return NSZeroRect;
  }
  return [view.window convertRectToScreen:[view convertRect:view.bounds
                                                     toView:nil]];
}

- (NSRect)lockScreenRect {
  NSRect rect = ScreenRectOf(_toolbar.omnibox.securityButton);
  if (NSIsEmptyRect(rect)) {
    rect = ScreenRectOf(_toolbar.omnibox);
  }
  return NSIsEmptyRect(rect) ? ScreenRectOf(_toolbar) : rect;
}

- (NSRect)trailingToolbarScreenRect {
  // Where Chromium's app menu button would be: the "more" button.
  NSRect rect = ScreenRectOf(_toolbar.moreButton);
  return NSIsEmptyRect(rect) ? ScreenRectOf(_toolbar) : rect;
}

- (NSRect)extensionButtonScreenRectForIdentifier:(NSString*)identifier {
  for (NSButton* button in _toolbar.extensionButtons) {
    if ([button.identifier isEqualToString:identifier]) {
      NSRect rect = ScreenRectOf(button);
      if (!NSIsEmptyRect(rect)) {
        return rect;
      }
    }
  }
  NSRect rect = ScreenRectOf(_toolbar.puzzleButton);
  return NSIsEmptyRect(rect) ? ScreenRectOf(_toolbar) : rect;
}

- (void)moveActiveTabBy:(NSInteger)delta {
  XNSpace* space = _model.store.space;
  if (_model.store.selectedFavorite || space.activeIndex < 0) {
    return;
  }
  [_model moveTabAtIndex:space.activeIndex toIndex:space.activeIndex + delta];
}

- (void)closeTabsToTheRightOfActive {
  if (!_model.store.selectedFavorite) [_model closeTabsBelowIndex:_model.store.space.activeIndex];
}

- (void)closeOtherTabsInSpace {
  if (!_model.store.selectedFavorite) [_model closeOtherTabsExceptIndex:_model.store.space.activeIndex];
}

- (NSView*)floatingToggle {
  return _floatToggle;
}

- (BOOL)isFullScreen {
  return (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
}

// The traffic lights and the sidebar toggle are part of the sidebar (Arc):
// they slide in and out with it and never appear on their own. A hidden
// sidebar comes back by hovering the left edge (peek) or ⌃⌘S.
- (void)updateChromeForSidebarState {
  [self setStandardWindowButtonsHidden:YES];
  // Fullscreen: AppKit hides the sidebar's system buttons, so Xenon's own set
  // shows (exactly one set) whenever the sidebar is visible.
  [_sidebar setFullscreenTrafficLights:_shellState.chromeMode == XNChromeModeBrowserFullscreen];
  _floatToggle.hidden = YES;
  _resizeHandle.hidden = !self.sidebarVisible && !self.sidebarPeeking;
  _hotZone.hidden = self.sidebarVisible || _shellState.peeking ||
                   _shellState.chromeMode == XNChromeModeContentFullscreen;
  [self updateClickThrough];
}

// Hidden glass UI never swallows a click: a sidebar that is slid out (and not
// peeking) and a concealed strip pass hits through to the page below.
- (void)updateClickThrough {
  // A hiding sidebar keeps owning the pointer until its fade has finished.
  _sidebar.clickThrough = !self.sidebarVisible && !_shellState.peeking && !_sidebarSliding;
  [self raisePointerShield];
  _toolbar.clickThrough =
      _shellState.chromeMode != XNChromeModeNormal && !_shellState.toolbarRevealed;
}

// Lines the floating toggle up with the standard traffic lights.
- (void)positionFloatingToggle {
  NSView* root = _chromeRootView;
  NSButton* zoom = _titlebarButtons.lastObject;
  if (zoom.superview && ![self isFullScreen]) {
    NSRect r = [root convertRect:zoom.bounds fromView:zoom];
    _floatLeading.constant = NSMaxX(r) + 10;
    _floatCenterY.constant = NSMidY(r);
  } else {
    _floatLeading.constant = 14;
    _floatCenterY.constant = 14;
  }
}

- (void)setSidebarLeading:(CGFloat)leading
                  webLeading:(CGFloat)webLeading
                    duration:(NSTimeInterval)duration {
  // Opening decelerates hard into place (ease-out expo); closing accelerates
  // away with a quick ease-in-out so it never lingers.
  BOOL opening = leading > _sidebarLeading.constant;
  const NSUInteger generation = ++_slideGeneration;
  _sidebarSliding = duration > 0;
  [self updateClickThrough];
  CAMediaTimingFunction* curve =
      opening ? [CAMediaTimingFunction functionWithControlPoints:0.16:1:0.3:1]
              : [CAMediaTimingFunction functionWithControlPoints:0.4:0:0.2:1];
  [NSAnimationContext
      runAnimationGroup:^(NSAnimationContext* context) {
        context.duration = duration;
        context.timingFunction = curve;
        context.allowsImplicitAnimation = YES;
        self->_sidebarLeading.animator.constant = leading;
        self->_webLeading.animator.constant = webLeading;
        // The sidebar (glass and content) fades against the window
        // background while it slides: hidden = fully transparent.
        self->_sidebar.animator.alphaValue = leading >= 0 ? 1 : 0;
        [self->_chromeRootView layoutSubtreeIfNeeded];
      }
      completionHandler:nil];
  // Release click-through only after the fade has really finished (not from
  // the animation group's completion: it can fire early or never when the
  // layout animates implicitly).
  if (_sidebarSliding) {
    XNCommonTimer(self, duration + 0.05, NO, ^(XNBrowserWindowController* me, NSTimer*) {
      if (generation == me->_slideGeneration) {
        me->_sidebarSliding = NO;
        [me updateClickThrough];
      }
    });
  }
}

- (void)toggleSidebar:(id)sender {
  switch (_shellState.chromeMode) {
    case XNChromeModeContentFullscreen:
      return;  // Only the page.
    case XNChromeModeBrowserFullscreen:
      // Fullscreen never docks (the page stays edge to edge): the toggle
      // slides the sidebar in / out as a peek.
      _shellState.peeking = !_shellState.peeking;
      return;
    case XNChromeModeNormal:
      // A peeking sidebar is pinned open where it is; a docked one hides.
      [_shellState setSidebarVisible:!_shellState.sidebarVisible || _shellState.peeking peeking:NO];
      return;
  }
}

#pragma mark Settings and shell state

// The loading-bar setting comes from the model (Chromium: a Helium pref,
// observed with the stores); the docked / peek state from the shell state.
- (void)installSettingsObservation {
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(shellStateDidChange:)
                                             name:XNShellStateDidChangeNotification
                                           object:_shellState];
  [self updateLoadingBar];
  [self layoutSidebarAnimated:NO];
}

- (void)modelSettingsDidChange:(NSNotification*)note {
  [self updateLoadingBar];
}

- (void)shellStateDidChange:(NSNotification*)note {
  if (!_shellState.peekEnabled && _shellState.peeking && _shellState.chromeMode == XNChromeModeNormal) {
    _shellState.peeking = NO;  // Posts again: that pass lays out.
    return;
  }
  [self layoutSidebarAnimated:self.window.visible];
}

- (BOOL)isSidebarVisible {
  return _shellState.chromeMode == XNChromeModeNormal && _shellState.sidebarVisible;
}

- (BOOL)isSidebarPeeking {
  return _shellState.peeking && !self.sidebarVisible;
}

// Puts the sidebar and the page where the shell state says. A hidden Space's
// chrome follows without animation, so a switch or a swipe shows it in place.
- (void)layoutSidebarAnimated:(BOOL)animated {
  const BOOL docked = self.sidebarVisible;
  const BOOL peeking = self.sidebarPeeking;
  const CGFloat width = XNShellState.sidebarWidth;
  if (_sidebarWidth.constant != width) {
    _sidebarWidth.constant = width;
    animated = NO;  // Keep the page edge flush with the resized sidebar.
  }
  const CGFloat leading = docked || peeking ? kInset : -width;
  const CGFloat web = docked ? kInset * 2 + width
                             : (_shellState.chromeMode == XNChromeModeNormal ? kInset : 0);
  [self updatePointerWatch];
  [self updateChromeForSidebarState];
  if (animated) {
    [self setSidebarShadowShown:peeking];
  } else {
    _sidebarShadow.alphaValue = peeking ? 1 : 0;
  }
  if (leading == _sidebarLeading.constant && web == _webLeading.constant) {
    return;
  }
  const BOOL dockChanged = web != _webLeading.constant;
  [self setSidebarLeading:leading
               webLeading:web
                 duration:!animated     ? 0
                          : dockChanged ? kSidebarToggleDuration
                                        : kSidebarPeekDuration];
}

#pragma mark Peek

#pragma mark Pointer watch

// Fullscreen also needs the timer when hidden: the menu bar consumes moves.
- (void)updatePointerWatch {
  BOOL visible = _shellState.peeking || _shellState.toolbarRevealed;
  if (!visible && _shellState.chromeMode != XNChromeModeBrowserFullscreen) {
    [self stopPointerWatch];
    return;
  }
  __weak XNBrowserWindowController* weakSelf = self;
  if (visible && !_watchMonitor) {
    self.window.acceptsMouseMovedEvents = YES;
    _watchMonitor = [NSEvent
        addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved |
                                             NSEventMaskLeftMouseDragged |
                                             NSEventMaskRightMouseDragged
                                     handler:^NSEvent*(NSEvent* event) {
                                       [weakSelf tickPointerWatch];
                                       return event;
                                     }];
  } else if (!visible && _watchMonitor) {
    [NSEvent removeMonitor:_watchMonitor];
    _watchMonitor = nil;
  }
  if (!_watchTimer) {
    _watchTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer*) {
      [weakSelf tickPointerWatch];
    }];
  }
}

- (void)stopPointerWatch {
  [_watchTimer invalidate];
  _watchTimer = nil;
  if (_watchMonitor) {
    [NSEvent removeMonitor:_watchMonitor];
    _watchMonitor = nil;
  }
}

- (BOOL)isPointerWatchActive {
  return _watchMonitor != nil;
}

- (void)tickPointerWatch {
  BOOL reveal = _shellState.toolbarRevealed ||
      (_shellState.chromeMode == XNChromeModeBrowserFullscreen &&
       std::isnan(XNBoxView.testPointerLocationInWindow.x) && self.window.isVisible);
  if (!_shellState.peeking && !reveal) {
    return;
  }
  NSPoint point = [self revealPointer];
  if (_shellState.peeking) {
    [self updatePeekAt:point];
  }
  if (reveal) {
    [self updateToolbarRevealAt:point];
  }
}

- (void)setTreatAsWindowFullscreenForTesting:(BOOL)fullscreen {
  _windowFullscreen = fullscreen;
  [self updateFullscreenState];
}

- (void)updatePeekFromPointer {
  [self updatePeekAt:[self revealPointer]];
}

- (void)updatePeekAt:(NSPoint)p {
  if (self.sidebarVisible || _shellState.chromeMode == XNChromeModeContentFullscreen) {
    return;
  }
  NSView* root = _chromeRootView;
  NSRect rootRect = [root convertRect:root.bounds toView:nil];
  const CGFloat left = NSMinX(rootRect) - kPeekKeepOpenMargin;
  const BOOL inBand = p.y >= NSMinY(rootRect) && p.y <= NSMaxY(rootRect);
  if (!_shellState.peeking) {
    // The "Peek at the sidebar on hover" setting (fullscreen always peeks).
    if (inBand && p.x >= left && p.x <= NSMinX(rootRect) + kHotZoneWidth &&
        (_shellState.peekEnabled || _shellState.chromeMode != XNChromeModeNormal)) {
      _shellState.peeking = YES;
    }
    return;
  }
  // A tab drag, a resize or an open Customize popover holds the sidebar in place.
  // Synthetic pointers belong to the test window, independent of real input.
  if (_sidebar.tabDragActive || _resizeHandle.dragging || _customizePopover.shown ||
      (std::isnan(XNBoxView.testPointerLocationInWindow.x) && NSEvent.pressedMouseButtons)) {
    return;
  }
  // Peeking: the sidebar plus the keep-open margin on both sides.
  NSRect sidebarRect = [root convertRect:_sidebar.frame toView:nil];
  const CGFloat right = NSMaxX(sidebarRect) + kPeekKeepOpenMargin;
  if (!(inBand && p.x >= left && p.x <= right)) {
    _shellState.peeking = NO;
  }
}

- (void)mouseExited:(NSEvent*)event {
  [self updatePeekFromPointer];
}

// The only peek-specific visual: a soft shadow while the sidebar overlaps
// the page. The sidebar view itself is untouched.
- (void)setSidebarShadowShown:(BOOL)shown {
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = kSidebarPeekDuration;
    self->_sidebarShadow.animator.alphaValue = shown ? 1 : 0;
  }];
}

- (void)showSavePasswordBubble:(id)sender {
  [self dismissBubble];
  XNSavePasswordBubbleView* bubble =
      [[XNSavePasswordBubbleView alloc] initWithUsername:NSUserName()
                                                password:@"hunt"];
  __weak XNBrowserWindowController* weakSelf = self;
  bubble.onFinish = ^(BOOL saved) {
    [weakSelf dismissBubble];
  };
  _overlay = [[XNBubbleOverlayView alloc] initWithBubble:bubble];
  _overlay.onDismiss = ^{
    [weakSelf dismissBubble];
  };
  NSView* root = _chromeRootView;
  [root addSubview:_overlay];
  XNPinEdges(_overlay, root, NSEdgeInsetsZero);
  [root layoutSubtreeIfNeeded];
  NSView* anchor = _toolbar.omnibox.pinButton;
  [_overlay anchorBelowRect:[_overlay convertRect:anchor.bounds fromView:anchor]];

  FadeIn(_overlay);
  [self.window makeFirstResponder:bubble.initialFirstResponder];
}

- (void)dismissBubble {
  if (!_overlay) {
    return;
  }
  [_overlay removeFromSuperview];
  _overlay = nil;
  [self.window makeFirstResponder:nil];
}

- (void)cancelOperation:(id)sender {
  [self dismissCommandBar];
  [self dismissBubble];
}

#pragma mark Find bar

- (XNFindBarView*)showFindBarAnimated:(BOOL)animated {
  if (!_findBarView) {
    _findBarView = [[XNFindBarView alloc] init];
    // Above the sidebar (a peeking sidebar never covers it) but below the
    // command bar and bubbles, which are added later.
    [_chromeRootView addSubview:_findBarView positioned:NSWindowAbove relativeTo:_sidebar];
    _findBarTrailing = [_findBarView.trailingAnchor
        constraintEqualToAnchor:_web.trailingAnchor
                       constant:-kFindBarMargin];
    XNActivate(@[
      [_findBarView.topAnchor constraintEqualToAnchor:_web.topAnchor constant:10],
      _findBarTrailing,
    ]);
  }
  if (!_findBarVisible) {
    ++_findTransition;
    _findBarVisible = YES;
    _findBarView.hidden = NO;
    if (animated) {
      FadeIn(_findBarView);
    } else {
      _findBarView.alphaValue = 1;
    }
    [_chromeRootView layoutSubtreeIfNeeded];
  }
  return _findBarView;
}

- (void)setFindBarAvoidRect:(NSRect)rect {
  if (!_findBarView || !_findBarTrailing) {
    return;
  }
  CGFloat trailing = -kFindBarMargin;
  if (!NSIsEmptyRect(rect)) {
    // Where the capsule is by default, in the page's coordinates.
    const CGFloat width = [XNFindBarView preferredSize].width;
    const CGFloat height = [XNFindBarView preferredSize].height;
    const CGFloat page_width = NSWidth(_web.frame);
    NSRect home = NSMakeRect(page_width - kFindBarMargin - width, 10, width, height);
    if (NSIntersectsRect(home, rect)) {
      const CGFloat max_x = NSMinX(rect) - 5;
      // Not off the page's left edge.
      if (max_x - width >= 0) {
        trailing = -(page_width - max_x);
      }
    }
  }
  XNSetConstantIfChanged(_findBarTrailing, trailing);
}

- (void)hideFindBarAnimated:(BOOL)animated {
  XNFindBarView* bar = _findBarView;
  if (!bar || (!_findBarVisible && animated)) return;
  _findBarVisible = NO;
  NSUInteger transition = ++_findTransition;
  if (bar.fieldFocused) [self.window makeFirstResponder:nil];
  if (!animated) {
    bar.hidden = YES;
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.12;
    bar.animator.alphaValue = 0;
  } completionHandler:^{
    // A second Cmd+F can reuse this bar before the first fade finishes.
    if (transition == self->_findTransition) bar.hidden = YES;
  }];
}

#pragma mark Peek

- (XNLinkPeekView*)linkPeek {
  return _linkPeek;
}

- (void)showLinkPeek:(XNLinkPeekView*)peek
     fromWindowPoint:(NSPoint)point
            animated:(BOOL)animated {
  if (_linkPeek == peek && peek.superview == _chromeRootView) {
    return;
  }
  if (_linkPeek && _linkPeek != peek) {
    [self removeLinkPeek:_linkPeek animated:NO];
  }
  if (!_webClip.superview) {
    return;
  }
  _linkPeek = peek;
  XNTourNoteAction(self.window, XNTourActionPeekOpened);
  [peek resetAnimations];
  peek.alphaValue = 1;
  peek.translatesAutoresizingMaskIntoConstraints = NO;
  // Over the page and the toolbar (the card rises above the top bar to near
  // the window's top edge), under the sidebar, the find bar, bubbles and the
  // command bar. Horizontally it keeps to the page area.
  if (!_peekDim) {
    _peekDim = [[XNPeekDimView alloc] initWithFrame:_chromeRootView.bounds];
    _peekDim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  }
  if (_peekDim.superview != _chromeRootView) {
    [_chromeRootView addSubview:_peekDim positioned:NSWindowAbove relativeTo:_toolbar];
  }
  [_chromeRootView addSubview:peek positioned:NSWindowAbove relativeTo:_peekDim];
  XNActivate(@[
    [peek.topAnchor constraintEqualToAnchor:_chromeRootView.topAnchor],
    [peek.bottomAnchor constraintEqualToAnchor:_chromeRootView.bottomAnchor],
    [peek.leadingAnchor constraintEqualToAnchor:_webClip.leadingAnchor],
    [peek.trailingAnchor constraintEqualToAnchor:_webClip.trailingAnchor],
  ]);
  [_chromeRootView layoutSubtreeIfNeeded];
  [self updateLinkPeekGeometry];
  [peek layoutSubtreeIfNeeded];
  if (animated) {
    NSPoint local = NSMakePoint(NAN, NAN);
    if (!std::isnan(point.x)) {
      local = [peek convertPoint:point fromView:nil];
    }
    [peek animateInFromPoint:local];
  }
  [self setLinkPeekBackground:YES duration:animated ? XNLinkPeekView.openDuration : 0];
}

// The union of the top bar and the page area (root coordinates): the
// "window" behind a peek.
- (NSRect)peekBackgroundRect {
  NSRect r = _web.frame;
  if (_toolbar.superview && !_toolbar.hidden) {
    r = NSUnionRect(r, _toolbar.frame);
  }
  return r;
}

// |rect| (root coordinates) contracted about the background's centre.
- (NSRect)peekContractedRect:(NSRect)rect {
  const NSRect bg = self.peekBackgroundRect;
  const CGFloat cx = NSMidX(bg), cy = NSMidY(bg), s = kXNPeekContraction;
  return NSMakeRect(cx + (NSMinX(rect) - cx) * s, cy + (NSMinY(rect) - cy) * s,
                    NSWidth(rect) * s, NSHeight(rect) * s);
}

// The card on the top bar's top and the page's bottom (uncontracted frames:
// the contraction is a layer transform), and the dim's shape.
- (void)updateLinkPeekGeometry {
  XNLinkPeekView* peek = _linkPeek;
  if (!peek.superview || !_chromeRootView) {
    return;
  }
  const NSRect bg = [peek convertRect:self.peekBackgroundRect fromView:_chromeRootView];
  peek.cardInsets = NSEdgeInsetsMake(std::max<CGFloat>(0, NSMinY(bg)), 0,
                                     std::max<CGFloat>(0, NSHeight(peek.bounds) - NSMaxY(bg)), 0);
  [(XNPeekDimView*)_peekDim setShape:[_peekDim convertRect:[self peekContractedRect:self.peekBackgroundRect]
                                                  fromView:_chromeRootView]
                              radius:self.chromeCornerRadius * kXNPeekContraction];
  if (_peekContracted) {
    // AppKit may reset a view's layer transform on a geometry change.
    [self applyPeekTransforms:YES duration:0];
  }
}

// The views that contract: the top bar, the page frame and Chromium's page
// (its content view; layer transforms only, so nothing relayouts).
- (NSArray<NSView*>*)peekBackgroundViews {
  NSMutableArray<NSView*>* views = [NSMutableArray array];
  for (NSView* v in @[ _toolbar ?: (id)NSNull.null, _web ?: (id)NSNull.null ]) {
    if ([v isKindOfClass:NSView.class]) {
      [views addObject:v];
    }
  }
  if (NSView* page = _peekPageView) {
    [views addObject:page];
  }
  return views;
}

// |layer|'s transform that scales it by |s| about |centre|, a point in
// |reference|'s layer coordinates. The point is converted with Core
// Animation's own geometry (what is rendered), so every layer gets the same
// on-screen scale about the same point whatever its anchor, flip or
// superlayer: the top bar and the page move as one window.
static CATransform3D XNScaleAbout(CALayer* layer, CALayer* reference, CGPoint centre, CGFloat s) {
  // Solved against Core Animation's own conversions rather than assumed: a
  // geometry-flipped layer (an unflipped view in a flipped one, like the top
  // bar) applies its transform mirrored against its own coordinates, which
  // moved the top bar up while the page moved down. The transform is a scale
  // then a translation; the translation that keeps |centre| in place is
  // solved from how a unit move in each axis shows in |reference|.
  const CATransform3D saved = layer.transform;
  layer.transform = CATransform3DIdentity;
  const CGPoint q = [layer convertPoint:centre fromLayer:reference];
  const CATransform3D scale = CATransform3DMakeScale(s, s, 1);
  auto at = ^CGPoint(CGFloat tx, CGFloat ty) {
    layer.transform = CATransform3DConcat(scale, CATransform3DMakeTranslation(tx, ty, 0));
    return [reference convertPoint:q fromLayer:layer];
  };
  const CGPoint p0 = at(0, 0);
  const CGPoint px = at(1, 0);
  const CGPoint py = at(0, 1);
  layer.transform = saved;
  // [px - p0, py - p0] * (tx, ty) = centre - p0.
  const CGFloat a = px.x - p0.x, c = px.y - p0.y;
  const CGFloat b = py.x - p0.x, d = py.y - p0.y;
  const CGFloat det = a * d - b * c;
  if (std::fabs(det) < 1e-6) {
    return CATransform3DIdentity;
  }
  const CGFloat ex = centre.x - p0.x, ey = centre.y - p0.y;
  const CGFloat tx = (d * ex - b * ey) / det;
  const CGFloat ty = (a * ey - c * ex) / det;
  return CATransform3DConcat(scale, CATransform3DMakeTranslation(tx, ty, 0));
}

- (void)applyPeekTransforms:(BOOL)contracted duration:(NSTimeInterval)duration {
  if (!_chromeRootView.window || !_chromeRootView.layer) {
    return;
  }
  // The shared centre, in the host's layer (the parent of both the chrome
  // and Chromium's content view); standalone, the root's own.
  CALayer* reference = _chromeRootView.superview.layer ?: _chromeRootView.layer;
  const NSRect bg = self.peekBackgroundRect;
  const CGPoint centre = [reference convertPoint:CGPointMake(NSMidX(bg), NSMidY(bg))
                                       fromLayer:_chromeRootView.layer];
  CAMediaTimingFunction* ease = [CAMediaTimingFunction functionWithControlPoints:0.2:0.9:0.3:1];
  const CFTimeInterval start = CACurrentMediaTime();
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSView* v in self.peekBackgroundViews) {
    v.wantsLayer = YES;
    CALayer* layer = v.layer;
    if (!layer) {
      continue;
    }
    const CATransform3D to = contracted ? XNScaleAbout(layer, reference, centre, kXNPeekContraction)
                                        : CATransform3DIdentity;
    const CATransform3D from = layer.presentationLayer ? layer.presentationLayer.transform
                                                       : layer.transform;
    layer.transform = to;
    if (duration > 0 && !CATransform3DEqualToTransform(from, to)) {
      CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"transform"];
      a.fromValue = [NSValue valueWithCATransform3D:from];
      a.toValue = [NSValue valueWithCATransform3D:to];
      // One start time and curve for every layer (and the backdrop hole).
      a.beginTime = [layer convertTime:start fromLayer:nil];
      a.fillMode = kCAFillModeBackwards;
      a.duration = duration;
      a.timingFunction = ease;
      [layer addAnimation:a forKey:@"xnPeekContract"];
    }
  }
  [CATransaction commit];
}

// AppKit resets a layer-backed view's layer transform whenever its frame
// changes (measured): put the contraction back.
- (void)peekBackgroundFrameChanged:(NSNotification*)note {
  if (_peekContracted) {
    [self applyPeekTransforms:YES duration:0];
  }
}

// A light blur on |v|'s own layer (Core Image filter, radius animated).
- (void)setPeekBlur:(BOOL)on view:(NSView*)v duration:(NSTimeInterval)duration {
  CALayer* layer = v.layer;
  if (!layer) {
    return;
  }
  NSString* const kName = @"xnPeekBlur";
  NSString* const kPath = @"filters.xnPeekBlur.inputRadius";
  // CoreImage by name: Xenon links no CoreImage symbols of its own.
  Class filterClass = NSClassFromString(@"CIFilter");
  id existing = nil;
  for (id f in layer.filters ?: @[]) {
    if (filterClass && [f isKindOfClass:filterClass] &&
        [[f valueForKey:@"name"] isEqual:kName]) {
      existing = f;
    }
  }
  const CGFloat radius = on ? kXNPeekBlurRadius : 0;
  NSNumber* from = [layer.presentationLayer valueForKeyPath:kPath] ?: @(on ? 0 : kXNPeekBlurRadius);
  if (!existing) {
    if (!on) {
      return;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id blur = [filterClass performSelector:NSSelectorFromString(@"filterWithName:")
                                withObject:@"CIGaussianBlur"];
#pragma clang diagnostic pop
    if (!blur) {
      return;
    }
    v.layerUsesCoreImageFilters = YES;
    [blur setValue:kName forKey:@"name"];
    [blur setValue:@0 forKey:@"inputRadius"];
    NSMutableArray* filters = [NSMutableArray arrayWithArray:layer.filters ?: @[]];
    [filters addObject:blur];
    layer.filters = filters;
    from = @0;
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [layer setValue:@(radius) forKeyPath:kPath];
  [CATransaction commit];
  if (duration > 0) {
    CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:kPath];
    a.fromValue = from;
    a.toValue = @(radius);
    a.duration = duration;
    [layer addAnimation:a forKey:@"xnPeekBlur"];
  }
}

- (void)removePeekBlurFromView:(NSView*)v {
  CALayer* layer = v.layer;
  NSMutableArray* filters = [NSMutableArray array];
  for (id f in layer.filters ?: @[]) {
    Class filterClass = NSClassFromString(@"CIFilter");
    if (!(filterClass && [f isKindOfClass:filterClass] &&
          [[f valueForKey:@"name"] isEqual:@"xnPeekBlur"])) {
      [filters addObject:f];
    }
  }
  [layer removeAnimationForKey:@"xnPeekBlur"];
  layer.filters = filters.count ? filters : nil;
}

// While a peek is open the background (the top bar and the page behind it,
// as one smaller window) contracts to 98%, shows at 60% (toolbar alpha; the
// window backdrop over the page hole at 40%: the page is Chromium's own
// layer under the chrome), blurs a little and darkens. All of it eases in
// with the open animation and back out with the close; on close every
// transform and filter is gone again.
- (void)setLinkPeekBackground:(BOOL)open duration:(NSTimeInterval)duration {
  const CGFloat fade = open ? 1 - kXNPeekBackgroundAlpha : 0;
  const NSUInteger generation = ++_peekBackgroundGeneration;
  if (open) {
    _peekPageView = _linkPeek.backgroundPageView;
  }
  NSArray<NSView*>* views = self.peekBackgroundViews;
  _peekFade = fade;
  _peekContracted = open;
  if (_backdropHole) {
    if (!_emptyStateBlending) {
      [_backdropHole setHoleFill:fade duration:duration];
    }
    if (!_emptyShown && !_pageHoleClosed && !_emptyStateBlending) {
      const NSRect hole = open ? [self peekContractedRect:_web.frame] : _web.frame;
      const CGFloat r = self.contentsCornerRadius * (open ? kXNPeekContraction : 1);
      [_backdropHole setHoleRect:hole radius:r duration:duration];
    } else {
      [self updateBackdropHole];
    }
  }
  // Filters first: switching a layer to Core Image filters may reset its
  // geometry, so the transforms come after.
  NSView* blurPage = _peekPageView ?: _web;
  for (NSView* v in @[ _toolbar ?: (id)NSNull.null, blurPage ?: (id)NSNull.null ]) {
    if ([v isKindOfClass:NSView.class]) {
      [self setPeekBlur:open view:v duration:duration];
    }
  }
  [self applyPeekTransforms:open duration:duration];
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  for (NSView* v in views) {
    [center removeObserver:self name:NSViewFrameDidChangeNotification object:v];
    if (open) {
      [center addObserver:self
                 selector:@selector(peekBackgroundFrameChanged:)
                     name:NSViewFrameDidChangeNotification
                   object:v];
    }
  }
  if (open && duration > 0) {
    // Settle: whatever reset a transform meanwhile, the end state holds.
    __weak XNBrowserWindowController* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((duration + 0.02) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                     XNBrowserWindowController* me = weakSelf;
                     if (me && me->_peekBackgroundGeneration == generation && me->_peekContracted) {
                       [me applyPeekTransforms:YES duration:0];
                     }
                   });
  }
  if (duration > 0) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
      context.duration = duration;
      self->_toolbar.animator.alphaValue = 1 - fade;
      self->_peekDim.animator.alphaValue = open ? 1 : 0;
    }];
  } else {
    _toolbar.alphaValue = 1 - fade;
    _peekDim.alphaValue = open ? 1 : 0;
  }
  if (open) {
    return;
  }
  // Closed: nothing of it stays (identity transforms, no filters, no dim).
  __weak XNBrowserWindowController* weakSelf = self;
  void (^cleanup)(void) = ^{
    XNBrowserWindowController* me = weakSelf;
    if (!me || me->_peekBackgroundGeneration != generation) {
      return;
    }
    for (NSView* v in views) {
      [v.layer removeAnimationForKey:@"xnPeekContract"];
      v.layer.transform = CATransform3DIdentity;
      [me removePeekBlurFromView:v];
    }
    [me removePeekBlurFromView:me->_web];
    [me->_peekDim removeFromSuperview];
    me->_peekPageView = nil;
  };
  if (duration > 0) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((duration + 0.05) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), cleanup);
  } else {
    cleanup();
  }
}

- (void)removeLinkPeek:(XNLinkPeekView*)peek animated:(BOOL)animated {
  if (!peek) {
    return;
  }
  if (_linkPeek == peek) {
    _linkPeek = nil;
    [self setLinkPeekBackground:NO
                       duration:animated && peek.window ? XNLinkPeekView.closeDuration : 0];
  }
  if (!animated || !peek.window) {
    [peek resetAnimations];
    [peek removeFromSuperview];
    return;
  }
  __weak XNLinkPeekView* weakPeek = peek;
  [peek animateOutWithCompletion:^{
    [weakPeek removeFromSuperview];
  }];
}

#pragma mark Permission prompt

- (void)showPermissionPrompt:(XNPermissionPrompt*)prompt {
  [self hidePermissionPrompt];
  _permissionPrompt = prompt;
  if (prompt.quiet) {
    __weak XNBrowserWindowController* weakSelf = self;
    [_toolbar.omnibox setPermissionChipWithSymbol:prompt.chipSymbol
                                             text:prompt.chipText
                                          handler:^{
                                            [weakSelf toggleQuietBubble];
                                          }];
    return;
  }
  [self openPermissionBubble];
}

- (void)toggleQuietBubble {
  if (_permissionPromptView) {
    [self closePermissionBubble];
  } else {
    [self openPermissionBubble];
  }
}

- (void)openPermissionBubble {
  // A tab-modal card first: the popover returns when it is gone.
  if (!_permissionPrompt || _permissionPromptView || !_pageModals.empty()) {
    return;
  }
  _permissionPromptView =
      [[XNPermissionPromptView alloc] initWithPrompt:_permissionPrompt];
  NSView* root = _chromeRootView;
  _permissionAnchor.attach(_permissionPromptView, root, _sidebar);
  if (_permissionPrompt.elementAnchored && _webClip.superview) {
    // As Chromium's content scrim, but clear: the page takes no input
    // while the element's prompt is up; a click on it dismisses the prompt.
    _permissionScrim = [[XNPermissionScrimView alloc] init];
    _permissionScrim.wantsLayer = YES;
    _permissionScrim.layer.cornerRadius = _webClip.cornerRadius;
    _permissionScrim.layer.maskedCorners = _webClip.layer.maskedCorners;
    XNPermissionPrompt* prompt = _permissionPrompt;
    _permissionScrim.onClick = ^{
      if (prompt.onScrimClick) {
        prompt.onScrimClick();
      }
    };
    [root addSubview:_permissionScrim positioned:NSWindowBelow relativeTo:_permissionPromptView];
    XNPinEdges(_permissionScrim, _webClip, NSEdgeInsetsZero);
  }
  [self repositionPermissionPrompt];
  [root layoutSubtreeIfNeeded];
  FadeIn(_permissionPromptView);
  if (_permissionUnfocused) {
    return;
  }
  [self.window makeFirstResponder:_permissionPromptView.allowButton ?: (NSView*)_permissionPromptView];
}

- (void)closePermissionBubble {
  if (!_permissionPromptView) {
    return;
  }
  NSResponder* focus = _permissionPromptView.window.firstResponder;
  if ([focus isKindOfClass:NSView.class] && [(NSView*)focus isDescendantOf:_permissionPromptView]) {
    [self.window makeFirstResponder:nil];
  }
  [_permissionPromptView removeFromSuperview];
  _permissionPromptView = nil;
  [_permissionScrim removeFromSuperview];
  _permissionScrim = nil;
  _permissionAnchor = {};
}

- (void)hidePermissionPrompt {
  [self closePermissionBubble];
  [_toolbar.omnibox clearPermissionChip];
  _permissionPrompt = nil;
}

#pragma mark Page modals

- (XNPermissionPromptView*)showPageModal:(XNPermissionPrompt*)prompt focus:(BOOL)focus {
  NSView* root = _chromeRootView;
  if (!root) {
    return nil;
  }
  [self closePermissionBubble];
  PageModal modal;
  modal.view = [[XNPermissionPromptView alloc] initWithPrompt:prompt];
  modal.anchor.attach(modal.view, root, _sidebar);
  modal.scrim = [[XNPermissionScrimView alloc] init];
  modal.scrim.translatesAutoresizingMaskIntoConstraints = NO;
  modal.scrim.layer.cornerRadius = _webClip.cornerRadius;
  if (prompt.installCard) {
    modal.scrim.layer.backgroundColor = XNRGBA(0, 0, 0, 0.45).CGColor;
  }
  modal.scrim.layer.maskedCorners = _webClip.layer.maskedCorners;
  [root addSubview:modal.scrim positioned:NSWindowBelow relativeTo:modal.view];
  modal.scrimLeading = [modal.scrim.leadingAnchor constraintEqualToAnchor:root.leadingAnchor];
  modal.scrimTop = [modal.scrim.topAnchor constraintEqualToAnchor:root.topAnchor];
  modal.scrimWidth = [modal.scrim.widthAnchor constraintEqualToConstant:0];
  modal.scrimHeight = [modal.scrim.heightAnchor constraintEqualToConstant:0];
  XNActivate(@[ modal.scrimLeading, modal.scrimTop, modal.scrimWidth, modal.scrimHeight ]);
  _pageModals.push_back(modal);
  [self repositionPageModals];
  [root layoutSubtreeIfNeeded];
  [self repositionPageModals];  // Now with the card's height.
  [root layoutSubtreeIfNeeded];
  FadeIn(modal.view);
  if (focus) {
    [self.window makeFirstResponder:modal.view.blockButton ?: (NSView*)modal.view];
  }
  return modal.view;
}

- (void)hidePageModal:(XNPermissionPromptView*)view {
  for (auto it = _pageModals.begin(); it != _pageModals.end(); ++it) {
    if (it->view != view) {
      continue;
    }
    NSResponder* focus = view.window.firstResponder;
    if ([focus isKindOfClass:NSView.class] && [(NSView*)focus isDescendantOf:view]) {
      [view.window makeFirstResponder:nil];
    }
    [view removeFromSuperview];
    [it->scrim removeFromSuperview];
    _pageModals.erase(it);
    break;
  }
  if (_pageModals.empty() && _permissionPrompt && !_permissionPrompt.quiet) {
    // Without the keyboard: the Return that just cancelled must not allow.
    _permissionUnfocused = YES;
    [self openPermissionBubble];
    _permissionUnfocused = NO;
  }
}

- (NSArray<XNPermissionPromptView*>*)pageModalViews {
  NSMutableArray<XNPermissionPromptView*>* views = [NSMutableArray array];
  for (const PageModal& modal : _pageModals) {
    [views addObject:modal.view];
  }
  return views;
}

// Centred at the top of its page (the install card: in its middle), inside
// the window.
- (void)repositionPageModals {
  NSView* root = _chromeRootView;
  if (!root || !self.window) {
    return;
  }
  for (PageModal& modal : _pageModals) {
    NSRect screen = modal.view.prompt.anchorRectInScreen
                        ? modal.view.prompt.anchorRectInScreen()
                        : NSZeroRect;
    NSRect page = NSIsEmptyRect(screen)
                      ? [root convertRect:_webClip.bounds fromView:_webClip]
                      : [root convertRect:[self.window convertRectFromScreen:screen]
                                 fromView:nil];
    const CGFloat top =
        root.isFlipped ? NSMinY(page) : NSHeight(root.bounds) - NSMaxY(page);
    XNSetConstantIfChanged(modal.scrimLeading, NSMinX(page));
    XNSetConstantIfChanged(modal.scrimTop, top);
    XNSetConstantIfChanged(modal.scrimWidth, NSWidth(page));
    XNSetConstantIfChanged(modal.scrimHeight, NSHeight(page));
    const NSSize size = NSHeight(modal.view.frame) > 0 ? modal.view.frame.size
                                                       : modal.view.fittingSize;
    const CGFloat x = NSMidX(page) - size.width / 2;
    const CGFloat offset =
        modal.view.prompt.installCard ? MAX(12, (NSHeight(page) - size.height) / 2) : 12;
    const CGFloat y = MIN(top + offset, NSHeight(root.bounds) - size.height - 8);
    modal.anchor.move(MAX(8, MIN(x, NSWidth(root.bounds) - size.width - 8)), MAX(8, y));
  }
}

- (void)repositionPermissionPrompt {
  [self repositionPageModals];
  if (!_permissionPromptView || !_permissionAnchor.top) {
    return;
  }
  NSView* root = _chromeRootView;
  NSView* anchor = _toolbar.omnibox.permissionChip.hidden
                       ? (NSView*)_toolbar.omnibox.securityButton
                       : (NSView*)_toolbar.omnibox.permissionChip;
  CGFloat left = 24, top = 48;
  if (anchor.window && !anchor.hiddenOrHasHiddenAncestor) {
    NSRect r = [root convertRect:anchor.bounds fromView:anchor];
    left = NSMinX(r) - 6;
    top = NSMaxY(r) + 10;
  }
  const CGFloat width = NSWidth(_permissionPromptView.frame) > 0
                            ? NSWidth(_permissionPromptView.frame)
                            : 320;
  left = MAX(8, MIN(left, NSWidth(root.bounds) - width - 8));
  NSRect element = _permissionPrompt.anchorRectInScreen
                       ? _permissionPrompt.anchorRectInScreen()
                       : NSZeroRect;
  if (!NSIsEmptyRect(element) && self.window) {
    // Element-anchored (Chromium's kNearElement placement): centred under
    // the element, else above it, inside the page; clamped to it otherwise.
    const NSSize size = NSWidth(_permissionPromptView.frame) > 0 ? _permissionPromptView.frame.size
                                                            : _permissionPromptView.fittingSize;
    const CGFloat gap = 8;
    NSRect e = [root convertRect:[self.window convertRectFromScreen:element] fromView:nil];
    NSRect page = _webClip.superview ? [root convertRect:_webClip.bounds fromView:_webClip]
                                     : root.bounds;
    // Top-down coordinates (constraints run from the root's top).
    auto topOf = [&](NSRect r) {
      return root.isFlipped ? NSMinY(r) : NSHeight(root.bounds) - NSMaxY(r);
    };
    auto bottomOf = [&](NSRect r) {
      return root.isFlipped ? NSMaxY(r) : NSHeight(root.bounds) - NSMinY(r);
    };
    const CGFloat pageTop = topOf(page), pageBottom = bottomOf(page);
    CGFloat x = NSMidX(e) - size.width / 2;
    if (x < NSMinX(page) + gap) {
      x = NSMinX(e);
    } else if (x + size.width > NSMaxX(page) - gap) {
      x = NSMaxX(e) - size.width;
    }
    x = MAX(NSMinX(page) + gap, MIN(x, NSMaxX(page) - size.width - gap));
    CGFloat y = bottomOf(e) + gap;
    if (y + size.height > pageBottom - gap) {
      const CGFloat above = topOf(e) - gap - size.height;
      y = above >= pageTop + gap ? above : MAX(pageTop + gap, pageBottom - gap - size.height);
    }
    left = MAX(8, x);
    top = MAX(pageTop, y);
  }
  _permissionAnchor.move(left, top);
}

#pragma mark Pathfinder popup

- (XNPathfinderPopupView*)showPathfinderSuggestion:(XNPathfinderSuggestion*)suggestion {
  [self hidePathfinderSuggestion];
  XNPathfinderPopupView* popup = [[XNPathfinderPopupView alloc] initWithSuggestion:suggestion];
  _pathfinderPopup = popup;
  _pfTab = _model.store.activeTab;
  _pfTabURL = _pfTab.url;
  NSView* root = _chromeRootView;
  _pathfinderAnchor.attach(popup, root, _sidebar);
  __weak XNBrowserWindowController* weakSelf = self;
  __weak XNPathfinderPopupView* weakPopup = popup;
  popup.onFinished = ^{
    XNBrowserWindowController* s = weakSelf;
    if (s && s->_pathfinderPopup == weakPopup) {
      [s removePathfinderPopup];
    }
  };
  [root layoutSubtreeIfNeeded];
  [self repositionPathfinderPopup];
  [root layoutSubtreeIfNeeded];
  if (_shellState.chromeMode == XNChromeModeBrowserFullscreen && !_shellState.toolbarRevealed) {
    [self setToolbarRevealed:YES];  // The pill hangs off the strip: keep it in view.
  }
  [self raisePointerShield];
  [popup animateIn];
  [popup startAutoDismiss];
  XNTourNoteAction(self.window, XNTourActionPathfinderShown);
  return popup;
}

- (void)removePathfinderPopup {
  XNPathfinderPopupView* popup = _pathfinderPopup;
  _pathfinderPopup = nil;
  _pathfinderAnchor = {};
  _pfTab = nil;
  _pfTabURL = nil;
  [popup removeFromSuperview];
  if (_shellState.chromeMode == XNChromeModeBrowserFullscreen) {
    [self updateToolbarRevealFromPointer];  // Conceals again unless the pointer is up there.
  }
}

- (void)hidePathfinderSuggestion {
  if (_pathfinderPopup) {
    XNPathfinderPopupView* popup = _pathfinderPopup;
    popup.onFinished = nil;
    [self removePathfinderPopup];
    [popup dismiss];
  }
}

- (void)handlePathfinderOutsideMouseDown:(NSEvent*)event {
  if (!_pathfinderPopup || event.window != self.window) {
    return;
  }
  NSPoint p = [_pathfinderPopup convertPoint:event.locationInWindow fromView:nil];
  if (!NSPointInRect(p, _pathfinderPopup.bounds)) {
    [_pathfinderPopup dismiss];
  }
}

- (void)repositionPathfinderPopup {
  if (!_pathfinderPopup || !_pathfinderAnchor.top) {
    return;
  }
  NSView* root = _chromeRootView;
  XNOmniboxView* anchor = _toolbar.omnibox;
  const CGFloat width = NSWidth(_pathfinderPopup.frame) > 0 ? NSWidth(_pathfinderPopup.frame) : 360;
  CGFloat left = (NSWidth(root.bounds) - width) / 2, top = 56;
  if (anchor.window && !anchor.hiddenOrHasHiddenAncestor) {
    NSRect r = [root convertRect:anchor.bounds fromView:anchor];
    left = NSMidX(r) - width / 2;
    top = NSMaxY(r) + 8;
  }
  left = MAX(8, MIN(left, NSWidth(root.bounds) - width - 8));
  _pathfinderAnchor.move(left, top);
}

#pragma mark Recently Archived

- (void)populateArchivedTabsMenu:(NSMenu*)menu {
  [menu removeAllItems];
  NSArray<XNTab*>* archived = _model.store.archivedTabs;
  if (archived.count == 0) {
    NSMenuItem* none = [[NSMenuItem alloc] initWithTitle:@"No Archived Tabs"
                                                  action:nil
                                           keyEquivalent:@""];
    none.enabled = NO;
    [menu addItem:none];
    return;
  }
  for (NSUInteger i = 0; i < archived.count; ++i) {
    NSMenuItem* item =
        [[NSMenuItem alloc] initWithTitle:archived[i].title
                                   action:@selector(reopenArchivedTab:)
                            keyEquivalent:@""];
    item.target = self;
    item.tag = i;
    item.representedObject = archived[i];
    item.toolTip = archived[i].url;
    [menu addItem:item];
  }
}

- (void)reopenArchivedTab:(NSMenuItem*)sender {
  [self dismissBubble];
  // The menu can outlive the archive snapshot (another window or Space).
  NSInteger index = sender.representedObject
      ? (NSInteger)[_model.store.archivedTabs indexOfObjectIdenticalTo:sender.representedObject]
      : sender.tag;
  if (index != NSNotFound) [_model restoreArchivedTabAtIndex:index];
}

#pragma mark Appearance and settings

// Gear menu: Appearance > Match System / Light / Dark.
- (void)chooseAppearance:(id)sender {
  XNApplyAppearance((XNAppearanceChoice)[sender tag]);
}

// The gear menu's Settings…, the toolbar gear and Cmd+,: Xenon's native
// Settings window (sidebar of sections; "Open Chromium Settings…" inside it
// still reaches chrome://settings).
- (void)showSettings:(id)sender {
  XNTourNoteAction(self.window, XNTourActionSettingsOpened);
  [[XNSettingsWindowController sharedController] showForModel:_model
                                                      section:XNSettingsSectionLastUsed
                                             relativeToWindow:self.window];
}

// The space menu's "Manage Spaces…": Settings on the pane that lists the
// Spaces (Appearance).
- (void)showSpacesSettings:(id)sender {
  [[XNSettingsWindowController sharedController] showForModel:_model
                                                      section:XNSettingsSectionSpaces
                                             relativeToWindow:self.window];
}

- (void)showProfilesSettings:(id)sender {
  [[XNSettingsWindowController sharedController] showForModel:_model
                                                      section:XNSettingsSectionProfiles
                                             relativeToWindow:self.window];
}

- (void)showLinksSettings:(id)sender {
  [[XNSettingsWindowController sharedController] showForModel:_model
                                                      section:XNSettingsSectionLinks
                                             relativeToWindow:self.window];
}

- (void)pathfinderSwitchProfile:(id)sender {
  [_pathfinderPopup performSwitch];
}

- (void)pathfinderDismissSuggestion:(id)sender {
  [_pathfinderPopup performNotNow];
}

#pragma mark Validation

- (BOOL)validateMenuItem:(NSMenuItem*)item {
  SEL action = item.action;
  if (action == @selector(chooseAppearance:)) {
    item.state = item.tag == XNCurrentAppearanceChoice()
                     ? NSControlStateValueOn
                     : NSControlStateValueOff;
    return YES;
  }
  XNTab* tab = _model.store.activeTab;
  if (action == @selector(goBack:)) {
    return tab.canGoBack;
  }
  if (action == @selector(goForward:)) {
    return tab.canGoForward;
  }
  if (action == @selector(reloadPage:) || action == @selector(bookmarkPage:)) {
    return tab && !tab.isNewTabPage;
  }
  if (action == @selector(selectTabByNumber:)) {
    return _model.store.space.tabs.count > 0;
  }
  if (action == @selector(togglePinTab:)) {
    item.title = tab.pinned ? @"Unpin Tab" : @"Pin Tab";
    return tab && !tab.isFavorite;
  }
  if (action == @selector(archiveTab:)) {
    return [_model.store canArchiveTab:tab];
  }
  if (action == @selector(newSpace:) || action == @selector(renameSpace:)) {
    return !self.privateWindow;
  }
  if (action == @selector(deleteSpace:)) {
    return [_model canDeleteSpace:_model.store.space];
  }
  if (action == @selector(selectSpaceByNumber:)) {
    BOOL valid = !self.privateWindow && (item.tag == 9 ||
                                         item.tag <= (NSInteger)_model.spaceList.spaces.count);
    // Only as many "Select Space n" items as there are spaces.
    item.hidden = item.tag != 9 && item.tag > (NSInteger)_model.spaceList.spaces.count;
    return valid;
  }
  if (action == @selector(selectNextSpace:)) {
    return _model.spaceList.currentSpaceIndex + 1 < (NSInteger)_model.spaceList.spaces.count;
  }
  if (action == @selector(selectPreviousSpace:)) {
    return _model.spaceList.currentSpaceIndex > 0;
  }
  if (action == @selector(toggleSidebar:)) {
    item.title = self.sidebarVisible ? @"Hide Sidebar" : @"Show Sidebar";
  }
  if (action == @selector(pathfinderSwitchProfile:)) {
    return _pathfinderPopup != nil && _pathfinderPopup.switchButton != nil;
  }
  if (action == @selector(pathfinderDismissSuggestion:)) {
    return _pathfinderPopup != nil;
  }
  if (action == @selector(showProfilesSettings:)) {
    return !self.privateWindow;
  }
  return YES;
}

#pragma mark NSWindowDelegate

- (void)windowWillEnterFullScreen:(NSNotification*)notification {
  _windowFullscreen = YES;
  [self updateFullscreenState];
}

- (void)syncRootFrame {
  if (_attached) {
    [(XNChromeHostView*)_chromeRootView syncToSuperview];
  }
}

- (void)windowDidEnterFullScreen:(NSNotification*)notification {
  [self syncRootFrame];
  _windowFullscreen = YES;
  [self updateFullscreenState];
  [self setStandardWindowButtonsHidden:_shellState.chromeMode != XNChromeModeContentFullscreen];
}

- (void)windowWillExitFullScreen:(NSNotification*)notification {
  _windowFullscreen = NO;
  [self updateFullscreenState];
}

- (void)windowDidExitFullScreen:(NSNotification*)notification {
  [self syncRootFrame];
  _windowFullscreen = [self isFullScreen];
  [self updateFullscreenState];
  [self updateChromeForSidebarState];
}

#pragma mark Fullscreen

- (XNChromeMode)chromeMode {
  return _shellState.chromeMode;
}

- (BOOL)isToolbarRevealed {
  return _shellState.toolbarRevealed;
}

- (void)updateFullscreenState {
  if (!_chromeRootView) {
    return;
  }
  BOOL content = _contentFullscreenProvider && _contentFullscreenProvider();
  [self applyChromeMode:content ? XNChromeModeContentFullscreen
                       : _windowFullscreen ? XNChromeModeBrowserFullscreen
                                           : XNChromeModeNormal];
}

// Switches the layout without animation: AppKit's fullscreen transition is
// the animation. Fullscreen never docks the sidebar; the shell state keeps the
// docked choice for the return.
- (void)applyChromeMode:(XNChromeMode)mode {
  if (mode == _shellState.chromeMode) {
    return;
  }
  _shellState.chromeMode = mode;
  const BOOL fullscreen = mode != XNChromeModeNormal;
  [self cancelConceal];
  if (mode == XNChromeModeContentFullscreen) {
    [self dismissCommandBar];
    [self dismissBubble];
    [_toolbar closePopover];
  }
  _shellState.toolbarRevealed = NO;
  _shellState.peeking = NO;
  [self layoutSidebarAnimated:NO];

  const CGFloat inset = fullscreen ? 0 : kInset;
  _webTrailing.constant = -inset;
  _webBottom.constant = -inset;
  if (fullscreen) {
    _webTopToToolbar.active = NO;
    _webTopToRoot.active = YES;
  } else {
    _webTopToRoot.active = NO;
    _webTopToToolbar.active = YES;
  }
  _toolbarTop.constant = fullscreen ? [self concealedToolbarTop] : kInset;
  // A full-width bar flush with the top edge in fullscreen.
  _toolbar.cornerRadius = fullscreen ? 0 : self.chromeCornerRadius;
  const CGFloat pageRadius = self.contentsCornerRadius;
  _web.cornerRadius = pageRadius;
  _webClip.cornerRadius = pageRadius;
  const BOOL pageOnly = mode == XNChromeModeContentFullscreen;
  _toolbar.hidden = pageOnly;
  _loadingBar.suppressed = pageOnly;
  _sidebar.hidden = pageOnly;
  _sidebarShadow.hidden = pageOnly;
  _topHotZone.hidden = mode != XNChromeModeBrowserFullscreen;
  [self updateChromeForSidebarState];
  if (mode == XNChromeModeBrowserFullscreen) {
    [self startFullscreenTracking];
  } else {
    [self stopFullscreenTracking];
  }
  [self syncRootFrame];
  [_chromeRootView layoutSubtreeIfNeeded];
  if (_attached) {
    // The radius changes even when the insets do not (browser <-> page
    // fullscreen): the host re-reads both.
    _reportedInsets = self.webContentsInsets;
    if (_onWebContentsInsetsChanged) {
      _onWebContentsInsetsChanged();
    }
  }
}

- (CGFloat)concealedToolbarTop {
  return -kXNToolbarHeight - 2;
}

// Where the revealed strip's top goes: right below the menu bar while it is
// revealed (fullscreen auto-hides it), else the top edge.
- (CGFloat)revealedToolbarTop {
  return std::round(_menuBarFraction * NSApp.mainMenu.menuBarHeight);
}

- (void)startFullscreenTracking {
  if (!_menuBarHandler) {
    const EventTypeSpec specs[] = {
        {kEventClassMenu, kMenuBarRevealEventKind},
        {kEventClassMenu, kEventMenuBarShown},
        {kEventClassMenu, kEventMenuBarHidden},
    };
    InstallApplicationEventHandler(NewEventHandlerUPP(&XNMenuBarRevealHandler),
                                   std::size(specs), specs,
                                   (__bridge void*)self, &_menuBarHandler);
  }
}

- (void)stopFullscreenTracking {
  if (_menuBarHandler) {
    RemoveEventHandler(_menuBarHandler);
    _menuBarHandler = nullptr;
  }
  _menuBarFraction = 0;
  [self cancelConceal];
}

- (void)menuBarRevealChanged:(CGFloat)fraction {
  if (_shellState.chromeMode != XNChromeModeBrowserFullscreen || !self.window.onActiveSpace) {
    return;
  }
  _menuBarFraction = fraction;
  if (_shellState.toolbarRevealed) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _toolbarTop.constant = [self revealedToolbarTop];
    [_chromeRootView layoutSubtreeIfNeeded];
    [CATransaction commit];
    [CATransaction flush];  // AppKit animates the menu bar in a nested loop.
  }
}

// Keeps the revealed strip while its own UI is open, or while the pointer
// is in a bubble anchored at it (page info, extension popups: child
// windows). Other child windows (the exit-fullscreen hint) do not count.
- (BOOL)stripHasOpenUIAtScreenPoint:(NSPoint)screenPoint {
  if (_commandBar || _overlay || _toolbar.popover.shown || _pathfinderPopup) {
    return YES;
  }
  for (NSWindow* child in self.window.childWindows) {
    if (child.visible && child.alphaValue > 0 &&
        ![NSStringFromClass(child.class) containsString:@"FullScreen"] &&
        NSPointInRect(screenPoint, child.frame)) {
      return YES;
    }
  }
  return NO;
}

- (NSPoint)revealPointer {
  if (!std::isnan(XNBoxView.testPointerLocationInWindow.x)) {
    return XNBoxView.testPointerLocationInWindow;
  }
  return [self.window convertPointFromScreen:NSEvent.mouseLocation];
}

// The revealed strip stays while the pointer is over the menu bar + strip
// (plus a little slack) or the strip's UI is open.
- (BOOL)pointerKeepsReveal:(NSPoint)p {
  NSView* root = _chromeRootView;
  const NSRect rootRect = [root convertRect:root.bounds toView:nil];
  const BOOL inColumn = p.x >= NSMinX(rootRect) && p.x <= NSMaxX(rootRect);
  const CGFloat stripBottom = NSMaxY(rootRect) - [self revealedToolbarTop] -
                              kXNToolbarHeight - kRevealSlack;
  return (inColumn && p.y >= stripBottom) ||
         [self stripHasOpenUIAtScreenPoint:[self.window convertPointToScreen:p]];
}

- (void)updateToolbarRevealFromPointer {
  [self updateToolbarRevealAt:[self revealPointer]];
}

- (void)updateToolbarRevealAt:(NSPoint)p {
  if (_shellState.chromeMode != XNChromeModeBrowserFullscreen) {
    return;
  }
  NSWindow* window = self.window;
  if (std::isnan(XNBoxView.testPointerLocationInWindow.x) &&
      (!window.onActiveSpace ||
       !NSMouseInRect([window convertPointToScreen:p], window.screen.frame, NO))) {
    return;  // The pointer is on another screen / space.
  }
  NSView* root = _chromeRootView;
  const NSRect rootRect = [root convertRect:root.bounds toView:nil];
  if (!_shellState.toolbarRevealed) {
    if (p.x >= NSMinX(rootRect) && p.x <= NSMaxX(rootRect) &&
        p.y >= NSMaxY(rootRect) - kTopHotZoneHeight) {
      [self setToolbarRevealed:YES];
    }
    return;
  }
  if ([self pointerKeepsReveal:p]) {
    [self cancelConceal];
    const CGFloat want = [self revealedToolbarTop];
    if (std::fabs(_toolbarTop.constant - want) > 0.5) {
      [self animateToolbarTop:want duration:kRevealDuration];
    }
  } else if (!_concealPending) {
    _concealPending = YES;
    [self performSelector:@selector(concealToolbar)
               withObject:nil
               afterDelay:kConcealDelay];
  }
}

- (void)cancelConceal {
  if (_concealPending) {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(concealToolbar)
                                               object:nil];
    _concealPending = NO;
  }
}

- (void)concealToolbar {
  _concealPending = NO;
  if (_shellState.chromeMode != XNChromeModeBrowserFullscreen ||
      [self pointerKeepsReveal:[self revealPointer]]) {
    return;  // Came back meanwhile.
  }
  [self setToolbarRevealed:NO];
}

- (void)setToolbarRevealed:(BOOL)revealed {
  if (_shellState.toolbarRevealed == revealed) {
    return;
  }
  _shellState.toolbarRevealed = revealed;
  [self updateClickThrough];
  [self updatePointerWatch];
  [self cancelConceal];
  [self animateToolbarTop:revealed ? [self revealedToolbarTop]
                                   : [self concealedToolbarTop]
                 duration:revealed ? kRevealDuration : kConcealDuration];
}

// Safari / Arc style: decelerating slide in, quicker accelerating slide out.
- (void)animateToolbarTop:(CGFloat)top duration:(NSTimeInterval)duration {
  const BOOL in = top > _toolbarTop.constant;
  CAMediaTimingFunction* curve =
      in ? [CAMediaTimingFunction functionWithControlPoints:0.16:1:0.3:1]
         : [CAMediaTimingFunction functionWithControlPoints:0.4:0:1:1];
  [NSAnimationContext
      runAnimationGroup:^(NSAnimationContext* context) {
        context.duration = duration;
        context.timingFunction = curve;
        context.allowsImplicitAnimation = YES;
        self->_toolbarTop.animator.constant = top;
        [self->_chromeRootView layoutSubtreeIfNeeded];
      }
      completionHandler:nil];
}

- (void)windowDidResize:(NSNotification*)notification {
  [self syncRootFrame];
  [self repositionPermissionPrompt];
  [self repositionPathfinderPopup];
  if (!self.sidebarVisible && !_shellState.peeking) {
    [self positionFloatingToggle];
  }
}

@end
