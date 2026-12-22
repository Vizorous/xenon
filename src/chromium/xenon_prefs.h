// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon's settings: Chromium profile prefs, shown in chrome://settings
// (Appearance, "Xenon" card) and observed live by every Xenon window. The
// "Xenon State" JSON keeps only state (spaces, tabs, favorites, archive), not
// settings. This target depends on //base and the pref libraries only, so
// low-level Chromium targets (prefs registration, settings_private) can use it.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PREFS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PREFS_H_

namespace user_prefs {
class PrefRegistrySyncable;
}

class PrefRegistrySimple;

namespace xenon::xprefs {

// Seconds an unpinned tab may sit idle before it is archived; 0 = never.
inline constexpr char kArchiveAfterSeconds[] = "xenon.archive_after_seconds";
inline constexpr int kArchiveAfterSecondsDefault = 12 * 60 * 60;
// The sidebar docked / peek settings before they moved to the "Xenon Shell
// State" file (xn_shell_state.h). LOCAL STATE, read and cleared once by that
// migration; nothing else uses them.
inline constexpr char kSidebarVisible[] = "xenon.browser_sidebar_visible";
inline constexpr char kSidebarPeek[] = "xenon.browser_sidebar_peek";
// The chosen colour scheme (XNAppearanceChoice: 0 system, 1 light, 2 dark; -1 = never chosen) and
// "On startup" (0 new tab, 1 continue; -1 = never chosen). LOCAL STATE: one
// browser-wide value, applied to every profile that gets a window later, so a
// new Space never reverts the choice.
inline constexpr char kAppearanceChoice[] = "xenon.appearance_choice";
inline constexpr char kStartupChoice[] = "xenon.startup_choice";
// The first-launch welcome (xn_welcome.h) was shown. LOCAL STATE: once per
// user data dir, and only on a fresh install (Chromium's first run).
// `--xenon-welcome` shows it again; `--no-first-run` and `--xenon-selftest`
// never (xn_window_host.mm).
inline constexpr char kWelcomeShown[] = "xenon.welcome_shown";
// Local state: the Web Store id of the password manager picked in the
// welcome, until it is installed / enabled or its store page opened once the
// first browser window is up (chromium/xn_welcome_install.h). Empty: none.
inline constexpr char kWelcomePasswordManager[] = "xenon.welcome_password_manager";

// The onboarding tour's state (a JSON string {track, step, done, resumed,
// tips}, schema in xn_tour.h). Local state: browser-wide, not per profile.
inline constexpr char kOnboarding[] = "xenon.onboarding";

// Pathfinder's rules and settings (a JSON string, schema in xn_pathfinder.h).
// Local state: shared by every profile.
inline constexpr char kPathfinder[] = "xenon.pathfinder";

// The Spaces of this user data dir (a JSON string, schema in
// xn_space_registry.h): order, names, emojis, backgrounds, glass and the
// Chromium profile directory that backs each one. Local state: every Space
// is its own profile, so the list itself belongs to no profile.
inline constexpr char kSpaces[] = "xenon.spaces";

// Settings > Shortcuts: the user's key bindings (a JSON string, schema in
// xn_shortcuts.h). Local state: one set of shortcuts for every profile.
inline constexpr char kShortcuts[] = "xenon.shortcuts";

// Helium's own settings, kept browser-wide (a dictionary: Helium pref name ->
// value; xn_helium_settings.h). Local state: written to every profile.
inline constexpr char kHeliumSettings[] = "xenon.helium_settings";

void RegisterProfilePrefs(user_prefs::PrefRegistrySyncable* registry);

// Xenon has no Helium onboarding (chrome://setup). Called right after the
// Helium profile prefs are registered: makes "onboarding completed", "Helium
// services consented" and "current services schema accepted" the defaults, as
// if the user had clicked through the onboarding with its defaults. Every
// profile (one per Space) starts that way, so startup never opens the setup
// tab and a new Space never does either. Values a profile stored explicitly
// (an earlier Helium onboarding, or a settings toggle) still win; the services
// stay switchable in chrome://settings.
void OverrideHeliumOnboardingDefaults(
    user_prefs::PrefRegistrySyncable* registry);
void RegisterLocalStatePrefs(PrefRegistrySimple* registry);

}  // namespace xenon::xprefs

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PREFS_H_
