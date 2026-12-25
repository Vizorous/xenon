// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// `--xenon-selftest=tab-switcher`: the recent-tab switcher (xn_tab_switcher.h)
// against real tabs in two Spaces. Keys go through the shell's event monitor
// path (Send), never the window server. Included by xn_selftest.mm.

BrowserWindowInterface* AddSharedSpace(Env& e, XNWindowHost* host, NSString* name);

NSEvent* FlagsKey(NSWindow* w, NSEventModifierFlags mods) {
  return [NSEvent keyEventWithType:NSEventTypeFlagsChanged
                          location:NSZeroPoint
                     modifierFlags:mods
                         timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:w.windowNumber
                           context:nil
                        characters:@""
       charactersIgnoringModifiers:@""
                         isARepeat:NO
                           keyCode:59];
}

NSEvent* TabKey(NSWindow* w, NSEventType type, NSEventModifierFlags mods) {
  NSString* chars = (mods & NSEventModifierFlagShift) ? @"\x19" : @"\t";
  return [NSEvent keyEventWithType:type
                          location:NSZeroPoint
                     modifierFlags:mods
                         timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:w.windowNumber
                           context:nil
                        characters:chars
       charactersIgnoringModifiers:chars
                         isARepeat:NO
                           keyCode:48];
}

NSString* TabNames(NSArray<XNTab*>* tabs) {
  NSMutableArray* names = [NSMutableArray array];
  for (XNTab* tab in tabs) {
    [names addObject:PageName(tab)];
  }
  return [names componentsJoinedByString:@","];
}

void RunTabSwitcher() {
  GapIfDisplayAsleep asleepGap;
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: tab-switcher (recent tabs, ⌃⇥ hold / tap, two Spaces, rebinding)");
  ResetXenon(e);
  xenon::EnsureShortcuts();
  XNShortcutStore* store = XNShortcutStore.shared;
  [store resetAll];
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  XNBrowserWindowController* c = host ? host.shell : e.c;
  NSWindow* w = c.window;
  XNTabSwitcher* sw = c.tabSwitcher;
  const NSEventModifierFlags ctrl = NSEventModifierFlagControl;
  const NSEventModifierFlags ctrlShift = ctrl | NSEventModifierFlagShift;

  // Chromium's Next / Previous Tab lose ⌃⇥ / ⌃⇧⇥ (shown on Xenon's switcher).
  XNShortcutApplyToMainMenu();
  NSMenuItem* cycle = MainMenuItem(NSApp.mainMenu, ^BOOL(NSMenuItem* i) {
    return i.tag == IDC_CYCLE_TO_NEXT_TAB && i.action == NSSelectorFromString(@"commandDispatch:");
  });
  Check(!cycle || cycle.keyEquivalent.length == 0,
        [NSString stringWithFormat:@"tab-switcher: Chromium's Next Tab menu item has no ⌃⇥ (key \"%@\")",
                                   cycle.keyEquivalent]);
  Check([[store comboForCommand:@"tab.recent.next"].canonicalString isEqualToString:@"⌃⇥"] &&
            [[store comboForCommand:@"tab.recent.previous"].canonicalString isEqualToString:@"⌃⇧⇥"] &&
            ![store comboForCommand:@"tab.next"],
        @"tab-switcher: registry defaults ⌃⇥ / ⌃⇧⇥, Next Tab unbound");

  // Home: eight tabs, visited out of sidebar order.
  NSArray* colors = @[ @"red", @"orange", @"gold", @"green", @"teal", @"blue", @"purple" ];
  for (NSUInteger i = 0; i < colors.count; ++i) {
    OpenPage(e, [NSString stringWithFormat:@"H%lu", (unsigned long)i + 1], colors[i]);
  }
  XNSpace* home = e.model.store.space;
  for (NSString* name in @[ @"H3", @"H1", @"H6", @"H2", @"H5" ]) {
    XNTab* tab = TabTitled(home, name);
    [e.model selectTab:tab];
    WaitFor(^{ return e.model.store.activeTab == tab; }, 5);
    Spin(0.3);  // Chromium takes the preview of the tab being left.
  }
  NSString* order = TabNames([e.model.store.recentTabs subarrayWithRange:NSMakeRange(0, 7)]);
  Check([order isEqualToString:@"H5,H2,H6,H1,H3,H7,H4"],
        [NSString stringWithFormat:@"tab-switcher: Home lists tabs by last visit (%@)", order]);

  // The page never sees the switcher's keys (control: a plain key reaches it).
  content::WebContents* page = e.strip->GetActiveWebContents();
  [w makeFirstResponder:page->GetRenderWidgetHostView()->GetNativeView().GetNativeNSView()];
  EvalJS(page, @"window.xnKeys = []; addEventListener('keydown', e => xnKeys.push(e.key), true); 'ok'");
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Check(sw.active && sw.panel.window == w && sw.panel.subviews.firstObject.layer.animationKeys.count == 0 &&
            sw.selectedIndex == 1 && sw.tabs.count == 6 &&
            [TabNames(sw.tabs) isEqualToString:@"H5,H2,H6,H1,H3,H7"],
        [NSString stringWithFormat:@"tab-switcher: ⌃⇥ shows the panel at once, not animated, on the previous tab, six most recent (%@)",
                                   TabNames(sw.tabs)]);
  Send(c, TabKey(w, NSEventTypeKeyUp, ctrl));
  Send(c, ShortcutKey(w, ctrl, @"\x1b", 53));
  Send(c, FlagsKey(w, 0));
  Spin(0.3);
  Check(!sw.active && !sw.panel && e.model.store.activeTab == TabTitled(home, @"H5"),
        @"tab-switcher: Esc cancels (no switch)");
  // Same-document navigations never show the tab's loading state (Chrome's
  // ShouldShowLoadingUI()); a pending real navigation does not run here.
  EvalJS(page, @"history.pushState({}, '', '#spa'); location.hash = 'two'; 'ok'");
  Spin(0.3);
  Check(!e.model.store.activeTab.loading && !page->ShouldShowLoadingUI(),
        @"tab-switcher: pushState / fragment navigations do not set the tab loading");
  Send(c, ShortcutKey(w, 0, @"x", 7));
  NSString* keys = EvalJS(page, @"xnKeys.join(',')");
  Check(keys && [keys rangeOfString:@"Tab"].location == NSNotFound &&
            [keys rangeOfString:@"Escape"].location == NSNotFound,
        [NSString stringWithFormat:@"tab-switcher: the page saw no ⌃⇥ / Esc keydown (page keys: %@)", keys]);
  Note([NSString stringWithFormat:@"tab-switcher: control key reached the page: %d",
                                  [keys containsString:@"x"]]);

  // Hold ⌃: ⇥ shows the panel, ⇥ advances, ⇧⇥ goes back and wraps, release switches.
  const NSUInteger shownBefore = sw.panelShowCount;
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Spin(0.4);
  Check(sw.panel.window == w && sw.panelShowCount == shownBefore + 1 && sw.cards.count == 6 &&
            sw.cards[1].selected && [PageName(sw.cards[1].tab) isEqualToString:@"H2"],
        @"tab-switcher: held, the panel shows six cards with H2 selected");
  Check(WaitFor(^{ return sw.cards[0].showsThumbnail && sw.cards[1].showsThumbnail; }, 3),
        [NSString stringWithFormat:@"tab-switcher: previews for the shown tab (surface copy) and the previous "
                                   @"one (Chromium's tab preview): %d %d",
                                   sw.cards[0].showsThumbnail, sw.cards[1].showsThumbnail]);
  Note([NSString stringWithFormat:@"tab-switcher: cards with previews: %lu of 6",
                                  (unsigned long)[[sw.cards valueForKey:@"showsThumbnail"]
                                      indexesOfObjectsPassingTest:^BOOL(id v, NSUInteger, BOOL*) {
                                        return [v boolValue];
                                      }].count]);
  {
    NSView* glass = sw.panel.subviews.firstObject;
    NSRect pr = [glass convertRect:glass.bounds toView:nil];
    NSRect wr = [w.contentView convertRect:w.contentView.bounds toView:nil];
    Check(std::fabs(NSMidX(pr) - NSMidX(wr)) <= 1 && std::fabs(NSMidY(pr) - NSMidY(wr)) <= 1 &&
              NSContainsRect(wr, pr),
          [NSString stringWithFormat:@"tab-switcher: the panel %@ is centred in the window %@",
                                     NSStringFromRect(pr), NSStringFromRect(wr)]);
  }
  Snapshot(w, @"tab-switcher");
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Check(sw.selectedIndex == 2, @"tab-switcher: ⇥ advances");
  for (int i = 0; i < 3; ++i) {
    Send(c, TabKey(w, NSEventTypeKeyDown, ctrlShift));
  }
  {
    NSColor* want = c.loadingBar.barColor ?: XNTheme.accent;
    XNTabSwitcherCard* sel = sw.cards[5];
    Check([sel.selectionColor isEqual:want] && [sel.borderColor isEqual:want],
          @"tab-switcher: the selected card is ringed in the Space colour");
    Check(sw.cards.firstObject.titleLabel != nil && !sw.cards.firstObject.titleLabel.fading,
          @"tab-switcher: short titles do not fade");
  }
  Check(sw.selectedIndex == 5 && sw.cards[5].selected, @"tab-switcher: ⇧⇥ goes back and wraps to the last card");
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrlShift));
  Check(sw.selectedIndex == 4, @"tab-switcher: ⇧⇥ again");
  Send(c, FlagsKey(w, 0));
  Check(WaitFor(^{ return e.model.store.activeTab == TabTitled(home, @"H3"); }, 5) && !sw.active && !sw.panel,
        @"tab-switcher: releasing ⌃ shows the selected tab (H3) and closes");

  // A quick tap toggles to the previous tab and back.
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Send(c, TabKey(w, NSEventTypeKeyUp, ctrl));
  Send(c, FlagsKey(w, 0));
  Check(WaitFor(^{ return e.model.store.activeTab == TabTitled(home, @"H5"); }, 5),
        @"tab-switcher: a quick tap goes to the previous tab (H5)");
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Send(c, FlagsKey(w, 0));
  Spin(0.4);
  Check(e.model.store.activeTab == TabTitled(home, @"H3") && !sw.active && !sw.panel,
        @"tab-switcher: a second tap toggles back (H3); no panel left");

  // A click on a card.
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Spin(0.4);
  XNTabSwitcherCard* card = sw.cards.count > 3 ? sw.cards[3] : nil;
  XNTab* picked = card.tab;
  if (card) {
    ClickAt(c, CenterInWindow(card));
  }
  Check(WaitFor(^{ return picked && e.model.store.activeTab == picked; }, 5) && !sw.active,
        [NSString stringWithFormat:@"tab-switcher: clicking a card shows its tab (%@)", PageName(picked)]);
  NSArray<XNTab*>* homeRecent = e.model.store.recentTabs;

  // A second Space has its own tabs and history; switching closes the panel.
  BrowserWindowInterface* isoB = host ? AddSharedSpace(e, host, @"Iso") : nullptr;
  Check(isoB != nullptr, @"tab-switcher: Iso Space added");
  if (!isoB) {
    ResetXenon(e);
    return;
  }
  for (NSString* name in @[ @"I1", @"I2", @"I3" ]) {
    OpenPage(e, name, @"silver");
  }
  XNSpace* iso = e.model.store.space;
  [e.model selectTab:TabTitled(iso, @"I1")];
  WaitFor(^{ return e.model.store.activeTab == TabTitled(iso, @"I1"); }, 5);
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Spin(0.4);
  BOOL onlyIso = sw.active && sw.tabs.count >= 4;
  for (XNTab* tab in sw.tabs) {
    onlyIso &= [iso.tabs indexOfObjectIdenticalTo:tab] != NSNotFound;
  }
  Check(onlyIso && [PageName(sw.tabs[1]) isEqualToString:@"I3"],
        [NSString stringWithFormat:@"tab-switcher: Iso lists only its own tabs, by last visit (%@)",
                                   TabNames(sw.tabs)]);
  Check(SwitchToSpace(e, @"Home") && !sw.active && !sw.panel,
        @"tab-switcher: a Space switch closes the panel");
  Check([e.model.store.recentTabs isEqualToArray:homeRecent],
        @"tab-switcher: Home's history is unchanged by Iso's");
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrl));
  Check(sw.active && [sw.tabs isEqualToArray:[homeRecent subarrayWithRange:NSMakeRange(0, 6)]],
        [NSString stringWithFormat:@"tab-switcher: back in Home it uses Home's history (%@)", TabNames(sw.tabs)]);
  XNTab* homePrevious = homeRecent[1];
  Send(c, FlagsKey(w, 0));
  Check(WaitFor(^{ return e.model.store.activeTab == homePrevious; }, 5),
        @"tab-switcher: the tap in Home shows Home's previous tab");

  // Rebinding (Settings > Shortcuts): ⌃⌥⇥ holds ⌃⌥ (releasing either
  // commits); ⌃⇥ no longer opens it.
  const NSEventModifierFlags ctrlOpt = ctrl | NSEventModifierFlagOption;
  Check([store setCombo:[XNKeyCombo comboFromString:@"⌃⌥⇥"] forCommand:@"tab.recent.next"].ok,
        @"tab-switcher: Next Recent Tab rebinds to ⌃⌥⇥");
  Check(![c interceptEvent:TabKey(w, NSEventTypeKeyDown, ctrl)] && !sw.active,
        @"tab-switcher: the old ⌃⇥ no longer opens it");
  XNTab* beforeAlt = e.model.store.activeTab;
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrlOpt));
  Spin(0.4);
  Check(sw.active && sw.panel && [XNShortcutLastPerformedCommandID() isEqualToString:@"tab.recent.next"],
        @"tab-switcher: ⌃⌥⇥ opens it");
  Send(c, TabKey(w, NSEventTypeKeyDown, ctrlOpt));
  Check(sw.selectedIndex == 2, @"tab-switcher: ⌃⌥⇥ again advances");
  Send(c, FlagsKey(w, ctrl));  // ⌥ up, ⌃ still down.
  Check(WaitFor(^{ return e.model.store.activeTab != beforeAlt; }, 5) && !sw.active,
        @"tab-switcher: releasing ⌥ (⌃ still down) switches");
  [store resetAll];
  ResetXenon(e);
}
