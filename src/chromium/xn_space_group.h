// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// One Xenon window across Spaces that are separate Chromium profiles.
//
// A Chromium Browser (and its TabStripModel, WebContents, BrowserView and
// NSWindow) belongs to exactly one Profile, so a window cannot hold tabs of
// two Spaces. A group is what the user sees as one Xenon window: one normal
// Browser per Space, all at the same frame, only one of them ordered in. Each
// member is a complete, ordinary Chromium window of its profile (with its own
// XenonWindow, model and controller); nothing of Chromium is shared or
// re-parented across profiles.
//
// - Members are created up front for every Space (profile loaded or created,
//   Browser::Create, never shown, one New Tab page), so a switch is a swap of
//   two ready windows. Registry changes add / remove members.
// - Switching: the shown model first displays the target Space itself (the
//   sidebar slides there with its usual animation, colour blend and empty
//   state, reading the target member's live rows). Then, once the target
//   member is ready and no mouse button is held (a tab drag may be dwelling
//   at the sidebar's edge), the target window is put at the same frame
//   right below the shown one, and the old one is ordered out a few frames
//   later (no blank frame), passing key status on when the app is active.
// - A member that Chromium shows by itself (a link from another app, a
//   notification click) becomes the shown member the same way.
// - Closing the shown window closes the whole group. Quitting keeps every
//   Space's tabs (their profiles' states) and records only the shown
//   windows' profiles as the ones to reopen.
// Incognito / guest windows never join a group.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SPACE_GROUP_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SPACE_GROUP_H_

#import <AppKit/AppKit.h>

class GURL;

namespace content {
class WebContents;
}

namespace xenon {
class XenonWindow;
}

@class XNChromiumBrowserModel;
class BrowserWindowInterface;

NS_ASSUME_NONNULL_BEGIN

@interface XNSpaceGroup : NSObject
// |window| (just attached to its browser) joins the group that created its
// browser, else starts a new group as its shown member. Private windows are
// left alone.
+ (void)attachWindow:(xenon::XenonWindow*)window;
// |window| is going away. The shown member closing (not quitting) closes the
// rest of its group.
+ (void)detachWindow:(xenon::XenonWindow*)window;
// The widget of |window| became visible / hidden.
+ (void)window:(xenon::XenonWindow*)window visibilityChanged:(BOOL)visible;

+ (nullable XNSpaceGroup*)groupOfModel:(XNChromiumBrowserModel*)model;
+ (NSArray<XNSpaceGroup*>*)allGroups;

// The member model of Space |spaceID| (nil: none yet).
- (nullable XNChromiumBrowserModel*)modelForSpace:(NSInteger)spaceID;
// Whether that member can be shown now (window attached, state read).
- (BOOL)isSpaceReady:(NSInteger)spaceID;
@property(nonatomic, readonly) NSInteger shownSpaceID;
@property(nonatomic, readonly, nullable) xenon::XenonWindow* shownWindow;
// Every member window (shown first).
@property(nonatomic, readonly) NSArray<NSValue*>* memberWindows;
// Shows Space |spaceID|'s window as soon as it is ready and no mouse button
// is down (see the top of this file). 0 or the shown Space cancels.
- (void)showSpace:(NSInteger)spaceID;
// Swaps now when the member is ready (a deleted shown Space). NO otherwise.
- (BOOL)showSpaceNow:(NSInteger)spaceID;
// Opens |url| in a new foreground tab of Space |spaceID| and shows that Space
// (Pathfinder, links routed to a Space). nullptr when the member is not
// ready.
- (nullable content::WebContents*)openURL:(const GURL&)url
                                  inSpace:(NSInteger)spaceID;
// Self-test: a swap in flight.
@property(nonatomic, readonly) BOOL swapping;

// Feature XenonSharedWindow: every member lives in ONE native window (the
// first member's), see xn_shared_window.h. A switch toggles the members'
// views inside it; no window is ordered.
@property(nonatomic, readonly) BOOL shared;
// The shared window (nil when not shared).
@property(nonatomic, readonly, nullable) NSWindow* hostWindow;
// The Space whose Browser owns the shared window.
@property(nonatomic, readonly) NSInteger hostSpaceID;
// Before a new member's Xenon window attaches: the window it must live in
// when its group shares one (nil otherwise).
+ (nullable NSWindow*)sharedHostForNewBrowser:(BrowserWindowInterface*)browser;
// The shown member's browser when |browser| is a hidden member of a shared
// group (commands sent to the hidden one are meant for it), else nullptr.
+ (nullable BrowserWindowInterface*)sharedShownBrowserFor:
    (BrowserWindowInterface*)browser;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SPACE_GROUP_H_
