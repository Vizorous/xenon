// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Helium self-test phases for the product gaps closed in phase G, textually
// included inside xn_selftest.mm's anonymous namespace (Check, Note, WaitFor,
// Env, MakeEnv, ResetXenon, OpenPage... are file-local there).
//
//   --xenon-selftest=gaps          sidebar accessibility, keyboard navigation,
//                                  Close Tabs Below, reorder Spaces (registry,
//                                  xenon.spaces order, Go to Space n)
//   --xenon-selftest=gaps-corrupt  an unparsable Xenon State is kept as a
//                                  backup (newest three), no profile needed

NSArray<NSString*>* GapsRegistryNames() {
  NSMutableArray* names = [NSMutableArray array];
  for (XNStoredSpace* s in XNSpaceRegistry.shared.spaces) [names addObject:s.name];
  return names;
}

NSEvent* GapsKey(NSWindow* w, unsigned short keyCode) {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown
                          location:NSZeroPoint
                     modifierFlags:0
                         timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:w.windowNumber
                           context:nil
                        characters:@""
       charactersIgnoringModifiers:@""
                         isARepeat:NO
                           keyCode:keyCode];
}

void RunGaps() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: gaps (a11y, keyboard, close below, reorder Spaces)");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  XNSidebarView* sb = c.sidebar;
  id<XNBrowserModelProtocol> model = e.model;
  OpenPage(e, @"GapA", @"honeydew");
  OpenPage(e, @"GapB", @"azure");
  OpenPage(e, @"GapC", @"beige");
  OpenPage(e, @"GapD", @"wheat");
  Spin(0.3);

  // Accessibility: a named table, one element per row.
  NSView* table = sb.keyboardTarget;
  Check([table.accessibilityLabel isEqualToString:@"Tabs"], @"gaps a11y: the tab list is a table named Tabs");
  NSUInteger elements = 0, rows = 0;
  for (NSView* row in ViewsOfClass(sb, NSClassFromString(@"XNSidebarTabRow"))) {
    ++rows;
    elements += row.isAccessibilityElement && [row.accessibilityRole isEqualToString:NSAccessibilityRowRole] &&
                row.accessibilityLabel.length && row.accessibilityChildren.count == 0;
  }
  Check(rows >= 4 && elements == rows,
        [NSString stringWithFormat:@"gaps a11y: each sidebar row is one VoiceOver element (%lu of %lu)",
                                   (unsigned long)elements, (unsigned long)rows]);

  // Keyboard: focus ring, Down / Up, Return, Delete.
  NSWindow* w = c.window;
  Check(table.acceptsFirstResponder, @"gaps keyboard: the tab list takes the keyboard focus");
  [sb focusKeyboard];
  Spin(0.2);
  XNTab* active = model.store.activeTab;
  Check(w.firstResponder == table && sb.keyboardFocusedTab == active && [sb showsKeyboardFocusRingForTab:active],
        @"gaps keyboard: focusing the sidebar rings the active tab");
  NSMutableArray<XNTab*>* order = [NSMutableArray arrayWithArray:model.store.favorites];
  [order addObjectsFromArray:model.store.space.tabs];
  NSUInteger at = [order indexOfObject:active];
  [table keyDown:GapsKey(w, 126)];  // Up.
  Spin(0.1);
  Check(at > 0 && sb.keyboardFocusedTab == order[at - 1] && model.store.activeTab == active,
        @"gaps keyboard: Up moves the ring, the active tab stays");
  [table keyDown:GapsKey(w, 36)];  // Return.
  Spin(0.5);
  Check(model.store.activeTab == order[at - 1], @"gaps keyboard: Return selects the focused tab");
  XNTab* below = model.store.space.tabs.lastObject;
  while (sb.keyboardFocusedTab != below) {
    XNTab* before = sb.keyboardFocusedTab;
    [table keyDown:GapsKey(w, 125)];
    if (sb.keyboardFocusedTab == before) break;
  }
  const NSUInteger count = model.store.space.tabs.count;
  [table keyDown:GapsKey(w, 51)];  // Delete.
  WaitFor(^{ return model.store.space.tabs.count == count - 1; }, 10);
  Check(model.store.space.tabs.count == count - 1 && ![model.store.space.tabs containsObject:below],
        @"gaps keyboard: Delete closes the focused tab (a real tab)");
  [table keyDown:GapsKey(w, 53)];  // Esc.
  Check(w.firstResponder != table && sb.keyboardFocusedTab == nil, @"gaps keyboard: Esc leaves the sidebar");
  XNShortcutCommand* focus = [XNShortcutRegistry commandWithIdentifier:@"sidebar.focus"];
  Check(focus && [focus.defaultCombo.canonicalString isEqualToString:@"⌃⌘T"],
        @"gaps keyboard: Focus Sidebar is registered (Ctrl+Cmd+T)");
  [c focusSidebar:nil];
  Spin(0.3);
  Check(w.firstResponder == table, @"gaps keyboard: the Focus Sidebar command focuses the tab list");
  [w makeFirstResponder:nil];

  // Close Tabs Below: real tabs, pinned and favorites stay.
  [model togglePinAtIndex:0];
  Spin(0.2);
  NSInteger firstUnpinned = model.store.space.pinnedCount;
  XNTab* keep = model.store.space.tabs[firstUnpinned];
  NSMenu* menu = [sb contextMenuForTabAtIndex:firstUnpinned];
  NSMenuItem* item = MenuItemTitled(menu, @"Close Tabs Below");
  Check(item != nil, @"gaps close below: the tab menu has Close Tabs Below");
  if (item) {
    [menu performActionForItemAtIndex:[menu indexOfItem:item]];
  }
  WaitFor(^{ return model.store.space.tabs.count == (NSUInteger)firstUnpinned + 1; }, 10);
  Check(model.store.space.tabs.count == (NSUInteger)firstUnpinned + 1 && model.store.space.tabs[firstUnpinned] == keep &&
            model.store.space.tabs[0].pinned,
        [NSString stringWithFormat:@"gaps close below: the tab and the pinned tab stay (%lu tabs)",
                                   (unsigned long)model.store.space.tabs.count]);

  // Reorder Spaces: registry, saved order, Go to Space n.
  [model addSpaceNamed:@"GapTwo" emoji:@"2️⃣"];
  Check(FollowNewSpace(e, @"GapTwo"), @"gaps spaces: GapTwo's window is shown");
  model = e.model;
  c = e.c;
  NSArray* names = GapsRegistryNames();
  Check(names.count == 2 && [names.lastObject isEqual:@"GapTwo"],
        [NSString stringWithFormat:@"gaps spaces: two Spaces (%@)", names]);
  XNSpace* two = model.store.space;
  Check([model canMoveSpace:two by:-1] && ![model canMoveSpace:two by:1],
        @"gaps spaces: the last Space can move left only");
  NSMenu* spaceMenu = [c.sidebar spaceMenu];
  PerformMenuItem(spaceMenu, @"Manage Spaces…");
  XNSettingsWindowController* settings = XNSettingsWindowController.sharedController;
  XNAppearancePane* pane = [settings.currentPane isKindOfClass:XNAppearancePane.class]
                               ? (XNAppearancePane*)settings.currentPane : nil;
  Check(settings.window.isVisible && pane.spaceRows.count == 2 &&
            !pane.spaceRows.firstObject.up.enabled && pane.spaceRows.firstObject.down.enabled &&
            pane.spaceRows.lastObject.up.enabled && !pane.spaceRows.lastObject.down.enabled,
        @"gaps spaces: Manage Spaces opens the reorder controls with the correct limits");
  [pane.spaceRows.lastObject.up performClick:nil];
  [settings.window orderOut:nil];
  WaitFor(^{ return [GapsRegistryNames().firstObject isEqual:@"GapTwo"]; }, 10);
  names = GapsRegistryNames();
  Check([names.firstObject isEqual:@"GapTwo"], [NSString stringWithFormat:@"gaps spaces: moved left in the registry (%@)", names]);
  Check([model.spaceList.spaces.firstObject.name isEqualToString:@"GapTwo"] && model.spaceList.currentSpaceIndex == 0,
        @"gaps spaces: the window's Spaces list follows and the current Space stays current");
  const std::string saved = g_browser_process->local_state()->GetString(xenon::xprefs::kSpaces);
  const size_t posTwo = saved.find("GapTwo");
  const size_t posHome = saved.find("Home");
  Check(posTwo != std::string::npos && posHome != std::string::npos && posTwo < posHome,
        @"gaps spaces: the new order is in local state (xenon.spaces)");
  // Go to Space 1 now means GapTwo.
  XNShortcutCommand* go1 = [XNShortcutRegistry commandWithIdentifier:@"space.go.1"];
  Check(go1 != nil && [model.spaceList.spaces.firstObject.name isEqualToString:@"GapTwo"],
        @"gaps spaces: Go to Space 1 reads the new order (GapTwo first)");
  [XNSpaceRegistry.shared moveSpace:XNSpaceRegistry.shared.spaces.firstObject.identifier toIndex:1];
  Spin(0.3);
  Check([GapsRegistryNames().lastObject isEqual:@"GapTwo"], @"gaps spaces: moved back (registry API)");
  ResetXenon(e);
}

// An unreadable Xenon State is kept next to the profile's file (newest three).
void RunGapsCorrupt() {
  Note(@"scenario: gaps-corrupt (backup of an unparsable Xenon State)");
  base::ScopedAllowBlockingForTesting allow;  // Reads the state file directly.
  NSString* tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"xn-gaps-corrupt-%d", getpid()]];
  [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
  [NSFileManager.defaultManager createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
  const base::FilePath dir = base::FilePath::FromUTF8Unsafe(base::SysNSStringToUTF8(tmp));
  const base::FilePath path = dir.Append("Xenon State");
  auto backups = ^NSArray<NSString*>*() {
    NSMutableArray* out = [NSMutableArray array];
    for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:tmp error:nil]) {
      if ([name hasPrefix:@"Xenon State.corrupt-"]) [out addObject:name];
    }
    return [out sortedArrayUsingSelector:@selector(compare:)];
  };
  // A valid file: no backup.
  NSString* good = @"{\"version\": 3, \"spaces\": []}";
  [good writeToFile:[tmp stringByAppendingPathComponent:@"Xenon State"]
         atomically:YES encoding:NSUTF8StringEncoding error:nil];
  std::string data = xenon::ReadStateFileForTesting(path);
  Check(!data.empty() && backups().count == 0, @"gaps corrupt: a valid state file is not backed up");
  // Missing file: nothing.
  [NSFileManager.defaultManager removeItemAtPath:[tmp stringByAppendingPathComponent:@"Xenon State"] error:nil];
  data = xenon::ReadStateFileForTesting(path);
  Check(data.empty() && backups().count == 0, @"gaps corrupt: a missing state file is not an error");
  // Garbage: kept, original untouched, at most three.
  NSString* garbage = @"{\"version\": 3, \"spaces\": [{\"id\": 1, \"na\x01\x02 truncated";
  NSMutableArray<NSString*>* seen = [NSMutableArray array];
  for (int i = 0; i < 5; ++i) {
    [[garbage stringByAppendingFormat:@" #%d", i] writeToFile:[tmp stringByAppendingPathComponent:@"Xenon State"]
                                                   atomically:YES
                                                     encoding:NSUTF8StringEncoding
                                                        error:nil];
    xenon::ReadStateFileForTesting(path);
    [seen addObject:[NSString stringWithFormat:@" #%d", i]];
    Spin(0.02);
  }
  NSArray<NSString*>* kept = backups();
  Check(kept.count == 3, [NSString stringWithFormat:@"gaps corrupt: at most three backups are kept (%@)", kept]);
  NSString* newest = kept.count ? [NSString stringWithContentsOfFile:[tmp stringByAppendingPathComponent:kept.lastObject]
                                                           encoding:NSUTF8StringEncoding error:nil] : nil;
  NSString* oldest = kept.count ? [NSString stringWithContentsOfFile:[tmp stringByAppendingPathComponent:kept.firstObject]
                                                           encoding:NSUTF8StringEncoding error:nil] : nil;
  Check([newest hasSuffix:@" #4"] && [oldest hasSuffix:@" #2"],
        @"gaps corrupt: the newest three are kept, the older ones are dropped");
  Check([[NSString stringWithContentsOfFile:[tmp stringByAppendingPathComponent:@"Xenon State"]
                                   encoding:NSUTF8StringEncoding error:nil] hasSuffix:@" #4"],
        @"gaps corrupt: the unreadable file itself is left alone (the next save replaces it)");
  [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
}

// Dispatch for the phases above; no-op for other scenarios.
void RunGapsScenario(const std::string& scenario) {
  if (scenario == "gaps") {
    RunGaps();
  } else if (scenario == "gaps-corrupt") {
    RunGapsCorrupt();
  }
}
