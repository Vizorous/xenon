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

// Hook in SessionService::ShouldRestoreWindowOfType(). True when Xenon owns
// the tabs of normal (tabbed) windows: it keeps them in its own per-profile
// file ("Xenon State") and opens them lazily, so Chromium's session service
// neither records nor restores normal windows (nothing comes back twice).
// Popups and app windows are untouched; incognito has no session service.
bool OwnsNormalWindowSessions();

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_FEATURE_H_
