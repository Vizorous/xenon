// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Arc-style recent-tab switcher (⌃⇥ / ⌃⇧⇥ by default, Settings > Shortcuts
// "Next / Previous Recent Tab"): the shown Space's most recently visited tabs
// (XNSpaceStore.recentTabs, at most six) as cards with a page preview,
// favicon and title, in a glass panel centred over the window. Held like
// ⌘⇥: the first press selects the previous tab, each press moves on (the
// backward command or ⇧ goes back, wrapping), releasing the binding's
// modifiers shows the selection, Esc cancels, a click picks a card. Released
// before |showDelay| the panel never shows: a tap toggles to the previous tab.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_TAB_SWITCHER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_TAB_SWITCHER_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

NS_ASSUME_NONNULL_BEGIN

@class XNTab;
@protocol XNBrowserModelProtocol;

extern const NSInteger kXNTabSwitcherMaxTabs;  // 6

// One card: the page preview (or the favicon on a placeholder), favicon and
// title. The selected card is ringed in the system accent colour.
@interface XNTabSwitcherCard : XNBoxView
@property(nonatomic, readonly) XNTab* tab;
@property(nonatomic, readonly) BOOL selected;
// The selection ring / fill colour: the Space colour (accent when none).
@property(nonatomic, readonly) NSColor* selectionColor;
// A page preview arrived (else the placeholder shows).
@property(nonatomic, readonly) BOOL showsThumbnail;
// The title; fades out at the trailing edge when too long (.fading).
@property(nonatomic, readonly) XNFadingLabel* titleLabel;
@end

@interface XNTabSwitcher : NSObject
// |host| holds the panel (the shell's chrome root). |modelProvider| returns
// the engine the shell shows now: read on every press and at the commit,
// never kept from an earlier Space.
- (instancetype)initWithHostView:(NSView*)host
                   modelProvider:(id<XNBrowserModelProtocol> _Nullable (^)(void))modelProvider
    NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// The shown Space's colour for the selection highlight (nil: accent).
@property(nonatomic, copy, nullable) NSColor* _Nullable (^spaceColorProvider)(void);

// How long a held shortcut waits before the panel shows (0.18 s).
@property(class, nonatomic) NSTimeInterval showDelay;

// A switcher command ran: |step| +1 (next) or -1 (previous). |event| is its
// key event: its ⌃ / ⌥ / ⌘ are the modifiers to hold. Without one (a menu
// click) the step is taken at once.
- (void)stepBy:(NSInteger)step event:(nullable NSEvent*)event;
// While active, offered every key / flags event of the window first. YES =
// consumed (keys never reach the page while the switcher is up).
- (BOOL)handleEvent:(NSEvent*)event;
// Shows the selected tab and closes.
- (void)commit;
// Closes without switching (Esc, Space switch, the window resigned key).
- (void)cancel;

@property(nonatomic, readonly, getter=isActive) BOOL active;
@property(nonatomic, readonly) NSArray<XNTab*>* tabs;
@property(nonatomic, readonly) NSInteger selectedIndex;
// The overlay while the panel is up (nil otherwise), its cards, and how often
// it was shown (tests: a quick tap shows none).
@property(nonatomic, readonly, nullable) NSView* panel;
@property(nonatomic, readonly) NSArray<XNTabSwitcherCard*>* cards;
@property(nonatomic, readonly) NSUInteger panelShowCount;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_TAB_SWITCHER_H_
