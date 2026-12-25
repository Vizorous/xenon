// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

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
// Install card: more about this permission (a list of sites), under it.
@property(nonatomic, copy, nullable) NSString* detail;
@end

// One button of a page-embedded (permission element) prompt.
@interface XNPermissionChoice : NSObject
+ (instancetype)choiceWithTitle:(NSString*)title handler:(void (^)(void))handler;
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy, nullable) void (^handler)(void);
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

// Page-embedded permission element (<usermedia>, <geolocation>) prompts, as
// Chromium's EmbeddedPermissionPrompt: modal over the page (a scrim whose
// click dismisses), anchored at the element when its rect is known.
@property(nonatomic) BOOL elementAnchored;
// The buttons, top to bottom, full width; the first is the Return default.
// When set, allow / allowOnce / block are not used.
@property(nonatomic, copy, nullable) NSArray<XNPermissionChoice*>* choices;
// A spinner instead of the badge's symbol (waiting for the macOS prompt).
@property(nonatomic) BOOL showsProgress;
@property(nonatomic, copy, nullable) NSString* badgeSymbol;  // nil: the line's
// The element's rect in screen coordinates, asked on every reposition;
// NSZeroRect (or no block): Xenon's usual place under the lock.
@property(nonatomic, copy, nullable) NSRect (^anchorRectInScreen)(void);
@property(nonatomic, copy, nullable) void (^onScrimClick)(void);

// A tab-modal question over its page (external protocol "Open <App>?"),
// shown with -showPageModal:: |blockTitle| is Cancel and the Return default,
// |allowTitle| is not; no close X (Esc is Cancel); the one line's text is the
// message, shown whole. anchorRectInScreen is the page's rect.
@property(nonatomic) BOOL pageModal;
// A checkbox above the buttons (nil: none); its state lands in
// |checkboxChecked|, unchecked unless set.
@property(nonatomic, copy, nullable) NSString* checkboxTitle;
@property(nonatomic) BOOL checkboxChecked;
// The badge as a picture (the app's icon) instead of a symbol.
@property(nonatomic, strong, nullable) NSImage* badgeImage;
// Asked before onAllow: NO ignores the click or key (input protection).
@property(nonatomic, copy, nullable) BOOL (^canAllow)(void);

// The extension install card (a page modal, centred over a dimmed page): the
// app's icon <- |badgeImage|, the title, the permissions as a bulleted list
// under |listHeading|, and Cancel (esc) / |allowTitle| (Return).
@property(nonatomic) BOOL installCard;
@property(nonatomic, copy, nullable) NSString* listHeading;
@end

// The dimmed layer over the page while an element-anchored prompt is up. It
// takes every click on the page; a mouse down calls |onClick|.
@interface XNPermissionScrimView : NSView
@property(nonatomic, copy, nullable) void (^onClick)(void);
@end

// The Liquid Glass popover under the lock: title, one line per permission,
// Allow / Allow this time / Block (or the prompt's choices), close X
// (= dismiss). Esc dismisses.
@interface XNPermissionPromptView : XNDialogBubbleView
- (instancetype)initWithPrompt:(XNPermissionPrompt*)prompt;
@property(nonatomic, readonly) XNPermissionPrompt* prompt;
// The Return default (with choices: the first one; nil when there are none).
@property(nonatomic, readonly, nullable) NSButton* allowButton;
@property(nonatomic, readonly, nullable) NSButton* allowOnceButton;
@property(nonatomic, readonly, nullable) NSButton* blockButton;
// With choices: one button per choice, in order.
@property(nonatomic, readonly) NSArray<NSButton*>* choiceButtons;
@property(nonatomic, readonly, nullable) NSProgressIndicator* progressIndicator;
@property(nonatomic, readonly) NSButton* closeButton;
@property(nonatomic, readonly, nullable) NSButton* checkbox;
@property(nonatomic, readonly) NSTextField* titleLabel;
@property(nonatomic, readonly) NSArray<NSTextField*>* lineLabels;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_PERMISSION_PROMPT_VIEW_H_
