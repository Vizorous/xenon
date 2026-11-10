// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// XNBrowserModelProtocol backed by a real Chromium browser window: a
// TabStripModelObserver keeps XNTab objects in sync with the WebContents of
// the Browser's TabStripModel, and commands map onto TabStripModel,
// Navigate() and chrome::ExecuteCommand().
//
// Xenon concepts Chromium has no notion of live here as Xenon-side metadata:
// every WebContents is tagged (WebContentsUserData) with the id of the space it
// belongs to and whether it is pinned in that space (Arc-style pinning, not
// Chromium pinned tabs, which stay unused). The sidebar only lists the tabs of
// the current space; the current space always follows the active tab.
// Spaces, favorites, Recently Archived and each tab's Xenon id -> space / pin
// / favorite record are per profile and persisted (XNProfileState, see
// xn_profile_state.h); each window shows its own current space and its own
// tabs. A favorite's open page is a real WebContents in the tab strip, kept
// out of every space. The toolbar's page info, security state, extensions,
// downloads and bookmark star come from xenon::ChromiumServices.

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

@interface XNChromiumBrowserModel : NSObject <XNBrowserModelProtocol>
// |browserView| hosts the anchor view of Chromium bubbles (page info,
// extension popups).
- (instancetype)initWithBrowser:(BrowserWindowInterface*)browser
                    browserView:(views::View*)browserView;
// Page info, extensions, downloads, bookmarks (nullptr after -shutdown).
@property(nonatomic, readonly) xenon::ChromiumServices* services;
- (instancetype)init NS_UNAVAILABLE;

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
// Archives |tab| now, as the inactivity timer would (self-test).
- (void)archiveTab:(XNTab*)tab;
// Stops observing the tab strip; every command becomes a no-op. Called when
// the browser window goes away.
- (void)shutdown;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_BROWSER_MODEL_H_
