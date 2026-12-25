// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// `--xenon-selftest=welcome --xenon-selftest-page-base=http://127.0.0.1:8799/`:
// the first-launch welcome's effects in a throwaway profile (the welcome
// itself is skipped under --xenon-selftest; the standalone TestWelcome drives
// its pages). Included by xn_selftest.mm (anonymous namespace, its helpers).
// - The picked apps' icon prefetch stores a local fixture page's
//   apple-touch-icon in the profile's FaviconService (no real site).
// - XNApplyWelcomeChoices: search engine, Helium services prefs, appearance,
//   Space colours, favorites appended and persisted in Xenon State.
// - The password manager pick: the route taken (store page without the
//   extension proxy, install with it) through the test hook; nothing is
//   installed or opened.

void RunWelcome() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: welcome");
  if (PageBase().empty()) {
    Check(false, @"welcome: needs --xenon-selftest-page-base (fixture server)");
    return;
  }
  ResetXenon(e);
  XNChromiumBrowserModel* model = e.model;
  Profile* profile = e.b->GetProfile();
  NSString* base = base::SysUTF8ToNSString(PageBase());

  // The icon URL a page names.
  Check(xenon::WelcomeIconURLFromHTML(
            "<link rel=icon href=/s.png><link rel='apple-touch-icon' sizes=120x120 href=a.png>"
            "<LINK REL=\"apple-touch-icon\" SIZES=\"180x180\" HREF=\"/b.png?x=1&amp;y=2\">",
            "https://app.example/p/q") == "https://app.example/b.png?x=1&y=2",
        @"welcome: the largest apple-touch-icon wins");
  Check(xenon::WelcomeIconURLFromHTML("<link rel=\"shortcut icon\" href=\"//cdn.example/f.ico\">",
                                      "https://app.example/") == "https://cdn.example/f.ico",
        @"welcome: else rel=icon");
  Check(xenon::WelcomeIconURLFromHTML("<title>x</title>", "https://app.example/").empty() &&
            xenon::WelcomeIconURLFromHTML("<link rel=icon href=\"javascript:1\">", "https://a.example/")
                .empty(),
        @"welcome: no usable link: none (then /favicon.ico)");

  // 1. Prefetch: the fixture page's apple-touch-icon (green) lands in the
  // favicon database under the page URL.
  NSString* appURL = [base stringByAppendingString:@"xn-welcome-app.html"];
  __block NSInteger stored = -1;
  [model prefetchFaviconsForPageURLs:@[ appURL ]
                          completion:^(NSInteger count) {
                            stored = count;
                          }];
  WaitFor(^{ return stored >= 0; }, 15);
  Check(stored == 1, [NSString stringWithFormat:@"welcome: picked app's icon stored (%ld)", (long)stored]);
  __block NSImage* icon = nil;
  __block bool asked = false;
  favicon::FaviconService* favicons =
      FaviconServiceFactory::GetForProfile(profile, ServiceAccessType::EXPLICIT_ACCESS);
  base::CancelableTaskTracker tracker;
  if (favicons) {
    favicons->GetFaviconImageForPageURL(
        GURL(base::SysNSStringToUTF8(appURL)),
        base::BindOnce(^(const favicon_base::FaviconImageResult& result) {
          icon = result.image.IsEmpty() ? nil : result.image.ToNSImage();
          asked = true;
        }),
        &tracker);
  }
  WaitFor(^{ return asked; }, 10);
  NSColor* center = nil;
  if (icon) {
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithData:icon.TIFFRepresentation];
    center = [[rep colorAtX:rep.pixelsWide / 2 y:rep.pixelsHigh / 2]
        colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  }
  Check(center && center.greenComponent > 0.6 && center.redComponent < 0.3,
        [NSString stringWithFormat:@"welcome: FaviconService has the apple-touch-icon (green) for the page (%@)",
                                   center]);

  // 2. Apply.
  XNWelcomeChoices* choices = [XNWelcomeChoices defaultChoices];
  choices.completed = YES;
  choices.appearance = XNAppearanceChoiceDark;
  choices.spaceColors = @[ [NSColor colorWithSRGBRed:0.9 green:0.2 blue:0.3 alpha:1],
                           [NSColor colorWithSRGBRed:0.2 green:0.3 blue:0.9 alpha:1] ];
  choices.heliumServices = @{
    @"helium.services.enabled" : @YES,
    @"helium.services.bangs" : @NO,
    @"helium.services.ext_proxy" : @NO,
    @"helium.services.ublock_assets" : @YES,
    @"helium.services.browser_updates" : @YES,
  };
  choices.searchEngine = @"google";
  NSString* red = [base stringByAppendingString:@"xn-red.html"];
  NSString* blue = [base stringByAppendingString:@"xn-blue.html"];
  choices.appURLs = @[ red, blue ];
  choices.makeDefaultBrowser = NO;  // Never the OS prompt in a test.
  NSArray* favoritesBefore = [model.store.favorites valueForKey:@"url"];
  XNApplyWelcomeChoices(choices, model);
  TemplateURLService* turls = ChromeAutocompleteProviderClient(profile).GetTemplateURLService();
  WaitFor(^{
    const TemplateURL* d = turls ? turls->GetDefaultSearchProvider() : nullptr;
    return d && d->keyword() == u"google.com";
  }, 10);
  const TemplateURL* dsp = turls ? turls->GetDefaultSearchProvider() : nullptr;
  Check(dsp && dsp->keyword() == u"google.com",
        [NSString stringWithFormat:@"welcome: default search engine is the pick (%@)",
                                   dsp ? base::SysUTF16ToNSString(dsp->keyword()) : @"none"]);
  PrefService* prefs = profile->GetPrefs();
  Check(prefs->GetBoolean("helium.services.enabled") && !prefs->GetBoolean("helium.services.bangs") &&
            !prefs->GetBoolean("helium.services.ext_proxy") &&
            prefs->GetBoolean("helium.services.ublock_assets"),
        @"welcome: Helium services prefs (on, bangs off, proxy off, filter lists on)");
  Check(XNCurrentAppearanceChoice() == XNAppearanceChoiceDark, @"welcome: appearance dark");
  Check(model.store.space.backgroundPoints.count == 2, @"welcome: the Space's colours");
  Spin(0.5);
  NSArray* favoritesAfter = [model.store.favorites valueForKey:@"url"];
  NSArray* expected = [favoritesBefore arrayByAddingObjectsFromArray:@[ red, blue ]];
  Check([favoritesAfter isEqualToArray:expected],
        [NSString stringWithFormat:@"welcome: apps appended as favorites (%@)", favoritesAfter]);
  NSDictionary* json = StateJSON(e);
  NSMutableArray* savedURLs = [NSMutableArray array];
  for (NSDictionary* item in json[@"favorites"]) {
    if (item[@"url"]) [savedURLs addObject:item[@"url"]];
  }
  Check([savedURLs containsObject:red] && [savedURLs containsObject:blue],
        [NSString stringWithFormat:@"welcome: favorites persisted in Xenon State (%@)", savedURLs]);

  // 3. Password manager: routes only (the hook stands in; nothing installed).
  __block std::string route;
  xenon::SetWelcomeInstallHookForTesting(
      base::BindRepeating(^(const std::string& id, const std::string& r) {
        route = r;
      }));
  __block NSString* opened = nil;
  NSString* fakeID = @"abcdefghijklmnopabcdefghijklmnop";
  xenon::SetPendingWelcomePasswordManager(fakeID);
  Check(xenon::PendingWelcomePasswordManager() == base::SysNSStringToUTF8(fakeID),
        @"welcome: password manager pick pending in local state");
  xenon::InstallPendingWelcomePasswordManager(e.b, ^(NSString* url) {
    opened = url;
  });
  Check(route == "store" && xenon::PendingWelcomePasswordManager().empty() && !opened,
        [NSString stringWithFormat:@"welcome: no extension proxy: the store page route, pick cleared (%s)",
                                   route.c_str()]);
  [model setBrowserSetting:XNBrowserSettingExtensionProxy value:@YES];
  route.clear();
  xenon::SetPendingWelcomePasswordManager(fakeID);
  xenon::InstallPendingWelcomePasswordManager(e.b, nil);
  Check(route == "install" && xenon::PendingWelcomePasswordManager().empty(),
        [NSString stringWithFormat:@"welcome: services with the proxy: the install route (%s)", route.c_str()]);
  xenon::SetPendingWelcomePasswordManager(@"not-an-id");
  Check(xenon::PendingWelcomePasswordManager().empty(), @"welcome: an invalid id is not kept");
  Check([xenon::WebStoreDetailURL("abcdefghijklmnopabcdefghijklmnop")
            isEqualToString:@"https://chromewebstore.google.com/detail/abcdefghijklmnopabcdefghijklmnop"],
        @"welcome: store page URL");
  xenon::SetWelcomeInstallHookForTesting(xenon::WelcomeInstallHook());

  // 4. The host gives the choices to the FIRST Space, whatever Space is shown
  // (an import may have added Spaces and switched to one).
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNStoredSpace* first = registry.spaces.firstObject;
  XNStoredSpace* other = [registry addSpaceNamed:@"Imported" emoji:@"" withProfile:NO];
  XNWindowHost* host = [XNWindowHost hostOfModel:model];
  Check(WaitFor(^{ return [host isSpaceReady:other.identifier]; }, 15), @"welcome: the second Space is ready");
  [host showSpace:other.identifier];
  Check(WaitFor(^{ return host.shownSpaceID == other.identifier; }, 10), @"welcome: the second Space is shown");
  NSArray<NSString*>* otherColours = [other.backgroundHexes copy];
  NSString* green = [base stringByAppendingString:@"xn-welcome-app.html"];
  XNWelcomeChoices* later = [XNWelcomeChoices defaultChoices];
  later.spaceColors = @[ [NSColor colorWithSRGBRed:0.1 green:0.8 blue:0.3 alpha:1] ];
  later.appURLs = @[ green ];
  [XNWindowHost applyWelcomeChoices:later hosts:@[ host ] triesLeft:40];
  Spin(1.0);
  Check([[model.store.favorites valueForKey:@"url"] containsObject:green] && first.backgroundHexes.count == 1,
        [NSString stringWithFormat:@"welcome: apps and colours go to the first Space (%@, %@)",
                                   [model.store.favorites valueForKey:@"url"], first.backgroundHexes]);
  XNChromiumBrowserModel* shown = [host modelForSpace:other.identifier];
  Check(![[shown.store.favorites valueForKey:@"url"] containsObject:green] &&
            [other.backgroundHexes isEqualToArray:otherColours] && host.shownSpaceID == other.identifier,
        @"welcome: the shown Space is left alone");
}
