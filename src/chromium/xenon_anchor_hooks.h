// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon hooks for bubble anchors and the find bar, kept apart from xenon_hooks.h so the
// low-level views targets that need them (bubble_anchor_util, zoom bubble,
// extensions toolbar) depend only on the light ":feature" target. Declarations
// only (forward declared types); the definitions are in xn_chromium_window.mm.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_ANCHOR_HOOKS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_ANCHOR_HOOKS_H_

#include <memory>
#include <string>

class BrowserWindowInterface;
class FindBar;

namespace gfx {
class NativeWindow;
}

namespace views {
class View;
}

namespace xenon {

enum class BubbleAnchorKind {
  // Page info, permission prompts, zoom, ... : Xenon's lock icon (URL area).
  kLocation,
  // Bubbles Chromium anchors at the app menu button: Xenon's rightmost
  // toolbar button.
  kAppMenu,
};

// A zero-size views anchor whose bounds follow the screen rect of the Xenon
// toolbar control for |kind|, or nullptr when |browser| has no Xenon window
// (Chromium then anchors as usual). Hooks in
// bubble_anchor_util::GetPageInfoAnchorConfiguration() and
// ZoomBubbleManagerViews::GetZoomBubbleAnchor().
views::View* BubbleAnchorView(BrowserWindowInterface* browser,
                              BubbleAnchorKind kind);

// Hook in ExtensionsToolbarDesktop::GetReferenceButtonForPopup(): the anchor
// of extension |action_id|'s popup (its button in the Xenon toolbar strip,
// the puzzle button when the action is not pinned), or nullptr.
views::View* ExtensionPopupAnchorView(BrowserWindowInterface* browser,
                                      const std::string& action_id);

// Hook in BrowserView::CreateFindBar(): Xenon's native find bar for a window
// with Xenon chrome, nullptr otherwise (Chromium's FindBarHost is used).
std::unique_ptr<FindBar> MaybeCreateFindBar(BrowserWindowInterface* browser);

// Hook in BrowserView::GetNativeWindow(): true (and |*window| = the host)
// when |browser| is a Space member living in another Browser's native window
// (feature XenonSharedWindow). Every member then reports the one shared
// NSWindow, so prompts, dialogs and bubbles anchor to it.
bool GetSharedHostNativeWindow(const BrowserWindowInterface* browser,
                               gfx::NativeWindow* window);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XENON_ANCHOR_HOOKS_H_
