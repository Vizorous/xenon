// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Commands into a Space's engine (docs/xenon-shell-plan.md). The UI asks, the
// engine (Chromium: a Browser's TabStripModel; standalone: the mock) does it
// and reports the result as events to its |store| (xn_space_store.h). A
// command never hands state back for the UI to keep: the views redraw from
// the store.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ENGINE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ENGINE_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_space_store.h"

@class XNDownloadItem;
@class XNExtensionAction;
@class XNSpace;
@class XNTab;
@protocol XNBrowserModelProtocol;

NS_ASSUME_NONNULL_BEGIN

@protocol XNSpaceEngine <NSObject>

// What this engine's events built; the views read only this.
@property(nonatomic, readonly) XNSpaceStore* store;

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

// Closes (archives) every stale unpinned, non-active tab in every space.
// Run by a timer; exposed for testing.
- (void)archiveInactiveTabs;
// Reopens an archived tab in the current space and selects it.
- (void)restoreArchivedTabAtIndex:(NSInteger)index;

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
// Persisted by Chromium; posts XNSpaceStoreDidChangeNotification.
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
// to 0...1). Persisted by Chromium; posts XNSpaceStoreDidChangeNotification.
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

// Runs |action| on the active tab; its popup (if any) anchors at |anchor|.
// NO when nothing real ran (mock): the view shows a stand-in popover.
- (BOOL)runExtensionAction:(XNExtensionAction*)action anchorView:(NSView*)anchor;
- (void)setExtensionAction:(XNExtensionAction*)action pinned:(BOOL)pinned;
// "Manage Extensions": opens chrome://extensions in a new tab.
- (void)openExtensionsPage;

// Archives |tab| now (as the inactivity timer would). Not for pinned tabs.
- (void)archiveTab:(XNTab*)tab;

#pragma mark Media controls
// The row's mute button: mutes / unmutes all of |tab|'s audio (Chromium:
// SetTabAudioMuted, reason "audio indicator", as the tab strip's speaker).
- (void)toggleMuteForTab:(XNTab*)tab;
// The row's pause / play button: Playing -> suspends |tab|'s media session
// (Chromium: MediaSession::Suspend(kUI)) and the tab shows "play"
// (PausedByUser); PausedByUser -> resumes it.
- (void)togglePlayPauseForTab:(XNTab*)tab;

#pragma mark Moving tabs between windows
// Whether |tab| (a space tab of this window, loaded or not) can move to
// |target|'s window: another normal window of the same profile. Never for a
// private (incognito / guest) window, across profiles, or for a favorite.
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

- (void)openDownload:(XNDownloadItem*)item;
- (void)showDownloadInFinder:(XNDownloadItem*)item;
- (void)cancelDownload:(XNDownloadItem*)item;
// "Show all downloads": opens chrome://downloads in a new tab.
- (void)openDownloadsPage;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ENGINE_H_
