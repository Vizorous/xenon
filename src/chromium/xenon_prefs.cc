// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"

#include "base/values.h"
#include "components/helium_services/pref_names.h"
#include "components/helium_services/schema.h"
#include "components/pref_registry/pref_registry_syncable.h"
#include "components/prefs/pref_registry_simple.h"
#include "components/prefs/pref_service.h"

namespace xenon::xprefs {

void RegisterProfilePrefs(user_prefs::PrefRegistrySyncable* registry) {
  registry->RegisterIntegerPref(kArchiveAfterSeconds,
                                kArchiveAfterSecondsDefault);
  registry->RegisterBooleanPref(kLegacyProfileSidebarVisible, true);
  registry->RegisterBooleanPref(kLegacyProfileSidebarPeek, true);
  registry->RegisterBooleanPref(kDefaultsMigrated, false);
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
  registry->RegisterBooleanPref(kSidebarVisible, true);
  registry->RegisterBooleanPref(kSidebarPeek, true);
  registry->RegisterIntegerPref(kAppearanceChoice, -1);
  registry->RegisterIntegerPref(kStartupChoice, -1);
}

bool MigrateSidebarPrefsToLocalState(PrefService* local_state,
                                     PrefService* first_space_prefs) {
  if (!local_state || !first_space_prefs) {
    return false;
  }
  bool wrote = false;
  struct {
    const char* local;
    const char* legacy;
  } const kPairs[] = {{kSidebarVisible, kLegacyProfileSidebarVisible},
                      {kSidebarPeek, kLegacyProfileSidebarPeek}};
  for (const auto& pair : kPairs) {
    if (local_state->GetUserPrefValue(pair.local)) {
      continue;
    }
    // The profile's effective value (its default when never changed): local
    // state stores it explicitly so this never runs again for the pref.
    local_state->SetBoolean(pair.local, first_space_prefs->GetBoolean(pair.legacy));
    wrote = true;
  }
  return wrote;
}

}  // namespace xenon::xprefs
