// The live window under the open command bar: the cases that
// TestCommandBarKeepsWindowLive leaves out. Included by xn_ui_tests.mm.

namespace {

// Opens the New Tab bar and returns it.
XNCommandBar* OpenBar(XNBrowserWindowController* c) {
  if (!c.commandBar) [c newTab:nil];
  Layout(c.window);
  Spin(0.3);
  return c.commandBar;
}

XNTab* OtherShownTab(XNBrowserWindowController* c, XNMockEngine* model) {
  for (XNTab* t in model.store.space.tabs) {
    if (t != model.store.activeTab && !t.isNewTabPage && RowForTab(c, t)) return t;
  }
  return nil;
}

}  // namespace

void TestCommandBarLiveSidebarParts(void) {
  Note(@"scenario: favorites, folders, Spaces and Customize work under the open command bar");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNFolder* folder = [model createFolderNamed:@"Live" parent:nil];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  const NSUInteger tabs = AllTabCount(model);

  XNSelectableBoxView* tile = FavoriteTiles(c).firstObject;
  XNTab* before = model.store.activeTab;
  Check(tile && OpenBar(c), @"live: a favorite tile, the bar is open");
  Click(tile);
  Check(c.commandBar == nil && model.store.activeTab != before && HighlightCount(FavoriteTiles(c)) == 1,
        @"live: one click opens the favorite and closes the bar");
  Spin(0.3);

  XNSidebarFolderRow* row = RowForFolder(c, folder);
  const BOOL collapsed = folder.collapsed;
  Check(row && OpenBar(c), @"live: a folder row, the bar is open");
  if (row) Click(RowForFolder(c, folder));
  Check(c.commandBar == nil && folder.collapsed != collapsed, @"live: one click toggles the folder and closes the bar");
  Spin(0.3);

  // Middle and right presses are not a dismissal.
  XNTab* other = OtherShownTab(c, model);
  XNCommandBar* bar = OpenBar(c);
  const NSPoint overRow = CenterInWindow(RowForTab(c, other));
  [c interceptEvent:MouseEvent(w, NSEventTypeOtherMouseDown, overRow)];
  Check(bar && c.commandBar == bar, @"live: a middle press keeps the bar");

  Click(c.sidebar.customizeButton);
  Spin(0.3);
  Check(c.commandBar == nil && c.customizePanel != nil, @"live: Customize opens and closes the bar");
  [c closeCustomizePanel];
  Spin(0.4);

  NSMutableArray<NSView*>* items = [NSMutableArray array];
  Collect(c.sidebar, NSClassFromString(@"XNSpaceItemView"), items);
  [items sortUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    return CenterInWindow(a).x < CenterInWindow(b).x ? NSOrderedAscending : NSOrderedDescending;
  }];
  const NSInteger space = model.spaceList.currentSpaceIndex;
  Check(items.count >= 2 && OpenBar(c), @"live: two Spaces, the bar is open");
  if (items.count >= 2) Click(items[space == 0 ? 1 : 0]);
  Spin(0.9);
  Check(c.commandBar == nil && model.spaceList.currentSpaceIndex != space,
        @"live: one click switches the Space and closes the bar");
  Check(AllTabCount(model) == tabs, @"live: none of it opened a tab");
  Dispose(c);
}

void TestCommandBarLivePeekWindowsTour(void) {
  Note(@"scenario: the open command bar with a peeking sidebar, a second window and the tour");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;

  // A press in another window is not this bar's.
  XNBrowserWindowController* c2 = MakeBrowser([XNMockEngine sampleEngine]);
  XNCommandBar* bar = OpenBar(c);
  Click(c2.sidebar.spaceHeader);
  Check(bar && c.commandBar == bar, @"live: a press in another window keeps the bar");
  [c interceptEvent:MouseEvent(c2.window, NSEventTypeLeftMouseDown, CenterInWindow(c2.sidebar))];
  Check(c.commandBar == bar, @"live: ... also when this window's controller sees it");
  Dispose(c2);
  [c dismissCommandBar];
  Spin(0.3);

  // The tour's callout: a press on it is its own.
  UseMemoryTourStore();
  XNTourController* tour = [XNTourController startTrack:XNTourTrackFull forHost:(id<XNTourHost>)c];
  bar = OpenBar(c);
  Check(tour.active && bar, @"live: the tour runs with the bar open");
  // The panel covers part of the callout; press the part beside it.
  const NSRect callout = [tour.callout convertRect:tour.callout.bounds toView:nil];
  const NSRect panel = [bar.panel convertRect:bar.panel.bounds toView:nil];
  const NSPoint beside = NSMakePoint((NSMinX(callout) + NSMinX(panel)) / 2, NSMidY(callout));
  NSView* hit = [w.contentView.superview hitTest:beside];
  Check(NSMinX(callout) + 20 < NSMinX(panel) && [hit isDescendantOf:tour.callout],
        @"live: the callout beside the panel takes the pointer");
  ClickAt(w, beside);
  Check(c.commandBar == bar && tour.active, @"live: a press on the tour's callout keeps the bar");
  [tour skip];
  [c dismissCommandBar];
  Spin(0.4);

  // A hidden sidebar still peeks, and its rows take one click.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(900, 400);
  [c toggleSidebar:nil];
  Spin(0.5);
  bar = OpenBar(c);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Layout(w);
  Check(c.sidebarPeeking && c.commandBar == bar, @"live: the sidebar peeks and the bar stays");
  XNTab* other = OtherShownTab(c, model);
  XNSidebarTabRow* row = other ? RowForTab(c, other) : nil;
  if (row) {
    XNBoxView.testPointerLocationInWindow = CenterInWindow(row);
    [c updatePeekFromPointer];
    Click(row);
  }
  Check(row && model.store.activeTab == other && c.commandBar == nil,
        @"live: one click on a peeking row selects the tab and closes the bar");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Dispose(c);
}
