// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Day-to-day coverage for the standalone `--uitest` suite (settings plan
// section 7.2, phase T): accessibility labels of the browser window, sidebar
// keyboard reachability, Reduce Motion / Reduce Transparency / Increase
// Contrast through in-process test overrides (never the system settings),
// and golden screenshots of every Settings pane in light and dark.
//
// Textually included by xn_ui_tests.mm inside its anonymous namespace (it uses
// that file's helpers: Check, Note, Spin, MakeBrowser, CaptureWindow, ...).
//
// Known gaps: a check of a feature Xenon does not have yet is a Gap(): it
// prints "# GAP: ..." (with the reason) and does not fail the run, unless
// XN_STRICT_GAPS=1 is set, which turns every gap into a FAIL. Gaps are listed
// in build/xenon-wip-T/decisions-T.md (and later docs/xenon-decisions.md).

int gDayGaps = 0;

void Gap(BOOL ok, NSString* name, NSString* reason) {
  const char* strict = getenv("XN_STRICT_GAPS");
  if (ok || (strict && *strict == '1')) {
    Check(ok, ok ? name : [name stringByAppendingFormat:@" [gap: %@]", reason]);
    return;
  }
  ++gDayGaps;
  printf("# GAP: %s -- %s\n", name.UTF8String, reason.UTF8String);
  fflush(stdout);
}

#pragma mark Accessibility display overrides (test only)

// -[NSWorkspace accessibilityDisplayShouldReduceMotion] and friends answer
// from these while installed (-1: the real system value). In-process only:
// the system settings are never touched.
int gDayReduceMotion = -1;
int gDayReduceTransparency = -1;
int gDayIncreaseContrast = -1;

struct DayAXOverride {
  SEL sel;
  int* value;
  IMP original;
};
DayAXOverride gDayAX[] = {
    {@selector(accessibilityDisplayShouldReduceMotion), &gDayReduceMotion, nullptr},
    {@selector(accessibilityDisplayShouldReduceTransparency), &gDayReduceTransparency, nullptr},
    {@selector(accessibilityDisplayShouldIncreaseContrast), &gDayIncreaseContrast, nullptr},
};

void DayInstallAXOverrides() {
  for (DayAXOverride& o : gDayAX) {
    if (o.original) continue;
    Method m = class_getInstanceMethod(NSWorkspace.class, o.sel);
    if (!m) continue;
    IMP orig = method_getImplementation(m);
    int* value = o.value;
    SEL sel = o.sel;
    IMP imp = imp_implementationWithBlock(^BOOL(id self) {
      if (*value >= 0) return *value == 1;
      return ((BOOL(*)(id, SEL))orig)(self, sel);
    });
    o.original = method_setImplementation(m, imp);
  }
}

void DayRemoveAXOverrides() {
  for (DayAXOverride& o : gDayAX) {
    if (!o.original) continue;
    method_setImplementation(class_getInstanceMethod(NSWorkspace.class, o.sel), o.original);
    o.original = nullptr;
    *o.value = -1;
  }
}

// What the system posts when one of those settings changes.
void DayPostAXChange() {
  [NSWorkspace.sharedWorkspace.notificationCenter
      postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                    object:NSWorkspace.sharedWorkspace];
  Spin(0.2);
}

// RGBA8 pixels of |image| (premultiplied last, device RGB).
NSMutableData* DayPixels(CGImageRef image) {
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  NSMutableData* data = [NSMutableData dataWithLength:w * h * 4];
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx = CGBitmapContextCreate(data.mutableBytes, w, h, 8, w * 4, cs,
                                           (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
  CGContextRelease(ctx);
  CGColorSpaceRelease(cs);
  return data;
}

// Fraction of pixels whose largest channel difference exceeds |tolerance|,
// ignoring the pixel rectangles in |masks| (image pixels, top-left origin).
// -1 when the sizes differ.
double DayDiffFraction(CGImageRef a, CGImageRef b, int tolerance, NSArray<NSValue*>* masks,
                       CGImageRef* diffOut) {
  size_t w = CGImageGetWidth(a), h = CGImageGetHeight(a);
  if (w != CGImageGetWidth(b) || h != CGImageGetHeight(b) || !w || !h) {
    return -1;
  }
  NSMutableData* pa = DayPixels(a);
  NSMutableData* pb = DayPixels(b);
  NSMutableData* pd = diffOut ? [NSMutableData dataWithLength:w * h * 4] : nil;
  const uint8_t* x = (const uint8_t*)pa.bytes;
  const uint8_t* y = (const uint8_t*)pb.bytes;
  uint8_t* d = (uint8_t*)pd.mutableBytes;
  size_t differing = 0, counted = 0;
  for (size_t row = 0; row < h; ++row) {
    for (size_t col = 0; col < w; ++col) {
      BOOL masked = NO;
      for (NSValue* m in masks) {
        NSRect r = m.rectValue;
        if (col >= NSMinX(r) && col < NSMaxX(r) && row >= NSMinY(r) && row < NSMaxY(r)) {
          masked = YES;
          break;
        }
      }
      size_t i = (row * w + col) * 4;
      if (masked) {
        if (d) d[i + 3] = 0;
        continue;
      }
      ++counted;
      int diff = 0;
      for (int ch = 0; ch < 4; ++ch) diff = std::max(diff, std::abs((int)x[i + ch] - (int)y[i + ch]));
      if (diff > tolerance) {
        ++differing;
        if (d) {
          d[i] = 255;
          d[i + 3] = 255;
        }
      } else if (d) {
        d[i] = d[i + 1] = d[i + 2] = x[i] / 3;
        d[i + 3] = 255;
      }
    }
  }
  if (diffOut) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pd.mutableBytes, w, h, 8, w * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    *diffOut = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
  }
  return counted ? (double)differing / (double)counted : 0;
}

CGImageRef DayCrop(CGImageRef image, NSWindow* w, NSView* view) {
  CGFloat scale = (CGFloat)CGImageGetWidth(image) / NSWidth(w.frame);
  NSRect r = [view convertRect:view.bounds toView:nil];
  CGRect crop = CGRectMake(NSMinX(r) * scale, (NSHeight(w.frame) - NSMaxY(r)) * scale,
                           NSWidth(r) * scale, NSHeight(r) * scale);
  return CGImageCreateWithImageInRect(image, crop);
}

#pragma mark Accessibility labels and keyboard

void TestDayBrowserAccessibility(void) {
  Note(@"scenario: day / browser window accessibility (labels, sidebar rows, keyboard)");
  XNBrowserModel* model = [XNBrowserModel sampleModel];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  // Every visible control of the window (sidebar, toolbar strip, space
  // switcher, favorites) has a name VoiceOver can read.
  NSMutableArray* bad = [NSMutableArray array];
  AXProblems(w.contentView, bad);
  // Known: the sidebar's tab table (an NSTableView) has no accessibility name.
  NSMutableArray* known = [NSMutableArray array];
  for (NSString* p in bad) {
    if ([p hasPrefix:@"XNTabTable "]) [known addObject:p];
  }
  [bad removeObjectsInArray:known];
  Check(bad.count == 0,
        bad.count ? [NSString stringWithFormat:@"a11y: browser window has no unlabelled control -- %@",
                                               [bad componentsJoinedByString:@"; "]]
                  : @"a11y: browser window has no unlabelled control (tab table aside)");
  Check(known.count == 0, @"a11y: the sidebar tab list is a named table (\"Tabs\")");
  // Icon buttons: a label (VoiceOver) and a tooltip (pointer users) both.
  NSMutableArray* noTip = [NSMutableArray array];
  for (NSButton* b in ViewsOfClass(w.contentView, NSButton.class)) {
    if (b.hiddenOrHasHiddenAncestor || b.title.length) continue;
    if (!b.toolTip.length) [noTip addObject:b.accessibilityLabel ?: NSStringFromClass(b.class)];
  }
  Gap(noTip.count == 0,
      [NSString stringWithFormat:@"a11y: every icon button has a tooltip (%lu without)",
                                 (unsigned long)noTip.count],
      [NSString stringWithFormat:@"icon buttons without a tooltip: %@",
                                 [noTip componentsJoinedByString:@", "]]);
  // A sidebar row reads as its tab: the row (or its title text) carries the
  // tab's title.
  NSArray<XNSidebarTabRow*>* rows = TabRows(c);
  NSUInteger named = 0;
  for (XNSidebarTabRow* row in rows) {
    NSString* title = row.tab.title ?: @"";
    BOOL ok = [row.accessibilityLabel isEqualToString:title];
    for (NSTextField* f in ViewsOfClass(row, NSTextField.class)) {
      ok |= !f.hiddenOrHasHiddenAncestor && [f.stringValue isEqualToString:title];
    }
    named += ok;
  }
  Check(rows.count > 0 && named == rows.count,
        [NSString stringWithFormat:@"a11y: every sidebar row exposes its tab title (%lu of %lu)",
                                   (unsigned long)named, (unsigned long)rows.count]);
  NSUInteger elements = 0;
  for (XNSidebarTabRow* row in rows) {
    elements += row.isAccessibilityElement && row.accessibilityRole.length &&
                [row.accessibilityLabel isEqualToString:row.tab.title ?: @""];
  }
  Check(rows.count && elements == rows.count,
        @"a11y: a sidebar row is one VoiceOver element (role + tab title)");
  // Keyboard: the sidebar's tab list can take focus (Full Keyboard Access),
  // and the model-level keyboard path (Ctrl+Tab / Cmd+1..9) moves the row
  // highlight.
  BOOL focusable = NO;
  for (NSView* v in ViewsOfClass(c.sidebar, NSView.class)) {
    if ([v isKindOfClass:NSTableView.class] || [v isKindOfClass:XNSidebarTabRow.class]) {
      focusable |= v.acceptsFirstResponder && v.canBecomeKeyView;
    }
  }
  Check(focusable, @"keyboard: the sidebar tab list is reachable with Tab (Full Keyboard Access)");
  NSInteger before = model.store.currentSpace.activeIndex;
  [model selectNextTab];
  Layout(w);
  NSInteger after = model.store.currentSpace.activeIndex;
  XNSidebarTabRow* activeRow = nil;
  for (XNSidebarTabRow* row in TabRows(c)) {
    if (row.active) activeRow = row;
  }
  Check(after != before && activeRow.tab == model.store.currentSpace.tabs[(NSUInteger)after],
        @"keyboard: next tab (Ctrl+Tab path) moves the sidebar highlight with it");
  [model selectPreviousTab];
  Layout(w);
  Check(model.store.currentSpace.activeIndex == before, @"keyboard: previous tab goes back");
  Dispose(c);
}

#pragma mark Reduce Motion / Reduce Transparency / Increase Contrast

void TestDayAccessibilityDisplay(void) {
  Note(@"scenario: day / Reduce Motion, Reduce Transparency, Increase Contrast (test overrides)");
  const NSInteger savedOverride = XNSidebarView.reduceMotionOverride;
  XNSidebarView.reduceMotionOverride = -1;  // Follow the (overridden) system value.
  DayInstallAXOverrides();
  XNBrowserModel* model = [XNBrowserModel sampleModel];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;

  gDayReduceMotion = 1;
  DayPostAXChange();
  Check(XNSidebarView.reduceMotion, @"reduce motion: the sidebar follows the system setting (on)");
  gDayReduceMotion = 0;
  DayPostAXChange();
  Check(!XNSidebarView.reduceMotion, @"reduce motion: and off again");

  // Each setting on its own: the window keeps rendering (non-blank), and the
  // sidebar should visibly adapt. "Adapts" compares the setting's capture with
  // the capture right after switching it off again, against the noise of two
  // plain captures (glass and backdrop are not bit-stable).
  gDayReduceMotion = 1;  // No animation in flight while capturing.
  DayPostAXChange();
  CGImageRef (^sidebarShot)(NSString*) = ^CGImageRef(NSString* name) {
    [c.window.contentView setNeedsDisplay:YES];
    Layout(w);
    Spin(0.5);
    CGImageRef img = CaptureWindow(w);
    if (!img) return (CGImageRef) nullptr;
    if (name) WritePNG(img, [gOutDir stringByAppendingPathComponent:name]);
    CGImageRef side = DayCrop(img, w, c.sidebar);
    CGImageRelease(img);
    return side;
  };
  CGImageRef plainA = sidebarShot(nil);
  CGImageRef plainB = sidebarShot(@"day-ax-plain.png");
  const double noise = (plainA && plainB) ? DayDiffFraction(plainA, plainB, 8, @[], nullptr) : 1;
  Check(plainA && plainB && noise < 0.05,
        [NSString stringWithFormat:@"accessibility display: two plain captures agree (%.2f%% noise)", noise * 100]);
  struct Setting {
    NSString* name;
    int* value;
    NSString* gap;
  };
  const Setting settings[] = {
      {@"Reduce Transparency", &gDayReduceTransparency,
       @"the sidebar did not change: neither AppKit's glass nor Xenon reacted to "
       @"accessibilityDisplayShouldReduceTransparency"},
      {@"Increase Contrast", &gDayIncreaseContrast,
       @"the sidebar did not change: neither AppKit's glass nor Xenon reacted to "
       @"accessibilityDisplayShouldIncreaseContrast"},
  };
  for (const Setting& s : settings) {
    *s.value = 1;
    DayPostAXChange();
    NSString* file = [NSString stringWithFormat:@"day-ax-%@.png",
                                                [s.name stringByReplacingOccurrencesOfString:@" " withString:@"-"]];
    CGImageRef on = sidebarShot(file);
    CGImageRef full = CaptureWindow(w);
    Check(full && OpaqueFraction(full) > 0.5,
          [NSString stringWithFormat:@"%@: the window still renders", s.name]);
    if (full) CGImageRelease(full);
    *s.value = 0;
    DayPostAXChange();
    CGImageRef off = sidebarShot(nil);
    double diff = (on && off) ? DayDiffFraction(on, off, 8, @[], nullptr) : 0;
    Gap(diff > std::max(0.02, noise * 2),
        [NSString stringWithFormat:@"%@: the sidebar adapts (%.2f%% pixels change, noise %.2f%%)", s.name,
                                   diff * 100, noise * 100],
        s.gap);
    if (on) CGImageRelease(on);
    if (off) CGImageRelease(off);
  }
  if (plainA) CGImageRelease(plainA);
  if (plainB) CGImageRelease(plainB);
  Dispose(c);
  DayRemoveAXOverrides();
  DayPostAXChange();
  XNSidebarView.reduceMotionOverride = savedOverride;
}

#pragma mark Golden screenshots of the Settings panes

// docs/xenon-verify/golden/ of the repository this file was compiled from
// (found by walking up from __FILE__ to the folder holding
// docs/xenon-settings-plan.md), or $XN_GOLDEN_DIR.
NSString* DayGoldenDir(void) {
  if (const char* env = getenv("XN_GOLDEN_DIR")) {
    if (*env) return @(env);
  }
  NSString* dir = [@(__FILE__) stringByDeletingLastPathComponent];
  NSFileManager* fm = NSFileManager.defaultManager;
  for (int i = 0; i < 12 && dir.length > 1; ++i) {
    if ([fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"docs/xenon-settings-plan.md"]]) {
      return [dir stringByAppendingPathComponent:@"docs/xenon-verify/golden"];
    }
    dir = [dir stringByDeletingLastPathComponent];
  }
  return nil;
}

CGImageRef DayLoadPNG(NSString* path) {
  NSData* data = [NSData dataWithContentsOfFile:path];
  NSBitmapImageRep* rep = data ? [[NSBitmapImageRep alloc] initWithData:data] : nil;
  return rep.CGImage ? CGImageRetain(rep.CGImage) : nullptr;
}

// Tolerance (documented in docs/xenon-verify/golden/README.md): a pixel
// differs when one channel moved by more than 40 of 255 (antialiasing, glass
// noise and the colour of the desktop behind a translucent toolbar stay
// below); the pane fails when more than 1.5% of the unmasked pixels differ.
// Mask: the title bar's window buttons (their look follows key / main state,
// which a test window does not control).
constexpr int kDayGoldenChannelTolerance = 40;
constexpr double kDayGoldenMaxFraction = 0.015;

void TestDaySettingsGoldens(void) {
  Note(@"scenario: day / golden screenshots of every Settings pane (light, dark)");
  NSString* dir = DayGoldenDir();
  Check(dir != nil, @"golden: docs/xenon-verify/golden found (or XN_GOLDEN_DIR set)");
  if (!dir) return;
  const char* update = getenv("XN_UPDATE_GOLDEN");
  const BOOL rewrite = update && *update == '1';
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                           attributes:nil error:nil];
  XNBrowserModel* model = [XNBrowserModel sampleModel];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNPathfinderStore* savedShared = XNPathfinderStore.shared;
  XNPathfinderStore* store = MakeStore();
  XNPathfinderStore.shared = store;
  XNShortcutStore* savedShortcuts = XNShortcutStore.shared;
  XNShortcutStore.shared = [[XNShortcutStore alloc] init];
  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  XNPathfinderStore* savedStore = wc.store;
  wc.store = store;
  wc.animationsEnabled = NO;
  [wc.window orderOut:nil];
  [wc showForModel:model section:XNSettingsSectionGeneral relativeToWindow:c.window];
  // A fixed place on the test display: the glass samples the same backdrop
  // every run.
  ParkWindow(wc.window, NSMakePoint(-11000, -11000));
  XNAppearanceChoice savedChoice = XNCurrentAppearanceChoice();
  int created = 0, compared = 0;
  for (int dark = 0; dark < 2; ++dark) {
    XNApplyAppearanceFromHost(dark ? XNAppearanceChoiceDark : XNAppearanceChoiceLight);
    Spin(0.3);
    for (NSInteger i = 0; i < kXNSettingsSectionCount; ++i) {
      [wc selectSection:(XNSettingsSection)i];
      [wc.window.contentView layoutSubtreeIfNeeded];
      [wc.window displayIfNeeded];
      Spin(0.5);
      NSString* pane = [XNSettingsSectionTitle((XNSettingsSection)i) lowercaseString];
      NSString* name = [NSString stringWithFormat:@"settings-%@-%@", pane, dark ? @"dark" : @"light"];
      CGImageRef shot = CaptureWindow(wc.window);
      Check(shot != nullptr, [NSString stringWithFormat:@"golden %@: captured", name]);
      if (!shot) continue;
      WritePNG(shot, [gOutDir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]]);
      NSString* goldenPath = [dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
      CGImageRef golden = rewrite ? nullptr : DayLoadPNG(goldenPath);
      if (!golden) {
        WritePNG(shot, goldenPath);
        ++created;
        Note([NSString stringWithFormat:@"golden %@: %@ (%zux%zu) -> %@", name,
                                        rewrite ? @"rewritten" : @"created", CGImageGetWidth(shot),
                                        CGImageGetHeight(shot), goldenPath]);
        CGImageRelease(shot);
        continue;
      }
      const CGFloat scale = (CGFloat)CGImageGetWidth(shot) / NSWidth(wc.window.frame);
      NSArray* masks = @[ [NSValue valueWithRect:NSMakeRect(0, 0, 90 * scale, 34 * scale)] ];
      CGImageRef diffImage = nullptr;
      double fraction = DayDiffFraction(shot, golden, kDayGoldenChannelTolerance, masks, &diffImage);
      ++compared;
      if (diffImage && fraction > kDayGoldenMaxFraction) {
        WritePNG(diffImage, [gOutDir stringByAppendingPathComponent:[name stringByAppendingString:@"-diff.png"]]);
      }
      Check(fraction >= 0 && fraction <= kDayGoldenMaxFraction,
            fraction < 0 ? [NSString stringWithFormat:@"golden %@: same size as the golden (%zux%zu vs %zux%zu; "
                                                      @"another display scale? XN_UPDATE_GOLDEN=1 to re-approve)",
                                                      name, CGImageGetWidth(shot), CGImageGetHeight(shot),
                                                      CGImageGetWidth(golden), CGImageGetHeight(golden)]
                         : [NSString stringWithFormat:@"golden %@: matches (%.2f%% pixels differ, max %.1f%%)", name,
                                                      fraction * 100, kDayGoldenMaxFraction * 100]);
      if (diffImage) CGImageRelease(diffImage);
      CGImageRelease(golden);
      CGImageRelease(shot);
    }
  }
  Note([NSString stringWithFormat:@"golden: %d compared, %d created", compared, created]);
  XNApplyAppearanceFromHost(savedChoice);
  [wc.window orderOut:nil];
  wc.store = savedStore;
  XNPathfinderStore.shared = savedShared;
  XNShortcutStore.shared = savedShortcuts;
  Dispose(c);
}

void TestDaySummary(void) {
  Note([NSString stringWithFormat:@"day: %d known gap(s) (XN_STRICT_GAPS=1 makes them fail)", gDayGaps]);
}
