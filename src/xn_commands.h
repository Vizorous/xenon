// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Browser commands, dispatched through the responder chain (nil-targeted
// menu items and key equivalents). When connected to Chromium these map onto
// chrome::ExecuteCommand(IDC_*).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_COMMANDS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_COMMANDS_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol XNBrowserModelProtocol;

// The browser commands of the toolbar's "more" menu. With Chromium they map
// onto chrome::ExecuteCommand / IsCommandEnabled (XNChromiumBrowserModel's
// ChromiumCommandFor: IDC_NEW_TAB ...); the mock records them.
typedef NS_ENUM(NSInteger, XNBrowserCommand) {
  XNBrowserCommandNewTab = 1,
  XNBrowserCommandNewWindow,
  XNBrowserCommandNewIncognitoWindow,
  XNBrowserCommandShowHistory,
  XNBrowserCommandShowDownloads,
  XNBrowserCommandShowBookmarks,
  XNBrowserCommandZoomOut,
  XNBrowserCommandZoomReset,
  XNBrowserCommandZoomIn,
  XNBrowserCommandToggleFullscreen,
  XNBrowserCommandPrint,
  XNBrowserCommandFind,
  XNBrowserCommandSavePage,
  XNBrowserCommandShowExtensions,
  XNBrowserCommandTaskManager,
  XNBrowserCommandDeveloperTools,
  XNBrowserCommandClearBrowsingData,
  XNBrowserCommandSettings,
  XNBrowserCommandAbout,
  XNBrowserCommandHelp,
  XNBrowserCommandQuit,
};

typedef NS_ENUM(NSInteger, XNAppearanceChoice) {
  XNAppearanceChoiceSystem = 0,
  XNAppearanceChoiceLight = 1,
  XNAppearanceChoiceDark = 2,
};

@protocol XNBrowserCommands <NSObject>
@optional
- (void)newTab:(nullable id)sender;              // IDC_NEW_TAB
- (void)newWindow:(nullable id)sender;           // IDC_NEW_WINDOW
- (void)newSpace:(nullable id)sender;
- (void)closeTab:(nullable id)sender;            // IDC_CLOSE_TAB
- (void)focusLocation:(nullable id)sender;       // IDC_FOCUS_LOCATION
- (void)goBack:(nullable id)sender;              // IDC_BACK
- (void)goForward:(nullable id)sender;           // IDC_FORWARD
- (void)reloadPage:(nullable id)sender;          // IDC_RELOAD
- (void)selectNextTab:(nullable id)sender;       // IDC_SELECT_NEXT_TAB
- (void)selectPreviousTab:(nullable id)sender;   // IDC_SELECT_PREVIOUS_TAB
// The recent-tab switcher (⌃⇥ / ⌃⇧⇥, held like ⌘⇥): tabs by last visit.
- (void)selectNextRecentTab:(nullable id)sender;
- (void)selectPreviousRecentTab:(nullable id)sender;
- (void)selectTabByNumber:(nullable id)sender;   // IDC_SELECT_TAB_0..7
- (void)selectNextSpace:(nullable id)sender;      // ⌘⌥→
- (void)selectPreviousSpace:(nullable id)sender;  // ⌘⌥←
- (void)selectSpaceByNumber:(nullable id)sender;  // ⌃1...⌃9 (tag = 1...9)
- (void)toggleSidebar:(nullable id)sender;
- (void)renameSpace:(nullable id)sender;          // Spaces > Rename Space…
- (void)deleteSpace:(nullable id)sender;          // Spaces > Delete Space… (confirms)
- (void)togglePinTab:(nullable id)sender;         // IDC_WINDOW_PIN_TAB
- (void)archiveTab:(nullable id)sender;           // Tab > Archive Tab
- (void)searchTabs:(nullable id)sender;           // IDC_TAB_SEARCH (command bar)
- (void)bookmarkPage:(nullable id)sender;        // IDC_BOOKMARK_THIS_TAB
- (void)showSavePasswordBubble:(nullable id)sender;
- (void)showControlsGallery:(nullable id)sender;
- (void)showSettings:(nullable id)sender;        // ⌘,
- (void)showProfilesSettings:(nullable id)sender;  // Settings > Profiles
- (void)showLinksSettings:(nullable id)sender;     // Settings > Links
// Help > Take the Tour (tag: an XNTourTrack; 0 = the track picked in the welcome).
- (void)takeTour:(nullable id)sender;
// Pathfinder's suggestion popup: Switch / Not now (no-op when none is up).
- (void)pathfinderSwitchProfile:(nullable id)sender;
- (void)pathfinderDismissSuggestion:(nullable id)sender;
- (void)chooseAppearance:(nullable id)sender;    // tag = XNAppearanceChoice
// "Recently Archived" submenu: filled on demand by the responder that owns
// the model, and reopening an item (tag = index into model.archivedTabs).
- (void)populateArchivedTabsMenu:(NSMenu*)menu;
- (void)reopenArchivedTab:(nullable id)sender;
@end

// The app menu, popped up by the sidebar's settings button. Items are nil-targeted.
NSMenu* XNCreateAppMenu(void);

// Menu item tags of the "more" menu's Xenon items (tests find them by tag).
extern const NSInteger kXNAppMenuZoomItemTag;

// The toolbar's "more" (3-dot) menu, modelled on Chromium's app menu: New
// Tab / Window / Incognito Window; History, Downloads, Bookmarks; a Zoom row
// (- value + fullscreen); Print, Find, Save Page As; More Tools (Extensions,
// Task Manager, Developer Tools, Clear Browsing Data); the Xenon items (New
// Space, Recently Archived, Toggle Sidebar); Settings, Help (About), Quit.
// Browser items have tag = XNBrowserCommand and run |model|'s
// -executeBrowserCommand: through a handler the menu owns; they are enabled
// by -isBrowserCommandEnabled: and show the key equivalent the model reports
// (Chromium's accelerator), else a built-in default. The Xenon items are
// targeted at |xenonTarget| (the window controller). Items are never added
// that Xenon cannot run (Cast, tab groups, profiles).
NSMenu* XNCreateBrowserAppMenu(id<XNBrowserModelProtocol> model,
                               id _Nullable xenonTarget);
// The handler the menu uses: -performBrowserCommand: is the action of every
// browser item (tests call it directly instead of popping the menu up).
@interface XNAppMenuHandler : NSObject <NSMenuItemValidation>
- (void)performBrowserCommand:(NSMenuItem*)sender;
// Zoom row buttons.
- (void)zoomOutClicked:(nullable id)sender;
- (void)zoomResetClicked:(nullable id)sender;
- (void)zoomInClicked:(nullable id)sender;
- (void)fullscreenClicked:(nullable id)sender;
@end
// The handler of |menu| built by XNCreateBrowserAppMenu.
XNAppMenuHandler* _Nullable XNAppMenuHandlerForMenu(NSMenu* menu);
// The labels of the zoom row of |menu| (tests): value text and its buttons.
NSTextField* _Nullable XNAppMenuZoomValueLabel(NSMenu* menu);

// The full main menu bar for the standalone harness / future app shim.
NSMenu* XNCreateMainMenu(NSString* appName);

// The menu items Xenon adds to a host's own menu bar (Chromium's), all
// nil-targeted (responder chain) and validated by the window controller:
//  - "Spaces" (top-level): New Space (⌃⌘N), Rename Space…, Delete Space…, Next / Previous
//    Space (⌃⌘→ / ⌃⌘←), Select Space 1...9 (⌃1...⌃9, tag = n);
//  - "Toggle Sidebar" (⌃⌘S) for the View menu;
//  - "Recently Archived" (submenu filled on open) for the History menu;
//  - "Archive Tab" for the Tab menu.
// ⌘⌥→ / ⌘⌥← stay Chromium's next / previous tab and ⌘⇧N stays incognito.
NSMenuItem* XNCreateSpacesMenuItem(void);
NSMenuItem* XNCreateToggleSidebarMenuItem(void);
NSMenuItem* XNCreateRecentlyArchivedMenuItem(void);
NSMenuItem* XNCreateArchiveTabMenuItem(void);
// "Take the Tour" and "What's Different from Arc" for a Help menu (nil-targeted,
// takeTour:; tag = XNTourTrack).
NSArray<NSMenuItem*>* XNCreateTourMenuItems(void);

// Applies |choice| to NSApp.appearance (and every window's appearance),
// remembers it and calls the handler below. The Settings window and the gear
// menu use this.
void XNApplyAppearance(XNAppearanceChoice choice);
// Same, but the handler is not called (syncing from Chromium's pref).
void XNApplyAppearanceFromHost(XNAppearanceChoice choice);
// Called after the user picks an appearance. Chromium registers one that
// persists it in the profile's browser colour scheme pref, which also sets
// the web contents' prefers-color-scheme.
void XNSetAppearanceChangeHandler(void (^_Nullable handler)(XNAppearanceChoice));
XNAppearanceChoice XNCurrentAppearanceChoice(void);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_COMMANDS_H_
