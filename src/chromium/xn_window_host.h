// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// One Xenon window: ONE native window holding every Space, each Space backed
// by a Chromium profile (several Spaces may share one: same cookies, own
// tabs).
//
// A Chromium Browser (TabStripModel, WebContents, BrowserView) belongs to
// exactly one Profile, so a Xenon window is a host owning one Browser per
// Space ("members", keyed by Space id). Two Spaces of one profile are two
// Browsers of that Profile (Chromium's normal multi-window case): cookies
// and storage are the profile's, each Browser's tab strip is its Space's. The host's NSWindow (XNHostWindow) is Xenon's own: no
// Browser owns its lifetime, so deleting or closing any Space never closes
// the window. Every member's content view and Xenon chrome live in it; each
// member's own Chromium NSWindow is a never-shown proxy (xn_shared_window.h).
//
// - Members are created up front for every Space (profile loaded or created,
//   Browser::Create, never shown, one New Tab page), so a switch never waits
//   for a profile. Registry changes add / remove members.
// - Switching: the shown member's sidebar slides to the target Space first
//   (its usual animation, colour blend and empty state, reading the target
//   member's live rows). Then, once the target is ready and no mouse button
//   is held (a tab drag may dwell at the sidebar's edge), the target's page
//   starts drawing while still hidden, and as soon as its compositor has a
//   frame (or 150 ms) the views swap in one run-loop turn. No window is
//   ordered. A slide driven by the sidebar (swipe, spring, click) blends the
//   pages live (-slideFromSpace:toSpace:progress:side:): the incoming page
//   wakes on the slide's first frame and fades in over the outgoing one in
//   the page area with the sidebar's progress; the chrome and Chromium's
//   state swap when it lands. Other switches wake the page at the start (-prewakeSpace:) and
//   crossfade the page views near the end (-slideNearlyLandedAtSpace:). Chromium's state of the outgoing member changes only
//   when the fade ends (a hidden member's page would blank mid-fade). Only
//   the shown member is visible, key and last active for Chromium; hidden
//   members' pages stop drawing.
// - Window controls (move, resize, zoom, fullscreen, minimise, restore) act
//   on the host; every member, hidden ones included, follows its geometry
//   and fullscreen state.
// - A member Chromium shows by itself (a link from another app, a
//   notification click) becomes the shown one.
// - Closing the window closes every member; when the last one is gone the
//   host closes. A member leaving otherwise (its Space deleted, its last tab
//   closed) never closes the window: another Space is shown.
// - Quitting keeps every Space's tabs (their profiles' states) and records
//   only the shown Spaces' profiles as the ones to reopen.
// Incognito / guest windows are plain Chromium windows with Xenon chrome.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WINDOW_HOST_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WINDOW_HOST_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"

class GURL;

namespace content {
class WebContents;
}

namespace xenon {
class XenonWindow;
}

@class XNChromiumBrowserModel;
@class XNShellState;
@class XNWindowHost;
class BrowserWindowInterface;

NS_ASSUME_NONNULL_BEGIN

// The one native window of a Xenon window. Window-level commands, menu
// validation and key equivalents go to the shown member.
@interface XNHostWindow : NSWindow <XNSharedWindowHost>
@property(nonatomic, weak, nullable) XNWindowHost* owner;
@property(nonatomic) bool activationIndependence;
// Self-test: no real macOS fullscreen (it switches Spaces on screen).
// While YES, -toggleFullScreen: simulates it: the window grows to its
// screen, reports NSWindowStyleMaskFullScreen and posts the will/did
// enter/exit notifications AppKit would, so every Xenon and Chromium
// fullscreen path runs except AppKit's own transition.
@property(nonatomic) BOOL simulatesFullscreen;
// -toggleFullScreen: calls received (self-test).
@property(nonatomic, readonly) NSInteger toggleFullScreenCount;
@end

@interface XNWindowHost : NSObject
// Before |browser|'s Xenon window attaches (first layout): the host window
// it must live in. A Space member a host created joins it; any other normal
// Browser of a Space profile starts a new host at |own|'s frame. Nil for
// private windows.
+ (nullable NSWindow*)hostWindowForNewBrowser:(BrowserWindowInterface*)browser
                                    ownWindow:(NSWindow*)own;
// The Space a host made |browser| for (it is being created or waits for
// its Xenon window), else 0 (a Browser Chromium made by itself: its model
// picks a Space of its profile). Spaces may share a profile, so a member is
// keyed by its Space, never by its profile.
+ (NSInteger)spaceIDForNewBrowser:(BrowserWindowInterface*)browser;
// The shell state |browser|'s Xenon chrome reads: its host's (one per Xenon
// window, shared by every Space), else its own (a private window).
+ (XNShellState*)shellStateForBrowser:(BrowserWindowInterface*)browser;
// |window| (just attached to its browser) joins its host.
+ (void)attachWindow:(xenon::XenonWindow*)window;
// |window| is going away.
+ (void)detachWindow:(xenon::XenonWindow*)window;

+ (nullable XNWindowHost*)hostOfModel:(XNChromiumBrowserModel*)model;
+ (nullable XNWindowHost*)hostOfBrowser:(BrowserWindowInterface*)browser;
+ (NSArray<XNWindowHost*>*)allHosts;

// The shown member's browser when |browser| is a hidden member (commands
// sent to a hidden one are meant for it), else nullptr.
+ (nullable BrowserWindowInterface*)shownBrowserFor:(BrowserWindowInterface*)browser;

@property(nonatomic, readonly) XNHostWindow* hostWindow;
// The member model of Space |spaceID| (nil: none yet).
- (nullable XNChromiumBrowserModel*)modelForSpace:(NSInteger)spaceID;
// The member's proxy NSWindow (its BrowserWindow's native window).
- (nullable NSWindow*)proxyForSpace:(NSInteger)spaceID;
// Whether that member can be shown now (attached, state read).
- (BOOL)isSpaceReady:(NSInteger)spaceID;
@property(nonatomic, readonly) NSInteger shownSpaceID;
// The Space the window shows or is switching to.
@property(nonatomic, readonly) NSInteger targetSpaceID;
// The member window of Space |spaceID|, or nullptr.
- (nullable xenon::XenonWindow*)windowForSpace:(NSInteger)spaceID;
@property(nonatomic, readonly, nullable) xenon::XenonWindow* shownWindow;
// Every member window (shown first).
@property(nonatomic, readonly) NSArray<NSValue*>* memberWindows;
// Shows Space |spaceID| as soon as it is ready and no mouse button is down
// (see the top of this file). 0 or the shown Space cancels.
- (void)showSpace:(NSInteger)spaceID;
// A slide to Space |spaceID| has just started: its page wakes now (visible to
// Chromium, views still hidden) so it is ready when the slide lands, and the
// views swap when -showSpace: arrives at the end of the slide. Ignored while a
// mouse button is down or the member is not ready.
- (void)prewakeSpace:(NSInteger)spaceID;
// The slide to Space |spaceID| is nearly in place: the views swap now (a
// crossfade) when its page is ready, else as soon as it is. -showSpace: at the
// slide's very end does the same when this did not.
- (void)slideNearlyLandedAtSpace:(NSInteger)spaceID;
// Live slide, every frame of the sidebar's Space slide (finger, spring,
// click): the shown Space |from|'s page and Space |to|'s page stay in place,
// stacked in the page area, and blend: the page area shows |progress| (0 to
// 1) of |to|'s page over |from|'s. |side| is the slide's direction (1: |to|
// is after |from|), unused by the blend. The first call wakes |to|'s page.
// |to| 0 or progress 0 ends it (cancel: |to| sleeps again). The views and
// Chromium's key / active state swap only when the slide lands
// (-showSpace:).
- (void)slideFromSpace:(NSInteger)from
               toSpace:(NSInteger)to
              progress:(CGFloat)progress
                  side:(NSInteger)side;
// Self-test: a live slide is on, its target Space and progress.
@property(nonatomic, readonly) BOOL liveSliding;
@property(nonatomic, readonly) NSInteger liveSlideTarget;
@property(nonatomic, readonly) CGFloat liveSlideProgress;
// Self-test: the shown page has no frame yet, so the backdrop covers its
// area (never a see-through hole). Counts reveals that had to cover it.
@property(nonatomic, readonly) BOOL pageCovered;
@property(nonatomic, readonly) NSInteger pageCoverCount;
// Self-test: the window's state the first time it came on screen: whether
// the shown Space's chrome was visible and its page area either had the
// page's frame or was covered by the backdrop (no see-through hole).
@property(nonatomic, readonly) BOOL firstShowRecorded;
@property(nonatomic, readonly) BOOL firstShowHadChrome;
@property(nonatomic, readonly) BOOL firstShowPageOk;
// Swaps now (no frame wait) when the member is ready. NO otherwise.
- (BOOL)showSpaceNow:(NSInteger)spaceID;
// Opens |url| in a new foreground tab of Space |spaceID| and shows that Space
// (Pathfinder, links routed to a Space). nullptr when the member is not
// ready.
- (nullable content::WebContents*)openURL:(const GURL&)url
                                  inSpace:(NSInteger)spaceID;
// The user closes the window: every member closes, then the host.
- (void)closeWindow;
// Self-test: a swap in flight (the views' crossfade included, during which
// both Spaces' views are visible).
@property(nonatomic, readonly) BOOL swapping;
// Self-test: the views' crossfade is running.
@property(nonatomic, readonly) BOOL fading;
// Self-test: how long the last swap waited for the incoming page's first
// frame (seconds), and whether that frame came (NO: timed out / no wait).
@property(nonatomic, readonly) double lastSwapWait;
@property(nonatomic, readonly) BOOL lastSwapGotFrame;
// Whether the incoming page had a frame of its own when the views swapped.
@property(nonatomic, readonly) BOOL lastSwapPageReady;
// Self-test: CACurrentMediaTime() of the last views swap (-revealSpace:).
@property(nonatomic, readonly) double lastRevealTime;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_WINDOW_HOST_H_
