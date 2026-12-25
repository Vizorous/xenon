// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Placeholder for the WebContents view while the UI is not connected to
// Chromium. Renders the sample site from the Figma file (node 1:123 /
// 1:196) for the GitHub tab and a generic page for everything else.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_MOCK_PAGE_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_MOCK_PAGE_VIEW_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class XNTab;

@interface XNMockPageView : NSView
@property(nonatomic, strong, nullable) XNTab* tab;
// Fired when a link-like element on the page is clicked.
@property(nonatomic, copy, nullable) void (^onNavigate)(NSString* url);
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_MOCK_PAGE_VIEW_H_
