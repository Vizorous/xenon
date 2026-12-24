// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"

#import "xn_import.h"

#include <objc/message.h>

#include <algorithm>
#include <cmath>
#include <map>
#include <string>

#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/no_destructor.h"
#include "base/path_service.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/prefs/session_startup_pref.h"
#include "chrome/common/chrome_paths.h"
#include "chrome/common/pref_names.h"
#include "chrome/browser/profiles/profile.h"
#include "components/prefs/pref_service.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_anchor_hooks.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_feature.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_pathfinder.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_link_peek.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/browser/ui/exclusive_access/exclusive_access_manager.h"
#include "chrome/browser/ui/exclusive_access/fullscreen_controller.h"
#include "chrome/browser/ui/fullscreen_util_mac.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest.h"
#include "chrome/app/chrome_command_ids.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_find_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_services.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/views/view.h"

namespace xenon {
namespace {

// The Xenon window Settings (and "Chromium Settings…") act for: the key
// window's, else the main window's, else the frontmost one's in window order
// (a host window stands for its shown Space). Normal windows beat private
// ones. Nothing on screen (all minimised, app hidden): any shown member, else
// any Xenon window. Nullptr when there is none.
XenonWindow* FrontmostXenonWindow(bool prefer_normal = true) {
  const std::vector<XenonWindow*> all = XenonWindow::All();
  if (all.empty()) {
    return nullptr;
  }
  auto window_for = [&all](NSWindow* w) -> XenonWindow* {
    if ([w isKindOfClass:XNHostWindow.class]) {
      return ((XNHostWindow*)w).owner.shownWindow;
    }
    for (XenonWindow* xw : all) {
      if (!xw->shared_member() && xw->controller().window == w) {
        return xw;
      }
    }
    return nullptr;
  };
  NSMutableArray<NSWindow*>* order = [NSMutableArray array];
  if (NSApp.keyWindow) {
    [order addObject:NSApp.keyWindow];
  }
  if (NSApp.mainWindow) {
    [order addObject:NSApp.mainWindow];
  }
  [order addObjectsFromArray:NSApp.orderedWindows];
  XenonWindow* private_window = nullptr;
  for (NSWindow* w in order) {
    XenonWindow* xw = window_for(w);
    if (!xw) {
      continue;
    }
    if (!prefer_normal || !xw->model().privateWindow) {
      return xw;
    }
    private_window = private_window ? private_window : xw;
  }
  if (private_window) {
    return private_window;
  }
  for (XNWindowHost* host in XNWindowHost.allHosts) {
    if (host.shownWindow) {
      return host.shownWindow;
    }
  }
  return all.front();
}

// Xenon's native Settings window for |xw|'s model: one instance; brought
// front when it is already open for that model (its pane kept), else built for
// the model and, when it was closed, centred on the key window (its screen),
// else on |xw|'s window. Never activates the app.
void ShowSettingsWindowFor(XenonWindow* xw) {
  EnsurePathfinder();
  EnsureShortcuts();
  XNSettingsWindowController* settings = [XNSettingsWindowController sharedController];
  NSWindow* reference = NSApp.keyWindow;
  if (!reference || reference == settings.window || !reference.visible) {
    reference = xw->controller().window;
  }
  if (settings.window.visible && settings.model == (id)xw->model()) {
    [settings.window orderFront:nil];
    [settings.window makeKeyWindow];
    return;
  }
  [settings showForModel:xw->model()
                 section:XNSettingsSectionLastUsed
        relativeToWindow:reference];
}

// A window was opened for Settings (none existed): shows Settings once its
// Xenon window is attached (polls for up to 10 s).
bool g_settings_waiting_for_window = false;

void ShowSettingsWhenAttached(int tries_left) {
  if (XenonWindow* xw = FrontmostXenonWindow()) {
    g_settings_waiting_for_window = false;
    ShowSettingsWindowFor(xw);
    return;
  }
  if (tries_left <= 0) {
    g_settings_waiting_for_window = false;
    return;
  }
  base::SequencedTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, base::BindOnce(&ShowSettingsWhenAttached, tries_left - 1),
      base::Milliseconds(50));
}

}  // namespace

bool ShowNativeSettings(Profile* profile) {
  if (!IsEnabled()) {
    return false;
  }
  if (XenonWindow* xw = FrontmostXenonWindow()) {
    ShowSettingsWindowFor(xw);
    return true;
  }
  if (!profile) {
    return false;
  }
  if (!g_settings_waiting_for_window) {
    // Chromium opens a window for chrome://settings too; Xenon's Settings
    // edit a window's model, so one is opened first.
    g_settings_waiting_for_window = true;
    chrome::NewEmptyWindow(profile);
    ShowSettingsWhenAttached(200);
  }
  return true;
}

}  // namespace xenon

@interface XNChromiumSettingsMenuTarget : NSObject <NSMenuItemValidation>
- (void)importBrowser:(id)sender;
- (void)openChromiumSettings:(id)sender;
@end

@implementation XNChromiumSettingsMenuTarget
- (NSWindow*)importWindow {
  auto* chosen = xenon::FrontmostXenonWindow(/*prefer_normal=*/false);
  if (!chosen || chosen->model().privateWindow) return nil;
  NSWindow* window = chosen->controller().window;
  return window.visible && !window.attachedSheet ? window : nil;
}

- (BOOL)validateMenuItem:(NSMenuItem*)item {
  return item.action != @selector(importBrowser:) || [self importWindow] != nil;
}

- (void)importBrowser:(id)sender {
  if (NSWindow* window = [self importWindow]) XNShowBrowserImport(window, nil, ^{});
}

- (void)openChromiumSettings:(id)sender {
  // The frontmost Xenon window's browser shows chrome://settings.
  if (xenon::XenonWindow* chosen = xenon::FrontmostXenonWindow()) {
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
  // Reuse the stock Import Bookmarks and Settings item in the application
  // menu. Keep its tag so rebuilding a window cannot duplicate the command.
  if (NSMenuItem* item = [app itemWithTag:IDC_IMPORT_SETTINGS]) {
    item.title = @"Import from Another Browser…";
    item.target = target;
    item.action = @selector(importBrowser:);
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
    if (g_browser_process && g_browser_process->local_state()) {
      g_browser_process->local_state()->SetInteger(
          xenon::xprefs::kAppearanceChoice, static_cast<int>(choice));
    }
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
    // The browser-wide choice wins over a profile that never saw it (a new
    // Space): the profile adopts it instead of resetting Xenon to System.
    PrefService* local = g_browser_process ? g_browser_process->local_state() : nullptr;
    const int chosen = local ? local->GetInteger(xenon::xprefs::kAppearanceChoice) : -1;
    if (chosen >= 0) {
      const BrowserColorScheme want = SchemeFor(static_cast<XNAppearanceChoice>(chosen));
      if (theme->GetBrowserColorScheme() != want) {
        theme->SetBrowserColorScheme(want);
      }
    }
    XNApplyAppearanceFromHost(ChoiceFor(theme->GetBrowserColorScheme()));
  }
}

// "On startup" is browser-wide too (local state): a profile that gets its first
// Xenon window after the choice was made adopts it.
void ApplyStartupChoiceToProfile(Profile* profile) {
  PrefService* local = g_browser_process ? g_browser_process->local_state() : nullptr;
  profile = profile ? profile->GetOriginalProfile() : nullptr;
  const int chosen = local ? local->GetInteger(xenon::xprefs::kStartupChoice) : -1;
  if (chosen < 0 || !profile || profile->IsSystemProfile() || profile->IsGuestSession() ||
      SessionStartupPref::TypeIsManaged(profile->GetPrefs())) {
    return;
  }
  const SessionStartupPref::Type want =
      chosen == 1 ? SessionStartupPref::LAST : SessionStartupPref::DEFAULT;
  if (SessionStartupPref::GetStartupPref(profile).type != want) {
    SessionStartupPref::SetStartupPref(profile, SessionStartupPref(want));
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

// The window shell state's file (xn_shell_state.h) in the user data dir. The
// first time, the Local State sidebar settings it replaces move into it.
void InstallShellStateFile() {
  base::FilePath dir;
  if (XNShellState.fileURL || !base::PathService::Get(chrome::DIR_USER_DATA, &dir)) {
    return;
  }
  NSString* path = base::SysUTF8ToNSString(dir.Append("Xenon Shell State").value());
  const BOOL existed = [NSFileManager.defaultManager fileExistsAtPath:path];
  XNShellState.fileURL = [NSURL fileURLWithPath:path];
  PrefService* local = g_browser_process->local_state();
  if (existed || !local) {
    return;
  }
  if (local->GetUserPrefValue(xenon::xprefs::kSidebarVisible)) {
    XNShellState.defaultSidebarVisible = local->GetBoolean(xenon::xprefs::kSidebarVisible);
    local->ClearPref(xenon::xprefs::kSidebarVisible);
  }
  if (local->GetUserPrefValue(xenon::xprefs::kSidebarPeek)) {
    XNShellState.defaultPeekEnabled = local->GetBoolean(xenon::xprefs::kSidebarPeek);
    local->ClearPref(xenon::xprefs::kSidebarPeek);
  }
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
  if (NSMenuItem* help = TopLevelItemWithTag(bar, IDC_HELP_MENU)) {
    // Help > Take the Tour, What's Different from Arc (nil-targeted takeTour:).
    [help.submenu addItem:NSMenuItem.separatorItem];
    for (NSMenuItem* item in XNCreateTourMenuItems()) {
      [help.submenu addItem:item];
    }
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
                         bool shared_member)
    : browser_(browser),
      browser_view_(browser_view),
      shared_member_(shared_member) {
  InstallChromiumSettingsMenuItem();
  Registry()[browser] = this;
  KeepStartupWindowInBackground(window);
  InstallAppearanceHandler();
  InstallShellStateFile();
  // Before Xenon's menu items exist: they are built with the user's shortcuts.
  EnsureShortcuts();
  InstallMainMenuItems();
  if (NSApp.mainMenu) {
    XNShortcutApplyToMenu(NSApp.mainMenu);
  }
  SyncAppearanceFromProfile(browser->GetProfile());
  ApplyStartupChoiceToProfile(browser->GetProfile());
  model_ = [[XNChromiumBrowserModel alloc] initWithBrowser:browser
                                             browserView:browser_view];
  if (!shared_member) {
    controller_ = [[XNBrowserWindowController alloc] initWithModel:model_
                                                        shellState:[[XNShellState alloc] init]
                                                  attachedToWindow:window
                                                            shared:NO];
    views::View* view = browser_view;
    controller_.onWebContentsInsetsChanged = ^{
      // Relayout puts the contents into the new Xenon web rect.
      view->InvalidateLayout();
    };
    // Page (HTML5) fullscreen shows only the page; browser fullscreen keeps
    // Xenon's peek / reveal chrome. Same test as Helium's rounded frame.
    BrowserWindowInterface* const bwi = browser;
    controller_.contentFullscreenProvider = ^BOOL {
      return fullscreen_utils::IsInContentFullscreen(bwi);
    };
  }
  if (ChromiumServices* services = model_.services) {
    services->SetAnchorRectProvider(base::BindRepeating(
        &XenonWindow::AnchorScreenRect, base::Unretained(this)));
  }
  if (views::Widget* widget = browser_view->GetWidget()) {
    widget_observation_.Observe(widget);
  }
  MaybeObserveFullscreen();
  // A Space's Browser joins its host, whose shell shows it when it is shown.
  [XNWindowHost attachWindow:this];
  [controller() updateFullscreenState];
  MaybeStartSelfTest();
}

XenonWindow::~XenonWindow() {
  // Settings edits this window's model: retarget it to a live one (or close).
  if (XNSettingsWindowController* settings = XNSettingsWindowController.existingSharedController) {
    XenonWindow* other = nullptr;
    for (XenonWindow* xw : All()) {
      if (xw != this && xw->model() && !xw->model().privateWindow) {
        other = xw;
        break;
      }
    }
    [settings modelWillGo:model_ replacement:other ? other->model() : nil];
  }
  Detach();
  auto it = Registry().find(browser_);
  if (it != Registry().end() && it->second == this) {
    Registry().erase(it);
  }
}

XNBrowserWindowController* XenonWindow::controller() const {
  return controller_ ?: [XNWindowHost hostOfBrowser:browser_].shell;
}

bool XenonWindow::ShellShowsThis() const {
  return model_ && controller().model == model_;
}

void XenonWindow::ShellBound() {
  if (find_bar_) {
    find_bar_->ShellBound();
  }
  // This Space's peek comes back over its page.
  if (LinkPeek* peek = LinkPeek::ForBrowser(browser_)) {
    peek->ShellBound();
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
  XNBrowserWindowController* controller = this->controller();
  return controller ? ToInsets(controller.webContentsInsets) : DefaultContentsInsets();
}

float XenonWindow::GetContentsCornerRadius() const {
  XNBrowserWindowController* controller = this->controller();
  return controller ? controller.contentsCornerRadius : kDefaultContentsCornerRadius;
}

void XenonWindow::MaybeObserveFullscreen() {
  if (fullscreen_observed_ || !model_) {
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
  [controller() updateFullscreenState];
}

// static
gfx::Insets XenonWindow::DefaultContentsInsets() {
  return ToInsets(NSEdgeInsetsMake(kXNChromeInset + kXNToolbarHeight,
                                   kXNChromeInset * 2 + XNShellState.sidebarWidth,
                                   kXNChromeInset, kXNChromeInset));
}

gfx::Rect XenonWindow::AnchorScreenRect(BubbleAnchorKind kind,
                                        const std::string& action_id) const {
  XNBrowserWindowController* controller = this->controller();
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

views::View* ExtensionPopupAnchorView(BrowserWindowInterface* browser,
                                      const std::string& action_id) {
  XenonWindow* window = XenonWindow::FromBrowser(browser);
  ChromiumServices* services = window ? window->model().services : nullptr;
  return services ? services->ExtensionPopupAnchorViewFor(action_id) : nullptr;
}

bool MaybeShowFinishedDownloads(BrowserWindowInterface* browser) {
  XenonWindow* window = XenonWindow::FromBrowser(browser);
  XNBrowserWindowController* controller = window ? window->controller() : nil;
  ChromiumServices* services = window ? window->model().services : nullptr;
  if (!controller || !services || services->HasDownloadWarning()) {
    return false;
  }
  // Chromium's own "show downloads when they're done" setting.
  if (browser->GetProfile()->GetPrefs()->GetBoolean(
          prefs::kDownloadBubblePartialViewEnabled)) {
    [controller.toolbar showDownloadsAfterCompletion];
  }
  return true;
}

bool XenonWindow::HandleCommand(int command_id) {
  XNBrowserWindowController* controller = this->controller();
  if (!controller) {
    return false;
  }
  // An open peek takes Cmd+W, back / forward / reload, find and copy URL.
  if (LinkPeek* peek = LinkPeek::ForBrowser(browser_)) {
    if (peek->HandleCommand(command_id)) {
      return true;
    }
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
    case IDC_CYCLE_TO_NEXT_TAB:  // Tab > Next Tab (⌃⇥ is the recent-tab switcher)
      [controller selectNextTab:nil];
      return true;
    case IDC_SELECT_PREVIOUS_TAB:
    case IDC_CYCLE_TO_PREV_TAB:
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
    case IDC_OPTIONS:  // Xenon's native Settings window (the 3-dot menu's
                       // Settings…; Cmd+, goes through ShowNativeSettings())
      ShowSettingsWindowFor(this);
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

void XenonWindow::Detach() {
  LinkPeek::DestroyFor(browser_);
  if (model_) {
    [XNWindowHost detachWindow:this];
  }
  fullscreen_subscription_ = {};
  [controller_ detach];
  controller_ = nil;
  find_bar_ = nullptr;
  [model_ shutdown];
  model_ = nil;
}

}  // namespace xenon
