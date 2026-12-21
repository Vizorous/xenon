// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_link_peek.h"

#include <map>
#include <string_view>
#include <utility>

#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/strings/string_util.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/time/time.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/common/webui_url_constants.h"
#include "content/public/common/url_constants.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_web_contents_delegate/browser_web_contents_delegate.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_feature.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_peek_hooks.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_find_bar.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_link_peek_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_store.h"
#include "chrome/browser/ui/find_bar/find_bar_controller.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/web_modal/browser_window_modal_dialog_delegate.h"
#include "components/find_in_page/find_tab_helper.h"
#include "components/find_in_page/find_types.h"
#include "components/tabs/public/tab_interface.h"
#include "components/web_modal/web_contents_modal_dialog_manager.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/referrer.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"
#include "third_party/blink/public/mojom/loader/referrer.mojom.h"
#include "ui/base/window_open_disposition.h"
#include "ui/views/view.h"
#include "ui/views/widget/widget.h"

namespace xenon {

namespace {

using PeekMap = std::map<const BrowserWindowInterface*, std::unique_ptr<LinkPeek>>;

PeekMap& Peeks() {
  static base::NoDestructor<PeekMap> peeks;
  return *peeks;
}

int g_live_count = 0;

// The Xenon window drawing |browser| (a normal window with Xenon chrome).
XenonWindow* XenonWindowOf(const BrowserWindowInterface* browser) {
  if (!browser || !IsEnabled() ||
      browser->GetType() != BrowserWindowInterface::TYPE_NORMAL) {
    return nullptr;
  }
  return XenonWindow::FromBrowser(const_cast<BrowserWindowInterface*>(browser));
}

bool IsTabOf(BrowserWindowInterface* browser, content::WebContents* contents) {
  return browser && contents &&
         browser->GetTabStripModel()->GetIndexOfWebContents(contents) !=
             TabStripModel::kNoTab;
}

NSString* HostText(const GURL& url) {
  if (url.SchemeIsHTTPOrHTTPS() && url.has_host()) {
    std::string host(url.host());
    if (base::StartsWith(host, "www.")) {
      host = host.substr(4);
    }
    return base::SysUTF8ToNSString(host);
  }
  return base::SysUTF8ToNSString(url.possibly_invalid_spec());
}

// A link click in a pinned / favorite tab that leaves the site: cancelled,
// opened in the window's peek instead (Arc). Same-site navigations, reloads,
// history, forms and script-only redirects stay in the tab.
class PeekNavigationThrottle : public content::NavigationThrottle {
 public:
  explicit PeekNavigationThrottle(content::NavigationThrottleRegistry& registry)
      : content::NavigationThrottle(registry) {}
  ~PeekNavigationThrottle() override = default;

  ThrottleCheckResult WillStartRequest() override {
    content::NavigationHandle* handle = navigation_handle();
    content::WebContents* contents = handle->GetWebContents();
    if (!handle->IsInPrimaryMainFrame() || !handle->IsRendererInitiated() ||
        !handle->HasUserGesture() || handle->IsPost() ||
        handle->GetReloadType() != content::ReloadType::NONE ||
        !ui::PageTransitionCoreTypeIs(handle->GetPageTransition(),
                                      ui::PAGE_TRANSITION_LINK) ||
        (handle->GetPageTransition() & ui::PAGE_TRANSITION_FORWARD_BACK) ||
        !handle->GetURL().SchemeIsHTTPOrHTTPS()) {
      return PROCEED;
    }
    const GURL& current = contents->GetLastCommittedURL();
    if (!current.SchemeIsHTTPOrHTTPS() ||
        net::registry_controlled_domains::SameDomainOrHost(
            handle->GetURL(), current,
            net::registry_controlled_domains::INCLUDE_PRIVATE_REGISTRIES)) {
      return PROCEED;
    }
    if (LinkPeek::ForContents(contents) || !LinkPeek::IsPinnedOrFavorite(contents)) {
      return PROCEED;
    }
    content::OpenURLParams params(handle->GetURL(),
                                  content::Referrer(handle->GetReferrer().url,
                                                    handle->GetReferrer().policy),
                                  WindowOpenDisposition::CURRENT_TAB,
                                  ui::PAGE_TRANSITION_LINK,
                                  /*is_renderer_initiated=*/false);
    params.initiator_origin = handle->GetInitiatorOrigin();
    params.user_gesture = true;
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<content::WebContents> source,
               content::OpenURLParams params) {
              tabs::TabInterface* tab =
                  source ? tabs::TabInterface::MaybeGetFromContents(source.get())
                         : nullptr;
              BrowserWindowInterface* browser =
                  tab ? tab->GetBrowserWindowInterface() : nullptr;
              if (browser) {
                LinkPeek::OpenURL(browser, params);
              }
            },
            contents->GetWeakPtr(), std::move(params)));
    return CANCEL_AND_IGNORE;
  }

  const char* GetNameForLogging() override { return "XenonPeekNavigationThrottle"; }
};

}  // namespace

// static
LinkPeek* LinkPeek::Existing(const BrowserWindowInterface* browser) {
  auto it = Peeks().find(browser);
  return it == Peeks().end() || it->second->closing_ ? nullptr : it->second.get();
}

// static
LinkPeek* LinkPeek::ForBrowser(const BrowserWindowInterface* browser) {
  LinkPeek* peek = Existing(browser);
  return peek && peek->OnOpenerTab() ? peek : nullptr;
}

bool LinkPeek::OnOpenerTab() const {
  return browser_ && opener_ &&
         browser_->GetTabStripModel()->GetActiveWebContents() == opener_.get();
}

// static
LinkPeek* LinkPeek::ForContents(const content::WebContents* contents) {
  for (const auto& [browser, peek] : Peeks()) {
    if (peek->contents_ == contents) {
      return peek.get();
    }
  }
  return nullptr;
}

// static
int LinkPeek::LiveCount() {
  return g_live_count;
}

// static
bool LinkPeek::IsPinnedOrFavorite(content::WebContents* contents) {
  tabs::TabInterface* tab =
      contents ? tabs::TabInterface::MaybeGetFromContents(contents) : nullptr;
  XenonWindow* window = tab ? XenonWindowOf(tab->GetBrowserWindowInterface()) : nullptr;
  if (!window || !window->model()) {
    return false;
  }
  XNTab* item = [window->model() tabWhereContents:^BOOL(content::WebContents* c) {
    return c == contents;
  }];
  return item && (item.pinned || item.isFavorite);
}

// static
void LinkPeek::Register(std::unique_ptr<LinkPeek> peek) {
  const BrowserWindowInterface* browser = peek->browser_;
  auto it = Peeks().find(browser);
  if (it != Peeks().end()) {
    // A closing one waiting for its posted deletion: delete it later.
    std::unique_ptr<LinkPeek> old = std::move(it->second);
    Peeks().erase(it);
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce([](std::unique_ptr<LinkPeek>) {}, std::move(old)));
  }
  Peeks()[browser] = std::move(peek);
}

// static
LinkPeek* LinkPeek::OpenURL(BrowserWindowInterface* browser,
                            const content::OpenURLParams& params) {
  if (!XenonWindowOf(browser)) {
    return nullptr;
  }
  if (LinkPeek* hidden = Existing(browser); hidden && !hidden->OnOpenerTab()) {
    hidden->Close();  // Another tab's peek: this tab gets its own.
  }
  if (LinkPeek* open = ForBrowser(browser)) {
    content::NavigationController::LoadURLParams load(params);
    open->contents_->GetController().LoadURLWithParams(load);
    open->Show(false);
    return open;
  }
  content::WebContents::CreateParams create(browser->GetProfile());
  std::unique_ptr<LinkPeek> peek(
      new LinkPeek(browser, content::WebContents::Create(create)));
  LinkPeek* raw = peek.get();
  Register(std::move(peek));
  content::NavigationController::LoadURLParams load(params);
  raw->contents_->GetController().LoadURLWithParams(load);
  raw->Show(true);
  return raw;
}

// static
LinkPeek* LinkPeek::Adopt(BrowserWindowInterface* browser,
                          std::unique_ptr<content::WebContents> contents,
                          const GURL& target_url) {
  if (!XenonWindowOf(browser)) {
    return nullptr;
  }
  if (LinkPeek* hidden = Existing(browser); hidden && !hidden->OnOpenerTab()) {
    hidden->Close();  // Another tab's peek: this tab gets its own.
  }
  if (LinkPeek* open = ForBrowser(browser)) {
    if (target_url.is_valid() && !target_url.IsAboutBlank()) {
      open->Navigate(target_url, ui::PAGE_TRANSITION_LINK);
      open->Show(false);
      return open;
    }
    open->Close();
  }
  std::unique_ptr<LinkPeek> peek(new LinkPeek(browser, std::move(contents)));
  LinkPeek* raw = peek.get();
  Register(std::move(peek));
  raw->Show(true);
  return raw;
}

// static
void LinkPeek::DestroyFor(const BrowserWindowInterface* browser) {
  auto it = Peeks().find(browser);
  if (it == Peeks().end()) {
    return;
  }
  std::unique_ptr<LinkPeek> peek = std::move(it->second);
  Peeks().erase(it);
  peek.reset();
}

LinkPeek::LinkPeek(BrowserWindowInterface* browser,
                   std::unique_ptr<content::WebContents> contents)
    : browser_(browser), contents_(contents.get()) {
  ++g_live_count;
  if (content::WebContents* active = browser->GetTabStripModel()->GetActiveWebContents()) {
    opener_ = active->GetWeakPtr();
  }
  // A tab made for this window's strip but kept out of it: every tab
  // feature, no row, no session entry.
  tab_ = std::make_unique<tabs::TabModel>(std::move(contents),
                                          browser->GetTabStripModel());
  contents_->SetDelegate(this);
  if (auto* modal =
          web_modal::WebContentsModalDialogManager::FromWebContents(contents_)) {
    modal->SetDelegate(BrowserWindowModalDialogDelegate::From(browser));
  }
  Observe(contents_);
  browser->GetTabStripModel()->AddObserver(this);
}

LinkPeek::~LinkPeek() {
  --g_live_count;
  RouteFindBar(false);
  if (view_) {
    if (XenonWindow* window = XenonWindowOf(browser_)) {
      [window->controller() removeLinkPeek:view_ animated:NO];
    }
    view_.onClose = nil;
    view_.onExpand = nil;
    view_.onBack = nil;
    view_.onForward = nil;
    view_.onPageFrameChange = nil;
    view_.onAnimationEnd = nil;
    [view_ removeFromSuperview];
    view_ = nil;
  }
  DetachPageView();
  Observe(nullptr);
  if (tab_) {
    if (contents_->GetDelegate() == this) {
      contents_->SetDelegate(nullptr);
    }
    if (auto* modal =
            web_modal::WebContentsModalDialogManager::FromWebContents(contents_)) {
      modal->SetDelegate(nullptr);
    }
    tab_.reset();
  }
  contents_ = nullptr;
}

content::WebContentsDelegate* LinkPeek::BrowserDelegate() const {
  return BrowserWebContentsDelegate::From(browser_);
}

namespace {

// The last real mouse down (any button) in screen coordinates: where a peek
// opened by a link click grows from and shrinks back to. A context-menu open
// keeps the right click on the link.
struct LastClick {
  NSPoint screen = NSZeroPoint;
  NSTimeInterval time = -1;
};

LastClick& LastMouseDown() {
  static LastClick click;
  return click;
}

void WatchMouseDowns() {
  static id monitor = nil;
  if (monitor) {
    return;
  }
  monitor = [NSEvent
      addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                                           NSEventMaskOtherMouseDown
                                   handler:^NSEvent*(NSEvent* event) {
                                     if (event.window) {
                                       LastMouseDown().screen = [event.window
                                           convertPointToScreen:event.locationInWindow];
                                       LastMouseDown().time = event.timestamp;
                                     }
                                     return event;
                                   }];
}

// The recent click in |window|'s coordinates; NAN when there is none (a
// keyboard open, or the click was long ago or outside the window).
NSPoint RecentClickInWindow(NSWindow* window) {
  const LastClick& click = LastMouseDown();
  if (!window || click.time < 0 ||
      NSProcessInfo.processInfo.systemUptime - click.time > 2.0) {
    return NSMakePoint(NAN, NAN);
  }
  const NSPoint p = [window convertPointFromScreen:click.screen];
  if (!NSPointInRect(p, window.contentView.superview.bounds)) {
    return NSMakePoint(NAN, NAN);
  }
  return p;
}

}  // namespace

void LinkPeek::Show(bool animated) {
  WatchMouseDowns();
  XenonWindow* window = XenonWindowOf(browser_);
  XNBrowserWindowController* controller = window ? window->controller() : nil;
  if (!controller || closing_) {
    return;
  }
  if (!view_) {
    view_ = [[XNLinkPeekView alloc] initWithFrame:NSZeroRect];
    base::WeakPtr<LinkPeek> weak = weak_factory_.GetWeakPtr();
    view_.onClose = ^{
      if (weak) {
        weak->Close();
      }
    };
    view_.onExpand = ^{
      if (weak) {
        weak->Promote();
      }
    };
    view_.onBack = ^{
      if (weak && weak->contents_->GetController().CanGoBack()) {
        weak->contents_->GetController().GoBack();
      }
    };
    view_.onForward = ^{
      if (weak && weak->contents_->GetController().CanGoForward()) {
        weak->contents_->GetController().GoForward();
      }
    };
    view_.onPageFrameChange = ^(NSRect) {
      if (weak) {
        weak->PlacePageView();
      }
    };
  }
  view_.owner = window->model();
  UpdateView();
  if (!window->ShellShowsThis()) {
    return;  // Shown when this Space is bound again (ShellBound()).
  }
  if (!OnOpenerTab()) {
    return;  // Shown when its tab is active again (OnTabStripModelChanged).
  }
  if (!clip_) {
    clip_ = [[NSView alloc] initWithFrame:NSZeroRect];
    clip_.wantsLayer = YES;
    clip_.layer.masksToBounds = YES;
    clip_.layer.cornerRadius = 12;
    // The card's bottom corners (the strip is above); not flipped.
    clip_.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    clip_.autoresizesSubviews = YES;
    // Glass first; the page fades in over it once it has painted.
    XNGlassView* glass = [[XNGlassView alloc] initWithFrame:NSZeroRect];
    glass.strength = 1;
    glass.blur = 1;
    glass.frame = clip_.bounds;
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [clip_ addSubview:glass];
    glass_ = glass;
  }
  NSView* page = contents_->GetNativeView().GetNativeNSView();
  if (page.superview != clip_) {
    [page removeFromSuperview];
    page.frame = clip_.bounds;
    page.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [clip_ addSubview:page];
    if (glass_) {
      page.alphaValue = 0;
    }
    if (!contents_->IsLoading() && !contents_->GetController().IsInitialNavigation()) {
      RevealPage();
    }
  }
  // In the card before it animates in: the page grows with it.
  PlacePageView();
  const bool was_shown = controller.linkPeek == view_ && view_.superview;
  const bool animate_in = animated && !was_shown;
  [controller showLinkPeek:view_
           fromWindowPoint:animate_in ? RecentClickInWindow(controller.window)
                                      : NSMakePoint(NAN, NAN)
                  animated:animate_in];
  if (!was_shown) {
    contents_->Focus();
  }
}

void LinkPeek::ShellBound() {
  if (!closing_) {
    Show(false);
  }
}

void LinkPeek::Hide() {
  if (closing_ || !view_) {
    return;
  }
  RouteFindBar(false);
  NSWindow* window = view_.window;
  NSResponder* fr = window.firstResponder;
  if ([fr isKindOfClass:NSView.class] && [(NSView*)fr isDescendantOf:view_]) {
    [window makeFirstResponder:nil];
  }
  // The card goes with its dim, contraction and blur (the controller clears
  // the background effects when its peek is removed).
  XenonWindow* xenon_window = XenonWindowOf(browser_);
  if (XNBrowserWindowController* controller =
          xenon_window ? xenon_window->controller() : nil) {
    [controller removeLinkPeek:view_ animated:NO];
  } else {
    [view_ removeFromSuperview];
  }
  DetachPageView();
}

// The page lives in the card (its page hole), above the Xenon chrome: the
// chrome (backdrop, top bar) is drawn above the Browser's own content view,
// so a page there only showed where the chrome has its page hole (the normal
// page's rect), never in the card's taller hole. Chromium still finds its
// widget through the owner mark (SharedWindowSetViewOwner), and its mouse
// hit test ([window.contentView hitTest:]) reaches it in the chrome.
void LinkPeek::PlacePageView() {
  XenonWindow* window = XenonWindowOf(browser_);
  if (!window || !clip_ || closing_ || !view_ || !window->browser_view()) {
    return;
  }
  views::Widget* widget = window->browser_view()->GetWidget();
  NSWindow* proxy = widget ? widget->GetNativeWindow().GetNativeNSWindow() : nil;
  xenon::SharedWindowSetViewOwner(clip_, proxy);
  // The page behind (Browser's content view): contracts with the top bar.
  view_.backgroundPageView = widget ? widget->GetNativeView().GetNativeNSView() : nil;
  if (view_.contentView != clip_) {
    view_.contentView = clip_;
  }
}

void LinkPeek::SchedulePlacePageView() {
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&LinkPeek::PlacePageView, weak_factory_.GetWeakPtr()));
}

void LinkPeek::DetachPageView() {
  if (view_ && view_.contentView == clip_) {
    view_.contentView = nil;
  }
  if (contents_) {
    NSView* page = contents_->GetNativeView().GetNativeNSView();
    if (page.superview == clip_) {
      [page removeFromSuperview];
    }
  }
  [clip_ removeFromSuperview];
  clip_ = nil;
  glass_ = nil;
}

void LinkPeek::UpdateView() {
  if (!view_ || !contents_) {
    return;
  }
  const GURL& url = contents_->GetVisibleURL();
  view_.url = base::SysUTF8ToNSString(url.possibly_invalid_spec());
  view_.host = HostText(url);
  view_.title = base::SysUTF16ToNSString(contents_->GetTitle());
  view_.canGoBack = contents_->GetController().CanGoBack();
  view_.canGoForward = contents_->GetController().CanGoForward();
  view_.loading = contents_->IsLoading();
}

void LinkPeek::Navigate(const GURL& url, ui::PageTransition transition) {
  if (!url.is_valid() || closing_) {
    return;
  }
  content::NavigationController::LoadURLParams load(url);
  load.transition_type = transition;
  contents_->GetController().LoadURLWithParams(load);
}

void LinkPeek::Close() {
  if (closing_) {
    return;
  }
  closing_ = true;
  RouteFindBar(false);
  XenonWindow* window = XenonWindowOf(browser_);
  XNBrowserWindowController* controller = window ? window->controller() : nil;
  // The card shrinks back to the click with the page in it: the page stays
  // until the animation is over (the destructor detaches it).
  const bool animated = view_ && view_.window && controller.linkPeek == view_;
  if (animated) {
    NSResponder* fr = view_.window.firstResponder;
    if ([fr isKindOfClass:NSView.class] && [(NSView*)fr isDescendantOf:view_]) {
      [view_.window makeFirstResponder:nil];
      if (content::WebContents* active =
              browser_->GetTabStripModel()->GetActiveWebContents()) {
        active->Focus();
      }
    }
  }
  [controller removeLinkPeek:view_ animated:animated];
  if (!animated) {
    DetachPageView();
  }
  auto it = Peeks().find(browser_);
  if (it == Peeks().end() || it->second.get() != this) {
    if (animated) {
      DetachPageView();
    }
    return;
  }
  std::unique_ptr<LinkPeek> self = std::move(it->second);
  Peeks().erase(it);
  if (animated && contents_) {
    // Only on screen until the animation is over: the page talks to nobody.
    Observe(nullptr);
    if (contents_->GetDelegate() == this) {
      contents_->SetDelegate(nullptr);
    }
  }
  // Not now: we may be inside a callback of the page (CloseContents, a
  // key event); after the close animation when there is one.
  base::SequencedTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, base::BindOnce([](std::unique_ptr<LinkPeek>) {}, std::move(self)),
      animated ? base::Seconds([XNLinkPeekView closeDuration] + 0.05) : base::TimeDelta());
}

void LinkPeek::Promote() {
  if (closing_ || !tab_) {
    return;
  }
  closing_ = true;
  RouteFindBar(false);
  XenonWindow* window = XenonWindowOf(browser_);
  if (window) {
    [window->controller() removeLinkPeek:view_ animated:NO];
  }
  DetachPageView();
  Observe(nullptr);
  TabStripModel* strip = browser_->GetTabStripModel();
  strip->RemoveObserver(this);
  contents_->SetDelegate(nullptr);
  // The same WebContents (and every tab feature) becomes the active tab:
  // nothing reloads. The Xenon model files it in the Space like any tab
  // Chromium opened.
  strip->InsertDetachedTabAt(strip->count(), std::move(tab_),
                             AddTabTypes::ADD_ACTIVE);
  auto it = Peeks().find(browser_);
  if (it == Peeks().end() || it->second.get() != this) {
    return;
  }
  std::unique_ptr<LinkPeek> self = std::move(it->second);
  Peeks().erase(it);
  base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce([](std::unique_ptr<LinkPeek>) {}, std::move(self)));
}

void LinkPeek::RouteFindBar(bool to_peek) {
  if (to_peek == find_routed_) {
    return;
  }
  XenonWindow* window = XenonWindowOf(browser_);
  XenonFindBar* find_bar = window ? window->find_bar() : nullptr;
  FindBarController* controller = find_bar ? find_bar->GetFindBarController() : nullptr;
  if (!controller) {
    find_routed_ = false;
    return;
  }
  if (to_peek) {
    controller->ChangeWebContents(contents_);
  } else {
    controller->EndFindSession(find_in_page::SelectionAction::kKeep,
                               find_in_page::ResultAction::kKeep);
    controller->ChangeWebContents(browser_->GetTabStripModel()->GetActiveWebContents());
  }
  find_routed_ = to_peek;
}

bool LinkPeek::HandleCommand(int command_id) {
  if (closing_) {
    return false;
  }
  content::NavigationController& nav = contents_->GetController();
  switch (command_id) {
    case IDC_CLOSE_TAB:
      Close();
      return true;
    case IDC_BACK:
      if (nav.CanGoBack()) {
        nav.GoBack();
      }
      return true;
    case IDC_FORWARD:
      if (nav.CanGoForward()) {
        nav.GoForward();
      }
      return true;
    case IDC_RELOAD:
      nav.Reload(content::ReloadType::NORMAL, true);
      return true;
    case IDC_RELOAD_BYPASSING_CACHE:
    case IDC_RELOAD_CLEARING_CACHE:
      nav.Reload(content::ReloadType::BYPASSING_CACHE, true);
      return true;
    case IDC_STOP:
      contents_->Stop();
      return true;
    case IDC_FIND:
    case IDC_FIND_NEXT:
    case IDC_FIND_PREVIOUS: {
      if (!find_in_page::FindTabHelper::FromWebContents(contents_)) {
        return true;
      }
      RouteFindBar(true);
      XenonWindow* window = XenonWindowOf(browser_);
      XenonFindBar* find_bar = window ? window->find_bar() : nullptr;
      if (FindBarController* controller =
              find_bar ? find_bar->GetFindBarController() : nullptr) {
        controller->Show(command_id != IDC_FIND, command_id != IDC_FIND_PREVIOUS);
      }
      return true;
    }
    case IDC_COPY_URL: {
      NSPasteboard* pb = NSPasteboard.generalPasteboard;
      [pb clearContents];
      [pb setString:base::SysUTF8ToNSString(contents_->GetVisibleURL().spec())
            forType:NSPasteboardTypeString];
      return true;
    }
    default:
      return false;
  }
}

// content::WebContentsDelegate:

content::WebContents* LinkPeek::OpenURLFromTab(
    content::WebContents* source,
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> navigation_handle_callback) {
  if (closing_ || source != contents_) {
    return nullptr;
  }
  // In-page navigation, and a shift+click in the peek, stay in the peek.
  if (params.disposition == WindowOpenDisposition::CURRENT_TAB ||
      (params.disposition == WindowOpenDisposition::NEW_WINDOW &&
       params.is_renderer_initiated)) {
    content::NavigationController::LoadURLParams load(params);
    base::WeakPtr<content::NavigationHandle> handle =
        contents_->GetController().LoadURLWithParams(load);
    if (handle && navigation_handle_callback) {
      std::move(navigation_handle_callback).Run(*handle);
    }
    return contents_;
  }
  // New tabs / windows: the browser's own rules (a tab of the Space).
  return BrowserDelegate()->OpenURLFromTab(source, params,
                                           std::move(navigation_handle_callback));
}

content::WebContents* LinkPeek::AddNewContents(
    content::WebContents* source,
    std::unique_ptr<content::WebContents> new_contents,
    const GURL& target_url,
    WindowOpenDisposition disposition,
    const blink::mojom::WindowFeatures& window_features,
    bool user_gesture,
    bool* was_blocked) {
  return BrowserDelegate()->AddNewContents(source, std::move(new_contents),
                                           target_url, disposition,
                                           window_features, user_gesture,
                                           was_blocked);
}

void LinkPeek::NavigationStateChanged(content::WebContents* source,
                                      content::InvalidateTypes changed_flags) {
  UpdateView();
}

void LinkPeek::LoadingStateChanged(content::WebContents* source,
                                   bool should_show_loading_ui) {
  UpdateView();
}

void LinkPeek::CloseContents(content::WebContents* source) {
  Close();
}

void LinkPeek::ActivateContents(content::WebContents* contents) {}

content::KeyboardEventProcessingResult LinkPeek::PreHandleKeyboardEvent(
    content::WebContents* source,
    const input::NativeWebKeyboardEvent& event) {
  return BrowserDelegate()->PreHandleKeyboardEvent(source, event);
}

bool LinkPeek::HandleKeyboardEvent(content::WebContents* source,
                                   const input::NativeWebKeyboardEvent& event) {
  return BrowserDelegate()->HandleKeyboardEvent(source, event);
}

content::JavaScriptDialogManager* LinkPeek::GetJavaScriptDialogManager(
    content::WebContents* source) {
  return BrowserDelegate()->GetJavaScriptDialogManager(source);
}

void LinkPeek::RunFileChooser(content::RenderFrameHost* render_frame_host,
                              scoped_refptr<content::FileSelectListener> listener,
                              const blink::mojom::FileChooserParams& params) {
  BrowserDelegate()->RunFileChooser(render_frame_host, std::move(listener), params);
}

void LinkPeek::EnumerateDirectory(content::WebContents* web_contents,
                                  scoped_refptr<content::FileSelectListener> listener,
                                  const base::FilePath& path) {
  BrowserDelegate()->EnumerateDirectory(web_contents, std::move(listener), path);
}

void LinkPeek::RequestMediaAccessPermission(content::WebContents* web_contents,
                                            const content::MediaStreamRequest& request,
                                            content::MediaResponseCallback callback) {
  BrowserDelegate()->RequestMediaAccessPermission(web_contents, request,
                                                  std::move(callback));
}

bool LinkPeek::CheckMediaAccessPermission(content::RenderFrameHost* render_frame_host,
                                          const url::Origin& security_origin,
                                          blink::mojom::MediaStreamType type) {
  return BrowserDelegate()->CheckMediaAccessPermission(render_frame_host,
                                                       security_origin, type);
}

void LinkPeek::BeforeUnloadFired(content::WebContents* tab,
                                 bool proceed,
                                 bool* proceed_to_fire_unload) {
  *proceed_to_fire_unload = proceed;
}

// content::WebContentsObserver:

void LinkPeek::TitleWasSet(content::NavigationEntry* entry) {
  UpdateView();
}

void LinkPeek::DidFinishNavigation(content::NavigationHandle* handle) {
  UpdateView();
}

void LinkPeek::DidFirstVisuallyNonEmptyPaint() {
  RevealPage();
}

void LinkPeek::DidStopLoading() {
  RevealPage();
}

void LinkPeek::RevealPage() {
  if (!glass_ || !contents_) {
    return;
  }
  NSView* glass = glass_;
  glass_ = nil;
  NSView* page = contents_->GetNativeView().GetNativeNSView();
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.18;
    page.animator.alphaValue = 1;
  }
      completionHandler:^{
        [glass removeFromSuperview];
      }];
}

void LinkPeek::PrimaryMainFrameRenderProcessGone(base::TerminationStatus status) {
  UpdateView();
}

// TabStripModelObserver:

void LinkPeek::OnTabStripModelChanged(TabStripModel* tab_strip_model,
                                      const TabStripModelChange& change,
                                      const TabStripSelectionChange& selection) {
  if (closing_) {
    return;
  }
  // Its tab closed (or left the window): the peek goes with it.
  if (!opener_ || !IsTabOf(browser_, opener_.get())) {
    Close();
    return;
  }
  // A peek is its tab's: another tab shows normally, its own brings it back.
  if (selection.active_tab_changed()) {
    if (!OnOpenerTab()) {
      Hide();
      return;
    }
    Show(false);
  }
  // A newly shown tab's page view is added on top of the content view:
  // put the peek's back above it.
  SchedulePlacePageView();
}

void LinkPeek::OnTabStripModelDestroyed(TabStripModel* tab_strip_model) {
  if (closing_) {
    // Closed and only waiting for its close animation: the Browser goes
    // first; never touch it again.
    browser_ = nullptr;
    return;
  }
  DestroyFor(browser_);
}

// Hooks (xenon_peek_hooks.h).

content::WebContents* MaybeOpenURLInPeek(BrowserWindowInterface* browser,
                                         content::WebContents* source,
                                         const content::OpenURLParams& params) {
  if (!XenonWindowOf(browser) || !IsTabOf(browser, source) ||
      !params.url.SchemeIsHTTPOrHTTPS() || !params.user_gesture ||
      !params.is_renderer_initiated) {
    return nullptr;
  }
  // Shift+click on a link (the page asks for a new window), or a pinned /
  // favorite page opening a new foreground tab (target=_blank).
  const bool shift_click = params.disposition == WindowOpenDisposition::NEW_WINDOW;
  const bool pinned_new_tab =
      params.disposition == WindowOpenDisposition::NEW_FOREGROUND_TAB &&
      LinkPeek::IsPinnedOrFavorite(source);
  if (!shift_click && !pinned_new_tab) {
    return nullptr;
  }
  LinkPeek* peek = LinkPeek::OpenURL(browser, params);
  return peek ? peek->contents() : nullptr;
}

bool MaybeAddContentsToPeek(BrowserWindowInterface* browser,
                            content::WebContents* source,
                            std::unique_ptr<content::WebContents>& new_contents,
                            const GURL& target_url,
                            WindowOpenDisposition disposition,
                            bool user_gesture) {
  if (!new_contents || !user_gesture || !XenonWindowOf(browser) ||
      !IsTabOf(browser, source)) {
    return false;
  }
  // window.open() with features (a popup: sign-in flows) stays a popup.
  const bool shift_click = disposition == WindowOpenDisposition::NEW_WINDOW;
  const bool pinned_new_tab =
      disposition == WindowOpenDisposition::NEW_FOREGROUND_TAB &&
      LinkPeek::IsPinnedOrFavorite(source);
  if (!shift_click && !pinned_new_tab) {
    return false;
  }
  return LinkPeek::Adopt(browser, std::move(new_contents), target_url) != nullptr;
}

// Chromium's profile pages are never shown (Spaces are the profiles; their
// name, icon and colour are Xenon's): the profile picker and the profile
// customization flow, and the settings People / Manage profile routes when
// they are loaded directly (the settings page itself no longer offers them).
class ProfilePagesThrottle : public content::NavigationThrottle {
 public:
  explicit ProfilePagesThrottle(content::NavigationThrottleRegistry& registry)
      : content::NavigationThrottle(registry) {}
  ~ProfilePagesThrottle() override = default;

  ThrottleCheckResult WillStartRequest() override { return Check(); }
  ThrottleCheckResult WillRedirectRequest() override { return Check(); }

  const char* GetNameForLogging() override { return "XenonProfilePagesThrottle"; }

 private:
  ThrottleCheckResult Check() {
    const GURL& url = navigation_handle()->GetURL();
    if (!url.SchemeIs(content::kChromeUIScheme)) {
      return PROCEED;
    }
    const std::string_view host = url.host();
    if (host == chrome::kChromeUIProfilePickerHost ||
        host == chrome::kChromeUIProfileCustomizationHost) {
      return CANCEL_AND_IGNORE;
    }
    if (host == chrome::kChromeUISettingsHost) {
      const std::string_view path = url.path();
      if (path == "/people" || path.starts_with("/people/") ||
          path == "/manageProfile" || path.starts_with("/manageProfile/")) {
        return CANCEL_AND_IGNORE;
      }
    }
    return PROCEED;
  }
};

void MaybeAddPeekNavigationThrottle(content::NavigationThrottleRegistry& registry) {
  if (!IsEnabled() || !registry.GetNavigationHandle().IsInPrimaryMainFrame()) {
    return;
  }
  registry.AddThrottle(std::make_unique<ProfilePagesThrottle>(registry));
  registry.AddThrottle(std::make_unique<PeekNavigationThrottle>(registry));
}

}  // namespace xenon
