// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Settings > Shortcuts: the shortcut editor (the model is xn_shortcuts.h).

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

using namespace xnsettings;

namespace {

const CGFloat kListCardWidth = 404;
const CGFloat kExplainerWidth = 248;
const CGFloat kTableHeight = 360;
const CGFloat kRowHeight = kSettingsRowHeight;
const NSEventModifierFlags kMods = NSEventModifierFlagControl | NSEventModifierFlagOption |
                                   NSEventModifierFlagShift | NSEventModifierFlagCommand;

XNGlassView* Card(NSView* content, CGFloat width) {
  XNGlassView* card = [[XNGlassView alloc] initWithFrame:NSMakeRect(0, 0, width > 0 ? width : 300, 100)];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.cornerRadius = 12;
  content.translatesAutoresizingMaskIntoConstraints = NO;
  card.contentView = content;
  if (width > 0) {
    [card.widthAnchor constraintEqualToConstant:width].active = YES;
  }
  return card;
}

}  // namespace

#pragma mark - Key capsule

// "⌘T" in a rounded key cap; "---" when unset; "Type shortcut…" while recording.
@interface XNKeyCapsuleButton : NSButton
@property(nonatomic, copy) NSString* commandID;
// The command's name (read by VoiceOver with the keys).
@property(nonatomic, copy) NSString* commandTitle;
@property(nonatomic, copy) NSString* comboText;
@property(nonatomic) BOOL recording;
@property(nonatomic) BOOL readOnly;
@property(nonatomic) BOOL customized;
@end

@implementation XNKeyCapsuleButton

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.bordered = NO;
    self.title = @"";
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.focusRingType = NSFocusRingTypeNone;
    self.accessibilityRole = NSAccessibilityButtonRole;
  }
  return self;
}

- (NSString*)shownText {
  if (_recording) return @"Type shortcut…";
  return _comboText.length ? _comboText : @"---";
}

- (NSSize)intrinsicContentSize {
  NSDictionary* a = @{NSFontAttributeName : [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium]
                                                ?: [NSFont systemFontOfSize:12]};
  NSSize s = [self.shownText sizeWithAttributes:a];
  return NSMakeSize(MAX(54, ceil(s.width) + 20), 22);
}

- (void)setComboText:(NSString*)t { _comboText = [t copy]; [self changed]; }
- (void)setRecording:(BOOL)r { _recording = r; [self changed]; }
- (void)setReadOnly:(BOOL)r { _readOnly = r; self.enabled = !r; [self changed]; }
- (void)setCustomized:(BOOL)c { _customized = c; [self changed]; }

- (void)changed {
  [self invalidateIntrinsicContentSize];
  self.needsDisplay = YES;
  NSString* keys = _recording ? @"recording, press the new keys"
                              : (_comboText.length ? _comboText : @"not set");
  self.accessibilityLabel = _commandTitle.length
                                ? [NSString stringWithFormat:@"%@ shortcut: %@", _commandTitle, keys]
                                : [NSString stringWithFormat:@"Shortcut: %@", keys];
}

- (void)setCommandTitle:(NSString*)t { _commandTitle = [t copy]; [self changed]; }

- (void)drawRect:(NSRect)dirty {
  NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
  NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6];
  NSColor* fill = _recording ? [XNTheme.accent colorWithAlphaComponent:0.18]
                             : [NSColor.labelColor colorWithAlphaComponent:_readOnly ? 0.04 : 0.08];
  [fill setFill];
  [p fill];
  NSColor* stroke = _recording ? XNTheme.accent
                               : [NSColor.labelColor colorWithAlphaComponent:0.14];
  [stroke setStroke];
  p.lineWidth = _recording ? 1.5 : 1;
  [p stroke];
  NSColor* text = _readOnly ? NSColor.tertiaryLabelColor
                  : (_comboText.length || _recording) ? (_customized ? XNTheme.accent
                                                                     : NSColor.labelColor)
                                                      : NSColor.tertiaryLabelColor;
  NSMutableParagraphStyle* ps = [[NSMutableParagraphStyle alloc] init];
  ps.alignment = NSTextAlignmentCenter;
  // Never nil in the literal: a nil value raises inside drawRect and kills the app.
  NSDictionary* a = @{
    NSFontAttributeName : [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium]
        ?: [NSFont systemFontOfSize:12],
    NSForegroundColorAttributeName : text ?: NSColor.labelColor,
    NSParagraphStyleAttributeName : ps,
  };
  NSString* s = self.shownText;
  NSSize size = [s sizeWithAttributes:a];
  [s drawInRect:NSMakeRect(0, (NSHeight(self.bounds) - size.height) / 2, NSWidth(self.bounds), size.height)
      withAttributes:a];
}

@end

#pragma mark - Recorder

@class XNShortcutsPane;

// Invisible first responder while recording: every key goes to the pane.
@interface XNShortcutKeyCatcher : NSView <XNSettingsKeyCapturing>
@property(nonatomic, weak) XNShortcutsPane* pane;
@end

@interface XNShortcutsPane ()
- (void)catcherResigned;
@end

@implementation XNShortcutKeyCatcher
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)xn_captureKeyEvent:(NSEvent*)event {
  return [self.pane handleRecordingKeyEvent:event];
}
- (void)keyDown:(NSEvent*)event {
  if (![self.pane handleRecordingKeyEvent:event]) [super keyDown:event];
}
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  if (self.window.firstResponder == self && event.type == NSEventTypeKeyDown) {
    return [self.pane handleRecordingKeyEvent:event];
  }
  return [super performKeyEquivalent:event];
}
- (BOOL)resignFirstResponder {
  [self.pane catcherResigned];
  return YES;
}
@end

#pragma mark - Pane

@interface XNShortcutsPane () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@end

@interface XNShortcutCell : NSTableCellView
@property(nonatomic, strong) XNKeyCapsuleButton* capsule;
@property(nonatomic, strong) NSButton* priority;
@end

@implementation XNShortcutCell
@end

@implementation XNShortcutsPane {
  XNShortcutStore* _store;
  NSArray<NSString*>* _essentialsLines;
  NSArray<NSView*>* _cards;
  XNShortcutKeyCatcher* _catcher;
  BOOL _endingRecording;
  NSArray<XNShortcutSection*>* _sections;
  NSArray<NSString*>* _shownSpaceNames;
  NSMutableArray* _items;            // XNShortcutSection (header) or XNShortcutRow.
}

@synthesize exportURLHandler = _exportURLHandler;
@synthesize importURLHandler = _importURLHandler;

- (instancetype)init {
  if ((self = [super initWithIdentifier:@"shortcuts" title:@"Shortcuts" symbolName:@"keyboard"])) {
    for (NSString* name in @[ XNShortcutsDidChangeNotification, XNSpaceStoreDidChangeNotification,
                              XNSpaceListDidChangeNotification ]) {
      [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(sourceChanged:)
                                                name:name object:nil];
    }
  }
  return self;
}

- (void)sourceChanged:(NSNotification*)note {
  if (!self.viewLoaded) return;
  if (note.object == self.shortcutStore ||
      ((note.object == self.model || note.object == self.model.spaceList) &&
       ![_shownSpaceNames isEqualToArray:self.spaceNames])) {
    [self reloadRows];
  }
}

- (XNShortcutStore*)shortcutStore {
  return _store ?: XNShortcutStore.shared;
}

- (void)setShortcutStore:(XNShortcutStore*)store {
  _store = store;
  if (self.viewLoaded) [self reloadRows];
}

- (NSArray<XNShortcutSection*>*)shownSections { return _sections ?: @[]; }
- (NSArray<NSString*>*)essentialsLines { return _essentialsLines ?: @[]; }
- (NSArray<NSView*>*)cards { return _cards ?: @[]; }

- (NSArray<NSString*>*)spaceNames {
  id<XNBrowserModelProtocol> model = self.model;
  if (!model) return nil;
  NSMutableArray* names = [NSMutableArray array];
  for (XNSpace* space in model.spaceList.spaces) [names addObject:space.name ?: @""];
  return names;
}

#pragma mark Build

- (NSView*)buildView {
  _catcher = [[XNShortcutKeyCatcher alloc] initWithFrame:NSZeroRect];
  _catcher.pane = self;

  NSView* list = [self buildListCard];
  NSView* explainer = [self buildExplainer];
  _cards = @[ list, explainer ];
  NSStackView* body = XNHStack(@[ list, explainer ], 12);
  body.alignment = NSLayoutAttributeTop;
  NSView* container = WrapPane(@[ body ], @[]);
  [container addSubview:_catcher];
  [explainer.heightAnchor constraintEqualToAnchor:list.heightAnchor].active = YES;
  [self reloadRows];
  return container;
}

- (NSView*)buildListCard {
  _searchField = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
  _searchField.placeholderString = @"Search by name or shortcut";
  _searchField.translatesAutoresizingMaskIntoConstraints = NO;
  _searchField.delegate = self;
  _searchField.target = self;
  _searchField.action = @selector(searchChanged:);
  _searchField.sendsSearchStringImmediately = YES;
  _searchField.accessibilityLabel = @"Search shortcuts";
  // Search by shortcut: a labelled button next to the field (a bare record
  // glyph inside the field did not say what it does). While it listens it
  // turns accent and says so; the next key combination becomes the query.
  _recordSearchButton = XNCreateSecondaryButton(@"Search by Keys", self, @selector(recordSearchClicked:));
  _recordSearchButton.image = [NSImage imageWithSystemSymbolName:@"keyboard" accessibilityDescription:nil];
  _recordSearchButton.imagePosition = NSImageLeading;
  _recordSearchButton.imageHugsTitle = YES;
  _recordSearchButton.toolTip = @"Click, then press a key combination to find the command that uses it";
  _recordSearchButton.accessibilityLabel = @"Search by shortcut";
  _recordSearchButton.accessibilityHelp = @"Press a key combination to find the command bound to it";
  [_recordSearchButton setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
  [_searchField setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSStackView* searchRow = SettingRow(@[ _searchField, _recordSearchButton ], 8);

  _modeControl = [NSSegmentedControl segmentedControlWithLabels:@[ @"Name", @"Shortcut", @"Both" ]
                                            trackingMode:NSSegmentSwitchTrackingSelectOne
                                                  target:self
                                                  action:@selector(modeChanged:)];
  _modeControl.selectedSegment = XNShortcutSearchModeBoth;
  _modeControl.controlSize = NSControlSizeSmall;
  _modeControl.segmentDistribution = NSSegmentDistributionFillEqually;
  _modeControl.translatesAutoresizingMaskIntoConstraints = NO;
  _modeControl.toolTip = @"Search command names, key combinations, or both";

  _tableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, kListCardWidth - 16, kTableHeight)];
  _tableView.style = NSTableViewStylePlain;
  _tableView.rowHeight = kRowHeight;
  _tableView.intercellSpacing = NSMakeSize(0, 0);
  _tableView.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
  _tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  _tableView.floatsGroupRows = YES;
  NSScrollView* scroll = TableScroll(_tableView, @"shortcut", @"Shortcuts", self);
  scroll.autohidesScrollers = YES;
  [scroll.heightAnchor constraintEqualToConstant:kTableHeight].active = YES;

  _emptyLabel = XNLabel(@"No shortcuts match", BodyFont(), XNTheme.secondaryText);
  _emptyLabel.alignment = NSTextAlignmentCenter;
  _emptyLabel.hidden = YES;
  _warningLabel = Note(@"");
  _warningLabel.textColor = NSColor.systemOrangeColor;
  _warningLabel.preferredMaxLayoutWidth = kListCardWidth - 32;
  _warningLabel.hidden = YES;

  NSStackView* stack = XNVStack(@[ searchRow, _modeControl, scroll, _warningLabel ], 8);
  stack.edgeInsets = NSEdgeInsetsMake(12, 12, 12, 12);
  FillWidth(stack, @[ searchRow, _modeControl, scroll ]);
  [stack addSubview:_emptyLabel];
  XNActivate(@[
    [_emptyLabel.centerXAnchor constraintEqualToAnchor:scroll.centerXAnchor],
    [_emptyLabel.centerYAnchor constraintEqualToAnchor:scroll.centerYAnchor],
  ]);
  return Card(stack, kListCardWidth);
}

- (NSView*)keyCap:(NSString*)glyph size:(CGFloat)size {
  NSView* cap = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size, size)];
  cap.translatesAutoresizingMaskIntoConstraints = NO;
  cap.wantsLayer = YES;
  cap.layer.cornerRadius = 10;
  cap.layer.borderWidth = 1;
  cap.layer.borderColor = [NSColor.labelColor colorWithAlphaComponent:0.18].CGColor;
  cap.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.06].CGColor;
  cap.layer.shadowOpacity = 0.15;
  cap.layer.shadowRadius = 2;
  cap.layer.shadowOffset = CGSizeMake(0, -1);
  NSTextField* label = XNLabel(glyph, [NSFont systemFontOfSize:size * 0.42 weight:NSFontWeightMedium],
                               XNTheme.primaryText);
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [cap addSubview:label];
  XNActivate(@[
    [cap.widthAnchor constraintEqualToConstant:size],
    [cap.heightAnchor constraintEqualToConstant:size],
    [label.centerXAnchor constraintEqualToAnchor:cap.centerXAnchor],
    [label.centerYAnchor constraintEqualToAnchor:cap.centerYAnchor],
  ]);
  cap.accessibilityElement = NO;
  return cap;
}

- (NSView*)buildExplainer {
  NSStackView* caps = XNHStack(@[ [self keyCap:@"⌃" size:46], [self keyCap:@"⌘" size:56],
                              [self keyCap:@"K" size:46] ], 8);
  caps.alignment = NSLayoutAttributeBottom;
  NSTextField* title = XNLabel(@"Custom Shortcuts", [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
                               XNTheme.primaryText);
  NSTextField* text = Note(@"Click a shortcut to record a new one: press the keys, Esc to cancel, "
                           @"Delete to remove it. Shortcuts with a globe let the website use the keys "
                           @"first; click it to give Xenon priority. Shortcuts apply to every profile.");
  text.preferredMaxLayoutWidth = kExplainerWidth - 32;
  _resetAllButton = XNCreateSecondaryButton(@"Reset All Shortcuts", self, @selector(resetAllClicked:));
  _moreButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"ellipsis.circle"
                                               accessibilityDescription:@"More"]
                                        ?: [[NSImage alloc] init]
                             target:self
                             action:@selector(moreClicked:)];
  _moreButton.bordered = NO;
  _moreButton.toolTip = @"Export, import or restore shortcuts";
  _moreButton.accessibilityLabel = @"More shortcut actions";
  _moreButton.translatesAutoresizingMaskIntoConstraints = NO;
  _moreMenu = [[NSMenu alloc] initWithTitle:@"Shortcuts"];
  NSMenuItem* exp = [_moreMenu addItemWithTitle:@"Export Shortcuts…" action:@selector(exportClicked:)
                                  keyEquivalent:@""];
  exp.target = self;
  NSMenuItem* imp = [_moreMenu addItemWithTitle:@"Import Shortcuts…" action:@selector(importClicked:)
                                  keyEquivalent:@""];
  imp.target = self;
  [_moreMenu addItem:NSMenuItem.separatorItem];
  NSMenu* restore = [[NSMenu alloc] initWithTitle:@"Restore Defaults For"];
  for (NSInteger i = 0; i < XNShortcutCategoryCount; ++i) {
    NSMenuItem* item = [restore addItemWithTitle:XNShortcutCategoryTitle((XNShortcutCategory)i)
                                          action:@selector(restoreCategoryClicked:)
                                   keyEquivalent:@""];
    item.target = self;
    item.tag = i;
  }
  NSMenuItem* restoreItem = [_moreMenu addItemWithTitle:@"Restore Defaults For" action:nil keyEquivalent:@""];
  restoreItem.submenu = restore;

  NSStackView* buttons = XNHStack(@[ _resetAllButton, _moreButton ], 8);
  NSStackView* stack = XNVStack(@[ caps, title, text, XNFlexibleSpacer(), buttons ], 10);
  stack.alignment = NSLayoutAttributeCenterX;
  stack.edgeInsets = NSEdgeInsetsMake(24, 16, 16, 16);
  text.alignment = NSTextAlignmentCenter;
  return Card(stack, kExplainerWidth);
}

#pragma mark Rows

- (void)reloadRows {
  if (!_tableView) return;
  XNShortcutStore* store = self.shortcutStore;
  NSString* query = _recordingSearch ? @"" : (_searchField.stringValue ?: @"");
  XNShortcutSearchMode mode = (XNShortcutSearchMode)MAX(0, _modeControl.selectedSegment);
  _shownSpaceNames = self.spaceNames;
  _sections = XNShortcutSearch(store, _shownSpaceNames, query, mode);
  _items = [NSMutableArray array];
  for (XNShortcutSection* section in _sections) {
    [_items addObject:section];
    [_items addObjectsFromArray:section.rows];
  }
  _emptyLabel.hidden = _items.count > 0;
  [_tableView reloadData];
}

- (NSView*)headerViewFor:(XNShortcutSection*)section {
  NSView* v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kListCardWidth - 24, kRowHeight)];
  NSTextField* l = XNLabel(section.title.uppercaseString, [XNTheme fontOfSize:11 weight:NSFontWeightSemibold],
                           XNTheme.secondaryText);
  l.translatesAutoresizingMaskIntoConstraints = NO;
  v.accessibilityElement = YES;
  v.accessibilityRole = NSAccessibilityStaticTextRole;
  v.accessibilityLabel = section.title;
  [v addSubview:l];
  XNActivate(@[
    [l.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:6],
    [l.bottomAnchor constraintEqualToAnchor:v.bottomAnchor constant:-4],
  ]);
  return v;
}

- (NSView*)viewForRow:(XNShortcutRow*)row store:(XNShortcutStore*)store {
  NSString* identifier = row.command.identifier;
  BOOL priority = row.command.editable && [store offersPriorityForCommand:identifier];
  NSString* reuseID = priority ? @"shortcut-priority" : @"shortcut";
  XNShortcutCell* v = [_tableView makeViewWithIdentifier:reuseID owner:self];
  if (!v) {
    v = [[XNShortcutCell alloc] initWithFrame:NSMakeRect(0, 0, kListCardWidth - 24, kRowHeight)];
    NSTextField* name = XNLabel(@"", BodyFont(), XNTheme.primaryText);
    name.lineBreakMode = NSLineBreakByTruncatingTail;
    name.translatesAutoresizingMaskIntoConstraints = NO;
    [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    XNKeyCapsuleButton* capsule = [[XNKeyCapsuleButton alloc] initWithFrame:NSMakeRect(0, 0, 60, 22)];
    capsule.target = self;
    capsule.action = @selector(capsuleClicked:);
    v.accessibilityElement = YES;
    v.accessibilityRole = NSAccessibilityGroupRole;
    v.identifier = reuseID;
    v.capsule = capsule;
    v.textField = name;
    [v addSubview:name];
    [v addSubview:capsule];
    NSMutableArray* constraints = [@[
      [name.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:6],
      [name.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
      [capsule.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-4],
      [capsule.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
    ] mutableCopy];
    NSView* rightOfName = capsule;
    if (priority) {
      NSButton* p = [NSButton buttonWithTitle:@"" target:self action:@selector(priorityClicked:)];
      p.imagePosition = NSImageOnly;
      v.priority = p;
      p.bordered = NO;
      p.translatesAutoresizingMaskIntoConstraints = NO;
      [v addSubview:p];
      [constraints addObjectsFromArray:@[
        [p.trailingAnchor constraintEqualToAnchor:capsule.leadingAnchor constant:-6],
        [p.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
        [p.widthAnchor constraintEqualToConstant:18],
      ]];
      rightOfName = p;
    }
    [constraints addObject:[name.trailingAnchor constraintLessThanOrEqualToAnchor:rightOfName.leadingAnchor
                                                                         constant:-8]];
    XNActivate(constraints);
  }
  v.textField.stringValue = row.title;
  v.textField.textColor = row.command.editable ? XNTheme.primaryText : XNTheme.secondaryText;
  v.accessibilityLabel = row.title;
  XNKeyCapsuleButton* capsule = v.capsule;
  capsule.commandID = identifier;
  capsule.commandTitle = row.title;
  capsule.comboText = row.combo.canonicalString ?: @"";
  capsule.readOnly = !row.command.editable;
  capsule.customized = row.customized;
  capsule.recording = [_recordingCommandID isEqualToString:identifier];
  capsule.toolTip = row.command.editable ? @"Click to record a new shortcut"
                                         : @"Chromium's shortcut (read-only)";
  capsule.accessibilityHelp = capsule.toolTip;
  if (NSButton* p = v.priority) {
    BOOL website = [store priorityForCommand:identifier] == XNShortcutPriorityWebsite;
    NSString* symbol = website ? @"globe" : @"macwindow";
    NSString* tip = website ? @"The website takes priority: pages that use these keys get them first"
                            : @"Xenon takes priority: the keys never reach the page";
    p.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tip];
    p.toolTip = tip;
    p.accessibilityLabel = [NSString stringWithFormat:@"%@: %@", row.title, tip];
    p.accessibilityHelp = @"Toggles who gets the keys first when a page uses them too";
    p.identifier = identifier;
    p.state = website ? NSControlStateValueOn : NSControlStateValueOff;
    p.contentTintColor = website ? XNTheme.accent : XNTheme.secondaryText;
  }
  return v;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
  return (NSInteger)_items.count;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
  if (row < 0 || row >= (NSInteger)_items.count) return nil;
  id item = _items[row];
  return [item isKindOfClass:XNShortcutSection.class] ? [self headerViewFor:item]
                                                     : [self viewForRow:item store:self.shortcutStore];
}

- (BOOL)tableView:(NSTableView*)tableView isGroupRow:(NSInteger)row {
  return row >= 0 && row < (NSInteger)_items.count && [_items[row] isKindOfClass:XNShortcutSection.class];
}

- (BOOL)tableView:(NSTableView*)tableView shouldSelectRow:(NSInteger)row {
  return NO;
}

- (XNShortcutCell*)cellForCommand:(NSString*)commandID {
  for (NSUInteger i = 0; i < _items.count; ++i) {
    XNShortcutRow* row = _items[i];
    if ([row isKindOfClass:XNShortcutRow.class] && [row.command.identifier isEqualToString:commandID]) {
      return (XNShortcutCell*)[_tableView viewAtColumn:0 row:i makeIfNecessary:YES];
    }
  }
  return nil;
}

- (NSButton*)capsuleForCommand:(NSString*)commandID {
  return [self cellForCommand:commandID].capsule;
}

- (NSButton*)priorityButtonForCommand:(NSString*)commandID {
  return [self cellForCommand:commandID].priority;
}

- (NSString*)titleForCommand:(NSString*)commandID {
  XNKeyCapsuleButton* capsule = [self cellForCommand:commandID].capsule;
  return capsule.readOnly ? nil : capsule.commandTitle;
}

#pragma mark Search

- (void)controlTextDidChange:(NSNotification*)note {
  [self reloadRows];
}

- (void)searchChanged:(id)sender {
  [self reloadRows];
}

- (void)modeChanged:(id)sender {
  [self reloadRows];
}

- (void)setSearchText:(NSString*)text mode:(XNShortcutSearchMode)mode {
  (void)self.view;
  _searchField.stringValue = text ?: @"";
  _modeControl.selectedSegment = mode;
  [self reloadRows];
}

- (void)recordSearchClicked:(id)sender {
  [self beginRecordingSearch];
}

#pragma mark Recording

- (void)showWarning:(NSString*)text {
  _warningLabel.stringValue = text ?: @"";
  _warningLabel.hidden = text.length == 0;
}

- (void)beginRecordingForCommand:(NSString*)commandID {
  (void)self.view;
  if (![XNShortcutRegistry commandWithIdentifier:commandID].editable) return;
  [self cancelRecording];
  _recordingCommandID = [commandID copy];
  [self showWarning:@""];
  [self cellForCommand:commandID].capsule.recording = YES;
  [self takeKeyboard];
}

- (void)beginRecordingSearch {
  (void)self.view;
  [self cancelRecording];
  _recordingSearch = YES;
  _searchField.placeholderString = @"Press the keys now (Esc cancels)";
  _searchField.stringValue = @"";
  [self showRecordSearchListening:YES];
  [self takeKeyboard];
}

// The Search by Keys button while it listens: accent, "Press Keys…".
- (void)showRecordSearchListening:(BOOL)on {
  if (!_recordSearchButton) return;
  _recordSearchButton.title = on ? @"Press Keys…" : @"Search by Keys";
  _recordSearchButton.image = [NSImage imageWithSystemSymbolName:on ? @"record.circle.fill" : @"keyboard"
                                  accessibilityDescription:nil];
  _recordSearchButton.contentTintColor = on ? XNTheme.accent : nil;
  if (@available(macOS 26.0, *)) {
    _recordSearchButton.tintProminence = on ? NSTintProminencePrimary : NSTintProminenceAutomatic;
    _recordSearchButton.bezelColor = on ? XNTheme.accent : nil;
  }
  _recordSearchButton.accessibilityValue = on ? @"listening" : nil;
}

- (void)takeKeyboard {
  NSWindow* w = _catcher.window;
  if (w && w.firstResponder != _catcher) [w makeFirstResponder:_catcher];
}

- (void)endRecording {
  BOOL wasRecording = _recordingCommandID || _recordingSearch;
  if (_recordingCommandID) [self cellForCommand:_recordingCommandID].capsule.recording = NO;
  _recordingCommandID = nil;
  _recordingSearch = NO;
  _searchField.placeholderString = @"Search by name or shortcut";
  [self showRecordSearchListening:NO];
  if (wasRecording && _catcher.window.firstResponder == _catcher) {
    _endingRecording = YES;
    [_catcher.window makeFirstResponder:nil];
    _endingRecording = NO;
  }
}

- (void)cancelRecording {
  [self endRecording];
}

- (void)catcherResigned {
  if (!_endingRecording) [self endRecording];
}

- (BOOL)handleRecordingKeyEvent:(NSEvent*)event {
  if (!_recordingCommandID && !_recordingSearch) return NO;
  if (event.type != NSEventTypeKeyDown) return YES;
  XNKeyCombo* combo = [XNKeyCombo comboWithEvent:event];
  const NSEventModifierFlags mods = event.modifierFlags & kMods;
  if (!mods && [combo.key isEqualToString:@"⎋"]) {
    [self cancelRecording];
    return YES;
  }
  if (!mods && ([combo.key isEqualToString:@"⌫"] || [combo.key isEqualToString:@"⌦"])) {
    if (_recordingSearch) {
      [self endRecording];
      _searchField.stringValue = @"";
      [self reloadRows];
    } else {
      NSString* identifier = _recordingCommandID;
      [self endRecording];
      [self.shortcutStore clearCommand:identifier];
      [self reloadRows];
    }
    return YES;
  }
  if (!combo) return YES;  // A key Xenon cannot name: keep listening.
  if (_recordingSearch) {
    [self endRecording];
    _searchField.stringValue = combo.canonicalString;
    [self reloadRows];
    return YES;
  }
  NSString* identifier = _recordingCommandID;
  [self endRecording];
  XNShortcutCheck* check = [self.shortcutStore setCombo:combo forCommand:identifier];
  [self reloadRows];
  [self showWarning:check.ok ? @"" : check.message];
  return YES;
}

- (void)capsuleClicked:(XNKeyCapsuleButton*)sender {
  if ([_recordingCommandID isEqualToString:sender.commandID]) {
    [self cancelRecording];
    return;
  }
  [self beginRecordingForCommand:sender.commandID];
}

- (void)priorityClicked:(NSButton*)sender {
  [self togglePriorityForCommand:sender.identifier];
}

- (void)togglePriorityForCommand:(NSString*)commandID {
  XNShortcutStore* store = self.shortcutStore;
  XNShortcutPriority p = [store priorityForCommand:commandID];
  [store setPriority:p == XNShortcutPriorityWebsite ? XNShortcutPriorityXenon : XNShortcutPriorityWebsite
          forCommand:commandID];
  [self reloadRows];
}

#pragma mark Essentials

- (void)showEssentials:(id)sender {
  (void)self.view;
  [self closeEssentials];
  XNShortcutStore* store = self.shortcutStore;
  NSMutableArray<NSString*>* lines = [NSMutableArray array];
  NSMutableArray<NSView*>* rows = [NSMutableArray array];
  NSTextField* title = XNLabel(@"Essential Shortcuts", [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
                               XNTheme.primaryText);
  [rows addObject:title];
  for (NSString* identifier in XNShortcutRegistry.essentialCommandIDs) {
    XNShortcutCommand* c = [XNShortcutRegistry commandWithIdentifier:identifier];
    NSString* name = [XNShortcutRegistry displayNameForCommand:c spaceNames:[self spaceNames]];
    NSString* keys = [store comboForCommand:identifier].canonicalString ?: @"---";
    [lines addObject:[NSString stringWithFormat:@"%@\t%@", name, keys]];
    XNKeyCapsuleButton* cap = [[XNKeyCapsuleButton alloc] initWithFrame:NSMakeRect(0, 0, 60, 22)];
    cap.comboText = [store comboForCommand:identifier].canonicalString ?: @"";
    cap.readOnly = YES;
    NSStackView* row = XNHStack(@[ Body(name), XNFlexibleSpacer(), cap ], 12);
    [rows addObject:row];
  }
  NSButton* done = XNCreatePrimaryButton(@"Done", self, @selector(closeEssentials));
  done.keyEquivalent = @"\r";
  NSStackView* footer = XNHStack(@[ XNFlexibleSpacer(), done ], 8);
  [rows addObject:footer];
  NSStackView* stack = XNVStack(rows, 10);
  stack.edgeInsets = NSEdgeInsetsMake(20, 24, 20, 24);
  FillWidth(stack, [rows subarrayWithRange:NSMakeRange(1, rows.count - 1)]);
  NSPanel* panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 420)
                                              styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered
                                                  defer:YES];
  panel.releasedWhenClosed = NO;
  panel.title = @"Essential Shortcuts";
  NSView* content = [[NSView alloc] init];
  [content addSubview:stack];
  XNPinEdges(stack, content, NSEdgeInsetsMake(0, 0, 0, 0));
  [stack.widthAnchor constraintEqualToConstant:380].active = YES;
  panel.contentView = content;
  [content layoutSubtreeIfNeeded];
  [panel setContentSize:stack.fittingSize];
  _essentialsLines = lines;
  _essentialsSheet = panel;
  if (NSWindow* host = self.hostWindow ?: _tableView.window) {
    [host beginSheet:panel completionHandler:nil];
  }
}

- (void)closeEssentials {
  NSWindow* sheet = _essentialsSheet;
  _essentialsSheet = nil;
  if (sheet.sheetParent) {
    [sheet.sheetParent endSheet:sheet];
  }
  [sheet orderOut:nil];
}

#pragma mark Reset, export, import

- (void)resetAllClicked:(id)sender {
  NSWindow* host = self.hostWindow ?: _tableView.window;
  if (!host) {
    [self resetAllShortcuts];
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Reset all shortcuts?";
  alert.informativeText = @"Every shortcut goes back to Xenon's default. This affects every profile.";
  [alert addButtonWithTitle:@"Reset All"];
  [alert addButtonWithTitle:@"Cancel"];
  __weak XNShortcutsPane* weakSelf = self;
  [alert beginSheetModalForWindow:host
                completionHandler:^(NSModalResponse r) {
                  if (r == NSAlertFirstButtonReturn) [weakSelf resetAllShortcuts];
                }];
}

- (void)resetAllShortcuts {
  [self cancelRecording];
  [self.shortcutStore resetAll];
  [self showWarning:@""];
  [self reloadRows];
}

- (void)restoreCategoryClicked:(NSMenuItem*)sender {
  [self restoreCategory:(XNShortcutCategory)sender.tag];
}

- (void)restoreCategory:(XNShortcutCategory)category {
  [self cancelRecording];
  NSArray<NSString*>* cleared = [self.shortcutStore resetCategory:category];
  NSMutableArray* names = [NSMutableArray array];
  for (NSString* identifier in cleared) {
    [names addObject:[NSString stringWithFormat:@"“%@”",
                                                [XNShortcutRegistry commandWithIdentifier:identifier].name]];
  }
  [self reloadRows];
  [self showWarning:names.count ? [NSString stringWithFormat:@"%@ lost its shortcut: a restored default "
                                                             @"uses it now.",
                                                             [names componentsJoinedByString:@", "]]
                                : @""];
}

- (void)moreClicked:(NSButton*)sender {
  [_moreMenu popUpMenuPositioningItem:nil
                           atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4)
                               inView:sender];
}

- (void)exportClicked:(id)sender {
  if (_exportURLHandler) {
    if (NSURL* url = _exportURLHandler()) [self exportShortcutsToURL:url];
    return;
  }
  __weak XNShortcutsPane* weakSelf = self;
  PickJSON(self.hostWindow, @"Xenon Shortcuts.json", ^(NSURL* url) {
    [weakSelf exportShortcutsToURL:url];
  });
}

- (void)importClicked:(id)sender {
  if (_importURLHandler) {
    if (NSURL* url = _importURLHandler()) [self importShortcutsFromURL:url];
    return;
  }
  __weak XNShortcutsPane* weakSelf = self;
  PickJSON(self.hostWindow, nil, ^(NSURL* url) { [weakSelf importShortcutsFromURL:url]; });
}

- (BOOL)exportShortcutsToURL:(NSURL*)url {
  NSData* data = [self.shortcutStore exportJSON];
  NSError* error = nil;
  BOOL ok = data && [data writeToURL:url options:NSDataWritingAtomic error:&error];
  [self showWarning:ok ? @"" : [NSString stringWithFormat:@"Couldn't export: %@",
                                                          error.localizedDescription ?: @"write failed"]];
  return ok;
}

- (BOOL)importShortcutsFromURL:(NSURL*)url {
  [self cancelRecording];
  NSData* data = [NSData dataWithContentsOfURL:url];
  NSString* error = nil;
  BOOL ok = data && [self.shortcutStore importJSON:data error:&error];
  [self reloadRows];
  [self showWarning:ok ? @"" : [NSString stringWithFormat:@"Couldn't import: %@",
                                                          error ?: @"the file could not be read."]];
  return ok;
}

#pragma mark Pane

- (void)willShow {
  [self.shortcutStore reload];
  [self reloadRows];
}

- (void)didHide {
  [self cancelRecording];
  [self closeEssentials];
}

- (void)invalidate {
  [self cancelRecording];
  [self closeEssentials];
  [super invalidate];
  _searchField = nil;
  _recordSearchButton = nil;
  _modeControl = nil;
  _tableView = nil;
  _emptyLabel = nil;
  _warningLabel = nil;
  _resetAllButton = nil;
  _moreButton = nil;
  _moreMenu = nil;
  _cards = nil;
  _catcher = nil;
  _items = nil;
}

@end
