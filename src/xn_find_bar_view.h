// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_FIND_BAR_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_FIND_BAR_VIEW_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Find-in-page capsule (Liquid Glass): magnifier, text field, "n of m",
// previous / next, close. Pure UI: the owner (the window controller, which
// the Chromium bridge's FindBar drives) supplies the callbacks. No Chromium
// types, so the standalone app hosts it too.
@interface XNFindBarView : NSView
// Every user edit of the text (not -setText:).
@property(nonatomic, copy, nullable) void (^onTextChange)(NSString* text);
// Enter / Shift+Enter / the arrow buttons; YES = forward (next match).
@property(nonatomic, copy, nullable) void (^onNext)(BOOL forward);
// The X button and Esc.
@property(nonatomic, copy, nullable) void (^onClose)(void);

@property(nonatomic, copy) NSString* text;
@property(nonatomic, readonly) NSTextField* textField;
@property(nonatomic, readonly) NSButton* previousButton;
@property(nonatomic, readonly) NSButton* nextButton;
@property(nonatomic, readonly) NSButton* closeButton;

// "n of m". |total| < 0 clears the count; 0 shows "No results". The arrows
// are disabled without a match.
- (void)setActiveOrdinal:(NSInteger)ordinal total:(NSInteger)total;
@property(nonatomic, readonly) NSString* countText;

// Focuses the field with its text selected.
- (void)focusField;
@property(nonatomic, readonly, getter=isFieldFocused) BOOL fieldFocused;

// Fixed size of the capsule.
+ (NSSize)preferredSize;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_FIND_BAR_VIEW_H_
