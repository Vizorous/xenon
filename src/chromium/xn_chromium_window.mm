// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"

#include <objc/message.h>

#include <cmath>
#include <map>

#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/exclusive_access/exclusive_access_manager.h"
#include "chrome/browser/ui/exclusive_access/fullscreen_controller.h"
#include "chrome/browser/ui/fullscreen_util_mac.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest.h"
#include "chrome/app/chrome_command_ids.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#include "ui/views/view.h"

namespace xenon {

namespace {

std::map<BrowserWindowInterface*, XenonWindow*>& Registry() {
  static base::NoDestructor<std::map<BrowserWindowInterface*, XenonWindow*>>
      registry;
  return *registry;
}

// Startup windows of a background launch (`open -g`) must not activate the
// app: views shows a new window with -[NSApp activateIgnoringOtherApps:]
// unless the window is "activation independent". When the app is not active
// while its first windows are built, LaunchServices was asked not to bring it
// forward (a normal launch activates it by itself), so those windows keep
// independence until they are on screen, then behave normally again.
void KeepStartupWindowInBackground(NSWindow* window) {
  static NSDate* first_window = nil;
  if (!first_window) {
    first_window = [NSDate date];
  }
  const SEL setter = NSSelectorFromString(@"setActivationIndependence:");
  if (NSApp.active || -first_window.timeIntervalSinceNow > 10 ||
      ![window respondsToSelector:setter]) {
    return;
  }
  auto set = [setter](NSWindow* w, BOOL value) {
    reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(w, setter, value);
  };
  set(window, YES);
  __weak NSWindow* weak_window = window;
  __block id token = [NSNotificationCenter.defaultCenter
      addObserverForName:NSWindowDidChangeOcclusionStateNotification
                  object:window
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(NSNotification* note) {
                NSWindow* w = weak_window;
                if (w && !w.visible) {
                  return;
                }
                [NSNotificationCenter.defaultCenter removeObserver:token];
                token = nil;
                if (w) {
                  set(w, NO);
                }
              }];
}

using BrowserColorScheme = ThemeService::BrowserColorScheme;

BrowserColorScheme SchemeFor(XNAppearanceChoice choice) {
  switch (choice) {
    case XNAppearanceChoiceLight:
      return BrowserColorScheme::kLight;
    case XNAppearanceChoiceDark:
      return BrowserColorScheme::kDark;
    case XNAppearanceChoiceSystem:
    default:
      return BrowserColorScheme::kSystem;
  }
}

XNAppearanceChoice ChoiceFor(BrowserColorScheme scheme) {
  switch (scheme) {
    case BrowserColorScheme::kLight:
      return XNAppearanceChoiceLight;
    case BrowserColorScheme::kDark:
      return XNAppearanceChoiceDark;
    case BrowserColorScheme::kSystem:
    default:
      return XNAppearanceChoiceSystem;
  }
}

// Xenon's appearance (Settings window, gear menu) is Chromium's browser
// colour scheme: it is stored in the profile pref and sets the web contents'
// prefers-color-scheme and Chromium's own UI colours. Picking one applies it
// to every profile with a Xenon window.
void InstallAppearanceHandler() {
  static bool installed = false;
  if (installed) {
    return;
  }
  installed = true;
  XNSetAppearanceChangeHandler(^(XNAppearanceChoice choice) {
    for (XenonWindow* window : XenonWindow::All()) {
      Profile* profile = window->browser()->GetProfile();
      if (ThemeService* theme =
              ThemeServiceFactory::GetForProfile(profile->GetOriginalProfile())) {
        theme->SetBrowserColorScheme(SchemeFor(choice));
      }
    }
  });
}

// Launch / new window: Xenon follows the profile's saved colour scheme.
void SyncAppearanceFromProfile(Profile* profile) {
  if (ThemeService* theme =
          ThemeServiceFactory::GetForProfile(profile->GetOriginalProfile())) {
    XNApplyAppearanceFromHost(ChoiceFor(theme->GetBrowserColorScheme()));
  }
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
  KeepStartupWindowInBackground(window);
  InstallAppearanceHandler();
  SyncAppearanceFromProfile(browser->GetProfile());
  model_ = [[XNChromiumBrowserModel alloc] initWithBrowser:browser
                                             browserView:browser_view];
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
  // Page (HTML5) fullscreen shows only the page; browser fullscreen keeps
  // Xenon's peek / reveal chrome. Same test as Helium's rounded frame.
  BrowserWindowInterface* const bwi = browser;
  controller_.contentFullscreenProvider = ^BOOL {
    return fullscreen_utils::IsInContentFullscreen(bwi);
  };
  MaybeObserveFullscreen();
  [controller_ updateFullscreenState];
  MaybeStartSelfTest();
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

// static
std::vector<XenonWindow*> XenonWindow::All() {
  std::vector<XenonWindow*> all;
  for (const auto& [browser, window] : Registry()) {
    all.push_back(window);
  }
  return all;
}

gfx::Insets XenonWindow::GetContentsInsets() const {
  return controller_ ? ToInsets(controller_.webContentsInsets)
                     : DefaultContentsInsets();
}

float XenonWindow::GetContentsCornerRadius() const {
  return controller_ ? controller_.contentsCornerRadius
                     : kDefaultContentsCornerRadius;
}

void XenonWindow::MaybeObserveFullscreen() {
  if (fullscreen_observed_ || !controller_) {
    return;
  }
  // The browser's window features (and its ExclusiveAccessManager) may come
  // after the first layout; the layout calls this again until they exist.
  ExclusiveAccessManager* manager = ExclusiveAccessManager::From(browser_);
  FullscreenController* fullscreen =
      manager ? manager->fullscreen_controller() : nullptr;
  if (!fullscreen) {
    return;
  }
  fullscreen_observed_ = true;
  fullscreen_subscription_ = fullscreen->RegisterOnFullscreenStateChanged(
      base::BindRepeating(&XenonWindow::OnFullscreenStateChanged,
                          base::Unretained(this)));
}

void XenonWindow::OnFullscreenStateChanged() {
  [controller_ updateFullscreenState];
}

// static
gfx::Insets XenonWindow::DefaultContentsInsets() {
  return ToInsets(NSEdgeInsetsMake(kXNChromeInset + kXNToolbarHeight,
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
    case IDC_SELECT_TAB_0:
    case IDC_SELECT_TAB_1:
    case IDC_SELECT_TAB_2:
    case IDC_SELECT_TAB_3:
    case IDC_SELECT_TAB_4:
    case IDC_SELECT_TAB_5:
    case IDC_SELECT_TAB_6:
    case IDC_SELECT_TAB_7:
      // Cmd+1...8: sidebar order of the current space. Chromium's own
      // index would count the favorites' hidden pages in the tab strip.
      [controller selectTabWithNumber:command_id - IDC_SELECT_TAB_0 + 1];
      return true;
    case IDC_SELECT_LAST_TAB:
      [controller selectTabWithNumber:9];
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
  fullscreen_subscription_ = {};
  [controller_ detach];
  controller_ = nil;
  [model_ shutdown];
  model_ = nil;
}

}  // namespace xenon
