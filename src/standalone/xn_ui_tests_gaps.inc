// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Product gaps found by the quiet-mode suite (phase G), included inside
// xn_ui_tests.mm's anonymous namespace (it uses Check, Note, MakeBrowser,
// TabRows...):
//   TestGapsAccessibility: named tab table, one VoiceOver element per row.
//   TestGapsKeyboard:      sidebar keyboard navigation + Focus Sidebar shortcut.
//   TestGapsSpaces:        reorder Spaces (model, menu, switcher drag, Settings).
//   TestGapsCloseBelow:    "Close Tabs Below" in the tab context menu.
// Run with --only=TestGaps.

#pragma mark Accessibility

NSView* GapsTable(XNBrowserWindowController* c) {
  return c.sidebar.keyboardTarget;
}

void TestGapsAccessibility(void) {
  Note(@"scenario: gaps / sidebar accessibility");
  XNBrowserModel* model = [XNBrowserModel sampleModel];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNSidebarView.reduceMotionOverride = 1;
  NSView* table = GapsTable(c);
  Check([table.accessibilityLabel isEqualToString:@"Tabs"] &&
            [table.accessibilityRole isEqualToString:NSAccessibilityTableRole],
        @"a11y: the sidebar tab list is a named table (\"Tabs\")");
  NSArray<XNSidebarTabRow*>* rows = TabRows(c);
  NSUInteger one = 0, press = 0, closeAction = 0;
  for (XNSidebarTabRow* row in rows) {
    one += row.isAccessibilityElement && [row.accessibilityRole isEqualToString:NSAccessibilityRowRole] &&
           [row.accessibilityLabel isEqualToString:row.tab.title] && row.accessibilityChildren.count == 0;
    NSMutableArray* names = [NSMutableArray array];
    for (NSAccessibilityCustomAction* a in row.accessibilityCustomActions) [names addObject:a.name];
    closeAction += [names containsObject:@"Close Tab"];
    press += [row respondsToSelector:@selector(accessibilityPerformPress)];
  }
  Check(rows.count && one == rows.count && closeAction == rows.count && press == rows.count,
        [NSString stringWithFormat:@"a11y: each sidebar row is one element: row role, tab title, "
                                   @"press and Close Tab action (%lu of %lu)",
                                   (unsigned long)one, (unsigned long)rows.count]);

  // State in the value: selected, pinned, playing audio, muted.
  XNSpace* space = model.store.currentSpace;
  XNTab* active = space.tabs[space.activeIndex];
  XNSidebarTabRow* activeRow = RowForTab(c, active);
  Check([[activeRow accessibilityValue] containsString:@"selected"] && activeRow.accessibilitySelected,
        @"a11y: the active row reads as selected");
  XNTab* pinned = nil;
  for (XNTab* t in space.tabs) {
    if (t.pinned) {
      pinned = t;
      break;
    }
  }
  Check(pinned && [[RowForTab(c, pinned) accessibilityValue] containsString:@"pinned"],
        @"a11y: a pinned row reads as pinned");
  XNTab* other = nil;
  for (XNTab* t in space.tabs) {
    if (!t.pinned && t != active) {
      other = t;
      break;
    }
  }
  other.audible = YES;
  [model selectTabAtIndex:(NSInteger)[space.tabs indexOfObject:active]];  // Posts a change.
  [c.sidebar reload];
  Layout(c.window);
  XNSidebarTabRow* otherRow = RowForTab(c, other);
  Check([[otherRow accessibilityValue] containsString:@"playing audio"] &&
            ![[otherRow accessibilityValue] containsString:@"selected"],
        @"a11y: an audible row reads as playing audio");
  // Mute through the model (the path the mute icon takes): the value must read
  // muted and clients must be told it changed (the AX value is cached otherwise).
  const NSUInteger axPosts = XNSidebarAccessibilityValueChangeCount();
  [model toggleMuteForTab:other];
  Layout(c.window);
  otherRow = RowForTab(c, other);
  Check([[otherRow accessibilityValue] containsString:@"muted"],
        @"a11y: a muted row reads as muted");
  Check(XNSidebarAccessibilityValueChangeCount() > axPosts,
        @"a11y: muting a row posts an AX value-changed notification");
  const NSUInteger axPosts2 = XNSidebarAccessibilityValueChangeCount();
  [model toggleMuteForTab:other];
  Layout(c.window);
  Check(![[otherRow accessibilityValue] containsString:@"muted"] &&
            XNSidebarAccessibilityValueChangeCount() > axPosts2,
        @"a11y: unmuting a row posts an AX value-changed notification");
  [model toggleMuteForTab:other];
  Layout(c.window);
  NSMutableArray* names = [NSMutableArray array];
  for (NSAccessibilityCustomAction* a in otherRow.accessibilityCustomActions) [names addObject:a.name];
  Check([names containsObject:@"Unmute Tab"], @"a11y: a muted row offers Unmute Tab");

  // The actions work: press selects, Close Tab closes.
  XNTab* target = other;
  [otherRow accessibilityPerformPress];
  Layout(c.window);
  Check(model.store.activeTab == target, @"a11y: press selects the tab");
  const NSUInteger before = model.store.currentSpace.tabs.count;
  for (NSAccessibilityCustomAction* a in RowForTab(c, target).accessibilityCustomActions) {
    if ([a.name isEqualToString:@"Close Tab"]) a.handler();
  }
  Layout(c.window);
  Check(model.store.currentSpace.tabs.count == before - 1, @"a11y: the Close Tab action closes the tab");
  XNSidebarView.reduceMotionOverride = 0;
  Dispose(c);
}

#pragma mark Keyboard

NSEvent* GapsKey(NSWindow* w, unsigned short keyCode, NSEventModifierFlags mods, NSString* chars = @"") {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown
                          location:NSZeroPoint
                     modifierFlags:mods
                         timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:w.windowNumber
                           context:nil
                        characters:chars
       charactersIgnoringModifiers:chars
                         isARepeat:NO
                           keyCode:keyCode];
}

void GapsPress(XNBrowserWindowController* c, unsigned short keyCode, NSEventModifierFlags mods = 0) {
  [c.window sendEvent:GapsKey(c.window, keyCode, mods)];
  Layout(c.window);
}

// Titles of the rows / tiles that show the ring.
NSArray<NSString*>* GapsRingTitles(XNBrowserWindowController* c) {
  NSMutableArray* out = [NSMutableArray array];
  XNBrowserModel* model = (XNBrowserModel*)c.sidebar.model;
  for (XNTab* t in model.store.favorites) {
    if ([c.sidebar showsKeyboardFocusRingForTab:t]) [out addObject:t.title ?: @""];
  }
  for (XNTab* t in model.store.currentSpace.tabs) {
    if ([c.sidebar showsKeyboardFocusRingForTab:t]) [out addObject:t.title ?: @""];
  }
  return out;
}

void TestGapsKeyboard(void) {
  Note(@"scenario: gaps / sidebar keyboard navigation");
  XNBrowserModel* model = [XNBrowserModel sampleModel];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView.reduceMotionOverride = 1;
  XNShortcutStore.shared = [[XNShortcutStore alloc] init];
  XNSidebarView* sb = c.sidebar;
  NSView* target = sb.keyboardTarget;
  Check(target.acceptsFirstResponder && target.canBecomeKeyView,
        @"keyboard: the sidebar tab list is reachable with Tab (Full Keyboard Access)");
  Check(sb.keyboardFocusedTab == nil && GapsRingTitles(c).count == 0,
        [NSString stringWithFormat:@"keyboard: no ring before the sidebar has focus (responder %@, focus %@, rings %@)",
                                   w.firstResponder, sb.keyboardFocusedTab.title, GapsRingTitles(c)]);

  [sb focusKeyboard];
  Layout(w);
  XNTab* active = model.store.activeTab;
  Check(w.firstResponder == target && sb.keyboardFocusedTab == active && GapsRingTitles(c).count == 1 &&
            [sb showsKeyboardFocusRingForTab:active],
        @"keyboard: focusing the sidebar rings the active tab");

  // Down / Up walk favorites, pinned, tabs in order.
  NSMutableArray<XNTab*>* order = [NSMutableArray arrayWithArray:model.store.favorites];
  [order addObjectsFromArray:model.store.currentSpace.tabs];
  NSUInteger at = [order indexOfObject:sb.keyboardFocusedTab];
  GapsPress(c, 125);
  Check(at + 1 < order.count && sb.keyboardFocusedTab == order[at + 1] && GapsRingTitles(c).count == 1,
        @"keyboard: Down moves the ring to the next row (only one ring)");
  GapsPress(c, 126);
  Check(sb.keyboardFocusedTab == order[at], @"keyboard: Up moves it back");
  for (int i = 0; i < 40; ++i) GapsPress(c, 125);
  Check(sb.keyboardFocusedTab == order.lastObject, @"keyboard: Down stops at the last row");
  for (int i = 0; i < 40; ++i) GapsPress(c, 126);
  Check(sb.keyboardFocusedTab == order.firstObject, @"keyboard: Up stops at the first favorite");

  // Tab / Shift-Tab jump between sections: favorites, pinned, tabs.
  XNTab* firstPinned = nil;
  XNTab* firstUnpinned = nil;
  for (XNTab* t in model.store.currentSpace.tabs) {
    if (t.pinned && !firstPinned) firstPinned = t;
    if (!t.pinned && !firstUnpinned) firstUnpinned = t;
  }
  GapsPress(c, 48);
  Check(sb.keyboardFocusedTab == firstPinned, @"keyboard: Tab jumps from favorites to the pinned tabs");
  GapsPress(c, 125);
  GapsPress(c, 48);
  Check(sb.keyboardFocusedTab == firstUnpinned, @"keyboard: Tab jumps from pinned to the tabs");
  GapsPress(c, 48, NSEventModifierFlagShift);
  Check(sb.keyboardFocusedTab == firstPinned, @"keyboard: Shift-Tab jumps back to the pinned tabs");
  GapsPress(c, 48, NSEventModifierFlagShift);
  Check(sb.keyboardFocusedTab.isFavorite, @"keyboard: Shift-Tab jumps back to the favorites");

  // Return activates the focused tab.
  GapsPress(c, 48);
  GapsPress(c, 48);  // Unpinned section.
  GapsPress(c, 125);
  XNTab* picked = sb.keyboardFocusedTab;
  GapsPress(c, 36);
  Check(model.store.activeTab == picked && sb.keyboardFocusedTab == picked, @"keyboard: Return selects the focused tab");
  GapsPress(c, 126);
  XNTab* upper = sb.keyboardFocusedTab;
  GapsPress(c, 126);
  GapsPress(c, 125);
  Check(model.store.activeTab == picked, @"keyboard: moving the ring does not select");

  // Delete closes the focused tab; the ring moves on. Cmd+W does the same
  // for a tab that is not the active one.
  GapsPress(c, 125);
  XNTab* doomed = sb.keyboardFocusedTab;
  NSUInteger count = model.store.currentSpace.tabs.count;
  GapsPress(c, 51);
  Check(![model.store.currentSpace.tabs containsObject:doomed] && model.store.currentSpace.tabs.count == count - 1 &&
            sb.keyboardFocusedTab && sb.keyboardFocusedTab != doomed && GapsRingTitles(c).count == 1,
        [NSString stringWithFormat:@"keyboard: Delete closes the focused tab and moves the ring (%lu -> %lu tabs, "
                                   @"focus %@, rings %@, responder %@)",
                                   (unsigned long)count, (unsigned long)model.store.currentSpace.tabs.count,
                                   sb.keyboardFocusedTab.title, GapsRingTitles(c), w.firstResponder]);
  (void)upper;
  XNTab* victim = nil;
  for (XNTab* t in model.store.currentSpace.tabs) {
    if (!t.pinned && t != model.store.activeTab) {
      victim = t;
      break;
    }
  }
  NSUInteger victimAt = [model.store.currentSpace.tabs indexOfObject:victim];
  [w makeFirstResponder:nil];
  [sb focusKeyboard];
  while (sb.keyboardFocusedTab != victim && victimAt != NSNotFound) {
    XNTab* before = sb.keyboardFocusedTab;
    GapsPress(c, 125);
    if (sb.keyboardFocusedTab == before) break;
  }
  count = model.store.currentSpace.tabs.count;
  XNTab* activeBefore = model.store.activeTab;
  [c closeTab:nil];
  Layout(w);
  Check(victim && ![model.store.currentSpace.tabs containsObject:victim] && model.store.currentSpace.tabs.count == count - 1 &&
            model.store.activeTab == activeBefore,
        @"keyboard: Cmd+W closes the focused tab, not the active one");

  // Esc gives the focus back and the ring goes.
  GapsPress(c, 53);
  Check(w.firstResponder != target && sb.keyboardFocusedTab == nil && GapsRingTitles(c).count == 0,
        @"keyboard: Esc leaves the sidebar, the ring goes");

  // The shortcut: registered, free combo, works with the sidebar hidden.
  XNShortcutCommand* cmd = [XNShortcutRegistry commandWithIdentifier:@"sidebar.focus"];
  Check(cmd && [cmd.defaultCombo.canonicalString isEqualToString:@"⌃⌘T"] && cmd.action == @selector(focusSidebar:),
        @"keyboard: Focus Sidebar is a registered shortcut (Ctrl+Cmd+T)");
  NSUInteger sameCombo = 0;
  for (XNShortcutCommand* other in [XNShortcutRegistry.commands arrayByAddingObjectsFromArray:XNShortcutRegistry.readOnlyCommands]) {
    sameCombo += [other.defaultCombo isEqual:cmd.defaultCombo];
  }
  Check(sameCombo == 1, @"keyboard: Ctrl+Cmd+T conflicts with no other default shortcut");
  [c toggleSidebar:nil];
  Spin(0.5);
  Check(!c.sidebarVisible, @"keyboard: sidebar hidden for the shortcut test");
  Check([[XNShortcutStore.shared commandForKeyEvent:GapsKey(w, 17, NSEventModifierFlagControl | NSEventModifierFlagCommand, @"t")].identifier
            isEqualToString:@"sidebar.focus"],
        @"keyboard: Ctrl+Cmd+T resolves to Focus Sidebar");
  [c focusSidebar:nil];
  Spin(0.5);
  Layout(w);
  Check(c.sidebarVisible && w.firstResponder == target && sb.keyboardFocusedTab != nil,
        @"keyboard: Focus Sidebar shows the sidebar and focuses it");
  [w makeFirstResponder:nil];
  XNSidebarView.reduceMotionOverride = 0;
  Dispose(c);
}

#pragma mark Reorder Spaces

NSArray<NSString*>* GapsSpaceNames(XNBrowserModel* model) {
  NSMutableArray* names = [NSMutableArray array];
  for (XNSpace* s in model.store.spaces) [names addObject:s.name];
  return names;
}

void TestGapsSpaces(void) {
  Note(@"scenario: gaps / reorder Spaces");
  XNBrowserModel* model = [XNBrowserModel sampleModel];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView.reduceMotionOverride = 1;
  XNShortcutStore.shared = [[XNShortcutStore alloc] init];
  while (model.store.spaces.count < 3) [model addSpaceNamed:@"GapThree"];
  [model selectSpaceAtIndex:0];
  Layout(w);
  const NSUInteger n = model.store.spaces.count;
  XNSpace* s0 = model.store.spaces[0];
  XNSpace* s1 = model.store.spaces[1];
  XNSpace* s2 = model.store.spaces[n - 1];
  Check(n >= 3 && model.store.currentSpace == s0, @"spaces: at least three Spaces, the first is current");

  // Model API.
  Check(![model canMoveSpace:s0 by:-1] && [model canMoveSpace:s0 by:1] && ![model canMoveSpace:s2 by:1] &&
            [model canMoveSpace:s2 by:-1],
        @"spaces: canMove is false at the ends");
  [model moveSpace:s0 toIndex:2];
  Check(model.store.spaces[0] == s1 && model.store.spaces[n - 1] == s0,
        [NSString stringWithFormat:@"spaces: move first to last (%@)", GapsSpaceNames(model)]);
  Check(model.store.currentSpace == s0 && model.store.currentSpaceIndex == (NSInteger)n - 1,
        @"spaces: the current Space stays current");
  [model moveSpace:s1 toIndex:99];
  Check(model.store.spaces[n - 1] == s1, @"spaces: an index past the end is clamped to the last place");
  [model moveSpace:s1 toIndex:0];
  [model moveSpace:s0 toIndex:0];
  Check(model.store.spaces[0] == s0 && model.store.currentSpaceIndex == 0, @"spaces: moved back to the front");

  // "Go to Space n" follows the order.
  [model moveSpace:s2 toIndex:0];  // s2, s0, s1.
  Layout(w);
  NSMenuItem* go = [[NSMenuItem alloc] initWithTitle:@"Go to Space 1" action:@selector(selectSpaceByNumber:) keyEquivalent:@""];
  go.tag = 1;
  [c selectSpaceByNumber:go];
  Spin(1.0);
  Layout(w);
  Check(model.store.currentSpace == s2, @"spaces: Go to Space 1 goes to the Space now first");
  [model moveSpace:s2 toIndex:2];  // s0, s1, s2.
  Layout(w);

  // Space context menu: Move Space Left / Right.
  [model selectSpaceAtIndex:1];
  Layout(w);
  NSMenu* menu = [c.sidebar spaceMenu];
  NSMenuItem* left = MenuItemTitled(menu, @"Move Space Left");
  NSMenuItem* right = MenuItemTitled(menu, @"Move Space Right");
  Check(left && right && left.enabled && right.enabled, @"spaces: the Space menu has Move Space Left / Right");
  [NSApp sendAction:left.action to:left.target from:left];
  Layout(w);
  Check(model.store.spaces[0] == s1 && model.store.spaces[1] == s0 && model.store.currentSpace == s1,
        @"spaces: Move Space Left moves the current Space");
  menu = [c.sidebar spaceMenu];
  Check(!MenuItemTitled(menu, @"Move Space Left").enabled && MenuItemTitled(menu, @"Move Space Right").enabled,
        @"spaces: Move Space Left is disabled for the first Space");
  right = MenuItemTitled(menu, @"Move Space Right");
  [NSApp sendAction:right.action to:right.target from:right];
  Layout(w);
  Check(model.store.spaces[1] == s1 && model.store.spaces[0] == s0, @"spaces: Move Space Right moves it back");

  // Drag in the switcher (synthesized events, in-process): first item to the end.
  Class itemClass = NSClassFromString(@"XNSpaceItemView");
  NSMutableArray<NSView*>* items = [NSMutableArray arrayWithArray:ViewsOfClass(c.sidebar, itemClass)];
  [items sortUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    return CenterInWindow(a).x < CenterInWindow(b).x ? NSOrderedAscending : NSOrderedDescending;
  }];
  Check(items.count == 3, @"spaces: the switcher shows three items");
  NSPoint from = CenterInWindow(items[0]);
  NSPoint last = CenterInWindow(items[2]);
  NSPoint to = NSMakePoint(last.x + 12, from.y);
  [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseDown, from)];
  for (int i = 1; i <= 8; ++i) {
    NSPoint p = NSMakePoint(from.x + (to.x - from.x) * i / 8.0, from.y);
    [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseDragged, p)];
  }
  Check(model.store.spaces[0] == s0, @"spaces: nothing moves before the drop");
  [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseUp, to)];
  Layout(w);
  Check(model.store.spaces[0] == s1 && model.store.spaces[1] == s2 && model.store.spaces[2] == s0,
        [NSString stringWithFormat:@"spaces: dragging the first item to the end reorders (%@)", GapsSpaceNames(model)]);
  Check(model.store.currentSpace == s1, @"spaces: a drag does not switch Space");
  // A plain click still switches.
  items = [NSMutableArray arrayWithArray:ViewsOfClass(c.sidebar, itemClass)];
  [items sortUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    return CenterInWindow(a).x < CenterInWindow(b).x ? NSOrderedAscending : NSOrderedDescending;
  }];
  ClickAt(w, CenterInWindow(items[2]));
  Spin(1.0);
  Layout(w);
  Check(model.store.currentSpace == s0, @"spaces: a click on a switcher item still switches Space");

  // Settings > Appearance: up / down per Space.
  {
    XNAppearancePane* pane = [[XNAppearancePane alloc] init];
    pane.model = model;
    (void)pane.view;
    Check(pane.spaceMoveUpButtons.count == 3 && pane.spaceMoveDownButtons.count == 3 &&
              !pane.spaceMoveUpButtons[0].enabled && pane.spaceMoveDownButtons[0].enabled &&
              !pane.spaceMoveDownButtons[2].enabled,
          @"settings: each Space row has Move up / down (disabled at the ends)");
    XNSpace* first = model.store.spaces[0];
    XNSpace* second = model.store.spaces[1];
    [pane.spaceMoveDownButtons[0] performClick:nil];
    Check(model.store.spaces[0] == second && model.store.spaces[1] == first, @"settings: Move down reorders the Spaces");
    XNAppearancePane* pane2 = [[XNAppearancePane alloc] init];
    pane2.model = model;
    (void)pane2.view;
    [pane2.spaceMoveUpButtons[1] performClick:nil];
    Check(model.store.spaces[0] == first && model.store.spaces[1] == second, @"settings: Move up reorders the Spaces");
  }

  // A private window has no Space order.
  XNBrowserModel* priv = [XNBrowserModel privateModel];
  Check(![priv canMoveSpace:priv.store.spaces[0] by:1] && ![priv canMoveSpace:priv.store.spaces[0] by:-1],
        @"spaces: a private window cannot reorder");
  XNSidebarView.reduceMotionOverride = 0;
  Dispose(c);
}

#pragma mark Close Tabs Below

void TestGapsCloseBelow(void) {
  Note(@"scenario: gaps / Close Tabs Below");
  XNBrowserModel* model = [XNBrowserModel sampleModel];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNSidebarView.reduceMotionOverride = 1;
  XNSpace* space = model.store.currentSpace;
  [model addNewTabWithURL:@"https://a.example"];
  [model addNewTabWithURL:@"https://b.example"];
  [model addNewTabWithURL:@"https://c.example"];
  Layout(c.window);
  NSInteger firstUnpinned = space.pinnedCount;
  NSMenu* menu = [c.sidebar contextMenuForTabAtIndex:firstUnpinned];
  NSMenuItem* item = MenuItemTitled(menu, @"Close Tabs Below");
  Check(item && item.enabled, @"close below: the tab menu has Close Tabs Below");
  NSArray* before = [space.tabs copy];
  NSInteger keepAt = firstUnpinned + 1;
  XNTab* keep = space.tabs[keepAt];
  NSMenu* m2 = [c.sidebar contextMenuForTabAtIndex:keepAt];
  NSMenuItem* below = MenuItemTitled(m2, @"Close Tabs Below");
  [NSApp sendAction:below.action to:below.target from:below];
  Layout(c.window);
  Check(space.tabs.count == (NSUInteger)keepAt + 1 && space.tabs[keepAt] == keep,
        [NSString stringWithFormat:@"close below: the tab and everything above stay (%lu of %lu left)",
                                   (unsigned long)space.tabs.count, (unsigned long)before.count]);
  NSUInteger pinnedKept = 0;
  for (XNTab* t in space.tabs) pinnedKept += t.pinned;
  Check(pinnedKept == (NSUInteger)space.pinnedCount, @"close below: pinned tabs stay");
  NSMenuItem* none = MenuItemTitled([c.sidebar contextMenuForTabAtIndex:(NSInteger)space.tabs.count - 1],
                                    @"Close Tabs Below");
  Check(none && !none.enabled, @"close below: disabled on the last tab");
  // On a pinned tab: closes the unpinned tabs (pinned rows are above them) and keeps the pinned ones.
  [model addNewTabWithURL:@"https://d.example"];
  Layout(c.window);
  NSMenuItem* fromPinned = MenuItemTitled([c.sidebar contextMenuForTabAtIndex:0], @"Close Tabs Below");
  Check(fromPinned.enabled, @"close below: from a pinned tab it is enabled (unpinned tabs below)");
  [NSApp sendAction:fromPinned.action to:fromPinned.target from:fromPinned];
  Layout(c.window);
  pinnedKept = 0;
  for (XNTab* t in space.tabs) pinnedKept += t.pinned;
  Check(space.tabs.count == (NSUInteger)space.pinnedCount && pinnedKept == space.tabs.count,
        @"close below: from a pinned tab only the pinned tabs remain, favorites untouched");
  Check(model.store.favorites.count > 0, @"close below: favorites are not closed");
  XNSidebarView.reduceMotionOverride = 0;
  Dispose(c);
}
