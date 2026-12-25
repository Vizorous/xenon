// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The standalone app's and UI tests' stand-in for Chromium, shaped like it
// (docs/xenon-shell-plan.md): an XNMockWindow lists a window's Spaces, each
// its own XNMockEngine (one Space = one stand-in profile, with its own
// store, fake pages, fake loading and history), and rebinds the window's
// shell when it shows another Space, as chromium/xn_window_host.h does.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_STANDALONE_XN_MOCK_ENGINE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_STANDALONE_XN_MOCK_ENGINE_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

@class XNBrowserWindowController;
@class XNMockEngine;

NS_ASSUME_NONNULL_BEGIN

// One window's Spaces in order, and what belongs to the browser rather than
// a profile.
@interface XNMockWindow : NSObject <XNSpaceList>
@property(nonatomic, readonly) NSArray<XNMockEngine*>* engines;
@property(nonatomic, readonly) XNMockEngine* shownEngine;
// The window's one view set: showing a Space binds it to that engine.
@property(nonatomic, weak, nullable) XNBrowserWindowController* shell;
- (nullable XNMockEngine*)engineForSpace:(nullable XNSpace*)space;
- (nullable XNMockEngine*)engineForProfile:(NSString*)profileID;

// Browser-wide settings and test records.
@property(nonatomic) XNStartupBehavior startupBehavior;
@property(nonatomic) XNDefaultBrowserState mockDefaultBrowserState;
@property(nonatomic) BOOL mockStartupBehaviorManaged;
@property(nonatomic, readonly) NSInteger makeDefaultBrowserCount;
@property(nonatomic) NSInteger activeZoomPercent;
// The commands run and the settings page (and its profile) opened since
// creation.
@property(nonatomic, readonly) NSArray<NSNumber*>* executedBrowserCommands;
@property(nonatomic, readonly, nullable) NSString* lastOpenedSettingsPage;
@property(nonatomic, readonly, nullable) NSString* lastOpenedSettingsProfile;
// Standalone: shows the native settings window (nothing else to open).
@property(nonatomic, copy, nullable) void (^onOpenSettings)(NSString* _Nullable subpage);
// Loading these profiles fails (the Profiles pane's inline error).
@property(nonatomic, copy, nullable) NSSet<NSString*>* failingProfileIDs;
// Profile settings load on the next run-loop turn, as an unloaded Chromium
// profile does.
@property(nonatomic) BOOL asyncProfileLoading;
@end

@interface XNMockEngine : XNTabEngine <XNBrowserModelProtocol>
// The Work Space of a window with Work, Personal and Research (the sample
// data of the Figma file).
+ (instancetype)sampleEngine;
// A window with one "Work" Space: a single New Tab page, the sample
// favorites.
+ (instancetype)emptyEngine;
// A private window's engine: one "Private" Space, no favorites.
+ (instancetype)privateEngine;
- (instancetype)init NS_UNAVAILABLE;
// The settings calls made on this engine, in order, as "selector key=value"
// lines (setBrowserSetting, setProfileSetting, setBackgroundPoints,
// addTabToFavorites, makeDefaultBrowser): what the welcome's apply did.
@property(nonatomic, readonly) NSArray<NSString*>* recordedCalls;
// Every URL given to -prefetchFaviconsForPageURLs:completion: (the stub
// fetches nothing), in order.
@property(nonatomic, readonly) NSArray<NSString*>* prefetchedFaviconURLs;

@property(nonatomic, readonly) XNMockWindow* window;
// Adds a tab below every other one without showing it, as a link opened in
// the background from the last tab.
- (XNTab*)appendBackgroundTabWithURL:(NSString*)url;
// The stand-in profile's cookie jar of |space|'s engine (empty for none).
- (NSDictionary<NSString*, NSString*>*)cookiesForSpace:(XNSpace*)space;
- (void)setCookie:(NSString*)name value:(NSString*)value inSpace:(XNSpace*)space;
// Sets |tab|'s media state as a page would. Pausing through
// -togglePlayPauseForTab: silences the tab (|audible| NO) and resuming
// restores it, as real audio would.
- (void)setMediaForTab:(XNTab*)tab
               audible:(BOOL)audible
                 muted:(BOOL)muted
              playback:(XNMediaPlaybackState)playback;
// How many times the media buttons ran their commands.
@property(nonatomic, readonly) NSInteger toggleMuteCount;
@property(nonatomic, readonly) NSInteger togglePlayPauseCount;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_STANDALONE_XN_MOCK_ENGINE_H_
