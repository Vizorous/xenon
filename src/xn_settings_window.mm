// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <algorithm>
#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

const NSInteger kXNSettingsSectionCount = 6;

NSString* XNSettingsSectionTitle(XNSettingsSection section) {
  switch (section) {
    case XNSettingsSectionGeneral: return @"General";
    case XNSettingsSectionAppearance: return @"Appearance";
    case XNSettingsSectionSpaces: return @"Spaces";
    case XNSettingsSectionPathfinder: return @"Pathfinder";
    case XNSettingsSectionShortcuts: return @"Shortcuts";
    case XNSettingsSectionPrivacy: return @"Privacy";
  }
  return @"";
}

namespace {

// "Archive inactive tabs after" choices, in seconds (0 = never).
constexpr NSTimeInterval kArchiveChoices[] = {12 * 3600, 24 * 3600, 7 * 86400, 30 * 86400, 0};

NSInteger ArchiveIndexForInterval(NSTimeInterval interval) {
  for (NSUInteger i = 0; i < std::size(kArchiveChoices); ++i) {
    if (kArchiveChoices[i] == interval) {
      return (NSInteger)i;
    }
  }
  return -1;
}

NSString* SectionSymbol(XNSettingsSection s) {
  switch (s) {
    case XNSettingsSectionGeneral: return @"gearshape";
    case XNSettingsSectionAppearance: return @"circle.lefthalf.filled";
    case XNSettingsSectionSpaces: return @"square.grid.2x2";
    case XNSettingsSectionPathfinder: return @"signpost.right.and.left";
    case XNSettingsSectionShortcuts: return @"keyboard";
    case XNSettingsSectionPrivacy: return @"hand.raised";
  }
  return @"gearshape";
}

NSFont* BodyFont() { return [XNTheme fontOfSize:13 weight:NSFontWeightRegular]; }
NSFont* SmallFont() { return [XNTheme fontOfSize:12 weight:NSFontWeightRegular]; }

NSTextField* Body(NSString* text) { return XNLabel(text, BodyFont(), XNTheme.primaryText); }

NSTextField* Note(NSString* text) {
  NSTextField* f = XNLabel(text, SmallFont(), XNTheme.secondaryText);
  f.lineBreakMode = NSLineBreakByWordWrapping;
  f.maximumNumberOfLines = 0;
  f.preferredMaxLayoutWidth = 540;
  [f setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                              forOrientation:NSLayoutConstraintOrientationHorizontal];
  return f;
}

NSTextField* Title(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:22 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

NSStackView* HRow(NSArray<NSView*>* views, CGFloat spacing) {
  NSStackView* s = [NSStackView stackViewWithViews:views];
  s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  s.alignment = NSLayoutAttributeCenterY;
  s.spacing = spacing;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  return s;
}

// "label ............ control".
NSStackView* FormRow(NSString* title, NSView* control) {
  return HRow(@[ Body(title), XNFlexibleSpacer(), control ], 12);
}

NSStackView* VStack(NSArray<NSView*>* views, CGFloat spacing) {
  NSStackView* s = [NSStackView stackViewWithViews:views];
  s.orientation = NSUserInterfaceLayoutOrientationVertical;
  s.alignment = NSLayoutAttributeLeading;
  s.spacing = spacing;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  return s;
}

// Stretches |rows| to the width of |stack| (minus its insets).
void FillWidth(NSStackView* stack, NSArray<NSView*>* rows) {
  for (NSView* v in rows) {
    [v.widthAnchor constraintEqualToAnchor:stack.widthAnchor
                                  constant:-(stack.edgeInsets.left + stack.edgeInsets.right)]
        .active = YES;
  }
}

NSString* ProfileTitle(XNPathfinderProfile* p) {
  return [NSString stringWithFormat:@"%@  %@", p.glyph ?: @"", p.name];
}

NSString* const kRuleDragType = @"net.imput.xenon.pathfinder-rule";

}  // namespace

#pragma mark - Rule row

@interface XNPathfinderRuleRowView () <NSTextFieldDelegate>
- (instancetype)initWithRule:(XNPathfinderRule*)rule store:(XNPathfinderStore*)store;
@property(nonatomic) BOOL matchHighlighted;
@property(nonatomic, copy, nullable) void (^onEdited)(void);
@property(nonatomic, copy, nullable) void (^onDuplicate)(void);
@property(nonatomic, copy, nullable) void (^onDelete)(void);
@end

namespace {
const CGFloat kEnabledW = 22, kModeW = 108, kTargetW = 150, kActionW = 82, kAlwaysW = 40, kIconW = 26;
}

@implementation XNPathfinderRuleRowView {
  XNPathfinderRule* _rule;
  __weak XNPathfinderStore* _store;
  NSButton* _enabled;
  NSTextField* _pattern;
  NSPopUpButton* _mode;
  NSPopUpButton* _target;
  NSPopUpButton* _action;
  NSButton* _always;
  NSButton* _duplicate;
  NSButton* _delete;
  XNBoxView* _highlight;
}

- (instancetype)initWithRule:(XNPathfinderRule*)rule store:(XNPathfinderStore*)store {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 600, 40)])) {
    _rule = rule;
    _store = store;
    _highlight = [[XNBoxView alloc] init];
    _highlight.translatesAutoresizingMaskIntoConstraints = NO;
    _highlight.cornerRadius = 8;
    _highlight.borderWidth = 1.5;
    _highlight.hidden = YES;
    [self addSubview:_highlight];
    XNPinEdges(_highlight, self, NSEdgeInsetsMake(2, 0, 2, 0));

    _enabled = XNCreateCheckbox(@"", rule.enabled, self, @selector(enabledChanged:));
    _enabled.toolTip = @"Enable this rule";
    _enabled.accessibilityLabel = @"Enabled";
    _pattern = [[NSTextField alloc] init];
    _pattern.translatesAutoresizingMaskIntoConstraints = NO;
    _pattern.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    _pattern.placeholderString = @"Pattern";
    _pattern.stringValue = rule.pattern;
    _pattern.delegate = self;
    _pattern.bezelStyle = NSTextFieldRoundedBezel;
    _pattern.accessibilityLabel = @"Pattern";
    _mode = XNCreateCombobox(@[ @"Contains", @"Wildcard", @"Regex" ], rule.mode);
    _mode.target = self;
    _mode.action = @selector(modeChanged:);
    _mode.accessibilityLabel = @"Match mode";
    _target = XNCreateCombobox(@[], -1);
    _target.target = self;
    _target.action = @selector(targetChanged:);
    _target.accessibilityLabel = @"Profile";
    _action = XNCreateCombobox(@[ @"Ask", @"Auto", @"Ignore" ], rule.action);
    _action.target = self;
    _action.action = @selector(actionChanged:);
    _action.accessibilityLabel = @"Action";
    _always = XNCreateCheckbox(@"", rule.alwaysRoute, self, @selector(alwaysChanged:));
    _always.toolTip = @"Always route, even if this profile can open it";
    _always.accessibilityLabel = @"Always route, even if this profile can open it";
    _duplicate = [NSButton buttonWithImage:[XNTheme symbol:@"plus.square.on.square" pointSize:13 weight:NSFontWeightRegular]
                                    target:self
                                    action:@selector(duplicateClicked:)];
    _duplicate.bordered = NO;
    _duplicate.toolTip = @"Duplicate";
    _duplicate.accessibilityLabel = @"Duplicate rule";
    _delete = [NSButton buttonWithImage:[XNTheme symbol:@"trash" pointSize:13 weight:NSFontWeightRegular]
                                 target:self
                                 action:@selector(deleteClicked:)];
    _delete.bordered = NO;
    _delete.toolTip = @"Delete";
    _delete.accessibilityLabel = @"Delete rule";
    for (NSView* v in @[ _enabled, _always, _duplicate, _delete ]) {
      v.translatesAutoresizingMaskIntoConstraints = NO;
    }
    XNActivate(@[
      [_enabled.widthAnchor constraintEqualToConstant:kEnabledW],
      [_mode.widthAnchor constraintEqualToConstant:kModeW],
      [_target.widthAnchor constraintEqualToConstant:kTargetW],
      [_action.widthAnchor constraintEqualToConstant:kActionW],
      [_always.widthAnchor constraintEqualToConstant:kAlwaysW],
      [_duplicate.widthAnchor constraintEqualToConstant:kIconW],
      [_delete.widthAnchor constraintEqualToConstant:kIconW],
    ]);
    NSStackView* row = HRow(@[ _enabled, _pattern, _mode, _target, _action, _always, _duplicate, _delete ], 8);
    [self addSubview:row];
    XNPinEdges(row, self, NSEdgeInsetsMake(0, 6, 0, 6));
    [self reloadTargets];
    [self syncState];
  }
  return self;
}

- (XNPathfinderRule*)rule { return _rule; }
- (NSButton*)enabledCheckbox { return _enabled; }
- (NSTextField*)patternField { return _pattern; }
- (NSPopUpButton*)modePopup { return _mode; }
- (NSPopUpButton*)targetPopup { return _target; }
- (NSPopUpButton*)actionPopup { return _action; }
- (NSButton*)alwaysCheckbox { return _always; }
- (NSButton*)duplicateButton { return _duplicate; }
- (NSButton*)deleteButton { return _delete; }
- (BOOL)isInvalid { return _rule.validityError != nil; }
- (BOOL)isMatchHighlighted { return !_highlight.hidden; }

- (void)setMatchHighlighted:(BOOL)on {
  _highlight.hidden = !on;
  _highlight.borderColor = XNTheme.accent;
  _highlight.fillColor = [XNTheme.accent colorWithAlphaComponent:0.08];
}

- (void)reloadTargets {
  [_target removeAllItems];
  NSArray<XNPathfinderProfile*>* profiles = _store.profiles;
  BOOL found = NO;
  for (XNPathfinderProfile* p in profiles) {
    [_target addItemWithTitle:ProfileTitle(p)];
    _target.lastItem.representedObject = p.identifier;
    found |= [p.identifier isEqualToString:_rule.targetProfileID ?: @""];
  }
  if (_rule.targetProfileID && !found) {
    NSString* name = _rule.targetProfileName ?: _rule.targetProfileID;
    [_target insertItemWithTitle:[NSString stringWithFormat:@"Missing profile (%@)", name] atIndex:0];
    _target.itemArray.firstObject.representedObject = _rule.targetProfileID;
  }
  if (_target.numberOfItems == 0) {
    [_target addItemWithTitle:@"No profiles"];
  }
  for (NSMenuItem* item in _target.itemArray) {
    if ([item.representedObject isEqual:_rule.targetProfileID]) {
      [_target selectItem:item];
    }
  }
}

- (void)syncState {
  NSString* error = _rule.validityError;
  _pattern.textColor = error ? NSColor.systemRedColor : NSColor.labelColor;
  _pattern.toolTip = error;
  _target.enabled = _rule.action != XNPathfinderActionIgnore;
}

- (void)commit {
  [_store ruleDidChange:_rule];
  [self syncState];
  if (_onEdited) {
    _onEdited();
  }
}

- (void)enabledChanged:(NSButton*)sender {
  _rule.enabled = sender.state == NSControlStateValueOn;
  [self commit];
}

- (void)controlTextDidChange:(NSNotification*)note {
  _rule.pattern = _pattern.stringValue;
  [self commit];
}

- (void)alwaysChanged:(NSButton*)sender {
  _rule.alwaysRoute = sender.state == NSControlStateValueOn;
  [self commit];
}

- (void)modeChanged:(NSPopUpButton*)sender {
  _rule.mode = (XNPathfinderMatchMode)sender.indexOfSelectedItem;
  [self commit];
}

- (void)targetChanged:(NSPopUpButton*)sender {
  NSString* id = sender.selectedItem.representedObject;
  if (id) {
    _rule.targetProfileID = id;
    [self commit];
  }
}

- (void)actionChanged:(NSPopUpButton*)sender {
  _rule.action = (XNPathfinderAction)sender.indexOfSelectedItem;
  if (_rule.action != XNPathfinderActionIgnore && !_rule.targetProfileID) {
    _rule.targetProfileID = _store.profiles.firstObject.identifier;
    [self reloadTargets];
  }
  [self commit];
}

- (void)duplicateClicked:(id)sender {
  if (_onDuplicate) _onDuplicate();
}

- (void)deleteClicked:(id)sender {
  if (_onDelete) _onDelete();
}

@end

#pragma mark - Pathfinder section

@interface XNPathfinderSettingsView () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate,
                                       NSTextFieldDelegate>
@end

@implementation XNPathfinderSettingsView {
  XNPathfinderStore* _store;
  NSSwitch* _enabledSwitch;
  NSSwitch* _autoSwitch;
  NSSwitch* _closeSwitch;
  NSSwitch* _smartSwitch;
  NSTextField* _privacyNotice;
  NSSearchField* _search;
  NSTableView* _table;
  NSScrollView* _scroll;
  NSButton* _add;
  NSButton* _import;
  NSButton* _export;
  NSTextField* _testField;
  NSTextField* _testResult;
  NSTextField* _empty;
  NSArray<XNPathfinderRule*>* _visible;
  NSMutableArray<XNPathfinderRuleRowView*>* _rows;
  BOOL _selfChange;
  id _observer;
}

- (instancetype)initWithStore:(XNPathfinderStore*)store {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 640, 560)])) {
    _store = store;
    _rows = [NSMutableArray array];
    [self build];
    __weak XNPathfinderSettingsView* weakSelf = self;
    _observer = [NSNotificationCenter.defaultCenter
        addObserverForName:XNPathfinderStoreDidChangeNotification
                    object:store
                     queue:nil
                usingBlock:^(NSNotification*) {
                  XNPathfinderSettingsView* v = weakSelf;
                  if (v && !v->_selfChange) {
                    [v reloadRules];
                  }
                }];
  }
  return self;
}

- (void)dealloc {
  if (_observer) {
    [NSNotificationCenter.defaultCenter removeObserver:_observer];
  }
}

- (XNPathfinderStore*)store { return _store; }
- (NSSwitch*)enabledSwitch { return _enabledSwitch; }
- (NSSwitch*)autoRoutingSwitch { return _autoSwitch; }
- (NSSwitch*)closeOriginalSwitch { return _closeSwitch; }
- (NSSwitch*)smartCheckSwitch { return _smartSwitch; }
- (NSTextField*)privacyNoticeLabel { return _privacyNotice; }
- (NSSearchField*)searchField { return _search; }
- (NSTableView*)tableView { return _table; }
- (NSButton*)addButton { return _add; }
- (NSButton*)importButton { return _import; }
- (NSButton*)exportButton { return _export; }
- (NSTextField*)testField { return _testField; }
- (NSTextField*)testResultLabel { return _testResult; }
- (NSTextField*)emptyLabel { return _empty; }
- (NSArray<XNPathfinderRule*>*)visibleRules { return _visible; }
- (NSArray<XNPathfinderRuleRowView*>*)rowViews { return _rows; }

- (void)build {
  _enabledSwitch = XNCreateToggle(_store.enabled, self, @selector(switchChanged:));
  _autoSwitch = XNCreateToggle(_store.autoRoutingEnabled, self, @selector(switchChanged:));
  _closeSwitch = XNCreateToggle(_store.closeOriginalTab, self, @selector(switchChanged:));
  _smartSwitch = XNCreateToggle(_store.smartCheckEnabled, self, @selector(switchChanged:));
  _enabledSwitch.accessibilityLabel = @"Enable Pathfinder";
  _autoSwitch.accessibilityLabel = @"Auto routing";
  _closeSwitch.accessibilityLabel = @"Close the original tab";
  _smartSwitch.accessibilityLabel = @"Check access across profiles";

  _privacyNotice = Note(
      @"Privacy: when a Google Docs, Sheets, Slides, Forms or Drive link ends at a sign-in or "
      @"\"You need access\" page, Pathfinder asks your other open profiles whether they can "
      @"open it. For that, the link (without a request body) is sent to Google with each "
      @"profile's own sign-in. No cookies are copied. Off by default.");

  _search = [[NSSearchField alloc] init];
  _search.translatesAutoresizingMaskIntoConstraints = NO;
  _search.placeholderString = @"Search rules";
  _search.delegate = self;
  _search.target = self;
  _search.action = @selector(searchChanged:);
  _search.accessibilityLabel = @"Search rules";
  _add = XNCreateSecondaryButton(@"Add Rule", self, @selector(addRuleClicked:));
  _add.accessibilityLabel = @"Add rule";

  NSTextField* hdr[6];
  NSString* titles[6] = {@"", @"Pattern", @"Match", @"Profile", @"Action", @"Always"};
  for (int i = 0; i < 6; ++i) {
    hdr[i] = XNLabel(titles[i], [XNTheme fontOfSize:11 weight:NSFontWeightMedium], XNTheme.secondaryText);
  }
  XNActivate(@[
    [hdr[0].widthAnchor constraintEqualToConstant:kEnabledW],
    [hdr[2].widthAnchor constraintEqualToConstant:kModeW],
    [hdr[3].widthAnchor constraintEqualToConstant:kTargetW],
    [hdr[4].widthAnchor constraintEqualToConstant:kActionW],
    [hdr[5].widthAnchor constraintEqualToConstant:kAlwaysW],
  ]);
  NSView* tail = [[NSView alloc] init];
  tail.translatesAutoresizingMaskIntoConstraints = NO;
  [tail.widthAnchor constraintEqualToConstant:kIconW * 2 + 8].active = YES;
  NSStackView* header = HRow(@[ hdr[0], hdr[1], hdr[2], hdr[3], hdr[4], hdr[5], tail ], 8);
  header.edgeInsets = NSEdgeInsetsMake(0, 6, 0, 6);

  _table = [[NSTableView alloc] init];
  _table.headerView = nil;
  _table.rowHeight = 40;
  _table.intercellSpacing = NSMakeSize(0, 2);
  _table.backgroundColor = NSColor.clearColor;
  _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  _table.dataSource = self;
  _table.delegate = self;
  _table.allowsEmptySelection = YES;
  _table.style = NSTableViewStylePlain;
  [_table registerForDraggedTypes:@[ kRuleDragType ]];
  _table.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleGap;
  NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"rule"];
  col.resizingMask = NSTableColumnAutoresizingMask;
  [_table addTableColumn:col];
  _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  _table.accessibilityLabel = @"Pathfinder rules";
  _scroll = [[NSScrollView alloc] init];
  _scroll.translatesAutoresizingMaskIntoConstraints = NO;
  _scroll.documentView = _table;
  _scroll.hasVerticalScroller = YES;
  _scroll.drawsBackground = NO;
  _scroll.borderType = NSNoBorder;

  _empty = XNLabel(@"No rules yet. A rule sends links that match it to another profile.",
                   SmallFont(), XNTheme.secondaryText);
  _empty.translatesAutoresizingMaskIntoConstraints = NO;

  _testField = [[NSTextField alloc] init];
  _testField.translatesAutoresizingMaskIntoConstraints = NO;
  _testField.placeholderString = @"Test a URL, e.g. https://docs.google.com/document/d/abc";
  _testField.delegate = self;
  _testField.bezelStyle = NSTextFieldRoundedBezel;
  _testField.accessibilityLabel = @"Test a URL";
  _testResult = XNLabel(@"", SmallFont(), XNTheme.secondaryText);
  _testResult.lineBreakMode = NSLineBreakByTruncatingTail;
  _testResult.accessibilityLabel = @"Test result";

  _import = XNCreateTextButton(@"Import…", self, @selector(importClicked:));
  _export = XNCreateTextButton(@"Export…", self, @selector(exportClicked:));

  NSTextField* title = Title(@"Pathfinder");
  NSTextField* subtitle = Note(@"Send links to the profile they belong to. The first matching rule wins; "
                               @"rules apply to the top-level page only, never in private windows, "
                               @"and only when this profile could not open the page (not a normal "
                               @"200), unless the rule's Always box is ticked.");
  NSStackView* r1 = FormRow(@"Enable Pathfinder", _enabledSwitch);
  NSStackView* r2 = FormRow(@"Auto routing (Auto rules open the link without asking)", _autoSwitch);
  NSStackView* r3 = FormRow(@"Close the original tab after switching, if it was opened for the link", _closeSwitch);
  NSStackView* r4 = FormRow(@"Check access across profiles (Google Docs, Drive…)", _smartSwitch);
  NSStackView* toolbar = HRow(@[ _search, _add ], 8);
  NSStackView* test = HRow(@[ _testField ], 8);
  NSStackView* bottom = HRow(@[ _testResult, XNFlexibleSpacer(), _import, _export ], 8);

  [_scroll.heightAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
  NSStackView* stack = VStack(@[ title, subtitle, r1, r2, r3, r4, _privacyNotice, toolbar, header,
                                 _scroll, test, bottom ], 10);
  stack.edgeInsets = NSEdgeInsetsMake(24, 24, 18, 24);
  [stack setCustomSpacing:4 afterView:title];
  [stack setCustomSpacing:6 afterView:r4];
  [stack setCustomSpacing:4 afterView:toolbar];
  [self addSubview:stack];
  XNPinEdges(stack, self, NSEdgeInsetsZero);
  FillWidth(stack, @[ subtitle, r1, r2, r3, r4, _privacyNotice, toolbar, header, _scroll, test, bottom ]);
  [self addSubview:_empty];
  XNActivate(@[
    [_empty.centerXAnchor constraintEqualToAnchor:_scroll.centerXAnchor],
    [_empty.centerYAnchor constraintEqualToAnchor:_scroll.centerYAnchor],
  ]);
  [self reloadRules];
}

- (void)switchChanged:(NSSwitch*)sender {
  BOOL on = sender.state == NSControlStateValueOn;
  _selfChange = YES;
  if (sender == _enabledSwitch) _store.enabled = on;
  else if (sender == _autoSwitch) _store.autoRoutingEnabled = on;
  else if (sender == _closeSwitch) _store.closeOriginalTab = on;
  else if (sender == _smartSwitch) _store.smartCheckEnabled = on;
  _selfChange = NO;
}

#pragma mark Rules

- (BOOL)filtering {
  return Trim(_search.stringValue).length > 0;
}

static NSString* Trim(NSString* s) {
  return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)reloadRules {
  _enabledSwitch.state = _store.enabled ? NSControlStateValueOn : NSControlStateValueOff;
  _autoSwitch.state = _store.autoRoutingEnabled ? NSControlStateValueOn : NSControlStateValueOff;
  _closeSwitch.state = _store.closeOriginalTab ? NSControlStateValueOn : NSControlStateValueOff;
  _smartSwitch.state = _store.smartCheckEnabled ? NSControlStateValueOn : NSControlStateValueOff;
  NSString* q = Trim(_search.stringValue);
  NSMutableArray* visible = [NSMutableArray array];
  for (XNPathfinderRule* r in _store.rules) {
    if (q.length == 0) {
      [visible addObject:r];
      continue;
    }
    XNPathfinderProfile* p = [_store profileWithID:r.targetProfileID];
    NSString* hay = [NSString stringWithFormat:@"%@ %@", r.pattern, p.name ?: r.targetProfileName ?: @""];
    if ([hay rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound) {
      [visible addObject:r];
    }
  }
  _visible = visible;
  [_rows removeAllObjects];
  [_table reloadData];
  [_table layoutSubtreeIfNeeded];
  for (NSInteger i = 0; i < (NSInteger)visible.count; ++i) {
    NSView* v = [_table viewAtColumn:0 row:i makeIfNecessary:YES];
    if ([v isKindOfClass:XNPathfinderRuleRowView.class]) {
      [_rows addObject:(XNPathfinderRuleRowView*)v];
    }
  }
  _empty.hidden = visible.count > 0;
  _empty.stringValue = [self filtering] ? @"No rules match the search."
                                        : @"No rules yet. A rule sends links that match it to another profile.";
  [self updateTestResult];
}

- (NSInteger)storeIndexForRow:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)_visible.count) {
    return -1;
  }
  return (NSInteger)[_store.rules indexOfObjectIdenticalTo:_visible[(NSUInteger)row]];
}

- (XNPathfinderRule*)addRule {
  XNPathfinderRule* r = [XNPathfinderRule ruleWithPattern:@""
                                                     mode:XNPathfinderMatchModeText
                                            targetProfile:_store.profiles.firstObject.identifier
                                                   action:XNPathfinderActionAsk];
  if ([self filtering]) {
    _search.stringValue = @"";
  }
  [_store addRule:r];  // The store's notification reloads the table.
  [self.window makeFirstResponder:_rows.lastObject.patternField];
  return r;
}

- (void)addRuleClicked:(id)sender {
  [self addRule];
}

- (void)moveRuleAtRow:(NSInteger)from toRow:(NSInteger)to {
  if ([self filtering]) {
    return;
  }
  [_store moveRuleFromIndex:from toIndex:to];
}

- (void)deleteRuleAtRow:(NSInteger)row {
  NSInteger i = [self storeIndexForRow:row];
  if (i >= 0) {
    [_store removeRuleAtIndex:i];
  }
}

- (void)duplicateRuleAtRow:(NSInteger)row {
  NSInteger i = [self storeIndexForRow:row];
  if (i >= 0) {
    [_store duplicateRuleAtIndex:i];
  }
}

#pragma mark Test a URL

- (void)updateTestResult {
  NSString* url = Trim(_testField.stringValue);
  for (XNPathfinderRuleRowView* row in _rows) {
    row.matchHighlighted = NO;
  }
  if (url.length == 0) {
    _testResult.stringValue = @"";
    return;
  }
  if (![XNPathfinderMatcher isRoutableURL:url]) {
    _testResult.stringValue = @"Not a web address (http or https); Pathfinder ignores it.";
    return;
  }
  NSInteger i = [XNPathfinderMatcher indexOfFirstRuleIn:_store.rules forURL:url];
  if (i == NSNotFound) {
    _testResult.stringValue = @"No rule matches.";
    return;
  }
  XNPathfinderRule* rule = _store.rules[(NSUInteger)i];
  XNPathfinderProfile* p = [_store profileWithID:rule.targetProfileID];
  NSString* what;
  switch (rule.action) {
    case XNPathfinderActionIgnore: what = @"ignored (never routed)"; break;
    case XNPathfinderActionAuto:
      what = [NSString stringWithFormat:@"opens in %@ automatically", p.name ?: rule.targetProfileName ?: @"a missing profile"];
      break;
    default:
      what = [NSString stringWithFormat:@"asks to open in %@", p.name ?: rule.targetProfileName ?: @"a missing profile"];
  }
  _testResult.stringValue = [NSString stringWithFormat:@"Rule %ld matches: %@", (long)i + 1, what];
  for (XNPathfinderRuleRowView* row in _rows) {
    if (row.rule == rule) {
      row.matchHighlighted = YES;
    }
  }
}

- (void)controlTextDidChange:(NSNotification*)note {
  if (note.object == _testField) {
    [self updateTestResult];
  } else if (note.object == _search) {
    [self reloadRules];
  }
}

- (void)searchChanged:(id)sender {
  [self reloadRules];
}

#pragma mark Import / export

- (void)exportClicked:(id)sender {
  NSSavePanel* panel = [NSSavePanel savePanel];
  panel.nameFieldStringValue = @"Pathfinder Rules.json";
  panel.allowedContentTypes = @[ UTTypeJSON ];
  XNPathfinderStore* store = _store;
  [panel beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse r) {
                  if (r == NSModalResponseOK && panel.URL) {
                    [store.exportJSON writeToURL:panel.URL atomically:YES];
                  }
                }];
}

- (void)importClicked:(id)sender {
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.allowedContentTypes = @[ UTTypeJSON ];
  XNPathfinderStore* store = _store;
  [panel beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse r) {
                  if (r == NSModalResponseOK && panel.URL) {
                    NSData* data = [NSData dataWithContentsOfURL:panel.URL];
                    [store importJSON:data replace:NO];
                  }
                }];
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
  return (NSInteger)_visible.count;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
  XNPathfinderRule* rule = _visible[(NSUInteger)row];
  XNPathfinderRuleRowView* v = [[XNPathfinderRuleRowView alloc] initWithRule:rule store:_store];
  __weak XNPathfinderSettingsView* weakSelf = self;
  __weak XNPathfinderRule* weakRule = rule;
  v.onEdited = ^{
    XNPathfinderSettingsView* s = weakSelf;
    if (s) {
      [s updateTestResult];
    }
  };
  v.onDuplicate = ^{
    XNPathfinderSettingsView* s = weakSelf;
    NSInteger r = weakRule ? (NSInteger)[s->_visible indexOfObjectIdenticalTo:weakRule] : -1;
    if (s && r >= 0) [s duplicateRuleAtRow:r];
  };
  v.onDelete = ^{
    XNPathfinderSettingsView* s = weakSelf;
    NSInteger r = weakRule ? (NSInteger)[s->_visible indexOfObjectIdenticalTo:weakRule] : -1;
    if (s && r >= 0) [s deleteRuleAtRow:r];
  };
  return v;
}

- (BOOL)tableView:(NSTableView*)tableView shouldSelectRow:(NSInteger)row {
  return NO;
}

- (id<NSPasteboardWriting>)tableView:(NSTableView*)tableView pasteboardWriterForRow:(NSInteger)row {
  if ([self filtering]) {
    return nil;
  }
  NSPasteboardItem* item = [[NSPasteboardItem alloc] init];
  [item setString:[NSString stringWithFormat:@"%ld", (long)row] forType:kRuleDragType];
  return item;
}

- (NSDragOperation)tableView:(NSTableView*)tableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)op {
  if ([self filtering]) {
    return NSDragOperationNone;
  }
  [tableView setDropRow:row dropOperation:NSTableViewDropAbove];
  return NSDragOperationMove;
}

- (BOOL)tableView:(NSTableView*)tableView
       acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)op {
  NSString* s = [info.draggingPasteboard stringForType:kRuleDragType];
  if (!s) {
    return NO;
  }
  NSInteger from = s.integerValue;
  NSInteger to = row > from ? row - 1 : row;  // Dropped "above |row|".
  [self moveRuleAtRow:from toRow:to];
  return YES;
}

@end

#pragma mark - Settings window

@interface XNSettingsWindow : NSWindow
@property(nonatomic, weak) XNSettingsWindowController* owner;
@end

@implementation XNSettingsWindow
- (BOOL)canBecomeKeyWindow { return YES; }
// Cmd+1...6 pick a section, Cmd+W closes.
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  const NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
  if (mods == NSEventModifierFlagCommand && event.charactersIgnoringModifiers.length == 1) {
    unichar c = [event.charactersIgnoringModifiers characterAtIndex:0];
    if (c >= '1' && c < '1' + kXNSettingsSectionCount) {
      [_owner selectSection:(XNSettingsSection)(c - '1')];
      return YES;
    }
    if (c == 'w') {
      [self performClose:nil];
      return YES;
    }
  }
  return [super performKeyEquivalent:event];
}
- (void)cancelOperation:(id)sender {
  [self performClose:nil];
}
@end

@interface XNSettingsWindowController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation XNSettingsWindowController {
  __weak id<XNBrowserModelProtocol> _model;
  XNPathfinderStore* _store;
  NSTableView* _sidebarTable;
  XNGlassView* _glass;
  NSView* _content;
  NSMutableDictionary<NSNumber*, NSView*>* _sections;
  XNSettingsSection _current;
  NSView* _currentView;
  BOOL _selecting;
  // -setStore: was called (tests): keep that store instead of following
  // XNPathfinderStore.shared.
  BOOL _customStore;
  id _modelObserver;
}

+ (instancetype)sharedController {
  static XNSettingsWindowController* controller;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    controller = [[XNSettingsWindowController alloc] init];
  });
  return controller;
}

- (instancetype)init {
  XNSettingsWindow* window = [[XNSettingsWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 920, 640)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskFullSizeContentView
                  backing:NSBackingStoreBuffered
                    defer:YES];
  window.title = @"Settings";
  window.titlebarAppearsTransparent = YES;
  window.releasedWhenClosed = NO;
  window.minSize = NSMakeSize(820, 580);
  window.identifier = @"XenonSettingsWindow";
  if ((self = [super initWithWindow:window])) {
    window.owner = self;
    _sections = [NSMutableDictionary dictionary];
    _store = XNPathfinderStore.shared;
    [self buildChrome];
  }
  return self;
}

- (id<XNBrowserModelProtocol>)model { return _model; }
- (void)setModel:(id<XNBrowserModelProtocol>)model { _model = model; }
- (XNPathfinderStore*)store { return _store; }
- (void)setStore:(XNPathfinderStore*)store {
  _store = store;
  _customStore = YES;
  [_sections removeAllObjects];
}
- (XNSettingsSection)currentSection { return _current; }
- (NSTableView*)sidebarTable { return _sidebarTable; }
- (XNGlassView*)sidebarGlass { return _glass; }
- (NSView*)sectionView { return _currentView; }
- (XNPathfinderSettingsView*)pathfinderView {
  NSView* v = _sections[@(XNSettingsSectionPathfinder)];
  return [v isKindOfClass:XNPathfinderSettingsView.class] ? (XNPathfinderSettingsView*)v : nil;
}

- (void)buildChrome {
  XNBoxView* root = [[XNBoxView alloc] init];
  root.fillColor = XNTheme.galleryBackground;
  self.window.contentView = root;

  _glass = [[XNGlassView alloc] init];
  _glass.translatesAutoresizingMaskIntoConstraints = NO;
  _glass.cornerRadius = 16;
  _glass.strength = 0.75;
  _glass.blur = 0.75;
  [root addSubview:_glass];

  _sidebarTable = [[NSTableView alloc] init];
  _sidebarTable.headerView = nil;
  _sidebarTable.rowHeight = 32;
  _sidebarTable.intercellSpacing = NSMakeSize(0, 2);
  _sidebarTable.backgroundColor = NSColor.clearColor;
  _sidebarTable.style = NSTableViewStyleSourceList;
  _sidebarTable.dataSource = self;
  _sidebarTable.delegate = self;
  _sidebarTable.allowsEmptySelection = NO;
  _sidebarTable.accessibilityLabel = @"Settings sections";
  NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"section"];
  col.resizingMask = NSTableColumnAutoresizingMask;
  [_sidebarTable addTableColumn:col];
  NSScrollView* scroll = [[NSScrollView alloc] init];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  scroll.documentView = _sidebarTable;
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = NO;
  _glass.contentView = scroll;
  [scroll.topAnchor constraintEqualToAnchor:_glass.topAnchor constant:44].active = YES;
  XNActivate(@[
    [scroll.leadingAnchor constraintEqualToAnchor:_glass.leadingAnchor constant:6],
    [scroll.trailingAnchor constraintEqualToAnchor:_glass.trailingAnchor constant:-6],
    [scroll.bottomAnchor constraintEqualToAnchor:_glass.bottomAnchor constant:-8],
  ]);

  XNBoxView* card = [[XNBoxView alloc] init];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.cornerRadius = 16;
  card.fillColor = XNDynamicColor(XNRGBA(1, 1, 1, 0.62), XNRGBA(1, 1, 1, 0.06));
  card.borderColor = XNTheme.toolbarSeparator;
  card.borderWidth = 0.5;
  card.clipsContent = YES;
  [root addSubview:card];
  _content = card;
  XNActivate(@[
    [_glass.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:8],
    [_glass.topAnchor constraintEqualToAnchor:root.topAnchor constant:8],
    [_glass.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-8],
    [_glass.widthAnchor constraintEqualToConstant:200],
    [card.leadingAnchor constraintEqualToAnchor:_glass.trailingAnchor constant:8],
    [card.topAnchor constraintEqualToAnchor:root.topAnchor constant:8],
    [card.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-8],
    [card.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-8],
  ]);
  [_sidebarTable reloadData];
  _selecting = YES;
  [_sidebarTable selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
  _selecting = NO;
  self.window.initialFirstResponder = _sidebarTable;
}

#pragma mark Showing

- (void)showForModel:(id<XNBrowserModelProtocol>)model
             section:(XNSettingsSection)section
    relativeToWindow:(NSWindow*)parent {
  [self setModel:model];
  // The shared store may have been installed after this controller was made
  // (Chromium: local state's `xenon.pathfinder`, set up with the first window).
  if (!_customStore) {
    _store = XNPathfinderStore.shared;
  }
  [_sections removeAllObjects];
  [_currentView removeFromSuperview];
  _currentView = nil;
  if (_modelObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_modelObserver];
    _modelObserver = nil;
  }
  __weak XNSettingsWindowController* weakSelf = self;
  _modelObserver = [NSNotificationCenter.defaultCenter
      addObserverForName:XNBrowserModelDidChangeNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification* note) {
                XNSettingsWindowController* s = weakSelf;
                if (s && s->_current == XNSettingsSectionSpaces && s.window.isVisible &&
                    note.object == s->_model) {
                  [s->_sections removeObjectForKey:@(XNSettingsSectionSpaces)];
                  [s selectSection:XNSettingsSectionSpaces];
                }
              }];
  [self selectSection:section];
  if (parent && !self.window.isVisible) {
    NSRect pf = parent.frame;
    NSRect f = self.window.frame;
    f.origin.x = NSMidX(pf) - NSWidth(f) / 2;
    f.origin.y = NSMidY(pf) - NSHeight(f) / 2;
    // Entirely on |parent|'s screen (a small or off-centre parent, e.g. a
    // DevTools window, must not push it onto another display).
    NSScreen* screen = parent.screen;
    if (screen) {
      NSRect vf = screen.visibleFrame;
      f.size.width = MIN(NSWidth(f), NSWidth(vf));
      f.size.height = MIN(NSHeight(f), NSHeight(vf));
      f.origin.x = MAX(NSMinX(vf), MIN(f.origin.x, NSMaxX(vf) - NSWidth(f)));
      f.origin.y = MAX(NSMinY(vf), MIN(f.origin.y, NSMaxY(vf) - NSHeight(f)));
    }
    [self.window setFrame:f display:NO];
  } else if (!self.window.isVisible) {
    [self.window center];
  }
  // Ordered in, never made the active app: the caller (menu / Cmd+,) is
  // already running in the foreground, a test must not steal focus.
  [self.window orderFront:nil];
  [self.window makeKeyWindow];
}

- (void)selectSection:(XNSettingsSection)section {
  _current = section;
  if ((NSInteger)_sidebarTable.selectedRow != section) {
    _selecting = YES;
    [_sidebarTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)section]
               byExtendingSelection:NO];
    _selecting = NO;
  }
  NSView* view = _sections[@(section)];
  if (!view) {
    view = [self buildSection:section];
    _sections[@(section)] = view;
  }
  if (view != _currentView) {
    [_currentView removeFromSuperview];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [_content addSubview:view];
    XNPinEdges(view, _content, NSEdgeInsetsZero);
    _currentView = view;
  }
  self.window.title = [NSString stringWithFormat:@"Settings: %@", XNSettingsSectionTitle(section)];
}

#pragma mark Sidebar table

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
  return kXNSettingsSectionCount;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
  XNSettingsSection s = (XNSettingsSection)row;
  NSTableCellView* cell = [[NSTableCellView alloc] init];
  NSImageView* icon = [NSImageView imageViewWithImage:[XNTheme symbol:SectionSymbol(s) pointSize:14 weight:NSFontWeightRegular]
                                       ?: [[NSImage alloc] init]];
  icon.translatesAutoresizingMaskIntoConstraints = NO;
  icon.contentTintColor = XNTheme.accent;
  NSTextField* label = Body(XNSettingsSectionTitle(s));
  label.accessibilityLabel = XNSettingsSectionTitle(s);
  [cell addSubview:icon];
  [cell addSubview:label];
  XNActivate(@[
    [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
    [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    [icon.widthAnchor constraintEqualToConstant:20],
    [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:8],
    [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
  ]);
  cell.textField = label;
  return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification*)note {
  if (_selecting) {
    return;
  }
  NSInteger row = _sidebarTable.selectedRow;
  if (row >= 0 && row != _current) {
    [self selectSection:(XNSettingsSection)row];
  }
}

#pragma mark Sections

- (NSView*)buildSection:(XNSettingsSection)section {
  switch (section) {
    case XNSettingsSectionGeneral: return [self buildGeneral];
    case XNSettingsSectionAppearance: return [self buildAppearance];
    case XNSettingsSectionSpaces: return [self buildSpaces];
    case XNSettingsSectionPathfinder: return [[XNPathfinderSettingsView alloc] initWithStore:_store];
    case XNSettingsSectionShortcuts: return [self buildShortcuts];
    case XNSettingsSectionPrivacy: return [self buildPrivacy];
  }
  return [[NSView alloc] init];
}

- (NSView*)wrap:(NSArray<NSView*>*)views fillWidth:(NSArray<NSView*>*)wide {
  NSView* container = [[NSView alloc] init];
  NSStackView* stack = VStack(views, 14);
  stack.edgeInsets = NSEdgeInsetsMake(28, 28, 24, 28);
  [container addSubview:stack];
  [stack.topAnchor constraintEqualToAnchor:container.topAnchor].active = YES;
  [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor].active = YES;
  [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor].active = YES;
  FillWidth(stack, wide);
  return container;
}

- (NSView*)buildGeneral {
  id<XNBrowserModelProtocol> model = _model;
  NSMutableArray* views = [NSMutableArray arrayWithObject:Title(@"General")];
  NSMutableArray* wide = [NSMutableArray array];
  if ([model respondsToSelector:@selector(sidebarVisibleSetting)]) {
    NSSwitch* sw = XNCreateToggle(model.sidebarVisibleSetting, self, @selector(sidebarChanged:));
    sw.accessibilityLabel = @"Show the sidebar";
    NSView* row = FormRow(@"Show the sidebar", sw);
    [views addObject:row];
    [wide addObject:row];
  }
  if ([model respondsToSelector:@selector(sidebarPeekEnabled)]) {
    NSSwitch* sw = XNCreateToggle(model.sidebarPeekEnabled, self, @selector(peekChanged:));
    sw.accessibilityLabel = @"Peek at the sidebar on hover";
    NSView* row = FormRow(@"Peek at the hidden sidebar when the pointer hits the left edge", sw);
    [views addObject:row];
    [wide addObject:row];
  }
  NSPopUpButton* archive = XNCreateCombobox(
      @[ @"12 hours", @"24 hours", @"7 days", @"30 days", @"Never" ],
      ArchiveIndexForInterval(model ? model.archiveInterval : XNArchiveIntervalDefault));
  archive.target = self;
  archive.action = @selector(archiveChanged:);
  archive.accessibilityLabel = @"Archive inactive tabs after";
  NSView* archiveRow = FormRow(@"Archive inactive tabs after", archive);
  NSTextField* note = Note(@"Pinned tabs, favorites and the tab you are on are never archived.");
  [views addObjectsFromArray:@[ archiveRow, note ]];
  [wide addObject:archiveRow];
  if ([model respondsToSelector:@selector(openSettingsPage:)]) {
    NSButton* chromium = XNCreateSecondaryButton(@"Chromium Settings…", self, @selector(openChromiumSettings:));
    [views addObject:chromium];
  }
  return [self wrap:views fillWidth:wide];
}

- (NSView*)buildAppearance {
  NSPopUpButton* mode = XNCreateCombobox(@[ @"Match System", @"Light", @"Dark" ], XNCurrentAppearanceChoice());
  mode.target = self;
  mode.action = @selector(appearanceChanged:);
  mode.accessibilityLabel = @"Appearance";
  NSView* row = FormRow(@"Appearance", mode);
  NSTextField* note = Note(@"Each space has its own background, pattern, glass level and blur. "
                           @"Use Customize Space in the sidebar to change them.");
  return [self wrap:@[ Title(@"Appearance"), row, note ] fillWidth:@[ row ]];
}

- (NSView*)buildSpaces {
  id<XNBrowserModelProtocol> model = _model;
  NSMutableArray* views = [NSMutableArray arrayWithObject:Title(@"Spaces")];
  NSMutableArray* wide = [NSMutableArray array];
  NSInteger index = 0;
  for (XNSpace* space in model.spaces) {
    NSTextField* emoji = XNLabel(space.emoji ?: @"", [XNTheme fontOfSize:18 weight:NSFontWeightRegular], XNTheme.primaryText);
    NSTextField* name = [[NSTextField alloc] init];
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.stringValue = space.name ?: @"";
    name.bezelStyle = NSTextFieldRoundedBezel;
    name.tag = index++;
    name.target = self;
    name.action = @selector(spaceNameChanged:);
    name.accessibilityLabel = [NSString stringWithFormat:@"Name of space %@", space.name];
    [name.widthAnchor constraintGreaterThanOrEqualToConstant:200].active = YES;
    NSStackView* row = HRow(@[ emoji, name ], 10);
    [views addObject:row];
    [wide addObject:row];
  }
  NSButton* add = XNCreateSecondaryButton(@"Add Space", self, @selector(addSpace:));
  NSTextField* note = Note(@"Rename a space here. Change its emoji, background and glass with "
                           @"Customize Space, and delete it from the sidebar's space menu.");
  [views addObjectsFromArray:@[ add, note ]];
  return [self wrap:views fillWidth:wide];
}

- (NSView*)buildShortcuts {
  NSArray<NSArray<NSString*>*>* shortcuts = @[
    @[ @"New Tab / Command Bar", @"⌘T" ],
    @[ @"Focus Address", @"⌘L" ],
    @[ @"Close Tab", @"⌘W" ],
    @[ @"Find in Page", @"⌘F" ],
    @[ @"Bookmark This Page", @"⌘D" ],
    @[ @"Search Tabs", @"⇧⌘A" ],
    @[ @"Tab 1…8 / Last Tab", @"⌘1…⌘9" ],
    @[ @"Toggle Sidebar", @"⌃⌘S" ],
    @[ @"Next / Previous Space", @"⌃⌘→ / ⌃⌘←" ],
    @[ @"Space 1…9", @"⌃1…⌃9" ],
    @[ @"Settings", @"⌘," ],
  ];
  NSMutableArray* views = [NSMutableArray arrayWithObject:Title(@"Shortcuts")];
  NSMutableArray* wide = [NSMutableArray array];
  for (NSArray* s in shortcuts) {
    NSTextField* keys = XNLabel(s[1], [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular], XNTheme.secondaryText);
    NSView* row = HRow(@[ Body(s[0]), XNFlexibleSpacer(), keys ], 12);
    [views addObject:row];
    [wide addObject:row];
  }
  [views addObject:Note(@"In this window: ⌘1…⌘6 switch sections, the arrow keys move through the list, ⌘W closes.")];
  return [self wrap:views fillWidth:wide];
}

- (NSView*)buildPrivacy {
  BOOL smart = _store.smartCheckEnabled;
  NSTextField* status = Body([NSString stringWithFormat:@"Check access across profiles: %@", smart ? @"On" : @"Off"]);
  status.accessibilityLabel = @"Access check status";
  NSTextField* a = Note(@"Pathfinder's rules and settings stay on this Mac, in the browser's local state, "
                        @"and are shared by all profiles. Matching a link against the rules never "
                        @"contacts a server.");
  NSTextField* b = Note(@"The only feature that sends a link anywhere is the opt-in access check "
                        @"(Settings > Pathfinder). It asks Google, once per open profile and "
                        @"document, whether that profile's account can open the link. Each request "
                        @"uses the profile's own sign-in and carries no body; cookies are never "
                        @"copied between profiles. Results are cached for a few minutes.");
  NSButton* clear = XNCreateSecondaryButton(@"Clear Access Cache", self, @selector(clearAccessCache:));
  NSMutableArray* views = [NSMutableArray arrayWithArray:@[ Title(@"Privacy"), status, a, b, clear ]];
  if ([_model respondsToSelector:@selector(openSettingsPage:)]) {
    [views addObject:XNCreateSecondaryButton(@"Chromium Privacy Settings…", self, @selector(openChromiumPrivacy:))];
  }
  return [self wrap:views fillWidth:@[ a, b ]];
}

#pragma mark Actions

- (void)sidebarChanged:(NSSwitch*)sender {
  id<XNBrowserModelProtocol> model = _model;
  if ([model respondsToSelector:@selector(setSidebarVisibleSetting:)]) {
    model.sidebarVisibleSetting = sender.state == NSControlStateValueOn;
  }
}

- (void)peekChanged:(NSSwitch*)sender {
  id<XNBrowserModelProtocol> model = _model;
  if ([model respondsToSelector:@selector(setSidebarPeekEnabled:)]) {
    model.sidebarPeekEnabled = sender.state == NSControlStateValueOn;
  }
}

- (void)archiveChanged:(NSPopUpButton*)sender {
  NSInteger i = sender.indexOfSelectedItem;
  id<XNBrowserModelProtocol> model = _model;
  if (model && i >= 0 && i < (NSInteger)std::size(kArchiveChoices)) {
    model.archiveInterval = kArchiveChoices[i];
  }
}

- (void)appearanceChanged:(NSPopUpButton*)sender {
  XNApplyAppearance((XNAppearanceChoice)sender.indexOfSelectedItem);
}

- (void)spaceNameChanged:(NSTextField*)sender {
  id<XNBrowserModelProtocol> model = _model;
  NSArray<XNSpace*>* spaces = model.spaces;
  if (sender.tag >= 0 && sender.tag < (NSInteger)spaces.count) {
    [model renameSpace:spaces[(NSUInteger)sender.tag] to:sender.stringValue];
  }
}

- (void)addSpace:(id)sender {
  [_model addSpaceNamed:@"New Space"];
}

- (void)openChromiumSettings:(id)sender {
  [_model openSettingsPage:nil];
}

- (void)openChromiumPrivacy:(id)sender {
  [_model openSettingsPage:@"privacy"];
}

- (void)clearAccessCache:(id)sender {
  [NSNotificationCenter.defaultCenter postNotificationName:@"XNPathfinderClearAccessCache" object:_store];
}

@end
