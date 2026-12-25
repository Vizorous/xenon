// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// XNBrowserModelProtocol backed by a real Chromium browser window: a
// TabStripModelObserver keeps XNTab objects in sync with the WebContents of
// the Browser's TabStripModel, and commands map onto TabStripModel,
// Navigate() and chrome::ExecuteCommand().
//
// Xenon concepts Chromium has no notion of live in Xenon's own per-profile
// state (XNProfileState, see xn_profile_state.h): spaces, favorites, pinned
// and unpinned tabs are items there, and the sidebar is built from the items
// this window owns, not from the tab strip. A row is "loaded" when a
// WebContents of the strip shows its item (WebContentsUserData: item id);
// saved rows stay unloaded (no WebContents) until selected, then open their
// saved URL in a new tab. A loaded tab keeps its item's URL / title / favicon
// current. Chromium pinned tabs and session restore are not used (bookmarks
// only back the toolbar star).
// The (hidden) strip is kept in sidebar order. A favorite's open page is a
// real WebContents in the strip, kept out of every space. The toolbar's page
// info, security state, extensions, downloads and bookmark star come from
// xenon::ChromiumServices.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_BROWSER_MODEL_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_BROWSER_MODEL_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

#include "ui/base/page_transition_types.h"

class BrowserWindowInterface;
class GURL;

namespace content {
class WebContents;
}

namespace views {
class View;
}
namespace xenon {
class ChromiumServices;
}

@class XNStoredSpace;
class Profile;

// Waits (~5 s) for |profile|'s search engines, then sets the default for an
// imported profile: the source's engine |source| (a Chromium keyword), else the
// Welcome's pick |fallback| ("duckduckgo"). |done| gets whether |source| was
// set, and the name of the fallback when that was set instead.
// xn_chromium_profiles.mm.
void XNSetImportedSearchEngine(Profile* _Nonnull profile,
                               NSString* _Nullable source,
                               NSString* _Nullable fallback,
                               void (^_Nonnull done)(BOOL kept, NSString* _Nullable used));

// The Chromium command (IDC_*) behind a toolbar menu command.
int XNChromiumCommandForBrowserCommand(XNBrowserCommand command);
// Copies a stored Space's look (registry or private state) onto |space|.
void XNApplyStoredSpaceLook(XNStoredSpace* stored, XNSpace* space);

@interface XNChromiumBrowserModel : XNTabEngine <XNBrowserModelProtocol, XNSpaceList>
// Claim newly imported lazy rows and remove the untouched startup tab.
- (void)adoptRestoredTabs;
// A previously hidden member may have acquired unowned rows since loading.
- (void)adoptPendingTabs;
// This window's unpinned tabs (a blank New Tab page does not count), loaded
// or not: what closing the window removes.
@property(nonatomic, readonly) NSUInteger unpinnedTabCount;
// The user is closing the window: its unpinned tabs are removed for good when
// it goes. Pinned tabs and favorites only close.
@property(nonatomic) BOOL removesUnpinnedTabsOnClose;
// |browserView| hosts the anchor view of Chromium bubbles (page info,
// extension popups).
- (instancetype)initWithBrowser:(BrowserWindowInterface*)browser
                    browserView:(views::View*)browserView;
// Page info, extensions, downloads, bookmarks (nullptr after -shutdown).
@property(nonatomic, readonly) xenon::ChromiumServices* services;
- (instancetype)init NS_UNAVAILABLE;

// The engine's live state: what its events report to |store|. Commands and
// the window host read it; views read the store.
@property(nonatomic, readonly) NSArray<XNTab*>* favorites;
@property(nonatomic, readonly, nullable) XNTab* selectedFavorite;
@property(nonatomic, readonly) NSArray<XNTab*>* archivedTabs;

// Command bar autocomplete (xn_chromium_autocomplete.h).
@property(nonatomic, readonly, nullable) content::WebContents* activeContents;
// The open tab whose WebContents satisfies |predicate|, or nil.
- (nullable XNTab*)tabWhereContents:(BOOL (^)(content::WebContents* contents))predicate;
// Navigates the active tab (or a new foreground tab of the current space) to
// |url| with |transition|.
- (void)openAutocompleteURL:(const GURL&)url
                 transition:(ui::PageTransition)transition
                     newTab:(BOOL)newTab;
// Brings this browser window forward (switch to a tab of another window).
- (void)activateWindow;
// Self-test: while set, -executeBrowserCommand: records the Chromium command
// ids instead of running them.
- (void)setLogsBrowserCommandsOnly:(BOOL)logOnly;
@property(nonatomic, readonly) NSArray<NSNumber*>* loggedChromiumCommands;
// Self-test hooks: the favicon cache (bounded, keyed by host) and the model
// rebuild counters.
- (void)testStoreFavicon:(NSImage*)image forPageURL:(NSString*)url;
- (nullable NSImage*)testCachedFaviconForPageURL:(NSString*)url;
// Compares the incrementally maintained model with a full rebuild; returns
// nil when equal, else a description of the first difference.
- (nullable NSString*)testIncrementalMatchesFullRebuild;
@property(nonatomic, readonly) NSUInteger fullRebuildCount;
@property(nonatomic, readonly) NSUInteger incrementalUpdateCount;
// Coalesced page updates that skipped structure and strip synchronization.
@property(nonatomic, readonly) NSUInteger pageUpdateCount;
@property(nonatomic, readonly) NSUInteger tabsRefreshedCount;
// Stops observing the tab strip; every command becomes a no-op. Called when
// the browser window goes away.
- (void)shutdown;

#pragma mark Spaces are profiles (xn_window_host.h, xn_space_registry.h)
// The registry id of the Space this engine is (its profile's one Space); 0
// in private windows (no registry, one fixed space).
@property(nonatomic, readonly) NSInteger spaceID;
// The state is read and the window is there: it can be shown.
@property(nonatomic, readonly) BOOL readyForSpaces;
@property(nonatomic, readonly) BrowserWindowInterface* browser;
// The window host lists this engine's Space with the others (nil: alone).
@property(nonatomic, weak, nullable) id<XNSpaceList> hostList;
// Shows the empty state (no page); its only tab, if any, stays hidden
// behind it.
// Chromium's theme colour of this Space's profile follows the Space's main
// colour (its first background colour). Called when the Space is shown and
// when its look changes; a no-op when it already matches.
- (void)applyThemeColor;
- (void)showEmptyState;
// Opens |url| in a new foreground tab of this Space.
- (content::WebContents*)openURLInSpace:(const GURL&)url;
// The page's permission request (nil: none), kept in the store until the
// shell shows this Space (xn_space_store.h). Hiding passes the request
// that goes, so a newer one stays.
- (void)showPermissionPrompt:(XNPermissionPrompt*)prompt;
- (void)hidePermissionPrompt:(XNPermissionPrompt*)prompt;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_BROWSER_MODEL_H_
