// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Day-to-day self-test phases (settings plan section 7.1 / 7.2, phase T):
// what a person hits in a normal day that the older phases do not cover.
// Textually included by xn_selftest.mm inside its anonymous namespace, right
// before RunScenario(); uses that file's helpers. Headers: xn_selftest_day.h.
//
// Phases (`--xenon-selftest=<phase>`, runner: testdata/run_selftests.sh;
// names from docs/xenon-test-suite.md section 2.2):
//   default   tabs-extra spaces-extra nav pagefeat downloads window-extra
//             settings-persist-1 settings-persist-2 perf datasafety-kill-1
//             datasafety-kill-2 datasafety-corrupt datasafety-purge-1
//             datasafety-purge-2
//   opt-in    soak (30 min, --xenon-soak-minutes=N), tabs-crash (the real
//             chrome://crash; may leave a renderer crash report, which the
//             end-of-run "no new crash reports" check counts)
// The standalone suite carries `a11y`, `visual-a11y` and `golden`
// (standalone/xn_ui_tests_day.inc).
// Fixture routes (/day/...) come from testdata/xn_day_server.py.
//
// Determinism: every wait is a WaitFor() on a condition with a timeout; the
// fixed Spin()s only let a coalesced UI reload run (as the older phases do).
// Known gaps (features Xenon does not have yet) are DayGap(): they log
// "XENON-SELFTEST # GAP: ..." and do not fail, unless
// --xenon-selftest-strict-gaps is passed.

constexpr char kDayHttpsSwitch[] = "xenon-selftest-https-base";
constexpr char kDaySoakMinutesSwitch[] = "xenon-soak-minutes";
constexpr char kDayStrictGapsSwitch[] = "xenon-selftest-strict-gaps";

NSString* EvalJS(content::WebContents* contents, NSString* js);
NSString* CookieJar(Profile* profile);
bool WindowOnTestDisplay(NSWindow* w);
XNTab* OpenURLTab(Env& e, NSString* url, const char* needle);

int g_day_gaps = 0;

void DayGap(bool ok, NSString* name, NSString* reason) {
  if (ok || base::CommandLine::ForCurrentProcess()->HasSwitch(kDayStrictGapsSwitch)) {
    Check(ok, ok ? name : [name stringByAppendingFormat:@" [gap: %@]", reason]);
    return;
  }
  ++g_day_gaps;
  Note([NSString stringWithFormat:@"GAP: %@ -- %@", name, reason]);
}

NSString* DayURL(NSString* path) {
  std::string base = PageBase();
  if (base.empty()) {
    return nil;
  }
  return [@(base.c_str()) stringByAppendingString:path];
}

bool DayNeedsBase() {
  if (PageBase().empty()) {
    Check(false, @"day: pass --xenon-selftest-page-base (testdata/xn_day_server.py)");
    return false;
  }
  return true;
}

// Typed navigation of the active tab (debug URLs such as chrome://kill only
// work typed).
void DayTyped(TabStripModel* strip, const GURL& url) {
  content::NavigationController::LoadURLParams params(url);
  params.transition_type = ui::PAGE_TRANSITION_TYPED;
  strip->GetActiveWebContents()->GetController().LoadURLWithParams(params);
}

bool DayLoaded(TabStripModel* strip, std::string needle) {
  return WaitFor(^{
    return ActiveURL(strip).find(needle) != std::string::npos && ActiveDoneLoading(strip);
  }, 15);
}

int DayStripCountOf(TabStripModel* strip, NSString* title) {
  int n = 0;
  std::string want = base::SysNSStringToUTF8(title);
  for (int i = 0; i < strip->count(); ++i) {
    n += base::UTF16ToUTF8(strip->GetWebContentsAt(i)->GetTitle()) == want;
  }
  return n;
}

NSArray<NSString*>* DayMenuTitles(NSMenu* menu) {
  NSMutableArray* out = [NSMutableArray array];
  for (NSMenuItem* item in menu.itemArray) {
    if (!item.isSeparatorItem) [out addObject:item.title];
  }
  return out;
}

// Physical footprint (MB) of this browser process and every child process
// (renderers, GPU, utilities).
double DayFootprintMB() {
  std::vector<pid_t> pids(4096);
  int bytes = proc_listallpids(pids.data(), (int)(pids.size() * sizeof(pid_t)));
  int n = bytes > 0 ? std::min<int>(bytes, (int)pids.size()) : 0;
  const pid_t self = getpid();
  double total = 0;
  for (int i = 0; i < n; ++i) {
    pid_t pid = pids[i];
    if (pid <= 0) continue;
    bool mine = pid == self;
    if (!mine) {
      struct proc_bsdinfo info;
      if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) == (int)sizeof(info)) {
        mine = (pid_t)info.pbi_ppid == self;
      }
    }
    if (!mine) continue;
    rusage_info_v2 ri;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t*)&ri) == 0) {
      total += ri.ri_phys_footprint / 1048576.0;
    }
  }
  return total;
}

// "XENON-PERF <key> <value> <threshold>" (threshold 0: recorded only); the
// runner turns these into docs/xenon-verify/perf-<date>.md.
void DayPerf(NSString* key, double value, double threshold, NSString* unit) {
  fprintf(stderr, "XENON-PERF %s %.1f %.1f %s\n", key.UTF8String, value, threshold, unit.UTF8String);
  fflush(stderr);
  if (threshold > 0) {
    Check(value >= 0 && value <= threshold,
          [NSString stringWithFormat:@"perf: %@ = %.0f %@ (max %.0f)", key, value, unit, threshold]);
  }
}

// Shows Space |index| through the sidebar and waits until the group shows it;
// follows the shown window. Returns the time to the switch in ms (-1: timeout).
double DaySwitchTo(Env& e, NSInteger index) {
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  if (index < 0 || index >= (NSInteger)e.model.spaceList.spaces.count) return -1;
  const NSInteger target = e.model.spaceList.spaces[index].identifier;
  double t0 = NowS();
  [e.c.sidebar animateToSpaceAtIndex:index];
  bool ok = WaitFor(^{
    return group ? (group.shownSpaceID == target && !group.swapping)
                 : true;
  }, 20);
  double ms = (NowS() - t0) * 1000;
  if (group) FollowGroup(e, group);
  return ok && e.model.spaceID == target ? ms : -1;
}

bool DayAddSpace(Env& e, NSString* name) {
  [e.model addSpaceNamed:name emoji:@"🧭"];
  return FollowNewSpace(e, name);
}

#pragma mark tabs-extra

void RunDayTabs() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: tabs-extra (reopen, duplicate, close others / right, context menu, sad tab, tab search)");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  OpenPage(e, @"DayA", @"white");
  OpenPage(e, @"DayB", @"honeydew");
  OpenPage(e, @"DayC", @"lavender");
  // The blank first tab is not needed.
  for (int i = strip->count() - 1; i >= 0; --i) {
    if (IsBlankTab(strip->GetWebContentsAt(i))) strip->CloseWebContentsAt(i, TabCloseTypes::CLOSE_NONE);
  }
  Spin(0.3);
  Check(strip->count() == 3 && model.store.space.tabs.count == 3,
        [NSString stringWithFormat:@"tabs: fixture DayA, DayB, DayC (%@)", SidebarTitles(model.store.space)]);

  // Reopen closed tab (Cmd+Shift+T).
  XNTab* c3 = TabTitled(model.store.space, @"DayC");
  [model closeTabAtIndex:(NSInteger)[model.store.space.tabs indexOfObjectIdenticalTo:c3]];
  WaitFor(^{ return strip->count() == 2; }, 5);
  Check(!TabTitled(model.store.space, @"DayC"), @"tabs: DayC closed (row gone)");
  chrome::ExecuteCommand(b, IDC_RESTORE_TAB);
  bool back = WaitFor(^{ return DayStripCountOf(strip, @"DayC") == 1 && ActiveDoneLoading(strip); }, 10);
  Spin(0.3);
  Check(back && TabTitled(model.store.space, @"DayC") != nil && strip->count() == 3 &&
            model.store.space.tabs.count == 3,
        @"tabs: Reopen Closed Tab (IDC_RESTORE_TAB) brings DayC back as a sidebar row");
  Check([model.store.activeTab.title isEqualToString:@"DayC"], @"tabs: the reopened tab is active");

  // Duplicate: Chromium's command and the sidebar menu.
  chrome::ExecuteCommand(b, IDC_DUPLICATE_TAB);
  WaitFor(^{ return DayStripCountOf(strip, @"DayC") == 2; }, 10);
  Spin(0.3);
  Check(DayStripCountOf(strip, @"DayC") == 2 && model.store.space.tabs.count == 4,
        [NSString stringWithFormat:@"tabs: IDC_DUPLICATE_TAB duplicates into the sidebar (%@)",
                                   SidebarTitles(model.store.space)]);
  NSInteger aIndex = (NSInteger)[model.store.space.tabs indexOfObjectIdenticalTo:TabTitled(model.store.space, @"DayA")];
  PerformMenuItem([e.c.sidebar contextMenuForTabAtIndex:aIndex], @"Duplicate");
  WaitFor(^{ return DayStripCountOf(strip, @"DayA") == 2; }, 10);
  Spin(0.3);
  Check(DayStripCountOf(strip, @"DayA") == 2 && model.store.space.tabs.count == 5 &&
            TabRows(e.c).count == 5,
        @"tabs: sidebar menu Duplicate adds a row and a real tab");

  // Context menu contents (unpinned, pinned, favorite).
  NSArray* want = @[ @"New Tab Below", @"Pin Tab", @"Duplicate", @"Add to Favorites",
                     @"Add to Folder", @"New Folder with Tab", @"Move Up", @"Move Down",
                     @"Close Tab", @"Close Other Tabs", @"Close Tabs Below" ];
  NSArray* got = DayMenuTitles([e.c.sidebar contextMenuForTabAtIndex:0]);
  Check([got isEqualToArray:want],
        [NSString stringWithFormat:@"context menu: unpinned tab items (%@)", [got componentsJoinedByString:@", "]]);
  Check([got containsObject:@"Close Tabs Below"], @"context menu: Close Tabs Below");
  PinTab(e, model.store.space.tabs[0]);
  NSArray* pinnedMenu = DayMenuTitles([e.c.sidebar contextMenuForTabAtIndex:0]);
  Check([pinnedMenu containsObject:@"Unpin Tab"] && ![pinnedMenu containsObject:@"Pin Tab"],
        @"context menu: a pinned tab offers Unpin Tab");
  [model togglePinAtIndex:0];
  Spin(0.2);
  XNTab* fav = TabTitled(model.store.space, @"DayB");
  if ([model addTabToFavorites:fav atIndex:-1]) {
    Spin(0.3);
    NSArray* favMenu = DayMenuTitles([e.c.sidebar contextMenuForFavorite:model.store.favorites.firstObject]);
    Check([favMenu containsObject:@"Remove from Favorites"],
          [NSString stringWithFormat:@"context menu: favorite items (%@)", [favMenu componentsJoinedByString:@", "]]);
    [model removeFavorite:model.store.favorites.firstObject];
    Spin(0.3);
  } else {
    Check(false, @"context menu: DayB could be made a favorite");
  }

  // Close tabs to the right (Chromium's tab strip command) follows into the
  // sidebar.
  const int keep = 2;
  strip->ActivateTabAt(0);
  Spin(0.2);
  strip->ExecuteContextMenuCommand(keep - 1, TabStripModel::CommandCloseTabsToRight);
  WaitFor(^{ return strip->count() == keep; }, 10);
  Spin(0.3);
  Check(strip->count() == keep && model.store.space.tabs.count == (NSUInteger)keep &&
            TabRows(e.c).count == (NSUInteger)keep,
        [NSString stringWithFormat:@"tabs: Close Tabs to the Right leaves %d rows (%@)", keep,
                                   SidebarTitles(model.store.space)]);
  // Close Other Tabs (sidebar menu).
  OpenPage(e, @"DayD", @"mistyrose");
  PerformMenuItem([e.c.sidebar contextMenuForTabAtIndex:0], @"Close Other Tabs");
  WaitFor(^{ return strip->count() == 1; }, 10);
  Spin(0.3);
  Check(strip->count() == 1 && model.store.space.tabs.count == 1 && TabRows(e.c).count == 1,
        @"tabs: Close Other Tabs leaves one row and one tab");

  // Sad tab: the renderer dies (chrome://kill); the row stays, reload heals.
  OpenPage(e, @"DayCrash", @"wheat");
  content::WebContents* victim = strip->GetActiveWebContents();
  const NSUInteger rowsBefore = model.store.space.tabs.count;
  DayTyped(strip, GURL("chrome://kill"));
  bool crashed = WaitFor(^{ return victim->IsCrashed(); }, 15);
  Spin(0.5);
  Check(crashed, @"sad tab: chrome://kill kills the renderer (WebContents crashed)");
  Check(model.store.space.tabs.count == rowsBefore && model.store.activeTab != nil &&
            strip->GetActiveWebContents() == victim,
        @"sad tab: the row stays and stays selected");
  Check(e.c.window.visible && TabRows(e.c).count == rowsBefore, @"sad tab: the window and sidebar survive");
  chrome::ExecuteCommand(b, IDC_RELOAD);
  bool healed = WaitFor(^{ return !victim->IsCrashed() && !victim->IsLoading(); }, 15);
  Check(healed, @"sad tab: Reload brings the page back");

  // Tab search (Cmd+Shift+A): finds an open tab and switches to it. The
  // Chromium command bar offers "Switch to Tab" for the open tabs whose URL its
  // autocomplete knows (history), so the tab is a fixture page on the test
  // server (a data: URL never reaches history), searched by its URL.
  const std::string tabSearchBase = PageBase();
  Check(!tabSearchBase.empty(), @"tab search: page base given");
  if (!tabSearchBase.empty()) {
    NSString* needleURL = [base::SysUTF8ToNSString(tabSearchBase) stringByAppendingString:@"xn-blue.html"];
    NSString* otherURL = [base::SysUTF8ToNSString(tabSearchBase) stringByAppendingString:@"xn-red.html"];
    OpenURLTab(e, needleURL, "xn-blue.html");
    OpenURLTab(e, otherURL, "xn-red.html");
    Spin(1.0);  // History records the visits.
    PressKey(e.c.window, @"A", 0, kCmd | kShift);
    WaitFor(^{ return e.c.commandBar != nil; }, 5);
    XNCommandBar* bar = e.c.commandBar;
    Check(bar != nil, @"tab search: Cmd+Shift+A opens the command bar");
    if (bar) {
      bar.queryText = @"xn-blue";
      __block NSInteger hit = -1;
      WaitFor(^{
        NSArray<XNSuggestion*>* list = bar.suggestions;
        for (NSUInteger i = 0; i < list.count; ++i) {
          if (list[i].kind == XNSuggestionKindSwitchTab && [list[i].tab.title isEqualToString:@"xn-blue.html"]) {
            hit = (NSInteger)i;
            return true;
          }
        }
        return false;
      }, 10);
      Check(hit >= 0, [NSString stringWithFormat:@"tab search: 'xn-blue' offers its open tab (%@)", RowsDescription(e.c)]);
      if (hit >= 0) {
        [bar activateSuggestionAtIndex:hit];
        WaitFor(^{ return ActiveTitle(strip) == "xn-blue.html"; }, 5);
      }
      Check(ActiveTitle(strip) == "xn-blue.html" && DayStripCountOf(strip, @"xn-blue.html") == 1,
            @"tab search: choosing it switches to that tab (no new tab)");
      if (e.c.commandBar) [e.c dismissCommandBar];
    }
  }
  ResetXenon(e);
}

// Opt-in: the real chrome://crash (a renderer CHECK). Not in the default run:
// macOS may write a "Xenon Helper (Renderer)" crash report, which the shared
// end-of-run check counts as a failure.
void RunDayCrash() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: tabs-crash (chrome://crash)");
  ResetXenon(e);
  OpenPage(e, @"DayCrash2", @"wheat");
  content::WebContents* victim = e.strip->GetActiveWebContents();
  DayTyped(e.strip, GURL("chrome://crash"));
  bool crashed = WaitFor(^{ return victim->IsCrashed(); }, 15);
  Check(crashed, @"crash: chrome://crash crashes the renderer");
  Check(e.model.store.space.tabs.count >= 1 && e.c.window.visible, @"crash: row and window survive");
  chrome::ExecuteCommand(e.b, IDC_RELOAD);
  Check(WaitFor(^{ return !victim->IsCrashed() && !victim->IsLoading(); }, 15), @"crash: reload heals");
  ResetXenon(e);
}

#pragma mark spaces-extra

void RunDaySpaces() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: spaces-extra (create, rename, switch by shortcut and menu, sidebar visibility, delete)");
  ResetXenon(e);
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  Check(DayAddSpace(e, @"DayTwo"), @"spaces: New Space DayTwo is shown (own profile)");
  Check(DayAddSpace(e, @"DayThree"), @"spaces: New Space DayThree is shown");
  Check(e.model.spaceList.spaces.count == 3 && registry.spaces.count == 3,
        [NSString stringWithFormat:@"spaces: three Spaces (%@)", RegistrySummary()]);
  // Rename: the sidebar header, the model and the registry (local state).
  [e.model renameSpace:e.model.store.space to:@"DayRenamed"];
  Spin(0.3);
  Check([e.model.store.space.name isEqualToString:@"DayRenamed"] && RegisteredSpaceNamed(@"DayRenamed") &&
            !RegisteredSpaceNamed(@"DayThree"),
        @"spaces: rename reaches the model and the Space registry");
  Check(g_browser_process->local_state()->GetString(xenon::xprefs::kSpaces).find("DayRenamed") !=
            std::string::npos,
        @"spaces: the new name is in local state (xenon.spaces)");
  {
    // Reorder Spaces (phase G): the last Space moves left, then back.
    XNSpace* last = e.model.spaceList.spaces.lastObject;
    Check([e.model canMoveSpace:last by:-1], @"spaces: the last Space can move left");
    [e.model moveSpace:last toIndex:0];
    Check(e.model.spaceList.spaces.firstObject == last, @"spaces: reorder moves the Space in the model");
    [e.model moveSpace:last toIndex:(NSInteger)e.model.spaceList.spaces.count - 1];
  }

  // Switch by keyboard shortcut: Ctrl+1 (Select Space 1).
  {
    XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
    const NSInteger first = e.model.spaceList.spaces[0].identifier;
    NSEvent* key = ShortcutKey(e.c.window, kCtrl, @"1", 18);
    if (![e.c interceptEvent:key]) {
      [e.c.window performKeyEquivalent:key];
    }
    bool ok = WaitFor(^{ return group.shownSpaceID == first && !group.swapping; }, 10);
    FollowGroup(e, group);
    Check(ok && e.model.spaceID == first, @"spaces: Ctrl+1 switches to the first Space");
  }
  // Switch by menu: Spaces > Next Space.
  {
    XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
    const NSInteger second = e.model.spaceList.spaces[1].identifier;
    NSMenuItem* next = nil;
    for (NSMenuItem* top in NSApp.mainMenu.itemArray) {
      if ([top.title isEqualToString:@"Spaces"]) next = MenuItemTitled(top.submenu, @"Next Space");
    }
    Check(next != nil, @"spaces: Spaces > Next Space exists");
    if (next) {
      // Nil-targeted in the menu; the test app is never key, so the item is
      // sent to this window's controller (what the key window would be).
      [NSApp sendAction:next.action to:e.c from:next];
    }
    bool ok = WaitFor(^{ return group.shownSpaceID == second && !group.swapping; }, 10);
    FollowGroup(e, group);
    Check(ok && e.model.spaceID == second, @"spaces: Spaces > Next Space switches to the second Space");
  }
  // Sidebar visibility is window state: hidden in one Space, hidden in
  // every Space.
  [e.c toggleSidebar:nil];
  WaitFor(^{ return !e.c.sidebarVisible; }, 5);
  Check(!e.c.sidebarVisible, @"spaces: hiding the sidebar hides it here");
  for (NSInteger i = 0; i < (NSInteger)e.model.spaceList.spaces.count; ++i) {
    double ms = DaySwitchTo(e, i);
    Spin(0.2);
    Check(ms >= 0 && !e.c.sidebarVisible && !e.c.shellState.sidebarVisible,
          [NSString stringWithFormat:@"spaces: sidebar still hidden in Space %ld (%@)", (long)i + 1,
                                     e.model.store.space.name]);
  }
  [e.c toggleSidebar:nil];
  WaitFor(^{ return (bool)e.c.sidebarVisible; }, 5);
  DaySwitchTo(e, 0);
  Check(e.c.sidebarVisible, @"spaces: shown again, shown in the first Space too");
  // Delete (model path; the confirm sheet is covered by spaces-2 / delspace).
  XNSpace* doomed = SpaceNamed(e.model, @"DayRenamed");
  Check(doomed && [e.model canDeleteSpace:doomed], @"spaces: DayRenamed can be deleted");
  if (doomed) {
    [e.model deleteSpace:doomed];
    WaitFor(^{ return registry.spaces.count == 2; }, 15);
    Spin(0.5);
    Check(registry.spaces.count == 2 && !SpaceNamed(e.model, @"DayRenamed"),
          @"spaces: deleted Space is gone from the registry and the switcher");
  }
  ResetXenon(e);
}

#pragma mark nav

void RunDayNav() {
  Env e;
  if (!MakeEnv(&e) || !DayNeedsBase()) return;
  Note(@"scenario: nav (keyboard back / forward, stop, error page, redirects, target=_blank, window.open, HTTPS warning)");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  // Back / forward through Chromium's commands (Cmd+[ / Cmd+]).
  [model navigateActiveTabTo:DayURL(@"day/landed.html?p=1")];
  DayLoaded(strip, "p=1");
  [model navigateActiveTabTo:DayURL(@"day/landed.html?p=2")];
  DayLoaded(strip, "p=2");
  chrome::ExecuteCommand(b, IDC_BACK);
  Check(DayLoaded(strip, "p=1") && model.store.activeTab.canGoForward, @"nav: IDC_BACK goes back, forward enabled");
  chrome::ExecuteCommand(b, IDC_FORWARD);
  Check(DayLoaded(strip, "p=2"), @"nav: IDC_FORWARD goes forward");

  // Stop: a page that keeps loading (/slow.html, 5 s of scripts).
  [model navigateActiveTabTo:DayURL(@"slow.html?day=stop")];
  content::WebContents* wc = strip->GetActiveWebContents();
  bool started = WaitFor(^{ return wc->IsLoading() && model.store.activeTab.loading; }, 10);
  Check(started, @"nav: slow page is loading (row shows loading)");
  chrome::ExecuteCommand(b, IDC_STOP);
  bool stopped = WaitFor(^{ return !wc->IsLoading() && !model.store.activeTab.loading; }, 3);
  Check(stopped, @"nav: IDC_STOP stops it within 3 s (model and row stop loading)");

  // Error page: nothing listens on port 1.
  [model navigateActiveTabTo:@"http://127.0.0.1:1/day-offline"];
  bool err = WaitFor(^{
    content::NavigationEntry* entry = wc->GetController().GetLastCommittedEntry();
    return entry && entry->GetPageType() == content::PAGE_TYPE_ERROR && !wc->IsLoading();
  }, 15);
  Spin(0.3);
  Check(err, @"nav: unreachable host commits an error page");
  Check([model.store.activeTab.url containsString:@"127.0.0.1:1"] && TabRows(e.c).count == (NSUInteger)strip->count(),
        [NSString stringWithFormat:@"nav: the row keeps the failed URL (%@)", model.store.activeTab.url]);
  Check(model.store.activeTab.canGoBack, @"nav: back is possible from the error page");

  // Redirects: three 302s land on one history entry.
  [model navigateActiveTabTo:DayURL(@"day/landed.html?p=pre")];
  DayLoaded(strip, "p=pre");
  const int entries = wc->GetController().GetEntryCount();
  [model navigateActiveTabTo:DayURL(@"day/redirect?n=3")];
  bool landed = DayLoaded(strip, "landed.html?from=redirect");
  Check(landed && ActiveTitle(strip) == "Landed", @"nav: a 3-hop redirect chain lands on the final page");
  Check(wc->GetController().GetEntryCount() == entries + 1,
        [NSString stringWithFormat:@"nav: redirects add one history entry (%d -> %d)", entries,
                                   wc->GetController().GetEntryCount()]);
  Check([model.store.activeTab.url containsString:@"from=redirect"], @"nav: the row shows the final URL");

  // target=_blank: a new tab in this Space, the opener stays.
  [model navigateActiveTabTo:DayURL(@"day/links.html")];
  DayLoaded(strip, "links.html");
  const int before = strip->count();
  const size_t browsers = GetAllBrowserWindowInterfaces().size();
  RunJS(strip->GetActiveWebContents(), @"document.getElementById('blank').click()", true);
  bool opened = WaitFor(^{ return strip->count() == before + 1; }, 10);
  WaitFor(^{ return ActiveURL(strip).find("via=blank") != std::string::npos && ActiveDoneLoading(strip); }, 10);
  Spin(0.3);
  Check(opened && model.store.space.tabs.count == (NSUInteger)strip->count(),
        @"nav: a target=_blank link opens a new tab with a sidebar row");
  Check(GetAllBrowserWindowInterfaces().size() == browsers, @"nav: target=_blank opens no window");
  // window.open without features: a tab too (popups with features are
  // covered by the `full` phase's popup scenario).
  strip->ActivateTabAt(strip->GetIndexOfWebContents(wc));
  Spin(0.2);
  const int before2 = strip->count();
  RunJS(wc, [NSString stringWithFormat:@"window.open('%@')", DayURL(@"day/landed.html?via=open")], true);
  bool opened2 = WaitFor(^{ return strip->count() == before2 + 1; }, 10);
  Spin(0.3);
  Check(opened2 && GetAllBrowserWindowInterfaces().size() == browsers &&
            model.store.space.tabs.count == (NSUInteger)strip->count(),
        @"nav: window.open(url) opens a tab (row), not a window");

  // HTTPS warning: a self-signed local server (the runner makes one when
  // openssl is available).
  std::string https = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kDayHttpsSwitch);
  if (https.empty()) {
    Note(@"nav: HTTPS warning skipped (no --xenon-selftest-https-base)");
  } else {
    [model navigateActiveTabTo:[@(https.c_str()) stringByAppendingString:@"day/landed.html?tls=1"]];
    content::WebContents* active = strip->GetActiveWebContents();
    bool warned = WaitFor(^{
      content::NavigationEntry* entry = active->GetController().GetLastCommittedEntry();
      return entry && entry->GetPageType() == content::PAGE_TYPE_ERROR && !active->IsLoading();
    }, 15);
    Spin(0.5);
    Check(warned, @"https: a self-signed certificate shows the interstitial (error page)");
    Check(model.store.activeTab.securityState == XNSecurityStateDangerous,
          [NSString stringWithFormat:@"https: the omnibox shows the dangerous state (%ld)",
                                     (long)model.store.activeTab.securityState]);
    Check(ActiveTitle(strip) != "Landed", @"https: the page itself did not load");
  }
  ResetXenon(e);
}

#pragma mark pagefeat, downloads

void RunDayPage() {
  Env e;
  if (!MakeEnv(&e) || !DayNeedsBase()) return;
  Note(@"scenario: pagefeat (view source)");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  Note(@"page: find, zoom and permission prompts are covered by `find`, `settings` and `permissions`");

  // View source: a new tab with the view-source: URL, listed in the sidebar.
  [model navigateActiveTabTo:DayURL(@"day/landed.html?src=1")];
  DayLoaded(strip, "src=1");
  const int before = strip->count();
  chrome::ExecuteCommand(b, IDC_VIEW_SOURCE);
  bool src = WaitFor(^{
    for (int i = 0; i < strip->count(); ++i) {
      if (strip->GetWebContentsAt(i)->GetVisibleURL().spec().rfind("view-source:", 0) == 0) return true;
    }
    return false;
  }, 10);
  Spin(0.3);
  Check(src && strip->count() == before + 1, @"page: View Source opens a view-source: tab");
  Check(model.store.space.tabs.count == (NSUInteger)strip->count(), @"page: the view-source tab has a sidebar row");

  ResetXenon(e);
}

void RunDayDownloads() {
  Env e;
  if (!MakeEnv(&e) || !DayNeedsBase()) return;
  Note(@"scenario: downloads (start, pause, resume, complete)");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  BrowserWindowInterface* b = e.b;
  // Download: start, pause, resume, complete (2 MB served over ~6 s).
  Profile* profile = b->GetProfile();
  base::FilePath dir("/tmp/xenon-selftest-downloads-day");
  {
    base::ScopedAllowBlockingForTesting allow;
    base::DeletePathRecursively(dir);
    base::CreateDirectory(dir);
  }
  DownloadPrefs::FromBrowserContext(profile)->SetDownloadPath(dir);
  profile->GetPrefs()->SetBoolean(prefs::kPromptForDownload, false);
  [model navigateActiveTabTo:DayURL(@"day/slowdl.bin")];
  XNDownloadItem* (^find)(void) = ^XNDownloadItem*(void) {
    for (XNDownloadItem* d in model.store.downloads) {
      if ([d.fileName hasPrefix:@"slowdl"]) return d;
    }
    return nil;
  };
  bool going = WaitFor(^{ return find() && find().receivedBytes > 0 && find().state == XNDownloadStateInProgress; }, 15);
  Check(going, @"download: slowdl.bin starts (in progress, bytes arriving)");
  content::DownloadManager* dm = profile->GetDownloadManager();
  download::DownloadItem* item =
      find() ? dm->GetDownloadByGuid(base::SysNSStringToUTF8(find().identifier)) : nullptr;
  Check(item != nullptr, @"download: the model item maps to Chromium's DownloadItem (GUID)");
  if (item) {
    item->Pause();
    bool paused = WaitFor(^{ return (bool)find().paused; }, 5);
    Check(paused && item->IsPaused(), @"download: pause shows in the model (paused)");
    Spin(0.5);
    const int64_t at = item->GetReceivedBytes();
    Spin(1.5);
    Check(item->GetReceivedBytes() == at && item->GetState() == download::DownloadItem::IN_PROGRESS,
          [NSString stringWithFormat:@"download: no bytes while paused (%lld)", (long long)at]);
    item->Resume(true);
    bool resumed = WaitFor(^{ return !find().paused; }, 5);
    Check(resumed, @"download: resume clears paused in the model");
    bool done = WaitFor(^{ return find().state == XNDownloadStateComplete; }, 30);
    Check(done && find().receivedBytes == 2 * 1024 * 1024,
          [NSString stringWithFormat:@"download: completes after resume (%lld bytes)", (long long)find().receivedBytes]);
    XNToolbarBubbleView* bar = e.c.toolbar;
    WaitFor(^{ return bar.popoverKind == XNToolbarPopoverDownloads; }, 3);
    Check(bar.popoverKind == XNToolbarPopoverDownloads && bar.popover.shown,
          @"download: finishing opens Xenon's downloads popover");
    Check(WindowOnTestDisplay(bar.popover.contentViewController.view.window),
          @"download: the popover is on the test display");
    // The popup's own background is shaded; nothing is laid over the window.
    NSView* material = nil;
    for (NSView* v in bar.popover.contentViewController.view.superview.subviews) {
      if ([v.identifier isEqualToString:@"xn.popoverMaterial"]) material = v;
    }
    Check([material isKindOfClass:XNGlassView.class] && ((XNGlassView*)material).popupShade,
          @"download: the popover's own glass is shaded");
    DownloadToolbarUIController* bubble = DownloadToolbarUIController::From(b);
    Check(bubble && !bubble->IsShowingDetails(), @"download: Chromium's own bubble stays closed");
    Check(!bar.downloadsBadgeShown, @"download: the open popover leaves no finished dot");
    bool closed = WaitFor(^{ return bar.popoverKind == XNToolbarPopoverNone; }, 8);
    Check(closed, @"download: the popover closes by itself");
  }
  ResetXenon(e);
}

#pragma mark window-extra

void RunDayWindow() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: window-extra (second window, minimise emulated, close)");
  ResetXenon(e);
  const std::vector<XenonWindow*> existing = ShownWindows();
  chrome::ExecuteCommand(e.b, IDC_NEW_WINDOW);
  __block XenonWindow* second = nullptr;
  WaitFor(^{
    for (XenonWindow* xw : ShownWindows()) {
      if (std::find(existing.begin(), existing.end(), xw) == existing.end()) second = xw;
    }
    return second != nullptr;
  }, 15);
  Check(second != nullptr, @"window: New Window opens a second Xenon window");
  if (!second) return;
  XNWindowHost* host = [XNWindowHost hostOfModel:second->model()];
  NSWindow* w2 = host ? (NSWindow*)host.hostWindow : second->controller().window;
  WaitFor(^{ return (bool)w2.visible; }, 10);
  Check(w2.visible && WindowOnTestDisplay(w2), @"window: the second window is on the test display");
  Check(e.c.window.visible, @"window: the first window stays");
  // Minimise (emulated in a test run: no Dock animation) and restore.
  // (IDC_MINIMIZE_WINDOW is not a Browser command on macOS: Window > Minimize is
  // the system's -performMiniaturize:, which reaches the window's Minimize().)
  second->browser()->GetWindow()->Minimize();
  bool mini = WaitFor(^{ return (bool)w2.miniaturized; }, 5);
  Check(mini && e.c.window.visible,
        [NSString stringWithFormat:@"window: Minimize minimises only that window (second miniaturized %d "
                                   @"visible %d, first visible %d, same window %d)",
                                   (int)w2.miniaturized, (int)w2.visible, (int)e.c.window.visible,
                                   (int)(w2 == e.c.window)]);
  [w2 deminiaturize:nil];
  bool restored = WaitFor(^{ return !w2.miniaturized && w2.visible; }, 5);
  Check(restored && WindowOnTestDisplay(w2), @"window: restore brings it back on the test display");
  chrome::ExecuteCommand(second->browser(), IDC_CLOSE_WINDOW);
  bool closed = WaitFor(^{ return ShownWindows().size() == existing.size(); }, 15);
  Spin(0.5);
  Check(closed && e.c.window.visible, @"window: closing the second window leaves the first");
  ResetXenon(e);
}

#pragma mark settings-persist (persistence across restart)

NSString* DaySettingsMarker(Env& e) {
  return base::SysUTF8ToNSString(
      e.b->GetProfile()->GetPath().DirName().Append("xn-day-settings.txt").value());
}

constexpr char kDayShortcutCombo[] = "ctrl opt cmd j";
NSString* const kDayRulePattern = @"day-settings.example";

void RunDaySettings1() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: settings-persist-1 (every pane from every entry point; change every setting, then quit)");
  XNSettingsWindowController* settings = [XNSettingsWindowController sharedController];
  settings.animationsEnabled = NO;
  struct Entry {
    NSString* name;
    void (^open)(void);
  };
  BrowserWindowInterface* b = e.b;
  NSWindow* w = e.c.window;
  __block bool cmdCommaHandled = false;
  const Entry entries[] = {
      {@"IDC_OPTIONS", ^{ chrome::ExecuteCommand(b, IDC_OPTIONS); }},
      {@"AppController -showPreferences:",
       ^{ [NSApp sendAction:NSSelectorFromString(@"showPreferences:") to:NSApp.delegate from:nil]; }},
      {@"Cmd+,", ^{
         // The window's key-equivalent path first, then the main menu (what
         // -[NSApplication sendEvent:] does), all in process.
         NSEvent* ev = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                        location:NSZeroPoint
                                   modifierFlags:kCmd
                                       timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:w.windowNumber
                                         context:nil
                                      characters:@","
                     charactersIgnoringModifiers:@","
                                       isARepeat:NO
                                         keyCode:43];
         cmdCommaHandled = [w performKeyEquivalent:ev];
         if (!cmdCommaHandled) cmdCommaHandled = [NSApp.mainMenu performKeyEquivalent:ev];
         Spin(0.3);
       }},
  };
  for (const Entry& entry : entries) {
    [settings.window orderOut:nil];
    entry.open();
    bool shown = WaitFor(^{ return (bool)settings.window.visible; }, 10);
    Check(shown && OnSelftestScreen(settings.window),
          [NSString stringWithFormat:@"settings %@: window shown on the test display", entry.name]);
    if (!shown) {
      NSMenuItem* prefsItem = nil;
      for (NSMenuItem* top in NSApp.mainMenu.itemArray) {
        for (NSMenuItem* item in top.submenu.itemArray) {
          if (item.tag == IDC_OPTIONS) prefsItem = item;
        }
      }
      Note([NSString stringWithFormat:@"settings %@: not shown; handled %d, item '%@' key '%@' mask %lx enabled %d "
                                      @"action %@ key window %d",
                                      entry.name, (int)cmdCommaHandled, prefsItem.title, prefsItem.keyEquivalent,
                                      (unsigned long)prefsItem.keyEquivalentModifierMask, (int)prefsItem.enabled,
                                      NSStringFromSelector(prefsItem.action), (int)w.keyWindow]);
      continue;
    }
    int ok = 0;
    for (NSInteger i = 0; i < kXNSettingsSectionCount; ++i) {
      [settings selectSection:(XNSettingsSection)i];
      Spin(0.15);
      NSString* title = XNSettingsSectionTitle((XNSettingsSection)i);
      ok += settings.currentSection == (XNSettingsSection)i && settings.sectionView &&
            [settings.sectionView.accessibilityLabel isEqualToString:[title stringByAppendingString:@" settings"]] &&
            [settings.window.title isEqualToString:settings.currentPane.title];
    }
    Check(ok == kXNSettingsSectionCount,
          [NSString stringWithFormat:@"settings %@: every pane opens (%d of %ld)", entry.name, ok,
                                     (long)kXNSettingsSectionCount]);
    Check(NativeSettingsWindowCount() == 1 && ChromiumSettingsTabCount() == 0,
          [NSString stringWithFormat:@"settings %@: one native window, no chrome://settings tab", entry.name]);
  }
  // Change one value of every kind of setting.
  PrefService* local = g_browser_process->local_state();
  PrefService* prefs = b->GetProfile()->GetPrefs();
  XNShellState.defaultPeekEnabled = NO;                          // window state file
  prefs->SetInteger(xenon::xprefs::kArchiveAfterSeconds, 7200);   // per profile
  prefs->SetBoolean(::prefs::kHeliumShowProgressBar, false);      // per profile (Helium)
  prefs->SetInteger(::prefs::kBrowserColorScheme, 2);             // profile pref (local-state choice unset, so it applies)
  e.model.startupBehavior = XNStartupBehaviorContinue;           // browser-wide, local state (R)
  XNKeyCombo* combo = [XNKeyCombo comboFromString:@(kDayShortcutCombo)];
  XNShortcutCheck* set = combo ? [XNShortcutStore.shared setCombo:combo forCommand:@"space.rename"] : nil;
  Check(set.ok, [NSString stringWithFormat:@"settings: a shortcut can be set (%@)", set.message]);  // global
  XNPathfinderRule* rule = [[XNPathfinderRule alloc] init];
  rule.pattern = kDayRulePattern;
  rule.targetProfileID = @"Default";
  [XNPathfinderStore.shared addRule:rule];                         // global
  [settings selectSection:XNSettingsSectionShortcuts];             // window state file
  Spin(0.5);
  // Where each one landed: global ones in local state, per-profile ones in
  // the profile's prefs, never both.
  Check(!e.c.shellState.peekEnabled && ShellStateFileValue(@"peek_enabled") == 0 &&
            !local->GetUserPrefValue(xenon::xprefs::kSidebarPeek),
        @"settings: sidebar peek lands in the shell state file only");
  Check(prefs->GetUserPrefValue(xenon::xprefs::kArchiveAfterSeconds) &&
            !local->FindPreference(xenon::xprefs::kArchiveAfterSeconds),
        @"settings: archive-after lands in the profile only");
  Check(local->GetString(xenon::xprefs::kShortcuts).find("space.rename") != std::string::npos &&
            !prefs->FindPreference(xenon::xprefs::kShortcuts),
        @"settings: shortcuts land in local state only");
  Check(local->GetString(xenon::xprefs::kPathfinder).find(base::SysNSStringToUTF8(kDayRulePattern)) !=
            std::string::npos,
        @"settings: Pathfinder rules land in local state");
  [settings.window orderOut:nil];
  {
    base::ScopedAllowBlockingForTesting allow;
    [@"1" writeToFile:DaySettingsMarker(e) atomically:YES encoding:NSUTF8StringEncoding error:nil];
  }
  [e.state flush];
  Spin(1.5);
  Note(@"settings-persist-1 done: quitting");
}

void RunDaySettings2() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: settings-persist-2 (after restart: every setting kept)");
  bool marker = [NSFileManager.defaultManager fileExistsAtPath:DaySettingsMarker(e)];
  Check(marker, @"settings-2: settings-persist-1 ran in this user data dir");
  if (!marker) return;
  PrefService* prefs = e.b->GetProfile()->GetPrefs();
  Check(!XNShellState.defaultPeekEnabled && !e.c.shellState.peekEnabled,
        @"settings-2: sidebar peek off survived");
  Check(prefs->GetInteger(xenon::xprefs::kArchiveAfterSeconds) == 7200 && e.model.archiveInterval == 7200,
        @"settings-2: archive-after 2 h survived");
  Check(!prefs->GetBoolean(::prefs::kHeliumShowProgressBar) && !e.model.showLoadingBar,
        @"settings-2: loading bar off survived");
  Check(prefs->GetInteger(::prefs::kBrowserColorScheme) == 2 &&
            XNCurrentAppearanceChoice() == XNAppearanceChoiceDark,
        @"settings-2: dark mode survived and applies at startup");
  Check(e.model.startupBehavior == XNStartupBehaviorContinue, @"settings-2: On startup = Continue survived");
  XNKeyCombo* want = [XNKeyCombo comboFromString:@(kDayShortcutCombo)];
  XNKeyCombo* have = [XNShortcutStore.shared comboForCommand:@"space.rename"];
  Check(want && [have.canonicalString isEqualToString:want.canonicalString],
        [NSString stringWithFormat:@"settings-2: the shortcut survived (%@)", have.canonicalString]);
  bool rule = false;
  for (XNPathfinderRule* r in XNPathfinderStore.shared.rules) rule |= [r.pattern isEqualToString:kDayRulePattern];
  Check(rule, @"settings-2: the Pathfinder rule survived");
  XNSettingsWindowController* settings = [XNSettingsWindowController sharedController];
  settings.animationsEnabled = NO;
  chrome::ExecuteCommand(e.b, IDC_OPTIONS);
  WaitFor(^{ return (bool)settings.window.visible; }, 10);
  Check([settings.currentPane.identifier isEqualToString:@"shortcuts"],
        [NSString stringWithFormat:@"settings-2: Settings reopens on the last pane (%@)", settings.currentPane.identifier]);
  [settings.window orderOut:nil];
}

#pragma mark perf

// Thresholds: testdata/fullmode/thresholds.env (repo root; the same file as
// full mode), passed by the runner as --xenon-perf-thresholds=<file> with
// --xenon-perf-column=DEV|REL. Lines hold KEY_DEV=n; KEY_REL=n pairs or plain
// KEY=n. A missing file or key falls back to the defaults given here (the
// DEV numbers of docs/xenon-test-suite.md section 5).
double DayThreshold(NSString* key, double fallback) {
  static NSDictionary<NSString*, NSNumber*>* table = nil;
  if (!table) {
    NSMutableDictionary* t = [NSMutableDictionary dictionary];
    const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
    NSString* path = base::SysUTF8ToNSString(cl->GetSwitchValueASCII("xenon-perf-thresholds"));
    NSString* text = path.length ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    for (NSString* raw in [text componentsSeparatedByString:@"\n"]) {
      NSString* line = [raw componentsSeparatedByString:@"#"].firstObject;
      for (NSString* part in [line componentsSeparatedByString:@";"]) {
        NSArray* kv = [part componentsSeparatedByString:@"="];
        if (kv.count != 2) continue;
        NSString* k = [kv[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString* v = [kv[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (k.length && v.length) t[k] = @(v.doubleValue);
      }
    }
    table = t;
  }
  std::string col = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII("xenon-perf-column");
  NSString* suffix = col == "REL" ? @"_REL" : @"_DEV";
  NSNumber* n = table[[key stringByAppendingString:suffix]] ?: table[key];
  return n ? n.doubleValue : fallback;
}

double DayPercentile(std::vector<double> v, double p) {
  if (v.empty()) return -1;
  std::sort(v.begin(), v.end());
  return v[(size_t)(p * (v.size() - 1))];
}

void RunDayPerf() {
  Env e;
  if (!MakeEnv(&e) || !DayNeedsBase()) return;
  Note(@"scenario: perf (startup, tab-open latency, Space switch frames, memory with 1 / 3 / 6 Spaces)");
  // Process start -> first Xenon window attached (the self-test starts there).
  DayPerf(@"startup_window_ms", (g_start.timeIntervalSince1970 - ProcessStartWall()) * 1000,
          DayThreshold(@"STARTUP_COLD_WINDOW_MS", 3500), @"ms");
  ResetXenon(e);
  std::vector<double> opens;
  TabStripModel* strip = e.strip;
  for (int i = 0; i < 7; ++i) {
    NSString* url = DayURL([NSString stringWithFormat:@"day/landed.html?open=%d", i]);
    double t0 = NowS();
    [e.model addNewTabWithURL:url];
    std::string needle = "open=" + std::to_string(i);
    bool ok = DayLoaded(strip, needle);
    opens.push_back(ok ? (NowS() - t0) * 1000 : 99999);
  }
  DayPerf(@"tab_open_commit_median_ms", DayPercentile(opens, 0.5), DayThreshold(@"TAB_OPEN_COMMIT_MS", 1200), @"ms");
  DayPerf(@"tab_open_commit_max_ms", DayPercentile(opens, 1), 0, @"ms");
  // Cmd+T -> command bar: the key through the window's key-equivalent path,
  // to the end of the run-loop turn that commits the bar's first frame
  // (AppKit layout and display, then the Core Animation commit).
  {
    std::vector<double> bars, renders;
    NSWindow* w = e.c.window;
    for (int i = 0; i < 5; ++i) {
      Spin(0.7);  // The spare bar is built 0.4 s after the last dismiss.
      __block double committed = 0;
      CFRunLoopObserverRef obs = CFRunLoopObserverCreateWithHandler(
          kCFAllocatorDefault, kCFRunLoopBeforeWaiting, false, INT_MAX,
          ^(CFRunLoopObserverRef, CFRunLoopActivity) {
            committed = NowS();
          });
      const double t0 = NowS();
      [w performKeyEquivalent:ShortcutKey(w, kCmd, @"t", 17)];
      CFRunLoopAddObserver(CFRunLoopGetMain(), obs, kCFRunLoopCommonModes);
      // A 1 ms no-op animation in the same commit: its completion comes back
      // once the render server has drawn a frame of that commit.
      __block double rendered = 0;
      if (NSView* bar = e.c.commandBar) {
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
          rendered = NowS();
        }];
        CABasicAnimation* probe = [CABasicAnimation animationWithKeyPath:@"zPosition"];
        probe.fromValue = @0;
        probe.toValue = @0;
        probe.duration = 0.001;
        [bar.layer addAnimation:probe forKey:@"xn.perf.probe"];
        [CATransaction commit];
      }
      WaitFor(^{ return committed > 0; }, 2);
      WaitFor(^{ return rendered > 0; }, 2);
      renders.push_back(rendered > 0 ? (rendered - t0) * 1000 : 99999);
      CFRunLoopRemoveObserver(CFRunLoopGetMain(), obs, kCFRunLoopCommonModes);
      CFRelease(obs);
      bars.push_back(e.c.commandBar && committed > 0 ? (committed - t0) * 1000 : 99999);
      if (e.c.commandBar) [e.c dismissCommandBar];
    }
    DayPerf(@"tab_open_bar_frame_median_ms", DayPercentile(bars, 0.5), 0, @"ms");
    DayPerf(@"tab_open_bar_frame_max_ms", DayPercentile(bars, 1), 0, @"ms");
    DayPerf(@"tab_open_bar_rendered_median_ms", DayPercentile(renders, 0.5), 0, @"ms");
    DayPerf(@"tab_open_bar_rendered_max_ms", DayPercentile(renders, 1), 0, @"ms");
  }
  ResetXenon(e);
  auto memory = [&](int n) {
    Spin(3);
    DayPerf([NSString stringWithFormat:@"mem_browser_%d_mb", n], RssMB(),
            DayThreshold([NSString stringWithFormat:@"MEM_BROWSER_%d", n], n == 1 ? 450 : n == 3 ? 650 : 950), @"MB");
    DayPerf([NSString stringWithFormat:@"mem_total_%d_mb", n], DayFootprintMB(),
            DayThreshold([NSString stringWithFormat:@"MEM_TOTAL_%d", n], n == 1 ? 1200 : n == 3 ? 2000 : 3200), @"MB");
  };
  memory(1);
  DayAddSpace(e, @"PerfTwo");
  DayAddSpace(e, @"PerfThree");
  memory(3);
  // Frame intervals while switching: a display-rate timer on the main thread
  // (what the window server can draw); the app's own --xenon-perf-log
  // measures the same with a CADisplayLink. The self-test runs with Reduce
  // Motion forced on (instant slide), so this is the swap cost, not the
  // animation.
  __block double last = NowS();
  __block bool recording = false;
  __block std::vector<double> frames;
  NSTimer* ticker = [NSTimer timerWithTimeInterval:1.0 / 120 repeats:YES block:^(NSTimer*) {
    double now = NowS();
    if (recording) frames.push_back((now - last) * 1000);
    last = now;
  }];
  [NSRunLoop.currentRunLoop addTimer:ticker forMode:NSRunLoopCommonModes];
  std::vector<double> switches;
  for (int k = 0; k < 9; ++k) {
    NSInteger to = (e.model.spaceList.currentSpaceIndex + 1) % 3;
    last = NowS();
    recording = true;
    double ms = DaySwitchTo(e, to);
    recording = false;
    switches.push_back(ms < 0 ? 99999 : ms);
    Spin(0.2);
  }
  [ticker invalidate];
  size_t dropped = 0;
  for (double f : frames) dropped += f > 17.5;
  DayPerf(@"space_switch_median_ms", DayPercentile(switches, 0.5), 0, @"ms");
  DayPerf(@"space_frame_p95_ms", DayPercentile(frames, 0.95), DayThreshold(@"SPACE_FRAME_P95_MS", 25), @"ms");
  DayPerf(@"space_frame_max_ms", DayPercentile(frames, 1), DayThreshold(@"SPACE_FRAME_MAX_MS", 50), @"ms");
  DayPerf(@"space_dropped_pct", frames.empty() ? -1 : 100.0 * dropped / frames.size(),
          DayThreshold(@"SPACE_DROPPED_PCT", 10), @"%");
  DayAddSpace(e, @"PerfFour");
  DayAddSpace(e, @"PerfFive");
  DayAddSpace(e, @"PerfSix");
  Check(e.model.spaceList.spaces.count == 6, @"perf: six Spaces");
  memory(6);
  ResetXenon(e);
}

#pragma mark soak (opt-in)

double DaySlope(const std::vector<double>& y) {  // per sample (minute)
  const size_t n = y.size();
  if (n < 2) return 0;
  double sx = 0, sy = 0, sxx = 0, sxy = 0;
  for (size_t i = 0; i < n; ++i) {
    sx += i;
    sy += y[i];
    sxx += (double)i * i;
    sxy += i * y[i];
  }
  return (n * sxy - sx * sy) / (n * sxx - sx * sx);
}

void RunSoak() {
  Env e;
  if (!MakeEnv(&e) || !DayNeedsBase()) return;
  int minutes = (int)DayThreshold(@"SOAK_MIN", 30);
  base::StringToInt(base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kDaySoakMinutesSwitch), &minutes);
  minutes = std::max(1, minutes);
  const int warmup = std::min((int)DayThreshold(@"SOAK_WARMUP_MIN", 5), std::max(0, minutes - 1));
  Note([NSString stringWithFormat:@"scenario: soak (%d min, %d warm-up: open, navigate, close, switch)", minutes, warmup]);
  ResetXenon(e);
  DayAddSpace(e, @"SoakTwo");
  DaySwitchTo(e, 0);
  NSArray* crashes0 = NewCrashReports();
  const double start = NowS();
  const double end = start + minutes * 60;
  double nextSample = start + 60;
  std::vector<double> samples;  // Browser RSS once a minute after the warm-up.
  int loops = 0, broken = 0, extraWindows = 0;
  const size_t windows0 = ShownWindows().size();
  while (NowS() < end) {
    ++loops;
    TabStripModel* strip = e.strip;
    std::string n = "soak=" + std::to_string(loops);
    [e.model addNewTabWithURL:DayURL([NSString stringWithFormat:@"day/landed.html?soak=%d", loops])];
    broken += !DayLoaded(strip, n);
    [e.model navigateActiveTabTo:DayURL([NSString stringWithFormat:@"day/links.html?soak=%d", loops])];
    broken += !DayLoaded(strip, "links.html");
    while (strip->count() > 2) strip->CloseWebContentsAt(strip->count() - 1, TabCloseTypes::CLOSE_NONE);
    broken += DaySwitchTo(e, (e.model.spaceList.currentSpaceIndex + 1) % 2) < 0;
    extraWindows = std::max(extraWindows, (int)ShownWindows().size() - (int)windows0);
    if (NowS() >= nextSample) {
      nextSample += 60;
      const int minute = (int)((NowS() - start) / 60);
      const double rss = RssMB();
      fprintf(stderr, "XENON-PERF soak_rss_min_%d %.1f 0 MB\n", minute, rss);
      if (minute >= warmup) samples.push_back(rss);
    }
  }
  DayPerf(@"soak_loops", loops, 0, @"loops");
  Check(broken == 0, [NSString stringWithFormat:@"soak: every step finished (%d broken in %d loops)", broken, loops]);
  if (samples.size() >= 2) {
    const double base = samples.front(), last = samples.back();
    const double growthMB = last - base, growthPct = 100 * growthMB / base;
    DayPerf(@"soak_growth_pct", growthPct, DayThreshold(@"SOAK_MAX_GROWTH_PCT", 15), @"%");
    DayPerf(@"soak_growth_mb", growthMB, DayThreshold(@"SOAK_MAX_GROWTH_MB", 120), @"MB");
    DayPerf(@"soak_slope_mb_per_min", DaySlope(samples), DayThreshold(@"SOAK_MAX_SLOPE_MB_PER_MIN", 3), @"MB/min");
  } else {
    Note(@"soak: too short for growth numbers (needs warm-up + 2 minutes)");
  }
  DayPerf(@"soak_extra_windows", extraWindows, 0, @"windows");
  Check(extraWindows <= (int)DayThreshold(@"SOAK_MAX_EXTRA_WINDOWS", 0) &&
            XNWindowHost.allHosts.count <= windows0,
        [NSString stringWithFormat:@"soak: no leaked windows (max %d extra)", extraWindows]);
  DayPerf(@"soak_new_crash_reports", (double)NewCrashReports().count - crashes0.count,
          0, @"reports");
  ResetXenon(e);
}

#pragma mark Data safety

// kill -9 while Xenon State is being written; phase 2 relaunches.
void RunDayKill1() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: datasafety-kill-1 (kill -9 while saving)");
  ResetXenon(e);
  OpenPage(e, @"KillA", @"white");
  OpenPage(e, @"KillB", @"honeydew");
  OpenPage(e, @"KillC", @"lavender");
  [e.state flush];
  Spin(1.5);  // KillA..C are on disk.
  NSDictionary* json = StateJSON(e);
  Check([JSONTitles(json, @"tabs") containsObject:@"KillC"], @"kill-1: KillA..C saved before the kill");
  // Keep the writer busy: many changes, each flushed, then SIGKILL right after
  // a flush posted its write.
  for (int i = 0; i < 40; ++i) {
    [e.model renameSpace:e.model.store.space to:[NSString stringWithFormat:@"Kill%d", i]];
    [e.state setNeedsSave];
    [e.state flush];
    Spin(0.01);
  }
  Note(@"kill-1: SIGKILL now");
  fflush(stderr);
  kill(getpid(), SIGKILL);
}

void RunDayKill2() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: datasafety-kill-2 (relaunch after kill -9)");
  Check(e.state.loaded && e.model.spaceList.spaces.count >= 1, @"kill-2: the state loads after the kill");
  NSMutableArray* titles = [NSMutableArray array];
  for (XNStoredItem* item in e.state.tabs) [titles addObject:PageNameOfTitle(item.title ?: @"")];
  Check([titles containsObject:@"KillA"] && [titles containsObject:@"KillB"] && [titles containsObject:@"KillC"],
        [NSString stringWithFormat:@"kill-2: tabs saved before the kill are back (%@)", [titles componentsJoinedByString:@","]]);
  NSString* path = base::SysUTF8ToNSString(e.b->GetProfile()->GetPath().Append("Xenon State").value());
  NSData* data = [NSData dataWithContentsOfFile:path];
  id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  Check([parsed isKindOfClass:NSDictionary.class], @"kill-2: Xenon State on disk is valid JSON (atomic writes)");
  Check([e.model.store.space.name hasPrefix:@"Kill"], [NSString stringWithFormat:@"kill-2: the Space name is one of the saved ones (%@)", e.model.store.space.name]);
}

// The runner wrote garbage into Default/Xenon State before the launch.
void RunDayCorrupt() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: datasafety-corrupt (garbage Xenon State)");
  Check(e.state.loaded && e.model.spaceList.spaces.count >= 1 && e.c.window.visible,
        @"corrupt: the window opens with a usable default Space");
  OpenPage(e, @"AfterCorrupt", @"white");
  NSDictionary* json = StateJSON(e);
  Check([JSONTitles(json, @"tabs") containsObject:@"AfterCorrupt"],
        @"corrupt: the next save writes a valid Xenon State");
  base::FilePath dir = e.b->GetProfile()->GetPath();
  bool backup = false;
  for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:base::SysUTF8ToNSString(dir.value()) error:nil]) {
    backup |= [name hasPrefix:@"Xenon State"] && ![name isEqualToString:@"Xenon State"];
  }
  Check(backup, @"corrupt: the unreadable file is kept as a backup");
  ResetXenon(e);
}

NSString* DayPurgeMarker(Env& e) {
  return base::SysUTF8ToNSString(e.b->GetProfile()->GetPath().DirName().Append("xn-day-purge.txt").value());
}

void RunDayPurge1() {
  Env e;
  if (!MakeEnv(&e) || !DayNeedsBase()) return;
  Note(@"scenario: datasafety-purge-1 (delete a Space with data)");
  ResetXenon(e);
  Env home = e;
  Check(DayAddSpace(e, @"Purge"), @"purge-1: Space Purge shown");
  Profile* p = e.b->GetProfile();
  const base::FilePath path = p->GetPath();
  OpenURLTab(e, DayURL(@"day/landed.html?purge=1"), "purge=1");
  EvalJS(e.strip->GetActiveWebContents(), @"document.cookie='xnpurge=1; max-age=86400; path=/'; localStorage.x='1'; document.cookie");
  WaitFor(^{ return (bool)[CookieJar(p) containsString:@"xnpurge=1"]; }, 5);
  [e.state flush];
  Spin(1.5);
  {
    base::ScopedAllowBlockingForTesting allow;
    Check(base::PathExists(path), @"purge-1: Purge's profile directory exists");
    [@(path.BaseName().value().c_str()) writeToFile:DayPurgeMarker(home) atomically:YES encoding:NSUTF8StringEncoding error:nil];
  }
  [e.model deleteSpace:e.model.store.space];
  WaitFor(^{ return XNSpaceRegistry.shared.spaces.count == 1; }, 15);
  Check(WaitFor(^{ return IsProfileDirectoryMarkedForDeletion(path); }, 10),
        @"purge-1: the profile is marked for deletion");
  Spin(1.5);
  Note(@"datasafety-purge-1 done: quitting");
}

void RunDayPurge2() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: datasafety-purge-2 (after restart: no file of the deleted Space is left)");
  NSString* name = [NSString stringWithContentsOfFile:DayPurgeMarker(e) encoding:NSUTF8StringEncoding error:nil];
  Check(name.length > 0, @"purge-2: datasafety-purge-1 ran in this user data dir");
  if (!name.length) return;
  const base::FilePath udd = e.b->GetProfile()->GetPath().DirName();
  const base::FilePath path = udd.Append(base::SysNSStringToUTF8(name));
  bool gone = WaitFor(^{
    base::ScopedAllowBlockingForTesting allow;
    return !base::PathExists(path);
  }, 30);
  Check(gone, [NSString stringWithFormat:@"purge-2: %@ is gone from disk", name]);
  Check(!g_browser_process->profile_manager()->GetProfileAttributesStorage().GetProfileAttributesWithPath(path),
        @"purge-2: no profile entry left in Local State");
  Check(![XNSpaceRegistry.shared.profileDirs containsObject:name] &&
            g_browser_process->local_state()->GetString(xenon::xprefs::kSpaces).find(base::SysNSStringToUTF8(name)) ==
                std::string::npos,
        @"purge-2: no Space refers to it");
  Check(![CookieJar(e.b->GetProfile()) containsString:@"xnpurge"], @"purge-2: its cookie never leaked into the remaining Space");
  // Anything else in the user data dir named after it (caches live elsewhere
  // only in a real profile; a test profile keeps everything inside).
  NSMutableArray* left = [NSMutableArray array];
  NSDirectoryEnumerator* en = [NSFileManager.defaultManager enumeratorAtPath:base::SysUTF8ToNSString(udd.value())];
  for (NSString* rel in en) {
    if ([rel.lastPathComponent isEqualToString:name] || [rel hasPrefix:[name stringByAppendingString:@"/"]]) [left addObject:rel];
    if (left.count > 5) break;
  }
  Check(left.count == 0, [NSString stringWithFormat:@"purge-2: no path named after it (%@)", [left componentsJoinedByString:@", "]]);
}

#pragma mark Dispatch

bool IsDayScenario(const std::string& s) {
  return s == "tabs-extra" || s == "tabs-crash" || s == "spaces-extra" || s == "nav" || s == "pagefeat" || s == "downloads" ||
         s == "window-extra" || s == "settings-persist-1" || s == "settings-persist-2" || s == "perf" ||
         s == "soak" || s == "datasafety-kill-1" || s == "datasafety-kill-2" || s == "datasafety-corrupt" || s == "datasafety-purge-1" ||
         s == "datasafety-purge-2";
}

void RunDayScenario(const std::string& s) {
  if (!IsDayScenario(s)) return;
  if (s == "tabs-extra") RunDayTabs();
  else if (s == "tabs-crash") RunDayCrash();
  else if (s == "spaces-extra") RunDaySpaces();
  else if (s == "nav") RunDayNav();
  else if (s == "pagefeat") RunDayPage();
  else if (s == "downloads") RunDayDownloads();
  else if (s == "window-extra") RunDayWindow();
  else if (s == "settings-persist-1") RunDaySettings1();
  else if (s == "settings-persist-2") RunDaySettings2();
  else if (s == "perf") RunDayPerf();
  else if (s == "soak") RunSoak();
  else if (s == "datasafety-kill-1") RunDayKill1();
  else if (s == "datasafety-kill-2") RunDayKill2();
  else if (s == "datasafety-corrupt") RunDayCorrupt();
  else if (s == "datasafety-purge-1") RunDayPurge1();
  else if (s == "datasafety-purge-2") RunDayPurge2();
  Note([NSString stringWithFormat:@"day: %d known gap(s)", g_day_gaps]);
}
