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
class PrefService;

namespace xenon::xprefs {

// Seconds an unpinned tab may sit idle before it is archived; 0 = never.
inline constexpr char kArchiveAfterSeconds[] = "xenon.archive_after_seconds";
inline constexpr int kArchiveAfterSecondsDefault = 12 * 60 * 60;
// Whether the sidebar is docked. LOCAL STATE: one setting for the whole
// browser; switching Spaces (each its own profile) never flips it. Written by
// the sidebar toggle and by the settings pages; every window follows it.
inline constexpr char kSidebarVisible[] = "xenon.browser_sidebar_visible";
// Hover the left edge of a hidden sidebar to slide it in. Local state too.
inline constexpr char kSidebarPeek[] = "xenon.browser_sidebar_peek";
// The chosen colour scheme (XNAppearanceChoice: 0 system, 1 light, 2 dark; -1 = never chosen) and
// "On startup" (0 new tab, 1 continue; -1 = never chosen). LOCAL STATE: one
// browser-wide value, applied to every profile that gets a window later, so a
// new Space never reverts the choice.
inline constexpr char kAppearanceChoice[] = "xenon.appearance_choice";
inline constexpr char kStartupChoice[] = "xenon.startup_choice";
// The old per-profile prefs of the two above. Still registered (profile
// prefs) so the first Space's value can be migrated to local state; nothing
// else reads or writes them (the old values stay in the profiles).
inline constexpr char kLegacyProfileSidebarVisible[] = "xenon.sidebar_visible";
inline constexpr char kLegacyProfileSidebarPeek[] = "xenon.sidebar_peek";
// One-shot marker: the old NSUserDefaults values were copied into the prefs.
inline constexpr char kDefaultsMigrated[] = "xenon.defaults_migrated";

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

// One-time migration of the sidebar show / peek settings from the first
// Space's profile prefs (|first_space_prefs|) to local state |local_state|.
// Does nothing for a value local state already stores (set by the user, or
// migrated earlier). Returns true when it wrote something. The profile prefs
// are left untouched.
bool MigrateSidebarPrefsToLocalState(PrefService* local_state,
                                     PrefService* first_space_prefs);

}  // namespace xenon::xprefs

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PREFS_H_
