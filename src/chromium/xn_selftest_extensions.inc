// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// `--xenon-selftest=extension-install`: a packed extension with only a manifest
// icon, installed through Xenon's "Add extension" card: Cancel and Return, no
// Chromium dialog. Installed, it is not pinned, and its real icon (not the
// blank image it has while loading) is in the puzzle menu and on the toolbar.
// Included by xn_selftest.mm.

NSString* const kInstallExtensionName = @"Xenon Install Extension";

void WriteRedIcon(NSString* path, NSInteger size) {
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                                  pixelsWide:size
                                                                  pixelsHigh:size
                                                               bitsPerSample:8
                                                             samplesPerPixel:4
                                                                    hasAlpha:YES
                                                                    isPlanar:NO
                                                              colorSpaceName:NSDeviceRGBColorSpace
                                                                 bytesPerRow:0
                                                                bitsPerPixel:0];
  unsigned char* data = rep.bitmapData;
  for (NSInteger y = 0; y < size; ++y) {
    for (NSInteger x = 0; x < size; ++x) {
      unsigned char* px = data + y * rep.bytesPerRow + x * 4;
      px[0] = 255;
      px[1] = px[2] = 0;
      px[3] = 255;
    }
  }
  [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path
                                                                          atomically:YES];
}

// Whether |image|, drawn at 2x, is red in the middle (a blank image is clear).
bool ImageIsRed(NSImage* image) {
  if (!image) return false;
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                                  pixelsWide:38
                                                                  pixelsHigh:38
                                                               bitsPerSample:8
                                                             samplesPerPixel:4
                                                                    hasAlpha:YES
                                                                    isPlanar:NO
                                                              colorSpaceName:NSDeviceRGBColorSpace
                                                                 bytesPerRow:0
                                                                bitsPerPixel:0];
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  [image drawInRect:NSMakeRect(0, 0, 38, 38)];
  [NSGraphicsContext restoreGraphicsState];
  NSColor* color = [rep colorAtX:19 y:19];
  return color.alphaComponent > 0.9 && color.redComponent > 0.7 && color.greenComponent < 0.3 &&
         color.blueComponent < 0.3;
}

void RunExtensionInstall() {
  Env e;
  if (!MakeEnv(&e)) return;
  Note(@"scenario: extension install (icon, not pinned)");
  base::ScopedAllowBlockingForTesting allow;
  id<XNBrowserModelProtocol> model = e.model;
  XNBrowserWindowController* c = e.c;
  Profile* profile = e.b->GetProfile();

  base::ScopedTempDir temp;
  Check(temp.CreateUniqueTempDir(), @"extension install: temp folder");
  const base::FilePath source = temp.GetPath().AppendASCII("source");
  const base::FilePath crx = temp.GetPath().AppendASCII("test.crx");
  base::CreateDirectory(source);
  NSString* dir = base::SysUTF8ToNSString(source.value());
  WriteRedIcon([dir stringByAppendingPathComponent:@"19.png"], 19);
  WriteRedIcon([dir stringByAppendingPathComponent:@"38.png"], 38);
  WriteRedIcon([dir stringByAppendingPathComponent:@"128.png"], 128);
  NSDictionary* manifest = @{
    @"manifest_version" : @3,
    @"name" : kInstallExtensionName,
    @"version" : @"1.0",
    @"icons" : @{@"128" : @"128.png"},
    @"permissions" : @[ @"tabs", @"clipboardRead" ],
    @"host_permissions" : @[ @"https://*.example.com/*", @"https://mail.example.org/*" ],
    @"action" : @{@"default_icon" : @{@"19" : @"19.png", @"38" : @"38.png"}}
  };
  [[NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil]
      writeToFile:[dir stringByAppendingPathComponent:@"manifest.json"]
       atomically:YES];
  extensions::ExtensionCreator creator;
  Check(creator.Run(source, crx, base::FilePath(), temp.GetPath().AppendASCII("key.pem"),
                    extensions::ExtensionCreator::kNoRunFlags),
        @"extension install: test extension packed");

  auto install = [&](std::unique_ptr<ExtensionInstallPrompt> prompt) {
    auto installer = extensions::CrxInstaller::Create(profile, std::move(prompt));
    installer->set_off_store_install_allow_reason(
        extensions::CrxInstaller::OffStoreInstallAllowedInTest);
    installer->InstallCrxFile(
        extensions::CRXFileInfo(crx, crx_file::VerifierFormat::CRX3));
  };
  auto data = [] {
    return std::make_unique<extensions::InstallPromptData>(
        extensions::InstallPromptData::UNSET_PROMPT_TYPE);
  };
  auto card = ^XNPermissionPromptView* { return c.pageModalViews.lastObject; };
  auto cards = ^(NSUInteger n) {
    return WaitFor(^{ return c.pageModalViews.count == n; }, 10);
  };

  // Asked for a tab; Esc cancels.
  const NSUInteger windows = VisibleWindowCount();
  install(std::make_unique<ExtensionInstallPrompt>(e.strip->GetActiveWebContents(), data()));
  const bool shown = cards(1);
  Check(shown && VisibleWindowCount() == windows,
        @"extension install: Xenon's card shows, no Chromium dialog");
  if (!shown) return;
  Check([card().titleLabel.stringValue
            isEqualToString:@"Add the “Xenon Install Extension” extension to Xenon?"] &&
            ImageIsRed(card().prompt.badgeImage) && card().lineLabels.count > 0,
        [NSString stringWithFormat:@"extension install: title '%@', %lu permissions",
                                   card().titleLabel.stringValue,
                                   (unsigned long)card().lineLabels.count]);
  RoutedKey(c.window, @"\r", 36);
  Check(c.pageModalViews.count == 1, @"extension install: Return right away is ignored");
  Spin(0.5);
  SnapshotAppearances(c.window, @"extension-install-card");
  RoutedKey(c.window, @"\x1b", 53);
  Check(cards(0), @"extension install: Esc closes the card");
  Spin(1);
  Check(ExtensionNamed(model, kInstallExtensionName) == nil,
        @"extension install: cancelled, nothing is installed");

  // Asked for a window only; Return adds.
  install(std::make_unique<ExtensionInstallPrompt>(
      profile, e.b->GetWindow()->GetNativeWindow(), data()));
  Check(cards(1) && VisibleWindowCount() == windows,
        @"extension install: the card shows for a window without a tab, too");
  Spin(NSEvent.doubleClickInterval + 0.15);
  RoutedKey(c.window, @"\r", 36);
  Check(cards(0), @"extension install: Return accepts");
  const bool listed = WaitFor(^{ return ExtensionNamed(model, kInstallExtensionName) != nil; }, 15);
  Check(listed, @"extension install: the new extension is listed");
  if (!listed) return;

  Check(WaitFor(^{ return ImageIsRed(ExtensionNamed(model, kInstallExtensionName).icon); }, 5),
        @"extension install: the loaded icon replaces the blank one");
  XNExtensionAction* ext = ExtensionNamed(model, kInstallExtensionName);
  Check(!ext.pinned, @"extension install: a new extension is not pinned");

  [c.toolbar showExtensionsMenu:nil];
  Spin(0.3);
  bool menu_icon = false;
  for (NSImageView* view in ViewsOfClass(PopoverView(c), NSImageView.class)) {
    menu_icon |= ImageIsRed(view.image);
  }
  Check(menu_icon, @"extension install: the puzzle menu shows the icon");
  [c.toolbar closePopover];

  [model setExtensionAction:ext pinned:YES];
  auto button = ^NSButton* {
    for (NSButton* b in c.toolbar.extensionButtons) {
      if ([b.toolTip isEqualToString:kInstallExtensionName]) return b;
    }
    return nil;
  };
  Check(WaitFor(^{ return button() != nil; }, 5) && ImageIsRed(button().image),
        @"extension install: pinned by hand, the toolbar button shows the icon");
  Snapshot(c.window, @"extension-install");
}
