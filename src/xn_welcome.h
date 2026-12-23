// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The first-launch welcome: a borderless glass pane in its own window. A
// water drop lands on the screen, the pane forms from its ripples, "Hello
// there!" and the Xenon mark appear, then "Get Started" leads through Privacy
// (with the search engine), Xenon goodies, Import, Style, Apps, Password
// manager, Default browser and the tour. The browser
// window is not on screen meanwhile; the host shows it from |completion|.
//
// No Chromium dependencies. Glass and ripples read what is behind the window
// through Core Animation's private backdrop layer and filters
// (CABackdropLayer, CAFilter displacementMap / chromaticAberrationMap /
// variableBlur / gaussianBlur); see xn_welcome.mm.
//
// The pages: xn_welcome_style.h, xn_welcome_privacy.h, xn_welcome_apps.h,
// xn_welcome_passwords.h, xn_welcome_default.h, xn_welcome_goodies.h
// (+ xn_welcome_search_menu.h).
// Resources (Poppins, the drop sound, logos) come from Welcome/ in the app's
// resources (XNWelcomeResourcePath).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"

@class XNSearchEngineInfo;
@class XNWelcomeRedirect;
@protocol XNBrowserModelProtocol;

NS_ASSUME_NONNULL_BEGIN

// What the person picked. Every page they did not reach keeps the default
// shown on it.
@interface XNWelcomeChoices : NSObject
// YES: they reached the end ("Am I your favorite?" answered). NO: the welcome
// was closed early (Esc on the first view, Cmd+W): only the defaults apply.
@property(nonatomic) BOOL completed;
@property(nonatomic) XNAppearanceChoice appearance;
// The first Space's colours, primary first (1...3).
@property(nonatomic, copy) NSArray<NSColor*>* spaceColors;
// Helium service toggles by Helium pref name ("helium.services.enabled",
// "helium.services.ext_proxy", ...) -> BOOL.
@property(nonatomic, copy) NSDictionary<NSString*, NSNumber*>* heliumServices;
// The welcome's search engine keyword: duckduckgo, google, kagi, startpage,
// brave, ecosia, qwant or bing.
@property(nonatomic, copy) NSString* searchEngine;
// The "Xenon goodies" page. Nil (or empty) until it was passed: the stored
// settings are then left alone. |archiveInterval| and |sidebarPeek| stay nil
// unless the person changed the control.
@property(nonatomic, strong, nullable) NSNumber* pathfinderEnabled;
// Pathfinder's "Check access across profiles" (off by default).
@property(nonatomic, strong, nullable) NSNumber* checkAccessAcrossProfiles;
@property(nonatomic, copy) NSArray<XNWelcomeRedirect*>* redirects;
@property(nonatomic, strong, nullable) NSNumber* archiveInterval;
@property(nonatomic, strong, nullable) NSNumber* sidebarPeek;
// Sites to pin as favorites, in pick order (at most kXNMaxFavorites).
@property(nonatomic, copy) NSArray<NSString*>* appURLs;
// Web Store id of the password manager to install, or nil.
@property(nonatomic, copy, nullable) NSString* passwordManagerExtensionID;
@property(nonatomic) BOOL makeDefaultBrowser;
// How much of a tour (the last page). None unless a track was picked: an early
// close skipped the tour too. The host starts it after the welcome.
@property(nonatomic) XNTourTrack tour;
// The defaults (what a person who presses Continue throughout gets, minus
// apps / password manager / default browser).
+ (instancetype)defaultChoices;
@end

// "Open this site in that Space": what the person typed on the goodies page.
@interface XNWelcomeRedirect : NSObject
+ (instancetype)redirectWithHost:(NSString*)host profileID:(NSString*)profileID;
@property(nonatomic, readonly, copy) NSString* host;  // XNWelcomeRedirectHost.
@property(nonatomic, readonly, copy) NSString* profileID;
@end

// The import steps the host puts in the Welcome's pane (XNWelcomeController's
// onImport). The Welcome sets the view's frame before adding it.
@protocol XNWelcomeImportSteps <NSObject>
// Reading or importing: Esc, Cmd+W and page changes are ignored meanwhile.
@property(nonatomic, readonly) BOOL importing;
// Esc: back one step, or out of the steps from the first one.
- (void)escape;
@end

@interface XNWelcomeController : NSObject
// Centred on |screen| (nil: the main screen). |quiet|: no sound, never
// activates or takes key (tests, background launches).
- (instancetype)initWithScreen:(nullable NSScreen*)screen quiet:(BOOL)quiet;
// Opens the window and starts the drop. |completion| runs once, after the
// window faded out and closed. Cmd+Q quits the app instead.
- (void)showWithCompletion:(void (^)(XNWelcomeChoices* choices))completion;
@property(nonatomic, readonly, nullable) NSWindow* window;
@property(nonatomic, readonly) BOOL finished;

// The browser supplies its importer before showing the welcome. Hosts without
// one skip the import page, which follows the goodies page: it returns the view
// with the import steps, shown in the page's place (nil: nothing to show).
// |searchEngine| is the keyword picked on the search page ("duckduckgo"...), the
// import's fallback for a profile whose old engine cannot be kept. |window| is
// for prompts. Call |closed| when the person leaves the steps: YES after a
// successful result (the Welcome moves on), NO to show the two choices again.
@property(nonatomic, copy, nullable) NSView<XNWelcomeImportSteps>* _Nullable (^onImport)
    (NSWindow* window, NSString* searchEngine, void (^closed)(BOOL imported));

// Tests: the page shown (0 the greeting; the last page is the tour) and,
// once the drop settled, the
// "Get Started" button. -[NSView accessibilityPerformPress] on the page
// buttons drives the flow.
@property(nonatomic, readonly) int page;
@property(nonatomic, readonly) BOOL introComplete;
@property(nonatomic, readonly, nullable) NSView* startButton;
@property(nonatomic, readonly, nullable) NSView* pageView;  // The current page.
// Lab parity: the scripted demo the welcome lab runs with
// --preview-interaction (fixed picks, then finishes by itself).
@property(nonatomic) BOOL previewInteraction;
// Called when the user leaves the Apps page with apps picked (Continue), with
// their page URLs in pick order. The host prefetches their icons
// (-prefetchFaviconsForPageURLs:completion:). Not called for "Skip for now".
@property(nonatomic, copy, nullable) void (^onAppsPicked)(NSArray<NSString*>* urls);
@end

// The host of "github.com", "www.github.com" or a pasted http(s) URL, lower
// case and without "www."; nil for anything else.
NSString* _Nullable XNWelcomeRedirectHost(NSString* input);

// A redirect's Pathfinder pattern (regular expression mode): |host| and its
// subdomains, judged on the URL's host only. The wildcard form Pathfinder's
// "Always for this site" uses also matches text in a path or query.
NSString* XNWelcomeRedirectPattern(NSString* host);

// The welcome's search engine keywords, in the order every engine list uses.
NSArray<NSString*>* XNSearchEngineKeywords(void);

// |engines| in one order for every profile, whatever order they come in: the
// welcome's engines first (XNSearchEngineKeywords), the rest by localized
// case-insensitive name, then keyword.
NSArray<XNSearchEngineInfo*>* XNSortedSearchEngines(NSArray<XNSearchEngineInfo*>* engines);

// Applies |choices| through |model| (the first window's engine), in Xenon's
// model only: the appearance (XNApplyAppearance), the colours of |model|'s
// Space, the Helium services (browser-wide; turning them on records the
// consent), the default search engine of that Space's profile (the welcome's
// pick, DuckDuckGo when the page was skipped), the apps as favorites
// (appended after any there are, never replacing one, while slots are free;
// the shown page stays the shown page) and, when chosen, the default browser
// prompt. The goodies choices are written only when not nil: Pathfinder's
// switches and redirects (Auto rules on top of the list, existing ones kept,
// none added twice, a missing target skipped), the archive time of that
// Space's profile and the sidebar peek. The password manager is left to the host: it needs the extension
// system (chromium/xn_welcome_install.h). xn_welcome_apply.mm.
void XNApplyWelcomeChoices(XNWelcomeChoices* choices, id<XNBrowserModelProtocol> model);

// The engine among |engineIDs| (a profile's XNSearchEngineInfo identifiers,
// Chromium keywords such as "duckduckgo.com" or "search.brave.com") that the
// welcome's keyword |keyword| stands for; nil when none does.
NSString* _Nullable XNWelcomeSearchEngineID(NSString* keyword, NSArray<NSString*>* engineIDs);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_H_
