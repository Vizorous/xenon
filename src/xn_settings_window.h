// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon's native Settings window (Cmd+, / the gear): a glass sidebar of
// sections on the left, the section on the right. It edits the model's Xenon
// settings (sidebar, peek, archive, spaces, appearance) and Pathfinder's
// store. The Chromium settings page stays reachable ("Open Chromium
// Settings…"), nothing there was removed.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_WINDOW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_WINDOW_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

@protocol XNBrowserModelProtocol;

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, XNSettingsSection) {
  XNSettingsSectionGeneral,
  XNSettingsSectionAppearance,
  XNSettingsSectionSpaces,
  XNSettingsSectionPathfinder,
  XNSettingsSectionShortcuts,
  XNSettingsSectionPrivacy,
};
extern const NSInteger kXNSettingsSectionCount;
NSString* XNSettingsSectionTitle(XNSettingsSection section);

// One row of the rules table: [on] [pattern] [match mode] [profile] [action]
// [duplicate] [delete]. Edits write to the rule and the store at once.
@interface XNPathfinderRuleRowView : NSView
@property(nonatomic, readonly) XNPathfinderRule* rule;
@property(nonatomic, readonly) NSButton* enabledCheckbox;
@property(nonatomic, readonly) NSTextField* patternField;
@property(nonatomic, readonly) NSPopUpButton* modePopup;
@property(nonatomic, readonly) NSPopUpButton* targetPopup;
@property(nonatomic, readonly) NSPopUpButton* actionPopup;
@property(nonatomic, readonly) NSButton* alwaysCheckbox;
@property(nonatomic, readonly) NSButton* duplicateButton;
@property(nonatomic, readonly) NSButton* deleteButton;
// The pattern is not valid for the mode (shown in red with the reason as the
// tooltip).
@property(nonatomic, readonly, getter=isInvalid) BOOL invalid;
// The "test a URL" field matched this rule.
@property(nonatomic, readonly, getter=isMatchHighlighted) BOOL matchHighlighted;
@end

// The Pathfinder section.
@interface XNPathfinderSettingsView : NSView
- (instancetype)initWithStore:(XNPathfinderStore*)store;
@property(nonatomic, readonly) XNPathfinderStore* store;
@property(nonatomic, readonly) NSSwitch* enabledSwitch;
@property(nonatomic, readonly) NSSwitch* autoRoutingSwitch;
@property(nonatomic, readonly) NSSwitch* closeOriginalSwitch;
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
// The model the window edits (weak), and the Pathfinder store (the shared one
// by default).
@property(nonatomic, weak, nullable) id<XNBrowserModelProtocol> model;
@property(nonatomic, strong) XNPathfinderStore* store;
// Rebuilds the sections for |model|, selects |section|, centres the window on
// |parent| (when it has one) and shows it without activating the app.
- (void)showForModel:(nullable id<XNBrowserModelProtocol>)model
             section:(XNSettingsSection)section
      relativeToWindow:(nullable NSWindow*)parent;
@property(nonatomic, readonly) XNSettingsSection currentSection;
- (void)selectSection:(XNSettingsSection)section;
// The sidebar list (arrow keys move the selection) and the glass behind it.
@property(nonatomic, readonly) NSTableView* sidebarTable;
@property(nonatomic, readonly) XNGlassView* sidebarGlass;
// The visible section's view (nil before the first show).
@property(nonatomic, readonly, nullable) NSView* sectionView;
@property(nonatomic, readonly, nullable) XNPathfinderSettingsView* pathfinderView;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_WINDOW_H_
