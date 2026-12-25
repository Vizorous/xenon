// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#include "chrome/browser/ui/cocoa/xenon/chromium/xn_helium_settings.h"

#import <Foundation/Foundation.h>

#include <map>
#include <memory>

#include "base/auto_reset.h"
#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/scoped_multi_source_observation.h"
#include "base/scoped_observation.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/crash_upload_list/helium_crash_reporting.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/profiles/profile_manager_observer.h"
#include "chrome/browser/profiles/profile_observer.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/common/pref_names.h"
#include "components/helium_services/pref_names.h"
#include "components/helium_services/schema.h"
#include "components/omnibox/browser/omnibox_pref_names.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

namespace xenon::helium_settings {

namespace {

// The profile prefs kept browser-wide, in Settings order. Not
// helium.services.browser_updates (left alone, see the header).
const char* const kProfilePrefs[] = {
    ::prefs::kHeliumServicesEnabled,
    ::prefs::kHeliumExtProxyEnabled,
    ::prefs::kHeliumBangsEnabled,
    ::prefs::kHeliumUBlockAssetsEnabled,
    ::prefs::kHeliumServicesOrigin,
    ::prefs::kHeliumGlobalPrivacyControl,
    ::prefs::kHeliumNoiseEnabled,
    omnibox::kAutocompleteHistoryEnabled,
    omnibox::kAutocompleteBookmarkEnabled,
};

bool IsProfilePref(const std::string& pref) {
  for (const char* p : kProfilePrefs) {
    if (pref == p) {
      return true;
    }
  }
  return false;
}

bool IsCrashPref(const std::string& pref) {
  return pref == ::prefs::kHeliumCrashReportingMode;
}

PrefService* LocalState() {
  return g_browser_process ? g_browser_process->local_state() : nullptr;
}

bool Eligible(Profile* profile) {
  return profile && !profile->IsOffTheRecord() && !profile->IsSystemProfile() &&
         !profile->IsGuestSession();
}

void PostChanged() {
  [NSNotificationCenter.defaultCenter postNotificationName:XNBrowserSettingsDidChangeNotification
                                                    object:nil];
}

class Sync : public ProfileManagerObserver, public ProfileObserver {
 public:
  Sync() = default;
  Sync(const Sync&) = delete;
  Sync& operator=(const Sync&) = delete;

  void Start() {
    if (started_) {
      return;
    }
    ProfileManager* manager =
        g_browser_process ? g_browser_process->profile_manager() : nullptr;
    if (!manager) {
      return;
    }
    started_ = true;
    manager_observation_.Observe(manager);
    for (Profile* profile : manager->GetLoadedProfiles()) {
      Attach(profile);
    }
  }

  void Set(const std::string& pref, base::Value value) {
    if (IsCrashPref(pref)) {
      if (!value.is_int() || !helium::IsValidCrashReportingMode(value.GetInt())) {
        return;
      }
      helium::SetCrashReportingMode(
          static_cast<helium::CrashReportingMode>(value.GetInt()));
      PostChanged();
      return;
    }
    if (!IsProfilePref(pref)) {
      return;
    }
    PrefService* local = LocalState();
    if (!local) {
      return;
    }
    {
      ScopedDictPrefUpdate update(local, xenon::xprefs::kHeliumSettings);
      update->Set(pref, value.Clone());
    }
    const bool consent =
        pref == ::prefs::kHeliumServicesEnabled && value.is_bool() && value.GetBool();
    for (auto& [profile, registrar] : registrars_) {
      Apply(profile, pref, value);
      if (consent) {
        RecordConsent(profile);
      }
    }
    PostChanged();
  }

  size_t attached() const { return registrars_.size(); }

  // ProfileManagerObserver:
  void OnProfileAdded(Profile* profile) override { Attach(profile); }
  void OnProfileManagerDestroying() override {
    registrars_.clear();
    profile_observations_.RemoveAllObservations();
    manager_observation_.Reset();
  }

  // ProfileObserver:
  void OnProfileWillBeDestroyed(Profile* profile) override {
    registrars_.erase(profile);
    if (profile_observations_.IsObservingSource(profile)) {
      profile_observations_.RemoveObservation(profile);
    }
  }

 private:
  void Attach(Profile* profile) {
    if (!Eligible(profile) || registrars_.count(profile)) {
      return;
    }
    PrefService* prefs = profile->GetPrefs();
    // No Helium setup page for this profile, now or at a later launch.
    if (!prefs->GetBoolean(::prefs::kHeliumDidOnboarding)) {
      prefs->SetBoolean(::prefs::kHeliumDidOnboarding, true);
    }
    // Adopt the browser-wide values.
    if (const base::DictValue* stored = Stored()) {
      for (const char* pref : kProfilePrefs) {
        if (const base::Value* v = stored->Find(pref)) {
          Apply(profile, pref, *v);
        }
      }
      if (const base::Value* on = stored->Find(::prefs::kHeliumServicesEnabled);
          on && on->is_bool() && on->GetBool()) {
        RecordConsent(profile);
      }
    }
    auto registrar = std::make_unique<PrefChangeRegistrar>();
    registrar->Init(prefs);
    for (const char* pref : kProfilePrefs) {
      registrar->Add(pref, base::BindRepeating(&Sync::ProfilePrefChanged,
                                               base::Unretained(this), profile,
                                               std::string(pref)));
    }
    registrars_[profile] = std::move(registrar);
    profile_observations_.AddObservation(profile);
  }

  const base::DictValue* Stored() const {
    PrefService* local = LocalState();
    return local ? &local->GetDict(xenon::xprefs::kHeliumSettings) : nullptr;
  }

  // Writes |value| to |profile| unless a policy owns the pref or it already
  // holds it. Changes made here are not echoed back (|applying_|).
  void Apply(Profile* profile, const std::string& pref, const base::Value& value) {
    PrefService* prefs = profile->GetPrefs();
    const PrefService::Preference* p = prefs->FindPreference(pref);
    if (!p || !p->IsUserModifiable() || p->GetType() != value.type() ||
        *p->GetValue() == value) {
      return;
    }
    base::AutoReset<bool> guard(&applying_, true);
    prefs->Set(pref, value);
  }

  void RecordConsent(Profile* profile) {
    PrefService* prefs = profile->GetPrefs();
    base::AutoReset<bool> guard(&applying_, true);
    if (!prefs->GetBoolean(::prefs::kHeliumServicesConsented)) {
      prefs->SetBoolean(::prefs::kHeliumServicesConsented, true);
    }
    if (!helium::HasAcceptedSchema(*prefs, helium::kHeliumCurrentSchemaVersion)) {
      helium::AcceptCurrentSchema(*prefs);
    }
  }

  // A profile's own change (its chrome://settings): it becomes the
  // browser-wide value and every other profile follows.
  void ProfilePrefChanged(Profile* profile, const std::string& pref) {
    if (applying_) {
      return;
    }
    const PrefService::Preference* p = profile->GetPrefs()->FindPreference(pref);
    if (!p || p->IsManaged()) {
      return;
    }
    const base::DictValue* stored = Stored();
    const base::Value* old = stored ? stored->Find(pref) : nullptr;
    if (old && *old == *p->GetValue()) {
      return;
    }
    Set(pref, p->GetValue()->Clone());
  }

  bool started_ = false;
  bool applying_ = false;
  std::map<Profile*, std::unique_ptr<PrefChangeRegistrar>> registrars_;
  base::ScopedObservation<ProfileManager, ProfileManagerObserver>
      manager_observation_{this};
  base::ScopedMultiSourceObservation<Profile, ProfileObserver>
      profile_observations_{this};
};

Sync& Instance() {
  static base::NoDestructor<Sync> sync;
  return *sync;
}

}  // namespace

void Start() {
  Instance().Start();
}

const std::vector<std::string>& Keys() {
  static const base::NoDestructor<std::vector<std::string>> keys([] {
    std::vector<std::string> out(std::begin(kProfilePrefs), std::end(kProfilePrefs));
    out.push_back(::prefs::kHeliumCrashReportingMode);
    return out;
  }());
  return *keys;
}

base::Value Get(Profile* profile, const std::string& pref) {
  if (IsCrashPref(pref)) {
    PrefService* local = LocalState();
    return base::Value(local ? local->GetInteger(::prefs::kHeliumCrashReportingMode)
                             : static_cast<int>(helium::CrashReportingMode::kAsk));
  }
  if (!IsProfilePref(pref)) {
    return base::Value();
  }
  if (PrefService* local = LocalState()) {
    if (const base::Value* v = local->GetDict(xenon::xprefs::kHeliumSettings).Find(pref)) {
      return v->Clone();
    }
  }
  if (profile) {
    if (const PrefService::Preference* p =
            profile->GetOriginalProfile()->GetPrefs()->FindPreference(pref)) {
      return p->GetValue()->Clone();
    }
  }
  return base::Value();
}

void Set(const std::string& pref, base::Value value) {
  Instance().Start();
  Instance().Set(pref, std::move(value));
}

bool IsManaged(Profile* profile, const std::string& pref) {
  if (IsCrashPref(pref)) {
    return helium::UploadsDisabledByPolicy();
  }
  if (!profile || !IsProfilePref(pref)) {
    return false;
  }
  const PrefService::Preference* p =
      profile->GetOriginalProfile()->GetPrefs()->FindPreference(pref);
  return p && p->IsManaged();
}

size_t AttachedProfileCountForTesting() {
  return Instance().attached();
}

}  // namespace xenon::helium_settings
