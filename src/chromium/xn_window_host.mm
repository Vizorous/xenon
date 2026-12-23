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
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "base/location.h"
#include "base/scoped_observation.h"
#include "base/task/sequenced_task_runner.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/chrome_browser_application_mac.h"
#include "chrome/browser/first_run/first_run.h"
#include "chrome/browser/lifetime/application_lifetime_desktop.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profiles_state.h"
#include "chrome/browser/ui/browser_tabstrip.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/create_browser_window.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_feature.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#import "xn_import.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_welcome_install.h"
#include "chrome/browser/ui/fullscreen_util_mac.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/unload_controller.h"
#include "components/javascript_dialogs/app_modal_dialog_controller.h"
#include "components/javascript_dialogs/app_modal_dialog_manager.h"
#include "components/javascript_dialogs/app_modal_dialog_view.h"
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
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"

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
// The shown page takes the focus this long after a reveal (the frame after).
constexpr double kFocusDelaySeconds = 0.012;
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

// Browsers headed for a host until their Xenon window attaches.
std::map<BrowserWindowInterface*, __weak XNWindowHost*>& PendingBrowsers() {
  static base::NoDestructor<std::map<BrowserWindowInterface*, __weak XNWindowHost*>> pending;
  return *pending;
}

// The member being created right now: its Xenon window may attach while its
// browser is still being built (the first layout), before the browser is
// known.
struct Creating {
  __weak XNWindowHost* host = nil;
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
- (void)installWelcomePasswordManager:(int)tries;
- (XNChromiumBrowserModel*)welcomeModel;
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
@synthesize hostWindow = _hostWindow;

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

// A page's "Leave site?" question as a sheet on the Xenon window, over the
// page that asks (its Space and tab are shown first).
class LeaveSiteSheet : public javascript_dialogs::AppModalDialogView {
 public:
  LeaveSiteSheet(std::unique_ptr<javascript_dialogs::AppModalDialogController> controller,
                 NSWindow* window)
      : controller_(std::move(controller)), window_(window) {}

  void ShowAppModalDialog() override {
    showing_ = true;
    alert_ = [[NSAlert alloc] init];
    alert_.messageText = base::SysUTF16ToNSString(controller_->title());
    alert_.informativeText = base::SysUTF16ToNSString(controller_->message_text());
    [alert_ addButtonWithTitle:controller_->is_reload() ? @"Reload" : @"Leave"];
    [alert_ addButtonWithTitle:@"Cancel"].keyEquivalent = @"\e";
    base::WeakPtr<LeaveSiteSheet> weak = weak_factory_.GetWeakPtr();
    [alert_ beginSheetModalForWindow:window_
                   completionHandler:^(NSModalResponse response) {
                     if (weak) {
                       weak->Finish(response == NSAlertFirstButtonReturn    ? Answer::kLeave
                                    : response == NSAlertSecondButtonReturn ? Answer::kStay
                                                                            : Answer::kClosed);
                     }
                   }];
  }
  void ActivateAppModalDialog() override {}
  void CloseAppModalDialog() override { Dismiss(Answer::kClosed); }
  void AcceptAppModalDialog() override { Dismiss(Answer::kLeave); }
  void CancelAppModalDialog() override { Dismiss(Answer::kStay); }
  bool IsShowing() const override { return showing_; }

 private:
  enum class Answer { kLeave, kStay, kClosed };

  // Chromium expects the answer before this returns; the sheet's own
  // completion then finds nothing left to answer.
  void Dismiss(Answer answer) {
    weak_factory_.InvalidateWeakPtrs();
    NSWindow* sheet = alert_.window;
    [sheet.sheetParent endSheet:sheet returnCode:NSModalResponseStop];
    Finish(answer);
  }

  void Finish(Answer answer) {
    switch (answer) {
      case Answer::kLeave:
        controller_->OnAccept(std::u16string(), false);
        break;
      case Answer::kStay:
        // Staying also stops a quit in progress.
        chrome_browser_application_mac::CancelTerminate();
        controller_->OnCancel(false);
        break;
      case Answer::kClosed:
        controller_->OnClose();
        break;
    }
    delete this;
  }

  std::unique_ptr<javascript_dialogs::AppModalDialogController> controller_;
  NSWindow* __strong window_;
  NSAlert* __strong alert_;
  bool showing_ = false;
  base::WeakPtrFactory<LeaveSiteSheet> weak_factory_{this};
};

// "Leave site?" for a page of a Xenon window: that page is shown, then asked
// about on the window. Everything else keeps Chromium's dialog.
void InstallLeaveSiteSheet() {
  auto* manager = javascript_dialogs::AppModalDialogManager::GetInstance();
  if (manager->view_factory()->is_null()) {
    return;
  }
  using Controller = javascript_dialogs::AppModalDialogController;
  manager->SetNativeDialogFactory(base::BindRepeating(
      [](const base::RepeatingCallback<javascript_dialogs::AppModalDialogView*(
             std::unique_ptr<Controller>)>& chromium,
         std::unique_ptr<Controller> controller) -> javascript_dialogs::AppModalDialogView* {
        if (controller->is_before_unload_dialog()) {
          if (NSWindow* window = [XNWindowHost revealContents:controller->web_contents()]) {
            return new LeaveSiteSheet(std::move(controller), window);
          }
        }
        return chromium.Run(std::move(controller));
      },
      *manager->view_factory()));
}

void InstallOnce() {
  static bool installed = false;
  if (installed) {
    return;
  }
  installed = true;
  InstallLeaveSiteSheet();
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
  // The window's one view set and its state (docs/xenon-shell-plan.md):
  // bound to the engine of |_shellState.spaceID|, made with the first shown
  // Space (the saved shell state is read by then).
  XNShellState* _shellState;
  XNBrowserWindowController* _shell;
  std::map<NSInteger, Member> _members;
  std::set<NSInteger> _creating;
  // Spaces whose Browser is being made again after its last tab left: they
  // arrive showing their empty state.
  std::set<NSInteger> _emptyOnArrival;
  // The list's stand-ins for Spaces with no engine yet, by id.
  NSMutableDictionary<NSNumber*, XNSpace*>* _placeholders;
  NSInteger _shown;
  NSInteger _wanted;
  NSDate* _wantedSince;
  BOOL _pumpScheduled;
  BOOL _swapping;
  BOOL _closing;
  // A close is being asked about ("Leave site?", then the tab count): the
  // Spaces whose pages were not asked yet, and a number that drops late
  // answers.
  BOOL _askingToClose;
  std::vector<NSInteger> _spacesToAsk;
  NSUInteger _closeAttempt;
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
  __weak NSView* _fadeNewContent;
  NSTimer* _fadeTimer;
  CFTimeInterval _fadeStart;
  BOOL _fadeOldAbove;
  // The live slide: both Spaces' page views stacked under the shell's page
  // hole, blended by the sidebar's slide progress.
  BOOL _live;
  NSInteger _liveTo;
  CGFloat _liveProgress;
  // The incoming page's view is above the outgoing one in the window (the
  // members' views are never reordered): it fades in; else the outgoing one
  // fades out over it. Either way the page area shows
  // (1 - p) outgoing + p incoming.
  BOOL _liveNewAbove;
  // The live slide's sides that show their empty state (no page): the shell
  // blends its empty panel over the page area; the host keeps that side's
  // page out of the picture.
  BOOL _liveOldEmpty;
  BOOL _liveNewEmpty;
  __weak NSView* _liveOldContent;
  __weak NSView* _liveNewContent;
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

+ (XNWindowHost*)hostMatching:(bool (NS_NOESCAPE ^)(const Member&))matches
                          sid:(NSInteger*)sid {
  for (XNWindowHost* host in Hosts()) {
    for (const auto& [space, member] : host->_members) {
      if (matches(member)) {
        if (sid) *sid = space;
        return host;
      }
    }
  }
  return nil;
}

+ (XNWindowHost*)hostOfWindow:(xenon::XenonWindow*)window sid:(NSInteger*)sid {
  return [self hostMatching:^bool(const Member& m) { return m.window == window; } sid:sid];
}

+ (XNWindowHost*)hostOfModel:(XNChromiumBrowserModel*)model {
  if (!model) return nil;
  return [self hostMatching:^bool(const Member& m) {
    return m.window && m.window->model() == model;
  } sid:nullptr];
}

+ (XNWindowHost*)hostOfBrowser:(BrowserWindowInterface*)browser {
  return [self hostMatching:^bool(const Member& m) { return m.browser == browser; } sid:nullptr];
}

+ (XNWindowHost*)hostOfProxy:(NSWindow*)proxy sid:(NSInteger*)sid {
  if (!proxy) return nil;
  return [self hostMatching:^bool(const Member& m) { return m.proxy == proxy; } sid:sid];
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

- (XNBrowserWindowController*)shell {
  return _shell;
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
  return [self windowForSpace:_shown];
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
  xenon::XenonWindow* window = [self windowForSpace:spaceID];
  return window ? window->model() : nil;
}

- (NSWindow*)proxyForSpace:(NSInteger)spaceID {
  auto it = _members.find(spaceID);
  return it == _members.end() ? nil : it->second.proxy;
}

- (BOOL)isSpaceReady:(NSInteger)spaceID {
  auto it = _members.find(spaceID);
  return it != _members.end() && it->second.window && it->second.window->model().readyForSpaces &&
         xenon::SharedWindowHostOf(it->second.proxy) == _hostWindow;
}

#pragma mark XNSpaceList

// Every Space in registry order, each its engine's store's Space; a Space
// with no engine yet shows its registry look and no rows.
- (NSArray<XNSpace*>*)spaces {
  NSMutableArray<XNSpace*>* out = [NSMutableArray array];
  for (XNStoredSpace* stored in XNSpaceRegistry.shared.spaces) {
    XNSpace* space = [self modelForSpace:stored.identifier].store.space;
    if (!space) {
      if (!_placeholders) {
        _placeholders = [NSMutableDictionary dictionary];
      }
      space = _placeholders[@(stored.identifier)] ?: [[XNSpace alloc] init];
      space.identifier = stored.identifier;
      space.activeIndex = -1;
      XNApplyStoredSpaceLook(stored, space);
      _placeholders[@(stored.identifier)] = space;
    }
    [out addObject:space];
  }
  return out;
}

- (NSInteger)currentSpaceIndex {
  NSArray<XNStoredSpace*>* spaces = XNSpaceRegistry.shared.spaces;
  for (NSUInteger i = 0; i < spaces.count; ++i) {
    if (spaces[i].identifier == _shellState.spaceID) {
      return (NSInteger)i;
    }
  }
  return 0;
}

#pragma mark Attach / detach

+ (NSWindow*)hostWindowForNewBrowser:(BrowserWindowInterface*)browser
                           ownWindow:(NSWindow*)own {
  if (!browser || !own || !xenon::IsEnabled()) {
    return nil;
  }
  auto& pending = PendingBrowsers();
  auto it = pending.find(browser);
  XNWindowHost* host = nil;
  if (it != pending.end()) {
    host = it->second;
  } else {
    Creating& creating = CurrentCreation();
    if (creating.host && creating.profile == browser->GetProfile()) {
      host = creating.host;
      pending[browser] = creating.host;
    } else {
      // A Browser Chromium made by itself (startup, Cmd+N, a tab dragged
      // out, a link for a profile with no window): a new Xenon window.
      XNSpaceRegistry* registry = XNSpaceRegistry.shared;
      if (!registry || ![registry spaceForProfile:browser->GetProfile()]) {
        return nil;  // Incognito, guest, system profile.
      }
      host = [[XNWindowHost alloc] initWithFrame:own.frame];
      pending[browser] = host;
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
  XNWindowHost* host = it->second;
  pending.erase(it);
  if (!host) {
    return;
  }
  NSWindow* proxy = MemberNSWindow(window);
  if (!model || model.privateWindow || model.spaceID <= 0 ||
      xenon::SharedWindowHostOf(proxy) != host->_hostWindow) {
    LOG(ERROR) << "XENON-HOST a browser meant for a host could not join it";
    [host dropIfEmpty];
    return;
  }
  const NSInteger sid = model.spaceID;
  auto existing = host->_members.find(sid);
  if (existing != host->_members.end() && existing->second.window) {
    LOG(ERROR) << "XENON-HOST a second Browser for Space " << sid;
    return;
  }
  host->_members[sid] = Member{window->browser(), window, proxy};
  model.hostList = host;
  DVLOG(1) << "XENON-HOST attach space=" << sid << " members=" << host->_members.size();
  [host setMember:sid shown:NO];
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
  const BOOL wasBound = gone == _shellState.spaceID;
  _members.erase(it);
  DVLOG(1) << "XENON-HOST member gone space=" << gone << " shown=" << wasShown
           << " closing=" << _closing << " left=" << _members.size();
  if (_members.empty()) {
    [self teardown];
    return;
  }
  if (_closing || Quitting()) {
    if (wasBound) {
      [self dropShell];  // The rest is closing too (a refused close makes it again).
    }
    if (wasShown) {
      _shown = 0;
      [_hostWindow orderOut:nil];
    }
    return;
  }
  if (wasBound && !wasShown) {
    // It was switching to |gone|.
    if (_shown) {
      [self bindShellToSpace:_shown];
    } else {
      [self dropShell];
    }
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
        _emptyOnArrival.insert(gone);
        [self showSpace:gone];
      }
    } else if (!_members.empty()) {
      _wanted = _members.begin()->first;
      _wantedSince = [NSDate date];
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
  // the shell shows (Delete Space slides to a neighbour first).
  for (NSInteger sid : {_swapping ? _incoming : 0, _wanted, _shellState.spaceID}) {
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
  [self dropShell];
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
  creating.profile = profile;
  BrowserWindowInterface* browser = CreateBrowserWindow(std::move(params));
  if (!browser) {
    creating = Creating();
    return;
  }
  if (!_members.count(sid)) {
    PendingBrowsers()[browser] = self;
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
  std::vector<NSInteger> doomed;
  for (const auto& [sid, member] : _members) {
    if (![registry spaceWithID:sid]) {
      doomed.push_back(sid);
    }
  }
  for (NSInteger sid : doomed) {
    if (sid == _shown) {
      const NSInteger next = [self nextReadySpaceAfter:sid];
      if (!next || ![self showSpaceNow:next]) {
        continue;  // Nothing to show instead (never the last Space).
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
  // The shown Space's colour may have changed.
  if (auto shown = _members.find(_shown); shown != _members.end() && shown->second.window) {
    [shown->second.window->model() applyThemeColor];
  }
  [NSNotificationCenter.defaultCenter postNotificationName:XNSpaceListDidChangeNotification
                                                    object:self];
}

#pragma mark The shell

- (XNChromiumBrowserModel*)boundModel {
  return [self modelForSpace:_shellState.spaceID];
}

// Binds the shell's views to Space |sid|'s engine (made on first use). Its
// page swaps separately (-revealSpace:), once it has a frame. An engine that
// is not ready yet (a new Space, a Browser being made again) is waited for:
// -pump binds it once it is.
- (void)bindShellToSpace:(NSInteger)sid {
  XNChromiumBrowserModel* model = [self modelForSpace:sid];
  if (!model || ([self boundModel] && ![self isSpaceReady:sid])) {
    return;
  }
  [model adoptPendingTabs];
  if (!_shellState) {
    _shellState = [[XNShellState alloc] init];
  }
  _shellState.spaceID = sid;
  if (_shell) {
    _shell.model = model;
  } else {
    _shell = [[XNBrowserWindowController alloc] initWithModel:model
                                                   shellState:_shellState
                                             attachedToWindow:_hostWindow
                                                       shared:YES];
    __weak XNWindowHost* weakSelf = self;
    _shell.onWebContentsInsetsChanged = ^{
      // Every Space's page, hidden ones included, lies under the one hole.
      XNWindowHost* host = weakSelf;
      if (!host) return;
      for (const auto& [spaceID, member] : host->_members) {
        views::View* view = member.window ? member.window->browser_view() : nullptr;
        if (view) {
          view->InvalidateLayout();
        }
      }
    };
    _shell.contentFullscreenProvider = ^BOOL {
      xenon::XenonWindow* shown = weakSelf.shownWindow;
      return shown && fullscreen_utils::IsInContentFullscreen(shown->browser());
    };
    [_shell updateFullscreenState];
    [self openLocationAfterRestore];
  }
  if (xenon::XenonWindow* window = [self windowForSpace:sid]) {
    window->ShellBound();
  }
}

// Every launch with "continue where I left off": the restored tab is
// there, loaded, and the command bar is already open on it (Cmd+L). Not for
// tests and automation.
- (void)openLocationAfterRestore {
  base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  if (cl->HasSwitch("xenon-selftest") || cl->HasSwitch("no-first-run")) {
    return;
  }
  __weak XNWindowHost* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(0.8 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   XNWindowHost* strongSelf = weakSelf;
                   XNBrowserWindowController* shell = strongSelf ? strongSelf->_shell : nil;
                   if (!shell || shell.commandBar ||
                       shell.model.startupBehavior != XNStartupBehaviorContinue) {
                     return;
                   }
                   [shell focusLocation:nil];
                 });
}

- (void)dropShell {
  [_shell detach];
  _shell = nil;
  _shellState.spaceID = 0;
}

// Shows or hides one member's page inside the window and tells Chromium
// (visible, key).
- (void)setMember:(NSInteger)sid shown:(BOOL)shown {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window) {
    return;
  }
  NSWindow* proxy = it->second.proxy;
  if (xenon::SharedWindowIsProxy(proxy)) {
    xenon::SharedWindowSyncFrame(proxy);
    xenon::SharedWindowSetShown(proxy, shown);
  }
}

#pragma mark First-launch welcome

// The welcome (xn_welcome.h) opens in its own window instead of the first
// browser window, which comes on screen when it closes. Fresh installs only
// (Chromium's first run, once per user data dir: xenon.welcome_shown);
// `--xenon-welcome` forces it (`--xenon-welcome=quiet`: no sound, never key,
// for tests); `--no-first-run` (unless forced) and `--xenon-selftest` skip it.
static void InstallTourStore();

namespace {

enum class WelcomeState { kUnchecked, kShowing, kDone };
WelcomeState g_welcome_state = WelcomeState::kUnchecked;

XNWelcomeController* __strong& WelcomeController() {
  static XNWelcomeController* __strong controller;
  return controller;
}

// Hosts whose window waits for the welcome to close.
NSHashTable<XNWindowHost*>* WelcomeWaiting() {
  static NSHashTable<XNWindowHost*>* hosts = [NSHashTable weakObjectsHashTable];
  return hosts;
}

bool ShouldShowWelcome() {
  base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  PrefService* local = g_browser_process ? g_browser_process->local_state() : nullptr;
  if (!local || cl->HasSwitch("xenon-selftest")) {
    return false;
  }
  if (cl->HasSwitch("xenon-welcome")) {
    return true;
  }
  return !cl->HasSwitch("no-first-run") && !local->GetBoolean(xenon::xprefs::kWelcomeShown) &&
         first_run::IsChromeFirstRun();
}

// The screen the window would open on.
NSScreen* ScreenForFrame(NSRect frame) {
  const NSPoint center = NSMakePoint(NSMidX(frame), NSMidY(frame));
  for (NSScreen* screen in NSScreen.screens) {
    if (NSPointInRect(center, screen.frame)) {
      return screen;
    }
  }
  return NSScreen.mainScreen;
}

}  // namespace

// YES while the welcome holds this window off screen.
- (BOOL)holdForWelcome {
  if (g_welcome_state == WelcomeState::kUnchecked) {
    g_welcome_state = WelcomeState::kDone;
    if (!ShouldShowWelcome()) {
      if (!xenon::PendingWelcomePasswordManager().empty()) {
        [self installWelcomePasswordManager:40];
      }
      // For Help > Take the Tour and the first-time tips (not under selftests).
      if (!base::CommandLine::ForCurrentProcess()->HasSwitch("xenon-selftest")) {
        InstallTourStore();
      }
      return NO;
    }
    // Marked at show time: a quit halfway never shows it again.
    g_browser_process->local_state()->SetBoolean(xenon::xprefs::kWelcomeShown, true);
    g_welcome_state = WelcomeState::kShowing;
    const bool quiet = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII("xenon-welcome") == "quiet";
    XNWelcomeController* welcome = [[XNWelcomeController alloc] initWithScreen:ScreenForFrame(_hostWindow.frame)
                                                                         quiet:quiet];
    // Leaving Apps with apps picked: their real icons are fetched into this
    // profile's favicon database while the welcome finishes.
    __weak XNWindowHost* weakHost = self;
    if (![self boundModel].isPrivateWindow) {
      welcome.onImport = ^(NSWindow* window, NSString* searchEngine, void (^closed)(BOOL)) {
        return XNEmbeddedBrowserImport(window, searchEngine, closed);
      };
    }
    welcome.onAppsPicked = ^(NSArray<NSString*>* urls) {
      [[weakHost welcomeModel] prefetchFaviconsForPageURLs:urls completion:nil];
    };
    WelcomeController() = welcome;
    [WelcomeWaiting() addObject:self];
    [welcome showWithCompletion:^(XNWelcomeChoices* choices) {
      g_welcome_state = WelcomeState::kDone;
      WelcomeController() = nil;
      NSArray<XNWindowHost*>* hosts = WelcomeWaiting().allObjects;
      [WelcomeWaiting() removeAllObjects];
      [XNWindowHost welcomeFinished:choices hosts:hosts];
    }];
    return g_welcome_state == WelcomeState::kShowing;
  }
  if (g_welcome_state == WelcomeState::kShowing) {
    [WelcomeWaiting() addObject:self];
    return YES;
  }
  return NO;
}

// The tour's state lives in local state (xenon.onboarding, a JSON string),
// installed once. Shared windows have no window controller of their own, so
// the tour's "front window" is the first shown host's shell.
static void InstallTourStore() {
  static bool installed = false;
  if (installed) {
    return;
  }
  installed = true;
  [XNTourStore
      setLoader:^NSDictionary* {
        PrefService* local = g_browser_process ? g_browser_process->local_state() : nullptr;
        if (!local) {
          return nil;
        }
        NSData* data = [base::SysUTF8ToNSString(local->GetString(xenon::xprefs::kOnboarding))
            dataUsingEncoding:NSUTF8StringEncoding];
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        return [json isKindOfClass:NSDictionary.class] ? json : nil;
      }
          saver:^(NSDictionary* state) {
            PrefService* local = g_browser_process ? g_browser_process->local_state() : nullptr;
            NSData* data = [NSJSONSerialization dataWithJSONObject:state options:0 error:nil];
            if (local && data) {
              local->SetString(xenon::xprefs::kOnboarding,
                               base::SysNSStringToUTF8([[NSString alloc] initWithData:data
                                                                             encoding:NSUTF8StringEncoding]));
            }
          }];
  [XNTourController setHostProvider:^id<XNTourHost> {
    for (XNWindowHost* host in XNWindowHost.allHosts) {
      if (host.shownWindow && host.shell) {
        return (id<XNTourHost>)host.shell;
      }
    }
    return nil;
  }];
}

// Starts |track| in the first host whose shell is attached; waits for one up
// to 10 s.
+ (void)startTourTrack:(XNTourTrack)track triesLeft:(int)tries {
  for (XNWindowHost* host in XNWindowHost.allHosts) {
    if (!host->_closing && !Quitting() && host.shell && host.shownWindow) {
      [XNTourController startTrack:track forHost:(id<XNTourHost>)host.shell];
      return;
    }
  }
  if (tries <= 0 || Quitting()) {
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [XNWindowHost startTourTrack:track triesLeft:tries - 1];
  });
}

// The welcome closed: its choices go into the first waiting window's model,
// then the waiting windows come on screen and the password manager pick is
// installed there.
+ (void)welcomeFinished:(XNWelcomeChoices*)choices hosts:(NSArray<XNWindowHost*>*)hosts {
  xenon::SetPendingWelcomePasswordManager(choices.passwordManagerExtensionID);
  [self applyWelcomeChoices:choices hosts:hosts triesLeft:40];
  for (XNWindowHost* host in hosts) {
    if (!host->_closing && !Quitting()) {
      [host orderHostFront:YES];
    }
  }
  // The tour: the track from the last page (an early close picked none).
  InstallTourStore();
  [self startTourTrack:choices.completed ? choices.tour : XNTourTrackNone triesLeft:40];
}

// The first Space's engine in this window, whatever Space is shown (an import
// adds Spaces): the welcome's choices are for it. A private window's own.
- (XNChromiumBrowserModel*)welcomeModel {
  XNChromiumBrowserModel* shown = [self boundModel];
  if (!shown || shown.isPrivateWindow) {
    return shown;
  }
  return [self modelForSpace:XNSpaceRegistry.shared.spaces.firstObject.identifier];
}

// Into the first window whose first Space has an engine (normally at once; a
// window still making its Browser is waited for, up to 10 s).
+ (void)applyWelcomeChoices:(XNWelcomeChoices*)choices
                      hosts:(NSArray<XNWindowHost*>*)hosts
                  triesLeft:(int)tries {
  for (XNWindowHost* host in hosts) {
    if (!host->_closing && !Quitting() && [host welcomeModel]) {
      XNApplyWelcomeChoices(choices, [host welcomeModel]);
      [host installWelcomePasswordManager:1];
      return;
    }
  }
  if (tries <= 0 || Quitting()) {
    LOG(WARNING) << "Xenon welcome: no window to apply the choices to";
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [XNWindowHost applyWelcomeChoices:choices hosts:hosts triesLeft:tries - 1];
  });
}

// A password manager picked in the welcome and not installed yet (also after
// a quit right after the welcome), in this window's profile. Waits for the
// Space engine (|tries| times 250 ms).
- (void)installWelcomePasswordManager:(int)tries {
  if (xenon::PendingWelcomePasswordManager().empty() || _closing || Quitting()) {
    return;
  }
  XNChromiumBrowserModel* model = [self boundModel];
  if (!model) {
    if (tries > 1) {
      __weak XNWindowHost* weakSelf = self;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [weakSelf installWelcomePasswordManager:tries - 1];
      });
    }
    return;
  }
  __weak XNChromiumBrowserModel* weakModel = model;
  xenon::InstallPendingWelcomePasswordManager(model.browser, ^(NSString* url) {
    [weakModel addNewTabWithURL:url];
  });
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
  if ([self holdForWelcome]) {
    return;  // It comes on screen when the welcome closes.
  }
  NSWindow* window = _hostWindow;
  if (window.miniaturized) {
    [window deminiaturize:nil];
  }
  const BOOL wasVisible = window.visible;
  if (!wasVisible && !_firstShowRecorded) {
    _firstShowRecorded = YES;
    NSView* root = _shell.chromeRootView;
    _firstShowHadChrome = root && !root.hiddenOrHasHiddenAncestor;
    _firstShowPageOk =
        _shell.emptyStateVisible || _shell.pageHoleClosed || [self pageReadyForSpace:_shown forDisplay:YES];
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
  if (spaceID > 0 && !_closing) {
    [self bindShellToSpace:spaceID];
  }
  if (_live && spaceID == _liveTo && _swapping && _incoming == spaceID) {
    // The live slide landed: the incoming page is fully blended in, the
    // chrome and Chromium's state swap now (an unready page stays covered by
    // the backdrop until its first frame).
    _wanted = 0;
    _lastSwapWait = 0;
    _lastSwapGotFrame = _heldReady;
    _lastSwapPageReady = [self pageReadyForSpace:spaceID forDisplay:NO];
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
    // Gone, or its member never came: the window stays where it is.
    _wanted = 0;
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
  [self bindShellToSpace:target];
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
  if (_heldReady && [self pageReadyForSpace:sid forDisplay:NO]) {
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
  const BOOL pageReady = [self pageReadyForSpace:sid forDisplay:NO];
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

// A swap can land on an empty Space. Opening the page hole needs the
// actual empty panel or a rendered frame, since launch can have neither.
- (BOOL)pageReadyForSpace:(NSInteger)sid forDisplay:(BOOL)display {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window || !it->second.browser) {
    return NO;
  }
  const BOOL empty = display ? (sid == _shellState.spaceID && _shell.emptyStateVisible)
                             : !it->second.window->model().activeTab;
  if (empty) {
    return YES;
  }
  content::WebContents* contents =
      it->second.browser->GetTabStripModel()->GetActiveWebContents();
  content::RenderWidgetHostView* view = contents ? contents->GetRenderWidgetHostView() : nullptr;
  return view && view->IsSurfaceAvailableForCopy();
}

- (void)hidePrewarmedPages {
  for (const auto& [sid, member] : _members) {
    // SharedWindowSetVisible ignores shown, detached and unchanged proxies.
    if (sid != _shown) {
      xenon::SharedWindowSetVisible(member.proxy, NO);
    }
  }
}

- (void)cancelSwap {
  [self endLiveSlide:YES];
  ++_swapToken;
  _frameWaiter.reset();
  _swapping = NO;
  _holdReveal = NO;
  _heldReady = NO;
  [self endFade];
  [self hidePrewarmedPages];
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
  if (!_shell.sidebar.spaceSwipeAnimating) {
    // A slide still running binds when it lands (-showSpace:): rebinding under
    // it would cut it short.
    [self bindShellToSpace:sid];
  }
  _swapping = NO;
  _holdReveal = NO;
  _heldReady = NO;
  Member& incoming = it->second;
  XNChromiumBrowserModel* newModel = incoming.window->model();
  DVLOG(1) << "XENON-HOST reveal " << sid << " from " << from;
  if (_emptyOnArrival.erase(sid)) {
    [newModel showEmptyState];  // Made again after its last tab left.
  }
  [_shell flushPendingReload];
  [_shell updateFullscreenState];
  if (incoming.browser) {
    // The shown Space is the one in use: a link from another app, a new
    // window and the next launch go to its profile (as Chromium does for the
    // last activated window).
    Profile* profile = incoming.browser->GetProfile();
    profiles::SetLastUsedProfile(profile->GetBaseName());
    [newModel applyThemeColor];  // Chromium's theme follows the Space colour.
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
  }
  // No see-through hole: until its page has a frame, the shown Space's
  // backdrop covers the page area. A window not on screen yet (launch, a new
  // window) waits for the frame to be presented too.
  [self coverPageUntilReady:sid force:!_hostWindow.visible];
  [self hidePrewarmedPages];
  if (_hostWindow.keyWindow) {
    // The page takes the focus (as Arc), unless the Space shows no page.
    // One frame later: in the key window the focus change (first responder,
    // text input context, the renderer's focus) is main-thread work the
    // landing frame of a slide does not need.
    __weak XNWindowHost* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kFocusDelaySeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                     [weakSelf focusShownPageOfSpace:sid];
                   });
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

- (void)focusShownPageOfSpace:(NSInteger)sid {
  if (_closing || Quitting() || _shown != sid || !_hostWindow.keyWindow || _shell.commandBar) {
    return;
  }
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.browser) {
    return;
  }
  if (content::WebContents* contents =
          it->second.browser->GetTabStripModel()->GetActiveWebContents()) {
    contents->Focus();
  }
}

- (NSView*)transitionContent:(NSInteger)sid {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window) {
    return nil;
  }
  NSWindow* proxy = it->second.proxy;
  return xenon::SharedWindowIsProxy(proxy) ? xenon::SharedWindowContentOf(proxy) : nil;
}

- (BOOL)canTransitionFrom:(NSView*)outgoing to:(NSView*)incoming {
  return outgoing && !outgoing.hidden && incoming && outgoing.superview &&
         outgoing.superview == incoming.superview && _hostWindow.visible && !_hostWindow.miniaturized;
}

// Crossfades the page views from member |from| to |sid| (already _shown; the
// shell shows it). Whichever page view is higher in the window fades (out, or
// in from nothing), so no view is reordered; Chromium keeps the outgoing
// member visible until -endFade hides it (a hidden member's compositor stops,
// which would blank its page mid-fade). NO: not possible, nothing changed.
- (BOOL)beginFadeFrom:(NSInteger)from to:(NSInteger)sid {
  NSView* oldContent = [self transitionContent:from];
  NSView* newContent = [self transitionContent:sid];
  if (![self canTransitionFrom:oldContent to:newContent]) {
    return NO;
  }
  NSArray<NSView*>* order = oldContent.superview.subviews;
  const BOOL oldAbove = [order indexOfObject:oldContent] > [order indexOfObject:newContent];
  if (!oldAbove) {
    newContent.alphaValue = 0;
  }
  _fading = YES;
  _fadeFrom = from;
  _fadeOldContent = oldContent;
  _fadeNewContent = newContent;
  const NSUInteger token = ++_fadeToken;
  // Both are whole Chromium view trees; the shell's backdrop, above them,
  // shows only the page area of either.
  [self setMember:sid shown:YES];
  // Driven by a timer, not an NSAnimationContext (which did not run on
  // Chromium's layer-hosting content view): ease-out, every tick one more
  // Core Animation commit.
  _fadeStart = CACurrentMediaTime();
  _fadeOldAbove = oldAbove;
  _fadeTimer = XNCommonTimer(self, 1.0 / 120, YES, ^(XNWindowHost* me, NSTimer* t) {
    if (me->_fading && me->_fadeToken == token) [me fadeTick];
    else [t invalidate];
  });
  return YES;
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
  for (NSView* view in @[ _fadeOldContent ?: NSNull.null, _fadeNewContent ?: NSNull.null ]) {
    if ([view isKindOfClass:NSView.class]) {
      [view.layer removeAllAnimations];  // No stale animation left behind.
      view.alphaValue = 1;
    }
  }
  _fadeOldContent = _fadeNewContent = nil;
  if (from != _shown && _members.count(from)) {
    [self setMember:from shown:NO];
  }
}

#pragma mark Live slide

- (void)slideFromSpace:(NSInteger)from
               toSpace:(NSInteger)to
              progress:(CGFloat)progress
                  side:(NSInteger)side {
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
  NSView* oldContent = [self transitionContent:from];
  NSView* newContent = [self transitionContent:to];
  if (![self canTransitionFrom:oldContent to:newContent]) {
    return NO;
  }
  // An empty state on either side takes part too: the shell fades its empty
  // panel with the slide (-blendSpaceFrom:to:progress:), the host shows only
  // the other side's page under it. A page still covered (not drawn yet)
  // stays under the closed backdrop; the landing uncovers the incoming one.
  const BOOL oldEmpty = _shell.emptyStateVisible || ![self modelForSpace:from].activeTab;
  const BOOL newEmpty = ![self modelForSpace:to].activeTab;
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
  _liveOldEmpty = oldEmpty;
  _liveNewEmpty = newEmpty;
  // Fully transparent first when it fades in, so it never flashes.
  newContent.alphaValue = _liveNewAbove && !oldEmpty ? 0 : 1;
  oldContent.alphaValue = oldEmpty && !newEmpty ? 0 : 1;
  if (!newEmpty) {
    newContent.hidden = NO;  // An empty Space's hidden page stays out.
  }
  _live = YES;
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
  // The pages stay in place; the upper one's opacity carries the blend. A
  // side with its empty state has no page in the picture: the shell's empty
  // panel carries that blend.
  if (_liveOldEmpty || _liveNewEmpty) {
    _liveOldContent.alphaValue = _liveOldEmpty && !_liveNewEmpty ? 0 : 1;
    _liveNewContent.alphaValue = 1;
  } else if (_liveNewAbove) {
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
  _liveTo = 0;
  _liveProgress = 0;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  oldContent.alphaValue = 1;
  newContent.alphaValue = 1;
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
  if (![self windowForSpace:sid]) {
    return;
  }
  if (_coveredSpace == sid) {
    // Preserve the in-flight compositor callback and original deadline.
    _deferMembers |= force;
    _shell.pageHoleClosed = YES;
    return;
  }
  if (_coveredSpace) {
    [self uncoverPage];
  }
  if (!force && [self pageReadyForSpace:sid forDisplay:YES]) {
    _shell.pageHoleClosed = NO;
    return;
  }
  const NSUInteger token = ++_coverToken;
  ++_pageCoverCount;
  _coveredSpace = sid;
  _coverFrames = 0;
  if (force) {
    _deferMembers = YES;
  }
  _shell.pageHoleClosed = YES;
  DVLOG(1) << "XENON-HOST cover page of " << sid;
  const CFTimeInterval start = CACurrentMediaTime();
  __weak XNWindowHost* weakSelf = self;
  _coverTimer = XNCommonTimer(self, 1.0 / 60, YES, ^(XNWindowHost* me, NSTimer* timer) {
    if (me->_coverToken != token) {
      [timer invalidate];
      return;
    }
    if (CACurrentMediaTime() - start > kCoverCapSeconds) {
      [me uncoverPage];
      return;
    }
    if (me->_coverWaiter || ![me pageReadyForSpace:sid forDisplay:YES]) {
      return;
    }
    // The page has its frame: open once the browser
    // compositor has presented it.
    ui::Compositor* compositor = CompositorOf([me windowForSpace:sid]);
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
  });
}

- (void)uncoverPage {
  ++_coverToken;
  [_coverTimer invalidate];
  _coverTimer = nil;
  _coverWaiter.reset();
  const NSInteger sid = _coveredSpace;
  _coveredSpace = 0;
  _deferMembers = NO;
  _shell.pageHoleClosed = NO;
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
  [self showSpace:sid];
}

- (content::WebContents*)openURL:(const GURL&)url inSpace:(NSInteger)spaceID {
  XNChromiumBrowserModel* model = [self modelForSpace:spaceID];
  if (!model || ![self isSpaceReady:spaceID]) {
    return nullptr;
  }
  content::WebContents* contents = [model openURLInSpace:url];
  if (spaceID != _shown) {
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

// Shows |contents| (its Space, then its tab) and returns the window it is in,
// or nil when it is no tab of a window on screen.
+ (NSWindow*)revealContents:(content::WebContents*)contents {
  for (XNWindowHost* host in Hosts()) {
    if (!host->_hostWindow.visible) {
      continue;
    }
    for (const auto& [sid, member] : host->_members) {
      XNChromiumBrowserModel* model = member.window ? member.window->model() : nil;
      XNTab* tab = [model tabWhereContents:^BOOL(content::WebContents* candidate) {
        return candidate == contents;
      }];
      if (!tab) {
        continue;
      }
      NSWindow* window = host->_hostWindow;
      const NSInteger space = sid;
      [model selectTab:tab];
      if (space != host->_shown) {
        [host showSpace:space];
      }
      return window;
    }
  }
  return nil;
}

// The user closes the window. Pages with a "Leave site?" question ask first,
// one after the other, each shown while it asks (the shown Space's first).
// Then the window says how many tabs close with it. Staying or cancelling
// anywhere keeps the window as it is.
- (void)closeWindow {
  if (_closing || _askingToClose) {
    return;
  }
  _askingToClose = YES;
  _spacesToAsk.clear();
  if (_members.count(_shown)) {
    _spacesToAsk.push_back(_shown);
  }
  for (const auto& [sid, member] : _members) {
    if (sid != _shown) {
      _spacesToAsk.push_back(sid);
    }
  }
  [self askNextSpace];
}

- (void)askNextSpace {
  const NSUInteger attempt = ++_closeAttempt;
  while (!_spacesToAsk.empty()) {
    const NSInteger sid = _spacesToAsk.front();
    _spacesToAsk.erase(_spacesToAsk.begin());
    auto it = _members.find(sid);
    if (it == _members.end() || !it->second.browser) {
      continue;
    }
    BrowserWindowInterface* browser = it->second.browser;
    __weak XNWindowHost* weakSelf = self;
    // Later: the answer comes from inside the unload controller.
    auto answered = base::BindRepeating(^(bool leave) {
      dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf pagesOfSpace:sid answered:leave attempt:attempt];
      });
    });
    if (UnloadController::From(browser)->RunBeforeUnloadForShutdown(
            /*skip_beforeunload=*/false, answered)) {
      return;
    }
  }
  [self confirmTabCount];
}

- (void)pagesOfSpace:(NSInteger)sid answered:(BOOL)leave attempt:(NSUInteger)attempt {
  if (!_askingToClose || attempt != _closeAttempt) {
    return;
  }
  if (!leave || Quitting()) {
    _askingToClose = NO;
    return;
  }
  // Only the answers were wanted: back to an ordinary open window, so a
  // cancelled count leaves nothing half closed. (Resetting answers "no" once
  // more: a new number drops that.)
  ++_closeAttempt;
  auto it = _members.find(sid);
  if (it != _members.end() && it->second.browser) {
    UnloadController::From(it->second.browser)->ResetBeforeUnloadForShutdown();
  }
  [self askNextSpace];
}

- (void)confirmTabCount {
  NSUInteger count = 0;
  for (const auto& [sid, member] : _members) {
    count += member.window ? member.window->model().unpinnedTabCount : 0;
  }
  if (!count || !XNShellState.warnsBeforeClosingWindow || !_hostWindow.visible) {
    _askingToClose = NO;
    [self closeMembers];
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = count == 1 ? @"Close window and 1 tab?"
                                 : [NSString stringWithFormat:@"Close window and %lu tabs?",
                                                              (unsigned long)count];
  alert.informativeText = @"Unpinned tabs in every Space of this window will be closed and won’t "
                          @"come back. Pinned tabs and favorites stay in the sidebar.";
  [alert addButtonWithTitle:@"Close"];
  [alert addButtonWithTitle:@"Cancel"].keyEquivalent = @"\e";
  alert.showsSuppressionButton = YES;
  alert.suppressionButton.title = @"Don’t show this message again";
  __weak XNWindowHost* weakSelf = self;
  [alert beginSheetModalForWindow:_hostWindow
                completionHandler:^(NSModalResponse response) {
                  XNWindowHost* me = weakSelf;
                  if (!me) {
                    return;
                  }
                  me->_askingToClose = NO;
                  if (response != NSAlertFirstButtonReturn) {
                    return;
                  }
                  if (alert.suppressionButton.state == NSControlStateValueOn) {
                    XNShellState.warnsBeforeClosingWindow = NO;
                  }
                  // After the sheet is off the window.
                  dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf closeMembers];
                  });
                }];
}

// The close itself, agreed to: nothing asks any more.
- (void)closeMembers {
  if (_closing) {
    return;
  }
  DVLOG(1) << "XENON-HOST close window, members=" << _members.size();
  _closing = YES;
  _wanted = 0;
  [self cancelSwap];
  // Hidden members first, the shown one last (it stays on screen until the
  // others are gone).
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
  for (const auto& [sid, member] : _members) {
    if (member.window) {
      member.window->model().removesUnpinnedTabsOnClose = YES;
    }
  }
  for (BrowserWindowInterface* browser : browsers) {
    if (browser->GetWindow()) {
      // Every page had its say (-closeWindow): none may keep running now.
      UnloadController::From(browser)->set_force_skip_warning_user_on_close(true);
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
