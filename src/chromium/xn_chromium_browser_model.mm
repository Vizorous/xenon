// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"

#include "base/auto_reset.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <initializer_list>
#include <map>
#include <set>
#include <unordered_map>
#include <vector>
#include <memory>
#include <vector>

#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/raw_ptr.h"
#include "base/task/cancelable_task_tracker.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "components/favicon/core/favicon_service.h"
#include "components/favicon_base/favicon_types.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_autocomplete.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_services.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_tab_media.h"
#include "base/callback_list.h"
#include "base/command_line.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/tab_list/tab_removed_reason.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/navigation_entry.h"
#include "ui/base/base_window.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/autocomplete/autocomplete_classifier_factory.h"
#include "chrome/browser/prefs/session_startup_pref.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/shell_integration.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/navigator/browser_navigator.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model_observer.h"
#include "chrome/browser/ui/tabs/tab_strip_user_gesture_details.h"
#include "chrome/common/webui_url_constants.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/ui/singleton_tabs.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/chrome_pages.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_pathfinder.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_welcome_favicons.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_helium_settings.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/host_zoom_map.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/omnibox/browser/autocomplete_classifier.h"
#include "components/omnibox/browser/autocomplete_match.h"
#include "components/tabs/public/tab_interface.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_link_peek.h"
#include "chrome/browser/ui/thumbnails/thumbnail_tab_helper.h"
#include "components/viz/common/frame_sinks/copy_output_result.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/render_widget_host_view.h"
#include "skia/ext/skia_utils_mac.h"
#include "third_party/skia/include/core/SkColor.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "third_party/metrics_proto/omnibox_event.pb.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "url/gurl.h"
#include "url/url_constants.h"

#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

namespace {

// Favicons cached for history / unloaded rows / the command bar.
constexpr NSUInteger kFaviconCacheLimit = 500;
constexpr uint32_t kUserClose = TabCloseTypes::CLOSE_USER_GESTURE |
                                TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB;

// Cache key of a page's favicon: its host (one icon per site, so thousands
// of page URLs of a site share an entry); the whole spec for host-less URLs.
NSString* FaviconCacheKey(const GURL& gurl) {
  return base::SysUTF8ToNSString(gurl.has_host() ? gurl.host() : gurl.spec());
}
// Saved favicons are this many pixels square (16pt at 2x).
constexpr NSInteger kFaviconPixels = 32;

// Xenon metadata carried by each WebContents: the item (XNProfileState) it
// shows. It follows the tab into another window (items are per profile).
class XenonTabData : public content::WebContentsUserData<XenonTabData>,
                     public content::WebContentsObserver {
 public:
  ~XenonTabData() override = default;

  // Only a confirmed deletion commits a requested archive. A cancelled
  // beforeunload must not turn a later ordinary close into an archive.
  XNStoredArchivedTab* pending_archive = nil;
  bool empty_on_close = false;
  void CancelClose() {
    pending_archive = nil;
    empty_on_close = false;
  }
  void BeforeUnloadFired(bool proceed) override {
    if (!proceed) CancelClose();
  }

  bool initialized = false;
  // A favorite's or a tab's item id ("" = not mapped yet).
  std::string item_id;
  // Validated when the strip changes. The profile owns the record.
  __weak XNStoredItem* item = nil;
  // A WebContents with no row: it only keeps the (hidden) window alive while
  // the empty state shows (a Chromium window cannot have zero tabs). Never
  // gets an item; closed as soon as a real tab is shown.
  bool orphan = false;

 private:
  friend class content::WebContentsUserData<XenonTabData>;
  explicit XenonTabData(content::WebContents* contents)
      : content::WebContentsUserData<XenonTabData>(*contents),
        content::WebContentsObserver(contents) {}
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

NSString* NS(std::string_view s) {
  return base::SysUTF8ToNSString(std::string(s));
}

// A New Tab page nobody used yet (no navigation, no history): a row click
// may replace it instead of leaving it behind.
BOOL IsUntouchedNewTab(content::WebContents* contents) {
  return contents && IsNewTabURL(contents->GetVisibleURL()) &&
         contents->GetController().GetEntryCount() <= 1 &&
         !contents->GetController().CanGoBack();
}

// Nothing committed yet (a page just opened from its item).
BOOL HasNoCommit(content::WebContents* contents) {
  content::NavigationEntry* entry =
      contents->GetController().GetLastCommittedEntry();
  return !entry || entry->IsInitialEntry();
}

// |image| as a kFaviconPixels PNG (what the state file keeps).
NSData* FaviconPNG(NSImage* image) {
  if (!image) {
    return nil;
  }
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:nullptr
                    pixelsWide:kFaviconPixels
                    pixelsHigh:kFaviconPixels
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSDeviceRGBColorSpace
                   bytesPerRow:0
                  bitsPerPixel:0];
  if (!rep) {
    return nil;
  }
  NSGraphicsContext* context =
      [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext = context;
  context.imageInterpolation = NSImageInterpolationHigh;
  [image drawInRect:NSMakeRect(0, 0, kFaviconPixels, kFaviconPixels)
           fromRect:NSZeroRect
          operation:NSCompositingOperationCopy
           fraction:1];
  [NSGraphicsContext restoreGraphicsState];
  return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

}  // namespace

// A strict LRU with a hard count limit (NSCache's countLimit is only a hint
// and kept every one of 4000 small entries in testing).
@interface XNLRUCache<KeyType, ObjectType> : NSObject
- (instancetype)initWithLimit:(NSUInteger)limit;
- (nullable ObjectType)objectForKey:(KeyType)key;
- (void)setObject:(ObjectType)object forKey:(KeyType)key;
- (void)removeObjectForKey:(KeyType)key;
@property(nonatomic, readonly) NSUInteger count;
@end

@implementation XNLRUCache {
  NSUInteger _limit;
  NSMutableDictionary* _objects;
  NSMutableOrderedSet* _order;  // Least recently used first.
}
- (instancetype)initWithLimit:(NSUInteger)limit {
  if ((self = [super init])) {
    _limit = limit;
    _objects = [NSMutableDictionary dictionary];
    _order = [NSMutableOrderedSet orderedSet];
  }
  return self;
}
- (NSUInteger)count {
  return _objects.count;
}
- (id)objectForKey:(id)key {
  id object = _objects[key];
  if (object && ![_order.lastObject isEqual:key]) {
    [_order removeObject:key];
    [_order addObject:key];
  }
  return object;
}
- (void)setObject:(id)object forKey:(id)key {
  _objects[key] = object;
  [_order removeObject:key];
  [_order addObject:key];
  while (_order.count > _limit) {
    [_objects removeObjectForKey:_order.firstObject];
    [_order removeObjectAtIndex:0];
  }
}
- (void)removeObjectForKey:(id)key {
  [_objects removeObjectForKey:key];
  [_order removeObject:key];
}
@end

@interface XNChromiumBrowserModel () <XNTabMediaObserver>
- (void)loadProgressChanged:(double)progress
                forContents:(content::WebContents*)contents;
- (void)tabStripModelChanged;
- (void)tabStripModelChangedWithDirty:(std::vector<content::WebContents*>)dirty
                               simple:(BOOL)simple;
- (void)unloadedFaviconArrived;
- (void)tabContentsClosed:(content::WebContents*)contents wasActive:(BOOL)wasActive;
- (void)stripSelectionChanged;
- (void)contentsReplaced:(content::WebContents*)old
                    with:(content::WebContents*)replacement;
- (void)tabChanged;
- (void)tabStripModelDestroyed;
- (BOOL)hasLoadedItem:(NSString*)itemID;
@end

namespace {

// Real load progress of the active tab (WebContentsObserver).
class XNProgressObserver : public content::WebContentsObserver {
 public:
  explicit XNProgressObserver(XNChromiumBrowserModel* owner) : owner_(owner) {}
  ~XNProgressObserver() override = default;
  void Watch(content::WebContents* contents) {
    if (web_contents() != contents) {
      Observe(contents);
    }
  }
  void LoadProgressChanged(double progress) override {
    [owner_ loadProgressChanged:progress forContents:web_contents()];
  }

 private:
  __weak XNChromiumBrowserModel* owner_;
};

// Forwards TabStripModel notifications to the model.
class XNTabStripObserver : public TabStripModelObserver {
 public:
  explicit XNTabStripObserver(XNChromiumBrowserModel* owner) : owner_(owner) {}
  ~XNTabStripObserver() override = default;

  void OnTabStripModelChanged(TabStripModel* model,
                              const TabStripModelChange& change,
                              const TabStripSelectionChange& selection) override {
    if (selection.active_tab_changed()) {
      [owner_ stripSelectionChanged];
    }
    if (change.type() == TabStripModelChange::kRemoved) {
      for (const auto& removed : change.GetRemove()->contents) {
        if (removed.contents &&
            (removed.remove_reason == TabRemovedReason::kDeleted ||
             removed.remove_reason ==
                 TabRemovedReason::kDeletedAndExpandSidePanel)) {
          [owner_ tabContentsClosed:removed.contents wasActive:removed.contents == selection.old_contents];
        } else if (removed.contents) {
          // Detach / transfer is not a close.
          TabData(removed.contents)->CancelClose();
        }
      }
    } else if (change.type() == TabStripModelChange::kReplaced) {
      const TabStripModelChange::Replace* replace = change.GetReplace();
      [owner_ contentsReplaced:replace->old_contents
                          with:replace->new_contents];
    }
    // Insert / remove / move / selection only touch the tabs they name;
    // anything else (replace, group, ...) is rebuilt in full.
    std::vector<content::WebContents*> dirty;
    bool simple = true;
    switch (change.type()) {
      case TabStripModelChange::kInserted:
        for (const auto& inserted : change.GetInsert()->contents) {
          dirty.push_back(inserted.contents);
          xenon::AttachPathfinder(inserted.contents);  // Pathfinder observes it.
        }
        break;
      case TabStripModelChange::kRemoved:
      case TabStripModelChange::kMoved:
      case TabStripModelChange::kSelectionOnly:
        break;
      default:
        simple = false;
        break;
    }
    [owner_ tabStripModelChangedWithDirty:std::move(dirty) simple:simple];
  }
  void OnTabCloseCancelled(const tabs::TabInterface* tab) override {
    if (auto* contents = tab->GetContents()) TabData(contents)->CancelClose();
  }

  void OnTabChangedAt(tabs::TabInterface* tab,
                      TabChangeType change_type) override {
    [owner_ tabChangedForContents:tab ? tab->GetContents() : nullptr];
  }
  void OnTabStripModelDestroyed(TabStripModel* model) override {
    [owner_ tabStripModelDestroyed];
  }

 private:
  __weak XNChromiumBrowserModel* owner_;
};

}  // namespace

void XNApplyStoredSpaceLook(XNStoredSpace* stored, XNSpace* space) {
  space.name = stored.name;
  space.emoji = stored.emoji;
  NSMutableArray* points = [NSMutableArray array];
  for (NSString* hex in stored.backgroundHexes) {
    if (NSColor* c = XNColorFromHexString(XNMigratedSpaceHex(hex))) {
      [points addObject:c];
    }
  }
  space.backgroundPoints = XNCleanBackgroundPoints(points);
  space.patternID = XNCleanPatternID(stored.patternID);
  space.patternOpacity = XNCleanPatternOpacity(stored.patternOpacity);
  space.backgroundSeed = XNCleanBackgroundSeed(stored.backgroundSeed);
  space.glassLevel = XNCleanGlassLevel(stored.glassLevel);
  space.panelBlur = XNCleanPanelBlur(stored.panelBlur);
  space.textStyle = stored.textStyle;
  space.pinnedCollapsed = stored.pinnedCollapsed;
  space.profileIdentifier = stored.profileDir;
}

namespace {
// ThemeService::BrowserColorScheme (0 system, 1 light, 2 dark) as Xenon's
// appearance choice.
XNAppearanceChoice AppearanceForScheme(int scheme) {
  switch (static_cast<ThemeService::BrowserColorScheme>(scheme)) {
    case ThemeService::BrowserColorScheme::kLight:
      return XNAppearanceChoiceLight;
    case ThemeService::BrowserColorScheme::kDark:
      return XNAppearanceChoiceDark;
    case ThemeService::BrowserColorScheme::kSystem:
    default:
      return XNAppearanceChoiceSystem;
  }
}

// The Chromium command a toolbar menu command runs.
int CommandFor(XNBrowserCommand command) {
  switch (command) {
    case XNBrowserCommandNewTab: return IDC_NEW_TAB;
    case XNBrowserCommandNewWindow: return IDC_NEW_WINDOW;
    case XNBrowserCommandNewIncognitoWindow: return IDC_NEW_INCOGNITO_WINDOW;
    case XNBrowserCommandShowHistory: return IDC_SHOW_HISTORY;
    case XNBrowserCommandShowDownloads: return IDC_SHOW_DOWNLOADS;
    case XNBrowserCommandShowBookmarks: return IDC_SHOW_BOOKMARK_MANAGER;
    case XNBrowserCommandZoomOut: return IDC_ZOOM_MINUS;
    case XNBrowserCommandZoomReset: return IDC_ZOOM_NORMAL;
    case XNBrowserCommandZoomIn: return IDC_ZOOM_PLUS;
    case XNBrowserCommandToggleFullscreen: return IDC_FULLSCREEN;
    case XNBrowserCommandPrint: return IDC_PRINT;
    case XNBrowserCommandFind: return IDC_FIND;
    case XNBrowserCommandSavePage: return IDC_SAVE_PAGE;
    case XNBrowserCommandShowExtensions: return IDC_MANAGE_EXTENSIONS;
    case XNBrowserCommandTaskManager: return IDC_TASK_MANAGER;
    case XNBrowserCommandDeveloperTools: return IDC_DEV_TOOLS;
    case XNBrowserCommandClearBrowsingData: return IDC_CLEAR_BROWSING_DATA;
    case XNBrowserCommandSettings: return IDC_OPTIONS;
    case XNBrowserCommandAbout: return IDC_ABOUT;
    case XNBrowserCommandHelp: return IDC_HELP_PAGE_VIA_MENU;
    case XNBrowserCommandQuit: return IDC_EXIT;
  }
  return 0;
}

enum DeferredUpdate : unsigned {
  kExtensionsChanged = 1 << 0,
  kPagesChanged = 1 << 1,
  kOwnershipChanged = 1 << 2,
  kStripOrderChanged = 1 << 3,
};

// Keep the first equivalent in main-menu order, including submenus.
void CollectAccelerators(NSMenu* menu, NSMutableDictionary* items) {
  for (NSMenuItem* item in menu.itemArray) {
    if (item.tag && item.keyEquivalent.length && !items[@(item.tag)]) {
      items[@(item.tag)] = item;
    }
    if (item.submenu) {
      CollectAccelerators(item.submenu, items);
    }
  }
}
}  // namespace

int XNChromiumCommandForBrowserCommand(XNBrowserCommand command) {
  return CommandFor(command);
}

@implementation XNChromiumBrowserModel {
  raw_ptr<BrowserWindowInterface> _browser;
  raw_ptr<TabStripModel> _tabStrip;
  std::unique_ptr<XNTabStripObserver> _observer;
  std::unique_ptr<XNProgressObserver> _progressObserver;
  // The xenon.* settings (and the Helium / Chromium prefs Xenon maps to its
  // own UI), observed live.
  PrefChangeRegistrar _prefObserver;
  // Tests: record the Chromium command ids instead of running them.
  BOOL _logCommandsOnly;
  NSMutableArray<NSNumber*>* _commandLog;
  // Loaded tabs: the XNTab of each WebContents (a favorite's tile, or the
  // row of a tab item).
  std::map<content::WebContents*, XNTab*> _tabs;
  // Spaces, folders, favorites, tab items and the archive, shared by every
  // window of the profile (persisted). See xn_profile_state.h.
  XNProfileState* _state;
  // One XNTab per tab item this window owns (loaded or not), stable so rows
  // keep their identity when an item loads.
  NSMutableDictionary<NSString*, XNTab*>* _itemTabs;
  // One XNTab per favorite id (stable for the tiles).
  NSMutableDictionary<NSString*, XNTab*>* _favoriteTabs;
  // The registry id of this engine's Space (0: private window, no registry).
  NSInteger _spaceID;
  // One of our own commands is opening a tab: it goes to the top of the
  // unpinned section, not after its opener.
  BOOL _openingTab;
  // The last item the running rebuild put at the top of the unpinned section.
  XNStoredItem* _lastTopItem;
  // Item a WebContents opened by our own command shows (loading a row or a
  // favorite).
  NSString* _pendingItemID;
  // The last tab shown; the empty state keeps it as the row to go back to.
  __weak XNTab* _lastActive;
  // No tab is shown (a space with nothing open, the last shown tab closed):
  // the UI shows the empty state; the strip's active WebContents stays
  // hidden behind it. Reset when a tab is shown.
  BOOL _emptyState;
  NSSet<NSString*>* _pinnedFolderIDs;
  NSMutableArray<XNStoredArchivedTab*>* _archiveBatch;
  // The state's archive records behind |_archivedTabs| (this Space's only).
  NSArray<XNStoredArchivedTab*>* _archivedRecords;
  unsigned _pendingUpdates;
  // Incremental updates: WebContents whose page state must be re-read at the
  // next rebuild; |_fullDirty| = re-read everything (anything that is not a
  // plain insert / remove / move / per-tab change).
  std::set<content::WebContents*> _dirtyContents;
  BOOL _fullDirty;
  BOOL _forceFullNotify;
  NSMutableArray<XNTab*>* _refreshedTabs;
  // Fingerprint of everything the sidebar's structure shows (see
  // -structureSignature), to tell a content-only update from a structural one.
  std::vector<uintptr_t> _structureSignature;
  NSUInteger _fullRebuildCount;
  NSUInteger _incrementalUpdateCount;
  NSUInteger _tabsRefreshedCount;
  BOOL _windowGone;
  // Last URL recorded in |_history| per tab.
  NSMapTable<XNTab*, NSString*>* _recordedURLs;
  std::unique_ptr<xenon::ChromiumServices> _services;
  // Favicons by site (host; the page URL spec when it has no host), for
  // history / typed URLs / unloaded rows. Bounded (kFaviconCacheLimit).
  XNLRUCache<NSString*, NSImage*>* _faviconCache;
  // Site key -> when the database had no favicon (retried after a while).
  XNLRUCache<NSString*, NSDate*>* _faviconMisses;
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
    _itemTabs = [NSMutableDictionary dictionary];
    _favoriteTabs = [NSMutableDictionary dictionary];
    _recordedURLs = [NSMapTable weakToStrongObjectsMapTable];
    _faviconCache = [[XNLRUCache alloc] initWithLimit:kFaviconCacheLimit];
    _faviconMisses = [[XNLRUCache alloc] initWithLimit:kFaviconCacheLimit];
    _faviconWaiters = [NSMutableDictionary dictionary];
    _faviconTracker = std::make_unique<base::CancelableTaskTracker>();
    // Real browser: neutral symbols instead of coloured placeholder boxes.
    XNTheme.symbolPlaceholders = YES;
    xenon::PrepareProfileState(browser->GetProfile());
    // Helium's settings are browser-wide (and its setup page never shows).
    xenon::helium_settings::Start();
    [self observePrefs];
    _state = [XNProfileState stateForProfile:browser->GetProfile()];
    [_state.windowModels addObject:self];
    _privateWindow = browser->GetProfile()->IsOffTheRecord() ||
                     browser->GetProfile()->IsGuestSession();
    if (!_privateWindow && XNSpaceRegistry.shared) {
      // Spaces are profiles: the state is bound to the profile's Space,
      // whose look lives in the registry.
      _spaceID = _state.space.identifier;
      [NSNotificationCenter.defaultCenter addObserver:self
                                             selector:@selector(registryChanged:)
                                                 name:XNSpaceRegistryDidChangeNotification
                                               object:nil];
    }
    [self syncSpaceFromState];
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
    xenon::EnsurePathfinder();
    for (int i = 0; i < _tabStrip->count(); ++i) {
      xenon::AttachPathfinder(_tabStrip->GetWebContentsAt(i));
    }
    __weak XNChromiumBrowserModel* weakSelf = self;
    xenon::ChromiumServices::Callbacks callbacks;
    callbacks.tabs_changed = base::BindRepeating(^{
      [weakSelf tabChanged];
    });
    callbacks.tab_changed = base::BindRepeating(^(content::WebContents* contents) {
      [weakSelf tabChangedForContents:contents];
    });
    callbacks.extensions_changed = base::BindRepeating(^{
      [weakSelf scheduleUpdate:kExtensionsChanged];
    });
    callbacks.downloads_changed = base::BindRepeating(^{
      [weakSelf emit:XNSpaceEventDownloads tabs:@[]];
    });
    if (browserView) {
      _services = std::make_unique<xenon::ChromiumServices>(
          browser, browserView, std::move(callbacks));
    }
    const auto* cl = base::CommandLine::ForCurrentProcess();
    if (cl->HasSwitch("archive-after")) {
      _archiveOverride = @([NS(cl->GetSwitchValueASCII("archive-after")) doubleValue]);
    }
    [self adoptUnownedItems];
    [self syncFoldersFromState];
    [self rebuild];
    [self syncArchive];
    [self emit:XNSpaceEventRefresh tabs:@[]];
    [self emit:XNSpaceEventExtensions tabs:@[]];
    [self emit:XNSpaceEventDownloads tabs:@[]];
  }
  return self;
}

- (void)dealloc {
  [self shutdown];
}

- (xenon::ChromiumServices*)services {
  return _services.get();
}

// Coalesce each source independently, preserving the order of first arrival.
// Clear its bit before notifying so a reentrant update gets another turn.
- (void)scheduleUpdate:(DeferredUpdate)update {
  if (_pendingUpdates & update) return;
  _pendingUpdates |= update;
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNChromiumBrowserModel* model = weakSelf;
    if (!model) return;
    model->_pendingUpdates &= ~update;
    switch (update) {
      case kExtensionsChanged: [model emit:XNSpaceEventExtensions tabs:@[]]; break;
      case kPagesChanged: [model flushPageChanges]; break;
      case kOwnershipChanged: [model->_state changed]; break;
      case kStripOrderChanged: [model syncStripOrder]; break;
    }
  });
}

- (void)shutdown {
  [self windowGone];
  [NSNotificationCenter.defaultCenter removeObserver:self];
  _faviconTracker.reset();
  [_faviconWaiters removeAllObjects];
  _services.reset();
  _prefObserver.Reset();
  [_archiveTimer invalidate];
  _archiveTimer = nil;
  if (_tabStrip && _observer) {
    _tabStrip->RemoveObserver(_observer.get());
  }
  _observer.reset();
  _progressObserver.reset();
  _tabStrip = nullptr;
  _browser = nullptr;
  _tabs.clear();
}

#pragma mark Tab strip notifications

- (void)tabStripModelChanged {
  [self tabStripModelChangedWithDirty:{} simple:NO];
}

- (void)tabStripModelChangedWithDirty:(std::vector<content::WebContents*>)dirty
                               simple:(BOOL)simple {
  // Structural changes are applied synchronously: callers such as "New Tab
  // Below" open a tab and immediately move it.
  if (!simple) {
    [self rebuildAndNotify];
    return;
  }
  _dirtyContents.insert(dirty.begin(), dirty.end());
  [self incrementalUpdateAndNotify];
}

// Structural callbacks synchronously rebuild _tabs and drain _dirtyContents.
// Only use queued addresses as keys until matched against the live bindings.
- (void)flushPageChanges {
  if (_fullDirty || _forceFullNotify) {
    [self incrementalUpdateAndNotify];
    return;
  }
  if (_dirtyContents.empty() || !_tabStrip) return;

  for (auto* key : _dirtyContents) {
    auto it = _tabs.find(key);
    if (it == _tabs.end()) continue;  // Closed or an empty-state placeholder.
    XenonTabData* data = TabData(it->first);
    XNStoredItem* item = data->item;
    if (!item || data->orphan || it->second.isFavorite || item.owner != self ||
        ![item.identifier isEqualToString:it->second.itemID]) {
      [self incrementalUpdateAndNotify];
      return;
    }
  }
  std::set<content::WebContents*> pending;
  pending.swap(_dirtyContents);
  _incrementalUpdateCount++;
  _pageUpdateCount++;
  _refreshedTabs = [NSMutableArray array];
  const BOOL frozen = [self stateFrozen];
  BOOL dirty = NO;
  for (auto* key : pending) {
    auto it = _tabs.find(key);
    if (it == _tabs.end()) continue;
    auto* contents = it->first;
    XNStoredItem* item = TabData(contents)->item;
    if (!frozen) dirty |= [self updateItem:item fromContents:contents];
    [self refreshRow:it->second item:item contents:contents];
  }
  if (dirty) [_state setNeedsSave];
  if (_refreshedTabs.count) [self emit:XNSpaceEventTabs tabs:_refreshedTabs];
}

// A change with an unknown cause (bookmarks, services):
// everything is re-read.
- (void)tabChanged {
  _fullDirty = YES;
  [self scheduleUpdate:kPagesChanged];
}

// One tab's page state changed (title, loading, favicon, URL).
- (void)tabChangedForContents:(content::WebContents*)contents {
  if (!contents) {
    [self tabChanged];
    return;
  }
  _dirtyContents.insert(contents);
  [self scheduleUpdate:kPagesChanged];
}

// An icon for an unloaded row / favorite arrived: those rows refill from the
// cache on every rebuild, no loaded tab needs re-reading.
- (void)unloadedFaviconArrived {
  _forceFullNotify = YES;  // Rows / favorite tiles that are not "refreshed".
  [self scheduleUpdate:kPagesChanged];
}

- (void)tabStripModelDestroyed {
  [self windowGone];
  _faviconTracker.reset();
  [_faviconWaiters removeAllObjects];
  _services.reset();
  _observer.reset();
  _progressObserver.reset();
  _tabStrip = nullptr;
  _browser = nullptr;
  _tabs.clear();
}

#pragma mark Profile state

// Items are not touched while the window closes or the browser quits: tabs
// vanish then, but their items stay (see -windowGone).
- (BOOL)stateFrozen {
  return !_tabStrip || _tabStrip->closing_all() ||
         browser_shutdown::IsTryingToQuit() ||
         browser_shutdown::HasShutdownStarted();
}

- (NSUInteger)unpinnedTabCount {
  NSUInteger count = 0;
  for (XNStoredItem* item in _state.tabs) {
    count += item.owner == self && !item.pinned && ![item.url isEqualToString:XNNewTabURL];
  }
  return count;
}

// The window is going away. Quitting keeps its tabs (they come back,
// unloaded, in the first window of the next run). A window the user closes
// takes its unpinned tabs with it; its pinned tabs stay, unloaded: another
// window of the Space takes them over, else the next one opened. A Browser
// that goes by itself leaves all its tabs to its replacement.
- (void)windowGone {
  if (_windowGone || !_state) {
    return;
  }
  _windowGone = YES;
  [_state.windowModels removeObject:self];
  const BOOL quitting = browser_shutdown::IsTryingToQuit() ||
                        browser_shutdown::HasShutdownStarted();
  if (!quitting) {
    XNChromiumBrowserModel* heir = _state.windowModels.allObjects.firstObject;
    const BOOL removes = _removesUnpinnedTabsOnClose || heir;
    for (XNStoredItem* item in [_state.tabs copy]) {
      if (item.owner != self) {
        continue;
      }
      if (removes && !item.pinned) {
        [_state.tabs removeObjectIdenticalTo:item];
      } else {
        if (item.active) {
          item.lastActive = [NSDate date];
        }
        item.active = NO;
        item.owner = nil;
      }
    }
    [_state setNeedsSave];
    [heir adoptPendingTabs];
  }
  [_state flush];
}

// Saved tabs nobody shows (all of them at launch; a closed last window's
// later) become this window's rows.
- (NSUInteger)adoptUnownedItems {
  if (!_state.loaded || _windowGone || !_tabStrip) {
    return 0;
  }
  NSUInteger adopted = 0;
  for (XNStoredItem* item in _state.tabs) {
    if (!item.owner) {
      item.owner = self;
      ++adopted;
    }
  }
  return adopted;
}

- (BOOL)hasLoadedItem:(NSString*)itemID {
  for (const auto& [contents, tab] : _tabs) {
    if ([tab.itemID isEqualToString:itemID] && !tab.isFavorite) {
      return YES;
    }
  }
  return NO;
}

// The Space's look: the registry's (browser-wide), else the state's
// (private windows).
- (void)syncSpaceFromState {
  _space.identifier = _state.space.identifier;
  XNApplyStoredSpaceLook(_spaceID ? [XNSpaceRegistry.shared spaceWithID:_spaceID] : _state.space,
                         _space);
}

- (void)syncArchive {
  // Records are immutable after insertion. Retain the same menu targets and
  // decoded favicons across unrelated profile changes.
  if ([_archivedRecords isEqualToArray:_state.archive]) return;
  _archivedRecords = [_state.archive copy];
  [_archivedTabs removeAllObjects];
  for (XNStoredArchivedTab* stored in _archivedRecords) {
    XNTab* tab = [XNTab tabWithTitle:stored.title
                                 url:stored.url
                        faviconColor:XNFaviconColorForURL(stored.url)];
    tab.lastActiveDate = stored.date;
    NSImage* saved = nil;
    if (stored.faviconPNG.length) {
      saved = [[NSImage alloc] initWithData:stored.faviconPNG];
      saved.size = NSMakeSize(16, 16);
    }
    tab.favicon = saved ?: [self faviconForPageURL:stored.url completion:nil];
    [_archivedTabs addObject:tab];
  }
}

- (void)profileStateChanged:(NSNotification*)note {
  [self syncFoldersFromState];
  [self syncArchive];
  [self rebuildAndNotify];
}

// The file has been read: its tabs become this window's rows (the first
// window's), unloaded.
- (void)profileStateLoaded:(NSNotification*)note {
  [self adoptRestoredTabs];
}

- (void)adoptPendingTabs {
  if ([self stateFrozen]) return;
  for (XNStoredItem* item in _state.tabs) {
    if (!item.owner) {
      [self adoptRestoredTabs];
      return;
    }
  }
}

- (void)adoptRestoredTabs {
  [self syncSpaceFromState];
  const NSUInteger adopted = [self adoptUnownedItems];
  [self syncFoldersFromState];
  [self syncArchive];
  // A profile with saved tabs and no active one (a profile switch, a start):
  // Chromium's startup New Tab page is not shown; the rows fill the sidebar
  // and the empty state shows until one is picked. A profile with nothing
  // saved keeps its New Tab page.
  if (adopted > 0 && _tabStrip && _tabStrip->count() == 1) {
    content::WebContents* startup = _tabStrip->GetWebContentsAt(0);
    XenonTabData* data = TabData(startup);
    XNStoredItem* item = [_state tabWithID:NS(data->item_id)];
    if (IsUntouchedNewTab(startup) && !data->orphan &&
        (!item || (!item.pinned && item.owner == self))) {
      if (item) {
        [_state.tabs removeObjectIdenticalTo:item];
      }
      data->orphan = true;
      data->item_id.clear();
      _emptyState = YES;
      [_state setNeedsSave];
    }
  }
  [self rebuildAndNotify];
}

- (void)tabContentsClosed:(content::WebContents*)contents wasActive:(BOOL)wasActive {
  if ([self stateFrozen]) {
    return;  // Window closing / quitting: see -windowGone.
  }
  XenonTabData* data = XenonTabData::FromWebContents(contents);
  // A declined close must leave the current page visible. A delayed close
  // must never hide a different page the user selected in the meantime.
  if (wasActive && data && data->empty_on_close) _emptyState = YES;
  XNStoredItem* item = data ? [_state tabWithID:NS(data->item_id)] : nil;
  // A favorite's page closing leaves the favorite alone, and closing a pinned
  // tab only unloads it: the item stays pinned in its space.
  if (item && item.owner == self && !item.pinned) {
    if (data->pending_archive && data->item == item) {
      if (_archiveBatch) {
        [_archiveBatch addObject:data->pending_archive];
      } else {
        // A delayed approval arrived after the original batch returned.
        [_state.archive insertObject:data->pending_archive atIndex:0];
        [self scheduleUpdate:kOwnershipChanged];
      }
      data->pending_archive = nil;
    }
    [_state.tabs removeObjectIdenticalTo:item];
    [_state setNeedsSave];
  }
}

// Chromium (or one of our commands) made another tab the active one: a tab is
// shown again, so the empty state ends.
- (void)stripSelectionChanged {
  _emptyState = NO;
}

- (void)contentsReplaced:(content::WebContents*)old
                    with:(content::WebContents*)replacement {
  XenonTabData* data = old ? XenonTabData::FromWebContents(old) : nullptr;
  if (!data || !replacement) {
    return;
  }
  XenonTabData* copy = TabData(replacement);
  copy->initialized = data->initialized;
  copy->item_id = data->item_id;
}

#pragma mark Items

// Tab items this window lists, pinned or not, in order.
- (NSArray<XNStoredItem*>*)itemsPinned:(BOOL)pinned excluding:(XNStoredItem*)excluded {
  NSMutableArray<XNStoredItem*>* out = [NSMutableArray array];
  for (XNStoredItem* item in _state.tabs) {
    if (item != excluded && item.owner == self && item.pinned == pinned) {
      [out addObject:item];
    }
  }
  return out;
}

// The index counts this window's remaining rows in the destination section.
- (void)placeItems:(NSArray<XNStoredItem*>*)items pinned:(BOOL)pinned atIndex:(NSInteger)index {
  [_state.tabs removeObjectsInArray:items];
  NSUInteger at = _state.tabs.count;
  NSUInteger pos = 0;
  for (XNStoredItem* row in _state.tabs) {
    ++pos;
    if (row.owner != self || row.pinned != pinned) continue;
    at = pos;
    if (index-- <= 0) {
      --at;
      break;
    }
  }
  for (XNStoredItem* item in items) {
    item.pinned = pinned;
    item.owner = self;
  }
  NSIndexSet* positions = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(at, items.count)];
  [_state.tabs insertObjects:items atIndexes:positions];
  [_state setNeedsSave];
}

- (void)placeItem:(XNStoredItem*)item pinned:(BOOL)pinned atIndex:(NSInteger)index {
  if (item.folderID && (!pinned || ![_pinnedFolderIDs containsObject:item.folderID])) {
    item.folderID = nil;
  }
  [self placeItems:@[ item ] pinned:pinned atIndex:index];
}

- (XNStoredItem*)itemForTab:(XNTab*)tab {
  return tab && !tab.isFavorite ? [_state tabWithID:tab.itemID] : nil;
}

// A WebContents that maps to no item (a new tab, a removed favorite's page,
// after a reset): a new unpinned tab item of this window. It goes to the top
// of the unpinned section; a tab Chromium opened from a page goes after the
// nearest earlier unpinned tab in the strip (link order). Several new ones in
// one rebuild keep their strip order.
- (XNStoredItem*)newItemForContents:(content::WebContents*)contents
                       atStripIndex:(int)index {
  XNStoredItem* item = [[XNStoredItem alloc] init];
  item.owner = self;
  [self updateItem:item fromContents:contents];
  if (!item.url.length) {
    const GURL& url = contents->GetVisibleURL();
    item.url = IsNewTabURL(url) ? XNNewTabURL : NS(url.spec());
    item.title = IsNewTabURL(url) ? @"New Tab" : item.url;
  }
  NSUInteger at = NSNotFound;
  BOOL atTop = NO;
  if (!_openingTab && _tabStrip->GetOpenerOfTabAt(index)) {
    for (int j = index - 1; j >= 0; --j) {
      XenonTabData* data =
          XenonTabData::FromWebContents(_tabStrip->GetWebContentsAt(j));
      XNStoredItem* before = data ? [_state tabWithID:NS(data->item_id)] : nil;
      if (before && before.owner == self && !before.pinned) {
        at = [_state.tabs indexOfObjectIdenticalTo:before] + 1;
        break;
      }
    }
  }
  if (at == NSNotFound) {
    atTop = YES;
    at = _lastTopItem ? [_state.tabs indexOfObjectIdenticalTo:_lastTopItem] : NSNotFound;
    if (at != NSNotFound) {
      ++at;
    } else {
      at = [_state.tabs indexOfObjectPassingTest:^BOOL(XNStoredItem* row, NSUInteger, BOOL*) {
        return row.owner == self && !row.pinned;
      }];
    }
  }
  [_state.tabs insertObject:item atIndex:std::min(at, _state.tabs.count)];
  if (atTop) _lastTopItem = item;
  [_state setNeedsSave];
  return item;
}

// Keeps |item| current with its page: URL, title, favicon. Returns YES when
// it changed. Nothing until the page committed (a freshly opened item keeps
// its saved title and icon meanwhile).
- (BOOL)updateItem:(XNStoredItem*)item fromContents:(content::WebContents*)contents {
  if (HasNoCommit(contents)) {
    return NO;
  }
  BOOL changed = NO;
  const GURL& gurl = contents->GetLastCommittedURL();
  NSString* url = IsNewTabURL(gurl) ? XNNewTabURL : NS(gurl.spec());
  if (![item.url isEqualToString:url]) {
    item.url = url;
    changed = YES;
  }
  if (!contents->IsLoading()) {
    NSString* title = base::SysUTF16ToNSString(contents->GetTitle());
    if (!title.length) {
      title = [url isEqualToString:XNNewTabURL]
                  ? @"New Tab"
                  : (gurl.has_host() ? NS(gurl.host()) : url);
    }
    if (![item.title isEqualToString:title]) {
      item.title = title;
      changed = YES;
    }
  }
  changed |= [self updateFaviconOfItem:item fromContents:contents];
  return changed;
}

- (BOOL)updateFaviconOfItem:(XNStoredItem*)item
               fromContents:(content::WebContents*)contents {
  content::NavigationEntry* entry =
      contents->GetController().GetLastCommittedEntry();
  if (!entry) {
    return NO;
  }
  const content::FaviconStatus& status = entry->GetFavicon();
  if (status.valid && !status.image.IsEmpty() && status.url.is_valid()) {
    NSString* iconURL = NS(status.url.spec());
    if ([item.faviconURL isEqualToString:iconURL] && item.faviconPNG.length) {
      return NO;
    }
    NSData* png = FaviconPNG(status.image.ToNSImage());
    if (!png.length) {
      return NO;
    }
    item.faviconURL = iconURL;
    item.faviconPNG = png;
    return YES;
  }
  // A finished page without an icon: drop the previous site's.
  if (!contents->IsLoading() && !status.valid && item.faviconPNG &&
      !IsNewTabURL(contents->GetLastCommittedURL())) {
    item.faviconURL = nil;
    item.faviconPNG = nil;
    return YES;
  }
  return NO;
}

// An unloaded favorite keeps its activity timestamp and last icon until
// the saved home icon arrives. Regular rows take both from the stored item.
- (void)fillTab:(XNTab*)tab fromItem:(XNStoredItem*)item favorite:(BOOL)favorite {
  if (![tab.url isEqualToString:item.url]) {
    tab.url = item.url;
  }
  BOOL ntp = !favorite && [item.url isEqualToString:XNNewTabURL];
  tab.title = (favorite || item.title.length) ? item.title : (ntp ? @"New Tab" : item.url);
  tab.loading = NO;
  tab.canGoBack = NO;
  tab.canGoForward = NO;
  tab.bookmarked = NO;
  tab.audible = NO;
  tab.muted = NO;
  tab.mediaPlaybackState = XNMediaPlaybackStateNone;
  tab.faviconColor = ntp ? XNHex(0x8e8e93, 1) : XNFaviconColorForURL(item.url);
  NSImage* favicon = item.faviconImage;
  if (!favicon && !ntp) {
    __weak XNChromiumBrowserModel* weakSelf = self;
    favicon = [self faviconForPageURL:item.url
                           completion:^(NSImage* image) {
                             [weakSelf unloadedFaviconArrived];
                           }];
  }
  if (!favorite || favicon || !tab.favicon) tab.favicon = favicon;
  if (!favorite) tab.lastActiveDate = item.lastActive;
  tab.unloaded = YES;
}

#pragma mark Mapping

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
  // Like Chrome's tab strip: the throbber follows ShouldShowLoadingUI(), which
  // is false for same-document navigations (pushState, #fragment) and
  // background fetches; IsLoading() alone is true for those too.
  tab.loading = contents->ShouldShowLoadingUI();
  tab.loadProgress = tab.loading ? contents->GetLoadProgress() : 0;
  tab.canGoBack = contents->GetController().CanGoBack();
  tab.canGoForward = contents->GetController().CanGoForward();
  const xenon::TabMediaState media = xenon::GetTabMediaState(contents, self);
  tab.audible = media.audible;
  tab.muted = media.muted;
  tab.mediaPlaybackState = media.playback;
  tab.unloaded = NO;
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
    [_faviconCache setObject:favicon forKey:FaviconCacheKey(gurl)];
  }
  // One history entry per finished navigation.
  if (!ntp && !tab.loading &&
      ![[_recordedURLs objectForKey:tab] isEqualToString:url]) {
    [_recordedURLs setObject:url forKey:tab];
    [_store recordVisit:url title:title color:tab.faviconColor];
  }
}

// Rebuilds every space's rows from the items this window owns (pinned
// first, each section in item order); a row is loaded when a WebContents of
// the strip shows its item. The current space follows the active tab
// (unless it is a favorite's page). Favorite pages are in the strip but in
// no space; their tiles come from the profile's favorites.
- (void)rebuild {
  _fullDirty = YES;
  [self rebuildIncrementally];
}

- (void)refreshRow:(XNTab*)tab item:(XNStoredItem*)item contents:(content::WebContents*)contents {
  [self updateTab:tab fromContents:contents];
  _tabsRefreshedCount++;
  [_refreshedTabs addObject:tab];
  if (HasNoCommit(contents) && item.title.length) tab.title = item.title;
  if (!tab.favicon) tab.favicon = item.faviconImage;
}

// Rebuilds the model. A tab's page state (updateItem / updateTab) is re-read
// only for the contents in |_dirtyContents|, or for all of them when
// |_fullDirty| (or the tab is new to the model). Structure, order and the
// item / space bookkeeping are always recomputed: that is cheap and keeps the
// result identical to a full rebuild.
- (void)rebuildIncrementally {
  const BOOL full = _fullDirty;
  std::set<content::WebContents*> dirtyContents;
  dirtyContents.swap(_dirtyContents);
  _fullDirty = NO;
  full ? _fullRebuildCount++ : _incrementalUpdateCount++;
  _refreshedTabs = [NSMutableArray array];
  _lastTopItem = nil;
  _tabs.clear();
  [self syncSpaceFromState];
  const BOOL frozen = [self stateFrozen];
  BOOL dirty = NO;
  BOOL ownershipChanged = NO;
  NSMutableSet<NSString*>* openFavorites = [NSMutableSet set];
  // Index once per structural update instead of scanning the profile per page.
  NSMutableDictionary<NSString*, XNStoredItem*>* records =
      [NSMutableDictionary dictionaryWithCapacity:_state.tabs.count];
  for (XNStoredItem* record in _state.tabs) records[record.identifier] = record;
  // Tab item id -> its WebContents in this window.
  NSMutableDictionary<NSString*, NSValue*>* loaded = [NSMutableDictionary dictionary];
  content::WebContents* active = nullptr;
  content::WebContents* stripActive = nullptr;  // Active even in the empty state.
  if (_tabStrip) {
    stripActive = _tabStrip->GetActiveWebContents();
    active = _emptyState ? nullptr : stripActive;
    if (_services) {
      _services->SetActiveWebContents(stripActive);
    }
    for (int i = 0; i < _tabStrip->count(); ++i) {
      content::WebContents* contents = _tabStrip->GetWebContentsAt(i);
      if (!contents) {
        continue;
      }
      XenonTabData* data = TabData(contents);
      if (data->orphan) {
        continue;  // No row, no item (see XenonTabData).
      }
      BOOL justInitialized = NO;
      if (!data->initialized) {
        data->initialized = true;
        justInitialized = YES;
        if (_pendingItemID) {
          data->item_id = base::SysNSStringToUTF8(_pendingItemID);
        }
      }
      NSString* itemID = NS(data->item_id);
      if (XNStoredItem* favorite = [_state favoriteWithID:itemID]) {
        if (![openFavorites containsObject:itemID]) {
          [openFavorites addObject:itemID];
          const BOOL knownTab = _favoriteTabs[itemID] != nil;
          XNTab* tab = [self favoriteTabForItem:favorite];
          if (full || !knownTab || justInitialized || dirtyContents.count(contents)) {
            [self updateTab:tab fromContents:contents];
            _tabsRefreshedCount++;
            [_refreshedTabs addObject:tab];
            if (HasNoCommit(contents)) {
              tab.title = favorite.title;
            }
            if (!tab.favicon) {
              tab.favicon =
                  favorite.faviconImage
                      ?: [self faviconForPageURL:favorite.url completion:nil];
            }
            // The tile keeps its saved page; only its icon follows the site.
            if (!frozen && GURL(base::SysNSStringToUTF8(favorite.url)).host() ==
                               contents->GetLastCommittedURL().host()) {
              dirty |= [self updateFaviconOfItem:favorite fromContents:contents];
            }
          }
          _tabs[contents] = tab;
          continue;
        }
        itemID = nil;  // A second copy: a normal tab.
      }
      XNStoredItem* item = itemID.length ? records[itemID] : nil;
      if (item && (loaded[itemID] ||
                   (item.owner && item.owner != self &&
                    [item.owner hasLoadedItem:itemID]))) {
        item = nil;  // Another WebContents shows it already: a new tab.
      }
      if (!item) {
        if (frozen) {
          continue;
        }
        item = [self newItemForContents:contents atStripIndex:i];
        records[item.identifier] = item;
        data->item_id = base::SysNSStringToUTF8(item.identifier);
      } else if (item.owner != self) {
        // Moved here from another window (or adopted).
        item.owner = self;
        ownershipChanged = YES;
      }
      data->item = item;
      loaded[item.identifier] = [NSValue valueWithPointer:contents];
      if (!frozen &&
          (full || justInitialized || !_itemTabs[item.identifier] ||
           dirtyContents.count(contents))) {
        dirty |= [self updateItem:item fromContents:contents];
      }
    }
  }

  // Rows: the items this window owns, pinned first.
  NSMutableArray<XNTab*>* rows = [NSMutableArray array];
  NSMutableArray<XNTab*>* unpinned = [NSMutableArray array];
  NSMutableDictionary<NSString*, XNTab*>* itemTabs = [NSMutableDictionary dictionary];
  for (XNStoredItem* item in _state.tabs) {
    if (item.owner != self) {
      continue;
    }
    XNTab* tab = _itemTabs[item.identifier];
    const BOOL freshTab = tab == nil;
    if (!tab) {
      tab = [[XNTab alloc] init];
      tab.itemID = item.identifier;
    }
    auto* contents = static_cast<content::WebContents*>(
        loaded[item.identifier].pointerValue);
    if (contents) {
      // An unloaded row that just got its page must be read too.
      if (full || freshTab || tab.unloaded || dirtyContents.count(contents)) {
        [self refreshRow:tab item:item contents:contents];
      }
      _tabs[contents] = tab;
    } else {
      [self fillTab:tab fromItem:item favorite:NO];
      if (freshTab) {
        [_refreshedTabs addObject:tab];
      }
    }
    if (!frozen) {
      item.active = contents && contents == active;
    }
    tab.pinned = item.pinned;
    tab.folderID = item.pinned && item.folderID && [_pinnedFolderIDs containsObject:item.folderID]
                       ? item.folderID : nil;
    itemTabs[item.identifier] = tab;
    [(item.pinned ? rows : unpinned) addObject:tab];
  }
  _itemTabs = itemTabs;

  // Favorite tiles: the open page's state, else the saved page.
  NSMutableArray<XNTab*>* favorites = [NSMutableArray array];
  for (XNStoredItem* record in _state.favorites) {
    XNTab* tab = [self favoriteTabForItem:record];
    if (![openFavorites containsObject:record.identifier]) {
      [self fillTab:tab fromItem:record favorite:YES];
    }
    [favorites addObject:tab];
  }
  for (NSString* fid in [_favoriteTabs allKeys]) {
    if (![_state favoriteWithID:fid]) {
      [_favoriteTabs removeObjectForKey:fid];
    }
  }

  auto shownIt = active ? _tabs.find(active) : _tabs.end();
  XNTab* activeTab = shownIt == _tabs.end() ? nil : shownIt->second;
  [rows addObjectsFromArray:unpinned];
  [_space.tabs setArray:rows];
  [_space.favorites setArray:favorites];
  _space.selectedFavorite = activeTab.isFavorite ? activeTab : nil;
  _lastActive = activeTab ?: _lastActive;
  // Only a loaded tab can be the active row.
  const NSUInteger index = [rows indexOfObjectIdenticalTo:_lastActive];
  _space.activeIndex =
      index == NSNotFound || rows[index].unloaded ? -1 : (NSInteger)index;

  XNTab* previous = _trackedActive;
  NSDate* now = [self trackActiveTab:activeTab];
  if (now && !frozen) {
    for (XNTab* tab : {previous, activeTab}) {
      if (!tab.itemID || tab.isFavorite) continue;
      if (XNStoredItem* item = records[tab.itemID]) {
        item.lastActive = now;
        dirty = YES;
      }
    }
  }

  if (!frozen) {
    if (dirty) {
      [_state setNeedsSave];
    }
    if (ownershipChanged) {
      [self scheduleUpdate:kOwnershipChanged];
    }
    // Reuse the loaded-page index while it is live. Most rebuilds already
    // match the hidden strip and need no deferred work or new reverse map.
    int slot = 0;
    for (XNTab* row in rows) {
      NSValue* page = loaded[row.itemID];
      if (!page) continue;
      if (slot >= _tabStrip->count() || _tabStrip->GetWebContentsAt(slot++) != page.pointerValue) {
        [self scheduleUpdate:kStripOrderChanged];
        break;
      }
    }
  }
}

// Everything the sidebar's structure and the toolbar's tab identity show:
// the Space's id / look / collapse state / active index, its rows (identity
// + pinned), the favorites and the active tab. Equal before and after an
// update = only tab contents changed.
- (std::vector<uintptr_t>)structureSignature {
  std::vector<uintptr_t> sig;
  sig.reserve(24 + 3 * _space.tabs.count + 4 * _space.folders.count + _space.favorites.count);
  sig.push_back((uintptr_t)(__bridge void*)_trackedActive);
  sig.push_back((uintptr_t)_space.identifier);
  sig.push_back([_space.name hash]);
  sig.push_back([_space.emoji hash]);
  sig.push_back([[[_space.backgroundPoints valueForKey:@"description"]
      componentsJoinedByString:@","] hash]);
  sig.push_back([_space.patternID hash]);
  sig.push_back((uintptr_t)(_space.patternOpacity * 1000));
  sig.push_back((uintptr_t)_space.backgroundSeed);
  sig.push_back((uintptr_t)(_space.glassLevel * 1000));
  sig.push_back((uintptr_t)(_space.panelBlur * 1000));
  sig.push_back((uintptr_t)_space.textStyle);
  sig.push_back((uintptr_t)_space.pinnedCollapsed);
  sig.push_back((uintptr_t)_space.activeIndex);
  sig.push_back(_space.tabs.count);
  for (XNTab* tab in _space.tabs) {
    sig.push_back((uintptr_t)(__bridge void*)tab);
    sig.push_back((uintptr_t)tab.pinned);
    sig.push_back([tab.folderID hash]);
  }
  sig.push_back(0xf0);
  for (XNFolder* folder in _space.folders) {
    sig.push_back((uintptr_t)(__bridge void*)folder);
    sig.push_back([folder.name hash]);
    sig.push_back([folder.parentID hash]);
    sig.push_back((uintptr_t)folder.collapsed);
  }
  sig.push_back(0xfa);
  for (XNTab* favorite in _space.favorites) {
    sig.push_back((uintptr_t)(__bridge void*)favorite);
  }
  return sig;
}

// Applies a plain insert / remove / move / per-tab change: re-reads only the
// dirty tabs, then tells the UI the narrowest thing that changed.
- (void)incrementalUpdateAndNotify {
  const BOOL full = _fullDirty;
  auto before = std::move(_structureSignature);
  [self rebuildIncrementally];
  _structureSignature = [self structureSignature];
  [self watchActiveProgress];
  BOOL anyFavorite = NO;
  for (XNTab* tab in _refreshedTabs) {
    anyFavorite |= tab.isFavorite;
  }
  const BOOL forceFull = _forceFullNotify;
  _forceFullNotify = NO;
  if (full || forceFull || anyFavorite || before != _structureSignature) {
    [self notify];
    return;
  }
  if (_refreshedTabs.count) {
    [self emit:XNSpaceEventTabs tabs:_refreshedTabs];
  }
}

- (void)watchActiveProgress {
  if (!_progressObserver) {
    _progressObserver = std::make_unique<XNProgressObserver>(self);
  }
  _progressObserver->Watch(_tabStrip ? _tabStrip->GetActiveWebContents()
                                     : nullptr);
}

- (NSUInteger)fullRebuildCount {
  return _fullRebuildCount;
}
- (NSUInteger)incrementalUpdateCount {
  return _incrementalUpdateCount;
}
- (NSUInteger)tabsRefreshedCount {
  return _tabsRefreshedCount;
}

- (void)testStoreFavicon:(NSImage*)image forPageURL:(NSString*)url {
  [_faviconCache
      setObject:image
         forKey:FaviconCacheKey(GURL(base::SysNSStringToUTF8(url)))];
}

- (NSImage*)testCachedFaviconForPageURL:(NSString*)url {
  return [_faviconCache
      objectForKey:FaviconCacheKey(GURL(base::SysNSStringToUTF8(url)))];
}

// What the sidebar / toolbar can observe of the model, as text.
- (NSArray<NSString*>*)stateDescription {
  NSMutableArray<NSString*>* lines = [NSMutableArray array];
  auto bgHexes = ^NSArray<NSString*>*(XNSpace* s) {
    NSMutableArray* hexes = [NSMutableArray array];
    for (NSColor* c in s.backgroundPoints) {
      [hexes addObject:XNHexStringForColor(c)];
    }
    return hexes;
  };
  auto describe = ^NSString*(XNTab* t) {
    return [NSString
        stringWithFormat:
            @"%@|%@|%@|load=%d|bm=%d|sec=%ld|back=%d fwd=%d|pin=%d|fav=%d|"
            @"unl=%d|icon=%d|id=%@|home=%@",
            t.title, t.url, t.faviconColor, t.loading,
            t.bookmarked, (long)t.securityState, t.canGoBack, t.canGoForward,
            t.pinned, t.isFavorite, t.unloaded, t.favicon != nil, t.itemID,
            t.homeURL];
  };
  [lines addObject:[NSString stringWithFormat:@"active=%@", _trackedActive.itemID]];
  [lines addObject:[NSString stringWithFormat:@"space %ld %@ %@ bg=%@ pat=%@/%.2f seed=%u active=%ld coll=%d",
                                              (long)_space.identifier, _space.name,
                                              _space.emoji,
                                              [bgHexes(_space) componentsJoinedByString:@","],
                                              _space.patternID,
                                              _space.patternOpacity,
                                              _space.backgroundSeed,
                                              (long)_space.activeIndex,
                                              _space.pinnedCollapsed]];
  for (XNTab* t in _space.tabs) {
    [lines addObject:describe(t)];
  }
  [lines addObject:@"favorites"];
  for (XNTab* t in _space.favorites) {
    [lines addObject:describe(t)];
  }
  return lines;
}

- (NSString*)testIncrementalMatchesFullRebuild {
  NSArray<NSString*>* incremental = [self stateDescription];
  [self rebuild];
  NSArray<NSString*>* full = [self stateDescription];
  [self watchActiveProgress];
  _structureSignature = [self structureSignature];
  if ([incremental isEqualToArray:full]) {
    return nil;
  }
  for (NSUInteger i = 0; i < MAX(incremental.count, full.count); ++i) {
    NSString* a = i < incremental.count ? incremental[i] : @"<none>";
    NSString* b = i < full.count ? full[i] : @"<none>";
    if (![a isEqualToString:b]) {
      return [NSString stringWithFormat:@"line %lu: incremental [%@] vs full [%@]",
                                        (unsigned long)i, a, b];
    }
  }
  return @"different";
}

// The hidden strip drives Chromium's next-tab and reopen behavior. Re-read
// the current order outside strip observers, since another move may have run.
- (void)syncStripOrder {
  if ([self stateFrozen]) {
    return;
  }
  std::unordered_map<void*, content::WebContents*> contentsOf;
  contentsOf.reserve(_tabs.size());
  for (const auto& [contents, tab] : _tabs) {
    contentsOf[(__bridge void*)tab] = contents;
  }
  std::vector<content::WebContents*> order;
  for (XNTab* tab in _space.tabs) {
    auto it = contentsOf.find((__bridge void*)tab);
    if (it != contentsOf.end()) {
      order.push_back(it->second);
    }
  }
  for (int i = 0; i < (int)order.size() && _tabStrip; ++i) {
    if (i < _tabStrip->count() && _tabStrip->GetWebContentsAt(i) == order[i]) continue;
    int from = _tabStrip->GetIndexOfWebContents(order[i]);
    if (from != TabStripModel::kNoTab && from != i) {
      _tabStrip->MoveWebContentsAt(from, i, /*select_after_move=*/false);
    }
  }
}

- (XNTab*)favoriteTabForItem:(XNStoredItem*)record {
  XNTab* tab = _favoriteTabs[record.identifier];
  if (!tab) {
    tab = [XNTab tabWithTitle:record.title
                          url:record.url
                 faviconColor:XNFaviconColorForURL(record.url)];
    _favoriteTabs[record.identifier] = tab;
  }
  tab.isFavorite = YES;
  tab.pinned = NO;
  tab.itemID = record.identifier;
  tab.homeURL = record.url;
  tab.homeTitle = record.title;
  return tab;
}

- (NSString*)favoriteIDForTab:(XNTab*)tab {
  return tab.itemID.length && _favoriteTabs[tab.itemID] == tab ? tab.itemID : nil;
}

- (content::WebContents*)contentsForFavoriteID:(NSString*)fid {
  std::string id = base::SysNSStringToUTF8(fid);
  for (const auto& [contents, tab] : _tabs) {
    XenonTabData* data = XenonTabData::FromWebContents(contents);
    if (data && data->item_id == id && tab.isFavorite) {
      return contents;
    }
  }
  return nullptr;
}

- (void)notify {
  [self emit:XNSpaceEventStructure tabs:@[]];
}

#pragma mark Folders

// Each window owns its row order. Only profile changes can replace the
// folder list, so ordinary page and media updates need no tree rebuild.
- (void)syncFoldersFromState {
  NSMutableArray* pinned = [NSMutableArray array];
  NSMutableSet* ids = [NSMutableSet set];
  for (XNFolder* folder in _state.folders) {
    if (folder.inFavorites) continue;
    [pinned addObject:folder];
    [ids addObject:folder.identifier];
  }
  _pinnedFolderIDs = ids;
  if (![_space.folders isEqualToArray:pinned]) [_space.folders setArray:pinned];
}

- (void)foldersChanged {
  NSMutableArray* folders = [NSMutableArray array];
  for (XNFolder* folder in _state.folders) {
    if (folder.inFavorites) [folders addObject:folder];
  }
  [folders addObjectsFromArray:_space.folders];
  [_state.folders setArray:folders];
  [_state changed];
}

- (void)pinTabs:(NSArray<XNTab*>*)tabs folderID:(NSString*)folderID atIndex:(NSInteger)index {
  if ([self stateFrozen]) return;
  NSMutableDictionary* owned = [NSMutableDictionary dictionary];
  for (XNStoredItem* item in _state.tabs) {
    if (item.owner == self) owned[item.identifier] = item;
  }
  NSMutableArray<XNStoredItem*>* items = [NSMutableArray arrayWithCapacity:tabs.count];
  for (XNTab* tab in tabs) {
    XNStoredItem* item = owned[tab.itemID];
    if (!item) return;
    [items addObject:item];
  }
  for (XNStoredItem* item in items) item.folderID = folderID;
  [self placeItems:items pinned:YES atIndex:index];
  [self incrementalUpdateAndNotify];
}

// Contents of the folder (any window's items) move up into its parent.
- (void)deleteFolder:(XNFolder*)folder {
  if (![_space.folders containsObject:folder]) return;
  for (XNStoredItem* item in _state.tabs) {
    if ([item.folderID isEqualToString:folder.identifier]) item.folderID = folder.parentID;
  }
  [super deleteFolder:folder];
}

- (void)rebuildAndNotify {
  [self rebuild];
  _structureSignature = [self structureSignature];
  [self watchActiveProgress];
  [self notify];
}

- (void)loadProgressChanged:(double)progress
                forContents:(content::WebContents*)contents {
  auto it = _tabs.find(contents);
  if (it == _tabs.end()) {
    return;
  }
  XNTab* tab = it->second;
  tab.loadProgress = progress;
  [self emit:XNSpaceEventLoadProgress tabs:@[ tab ]];
}

#pragma mark Commands helpers

- (void)activateTab:(XNTab*)tab {
  int index = [self stripIndexOfTab:tab];
  if (index == TabStripModel::kNoTab) {
    return;
  }
  const BOOL wasEmpty = _emptyState;
  _emptyState = NO;
  _tabStrip->ActivateTabAt(
      index, TabStripUserGestureDetails(
                 TabStripUserGestureDetails::GestureType::kOther));
  if (wasEmpty) {
    // The strip's active tab may already be this one: no selection change.
    [self rebuildAndNotify];
    [self closeOrphanContents];
  }
}

// Shows |tab|: activates its WebContents, or opens its item's page (the
// only way a saved row gets loaded).
- (void)showTab:(XNTab*)tab {
  if (tab.isFavorite) {
    [self selectFavorite:tab];
    return;
  }
  if ([self contentsForTab:tab]) {
    [self activateTab:tab];
    return;
  }
  if (XNStoredItem* item = [self itemForTab:tab]) {
    [self openItem:item];
  }
}

// Opens a WebContents for |item| (a tab item or a favorite) in a new
// foreground tab. An untouched New Tab page that was showing (startup, empty
// space) is replaced, so a click opens exactly one tab.
- (void)openItem:(XNStoredItem*)item {
  if (!_browser || !_tabStrip) {
    return;
  }
  GURL url = [item.url isEqualToString:XNNewTabURL]
                 ? GURL(chrome::kChromeUINewTabURL)
                 : GURL(base::SysNSStringToUTF8(item.url));
  if (!url.is_valid()) {
    return;
  }
  content::WebContents* previous = _tabStrip->GetActiveWebContents();
  XenonTabData* previousData =
      previous ? XenonTabData::FromWebContents(previous) : nullptr;
  XNStoredItem* previousItem =
      previousData ? [_state tabWithID:NS(previousData->item_id)] : nil;
  const BOOL replace = previousItem && !previousItem.pinned &&
                       previousItem.owner == self && IsUntouchedNewTab(previous);
  NavigateParams params(_browser, url, ui::PAGE_TRANSITION_AUTO_BOOKMARK);
  params.disposition = WindowOpenDisposition::kNewForegroundTab;
  _pendingItemID = item.identifier;
  _emptyState = NO;
  Navigate(&params);
  _pendingItemID = nil;
  [self closeOrphanContents];
  content::WebContents* opened = params.navigated_or_inserted_contents;
  if (opened) {
    XenonTabData* data = TabData(opened);
    if (data->item_id != base::SysNSStringToUTF8(item.identifier)) {
      data->item_id = base::SysNSStringToUTF8(item.identifier);
    }
  }
  if (replace && opened && opened != previous && _tabStrip) {
    int index = _tabStrip->GetIndexOfWebContents(previous);
    if (index != TabStripModel::kNoTab) {
      _tabStrip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_NONE);
    }
  }
  [self rebuildAndNotify];
}

// Navigates |params| in a new foreground tab. Returns its row.
- (XNTab*)openTab:(NavigateParams*)params {
  params->disposition = WindowOpenDisposition::kNewForegroundTab;
  _openingTab = YES;
  _emptyState = NO;
  Navigate(params);
  _openingTab = NO;
  [self closeOrphanContents];
  auto it = _tabs.find(params->navigated_or_inserted_contents);
  return it == _tabs.end() ? nil : it->second;
}

// Opens |url| (the New Tab page when empty) in a new foreground tab.
- (XNTab*)openURL:(const GURL&)url {
  if (!_browser) {
    return nil;
  }
  NavigateParams params(_browser, url.is_valid() ? url : GURL(chrome::kChromeUINewTabURL),
                        url.is_valid() ? ui::PAGE_TRANSITION_TYPED
                                       : ui::PAGE_TRANSITION_AUTO_TOPLEVEL);
  return [self openTab:&params];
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
  // Cmd+L while a peek is open: the peek's page goes there.
  if (!newTab) {
    if (xenon::LinkPeek* peek = xenon::LinkPeek::ForBrowser(_browser)) {
      peek->Navigate(url, transition);
      return;
    }
  }
  NavigateParams params(_browser, url, transition);
  if (newTab || !self.activeTab) {
    [self openTab:&params];
    return;
  }
  params.disposition = WindowOpenDisposition::kCurrentTab;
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

#pragma mark Tab history

// Closes the hidden placeholder WebContents of the empty state once a real
// tab is shown.
- (void)closeOrphanContents {
  if (!_tabStrip) {
    return;
  }
  for (int i = _tabStrip->count() - 1; i >= 0 && _tabStrip->count() > 1; --i) {
    content::WebContents* contents = _tabStrip->GetWebContentsAt(i);
    XenonTabData* data = contents ? XenonTabData::FromWebContents(contents) : nullptr;
    if (data && data->orphan && contents != _tabStrip->GetActiveWebContents()) {
      _tabStrip->CloseWebContentsAt(i, TabCloseTypes::CLOSE_NONE);
    }
  }
}

// Shows nothing: the UI draws the empty state (the space's background), the
// strip's active WebContents stays hidden behind it. |closing| is the shown
// tab that goes (nullptr: none); when it is the strip's only WebContents it is
// kept as a hidden orphan, because a window cannot have zero tabs.
- (void)enterEmptyStateClosing:(content::WebContents*)closing {
  if (closing && _tabStrip) {
    int index = _tabStrip->GetIndexOfWebContents(closing);
    if (index == TabStripModel::kNoTab) return;
    XenonTabData* data = TabData(closing);
    if (_tabStrip->count() > 1) {
      data->empty_on_close = true;
      _tabStrip->CloseWebContentsAt(index, kUserClose);
      return;  // The deletion callback owns the transition, even after beforeunload.
    }
    XNStoredItem* item = [_state tabWithID:NS(data->item_id)];
    if (item && item.owner == self && !item.pinned) [_state.tabs removeObjectIdenticalTo:item];
    data->orphan = true;
    data->item_id.clear();  // A pinned item stays, unloaded.
    [_state setNeedsSave];
  }
  _emptyState = YES;
  [self rebuildAndNotify];
}

// The nearest loaded row to |index| (after it first), or nil.
- (XNTab*)loadedNeighbourOf:(NSInteger)index {
  NSArray<XNTab*>* rows = _space.tabs;
  NSInteger n = rows.count;
  for (NSInteger d = 1; d < n; ++d) {
    for (NSInteger j : {index + d, index - d}) {
      if (j >= 0 && j < n && !rows[j].unloaded && [self contentsForTab:rows[j]]) {
        return rows[j];
      }
    }
  }
  return nil;
}

#pragma mark Spaces are profiles

- (NSInteger)spaceID {
  return _spaceID;
}

- (BOOL)readyForSpaces {
  return _state.loaded && _tabStrip && !_windowGone;
}

- (BrowserWindowInterface*)browser {
  return _browser;
}

- (id<XNSpaceList>)spaceList {
  return _hostList ?: self;
}

// Where the Space's look is kept: the registry (normal windows) or the
// profile state (private windows).
- (XNStoredSpace*)storedSpaceFor:(XNSpace*)space {
  if (_spaceID) {
    return [XNSpaceRegistry.shared spaceWithID:space.identifier];
  }
  return space.identifier == _state.space.identifier ? _state.space : nil;
}

- (void)storedSpacesChanged {
  if (_spaceID) {
    [XNSpaceRegistry.shared changed];  // Every window of every Space.
  } else {
    [_state changed];
  }
}

// Registry saves happen for reasons the sidebar does not show (another
// Space changed, a profile name synced): only a change of this Space's look
// reloads (a reload would cancel a running slide).
- (void)registryChanged:(NSNotification*)note {
  auto before = std::move(_structureSignature);
  [self rebuild];
  _structureSignature = [self structureSignature];
  [self watchActiveProgress];
  [self emit:before != _structureSignature ? XNSpaceEventStructure : XNSpaceEventRefresh tabs:@[]];
}

- (void)showEmptyState {
  if (!_emptyState) {
    [self enterEmptyStateClosing:nullptr];
  }
}

- (content::WebContents*)openURLInSpace:(const GURL&)url {
  XNTab* tab = [self openURL:url];
  return tab ? [self contentsForTab:tab] : nullptr;
}

- (void)showPermissionPrompt:(XNPermissionPrompt*)prompt {
  _permissionPrompt = prompt;
  [self emit:XNSpaceEventPermissionPrompt tabs:@[]];
}

- (void)hidePermissionPrompt:(XNPermissionPrompt*)prompt {
  if (_permissionPrompt == prompt) {
    [self showPermissionPrompt:nil];
  }
}

#pragma mark XNBrowserModelProtocol: state

// Alone (a private window, before the host lists it): its one Space.
- (NSArray<XNSpace*>*)spaces {
  return @[ _space ];
}

- (NSInteger)currentSpaceIndex {
  return 0;
}

- (NSArray<XNTab*>*)favorites {
  return _space.favorites;
}

- (XNTab*)activeTab {
  if (!_tabStrip || _emptyState) {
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
  XNStoredItem* record = fid ? [_state favoriteWithID:fid] : nil;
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
  [self openItem:record];
}

// Cmd+W on a favorite: back to the space's tab, then the favorite's page is
// closed (unloaded); the tile stays and reopens its saved URL.
- (void)closeSelectedFavorite {
  if (!_tabStrip || !self.activeTab.isFavorite) {
    return;
  }
  content::WebContents* favorite = _tabStrip->GetActiveWebContents();
  XNTab* target = [self rowAfterClosingFavorite];
  if (target) {
    [self activateTab:target];
    int index = _tabStrip ? _tabStrip->GetIndexOfWebContents(favorite)
                          : TabStripModel::kNoTab;
    if (index != TabStripModel::kNoTab) {
      _tabStrip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_NONE);
    }
    [self rebuildAndNotify];
    return;
  }
  [self enterEmptyStateClosing:favorite];
}

- (BOOL)canAddTabToFavorites:(XNTab*)tab {
  return [super canAddTabToFavorites:tab] && [self itemForTab:tab] != nil;
}

// The tab's item becomes the favorite (same id): an open WebContents turns
// into the favorite's page (Arc: the tab moves into the favorites).
- (id)convertTabToFavorite:(XNTab*)tab {
  XNStoredItem* item = [self itemForTab:tab];
  if (item.owner != self || [self stateFrozen]) return nil;
  [_state.tabs removeObjectIdenticalTo:item];
  item.pinned = NO;
  item.folderID = nil;
  item.owner = nil;
  item.active = NO;
  return item;
}

- (void)removeFavorite:(XNTab*)favorite {
  NSString* fid = [self favoriteIDForTab:favorite];
  XNStoredItem* record = fid ? [_state favoriteWithID:fid] : nil;
  if (!record) {
    return;
  }
  [_state.favorites removeObject:record];
  // Its open page (any window) turns into a normal tab on the next rebuild.
  [_state changed];
}

- (NSMutableArray*)favoriteRecords {
  return _state.favorites;
}

- (void)favoritesChanged {
  [_state changed];
}

- (void)setPinnedCollapsed:(BOOL)collapsed forSpace:(XNSpace*)space {
  space.pinnedCollapsed = collapsed;
  XNStoredSpace* stored = [self storedSpaceFor:space];
  if (stored && stored.pinnedCollapsed != collapsed) {
    stored.pinnedCollapsed = collapsed;
    // No change notification: the sidebar animates this itself; other
    // windows pick it up on their next rebuild.
    if (_spaceID) {
      [XNSpaceRegistry.shared setNeedsSave];
    } else {
      [_state setNeedsSave];
    }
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
  NSString* key = FaviconCacheKey(gurl);
  if (NSImage* cached = [_faviconCache objectForKey:key]) {
    return cached;
  }
  NSDate* missed = [_faviconMisses objectForKey:key];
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
          [strongSelf->_faviconCache setObject:image forKey:key];
          [strongSelf->_faviconMisses removeObjectForKey:key];
        } else {
          [strongSelf->_faviconMisses setObject:[NSDate date] forKey:key];
          return;
        }
        for (void (^block)(NSImage*) in blocks) {
          block(image);
        }
      }),
      _faviconTracker.get());
  return nil;
}

- (void)prefetchFaviconsForPageURLs:(NSArray<NSString*>*)urls
                         completion:(void (^)(NSInteger stored))completion {
  void (^done)(NSInteger) = [completion copy];
  Profile* profile = _browser ? _browser->GetProfile() : nullptr;
  __weak XNChromiumBrowserModel* weakSelf = self;
  xenon::PrefetchWelcomeFavicons(profile, urls, ^(NSArray<NSString*>* stored) {
    XNChromiumBrowserModel* strongSelf = weakSelf;
    // Favorites already shown without an icon pick up the stored one.
    for (NSString* url in strongSelf ? stored : @[]) {
      NSString* key = FaviconCacheKey(GURL(base::SysNSStringToUTF8(url)));
      [strongSelf->_faviconMisses removeObjectForKey:key];
      [strongSelf faviconForPageURL:url
                         completion:^(NSImage* image) {
                           XNChromiumBrowserModel* model = weakSelf;
                           if (!model || !image) {
                             return;
                           }
                           BOOL changed = NO;
                           for (XNTab* tab in model->_favoriteTabs.allValues) {
                             if (!tab.favicon && tab.url &&
                                 [FaviconCacheKey(GURL(base::SysNSStringToUTF8(tab.url))) isEqualToString:key]) {
                               tab.favicon = image;
                               changed = YES;
                             }
                           }
                           if (changed) {
                             [model notify];
                           }
                         }];
    }
    if (done) {
      done((NSInteger)stored.count);
    }
  });
}

#pragma mark Archive

- (NSArray<XNTab*>*)archivedTabs {
  return _archivedTabs;
}

// xenon.archive_after_seconds (the `--archive-after=<s>` switch wins until the
// setting is changed).
- (NSTimeInterval)archiveInterval {
  if (_archiveOverride) return _archiveOverride.doubleValue;
  PrefService* prefs = [self prefs];
  return prefs ? prefs->GetInteger(xenon::xprefs::kArchiveAfterSeconds)
               : XNArchiveIntervalDefault;
}

- (void)setArchiveInterval:(NSTimeInterval)interval {
  _archiveOverride = nil;
  if (PrefService* prefs = [self prefs]) {
    prefs->SetInteger(xenon::xprefs::kArchiveAfterSeconds,
                      static_cast<int>(std::max(0.0, interval)));
  }
}

// Closes |list| (loaded or not) into Recently Archived (profile-wide,
// persisted, newest first, max 50).
- (void)archiveTabs:(NSArray<XNTab*>*)list {
  if (!_tabStrip || _archiveBatch || [self stateFrozen]) return;
  _archiveBatch = [NSMutableArray array];
  for (XNTab* tab in list) {
    XNStoredItem* item = [self itemForTab:tab];
    if (!_tabStrip || item.owner != self || item.pinned) continue;
    XNStoredArchivedTab* record = [[XNStoredArchivedTab alloc] init];
    record.title = tab.title;
    record.url = item.url.length ? item.url : tab.url;
    record.date = tab.lastActiveDate ?: [NSDate date];
    record.faviconURL = item.faviconURL;
    record.faviconPNG = item.faviconPNG;
    if (tab.favicon && !tab.isNewTabPage) {
      [_faviconCache
          setObject:tab.favicon
             forKey:FaviconCacheKey(GURL(base::SysNSStringToUTF8(record.url)))];
    }
    if (tab.unloaded) {
      [_archiveBatch addObject:record];
      [_state.tabs removeObjectIdenticalTo:item];
      continue;
    }
    // Each synchronous close can change every remaining strip index.
    int index = [self stripIndexOfTab:tab];
    if (index == TabStripModel::kNoTab) continue;
    XenonTabData* data = TabData(_tabStrip->GetWebContentsAt(index));
    if (data->pending_archive) continue;
    data->pending_archive = record;
    _tabStrip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
  }
  NSMutableArray<XNStoredArchivedTab*>* archived = _archiveBatch;
  _archiveBatch = nil;
  if (!archived.count) return;
  [archived sortUsingComparator:^NSComparisonResult(XNStoredArchivedTab* a,
                                                    XNStoredArchivedTab* b) {
    return [b.date compare:a.date];
  }];
  [_state.archive replaceObjectsInRange:NSMakeRange(0, 0)
                   withObjectsFromArray:archived];
  [_state changed];  // Every window's archive menu.
}

- (void)restoreArchivedTabAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_archivedRecords.count) {
    return;
  }
  XNStoredArchivedTab* record = _archivedRecords[index];
  if (![_state.archive containsObject:record]) return;
  [_state.archive removeObjectIdenticalTo:record];
  [_state changed];
  BOOL ntp = [record.url isEqualToString:XNNewTabURL];
  [self addNewTabWithURL:ntp ? nil : record.url];
}

#pragma mark Spaces

// The id of the Space at |index| of the window's list (registry order), 0
// when none or in a private window.
- (NSInteger)spaceIDAtIndex:(NSInteger)index {
  NSArray<XNStoredSpace*>* spaces = _spaceID ? XNSpaceRegistry.shared.spaces : nil;
  return index >= 0 && index < (NSInteger)spaces.count ? spaces[index].identifier : 0;
}

- (id<XNBrowserModelProtocol>)modelForSpaceAtIndex:(NSInteger)index {
  if (!_spaceID) {
    return index == 0 ? self : nil;  // A private window: its one Space.
  }
  const NSInteger sid = [self spaceIDAtIndex:index];
  if (sid == _spaceID) {
    return self;
  }
  XNWindowHost* host = _spaceID ? [XNWindowHost hostOfModel:self] : nil;
  return sid ? [host modelForSpace:sid] : nil;
}

// Another Space is another profile, so another Browser: the host binds the
// window's shell to it and shows its page as soon as it can.
- (void)selectSpaceAtIndex:(NSInteger)index {
  const NSInteger sid = [self spaceIDAtIndex:index];
  if (sid && sid != _spaceID) {
    [[XNWindowHost hostOfModel:self] showSpace:sid];
  }
}

- (BOOL)canDeleteSpace:(XNSpace*)space {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  return !_privateWindow && _spaceID && space && registry.spaces.count > 1 &&
         [registry spaceWithID:space.identifier] != nil;
}

// Deletes the Space for good (see the protocol): its profile and all its data
// (cookies, storage, logins, history, tabs). Windows showing it move to a
// neighbour first (the controller slides there before calling this), then
// its windows close and Chromium deletes the profile directory.
- (void)deleteSpace:(XNSpace*)space {
  if (![self canDeleteSpace:space]) {
    return;
  }
  [XNSpaceRegistry.shared removeSpace:space.identifier];
}

- (BOOL)canMoveSpace:(XNSpace*)space by:(NSInteger)delta {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (_privateWindow || !_spaceID || !space || !registry) {
    return NO;
  }
  XNStoredSpace* stored = [registry spaceWithID:space.identifier];
  NSInteger at = stored ? (NSInteger)[registry.spaces indexOfObjectIdenticalTo:stored] : -1;
  return at >= 0 && at + delta >= 0 && at + delta < (NSInteger)registry.spaces.count;
}

// The registry reorders and posts its change notification: every window's
// switcher follows, the order is saved in xenon.spaces and Go to Space n
// reads the new order. The current Space (tracked by id) stays current.
- (void)moveSpace:(XNSpace*)space toIndex:(NSInteger)index {
  if (_privateWindow || !_spaceID || !space) {
    return;
  }
  [XNSpaceRegistry.shared moveSpace:space.identifier toIndex:index];
}

- (void)customizeSpace:(XNSpace*)space
                  name:(NSString*)name
                 emoji:(NSString*)emoji {
  XNStoredSpace* stored = [self storedSpaceFor:space];
  if (!stored || _privateWindow) {
    return;
  }
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (trimmed.length) {
    stored.name = trimmed;
  }
  if (emoji.length) {
    stored.emoji = emoji;
  }
  [self storedSpacesChanged];
}

- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                       seed:(uint32_t)seed
                   forSpace:(XNSpace*)space {
  XNStoredSpace* stored = [self storedSpaceFor:space];
  if (!stored || _privateWindow) {
    return;
  }
  stored.backgroundSeed = XNCleanBackgroundSeed(seed);
  NSMutableArray* hexes = [NSMutableArray array];
  for (NSColor* c in XNCleanBackgroundPoints(points)) {
    [hexes addObject:XNHexStringForColor(c)];
  }
  stored.backgroundHexes = hexes;
  stored.patternID = XNCleanPatternID(patternID);
  stored.patternOpacity = XNCleanPatternOpacity(opacity);
  [self storedSpacesChanged];
}

- (void)applyThemeColor {
  XNStoredSpace* stored = [self storedSpaceFor:_space];
  Profile* profile = _browser ? _browser->GetProfile() : nullptr;
  if (!stored || !profile || _privateWindow || stored.backgroundHexes.count == 0) {
    return;
  }
  NSColor* main = XNColorFromHexString(stored.backgroundHexes.firstObject);
  main = [main colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  ThemeService* theme = ThemeServiceFactory::GetForProfile(profile->GetOriginalProfile());
  if (!main || !theme) {
    return;
  }
  auto byte = [](CGFloat v) { return static_cast<int>(std::lround(std::clamp(v, 0.0, 1.0) * 255)); };
  const SkColor want = SkColorSetRGB(byte(main.redComponent), byte(main.greenComponent),
                                     byte(main.blueComponent));
  if (theme->GetUserColor() != want) {
    theme->SetUserColor(want);
  }
}

- (void)setGlassLevel:(CGFloat)glassLevel
            panelBlur:(CGFloat)panelBlur
             forSpace:(XNSpace*)space {
  XNStoredSpace* stored = [self storedSpaceFor:space];
  if (!stored || _privateWindow) {
    return;
  }
  stored.glassLevel = XNCleanGlassLevel(glassLevel);
  stored.panelBlur = XNCleanPanelBlur(panelBlur);
  [self storedSpacesChanged];
}

- (void)setTextStyle:(XNSpaceTextStyle)style forSpace:(XNSpace*)space {
  XNStoredSpace* stored = [self storedSpaceFor:space];
  if (!stored || _privateWindow) {
    return;
  }
  stored.textStyle = style;
  [self storedSpacesChanged];
}

- (void)renameSpace:(XNSpace*)space to:(NSString*)name {
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  XNStoredSpace* stored = [self storedSpaceFor:space];
  if (!stored || trimmed.length == 0 || _privateWindow) {
    return;
  }
  stored.name = trimmed;
  [self storedSpacesChanged];
}

#pragma mark Tabs

// Whether |tab| is one of this window's rows, tiles or pages.
- (BOOL)ownsTab:(XNTab*)tab {
  if (!tab) return NO;
  NSString* key = tab.itemID;
  if (key && (_itemTabs[key] == tab || _favoriteTabs[key] == tab)) return YES;
  return [self contentsForTab:tab] != nullptr;
}

// The member of this window's host listing |tab| (another Space's tab from
// the command bar's open tabs), or nil.
- (XNChromiumBrowserModel*)memberOwningTab:(XNTab*)tab {
  XNWindowHost* group = _spaceID ? [XNWindowHost hostOfModel:self] : nil;
  for (XNStoredSpace* stored in XNSpaceRegistry.shared.spaces) {
    XNChromiumBrowserModel* member = [group modelForSpace:stored.identifier];
    if (member && member != self && [member ownsTab:tab]) {
      return member;
    }
  }
  return nil;
}

- (void)selectTab:(XNTab*)tab {
  if (_spaceID && ![self ownsTab:tab]) {
    // A tab of another Space (command bar "open tabs"): that Space.
    if (XNChromiumBrowserModel* member = [self memberOwningTab:tab]) {
      [member selectTab:tab];
      [[XNWindowHost hostOfModel:self] showSpace:member.spaceID];
    }
    return;
  }
  [self showTab:tab];
}

- (void)thumbnailForTab:(XNTab*)tab completion:(void (^)(NSImage*))completion {
  content::WebContents* contents = [self contentsForTab:tab];
  content::RenderWidgetHostView* view = contents ? contents->GetRenderWidgetHostView() : nullptr;
  if (view && view->IsShowing() && view->IsSurfaceAvailableForCopy()) {
    // The shown page: Chromium's preview is only taken when a tab is left.
    gfx::Size size = view->GetViewBounds().size();
    const int width = std::min(size.width(), 480);
    if (width > 0) {
      view->CopyFromSurface(
          gfx::Rect(), gfx::Size(width, size.height() * width / size.width()), base::TimeDelta(),
          base::BindOnce(^(const content::CopyFromSurfaceResult& result) {
            completion(result.has_value() ? skia::SkBitmapToNSImage(result->bitmap) : nil);
          }));
      return;
    }
  }
  tabs::TabInterface* tabInterface =
      contents ? tabs::TabInterface::MaybeGetFromContents(contents) : nullptr;
  ThumbnailTabHelper* helper = tabInterface ? ThumbnailTabHelper::From(tabInterface) : nullptr;
  scoped_refptr<ThumbnailImage> thumbnail = helper ? helper->thumbnail() : nullptr;
  ThumbnailImage::CompressedThumbnailData jpeg = thumbnail ? thumbnail->data() : nullptr;
  completion(jpeg ? [[NSImage alloc] initWithData:[NSData dataWithBytes:jpeg->data.data()
                                                                 length:jpeg->data.size()]]
                  : nil);
}

- (XNTab*)addNewTabWithURL:(NSString*)url {
  GURL gurl;
  if (url && ![url isEqualToString:XNNewTabURL]) {
    gurl = GURL(base::SysNSStringToUTF8(url));
  }
  return [self openURL:gurl];
}

- (void)openNewTabWithInput:(NSString*)input {
  GURL url = [self urlForInput:input];
  if (url.is_valid()) {
    [self openURL:url];
  }
}

// Closing a pinned tab only closes its page: the item stays in the pinned
// section (unloaded, dimmed). If the closed tab was the shown one, the most
// recent loaded history tab of the space takes over; with none the empty
// state shows (no New Tab page, the window stays).
- (void)closeRow:(XNTab*)tab {
  if (!_tabStrip) return;
  XNStoredItem* item = [self itemForTab:tab];
  content::WebContents* contents = [self contentsForTab:tab];
  if (!contents) {
    // An unloaded row: only an unpinned item goes (a pinned one stays).
    if (item && !item.pinned) {
      [_state.tabs removeObjectIdenticalTo:item];
      [_state setNeedsSave];
    }
    [self incrementalUpdateAndNotify];
    return;
  }
  const BOOL shown = !_emptyState && contents == _tabStrip->GetActiveWebContents();
  if (shown) {
    if (XNTab* next = [_store previousLoadedTabExcluding:tab]) {
      [self activateTab:next];
    } else {
      [self enterEmptyStateClosing:contents];
      return;
    }
  }
  [self requestClose:contents];
}

- (void)requestClose:(content::WebContents*)contents {
  if (!_tabStrip || !contents) return;
  int index = _tabStrip->GetIndexOfWebContents(contents);
  if (index != TabStripModel::kNoTab) _tabStrip->CloseWebContentsAt(index, kUserClose);
}

- (NSUInteger)ownedItemCountExcluding:(XNStoredItem*)excluded {
  NSUInteger count = 0;
  for (XNStoredItem* item in _state.tabs) {
    count += item != excluded && item.owner == self;
  }
  return count;
}

- (void)closeRows:(NSArray<XNTab*>*)tabs keeping:(XNTab*)keep {
  if (!_tabStrip) return;
  [self showTab:keep];
  // Resolve after each close. A beforeunload callback may already have
  // removed another page, changed its pin or transferred it to a new window.
  for (XNTab* tab in tabs) {
    if (!_tabStrip) return;
    XNStoredItem* item = [self itemForTab:tab];
    if (item.owner != self || item.pinned) continue;
    if (content::WebContents* contents = [self contentsForTab:tab]) {
      [self requestClose:contents];
    } else {
      [_state.tabs removeObjectIdenticalTo:item];
      [_state setNeedsSave];
    }
  }
  [self incrementalUpdateAndNotify];
}

// The copy is a new unpinned tab right after its source (the start of the
// unpinned section for a pinned source). An unloaded source's copy opens
// its saved page.
- (void)duplicateRow:(XNTab*)source atIndex:(NSInteger)index {
  if (!_browser) return;
  XNStoredItem* sourceItem = [self itemForTab:source];
  content::WebContents* copy = nullptr;
  int stripIndex = [self stripIndexOfTab:source];
  if (stripIndex != TabStripModel::kNoTab) {
    if (!chrome::CanDuplicateTabAt(_browser, stripIndex)) {
      return;
    }
    _openingTab = YES;
    copy = chrome::DuplicateTabAt(_browser, stripIndex);
    _openingTab = NO;
  } else if (sourceItem) {
    XNTab* opened = [self openURL:GURL(base::SysNSStringToUTF8(sourceItem.url))];
    copy = [self contentsForTab:opened];
  }
  if (!copy) {
    return;
  }
  [self rebuild];
  XNStoredItem* copyItem = [_state tabWithID:NS(TabData(copy)->item_id)];
  if (copyItem) {
    NSInteger k = 0;
    if (sourceItem && !sourceItem.pinned) {
      NSArray<XNStoredItem*>* section = [self itemsPinned:NO excluding:copyItem];
      NSUInteger at = [section indexOfObjectIdenticalTo:sourceItem];
      k = at == NSNotFound ? (NSInteger)section.count : (NSInteger)at + 1;
    }
    [self placeItem:copyItem pinned:NO atIndex:k];
    [self rebuild];
  }
  auto it = _tabs.find(copy);
  if (it != _tabs.end()) {
    [self activateTab:it->second];
  }
  [self incrementalUpdateAndNotify];
}

- (void)placeLocalTab:(XNTab*)tab pinned:(BOOL)pinned atIndex:(NSInteger)index {
  XNStoredItem* item = [self itemForTab:tab];
  if (item.owner != self || [self stateFrozen]) return;
  NSInteger boundary = _space.pinnedCount - tab.pinned;
  [self placeItem:item pinned:pinned atIndex:pinned ? index : index - boundary];
  [self incrementalUpdateAndNotify];
}

- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned {
  const NSInteger dst = [self spaceIDAtIndex:spaceIndex];
  if (_spaceID ? dst == _spaceID : spaceIndex == 0) {
    [self placeLocalTab:tab pinned:pinned atIndex:index];
  } else if (XNStoredItem* item = [self itemForTab:tab]) {
    [self reopenTab:tab item:item inSpace:dst index:index pinned:pinned];
  }
}

// Moving a tab to another Space = another profile: a live page cannot move
// (its WebContents, cookies and history belong to this profile), so its URL
// is reopened there. The item (URL, title, favicon, pin) is copied into the
// other Space's state at |index| (a new id), this Space's item and page go.
// A loaded tab is opened in the other Space and followed there; an unloaded
// row just moves.
- (void)reopenTab:(XNTab*)tab
             item:(XNStoredItem*)item
          inSpace:(NSInteger)spaceID
            index:(NSInteger)index
           pinned:(BOOL)pinned {
  XNWindowHost* group = [XNWindowHost hostOfModel:self];
  XNChromiumBrowserModel* member = [group modelForSpace:spaceID];
  if (!member || member == self || !member.readyForSpaces || [self stateFrozen]) {
    return;  // Refused: the other Space's Browser is not there yet.
  }
  content::WebContents* contents = [self contentsForTab:tab];
  const BOOL loaded = contents != nullptr;
  [member adoptCopyOfItem:item pinned:pinned index:index open:loaded];
  const NSUInteger at = [_space.tabs indexOfObjectIdenticalTo:tab];
  [_state.tabs removeObjectIdenticalTo:item];
  [_state setNeedsSave];
  if (loaded && at != NSNotFound) {
    // As a close (the next tab of the Space, else the empty state); the item
    // is gone already, so a pinned tab is not kept as an unloaded row.
    [self closeTabAtIndex:(NSInteger)at];
  }
  if (loaded) {
    [group showSpace:spaceID];
  }
  [self incrementalUpdateAndNotify];
}

// The receiving side of -reopenTab:...: a new item with |item|'s URL,
// title, favicon and pin at |index| of this Space's tab array (counted as in
// -moveTab:toSpace:index:pinned:), opened in a new tab when |open|.
- (void)adoptCopyOfItem:(XNStoredItem*)item
                 pinned:(BOOL)pinned
                  index:(NSInteger)index
                   open:(BOOL)open {
  XNStoredItem* copy = [[XNStoredItem alloc] init];
  copy.url = item.url;
  copy.title = item.title;
  copy.faviconURL = item.faviconURL;
  copy.faviconPNG = item.faviconPNG;
  copy.lastActive = [NSDate date];
  const NSInteger pinnedCount = (NSInteger)[self itemsPinned:YES excluding:nil].count;
  [self placeItem:copy pinned:pinned atIndex:pinned ? index : index - pinnedCount];
  if (open) {
    [self openItem:copy];
  } else {
    [self incrementalUpdateAndNotify];
  }
}

// Same profile (one Xenon State), both normal windows, a tab item this
// window owns; a loaded page must be a plain strip tab (not in a split).
- (BOOL)canMoveTab:(XNTab*)tab toModel:(id<XNBrowserModelProtocol>)target {
  if (target == self || ![(id)target isKindOfClass:XNChromiumBrowserModel.class]) {
    return NO;
  }
  XNChromiumBrowserModel* other = (XNChromiumBrowserModel*)target;
  if (_privateWindow || other->_privateWindow || !_browser || !other->_browser ||
      !_tabStrip || !other->_tabStrip || other->_state != _state ||
      _browser->GetProfile() != other->_browser->GetProfile() ||
      [self stateFrozen] || [other stateFrozen]) {
    return NO;
  }
  XNStoredItem* item = [self itemForTab:tab];
  if (!item || item.owner != self) {
    return NO;
  }
  if (content::WebContents* contents = [self contentsForTab:tab]) {
    int index = _tabStrip->GetIndexOfWebContents(contents);
    if (index == TabStripModel::kNoTab || _tabStrip->GetTabAtIndex(index)->IsSplit()) {
      return NO;
    }
  }
  return YES;
}

// The item changes owner (same id, profile wide); a loaded page's tab is
// detached from this strip and inserted, active, into the target's (the
// target's strip sync puts it in sidebar order). No window is activated.
- (XNTab*)moveTab:(XNTab*)tab
          toModel:(id<XNBrowserModelProtocol>)target
            index:(NSInteger)index
           pinned:(BOOL)pinned {
  if (![self canMoveTab:tab toModel:target]) {
    return nil;
  }
  XNChromiumBrowserModel* other = (XNChromiumBrowserModel*)target;
  XNStoredItem* item = [self itemForTab:tab];
  content::WebContents* contents = [self contentsForTab:tab];
  if (contents && contents == _tabStrip->GetActiveWebContents()) {
    // Show another tab, as closing this one would.
    NSUInteger at = [_space.tabs indexOfObjectIdenticalTo:tab];
    if (at != NSNotFound) {
      if (XNTab* next = [self loadedNeighbourOf:(NSInteger)at]) {
        [self activateTab:next];
      } else if (_space.tabs.count > 1 ||
                 (_tabStrip->count() == 1 && [self ownedItemCountExcluding:item] > 0)) {
        [self openURL:GURL()];
      }
    }
    // Those rebuilt the model; the page must still be ours.
    if (!_tabStrip || [self contentsForTab:tab] != contents ||
        [self itemForTab:tab] != item || item.owner != self) {
      return nil;
    }
  }
  const NSInteger pinnedCount = (NSInteger)[other itemsPinned:YES excluding:item].count;
  // Sets the new owner: from here this window's rebuilds no longer list it.
  [other placeItem:item pinned:pinned atIndex:pinned ? index : index - pinnedCount];
  if (contents) {
    int from = _tabStrip->GetIndexOfWebContents(contents);
    if (from != TabStripModel::kNoTab) {
      std::unique_ptr<tabs::TabModel> detached = _tabStrip->DetachTabAtForInsertion(from);
      // The window's only tab (no other rows) leaves the strip empty:
      // Chromium closes the window, as when a tab strip's last tab is
      // dragged out.
      other->_tabStrip->InsertDetachedTabAt(other->_tabStrip->count(), std::move(detached),
                                            AddTabTypes::ADD_ACTIVE);
    }
  }
  [self incrementalUpdateAndNotify];
  [other incrementalUpdateAndNotify];
  [_state setNeedsSave];
  return other->_itemTabs[item.identifier];
}

#pragma mark Navigation

- (void)navigateActiveTabTo:(NSString*)input {
  GURL url = [self urlForInput:input];
  if (!url.is_valid() || !_browser) {
    return;
  }
  if (xenon::LinkPeek* peek = xenon::LinkPeek::ForBrowser(_browser)) {
    peek->Navigate(url, ui::PAGE_TRANSITION_TYPED);
    return;
  }
  if (!self.activeTab) {
    [self openURL:url];
    return;
  }
  NavigateParams params(_browser, url, ui::PAGE_TRANSITION_TYPED);
  params.disposition = WindowOpenDisposition::kCurrentTab;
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

#pragma mark Media controls

- (void)toggleMuteForTab:(XNTab*)tab {
  xenon::ToggleTabMute([self contentsForTab:tab]);
}

- (void)togglePlayPauseForTab:(XNTab*)tab {
  xenon::ToggleTabPlayPause([self contentsForTab:tab]);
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
    // The store has it before the command returns (Chromium's own change
    // notification is coalesced to a later turn).
    [self emit:XNSpaceEventExtensions tabs:@[]];
  }
}

- (void)openExtensionsPage {
  [self openURL:GURL(chrome::kChromeUIExtensionsURL) ];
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
  [self openURL:GURL(chrome::kChromeUIDownloadsURL) ];
}

#pragma mark Settings (xenon.* prefs)

- (PrefService*)prefs {
  // The original profile's prefs: a private window's own pref service is an
  // overlay, a write there is lost.
  return _browser ? _browser->GetProfile()->GetOriginalProfile()->GetPrefs() : nullptr;
}

// Every setting change, wherever it was made (chrome://settings, another
// window, a pref policy), applies live.
- (void)observePrefs {
  PrefService* prefs = [self prefs];
  if (!prefs) {
    return;
  }
  _prefObserver.Init(prefs);
  __weak XNChromiumBrowserModel* weakSelf = self;
  auto changed = base::BindRepeating(^(const std::string& path) {
    [weakSelf prefChanged:path];
  });
  for (const char* path :
       {xenon::xprefs::kArchiveAfterSeconds, ::prefs::kHeliumShowProgressBar,
        ::prefs::kBrowserColorScheme}) {
    _prefObserver.Add(path, changed);
  }
}

- (PrefService*)localState {
  return g_browser_process ? g_browser_process->local_state() : nullptr;
}

- (void)prefChanged:(const std::string&)path {
  PrefService* prefs = [self prefs];
  if (!prefs) {
    return;
  }
  if (path == xenon::xprefs::kArchiveAfterSeconds) {
    // A change made in the settings replaces the `--archive-after` switch.
    _archiveOverride = nil;
    [self archiveInactiveTabs];
  } else if (path == ::prefs::kBrowserColorScheme) {
    const int scheme = prefs->GetInteger(::prefs::kBrowserColorScheme);
    XNApplyAppearanceFromHost(AppearanceForScheme(scheme));
    // Light / dark belongs to the whole browser, not a profile: a change made
    // in this profile's chrome://settings is the browser-wide choice, so every
    // other loaded profile follows (they find nothing left to change).
    if (PrefService* local = [self localState]) {
      local->SetInteger(xenon::xprefs::kAppearanceChoice,
                        static_cast<int>(AppearanceForScheme(scheme)));
    }
    if (g_browser_process && g_browser_process->profile_manager()) {
      for (Profile* other : g_browser_process->profile_manager()->GetLoadedProfiles()) {
        if (other->IsOffTheRecord() || other->IsGuestSession() || other->IsSystemProfile()) {
          continue;
        }
        if (ThemeService* theme = ThemeServiceFactory::GetForProfile(other);
            theme && static_cast<int>(theme->GetBrowserColorScheme()) != scheme) {
          theme->SetBrowserColorScheme(static_cast<ThemeService::BrowserColorScheme>(scheme));
        }
      }
    }
  }
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNBrowserModelSettingsDidChangeNotification
                    object:self];
}

- (BOOL)showLoadingBar {
  PrefService* prefs = [self prefs];
  return !prefs || prefs->GetBoolean(::prefs::kHeliumShowProgressBar);
}

- (void)openSettingsPage:(NSString*)subpage {
  if (!_browser) {
    return;
  }
  if ([subpage isEqualToString:@"passwords"]) {
    // Helium's settings page has no passwords route (it falls back to the
    // settings root); the password manager is its own page.
    chrome::ShowPasswordManager(_browser);
  } else if (subpage.length) {
    // A tab of its own (an open one is reused), never replacing a New Tab Page.
    ShowSingletonTab(
        _browser.get(), GURL(std::string(chrome::kChromeUISettingsURL) + base::SysNSStringToUTF8(subpage)));
  } else {
    chrome::ShowSettings(_browser);
  }
}

#pragma mark Default browser and startup

static XNDefaultBrowserState MapDefaultState(shell_integration::DefaultWebClientState state) {
  switch (state) {
    case shell_integration::IS_DEFAULT:
      return XNDefaultBrowserStateDefault;
    case shell_integration::NOT_DEFAULT:
    case shell_integration::OTHER_MODE_IS_DEFAULT:
      return XNDefaultBrowserStateNotDefault;
    default:
      return XNDefaultBrowserStateUnknown;
  }
}

- (void)checkDefaultBrowser:(void (^)(XNDefaultBrowserState))completion {
  auto worker = base::MakeRefCounted<shell_integration::DefaultBrowserWorker>();
  worker->StartCheckIsDefault(base::BindOnce(
      [](void (^done)(XNDefaultBrowserState), shell_integration::DefaultWebClientState state) {
        done(MapDefaultState(state));
      },
      completion));
}

- (void)makeDefaultBrowser:(void (^)(XNDefaultBrowserState))completion {
  auto worker = base::MakeRefCounted<shell_integration::DefaultBrowserWorker>();
  worker->StartSetAsDefault(base::BindOnce(
      [](void (^done)(XNDefaultBrowserState), shell_integration::DefaultWebClientState state) {
        done(MapDefaultState(state));
      },
      completion));
}

- (XNStartupBehavior)startupBehavior {
  PrefService* prefs = [self prefs];
  if (!prefs) {
    return XNStartupBehaviorNewTab;
  }
  // The browser-wide choice: the pane shows the same value in every Space.
  PrefService* local = [self localState];
  const int chosen = local ? local->GetInteger(xenon::xprefs::kStartupChoice) : -1;
  if (chosen >= 0 && !SessionStartupPref::TypeIsManaged(prefs)) {
    return chosen == 1 ? XNStartupBehaviorContinue : XNStartupBehaviorNewTab;
  }
  switch (SessionStartupPref::GetStartupPref(prefs).type) {
    case SessionStartupPref::LAST:
      return XNStartupBehaviorContinue;
    case SessionStartupPref::DEFAULT:
      return XNStartupBehaviorNewTab;
    default:
      return XNStartupBehaviorOther;
  }
}

- (void)setStartupBehavior:(XNStartupBehavior)behavior {
  if (behavior == XNStartupBehaviorOther || [self startupBehaviorManaged]) {
    return;
  }
  const SessionStartupPref pref(behavior == XNStartupBehaviorContinue ? SessionStartupPref::LAST
                                                                      : SessionStartupPref::DEFAULT);
  // Browser-wide: later profiles adopt it when they get a Xenon window.
  if (PrefService* local = [self localState]) {
    local->SetInteger(xenon::xprefs::kStartupChoice,
                      behavior == XNStartupBehaviorContinue ? 1 : 0);
  }
  // The profile Xenon starts with is not known in advance: every loaded one
  // (never the system or guest profiles).
  if (g_browser_process && g_browser_process->profile_manager()) {
    for (Profile* profile : g_browser_process->profile_manager()->GetLoadedProfiles()) {
      if (!profile->IsOffTheRecord() && !profile->IsSystemProfile() && !profile->IsGuestSession()) {
        SessionStartupPref::SetStartupPref(profile, pref);
      }
    }
  } else if (PrefService* prefs = [self prefs]) {
    SessionStartupPref::SetStartupPref(prefs, pref);
  }
}

- (BOOL)startupBehaviorManaged {
  PrefService* prefs = [self prefs];
  return prefs && SessionStartupPref::TypeIsManaged(prefs);
}

#pragma mark Browser-wide Helium settings

- (id)browserSettingValue:(XNBrowserSettingKey)key {
  if (![XNBrowserSettingKeys() containsObject:key]) {
    return nil;
  }
  Profile* profile = _browser ? _browser->GetProfile() : nullptr;
  base::Value v = xenon::helium_settings::Get(profile, base::SysNSStringToUTF8(key));
  if (v.is_bool()) {
    return @(v.GetBool());
  }
  if (v.is_int()) {
    return @(v.GetInt());
  }
  if (v.is_string()) {
    return base::SysUTF8ToNSString(v.GetString());
  }
  return nil;
}

- (void)setBrowserSetting:(XNBrowserSettingKey)key value:(id)value {
  if (![XNBrowserSettingKeys() containsObject:key] || !value) {
    return;
  }
  base::Value v;
  id current = [self browserSettingValue:key];
  if ([value isKindOfClass:NSString.class]) {
    v = base::Value(base::SysNSStringToUTF8(value));
  } else if ([value isKindOfClass:NSNumber.class] && [key isEqualToString:XNBrowserSettingCrashReporting]) {
    v = base::Value([value intValue]);
  } else if ([value isKindOfClass:NSNumber.class]) {
    v = base::Value([value boolValue]);
  } else {
    return;
  }
  if ([current isEqual:value]) {
    return;
  }
  xenon::helium_settings::Set(base::SysNSStringToUTF8(key), std::move(v));
}

- (BOOL)isBrowserSettingManaged:(XNBrowserSettingKey)key {
  Profile* profile = _browser ? _browser->GetProfile() : nullptr;
  return xenon::helium_settings::IsManaged(profile, base::SysNSStringToUTF8(key));
}

- (NSURL*)dataFolderURL {
  if (!g_browser_process || !g_browser_process->profile_manager()) {
    return nil;
  }
  return [NSURL fileURLWithPath:base::SysUTF8ToNSString(
                                    g_browser_process->profile_manager()->user_data_dir().value())
                    isDirectory:YES];
}

#pragma mark Browser menu commands

- (BOOL)isBrowserCommandEnabled:(XNBrowserCommand)command {
  if (!_browser) {
    return NO;
  }
  int idc = CommandFor(command);
  return idc && chrome::IsCommandEnabled(_browser, idc);
}

- (void)executeBrowserCommand:(XNBrowserCommand)command {
  int idc = CommandFor(command);
  if (!_browser || !idc) {
    return;
  }
  if (_logCommandsOnly) {
    [_commandLog addObject:@(idc)];
    return;
  }
  if (command == XNBrowserCommandShowExtensions) {
    [self openExtensionsPage];  // A tab of the current space.
    return;
  }
  chrome::ExecuteCommand(_browser, idc);
}

- (void)setLogsBrowserCommandsOnly:(BOOL)logOnly {
  _logCommandsOnly = logOnly;
  if (logOnly) {
    _commandLog = [NSMutableArray array];
  }
}

- (NSArray<NSNumber*>*)loggedChromiumCommands {
  return _commandLog ?: @[];
}

- (NSDictionary<NSNumber*, NSMenuItem*>*)browserMenuItems {
  NSMutableDictionary* byTag = [NSMutableDictionary dictionary];
  CollectAccelerators(NSApp.mainMenu, byTag);
  NSMutableDictionary* result = [NSMutableDictionary dictionary];
  for (NSInteger cmd = XNBrowserCommandNewTab; cmd <= XNBrowserCommandQuit; ++cmd) {
    NSMenuItem* item = byTag[@(CommandFor(static_cast<XNBrowserCommand>(cmd)))];
    if (item) {
      result[@(cmd)] = item;
    }
  }
  return result;
}

- (NSInteger)activeZoomPercent {
  content::WebContents* contents = self.activeContents;
  if (!contents) {
    return 100;
  }
  // blink::ZoomLevelToZoomFactor: 1.2 ^ level.
  return std::lround(
      std::pow(1.2, content::HostZoomMap::GetZoomLevel(contents)) * 100);
}

@end
