// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Included into xn_ui_tests.mm's anonymous namespace: sidebar folders (nested
// pinned-section folders), the space menu, and multi-tab selection.

#pragma mark - Folders, space menu, selection

// A click with modifier keys held (mouseDown + mouseUp, in-process).
void ClickWithFlags(NSWindow* w, NSPoint p, NSEventModifierFlags flags) {
  auto make = [&](NSEventType type) {
    return [NSEvent mouseEventWithType:type
                              location:p
                         modifierFlags:flags
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:w.windowNumber
                               context:nil
                           eventNumber:0
                            clickCount:1
                              pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
  };
  [NSApp postEvent:make(NSEventTypeLeftMouseUp) atStart:NO];
  [w sendEvent:make(NSEventTypeLeftMouseDown)];
  NSEvent* leftover = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp
                                         untilDate:nil
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
  if (leftover) [w sendEvent:leftover];
  Spin(0.05);
  Layout(w);
}

void ClickRowWithFlags(XNBrowserWindowController* c, XNTab* tab, NSEventModifierFlags flags) {
  ClickWithFlags(c.window, CenterInWindow(RowForTab(c, tab)), flags);
}

NSArray<XNSidebarFolderRow*>* FolderRows(XNBrowserWindowController* c) {
  return [ViewsOfClass(c.sidebar, XNSidebarFolderRow.class)
      sortedArrayUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
        return CenterInWindow(a).y < CenterInWindow(b).y ? NSOrderedDescending : NSOrderedAscending;
      }];
}

XNSidebarFolderRow* RowForFolder(XNBrowserWindowController* c, XNFolder* f) {
  for (XNSidebarFolderRow* r in FolderRows(c)) {
    if (r.folder == f) return r;
  }
  return nil;
}

NSArray<NSString*>* MenuTitles(NSMenu* menu) {
  NSMutableArray* titles = [NSMutableArray array];
  for (NSMenuItem* item in menu.itemArray) [titles addObject:item.isSeparatorItem ? @"-" : item.title];
  return titles;
}

NSString* FolderTabNames(XNSpace* space, XNFolder* f) {
  NSMutableArray* names = [NSMutableArray array];
  for (XNTab* t in [space pinnedTabsInFolder:f]) [names addObject:[t.title componentsSeparatedByString:@" "][0]];
  return [names componentsJoinedByString:@","];
}

// The menu AppKit would show for a right-click at |p|: the first view up the
// chain from the hit view that has one.
NSMenu* MenuAtPoint(NSWindow* w, NSPoint p) {
  NSEvent* e = MouseEvent(w, NSEventTypeRightMouseDown, p);
  NSView* hit = [w.contentView hitTest:[w.contentView.superview convertPoint:p fromView:nil]];
  for (NSView* v = hit; v; v = v.superview) {
    if (NSMenu* m = [v menuForEvent:e]) return m;
  }
  return nil;
}

void TestFoldersModel(void) {
  Note(@"scenario: folder model (create / rename / nest / move / cycles / delete)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNSpace* work = model.store.space;
  XNTab* github = TabTitled(work, @"imputnet");
  XNTab* figma = TabTitled(work, @"Figma");
  XNTab* liquid = TabTitled(work, @"Liquid");
  XNTab* chromium = TabTitled(work, @"Chromium");
  XNTab* hn = TabTitled(work, @"Hacker");
  XNTab* yt = TabTitled(work, @"YouTube");

  XNFolder* a = [model createFolderNamed:@"A" parent:nil];
  XNFolder* blank = [model createFolderNamed:@"  " parent:nil];
  Check(a && work.folders.count == 2 && [a.name isEqualToString:@"A"] && a.identifier.length &&
            !a.parentID && !a.collapsed && [blank.name isEqualToString:@"New Folder"],
        @"folders: create (blank name becomes New Folder)");
  [model deleteFolder:blank];
  [model moveTabs:@[ liquid ] toFolder:blank beforeTab:nil];
  Check(!liquid.pinned, @"folders: a stale destination cannot pin a tab at the root");
  Check(work.folders.count == 1, @"folders: an empty folder deletes");
  [model renameFolder:a to:@"Reading"];
  [model renameFolder:a to:@"   "];
  Check([a.name isEqualToString:@"Reading"], @"folders: rename (blank ignored)");

  XNFolder* b = [model createFolderNamed:@"Sub" parent:a];
  Check([b.parentID isEqualToString:a.identifier] && [work depthOfFolder:b] == 1 && [work depthOfFolder:a] == 0 &&
            [work childFoldersOf:a].count == 1 && [work childFoldersOf:nil].count == 1,
        @"folders: nested folder (depth 1, child of A)");
  XNFolder* c3 = [model createFolderNamed:@"Deep" parent:b];
  Check([work depthOfFolder:c3] == 2 && [work folder:c3 isWithin:a] && ![work folder:a isWithin:c3],
        @"folders: any depth");

  [model moveTabs:@[ liquid ] toFolder:a beforeTab:nil];
  Check(liquid.pinned && [liquid.folderID isEqualToString:a.identifier] &&
            [FolderTabNames(work, a) isEqualToString:@"Liquid"],
        @"folders: moving an unpinned tab into a folder pins it");
  __block NSUInteger changes = 0;
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  id observer = [center addObserverForName:XNSpaceStoreDidChangeNotification object:model
                                    queue:nil usingBlock:^(NSNotification*) { ++changes; }];
  XNTab* active = model.store.activeTab;
  [model moveTabs:@[ chromium, hn, chromium, [XNTab new] ] toFolder:b beforeTab:nil];
  [center removeObserver:observer];
  Check(changes == 1 && model.store.activeTab == active,
        @"folders: group move notifies once, skips stale and duplicate tabs and keeps selection");
  Check([FolderTabNames(work, b) isEqualToString:@"Source,Hacker"] || [FolderTabNames(work, b) isEqualToString:@"Chromium,Hacker"],
        @"folders: several tabs keep their order");
  b.collapsed = YES;
  Check([[work subtreeIDsForFolder:b] isEqualToSet:[NSSet setWithObjects:b.identifier, c3.identifier, nil]],
        @"folders: delete counts include collapsed descendants but exclude ancestors");
  b.collapsed = NO;
  NSString* bOrder = FolderTabNames(work, b);
  [model moveTabs:@[ yt ] toFolder:b beforeTab:chromium];
  Check([FolderTabNames(work, b) hasPrefix:@"YouTube,"] && [FolderTabNames(work, b) hasSuffix:[bOrder substringFromIndex:0]],
        @"folders: move before a tab in the folder");
  Check(work.pinnedCount == 6 && [work pinnedTabsInFolder:nil].count == 2,
        @"folders: loose pinned tabs are the ones outside folders");

  NSMutableArray* depths = [NSMutableArray array];
  NSArray* rows = [work pinnedItemsWithDepths:depths foldersOnly:NO];
  NSArray* expected = @[ a, b, c3, yt, chromium, hn, liquid, github, figma ];
  // c3 (Deep) is a child folder of Sub: rows are A, Sub, Deep, Sub's tabs, A's tabs, loose.
  BOOL rowsOk = rows.count == expected.count;
  for (NSUInteger i = 0; rowsOk && i < rows.count; ++i) rowsOk = rows[i] == expected[i];
  Check(rowsOk, @"folders: pinned rows = folders (open ones with contents) then loose pinned tabs");
  Check([depths isEqualToArray:@[ @0, @1, @2, @2, @2, @2, @1, @0, @0 ]],
        @"folders: row depths");

  [model setFolder:b collapsed:YES];
  rows = [work pinnedRowItems];
  Check(b.collapsed && rows.count == 5 && rows[0] == a && rows[1] == b && rows[2] == liquid,
        @"folders: a collapsed folder hides its folders and tabs");
  [model setFolder:b collapsed:NO];

  // Cycles are refused.
  Check(![model moveFolder:a toParent:b beforeFolder:nil] && ![model moveFolder:a toParent:a beforeFolder:nil] &&
            ![model moveFolder:b toParent:c3 beforeFolder:nil] && !a.parentID && [b.parentID isEqualToString:a.identifier],
        @"folders: a folder cannot go into itself or one of its own folders");
  Check([model moveFolder:c3 toParent:nil beforeFolder:nil] && !c3.parentID && [work depthOfFolder:c3] == 0,
        @"folders: a nested folder moves out to the top level");
  XNFolder* z = [model createFolderNamed:@"Z" parent:nil];
  Check([model moveFolder:z toParent:nil beforeFolder:a] && work.folders.firstObject == z,
        @"folders: reorder before a sibling");
  Check([model moveFolder:z toParent:b beforeFolder:nil] && [z.parentID isEqualToString:b.identifier] && [work depthOfFolder:z] == 2,
        @"folders: a folder moves into another folder");

  // Unpinning clears the membership; favorites are skipped.
  NSInteger li = (NSInteger)[work.tabs indexOfObjectIdenticalTo:liquid];
  [model togglePinAtIndex:li];
  Check(!liquid.pinned && !liquid.folderID, @"folders: unpinning a tab takes it out of its folder");
  XNTab* fav = work.favorites.firstObject;
  [model moveTabs:@[ fav ] toFolder:a beforeTab:nil];
  Check(!fav.folderID && !fav.pinned, @"folders: favorites never go into folders");

  // Delete moves the contents up (nothing closes).
  NSUInteger tabsBefore = work.tabs.count;
  [model deleteFolder:b];
  Check(![work.folders containsObject:b] && [z.parentID isEqualToString:a.identifier],
        @"folders: deleting a folder moves its folders to its parent");
  BOOL up = YES;
  for (XNTab* t in @[ yt, chromium, hn ]) up = up && [t.folderID isEqualToString:a.identifier] && t.pinned;
  Check(up && work.tabs.count == tabsBefore, @"folders: deleting a folder moves its tabs to its parent, none close");
  [model deleteFolder:a];
  Check(![yt.folderID length] && yt.pinned && [work pinnedTabsInFolder:nil].count >= 3,
        @"folders: deleting a top-level folder leaves its tabs as loose pinned tabs");

  XNFolder* root = [model createFolderNamed:@"Root" parent:nil];
  XNFolder* deep = root;
  for (int i = 0; i < 66; ++i) deep = [model createFolderNamed:@"Nested" parent:deep];
  Check([work depthOfFolder:deep] == 66 && ![model moveFolder:root toParent:deep beforeFolder:nil] &&
            [work.pinnedRowItems containsObject:deep],
        @"folders: a deeply nested destination cannot turn its ancestor into a cycle");
  root.parentID = @"missing";
  Check([work.pinnedRowItems containsObject:root], @"folders: missing parents become roots");
}

void TestFoldersView(void) {
  Note(@"scenario: folder rows (create, rename, nest, indent, expand / collapse, keyboard, accessibility)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.store.space;
  XNTab* github = TabTitled(work, @"imputnet");
  XNTab* figma = TabTitled(work, @"Figma");
  XNTab* hn = TabTitled(work, @"Hacker");

  XNFolder* f = [sb createFolderWithTabs:@[ figma ] parent:nil];
  Layout(w);
  XNSidebarFolderRow* row = RowForFolder(c, f);
  Check(f && row && sb.renamingFolder == f && row.renameField && [row.renameField.stringValue isEqualToString:@"New Folder"],
        @"folder: a new folder starts with its name in edit");
  Check([FolderTabNames(work, f) isEqualToString:@"Figma"] && figma.pinned,
        @"folder: the tab is in the new folder");
  // Type a name and press Return in the field editor.
  row.renameField.stringValue = @"Design";
  KeyPress(w, @"\r", 36);
  Layout(w);
  Check([f.name isEqualToString:@"Design"] && sb.renamingFolder == nil && !RowForFolder(c, f).renameField &&
            [RowForFolder(c, f).title isEqualToString:@"Design"],
        @"folder: Return commits the new name");
  // Esc cancels.
  row = RowForFolder(c, f);
  [row beginRename];
  row.renameField.stringValue = @"Nope";
  KeyPress(w, @"\x1b", 53);
  Layout(w);
  Check([f.name isEqualToString:@"Design"] && !RowForFolder(c, f).renameField, @"folder: Esc cancels the rename");

  // Rows: folder above its child, child indented.
  row = RowForFolder(c, f);
  XNSidebarTabRow* child = RowForTab(c, figma);
  XNSidebarTabRow* loose = RowForTab(c, github);
  Check(row && child && loose && CenterInWindow(row).y > CenterInWindow(child).y &&
            CenterInWindow(child).y > CenterInWindow(loose).y && row.depth == 0 && child.depth == 1 && loose.depth == 0,
        @"folder: pinned rows are folder, its tabs, then loose pinned tabs");
  XNBoxView* childIcon = nil;
  XNBoxView* looseIcon = nil;
  for (NSView* v in child.subviews) {
    if ([v isKindOfClass:XNBoxView.class] && NSWidth(v.frame) == 16 && NSHeight(v.frame) == 16) childIcon = (XNBoxView*)v;
  }
  for (NSView* v in loose.subviews) {
    if ([v isKindOfClass:XNBoxView.class] && NSWidth(v.frame) == 16 && NSHeight(v.frame) == 16) looseIcon = (XNBoxView*)v;
  }
  Check(childIcon && looseIcon && NSMinX(childIcon.frame) - NSMinX(looseIcon.frame) >= 13,
        @"folder: a tab in a folder is indented");

  // Click toggles.
  Check(row.expanded && ((XNFolder*)row.folder).collapsed == NO, @"folder: starts open");
  Click(row);
  Spin(0.3);
  Layout(w);
  Check(f.collapsed && !RowForFolder(c, f).expanded && RowForTab(c, figma) == nil && RowForTab(c, github) != nil,
        @"folder: a click closes it (its tabs leave the list)");
  Click(RowForFolder(c, f));
  Spin(0.3);
  Layout(w);
  Check(!f.collapsed && RowForFolder(c, f).expanded && RowForTab(c, figma) != nil, @"folder: a click opens it again");

  // Nested folders via the folder menu.
  NSMenu* fm = [sb contextMenuForFolder:f];
  Check([MenuTitles(fm) isEqualToArray:@[ @"Rename", @"New Subfolder", @"-", @"Delete Folder" ]],
        @"folder menu: Rename / New Subfolder / Delete Folder");
  NSMenuItem* sub = MenuItemTitled(fm, @"New Subfolder");
  [NSApp sendAction:sub.action to:sub.target from:sub];
  Layout(w);
  XNFolder* s = [work childFoldersOf:f].firstObject;
  Check(s && sb.renamingFolder == s && [RowForFolder(c, s) depth] == 1, @"folder menu: New Subfolder nests it and renames it");
  [RowForFolder(c, s) endRenameCommitting:YES];
  [model moveTabs:@[ hn ] toFolder:s beforeTab:nil];
  Layout(w);
  Check(RowForTab(c, hn).depth == 2 && RowForFolder(c, s).depth == 1, @"folder: indentation follows the nesting");
  Check(CenterInWindow(RowForFolder(c, f)).y > CenterInWindow(RowForFolder(c, s)).y &&
            CenterInWindow(RowForFolder(c, s)).y > CenterInWindow(RowForTab(c, hn)).y,
        @"folder: nested folder row sits under its parent, above its own tabs");

  // Accessibility: outline rows with level and state.
  row = RowForFolder(c, f);
  Check([row.accessibilityRole isEqualToString:NSAccessibilityRowRole] &&
            [row.accessibilitySubrole isEqualToString:NSAccessibilityOutlineRowSubrole] &&
            row.isAccessibilityExpanded && row.accessibilityDisclosureLevel == 0 &&
            [row.accessibilityLabel isEqualToString:@"Design"] &&
            RowForFolder(c, s).accessibilityDisclosureLevel == 1 &&
            RowForTab(c, hn).accessibilityDisclosureLevel == 2 &&
            [row.accessibilityValue isEqualToString:@"expanded"] && row.isAccessibilityElement,
        @"folder: VoiceOver outline row with label, level and expanded state");
  [row accessibilityPerformPress];
  Layout(w);
  Check(f.collapsed && !RowForFolder(c, f).isAccessibilityExpanded &&
            [RowForFolder(c, f).accessibilityValue isEqualToString:@"collapsed"],
        @"folder: VoiceOver press toggles and reports collapsed");
  [model setFolder:f collapsed:NO];
  Layout(w);

  // Keyboard: Down onto the folder, Left closes, Right opens, Return toggles.
  [sb focusKeyboard];
  Layout(w);
  [sb focusKeyboardOnFolder:f];
  Check(sb.keyboardFocusedFolder == f && [sb showsKeyboardFocusRingForFolder:f], @"folder: keyboard focus ring on a folder row");
  KeyPress(w, @"", 123);  // Left.
  Layout(w);
  Check(f.collapsed, @"folder: Left arrow closes the focused folder");
  KeyPress(w, @"", 124);  // Right.
  Layout(w);
  Check(!f.collapsed, @"folder: Right arrow opens it");
  KeyPress(w, @"\r", 36);
  Layout(w);
  Check(f.collapsed, @"folder: Return toggles it");
  KeyPress(w, @"\r", 36);
  Layout(w);
  KeyPress(w, @"", 125);  // Down: onto the first child.
  Check(sb.keyboardFocusedFolder == s, @"folder: Down moves on to its first row (the subfolder)");
  KeyPress(w, @"", 125);  // Down: onto the subfolder's tab.
  Check(sb.keyboardFocusedTab == hn, @"folder: Down moves on to a tab in the folder");
  KeyPress(w, @"", 123);  // Left from a child: its folder.
  Check(sb.keyboardFocusedFolder == s, @"folder: Left on a tab in a folder jumps to the folder");
  [w makeFirstResponder:nil];

  // Delete asks (contents), moves them up, closes nothing.
  __block int asked = 0;
  sb.folderDeleteConfirmation = ^BOOL(XNFolder* folder) {
    asked++;
    return NO;
  };
  [sb deleteFolder:s];
  Check(asked == 1 && [work.folders containsObject:s], @"folder: Delete asks when it has contents; No keeps it");
  sb.folderDeleteConfirmation = ^BOOL(XNFolder*) {
    asked++;
    return YES;
  };
  [sb deleteFolder:s];
  Layout(w);
  Check(asked == 2 && ![work.folders containsObject:s] && [hn.folderID isEqualToString:f.identifier] && hn.pinned &&
            RowForTab(c, hn).depth == 1,
        @"folder: Delete moves its tabs up into the parent folder");
  XNFolder* empty = [model createFolderNamed:@"Empty" parent:nil];
  Layout(w);
  [sb deleteFolder:empty];
  Check(asked == 2 && ![work.folders containsObject:empty], @"folder: an empty folder deletes without asking");
  sb.folderDeleteConfirmation = nil;

  Snapshot(w, @"folders-light", sb);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  Layout(w);
  Snapshot(w, @"folders-dark", sb);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  Layout(w);
  Dispose(c);
}

void TestFoldersMenus(void) {
  Note(@"scenario: space menu, tab menu folder items, empty-background right-click");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.store.space;
  XNTab* liquid = TabTitled(work, @"Liquid");
  XNTab* chromium = TabTitled(work, @"Chromium");
  XNTab* hn = TabTitled(work, @"Hacker");

  // Space menu layout.
  NSMenu* sm = [sb spaceMenu];
  Check([MenuTitles(sm) isEqualToArray:@[ @"Edit Space…", @"-", @"New Folder", @"-", @"Manage Spaces…", @"-", @"Delete Space" ]],
        @"space menu: Edit Space / New Folder / Manage Spaces / Delete Space");
  Check(MenuItemTitled(sm, @"Delete Space").enabled && !MenuItemTitled(sm, @"Set Profile") &&
            !MenuItemTitled(sm, @"Share Space") && !MenuItemTitled(sm, @"Live Folders") && !MenuItemTitled(sm, @"Export"),
        @"space menu: Delete enabled with several spaces; no Set Profile / Share / Live Folders / Export");

  // Edit Space… = the Customize popover (same as the footer button).
  {
    NSMenuItem* edit = MenuItemTitled(sm, @"Edit Space…");
    [NSApp sendAction:edit.action to:edit.target from:edit];
    Spin(0.3);
    Layout(w);
    Check(c.customizeOutsideDismissArmed, @"space menu: Edit Space… opens the Customize popover");
    [c customizeCurrentSpace];  // Toggles it closed.
    Spin(0.3);
    Check(!c.customizeOutsideDismissArmed, @"space menu: the popover closes again");
  }

  // New Folder: top-level folder in the pinned area, name in edit.
  {
    NSUInteger before = work.folders.count;
    NSMenuItem* nf = MenuItemTitled(sm, @"New Folder");
    [NSApp sendAction:nf.action to:nf.target from:nf];
    Layout(w);
    XNFolder* made = work.folders.lastObject;
    Check(work.folders.count == before + 1 && made && !made.parentID && sb.renamingFolder == made &&
              RowForFolder(c, made).renameField != nil,
          @"space menu: New Folder creates a pinned-area folder and starts renaming it");
    [RowForFolder(c, made) endRenameCommitting:NO];
    [model deleteFolder:made];
    Layout(w);
  }

  // Manage Spaces… = Settings on the pane that lists the Spaces.
  {
    XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
    [wc.window orderOut:nil];
    wc.animationsEnabled = NO;
    NSMenuItem* ms = MenuItemTitled(sm, @"Manage Spaces…");
    [NSApp sendAction:ms.action to:ms.target from:ms];
    Spin(0.3);
    Check(wc.window.isVisible && wc.currentSection == XNSettingsSectionSpaces &&
              [wc.currentPane.title isEqualToString:@"Appearance"],
          @"space menu: Manage Spaces… opens Settings on the Spaces (Appearance) pane");
    [wc.window orderOut:nil];
  }

  // Delete Space: one confirmation (Cancel default), then nothing changes on Cancel.
  {
    NSMenuItem* del = MenuItemTitled(sm, @"Delete Space");
    [NSApp sendAction:del.action to:del.target from:del];
    Spin(0.3);
    NSAlert* alert = c.deleteSpaceAlert;
      Check(alert && [alert.messageText containsString:work.name] && [alert.informativeText containsString:@"closed"] &&
              alert.buttons[0].hasDestructiveAction && [alert.buttons[1].keyEquivalent isEqualToString:@"\r"],
          @"space menu: Delete Space confirms first (names the space, tabs closed, Cancel default)");
    [w endSheet:alert.window returnCode:NSAlertSecondButtonReturn];
    Spin(0.4);
    Check(model.spaceList.spaces.count == 3 && c.deleteSpaceAlert == nil, @"space menu: Cancel keeps the space");
  }

  // Right-click on empty sidebar background: the space menu. Rows keep theirs.
  {
    NSRect list = RectInWindow(sb.tabListScrollView);
    XNSidebarTabRow* last = RowForTab(c, work.tabs.lastObject);
    NSPoint empty = NSMakePoint(NSMidX(list), NSMinY(RectInWindow(last)) - 40);
    Check(NSPointInRect(empty, RectInWindow(sb)), @"fixture: the empty point is inside the sidebar");
    NSMenu* bg = MenuAtPoint(w, empty);
    Check(bg && [MenuTitles(bg) isEqualToArray:MenuTitles([sb spaceMenu])],
          @"right-click on empty sidebar background shows the space menu");
    NSMenu* onRow = MenuAtPoint(w, CenterInWindow(RowForTab(c, hn)));
    Check(onRow && MenuItemTitled(onRow, @"Add to Folder") && !MenuItemTitled(onRow, @"Manage Spaces…"),
          @"right-click on a tab keeps the tab menu");
    NSMenu* onTile = MenuAtPoint(w, CenterInWindow(FavoriteTiles(c).firstObject));
    Check(onTile && MenuItemTitled(onTile, @"Open in New Tab"), @"right-click on a favorite keeps its menu");
    NSMenu* onHeader = MenuAtPoint(w, CenterInWindow(sb.spaceHeader));
    Check(onHeader && MenuItemTitled(onHeader, @"Edit Space…"), @"right-click on the space header shows the space menu");
  }

  // Tab menu: Add to Folder ▸ and New Folder with Tab.
  XNFolder* existing = [model createFolderNamed:@"Reading" parent:nil];
  XNFolder* nested = [model createFolderNamed:@"Later" parent:existing];
  Layout(w);
  NSMenu* tm = [sb contextMenuForTab:liquid];
  NSMenuItem* addTo = MenuItemTitled(tm, @"Add to Folder");
  NSMenuItem* newWith = MenuItemTitled(tm, @"New Folder with Tab");
  Check(addTo && addTo.submenu && newWith && [MenuTitles(addTo.submenu) isEqualToArray:@[ @"Reading", @"Later", @"-", @"New Folder" ]] &&
            addTo.submenu.itemArray[1].indentationLevel == 1,
        @"tab menu: Add to Folder lists every folder (nested indented) and New Folder; New Folder with Tab");
  NSMenuItem* intoReading = MenuItemTitled(addTo.submenu, @"Later");
  [NSApp sendAction:intoReading.action to:intoReading.target from:intoReading];
  Layout(w);
  Check(liquid.pinned && [liquid.folderID isEqualToString:nested.identifier], @"tab menu: Add to Folder moves (and pins) the tab");
  tm = [sb contextMenuForTab:liquid];
  Check(MenuItemTitled(tm, @"Remove from Folder") && MenuItemTitled(tm, @"Unpin Tab"), @"tab menu: a tab in a folder can leave it");
  NSMenuItem* rm = MenuItemTitled(tm, @"Remove from Folder");
  [NSApp sendAction:rm.action to:rm.target from:rm];
  Layout(w);
  Check(liquid.pinned && !liquid.folderID, @"tab menu: Remove from Folder leaves it pinned and loose");

  // New Folder with Tab.
  tm = [sb contextMenuForTab:hn];
  newWith = MenuItemTitled(tm, @"New Folder with Tab");
  NSUInteger folders = work.folders.count;
  [NSApp sendAction:newWith.action to:newWith.target from:newWith];
  Layout(w);
  XNFolder* made = work.folders.lastObject;
  Check(work.folders.count == folders + 1 && made && !made.parentID && hn.pinned &&
            [hn.folderID isEqualToString:made.identifier] && sb.renamingFolder == made,
        @"tab menu: New Folder with Tab makes a pinned-area folder, moves (pins) the tab, starts renaming");
  [RowForFolder(c, made) endRenameCommitting:NO];

  // Several selected tabs: wording and effect.
  [sb clickTab:chromium modifiers:0];
  XNTab* yt = TabTitled(work, @"YouTube");
  [sb clickTab:yt modifiers:NSEventModifierFlagShift];
  Layout(w);
  Check(sb.selectedTabs.count == 2, @"fixture: two tabs selected");
  tm = [sb contextMenuForTab:chromium];
  NSMenuItem* nw2 = MenuItemTitled(tm, @"New Folder with 2 Tabs");
  Check(nw2 && MenuItemTitled(tm, @"Close 2 Tabs") && !MenuItemTitled(tm, @"Duplicate"),
        @"tab menu: with two selected, New Folder with 2 Tabs / Close 2 Tabs");
  [NSApp sendAction:nw2.action to:nw2.target from:nw2];
  Layout(w);
  XNFolder* pair = work.folders.lastObject;
  Check(chromium.pinned && yt.pinned && [chromium.folderID isEqualToString:pair.identifier] &&
            [yt.folderID isEqualToString:pair.identifier] && sb.renamingFolder == pair &&
            sb.selectedTabs.count <= 1,
        @"tab menu: New Folder with 2 Tabs moves and pins both, starts renaming");
  [RowForFolder(c, pair) endRenameCommitting:NO];

  // A single tab outside the selection: the menu acts on that tab.
  [sb clickTab:liquid modifiers:0];
  tm = [sb contextMenuForTab:liquid];
  Check(MenuItemTitled(tm, @"New Folder with Tab") != nil, @"tab menu: one tab says Tab");

  // An open native menu may outlast a tab reorder or removal.
  XNTab* target = [model addNewTabWithURL:nil];
  NSMenu* pending = [sb contextMenuForTab:target];
  XNTab* neighbor = [model addNewTabWithURL:nil];
  [model moveTabAtIndex:work.tabs.count - 1 toIndex:work.tabs.count - 2];
  NSMenuItem* close = MenuItemTitled(pending, @"Close Tab");
  [NSApp sendAction:close.action to:close.target from:close];
  Check(![work.tabs containsObject:target] && [work.tabs containsObject:neighbor],
        @"tab menu: after a reorder Close Tab follows the original tab");
  NSArray* remaining = [work.tabs copy];
  NSMenuItem* others = MenuItemTitled(pending, @"Close Other Tabs");
  [NSApp sendAction:others.action to:others.target from:others];
  Check(others && [work.tabs isEqualToArray:remaining],
        @"tab menu: after a close the old menu cannot close the remaining tabs");

  // Private windows have no space menu.
  {
    XNBrowserWindowController* pc = MakeBrowser([XNMockEngine privateEngine]);
    Check([pc.sidebar spaceMenu] == nil, @"private window: no space menu");
    Dispose(pc);
  }
  // The last space cannot be deleted.
  {
    XNMockEngine* solo = [XNMockEngine emptyEngine];
    XNBrowserWindowController* sc = MakeBrowser(solo);
    NSMenuItem* del = MenuItemTitled([sc.sidebar spaceMenu], @"Delete Space");
    Check(del && !del.enabled, @"space menu: Delete Space is disabled for the last space");
    Dispose(sc);
  }
  Dispose(c);
}

void TestTabMultiSelect(void) {
  Note(@"scenario: multi-tab selection (click / shift / cmd / cmd+shift, Esc, close, collapsed folders)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.store.space;
  XNTab* github = TabTitled(work, @"imputnet");
  XNTab* figma = TabTitled(work, @"Figma");
  XNTab* liquid = TabTitled(work, @"Liquid");
  XNTab* chromium = TabTitled(work, @"Chromium");
  XNTab* hn = TabTitled(work, @"Hacker");
  XNTab* yt = TabTitled(work, @"YouTube");
  const NSEventModifierFlags kShift = NSEventModifierFlagShift, kCmd = NSEventModifierFlagCommand;
  auto sel = [&](NSArray<XNTab*>* expected) {
    NSArray<XNTab*>* got = sb.selectedTabs;
    if (got.count != expected.count) return NO;
    for (NSUInteger i = 0; i < got.count; ++i) {
      if (got[i] != expected[i]) return NO;
    }
    return YES;
  };
  auto marked = [&](NSArray<XNTab*>* expected) {
    for (XNTab* t in work.tabs) {
      XNSidebarTabRow* r = RowForTab(c, t);
      BOOL want = expected.count > 1 && [expected containsObject:t];
      if (r && r.multiSelected != want) return NO;
    }
    return YES;
  };

  // Plain click: one tab, the anchor.
  Click(RowForTab(c, liquid));
  Check(model.store.activeTab == liquid && sel(@[ liquid ]) && sb.selectionAnchor == liquid && marked(@[ liquid ]),
        @"select: a plain click selects (and opens) one tab and sets the anchor");

  // Shift: the whole range, rows in between included, nothing is opened.
  ClickRowWithFlags(c, hn, kShift);
  Check(sel(@[ liquid, chromium, hn ]) && marked(@[ liquid, chromium, hn ]) && model.store.activeTab == liquid &&
            sb.selectionAnchor == liquid,
        @"select: shift-click selects the range from the anchor, keeps the anchor and the open tab");
  // Shift again moves the far end (range replaced, anchor kept).
  ClickRowWithFlags(c, chromium, kShift);
  Check(sel(@[ liquid, chromium ]), @"select: shift-click again re-ranges from the same anchor");
  ClickRowWithFlags(c, figma, kShift);
  Check(sel(@[ figma, liquid ]) && sb.selectionAnchor == liquid, @"select: the range can go up across the pinned / unpinned divide");

  // Cmd toggles one row and moves the anchor.
  Click(RowForTab(c, liquid));
  ClickRowWithFlags(c, yt, kCmd);
  Check(sel(@[ liquid, yt ]) && sb.selectionAnchor == yt && model.store.activeTab == liquid, @"select: cmd-click adds one row and moves the anchor");
  ClickRowWithFlags(c, yt, kCmd);
  Check(sel(@[ liquid ]), @"select: cmd-click on a selected row removes it");
  ClickRowWithFlags(c, hn, kCmd);
  ClickRowWithFlags(c, github, kCmd);
  Check(sel(@[ github, liquid, hn ]) && sb.selectionAnchor == github, @"select: cmd-click selects non-adjacent rows in list order");

  // Cmd+Shift adds the anchor-to-row range.
  Click(RowForTab(c, liquid));
  ClickRowWithFlags(c, yt, kCmd);  // Anchor yt.
  ClickRowWithFlags(c, chromium, kCmd | kShift);
  Check(sel(@[ liquid, chromium, hn, yt ]) && sb.selectionAnchor == yt,
        @"select: cmd+shift-click adds the range from the anchor to the row");

  // Esc and plain click clear.
  [sb focusKeyboard];
  KeyPress(w, @"\x1b", 53);
  Layout(w);
  Check(sel(@[ model.store.activeTab ]) && marked(@[]) && sb.keyboardTarget, @"select: Esc clears it back to the open tab");
  [w makeFirstResponder:nil];
  ClickRowWithFlags(c, hn, kShift);
  Check(sb.selectedTabs.count >= 2, @"fixture: selection again");
  Click(RowForTab(c, yt));
  Check(sel(@[ yt ]) && model.store.activeTab == yt && marked(@[]), @"select: a plain click clears the selection to that one tab");

  // Selection draws clearly (accent fill + outline), light and dark.
  Click(RowForTab(c, liquid));
  ClickRowWithFlags(c, hn, kShift);
  XNSidebarTabRow* mid = RowForTab(c, chromium);
  Check(mid.multiSelected && mid.borderWidth >= 1 && mid.fillColor != nil && mid.isAccessibilitySelected,
        @"select: selected rows get a fill and an outline");
  Snapshot(w, @"multiselect-light", sb);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  Layout(w);
  Snapshot(w, @"multiselect-dark", sb);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  Layout(w);

  // Context menu and Cmd+W act on the selection.
  NSMenu* tm = [sb contextMenuForTab:chromium];
  Check(MenuItemTitled(tm, @"Close 3 Tabs") && MenuItemTitled(tm, @"New Folder with 3 Tabs"),
        @"select: the context menu acts on the selection (3 tabs)");
  NSUInteger count = work.tabs.count;
  [c closeTab:nil];
  Layout(w);
  Check(work.tabs.count == count - 3 && ![work.tabs containsObject:chromium] && ![work.tabs containsObject:hn] &&
            ![work.tabs containsObject:liquid] && sb.selectedTabs.count <= 1,
        @"select: Cmd+W (Close Tab) closes every selected tab");

  // Collapsed folder contents are skipped.
  XNFolder* f = [model createFolderNamed:@"Box" parent:nil];
  [model moveTabs:@[ figma ] toFolder:f beforeTab:nil];
  Layout(w);
  [model setFolder:f collapsed:YES];
  Layout(w);
  Click(RowForTab(c, github));
  ClickRowWithFlags(c, yt, kShift);
  NSArray<XNTab*>* got = sb.selectedTabs;
  Check(got.count == 2 && [got containsObject:github] && [got containsObject:yt] && ![got containsObject:figma],
        @"select: tabs inside a collapsed folder are not part of a range");
  [model setFolder:f collapsed:NO];
  Layout(w);
  Click(RowForTab(c, figma));
  ClickRowWithFlags(c, yt, kShift);
  NSArray<XNTab*>* open = sb.selectedTabs;
  Check(open.count == 3 && open[0] == figma && open[1] == github && open[2] == yt,
        @"select: an open folder's tabs are in the range, in visual order");
  Dispose(c);
}

void TestFoldersDrag(void) {
  Note(@"scenario: folder drag and drop (tabs and folders, cycles refused, selection drags together)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.store.space;
  XNTab* github = TabTitled(work, @"imputnet");
  XNTab* figma = TabTitled(work, @"Figma");
  XNTab* liquid = TabTitled(work, @"Liquid");
  XNTab* chromium = TabTitled(work, @"Chromium");
  XNTab* hn = TabTitled(work, @"Hacker");
  XNTab* yt = TabTitled(work, @"YouTube");

  XNFolder* f = [model createFolderNamed:@"F" parent:nil];
  [model moveTabs:@[ figma ] toFolder:f beforeTab:nil];
  Layout(w);

  // 1. An unpinned tab dropped on a folder row goes in (and is pinned).
  {
    XNSidebarFolderRow* fr = RowForFolder(c, f);
    StartDrag(c, liquid, CenterInWindow(fr));
    Spin(0.2);
    Layout(w);
    Check(sb.tabDragActive && fr.dropHighlighted && sb.tabDragTargetFolder == f, @"dnd: over a folder row it highlights as the target");
    MouseTo(w, NSEventTypeLeftMouseUp, CenterInWindow(fr));
    Spin(0.5);
    Layout(w);
    Check(liquid.pinned && [liquid.folderID isEqualToString:f.identifier] && [FolderTabNames(work, f) isEqualToString:@"Figma,Liquid"],
          @"dnd: dropping an unpinned tab onto a folder pins it into the folder");
  }
  // 2. A loose pinned tab dropped between the folder row and its first child lands first in the folder.
  {
    XNSidebarFolderRow* fr = RowForFolder(c, f);
    NSRect r = RectInWindow(fr);
    NSPoint gap = NSMakePoint(NSMidX(r) + 30, NSMinY(r) - 2);
    DragDrop(c, github, gap);
    Check([github.folderID isEqualToString:f.identifier] && [work pinnedTabsInFolder:f].firstObject == github,
          @"dnd: a gap inside a folder drops into that folder at that place");
  }
  // 3. Out of the folder: onto the unpinned part (unpins) and as a loose pinned tab.
  {
    XNSidebarTabRow* target = RowForTab(c, chromium);
    NSPoint below = GapBelow(target);
    DragDrop(c, liquid, below);
    Check(!liquid.pinned && !liquid.folderID, @"dnd: a tab dragged out of a folder to the unpinned list unpins it");
  }
  {
    // Drop below the last folder child at the left edge: the top level.
    XNSidebarTabRow* last = RowForTab(c, [work pinnedTabsInFolder:f].lastObject);
    NSRect r = RectInWindow(last);
    NSPoint pt = NSMakePoint(NSMinX(r) + 12, NSMinY(r) - 2);
    DragDrop(c, github, pt);
    Check(github.pinned && !github.folderID, @"dnd: dropping below a folder's last tab at the left edge makes it a loose pinned tab");
  }

  // 4. Folders: into another folder, back out, reorder.
  XNFolder* g = [model createFolderNamed:@"G" parent:nil];
  Layout(w);
  {
    XNSidebarFolderRow* gr = RowForFolder(c, g);
    XNSidebarFolderRow* fr = RowForFolder(c, f);
    NSPoint p = CenterInWindow(gr);
    MouseTo(w, NSEventTypeLeftMouseDown, p);
    for (int i = 1; i <= 6; ++i) {
      CGFloat t = i / 6.0;
      NSPoint q = CenterInWindow(fr);
      MouseTo(w, NSEventTypeLeftMouseDragged, NSMakePoint(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t));
      Spin(0.016);
    }
    Spin(0.2);
    Layout(w);
    Check(sb.folderDragActive && RowForFolder(c, f).dropHighlighted, @"dnd: a dragged folder highlights the folder it would go into");
    MouseTo(w, NSEventTypeLeftMouseUp, CenterInWindow(fr));
    Spin(0.5);
    Layout(w);
    Check([g.parentID isEqualToString:f.identifier] && [work depthOfFolder:g] == 1 && RowForFolder(c, g).depth == 1,
          @"dnd: dragging a folder onto a folder nests it");
  }
  // Cycle: F onto its own child G is refused.
  {
    XNSidebarFolderRow* gr = RowForFolder(c, g);
    XNSidebarFolderRow* fr = RowForFolder(c, f);
    NSPoint p = CenterInWindow(fr);
    MouseTo(w, NSEventTypeLeftMouseDown, p);
    NSPoint q = CenterInWindow(gr);
    for (int i = 1; i <= 6; ++i) {
      CGFloat t = i / 6.0;
      MouseTo(w, NSEventTypeLeftMouseDragged, NSMakePoint(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t));
      Spin(0.016);
    }
    Spin(0.2);
    Check(!RowForFolder(c, g).dropHighlighted && sb.tabDragTargetFolder != g, @"dnd: a folder cannot target its own subfolder");
    MouseTo(w, NSEventTypeLeftMouseUp, q);
    Spin(0.5);
    Layout(w);
    Check(!f.parentID && [g.parentID isEqualToString:f.identifier], @"dnd: the refused cycle changes nothing");
  }
  // Out again: G to the top level (gap above F).
  {
    XNSidebarFolderRow* gr = RowForFolder(c, g);
    XNSidebarFolderRow* fr = RowForFolder(c, f);
    NSRect r = RectInWindow(fr);
    NSPoint to = NSMakePoint(NSMinX(r) + 12, NSMaxY(r) + 2);
    NSPoint p = CenterInWindow(gr);
    MouseTo(w, NSEventTypeLeftMouseDown, p);
    for (int i = 1; i <= 6; ++i) {
      CGFloat t = i / 6.0;
      MouseTo(w, NSEventTypeLeftMouseDragged, NSMakePoint(p.x + (to.x - p.x) * t, p.y + (to.y - p.y) * t));
      Spin(0.016);
    }
    Spin(0.15);
    MouseTo(w, NSEventTypeLeftMouseUp, to);
    Spin(0.5);
    Layout(w);
    Check(!g.parentID && work.folders.firstObject == g, @"dnd: a folder dropped in a top-level gap leaves its parent and reorders");
  }

  // 5. A selection drags together.
  {
    [sb clickTab:chromium modifiers:0];
    [sb clickTab:yt modifiers:NSEventModifierFlagCommand];
    Layout(w);
    Check(sb.selectedTabs.count == 2, @"fixture: chromium + youtube selected");
    XNSidebarFolderRow* fr = RowForFolder(c, f);
    StartDrag(c, chromium, CenterInWindow(fr));
    Spin(0.2);
    MouseTo(w, NSEventTypeLeftMouseUp, CenterInWindow(fr));
    Spin(0.5);
    Layout(w);
    Check(chromium.pinned && yt.pinned && [chromium.folderID isEqualToString:f.identifier] &&
              [yt.folderID isEqualToString:f.identifier],
          @"dnd: dragging one of the selected tabs moves the whole selection into the folder");
  }
  (void)hn;
  Dispose(c);
}
