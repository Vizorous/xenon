// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_PERMISSION_PROMPT_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_PERMISSION_PROMPT_VIEW_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"

NS_ASSUME_NONNULL_BEGIN

// One requested permission: SF Symbol + text ("Use your camera").
@interface XNPermissionLine : NSObject
+ (instancetype)lineWithSymbol:(NSString*)symbol text:(NSString*)text;
@property(nonatomic, copy) NSString* symbol;
@property(nonatomic, copy) NSString* text;
@end

// Everything the prompt shows, and what the buttons do. No Chromium types:
// the bridge fills it from PermissionPrompt::Delegate, the standalone mock
// from literals.
@interface XNPermissionPrompt : NSObject
@property(nonatomic, copy) NSString* origin;       // "example.com"
@property(nonatomic, copy) NSString* title;        // "example.com wants to"
@property(nonatomic, copy) NSArray<XNPermissionLine*>* lines;
@property(nonatomic, copy) NSString* allowTitle;
@property(nonatomic, copy, nullable) NSString* allowOnceTitle;  // nil: none
@property(nonatomic, copy) NSString* blockTitle;
// Quiet UI: only the chip in the toolbar; clicking it opens the bubble.
@property(nonatomic) BOOL quiet;
@property(nonatomic, copy) NSString* chipText;     // "Notifications blocked"
@property(nonatomic, copy) NSString* chipSymbol;   // "bell.slash"
@property(nonatomic, copy, nullable) void (^onAllow)(void);
@property(nonatomic, copy, nullable) void (^onAllowOnce)(void);
@property(nonatomic, copy, nullable) void (^onBlock)(void);
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
@end

// The Liquid Glass popover under the lock: title, one line per permission,
// Allow / Allow this time / Block, close X (= dismiss). Esc dismisses.
@interface XNPermissionPromptView : XNDialogBubbleView
- (instancetype)initWithPrompt:(XNPermissionPrompt*)prompt;
@property(nonatomic, readonly) XNPermissionPrompt* prompt;
@property(nonatomic, readonly) NSButton* allowButton;
@property(nonatomic, readonly, nullable) NSButton* allowOnceButton;
@property(nonatomic, readonly) NSButton* blockButton;
@property(nonatomic, readonly) NSButton* closeButton;
@property(nonatomic, readonly) NSTextField* titleLabel;
@property(nonatomic, readonly) NSArray<NSTextField*>* lineLabels;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_PERMISSION_PROMPT_VIEW_H_
