// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The panes of Xenon's Settings window, in toolbar order. General, Appearance,
// Links (the Pathfinder editor) and Advanced are real; Profiles and Shortcuts
// are placeholders with their final structure (a later phase fills them).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANES_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANES_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"

@class XNPathfinderSettingsView;

NS_ASSUME_NONNULL_BEGIN

// Sidebar, peek, archive.
@interface XNGeneralPane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSSwitch* sidebarSwitch;
@property(nonatomic, readonly, nullable) NSSwitch* peekSwitch;
@property(nonatomic, readonly, nullable) NSPopUpButton* archivePopup;
@end

// Colour scheme, and the Spaces list (rename, add).
@interface XNAppearancePane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSPopUpButton* schemePopup;
@property(nonatomic, readonly) NSArray<NSTextField*>* spaceNameFields;
@property(nonatomic, readonly, nullable) NSButton* addSpaceButton;
@end

// Placeholder: the list of profiles (phase C).
@interface XNProfilesPane : XNSettingsPaneBase
@end

// The existing Pathfinder editor, moved as-is (phase D wires the profile
// picker).
@interface XNLinksPane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) XNPathfinderSettingsView* pathfinderView;
@end

// Placeholder: the shortcut editor (phase E); shows today's fixed list.
@interface XNShortcutsPane : XNSettingsPaneBase
@end

// Chromium Settings / Privacy buttons, developer options, reset, data folder.
@interface XNAdvancedPane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSButton* chromiumSettingsButton;
@property(nonatomic, readonly, nullable) NSButton* chromiumPrivacyButton;
@property(nonatomic, readonly, nullable) NSButton* developerToolsButton;
@property(nonatomic, readonly) NSButton* resetButton;
@property(nonatomic, readonly) NSButton* openDataFolderButton;
// Resets Xenon's settings (sidebar shown, peek on, archive 12 hours, colour
// scheme Match System) without asking. Spaces, tabs, favorites, profiles and
// Pathfinder rules are kept. The button asks first, then calls this.
- (void)resetXenonState;
// The folder the data-folder button opens (nil: none known).
@property(nonatomic, readonly, nullable) NSURL* dataFolderURL;
// Tests: replaces opening the folder in Finder.
@property(nonatomic, copy, nullable) void (^openFolderHandler)(NSURL* url);
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANES_H_
