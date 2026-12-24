// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon's native Settings window (Cmd+, / the gear): a Safari-style
// preferences window. A toolbar of selectable tabs (icon above label,
// NSWindowToolbarStylePreference) picks one pane at a time (General,
// Appearance, Profiles, Links, Shortcuts, Advanced); panes cross-fade and the
// window height follows the pane (top edge fixed, width fixed). The window
// title is the pane's name. It edits the model's Xenon settings and
// Pathfinder's store. The Chromium settings page stays reachable (Advanced >
// "Chromium Settings…"), nothing there was removed.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_WINDOW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_WINDOW_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

@protocol XNBrowserModelProtocol;

NS_ASSUME_NONNULL_BEGIN

// The panes, in toolbar order. The old section ids map onto them: Spaces is
// now part of Appearance, Pathfinder is Links, Privacy is Advanced.
typedef NS_ENUM(NSInteger, XNSettingsSection) {
  XNSettingsSectionGeneral = 0,
  XNSettingsSectionAppearance = 1,
  XNSettingsSectionProfiles = 2,
  XNSettingsSectionLinks = 3,
  XNSettingsSectionShortcuts = 4,
  // Helium's settings, browser-wide (services, privacy, suggestions, crash).
  XNSettingsSectionPrivacy = 5,
  XNSettingsSectionAdvanced = 6,
  // Entry points that do not name a pane (Cmd+, the app menu): the pane shown
  // when the window was last used (General the first time).
  XNSettingsSectionLastUsed = -1,
  // Legacy ids (same panes as above).
  XNSettingsSectionSpaces = XNSettingsSectionAppearance,
  XNSettingsSectionPathfinder = XNSettingsSectionLinks,
};
extern const NSInteger kXNSettingsSectionCount;
NSString* XNSettingsSectionTitle(XNSettingsSection section);
// Toolbar item identifier of |section|'s pane.
NSString* XNSettingsSectionIdentifier(XNSettingsSection section);

// Posted (object: the Advanced pane) after "Reset Xenon state" ran.
extern NSNotificationName const XNSettingsDidResetNotification;

// One row of the rules table: [on] [pattern] [match mode] [profile] [action]
// [duplicate] [delete]. Edits write to the rule and the store at once.
@interface XNPathfinderRuleRowView : NSView
@property(nonatomic, readonly) XNPathfinderRule* rule;
@property(nonatomic, readonly) NSButton* enabledCheckbox;
@property(nonatomic, readonly) NSTextField* patternField;
@property(nonatomic, readonly) NSPopUpButton* modePopup;
@property(nonatomic, readonly) NSPopUpButton* targetPopup;
@property(nonatomic, readonly) NSPopUpButton* actionPopup;
@property(nonatomic, readonly) NSButton* duplicateButton;
@property(nonatomic, readonly) NSButton* deleteButton;
// The pattern is not valid for the mode (shown in red with the reason as the
// tooltip).
@property(nonatomic, readonly, getter=isInvalid) BOOL invalid;
// The "test a URL" field matched this rule.
@property(nonatomic, readonly, getter=isMatchHighlighted) BOOL matchHighlighted;
// The rule points at a profile that is not in the profile list any more: the
// picker shows "Missing profile (name)" with a warning, selected.
@property(nonatomic, readonly, getter=isMissingProfile) BOOL missingProfile;
@end

// The Pathfinder section (the Links pane's content): a "shared by all profiles"
// note, a glass card with the switches and a glass card with the rules table.
// The rule editor's profile picker lists |model|'s profiles (name, colour,
// emoji) and follows XNSpaceStoreDidChangeNotification (add, rename,
// remove); a model without the profiles API (or nil) falls back to the
// store's own provider.
@interface XNPathfinderSettingsView : NSView
- (instancetype)initWithStore:(XNPathfinderStore*)store;
- (instancetype)initWithStore:(XNPathfinderStore*)store
                        model:(nullable id<XNBrowserModelProtocol>)model;
// The profiles the picker offers, in order.
@property(nonatomic, readonly) NSArray<XNPathfinderProfile*>* pickerProfiles;
// "Shared by all profiles" note under the title text.
@property(nonatomic, readonly) NSTextField* scopeLabel;
// "N rules point at a profile that no longer exists" (hidden when none).
@property(nonatomic, readonly) NSTextField* missingProfileBanner;
// The glass cards (switches, rules).
@property(nonatomic, readonly) NSArray<XNGlassView*>* cards;
// Re-reads the profile list now (the model changed).
- (void)reloadProfiles;
@property(nonatomic, readonly) XNPathfinderStore* store;
// Off locks and dims every other control of the pane; the values stay.
@property(nonatomic, readonly) NSSwitch* enabledSwitch;
@property(nonatomic, readonly) NSSwitch* smartCheckSwitch;
@property(nonatomic, readonly) NSTextField* privacyNoticeLabel;
@property(nonatomic, readonly) NSSearchField* searchField;
@property(nonatomic, readonly) NSTableView* tableView;
@property(nonatomic, readonly) NSButton* addButton;
@property(nonatomic, readonly) NSButton* importButton;
@property(nonatomic, readonly) NSButton* exportButton;
@property(nonatomic, readonly) NSTextField* testField;
@property(nonatomic, readonly) NSTextField* testResultLabel;
@property(nonatomic, readonly) NSTextField* emptyLabel;
// The rules the table shows (all of them, or the search matches).
@property(nonatomic, readonly) NSArray<XNPathfinderRule*>* visibleRules;
// Row views currently in the table, top to bottom.
@property(nonatomic, readonly) NSArray<XNPathfinderRuleRowView*>* rowViews;
// Adds a rule (empty pattern, first profile, Ask) at the end and focuses its
// pattern field; returns it.
- (XNPathfinderRule*)addRule;
// Drag-and-drop reorder (row indexes of the unfiltered table; |to| is the
// index the row has afterwards). No-op while searching.
- (void)moveRuleAtRow:(NSInteger)from toRow:(NSInteger)to;
- (void)deleteRuleAtRow:(NSInteger)row;
- (void)duplicateRuleAtRow:(NSInteger)row;
// Re-reads the store (it changed elsewhere).
- (void)reloadRules;
// Evaluates the "test a URL" field now.
- (void)updateTestResult;
@end

@interface XNSettingsWindowController : NSWindowController
+ (instancetype)sharedController;
// The shared controller when it was ever made, else nil (never creates it).
+ (nullable instancetype)existingSharedController;
// The model the window edits (weak), and the Pathfinder store (the shared one
// by default).
@property(nonatomic, weak, nullable) id<XNBrowserModelProtocol> model;
@property(nonatomic, strong) XNPathfinderStore* store;
// Rebuilds the panes for |model|, selects |section|, centres the window on
// |parent| (when it has one) and shows it without activating the app.
- (void)showForModel:(nullable id<XNBrowserModelProtocol>)model
             section:(XNSettingsSection)section
      relativeToWindow:(nullable NSWindow*)parent;
// |gone|'s window or Space is going away: when the window edits it, it moves to
// |replacement| (keeping the pane), or closes when there is none.
- (void)modelWillGo:(id<XNBrowserModelProtocol>)gone
        replacement:(nullable id<XNBrowserModelProtocol>)replacement;
@property(nonatomic, readonly) XNSettingsSection currentSection;
// Where the window remembers its position (top-left corner, set when the
// person moves it) and its last pane, across opens and restarts: a plist.
// nil: "Xenon Settings Window.plist" in the model's data folder (Chromium:
// the user data dir), else the app's Application Support folder.
@property(nonatomic, copy, nullable) NSURL* stateFileURL;
// What is stored now (nil: nothing yet): the last pane's identifier and the
// window's top-left corner.
@property(nonatomic, readonly, nullable) NSString* savedPaneIdentifier;
@property(nonatomic, readonly) BOOL hasSavedOrigin;
@property(nonatomic, readonly) NSPoint savedTopLeft;
// Shows a pane: cross-fades and animates the window height (no animation
// while the window is hidden, with |animationsEnabled| off or under Reduce
// Motion).
- (void)selectSection:(XNSettingsSection)section;
- (void)selectPaneWithIdentifier:(NSString*)identifier;
// The panes in toolbar order, and the visible one.
@property(nonatomic, readonly) NSArray<id<XNSettingsPane>>* panes;
@property(nonatomic, readonly) id<XNSettingsPane> currentPane;
// Keyboard: the controls Tab reaches in the visible pane, in reading order
// (top to bottom, left to right), including the controls inside table rows
// (rule rows, shortcut capsules). The window's Tab / Shift-Tab walk this list,
// wrapping around; Tab with nothing focused starts at the first (last) one.
- (NSArray<NSView*>*)keyViewOrder;
// Moves the keyboard focus to the next (|delta| > 0) or previous control of
// |keyViewOrder| after |from| (nil: the current focus). Returns it.
- (nullable NSView*)moveKeyFocusFrom:(nullable NSView*)from delta:(NSInteger)delta;
// Moves the selection by |delta| panes (arrow keys), no wrap-around.
- (void)selectPaneByOffset:(NSInteger)delta;
// NO: no cross-fade and no height animation (tests). Default YES; Reduce
// Motion also turns them off.
@property(nonatomic) BOOL animationsEnabled;
// YES while a cross-fade or height animation is still running.
@property(nonatomic, readonly) BOOL transitionRunning;
// The glass behind the pane.
@property(nonatomic, readonly) XNGlassView* glassView;
// The visible pane's view (nil before the first show).
@property(nonatomic, readonly, nullable) NSView* sectionView;
// The scroll view holding the pane, and the view that holds it (tests).
@property(nonatomic, readonly, nullable) NSScrollView* sectionScrollView;
@property(nonatomic, readonly, nullable) NSView* paneHostView;
@property(nonatomic, readonly, nullable) XNPathfinderSettingsView* pathfinderView;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_WINDOW_H_
