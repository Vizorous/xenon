// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// One pane of Xenon's Settings window (a toolbar tab: General, Appearance,
// Profiles, Links, Shortcuts, Advanced). The window shows one pane at a time,
// cross-fades between them and resizes its height to |fittingHeight| (the
// width is fixed at |kXNSettingsPaneWidth|). Later phases fill the placeholder
// panes by overriding -buildView in their own XNSettingsPaneBase subclass.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANE_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"

@protocol XNBrowserModelProtocol;

NS_ASSUME_NONNULL_BEGIN

// Fixed content width of every pane, in points.
extern const CGFloat kXNSettingsPaneWidth;

@protocol XNSettingsPane <NSObject>
// Stable id (toolbar item identifier): "general", "appearance", "profiles",
// "links", "shortcuts", "advanced".
@property(nonatomic, readonly, copy) NSString* identifier;
// The toolbar label and the window title while the pane is shown.
@property(nonatomic, readonly, copy) NSString* title;
// SF Symbol name of the toolbar icon.
@property(nonatomic, readonly, copy) NSString* symbolName;
// The pane's content, built on first use. Laid out with Auto Layout at
// |kXNSettingsPaneWidth| wide.
@property(nonatomic, readonly) NSView* view;
// The height the window's content area needs to show |view| fully.
@property(nonatomic, readonly) CGFloat fittingHeight;
// The pane is about to be shown / has been hidden (it may refresh its data).
- (void)willShow;
- (void)didHide;
@end

// Base class: lazy view via -buildView, fitting height from Auto Layout (or
// |fixedHeight|), and the data a pane may edit.
@interface XNSettingsPaneBase : NSObject <XNSettingsPane>
- (instancetype)initWithIdentifier:(NSString*)identifier
                             title:(NSString*)title
                        symbolName:(NSString*)symbolName NS_DESIGNATED_INITIALIZER;
// Subclasses override -init and call the designated initializer.
- (instancetype)init;
// Set by the window before each show.
@property(nonatomic, weak, nullable) id<XNBrowserModelProtocol> model;
@property(nonatomic, strong, nullable) XNPathfinderStore* store;
// The window the pane is in (nil while hidden); for sheets and alerts.
@property(nonatomic, weak, nullable) NSWindow* hostWindow;
// > 0: the pane's height, instead of the Auto Layout fitting height (panes
// with a flexible table).
@property(nonatomic) CGFloat fixedHeight;
// Subclasses build their content here (called once per -invalidate).
- (NSView*)buildView;
// Drops the built view so the next |view| access rebuilds it from the model.
- (void)invalidate;
@property(nonatomic, readonly) BOOL viewLoaded;
@end

// A responder that records key presses (the Shortcuts pane's recorder). While
// it is the Settings window's first responder the window offers it every key
// equivalent first (Cmd+1...6, Cmd+W and the menus never see a key being
// recorded). Returns YES when it took the event.
@protocol XNSettingsKeyCapturing <NSObject>
- (BOOL)xn_captureKeyEvent:(NSEvent*)event;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANE_H_
