// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Peek hooks (Arc-style link peek, chromium/xn_link_peek.h). Declarations
// only, in the light :feature target, so the hooked low-level targets
// (BrowserWebContentsDelegate, the navigation throttles in chrome/browser)
// depend on //base only; the definitions are in the bridge (:chromium).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PEEK_HOOKS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PEEK_HOOKS_H_

#include <memory>

#include "ui/base/window_open_disposition.h"

class BrowserWindowInterface;
class GURL;

namespace content {
class NavigationThrottleRegistry;
class WebContents;
struct OpenURLParams;
}  // namespace content

namespace xenon {

// Hook at the top of BrowserWebContentsDelegate::OpenURLFromTab(). Opens
// |params| in the window's peek instead (shift+click on a link: NEW_WINDOW
// from the page; a pinned or favorite tab opening a new foreground tab) and
// returns the peek's WebContents; otherwise nullptr and Chromium goes on.
content::WebContents* MaybeOpenURLInPeek(BrowserWindowInterface* browser,
                                         content::WebContents* source,
                                         const content::OpenURLParams& params);

// Hook at the top of BrowserWebContentsDelegate::AddNewContents(). Takes
// |new_contents| into the window's peek (target=_blank or window.open() from
// a user gesture in a pinned / favorite tab; shift+click on a target=_blank
// link) and returns true; otherwise false and |new_contents| is untouched.
bool MaybeAddContentsToPeek(BrowserWindowInterface* browser,
                            content::WebContents* source,
                            std::unique_ptr<content::WebContents>& new_contents,
                            const GURL& target_url,
                            WindowOpenDisposition disposition,
                            bool user_gesture);

// Hook in CreateAndAddChromeThrottlesForNavigation(): a main-frame link click
// in a pinned / favorite tab to another site opens in the peek instead.
void MaybeAddPeekNavigationThrottle(content::NavigationThrottleRegistry& registry);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_PEEK_HOOKS_H_
