// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The Chromium services behind the Xenon toolbar strip, one per browser
// window, all through public Chromium APIs:
//  - page info: PageInfoBubbleView (site security, certificate, permissions,
//    cookies), anchored at the omnibox's security icon;
//  - security level: chrome_security_state::GetSecurityLevel(), refreshed on
//    DidChangeVisibleSecurityState of the active tab;
//  - extensions: ToolbarActionsModel (installed actions, pin state) and one
//    ExtensionActionViewModel per action (icon, run) with a Xenon
//    ExtensionActionDelegate that shows the real ExtensionPopup anchored at
//    the Xenon button;
//  - downloads: the profile's DownloadManager (AllDownloadItemNotifier);
//  - bookmarks: BookmarkModel (star state, bookmark / unbookmark).
//
// Bubbles (page info, extension popups) are views widgets that need a views
// anchor: a zero-size AnchorView child of the BrowserView reports the Xenon
// (AppKit) button's screen rect as its anchor bounds.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_SERVICES_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_SERVICES_H_

#import <AppKit/AppKit.h>

#include <map>
#include <memory>
#include <string>

#include "base/callback_list.h"
#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_anchor_hooks.h"
#include "chrome/browser/ui/toolbar/toolbar_actions_model.h"
#include "components/bookmarks/browser/base_bookmark_model_observer.h"
#include "components/bookmarks/browser/bookmark_model.h"
#include "components/download/content/public/all_download_item_notifier.h"
#include "content/public/browser/web_contents_observer.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/image/image_skia.h"

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

class BrowserWindowInterface;
class ExtensionActionViewModel;
class GURL;

namespace views {
class View;
}

namespace xenon {

class AnchorView;
class XenonIconFactoryHolder;

class ChromiumServices : public ToolbarActionsModel::Observer,
                         public download::AllDownloadItemNotifier::Observer,
                         public bookmarks::BaseBookmarkModelObserver,
                         public content::WebContentsObserver {
 public:
  struct Callbacks {
    // Bookmark or security state of a tab changed.
    base::RepeatingClosure tabs_changed;
    // One tab's page state changed (security state): only that tab is re-read.
    base::RepeatingCallback<void(content::WebContents*)> tab_changed;
    base::RepeatingClosure extensions_changed;
    // Coalesced (at most every 200ms).
    base::RepeatingClosure downloads_changed;
  };

  // Screen rect (DIPs) of the Xenon control a hook-anchored bubble belongs
  // to: |kind| for page info / permission / zoom (the lock) and app menu
  // bubbles, or, when |action_id| is not empty, an extension action's button.
  using AnchorRectProvider =
      base::RepeatingCallback<gfx::Rect(BubbleAnchorKind kind,
                                        const std::string& action_id)>;

  ChromiumServices(BrowserWindowInterface* browser,
                   views::View* browser_view,
                   Callbacks callbacks);
  ChromiumServices(const ChromiumServices&) = delete;
  ChromiumServices& operator=(const ChromiumServices&) = delete;
  ~ChromiumServices() override;

  BrowserWindowInterface* browser() const { return browser_; }

  // Follows the active tab (security state changes, extension icons).
  void SetActiveWebContents(content::WebContents* contents);

  // Security / page info.
  static XNSecurityState SecurityStateFor(content::WebContents* contents);
  // Shows Chromium's page info bubble for |contents| anchored at
  // |screen_rect|. False when there is nothing to show (initial entry).
  bool ShowPageInfo(content::WebContents* contents, const gfx::Rect& screen_rect);

  // Bookmarks.
  bool IsBookmarked(const GURL& url) const;
  void ToggleBookmark(content::WebContents* contents);

  // Extensions.
  NSArray<XNExtensionAction*>* ExtensionActions();
  // The NSImage for |skia|: the cached one while the pixels are unchanged.
  NSImage* CachedExtensionIconFor(const std::string& id,
                                  const gfx::ImageSkia& skia);
  bool RunExtensionAction(const std::string& id, const gfx::Rect& screen_rect);
  void SetExtensionPinned(const std::string& id, bool pinned);
  // Test hook: the action's view model reports a visible popup.
  bool IsExtensionPopupShowing(const std::string& id) const;
  void HideExtensionPopups();

  // Downloads, newest first.
  NSArray<XNDownloadItem*>* Downloads();
  void OpenDownload(const std::string& guid);
  void ShowDownloadInFinder(const std::string& guid);
  void CancelDownload(const std::string& guid);
  // An unfinished download waits for a keep / discard decision, which only
  // Chromium's download bubble offers.
  bool HasDownloadWarning();

  views::View* anchor_view();

  // Anchors for bubbles Chromium opens itself (xenon_anchor_hooks.h): their
  // bounds are asked from |provider| whenever the bubble positions itself, so
  // they follow the window. nullptr until a provider is set.
  void SetAnchorRectProvider(AnchorRectProvider provider);
  views::View* BubbleAnchorViewFor(BubbleAnchorKind kind);
  views::View* ExtensionPopupAnchorViewFor(const std::string& action_id);

 private:
  // ToolbarActionsModel::Observer:
  void OnToolbarActionAdded(const ToolbarActionsModel::ActionId& id) override;
  void OnToolbarActionRemoved(const ToolbarActionsModel::ActionId& id) override;
  void OnToolbarActionUpdated(const ToolbarActionsModel::ActionId& id) override;
  void OnToolbarModelInitialized() override;
  void OnToolbarPinnedActionsChanged() override;
  void OnToolbarActionsModelShutdown() override;

  // download::AllDownloadItemNotifier::Observer:
  void OnDownloadCreated(content::DownloadManager* manager,
                         download::DownloadItem* item) override;
  void OnDownloadUpdated(content::DownloadManager* manager,
                         download::DownloadItem* item) override;
  void OnDownloadRemoved(content::DownloadManager* manager,
                         download::DownloadItem* item) override;

  // bookmarks::BaseBookmarkModelObserver:
  void BookmarkModelChanged() override;
  void BookmarkModelBeingDeleted() override;

  // content::WebContentsObserver:
  void DidChangeVisibleSecurityState() override;

  void SyncExtensionViewModels();
  void ExtensionsChanged();
  void ScheduleDownloadsChanged();
  download::DownloadItem* FindDownload(const std::string& guid);

  raw_ptr<BrowserWindowInterface> browser_;
  Callbacks callbacks_;
  raw_ptr<views::View> browser_view_ = nullptr;
  raw_ptr<AnchorView> anchor_ = nullptr;
  AnchorRectProvider anchor_rect_provider_;
  raw_ptr<AnchorView> location_anchor_ = nullptr;
  raw_ptr<AnchorView> app_menu_anchor_ = nullptr;
  raw_ptr<AnchorView> extension_anchor_ = nullptr;
  std::string extension_anchor_action_id_;

  raw_ptr<ToolbarActionsModel> actions_model_ = nullptr;
  std::map<std::string, std::unique_ptr<ExtensionActionViewModel>>
      action_view_models_;
  std::map<std::string, base::CallbackListSubscription> icon_subscriptions_;
  // Badge-less action icons (Chromium's view model composites the badge into
  // its icon; Xenon draws the badge itself).
  std::map<std::string, std::unique_ptr<XenonIconFactoryHolder>> icon_factories_;
  // The NSImage last handed out per action, with the ImageSkia it came from.
  // Extensions such as Bitwarden call chrome.action.setIcon / setBadgeText
  // on every tab update with the same pixels; a fresh NSImage each time made
  // the toolbar see a "new" icon and redraw the button (a visible blink).
  // An unchanged icon keeps its NSImage (identity = "same icon").
  struct CachedExtensionIcon {
    gfx::ImageSkia skia;
    NSImage* __strong image = nil;
  };
  std::map<std::string, CachedExtensionIcon> extension_icons_;

  std::unique_ptr<download::AllDownloadItemNotifier> download_notifier_;
  bool downloads_update_pending_ = false;

  raw_ptr<bookmarks::BookmarkModel> bookmark_model_ = nullptr;
  base::ScopedObservation<bookmarks::BookmarkModel,
                          bookmarks::BookmarkModelObserver>
      bookmark_observation_{this};
  base::ScopedObservation<ToolbarActionsModel, ToolbarActionsModel::Observer>
      actions_observation_{this};

  base::WeakPtrFactory<ChromiumServices> weak_factory_{this};
};

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_SERVICES_H_
