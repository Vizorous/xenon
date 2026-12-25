// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// `--xenon-selftest=peek`: Arc-style Peek (chromium/xn_link_peek.h). Included
// by xn_selftest.mm (anonymous namespace, its helpers). Fixture pages
// xn-peek*.html on the fixture server; 127.0.0.1 and localhost are two
// sites. In-process synthesized events only.

void RunPeek() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: peek");
  if (PageBase().empty()) {
    Check(false, @"peek: needs --xenon-selftest-page-base (fixture server)");
    return;
  }
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  const std::string url = PageBase() + "xn-peek.html";

  [e.model addNewTabWithURL:base::SysUTF8ToNSString(url)];
  WaitFor(^{ return ActiveTitle(strip) == "peek-a" && ActiveDoneLoading(strip); }, 10);
  Check(ActiveTitle(strip) == "peek-a", @"peek: fixture page loaded");
  [e.model togglePinOnActiveTab];
  Spin(0.3);
  content::WebContents* page = strip->GetActiveWebContents();
  Check(LinkPeek::IsPinnedOrFavorite(page), @"peek: the fixture tab is pinned");
  const int tabs0 = strip->count();

  auto title = ^std::string(content::WebContents* wc) {
    return wc ? base::UTF16ToUTF8(wc->GetTitle()) : std::string();
  };
  auto setTitle = ^(content::WebContents* wc, const char* t) {
    RunJS(wc, [NSString stringWithFormat:@"document.title='%s'", t], false);
    WaitFor(^{ return title(wc) == t; }, 3);
  };
  // A link's centre in window coordinates (its rect from the page).
  auto linkCenter = ^NSPoint(content::WebContents* wc, NSString* linkId) {
    RunJS(wc, [NSString stringWithFormat:@"rect('%@')", linkId], false);
    WaitFor(^{ return title(wc).rfind("rect:", 0) == 0; }, 5);
    NSArray<NSString*>* parts = [base::SysUTF8ToNSString(title(wc).substr(5))
        componentsSeparatedByString:@","];
    setTitle(wc, "peek-a");
    if (parts.count != 4) {
      return NSMakePoint(NAN, NAN);
    }
    NSView* pageView = wc->GetNativeView().GetNativeNSView();
    const NSRect css = NSMakeRect(parts[0].doubleValue, parts[1].doubleValue,
                                  parts[2].doubleValue, parts[3].doubleValue);
    NSRect v = NSMakeRect(NSMinX(css),
                          pageView.isFlipped ? NSMinY(css)
                                             : NSHeight(pageView.bounds) - NSMaxY(css),
                          NSWidth(css), NSHeight(css));
    const NSRect r = [pageView convertRect:v toView:nil];
    return NSMakePoint(NSMidX(r), NSMidY(r));
  };
  // A click (optionally with modifiers) delivered to the view the window
  // hit-tests, as DirectClick.
  auto clickWith = ^NSView*(NSPoint p, NSEventModifierFlags flags) {
    NSView* hit = [FrameView(w) hitTest:p];
    Note([NSString stringWithFormat:@"peek click %@ flags %lx -> %@", NSStringFromPoint(p),
                                    (unsigned long)flags, hit.className]);
    if (!hit) {
      return nil;
    }
    for (NSEventType type : {NSEventTypeLeftMouseDown, NSEventTypeLeftMouseUp}) {
      NSEvent* ev = [NSEvent mouseEventWithType:type
                                       location:p
                                  modifierFlags:flags
                                      timestamp:NSProcessInfo.processInfo.systemUptime
                                   windowNumber:w.windowNumber
                                        context:nil
                                    eventNumber:0
                                     clickCount:1
                                       pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
      if (type == NSEventTypeLeftMouseDown) {
        [hit mouseDown:ev];
      } else {
        [hit mouseUp:ev];
      }
    }
    Spin(0.1);
    return hit;
  };
  auto peekOf = ^LinkPeek* { return LinkPeek::ForBrowser(b); };
  auto peekTitle = ^std::string {
    LinkPeek* p = peekOf();
    return p ? title(p->contents()) : std::string();
  };
  auto downs = ^int {
    RunJS(page, @"count()", false);
    WaitFor(^{ return title(page).rfind("downs:", 0) == 0; }, 5);
    const int n = atoi(title(page).substr(MIN((size_t)6, title(page).size())).c_str());
    setTitle(page, "peek-a");
    return n;
  };

  // 1. Same-site link in a pinned tab: navigates in place.
  const NSPoint same = linkCenter(page, @"same");
  clickWith(same, 0);
  WaitFor(^{ return title(page) == "peek-b"; }, 10);
  Check(title(page) == "peek-b" && !peekOf() && !c.linkPeek && strip->count() == tabs0,
        [NSString stringWithFormat:@"peek: a same-site link in a pinned tab navigates the tab "
                                   @"(title %s, peek %d)",
                                   title(page).c_str(), peekOf() != nullptr]);
  page->GetController().GoBack();
  WaitFor(^{ return title(page) == "peek-a" && !page->IsLoading(); }, 10);

  // 2. Cross-site link in a pinned tab: a peek, the tab stays.
  const NSPoint cross = linkCenter(page, @"cross");
  clickWith(cross, 0);
  WaitFor(^{ return peekTitle() == "peek-b" && !peekOf()->contents()->IsLoading(); }, 10);
  LinkPeek* peek = peekOf();
  Check(peek && peekTitle() == "peek-b" &&
            peek->contents()->GetLastCommittedURL().host() == "localhost",
        [NSString stringWithFormat:@"peek: a cross-site link in a pinned tab opens a peek (%s)",
                                   peek ? peek->contents()->GetVisibleURL().spec().c_str() : "none"]);
  Check(title(page) == "peek-a" && strip->count() == tabs0 &&
            strip->GetActiveWebContents() == page,
        @"peek: the pinned tab stays on its page; no new tab");
  Spin(0.4);
  XNLinkPeekView* view = c.linkPeek;
  Check(view && view.superview && view == (peek ? peek->view() : nil),
        @"peek: the card is shown over the page");
  if (view) {
    const NSRect card = view.cardRect;
    const CGFloat fw = NSWidth(card) / NSWidth(view.bounds);
    const CGFloat fh = NSHeight(card) / NSHeight(view.bounds);
    // Near full height (the card spans the top bar and the page).
    Check(fw > 0.84 && fw < 0.93 && fh > 0.93 && fh <= 1.0,
          [NSString stringWithFormat:@"peek: the card covers ~88%% wide, near full height (%.2f x %.2f)",
                                     fw, fh]);
    Check([view.hostLabel.stringValue isEqualToString:@"localhost"],
          [NSString stringWithFormat:@"peek: the strip shows the host ('%@')",
                                     view.hostLabel.stringValue]);
    // The page hole reaches the peek page, not the page below.
    const NSRect hole = view.pageRectInWindow;
    NSView* holeHit = [FrameView(w) hitTest:NSMakePoint(NSMidX(hole), NSMidY(hole))];
    NSView* peekNative = peek ? peek->contents()->GetNativeView().GetNativeNSView() : nil;
    Check(peekNative && [holeHit isDescendantOf:peekNative],
          [NSString stringWithFormat:@"peek: the card's page hole hit-tests to the peek page (%@)",
                                     holeHit.className]);
    NSResponder* fr = w.firstResponder;
    Check(peekNative && [fr isKindOfClass:NSView.class] && [(NSView*)fr isDescendantOf:peekNative],
          [NSString stringWithFormat:@"peek: keyboard focus is in the peek (%@)", fr.className]);
  }
  Snapshot(w, @"peek-open");
  // A capture from outside (screencapture in the caller's shell) while
  // /tmp/xenon-peek-hold exists (at most 60 s).
  for (int i = 0; i < 120 && [NSFileManager.defaultManager
                                 fileExistsAtPath:@"/tmp/xenon-peek-hold"];
       ++i) {
    Spin(0.5);
  }

  // 3. A click on the dimmed page does nothing and never reaches it.
  if (view) {
    const int before = downs();
    const NSUInteger swallowed = view.swallowedEventCount;
    const NSRect bounds = RectInWindow(view);
    const NSPoint outside = NSMakePoint(NSMinX(bounds) + 12, NSMidY(bounds));
    NSView* hit = clickWith(outside, 0);
    Spin(0.4);
    Check(hit == view && peekOf() == peek && c.linkPeek == view,
          [NSString stringWithFormat:@"peek: a click outside the card leaves it open (hit %@)",
                                     hit.className]);
    const int after = downs();
    Check(after == before && view.swallowedEventCount > swallowed,
          [NSString stringWithFormat:@"peek: the page below gets no click (mousedowns %d -> %d)",
                                     before, after]);
    // Hover / mouse moves: Chromium asks the content view who is under the
    // pointer; the shield / scrim answers, never the page below.
    NSView* page_native = page->GetNativeView().GetNativeNSView();
    NSView* under = [w.contentView hitTest:[w.contentView.superview
                                               convertPoint:outside
                                                   fromView:nil]];
    Check(!under || ![under isDescendantOf:page_native],
          [NSString stringWithFormat:@"peek: the dimmed page is not hit-tested for hovers (%@)",
                                     under.className]);
  }

  // 4. Esc does not close it.
  KeyPress(w, @"\x1b", 53);
  PressKey(w, @"\x1b", 53, 0);
  Spin(0.4);
  Check(peekOf() == peek && c.linkPeek == view, @"peek: Esc leaves it open");

  // 5. Cmd+L acts on the peek's page.
  chrome::ExecuteCommand(b, IDC_FOCUS_LOCATION);
  Spin(0.4);
  Check(c.commandBar && [c.commandBar.queryText containsString:@"localhost"],
        [NSString stringWithFormat:@"peek: Cmd+L shows the peek's URL ('%@')",
                                   c.commandBar.queryText]);
  [c dismissCommandBar];
  Spin(0.2);
  Check(peekOf() == peek, @"peek: dismissing the command bar leaves the peek open");

  // 6. A second trigger navigates the same peek.
  content::WebContents* peek_contents = peek ? peek->contents() : nullptr;
  RunJS(page, @"document.getElementById('cross2').click()", true);
  WaitFor(^{ return peekTitle() == "peek-c"; }, 10);
  Check(peekOf() == peek && peekOf() && peekOf()->contents() == peek_contents &&
            peekTitle() == "peek-c" && LinkPeek::LiveCount() == 1 && strip->count() == tabs0,
        [NSString stringWithFormat:@"peek: a second trigger navigates the open peek (%s, live %d)",
                                   peekTitle().c_str(), LinkPeek::LiveCount()]);
  Check(peek_contents && peek_contents->GetController().CanGoBack(),
        @"peek: the peek has its own history (back)");

  // 7. Cmd+W closes the peek, not the tab.
  base::WeakPtr<content::WebContents> weak =
      peek_contents ? peek_contents->GetWeakPtr() : nullptr;
  PressKey(w, @"w", 13, NSEventModifierFlagCommand);
  WaitFor(^{ return !weak; }, 5);
  Check(!peekOf() && !c.linkPeek && !weak && strip->count() == tabs0 &&
            strip->GetActiveWebContents() == page,
        [NSString stringWithFormat:@"peek: Cmd+W closes the peek (destroyed %d), not the tab "
                                   @"(tabs %d -> %d)",
                                   !weak, tabs0, strip->count()]);

  // 8. Shift+click on any link (here a same-site one): a peek.
  Spin(0.3);
  clickWith(same, NSEventModifierFlagShift);
  WaitFor(^{ return peekTitle() == "peek-b"; }, 10);
  Check(peekOf() && peekTitle() == "peek-b" && strip->count() == tabs0 &&
            title(page) == "peek-a",
        [NSString stringWithFormat:@"peek: shift+click opens a peek (%s)", peekTitle().c_str()]);

  // 9. The X closes it and destroys its WebContents.
  peek = peekOf();
  weak = peek ? peek->contents()->GetWeakPtr() : nullptr;
  if (c.linkPeek) {
    ClickAt(c, CenterInWindow(c.linkPeek.closeButton));
  }
  WaitFor(^{ return !weak; }, 5);
  Check(!peekOf() && !c.linkPeek && !weak && LinkPeek::LiveCount() == 0 &&
            strip->count() == tabs0,
        @"peek: the X closes the peek and destroys its page");

  // 10. target=_blank in a pinned tab: a peek (opener kept).
  Spin(0.3);
  clickWith(linkCenter(page, @"blank"), 0);
  WaitFor(^{ return peekTitle() == "peek-b"; }, 10);
  peek = peekOf();
  // (target=_blank implies rel=noopener: no opener here; window.open below
  // keeps one.)
  Check(peek && strip->count() == tabs0,
        [NSString stringWithFormat:@"peek: target=_blank in a pinned tab opens a peek (tabs %d)",
                                   strip->count()]);

  // 11. Expand: the same WebContents becomes a tab, no reload.
  if (peek) {
    content::WebContents* wc = peek->contents();
    RunJS(wc, @"window.marker=7;document.title='marked'", false);
    WaitFor(^{ return title(wc) == "marked"; }, 5);
    Spin(0.3);
    if (c.linkPeek) {
      ClickAt(c, CenterInWindow(c.linkPeek.expandButton));
    }
    WaitFor(^{ return strip->count() == tabs0 + 1; }, 5);
    Spin(0.5);
    content::WebContents* active = strip->GetActiveWebContents();
    Check(active == wc && !peekOf() && !c.linkPeek,
          [NSString stringWithFormat:@"peek: expand promotes the same WebContents to the active "
                                     @"tab (tabs %d)",
                                     strip->count()]);
    RunJS(active, @"document.title='m'+window.marker", false);
    WaitFor(^{ return title(active) == "m7"; }, 5);
    Check(title(active) == "m7",
          [NSString stringWithFormat:@"peek: no reload on expand (page state kept: %s)",
                                     title(active).c_str()]);
    Spin(0.3);
    Check(LinkPeek::LiveCount() == 0, @"peek: the promoted peek is gone");
    XNTab* promoted = [e.model tabWhereContents:^BOOL(content::WebContents* x) {
      return x == wc;
    }];
    Check(promoted && !promoted.pinned, @"peek: the promoted page is a sidebar tab");
    chrome::ExecuteCommand(b, IDC_CLOSE_TAB);
    WaitFor(^{ return strip->count() == tabs0; }, 5);
  }

  // 12. window.open() from a user gesture in a pinned tab: a peek.
  strip->ActivateTabAt(strip->GetIndexOfWebContents(page));
  Spin(0.3);
  RunJS(page,
        [NSString stringWithFormat:@"window.open(o+'xn-peek-c.html')"], true);
  WaitFor(^{ return peekTitle() == "peek-c"; }, 10);
  Check(peekOf() && strip->count() == tabs0 && peekOf()->contents()->HasOpener(),
        @"peek: window.open() from a user click in a pinned tab opens a peek (opener kept)");
  if (LinkPeek* p = peekOf()) {
    // The page below keeps its own find bar / commands: Cmd+W again.
    weak = p->contents()->GetWeakPtr();
    chrome::ExecuteCommand(b, IDC_CLOSE_TAB);
    WaitFor(^{ return !weak; }, 5);
    Check(!weak && strip->count() == tabs0, @"peek: IDC_CLOSE_TAB closes the peek");
  }

  // 13. An unpinned tab's cross-site link navigates in place.
  [e.model addNewTabWithURL:base::SysUTF8ToNSString(url)];
  WaitFor(^{ return ActiveTitle(strip) == "peek-a" && ActiveDoneLoading(strip); }, 10);
  content::WebContents* loose = strip->GetActiveWebContents();
  if (loose != page) {
    clickWith(linkCenter(loose, @"cross"), 0);
    WaitFor(^{ return title(loose) == "peek-b"; }, 10);
    Check(title(loose) == "peek-b" && !peekOf() &&
              loose->GetLastCommittedURL().host() == "localhost",
          @"peek: a cross-site link in an unpinned tab navigates the tab");
  }

  // 14. A peek is its tab's: another tab shows normally (no card, no dim,
  // no contraction), its own tab brings it back.
  const int page_index = strip->GetIndexOfWebContents(page);
  const int loose_index = strip->GetIndexOfWebContents(loose);
  if (loose != page && page_index != TabStripModel::kNoTab &&
      loose_index != TabStripModel::kNoTab) {
    strip->ActivateTabAt(page_index);
    WaitFor(^{ return strip->GetActiveWebContents() == page; }, 5);
    RunJS(page, @"document.getElementById('cross').click()", true);
    WaitFor(^{ return peekTitle() == "peek-b" && c.linkPeek != nil; }, 10);
    LinkPeek* own = peekOf();
    XNLinkPeekView* card = c.linkPeek;
    Check(own && card && card.superview, @"peek: opened on its tab");
    strip->ActivateTabAt(strip->GetIndexOfWebContents(loose));
    WaitFor(^{ return strip->GetActiveWebContents() == loose && !c.linkPeek; }, 5);
    Check(strip->GetActiveWebContents() == loose && !c.linkPeek && !card.superview &&
              !peekOf() && LinkPeek::LiveCount() == 1,
          [NSString stringWithFormat:@"peek: another tab shows without the peek (card %d, "
                                     @"live %d)",
                                     card.superview != nil, LinkPeek::LiveCount()]);
    strip->ActivateTabAt(strip->GetIndexOfWebContents(page));
    WaitFor(^{ return c.linkPeek == card && card.superview != nil; }, 5);
    Check(peekOf() == own && c.linkPeek == card && card.superview &&
              peekTitle() == "peek-b",
          @"peek: back on its tab the peek is shown again");
    base::WeakPtr<content::WebContents> own_weak =
        own ? own->contents()->GetWeakPtr() : nullptr;
    chrome::ExecuteCommand(b, IDC_CLOSE_TAB);
    WaitFor(^{ return !own_weak; }, 5);
    Check(!own_weak && !c.linkPeek, @"peek: Cmd+W on its tab closes it");
  }

  // Expand synchronously before the page has painted or started its fade.
  auto blank = content::WebContents::Create(content::WebContents::CreateParams(b->GetProfile()));
  NSView* native = blank->GetNativeView().GetNativeNSView();
  LinkPeek* loading = LinkPeek::Adopt(b, std::move(blank), GURL());
  Check(loading && native && native.alphaValue == 0, @"peek: waiting for first paint");
  if (loading) {
    loading->Promote();
    Check(native.alphaValue == 1 && !c.linkPeek &&
              strip->GetActiveWebContents()->GetNativeView().GetNativeNSView() == native,
          @"peek: expansion before first paint restores the tab's opacity");
  }
  ResetXenon(e);
}
