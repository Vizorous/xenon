// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The toolbar strip: a Liquid Glass bar (same glass as the sidebar) attached
// to the top of the browsing area. It spans the web contents' width, its top
// corners are concentric with the window and its square bottom edge sits
// flush on the page, so strip + page read as one rounded container. It holds
// back / forward / reload, the omnibox (security icon, URL, pin),
// extension actions, downloads, settings (gear: opens chrome://settings)
// and "more" (3 dots: the browser app menu, XNCreateBrowserAppMenu, plus
// Share, the macOS share menu for the page). The
// sidebar's own gear keeps the Xenon menu.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_TOOLBAR_BUBBLE_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_TOOLBAR_BUBBLE_VIEW_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

NS_ASSUME_NONNULL_BEGIN

@protocol XNBrowserModelProtocol;

// The badge counter on an extension action button: a compact pill (8.5pt
// font) at the icon's bottom-right.
@interface XNExtensionBadgeView : NSView
@property(nonatomic, copy, readonly) NSString* text;
@property(nonatomic, strong, readonly) NSFont* font;
@property(nonatomic, strong, readonly) NSColor* textColor;
@property(nonatomic, strong, readonly) NSColor* fillColor;
@end

// Extension action button (28pt tall, 30pt wide, 19pt icon) with an optional
// badge counter drawn inside its bounds.
@interface XNExtensionButton : XNIconButton
// Nil while the action has no badge text.
@property(nonatomic, readonly, nullable) XNExtensionBadgeView* badgeView;
@end

extern const CGFloat kXNToolbarHeight;  // 36
// Extension actions with a toolbar button (pinned ones, in pin order).
extern const NSUInteger kXNMaxToolbarExtensions;  // 3

// What the toolbar's open popover shows (tests).
typedef NS_ENUM(NSInteger, XNToolbarPopoverKind) {
  XNToolbarPopoverNone,
  XNToolbarPopoverExtensionsMenu,
  XNToolbarPopoverExtension,  // Mock stand-in for an extension popup.
  XNToolbarPopoverDownloads,
  XNToolbarPopoverPageInfo,  // Mock stand-in for Chromium's page info.
};

// The capsule location field inside the strip.
@interface XNOmniboxView : NSView
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
@property(nonatomic) id<XNBrowserModelProtocol> model;
- (void)reload;
- (void)beginEditing;
// Insertion point colour of the inline URL editor (nil: the system's).
@property(nonatomic, strong, nullable) NSColor* caretColor;
// When set, clicking the URL pill calls this instead of editing inline.
@property(nonatomic, copy, nullable) void (^onOpenRequest)(void);
// Called by the security button when the model has no real page info.
@property(nonatomic, copy, nullable) void (^onShowMockPageInfo)(NSView* anchor);
@property(nonatomic, readonly, getter=isEditing) BOOL editing;
// The leading security icon (lock / info / warning); opens page info.
@property(nonatomic, readonly) NSButton* securityButton;
// SF Symbol shown by |securityButton| (tests).
@property(nonatomic, readonly, copy) NSString* securitySymbol;
// Toggles the active tab's pinned state; the trailing button of the pill (also
// anchors bubbles). There is no bookmark star: bookmarking is Cmd+D / the menu.
@property(nonatomic, readonly) NSButton* pinButton;
// Small chip between the lock and the URL for a quiet permission prompt
// ("Notifications blocked"); hidden until set. |handler| runs on click.
@property(nonatomic, readonly) NSButton* permissionChip;
- (void)setPermissionChipWithSymbol:(NSString*)symbol
                               text:(NSString*)text
                            handler:(void (^)(void))handler;
- (void)clearPermissionChip;
@end

@class XNGlassView;

@interface XNToolbarBubbleView : NSView
// The view an NSPopover shows for |view| (20pt padding, sized at |width|);
// the gallery frames the popover tiles with it.
+ (NSView*)popoverHostForContent:(NSView*)view width:(CGFloat)width;
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
// |contentsOnly|: the strip's controls without the glass, taking no clicks:
// the window controller lays one over the real strip's controls to cross-fade
// them to another Space's during a Space slide.
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model contentsOnly:(BOOL)contentsOnly;
@property(nonatomic, readonly, getter=isContentsOnly) BOOL contentsOnly;
// Opacity of the controls only (buttons, omnibox); the glass keeps its own.
@property(nonatomic) CGFloat contentsAlpha;
// Puts |overlay| on the glass, exactly over the controls.
- (void)addContentsOverlay:(NSView*)overlay;
// Setting another model (a Space switch) redraws everything from its store.
@property(nonatomic) id<XNBrowserModelProtocol> model;
@property(nonatomic, readonly) XNOmniboxView* omnibox;
// Radius of the top corners (the web contents' radius).
@property(nonatomic) CGFloat cornerRadius;
// YES while the strip is concealed (fullscreen, not revealed): it takes no
// clicks, they reach what is below it. The window controller sets it.
@property(nonatomic) BOOL clickThrough;
// The strip's glass surface (private windows tint it).
@property(nonatomic, readonly) XNGlassView* glassView;
- (void)reload;

// Extension action buttons currently in the strip (pinned, at most
// kXNMaxToolbarExtensions), and the puzzle (extensions menu) button.
@property(nonatomic, readonly) NSArray<NSButton*>* extensionButtons;
// How many times the extension buttons were rebuilt (unchanged actions: none).
- (NSUInteger)extensionReloadCount;
@property(nonatomic, readonly) NSButton* puzzleButton;
@property(nonatomic, readonly) NSButton* downloadsButton;
// Right-end button: "more" pops up the browser app menu under itself (no
// settings entry: Settings… lives in the app's menu bar menu).
@property(nonatomic, readonly) NSButton* moreButton;
// Receives the Xenon items of the "more" menu (New Space, Toggle Sidebar...);
// the window controller.
@property(nonatomic, weak, nullable) id commandTarget;
// The "more" menu as it would be shown now (tests build it without popping
// it up).
- (NSMenu*)makeAppMenu;
// Shows |menu| under |anchor|. Replaced in tests, since a real menu is modal.
@property(nonatomic, copy, nullable) void (^menuPresenter)(NSMenu* menu, NSView* anchor);
- (void)showAppMenu:(nullable id)sender;
// YES while the downloads button shows its progress ring.
@property(nonatomic, readonly) BOOL downloadsProgressShown;
// YES while the "finished downloads" dot is shown.
@property(nonatomic, readonly) BOOL downloadsBadgeShown;

// The open popover (extensions menu, downloads...), if any.
@property(nonatomic, readonly, nullable) NSPopover* popover;
@property(nonatomic, readonly) XNToolbarPopoverKind popoverKind;
- (void)showExtensionsMenu:(nullable id)sender;
- (void)showDownloads:(nullable id)sender;
// All downloads finished: opens the downloads popover without taking the
// keyboard, and closes it after 5s unless the pointer is over it. Does nothing
// while another popover is open or the button is not on screen.
- (void)showDownloadsAfterCompletion;
- (void)closePopover;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_TOOLBAR_BUBBLE_VIEW_H_
