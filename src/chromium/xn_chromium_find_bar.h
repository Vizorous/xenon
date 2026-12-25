// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_FIND_BAR_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_FIND_BAR_H_

#include <string>

#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "chrome/browser/ui/find_bar/find_bar.h"
#include "ui/gfx/range/range.h"

class BrowserWindowInterface;

namespace xenon {

// Chromium's FindBar interface implemented by Xenon's AppKit find bar
// capsule (XNFindBarView, shown by XNBrowserWindowController). Search,
// results and per-tab state stay in FindBarController / FindTabHelper; this
// class only forwards user input to them and results to the view.
class XenonFindBar : public FindBar, public FindBarTesting {
 public:
  explicit XenonFindBar(BrowserWindowInterface* browser);
  XenonFindBar(const XenonFindBar&) = delete;
  XenonFindBar& operator=(const XenonFindBar&) = delete;
  ~XenonFindBar() override;

  // FindBar:
  FindBarController* GetFindBarController() const override;
  void SetFindBarController(FindBarController* find_bar_controller) override;
  void Show(bool animate, bool focus) override;
  void Hide(bool animate) override;
  void SetFocusAndSelection() override;
  void ClearResults(
      const find_in_page::FindNotificationDetails& results) override;
  void StopAnimation() override;
  void MoveWindowIfNecessary() override;
  void SetFindTextAndSelectedRange(const std::u16string& find_text,
                                   const gfx::Range& selected_range) override;
  std::u16string_view GetFindText() const override;
  gfx::Range GetSelectedRange() const override;
  void UpdateUIForFindResult(
      const find_in_page::FindNotificationDetails& result,
      const std::u16string& find_text) override;
  void AudibleAlert() override;
  bool IsFindBarVisible() const override;
  void RestoreSavedFocus() override;
  bool HasGlobalFindPasteboard() const override;
  void UpdateFindBarForChangedWebContents() override;
  bool CanPopulateFromSelectedText() override;
  const FindBarTesting* GetFindBarTesting() const override;
  bool HasFocus() const override;
  void CloseOverlappingBubbles() override;
  bool IsMatchCase() const override;
  void SetMatchCase(bool match_case) override;
  views::Widget* GetHostWidget() override;

  // FindBarTesting:
  bool GetFindBarWindowInfo(gfx::Point* position,
                            bool* fully_visible) const override;
  std::u16string_view GetFindSelectedText() const override;
  std::u16string_view GetMatchCountText() const override;
  int GetContentsWidth() const override;
  size_t GetAudibleAlertCount() const override;

  // The window's shell now shows this Browser's Space: an open find bar is
  // drawn again.
  void ShellBound();

 private:
  // Draws the find bar in the shell when it shows this Browser's Space.
  void Draw(bool animate);
  void OnTextChanged(const std::u16string& text);
  void OnNext(bool forward);
  void OnClose();
  void SetFindBarIsFocusedOnCurrentTab(bool focused);

  raw_ptr<BrowserWindowInterface> browser_;
  raw_ptr<FindBarController> find_bar_controller_ = nullptr;
  std::u16string find_text_;
  gfx::Range selected_range_;
  mutable std::u16string selected_text_;
  mutable std::u16string match_count_text_;
  bool visible_ = false;
  bool match_case_ = false;  // No control in Xenon's bar: stays false.
  size_t audible_alerts_ = 0;
  base::WeakPtrFactory<XenonFindBar> weak_factory_{this};
};

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_FIND_BAR_H_
