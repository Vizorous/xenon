// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// BrowserViewLayout for normal browser windows when Xenon is enabled. Lays
// out only what belongs inside Xenon's web contents rect (the contents view
// with DevTools, and infobars along its bottom edge) and hides every piece of
// Chromium / Helium chrome: the top container (tab strip, toolbar, omnibox,
// bookmarks bar), vertical tabs, side panels and their backgrounds. Hidden
// views cannot take focus, so keyboard input never lands in Chromium's
// invisible omnibox.
//
// It also attaches the Xenon chrome (xenon::XenonWindow) to the browser's
// NSWindow on the first layout that has a widget, and owns it.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_BROWSER_VIEW_LAYOUT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_BROWSER_VIEW_LAYOUT_H_

#include <memory>

#include "base/memory/raw_ptr.h"
#include "chrome/browser/ui/views/frame/layout/browser_view_layout_impl.h"

class BrowserWindowInterface;

namespace xenon {

class XenonWindow;

class XenonBrowserViewLayout : public BrowserViewLayoutImpl {
 public:
  XenonBrowserViewLayout(std::unique_ptr<BrowserViewLayoutDelegate> delegate,
                         BrowserViewLayoutViews views,
                         BrowserWindowInterface* browser);
  XenonBrowserViewLayout(const XenonBrowserViewLayout&) = delete;
  XenonBrowserViewLayout& operator=(const XenonBrowserViewLayout&) = delete;
  ~XenonBrowserViewLayout() override;

 protected:
  // BrowserViewLayoutImpl:
  gfx::Size GetMinimumSize(const views::View* host) const override;
  ProposedLayout CalculateProposedLayout(
      const BrowserLayoutParams& params) const override;
  gfx::Rect CalculateTopContainerLayout(ProposedLayout& layout,
                                        BrowserLayoutParams params,
                                        bool needs_exclusion) const override;
  void DoPreLayoutComputations(const BrowserLayoutParams& params) override;

 private:
  // Attaches Xenon to the window once the widget has an NSWindow.
  void AttachXenonWindow();
  // Xenon's web contents rect, in BrowserView coordinates.
  gfx::Rect GetContentsBounds() const;

  raw_ptr<BrowserWindowInterface> browser_;
  std::unique_ptr<XenonWindow> window_;
};

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_BROWSER_VIEW_LAYOUT_H_
