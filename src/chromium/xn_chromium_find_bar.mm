// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_find_bar.h"

#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/find_bar/find_bar_controller.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_find_bar_view.h"
#include "components/find_in_page/find_notification_details.h"
#include "components/find_in_page/find_tab_helper.h"
#include "components/find_in_page/find_types.h"
#include "content/public/browser/web_contents.h"
#include "ui/gfx/geometry/point.h"

namespace xenon {

namespace {

// The shell, only while it shows this Browser's Space: one find bar view
// serves every Space of a window (ShellBound() draws this one again).
XNBrowserWindowController* ControllerOf(BrowserWindowInterface* browser) {
  XenonWindow* window = XenonWindow::FromBrowser(browser);
  return window && window->ShellShowsThis() ? window->controller() : nil;
}

}  // namespace

std::unique_ptr<FindBar> MaybeCreateFindBar(BrowserWindowInterface* browser) {
  if (!XenonWindow::FromBrowser(browser)) {
    return nullptr;
  }
  return std::make_unique<XenonFindBar>(browser);
}

XenonFindBar::XenonFindBar(BrowserWindowInterface* browser)
    : browser_(browser) {
  XenonWindow::FromBrowser(browser)->set_find_bar(this);
}

XenonFindBar::~XenonFindBar() {
  if (XenonWindow* window = XenonWindow::FromBrowser(browser_)) {
    window->set_find_bar(nullptr);
  }
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    if (XNFindBarView* view = c.findBarView) {
      view.onTextChange = nil;
      view.onNext = nil;
      view.onClose = nil;
    }
    [c hideFindBarAnimated:NO];
  }
}

FindBarController* XenonFindBar::GetFindBarController() const {
  return find_bar_controller_;
}

void XenonFindBar::SetFindBarController(FindBarController* controller) {
  find_bar_controller_ = controller;
}

void XenonFindBar::Show(bool animate, bool focus) {
  const bool was_visible = visible_;
  visible_ = true;
  Draw(animate && !was_visible);
  if (focus) {
    SetFocusAndSelection();
  }
  if (!was_visible && find_bar_controller_) {
    find_bar_controller_->OnFindBarVisibilityChanged();
  }
}

void XenonFindBar::ShellBound() {
  if (visible_) {
    Draw(false);
  }
}

void XenonFindBar::Draw(bool animate) {
  XNBrowserWindowController* c = ControllerOf(browser_);
  if (!c) {
    return;
  }
  XNFindBarView* view = [c showFindBarAnimated:animate];
  base::WeakPtr<XenonFindBar> weak = weak_factory_.GetWeakPtr();
  view.onTextChange = ^(NSString* text) {
    if (weak) {
      weak->OnTextChanged(base::SysNSStringToUTF16(text));
    }
  };
  view.onNext = ^(BOOL forward) {
    if (weak) {
      weak->OnNext(forward);
    }
  };
  view.onClose = ^{
    if (weak) {
      weak->OnClose();
    }
  };
  view.text = base::SysUTF16ToNSString(find_text_);
}

void XenonFindBar::Hide(bool animate) {
  if (!visible_) {
    return;
  }
  visible_ = false;
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    [c hideFindBarAnimated:animate];
  }
  if (find_bar_controller_) {
    find_bar_controller_->OnFindBarVisibilityChanged();
  }
}

void XenonFindBar::SetFocusAndSelection() {
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    [c.findBarView focusField];
  }
  SetFindBarIsFocusedOnCurrentTab(true);
}

void XenonFindBar::ClearResults(
    const find_in_page::FindNotificationDetails& results) {
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    [c.findBarView setActiveOrdinal:-1 total:-1];
  }
  match_count_text_.clear();
}

void XenonFindBar::StopAnimation() {}

void XenonFindBar::MoveWindowIfNecessary() {
  // The capsule sits at the page's top right; the match rect (below) moves it
  // away from the active match.
  XNBrowserWindowController* c = ControllerOf(browser_);
  if (!c || !visible_ || !find_bar_controller_ ||
      !find_bar_controller_->web_contents()) {
    return;
  }
  auto* helper = find_in_page::FindTabHelper::FromWebContents(
      find_bar_controller_->web_contents());
  if (!helper || !helper->find_ui_active()) {
    return;
  }
  const gfx::Rect rect = helper->find_result().selection_rect();
  [c setFindBarAvoidRect:NSMakeRect(rect.x(), rect.y(), rect.width(),
                                    rect.height())];
}

void XenonFindBar::SetFindTextAndSelectedRange(
    const std::u16string& find_text,
    const gfx::Range& selected_range) {
  find_text_ = find_text;
  selected_range_ = selected_range;
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    if (XNFindBarView* view = c.findBarView) {
      view.text = base::SysUTF16ToNSString(find_text);
      if (NSTextView* editor = (NSTextView*)view.textField.currentEditor) {
        const NSUInteger length = editor.string.length;
        const NSUInteger start = MIN(selected_range.GetMin(), length);
        const NSUInteger end = MIN(selected_range.GetMax(), length);
        editor.selectedRange = NSMakeRange(start, end - start);
      }
    }
  }
}

std::u16string_view XenonFindBar::GetFindText() const {
  return find_text_;
}

gfx::Range XenonFindBar::GetSelectedRange() const {
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    if (NSTextView* editor = (NSTextView*)c.findBarView.textField.currentEditor) {
      const NSRange range = editor.selectedRange;
      return gfx::Range(range.location, NSMaxRange(range));
    }
  }
  return selected_range_;
}

void XenonFindBar::UpdateUIForFindResult(
    const find_in_page::FindNotificationDetails& result,
    const std::u16string& find_text) {
  XNBrowserWindowController* c = ControllerOf(browser_);
  if (!c) {
    return;
  }
  XNFindBarView* view = c.findBarView;
  // A search driven from elsewhere (Cmd+G with another text, the find
  // pasteboard) changes the text.
  if (!find_text.empty() && find_text != find_text_) {
    find_text_ = find_text;
    view.text = base::SysUTF16ToNSString(find_text);
  }
  const bool valid =
      result.number_of_matches() != -1 && result.active_match_ordinal() != -1;
  if (find_text.empty() || !valid) {
    [view setActiveOrdinal:-1 total:-1];
  } else {
    [view setActiveOrdinal:result.active_match_ordinal()
                     total:result.number_of_matches()];
  }
  MoveWindowIfNecessary();
}

void XenonFindBar::AudibleAlert() {
  ++audible_alerts_;
  NSBeep();
}

bool XenonFindBar::IsFindBarVisible() const {
  return visible_;
}

void XenonFindBar::RestoreSavedFocus() {
  SetFindBarIsFocusedOnCurrentTab(false);
  if (find_bar_controller_ && find_bar_controller_->web_contents()) {
    find_bar_controller_->web_contents()->Focus();
  }
}

bool XenonFindBar::HasGlobalFindPasteboard() const {
  // As Chromium's find bar on macOS: the find text is shared by all tabs
  // through the find pasteboard (FindBarPlatformHelperMac).
  return true;
}

void XenonFindBar::UpdateFindBarForChangedWebContents() {
  MoveWindowIfNecessary();
}

bool XenonFindBar::CanPopulateFromSelectedText() {
  return true;
}

const FindBarTesting* XenonFindBar::GetFindBarTesting() const {
  return this;
}

bool XenonFindBar::HasFocus() const {
  XNBrowserWindowController* c = ControllerOf(browser_);
  return c && c.findBarView.fieldFocused;
}

void XenonFindBar::CloseOverlappingBubbles() {
  // Xenon's bubbles (permission, page info) do not overlap the page's top
  // right corner.
}

views::Widget* XenonFindBar::GetHostWidget() {
  return nullptr;  // Not a widget: a view inside the Xenon host view.
}

bool XenonFindBar::GetFindBarWindowInfo(gfx::Point* position,
                                        bool* fully_visible) const {
  XNBrowserWindowController* c = ControllerOf(browser_);
  XNFindBarView* view = c.findBarView;
  if (!c || !view || !visible_ || !view.window) {
    if (position) {
      *position = gfx::Point();
    }
    if (fully_visible) {
      *fully_visible = false;
    }
    return false;
  }
  const NSRect rect = [view convertRect:view.bounds toView:nil];
  if (position) {
    *position = gfx::Point(rect.origin.x, rect.origin.y);
  }
  if (fully_visible) {
    *fully_visible = view.alphaValue == 1 && !view.hiddenOrHasHiddenAncestor;
  }
  return true;
}

std::u16string_view XenonFindBar::GetFindSelectedText() const {
  selected_text_.clear();
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    if (NSTextView* editor = (NSTextView*)c.findBarView.textField.currentEditor) {
      selected_text_ = base::SysNSStringToUTF16(
          [editor.string substringWithRange:editor.selectedRange]);
    }
  }
  return selected_text_;
}

std::u16string_view XenonFindBar::GetMatchCountText() const {
  match_count_text_.clear();
  if (XNBrowserWindowController* c = ControllerOf(browser_)) {
    match_count_text_ = base::SysNSStringToUTF16(c.findBarView.countText);
  }
  return match_count_text_;
}

int XenonFindBar::GetContentsWidth() const {
  XNBrowserWindowController* c = ControllerOf(browser_);
  return c ? c.findBarView.frame.size.width : 0;
}

size_t XenonFindBar::GetAudibleAlertCount() const {
  return audible_alerts_;
}

void XenonFindBar::OnTextChanged(const std::u16string& text) {
  if (!find_bar_controller_) {
    return;
  }
  find_text_ = text;
  content::WebContents* contents = find_bar_controller_->web_contents();
  if (!contents) {
    return;
  }
  find_bar_controller_->OnUserChangedFindText(text);
  find_in_page::FindTabHelper::FromWebContents(contents)->StartFinding(
      text, /*forward_direction=*/true, /*case_sensitive=*/false,
      /*find_match=*/true);
}

void XenonFindBar::OnNext(bool forward) {
  if (!find_bar_controller_ || find_text_.empty()) {
    return;
  }
  content::WebContents* contents = find_bar_controller_->web_contents();
  if (!contents) {
    return;
  }
  find_in_page::FindTabHelper::FromWebContents(contents)->StartFinding(
      find_text_, forward, /*case_sensitive=*/false, /*find_match=*/true);
}

void XenonFindBar::OnClose() {
  if (find_bar_controller_) {
    find_bar_controller_->EndFindSession(find_in_page::SelectionAction::kKeep,
                                         find_in_page::ResultAction::kKeep);
  }
}

void XenonFindBar::SetFindBarIsFocusedOnCurrentTab(bool focused) {
  if (find_bar_controller_ && find_bar_controller_->web_contents()) {
    find_in_page::FindTabHelper::FromWebContents(
        find_bar_controller_->web_contents())
        ->set_find_ui_focused(focused);
  }
}

}  // namespace xenon
