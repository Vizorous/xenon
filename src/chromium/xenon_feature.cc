// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_feature.h"

namespace xenon {

BASE_FEATURE(kXenonUI, base::FEATURE_ENABLED_BY_DEFAULT);

namespace {
SharedWindowResolver g_shared_window_resolver = nullptr;
}  // namespace

bool IsEnabled() {
  return base::FeatureList::IsEnabled(kXenonUI);
}

bool OwnsNormalWindowSessions() {
  return IsEnabled();
}

bool SuppressesProfilePicker() {
  return IsEnabled();
}

BrowserWindowInterface* BrowserForSharedWindow(const gfx::NativeWindow& window) {
  return g_shared_window_resolver ? g_shared_window_resolver(window) : nullptr;
}

void SetSharedWindowResolver(SharedWindowResolver resolver) {
  g_shared_window_resolver = resolver;
}

}  // namespace xenon
