// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The first-launch welcome (xn_welcome.h), included inside xn_ui_tests.mm's
// anonymous namespace. It needs a real display behind its glass: it runs on
// XN_TEST_SCREEN (never another one), and is skipped without it.
//   TestWelcome: the drop, every page through the in-process accessibility
//   presses, the choices handed back, Back / Esc, an early close.
// Run with --only=TestWelcome.

// nil (the scenario is skipped) without XN_TEST_SCREEN: the screen guard then
// moves every window off-screen, where the welcome's intro never runs.
NSScreen* WelcomeTestScreen() {
  return TestScreen();
}

// The first welcome control under |root| whose accessibility label is |label|.
NSView* WelcomeControl(NSView* root, NSString* label) {
  if (!root) {
    return nil;
  }
  if ([root isKindOfClass:XNWelcomeAction.class] && [root.accessibilityLabel isEqualToString:label]) {
    return root;
  }
  for (NSView* sub in root.subviews) {
    if (NSView* found = WelcomeControl(sub, label)) {
      return found;
    }
  }
  return nil;
}

BOOL WelcomePress(XNWelcomeController* welcome, NSString* label) {
  NSView* control = WelcomeControl(welcome.pageView, label);
  if (!control) {
    Note([NSString stringWithFormat:@"welcome: no \"%@\" on page %d", label, welcome.page]);
    return NO;
  }
  return [control accessibilityPerformPress];
}

// Spins until |done| or |limit| seconds passed.
BOOL WelcomeWait(BOOL (^done)(void), double limit) {
  const CFTimeInterval until = CACurrentMediaTime() + limit;
  while (!done() && CACurrentMediaTime() < until) {
    Spin(0.05);
  }
  return done();
}

// Stands in for the host's import steps (chromium/xn_import_sheet.mm; the
// browser-import selftest drives the real ones). Esc leaves them.
}  // namespace
@interface XNTestImportSteps : NSView <XNWelcomeImportSteps>
@property(nonatomic) BOOL importing;
@property(nonatomic) NSInteger escapes;
@property(nonatomic, copy) void (^closed)(BOOL imported);
@property(nonatomic, copy) void (^started)(NSString* browser);
@property(nonatomic, copy) BOOL (^failed)(void);
@end
@implementation XNTestImportSteps
- (void)escape {
  if (_importing) return;
  ++_escapes;
  if (_escapes == 1) _closed(NO);
}
@end
namespace {

void WelcomeSnapshot(XNWelcomeController* welcome, NSString* name) {
  // The pane: the window keeps a 32pt margin for the glass to sample.
  SnapshotSettle(welcome.window, name, nil, 0.1);
}

BOOL WelcomeSaysNotImported(NSView* page) {
  for (NSTextField* field in ViewsOfClass(page, NSTextField.class)) {
    if ([field.stringValue containsString:@"weren’t imported"]) return !field.hiddenOrHasHiddenAncestor;
  }
  return NO;
}

void TestWelcome(void) {
  Note(@"scenario: first-launch welcome");
  NSScreen* screen = WelcomeTestScreen();
  if (!screen) {
    Note(@"welcome: skipped, XN_TEST_SCREEN is not set");
    return;
  }
  const NSInteger savedMotion = XNSidebarView.reduceMotionOverride;
  XNSidebarView.reduceMotionOverride = 0;  // The drop is the point.

  XNWelcomeChoices* defaults = [XNWelcomeChoices defaultChoices];
  Check(!defaults.completed && defaults.appearance == XNAppearanceChoiceSystem &&
            [defaults.searchEngine isEqualToString:@"duckduckgo"] && defaults.appURLs.count == 0 &&
            !defaults.passwordManagerExtensionID && !defaults.makeDefaultBrowser &&
            defaults.spaceColors.count == 3 && defaults.heliumServices.count == 5 &&
            [defaults.heliumServices[@"helium.services.enabled"] boolValue],
        @"welcome: default choices (DuckDuckGo, every Helium service on, no apps)");

  XNWelcomeController* welcome = [[XNWelcomeController alloc] initWithScreen:screen quiet:YES];
  // Leaving Apps prefetches the picked apps' icons (the mock's stub records
  // them and fetches nothing).
  XNMockEngine* model = [XNMockEngine emptyEngine];
  welcome.onAppsPicked = ^(NSArray<NSString*>* urls) {
    [model prefetchFaviconsForPageURLs:urls completion:nil];
  };
  __block int calls = 0;
  __block XNWelcomeChoices* result = nil;
  [welcome showWithCompletion:^(XNWelcomeChoices* choices) {
    ++calls;
    result = choices;
  }];
  NSWindow* w = welcome.window;
  Check(w != nil && w.visible && NSContainsRect(screen.frame, w.frame),
        @"welcome: own window, on the test screen");
  Check(NSWidth(w.frame) == 810 + 64 && NSHeight(w.frame) == 510 + 64 && w.styleMask == NSWindowStyleMaskBorderless &&
            !w.opaque && !w.hasShadow,
        @"welcome: borderless 810x510 pane with a 32pt glass margin");
  Check(fabs(NSMidX(w.frame) - NSMidX(screen.frame)) <= 1 && fabs(NSMidY(w.frame) - NSMidY(screen.frame)) <= 1,
        @"welcome: centred on its screen");
  Check(w.level == NSFloatingWindowLevel && w.ignoresMouseEvents,
        @"welcome: floats and lets clicks through while the drop lands");
  Spin(1.2);
  WelcomeSnapshot(welcome, @"welcome-0a-drop");
  Check(welcome.page == 0 && !welcome.introComplete, @"welcome: intro running");
  Check(WelcomeWait(^BOOL { return welcome.introComplete; }, 14), @"welcome: intro completes");
  Check(w.level == NSNormalWindowLevel, @"welcome: normal level once settled");
  Check(WelcomeWait(^BOOL { return welcome.startButton.alphaValue > 0.99; }, 3),
        @"welcome: Get Started shown");
  WelcomeSnapshot(welcome, @"welcome-0-hello");

  // No importer: Get Started opens Style.
  auto on = ^BOOL(int page, Class type) {
    return WelcomeWait(^BOOL { return welcome.page == page && [welcome.pageView isKindOfClass:type] &&
                                      !welcome.window.ignoresMouseEvents; }, 3);
  };
  [welcome.startButton accessibilityPerformPress];
  Check(on(1, XNWelcomeStylePicker.class), @"welcome: Get Started opens Style");
  Spin(0.3);
  WelcomeSnapshot(welcome, @"welcome-2-style");
  Check(WelcomePress(welcome, @"Dark"), @"welcome: pick Dark");
  XNSwatchGridView* presets = ViewsOfClass(welcome.pageView, XNSwatchGridView.class).firstObject;
  [presets pickItemAtIndex:12];
  Spin(0.6);
  NSArray<NSColor*>* picked = ((XNWelcomeStylePicker*)welcome.pageView).points;
  Check(picked.count >= 1, @"welcome: preset applied");
  WelcomeSnapshot(welcome, @"welcome-2b-style-picked");
  Check(WelcomePress(welcome, @"Continue"), @"welcome: Style Continue");

  // Apps: in pick order.
  Check(on(2, XNWelcomeAppPicker.class), @"welcome: Apps");
  Check(WelcomeControl(welcome.pageView, @"WhatsApp") && !WelcomeControl(welcome.pageView, @"Spotify"),
        @"welcome: WhatsApp is offered, not Spotify");
  for (NSString* app in @[ @"GitHub", @"Gmail", @"Claude" ]) {
    Check(WelcomePress(welcome, app), [NSString stringWithFormat:@"welcome: pick %@", app]);
  }
  Spin(0.4);
  Check(WelcomeControl(welcome.pageView, @"Add 3 apps") != nil, @"welcome: \"Add 3 apps\"");
  WelcomeSnapshot(welcome, @"welcome-3-apps");
  Check(model.prefetchedFaviconURLs.count == 0, @"welcome: no icon fetch while picking");
  Check(WelcomePress(welcome, @"Add 3 apps"), @"welcome: Add 3 apps");
  Check([model.prefetchedFaviconURLs
            isEqualToArray:@[ @"https://github.com/", @"https://mail.google.com/", @"https://claude.ai/" ]],
        @"welcome: leaving Apps prefetches the picked apps' icons only");

  // Search and privacy, before the passwords when starting fresh.
  Check(on(3, XNWelcomePrivacyPicker.class), @"welcome: Privacy");
  Spin(1.0);
  WelcomeSnapshot(welcome, @"welcome-1-privacy");
  NSSwitch* bangs = nil;
  for (NSSwitch* s in ViewsOfClass(welcome.pageView, NSSwitch.class)) {
    if ([s.identifier isEqualToString:@"services.bangs"]) bangs = s;
  }
  Check(bangs.state == NSControlStateValueOn, @"welcome: services start on");
  [bangs performClick:nil];
  XNWelcomeSearchMenu* engines = ViewsOfClass(welcome.pageView, XNWelcomeSearchMenu.class).firstObject;
  Check([engines.selectedKeyword isEqualToString:@"duckduckgo"], @"welcome: DuckDuckGo preselected");
  engines.selectedKeyword = @"kagi";
  Spin(0.3);
  WelcomeSnapshot(welcome, @"welcome-1b-privacy-picked");
  // Back and forth once.
  Check(WelcomePress(welcome, @"Back") && on(2, XNWelcomeAppPicker.class) &&
            WelcomeControl(welcome.pageView, @"Add 3 apps") != nil && WelcomePress(welcome, @"Add 3 apps") &&
            on(3, XNWelcomePrivacyPicker.class) && [engines.selectedKeyword isEqualToString:@"kagi"],
        @"welcome: Back and forth keeps the picks");
  Check(WelcomePress(welcome, @"Continue"), @"welcome: Privacy Continue");

  // Password manager: nothing was imported, so no note about it.
  Check(on(4, XNWelcomePasswordPicker.class) && !WelcomeSaysNotImported(welcome.pageView),
        @"welcome: Password manager, without the import note");
  Check(WelcomePress(welcome, @"Add Bitwarden"), @"welcome: pick Bitwarden");
  Spin(0.4);
  WelcomeSnapshot(welcome, @"welcome-4-passwords");
  Check(WelcomePress(welcome, @"Continue"), @"welcome: Password Continue");

  // Default browser: either answer goes on to the tour page.
  Check(WelcomeWait(^BOOL { return welcome.page == 5 && !welcome.window.ignoresMouseEvents; }, 3),
        @"welcome: Default browser");
  WelcomeSnapshot(welcome, @"welcome-5-default");
  Check(calls == 0, @"welcome: not finished before the last answer");
  Check(WelcomePress(welcome, @"You are my favorite"), @"welcome: You are my favorite");
  Check(WelcomeWait(^BOOL { return welcome.page == 6 && !welcome.window.ignoresMouseEvents; }, 3) && calls == 0,
        @"welcome: the default answer opens the tour page");
  Check(WelcomePress(welcome, @"Teach me everything"), @"welcome: Teach me everything");
  Check(WelcomeWait(^BOOL { return calls > 0; }, 3), @"welcome: completion after the fade");
  Spin(0.3);
  Check(calls == 1 && welcome.finished && !w.visible, @"welcome: window closed, completion once");
  Check(result.completed && result.appearance == XNAppearanceChoiceDark && result.makeDefaultBrowser &&
            result.tour == XNTourTrackFull,
        @"welcome: choices completed, dark, default browser, the full tour");
  Check([result.searchEngine isEqualToString:@"kagi"] &&
            [result.heliumServices[@"helium.services.bangs"] isEqual:@NO] &&
            [result.heliumServices[@"helium.services.enabled"] isEqual:@YES] &&
            result.heliumServices.count == 5,
        @"welcome: privacy choices (Kagi, bangs off, the rest on)");
  Check([result.appURLs isEqualToArray:@[ @"https://github.com/", @"https://mail.google.com/", @"https://claude.ai/" ]],
        @"welcome: app URLs in pick order");
  Check(result.passwordManagerExtensionID.length == 32,
        [NSString stringWithFormat:@"welcome: password manager id (%@)", result.passwordManagerExtensionID]);
  Check(result.spaceColors.count == picked.count, @"welcome: the picked colours");

  // An early close: Esc on the first view hands back the defaults.
  XNWelcomeController* early = [[XNWelcomeController alloc] initWithScreen:screen quiet:YES];
  __block XNWelcomeChoices* earlyResult = nil;
  [early showWithCompletion:^(XNWelcomeChoices* choices) {
    earlyResult = choices;
  }];
  Spin(0.5);
  KeyPress(early.window, @"\x1b", 53);
  Check(WelcomeWait(^BOOL { return earlyResult != nil; }, 3), @"welcome: Esc on the intro closes it");
  Check(!earlyResult.completed && [earlyResult.searchEngine isEqualToString:@"duckduckgo"] &&
            earlyResult.appURLs.count == 0 && earlyResult.tour == XNTourTrackNone && !early.window.visible,
        @"welcome: an early close keeps the defaults");

  // With an importer the choice comes first and orders the rest.
  XNWelcomeController* importer = [[XNWelcomeController alloc] initWithScreen:screen quiet:YES];
  __block NSString* handed = nil;
  __block XNTestImportSteps* steps = nil;
  importer.onImport = ^(NSWindow* parent, NSString* searchEngine, void (^close)(BOOL)) {
    handed = searchEngine;
    steps = [[XNTestImportSteps alloc] initWithFrame:NSZeroRect];
    steps.closed = close;
    return steps;
  };
  __block BOOL closed = NO;
  [importer showWithCompletion:^(XNWelcomeChoices*) { closed = YES; }];
  auto at = ^BOOL(int page) {
    return WelcomeWait(^BOOL { return importer.page == page && !importer.window.ignoresMouseEvents; }, 4);
  };
  auto shows = ^BOOL(int page, Class type) { return at(page) && [importer.pageView isKindOfClass:type]; };
  auto back = ^BOOL(int to) { return WelcomePress(importer, @"Back") && at(to); };
  WelcomeWait(^BOOL { return importer.introComplete && importer.startButton.alphaValue > 0.99; }, 15);
  [importer.startButton accessibilityPerformPress];
  Check(at(1) && WelcomeControl(importer.pageView, @"Import from another browser") != nil,
        @"welcome import: the import page comes first");
  auto key = ^(NSString* characters, unsigned short code, NSEventModifierFlags flags) {
    [importer.window performKeyEquivalent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                                           location:NSZeroPoint
                                                      modifierFlags:flags
                                                          timestamp:0
                                                       windowNumber:importer.window.windowNumber
                                                            context:nil
                                                         characters:characters
                                        charactersIgnoringModifiers:characters
                                                          isARepeat:NO
                                                            keyCode:code]];
    Spin(0.3);
  };
  // The page's two choices are showing (not the import steps).
  auto choices = ^BOOL {
    NSView* start = WelcomeControl(importer.pageView, @"Start fresh");
    return start && !start.hiddenOrHasHiddenAncestor;
  };
  auto open = ^BOOL {
    BOOL pressed = WelcomePress(importer, @"Import from another browser");
    Spin(0.3);
    return pressed;
  };
  Check(open() && [handed isEqualToString:@"duckduckgo"], @"welcome import: the default engine reaches the import");
  Check([steps isDescendantOf:importer.pageView] && NSEqualRects(steps.frame, importer.pageView.bounds) &&
            !importer.window.attachedSheet && !choices(),
        @"welcome import: the steps take the page's place, no sheet");
  key(@"\x1b", 53, 0);
  Check(!steps.superview && choices() && importer.page == 1, @"welcome import: Esc returns to the two choices");
  Spin(0.3);
  Check(open(), @"welcome import: the steps open again");
  steps.closed(NO);  // Back / Cancel on the first step.
  Check(!steps.superview && choices() && importer.page == 1, @"welcome import: Cancel returns to the two choices");
  Spin(0.3);
  Check(open(), @"welcome import: and a third time");
  steps.importing = YES;  // Reading.
  key(@"\x1b", 53, 0);
  key(@"w", 13, NSEventModifierFlagCommand);
  Spin(0.5);
  Check(steps.escapes == 0 && steps.superview && importer.page == 1 && !closed && !importer.finished &&
            importer.window.visible,
        @"welcome import: Esc and Cmd+W do nothing while reading");
  steps.importing = NO;

  // Another browser, the import running on behind the later pages.
  steps.started(@"Chrome");
  Check(shows(2, XNWelcomePasswordPicker.class) && WelcomeSaysNotImported(importer.pageView),
        @"welcome import: the password page follows and says passwords were not imported");
  WelcomeSnapshot(importer, @"welcome-7-passwords-imported");
  Check(WelcomePress(importer, @"Skip for now") && shows(3, XNWelcomeStylePicker.class) &&
            WelcomePress(importer, @"Continue") && shows(4, XNWelcomeAppPicker.class) &&
            WelcomePress(importer, @"Skip for now") && shows(5, XNWelcomePrivacyPicker.class) &&
            WelcomePress(importer, @"Continue") && shows(6, XNWelcomeChoicePicker.class),
        @"welcome import, other browser: passwords, Style, Apps, search, default");
  Check(steps.failed() && at(1) && [steps isDescendantOf:importer.pageView],
        @"welcome import: a failure brings back the result");
  key(@"\x1b", 53, 0);
  Spin(1.5);  // Back at the greeting, settled.
  Check(importer.page == 0 && importer.startButton.alphaValue > 0.99 && steps.escapes == 0,
        @"welcome import: Esc goes back once the import runs");
  [importer.startButton accessibilityPerformPress];
  Check(at(1), @"welcome import: and forward again");
  steps.closed(YES);  // Done.
  Check(shows(2, XNWelcomePasswordPicker.class), @"welcome import: Done moves on");
  Check(back(1) && !WelcomeControl(importer.pageView, @"Start fresh") &&
            WelcomePress(importer, @"Continue") && shows(2, XNWelcomePasswordPicker.class),
        @"welcome import: going back offers Continue, not a second import");

  // An empty second import must not change the previous successful path.
  Check(back(1) && open(), @"welcome import: retry from another browser");
  steps.started(@"Zen");
  Check(at(2) && steps.failed() && at(1), @"welcome import: second import fails");
  steps.closed(NO);
  Check(WelcomePress(importer, @"Continue") && shows(2, XNWelcomePasswordPicker.class) &&
            WelcomePress(importer, @"Skip for now") && shows(3, XNWelcomeStylePicker.class) && back(2),
        @"welcome import: failed Zen retry preserves the Chrome page order");

  // Importing again from a sidebar browser: no Style, no Apps.
  Check(back(1) && open(), @"welcome import: import again");
  steps.started(@"Arc");
  Check(shows(2, XNWelcomePasswordPicker.class) && WelcomePress(importer, @"Skip for now") &&
            shows(3, XNWelcomePrivacyPicker.class) && WelcomePress(importer, @"Continue") &&
            shows(4, XNWelcomeChoicePicker.class) && WelcomePress(importer, @"I'm juggling a few right now") &&
            shows(5, XNWelcomeChoicePicker.class) && WelcomeControl(importer.pageView, @"I've used Arc") != nil,
        @"welcome import, sidebar browser: passwords, search, default, tour");
  Check(back(4) && back(3) && back(2) && back(1), @"welcome import: Back all the way");
  key(@"w", 13, NSEventModifierFlagCommand);
  Check(WelcomeWait(^BOOL { return closed; }, 3), @"welcome import: closed");
  Check(!steps.failed(), @"welcome import: a failure after the close is left to the host");

  // Start fresh with an importer: the choice page, then Style; a failed import
  // that created nothing leaves that choice open.
  XNWelcomeController* fresh = [[XNWelcomeController alloc] initWithScreen:screen quiet:YES];
  fresh.onImport = importer.onImport;
  [fresh showWithCompletion:^(XNWelcomeChoices*) {}];
  auto freshAt = ^BOOL(int page, Class type) {
    return WelcomeWait(^BOOL { return fresh.page == page && [fresh.pageView isKindOfClass:type] &&
                                      !fresh.window.ignoresMouseEvents; }, 4);
  };
  WelcomeWait(^BOOL { return fresh.introComplete && fresh.startButton.alphaValue > 0.99; }, 15);
  [fresh.startButton accessibilityPerformPress];
  Check(freshAt(1, XNWelcomeChoicePicker.class) && WelcomePress(fresh, @"Import from another browser"),
        @"welcome fresh: import first");
  steps.started(@"Zen");
  Check(freshAt(2, XNWelcomePasswordPicker.class), @"welcome fresh: the import starts");
  steps.failed();
  Check(freshAt(1, XNWelcomeChoicePicker.class), @"welcome fresh: it fails");
  Spin(0.3);
  steps.closed(NO);  // Done on a result with nothing created.
  Spin(0.3);
  Check(WelcomePress(fresh, @"Start fresh") && freshAt(2, XNWelcomeStylePicker.class) &&
            WelcomePress(fresh, @"Continue") && freshAt(3, XNWelcomeAppPicker.class) &&
            WelcomePress(fresh, @"Skip for now") && freshAt(4, XNWelcomePrivacyPicker.class) &&
            WelcomePress(fresh, @"Continue") && freshAt(5, XNWelcomePasswordPicker.class) &&
            !WelcomeSaysNotImported(fresh.pageView),
        @"welcome fresh: Style, Apps, search, passwords");
  [fresh.window performKeyEquivalent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:fresh.window.windowNumber context:nil characters:@"w" charactersIgnoringModifiers:@"w" isARepeat:NO keyCode:13]];
  Spin(0.5);

  // Applying the choices through the model (the mock records each call).
  Check([XNWelcomeSearchEngineID(@"duckduckgo", @[ @"google.com", @"duckduckgo.com" ])
            isEqualToString:@"duckduckgo.com"] &&
            [XNWelcomeSearchEngineID(@"brave", @[ @"bing.com", @"search.brave.com" ])
                isEqualToString:@"search.brave.com"] &&
            [XNWelcomeSearchEngineID(@"google", @[ @"google.com" ]) isEqualToString:@"google.com"] &&
            XNWelcomeSearchEngineID(@"kagi", @[ @"google.com", @"bing.com" ]) == nil &&
            XNWelcomeSearchEngineID(@"bing", @[ @"bingo.example" ]) == nil,
        @"welcome: welcome keyword to the profile's engine");
  const XNAppearanceChoice savedAppearance = XNCurrentAppearanceChoice();
  NSMutableDictionary* savedSettings = [NSMutableDictionary dictionary];
  for (NSString* key in XNBrowserSettingKeys()) {
    id value = [model browserSettingValue:key];
    if (value) savedSettings[key] = value;
  }
  XNSpace* space = model.space;
  NSArray<NSString*>* before = [space.favorites valueForKey:@"url"];
  XNTab* shownBefore = space.tabs[space.activeIndex];
  result.searchEngine = @"bing";  // The mock knows no Kagi.
  XNApplyWelcomeChoices(result, model);
  Spin(0.2);
  NSArray<NSString*>* calls2 = model.recordedCalls;
  Note([calls2 componentsJoinedByString:@" | "]);
  Check(XNCurrentAppearanceChoice() == XNAppearanceChoiceDark, @"welcome apply: appearance");
  Check([calls2 containsObject:[NSString stringWithFormat:@"setBackgroundPoints %lu", (unsigned long)picked.count]] &&
            [space.backgroundPoints isEqualToArray:XNCleanBackgroundPoints(result.spaceColors)],
        @"welcome apply: the Space's colours");
  NSUInteger connection = [calls2 indexOfObject:@"setBrowserSetting helium.services.enabled=1"];
  NSUInteger bangsCall = [calls2 indexOfObject:@"setBrowserSetting helium.services.bangs=0"];
  Check(connection != NSNotFound && bangsCall != NSNotFound && connection < bangsCall &&
            [[model browserSettingValue:XNBrowserSettingBangs] isEqual:@NO],
        @"welcome apply: services (the connection first, bangs off)");
  __block NSString* engineNow = nil;
  [model loadSettingsForProfile:space.profileIdentifier
                     completion:^(XNProfileSettings* settings, NSString* error) {
                       engineNow = settings.defaultSearchEngineID;
                     }];
  Spin(0.1);
  Check([calls2 containsObject:@"setProfileSetting 0=bing.com"] && [engineNow isEqualToString:@"bing.com"],
        @"welcome apply: the default search engine");
  NSArray<NSString*>* after = [space.favorites valueForKey:@"url"];
  NSArray<NSString*>* added = [@[] arrayByAddingObjectsFromArray:result.appURLs];
  Check(after.count == before.count + 3 &&
            [[after subarrayWithRange:NSMakeRange(0, before.count)] isEqualToArray:before] &&
            [[after subarrayWithRange:NSMakeRange(before.count, 3)] isEqualToArray:added],
        @"welcome apply: the apps appended as favorites, in pick order");
  Check(space.selectedFavorite == nil && space.tabs[space.activeIndex] == shownBefore,
        @"welcome apply: the page shown before stays shown");
  Check([calls2 containsObject:@"makeDefaultBrowser"], @"welcome apply: default browser asked");
  // No room: nothing replaced.
  XNMockEngine* full = [XNMockEngine emptyEngine];
  while ((NSInteger)full.space.favorites.count < kXNMaxFavorites) {
    XNTab* t = [full addNewTabWithURL:[NSString stringWithFormat:@"https://f%lu.example/",
                                                                  (unsigned long)full.space.favorites.count]];
    [full addTabToFavorites:t atIndex:-1];
  }
  NSArray<NSString*>* fullBefore = [full.space.favorites valueForKey:@"url"];
  XNWelcomeChoices* skipped = [XNWelcomeChoices defaultChoices];
  skipped.appURLs = result.appURLs;
  XNApplyWelcomeChoices(skipped, full);
  Spin(0.1);
  Check([[full.space.favorites valueForKey:@"url"] isEqualToArray:fullBefore] &&
            ![full.recordedCalls containsObject:@"makeDefaultBrowser"],
        @"welcome apply: full favorites are never replaced; no default browser unless chosen");
  XNApplyAppearance(savedAppearance);
  for (NSString* key in savedSettings) [model setBrowserSetting:key value:savedSettings[key]];
  XNSidebarView.reduceMotionOverride = savedMotion;
}
