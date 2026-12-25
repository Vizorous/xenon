// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The "XenonUI" feature and the hooks that need nothing else. Its GN target
// (:feature) depends only on //base, so low-level Chromium targets (the
// session service) can call it without pulling in the Xenon bridge.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_FEATURE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_FEATURE_H_

#include "base/feature_list.h"

class BrowserWindowInterface;
class Profile;
namespace gfx {
class NativeWindow;
}

namespace xenon {

// "XenonUI": on by default; `--disable-features=XenonUI` brings back the
// Helium chrome.
BASE_DECLARE_FEATURE(kXenonUI);

// Whether Xenon replaces the browser chrome.
bool IsEnabled();

// Hook in BrowserCollection::FindBrowserWithWindow(), asked when no Browser
// owns |window|: the Browser of the Space a Xenon window host shows when
// |window| is that host's one native window (see chromium/xn_window_host.h),
// else nullptr. The Xenon bridge installs the resolver.
BrowserWindowInterface* BrowserForSharedWindow(const gfx::NativeWindow& window);
using SharedWindowResolver =
    BrowserWindowInterface* (*)(const gfx::NativeWindow& window);
void SetSharedWindowResolver(SharedWindowResolver resolver);

// Hook in SessionService::ShouldRestoreWindowOfType(). True when Xenon owns
// the tabs of normal (tabbed) windows: it keeps them in its own per-profile
// file ("Xenon State") and opens them lazily, so Chromium's session service
// neither records nor restores normal windows (nothing comes back twice).
// Popups and app windows are untouched; incognito has no session service.
bool OwnsNormalWindowSessions();

// Hooks in ProfilePicker::Show() and ProfilePicker::GetStartupMode(), the
// profile menu items and the main-menu Profiles menu. True when Chromium's
// profile picker must never appear: Xenon's Spaces are profiles and the Space
// switcher is the only profile UI. Startup opens the last-used profile, and
// every picker entry point (profile menu, avatar button, Cmd+Shift+M, Add
// profile, guest, profile deleted, last window closed) does nothing.
bool SuppressesProfilePicker();

// Hook in AppController -showPreferences: / -showPreferencesForProfile: (the
// app menu's "Settings…", Cmd+, (a menu key equivalent, it never becomes
// IDC_OPTIONS), AppController's IDC_OPTIONS when no browser window is key)
// and xenon::HandleBrowserCommand(IDC_OPTIONS) for windows without Xenon
// chrome (DevTools, popups). With Xenon on, shows Xenon's native Settings
// window (one instance, brought front, placed on the key window's screen) for
// the frontmost Xenon window and returns true; chrome://settings is never
// opened ("Chromium Settings…" still opens it). With no Xenon window: a null
// |profile| returns false (AppController loads the last profile and calls
// again); otherwise a window of |profile| is opened and Settings shows once it
// is attached. Returns false when Xenon is off. Defined in the Xenon bridge
// (chromium/xn_chromium_window.mm).
bool ShowNativeSettings(Profile* profile);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_FEATURE_H_
