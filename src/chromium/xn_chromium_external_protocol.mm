// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Xenon's "Open <App>?" prompt: ExternalProtocolDialog
// (chrome/browser/ui/views/external_protocol_dialog.cc) drawn by Xenon. It is
// a security boundary, so it keeps that dialog's behaviour: Cancel is the
// default, Open is input protected, every dismissal is a Cancel, and each
// request resolves exactly once (PageModalDialog).

#import <AppKit/AppKit.h>

#include <memory>
#include <utility>

#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "base/types/optional_util.h"
#include "chrome/browser/external_protocol/external_protocol_handler.h"
#include "chrome/browser/profiles/profile.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xenon_external_protocol_hooks.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_page_modal.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#include "chrome/common/pref_names.h"
#include "chrome/grit/generated_resources.h"
#include "components/prefs/pref_service.h"
#include "components/url_formatter/elide_url.h"
#include "content/public/browser/web_contents.h"
#include "net/base/apple/url_conversions.h"
#include "ui/base/l10n/l10n_util.h"
#include "ui/gfx/text_elider.h"

namespace xenon {

namespace {

// As ExternalProtocolDialog::GetWindowTitle().
constexpr int kMaxCommandCharsToDisplay = 32;

void Launch(base::WeakPtr<content::WebContents> web_contents,
            const GURL& url,
            const std::optional<url::Origin>& origin,
            content::WeakDocumentPtr document,
            bool remember) {
  ExternalProtocolHandler::RecordHandleStateMetrics(
      remember, ExternalProtocolHandler::DONT_BLOCK);
  if (!web_contents) {
    return;
  }
  if (remember) {
    CHECK(origin);
    ExternalProtocolHandler::SetBlockState(
        url.GetScheme(), *origin, ExternalProtocolHandler::DONT_BLOCK,
        Profile::FromBrowserContext(web_contents->GetBrowserContext()));
  }
  ExternalProtocolHandler::LaunchUrlWithoutSecurityCheck(
      url, web_contents.get(), std::move(document));
}

class ExternalProtocolPrompt final : public PageModalDialog {
 public:
  ExternalProtocolPrompt(content::WebContents* web_contents,
                         const GURL& url,
                         const std::u16string& program_name,
                         const std::optional<url::Origin>& initiating_origin,
                         content::WeakDocumentPtr initiator_document)
      : PageModalDialog(web_contents),
        url_(url),
        initiating_origin_(initiating_origin),
        initiator_document_(std::move(initiator_document)) {
    XNPermissionPrompt* prompt = [[XNPermissionPrompt alloc] init];
    std::u16string elided;
    gfx::ElideString(program_name, kMaxCommandCharsToDisplay, &elided);
    prompt.title = base::SysUTF16ToNSString(
        l10n_util::GetStringFUTF16(IDS_EXTERNAL_PROTOCOL_TITLE, elided));
    const std::u16string message =
        !initiating_origin || initiating_origin->opaque()
            ? l10n_util::GetStringUTF16(IDS_EXTERNAL_PROTOCOL_MESSAGE)
            : l10n_util::GetStringFUTF16(
                  IDS_EXTERNAL_PROTOCOL_MESSAGE_WITH_INITIATING_ORIGIN,
                  url_formatter::FormatOriginForSecurityDisplay(
                      *initiating_origin));
    prompt.lines = @[ [XNPermissionLine
        lineWithSymbol:@"arrow.up.forward.app"
                  text:base::SysUTF16ToNSString(message)] ];
    prompt.allowTitle = base::SysUTF16ToNSString(l10n_util::GetStringFUTF16(
        IDS_EXTERNAL_PROTOCOL_OK_BUTTON_TEXT, program_name));
    prompt.blockTitle = base::SysUTF16ToNSString(l10n_util::GetStringUTF16(
        IDS_EXTERNAL_PROTOCOL_CANCEL_BUTTON_TEXT));
    NSURL* ns_url = net::NSURLWithGURL(url);
    NSURL* app = ns_url ? [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:ns_url]
                        : nil;
    if (app.path) {
      prompt.badgeImage = [NSWorkspace.sharedWorkspace iconForFile:app.path];
    }

    Profile* profile =
        Profile::FromBrowserContext(web_contents->GetBrowserContext());
    if (profile->GetPrefs()->GetBoolean(
            prefs::kExternalProtocolDialogShowAlwaysOpenCheckbox) &&
        ExternalProtocolHandler::MayRememberAllowDecisionsForThisOrigin(
            base::OptionalToPtr(initiating_origin))) {
      prompt.checkboxTitle = base::SysUTF16ToNSString(l10n_util::GetStringFUTF16(
          IDS_EXTERNAL_PROTOCOL_CHECKBOX_PER_ORIGIN_TEXT,
          url_formatter::FormatOriginForSecurityDisplay(
              initiating_origin.value(),
              url_formatter::SchemeDisplay::OMIT_CRYPTOGRAPHIC)));
    }

    prompt_ = prompt;
    SetPrompt(prompt);
  }

 private:
  // PageModalDialog:
  base::OnceClosure TakeAccept() override {
    const bool remember = prompt_.checkboxTitle && prompt_.checkboxChecked;
    return base::BindOnce(&Launch, web_contents() ? web_contents()->GetWeakPtr()
                                                  : base::WeakPtr<content::WebContents>(),
                          url_, initiating_origin_, initiator_document_, remember);
  }
  base::OnceClosure TakeCancel() override {
    return base::BindOnce(&ExternalProtocolHandler::RecordHandleStateMetrics,
                          false, ExternalProtocolHandler::BLOCK);
  }

  const GURL url_;
  const std::optional<url::Origin> initiating_origin_;
  const content::WeakDocumentPtr initiator_document_;
  XNPermissionPrompt* __strong prompt_ = nil;
};

}  // namespace

bool MaybeRunExternalProtocolDialog(
    const GURL& url,
    content::WebContents* web_contents,
    const std::optional<url::Origin>& initiating_origin,
    const content::WeakDocumentPtr& initiator_document,
    const std::u16string& program_name) {
  if (!PageModalDialog::CanShow(web_contents)) {
    return false;
  }
  PageModalDialog::ShowForTab(std::make_unique<ExternalProtocolPrompt>(
      web_contents, url, program_name, initiating_origin, initiator_document));
  return true;
}

}  // namespace xenon
