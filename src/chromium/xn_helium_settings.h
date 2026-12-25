// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Helium's own settings, browser-wide (Settings > Privacy). Helium keeps them
// per profile (helium.* profile prefs, set by its chrome://setup onboarding
// and chrome://settings); in Xenon every Space is a profile, so a choice made
// in one Space would silently not apply in the others. Xenon makes them one
// value for the whole browser:
//
// - The browser-wide value lives in local state (xenon::xprefs::kHeliumSettings,
//   a dictionary keyed by the Helium pref name). It is the source of truth.
// - It is written to every loaded profile, and to every profile loaded later
//   (ProfileManagerObserver::OnProfileAdded), unless a policy sets the pref.
// - A change made in one profile (its chrome://settings) becomes the
//   browser-wide value and is carried to every other profile.
// - Crash reporting (helium.crash_reporting.mode) already is a local-state
//   pref: read and set directly (helium::SetCrashReportingMode).
// - Helium's onboarding (chrome://setup) is never shown: every attached
//   profile records it as completed (the defaults already say so, see
//   xenon::xprefs::OverrideHeliumOnboardingDefaults).
//
// Not synced on purpose: the automatic browser update toggle
// (helium.services.browser_updates). It is left to Helium's default and will
// become a Xenon General setting.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_HELIUM_SETTINGS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_HELIUM_SETTINGS_H_

#include <string>
#include <vector>

#include "base/values.h"

class Profile;

namespace xenon::helium_settings {

// Starts the sync (once; later calls do nothing): attaches every loaded
// profile and every profile loaded from now on.
void Start();

// Every synced pref name, in Settings order (including the crash mode).
const std::vector<std::string>& Keys();

// The browser-wide value of |pref|: the stored one, else |profile|'s current
// value (its default until anything was chosen). None: not a synced pref.
base::Value Get(Profile* profile, const std::string& pref);

// Sets |pref| browser-wide: local state, then every attached profile. Turning
// Helium services on also records the services consent in every profile.
// Ignored for an unknown pref or a value of the wrong type.
void Set(const std::string& pref, base::Value value);

// Whether a policy sets |pref| (in |profile|, or local state for crash mode).
bool IsManaged(Profile* profile, const std::string& pref);

// Tests: the profiles the sync is attached to.
size_t AttachedProfileCountForTesting();

}  // namespace xenon::helium_settings

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_HELIUM_SETTINGS_H_
