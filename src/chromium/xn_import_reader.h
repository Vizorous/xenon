// Copyright 2026 The Xenon Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_IMPORT_READER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_IMPORT_READER_H_

#import <Foundation/Foundation.h>

// Detached preview. No profile is created until the user accepts.
@interface XNImportSpace : NSObject
@property(copy) NSString* name;
@property(copy) NSString* sourceProfile;
@property(copy) NSString* icon;
@property(copy) NSArray<NSString*>* colors;
@property(strong) NSMutableArray<NSDictionary*>* folders;
@property(strong) NSMutableArray<NSDictionary*>* favorites;
@property(strong) NSMutableArray<NSDictionary*>* pins;
@property(strong) NSMutableArray<NSDictionary*>* tabs;
@property(strong) NSMutableArray<NSDictionary*>* archive;
@property(strong) NSMutableArray<NSDictionary*>* rules;
@property(strong) NSMutableArray<NSDictionary*>* history;
@property(strong) NSMutableArray<NSString*>* extensions;
// Decrypted cookies: host, name, value, path, secure, httpOnly, sameSite
// (-1 unspecified, 0 none, 1 lax, 2 strict) and created, accessed, expires
// in Chromium time (microseconds since 1601, expires 0 for session cookies).
@property(strong) NSMutableArray<NSDictionary*>* cookies;
@property NSUInteger skipped;
// The source profile's default search engine. searchKeyword is Xenon's keyword
// for a recognized engine ("google.com", "duckduckgo.com"...), nil for any other
// one. searchName is what to call it; nil when the source's engine is unknown.
@property(copy) NSString* searchKeyword;
@property(copy) NSString* searchName;
@end

// root is the Arc/Dia support directory, a Chrome/Firefox/Zen profile,
// or the directory containing an unpacked Safari export. Call off the UI thread.
NSArray<XNImportSpace*>* XNReadBrowser(NSString* browser, NSString* root, BOOL history, BOOL extensions);

// Chromium-based browsers read like Chrome, in picker order: Chrome, Brave,
// Edge, Opera, Opera GX, Vivaldi, Chromium and Helium.
NSArray<NSString*>* XNChromiumBrowsers(void);
// The browser's profiles with data, as @[folder path, display name]: Default
// and "Profile <n>" folders, named from Local State. Opera keeps its only
// profile in the user data folder itself.
NSArray<NSArray<NSString*>*>* XNChromiumProfiles(NSString* browser);

// Fills each space's cookies from the profile it was read from. Arc, Dia and
// XNChromiumBrowsers() decrypt with the browser's Keychain secret, so
// macOS asks the user to allow access. Firefox and Zen store cookies in plain
// text, so the user confirms with Touch ID or their login password first.
// Blocks while macOS asks: call off the UI thread. Returns nil or a message.
NSString* XNReadCookies(NSString* browser, NSString* root, NSArray<XNImportSpace*>* spaces);
// Tests: secret replaces the Keychain read and no macOS prompt is shown.
NSString* XNReadCookiesForTesting(NSString* browser,
                                  NSString* root,
                                  NSArray<XNImportSpace*>* spaces,
                                  NSString* secret);
#endif
