// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// `--xenon-selftest=external-protocol`: Xenon's "Open <App>?" card
// (xn_chromium_external_protocol.mm). Included by xn_selftest.mm. A made-up
// scheme, and ExternalProtocolHandler's test delegate takes every launch: no
// app is ever opened.

class FakeProtocolDelegate : public ExternalProtocolHandler::Delegate {
 public:
  FakeProtocolDelegate() { ExternalProtocolHandler::SetDelegateForTesting(this); }
  ~FakeProtocolDelegate() override {
    ExternalProtocolHandler::SetDelegateForTesting(nullptr);
  }
  scoped_refptr<shell_integration::DefaultSchemeClientWorker> CreateShellWorker(
      const GURL& url) override {
    return nullptr;
  }
  ExternalProtocolHandler::BlockState GetBlockState(const std::string&,
                                                    Profile*) override {
    return ExternalProtocolHandler::UNKNOWN;
  }
  void BlockRequest() override {}
  void RunExternalProtocolDialog(const GURL&,
                                 content::WebContents*,
                                 ui::PageTransition,
                                 bool,
                                 const std::optional<url::Origin>&,
                                 const std::u16string&) override {}
  void LaunchUrlWithoutSecurityCheck(const GURL& url,
                                     content::WebContents*) override {
    launched.push_back(url.spec());
  }
  void FinishedProcessingCheck() override {}

  std::vector<std::string> launched;
};

// Resolutions counted by ExternalProtocolHandler's own histogram.
int HandleStateCount(ExternalProtocolHandler::HandleState state) {
  base::HistogramBase* h = base::StatisticsRecorder::FindHistogram(
      ExternalProtocolHandler::kHandleStateMetric);
  return h ? h->SnapshotSamples()->GetCount(state) : 0;
}

// A key press as -[NSApplication sendEvent:] routes it: key equivalents, then
// the first responder.
void RoutedKey(NSWindow* w, NSString* chars, unsigned short code, BOOL repeat = NO) {
  NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                location:NSZeroPoint
                           modifierFlags:0
                               timestamp:NSProcessInfo.processInfo.systemUptime
                            windowNumber:w.windowNumber
                                 context:nil
                              characters:chars
             charactersIgnoringModifiers:chars
                               isARepeat:repeat
                                 keyCode:code];
  if (![w performKeyEquivalent:e]) {
    [w sendEvent:e];
  }
  Spin(0.2);
}

// New top level windows are Chromium's views dialog.
NSUInteger VisibleWindowCount() {
  NSUInteger n = 0;
  for (NSWindow* w in NSApp.windows) {
    n += w.visible ? 1 : 0;
  }
  return n;
}

void RunExternalProtocolScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: external protocol prompt");
  ResetXenon(e);
  FakeProtocolDelegate fake;
  FakeProtocolDelegate* f = &fake;
  __block XNBrowserWindowController* c = e.c;
  TabStripModel* strip = e.strip;
  Profile* profile = e.b->GetProfile();
  const std::optional<url::Origin> secure =
      url::Origin::Create(GURL("https://shop.example.com"));
  const std::optional<url::Origin> insecure =
      url::Origin::Create(GURL("http://shop.example.com"));
  const std::u16string app = u"Xenon Test App";

  auto load = ^(NSString* name) {
    [e.model navigateActiveTabTo:PageURL(name, @"white")];
    WaitFor(^{ return ActiveTitle(strip) == name.UTF8String && ActiveDoneLoading(strip); }, 10);
    Spin(0.3);
  };
  load(@"ext");
  content::WebContents* page = strip->GetActiveWebContents();
  auto run = [&](content::WebContents* contents, const char* url,
                 const std::optional<url::Origin>& origin) {
    ExternalProtocolHandler::RunExternalProtocolDialog(
        GURL(url), contents, ui::PAGE_TRANSITION_LINK, true, false, origin,
        content::WeakDocumentPtr(), app);
    Spin(0.3);
  };
  auto card = ^XNPermissionPromptView* { return c.pageModalViews.lastObject; };
  auto shownCount = ^(NSUInteger n) {
    return WaitFor(^{ return c.pageModalViews.count == n; }, 6);
  };
  auto active = ^bool(content::WebContents* contents) {
    return web_modal::WebContentsModalDialogManager::FromWebContents(contents)
        ->IsDialogActive();
  };
  auto canOpen = ^{ Spin(NSEvent.doubleClickInterval + 0.15); };
  auto launches = ^{ return f->launched.size(); };
  auto allowed = [&](const std::optional<url::Origin>& origin) {
    return ExternalProtocolHandler::GetBlockState("xenontest", &*origin, profile) ==
           ExternalProtocolHandler::DONT_BLOCK;
  };
  int cancels = HandleStateCount(ExternalProtocolHandler::DONT_LAUNCH);
  auto cancelled = [&](NSString* name) {
    const int now = HandleStateCount(ExternalProtocolHandler::DONT_LAUNCH);
    Check(now == cancels + 1 && launches() == 0,
          [NSString stringWithFormat:@"external: %@ cancels once, launches nothing (%d, %zu)",
                                     name, now - cancels, launches()]);
    cancels = now;
  };

  // The card.
  const NSUInteger windows = VisibleWindowCount();
  run(page, "xenontest:one", secure);
  Check(shownCount(1) && VisibleWindowCount() == windows && active(page),
        @"external: Xenon's card shows, no Chromium dialog, the tab is modal");
  XNPermissionPromptView* view = card();
  Check([view.titleLabel.stringValue isEqualToString:@"Open Xenon Test App?"] &&
            [view.lineLabels.firstObject.stringValue containsString:@"shop.example.com"],
        [NSString stringWithFormat:@"external: title '%@', message '%@'", view.titleLabel.stringValue,
                                   view.lineLabels.firstObject.stringValue]);
  Check([view.blockButton.keyEquivalent isEqualToString:@"\r"] &&
            view.allowButton.keyEquivalent.length == 0 &&
            c.window.firstResponder == view.blockButton,
        @"external: Cancel is the default and has the keyboard");
  Check(view.checkbox && view.checkbox.state == NSControlStateValueOff,
        @"external: the 'always allow' checkbox shows, unchecked");
  NSRect cardRect = [view convertRect:view.bounds toView:nil];
  Check(NSContainsRect([c.window convertRectFromScreen:gfx::ScreenRectToNSRect(
                                                           page->GetContainerBounds())],
                       cardRect),
        [NSString stringWithFormat:@"external: the card lies over its page %@", NSStringFromRect(cardRect)]);
  SnapshotAppearances(c.window, @"external-protocol");
  [view.blockButton performClick:nil];
  Check(shownCount(0) && !active(page), @"external: Cancel closes the card");
  cancelled(@"Cancel");

  run(page, "xenontest:esc", secure);
  shownCount(1);
  RoutedKey(c.window, @"\x1b", 53);
  Check(shownCount(0), @"external: Esc closes the card");
  cancelled(@"Esc");

  run(page, "xenontest:return", secure);
  shownCount(1);
  canOpen();
  RoutedKey(c.window, @"\r", 36);
  Check(shownCount(0), @"external: Return closes the card");
  cancelled(@"Return");

  run(page, "xenontest:return-open", secure);
  shownCount(1);
  canOpen();
  [c.window makeFirstResponder:card().allowButton];
  RoutedKey(c.window, @"\r", 36);
  shownCount(0);
  cancelled(@"Return with Open focused");

  // Input protection.
  run(page, "xenontest:open", secure);
  shownCount(1);
  view = card();
  [view.allowButton performClick:nil];
  Check(launches() == 0 && c.pageModalViews.count == 1,
        @"external: Open is ignored right after the card appears");
  Spin(NSEvent.doubleClickInterval * 0.7);
  [view.allowButton performClick:nil];
  Spin(NSEvent.doubleClickInterval * 0.6);
  [view.allowButton performClick:nil];
  Check(launches() == 0, @"external: rapid repeated clicks stay ignored");
  canOpen();
  [c.window makeFirstResponder:view.allowButton];
  RoutedKey(c.window, @" ", 49, YES);
  Check(launches() == 0, @"external: a held key does not open");
  canOpen();
  [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification
                                                    object:c.window];
  [view.allowButton performClick:nil];
  Check(launches() == 0, @"external: the window becoming key re-arms the protection");
  canOpen();
  {
    const NSRect over = [c.window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
    NSPanel* pip = [[NSPanel alloc] initWithContentRect:over
                                              styleMask:NSWindowStyleMaskBorderless |
                                                        NSWindowStyleMaskNonactivatingPanel
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    pip.releasedWhenClosed = NO;
    pip.level = NSFloatingWindowLevel;
    pip.backgroundColor = NSColor.blackColor;
    [pip setFrame:over display:YES];
    [pip orderFrontRegardless];
    Spin(0.3);
    [view.allowButton performClick:nil];
    Check(launches() == 0, @"external: Open is ignored under a floating (PiP) window");
    [pip orderOut:nil];
    Spin(0.3);
    [view.allowButton performClick:nil];
    Check(launches() == 0, @"external: ... and re-armed when it moves away");
    [pip close];
  }
  canOpen();
  const int opened = HandleStateCount(ExternalProtocolHandler::LAUNCH);
  NSButton* open = view.allowButton;
  [open performClick:nil];
  [open performClick:nil];
  Check(shownCount(0) && launches() == 1 && f->launched.back() == "xenontest:open" &&
            HandleStateCount(ExternalProtocolHandler::LAUNCH) == opened + 1 && !allowed(secure),
        @"external: Open launches once, remembers nothing unchecked");

  // Remember.
  run(page, "xenontest:checked-cancel", secure);
  shownCount(1);
  [card().checkbox performClick:nil];
  [card().blockButton performClick:nil];
  Check(!allowed(secure) && launches() == 1, @"external: checked then Cancel stores nothing");
  cancels = HandleStateCount(ExternalProtocolHandler::DONT_LAUNCH);
  run(page, "xenontest:remember", secure);
  shownCount(1);
  [card().checkbox performClick:nil];
  canOpen();
  [card().allowButton performClick:nil];
  Check(shownCount(0) && launches() == 2 && allowed(secure) && !allowed(insecure),
        @"external: checked + Open remembers the origin and scheme");
  ExternalProtocolHandler::ClearData(profile);

  // No checkbox.
  run(page, "xenontest:http", insecure);
  Check(shownCount(1) && !card().checkbox, @"external: no checkbox for an untrustworthy origin");
  [card().blockButton performClick:nil];
  run(page, "xenontest:none", std::nullopt);
  Check(shownCount(1) && !card().checkbox, @"external: no checkbox without an origin");
  [card().blockButton performClick:nil];
  profile->GetPrefs()->SetBoolean(prefs::kExternalProtocolDialogShowAlwaysOpenCheckbox, false);
  run(page, "xenontest:policy", secure);
  Check(shownCount(1) && !card().checkbox, @"external: no checkbox when the policy hides it");
  [card().blockButton performClick:nil];
  profile->GetPrefs()->ClearPref(prefs::kExternalProtocolDialogShowAlwaysOpenCheckbox);
  f->launched.clear();
  cancels = HandleStateCount(ExternalProtocolHandler::DONT_LAUNCH);

  // Two requests of one tab: one card, then the next; each its own URL.
  run(page, "xenontest:first", secure);
  run(page, "xenontest:second", secure);
  Check(shownCount(1), @"external: a second request does not stack");
  [card().blockButton performClick:nil];
  cancelled(@"the first of two");
  Check(shownCount(1), @"external: the second follows");
  canOpen();
  [card().allowButton performClick:nil];
  Check(shownCount(0) && launches() == 1 && f->launched.back() == "xenontest:second",
        @"external: the second opens its own URL");
  f->launched.clear();

  // Tab switch, then close.
  run(page, "xenontest:switch", secure);
  shownCount(1);
  canOpen();
  [e.model addNewTabWithURL:PageURL(@"other", @"wheat")];
  Check(shownCount(0) && active(page), @"external: hidden with its tab, still pending");
  strip->ActivateTabAt(strip->GetIndexOfWebContents(page));
  Check(shownCount(1), @"external: back with its tab");
  [card().allowButton performClick:nil];
  Check(launches() == 0 && c.pageModalViews.count == 1, @"external: shown again, protected again");
  strip->CloseWebContentsAt(strip->GetIndexOfWebContents(page), TabCloseTypes::CLOSE_NONE);
  Check(shownCount(0), @"external: closing the tab takes the card");
  cancelled(@"tab close");

  // A background tab's request waits for the tab.
  load(@"fg");
  page = strip->GetActiveWebContents();
  [e.model addNewTabWithURL:PageURL(@"front", @"wheat")];
  Spin(0.5);
  run(page, "xenontest:background", secure);
  Check(c.pageModalViews.count == 0 && active(page), @"external: a background tab shows nothing yet");
  strip->ActivateTabAt(strip->GetIndexOfWebContents(page));
  Check(shownCount(1), @"external: ... until it is selected");

  // Navigation away (as Chromium's web modals).
  load(@"away");
  Check(shownCount(0) && !active(page), @"external: a cross-site navigation dismisses it");
  cancelled(@"navigation");

  // With a permission prompt showing.
  ResetPermissions(profile);
  [e.model navigateActiveTabTo:PermissionPageURL()];
  WaitFor(^{ return ActiveTitle(strip) == "perm" && ActiveDoneLoading(strip); }, 10);
  Spin(0.3);
  RunJS(page, @"ask()", false);
  Check(WaitFor(^{ return c.permissionPromptView != nil; }, 6), @"external: a permission prompt is up");
  run(page, "xenontest:perm", secure);
  Check(shownCount(1) && c.permissionPromptView == nil, @"external: the card takes its place");
  SnapshotAppearances(c.window, @"external-protocol-over-permission");
  RoutedKey(c.window, @"\r", 36);
  Check(shownCount(0) && WaitFor(^{ return c.permissionPromptView != nil; }, 4) &&
            ActiveTitle(strip) == "perm",
        @"external: Return cancels only the card; the permission prompt returns, undecided");
  Check(c.window.firstResponder != c.permissionPromptView.allowButton,
        @"external: the returned prompt does not take the keyboard");
  RoutedKey(c.window, @"\r", 36, YES);
  cancelled(@"Return over a permission prompt");
  [c.permissionPromptView.closeButton performClick:nil];
  Spin(0.3);

  // Split view: over its own pane.
  ResetXenon(e);
  load(@"left");
  content::WebContents* left = strip->GetActiveWebContents();
  [e.model addNewTabWithURL:PageURL(@"right", @"wheat")];
  Spin(0.5);
  strip->AddToNewSplit({strip->GetIndexOfWebContents(left)},
                       split_tabs::SplitTabVisualData(),
                       split_tabs::SplitTabCreatedSource::kTabContextMenu);
  Spin(1);
  run(left, "xenontest:split", secure);
  Check(shownCount(1), @"external: split view, the other pane's card shows");
  if (card()) {
    NSRect pane = [c.window convertRectFromScreen:gfx::ScreenRectToNSRect(left->GetContainerBounds())];
    cardRect = [card() convertRect:card().bounds toView:nil];
    Check(fabs(NSMidX(cardRect) - NSMidX(pane)) < 2,
          [NSString stringWithFormat:@"external: centred on its pane %@ in %@",
                                     NSStringFromRect(cardRect), NSStringFromRect(pane)]);
    Snapshot(c.window, @"external-protocol-split");
    [card().blockButton performClick:nil];
  }
  cancelled(@"split pane Cancel");

  // Another Space.
  ResetXenon(e);
  load(@"home");
  page = strip->GetActiveWebContents();
  run(page, "xenontest:space", secure);
  shownCount(1);
  [e.model addSpaceNamed:@"Work" emoji:@"💼"];
  Check(FollowNewSpace(e, @"Work"), @"external: a second Space");
  c = e.c;
  Check(shownCount(0), @"external: another Space does not show Home's card");
  Check(SwitchToSpace(e, @"Home"), @"external: back Home");
  c = e.c;
  Check(shownCount(1), @"external: Home's card is back");
  [card().blockButton performClick:nil];
  cancelled(@"after a Space switch");

  // A window Xenon does not draw keeps Chromium's dialog.
  ResetXenon(e);
  load(@"opener");
  RunJS(strip->GetActiveWebContents(),
        @"w=window.open('about:blank','xnext','popup,width=600,height=500');", true);
  WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_POPUP) != nullptr; }, 10);
  if (BrowserWindowInterface* popup = BrowserOfType(BrowserWindowInterface::TYPE_POPUP)) {
    Spin(1);
    content::WebContents* contents = popup->GetTabStripModel()->GetActiveWebContents();
    const NSUInteger before = VisibleWindowCount();
    run(contents, "xenontest:popup", secure);
    Spin(0.5);
    Check(c.pageModalViews.count == 0 && active(contents) && VisibleWindowCount() > before,
          @"external: a popup window keeps Chromium's dialog");
    popup->GetWindow()->Close();
    WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_POPUP) == nullptr; }, 10);
    cancels = HandleStateCount(ExternalProtocolHandler::DONT_LAUNCH);
  } else {
    Check(false, @"external: popup window");
  }

  // A private window draws it too; closing the window with the card up.
  chrome::ExecuteCommand(e.b, IDC_NEW_INCOGNITO_WINDOW);
  auto isPrivate = ^bool(XenonWindow* x) {
    return x->browser()->GetProfile()->IsOffTheRecord();
  };
  WaitFor(^{ return XenonWindowWhere(isPrivate) != nullptr; }, 10);
  if (XenonWindow* xi = XenonWindowWhere(isPrivate)) {
    Spin(1);
    XNBrowserWindowController* ci = xi->controller();
    BrowserWindowInterface* pb = xi->browser();
    // Its new tab page first: that commit would dismiss the request.
    WaitFor(^{ return ActiveDoneLoading(pb->GetTabStripModel()); }, 10);
    Spin(1);
    run(pb->GetTabStripModel()->GetActiveWebContents(), "xenontest:private", secure);
    Check(WaitFor(^{ return ci.pageModalViews.count == 1; }, 6), @"external: private window card");
    Snapshot(ci.window, @"external-protocol-private");
    pb->GetWindow()->Close();
    WaitFor(^{ return XenonWindowWhere(isPrivate) == nullptr; }, 10);
    Spin(0.5);
    cancelled(@"window close");
  } else {
    Check(false, @"external: private window");
  }
  Check(launches() == 0, @"external: nothing launched at the end");
  ResetPermissions(profile);
  ResetXenon(e);
}
