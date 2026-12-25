// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The command bar's real suggestions: Chromium's omnibox engine
// (AutocompleteController + ChromeAutocompleteProviderClient, the default
// omnibox providers: history URL / quick, bookmarks, search + suggest per the
// profile's settings, shortcuts, open tabs, zero-suggest), published as
// XNSuggestion rows. Empty input shows zero-suggest matches, topped up with
// recent history from HistoryService.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_AUTOCOMPLETE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_AUTOCOMPLETE_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"

class Profile;
@class XNChromiumBrowserModel;

@interface XNChromiumAutocompleteSession : NSObject <XNAutocompleteSession>
- (instancetype)initWithModel:(XNChromiumBrowserModel*)model
                      profile:(Profile*)profile;
- (instancetype)init NS_UNAVAILABLE;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_AUTOCOMPLETE_H_
