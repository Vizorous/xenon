// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_SEARCH_MENU_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_SEARCH_MENU_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"

// Helium's privacy marker for a search category: 0 private, 1 small,
// 2 mainstream (shield check / exclamation / off).
NSImage* XNWelcomeSearchCategoryIcon(int category, CGFloat size);
NSString* XNWelcomeSearchCategoryText(int category);
// Short status shown next to an engine's name: Private, Partly private, Not private.
NSString* XNWelcomeSearchCategoryName(int category);
// The engine's logo (SearchIcons/<keyword>.svg, Helium's nonfree-icons set),
// clipped to a rounded tile of |size| points.
NSImageView* XNWelcomeSearchEngineLogo(NSString* keyword, CGFloat size);

// Fades |scroll|'s top and bottom edges over |length| points, each only while
// there is more content past that edge. Follows scrolling and resizing.
void XNWelcomeInstallEdgeFade(NSScrollView* scroll, CGFloat length);

// A Liquid Glass dropdown for the search engine. The closed control shows the
// choice; it opens a glass menu over |host| where every engine carries its
// privacy marker and Helium's description. Keyboard: Space / Return open,
// arrows move, Return picks, Esc (-close) dismisses.
@interface XNWelcomeSearchMenu : XNWelcomeAction
// Engines: dictionaries with keyword, name, category (NSNumber), desc.
- (instancetype)initWithFrame:(NSRect)frame
                      engines:(NSArray<NSDictionary*>*)engines
                     selected:(NSString*)keyword;
@property(nonatomic, weak) NSView* host;
@property(nonatomic, copy) NSString* selectedKeyword;
@property(nonatomic, copy) void (^onChange)(void);
@property(nonatomic, readonly) BOOL isOpen;
- (void)open;
// Returns NO when the menu was not open.
- (BOOL)close;
@end

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_SEARCH_MENU_H_
