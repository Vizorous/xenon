// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Xenon hook in ShowExtensionInstallDialogImpl (extension_install_dialog_view.cc,
// the "Add <extension>?" dialog). Its own header and GN target, as the
// external protocol hook.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_EXTENSION_INSTALL_HOOKS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_EXTENSION_INSTALL_HOOKS_H_

#include <memory>

#include "chrome/browser/extensions/extension_install_prompt.h"
#include "extensions/browser/install_prompt_data.h"

class ExtensionInstallPromptShowParams;

namespace xenon {

// Asks with Xenon's tab-modal card. true: Xenon took |done_callback| and
// |prompt|, and runs the callback exactly once. false: nothing was taken and
// the caller shows Chromium's dialog (a window without Xenon chrome, or a
// prompt with fields the card does not have: requests to an administrator or
// a parent, the site access choice).
bool MaybeShowExtensionInstallDialog(
    ExtensionInstallPromptShowParams& show_params,
    ExtensionInstallPrompt::DoneCallback& done_callback,
    std::unique_ptr<extensions::InstallPromptData>& prompt);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_EXTENSION_INSTALL_HOOKS_H_
