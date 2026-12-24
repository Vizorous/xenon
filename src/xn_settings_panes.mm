// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"

#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"

using namespace xnsettings;

namespace {

// More Spaces than this scroll inside their own list instead of growing the
// window.
constexpr NSInteger kMaxInlineSpaces = 6;

}  // namespace

#pragma mark - General

@implementation XNGeneralPane {
  // Bumped when the view is rebuilt: a late default-browser answer for an old
  // view is dropped.
  NSUInteger _viewGeneration;
}

- (instancetype)init {
  return [super initWithIdentifier:@"general" title:@"General" symbolName:@"gearshape"];
}

- (void)showDefaultBrowserState:(XNDefaultBrowserState)state {
  _makeDefaultButton.enabled = state != XNDefaultBrowserStateDefault;
  switch (state) {
    case XNDefaultBrowserStateDefault:
      _defaultBrowserLabel.stringValue = @"Xenon is your default browser";
      break;
    case XNDefaultBrowserStateNotDefault:
      _defaultBrowserLabel.stringValue = @"Xenon is not your default browser";
      break;
    case XNDefaultBrowserStateUnknown:
      _defaultBrowserLabel.stringValue = @"Checking the default browser…";
      break;
  }
  _defaultBrowserLabel.accessibilityLabel = _defaultBrowserLabel.stringValue;
}

- (void (^)(XNDefaultBrowserState))defaultBrowserReply {
  NSUInteger generation = _viewGeneration;
  __weak XNGeneralPane* weakSelf = self;
  return ^(XNDefaultBrowserState state) {
    XNGeneralPane* s = weakSelf;
    if (s && s->_viewGeneration == generation) {
      [s showDefaultBrowserState:state];
    }
  };
}

- (void)makeDefaultClicked:(id)sender {
  ++_viewGeneration;
  [self.model makeDefaultBrowser:self.defaultBrowserReply];
}

- (NSView*)buildView {
  NSMutableArray* cards = [NSMutableArray array];
  _defaultBrowserLabel = nil;
  _makeDefaultButton = nil;
  ++_viewGeneration;
  if (self.model) {
    _defaultBrowserLabel = Body(@"");
    _makeDefaultButton = XNCreateSecondaryButton(@"Make Default", self, @selector(makeDefaultClicked:));
    _makeDefaultButton.accessibilityLabel = @"Make Xenon the default browser";
    _makeDefaultButton.accessibilityHelp = @"Asks macOS to open web links in Xenon";
    NSView* row = GroupCard(@[ SettingRow(@[ _defaultBrowserLabel, XNFlexibleSpacer(), _makeDefaultButton ], 12) ]);
    [cards addObject:row];
    [self showDefaultBrowserState:XNDefaultBrowserStateUnknown];
    [self.model checkDefaultBrowser:self.defaultBrowserReply];
  }
  _sidebarSwitch = XNCreateToggle(XNShellState.defaultSidebarVisible, self, @selector(sidebarChanged:));
  _sidebarSwitch.accessibilityLabel = @"Show the sidebar";
  NSView* sidebarRow = FormRow(@"Show the sidebar", _sidebarSwitch);
  _peekSwitch = XNCreateToggle(XNShellState.defaultPeekEnabled, self, @selector(peekChanged:));
  _peekSwitch.accessibilityLabel = @"Peek at the sidebar on hover";
  NSView* peekRow = FormRow(@"Peek at the hidden sidebar when the pointer hits the left edge", _peekSwitch);
  _widthSlider = [NSSlider sliderWithValue:XNShellState.sidebarWidth
                                  minValue:XNShellState.minSidebarWidth
                                  maxValue:XNShellState.maxSidebarWidth
                                    target:self
                                    action:@selector(widthChanged:)];
  _widthSlider.translatesAutoresizingMaskIntoConstraints = NO;
  _widthSlider.accessibilityLabel = @"Sidebar width";
  [_widthSlider.widthAnchor constraintEqualToConstant:180].active = YES;
  _widthLabel = Body(@"");
  _widthLabel.alignment = NSTextAlignmentRight;
  [_widthLabel.widthAnchor constraintEqualToConstant:52].active = YES;
  [self showSidebarWidth];
  // Dragging the sidebar's edge moves the slider.
  [NSNotificationCenter.defaultCenter removeObserver:self
                                                name:XNShellStateDidChangeNotification
                                              object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(showSidebarWidth)
                                             name:XNShellStateDidChangeNotification
                                           object:nil];
  NSView* widthRow =
      SettingRow(@[ Body(@"Sidebar width"), XNFlexibleSpacer(), _widthSlider, _widthLabel ], 12);
  _invertMouseSwitch =
      XNCreateToggle(XNShellState.invertMouseSpaceSwitch, self, @selector(invertMouseChanged:));
  _invertMouseSwitch.accessibilityLabel = @"Invert mouse Space switching";
  NSView* invertRow =
      FormRow(@"Invert Space switching with a mouse (tilt wheel or Shift+scroll)", _invertMouseSwitch);
  [cards addObject:GroupCard(@[ sidebarRow, widthRow, peekRow, invertRow ])];
  _closeWarningSwitch =
      XNCreateToggle(XNShellState.warnsBeforeClosingWindow, self, @selector(closeWarningChanged:));
  _closeWarningSwitch.accessibilityLabel = @"Ask before closing a window";
  [cards addObject:GroupCard(@[ FormRow(@"Ask before closing a window with open tabs", _closeWarningSwitch) ])];
  NSButton* tourButton = XNCreateSecondaryButton(@"Show tour again", self, @selector(showTourAgain:));
  tourButton.accessibilityLabel = @"Show tour again";
  NSTextField* tourLabel = Body(@"Take the tour of Xenon again");
  [cards addObject:GroupCard(@[ SettingRow(@[ tourLabel, XNFlexibleSpacer(), tourButton ], 12) ])];
  NSView* note = Note(@"These settings apply to every profile and Space. Archive time, search "
                      @"engine and download folder are set per profile, in Profiles.");
  return WrapPane([cards arrayByAddingObject:note], cards);
}

// Every open window follows, and new windows start that way.
- (void)sidebarChanged:(NSSwitch*)sender {
  XNShellState.defaultSidebarVisible = sender.state == NSControlStateValueOn;
}

// Every window follows the knob; the file is written once, when the run loop
// is back in its default mode (after the slider's tracking loop).
- (void)widthChanged:(NSSlider*)sender {
  const NSEventType type = NSApp.currentEvent.type;
  const BOOL mouse = type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseDragged ||
                     type == NSEventTypeLeftMouseUp;
  // Arrow keys and VoiceOver step out of the snap; only the mouse snaps.
  [XNShellState previewSidebarWidth:mouse ? [XNShellState snappedSidebarWidth:sender.doubleValue]
                                          : std::lround(sender.doubleValue)];
  [self showSidebarWidth];
  [NSObject cancelPreviousPerformRequestsWithTarget:XNShellState.class
                                           selector:@selector(saveSidebarWidth)
                                             object:nil];
  [XNShellState.class performSelector:@selector(saveSidebarWidth) withObject:nil afterDelay:0];
}

- (void)showSidebarWidth {
  const NSInteger width = XNShellState.sidebarWidth;
  if (_widthSlider.doubleValue != width) {
    _widthSlider.doubleValue = width;
  }
  _widthLabel.stringValue = [NSString stringWithFormat:@"%ld pt", (long)width];
}

- (void)peekChanged:(NSSwitch*)sender {
  XNShellState.defaultPeekEnabled = sender.state == NSControlStateValueOn;
}

- (void)closeWarningChanged:(NSSwitch*)sender {
  XNShellState.warnsBeforeClosingWindow = sender.state == NSControlStateValueOn;
}

- (void)invertMouseChanged:(NSSwitch*)sender {
  XNShellState.invertMouseSpaceSwitch = sender.state == NSControlStateValueOn;
}

// The browser window's tour (its responder chain); the sender's tag 0 starts
// the track from the welcome.
- (void)showTourAgain:(id)sender {
  [XNTourController startTrackInFrontWindow:XNTourTrackNone];
}

@end

#pragma mark - Appearance

@implementation XNSpaceSettingsRow
@end

@implementation XNAppearancePane

- (instancetype)init {
  return [super initWithIdentifier:@"appearance" title:@"Appearance" symbolName:@"circle.lefthalf.filled"];
}

- (void)willShow {
  if (![self refreshSpaces]) [self invalidate];
}

- (BOOL)refreshSpaces {
  NSArray<XNSpace*>* spaces = self.model.spaceList.spaces;
  if (_spaceRows.count != spaces.count) return NO;
  for (NSUInteger i = 0; i < spaces.count; ++i) {
    XNSpace* space = spaces[i];
    XNSpaceSettingsRow* row = _spaceRows[i];
    if (row.name.tag != space.identifier) return NO;
    XNSetIconLabel(row.icon, space.emoji);
    if (!row.name.currentEditor && ![row.name.stringValue isEqualToString:space.name]) {
      row.name.stringValue = space.name ?: @"";
    }
    row.name.accessibilityLabel = [NSString stringWithFormat:@"Name of space %@", space.name];
    row.style.accessibilityLabel = [NSString stringWithFormat:@"Pattern of space %@", space.name];
    row.intensity.accessibilityLabel =
        [NSString stringWithFormat:@"Pattern intensity of space %@", space.name];
    row.up.accessibilityLabel = [NSString stringWithFormat:@"Move up space %@", space.name];
    row.down.accessibilityLabel = [NSString stringWithFormat:@"Move down space %@", space.name];
    NSUInteger index = [[XNSpacePattern allPatternIDs] indexOfObject:space.patternID ?: XNPatternNone];
    NSInteger selected = index == NSNotFound ? 0 : (NSInteger)index;
    if (row.style.indexOfSelectedItem != selected) [row.style selectItemAtIndex:selected];
    row.intensity.enabled = ![space.patternID isEqualToString:XNPatternNone];
    if (row.intensity.doubleValue != space.patternOpacity) row.intensity.doubleValue = space.patternOpacity;
  }
  return YES;
}

- (NSView*)buildView {
  id<XNBrowserModelProtocol> model = self.model;
  _schemePopup = XNCreateCombobox(@[ @"Match System", @"Light", @"Dark" ], XNCurrentAppearanceChoice());
  _schemePopup.target = self;
  _schemePopup.action = @selector(schemeChanged:);
  _schemePopup.accessibilityLabel = @"Appearance";
  NSView* schemeRow = FormRow(@"Appearance", _schemePopup);
  NSTextField* look = Note(@"Each space has its own background, pattern, glass level and blur. "
                           @"Use Customize Space in the sidebar to change them.");

  NSView* schemeCard = GroupCard(@[ schemeRow ]);
  NSTextField* spacesTitle = XNLabel(@"Spaces", [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
                                     XNTheme.primaryText);
  NSMutableArray* controls = [NSMutableArray array];
  NSArray<NSString*>* styleIDs = [XNSpacePattern allPatternIDs];
  NSMutableArray<NSString*>* styleNames = [NSMutableArray array];
  for (NSString* sid in styleIDs) {
    [styleNames addObject:[XNSpacePattern displayNameForPattern:sid]];
  }
  NSMutableArray<NSView*>* rows = [NSMutableArray array];
  for (XNSpace* space in model.spaceList.spaces) {
    XNSpaceSettingsRow* row = [[XNSpaceSettingsRow alloc] init];
    [controls addObject:row];
    row.icon = XNLabel(@"", [XNTheme fontOfSize:18 weight:NSFontWeightRegular], XNTheme.primaryText);
    row.name = [[NSTextField alloc] init];
    row.name.translatesAutoresizingMaskIntoConstraints = NO;
    row.name.bezelStyle = NSTextFieldRoundedBezel;
    [row.name.widthAnchor constraintGreaterThanOrEqualToConstant:140].active = YES;
    row.style = XNCreateCombobox(styleNames, 0);
    row.intensity = XNCreateSlider(space.patternOpacity);
    [row.intensity.widthAnchor constraintEqualToConstant:80].active = YES;
    for (NSControl* control in @[ row.name, row.style, row.intensity ]) {
      control.tag = space.identifier;
      control.target = self;
    }
    row.name.action = @selector(spaceNameChanged:);
    row.style.action = @selector(spaceStyleChanged:);
    row.intensity.action = @selector(spaceIntensityChanged:);
    auto moveButton = [&](NSString* symbol, NSString* verb, NSInteger delta) {
      NSButton* b = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol
                                                         accessibilityDescription:verb]
                                       target:self
                                       action:@selector(moveSpace:)];
      b.tag = space.identifier;
      b.enabled = [model canMoveSpace:space by:delta];
      b.bezelStyle = NSBezelStyleInline;
      b.toolTip = verb;
      return b;
    };
    row.up = moveButton(@"chevron.up", @"Move up", -1);
    row.down = moveButton(@"chevron.down", @"Move down", 1);
    [rows addObject:SettingRow(@[ row.icon, row.name, row.style, row.intensity, row.up, row.down ], 10)];
  }
  _spaceRows = controls;
  [self refreshSpaces];
  if (rows.count > (NSUInteger)kMaxInlineSpaces) {
    NSStackView* list = XNVStack(rows, 8);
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
    rows = [NSMutableArray arrayWithObject:scroll];
  }
  NSView* spacesCard = GroupCard(rows);
  _addSpaceButton = XNCreateSecondaryButton(@"Add Space", self, @selector(addSpace:));
  NSTextField* note = Note(@"Rename a space or move it up or down here. Change its emoji, background and glass with "
                           @"Customize Space, and delete it from the sidebar's space menu.");
  return WrapPane(@[ schemeCard, look, spacesTitle, spacesCard, _addSpaceButton, note ],
                  @[ schemeCard, spacesCard ]);
}

- (void)schemeChanged:(NSPopUpButton*)sender {
  XNApplyAppearance((XNAppearanceChoice)sender.indexOfSelectedItem);
}

- (void)spaceNameChanged:(NSTextField*)sender {
  if (XNSpace* space = [self spaceForTag:sender.tag]) {
    [self.model renameSpace:space to:sender.stringValue];
  }
}

- (void)addSpace:(id)sender {
  [self.model addSpaceNamed:@"New Space"];
}

// An editor can commit after the list has changed. Resolve the original
// Space at action time, and ignore controls for a Space that disappeared.
- (nullable XNSpace*)spaceForTag:(NSInteger)tag {
  for (XNSpace* space in self.model.spaceList.spaces) {
    if (space.identifier == tag) return space;
  }
  return nil;
}

- (void)moveSpace:(NSButton*)sender {
  XNSpace* space = [self spaceForTag:sender.tag];
  NSInteger delta = 0;
  for (XNSpaceSettingsRow* row in _spaceRows) {
    if (sender == row.up) delta = -1;
    if (sender == row.down) delta = 1;
  }
  if (!delta) return;
  if (space && [self.model canMoveSpace:space by:delta]) {
    NSInteger index = [self.model.spaceList.spaces indexOfObjectIdenticalTo:space];
    if (index != NSNotFound) [self.model moveSpace:space toIndex:index + delta];
  }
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

- (void)spaceStyleChanged:(NSPopUpButton*)sender {
  XNSpace* space = [self spaceForTag:sender.tag];
  if (!space) return;
  uint32_t seed = space.backgroundSeed;
  CGFloat opacity = space.patternOpacity;
  NSString* pattern = XNSelectPattern(sender.indexOfSelectedItem, space.patternID, &seed, &opacity);
  if (!pattern) return;
  [self setSpace:space pattern:pattern opacity:opacity seed:seed];
  [self refreshSpaces];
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

@implementation XNLinksPane

- (instancetype)init {
  // No fixed height: the pane's height is the Auto Layout fitting height (the
  // rules table inside its card has its own fixed, scrolling height).
  return [super initWithIdentifier:@"links" title:@"Links" symbolName:@"signpost.right.and.left"];
}

- (NSView*)buildView {
  _pathfinderView = [[XNPathfinderSettingsView alloc] initWithStore:self.store ?: XNPathfinderStore.shared
                                                         model:self.model];
  return _pathfinderView;
}

- (void)willShow {
  [_pathfinderView reloadProfiles];
}

- (void)invalidate {
  [super invalidate];
  _pathfinderView = nil;
}

@end


#pragma mark - Privacy

@implementation XNPrivacyPane {
  NSMutableDictionary<XNBrowserSettingKey, NSSwitch*>* _switches;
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

static NSTextField* SectionHeading(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

- (NSView*)buildView {
  _switches = [NSMutableDictionary dictionary];
  auto toggle = [&](XNBrowserSettingKey key, NSString* title, BOOL needsServices = NO) {
    NSSwitch* sw = XNCreateToggle(NO, self, @selector(toggleChanged:));
    sw.identifier = key;
    sw.tag = needsServices;
    sw.accessibilityLabel = title;
    _switches[key] = sw;
    return FormRow(title, sw);
  };
  _servicesInstanceField = [NSTextField textFieldWithString:@""];
  _servicesInstanceField.translatesAutoresizingMaskIntoConstraints = NO;
  _servicesInstanceField.placeholderString = @"Helium (default)";
  _servicesInstanceField.target = self;
  _servicesInstanceField.action = @selector(instanceChanged:);
  _servicesInstanceField.accessibilityLabel = @"Services instance";
  _servicesInstanceField.accessibilityHelp = @"The address of a self-hosted Helium services instance; empty uses Helium's own";
  [_servicesInstanceField.widthAnchor constraintEqualToConstant:260].active = YES;
  _crashReportingPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  _crashReportingPopup.translatesAutoresizingMaskIntoConstraints = NO;
  [_crashReportingPopup addItemsWithTitles:@[ @"Don't send", @"Ask before sending", @"Send automatically" ]];
  _crashReportingPopup.itemArray[0].tag = XNCrashReportingModeOff;
  _crashReportingPopup.itemArray[1].tag = XNCrashReportingModeAsk;
  _crashReportingPopup.itemArray[2].tag = XNCrashReportingModeAutomatic;
  _crashReportingPopup.target = self;
  _crashReportingPopup.action = @selector(crashChanged:);
  _crashReportingPopup.accessibilityLabel = @"Crash reports";
  NSView* services = GroupCard(@[
    toggle(XNBrowserSettingHeliumServices, @"Use Helium services"),
    toggle(XNBrowserSettingExtensionProxy, @"Install and update extensions through Helium", YES),
    toggle(XNBrowserSettingBangs, @"Bangs in the address bar (!w, !gh, …)", YES),
    toggle(XNBrowserSettingFilterLists, @"Keep ad-blocking filter lists up to date", YES),
    FormRow(@"Services instance", _servicesInstanceField),
  ]);
  NSView* privacy = GroupCard(@[
    toggle(XNBrowserSettingGlobalPrivacyControl, @"Ask websites not to sell or share my data (GPC)"),
    toggle(XNBrowserSettingFingerprintNoise, @"Add noise to fingerprinting APIs"),
  ]);
  NSView* address = GroupCard(@[
    toggle(XNBrowserSettingHistorySuggestions, @"Suggest pages from history"),
    toggle(XNBrowserSettingBookmarkSuggestions, @"Suggest bookmarks"),
  ]);
  NSView* crash = GroupCard(@[ FormRow(@"When Xenon crashes", _crashReportingPopup) ]);
  [self refreshValues];
  return WrapPane(@[
    SectionHeading(@"Helium services"), services,
    Note(@"Helium's own servers proxy extension downloads, bangs and filter lists so that "
         @"Google and other parties never see your browser. Nothing is logged."),
    SectionHeading(@"Privacy"), privacy,
    SectionHeading(@"Address bar"), address,
    SectionHeading(@"Crash reports"), crash,
    Note(@"These settings apply to every profile and Space."),
  ], @[ services, privacy, address, crash ]);
}

- (void)refreshValues {
  id<XNBrowserModelProtocol> model = self.model;
  BOOL services = [[model browserSettingValue:XNBrowserSettingHeliumServices] boolValue];
  for (XNBrowserSettingKey key in _switches) {
    NSSwitch* sw = _switches[key];
    id value = [model browserSettingValue:key];
    sw.state = [value boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL needsServices = sw.tag;
    sw.enabled = model && value && ![model isBrowserSettingManaged:key] && (!needsServices || services);
  }
  if (_servicesInstanceField) {
    id v = [model browserSettingValue:XNBrowserSettingServicesInstance];
    NSString* text = [v isKindOfClass:NSString.class] ? v : @"";
    if (_servicesInstanceField.currentEditor == nil && ![_servicesInstanceField.stringValue isEqualToString:text]) {
      _servicesInstanceField.stringValue = text;
    }
    _servicesInstanceField.enabled = model && services && ![model isBrowserSettingManaged:XNBrowserSettingServicesInstance];
  }
  if (_crashReportingPopup) {
    [_crashReportingPopup selectItemWithTag:[[model browserSettingValue:XNBrowserSettingCrashReporting] integerValue]];
    _crashReportingPopup.enabled = model && ![model isBrowserSettingManaged:XNBrowserSettingCrashReporting];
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

@implementation XNAdvancedPane

@synthesize openFolderHandler = _openFolderHandler;

- (instancetype)init {
  return [super initWithIdentifier:@"advanced" title:@"Advanced" symbolName:@"gearshape.2"];
}

- (NSURL*)dataFolderURL {
  if (NSURL* url = [self.model dataFolderURL]) {
    return url;
  }
  NSString* bundle = NSBundle.mainBundle.bundleIdentifier;
  NSURL* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask].firstObject;
  return bundle.length ? [support URLByAppendingPathComponent:bundle isDirectory:YES] : nil;
}

- (NSView*)buildView {
  id<XNBrowserModelProtocol> model = self.model;
  NSMutableArray* views = [NSMutableArray array];
  _chromiumSettingsButton = nil;
  _chromiumPrivacyButton = nil;
  _developerToolsButton = nil;

  [views addObject:SectionHeading(@"Chromium")];
  if (model) {
    _chromiumSettingsButton = XNCreateSecondaryButton(@"Chromium Settings…", self, @selector(openChromiumSettings:));
    _chromiumPrivacyButton = XNCreateSecondaryButton(@"Chromium Privacy Settings…", self, @selector(openChromiumPrivacy:));
    [views addObject:GroupCard(@[ SettingRow(@[ _chromiumSettingsButton, _chromiumPrivacyButton, XNFlexibleSpacer() ], 10) ])];
  }
  [views addObject:Note(@"The full browser settings: search engines, passwords, extensions, "
                        @"privacy and security.")];

  [views addObject:SectionHeading(@"Developer")];
  if (model) {
    _developerToolsButton = XNCreateSecondaryButton(@"Developer Tools", self, @selector(openDeveloperTools:));
    _developerToolsButton.enabled = [model isBrowserCommandEnabled:XNBrowserCommandDeveloperTools];
  }
  NSButton* clear = XNCreateSecondaryButton(@"Clear Pathfinder Access Cache", self,
                                            @selector(clearAccessCache:));
  clear.toolTip = @"Forgets which profiles could open which links (Links > access check).";
  NSMutableArray<NSView*>* devRows = [NSMutableArray array];
  if (_developerToolsButton) {
    [devRows addObject:SettingRow(@[ _developerToolsButton, XNFlexibleSpacer() ], 10)];
  }
  [devRows addObject:SettingRow(@[ clear, XNFlexibleSpacer() ], 10)];
  [views addObject:GroupCard(devRows)];

  [views addObject:SectionHeading(@"Xenon data")];
  _resetButton = XNCreateSecondaryButton(@"Reset Xenon state…", self, @selector(resetClicked:));
  _openDataFolderButton = XNCreateSecondaryButton(@"Open data folder", self, @selector(openDataFolder:));
  NSURL* folder = self.dataFolderURL;
  _openDataFolderButton.enabled = folder != nil && ([folder checkResourceIsReachableAndReturnError:nil] ||
                                          self.openFolderHandler != nil);
  [views addObject:GroupCard(@[ SettingRow(@[ _resetButton, _openDataFolderButton, XNFlexibleSpacer() ], 10) ])];
  [views addObject:Note(@"Reset puts Xenon's settings back to their defaults (sidebar, peek, archive "
                        @"time, colour scheme). Spaces, tabs, favorites, profiles and link rules are "
                        @"kept.")];
  NSMutableArray* cards = [NSMutableArray array];
  for (NSView* v in views) {
    if ([v isKindOfClass:XNGlassView.class]) {
      [cards addObject:v];
    }
  }
  return WrapPane(views, cards);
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
  XNShellState.warnsBeforeClosingWindow = YES;
  XNShellState.sidebarWidth = static_cast<NSInteger>(kXNSidebarWidth);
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
