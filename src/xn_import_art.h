// Copyright 2026 The Xenon Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// What the import sheet (chromium/xn_import_sheet.mm) draws and needs no
// Chromium: the browsers' logos and the footer button.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_IMPORT_ART_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_IMPORT_ART_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Every browser the import sheet can name.
NSArray<NSString*>* XNImportBrowserNames(void);

// The logo bundled for |name| (Welcome/BrowserIcons), for a browser that is
// not installed; nil for an unknown name. Opera GX uses Opera's. The art is
// an app-icon tile with the same margin as an installed app's icon.
NSImage* _Nullable XNImportBrowserLogo(NSString* name);

// Footer button. Primary is accent-filled, secondary a soft grey pill.
@interface XNImportButton : NSButton
@property(nonatomic) BOOL primary;
// Tests: draw as if this were the macOS accent. Nil: XNTheme.accent.
@property(nonatomic, strong, nullable) NSColor* accentForTesting;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_IMPORT_ART_H_
