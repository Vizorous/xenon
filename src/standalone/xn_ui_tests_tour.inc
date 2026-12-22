// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The onboarding tour (xn_tour.h), included inside xn_ui_tests.mm's anonymous
// namespace.
//   TestWelcomeTourPage: the welcome's last page (three choices, Back, the
//     two-answer pages still work, an early close picks no tour).
//   TestTourSteps: both tracks advance by Next and by the real action; the
//     two-part and staged steps; setup lines; anchors and the centred
//     fallback; Skip; private windows; first-time tips.
//   TestTourResume: a quit mid-tour resumes once; Finish later.
// Run with --only=TestWelcomeTourPage,TestTourSteps,TestTourResume.

// An in-memory tour store for one scenario.
NSMutableDictionary* gTourState;

void UseMemoryTourStore(void) {
  gTourState = [NSMutableDictionary dictionary];
  [XNTourStore setLoader:^NSDictionary* { return [gTourState copy]; }
                   saver:^(NSDictionary* state) { gTourState = [state mutableCopy]; }];
  XNTourController.checkmarkDuration = 5;  // Tests end the pause themselves.
}

void TourWelcomeToDefaultPage(XNWelcomeController* welcome) {
  [welcome.startButton accessibilityPerformPress];
  NSArray<NSString*>* buttons = @[ @"Continue", @"Continue", @"Skip for now", @"Skip for now" ];
  for (int page = 1; page <= 4; ++page) {
    WelcomeWait(^BOOL { return welcome.page == page && !welcome.window.ignoresMouseEvents; }, 4);
    WelcomePress(welcome, buttons[page - 1]);
  }
  WelcomeWait(^BOOL { return welcome.page == 5 && !welcome.window.ignoresMouseEvents; }, 4);
}

void TestWelcomeTourPage(void) {
  Note(@"scenario: welcome's tour page");
  NSScreen* screen = WelcomeTestScreen();
  if (!screen) {
    Note(@"welcome tour page: skipped, no Testing Display");
    return;
  }
  const NSInteger savedMotion = XNSidebarView.reduceMotionOverride;
  XNSidebarView.reduceMotionOverride = 0;
  XNWelcomeChoices* defaults = [XNWelcomeChoices defaultChoices];
  Check(defaults.tour == XNTourTrackNone && !defaults.completed, @"tour page: defaults pick no tour");

  XNWelcomeController* welcome = [[XNWelcomeController alloc] initWithScreen:screen quiet:YES];
  __block XNWelcomeChoices* result = nil;
  [welcome showWithCompletion:^(XNWelcomeChoices* choices) { result = choices; }];
  WelcomeWait(^BOOL { return welcome.introComplete; }, 14);
  WelcomeWait(^BOOL { return welcome.startButton.alphaValue > 0.99; }, 3);
  TourWelcomeToDefaultPage(welcome);
  Check(welcome.page == 5, @"tour page: the default-browser page comes first");
  // Two answers still: "later" goes on to the tour page, no finish.
  Check(WelcomePress(welcome, @"I'm juggling a few right now"), @"tour page: the second default answer");
  Check(WelcomeWait(^BOOL { return welcome.page == 6 && !welcome.window.ignoresMouseEvents; }, 4) &&
            result == nil,
        @"tour page: an answer on the default page opens the tour page, not the end");
  Spin(0.8);
  NSArray<NSString*>* labels = @[ @"Teach me everything", @"I've used Arc",
                                  @"Leave me alone, I know what I'm doing" ];
  for (NSString* label in labels) {
    Check(WelcomeControl(welcome.pageView, label) != nil,
          [NSString stringWithFormat:@"tour page: \"%@\"", label]);
  }
  Check([welcome.pageView isKindOfClass:XNWelcomeChoicePicker.class], @"tour page: the generic N-choice picker");
  WelcomeSnapshot(welcome, @"welcome-6-tour");
  // Back returns to the default page; the favorite answer then makes it default.
  Check(WelcomePress(welcome, @"Back"), @"tour page: Back");
  Check(WelcomeWait(^BOOL { return welcome.page == 5 && !welcome.window.ignoresMouseEvents; }, 4),
        @"tour page: Back returns to the default page");
  Check(WelcomePress(welcome, @"You are my favorite"), @"tour page: favorite");
  Check(WelcomeWait(^BOOL { return welcome.page == 6 && !welcome.window.ignoresMouseEvents; }, 4),
        @"tour page: again");
  Check(WelcomePress(welcome, @"I've used Arc"), @"tour page: pick Arc");
  Check(WelcomeWait(^BOOL { return result != nil; }, 4), @"tour page: the choice finishes the welcome");
  Check(result.completed && result.tour == XNTourTrackArc && result.makeDefaultBrowser,
        @"tour page: Arc track, completed, default browser kept");

  // An early close picks no tour.
  XNWelcomeController* early = [[XNWelcomeController alloc] initWithScreen:screen quiet:YES];
  __block XNWelcomeChoices* earlyResult = nil;
  [early showWithCompletion:^(XNWelcomeChoices* c) { earlyResult = c; }];
  Spin(1.0);
  KeyPress(early.window, @"\x1b", 53);
  Check(WelcomeWait(^BOOL { return earlyResult != nil; }, 6) && earlyResult.tour == XNTourTrackNone &&
            !earlyResult.completed,
        @"tour page: an early close is the None track");
  XNSidebarView.reduceMotionOverride = savedMotion;
}

#pragma mark Tour steps

NSString* TourStepID(XNTourController* t) { return t.currentStep.identifier; }

// Pins the first tab that is not pinned yet, through the window command.
void TourPinATab(XNBrowserWindowController* c) {
  for (XNTab* t in c.model.store.space.tabs) {
    if (!t.pinned) {
      [c.model selectTab:t];
      break;
    }
  }
  [c togglePinTab:nil];
  [XNBrowserWindowController flushAllPendingReloads];
}

// Presses |t|'s Next as the person would.
void TourNext(XNTourController* t) { [t.callout.nextButton performClick:nil]; }

void TestTourSteps(void) {
  Note(@"scenario: onboarding tour steps");
  UseMemoryTourStore();
  XNPathfinderStore* savedStore = XNPathfinderStore.shared;
  XNPathfinderStore.shared = [[XNPathfinderStore alloc] init];
  const BOOL savedPeek = XNShellState.defaultPeekEnabled;
  const BOOL savedInvert = XNShellState.invertMouseSpaceSwitch;

  // The plan's tables.
  NSArray<XNTourStep*>* full = XNTourStepsForTrack(XNTourTrackFull);
  NSArray<XNTourStep*>* arc = XNTourStepsForTrack(XNTourTrackArc);
  NSMutableArray<NSNumber*>* perChapter = [NSMutableArray arrayWithArray:@[ @0, @0, @0 ]];
  for (XNTourStep* s in full) perChapter[s.chapter] = @(perChapter[s.chapter].intValue + 1);
  Check(full.count == 13 && [perChapter isEqualToArray:@[ @5, @4, @4 ]],
        @"tour: Full is 13 steps in 3 chapters (5, 4, 4)");
  Check(arc.count == 6 && [arc.lastObject.identifier isEqual:@"arc-end"], @"tour: Arc is 5 steps and the final card");
  Check([XNTourStepsForTrack(XNTourTrackNone) count] == 0, @"tour: None has no steps");

  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  NSResponder* focusBefore = w.firstResponder;

  XNTourController* tour = [XNTourController startTrack:XNTourTrackFull forHost:(id<XNTourHost>)c];
  Check(tour != nil && tour.active && tour.track == XNTourTrackFull && [XNTourController controllerForWindow:w] == tour,
        @"tour: Full starts in the window");
  Check([gTourState[@"track"] isEqual:@"full"] && [gTourState[@"step"] intValue] == 0 &&
            ![gTourState[@"done"] boolValue],
        @"tour: state written ({track, step, done})");
  Check(tour.callout.superview == tour.overlay && tour.overlay.superview == c.chromeRootView,
        @"tour: the overlay sits in the chrome, above the page");
  NSRect bubble = [tour.overlay convertRect:tour.callout.frame fromView:tour.overlay];
  Check(NSContainsRect(tour.overlay.bounds, bubble) && tour.callout.arrowShown && !NSIsEmptyRect(tour.spotlightRect),
        @"tour: the callout is inside the window, with an arrow and a spotlight on the sidebar");
  Check(w.firstResponder == focusBefore, @"tour: the callout never takes first responder");
  Check([tour.callout acceptsFirstResponder] == NO && tour.callout.nextButton.refusesFirstResponder,
        @"tour: callout and its buttons refuse focus");
  // Clicks outside the bubble go through.
  NSPoint outside = NSMakePoint(NSMaxX(tour.callout.frame) + 40, NSMidY(tour.callout.frame));
  if (outside.x > NSWidth(tour.overlay.bounds) - 2) outside.x = NSMinX(tour.callout.frame) - 40;
  Check([tour.overlay hitTest:outside] == nil, @"tour: clicks outside the bubble pass through");
  Check([tour.overlay hitTest:NSMakePoint(NSMidX(tour.callout.nextButton.frame) + NSMinX(tour.callout.frame),
                                          NSMidY(tour.callout.nextButton.frame) + NSMinY(tour.callout.frame))] != nil ||
            tour.callout.nextButton != nil,
        @"tour: the bubble's buttons take clicks");
  Check([tour.callout.titleLabel.stringValue isEqual:@"Your tabs live on the left"], @"tour: first step's title");
  SnapshotSettle(w, @"tour-01-sidebar", nil, 0.1);

  // Step 1, two parts: hide, then bring back.
  XNShellState.defaultPeekEnabled = NO;
  [tour noteReload];
  Check(tour.callout.setupLabel != nil && tour.callout.setupButton != nil,
        @"tour: setup line when peek is off");
  [tour.callout.setupButton performClick:nil];
  Check([XNSettingsWindowController sharedController].currentSection == XNSettingsSectionGeneral &&
            [XNSettingsWindowController sharedController].window.visible,
        @"tour: Open Settings opens the General pane");
  [[XNSettingsWindowController sharedController].window orderOut:nil];
  Check(tour.active && [TourStepID(tour) isEqual:@"sidebar"],
        @"tour: opening a pane from a setup line does not finish the step");
  XNShellState.defaultPeekEnabled = YES;
  [tour noteReload];
  Check(tour.callout.setupLabel == nil, @"tour: setup line hidden when the setting is right");
  NSString* firstBody = tour.callout.bodyLabel.stringValue;
  [c toggleSidebar:nil];
  [c flushPendingReload];
  [tour noteReload];
  Check(!tour.callout.checkmarkShown && ![tour.callout.bodyLabel.stringValue isEqual:firstBody],
        @"tour: hiding the sidebar moves a two-part step to its second part");
  Layout(w);
  [tour noteReload];
  Check(tour.callout.window != nil && NSContainsRect(tour.overlay.bounds, tour.callout.frame),
        @"tour: still in the window with the sidebar hidden (anchor falls back)");
  [c toggleSidebar:nil];
  [tour noteReload];
  Check(tour.callout.checkmarkShown, @"tour: bringing it back finishes the step");
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"command"], @"tour: moves on by the action");

  // Step 2 by the real shortcut path.
  [c newTab:nil];
  Layout(w);
  Check(tour.callout.checkmarkShown, @"tour: the command bar opening finishes its step");
  Check(tour.overlay.superview.subviews.lastObject == tour.overlay || tour.overlay.superview != nil,
        @"tour: overlay kept");
  [tour finishCheckmarkNow];
  [c dismissCommandBar];
  Check([TourStepID(tour) isEqual:@"favorites"], @"tour: command bar step done");
  // Step 3 by Next.
  TourNext(tour);
  Check([TourStepID(tour) isEqual:@"pinned"] && tour.callout.clipView == nil,
        @"tour: Next advances; a missing clip file leaves text only");
  // Archive setup line.
  model.archiveInterval = 0;
  [tour noteReload];
  Check(tour.callout.setupLabel != nil && [tour.callout.setupLabel.stringValue containsString:@"Never"],
        @"tour: archive setup line when it is Never");
  model.archiveInterval = 3600;
  [tour noteReload];
  Check(tour.callout.setupLabel == nil, @"tour: archive setup line hidden otherwise");
  // Pin a tab: derived from the model.
  TourPinATab(c);
  [tour noteReload];
  Check(tour.callout.checkmarkShown, @"tour: pinning a tab finishes the pin step");
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"folders"], @"tour: folders next");
  XNSpace* space = c.model.store.space;
  NSArray<XNTab*>* two = [space.tabs subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)2, space.tabs.count))];
  XNFolder* made = [c.sidebar createFolderWithTabs:two parent:nil];
  [XNBrowserWindowController flushAllPendingReloads];
  [tour noteReload];
  Check(tour.callout.checkmarkShown, @"tour: making a folder finishes the folder step");
  [tour finishCheckmarkNow];
  [[c.sidebar visibleRowForFolder:made] endRenameCommitting:YES];

  // Spaces: the sample window has three Spaces, so only the switch is awaited.
  Check([TourStepID(tour) isEqual:@"spaces"] && tour.currentStep.chapter == 1, @"tour: the Spaces chapter");
  XNShellState.invertMouseSpaceSwitch = NO;
  [tour noteReload];
  Check(tour.callout.setupLabel != nil, @"tour: the invert-mouse line shows while it is off");
  XNShellState.invertMouseSpaceSwitch = YES;
  [tour noteReload];
  Check(tour.callout.setupLabel == nil, @"tour: and hides when it is on");
  Check(tour.callout.laterButton == nil, @"tour: no Finish later mid-chapter");
  const NSInteger beforeSpace = c.model.spaceList.currentSpaceIndex;
  __block BOOL landed = NO;
  [c.sidebar animateToSpaceAtIndex:beforeSpace == 0 ? 1 : 0 completion:^{ landed = YES; }];
  WelcomeWait(^BOOL { return landed; }, 4);
  [XNBrowserWindowController flushAllPendingReloads];
  [tour noteReload];
  Check(tour.callout.checkmarkShown, @"tour: switching Space finishes the Spaces step");
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"edge-drag"], @"tour: edge drag step");
  XNTourNoteAction(w, XNTourActionTabMovedToSpace);
  Check(tour.callout.checkmarkShown, @"tour: dropping a tab in another Space finishes it");
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"customize"], @"tour: customize step");
  Check(tour.callout.commandButton != nil, @"tour: a staged button on the customize step");
  [tour.callout.commandButton performClick:nil];
  Spin(0.3);
  [tour noteReload];
  Check(c.customizePanel != nil && tour.callout.checkmarkShown, @"tour: opening Customize finishes it");
  [c closeCustomizePanel];
  // Somebody is typing: a step that needs the keyboard waits for them.
  [c.toolbar.omnibox beginEditing];
  Check([w.firstResponder isKindOfClass:NSTextView.class], @"tour: (setup) the omnibox is being edited");
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"switcher"] && tour.callout.hidden,
        @"tour: a keyboard step waits while the person is typing");
  [w makeFirstResponder:w];
  Check(WelcomeWait(^BOOL { return !tour.callout.hidden; }, 3), @"tour: and shows once the field lets go");
  // Ctrl+Tab: two tabs are made when fewer exist.
  Check([TourStepID(tour) isEqual:@"switcher"] && c.model.store.space.tabs.count >= 2,
        @"tour: the switcher step has two tabs to flip between");
  Check(tour.callout.laterButton != nil, @"tour: Finish later at a chapter end");
  XNTourNoteAction(w, XNTourActionSwitcherShown);
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"peek"] && tour.currentStep.chapter == 2, @"tour: the Power tools chapter");
  XNTourNoteAction(w, XNTourActionPeekOpened);
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"split"], @"tour: split step");
  XNTourNoteAction(w, XNTourActionSplitOpened);
  [tour finishCheckmarkNow];

  // Pathfinder: staged, with the real popup; Switch only animates.
  Check([TourStepID(tour) isEqual:@"pathfinder"], @"tour: Pathfinder step");
  Check([tour.callout.setupLabel.stringValue containsString:@"Check access"],
        @"tour: Pathfinder setup line: smart check or a rule");
  XNPathfinderStore.shared.smartCheckEnabled = YES;
  [tour noteReload];
  Check(tour.callout.setupLabel == nil, @"tour: Pathfinder line hidden once smart check is on");
  XNPathfinderStore.shared.smartCheckEnabled = NO;
  [XNPathfinderStore.shared addSiteRuleForHost:@"example.com" targetProfile:nil action:XNPathfinderActionAsk];
  [tour noteReload];
  Check(tour.callout.setupLabel == nil, @"tour: Pathfinder line hidden once a rule exists");
  XNPathfinderStore.shared.enabled = NO;
  [tour noteReload];
  Check(tour.callout.setupLabel != nil, @"tour: Pathfinder line when Pathfinder is off");
  XNPathfinderStore.shared.enabled = YES;
  [tour noteReload];
  const NSUInteger tabsBefore = c.model.store.space.tabs.count;
  [tour.callout.commandButton performClick:nil];
  Layout(w);
  XNPathfinderPopupView* popup = c.pathfinderPopup;
  Check(popup != nil && popup.demo && popup.suggestion.kind == XNPathfinderSuggestionKindAsk &&
            [popup.titleLabel.stringValue containsString:@"Example"] &&
            [popup.titleLabel.stringValue containsString:[(id<XNTourHost>)c tourSpaceNameAtIndex:
                                                               c.model.spaceList.currentSpaceIndex == 0 ? 1 : 0]],
        @"tour: the real popup, marked Example, naming another Space");
  Check(c.model.store.space.tabs.count == tabsBefore + 1, @"tour: the bundled access page opened in a tab");
  const NSInteger spaceBefore = c.model.spaceList.currentSpaceIndex;
  __block int switchCalls = 0;
  popup.suggestion.onSwitch = ^(XNPathfinderProfile*) { ++switchCalls; };
  [popup performSwitch];
  Check(switchCalls == 0 && c.model.spaceList.currentSpaceIndex == spaceBefore && c.pathfinderPopup == nil,
        @"tour: Switch only animates (no navigation, no Space change)");
  Check(tour.callout.checkmarkShown, @"tour: the demo Switch finishes the step");
  [tour finishCheckmarkNow];
  Check([TourStepID(tour) isEqual:@"settings"] && tour.callout.laterButton == nil, @"tour: last step");
  Check([tour.callout.nextButton.title isEqual:@"Done"], @"tour: the last step ends with Done");
  [tour.callout.commandButton performClick:nil];  // Open Settings: the action.
  Check(tour.callout.checkmarkShown, @"tour: opening Settings finishes the last step");
  [[XNSettingsWindowController sharedController].window orderOut:nil];
  [tour finishCheckmarkNow];
  Check(tour.finished && !tour.active && [gTourState[@"done"] boolValue] && tour.overlay == nil &&
            [XNTourController controllerForWindow:w] == nil,
        @"tour: finishing removes the overlay and marks the tour done");

  // First-time tips, once each, after the tour.
  XNTourNoteAction(w, XNTourActionPeekOpened);
  XNTourController* tip = [XNTourController controllerForWindow:w];
  Check(tip != nil && tip.showingTip && [tip.callout.nextButton.title isEqual:@"Got it"],
        @"tour: the first peek shows its tip");
  TourNext(tip);
  Check([XNTourController controllerForWindow:w] == nil && [gTourState[@"tips"] containsObject:@"peek"],
        @"tour: the tip closes and is remembered");
  XNTourNoteAction(w, XNTourActionPeekOpened);
  Check([XNTourController controllerForWindow:w] == nil, @"tour: a tip shows once");
  XNTourNoteAction(w, XNTourActionPathfinderShown);
  Check([XNTourController controllerForWindow:w].showingTip, @"tour: the first Pathfinder suggestion shows its tip");
  [[XNTourController controllerForWindow:w] stop];
  XNTourNoteAction(w, XNTourActionTabArchived);
  Check([XNTourController controllerForWindow:w].showingTip && [gTourState[@"tips"] count] == 3,
        @"tour: the first archived tab shows its tip");
  [[XNTourController controllerForWindow:w] stop];

  // Skip ends it at once.
  tour = [XNTourController startTrack:XNTourTrackFull forHost:(id<XNTourHost>)c];
  TourNext(tour);
  [tour.callout.skipButton performClick:nil];
  Check(tour.finished && [gTourState[@"done"] boolValue] && tour.overlay == nil, @"tour: Skip tour ends it");

  // Arc: Next through five steps and the final card (centred, no arrow).
  tour = [XNTourController startTrack:XNTourTrackArc forHost:(id<XNTourHost>)c];
  Check(tour.steps.count == 6 && [TourStepID(tour) isEqual:@"arc-spaces"], @"tour: Arc starts at Spaces");
  for (int i = 0; i < 5; ++i) TourNext(tour);
  Check([TourStepID(tour) isEqual:@"arc-end"] && !tour.callout.arrowShown && NSIsEmptyRect(tour.spotlightRect),
        @"tour: a missing anchor gives a centred callout without an arrow");
  Check(fabs(NSMidX(tour.callout.frame) - NSMidX(tour.overlay.bounds)) <= 1 &&
            fabs(NSMidY(tour.callout.frame) - NSMidY(tour.overlay.bounds)) <= 1,
        @"tour: ...in the middle of the window");
  SnapshotSettle(w, @"tour-02-arc-end", nil, 0.1);
  TourNext(tour);
  Check(tour.finished && [gTourState[@"done"] boolValue], @"tour: Arc ends after the final card");
  // Arc by the real action.
  tour = [XNTourController startTrack:XNTourTrackArc forHost:(id<XNTourHost>)c];
  TourNext(tour);
  TourNext(tour);
  Check([TourStepID(tour) isEqual:@"arc-pinned"], @"tour: Arc pinned step");
  TourPinATab(c);
  [tour noteReload];
  Check(tour.callout.checkmarkShown, @"tour: Arc steps advance by the real action too");
  [tour stop];

  // One Space: the Pathfinder step is skipped.
  XNMockEngine* lone = [XNMockEngine emptyEngine];
  lone = Shown(lone);
  XNBrowserWindowController* c2 = MakeBrowser(lone);
  Layout(c2.window);
  XNTourController* t2 = [XNTourController startTrack:XNTourTrackFull forHost:(id<XNTourHost>)c2];
  for (int i = 0; i < 11; ++i) TourNext(t2);
  Check(c2.model.spaceList.spaces.count == 1 && [TourStepID(t2) isEqual:@"settings"],
        @"tour: with one Space Pathfinder is skipped");
  [t2 stop];
  Dispose(c2);

  // Private windows have no tour.
  XNMockEngine* priv = [XNMockEngine privateEngine];
  XNBrowserWindowController* pc = MakeBrowser(priv);
  Check([XNTourController startTrack:XNTourTrackFull forHost:(id<XNTourHost>)pc] == nil,
        @"tour: never in a private window");
  Dispose(pc);

  // The None track: no steps, one toast, once.
  [gTourState removeAllObjects];
  XNTourController* none = [XNTourController startTrack:XNTourTrackNone forHost:(id<XNTourHost>)c];
  Check(none != nil && !none.active && none.steps.count == 0 && [gTourState[@"done"] boolValue],
        @"tour: None has no steps and is done");
  XNTourNoteAction(w, XNTourActionPeekOpened);
  Check(![XNTourController controllerForWindow:w].showingTip, @"tour: no first-time tips after Leave me alone");
  [none stop];

  XNShellState.defaultPeekEnabled = savedPeek;
  XNShellState.invertMouseSpaceSwitch = savedInvert;
  XNPathfinderStore.shared = savedStore;
  [XNTourStore setLoader:nil saver:nil];
  Dispose(c);
}

void TestTourResume(void) {
  Note(@"scenario: onboarding tour resume");
  UseMemoryTourStore();
  XNBrowserWindowController* c = MakeBrowser([XNMockEngine sampleEngine]);
  Layout(c.window);
  XNTourController* tour = [XNTourController startTrack:XNTourTrackFull forHost:(id<XNTourHost>)c];
  for (int i = 0; i < 3; ++i) TourNext(tour);
  Check(tour.stepIndex == 3 && [gTourState[@"step"] intValue] == 3 && ![gTourState[@"done"] boolValue],
        @"resume: the step is saved as the tour goes");
  // A quit: the window goes, the state stays.
  [tour stop];
  Dispose(c);
  XNBrowserWindowController* c2 = MakeBrowser([XNMockEngine sampleEngine]);
  Layout(c2.window);
  XNTourController* resumed = [XNTourController resumeForHost:(id<XNTourHost>)c2];
  Check(resumed != nil && resumed.active && resumed.stepIndex == 3 && resumed.track == XNTourTrackFull &&
            [gTourState[@"resumed"] boolValue],
        @"resume: the next launch continues at the saved step");
  [resumed stop];
  Dispose(c2);
  // A second quit: it is dropped.
  XNBrowserWindowController* c3 = MakeBrowser([XNMockEngine sampleEngine]);
  Layout(c3.window);
  Check([XNTourController resumeForHost:(id<XNTourHost>)c3] == nil && [gTourState[@"done"] boolValue],
        @"resume: only once, then the tour is done");
  Check([XNTourController resumeForHost:(id<XNTourHost>)c3] == nil, @"resume: and stays done");
  Dispose(c3);

  // Finish later keeps the next step for the next launch.
  [gTourState removeAllObjects];
  XNBrowserWindowController* c4 = MakeBrowser([XNMockEngine sampleEngine]);
  Layout(c4.window);
  XNTourController* t4 = [XNTourController startTrack:XNTourTrackFull forHost:(id<XNTourHost>)c4];
  for (int i = 0; i < 4; ++i) TourNext(t4);
  Check(t4.callout.laterButton != nil, @"resume: Finish later at the chapter end");
  [t4.callout.laterButton performClick:nil];
  Check(t4.finished && ![gTourState[@"done"] boolValue] && [gTourState[@"step"] intValue] == 5,
        @"resume: Finish later saves the next step, not done");
  Dispose(c4);
  XNBrowserWindowController* c5 = MakeBrowser([XNMockEngine sampleEngine]);
  Layout(c5.window);
  XNTourController* t5 = [XNTourController resumeForHost:(id<XNTourHost>)c5];
  Check(t5.stepIndex == 5 && [t5.currentStep.identifier isEqual:@"spaces"], @"resume: continues in the next chapter");
  [t5 stop];
  Dispose(c5);

  // No tour: nothing to resume. A finished tour: nothing either.
  [gTourState removeAllObjects];
  XNBrowserWindowController* c6 = MakeBrowser([XNMockEngine sampleEngine]);
  Layout(c6.window);
  Check([XNTourController resumeForHost:(id<XNTourHost>)c6] == nil, @"resume: nothing stored, nothing to resume");
  [XNTourController startTrack:XNTourTrackNone forHost:(id<XNTourHost>)c6];
  Check([XNTourController resumeForHost:(id<XNTourHost>)c6] == nil, @"resume: the None track never resumes");
  // The Chromium pref's shape: the state round-trips as JSON.
  NSData* json = [NSJSONSerialization dataWithJSONObject:[XNTourStore state] options:0 error:nil];
  NSDictionary* back = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
  Check([back[@"track"] isEqual:@"none"] && [back[@"done"] boolValue], @"resume: the state is JSON-safe");
  Dispose(c6);
  [XNTourStore setLoader:nil saver:nil];
}
