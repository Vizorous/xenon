// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"

#include <algorithm>
#include <map>
#include <memory>
#include <vector>

#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/task/cancelable_task_tracker.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "components/favicon/core/favicon_service.h"
#include "components/favicon_base/favicon_types.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_autocomplete.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_services.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#include "base/callback_list.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/sessions/session_restore.h"
#include "chrome/browser/tab_list/tab_removed_reason.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/navigation_entry.h"
#include "ui/base/base_window.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/autocomplete/autocomplete_classifier_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/navigator/browser_navigator.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "chrome/browser/ui/tabs/tab_strip_user_gesture_details.h"
#include "chrome/common/webui_url_constants.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/omnibox/browser/autocomplete_classifier.h"
#include "components/omnibox/browser/autocomplete_match.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_user_data.h"
#include "third_party/metrics_proto/omnibox_event.pb.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "url/gurl.h"
#include "url/url_constants.h"

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

namespace {

NSString* const kArchiveIntervalDefaultsKey = @"XNArchiveInterval";
constexpr NSTimeInterval kArchiveCheckSeconds = 30;
constexpr NSUInteger kMaxArchivedTabs = 50;
constexpr NSUInteger kMaxHistory = 200;
// A tab record's "seen" stamp is refreshed at most this often.
constexpr NSTimeInterval kSeenRefreshSeconds = 6 * 3600;

// Xenon metadata carried by each WebContents (it follows the tab if it
// moves to another window: space ids are per profile).
class XenonTabData : public content::WebContentsUserData<XenonTabData> {
 public:
  ~XenonTabData() override = default;

  bool initialized = false;
  // Stable Xenon id, stamped on the tab's navigation entries and saved by
  // the session service (see xn_profile_state.h).
  std::string tab_id;
  NSInteger space_id = 0;  // 0 = not tagged yet.
  bool pinned = false;     // Xenon (Arc-style) pin, not a Chromium pin.
  // Non-empty: this WebContents is the open page of that favorite; it is in
  // the tab strip but in no space.
  std::string favorite_id;
  // Tagged before the profile state was read: mapped again once it is.
  bool provisional = false;

 private:
  friend class content::WebContentsUserData<XenonTabData>;
  explicit XenonTabData(content::WebContents* contents)
      : content::WebContentsUserData<XenonTabData>(*contents) {}
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

WEB_CONTENTS_USER_DATA_KEY_IMPL(XenonTabData);

XenonTabData* TabData(content::WebContents* contents) {
  return XenonTabData::GetOrCreateForWebContents(contents);
}

BOOL IsNewTabURL(const GURL& url) {
  if (url.is_empty() || url == GURL(url::kAboutBlankURL)) {
    return YES;
  }
  return url.SchemeIs("chrome") &&
         (url.host() == chrome::kChromeUINewTabHost ||
          url.host() == chrome::kChromeUINewTabPageHost);
}

}  // namespace

@interface XNChromiumBrowserModel ()
- (void)tabStripModelChanged;
- (void)tabContentsClosed:(content::WebContents*)contents;
- (void)tabChanged;
- (void)tabStripModelDestroyed;
@end

namespace {

// Forwards TabStripModel notifications to the model.
class XNTabStripObserver : public TabStripModelObserver {
 public:
  explicit XNTabStripObserver(XNChromiumBrowserModel* owner) : owner_(owner) {}
  ~XNTabStripObserver() override = default;

  void OnTabStripModelChanged(TabStripModel* model,
                              const TabStripModelChange& change,
                              const TabStripSelectionChange& selection) override {
    if (change.type() == TabStripModelChange::kRemoved) {
      for (const auto& removed : change.GetRemove()->contents) {
        if (removed.contents &&
            (removed.remove_reason == TabRemovedReason::kDeleted ||
             removed.remove_reason ==
                 TabRemovedReason::kDeletedAndExpandSidePanel)) {
          [owner_ tabContentsClosed:removed.contents];
        }
      }
    }
    [owner_ tabStripModelChanged];
  }
  void OnTabChangedAt(tabs::TabInterface* tab,
                      TabChangeType change_type) override {
    [owner_ tabChanged];
  }
  void OnTabStripModelDestroyed(TabStripModel* model) override {
    [owner_ tabStripModelDestroyed];
  }

 private:
  __weak XNChromiumBrowserModel* owner_;
};

}  // namespace

@implementation XNChromiumBrowserModel {
  raw_ptr<BrowserWindowInterface> _browser;
  raw_ptr<TabStripModel> _tabStrip;
  BOOL _privateWindow;  // Incognito or guest profile.
  std::unique_ptr<XNTabStripObserver> _observer;
  // One XNTab per WebContents, kept for the tab's lifetime so views can
  // reuse rows by identity.
  std::map<content::WebContents*, XNTab*> _tabs;
  // Spaces, favorites, archive and tab records shared by every window of the
  // profile (persisted).
  XNProfileState* _state;
  NSMutableArray<XNSpace*>* _spaces;
  // Per-window XNSpace objects (they hold this window's tabs) by space id.
  NSMutableDictionary<NSNumber*, XNSpace*>* _spaceObjects;
  // One XNTab per favorite id (stable for the tiles).
  NSMutableDictionary<NSString*, XNTab*>* _favoriteTabs;
  NSArray<XNTab*>* _favorites;
  NSInteger _currentSpaceID;
  // Space new tabs are tagged with while one of our own commands opens them
  // (0 = the current space).
  NSInteger _pendingSpaceID;
  // Favorite / Xenon id / pin a tab opened by our own command gets.
  NSString* _pendingFavoriteID;
  NSString* _pendingTabID;
  BOOL _pendingPinned;
  base::CallbackListSubscription _restoreSubscription;
  // Space id -> last active tab there, restored when switching back.
  NSMapTable<NSNumber*, XNTab*>* _lastActive;
  XNTab* _trackedActive;
  NSMutableArray<XNTab*>* _archivedTabs;
  NSMutableArray<XNHistoryEntry*>* _history;
  NSTimer* _archiveTimer;
  BOOL _updatePending;
  // Last URL recorded in |_history| per tab.
  NSMapTable<XNTab*, NSString*>* _recordedURLs;
  std::unique_ptr<xenon::ChromiumServices> _services;
  BOOL _extensionsNotifyPending;
  // Favicons by page URL spec (history / typed URLs in the command bar).
  NSMutableDictionary<NSString*, NSImage*>* _faviconCache;
  // URL spec -> when the database had no favicon (retried after a while).
  NSMutableDictionary<NSString*, NSDate*>* _faviconMisses;
  NSMutableDictionary<NSString*, NSMutableArray<void (^)(NSImage*)>*>*
      _faviconWaiters;
  // Cancels in-flight lookups when the model goes away.
  std::unique_ptr<base::CancelableTaskTracker> _faviconTracker;
}

- (instancetype)initWithBrowser:(BrowserWindowInterface*)browser
                    browserView:(views::View*)browserView {
  if ((self = [super init])) {
    _browser = browser;
    _tabStrip = browser->GetTabStripModel();
    _spaces = [NSMutableArray array];
    _spaceObjects = [NSMutableDictionary dictionary];
    _favoriteTabs = [NSMutableDictionary dictionary];
    _favorites = @[];
    _lastActive = [NSMapTable strongToWeakObjectsMapTable];
    _archivedTabs = [NSMutableArray array];
    _history = [NSMutableArray array];
    _recordedURLs = [NSMapTable weakToStrongObjectsMapTable];
    _faviconCache = [NSMutableDictionary dictionary];
    _faviconMisses = [NSMutableDictionary dictionary];
    _faviconWaiters = [NSMutableDictionary dictionary];
    _faviconTracker = std::make_unique<base::CancelableTaskTracker>();
    // Real browser: neutral symbols instead of coloured placeholder boxes.
    XNTheme.symbolPlaceholders = YES;
    xenon::PrepareProfileState(browser->GetProfile());
    _state = [XNProfileState stateForProfile:browser->GetProfile()];
    _privateWindow = browser->GetProfile()->IsOffTheRecord() ||
                     browser->GetProfile()->IsGuestSession();
    [self syncSpacesFromState];
    _currentSpaceID = _state.currentSpaceID;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(profileStateChanged:)
                                               name:XNProfileStateDidChangeNotification
                                             object:_state];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(profileStateLoaded:)
                                               name:XNProfileStateDidLoadNotification
                                             object:_state];
    _observer = std::make_unique<XNTabStripObserver>(self);
    _tabStrip->AddObserver(_observer.get());
    __weak XNChromiumBrowserModel* weakSelf = self;
    xenon::ChromiumServices::Callbacks callbacks;
    callbacks.tabs_changed = base::BindRepeating(^{
      [weakSelf tabChanged];
    });
    callbacks.extensions_changed = base::BindRepeating(^{
      [weakSelf extensionsChanged];
    });
    callbacks.downloads_changed = base::BindRepeating(^{
      XNChromiumBrowserModel* strongSelf = weakSelf;
      if (strongSelf) {
        [NSNotificationCenter.defaultCenter
            postNotificationName:XNBrowserModelDownloadsDidChangeNotification
                          object:strongSelf];
      }
    });
    if (browserView) {
      _services = std::make_unique<xenon::ChromiumServices>(
          browser, browserView, std::move(callbacks));
    }
    _archiveTimer = [NSTimer
        scheduledTimerWithTimeInterval:kArchiveCheckSeconds
                               repeats:YES
                                 block:^(NSTimer* timer) {
                                   [weakSelf archiveInactiveTabs];
                                 }];
    [self rebuild];
    [self syncArchive];
    if (_state.loaded) {
      [self scheduleStartupReopen];
    }
  }
  return self;
}

- (void)dealloc {
  [self shutdown];
}

- (xenon::ChromiumServices*)services {
  return _services.get();
}

// Icon / pin / install updates come in bursts; post one notification.
- (void)extensionsChanged {
  if (_extensionsNotifyPending) {
    return;
  }
  _extensionsNotifyPending = YES;
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNChromiumBrowserModel* strongSelf = weakSelf;
    if (strongSelf) {
      strongSelf->_extensionsNotifyPending = NO;
      [NSNotificationCenter.defaultCenter
          postNotificationName:XNBrowserModelExtensionsDidChangeNotification
                        object:strongSelf];
    }
  });
}

- (void)shutdown {
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:XNProfileStateDidChangeNotification
                                              object:_state];
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:XNProfileStateDidLoadNotification
                                              object:_state];
  [_state flush];
  _restoreSubscription = {};
  _faviconTracker.reset();
  [_faviconWaiters removeAllObjects];
  _services.reset();
  [_archiveTimer invalidate];
  _archiveTimer = nil;
  if (_tabStrip && _observer) {
    _tabStrip->RemoveObserver(_observer.get());
  }
  _observer.reset();
  _tabStrip = nullptr;
  _browser = nullptr;
  _tabs.clear();
}

#pragma mark Tab strip notifications

- (void)tabStripModelChanged {
  // Structural changes are applied synchronously: callers such as "New Tab
  // Below" open a tab and immediately move it.
  [self rebuildAndNotify];
}

- (void)tabChanged {
  // Title / loading / favicon updates arrive in bursts; coalesce them.
  if (_updatePending) {
    return;
  }
  _updatePending = YES;
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNChromiumBrowserModel* strongSelf = weakSelf;
    if (strongSelf) {
      strongSelf->_updatePending = NO;
      [strongSelf rebuildAndNotify];
    }
  });
}

- (void)tabStripModelDestroyed {
  [_state flush];
  _faviconTracker.reset();
  [_faviconWaiters removeAllObjects];
  _services.reset();
  _observer.reset();
  _tabStrip = nullptr;
  _browser = nullptr;
  _tabs.clear();
}

#pragma mark Profile state

// Tab records, the current space and the like are not touched while the
// window closes or the browser quits: tabs vanish then, but they come back
// with the session.
- (BOOL)stateFrozen {
  return !_tabStrip || _tabStrip->closing_all() ||
         browser_shutdown::IsTryingToQuit() ||
         browser_shutdown::HasShutdownStarted();
}

- (void)syncSpacesFromState {
  NSMutableArray<XNSpace*>* list = [NSMutableArray array];
  for (XNStoredSpace* stored in _state.spaces) {
    NSNumber* key = @(stored.identifier);
    XNSpace* space = _spaceObjects[key];
    if (!space) {
      space = [[XNSpace alloc] init];
      space.identifier = stored.identifier;
      _spaceObjects[key] = space;
    }
    space.name = stored.name;
    space.emoji = stored.emoji;
    space.pinnedCollapsed = stored.pinnedCollapsed;
    [list addObject:space];
  }
  for (NSNumber* key in [_spaceObjects allKeys]) {
    if (![_state spaceWithID:key.integerValue]) {
      [_spaceObjects removeObjectForKey:key];
    }
  }
  [_spaces setArray:list];
}

- (void)syncArchive {
  [_archivedTabs removeAllObjects];
  for (XNStoredArchivedTab* stored in _state.archive) {
    XNTab* tab = [XNTab tabWithTitle:stored.title
                                 url:stored.url
                        faviconColor:XNFaviconColorForURL(stored.url)];
    tab.lastActiveDate = stored.date;
    tab.favicon = [self faviconForPageURL:stored.url completion:nil];
    [_archivedTabs addObject:tab];
  }
}

- (void)profileStateChanged:(NSNotification*)note {
  [self syncArchive];
  [self rebuildAndNotify];
}

// The file has been read: map the tabs tagged before that.
- (void)profileStateLoaded:(NSNotification*)note {
  for (const auto& [contents, tab] : _tabs) {
    XenonTabData* data = XenonTabData::FromWebContents(contents);
    if (data && data->provisional) {
      data->provisional = false;
      data->favorite_id.clear();
      data->pinned = false;
      data->space_id = _state.currentSpaceID;
      [self applyRecordToData:data];
    }
  }
  _currentSpaceID = _state.currentSpaceID;
  [self syncSpacesFromState];
  [self syncArchive];
  [self rebuildAndNotify];
  [self scheduleStartupReopen];
}

// Space / pin / favorite from the saved record of |data->tab_id|, if any.
- (void)applyRecordToData:(XenonTabData*)data {
  XNStoredTab* record = _state.tabs[base::SysUTF8ToNSString(data->tab_id)];
  if (!record) {
    return;
  }
  if (record.favoriteID && [_state favoriteWithID:record.favoriteID]) {
    data->favorite_id = base::SysNSStringToUTF8(record.favoriteID);
    data->pinned = false;
    return;
  }
  if ([_state spaceWithID:record.spaceID]) {
    data->space_id = record.spaceID;
    data->pinned = record.pinned;
  }
}

// First sight of a WebContents: its Xenon id (restored from the session, or
// new) and where it belongs.
- (void)initializeTabData:(XenonTabData*)data
                 contents:(content::WebContents*)contents
                  atIndex:(int)index {
  data->initialized = true;
  std::string stamped = xenon::GetStampedTabID(contents);
  if (_pendingTabID) {
    stamped = base::SysNSStringToUTF8(_pendingTabID);
  }
  // A copy of an open tab's entries (rare) is a new tab.
  if (!stamped.empty()) {
    for (const auto& [other, tab] : _tabs) {
      XenonTabData* od = XenonTabData::FromWebContents(other);
      if (other != contents && od && od->tab_id == stamped) {
        stamped.clear();
        break;
      }
    }
  }
  if (!stamped.empty() && !_pendingTabID) {
    // Restored (session / tab restore): mapped from its record.
    data->tab_id = stamped;
    data->space_id = _currentSpaceID;
    if (_state.loaded) {
      [self applyRecordToData:data];
    } else {
      data->provisional = true;
    }
    return;
  }
  data->tab_id = stamped.empty() ? xenon::NewTabID() : stamped;
  if (_pendingFavoriteID) {
    data->favorite_id = base::SysNSStringToUTF8(_pendingFavoriteID);
    return;
  }
  data->space_id = [self spaceIDForUntaggedTabAt:index];
  data->pinned = _pendingPinned;
  data->provisional = !_state.loaded;
}

// Keeps the profile's record of |contents| current.
- (void)recordTab:(XNTab*)tab
             data:(XenonTabData*)data
            order:(NSInteger)order {
  if (data->tab_id.empty() || data->provisional) {
    return;
  }
  NSString* key = base::SysUTF8ToNSString(data->tab_id);
  XNStoredTab* record = _state.tabs[key];
  BOOL dirty = NO;
  if (!record) {
    record = [[XNStoredTab alloc] init];
    _state.tabs[key] = record;
    dirty = YES;
  }
  NSString* favoriteID =
      data->favorite_id.empty() ? nil : base::SysUTF8ToNSString(data->favorite_id);
  NSInteger spaceID = favoriteID ? 0 : data->space_id;
  BOOL pinned = !favoriteID && data->pinned;
  if (record.spaceID != spaceID || record.pinned != pinned ||
      record.order != order ||
      !((record.favoriteID == nil && favoriteID == nil) ||
        [record.favoriteID isEqualToString:favoriteID]) ||
      ![record.url isEqualToString:tab.url] ||
      ![record.title isEqualToString:tab.title]) {
    dirty = YES;
  }
  record.spaceID = spaceID;
  record.pinned = pinned;
  record.favoriteID = favoriteID;
  record.order = order;
  record.url = tab.url;
  record.title = tab.title;
  if (!record.seen || -record.seen.timeIntervalSinceNow > kSeenRefreshSeconds) {
    record.seen = [NSDate date];
    dirty = YES;
  }
  if (dirty) {
    [_state setNeedsSave];
  }
}

- (void)tabContentsClosed:(content::WebContents*)contents {
  if ([self stateFrozen]) {
    return;  // Window closing / quitting: the session brings it back.
  }
  XenonTabData* data = XenonTabData::FromWebContents(contents);
  if (data && !data->tab_id.empty()) {
    [_state.tabs removeObjectForKey:base::SysUTF8ToNSString(data->tab_id)];
    [_state setNeedsSave];
  }
}

// Arc: pinned tabs come back on every start, even without session restore.
// Once per profile and run, after session restore (if any) is done: pinned
// records that no open tab claims are reopened in this window, in the
// background, in their space.
- (void)scheduleStartupReopen {
  if (!_browser || !_state.loaded || _state.startupReopenDone) {
    return;
  }
  Profile* profile = _browser->GetProfile();
  if (SessionRestore::IsRestoring(profile)) {
    if (!_restoreSubscription) {
      __weak XNChromiumBrowserModel* weakSelf = self;
      _restoreSubscription = SessionRestore::RegisterOnSessionRestoredCallback(
          base::BindRepeating(^(Profile* restored, int tabs) {
            [weakSelf scheduleStartupReopen];
          }));
    }
    return;
  }
  _state.startupReopenDone = YES;
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf reopenUnclaimedPinnedTabs];
  });
}

- (void)reopenUnclaimedPinnedTabs {
  if (!_browser || !_tabStrip) {
    return;
  }
  Profile* profile = _browser->GetProfile();
  NSMutableSet<NSString*>* claimed = [NSMutableSet set];
  for (BrowserWindowInterface* browser : GetAllBrowserWindowInterfaces()) {
    if (browser->GetProfile() != profile) {
      continue;
    }
    TabStripModel* strip = browser->GetTabStripModel();
    for (int i = 0; strip && i < strip->count(); ++i) {
      content::WebContents* contents = strip->GetWebContentsAt(i);
      XenonTabData* data = XenonTabData::FromWebContents(contents);
      std::string tabID = data && !data->tab_id.empty()
                              ? data->tab_id
                              : xenon::GetStampedTabID(contents);
      if (!tabID.empty()) {
        [claimed addObject:base::SysUTF8ToNSString(tabID)];
      }
    }
  }
  NSMutableArray<NSString*>* keys = [NSMutableArray array];
  for (NSString* key in _state.tabs) {
    XNStoredTab* record = _state.tabs[key];
    if (record.pinned && !record.favoriteID && ![claimed containsObject:key] &&
        [_state spaceWithID:record.spaceID] && record.url.length) {
      [keys addObject:key];
    }
  }
  [keys sortUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
    XNStoredTab* ra = self->_state.tabs[a];
    XNStoredTab* rb = self->_state.tabs[b];
    if (ra.spaceID != rb.spaceID) {
      return ra.spaceID < rb.spaceID ? NSOrderedAscending : NSOrderedDescending;
    }
    return ra.order < rb.order ? NSOrderedAscending
                               : (ra.order > rb.order ? NSOrderedDescending
                                                      : NSOrderedSame);
  }];
  for (NSString* key in keys) {
    XNStoredTab* record = _state.tabs[key];
    // The insertion below rewrites the record; keep what it said.
    const NSInteger spaceID = record.spaceID;
    GURL url = [record.url isEqualToString:XNNewTabURL]
                   ? GURL(chrome::kChromeUINewTabURL)
                   : GURL(base::SysNSStringToUTF8(record.url));
    if (!url.is_valid()) {
      continue;
    }
    NavigateParams params(_browser, url, ui::PAGE_TRANSITION_AUTO_BOOKMARK);
    params.disposition = WindowOpenDisposition::NEW_BACKGROUND_TAB;
    _pendingSpaceID = spaceID;
    _pendingTabID = key;
    _pendingPinned = YES;
    Navigate(&params);
    _pendingSpaceID = 0;
    _pendingTabID = nil;
    _pendingPinned = NO;
    if (content::WebContents* contents = params.navigated_or_inserted_contents) {
      XenonTabData* data = TabData(contents);
      data->tab_id = base::SysNSStringToUTF8(key);
      data->space_id = spaceID;
      data->pinned = true;
      data->provisional = false;
      // Pinned tabs sort first in their space.
      [self rebuild];
      auto it = _tabs.find(contents);
      XNSpace* space = _spaceObjects[@(spaceID)];
      if (it != _tabs.end() && space) {
        NSArray<XNTab*>* section = [self tabsOfSpace:space
                                              pinned:YES
                                           excluding:it->second];
        [self placeContents:contents
                  inSection:section
                    atIndex:(NSInteger)section.count];
      }
    }
  }
  [self rebuildAndNotify];
}

#pragma mark Mapping

- (XNSpace*)spaceWithID:(NSInteger)spaceID {
  for (XNSpace* space in _spaces) {
    if (space.identifier == spaceID) {
      return space;
    }
  }
  return nil;
}

- (content::WebContents*)contentsForTab:(XNTab*)tab {
  for (const auto& [contents, mapped] : _tabs) {
    if (mapped == tab) {
      return contents;
    }
  }
  return nullptr;
}

- (int)stripIndexOfTab:(XNTab*)tab {
  content::WebContents* contents = [self contentsForTab:tab];
  if (!_tabStrip || !contents) {
    return TabStripModel::kNoTab;
  }
  return _tabStrip->GetIndexOfWebContents(contents);
}

// Space a newly seen tab belongs to: its opener's, else the space one of our
// commands is opening it in, else the current space.
- (NSInteger)spaceIDForUntaggedTabAt:(int)index {
  if (_pendingTabID && _pendingSpaceID && [self spaceWithID:_pendingSpaceID]) {
    return _pendingSpaceID;
  }
  if (tabs::TabInterface* opener = _tabStrip->GetOpenerOfTabAt(index)) {
    if (XenonTabData* data = XenonTabData::FromWebContents(opener->GetContents())) {
      if ([self spaceWithID:data->space_id]) {
        return data->space_id;
      }
    }
  }
  if (_pendingSpaceID && [self spaceWithID:_pendingSpaceID]) {
    return _pendingSpaceID;
  }
  return _currentSpaceID;
}

- (void)updateTab:(XNTab*)tab fromContents:(content::WebContents*)contents {
  const GURL& gurl = contents->GetVisibleURL();
  BOOL ntp = IsNewTabURL(gurl);
  NSString* url = ntp ? XNNewTabURL : base::SysUTF8ToNSString(gurl.spec());
  NSString* title = base::SysUTF16ToNSString(contents->GetTitle());
  if (title.length == 0) {
    title = ntp ? @"New Tab"
                : (gurl.has_host() ? base::SysUTF8ToNSString(gurl.host()) : url);
  }
  BOOL urlChanged = ![tab.url isEqualToString:url];
  tab.url = url;
  // Real state: the page's security level and the BookmarkModel.
  if (!ntp) {
    tab.securityState = xenon::ChromiumServices::SecurityStateFor(contents);
  }
  tab.bookmarked = !ntp && _services &&
                   _services->IsBookmarked(contents->GetLastCommittedURL());
  tab.title = title;
  tab.loading = contents->IsLoading();
  tab.canGoBack = contents->GetController().CanGoBack();
  tab.canGoForward = contents->GetController().CanGoForward();
  if (urlChanged || !tab.faviconColor) {
    tab.faviconColor = ntp ? XNHex(0x8e8e93, 1) : XNFaviconColorForURL(url);
  }
  NSImage* favicon = nil;
  if (auto* driver = favicon::ContentFaviconDriver::FromWebContents(contents)) {
    if (driver->FaviconIsValid()) {
      gfx::Image image = driver->GetFavicon();
      if (!image.IsEmpty()) {
        favicon = image.ToNSImage();
      }
    }
  }
  tab.favicon = favicon;
  if (favicon && !ntp && gurl.is_valid()) {
    _faviconCache[base::SysUTF8ToNSString(gurl.spec())] = favicon;
  }
  // One history entry per finished navigation.
  if (!ntp && !tab.loading &&
      ![[_recordedURLs objectForKey:tab] isEqualToString:url]) {
    [_recordedURLs setObject:url forKey:tab];
    [self recordVisit:url title:title color:tab.faviconColor];
  }
}

// Rebuilds every space's tab list from the tab strip: pinned tabs first,
// each section in tab strip order. The current space follows the active tab
// (unless it is a favorite's page). Favorite pages are in the strip but in no
// space; their tiles come from the profile state.
- (void)rebuild {
  std::map<content::WebContents*, XNTab*> previous;
  previous.swap(_tabs);
  [self syncSpacesFromState];
  NSMutableDictionary<NSNumber*, NSMutableArray<XNTab*>*>* pinned =
      [NSMutableDictionary dictionary];
  NSMutableDictionary<NSNumber*, NSMutableArray<XNTab*>*>* unpinned =
      [NSMutableDictionary dictionary];
  for (XNSpace* space in _spaces) {
    pinned[@(space.identifier)] = [NSMutableArray array];
    unpinned[@(space.identifier)] = [NSMutableArray array];
  }
  NSMutableSet<NSString*>* openFavorites = [NSMutableSet set];
  std::vector<std::pair<content::WebContents*, XenonTabData*>> regular;
  content::WebContents* active = nullptr;
  if (_tabStrip) {
    active = _tabStrip->GetActiveWebContents();
    if (_services) {
      _services->SetActiveWebContents(active);
    }
    for (int i = 0; i < _tabStrip->count(); ++i) {
      content::WebContents* contents = _tabStrip->GetWebContentsAt(i);
      if (!contents) {
        continue;
      }
      XenonTabData* data = TabData(contents);
      if (!data->initialized) {
        [self initializeTabData:data contents:contents atIndex:i];
      }
      xenon::StampTabID(contents, data->tab_id);
      if (!data->favorite_id.empty()) {
        NSString* fid = base::SysUTF8ToNSString(data->favorite_id);
        XNStoredFavorite* record = [_state favoriteWithID:fid];
        if (record && ![openFavorites containsObject:fid]) {
          [openFavorites addObject:fid];
          XNTab* tab = [self favoriteTabForRecord:record];
          [self updateTab:tab fromContents:contents];
          if (!tab.favicon) {
            tab.favicon = [self faviconForPageURL:record.url completion:nil];
          }
          _tabs[contents] = tab;
          if (![self stateFrozen]) {
            [self recordTab:tab data:data order:0];
          }
          continue;
        }
        // Removed from the favorites (or a second copy): a normal tab now.
        data->favorite_id.clear();
        data->pinned = false;
        data->space_id = _currentSpaceID;
      }
      if (![self spaceWithID:data->space_id]) {
        data->space_id = [self spaceIDForUntaggedTabAt:i];
      }
      auto it = previous.find(contents);
      XNTab* tab = it != previous.end() && !it->second.isFavorite
                       ? it->second
                       : [[XNTab alloc] init];
      [self updateTab:tab fromContents:contents];
      tab.pinned = data->pinned;
      _tabs[contents] = tab;
      NSNumber* key = @(data->space_id);
      [(data->pinned ? pinned : unpinned)[key] addObject:tab];
      regular.emplace_back(contents, data);
    }
  }

  // Favorite tiles: the open page's state, else the saved page.
  NSMutableArray<XNTab*>* favorites = [NSMutableArray array];
  NSMutableSet<NSString*>* liveFavoriteIDs = [NSMutableSet set];
  for (XNStoredFavorite* record in _state.favorites) {
    XNTab* tab = [self favoriteTabForRecord:record];
    [liveFavoriteIDs addObject:record.identifier];
    if (![openFavorites containsObject:record.identifier]) {
      [self resetFavoriteTab:tab toRecord:record];
    }
    [favorites addObject:tab];
  }
  for (NSString* fid in [_favoriteTabs allKeys]) {
    if (![liveFavoriteIDs containsObject:fid]) {
      [_favoriteTabs removeObjectForKey:fid];
    }
  }
  _favorites = favorites;

  XNTab* activeTab = nullptr;
  if (active) {
    auto it = _tabs.find(active);
    if (it != _tabs.end()) {
      activeTab = it->second;
      XenonTabData* data = TabData(active);
      if (data->favorite_id.empty()) {
        _currentSpaceID = data->space_id;
      }
    }
  }
  if (![self spaceWithID:_currentSpaceID]) {
    _currentSpaceID = _spaces.firstObject.identifier;
  }

  for (XNSpace* space in _spaces) {
    NSNumber* key = @(space.identifier);
    NSMutableArray<XNTab*>* list = [pinned[key] mutableCopy];
    [list addObjectsFromArray:unpinned[key]];
    [space.tabs setArray:list];
    NSUInteger index = NSNotFound;
    if (activeTab && !activeTab.isFavorite &&
        space.identifier == _currentSpaceID) {
      index = [list indexOfObjectIdenticalTo:activeTab];
      [_lastActive setObject:activeTab forKey:key];
    } else if (XNTab* last = [_lastActive objectForKey:key]) {
      index = [list indexOfObjectIdenticalTo:last];
    }
    if (index == NSNotFound) {
      space.activeIndex = list.count ? 0 : -1;
    } else {
      space.activeIndex = (NSInteger)index;
    }
  }

  // Keep the profile's records current (not while closing / quitting).
  if (![self stateFrozen]) {
    for (const auto& [contents, data] : regular) {
      XNTab* tab = _tabs[contents];
      XNSpace* space = _spaceObjects[@(data->space_id)];
      NSUInteger order = [space.tabs indexOfObjectIdenticalTo:tab];
      [self recordTab:tab
                 data:data
                order:order == NSNotFound ? 0 : (NSInteger)order];
    }
    if (_state.loaded) {
      _state.currentSpaceID = _currentSpaceID;
    }
  }

  // Stamp activity for auto-archiving, like the mock model.
  if (activeTab != _trackedActive) {
    NSDate* now = [NSDate date];
    _trackedActive.lastActiveDate = now;
    activeTab.lastActiveDate = now;
    _trackedActive = activeTab;
  }
}

- (XNTab*)favoriteTabForRecord:(XNStoredFavorite*)record {
  XNTab* tab = _favoriteTabs[record.identifier];
  if (!tab) {
    tab = [XNTab tabWithTitle:record.title
                          url:record.url
                 faviconColor:XNFaviconColorForURL(record.url)];
    _favoriteTabs[record.identifier] = tab;
  }
  tab.isFavorite = YES;
  tab.pinned = NO;
  tab.homeURL = record.url;
  tab.homeTitle = record.title;
  return tab;
}

// A favorite with no open page shows its saved page and the favicon from
// the favicon database.
- (void)resetFavoriteTab:(XNTab*)tab toRecord:(XNStoredFavorite*)record {
  if (![tab.url isEqualToString:record.url]) {
    tab.url = record.url;
  }
  tab.title = record.title;
  tab.loading = NO;
  tab.canGoBack = NO;
  tab.canGoForward = NO;
  tab.bookmarked = NO;
  tab.faviconColor = XNFaviconColorForURL(record.url);
  __weak XNChromiumBrowserModel* weakSelf = self;
  NSImage* favicon = [self faviconForPageURL:record.url
                                  completion:^(NSImage* image) {
                                    [weakSelf tabChanged];
                                  }];
  if (favicon || !tab.favicon) {
    tab.favicon = favicon;
  }
}

- (NSString*)favoriteIDForTab:(XNTab*)tab {
  for (NSString* fid in _favoriteTabs) {
    if (_favoriteTabs[fid] == tab) {
      return fid;
    }
  }
  return nil;
}

- (content::WebContents*)contentsForFavoriteID:(NSString*)fid {
  std::string id = base::SysNSStringToUTF8(fid);
  for (const auto& [contents, tab] : _tabs) {
    XenonTabData* data = XenonTabData::FromWebContents(contents);
    if (data && data->favorite_id == id) {
      return contents;
    }
  }
  return nullptr;
}

- (void)notify {
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNBrowserModelDidChangeNotification
                    object:self];
}

- (void)rebuildAndNotify {
  [self rebuild];
  [self notify];
}

#pragma mark Commands helpers

- (void)activateTab:(XNTab*)tab {
  int index = [self stripIndexOfTab:tab];
  if (index == TabStripModel::kNoTab) {
    return;
  }
  _tabStrip->ActivateTabAt(
      index, TabStripUserGestureDetails(
                 TabStripUserGestureDetails::GestureType::kOther));
}

// Opens |url| (the New Tab page when empty) in a new foreground tab of
// space |spaceID|. Returns the new tab.
- (XNTab*)openURL:(const GURL&)url inSpace:(NSInteger)spaceID {
  if (!_browser) {
    return nil;
  }
  GURL target = url.is_valid() ? url : GURL(chrome::kChromeUINewTabURL);
  NavigateParams params(_browser, target,
                        url.is_valid() ? ui::PAGE_TRANSITION_TYPED
                                       : ui::PAGE_TRANSITION_AUTO_TOPLEVEL);
  params.disposition = WindowOpenDisposition::NEW_FOREGROUND_TAB;
  _pendingSpaceID = spaceID;
  Navigate(&params);
  _pendingSpaceID = 0;
  content::WebContents* contents = params.navigated_or_inserted_contents;
  if (!contents) {
    return nil;
  }
  // The insertion already rebuilt; make sure the tag is right even if the
  // tab got an opener in another space.
  XenonTabData* data = TabData(contents);
  if (data->space_id != spaceID && [self spaceWithID:spaceID]) {
    data->space_id = spaceID;
    [self rebuildAndNotify];
  }
  auto it = _tabs.find(contents);
  return it == _tabs.end() ? nil : it->second;
}

- (content::WebContents*)activeContents {
  return _tabStrip ? _tabStrip->GetActiveWebContents() : nullptr;
}

- (XNTab*)tabWhereContents:(BOOL (^)(content::WebContents* contents))predicate {
  for (const auto& [contents, tab] : _tabs) {
    if (predicate(contents)) {
      return tab;
    }
  }
  return nil;
}

- (void)openAutocompleteURL:(const GURL&)url
                 transition:(ui::PageTransition)transition
                     newTab:(BOOL)newTab {
  if (!url.is_valid() || !_browser) {
    return;
  }
  if (newTab || !self.activeTab) {
    NavigateParams params(_browser, url, transition);
    params.disposition = WindowOpenDisposition::NEW_FOREGROUND_TAB;
    _pendingSpaceID = _currentSpaceID;
    Navigate(&params);
    _pendingSpaceID = 0;
    if (content::WebContents* contents = params.navigated_or_inserted_contents) {
      XenonTabData* data = TabData(contents);
      if (data->space_id != _currentSpaceID && [self spaceWithID:_currentSpaceID]) {
        data->space_id = _currentSpaceID;
        [self rebuildAndNotify];
      }
    }
    return;
  }
  NavigateParams params(_browser, url, transition);
  params.disposition = WindowOpenDisposition::CURRENT_TAB;
  Navigate(&params);
}

- (void)activateWindow {
  if (_browser && _browser->GetWindow()) {
    _browser->GetWindow()->Activate();
  }
}

- (id<XNAutocompleteSession>)makeAutocompleteSession {
  if (!_browser || !_browser->GetProfile()) {
    return nil;
  }
  return [[XNChromiumAutocompleteSession alloc] initWithModel:self
                                                      profile:_browser->GetProfile()];
}

// The URL typed |input| goes to, using the profile's search engine.
- (GURL)urlForInput:(NSString*)input {
  NSString* text = [input stringByTrimmingCharactersInSet:
                              NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (text.length == 0 || !_browser) {
    return GURL();
  }
  if (AutocompleteClassifier* classifier =
          AutocompleteClassifierFactory::GetForProfile(_browser->GetProfile())) {
    AutocompleteMatch match;
    classifier->Classify(base::SysNSStringToUTF16(text),
                         /*in_keyword_mode=*/false,
                         /*allow_exact_keyword_match=*/false,
                         metrics::OmniboxEventProto::OTHER, &match,
                         /*alternate_nav_url=*/nullptr);
    if (match.destination_url.is_valid()) {
      return match.destination_url;
    }
  }
  NSString* fallback = XNURLForInput(text);
  return fallback ? GURL(base::SysNSStringToUTF8(fallback)) : GURL();
}

// Moves |contents| in the tab strip so it sits at position |k| of |section|
// (tabs of one space and one pin state, in strip order, without |contents|).
- (void)placeContents:(content::WebContents*)contents
            inSection:(NSArray<XNTab*>*)section
              atIndex:(NSInteger)k {
  if (!_tabStrip || section.count == 0) {
    return;
  }
  int from = _tabStrip->GetIndexOfWebContents(contents);
  if (from == TabStripModel::kNoTab) {
    return;
  }
  int to;
  if (k < (NSInteger)section.count) {
    int before = [self stripIndexOfTab:section[k]];
    to = from < before ? before - 1 : before;
  } else {
    int after = [self stripIndexOfTab:section.lastObject];
    to = from < after ? after : after + 1;
  }
  if (to != from && to >= 0) {
    _tabStrip->MoveWebContentsAt(from, to, /*select_after_move=*/false);
  }
}

- (NSArray<XNTab*>*)tabsOfSpace:(XNSpace*)space
                         pinned:(BOOL)pinnedSection
                      excluding:(XNTab*)excluded {
  NSMutableArray<XNTab*>* out = [NSMutableArray array];
  for (XNTab* tab in space.tabs) {
    if (tab != excluded && tab.pinned == pinnedSection) {
      [out addObject:tab];
    }
  }
  return out;
}

#pragma mark XNBrowserModelProtocol: state

- (NSArray<XNSpace*>*)spaces {
  return _spaces;
}

- (NSArray<XNTab*>*)favorites {
  return _favorites;
}

- (NSInteger)currentSpaceIndex {
  for (NSUInteger i = 0; i < _spaces.count; ++i) {
    if (_spaces[i].identifier == _currentSpaceID) {
      return (NSInteger)i;
    }
  }
  return 0;
}

- (XNSpace*)currentSpace {
  return _spaces[self.currentSpaceIndex];
}

- (XNTab*)activeTab {
  if (!_tabStrip) {
    return nil;
  }
  auto it = _tabs.find(_tabStrip->GetActiveWebContents());
  return it == _tabs.end() ? nil : it->second;
}

- (XNTab*)selectedFavorite {
  XNTab* active = self.activeTab;
  return active.isFavorite ? active : nil;
}

// Shows the favorite's page: its open WebContents in this window, else a new
// one (kept out of every space) on its saved URL.
- (void)selectFavorite:(XNTab*)favorite {
  NSString* fid = [self favoriteIDForTab:favorite];
  XNStoredFavorite* record = fid ? [_state favoriteWithID:fid] : nil;
  if (!record || !_browser || !_tabStrip) {
    return;
  }
  if (content::WebContents* contents = [self contentsForFavoriteID:fid]) {
    int index = _tabStrip->GetIndexOfWebContents(contents);
    if (index != TabStripModel::kNoTab) {
      _tabStrip->ActivateTabAt(
          index, TabStripUserGestureDetails(
                     TabStripUserGestureDetails::GestureType::kOther));
    }
    return;
  }
  GURL url(base::SysNSStringToUTF8(record.url));
  if (!url.is_valid()) {
    return;
  }
  NavigateParams params(_browser, url, ui::PAGE_TRANSITION_AUTO_BOOKMARK);
  params.disposition = WindowOpenDisposition::NEW_FOREGROUND_TAB;
  _pendingFavoriteID = fid;
  Navigate(&params);
  _pendingFavoriteID = nil;
  if (content::WebContents* contents = params.navigated_or_inserted_contents) {
    XenonTabData* data = TabData(contents);
    if (data->favorite_id != base::SysNSStringToUTF8(fid)) {
      data->favorite_id = base::SysNSStringToUTF8(fid);
    }
  }
  [self rebuildAndNotify];
}

// Cmd+W on a favorite: back to the space's tab, then the favorite's page is
// closed (unloaded); the tile stays and reopens its saved URL.
- (void)closeSelectedFavorite {
  if (!_tabStrip || !self.selectedFavorite) {
    return;
  }
  content::WebContents* favorite = _tabStrip->GetActiveWebContents();
  XNSpace* space = self.currentSpace;
  XNTab* target = [_lastActive objectForKey:@(space.identifier)];
  if (![space.tabs containsObject:target]) {
    target = space.tabs.firstObject;
  }
  if (target) {
    [self activateTab:target];
  } else {
    [self openURL:GURL() inSpace:space.identifier];
  }
  int index = _tabStrip ? _tabStrip->GetIndexOfWebContents(favorite)
                        : TabStripModel::kNoTab;
  if (index != TabStripModel::kNoTab) {
    _tabStrip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_NONE);
  }
  [self rebuildAndNotify];
}

- (BOOL)isPrivateWindow {
  return _privateWindow;
}

- (BOOL)canAddTabToFavorites:(XNTab*)tab {
  // Private windows: favorites are the profile's, hidden here (decision:
  // hidden, not read-only, so no private page ever lands in them).
  return !_privateWindow && tab && !tab.isFavorite && !tab.isNewTabPage &&
         (NSInteger)_state.favorites.count < kXNMaxFavorites &&
         [self contentsForTab:tab] != nullptr;
}

// The tab's WebContents becomes the favorite's open page (Arc: the tab moves
// into the favorites).
- (BOOL)addTabToFavorites:(XNTab*)tab atIndex:(NSInteger)index {
  if (![self canAddTabToFavorites:tab]) {
    return NO;
  }
  content::WebContents* contents = [self contentsForTab:tab];
  XNStoredFavorite* record = [[XNStoredFavorite alloc] init];
  record.identifier = base::SysUTF8ToNSString(xenon::NewTabID());
  record.url = tab.url;
  record.title = tab.title;
  NSInteger count = _state.favorites.count;
  if (index < 0 || index > count) {
    index = count;
  }
  [_state.favorites insertObject:record atIndex:index];
  XenonTabData* data = TabData(contents);
  data->favorite_id = base::SysNSStringToUTF8(record.identifier);
  data->pinned = false;
  [_state changed];  // Rebuilds every window of the profile.
  return YES;
}

- (void)removeFavorite:(XNTab*)favorite {
  NSString* fid = [self favoriteIDForTab:favorite];
  XNStoredFavorite* record = fid ? [_state favoriteWithID:fid] : nil;
  if (!record) {
    return;
  }
  [_state.favorites removeObject:record];
  // Its open page (any window) turns into a normal tab on the next rebuild.
  [_state changed];
}

- (void)moveFavoriteAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  NSInteger n = _state.favorites.count;
  if (from < 0 || from >= n) {
    return;
  }
  to = std::min(std::max(to, (NSInteger)0), n - 1);
  if (from == to) {
    return;
  }
  XNStoredFavorite* record = _state.favorites[from];
  [_state.favorites removeObjectAtIndex:from];
  [_state.favorites insertObject:record atIndex:to];
  [_state changed];
}

- (XNTab*)openFavoriteInNewTab:(XNTab*)favorite {
  NSString* url = favorite.url.length ? favorite.url : favorite.homeURL;
  if (![self favoriteIDForTab:favorite] || !url.length) {
    return nil;
  }
  return [self addNewTabWithURL:url];
}

- (void)setPinnedCollapsed:(BOOL)collapsed forSpace:(XNSpace*)space {
  space.pinnedCollapsed = collapsed;
  XNStoredSpace* stored = [_state spaceWithID:space.identifier];
  if (stored && stored.pinnedCollapsed != collapsed) {
    stored.pinnedCollapsed = collapsed;
    // No change notification: the sidebar animates this itself; other
    // windows pick it up on their next rebuild.
    [_state setNeedsSave];
  }
}

- (NSImage*)faviconForPageURL:(NSString*)urlString
                  completion:(void (^)(NSImage* image))completion {
  if (urlString.length == 0 || !_browser || !_faviconTracker) {
    return nil;
  }
  GURL gurl(base::SysNSStringToUTF8(urlString));
  if (!gurl.is_valid() || !gurl.SchemeIsHTTPOrHTTPS()) {
    return nil;
  }
  NSString* key = base::SysUTF8ToNSString(gurl.spec());
  if (NSImage* cached = _faviconCache[key]) {
    return cached;
  }
  NSDate* missed = _faviconMisses[key];
  if (missed && -[missed timeIntervalSinceNow] < 10) {
    return nil;
  }
  Profile* profile = _browser->GetProfile();
  favicon::FaviconService* service =
      profile ? FaviconServiceFactory::GetForProfile(
                    profile, ServiceAccessType::EXPLICIT_ACCESS)
              : nullptr;
  if (!service) {
    return nil;
  }
  NSMutableArray* waiters = _faviconWaiters[key];
  if (waiters) {
    if (completion) {
      [waiters addObject:[completion copy]];
    }
    return nil;
  }
  waiters = [NSMutableArray array];
  if (completion) {
    [waiters addObject:[completion copy]];
  }
  _faviconWaiters[key] = waiters;
  __weak XNChromiumBrowserModel* weakSelf = self;
  service->GetFaviconImageForPageURL(
      gurl,
      base::BindOnce(^(const favicon_base::FaviconImageResult& result) {
        XNChromiumBrowserModel* strongSelf = weakSelf;
        if (!strongSelf) {
          return;
        }
        NSImage* image =
            result.image.IsEmpty() ? nil : result.image.ToNSImage();
        NSArray* blocks = strongSelf->_faviconWaiters[key];
        [strongSelf->_faviconWaiters removeObjectForKey:key];
        if (image) {
          strongSelf->_faviconCache[key] = image;
          [strongSelf->_faviconMisses removeObjectForKey:key];
        } else {
          strongSelf->_faviconMisses[key] = [NSDate date];
          return;
        }
        for (void (^block)(NSImage*) in blocks) {
          block(image);
        }
      }),
      _faviconTracker.get());
  return nil;
}

- (NSArray<XNHistoryEntry*>*)history {
  return _history;
}

- (void)recordVisit:(NSString*)url title:(NSString*)title color:(NSColor*)color {
  for (XNHistoryEntry* entry in [_history copy]) {
    if ([entry.url isEqualToString:url]) {
      [_history removeObject:entry];
    }
  }
  XNHistoryEntry* entry = [[XNHistoryEntry alloc] init];
  entry.url = url;
  entry.title = title;
  entry.date = [NSDate date];
  entry.faviconColor = color;
  [_history insertObject:entry atIndex:0];
  while (_history.count > kMaxHistory) {
    [_history removeLastObject];
  }
}

#pragma mark Archive

- (NSArray<XNTab*>*)archivedTabs {
  return _archivedTabs;
}

- (NSTimeInterval)archiveInterval {
  NSNumber* stored = [NSUserDefaults.standardUserDefaults
      objectForKey:kArchiveIntervalDefaultsKey];
  return stored ? stored.doubleValue : XNArchiveIntervalDefault;
}

- (void)setArchiveInterval:(NSTimeInterval)interval {
  [NSUserDefaults.standardUserDefaults setDouble:std::max(0.0, interval)
                                          forKey:kArchiveIntervalDefaultsKey];
}

- (void)archiveInactiveTabs {
  NSTimeInterval interval = self.archiveInterval;
  if (interval <= 0 || !_tabStrip) {
    return;
  }
  NSDate* cutoff = [NSDate dateWithTimeIntervalSinceNow:-interval];
  content::WebContents* active = _tabStrip->GetActiveWebContents();
  std::vector<content::WebContents*> stale;
  for (const auto& [contents, tab] : _tabs) {
    if (contents != active && !tab.pinned && !tab.isFavorite &&
        [tab.lastActiveDate compare:cutoff] == NSOrderedAscending) {
      stale.push_back(contents);
    }
  }
  [self archiveContents:stale];
}

- (void)archiveTab:(XNTab*)tab {
  content::WebContents* contents = [self contentsForTab:tab];
  if (contents && !tab.isFavorite) {
    std::vector<content::WebContents*> one = {contents};
    [self archiveContents:one];
  }
}

// Closes |list| into Recently Archived (profile-wide, persisted, newest
// first, max 50).
- (void)archiveContents:(const std::vector<content::WebContents*>&)list {
  if (list.empty() || !_tabStrip) {
    return;
  }
  NSMutableArray<XNStoredArchivedTab*>* archived = [NSMutableArray array];
  for (content::WebContents* contents : list) {
    auto it = _tabs.find(contents);
    if (it == _tabs.end()) {
      continue;
    }
    XNTab* tab = it->second;
    XNStoredArchivedTab* record = [[XNStoredArchivedTab alloc] init];
    record.title = tab.title;
    record.url = tab.url;
    record.date = tab.lastActiveDate ?: [NSDate date];
    if (content::NavigationEntry* entry =
            contents->GetController().GetLastCommittedEntry()) {
      const GURL& icon = entry->GetFavicon().url;
      if (icon.is_valid()) {
        record.faviconURL = base::SysUTF8ToNSString(icon.spec());
      }
    }
    if (tab.favicon && !tab.isNewTabPage) {
      _faviconCache[tab.url] = tab.favicon;
    }
    [archived addObject:record];
  }
  for (content::WebContents* contents : list) {
    int index = _tabStrip ? _tabStrip->GetIndexOfWebContents(contents)
                          : TabStripModel::kNoTab;
    if (index != TabStripModel::kNoTab) {
      _tabStrip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
    }
  }
  [archived sortUsingComparator:^NSComparisonResult(XNStoredArchivedTab* a,
                                                    XNStoredArchivedTab* b) {
    return [b.date compare:a.date];
  }];
  [_state.archive replaceObjectsInRange:NSMakeRange(0, 0)
                   withObjectsFromArray:archived];
  while (_state.archive.count > kMaxArchivedTabs) {
    [_state.archive removeLastObject];
  }
  [_state changed];  // Every window's archive menu.
}

- (void)restoreArchivedTabAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_state.archive.count) {
    return;
  }
  XNStoredArchivedTab* record = _state.archive[index];
  [_state.archive removeObjectAtIndex:index];
  [_state changed];
  BOOL ntp = [record.url isEqualToString:XNNewTabURL];
  [self addNewTabWithURL:ntp ? nil : record.url];
}

#pragma mark Spaces

- (void)selectSpaceAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_spaces.count ||
      index == self.currentSpaceIndex) {
    return;
  }
  XNSpace* space = _spaces[index];
  _currentSpaceID = space.identifier;
  XNTab* target = [_lastActive objectForKey:@(space.identifier)];
  if (![space.tabs containsObject:target]) {
    target = space.tabs.firstObject;
  }
  if (target) {
    [self activateTab:target];  // Rebuilds through the observer.
  } else {
    // Chromium always shows a tab: an empty space gets a New Tab page.
    [self openURL:GURL() inSpace:space.identifier];
  }
  [self rebuildAndNotify];
}

- (void)addSpaceNamed:(NSString*)name {
  [self addSpaceNamed:name emoji:@"✨"];
}

- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji {
  if (_privateWindow) {
    return;  // One space only.
  }
  // Profile-wide: every window gets the space (empty there).
  XNStoredSpace* space = [_state addSpaceNamed:name emoji:emoji];
  _currentSpaceID = space.identifier;
  [self openURL:GURL() inSpace:space.identifier];
  [self rebuildAndNotify];
}

#pragma mark Tabs

- (void)selectTab:(XNTab*)tab {
  if (tab.isFavorite) {
    [self selectFavorite:tab];
    return;
  }
  [self activateTab:tab];
}

- (void)selectTabAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  [self activateTab:space.tabs[index]];
}

- (void)selectNextTab {
  XNSpace* space = self.currentSpace;
  NSInteger n = space.tabs.count;
  if (n < 2) {
    return;
  }
  [self selectTabAtIndex:(space.activeIndex + 1) % n];
}

- (void)selectPreviousTab {
  XNSpace* space = self.currentSpace;
  NSInteger n = space.tabs.count;
  if (n < 2) {
    return;
  }
  [self selectTabAtIndex:(space.activeIndex - 1 + n) % n];
}

- (XNTab*)addNewTabWithURL:(NSString*)url {
  GURL gurl;
  if (url && ![url isEqualToString:XNNewTabURL]) {
    gurl = GURL(base::SysNSStringToUTF8(url));
  }
  return [self openURL:gurl inSpace:_currentSpaceID];
}

- (void)openNewTabWithInput:(NSString*)input {
  GURL url = [self urlForInput:input];
  if (url.is_valid()) {
    [self openURL:url inSpace:_currentSpaceID];
  }
}

- (void)closeTabAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  NSInteger n = space.tabs.count;
  if (index < 0 || index >= n || !_tabStrip) {
    return;
  }
  XNTab* tab = space.tabs[index];
  content::WebContents* contents = [self contentsForTab:tab];
  if (!contents) {
    return;
  }
  // Stay in this space: pick the neighbour here before Chromium picks one
  // anywhere in the strip.
  if (contents == _tabStrip->GetActiveWebContents()) {
    XNTab* next = index + 1 < n ? space.tabs[index + 1]
                                : (index > 0 ? space.tabs[index - 1] : nil);
    if (next) {
      [self activateTab:next];
    }
  }
  int stripIndex = _tabStrip->GetIndexOfWebContents(contents);
  if (stripIndex != TabStripModel::kNoTab) {
    _tabStrip->CloseWebContentsAt(stripIndex,
                                  TabCloseTypes::CLOSE_USER_GESTURE |
                                      TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
  }
}

- (void)closeOtherTabsExceptIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count || !_tabStrip) {
    return;
  }
  XNTab* keep = space.tabs[index];
  [self activateTab:keep];
  std::vector<content::WebContents*> doomed;
  for (XNTab* tab in space.tabs) {
    if (tab != keep && !tab.pinned) {
      if (content::WebContents* contents = [self contentsForTab:tab]) {
        doomed.push_back(contents);
      }
    }
  }
  for (content::WebContents* contents : doomed) {
    int stripIndex =
        _tabStrip ? _tabStrip->GetIndexOfWebContents(contents) : TabStripModel::kNoTab;
    if (stripIndex != TabStripModel::kNoTab) {
      _tabStrip->CloseWebContentsAt(stripIndex,
                                    TabCloseTypes::CLOSE_USER_GESTURE |
                                        TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
    }
  }
}

- (void)duplicateTabAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count || !_browser) {
    return;
  }
  XNTab* source = space.tabs[index];
  int stripIndex = [self stripIndexOfTab:source];
  if (stripIndex == TabStripModel::kNoTab ||
      !chrome::CanDuplicateTabAt(_browser, stripIndex)) {
    return;
  }
  _pendingSpaceID = space.identifier;
  content::WebContents* copy = chrome::DuplicateTabAt(_browser, stripIndex);
  _pendingSpaceID = 0;
  if (!copy) {
    return;
  }
  // A duplicate is never pinned; a pinned source's copy starts the unpinned
  // section (mock semantics).
  XenonTabData* data = TabData(copy);
  data->space_id = space.identifier;
  data->pinned = false;
  [self rebuild];
  if (source.pinned) {
    auto found = _tabs.find(copy);
    XNTab* copyTab = found == _tabs.end() ? nil : found->second;
    [self placeContents:copy
              inSection:[self tabsOfSpace:space pinned:NO excluding:copyTab]
                atIndex:0];
  }
  auto it = _tabs.find(copy);
  if (it != _tabs.end()) {
    [self activateTab:it->second];
  }
  [self rebuildAndNotify];
}

- (void)moveTabAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  XNSpace* space = self.currentSpace;
  NSInteger n = space.tabs.count;
  if (from < 0 || from >= n || !_tabStrip) {
    return;
  }
  XNTab* tab = space.tabs[from];
  // Tabs never cross the pinned / unpinned boundary.
  NSInteger pinnedCount = space.pinnedCount;
  to = tab.pinned ? std::min(std::max(to, (NSInteger)0), pinnedCount - 1)
                  : std::min(std::max(to, pinnedCount), n - 1);
  if (from == to) {
    return;
  }
  // Within a section, space order is strip order: take the target's slot.
  int fromStrip = [self stripIndexOfTab:tab];
  int toStrip = [self stripIndexOfTab:space.tabs[to]];
  if (fromStrip != TabStripModel::kNoTab && toStrip != TabStripModel::kNoTab) {
    _tabStrip->MoveWebContentsAt(fromStrip, toStrip, /*select_after_move=*/false);
  }
  [self rebuildAndNotify];
}

- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned {
  if (!tab || spaceIndex < 0 || spaceIndex >= (NSInteger)_spaces.count ||
      !_tabStrip) {
    return;
  }
  content::WebContents* contents = [self contentsForTab:tab];
  if (!contents) {
    return;
  }
  XNSpace* dst = _spaces[spaceIndex];
  XenonTabData* data = TabData(contents);
  BOOL crossSpace = data->space_id != dst.identifier;
  NSArray<XNTab*>* pinnedTabs = [self tabsOfSpace:dst pinned:YES excluding:tab];
  NSArray<XNTab*>* section =
      pinned ? pinnedTabs : [self tabsOfSpace:dst pinned:NO excluding:tab];
  NSInteger k = pinned ? index : index - (NSInteger)pinnedTabs.count;
  k = std::min(std::max(k, (NSInteger)0), (NSInteger)section.count);
  data->space_id = dst.identifier;
  data->pinned = pinned;
  [self placeContents:contents inSection:section atIndex:k];
  if (crossSpace) {
    _currentSpaceID = dst.identifier;
    [self activateTab:tab];
  }
  [self rebuildAndNotify];
}

- (void)togglePinAtIndex:(NSInteger)index {
  XNSpace* space = self.currentSpace;
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  XNTab* tab = space.tabs[index];
  content::WebContents* contents = [self contentsForTab:tab];
  if (!contents) {
    return;
  }
  BOOL pin = !tab.pinned;
  // Pinning appends to the pinned section; unpinning starts the unpinned one.
  NSArray<XNTab*>* section = [self tabsOfSpace:space pinned:pin excluding:tab];
  TabData(contents)->pinned = pin;
  [self placeContents:contents
            inSection:section
              atIndex:pin ? (NSInteger)section.count : 0];
  [self rebuildAndNotify];
}

#pragma mark Navigation

- (void)navigateActiveTabTo:(NSString*)input {
  GURL url = [self urlForInput:input];
  if (!url.is_valid() || !_browser) {
    return;
  }
  if (!self.activeTab) {
    [self openURL:url inSpace:_currentSpaceID];
    return;
  }
  NavigateParams params(_browser, url, ui::PAGE_TRANSITION_TYPED);
  params.disposition = WindowOpenDisposition::CURRENT_TAB;
  Navigate(&params);
}

- (void)goBack {
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_BACK);
  }
}

- (void)goForward {
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_FORWARD);
  }
}

- (void)reload {
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_RELOAD);
  }
}

- (void)stopLoading {
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_STOP);
  }
}

- (void)toggleBookmarkOnActiveTab {
  XNTab* tab = self.activeTab;
  if (!tab || tab.isNewTabPage || !_services || !_tabStrip) {
    return;
  }
  // BookmarkModel observation refreshes the star.
  _services->ToggleBookmark(_tabStrip->GetActiveWebContents());
}

- (void)togglePinOnActiveTab {
  XNTab* tab = self.activeTab;
  NSUInteger index = [self.currentSpace.tabs indexOfObjectIdenticalTo:tab];
  if (tab && index != NSNotFound) {
    [self togglePinAtIndex:(NSInteger)index];
  }
}

#pragma mark Page info, extensions, downloads

namespace {

gfx::Rect ScreenRectOfView(NSView* view) {
  NSRect inWindow = [view convertRect:view.bounds toView:nil];
  return gfx::ScreenRectFromNSRect([view.window convertRectToScreen:inWindow]);
}

}  // namespace

- (BOOL)showPageInfoAnchoredToView:(NSView*)anchor {
  if (!_services || !_tabStrip || !anchor.window) {
    return NO;
  }
  return _services->ShowPageInfo(_tabStrip->GetActiveWebContents(),
                                 ScreenRectOfView(anchor));
}

- (NSArray<XNExtensionAction*>*)extensionActions {
  return _services ? _services->ExtensionActions() : @[];
}

- (BOOL)runExtensionAction:(XNExtensionAction*)action anchorView:(NSView*)anchor {
  if (!_services || !anchor.window) {
    return NO;
  }
  _services->RunExtensionAction(base::SysNSStringToUTF8(action.identifier),
                                ScreenRectOfView(anchor));
  return YES;  // Never the mock popup, even if the action had no effect.
}

- (void)setExtensionAction:(XNExtensionAction*)action pinned:(BOOL)pinned {
  if (_services) {
    _services->SetExtensionPinned(base::SysNSStringToUTF8(action.identifier),
                                  pinned);
  }
}

- (void)openExtensionsPage {
  [self openURL:GURL(chrome::kChromeUIExtensionsURL) inSpace:_currentSpaceID];
}

- (NSArray<XNDownloadItem*>*)downloads {
  return _services ? _services->Downloads() : @[];
}

- (void)openDownload:(XNDownloadItem*)item {
  if (_services) {
    _services->OpenDownload(base::SysNSStringToUTF8(item.identifier));
  }
}

- (void)showDownloadInFinder:(XNDownloadItem*)item {
  if (_services) {
    _services->ShowDownloadInFinder(base::SysNSStringToUTF8(item.identifier));
  }
}

- (void)cancelDownload:(XNDownloadItem*)item {
  if (_services) {
    _services->CancelDownload(base::SysNSStringToUTF8(item.identifier));
  }
}

- (void)openDownloadsPage {
  [self openURL:GURL(chrome::kChromeUIDownloadsURL) inSpace:_currentSpaceID];
}

@end
