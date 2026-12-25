// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// `--xenon-selftest=helium-compat`: Helium's normal browser functions still work
// inside the Xenon shell. Textually included by xn_selftest.mm (inside its
// anonymous namespace, after the day phases). Needs --xenon-selftest-page-base.
// Covers: history recording + the History page, docked DevTools beside the
// sidebar, beforeunload on tab close, split view, and a WebAuthn request (the
// IOBluetooth pairedDevices deadlock regression: the browser must stay alive).

bool CompatNavigate(Env& e, NSString* url, const char* needle) {
  [e.model navigateActiveTabTo:url];
  return DayLoaded(e.strip, needle);
}

void CompatHistory(Env& e) {
  Note(@"compat: history");
  Profile* profile = e.b->GetProfile();
  CompatNavigate(e, DayURL(@"day/landed.html?compat=history"), "compat=history");
  history::HistoryService* hs = HistoryServiceFactory::GetForProfile(
      profile, ServiceAccessType::EXPLICIT_ACCESS);
  Check(hs != nullptr, @"compat: HistoryService exists");
  if (hs) {
    __block bool done = false, found = false;
    auto tracker = std::make_unique<base::CancelableTaskTracker>();
    base::CancelableTaskTracker* tr = tracker.get();
    GURL want(base::SysNSStringToUTF8(DayURL(@"day/landed.html?compat=history")));
    WaitFor(^{
      done = false;
      hs->QueryURL(want, base::BindOnce(^(history::QueryURLResult r) {
                     found = r.success;
                     done = true;
                   }), tr);
      WaitFor(^{ return done; }, 3);
      return found;
    }, 10);
    Check(found, @"compat: a visited page is recorded in history");
  }
  const int before = e.strip->count();
  chrome::ExecuteCommand(e.b, IDC_SHOW_HISTORY);
  bool opened = WaitFor(^{
    for (int i = 0; i < e.strip->count(); ++i) {
      if (e.strip->GetWebContentsAt(i)->GetVisibleURL().spec().find("chrome://history") == 0) return true;
    }
    return false;
  }, 10);
  Check(opened, @"compat: IDC_SHOW_HISTORY opens chrome://history");
  Spin(1);
  Check(e.model.store.space.tabs.count == (NSUInteger)e.strip->count(),
        @"compat: the history tab has a sidebar row");
  if (e.strip->count() > before) {
    chrome::ExecuteCommand(e.b, IDC_CLOSE_TAB);
    Spin(0.5);
  }
}

void CompatDevTools(Env& e) {
  Note(@"compat: docked DevTools");
  PrefService* prefs = e.b->GetProfile()->GetPrefs();
  {
    base::DictValue dict = prefs->GetDict(prefs::kDevToolsPreferences).Clone();
    dict.Set("currentDockState", "\"right\"");
    prefs->SetDict(prefs::kDevToolsPreferences, std::move(dict));
  }
  CompatNavigate(e, DayURL(@"day/landed.html?compat=devtools"), "compat=devtools");
  content::WebContents* page = e.strip->GetActiveWebContents();
  chrome::ExecuteCommand(e.b, IDC_DEV_TOOLS);
  __block DevToolsWindow* dt = nullptr;
  WaitFor(^{
    dt = DevToolsWindow::GetInstanceForInspectedWebContents(page);
    return dt && dt->IsDocked() && dt->GetDevToolsWebContents();
  }, 10);
  Check(dt && dt->IsDocked(), @"compat: DevTools opens docked");
  if (dt && dt->GetDevToolsWebContents()) {
    Spin(2);
    NSView* dv = dt->GetDevToolsWebContents()->GetNativeView().GetNativeNSView();
    NSWindow* w = e.xw ? e.c.window : nil;
    NSRect r = dv ? RectInWindow(dv) : NSZeroRect;
    NSRect side = RectInWindow(e.c.sidebar);
    NSRect content = w.contentView.bounds;
    Check(r.size.width > 150 && r.size.height > 150,
          [NSString stringWithFormat:@"compat: docked DevTools has a real size (%.0fx%.0f)", r.size.width, r.size.height]);
    Check(!NSIntersectsRect(NSInsetRect(r, 1, 1), side),
          @"compat: docked DevTools does not overlap the sidebar");
    Check(NSContainsRect(NSInsetRect(content, -2, -2), r),
          @"compat: docked DevTools is inside the window");
    Check(e.c.sidebar.window == w, @"compat: sidebar intact with docked DevTools");
  }
  chrome::ExecuteCommand(e.b, IDC_DEV_TOOLS);  // Toggle (close).
  WaitFor(^{ return DevToolsWindow::GetInstanceForInspectedWebContents(page) == nullptr; }, 10);
  {
    base::DictValue dict = prefs->GetDict(prefs::kDevToolsPreferences).Clone();
    dict.Remove("currentDockState");
    prefs->SetDict(prefs::kDevToolsPreferences, std::move(dict));
  }
  Spin(0.5);
}

// Chromium's beforeunload prompt on macOS is a native "Leave site?" NSAlert.
// Waits for it (marking it seen so the stray-window scan leaves it alone).
NSMutableSet* g_compat_handled_alerts = [NSMutableSet set];
NSAlert* CompatFindLeaveAlert(NSTimeInterval timeout) {
  NSDate* end = [NSDate dateWithTimeIntervalSinceNow:timeout];
  while (end.timeIntervalSinceNow > 0) {
    for (NSWindow* w in NSApp.windows) {
      NSValue* handled = [NSValue valueWithPointer:(__bridge const void*)w];
      if (w.visible && ![g_compat_handled_alerts containsObject:handled] &&
          [w.delegate isKindOfClass:NSAlert.class] &&
          [((NSAlert*)w.delegate).messageText hasPrefix:@"Leave"]) {
        [g_compat_handled_alerts addObject:handled];
        [g_stray_seen addObject:[NSValue valueWithPointer:(__bridge const void*)w]];
        return (NSAlert*)w.delegate;
      }
    }
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
  }
  return nil;
}

bool CompatClickAlert(NSAlert* alert, NSString* title) {
  for (NSButton* b in alert.buttons) {
    if ([b.title isEqualToString:title]) {
      [b performClick:nil];
      return true;
    }
  }
  return false;
}

void CompatBeforeUnload(Env& e) {
  Note(@"compat: beforeunload on tab close");
  [e.model addNewTabWithURL:DayURL(@"day/landed.html?compat=bu")];
  DayLoaded(e.strip, "compat=bu");
  content::WebContents* page = e.strip->GetActiveWebContents();
  const int count = e.strip->count();
  RunJS(page, @"window.onbeforeunload=function(e){e.preventDefault();e.returnValue='x';return 'x'}", true);
  Spin(0.5);
  g_expect_leave_alert = true;
  chrome::ExecuteCommand(e.b, IDC_CLOSE_TAB);
  NSAlert* alert = CompatFindLeaveAlert(8);
  Check(alert != nil, @"compat: closing a tab with beforeunload asks first (Leave site?)");
  if (alert) {
    Check(CompatClickAlert(alert, @"Cancel"), @"compat: the alert has a Cancel (stay) button");
    Spin(1);
    Check(e.strip->count() == count && e.strip->GetActiveWebContents() == page,
          @"compat: Cancel keeps the tab");
    Check(e.model.store.space.tabs.count == (NSUInteger)e.strip->count(),
          @"compat: sidebar still lists the tab");
    NSUInteger archived = e.model.store.archivedTabs.count;
    [e.model archiveTab:e.model.store.activeTab];
    NSAlert* archive = CompatFindLeaveAlert(8);
    Check(archive && CompatClickAlert(archive, @"Cancel"), @"compat: archive can be cancelled");
    Spin(0.5);
    Check(e.strip->count() == count && e.strip->GetActiveWebContents() == page &&
              e.model.store.archivedTabs.count == archived,
          @"compat: cancelled archive keeps the page open and the archive unchanged");
    chrome::ExecuteCommand(e.b, IDC_CLOSE_TAB);
    NSAlert* again = CompatFindLeaveAlert(8);
    if (again) CompatClickAlert(again, @"Leave");
    Check(WaitFor(^{ return e.strip->count() == count - 1; }, 8), @"compat: Leave closes the tab");
    Check(e.model.store.archivedTabs.count == archived,
          @"compat: an ordinary close after a cancelled archive creates no archive record");
  }
  g_expect_leave_alert = false;
  Spin(0.5);
  Check(e.model.store.space.tabs.count == (NSUInteger)e.strip->count(),
        @"compat: sidebar rows match tabs after beforeunload");
}

void CompatSplit(Env& e) {
  Note(@"compat: split view");
  CompatNavigate(e, DayURL(@"day/landed.html?compat=split"), "compat=split");
  const int count = e.strip->count();
  Check(chrome::IsCommandEnabled(e.b, IDC_NEW_SPLIT_TAB), @"compat: IDC_NEW_SPLIT_TAB enabled");
  chrome::ExecuteCommand(e.b, IDC_NEW_SPLIT_TAB);
  bool split = WaitFor(^{
    return e.strip->count() == count + 1 && e.strip->GetActiveTab() && e.strip->GetActiveTab()->IsSplit();
  }, 10);
  Check(split, @"compat: New Split Tab adds a tab and the active tab is split");
  Spin(1.5);
  Check(e.model.store.space.tabs.count == (NSUInteger)e.strip->count(),
        @"compat: sidebar rows match tabs in split view");
  Check(e.c.sidebar.window == e.c.window && PageRect(e.c.window).size.width > 100,
        @"compat: window intact in split view");
  while (e.strip->count() > count) {
    const int n = e.strip->count();
    chrome::ExecuteCommand(e.b, IDC_CLOSE_TAB);
    if (!WaitFor(^{ return e.strip->count() < n; }, 5)) break;
  }
  Spin(0.5);
}

void CompatWebAuthn(Env& e) {
  Note(@"compat: WebAuthn request (Bluetooth deadlock regression)");
  std::string base = PageBase();
  size_t at = base.find("127.0.0.1");
  if (at != std::string::npos) base.replace(at, 9, "localhost");
  [e.model navigateActiveTabTo:[@(base.c_str()) stringByAppendingString:@"day/landed.html?compat=webauthn"]];
  DayLoaded(e.strip, "compat=webauthn");
  content::WebContents* page = e.strip->GetActiveWebContents();
  RunJS(page,
        @"navigator.credentials.get({publicKey:{challenge:new Uint8Array(32),rpId:'localhost',"
        @"timeout:60000,userVerification:'discouraged'}}).then(()=>{document.title='wa-ok'},"
        @"x=>{document.title='wa-'+x.name})",
        true);
  Spin(4);  // The passkey UI (and its Bluetooth availability check) starts here.
  NSString* alive = EvalJS(page, @"'alive'");
  Check([alive isEqualToString:@"alive"], @"compat: the browser stays responsive during a WebAuthn request");
  Check(e.c.sidebar.window == e.c.window, @"compat: Xenon window intact during a WebAuthn request");
  // Leave: a navigation cancels the request.
  [e.model navigateActiveTabTo:DayURL(@"day/landed.html?compat=after")];
  Check(DayLoaded(e.strip, "compat=after"), @"compat: navigating away cancels the WebAuthn request");
}

void RunCompat() {
  Env e;
  if (!MakeEnv(&e) || !DayNeedsBase()) return;
  Note(@"scenario: compat (Helium functions inside Xenon)");
  ResetXenon(e);
  CompatHistory(e);
  CompatDevTools(e);
  CompatBeforeUnload(e);
  CompatSplit(e);
  CompatWebAuthn(e);
  ResetXenon(e);
}
