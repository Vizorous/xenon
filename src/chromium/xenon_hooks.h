// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The only Xenon API that Chromium code calls. Each function is one hook in
// patches/xenon/xenon-chromium-hooks.patch; all real logic lives next to this
// file. Plain C++ so .cc files can include it.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_HOOKS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_HOOKS_H_

#include <memory>

class BrowserViewLayout;
class BrowserViewLayoutDelegate;
class BrowserWindowInterface;
struct BrowserViewLayoutViews;

namespace xenon {

// Whether Xenon replaces the browser chrome (base::Feature "XenonUI", on by
// default; `--disable-features=XenonUI` restores the Helium UI).
bool IsEnabled();

// Hook in BrowserViewLayout::CreateLayout(). For a normal tabbed browser
// window with Xenon enabled, returns the Xenon layout (contents only, no
// Chromium chrome), taking |delegate| and |views|. Otherwise returns nullptr
// and leaves both untouched.
std::unique_ptr<BrowserViewLayout> MaybeCreateBrowserViewLayout(
    std::unique_ptr<BrowserViewLayoutDelegate>& delegate,
    BrowserWindowInterface* browser,
    BrowserViewLayoutViews& views);

// Hook in BrowserCommandController::HandleCommandWithDisposition(). Returns
// true when the Xenon window of |browser| handled |command_id| itself (Cmd+T
// opens the command bar, Cmd+W / Ctrl+Tab stay within the current space...).
bool HandleBrowserCommand(BrowserWindowInterface* browser, int command_id);

// Hook in MultiContentsView::ShouldUseRoundedFrame(). True when Xenon draws
// the web contents frame itself: Helium's rounded frame (margin, outline ring,
// rounded top corners) is off, and the Xenon layout sets the contents radii
// (square top under the toolbar strip, rounded bottom).
bool OwnsContentsFrame();

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_HOOKS_H_
