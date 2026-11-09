// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>
#include <cstring>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_mock_page_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {

// 8pt from the window edge to the sidebar and web contents, and 8pt between
// them. Corner radius is the window's (read at runtime) minus the inset, so
// the corners are concentric with the window's.
constexpr CGFloat kInset = 8;  // == kXNChromeInset.
constexpr CGFloat kMinChromeRadius = 4;
constexpr CGFloat kToolbarTop = 10;  // 18 from window top - 8 inset.
constexpr CGFloat kToolbarSideMargin = 16;
constexpr CGFloat kHotZoneWidth = 8;
constexpr NSTimeInterval kSidebarToggleDuration = 0.2;
constexpr NSTimeInterval kSidebarPeekDuration = 0.16;
constexpr CGFloat kFloatingToggleSize = 24;

// Measured at runtime (`-[NSWindow _cornerRadius]`, also on NSThemeFrame)
// for this style (titled, full-size content, no toolbar): 16pt on macOS
// 26/27, matching a snapshot of the window's alpha mask. 16 is the fallback.
constexpr CGFloat kFallbackWindowCornerRadius = 16;

}  // namespace

const CGFloat kXNChromeInset = kInset;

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

@interface XNBrowserWindowController () <NSWindowDelegate>
@end

@implementation XNBrowserWindowController {
  XNBoxView* _web;          // Shadow + rounded frame.
  XNBoxView* _webClip;      // Clips page content to r=12.
  XNMockPageView* _page;
  NSLayoutConstraint* _sidebarLeading;
  NSLayoutConstraint* _webLeading;
  NSLayoutConstraint* _floatLeading;
  NSLayoutConstraint* _floatCenterY;
  XNPeekHotZoneView* _hotZone;
  XNIconButton* _floatToggle;
  BOOL _peeking;
  BOOL _hidePending;
  XNBubbleOverlayView* _overlay;
  XNCommandBar* _commandBar;
  XNSidebarShadowView* _sidebarShadow;
  // The real titlebar traffic lights, captured before the sidebar adds its
  // own: once the sidebar's buttons are in the window,
  // -standardWindowButton: may return THOSE, and hiding them made the
  // traffic lights vanish from the peeking sidebar.
  NSArray<NSButton*>* _titlebarButtons;
}

static Class gWindowClass;

+ (Class)windowClassForTesting {
  return gWindowClass;
}

+ (void)setWindowClassForTesting:(Class)windowClass {
  gWindowClass = windowClass;
}

- (instancetype)initWithModel:(XNBrowserModel*)model {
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
  window.backgroundColor = NSColor.clearColor;
  window.opaque = NO;
  window.tabbingMode = NSWindowTabbingModeDisallowed;
  window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary;

  if ((self = [super initWithWindow:window])) {
    _model = model;
    _sidebarVisible = YES;
    NSMutableArray* titlebarButtons = [NSMutableArray array];
    for (NSWindowButton b :
         {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
      if (NSButton* button = [window standardWindowButton:b]) {
        [titlebarButtons addObject:button];
      }
    }
    _titlebarButtons = titlebarButtons;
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
      return [weakSelf.sidebar handleTabDragEvent:e];
    };
  }
    [self setStandardWindowButtonsHidden:YES];
    [NSNotificationCenter.defaultCenter
        addObserver:self
           selector:@selector(modelDidChange:)
               name:XNBrowserModelDidChangeNotification
             object:model];
    [self reload];
    [window center];
  }
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

#pragma mark Views

- (void)buildViews {
  NSView* root = [[XNFlippedView alloc] init];
  self.window.contentView = root;

  // Window backdrop: blurred desktop + Figma tint (1:61 / 1:134).
  NSVisualEffectView* backdrop = [[NSVisualEffectView alloc] init];
  backdrop.material = NSVisualEffectMaterialUnderWindowBackground;
  backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  backdrop.state = NSVisualEffectStateFollowsWindowActiveState;
  [root addSubview:backdrop];
  XNPinEdges(backdrop, root, NSEdgeInsetsZero);

  XNBoxView* tint = [[XNBoxView alloc] init];
  tint.fillColor = XNTheme.windowTint;
  tint.draggable = YES;
  [root addSubview:tint];
  XNPinEdges(tint, root, NSEdgeInsetsZero);

  const CGFloat radius = self.chromeCornerRadius;

  // Sidebar.
  _sidebar = [[XNSidebarView alloc] initWithModel:_model];
  _sidebar.cornerRadius = radius;
  __weak XNBrowserWindowController* weakSelf = self;
  _sidebar.onNewTab = ^{
    [weakSelf newTab:nil];
  };
  _sidebar.onNewSpace = ^{
    [weakSelf newSpace:nil];
  };
  [root addSubview:_sidebar];

  // Web contents frame (1:123): white, concentric radius, 0 4 16 shadow.
  _web = [[XNBoxView alloc] init];
  _web.translatesAutoresizingMaskIntoConstraints = NO;
  _web.cornerRadius = radius;
  _web.shadowColor = XNTheme.webContentsShadow;
  _web.shadowRadius = 16;
  _web.shadowOffsetY = 4;
  [root addSubview:_web];

  _webClip = [[XNBoxView alloc] init];
  _webClip.cornerRadius = radius;
  _webClip.clipsContent = YES;
  [_web addSubview:_webClip];
  XNPinEdges(_webClip, _web, NSEdgeInsetsZero);

  _page = [[XNMockPageView alloc] init];
  _page.onNavigate = ^(NSString* url) {
    [weakSelf.model navigateActiveTabTo:url];
  };
  [_webClip addSubview:_page];
  XNPinEdges(_page, _webClip, NSEdgeInsetsZero);

  // Toolbar bubble floats over the page (3:33), centred on the web contents.
  _toolbar = [[XNToolbarBubbleView alloc] initWithModel:_model];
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
  _sidebar.onPointerMoved = ^{
    [weakSelf updatePeekFromPointer];
  };

  _hotZone = [[XNPeekHotZoneView alloc] init];
  _hotZone.translatesAutoresizingMaskIntoConstraints = NO;
  _hotZone.hidden = YES;
  _hotZone.onEnter = ^{
    [weakSelf updatePeekFromPointer];
  };
  [root addSubview:_hotZone];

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
  NSLayoutConstraint* preferredWidth =
      [_toolbar.widthAnchor constraintEqualToConstant:kXNToolbarMaxWidth];
  preferredWidth.priority = NSLayoutPriorityDefaultHigh - 1;
  // The web contents do not follow the sidebar: peeking must not reflow them.
  _webLeading = [_web.leadingAnchor constraintEqualToAnchor:root.leadingAnchor
                                                   constant:kInset * 2 +
                                                            kXNSidebarWidth];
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
    [_web.trailingAnchor constraintEqualToAnchor:root.trailingAnchor
                                        constant:-kInset],
    [_web.topAnchor constraintEqualToAnchor:root.topAnchor constant:kInset],
    [_web.bottomAnchor constraintEqualToAnchor:root.bottomAnchor
                                      constant:-kInset],

    [_toolbar.centerXAnchor constraintEqualToAnchor:_web.centerXAnchor],
    [_toolbar.topAnchor constraintEqualToAnchor:_web.topAnchor
                                       constant:kToolbarTop],
    [_toolbar.heightAnchor constraintEqualToConstant:kXNToolbarHeight],
    [_toolbar.widthAnchor constraintLessThanOrEqualToConstant:kXNToolbarMaxWidth],
    [_toolbar.leadingAnchor
        constraintGreaterThanOrEqualToAnchor:_web.leadingAnchor
                                    constant:kToolbarSideMargin],
    [_toolbar.trailingAnchor
        constraintLessThanOrEqualToAnchor:_web.trailingAnchor
                                 constant:-kToolbarSideMargin],
    preferredWidth,
  ]);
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

- (void)modelDidChange:(NSNotification*)note {
  [self reload];
}

- (void)reload {
  [_sidebar reload];
  [_toolbar reload];
  XNTab* tab = _model.activeTab;
  _page.tab = tab;
  self.window.title = tab.title ?: @"Xenon";
  [_page.window invalidateCursorRectsForView:_page];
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
  _commandBar = bar;
  NSView* root = self.window.contentView;
  [root addSubview:bar];
  XNPinEdges(bar, root, NSEdgeInsetsZero);
  [root layoutSubtreeIfNeeded];
  bar.contentRect = [root convertRect:_web.frame toView:bar];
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
  static NSArray<NSString*>* const kEmojis =
      @[ @"🚀", @"🎨", @"📚", @"🎧", @"🌱", @"🧪", @"🎮", @"☕️", @"✈️", @"🔥" ];
  NSString* defaultEmoji = kEmojis[arc4random_uniform((uint32_t)kEmojis.count)];

  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"New Space";
  alert.informativeText = @"Pick an emoji and give the space a name.";
  [alert addButtonWithTitle:@"Create"];
  [alert addButtonWithTitle:@"Cancel"];
  NSTextField* emoji = [NSTextField textFieldWithString:defaultEmoji];
  emoji.alignment = NSTextAlignmentCenter;
  emoji.font = [NSFont systemFontOfSize:16];
  emoji.toolTip = @"Emoji";
  NSTextField* name = [NSTextField textFieldWithString:@""];
  name.placeholderString =
      [NSString stringWithFormat:@"Space %lu", _model.spaces.count + 1];
  NSStackView* fields = [NSStackView stackViewWithViews:@[ emoji, name ]];
  fields.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  fields.spacing = 8;
  fields.frame = NSMakeRect(0, 0, 220, 24);
  [emoji.widthAnchor constraintEqualToConstant:44].active = YES;
  alert.accessoryView = fields;
  alert.window.initialFirstResponder = name;
  __weak XNBrowserWindowController* weakSelf = self;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse response) {
                  if (response != NSAlertFirstButtonReturn) {
                    return;
                  }
                  NSString* title = name.stringValue.length
                                        ? name.stringValue
                                        : name.placeholderString;
                  // Keep only the first character (grapheme cluster).
                  NSString* chosen = emoji.stringValue;
                  chosen = chosen.length ? [chosen substringWithRange:
                                                       [chosen rangeOfComposedCharacterSequenceAtIndex:0]]
                                         : defaultEmoji;
                  [weakSelf.model addSpaceNamed:title emoji:chosen];
                  [weakSelf.toolbar.omnibox beginEditing];
                }];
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
  if (_model.selectedFavorite) {
    [_model closeSelectedFavorite];  // Tile stays; back to the space's tab.
    return;
  }
  XNSpace* space = _model.currentSpace;
  if (space.tabs.count <= 1 && _model.spaces.count == 1) {
    [self.window performClose:sender];
    return;
  }
  [_model closeTabAtIndex:space.activeIndex];
}

- (void)focusLocation:(id)sender {
  XNTab* tab = _model.activeTab;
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
  NSInteger n = [sender tag];
  NSInteger count = _model.currentSpace.tabs.count;
  // ⌘9 always selects the last tab, as in Chrome.
  [_model selectTabAtIndex:n == 9 ? count - 1 : n - 1];
}

- (void)selectNextSpace:(id)sender {
  [_sidebar animateToSpaceAtIndex:_model.currentSpaceIndex + 1];
}

- (void)selectPreviousSpace:(id)sender {
  [_sidebar animateToSpaceAtIndex:_model.currentSpaceIndex - 1];
}

- (void)selectSpaceByNumber:(id)sender {
  NSInteger n = [sender tag];
  NSInteger count = _model.spaces.count;
  // ⌃9 selects the last space, like ⌘9 for tabs.
  [_sidebar animateToSpaceAtIndex:n == 9 ? count - 1 : n - 1];
}

- (void)bookmarkPage:(id)sender {
  [_model toggleBookmarkOnActiveTab];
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
  _floatToggle.hidden = YES;
  _hotZone.hidden = _sidebarVisible || _peeking;
}

// Lines the floating toggle up with the standard traffic lights.
- (void)positionFloatingToggle {
  NSView* root = self.window.contentView;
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
        [self.window.contentView layoutSubtreeIfNeeded];
      }
      completionHandler:nil];
}

- (void)toggleSidebar:(id)sender {
  [self cancelPeekHide];
  if (!_sidebarVisible && _peeking) {
    // Pin the peeking sidebar open: it is already in place; only the web
    // contents make room.
    _peeking = NO;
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
                 duration:kSidebarToggleDuration];
}

#pragma mark Peek

- (void)cancelPeekHide {
  if (_hidePending) {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(endPeek)
                                               object:nil];
    _hidePending = NO;
  }
}

- (void)updatePeekFromPointer {
  if (_sidebarVisible) {
    return;
  }
  NSWindow* window = self.window;
  NSPoint p = std::isnan(XNBoxView.testPointerLocationInWindow.x)
                  ? window.mouseLocationOutsideOfEventStream
                  : XNBoxView.testPointerLocationInWindow;
  NSView* root = window.contentView;
  NSRect rootRect = [root convertRect:root.bounds toView:nil];
  BOOL inWindow = NSPointInRect(p, rootRect);
  if (!_peeking) {
    if (inWindow && p.x <= NSMinX(rootRect) + kHotZoneWidth) {
      [self beginPeek];
    }
    return;
  }
  if (_sidebar.tabDragActive) {
    [self cancelPeekHide];  // Never slide away under a tab drag.
    return;
  }
  // Peeking: the region is the left strip plus the sidebar itself.
  NSRect sidebarRect = [root convertRect:_sidebar.frame toView:nil];
  NSRect region = NSMakeRect(NSMinX(rootRect), NSMinY(rootRect),
                             NSMaxX(sidebarRect) + 2 - NSMinX(rootRect),
                             NSHeight(rootRect));
  if (inWindow && NSPointInRect(p, region)) {
    [self cancelPeekHide];
  } else {
    // Close as soon as the pointer leaves the sidebar.
    [self endPeek];
  }
}

- (void)beginPeek {
  if (_peeking || _sidebarVisible) {
    return;
  }
  [self cancelPeekHide];
  _peeking = YES;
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
  NSView* root = self.window.contentView;
  [root addSubview:_overlay];
  XNPinEdges(_overlay, root, NSEdgeInsetsZero);
  [root layoutSubtreeIfNeeded];
  NSView* anchor = _toolbar.omnibox.starButton;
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

#pragma mark Recently Archived

- (void)populateArchivedTabsMenu:(NSMenu*)menu {
  [menu removeAllItems];
  NSArray<XNTab*>* archived = _model.archivedTabs;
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

#pragma mark Validation

- (BOOL)validateMenuItem:(NSMenuItem*)item {
  SEL action = item.action;
  XNTab* tab = _model.activeTab;
  if (action == @selector(goBack:)) {
    return tab.backStack.count > 0;
  }
  if (action == @selector(goForward:)) {
    return tab.forwardStack.count > 0;
  }
  if (action == @selector(reloadPage:) || action == @selector(bookmarkPage:)) {
    return tab && !tab.isNewTabPage;
  }
  if (action == @selector(selectTabByNumber:)) {
    return _model.currentSpace.tabs.count > 0;
  }
  if (action == @selector(selectSpaceByNumber:)) {
    return item.tag == 9 || item.tag <= (NSInteger)_model.spaces.count;
  }
  if (action == @selector(selectNextSpace:)) {
    return _model.currentSpaceIndex + 1 < (NSInteger)_model.spaces.count;
  }
  if (action == @selector(selectPreviousSpace:)) {
    return _model.currentSpaceIndex > 0;
  }
  if (action == @selector(toggleSidebar:)) {
    item.title = _sidebarVisible ? @"Hide Sidebar" : @"Show Sidebar";
  }
  return YES;
}

#pragma mark NSWindowDelegate

- (void)windowDidEnterFullScreen:(NSNotification*)notification {
  [self setStandardWindowButtonsHidden:YES];
}

- (void)windowDidExitFullScreen:(NSNotification*)notification {
  [self updateChromeForSidebarState];
}

- (void)windowDidResize:(NSNotification*)notification {
  if (!_sidebarVisible && !_peeking) {
    [self positionFloatingToggle];
  }
}

@end
