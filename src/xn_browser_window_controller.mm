// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"

#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_find_bar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_mock_page_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {

// 8pt from the window edge to the sidebar and web contents, and 8pt between
// them. Corner radius is the window's (read at runtime) minus the inset, so
// the corners are concentric with the window's.
constexpr CGFloat kInset = 8;  // == kXNChromeInset.
constexpr CGFloat kFindBarMargin = 14;  // Find bar to the page's right edge.
constexpr CGFloat kMinChromeRadius = 4;
constexpr CGFloat kHotZoneWidth = 8;
constexpr NSTimeInterval kSidebarToggleDuration = 0.25;
constexpr NSTimeInterval kSidebarPeekDuration = 0.25;
constexpr CGFloat kFloatingToggleSize = 24;
// Browser fullscreen: the strip slides in when the pointer is this close to
// the top edge, and stays while it is over the strip (plus this slack).
constexpr CGFloat kTopHotZoneHeight = 4;
constexpr CGFloat kRevealSlack = 10;
// A peeked sidebar stays open while the pointer is within this distance to
// the right of its edge.
constexpr CGFloat kPeekKeepOpenMargin = 50;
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
  NSRect b = self.bounds;
  CGFloat pad = 60;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _shadow.frame = NSInsetRect(b, -pad, -pad);
  CGRect local = CGRectMake(pad, pad, NSWidth(b), NSHeight(b));
  CGPathRef round =
      CGPathCreateWithRoundedRect(local, _cornerRadius, _cornerRadius, nullptr);
  CGMutablePathRef outside = CGPathCreateMutable();
  CGPathAddRect(outside, nullptr, _shadow.bounds);
  CGPathAddPath(outside, nullptr, round);
  CAShapeLayer* mask = [CAShapeLayer layer];
  mask.frame = _shadow.bounds;
  mask.path = outside;
  mask.fillRule = kCAFillRuleEvenOdd;
  _shadow.mask = mask;
  _shadow.shadowPath = round;
  _shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.28].CGColor;
  _shadow.shadowOpacity = 1;
  _shadow.shadowRadius = 18;
  _shadow.shadowOffset = CGSizeMake(4, 0);
  [CATransaction commit];
  CGPathRelease(round);
  CGPathRelease(outside);
}
@end

// Soft colour pools over the plain backdrop (no space background), where the
// sidebar and the strip sit: something for their Liquid Glass to blur and
// refract, like a wallpaper behind a Finder sidebar. Light pastels or deep
// tones per appearance; never takes clicks.
@interface XNBackdropWashView : NSView
@end

@implementation XNBackdropWashView {
  NSArray<CAGradientLayer*>* _pools;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawNever;
    NSMutableArray* pools = [NSMutableArray array];
    // Top-left (under the sidebar's top), top-right (the strip), bottom-left.
    const CGPoint centers[3] = {{0.06, 0.96}, {0.82, 1.0}, {0.04, 0.08}};
    for (int i = 0; i < 3; ++i) {
      CAGradientLayer* g = [CAGradientLayer layer];
      g.type = kCAGradientLayerRadial;
      g.locations = @[ @0, @0.5, @1 ];
      g.startPoint = centers[i];
      g.endPoint = CGPointMake(centers[i].x + 0.75, centers[i].y + 0.75);
      [self.layer addSublayer:g];
      [pools addObject:g];
    }
    _pools = pools;
    [self applyColors];
  }
  return self;
}
- (BOOL)isFlipped {
  return NO;
}
- (NSView*)hitTest:(NSPoint)point {
  return nil;
}
- (void)applyColors {
  const BOOL dark = XNIsDarkAppearance(self.effectiveAppearance);
  NSArray<NSColor*>* colors =
      dark ? @[ XNRGBA(72, 92, 160, 0.42), XNRGBA(122, 74, 128, 0.34),
                XNRGBA(46, 112, 112, 0.30) ]
           : @[ XNRGBA(170, 192, 240, 0.55), XNRGBA(232, 186, 216, 0.45),
                XNRGBA(178, 224, 212, 0.45) ];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSUInteger i = 0; i < _pools.count; ++i) {
    NSColor* c = colors[i];
    _pools[i].colors = @[
      (id)c.CGColor,
      (id)[c colorWithAlphaComponent:c.alphaComponent * 0.45].CGColor,
      (id)[c colorWithAlphaComponent:0].CGColor
    ];
  }
  [CATransaction commit];
}
- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self applyColors];
}
- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (CALayer* l in _pools) {
    l.frame = self.layer.bounds;
  }
  [CATransaction commit];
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
@end

@implementation XNBackdropView {
  CAShapeLayer* _mask;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _mask = [CAShapeLayer layer];
    _mask.fillRule = kCAFillRuleEvenOdd;
    self.layer.mask = _mask;
  }
  return self;
}
- (void)setHoleRect:(NSRect)rect {
  _holeRect = rect;
  self.needsLayout = YES;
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
  CGMutablePathRef path = CGPathCreateMutable();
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
  }
  _mask.path = path;
  CGPathRelease(path);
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
  if (event.type == NSEventTypeScrollWheel) {
    // Events built from CGEvents (tests) carry screen coordinates, no window.
    BOOL synthetic = event.windowNumber == 0;
    NSPoint p = synthetic ? [self convertPointFromScreen:event.locationInWindow]
                          : event.locationInWindow;
    if (_scrollInterceptor && _scrollInterceptor(event, p)) {
      return;
    }
    if (synthetic) {
      [[self.contentView.superview hitTest:p] scrollWheel:event];
      return;
    }
  }
  [super sendEvent:event];
}
@end

// Topmost subview of Chromium's contentView: it only exists to make
// [contentView hitTest:] answer "not the page" over the visible sidebar (see
// -installPointerShield). Real events never reach it: the window hit-tests
// from the frame view, where the Xenon host is above this.
@interface XNPointerShieldView : NSView
@property(nonatomic, copy) BOOL (^ownsPoint)(NSPoint windowPoint);
@end

@implementation XNPointerShieldView
- (NSView*)hitTest:(NSPoint)point {
  NSPoint inWindow = [self.superview convertPoint:point toView:nil];
  return (_ownsPoint && _ownsPoint(inWindow)) ? self : nil;
}
@end

@interface XNBrowserWindowController () <NSWindowDelegate>
- (void)menuBarRevealChanged:(CGFloat)fraction;
@end

@implementation XNBrowserWindowController {
  // The view every Xenon view lives in: the window's contentView standalone,
  // an XNChromeHostView above Chromium's contentView when attached.
  NSView* _root;
  NSPopover* _customizePopover;
  id _customizeMonitor;  // Local mouse-down monitor: outside click = Done.
  XNCustomizeSpacePanel* _customizePanel;
  XNSpace* _customizeSpace;  // The space the popover edits.
  NSAlert* _deleteSpaceAlert;  // The confirmation sheet while it is up.
  NSAlert* _spaceCreationAlert;     // The New Space sheet while it is up.
  XNNewSpaceForm* _spaceCreationForm;
  BOOL _attached;
  __weak NSWindow* _hostWindow;
  __weak NSView* _chromiumContent;  // Shared window member; else nil.
  XNBackdropView* _backdropHole;  // Attached only.
  id _eventMonitor;               // Attached only.
  BOOL _sidebarSliding;           // The sidebar slide / fade is running.
  NSUInteger _slideGeneration;
  NSView* _pointerShield;         // Attached only: see -installPointerShield.

  NSMutableArray<id>* _windowObservers;
  NSResponder* _savedNextResponder;
  NSEdgeInsets _reportedInsets;
  XNBoxView* _web;          // Shadow + rounded frame.
  XNBoxView* _webClip;      // Clips page content to r=12.
  XNLoadingBarView* _loadingBar;  // Inside the strip, along its bottom edge.
  XNMockPageView* _page;
  XNBoxView* _emptyState;   // No shown tab: the space background, no page.
  XNGlassView* _emptyGlass;  // Same glass as the sidebar and the strip.
  BOOL _emptyShown;          // Logical state (the fade may still run).
  NSUInteger _emptyFadeGeneration;
  NSLayoutConstraint* _sidebarLeading;
  NSLayoutConstraint* _webLeading;
  NSLayoutConstraint* _floatLeading;
  NSLayoutConstraint* _floatCenterY;
  XNPeekHotZoneView* _hotZone;
  XNIconButton* _floatToggle;
  BOOL _peeking;
  BOOL _peekLeftExit;  // Pointer left through the left edge: stay open.
  BOOL _hidePending;
  XNBubbleOverlayView* _overlay;
  XNFindBarView* _findBar;
  NSLayoutConstraint* _findBarTrailing;
  XNPermissionPrompt* _permissionPrompt;
  XNPermissionPromptView* _permissionBubble;
  NSLayoutConstraint* _permissionTop;
  NSLayoutConstraint* _permissionLeading;
  XNCommandBar* _commandBar;
  XNPathfinderPopupView* _pfPopup;
  NSLayoutConstraint* _pfTop;
  NSLayoutConstraint* _pfLeading;
  id _pfMonitor;
  id _pfModelObserver;
  XNTab* _pfTab;
  NSString* _pfTabURL;
  XNSidebarShadowView* _sidebarShadow;
  // The real titlebar traffic lights, captured before the sidebar adds its
  // own: once the sidebar's buttons are in the window,
  // -standardWindowButton: may return THOSE, and hiding them made the
  // traffic lights vanish from the peeking sidebar.
  NSArray<NSButton*>* _titlebarButtons;
  // Fullscreen (see XNChromeMode).
  XNChromeMode _mode;
  BOOL _windowFullscreen;       // Between will-enter and will-exit.
  BOOL _sidebarVisibleBeforeFullscreen;
  // YES while a settings change is being applied (the sidebar toggle must not
  // write the setting back).
  BOOL _applyingSettings;
  BOOL _toolbarRevealed;
  BOOL _concealPending;
  CGFloat _menuBarFraction;     // Fullscreen menu bar reveal, 0...1.
  EventHandlerRef _menuBarHandler;
  NSTimer* _revealPoll;
  NSTimer* _watchTimer;   // 10Hz, only while peeking or revealed.
  id _watchMonitor;       // Local mouse-moved / dragged monitor, same span.
  NSLayoutConstraint* _toolbarTop;
  NSLayoutConstraint* _webTopToToolbar;
  NSLayoutConstraint* _webTopToRoot;
  NSLayoutConstraint* _webTrailing;
  NSLayoutConstraint* _webBottom;
  XNPeekHotZoneView* _topHotZone;
  XNBoxView* _tint;
  XNSpaceBackgroundView* _spaceBackground;
  NSUInteger _washHideToken;
  XNSpaceBackgroundView* _blendOverlay;  // Swipe blend: the neighbour's background.
  BOOL _blendActive;  // A swipe blend is showing (progress > 0).
  NSString* _spaceBackgroundSpace;  // Space the background was last shown for.
  XNBackdropWashView* _wash;
  NSView* _backdropBase;
  // Model notifications are merged into one reload per run-loop pass (see
  // -scheduleReload).
  BOOL _reloadPending;
  BOOL _fullReloadPending;
  NSMutableOrderedSet<XNTab*>* _pendingTabs;
  CFRunLoopObserverRef _reloadObserver;
  NSUInteger _reloadFlushCount;
}

static Class gWindowClass;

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
    _sidebarVisible = YES;
    [self captureTitlebarButtons];
    window.delegate = self;
    [self buildViews];
  if ([self.window isKindOfClass:XNBrowserWindow.class]) {
    __weak XNBrowserWindowController* weakSelf = self;
    ((XNBrowserWindow*)self.window).scrollInterceptor =
        ^BOOL(NSEvent* e, NSPoint p) {
          XNSidebarView* sb = weakSelf.sidebar;
          if (!sb || sb.hidden || !sb.superview) return NO;
          NSPoint local = [sb convertPoint:p fromView:nil];
          if (!NSPointInRect(local, sb.bounds)) return NO;
          return [sb handleSpaceSwipeScrollEvent:e];
        };
    ((XNBrowserWindow*)self.window).eventInterceptor = ^BOOL(NSEvent* e) {
      if ([weakSelf.sidebar handleTabDragEvent:e]) {
        return YES;
      }
      // Settings > Shortcuts (same as the attached event monitor).
      return e.type == NSEventTypeKeyDown && XNShortcutPerformKeyEvent(e);
    };
  }
    [self setStandardWindowButtonsHidden:YES];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(modelDidChange:)
               name:XNSpaceStoreDidChangeNotification
             object:model];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(modelTabsDidChange:)
               name:XNSpaceStoreTabsDidChangeNotification
             object:model];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(modelLoadProgressChanged:)
               name:XNSpaceStoreLoadProgressDidChangeNotification
             object:model];
    [self installSettingsObservation];
    [self reload];
    [window center];
  }
  return self;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model
             attachedToWindow:(NSWindow*)window {
  return [self initWithModel:model attachedToWindow:window contentView:nil];
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model
             attachedToWindow:(NSWindow*)window
                  contentView:(NSView*)contentView {
  // No window: the host owns |window|; -window is overridden below.
  if ((self = [super initWithWindow:nil])) {
    _model = model;
    _attached = YES;
    _hostWindow = window;
    _chromiumContent = contentView;
    _sidebarVisible = YES;
    _windowObservers = [NSMutableArray array];
    [self captureTitlebarButtons];
    [self buildViews];
    if (contentView) {
      // A Space member of a shared window: hidden until its host shows it
      // (else its backdrop showed through the shown Space's page hole for
      // the frames between being built and joining the host).
      _root.hidden = YES;
      _memberHidden = YES;
    }
    [self installAttachedObservers];
    [self setStandardWindowButtonsHidden:YES];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(modelDidChange:)
               name:XNSpaceStoreDidChangeNotification
             object:model];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(modelTabsDidChange:)
               name:XNSpaceStoreTabsDidChangeNotification
             object:model];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(modelLoadProgressChanged:)
               name:XNSpaceStoreLoadProgressDidChangeNotification
             object:model];
    [self installSettingsObservation];
    [self reload];
  }
  return self;
}

- (NSWindow*)window {
  return _attached ? _hostWindow : [super window];
}

- (BOOL)isAttached {
  return _attached;
}

- (NSView*)chromiumContentView {
  return _chromiumContent ?: self.window.contentView;
}

- (NSView*)chromeRootView {
  return _root;
}

- (void)setMemberHidden:(BOOL)hidden {
  _memberHidden = hidden;
  _root.hidden = hidden;
  if (hidden) {
    [self dismissCommandBar];
  }
  // Only the shown Space's controller is in the window's responder chain:
  // nil-targeted Xenon menu actions (gear menu) and their validation reach
  // it, never a hidden Space's.
  if (_attached && _root) {
    NSWindow* window = self.window;
    NSResponder* before = nil;
    for (NSResponder* r = window; r; r = r.nextResponder) {
      if (r.nextResponder == self) {
        before = r;
        break;
      }
    }
    if (hidden && before) {
      before.nextResponder = self.nextResponder;
      self.nextResponder = nil;
    } else if (!hidden && !before && window) {
      self.nextResponder = window.nextResponder;
      window.nextResponder = self;
    }
  }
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
  if (_mode != XNChromeModeNormal) {
    return NSEdgeInsetsZero;  // Edge to edge; the strip overlays the page.
  }
  // The page starts below the toolbar strip.
  return NSEdgeInsetsMake(kInset + kXNToolbarHeight, _webLeading.constant,
                          -_webBottom.constant, -_webTrailing.constant);
}

// The titlebar's own traffic lights, captured before the sidebar adds its
// own (see |_titlebarButtons|).
- (void)captureTitlebarButtons {
  NSWindow* window = self.window;
  // A window shared by several Spaces: the first member captures the real
  // titlebar buttons; later ones find another member's sidebar buttons through
  // -standardWindowButton: and must never hide those (a hidden Space's
  // controller hid the shown Space's traffic lights), so they reuse the first
  // capture.
  static const char kSharedTitlebarButtonsKey = 0;
  NSArray<NSButton*>* shared =
      _attached ? objc_getAssociatedObject(window, &kSharedTitlebarButtonsKey) : nil;
  if (shared) {
    _titlebarButtons = shared;
    return;
  }
  NSMutableArray* titlebarButtons = [NSMutableArray array];
  for (NSWindowButton b :
       {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
    if (NSButton* button = [window standardWindowButton:b]) {
      [titlebarButtons addObject:button];
    }
  }
  _titlebarButtons = titlebarButtons;
  if (_attached) {
    objc_setAssociatedObject(window, &kSharedTitlebarButtonsKey, titlebarButtons,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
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
  observe(NSWindowWillEnterFullScreenNotification,
          @selector(windowWillEnterFullScreen:));
  observe(NSWindowDidEnterFullScreenNotification,
          @selector(windowDidEnterFullScreen:));
  observe(NSWindowWillExitFullScreenNotification,
          @selector(windowWillExitFullScreen:));
  observe(NSWindowDidExitFullScreenNotification,
          @selector(windowDidExitFullScreen:));

  NSEventMask mask = NSEventMaskScrollWheel | NSEventMaskLeftMouseDown |
                     NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp |
                     NSEventMaskKeyDown | NSEventMaskKeyUp;
  _eventMonitor = [NSEvent
      addLocalMonitorForEventsMatchingMask:mask
                                   handler:^NSEvent*(NSEvent* event) {
                                     XNBrowserWindowController* strongSelf = weakSelf;
                                     if (!strongSelf || strongSelf->_memberHidden ||
                                         event.window != strongSelf.window) {
                                       return event;
                                     }
                                     return [strongSelf interceptEvent:event]
                                                ? nil
                                                : event;
                                   }];

  [self installPointerShield];

  _savedNextResponder = window.nextResponder;
  self.nextResponder = _savedNextResponder;
  window.nextResponder = self;
}

// Same routing as XNBrowserWindow -sendEvent: (standalone).
- (BOOL)interceptEvent:(NSEvent*)event {
  if ([_sidebar handleTabDragEvent:event]) {
    return YES;
  }
  if (_pfPopup && event.type == NSEventTypeKeyDown &&
      !(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                               NSEventModifierFlagOption))) {
    if (event.keyCode == 53) {  // Esc.
      [_pfPopup dismiss];
      return YES;
    }
    NSResponder* r = self.window.firstResponder;
    const BOOL inPage = r && ([NSStringFromClass(r.class) containsString:@"RenderWidgetHostView"] ||
                              [r isKindOfClass:NSText.class]);
    if ((event.keyCode == 36 || event.keyCode == 76) && !inPage &&
        (_pfPopup.switchButton || _pfPopup.undoButton)) {
      [_pfPopup keyDown:event];
      return YES;
    }
  }
  // Settings > Shortcuts: a binding with Xenon priority runs before the
  // page sees the keys (Toggle Sidebar, Spaces, rebound commands...).
  if (event.type == NSEventTypeKeyDown && XNShortcutPerformKeyEvent(event)) {
    return YES;
  }
  if (event.type == NSEventTypeScrollWheel && !_sidebar.hidden &&
      _sidebar.superview) {
    NSPoint local = [_sidebar convertPoint:event.locationInWindow fromView:nil];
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

- (BOOL)sidebarOwnsPointerAtWindowPoint:(NSPoint)p {
  // Pathfinder's popup floats over the page: it owns the pointer too.
  if (_pfPopup.superview && !_pfPopup.hidden &&
      NSPointInRect([_pfPopup convertPoint:p fromView:nil], _pfPopup.bounds)) {
    return YES;
  }
  // The empty state covers the (hidden) page: it owns the pointer too.
  if (!_emptyState.hidden && _emptyState.superview &&
      NSPointInRect([_emptyState convertPoint:p fromView:nil], _emptyState.bounds)) {
    return YES;
  }
  if (_sidebar.clickThrough || _sidebar.hidden || !_sidebar.superview) {
    return NO;
  }
  return NSPointInRect([_sidebar convertPoint:p fromView:nil], _sidebar.bounds);
}

- (void)installPointerShield {
  if (!_attached || _pointerShield) {
    return;
  }
  NSView* content = self.chromiumContentView;
  XNPointerShieldView* shield = [[XNPointerShieldView alloc] initWithFrame:content.bounds];
  shield.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  __weak XNBrowserWindowController* weakSelf = self;
  shield.ownsPoint = ^BOOL(NSPoint windowPoint) {
    return [weakSelf sidebarOwnsPointerAtWindowPoint:windowPoint];
  };
  [content addSubview:shield positioned:NSWindowAbove relativeTo:nil];
  _pointerShield = shield;
}

// Keeps the shield above the page (Chromium may add views above it later).
- (void)raisePointerShield {
  NSView* shield = _pointerShield;
  NSView* content = self.chromiumContentView;
  if (shield && shield.superview == content && content.subviews.lastObject != shield) {
    [content addSubview:shield positioned:NSWindowAbove relativeTo:nil];
  }
}

- (void)detach {
  if (!_attached || !_root) {
    return;
  }
  [self dismissCommandBar];
  [self dismissBubble];
  [self hidePermissionPrompt];
  [self hidePathfinderSuggestion];
  [_findBar removeFromSuperview];
  _findBar = nil;
  [self cancelPeekHide];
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
  NSWindow* window = self.window;
  // Several controllers share a window's responder chain in a shared window:
  // unlink this one wherever it sits.
  for (NSResponder* r = window; r; r = r.nextResponder) {
    if (r.nextResponder == self) {
      r.nextResponder = self.nextResponder;
      break;
    }
  }
  self.nextResponder = nil;
  _savedNextResponder = nil;
  if (!_chromiumContent) {
    // Its own window (a private one). A Space's window is Xenon's host, whose
    // titlebar buttons stay hidden.
    [self setStandardWindowButtonsHidden:NO];
  }
  ((XNChromeHostView*)_root).onLayout = nil;
  [_root removeFromSuperview];
  _root = nil;
  _onWebContentsInsetsChanged = nil;
}

// The backdrop hole shows the page; closed while the empty state shows (the
// window backdrop is the empty panel's background).
- (void)updateBackdropHole {
  _backdropHole.holeRect = (_emptyShown || _pageHoleClosed) ? NSZeroRect : _web.frame;
  _backdropHole.holeRadius = self.contentsCornerRadius;
}

// Attached mode: keeps the backdrop hole on the web contents and tells the
// host when the web contents area moved.
- (void)rootDidLayout {
  [self repositionPermissionPrompt];
  [self updateBackdropHole];
  // Chromium may show its titlebar buttons again (fullscreen, frame updates).
  // Page fullscreen keeps AppKit's own titlebar reveal (as Chromium does).
  [self setStandardWindowButtonsHidden:_mode != XNChromeModeContentFullscreen];
  NSEdgeInsets insets = self.webContentsInsets;
  if (!NSEdgeInsetsEqual(insets, _reportedInsets)) {
    _reportedInsets = insets;
    if (_onWebContentsInsetsChanged) {
      _onWebContentsInsetsChanged();
    }
  }
}

- (void)dealloc {
  if (_reloadObserver) {
    CFRunLoopObserverInvalidate(_reloadObserver);
    CFRelease(_reloadObserver);
    _reloadObserver = nullptr;
  }
  [self removeCustomizeMonitor];
  [self detach];
  [self stopFullscreenTracking];
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark Views

- (void)buildViews {
  NSView* root;
  NSView* backdropParent;
  __weak XNBrowserWindowController* weakSelf = self;
  if (_attached) {
    NSView* content = self.chromiumContentView;
    NSView* frameView = content.superview ?: content;
    XNChromeHostView* host = [[XNChromeHostView alloc] initWithFrame:frameView.bounds];
    host.onLayout = ^{
      [weakSelf rootDidLayout];
    };
    [frameView addSubview:host positioned:NSWindowAbove relativeTo:content];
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
  _root = root;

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
  _backdropBase = backdrop;

  // The current space's background (colour / gradient / pattern), under the
  // tint; the tint is hidden while a space has one.
  _spaceBackground = [[XNSpaceBackgroundView alloc] init];
  [backdropParent addSubview:_spaceBackground];
  XNPinEdges(_spaceBackground, backdropParent, NSEdgeInsetsZero);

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
  _sidebar.onSpaceSwipeProgress = ^(NSInteger from, NSInteger to, CGFloat progress) {
    XNBrowserWindowController* me = weakSelf;
    [me blendSpaceFrom:from to:to progress:progress];
    id<XNBrowserModelProtocol> model = me.model;
    if ([model respondsToSelector:@selector(spaceSlideFromIndex:toIndex:progress:)]) {
      [model spaceSlideFromIndex:from toIndex:to progress:progress];
    }
  };
  _sidebar.onSpaceSlideCommitted = ^(NSInteger index) {
    id<XNBrowserModelProtocol> model = weakSelf.model;
    if ([model respondsToSelector:@selector(spaceSlideCommittedToIndex:)]) {
      [model spaceSlideCommittedToIndex:index];
    }
  };
  _sidebar.onSpaceSlideNearEnd = ^(NSInteger index) {
    id<XNBrowserModelProtocol> model = weakSelf.model;
    if ([model respondsToSelector:@selector(spaceSlideNearlyLandedAtIndex:)]) {
      [model spaceSlideNearlyLandedAtIndex:index];
    }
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
  _emptyGlass.translatesAutoresizingMaskIntoConstraints = NO;
  [_emptyState addSubview:_emptyGlass];
  XNActivate(@[
    [_emptyGlass.leadingAnchor constraintEqualToAnchor:_emptyState.leadingAnchor],
    [_emptyGlass.trailingAnchor constraintEqualToAnchor:_emptyState.trailingAnchor],
    [_emptyGlass.topAnchor constraintEqualToAnchor:_emptyState.topAnchor constant:-radius],
    [_emptyGlass.bottomAnchor constraintEqualToAnchor:_emptyState.bottomAnchor],
  ]);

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
  _sidebarShadow.translatesAutoresizingMaskIntoConstraints = NO;
  _sidebarShadow.cornerRadius = radius;
  _sidebarShadow.alphaValue = 0;
  [root addSubview:_sidebarShadow positioned:NSWindowAbove relativeTo:_toolbar];
  [root addSubview:_sidebar positioned:NSWindowAbove relativeTo:_sidebarShadow];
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

  _sidebarLeading = [_sidebar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor
                                                           constant:kInset];
  // The web contents do not follow the sidebar: peeking must not reflow them.
  _webLeading = [_web.leadingAnchor constraintEqualToAnchor:root.leadingAnchor
                                                   constant:kInset * 2 +
                                                            kXNSidebarWidth];
  _webTrailing = [_web.trailingAnchor constraintEqualToAnchor:root.trailingAnchor
                                                     constant:-kInset];
  _webBottom = [_web.bottomAnchor constraintEqualToAnchor:root.bottomAnchor
                                                 constant:-kInset];
  _webTopToToolbar = [_web.topAnchor constraintEqualToAnchor:_toolbar.bottomAnchor];
  // Fullscreen: the page starts at the top edge; the strip overlays it.
  _webTopToRoot = [_web.topAnchor constraintEqualToAnchor:root.topAnchor];
  _toolbarTop = [_toolbar.topAnchor constraintEqualToAnchor:root.topAnchor
                                                   constant:kInset];
  XNActivate(@[
    _sidebarLeading,
    [_sidebar.topAnchor constraintEqualToAnchor:root.topAnchor constant:kInset],
    [_sidebar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor
                                          constant:-kInset],
    [_sidebar.widthAnchor constraintEqualToConstant:kXNSidebarWidth],

    _webLeading,
    [_sidebarShadow.leadingAnchor constraintEqualToAnchor:_sidebar.leadingAnchor],
    [_sidebarShadow.trailingAnchor constraintEqualToAnchor:_sidebar.trailingAnchor],
    [_sidebarShadow.topAnchor constraintEqualToAnchor:_sidebar.topAnchor],
    [_sidebarShadow.bottomAnchor constraintEqualToAnchor:_sidebar.bottomAnchor],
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

- (XNSpaceBackgroundView*)spaceBackgroundView {
  return _spaceBackground;
}

- (NSView*)backdropWashView {
  return _wash;
}

- (NSView*)backdropBaseView {
  return _backdropBase;
}

// The loading bar takes the first colour of a Space (nil: default accent).
- (NSColor*)loadingBarColorOfSpaceAtIndex:(NSInteger)index {
  if (self.privateWindow || index < 0 || index >= (NSInteger)_model.store.spaces.count) {
    return nil;
  }
  return XNCleanBackgroundPoints(_model.store.spaces[index].backgroundPoints).firstObject;
}

- (void)updateLoadingBarColor {
  XNSpace* space = _model.store.currentSpace;
  _loadingBar.barColor = (space && !self.privateWindow)
      ? XNCleanBackgroundPoints(space.backgroundPoints).firstObject
      : nil;
}

// Shows the current space's background behind the sidebar and the chrome;
// cross-fades when the space changes.
- (void)applySpaceBackground {
  XNSpace* space = _model.store.currentSpace;
  BOOL show = space && !self.privateWindow;
  NSString* spaceKey = [NSString stringWithFormat:@"%p", space];
  BOOL spaceChanged = ![spaceKey isEqualToString:_spaceBackgroundSpace];
  _spaceBackgroundSpace = spaceKey;
  // A swipe / slide already blended the colours up to the new space (progress
  // 1): land on the real values without a second animation.
  BOOL blended = _blendActive;
  if (blended) {
    [self endSpaceBlend];
  }
  [self updateLoadingBarColor];
  [_spaceBackground setPoints:show ? space.backgroundPoints : @[]
                    patternID:show ? space.patternID : @"none"
               patternOpacity:show ? space.patternOpacity : 0
                         seed:show ? space.backgroundSeed : 0
                     animated:spaceChanged && !blended];
  _spaceBackground.glassLevel = show ? space.glassLevel : 0.75;
  if (!self.privateWindow) {
    // Direct switches (no slide: a model change, or no window yet) still blend
    // over the cross-fade duration; a slide blends live from its progress.
    const NSTimeInterval d = (spaceChanged && !blended && self.window.visible)
                                 ? kXNSpaceCrossfadeDuration
                                 : 0;
    // The wash under a background that fades in stays until the fade is over
    // (so plain -> patterned blends, not cuts); it shows at once when the
    // background goes away (the background fades out over it).
    const NSUInteger washToken = ++_washHideToken;
    if (_spaceBackground.hasBackground && d > 0 && !_wash.hidden &&
        !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
      __weak XNBrowserWindowController* weakSelf = self;
      [NSTimer scheduledTimerWithTimeInterval:d + 0.05
                                      repeats:NO
                                        block:^(NSTimer*) {
                                          XNBrowserWindowController* me = weakSelf;
                                          if (me && me->_washHideToken == washToken) {
                                            me->_tint.hidden = me->_spaceBackground.hasBackground;
                                            me->_wash.hidden = me->_spaceBackground.hasBackground;
                                          }
                                        }];
    } else {
      _tint.hidden = _spaceBackground.hasBackground;
      _wash.hidden = _spaceBackground.hasBackground;
    }
    // Arc: the background tints the whole chrome. The sidebar and the strip
    // stay Liquid Glass over it (blurring and refracting its colours and
    // pattern), lightly tinted with its average colour. No background: the
    // plain glass over the wash.
    // Blur slider: backdrop blur under the glass (page and background).
    CGFloat blur = show ? space.panelBlur : 0;
    for (XNGlassView* glass in [self chromeGlassViews]) {
      [glass animateTintColor:_spaceBackground.glassTintColor
                     strength:_spaceBackground.glassLevel
                         blur:blur
                     duration:d];
    }
  }
}

#pragma mark Space swipe blend

// The visuals of space |index| as the chrome shows them.
- (void)visualsOfSpaceAtIndex:(NSInteger)index
                       points:(NSArray<NSColor*>**)points
                      pattern:(NSString**)pattern
                      opacity:(CGFloat*)opacity
                         seed:(uint32_t*)seed
                        level:(CGFloat*)level
                         blur:(CGFloat*)blur {
  XNSpace* space = (index >= 0 && index < (NSInteger)_model.store.spaces.count)
                       ? _model.store.spaces[index]
                       : nil;
  BOOL show = space && !self.privateWindow;
  *points = show ? space.backgroundPoints : @[];
  *pattern = show ? space.patternID : @"none";
  *opacity = show ? space.patternOpacity : 0;
  *seed = show ? space.backgroundSeed : 0;
  *level = show ? space.glassLevel : 0.75;
  *blur = show ? space.panelBlur : 0;
}

- (void)endSpaceBlend {
  _blendActive = NO;
  _spaceBackground.alphaValue = 1;
  _spaceBackground.patternFade = 1;
  _blendOverlay.hidden = YES;
  _blendOverlay.alphaValue = 1;
}

// Drives the chrome colours from the swipe progress: glass tint, strength and
// blur of the sidebar and the strip, and the background (in-place lerp when
// both spaces share a layer structure, else a cross-fade of two backgrounds
// by |progress|). progress 0 puts the current space's exact values back.
- (void)blendSpaceFrom:(NSInteger)from to:(NSInteger)to progress:(CGFloat)progress {
  if (self.privateWindow || from == to || from < 0 || to < 0 || progress <= 0 ||
      from >= (NSInteger)_model.store.spaces.count || to >= (NSInteger)_model.store.spaces.count) {
    if (_blendActive) {
      [self endSpaceBlend];
      // Back on the current space exactly (cancel / rubber-band / settle).
      [self restoreCurrentSpaceVisuals];
    }
    return;
  }
  progress = MIN(1, progress);
  _blendActive = YES;
  {
    NSColor* a = [self loadingBarColorOfSpaceAtIndex:from];
    NSColor* b = [self loadingBarColorOfSpaceAtIndex:to];
    NSAppearance* ap = self.window.effectiveAppearance ?: NSApp.effectiveAppearance;
    _loadingBar.barColor = (a && b) ? XNLerpColor(a, b, progress, ap) : (progress < 0.5 ? a : b);
  }
  ++_washHideToken;
  NSArray<NSColor*>*ptsA, *ptsB;
  NSString *patA, *patB;
  CGFloat opA, opB, lvA, lvB, blA, blB;
  uint32_t sdA, sdB;
  [self visualsOfSpaceAtIndex:from
                       points:&ptsA
                      pattern:&patA
                      opacity:&opA
                         seed:&sdA
                        level:&lvA
                         blur:&blA];
  [self visualsOfSpaceAtIndex:to
                       points:&ptsB
                      pattern:&patB
                      opacity:&opB
                         seed:&sdB
                        level:&lvB
                         blur:&blB];
  // Glass: tint (shaped by each space's level), strength, blur.
  NSAppearance* appearance = self.window.effectiveAppearance ?: NSApp.effectiveAppearance;
  NSColor* tintA = [XNSpaceBackgroundView glassTintForPoints:ptsA glassLevel:lvA];
  NSColor* tintB = [XNSpaceBackgroundView glassTintForPoints:ptsB glassLevel:lvB];
  NSColor* tint = XNLerpColor(tintA, tintB, progress, appearance);
  CGFloat strength = lvA + (lvB - lvA) * progress;
  CGFloat blur = blA + (blB - blA) * progress;
  for (XNGlassView* glass in [self chromeGlassViews]) {
    [glass animateTintColor:tint strength:strength blur:blur duration:0];
  }
  // Background.
  const BOOL fromHas = ptsA.count > 0, toHas = ptsB.count > 0;
  _tint.hidden = fromHas && toHas;
  _wash.hidden = fromHas && toHas;
  if ([_spaceBackground blendFromPoints:ptsA
                              patternID:patA
                                opacity:opA
                                   seed:sdA
                               toPoints:ptsB
                              patternID:patB
                                opacity:opB
                                   seed:sdB
                               progress:progress]) {
    _blendOverlay.hidden = YES;
    _spaceBackground.alphaValue = 1;
    _spaceBackground.patternFade = 1;
    return;
  }
  // Different structure: the neighbour's background fades in over the
  // current one by progress (or the current one fades out over the wash).
  if (!_blendOverlay) {
    _blendOverlay = [[XNSpaceBackgroundView alloc] init];
    [_spaceBackground.superview addSubview:_blendOverlay
                                positioned:NSWindowAbove
                                relativeTo:_spaceBackground];
    XNPinEdges(_blendOverlay, _spaceBackground.superview, NSEdgeInsetsZero);
  }
  [_blendOverlay setPoints:ptsB patternID:patB patternOpacity:opB seed:sdB animated:NO];
  _blendOverlay.glassLevel = lvB;
  _blendOverlay.alphaValue = toHas ? progress : 1;
  _spaceBackground.alphaValue = toHas ? 1 : 1 - progress;
  // The overlay (almost opaque) covers the current background's pattern: fade
  // that pattern out with the blend too, so it ends at nothing, not at 6%.
  _spaceBackground.patternFade = toHas ? 1 - progress : 1;
}

// The current space's own values, no animation.
- (void)restoreCurrentSpaceVisuals {
  [self updateLoadingBarColor];
  XNSpace* space = _model.store.currentSpace;
  BOOL show = space && !self.privateWindow;
  NSArray<NSColor*>* pts = show ? space.backgroundPoints : @[];
  // The blend wrote the layer colours in place; progress 0 puts them back
  // exactly (the setPoints below skips an unchanged key).
  const uint32_t seed = show ? space.backgroundSeed : 0;
  [_spaceBackground blendFromPoints:pts
                          patternID:show ? space.patternID : @"none"
                            opacity:show ? space.patternOpacity : 0
                               seed:seed
                           toPoints:pts
                          patternID:show ? space.patternID : @"none"
                            opacity:show ? space.patternOpacity : 0
                               seed:seed
                           progress:0];
  [_spaceBackground setPoints:pts
                    patternID:show ? space.patternID : @"none"
               patternOpacity:show ? space.patternOpacity : 0
                         seed:seed
                     animated:NO];
  _spaceBackground.glassLevel = show ? space.glassLevel : 0.75;
  _tint.hidden = _spaceBackground.hasBackground;
  _wash.hidden = _spaceBackground.hasBackground;
  for (XNGlassView* glass in [self chromeGlassViews]) {
    [glass animateTintColor:_spaceBackground.glassTintColor
                   strength:_spaceBackground.glassLevel
                       blur:show ? space.panelBlur : 0
                   duration:0];
  }
}

- (BOOL)isPrivateWindow {
  return XNIsPrivateModel(_model);
}

// Incognito / guest: always dark, a deep violet backdrop tint and violet
// glass, so a private window is recognisable at a glance (Arc / Safari).
- (void)applyPrivateStyle {
  _root.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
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
  return _mode == XNChromeModeNormal ? self.chromeCornerRadius : 0;
}

- (NSView*)sidebarShadowView {
  return _sidebarShadow;
}

- (NSArray<NSButton*>*)titlebarButtons {
  return _titlebarButtons;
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

- (BOOL)reloadPending {
  return _reloadPending;
}

- (NSUInteger)reloadFlushCount {
  return _reloadFlushCount;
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
}

+ (void)flushAllPendingReloads {
  for (XNBrowserWindowController* c in PendingControllers().allObjects) {
    [c flushPendingReload];
  }
}

- (void)modelDidChange:(NSNotification*)note {
  [self applySpaceBackground];
  _fullReloadPending = YES;
  [self scheduleReload];
}

// Content-only change of some tabs: merged (unioned) into the pending reload.
- (void)modelTabsDidChange:(NSNotification*)note {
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
  id<XNBrowserModelProtocol> model = _model;
  // Helium's "Show progress bar" setting.
  BOOL show = ![model respondsToSelector:@selector(showLoadingBar)] ||
              model.showLoadingBar;
  [_loadingBar showLoading:show && tab.loading
                  progress:tab.loadProgress
                    forKey:tab];
}

- (void)reload {
  // A full reload covers whatever was merged so far.
  _fullReloadPending = NO;
  [_pendingTabs removeAllObjects];
  [_sidebar reload];
  [_toolbar reload];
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
  [self updateBackdropHole];
  const NSUInteger generation = ++_emptyFadeGeneration;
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
  __weak XNBrowserWindowController* weakSelf = self;
  NSTimer* done = [NSTimer timerWithTimeInterval:kSidebarToggleDuration + 0.05
                                         repeats:NO
                                           block:^(NSTimer*) {
                                             XNBrowserWindowController* me = weakSelf;
                                             if (me && generation == me->_emptyFadeGeneration &&
                                                 !me->_emptyShown) {
                                               me->_emptyState.hidden = YES;
                                               me->_emptyState.alphaValue = 1;
                                             }
                                           }];
  [NSRunLoop.mainRunLoop addTimer:done forMode:NSRunLoopCommonModes];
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

- (XNCommandBar*)commandBar {
  return _commandBar;
}

// Opens the floating command bar. |text| prefills (and selects) the field.
- (void)showCommandBarWithMode:(XNCommandBarMode)mode text:(NSString*)text {
  [self dismissBubble];
  if (_commandBar) {
    _commandBar.mode = mode;
    _commandBar.queryText = text;
    [self.window makeFirstResponder:_commandBar.field];
    [_commandBar.field selectText:nil];
    return;
  }
  XNCommandBar* bar = [[XNCommandBar alloc] initWithModel:_model];
  bar.mode = mode;
  __weak XNBrowserWindowController* weakSelf = self;
  bar.onDismiss = ^{
    [weakSelf dismissCommandBar];
  };
  bar.onCommand = ^(NSString* name) {
    if ([name isEqualToString:@"deleteSpace"]) {
      [weakSelf deleteSpace:nil];
    }
  };
  _commandBar = bar;
  NSView* root = _root;
  [root addSubview:bar];
  XNPinEdges(bar, root, NSEdgeInsetsZero);
  [root layoutSubtreeIfNeeded];
  // Centred on the browsing area (toolbar strip + page).
  bar.contentRect = [root
      convertRect:_mode == XNChromeModeNormal
                      ? NSUnionRect(_toolbar.frame, _web.frame)
                      : _web.frame
           toView:bar];
  [bar presentWithText:text];
}

- (void)dismissCommandBar {
  XNCommandBar* bar = _commandBar;
  if (!bar) {
    return;
  }
  _commandBar = nil;
  [bar dismissAnimated];
  [self.window makeFirstResponder:nil];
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
                                                      _model.store.spaces.count + 1]];
  // Shared profiles: the new Space joins a profile (default: the current
  // Space's) or gets a new one.
  const BOOL pickProfile = [_model respondsToSelector:@selector(profiles)] &&
                           [_model respondsToSelector:@selector(addSpaceNamed:emoji:profile:)];
  if (pickProfile) {
    [form setProfileChoices:_model.profiles selected:_model.store.currentSpace.profileIdentifier];
  }
  [form installInAlert:alert];
  _spaceCreationAlert = alert;
  _spaceCreationForm = form;
  __weak XNBrowserWindowController* weakSelf = self;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse response) {
                  XNBrowserWindowController* me = weakSelf;
                  if (me) {
                    me->_spaceCreationAlert = nil;
                    me->_spaceCreationForm = nil;
                  }
                  if (response != NSAlertFirstButtonReturn) {
                    return;
                  }
                  if (pickProfile) {
                    [me.model addSpaceNamed:form.resolvedName
                                      emoji:form.resolvedEmoji
                                    profile:form.resolvedProfileID];
                  } else {
                    [me.model addSpaceNamed:form.resolvedName emoji:form.resolvedEmoji];
                  }
                  [me.toolbar.omnibox beginEditing];
                }];
  [alert.window makeFirstResponder:form.nameField];
}

// Keyboard navigation of the sidebar: shows it when hidden, then puts the
// focus ring on the active tab.
- (void)focusSidebar:(id)sender {
  if (_mode == XNChromeModeContentFullscreen) {
    return;
  }
  if (!_sidebarVisible && !_peeking) {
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
  // The sidebar has keyboard focus on another tab: Cmd+W closes that one.
  XNTab* keyboardTab = _sidebar.keyboardFocusedTab;
  if (keyboardTab && keyboardTab != _model.store.activeTab && [_sidebar closeKeyboardFocusedTab]) {
    return;
  }
  if (_model.store.selectedFavorite) {
    [_model closeSelectedFavorite];  // Tile stays; back to the space's tab.
    return;
  }
  XNSpace* space = _model.store.currentSpace;
  if (space.tabs.count <= 1 && _model.store.spaces.count == 1) {
    [self.window performClose:sender];
    return;
  }
  [_model closeTabAtIndex:space.activeIndex];
}

- (void)focusLocation:(id)sender {
  XNTab* tab = _model.store.activeTab;
  NSString* url = (tab && !tab.isNewTabPage) ? tab.url : @"";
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

- (void)selectTabByNumber:(id)sender {
  [self selectTabWithNumber:[sender tag]];
}

- (void)selectTabWithNumber:(NSInteger)n {
  // The space's tabs are in sidebar order (pinned first); favorites are not
  // in it, so hidden favorite pages never count.
  NSInteger count = _model.store.currentSpace.tabs.count;
  if (count == 0 || n < 1) {
    return;
  }
  // ⌘9 always selects the last tab, as in Chrome.
  [_model selectTabAtIndex:n == 9 ? count - 1 : n - 1];
}

- (void)selectNextSpace:(id)sender {
  [_sidebar animateToSpaceAtIndex:_model.store.currentSpaceIndex + 1];
}

- (void)selectPreviousSpace:(id)sender {
  [_sidebar animateToSpaceAtIndex:_model.store.currentSpaceIndex - 1];
}

- (void)selectSpaceByNumber:(id)sender {
  NSInteger n = [sender tag];
  NSInteger count = _model.store.spaces.count;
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
  if (tab && [_model respondsToSelector:@selector(archiveTab:)]) {
    [(id)_model archiveTab:tab];
  }
}

- (void)searchTabs:(id)sender {
  // The command bar's suggestions include the open tabs; picking one switches.
  [self showCommandBarWithMode:XNCommandBarModeNewTab text:@""];
}

- (void)customizeCurrentSpace {
  XNSpace* space = _model.store.currentSpace;
  if (!space || self.privateWindow) {
    return;
  }
  if (_customizePopover.shown) {
    [self closeCustomizePanel];
    return;
  }
  // The Space's profile, read-only (a Space never changes profile).
  NSString* profileText = nil;
  NSString* profileNote = nil;
  XNProfileInfo* profile = nil;
  NSArray<NSString*>* others = OtherSpacesOfProfile(_model, space, &profile);
  if (profile) {
    profileText = [NSString stringWithFormat:@"%@ %@", profile.emoji ?: @"👤", profile.name];
    NSString* shared =
        others.count == 0   ? @"Used by this Space only."
        : others.count == 1 ? [NSString stringWithFormat:@"Shared with “%@”.", others.firstObject]
                            : [NSString stringWithFormat:@"Shared with %lu other Spaces.",
                                                         (unsigned long)others.count];
    profileNote = [shared
        stringByAppendingString:@" A Space keeps its profile; for another profile, make a "
                                @"New Space in it."];
  }
  XNCustomizeSpacePanel* panel = [[XNCustomizeSpacePanel alloc] initWithSpace:space
                                                                  profileText:profileText
                                                                  profileNote:profileNote];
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
  [panel.window makeFirstResponder:panel.nameField];
  // A click anywhere outside the popover (and its emoji picker) dismisses it
  // like Done. The monitor, not NSPopoverBehaviorTransient, so the emoji
  // sub-popover, colour panel and sliders never close it.
  [self removeCustomizeMonitor];
  __weak XNBrowserWindowController* monitorSelf = self;
  _customizeMonitor = [NSEvent
      addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown |
                                           NSEventMaskRightMouseDown |
                                           NSEventMaskOtherMouseDown
                                   handler:^NSEvent*(NSEvent* event) {
                                     [monitorSelf
                                         handleCustomizeOutsideMouseDown:event];
                                     return event;
                                   }];
}

- (void)removeCustomizeMonitor {
  if (_customizeMonitor) {
    [NSEvent removeMonitor:_customizeMonitor];
    _customizeMonitor = nil;
  }
}

- (BOOL)customizeOutsideDismissArmed {
  return _customizeMonitor != nil;
}

// Dismisses the Customize popover (the edits stay, nothing reverts) for
// a mouse press in this window's own content. Presses in the popover, its
// emoji picker or the colour panel are other windows and never dismiss. A
// press on the Customize button is left to its toggle action.
- (void)handleCustomizeOutsideMouseDown:(NSEvent*)event {
  if (!_customizePopover.shown || !_customizePanel || !event.window ||
      event.window != self.window) {
    return;
  }
  NSView* hit = [self.chromiumContentView
      hitTest:[self.chromiumContentView.superview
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
  [self removeCustomizeMonitor];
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
  if (_peeking) {
    [self updatePeekFromPointer];
  }
}

- (XNCustomizeSpacePanel*)customizePanel {
  return _customizePanel;
}

NSString* const XNDeleteSpaceWarning =
    @"Its tabs, pinned tabs, archived tabs and favorites will be removed, and "
    @"its cookies, logins, history, passwords, extensions and other site data "
    @"will be erased. This cannot be undone.";
// A Space whose profile backs other Spaces: the profile's data stays.
NSString* const XNDeleteSharedSpaceWarningFormat =
    @"Its tabs, pinned tabs, archived tabs and favorites will be removed. "
    @"Cookies, logins and history stay with the profile “%@”, which %@ keep "
    @"using. This cannot be undone.";

// The other Spaces of |space|'s profile (shared profiles), and the profile.
static NSArray<NSString*>* OtherSpacesOfProfile(id<XNBrowserModelProtocol> model,
                                                XNSpace* space,
                                                XNProfileInfo* __strong* profileOut) {
  if (!space.profileIdentifier.length || ![model respondsToSelector:@selector(profiles)]) {
    return @[];
  }
  for (XNProfileInfo* p in model.profiles) {
    if ([p.identifier isEqualToString:space.profileIdentifier]) {
      if (profileOut) {
        *profileOut = p;
      }
      NSMutableArray<NSString*>* others = [p.spaceNames mutableCopy];
      NSUInteger i = [others indexOfObject:space.name ?: @""];
      if (i != NSNotFound) {
        [others removeObjectAtIndex:i];
      }
      return others;
    }
  }
  return @[];
}

NSString* XNDeleteSpaceWarningFor(id<XNBrowserModelProtocol> model, XNSpace* space) {
  XNProfileInfo* profile = nil;
  NSArray<NSString*>* others = OtherSpacesOfProfile(model, space, &profile);
  if (!others.count || !profile) {
    return XNDeleteSpaceWarning;
  }
  NSString* who = others.count == 1
                      ? [NSString stringWithFormat:@"“%@” will", others.firstObject]
                      : [NSString stringWithFormat:@"%lu other Spaces will",
                                                   (unsigned long)others.count];
  return [NSString stringWithFormat:XNDeleteSharedSpaceWarningFormat, profile.name, who];
}

// Delete Space…: confirms (Delete is the destructive button), then slides to
// the neighbour space (previous, else next) and deletes the space once the
// slide has landed, so the usual slide and colour blend play.
- (void)deleteSpace:(id)sender {
  XNSpace* space = _model.store.currentSpace;
  if (!space || ![_model canDeleteSpace:space]) {
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Delete “%@”?", space.name];
  // Deleting a profile's last Space erases the profile's data; a Space
  // sharing its profile leaves the profile's data to the others.
  alert.informativeText = XNDeleteSpaceWarningFor(_model, space);
  alert.alertStyle = NSAlertStyleWarning;
  NSButton* del = [alert addButtonWithTitle:@"Delete"];
  del.hasDestructiveAction = YES;
  [alert addButtonWithTitle:@"Cancel"];
  _deleteSpaceAlert = alert;
  __weak XNBrowserWindowController* weakSelf = self;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse response) {
                  XNBrowserWindowController* me = weakSelf;
                  me->_deleteSpaceAlert = nil;
                  if (response == NSAlertFirstButtonReturn) {
                    [me performDeleteSpace:space];
                  }
                }];
}

// The confirmed deletion (also the test entry point).
- (void)performDeleteSpace:(XNSpace*)space {
  if (![_model canDeleteSpace:space]) {
    return;
  }
  NSInteger i = (NSInteger)[_model.store.spaces indexOfObjectIdenticalTo:space];
  if (space != _model.store.currentSpace || !_sidebar.window) {
    [_model deleteSpace:space];
    return;
  }
  __weak XNBrowserWindowController* weakSelf = self;
  id<XNBrowserModelProtocol> model = _model;
  [_sidebar animateToSpaceAtIndex:i > 0 ? i - 1 : i + 1
                       completion:^{
                         [model deleteSpace:space];
                         [weakSelf.sidebar reload];
                       }];
}

- (NSAlert*)deleteSpaceAlert {
  return _deleteSpaceAlert;
}

- (NSAlert*)spaceCreationAlert {
  return _spaceCreationAlert;
}

- (XNNewSpaceForm*)spaceCreationForm {
  return _spaceCreationForm;
}

- (void)renameSpace:(id)sender {
  XNSpace* space = _model.store.currentSpace;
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
  XNSpace* space = _model.store.currentSpace;
  if (_model.store.selectedFavorite || space.activeIndex < 0) {
    return;
  }
  [_model moveTabAtIndex:space.activeIndex toIndex:space.activeIndex + delta];
}

- (void)closeTabsToTheRightOfActive {
  XNSpace* space = _model.store.currentSpace;
  if (_model.store.selectedFavorite || space.activeIndex < 0) {
    return;
  }
  for (NSInteger i = (NSInteger)space.tabs.count - 1; i > space.activeIndex;
       --i) {
    [_model closeTabAtIndex:i];
  }
}

- (void)closeOtherTabsInSpace {
  XNSpace* space = _model.store.currentSpace;
  if (_model.store.selectedFavorite || space.activeIndex < 0) {
    return;
  }
  [_model closeOtherTabsExceptIndex:space.activeIndex];
}

- (BOOL)isSidebarPeeking {
  return _peeking;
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
  [_sidebar setFullscreenTrafficLights:_mode == XNChromeModeBrowserFullscreen];
  _floatToggle.hidden = YES;
  _hotZone.hidden = _sidebarVisible || _peeking ||
                   _mode == XNChromeModeContentFullscreen;
  [self updateClickThrough];
}

// Hidden glass UI never swallows a click: a sidebar that is slid out (and not
// peeking) and a concealed strip pass hits through to the page below.
- (void)updateClickThrough {
  // A hiding sidebar keeps owning the pointer until its fade has finished.
  _sidebar.clickThrough = !_sidebarVisible && !_peeking && !_sidebarSliding;
  [self raisePointerShield];
  _toolbar.clickThrough =
      _mode != XNChromeModeNormal && !_toolbarRevealed;
}

// Lines the floating toggle up with the standard traffic lights.
- (void)positionFloatingToggle {
  NSView* root = _root;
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
        [self->_root layoutSubtreeIfNeeded];
      }
      completionHandler:nil];
  // Release click-through only after the fade has really finished (not from
  // the animation group's completion: it can fire early or never when the
  // layout animates implicitly).
  if (_sidebarSliding) {
    __weak XNBrowserWindowController* weakSelf = self;
    NSTimer* done = [NSTimer timerWithTimeInterval:duration + 0.05
                                           repeats:NO
                                             block:^(NSTimer*) {
                                               XNBrowserWindowController* me = weakSelf;
                                               if (me && generation == me->_slideGeneration) {
                                                 me->_sidebarSliding = NO;
                                                 [me updateClickThrough];
                                               }
                                             }];
    [NSRunLoop.mainRunLoop addTimer:done forMode:NSRunLoopCommonModes];
  }
}

- (void)toggleSidebar:(id)sender {
  [self cancelPeekHide];
  if (_mode == XNChromeModeContentFullscreen) {
    return;  // Only the page.
  }
  if (_mode == XNChromeModeBrowserFullscreen) {
    // Fullscreen never docks (the page stays edge to edge): the toggle
    // slides the sidebar in / out as a peek.
    if (_peeking) {
      [self endPeek];
    } else {
      [self beginPeek];
    }
    return;
  }
  if (!_sidebarVisible && _peeking) {
    // Pin the peeking sidebar open: it is already in place; only the web
    // contents make room.
    _peeking = NO;
    [self updatePointerWatch];
    _sidebarVisible = YES;
    [self setSidebarShadowShown:NO];
    [self updateChromeForSidebarState];
    [self setSidebarLeading:kInset
                 webLeading:kInset * 2 + kXNSidebarWidth
                   duration:kSidebarToggleDuration];
    return;
  }
  _peeking = NO;
  _sidebarVisible = !_sidebarVisible;
  [self setSidebarShadowShown:NO];
  BOOL visible = _sidebarVisible;
  [self updateChromeForSidebarState];
  [self setSidebarLeading:visible ? kInset : -kXNSidebarWidth
               webLeading:visible ? kInset * 2 + kXNSidebarWidth : kInset
                 duration:_applyingSettings ? 0 : kSidebarToggleDuration];
  [self writeSidebarSetting];
}

#pragma mark Settings

// The model's Xenon settings (Chromium: the xenon.* prefs) are the one source
// of truth: a change anywhere (chrome://settings, another window) applies
// live, and the sidebar toggle writes its state back.
- (void)installSettingsObservation {
  [NSNotificationCenter.defaultCenter
      addObserver:self
         selector:@selector(modelSettingsDidChange:)
             name:XNBrowserModelSettingsDidChangeNotification
           object:_model];
  [self applySettings];
}

- (void)modelSettingsDidChange:(NSNotification*)note {
  [self applySettings];
}

- (BOOL)sidebarPeekEnabled {
  id<XNBrowserModelProtocol> model = _model;
  return ![model respondsToSelector:@selector(sidebarPeekEnabled)] ||
         model.sidebarPeekEnabled;
}

- (void)writeSidebarSetting {
  id<XNBrowserModelProtocol> model = _model;
  if (_applyingSettings || _mode != XNChromeModeNormal ||
      ![model respondsToSelector:@selector(setSidebarVisibleSetting:)]) {
    return;
  }
  model.sidebarVisibleSetting = _sidebarVisible;
}

- (void)applySettings {
  id<XNBrowserModelProtocol> model = _model;
  if ([model respondsToSelector:@selector(sidebarVisibleSetting)] &&
      _mode == XNChromeModeNormal &&
      model.sidebarVisibleSetting != _sidebarVisible) {
    // Docks / hides the sidebar without writing the setting back (animated
    // once the window is on screen).
    _applyingSettings = YES;
    [self toggleSidebar:nil];
    _applyingSettings = NO;
  }
  if (!self.sidebarPeekEnabled && _peeking && _mode == XNChromeModeNormal) {
    [self endPeek];
  }
  [self updateLoadingBar];
}

#pragma mark Peek

#pragma mark Pointer watch

// While peeking or revealed, tracking-area exits are not reliable (fullscreen,
// pointer leaving fast, other spaces): a local mouse-moved / dragged monitor
// and a 10Hz timer both re-read the pointer and hide when it left the region.
- (void)startPointerWatch {
  NSWindow* window = self.window;
  if (!_watchMonitor) {
    window.acceptsMouseMovedEvents = YES;
    __weak XNBrowserWindowController* weakSelf = self;
    _watchMonitor = [NSEvent
        addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved |
                                             NSEventMaskLeftMouseDragged |
                                             NSEventMaskRightMouseDragged
                                     handler:^NSEvent*(NSEvent* event) {
                                       [weakSelf tickPointerWatch];
                                       return event;
                                     }];
  }
  if (!_watchTimer) {
    __weak XNBrowserWindowController* weakSelf = self;
    _watchTimer = [NSTimer scheduledTimerWithTimeInterval:0.1
                                                  repeats:YES
                                                    block:^(NSTimer* timer) {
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

- (void)updatePointerWatch {
  if (_peeking || _toolbarRevealed) {
    [self startPointerWatch];
  } else {
    [self stopPointerWatch];
  }
}

- (BOOL)isPointerWatchActive {
  return _watchTimer != nil;
}

- (void)tickPointerWatch {
  if (_peeking) {
    [self updatePeekFromPointer];
  }
  if (_toolbarRevealed) {
    [self updateToolbarRevealFromPointer];
  }
  [self updatePointerWatch];
}

- (void)setTreatAsWindowFullscreenForTesting:(BOOL)fullscreen {
  _windowFullscreen = fullscreen;
  [self updateFullscreenState];
}

- (void)cancelPeekHide {
  if (_hidePending) {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(endPeek)
                                               object:nil];
    _hidePending = NO;
  }
}

- (void)updatePeekFromPointer {
  if (_sidebarVisible || _mode == XNChromeModeContentFullscreen) {
    return;
  }
  NSPoint p = [self revealPointer];
  NSView* root = _root;
  NSRect rootRect = [root convertRect:root.bounds toView:nil];
  BOOL inWindow = NSPointInRect(p, rootRect);
  if (!_peeking) {
    // The "Peek at the sidebar on hover" setting (fullscreen always peeks).
    if (inWindow && p.x <= NSMinX(rootRect) + kHotZoneWidth &&
        (self.sidebarPeekEnabled || _mode != XNChromeModeNormal)) {
      [self beginPeek];
    }
    return;
  }
  if (_sidebar.tabDragActive) {
    [self cancelPeekHide];  // Never slide away under a drag.
    return;
  }
  // The Customize Space popover holds the peek open wherever the pointer is.
  if (_customizePopover.shown) {
    [self cancelPeekHide];
    return;
  }
  // Peeking: the region is the left strip, the sidebar and a keep-open
  // margin to its right.
  NSRect sidebarRect = [root convertRect:_sidebar.frame toView:nil];
  NSRect region = NSMakeRect(NSMinX(rootRect), NSMinY(rootRect),
                             NSMaxX(sidebarRect) + kPeekKeepOpenMargin -
                                 NSMinX(rootRect),
                             NSHeight(rootRect));
  const BOOL inRegion = inWindow && NSPointInRect(p, region);
  if (inRegion) {
    _peekLeftExit = NO;  // Re-entered: normal rules apply again.
    [self cancelPeekHide];
    return;
  }
  // Leaving through the left edge keeps the peek until the pointer comes
  // back and leaves another way, or the user clicks elsewhere.
  if (!inWindow && p.x <= NSMinX(rootRect) && !_peekLeftExit) {
    _peekLeftExit = YES;
  }
  if (_peekLeftExit) {
    if (NSEvent.pressedMouseButtons != 0 && inWindow) {
      _peekLeftExit = NO;
      [self endPeek];  // Click elsewhere.
    } else {
      [self cancelPeekHide];
    }
    return;
  }
  if (NSEvent.pressedMouseButtons != 0) {
    [self cancelPeekHide];  // Never slide away under a drag.
    return;
  }
  [self endPeek];
}

- (void)syncSettingsFromModel {
  [self applySettings];
}

- (void)adoptPeekFromController:(XNBrowserWindowController*)other {
  if (!other || other == self || !other->_peeking || _peeking || _sidebarVisible ||
      _mode == XNChromeModeContentFullscreen || !self.sidebarPeekEnabled) {
    return;
  }
  const BOOL leftExit = other->_peekLeftExit;
  [other endPeekImmediately];
  [self cancelPeekHide];
  _peeking = YES;
  _peekLeftExit = leftExit;
  [self startPointerWatch];
  _sidebarShadow.alphaValue = 1;
  [self updateChromeForSidebarState];
  [self setSidebarLeading:kInset webLeading:_webLeading.constant duration:0];
  _sidebar.alphaValue = 1;
}

- (void)endPeekImmediately {
  [self cancelPeekHide];
  if (!_peeking) {
    return;
  }
  _peeking = NO;
  [self updatePointerWatch];
  [self updateChromeForSidebarState];
  [self setSidebarLeading:-kXNSidebarWidth webLeading:_webLeading.constant duration:0];
  _sidebarShadow.alphaValue = 0;
}

- (void)raiseChromeRoot {
  NSView* root = _root;
  NSView* parent = root.superview;
  if (parent && parent.subviews.lastObject != root) {
    [parent addSubview:root positioned:NSWindowAbove relativeTo:nil];
  }
}

- (void)beginPeek {
  if (_peeking || _sidebarVisible) {
    return;
  }
  [self cancelPeekHide];
  _peeking = YES;
  _peekLeftExit = NO;
  [self startPointerWatch];
  [self setSidebarShadowShown:YES];
  [self updateChromeForSidebarState];
  [self setSidebarLeading:kInset webLeading:_webLeading.constant duration:kSidebarPeekDuration];
}

- (void)endPeek {
  _hidePending = NO;
  if (!_peeking) {
    return;
  }
  _peeking = NO;
  [self updatePointerWatch];
  [self updateChromeForSidebarState];
  [self setSidebarLeading:-kXNSidebarWidth
               webLeading:_webLeading.constant
                 duration:kSidebarPeekDuration];
  [self setSidebarShadowShown:NO];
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
  NSView* root = _root;
  [root addSubview:_overlay];
  XNPinEdges(_overlay, root, NSEdgeInsetsZero);
  [root layoutSubtreeIfNeeded];
  NSView* anchor = _toolbar.omnibox.pinButton;
  [_overlay anchorBelowRect:[_overlay convertRect:anchor.bounds fromView:anchor]];

  _overlay.alphaValue = 0;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.15;
    self->_overlay.animator.alphaValue = 1;
  }];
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

- (XNFindBarView*)findBarView {
  return _findBar;
}

- (BOOL)isFindBarVisible {
  return _findBar && !_findBar.hidden;
}

- (XNFindBarView*)showFindBarAnimated:(BOOL)animated {
  if (!_findBar) {
    _findBar = [[XNFindBarView alloc] init];
    _findBar.hidden = YES;
    // Above the sidebar (a peeking sidebar never covers it) but below the
    // command bar and bubbles, which are added later.
    [_root addSubview:_findBar positioned:NSWindowAbove relativeTo:_sidebar];
    _findBarTrailing = [_findBar.trailingAnchor
        constraintEqualToAnchor:_web.trailingAnchor
                       constant:-kFindBarMargin];
    XNActivate(@[
      [_findBar.topAnchor constraintEqualToAnchor:_web.topAnchor constant:10],
      _findBarTrailing,
    ]);
  }
  if (_findBar.hidden) {
    _findBar.hidden = NO;
    if (animated) {
      _findBar.alphaValue = 0;
      [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
        context.duration = 0.15;
        self->_findBar.animator.alphaValue = 1;
      }];
    } else {
      _findBar.alphaValue = 1;
    }
    [_root layoutSubtreeIfNeeded];
  }
  return _findBar;
}

- (void)setFindBarAvoidRect:(NSRect)rect {
  if (!_findBar || !_findBarTrailing) {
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
  if (!self.findBarVisible) {
    return;
  }
  if (_findBar.fieldFocused) {
    [self.window makeFirstResponder:nil];
  }
  XNFindBarView* bar = _findBar;
  if (!animated) {
    bar.hidden = YES;
    return;
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.12;
    bar.animator.alphaValue = 0;
  }
      completionHandler:^{
        // Shown again meanwhile: leave it.
        if (bar.alphaValue == 0) {
          bar.hidden = YES;
          bar.alphaValue = 1;
        }
      }];
}

#pragma mark Permission prompt

- (XNPermissionPromptView*)permissionPromptView {
  return _permissionBubble;
}

- (XNPermissionPrompt*)permissionPrompt {
  return _permissionPrompt;
}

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
  if (_permissionBubble) {
    [self closePermissionBubble];
  } else {
    [self openPermissionBubble];
  }
}

- (void)openPermissionBubble {
  if (!_permissionPrompt || _permissionBubble) {
    return;
  }
  _permissionBubble =
      [[XNPermissionPromptView alloc] initWithPrompt:_permissionPrompt];
  NSView* root = _root;
  [root addSubview:_permissionBubble positioned:NSWindowAbove relativeTo:_sidebar];
  _permissionTop = [_permissionBubble.topAnchor constraintEqualToAnchor:root.topAnchor
                                                               constant:48];
  _permissionLeading =
      [_permissionBubble.leadingAnchor constraintEqualToAnchor:root.leadingAnchor
                                                      constant:300];
  XNActivate(@[ _permissionTop, _permissionLeading ]);
  [self repositionPermissionPrompt];
  [root layoutSubtreeIfNeeded];
  _permissionBubble.alphaValue = 0;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.15;
    self->_permissionBubble.animator.alphaValue = 1;
  }];
  [self.window makeFirstResponder:_permissionBubble.allowButton];
}

- (void)closePermissionBubble {
  if (!_permissionBubble) {
    return;
  }
  if (_permissionBubble.window.firstResponder != nil &&
      [_permissionBubble.window.firstResponder isKindOfClass:NSView.class] &&
      [(NSView*)_permissionBubble.window.firstResponder
          isDescendantOf:_permissionBubble]) {
    [self.window makeFirstResponder:nil];
  }
  [_permissionBubble removeFromSuperview];
  _permissionBubble = nil;
  _permissionTop = nil;
  _permissionLeading = nil;
}

- (void)hidePermissionPrompt {
  [self closePermissionBubble];
  [_toolbar.omnibox clearPermissionChip];
  _permissionPrompt = nil;
}

- (void)repositionPermissionPrompt {
  if (!_permissionBubble || !_permissionTop) {
    return;
  }
  NSView* root = _root;
  NSView* anchor = _toolbar.omnibox.permissionChip.hidden
                       ? (NSView*)_toolbar.omnibox.securityButton
                       : (NSView*)_toolbar.omnibox.permissionChip;
  CGFloat left = 24, top = 48;
  if (anchor.window && !anchor.hiddenOrHasHiddenAncestor) {
    NSRect r = [root convertRect:anchor.bounds fromView:anchor];
    left = NSMinX(r) - 6;
    top = NSMaxY(r) + 10;
  }
  const CGFloat width = NSWidth(_permissionBubble.frame) > 0
                            ? NSWidth(_permissionBubble.frame)
                            : 320;
  left = MAX(8, MIN(left, NSWidth(root.bounds) - width - 8));
  XNSetConstantIfChanged(_permissionLeading, left);
  XNSetConstantIfChanged(_permissionTop, top);
}

#pragma mark Pathfinder popup

- (XNPathfinderPopupView*)pathfinderPopup {
  return _pfPopup;
}

- (XNPathfinderPopupView*)showPathfinderSuggestion:(XNPathfinderSuggestion*)suggestion {
  [self hidePathfinderSuggestion];
  XNPathfinderPopupView* popup = [[XNPathfinderPopupView alloc] initWithSuggestion:suggestion];
  _pfPopup = popup;
  _pfTab = _model.store.activeTab;
  _pfTabURL = _pfTab.url;
  NSView* root = _root;
  [root addSubview:popup positioned:NSWindowAbove relativeTo:_sidebar];
  _pfTop = [popup.topAnchor constraintEqualToAnchor:root.topAnchor constant:48];
  _pfLeading = [popup.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:300];
  XNActivate(@[ _pfTop, _pfLeading ]);
  __weak XNBrowserWindowController* weakSelf = self;
  __weak XNPathfinderPopupView* weakPopup = popup;
  popup.onFinished = ^{
    XNBrowserWindowController* s = weakSelf;
    if (s && s->_pfPopup == weakPopup) {
      [s removePathfinderPopup];
    }
  };
  [root layoutSubtreeIfNeeded];
  [self repositionPathfinderPopup];
  [root layoutSubtreeIfNeeded];
  _pfMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                                     handler:^NSEvent*(NSEvent* e) {
                                                       [weakSelf handlePathfinderOutsideMouseDown:e];
                                                       return e;
                                                     }];
  _pfModelObserver = [NSNotificationCenter.defaultCenter
      addObserverForName:XNSpaceStoreDidChangeNotification
                  object:_model
                   queue:nil
              usingBlock:^(NSNotification*) {
                XNBrowserWindowController* s = weakSelf;
                if (!s || !s->_pfPopup) {
                  return;
                }
                XNTab* now = s->_model.store.activeTab;
                if (now != s->_pfTab || (now.url != s->_pfTabURL && ![now.url isEqualToString:s->_pfTabURL])) {
                  [s->_pfPopup dismiss];
                }
              }];
  if (_mode == XNChromeModeBrowserFullscreen && !_toolbarRevealed) {
    [self setToolbarRevealed:YES];  // The pill hangs off the strip: keep it in view.
  }
  [self raisePointerShield];
  [popup animateIn];
  [popup startAutoDismiss];
  return popup;
}

- (void)removePathfinderPopup {
  XNPathfinderPopupView* popup = _pfPopup;
  _pfPopup = nil;
  _pfTop = nil;
  _pfLeading = nil;
  _pfTab = nil;
  _pfTabURL = nil;
  if (_pfMonitor) {
    [NSEvent removeMonitor:_pfMonitor];
    _pfMonitor = nil;
  }
  if (_pfModelObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_pfModelObserver];
    _pfModelObserver = nil;
  }
  [popup removeFromSuperview];
  if (_mode == XNChromeModeBrowserFullscreen) {
    [self updateToolbarRevealFromPointer];  // Conceals again unless the pointer is up there.
  }
}

- (void)hidePathfinderSuggestion {
  if (_pfPopup) {
    XNPathfinderPopupView* popup = _pfPopup;
    popup.onFinished = nil;
    [self removePathfinderPopup];
    [popup dismiss];
  }
}

- (void)handlePathfinderOutsideMouseDown:(NSEvent*)event {
  if (!_pfPopup || event.window != self.window) {
    return;
  }
  NSPoint p = [_pfPopup convertPoint:event.locationInWindow fromView:nil];
  if (!NSPointInRect(p, _pfPopup.bounds)) {
    [_pfPopup dismiss];
  }
}

- (void)repositionPathfinderPopup {
  if (!_pfPopup || !_pfTop) {
    return;
  }
  NSView* root = _root;
  XNOmniboxView* anchor = _toolbar.omnibox;
  const CGFloat width = NSWidth(_pfPopup.frame) > 0 ? NSWidth(_pfPopup.frame) : 360;
  CGFloat left = (NSWidth(root.bounds) - width) / 2, top = 56;
  if (anchor.window && !anchor.hiddenOrHasHiddenAncestor) {
    NSRect r = [root convertRect:anchor.bounds fromView:anchor];
    left = NSMidX(r) - width / 2;
    top = NSMaxY(r) + 8;
  }
  left = MAX(8, MIN(left, NSWidth(root.bounds) - width - 8));
  XNSetConstantIfChanged(_pfLeading, left);
  XNSetConstantIfChanged(_pfTop, top);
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
    item.toolTip = archived[i].url;
    [menu addItem:item];
  }
}

- (void)reopenArchivedTab:(NSMenuItem*)sender {
  [self dismissBubble];
  [_model restoreArchivedTabAtIndex:sender.tag];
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
  [[XNSettingsWindowController sharedController] showForModel:_model
                                                      section:XNSettingsSectionLastUsed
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
  [_pfPopup performSwitch];
}

- (void)pathfinderDismissSuggestion:(id)sender {
  [_pfPopup performNotNow];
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
    return _model.store.currentSpace.tabs.count > 0;
  }
  if (action == @selector(togglePinTab:)) {
    item.title = tab.pinned ? @"Unpin Tab" : @"Pin Tab";
    return tab && !tab.isFavorite;
  }
  if (action == @selector(archiveTab:)) {
    return tab && !tab.isFavorite && !tab.pinned && !tab.isNewTabPage &&
           [_model respondsToSelector:@selector(archiveTab:)];
  }
  if (action == @selector(newSpace:) || action == @selector(renameSpace:)) {
    return !self.privateWindow;
  }
  if (action == @selector(deleteSpace:)) {
    return [_model canDeleteSpace:_model.store.currentSpace];
  }
  if (action == @selector(selectSpaceByNumber:)) {
    BOOL valid = !self.privateWindow && (item.tag == 9 ||
                                         item.tag <= (NSInteger)_model.store.spaces.count);
    // Only as many "Select Space n" items as there are spaces.
    item.hidden = item.tag != 9 && item.tag > (NSInteger)_model.store.spaces.count;
    return valid;
  }
  if (action == @selector(selectNextSpace:)) {
    return _model.store.currentSpaceIndex + 1 < (NSInteger)_model.store.spaces.count;
  }
  if (action == @selector(selectPreviousSpace:)) {
    return _model.store.currentSpaceIndex > 0;
  }
  if (action == @selector(toggleSidebar:)) {
    item.title = _sidebarVisible ? @"Hide Sidebar" : @"Show Sidebar";
  }
  if (action == @selector(pathfinderSwitchProfile:)) {
    return _pfPopup != nil && _pfPopup.switchButton != nil;
  }
  if (action == @selector(pathfinderDismissSuggestion:)) {
    return _pfPopup != nil;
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
    [(XNChromeHostView*)_root syncToSuperview];
  }
}

- (void)windowDidEnterFullScreen:(NSNotification*)notification {
  [self syncRootFrame];
  _windowFullscreen = YES;
  [self updateFullscreenState];
  [self setStandardWindowButtonsHidden:_mode != XNChromeModeContentFullscreen];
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
  return _mode;
}

- (BOOL)isToolbarRevealed {
  return _toolbarRevealed;
}

- (void)updateFullscreenState {
  if (!_root) {
    return;
  }
  BOOL content = _contentFullscreenProvider && _contentFullscreenProvider();
  [self applyChromeMode:content ? XNChromeModeContentFullscreen
                       : _windowFullscreen ? XNChromeModeBrowserFullscreen
                                           : XNChromeModeNormal];
}

// Switches the layout without animation: AppKit's fullscreen transition is
// the animation. The sidebar's docked state is kept for the return.
- (void)applyChromeMode:(XNChromeMode)mode {
  const XNChromeMode old = _mode;
  if (mode == old) {
    return;
  }
  _mode = mode;
  const BOOL fullscreen = mode != XNChromeModeNormal;
  [self cancelPeekHide];
  [self cancelConceal];
  if (mode == XNChromeModeContentFullscreen) {
    [self dismissCommandBar];
    [self dismissBubble];
    [_toolbar closePopover];
  }
  if (old == XNChromeModeNormal) {
    _sidebarVisibleBeforeFullscreen = _sidebarVisible;
  }
  _peeking = NO;
  _toolbarRevealed = NO;
  [self updatePointerWatch];
  _sidebarVisible = fullscreen ? NO : _sidebarVisibleBeforeFullscreen;
  _sidebarShadow.alphaValue = 0;
  _toolbarRevealed = NO;

  const CGFloat inset = fullscreen ? 0 : kInset;
  _sidebarLeading.constant = _sidebarVisible ? kInset : -kXNSidebarWidth;
  _sidebar.alphaValue = _sidebarVisible ? 1 : 0;
  _webLeading.constant =
      fullscreen ? 0 : (_sidebarVisible ? kInset * 2 + kXNSidebarWidth : kInset);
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
  [_root layoutSubtreeIfNeeded];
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
  if (!_revealPoll) {
    // Moves into the menu bar area are not delivered to the window; a
    // light poll keeps the reveal in sync with the pointer there.
    __weak XNBrowserWindowController* weakSelf = self;
    _revealPoll = [NSTimer scheduledTimerWithTimeInterval:0.1
                                                  repeats:YES
                                                    block:^(NSTimer* timer) {
                                                      [weakSelf pollReveal];
                                                    }];
  }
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
  [_revealPoll invalidate];
  _revealPoll = nil;
  if (_menuBarHandler) {
    RemoveEventHandler(_menuBarHandler);
    _menuBarHandler = nullptr;
  }
  _menuBarFraction = 0;
  [self cancelConceal];
}

- (void)pollReveal {
  // Only a real pointer: tests drive the reveal explicitly.
  if (std::isnan(XNBoxView.testPointerLocationInWindow.x) &&
      self.window.isVisible) {
    [self updateToolbarRevealFromPointer];
  }
}

- (void)menuBarRevealChanged:(CGFloat)fraction {
  if (_mode != XNChromeModeBrowserFullscreen || !self.window.onActiveSpace) {
    return;
  }
  _menuBarFraction = fraction;
  if (_toolbarRevealed) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _toolbarTop.constant = [self revealedToolbarTop];
    [_root layoutSubtreeIfNeeded];
    [CATransaction commit];
    [CATransaction flush];  // AppKit animates the menu bar in a nested loop.
  }
}

// Keeps the revealed strip while its own UI is open, or while the pointer
// is in a bubble anchored at it (page info, extension popups: child
// windows). Other child windows (the exit-fullscreen hint) do not count.
- (BOOL)stripHasOpenUIAtScreenPoint:(NSPoint)screenPoint {
  if (_commandBar || _overlay || _toolbar.popover.shown || _pfPopup) {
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
  NSView* root = _root;
  const NSRect rootRect = [root convertRect:root.bounds toView:nil];
  const BOOL inColumn = p.x >= NSMinX(rootRect) && p.x <= NSMaxX(rootRect);
  const CGFloat stripBottom = NSMaxY(rootRect) - [self revealedToolbarTop] -
                              kXNToolbarHeight - kRevealSlack;
  return (inColumn && p.y >= stripBottom) ||
         [self stripHasOpenUIAtScreenPoint:[self.window convertPointToScreen:p]];
}

- (void)updateToolbarRevealFromPointer {
  if (_mode != XNChromeModeBrowserFullscreen) {
    return;
  }
  NSWindow* window = self.window;
  if (std::isnan(XNBoxView.testPointerLocationInWindow.x) &&
      (!window.onActiveSpace ||
       !NSMouseInRect(NSEvent.mouseLocation, window.screen.frame, NO))) {
    return;  // The pointer is on another screen / space.
  }
  const NSPoint p = [self revealPointer];
  NSView* root = _root;
  const NSRect rootRect = [root convertRect:root.bounds toView:nil];
  if (!_toolbarRevealed) {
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
  if (_mode != XNChromeModeBrowserFullscreen ||
      [self pointerKeepsReveal:[self revealPointer]]) {
    return;  // Came back meanwhile.
  }
  [self setToolbarRevealed:NO];
}

- (void)setToolbarRevealed:(BOOL)revealed {
  if (_toolbarRevealed == revealed) {
    return;
  }
  _toolbarRevealed = revealed;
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
        [self->_root layoutSubtreeIfNeeded];
      }
      completionHandler:nil];
}

- (void)windowDidResize:(NSNotification*)notification {
  [self syncRootFrame];
  [self repositionPermissionPrompt];
  [self repositionPathfinderPopup];
  if (!_sidebarVisible && !_peeking) {
    [self positionFloatingToggle];
  }
}

@end
