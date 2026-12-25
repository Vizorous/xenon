// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_services.h"

#include <algorithm>
#include <utility>
#include <vector>

#include "base/location.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/bookmarks/bookmark_model_factory.h"
#include "chrome/browser/extensions/extension_view_host.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ssl/chrome_security_state_util.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/color/chrome_color_id.h"
#include "chrome/browser/ui/extensions/extension_action_delegate.h"
#include "components/sessions/content/session_tab_helper.h"
#include "extensions/browser/extension_action.h"
#include "extensions/browser/extension_action_icon_factory.h"
#include "extensions/browser/extension_action_manager.h"
#include "ui/color/color_provider.h"
#include "ui/gfx/color_utils.h"
#include "skia/ext/skia_utils_mac.h"
#include "chrome/browser/ui/extensions/extension_action_view_model.h"
#include "chrome/browser/ui/extensions/extension_popup_types.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/toolbar/toolbar_action_view_model.h"
#include "chrome/browser/ui/views/extensions/extension_popup.h"
#include "chrome/browser/ui/views/page_info/page_info_bubble_specification.h"
#include "chrome/browser/ui/views/page_info/page_info_bubble_view.h"
#include "components/bookmarks/browser/bookmark_utils.h"
#include "components/download/public/common/download_item.h"
#include "components/security_state/core/security_state.h"
#include "content/public/browser/download_manager.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/extension_host_observer.h"
#include "extensions/common/constants.h"
#include "ui/base/base_window.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/base/models/image_model.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "ui/gfx/skia_util.h"
#include "ui/views/bubble/bubble_anchor.h"
#include "ui/views/bubble/bubble_border.h"
#include "ui/views/bubble/bubble_dialog_delegate_view.h"
#include "ui/views/view.h"
#include "ui/views/view_class_properties.h"
#include "ui/views/widget/widget.h"
#include "url/gurl.h"

namespace xenon {

// Zero-size child of the BrowserView whose anchor bounds are the screen rect
// of the Xenon (AppKit) button a bubble belongs to.
class AnchorView : public views::View {
  METADATA_HEADER(AnchorView, views::View)

 public:
  AnchorView() {
    SetProperty(views::kViewIgnoredByLayoutKey, true);
    SetBounds(0, 0, 0, 0);
  }
  void set_screen_rect(const gfx::Rect& rect) { screen_rect_ = rect; }
  // Bounds asked on demand (follows the Xenon control as the window moves).
  void set_rect_provider(base::RepeatingCallback<gfx::Rect()> provider) {
    provider_ = std::move(provider);
  }
  gfx::Rect GetAnchorBoundsInScreen() const override {
    return provider_ ? provider_.Run() : screen_rect_;
  }

 private:
  gfx::Rect screen_rect_;
  base::RepeatingCallback<gfx::Rect()> provider_;
};

BEGIN_METADATA(AnchorView)
END_METADATA

// Owns an ExtensionActionIconFactory for one action: the action's icon for a
// tab without the badge, refreshed (async icon loads) through |on_update|.
class XenonIconFactoryHolder
    : public extensions::ExtensionActionIconFactory::Observer {
 public:
  XenonIconFactoryHolder(const extensions::Extension* extension,
                         extensions::ExtensionAction* action,
                         base::RepeatingClosure on_update)
      : extension_(extension),
        action_(action),
        factory_(std::make_unique<extensions::ExtensionActionIconFactory>(
            extension, action, this)),
        on_update_(std::move(on_update)) {}
  ~XenonIconFactoryHolder() override = default;

  // extensions::ExtensionActionIconFactory::Observer:
  void OnIconUpdated() override {
    icon_loaded_ = true;
    on_update_.Run();
  }

  // The factory keeps the first default icon it returns. The icon loads
  // asynchronously, so that first one can be the blank image (or, for a packed
  // extension, the placeholder that replaces a blank image). A new factory
  // after each load picks up the real icon. Call only after Matches().
  gfx::Image GetIcon(int tab_id) {
    if (icon_loaded_) {
      icon_loaded_ = false;
      factory_ = std::make_unique<extensions::ExtensionActionIconFactory>(
          extension_, action_, this);
    }
    return factory_->GetIcon(tab_id);
  }
  bool Matches(const extensions::Extension* extension,
               const extensions::ExtensionAction* action) const {
    return extension_ == extension && action_ == action;
  }

 private:
  raw_ptr<const extensions::Extension, DanglingUntriaged> extension_;
  raw_ptr<extensions::ExtensionAction, DanglingUntriaged> action_;
  std::unique_ptr<extensions::ExtensionActionIconFactory> factory_;
  bool icon_loaded_ = false;
  base::RepeatingClosure on_update_;
};

namespace {

constexpr base::TimeDelta kDownloadsCoalesce = base::Milliseconds(200);
constexpr size_t kMaxDownloads = 20;

// Shows extension popups (ExtensionPopup, a views bubble) anchored at the
// Xenon button that ran the action; no keyboard shortcuts (Chromium's own,
// hidden extensions container keeps those).
class XenonExtensionActionDelegate : public ExtensionActionDelegate,
                                     public extensions::ExtensionHostObserver {
 public:
  explicit XenonExtensionActionDelegate(ChromiumServices* services)
      : services_(services) {}
  ~XenonExtensionActionDelegate() override = default;

  // ExtensionActionDelegate:
  void AttachToModel(ExtensionActionViewModel* model) override {
    model_ = model;
  }
  void DetachFromModel() override { model_ = nullptr; }
  void RegisterCommand() override {}
  void UnregisterCommand() override {}
  bool IsShowingPopup() const override { return popup_host_ != nullptr; }
  void HidePopup() override {
    if (!popup_host_) {
      return;
    }
    if (has_opened_popup_) {
      popup_host_->Close();
    }
    if (popup_host_) {
      OnPopupClosed();
    }
  }
  gfx::NativeView GetPopupNativeViewForTesting() override {
    return gfx::NativeView();
  }
  void TriggerPopup(std::unique_ptr<extensions::ExtensionViewHost> host,
                    PopupShowAction show_action,
                    bool by_user,
                    ShowPopupCallback callback) override {
    // One popup at a time.
    services_->HideExtensionPopups();
    popup_host_ = host.get();
    popup_host_observation_.Observe(popup_host_.get());
    has_opened_popup_ = true;
    ExtensionPopup::ShowPopup(services_->browser(), std::move(host),
                              views::BubbleAnchor(services_->anchor_view()),
                              views::BubbleBorder::TOP_RIGHT, show_action,
                              std::move(callback));
  }
  void ShowContextMenuAsFallback() override {}
  void CloseExtensionsMenuIfOpen() override {}
  content::WebContents* GetActiveWebContents() const override {
    return services_->browser()->GetTabStripModel()->GetActiveWebContents();
  }

  // extensions::ExtensionHostObserver:
  void OnExtensionHostDestroyed(extensions::ExtensionHost* host) override {
    OnPopupClosed();
  }

 private:
  void OnPopupClosed() {
    popup_host_observation_.Reset();
    popup_host_ = nullptr;
    has_opened_popup_ = false;
  }

  raw_ptr<ChromiumServices> services_;
  raw_ptr<ExtensionActionViewModel> model_ = nullptr;
  raw_ptr<extensions::ExtensionViewHost> popup_host_ = nullptr;
  bool has_opened_popup_ = false;
  base::ScopedObservation<extensions::ExtensionHost,
                          extensions::ExtensionHostObserver>
      popup_host_observation_{this};
};

}  // namespace

ChromiumServices::ChromiumServices(BrowserWindowInterface* browser,
                                   views::View* browser_view,
                                   Callbacks callbacks)
    : browser_(browser),
      callbacks_(std::move(callbacks)),
      browser_view_(browser_view) {
  anchor_ = browser_view->AddChildView(std::make_unique<AnchorView>());
  Profile* profile = browser->GetProfile();

  if ((actions_model_ = ToolbarActionsModel::Get(profile))) {
    actions_observation_.Observe(actions_model_.get());
    SyncExtensionViewModels();
  }
  if (content::DownloadManager* manager = profile->GetDownloadManager()) {
    download_notifier_ =
        std::make_unique<download::AllDownloadItemNotifier>(manager, this);
  }
  if ((bookmark_model_ = BookmarkModelFactory::GetForBrowserContext(profile))) {
    bookmark_observation_.Observe(bookmark_model_.get());
  }
}

ChromiumServices::~ChromiumServices() {
  HideExtensionPopups();
  icon_subscriptions_.clear();
  icon_factories_.clear();
  extension_icons_.clear();
  action_view_models_.clear();
  if (anchor_ && anchor_->parent()) {
    anchor_->parent()->RemoveChildViewT(anchor_.get());
  }
  for (AnchorView* extra :
       {location_anchor_.get(), app_menu_anchor_.get(),
        extension_anchor_.get()}) {
    if (extra && extra->parent()) {
      extra->parent()->RemoveChildViewT(extra);
    }
  }
  location_anchor_ = nullptr;
  app_menu_anchor_ = nullptr;
  extension_anchor_ = nullptr;
  anchor_ = nullptr;
}

views::View* ChromiumServices::anchor_view() {
  return anchor_;
}

void ChromiumServices::SetAnchorRectProvider(AnchorRectProvider provider) {
  anchor_rect_provider_ = std::move(provider);
}

views::View* ChromiumServices::BubbleAnchorViewFor(BubbleAnchorKind kind) {
  if (!anchor_rect_provider_ || !browser_view_) {
    return nullptr;
  }
  raw_ptr<AnchorView>& slot = kind == BubbleAnchorKind::kAppMenu
                                  ? app_menu_anchor_
                                  : location_anchor_;
  if (!slot) {
    slot = browser_view_->AddChildView(std::make_unique<AnchorView>());
    slot->set_rect_provider(base::BindRepeating(
        [](base::WeakPtr<ChromiumServices> self, BubbleAnchorKind kind) {
          return self ? self->anchor_rect_provider_.Run(kind, std::string())
                      : gfx::Rect();
        },
        weak_factory_.GetWeakPtr(), kind));
  }
  return slot;
}

views::View* ChromiumServices::ExtensionPopupAnchorViewFor(
    const std::string& action_id) {
  if (!anchor_rect_provider_ || !browser_view_) {
    return nullptr;
  }
  extension_anchor_action_id_ = action_id;
  if (!extension_anchor_) {
    extension_anchor_ =
        browser_view_->AddChildView(std::make_unique<AnchorView>());
    extension_anchor_->set_rect_provider(base::BindRepeating(
        [](base::WeakPtr<ChromiumServices> self) {
          return self ? self->anchor_rect_provider_.Run(
                            BubbleAnchorKind::kAppMenu,
                            self->extension_anchor_action_id_)
                      : gfx::Rect();
        },
        weak_factory_.GetWeakPtr()));
  }
  return extension_anchor_;
}

void ChromiumServices::SetActiveWebContents(content::WebContents* contents) {
  if (web_contents() == contents) {
    return;
  }
  Observe(contents);
  // Action icons / titles depend on the tab.
  ExtensionsChanged();
}

void ChromiumServices::DidChangeVisibleSecurityState() {
  if (callbacks_.tab_changed) {
    callbacks_.tab_changed.Run(web_contents());
  } else {
    callbacks_.tabs_changed.Run();
  }
}

#pragma mark Security / page info

// static
XNSecurityState ChromiumServices::SecurityStateFor(
    content::WebContents* contents) {
  switch (chrome_security_state::GetSecurityLevel(contents)) {
    case security_state::SECURE:
      return XNSecurityStateSecure;
    case security_state::WARNING:
      return XNSecurityStateWarning;
    case security_state::DANGEROUS:
      return XNSecurityStateDangerous;
    default:
      return XNSecurityStateNeutral;
  }
}

bool ChromiumServices::ShowPageInfo(content::WebContents* contents,
                                    const gfx::Rect& screen_rect) {
  if (!contents || !anchor_) {
    return false;
  }
  content::NavigationEntry* entry =
      contents->GetController().GetVisibleEntry();
  if (!entry || entry->IsInitialEntry()) {
    return false;
  }
  anchor_->set_screen_rect(screen_rect);
  PageInfoBubbleSpecification::Builder builder(
      views::BubbleAnchor(anchor_.get()),
      browser_->GetWindow()->GetNativeWindow(), contents,
      entry->GetVirtualURL());
  views::BubbleDialogDelegateView* bubble =
      PageInfoBubbleView::CreatePageInfoBubble(builder.Build());
  bubble->SetArrow(views::BubbleBorder::TOP_LEFT);
  bubble->GetWidget()->Show();
  return true;
}

#pragma mark Bookmarks

bool ChromiumServices::IsBookmarked(const GURL& url) const {
  return bookmark_model_ && bookmark_model_->loaded() &&
         bookmark_model_->IsBookmarked(url);
}

void ChromiumServices::ToggleBookmark(content::WebContents* contents) {
  if (!contents || !bookmark_model_ || !bookmark_model_->loaded()) {
    return;
  }
  const GURL url = contents->GetLastCommittedURL();
  if (!url.is_valid()) {
    return;
  }
  if (bookmark_model_->IsBookmarked(url)) {
    bookmarks::RemoveAllBookmarks(bookmark_model_, url, FROM_HERE);
  } else {
    bookmarks::AddIfNotBookmarked(bookmark_model_, url, contents->GetTitle());
  }
}

void ChromiumServices::BookmarkModelChanged() {
  callbacks_.tabs_changed.Run();
}

void ChromiumServices::BookmarkModelBeingDeleted() {
  bookmark_observation_.Reset();
  bookmark_model_ = nullptr;
}

#pragma mark Extensions

void ChromiumServices::SyncExtensionViewModels() {
  if (!actions_model_ || !actions_model_->actions_initialized()) {
    return;
  }
  const auto& ids = actions_model_->action_ids();
  for (auto it = action_view_models_.begin(); it != action_view_models_.end();) {
    if (!ids.contains(it->first)) {
      it->second->HidePopup();
      icon_subscriptions_.erase(it->first);
      icon_factories_.erase(it->first);
      extension_icons_.erase(it->first);
      it = action_view_models_.erase(it);
    } else {
      ++it;
    }
  }
  for (const auto& id : ids) {
    if (action_view_models_.contains(id)) {
      continue;
    }
    std::unique_ptr<ExtensionActionViewModel> vm =
        ExtensionActionViewModel::Create(
            id, browser_, std::make_unique<XenonExtensionActionDelegate>(this));
    if (!vm) {
      continue;
    }
    icon_subscriptions_[id] = vm->RegisterIconUpdateObserver(base::BindRepeating(
        &ChromiumServices::ExtensionsChanged, weak_factory_.GetWeakPtr()));
    action_view_models_[id] = std::move(vm);
  }
}

void ChromiumServices::ExtensionsChanged() {
  callbacks_.extensions_changed.Run();
}

void ChromiumServices::OnToolbarActionAdded(
    const ToolbarActionsModel::ActionId& id) {
  SyncExtensionViewModels();
  ExtensionsChanged();
}

void ChromiumServices::OnToolbarActionRemoved(
    const ToolbarActionsModel::ActionId& id) {
  SyncExtensionViewModels();
  ExtensionsChanged();
}

void ChromiumServices::OnToolbarActionUpdated(
    const ToolbarActionsModel::ActionId& id) {
  ExtensionsChanged();
}

void ChromiumServices::OnToolbarModelInitialized() {
  SyncExtensionViewModels();
  ExtensionsChanged();
}

void ChromiumServices::OnToolbarPinnedActionsChanged() {
  ExtensionsChanged();
}

void ChromiumServices::OnToolbarActionsModelShutdown() {
  HideExtensionPopups();
  icon_subscriptions_.clear();
  icon_factories_.clear();
  extension_icons_.clear();
  action_view_models_.clear();
  actions_observation_.Reset();
  actions_model_ = nullptr;
}

namespace {
// Whether two icons have the same pixels at every scale either has.
bool SameIconPixels(const gfx::ImageSkia& a, const gfx::ImageSkia& b) {
  const std::vector<gfx::ImageSkiaRep> ra = a.image_reps();
  const std::vector<gfx::ImageSkiaRep> rb = b.image_reps();
  if (ra.empty() || ra.size() != rb.size() || a.size() != b.size()) {
    return false;
  }
  for (const gfx::ImageSkiaRep& rep : ra) {
    auto match = std::ranges::find_if(rb, [&](const gfx::ImageSkiaRep& other) {
      return other.scale() == rep.scale();
    });
    if (match == rb.end() || rep.is_null() || match->is_null() ||
        !gfx::BitmapsAreEqual(rep.GetBitmap(), match->GetBitmap())) {
      return false;
    }
  }
  return true;
}
}  // namespace

NSImage* ChromiumServices::CachedExtensionIconFor(const std::string& id,
                                                  const gfx::ImageSkia& skia) {
  CachedExtensionIcon& cached = extension_icons_[id];
  if (cached.image && SameIconPixels(cached.skia, skia)) {
    return cached.image;
  }
  // A copy with its own storage: Chromium puts the loaded icon into the same
  // storage that held the blank one, which would make the two look equal.
  cached.skia = skia.DeepCopy();
  cached.image = gfx::Image(skia).ToNSImage();
  return cached.image;
}

NSArray<XNExtensionAction*>* ChromiumServices::ExtensionActions() {
  NSMutableArray<XNExtensionAction*>* pinned = [NSMutableArray array];
  NSMutableArray<XNExtensionAction*>* rest = [NSMutableArray array];
  if (!actions_model_ || !browser_) {
    return pinned;
  }
  TabStripModel* tab_strip = browser_->GetTabStripModel();
  content::WebContents* contents =
      tab_strip ? tab_strip->GetActiveWebContents() : nullptr;
  auto make = [&](const std::string& id) -> XNExtensionAction* {
    auto it = action_view_models_.find(id);
    if (it == action_view_models_.end() || !it->second) {
      return nil;
    }
    ExtensionActionViewModel* vm = it->second.get();
    // Unloaded / not enabled any more (the notification and this call are
    // separated by a dispatch_async): not listed.
    const extensions::Extension* extension = vm->GetExtension();
    if (!extension) {
      icon_factories_.erase(id);
      extension_icons_.erase(id);
      return nil;
    }
    XNExtensionAction* action = [[XNExtensionAction alloc] init];
    action.identifier = base::SysUTF8ToNSString(id);
    action.name = base::SysUTF16ToNSString(vm->GetActionName());
    action.pinned = actions_model_->IsActionPinned(id);
    if (!contents) {
      return action;
    }
    action.disabled = !vm->IsEnabled(contents);
    // The icon without Chromium's baked-in badge (Xenon draws its own, from
    // the action's badge text and colours). Never IconWithBadgeImageSource.
    extensions::ExtensionAction* ext_action =
        extensions::ExtensionActionManager::Get(browser_->GetProfile())
            ->GetExtensionAction(*extension);
    if (!ext_action) {
      return action;
    }
    // -1 (no tab id) is the action's default tab id: its default state.
    int tab_id = sessions::SessionTabHelper::IdForTab(contents).id();
    if (tab_id < 0) {
      tab_id = extensions::ExtensionAction::kDefaultTabId;
    }
    std::unique_ptr<XenonIconFactoryHolder>& holder = icon_factories_[id];
    if (holder && !holder->Matches(extension, ext_action)) {
      holder.reset();  // The extension was reloaded.
    }
    if (!holder) {
      holder = std::make_unique<XenonIconFactoryHolder>(
          extension, ext_action,
          base::BindRepeating(&ChromiumServices::ExtensionsChanged,
                              weak_factory_.GetWeakPtr()));
    }
    gfx::Image icon = holder->GetIcon(tab_id);
    if (!icon.IsEmpty()) {
      gfx::ImageSkia skia = icon.AsImageSkia();
      if (!skia.isNull()) {
        skia.EnsureRepsForSupportedScales();
        action.icon = CachedExtensionIconFor(id, skia);
      }
    }
    std::string text = ext_action->GetDisplayBadgeText(tab_id);
    if (!text.empty()) {
      // As Chromium: a transparent background / text colour means the
      // default background and a maximum-contrast text colour.
      SkColor bg = ext_action->GetBadgeBackgroundColor(tab_id);
      SkColor fg = ext_action->GetBadgeTextColor(tab_id);
      if (SkColorGetA(bg) == SK_AlphaTRANSPARENT) {
        bg = contents->GetColorProvider().GetColor(
            kColorExtensionIconBadgeBackgroundDefault);
      }
      bg = SkColorSetA(bg, SK_AlphaOPAQUE);
      if (SkColorGetA(fg) == SK_AlphaTRANSPARENT) {
        fg = color_utils::GetColorWithMaxContrast(bg);
      }
      action.badgeText = base::SysUTF8ToNSString(text);
      action.badgeBackgroundColor = skia::SkColorToSRGBNSColor(bg);
      action.badgeTextColor = skia::SkColorToSRGBNSColor(fg);
    }
    return action;
  };
  for (const auto& id : actions_model_->pinned_action_ids()) {
    if (XNExtensionAction* a = make(id)) {
      [pinned addObject:a];
    }
  }
  for (const auto& id : actions_model_->action_ids()) {
    if (actions_model_->IsActionPinned(id)) {
      continue;
    }
    if (XNExtensionAction* a = make(id)) {
      [rest addObject:a];
    }
  }
  [rest sortUsingComparator:^NSComparisonResult(XNExtensionAction* a,
                                                XNExtensionAction* b) {
    return [a.name localizedCaseInsensitiveCompare:b.name];
  }];
  [pinned addObjectsFromArray:rest];
  return pinned;
}

bool ChromiumServices::RunExtensionAction(const std::string& id,
                                          const gfx::Rect& screen_rect) {
  auto it = action_view_models_.find(id);
  if (it == action_view_models_.end() || !anchor_) {
    return false;
  }
  anchor_->set_screen_rect(screen_rect);
  it->second->ExecuteUserAction(
      ToolbarActionViewModel::InvocationSource::kToolbarButton);
  return true;
}

void ChromiumServices::SetExtensionPinned(const std::string& id, bool pinned) {
  if (actions_model_ && actions_model_->HasAction(id)) {
    actions_model_->SetActionVisibility(id, pinned);
  }
}

bool ChromiumServices::IsExtensionPopupShowing(const std::string& id) const {
  auto it = action_view_models_.find(id);
  return it != action_view_models_.end() && it->second->IsShowingPopup();
}

void ChromiumServices::HideExtensionPopups() {
  for (auto& [id, vm] : action_view_models_) {
    if (vm->IsShowingPopup()) {
      vm->HidePopup();
    }
  }
}

#pragma mark Downloads

void ChromiumServices::OnDownloadCreated(content::DownloadManager* manager,
                                         download::DownloadItem* item) {
  ScheduleDownloadsChanged();
}

void ChromiumServices::OnDownloadUpdated(content::DownloadManager* manager,
                                         download::DownloadItem* item) {
  ScheduleDownloadsChanged();
}

void ChromiumServices::OnDownloadRemoved(content::DownloadManager* manager,
                                         download::DownloadItem* item) {
  ScheduleDownloadsChanged();
}

void ChromiumServices::ScheduleDownloadsChanged() {
  if (downloads_update_pending_) {
    return;
  }
  downloads_update_pending_ = true;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<ChromiumServices> self) {
            if (self) {
              self->downloads_update_pending_ = false;
              self->callbacks_.downloads_changed.Run();
            }
          },
          weak_factory_.GetWeakPtr()),
      kDownloadsCoalesce);
}

NSArray<XNDownloadItem*>* ChromiumServices::Downloads() {
  NSMutableArray<XNDownloadItem*>* out = [NSMutableArray array];
  content::DownloadManager* manager =
      download_notifier_ ? download_notifier_->GetManager() : nullptr;
  if (!manager) {
    return out;
  }
  content::DownloadManager::DownloadVector items;
  manager->GetAllDownloads(&items);
  std::erase_if(items, [](const auto& item) {
    return !item || item->IsTemporary() || item->IsTransient();
  });
  // Only the newest downloads are shown. Don't copy or sort the entire history.
  const size_t count = std::min(items.size(), kMaxDownloads);
  std::partial_sort(items.begin(), items.begin() + count, items.end(),
                    [](const auto& a, const auto& b) { return a->GetStartTime() > b->GetStartTime(); });
  items.resize(count);
  for (download::DownloadItem* item : items) {
    XNDownloadItem* d = [[XNDownloadItem alloc] init];
    d.identifier = base::SysUTF8ToNSString(item->GetGuid());
    std::string name = item->GetFileNameToReportUser().value();
    if (name.empty()) {
      name = item->GetURL().ExtractFileName();
    }
    d.fileName = base::SysUTF8ToNSString(name);
    d.receivedBytes = item->GetReceivedBytes();
    d.totalBytes = item->GetTotalBytes();
    d.paused = item->IsPaused();
    switch (item->GetState()) {
      case download::DownloadItem::IN_PROGRESS:
        d.state = XNDownloadStateInProgress;
        break;
      case download::DownloadItem::COMPLETE:
        d.state = XNDownloadStateComplete;
        break;
      case download::DownloadItem::CANCELLED:
        d.state = XNDownloadStateCancelled;
        break;
      default:
        d.state = XNDownloadStateInterrupted;
        break;
    }
    base::TimeDelta remaining;
    if (d.state == XNDownloadStateInProgress && item->TimeRemaining(&remaining)) {
      d.timeRemaining = remaining.InSecondsF();
    }
    [out addObject:d];
  }
  return out;
}

download::DownloadItem* ChromiumServices::FindDownload(const std::string& guid) {
  content::DownloadManager* manager =
      download_notifier_ ? download_notifier_->GetManager() : nullptr;
  return manager ? manager->GetDownloadByGuid(guid) : nullptr;
}

void ChromiumServices::OpenDownload(const std::string& guid) {
  download::DownloadItem* item = FindDownload(guid);
  if (item && item->GetState() == download::DownloadItem::COMPLETE &&
      item->CanOpenDownload()) {
    item->OpenDownload();
  }
}

void ChromiumServices::ShowDownloadInFinder(const std::string& guid) {
  if (download::DownloadItem* item = FindDownload(guid)) {
    item->ShowDownloadInShell();
  }
}

void ChromiumServices::CancelDownload(const std::string& guid) {
  download::DownloadItem* item = FindDownload(guid);
  if (item && item->GetState() == download::DownloadItem::IN_PROGRESS) {
    item->Cancel(/*user_cancel=*/true);
  }
}

bool ChromiumServices::HasDownloadWarning() {
  content::DownloadManager* manager =
      download_notifier_ ? download_notifier_->GetManager() : nullptr;
  if (!manager) {
    return false;
  }
  content::DownloadManager::DownloadVector items;
  manager->GetAllDownloads(&items);
  return std::ranges::any_of(items, [](download::DownloadItem* item) {
    return item->GetState() == download::DownloadItem::IN_PROGRESS &&
           (item->IsDangerous() || item->IsInsecure());
  });
}

}  // namespace xenon
