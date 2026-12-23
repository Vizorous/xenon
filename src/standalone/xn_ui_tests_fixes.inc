// Copyright 2026 The Xenon Authors
// Use of this source code is governed by a BSD-style license.
//
// Included inside xn_ui_tests.mm's anonymous namespace, after
// xn_ui_tests_welcome.inc (which has the welcome helpers):
//   TestWelcomeGoodiesRules: redirect hosts, patterns, and what gets applied.
//   TestWelcomeGoodies: the welcome's "Xenon goodies" page.
//   TestSearchEngineOrder: one engine order for every profile.
//   TestInkOnAccent: the ink on each macOS accent, and the import button.
//   TestImportBrowserLogos: a bundled logo for every browser the sheet names.

// A redirect's pattern as Pathfinder judges it.
static BOOL RedirectMatches(NSString* host, NSString* url) {
  return [XNPathfinderMatcher regex:XNWelcomeRedirectPattern(host) matchesURL:url];
}

static void GoodiesType(NSTextField* field, NSString* text) {
  [field.window makeFirstResponder:field];
  NSTextView* editor = (NSTextView*)field.currentEditor;
  editor.string = text;
  [editor didChangeText];
}

static NSArray<XNPathfinderProfile*>* GoodiesSpaces(NSUInteger count) {
  return [TestProfiles() subarrayWithRange:NSMakeRange(0, count)];
}

void TestWelcomeGoodiesRules(void) {
  Note(@"scenario: welcome, redirect hosts, patterns and apply");
  NSDictionary<NSString*, NSString*>* hosts = @{
    @"github.com" : @"github.com", @" WWW.GitHub.com " : @"github.com", @"github.com." : @"github.com",
    @"https://www.github.com/a/b?c=d#e" : @"github.com", @"http://docs.google.com:8080/x" : @"docs.google.com",
    @"github.com/owner/repo" : @"github.com", @"https://bücher.example/" : @"xn--bcher-kva.example",
  };
  for (NSString* input in hosts) {
    Check([XNWelcomeRedirectHost(input) isEqualToString:hosts[input]],
          [NSString stringWithFormat:@"goodies hosts: \"%@\" is %@ (%@)", input, hosts[input],
                                     XNWelcomeRedirectHost(input)]);
  }
  for (NSString* input in @[ @"", @"   ", @"github", @"git hub.com", @"ftp://github.com", @"mailto:a@b.com",
                             @"a@github.com", @"https://", @"chrome://settings", @"*.github.com", @"127.0.0.1",
                             @"-.com" ]) {
    Check(XNWelcomeRedirectHost(input) == nil, [NSString stringWithFormat:@"goodies hosts: \"%@\" is no site", input]);
  }
  for (NSString* url in @[ @"https://github.com/", @"http://github.com", @"https://gist.github.com/x",
                           @"https://a.b.github.com:443/?q=1", @"https://GitHub.com/A", @"https://me@github.com/" ]) {
    Check(RedirectMatches(@"github.com", url), [NSString stringWithFormat:@"goodies match: %@", url]);
  }
  for (NSString* url in @[ @"https://notgithub.com/", @"https://github.com.evil.example/",
                           @"https://evil.example/github.com", @"https://evil.example/?u=https://github.com/",
                           @"https://evil.example/x://github.com/", @"https://github.com@evil.example/",
                           @"https://evil.example/?a=@github.com/", @"https://githubxcom/" ]) {
    Check(!RedirectMatches(@"github.com", url), [NSString stringWithFormat:@"goodies no match: %@", url]);
  }

  XNPathfinderStore* savedShared = XNPathfinderStore.shared;
  XNPathfinderStore* store = [[XNPathfinderStore alloc] init];
  __block NSUInteger spaces = 3;
  store.profilesProvider = ^{ return GoodiesSpaces(spaces); };
  XNPathfinderStore.shared = store;
  XNPathfinderRule* mine = [XNPathfinderRule ruleWithPattern:@"mine" mode:XNPathfinderMatchModeText
                                               targetProfile:@"Profile 2" action:XNPathfinderActionAsk];
  [store addRule:mine];
  const XNAppearanceChoice savedAppearance = XNCurrentAppearanceChoice();
  const BOOL savedPeek = XNShellState.defaultPeekEnabled;
  XNMockEngine* model = [XNMockEngine emptyEngine];

  // Untouched: nothing but the defaults' own effects.
  __block XNProfileSettings* settings = nil;
  auto load = ^{
    [model loadSettingsForProfile:model.store.space.profileIdentifier
                       completion:^(XNProfileSettings* s, NSString* error) {
                         settings = s;
                       }];
    Spin(0.2);
  };
  load();
  // The mock keeps the archive time in the test app's defaults.
  const NSTimeInterval archiveBefore = settings.archiveInterval;
  XNShellState.defaultPeekEnabled = NO;
  store.smartCheckEnabled = YES;
  store.enabled = NO;
  XNWelcomeChoices* choices = [XNWelcomeChoices defaultChoices];
  Check(!choices.pathfinderEnabled && !choices.checkAccessAcrossProfiles && choices.redirects.count == 0 &&
            !choices.archiveInterval && !choices.sidebarPeek,
        @"goodies apply: defaults choose nothing");
  XNApplyWelcomeChoices(choices, model);
  Spin(0.2);
  Check(!XNShellState.defaultPeekEnabled && store.smartCheckEnabled && !store.enabled && store.rules.count == 1 &&
            ![[model.recordedCalls componentsJoinedByString:@"|"] containsString:@"setProfileSetting 2="] &&
            settings.archiveInterval == archiveBefore,
        @"goodies apply: untouched stays untouched");

  choices.pathfinderEnabled = @YES;
  choices.checkAccessAcrossProfiles = @NO;
  choices.archiveInterval = @(7 * 86400);
  choices.sidebarPeek = @YES;
  choices.redirects = @[
    [XNWelcomeRedirect redirectWithHost:@"google.com" profileID:@"Default"],
    [XNWelcomeRedirect redirectWithHost:@"docs.google.com" profileID:@"Profile 2"],
    [XNWelcomeRedirect redirectWithHost:@"gone.example" profileID:@"Profile 9"],
  ];
  XNApplyWelcomeChoices(choices, model);
  Spin(0.2);
  load();
  Check(store.enabled && !store.smartCheckEnabled && XNShellState.defaultPeekEnabled &&
            settings.archiveInterval == 7 * 86400,
        @"goodies apply: switches, peek and archive time");
  Check(store.rules.count == 3 && [store.rules.lastObject.pattern isEqualToString:@"mine"],
        @"goodies apply: a missing target is skipped, existing rules kept");
  XNPathfinderRule* docs = store.rules.firstObject;
  Check(docs.action == XNPathfinderActionAuto && docs.mode == XNPathfinderMatchModeRegex &&
            [docs.targetProfileID isEqualToString:@"Profile 2"] && [docs.targetProfileName isEqualToString:@"Work"] &&
            [XNPathfinderMatcher indexOfFirstRuleIn:store.rules forURL:@"https://docs.google.com/d/1"] == 0 &&
            [XNPathfinderMatcher indexOfFirstRuleIn:store.rules forURL:@"https://google.com/"] == 1,
        @"goodies apply: Auto rules, the more specific host first");
  XNApplyWelcomeChoices(choices, model);
  Spin(0.2);
  Check(store.rules.count == 3, @"goodies apply: a replay adds nothing twice");
  XNShellState.defaultPeekEnabled = savedPeek;
  XNApplyAppearance(savedAppearance);
  XNPathfinderStore.shared = savedShared;
}

// The welcome on the goodies page.
static XNWelcomeController* GoodiesWelcome(NSScreen* screen, void (^done)(XNWelcomeChoices*)) {
  XNWelcomeController* welcome = [[XNWelcomeController alloc] initWithScreen:screen quiet:YES];
  [welcome showWithCompletion:done];
  WelcomeWait(^BOOL { return welcome.introComplete && welcome.startButton.alphaValue > 0.99; }, 15);
  [welcome.startButton accessibilityPerformPress];
  WelcomeWait(^BOOL { return welcome.page == 1 && !welcome.window.ignoresMouseEvents; }, 4);
  WelcomePress(welcome, @"Continue");
  WelcomeWait(^BOOL { return welcome.page == 2 && !welcome.window.ignoresMouseEvents; }, 4);
  Spin(0.5);
  return welcome;
}

static void GoodiesCommandW(NSWindow* window) {
  [window performKeyEquivalent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                                location:NSZeroPoint
                                           modifierFlags:NSEventModifierFlagCommand
                                               timestamp:0
                                            windowNumber:window.windowNumber
                                                 context:nil
                                              characters:@"w"
                             charactersIgnoringModifiers:@"w"
                                               isARepeat:NO
                                                 keyCode:13]];
}

static void GoodiesKey(NSWindow* window, NSString* key, unsigned short code) {
  [window performKeyEquivalent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                                location:NSZeroPoint
                                           modifierFlags:0
                                               timestamp:0
                                            windowNumber:window.windowNumber
                                                 context:nil
                                              characters:key
                             charactersIgnoringModifiers:key
                                               isARepeat:NO
                                                 keyCode:code]];
}

static id GoodiesControl(NSView* page, Class type, NSString* label) {
  for (NSView* v in ViewsOfClass(page, type)) {
    if ([v.accessibilityLabel isEqualToString:label]) return v;
  }
  return nil;
}

void TestWelcomeGoodies(void) {
  Note(@"scenario: welcome, Xenon goodies");
  NSScreen* screen = WelcomeTestScreen();
  if (!screen) {
    Note(@"welcome goodies: skipped, no Testing Display");
    return;
  }
  XNPathfinderStore* savedShared = XNPathfinderStore.shared;
  XNPathfinderStore* store = [[XNPathfinderStore alloc] init];
  __block NSUInteger spaces = 1;
  store.profilesProvider = ^{ return GoodiesSpaces(spaces); };
  XNPathfinderStore.shared = store;
  const BOOL savedPeek = XNShellState.defaultPeekEnabled;
  XNShellState.defaultPeekEnabled = YES;
  const NSInteger savedMotion = XNSidebarView.reduceMotionOverride;

  // One Space.
  __block XNWelcomeChoices* result = nil;
  XNWelcomeController* welcome = GoodiesWelcome(screen, ^(XNWelcomeChoices* c) { result = c; });
  XNWelcomeGoodiesPicker* page = (XNWelcomeGoodiesPicker*)welcome.pageView;
  Check(welcome.page == 2 && [page isKindOfClass:XNWelcomeGoodiesPicker.class], @"goodies: follow the search page");
  NSSwitch* enabled = GoodiesControl(page, NSSwitch.class, @"Enable Pathfinder");
  NSSwitch* check = GoodiesControl(page, NSSwitch.class, @"Check access across profiles");
  NSSwitch* peek = GoodiesControl(page, NSSwitch.class, @"Peek at the hidden sidebar when the pointer hits the left edge");
  NSPopUpButton* archive = GoodiesControl(page, NSPopUpButton.class, @"Archive tabs after");
  NSView* add = WelcomeControl(page, @"Add redirect");
  NSView* next = WelcomeControl(page, @"Continue");
  Check(enabled.state == NSControlStateValueOn && check.state == NSControlStateValueOff &&
            check.accessibilityHelp.length > 0 && peek.state == NSControlStateValueOn &&
            [archive.titleOfSelectedItem isEqualToString:@"12 hours"] && archive.numberOfItems == 5,
        @"goodies: defaults");
  Check(add.hidden && ViewsOfClass(page, NSTextField.class).count > 0, @"goodies: one Space, no redirect list");
  BOOL line = NO;
  for (NSTextField* f in ViewsOfClass(page, NSTextField.class)) {
    line |= [f.stringValue isEqualToString:@"Redirects need a second Space. Add them any time in Settings > Links."] &&
            !f.hiddenOrHasHiddenAncestor;
  }
  Check(line, @"goodies: one Space says why");
  Check(enabled.nextKeyView == check && check.nextKeyView == archive && archive.nextKeyView == peek &&
            peek.nextKeyView == next,
        @"goodies: key view loop");
  WelcomeSnapshot(welcome, @"goodies-1-one-space");
  NSScrollView* list = ViewsOfClass(page, NSScrollView.class).firstObject;
  [list.documentView scrollPoint:NSMakePoint(0, NSHeight(list.documentView.frame))];
  Spin(0.3);
  WelcomeSnapshot(welcome, @"goodies-2-one-space-end");
  [list.documentView scrollPoint:NSZeroPoint];
  [enabled performClick:nil];
  Check(!check.enabled, @"goodies: the access check is off while Pathfinder is");
  Spin(0.3);
  WelcomeSnapshot(welcome, @"goodies-3-switches-off");
  [enabled performClick:nil];
  Check(check.enabled, @"goodies: and on again with it");

  // Spaces appear (an import): the next visit lists them.
  spaces = 3;
  Check(WelcomePress(welcome, @"Back") &&
            WelcomeWait(^BOOL { return welcome.page == 1 && !welcome.window.ignoresMouseEvents; }, 4),
        @"goodies: Back");
  Spin(0.3);
  Check(!page.animating, @"goodies: the example stops while the page is hidden");
  Check(WelcomePress(welcome, @"Continue") &&
            WelcomeWait(^BOOL { return welcome.page == 2 && !welcome.window.ignoresMouseEvents; }, 4),
        @"goodies: again");
  Spin(0.3);
  Check(page.animating == !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion,
        @"goodies: the example loops unless Reduce Motion");
  Check(!add.hidden && ViewsOfClass(page, NSPopUpButton.class).count == 1, @"goodies: Spaces appeared, no rows yet");

  [add accessibilityPerformPress];
  Spin(0.4);
  [add accessibilityPerformPress];
  Spin(0.4);
  NSMutableArray<NSTextField*>* fields = [NSMutableArray array];
  NSMutableArray<NSPopUpButton*>* targets = [NSMutableArray array];
  for (NSView* v in ViewsOfClass(page, NSTextField.class)) {
    if ([v.accessibilityLabel isEqualToString:@"Site to redirect"]) [fields addObject:(NSTextField*)v];
  }
  for (NSView* v in ViewsOfClass(page, NSPopUpButton.class)) {
    if ([v.accessibilityLabel isEqualToString:@"Space that opens it"]) [targets addObject:(NSPopUpButton*)v];
  }
  Check(fields.count == 2 && targets.count == 2 && targets[0].numberOfItems == 3, @"goodies: rows list the Spaces");
  if (fields.count != 2 || targets.count != 2) {
    GoodiesCommandW(welcome.window);
    XNPathfinderStore.shared = savedShared;
    return;
  }
  Check(check.nextKeyView == fields[0] && fields[0].nextKeyView == targets[0] && add.nextKeyView == archive,
        @"goodies: rows are in the key view loop");

  // Return commits the field and does not continue; Esc ends editing first.
  GoodiesType(fields[0], @"https://www.GitHub.com/x");
  GoodiesKey(welcome.window, @"\r", 36);
  Spin(0.6);
  Check(welcome.page == 2 && fields[0].currentEditor == nil, @"goodies: Return commits, no Continue");
  [targets[0] selectItemAtIndex:1];
  GoodiesType(fields[1], @"not a site");
  GoodiesKey(welcome.window, @"\x1b", 53);
  Spin(0.6);
  Check(welcome.page == 2 && fields[1].currentEditor == nil, @"goodies: Esc ends editing, not Back");
  Check(fields[1].accessibilityHelp.length > 0, @"goodies: an invalid site is marked");
  WelcomePress(welcome, @"Continue");
  Spin(0.6);
  Check(welcome.page == 2, @"goodies: Continue waits for it to be fixed");
  WelcomeSnapshot(welcome, @"goodies-4-invalid");
  GoodiesType(fields[1], @"linear.app");
  [welcome.window makeFirstResponder:page];
  [targets[1] selectItemAtIndex:2];
  Check(fields[1].accessibilityHelp.length == 0, @"goodies: fixed");
  Spin(0.3);
  WelcomeSnapshot(welcome, @"goodies-5-two-redirects");
  [list.documentView scrollPoint:NSMakePoint(0, NSHeight(list.documentView.frame))];
  Spin(0.3);
  WelcomeSnapshot(welcome, @"goodies-6-list-end");

  [check performClick:nil];
  [archive.menu performActionForItemAtIndex:2];
  [peek performClick:nil];
  Check(!store.smartCheckEnabled && store.rules.count == 0, @"goodies: nothing stored while on the page");
  Check(WelcomePress(welcome, @"Back") &&
            WelcomeWait(^BOOL { return welcome.page == 1 && !welcome.window.ignoresMouseEvents; }, 4) &&
            WelcomePress(welcome, @"Continue") &&
            WelcomeWait(^BOOL { return welcome.page == 2 && !welcome.window.ignoresMouseEvents; }, 4) &&
            [fields[0].stringValue isEqualToString:@"https://www.GitHub.com/x"] &&
            check.state == NSControlStateValueOn && targets[1].indexOfSelectedItem == 2,
        @"goodies: back and forth keeps what was typed");
  Check(WelcomePress(welcome, @"Continue") &&
            WelcomeWait(^BOOL { return welcome.page == 3 && !welcome.window.ignoresMouseEvents; }, 4),
        @"goodies: Continue goes on");
  GoodiesCommandW(welcome.window);
  Check(WelcomeWait(^BOOL { return result != nil; }, 3) && [result.pathfinderEnabled isEqual:@YES] &&
            [result.checkAccessAcrossProfiles isEqual:@YES] && [result.archiveInterval isEqual:@(7 * 86400)] &&
            [result.sidebarPeek isEqual:@NO] &&
            [[result.redirects.description stringByReplacingOccurrencesOfString:@"\n" withString:@""]
                isEqualToString:[@[ [XNWelcomeRedirect redirectWithHost:@"github.com" profileID:@"Profile 2"],
                                    [XNWelcomeRedirect redirectWithHost:@"linear.app" profileID:@"Profile 3"] ]
                                    .description stringByReplacingOccurrencesOfString:@"\n" withString:@""]],
        [NSString stringWithFormat:@"goodies: the choices handed back (%@)", result]);

  // Untouched controls and duplicates.
  __block XNWelcomeChoices* second = nil;
  XNWelcomeController* again = GoodiesWelcome(screen, ^(XNWelcomeChoices* c) { second = c; });
  add = WelcomeControl(again.pageView, @"Add redirect");
  // A button takes one press at a time (its press animation).
  for (int i = 0; i < 3; ++i) {
    [add accessibilityPerformPress];
    Spin(0.4);
  }
  NSUInteger n = 0;
  for (NSTextField* f in ViewsOfClass(again.pageView, NSTextField.class)) {
    if (![f.accessibilityLabel isEqualToString:@"Site to redirect"]) continue;
    if (n < 2) f.stringValue = n ? @"www.github.com" : @"github.com";
    ++n;
  }
  NSArray<NSPopUpButton*>* popups = (NSArray*)ViewsOfClass(again.pageView, NSPopUpButton.class);
  NSUInteger picked = 0;
  for (NSPopUpButton* p in popups) {
    if ([p.accessibilityLabel isEqualToString:@"Space that opens it"]) [p selectItemAtIndex:picked++];
  }
  WelcomePress(again, @"Continue");
  WelcomeWait(^BOOL { return again.page == 3 && !again.window.ignoresMouseEvents; }, 4);
  GoodiesCommandW(again.window);
  WelcomeWait(^BOOL { return second != nil; }, 3);
  Check(second && !second.archiveInterval && !second.sidebarPeek &&
            second.redirects.count == 1 && [second.redirects[0].profileID isEqualToString:@"Profile 2"],
        @"goodies: untouched controls choose nothing; a site entered twice keeps the last; empty rows skipped");

  // Closed before the page was completed: nothing chosen.
  __block XNWelcomeChoices* early = nil;
  XNWelcomeController* closed = GoodiesWelcome(screen, ^(XNWelcomeChoices* c) { early = c; });
  [(NSSwitch*)GoodiesControl(closed.pageView, NSSwitch.class, @"Check access across profiles") performClick:nil];
  GoodiesCommandW(closed.window);
  Check(WelcomeWait(^BOOL { return early != nil; }, 3) && !early.pathfinderEnabled &&
            !early.checkAccessAcrossProfiles && early.redirects.count == 0 && !early.archiveInterval &&
            !early.sidebarPeek,
        @"goodies: closing early chooses nothing");

  XNShellState.defaultPeekEnabled = savedPeek;
  XNSidebarView.reduceMotionOverride = savedMotion;
  XNPathfinderStore.shared = savedShared;
}

void TestSearchEngineOrder(void) {
  Note(@"scenario: one search engine order");
  NSArray<NSArray<NSString*>*>* raw = @[
    @[ @"zeta.example", @"zeta" ], @[ @"bing.com", @"Microsoft Bing" ], @[ @"google.com", @"Google" ],
    @[ @"search.brave.com", @"Brave" ], @[ @"duckduckgo.com", @"DuckDuckGo" ], @[ @"b.example", @"Alpha" ],
    @[ @"kagi.com", @"Kagi" ], @[ @"a.example", @"alpha" ], @[ @"startpage.com", @"Startpage" ],
    @[ @"ecosia.org", @"Ecosia" ], @[ @"qwant.com", @"Qwant" ], @[ @"google.de", @"Google DE" ]
  ];
  NSMutableArray<XNSearchEngineInfo*>* engines = [NSMutableArray array];
  for (NSArray<NSString*>* e in raw) {
    [engines addObject:[XNSearchEngineInfo engineWithIdentifier:e[0] name:e[1]]];
  }
  NSArray* expected = @[
    @"duckduckgo.com", @"google.com", @"kagi.com", @"startpage.com", @"search.brave.com", @"ecosia.org",
    @"qwant.com", @"bing.com", @"a.example", @"b.example", @"google.de", @"zeta.example"
  ];
  BOOL same = YES;
  for (NSUInteger turn = 0; turn < engines.count; ++turn) {
    NSArray* rotated = [[engines subarrayWithRange:NSMakeRange(turn, engines.count - turn)]
        arrayByAddingObjectsFromArray:[engines subarrayWithRange:NSMakeRange(0, turn)]];
    for (NSArray* input in @[ rotated, rotated.reverseObjectEnumerator.allObjects ]) {
      same &= [[XNSortedSearchEngines(input) valueForKey:@"identifier"] isEqualToArray:expected];
    }
  }
  Check(same, @"engine order: the welcome's first, then by name and keyword, whatever the input order");
  NSArray* keywords = XNSearchEngineKeywords();
  Check([keywords isEqualToArray:@[ @"duckduckgo", @"google", @"kagi", @"startpage", @"brave", @"ecosia",
                                    @"qwant", @"bing" ]],
        @"engine order: the welcome's order");

  // Two profiles with different selections list the mock's engines alike.
  XNMockEngine* model = [XNMockEngine sampleEngine];
  __block NSArray* work = nil;
  __block NSArray* personal = nil;
  [model loadSettingsForProfile:@"mock-profile-work"
                     completion:^(XNProfileSettings* s, NSString* error) {
                       work = [s.searchEngines valueForKey:@"identifier"];
                     }];
  [model setProfileSetting:XNProfileSettingDefaultSearchEngine
                     value:@"bing.com"
                forProfile:@"mock-profile-personal"
                completion:^(XNProfileSettings* s, NSString* error) {
                  personal = [s.searchEngines valueForKey:@"identifier"];
                }];
  Spin(0.3);
  Check(work.count == 5 && [work isEqualToArray:personal] && [work.firstObject isEqual:@"duckduckgo.com"],
        @"engine order: the selected engine does not move");
}

void TestInkOnAccent(void) {
  Note(@"scenario: ink on each accent");
  // macOS's accent colours, light then dark: the classic values and the
  // macOS 26 system colours. 1: white ink, 0: dark.
  struct Accent {
    const char* name;
    uint32_t light, dark;
    bool white;
  };
  const Accent accents[] = {
      {"blue", 0x007aff, 0x007aff, true},       {"blue 26", 0x0088ff, 0x0091ff, true},
      {"purple", 0x953d96, 0xa550a7, true},     {"purple 26", 0xcb30e0, 0xdb34f2, true},
      {"pink", 0xf74f9e, 0xf74f9e, true},       {"pink 26", 0xff2d55, 0xff375f, true},
      {"red", 0xe0383e, 0xff5257, true},        {"red 26", 0xff383c, 0xff4245, true},
      {"orange", 0xf7821b, 0xf7821b, false},    {"orange 26", 0xff8d28, 0xff9230, false},
      {"yellow", 0xffc600, 0xffc600, false},    {"yellow 26", 0xffcc00, 0xffd600, false},
      {"green", 0x62ba46, 0x62ba46, false},     {"green 26", 0x34c759, 0x30d158, false},
      {"graphite", 0x8c8c8c, 0x8c8c8c, true},   {"graphite 2", 0x989898, 0x989898, true},
  };
  for (const Accent& a : accents) {
    NSColor* accent = XNDynamicColor(XNHex(a.light, 1), XNHex(a.dark, 1));
    for (NSAppearanceName name in @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]) {
      __block BOOL white = NO;
      [[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{
        white = [XNInkOnColor(accent) isEqual:NSColor.whiteColor];
      }];
      Check(white == a.white, [NSString stringWithFormat:@"ink: %s %@ takes %@ ink", a.name,
                                                         [name isEqualToString:NSAppearanceNameAqua] ? @"light" : @"dark",
                                                         a.white ? @"white" : @"dark"]);
    }
  }

  // The import sheet's primary button with an injected accent.
  NSScreen* screen = WelcomeTestScreen();
  if (!screen) {
    Note(@"ink: button render skipped, no Testing Display");
    return;
  }
  NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(screen.visibleFrame) + 40,
                                                                      NSMinY(screen.visibleFrame) + 40, 560, 72)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
  window.releasedWhenClosed = NO;
  NSArray<NSColor*>* fills = @[ XNHex(0xffc600, 1), XNHex(0x007aff, 1) ];
  for (NSUInteger dark = 0; dark < 2; ++dark) {
    window.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    NSView* content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 560, 72)];
    window.contentView = content;
    for (NSUInteger i = 0; i < 4; ++i) {
      XNImportButton* b = [[XNImportButton alloc] initWithFrame:NSMakeRect(16 + i * 136, 20, 120, 32)];
      b.bordered = NO;
      b.title = i % 2 ? @"Import 2 spaces" : @"Continue";
      b.primary = YES;
      b.accentForTesting = fills[i / 2];
      [content addSubview:b];
    }
    [window orderFront:nil];
    Spin(0.3);
    NSBitmapImageRep* rep = [content bitmapImageRepForCachingDisplayInRect:content.bounds];
    [content.effectiveAppearance performAsCurrentDrawingAppearance:^{
      [content cacheDisplayInRect:content.bounds toBitmapImageRep:rep];
    }];
    // The darkest / lightest pixel inside each button's text area is the ink.
    const CGFloat scale = rep.pixelsWide / NSWidth(content.bounds);
    BOOL darkOnYellow = NO, whiteOnBlue = NO;
    for (NSUInteger i = 0; i < 4; i += 2) {
      for (CGFloat x = 16 + i * 136 + 30; x < 16 + i * 136 + 90; x += 0.5) {
        for (CGFloat y = 28; y < 44; y += 0.5) {
          NSColor* c = [[rep colorAtX:x * scale y:y * scale] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
          if (i == 0) darkOnYellow |= c.redComponent < 0.25 && c.greenComponent < 0.25;
          if (i == 2) whiteOnBlue |= c.redComponent > 0.95 && c.greenComponent > 0.95;
        }
      }
    }
    Check(darkOnYellow && whiteOnBlue,
          [NSString stringWithFormat:@"ink: button draws dark on yellow, white on blue (%@)", dark ? @"dark" : @"light"]);
    Snapshot(window, dark ? @"import-button-dark" : @"import-button-light", nil);
  }
  [window close];
}

void TestImportBrowserLogos(void) {
  Note(@"scenario: bundled browser logos");
  NSArray<NSString*>* offered = @[ @"Arc", @"Dia", @"Chrome", @"Brave", @"Edge", @"Opera", @"Opera GX", @"Vivaldi",
                                   @"Chromium", @"Helium", @"Firefox", @"Zen", @"Safari" ];
  Check([XNImportBrowserNames() isEqualToArray:offered], @"logos: every browser the sheet offers is listed");
  for (NSString* name in XNImportBrowserNames()) {
    NSImage* logo = XNImportBrowserLogo(name);
    Check(logo.valid && logo.representations.firstObject.pixelsWide == 256 && logo.size.width == 64,
          [NSString stringWithFormat:@"logos: bundled logo for %@", name]);
  }
  Check(XNImportBrowserLogo(@"Netscape") == nil, @"logos: none for an unknown browser");

  // All of them as the sheet's cards draw them, light and dark.
  NSScreen* screen = WelcomeTestScreen();
  if (!screen) return;
  NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(screen.visibleFrame) + 40,
                                                                      NSMinY(screen.visibleFrame) + 40, 7 * 64, 128)
                                                 styleMask:NSWindowStyleMaskTitled
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
  window.releasedWhenClosed = NO;
  for (NSUInteger dark = 0; dark < 2; ++dark) {
    window.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    NSView* content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 7 * 64, 128)];
    window.contentView = content;
    NSUInteger i = 0;
    for (NSString* name in offered) {
      NSImageView* v = [[NSImageView alloc] initWithFrame:NSMakeRect((i % 7) * 64 + 8, 72 - (i / 7) * 64, 48, 48)];
      v.image = XNImportBrowserLogo(name);
      v.imageScaling = NSImageScaleProportionallyUpOrDown;
      [content addSubview:v];
      ++i;
    }
    [window orderFront:nil];
    Spin(0.3);
    Snapshot(window, dark ? @"import-logos-dark" : @"import-logos-light", nil);
  }
  [window close];
}
