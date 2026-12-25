// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The welcome's picked apps get their real icons before the first browser
// window: each page is fetched once through the profile's own network stack,
// its apple-touch-icon or <link rel=icon> (else /favicon.ico) is fetched and
// stored in the profile's FaviconService under the page URL. No favicon
// servers (no LargeIconService, no gstatic), nothing for apps not picked, no
// cookies sent. Failures are silent: the tile then takes the icon the page
// sets on its first load.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WELCOME_FAVICONS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WELCOME_FAVICONS_H_

#import <Foundation/Foundation.h>

#include <string>

class Profile;

namespace xenon {

// Fetches and stores the icons of |page_urls| (http(s) only). |completion|
// (main thread, may be nil) gets the page URLs whose icon was stored.
void PrefetchWelcomeFavicons(Profile* profile,
                             NSArray<NSString*>* page_urls,
                             void (^completion)(NSArray<NSString*>* stored));

// The icon URL a page's HTML names: the largest apple-touch-icon, else a
// rel=icon / shortcut icon link, resolved against |page_url|; empty when none
// (then /favicon.ico). Exposed for the selftest.
std::string WelcomeIconURLFromHTML(const std::string& html, const std::string& page_url);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WELCOME_FAVICONS_H_
