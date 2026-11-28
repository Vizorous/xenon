// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"

#import <objc/runtime.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {

NSString* const kAppearanceDefaultsKey = @"XNAppearanceChoice";

NSMenuItem* Item(NSString* title, SEL action, NSString* key,
                 NSEventModifierFlags modifiers = NSEventModifierFlagCommand) {
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title
                                                action:action
                                         keyEquivalent:key];
  item.keyEquivalentModifierMask = modifiers;
  return item;
}

NSMenu* AppearanceMenu(void) {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Appearance"];
  NSArray* titles = @[ @"Match System", @"Light", @"Dark" ];
  for (NSUInteger i = 0; i < titles.count; ++i) {
    NSMenuItem* item = Item(titles[i], @selector(chooseAppearance:), @"");
    item.tag = i;
    [menu addItem:item];
  }
  return menu;
}

NSMenuItem* Submenu(NSString* title, NSMenu* menu) {
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title
                                                action:nil
                                         keyEquivalent:@""];
  menu.title = title;
  item.submenu = menu;
  return item;
}

// The user's shortcut for the commands of |item| (a lone item: applied
// through a throwaway menu).
NSMenuItem* WithShortcut(NSMenuItem* item) {
  NSMenu* temp = [[NSMenu alloc] initWithTitle:@""];
  [temp addItem:item];
  XNShortcutApplyToMenu(temp);
  [temp removeItem:item];
  return item;
}

}  // namespace

// Delegate of every "Recently Archived" submenu. The menus are built
// statically, so the items are produced on open by asking the responder chain
// for whoever owns the model (the browser window controller).
@interface XNArchivedMenuDelegate : NSObject <NSMenuDelegate>
@end

@implementation XNArchivedMenuDelegate
- (void)menuNeedsUpdate:(NSMenu*)menu {
  id target = [NSApp targetForAction:@selector(populateArchivedTabsMenu:)];
  if (target) {
    [target populateArchivedTabsMenu:menu];
    return;
  }
  [menu removeAllItems];
  NSMenuItem* none = [[NSMenuItem alloc] initWithTitle:@"No Archived Tabs"
                                                action:nil
                                         keyEquivalent:@""];
  none.enabled = NO;
  [menu addItem:none];
}
@end

namespace {

NSMenuItem* RecentlyArchivedItem(void) {
  static XNArchivedMenuDelegate* delegate = [[XNArchivedMenuDelegate alloc] init];
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Recently Archived"];
  menu.delegate = delegate;
  // Placeholder so the item is a real submenu before the first update.
  [menu addItemWithTitle:@"No Archived Tabs" action:nil keyEquivalent:@""];
  return Submenu(@"Recently Archived", menu);
}

NSString* ArrowKey(unichar key) {
  return [NSString stringWithFormat:@"%C", key];
}

const NSEventModifierFlags kSpaceModifiers =
    NSEventModifierFlagCommand | NSEventModifierFlagControl;

NSMenu* SpacesMenu(void) {
  NSMenu* space = [[NSMenu alloc] initWithTitle:@"Spaces"];
  // ⌘⇧N is Chromium's incognito window and ⌘⌥N a split tab: ⌃⌘N.
  [space addItem:Item(@"New Space…", @selector(newSpace:), @"n",
                      kSpaceModifiers)];
  [space addItem:Item(@"Rename Space…", @selector(renameSpace:), @"")];
  [space addItem:Item(@"Delete Space…", @selector(deleteSpace:), @"")];
  [space addItem:NSMenuItem.separatorItem];
  // ⌘⌥← / ⌘⌥→ are Chromium's previous / next tab.
  [space addItem:Item(@"Next Space", @selector(selectNextSpace:),
                      ArrowKey(NSRightArrowFunctionKey), kSpaceModifiers)];
  [space addItem:Item(@"Previous Space", @selector(selectPreviousSpace:),
                      ArrowKey(NSLeftArrowFunctionKey), kSpaceModifiers)];
  [space addItem:NSMenuItem.separatorItem];
  for (int i = 1; i <= 9; ++i) {
    NSMenuItem* item =
        Item([NSString stringWithFormat:@"Select Space %d", i],
             @selector(selectSpaceByNumber:),
             [NSString stringWithFormat:@"%d", i], NSEventModifierFlagControl);
    item.tag = i;
    [space addItem:item];
  }
  return space;
}

}  // namespace

NSMenuItem* XNCreateSpacesMenuItem(void) {
  NSMenu* menu = SpacesMenu();
  XNShortcutApplyToMenu(menu);
  return Submenu(@"Spaces", menu);
}

NSMenuItem* XNCreateToggleSidebarMenuItem(void) {
  return WithShortcut(Item(@"Toggle Sidebar", @selector(toggleSidebar:), @"s",
                           kSpaceModifiers));
}

NSMenuItem* XNCreateRecentlyArchivedMenuItem(void) {
  return RecentlyArchivedItem();
}

NSMenuItem* XNCreateArchiveTabMenuItem(void) {
  return WithShortcut(Item(@"Archive Tab", @selector(archiveTab:), @""));
}

NSMenu* XNCreateAppMenu(void) {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Xenon"];
  [menu addItem:Item(@"New Tab", @selector(newTab:), @"t")];
  [menu addItem:Item(@"New Window", @selector(newWindow:), @"n")];
  [menu addItem:Item(@"New Space", @selector(newSpace:), @"n",
                     kSpaceModifiers)];
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItem:Item(@"Bookmark This Tab…", @selector(bookmarkPage:), @"d")];
  [menu addItem:Item(@"Save Password…", @selector(showSavePasswordBubble:),
                     @"")];
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItem:XNCreateToggleSidebarMenuItem()];
  [menu addItem:RecentlyArchivedItem()];
  [menu addItem:Submenu(@"Appearance", AppearanceMenu())];
  [menu addItem:Item(@"Native Controls Gallery",
                     @selector(showControlsGallery:), @"")];
  XNShortcutApplyToMenu(menu);
  return menu;
}

NSMenu* XNCreateMainMenu(NSString* appName) {
  NSMenu* bar = [[NSMenu alloc] initWithTitle:@"Main"];

  NSMenu* app = [[NSMenu alloc] init];
  [app addItemWithTitle:[@"About " stringByAppendingString:appName]
                 action:@selector(orderFrontStandardAboutPanel:)
          keyEquivalent:@""];
  [app addItem:NSMenuItem.separatorItem];
  [app addItem:Item(@"Settings…", @selector(showSettings:), @",")];
  [app addItem:NSMenuItem.separatorItem];
  [app addItem:Item([@"Hide " stringByAppendingString:appName],
                    @selector(hide:), @"h")];
  [app addItem:Item(@"Hide Others", @selector(hideOtherApplications:), @"h",
                    NSEventModifierFlagCommand | NSEventModifierFlagOption)];
  [app addItemWithTitle:@"Show All"
                 action:@selector(unhideAllApplications:)
          keyEquivalent:@""];
  [app addItem:NSMenuItem.separatorItem];
  [app addItem:Item([@"Quit " stringByAppendingString:appName],
                    @selector(terminate:), @"q")];
  [bar addItem:Submenu(appName, app)];

  NSMenu* file = [[NSMenu alloc] init];
  [file addItem:Item(@"New Tab", @selector(newTab:), @"t")];
  [file addItem:Item(@"New Window", @selector(newWindow:), @"n")];
  [file addItem:Item(@"Open Location…", @selector(focusLocation:), @"l")];
  [file addItem:NSMenuItem.separatorItem];
  [file addItem:Item(@"Close Tab", @selector(closeTab:), @"w")];
  [file addItem:Item(@"Close Window", @selector(performClose:), @"w",
                     NSEventModifierFlagCommand | NSEventModifierFlagShift)];
  [bar addItem:Submenu(@"File", file)];

  NSMenu* edit = [[NSMenu alloc] init];
  [edit addItem:Item(@"Undo", @selector(undo:), @"z")];
  [edit addItem:Item(@"Redo", @selector(redo:), @"z",
                     NSEventModifierFlagCommand | NSEventModifierFlagShift)];
  [edit addItem:NSMenuItem.separatorItem];
  [edit addItem:Item(@"Cut", @selector(cut:), @"x")];
  [edit addItem:Item(@"Copy", @selector(copy:), @"c")];
  [edit addItem:Item(@"Paste", @selector(paste:), @"v")];
  [edit addItem:Item(@"Select All", @selector(selectAll:), @"a")];
  [bar addItem:Submenu(@"Edit", edit)];

  NSMenu* view = [[NSMenu alloc] init];
  [view addItem:XNCreateToggleSidebarMenuItem()];
  [view addItem:Submenu(@"Appearance", AppearanceMenu())];
  [view addItem:NSMenuItem.separatorItem];
  [view addItem:Item(@"Reload Page", @selector(reloadPage:), @"r")];
  [view addItem:Item(@"Native Controls Gallery",
                     @selector(showControlsGallery:), @"g",
                     NSEventModifierFlagCommand | NSEventModifierFlagOption)];
  [bar addItem:Submenu(@"View", view)];

  NSMenu* history = [[NSMenu alloc] init];
  [history addItem:Item(@"Back", @selector(goBack:), @"[")];
  [history addItem:Item(@"Forward", @selector(goForward:), @"]")];
  [history addItem:NSMenuItem.separatorItem];
  [history addItem:XNCreateRecentlyArchivedMenuItem()];
  [bar addItem:Submenu(@"History", history)];

  NSMenu* bookmarks = [[NSMenu alloc] init];
  [bookmarks addItem:Item(@"Bookmark This Tab…", @selector(bookmarkPage:),
                          @"d")];
  [bar addItem:Submenu(@"Bookmarks", bookmarks)];

  NSMenu* tab = [[NSMenu alloc] init];
  [tab addItem:Item(@"Select Next Tab", @selector(selectNextTab:), @"}")];
  [tab addItem:Item(@"Select Previous Tab", @selector(selectPreviousTab:),
                    @"{")];
  for (int i = 1; i <= 9; ++i) {
    NSMenuItem* item =
        Item([NSString stringWithFormat:@"Select Tab %d", i],
             @selector(selectTabByNumber:),
             [NSString stringWithFormat:@"%d", i]);
    item.tag = i;
    [tab addItem:item];
  }
  [tab addItem:NSMenuItem.separatorItem];
  [tab addItem:XNCreateArchiveTabMenuItem()];
  [bar addItem:Submenu(@"Tab", tab)];

  [bar addItem:XNCreateSpacesMenuItem()];

  NSMenu* window = [[NSMenu alloc] init];
  [window addItem:Item(@"Minimize", @selector(performMiniaturize:), @"m")];
  [window addItem:Item(@"Zoom", @selector(performZoom:), @"")];
  [window addItem:Item(@"Save Password…", @selector(showSavePasswordBubble:),
                       @"")];
  NSApp.windowsMenu = window;
  [bar addItem:Submenu(@"Window", window)];
  XNShortcutApplyToMenu(bar);
  return bar;
}

namespace {
void (^g_appearance_handler)(XNAppearanceChoice);
}

void XNSetAppearanceChangeHandler(void (^handler)(XNAppearanceChoice)) {
  g_appearance_handler = [handler copy];
}

void XNApplyAppearanceFromHost(XNAppearanceChoice choice) {
  [NSUserDefaults.standardUserDefaults setInteger:choice
                                           forKey:kAppearanceDefaultsKey];
  NSAppearance* appearance = nil;
  switch (choice) {
    case XNAppearanceChoiceLight:
      appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
      break;
    case XNAppearanceChoiceDark:
      appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
      break;
    case XNAppearanceChoiceSystem:
    default:
      break;
  }
  NSApp.appearance = appearance;
  // Chromium may give its windows an explicit appearance: keep them in step.
  for (NSWindow* window in NSApp.windows) {
    if (window.appearance != appearance) {
      window.appearance = appearance;
    }
  }
}

void XNApplyAppearance(XNAppearanceChoice choice) {
  XNApplyAppearanceFromHost(choice);
  if (g_appearance_handler) {
    g_appearance_handler(choice);
  }
}

XNAppearanceChoice XNCurrentAppearanceChoice(void) {
  return (XNAppearanceChoice)[NSUserDefaults.standardUserDefaults
      integerForKey:kAppearanceDefaultsKey];
}

#pragma mark - Browser app menu (toolbar "more")

const NSInteger kXNAppMenuZoomItemTag = 9100;

namespace {

const char kHandlerKey = 0;
const char kZoomLabelKey = 0;

// Fallback key equivalents (Chromium's defaults) for models that do not
// report one (the mock, tests).
struct DefaultKey {
  XNBrowserCommand command;
  NSString* key;
  NSEventModifierFlags modifiers;
};

bool DefaultKeyFor(XNBrowserCommand command, NSString** key,
                   NSEventModifierFlags* modifiers) {
  const NSEventModifierFlags cmd = NSEventModifierFlagCommand;
  const NSEventModifierFlags shift = NSEventModifierFlagShift;
  const NSEventModifierFlags opt = NSEventModifierFlagOption;
  switch (command) {
    case XNBrowserCommandNewTab: *key = @"t"; *modifiers = cmd; return true;
    case XNBrowserCommandNewWindow: *key = @"n"; *modifiers = cmd; return true;
    case XNBrowserCommandNewIncognitoWindow:
      *key = @"n"; *modifiers = cmd | shift; return true;
    case XNBrowserCommandShowHistory: *key = @"y"; *modifiers = cmd; return true;
    case XNBrowserCommandShowDownloads:
      *key = @"j"; *modifiers = cmd | shift; return true;
    case XNBrowserCommandShowBookmarks:
      *key = @"b"; *modifiers = cmd | opt; return true;
    case XNBrowserCommandPrint: *key = @"p"; *modifiers = cmd; return true;
    case XNBrowserCommandFind: *key = @"f"; *modifiers = cmd; return true;
    case XNBrowserCommandSavePage: *key = @"s"; *modifiers = cmd; return true;
    case XNBrowserCommandDeveloperTools:
      *key = @"i"; *modifiers = cmd | opt; return true;
    case XNBrowserCommandClearBrowsingData:
      *key = @"\b"; *modifiers = cmd | shift; return true;
    case XNBrowserCommandSettings: *key = @","; *modifiers = cmd; return true;
    case XNBrowserCommandQuit: *key = @"q"; *modifiers = cmd; return true;
    default: return false;
  }
}

}  // namespace

@implementation XNAppMenuHandler {
  __weak id<XNBrowserModelProtocol> _model;
  __weak NSTextField* _zoomLabel;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  if ((self = [super init])) {
    _model = model;
  }
  return self;
}

- (void)setZoomLabel:(NSTextField*)label {
  _zoomLabel = label;
}

- (void)performBrowserCommand:(NSMenuItem*)sender {
  id<XNBrowserModelProtocol> model = _model;
  if ([model respondsToSelector:@selector(executeBrowserCommand:)]) {
    [model executeBrowserCommand:(XNBrowserCommand)sender.tag];
  }
}

- (void)run:(XNBrowserCommand)command {
  id<XNBrowserModelProtocol> model = _model;
  if ([model respondsToSelector:@selector(executeBrowserCommand:)]) {
    [model executeBrowserCommand:command];
  }
  // The new zoom shows once Chromium applied it.
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(refreshZoom)
                                             object:nil];
  // The menu tracks in the event-tracking mode: run there too.
  [self performSelector:@selector(refreshZoom)
             withObject:nil
             afterDelay:0.05
                inModes:@[ NSRunLoopCommonModes ]];
}

- (void)refreshZoom {
  id<XNBrowserModelProtocol> model = _model;
  if ([model respondsToSelector:@selector(activeZoomPercent)]) {
    _zoomLabel.stringValue =
        [NSString stringWithFormat:@"%ld%%", (long)model.activeZoomPercent];
  }
}

- (void)zoomOutClicked:(id)sender { [self run:XNBrowserCommandZoomOut]; }
- (void)zoomResetClicked:(id)sender { [self run:XNBrowserCommandZoomReset]; }
- (void)zoomInClicked:(id)sender { [self run:XNBrowserCommandZoomIn]; }
- (void)fullscreenClicked:(id)sender {
  id<XNBrowserModelProtocol> model = _model;
  if ([model respondsToSelector:@selector(executeBrowserCommand:)]) {
    [model executeBrowserCommand:XNBrowserCommandToggleFullscreen];
  }
}

- (BOOL)validateMenuItem:(NSMenuItem*)item {
  id<XNBrowserModelProtocol> model = _model;
  if (![model respondsToSelector:@selector(isBrowserCommandEnabled:)]) {
    return YES;
  }
  return [model isBrowserCommandEnabled:(XNBrowserCommand)item.tag];
}

@end

namespace {

NSMenuItem* BrowserItem(XNAppMenuHandler* handler,
                        id<XNBrowserModelProtocol> model, NSString* title,
                        XNBrowserCommand command) {
  NSMenuItem* item = [[NSMenuItem alloc]
      initWithTitle:title
             action:@selector(performBrowserCommand:)
      keyEquivalent:@""];
  item.target = handler;
  item.tag = command;
  NSString* key = nil;
  NSEventModifierFlags modifiers = 0;
  if ([model respondsToSelector:@selector(keyEquivalentForBrowserCommand:
                                                              modifiers:)]) {
    key = [model keyEquivalentForBrowserCommand:command modifiers:&modifiers];
  }
  if (!key.length) {
    DefaultKeyFor(command, &key, &modifiers);
  }
  // A shortcut the user rebound in Settings > Shortcuts.
  NSString* shortcutID = command == XNBrowserCommandNewTab        ? @"tab.new"
                         : command == XNBrowserCommandNewWindow   ? @"window.new"
                         : command == XNBrowserCommandSettings    ? @"window.settings"
                                                                  : nil;
  if (shortcutID && [XNShortcutStore.shared isCustomized:shortcutID]) {
    XNKeyCombo* combo = [XNShortcutStore.shared comboForCommand:shortcutID];
    key = combo ? combo.menuKeyEquivalent : @"";
    modifiers = combo ? combo.menuModifierMask : 0;
  }
  if (key.length) {
    item.keyEquivalent = key;
    item.keyEquivalentModifierMask = modifiers;
  }
  return item;
}

// "Zoom   -  100%  +  [fullscreen]": buttons keep the menu open.
NSMenuItem* ZoomItem(XNAppMenuHandler* handler,
                     id<XNBrowserModelProtocol> model) {
  const CGFloat kRowHeight = 34;
  NSView* row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 250, kRowHeight)];
  NSTextField* title =
      XNLabel(@"Zoom", [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
              XNTheme.primaryText);
  NSInteger percent = 100;
  if ([model respondsToSelector:@selector(activeZoomPercent)]) {
    percent = model.activeZoomPercent;
  }
  NSTextField* value = XNLabel([NSString stringWithFormat:@"%ld%%", (long)percent],
                               [XNTheme fontOfSize:13 weight:NSFontWeightMedium],
                               XNTheme.primaryText);
  value.alignment = NSTextAlignmentCenter;
  XNIconButton* minus = [XNIconButton buttonWithSymbol:@"minus"
                                             pointSize:12
                                                 alpha:0.85
                                                target:handler
                                                action:@selector(zoomOutClicked:)];
  minus.toolTip = @"Zoom out";
  XNIconButton* plus = [XNIconButton buttonWithSymbol:@"plus"
                                            pointSize:12
                                                alpha:0.85
                                               target:handler
                                               action:@selector(zoomInClicked:)];
  plus.toolTip = @"Zoom in";
  XNIconButton* full =
      [XNIconButton buttonWithSymbol:@"arrow.up.left.and.arrow.down.right"
                           pointSize:12
                               alpha:0.85
                              target:handler
                              action:@selector(fullscreenClicked:)];
  full.toolTip = @"Enter full screen";
  for (XNIconButton* b in @[ minus, plus, full ]) {
    b.diameter = 28;
  }
  value.toolTip = @"Reset zoom";
  NSClickGestureRecognizer* reset = [[NSClickGestureRecognizer alloc]
      initWithTarget:handler
              action:@selector(zoomResetClicked:)];
  [value addGestureRecognizer:reset];
  [handler setZoomLabel:value];
  for (NSView* v in @[ title, minus, value, plus, full ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:v];
  }
  [NSLayoutConstraint activateConstraints:@[
    [title.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14],
    [title.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    [full.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-10],
    [full.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    [plus.trailingAnchor constraintEqualToAnchor:full.leadingAnchor constant:-8],
    [plus.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    [value.trailingAnchor constraintEqualToAnchor:plus.leadingAnchor],
    [value.widthAnchor constraintEqualToConstant:46],
    [value.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    [minus.trailingAnchor constraintEqualToAnchor:value.leadingAnchor],
    [minus.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
  ]];
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"Zoom"
                                                action:nil
                                         keyEquivalent:@""];
  item.tag = kXNAppMenuZoomItemTag;
  item.view = row;
  objc_setAssociatedObject(item, &kZoomLabelKey, value,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return item;
}

}  // namespace

NSMenu* XNCreateBrowserAppMenu(id<XNBrowserModelProtocol> model,
                               id xenonTarget) {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"More"];
  XNAppMenuHandler* handler = [[XNAppMenuHandler alloc] initWithModel:model];
  objc_setAssociatedObject(menu, &kHandlerKey, handler,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  auto add = ^(NSString* title, XNBrowserCommand command) {
    [menu addItem:BrowserItem(handler, model, title, command)];
  };
  add(@"New Tab", XNBrowserCommandNewTab);
  add(@"New Window", XNBrowserCommandNewWindow);
  add(@"New Incognito Window", XNBrowserCommandNewIncognitoWindow);
  [menu addItem:NSMenuItem.separatorItem];
  add(@"History", XNBrowserCommandShowHistory);
  add(@"Downloads", XNBrowserCommandShowDownloads);
  add(@"Bookmarks", XNBrowserCommandShowBookmarks);
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItem:ZoomItem(handler, model)];
  [menu addItem:NSMenuItem.separatorItem];
  add(@"Print…", XNBrowserCommandPrint);
  add(@"Find…", XNBrowserCommandFind);
  add(@"Save Page As…", XNBrowserCommandSavePage);
  NSMenu* tools = [[NSMenu alloc] initWithTitle:@"More Tools"];
  auto addTool = ^(NSString* title, XNBrowserCommand command) {
    [tools addItem:BrowserItem(handler, model, title, command)];
  };
  addTool(@"Extensions", XNBrowserCommandShowExtensions);
  addTool(@"Task Manager", XNBrowserCommandTaskManager);
  addTool(@"Developer Tools", XNBrowserCommandDeveloperTools);
  addTool(@"Clear Browsing Data…", XNBrowserCommandClearBrowsingData);
  [menu addItem:Submenu(@"More Tools", tools)];
  [menu addItem:NSMenuItem.separatorItem];
  // Xenon's own commands (the window controller).
  NSMenuItem* newSpace = Item(@"New Space…", @selector(newSpace:), @"n",
                              kSpaceModifiers);
  newSpace.target = xenonTarget;
  [menu addItem:newSpace];
  NSMenuItem* archived = XNCreateRecentlyArchivedMenuItem();
  [menu addItem:archived];
  NSMenuItem* toggle = XNCreateToggleSidebarMenuItem();
  toggle.target = xenonTarget;
  [menu addItem:toggle];
  [menu addItem:NSMenuItem.separatorItem];
  NSMenu* help = [[NSMenu alloc] initWithTitle:@"Help"];
  [help addItem:BrowserItem(handler, model, @"About", XNBrowserCommandAbout)];
  [help addItem:BrowserItem(handler, model, @"Help Center", XNBrowserCommandHelp)];
  [menu addItem:Submenu(@"Help", help)];
  [menu addItem:NSMenuItem.separatorItem];
  add(@"Quit", XNBrowserCommandQuit);
  XNShortcutApplyToMenu(menu);
  return menu;
}

XNAppMenuHandler* XNAppMenuHandlerForMenu(NSMenu* menu) {
  return objc_getAssociatedObject(menu, &kHandlerKey);
}

NSTextField* XNAppMenuZoomValueLabel(NSMenu* menu) {
  NSMenuItem* item = [menu itemWithTag:kXNAppMenuZoomItemTag];
  return objc_getAssociatedObject(item, &kZoomLabelKey);
}
