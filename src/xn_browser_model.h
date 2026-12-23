// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The Xenon browser model. Views send commands to |XNBrowserModelProtocol|
// (one Space's engine) and draw its |store|; it has two implementations:
//  - XNChromiumBrowserModel (chromium/xn_chromium_browser_model.h): wraps a
//    Browser's TabStripModel; only built in the Chromium GN target.
//  - XNMockEngine (standalone/xn_mock_engine.h): the standalone app's and UI
//    tests' stand-in (fake pages, fake loading, fake history).
// XNTab / XNSpace / XNHistoryEntry are plain data shared by both.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_engine.h"

NS_ASSUME_NONNULL_BEGIN

@protocol XNAutocompleteSession;

extern NSString* const XNNewTabURL;
// Posted when a Xenon setting changed (the loading-bar setting below, or the
// colour mode): windows apply them live. With Chromium it is the xenon.* prefs
// observer.
extern NSNotificationName const XNBrowserModelSettingsDidChangeNotification;

// Browser-wide Helium settings (Settings > Privacy). One value for the whole
// browser, not per profile: with Chromium, Xenon keeps it in local state and
// writes it to every loaded profile's prefs (and to each profile loaded
// later), and a change made in one profile's chrome://settings is carried to
// the others. The key is the Helium pref name. Boolean settings hold an
// NSNumber (BOOL); the services instance an NSString (empty: Helium's own);
// crash reporting an NSNumber (XNCrashReportingMode). The automatic browser
// update toggle (helium.services.browser_updates) is deliberately not here:
// it will become a Xenon General setting.
typedef NSString* XNBrowserSettingKey NS_TYPED_ENUM;
extern XNBrowserSettingKey const XNBrowserSettingHeliumServices;     // helium.services.enabled
extern XNBrowserSettingKey const XNBrowserSettingExtensionProxy;     // helium.services.ext_proxy
extern XNBrowserSettingKey const XNBrowserSettingBangs;              // helium.services.bangs
extern XNBrowserSettingKey const XNBrowserSettingFilterLists;        // helium.services.ublock_assets
extern XNBrowserSettingKey const XNBrowserSettingServicesInstance;   // helium.services.origin_override
extern XNBrowserSettingKey const XNBrowserSettingGlobalPrivacyControl;  // helium.global_privacy_control
extern XNBrowserSettingKey const XNBrowserSettingFingerprintNoise;   // helium.noise.enabled
extern XNBrowserSettingKey const XNBrowserSettingHistorySuggestions;   // helium.omnibox.autocomplete.history_enabled
extern XNBrowserSettingKey const XNBrowserSettingBookmarkSuggestions;  // helium.omnibox.autocomplete.bookmark_enabled
extern XNBrowserSettingKey const XNBrowserSettingCrashReporting;     // helium.crash_reporting.mode (local state)
// Every key above, in Settings order.
NSArray<XNBrowserSettingKey>* XNBrowserSettingKeys(void);
// Helium's crash reporting modes.
typedef NS_ENUM(NSInteger, XNCrashReportingMode) {
  XNCrashReportingModeOff = -1,
  XNCrashReportingModeAsk = 0,
  XNCrashReportingModeAutomatic = 1,
};
// Posted (object nil) when a browser-wide setting changed, from Xenon's
// Settings or from any profile's chrome://settings.
extern NSNotificationName const XNBrowserSettingsDidChangeNotification;

extern const NSUInteger kXNMaxArchivedTabs;
// Most favorite tiles a model holds (the row wraps every 4).
extern const NSInteger kXNMaxFavorites;  // 12

// Archive interval choices (seconds); 0 means never.
extern const NSTimeInterval XNArchiveIntervalDefault;  // 12 hours.
// The "Archive tabs after" choices (seconds, 0 = never) and their titles.
NSArray<NSNumber*>* XNArchiveIntervalChoices(void);
NSArray<NSString*>* XNArchiveIntervalTitles(void);

// Connection security of a tab, shown by the omnibox's leading icon.
typedef NS_ENUM(NSInteger, XNSecurityState) {
  XNSecurityStateNone,       // New Tab page: no indicator (magnifier).
  XNSecurityStateSecure,     // Valid HTTPS: lock.
  XNSecurityStateNeutral,    // file:, data:, chrome:// ...: info.
  XNSecurityStateWarning,    // Plain HTTP / mixed content: "Not secure".
  XNSecurityStateDangerous,  // Bad certificate, malware: red warning.
};

// An installed extension with a toolbar action.
@interface XNExtensionAction : NSObject
@property(nonatomic, copy) NSString* identifier;
@property(nonatomic, copy) NSString* name;
// The real action icon (Chromium); the mock draws |color| as a swatch.
@property(nonatomic, strong, nullable) NSImage* icon;
@property(nonatomic, strong, nullable) NSColor* color;
// The action's badge (extension action API: text + colours, per active tab).
// |icon| never has it baked in; Xenon draws the badge itself. Nil / empty
// text = no badge.
@property(nonatomic, copy, nullable) NSString* badgeText;
@property(nonatomic, strong, nullable) NSColor* badgeTextColor;
@property(nonatomic, strong, nullable) NSColor* badgeBackgroundColor;
// Pinned actions get a toolbar button (at most kXNMaxToolbarExtensions).
@property(nonatomic) BOOL pinned;
// The action is disabled on the active tab (greyed out, as in Chromium).
@property(nonatomic) BOOL disabled;
@end

typedef NS_ENUM(NSInteger, XNDownloadState) {
  XNDownloadStateInProgress,
  XNDownloadStateComplete,
  XNDownloadStateCancelled,
  XNDownloadStateInterrupted,
};

// One download, as listed by the toolbar's downloads popover.
@interface XNDownloadItem : NSObject
@property(nonatomic, copy) NSString* identifier;  // Chromium: the GUID.
@property(nonatomic, copy) NSString* fileName;
@property(nonatomic) int64_t receivedBytes;
@property(nonatomic) int64_t totalBytes;  // <= 0: unknown.
@property(nonatomic) XNDownloadState state;
@property(nonatomic) BOOL paused;
// Seconds left while in progress; < 0 when unknown.
@property(nonatomic) NSTimeInterval timeRemaining;
// 0...1, or < 0 when the size is unknown.
@property(nonatomic, readonly) double fraction;
@end

@class XNSpace;

// Media playing in a tab, as its row's play / pause button shows it.
typedef NS_ENUM(NSInteger, XNMediaPlaybackState) {
  // No controllable media playing: no play / pause button.
  XNMediaPlaybackStateNone = 0,
  // Media is playing (Chromium: the tab's media session is playing): a pause
  // button.
  XNMediaPlaybackStatePlaying,
  // Paused through the tab's pause button: a play button, until the media
  // plays again (from the button or the page) or the tab navigates.
  XNMediaPlaybackStatePausedByUser,
};

// A folder in a Space's pinned section (nested: |parentID|). Tabs point at it
// with XNTab.folderID. The model keeps one object per folder id, so views can
// diff by identity.
@interface XNFolder : NSObject
@property(nonatomic) BOOL inFavorites;  // Stored with the profile, outside the pinned tree.
@property(nonatomic, copy) NSString* identifier;  // uuid.
@property(nonatomic, copy) NSString* name;
@property(nonatomic, copy, nullable) NSString* parentID;  // Nil = top level.
// Whether the folder shows its contents (YES = closed). Persisted.
@property(nonatomic) BOOL collapsed;
@end

@interface XNTab : NSObject
+ (instancetype)tabWithTitle:(NSString*)title
                         url:(NSString*)url
                faviconColor:(NSColor*)color;
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, strong) NSColor* faviconColor;
@property(nonatomic) BOOL loading;
// Real load progress 0...1 while |loading| (Chromium:
// WebContents::GetLoadProgress; mock: the fake load).
@property(nonatomic) double loadProgress;
// Real bookmark state (Chromium: BookmarkModel::IsBookmarked).
@property(nonatomic) BOOL bookmarked;
// Defaults from the URL scheme (setting |url| resets it); the Chromium model
// sets the real value from the page's security level afterwards.
@property(nonatomic) XNSecurityState securityState;
// The real favicon (Chromium model). When nil, views draw |faviconColor|.
@property(nonatomic, strong, nullable) NSImage* favicon;
// Back / forward availability. The mock derives them from its stacks; the
// Chromium model sets them from the NavigationController.
@property(nonatomic) BOOL canGoBack;
@property(nonatomic) BOOL canGoForward;
// Pinned tabs live in the sidebar's pinned section. The model keeps them
// sorted to the front of their space's |tabs| array.
@property(nonatomic) BOOL pinned;
// The folder a pinned tab sits in (XNFolder.identifier); nil = loose pinned
// tab or not pinned. Unpinning clears it.
@property(nonatomic, copy, nullable) NSString* folderID;
// Last time the tab became or stopped being the active tab (or its creation
// time). Drives auto-archiving of inactive unpinned tabs.
@property(nonatomic, strong) NSDate* lastActiveDate;
// Mock-only navigation stacks (the Chromium model leaves them empty).
@property(nonatomic, readonly) NSMutableArray<NSString*>* backStack;
@property(nonatomic, readonly) NSMutableArray<NSString*>* forwardStack;
@property(nonatomic, readonly) BOOL isNewTabPage;
// Favorite tabs live only as tiles at the top of the sidebar; each space owns
// its own list. They are never in a space's tab list, never pinned or archived.
@property(nonatomic) BOOL isFavorite;
// A favorite's original page; closing the favorite resets it to this.
@property(nonatomic, copy, nullable) NSString* homeURL;
@property(nonatomic, copy, nullable) NSString* homeTitle;
// Stable saved item ID in Chromium, local ID in the mock.
@property(nonatomic, copy, nullable) NSString* itemID;
// Chromium model: a saved tab / favorite with no page yet (after a restart):
// the row shows its saved title and favicon; selecting it opens the page.
// Views draw it like any other row.
@property(nonatomic) BOOL unloaded;
// Media controls. |audible|: the tab played sound recently (Chromium: the
// tab alert state AUDIO_PLAYING or AUDIO_MUTING, i.e. RecentlyAudibleHelper),
// muted or not: the row shows a mute button. |muted|: the tab's audio is
// muted (WebContents::IsAudioMuted). |mediaPlaybackState|: the play / pause
// button. All NO / None on unloaded rows.
@property(nonatomic) BOOL audible;
@property(nonatomic) BOOL muted;
@property(nonatomic) XNMediaPlaybackState mediaPlaybackState;
// YES when the row shows the mute button (|audible|) / the play-pause
// button (|mediaPlaybackState| is not None).
@property(nonatomic, readonly) BOOL showsMuteControl;
@property(nonatomic, readonly) BOOL showsPlaybackControl;
@end

@interface XNSpace : NSObject
// Stable id (Chromium: the registry's; the mock numbers its Spaces).
@property(nonatomic) NSInteger identifier;
@property(nonatomic, copy) NSString* name;
// Single emoji shown in the sidebar space switcher and header.
@property(nonatomic, copy) NSString* emoji;
// Window background: 0 (none), 1 (flat), 2 (diagonal gradient) or 3 (mesh
// blend) sRGB colours, an XNSpacePattern id ("none" default) and the pattern
// strength 0...1 (default 0.75). Set through -setBackgroundPoints:... so views refresh.
@property(nonatomic, copy) NSArray<NSColor*>* backgroundPoints;
@property(nonatomic, copy) NSString* patternID;
@property(nonatomic) CGFloat patternOpacity;
// The pattern's seed (persisted as `bg_seed`): the generated picture
// (xn_space_generator.h). 0 = saved before seeds existed: the old tiled look
// until Shuffle or another style assigns one. 1...0x7fffffff otherwise.
@property(nonatomic) uint32_t backgroundSeed;
// 0...1: Liquid Glass strength on the sidebar / strip, Clear (0) to Regular
// (1), default 0.75. Set through -setGlassLevel:panelBlur:forSpace:.
@property(nonatomic) CGFloat glassLevel;
// 0...1: backdrop blur under the sidebar / strip glass (blurs the page and
// the background behind them), default 0.75. Set with |glassLevel|.
@property(nonatomic) CGFloat panelBlur;
// The owner's text colour choice for this Space (default Auto). Set through
// -setTextStyle:forSpace:.
@property(nonatomic) XNSpaceTextStyle textStyle;
@property(nonatomic, readonly) NSMutableArray<XNTab*>* tabs;
// This space's favorite tiles (each space owns its own list, up to
// kXNMaxFavorites) and the favorite it is showing (nil = its active tab).
@property(nonatomic, readonly) NSMutableArray<XNTab*>* favorites;
@property(nonatomic, strong, nullable) XNTab* selectedFavorite;
// Number of leading tabs that are pinned.
@property(nonatomic, readonly) NSInteger pinnedCount;
// The pinned section's folders (all depths), in sibling order.
@property(nonatomic, readonly) NSMutableArray<XNFolder*>* folders;
@property(nonatomic) NSInteger activeIndex;  // -1 when empty.
// Whether the pinned section under the space header is collapsed.
@property(nonatomic) BOOL pinnedCollapsed;
// The browser profile that backs this space (cookies, storage, logins,
// history, passwords, extensions); one per space. Chromium: the profile
// directory's name; the mock: a stand-in id. Nil in private windows.
@property(nonatomic, copy, nullable) NSString* profileIdentifier;
@end

// Folder tree helpers over |folders| and the tabs' |folderID|. A folder whose
// parent is missing counts as top level; a tab whose folder is missing as a
// loose pinned tab.
@interface XNSpace (Folders)
- (nullable XNFolder*)folderWithID:(nullable NSString*)identifier;
- (nullable XNFolder*)parentOfFolder:(XNFolder*)folder;
- (NSArray<XNFolder*>*)childFoldersOf:(nullable XNFolder*)parent;
// Pinned tabs directly in |folder| (nil = loose pinned tabs), in tab order.
- (NSArray<XNTab*>*)pinnedTabsInFolder:(nullable XNFolder*)folder;
// 0 for a top-level folder.
- (NSInteger)depthOfFolder:(XNFolder*)folder;
// YES when |folder| is |ancestor| or inside it.
- (BOOL)folder:(XNFolder*)folder isWithin:(XNFolder*)ancestor;
// Tabs inside |folder|, nested folders included.
- (NSArray<XNTab*>*)allTabsInFolder:(XNFolder*)folder;
- (NSUInteger)folderCountInFolder:(XNFolder*)folder;  // Nested, recursive.
// The pinned section as rows, top to bottom: each folder (top level first),
// then its contents when it is open (child folders, then tabs); loose pinned
// tabs last. Elements are XNFolder or XNTab.
- (NSArray*)pinnedRowItems;
// Append depths in row order. Folder menus include descendants of closed folders.
- (NSArray*)pinnedItemsWithDepths:(nullable NSMutableArray<NSNumber*>*)depths
                      foldersOnly:(BOOL)foldersOnly;
@end

// Starter palette (the Customize sheet's swatches). Index 0 (and any
// out-of-range index) is "none" (nil).
NSInteger XNSpaceColorCount(void);
NSColor* _Nullable XNSpaceColorForIndex(NSInteger index);
NSString* XNSpaceColorNameForIndex(NSInteger index);
// Sanitisers for background values: sRGB colours (max 3), a known pattern id
// ("none" otherwise), strength clamped to 0...1.
NSArray<NSColor*>* XNCleanBackgroundPoints(NSArray<NSColor*>* points);
NSString* XNCleanPatternID(NSString* _Nullable patternID);
CGFloat XNCleanPatternOpacity(CGFloat opacity);
// 0...0x7fffffff (anything else 0, the legacy look).
uint32_t XNCleanBackgroundSeed(long long seed);
// A Space's look as stored (the keys of the Chromium registry / profile
// state: "bg_points" ["#RRGGBB"...], "bg_pattern", "bg_pattern_opacity",
// "bg_seed", "glass_level", "panel_blur"), for the standalone store and
// tests. Applying a dictionary without "bg_seed" sets seed 0 (migration: the
// old tiled look stays).
NSDictionary<NSString*, id>* XNSpaceLookDictionary(XNSpace* space);
void XNApplySpaceLookDictionary(XNSpace* space, NSDictionary<NSString*, id>* dict);
CGFloat XNCleanGlassLevel(CGFloat level);     // Clamped to 0...1.
CGFloat XNCleanPanelBlur(CGFloat blur);       // Clamped to 0...1.

// A visited page, recorded on navigation.
@interface XNHistoryEntry : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, strong) NSDate* date;
@property(nonatomic, strong) NSColor* faviconColor;
@end

#pragma mark Profiles

// A browser profile (Chromium: a profile directory with its own cookies,
// logins, history, passwords and extensions), backing one Space.
@interface XNProfileInfo : NSObject
// Stable id: Chromium's profile directory name ("Default", "Profile 3"); the
// mock's stand-in id. Never changes (rename changes |name| only).
@property(nonatomic, copy) NSString* identifier;
// Display name (the profile list, Pathfinder). Defaults to its Space's name
// until renamed.
@property(nonatomic, copy) NSString* name;
// Avatar emoji (its Space's unless set).
@property(nonatomic, copy, nullable) NSString* emoji;
@end

// A search engine a profile can make its default.
@interface XNSearchEngineInfo : NSObject
// Chromium: the engine's keyword. Unique within one profile.
@property(nonatomic, copy) NSString* identifier;
@property(nonatomic, copy) NSString* name;
+ (instancetype)engineWithIdentifier:(NSString*)identifier name:(NSString*)name;
@end

// The per-profile settings of one profile (the Profiles pane's right column).
// Everything else in Settings is browser-wide (local state).
@interface XNProfileSettings : NSObject <NSCopying>
@property(nonatomic, copy) NSString* profileID;
@property(nonatomic, copy) NSArray<XNSearchEngineInfo*>* searchEngines;
// The default engine's identifier (nil: none / unknown).
@property(nonatomic, copy, nullable) NSString* defaultSearchEngineID;
// The default engine is set by policy or an extension: read only.
@property(nonatomic) BOOL searchEngineManaged;
// Chromium: `search.suggest_enabled`.
@property(nonatomic) BOOL searchSuggestEnabled;
// Chromium: `xenon.archive_after_seconds` (0 = never).
@property(nonatomic) NSTimeInterval archiveInterval;
// Chromium: `download.default_directory` (a folder path).
@property(nonatomic, copy, nullable) NSString* downloadDirectory;
@end

// What -setProfileSetting:value:forProfile:completion: changes, and the type
// of its value.
typedef NS_ENUM(NSInteger, XNProfileSettingKey) {
  XNProfileSettingDefaultSearchEngine,  // NSString: an XNSearchEngineInfo id.
  XNProfileSettingSearchSuggest,        // NSNumber (BOOL).
  XNProfileSettingArchiveInterval,      // NSNumber (seconds, 0 = never).
  XNProfileSettingDownloadDirectory,    // NSString: a folder path.
};

// Whether this app is the system's default web browser.
typedef NS_ENUM(NSInteger, XNDefaultBrowserState) {
  XNDefaultBrowserStateUnknown = 0,  // Not checked yet, or the check failed.
  XNDefaultBrowserStateNotDefault,
  XNDefaultBrowserStateDefault,
};

// What the browser opens when it starts (Settings > General > On startup).
typedef NS_ENUM(NSInteger, XNStartupBehavior) {
  XNStartupBehaviorNewTab = 0,
  XNStartupBehaviorContinue,  // Restore the last session.
  XNStartupBehaviorOther,     // Specific pages (set in Chromium Settings); read-only.
};

// |settings| is nil exactly when |error| (user-visible text) is set.
typedef void (^XNProfileSettingsCompletion)(XNProfileSettings* _Nullable settings,
                                            NSString* _Nullable error);

// The chrome://settings sub-pages the Profiles pane's "Your Data and
// Settings" rows (and "Search Settings…") open in a profile's Space.
extern NSString* const XNProfilePagePrivacy;            // "privacy"
extern NSString* const XNProfilePagePasswords;          // "passwords"
extern NSString* const XNProfilePagePayments;           // "payments"
extern NSString* const XNProfilePageNotifications;      // "content/notifications"
extern NSString* const XNProfilePageClearBrowsingData;  // "clearBrowserData"
extern NSString* const XNProfilePageSearchEngines;      // "searchEngines"

// YES when |input| reads as an address (has a scheme, or a dot and no space).
BOOL XNInputLooksLikeURL(NSString* input);
// The URL |input| navigates to (search URL for plain text); nil if blank.
NSString* _Nullable XNURLForInput(NSString* input);
// Stand-in favicon colour for |url|, stable per host.
NSColor* XNFaviconColorForURL(NSString* url);

// A Space's engine plus what is not Space state (settings, profiles,
// browser menu, autocomplete). Space state is read from |store|.
@protocol XNBrowserModelProtocol <XNSpaceEngine>

// The Spaces of the window this engine shows in; the views switch between
// them. Chromium: the window host's list (an engine alone lists its own
// Space); the mock: its window's.
@property(nonatomic, readonly) id<XNSpaceList> spaceList;

// Seconds of inactivity before an unpinned tab is archived; 0 = never.
// Persisted in NSUserDefaults (default 12 hours). The `--archive-after=<s>`
// launch argument overrides it until the setter is used.
@property(nonatomic) NSTimeInterval archiveInterval;

// Visited pages, newest first, one entry per URL (max 200).
@property(nonatomic, readonly) NSArray<XNHistoryEntry*>* history;

// The engine of the Space at |index| of |spaceList| (this one for its own
// Space); nil while that Space has no engine yet. The shell reads a
// neighbour's store through it to blend its top bar and empty state with a
// slide.
- (nullable id<XNBrowserModelProtocol>)modelForSpaceAtIndex:(NSInteger)index;

#pragma mark Settings
// Xenon's settings. With Chromium they are the xenon.* profile prefs, edited
// in chrome://settings and observed live (XNBrowserModelSettingsDid
// ChangeNotification); archiveInterval above is xenon.archive_after_seconds.
// The sidebar's docked / peek choices are window state (xn_shell_state.h).
// Whether the strip shows its page-load progress line (Helium's "Show
// progress bar" setting).
@property(nonatomic, readonly) BOOL showLoadingBar;
// Opens the settings page (Chromium: chrome://settings/|subpage|; the Xenon
// card is on "appearance"; nil = the settings home).
- (void)openSettingsPage:(nullable NSString*)subpage;
// The folder Xenon's data lives in (Chromium: the user data dir), for the
// Settings window's "Open data folder"; nil: the app's Application Support
// folder.
- (nullable NSURL*)dataFolderURL;

#pragma mark Browser-wide Helium settings (Settings > Privacy)
// The browser-wide value of |key| (see XNBrowserSettingKey); nil: unknown key.
- (nullable id)browserSettingValue:(XNBrowserSettingKey)key;
// Sets it for the whole browser (every profile, now and later). Turning
// Helium services on also records the services consent in every profile.
- (void)setBrowserSetting:(XNBrowserSettingKey)key value:(id)value;
// Set by a policy: the control is off.
- (BOOL)isBrowserSettingManaged:(XNBrowserSettingKey)key;

#pragma mark Default browser and startup (Settings > General)
// Checks whether this app is the default browser (Chromium:
// shell_integration::DefaultBrowserWorker, off the main thread); |completion|
// runs on the main thread, maybe at once.
- (void)checkDefaultBrowser:(void (^)(XNDefaultBrowserState state))completion;
// Asks the system to make this app the default browser (macOS may show its own
// confirmation), then reports the state as it is afterwards.
- (void)makeDefaultBrowser:(void (^)(XNDefaultBrowserState state))completion;
// On startup: new tab or the last session. Setting XNStartupBehaviorOther is
// ignored. Chromium: `session.restore_on_startup`, written to every loaded
// profile (the one started with is not known in advance).
@property(nonatomic) XNStartupBehavior startupBehavior;
// The startup setting is set by a policy (the control is off).
@property(nonatomic, readonly) BOOL startupBehaviorManaged;

#pragma mark Profiles (Settings > Profiles)
// Every profile, in Space order. Empty in private windows.
@property(nonatomic, readonly) NSArray<XNProfileInfo*>* profiles;
// A new profile named |name| (blank: "Profile") with an optional emoji, and
// its first Space (same name and emoji): the New Space flow, so the window
// switches to it. Returns it (nil: refused, e.g. a private window).
- (nullable XNProfileInfo*)addProfileNamed:(NSString*)name emoji:(nullable NSString*)emoji;
// Never the last profile, never in a private window.
- (BOOL)canRemoveProfile:(NSString*)profileID;
// Removes the profile's Space (the Delete Space flow: its tabs go) and the
// profile with all its data. Returns the model Settings should edit from
// now on: this one, or (Chromium, when this model's own Space went) another
// Space's model of the same window; nil when none is left.
- (nullable id<XNBrowserModelProtocol>)removeProfile:(NSString*)profileID;
// Display name only; the directory never changes. Blank names are ignored.
- (void)renameProfile:(NSString*)profileID to:(NSString*)name;
// Reads |profileID|'s own settings, loading the profile first when it is not
// loaded (Chromium). |completion| runs on the main thread, maybe at once.
- (void)loadSettingsForProfile:(NSString*)profileID
                    completion:(XNProfileSettingsCompletion)completion;
// Writes one setting to |profileID|'s own prefs (never the key window's
// profile unless it is that one), loading it first when needed, then
// reports its settings as they are now (or an error).
- (void)setProfileSetting:(XNProfileSettingKey)key
                    value:(id)value
               forProfile:(NSString*)profileID
               completion:(nullable XNProfileSettingsCompletion)completion;
// Opens chrome://settings/|subpage| in a tab of |profileID|'s Space and
// switches the window to that Space.
- (void)openSettingsPage:(NSString*)subpage forProfile:(NSString*)profileID;
#pragma mark Browser menu commands
// The toolbar's "more" menu (XNCreateBrowserAppMenu).
- (BOOL)isBrowserCommandEnabled:(XNBrowserCommand)command;
- (void)executeBrowserCommand:(XNBrowserCommand)command;
// Current host menu accelerators keyed by XNBrowserCommand. Read once
// when building the toolbar menu so host shortcut changes are reflected.
- (NSDictionary<NSNumber*, NSMenuItem*>*)browserMenuItems;
// Zoom of the active page in percent.
@property(nonatomic, readonly) NSInteger activeZoomPercent;

// Real autocomplete for the command bar (Chromium's omnibox engine). A new
// session per command bar; nil (the mock): the bar computes its own
// suggestions.
- (nullable id<XNAutocompleteSession>)makeAutocompleteSession;
// Favicon of the page at |url| (history, typed URL, favorites), looked up in
// Chromium's favicon database. Returns the cached image right away, or nil;
// when nil, |completion| (main thread, may be skipped when nothing is found)
// delivers it later. The mock has none.
- (nullable NSImage*)faviconForPageURL:(NSString*)url
                            completion:(nullable void (^)(NSImage* image))completion;
// The welcome's picked apps: fetch each page's own icon (apple-touch-icon or
// <link rel=icon>, else /favicon.ico) through this profile's network stack and
// store it in its favicon database under the page URL, so the new favorites
// show real icons in the first window. Only these URLs are fetched; no
// favicon servers. Failures are silent. |completion| (main thread, may be
// nil) gets how many icons were stored. The mock records the URLs and stores
// nothing.
- (void)prefetchFaviconsForPageURLs:(NSArray<NSString*>*)urls
                         completion:(nullable void (^)(NSInteger stored))completion;
// A private window (Chromium: incognito or guest profile). It has exactly
// one space (named "Private" / "Guest"), no favorites, and nothing it does
// is persisted. The UI drops space switching and favorites and uses the
// private look (dark, violet-tinted glass).
@property(nonatomic, readonly, getter=isPrivateWindow) BOOL privateWindow;
@end

// Shared engine for Chromium and in-memory pages. Keep live state separate
// from the last snapshot published to the UI (store).
@interface XNTabEngine : NSObject <XNTabCommands> {
 @protected
  XNSpaceStore* _store;
  XNSpace* _space;
  BOOL _privateWindow;
  NSMutableArray<XNTab*>* _archivedTabs;
  NSNumber* _archiveOverride;
  NSTimer* _archiveTimer;
  XNPermissionPrompt* _permissionPrompt;
  XNTab* _trackedActive;
}
@property(nonatomic, readonly) XNSpace* space;
@property(nonatomic, readonly, getter=isPrivateWindow) BOOL privateWindow;
@property(nonatomic, readonly) NSArray<XNHistoryEntry*>* history;
- (void)emit:(XNSpaceEventKind)kind tabs:(NSArray<XNTab*>*)tabs;
- (nullable NSDate*)trackActiveTab:(nullable XNTab*)tab;
- (nullable XNTab*)rowAfterClosingFavorite;
- (nullable XNProfileInfo*)addProfileNamed:(NSString*)name emoji:(nullable NSString*)emoji;
@end

// The providers own the page and decide when a change has been accepted.
@interface XNTabEngine (PageProvider)
@property(nonatomic, readonly, nullable) XNTab* activeTab;
@property(nonatomic, readonly) NSArray<XNExtensionAction*>* extensionActions;
@property(nonatomic, readonly) NSArray<XNDownloadItem*>* downloads;
- (void)placeLocalTab:(XNTab*)tab pinned:(BOOL)pinned atIndex:(NSInteger)index;
// Folder persistence: |_space.folders| changed (the provider saves it and
// announces the change), and a pinned tab's folder membership.
- (void)foldersChanged;
// Insert the whole group at an index in the remaining pins, then notify once.
- (void)pinTabs:(NSArray<XNTab*>*)tabs folderID:(nullable NSString*)folderID atIndex:(NSInteger)index;
- (NSMutableArray*)favoriteRecords;
- (nullable id)convertTabToFavorite:(XNTab*)tab;
- (void)favoritesChanged;
- (void)showTab:(XNTab*)tab;
- (void)closeRow:(XNTab*)tab;
- (void)closeRows:(NSArray<XNTab*>*)tabs keeping:(XNTab*)keep;
- (void)duplicateRow:(XNTab*)tab atIndex:(NSInteger)index;
- (NSTimeInterval)archiveInterval;
- (void)archiveTabs:(NSArray<XNTab*>*)tabs;
- (nullable XNProfileInfo*)createSpace:(NSString*)name
                                 emoji:(nullable NSString*)emoji
                           withProfile:(BOOL)profile;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_
