// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"

#include <cmath>
#include <map>

#include "base/no_destructor.h"
#include "chrome/app/chrome_command_ids.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#include "ui/views/view.h"

namespace xenon {

namespace {

std::map<BrowserWindowInterface*, XenonWindow*>& Registry() {
  static base::NoDestructor<std::map<BrowserWindowInterface*, XenonWindow*>>
      registry;
  return *registry;
}

gfx::Insets ToInsets(NSEdgeInsets insets) {
  return gfx::Insets::TLBR(std::lround(insets.top), std::lround(insets.left),
                           std::lround(insets.bottom),
                           std::lround(insets.right));
}

}  // namespace

XenonWindow::XenonWindow(BrowserWindowInterface* browser,
                         views::View* browser_view,
                         NSWindow* window)
    : browser_(browser), browser_view_(browser_view) {
  Registry()[browser] = this;
  model_ = [[XNChromiumBrowserModel alloc] initWithBrowser:browser];
  controller_ = [[XNBrowserWindowController alloc] initWithModel:model_
                                                attachedToWindow:window];
  views::View* view = browser_view;
  controller_.onWebContentsInsetsChanged = ^{
    // Relayout puts the contents into the new Xenon web rect.
    view->InvalidateLayout();
  };
  if (views::Widget* widget = browser_view->GetWidget()) {
    widget_observation_.Observe(widget);
  }
}

XenonWindow::~XenonWindow() {
  Detach();
  auto it = Registry().find(browser_);
  if (it != Registry().end() && it->second == this) {
    Registry().erase(it);
  }
}

// static
XenonWindow* XenonWindow::FromBrowser(BrowserWindowInterface* browser) {
  auto it = Registry().find(browser);
  return it == Registry().end() ? nullptr : it->second;
}

gfx::Insets XenonWindow::GetContentsInsets() const {
  return controller_ ? ToInsets(controller_.webContentsInsets)
                     : DefaultContentsInsets();
}

// static
gfx::Insets XenonWindow::DefaultContentsInsets() {
  return ToInsets(NSEdgeInsetsMake(kXNChromeInset,
                                   kXNChromeInset * 2 + kXNSidebarWidth,
                                   kXNChromeInset, kXNChromeInset));
}

bool XenonWindow::HandleCommand(int command_id) {
  XNBrowserWindowController* controller = controller_;
  if (!controller) {
    return false;
  }
  switch (command_id) {
    case IDC_NEW_TAB:
      // Nothing is created until Enter in the command bar.
      [controller newTab:nil];
      return true;
    case IDC_FOCUS_LOCATION:
    case IDC_FOCUS_SEARCH:
      [controller focusLocation:nil];
      return true;
    case IDC_CLOSE_TAB:
      // Dismisses the command bar first; picks the next tab in the space.
      [controller closeTab:nil];
      return true;
    case IDC_SELECT_NEXT_TAB:
      [controller selectNextTab:nil];
      return true;
    case IDC_SELECT_PREVIOUS_TAB:
      [controller selectPreviousTab:nil];
      return true;
    default:
      return false;
  }
}

void XenonWindow::OnWidgetDestroying(views::Widget* widget) {
  widget_observation_.Reset();
  Detach();
}

void XenonWindow::Detach() {
  [controller_ detach];
  controller_ = nil;
  [model_ shutdown];
  model_ = nil;
}

}  // namespace xenon
