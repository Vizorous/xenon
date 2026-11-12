// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"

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
  return Submenu(@"Spaces", SpacesMenu());
}

NSMenuItem* XNCreateToggleSidebarMenuItem(void) {
  return Item(@"Toggle Sidebar", @selector(toggleSidebar:), @"s",
              kSpaceModifiers);
}

NSMenuItem* XNCreateRecentlyArchivedMenuItem(void) {
  return RecentlyArchivedItem();
}

NSMenuItem* XNCreateArchiveTabMenuItem(void) {
  return Item(@"Archive Tab", @selector(archiveTab:), @"");
}

NSMenu* XNCreateAppMenu(void) {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Xenon"];
  [menu addItem:Item(@"Settings…", @selector(showSettings:), @",")];
  [menu addItem:NSMenuItem.separatorItem];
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
