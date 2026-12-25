// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Pathfinder: routes links to the right browser profile.
//
// Everything here is Foundation / AppKit-colour only (no Chromium types), so
// the standalone app and its tests exercise it too. The Chromium bridge
// (chromium/xn_chromium_pathfinder.mm) supplies profiles, persistence, link
// opening and the network probe.
//
//   XNPathfinderRule      one routing rule (pattern + mode -> profile, action)
//   XNPathfinderMatcher   pure matching functions (text / wildcard / regex)
//   XNPathfinderStore     rule list + settings, versioned JSON, persistence,
//                         the routing decision (first match wins, guards)
//   XNPathfinderSmartCheck  "Check access across profiles": site rules,
//                         probe classification, per-document cache
//   XNPathfinderSuggestion what the popup shows and what its buttons do

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_PATHFINDER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_PATHFINDER_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Posted (object = the store) after rules or settings changed.
extern NSNotificationName const XNPathfinderStoreDidChangeNotification;
// Current schema version of the stored dictionary.
extern const NSInteger kXNPathfinderSchemaVersion;

typedef NS_ENUM(NSInteger, XNPathfinderMatchMode) {
  // Case-insensitive substring of the full URL (so a prefix works too).
  XNPathfinderMatchModeText = 0,
  // Glob over the URL: * any run, ? one character, anchored, case-insensitive.
  XNPathfinderMatchModeWildcard = 1,
  // Regular expression (NSRegularExpression), searched in the URL.
  XNPathfinderMatchModeRegex = 2,
};

typedef NS_ENUM(NSInteger, XNPathfinderAction) {
  XNPathfinderActionAsk = 0,     // Show the suggestion popup.
  XNPathfinderActionAuto = 1,    // Open in the target at once, with an undo toast.
};

// The rule target "Last active profile": the link stays in the profile it
// opened in, which for a link from another app is the one used last. Such a
// rule never routes or asks, and it wins over the rules below it.
extern NSString* const kXNPathfinderLastActiveProfileID;

#pragma mark Profiles

// One browser profile as Pathfinder sees it (display data only).
@interface XNPathfinderProfile : NSObject
+ (instancetype)profileWithID:(NSString*)identifier
                         name:(NSString*)name
                        glyph:(NSString*)glyph
                        color:(NSColor*)color
                       loaded:(BOOL)loaded;
// Stable id: the profile directory name ("Default", "Profile 2").
@property(nonatomic, copy) NSString* identifier;
@property(nonatomic, copy) NSString* name;
// Avatar glyph: an emoji, else the name's initial.
@property(nonatomic, copy) NSString* glyph;
@property(nonatomic, strong) NSColor* color;
// Whether the profile is loaded in this process (only loaded profiles are
// probed by the smart check unless the user asks for the others).
@property(nonatomic) BOOL loaded;
@end

#pragma mark Rule

@interface XNPathfinderRule : NSObject <NSCopying>
+ (instancetype)ruleWithPattern:(NSString*)pattern
                           mode:(XNPathfinderMatchMode)mode
                  targetProfile:(nullable NSString*)profileID
                         action:(XNPathfinderAction)action;
@property(nonatomic, copy) NSString* identifier;  // UUID.
@property(nonatomic) BOOL enabled;
@property(nonatomic, copy) NSString* pattern;
@property(nonatomic) XNPathfinderMatchMode mode;
// Target profile id, or kXNPathfinderLastActiveProfileID.
@property(nonatomic, copy, nullable) NSString* targetProfileID;
// Display name of the target when the rule was saved (shown if the profile
// is gone).
@property(nonatomic, copy, nullable) NSString* targetProfileName;
// Default Auto (a new rule routes at once, with an undo toast); Ask shows the
// suggestion popup instead. A matching rule always routes: there is no
// per-rule "Always" and no access gate for rules (only the smart check looks
// at whether this profile could open the page).
@property(nonatomic) XNPathfinderAction action;
// nil when the pattern is valid for its mode, else a short reason (empty
// pattern, bad regular expression).
@property(nonatomic, readonly, nullable) NSString* validityError;
@property(nonatomic, readonly) BOOL targetsLastActiveProfile;
- (BOOL)matchesURL:(NSString*)url;
- (NSDictionary*)dictionaryRepresentation;
// nil when |dict| is not a rule (missing pattern). Unknown values fall back
// to defaults (Text mode, Auto). The retired "ignore" action becomes the last
// active profile, which does the same.
+ (nullable instancetype)ruleFromDictionary:(NSDictionary*)dict;
@end

#pragma mark Matcher (pure)

@interface XNPathfinderMatcher : NSObject
+ (BOOL)text:(NSString*)pattern matchesURL:(NSString*)url;
+ (BOOL)wildcard:(NSString*)pattern matchesURL:(NSString*)url;
+ (BOOL)regex:(NSString*)pattern matchesURL:(NSString*)url;
+ (BOOL)pattern:(NSString*)pattern
           mode:(XNPathfinderMatchMode)mode
     matchesURL:(NSString*)url;
// nil = valid. Empty / whitespace-only patterns and bad regexes are errors.
+ (nullable NSString*)errorForPattern:(NSString*)pattern
                                 mode:(XNPathfinderMatchMode)mode;
// Index of the first enabled, valid rule of |rules| matching |url|, or
// NSNotFound.
+ (NSInteger)indexOfFirstRuleIn:(NSArray<XNPathfinderRule*>*)rules
                         forURL:(NSString*)url;
// YES for an http(s) URL with a host (never chrome://, about:, file:, data:,
// javascript:, blob: ...).
+ (BOOL)isRoutableURL:(NSString*)url;
// |url| without its fragment, an empty path made "/"; the form rules match.
+ (NSString*)normalizedURL:(NSString*)url;
@end

#pragma mark Suggestion (what the popup shows)

typedef NS_ENUM(NSInteger, XNPathfinderSuggestionKind) {
  XNPathfinderSuggestionKindAsk,    // "Open in <Profile>?"  [Switch] [Not now]
  XNPathfinderSuggestionKindAuto,   // "Opened in <Profile>"  [Undo]  (toast)
  XNPathfinderSuggestionKindSmart,  // "<Profile> has access" [Switch] [Not now]
};

@interface XNPathfinderSuggestion : NSObject
@property(nonatomic) XNPathfinderSuggestionKind kind;
@property(nonatomic, copy) NSString* url;
@property(nonatomic, copy) NSString* host;  // For "Always for this site".
// The profile the primary button goes to, and the others that qualify (smart
// check lists every profile with access).
@property(nonatomic, strong) XNPathfinderProfile* target;
@property(nonatomic, copy) NSArray<XNPathfinderProfile*>* otherTargets;
// Smart check: show a "Check other profiles" button (unloaded profiles were
// not probed).
@property(nonatomic) BOOL offersCheckOthers;
@property(nonatomic, copy, nullable) void (^onSwitch)(XNPathfinderProfile* profile);
@property(nonatomic, copy, nullable) void (^onNotNow)(void);
@property(nonatomic, copy, nullable) void (^onUndo)(void);
// "Always for this site" / "Don't ask again for this site".
@property(nonatomic, copy, nullable) void (^onAlways)(XNPathfinderProfile* profile);
@property(nonatomic, copy, nullable) void (^onNever)(void);
@property(nonatomic, copy, nullable) void (^onCheckOthers)(void);
@end

#pragma mark Decision

typedef NS_ENUM(NSInteger, XNPathfinderDecisionKind) {
  XNPathfinderDecisionNone,
  XNPathfinderDecisionAsk,
  XNPathfinderDecisionAuto,
};

// A main-frame navigation Pathfinder may route.
@interface XNPathfinderNavigation : NSObject
@property(nonatomic, copy) NSString* url;
@property(nonatomic, copy) NSString* sourceProfileID;
@property(nonatomic) BOOL privateWindow;  // Incognito / guest.
@property(nonatomic) BOOL mainFrame;      // Default YES.
@property(nonatomic) BOOL sameDocument;
// The tab was opened by a Pathfinder route.
@property(nonatomic) BOOL openedByRoute;
// The main-frame response of the navigation. 0 = not known / no response
// (treated as a failure to load, so the gate passes). |finalURL| is the URL
// after redirects (nil = |url|); |title| the page title (nil = not known yet).
@property(nonatomic) NSInteger responseStatus;
@property(nonatomic, copy, nullable) NSString* finalURL;
@property(nonatomic, copy, nullable) NSString* title;
// YES when this profile did NOT load the page normally: status other than
// 200, a redirect to a sign-in page (accounts.google.com), or a 200 whose
// title is an access-error page ("You need access"). The smart check's
// gate (rules do not look at it).
@property(nonatomic, readonly) BOOL hasAccessProblem;
// YES when a 200 response still waits for its title (the caller re-asks at
// the end of the load).
@property(nonatomic, readonly) BOOL awaitingTitle;
@end

@interface XNPathfinderDecision : NSObject
@property(nonatomic) XNPathfinderDecisionKind kind;
@property(nonatomic, strong, nullable) XNPathfinderRule* rule;
@property(nonatomic, strong, nullable) XNPathfinderProfile* target;
// Why nothing happens (tests, logs).
@property(nonatomic, copy) NSString* reason;
@end

#pragma mark Store

@interface XNPathfinderStore : NSObject
// The process-wide store, backed by NSUserDefaults until the host installs
// its own (Chromium: local state).
@property(class, nonatomic, strong) XNPathfinderStore* shared;
// |loader| returns the stored dictionary (nil = none), |saver| writes it.
- (instancetype)initWithLoader:(nullable NSDictionary* (^)(void))loader
                         saver:(nullable void (^)(NSDictionary* dict))saver
    NS_DESIGNATED_INITIALIZER;
- (instancetype)init;  // In memory.
+ (instancetype)userDefaultsStoreWithKey:(NSString*)key;

// Master switch (default YES). Off: nothing routes or asks.
@property(nonatomic) BOOL enabled;
// "Check access across profiles" (default NO; opt-in).
@property(nonatomic) BOOL smartCheckEnabled;
// Routing is always automatic (no global switch: an Auto rule always routes)
// and "Switch" always closes the original tab when it was opened just for the
// link. An Auto route keeps it, so Undo can go back to it. The retired
// "autoRouting" / "closeOriginal" / per-rule "always" keys are dropped on load.

@property(nonatomic, readonly) NSArray<XNPathfinderRule*>* rules;
// Host-supplied profile list (display data; loaded flag).
@property(nonatomic, copy, nullable) NSArray<XNPathfinderProfile*>* (^profilesProvider)(void);
@property(nonatomic, readonly) NSArray<XNPathfinderProfile*>* profiles;
- (nullable XNPathfinderProfile*)profileWithID:(nullable NSString*)identifier;

- (void)addRule:(XNPathfinderRule*)rule;
- (void)insertRule:(XNPathfinderRule*)rule atIndex:(NSInteger)index;
- (void)removeRuleAtIndex:(NSInteger)index;
// |to| is the index the rule has afterwards.
- (void)moveRuleFromIndex:(NSInteger)from toIndex:(NSInteger)to;
// Inserts a copy (new id) after |index|; returns it.
- (nullable XNPathfinderRule*)duplicateRuleAtIndex:(NSInteger)index;
// Call after editing a rule's properties (saves, notifies).
- (void)ruleDidChange:(XNPathfinderRule*)rule;
// "Always for this site": a wildcard rule for |host| (http and https) to
// |profileID|, action Auto (replaces an existing rule for the host). "Don't
// ask again": the same with the last active profile. Both go to the top of the list.
- (XNPathfinderRule*)addSiteRuleForHost:(NSString*)host
                          targetProfile:(nullable NSString*)profileID
                                 action:(XNPathfinderAction)action;

// The routing decision for |navigation|: enabled, not private, main frame,
// not same-document, an http(s) URL, not opened by a route, not recently
// routed (loop guard), first matching rule wins, target exists and is not the
// source profile.
- (XNPathfinderDecision*)decisionForNavigation:(XNPathfinderNavigation*)navigation;
// Loop guard: URLs opened by a route are exempt for |loopGuardSeconds|
// (default 30) in every profile.
- (void)noteRoutedURL:(NSString*)url;
- (BOOL)wasRecentlyRouted:(NSString*)url;
@property(nonatomic) NSTimeInterval loopGuardSeconds;
@property(nonatomic, copy, nullable) NSDate* (^clock)(void);

// Versioned dictionary (also what is persisted) and JSON import / export.
- (NSDictionary*)dictionaryRepresentation;
- (void)loadDictionary:(nullable NSDictionary*)dict;
- (NSData*)exportJSON;
// Appends (|replace| NO) or replaces the rules from |data|; returns the
// number of rules read, -1 on a malformed document.
- (NSInteger)importJSON:(NSData*)data replace:(BOOL)replace;
// Reloads from the loader (another process / window changed it).
- (void)reload;
@end

#pragma mark Smart check

typedef NS_ENUM(NSInteger, XNPathfinderAccess) {
  XNPathfinderAccessUnknown,
  XNPathfinderAccessHasAccess,
  XNPathfinderAccessDenied,       // Signed in, no permission (403).
  XNPathfinderAccessNotSignedIn,  // 401 or a sign-in redirect.
};

// What one profile's GET returned.
@interface XNPathfinderProbeResult : NSObject
+ (instancetype)resultWithStatus:(NSInteger)status
                        finalURL:(nullable NSString*)finalURL
                            body:(nullable NSString*)body;
@property(nonatomic) NSInteger statusCode;  // 0 = network error.
@property(nonatomic, copy, nullable) NSString* finalURL;
// Start of the response body (the title is read from it).
@property(nonatomic, copy, nullable) NSString* body;
@end

@protocol XNPathfinderProber <NSObject>
// GETs |url| with |profile|'s own network context. |completion| runs on the
// main thread.
- (void)probeURL:(NSString*)url
       inProfile:(XNPathfinderProfile*)profile
      completion:(void (^)(XNPathfinderProbeResult* result))completion;
@end

// One site the smart check knows (Google documents today; others can be
// added with +addSiteRule:).
@interface XNPathfinderSiteRule : NSObject
+ (instancetype)ruleWithIdentifier:(NSString*)identifier
                             hosts:(NSArray<NSString*>*)hosts;
@property(nonatomic, copy) NSString* identifier;
@property(nonatomic, copy) NSArray<NSString*>* hosts;  // Lowercase, exact.
- (BOOL)matchesURL:(NSString*)url;
// "docs.google.com/document/d/<id>" style key (the document's identity), or
// the host + path when the URL has no id.
- (NSString*)documentKeyForURL:(NSString*)url;
@end

@interface XNPathfinderSmartCheck : NSObject
// Built-in site rules (Google documents); +addSiteRule: extends the list.
@property(class, nonatomic, readonly) NSArray<XNPathfinderSiteRule*>* siteRules;
+ (void)addSiteRule:(XNPathfinderSiteRule*)rule;
+ (void)resetSiteRules;
+ (nullable XNPathfinderSiteRule*)siteRuleForURL:(NSString*)url;
// The document URL a navigation to |url| is about: |url| itself for a site
// URL, the `continue` target of an accounts.google.com sign-in page, else nil.
+ (nullable NSString*)documentURLForNavigationURL:(NSString*)url;
// Whether a finished navigation looks like an access problem: status 401 /
// 403, a redirect to a sign-in page, or a "You need access" style title.
+ (BOOL)navigationLooksDenied:(NSString*)url
                   statusCode:(NSInteger)status
                        title:(nullable NSString*)title;
+ (BOOL)titleLooksLikeAccessError:(nullable NSString*)title;
+ (nullable NSString*)titleFromHTML:(nullable NSString*)html;
+ (XNPathfinderAccess)classifyProbe:(XNPathfinderProbeResult*)result;

@property(nonatomic, weak, nullable) id<XNPathfinderProber> prober;
@property(nonatomic) NSTimeInterval cacheSeconds;  // Default 300.
@property(nonatomic, copy, nullable) NSDate* (^clock)(void);
// Probes |profiles| (minus |sourceProfileID|; unloaded ones only when
// |includeUnloaded|) for |url|, with the per-document cache, and calls
// |completion| once on the main thread with the profiles that have access and
// the unloaded profiles that were not probed.
- (void)checkURL:(NSString*)url
    sourceProfileID:(NSString*)sourceProfileID
           profiles:(NSArray<XNPathfinderProfile*>*)profiles
    includeUnloaded:(BOOL)includeUnloaded
         completion:(void (^)(NSArray<XNPathfinderProfile*>* withAccess,
                              NSArray<XNPathfinderProfile*>* notChecked))completion;
- (void)clearCache;
@property(nonatomic, readonly) NSInteger probeCount;  // Network probes sent.
@end


#pragma mark Coordinator

@class XNPathfinderCoordinator;

// What the coordinator needs from a browser. |context| is the host's opaque
// token for the tab the navigation happened in (Chromium: a weak WebContents
// holder; standalone tests: a string).
@protocol XNPathfinderHost <NSObject>
// Shows |suggestion| in the window of |context|.
- (void)pathfinder:(XNPathfinderCoordinator*)coordinator
    showSuggestion:(XNPathfinderSuggestion*)suggestion
        forContext:(id)context;
// Opens |url| in a window of |profile| (loading it if needed) and focuses it.
// |closeOriginal|: also close the tab of |context| when it was opened just for
// this link. |completion| gets a block that closes the opened tab again (nil
// when it cannot).
- (void)pathfinder:(XNPathfinderCoordinator*)coordinator
           openURL:(NSString*)url
         inProfile:(XNPathfinderProfile*)profile
        forContext:(id)context
     closeOriginal:(BOOL)closeOriginal
        completion:(void (^)(dispatch_block_t _Nullable undo))completion;
@end

// Turns finished navigations into suggestions and routes (rules first, then
// the smart access check) and runs the popup's callbacks.
@interface XNPathfinderCoordinator : NSObject
- (instancetype)initWithStore:(XNPathfinderStore*)store
                   smartCheck:(XNPathfinderSmartCheck*)smartCheck NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, readonly) XNPathfinderStore* store;
@property(nonatomic, readonly) XNPathfinderSmartCheck* smartCheck;
@property(nonatomic, weak, nullable) id<XNPathfinderHost> host;
// Evaluates |navigation| (call when the main-frame response is known, and again
// at the end of the load for a 200 that still waited for its title; only the
// first call that finds a route acts). Returns the decision (smart checks run
// asynchronously and are reported as None).
- (XNPathfinderDecision*)handleNavigation:(XNPathfinderNavigation*)navigation
                                  context:(id)context;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_PATHFINDER_H_
