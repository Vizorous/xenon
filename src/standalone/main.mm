// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Standalone harness: runs the Xenon UI as a plain AppKit app, with no
// Chromium / Helium dependency. Build with ./build.sh.
//
// Flags (for screenshots / UI tests):
//   --appearance=light|dark   force an appearance
//   --gallery                 also open the native controls gallery
//   --welcome                 the first-launch welcome first, then the window
//                             (--welcome-preview: the lab's scripted demo;
//                             --screen=<name>: on that display, quiet)
//   --password-bubble         open the "Save password?" bubble
//   --empty                   start with a single New Tab page
//   --many-spaces             add ~10 spaces (space switcher dot collapse)
//   --spaces=N                total number of spaces (default 3)
//   --uitest --out=<dir>      run the in-process UI tests off-screen, write
//                             snapshots to <dir>, exit 0 on success
//   --archive-after=<seconds> auto-archive inactive unpinned tabs after this
//                             long (overrides the setting, for testing)

#import <AppKit/AppKit.h>

#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/standalone/xn_mock_engine.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"

// Defined in xn_ui_tests.mm. Runs the in-process UI self-test and exits.
extern "C" void XNRunUITests(void);

@interface XNAppDelegate : NSObject <NSApplicationDelegate, XNBrowserCommands>
@end

@implementation XNAppDelegate {
  NSMutableArray<XNBrowserWindowController*>* _windows;
  XNWelcomeController* _welcome;
}

- (BOOL)hasArg:(NSString*)arg {
  return [NSProcessInfo.processInfo.arguments containsObject:arg];
}

- (void)applicationWillFinishLaunching:(NSNotification*)note {
  _windows = [NSMutableArray array];
  NSApp.mainMenu = XNCreateMainMenu(@"Xenon");

  XNAppearanceChoice choice = XNCurrentAppearanceChoice();
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg isEqualToString:@"--appearance=light"]) {
      choice = XNAppearanceChoiceLight;
    } else if ([arg isEqualToString:@"--appearance=dark"]) {
      choice = XNAppearanceChoiceDark;
    }
  }
  XNApplyAppearance(choice);
}

- (void)applicationDidFinishLaunching:(NSNotification*)note {
  // Mock browser profiles for Pathfinder (Chromium lists the real ones).
  XNPathfinderStore.shared.profilesProvider = ^NSArray<XNPathfinderProfile*>* {
    return @[
      [XNPathfinderProfile profileWithID:@"Default" name:@"Personal" glyph:@"P" color:NSColor.systemBlueColor loaded:YES],
      [XNPathfinderProfile profileWithID:@"Profile 2" name:@"Work" glyph:@"W" color:NSColor.systemGreenColor loaded:YES],
      [XNPathfinderProfile profileWithID:@"Profile 3" name:@"School" glyph:@"S" color:NSColor.systemOrangeColor loaded:NO],
    ];
  };
  XNMockEngine* model = [self hasArg:@"--empty"] ? [XNMockEngine emptyEngine]
                                                   : [XNMockEngine sampleEngine];
  if ([self hasArg:@"--many-spaces"]) {
    NSArray* emojis = @[ @"🚀", @"🎨", @"📚", @"🎧", @"🌱", @"🧪", @"🎮", @"☕️",
                         @"✈️", @"🔥" ];
    for (NSUInteger i = 0; i < emojis.count; ++i) {
      [model addSpaceNamed:[NSString stringWithFormat:@"Space %lu", i + 4]
                     emoji:emojis[i]];
    }
    [model selectSpaceAtIndex:0];
  }
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg hasPrefix:@"--spaces="]) {
      NSArray* emojis = @[ @"🚀", @"🎨", @"📚", @"🎧", @"🌱", @"🧪", @"🎮", @"☕️" ];
      NSInteger target = [[arg substringFromIndex:9] integerValue];
      for (NSInteger i = model.spaceList.spaces.count; i < target; ++i) {
        [model addSpaceNamed:[NSString stringWithFormat:@"Space %ld", i + 1]
                       emoji:emojis[i % emojis.count]];
      }
      [model selectSpaceAtIndex:0];
    }
  }
  if ([self hasArg:@"--uitest"]) {
    // Tests spin nested run loops. Keep the main queue free to deliver
    // animation completions and other asynchronous UI work.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{
      XNRunUITests();
    });
    return;
  }
  if ([self hasArg:@"--welcome"]) {
    // As on a fresh install: the welcome in its own window, then the browser.
    NSScreen* screen = nil;
    for (NSString* arg in NSProcessInfo.processInfo.arguments) {
      if ([arg hasPrefix:@"--screen="]) {
        for (NSScreen* s in NSScreen.screens) {
          if ([s.localizedName isEqualToString:[arg substringFromIndex:9]]) screen = s;
        }
        if (!screen) {
          NSLog(@"no screen named %@", [arg substringFromIndex:9]);
          exit(1);
        }
      }
    }
    _welcome = [[XNWelcomeController alloc] initWithScreen:screen quiet:screen != nil];
    _welcome.previewInteraction = [self hasArg:@"--welcome-preview"];
    __weak XNMockEngine* weakModel = model;
    _welcome.onAppsPicked = ^(NSArray<NSString*>* urls) {
      [weakModel prefetchFaviconsForPageURLs:urls completion:nil];
    };
    __weak XNAppDelegate* weakSelf = self;
    [_welcome showWithCompletion:^(XNWelcomeChoices* choices) {
      NSLog(@"welcome finished: %@", choices);
      XNAppDelegate* me = weakSelf;
      me->_welcome = nil;
      XNBrowserWindowController* opened = [me openWindowWithModel:model onScreen:screen];
      // The track picked on the last page (an early close picked none).
      XNTourTrack track = choices.completed ? choices.tour : XNTourTrackNone;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [XNTourController startTrack:track forHost:(id<XNTourHost>)opened];
      });
    }];
    if (!screen) [NSApp activate];
    return;
  }
  XNBrowserWindowController* controller = [self openWindowWithModel:model];
  // A tour left half done is resumed once.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [XNTourController resumeForHost:(id<XNTourHost>)controller];
  });
  if ([self hasArg:@"--gallery"]) {
    [self showControlsGallery:nil];
  }
  if ([self hasArg:@"--password-bubble"]) {
    [controller showSavePasswordBubble:nil];
  }
  [NSApp activate];
}

- (XNBrowserWindowController*)openWindowWithModel:(XNMockEngine*)model {
  return [self openWindowWithModel:model onScreen:nil];
}

// |screen|: centred there and shown without activating (quiet runs).
- (XNBrowserWindowController*)openWindowWithModel:(XNMockEngine*)model onScreen:(NSScreen*)screen {
  // No chrome://settings here: the gear and Cmd+, show the native window.
  __weak XNAppDelegate* weakSelf = self;
  model.window.onOpenSettings = ^(NSString* subpage) {
    [weakSelf showSettings:nil];
  };
  XNBrowserWindowController* controller =
      [[XNBrowserWindowController alloc] initWithModel:model];
  model.window.shell = controller;
  [_windows addObject:controller];
  [[NSNotificationCenter defaultCenter]
      addObserver:self
         selector:@selector(windowWillClose:)
             name:NSWindowWillCloseNotification
           object:controller.window];
  if (_windows.count > 1) {
    NSPoint origin = _windows[_windows.count - 2].window.frame.origin;
    [controller.window setFrameOrigin:NSMakePoint(origin.x + 30, origin.y - 30)];
  }
  if (screen) {
    NSRect f = controller.window.frame;
    [controller.window setFrameOrigin:NSMakePoint(std::round(NSMidX(screen.frame) - NSWidth(f) / 2),
                                                  std::round(NSMidY(screen.frame) - NSHeight(f) / 2))];
    [controller.window orderFrontRegardless];
    return controller;
  }
  [controller showWindow:nil];
  return controller;
}

- (void)windowWillClose:(NSNotification*)note {
  NSWindow* window = note.object;
  for (XNBrowserWindowController* c in [_windows copy]) {
    if (c.window == window) {
      [_windows removeObject:c];
    }
  }
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)app {
  return NO;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication*)app
                    hasVisibleWindows:(BOOL)visible {
  if (!visible && _windows.count == 0) {
    [self newWindow:nil];
  }
  return YES;
}

#pragma mark XNBrowserCommands (app-level)

- (void)newWindow:(id)sender {
  [self openWindowWithModel:[XNMockEngine emptyEngine]];
}

- (void)newTab:(id)sender {
  // Only reached when no browser window is key.
  [self newWindow:sender];
}

- (void)showControlsGallery:(id)sender {
  [[XNControlsGalleryWindowController sharedController] showWindow:sender];
}

- (void)showSettings:(id)sender {
  XNBrowserWindowController* browser = nil;
  for (XNBrowserWindowController* c in _windows) {
    if (c.window.isMainWindow || c.window.isKeyWindow || !browser) {
      browser = c;
    }
  }
  [[XNSettingsWindowController sharedController] showForModel:browser.model
                                                      section:XNSettingsSectionLastUsed
                                             relativeToWindow:browser.window];
}

- (void)chooseAppearance:(id)sender {
  XNApplyAppearance((XNAppearanceChoice)[sender tag]);
}

- (BOOL)validateMenuItem:(NSMenuItem*)item {
  if (item.action == @selector(chooseAppearance:)) {
    item.state = item.tag == XNCurrentAppearanceChoice()
                     ? NSControlStateValueOn
                     : NSControlStateValueOff;
  }
  return YES;
}

@end

int main(int argc, const char* argv[]) {
  @autoreleasepool {
    NSApplication* app = NSApplication.sharedApplication;
    BOOL uitest = [NSProcessInfo.processInfo.arguments containsObject:@"--uitest"];
    app.activationPolicy = uitest ? NSApplicationActivationPolicyAccessory
                                  : NSApplicationActivationPolicyRegular;
    XNAppDelegate* delegate = [[XNAppDelegate alloc] init];
    app.delegate = delegate;
    [app run];
  }
  return 0;
}
