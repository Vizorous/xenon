// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_feature.h"

namespace xenon {

BASE_FEATURE(kXenonUI, base::FEATURE_ENABLED_BY_DEFAULT);
BASE_FEATURE(kXenonSharedWindow, base::FEATURE_DISABLED_BY_DEFAULT);

bool IsEnabled() {
  return base::FeatureList::IsEnabled(kXenonUI);
}

bool OwnsNormalWindowSessions() {
  return IsEnabled();
}

bool SuppressesProfilePicker() {
  return IsEnabled();
}

}  // namespace xenon
