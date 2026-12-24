// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The Pathfinder rules editor (the Links pane's content): rule rows and the
// settings view. Declared in xn_settings_window.h.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"

#include <algorithm>
#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

using namespace xnsettings;

namespace {

NSString* ProfileTitle(XNPathfinderProfile* p) {
  // A symbol icon is shown as the item's image, not text.
  return XNIconIsSymbol(p.glyph) ? p.name
                                 : [NSString stringWithFormat:@"%@  %@", p.glyph ?: @"", p.name];
}

// The same colour Pathfinder's own profile list gives a profile directory
// (chromium/xn_chromium_pathfinder.mm), so a profile looks the same in the
// route popup and here.
NSColor* ColorForProfileID(NSString* identifier) {
  NSUInteger h = identifier.hash;
  return [NSColor colorWithHue:(h % 360) / 360.0 saturation:0.55 brightness:0.78 alpha:1];
}

NSString* GlyphForName(NSString* name) {
  return name.length ? [[name substringToIndex:1] uppercaseString] : @"?";
}

XNPathfinderProfile* PathfinderProfileFromInfo(XNProfileInfo* info) {
  NSString* glyph = info.emoji.length ? info.emoji : GlyphForName(info.name);
  return [XNPathfinderProfile profileWithID:info.identifier
                                       name:info.name
                                      glyph:glyph
                                      color:ColorForProfileID(info.identifier)
                                     loaded:YES];
}

// A round colour dot (the profile's colour) for a popup item.
NSImage* DotImage(NSColor* color) {
  NSImage* image = [NSImage imageWithSize:NSMakeSize(10, 10)
                                  flipped:NO
                           drawingHandler:^BOOL(NSRect r) {
                             [color setFill];
                             [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, 0.5, 0.5)] fill];
                             return YES;
                           }];
  return image;
}

// A signature of a profile list (id, name, glyph), to tell whether it changed.
NSString* ProfilesSignature(NSArray<XNPathfinderProfile*>* profiles) {
  NSMutableString* sig = [NSMutableString string];
  for (XNPathfinderProfile* p in profiles) {
    [sig appendFormat:@"%@|%@|%@;", p.identifier, p.name, p.glyph];
  }
  return sig;
}

// Height of the rules table inside its card (it scrolls beyond that).
constexpr CGFloat kRulesHeight = 190;

NSTextField* CardHeading(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

// |content| (a vertical stack with insets) on a glass card whose height
// follows the content, like the Profiles list card.
XNGlassView* GlassCard(NSStackView* content) {
  NSView* host = [[NSView alloc] init];
  host.translatesAutoresizingMaskIntoConstraints = NO;
  [host addSubview:content];
  XNPinEdges(content, host, NSEdgeInsetsZero);
  XNGlassView* card = [[XNGlassView alloc] initWithFrame:NSMakeRect(0, 0, kPaneWidth, 100)];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.cornerRadius = 12;
  card.contentView = host;
  [card.heightAnchor constraintEqualToAnchor:content.heightAnchor].active = YES;
  return card;
}

NSString* const kRuleDragType = @"net.imput.xenon.pathfinder-rule";

}  // namespace


#pragma mark - Rule row

@interface XNPathfinderSettingsView (RuleEditing)
- (void)commitRule:(XNPathfinderRule*)rule;
@end

@interface XNPathfinderRuleRowView () <NSTextFieldDelegate>
- (instancetype)initWithRule:(XNPathfinderRule*)rule owner:(XNPathfinderSettingsView*)owner;
- (void)reloadTargets;
- (void)syncState;
@property(nonatomic) BOOL matchHighlighted;
@end

namespace {
const CGFloat kEnabledW = 22, kModeW = 96, kTargetW = 164, kActionW = 82, kIconW = 26;
}

@implementation XNPathfinderRuleRowView {
  __weak XNPathfinderSettingsView* _owner;
  XNBoxView* _highlight;
}

- (instancetype)initWithRule:(XNPathfinderRule*)rule owner:(XNPathfinderSettingsView*)owner {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 600, 40)])) {
    _rule = rule;
    _owner = owner;
    _highlight = [[XNBoxView alloc] init];
    _highlight.translatesAutoresizingMaskIntoConstraints = NO;
    _highlight.cornerRadius = 8;
    _highlight.borderWidth = 1.5;
    _highlight.hidden = YES;
    [self addSubview:_highlight];
    XNPinEdges(_highlight, self, NSEdgeInsetsMake(2, 0, 2, 0));

    _enabledCheckbox = XNCreateCheckbox(@"", rule.enabled, self, @selector(enabledChanged:));
    _enabledCheckbox.toolTip = @"Enable this rule";
    _enabledCheckbox.accessibilityLabel = @"Enabled";
    _patternField = [[NSTextField alloc] init];
    _patternField.translatesAutoresizingMaskIntoConstraints = NO;
    _patternField.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    _patternField.placeholderString = @"Pattern";
    _patternField.stringValue = rule.pattern;
    _patternField.delegate = self;
    _patternField.bezelStyle = NSTextFieldRoundedBezel;
    _patternField.accessibilityLabel = @"Pattern";
    _modePopup = XNCreateCombobox(@[ @"Contains", @"Wildcard", @"Regex" ], rule.mode);
    _modePopup.target = self;
    _modePopup.action = @selector(modeChanged:);
    _modePopup.accessibilityLabel = @"Match mode";
    _targetPopup = XNCreateCombobox(@[], -1);
    _targetPopup.target = self;
    _targetPopup.action = @selector(targetChanged:);
    _targetPopup.accessibilityLabel = @"Profile";
    _actionPopup = XNCreateCombobox(@[ @"Ask", @"Auto", @"Ignore" ], rule.action);
    _actionPopup.target = self;
    _actionPopup.action = @selector(actionChanged:);
    _actionPopup.accessibilityLabel = @"Action";
    _duplicateButton = [NSButton buttonWithImage:[XNTheme symbol:@"plus.square.on.square" pointSize:13 weight:NSFontWeightRegular]
                                    target:self
                                    action:@selector(duplicateClicked:)];
    _duplicateButton.bordered = NO;
    _duplicateButton.toolTip = @"Duplicate";
    _duplicateButton.accessibilityLabel = @"Duplicate rule";
    _deleteButton = [NSButton buttonWithImage:[XNTheme symbol:@"trash" pointSize:13 weight:NSFontWeightRegular]
                                 target:self
                                 action:@selector(deleteClicked:)];
    _deleteButton.bordered = NO;
    _deleteButton.toolTip = @"Delete";
    _deleteButton.accessibilityLabel = @"Delete rule";
    for (NSView* v in @[ _enabledCheckbox, _duplicateButton, _deleteButton ]) {
      v.translatesAutoresizingMaskIntoConstraints = NO;
    }
    XNActivate(@[
      [_enabledCheckbox.widthAnchor constraintEqualToConstant:kEnabledW],
      [_modePopup.widthAnchor constraintEqualToConstant:kModeW],
      [_targetPopup.widthAnchor constraintEqualToConstant:kTargetW],
      [_actionPopup.widthAnchor constraintEqualToConstant:kActionW],
      [_duplicateButton.widthAnchor constraintEqualToConstant:kIconW],
      [_deleteButton.widthAnchor constraintEqualToConstant:kIconW],
    ]);
    NSStackView* row = XNHStack(@[ _enabledCheckbox, _patternField, _modePopup, _targetPopup, _actionPopup, _duplicateButton, _deleteButton ], 8);
    [self addSubview:row];
    XNPinEdges(row, self, NSEdgeInsetsMake(0, 6, 0, 6));
    [self reloadTargets];
    [self syncState];
  }
  return self;
}

- (BOOL)isInvalid { return _rule.validityError != nil; }
- (BOOL)isMatchHighlighted { return !_highlight.hidden; }

- (void)setMatchHighlighted:(BOOL)on {
  _highlight.hidden = !on;
  _highlight.borderColor = XNTheme.accent;
  _highlight.fillColor = [XNTheme.accent colorWithAlphaComponent:0.08];
}

- (void)reloadTargets {
  [_targetPopup removeAllItems];
  NSArray<XNPathfinderProfile*>* profiles = _owner.pickerProfiles;
  BOOL found = NO;
  for (XNPathfinderProfile* p in profiles) {
    [_targetPopup addItemWithTitle:ProfileTitle(p)];
    _targetPopup.lastItem.representedObject = p.identifier;
    _targetPopup.lastItem.image = DotImage(p.color);
    found |= [p.identifier isEqualToString:_rule.targetProfileID ?: @""];
  }
  // A rule whose profile is gone keeps pointing at it (nothing is rewritten
  // behind the user's back) and says so.
  _missingProfile = _rule.targetProfileID && !found;
  if (_missingProfile) {
    NSString* name = _rule.targetProfileName ?: _rule.targetProfileID;
    [_targetPopup insertItemWithTitle:[NSString stringWithFormat:@"Missing profile (%@)", name] atIndex:0];
    NSMenuItem* first = _targetPopup.itemArray.firstObject;
    first.representedObject = _rule.targetProfileID;
    first.image = [XNTheme symbol:@"exclamationmark.triangle.fill" pointSize:11 weight:NSFontWeightRegular];
  }
  if (_targetPopup.numberOfItems == 0) {
    [_targetPopup addItemWithTitle:@"No profiles"];
  }
  for (NSMenuItem* item in _targetPopup.itemArray) {
    if ([item.representedObject isEqual:_rule.targetProfileID]) {
      [_targetPopup selectItem:item];
    }
  }
  [self syncState];
}

// One element per rule ("Rule docs.google.com, Contains, to Work, Ask") with
// its controls named after the rule, so VoiceOver reads rows, not bare fields.
- (void)updateAccessibility {
  NSString* name = _rule.pattern.length ? _rule.pattern : @"new rule";
  NSString* error = _rule.validityError;
  self.accessibilityElement = YES;
  self.accessibilityRole = NSAccessibilityGroupRole;
  self.accessibilityLabel = [NSString stringWithFormat:@"Rule %@, %@, %@%@%@", name,
                                                       _modePopup.titleOfSelectedItem ?: @"",
                                                       _actionPopup.titleOfSelectedItem ?: @"",
                                                       _rule.enabled ? @"" : @", disabled",
                                                       error ? @", invalid pattern" : @""];
  _enabledCheckbox.accessibilityLabel = [NSString stringWithFormat:@"Enable rule %@", name];
  _enabledCheckbox.accessibilityHelp = @"Turns this rule on or off";
  _patternField.accessibilityLabel = @"Pattern";
  _patternField.accessibilityHelp = error ?: @"The link or part of a link this rule matches";
  _modePopup.accessibilityLabel = [NSString stringWithFormat:@"Match mode for %@", name];
  _modePopup.accessibilityHelp = @"Contains, wildcard or regular expression";
  _targetPopup.accessibilityLabel = [NSString stringWithFormat:@"Profile for %@", name];
  _targetPopup.accessibilityHelp = @"The profile that opens matching links";
  _actionPopup.accessibilityLabel = [NSString stringWithFormat:@"Action for %@", name];
  _actionPopup.accessibilityHelp = @"Ask first, open automatically, or ignore matching links";
  _duplicateButton.accessibilityLabel = [NSString stringWithFormat:@"Duplicate rule %@", name];
  _duplicateButton.accessibilityHelp = @"Adds a copy of this rule below it";
  _deleteButton.accessibilityLabel = [NSString stringWithFormat:@"Delete rule %@", name];
  _deleteButton.accessibilityHelp = @"Removes this rule";
}

- (void)syncState {
  [self updateAccessibility];
  NSString* error = _rule.validityError;
  _patternField.textColor = error ? NSColor.systemRedColor : NSColor.labelColor;
  _patternField.toolTip = error;
  // Pathfinder off locks the whole row.
  const BOOL on = _owner.store.enabled;
  for (NSControl* control in @[ _enabledCheckbox, _patternField, _modePopup, _actionPopup,
                                _duplicateButton, _deleteButton ]) {
    control.enabled = on;
  }
  _targetPopup.enabled = on && _rule.action != XNPathfinderActionIgnore;
  _targetPopup.toolTip = _missingProfile && _rule.action != XNPathfinderActionIgnore
                        ? @"This profile no longer exists, so the rule does nothing. Pick another profile."
                        : nil;
}

- (void)commit {
  [_owner commitRule:_rule];
  [self syncState];
}

- (void)enabledChanged:(NSButton*)sender {
  _rule.enabled = sender.state == NSControlStateValueOn;
  [self commit];
}

- (void)controlTextDidChange:(NSNotification*)note {
  _rule.pattern = _patternField.stringValue;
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
    [self reloadTargets];  // the row's own edits skip the table reload: refresh the missing state here
  }
}

- (void)actionChanged:(NSPopUpButton*)sender {
  _rule.action = (XNPathfinderAction)sender.indexOfSelectedItem;
  if (_rule.action != XNPathfinderActionIgnore && !_rule.targetProfileID) {
    NSArray<XNPathfinderProfile*>* profiles = _owner.pickerProfiles;
    _rule.targetProfileID = profiles.firstObject.identifier;
    [self reloadTargets];
  }
  [self commit];
}

- (void)duplicateClicked:(id)sender {
  [_owner duplicateRuleAtRow:[_owner.visibleRules indexOfObjectIdenticalTo:_rule]];
}

- (void)deleteClicked:(id)sender {
  [_owner deleteRuleAtRow:[_owner.visibleRules indexOfObjectIdenticalTo:_rule]];
}

@end

#pragma mark - Pathfinder section

@interface XNPathfinderSettingsView () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate,
                                       NSTextFieldDelegate>
@end

@implementation XNPathfinderSettingsView {
  __weak id<XNBrowserModelProtocol> _model;
  NSString* _profilesSignature;
  __weak XNPathfinderRule* _matchedRule;
  BOOL _selfChange;
  // Dimmed while Pathfinder is off: everything but its own switch.
  NSArray<NSView*>* _lockedViews;
}

- (instancetype)initWithStore:(XNPathfinderStore*)store {
  return [self initWithStore:store model:nil];
}

- (instancetype)initWithStore:(XNPathfinderStore*)store model:(id<XNBrowserModelProtocol>)model {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, kPaneWidth, 640)])) {
    _store = store;
    _model = model;
    _pickerProfiles = [self currentProfiles];
    _profilesSignature = ProfilesSignature(_pickerProfiles);
    [self build];
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    if (model) {
      [center addObserver:self selector:@selector(profileListChanged:)
                     name:XNSpaceListDidChangeNotification object:model.spaceList];
    }
    [center addObserver:self selector:@selector(rulesChanged:)
                   name:XNPathfinderStoreDidChangeNotification object:store];
  }
  return self;
}

- (void)profileListChanged:(NSNotification*)note {
  [self reloadProfiles];
}

- (void)rulesChanged:(NSNotification*)note {
  if (!_selfChange) [self reloadRules];
}

#pragma mark Profiles

// The model's profiles (none in a private window or without a model), else
// the store's provider (Chromium: every profile of the profile manager).
- (NSArray<XNPathfinderProfile*>*)currentProfiles {
  NSArray<XNProfileInfo*>* infos = _model.profiles;
  if (!infos.count) {
    return _store.profiles ?: @[];
  }
  NSMutableArray* out = [NSMutableArray array];
  for (XNProfileInfo* info in infos) {
    [out addObject:PathfinderProfileFromInfo(info)];
  }
  return out;
}

- (XNPathfinderProfile*)profileWithID:(NSString*)identifier {
  if (!identifier) {
    return nil;
  }
  for (XNPathfinderProfile* p in _pickerProfiles) {
    if ([p.identifier isEqualToString:identifier]) {
      return p;
    }
  }
  return nil;
}

- (void)reloadProfiles {
  NSArray<XNPathfinderProfile*>* now = [self currentProfiles];
  NSString* sig = ProfilesSignature(now);
  if ([sig isEqualToString:_profilesSignature]) {
    return;
  }
  _pickerProfiles = now;
  _profilesSignature = sig;
  // Only the pickers change; the rows (and any text being edited) stay.
  [_tableView enumerateAvailableRowViewsUsingBlock:^(NSTableRowView* row, NSInteger) {
    [(XNPathfinderRuleRowView*)[row viewAtColumn:0] reloadTargets];
  }];
  [self updateMissingBanner];
  [self updateTestResult];
}

- (void)updateMissingBanner {
  NSInteger n = 0;
  for (XNPathfinderRule* r in _store.rules) {
    n += r.targetProfileID && r.action != XNPathfinderActionIgnore && ![self profileWithID:r.targetProfileID];
  }
  _missingProfileBanner.hidden = n == 0;
  _missingProfileBanner.stringValue =
      n == 1 ? @"1 rule points at a profile that no longer exists. It does nothing until you pick another profile."
             : [NSString stringWithFormat:@"%ld rules point at a profile that no longer exists. They do nothing until you pick another profile.", (long)n];
}

// Resolve current table views for inspection. AppKit can detach and replace
// cells when a pane is hidden, so never cache this array.
- (NSArray<XNPathfinderRuleRowView*>*)rowViews {
  [_tableView layoutSubtreeIfNeeded];
  NSMutableArray* rows = [NSMutableArray array];
  for (NSInteger i = 0; i < _tableView.numberOfRows; ++i) {
    NSView* view = [_tableView viewAtColumn:0 row:i makeIfNecessary:YES];
    if (view) [rows addObject:view];
  }
  return rows;
}

- (void)commitRule:(XNPathfinderRule*)rule {
  if (![_store.rules containsObject:rule]) return;
  // Keep the editor alive across the synchronous store notification.
  _selfChange = YES;
  [_store ruleDidChange:rule];
  _selfChange = NO;
  [self updateMissingBanner];
  [self updateTestResult];
}

- (void)build {
  _enabledSwitch = XNCreateToggle(_store.enabled, self, @selector(switchChanged:));
  _smartCheckSwitch = XNCreateToggle(_store.smartCheckEnabled, self, @selector(switchChanged:));
  _enabledSwitch.accessibilityLabel = @"Enable Pathfinder";
  _smartCheckSwitch.accessibilityLabel = @"Check access across profiles";

  _privacyNoticeLabel = Note(
      @"Privacy: when a Google Docs, Sheets, Slides, Forms or Drive link ends at a sign-in or "
      @"\"You need access\" page, Pathfinder asks your other open profiles whether they can "
      @"open it. For that, the link (without a request body) is sent to Google with each "
      @"profile's own sign-in. No cookies are copied. Off by default.");

  _searchField = [[NSSearchField alloc] init];
  _searchField.translatesAutoresizingMaskIntoConstraints = NO;
  _searchField.placeholderString = @"Search rules";
  _searchField.delegate = self;
  _searchField.target = self;
  _searchField.action = @selector(searchChanged:);
  _searchField.accessibilityLabel = @"Search rules";
  _addButton = XNCreateSecondaryButton(@"Add Rule", self, @selector(addRuleClicked:));
  _addButton.accessibilityLabel = @"Add rule";

  NSTextField* hdr[5];
  NSString* titles[5] = {@"", @"Pattern", @"Match", @"Profile", @"Action"};
  for (int i = 0; i < 5; ++i) {
    hdr[i] = XNLabel(titles[i], [XNTheme fontOfSize:11 weight:NSFontWeightMedium], XNTheme.secondaryText);
  }
  // The pattern column takes the slack, as the row's pattern field does.
  [hdr[1] setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  XNActivate(@[
    [hdr[0].widthAnchor constraintEqualToConstant:kEnabledW],
    [hdr[2].widthAnchor constraintEqualToConstant:kModeW],
    [hdr[3].widthAnchor constraintEqualToConstant:kTargetW],
    [hdr[4].widthAnchor constraintEqualToConstant:kActionW],
  ]);
  NSView* tail = [[NSView alloc] init];
  tail.translatesAutoresizingMaskIntoConstraints = NO;
  [tail.widthAnchor constraintEqualToConstant:kIconW * 2 + 8].active = YES;
  NSStackView* header = XNHStack(@[ hdr[0], hdr[1], hdr[2], hdr[3], hdr[4], tail ], 8);
  header.edgeInsets = NSEdgeInsetsMake(0, 6, 0, 6);

  _tableView = [[NSTableView alloc] init];
  _tableView.rowHeight = kSettingsRowHeight;
  _tableView.intercellSpacing = NSMakeSize(0, 2);
  _tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  _tableView.allowsEmptySelection = YES;
  _tableView.style = NSTableViewStylePlain;
  [_tableView registerForDraggedTypes:@[ kRuleDragType ]];
  _tableView.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleGap;
  _tableView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  NSScrollView* scroll = TableScroll(_tableView, @"rule", @"Pathfinder rules", self);

  _emptyLabel = XNLabel(@"No rules yet. A rule sends links that match it to another profile.",
                   SmallFont(), XNTheme.secondaryText);
  _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;

  _testField = [[NSTextField alloc] init];
  _testField.translatesAutoresizingMaskIntoConstraints = NO;
  _testField.placeholderString = @"Test a URL, e.g. https://docs.google.com/document/d/abc";
  _testField.delegate = self;
  _testField.bezelStyle = NSTextFieldRoundedBezel;
  _testField.accessibilityLabel = @"Test a URL";
  _testResultLabel = XNLabel(@"", SmallFont(), XNTheme.secondaryText);
  _testResultLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  _testResultLabel.accessibilityLabel = @"Test result";

  _importButton = XNCreateTextButton(@"Import…", self, @selector(importClicked:));
  _exportButton = XNCreateTextButton(@"Export…", self, @selector(exportClicked:));

  NSTextField* subtitle = Note(@"Send links to the profile they belong to. The first matching rule wins "
                               @"and routes the link automatically (Auto, with Undo), or asks first if "
                               @"you set the rule to Ask. Rules apply to the top-level page only, never "
                               @"in private windows. A link opened just for the route closes its tab.");
  _scopeLabel = Note(@"Links rules are shared by all profiles: they are kept once for the whole app, "
                @"not per profile.");
  _scopeLabel.font = [XNTheme fontOfSize:12 weight:NSFontWeightMedium];
  _missingProfileBanner = Note(@"");
  _missingProfileBanner.textColor = NSColor.systemOrangeColor;
  _missingProfileBanner.hidden = YES;
  _missingProfileBanner.accessibilityLabel = @"Rules with a missing profile";

  NSStackView* r1 = FormRow(@"Enable Pathfinder", _enabledSwitch);
  NSStackView* r4 = FormRow(@"Check access across profiles (Google Docs, Drive…)", _smartCheckSwitch);
  NSStackView* toolbar = SettingRow(@[ _searchField, _addButton ], 8);
  NSStackView* test = SettingRow(@[ _testField ], 8);
  NSStackView* bottom = SettingRow(@[ _testResultLabel, XNFlexibleSpacer(), _importButton, _exportButton ], 8);

  // Card 1: the switches. Card 2: the rules.
  NSTextField* routingTitle = CardHeading(@"Routing");
  NSStackView* routing = XNVStack(@[ routingTitle, r1, r4, _privacyNoticeLabel ], 8);
  routing.edgeInsets = NSEdgeInsetsMake(12, 14, 14, 14);
  [routing setCustomSpacing:4 afterView:routingTitle];
  FillWidth(routing, @[ r1, r4, _privacyNoticeLabel ]);
  XNGlassView* routingCard = GlassCard(routing);

  NSTextField* rulesTitle = CardHeading(@"Rules");
  [scroll.heightAnchor constraintEqualToConstant:kRulesHeight].active = YES;
  NSStackView* rules = XNVStack(@[ rulesTitle, toolbar, _missingProfileBanner, header, scroll, test, bottom ], 8);
  rules.edgeInsets = NSEdgeInsetsMake(12, 14, 14, 14);
  [rules setCustomSpacing:4 afterView:rulesTitle];
  [rules setCustomSpacing:2 afterView:header];
  FillWidth(rules, @[ toolbar, _missingProfileBanner, header, scroll, test, bottom ]);
  XNGlassView* rulesCard = GlassCard(rules);
  _lockedViews = @[ r4, _privacyNoticeLabel, rules, _emptyLabel ];
  _cards = @[ routingCard, rulesCard ];

  NSStackView* stack = XNVStack(@[ subtitle, _scopeLabel, routingCard, rulesCard ], 10);
  stack.edgeInsets = NSEdgeInsetsMake(20, 16, 20, 16);
  [stack setCustomSpacing:4 afterView:subtitle];
  [stack setCustomSpacing:14 afterView:_scopeLabel];
  [self addSubview:stack];
  // Pinned top and sides; the bottom follows the content, so the view's fitting
  // height is the stack's (the pane's height).
  [stack.topAnchor constraintEqualToAnchor:self.topAnchor].active = YES;
  [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor].active = YES;
  [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor].active = YES;
  [stack.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor].active = YES;
  FillWidth(stack, @[ subtitle, _scopeLabel, routingCard, rulesCard ]);
  [self addSubview:_emptyLabel];
  XNActivate(@[
    [_emptyLabel.centerXAnchor constraintEqualToAnchor:scroll.centerXAnchor],
    [_emptyLabel.centerYAnchor constraintEqualToAnchor:scroll.centerYAnchor],
  ]);
  [self reloadRules];
}

- (void)switchChanged:(NSSwitch*)sender {
  BOOL on = sender.state == NSControlStateValueOn;
  _selfChange = YES;
  if (sender == _enabledSwitch) _store.enabled = on;
  else if (sender == _smartCheckSwitch) _store.smartCheckEnabled = on;
  _selfChange = NO;
  [self syncEnabled];
}

// Pathfinder off: the rest of the pane is locked and dimmed, and keeps its
// values for when it is on again.
- (void)syncEnabled {
  const BOOL on = _store.enabled;
  NSResponder* focus = self.window.firstResponder;
  if (!on && [focus isKindOfClass:NSText.class]) {
    focus = (NSResponder*)((NSText*)focus).delegate;
  }
  if (!on && focus != _enabledSwitch && [focus isKindOfClass:NSView.class] &&
      [(NSView*)focus isDescendantOf:self]) {
    [self.window makeFirstResponder:nil];  // Ends an edit in a field being locked.
  }
  for (NSControl* control in @[ _smartCheckSwitch, _searchField, _addButton, _testField,
                                _importButton, _exportButton ]) {
    control.enabled = on;
  }
  [_tableView enumerateAvailableRowViewsUsingBlock:^(NSTableRowView* row, NSInteger) {
    [(XNPathfinderRuleRowView*)[row viewAtColumn:0] syncState];
  }];
  for (NSView* view in _lockedViews) {
    view.alphaValue = on ? 1 : 0.5;
  }
}

#pragma mark Rules

- (BOOL)filtering {
  return Trim(_searchField.stringValue).length > 0;
}

static NSString* Trim(NSString* s) {
  return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)reloadRules {
  [self reloadProfiles];
  _enabledSwitch.state = _store.enabled ? NSControlStateValueOn : NSControlStateValueOff;
  _smartCheckSwitch.state = _store.smartCheckEnabled ? NSControlStateValueOn : NSControlStateValueOff;
  NSString* q = Trim(_searchField.stringValue);
  NSMutableArray* visible = [NSMutableArray array];
  for (XNPathfinderRule* r in _store.rules) {
    if (q.length == 0) {
      [visible addObject:r];
      continue;
    }
    XNPathfinderProfile* p = [self profileWithID:r.targetProfileID];
    NSString* hay = [NSString stringWithFormat:@"%@ %@", r.pattern, p.name ?: r.targetProfileName ?: @""];
    if ([hay rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound) {
      [visible addObject:r];
    }
  }
  _visibleRules = visible;
  [_tableView reloadData];
  _emptyLabel.hidden = visible.count > 0;
  [self updateMissingBanner];
  _emptyLabel.stringValue = [self filtering] ? @"No rules match the search."
                                        : @"No rules yet. A rule sends links that match it to another profile.";
  [self syncEnabled];
  [self updateTestResult];
}

- (NSInteger)storeIndexForRow:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)_visibleRules.count) {
    return -1;
  }
  return (NSInteger)[_store.rules indexOfObjectIdenticalTo:_visibleRules[(NSUInteger)row]];
}

- (XNPathfinderRule*)addRule {
  XNPathfinderRule* r = [XNPathfinderRule ruleWithPattern:@""
                                                     mode:XNPathfinderMatchModeText
                                            targetProfile:_pickerProfiles.firstObject.identifier
                                                   action:XNPathfinderActionAuto];
  if ([self filtering]) {
    _searchField.stringValue = @"";
  }
  [_store addRule:r];  // The store's notification reloads the table.
  NSInteger index = [_visibleRules indexOfObjectIdenticalTo:r];
  if (index != NSNotFound) {
    [_tableView scrollRowToVisible:index];
    XNPathfinderRuleRowView* row = [_tableView viewAtColumn:0 row:index makeIfNecessary:YES];
    [self.window makeFirstResponder:row.patternField];
  }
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
  [self highlightRule:nil];
  if (url.length == 0) {
    _testResultLabel.stringValue = @"";
    return;
  }
  if (![XNPathfinderMatcher isRoutableURL:url]) {
    _testResultLabel.stringValue = @"Not a web address (http or https); Pathfinder ignores it.";
    return;
  }
  NSInteger i = [XNPathfinderMatcher indexOfFirstRuleIn:_store.rules forURL:url];
  if (i == NSNotFound) {
    _testResultLabel.stringValue = @"No rule matches.";
    return;
  }
  XNPathfinderRule* rule = _store.rules[(NSUInteger)i];
  XNPathfinderProfile* p = [self profileWithID:rule.targetProfileID];
  NSString* what;
  switch (rule.action) {
    case XNPathfinderActionIgnore: what = @"ignored (never routed)"; break;
    case XNPathfinderActionAuto:
      what = [NSString stringWithFormat:@"opens in %@ automatically", p.name ?: rule.targetProfileName ?: @"a missing profile"];
      break;
    default:
      what = [NSString stringWithFormat:@"asks to open in %@", p.name ?: rule.targetProfileName ?: @"a missing profile"];
  }
  _testResultLabel.stringValue = [NSString stringWithFormat:@"Rule %ld matches: %@", (long)i + 1, what];
  [self highlightRule:rule];
}

- (void)highlightRule:(XNPathfinderRule*)rule {
  XNPathfinderRule* target = rule ?: _matchedRule;
  _matchedRule = rule;
  if (!target) return;
  NSInteger index = [_visibleRules indexOfObjectIdenticalTo:target];
  if (index == NSNotFound) return;
  XNPathfinderRuleRowView* row = [_tableView viewAtColumn:0 row:index makeIfNecessary:NO];
  row.matchHighlighted = rule != nil;
}

- (void)controlTextDidChange:(NSNotification*)note {
  if (note.object == _testField) {
    [self updateTestResult];
  } else if (note.object == _searchField) {
    [self reloadRules];
  }
}

- (void)searchChanged:(id)sender {
  [self reloadRules];
}

#pragma mark Import / export

- (void)exportClicked:(id)sender {
  XNPathfinderStore* store = _store;
  PickJSON(self.window, @"Pathfinder Rules.json", ^(NSURL* url) {
    [store.exportJSON writeToURL:url atomically:YES];
  });
}

- (void)importClicked:(id)sender {
  XNPathfinderStore* store = _store;
  PickJSON(self.window, nil, ^(NSURL* url) {
    if (NSData* data = [NSData dataWithContentsOfURL:url]) [store importJSON:data replace:NO];
  });
}

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
  return (NSInteger)_visibleRules.count;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
  XNPathfinderRule* rule = _visibleRules[(NSUInteger)row];
  XNPathfinderRuleRowView* v = [[XNPathfinderRuleRowView alloc] initWithRule:rule owner:self];
  v.matchHighlighted = rule == _matchedRule;
  return v;
}

- (BOOL)tableView:(NSTableView*)tableView shouldSelectRow:(NSInteger)row {
  return NO;
}

- (id<NSPasteboardWriting>)tableView:(NSTableView*)tableView pasteboardWriterForRow:(NSInteger)row {
  if ([self filtering] || !_store.enabled) {
    return nil;
  }
  NSPasteboardItem* item = [[NSPasteboardItem alloc] init];
  [item setString:_visibleRules[row].identifier forType:kRuleDragType];
  return item;
}

- (NSDragOperation)tableView:(NSTableView*)tableView
                validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)op {
  if ([self filtering] || !_store.enabled) {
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
  if (!s.length || [self filtering] || !_store.enabled) return NO;
  NSInteger from = [[_visibleRules valueForKey:@"identifier"] indexOfObject:s];
  if (from == NSNotFound) return NO;
  NSInteger to = row > from ? row - 1 : row;  // Dropped "above |row|".
  [self moveRuleAtRow:from toRow:to];
  return YES;
}

@end
