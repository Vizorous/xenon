// Copyright 2026 The Xenon Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Included inside xn_ui_tests.mm's anonymous namespace, after
// xn_ui_tests_welcome.inc (which has the welcome helpers):
//   TestSearchEngineOrder: one engine order for every profile.
//   TestInkOnAccent: the ink on each macOS accent, and the import button.
//   TestImportBrowserLogos: a bundled logo for every browser the sheet names.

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
