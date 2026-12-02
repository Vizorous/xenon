// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Settings > Shortcuts: the shortcut editor (the model is xn_shortcuts.h).

#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"

using namespace xnsettings;

namespace {

const CGFloat kListCardWidth = 404;
const CGFloat kExplainerWidth = 248;
const CGFloat kTableHeight = 300;
const CGFloat kRowHeight = 30;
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
  NSDictionary* a = @{NSFontAttributeName : [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium]};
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
  NSColor* fill = _recording ? [NSColor.controlAccentColor colorWithAlphaComponent:0.18]
                             : [NSColor.labelColor colorWithAlphaComponent:_readOnly ? 0.04 : 0.08];
  [fill setFill];
  [p fill];
  NSColor* stroke = _recording ? NSColor.controlAccentColor
                               : [NSColor.labelColor colorWithAlphaComponent:0.14];
  [stroke setStroke];
  p.lineWidth = _recording ? 1.5 : 1;
  [p stroke];
  NSColor* text = _readOnly ? NSColor.tertiaryLabelColor
                  : (_comboText.length || _recording) ? (_customized ? NSColor.controlAccentColor
                                                                     : NSColor.labelColor)
                                                      : NSColor.tertiaryLabelColor;
  NSMutableParagraphStyle* ps = [[NSMutableParagraphStyle alloc] init];
  ps.alignment = NSTextAlignmentCenter;
  NSDictionary* a = @{
    NSFontAttributeName : [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightMedium],
    NSForegroundColorAttributeName : text,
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

// Search field cell leaving room for the record button on the right.
@interface XNRecordSearchFieldCell : NSSearchFieldCell
@end
@implementation XNRecordSearchFieldCell
- (NSRect)searchTextRectForBounds:(NSRect)rect {
  NSRect r = [super searchTextRectForBounds:rect];
  r.size.width = MAX(0, r.size.width - 22);
  return r;
}
- (NSRect)cancelButtonRectForBounds:(NSRect)rect {
  NSRect r = [super cancelButtonRectForBounds:rect];
  r.origin.x -= 22;
  return r;
}
@end

#pragma mark - Pane

@interface XNShortcutsPane () <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@end

@implementation XNShortcutsPane {
  XNShortcutStore* _store;
  NSSearchField* _search;
  NSButton* _recordSearch;
  NSSegmentedControl* _mode;
  NSTableView* _table;
  NSTextField* _empty;
  NSTextField* _warning;
  NSButton* _essentials;
  NSWindow* _sheet;
  NSArray<NSString*>* _essentialsLines;
  NSButton* _resetAll;
  NSButton* _more;
  NSMenu* _moreMenu;
  NSArray<NSView*>* _cards;
  XNShortcutKeyCatcher* _catcher;
  NSString* _recordingID;
  BOOL _recordingSearch;
  BOOL _endingRecording;
  NSArray<XNShortcutSection*>* _sections;
  NSMutableArray* _items;            // XNShortcutSection (header) or XNShortcutRow.
  NSMutableArray<NSView*>* _rowViews;
  NSMutableDictionary<NSString*, XNKeyCapsuleButton*>* _capsules;
  NSMutableDictionary<NSString*, NSButton*>* _priorityButtons;
  NSMutableDictionary<NSString*, NSString*>* _titles;
  id _storeObserver;
  NSArray* _modelObservers;
}

@synthesize exportURLHandler = _exportURLHandler;
@synthesize importURLHandler = _importURLHandler;

- (instancetype)init {
  return [super initWithIdentifier:@"shortcuts" title:@"Shortcuts" symbolName:@"keyboard"];
}

- (void)dealloc {
  if (_storeObserver) [NSNotificationCenter.defaultCenter removeObserver:_storeObserver];
  for (id observer in _modelObservers) [NSNotificationCenter.defaultCenter removeObserver:observer];
}

- (XNShortcutStore*)shortcutStore {
  return _store ?: XNShortcutStore.shared;
}

- (void)setShortcutStore:(XNShortcutStore*)store {
  _store = store;
  [self observeStore];
  if (self.viewLoaded) [self reloadRows];
}

- (NSSearchField*)searchField { return _search; }
- (NSButton*)recordSearchButton { return _recordSearch; }
- (NSSegmentedControl*)modeControl { return _mode; }
- (NSTableView*)tableView { return _table; }
- (NSArray<XNShortcutSection*>*)shownSections { return _sections ?: @[]; }
- (NSTextField*)emptyLabel { return _empty; }
- (NSTextField*)warningLabel { return _warning; }
- (NSButton*)essentialsButton { return _essentials; }
- (NSWindow*)essentialsSheet { return _sheet; }
- (NSArray<NSString*>*)essentialsLines { return _essentialsLines ?: @[]; }
- (NSButton*)resetAllButton { return _resetAll; }
- (NSButton*)moreButton { return _more; }
- (NSMenu*)moreMenu { return _moreMenu; }
- (NSArray<NSView*>*)cards { return _cards ?: @[]; }
- (NSString*)recordingCommandID { return _recordingID; }
- (BOOL)isRecordingSearch { return _recordingSearch; }

- (void)observeStore {
  if (_storeObserver) [NSNotificationCenter.defaultCenter removeObserver:_storeObserver];
  __weak XNShortcutsPane* weakSelf = self;
  _storeObserver = [NSNotificationCenter.defaultCenter
      addObserverForName:XNShortcutsDidChangeNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification* note) {
                XNShortcutsPane* s = weakSelf;
                if (s && note.object == s.shortcutStore && s.viewLoaded) [s reloadRows];
              }];
}

- (void)setModel:(id<XNBrowserModelProtocol>)model {
  [super setModel:model];
  for (id observer in _modelObservers) [NSNotificationCenter.defaultCenter removeObserver:observer];
  _modelObservers = nil;
  if (!model) return;
  __weak XNShortcutsPane* weakSelf = self;
  // Renaming or reordering Spaces renames the "Go to <Space>" rows.
  void (^changed)(NSNotification*) = ^(NSNotification*) {
    XNShortcutsPane* s = weakSelf;
    if (s.viewLoaded) [s reloadRows];
  };
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  _modelObservers = @[
    [center addObserverForName:XNSpaceStoreDidChangeNotification object:model queue:nil usingBlock:changed],
    [center addObserverForName:XNSpaceListDidChangeNotification
                        object:model.spaceList
                         queue:nil
                    usingBlock:changed],
  ];
}

- (NSArray<NSString*>*)spaceNames {
  id<XNBrowserModelProtocol> model = self.model;
  if (!model) return nil;
  NSMutableArray* names = [NSMutableArray array];
  for (XNSpace* space in model.spaceList.spaces) [names addObject:space.name ?: @""];
  return names;
}

#pragma mark Build

- (NSView*)buildView {
  if (!_storeObserver) [self observeStore];
  _catcher = [[XNShortcutKeyCatcher alloc] initWithFrame:NSZeroRect];
  _catcher.pane = self;

  NSView* banner = [self buildBanner];
  NSView* list = [self buildListCard];
  NSView* explainer = [self buildExplainer];
  _cards = @[ banner, list, explainer ];
  NSStackView* body = HRow(@[ list, explainer ], 12);
  body.alignment = NSLayoutAttributeTop;
  NSView* container = WrapPane(@[ banner, body ], @[ banner ]);
  [container addSubview:_catcher];
  [explainer.heightAnchor constraintEqualToAnchor:list.heightAnchor].active = YES;
  [self reloadRows];
  return container;
}

- (NSView*)buildBanner {
  NSImageView* icon = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"keyboard"
                                                                 accessibilityDescription:nil]
                                                          ?: [[NSImage alloc] init]];
  icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:22
                                                                             weight:NSFontWeightRegular];
  icon.contentTintColor = NSColor.controlAccentColor;
  NSTextField* title = XNLabel(@"Start with the basics", [XNTheme fontOfSize:14 weight:NSFontWeightSemibold],
                               XNTheme.primaryText);
  NSTextField* sub = XNLabel(@"Ten shortcuts cover most of what you do in Xenon every day.", SmallFont(),
                             XNTheme.secondaryText);
  _essentials = XNCreateSecondaryButton(@"Learn the Essential Shortcuts", self, @selector(showEssentials:));
  NSStackView* text = VStack(@[ title, sub ], 2);
  NSStackView* row = HRow(@[ icon, text, XNFlexibleSpacer(), _essentials ], 12);
  row.edgeInsets = NSEdgeInsetsMake(12, 16, 12, 16);
  return Card(row, 0);
}

- (NSView*)buildListCard {
  _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
  XNRecordSearchFieldCell* cell = [[XNRecordSearchFieldCell alloc] initTextCell:@""];
  cell.editable = YES;
  cell.scrollable = YES;
  cell.bezeled = YES;
  cell.bezelStyle = NSTextFieldRoundedBezel;
  _search.cell = cell;
  _search.placeholderString = @"Search by name or shortcut";
  _search.translatesAutoresizingMaskIntoConstraints = NO;
  _search.delegate = self;
  _search.target = self;
  _search.action = @selector(searchChanged:);
  _search.sendsSearchStringImmediately = YES;
  _search.accessibilityLabel = @"Search shortcuts";
  _recordSearch = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"record.circle"
                                                        accessibilityDescription:@"Record a shortcut"]
                                                ?: [[NSImage alloc] init]
                                     target:self
                                     action:@selector(recordSearchClicked:)];
  _recordSearch.bordered = NO;
  _recordSearch.translatesAutoresizingMaskIntoConstraints = NO;
  _recordSearch.toolTip = @"Press a shortcut to find the command that uses it";
  _recordSearch.accessibilityLabel = @"Record a shortcut to search for";
  _recordSearch.contentTintColor = XNTheme.secondaryText;
  [_search addSubview:_recordSearch];
  XNActivate(@[
    [_recordSearch.trailingAnchor constraintEqualToAnchor:_search.trailingAnchor constant:-5],
    [_recordSearch.centerYAnchor constraintEqualToAnchor:_search.centerYAnchor],
    [_recordSearch.widthAnchor constraintEqualToConstant:18],
    [_recordSearch.heightAnchor constraintEqualToConstant:18],
  ]);

  _mode = [NSSegmentedControl segmentedControlWithLabels:@[ @"Name", @"Shortcut", @"Both" ]
                                            trackingMode:NSSegmentSwitchTrackingSelectOne
                                                  target:self
                                                  action:@selector(modeChanged:)];
  _mode.selectedSegment = XNShortcutSearchModeBoth;
  _mode.controlSize = NSControlSizeSmall;
  _mode.segmentDistribution = NSSegmentDistributionFillEqually;
  _mode.translatesAutoresizingMaskIntoConstraints = NO;
  _mode.toolTip = @"Search command names, key combinations, or both";

  _table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, kListCardWidth - 16, kTableHeight)];
  NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@"shortcut"];
  column.resizingMask = NSTableColumnAutoresizingMask;
  [_table addTableColumn:column];
  _table.headerView = nil;
  _table.backgroundColor = NSColor.clearColor;
  _table.style = NSTableViewStylePlain;
  _table.rowHeight = kRowHeight;
  _table.intercellSpacing = NSMakeSize(0, 0);
  _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
  _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  _table.floatsGroupRows = YES;
  _table.dataSource = self;
  _table.delegate = self;
  _table.accessibilityLabel = @"Shortcuts";
  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:_table.frame];
  scroll.documentView = _table;
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  [scroll.heightAnchor constraintEqualToConstant:kTableHeight].active = YES;

  _empty = XNLabel(@"No shortcuts match", BodyFont(), XNTheme.secondaryText);
  _empty.alignment = NSTextAlignmentCenter;
  _empty.hidden = YES;
  _warning = Note(@"");
  _warning.textColor = NSColor.systemOrangeColor;
  _warning.preferredMaxLayoutWidth = kListCardWidth - 32;
  _warning.hidden = YES;

  NSStackView* stack = VStack(@[ _search, _mode, scroll, _warning ], 8);
  stack.edgeInsets = NSEdgeInsetsMake(12, 12, 12, 12);
  FillWidth(stack, @[ _search, _mode, scroll ]);
  [stack addSubview:_empty];
  XNActivate(@[
    [_empty.centerXAnchor constraintEqualToAnchor:scroll.centerXAnchor],
    [_empty.centerYAnchor constraintEqualToAnchor:scroll.centerYAnchor],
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
  NSStackView* caps = HRow(@[ [self keyCap:@"⌃" size:46], [self keyCap:@"⌘" size:56],
                              [self keyCap:@"K" size:46] ], 8);
  caps.alignment = NSLayoutAttributeBottom;
  NSTextField* title = XNLabel(@"Custom Shortcuts", [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
                               XNTheme.primaryText);
  NSTextField* text = Note(@"Click a shortcut to record a new one: press the keys, Esc to cancel, "
                           @"Delete to remove it. Shortcuts with a globe let the website use the keys "
                           @"first; click it to give Xenon priority. Shortcuts apply to every profile.");
  text.preferredMaxLayoutWidth = kExplainerWidth - 32;
  _resetAll = XNCreateSecondaryButton(@"Reset All Shortcuts", self, @selector(resetAllClicked:));
  _more = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"ellipsis.circle"
                                               accessibilityDescription:@"More"]
                                        ?: [[NSImage alloc] init]
                             target:self
                             action:@selector(moreClicked:)];
  _more.bordered = NO;
  _more.toolTip = @"Export, import or restore shortcuts";
  _more.accessibilityLabel = @"More shortcut actions";
  _more.translatesAutoresizingMaskIntoConstraints = NO;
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

  NSStackView* buttons = HRow(@[ _resetAll, _more ], 8);
  NSStackView* stack = VStack(@[ caps, title, text, XNFlexibleSpacer(), buttons ], 10);
  stack.alignment = NSLayoutAttributeCenterX;
  stack.edgeInsets = NSEdgeInsetsMake(24, 16, 16, 16);
  text.alignment = NSTextAlignmentCenter;
  return Card(stack, kExplainerWidth);
}

#pragma mark Rows

- (void)reloadRows {
  if (!_table) return;
  XNShortcutStore* store = self.shortcutStore;
  NSString* query = _recordingSearch ? @"" : (_search.stringValue ?: @"");
  XNShortcutSearchMode mode = (XNShortcutSearchMode)MAX(0, _mode.selectedSegment);
  _sections = XNShortcutSearch(store, [self spaceNames], query, mode);
  _items = [NSMutableArray array];
  _rowViews = [NSMutableArray array];
  _capsules = [NSMutableDictionary dictionary];
  _priorityButtons = [NSMutableDictionary dictionary];
  _titles = [NSMutableDictionary dictionary];
  for (XNShortcutSection* section in _sections) {
    [_items addObject:section];
    [_rowViews addObject:[self headerViewFor:section]];
    for (XNShortcutRow* row in section.rows) {
      [_items addObject:row];
      [_rowViews addObject:[self viewForRow:row store:store]];
      if (row.command.editable) _titles[row.command.identifier] = row.title;
    }
  }
  _empty.hidden = _items.count > 0;
  [_table reloadData];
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
  NSView* v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kListCardWidth - 24, kRowHeight)];
  NSTextField* name = XNLabel(row.title, BodyFont(),
                              row.command.editable ? XNTheme.primaryText : XNTheme.secondaryText);
  name.lineBreakMode = NSLineBreakByTruncatingTail;
  name.translatesAutoresizingMaskIntoConstraints = NO;
  [name setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                 forOrientation:NSLayoutConstraintOrientationHorizontal];
  XNKeyCapsuleButton* capsule = [[XNKeyCapsuleButton alloc] initWithFrame:NSMakeRect(0, 0, 60, 22)];
  capsule.commandID = identifier;
  capsule.commandTitle = row.title;
  capsule.comboText = row.combo.canonicalString ?: @"";
  capsule.readOnly = !row.command.editable;
  capsule.customized = row.customized;
  capsule.recording = [_recordingID isEqualToString:identifier];
  capsule.target = self;
  capsule.action = @selector(capsuleClicked:);
  capsule.toolTip = row.command.editable ? @"Click to record a new shortcut"
                                         : @"Chromium's shortcut (read-only)";
  capsule.accessibilityHelp = capsule.toolTip;
  // The row reads as one element: "New Tab, ⌘T", its controls inside.
  v.accessibilityElement = YES;
  v.accessibilityRole = NSAccessibilityGroupRole;
  v.accessibilityLabel = row.title;
  [v addSubview:name];
  [v addSubview:capsule];
  NSMutableArray* constraints = [@[
    [name.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:6],
    [name.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
    [capsule.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-4],
    [capsule.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
  ] mutableCopy];
  NSView* rightOfName = capsule;
  if (row.command.editable && [store offersPriorityForCommand:identifier]) {
    BOOL website = [store priorityForCommand:identifier] == XNShortcutPriorityWebsite;
    NSString* symbol = website ? @"globe" : @"macwindow";
    NSString* tip = website ? @"The website takes priority: pages that use these keys get them first"
                            : @"Xenon takes priority: the keys never reach the page";
    NSButton* p = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol
                                                       accessibilityDescription:tip]
                                                ?: [[NSImage alloc] init]
                                     target:self
                                     action:@selector(priorityClicked:)];
    p.bordered = NO;
    p.toolTip = tip;
    p.accessibilityLabel = [NSString stringWithFormat:@"%@: %@", row.title, tip];
    p.accessibilityHelp = @"Toggles who gets the keys first when a page uses them too";
    p.identifier = identifier;
    p.state = website ? NSControlStateValueOn : NSControlStateValueOff;
    p.contentTintColor = website ? NSColor.controlAccentColor : XNTheme.secondaryText;
    p.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:p];
    [constraints addObjectsFromArray:@[
      [p.trailingAnchor constraintEqualToAnchor:capsule.leadingAnchor constant:-6],
      [p.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
      [p.widthAnchor constraintEqualToConstant:18],
    ]];
    rightOfName = p;
    _priorityButtons[identifier] = p;
  }
  [constraints addObject:[name.trailingAnchor constraintLessThanOrEqualToAnchor:rightOfName.leadingAnchor
                                                                       constant:-8]];
  XNActivate(constraints);
  _capsules[identifier] = capsule;
  return v;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
  return (NSInteger)_items.count;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
  return row >= 0 && row < (NSInteger)_rowViews.count ? _rowViews[row] : nil;
}

- (BOOL)tableView:(NSTableView*)tableView isGroupRow:(NSInteger)row {
  return row >= 0 && row < (NSInteger)_items.count && [_items[row] isKindOfClass:XNShortcutSection.class];
}

- (BOOL)tableView:(NSTableView*)tableView shouldSelectRow:(NSInteger)row {
  return NO;
}

- (NSButton*)capsuleForCommand:(NSString*)commandID {
  return _capsules[commandID];
}

- (NSButton*)priorityButtonForCommand:(NSString*)commandID {
  return _priorityButtons[commandID];
}

- (NSString*)titleForCommand:(NSString*)commandID {
  return _titles[commandID];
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
  _search.stringValue = text ?: @"";
  _mode.selectedSegment = mode;
  [self reloadRows];
}

- (void)recordSearchClicked:(id)sender {
  [self beginRecordingSearch];
}

#pragma mark Recording

- (void)showWarning:(NSString*)text {
  _warning.stringValue = text ?: @"";
  _warning.hidden = text.length == 0;
}

- (void)beginRecordingForCommand:(NSString*)commandID {
  (void)self.view;
  if (![XNShortcutRegistry commandWithIdentifier:commandID].editable) return;
  [self cancelRecording];
  _recordingID = [commandID copy];
  [self showWarning:@""];
  _capsules[commandID].recording = YES;
  [self takeKeyboard];
}

- (void)beginRecordingSearch {
  (void)self.view;
  [self cancelRecording];
  _recordingSearch = YES;
  _search.placeholderString = @"Press a shortcut…";
  _search.stringValue = @"";
  _recordSearch.contentTintColor = NSColor.controlAccentColor;
  [self takeKeyboard];
}

- (void)takeKeyboard {
  NSWindow* w = _catcher.window;
  if (w && w.firstResponder != _catcher) [w makeFirstResponder:_catcher];
}

- (void)endRecording {
  BOOL wasRecording = _recordingID || _recordingSearch;
  if (_recordingID) _capsules[_recordingID].recording = NO;
  _recordingID = nil;
  _recordingSearch = NO;
  _search.placeholderString = @"Search by name or shortcut";
  _recordSearch.contentTintColor = XNTheme.secondaryText;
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
  if (!_recordingID && !_recordingSearch) return NO;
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
      _search.stringValue = @"";
      [self reloadRows];
    } else {
      NSString* identifier = _recordingID;
      [self endRecording];
      [self.shortcutStore clearCommand:identifier];
      [self reloadRows];
    }
    return YES;
  }
  if (!combo) return YES;  // A key Xenon cannot name: keep listening.
  if (_recordingSearch) {
    [self endRecording];
    _search.stringValue = combo.canonicalString;
    [self reloadRows];
    return YES;
  }
  NSString* identifier = _recordingID;
  [self endRecording];
  XNShortcutCheck* check = [self.shortcutStore setCombo:combo forCommand:identifier];
  [self reloadRows];
  [self showWarning:check.ok ? @"" : check.message];
  return YES;
}

- (void)capsuleClicked:(XNKeyCapsuleButton*)sender {
  if ([_recordingID isEqualToString:sender.commandID]) {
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
    NSStackView* row = HRow(@[ Body(name), XNFlexibleSpacer(), cap ], 12);
    [rows addObject:row];
  }
  NSButton* done = XNCreatePrimaryButton(@"Done", self, @selector(closeEssentials));
  done.keyEquivalent = @"\r";
  NSStackView* footer = HRow(@[ XNFlexibleSpacer(), done ], 8);
  [rows addObject:footer];
  NSStackView* stack = VStack(rows, 10);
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
  _sheet = panel;
  if (NSWindow* host = self.hostWindow ?: _table.window) {
    [host beginSheet:panel completionHandler:nil];
  }
}

- (void)closeEssentials {
  NSWindow* sheet = _sheet;
  _sheet = nil;
  if (sheet.sheetParent) {
    [sheet.sheetParent endSheet:sheet];
  }
  [sheet orderOut:nil];
}

#pragma mark Reset, export, import

- (void)resetAllClicked:(id)sender {
  NSWindow* host = self.hostWindow ?: _table.window;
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
  NSSavePanel* panel = [NSSavePanel savePanel];
  panel.nameFieldStringValue = @"Xenon Shortcuts.json";
  panel.allowedContentTypes = @[ UTTypeJSON ];
  __weak XNShortcutsPane* weakSelf = self;
  void (^done)(NSModalResponse) = ^(NSModalResponse r) {
    if (r == NSModalResponseOK && panel.URL) [weakSelf exportShortcutsToURL:panel.URL];
  };
  if (NSWindow* host = self.hostWindow) {
    [panel beginSheetModalForWindow:host completionHandler:done];
  } else {
    done([panel runModal]);
  }
}

- (void)importClicked:(id)sender {
  if (_importURLHandler) {
    if (NSURL* url = _importURLHandler()) [self importShortcutsFromURL:url];
    return;
  }
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.allowedContentTypes = @[ UTTypeJSON ];
  __weak XNShortcutsPane* weakSelf = self;
  void (^done)(NSModalResponse) = ^(NSModalResponse r) {
    if (r == NSModalResponseOK && panel.URL) [weakSelf importShortcutsFromURL:panel.URL];
  };
  if (NSWindow* host = self.hostWindow) {
    [panel beginSheetModalForWindow:host completionHandler:done];
  } else {
    done([panel runModal]);
  }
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
  _search = nil;
  _recordSearch = nil;
  _mode = nil;
  _table = nil;
  _empty = nil;
  _warning = nil;
  _essentials = nil;
  _resetAll = nil;
  _more = nil;
  _moreMenu = nil;
  _cards = nil;
  _catcher = nil;
  _items = nil;
  _rowViews = nil;
  _capsules = nil;
  _priorityButtons = nil;
}

@end
