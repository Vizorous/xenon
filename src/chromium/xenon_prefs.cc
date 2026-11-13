// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"

#include "components/pref_registry/pref_registry_syncable.h"

namespace xenon::xprefs {

void RegisterProfilePrefs(user_prefs::PrefRegistrySyncable* registry) {
  registry->RegisterIntegerPref(kArchiveAfterSeconds,
                                kArchiveAfterSecondsDefault);
  registry->RegisterBooleanPref(kSidebarVisible, true);
  registry->RegisterBooleanPref(kSidebarPeek, true);
  registry->RegisterBooleanPref(kDefaultsMigrated, false);
}

}  // namespace xenon::xprefs
