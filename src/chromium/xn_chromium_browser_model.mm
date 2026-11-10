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

// Xenon metadata carried by each WebContents (it follows the tab if it
// moves to another window; an unknown space id there means "current space").
class XenonTabData : public content::WebContentsUserData<XenonTabData> {
 public:
  ~XenonTabData() override = default;

  NSInteger space_id = 0;  // 0 = not tagged yet.
  bool pinned = false;     // Xenon (Arc-style) pin, not a Chromium pin.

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
  std::unique_ptr<XNTabStripObserver> _observer;
  // One XNTab per WebContents, kept for the tab's lifetime so views can
  // reuse rows by identity.
  std::map<content::WebContents*, XNTab*> _tabs;
  NSMutableArray<XNSpace*>* _spaces;
  NSInteger _currentSpaceID;
  NSInteger _nextSpaceID;
  // Space new tabs are tagged with while one of our own commands opens them
  // (0 = the current space).
  NSInteger _pendingSpaceID;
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
    XNSpace* home = [self makeSpaceNamed:@"Home" emoji:@"🏠"];
    [_spaces addObject:home];
    _currentSpaceID = home.identifier;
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
  _faviconTracker.reset();
  [_faviconWaiters removeAllObjects];
  _services.reset();
  _observer.reset();
  _tabStrip = nullptr;
  _browser = nullptr;
  _tabs.clear();
}

#pragma mark Mapping

- (XNSpace*)makeSpaceNamed:(NSString*)name emoji:(NSString*)emoji {
  XNSpace* space = [[XNSpace alloc] init];
  space.identifier = ++_nextSpaceID;
  space.name = name;
  space.emoji = emoji.length ? emoji : @"✨";
  return space;
}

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
// each section in tab strip order. The current space follows the active tab.
- (void)rebuild {
  std::map<content::WebContents*, XNTab*> previous;
  previous.swap(_tabs);
  NSMutableDictionary<NSNumber*, NSMutableArray<XNTab*>*>* pinned =
      [NSMutableDictionary dictionary];
  NSMutableDictionary<NSNumber*, NSMutableArray<XNTab*>*>* unpinned =
      [NSMutableDictionary dictionary];
  for (XNSpace* space in _spaces) {
    pinned[@(space.identifier)] = [NSMutableArray array];
    unpinned[@(space.identifier)] = [NSMutableArray array];
  }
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
      if (![self spaceWithID:data->space_id]) {
        data->space_id = [self spaceIDForUntaggedTabAt:i];
      }
      auto it = previous.find(contents);
      XNTab* tab = it != previous.end() ? it->second : [[XNTab alloc] init];
      [self updateTab:tab fromContents:contents];
      tab.pinned = data->pinned;
      _tabs[contents] = tab;
      NSNumber* key = @(data->space_id);
      [(data->pinned ? pinned : unpinned)[key] addObject:tab];
    }
  }

  XNTab* activeTab = nullptr;
  if (active) {
    auto it = _tabs.find(active);
    if (it != _tabs.end()) {
      activeTab = it->second;
      _currentSpaceID = TabData(active)->space_id;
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
    if (activeTab && space.identifier == _currentSpaceID) {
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

  // Stamp activity for auto-archiving, like the mock model.
  if (activeTab != _trackedActive) {
    NSDate* now = [NSDate date];
    _trackedActive.lastActiveDate = now;
    activeTab.lastActiveDate = now;
    _trackedActive = activeTab;
  }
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
  return @[];  // Not backed by Chromium yet.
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
  return nil;
}

- (void)selectFavorite:(XNTab*)favorite {
}

- (void)closeSelectedFavorite {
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
  NSMutableArray<XNTab*>* archived = [NSMutableArray array];
  for (const auto& [contents, tab] : _tabs) {
    if (contents != active && !tab.pinned &&
        [tab.lastActiveDate compare:cutoff] == NSOrderedAscending) {
      stale.push_back(contents);
      XNTab* copy = [XNTab tabWithTitle:tab.title
                                    url:tab.url
                           faviconColor:tab.faviconColor];
      copy.favicon = tab.favicon;
      copy.lastActiveDate = tab.lastActiveDate;
      [archived addObject:copy];
    }
  }
  if (stale.empty()) {
    return;
  }
  for (content::WebContents* contents : stale) {
    int index = _tabStrip ? _tabStrip->GetIndexOfWebContents(contents)
                          : TabStripModel::kNoTab;
    if (index != TabStripModel::kNoTab) {
      _tabStrip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
    }
  }
  [archived sortUsingComparator:^NSComparisonResult(XNTab* a, XNTab* b) {
    return [b.lastActiveDate compare:a.lastActiveDate];
  }];
  [_archivedTabs replaceObjectsInRange:NSMakeRange(0, 0)
                  withObjectsFromArray:archived];
  if (_archivedTabs.count > kMaxArchivedTabs) {
    [_archivedTabs
        removeObjectsInRange:NSMakeRange(kMaxArchivedTabs,
                                         _archivedTabs.count - kMaxArchivedTabs)];
  }
  [self rebuildAndNotify];
}

- (void)restoreArchivedTabAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_archivedTabs.count) {
    return;
  }
  XNTab* tab = _archivedTabs[index];
  [_archivedTabs removeObjectAtIndex:index];
  [self addNewTabWithURL:tab.isNewTabPage ? nil : tab.url];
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
  XNSpace* space = [self makeSpaceNamed:name emoji:emoji];
  [_spaces addObject:space];
  _currentSpaceID = space.identifier;
  [self openURL:GURL() inSpace:space.identifier];
  [self rebuildAndNotify];
}

#pragma mark Tabs

- (void)selectTab:(XNTab*)tab {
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
