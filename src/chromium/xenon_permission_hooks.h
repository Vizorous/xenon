// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Xenon hook in the permission prompt factory (CreatePermissionPrompt). Its
// own header (own GN target) because PermissionPrompt::Delegate is a nested
// class that cannot be forward declared.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PERMISSION_HOOKS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PERMISSION_HOOKS_H_

#include <memory>

#include "components/permissions/permission_prompt.h"

namespace content {
class WebContents;
}

namespace xenon {

// Xenon's permission prompt (a glass popover under the lock, a chip in the
// toolbar strip for quiet requests) for |web_contents| in a window with
// Xenon chrome. nullptr for other windows and for request kinds Xenon does
// not draw (pointer / keyboard lock, the page embedded permission element):
// Chromium's factory continues as usual, anchored at Xenon's lock.
std::unique_ptr<permissions::PermissionPrompt> MaybeCreatePermissionPrompt(
    content::WebContents* web_contents,
    permissions::PermissionPrompt::Delegate* delegate);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PERMISSION_HOOKS_H_
