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
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/chrome_pages.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_pathfinder.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_change_registrar.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/host_zoom_map.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/omnibox/browser/autocomplete_classifier.h"
#include "components/omnibox/browser/autocomplete_match.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/navigation_controller.h"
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

// While the window displays another Space (switching to it), the
// commands that act on the displayed Space go to that Space's model.
// The member answers for its own Space, whatever it displays itself: two
// members displaying each other's Space (a switch cut short by a delete)
// would otherwise forward to each other until the stack runs out.
#define XN_FORWARD(call)                                          \
  if ([self displayingForeign]) {                                 \
    XNChromiumBrowserModel* xn_member = [self displayedMember];   \
    if (xn_member) {                                              \
      base::AutoReset<int> xn_own(&xn_member->_answeringForOwn,   \
                                  xn_member->_answeringForOwn + 1); \
      [xn_member call];                                           \
    }                                                             \
    return;                                                       \
  }
#define XN_FORWARD_VALUE(call, fallback)                          \
  if ([self displayingForeign]) {                                 \
    XNChromiumBrowserModel* xn_member = [self displayedMember];   \
    if (!xn_member) {                                             \
      return fallback;                                            \
    }                                                             \
    base::AutoReset<int> xn_own(&xn_member->_answeringForOwn,     \
                                xn_member->_answeringForOwn + 1); \
    return [xn_member call];                                      \
  }

namespace {

NSString* const kArchiveIntervalDefaultsKey = @"XNArchiveInterval";
constexpr NSTimeInterval kArchiveCheckSeconds = 30;
// Favicons cached for history / unloaded rows / the command bar.
constexpr NSUInteger kFaviconCacheLimit = 500;

// Cache key of a page's favicon: its host (one icon per site, so thousands
// of page URLs of a site share an entry); the whole spec for host-less URLs.
NSString* FaviconCacheKey(const GURL& gurl) {
  return base::SysUTF8ToNSString(gurl.has_host() ? gurl.host() : gurl.spec());
}
constexpr NSUInteger kMaxArchivedTabs = 50;
constexpr NSUInteger kMaxHistory = 200;
// Saved favicons are this many pixels square (16pt at 2x).
constexpr NSInteger kFaviconPixels = 32;

// Xenon metadata carried by each WebContents: the item (XNProfileState) it
// shows. It follows the tab into another window (items are per profile).
class XenonTabData : public content::WebContentsUserData<XenonTabData> {
 public:
  ~XenonTabData() override = default;

  bool initialized = false;
  // A favorite's or a tab's item id ("" = not mapped yet).
  std::string item_id;
  // A WebContents with no row: it only keeps the (hidden) window alive while
  // the empty state shows (a Chromium window cannot have zero tabs). Never
  // gets an item; closed as soon as a real tab is shown.
  bool orphan = false;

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

@interface XNChromiumBrowserModel ()
- (void)loadProgressChanged:(double)progress
                forContents:(content::WebContents*)contents;
- (void)tabStripModelChanged;
- (void)tabStripModelChangedWithDirty:(std::vector<content::WebContents*>)dirty
                               simple:(BOOL)simple;
- (void)tabChangedForContents:(content::WebContents*)contents;
- (void)unloadedFaviconArrived;
- (void)tabContentsClosed:(content::WebContents*)contents;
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
          [owner_ tabContentsClosed:removed.contents];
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

void XNMigrateDefaultsToPrefs(PrefService* prefs) {
  if (!prefs || prefs->GetBoolean(xenon::xprefs::kDefaultsMigrated)) {
    return;
  }
  // Xenon used to keep the archive interval in NSUserDefaults. Copy it once
  // (unless the pref was already set); the old key stays, unused.
  NSNumber* stored = [NSUserDefaults.standardUserDefaults
      objectForKey:kArchiveIntervalDefaultsKey];
  if (stored && !prefs->GetUserPrefValue(xenon::xprefs::kArchiveAfterSeconds)) {
    prefs->SetInteger(xenon::xprefs::kArchiveAfterSeconds,
                      static_cast<int>(std::max(0.0, stored.doubleValue)));
  }
  prefs->SetBoolean(xenon::xprefs::kDefaultsMigrated, true);
}

void XNMigrateSidebarSettings(Profile* attaching) {
  PrefService* local = g_browser_process ? g_browser_process->local_state() : nullptr;
  if (!local || !attaching || attaching->IsOffTheRecord() ||
      (local->GetUserPrefValue(xenon::xprefs::kSidebarVisible) &&
       local->GetUserPrefValue(xenon::xprefs::kSidebarPeek))) {
    return;
  }
  // The first Space's profile: the one being attached when it is that Space,
  // else the loaded one. Not loaded yet: a later window retries.
  XNSpaceRegistry* registry = [XNSpaceRegistry shared];
  XNStoredSpace* first = registry.spaces.firstObject;
  if (!first) {
    return;
  }
  Profile* source = nullptr;
  if ([registry space:first.identifier isBackedByProfile:attaching]) {
    source = attaching->GetOriginalProfile();
  } else {
    source = [registry loadedProfileForSpace:first];
  }
  if (source) {
    xenon::xprefs::MigrateSidebarPrefsToLocalState(local, source->GetPrefs());
  }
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

// The key equivalent of Chromium command |command| as the Mac main menu
// shows it (menu items carry the command id as their tag; Helium's custom
// shortcuts update them).
NSMenuItem* FindMainMenuItem(NSMenu* menu, NSInteger tag) {
  for (NSMenuItem* item in menu.itemArray) {
    if (item.tag == tag && item.keyEquivalent.length) {
      return item;
    }
    if (NSMenuItem* found = FindMainMenuItem(item.submenu, tag)) {
      return found;
    }
  }
  return nil;
}
}  // namespace

int XNChromiumCommandForBrowserCommand(XNBrowserCommand command) {
  return CommandFor(command);
}

@implementation XNChromiumBrowserModel {
  XNSpaceStore* _store;
  raw_ptr<BrowserWindowInterface> _browser;
  raw_ptr<TabStripModel> _tabStrip;
  BOOL _privateWindow;  // Incognito or guest profile.
  std::unique_ptr<XNTabStripObserver> _observer;
  std::unique_ptr<XNProgressObserver> _progressObserver;
  // The xenon.* settings (and the Helium / Chromium prefs Xenon maps to its
  // own UI), observed live.
  PrefChangeRegistrar _prefObserver;
  // Local state: the browser-wide sidebar show / peek settings.
  PrefChangeRegistrar _localObserver;
  // Tests: record the Chromium command ids instead of running them.
  BOOL _logCommandsOnly;
  NSMutableArray<NSNumber*>* _commandLog;
  // Loaded tabs: the XNTab of each WebContents (a favorite's tile, or the
  // row of a tab item).
  std::map<content::WebContents*, XNTab*> _tabs;
  // Spaces, folders, favorites, tab items and the archive, shared by every
  // window of the profile (persisted). See xn_profile_state.h.
  XNProfileState* _state;
  NSMutableArray<XNSpace*>* _spaces;
  // Per-window XNSpace objects (they hold this window's rows) by space id.
  NSMutableDictionary<NSNumber*, XNSpace*>* _spaceObjects;
  // One XNTab per tab item this window owns (loaded or not), stable so rows
  // keep their identity when an item loads.
  NSMutableDictionary<NSString*, XNTab*>* _itemTabs;
  // One XNTab per favorite id (stable for the tiles).
  NSMutableDictionary<NSString*, XNTab*>* _favoriteTabs;
  NSArray<XNTab*>* _favorites;
  NSInteger _currentSpaceID;
  // The registry id of the Space this window's profile backs (0: private
  // window, no registry).
  NSInteger _ownSpaceID;
  // Another Space shown while the host switches to it (0: own).
  NSInteger _displayedSpaceID;
  // > 0 while another member's model forwards a call here: this model then
  // answers for its own Space (-displayingForeign is NO).
  int _answeringForOwn;
  NSMutableDictionary<NSNumber*, XNSpace*>* _placeholderSpaces;
  // Space new tabs are tagged with while one of our own commands opens them
  // (0 = not our command: Chromium opened it).
  NSInteger _pendingSpaceID;
  // Item a WebContents opened by our own command shows (loading a row or a
  // favorite).
  NSString* _pendingItemID;
  // Space id -> last active tab there, restored when switching back.
  NSMapTable<NSNumber*, XNTab*>* _lastActive;
  XNTab* _trackedActive;
  // No tab is shown (a space with nothing open, the last shown tab closed):
  // the UI shows the empty state; the strip's active WebContents stays
  // hidden behind it. Reset when a tab is shown.
  BOOL _emptyState;
  // Our own close of the shown tab is in flight (Chromium may finish it
  // asynchronously and re-selects another tab then): that selection must not
  // end the empty state. Cleared when the WebContents is gone.
  raw_ptr<content::WebContents> _emptyClosing;
  // Space id -> item ids that were shown before, most recent first.
  NSMutableDictionary<NSNumber*, NSMutableArray<NSString*>*>* _tabHistoryIDs;
  NSMutableArray<XNTab*>* _archivedTabs;
  // The state's archive records behind |_archivedTabs| (this Space's only).
  NSMutableArray<XNStoredArchivedTab*>* _archivedRecords;
  NSMutableArray<XNHistoryEntry*>* _history;
  NSTimer* _archiveTimer;
  // `--archive-after=<seconds>`: wins over the persisted value for this run;
  // never written to defaults.
  BOOL _hasArchiveOverride;
  NSTimeInterval _archiveOverride;
  BOOL _updatePending;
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
  BOOL _stripSyncPending;
  BOOL _stateChangePending;
  BOOL _windowGone;
  // Last URL recorded in |_history| per tab.
  NSMapTable<XNTab*, NSString*>* _recordedURLs;
  std::unique_ptr<xenon::ChromiumServices> _services;
  BOOL _extensionsNotifyPending;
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
    _store = [[XNSpaceStore alloc] initWithEngine:self];
    _spaces = [NSMutableArray array];
    _spaceObjects = [NSMutableDictionary dictionary];
    _itemTabs = [NSMutableDictionary dictionary];
    _favoriteTabs = [NSMutableDictionary dictionary];
    _favorites = @[];
    _lastActive = [NSMapTable strongToWeakObjectsMapTable];
    _archivedTabs = [NSMutableArray array];
    _archivedRecords = [NSMutableArray array];
    _history = [NSMutableArray array];
    _recordedURLs = [NSMapTable weakToStrongObjectsMapTable];
    _faviconCache = [[XNLRUCache alloc] initWithLimit:kFaviconCacheLimit];
    _faviconMisses = [[XNLRUCache alloc] initWithLimit:kFaviconCacheLimit];
    _faviconWaiters = [NSMutableDictionary dictionary];
    _faviconTracker = std::make_unique<base::CancelableTaskTracker>();
    // Real browser: neutral symbols instead of coloured placeholder boxes.
    XNTheme.symbolPlaceholders = YES;
    xenon::PrepareProfileState(browser->GetProfile());
    XNMigrateDefaultsToPrefs(browser->GetProfile()->GetOriginalProfile()->GetPrefs());
    XNMigrateSidebarSettings(browser->GetProfile());
    [self observePrefs];
    _state = [XNProfileState stateForProfile:browser->GetProfile()];
    [_state.windowModels addObject:self];
    _privateWindow = browser->GetProfile()->IsOffTheRecord() ||
                     browser->GetProfile()->IsGuestSession();
    if (!_privateWindow) {
      // Spaces are profiles: this window shows one Space of its profile
      // (several Spaces may share it): the one its window host made it for,
      // else the Space of the tab it was made with, else the profile's most
      // recently shown Space.
      if (XNStoredSpace* own = [self chooseOwnSpaceForBrowser:browser]) {
        _ownSpaceID = own.identifier;
        [XNSpaceRegistry.shared bindState:_state];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(registryChanged:)
                                                   name:XNSpaceRegistryDidChangeNotification
                                                 object:nil];
      }
    }
    [self syncSpacesFromState];
    _currentSpaceID = [self stateCurrentSpaceID];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(profileStateChanged:)
                                               name:XNProfileStateDidChangeNotification
                                             object:_state];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(profileStateLoaded:)
                                               name:XNProfileStateDidLoadNotification
                                             object:_state];
    // Audio / media session changes of any WebContents (xn_tab_media.h).
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(tabMediaChanged:)
                                               name:XNTabMediaDidChangeNotification
                                             object:nil];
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
    callbacks.extensions_changed = base::BindRepeating(^{
      [weakSelf extensionsChanged];
    });
    callbacks.downloads_changed = base::BindRepeating(^{
      [weakSelf emit:XNSpaceEventDownloads tabs:@[]];
    });
    if (browserView) {
      _services = std::make_unique<xenon::ChromiumServices>(
          browser, browserView, std::move(callbacks));
    }
    {
      const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
      if (cl->HasSwitch("archive-after")) {
        _archiveOverride = [base::SysUTF8ToNSString(
            cl->GetSwitchValueASCII("archive-after")) doubleValue];
        _hasArchiveOverride = YES;
      }
    }
    _archiveTimer = [NSTimer
        scheduledTimerWithTimeInterval:kArchiveCheckSeconds
                               repeats:YES
                                 block:^(NSTimer* timer) {
                                   [weakSelf archiveInactiveTabs];
                                 }];
    [self adoptUnownedItems];
    [self rebuild];
    [self syncArchive];
    [self emit:XNSpaceEventRefresh tabs:@[]];
    [self emit:XNSpaceEventExtensions tabs:@[]];
    [self emit:XNSpaceEventDownloads tabs:@[]];
  }
  return self;
}

- (XNSpaceStore*)store {
  return _store;
}

// Reports the live state to the store (xn_space_store.h); only what |kind|
// changes is read.
- (void)emit:(XNSpaceEventKind)kind tabs:(NSArray<XNTab*>*)tabs {
  XNSpaceEvent* event = [[XNSpaceEvent alloc] init];
  event.kind = kind;
  switch (kind) {
    case XNSpaceEventStructure:
    case XNSpaceEventRefresh:
      event.spaces = self.spaces;
      event.currentSpaceIndex = self.currentSpaceIndex;
      event.favorites = self.favorites;
      event.activeTab = self.activeTab;
      event.archivedTabs = self.archivedTabs;
      break;
    case XNSpaceEventTabs:
    case XNSpaceEventLoadProgress:
      event.tabs = tabs;
      break;
    case XNSpaceEventExtensions:
      event.extensionActions = self.extensionActions;
      break;
    case XNSpaceEventDownloads:
      event.downloads = self.downloads;
      break;
  }
  [_store apply:event];
}

- (void)dealloc {
  [self shutdown];
}

// The registry Space this (normal) window shows; see -initWithBrowser:.
- (XNStoredSpace*)chooseOwnSpaceForBrowser:(BrowserWindowInterface*)browser {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  Profile* profile = browser->GetProfile();
  if (!registry) {
    return nil;
  }
  const NSInteger meant = [XNWindowHost spaceIDForNewBrowser:browser];
  if (meant > 0 && [registry space:meant isBackedByProfile:profile]) {
    return [registry spaceWithID:meant];
  }
  // A tab dragged out of a Space, a page Chromium opened with this window:
  // the Space its item belongs to, when it is one of this profile's.
  TabStripModel* strip = browser->GetTabStripModel();
  for (int i = 0; strip && i < strip->count(); ++i) {
    XenonTabData* data = XenonTabData::FromWebContents(strip->GetWebContentsAt(i));
    XNStoredItem* item = data ? [_state tabWithID:NS(data->item_id)] : nil;
    if (item && [registry space:item.spaceID isBackedByProfile:profile]) {
      return [registry spaceWithID:item.spaceID];
    }
  }
  return [registry spaceForProfile:profile];
}

// The state's current space as this window's: its own Space for a Space
// window (the state may back several Spaces), else the state's.
- (NSInteger)stateCurrentSpaceID {
  return _ownSpaceID ?: _state.currentSpaceID;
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
      [strongSelf emit:XNSpaceEventExtensions tabs:@[]];
    }
  });
}

- (void)shutdown {
  [self windowGone];
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:XNSpaceRegistryDidChangeNotification
                                              object:nil];
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:XNProfileStateDidChangeNotification
                                              object:_state];
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:XNProfileStateDidLoadNotification
                                              object:_state];
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:XNTabMediaDidChangeNotification
                                              object:nil];
  _faviconTracker.reset();
  [_faviconWaiters removeAllObjects];
  _services.reset();
  _prefObserver.Reset();
  _localObserver.Reset();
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

// Title / loading / favicon updates arrive in bursts; coalesce them.
- (void)scheduleIncrementalUpdate {
  if (_updatePending) {
    return;
  }
  _updatePending = YES;
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNChromiumBrowserModel* strongSelf = weakSelf;
    if (strongSelf) {
      strongSelf->_updatePending = NO;
      [strongSelf incrementalUpdateAndNotify];
    }
  });
}

// A change with an unknown cause (bookmarks, security state, services):
// everything is re-read.
- (void)tabChanged {
  _fullDirty = YES;
  [self scheduleIncrementalUpdate];
}

// One tab's page state changed (title, loading, favicon, URL).
- (void)tabChangedForContents:(content::WebContents*)contents {
  if (!contents) {
    [self tabChanged];
    return;
  }
  _dirtyContents.insert(contents);
  [self scheduleIncrementalUpdate];
}

// A WebContents' audio / media session state changed: re-read its tab if it
// is one of ours (the pointer is only compared).
- (void)tabMediaChanged:(NSNotification*)note {
  auto* contents = static_cast<content::WebContents*>(
      [note.userInfo[XNTabMediaContentsKey] pointerValue]);
  if (contents && _tabs.find(contents) != _tabs.end()) {
    [self tabChangedForContents:contents];
  }
}

// An icon for an unloaded row / favorite arrived: those rows refill from the
// cache on every rebuild, no loaded tab needs re-reading.
- (void)unloadedFaviconArrived {
  _forceFullNotify = YES;  // Rows / favorite tiles that are not "refreshed".
  [self scheduleIncrementalUpdate];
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

// The window is going away. Quitting keeps its tabs (they come back,
// unloaded, in the first window of the next run). A window the user closes
// takes its tabs with it, unless it is the profile's last window: then they
// stay, unowned, for the next window.
- (void)windowGone {
  if (_windowGone || !_state) {
    return;
  }
  _windowGone = YES;
  [_state.windowModels removeObject:self];
  const BOOL quitting = browser_shutdown::IsTryingToQuit() ||
                        browser_shutdown::HasShutdownStarted();
  if (!quitting) {
    // Another window of the same Space (a profile's state may back several
    // Spaces, each with its own window in a Xenon window).
    BOOL others = NO;
    for (XNChromiumBrowserModel* model in _state.windowModels.allObjects) {
      others |= model != self && model->_ownSpaceID == _ownSpaceID;
    }
    for (XNStoredItem* item in [_state.tabs copy]) {
      if (item.owner != self) {
        continue;
      }
      if (others) {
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
    if (!item.owner && [self ownsSpaceOfItem:item]) {
      item.owner = self;
      ++adopted;
    }
  }
  return adopted;
}

// Whether an unowned item belongs to this window's Space: its own Space's
// items (a state backing several Spaces lists each Space's for its window).
// Private windows and unbound states: every item.
- (BOOL)ownsSpaceOfItem:(XNStoredItem*)item {
  if (!_ownSpaceID) {
    return YES;
  }
  if (item.spaceID == _ownSpaceID) {
    return YES;
  }
  // A space the state does not know (cannot normally happen once bound):
  // the profile's first Space takes it, as the binding does.
  return ![_state spaceWithID:item.spaceID] &&
         _state.boundSpaceID == _ownSpaceID;
}

- (BOOL)hasLoadedItem:(NSString*)itemID {
  for (const auto& [contents, tab] : _tabs) {
    if ([tab.itemID isEqualToString:itemID] && !tab.isFavorite) {
      return YES;
    }
  }
  return NO;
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
    NSMutableArray* points = [NSMutableArray array];
    for (NSString* hex in stored.backgroundHexes) {
      NSColor* c = XNColorFromHexString(hex);
      if (c) {
        [points addObject:c];
      }
    }
    space.backgroundPoints = XNCleanBackgroundPoints(points);
    space.patternID = XNCleanPatternID(stored.patternID);
    space.patternOpacity = XNCleanPatternOpacity(stored.patternOpacity);
    space.backgroundSeed = XNCleanBackgroundSeed(stored.backgroundSeed);
    space.glassLevel = XNCleanGlassLevel(stored.glassLevel);
    space.panelBlur = XNCleanPanelBlur(stored.panelBlur);
    space.pinnedCollapsed = stored.pinnedCollapsed;
    if (_ownSpaceID) {
      // A Space's look is browser-wide (registry); the state only binds it.
      if (stored.identifier != _ownSpaceID) {
        continue;  // Another Space of the profile (or an unsplit test state).
      }
      if (XNStoredSpace* look = [XNSpaceRegistry.shared spaceWithID:_ownSpaceID]) {
        [self applyStoredLook:look toSpace:space];
      }
    }
    [list addObject:space];
  }
  if (!list.count && _state.spaces.count) {
    // No record for the own Space (it is being removed from the profile):
    // an empty own Space, never another Space's id.
    XNStoredSpace* first = _state.spaces.firstObject;
    const NSInteger sid = _ownSpaceID ?: first.identifier;
    XNSpace* space = _spaceObjects[@(sid)] ?: [[XNSpace alloc] init];
    space.identifier = sid;
    _spaceObjects[@(sid)] = space;
    [list addObject:space];
  }
  for (NSNumber* key in [_spaceObjects allKeys]) {
    if (key.integerValue != _ownSpaceID && ![_state spaceWithID:key.integerValue]) {
      [_spaceObjects removeObjectForKey:key];
    }
  }
  [_spaces setArray:list];
}

- (void)syncArchive {
  [_archivedTabs removeAllObjects];
  [_archivedRecords removeAllObjects];
  for (XNStoredArchivedTab* stored in _state.archive) {
    // This Space's (and unknown-space) archived tabs; another Space of the
    // profile lists its own.
    if (_ownSpaceID && stored.spaceID && stored.spaceID != _ownSpaceID) {
      continue;
    }
    [_archivedRecords addObject:stored];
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
  [self syncArchive];
  [self rebuildAndNotify];
}

// The file has been read: its tabs become this window's rows (the first
// window's), unloaded.
- (void)profileStateLoaded:(NSNotification*)note {
  _currentSpaceID = [self stateCurrentSpaceID];
  [self syncSpacesFromState];
  const NSUInteger adopted = [self adoptUnownedItems];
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

// Ownership changes are announced after the current rebuild, so the other
// window drops the row (never re-entrantly).
- (void)scheduleStateChanged {
  if (_stateChangePending) {
    return;
  }
  _stateChangePending = YES;
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNChromiumBrowserModel* strongSelf = weakSelf;
    if (strongSelf) {
      strongSelf->_stateChangePending = NO;
      [strongSelf->_state changed];
    }
  });
}

// Closes the pages whose items were removed with a deleted space (any window
// of the profile gets here through the state notification). Deferred: the strip
// cannot change inside its observer. A window cannot lose its last page: one
// stays as a hidden orphan.
- (void)scheduleCloseDeletedPages {
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNChromiumBrowserModel* me = weakSelf;
    if (!me || !me->_tabStrip || [me stateFrozen]) {
      return;
    }
    std::vector<content::WebContents*> doomed;
    for (int i = 0; i < me->_tabStrip->count(); ++i) {
      content::WebContents* contents = me->_tabStrip->GetWebContentsAt(i);
      XenonTabData* data = XenonTabData::FromWebContents(contents);
      if (data && !data->orphan && !data->item_id.empty() &&
          [me->_state.removedItemIDs containsObject:NS(data->item_id)]) {
        doomed.push_back(contents);
      }
    }
    if (doomed.empty()) {
      return;
    }
    if ((int)doomed.size() == me->_tabStrip->count()) {
      XenonTabData* keep = XenonTabData::FromWebContents(doomed.back());
      keep->orphan = true;
      keep->item_id.clear();
      doomed.pop_back();
      me->_emptyState = YES;
    }
    for (content::WebContents* contents : doomed) {
      int index = me->_tabStrip->GetIndexOfWebContents(contents);
      if (index != TabStripModel::kNoTab) {
        me->_tabStrip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_NONE);
      }
    }
    [me rebuildAndNotify];
  });
}

- (void)tabContentsClosed:(content::WebContents*)contents {
  if ([self stateFrozen]) {
    return;  // Window closing / quitting: see -windowGone.
  }
  if (contents == _emptyClosing) {
    _emptyClosing = nullptr;
  }
  XenonTabData* data = XenonTabData::FromWebContents(contents);
  XNStoredItem* item = data ? [_state tabWithID:NS(data->item_id)] : nil;
  // A favorite's page closing leaves the favorite alone, and closing a pinned
  // tab only unloads it: the item stays pinned in its space.
  if (item && item.owner == self && !item.pinned) {
    [_state.tabs removeObjectIdenticalTo:item];
    [_state setNeedsSave];
  }
}

// Chromium (or one of our commands) made another tab the active one: a tab is
// shown again, so the empty state ends.
- (void)stripSelectionChanged {
  if (!_emptyClosing) {
    _emptyState = NO;
  }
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

// Tab items this window lists in |spaceID|, pinned or not, in order.
- (NSArray<XNStoredItem*>*)itemsOfSpace:(NSInteger)spaceID
                                 pinned:(BOOL)pinned
                              excluding:(XNStoredItem*)excluded {
  NSMutableArray<XNStoredItem*>* out = [NSMutableArray array];
  for (XNStoredItem* item in _state.tabs) {
    if (item != excluded && item.owner == self && item.spaceID == spaceID &&
        item.pinned == pinned) {
      [out addObject:item];
    }
  }
  return out;
}

// Puts |item| at position |k| of its (space, pinned) section in this window.
- (void)placeItem:(XNStoredItem*)item
          inSpace:(NSInteger)spaceID
           pinned:(BOOL)pinned
          atIndex:(NSInteger)k {
  NSArray<XNStoredItem*>* section = [self itemsOfSpace:spaceID
                                                pinned:pinned
                                             excluding:item];
  [_state.tabs removeObjectIdenticalTo:item];
  item.spaceID = spaceID;
  item.pinned = pinned;
  item.owner = self;
  k = std::min(std::max(k, (NSInteger)0), (NSInteger)section.count);
  NSUInteger at;
  if (k < (NSInteger)section.count) {
    at = [_state.tabs indexOfObjectIdenticalTo:section[k]];
  } else if (section.count) {
    at = [_state.tabs indexOfObjectIdenticalTo:section.lastObject] + 1;
  } else {
    at = _state.tabs.count;
  }
  [_state.tabs insertObject:item atIndex:std::min(at, _state.tabs.count)];
  [_state setNeedsSave];
}

- (XNStoredItem*)itemForTab:(XNTab*)tab {
  return tab && !tab.isFavorite ? [_state tabWithID:tab.itemID] : nil;
}

// A WebContents that maps to no item (a new tab, a removed favorite's page,
// after a reset): a new unpinned tab item of this window. Our own commands
// append it to their space; a tab Chromium opened from a page goes after
// the nearest earlier tab of the same space in the strip (link order).
- (XNStoredItem*)newItemForContents:(content::WebContents*)contents
                       atStripIndex:(int)index {
  XNStoredItem* item = [[XNStoredItem alloc] init];
  item.spaceID = [self spaceIDForUntaggedTabAt:index];
  item.owner = self;
  [self updateItem:item fromContents:contents];
  if (!item.url.length) {
    const GURL& url = contents->GetVisibleURL();
    item.url = IsNewTabURL(url) ? XNNewTabURL : NS(url.spec());
    item.title = IsNewTabURL(url) ? @"New Tab" : item.url;
  }
  NSUInteger at = _state.tabs.count;
  if (!_pendingSpaceID && _tabStrip->GetOpenerOfTabAt(index)) {
    for (int j = index - 1; j >= 0; --j) {
      XenonTabData* data =
          XenonTabData::FromWebContents(_tabStrip->GetWebContentsAt(j));
      XNStoredItem* before = data ? [_state tabWithID:NS(data->item_id)] : nil;
      if (before && before.owner == self && before.spaceID == item.spaceID &&
          !before.pinned) {
        at = [_state.tabs indexOfObjectIdenticalTo:before] + 1;
        break;
      }
    }
  }
  [_state.tabs insertObject:item atIndex:std::min(at, _state.tabs.count)];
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

// An unloaded row: everything from the item.
- (void)fillTab:(XNTab*)tab fromItem:(XNStoredItem*)item {
  if (![tab.url isEqualToString:item.url]) {
    tab.url = item.url;
  }
  BOOL ntp = [item.url isEqualToString:XNNewTabURL];
  tab.title = item.title.length ? item.title : (ntp ? @"New Tab" : item.url);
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
  tab.favicon = favicon;
  tab.lastActiveDate = item.lastActive;
  tab.unloaded = YES;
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

// Space a newly seen tab belongs to: the space one of our commands is
// opening it in, else its opener's, else the current space.
- (NSInteger)spaceIDForUntaggedTabAt:(int)index {
  if (_pendingSpaceID && [self spaceWithID:_pendingSpaceID]) {
    return _pendingSpaceID;
  }
  if (tabs::TabInterface* opener = _tabStrip->GetOpenerOfTabAt(index)) {
    if (XenonTabData* data = XenonTabData::FromWebContents(opener->GetContents())) {
      XNStoredItem* item = [_state tabWithID:NS(data->item_id)];
      if (item && [self spaceWithID:item.spaceID]) {
        return item.spaceID;
      }
    }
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
  tab.loadProgress = tab.loading ? contents->GetLoadProgress() : 0;
  tab.canGoBack = contents->GetController().CanGoBack();
  tab.canGoForward = contents->GetController().CanGoForward();
  // Media buttons: audio alert state and the media session (watched from now
  // on; changes come back through -tabMediaChanged:).
  const xenon::TabMediaState media = xenon::GetTabMediaState(contents);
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
    [self recordVisit:url title:title color:tab.faviconColor];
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
  _tabs.clear();
  [self syncSpacesFromState];
  if (![self spaceWithID:_currentSpaceID]) {
    // This window's space was deleted (here or in another window): the state's
    // current space is the neighbour the deleting window moved to.
    const NSInteger stateCurrent = [self stateCurrentSpaceID];
    _currentSpaceID = [self spaceWithID:stateCurrent] ? stateCurrent
                                                      : _spaces.firstObject.identifier;
  }
  const BOOL frozen = [self stateFrozen];
  BOOL dirty = NO;
  BOOL ownershipChanged = NO;
  NSMutableSet<NSString*>* openFavorites = [NSMutableSet set];
  BOOL deletedPages = NO;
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
      if (!data->item_id.empty() &&
          [_state.removedItemIDs containsObject:NS(data->item_id)]) {
        deletedPages = YES;  // Its space was deleted: the page goes.
        continue;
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
      XNStoredItem* item = [_state tabWithID:itemID];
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
        data->item_id = base::SysNSStringToUTF8(item.identifier);
      } else if (item.owner != self) {
        // Moved here from another window (or adopted).
        item.owner = self;
        ownershipChanged = YES;
      }
      loaded[item.identifier] = [NSValue valueWithPointer:contents];
      if (!frozen &&
          (full || justInitialized || !_itemTabs[item.identifier] ||
           dirtyContents.count(contents))) {
        dirty |= [self updateItem:item fromContents:contents];
      }
    }
  }

  // Rows: the items this window owns.
  NSMutableDictionary<NSNumber*, NSMutableArray<XNTab*>*>* pinned =
      [NSMutableDictionary dictionary];
  NSMutableDictionary<NSNumber*, NSMutableArray<XNTab*>*>* unpinned =
      [NSMutableDictionary dictionary];
  for (XNSpace* space in _spaces) {
    pinned[@(space.identifier)] = [NSMutableArray array];
    unpinned[@(space.identifier)] = [NSMutableArray array];
  }
  NSMutableDictionary<NSString*, XNTab*>* itemTabs = [NSMutableDictionary dictionary];
  for (XNStoredItem* item in _state.tabs) {
    if (item.owner != self) {
      continue;
    }
    if (![self spaceWithID:item.spaceID]) {
      item.spaceID = _currentSpaceID;
      dirty = YES;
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
        [self updateTab:tab fromContents:contents];
        _tabsRefreshedCount++;
        [_refreshedTabs addObject:tab];
        if (HasNoCommit(contents) && item.title.length) {
          tab.title = item.title;  // Opening: keep the saved title meanwhile.
        }
        if (!tab.favicon) {
          tab.favicon = item.faviconImage;
        }
      }
      _tabs[contents] = tab;
    } else {
      [self fillTab:tab fromItem:item];
      if (freshTab) {
        [_refreshedTabs addObject:tab];
      }
    }
    if (!frozen) {
      item.active = contents && contents == active;
    }
    tab.pinned = item.pinned;
    itemTabs[item.identifier] = tab;
    [(item.pinned ? pinned : unpinned)[@(item.spaceID)] addObject:tab];
  }
  _itemTabs = itemTabs;
  if (deletedPages) {
    [self scheduleCloseDeletedPages];
  }

  // Favorite tiles: the open page's state, else the saved page.
  // Each space owns its favorites (the record's spaceID).
  NSMutableDictionary<NSNumber*, NSMutableArray<XNTab*>*>* favoritesBySpace =
      [NSMutableDictionary dictionary];
  NSMutableSet<NSString*>* liveFavoriteIDs = [NSMutableSet set];
  for (XNStoredItem* record in _state.favorites) {
    XNTab* tab = [self favoriteTabForItem:record];
    [liveFavoriteIDs addObject:record.identifier];
    if (![openFavorites containsObject:record.identifier]) {
      [self resetFavoriteTab:tab toItem:record];
    }
    NSNumber* key = @(record.spaceID);
    if (!favoritesBySpace[key]) {
      favoritesBySpace[key] = [NSMutableArray array];
    }
    [favoritesBySpace[key] addObject:tab];
  }
  for (NSString* fid in [_favoriteTabs allKeys]) {
    if (![liveFavoriteIDs containsObject:fid]) {
      [_favoriteTabs removeObjectForKey:fid];
    }
  }

  XNTab* activeTab = nil;
  if (active) {
    auto it = _tabs.find(active);
    if (it != _tabs.end()) {
      activeTab = it->second;
      // The window shows the space that owns the active tab or favorite.
      XNStoredItem* item = activeTab.isFavorite
                               ? [_state favoriteWithID:activeTab.itemID]
                               : [_state tabWithID:activeTab.itemID];
      if (item) {
        _currentSpaceID = item.spaceID;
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
    [space.favorites setArray:favoritesBySpace[key] ?: @[]];
    space.selectedFavorite = nil;
    if (activeTab && space.identifier == _currentSpaceID) {
      index = activeTab.isFavorite ? NSNotFound
                                   : [list indexOfObjectIdenticalTo:activeTab];
      if (activeTab.isFavorite) {
        space.selectedFavorite = activeTab;
      }
      [_lastActive setObject:activeTab forKey:key];
    } else if (XNTab* last = [_lastActive objectForKey:key]) {
      index = [list indexOfObjectIdenticalTo:last];
    }
    // Only a loaded tab can be the active one.
    if (index != NSNotFound && list[index].unloaded) {
      index = NSNotFound;
    }
    space.activeIndex = index == NSNotFound ? -1 : (NSInteger)index;
    if (space.identifier == _currentSpaceID) {
      _favorites = [space.favorites copy];  // The window shows this space's.
    }
  }

  // Stamp activity for auto-archiving, like the mock model.
  if (activeTab != _trackedActive) {
    [self recordTabHistoryFrom:_trackedActive to:activeTab];
    NSDate* now = [NSDate date];
    _trackedActive.lastActiveDate = now;
    activeTab.lastActiveDate = now;
    if (!frozen) {
      for (XNStoredItem* item in @[ [self itemForTab:_trackedActive] ?: NSNull.null,
                                    [self itemForTab:activeTab] ?: NSNull.null ]) {
        if ([item isKindOfClass:XNStoredItem.class]) {
          item.lastActive = now;
          dirty = YES;
        }
      }
    }
    _trackedActive = activeTab;
  }

  if (!frozen) {
    if (dirty) {
      [_state setNeedsSave];
    }
    if (_state.loaded && !_ownSpaceID) {
      // Private windows. A Space window's start Space is the registry's
      // most recently shown one, not the (shared) state's.
      _state.currentSpaceID = _currentSpaceID;
    }
    if (ownershipChanged) {
      [self scheduleStateChanged];
    }
    [self scheduleStripSync];
  }
}

// Everything the sidebar's structure and the toolbar's tab identity show:
// per space the id / name / emoji / collapse state / active index and its
// tabs (identity + pinned), the favorites, the current space and the active
// tab. Equal before and after an update = only tab contents changed.
- (std::vector<uintptr_t>)structureSignature {
  std::vector<uintptr_t> sig;
  sig.reserve(_tabs.size() + _spaces.count * 8 + 8);
  sig.push_back((uintptr_t)_currentSpaceID);
  sig.push_back((uintptr_t)_displayedSpaceID);
  sig.push_back((uintptr_t)(__bridge void*)_trackedActive);
  for (XNSpace* space in _spaces) {
    sig.push_back((uintptr_t)space.identifier);
    sig.push_back((uintptr_t)(__bridge void*)space);
    sig.push_back([space.name hash]);
    sig.push_back([space.emoji hash]);
    sig.push_back([[[space.backgroundPoints valueForKey:@"description"]
        componentsJoinedByString:@","] hash]);
    sig.push_back([space.patternID hash]);
    sig.push_back((uintptr_t)(space.patternOpacity * 1000));
    sig.push_back((uintptr_t)space.backgroundSeed);
    sig.push_back((uintptr_t)(space.glassLevel * 1000));
    sig.push_back((uintptr_t)(space.panelBlur * 1000));
    sig.push_back((uintptr_t)space.pinnedCollapsed);
    sig.push_back((uintptr_t)space.activeIndex);
    sig.push_back(space.tabs.count);
    for (XNTab* tab in space.tabs) {
      sig.push_back((uintptr_t)(__bridge void*)tab);
      sig.push_back((uintptr_t)tab.pinned);
    }
  }
  if (_ownSpaceID) {
    // Every Space's look (the switcher, the neighbour pages, the colours).
    for (XNStoredSpace* stored in XNSpaceRegistry.shared.spaces) {
      sig.push_back((uintptr_t)stored.identifier);
      sig.push_back([stored.name hash]);
      sig.push_back([stored.emoji hash]);
      sig.push_back([[stored.backgroundHexes componentsJoinedByString:@","] hash]);
      sig.push_back([stored.patternID hash]);
      sig.push_back((uintptr_t)(stored.patternOpacity * 1000));
      sig.push_back((uintptr_t)stored.backgroundSeed);
      sig.push_back((uintptr_t)(stored.glassLevel * 1000));
      sig.push_back((uintptr_t)(stored.panelBlur * 1000));
      sig.push_back((uintptr_t)stored.pinnedCollapsed);
    }
  }
  sig.push_back(0xfa);
  for (XNTab* favorite in _favorites) {
    sig.push_back((uintptr_t)(__bridge void*)favorite);
  }
  return sig;
}

// Applies a plain insert / remove / move / per-tab change: re-reads only the
// dirty tabs, then tells the UI the narrowest thing that changed.
- (void)incrementalUpdateAndNotify {
  const BOOL full = _fullDirty;
  const std::vector<uintptr_t> before = _structureSignature;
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
  [lines addObject:[NSString stringWithFormat:@"current=%ld active=%@",
                                              (long)_currentSpaceID,
                                              _trackedActive.itemID]];
  for (XNSpace* space in _spaces) {
    [lines addObject:[NSString stringWithFormat:@"space %ld %@ %@ bg=%@ pat=%@/%.2f seed=%u active=%ld coll=%d",
                                                (long)space.identifier, space.name,
                                                space.emoji,
                                                [bgHexes(space) componentsJoinedByString:@","],
                                                space.patternID,
                                                space.patternOpacity,
                                                space.backgroundSeed,
                                                (long)space.activeIndex,
                                                space.pinnedCollapsed]];
    for (XNTab* t in space.tabs) {
      [lines addObject:describe(t)];
    }
  }
  [lines addObject:@"favorites"];
  for (XNTab* t in _favorites) {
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

// Keeps the (hidden) tab strip in sidebar order: Chromium's own tab logic
// (next tab after a close, Cmd+Shift+T positions) then matches what the user
// sees. Deferred: the strip cannot change inside its observer callbacks.
- (void)scheduleStripSync {
  if (_stripSyncPending) {
    return;
  }
  _stripSyncPending = YES;
  __weak XNChromiumBrowserModel* weakSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    XNChromiumBrowserModel* strongSelf = weakSelf;
    if (strongSelf) {
      strongSelf->_stripSyncPending = NO;
      [strongSelf syncStripOrder];
    }
  });
}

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
  for (XNSpace* space in _spaces) {
    for (XNTab* tab in space.tabs) {
      auto it = contentsOf.find((__bridge void*)tab);
      if (it != contentsOf.end()) {
        order.push_back(it->second);
      }
    }
  }
  // Already in order (the common case): nothing to move.
  if (_tabStrip) {
    bool inOrder = true;
    for (int i = 0; inOrder && i < (int)order.size(); ++i) {
      inOrder = i < _tabStrip->count() && _tabStrip->GetWebContentsAt(i) == order[i];
    }
    if (inOrder) {
      return;
    }
  }
  for (int i = 0; i < (int)order.size() && _tabStrip; ++i) {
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

// A favorite with no open page shows its saved page and favicon.
- (void)resetFavoriteTab:(XNTab*)tab toItem:(XNStoredItem*)record {
  if (![tab.url isEqualToString:record.url]) {
    tab.url = record.url;
  }
  tab.title = record.title;
  tab.loading = NO;
  tab.canGoBack = NO;
  tab.canGoForward = NO;
  tab.bookmarked = NO;
  tab.audible = NO;
  tab.muted = NO;
  tab.mediaPlaybackState = XNMediaPlaybackStateNone;
  tab.unloaded = YES;
  tab.faviconColor = XNFaviconColorForURL(record.url);
  NSImage* favicon = record.faviconImage;
  if (!favicon) {
    __weak XNChromiumBrowserModel* weakSelf = self;
    favicon = [self faviconForPageURL:record.url
                           completion:^(NSImage* image) {
                             [weakSelf unloadedFaviconArrived];
                           }];
  }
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
    if (data && data->item_id == id && tab.isFavorite) {
      return contents;
    }
  }
  return nullptr;
}

- (void)notify {
  [self emit:XNSpaceEventStructure tabs:@[]];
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
  params.disposition = WindowOpenDisposition::NEW_FOREGROUND_TAB;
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
  _emptyState = NO;
  Navigate(&params);
  _pendingSpaceID = 0;
  [self closeOrphanContents];
  content::WebContents* contents = params.navigated_or_inserted_contents;
  if (!contents) {
    return nil;
  }
  // The insertion already rebuilt; make sure the item is in the right space
  // even if the tab got an opener in another one.
  XNStoredItem* item = [_state tabWithID:NS(TabData(contents)->item_id)];
  if (item && item.spaceID != spaceID && [self spaceWithID:spaceID]) {
    [self placeItem:item inSpace:spaceID pinned:NO atIndex:NSIntegerMax];
    [self incrementalUpdateAndNotify];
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
  if (newTab || ![self ownActiveTab]) {
    NavigateParams params(_browser, url, transition);
    params.disposition = WindowOpenDisposition::NEW_FOREGROUND_TAB;
    _pendingSpaceID = _currentSpaceID;
    _emptyState = NO;
    Navigate(&params);
    _pendingSpaceID = 0;
    [self closeOrphanContents];
    if (content::WebContents* contents = params.navigated_or_inserted_contents) {
      XNStoredItem* item = [_state tabWithID:NS(TabData(contents)->item_id)];
      if (item && item.spaceID != _currentSpaceID &&
          [self spaceWithID:_currentSpaceID]) {
        [self placeItem:item
                inSpace:_currentSpaceID
                 pinned:NO
                atIndex:NSIntegerMax];
        [self incrementalUpdateAndNotify];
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

#pragma mark Tab history

// The tab that stops being shown goes to the front of its space's history
// (most recent first); the one that becomes shown leaves it. Per space.
- (void)recordTabHistoryFrom:(XNTab*)old to:(XNTab*)now {
  if (!_tabHistoryIDs) {
    _tabHistoryIDs = [NSMutableDictionary dictionary];
  }
  for (XNStoredItem* item in @[ [self itemForTab:now] ?: NSNull.null,
                                [self itemForTab:old] ?: NSNull.null ]) {
    if (![item isKindOfClass:XNStoredItem.class]) {
      continue;
    }
    NSMutableArray<NSString*>* list = _tabHistoryIDs[@(item.spaceID)];
    if (!list) {
      list = [NSMutableArray array];
      _tabHistoryIDs[@(item.spaceID)] = list;
    }
    [list removeObject:item.identifier];
    if (item == [self itemForTab:old]) {
      [list insertObject:item.identifier atIndex:0];
      if (list.count > 50) {
        [list removeLastObject];
      }
    }
  }
}

// The most recent history tab of |space| that is still open and loaded.
- (XNTab*)loadedHistoryTabInSpace:(XNSpace*)space excluding:(XNTab*)excluded {
  for (NSString* identifier in _tabHistoryIDs[@(space.identifier)]) {
    XNTab* tab = _itemTabs[identifier];
    if (tab && tab != excluded && !tab.unloaded && [space.tabs containsObject:tab] &&
        [self contentsForTab:tab]) {
      return tab;
    }
  }
  return nil;
}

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
  // Set first: Chromium re-selects another tab while the close runs, and the
  // rebuilds in between must neither show it nor move the current space.
  _emptyState = YES;
  if (closing && _tabStrip && _tabStrip->count() > 1) {
    _emptyClosing = closing;
    __weak XNChromiumBrowserModel* weakSelf = self;
    // Failsafe: a close that never completes (beforeunload) must not freeze
    // selection handling.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
                     if (XNChromiumBrowserModel* me = weakSelf) {
                       me->_emptyClosing = nullptr;
                     }
                   });
  }
  if (closing && _tabStrip) {
    int index = _tabStrip->GetIndexOfWebContents(closing);
    if (index != TabStripModel::kNoTab) {
      if (_tabStrip->count() == 1) {
        XenonTabData* data = TabData(closing);
        XNStoredItem* item = [_state tabWithID:NS(data->item_id)];
        if (item && item.owner == self && !item.pinned) {
          [_state.tabs removeObjectIdenticalTo:item];
        }
        data->orphan = true;
        data->item_id.clear();  // A pinned item stays, unloaded.
        [_state setNeedsSave];
      } else {
        _tabStrip->CloseWebContentsAt(index,
                                      TabCloseTypes::CLOSE_USER_GESTURE |
                                          TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
      }
    }
  }
  _emptyState = YES;
  [self rebuildAndNotify];

}

// The nearest loaded row to |index| in |space| (after it first), or nil.
- (XNTab*)loadedNeighbourOf:(NSInteger)index inSpace:(XNSpace*)space {
  NSInteger n = space.tabs.count;
  for (NSInteger d = 1; d < n; ++d) {
    for (NSInteger j : {index + d, index - d}) {
      if (j >= 0 && j < n && !space.tabs[j].unloaded &&
          [self contentsForTab:space.tabs[j]]) {
        return space.tabs[j];
      }
    }
  }
  return nil;
}

// The tab to show in |space|: its last active one if loaded, else any
// loaded one (nil: the space has no page open in this window).
- (XNTab*)loadedTabToShowInSpace:(XNSpace*)space {
  XNTab* target = [_lastActive objectForKey:@(space.identifier)];
  if (target.isFavorite && [space.favorites containsObject:target] &&
      [self contentsForFavoriteID:target.itemID]) {
    return target;  // The space was showing one of its favorites.
  }
  if ([space.tabs containsObject:target] && [self contentsForTab:target]) {
    return target;
  }
  for (XNTab* tab in space.tabs) {
    if ([self contentsForTab:tab]) {
      return tab;
    }
  }
  return nil;
}

#pragma mark Spaces are profiles

// This window's own Space (its profile's). Private windows: their one space.
- (XNSpace*)ownSpace {
  return [self spaceWithID:_currentSpaceID] ?: _spaces.firstObject;
}

- (NSInteger)ownSpaceID {
  return _ownSpaceID;
}

- (NSInteger)displayedSpaceID {
  return _displayedSpaceID ?: _ownSpaceID;
}

- (BOOL)readyForSpaces {
  return _state.loaded && _tabStrip && !_windowGone;
}

- (BrowserWindowInterface*)browser {
  return _browser;
}

// Showing another Space's rows while the host switches to it.
- (BOOL)displayingForeign {
  return !_answeringForOwn && _ownSpaceID && _displayedSpaceID &&
         _displayedSpaceID != _ownSpaceID;
}

// The member model of the displayed Space (commands go there while it is
// displayed), or nil.
- (XNChromiumBrowserModel*)displayedMember {
  if (![self displayingForeign]) {
    return nil;
  }
  XNChromiumBrowserModel* member =
      [[XNWindowHost hostOfModel:self] modelForSpace:_displayedSpaceID];
  return member != self ? member : nil;
}

// A Space with no window yet: its registry look, no rows.
- (XNSpace*)placeholderForSpace:(XNStoredSpace*)stored {
  if (!_placeholderSpaces) {
    _placeholderSpaces = [NSMutableDictionary dictionary];
  }
  XNSpace* space = _placeholderSpaces[@(stored.identifier)];
  if (!space) {
    space = [[XNSpace alloc] init];
    space.identifier = stored.identifier;
    space.activeIndex = -1;
    _placeholderSpaces[@(stored.identifier)] = space;
  }
  [self applyStoredLook:stored toSpace:space];
  return space;
}

- (void)applyStoredLook:(XNStoredSpace*)stored toSpace:(XNSpace*)space {
  space.name = stored.name;
  space.emoji = stored.emoji;
  NSMutableArray* points = [NSMutableArray array];
  for (NSString* hex in stored.backgroundHexes) {
    NSColor* c = XNColorFromHexString(hex);
    if (c) {
      [points addObject:c];
    }
  }
  space.backgroundPoints = XNCleanBackgroundPoints(points);
  space.patternID = XNCleanPatternID(stored.patternID);
  space.patternOpacity = XNCleanPatternOpacity(stored.patternOpacity);
  space.backgroundSeed = XNCleanBackgroundSeed(stored.backgroundSeed);
  space.glassLevel = XNCleanGlassLevel(stored.glassLevel);
  space.panelBlur = XNCleanPanelBlur(stored.panelBlur);
  space.pinnedCollapsed = stored.pinnedCollapsed;
  space.profileIdentifier = stored.profileDir;
}

// Where a space's look is kept: the registry (normal windows) or the
// profile state (private windows' one space).
- (XNStoredSpace*)storedSpaceFor:(XNSpace*)space {
  if (_ownSpaceID) {
    return [XNSpaceRegistry.shared spaceWithID:space.identifier];
  }
  return [_state spaceWithID:space.identifier];
}

- (void)storedSpacesChanged {
  if (_ownSpaceID) {
    [XNSpaceRegistry.shared changed];  // Every window of every Space.
  } else {
    [_state changed];
  }
}

// Registry saves happen for reasons the sidebar does not show (another
// Space's profile loaded, a profile name synced): only a visible change
// reloads (a reload would cancel a running slide).
- (void)registryChanged:(NSNotification*)note {
  if (_displayedSpaceID &&
      ![XNSpaceRegistry.shared spaceWithID:_displayedSpaceID]) {
    _displayedSpaceID = 0;
  }
  const std::vector<uintptr_t> before = _structureSignature;
  [self rebuild];
  _structureSignature = [self structureSignature];
  [self watchActiveProgress];
  [self emit:before != _structureSignature ? XNSpaceEventStructure : XNSpaceEventRefresh tabs:@[]];
}

- (void)displaySpace:(NSInteger)spaceID {
  const NSInteger shown = spaceID == _ownSpaceID ? 0 : spaceID;
  if (shown == _displayedSpaceID) {
    return;
  }
  _displayedSpaceID = shown;
  [self rebuildAndNotify];
}

- (void)spaceShown {
  _displayedSpaceID = -1;  // Forces the notification below.
  [self displaySpace:_ownSpaceID];
}

- (void)spaceHidden {
  [self displaySpace:_ownSpaceID];
}

// Only while this window displays that Space: a full reload would cancel a
// running slide, and a neighbour page reads the other Space's rows when a
// slide starts anyway.
- (void)groupMemberChanged {
  [self emit:[self displayingForeign] ? XNSpaceEventStructure : XNSpaceEventRefresh tabs:@[]];
}

- (void)showEmptyState {
  if (!_emptyState) {
    [self enterEmptyStateClosing:nullptr];
  }
}

- (content::WebContents*)openURLInOwnSpace:(const GURL&)url {
  XNTab* tab = [self openURL:url inSpace:_currentSpaceID];
  return tab ? [self contentsForTab:tab] : nullptr;
}

#pragma mark XNBrowserModelProtocol: state

// Every Space in registry order: this window's own one, the other Spaces'
// windows' own ones (live rows, for the swipe's neighbour page and while
// switching), a placeholder for a Space whose window is still being made.
- (NSArray<XNSpace*>*)spaces {
  XNSpaceRegistry* registry = _ownSpaceID ? XNSpaceRegistry.shared : nil;
  if (!registry) {
    return _spaces;
  }
  XNWindowHost* group = [XNWindowHost hostOfModel:self];
  NSMutableArray<XNSpace*>* out = [NSMutableArray array];
  for (XNStoredSpace* stored in registry.spaces) {
    if (stored.identifier == _ownSpaceID) {
      if (XNSpace* own = [self ownSpace]) {
        [out addObject:own];
      }
      continue;
    }
    XNChromiumBrowserModel* member = [group modelForSpace:stored.identifier];
    XNSpace* space = member.ownSpaceID == stored.identifier ? [member ownSpace] : nil;
    [out addObject:space ?: [self placeholderForSpace:stored]];
  }
  return out.count ? out : _spaces;
}

// The current space's favorites (each space owns its own list).
- (NSArray<XNTab*>*)favorites {
  if ([self displayingForeign]) {
    return [self.currentSpace.favorites copy] ?: @[];
  }
  return _favorites;
}

- (NSInteger)currentSpaceIndex {
  NSArray<XNSpace*>* spaces = self.spaces;
  const NSInteger shown = [self displayingForeign] ? _displayedSpaceID : _currentSpaceID;
  for (NSUInteger i = 0; i < spaces.count; ++i) {
    if (spaces[i].identifier == shown) {
      return (NSInteger)i;
    }
  }
  for (NSUInteger i = 0; i < spaces.count; ++i) {
    if (spaces[i].identifier == _currentSpaceID) {
      return (NSInteger)i;
    }
  }
  return 0;
}

- (XNSpace*)currentSpace {
  NSArray<XNSpace*>* spaces = self.spaces;
  NSInteger index = self.currentSpaceIndex;
  return index < (NSInteger)spaces.count ? spaces[index] : [self ownSpace];
}

- (XNTab*)ownActiveTab {
  if (!_tabStrip || _emptyState) {
    return nil;
  }
  auto it = _tabs.find(_tabStrip->GetActiveWebContents());
  return it == _tabs.end() ? nil : it->second;
}

- (XNTab*)activeTab {
  if ([self displayingForeign]) {
    // A Space whose member is not ready yet (a new Space being made): its
    // empty state, never this window's own page under its sidebar.
    XNChromiumBrowserModel* member = [self displayedMember];
    if (!member.readyForSpaces) {
      return nil;
    }
    base::AutoReset<int> own(&member->_answeringForOwn, member->_answeringForOwn + 1);
    return member.activeTab;
  }
  return [self ownActiveTab];
}

- (XNTab*)selectedFavorite {
  XNTab* active = self.activeTab;
  return active.isFavorite ? active : nil;
}

// Shows the favorite's page: its open WebContents in this window, else a new
// one (kept out of every space) on its saved URL.
- (void)selectFavorite:(XNTab*)favorite {
  XN_FORWARD(selectFavorite:favorite);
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
  XN_FORWARD(closeSelectedFavorite);
  if (!_tabStrip || ![self ownActiveTab].isFavorite) {
    return;
  }
  content::WebContents* favorite = _tabStrip->GetActiveWebContents();
  XNSpace* space = [self ownSpace];
  XNTab* target = [self loadedHistoryTabInSpace:space excluding:nil]
                      ?: [self loadedTabToShowInSpace:space];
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
  // Nothing else to show: the empty state (the favorite's page closes, or is
  // kept hidden when it is the window's only tab).
  XenonTabData* data = TabData(favorite);
  if (_tabStrip && _tabStrip->count() == 1) {
    data->orphan = true;
    data->item_id.clear();
    _emptyState = YES;
    [self rebuildAndNotify];
    return;
  }
  [self enterEmptyStateClosing:favorite];
}

- (BOOL)isPrivateWindow {
  return _privateWindow;
}

- (BOOL)canAddTabToFavorites:(XNTab*)tab {
  XN_FORWARD_VALUE(canAddTabToFavorites:tab, NO);
  // Private windows: favorites are the profile's, hidden here (decision:
  // hidden, not read-only, so no private page ever lands in them).
  return !_privateWindow && tab && !tab.isFavorite && !tab.isNewTabPage &&
         [self favoriteRecordsOfSpace:_currentSpaceID].count <
             (NSUInteger)kXNMaxFavorites &&
         [self itemForTab:tab] != nil;
}

// The favorite records of |spaceID| in tile order (the space's own list).
- (NSArray<XNStoredItem*>*)favoriteRecordsOfSpace:(NSInteger)spaceID {
  NSMutableArray<XNStoredItem*>* out = [NSMutableArray array];
  for (XNStoredItem* record in _state.favorites) {
    if (record.spaceID == spaceID) {
      [out addObject:record];
    }
  }
  return out;
}

// The tab's item becomes the favorite (same id): an open WebContents turns
// into the favorite's page (Arc: the tab moves into the favorites).
- (BOOL)addTabToFavorites:(XNTab*)tab atIndex:(NSInteger)index {
  XN_FORWARD_VALUE(addTabToFavorites:tab atIndex:index, NO);
  if (![self canAddTabToFavorites:tab]) {
    return NO;
  }
  XNStoredItem* item = [self itemForTab:tab];
  [_state.tabs removeObjectIdenticalTo:item];
  item.spaceID = _currentSpaceID;  // The current space owns it.
  item.pinned = NO;
  item.folderID = nil;
  item.owner = nil;
  item.active = NO;
  // |index| counts this space's favorites; map it into the profile's list.
  NSArray<XNStoredItem*>* mine = [self favoriteRecordsOfSpace:_currentSpaceID];
  NSInteger count = mine.count;
  if (index < 0 || index > count) {
    index = count;
  }
  NSUInteger at = index < count ? [_state.favorites indexOfObjectIdenticalTo:mine[index]]
                                : _state.favorites.count;
  [_state.favorites insertObject:item atIndex:at];
  [_state changed];  // Rebuilds every window of the profile.
  return YES;
}

- (void)removeFavorite:(XNTab*)favorite {
  XN_FORWARD(removeFavorite:favorite);
  NSString* fid = [self favoriteIDForTab:favorite];
  XNStoredItem* record = fid ? [_state favoriteWithID:fid] : nil;
  if (!record) {
    return;
  }
  [_state.favorites removeObject:record];
  // Its open page (any window) turns into a normal tab on the next rebuild.
  [_state changed];
}

- (void)moveFavoriteAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  XN_FORWARD(moveFavoriteAtIndex:from toIndex:to);
  NSArray<XNStoredItem*>* mine = [self favoriteRecordsOfSpace:_currentSpaceID];
  NSInteger n = mine.count;
  if (from < 0 || from >= n) {
    return;
  }
  to = std::min(std::max(to, (NSInteger)0), n - 1);
  if (from == to) {
    return;
  }
  // Reorder inside this space's slots of the profile's list.
  NSMutableArray<XNStoredItem*>* order = [mine mutableCopy];
  XNStoredItem* record = order[from];
  [order removeObjectAtIndex:from];
  [order insertObject:record atIndex:to];
  NSMutableIndexSet* slots = [NSMutableIndexSet indexSet];
  for (XNStoredItem* r in mine) {
    [slots addIndex:[_state.favorites indexOfObjectIdenticalTo:r]];
  }
  __block NSUInteger k = 0;
  [slots enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL*) {
    _state.favorites[idx] = order[k++];
  }];
  [_state changed];
}

- (XNTab*)openFavoriteInNewTab:(XNTab*)favorite {
  XN_FORWARD_VALUE(openFavoriteInNewTab:favorite, nil);
  NSString* url = favorite.url.length ? favorite.url : favorite.homeURL;
  if (![self favoriteIDForTab:favorite] || !url.length) {
    return nil;
  }
  return [self addNewTabWithURL:url];
}

- (void)setPinnedCollapsed:(BOOL)collapsed forSpace:(XNSpace*)space {
  space.pinnedCollapsed = collapsed;
  XNStoredSpace* stored = [self storedSpaceFor:space];
  if (stored && stored.pinnedCollapsed != collapsed) {
    stored.pinnedCollapsed = collapsed;
    // No change notification: the sidebar animates this itself; other
    // windows pick it up on their next rebuild.
    if (_ownSpaceID) {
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

// xenon.archive_after_seconds (the `--archive-after=<s>` switch wins until the
// setting is changed).
- (NSTimeInterval)archiveInterval {
  if (_hasArchiveOverride) {
    return _archiveOverride;
  }
  PrefService* prefs = [self prefs];
  return prefs ? prefs->GetInteger(xenon::xprefs::kArchiveAfterSeconds)
               : XNArchiveIntervalDefault;
}

- (void)setArchiveInterval:(NSTimeInterval)interval {
  _hasArchiveOverride = NO;
  if (PrefService* prefs = [self prefs]) {
    prefs->SetInteger(xenon::xprefs::kArchiveAfterSeconds,
                      static_cast<int>(std::max(0.0, interval)));
  }
}

// Unpinned tabs of this window, loaded or not, idle for longer than the
// archive interval (unloaded ones: since they were last active, saved).
- (void)archiveInactiveTabs {
  NSTimeInterval interval = self.archiveInterval;
  if (interval <= 0 || !_tabStrip || [self stateFrozen]) {
    return;
  }
  NSDate* cutoff = [NSDate dateWithTimeIntervalSinceNow:-interval];
  XNTab* active = [self ownActiveTab];
  NSMutableArray<XNTab*>* stale = [NSMutableArray array];
  for (XNSpace* space in _spaces) {
    for (XNTab* tab in space.tabs) {
      if (tab != active && !tab.pinned &&
          [tab.lastActiveDate compare:cutoff] == NSOrderedAscending) {
        [stale addObject:tab];
      }
    }
  }
  [self archiveTabs:stale];
}

- (void)archiveTab:(XNTab*)tab {
  if (_ownSpaceID && tab && ![self ownsTab:tab]) {
    [[self memberOwningTab:tab] archiveTab:tab];
    return;
  }
  if (tab && !tab.isFavorite) {
    [self archiveTabs:@[ tab ]];
  }
}

// Closes |list| (loaded or not) into Recently Archived (profile-wide,
// persisted, newest first, max 50).
- (void)archiveTabs:(NSArray<XNTab*>*)list {
  if (!list.count || !_tabStrip) {
    return;
  }
  NSMutableArray<XNStoredArchivedTab*>* archived = [NSMutableArray array];
  std::vector<content::WebContents*> doomed;
  for (XNTab* tab in list) {
    XNStoredItem* item = [self itemForTab:tab];
    if (!item) {
      continue;
    }
    XNStoredArchivedTab* record = [[XNStoredArchivedTab alloc] init];
    record.title = tab.title;
    record.url = item.url.length ? item.url : tab.url;
    record.date = tab.lastActiveDate ?: [NSDate date];
    record.faviconURL = item.faviconURL;
    record.faviconPNG = item.faviconPNG;
    record.spaceID = item.spaceID;  // Deleting that space drops this record.
    if (tab.favicon && !tab.isNewTabPage) {
      [_faviconCache
          setObject:tab.favicon
             forKey:FaviconCacheKey(GURL(base::SysNSStringToUTF8(record.url)))];
    }
    [archived addObject:record];
    [_state.tabs removeObjectIdenticalTo:item];
    if (content::WebContents* contents = [self contentsForTab:tab]) {
      doomed.push_back(contents);
    }
  }
  for (content::WebContents* contents : doomed) {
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
  if (index < 0 || index >= (NSInteger)_archivedRecords.count) {
    return;
  }
  XNStoredArchivedTab* record = _archivedRecords[index];
  [_archivedRecords removeObjectAtIndex:index];
  [_state.archive removeObjectIdenticalTo:record];
  [_state changed];
  BOOL ntp = [record.url isEqualToString:XNNewTabURL];
  [self addNewTabWithURL:ntp ? nil : record.url];
}

#pragma mark Spaces

// Shows the space's last loaded tab; a space with no open page gets a New
// Tab page (saved rows load only when clicked).
- (void)spaceSlideCommittedToIndex:(NSInteger)index {
  NSArray<XNSpace*>* spaces = self.spaces;
  if (!_ownSpaceID || index < 0 || index >= (NSInteger)spaces.count) {
    return;
  }
  const NSInteger sid = spaces[index].identifier;
  if (sid != _ownSpaceID) {
    [[XNWindowHost hostOfModel:self] prewakeSpace:sid];
  }
}

- (void)spaceSlideNearlyLandedAtIndex:(NSInteger)index {
  NSArray<XNSpace*>* spaces = self.spaces;
  if (!_ownSpaceID || index < 0 || index >= (NSInteger)spaces.count) {
    return;
  }
  const NSInteger sid = spaces[index].identifier;
  if (sid != _ownSpaceID) {
    [[XNWindowHost hostOfModel:self] slideNearlyLandedAtSpace:sid];
  }
}

- (void)spaceSlideFromIndex:(NSInteger)from toIndex:(NSInteger)to progress:(CGFloat)progress {
  XNWindowHost* host = _ownSpaceID ? [XNWindowHost hostOfModel:self] : nil;
  if (!host) {
    return;
  }
  if (self.displayedSpaceID != _ownSpaceID) {
    // The slide has landed and this member displays the target until the
    // host shows it (-showSpace: ends the live slide), or it displays another
    // Space while that one's member is made: not a slide of its own page.
    return;
  }
  NSArray<XNSpace*>* spaces = self.spaces;
  const NSInteger count = (NSInteger)spaces.count;
  if (from < 0 || from >= count || to < 0 || to >= count || from == to || progress <= 0 ||
      spaces[from].identifier != _ownSpaceID) {
    [host slideFromSpace:_ownSpaceID toSpace:0 progress:0 side:0];
    return;
  }
  [host slideFromSpace:_ownSpaceID
               toSpace:spaces[to].identifier
              progress:MIN(1, progress)
                  side:to > from ? 1 : -1];
}

- (void)selectSpaceAtIndex:(NSInteger)index {
  NSArray<XNSpace*>* spaces = self.spaces;
  if (index < 0 || index >= (NSInteger)spaces.count ||
      index == self.currentSpaceIndex) {
    return;
  }
  XNSpace* space = spaces[index];
  if (_ownSpaceID) {
    // Another Space is another profile, so another Browser: this one displays
    // the Space at once (the sidebar's slide and colour blend), the host
    // shows its Browser as soon as it can. Back to the own Space: cancelled.
    XNWindowHost* group = [XNWindowHost hostOfModel:self];
    if (space.identifier == _ownSpaceID) {
      [self displaySpace:_ownSpaceID];
      if (group.shownSpaceID == _ownSpaceID) {
        [group showSpace:0];
      } else {
        [group showSpace:_ownSpaceID];
      }
      return;
    }
    [self displaySpace:space.identifier];
    [group showSpace:space.identifier];
    return;
  }
  _currentSpaceID = space.identifier;
  if (XNTab* target = [self loadedTabToShowInSpace:space]) {
    [self activateTab:target];  // Rebuilds through the observer.
  } else {
    // Nothing open there: show the empty state (no New Tab page); the strip's
    // active tab stays hidden behind it.
    _emptyState = YES;
    [self rebuildAndNotify];
    return;
  }
  [self incrementalUpdateAndNotify];
}

- (void)addSpaceNamed:(NSString*)name {
  [self addSpaceNamed:name emoji:@"✨"];
}

// A new Space in a new profile: the registry adds it (every window lists it
// at once), its window is created from the new profile, and this window
// switches to it (a New Tab page there).
- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji {
  [self addSpaceNamed:name emoji:emoji profile:nil];
}

// The same in an existing profile |profileID| (shared profiles: the new
// Space's Browser is another Browser of that Profile).
- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji profile:(NSString*)profileID {
  if (_privateWindow || !_ownSpaceID) {
    return;  // One space only.
  }
  XNStoredSpace* added = [XNSpaceRegistry.shared addSpaceNamed:name
                                                         emoji:emoji
                                                    profileDir:profileID];
  NSArray<XNSpace*>* spaces = self.spaces;
  for (NSUInteger i = 0; i < spaces.count; ++i) {
    if (spaces[i].identifier == added.identifier) {
      [self selectSpaceAtIndex:(NSInteger)i];
      break;
    }
  }
}

- (BOOL)canDeleteSpace:(XNSpace*)space {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  return !_privateWindow && _ownSpaceID && space && registry.spaces.count > 1 &&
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
  if (_privateWindow || !_ownSpaceID || !space || !registry) {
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
  if (_privateWindow || !_ownSpaceID || !space) {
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
                   forSpace:(XNSpace*)space {
  [self setBackgroundPoints:points
                  patternID:patternID
             patternOpacity:opacity
                       seed:space.backgroundSeed
                   forSpace:space];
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
  if (!tab) {
    return NO;
  }
  for (const auto& [contents, mapped] : _tabs) {
    if (mapped == tab) {
      return YES;
    }
  }
  return [_itemTabs.allValues containsObject:tab] ||
         [_favoriteTabs.allValues containsObject:tab];
}

// The other Space's member of this window's host listing |tab|, or nil.
- (XNChromiumBrowserModel*)memberOwningTab:(XNTab*)tab {
  XNWindowHost* group = _ownSpaceID ? [XNWindowHost hostOfModel:self] : nil;
  for (XNStoredSpace* stored in XNSpaceRegistry.shared.spaces) {
    XNChromiumBrowserModel* member = [group modelForSpace:stored.identifier];
    if (member && member != self && [member ownsTab:tab]) {
      return member;
    }
  }
  return nil;
}

- (void)selectTab:(XNTab*)tab {
  if (_ownSpaceID && ![self ownsTab:tab]) {
    // A tab of another Space (command bar "open tabs"): that Space.
    if (XNChromiumBrowserModel* member = [self memberOwningTab:tab]) {
      [member selectTab:tab];
      [self displaySpace:member.ownSpaceID];
      [[XNWindowHost hostOfModel:self] showSpace:member.ownSpaceID];
    }
    return;
  }
  if ([self displayingForeign]) {
    [self displaySpace:_ownSpaceID];
    [[XNWindowHost hostOfModel:self] showSpace:0];
  }
  [self showTab:tab];
}

- (void)selectTabAtIndex:(NSInteger)index {
  XN_FORWARD(selectTabAtIndex:index);
  XNSpace* space = [self ownSpace];
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  [self showTab:space.tabs[index]];
}

- (void)selectNextTab {
  XN_FORWARD(selectNextTab);
  XNSpace* space = [self ownSpace];
  NSInteger n = space.tabs.count;
  if (n < 2) {
    return;
  }
  [self selectTabAtIndex:(space.activeIndex + 1) % n];
}

- (void)selectPreviousTab {
  XN_FORWARD(selectPreviousTab);
  XNSpace* space = [self ownSpace];
  NSInteger n = space.tabs.count;
  if (n < 2) {
    return;
  }
  [self selectTabAtIndex:(space.activeIndex - 1 + n) % n];
}

- (XNTab*)addNewTabWithURL:(NSString*)url {
  XN_FORWARD_VALUE(addNewTabWithURL:url, nil);
  GURL gurl;
  if (url && ![url isEqualToString:XNNewTabURL]) {
    gurl = GURL(base::SysNSStringToUTF8(url));
  }
  return [self openURL:gurl inSpace:_currentSpaceID];
}

- (void)openNewTabWithInput:(NSString*)input {
  XN_FORWARD(openNewTabWithInput:input);
  GURL url = [self urlForInput:input];
  if (url.is_valid()) {
    [self openURL:url inSpace:_currentSpaceID];
  }
}

// Closing a pinned tab only closes its page: the item stays in the pinned
// section (unloaded, dimmed). If the closed tab was the shown one, the most
// recent loaded history tab of the space takes over; with none the empty
// state shows (no New Tab page, the window stays).
- (void)closeTabAtIndex:(NSInteger)index {
  XN_FORWARD(closeTabAtIndex:index);
  [self closeOwnTabAtIndex:index];
}

- (void)closeOwnTabAtIndex:(NSInteger)index {
  XNSpace* space = [self ownSpace];
  NSInteger n = space.tabs.count;
  if (index < 0 || index >= n || !_tabStrip) {
    return;
  }
  XNTab* tab = space.tabs[index];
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
    if (XNTab* next = [self loadedHistoryTabInSpace:space excluding:tab]) {
      [self activateTab:next];
    } else {
      [self enterEmptyStateClosing:contents];
      return;
    }
  }
  int stripIndex = _tabStrip->GetIndexOfWebContents(contents);
  if (stripIndex != TabStripModel::kNoTab) {
    _tabStrip->CloseWebContentsAt(stripIndex,
                                  TabCloseTypes::CLOSE_USER_GESTURE |
                                      TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
  }
}

- (NSUInteger)ownedItemCountExcluding:(XNStoredItem*)excluded {
  NSUInteger count = 0;
  for (XNStoredItem* item in _state.tabs) {
    count += item != excluded && item.owner == self;
  }
  return count;
}

- (void)closeOtherTabsExceptIndex:(NSInteger)index {
  XN_FORWARD(closeOtherTabsExceptIndex:index);
  XNSpace* space = [self ownSpace];
  if (index < 0 || index >= (NSInteger)space.tabs.count || !_tabStrip) {
    return;
  }
  XNTab* keep = space.tabs[index];
  [self showTab:keep];
  std::vector<content::WebContents*> doomed;
  for (XNTab* tab in [space.tabs copy]) {
    if (tab == keep || tab.pinned) {
      continue;
    }
    if (content::WebContents* contents = [self contentsForTab:tab]) {
      doomed.push_back(contents);
    } else if (XNStoredItem* item = [self itemForTab:tab]) {
      [_state.tabs removeObjectIdenticalTo:item];
      [_state setNeedsSave];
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
  [self incrementalUpdateAndNotify];
}

// The copy is a new unpinned tab right after its source (the start of the
// unpinned section for a pinned source). An unloaded source's copy opens
// its saved page.
- (void)duplicateTabAtIndex:(NSInteger)index {
  XN_FORWARD(duplicateTabAtIndex:index);
  XNSpace* space = [self ownSpace];
  if (index < 0 || index >= (NSInteger)space.tabs.count || !_browser) {
    return;
  }
  XNTab* source = space.tabs[index];
  XNStoredItem* sourceItem = [self itemForTab:source];
  content::WebContents* copy = nullptr;
  int stripIndex = [self stripIndexOfTab:source];
  if (stripIndex != TabStripModel::kNoTab) {
    if (!chrome::CanDuplicateTabAt(_browser, stripIndex)) {
      return;
    }
    _pendingSpaceID = space.identifier;
    copy = chrome::DuplicateTabAt(_browser, stripIndex);
    _pendingSpaceID = 0;
  } else if (sourceItem) {
    XNTab* opened = [self openURL:GURL(base::SysNSStringToUTF8(sourceItem.url))
                          inSpace:space.identifier];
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
      NSArray<XNStoredItem*>* section = [self itemsOfSpace:space.identifier
                                                    pinned:NO
                                                 excluding:copyItem];
      NSUInteger at = [section indexOfObjectIdenticalTo:sourceItem];
      k = at == NSNotFound ? (NSInteger)section.count : (NSInteger)at + 1;
    }
    [self placeItem:copyItem inSpace:space.identifier pinned:NO atIndex:k];
    [self rebuild];
  }
  auto it = _tabs.find(copy);
  if (it != _tabs.end()) {
    [self activateTab:it->second];
  }
  [self incrementalUpdateAndNotify];
}

- (void)moveTabAtIndex:(NSInteger)from toIndex:(NSInteger)to {
  XN_FORWARD(moveTabAtIndex:from toIndex:to);
  XNSpace* space = [self ownSpace];
  NSInteger n = space.tabs.count;
  if (from < 0 || from >= n) {
    return;
  }
  XNTab* tab = space.tabs[from];
  XNStoredItem* item = [self itemForTab:tab];
  if (!item) {
    return;
  }
  // Tabs never cross the pinned / unpinned boundary.
  NSInteger pinnedCount = space.pinnedCount;
  to = tab.pinned ? std::min(std::max(to, (NSInteger)0), pinnedCount - 1)
                  : std::min(std::max(to, pinnedCount), n - 1);
  if (from == to) {
    return;
  }
  [self placeItem:item
          inSpace:space.identifier
           pinned:tab.pinned
          atIndex:tab.pinned ? to : to - pinnedCount];
  [self incrementalUpdateAndNotify];
}

- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned {
  NSArray<XNSpace*>* spaces = self.spaces;
  if (!tab || spaceIndex < 0 || spaceIndex >= (NSInteger)spaces.count) {
    return;
  }
  if (_ownSpaceID && ![self ownsTab:tab]) {
    // A row of the Space this window displays while switching to it.
    [[self memberOwningTab:tab] moveTab:tab
                                toSpace:spaceIndex
                                  index:index
                                 pinned:pinned];
    return;
  }
  XNStoredItem* item = [self itemForTab:tab];
  if (!item) {
    return;
  }
  XNSpace* dst = spaces[spaceIndex];
  if (_ownSpaceID && dst.identifier != _ownSpaceID) {
    [self reopenTab:tab item:item inSpace:dst.identifier index:index pinned:pinned];
    return;
  }
  BOOL crossSpace = item.spaceID != dst.identifier;
  NSInteger pinnedCount =
      (NSInteger)[self itemsOfSpace:dst.identifier pinned:YES excluding:item].count;
  NSInteger k = pinned ? index : index - pinnedCount;
  [self placeItem:item inSpace:dst.identifier pinned:pinned atIndex:k];
  // A loaded tab is followed into its new space; an unloaded one just moves.
  if (crossSpace && [self contentsForTab:tab]) {
    _currentSpaceID = dst.identifier;
    [self activateTab:tab];
  }
  [self incrementalUpdateAndNotify];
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
  XNSpace* own = [self ownSpace];
  const NSUInteger at = [own.tabs indexOfObjectIdenticalTo:tab];
  [_state.tabs removeObjectIdenticalTo:item];
  [_state setNeedsSave];
  if (loaded && at != NSNotFound) {
    // As a close (the next tab of the Space, else the empty state); the item
    // is gone already, so a pinned tab is not kept as an unloaded row.
    [self closeOwnTabAtIndex:(NSInteger)at];
  }
  if (loaded) {
    [self displaySpace:spaceID];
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
  const NSInteger pinnedCount =
      (NSInteger)[self itemsOfSpace:_currentSpaceID pinned:YES excluding:nil].count;
  [self placeItem:copy
          inSpace:_currentSpaceID
           pinned:pinned
          atIndex:pinned ? index : index - pinnedCount];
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
  // Each window must show its own Space (the target's sidebar is the drop
  // target): a tab never moves across profiles.
  if ([self displayingForeign] || [other displayingForeign]) {
    return NO;
  }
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
            space:(NSInteger)spaceIndex
            index:(NSInteger)index
           pinned:(BOOL)pinned {
  if (![self canMoveTab:tab toModel:target]) {
    return nil;
  }
  XNChromiumBrowserModel* other = (XNChromiumBrowserModel*)target;
  NSArray<XNSpace*>* otherSpaces = other.spaces;
  if (spaceIndex < 0 || spaceIndex >= (NSInteger)otherSpaces.count) {
    return nil;
  }
  XNStoredItem* item = [self itemForTab:tab];
  const NSInteger dstID = otherSpaces[spaceIndex].identifier;
  if ([other spaceWithID:dstID] == nil) {
    return nil;  // Another Space (profile) than the target window's own.
  }
  content::WebContents* contents = [self contentsForTab:tab];
  if (contents && contents == _tabStrip->GetActiveWebContents()) {
    // Keep this window on the tab's space, as closing the tab would.
    XNSpace* space = [self spaceWithID:item.spaceID];
    NSUInteger at = [space.tabs indexOfObjectIdenticalTo:tab];
    if (at != NSNotFound) {
      if (XNTab* next = [self loadedNeighbourOf:(NSInteger)at inSpace:space]) {
        [self activateTab:next];
      } else if (space.tabs.count > 1 ||
                 (_tabStrip->count() == 1 && [self ownedItemCountExcluding:item] > 0)) {
        [self openURL:GURL() inSpace:space.identifier];
      }
    }
    // Those rebuilt the model; the page must still be ours.
    if (!_tabStrip || [self contentsForTab:tab] != contents ||
        [self itemForTab:tab] != item || item.owner != self) {
      return nil;
    }
  }
  const NSInteger pinnedCount =
      (NSInteger)[other itemsOfSpace:dstID pinned:YES excluding:item].count;
  // Sets the new owner: from here this window's rebuilds no longer list it.
  [other placeItem:item
           inSpace:dstID
            pinned:pinned
           atIndex:pinned ? index : index - pinnedCount];
  if (contents) {
    int from = _tabStrip->GetIndexOfWebContents(contents);
    if (from != TabStripModel::kNoTab) {
      std::unique_ptr<tabs::TabModel> detached = _tabStrip->DetachTabAtForInsertion(from);
      other->_currentSpaceID = dstID;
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

- (void)togglePinAtIndex:(NSInteger)index {
  XN_FORWARD(togglePinAtIndex:index);
  XNSpace* space = [self ownSpace];
  if (index < 0 || index >= (NSInteger)space.tabs.count) {
    return;
  }
  XNTab* tab = space.tabs[index];
  XNStoredItem* item = [self itemForTab:tab];
  if (!item) {
    return;
  }
  BOOL pin = !tab.pinned;
  // Pinning appends to the pinned section; unpinning starts the unpinned one.
  NSInteger count =
      (NSInteger)[self itemsOfSpace:space.identifier pinned:pin excluding:item].count;
  [self placeItem:item inSpace:space.identifier pinned:pin atIndex:pin ? count : 0];
  [self incrementalUpdateAndNotify];
}

#pragma mark Navigation

- (void)navigateActiveTabTo:(NSString*)input {
  XN_FORWARD(navigateActiveTabTo:input);
  GURL url = [self urlForInput:input];
  if (!url.is_valid() || !_browser) {
    return;
  }
  if (![self ownActiveTab]) {
    [self openURL:url inSpace:_currentSpaceID];
    return;
  }
  NavigateParams params(_browser, url, ui::PAGE_TRANSITION_TYPED);
  params.disposition = WindowOpenDisposition::CURRENT_TAB;
  Navigate(&params);
}

- (void)goBack {
  XN_FORWARD(goBack);
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_BACK);
  }
}

- (void)goForward {
  XN_FORWARD(goForward);
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_FORWARD);
  }
}

- (void)reload {
  XN_FORWARD(reload);
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_RELOAD);
  }
}

- (void)stopLoading {
  XN_FORWARD(stopLoading);
  if (_browser) {
    chrome::ExecuteCommand(_browser, IDC_STOP);
  }
}

- (void)toggleBookmarkOnActiveTab {
  XN_FORWARD(toggleBookmarkOnActiveTab);
  XNTab* tab = [self ownActiveTab];
  if (!tab || tab.isNewTabPage || !_services || !_tabStrip) {
    return;
  }
  // BookmarkModel observation refreshes the star.
  _services->ToggleBookmark(_tabStrip->GetActiveWebContents());
}

#pragma mark Media controls

// |tab|'s page: this model's, or (one window for every Space) the member
// model's that owns it.
- (content::WebContents*)mediaContentsForTab:(XNTab*)tab {
  content::WebContents* contents = [self contentsForTab:tab];
  if (!contents && _ownSpaceID) {
    XNChromiumBrowserModel* member = [self memberOwningTab:tab];
    if (member && member != self) {
      contents = [member contentsForTab:tab];
    }
  }
  return contents;
}

- (void)toggleMuteForTab:(XNTab*)tab {
  // The mute change comes back through -tabMediaChanged:.
  xenon::ToggleTabMute([self mediaContentsForTab:tab]);
}

- (void)togglePlayPauseForTab:(XNTab*)tab {
  xenon::ToggleTabPlayPause([self mediaContentsForTab:tab]);
}

- (void)togglePinOnActiveTab {
  XN_FORWARD(togglePinOnActiveTab);
  XNTab* tab = [self ownActiveTab];
  NSUInteger index = [[self ownSpace].tabs indexOfObjectIdenticalTo:tab];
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
  XN_FORWARD_VALUE(showPageInfoAnchoredToView:anchor, NO);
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
  // The sidebar settings are browser-wide (local state), so a change made in
  // any Space, window or the settings pages reaches every model.
  if (PrefService* local = [self localState]) {
    _localObserver.Init(local);
    for (const char* path :
         {xenon::xprefs::kSidebarVisible, xenon::xprefs::kSidebarPeek}) {
      _localObserver.Add(path, changed);
    }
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
    _hasArchiveOverride = NO;
    [self archiveInactiveTabs];
  } else if (path == ::prefs::kBrowserColorScheme) {
    XNApplyAppearanceFromHost(
        AppearanceForScheme(prefs->GetInteger(::prefs::kBrowserColorScheme)));
  }
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNBrowserModelSettingsDidChangeNotification
                    object:self];
}

- (BOOL)sidebarVisibleSetting {
  PrefService* local = [self localState];
  return !local || local->GetBoolean(xenon::xprefs::kSidebarVisible);
}

- (void)setSidebarVisibleSetting:(BOOL)visible {
  if (PrefService* local = [self localState]) {
    local->SetBoolean(xenon::xprefs::kSidebarVisible, visible);
  }
}

- (BOOL)sidebarPeekEnabled {
  PrefService* local = [self localState];
  return !local || local->GetBoolean(xenon::xprefs::kSidebarPeek);
}

- (void)setSidebarPeekEnabled:(BOOL)enabled {
  if (PrefService* local = [self localState]) {
    local->SetBoolean(xenon::xprefs::kSidebarPeek, enabled);
  }
}

- (BOOL)showLoadingBar {
  PrefService* prefs = [self prefs];
  return !prefs || prefs->GetBoolean(::prefs::kHeliumShowProgressBar);
}

- (void)openSettingsPage:(NSString*)subpage {
  if (!_browser) {
    return;
  }
  if (subpage.length) {
    chrome::ShowSettingsSubPage(_browser, base::SysNSStringToUTF8(subpage));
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

- (NSString*)keyEquivalentForBrowserCommand:(XNBrowserCommand)command
                                  modifiers:(NSEventModifierFlags*)modifiers {
  NSMenuItem* item = FindMainMenuItem(NSApp.mainMenu, CommandFor(command));
  if (!item) {
    return nil;
  }
  *modifiers = item.keyEquivalentModifierMask;
  return item.keyEquivalent;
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
