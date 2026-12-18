// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The panes of Xenon's Settings window, in toolbar order: General, Appearance,
// Profiles, Links (the Pathfinder editor), Shortcuts, Privacy (Helium's
// settings, browser-wide) and Advanced.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANES_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_PANES_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"

@class XNPathfinderSettingsView;

NS_ASSUME_NONNULL_BEGIN

// Default browser, startup, sidebar and peek (browser-wide; per-profile
// settings are in Profiles).
@interface XNGeneralPane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSSwitch* sidebarSwitch;
@property(nonatomic, readonly, nullable) NSSwitch* peekSwitch;
// "Xenon is your default browser" / "...is not..." (the check may still be
// running: "Checking...").
@property(nonatomic, readonly, nullable) NSTextField* defaultBrowserLabel;
// "Make Default" (off while Xenon is the default).
@property(nonatomic, readonly, nullable) NSButton* makeDefaultButton;
// "Open a new tab" / "Continue where you left off" (plus a read-only third
// entry when pages are set in Chromium Settings).
@property(nonatomic, readonly, nullable) NSPopUpButton* startupPopup;
// "Set by your administrator" (hidden unless the startup setting is managed).
@property(nonatomic, readonly, nullable) NSTextField* startupManagedLabel;
@end

// Colour scheme, and the Spaces list (rename, add).
@interface XNAppearancePane : XNSettingsPaneBase
@property(nonatomic, readonly, nullable) NSPopUpButton* schemePopup;
@property(nonatomic, readonly) NSArray<NSTextField*>* spaceNameFields;
// Per Space (same order as the model): pattern style popup and intensity.
// No Shuffle here (a new random pattern is Customize Space's job).
@property(nonatomic, readonly) NSArray<NSPopUpButton*>* spaceStylePopups;
@property(nonatomic, readonly) NSArray<NSSlider*>* spaceIntensitySliders;
@property(nonatomic, readonly, nullable) NSButton* addSpaceButton;
// Reorder (one per Space row, in order): move the Space up / down the list.
@property(nonatomic, readonly) NSArray<NSButton*>* spaceMoveUpButtons;
@property(nonatomic, readonly) NSArray<NSButton*>* spaceMoveDownButtons;
@end

// Profiles (xn_settings_profiles.mm): the list of profiles ("Your
// Profiles": name and "N Space(s)"; add, remove, rename) and, for the
// selected one, its own settings (search engine and suggestions, archive
// time, download folder) and "Your Data and Settings" links that open its
// chrome://settings pages in its Space. Everything here is per profile and
// written to the selected profile (loaded first when needed); a failure shows
// in |errorLabel|.
// The Remove Profile confirmation text: what is erased (the profile and its
// Space).
NSString* XNRemoveProfileText();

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

// The shortcut editor (xn_settings_shortcuts.mm): a glass card with the search
// field and its "Search by Keys" button (record a combination to find its
// command), the Name / Shortcut / Both control and the grouped
// list (row: name, priority toggle for combos pages use, key capsule); an
// explainer card with Reset All Shortcuts and a "…" menu (export, import,
// restore a category). Bindings live in |shortcutStore| (default: the shared
// store); conflicts show in |warningLabel|.
@interface XNShortcutsPane : XNSettingsPaneBase
// nil: XNShortcutStore.shared.
@property(nonatomic, strong, null_resettable) XNShortcutStore* shortcutStore;
@property(nonatomic, readonly, nullable) NSSearchField* searchField;
@property(nonatomic, readonly, nullable) NSButton* recordSearchButton;
@property(nonatomic, readonly, nullable) NSSegmentedControl* modeControl;
@property(nonatomic, readonly, nullable) NSTableView* tableView;
// What the list shows now (after the search).
@property(nonatomic, readonly) NSArray<XNShortcutSection*>* shownSections;
// "No shortcuts match" (hidden while there are rows).
@property(nonatomic, readonly, nullable) NSTextField* emptyLabel;
// Inline conflict / refusal / import message (hidden when empty).
@property(nonatomic, readonly, nullable) NSTextField* warningLabel;
// The cheat sheet while it is up, and its rows ("name<TAB>keys").
@property(nonatomic, readonly, nullable) NSWindow* essentialsSheet;
@property(nonatomic, readonly) NSArray<NSString*>* essentialsLines;
@property(nonatomic, readonly, nullable) NSButton* resetAllButton;
@property(nonatomic, readonly, nullable) NSButton* moreButton;
@property(nonatomic, readonly, nullable) NSMenu* moreMenu;
// Banner, list card, explainer card.
@property(nonatomic, readonly) NSArray<NSView*>* cards;
// The command whose capsule is recording (nil: none).
@property(nonatomic, readonly, nullable) NSString* recordingCommandID;
@property(nonatomic, readonly, getter=isRecordingSearch) BOOL recordingSearch;

- (void)setSearchText:(NSString*)text mode:(XNShortcutSearchMode)mode;
// The visible row's controls (nil when the row is filtered out).
- (nullable NSButton*)capsuleForCommand:(NSString*)commandID;
- (nullable NSButton*)priorityButtonForCommand:(NSString*)commandID;
- (nullable NSString*)titleForCommand:(NSString*)commandID;
// Recording: a capsule click / the search field's record button. The next
// key press binds (or, for the search, filters); Esc cancels; Delete (no
// modifiers) clears the command's shortcut.
- (void)beginRecordingForCommand:(NSString*)commandID;
- (void)beginRecordingSearch;
// What the recorder does with a key-down (YES: consumed).
- (BOOL)handleRecordingKeyEvent:(NSEvent*)event;
- (void)cancelRecording;
- (void)togglePriorityForCommand:(NSString*)commandID;
- (void)showEssentials:(nullable id)sender;
- (void)closeEssentials;
// The confirmed actions (the button and menu ask first / pick a file).
- (void)resetAllShortcuts;
- (void)restoreCategory:(XNShortcutCategory)category;
- (BOOL)exportShortcutsToURL:(NSURL*)url;
- (BOOL)importShortcutsFromURL:(NSURL*)url;
// Tests: replace the save / open panels (return nil to cancel).
@property(nonatomic, copy, nullable) NSURL* _Nullable (^exportURLHandler)(void);
@property(nonatomic, copy, nullable) NSURL* _Nullable (^importURLHandler)(void);
@end

// Helium's settings, browser-wide (one value for every profile and Space; see
// XNBrowserSettingKey): Helium services and what they may do, privacy
// signals, address bar suggestions, crash reports. This is what Helium's
// onboarding (chrome://setup, never shown in Xenon) and its per-profile
// settings pages offer. Not the automatic update toggle (a later General
// setting).
@interface XNPrivacyPane : XNSettingsPaneBase
// The switch for a boolean key (nil: not built yet, or not a boolean key).
- (nullable NSSwitch*)switchForSetting:(XNBrowserSettingKey)key;
@property(nonatomic, readonly, nullable) NSTextField* servicesInstanceField;
@property(nonatomic, readonly, nullable) NSPopUpButton* crashReportingPopup;
// Every control shows the model's value again (also on
// XNBrowserSettingsDidChangeNotification).
- (void)refreshValues;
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
