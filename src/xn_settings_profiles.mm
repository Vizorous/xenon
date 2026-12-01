// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Settings > Profiles. Left: the "Your Profiles" glass card (one row per
// profile: emoji, name, "N Space(s)"; footer + / − / edit). Right: the
// selected profile's own settings, read from and written to THAT profile
// through the model's profiles API (xn_browser_model.h), never the key
// window's profile. Loading is asynchronous (Chromium may have to load the
// profile first); a failure shows as an inline error. A profile backs one or
// more Spaces (shared profiles: the Spaces share its cookies, each keeps its
// own tabs); rows count them.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"

#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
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
constexpr CGFloat kListHeight = 300;
constexpr CGFloat kColumnGap = 22;
constexpr CGFloat kRowHeight = 44;
// The pane's content width (kPaneWidth less WrapPane's 28 pt insets) less the
// list and the gap.
constexpr CGFloat kColumnWidth = kPaneWidth - 56 - kListWidth - kColumnGap;

// The "Your Data and Settings" rows: chrome://settings sub-page, title,
// SF Symbol.
NSArray<NSString*>* DataPages() {
  return @[
    XNProfilePagePrivacy, XNProfilePagePasswords, XNProfilePagePayments,
    XNProfilePageNotifications, XNProfilePageClearBrowsingData
  ];
}

NSArray<NSString*>* DataTitles() {
  return @[ @"Privacy and Security", @"Passwords", @"Credit Cards", @"Notifications",
            @"Clear Browsing Data" ];
}

NSArray<NSString*>* DataSymbols() {
  return @[ @"hand.raised", @"key", @"creditcard", @"bell", @"trash" ];
}

NSTextField* Heading(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:13 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

// The first composed character of |text| (an emoji), or nil.
NSString* FirstGlyph(NSString* text) {
  NSString* t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!t.length) {
    return nil;
  }
  return [t substringWithRange:[t rangeOfComposedCharacterSequenceAtIndex:0]];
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

NSString* XNRemoveProfileText(XNProfileInfo* p) {
  // The Spaces it removes, by name (a shared profile backs several).
  NSMutableArray<NSString*>* quoted = [NSMutableArray array];
  for (NSString* name in p.spaceNames) {
    [quoted addObject:[NSString stringWithFormat:@"“%@”", name]];
  }
  NSString* spaces = [NSString stringWithFormat:@"its %@", p.spaceCountText];
  if (quoted.count == 1) {
    spaces = [NSString stringWithFormat:@"its Space %@ removed with its tabs", quoted.firstObject];
  } else if (quoted.count > 1) {
    NSString* list = [[quoted subarrayWithRange:NSMakeRange(0, quoted.count - 1)]
        componentsJoinedByString:@", "];
    spaces = [NSString stringWithFormat:@"its %@ (%@ and %@) removed with their tabs",
                                        p.spaceCountText, list, quoted.lastObject];
  } else {
    spaces = [spaces stringByAppendingString:@" removed"];
  }
  return [NSString stringWithFormat:@"Cookies, logins, history, passwords and extensions of this "
                                    @"profile will be erased, and %@. This cannot be undone.",
                                    spaces];
}

// One row of the profile list: emoji, name, "N Space(s)".
@interface XNProfileRowView : NSTableCellView
@property(nonatomic, readonly) NSTextField* emojiLabel;
@property(nonatomic, readonly) NSTextField* nameLabel;
@property(nonatomic, readonly) NSTextField* countLabel;
@end

@implementation XNProfileRowView

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _emojiLabel = XNLabel(@"", [XNTheme fontOfSize:20 weight:NSFontWeightRegular], XNTheme.primaryText);
    _nameLabel = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightSemibold], XNTheme.primaryText);
    _countLabel = XNLabel(@"", SmallFont(), XNTheme.secondaryText);
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_nameLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView* text = VStack(@[ _nameLabel, _countLabel ], 1);
    NSStackView* row = HRow(@[ _emojiLabel, text ], 10);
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
  NSPopUpButton* _sheetSpace;
  NSTextField* _sheetSpaceNote;
  // The add sheet's Space choices (popup item i + 1 = |_sheetSpaces[i]|).
  NSArray<XNSpace*>* _sheetSpaces;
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
- (NSPopUpButton*)sheetSpacePopup { return _sheetSpace; }
- (NSTextField*)sheetSpaceNote { return _sheetSpaceNote; }

- (BOOL)modelHasProfiles {
  id<XNBrowserModelProtocol> model = self.model;
  return [model respondsToSelector:@selector(profiles)] &&
         [model respondsToSelector:@selector(loadSettingsForProfile:completion:)] &&
         !XNIsPrivateModel(model);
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
  NSTextField* scope =
      Note(@"Settings on the right belong to the selected profile only. The sidebar, appearance, "
           @"Links rules and shortcuts are shared by every profile.");
  NSView* pane = WrapPane(@[ intro, main, scope ], @[ main ]);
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

  XNGlassView* card = [[XNGlassView alloc] initWithFrame:NSMakeRect(0, 0, kListWidth, kListHeight)];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.cornerRadius = 12;
  card.contentView = content;
  XNActivate(@[
    [card.widthAnchor constraintEqualToConstant:kListWidth],
    [card.heightAnchor constraintEqualToConstant:kListHeight],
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
  NSStackView* searchButtonRow = HRow(@[ XNFlexibleSpacer(), _searchSettings ], 0);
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

  for (NSView* v in @[ engineRow, searchButtonRow, suggestRow, archiveRow, downloadRow ]) {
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
    NSStackView* row = HRow(@[ icon, b ], 8);
    [b.heightAnchor constraintEqualToConstant:24].active = YES;
    [_dataRows addObject:b];
    [views addObject:row];
    [wide addObject:row];
  }

  NSStackView* column = VStack(views, 10);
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
    NSString* current = model.store.currentSpace.profileIdentifier;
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
  _add.enabled = has && [model respondsToSelector:@selector(addProfileNamed:emoji:)];
  _remove.enabled = has && _selectedID && [model respondsToSelector:@selector(canRemoveProfile:)] &&
                    [model canRemoveProfile:_selectedID];
  _remove.toolTip = _profiles.count <= 1 ? @"The last profile cannot be removed" : @"Remove Profile";
  _rename.enabled = has && _selectedID && [model respondsToSelector:@selector(renameProfile:to:)];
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
  cell.emojiLabel.stringValue = p.emoji ?: @"👤";
  cell.nameLabel.stringValue = p.name;
  cell.countLabel.stringValue = p.spaceCountText;
  cell.accessibilityElement = YES;
  cell.accessibilityRole = NSAccessibilityRowRole;
  cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", p.name, p.spaceCountText];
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
  _title.stringValue = p ? [NSString stringWithFormat:@"%@  %@", p.emoji ?: @"👤", p.name] : @"";
}

- (void)setSettingsEnabled:(BOOL)on {
  _engines.enabled = on && !_settings.searchEngineManaged && _settings.searchEngines.count > 0;
  _searchSettings.enabled = on;
  _suggest.enabled = on;
  _archive.enabled = on;
  _downloadChoose.enabled = on;
  for (NSButton* b in _dataRows) {
    b.enabled = _selectedID != nil &&
                [self.model respondsToSelector:@selector(openSettingsPage:forProfile:)];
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
  if (!pid || ![model respondsToSelector:@selector(setProfileSetting:value:forProfile:completion:)]) {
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
  if (_selectedID && [model respondsToSelector:@selector(openSettingsPage:forProfile:)]) {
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
                    me->_sheetSpace = nil;
                    me->_sheetSpaceNote = nil;
                    me->_sheetSpaces = nil;
                  }
                }];
}

- (void)addClicked:(id)sender {
  id<XNBrowserModelProtocol> model = self.model;
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Add a Profile";
  alert.informativeText = @"A profile keeps its own history, logins, cookies and extensions. "
                          @"Its first Space is created with it, or an existing Space moves in.";
  _sheetName = SheetField(@"", @"Name", 220);
  _sheetEmoji = SheetField(@"", @"Emoji (optional)", 120);
  NSMutableArray<NSView*>* rows = [NSMutableArray arrayWithArray:@[ _sheetName, _sheetEmoji ]];
  CGFloat height = 56;
  _sheetSpace = nil;
  _sheetSpaceNote = nil;
  _sheetSpaces = nil;
  if ([model respondsToSelector:@selector(addProfileNamed:emoji:movingSpace:completion:)] &&
      [model respondsToSelector:@selector(canMoveSpaceToNewProfile:)]) {
    // First Space: a new one, or an existing Space whose profile has others.
    _sheetSpace = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 240, 26) pullsDown:NO];
    _sheetSpace.autoenablesItems = NO;
    _sheetSpace.accessibilityLabel = @"First Space";
    [_sheetSpace addItemWithTitle:@"New Space"];
    NSMutableArray<XNSpace*>* spaces = [NSMutableArray array];
    for (XNSpace* space in model.store.spaces) {
      [_sheetSpace addItemWithTitle:[NSString stringWithFormat:@"Move %@ %@", space.emoji ?: @"",
                                                               space.name ?: @""]];
      NSMenuItem* item = _sheetSpace.lastItem;
      item.enabled = [model canMoveSpaceToNewProfile:space];
      item.toolTip = item.enabled ? nil : @"The only Space of its profile";
      [spaces addObject:space];
    }
    _sheetSpaces = spaces;
    _sheetSpace.target = self;
    _sheetSpace.action = @selector(sheetSpaceChosen:);
    _sheetSpaceNote = Note(@"");
    _sheetSpaceNote.preferredMaxLayoutWidth = 240;
    NSTextField* label = XNLabel(@"First Space", BodyFont(), XNTheme.secondaryText);
    [rows addObjectsFromArray:@[ HRow(@[ label, _sheetSpace ], 8), _sheetSpaceNote ]];
    height += 8 + 26 + 8 + 44;
    [self sheetSpaceChosen:_sheetSpace];
  }
  NSStackView* fields = VStack(rows, 8);
  fields.alignment = NSLayoutAttributeLeading;
  fields.translatesAutoresizingMaskIntoConstraints = YES;
  fields.frame = NSMakeRect(0, 0, 240, height);
  alert.accessoryView = fields;
  [alert addButtonWithTitle:@"Add Profile"];
  [alert addButtonWithTitle:@"Cancel"];
  alert.window.initialFirstResponder = _sheetName;
  NSTextField* name = _sheetName;
  NSTextField* emoji = _sheetEmoji;
  NSPopUpButton* spacePopup = _sheetSpace;
  NSArray<XNSpace*>* choices = _sheetSpaces;
  __weak XNProfilesPane* weakSelf = self;
  [self beginAlert:alert
              then:^(NSModalResponse response) {
                if (response != NSAlertFirstButtonReturn) {
                  return;
                }
                NSInteger i = spacePopup ? spacePopup.indexOfSelectedItem - 1 : -1;
                XNSpace* moving = i >= 0 && i < (NSInteger)choices.count ? choices[(NSUInteger)i] : nil;
                [weakSelf addProfileNamed:name.stringValue
                                    emoji:FirstGlyph(emoji.stringValue)
                              movingSpace:moving];
              }];
}

- (void)sheetSpaceChosen:(id)sender {
  NSInteger i = _sheetSpace.indexOfSelectedItem - 1;
  XNSpace* space = i >= 0 && i < (NSInteger)_sheetSpaces.count ? _sheetSpaces[(NSUInteger)i] : nil;
  if (space && ![_sheetSpace itemAtIndex:i + 1].enabled) {
    [_sheetSpace selectItemAtIndex:0];
    space = nil;
  }
  _sheetSpaceNote.stringValue =
      space ? [NSString stringWithFormat:@"“%@” moves with its tabs, pinned tabs and favorites. "
                                         @"Its cookies, logins and history stay with its old profile.",
                                         space.name]
            : @"A new, empty Space is created in the new profile.";
}

- (void)addProfileNamed:(NSString*)name emoji:(NSString*)emoji {
  [self addProfileNamed:name emoji:emoji movingSpace:nil];
}

- (void)addProfileNamed:(NSString*)name emoji:(NSString*)emoji movingSpace:(XNSpace*)space {
  id<XNBrowserModelProtocol> model = self.model;
  if (![model respondsToSelector:@selector(addProfileNamed:emoji:)] || XNIsPrivateModel(model)) {
    return;
  }
  if (space && [model respondsToSelector:@selector(addProfileNamed:emoji:movingSpace:completion:)]) {
    __weak XNProfilesPane* weakSelf = self;
    [model addProfileNamed:name
                     emoji:FirstGlyph(emoji)
               movingSpace:space
                completion:^(XNProfileInfo* added) {
                  XNProfilesPane* me = weakSelf;
                  if (!me) {
                    return;
                  }
                  if (!added) {
                    [me reloadProfilesSelecting:me->_selectedID];
                    [me showError:@"The Space could not be moved to a new profile."];
                    return;
                  }
                  [me reloadProfilesSelecting:added.identifier];
                }];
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
  alert.informativeText = XNRemoveProfileText(p);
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
  if (!pid || ![model respondsToSelector:@selector(removeProfile:)] || ![model canRemoveProfile:pid]) {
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
  if (!_selectedID || !trimmed.length || ![model respondsToSelector:@selector(renameProfile:to:)]) {
    return;
  }
  [model renameProfile:_selectedID to:trimmed];
  [self reloadProfilesSelecting:_selectedID];
}

@end
