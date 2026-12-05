// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The Pathfinder rules editor (the Links pane's content): rule rows and the
// settings view. Declared in xn_settings_window.h.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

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

@interface XNPathfinderRuleRowView () <NSTextFieldDelegate>
- (instancetype)initWithRule:(XNPathfinderRule*)rule
                       store:(XNPathfinderStore*)store
                    profiles:(NSArray<XNPathfinderProfile*>* (^)(void))profiles;
- (void)reloadTargets;
@property(nonatomic) BOOL matchHighlighted;
@property(nonatomic, copy, nullable) void (^onEdited)(void);
// Runs the store write of an edit made in this row. The settings view uses it
// to ignore the store's own change notification for that write: reloading the
// table under a field being typed in would end the edit after one character.
@property(nonatomic, copy, nullable) void (^wrapEdit)(void (^write)(void));
@property(nonatomic, copy, nullable) void (^onDuplicate)(void);
@property(nonatomic, copy, nullable) void (^onDelete)(void);
@end

namespace {
const CGFloat kEnabledW = 22, kModeW = 96, kTargetW = 164, kActionW = 82, kAlwaysW = 40, kIconW = 26;
}

@implementation XNPathfinderRuleRowView {
  XNPathfinderRule* _rule;
  __weak XNPathfinderStore* _store;
  NSArray<XNPathfinderProfile*>* (^_profiles)(void);
  BOOL _missing;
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

- (instancetype)initWithRule:(XNPathfinderRule*)rule
                       store:(XNPathfinderStore*)store
                    profiles:(NSArray<XNPathfinderProfile*>* (^)(void))profiles {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 600, 40)])) {
    _rule = rule;
    _store = store;
    _profiles = [profiles copy];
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
- (BOOL)isMissingProfile { return _missing; }

- (void)setMatchHighlighted:(BOOL)on {
  _highlight.hidden = !on;
  _highlight.borderColor = XNTheme.accent;
  _highlight.fillColor = [XNTheme.accent colorWithAlphaComponent:0.08];
}

- (void)reloadTargets {
  [_target removeAllItems];
  NSArray<XNPathfinderProfile*>* profiles = _profiles ? _profiles() : _store.profiles;
  BOOL found = NO;
  for (XNPathfinderProfile* p in profiles) {
    [_target addItemWithTitle:ProfileTitle(p)];
    _target.lastItem.representedObject = p.identifier;
    _target.lastItem.image = DotImage(p.color);
    found |= [p.identifier isEqualToString:_rule.targetProfileID ?: @""];
  }
  // A rule whose profile is gone keeps pointing at it (nothing is rewritten
  // behind the user's back) and says so.
  _missing = _rule.targetProfileID && !found;
  if (_missing) {
    NSString* name = _rule.targetProfileName ?: _rule.targetProfileID;
    [_target insertItemWithTitle:[NSString stringWithFormat:@"Missing profile (%@)", name] atIndex:0];
    NSMenuItem* first = _target.itemArray.firstObject;
    first.representedObject = _rule.targetProfileID;
    first.image = [XNTheme symbol:@"exclamationmark.triangle.fill" pointSize:11 weight:NSFontWeightRegular];
  }
  if (_target.numberOfItems == 0) {
    [_target addItemWithTitle:@"No profiles"];
  }
  for (NSMenuItem* item in _target.itemArray) {
    if ([item.representedObject isEqual:_rule.targetProfileID]) {
      [_target selectItem:item];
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
                                                       _mode.titleOfSelectedItem ?: @"",
                                                       _action.titleOfSelectedItem ?: @"",
                                                       _rule.enabled ? @"" : @", disabled",
                                                       error ? @", invalid pattern" : @""];
  _enabled.accessibilityLabel = [NSString stringWithFormat:@"Enable rule %@", name];
  _enabled.accessibilityHelp = @"Turns this rule on or off";
  _pattern.accessibilityLabel = @"Pattern";
  _pattern.accessibilityHelp = error ?: @"The link or part of a link this rule matches";
  _mode.accessibilityLabel = [NSString stringWithFormat:@"Match mode for %@", name];
  _mode.accessibilityHelp = @"Contains, wildcard or regular expression";
  _target.accessibilityLabel = [NSString stringWithFormat:@"Profile for %@", name];
  _target.accessibilityHelp = @"The profile that opens matching links";
  _action.accessibilityLabel = [NSString stringWithFormat:@"Action for %@", name];
  _action.accessibilityHelp = @"Ask first, open automatically, or ignore matching links";
  _always.accessibilityLabel = [NSString stringWithFormat:@"Always route %@, even if this profile can open it", name];
  _always.accessibilityHelp = _always.toolTip;
  _duplicate.accessibilityLabel = [NSString stringWithFormat:@"Duplicate rule %@", name];
  _duplicate.accessibilityHelp = @"Adds a copy of this rule below it";
  _delete.accessibilityLabel = [NSString stringWithFormat:@"Delete rule %@", name];
  _delete.accessibilityHelp = @"Removes this rule";
}

- (void)syncState {
  [self updateAccessibility];
  NSString* error = _rule.validityError;
  _pattern.textColor = error ? NSColor.systemRedColor : NSColor.labelColor;
  _pattern.toolTip = error;
  _target.enabled = _rule.action != XNPathfinderActionIgnore;
  _target.toolTip = _missing && _rule.action != XNPathfinderActionIgnore
                        ? @"This profile no longer exists, so the rule does nothing. Pick another profile."
                        : nil;
}

- (void)commit {
  if (_wrapEdit) {
    _wrapEdit(^{ [self->_store ruleDidChange:self->_rule]; });
  } else {
    [_store ruleDidChange:_rule];
  }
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
    [self reloadTargets];  // the row's own edits skip the table reload: refresh the missing state here
  }
}

- (void)actionChanged:(NSPopUpButton*)sender {
  _rule.action = (XNPathfinderAction)sender.indexOfSelectedItem;
  if (_rule.action != XNPathfinderActionIgnore && !_rule.targetProfileID) {
    NSArray<XNPathfinderProfile*>* profiles = _profiles ? _profiles() : _store.profiles;
    _rule.targetProfileID = profiles.firstObject.identifier;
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
  __weak id<XNBrowserModelProtocol> _model;
  NSArray<XNPathfinderProfile*>* _profiles;
  NSString* _profilesSignature;
  NSArray<XNGlassView*>* _cards;
  NSTextField* _scope;
  NSTextField* _missingBanner;
  id _modelObserver;
  id _registryObserver;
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
  return [self initWithStore:store model:nil];
}

- (instancetype)initWithStore:(XNPathfinderStore*)store model:(id<XNBrowserModelProtocol>)model {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, kPaneWidth, 640)])) {
    _store = store;
    _model = model;
    _rows = [NSMutableArray array];
    _profiles = [self currentProfiles];
    _profilesSignature = ProfilesSignature(_profiles);
    [self build];
    __weak XNPathfinderSettingsView* weakSelf = self;
    if (model) {
      _modelObserver = [NSNotificationCenter.defaultCenter
          addObserverForName:XNSpaceStoreDidChangeNotification
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification* note) {
                    // Any Space of the window may post; only the profile list matters.
                    [weakSelf reloadProfiles];
                  }];
      // Chromium: the Space registry posts this for a profile rename, which
      // does not change the model's structure (so no model notification).
      // Named by string: the registry lives in the Chromium-only part.
      _registryObserver = [NSNotificationCenter.defaultCenter
          addObserverForName:@"XNSpaceRegistryDidChangeNotification"
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification*) {
                    [weakSelf reloadProfiles];
                  }];
    }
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
  if (_modelObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_modelObserver];
  }
  if (_registryObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_registryObserver];
  }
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

- (NSArray<XNPathfinderProfile*>*)pickerProfiles { return _profiles; }

- (XNPathfinderProfile*)profileWithID:(NSString*)identifier {
  if (!identifier) {
    return nil;
  }
  for (XNPathfinderProfile* p in _profiles) {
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
  _profiles = now;
  _profilesSignature = sig;
  // Only the pickers change; the rows (and any text being edited) stay.
  for (XNPathfinderRuleRowView* row in _rows) {
    [row reloadTargets];
  }
  [self updateMissingBanner];
  [self updateTestResult];
}

- (void)updateMissingBanner {
  NSInteger n = 0;
  for (XNPathfinderRule* r in _store.rules) {
    n += r.targetProfileID && r.action != XNPathfinderActionIgnore && ![self profileWithID:r.targetProfileID];
  }
  _missingBanner.hidden = n == 0;
  _missingBanner.stringValue =
      n == 1 ? @"1 rule points at a profile that no longer exists. It does nothing until you pick another profile."
             : [NSString stringWithFormat:@"%ld rules point at a profile that no longer exists. They do nothing until you pick another profile.", (long)n];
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
- (NSTextField*)scopeLabel { return _scope; }
- (NSTextField*)missingProfileBanner { return _missingBanner; }
- (NSArray<XNGlassView*>*)cards { return _cards; }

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
  // The pattern column takes the slack, as the row's pattern field does.
  [hdr[1] setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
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

  NSTextField* subtitle = Note(@"Send links to the profile they belong to. The first matching rule wins; "
                               @"rules apply to the top-level page only, never in private windows, "
                               @"and only when this profile could not open the page (not a normal "
                               @"200), unless the rule's Always box is ticked.");
  _scope = Note(@"Links rules are shared by all profiles: they are kept once for the whole app, "
                @"not per profile.");
  _scope.font = [XNTheme fontOfSize:12 weight:NSFontWeightMedium];
  _missingBanner = Note(@"");
  _missingBanner.textColor = NSColor.systemOrangeColor;
  _missingBanner.hidden = YES;
  _missingBanner.accessibilityLabel = @"Rules with a missing profile";

  NSStackView* r1 = FormRow(@"Enable Pathfinder", _enabledSwitch);
  NSStackView* r2 = FormRow(@"Auto routing (Auto rules open the link without asking)", _autoSwitch);
  NSStackView* r3 = FormRow(@"Close the original tab after switching, if it was opened for the link", _closeSwitch);
  NSStackView* r4 = FormRow(@"Check access across profiles (Google Docs, Drive…)", _smartSwitch);
  NSStackView* toolbar = HRow(@[ _search, _add ], 8);
  NSStackView* test = HRow(@[ _testField ], 8);
  NSStackView* bottom = HRow(@[ _testResult, XNFlexibleSpacer(), _import, _export ], 8);

  // Card 1: the switches. Card 2: the rules.
  NSTextField* routingTitle = CardHeading(@"Routing");
  NSStackView* routing = VStack(@[ routingTitle, r1, r2, r3, r4, _privacyNotice ], 8);
  routing.edgeInsets = NSEdgeInsetsMake(12, 14, 14, 14);
  [routing setCustomSpacing:4 afterView:routingTitle];
  FillWidth(routing, @[ r1, r2, r3, r4, _privacyNotice ]);
  XNGlassView* routingCard = GlassCard(routing);

  NSTextField* rulesTitle = CardHeading(@"Rules");
  [_scroll.heightAnchor constraintEqualToConstant:kRulesHeight].active = YES;
  NSStackView* rules = VStack(@[ rulesTitle, toolbar, _missingBanner, header, _scroll, test, bottom ], 8);
  rules.edgeInsets = NSEdgeInsetsMake(12, 14, 14, 14);
  [rules setCustomSpacing:4 afterView:rulesTitle];
  [rules setCustomSpacing:2 afterView:header];
  FillWidth(rules, @[ toolbar, _missingBanner, header, _scroll, test, bottom ]);
  XNGlassView* rulesCard = GlassCard(rules);
  _cards = @[ routingCard, rulesCard ];

  NSStackView* stack = VStack(@[ subtitle, _scope, routingCard, rulesCard ], 10);
  stack.edgeInsets = NSEdgeInsetsMake(20, 16, 20, 16);
  [stack setCustomSpacing:4 afterView:subtitle];
  [stack setCustomSpacing:14 afterView:_scope];
  [self addSubview:stack];
  // Pinned top and sides; the bottom follows the content, so the view's fitting
  // height is the stack's (the pane's height).
  [stack.topAnchor constraintEqualToAnchor:self.topAnchor].active = YES;
  [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor].active = YES;
  [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor].active = YES;
  [stack.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor].active = YES;
  FillWidth(stack, @[ subtitle, _scope, routingCard, rulesCard ]);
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
  [self reloadProfiles];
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
    XNPathfinderProfile* p = [self profileWithID:r.targetProfileID];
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
  [self updateMissingBanner];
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
                                            targetProfile:_profiles.firstObject.identifier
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
  __weak XNPathfinderSettingsView* weakSelf = self;
  XNPathfinderRuleRowView* v = [[XNPathfinderRuleRowView alloc]
      initWithRule:rule
             store:_store
          profiles:^NSArray<XNPathfinderProfile*>* {
            return weakSelf.pickerProfiles ?: @[];
          }];
  __weak XNPathfinderRule* weakRule = rule;
  v.onEdited = ^{
    XNPathfinderSettingsView* s = weakSelf;
    if (s) {
      [s updateMissingBanner];
      [s updateTestResult];
    }
  };
  v.wrapEdit = ^(void (^write)(void)) {
    XNPathfinderSettingsView* s = weakSelf;
    BOOL was = s ? s->_selfChange : NO;
    if (s) s->_selfChange = YES;
    write();
    if (s) s->_selfChange = was;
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
