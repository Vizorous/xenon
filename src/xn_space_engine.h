// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Commands into a Space's engine (docs/xenon-shell-plan.md). The UI asks, the
// engine (Chromium: a Browser's TabStripModel; standalone: the mock) does it
// and reports the result as events to its |store| (xn_space_store.h). A
// command never hands state back for the UI to keep: the views redraw from
// the store. An engine is one Space (one profile); commands about another
// Space of the window (switching, reordering, its look) reach that Space
// through the window.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ENGINE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ENGINE_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_space_store.h"

@class XNDownloadItem;
@class XNExtensionAction;
@class XNFolder;
@class XNSpace;
@class XNTab;
@protocol XNBrowserModelProtocol;

// Text colour on the Space's chrome: Auto follows the surface luminance, Dark
// and Light are the owner's override (the Customize panel's text toggle).
typedef NS_ENUM(NSInteger, XNSpaceTextStyle) {
  XNSpaceTextStyleAuto = 0,
  XNSpaceTextStyleDark,   // Dark text (Aqua foreground).
  XNSpaceTextStyleLight,  // Light text (DarkAqua foreground).
};
// "text_style" in persisted state: absent / unknown = auto.
NSString* _Nullable XNSpaceTextStyleName(XNSpaceTextStyle style);
XNSpaceTextStyle XNSpaceTextStyleFromName(id _Nullable name);

NS_ASSUME_NONNULL_BEGIN

// Commands with shared selection, ordering and eligibility rules. Each
// provider implements the page and persistence operations below.
@protocol XNTabCommands <NSObject>
// What this engine's events built; the views read only this.
@property(nonatomic, readonly) XNSpaceStore* store;
- (void)selectTabAtIndex:(NSInteger)index;
- (void)selectNextTab;
- (void)selectPreviousTab;
- (void)closeTabAtIndex:(NSInteger)index;
- (void)closeOtherTabsExceptIndex:(NSInteger)index;
- (void)closeTabs:(NSArray<XNTab*>*)tabs;
- (void)closeTabsBelowIndex:(NSInteger)index;
- (void)duplicateTabAtIndex:(NSInteger)index;
- (void)moveTabAtIndex:(NSInteger)from toIndex:(NSInteger)to;
// Pins / unpins and moves the tab to the end of the pinned section / the
// start of the unpinned section.
- (void)togglePinAtIndex:(NSInteger)index;
- (void)togglePinOnActiveTab;

#pragma mark Folders (the pinned section; nested)
// A folder named |name| (blank: "New Folder") inside |parent| (nil = top
// level of the pinned section), after its siblings. Returns it.
- (nullable XNFolder*)createFolderNamed:(NSString*)name
                                 parent:(nullable XNFolder*)parent;
// Blank names are ignored.
- (void)renameFolder:(XNFolder*)folder to:(NSString*)name;
// Shows (NO) or hides (YES) the folder's contents; persisted.
- (void)setFolder:(XNFolder*)folder collapsed:(BOOL)collapsed;
// Removes the folder only: its tabs and nested folders move up into its
// parent (nothing is closed).
- (void)deleteFolder:(XNFolder*)folder;
// Moves |folder| into |parent| (nil = top level) before its sibling |before|
// (nil = after the last one). NO, nothing changed, when that would put a
// folder inside itself or one of its own folders.
- (BOOL)moveFolder:(XNFolder*)folder
          toParent:(nullable XNFolder*)parent
      beforeFolder:(nullable XNFolder*)before;
// Pins |tabs| (favorites and tabs not of this Space are skipped) and puts
// them, in the given order, into |folder| (nil = loose pinned tabs) before
// the pinned tab |before| (nil = the end of the folder).
- (void)moveTabs:(NSArray<XNTab*>*)tabs
        toFolder:(nullable XNFolder*)folder
       beforeTab:(nullable XNTab*)before;
// Whether |tab| (a space tab, not the New Tab page) can become a favorite
// (fewer than kXNMaxFavorites).
- (BOOL)canAddTabToFavorites:(XNTab*)tab;
// Turns the space tab |tab| into a favorite at |index| of |favorites| (-1 or
// out of range = the end): it leaves its space's list and keeps its page
// (Chromium: the same WebContents). An active tab becomes the selected
// favorite. NO when it cannot be added.
- (BOOL)addTabToFavorites:(XNTab*)tab atIndex:(NSInteger)index;
- (void)moveFavoriteAtIndex:(NSInteger)from toIndex:(NSInteger)to;
// "Open in New Tab": the favorite's current page in a new tab, selected.
// Returns that tab.
- (nullable XNTab*)openFavoriteInNewTab:(XNTab*)favorite;

// Closes (archives) every stale unpinned, non-active tab. Run by a timer;
// exposed for testing.
- (void)archiveInactiveTabs;
// Archives |tab| now (as the inactivity timer would). Not for pinned tabs.
- (void)archiveTab:(XNTab*)tab;
- (void)addSpaceNamed:(NSString*)name;
- (void)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji;
// Sets |space|'s background: up to 3 colours (extra ignored), a pattern id
// (unknown ids become "none") and the pattern strength (clamped to 0...1).
// Persisted by Chromium; posts XNSpaceStoreDidChangeNotification.
- (void)setBackgroundPoints:(NSArray<NSColor*>*)points
                  patternID:(NSString*)patternID
             patternOpacity:(CGFloat)opacity
                   forSpace:(XNSpace*)space;
@end

@protocol XNSpaceEngine <XNTabCommands>

// Shows |favorite|'s page. Touches no tab row.
- (void)selectFavorite:(XNTab*)favorite;
// Unloads the selected favorite (resets it to its home URL, history cleared),
// deselects it and returns to the space's active tab. The tile stays.
- (void)closeSelectedFavorite;
// Removes the tile. An open favorite page stays open as a normal tab.
- (void)removeFavorite:(XNTab*)favorite;
// Reopens an archived tab and selects it.
- (void)restoreArchivedTabAtIndex:(NSInteger)index;

// Makes |tab| the shown tab (selecting the favorite as needed); a tab of
// another Space of the window (the command bar's open tabs) shows that
// Space. No-op for a tab that is no longer open.
- (void)selectTab:(XNTab*)tab;

- (void)selectSpaceAtIndex:(NSInteger)index;
// Collapses / expands |space|'s pinned section (persisted by Chromium).
- (void)setPinnedCollapsed:(BOOL)collapsed forSpace:(XNSpace*)space;
// Renames |space| (blank names are ignored).
- (void)renameSpace:(XNSpace*)space to:(NSString*)name;
// YES when |space| can be deleted: a normal window with more than one space.
- (BOOL)canDeleteSpace:(XNSpace*)space;
// Deletes |space| for good: its tabs (pinned included), the archived tabs it
// came from, its favorites and its profile with all its data (cookies,
// logins, history; Chromium: the profile directory is deleted). If the
// window shows it, the previous Space (else the next) is shown.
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
// Sets |space|'s text colour choice (auto / dark / light). Persisted by
// Chromium (`text_style`); posts XNSpaceStoreDidChangeNotification.
- (void)setTextStyle:(XNSpaceTextStyle)style forSpace:(XNSpace*)space;
// A preview of |tab|'s page for the recent-tab switcher, nil when there is
// none (|completion| runs on the main thread, maybe at once). Chromium: the
// shown page is copied from its surface; any other tab gives the preview
// Chromium took when it was last left (ThumbnailTabHelper).
- (void)thumbnailForTab:(XNTab*)tab completion:(void (^)(NSImage* _Nullable image))completion;
// Opens a tab (New Tab page when |url| is nil) at the top of the unpinned
// section and selects it. Returns the new tab (nil if it could not be opened).
- (nullable XNTab*)addNewTabWithURL:(nullable NSString*)url;
// Command bar Enter in new-tab mode: a new foreground tab navigated to
// |input| (URL or search terms) in one step.
- (void)openNewTabWithInput:(NSString*)input;
// Moves |tab| into the window's Space |spaceIndex| at |index| of that
// Space's tab array counted without |tab|, pinned or unpinned; |index| is
// clamped to that section. Within this Space the active tab stays active
// (same tab object). Another Space is another profile, so a live page never
// moves there: it gets a new tab with the same URL, title and favicon (no
// back / forward history, a fresh page in that profile) and |tab| goes from
// here, as a close would. The new tab becomes that Space's active tab and the
// window shows it. Used by sidebar drag-to-reorder and "Move to Space".
- (void)moveTab:(XNTab*)tab
        toSpace:(NSInteger)spaceIndex
          index:(NSInteger)index
         pinned:(BOOL)pinned;

// Navigation on the active tab. |input| may be a URL or search terms.
- (void)navigateActiveTabTo:(NSString*)input;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stopLoading;
- (void)toggleBookmarkOnActiveTab;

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

#pragma mark Media controls
// The row's mute button: mutes / unmutes all of |tab|'s audio (Chromium:
// SetTabAudioMuted, reason "audio indicator", as the tab strip's speaker).
- (void)toggleMuteForTab:(XNTab*)tab;
// The row's pause / play button: Playing -> suspends |tab|'s media session
// (Chromium: MediaSession::Suspend(kUI)) and the tab shows "play"
// (PausedByUser); PausedByUser -> resumes it.
- (void)togglePlayPauseForTab:(XNTab*)tab;

#pragma mark Moving tabs between windows
// Whether |tab| (a row of this engine, loaded or not) can move to |target|:
// the same profile's Space in another normal window. Never for a private
// (incognito / guest) window, across profiles, or for a favorite.
- (BOOL)canMoveTab:(XNTab*)tab toModel:(id<XNBrowserModelProtocol>)target;
// Moves |tab| into |target| (sidebar drag onto another window) at |index| of
// its tabs, pinned or not (clamped to the section, as
// -moveTab:toSpace:index:pinned:). Its page goes along (Chromium: the same
// WebContents and item) and becomes |target|'s active tab; this engine keeps
// a tab showing, as when it is closed. Returns the tab's object in |target|;
// nil = refused, nothing changed.
- (nullable XNTab*)moveTab:(XNTab*)tab
                   toModel:(id<XNBrowserModelProtocol>)target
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
