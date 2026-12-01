// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"

#import <QuartzCore/QuartzCore.h>

#include <objc/message.h>

#include <algorithm>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "base/callback_list.h"
#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/raw_ptr.h"
#include "base/no_destructor.h"
#include "base/location.h"
#include "base/scoped_observation.h"
#include "base/task/sequenced_task_runner.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/lifetime/application_lifetime_desktop.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profiles_state.h"
#include "chrome/browser/ui/browser_tabstrip.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/create_browser_window.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_feature.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/views/frame/browser_view.h"
#include "chrome/common/pref_names.h"
#include "chrome/common/webui_url_constants.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "ui/base/base_window.h"
#import "ui/base/cocoa/command_dispatcher.h"
#include "ui/compositor/compositor.h"
#include "ui/compositor/compositor_observer.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/gfx/native_ui_types.h"
#include "ui/views/cocoa/native_widget_mac_ns_window_host.h"
#include "ui/views/widget/widget.h"
#include "url/gurl.h"

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

namespace {

// Longest wait for the incoming member's first frame before the views swap.
constexpr double kFrameWaitSeconds = 0.25;
// The views' crossfade at the end of a slide (ease-out).
constexpr double kFadeSeconds = 0.15;
// A woken page nobody asked to show (the slide never landed) is put back to
// sleep after this long.
constexpr double kHoldSeconds = 3;
// The backdrop covers a shown page that has no frame yet for at most this
// long (then the page shows, ready or not).
constexpr double kCoverCapSeconds = 4;
// Give up waiting for a Space's member after this long.
constexpr double kSwitchTimeoutSeconds = 20;
// A close the user asked for that leaves members behind (a beforeunload
// dialog said stay) is over after this long.
constexpr double kCloseSettleSeconds = 3;

struct Member {
  raw_ptr<BrowserWindowInterface> browser = nullptr;
  raw_ptr<xenon::XenonWindow> window = nullptr;
  __weak NSWindow* proxy = nil;
};

NSMutableArray<XNWindowHost*>* Hosts() {
  static NSMutableArray<XNWindowHost*>* hosts = [NSMutableArray array];
  return hosts;
}

// Browsers headed for a host until their Xenon window attaches: browser ->
// (host, Space id; 0 = the Space of its profile).
std::map<BrowserWindowInterface*, std::pair<__weak XNWindowHost*, NSInteger>>&
PendingBrowsers() {
  static base::NoDestructor<
      std::map<BrowserWindowInterface*, std::pair<__weak XNWindowHost*, NSInteger>>>
      pending;
  return *pending;
}

// The member being created right now: its Xenon window may attach while its
// browser is still being built (the first layout), before the browser is
// known.
struct Creating {
  __weak XNWindowHost* host = nil;
  NSInteger space = 0;
  raw_ptr<Profile> profile = nullptr;
};
Creating& CurrentCreation() {
  static base::NoDestructor<Creating> creating;
  return *creating;
}

bool Quitting() {
  return browser_shutdown::IsTryingToQuit() ||
         browser_shutdown::HasShutdownStarted();
}

// The member's own NSWindow (its proxy once adopted).
NSWindow* MemberNSWindow(xenon::XenonWindow* window) {
  views::View* view = window ? window->browser_view() : nullptr;
  views::Widget* widget = view ? view->GetWidget() : nullptr;
  return widget ? widget->GetNativeWindow().GetNativeNSWindow() : nil;
}

ui::Compositor* CompositorOf(xenon::XenonWindow* window) {
  views::View* view = window ? window->browser_view() : nullptr;
  views::Widget* widget = view ? view->GetWidget() : nullptr;
  return widget ? widget->GetCompositor() : nullptr;
}

// Calls |done| once after the compositor's next frame.
class FrameWaiter : public ui::CompositorObserver {
 public:
  FrameWaiter(ui::Compositor* compositor, base::OnceClosure done)
      : done_(std::move(done)) {
    observation_.Observe(compositor);
  }
  ~FrameWaiter() override = default;

  void OnCompositingAckDeprecated(ui::Compositor* compositor) override { Fire(); }
  void OnDidPresentCompositorFrame(ui::Compositor* compositor,
                                   uint32_t frame_token,
                                   const gfx::PresentationFeedback& feedback) override {
    Fire();
  }
  void OnCompositingShuttingDown(ui::Compositor* compositor) override {
    observation_.Reset();
    Fire();
  }

 private:
  void Fire() {
    if (done_) {
      // Never from inside the compositor's notification.
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
                                                               std::move(done_));
    }
  }
  base::OnceClosure done_;
  base::ScopedObservation<ui::Compositor, ui::CompositorObserver> observation_{this};
};

}  // namespace

@interface XNWindowHost ()
- (instancetype)initWithFrame:(NSRect)frame NS_DESIGNATED_INITIALIZER;
- (nullable NSWindow*)shownProxy;
+ (void)rememberShownProfiles;
+ (nullable XNWindowHost*)hostOfProxy:(NSWindow*)proxy sid:(NSInteger*)sid;
- (void)orderRequest:(NSInteger)sid show:(BOOL)show key:(BOOL)key;
- (void)memberGone:(NSInteger)gone;
@end

#pragma mark - Host window

@interface XNHostWindow ()
- (NSEvent*)xn_event:(NSEvent*)event forWindow:(NSWindow*)window;
- (NSWindow*)xn_proxy;
@end

// The host's own content view: every Space's content view and Xenon chrome
// live inside it (xenon::SharedWindowAdopt()). Its hit test never leaves its
// own subtree: AppKit (NSThemeFrame) forwards an unhandled event such as
// -cursorUpdate: from views outside the content view to this answer, so an
// answer outside it loops until the stack runs out. Chromium judges every
// mouse event in a page by [window.contentView hitTest:]
// (RenderWidgetHostViewCocoa -shouldIgnoreMouseEvent:): the topmost visible
// view, as AppKit routes the event, except that another Space's content view
// still on screen (the outgoing one of a crossfade) answers with the shown
// Space's.
// Test only: --xenon-selftest-regress=ghost|corner (read only while
// --xenon-selftest runs) restores the crossfade's earlier behaviour so the
// `shared-frames` assertions can be shown to catch it. ghost: the whole chrome
// of both members fades; corner: the page views are not masked to the page
// area.
static BOOL SelftestRegress(const char* what) {
  base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  return cl->HasSwitch("xenon-selftest") &&
         cl->GetSwitchValueASCII("xenon-selftest-regress") == what;
}

// The mouse buttons held down, for deferring a swap under a tab drag or a
// swipe. A --xenon-selftest run only ever drives synthesized events: the real
// mouse belongs to the person using the Mac, and a click of theirs in the
// middle of a measured switch deferred its prewake and its swap (the new
// sidebar beside the old page for ~10 frames).
static NSUInteger HeldMouseButtons() {
  if (base::CommandLine::ForCurrentProcess()->HasSwitch("xenon-selftest")) {
    return 0;
  }
  return NSEvent.pressedMouseButtons;
}

@interface XNHostContentView : NSView
@property(nonatomic, weak) XNHostWindow* hostWindow;
@end

@implementation XNHostContentView
- (NSView*)hitTest:(NSPoint)point {
  NSView* hit = [super hitTest:point];
  NSWindow* proxy = [_hostWindow xn_proxy];
  NSView* shown = proxy ? xenon::SharedWindowContentOf(proxy) : nil;
  if (!hit || hit == self || !shown || shown.hidden || shown.superview != self) {
    return hit;
  }
  NSView* top = hit;
  while (top.superview && top.superview != self) {
    top = top.superview;
  }
  if (top != shown && xenon::SharedWindowProxyOfView(top)) {
    return [shown hitTest:[self convertPoint:point fromView:self.superview]];
  }
  return hit;
}
@end

@implementation XNHostWindow {
  BOOL _simFullscreenOn;
  NSRect _simRestoredFrame;
}

@synthesize owner = _owner;
@synthesize activationIndependence = _activationIndependence;
@synthesize simulatesFullscreen = _simulatesFullscreen;
@synthesize toggleFullScreenCount = _toggleFullScreenCount;

- (NSWindowStyleMask)styleMask {
  const NSWindowStyleMask mask = [super styleMask];
  return _simFullscreenOn ? (mask | NSWindowStyleMaskFullScreen) : mask;
}

- (void)toggleFullScreen:(id)sender {
  ++_toggleFullScreenCount;
  if (!_simulatesFullscreen) {
    [super toggleFullScreen:sender];
    return;
  }
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  if (!_simFullscreenOn) {
    _simRestoredFrame = self.frame;
    [center postNotificationName:NSWindowWillEnterFullScreenNotification object:self];
    _simFullscreenOn = YES;
    [self setFrame:self.screen.frame display:YES];
    [center postNotificationName:NSWindowDidEnterFullScreenNotification object:self];
  } else {
    [center postNotificationName:NSWindowWillExitFullScreenNotification object:self];
    _simFullscreenOn = NO;
    [self setFrame:_simRestoredFrame display:YES];
    [center postNotificationName:NSWindowDidExitFullScreenNotification object:self];
  }
}

- (NSWindow*)xn_proxy {
  return _owner.shownProxy;
}

- (BOOL)canBecomeKeyWindow {
  return YES;
}

- (NSView*)xn_realContentView {
  return [super contentView];
}

- (BOOL)canBecomeMainWindow {
  return YES;
}

// Option-key equivalents (extensions) and redispatched key events, as
// Chromium's own browser window does, for the shown member.
- (void)sendEvent:(NSEvent*)event {
  NSWindow* proxy = self.xn_proxy;
  if ([proxy respondsToSelector:@selector(commandDispatcher)]) {
    CommandDispatcher* dispatcher =
        [(NSWindow<CommandDispatchingWindow>*)proxy commandDispatcher];
    const BOOL key = event.type == NSEventTypeKeyDown || event.type == NSEventTypeKeyUp;
    NSEvent* forProxy =
        key && event.window != proxy ? [self xn_event:event forWindow:proxy] : event;
    if ([dispatcher preSendEvent:forProxy ?: event]) {
      return;
    }
  }
  [super sendEvent:event];
}

// Key equivalents run through the shown member's CommandDispatcher (browser
// shortcuts before / after the page); its view walk comes back here.
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  NSWindow* proxy = self.xn_proxy;
  if (proxy && event.type == NSEventTypeKeyDown) {
    // Chromium resolves the event's window to a widget (its focus manager's
    // accelerators, extension shortcuts): the shown Space's.
    NSEvent* forProxy = event.window == proxy ? event : [self xn_event:event forWindow:proxy];
    return [proxy performKeyEquivalent:forProxy ?: event];
  }
  return [super performKeyEquivalent:event];
}

- (NSEvent*)xn_event:(NSEvent*)event forWindow:(NSWindow*)window {
  return [NSEvent keyEventWithType:event.type
                          location:event.locationInWindow
                     modifierFlags:event.modifierFlags
                         timestamp:event.timestamp
                      windowNumber:window.windowNumber
                           context:nil
                        characters:event.characters
       charactersIgnoringModifiers:event.charactersIgnoringModifiers
                         isARepeat:event.ARepeat
                           keyCode:event.keyCode];
}

- (BOOL)xn_viewsPerformKeyEquivalent:(NSEvent*)event {
  return [super performKeyEquivalent:event];
}

// Main menu items (nil-targeted -commandDispatch:) and their validation.
- (void)commandDispatch:(id)sender {
  NSWindow* proxy = self.xn_proxy;
  if ([proxy respondsToSelector:@selector(commandDispatch:)]) {
    [(NSWindow<CommandDispatchingWindow>*)proxy commandDispatch:sender];
  }
}

- (void)commandDispatchUsingKeyModifiers:(id)sender {
  NSWindow* proxy = self.xn_proxy;
  if ([proxy respondsToSelector:@selector(commandDispatchUsingKeyModifiers:)]) {
    [(NSWindow<CommandDispatchingWindow>*)proxy commandDispatchUsingKeyModifiers:sender];
  }
}

- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item {
  const SEL action = item.action;
  if (action == @selector(commandDispatch:) ||
      action == @selector(commandDispatchUsingKeyModifiers:)) {
    NSWindow* proxy = self.xn_proxy;
    return proxy ? [proxy validateUserInterfaceItem:item] : NO;
  }
  return [super validateUserInterfaceItem:item];
}

// Close Window (menu, Xenon's close button): every Space of the window.
- (void)performClose:(id)sender {
  XNWindowHost* owner = _owner;
  if (owner) {
    [owner closeWindow];
  } else {
    [super performClose:sender];
  }
}

- (BOOL)isRestorable {
  return NO;
}

@end

#pragma mark - Host

namespace {

// BrowserCollection::FindBrowserWithWindow() hook: the host window stands for
// its shown Space.
BrowserWindowInterface* ResolveSharedWindow(const gfx::NativeWindow& native) {
  NSWindow* window = native.GetNativeNSWindow();
  if (![window isKindOfClass:XNHostWindow.class]) {
    return nullptr;
  }
  XNWindowHost* host = ((XNHostWindow*)window).owner;
  xenon::XenonWindow* shown = host.shownWindow;
  return shown ? shown->browser() : nullptr;
}

// views' NativeView -> widget lookup for a view in the host window (which
// no widget owns): its Space's widget.
views::NativeWidgetMacNSWindowHost* ResolveNativeView(gfx::NativeView view) {
  NSWindow* proxy = xenon::SharedWindowProxyOfView(view.GetNativeNSView());
  return proxy ? views::NativeWidgetMacNSWindowHost::GetFromNativeWindow(
                     gfx::NativeWindow(proxy))
               : nullptr;
}

void InstallOnce() {
  static bool installed = false;
  if (installed) {
    return;
  }
  installed = true;
  xenon::SetSharedWindowResolver(&ResolveSharedWindow);
  views::NativeWidgetMacNSWindowHost::SetNativeViewResolver(&ResolveNativeView);
  xenon::SharedWindowSetOrderRequestHandler(^(NSWindow* proxy, BOOL show, BOOL key) {
    NSInteger sid = 0;
    XNWindowHost* host = [XNWindowHost hostOfProxy:proxy sid:&sid];
    DVLOG(1) << "XENON-HOST order request space=" << sid << " show=" << show
             << " key=" << key;
    [host orderRequest:sid show:show key:key];
  });
  xenon::SharedWindowSetCloseHandler(^(NSWindow* proxy) {
    NSInteger sid = 0;
    XNWindowHost* host = [XNWindowHost hostOfProxy:proxy sid:&sid];
    [host memberGone:sid];
  });
  // Quitting: Chromium reopens every profile that had a browser (hidden
  // members included) when "Continue where you left off" is on. Only the
  // shown Spaces are recorded; ProfileManager stops updating the list once
  // closing all browsers started.
  static base::NoDestructor<base::CallbackListSubscription> subscription(
      chrome::AddClosingAllBrowsersCallback(base::BindRepeating([](bool closing) {
        if (closing) {
          [XNWindowHost rememberShownProfiles];
        }
      })));
}

}  // namespace

@implementation XNWindowHost {
  XNHostWindow* _hostWindow;
  XNShellState* _shellState;
  std::map<NSInteger, Member> _members;
  std::set<NSInteger> _creating;
  // Spaces whose Browser is being made again after its last tab left: they
  // arrive showing their empty state.
  std::set<NSInteger> _emptyOnArrival;
  NSInteger _shown;
  NSInteger _wanted;
  NSDate* _wantedSince;
  BOOL _pumpScheduled;
  BOOL _swapping;
  BOOL _closing;
  NSMutableArray* _hostObservers;
  // The swap in flight: its token and the incoming member's frame wait.
  NSUInteger _swapToken;
  NSInteger _incoming;  // The Space a swap in flight shows.
  NSDate* _swapStarted;
  std::unique_ptr<FrameWaiter> _frameWaiter;
  double _lastSwapWait;
  BOOL _lastSwapGotFrame;
  BOOL _lastSwapPageReady;
  // The incoming page is awake before the slide lands: the swap holds until
  // -showSpace: (the slide's end) releases it.
  BOOL _holdReveal;
  BOOL _heldReady;
  // The crossfade: the outgoing member stays shown to Chromium and in the view
  // tree until it ends.
  BOOL _fading;
  NSUInteger _fadeToken;
  NSInteger _fadeFrom;
  __weak NSView* _fadeOldContent;
  __weak NSView* _fadeOldRoot;
  __weak NSView* _fadeNewContent;
  __weak NSView* _fadeNewRoot;
  NSTimer* _fadeTimer;
  CFTimeInterval _fadeStart;
  BOOL _fadeOldAbove;
  // The live slide: both Spaces' page views stacked in the page area
  // (clipped to the outgoing Space's page area), blended by the sidebar's
  // slide progress.
  BOOL _live;
  NSInteger _liveFrom;
  NSInteger _liveTo;
  CGFloat _liveProgress;
  // The incoming page's view is above the outgoing one in the window (the
  // members' views are never reordered): it fades in; else the outgoing one
  // fades out over it. Either way the page area shows
  // (1 - p) outgoing + p incoming.
  BOOL _liveNewAbove;
  __weak NSView* _liveOldContent;
  __weak NSView* _liveNewContent;
  __weak XNBrowserWindowController* _liveMaskChrome;
  // The shown page has no frame yet: its Space's backdrop covers it.
  NSUInteger _coverToken;
  NSInteger _coveredSpace;
  NSInteger _pageCoverCount;
  NSTimer* _coverTimer;
  std::unique_ptr<FrameWaiter> _coverWaiter;
  // The window's first page is not on screen yet: other Spaces' members wait
  // (making a Browser blocks the main thread, the page's frame behind it).
  BOOL _deferMembers;
  int _coverFrames;
  double _lastRevealTime;
  BOOL _firstShowRecorded;
  BOOL _firstShowHadChrome;
  BOOL _firstShowPageOk;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super init])) {
    InstallOnce();
    const NSWindowStyleMask mask =
        NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
        NSWindowStyleMaskFullSizeContentView;
    XNHostWindow* window = [[XNHostWindow alloc]
        initWithContentRect:[NSWindow contentRectForFrameRect:frame styleMask:mask]
                  styleMask:mask
                    backing:NSBackingStoreBuffered
                      defer:NO];
    window.owner = self;
    window.releasedWhenClosed = NO;
    window.titlebarAppearsTransparent = YES;
    window.titleVisibility = NSWindowTitleHidden;
    // Opaque inside the rounded shape (non-opaque only for the corners): a
    // page hole without a frame yet, and the chrome glass, never show or
    // refract the desktop / other apps behind the window (I8).
    window.backgroundColor = XNTheme.windowBase;
    window.opaque = NO;
    window.hasShadow = YES;
    window.minSize = NSMakeSize(820, 560);
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary;
    window.animationBehavior = NSWindowAnimationBehaviorDocumentWindow;
    window.restorable = NO;
    window.title = @"Xenon";
    XNHostContentView* content = [[XNHostContentView alloc] init];
    content.hostWindow = window;
    window.contentView = content;
    [window setFrame:frame display:NO];
    _hostWindow = window;
    [Hosts() addObject:self];
    [self observeHost];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(registryChanged:)
                                               name:XNSpaceRegistryDidChangeNotification
                                             object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(memberChanged:)
                                               name:XNSpaceStoreDidChangeNotification
                                             object:nil];
  }
  return self;
}

- (instancetype)init {
  return [self initWithFrame:NSMakeRect(0, 0, 1200, 800)];
}

#pragma mark Lookup

+ (NSArray<XNWindowHost*>*)allHosts {
  return [Hosts() copy];
}

+ (XNWindowHost*)hostOfWindow:(xenon::XenonWindow*)window sid:(NSInteger*)sid {
  for (XNWindowHost* host in Hosts()) {
    for (const auto& [space, member] : host->_members) {
      if (member.window == window) {
        if (sid) {
          *sid = space;
        }
        return host;
      }
    }
  }
  return nil;
}

+ (XNWindowHost*)hostOfModel:(XNChromiumBrowserModel*)model {
  if (!model) {
    return nil;
  }
  for (XNWindowHost* host in Hosts()) {
    for (const auto& [sid, member] : host->_members) {
      if (member.window && member.window->model() == model) {
        return host;
      }
    }
  }
  return nil;
}

+ (XNWindowHost*)hostOfBrowser:(BrowserWindowInterface*)browser {
  for (XNWindowHost* host in Hosts()) {
    for (const auto& [sid, member] : host->_members) {
      if (member.browser == browser) {
        return host;
      }
    }
  }
  return nil;
}

+ (XNWindowHost*)hostOfProxy:(NSWindow*)proxy sid:(NSInteger*)sid {
  for (XNWindowHost* host in Hosts()) {
    for (const auto& [space, member] : host->_members) {
      if (member.proxy && member.proxy == proxy) {
        *sid = space;
        return host;
      }
    }
  }
  return nil;
}

+ (BrowserWindowInterface*)shownBrowserFor:(BrowserWindowInterface*)browser {
  XNWindowHost* host = [self hostOfBrowser:browser];
  if (!host || host->_closing || !host->_shown) {
    return nullptr;
  }
  auto shown = host->_members.find(host->_shown);
  if (shown == host->_members.end() || shown->second.browser == browser) {
    return nullptr;
  }
  return shown->second.browser.get();
}

- (XNHostWindow*)hostWindow {
  return _hostWindow;
}

- (NSWindow*)shownProxy {
  auto it = _members.find(_shown);
  return it == _members.end() ? nil : it->second.proxy;
}

- (NSInteger)shownSpaceID {
  return _shown;
}

- (BOOL)swapping {
  return _swapping || _fading;
}

- (BOOL)fading {
  return _fading;
}

- (BOOL)liveSliding {
  return _live;
}

- (NSInteger)liveSlideTarget {
  return _live ? _liveTo : 0;
}

- (CGFloat)liveSlideProgress {
  return _live ? _liveProgress : 0;
}

- (BOOL)pageCovered {
  return _coveredSpace != 0;
}

- (NSInteger)pageCoverCount {
  return _pageCoverCount;
}

- (double)lastRevealTime {
  return _lastRevealTime;
}

- (BOOL)firstShowRecorded {
  return _firstShowRecorded;
}

- (BOOL)firstShowHadChrome {
  return _firstShowHadChrome;
}

- (BOOL)firstShowPageOk {
  return _firstShowPageOk;
}

- (double)lastSwapWait {
  return _lastSwapWait;
}

- (BOOL)lastSwapGotFrame {
  return _lastSwapGotFrame;
}

- (BOOL)lastSwapPageReady {
  return _lastSwapPageReady;
}

- (NSInteger)targetSpaceID {
  if (_swapping && _incoming) {
    return _incoming;
  }
  return _wanted ?: _shown;
}

- (xenon::XenonWindow*)windowForSpace:(NSInteger)spaceID {
  auto it = _members.find(spaceID);
  return it == _members.end() ? nullptr : it->second.window.get();
}

- (xenon::XenonWindow*)shownWindow {
  auto it = _members.find(_shown);
  return it == _members.end() ? nullptr : it->second.window.get();
}

- (NSArray<NSValue*>*)memberWindows {
  NSMutableArray* out = [NSMutableArray array];
  if (xenon::XenonWindow* shown = self.shownWindow) {
    [out addObject:[NSValue valueWithPointer:shown]];
  }
  for (const auto& [sid, member] : _members) {
    if (sid != _shown && member.window) {
      [out addObject:[NSValue valueWithPointer:member.window.get()]];
    }
  }
  return out;
}

- (XNChromiumBrowserModel*)modelForSpace:(NSInteger)spaceID {
  auto it = _members.find(spaceID);
  return it == _members.end() || !it->second.window ? nil
                                                    : it->second.window->model();
}

- (NSWindow*)proxyForSpace:(NSInteger)spaceID {
  auto it = _members.find(spaceID);
  return it == _members.end() ? nil : it->second.proxy;
}

- (BOOL)isSpaceReady:(NSInteger)spaceID {
  XNChromiumBrowserModel* model = [self modelForSpace:spaceID];
  return model && model.readyForSpaces &&
         xenon::SharedWindowHostOf(_members[spaceID].proxy) == _hostWindow;
}

#pragma mark Attach / detach

+ (NSInteger)spaceIDForNewBrowser:(BrowserWindowInterface*)browser {
  auto& pending = PendingBrowsers();
  auto it = browser ? pending.find(browser) : pending.end();
  if (it != pending.end()) {
    return it->second.second;
  }
  Creating& creating = CurrentCreation();
  if (browser && creating.host && creating.profile == browser->GetProfile()) {
    return creating.space;
  }
  return 0;
}

+ (XNShellState*)shellStateForBrowser:(BrowserWindowInterface*)browser {
  auto it = PendingBrowsers().find(browser);
  XNWindowHost* host = it != PendingBrowsers().end() ? it->second.first : nil;
  if (!host) {
    return [[XNShellState alloc] init];
  }
  // Made with the first member's chrome: by then the saved values are read
  // (the host itself exists earlier).
  if (!host->_shellState) {
    host->_shellState = [[XNShellState alloc] init];
  }
  return host->_shellState;
}

+ (NSWindow*)hostWindowForNewBrowser:(BrowserWindowInterface*)browser
                           ownWindow:(NSWindow*)own {
  if (!browser || !own || !xenon::IsEnabled()) {
    return nil;
  }
  auto& pending = PendingBrowsers();
  auto it = pending.find(browser);
  XNWindowHost* host = nil;
  if (it != pending.end()) {
    host = it->second.first;
  } else {
    Creating& creating = CurrentCreation();
    if (creating.host && creating.profile == browser->GetProfile()) {
      host = creating.host;
      pending[browser] = {creating.host, creating.space};
    } else {
      // A Browser Chromium made by itself (startup, Cmd+N, a tab dragged
      // out, a link for a profile with no window): a new Xenon window.
      XNSpaceRegistry* registry = XNSpaceRegistry.shared;
      if (!registry || ![registry spaceForProfile:browser->GetProfile()]) {
        return nil;  // Incognito, guest, system profile.
      }
      host = [[XNWindowHost alloc] initWithFrame:own.frame];
      pending[browser] = {host, 0};
    }
  }
  DVLOG(1) << "XENON-HOST host for new browser: host=" << (host != nil);
  return host && !host->_closing ? host->_hostWindow : nil;
}

+ (void)attachWindow:(xenon::XenonWindow*)window {
  XNChromiumBrowserModel* model = window->model();
  auto& pending = PendingBrowsers();
  auto it = pending.find(window->browser());
  if (it == pending.end()) {
    return;
  }
  XNWindowHost* host = it->second.first;
  NSInteger sid = it->second.second;
  pending.erase(it);
  if (!host) {
    return;
  }
  NSWindow* proxy = MemberNSWindow(window);
  if (!model || model.privateWindow || model.ownSpaceID <= 0 ||
      xenon::SharedWindowHostOf(proxy) != host->_hostWindow) {
    LOG(ERROR) << "XENON-HOST a browser meant for a host could not join it";
    [host dropIfEmpty];
    return;
  }
  if (!sid) {
    sid = model.ownSpaceID;
  }
  auto existing = host->_members.find(sid);
  if (sid != model.ownSpaceID ||
      (existing != host->_members.end() && existing->second.window)) {
    LOG(ERROR) << "XENON-HOST a second Browser for Space " << sid;
    return;
  }
  host->_members[sid] = Member{window->browser(), window, proxy};
  DVLOG(1) << "XENON-HOST attach space=" << sid << " members=" << host->_members.size();
  [host setMember:sid shown:NO];
  [host memberChanged:nil];
  if (proxy && xenon::SharedWindowIsProxy(proxy) && !host->_shown &&
      host->_members.size() == 1) {
    // The first member: the window comes on screen when Chromium shows it
    // (an -orderRequest:), then every other Space gets its member once the
    // shown page is on screen (-uncoverPage): making a Browser keeps the main
    // thread busy for a second or more, and the first page's frame waited
    // behind it (a see-through page area at launch). This is the fallback.
    __weak XNWindowHost* weak = host;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(),
                   ^{
                     [weak ensureMembers];
                   });
  }
  [host pump];
}

+ (void)detachWindow:(xenon::XenonWindow*)window {
  NSInteger gone = 0;
  XNWindowHost* host = [self hostOfWindow:window sid:&gone];
  if (!host) {
    return;
  }
  [host memberGone:gone];
}

- (void)memberGone:(NSInteger)gone {
  auto it = _members.find(gone);
  if (it == _members.end()) {
    return;
  }
  [self endLiveSlide:YES];
  if (_coveredSpace == gone) {
    [self uncoverPage];
  }
  [self endFade];
  it = _members.find(gone);
  NSWindow* proxy = it->second.proxy;
  if (xenon::SharedWindowIsProxy(proxy)) {
    xenon::SharedWindowRelease(proxy);
  }
  const BOOL wasShown = gone == _shown;
  _members.erase(it);
  DVLOG(1) << "XENON-HOST member gone space=" << gone << " shown=" << wasShown
           << " closing=" << _closing << " left=" << _members.size();
  if (_members.empty()) {
    [self teardown];
    return;
  }
  if (_closing || Quitting()) {
    if (wasShown) {
      _shown = 0;
      [_hostWindow orderOut:nil];  // The rest is closing too.
    }
    return;
  }
  if (wasShown) {
    // Its Browser closed (its last tab left: closed by the page, dragged
    // out): the window stays and stays on that Space (Arc), showing its empty
    // state through another member's chrome until the Space's Browser is
    // made again. A deleted Space never gets here (-registryChanged: leaves
    // it first).
    _shown = 0;
    if (_swapping) {
      [self cancelSwap];
    }
    const BOOL stays = [XNSpaceRegistry.shared spaceWithID:gone] != nil;
    const NSInteger next = [self nextReadySpaceAfter:gone];
    if (next) {
      [self revealSpace:next];
      if (stays) {
        [[self modelForSpace:next] displaySpace:gone];
        _emptyOnArrival.insert(gone);
        _wanted = gone;
        _wantedSince = [NSDate date];
      }
    } else {
      for (const auto& [sid, member] : _members) {
        _wanted = sid;
        _wantedSince = [NSDate date];
        break;
      }
    }
  }
  __weak XNWindowHost* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf ensureMembers];
    [weakSelf pump];
  });
}

// The ready Space to show instead of |gone|: where the window was going,
// else the next in the registry's order, else the one before.
- (NSInteger)nextReadySpaceAfter:(NSInteger)gone {
  // Where the window was going: a swap in flight, a wanted Space, the Space
  // the shown sidebar slid to (Delete Space slides to a neighbour first).
  const NSInteger displayed = [self modelForSpace:_shown].displayedSpaceID;
  for (NSInteger sid : {_swapping ? _incoming : 0, _wanted, displayed}) {
    if (sid && sid != gone && [self isSpaceReady:sid]) {
      return sid;
    }
  }
  NSArray<XNStoredSpace*>* spaces = XNSpaceRegistry.shared.spaces;
  NSInteger index = -1;
  for (NSUInteger i = 0; i < spaces.count; ++i) {
    if (spaces[i].identifier == gone) {
      index = (NSInteger)i;
    }
  }
  NSInteger before = 0;
  NSInteger after = 0;
  for (NSInteger i = 0; i < (NSInteger)spaces.count; ++i) {
    const NSInteger sid = spaces[i].identifier;
    if (sid == gone || ![self isSpaceReady:sid]) {
      continue;
    }
    if (index < 0 || i > index) {
      after = after ?: sid;
    } else {
      before = sid;
    }
  }
  if (after || before) {
    return after ?: before;
  }
  for (const auto& [sid, member] : _members) {
    if (sid != gone && [self isSpaceReady:sid]) {
      return sid;
    }
  }
  return 0;
}

- (void)dropIfEmpty {
  if (_members.empty()) {
    [self teardown];
  }
}

- (void)teardown {
  DVLOG(1) << "XENON-HOST teardown";
  [self cancelSwap];
  [self stopObservingHost];
  [NSNotificationCenter.defaultCenter removeObserver:self];
  _closing = YES;
  _shown = 0;
  _hostWindow.owner = nil;
  [_hostWindow orderOut:nil];
  [_hostWindow close];
  [Hosts() removeObjectIdenticalTo:self];
}

#pragma mark Members

// Every Space gets its member (hidden), created from its profile.
- (void)ensureMembers {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (!registry || _closing || Quitting() || _members.empty() || _deferMembers) {
    return;
  }
  for (XNStoredSpace* space in registry.spaces) {
    const NSInteger sid = space.identifier;
    if (_members.count(sid) || _creating.count(sid)) {
      continue;
    }
    _creating.insert(sid);
    __weak XNWindowHost* weakSelf = self;
    [registry loadProfileForSpace:space
                       completion:^(Profile* profile) {
                         [weakSelf createMemberForSpace:sid profile:profile];
                       }];
  }
}

- (void)createMemberForSpace:(NSInteger)sid profile:(Profile*)profile {
  _creating.erase(sid);
  DVLOG(1) << "XENON-HOST create member space=" << sid << " profile=" << (profile != nullptr);
  if (!profile || _closing || Quitting() || _members.count(sid) || _members.empty() ||
      ![XNSpaceRegistry.shared spaceWithID:sid]) {
    return;
  }
  BrowserWindowCreateParams params(profile, /*from_user_gesture=*/false);
  params.initial_bounds = gfx::ScreenRectFromNSRect(_hostWindow.frame);
  params.omit_from_session_restore = true;
  params.should_trigger_session_restore = false;
  Creating& creating = CurrentCreation();
  creating.host = self;
  creating.space = sid;
  creating.profile = profile;
  BrowserWindowInterface* browser = CreateBrowserWindow(std::move(params));
  if (!browser) {
    creating = Creating();
    return;
  }
  if (!_members.count(sid)) {
    PendingBrowsers()[browser] = {self, sid};
  }
  chrome::AddTabAt(browser, GURL(chrome::kChromeUINewTabURL), -1, true);
  // The Xenon window attaches on the first layout; lay the member out now so
  // it is ready to be shown.
  if (BrowserView* view = BrowserView::GetBrowserViewForBrowser(browser)) {
    if (views::Widget* widget = view->GetWidget()) {
      view->InvalidateLayout();
      widget->LayoutRootViewIfNecessary();
    }
  }
  creating = Creating();
}

- (void)registryChanged:(NSNotification*)note {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (_closing || !registry) {
    return;
  }
  // A deleted Space: leave it first if it is shown, then close its member.
  // A Space moved to another profile: the same, then a member of its new
  // profile is made (-ensureMembers) and the window goes back to it.
  std::vector<NSInteger> doomed;
  std::set<NSInteger> moved;
  for (const auto& [sid, member] : _members) {
    if (![registry spaceWithID:sid]) {
      doomed.push_back(sid);
    } else if (member.browser &&
               ![registry space:sid isBackedByProfile:member.browser->GetProfile()]) {
      doomed.push_back(sid);
      moved.insert(sid);
    }
  }
  for (NSInteger sid : doomed) {
    if (sid == _shown) {
      const NSInteger next = [self nextReadySpaceAfter:sid];
      if (!next || ![self showSpaceNow:next]) {
        continue;  // Nothing to show instead (never the last Space).
      }
      if (moved.count(sid)) {
        // Back to it once its new browser is ready (its empty state shows
        // through the shown member meanwhile).
        [[self modelForSpace:next] displaySpace:sid];
        _emptyOnArrival.insert(sid);
        _wanted = sid;
        _wantedSince = [NSDate date];
      }
    }
    auto it = _members.find(sid);
    BrowserWindowInterface* browser = it->second.browser;
    NSWindow* proxy = it->second.proxy;
    _members.erase(it);
    if (xenon::SharedWindowIsProxy(proxy)) {
      xenon::SharedWindowRelease(proxy);
    }
    if (browser && browser->GetWindow()) {
      browser->GetWindow()->Close();
    }
  }
  [self ensureMembers];
  [self memberChanged:nil];
}

// A member's rows changed: the shown member may be displaying them (the
// neighbour page of a swipe, a Space it is switching to).
- (void)memberChanged:(NSNotification*)note {
  XNChromiumBrowserModel* changed = note.object;
  if (note && ![changed isKindOfClass:XNChromiumBrowserModel.class]) {
    return;
  }
  XNChromiumBrowserModel* shown = [self modelForSpace:_shown];
  if (!shown || changed == shown) {
    return;
  }
  if (note) {
    BOOL mine = NO;
    for (const auto& [sid, member] : _members) {
      mine |= member.window && member.window->model() == changed;
    }
    if (!mine) {
      return;
    }
  }
  [shown groupMemberChanged];
}

// Shows or hides one member inside the window: its views (Chromium's content
// view and its Xenon chrome) and what Chromium is told (visible, key).
- (void)setMember:(NSInteger)sid shown:(BOOL)shown {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window) {
    return;
  }
  NSWindow* proxy = it->second.proxy;
  if (!shown) {
    it->second.window->controller().memberHidden = YES;
  }
  if (xenon::SharedWindowIsProxy(proxy)) {
    xenon::SharedWindowSyncFrame(proxy);
    xenon::SharedWindowSetShown(proxy, shown);
  }
  if (shown) {
    it->second.window->controller().memberHidden = NO;
    // Members' page views share one parent, the earlier member's above the
    // later's: the shown member's chrome (sidebar, shadow) is always topmost.
    [it->second.window->controller() raiseChromeRoot];
  }
}

#pragma mark Showing the window

// Chromium asked a member's proxy to come on screen (Show(), Activate(), a
// link from another app) or to go (Hide()). Called from inside Chromium.
- (void)orderRequest:(NSInteger)sid show:(BOOL)show key:(BOOL)key {
  if (!sid || _closing || Quitting() || !show) {
    return;  // Hide(): the member is closing; the host decides what shows.
  }
  if (!_shown) {
    // The first show: this Space is the window's, the window comes on screen.
    // Its views are shown first, so the window's first frame on screen has
    // its chrome (ordering it in displays it at once).
    [self revealSpace:sid];
    [self orderHostFront:key];
    return;
  }
  __weak XNWindowHost* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNWindowHost* me = weakSelf;
    if (!me || me->_closing) {
      return;
    }
    if (sid != me->_shown && me->_members.count(sid)) {
      [me adoptShownSpace:sid];
    }
    [me orderHostFront:key];
  });
}

- (void)orderHostFront:(BOOL)key {
  NSWindow* window = _hostWindow;
  if (window.miniaturized) {
    [window deminiaturize:nil];
  }
  const BOOL wasVisible = window.visible;
  if (!wasVisible && !_firstShowRecorded) {
    _firstShowRecorded = YES;
    auto it = _members.find(_shown);
    if (it != _members.end() && it->second.window) {
      XNBrowserWindowController* c = it->second.window->controller();
      NSView* root = c.chromeRootView;
      _firstShowHadChrome = root && !root.hiddenOrHasHiddenAncestor && !c.memberHidden;
      _firstShowPageOk = c.emptyStateVisible || c.pageHoleClosed || [self pageDrawnForSpace:_shown];
    }
  }
  if (key) {
    // As Chromium does for its own windows: key within the app (menus,
    // nil-targeted actions); this never activates the app.
    [window makeKeyAndOrderFront:nil];
  } else if (!wasVisible) {
    [window orderWindow:NSWindowAbove relativeTo:0];
  }
  if (!wasVisible) {
    [self pokeMembers];
  }
}

- (void)pokeMembers {
  for (const auto& [sid, member] : _members) {
    if (xenon::SharedWindowIsProxy(member.proxy)) {
      xenon::SharedWindowSyncFrame(member.proxy);
      xenon::SharedWindowPokeVisibility(member.proxy);
    }
  }
}

#pragma mark Switching

- (void)showSpace:(NSInteger)spaceID {
  if (_live && spaceID == _liveTo && _swapping && _incoming == spaceID) {
    // The live slide landed: the incoming page is fully blended in, the
    // chrome and Chromium's state swap now (an unready page stays covered by
    // the backdrop until its first frame).
    _wanted = 0;
    _lastSwapWait = 0;
    _lastSwapGotFrame = _heldReady;
    _lastSwapPageReady = [self pageReadyForSpace:spaceID];
    [self revealSpace:spaceID];
    return;
  }
  if (_swapping && _holdReveal) {
    // The slide landed. Its Space's page is awake: swap now, or as soon as
    // it has its frame.
    if (spaceID == _incoming && HeldMouseButtons() == 0) {
      _wanted = 0;
      [self releaseHold];
      return;
    }
    [self cancelSwap];
  }
  DVLOG(1) << "XENON-HOST showSpace " << spaceID << " shown=" << _shown;
  if (spaceID <= 0 || spaceID == _shown) {
    _wanted = 0;
    return;
  }
  _wanted = spaceID;
  _wantedSince = [NSDate date];
  [self ensureMembers];
  [self pump];
}

- (BOOL)showSpaceNow:(NSInteger)spaceID {
  if (spaceID == _shown && !_swapping) {
    return YES;
  }
  if (![self isSpaceReady:spaceID]) {
    return NO;
  }
  _wanted = 0;
  if (_swapping) {
    [self cancelSwap];
  }
  [self revealSpace:spaceID];
  return YES;
}

- (void)pump {
  if (!_wanted || _wanted == _shown || _closing) {
    _wanted = 0;
    return;
  }
  if (![XNSpaceRegistry.shared spaceWithID:_wanted] ||
      -_wantedSince.timeIntervalSinceNow > kSwitchTimeoutSeconds) {
    // Gone, or its member never came: the shown member shows its own Space.
    _wanted = 0;
    [[self modelForSpace:_shown] spaceShown];
    return;
  }
  // A held mouse button: a tab drag may be dwelling at the sidebar's edge or
  // a swipe may still be tracking; the window must not change under it.
  if (![self isSpaceReady:_wanted] || HeldMouseButtons() != 0 || _swapping) {
    if (!_pumpScheduled) {
      _pumpScheduled = YES;
      __weak XNWindowHost* weakSelf = self;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC),
                     dispatch_get_main_queue(), ^{
                       XNWindowHost* me = weakSelf;
                       if (me) {
                         me->_pumpScheduled = NO;
                         [me pump];
                       }
                     });
    }
    return;
  }
  const NSInteger target = _wanted;
  _wanted = 0;
  [self swapTo:target];
}

- (void)slideNearlyLandedAtSpace:(NSInteger)sid {
  if (_live) {
    return;  // The pages blend with the slide; they swap when it lands.
  }
  if (_swapping && _holdReveal && sid == _incoming && HeldMouseButtons() == 0) {
    _wanted = 0;
    [self releaseHold];
  }
}

- (void)prewakeSpace:(NSInteger)sid {
  if (sid <= 0 || sid == _shown || _closing || Quitting() ||
      HeldMouseButtons() != 0 || ![self isSpaceReady:sid]) {
    return;
  }
  if (_swapping && _incoming == sid) {
    return;
  }
  NSWindow* window = _hostWindow;
  if (!_shown || !window.visible || window.miniaturized) {
    return;
  }
  if (_swapping) {
    [self cancelSwap];
  }
  [self beginSwapTo:sid hold:YES];
}

// The swap: the incoming member's page starts drawing (still hidden), the
// views swap once it has a frame.
- (void)swapTo:(NSInteger)sid {
  [self beginSwapTo:sid hold:NO];
}

// |hold|: the wake comes before the slide lands, so the swap waits for
// -releaseHold.
- (void)beginSwapTo:(NSInteger)sid hold:(BOOL)hold {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window || sid == _shown) {
    return;
  }
  NSWindow* window = _hostWindow;
  if (!_shown || !window.visible || window.miniaturized) {
    [self revealSpace:sid];
    return;
  }
  DVLOG(1) << "XENON-HOST swap to " << sid << " from " << _shown << " hold=" << hold;
  if (!hold) {
    }
  [self endFade];
  _swapping = YES;
  _holdReveal = hold;
  _heldReady = NO;
  _incoming = sid;
  _swapStarted = [NSDate date];
  const NSUInteger token = ++_swapToken;
  Member& incoming = it->second;
  if (_emptyOnArrival.count(sid)) {
    [incoming.window->model() showEmptyState];
  }
  [incoming.window->model() spaceShown];
  [incoming.window->controller() flushPendingReload];
  xenon::SharedWindowSyncFrame(incoming.proxy);
  xenon::SharedWindowSetVisible(incoming.proxy, YES);
  __weak XNWindowHost* weakSelf = self;
  if (ui::Compositor* compositor = CompositorOf(incoming.window)) {
    _frameWaiter = std::make_unique<FrameWaiter>(
        compositor, base::BindOnce(^{
          [weakSelf finishSwap:token to:sid gotFrame:YES];
        }));
  }
  const double cap = hold ? kHoldSeconds : kFrameWaitSeconds;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(cap * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   XNWindowHost* me = weakSelf;
                   if (me && token == me->_swapToken && me->_holdReveal) {
                     if (!me->_live) {
                       [me cancelSwap];  // The slide never landed.
                     }
                     return;  // A finger still holds the live slide.
                   }
                   [me finishSwap:token to:sid gotFrame:NO];
                 });
}

// The slide landed (the wake began at its start): the wait the user sees
// starts now, capped as usual.
- (void)releaseHold {
  _holdReveal = NO;
  _swapStarted = [NSDate date];
  const NSUInteger token = _swapToken;
  const NSInteger sid = _incoming;
  if (_heldReady && [self pageReadyForSpace:sid]) {
    [self finishSwap:token to:sid gotFrame:YES];
    return;
  }
  __weak XNWindowHost* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                               (int64_t)(kFrameWaitSeconds * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   [weakSelf finishSwap:token to:sid gotFrame:NO];
                 });
}

- (void)finishSwap:(NSUInteger)token to:(NSInteger)sid gotFrame:(BOOL)gotFrame {
  if (token != _swapToken || !_swapping) {
    return;
  }
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window) {
    [self cancelSwap];
    return;
  }
  // A frame of the browser compositor is not enough: the page itself must
  // have one (its surface), or the hole would show an empty / white page.
  const BOOL pageReady = [self pageReadyForSpace:sid];
  if (gotFrame && !pageReady) {
    if (ui::Compositor* compositor = CompositorOf(it->second.window)) {
      __weak XNWindowHost* weakSelf = self;
      _frameWaiter = std::make_unique<FrameWaiter>(
          compositor, base::BindOnce(^{
            [weakSelf finishSwap:token to:sid gotFrame:YES];
          }));
      return;  // The timeout still ends the wait.
    }
  }
  if (_holdReveal) {
    // Woken before the slide landed: ready, but the sidebar is still sliding.
    _heldReady = gotFrame && pageReady;
    return;
  }
  _lastSwapWait = -_swapStarted.timeIntervalSinceNow;
  _lastSwapGotFrame = gotFrame;
  _lastSwapPageReady = pageReady;
  _frameWaiter.reset();
  [self revealSpace:sid animated:YES];
}

// The member's shown page has a frame to show (or it shows no page: its
// empty state).
- (BOOL)pageReadyForSpace:(NSInteger)sid {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window || !it->second.browser) {
    return NO;
  }
  if (!it->second.window->model().activeTab) {
    return YES;  // The empty state covers the page.
  }
  content::WebContents* contents =
      it->second.browser->GetTabStripModel()->GetActiveWebContents();
  content::RenderWidgetHostView* view = contents ? contents->GetRenderWidgetHostView() : nullptr;
  return view && view->IsSurfaceAvailableForCopy();
}

// Stricter than -pageReadyForSpace: for the cover: the page area shows a
// page only if the member shows its active tab's page (not its empty state)
// and that page has a frame. A model whose tabs are not loaded yet (launch)
// has no active tab but no empty state either: nothing is drawn there.
- (BOOL)pageDrawnForSpace:(NSInteger)sid {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window || !it->second.browser) {
    return NO;
  }
  if (it->second.window->controller().emptyStateVisible) {
    return YES;  // The backdrop is the empty panel's background.
  }
  content::WebContents* contents =
      it->second.browser->GetTabStripModel()->GetActiveWebContents();
  content::RenderWidgetHostView* view = contents ? contents->GetRenderWidgetHostView() : nullptr;
  return view && view->IsSurfaceAvailableForCopy();
}

- (void)cancelSwap {
  [self endLiveSlide:YES];
  ++_swapToken;
  _frameWaiter.reset();
  _swapping = NO;
  _holdReveal = NO;
  _heldReady = NO;
  [self endFade];
  // A member made visible for a swap that did not happen is hidden again.
  for (const auto& [sid, member] : _members) {
    if (sid != _shown && xenon::SharedWindowIsProxy(member.proxy) &&
        !xenon::SharedWindowIsShown(member.proxy)) {
      xenon::SharedWindowSetVisible(member.proxy, NO);
    }
  }
}

// Shows Space |sid| now in one run-loop turn: the outgoing member's views and
// Chromium state go hidden, the incoming one's shown; key status, focus and
// the last-active Browser follow.
- (void)revealSpace:(NSInteger)sid {
  [self revealSpace:sid animated:NO];
}

// |animated|: the views crossfade (a swap after a slide); else they change at
// once.
- (void)revealSpace:(NSInteger)sid animated:(BOOL)animated {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window) {
    return;
  }
  [self endFade];
  // A live slide to |sid| landed: its pages are in place, nothing fades.
  const BOOL landedLive = _live && _liveTo == sid;
  [self endLiveSlide:!landedLive];
  if (landedLive) {
    animated = NO;
  }
  ++_swapToken;
  _frameWaiter.reset();
  _lastRevealTime = CACurrentMediaTime();
  const NSInteger from = _shown == sid ? 0 : _shown;
  _shown = sid;
  // The profile's "own" Space from now on (Pathfinder, Settings, a window
  // Chromium makes for the profile, the next start).
  [XNSpaceRegistry.shared noteSpaceShown:sid];
  _swapping = NO;
  _holdReveal = NO;
  _heldReady = NO;
  Member& incoming = it->second;
  XNChromiumBrowserModel* oldModel = from ? [self modelForSpace:from] : nil;
  XNChromiumBrowserModel* newModel = incoming.window->model();
  DVLOG(1) << "XENON-HOST reveal " << sid << " from " << from;
  if (_emptyOnArrival.erase(sid)) {
    [newModel showEmptyState];  // Made again after its last tab left.
  }
  [newModel spaceShown];
  [incoming.window->controller() flushPendingReload];
  if (incoming.browser) {
    // The shown Space is the one in use: a link from another app, a new
    // window and the next launch go to its profile (as Chromium does for the
    // last activated window).
    Profile* profile = incoming.browser->GetProfile();
    profiles::SetLastUsedProfile(profile->GetBaseName());
    // The app's menus (history, bookmarks, Tab menu) and links from other
    // apps follow AppController's last profile, normally set when a browser
    // window becomes main; the window stays main across a switch. (Runtime
    // lookup: //chrome/browser depends on this target.)
    Class app = NSClassFromString(@"AppController");
    const SEL shared = NSSelectorFromString(@"sharedController");
    const SEL setLast = NSSelectorFromString(@"setLastProfile:");
    id controller = [app respondsToSelector:shared]
                        ? reinterpret_cast<id (*)(id, SEL)>(objc_msgSend)(app, shared)
                        : nil;
    if ([controller respondsToSelector:setLast] && !Quitting()) {
      reinterpret_cast<void (*)(id, SEL, Profile*)>(objc_msgSend)(controller, setLast, profile);
    }
  }
  // Hide first (Chromium deactivates it), then show (activates): both in
  // this run-loop turn, so one commit shows the change.
  if (!(animated && from && [self beginFadeFrom:from to:sid])) {
    if (from) {
      [self setMember:from shown:NO];
    }
    [self setMember:sid shown:YES];
    [oldModel spaceHidden];
  }
  // No see-through hole: until its page has a frame, the shown Space's
  // backdrop covers the page area. A window not on screen yet (launch, a new
  // window) waits for the frame to be presented too.
  [self coverPageUntilReady:sid force:!_hostWindow.visible];
  // Hidden members that were made visible for a cancelled swap.
  for (const auto& [space, member] : _members) {
    if (space != sid && xenon::SharedWindowIsProxy(member.proxy) &&
        !xenon::SharedWindowIsShown(member.proxy)) {
      xenon::SharedWindowSetVisible(member.proxy, NO);
    }
  }
  if (_hostWindow.keyWindow) {
    // The page takes the focus (as Arc), unless the Space shows no page.
    content::WebContents* contents =
        incoming.browser ? incoming.browser->GetTabStripModel()->GetActiveWebContents()
                         : nullptr;
    if (contents && !incoming.window->controller().commandBar) {
      contents->Focus();
    }
  } else {
    // The app is not active: Chromium still treats the shown Space as the
    // last active one (menus, links from other apps, last-used profile).
    // Not from inside Chromium's own Show().
    __weak XNWindowHost* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
      XNWindowHost* me = weakSelf;
      if (me && me->_shown == sid && !me->_hostWindow.keyWindow) {
        NSWindow* proxy = [me proxyForSpace:sid];
        if (xenon::SharedWindowIsProxy(proxy)) {
          xenon::SharedWindowActivate(proxy);
        }
      }
    });
  }
  [self pump];
}

// Crossfades the page views (chrome swaps at once) from member |from| to |sid| (already _shown). Whichever
// Space's views are higher in the window fade (out, or in from nothing), so no
// view is reordered; Chromium keeps the outgoing member visible until -endFade
// hides it (a hidden member's compositor stops, which would blank its page
// mid-fade). NO: not possible, nothing changed.
- (BOOL)beginFadeFrom:(NSInteger)from to:(NSInteger)sid {
  auto oit = _members.find(from);
  auto nit = _members.find(sid);
  if (oit == _members.end() || nit == _members.end() || !oit->second.window ||
      !nit->second.window || !xenon::SharedWindowIsProxy(oit->second.proxy) ||
      !xenon::SharedWindowIsProxy(nit->second.proxy)) {
    return NO;
  }
  NSView* oldContent = xenon::SharedWindowContentOf(oit->second.proxy);
  NSView* newContent = xenon::SharedWindowContentOf(nit->second.proxy);
  NSView* oldRoot = oit->second.window->controller().chromeRootView;
  NSView* newRoot = nit->second.window->controller().chromeRootView;
  NSWindow* window = _hostWindow;
  if (!oldContent || !newContent || !oldRoot || !newRoot || !window.visible ||
      window.miniaturized || oldContent.superview != newContent.superview ||
      oldRoot.superview != newRoot.superview || oldContent.hidden || oldRoot.hidden) {
    return NO;
  }
  NSArray<NSView*>* order = oldContent.superview.subviews;
  const BOOL oldAbove = [order indexOfObject:oldContent] > [order indexOfObject:newContent];
  const BOOL ghost = SelftestRegress("ghost");
  NSArray<NSView*>* fading = ghost ? (oldAbove ? @[ oldContent, oldRoot ] : @[ newContent, newRoot ])
                                   : (oldAbove ? @[ oldContent ] : @[ newContent ]);
  if (!oldAbove) {
    for (NSView* v in fading) {
      v.alphaValue = 0;
    }
  }
  _fading = YES;
  _fadeFrom = from;
  _fadeOldContent = oldContent;
  _fadeOldRoot = oldRoot;
  _fadeNewContent = newContent;
  _fadeNewRoot = newRoot;
  const NSUInteger token = ++_fadeToken;
  // Both members' page views are live in the window for the fade, and each
  // is a whole Chromium view tree (the incoming one not yet laid out for this
  // window: its tab strip's "+" showed at the corner through the sidebar's
  // glass). Only the page area of either may show.
  if (!SelftestRegress("corner")) {
    [self maskContent:oldContent usingChrome:oit->second.window->controller()];
    [self maskContent:newContent usingChrome:nit->second.window->controller()];
  }
  [self setMember:sid shown:YES];
  // Chrome (sidebar, toolbar) never fades: the incoming Space's own is shown
  // at rest from the swap on, the outgoing one (still a few points from the
  // end of its slide) goes at once. Only the page views crossfade.
  if (!ghost) {
    oit->second.window->controller().memberHidden = YES;
  }
  // Driven by a timer, not an NSAnimationContext (which did not run on
  // Chromium's layer-hosting content view): ease-out, every tick one more
  // Core Animation commit.
  _fadeStart = CACurrentMediaTime();
  _fadeOldAbove = oldAbove;
  __weak XNWindowHost* weakSelf = self;
  _fadeTimer = [NSTimer timerWithTimeInterval:1.0 / 120
                                      repeats:YES
                                        block:^(NSTimer*) {
                                          XNWindowHost* me = weakSelf;
                                          if (me && me->_fading && me->_fadeToken == token) {
                                            [me fadeTick];
                                          }
                                        }];
  [NSRunLoop.mainRunLoop addTimer:_fadeTimer forMode:NSRunLoopCommonModes];
  return YES;
}

// Clips |content|'s layer to the member's page area (its controller's web
// insets) until -endFade.
- (void)maskContent:(NSView*)content usingChrome:(XNBrowserWindowController*)controller {
  NSEdgeInsets in = controller.webContentsInsets;
  const NSRect b = content.bounds;
  CALayer* mask = [CALayer layer];
  mask.backgroundColor = NSColor.whiteColor.CGColor;
  // The page area's own corners (the bottom ones; layer y grows upwards).
  mask.cornerRadius = controller.chromeCornerRadius;
  mask.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  mask.frame = NSMakeRect(NSMinX(b) + in.left, NSMinY(b) + in.bottom,
                          NSWidth(b) - in.left - in.right, NSHeight(b) - in.top - in.bottom);
  CALayer* holder = [CALayer layer];
  holder.frame = b;
  [holder addSublayer:mask];
  content.layer.mask = holder;
}

- (void)fadeTick {
  const double t = std::min(1.0, (CACurrentMediaTime() - _fadeStart) / kFadeSeconds);
  if (t >= 1) {
    [self endFade];
    return;
  }
  const double eased = 1 - (1 - t) * (1 - t);
  const CGFloat alpha = _fadeOldAbove ? 1 - eased : eased;
  (_fadeOldAbove ? _fadeOldContent : _fadeNewContent).alphaValue = alpha;
  if (SelftestRegress("ghost")) {
    (_fadeOldAbove ? _fadeOldRoot : _fadeNewRoot).alphaValue = alpha;
  }
}

// The crossfade is over (or cut short): the outgoing member goes hidden for
// Chromium and its views, every alpha is restored.
- (void)endFade {
  if (!_fading) {
    return;
  }
  _fading = NO;
  ++_fadeToken;
  [_fadeTimer invalidate];
  _fadeTimer = nil;
  const NSInteger from = _fadeFrom;
  NSArray<NSView*>* views = @[
    _fadeOldContent ?: (NSView*)NSNull.null, _fadeOldRoot ?: (NSView*)NSNull.null,
    _fadeNewContent ?: (NSView*)NSNull.null, _fadeNewRoot ?: (NSView*)NSNull.null
  ];
  _fadeOldContent = _fadeOldRoot = _fadeNewContent = _fadeNewRoot = nil;
  XNChromiumBrowserModel* oldModel = [self modelForSpace:from];
  if (from != _shown && _members.count(from)) {
    [self setMember:from shown:NO];
  }
  [oldModel spaceHidden];
  for (id v in views) {
    if ([v isKindOfClass:NSView.class]) {
      NSView* view = v;
      [view.layer removeAllAnimations];  // No stale animation left behind.
      view.layer.mask = nil;
      view.alphaValue = 1;
    }
  }
}

#pragma mark Live slide

- (void)slideFromSpace:(NSInteger)from
               toSpace:(NSInteger)to
              progress:(CGFloat)progress
                  side:(NSInteger)side {
  if (_live && from != _liveFrom) {
    return;  // Another member's sidebar (not the one sliding).
  }
  if (to <= 0 || to == from || progress <= 0 || from != _shown || side == 0) {
    [self endLiveSlide:YES];  // At rest, cancelled, rubber band at the ends.
    return;
  }
  if (_live && _liveTo != to) {
    [self endLiveSlide:YES];  // The finger turned to the other neighbour.
  }
  if (!_live && ![self beginLiveSlideFrom:from to:to]) {
    return;  // Not possible now: the old wake-and-crossfade path runs.
  }
  _liveProgress = std::clamp(progress, (CGFloat)0, (CGFloat)1);
  [self applyLiveSlide];
}

// Wakes |to|'s page (visible to Chromium, as -prewakeSpace:) and puts its
// view beside the shown one in the page area. NO: not possible now.
- (BOOL)beginLiveSlideFrom:(NSInteger)from to:(NSInteger)to {
  if (_closing || Quitting() || HeldMouseButtons() != 0 || ![self isSpaceReady:to]) {
    return NO;
  }
  NSWindow* window = _hostWindow;
  auto oit = _members.find(from);
  auto nit = _members.find(to);
  if (!window.visible || window.miniaturized || oit == _members.end() ||
      nit == _members.end() || !oit->second.window || !nit->second.window ||
      !xenon::SharedWindowIsProxy(oit->second.proxy) ||
      !xenon::SharedWindowIsProxy(nit->second.proxy)) {
    return NO;
  }
  XNBrowserWindowController* oc = oit->second.window->controller();
  XNBrowserWindowController* nc = nit->second.window->controller();
  NSView* oldContent = xenon::SharedWindowContentOf(oit->second.proxy);
  NSView* newContent = xenon::SharedWindowContentOf(nit->second.proxy);
  // An empty state (no page, the backdrop is the panel) or a page still
  // covered on either side: the pages cannot slide; the crossfade path runs.
  if (!oldContent || !newContent || oldContent.hidden ||
      oldContent.superview != newContent.superview || oc.emptyStateVisible ||
      nc.emptyStateVisible || oc.pageHoleClosed || _coveredSpace ||
      ![nit->second.window->model() activeTab] || ![oit->second.window->model() activeTab]) {
    return NO;
  }
  [self endFade];
  if (!(_swapping && _incoming == to)) {
    if (_swapping) {
      [self cancelSwap];
    }
    [self beginSwapTo:to hold:YES];
  }
  if (!_swapping || _incoming != to || !_holdReveal) {
    return NO;
  }
  NSArray<NSView*>* order = oldContent.superview.subviews;
  _liveNewAbove = [order indexOfObject:newContent] > [order indexOfObject:oldContent];
  // Fully transparent first when it fades in, so it never flashes.
  newContent.alphaValue = _liveNewAbove ? 0 : 1;
  oldContent.alphaValue = 1;
  newContent.hidden = NO;
  // Both clipped to the shown Space's page area (each member's view is a
  // whole Chromium view tree; only its page may show). After unhiding: a
  // mask set on a hidden view's layer did not clip once it was shown (the
  // incoming page covered the sidebar).
  [self maskContent:oldContent usingChrome:oc];
  [self maskContent:newContent usingChrome:oc];
  _liveMaskChrome = oc;
  // The incoming page view may sit above the shown Space's chrome (members
  // are stacked by creation order): the sidebar stays the topmost layer for
  // the whole slide.
  [oc raiseChromeRoot];
  _live = YES;
  _liveFrom = from;
  _liveTo = to;
  _liveOldContent = oldContent;
  _liveNewContent = newContent;
  DVLOG(1) << "XENON-HOST live slide " << from << " -> " << to;
  return YES;
}

- (void)applyLiveSlide {
  const CGFloat p = _liveProgress;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSView* view in @[ _liveOldContent ?: (NSView*)NSNull.null,
                          _liveNewContent ?: (NSView*)NSNull.null ]) {
    if ([view isKindOfClass:NSView.class] && !view.layer.mask && _liveMaskChrome) {
      [self maskContent:view usingChrome:_liveMaskChrome];  // AppKit dropped it.
    }
  }
  // The pages stay in place; the upper one's opacity carries the blend.
  if (_liveNewAbove) {
    _liveOldContent.alphaValue = 1;
    _liveNewContent.alphaValue = p;
  } else {
    _liveNewContent.alphaValue = 1;
    _liveOldContent.alphaValue = 1 - p;
  }
  [CATransaction commit];
}

// Puts both page views back. |cancelled|: the incoming Space was not shown,
// its view hides and its page sleeps again.
- (void)endLiveSlide:(BOOL)cancelled {
  if (!_live) {
    return;
  }
  _live = NO;
  const NSInteger to = _liveTo;
  NSView* oldContent = _liveOldContent;
  NSView* newContent = _liveNewContent;
  _liveOldContent = _liveNewContent = nil;
  _liveTo = _liveFrom = 0;
  _liveProgress = 0;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSView* view in @[ oldContent ?: (NSView*)NSNull.null, newContent ?: (NSView*)NSNull.null ]) {
    if ([view isKindOfClass:NSView.class]) {
      view.layer.mask = nil;
      view.alphaValue = 1;
    }
  }
  [CATransaction commit];
  if (cancelled) {
    NSWindow* proxy = [self proxyForSpace:to];
    if (newContent && to != _shown && !xenon::SharedWindowIsShown(proxy)) {
      newContent.hidden = YES;
    }
    if (_swapping && _incoming == to) {
      [self cancelSwap];
    }
  }
  DVLOG(1) << "XENON-HOST live slide end to=" << to << " cancelled=" << cancelled;
}

#pragma mark Page cover

// Until Space |sid|'s shown page has a frame (and the browser compositor has
// presented it), its backdrop covers the page area.
- (void)coverPageUntilReady:(NSInteger)sid force:(BOOL)force {
  if (_coveredSpace && _coveredSpace != sid) {
    [self uncoverPage];
  }
  const NSUInteger token = ++_coverToken;
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window) {
    return;
  }
  XNBrowserWindowController* controller = it->second.window->controller();
  if (!force && _coveredSpace != sid && [self pageDrawnForSpace:sid]) {
    controller.pageHoleClosed = NO;
    return;
  }
  if (_coveredSpace != sid) {
    ++_pageCoverCount;
  }
  _coveredSpace = sid;
  _coverFrames = 0;
  if (force) {
    _deferMembers = YES;
  }
  controller.pageHoleClosed = YES;
  DVLOG(1) << "XENON-HOST cover page of " << sid;
  const CFTimeInterval start = CACurrentMediaTime();
  [_coverTimer invalidate];
  __weak XNWindowHost* weakSelf = self;
  _coverTimer = [NSTimer
      timerWithTimeInterval:1.0 / 60
                    repeats:YES
                      block:^(NSTimer* timer) {
                        XNWindowHost* me = weakSelf;
                        if (!me || me->_coverToken != token) {
                          [timer invalidate];
                          return;
                        }
                        if (CACurrentMediaTime() - start > kCoverCapSeconds) {
                          [me uncoverPage];
                          return;
                        }
                        if (me->_coverWaiter || ![me pageDrawnForSpace:sid]) {
                          return;
                        }
                        // The page has its frame: open once the browser
                        // compositor has presented it.
                        auto mit = me->_members.find(sid);
                        ui::Compositor* compositor =
                            mit == me->_members.end() ? nullptr : CompositorOf(mit->second.window);
                        if (!compositor) {
                          [me uncoverPage];
                          return;
                        }
                        // Two presented frames: the first one after a busy
                        // main thread could still lack the page.
                        me->_coverWaiter = std::make_unique<FrameWaiter>(
                            compositor, base::BindOnce(^{
                              XNWindowHost* again = weakSelf;
                              if (!again || again->_coverToken != token) {
                                return;
                              }
                              if (++again->_coverFrames < 2) {
                                again->_coverWaiter.reset();
                                return;  // The next tick waits for another.
                              }
                              // The page's layer reaches the window a
                              // little after the compositor reports the
                              // frame presented (one see-through frame
                              // otherwise).
                              dispatch_after(
                                  dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC),
                                  dispatch_get_main_queue(), ^{
                                    XNWindowHost* last = weakSelf;
                                    if (last && last->_coverToken == token) {
                                      [last uncoverPage];
                                    }
                                  });
                            }));
                        compositor->ScheduleFullRedraw();
                      }];
  [NSRunLoop.mainRunLoop addTimer:_coverTimer forMode:NSRunLoopCommonModes];
}

- (void)uncoverPage {
  ++_coverToken;
  [_coverTimer invalidate];
  _coverTimer = nil;
  _coverWaiter.reset();
  const NSInteger sid = _coveredSpace;
  _coveredSpace = 0;
  _deferMembers = NO;
  auto it = _members.find(sid);
  if (it != _members.end() && it->second.window) {
    it->second.window->controller().pageHoleClosed = NO;
    DVLOG(1) << "XENON-HOST uncover page of " << sid;
  }
  if (sid) {
    // The shown page is on screen: the other Spaces' members may be made.
    __weak XNWindowHost* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
      [weakSelf ensureMembers];
    });
  }
}

// Chromium put a hidden member on screen: it becomes the shown one.
- (void)adoptShownSpace:(NSInteger)sid {
  DVLOG(1) << "XENON-HOST adopt shown " << sid << " was " << _shown;
  [[self modelForSpace:_shown] displaySpace:sid];
  [self showSpace:sid];
}

- (content::WebContents*)openURL:(const GURL&)url inSpace:(NSInteger)spaceID {
  XNChromiumBrowserModel* model = [self modelForSpace:spaceID];
  if (!model || ![self isSpaceReady:spaceID]) {
    return nullptr;
  }
  content::WebContents* contents = [model openURLInOwnSpace:url];
  if (spaceID != _shown) {
    [[self modelForSpace:_shown] displaySpace:spaceID];
    [self showSpace:spaceID];
  }
  return contents;
}

#pragma mark Host notifications

// Host geometry, key status and fullscreen are mirrored to every proxy, so
// each member's BrowserWindow reports the host's bounds / state, hidden ones
// included.
- (void)observeHost {
  if (_hostObservers) {
    return;
  }
  _hostObservers = [NSMutableArray array];
  __weak XNWindowHost* weakSelf = self;
  NSArray<NSNotificationName>* geometry = @[
    NSWindowDidResizeNotification, NSWindowDidMoveNotification,
    NSWindowDidEndLiveResizeNotification
  ];
  NSArray<NSNotificationName>* forwarded = @[
    NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
    NSWindowDidBecomeMainNotification, NSWindowDidResignMainNotification,
    NSWindowWillEnterFullScreenNotification, NSWindowDidEnterFullScreenNotification,
    NSWindowWillExitFullScreenNotification, NSWindowDidExitFullScreenNotification,
    NSWindowDidChangeScreenNotification, NSWindowDidChangeBackingPropertiesNotification,
    NSWindowDidChangeOcclusionStateNotification, NSWindowDidMiniaturizeNotification,
    NSWindowDidDeminiaturizeNotification
  ];
  for (NSNotificationName name in [geometry arrayByAddingObjectsFromArray:forwarded]) {
    const BOOL forward = [forwarded containsObject:name];
    [_hostObservers addObject:[NSNotificationCenter.defaultCenter
                                  addObserverForName:name
                                              object:_hostWindow
                                               queue:nil
                                          usingBlock:^(NSNotification* note) {
                                            [weakSelf hostNotified:name forward:forward];
                                          }]];
  }
}

- (void)hostNotified:(NSNotificationName)name forward:(BOOL)forward {
  for (const auto& [sid, member] : _members) {
    NSWindow* proxy = member.proxy;
    if (!xenon::SharedWindowIsProxy(proxy)) {
      continue;
    }
    if (forward) {
      xenon::SharedWindowForward(proxy, name);
    }
    xenon::SharedWindowSyncFrame(proxy);
  }
  if ([name isEqualToString:NSWindowDidMiniaturizeNotification] ||
      [name isEqualToString:NSWindowDidDeminiaturizeNotification]) {
    [self pokeMembers];
  }
}

- (void)stopObservingHost {
  for (id token in _hostObservers) {
    [NSNotificationCenter.defaultCenter removeObserver:token];
  }
  _hostObservers = nil;
}

#pragma mark Close and quit

- (void)closeWindow {
  if (_closing) {
    return;
  }
  DVLOG(1) << "XENON-HOST close window, members=" << _members.size();
  _closing = YES;
  _wanted = 0;
  [self cancelSwap];
  // Hidden members first, the shown one last (it stays on screen until the
  // others are gone, so a beforeunload dialog has somewhere to show).
  std::vector<BrowserWindowInterface*> browsers;
  BrowserWindowInterface* shown = nullptr;
  for (const auto& [sid, member] : _members) {
    if (!member.browser) {
      continue;
    }
    if (sid == _shown) {
      shown = member.browser;
    } else {
      browsers.push_back(member.browser);
    }
  }
  if (shown) {
    browsers.push_back(shown);
  }
  if (browsers.empty()) {
    [self teardown];
    return;
  }
  for (BrowserWindowInterface* browser : browsers) {
    if (browser->GetWindow()) {
      browser->GetWindow()->Close();
    }
  }
  __weak XNWindowHost* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCloseSettleSeconds * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   [weakSelf closeSettled];
                 });
}

// Members left after a close: one of them refused (beforeunload "Stay").
- (void)closeSettled {
  if (!_closing || _members.empty() || Quitting()) {
    return;
  }
  _closing = NO;
  if (!_shown || !_members.count(_shown)) {
    _shown = 0;
    const NSInteger next = [self nextReadySpaceAfter:0];
    if (next) {
      [self revealSpace:next];
    }
  }
  [self orderHostFront:NO];
  [self ensureMembers];
}

+ (void)rememberShownProfiles {
  PrefService* local_state = g_browser_process ? g_browser_process->local_state() : nullptr;
  if (!local_state) {
    return;
  }
  std::vector<std::string> dirs;
  std::string front;
  for (XNWindowHost* host in Hosts()) {
    xenon::XenonWindow* window = host.shownWindow;
    if (!window || !window->browser()) {
      continue;
    }
    std::string dir =
        window->browser()->GetProfile()->GetPath().BaseName().AsUTF8Unsafe();
    NSWindow* w = host->_hostWindow;
    if (front.empty() || w.isKeyWindow || w.isMainWindow) {
      front = dir;
    }
    if (std::find(dirs.begin(), dirs.end(), dir) == dirs.end()) {
      dirs.push_back(dir);
    }
  }
  if (dirs.empty()) {
    return;
  }
  ScopedListPrefUpdate update(local_state, prefs::kProfilesLastActive);
  update->clear();
  for (const std::string& dir : dirs) {
    update->Append(dir);
  }
  profiles::SetLastUsedProfile(base::FilePath::FromUTF8Unsafe(front));
}

@end
