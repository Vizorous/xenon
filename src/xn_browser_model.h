// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The Xenon browser model. Views only talk to |XNBrowserModelProtocol|; it
// has two implementations:
//  - XNBrowserModel (below): in-memory mock used by the standalone app and the
//    UI tests (fake pages, fake loading, fake history).
//  - XNChromiumBrowserModel (chromium/xn_chromium_browser_model.h): wraps a
//    Browser's TabStripModel; only built in the Chromium GN target.
// XNTab / XNSpace / XNHistoryEntry are plain data shared by both.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"

NS_ASSUME_NONNULL_BEGIN

@protocol XNAutocompleteSession;

extern NSString* const XNNewTabURL;
// Posted on any model change. object = the model.
extern NSNotificationName const XNBrowserModelDidChangeNotification;

// Posted (often, no full reload) when a tab's |loadProgress| changed.
// object = the model; userInfo[@"tab"] = the XNTab.
extern NSNotificationName const XNBrowserModelLoadProgressDidChangeNotification;
// Only the content (title, icon, loading, ...) of some tabs changed; the
// sidebar's structure did not. userInfo[@"tabs"]: the XNTab objects. The
// window refreshes just those rows. Anything else posts DidChange.
extern NSNotificationName const XNBrowserModelTabsDidChangeNotification;

// Posted when the extension actions change (installed / removed / pinned /
// icon updated). object = the model.
extern NSNotificationName const XNBrowserModelExtensionsDidChangeNotification;
// Posted (coalesced) when downloads are added, progress or finish.
// object = the model.
extern NSNotificationName const XNBrowserModelDownloadsDidChangeNotification;
// Posted when a Xenon setting changed (the sidebar / peek / loading-bar
// settings below, or the colour mode): windows apply them live. With Chromium
// it is the xenon.* prefs observer.
extern NSNotificationName const XNBrowserModelSettingsDidChangeNotification;

// Most favorite tiles a model holds (the row wraps every 4).
extern const NSInteger kXNMaxFavorites;  // 12

// Archive interval choices (seconds); 0 means never.
extern const NSTimeInterval XNArchiveIntervalDefault;  // 12 hours.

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
// Chromium model: the id of the tab's saved item (Xenon State). Nil in the
// mock.
@property(nonatomic, copy, nullable) NSString* itemID;
// Chromium model: a saved tab / favorite with no page yet (after a restart):
// the row shows its saved title and favicon; selecting it opens the page.
// Views draw it like any other row.
@property(nonatomic) BOOL unloaded;
// An archived tab: the space it was archived from (nil when unknown).
@property(nonatomic, weak, nullable) XNSpace* archivedFromSpace;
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
// Stable id (Chromium model: the id tabs are tagged with). 0 in the mock.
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
@property(nonatomic, readonly) NSMutableArray<XNTab*>* tabs;
// This space's favorite tiles (each space owns its own list, up to
// kXNMaxFavorites) and the favorite it is showing (nil = its active tab).
@property(nonatomic, readonly) NSMutableArray<XNTab*>* favorites;
@property(nonatomic, strong, nullable) XNTab* selectedFavorite;
// Number of leading tabs that are pinned.
@property(nonatomic, readonly) NSInteger pinnedCount;
@property(nonatomic) NSInteger activeIndex;  // -1 when empty.
// Tabs of this space that were shown before the current one, most recent
// first (per space). Closing the shown tab goes back through it (skipping
// tabs that are closed or unloaded); nothing left = the empty state.
@property(nonatomic, readonly) NSMutableArray<XNTab*>* tabHistory;
// Whether the pinned section under the space header is collapsed.
@property(nonatomic) BOOL pinnedCollapsed;
// The browser profile that backs this space (cookies, storage, logins,
// history, passwords, extensions). Several spaces may share one profile
// (and so its cookie jar); spaces of different profiles never do. Chromium:
// the profile directory's name; the mock: a stand-in id. Nil in private
// windows.
@property(nonatomic, copy, nullable) NSString* profileIdentifier;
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
// logins, history, passwords and extensions) and the Spaces it backs (one or
// more: Spaces of one profile share its cookies, each keeps its own tabs).
@interface XNProfileInfo : NSObject
// Stable id: Chromium's profile directory name ("Default", "Profile 3"); the
// mock's stand-in id. Never changes (rename changes |name| only).
@property(nonatomic, copy) NSString* identifier;
// Display name (the profile list, Pathfinder). Defaults to its first Space's
// name until renamed.
@property(nonatomic, copy) NSString* name;
// Optional avatar emoji (nil: its first Space's emoji is shown).
@property(nonatomic, copy, nullable) NSString* emoji;
// The Spaces this profile backs, in Space order.
@property(nonatomic, copy) NSArray<NSString*>* spaceNames;
@property(nonatomic, readonly) NSInteger spaceCount;
// "1 Space" / "N Spaces".
@property(nonatomic, readonly) NSString* spaceCountText;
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

// Everything the Xenon views need from a browser. Changes are announced with
// XNBrowserModelDidChangeNotification (object = the model).
@protocol XNBrowserModelProtocol <NSObject>


@property(nonatomic, readonly) NSArray<XNSpace*>* spaces;
// Favorite tiles at the top of the sidebar: the CURRENT space's own list
// (each space has its own, up to kXNMaxFavorites; switching spaces swaps it).
@property(nonatomic, readonly) NSArray<XNTab*>* favorites;
@property(nonatomic, readonly) NSInteger currentSpaceIndex;
@property(nonatomic, readonly) XNSpace* currentSpace;
// The selected favorite when one is showing, else the current space's
// active tab.
@property(nonatomic, readonly, nullable) XNTab* activeTab;
// The favorite the CURRENT space is showing (Arc semantics), or nil. Cleared
// by selecting a space tab or opening a new tab. Per space: switching spaces
// shows the other space's own selection (its favorite, else its active tab).
@property(nonatomic, readonly, nullable) XNTab* selectedFavorite;
// Shows |favorite|'s page. Touches no space's tab list.
- (void)selectFavorite:(XNTab*)favorite;
// Unloads the selected favorite (resets it to its home URL, history cleared),
// deselects it and returns to the space's active tab. The tile stays.
- (void)closeSelectedFavorite;
// Whether |tab| (a space tab, not the New Tab page) can become a favorite
// (fewer than kXNMaxFavorites).
- (BOOL)canAddTabToFavorites:(XNTab*)tab;
// Turns the space tab |tab| into a favorite at |index| of |favorites| (-1 or
// out of range = the end): it leaves its space's list and keeps its page
// (Chromium: the same WebContents). An active tab becomes the selected
// favorite. NO when it cannot be added.
- (BOOL)addTabToFavorites:(XNTab*)tab atIndex:(NSInteger)index;
// Removes the tile. An open favorite page stays open as a normal tab of the
// current space.
- (void)removeFavorite:(XNTab*)favorite;
- (void)moveFavoriteAtIndex:(NSInteger)from toIndex:(NSInteger)to;
// "Open in New Tab": the favorite's current page in a new tab of the current
// space, selected. Returns that tab.
- (nullable XNTab*)openFavoriteInNewTab:(XNTab*)favorite;

// Unpinned tabs that sat inactive for longer than |archiveInterval| are
// closed by a timer and kept here, most recent first (capped at 50).
@property(nonatomic, readonly) NSArray<XNTab*>* archivedTabs;
// Seconds of inactivity before an unpinned tab is archived; 0 = never.
// Persisted in NSUserDefaults (default 12 hours). The `--archive-after=<s>`
// launch argument overrides it until the setter is used.
@property(nonatomic) NSTimeInterval archiveInterval;
// Closes (archives) every stale unpinned, non-active tab in every space.
// Run by a timer; exposed for testing.
- (void)archiveInactiveTabs;
// Reopens an archived tab in the current space and selects it.
- (void)restoreArchivedTabAtIndex:(NSInteger)index;

// Visited pages, newest first, one entry per URL (max 200).
@property(nonatomic, readonly) NSArray<XNHistoryEntry*>* history;
// Makes |tab| the shown tab, switching space (or selecting the favorite) as
// needed. No-op for a tab that is no longer open.
- (void)selectTab:(XNTab*)tab;

- (void)selectSpaceAtIndex:(NSInteger)index;
// Collapses / expands |space|'s pinned section (persisted by Chromium).
- (void)setPinnedCollapsed:(BOOL)collapsed forSpace:(XNSpace*)space;
- (void)addSpaceNamed:(NSString*)name;
- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji;
// Renames |space| (blank names are ignored).
- (void)renameSpace:(XNSpace*)space to:(NSString*)name;
// YES when |space| can be deleted: a normal window with more than one space.
- (BOOL)canDeleteSpace:(XNSpace*)space;
// Deletes |space| for good: its tabs (pinned included), the archived tabs it
// came from and its favorites go; when it was its profile's last Space the
// profile goes too, with all its data (cookies, logins, history; Chromium:
// the profile directory is deleted), else the profile's other Spaces keep it. If
// it was the current space, the previous one (else the next) becomes current.
// No-op when -canDeleteSpace: is NO. The UI confirms first.
- (void)deleteSpace:(XNSpace*)space;
// Reordering Spaces (switcher drag, Space menu "Move Space Left / Right",
// Settings > Appearance). YES when |space| can move |delta| places (-1 left /
// up, +1 right / down) without leaving the list; always NO in a private window.
- (BOOL)canMoveSpace:(XNSpace*)space by:(NSInteger)delta;
// Moves |space| to |index| (clamped); the current Space stays current. The
// order persists (Chromium: xenon.spaces) and "Go to Space n" follows it.
- (void)moveSpace:(XNSpace*)space toIndex:(NSInteger)index;
// Sets name (blank ignored) and emoji (blank ignored); persisted by Chromium.
- (void)customizeSpace:(XNSpace*)space
                  name:(NSString*)name
                 emoji:(NSString*)emoji;
// Sets |space|'s background: up to 3 colours (extra ignored), a pattern id
// (unknown ids become "none") and the pattern strength (clamped to 0...1).
// Persisted by Chromium; posts XNBrowserModelDidChangeNotification.
- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                   forSpace:(XNSpace*)space;
// Same with the pattern seed (the call above keeps the Space's seed).
- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                       seed:(uint32_t)seed
                   forSpace:(XNSpace*)space;
// Sets |space|'s Liquid Glass strength and panel backdrop blur (each clamped
// to 0...1). Persisted by Chromium; posts XNBrowserModelDidChangeNotification.
- (void)setGlassLevel:(CGFloat)glassLevel
            panelBlur:(CGFloat)panelBlur
             forSpace:(XNSpace*)space;
- (void)selectTabAtIndex:(NSInteger)index;
- (void)selectNextTab;
- (void)selectPreviousTab;
// Opens a tab in the current space (New Tab page when |url| is nil) and
// selects it. Returns the new tab (nil if it could not be opened).
- (nullable XNTab*)addNewTabWithURL:(nullable NSString*)url;
// Command bar Enter in new-tab mode: a new foreground tab navigated to
// |input| (URL or search terms) in one step.
- (void)openNewTabWithInput:(NSString*)input;
- (void)closeTabAtIndex:(NSInteger)index;
- (void)closeOtherTabsExceptIndex:(NSInteger)index;
- (void)duplicateTabAtIndex:(NSInteger)index;
- (void)moveTabAtIndex:(NSInteger)from toIndex:(NSInteger)to;
// Moves |tab| (from whichever space holds it) into space |spaceIndex| at
// |index| of that space's tab array counted without |tab|, pinned or
// unpinned; |index| is clamped to that section. Within one space the active
// tab stays active (same tab object). Across spaces the tab is REOPENED: the
// other space may be another profile, so a live page never moves; the destination gets
// a new tab with the same URL, title and favicon (no back / forward history,
// a fresh page in that profile) and |tab| goes from the source, which picks a
// neighbour if it was its active tab. The new tab becomes the destination's
// active tab (the destination becomes the current space). Used by sidebar
// drag-to-reorder and "Move to Space".
- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned;
// Pins / unpins and moves the tab to the end of the pinned section / the
// start of the unpinned section.
- (void)togglePinAtIndex:(NSInteger)index;

// Navigation on the active tab. |input| may be a URL or search terms.
- (void)navigateActiveTabTo:(NSString*)input;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stopLoading;
- (void)toggleBookmarkOnActiveTab;
- (void)togglePinOnActiveTab;

// Page info (site security, certificate, permissions, cookies) for the
// active tab, anchored at |anchor|. NO when the model has no real page info
// (mock): the view shows its own summary instead.
- (BOOL)showPageInfoAnchoredToView:(NSView*)anchor;

// Extension actions: pinned first (in pin order), then the rest by name.
@property(nonatomic, readonly) NSArray<XNExtensionAction*>* extensionActions;
// Runs |action| on the active tab; its popup (if any) anchors at |anchor|.
// NO when nothing real ran (mock): the view shows a stand-in popover.
- (BOOL)runExtensionAction:(XNExtensionAction*)action anchorView:(NSView*)anchor;
- (void)setExtensionAction:(XNExtensionAction*)action pinned:(BOOL)pinned;
// "Manage Extensions": opens chrome://extensions in a new tab.
- (void)openExtensionsPage;

@optional
// A slide to the Space at |index| has just started (committed); the model
// may prepare it (Chromium wakes the incoming Space's page).
- (void)spaceSlideCommittedToIndex:(NSInteger)index;
// The committed slide to |index| is nearly in place: the model may show it.
- (void)spaceSlideNearlyLandedAtIndex:(NSInteger)index;
// Every frame of a Space slide (trackpad swipe, its spring, a click or key
// slide): how far (0 to 1) the sidebar has moved from the Space at |from|
// towards the one at |to| (|to| == |from| or 0: at rest / cancelled).
// Chromium moves the Spaces' pages with it.
- (void)spaceSlideFromIndex:(NSInteger)from toIndex:(NSInteger)to progress:(CGFloat)progress;

#pragma mark Settings
// Xenon's settings. With Chromium they are the xenon.* profile prefs, edited
// in chrome://settings and observed live (XNBrowserModelSettingsDid
// ChangeNotification); archiveInterval above is xenon.archive_after_seconds.
// Whether the sidebar is docked: written by the sidebar toggle.
@property(nonatomic) BOOL sidebarVisibleSetting;
// Whether a hidden sidebar slides in when the pointer hits the left edge.
@property(nonatomic) BOOL sidebarPeekEnabled;
// Whether the strip shows its page-load progress line (Helium's "Show
// progress bar" setting).
@property(nonatomic, readonly) BOOL showLoadingBar;
// Opens the settings page (Chromium: chrome://settings/|subpage|; the Xenon
// card is on "appearance"; nil = the settings home).
- (void)openSettingsPage:(nullable NSString*)subpage;
// The folder Xenon's data lives in (Chromium: the user data dir), for the
// Settings window's "Open data folder"; nil / not implemented: the app's
// Application Support folder.
- (nullable NSURL*)dataFolderURL;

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
// Every profile, in the order of their first Space. Empty in private windows.
@property(nonatomic, readonly) NSArray<XNProfileInfo*>* profiles;
// A new profile named |name| (blank: "Profile") with an optional emoji, and
// its first Space (same name and emoji): the New Space flow, so the window
// switches to it. Returns it (nil: refused, e.g. a private window).
- (nullable XNProfileInfo*)addProfileNamed:(NSString*)name emoji:(nullable NSString*)emoji;
// Never the last profile, never in a private window.
- (BOOL)canRemoveProfile:(NSString*)profileID;
// Removes the profile's Spaces (the Delete Space flow: their tabs go) and
// the profile with all its data. Returns the model Settings should edit from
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
// Shared profiles (several Spaces per profile).
// A new Space in profile |profileID| (shares its cookies, logins, history and
// extensions; its own tabs), or in a new profile when nil (as
// -addSpaceNamed:emoji:). The window switches to it.
- (void)addSpaceNamed:(NSString*)name
                emoji:(NSString*)emoji
              profile:(nullable NSString*)profileID;
// Whether |space| can become the first Space of a new profile: its profile
// has another Space (a profile never loses its last Space this way).
- (BOOL)canMoveSpaceToNewProfile:(XNSpace*)space;
// A new profile named |name| with |space| (existing) as its first Space:
// its tabs, pinned tabs, favorites and archived tabs move with it, its
// cookies, logins and history stay with its old profile. Nil |space| = the
// -addProfileNamed:emoji: flow. |completion| gets the new profile (nil:
// refused / failed); Chromium answers once the Space has moved.
- (void)addProfileNamed:(NSString*)name
                  emoji:(nullable NSString*)emoji
            movingSpace:(nullable XNSpace*)space
             completion:(nullable void (^)(XNProfileInfo* _Nullable profile))completion;
// The index (in -spaces) of |profileID|'s most recently shown Space: where
// anything that names only a profile goes (Pathfinder routes, Settings
// pages). -1 when the profile backs no Space.
- (NSInteger)mostRecentSpaceIndexForProfile:(NSString*)profileID;

#pragma mark Browser menu commands
// The toolbar's "more" menu (XNCreateBrowserAppMenu).
- (BOOL)isBrowserCommandEnabled:(XNBrowserCommand)command;
- (void)executeBrowserCommand:(XNBrowserCommand)command;
// The key equivalent of |command| (Chromium: its Mac menu's accelerator), or
// nil.
- (nullable NSString*)keyEquivalentForBrowserCommand:(XNBrowserCommand)command
                                           modifiers:(NSEventModifierFlags*)modifiers;
// Zoom of the active page in percent.
@property(nonatomic, readonly) NSInteger activeZoomPercent;

// Archives |tab| now (as the inactivity timer would). Not for pinned tabs.
- (void)archiveTab:(XNTab*)tab;
// Real autocomplete for the command bar (Chromium's omnibox engine). A new
// session per command bar; the mock does not implement it (the bar then
// computes its own suggestions).
- (id<XNAutocompleteSession>)makeAutocompleteSession;
// Favicon of the page at |url| (history, typed URL, favorites), looked up in
// Chromium's favicon database. Returns the cached image right away, or nil;
// when nil, |completion| (main thread, may be skipped when nothing is found)
// delivers it later. Not implemented by the mock.
- (nullable NSImage*)faviconForPageURL:(NSString*)url
                            completion:(nullable void (^)(NSImage* image))completion;
// A private window (Chromium: incognito or guest profile). It has exactly
// one space (named "Private" / "Guest"), no favorites, and nothing it does
// is persisted. The UI drops space switching and favorites and uses the
// private look (dark, violet-tinted glass). Not implemented = NO.
@property(nonatomic, readonly, getter=isPrivateWindow) BOOL privateWindow;

#pragma mark Media controls
// The row's mute button: mutes / unmutes all of |tab|'s audio (Chromium:
// SetTabAudioMuted, reason "audio indicator", as the tab strip's speaker).
// Not implemented: the views show no media buttons.
- (void)toggleMuteForTab:(XNTab*)tab;
// The row's pause / play button: Playing -> suspends |tab|'s media session
// (Chromium: MediaSession::Suspend(kUI)) and the tab shows "play"
// (PausedByUser); PausedByUser -> resumes it.
- (void)togglePlayPauseForTab:(XNTab*)tab;

#pragma mark Moving tabs between windows
// Whether |tab| (a space tab of this window, loaded or not) can move to
// |target|'s window: another normal window of the same profile. Never for a
// private (incognito / guest) window, across profiles, or for a favorite.
// Not implemented = NO.
- (BOOL)canMoveTab:(XNTab*)tab toModel:(id<XNBrowserModelProtocol>)target;
// Moves |tab| into |target|'s window (sidebar drag onto another window):
// space |spaceIndex| of |target| at |index| of that space's tabs, pinned or
// not (clamped to the section, as -moveTab:toSpace:index:pinned:). Its page
// goes along (Chromium: the same WebContents and item) and becomes
// |target|'s active tab; this window keeps a tab of the space showing, as
// when it is closed. Returns the tab's object in |target|; nil = refused,
// nothing changed.
- (nullable XNTab*)moveTab:(XNTab*)tab
                   toModel:(id<XNBrowserModelProtocol>)target
                     space:(NSInteger)spaceIndex
                     index:(NSInteger)index
                    pinned:(BOOL)pinned;
@required

// Recent downloads, newest first.
@property(nonatomic, readonly) NSArray<XNDownloadItem*>* downloads;
- (void)openDownload:(XNDownloadItem*)item;
- (void)showDownloadInFinder:(XNDownloadItem*)item;
- (void)cancelDownload:(XNDownloadItem*)item;
// "Show all downloads": opens chrome://downloads in a new tab.
- (void)openDownloadsPage;

@end

// In-memory mock implementation (standalone app and UI tests).
@interface XNBrowserModel : NSObject <XNBrowserModelProtocol>
// Browser-wide settings: |other| (another Space's / window's model) shares
// this model's sidebar visible / peek values from now on; a change on either
// reaches both at once (Chromium: both read Local State).
- (void)shareSidebarSettingsWith:(XNBrowserModel*)other;
// Stand-in per-profile cookie jars: every space has its own (keyed by its
// |profileIdentifier|), as in Chromium. Deleting a space erases its jar.
- (NSDictionary<NSString*, NSString*>*)cookiesForSpace:(XNSpace*)space;
- (void)setCookie:(NSString*)name value:(NSString*)value inSpace:(XNSpace*)space;
// Populated with the sample data shown in the Figma file.
+ (instancetype)sampleModel;
// One "Work" space with a single New Tab page, same pinned tiles.
+ (instancetype)emptyModel;
// A private window's model: one "Private" space, no favorites.
+ (instancetype)privateModel;
@property(nonatomic, readonly, getter=isPrivateWindow) BOOL privateWindow;
// Tests: the commands run and the settings page opened since creation.
@property(nonatomic, readonly) NSArray<NSNumber*>* executedBrowserCommands;
@property(nonatomic, readonly, nullable) NSString* lastOpenedSettingsPage;
@property(nonatomic) NSInteger activeZoomPercent;
// Standalone: shows the native settings window (nothing else to open).
@property(nonatomic, copy, nullable) void (^onOpenSettings)(NSString* _Nullable subpage);
// Tests: the mock's default-browser state and how many times Make Default ran.
@property(nonatomic) XNDefaultBrowserState mockDefaultBrowserState;
@property(nonatomic, readonly) NSInteger makeDefaultBrowserCount;
@property(nonatomic) BOOL mockStartupBehaviorManaged;
// Tests / standalone: sets |tab|'s media state as a page would (posts the
// tab change). Pausing through -togglePlayPauseForTab: silences the tab
// (|audible| NO) and resuming restores it, as real audio would.
- (void)setMediaForTab:(XNTab*)tab
               audible:(BOOL)audible
                 muted:(BOOL)muted
              playback:(XNMediaPlaybackState)playback;
// Tests: how many times the media buttons ran their model actions.
@property(nonatomic, readonly) NSInteger toggleMuteCount;
@property(nonatomic, readonly) NSInteger togglePlayPauseCount;
// Tests: the profile -openSettingsPage:forProfile: last opened a page in.
@property(nonatomic, readonly, nullable) NSString* lastOpenedSettingsProfile;
// Tests: loading these profiles fails (the pane's inline error).
@property(nonatomic, copy, nullable) NSSet<NSString*>* failingProfileIDs;
// Tests: profile settings load asynchronously (next run-loop turn), as an
// unloaded Chromium profile does.
@property(nonatomic) BOOL asyncProfileLoading;
@end

// YES when |model| is a private (incognito / guest) window's model.
BOOL XNIsPrivateModel(id<XNBrowserModelProtocol> _Nullable model);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_BROWSER_MODEL_H_
