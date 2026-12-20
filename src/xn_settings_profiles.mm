// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Settings > Profiles. Left: the "Your Profiles" glass card (one row per
// profile: emoji, name, "N Space(s)"; footer + / − / edit). Right: the
// selected profile's own settings, read from and written to THAT profile
// through the model's profiles API (xn_browser_model.h), never the key
// window's profile. Loading is asynchronous (Chromium may have to load the
// profile first); a failure shows as an inline error. A profile backs one
// Space.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"

#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

using namespace xnsettings;

namespace {

// "Archive tabs after" choices, in seconds (0 = never).
constexpr NSTimeInterval kArchiveChoices[] = {12 * 3600, 24 * 3600, 7 * 86400, 30 * 86400, 0};
NSArray<NSString*>* ArchiveTitles() {
  return @[ @"12 hours", @"24 hours", @"7 days", @"30 days", @"Never" ];
}

NSInteger ArchiveIndexForInterval(NSTimeInterval interval) {
  for (NSUInteger i = 0; i < std::size(kArchiveChoices); ++i) {
    if (kArchiveChoices[i] == interval) {
      return (NSInteger)i;
    }
  }
  return -1;
}

constexpr CGFloat kListWidth = 220;
// The list card never gets shorter than this; it runs the full height of the
// settings column next to it.
constexpr CGFloat kListMinHeight = 300;
constexpr CGFloat kColumnGap = 22;
constexpr CGFloat kRowHeight = kSettingsRowHeight;
// The pane's content width (kPaneWidth less WrapPane's 28 pt insets) less the
// list and the gap.
constexpr CGFloat kColumnWidth = kPaneWidth - 56 - kListWidth - kColumnGap;

// The "Your Data and Settings" rows: chrome://settings sub-page, title,
// SF Symbol.
NSArray<NSString*>* DataPages() {
  return @[
    XNProfilePagePrivacy, XNProfilePagePasswords, XNProfilePageNotifications,
    XNProfilePageClearBrowsingData
  ];
}

NSArray<NSString*>* DataTitles() {
  return @[ @"Privacy and Security", @"Passwords", @"Notifications",
            @"Clear Browsing Data" ];
}

NSArray<NSString*>* DataSymbols() {
  return @[ @"hand.raised", @"key", @"bell", @"trash" ];
}

NSTextField* Heading(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:13 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

// One icon: the first composed character of |text| (an emoji), or a whole
// "sf:" symbol name; nil when blank.
NSString* FirstGlyph(NSString* text) {
  return XNNormalizeIcon(text);
}

NSTextField* SheetField(NSString* value, NSString* placeholder, CGFloat width) {
  NSTextField* f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, width, 24)];
  f.stringValue = value ?: @"";
  f.placeholderString = placeholder;
  f.bezelStyle = NSTextFieldRoundedBezel;
  f.accessibilityLabel = placeholder;
  return f;
}

}  // namespace

NSString* XNRemoveProfileText() {
  return @"Cookies, logins, history, passwords and extensions of this profile will be erased, "
         @"and its Space removed with its tabs. This cannot be undone.";
}

// One row of the profile list: emoji, name.
@interface XNProfileRowView : NSTableCellView
@property(nonatomic, readonly) NSTextField* emojiLabel;
@property(nonatomic, readonly) NSTextField* nameLabel;
@end

@implementation XNProfileRowView

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _emojiLabel = XNLabel(@"", [XNTheme fontOfSize:20 weight:NSFontWeightRegular], XNTheme.primaryText);
    _nameLabel = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightSemibold], XNTheme.primaryText);
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_nameLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView* row = HRow(@[ _emojiLabel, _nameLabel ], 10);
    [self addSubview:row];
    XNActivate(@[
      [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
      [row.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-8],
      [row.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_emojiLabel.widthAnchor constraintEqualToConstant:26],
    ]);
    self.textField = _nameLabel;
  }
  return self;
}

@end

@interface XNProfilesPane () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation XNProfilesPane {
  NSArray<XNProfileInfo*>* _profiles;
  NSString* _selectedID;
  XNProfileSettings* _settings;
  BOOL _loading;
  // Bumped on every load / selection: late completions for an older
  // selection are dropped.
  NSInteger _loadGeneration;
  NSTableView* _table;
  NSButton* _add;
  NSButton* _remove;
  NSButton* _rename;
  NSTextField* _title;
  NSPopUpButton* _engines;
  NSButton* _searchSettings;
  NSSwitch* _suggest;
  NSPopUpButton* _archive;
  NSTextField* _downloadPath;
  NSButton* _downloadChoose;
  NSTextField* _error;
  NSMutableArray<NSButton*>* _dataRows;
  NSAlert* _alert;
  NSTextField* _sheetName;
  NSTextField* _sheetEmoji;
}

@synthesize chooseFolderHandler = _chooseFolderHandler;

- (instancetype)init {
  return [super initWithIdentifier:@"profiles" title:@"Profiles" symbolName:@"person.2"];
}

#pragma mark Accessors

- (NSTableView*)profileTable { return _table; }
- (NSArray<XNProfileInfo*>*)shownProfiles { return _profiles ?: @[]; }
- (NSString*)selectedProfileID { return _selectedID; }
- (NSButton*)addButton { return _add; }
- (NSButton*)removeButton { return _remove; }
- (NSButton*)renameButton { return _rename; }
- (NSTextField*)profileTitleLabel { return _title; }
- (NSPopUpButton*)searchEnginePopup { return _engines; }
- (NSButton*)searchSettingsButton { return _searchSettings; }
- (NSSwitch*)suggestSwitch { return _suggest; }
- (NSPopUpButton*)archivePopup { return _archive; }
- (NSTextField*)downloadPathLabel { return _downloadPath; }
- (NSButton*)downloadChooseButton { return _downloadChoose; }
- (NSTextField*)errorLabel { return _error; }
- (NSArray<NSButton*>*)dataRows { return _dataRows ?: @[]; }
- (XNProfileSettings*)shownSettings { return _settings; }
- (BOOL)isLoadingSettings { return _loading; }
- (NSAlert*)activeAlert { return _alert; }
- (NSTextField*)sheetNameField { return _sheetName; }
- (NSTextField*)sheetEmojiField { return _sheetEmoji; }

- (BOOL)modelHasProfiles {
  return self.model && !self.model.privateWindow;
}

- (XNProfileInfo*)selectedProfile {
  for (XNProfileInfo* p in _profiles) {
    if ([p.identifier isEqualToString:_selectedID]) {
      return p;
    }
  }
  return nil;
}

#pragma mark Building

- (void)invalidate {
  [super invalidate];
  _table = nil;
  _dataRows = nil;
  _engines = nil;
  _archive = nil;
  _suggest = nil;
  _downloadPath = nil;
  _error = nil;
}

// The grey texts of this pane, a little lighter than the shared secondary text.
static NSColor* SoftText() {
  static NSColor* color;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    color = XNDynamicColor(XNHex(0x8e8e93, 1), XNHex(0xc2c2c8, 1));
  });
  return color;
}

static void SoftenSecondaryText(NSView* v) {
  if ([v isKindOfClass:NSTextField.class]) {
    NSTextField* tf = (NSTextField*)v;
    if ([tf.textColor isEqual:XNTheme.secondaryText]) {
      tf.textColor = SoftText();
    }
  } else if ([v isKindOfClass:NSImageView.class]) {
    NSImageView* iv = (NSImageView*)v;
    if ([iv.contentTintColor isEqual:XNTheme.secondaryText]) {
      iv.contentTintColor = SoftText();
    }
  }
  for (NSView* sub in v.subviews) {
    SoftenSecondaryText(sub);
  }
}

- (NSView*)buildView {
  NSTextField* intro = Note(@"Profiles keep your data separate across Spaces: history, logins, "
                            @"cookies and extensions.");
  if (![self modelHasProfiles]) {
    return WrapPane(@[ intro, Note(@"Profiles cannot be managed from a private window.") ], @[]);
  }
  _loadGeneration++;
  _settings = nil;
  _loading = NO;
  NSView* list = [self buildListCard];
  NSView* column = [self buildSettingsColumn];
  NSStackView* main = HRow(@[ list, column ], kColumnGap);
  main.alignment = NSLayoutAttributeTop;
  // The list takes the full height of the row (the settings column sets it),
  // instead of a fixed-height card floating next to a taller column.
  [list.heightAnchor constraintEqualToAnchor:main.heightAnchor].active = YES;
  NSTextField* scope =
      Note(@"Settings on the right belong to the selected profile only. The sidebar, appearance, "
           @"Links rules and shortcuts are shared by every profile.");
  NSView* pane = WrapPane(@[ intro, main, scope ], @[ main ]);
  SoftenSecondaryText(pane);
  [self reloadProfilesSelecting:_selectedID];
  return pane;
}

- (NSView*)buildListCard {
  _table = [[NSTableView alloc] init];
  NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"profile"];
  col.resizingMask = NSTableColumnAutoresizingMask;
  [_table addTableColumn:col];
  _table.headerView = nil;
  _table.rowHeight = kRowHeight;
  _table.intercellSpacing = NSMakeSize(0, 2);
  _table.backgroundColor = NSColor.clearColor;
  _table.style = NSTableViewStyleInset;
  _table.allowsEmptySelection = NO;
  _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  _table.dataSource = self;
  _table.delegate = self;
  _table.accessibilityLabel = @"Your Profiles";

  NSScrollView* scroll = [[NSScrollView alloc] init];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  scroll.documentView = _table;
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.borderType = NSNoBorder;

  _add = [self footerButton:@"plus" label:@"Add Profile" action:@selector(addClicked:)];
  _remove = [self footerButton:@"minus" label:@"Remove Profile" action:@selector(removeClicked:)];
  _rename = [self footerButton:@"pencil" label:@"Rename Profile" action:@selector(renameClicked:)];
  NSStackView* footer = HRow(@[ _add, _remove, XNFlexibleSpacer(), _rename ], 4);
  footer.edgeInsets = NSEdgeInsetsMake(0, 6, 0, 6);

  NSTextField* title = Heading(@"Your Profiles");
  NSView* content = [[NSView alloc] init];
  content.translatesAutoresizingMaskIntoConstraints = NO;
  NSBox* line = XNCreateSeparator();
  for (NSView* v in @[ title, scroll, line, footer ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:v];
  }
  XNActivate(@[
    [title.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
    [title.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14],
    [scroll.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:6],
    [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
    [scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    [line.topAnchor constraintEqualToAnchor:scroll.bottomAnchor],
    [line.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:8],
    [line.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-8],
    [footer.topAnchor constraintEqualToAnchor:line.bottomAnchor constant:4],
    [footer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
    [footer.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    [footer.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-6],
    [footer.heightAnchor constraintEqualToConstant:26],
  ]);

  XNGlassView* card = [[XNGlassView alloc] initWithFrame:NSMakeRect(0, 0, kListWidth, kListMinHeight)];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.cornerRadius = 12;
  card.contentView = content;
  XNActivate(@[
    [card.widthAnchor constraintEqualToConstant:kListWidth],
    [card.heightAnchor constraintGreaterThanOrEqualToConstant:kListMinHeight],
  ]);
  return card;
}

- (NSButton*)footerButton:(NSString*)symbol label:(NSString*)label action:(SEL)action {
  NSImage* image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
  NSButton* b = [NSButton buttonWithImage:image ?: [[NSImage alloc] init] target:self action:action];
  b.translatesAutoresizingMaskIntoConstraints = NO;
  b.bordered = NO;
  b.toolTip = label;
  b.accessibilityLabel = label;
  b.contentTintColor = XNTheme.primaryText;
  XNActivate(@[
    [b.widthAnchor constraintEqualToConstant:24],
    [b.heightAnchor constraintEqualToConstant:22],
  ]);
  return b;
}

- (NSView*)buildSettingsColumn {
  NSMutableArray<NSView*>* views = [NSMutableArray array];
  NSMutableArray<NSView*>* wide = [NSMutableArray array];

  _title = XNLabel(@"", [XNTheme fontOfSize:15 weight:NSFontWeightSemibold], XNTheme.primaryText);
  _title.lineBreakMode = NSLineBreakByTruncatingTail;
  [_title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSTextField* badge = XNLabel(@"Per profile", SmallFont(), XNTheme.secondaryText);
  badge.toolTip = @"These settings are saved in the selected profile only.";
  NSStackView* header = HRow(@[ _title, XNFlexibleSpacer(), badge ], 8);
  [views addObject:header];
  [wide addObject:header];

  // Search.
  _engines = XNCreateCombobox(@[], -1);
  _engines.target = self;
  _engines.action = @selector(engineChanged:);
  _engines.accessibilityLabel = @"Search engine";
  NSView* engineRow = FormRow(@"Search engine", _engines);
  _searchSettings = XNCreateSecondaryButton(@"Search Settings…", self, @selector(searchSettingsClicked:));
  NSView* searchButtonRow = FormRow(@"Manage search", _searchSettings);
  _suggest = XNCreateToggle(YES, self, @selector(suggestChanged:));
  _suggest.accessibilityLabel = @"Include search engine suggestions";
  NSView* suggestRow = FormRow(@"Include search engine suggestions", _suggest);

  // Archive.
  _archive = XNCreateCombobox(ArchiveTitles(), -1);
  _archive.target = self;
  _archive.action = @selector(archiveChanged:);
  _archive.accessibilityLabel = @"Archive tabs after";
  NSView* archiveRow = FormRow(@"Archive tabs after", _archive);

  // Downloads.
  _downloadPath = XNLabel(@"", SmallFont(), XNTheme.secondaryText);
  _downloadPath.lineBreakMode = NSLineBreakByTruncatingMiddle;
  _downloadPath.accessibilityLabel = @"Download location";
  [_downloadPath setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
  [_downloadPath.widthAnchor constraintLessThanOrEqualToConstant:220].active = YES;
  _downloadChoose = XNCreateSecondaryButton(@"Choose…", self, @selector(chooseDownloadFolder:));
  _downloadChoose.accessibilityLabel = @"Choose download location";
  NSStackView* downloadControls = HRow(@[ _downloadPath, _downloadChoose ], 8);
  NSView* downloadRow = FormRow(@"Download location", downloadControls);

  // One glass card per topic.
  for (NSView* v in @[ GroupCard(@[ engineRow, searchButtonRow, suggestRow ]),
                       GroupCard(@[ archiveRow, downloadRow ]) ]) {
    [views addObject:v];
    [wide addObject:v];
  }

  _error = XNLabel(@"", SmallFont(), NSColor.systemRedColor);
  _error.lineBreakMode = NSLineBreakByWordWrapping;
  _error.maximumNumberOfLines = 0;
  _error.preferredMaxLayoutWidth = kColumnWidth;
  _error.hidden = YES;
  [views addObject:_error];

  // Your Data and Settings.
  [views addObject:Heading(@"Your Data and Settings")];
  _dataRows = [NSMutableArray array];
  NSArray<NSString*>* titles = DataTitles();
  NSArray<NSString*>* symbols = DataSymbols();
  NSImage* chevron = [NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:nil];
  NSMutableArray<NSView*>* dataItems = [NSMutableArray array];
  for (NSUInteger i = 0; i < titles.count; ++i) {
    NSButton* b = [NSButton buttonWithTitle:titles[i] target:self action:@selector(dataRowClicked:)];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    b.tag = (NSInteger)i;
    b.bordered = NO;
    b.alignment = NSTextAlignmentLeft;
    b.font = BodyFont();
    b.image = chevron;
    b.imagePosition = NSImageTrailing;
    b.imageHugsTitle = NO;
    b.contentTintColor = XNTheme.primaryText;
    b.accessibilityLabel = titles[i];
    b.accessibilityRole = NSAccessibilityButtonRole;
    b.accessibilityHelp = [NSString stringWithFormat:@"Opens %@ for this profile, in its Space", titles[i]];
    b.toolTip = [NSString stringWithFormat:@"Opens %@ for this profile, in its Space", titles[i]];
    NSImageView* icon = [NSImageView imageViewWithImage:
        [NSImage imageWithSystemSymbolName:symbols[i] accessibilityDescription:nil] ?: [[NSImage alloc] init]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.contentTintColor = XNTheme.secondaryText;
    [icon.widthAnchor constraintEqualToConstant:18].active = YES;
    NSStackView* row = SettingRow(@[ icon, b ], 8);
    [b.heightAnchor constraintEqualToConstant:24].active = YES;
    [_dataRows addObject:b];
    [dataItems addObject:row];
  }
  NSView* dataCard = GroupCard(dataItems);
  [views addObject:dataCard];
  [wide addObject:dataCard];

  NSStackView* column = VStack(views, 8);
  // The rest of the pane's width, next to the list card.
  [column.widthAnchor constraintEqualToConstant:kColumnWidth].active = YES;
  for (NSView* v in wide) {
    [v.widthAnchor constraintEqualToAnchor:column.widthAnchor].active = YES;
  }
  // Data row buttons fill their row (the chevron sits at the trailing edge).
  for (NSButton* b in _dataRows) {
    [b.trailingAnchor constraintEqualToAnchor:b.superview.trailingAnchor].active = YES;
  }
  [self setSettingsEnabled:NO];
  return column;
}

#pragma mark List

- (void)reloadProfilesSelecting:(NSString*)wanted {
  id<XNBrowserModelProtocol> model = self.model;
  _profiles = [self modelHasProfiles] ? model.profiles : @[];
  [_table reloadData];
  NSInteger row = -1;
  for (NSUInteger i = 0; i < _profiles.count; ++i) {
    if ([_profiles[i].identifier isEqualToString:wanted]) {
      row = (NSInteger)i;
    }
  }
  if (row < 0) {
    // The current Space's profile, else the first.
    NSString* current = model.store.space.profileIdentifier;
    for (NSUInteger i = 0; i < _profiles.count && row < 0; ++i) {
      if ([_profiles[i].identifier isEqualToString:current]) {
        row = (NSInteger)i;
      }
    }
  }
  if (row < 0 && _profiles.count) {
    row = 0;
  }
  NSString* newID = row >= 0 ? _profiles[(NSUInteger)row].identifier : nil;
  BOOL changed = !(newID == _selectedID || [newID isEqualToString:_selectedID]);
  _selectedID = newID;
  if (row >= 0 && _table) {
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
  }
  [self updateButtons];
  if (changed || !_settings) {
    [self loadSelectedSettings];
  } else {
    [self updateTitle];
  }
}

- (void)selectProfileWithID:(NSString*)profileID {
  if ([profileID isEqualToString:_selectedID]) {
    return;
  }
  for (NSUInteger i = 0; i < _profiles.count; ++i) {
    if ([_profiles[i].identifier isEqualToString:profileID]) {
      _selectedID = [profileID copy];
      [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
      [self updateButtons];
      [self loadSelectedSettings];
      return;
    }
  }
}

- (void)updateButtons {
  id<XNBrowserModelProtocol> model = self.model;
  BOOL has = [self modelHasProfiles];
  _add.enabled = has;
  _remove.enabled = has && _selectedID && [model canRemoveProfile:_selectedID];
  _remove.toolTip = _profiles.count <= 1 ? @"The last profile cannot be removed" : @"Remove Profile";
  _rename.enabled = has && _selectedID;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
  return (NSInteger)_profiles.count;
}

- (NSView*)tableView:(NSTableView*)tableView
    viewForTableColumn:(NSTableColumn*)tableColumn
                   row:(NSInteger)row {
  XNProfileRowView* cell = [tableView makeViewWithIdentifier:@"XNProfileRow" owner:self];
  if (!cell) {
    cell = [[XNProfileRowView alloc] initWithFrame:NSMakeRect(0, 0, kListWidth, kRowHeight)];
    cell.identifier = @"XNProfileRow";
  }
  XNProfileInfo* p = _profiles[(NSUInteger)row];
  XNSetIconLabel(cell.emojiLabel, p.emoji ?: @"👤");
  cell.nameLabel.stringValue = p.name;
  cell.accessibilityElement = YES;
  cell.accessibilityRole = NSAccessibilityRowRole;
  cell.accessibilityLabel = p.name;
  cell.accessibilityHelp = @"Select to see and edit this profile's settings";
  return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification {
  NSInteger row = _table.selectedRow;
  if (row < 0 || row >= (NSInteger)_profiles.count) {
    return;
  }
  NSString* pid = _profiles[(NSUInteger)row].identifier;
  if (![pid isEqualToString:_selectedID]) {
    _selectedID = pid;
    [self updateButtons];
    [self loadSelectedSettings];
  }
}

#pragma mark Settings column

- (void)updateTitle {
  XNProfileInfo* p = [self selectedProfile];
  if (!p) {
    _title.stringValue = @"";
  } else if (XNIconIsSymbol(p.emoji)) {
    NSMutableAttributedString* t = [XNIconAttributedString(
        p.emoji, _title.font ?: [NSFont systemFontOfSize:13],
        _title.textColor ?: NSColor.labelColor) mutableCopy];
    [t appendAttributedString:
           [[NSAttributedString alloc]
               initWithString:[@"  " stringByAppendingString:p.name]
                   attributes:@{NSFontAttributeName : _title.font ?: [NSFont systemFontOfSize:13],
                                NSForegroundColorAttributeName :
                                    _title.textColor ?: NSColor.labelColor}]];
    _title.attributedStringValue = t;
  } else {
    _title.stringValue = [NSString stringWithFormat:@"%@  %@", p.emoji ?: @"👤", p.name];
  }
}

- (void)setSettingsEnabled:(BOOL)on {
  _engines.enabled = on && !_settings.searchEngineManaged && _settings.searchEngines.count > 0;
  _searchSettings.enabled = on;
  _suggest.enabled = on;
  _archive.enabled = on;
  _downloadChoose.enabled = on;
  for (NSButton* b in _dataRows) {
    b.enabled = _selectedID != nil;
  }
}

- (void)showError:(NSString*)error {
  _error.stringValue = error ?: @"";
  _error.hidden = error.length == 0;
}

- (void)loadSelectedSettings {
  [self updateTitle];
  NSString* pid = _selectedID;
  NSInteger generation = ++_loadGeneration;
  _settings = nil;
  [self showError:nil];
  if (!pid || ![self modelHasProfiles]) {
    [self setSettingsEnabled:NO];
    return;
  }
  _loading = YES;
  [self setSettingsEnabled:NO];
  __weak XNProfilesPane* weakSelf = self;
  [self.model loadSettingsForProfile:pid
                          completion:^(XNProfileSettings* settings, NSString* error) {
                            XNProfilesPane* me = weakSelf;
                            if (!me || generation != me->_loadGeneration) {
                              return;  // Another profile was selected meanwhile.
                            }
                            me->_loading = NO;
                            [me applySettings:settings error:error];
                          }];
}

- (void)applySettings:(XNProfileSettings*)settings error:(NSString*)error {
  if (!settings) {
    _settings = nil;
    [self setSettingsEnabled:NO];
    [self showError:error ?: @"This profile's settings could not be read."];
    return;
  }
  _settings = settings;
  [self showError:nil];
  [_engines removeAllItems];
  NSInteger engineIndex = -1;
  for (NSUInteger i = 0; i < settings.searchEngines.count; ++i) {
    XNSearchEngineInfo* e = settings.searchEngines[i];
    [_engines addItemWithTitle:e.name.length ? e.name : e.identifier];
    _engines.lastItem.representedObject = e.identifier;
    if ([e.identifier isEqualToString:settings.defaultSearchEngineID]) {
      engineIndex = (NSInteger)i;
    }
  }
  [_engines selectItemAtIndex:engineIndex];
  _engines.toolTip = settings.searchEngineManaged
                         ? @"Set by your administrator or an extension"
                         : nil;
  _suggest.state = settings.searchSuggestEnabled ? NSControlStateValueOn : NSControlStateValueOff;
  [_archive selectItemAtIndex:ArchiveIndexForInterval(settings.archiveInterval)];
  NSString* dir = settings.downloadDirectory ?: @"";
  _downloadPath.stringValue = dir.length ? [dir stringByAbbreviatingWithTildeInPath] : @"Not set";
  _downloadPath.toolTip = dir;
  [self setSettingsEnabled:YES];
}

// Writes one setting to the selected profile and shows what it holds now
// (an error puts the controls back to the last known values).
- (void)writeSetting:(XNProfileSettingKey)key value:(id)value {
  NSString* pid = _selectedID;
  id<XNBrowserModelProtocol> model = self.model;
  if (!pid || !model) {
    return;
  }
  NSInteger generation = _loadGeneration;
  __weak XNProfilesPane* weakSelf = self;
  [model setProfileSetting:key
                     value:value
                forProfile:pid
                completion:^(XNProfileSettings* settings, NSString* error) {
                  XNProfilesPane* me = weakSelf;
                  if (!me || generation != me->_loadGeneration) {
                    return;
                  }
                  if (settings) {
                    [me applySettings:settings error:nil];
                  } else {
                    XNProfileSettings* last = me->_settings;
                    if (last) {
                      [me applySettings:last error:nil];
                    }
                    [me showError:error ?: @"The setting could not be saved."];
                  }
                }];
}

- (void)engineChanged:(NSPopUpButton*)sender {
  NSString* engine = sender.selectedItem.representedObject;
  if (engine.length) {
    [self writeSetting:XNProfileSettingDefaultSearchEngine value:engine];
  }
}

- (void)suggestChanged:(NSSwitch*)sender {
  [self writeSetting:XNProfileSettingSearchSuggest
               value:@(sender.state == NSControlStateValueOn)];
}

- (void)archiveChanged:(NSPopUpButton*)sender {
  NSInteger i = sender.indexOfSelectedItem;
  if (i >= 0 && i < (NSInteger)std::size(kArchiveChoices)) {
    [self writeSetting:XNProfileSettingArchiveInterval value:@(kArchiveChoices[i])];
  }
}

- (void)chooseDownloadFolder:(id)sender {
  if (_chooseFolderHandler) {
    NSString* path = _chooseFolderHandler();
    if (path.length) {
      [self writeSetting:XNProfileSettingDownloadDirectory value:path];
    }
    return;
  }
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseDirectories = YES;
  panel.canChooseFiles = NO;
  panel.canCreateDirectories = YES;
  panel.allowsMultipleSelection = NO;
  panel.prompt = @"Choose";
  panel.message = @"Choose where this profile saves downloads.";
  if (NSString* dir = _settings.downloadDirectory) {
    panel.directoryURL = [NSURL fileURLWithPath:dir isDirectory:YES];
  }
  __weak XNProfilesPane* weakSelf = self;
  void (^done)(NSModalResponse) = ^(NSModalResponse response) {
    if (response == NSModalResponseOK && panel.URL.path.length) {
      [weakSelf writeSetting:XNProfileSettingDownloadDirectory value:panel.URL.path];
    }
  };
  if (NSWindow* window = self.hostWindow) {
    [panel beginSheetModalForWindow:window completionHandler:done];
  } else {
    done([panel runModal]);
  }
}

- (void)searchSettingsClicked:(id)sender {
  [self openPage:XNProfilePageSearchEngines];
}

- (void)dataRowClicked:(NSButton*)sender {
  NSArray<NSString*>* pages = DataPages();
  if (sender.tag >= 0 && sender.tag < (NSInteger)pages.count) {
    [self openPage:pages[(NSUInteger)sender.tag]];
  }
}

- (void)openPage:(NSString*)page {
  id<XNBrowserModelProtocol> model = self.model;
  if (_selectedID) {
    [model openSettingsPage:page forProfile:_selectedID];
  }
}

#pragma mark Add, remove, rename

- (void)beginAlert:(NSAlert*)alert then:(void (^)(NSModalResponse response))then {
  NSWindow* window = self.hostWindow;
  if (!window) {
    return;
  }
  _alert = alert;
  __weak XNProfilesPane* weakSelf = self;
  [alert beginSheetModalForWindow:window
                completionHandler:^(NSModalResponse response) {
                  XNProfilesPane* me = weakSelf;
                  if (me) {
                    me->_alert = nil;
                  }
                  then(response);
                  if (me) {
                    me->_sheetName = nil;
                    me->_sheetEmoji = nil;
                  }
                }];
}

- (void)addClicked:(id)sender {
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Add a Profile";
  alert.informativeText = @"A profile keeps its own history, logins, cookies and extensions. "
                          @"Its Space is created with it.";
  _sheetName = SheetField(@"", @"Name", 220);
  _sheetEmoji = SheetField(@"", @"Icon (optional)", 168);
  // The field holds the value (typed or picked); the button opens the full
  // emoji / SF Symbol picker and writes into it.
  XNEmojiPickerButton* picker =
      [[XNEmojiPickerButton alloc] initWithFrame:NSMakeRect(0, 0, 44, 24)];
  picker.translatesAutoresizingMaskIntoConstraints = NO;
  [picker.widthAnchor constraintEqualToConstant:44].active = YES;
  [picker.heightAnchor constraintEqualToConstant:24].active = YES;
  picker.emoji = @"🙂";
  NSTextField* pickedField = _sheetEmoji;
  picker.onChange = ^(NSString* icon) {
    pickedField.stringValue = icon;
  };
  NSStackView* fields = VStack(@[ _sheetName, HRow(@[ _sheetEmoji, picker ], 8) ], 8);
  fields.alignment = NSLayoutAttributeLeading;
  fields.translatesAutoresizingMaskIntoConstraints = YES;
  fields.frame = NSMakeRect(0, 0, 240, 56);
  alert.accessoryView = fields;
  [alert addButtonWithTitle:@"Add Profile"];
  [alert addButtonWithTitle:@"Cancel"];
  alert.window.initialFirstResponder = _sheetName;
  NSTextField* name = _sheetName;
  NSTextField* emoji = _sheetEmoji;
  __weak XNProfilesPane* weakSelf = self;
  [self beginAlert:alert
              then:^(NSModalResponse response) {
                if (response == NSAlertFirstButtonReturn) {
                  [weakSelf addProfileNamed:name.stringValue emoji:FirstGlyph(emoji.stringValue)];
                }
              }];
}

- (void)addProfileNamed:(NSString*)name emoji:(NSString*)emoji {
  id<XNBrowserModelProtocol> model = self.model;
  if (model.privateWindow) {
    return;
  }
  XNProfileInfo* added = [model addProfileNamed:name emoji:FirstGlyph(emoji)];
  if (!added) {
    [self showError:@"The profile could not be created."];
    return;
  }
  [self reloadProfilesSelecting:added.identifier];
}

- (void)removeClicked:(id)sender {
  XNProfileInfo* p = [self selectedProfile];
  if (!p || ![self.model canRemoveProfile:p.identifier]) {
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.alertStyle = NSAlertStyleWarning;
  alert.messageText = [NSString stringWithFormat:@"Remove “%@”?", p.name];
  alert.informativeText = XNRemoveProfileText();
  NSButton* remove = [alert addButtonWithTitle:@"Remove"];
  remove.hasDestructiveAction = YES;
  [alert addButtonWithTitle:@"Cancel"];
  NSString* pid = p.identifier;
  __weak XNProfilesPane* weakSelf = self;
  [self beginAlert:alert
              then:^(NSModalResponse response) {
                XNProfilesPane* me = weakSelf;
                if (response == NSAlertFirstButtonReturn && [me.selectedProfileID isEqualToString:pid]) {
                  [me removeSelectedProfile];
                }
              }];
}

- (void)removeSelectedProfile {
  id<XNBrowserModelProtocol> model = self.model;
  NSString* pid = _selectedID;
  if (!pid || ![model canRemoveProfile:pid]) {
    return;  // Never the last profile.
  }
  NSUInteger index = 0;
  for (NSUInteger i = 0; i < _profiles.count; ++i) {
    if ([_profiles[i].identifier isEqualToString:pid]) {
      index = i;
    }
  }
  id<XNBrowserModelProtocol> next = [model removeProfile:pid];
  // A neighbour is selected next (the previous profile, else the next).
  NSString* neighbour = nil;
  if (_profiles.count > 1) {
    NSUInteger n = index > 0 ? index - 1 : 1;
    neighbour = _profiles[MIN(n, _profiles.count - 1)].identifier;
  }
  if (next && next != model) {
    // This window's own Space went: Settings now edits a Space that stays.
    XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
    if (self.hostWindow && wc.window == self.hostWindow) {
      [wc showForModel:next section:XNSettingsSectionProfiles relativeToWindow:nil];
      for (id<XNSettingsPane> pane in wc.panes) {
        if ([pane isKindOfClass:XNProfilesPane.class] && neighbour) {
          [(XNProfilesPane*)pane selectProfileWithID:neighbour];
        }
      }
      return;
    }
    self.model = next;
  }
  _selectedID = nil;
  [self reloadProfilesSelecting:neighbour];
}

- (void)renameClicked:(id)sender {
  XNProfileInfo* p = [self selectedProfile];
  if (!p) {
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Rename “%@”", p.name];
  alert.informativeText = @"Only the name changes. The profile's data and Spaces stay as they are.";
  _sheetName = SheetField(p.name, @"Name", 240);
  alert.accessoryView = _sheetName;
  [alert addButtonWithTitle:@"Rename"];
  [alert addButtonWithTitle:@"Cancel"];
  alert.window.initialFirstResponder = _sheetName;
  NSTextField* name = _sheetName;
  NSString* pid = p.identifier;
  __weak XNProfilesPane* weakSelf = self;
  [self beginAlert:alert
              then:^(NSModalResponse response) {
                XNProfilesPane* me = weakSelf;
                if (response == NSAlertFirstButtonReturn && [me.selectedProfileID isEqualToString:pid]) {
                  [me renameSelectedProfileTo:name.stringValue];
                }
              }];
}

- (void)renameSelectedProfileTo:(NSString*)name {
  id<XNBrowserModelProtocol> model = self.model;
  NSString* trimmed =
      [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (!_selectedID || !trimmed.length) {
    return;
  }
  [model renameProfile:_selectedID to:trimmed];
  [self reloadProfilesSelecting:_selectedID];
}

@end
