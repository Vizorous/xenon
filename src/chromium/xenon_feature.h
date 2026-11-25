// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The "XenonUI" feature and the hooks that need nothing else. Its GN target
// (:feature) depends only on //base, so low-level Chromium targets (the
// session service) can call it without pulling in the Xenon bridge.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_FEATURE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_FEATURE_H_

#include "base/feature_list.h"

namespace xenon {

// "XenonUI": on by default; `--disable-features=XenonUI` brings back the
// Helium chrome.
BASE_DECLARE_FEATURE(kXenonUI);

// Whether Xenon replaces the browser chrome.
bool IsEnabled();

// "XenonSharedWindow" (Phase 0 spike, off by default): the Spaces of a Xenon
// window share ONE native window (see chromium/xn_shared_window.h) instead
// of one stacked window per Space (XNSpaceGroup's default).
BASE_DECLARE_FEATURE(kXenonSharedWindow);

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

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_FEATURE_H_
