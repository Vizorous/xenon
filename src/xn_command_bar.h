// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Arc-style floating command bar: a Liquid Glass panel over the web contents
// with a search field, a dictation button and exactly six suggestions.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_COMMAND_BAR_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_COMMAND_BAR_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol XNBrowserModelProtocol;
@class XNTab;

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
@property(nonatomic, strong, nullable) NSColor* swatch;
@end

extern const NSInteger kXNCommandBarRowCount;  // 6

@interface XNCommandBar : NSView
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
@property(nonatomic) XNCommandBarMode mode;
// Called when the bar wants to go away (Esc, click outside, after a commit).
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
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
@property(nonatomic, readonly) NSTextField* field;
@property(nonatomic, readonly) NSArray<NSView*>* rowViews;
// Animation targets of the last present / dismiss, and what is on screen now.
@property(nonatomic, readonly) CGFloat targetScale;
@property(nonatomic, readonly) CGFloat targetAlpha;
@property(nonatomic, readonly) CGFloat shownScale;
@property(nonatomic, readonly) CGFloat shownAlpha;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_COMMAND_BAR_H_
