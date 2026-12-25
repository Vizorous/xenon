// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The welcome's password manager pick, installed once the first browser
// window is up. The pick waits in local state (xenon::xprefs::
// kWelcomePasswordManager) so a quit before the install still gets it on the
// next start. Helium's onboarding flow (onboarding_handler.cc): an installed
// extension is enabled (ExtensionRegistrar::EnableExtension); otherwise
// WebstoreInstallWithPrompt asks and installs. That needs Helium services
// with the extension proxy; without them (or when the install fails) the
// Web Store page opens in a tab instead. The pref is cleared after any of
// these.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WELCOME_INSTALL_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WELCOME_INSTALL_H_

#import <Foundation/Foundation.h>

#include <string>

#include "base/functional/callback.h"

class BrowserWindowInterface;
class Profile;
namespace gfx { class NativeWindow; }

namespace xenon {

// Saves |extension_id| (nil or invalid: clears) as the pending pick.
void SetPendingWelcomePasswordManager(NSString* extension_id);
std::string PendingWelcomePasswordManager();

// Installs or enables the pending pick in |browser|'s profile, or opens its
// Web Store page through |open_url| (a new tab). Does nothing without a pick.
void InstallPendingWelcomePasswordManager(BrowserWindowInterface* browser,
                                          void (^open_url)(NSString* url));

// Called after checking the extension service pref and installed state.
// Requests the ordinary Chromium prompt. A decline never opens a second prompt.
void RequestWebStoreInstall(Profile* profile, const gfx::NativeWindow& window,
                            const std::string& id, void (^finished)(bool needs_store_page));

// The Web Store page of |extension_id|.
NSString* WebStoreDetailURL(const std::string& extension_id);

// Tests: called instead of enabling, installing or opening anything, with
// the route taken: "enable", "install" or "store". Null: the real thing.
using WelcomeInstallHook =
    base::RepeatingCallback<void(const std::string& extension_id, const std::string& route)>;
void SetWelcomeInstallHookForTesting(WelcomeInstallHook hook);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WELCOME_INSTALL_H_
