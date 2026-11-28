// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"

#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

using namespace xnsettings;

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

// More Spaces than this scroll inside their own list instead of growing the
// window.
constexpr NSInteger kMaxInlineSpaces = 6;

}  // namespace

#pragma mark - General

@implementation XNGeneralPane {
  NSSwitch* _sidebarSwitch;
  NSSwitch* _peekSwitch;
  NSPopUpButton* _archive;
}

- (instancetype)init {
  return [super initWithIdentifier:@"general" title:@"General" symbolName:@"gearshape"];
}

- (NSSwitch*)sidebarSwitch { return _sidebarSwitch; }
- (NSSwitch*)peekSwitch { return _peekSwitch; }
- (NSPopUpButton*)archivePopup { return _archive; }

- (NSView*)buildView {
  id<XNBrowserModelProtocol> model = self.model;
  NSMutableArray* views = [NSMutableArray array];
  NSMutableArray* wide = [NSMutableArray array];
  _sidebarSwitch = nil;
  _peekSwitch = nil;
  if ([model respondsToSelector:@selector(sidebarVisibleSetting)]) {
    _sidebarSwitch = XNCreateToggle(model.sidebarVisibleSetting, self, @selector(sidebarChanged:));
    _sidebarSwitch.accessibilityLabel = @"Show the sidebar";
    NSView* row = FormRow(@"Show the sidebar", _sidebarSwitch);
    [views addObject:row];
    [wide addObject:row];
  }
  if ([model respondsToSelector:@selector(sidebarPeekEnabled)]) {
    _peekSwitch = XNCreateToggle(model.sidebarPeekEnabled, self, @selector(peekChanged:));
    _peekSwitch.accessibilityLabel = @"Peek at the sidebar on hover";
    NSView* row = FormRow(@"Peek at the hidden sidebar when the pointer hits the left edge", _peekSwitch);
    [views addObject:row];
    [wide addObject:row];
  }
  _archive = XNCreateCombobox(
      @[ @"12 hours", @"24 hours", @"7 days", @"30 days", @"Never" ],
      ArchiveIndexForInterval(model ? model.archiveInterval : XNArchiveIntervalDefault));
  _archive.target = self;
  _archive.action = @selector(archiveChanged:);
  _archive.accessibilityLabel = @"Archive inactive tabs after";
  NSView* archiveRow = FormRow(@"Archive inactive tabs after", _archive);
  NSTextField* note = Note(@"Pinned tabs, favorites and the tab you are on are never archived.");
  [views addObjectsFromArray:@[ archiveRow, note ]];
  [wide addObject:archiveRow];
  return WrapPane(views, wide);
}

- (void)sidebarChanged:(NSSwitch*)sender {
  id<XNBrowserModelProtocol> model = self.model;
  if ([model respondsToSelector:@selector(setSidebarVisibleSetting:)]) {
    model.sidebarVisibleSetting = sender.state == NSControlStateValueOn;
  }
}

- (void)peekChanged:(NSSwitch*)sender {
  id<XNBrowserModelProtocol> model = self.model;
  if ([model respondsToSelector:@selector(setSidebarPeekEnabled:)]) {
    model.sidebarPeekEnabled = sender.state == NSControlStateValueOn;
  }
}

- (void)archiveChanged:(NSPopUpButton*)sender {
  NSInteger i = sender.indexOfSelectedItem;
  id<XNBrowserModelProtocol> model = self.model;
  if (model && i >= 0 && i < (NSInteger)std::size(kArchiveChoices)) {
    model.archiveInterval = kArchiveChoices[i];
  }
}

@end

#pragma mark - Appearance

@implementation XNAppearancePane {
  NSPopUpButton* _scheme;
  NSMutableArray<NSTextField*>* _nameFields;
  NSButton* _addSpace;
}

- (instancetype)init {
  return [super initWithIdentifier:@"appearance" title:@"Appearance" symbolName:@"circle.lefthalf.filled"];
}

- (NSPopUpButton*)schemePopup { return _scheme; }
- (NSArray<NSTextField*>*)spaceNameFields { return _nameFields ?: @[]; }
- (NSButton*)addSpaceButton { return _addSpace; }

- (NSView*)buildView {
  id<XNBrowserModelProtocol> model = self.model;
  _scheme = XNCreateCombobox(@[ @"Match System", @"Light", @"Dark" ], XNCurrentAppearanceChoice());
  _scheme.target = self;
  _scheme.action = @selector(schemeChanged:);
  _scheme.accessibilityLabel = @"Appearance";
  NSView* schemeRow = FormRow(@"Appearance", _scheme);
  NSTextField* look = Note(@"Each space has its own background, pattern, glass level and blur. "
                           @"Use Customize Space in the sidebar to change them.");

  NSMutableArray* views = [NSMutableArray arrayWithArray:@[ schemeRow, look ]];
  NSMutableArray* wide = [NSMutableArray arrayWithObject:schemeRow];
  NSTextField* spacesTitle = XNLabel(@"Spaces", [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
                                     XNTheme.primaryText);
  [views addObject:spacesTitle];

  _nameFields = [NSMutableArray array];
  NSMutableArray<NSView*>* rows = [NSMutableArray array];
  NSInteger index = 0;
  for (XNSpace* space in model.spaces) {
    NSTextField* emoji = XNLabel(space.emoji ?: @"", [XNTheme fontOfSize:18 weight:NSFontWeightRegular],
                                 XNTheme.primaryText);
    NSTextField* name = [[NSTextField alloc] init];
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.stringValue = space.name ?: @"";
    name.bezelStyle = NSTextFieldRoundedBezel;
    name.tag = index++;
    name.target = self;
    name.action = @selector(spaceNameChanged:);
    name.accessibilityLabel = [NSString stringWithFormat:@"Name of space %@", space.name];
    [name.widthAnchor constraintGreaterThanOrEqualToConstant:200].active = YES;
    [_nameFields addObject:name];
    [rows addObject:HRow(@[ emoji, name ], 10)];
  }
  if (rows.count > (NSUInteger)kMaxInlineSpaces) {
    NSStackView* list = VStack(rows, 8);
    list.edgeInsets = NSEdgeInsetsMake(2, 0, 2, 0);
    NSScrollView* scroll = [[NSScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    NSView* doc = [[NSView alloc] init];
    doc.translatesAutoresizingMaskIntoConstraints = NO;
    [doc addSubview:list];
    XNPinEdges(list, doc, NSEdgeInsetsZero);
    scroll.documentView = doc;
    XNActivate(@[
      [doc.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor],
      [scroll.heightAnchor constraintEqualToConstant:kMaxInlineSpaces * 36],
    ]);
    [views addObject:scroll];
    [wide addObject:scroll];
  } else {
    for (NSView* r in rows) {
      [views addObject:r];
      [wide addObject:r];
    }
  }
  _addSpace = XNCreateSecondaryButton(@"Add Space", self, @selector(addSpace:));
  NSTextField* note = Note(@"Rename a space here. Change its emoji, background and glass with "
                           @"Customize Space, and delete it from the sidebar's space menu.");
  [views addObjectsFromArray:@[ _addSpace, note ]];
  return WrapPane(views, wide);
}

- (void)schemeChanged:(NSPopUpButton*)sender {
  XNApplyAppearance((XNAppearanceChoice)sender.indexOfSelectedItem);
}

- (void)spaceNameChanged:(NSTextField*)sender {
  id<XNBrowserModelProtocol> model = self.model;
  NSArray<XNSpace*>* spaces = model.spaces;
  if (sender.tag >= 0 && sender.tag < (NSInteger)spaces.count) {
    [model renameSpace:spaces[(NSUInteger)sender.tag] to:sender.stringValue];
  }
}

- (void)addSpace:(id)sender {
  [self.model addSpaceNamed:@"New Space"];
}

@end

#pragma mark - Profiles (placeholder)

@implementation XNProfilesPane

- (instancetype)init {
  return [super initWithIdentifier:@"profiles" title:@"Profiles" symbolName:@"person.2"];
}

- (NSView*)buildView {
  NSTextField* intro = Note(@"Profiles keep your data separate across Spaces: history, logins, "
                            @"cookies and extensions.");
  NSTextField* soon = Note(@"Profile management (add, rename, remove, per-profile settings) will "
                           @"appear here.");
  return WrapPane(@[ intro, soon ], @[]);
}

@end

#pragma mark - Links (Pathfinder)

@implementation XNLinksPane {
  XNPathfinderSettingsView* _pathfinder;
}

- (instancetype)init {
  if ((self = [super initWithIdentifier:@"links" title:@"Links" symbolName:@"signpost.right.and.left"])) {
    // The rules table scrolls, so the pane has one height.
    self.fixedHeight = 600;
  }
  return self;
}

- (XNPathfinderSettingsView*)pathfinderView { return _pathfinder; }

- (NSView*)buildView {
  _pathfinder = [[XNPathfinderSettingsView alloc] initWithStore:self.store ?: XNPathfinderStore.shared];
  return _pathfinder;
}

- (void)invalidate {
  [super invalidate];
  _pathfinder = nil;
}

@end

#pragma mark - Shortcuts (placeholder)

@implementation XNShortcutsPane

- (instancetype)init {
  return [super initWithIdentifier:@"shortcuts" title:@"Shortcuts" symbolName:@"keyboard"];
}

- (NSView*)buildView {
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
  NSMutableArray* views = [NSMutableArray array];
  NSMutableArray* wide = [NSMutableArray array];
  for (NSArray* s in shortcuts) {
    NSTextField* keys = XNLabel(s[1], [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular],
                                XNTheme.secondaryText);
    NSView* row = HRow(@[ Body(s[0]), XNFlexibleSpacer(), keys ], 12);
    [views addObject:row];
    [wide addObject:row];
  }
  [views addObject:Note(@"In this window: ⌘1…⌘6 switch panes, ⌘W closes. Editing shortcuts will "
                        @"appear here.")];
  return WrapPane(views, wide);
}

@end

#pragma mark - Advanced

@implementation XNAdvancedPane {
  NSButton* _chromium;
  NSButton* _privacy;
  NSButton* _devTools;
  NSButton* _reset;
  NSButton* _dataFolder;
}

@synthesize openFolderHandler = _openFolderHandler;

- (instancetype)init {
  return [super initWithIdentifier:@"advanced" title:@"Advanced" symbolName:@"gearshape.2"];
}

- (NSButton*)chromiumSettingsButton { return _chromium; }
- (NSButton*)chromiumPrivacyButton { return _privacy; }
- (NSButton*)developerToolsButton { return _devTools; }
- (NSButton*)resetButton { return _reset; }
- (NSButton*)openDataFolderButton { return _dataFolder; }

- (NSURL*)dataFolderURL {
  id<XNBrowserModelProtocol> model = self.model;
  if ([model respondsToSelector:@selector(dataFolderURL)]) {
    NSURL* url = [model dataFolderURL];
    if (url) {
      return url;
    }
  }
  NSString* bundle = NSBundle.mainBundle.bundleIdentifier;
  NSURL* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask].firstObject;
  return bundle.length ? [support URLByAppendingPathComponent:bundle isDirectory:YES] : nil;
}

static NSTextField* SectionHeading(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

- (NSView*)buildView {
  id<XNBrowserModelProtocol> model = self.model;
  NSMutableArray* views = [NSMutableArray array];
  _chromium = nil;
  _privacy = nil;
  _devTools = nil;

  [views addObject:SectionHeading(@"Chromium")];
  if ([model respondsToSelector:@selector(openSettingsPage:)]) {
    _chromium = XNCreateSecondaryButton(@"Chromium Settings…", self, @selector(openChromiumSettings:));
    _privacy = XNCreateSecondaryButton(@"Chromium Privacy Settings…", self, @selector(openChromiumPrivacy:));
    [views addObject:HRow(@[ _chromium, _privacy ], 10)];
  }
  [views addObject:Note(@"The full browser settings: search engines, passwords, extensions, "
                        @"privacy and security.")];

  [views addObject:SectionHeading(@"Developer")];
  if ([model respondsToSelector:@selector(executeBrowserCommand:)]) {
    _devTools = XNCreateSecondaryButton(@"Developer Tools", self, @selector(openDeveloperTools:));
    _devTools.enabled = ![model respondsToSelector:@selector(isBrowserCommandEnabled:)] ||
                        [model isBrowserCommandEnabled:XNBrowserCommandDeveloperTools];
    [views addObject:_devTools];
  }
  NSButton* clear = XNCreateSecondaryButton(@"Clear Pathfinder Access Cache", self,
                                            @selector(clearAccessCache:));
  clear.toolTip = @"Forgets which profiles could open which links (Links > access check).";
  [views addObject:clear];

  [views addObject:SectionHeading(@"Xenon data")];
  _reset = XNCreateSecondaryButton(@"Reset Xenon state…", self, @selector(resetClicked:));
  _dataFolder = XNCreateSecondaryButton(@"Open data folder", self, @selector(openDataFolder:));
  NSURL* folder = self.dataFolderURL;
  _dataFolder.enabled = folder != nil && ([folder checkResourceIsReachableAndReturnError:nil] ||
                                          self.openFolderHandler != nil);
  [views addObject:HRow(@[ _reset, _dataFolder ], 10)];
  [views addObject:Note(@"Reset puts Xenon's settings back to their defaults (sidebar, peek, archive "
                        @"time, colour scheme). Spaces, tabs, favorites, profiles and link rules are "
                        @"kept.")];
  return WrapPane(views, @[]);
}

- (void)openChromiumSettings:(id)sender {
  [self.model openSettingsPage:nil];
}

- (void)openChromiumPrivacy:(id)sender {
  [self.model openSettingsPage:@"privacy"];
}

- (void)openDeveloperTools:(id)sender {
  [self.model executeBrowserCommand:XNBrowserCommandDeveloperTools];
}

- (void)clearAccessCache:(id)sender {
  [NSNotificationCenter.defaultCenter postNotificationName:@"XNPathfinderClearAccessCache"
                                                    object:self.store];
}

- (void)resetClicked:(id)sender {
  NSWindow* window = self.hostWindow;
  if (!window) {
    return;
  }
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Reset Xenon state?";
  alert.informativeText = @"Sidebar, peek, archive time and colour scheme go back to their defaults. "
                          @"Your Spaces, tabs, favorites, profiles and link rules are not touched.";
  [alert addButtonWithTitle:@"Reset"];
  [alert addButtonWithTitle:@"Cancel"];
  alert.buttons.firstObject.hasDestructiveAction = YES;
  __weak XNAdvancedPane* weakSelf = self;
  [alert beginSheetModalForWindow:window
                completionHandler:^(NSModalResponse response) {
                  if (response == NSAlertFirstButtonReturn) {
                    [weakSelf resetXenonState];
                  }
                }];
}

- (void)resetXenonState {
  id<XNBrowserModelProtocol> model = self.model;
  if ([model respondsToSelector:@selector(setSidebarVisibleSetting:)]) {
    model.sidebarVisibleSetting = YES;
  }
  if ([model respondsToSelector:@selector(setSidebarPeekEnabled:)]) {
    model.sidebarPeekEnabled = YES;
  }
  if (model) {
    model.archiveInterval = XNArchiveIntervalDefault;
  }
  XNApplyAppearance(XNAppearanceChoiceSystem);
  // Other panes show the old values until rebuilt.
  [NSNotificationCenter.defaultCenter postNotificationName:XNSettingsDidResetNotification object:self];
}

- (void)openDataFolder:(id)sender {
  NSURL* url = self.dataFolderURL;
  if (!url) {
    return;
  }
  if (_openFolderHandler) {
    _openFolderHandler(url);
  } else {
    [NSWorkspace.sharedWorkspace openURL:url];
  }
}

@end
