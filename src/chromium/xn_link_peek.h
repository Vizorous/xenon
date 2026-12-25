// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Peek (Arc-style): a link opened in a large card over the current page
// instead of a tab (xn_link_peek_view.h draws it). One per Browser (a Xenon
// window shows one Space's Browser at a time; a peek stays with its Space).
// It belongs to the tab it was opened from: on any other tab the card and its
// background effects (dim, contraction, blur) are gone and that tab shows
// normally; the peek comes back when its tab is active again.
//
// The page is a real tab that is not in the tab strip yet: a tabs::TabModel
// made for this Browser's TabStripModel (so every tab feature: history, find,
// permissions, downloads, context menus, zoom...) but never inserted until it
// is promoted ("Open in New Tab": InsertDetachedTabAt, same WebContents, no
// reload). Its WebContentsDelegate is this class: in-page navigation stays in
// the peek, new tabs / windows / keyboard shortcuts go to the Browser.
// Closing (the X, Cmd+W, the Browser going away) destroys the WebContents.
//
// Its NSView lives in the card (XNLinkPeekView contentView, in a rounded
// container), above the Xenon chrome: Chromium judges every mouse event by
// [contentView hitTest:], which reaches it there, and finds its widget by the
// container's owner mark (xenon::SharedWindowSetViewOwner).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_LINK_PEEK_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_LINK_PEEK_H_

#import <AppKit/AppKit.h>

#include <memory>

#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "content/public/browser/web_contents_delegate.h"
#include "content/public/browser/web_contents_observer.h"
#include "ui/base/page_transition_types.h"
#include "url/gurl.h"

class BrowserWindowInterface;
@class XNLinkPeekView;

namespace tabs {
class TabModel;
}

namespace xenon {

class LinkPeek : public content::WebContentsDelegate,
                 public content::WebContentsObserver,
                 public TabStripModelObserver {
 public:
  LinkPeek(const LinkPeek&) = delete;
  LinkPeek& operator=(const LinkPeek&) = delete;
  ~LinkPeek() override;

  // The open peek of |browser| while its opener tab is the active one, or
  // nullptr.
  static LinkPeek* ForBrowser(const BrowserWindowInterface* browser);
  // The peek whose page is |contents|, or nullptr.
  static LinkPeek* ForContents(const content::WebContents* contents);
  // Opens |params| in |browser|'s peek; an open peek navigates instead.
  static LinkPeek* OpenURL(BrowserWindowInterface* browser,
                           const content::OpenURLParams& params);
  // Takes |contents| (a new window of a page: opener kept) into the peek. An
  // open peek navigates to |target_url| instead (|contents| is dropped)
  // unless that is empty.
  static LinkPeek* Adopt(BrowserWindowInterface* browser,
                         std::unique_ptr<content::WebContents> contents,
                         const GURL& target_url);
  // |browser| is going away: its peek is destroyed now.
  static void DestroyFor(const BrowserWindowInterface* browser);
  // Live peeks (tests: X destroys).
  static int LiveCount();

  // Page pinned / favorite in its Xenon window (the triggers' test).
  static bool IsPinnedOrFavorite(content::WebContents* contents);

  content::WebContents* contents() const { return contents_; }
  BrowserWindowInterface* browser() const { return browser_; }
  XNLinkPeekView* view() const { return view_; }

  void Navigate(const GURL& url, ui::PageTransition transition);
  // X / Cmd+W: hides now, destroys the page right after.
  void Close();
  // Open in New Tab: the same WebContents becomes the active tab of the
  // Space.
  void Promote();
  // The shell was bound to this Browser's engine again: show the card.
  void ShellBound();
  // Commands while the peek is open (Cmd+W, back / forward / reload, find,
  // copy URL). True when handled.
  bool HandleCommand(int command_id);

  // content::WebContentsDelegate:
  content::WebContents* OpenURLFromTab(
      content::WebContents* source,
      const content::OpenURLParams& params,
      base::OnceCallback<void(content::NavigationHandle&)>
          navigation_handle_callback) override;
  content::WebContents* AddNewContents(
      content::WebContents* source,
      std::unique_ptr<content::WebContents> new_contents,
      const GURL& target_url,
      WindowOpenDisposition disposition,
      const blink::mojom::WindowFeatures& window_features,
      bool user_gesture,
      bool* was_blocked) override;
  void NavigationStateChanged(content::WebContents* source,
                              content::InvalidateTypes changed_flags) override;
  void LoadingStateChanged(content::WebContents* source,
                           bool should_show_loading_ui) override;
  void CloseContents(content::WebContents* source) override;
  void ActivateContents(content::WebContents* contents) override;
  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents* source,
      const input::NativeWebKeyboardEvent& event) override;
  bool HandleKeyboardEvent(content::WebContents* source,
                           const input::NativeWebKeyboardEvent& event) override;
  content::JavaScriptDialogManager* GetJavaScriptDialogManager(
      content::WebContents* source) override;
  void RunFileChooser(content::RenderFrameHost* render_frame_host,
                      scoped_refptr<content::FileSelectListener> listener,
                      const blink::mojom::FileChooserParams& params) override;
  void EnumerateDirectory(content::WebContents* web_contents,
                          scoped_refptr<content::FileSelectListener> listener,
                          const base::FilePath& path) override;
  void RequestMediaAccessPermission(
      content::WebContents* web_contents,
      const content::MediaStreamRequest& request,
      content::MediaResponseCallback callback) override;
  bool CheckMediaAccessPermission(content::RenderFrameHost* render_frame_host,
                                  const url::Origin& security_origin,
                                  blink::mojom::MediaStreamType type) override;
  void BeforeUnloadFired(content::WebContents* tab,
                         bool proceed,
                         bool* proceed_to_fire_unload) override;

  // content::WebContentsObserver:
  using content::WebContentsObserver::BeforeUnloadFired;
  void TitleWasSet(content::NavigationEntry* entry) override;
  void DidFinishNavigation(content::NavigationHandle* handle) override;
  void DidFirstVisuallyNonEmptyPaint() override;
  void DidStopLoading() override;
  void PrimaryMainFrameRenderProcessGone(
      base::TerminationStatus status) override;

  // TabStripModelObserver:
  void OnTabStripModelChanged(
      TabStripModel* tab_strip_model,
      const TabStripModelChange& change,
      const TabStripSelectionChange& selection) override;
  void OnTabStripModelDestroyed(TabStripModel* tab_strip_model) override;

 private:
  LinkPeek(BrowserWindowInterface* browser,
           std::unique_ptr<content::WebContents> contents);

  static LinkPeek* Create(BrowserWindowInterface* browser,
                          std::unique_ptr<content::WebContents> contents);
  static LinkPeek* Reusable(BrowserWindowInterface* browser);
  void DeleteAfterClose(bool animated);
  // |browser|'s live peek whichever tab is active (a hidden one too).
  static LinkPeek* Existing(const BrowserWindowInterface* browser);
  // The tab it was opened from is the active tab.
  bool OnOpenerTab() const;
  // Another tab became active: off screen until its tab is back.
  void Hide();
  void Show(bool animated);
  void UpdateView();
  void DetachPageView();
  // Find bar: on the peek while it is open, back to the active tab after.
  void RouteFindBar(bool to_peek);
  content::WebContentsDelegate* BrowserDelegate() const;

  raw_ptr<BrowserWindowInterface> browser_;
  std::unique_ptr<tabs::TabModel> tab_;
  raw_ptr<content::WebContents> contents_;
  // The tab it was opened from (the active tab when it was made).
  base::WeakPtr<content::WebContents> opener_;
  XNLinkPeekView* __strong view_ = nil;
  // Frosted glass under the page until it has painted, then the page fades in.
  NSView* __strong glass_ = nil;
  void RevealPage();
  bool closing_ = false;
  bool find_routed_ = false;
  base::WeakPtrFactory<LinkPeek> weak_factory_{this};
};

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_LINK_PEEK_H_
