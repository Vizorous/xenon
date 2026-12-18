// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_generator.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

#include <initializer_list>

using namespace xnsettings;

namespace {

// More Spaces than this scroll inside their own list instead of growing the
// window.
constexpr NSInteger kMaxInlineSpaces = 6;

}  // namespace

#pragma mark - General

@implementation XNGeneralPane {
  NSSwitch* _sidebarSwitch;
  NSSwitch* _peekSwitch;
  NSTextField* _defaultLabel;
  NSButton* _makeDefault;
  NSPopUpButton* _startup;
  NSTextField* _startupManaged;
  // Bumped when the view is rebuilt: a late default-browser answer for an old
  // view is dropped.
  NSUInteger _viewGeneration;
}

- (instancetype)init {
  return [super initWithIdentifier:@"general" title:@"General" symbolName:@"gearshape"];
}

- (NSSwitch*)sidebarSwitch { return _sidebarSwitch; }
- (NSSwitch*)peekSwitch { return _peekSwitch; }
- (NSTextField*)defaultBrowserLabel { return _defaultLabel; }
- (NSButton*)makeDefaultButton { return _makeDefault; }
- (NSPopUpButton*)startupPopup { return _startup; }
- (NSTextField*)startupManagedLabel { return _startupManaged; }

- (void)showDefaultBrowserState:(XNDefaultBrowserState)state {
  NSString* app = @"Xenon";
  switch (state) {
    case XNDefaultBrowserStateDefault:
      _defaultLabel.stringValue = [app stringByAppendingString:@" is your default browser"];
      _makeDefault.enabled = NO;
      break;
    case XNDefaultBrowserStateNotDefault:
      _defaultLabel.stringValue = [app stringByAppendingString:@" is not your default browser"];
      _makeDefault.enabled = YES;
      break;
    case XNDefaultBrowserStateUnknown:
      _defaultLabel.stringValue = @"Checking the default browser…";
      _makeDefault.enabled = YES;
      break;
  }
  _defaultLabel.accessibilityLabel = _defaultLabel.stringValue;
}

- (void)makeDefaultClicked:(id)sender {
  NSUInteger generation = _viewGeneration;
  __weak XNGeneralPane* weakSelf = self;
  [self.model makeDefaultBrowser:^(XNDefaultBrowserState state) {
    XNGeneralPane* s = weakSelf;
    if (s && s->_viewGeneration == generation) {
      [s showDefaultBrowserState:state];
    }
  }];
}

- (void)startupChanged:(NSPopUpButton*)sender {
  self.model.startupBehavior = sender.selectedItem.tag == XNStartupBehaviorContinue
                                   ? XNStartupBehaviorContinue
                                   : XNStartupBehaviorNewTab;
}

- (NSView*)buildView {
  id<XNBrowserModelProtocol> model = self.model;
  NSMutableArray* views = [NSMutableArray array];
  NSMutableArray* wide = [NSMutableArray array];
  _sidebarSwitch = nil;
  _peekSwitch = nil;
  _defaultLabel = nil;
  _makeDefault = nil;
  _startup = nil;
  _startupManaged = nil;
  ++_viewGeneration;
  if (model) {
    _defaultLabel = Body(@"");
    _makeDefault = XNCreateSecondaryButton(@"Make Default", self, @selector(makeDefaultClicked:));
    _makeDefault.accessibilityLabel = @"Make Xenon the default browser";
    _makeDefault.accessibilityHelp = @"Asks macOS to open web links in Xenon";
    NSView* row = SettingRow(@[ _defaultLabel, XNFlexibleSpacer(), _makeDefault ], 12);
    [views addObject:row];
    [wide addObject:row];
    [self showDefaultBrowserState:XNDefaultBrowserStateUnknown];
    NSUInteger generation = _viewGeneration;
    __weak XNGeneralPane* weakSelf = self;
    [model checkDefaultBrowser:^(XNDefaultBrowserState state) {
      XNGeneralPane* s = weakSelf;
      if (s && s->_viewGeneration == generation) {
        [s showDefaultBrowserState:state];
      }
    }];
  }
  if (model) {
    _startup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _startup.translatesAutoresizingMaskIntoConstraints = NO;
    [_startup addItemsWithTitles:@[ @"Open a new tab", @"Continue where you left off" ]];
    _startup.itemArray[0].tag = XNStartupBehaviorNewTab;
    _startup.itemArray[1].tag = XNStartupBehaviorContinue;
    XNStartupBehavior current = model.startupBehavior;
    if (current == XNStartupBehaviorOther) {
      [_startup insertItemWithTitle:@"Open specific pages" atIndex:0];
      _startup.itemArray[0].tag = XNStartupBehaviorOther;
      _startup.itemArray[0].enabled = NO;
    }
    [_startup selectItemWithTag:current];
    _startup.target = self;
    _startup.action = @selector(startupChanged:);
    _startup.accessibilityLabel = @"On startup";
    _startup.accessibilityHelp = @"What Xenon opens when it starts";
    BOOL managed = model.startupBehaviorManaged;
    _startup.enabled = !managed;
    NSView* row = FormRow(@"On startup", _startup);
    [views addObject:row];
    [wide addObject:row];
    if (managed) {
      _startupManaged = Note(@"This setting is managed by your administrator.");
      [views addObject:_startupManaged];
    } else if (current == XNStartupBehaviorOther) {
      [views addObject:Note(@"Specific startup pages are set in Chromium Settings (Advanced).")];
    }
  }
  _sidebarSwitch = XNCreateToggle(XNShellState.defaultSidebarVisible, self, @selector(sidebarChanged:));
  _sidebarSwitch.accessibilityLabel = @"Show the sidebar";
  NSView* sidebarRow = FormRow(@"Show the sidebar", _sidebarSwitch);
  [views addObject:sidebarRow];
  [wide addObject:sidebarRow];
  _peekSwitch = XNCreateToggle(XNShellState.defaultPeekEnabled, self, @selector(peekChanged:));
  _peekSwitch.accessibilityLabel = @"Peek at the sidebar on hover";
  NSView* peekRow = FormRow(@"Peek at the hidden sidebar when the pointer hits the left edge", _peekSwitch);
  [views addObject:peekRow];
  [wide addObject:peekRow];
  [views addObject:Note(@"These settings apply to every profile and Space. Archive time, search "
                        @"engine and download folder are set per profile, in Profiles.")];
  return WrapPane(views, wide);
}

// Every open window follows, and new windows start that way.
- (void)sidebarChanged:(NSSwitch*)sender {
  XNShellState.defaultSidebarVisible = sender.state == NSControlStateValueOn;
}

- (void)peekChanged:(NSSwitch*)sender {
  XNShellState.defaultPeekEnabled = sender.state == NSControlStateValueOn;
}

@end

#pragma mark - Appearance

@implementation XNAppearancePane {
  NSPopUpButton* _scheme;
  NSMutableArray<NSTextField*>* _nameFields;
  NSMutableArray<NSPopUpButton*>* _stylePopups;
  NSMutableArray<NSSlider*>* _intensitySliders;
  NSMutableArray<NSButton*>* _moveUpButtons;
  NSMutableArray<NSButton*>* _moveDownButtons;
  NSButton* _addSpace;
}

- (instancetype)init {
  return [super initWithIdentifier:@"appearance" title:@"Appearance" symbolName:@"circle.lefthalf.filled"];
}

- (NSPopUpButton*)schemePopup { return _scheme; }
- (NSArray<NSTextField*>*)spaceNameFields { return _nameFields ?: @[]; }
- (NSArray<NSPopUpButton*>*)spaceStylePopups { return _stylePopups ?: @[]; }
- (NSArray<NSSlider*>*)spaceIntensitySliders { return _intensitySliders ?: @[]; }
- (NSButton*)addSpaceButton { return _addSpace; }
- (NSArray<NSButton*>*)spaceMoveUpButtons { return _moveUpButtons ?: @[]; }
- (NSArray<NSButton*>*)spaceMoveDownButtons { return _moveDownButtons ?: @[]; }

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
  _stylePopups = [NSMutableArray array];
  _intensitySliders = [NSMutableArray array];
  _moveUpButtons = [NSMutableArray array];
  _moveDownButtons = [NSMutableArray array];
  NSArray<NSString*>* styleIDs = [XNSpacePattern allPatternIDs];
  NSMutableArray<NSString*>* styleNames = [NSMutableArray array];
  for (NSString* sid in styleIDs) {
    [styleNames addObject:[XNSpacePattern displayNameForPattern:sid]];
  }
  NSMutableArray<NSView*>* rows = [NSMutableArray array];
  NSInteger index = 0;
  for (XNSpace* space in model.spaceList.spaces) {
    NSTextField* emoji = XNLabel(@"", [XNTheme fontOfSize:18 weight:NSFontWeightRegular],
                                 XNTheme.primaryText);
    XNSetIconLabel(emoji, space.emoji);
    NSTextField* name = [[NSTextField alloc] init];
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.stringValue = space.name ?: @"";
    name.bezelStyle = NSTextFieldRoundedBezel;
    name.tag = index++;
    name.target = self;
    name.action = @selector(spaceNameChanged:);
    name.accessibilityLabel = [NSString stringWithFormat:@"Name of space %@", space.name];
    [name.widthAnchor constraintGreaterThanOrEqualToConstant:140].active = YES;
    [_nameFields addObject:name];
    NSUInteger styleIndex = [styleIDs indexOfObject:space.patternID ?: @"none"];
    NSPopUpButton* style =
        XNCreateCombobox(styleNames, styleIndex == NSNotFound ? 0 : (NSInteger)styleIndex);
    style.tag = name.tag;
    style.target = self;
    style.action = @selector(spaceStyleChanged:);
    style.accessibilityLabel = [NSString stringWithFormat:@"Pattern of space %@", space.name];
    [_stylePopups addObject:style];
    NSSlider* intensity = XNCreateSlider(space.patternOpacity);
    intensity.tag = name.tag;
    intensity.target = self;
    intensity.action = @selector(spaceIntensityChanged:);
    intensity.enabled = ![space.patternID isEqualToString:@"none"];
    intensity.accessibilityLabel =
        [NSString stringWithFormat:@"Pattern intensity of space %@", space.name];
    [intensity.widthAnchor constraintEqualToConstant:80].active = YES;
    [_intensitySliders addObject:intensity];
    NSButton* (^moveButton)(NSString*, NSString*, SEL) = ^NSButton*(NSString* symbol, NSString* verb, SEL action) {
      NSButton* b = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol
                                                         accessibilityDescription:verb]
                                       target:self
                                       action:action];
      b.tag = name.tag;
      b.bezelStyle = NSBezelStyleInline;
      b.toolTip = verb;
      b.accessibilityLabel = [NSString stringWithFormat:@"%@ space %@", verb, space.name];
      return b;
    };
    NSButton* up = moveButton(@"chevron.up", @"Move up", @selector(spaceMoveUp:));
    up.enabled = [model canMoveSpace:space by:-1];
    NSButton* down = moveButton(@"chevron.down", @"Move down", @selector(spaceMoveDown:));
    down.enabled = [model canMoveSpace:space by:1];
    [_moveUpButtons addObject:up];
    [_moveDownButtons addObject:down];
    [rows addObject:SettingRow(@[ emoji, name, style, intensity, up, down ], 10)];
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
      [scroll.heightAnchor constraintEqualToConstant:kMaxInlineSpaces * (kSettingsRowHeight + 8)],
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
  NSTextField* note = Note(@"Rename a space or move it up or down here. Change its emoji, background and glass with "
                           @"Customize Space, and delete it from the sidebar's space menu.");
  [views addObjectsFromArray:@[ _addSpace, note ]];
  return WrapPane(views, wide);
}

- (void)schemeChanged:(NSPopUpButton*)sender {
  XNApplyAppearance((XNAppearanceChoice)sender.indexOfSelectedItem);
}

- (void)spaceNameChanged:(NSTextField*)sender {
  id<XNBrowserModelProtocol> model = self.model;
  NSArray<XNSpace*>* spaces = model.spaceList.spaces;
  if (sender.tag >= 0 && sender.tag < (NSInteger)spaces.count) {
    [model renameSpace:spaces[(NSUInteger)sender.tag] to:sender.stringValue];
  }
}

- (void)addSpace:(id)sender {
  [self.model addSpaceNamed:@"New Space"];
}

- (void)spaceMoveUp:(NSButton*)sender {
  [self xn_moveSpaceWithTag:sender.tag by:-1];
}

- (void)spaceMoveDown:(NSButton*)sender {
  [self xn_moveSpaceWithTag:sender.tag by:1];
}

// The Spaces list reloads from the model's change notification.
- (void)xn_moveSpaceWithTag:(NSInteger)tag by:(NSInteger)delta {
  id<XNBrowserModelProtocol> model = self.model;
  XNSpace* space = [self spaceForTag:tag];
  if (space && [model canMoveSpace:space by:delta]) {
    [model moveSpace:space toIndex:tag + delta];
  }
}

- (nullable XNSpace*)spaceForTag:(NSInteger)tag {
  NSArray<XNSpace*>* spaces = self.model.spaceList.spaces;
  return tag >= 0 && tag < (NSInteger)spaces.count ? spaces[(NSUInteger)tag] : nil;
}

- (void)setSpace:(XNSpace*)space
         pattern:(NSString*)pattern
         opacity:(CGFloat)opacity
            seed:(uint32_t)seed {
  [self.model setBackgroundPoints:space.backgroundPoints
                        patternID:pattern
                   patternOpacity:opacity
                             seed:seed
                         forSpace:space];
}

// Same rules as the Customize popover: a Space on its old tiled look (seed 0)
// gets a seed with another style.
- (void)spaceStyleChanged:(NSPopUpButton*)sender {
  XNSpace* space = [self spaceForTag:sender.tag];
  NSArray<NSString*>* ids = [XNSpacePattern allPatternIDs];
  NSInteger i = sender.indexOfSelectedItem;
  if (!space || i < 0 || i >= (NSInteger)ids.count) {
    return;
  }
  NSString* pattern = ids[(NSUInteger)i];
  uint32_t seed = space.backgroundSeed;
  if (seed == 0 && ![pattern isEqualToString:space.patternID] &&
      ![pattern isEqualToString:@"none"]) {
    seed = [XNSpaceGenerator newSeed];
  }
  CGFloat opacity = space.patternOpacity;
  if (![pattern isEqualToString:@"none"] && opacity < 0.05) {
    opacity = XNSliderDefaultValue;
  }
  [self setSpace:space pattern:pattern opacity:opacity seed:seed];
  if ((NSUInteger)sender.tag < _intensitySliders.count) {
    _intensitySliders[(NSUInteger)sender.tag].enabled = ![pattern isEqualToString:@"none"];
  }
}

- (void)spaceIntensityChanged:(NSSlider*)sender {
  XNSpace* space = [self spaceForTag:sender.tag];
  if (space) {
    [self setSpace:space
           pattern:space.patternID
           opacity:sender.doubleValue
              seed:space.backgroundSeed];
  }
}

@end

#pragma mark - Links (Pathfinder)

@implementation XNLinksPane {
  XNPathfinderSettingsView* _pathfinder;
}

- (instancetype)init {
  // No fixed height: the pane's height is the Auto Layout fitting height (the
  // rules table inside its card has its own fixed, scrolling height).
  return [super initWithIdentifier:@"links" title:@"Links" symbolName:@"signpost.right.and.left"];
}

- (XNPathfinderSettingsView*)pathfinderView { return _pathfinder; }

- (NSView*)buildView {
  _pathfinder = [[XNPathfinderSettingsView alloc] initWithStore:self.store ?: XNPathfinderStore.shared
                                                         model:self.model];
  return _pathfinder;
}

- (void)willShow {
  [_pathfinder reloadProfiles];
}

- (void)invalidate {
  [super invalidate];
  _pathfinder = nil;
}

@end


#pragma mark - Privacy

namespace {

struct PrivacyToggle {
  XNBrowserSettingKey __unsafe_unretained key;
  NSString* __unsafe_unretained title;
  BOOL needsServices;  // Greyed out while Helium services are off.
};

}  // namespace

@implementation XNPrivacyPane {
  NSMutableDictionary<XNBrowserSettingKey, NSSwitch*>* _switches;
  NSTextField* _instance;
  NSPopUpButton* _crash;
  id _observer;
}

- (instancetype)init {
  if ((self = [super initWithIdentifier:@"privacy" title:@"Privacy" symbolName:@"hand.raised"])) {
    __weak XNPrivacyPane* weakSelf = self;
    _observer = [NSNotificationCenter.defaultCenter addObserverForName:XNBrowserSettingsDidChangeNotification
                                                                object:nil
                                                                 queue:nil
                                                            usingBlock:^(NSNotification*) {
                                                              [weakSelf refreshValues];
                                                            }];
  }
  return self;
}

- (void)dealloc {
  if (_observer) {
    [NSNotificationCenter.defaultCenter removeObserver:_observer];
  }
}

- (NSSwitch*)switchForSetting:(XNBrowserSettingKey)key {
  return _switches[key];
}
- (NSTextField*)servicesInstanceField { return _instance; }
- (NSPopUpButton*)crashReportingPopup { return _crash; }

static NSTextField* PrivacyHeading(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

- (NSView*)buildView {
  id<XNBrowserModelProtocol> model = self.model;
  _switches = [NSMutableDictionary dictionary];
  _instance = nil;
  _crash = nil;
  NSMutableArray* views = [NSMutableArray array];
  NSMutableArray* wide = [NSMutableArray array];
  auto add = [&](NSView* v, BOOL isWide) {
    [views addObject:v];
    if (isWide) {
      [wide addObject:v];
    }
  };
  auto toggles = [&](std::initializer_list<PrivacyToggle> list) {
    for (const PrivacyToggle& t : list) {
      NSSwitch* sw = XNCreateToggle(NO, self, @selector(toggleChanged:));
      sw.identifier = t.key;
      sw.accessibilityLabel = t.title;
      _switches[t.key] = sw;
      add(FormRow(t.title, sw), YES);
    }
  };

  add(PrivacyHeading(@"Helium services"), NO);
  toggles({
      {XNBrowserSettingHeliumServices, @"Use Helium services", NO},
      {XNBrowserSettingExtensionProxy, @"Install and update extensions through Helium", YES},
      {XNBrowserSettingBangs, @"Bangs in the address bar (!w, !gh, …)", YES},
      {XNBrowserSettingFilterLists, @"Keep ad-blocking filter lists up to date", YES},
  });
  _instance = [NSTextField textFieldWithString:@""];
  _instance.translatesAutoresizingMaskIntoConstraints = NO;
  _instance.placeholderString = @"Helium (default)";
  _instance.target = self;
  _instance.action = @selector(instanceChanged:);
  _instance.accessibilityLabel = @"Services instance";
  _instance.accessibilityHelp = @"The address of a self-hosted Helium services instance; empty uses Helium's own";
  [_instance.widthAnchor constraintEqualToConstant:260].active = YES;
  add(FormRow(@"Services instance", _instance), YES);
  add(Note(@"Helium's own servers proxy extension downloads, bangs and filter lists so that "
           @"Google and other parties never see your browser. Nothing is logged."),
      NO);

  add(PrivacyHeading(@"Privacy"), NO);
  toggles({
      {XNBrowserSettingGlobalPrivacyControl, @"Ask websites not to sell or share my data (GPC)", NO},
      {XNBrowserSettingFingerprintNoise, @"Add noise to fingerprinting APIs", NO},
  });

  add(PrivacyHeading(@"Address bar"), NO);
  toggles({
      {XNBrowserSettingHistorySuggestions, @"Suggest pages from history", NO},
      {XNBrowserSettingBookmarkSuggestions, @"Suggest bookmarks", NO},
  });

  add(PrivacyHeading(@"Crash reports"), NO);
  _crash = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  _crash.translatesAutoresizingMaskIntoConstraints = NO;
  [_crash addItemsWithTitles:@[ @"Don't send", @"Ask before sending", @"Send automatically" ]];
  _crash.itemArray[0].tag = XNCrashReportingModeOff;
  _crash.itemArray[1].tag = XNCrashReportingModeAsk;
  _crash.itemArray[2].tag = XNCrashReportingModeAutomatic;
  _crash.target = self;
  _crash.action = @selector(crashChanged:);
  _crash.accessibilityLabel = @"Crash reports";
  add(FormRow(@"When Xenon crashes", _crash), YES);

  add(Note(@"These settings apply to every profile and Space."), NO);
  (void)model;
  [self refreshValues];
  return WrapPane(views, wide);
}

- (void)refreshValues {
  id<XNBrowserModelProtocol> model = self.model;
  BOOL services = [[model browserSettingValue:XNBrowserSettingHeliumServices] boolValue];
  for (XNBrowserSettingKey key in _switches) {
    NSSwitch* sw = _switches[key];
    id value = [model browserSettingValue:key];
    sw.state = [value boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL needsServices = key == XNBrowserSettingExtensionProxy || key == XNBrowserSettingBangs ||
                         key == XNBrowserSettingFilterLists;
    sw.enabled = model && value && ![model isBrowserSettingManaged:key] && (!needsServices || services);
  }
  if (_instance) {
    id v = [model browserSettingValue:XNBrowserSettingServicesInstance];
    NSString* text = [v isKindOfClass:NSString.class] ? v : @"";
    if (_instance.currentEditor == nil && ![_instance.stringValue isEqualToString:text]) {
      _instance.stringValue = text;
    }
    _instance.enabled = model && services && ![model isBrowserSettingManaged:XNBrowserSettingServicesInstance];
  }
  if (_crash) {
    [_crash selectItemWithTag:[[model browserSettingValue:XNBrowserSettingCrashReporting] integerValue]];
    _crash.enabled = model && ![model isBrowserSettingManaged:XNBrowserSettingCrashReporting];
  }
}

- (void)toggleChanged:(NSSwitch*)sender {
  [self.model setBrowserSetting:sender.identifier value:@(sender.state == NSControlStateValueOn)];
  [self refreshValues];
}

- (void)instanceChanged:(NSTextField*)sender {
  NSString* text = [sender.stringValue
      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  [self.model setBrowserSetting:XNBrowserSettingServicesInstance value:text];
  [self refreshValues];
}

- (void)crashChanged:(NSPopUpButton*)sender {
  [self.model setBrowserSetting:XNBrowserSettingCrashReporting value:@(sender.selectedItem.tag)];
  [self refreshValues];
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
  if (NSURL* url = [self.model dataFolderURL]) {
    return url;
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
  if (model) {
    _chromium = XNCreateSecondaryButton(@"Chromium Settings…", self, @selector(openChromiumSettings:));
    _privacy = XNCreateSecondaryButton(@"Chromium Privacy Settings…", self, @selector(openChromiumPrivacy:));
    [views addObject:SettingRow(@[ _chromium, _privacy ], 10)];
  }
  [views addObject:Note(@"The full browser settings: search engines, passwords, extensions, "
                        @"privacy and security.")];

  [views addObject:SectionHeading(@"Developer")];
  if (model) {
    _devTools = XNCreateSecondaryButton(@"Developer Tools", self, @selector(openDeveloperTools:));
    _devTools.enabled = [model isBrowserCommandEnabled:XNBrowserCommandDeveloperTools];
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
  [views addObject:SettingRow(@[ _reset, _dataFolder ], 10)];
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
  alert.informativeText = @"Sidebar, peek, colour scheme and this Space's archive time go back to their defaults. "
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
  XNShellState.defaultSidebarVisible = YES;
  XNShellState.defaultPeekEnabled = YES;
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
