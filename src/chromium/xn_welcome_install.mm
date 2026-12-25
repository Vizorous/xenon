// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#include "chrome/browser/ui/cocoa/xenon/chromium/xn_welcome_install.h"

#include <utility>

#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/extensions/webstore_install_with_prompt.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "components/crx_file/id_util.h"
#include "components/helium_services/helium_services_helpers.h"
#include "components/prefs/pref_service.h"
#include "extensions/browser/extension_registrar.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/webstore_install_result.h"
#include "ui/base/base_window.h"

namespace xenon {

namespace {

WelcomeInstallHook& Hook() {
  static base::NoDestructor<WelcomeInstallHook> hook;
  return *hook;
}

PrefService* LocalState() {
  return g_browser_process ? g_browser_process->local_state() : nullptr;
}

void OpenStorePage(const std::string& id, void (^open_url)(NSString*)) {
  if (Hook()) {
    Hook().Run(id, "store");
    return;
  }
  if (open_url) {
    open_url(WebStoreDetailURL(id));
  }
}

}  // namespace

NSString* WebStoreDetailURL(const std::string& extension_id) {
  return [@"https://chromewebstore.google.com/detail/"
      stringByAppendingString:base::SysUTF8ToNSString(extension_id)];
}

void SetPendingWelcomePasswordManager(NSString* extension_id) {
  PrefService* local = LocalState();
  if (!local) {
    return;
  }
  const std::string id = extension_id ? base::SysNSStringToUTF8(extension_id) : std::string();
  if (crx_file::id_util::IdIsValid(id)) {
    local->SetString(xprefs::kWelcomePasswordManager, id);
  } else {
    local->ClearPref(xprefs::kWelcomePasswordManager);
  }
}

std::string PendingWelcomePasswordManager() {
  PrefService* local = LocalState();
  return local ? local->GetString(xprefs::kWelcomePasswordManager) : std::string();
}

void InstallPendingWelcomePasswordManager(BrowserWindowInterface* browser,
                                          void (^open_url)(NSString* url)) {
  const std::string id = PendingWelcomePasswordManager();
  Profile* profile = browser ? browser->GetProfile() : nullptr;
  if (id.empty() || !profile || profile->IsOffTheRecord()) {
    return;
  }
  // Cleared first: whatever happens below, the pick is not offered again.
  LocalState()->ClearPref(xprefs::kWelcomePasswordManager);
  if (!crx_file::id_util::IdIsValid(id)) {
    return;
  }

  // Already installed (maybe disabled): enable it.
  if (extensions::ExtensionRegistry::Get(profile)->GetInstalledExtension(id)) {
    if (Hook()) {
      Hook().Run(id, "enable");
      return;
    }
    extensions::ExtensionRegistrar::Get(profile)->EnableExtension(id);
    return;
  }

  // Installing needs Helium services with the extension proxy.
  if (!helium::ShouldAccessExtensionService(*profile->GetPrefs())) {
    OpenStorePage(id, open_url);
    return;
  }
  gfx::NativeWindow window =
      browser->GetWindow() ? browser->GetWindow()->GetNativeWindow() : gfx::NativeWindow();
  RequestWebStoreInstall(profile, window, id, ^(bool needs_store_page) {
    if (needs_store_page) OpenStorePage(id, open_url);
  });
}

void RequestWebStoreInstall(Profile* profile, const gfx::NativeWindow& window,
                            const std::string& id, void (^finished)(bool)) {
  if (Hook()) {
    Hook().Run(id, "install");
    finished(false);
    return;
  }
  auto installer = base::MakeRefCounted<extensions::WebstoreInstallWithPrompt>(
      id, profile, window,
      base::BindOnce(^(bool success, const std::string& error, extensions::webstore_install::Result result) {
        finished(!success && result != extensions::webstore_install::USER_CANCELLED &&
                 result != extensions::webstore_install::ABORTED);
      }));
  installer->BeginInstall();
}

void SetWelcomeInstallHookForTesting(WelcomeInstallHook hook) {
  Hook() = std::move(hook);
}

}  // namespace xenon
