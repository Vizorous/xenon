// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The panes of Xenon's Settings window, in toolbar order. General, Appearance,
// Profiles, Links (the Pathfinder editor) and Advanced are real; Shortcuts is
// a placeholder with its final structure (a later phase fills it).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANES_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANES_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"

@class XNPathfinderSettingsView;

NS_ASSUME_NONNULL_BEGIN

// Sidebar and peek (browser-wide; per-profile settings are in Profiles).
@interface XNGeneralPane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSSwitch* sidebarSwitch;
@property(nonatomic, readonly, nullable) NSSwitch* peekSwitch;
@end

// Colour scheme, and the Spaces list (rename, add).
@interface XNAppearancePane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSPopUpButton* schemePopup;
@property(nonatomic, readonly) NSArray<NSTextField*>* spaceNameFields;
@property(nonatomic, readonly, nullable) NSButton* addSpaceButton;
@end

// Profiles (xn_settings_profiles.mm): the list of profiles ("Your
// Profiles": name and "N Space(s)"; add, remove, rename) and, for the
// selected one, its own settings (search engine and suggestions, archive
// time, download folder) and "Your Data and Settings" links that open its
// chrome://settings pages in its Space. Everything here is per profile and
// written to the selected profile (loaded first when needed); a failure shows
// in |errorLabel|.
@interface XNProfilesPane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSTableView* profileTable;
// The profiles the list shows (the model's, refreshed on every change).
@property(nonatomic, readonly) NSArray<XNProfileInfo*>* shownProfiles;
@property(nonatomic, readonly, nullable) NSString* selectedProfileID;
- (void)selectProfileWithID:(NSString*)profileID;
@property(nonatomic, readonly, nullable) NSButton* addButton;
@property(nonatomic, readonly, nullable) NSButton* removeButton;
@property(nonatomic, readonly, nullable) NSButton* renameButton;
// Right column (the selected profile).
@property(nonatomic, readonly, nullable) NSTextField* profileTitleLabel;
@property(nonatomic, readonly, nullable) NSPopUpButton* searchEnginePopup;
@property(nonatomic, readonly, nullable) NSButton* searchSettingsButton;
@property(nonatomic, readonly, nullable) NSSwitch* suggestSwitch;
@property(nonatomic, readonly, nullable) NSPopUpButton* archivePopup;
@property(nonatomic, readonly, nullable) NSTextField* downloadPathLabel;
@property(nonatomic, readonly, nullable) NSButton* downloadChooseButton;
// Red inline error (hidden when there is none).
@property(nonatomic, readonly, nullable) NSTextField* errorLabel;
// "Your Data and Settings": Privacy and Security, Passwords, Credit Cards,
// Notifications, Clear Browsing Data (in that order).
@property(nonatomic, readonly) NSArray<NSButton*>* dataRows;
// The settings shown on the right (nil while loading or after an error).
@property(nonatomic, readonly, nullable) XNProfileSettings* shownSettings;
@property(nonatomic, readonly, getter=isLoadingSettings) BOOL loadingSettings;
// The add / rename / remove sheet while it is up, and its fields.
@property(nonatomic, readonly, nullable) NSAlert* activeAlert;
@property(nonatomic, readonly, nullable) NSTextField* sheetNameField;
@property(nonatomic, readonly, nullable) NSTextField* sheetEmojiField;
// The confirmed actions (the sheets call these; tests too).
- (void)addProfileNamed:(NSString*)name emoji:(nullable NSString*)emoji;
- (void)removeSelectedProfile;
- (void)renameSelectedProfileTo:(NSString*)name;
// Tests: replaces the folder panel ("Choose…"); returns a path or nil.
@property(nonatomic, copy, nullable) NSString* _Nullable (^chooseFolderHandler)(void);
@end

// The Pathfinder editor (global: shared by all profiles). Its profile picker
// lists the window model's profiles.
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
