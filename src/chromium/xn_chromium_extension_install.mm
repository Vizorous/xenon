// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Xenon's "Add <extension> to Xenon?" prompt: ExtensionInstallDialogView
// (chrome/browser/ui/views/extensions/extension_install_dialog_view.cc) drawn
// by Xenon. Same permission texts, results and observers. Return adds the
// extension (Chromium's default is Cancel), after the input protection of
// PageModalDialog.

#import <AppKit/AppKit.h>

#include <memory>
#include <string>
#include <utility>

#include "base/functional/bind.h"
#include "base/scoped_observation.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/extensions/extension_install_prompt_show_params.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xenon_extension_install_hooks.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_page_modal.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_registry_observer.h"
#include "extensions/browser/install_prompt_permissions.h"
#include "extensions/common/extension.h"
#include "ui/gfx/image/image.h"

namespace xenon {

namespace {

using extensions::InstallPromptData;
using Payload = ExtensionInstallPrompt::DoneCallbackPayload;

// The tab the prompt goes over: its own, or (asked for a window only) the
// active tab of that window, else of a shown window of the same profile.
content::WebContents* TabFor(ExtensionInstallPromptShowParams& params) {
  if (content::WebContents* contents = params.GetParentWebContents()) {
    return contents;
  }
  NSWindow* parent = params.GetParentWindow().GetNativeNSWindow();
  content::WebContents* found = nullptr;
  for (XenonWindow* window : XenonWindow::All()) {
    if (!window->ShellShowsThis() ||
        window->browser()->GetProfile() != params.profile()) {
      continue;
    }
    content::WebContents* active =
        window->browser()->GetTabStripModel()->GetActiveWebContents();
    if (parent && window->controller().window == parent) {
      return active;
    }
    if (!found) {
      found = active;
    }
  }
  return found;
}

class ExtensionInstallCard final : public PageModalDialog,
                                   public extensions::ExtensionRegistryObserver {
 public:
  ExtensionInstallCard(content::WebContents* web_contents,
                       Profile* profile,
                       ExtensionInstallPrompt::DoneCallback done_callback,
                       std::unique_ptr<InstallPromptData> data)
      : PageModalDialog(web_contents),
        done_callback_(std::move(done_callback)),
        data_(std::move(data)) {
    registry_observation_.Observe(extensions::ExtensionRegistry::Get(profile));

    XNPermissionPrompt* prompt = [[XNPermissionPrompt alloc] init];
    prompt.installCard = YES;
    prompt.title =
        data_->type() == InstallPromptData::INSTALL_PROMPT
            ? [NSString stringWithFormat:@"Add the “%@” extension to Xenon?",
                                         base::SysUTF8ToNSString(data_->extension()->name())]
            : base::SysUTF16ToNSString(data_->GetDialogTitle());
    prompt.allowTitle = base::SysUTF16ToNSString(data_->GetAcceptButtonLabel());
    prompt.blockTitle = base::SysUTF16ToNSString(data_->GetAbortButtonLabel());
    if (!data_->icon().IsEmpty()) {
      prompt.badgeImage = data_->icon().ToNSImage();
    }
    prompt.lines = @[];
    if (data_->GetPermissionCount() > 0) {
      prompt.listHeading = base::SysUTF16ToNSString(data_->GetPermissionsHeading());
      const extensions::InstallPromptPermissions permissions = data_->GetPermissions();
      NSMutableArray<XNPermissionLine*>* lines = [NSMutableArray array];
      for (size_t i = 0; i < permissions.permissions.size(); ++i) {
        XNPermissionLine* line = [XNPermissionLine
            lineWithSymbol:@""
                      text:base::SysUTF16ToNSString(permissions.permissions[i])];
        if (i < permissions.details.size()) {
          line.detail = base::SysUTF16ToNSString(permissions.details[i]);
        }
        [lines addObject:line];
      }
      prompt.lines = lines;
    }
    SetPrompt(prompt);
  }

  ~ExtensionInstallCard() override {
    // Destroyed without an answer: the callback must still run.
    if (done_callback_) {
      TakeCancel().Run();
    }
  }

 private:
  // PageModalDialog:
  base::OnceClosure TakeAccept() override {
    registry_observation_.Reset();
    data_->OnDialogAccepted();
    return base::BindOnce(std::move(done_callback_),
                          Payload(ExtensionInstallPrompt::Result::ACCEPTED));
  }
  base::OnceClosure TakeCancel() override {
    registry_observation_.Reset();
    data_->OnDialogCanceled();
    return base::BindOnce(std::move(done_callback_),
                          Payload(ExtensionInstallPrompt::Result::USER_CANCELED));
  }

  // extensions::ExtensionRegistryObserver:
  void OnExtensionUninstalled(content::BrowserContext*,
                              const extensions::Extension* extension,
                              extensions::UninstallReason) override {
    if (extension->id() == data_->extension()->id()) {
      Cancel();
    }
  }
  void OnShutdown(extensions::ExtensionRegistry*) override { Cancel(); }

  ExtensionInstallPrompt::DoneCallback done_callback_;
  const std::unique_ptr<InstallPromptData> data_;
  base::ScopedObservation<extensions::ExtensionRegistry,
                          extensions::ExtensionRegistryObserver>
      registry_observation_{this};
};

}  // namespace

bool MaybeShowExtensionInstallDialog(
    ExtensionInstallPromptShowParams& show_params,
    ExtensionInstallPrompt::DoneCallback& done_callback,
    std::unique_ptr<InstallPromptData>& prompt) {
  switch (prompt->type()) {
    case InstallPromptData::EXTENSION_REQUEST_PROMPT:
    case InstallPromptData::EXTENSION_PENDING_REQUEST_PROMPT:
    case InstallPromptData::EXTENSION_PARENT_APPROVAL_PROMPT:
      return false;
    default:
      break;
  }
  if (!prompt->extension() || prompt->requires_parent_permission() ||
      prompt->ShouldWithheldPermissionsOnDialogAccept() ||
      prompt->GetAcceptButtonLabel().empty()) {
    return false;
  }
  content::WebContents* contents = TabFor(show_params);
  if (!contents || !PageModalDialog::CanShow(contents)) {
    return false;
  }
  // As Chromium: the tab that asked comes to the front.
  tabs::TabInterface* tab = tabs::TabInterface::GetFromContents(contents);
  if (!tab->IsActivated()) {
    TabStripModel* strip = tab->GetBrowserWindowInterface()->GetTabStripModel();
    strip->ActivateTabAt(strip->GetIndexOfWebContents(contents));
  }
  PageModalDialog::ShowForTab(std::make_unique<ExtensionInstallCard>(
      contents, show_params.profile(), std::move(done_callback), std::move(prompt)));
  return true;
}

}  // namespace xenon
