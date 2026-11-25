// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"

#include <objc/message.h>

#include <algorithm>
#include <cmath>
#include <map>
#include <string>

#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_anchor_hooks.h"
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
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_services.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_group.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/views/view.h"

@interface XNChromiumSettingsMenuTarget : NSObject
- (void)openChromiumSettings:(id)sender;
@end

@implementation XNChromiumSettingsMenuTarget
- (void)openChromiumSettings:(id)sender {
  // The key (else main, else any) Xenon window's browser shows chrome://settings.
  xenon::XenonWindow* chosen = nullptr;
  for (xenon::XenonWindow* xw : xenon::XenonWindow::All()) {
    NSWindow* w = xw->controller().window;
    if (!chosen || w.isKeyWindow || (w.isMainWindow && !chosen->controller().window.isKeyWindow)) {
      chosen = xw;
    }
  }
  if (chosen) {
    [chosen->model() openSettingsPage:nil];
  }
}
@end

namespace xenon {

bool InstallChromiumSettingsMenuItem() {
  static XNChromiumSettingsMenuTarget* target = [[XNChromiumSettingsMenuTarget alloc] init];
  NSMenu* app = [NSApp.mainMenu numberOfItems] > 0 ? [NSApp.mainMenu itemAtIndex:0].submenu : nil;
  if (!app) {
    return false;
  }
  if ([app itemWithTitle:@"Chromium Settings…"]) {
    return true;
  }
  NSInteger at = -1;
  for (NSInteger i = 0; i < app.numberOfItems; ++i) {
    NSMenuItem* item = [app itemAtIndex:i];
    if ([item.keyEquivalent isEqualToString:@","] ||
        [item.title isEqualToString:@"Settings…"] || [item.title isEqualToString:@"Preferences…"]) {
      at = i;
      item.title = @"Settings…";  // The native window (Cmd+, -> IDC_OPTIONS -> Xenon).
      break;
    }
  }
  NSMenuItem* chromium = [[NSMenuItem alloc] initWithTitle:@"Chromium Settings…"
                                                    action:@selector(openChromiumSettings:)
                                             keyEquivalent:@""];
  chromium.target = target;
  [app insertItem:chromium atIndex:at >= 0 ? at + 1 : MIN(app.numberOfItems, 2)];
  return true;
}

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

// Xenon's menu items in Chromium's menu bar (once): "Spaces" after the Tab
// menu, Toggle Sidebar in View, Recently Archived in History, Archive Tab in
// Tab. Items Chromium already has (Pin Tab, Copy URL, Open Location, New Tab,
// Search Tabs) are not duplicated: their commands are hooked instead.
NSMenuItem* TopLevelItemWithTag(NSMenu* bar, int tag) {
  for (NSMenuItem* item in bar.itemArray) {
    if (item.tag == tag && item.submenu) {
      return item;
    }
  }
  return nil;
}

bool HasItemWithAction(NSMenu* menu, SEL action) {
  for (NSMenuItem* item in menu.itemArray) {
    if (item.action == action) {
      return true;
    }
  }
  return false;
}

void InstallMainMenuItems() {
  NSMenu* bar = NSApp.mainMenu;
  if (!bar) {
    return;
  }
  NSMenuItem* tab = TopLevelItemWithTag(bar, IDC_TAB_MENU);
  if (!tab || HasItemWithAction(tab.submenu, @selector(archiveTab:)) ||
      [bar indexOfItemWithTitle:@"Spaces"] >= 0) {
    return;  // Already installed (or a menu without a Tab menu: PWA).
  }
  NSInteger index = [bar indexOfItem:tab];
  [bar insertItem:XNCreateSpacesMenuItem() atIndex:index + 1];

  [tab.submenu addItem:NSMenuItem.separatorItem];
  [tab.submenu addItem:XNCreateArchiveTabMenuItem()];

  if (NSMenuItem* view = TopLevelItemWithTag(bar, IDC_VIEW_MENU)) {
    // First group of the View menu, before the bookmark bar toggle.
    [view.submenu insertItem:XNCreateToggleSidebarMenuItem() atIndex:0];
    [view.submenu insertItem:NSMenuItem.separatorItem atIndex:1];
  }
  if (NSMenuItem* history = TopLevelItemWithTag(bar, IDC_HISTORY_MENU)) {
    NSMenu* menu = history.submenu;
    // Right after Forward, before Chromium's Recently Closed section (which
    // HistoryMenuBridge fills by tag).
    NSInteger forward = [menu indexOfItemWithTag:IDC_FORWARD];
    NSMenuItem* archived = XNCreateRecentlyArchivedMenuItem();
    // HistoryMenuBridge::ShouldMenuItemBeVisible() NOTREACHEDs on any tag it
    // does not know; Back / Forward are its "common" always-visible items.
    archived.tag = IDC_FORWARD;
    [menu insertItem:archived atIndex:forward >= 0 ? forward + 1 : 0];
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
                         NSWindow* window,
                         NSView* content_view)
    : browser_(browser),
      browser_view_(browser_view),
      shared_member_(content_view != nil) {
  InstallChromiumSettingsMenuItem();
  Registry()[browser] = this;
  KeepStartupWindowInBackground(window);
  InstallAppearanceHandler();
  InstallMainMenuItems();
  SyncAppearanceFromProfile(browser->GetProfile());
  model_ = [[XNChromiumBrowserModel alloc] initWithBrowser:browser
                                             browserView:browser_view];
  controller_ = [[XNBrowserWindowController alloc] initWithModel:model_
                                                attachedToWindow:window
                                                     contentView:content_view];
  views::View* view = browser_view;
  if (ChromiumServices* services = model_.services) {
    services->SetAnchorRectProvider(base::BindRepeating(
        &XenonWindow::AnchorScreenRect, base::Unretained(this)));
  }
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
  // Spaces are profiles: this window is one Space of a Xenon window group.
  [XNSpaceGroup attachWindow:this];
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

gfx::Rect XenonWindow::AnchorScreenRect(BubbleAnchorKind kind,
                                        const std::string& action_id) const {
  XNBrowserWindowController* controller = controller_;
  if (!controller) {
    return gfx::Rect();
  }
  NSRect rect;
  if (!action_id.empty()) {
    rect = [controller extensionButtonScreenRectForIdentifier:
                           base::SysUTF8ToNSString(action_id)];
  } else if (kind == BubbleAnchorKind::kAppMenu) {
    rect = controller.trailingToolbarScreenRect;
  } else {
    rect = controller.lockScreenRect;
  }
  return gfx::ScreenRectFromNSRect(rect);
}

views::View* BubbleAnchorView(BrowserWindowInterface* browser,
                              BubbleAnchorKind kind) {
  XenonWindow* window = XenonWindow::FromBrowser(browser);
  ChromiumServices* services = window ? window->model().services : nullptr;
  return services ? services->BubbleAnchorViewFor(kind) : nullptr;
}

bool GetSharedHostNativeWindow(const BrowserWindowInterface* browser,
                               gfx::NativeWindow* window) {
  // Spike finding: Chromium maps Browser -> BrowserView through the native
  // window (BrowserView::GetBrowserViewForBrowser() =
  // GetBrowserViewForNativeWindow(GetNativeWindow()), ~1370 call sites), so
  // reporting the host makes every lookup for a member return the HOST's
  // BrowserView (first crash: DataProtectionUIController registered twice
  // during Browser construction). Off unless
  // --xenon-shared-host-native-window is passed (to reproduce that).
  static const bool enabled = base::CommandLine::ForCurrentProcess()->HasSwitch(
      "xenon-shared-host-native-window");
  if (!enabled) {
    return false;
  }
  XenonWindow* xw =
      XenonWindow::FromBrowser(const_cast<BrowserWindowInterface*>(browser));
  if (!xw || !xw->shared_member() || !xw->browser_view()) {
    return false;
  }
  views::Widget* widget = xw->browser_view()->GetWidget();
  NSWindow* own = widget ? widget->GetNativeWindow().GetNativeNSWindow() : nil;
  NSWindow* host = SharedWindowHostOf(own);
  if (!host) {
    return false;
  }
  *window = gfx::NativeWindow(host);
  return true;
}

views::View* ExtensionPopupAnchorView(BrowserWindowInterface* browser,
                                      const std::string& action_id) {
  XenonWindow* window = XenonWindow::FromBrowser(browser);
  ChromiumServices* services = window ? window->model().services : nullptr;
  return services ? services->ExtensionPopupAnchorViewFor(action_id) : nullptr;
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
    case IDC_CYCLE_TO_NEXT_TAB:  // Ctrl+Tab, Tab > Select Next Tab
      [controller selectNextTab:nil];
      return true;
    case IDC_SELECT_PREVIOUS_TAB:
    case IDC_CYCLE_TO_PREV_TAB:  // Ctrl+Shift+Tab
      [controller selectPreviousTab:nil];
      return true;
    case IDC_MOVE_TAB_NEXT:  // Ctrl+Shift+PgDn: within the sidebar section
      [controller moveActiveTabBy:1];
      return true;
    case IDC_MOVE_TAB_PREVIOUS:
      [controller moveActiveTabBy:-1];
      return true;
    case IDC_NEW_TAB_TO_RIGHT:
      [controller newTab:nil];
      return true;
    case IDC_BOOKMARK_THIS_TAB:  // Cmd+D: the star (no bubble anchored to
                                 // the hidden toolbar)
      [controller bookmarkPage:nil];
      return true;
    case IDC_WINDOW_PIN_TAB:  // Pins in the sidebar, not the hidden strip
      [controller togglePinTab:nil];
      return true;
    case IDC_TAB_SEARCH:  // Cmd+Shift+A: the command bar lists open tabs
      [controller searchTabs:nil];
      return true;
    case IDC_WINDOW_CLOSE_OTHER_TABS:
      [controller closeOtherTabsInSpace];
      return true;
    case IDC_WINDOW_CLOSE_TABS_TO_RIGHT:
      [controller closeTabsToTheRightOfActive];
      return true;
    case IDC_OPTIONS:  // Cmd+,: Xenon's native Settings window
      [controller showSettings:nil];
      return true;
    case IDC_SHOW_DOWNLOADS:  // Cmd+Opt+L: Xenon's downloads popover
      [controller.toolbar showDownloads:nil];
      return true;
    case IDC_WINDOW_GROUP_TAB:
    case IDC_ADD_NEW_TAB_TO_GROUP:
    case IDC_CREATE_NEW_TAB_GROUP:
    case IDC_CLOSE_TAB_GROUP:
    case IDC_FOCUS_NEXT_TAB_GROUP:
    case IDC_FOCUS_PREV_TAB_GROUP:
    case IDC_TOGGLE_ZEN_MODE_TOP_CHROME_PIN:
    case IDC_SHOW_AVATAR_MENU:
      // Tab groups / zen mode / the avatar bubble live in the hidden Chromium
      // chrome: nothing to show.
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

void XenonWindow::OnWidgetVisibilityChanged(views::Widget* widget,
                                            bool visible) {
  [XNSpaceGroup window:this visibilityChanged:visible];
}

void XenonWindow::Detach() {
  if (model_) {
    [XNSpaceGroup detachWindow:this];
  }
  fullscreen_subscription_ = {};
  [controller_ detach];
  controller_ = nil;
  [model_ shutdown];
  model_ = nil;
}

}  // namespace xenon
