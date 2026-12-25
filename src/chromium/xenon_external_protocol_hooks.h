// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Xenon hook in ExternalProtocolHandler::RunExternalProtocolDialog (the
// "Open <App>?" dialog). Its own header and GN target, as the permission hook.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_EXTERNAL_PROTOCOL_HOOKS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_EXTERNAL_PROTOCOL_HOOKS_H_

#include <optional>
#include <string>

#include "content/public/browser/weak_document_ptr.h"
#include "url/gurl.h"
#include "url/origin.h"

namespace content {
class WebContents;
}

namespace xenon {

// Asks to open |url| in |program_name| with Xenon's tab-modal glass card, for
// |web_contents| in a window with Xenon chrome. Same choices, prefs, metrics
// and launch path as ExternalProtocolDialog. false: Xenon cannot show it
// (another kind of window, no modal manager); the caller keeps Chromium's.
bool MaybeRunExternalProtocolDialog(
    const GURL& url,
    content::WebContents* web_contents,
    const std::optional<url::Origin>& initiating_origin,
    const content::WeakDocumentPtr& initiator_document,
    const std::u16string& program_name);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_EXTERNAL_PROTOCOL_HOOKS_H_
