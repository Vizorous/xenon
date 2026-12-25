// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#include "chrome/browser/ui/cocoa/xenon/chromium/xn_browser_view_layout.h"

#include <algorithm>
#include <utility>

#include "base/feature_list.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_hooks.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/views/frame/contents_container_outline.h"
#include "chrome/browser/ui/views/frame/layout/browser_view_layout.h"
#include "chrome/browser/ui/views/frame/layout/browser_view_layout_delegate.h"
#include "chrome/browser/ui/views/frame/multi_contents_view.h"
#include "chrome/browser/ui/views/frame/vertical_tab_strip_background_blur_backdrop.h"
#include "chrome/browser/ui/views/frame/vertical_tab_strip_region_view.h"
#include "chrome/browser/ui/views/infobars/infobar_container_view.h"
#include "chrome/browser/ui/views/side_panel/side_panel.h"
#include "chrome/browser/ui/views/side_panel/side_panel_animation_content_view.h"
#include "chrome/browser/ui/views/tabs/organizer/organizer_tray_view.h"
#include "ui/gfx/geometry/rounded_corners_f.h"
#include "ui/gfx/native_ui_types.h"
#include "ui/views/view.h"
#include "ui/views/widget/widget.h"

namespace xenon {

namespace {

// Contents never shrink below this, whatever the window size.
constexpr int kMinContentsSize = 1;

// Mirrors ContentsContainerView's split view padding (not exported).
constexpr int kSplitViewContentPadding = 2;

// How far MultiContentsView insets the page from its own bounds in split
// view (margin + outline ring). Xenon's hole already frames the page, so the
// MultiContentsView is outset by this much and the ring falls outside the
// hole, under the backdrop. Helium's single-page rounded frame is off under
// Xenon (xenon::OwnsContentsFrame()), so a single page needs no outset.
gfx::Insets ContentsFrameInsets(const views::View* view) {
  const auto* mcv = views::AsViewClass<MultiContentsView>(view);
  if (!mcv || !mcv->IsInSplitView()) {
    return gfx::Insets();
  }
  constexpr int kInset = MultiContentsView::kSplitViewContentInset;
  constexpr int kOutline = ContentsContainerOutline::kThickness;
  constexpr int kBorder = kSplitViewContentPadding + kOutline;
  return gfx::Insets::TLBR(kBorder, kInset + kBorder, kInset + kBorder,
                           kInset + kBorder);
}

}  // namespace

std::unique_ptr<BrowserViewLayout> MaybeCreateBrowserViewLayout(
    std::unique_ptr<BrowserViewLayoutDelegate>& delegate,
    BrowserWindowInterface* browser,
    BrowserViewLayoutViews& views) {
  if (!browser ||
      browser->GetType() != BrowserWindowInterface::Type::TYPE_NORMAL ||
      !IsEnabled()) {
    return nullptr;
  }
  // The profile's Xenon state starts loading before the window's first tab.
  PrepareProfileState(browser->GetProfile());
  return std::make_unique<XenonBrowserViewLayout>(std::move(delegate),
                                                  std::move(views), browser);
}

bool OwnsContentsFrame() {
  MaybeStartSelfTestWithoutXenonWindow();  // `--xenon-selftest=app` only.
  return IsEnabled();
}

bool HandleBrowserCommand(BrowserWindowInterface* browser, int command_id) {
  // One window, a Browser per Space: a command that reaches a hidden Space's
  // Browser is meant for the shown one; Close Window closes every Space.
  if (BrowserWindowInterface* shown = [XNWindowHost shownBrowserFor:browser]) {
    chrome::ExecuteCommand(shown, command_id);
    return true;
  }
  if (command_id == IDC_CLOSE_WINDOW) {
    if (XNWindowHost* host = [XNWindowHost hostOfBrowser:browser]) {
      [host closeWindow];
      return true;
    }
  }
  XenonWindow* window = XenonWindow::FromBrowser(browser);
  if (window) {
    return window->HandleCommand(command_id);
  }
  // Settings from a window without Xenon chrome (DevTools, a popup): Xenon's
  // native Settings window too, never chrome://settings.
  if (command_id == IDC_OPTIONS) {
    return ShowNativeSettings(browser->GetProfile());
  }
  return false;
}

XenonBrowserViewLayout::XenonBrowserViewLayout(
    std::unique_ptr<BrowserViewLayoutDelegate> delegate,
    BrowserViewLayoutViews views,
    BrowserWindowInterface* browser)
    : BrowserViewLayoutImpl(std::move(delegate), std::move(views)),
      browser_(browser) {}

XenonBrowserViewLayout::~XenonBrowserViewLayout() = default;

gfx::Size XenonBrowserViewLayout::GetMinimumSize(
    const views::View* host) const {
  // Room for the docked sidebar plus a usable page (Xenon's window minimum).
  return gfx::Size(820, 560);
}

void XenonBrowserViewLayout::DoPreLayoutComputations(
    const BrowserLayoutParams& params) {
  if (!window_) {
    AttachXenonWindow();
  }
  if (window_) {
    window_->MaybeObserveFullscreen();
  }
  // The page's own corners (Helium's rounded frame is off, see
  // xenon::OwnsContentsFrame()): square top, flush under the toolbar strip;
  // bottom at the hole's radius. Same shape as the backdrop hole.
  if (auto* mcv = views::AsViewClass<MultiContentsView>(
          views().multi_contents_view)) {
    const float r = window_ ? window_->GetContentsCornerRadius()
                            : XenonWindow::kDefaultContentsCornerRadius;
    const gfx::RoundedCornersF radii(0, 0, r, r);
    if (mcv->GetBackgroundRadii() != radii) {
      mcv->SetBackgroundRadii(radii);
    }
  }
}

void XenonBrowserViewLayout::AttachXenonWindow() {
  views::View* const browser_view = views().browser_view;
  views::Widget* const widget = browser_view ? browser_view->GetWidget() : nullptr;
  if (!widget) {
    return;
  }
  NSWindow* ns_window = widget->GetNativeWindow().GetNativeNSWindow();
  if (!ns_window || !ns_window.contentView) {
    return;
  }
  // Spaces share one native window: a Space's Browser moves into its Xenon
  // window host's window (a new host for a Browser Chromium made by itself).
  if (NSWindow* host = [XNWindowHost hostWindowForNewBrowser:browser_
                                                   ownWindow:ns_window]) {
    if (SharedWindowAdopt(widget, host)) {
      window_ = std::make_unique<XenonWindow>(browser_, browser_view, host,
                                              /*shared_member=*/true);
      return;
    }
  }
  window_ = std::make_unique<XenonWindow>(browser_, browser_view, ns_window);
}

gfx::Rect XenonBrowserViewLayout::GetContentsBounds() const {
  views::View* const browser_view = views().browser_view;
  const gfx::Insets insets =
      window_ ? window_->GetContentsInsets() : XenonWindow::DefaultContentsInsets();
  // Xenon measures from the window's content edges (= the widget's root
  // view on Mac, with a full-size content view); convert to BrowserView.
  const views::Widget* widget = browser_view->GetWidget();
  const views::View* root = widget ? widget->GetRootView() : browser_view;
  gfx::Rect rect = root->GetLocalBounds();
  rect.Inset(insets);
  rect = views::View::ConvertRectToTarget(root, browser_view, rect);
  rect.set_width(std::max(rect.width(), kMinContentsSize));
  rect.set_height(std::max(rect.height(), kMinContentsSize));
  return rect;
}

XenonBrowserViewLayout::ProposedLayout
XenonBrowserViewLayout::CalculateProposedLayout(
    const BrowserLayoutParams& params) const {
  ProposedLayout layout;
  views::View* const browser_view = views().browser_view;

  // The window scrim (modal dialogs) still covers everything.
  if (IsParentedTo(views().window_scrim, browser_view)) {
    layout.AddChild(views().window_scrim, params.visual_client_area);
  }

  // No Chromium chrome: the top container (tab strip, toolbar, omnibox,
  // bookmarks bar) is hidden, so nothing in it can be seen or focused.
  gfx::Rect contents = GetContentsBounds();
  if (IsParentedTo(views().top_container, browser_view)) {
    ProposedLayout& top_container = layout.AddChild(
        views().top_container, gfx::Rect(), /*visibility_=*/false);
    // Native sheets and constrained dialogs hang from the "toolbar" bottom
    // (BrowserViewLayoutImpl::GetDialogTop(), also BrowserNativeWidgetMac::
    // SheetOffsetY()). Chromium's toolbar is hidden, so give it Xenon's strip
    // as its (invisible) bounds: dialogs open below the strip, not over the
    // sidebar's top and Xenon's toolbar.
    if (views().toolbar && views().toolbar->parent() == views().top_container) {
      top_container.AddChild(
          views().toolbar,
          gfx::Rect(contents.x(), 0, contents.width(), std::max(contents.y(), 0)),
          /*visibility_=*/false);
    }
  }

  // Infobars sit along the bottom of the web contents rect.
  if (IsParentedTo(views().infobar_container, browser_view)) {
    const bool visible = delegate().IsInfobarVisible();
    gfx::Rect infobar_bounds;
    if (visible) {
      const int height = std::min(
          views().infobar_container->GetPreferredSize().height(),
          std::max(0, contents.height() - kMinContentsSize));
      infobar_bounds = gfx::Rect(contents.x(), contents.bottom() - height,
                                 contents.width(), height);
      contents.set_height(contents.height() - height);
    }
    layout.AddChild(views().infobar_container, infobar_bounds, visible);
  }

  // Page, split view and docked DevTools: Xenon's web contents rect.
  if (IsParentedTo(views().multi_contents_view, browser_view)) {
    gfx::Insets frame = ContentsFrameInsets(views().multi_contents_view);
    if (contents.bottom() != GetContentsBounds().bottom()) {
      frame.set_bottom(0);  // Infobars below: never overlap them.
    }
    gfx::Rect bounds = contents;
    bounds.Inset(-frame);
    layout.AddChild(views().multi_contents_view, bounds, /*visibility_=*/true);
  }

  // Everything else Chromium / Helium would show around the contents.
  views::View* const hidden[] = {
      views().side_panel_content_transition_scrim,
      views().main_background_region,
      views().main_shadow_overlay,
      views().vertical_tab_strip_region_view,
      views().vertical_tab_strip_background_blur_backdrop,
      views().organizer_tray,
      views().side_panel,
      views().side_panel_animation_content,
      views().toolbar,
      views().top_container_separator,
  };
  for (views::View* view : hidden) {
    if (IsParentedTo(view, browser_view)) {
      layout.HideViewIfNotPresent(view);
    }
  }
  return layout;
}

gfx::Rect XenonBrowserViewLayout::CalculateTopContainerLayout(
    ProposedLayout& layout,
    BrowserLayoutParams params,
    bool needs_exclusion) const {
  // Only reached when the top container lives outside the BrowserView
  // (immersive fullscreen overlay): keep it empty there too.
  return gfx::Rect(params.visual_client_area.origin(), gfx::Size());
}

}  // namespace xenon
