// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Arc-style floating command bar: a Liquid Glass panel over the web contents
// with a search field, a dictation button and exactly six suggestions.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_COMMAND_BAR_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_COMMAND_BAR_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol XNBrowserModelProtocol;
@class XNTab;
@class XNEdgeFadeTextField;

typedef NS_ENUM(NSInteger, XNCommandBarMode) {
  XNCommandBarModeNewTab,      // Enter opens a new tab (Cmd+T).
  XNCommandBarModeCurrentTab,  // Enter navigates the current tab (Cmd+L).
};

typedef NS_ENUM(NSInteger, XNSuggestionKind) {
  XNSuggestionKindTyped,      // The typed text: URL or search.
  XNSuggestionKindSwitchTab,  // Select an existing tab / favorite.
  XNSuggestionKindHistory,
  XNSuggestionKindSite,       // Canned popular site.
  XNSuggestionKindSearch,
  XNSuggestionKindCommand,    // An action (Delete Space…): runs |commandName|.
};

// What a row shows as its icon (set by the row; test hook).
typedef NS_ENUM(NSInteger, XNSuggestionIconKind) {
  XNSuggestionIconNone,
  XNSuggestionIconFavicon,  // The page's real favicon.
  XNSuggestionIconSymbol,   // SF Symbol, see |iconSymbol|.
  XNSuggestionIconSwatch,   // Mock-only colour swatch.
};

@interface XNSuggestion : NSObject
@property(nonatomic) XNSuggestionIconKind iconKind;
@property(nonatomic, copy, nullable) NSString* iconSymbol;
@property(nonatomic) XNSuggestionKind kind;
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* subtitle;
// What to navigate to (URL or search text); nil for tab switches.
@property(nonatomic, copy, nullable) NSString* input;
@property(nonatomic, strong, nullable) XNTab* tab;
@property(nonatomic, copy, nullable) NSString* symbol;
// XNSuggestionKindCommand: the action's name ("deleteSpace").
@property(nonatomic, copy, nullable) NSString* commandName;
@property(nonatomic, strong, nullable) NSColor* swatch;
// Real autocomplete (Chromium): ranges (NSRange values) of |title| /
// |subtitle| that matched the typed text, drawn emphasised.
@property(nonatomic, copy, nullable) NSArray<NSValue*>* titleMatches;
@property(nonatomic, copy, nullable) NSArray<NSValue*>* subtitleMatches;
// Index of the match in the session that produced it; -1 for mock rows.
@property(nonatomic) NSInteger matchIndex;
@end

// A live autocomplete query, provided by the model (Chromium: the omnibox's
// AutocompleteController). The command bar starts it on every edit and shows
// whatever it publishes; models without one get Xenon's mock suggestions.
@protocol XNAutocompleteSession <NSObject>
// Main thread. |suggestions| has at most kXNCommandBarRowCount rows;
// |inlineAutocompletion| is the text to append (selected) after the typed
// text when the default (first) row completes it, else nil.
@property(nonatomic, copy, nullable) void (^onUpdate)
    (NSArray<XNSuggestion*>* suggestions, NSString* _Nullable inlineAutocompletion);
// Starts (or restarts) a query for |text|. Publishes synchronously at least
// once, then again as asynchronous providers answer.
- (void)startWithText:(NSString*)text
                   newTab:(BOOL)newTab
    preventInlineAutocomplete:(BOOL)preventInline;
// Cancels the query: no more updates. Safe to call repeatedly.
- (void)stop;
// Opens |suggestion| (one of the last published rows): navigates the current
// tab, or a new tab when |newTab|; switch-to-tab rows select the open tab.
- (void)openSuggestion:(XNSuggestion*)suggestion newTab:(BOOL)newTab;
// Test hooks.
@property(nonatomic, readonly) BOOL stopped;
@property(nonatomic, readonly) BOOL done;  // No provider still running.
@end

extern const NSInteger kXNCommandBarRowCount;  // 6

@interface XNCommandBar : NSView
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
// Only the views: a bar built ahead of time (the window controller keeps one
// hidden so Cmd+T just shows it). -prepareSession before presenting it.
- (instancetype)initDeferringSessionWithModel:(id<XNBrowserModelProtocol>)model;
// Starts the model's autocomplete session (once; -initWithModel: does).
- (void)prepareSession;
// The Space the bar works on; a spare follows the window's Space switches
// (settable until -prepareSession).
@property(nonatomic, weak, nullable) id<XNBrowserModelProtocol> model;
@property(nonatomic) XNCommandBarMode mode;
// Called when the bar wants to go away (Esc, after a commit); the window
// controller also dismisses it for a press outside |panel|.
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
// A command row was chosen (its |commandName|); the bar dismisses itself.
@property(nonatomic, copy, nullable) void (^onCommand)(NSString* name);
// The frame (in this view's coordinates) the panel centres over.
@property(nonatomic) NSRect contentRect;

// Shows the panel: prefills the field, focuses it and animates in
// (scale 0.96 -> 1, alpha 0 -> 1, 0.2s ease-out).
- (void)presentWithText:(NSString*)text;
// Animates out (0.15s) and removes the view.
- (void)dismissAnimated;

// Recomputed suggestions (always kXNCommandBarRowCount).
@property(nonatomic, readonly) NSArray<XNSuggestion*>* suggestions;
@property(nonatomic, readonly) NSInteger selectedIndex;
@property(nonatomic, copy) NSString* queryText;
- (void)selectSuggestionAtIndex:(NSInteger)index;
- (void)moveSelectionBy:(NSInteger)delta;
- (void)activateSelection;
- (void)activateSuggestionAtIndex:(NSInteger)index;

// Dictation.
@property(nonatomic, readonly) BOOL listening;
@property(nonatomic, readonly) NSView* micButton;
- (void)toggleDictation:(nullable id)sender;
// Test-only: skip the real startDictation: and only toggle the visual state.
@property(class, nonatomic) BOOL suppressDictationForTesting;

// Test hooks.
@property(nonatomic, readonly) NSView* panel;
@property(nonatomic, readonly) XNEdgeFadeTextField* field;
// The active Space's colour: tints the selected row and the text selection
// (nil: the neutral look).
@property(nonatomic, strong, nullable) NSColor* spaceColor;
@property(nonatomic, readonly) NSArray<NSView*>* rowViews;
// The model's autocomplete session while the bar is up (nil for the mock and
// after dismissal).
@property(nonatomic, readonly, nullable) id<XNAutocompleteSession> autocompleteSession;
// Animation targets of the last present / dismiss, and what is on screen now.
@property(nonatomic, readonly) CGFloat targetScale;
@property(nonatomic, readonly) CGFloat targetAlpha;
@property(nonatomic, readonly) CGFloat shownScale;
@property(nonatomic, readonly) CGFloat shownAlpha;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_COMMAND_BAR_H_
