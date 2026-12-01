// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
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

class PrefService;
class Profile;

// Copies the old NSUserDefaults archive interval into the xenon.* prefs, once
// per profile (xenon.defaults_migrated). Self-test hook.
void XNMigrateDefaultsToPrefs(PrefService* prefs);
// Copies the first Space's old per-profile sidebar show / peek prefs to local
// state once (while local state has none). |attaching| is the profile of the
// window being created. Safe to call repeatedly.
void XNMigrateSidebarSettings(Profile* attaching);
// The Chromium command (IDC_*) behind a toolbar menu command.
int XNChromiumCommandForBrowserCommand(XNBrowserCommand command);

@interface XNChromiumBrowserModel : NSObject <XNBrowserModelProtocol>
// |browserView| hosts the anchor view of Chromium bubbles (page info,
// extension popups).
- (instancetype)initWithBrowser:(BrowserWindowInterface*)browser
                    browserView:(views::View*)browserView;
// Page info, extensions, downloads, bookmarks (nullptr after -shutdown).
@property(nonatomic, readonly) xenon::ChromiumServices* services;
- (instancetype)init NS_UNAVAILABLE;

// The engine's live state: what its events report to |store|. Commands and
// the window host read it; views read the store.
@property(nonatomic, readonly) NSArray<XNSpace*>* spaces;
@property(nonatomic, readonly) NSInteger currentSpaceIndex;
@property(nonatomic, readonly) XNSpace* currentSpace;
@property(nonatomic, readonly) NSArray<XNTab*>* favorites;
@property(nonatomic, readonly, nullable) XNTab* activeTab;
@property(nonatomic, readonly, nullable) XNTab* selectedFavorite;
@property(nonatomic, readonly) NSArray<XNTab*>* archivedTabs;
@property(nonatomic, readonly) NSArray<XNExtensionAction*>* extensionActions;
@property(nonatomic, readonly) NSArray<XNDownloadItem*>* downloads;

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
// Archives |tab| (loaded or not) now, as the inactivity timer would
// (self-test).
- (void)archiveTab:(XNTab*)tab;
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
@property(nonatomic, readonly) NSUInteger tabsRefreshedCount;
// Stops observing the tab strip; every command becomes a no-op. Called when
// the browser window goes away.
- (void)shutdown;

#pragma mark Spaces are profiles (xn_window_host.h, xn_space_registry.h)
// The registry id of the Space this window's profile backs; 0 in private
// windows (no registry, one fixed space).
@property(nonatomic, readonly) NSInteger ownSpaceID;
// The Space the sidebar shows: the own one, or another Space while the
// host switches to that Space.
@property(nonatomic, readonly) NSInteger displayedSpaceID;
// The state is read and the window is there: it can be shown.
@property(nonatomic, readonly) BOOL readyForSpaces;
@property(nonatomic, readonly) BrowserWindowInterface* browser;
// This window's own Space object (its live rows).
- (XNSpace*)ownSpace;
// Shows Space |spaceID|'s rows (another member's) in this window until the
// host shows that Space; the own id goes back to the own Space.
- (void)displaySpace:(NSInteger)spaceID;
// The group shows / hid this window: it displays its own Space again.
- (void)spaceShown;
- (void)spaceHidden;
// Another member's rows changed (this window may be showing them).
- (void)groupMemberChanged;
// Shows the empty state (no page) in the own Space; its only tab, if any,
// stays hidden behind it.
- (void)showEmptyState;
// Opens |url| in a new foreground tab of the own Space.
- (content::WebContents*)openURLInOwnSpace:(const GURL&)url;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_BROWSER_MODEL_H_
