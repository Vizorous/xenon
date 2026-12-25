// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// A tab-modal question drawn by Xenon over its page: the external protocol
// prompt and the extension install prompt. These are security boundaries, so
// accepting is input protected, every dismissal is a Cancel, and each request
// resolves exactly once. Tab modality (show / hide with the tab, close with it
// and on cross-site navigation, one dialog at a time, the page takes no input)
// is Chromium's own WebContentsModalDialogManager: this is one of its
// SingleWebContentsDialogManagers.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PAGE_MODAL_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PAGE_MODAL_H_

#import <AppKit/AppKit.h>

#include <memory>

#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "components/web_modal/single_web_contents_dialog_manager.h"

@class XNBrowserWindowController;
@class XNPageModalWatcher;
@class XNPermissionPrompt;
@class XNPermissionPromptView;

namespace content {
class WebContents;
}

namespace xenon {

class PageModalDialog : public web_modal::SingleWebContentsDialogManager {
 public:
  // Whether Xenon can draw a card over |web_contents|: a tab in a window with
  // Xenon chrome that has a modal dialog manager.
  static bool CanShow(content::WebContents* web_contents);
  // Hands |dialog| to the tab's manager, which owns and shows it.
  static void ShowForTab(std::unique_ptr<PageModalDialog> dialog);

  PageModalDialog(const PageModalDialog&) = delete;
  PageModalDialog& operator=(const PageModalDialog&) = delete;
  ~PageModalDialog() override;

  // web_modal::SingleWebContentsDialogManager:
  void Show() override;
  void Hide() override;
  void Close() override;  // Cross-site navigation, the tab closing.
  void Focus() override;
  void Pulse() override {}
  void HostChanged(web_modal::WebContentsModalDialogHost*) override;
  gfx::NativeWindow dialog() override;
  bool IsActive() const override;

 protected:
  // CanShow(web_contents) is true.
  explicit PageModalDialog(content::WebContents* web_contents);

  // What to run once the dialog is gone. It must not use |this|: closing
  // deletes it. Each is asked for at most once, and only one of the two.
  virtual base::OnceClosure TakeAccept() = 0;
  virtual base::OnceClosure TakeCancel() = 0;

  // Sets the card's buttons, dismissal, input protection and place. The
  // subclass fills in the rest of |prompt|.
  void SetPrompt(XNPermissionPrompt* prompt);
  void Cancel();
  bool resolved() const { return resolved_; }
  content::WebContents* web_contents() const { return web_contents_.get(); }

 private:
  void Accept();
  void Update();
  void Detach();
  void Arm();
  bool MayAccept();
  // Resolves the request. Deletes |this|.
  void CloseAndRun(base::OnceClosure result);

  const base::WeakPtr<content::WebContents> web_contents_;
  raw_ptr<web_modal::SingleWebContentsDialogManagerDelegate> delegate_ = nullptr;
  NSWindow* __strong key_window_ = nil;
  XNPermissionPrompt* __strong prompt_ = nil;
  XNPageModalWatcher* __strong watcher_ = nil;
  XNPermissionPromptView* __strong view_ = nil;
  XNBrowserWindowController* __weak controller_ = nil;
  bool shown_ = false;
  bool resolved_ = false;
  bool covered_ = false;
  NSTimeInterval armed_at_ = 0;
  NSTimeInterval last_attempt_ = 0;
  base::WeakPtrFactory<PageModalDialog> weak_factory_{this};
};

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_PAGE_MODAL_H_
