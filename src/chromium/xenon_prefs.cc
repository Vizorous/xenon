// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"

#include "base/values.h"
#include "components/helium_services/pref_names.h"
#include "components/helium_services/schema.h"
#include "components/pref_registry/pref_registry_syncable.h"
#include "components/prefs/pref_registry_simple.h"

namespace xenon::xprefs {

void RegisterProfilePrefs(user_prefs::PrefRegistrySyncable* registry) {
  registry->RegisterIntegerPref(kArchiveAfterSeconds,
                                kArchiveAfterSecondsDefault);
}

void OverrideHeliumOnboardingDefaults(
    user_prefs::PrefRegistrySyncable* registry) {
  registry->SetDefaultPrefValue(::prefs::kHeliumDidOnboarding,
                                base::Value(true));
  registry->SetDefaultPrefValue(::prefs::kHeliumServicesConsented,
                                base::Value(true));
  registry->SetDefaultPrefValue(
      ::prefs::kHeliumSchemaVersion,
      base::Value(helium::kHeliumCurrentSchemaVersion));
}

void RegisterLocalStatePrefs(PrefRegistrySimple* registry) {
  registry->RegisterStringPref(kPathfinder, std::string());
  registry->RegisterStringPref(kSpaces, std::string());
  registry->RegisterStringPref(kShortcuts, std::string());
  registry->RegisterDictionaryPref(kHeliumSettings);
  registry->RegisterBooleanPref(kSidebarVisible, true);
  registry->RegisterBooleanPref(kSidebarPeek, true);
  registry->RegisterIntegerPref(kAppearanceChoice, -1);
  registry->RegisterIntegerPref(kStartupChoice, -1);
  registry->RegisterBooleanPref(kWelcomeShown, false);
  registry->RegisterStringPref(kWelcomePasswordManager, std::string());
  registry->RegisterStringPref(kOnboarding, std::string());
}

}  // namespace xenon::xprefs
