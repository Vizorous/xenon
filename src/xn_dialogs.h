// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Dialog bubbles and the native controls gallery.
//  - XNSavePasswordBubbleView: Figma 1:206 "Dialog bubble (NSGlassEffectView)"
//  - XNControlsGalleryWindowController: Figma 1:2 "Native controls (AppKit)"

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

NS_ASSUME_NONNULL_BEGIN

// Generic glass dialog bubble: 340pt wide, r=20, 20pt padding, 14pt gap.
@interface XNDialogBubbleView : NSView
- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views;
- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views
                                width:(CGFloat)width;
@property(nonatomic, readonly) NSStackView* stack;
// Short horizontal shake, used to reject invalid input.
- (void)shake;
@end

@interface XNSavePasswordBubbleView : XNDialogBubbleView
- (instancetype)initWithUsername:(NSString*)username
                        password:(NSString*)password;
// Called with YES when saved, NO when cancelled.
@property(nonatomic, copy, nullable) void (^onFinish)(BOOL saved);
@property(nonatomic, readonly) NSView* initialFirstResponder;
@end

// Transparent overlay that hosts a bubble anchored to a view and dismisses
// on outside click or Escape.
@interface XNBubbleOverlayView : NSView
- (instancetype)initWithBubble:(NSView*)bubble;
@property(nonatomic, readonly) NSView* bubble;
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
// Positions the bubble so its top-right sits under |anchorRect| (in the
// overlay's coordinate space).
- (void)anchorBelowRect:(NSRect)anchorRect;
@end

// Accessory view of the "New Space" alert: a 220pt name field and a compact
// emoji field, laid out with plain frames (a stack view without a width
// constraint collapsed the name field to ~20pt). Factored out of the modal so
// tests can check the layout and the result mapping.
@interface XNNewSpaceForm : NSView
- (instancetype)initWithDefaultEmoji:(NSString*)defaultEmoji
                   placeholderName:(NSString*)placeholder;
@property(nonatomic, readonly) NSTextField* nameField;
@property(nonatomic, readonly) NSTextField* emojiField;
// Typed name, or the placeholder when empty.
@property(nonatomic, readonly) NSString* resolvedName;
// First grapheme cluster of the emoji field, or the default when empty.
@property(nonatomic, readonly) NSString* resolvedEmoji;
@end

// Accessory view of the "Customize Space" sheet: name, emoji and a row of
// accent colour swatches (tag = colour index, 0 = none). Clicking a swatch
// selects it and calls |onColorChanged| so the window can apply it live.
@interface XNCustomizeSpaceForm : NSView
- (instancetype)initWithSpace:(XNSpace*)space;
@property(nonatomic, readonly) NSTextField* nameField;
@property(nonatomic, readonly) NSTextField* emojiField;
@property(nonatomic, readonly) NSArray<NSButton*>* swatches;
@property(nonatomic) NSInteger selectedColorIndex;
@property(nonatomic, copy, nullable) void (^onColorChanged)(NSInteger index);
@property(nonatomic, readonly) NSString* resolvedEmoji;
@end

@interface XNControlsGalleryWindowController : NSWindowController
+ (instancetype)sharedController;
@end

// Small native Settings window built from the xn_controls atoms.
@interface XNSettingsWindowController : NSWindowController
+ (instancetype)sharedController;
// Supplied by whoever shows the window (the app delegate), so the window
// needs no dependency on the browser window controller.
@property(nonatomic, copy, nullable) BOOL (^sidebarVisibleProvider)(void);
@property(nonatomic, copy, nullable) void (^onSidebarVisibleChanged)(BOOL visible);
// Auto-archive interval in seconds (0 = never), read when the window is
// shown and written when the popup changes.
@property(nonatomic, copy, nullable) NSTimeInterval (^archiveIntervalProvider)(void);
@property(nonatomic, copy, nullable) void (^onArchiveIntervalChanged)(NSTimeInterval interval);
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_
