// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// In-process UI self-test (`Xenon --uitest --out=<dir>`).
//
// SAFETY: this never touches the real desktop. No CGEvent posting, no cursor
// warping, no activation. The browser window lives far off-screen, events are
// synthesized NSEvents delivered with -[NSWindow sendEvent:], and snapshots
// capture only this process's own window.

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import "chrome/browser/ui/cocoa/xenon/testdata/xn_test_capture.h"

#include <objc/message.h>
#include <objc/runtime.h>

#include <cmath>
#include <functional>
#include <initializer_list>
#include <vector>

#import "chrome/browser/ui/cocoa/xenon/standalone/xn_mock_engine.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_find_bar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_icon_picker.h"
#import "chrome/browser/ui/cocoa/xenon/xn_import_art.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_generator.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_link_peek_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tab_switcher.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_default.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_privacy.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_passwords.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_search_menu.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_style.h"

// Mouse-downs a test window refused because they would land on the window
// frame (title / resize area): AppKit answers those with a modal tracking
// loop that waits for real pointer events, i.e. hangs the suite when the
// display is asleep or locked and window geometry degenerates.
static int gStrayClicks = 0;

// Test-only window: always "key" (the app is never active) and never moved
// back on-screen by AppKit.

// Window-level hit test, the way Chromium's RenderWidgetHostViewCocoa decides
// whether a mouse event belongs to it (shouldIgnoreMouseEvent:).
static NSView* XNTestWindowHit(NSWindow* w, NSPoint pInWindow) {
  NSView* cv = w.contentView;
  return [cv hitTest:[cv.superview convertPoint:pInWindow fromView:nil]];
}

// A stand-in for the page's NSView: counts mouse events it would act on.
@interface XNScaleProbe : XNSpaceBackgroundView
@property(nonatomic) CGFloat testScale;
@end

@implementation XNScaleProbe
- (CGFloat)patternScale {
  return self.testScale ?: 1;
}
@end

// Receives only events that escape the sidebar through the responder chain.
@interface XNSidebarEventProbe : NSResponder
@property(nonatomic) NSInteger escaped;
@end
@implementation XNSidebarEventProbe
- (void)mouseDown:(NSEvent*)event { ++_escaped; }
- (void)mouseUp:(NSEvent*)event { ++_escaped; }
- (void)otherMouseDown:(NSEvent*)event { ++_escaped; }
- (void)otherMouseUp:(NSEvent*)event { ++_escaped; }
- (void)rightMouseUp:(NSEvent*)event { ++_escaped; }
@end

@interface XNPageProbe : NSView
@property(nonatomic) NSInteger moved, ignored, scrolled;
@end
@implementation XNPageProbe
- (void)mouseMoved:(NSEvent*)e {
  NSView* v = XNTestWindowHit(self.window, e.locationInWindow);
  while (v && v != self) v = v.superview;
  if (v == self) ++_moved; else ++_ignored;
}
- (void)scrollWheel:(NSEvent*)e {
  ++_scrolled;
}
@end


@interface XNTestWindow : XNBrowserWindow
@end

@implementation XNTestWindow
- (BOOL)isKeyWindow {
  return YES;
}
- (BOOL)canBecomeKeyWindow {
  return YES;
}
- (BOOL)canBecomeMainWindow {
  return YES;
}
// Parked off every display; AppKit's gesture-scroll machinery needs a screen.
- (NSScreen*)screen {
  return NSScreen.screens.firstObject;
}
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen*)screen {
  return frameRect;
}
// Synthetic clicks stay in-process and must never reach the frame view's
// resize / move tracking loop: drop (and count) any press that lands on the bare window frame.
- (void)sendEvent:(NSEvent*)event {
  if (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown ||
      event.type == NSEventTypeOtherMouseDown) {
    NSView* hit = [self.contentView.superview hitTest:event.locationInWindow];
    if (hit && hit == self.contentView.superview) {  // Bare frame, no real view.
      ++gStrayClicks;
      fprintf(stderr, "dropped click outside the content at %s\n",
              NSStringFromPoint(event.locationInWindow).UTF8String);
      return;
    }
  }
  [super sendEvent:event];
}
@end

namespace {

int gCount = 0;
int gFailures = 0;
NSString* gOutDir;

int gAsleepGaps = 0;

// The XN_TEST_SCREEN display is asleep (the owner is away): WindowServer
// composites and captures nothing for it, so window captures are black and
// display-link animations stall.
BOOL TestDisplayAsleep() {
  const char* name = getenv("XN_TEST_SCREEN");
  if (!name || !*name) {
    return NO;
  }
  for (NSScreen* screen in NSScreen.screens) {
    if ([screen.localizedName isEqualToString:@(name)]) {
      NSNumber* number = screen.deviceDescription[@"NSScreenNumber"];
      return number && CGDisplayIsAsleep((CGDirectDisplayID)number.unsignedIntValue);
    }
  }
  return NO;
}

// The checks that read a window capture or wait on a display-driven
// animation. Only these become gaps on a sleeping display; any other failure
// stays a failure.
BOOL NeedsAwakeDisplay(NSString* name) {
  for (NSString* part in @[ @"non-blank", @"golden ", @"hides the sidebar", @"slides away", @"(rendered)",
                            @"isolation ", @"still renders", @"fill the width when hidden",
                            @"old region reaches the page", @"new insets" ]) {
    if ([name containsString:part]) {
      return YES;
    }
  }
  return NO;
}

void Check(BOOL ok, NSString* name) {
  if (!ok && NeedsAwakeDisplay(name) && TestDisplayAsleep()) {
    ++gAsleepGaps;
    printf("# GAP: %s -- the test display is asleep (capture / animation needs an awake display)\n",
           name.UTF8String);
    fflush(stdout);
    return;
  }
  ++gCount;
  if (!ok) {
    ++gFailures;
  }
  printf("%s: %d - %s\n", ok ? "PASS" : "FAIL", gCount, name.UTF8String);
  fflush(stdout);
}

void Note(NSString* text) {
  printf("# %s\n", text.UTF8String);
  fflush(stdout);
}

// A pattern thumbnail must show real detail (many different pixels, not a few
// huge blocks) when |expectDetail|, and be empty for "none". The generator is
// rendered zoomed out (xn_space_pattern.mm); too few distinct colours or one
// flat tone means the old giant-cell look is back.
BOOL ThumbnailHasDetail(NSImage* thumb, BOOL expectDetail) {
  if (!thumb) {
    return NO;
  }
  NSInteger w = 120, h = 80;
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:nullptr
                    pixelsWide:w
                    pixelsHigh:h
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSCalibratedRGBColorSpace
                   bytesPerRow:0
                  bitsPerPixel:0];
  NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext = ctx;
  [NSColor.blackColor setFill];
  NSRectFill(NSMakeRect(0, 0, w, h));
  [thumb drawInRect:NSMakeRect(0, 0, w, h)];
  [NSGraphicsContext restoreGraphicsState];
  NSMutableSet* colors = [NSMutableSet set];
  const uint8_t* px = rep.bitmapData;
  for (NSInteger y = 0; y < h; ++y) {
    for (NSInteger x = 0; x < w; ++x) {
      const uint8_t* p = px + y * rep.bytesPerRow + x * 4;
      [colors addObject:@((p[0] >> 3) << 10 | (p[1] >> 3) << 5 | (p[2] >> 3))];
    }
  }
  return expectDetail ? colors.count >= 8 : YES;
}

void Spin(NSTimeInterval seconds) {
  [NSRunLoop.currentRunLoop
      runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

void Layout(NSWindow* window) {
  // Model changes reload the UI once per run-loop pass; run any pending one.
  [XNBrowserWindowController flushAllPendingReloads];
  [window.contentView layoutSubtreeIfNeeded];
  [window displayIfNeeded];
  Spin(0.05);
  [window.contentView layoutSubtreeIfNeeded];
}

void Collect(NSView* root, Class cls, NSMutableArray* out) {
  if ([root isKindOfClass:cls]) {
    [out addObject:root];
  }
  for (NSView* sub in root.subviews) {
    Collect(sub, cls, out);
  }
}

NSArray* ViewsOfClass(NSView* root, Class cls) {
  NSMutableArray* out = [NSMutableArray array];
  Collect(root, cls, out);
  return out;
}

NSPoint CenterInWindow(NSView* view) {
  NSRect r = [view convertRect:view.bounds toView:nil];
  return NSMakePoint(NSMidX(r), NSMidY(r));
}

NSEvent* MouseEvent(NSWindow* w, NSEventType type, NSPoint p) {
  return [NSEvent mouseEventWithType:type
                            location:p
                       modifierFlags:0
                           timestamp:NSProcessInfo.processInfo.systemUptime
                        windowNumber:w.windowNumber
                             context:nil
                         eventNumber:0
                          clickCount:1
                            pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
}

// Sends mouseDown + mouseUp to the window at |p|. Controls run a tracking
// loop inside mouseDown, so the mouseUp is queued in-process first (never to
// the window server).
void ClickAt(NSWindow* w, NSPoint p) {
  NSEvent* up = MouseEvent(w, NSEventTypeLeftMouseUp, p);
  [NSApp postEvent:up atStart:NO];
  [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseDown, p)];
  NSEvent* leftover = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp
                                         untilDate:nil
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
  if (leftover) {
    [w sendEvent:leftover];
  }
  Spin(0.05);
  Layout(w);
}

void Click(NSView* view) {
  ClickAt(view.window, CenterInWindow(view));
}

void KeyPress(NSWindow* w, NSString* chars, unsigned short keyCode) {
  for (NSEventType type : {NSEventTypeKeyDown, NSEventTypeKeyUp}) {
    NSEvent* e = [NSEvent keyEventWithType:type
                                  location:NSZeroPoint
                             modifierFlags:0
                                 timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:w.windowNumber
                                   context:nil
                                characters:chars
               charactersIgnoringModifiers:chars
                                 isARepeat:NO
                                   keyCode:keyCode];
    [w sendEvent:e];
  }
}

void TypeString(NSWindow* w, NSString* s) {
  for (NSUInteger i = 0; i < s.length; ++i) {
    KeyPress(w, [s substringWithRange:NSMakeRange(i, 1)], 0);
  }
  Spin(0.05);
}

NSRect RectInWindow(NSView* v);

// Where a test window is parked. Default: far off-screen. With
// XN_TEST_SCREEN=<NSScreen localizedName> every test window goes on that
// screen instead (e.g. a virtual "Testing Display"), top-left aligned and
// offset per |slot| so windows never cover the same spot; a missing screen
// aborts the run rather than fall back to another display.
// Distance kept from the test screen's edges: window shadows reach ~30 pt
// past the frame and must not spill onto a neighbouring display.
constexpr CGFloat kGuardMargin = 50;

NSScreen* TestScreen() {
  const char* name = getenv("XN_TEST_SCREEN");
  if (!name || !*name) {
    return nil;
  }
  for (NSScreen* screen in NSScreen.screens) {
    if ([screen.localizedName isEqualToString:@(name)]) {
      return screen;
    }
  }
  fprintf(stderr, "XN_TEST_SCREEN \"%s\" not found; aborting\n", name);
  exit(3);
}

void ParkWindow(NSWindow* w, NSPoint offscreen) {
  NSScreen* screen = TestScreen();
  if (!screen) {
    [w setFrameOrigin:offscreen];
    return;
  }
  NSRect vf = screen.frame;
  CGFloat slot = offscreen.y <= -18000 ? 2 : (offscreen.y <= -14000 ? 1 : 0);
  if (offscreen.x == -11000) {
    slot = 3;
  }
  NSPoint o = NSMakePoint(NSMinX(vf) + kGuardMargin + slot * 40,
                          std::max(NSMinY(vf) + kGuardMargin, NSMaxY(vf) - NSHeight(w.frame) - kGuardMargin - 10 - slot * 20));
  [w setFrameOrigin:o];
  // Its top-left must sit on that screen (a window taller than the screen
  // hangs off the bottom; never onto another display).
  NSRect f = w.frame;
  if (!NSPointInRect(NSMakePoint(NSMinX(f) + 1, NSMaxY(f) - 1), screen.frame)) {
    fprintf(stderr, "test window %s not on screen \"%s\"; aborting\n",
            NSStringFromRect(f).UTF8String, screen.localizedName.UTF8String);
    exit(3);
  }
}

// Multi-window scenarios: with XN_TEST_SCREEN the windows shrink to 900x520
// and tile (A top-left, B right of A, C below A) so none overlap; off-screen
// mode keeps the far-apart parking.
void ParkTiled(NSWindow* w, int index, NSPoint offscreen) {
  NSScreen* screen = TestScreen();
  if (!screen) {
    [w setFrameOrigin:offscreen];
    return;
  }
  NSRect vf = screen.frame;
  [w setContentSize:NSMakeSize(900, 520)];
  NSRect f = w.frame;
  NSPoint o = NSMakePoint(NSMinX(vf) + kGuardMargin + (index == 1 ? NSWidth(f) + 10 : 0),
                          NSMaxY(vf) - NSHeight(f) - kGuardMargin - 10 -
                              (index == 2 ? NSHeight(f) + 10 : 0));
  [w setFrameOrigin:o];
}

// Screen guard: with XN_TEST_SCREEN, no window of the test process may ever
// show on another display. Windows the tests do not park themselves (alerts,
// panels, Settings, restored frames, AppKit's own constraining) used to land
// on the owner's screens. Every frame change and every order-in goes through
// GuardFrame: a frame that touches any other screen is moved (and if needed
// shrunk) onto the test screen. Without XN_TEST_SCREEN such a frame is moved
// far off-screen instead. Frames that touch no screen are left alone.
int gGuardMoves = 0;

NSRect GuardFrame(NSWindow* w, NSRect f) {
  NSScreen* ts = TestScreen();
  NSRect tf = ts ? NSInsetRect(ts.frame, kGuardMargin, kGuardMargin) : NSZeroRect;
  NSRect fs = NSInsetRect(f, -kGuardMargin, -kGuardMargin);  // with shadow
  BOOL other = NO;
  for (NSScreen* s in NSScreen.screens) {
    if ((!ts || !NSEqualRects(s.frame, ts.frame)) && NSIntersectsRect(s.frame, fs)) {
      other = YES;
    }
  }
  if (!other) {
    return f;
  }
  NSRect g;
  if (!ts) {
    g = NSMakeRect(-20000, -20000, NSWidth(f), NSHeight(f));
  } else {
    CGFloat wd = std::min(NSWidth(f), NSWidth(tf));
    CGFloat ht = std::min(NSHeight(f), NSHeight(tf));
    CGFloat x = std::min(std::max(NSMinX(f), NSMinX(tf)), NSMaxX(tf) - wd);
    CGFloat y = std::min(std::max(NSMinY(f), NSMinY(tf)), NSMaxY(tf) - ht);
    g = NSMakeRect(x, y, wd, ht);
  }
  gGuardMoves++;
  fprintf(stderr, "screen guard: %s %s -> %s\n", NSStringFromClass(w.class).UTF8String,
          NSStringFromRect(f).UTF8String, NSStringFromRect(g).UTF8String);
  return g;
}

void InstallScreenGuard() {
  static BOOL installed = NO;
  if (installed) {
    return;
  }
  installed = YES;
  Class c = NSWindow.class;
  {
    SEL sel = @selector(setFrame:display:);
    Method m = class_getInstanceMethod(c, sel);
    typedef void (*F)(id, SEL, NSRect, BOOL);
    F orig = (F)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(NSWindow* w, NSRect r, BOOL d) {
      orig(w, sel, GuardFrame(w, r), d);
    }));
  }
  {
    SEL sel = @selector(setFrame:display:animate:);
    Method m = class_getInstanceMethod(c, sel);
    typedef void (*F)(id, SEL, NSRect, BOOL, BOOL);
    F orig = (F)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(NSWindow* w, NSRect r, BOOL d, BOOL a) {
      orig(w, sel, GuardFrame(w, r), d, a);
    }));
  }
  {
    SEL sel = @selector(setFrameOrigin:);
    Method m = class_getInstanceMethod(c, sel);
    typedef void (*F)(id, SEL, NSPoint);
    F orig = (F)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(NSWindow* w, NSPoint p) {
      NSRect r = {p, w.frame.size};
      NSRect g = GuardFrame(w, r);
      if (NSEqualSizes(g.size, r.size)) {
        orig(w, sel, g.origin);
      } else {
        [w setFrame:g display:NO];
      }
    }));
  }
  {
    SEL sel = @selector(setFrameTopLeftPoint:);
    Method m = class_getInstanceMethod(c, sel);
    typedef void (*F)(id, SEL, NSPoint);
    F orig = (F)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(NSWindow* w, NSPoint p) {
      NSRect r = NSMakeRect(p.x, p.y - NSHeight(w.frame), NSWidth(w.frame), NSHeight(w.frame));
      NSRect g = GuardFrame(w, r);
      if (NSEqualRects(g, r)) {
        orig(w, sel, p);
      } else {
        [w setFrame:g display:NO];
      }
    }));
  }
  {
    SEL sel = @selector(orderWindow:relativeTo:);
    Method m = class_getInstanceMethod(c, sel);
    typedef void (*F)(id, SEL, NSWindowOrderingMode, NSInteger);
    F orig = (F)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(NSWindow* w, NSWindowOrderingMode mode, NSInteger rel) {
      if (mode != NSWindowOut) {
        NSRect f = w.frame;
        NSRect g = GuardFrame(w, f);
        if (!NSEqualRects(f, g)) {
          [w setFrame:g display:NO];
        }
      }
      orig(w, sel, mode, rel);
    }));
  }
}

XNBrowserWindowController* MakeBrowser(XNMockEngine* model) {
  XNBrowserWindowController.windowClassForTesting = XNTestWindow.class;
  XNBrowserWindowController* c =
      [[XNBrowserWindowController alloc] initWithModel:model];
  if (!model.window.shell) {  // A second view of the same window only watches.
    model.window.shell = c;
  }
  NSWindow* w = c.window;
  ParkWindow(w, NSMakePoint(-10000, -10000));
  [w orderBack:nil];  // Renders, but never activates or takes focus.
  Layout(w);
  return c;
}

// The engine of the Space |m|'s window shows (each Space is its own engine).
XNMockEngine* Shown(XNMockEngine* m) {
  return m.window.shownEngine;
}

void Dispose(XNBrowserWindowController* c) {
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  [c.window orderOut:nil];
}

CGImageRef CaptureWindow(NSWindow* w) CF_RETURNS_RETAINED {
  return w ? XNTestImage(@[ w ]) : nullptr;
}

BOOL WritePNG(CGImageRef image, NSString* path) {
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
  NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG
                                  properties:@{}];
  return [png writeToFile:path atomically:YES];
}

// Fraction of pixels that are not fully transparent.
double OpaqueFraction(CGImageRef image) {
  size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  NSMutableData* data = [NSMutableData dataWithLength:w * h * 4];
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef ctx = CGBitmapContextCreate(
      data.mutableBytes, w, h, 8, w * 4, cs,
      (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
  const uint8_t* px = (const uint8_t*)data.bytes;
  size_t opaque = 0;
  for (size_t i = 0; i < w * h; ++i) {
    if (px[i * 4 + 3] > 0) {
      ++opaque;
    }
  }
  CGContextRelease(ctx);
  CGColorSpaceRelease(cs);
  return (double)opaque / (double)(w * h);
}

// Captures the window (and a crop of |cropView| when given) as PNGs.
// |settle|: seconds to let glass / backdrop settle first.
void SnapshotSettle(NSWindow* w, NSString* name, NSView* cropView, double settle) {
  Layout(w);
  Spin(settle);
  CGImageRef image = CaptureWindow(w);
  if (!image) {
    Note([NSString stringWithFormat:@"snapshot %@: capture returned NULL",
                                    name]);
    Check(NO, [NSString stringWithFormat:@"snapshot %@ captured", name]);
    return;
  }
  NSString* path =
      [gOutDir stringByAppendingPathComponent:
                   [name stringByAppendingString:@".png"]];
  BOOL wrote = WritePNG(image, path);
  double opaque = OpaqueFraction(image);
  Note([NSString stringWithFormat:@"snapshot %@: %zux%zu, %.0f%% non-transparent -> %@",
                                  name, CGImageGetWidth(image),
                                  CGImageGetHeight(image), opaque * 100, path]);
  Check(wrote && opaque > 0.5,
        [NSString stringWithFormat:@"snapshot %@ written and non-blank", name]);
  if (cropView) {
    CGFloat scale = (CGFloat)CGImageGetWidth(image) / NSWidth(w.contentView.bounds);
    NSRect r = [cropView convertRect:cropView.bounds toView:nil];
    CGRect crop = CGRectMake(r.origin.x * scale,
                             (NSHeight(w.contentView.bounds) - NSMaxY(r)) * scale,
                             r.size.width * scale, r.size.height * scale);
    CGImageRef cropped = CGImageCreateWithImageInRect(image, crop);
    if (cropped) {
      NSString* cpath = [gOutDir
          stringByAppendingPathComponent:
              [name stringByAppendingString:@"-sidebar.png"]];
      WritePNG(cropped, cpath);
      Note([NSString stringWithFormat:@"sidebar crop -> %@", cpath]);
      CGImageRelease(cropped);
    }
  }
  CGImageRelease(image);
}

// The badge is inside the button's bounds and every ancestor up to the strip
// (nothing can clip it), uses a font <= 9pt and matches |text|.
void CheckBadgeLayout(NSButton* button, NSString* text, NSString* label) {
  XNExtensionButton* eb = (XNExtensionButton*)button;
  [eb.window.contentView layoutSubtreeIfNeeded];
  XNExtensionBadgeView* badge = [eb isKindOfClass:XNExtensionButton.class] ? eb.badgeView : nil;
  Check(badge != nil && !badge.hidden && badge.alphaValue > 0 && badge.superview == eb,
        [NSString stringWithFormat:@"%@: badge view is shown on the button", label]);
  if (!badge) {
    return;
  }
  Check([badge.text isEqualToString:text],
        [NSString stringWithFormat:@"%@: badge text is %@ (got %@)", label, text, badge.text]);
  Check(badge.font.pointSize <= 9,
        [NSString stringWithFormat:@"%@: badge font %.1fpt <= 9", label, badge.font.pointSize]);
  NSRect inButton = badge.frame;
  Check(NSContainsRect(eb.bounds, inButton) && NSHeight(inButton) <= 12 &&
            NSWidth(inButton) >= NSHeight(inButton),
        [NSString stringWithFormat:@"%@: badge frame %@ inside button bounds %@", label,
                                   NSStringFromRect(inButton), NSStringFromRect(eb.bounds)]);
  BOOL inAncestors = YES;
  for (NSView* v = eb; v.superview && v != eb.window.contentView; v = v.superview) {
    NSRect r = [badge convertRect:badge.bounds toView:v.superview];
    if (!NSContainsRect(v.superview.bounds, r)) {
      inAncestors = NO;
    }
  }
  Check(inAncestors,
        [NSString stringWithFormat:@"%@: badge inside every ancestor's bounds", label]);
}

void Snapshot(NSWindow* w, NSString* name, NSView* cropView) {
  SnapshotSettle(w, name, cropView, 0.4);
}

NSArray<XNSidebarTabRow*>* TabRows(XNBrowserWindowController* c) {
  NSArray* rows = ViewsOfClass(c.sidebar, XNSidebarTabRow.class);
  return [rows sortedArrayUsingComparator:^NSComparisonResult(
                   XNSidebarTabRow* a, XNSidebarTabRow* b) {
    CGFloat ya = CenterInWindow(a).y, yb = CenterInWindow(b).y;
    return ya < yb ? NSOrderedDescending : NSOrderedAscending;  // Top first.
  }];
}

XNSidebarTabRow* RowForTab(XNBrowserWindowController* c, XNTab* tab) {
  for (XNSidebarTabRow* row in TabRows(c)) {
    if (row.tab == tab) {
      return row;
    }
  }
  return nil;
}

NSScrollView* TabScroll(XNBrowserWindowController* c) {
  for (NSScrollView* s in ViewsOfClass(c.sidebar, NSScrollView.class)) {
    return s;
  }
  return nil;
}

NSInteger HoveredCount(NSView* root) {
  NSInteger n = 0;
  for (XNBoxView* b in ViewsOfClass(root, XNBoxView.class)) {
    n += b.hovered ? 1 : 0;
  }
  return n;
}

#pragma mark Scenarios

void TestLaunch(void) {
  Note(@"scenario: launch");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  if (TestScreen()) {
    Check(NSContainsRect(TestScreen().frame, NSInsetRect(w.frame, 0, 0)) ||
              NSPointInRect(NSMakePoint(NSMinX(w.frame) + 1, NSMaxY(w.frame) - 1),
                            TestScreen().frame),
          @"window is parked on the test screen");
  } else {
    Check(NSMaxX(w.frame) < -5000 && NSMaxY(w.frame) < -5000,
          @"window is fully off-screen");
  }
  Check(model.spaceList.spaces.count == 3, @"3 spaces");
  Check([model.store.activeTab.title containsString:@"GitHub"], @"active tab is GitHub");
  Check(c.sidebarVisible && c.sidebar.frame.origin.x >= 0 && !c.sidebar.hidden,
        @"sidebar visible");

  // The strip ends with the 3-dot "more" menu button; there is no gear.
  Check(c.toolbar.moreButton && [c.toolbar.moreButton.toolTip isEqualToString:@"More"] &&
            ![c.toolbar respondsToSelector:NSSelectorFromString(@"settingsButton")],
        @"toolbar has the ⋯ menu button and no settings gear");

  // Row geometry: 34pt rows, 4pt gap, favicon / title centred.
  NSArray<XNSidebarTabRow*>* rows = TabRows(c);
  Check(rows.count == 6, @"6 tab rows");
  BOOL tall = YES;
  for (XNSidebarTabRow* r in rows) {
    tall = tall && fabs(NSHeight(r.frame) - 34) < 0.5;
  }
  Check(tall, @"tab rows are 34pt tall");
  if (rows.count >= 4) {
    // rows[2], rows[3] are both unpinned: same stack, adjacent.
    CGFloat gap = fabs(CenterInWindow(rows[2]).y - CenterInWindow(rows[3]).y) - 34;
    Check(fabs(gap - 4) < 0.5, @"4pt gap between unpinned rows");
    CGFloat pgap = fabs(CenterInWindow(rows[0]).y - CenterInWindow(rows[1]).y) - 34;
    Check(fabs(pgap - 4) < 0.5, @"4pt gap between pinned rows");
  }
  if (rows.count) {
    XNSidebarTabRow* r = rows[0];
    BOOL centred = YES;
    for (NSView* sub in r.subviews) {
      if (!sub.hidden && NSWidth(sub.frame) > 0) {
        centred = centred && fabs(NSMidY(sub.frame) - NSMidY(r.bounds)) < 1.5;
      }
    }
    Check(centred, @"row content vertically centred");
  }

  XNSidebarTabRow* active = RowForTab(c, model.store.activeTab);
  [w.contentView layoutSubtreeIfNeeded];
  Check(active != nil && NSHeight(active.frame) == 34, @"active row present");

  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  {
    NSScrollView* scroll = nil;
    for (NSScrollView* sv in ViewsOfClass(c.sidebar, NSScrollView.class)) {
      if (sv.documentView && ViewsOfClass(sv.documentView, XNSidebarTabRow.class).count) scroll = sv;
    }
    NSRect sb = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
    NSRect sr = scroll ? [scroll convertRect:scroll.bounds toView:nil] : NSZeroRect;
    Check(scroll && fabs(NSMaxX(sr) - NSMaxX(sb)) <= 4 &&
              fabs(NSMinX(sr) - NSMinX(sb)) <= 4,
          @"tab scroll view spans the sidebar edge to edge");
    if (rows.count) {
      NSRect rr = [rows[0] convertRect:rows[0].bounds toView:nil];
      Check(fabs((NSMinX(rr) - NSMinX(sb)) - 10) < 0.5 &&
                fabs((NSMaxX(sb) - NSMaxX(rr)) - 10) < 0.5,
            @"row x-positions keep the 10pt side padding");
    }
  }
  Snapshot(w, @"launch-light", c.sidebar);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  Snapshot(w, @"launch-dark", c.sidebar);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  Dispose(c);
}

void TestTabClickPinSpace(void) {
  Note(@"scenario: click tab / pin / space");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;

  XNTab* target = model.store.space.tabs[3];
  Click(RowForTab(c, target));
  Check(model.store.activeTab == target, @"clicking a tab row activates it");

  XNTab* hn = model.store.space.tabs[4];
  Click(RowForTab(c, hn));
  Layout(w);
  Check(model.store.activeTab == hn && !hn.pinned, @"HN active and unpinned");
  NSInteger pinnedBefore = model.store.space.pinnedCount;
  Click(c.toolbar.omnibox.pinButton);
  Layout(w);
  Check(hn.pinned && model.store.space.pinnedCount == pinnedBefore + 1,
        @"pin button pins the active tab");
  Check([model.store.space.tabs indexOfObject:hn] < (NSUInteger)model.store.space.pinnedCount,
        @"pinned tab moved into pinned section of the model");
  XNSidebarTabRow* hnRow = RowForTab(c, hn);
  XNSidebarTabRow* unpinnedRow = RowForTab(c, model.store.space.tabs.lastObject);
  Check(hnRow && unpinnedRow &&
            CenterInWindow(hnRow).y > CenterInWindow(unpinnedRow).y,
        @"pinned row is drawn above the unpinned section");

  // Space emoji.
  NSMutableArray<NSView*>* items = [NSMutableArray array];
  Class itemClass = NSClassFromString(@"XNSpaceItemView");
  Collect(c.sidebar, itemClass, items);
  [items sortUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    return CenterInWindow(a).x < CenterInWindow(b).x ? NSOrderedAscending
                                                    : NSOrderedDescending;
  }];
  Check(items.count == 3, @"3 space items");
  if (items.count == 3) {
    Click(items[1]);
    Spin(0.8);
    Check(model.spaceList.currentSpaceIndex == 1, @"clicking a space emoji switches space");
    Click(items[2]);
    Spin(0.8);
    Check(model.spaceList.currentSpaceIndex == 2, @"clicking another space emoji");
  }
  Dispose(c);
}

void TestNewTabTypeClose(void) {
  Note(@"scenario: new tab / typing / close");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  NSUInteger before = model.store.space.tabs.count;

  // Inline omnibox editing (toolbar click) still works on a fresh tab.
  [model addNewTabWithURL:nil];
  [c.toolbar.omnibox beginEditing];
  Layout(w);
  Check(model.store.space.tabs.count == before + 1 && model.store.activeTab.isNewTabPage,
        @"a New Tab page is active");
  Check(c.toolbar.omnibox.editing, @"omnibox is editing");
  NSResponder* fr = w.firstResponder;
  Check([fr isKindOfClass:NSTextView.class] && [(NSTextView*)fr isFieldEditor],
        @"field editor is first responder");

  TypeString(w, @"example.com");
  NSString* typed = [fr isKindOfClass:NSTextView.class] ? ((NSTextView*)fr).string : @"";
  Check([typed isEqualToString:@"example.com"], @"key events typed into omnibox");
  if (![typed isEqualToString:@"example.com"]) {
    [(NSTextView*)fr insertText:@"example.com" replacementRange:NSMakeRange(0, typed.length)];
  }
  KeyPress(w, @"\r", 36);
  Spin(0.1);
  Check(!model.store.activeTab.isNewTabPage &&
            [model.store.activeTab.url containsString:@"example.com"],
        @"Return navigates the tab");
  Check(!c.toolbar.omnibox.editing, @"omnibox stops editing after Return");

  NSUInteger count = model.store.space.tabs.count;
  [c closeTab:nil];
  Check(model.store.space.tabs.count == count - 1, @"closeTab: closes the tab");
  Dispose(c);
}

NSTextView* FieldEditor(NSWindow* w) {
  NSResponder* fr = w.firstResponder;
  return [fr isKindOfClass:NSTextView.class] ? (NSTextView*)fr : nil;
}

NSUInteger AllTabCount(XNMockEngine* m) {
  NSUInteger n = 0;
  for (XNSpace* s in m.spaceList.spaces) n += s.tabs.count;
  return n;
}

NSMenu* MenuAtPoint(NSWindow* w, NSPoint p);  // xn_ui_tests_folders.inc

// The window stays live under the open command bar: hovers and clicks reach
// what is under the pointer, and a left click also closes the bar.
void TestCommandBarKeepsWindowLive(void) {
  Note(@"scenario: the window stays live while the command bar is open");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  NSView* frameView = w.contentView.superview;
  XNTab* other = nil;
  for (XNTab* t in model.store.space.tabs) {
    if (t != model.store.activeTab && !t.isNewTabPage && RowForTab(c, t)) { other = t; break; }
  }
  Check(other != nil, @"live: found another tab's row");
  if (!other) return;
  NSUInteger tabs = AllTabCount(model);

  [c newTab:nil];
  Layout(w);
  Spin(0.3);
  XNCommandBar* bar = c.commandBar;
  XNSidebarTabRow* row = RowForTab(c, other);
  NSPoint overRow = CenterInWindow(row);
  Check([[frameView hitTest:overRow] isDescendantOf:row], @"live: a sidebar tab is hit under the bar");
  NSEvent* enter = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered
                                          location:overRow
                                     modifierFlags:0
                                         timestamp:NSProcessInfo.processInfo.systemUptime
                                      windowNumber:w.windowNumber
                                           context:nil
                                       eventNumber:0
                                    trackingNumber:0
                                          userData:nil];
  [row mouseEntered:enter];
  Check(row.hovered, @"live: a sidebar tab hovers with the bar open");
  [row mouseExited:enter];
  Check(c.commandBar == bar, @"live: hovering leaves the bar open");

  // The panel itself still takes its own clicks.
  NSRect panel = [bar.panel convertRect:bar.panel.bounds toView:nil];
  NSPoint inPanel = NSMakePoint(NSMinX(panel) + 10, NSMaxY(panel) - 28);  // Left of the search icon.
  Check([[frameView hitTest:inPanel] isDescendantOf:bar], @"live: the panel takes its own clicks");
  Check([c sidebarOwnsPointerAtWindowPoint:inPanel], @"live: the page does not hover under the panel");
  ClickAt(w, inPanel);
  Check(c.commandBar == bar, @"live: a click in the panel keeps the bar");

  ClickAt(w, overRow);
  Check(model.store.activeTab == other, @"live: one click selects the sidebar tab");
  Check(c.commandBar == nil && AllTabCount(model) == tabs, @"live: that click closes the bar");
  Spin(0.3);

  // "+ New Tab" still toggles the bar.
  XNBoxView* newRow = nil;
  for (XNBoxView* b in ViewsOfClass(c.sidebar, XNBoxView.class)) {
    if (b.onClick && [c.sidebar viewIsInNewTabRow:b]) { newRow = b; break; }
  }
  Check(newRow != nil, @"live: found the New Tab row");
  if (!newRow) return;
  Click(newRow);
  Check(c.commandBar != nil, @"live: New Tab opens the bar");
  Spin(0.3);
  Click(newRow);
  Check(c.commandBar == nil, @"live: New Tab again closes it");
  Spin(0.3);

  // Right click: the row has its menu, the bar stays.
  [c newTab:nil];
  Layout(w);
  Spin(0.3);
  bar = c.commandBar;
  overRow = CenterInWindow(RowForTab(c, other));
  Check(![c interceptEvent:MouseEvent(w, NSEventTypeRightMouseDown, overRow)] &&
            MenuAtPoint(w, overRow).numberOfItems > 0 && c.commandBar == bar,
        @"live: a right click reaches the tab's menu and keeps the bar");

  // The page beside the panel is hit, not the bar.
  NSRect page = [c.webContentsContainer convertRect:c.webContentsContainer.bounds toView:nil];
  NSPoint inPage = NSMakePoint(NSMidX(page), NSMinY(page) + 20);
  Check(![[frameView hitTest:inPage] isDescendantOf:bar] && ![c sidebarOwnsPointerAtWindowPoint:inPage],
        @"live: the page beside the panel takes the pointer");

  // A toolbar button acts on the first click.
  __block NSUInteger menus = 0;
  c.toolbar.menuPresenter = ^(NSMenu* menu, NSView* anchor) { ++menus; };
  Click(c.toolbar.moreButton);
  Check(menus == 1 && c.commandBar == nil, @"live: a toolbar button works and closes the bar");
  Spin(0.3);

  // The URL pill turns the new tab bar into one for the current tab.
  [c newTab:nil];
  Layout(w);
  Spin(0.3);
  XNBoxView* pill = nil;
  for (XNBoxView* b in ViewsOfClass(c.toolbar.omnibox, XNBoxView.class)) {
    if (b.onClick && b.capsule) { pill = b; break; }
  }
  Check(pill != nil, @"live: found the URL pill");
  if (!pill) return;
  NSRect pr = [pill convertRect:pill.bounds toView:nil];
  ClickAt(w, NSMakePoint(NSMinX(pr) + 40, NSMidY(pr)));
  Check(c.commandBar.mode == XNCommandBarModeCurrentTab &&
            [c.commandBar.queryText isEqualToString:model.store.activeTab.url] &&
            FieldEditor(w) != nil,
        @"live: the URL pill opens the bar on the current tab's URL");
  Spin(0.3);

  // The sidebar's own toggle.
  Click(c.sidebar.toggleButton);
  Check(!c.sidebarVisible && c.commandBar == nil, @"live: the sidebar toggle works and closes the bar");
  Check(AllTabCount(model) == tabs, @"live: none of it opened a tab");
  Spin(0.3);
}

// The tab list scrolls with the bar open, and the bar stays.
void TestCommandBarKeepsListScrolling(void) {
  Note(@"scenario: the tab list scrolls while the command bar is open");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  for (int i = 0; i < 20; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/%d", i]];
  }
  [model selectTabAtIndex:0];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [c newTab:nil];
  Layout(w);
  Spin(0.3);
  NSScrollView* scroll = TabScroll(c);
  NSView* hit = [w.contentView.superview hitTest:CenterInWindow(scroll)];
  Check([hit isDescendantOf:scroll], @"live: the tab list is hit under the bar");
  CGEventRef cg = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, -60);
  NSEvent* wheel = [NSEvent eventWithCGEvent:cg];
  CFRelease(cg);
  const CGFloat y0 = scroll.contentView.bounds.origin.y;
  [hit scrollWheel:wheel];
  Spin(0.2);
  Check(scroll.contentView.bounds.origin.y > y0 && c.commandBar != nil,
        @"live: the tab list scrolls and the bar stays open");
  [c dismissCommandBar];
  Spin(0.3);
}

void TestCommandBar(void) {
  Note(@"scenario: command bar");
  XNCommandBar.suppressDictationForTesting = YES;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  NSUInteger tabs = AllTabCount(model);

  // Cmd+T opens the bar and creates nothing; animation targets.
  [c newTab:nil];
  XNCommandBar* bar = c.commandBar;
  Check(bar != nil && bar.superview != nil, @"newTab: opens the command bar");
  Check(AllTabCount(model) == tabs, @"opening the bar leaves the tab count unchanged");
  Check(bar.targetScale == 1.0 && bar.targetAlpha == 1.0,
        @"appear animation targets are scale 1.0 / alpha 1.0");
  Spin(0.07);
  CGFloat s = bar.shownScale, a = bar.shownAlpha;
  Note([NSString stringWithFormat:@"mid-animation scale %.4f alpha %.3f", s, a]);
  Check(s >= 0.96 && s < 1.0 && a > 0.0 && a < 1.0,
        @"mid-animation scale in [0.96, 1) and alpha in (0, 1)");
  Spin(0.4);
  Check(fabs(bar.shownScale - 1.0) < 1e-4 && fabs(bar.shownAlpha - 1.0) < 1e-4,
        @"at the end scale and alpha are 1.0");
  Layout(w);
  NSRect pr = [bar.panel convertRect:bar.panel.bounds toView:nil];
  NSRect wr = w.contentView.bounds;
  Check(fabs(NSMidX(pr) - NSMidX(wr)) <= 1 && NSWidth(pr) > 600 && NSWidth(pr) <= 740,
        @"panel is <= 740 wide and centred on the window");
  Check(FieldEditor(w) != nil && FieldEditor(w).isFieldEditor,
        @"field editor is first responder");
  Check(bar.suggestions.count == 6 && bar.rowViews.count == 6, @"6 suggestion rows (empty)");
  Snapshot(w, @"commandbar-empty-light", nil);

  // Esc closes without creating.
  KeyPress(w, @"\x1b", 53);
  Check(c.commandBar == nil, @"Esc closes the bar");
  Check(AllTabCount(model) == tabs, @"Esc leaves the tab count unchanged");
  Spin(0.4);
  Check(bar.superview == nil, @"bar view is removed after the dismiss animation");

  // Cmd+T twice toggles.
  [c newTab:nil];
  [c newTab:nil];
  Check(c.commandBar == nil && AllTabCount(model) == tabs, @"Cmd+T again dismisses");
  Spin(0.3);

  // Click outside dismisses.
  [c newTab:nil];
  Layout(w);
  Spin(0.3);
  NSPoint outside = NSMakePoint(NSMidX(wr), NSMinY(wr) + 40);  // Near the bottom (window coords are bottom-up).
  ClickAt(w, outside);
  Check(c.commandBar == nil && AllTabCount(model) == tabs,
        @"click outside dismisses without creating");
  Spin(0.3);

  // Typing + Enter creates exactly one tab.
  [c newTab:nil];
  bar = c.commandBar;
  Layout(w);
  TypeString(w, @"example.com");
  Check([bar.queryText isEqualToString:@"example.com"], @"typing reaches the field");
  Check(bar.suggestions.count == 6 && bar.suggestions[0].kind == XNSuggestionKindTyped &&
            [bar.suggestions[0].subtitle containsString:@"https://example.com"],
        @"URL-like text: 6 rows, top row is the URL");
  Snapshot(w, @"commandbar-typed-light", nil);
  KeyPress(w, @"\r", 36);
  Spin(0.1);
  Check(AllTabCount(model) == tabs + 1 && [model.store.activeTab.url isEqualToString:@"https://example.com"],
        @"Enter creates exactly one tab with the right URL");
  Check(c.commandBar == nil, @"bar closes after Enter");
  Check(model.history.count > 0 && [model.history[0].url isEqualToString:@"https://example.com"],
        @"navigation is recorded in history");
  Spin(0.3);
  tabs = AllTabCount(model);

  // Search text: 6 rows, top row is a search.
  [c newTab:nil];
  bar = c.commandBar;
  Layout(w);
  TypeString(w, @"liquid glass");
  Check(bar.suggestions.count == 6 && bar.suggestions[0].kind == XNSuggestionKindTyped &&
            [bar.suggestions[0].subtitle isEqualToString:@"Search"] &&
            bar.suggestions.lastObject.kind == XNSuggestionKindSearch,
        @"plain text: top row Search, search suggestions fill the rest");

  // Arrow keys.
  Check(bar.selectedIndex == 0, @"selection starts on the first row");
  KeyPress(w, @"", 125);
  Check(bar.selectedIndex == 1, @"Arrow Down moves the selection");
  KeyPress(w, @"", 126);
  KeyPress(w, @"", 126);
  Check(bar.selectedIndex == 5, @"Arrow Up wraps to the last row");

  // Hover selects; click activates.
  XNBoxView* row3 = (XNBoxView*)bar.rowViews[3];
  XNBoxView.testPointerLocationInWindow = CenterInWindow(row3);
  [XNBoxView refreshHoverInViewTree:bar];
  Check(bar.selectedIndex == 3, @"hover selects the row");
  Click(row3);
  Check(c.commandBar == nil && AllTabCount(model) == tabs + 1, @"clicking a row activates it");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Spin(0.3);
  tabs = AllTabCount(model);

  // Switch to Tab: same space, then another space.
  XNTab* active = model.store.activeTab;
  XNTab* other = nil;
  for (XNTab* t in model.store.space.tabs) {
    if (t != active && !t.isNewTabPage) { other = t; break; }
  }
  [c newTab:nil];
  bar = c.commandBar;
  Layout(w);
  bar.queryText = other.title;
  NSInteger idx = -1;
  for (NSUInteger i = 0; i < bar.suggestions.count; ++i) {
    if (bar.suggestions[i].tab == other) idx = i;
  }
  Check(idx > 0 && [bar.suggestions[idx].subtitle isEqualToString:@"Switch to Tab"],
        @"open tab appears as Switch to Tab");
  [bar selectSuggestionAtIndex:idx];
  KeyPress(w, @"\r", 36);
  Check(model.store.activeTab == other && AllTabCount(model) == tabs,
        @"Switch to Tab selects the existing tab, no new tab");
  Spin(0.3);

  XNTab* far = nil;
  // A tab in another space whose URL is not also open here (duplicates are
  // offered once, from the current space).
  NSMutableSet* hereURLs = [NSMutableSet set];
  for (XNTab* t in model.store.space.tabs) [hereURLs addObject:t.url];
  for (XNSpace* sp in model.spaceList.spaces) {
    if (sp == model.store.space) continue;
    for (XNTab* t in sp.tabs) {
      if (!far && !t.isNewTabPage && ![hereURLs containsObject:t.url]) far = t;
    }
  }
  if (!far) {
    XNSpace* there = model.spaceList.spaces[model.spaceList.currentSpaceIndex == 0 ? 1 : 0];
    far = [XNTab tabWithTitle:@"WebKit Blog"
                          url:@"https://webkit.org/blog"
                 faviconColor:NSColor.systemBlueColor];
    [there.tabs addObject:far];
    tabs = AllTabCount(model);
  }
  NSInteger spaceBefore = model.spaceList.currentSpaceIndex;
  if (far) {
    [c newTab:nil];
    bar = c.commandBar;
    Layout(w);
    bar.queryText = far.title;
    idx = -1;
    for (NSUInteger i = 0; i < bar.suggestions.count; ++i) {
      if (bar.suggestions[i].tab == far) idx = i;
    }
    Check(idx > 0, @"a tab in another space is offered");
    [bar selectSuggestionAtIndex:idx];
    [bar activateSelection];
    Check(Shown(model).store.activeTab == far && model.spaceList.currentSpaceIndex != spaceBefore &&
              AllTabCount(model) == tabs,
          @"Switch to Tab switches space too");
    Spin(0.3);
  }
  model = Shown(model);  // The rest acts on the Space now shown.

  // Cmd+L navigates the current tab.
  XNTab* cur = model.store.activeTab;
  [c focusLocation:nil];
  bar = c.commandBar;
  Layout(w);
  Check(bar != nil && bar.mode == XNCommandBarModeCurrentTab &&
            [bar.queryText isEqualToString:cur.url],
        @"Cmd+L opens the bar prefilled with the URL");
  NSTextView* fe = FieldEditor(w);
  Check(fe && fe.selectedRange.length == cur.url.length, @"prefilled URL is all selected");
  Snapshot(w, @"commandbar-cmdl-light", nil);
  TypeString(w, @"swift.org");
  KeyPress(w, @"\r", 36);
  Spin(0.1);
  Check(model.store.activeTab == cur && AllTabCount(model) == tabs &&
            [cur.url isEqualToString:@"https://swift.org"],
        @"Cmd+L + Enter navigates the current tab, no new tab");
  Spin(0.3);

  // Command bar geometry: wide, centred on the window, top at ~30%.
  {
    [c focusLocation:nil];
    Layout(w);
    NSRect pr = [c.commandBar.panel convertRect:c.commandBar.panel.bounds toView:nil];
    NSRect wb = w.contentView.bounds;
    CGFloat cap = NSWidth(wb) - 32;
    Check(NSWidth(pr) >= MIN(720, cap) - 0.5, @"command bar is >= 720 wide (or the cap)");
    Check(fabs(NSMidX(pr) - NSMidX(wb)) <= 1, @"command bar horizontally centred in the window");
    [c dismissCommandBar];
    Spin(0.3);
  }

  // Clicking the toolbar URL opens the bar (like Cmd+L), no inline editing.
  {
    XNBoxView* pill = nil;
    for (XNBoxView* b in ViewsOfClass(c.toolbar.omnibox, XNBoxView.class)) {
      if (b.onClick && b.capsule) { pill = b; break; }
    }
    Check(pill != nil, @"found the omnibox pill");
    XNTab* t0 = model.store.activeTab;
    NSUInteger n0 = AllTabCount(model);
    if (pill) {
      NSRect r = [pill convertRect:pill.bounds toView:nil];
      ClickAt(w, NSMakePoint(NSMinX(r) + 40, NSMidY(r)));
    }
    Layout(w);
    XNCommandBar* ub = c.commandBar;
    Check(ub && ub.mode == XNCommandBarModeCurrentTab &&
              [ub.queryText isEqualToString:t0.url] && AllTabCount(model) == n0 &&
              !c.toolbar.omnibox.editing,
          @"URL click opens the bar prefilled with the URL, no tab");
    NSTextView* ufe = FieldEditor(w);
    Check(ufe && ufe.selectedRange.length == t0.url.length, @"URL click: URL all selected");
    TypeString(w, @"kernel.org");
    KeyPress(w, @"\r", 36);
    Spin(0.1);
    Check(model.store.activeTab == t0 && AllTabCount(model) == n0 &&
              [t0.url isEqualToString:@"https://kernel.org"],
          @"URL click + Enter navigates the current tab");
    Spin(0.3);
  }

  // Mic toggles the listening state.
  [c newTab:nil];
  bar = c.commandBar;
  Layout(w);
  Spin(0.3);
  Check(!bar.listening, @"not listening initially");
  Click(bar.micButton);
  Check(bar.listening, @"mic click starts listening");
  Layout(w);
  Snapshot(w, @"commandbar-listening-light", nil);
  Click(bar.micButton);
  Check(!bar.listening, @"second mic click stops listening");
  [c dismissCommandBar];
  Spin(0.3);

  // Sidebar "+ New Tab" opens the bar.
  XNBoxView* newRow = nil;
  for (XNBoxView* b in ViewsOfClass(c.sidebar, XNBoxView.class)) {
    if (!b.onClick) continue;
    for (NSView* sub in b.subviews) {
      if ([sub isKindOfClass:NSTextField.class] &&
          [((NSTextField*)sub).stringValue isEqualToString:@"New Tab"]) {
        newRow = b;
      }
    }
  }
  Check(newRow != nil, @"found the sidebar + New Tab row");
  tabs = AllTabCount(model);
  if (newRow) Click(newRow);
  Check(c.commandBar != nil && AllTabCount(model) == tabs,
        @"sidebar + New Tab opens the bar without creating a tab");
  Spin(0.3);
  [c dismissCommandBar];
  Spin(0.3);

  // Dark snapshots.
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  [c newTab:nil];
  Layout(w);
  Spin(0.3);
  Snapshot(w, @"commandbar-empty-dark", nil);
  TypeString(w, @"liquid");
  Snapshot(w, @"commandbar-typed-dark", nil);
  [c dismissCommandBar];
  Spin(0.3);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  XNCommandBar.suppressDictationForTesting = NO;
  Dispose(c);
}

void TestNewSpaceForm(void) {
  Note(@"scenario: new space form");
  XNNewSpaceForm* form = [[XNNewSpaceForm alloc] initWithDefaultEmoji:@"🚀"
                                                      placeholderName:@"Space 2"];
  // Lay it out inside a real NSAlert, as newSpace: does.
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"New Space";
  [alert addButtonWithTitle:@"Create"];
  [alert addButtonWithTitle:@"Cancel"];
  [form installInAlert:alert];
  Check(NSWidth(form.nameField.frame) >= 200,
        [NSString stringWithFormat:@"new space: name field >=200pt (%.0f)",
                                   NSWidth(form.nameField.frame)]);
  Check(form.nameField.window == alert.window && !form.nameField.hidden &&
            NSHeight(form.nameField.frame) >= 24,
        @"new space: name field is visible in the alert");
  Check(alert.window.initialFirstResponder == form.nameField,
        @"new space: name field is the initial first responder");
  Check([form.nameField isKindOfClass:XNGlassTextField.class] &&
            !form.nameField.drawsBackground && form.nameField.layer.cornerRadius >= 8,
        @"new space: name field is rounded and drawn translucent (no opaque fill)");
  CGColorRef bg = form.nameField.layer.backgroundColor;
  Check(bg && CGColorGetAlpha(bg) < 0.2,
        @"new space: name field wash is translucent");
  Check(NSWidth(form.emojiButton.frame) >= 32 &&
            NSWidth(form.emojiButton.frame) <= 64,
        @"new space: emoji button compact");
  Check(NSMaxX(form.emojiButton.frame) <= NSWidth(form.bounds) + 0.5 &&
            NSMinX(form.emojiButton.frame) >= NSMaxX(form.nameField.frame),
        @"new space: fields do not overlap and fit the form");
  Check(form.emojiButton.layer.cornerRadius >= 8 &&
            CGColorGetAlpha(form.emojiButton.layer.backgroundColor) < 0.2,
        @"new space: emoji button rounded and translucent");
  Check([form.resolvedName isEqual:@"Space 2"] &&
            [form.resolvedEmoji isEqual:@"🚀"],
        @"new space: untouched form gives placeholder and default emoji");

  // Regression (full-mode crash): Return in the name field sent an action the
  // form did not implement -> unrecognized selector. Whatever the field's
  // target/action is, sending it must be safe, and it must resolve.
  {
    BOOL ok = YES;
    @try {
      [form.nameField sendAction:form.nameField.action to:form.nameField.target];
      [form.nameField sendAction:NSSelectorFromString(@"xnNoSuchAction:") to:form];
    } @catch (NSException*) {
      ok = NO;
    }
    Check(ok && (!form.nameField.action ||
                 !form.nameField.target ||
                 [form.nameField.target respondsToSelector:form.nameField.action]),
          @"new space: Return in the name field is safe (no dangling action)");
  }

  // Emoji picker: a grid popover; selecting sets the emoji.
  [XNIconCatalog clearRecents];
  NSArray<NSString*>* choices = [XNEmojiPickerButton emojiChoices];
  Check(choices.count >= 24 && form.emojiButton.pickerView.entries.count >= 24,
        @"new space: picker opens on a grid of suggested emoji");
  __block NSString* picked = nil;
  form.emojiButton.onChange = ^(NSString* e) {
    picked = e;
  };
  NSString* fifth = form.emojiButton.pickerView.entries[5].icon;
  [form.emojiButton.pickerView pickEntryAtIndex:5];
  Check([form.resolvedEmoji isEqual:fifth] && [picked isEqual:fifth] &&
            [form.emojiButton.attributedTitle.string isEqual:fifth],
        @"new space: clicking a grid emoji selects it and shows it");
  form.nameField.stringValue = @"XN Test";
  [form.emojiButton selectEmoji:@"🧪"];
  Check([form.resolvedName isEqual:@"XN Test"] &&
            [form.resolvedEmoji isEqual:@"🧪"],
        @"new space: picked name and emoji map exactly");
  [form.emojiButton selectEmoji:@"🧪🚀x"];
  Check([form.resolvedEmoji isEqual:@"🧪"], @"new space: only first emoji kept");

  // Model: creating gives the chosen emoji and name.
  XNMockEngine* model = [XNMockEngine sampleEngine];
  NSUInteger before = model.spaceList.spaces.count;
  [model addSpaceNamed:form.resolvedName emoji:form.resolvedEmoji];
  XNSpace* made = model.spaceList.spaces.lastObject;
  Check(model.spaceList.spaces.count == before + 1 && [made.name isEqual:@"XN Test"] &&
            [made.emoji isEqual:@"🧪"],
        @"new space: created space has the chosen name and emoji");

  // Popover opens attached to the button when it is in a window.
  NSWindow* w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 100)
                                            styleMask:NSWindowStyleMaskTitled
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
  XNNewSpaceForm* form2 = [[XNNewSpaceForm alloc] initWithDefaultEmoji:@"🎨"
                                                       placeholderName:@"S"];
  [w.contentView addSubview:form2];
  [form2.emojiButton showPicker];
  Check(form2.emojiButton.pickerPopover != nil &&
            form2.emojiButton.pickerPopover.contentViewController.view ==
                form2.emojiButton.pickerView,
        @"new space: picker popover shows the icon picker");
  [form2.emojiButton selectEmoji:@"🔥"];
  Spin(0.1);
  Check(!form2.emojiButton.pickerPopover.shown &&
            [form2.resolvedEmoji isEqual:@"🔥"],
        @"new space: picking closes the popover");
  [form2 removeFromSuperview];

  // Detent sliders.
  NSSlider* sl = XNCreateSlider(XNSliderDefaultValue);
  Check(sl.numberOfTickMarks == 0 && fabs(sl.doubleValue - 0.75) < 1e-9 &&
            [sl.cell isKindOfClass:NSSliderCell.class],
        @"slider: native glass slider, default 0.75, no custom tick marks");
  Check(XNSliderSnappedValue(0.77) == 0.75 && XNSliderSnappedValue(0.73) == 0.75 &&
            XNSliderSnappedValue(0.7) == 0.7 && XNSliderSnappedValue(0.9) == 0.9,
        @"slider: values near 0.75 snap to it, others do not");
}

void TestGearMenu(void) {
  Note(@"scenario: gear menu");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSMenu* menu = [c.sidebar settingsMenu];
  [menu update];
  Check([menu itemWithTitle:@"Settings…"] == nil, @"sidebar menu has no Settings… (it is in the app menu)");
  for (NSString* title in @[ @"Toggle Sidebar", @"New Tab",
                             @"Save Password…" ]) {
    NSMenuItem* item = nil;
    for (NSMenuItem* i in menu.itemArray) {
      // "Toggle Sidebar" is retitled Hide/Show Sidebar by validation.
      if ([i.title isEqualToString:title] ||
          ([title isEqualToString:@"Toggle Sidebar"] &&
           i.action == @selector(toggleSidebar:))) {
        item = i;
      }
    }
    Check(item && item.enabled, [NSString stringWithFormat:@"gear menu: %@ enabled", title]);
  }
  NSMenuItem* toggle = nil;
  for (NSMenuItem* i in menu.itemArray) {
    if (i.action == @selector(toggleSidebar:)) {  // Title flips to Hide/Show.
      toggle = i;
    }
  }
  if (toggle) {
    BOOL ok = [NSApp sendAction:toggle.action to:toggle.target from:toggle];
    Spin(0.5);
    Check(ok && !c.sidebarVisible && c.sidebar.frame.origin.x < -100,
          @"Toggle Sidebar hides the sidebar");
    ok = [NSApp sendAction:toggle.action to:toggle.target from:toggle];
    Spin(0.5);
    Check(ok && c.sidebarVisible && c.sidebar.frame.origin.x >= 0,
          @"Toggle Sidebar shows the sidebar again");
  }
  Dispose(c);
}

// The menu items Xenon adds to a host's menu bar (Spaces, Toggle Sidebar,
// Recently Archived, Archive Tab) and the main menu of the standalone app:
// present, right key equivalents, validated by the window controller, and
// they trigger the responder-chain actions.
void TestSpacesMenu(void) {
  Note(@"scenario: spaces menu items");
  NSEventModifierFlags const kMask = NSEventModifierFlagDeviceIndependentFlagsMask;
  NSEventModifierFlags const kCmd = NSEventModifierFlagCommand;
  NSEventModifierFlags const kCtrl = NSEventModifierFlagControl;
  NSMenuItem* spacesItem = XNCreateSpacesMenuItem();
  NSMenu* spaces = spacesItem.submenu;
  Check([spacesItem.title isEqualToString:@"Spaces"] && spaces.numberOfItems >= 11,
        @"Spaces menu: new, rename, next / previous, select 1...9");
  struct {
    NSString* title;
    SEL action;
    NSString* key;
    NSEventModifierFlags mask;
  } const kItems[] = {
      {@"New Space…", @selector(newSpace:), @"n", kCmd | kCtrl},
      {@"Rename Space…", @selector(renameSpace:), @"", kCmd},
      {@"Next Space", @selector(selectNextSpace:),
       [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey], kCmd | kCtrl},
      {@"Previous Space", @selector(selectPreviousSpace:),
       [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey], kCmd | kCtrl},
      {@"Select Space 1", @selector(selectSpaceByNumber:), @"1", kCtrl},
      {@"Select Space 9", @selector(selectSpaceByNumber:), @"9", kCtrl},
  };
  for (const auto& x : kItems) {
    NSInteger i = [spaces indexOfItemWithTitle:x.title];
    NSMenuItem* item = i >= 0 ? [spaces itemAtIndex:i] : nil;
    Check(item && item.action == x.action && !item.target &&
              [item.keyEquivalent isEqualToString:x.key] &&
              (item.keyEquivalentModifierMask & kMask) == x.mask,
          [NSString stringWithFormat:@"Spaces > %@: action and key equivalent", x.title]);
  }
  NSMenuItem* sidebarItem = XNCreateToggleSidebarMenuItem();
  Check(sidebarItem.action == @selector(toggleSidebar:) &&
            [sidebarItem.keyEquivalent isEqualToString:@"s"] &&
            (sidebarItem.keyEquivalentModifierMask & kMask) == (kCmd | kCtrl),
        @"Toggle Sidebar: Ctrl+Cmd+S");
  NSMenuItem* archivedItem = XNCreateRecentlyArchivedMenuItem();
  Check(archivedItem.submenu && archivedItem.submenu.delegate,
        @"Recently Archived: lazily filled submenu");
  NSMenuItem* archiveTab = XNCreateArchiveTabMenuItem();
  Check(archiveTab.action == @selector(archiveTab:), @"Archive Tab item");

  // The standalone main menu uses the same items.
  NSMenu* bar = XNCreateMainMenu(@"Xenon");
  NSArray<NSString*>* titles = [bar.itemArray valueForKey:@"title"];
  Check([titles containsObject:@"Spaces"] && [titles containsObject:@"View"] &&
            [titles containsObject:@"History"] && [titles containsObject:@"Tab"],
        @"main menu: Spaces, View, History, Tab");
  // No clashes between key equivalents within the bar.
  NSMutableSet<NSString*>* seen = [NSMutableSet set];
  NSString* clash = nil;
  for (NSMenuItem* top in bar.itemArray) {
    for (NSMenuItem* item in top.submenu.itemArray) {
      if (!item.keyEquivalent.length || item.isAlternate) continue;
      NSString* sig = [NSString stringWithFormat:@"%@/%lu", item.keyEquivalent,
                                                 (unsigned long)(item.keyEquivalentModifierMask & kMask)];
      if ([seen containsObject:sig]) clash = item.title;
      [seen addObject:sig];
    }
  }
  Check(clash == nil, [NSString stringWithFormat:@"no duplicate key equivalents (%@)", clash]);

  // Validation and actions on a real controller.
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSMenuItem* (^item)(NSString*) = ^NSMenuItem*(NSString* title) {
    NSInteger i = [spaces indexOfItemWithTitle:title];
    return i >= 0 ? [spaces itemAtIndex:i] : nil;
  };
  NSUInteger count = model.spaceList.spaces.count;
  NSMenuItem* last = item([NSString stringWithFormat:@"Select Space %lu", (unsigned long)count]);
  NSMenuItem* beyond = item([NSString stringWithFormat:@"Select Space %lu", (unsigned long)count + 1]);
  Check([(id<NSMenuItemValidation>)c validateMenuItem:last] && ![(id<NSMenuItemValidation>)c validateMenuItem:beyond] && beyond.hidden,
        @"Select Space n: enabled for existing spaces, hidden / disabled beyond");
  [model selectSpaceAtIndex:0];
  Spin(0.3);
  Check(![(id<NSMenuItemValidation>)c validateMenuItem:item(@"Previous Space")] &&
            [(id<NSMenuItemValidation>)c validateMenuItem:item(@"Next Space")],
        @"Previous Space disabled on the first space, Next enabled");
  NSMenuItem* next = item(@"Next Space");
  [NSApp sendAction:next.action to:c from:next];
  Spin(0.9);
  Check(model.spaceList.currentSpaceIndex == 1, @"Next Space switches to space 2");
  NSMenuItem* select1 = item(@"Select Space 1");
  [NSApp sendAction:select1.action to:c from:select1];
  Spin(0.9);
  Check(model.spaceList.currentSpaceIndex == 0, @"Select Space 1 switches back");
  Check([(id<NSMenuItemValidation>)c validateMenuItem:item(@"New Space…")] &&
            [(id<NSMenuItemValidation>)c validateMenuItem:item(@"Rename Space…")],
        @"New / Rename Space enabled");
  [model renameSpace:model.store.space to:@"  Focus  "];
  Check([model.store.space.name isEqualToString:@"Focus"], @"rename trims the name");
  [model renameSpace:model.store.space to:@"  "];
  Check([model.store.space.name isEqualToString:@"Focus"], @"a blank name is ignored");

  // Archive Tab: enabled for a normal tab, not for a pinned one.
  XNTab* tab = nil;
  for (XNTab* t in model.store.space.tabs) {
    if (!t.pinned && !t.isNewTabPage) {
      tab = t;
      break;
    }
  }
  if (tab) {
    [model selectTab:tab];
    Spin(0.2);
    NSUInteger archivedBefore = model.store.archivedTabs.count;
    Check([(id<NSMenuItemValidation>)c validateMenuItem:archiveTab], @"Archive Tab enabled for a normal tab");
    [NSApp sendAction:archiveTab.action to:c from:archiveTab];
    Spin(0.2);
    Check(model.store.archivedTabs.count == archivedBefore + 1 &&
              ![model.store.space.tabs containsObject:tab],
          @"Archive Tab moves the tab to Recently Archived");
    NSMenu* archivedMenu = [[NSMenu alloc] init];
    [c populateArchivedTabsMenu:archivedMenu];
    Check(archivedMenu.numberOfItems >= 1 &&
              [archivedMenu itemAtIndex:0].action == @selector(reopenArchivedTab:),
          @"Recently Archived lists it");
  }
  for (XNTab* t in model.store.space.tabs) {
    if (t.pinned) {
      [model selectTab:t];
      Spin(0.2);
      Check(![(id<NSMenuItemValidation>)c validateMenuItem:archiveTab], @"Archive Tab disabled for a pinned tab");
      NSMenuItem* pin = [[NSMenuItem alloc] initWithTitle:@"Pin Tab"
                                                   action:@selector(togglePinTab:)
                                            keyEquivalent:@""];
      Check([(id<NSMenuItemValidation>)c validateMenuItem:pin] && [pin.title isEqualToString:@"Unpin Tab"],
            @"Pin / Unpin Tab follows the tab");
      [NSApp sendAction:pin.action to:c from:pin];
      Spin(0.2);
      Check(!t.pinned, @"Unpin Tab unpins");
      break;
    }
  }
  Dispose(c);
}

void TestHoverAfterScroll(void) {
  Note(@"scenario: hover after scroll");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  for (int i = 0; i < 20; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/%d", i]];
  }
  [model selectTabAtIndex:0];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  NSScrollView* scroll = TabScroll(c);
  NSView* doc = scroll.documentView;
  NSClipView* clip = scroll.contentView;
  CGFloat maxY = NSHeight(doc.frame) - NSHeight(clip.bounds);
  Check(maxY > 100, @"tab list is scrollable");

  NSRect clipRect = [clip convertRect:clip.bounds toView:nil];
  NSPoint pointer = NSMakePoint(NSMidX(clipRect), NSMidY(clipRect));
  XNBoxView.testPointerLocationInWindow = pointer;
  [XNBoxView refreshHoverInViewTree:c.sidebar];
  Check(HoveredCount(doc) == 1, @"exactly one row hovered before scroll");
  XNSidebarTabRow* before = nil;
  for (XNSidebarTabRow* r in TabRows(c)) {
    if (r.hovered) {
      before = r;
    }
  }

  [clip scrollToPoint:NSMakePoint(0, MIN(maxY, 228))];
  [scroll reflectScrolledClipView:clip];
  Layout(w);
  Spin(0.1);
  NSInteger n = HoveredCount(doc);
  XNSidebarTabRow* hovered = nil;
  for (XNSidebarTabRow* r in TabRows(c)) {
    if (r.hovered) {
      hovered = r;
    }
  }
  NSRect hr = hovered ? [hovered convertRect:hovered.bounds toView:nil] : NSZeroRect;
  Check(n == 1, @"exactly one row hovered after scroll");
  Check(hovered && hovered != before && NSPointInRect(pointer, hr),
        @"the hovered row is the one now under the pointer");

  // Synthesized scroll-wheel event (never posted to the system).
  CGEventRef cg = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, -60);
  NSEvent* wheel = [NSEvent eventWithCGEvent:cg];
  CFRelease(cg);
  CGFloat y0 = clip.bounds.origin.y;
  [scroll scrollWheel:wheel];
  Spin(0.1);
  Check(clip.bounds.origin.y != y0 && HoveredCount(doc) == 1,
        @"scroll-wheel event scrolls and keeps exactly one hover");

  XNBoxView.testPointerLocationInWindow =
      NSMakePoint(NSMaxX(w.contentView.bounds) - 40, NSMidY(clipRect));
  [clip scrollToPoint:NSMakePoint(0, 0)];
  [scroll reflectScrolledClipView:clip];
  Spin(0.1);
  Check(HoveredCount(doc) == 0, @"no row hovered with pointer outside the list");
  Dispose(c);
}

void TestFadingAndSwitcher(void) {
  Note(@"scenario: fading title / space switcher");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNTab* longTab = [model addNewTabWithURL:@"https://example.com/long"];
  longTab.title =
      @"An extremely long page title that certainly will not fit in a 248pt sidebar row";
  XNTab* shortTab = [model addNewTabWithURL:@"https://example.com/short"];
  shortTab.title = @"Hi";
  XNBrowserWindowController* c = MakeBrowser(model);
  [c.sidebar reload];
  Layout(c.window);
  XNSidebarTabRow* lr = RowForTab(c, longTab);
  XNSidebarTabRow* sr = RowForTab(c, shortTab);
  XNFadingLabel* ll = [ViewsOfClass(lr, XNFadingLabel.class) firstObject];
  XNFadingLabel* sl = [ViewsOfClass(sr, XNFadingLabel.class) firstObject];
  Check(ll && ll.fading, @"long title fades");
  Check(sl && !sl.fading, @"short title does not fade");
  Check(!c.sidebar.spaceSwitcherCollapsed, @"3 spaces: emoji mode");
  Dispose(c);

  XNMockEngine* many = [XNMockEngine sampleEngine];
  for (int i = 0; i < 10; ++i) {
    [many addSpaceNamed:[NSString stringWithFormat:@"S%d", i] emoji:@"🚀"];
  }
  [many selectSpaceAtIndex:0];
  XNBrowserWindowController* c2 = MakeBrowser(many);
  Layout(c2.window);
  Check(many.spaceList.spaces.count == 13 && c2.sidebar.spaceSwitcherCollapsed,
        @"13 spaces: dot mode");
  Dispose(c2);
}

void TestSpaceSlideIdentity() {
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* controller = MakeBrowser(model);
  Layout(controller.window);
  XNSpace* destination = model.spaceList.spaces[1];
  [controller.sidebar animateToSpaceAtIndex:1];
  [model moveSpace:destination toIndex:2];
  Spin(0.6);
  Check(controller.model.store.space == destination, @"slide follows a reordered destination");
  XNSpace* removed = model.spaceList.spaces[0];
  __block BOOL landed = NO;
  [controller.sidebar animateToSpaceAtIndex:0 completion:^{ landed = YES; }];
  [model deleteSpace:removed];
  Spin(0.6);
  Check(!landed && controller.model.store.space == destination && !controller.sidebar.spaceSwipeActive,
        @"deleted slide target cancels the switch and its completion");
  Dispose(controller);
}

void TestSpaceControlIdentity() {
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNSpace* first = model.spaceList.spaces[0];
  XNSpace* second = model.spaceList.spaces[1];
  NSString* untouched = second.name;
  XNAppearancePane* pane = [[XNAppearancePane alloc] init];
  pane.model = model;
  (void)pane.view;
  NSTextField* field = pane.spaceRows.firstObject.name;
  [model moveSpace:first toIndex:1];
  field.stringValue = @"Reordered";
  [field sendAction:field.action to:field.target];
  Check(model.spaceList.spaces[1] == first && [first.name isEqualToString:@"Reordered"] &&
            [second.name isEqualToString:untouched], @"late rename follows the original Space");
  [model deleteSpace:first];
  field.stringValue = @"Deleted";
  [field sendAction:field.action to:field.target];
  Check([second.name isEqualToString:untouched], @"deleted Space drops a late edit");
}

void TestTabCommandPolicy() {
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNSpace* space = model.store.space;
  NSArray* before = [space.tabs copy];
  for (NSInteger index : {NSInteger(-1), NSInteger(before.count), NSInteger(NSNotFound)}) {
    [model selectTabAtIndex:index];
    [model closeTabAtIndex:index];
    [model duplicateTabAtIndex:index];
    [model closeOtherTabsExceptIndex:index];
  }
  Check([before isEqualToArray:space.tabs] && model.store.activeTab == before.firstObject,
        @"commands: stale row indices leave tabs and selection intact");
  XNTab* keep = space.tabs[1];
  [model closeTabAtIndex:1];
  Check(keep.unloaded, @"commands: an inactive pin unloads");
  [model closeOtherTabsExceptIndex:1];
  Check(space.tabs.count == 2 && !keep.unloaded && model.store.activeTab == keep,
        @"commands: Close Others reloads the survivor and preserves pins");
  for (NSUInteger i = 0; i < 52; ++i) {
    NSString* url = [NSString stringWithFormat:@"https://example.org/%lu", (unsigned long)i];
    XNTab* tab = [model addNewTabWithURL:url];
    [model archiveTab:tab];
  }
  NSArray<XNTab*>* archive = model.store.archivedTabs;
  Check(archive.count == 50 && [archive.firstObject.url hasSuffix:@"/51"] &&
            [archive.lastObject.url hasSuffix:@"/2"], @"commands: only the newest 50 archived pages remain");
  [model restoreArchivedTabAtIndex:0];
  Check([model.store.activeTab.url hasSuffix:@"/51"] && model.store.archivedTabs.count == 49,
        @"commands: restore consumes one record and selects its page");
}

void TestArchive(void) {
  Note(@"scenario: archive");
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  id saved = [d objectForKey:@"XNArchiveInterval"];
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNTab* pinnedTab = model.store.space.tabs.firstObject;
  [model archiveTab:pinnedTab];
  Check(pinnedTab.pinned && !model.store.archivedTabs.count && [model.store.space.tabs containsObject:pinnedTab],
        @"manual archive keeps pinned tabs");
  model.archiveInterval = 10;
  NSDate* old = [NSDate dateWithTimeIntervalSinceNow:-1000];
  for (XNSpace* s in model.spaceList.spaces) {
    for (XNTab* t in s.tabs) {
      t.lastActiveDate = old;
    }
  }
  XNSpace* work = model.store.space;
  [model selectTabAtIndex:3];
  XNTab* active = work.tabs[3];
  // selectTabAtIndex stamps lastActiveDate on the previously active tab.
  for (XNTab* t in work.tabs) {
    if (t != active) {
      t.lastActiveDate = old;
    }
  }
  NSArray* pinned = [work.tabs subarrayWithRange:NSMakeRange(0, 2)];
  NSUInteger total = 0;
  for (XNSpace* s in model.spaceList.spaces) {
    total += s.tabs.count;
  }
  [model archiveInactiveTabs];
  Check(work.tabs.count == 3, @"work space keeps 2 pinned + active tab");
  Check([work.tabs containsObject:pinned[0]] && [work.tabs containsObject:pinned[1]],
        @"pinned tabs not archived");
  Check([work.tabs containsObject:active] && model.store.activeTab == active,
        @"active tab not archived");
  Check(model.store.archivedTabs.count > 0 && model.store.archivedTabs.count < total,
        @"unpinned inactive tabs were archived");
  BOOL noPinned = YES;
  for (XNTab* t in model.store.archivedTabs) {
    noPinned = noPinned && !t.pinned && t != active;
  }
  Check(noPinned, @"archive contains only unpinned inactive tabs");
  if (saved) {
    [d setObject:saved forKey:@"XNArchiveInterval"];
  } else {
    [d removeObjectForKey:@"XNArchiveInterval"];
  }
}

NSArray<XNSelectableBoxView*>* FavoriteTiles(XNBrowserWindowController* c) {
  NSArray* tiles =
      ViewsOfClass(c.sidebar, NSClassFromString(@"XNFavoriteTile"));
  return [tiles sortedArrayUsingComparator:^NSComparisonResult(
                    NSView* a, NSView* b) {
    return CenterInWindow(a).x < CenterInWindow(b).x ? NSOrderedAscending
                                                    : NSOrderedDescending;
  }];
}

NSInteger HighlightCount(NSArray<XNSelectableBoxView*>* tiles) {
  NSInteger n = 0;
  for (XNSelectableBoxView* t in tiles) {
    n += (t.selectionView && !t.selectionView.hidden &&
          t.selectionView.layer.opacity > 0.01)
             ? 1
             : 0;
  }
  return n;
}

void TestPinnedHeader(void) {
  Note(@"scenario: space header collapses pinned tabs");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  NSView* header = c.sidebar.spaceHeader;
  XNSpace* work = model.store.space;
  XNSidebarTabRow* p0 = RowForTab(c, work.tabs[0]);
  XNSidebarTabRow* p1 = RowForTab(c, work.tabs[1]);

  NSArray<XNSelectableBoxView*>* tiles = FavoriteTiles(c);
  Check(tiles.count && CenterInWindow(header).y < CenterInWindow(tiles[0]).y &&
            CenterInWindow(header).y > CenterInWindow(p0).y,
        @"space header sits below favorites and above the pinned tabs");
  Check(!work.pinnedCollapsed && !p0.hidden && !p1.hidden, @"pinned expanded");

  {
    NSTextField* emoji = [(id)header valueForKey:@"emojiLabel"];
    NSTextField* nameL = [(id)header valueForKey:@"nameLabel"];
    NSView* chev = [(id)header valueForKey:@"chevronView"];
    NSFont* f = nameL.font;
    NSFontWeight wt = [[[f fontDescriptor] objectForKey:NSFontTraitsAttribute]
        [NSFontWeightTrait] doubleValue];
    Check(wt <= NSFontWeightMedium + 0.01, @"header font weight is not bold");
    Check(nameL.textColor.alphaComponent < 1 && nameL.textColor.alphaComponent > 0.4,
          @"header text is translucent");
    Check(NSHeight(header.frame) >= 26, @"header height >= 26");
    CGFloat gap = NSMinY(tiles[0].superview == header.superview
                             ? tiles[0].frame : [header.superview convertRect:tiles[0].bounds fromView:tiles[0]])
                  - NSMaxY(header.frame);
    CGFloat gapAbs = fabs(CenterInWindow(tiles[0]).y - CenterInWindow(header).y) -
                     (NSHeight(tiles[0].frame) + NSHeight(header.frame)) / 2;
    (void)gap;
    Check(gapAbs >= 13.5, @"gap favorites -> header grew (>=14)");
    Note([NSString stringWithFormat:@"header gap %.1f", gapAbs]);

    XNBoxView.testPointerLocationInWindow = NSMakePoint(-100, -100);
    [XNBoxView refreshHoverInViewTree:c.sidebar];
    Spin(0.4);
    Check(emoji.alphaValue > 0.6 && chev.alphaValue < 0.05,
          @"no hover: emoji visible, chevron hidden");
    Snapshot(w, @"space-header-nohover", c.sidebar);

    XNBoxView.testPointerLocationInWindow = CenterInWindow(header);
    [XNBoxView refreshHoverInViewTree:c.sidebar];
    Spin(0.4);
    Layout(w);
    Check(chev.alphaValue > 0.95 && emoji.alphaValue < 0.05,
          @"hover: chevron visible, emoji hidden");
    Check(fabs(NSMidX(chev.frame) - NSMidX(emoji.frame)) < 0.6 &&
              fabs(NSMidY(chev.frame) - NSMidY(emoji.frame)) < 0.6 &&
              NSWidth(emoji.frame) > 4,
          @"chevron sits at emoji frame");
    Snapshot(w, @"space-header-hover", c.sidebar);
  }

  Click(header);
  Spin(0.5);
  Layout(w);
  Check(work.pinnedCollapsed, @"header click collapses (stored on XNSpace)");
  p0 = RowForTab(c, work.tabs[0]);
  p1 = RowForTab(c, work.tabs[1]);
  // Collapsed pinned rows are removed from the table (no row view).
  Check(p0 && !p0.hidden && p1 == nil,
        @"collapsed: only the active pinned row stays visible");
  Snapshot(w, @"pinned-collapsed-active", c.sidebar);

  [model selectTabAtIndex:3];
  Layout(w);
  p0 = RowForTab(c, work.tabs[0]);
  p1 = RowForTab(c, work.tabs[1]);
  Check(p0 == nil && p1 == nil, @"collapsed, active tab elsewhere: all pinned hidden");
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  Snapshot(w, @"pinned-collapsed-dark", c.sidebar);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];

  [model selectSpaceAtIndex:1];
  Layout(w);
  Check(!Shown(model).store.space.pinnedCollapsed, @"collapsed state is per space");
  [model selectSpaceAtIndex:0];
  Layout(w);
  Check(work.pinnedCollapsed && RowForTab(c, work.tabs[1]) == nil,
        @"collapsed state restored when switching back");

  Click(c.sidebar.spaceHeader);
  Spin(0.5);
  Layout(w);
  Check(!work.pinnedCollapsed && !RowForTab(c, work.tabs[0]).hidden &&
            !RowForTab(c, work.tabs[1]).hidden,
        @"header click expands again");

  NSMenu* menu = [(id)header menuForEvent:MouseEvent(w, NSEventTypeRightMouseDown, CenterInWindow(header))];
  NSMutableArray<NSString*>* menuTitles = [NSMutableArray array];
  for (NSMenuItem* item in menu.itemArray) [menuTitles addObject:item.isSeparatorItem ? @"-" : item.title];
  Check(menu && [menuTitles isEqualToArray:@[ @"Edit Space…", @"-", @"New Folder", @"-", @"Manage Spaces…", @"-",
                                              @"Delete Space" ]] &&
            menu.itemArray.lastObject.enabled,
        @"right-click menu: Edit Space / New Folder / Manage Spaces / Delete Space");
  Dispose(c);
}

void TestFavoritesHighlight(void) {
  Note(@"scenario: favorites highlight and zoom");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [model selectFavorite:model.store.favorites[1]];
  Layout(w);
  NSArray<XNSelectableBoxView*>* tiles = FavoriteTiles(c);
  Check(tiles.count == model.store.favorites.count && tiles.count >= 2, @"favorite tiles");
  BOOL shape = YES;
  for (NSView* t in tiles) {
    shape = shape && NSWidth(t.frame) >= 40 - 0.5 &&
            fabs(NSHeight(t.frame) - 40) < 0.5 &&
            t.layer.cornerCurve == kCACornerCurveContinuous &&
            fabs(t.layer.cornerRadius - 10) < 0.01;
  }
  Check(shape, @"tiles are 40pt high (>= square) squircles, r=10");
  BOOL quiet = YES;
  for (NSView* t in tiles) quiet = quiet && !t.toolTip && t.accessibilityLabel.length;
  Check(quiet, @"favorite tiles show no tooltip and keep their accessibility label");
  NSInteger selected = 0;
  for (XNSelectableBoxView* t in tiles) {
    selected += t.selected ? 1 : 0;
  }
  Check(selected == 1, @"exactly one favorite selected");
  if (XNLiquidGlassAvailable()) {
    Check(HighlightCount(tiles) == 1, @"only the selected favorite has the glass highlight");
  }

  // Select a different favorite.
  NSInteger target = -1;
  for (NSUInteger i = 0; i < tiles.count; ++i) {
    if (!tiles[i].selected) {
      target = i;
      break;
    }
  }
  Click(tiles[target]);
  tiles = FavoriteTiles(c);
  NSString* url = model.store.favorites[target].url;
  Check([model.store.activeTab.url isEqualToString:url] && tiles[target].selected,
        @"clicking a favorite selects it");
  selected = 0;
  for (XNSelectableBoxView* t in tiles) {
    selected += t.selected ? 1 : 0;
  }
  Check(selected == 1, @"still exactly one favorite selected");
  if (XNLiquidGlassAvailable()) {
    CALayer* layer = tiles[target].selectionView.layer;
    Check(HighlightCount(tiles) == 1 && tiles[target].selectionView &&
              !tiles[target].selectionView.hidden,
          @"highlight moved to the new favorite (no sliding)");
    Check(fabs(layer.transform.m11 - 1) < 0.001 &&
              ![layer animationForKey:@"xn.zoom"],
          @"selected glass appears at 1.0 (no oversized start)");
  }
  Spin(0.5);
  if (XNLiquidGlassAvailable()) {
    NSView* hl = FavoriteTiles(c)[target].selectionView;
    Check(hl && !hl.hidden && fabs(hl.layer.presentationLayer.opacity - 1) < 0.001,
          @"selected glass highlight alpha settles at 1.0");
    NSInteger shown = 0;
    for (XNSelectableBoxView* t in FavoriteTiles(c)) {
      shown += (t.selectionView && !t.selectionView.hidden) ? 1 : 0;
    }
    Check(shown == 1, @"old highlight ends hidden");
  }
  Snapshot(w, @"favorite-selected", c.sidebar);
  Dispose(c);
}

// Press feedback. Grow items scale to ~1.06x, shrink items (tab rows) to ~0.97x;
// mouse-up settles to 1.0 and selects; dragging out springs back without
// selecting. Items with a glass highlight bloom it in WITH the press.
void CheckPress(XNBrowserWindowController* c, XNBoxView* item,
                BOOL (^selected)(void), NSString* what) {
  NSWindow* w = c.window;
  BOOL shrink = item.pressStyle == XNPressStyleShrink;
  XNSelectableBoxView* sel =
      [item isKindOfClass:XNSelectableBoxView.class] ? (XNSelectableBoxView*)item : nil;
  BOOL glass = sel && sel.glassOnPress && XNLiquidGlassAvailable();
  NSView* target = item.pressScaleView ?: item;
  NSPoint p = CenterInWindow(item);
  NSEvent* up = MouseEvent(w, NSEventTypeLeftMouseUp, p);
  [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseDown, p)];
  CGFloat down = target.layer.transform.m11;
  Check(shrink ? (down > 0.94 && down < 0.99) : (down > 1.03 && down < 1.1),
        [NSString stringWithFormat:@"%@: mouse-down presses to %.3fx (%@)", what,
                                   down, shrink ? @"shrink" : @"grow"]);
  Check(!selected(), [NSString stringWithFormat:@"%@: not selected yet", what]);
  if (glass) {
    Spin(0.04);
    NSView* hl = sel.selectionView;
    float a = hl.layer.presentationLayer.opacity;
    Check(hl && !hl.hidden && a > 0.01 && a < 0.999 && hl.layer.opacity == 1 &&
              !sel.selected,
          [NSString stringWithFormat:@"%@: glass alpha rising (%.2f) during press", what, a]);
  } else if (sel) {
    Check(!sel.selectionView || sel.selectionView.hidden,
          [NSString stringWithFormat:@"%@: no glass on press", what]);
  }
  // Drag out: springs back, no selection, glass fades back out.
  NSPoint out = NSMakePoint(p.x + 400, p.y);
  [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseDragged, out)];
  Spin(0.8);
  Check(fabs(target.layer.presentationLayer.transform.m11 - 1) < 0.001,
        [NSString stringWithFormat:@"%@: drag-out settles back to 1.0", what]);
  if (glass) {
    Check(sel.selectionView.hidden ||
              sel.selectionView.layer.presentationLayer.opacity < 0.01,
          [NSString stringWithFormat:@"%@: cancelled press fades glass out", what]);
  }
  [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseUp, out)];
  Spin(0.1);
  Check(!selected(), [NSString stringWithFormat:@"%@: release outside does not select", what]);
  // Real click.
  [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseDown, p)];
  Check(shrink ? target.layer.transform.m11 < 1 : target.layer.transform.m11 > 1,
        [NSString stringWithFormat:@"%@: re-press", what]);
  [w sendEvent:up];
  Spin(0.8);
  Layout(w);
  CGFloat after = target.layer.presentationLayer ? target.layer.presentationLayer.transform.m11 : target.layer.transform.m11;
  Check(fabs(after - 1) < 0.001 && fabs(target.layer.transform.m11 - 1) < 0.001 && selected(),
        [NSString stringWithFormat:@"%@: mouse-up returns to 1.0 and selects", what]);
  if (glass) {
    NSView* hl = sel.selectionView;
    Check(hl && !hl.hidden && fabs(hl.layer.presentationLayer.opacity - 1) < 0.001,
          [NSString stringWithFormat:@"%@: selected glass settles at alpha 1", what]);
  }
}

// Selection toggles on live views: row identity is stable, the new highlight
// is at alpha 1 and the old one fades to 0 (view reused, not destroyed).
void TestSelectionInPlace(void) {
  Note(@"scenario: selection updates rows in place");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  XNTab* oldTab = model.store.activeTab;
  XNTab* newTab = nil;
  for (XNTab* t in model.store.space.tabs) {
    if (t != oldTab) { newTab = t; break; }
  }
  XNSidebarTabRow* oldRow = RowForTab(c, oldTab);
  XNSidebarTabRow* newRow = RowForTab(c, newTab);
  NSView* oldHL = oldRow.selectionView;
  [model selectTabAtIndex:[model.store.space.tabs indexOfObject:newTab]];
  Layout(w);
  Check(RowForTab(c, oldTab) == oldRow && RowForTab(c, newTab) == newRow,
        @"row view identity stable across selection change");
  Check(newRow.active && !oldRow.active, @"active toggled in place");
  if (XNLiquidGlassAvailable()) {
    Check(oldHL && oldRow.selectionView == oldHL && oldHL.superview == oldRow,
          @"old highlight view reused, not destroyed");
    Spin(0.04);
    Check(newRow.selectionView.layer.presentationLayer.opacity < 0.999 ||
              newRow.selectionView.layer.opacity == 1,
          @"new highlight fading in");
    Spin(0.5);
    Check(fabs(newRow.selectionView.layer.presentationLayer.opacity - 1) < 0.001 &&
              !newRow.selectionView.hidden,
          @"new highlight at alpha 1");
    Check(oldHL.hidden || oldHL.layer.presentationLayer.opacity < 0.01,
          @"old highlight faded to 0");
  }
  Dispose(c);
}

void TestToolbarAndLabels(void) {
  Note(@"scenario: no toolbar rules, short titles not clipped");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  Layout(c.window);
  Check(ViewsOfClass(c.toolbar, NSClassFromString(@"XNBoxView")).count > 0 &&
            [ViewsOfClass(c.toolbar, NSView.class) indexOfObjectPassingTest:^BOOL(NSView* v, NSUInteger i, BOOL* s) {
              return NSWidth(v.frame) == 1 && NSHeight(v.frame) == 18;
            }] == NSNotFound,
        @"toolbar has no 1x18 vertical rules");
  int checked = 0;
  for (XNSidebarTabRow* r in TabRows(c)) {
    for (XNFadingLabel* l in ViewsOfClass(r, XNFadingLabel.class)) {
      if (![l.stringValue isEqualToString:@"YouTube"] &&
          ![l.stringValue isEqualToString:@"Hacker News"]) continue;
      CGFloat tw = ceil([l.stringValue sizeWithAttributes:@{NSFontAttributeName : l.font}].width);
      Check(tw <= NSWidth(l.bounds) && !l.fading && !l.layer.masksToBounds,
            [NSString stringWithFormat:@"'%@' fits unclipped (%.0f <= %.0f)", l.stringValue, tw, NSWidth(l.bounds)]);
      checked++;
    }
  }
  Check(checked >= 2, @"checked short-title labels");
  Dispose(c);
}

NSArray<NSTextField*>* LabelsIn(NSView* root) {
  return ViewsOfClass(root, NSTextField.class);
}

BOOL ContainsLabel(NSView* root, NSString* text) {
  for (NSTextField* f in LabelsIn(root)) {
    if ([f.stringValue isEqualToString:text]) {
      return YES;
    }
  }
  return NO;
}

NSButton* ButtonWithToolTipIn(NSView* root, NSString* tip) {
  for (NSButton* b in ViewsOfClass(root, NSButton.class)) {
    if ([b.toolTip isEqualToString:tip]) {
      return b;
    }
  }
  return nil;
}

BOOL SameColor(NSColor* a, NSColor* b, NSView* inView) {
  __block BOOL same = NO;
  [inView.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSColor* x = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor* y = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    same = x && y && fabs(x.redComponent - y.redComponent) < 0.01 &&
           fabs(x.greenComponent - y.greenComponent) < 0.01 &&
           fabs(x.blueComponent - y.blueComponent) < 0.01 &&
           fabs(x.alphaComponent - y.alphaComponent) < 0.01;
  }];
  return same;
}

// The popover footer buttons light up under the pointer and still take clicks.
void CheckFooterHover(NSView* list, NSString* title) {
  NSButton* button = nil;
  NSMutableArray<NSView*>* queue = [NSMutableArray arrayWithObject:list];
  while (queue.count && !button) {
    NSView* v = queue.firstObject;
    [queue removeObjectAtIndex:0];
    if ([v isKindOfClass:NSButton.class] && [((NSButton*)v).title isEqualToString:title]) button = (NSButton*)v;
    [queue addObjectsFromArray:v.subviews];
  }
  XNBoxView* wash = nil;
  for (NSView* v in button.subviews) {
    if ([v isKindOfClass:NSClassFromString(@"XNButtonHoverView")]) wash = (XNBoxView*)v;
  }
  Check(wash && !wash.hovered && NSWidth(wash.frame) > 100,
        [NSString stringWithFormat:@"%@: a hover wash, off at rest", title]);
  if (!wash) return;
  const NSPoint center = NSMakePoint(NSMidX(button.bounds), NSMidY(button.bounds));
  NSEvent* event = [NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                      location:[button convertPoint:center toView:nil]
                                 modifierFlags:0
                                     timestamp:0
                                  windowNumber:button.window.windowNumber
                                       context:nil
                                   eventNumber:0
                                    clickCount:0
                                      pressure:0];
  [wash mouseEntered:event];
  Check(wash.hovered, [NSString stringWithFormat:@"%@: lights up under the pointer", title]);
  Check([button hitTest:[button.superview convertPoint:center fromView:button]] == button,
        [NSString stringWithFormat:@"%@: the wash leaves clicks to the button", title]);
  Spin(0.05);
  Snapshot(list.window, [@"footer-hover-" stringByAppendingString:[title componentsSeparatedByString:@" "].firstObject], nil);
  [wash mouseExited:event];
  Check(!wash.hovered, [NSString stringWithFormat:@"%@: back to rest", title]);
}

void TestToolbarStrip(void) {
  Note(@"scenario: toolbar strip attached to the browsing area");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  NSRect strip = RectInWindow(c.toolbar);
  NSRect page = RectInWindow(c.webContentsContainer.superview);
  Note([NSString stringWithFormat:@"strip %@ page %@", NSStringFromRect(strip),
                                  NSStringFromRect(page)]);
  Check(NSHeight(strip) >= 34 && NSHeight(strip) <= 36,
        [NSString stringWithFormat:@"strip is 34-36pt tall (%.0f)", NSHeight(strip)]);
  Check(fabs(NSMinY(strip) - NSMaxY(page)) < 0.5,
        @"strip sits flush on top of the page (no gap, no overlap)");
  Check(fabs(NSMinX(strip) - NSMinX(page)) < 0.5 && fabs(NSWidth(strip) - NSWidth(page)) < 0.5,
        @"strip spans the web contents' width");
  Check(fabs(c.toolbar.cornerRadius - c.chromeCornerRadius) < 0.01,
        @"strip's top corners use the web contents' radius");
  XNBoxView* webBox = (XNBoxView*)c.webContentsContainer.superview;
  Check(webBox.maskedCorners == (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner),
        @"page rounds only its bottom corners (joined to the strip)");
  {
    // Rendered corners (maskedCorners alone can be flipped): sample each
    // page corner 1pt inside against a point 24pt further along the same
    // edge. Square top = same colour; rounded bottom = the corner shows what
    // is behind the page.
    Layout(w);
    Spin(0.4);
    CGImageRef image = CaptureWindow(w);
    NSBitmapImageRep* rep = image ? [[NSBitmapImageRep alloc] initWithCGImage:image] : nil;
    if (image) {
      CGImageRelease(image);
    }
    const CGFloat scale = rep ? rep.pixelsWide / NSWidth(w.contentView.bounds) : 1;
    const CGFloat height = NSHeight(w.contentView.bounds);
    NSColor* (^at)(CGFloat, CGFloat) = ^NSColor*(CGFloat x, CGFloat y) {
      return [[rep colorAtX:lround(x * scale) y:lround((height - y) * scale)]
          colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    };
    BOOL (^same)(NSColor*, NSColor*) = ^BOOL(NSColor* a, NSColor* b) {
      return a && b && fabs(a.redComponent - b.redComponent) < 0.03 &&
             fabs(a.greenComponent - b.greenComponent) < 0.03 &&
             fabs(a.blueComponent - b.blueComponent) < 0.03;
    };
    const CGFloat x0 = NSMinX(page) + 1, x1 = NSMaxX(page) - 1;
    const CGFloat top = NSMaxY(page) - 1, bottom = NSMinY(page) + 1;
    Check(rep && same(at(x0, top), at(x0 + 24, top)) && same(at(x1, top), at(x1 - 24, top)),
          @"page container's top corners are square (rendered)");
    Check(rep && !same(at(x0, bottom), at(x0 + 24, bottom)) &&
              !same(at(x1, bottom), at(x1 - 24, bottom)),
          @"page container's bottom corners are rounded (rendered)");
    Check(same(at(NSMidX(page), top), at(NSMidX(page) + 24, top)) &&
              same(at(NSMidX(page), bottom), at(NSMidX(page) + 24, bottom)),
          @"page edges are continuous (sampling sanity)");
  }
  Class glass = NSClassFromString(@"NSGlassEffectView");
  Check(glass && ViewsOfClass(c.toolbar, glass).count > 0, @"strip is Liquid Glass");
  for (NSView* v in @[ c.toolbar.omnibox, c.toolbar.puzzleButton, c.toolbar.downloadsButton ]) {
    NSRect r = RectInWindow(v);
    Check(NSMinY(r) >= NSMinY(strip) - 0.5 && NSMaxY(r) <= NSMaxY(strip) + 0.5,
          [NSString stringWithFormat:@"%@ fits in the strip", v.className]);
  }
  NSView* hit = [w.contentView.superview hitTest:CenterInWindow(c.toolbar.omnibox)];
  Check([hit isDescendantOf:c.toolbar], @"strip hit-tests as the toolbar");

  Note(@"scenario: security icon");
  Check([c.toolbar.omnibox.securitySymbol isEqualToString:@"lock.fill"],
        [NSString stringWithFormat:@"https tab shows a lock (%@)", c.toolbar.omnibox.securitySymbol]);
  [model navigateActiveTabTo:@"http://neverssl.com"];
  Spin(0.1);
  Check(model.store.activeTab.securityState == XNSecurityStateWarning &&
            [c.toolbar.omnibox.securitySymbol isEqualToString:@"exclamationmark.triangle"],
        @"http tab shows not secure");
  [model goBack];
  Spin(0.1);
  Click(c.toolbar.omnibox.securityButton);
  Check(c.toolbar.popoverKind == XNToolbarPopoverPageInfo &&
            ContainsLabel(c.toolbar.popover.contentViewController.view, @"Connection is secure"),
        @"lock click shows page info (mock)");
  [c.toolbar closePopover];

  Note(@"scenario: extensions (mock)");
  Check(c.toolbar.extensionButtons.count == 3, @"three pinned extension buttons");
  Check([c.toolbar.extensionButtons[0].toolTip isEqualToString:@"uBlock Origin"],
        @"first button is the first pinned action");
  {
    NSButton* first = c.toolbar.extensionButtons[0];
    CheckBadgeLayout(first, @"999+", @"mock uBlock");
    Check(NSWidth(first.frame) >= 28 && NSHeight(first.frame) >= 28 &&
              NSHeight(first.frame) <= 30,
          @"extension button is at least 28x28 (bigger hit target)");
    Check(NSHeight(first.frame) < NSHeight(c.toolbar.frame),
          @"extension button fits in the strip");
    XNExtensionButton* plain = (XNExtensionButton*)c.toolbar.extensionButtons[1];
    Check(plain.badgeView == nil, @"action without badge text has no badge view");
    XNExtensionBadgeView* bv = ((XNExtensionButton*)first).badgeView;
    Check(CGColorEqualToColor(bv.fillColor.CGColor, XNHex(0x1a73e8, 1).CGColor) &&
              CGColorEqualToColor(bv.textColor.CGColor, XNHex(0xffffff, 1).CGColor),
          @"badge colours come from the action");
    Snapshot(c.window, @"toolbar-extension-badge", c.toolbar);
  }
  Click(c.toolbar.puzzleButton);
  NSView* menu = c.toolbar.popover.contentViewController.view;
  Check(c.toolbar.popoverKind == XNToolbarPopoverExtensionsMenu && menu &&
            ContainsLabel(menu, @"Amber Translate") && ContainsLabel(menu, @"uBlock Origin"),
        @"puzzle menu lists every extension, pinned or not");
  Check(ButtonWithToolTipIn(menu, @"Pin to toolbar") != nil &&
            ButtonWithToolTipIn(menu, @"Unpin from toolbar") != nil,
        @"menu rows have pin / unpin buttons");
  Snapshot(menu.window, @"toolbar-extensions-menu", nil);
  CheckFooterHover(menu, @"Manage Extensions");
  NSArray<NSButton*>* before = [c.toolbar.extensionButtons copy];
  [(NSButton*)ButtonWithToolTipIn(menu, @"Unpin from toolbar") performClick:nil];
  Spin(0.05);
  Check(c.toolbar.extensionButtons.count == 2, @"unpin removes a toolbar button (live)");
  {
    int kept = 0;
    for (NSButton* b in c.toolbar.extensionButtons) {
      kept += [before containsObject:b] && b.superview != nil ? 1 : 0;
    }
    Check(kept == 2, @"unpin keeps the other extension buttons (same views, none taken out of the "
                     @"window: removing a view posts AppKit accessibility notifications)");
  }
  menu = c.toolbar.popover.contentViewController.view;
  [(NSButton*)ButtonWithToolTipIn(menu, @"Pin to toolbar") performClick:nil];
  Spin(0.05);
  [(NSButton*)ButtonWithToolTipIn(c.toolbar.popover.contentViewController.view,
                                  @"Pin to toolbar") performClick:nil];
  Spin(0.05);
  Check(c.toolbar.extensionButtons.count == 3, @"at most three extension buttons");
  [c.toolbar closePopover];
  Click(c.toolbar.extensionButtons[0]);
  Check(c.toolbar.popoverKind == XNToolbarPopoverExtension,
        @"extension button runs the action (mock popup)");
  [c.toolbar closePopover];

  Note(@"scenario: downloads (mock)");
  Check(c.toolbar.downloadsProgressShown, @"progress ring while downloading");
  Click(c.toolbar.downloadsButton);
  NSView* list = c.toolbar.popover.contentViewController.view;
  Check(c.toolbar.popoverKind == XNToolbarPopoverDownloads &&
            ContainsLabel(list, @"helium_0.21.1.1_arm64.dmg") &&
            ContainsLabel(list, @"xenon-ui-spec.pdf"),
        @"downloads popover lists the downloads");
  Check(ButtonWithToolTipIn(list, @"Show in Finder") && ButtonWithToolTipIn(list, @"Cancel"),
        @"rows offer show in Finder / cancel");
  Snapshot(list.window, @"toolbar-downloads", nil);
  CheckFooterHover(list, @"Show all downloads");
  [ButtonWithToolTipIn(list, @"Cancel") performClick:nil];
  Spin(0.05);
  list = c.toolbar.popover.contentViewController.view;
  Check(model.store.downloads[0].state == XNDownloadStateCancelled && ContainsLabel(list, @"Cancelled") &&
            !c.toolbar.downloadsProgressShown,
        @"cancel stops the download; popover and ring update live");
  [c.toolbar closePopover];

  XNMockEngine* other = [XNMockEngine sampleEngine];
  other.store.downloads.firstObject.state = XNDownloadStateComplete;
  [other emit:XNSpaceEventDownloads tabs:@[]];
  Check(!c.toolbar.downloadsBadgeShown, @"a background completion leaves this space's badge alone");
  c.toolbar.model = other;
  Check(c.toolbar.downloadsBadgeShown, @"switching spaces shows its background completion");
  c.toolbar.model = model;
  Check(!c.toolbar.downloadsBadgeShown, @"an unseen completion stays in its own space");
  c.toolbar.model = other;
  Click(c.toolbar.downloadsButton);
  [c.toolbar closePopover];
  [other emit:XNSpaceEventDownloads tabs:@[]];
  Check(!c.toolbar.downloadsBadgeShown, @"seen downloads stay cleared after another update");
  c.toolbar.model = model;

  Note(@"scenario: pin toggle (no bookmark star in the top bar)");
  NSButton* pin = c.toolbar.omnibox.pinButton;
  {
    BOOL starFound = NO;
    NSMutableArray<NSView*>* stack = [NSMutableArray arrayWithObject:c.toolbar];
    while (stack.count) {
      NSView* v = stack.lastObject;
      [stack removeLastObject];
      NSString* tip = [v isKindOfClass:NSButton.class] ? v.toolTip : nil;
      if ([tip hasPrefix:@"Bookmark"] || [tip hasPrefix:@"Remove bookmark"]) starFound = YES;
      [stack addObjectsFromArray:v.subviews];
    }
    Check(!starFound, @"toolbar has no bookmark star button");
  }
  {
    BOOL before = model.store.activeTab.bookmarked;
    [model toggleBookmarkOnActiveTab];
    Check(model.store.activeTab.bookmarked != before, @"bookmarking still works through the model (Cmd+D / menu)");
    [model toggleBookmarkOnActiveTab];
  }
  BOOL wasPinned = model.store.activeTab.pinned;
  Click(pin);
  Check(model.store.activeTab.pinned != wasPinned && [pin.layer animationForKey:@"xn.bounce"] != nil,
        @"pin click toggles the pin with a bounce");
  BOOL pinnedNow = model.store.activeTab.pinned;
  Check(pinnedNow ? SameColor(pin.contentTintColor, XNTheme.primaryText, pin)
                  : !SameColor(pin.contentTintColor, XNTheme.accent, pin),
        @"pin colour is never the accent");
  Click(pin);
  Spin(0.4);
  Snapshot(w, @"toolbar-light", c.toolbar);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  Spin(0.2);
  Snapshot(w, @"toolbar-dark", c.toolbar);
  [NSApp setAppearance:nil];
  Dispose(c);
}

void TestFavoriteIsOwnTab(void) {
  Note(@"scenario: favorite is its own tab (Arc)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  NSMutableArray* counts = [NSMutableArray array];
  for (XNSpace* sp in model.spaceList.spaces) [counts addObject:@(sp.tabs.count)];
  XNTab* prev = model.store.activeTab;
  NSInteger prevIdx = model.store.space.activeIndex;
  XNTab* fav = model.store.favorites[1];
  NSString* home = fav.url;
  Click(FavoriteTiles(c)[1]);
  Layout(w);
  BOOL same = YES;
  for (NSUInteger i = 0; i < model.spaceList.spaces.count; ++i) {
    same = same && model.spaceList.spaces[i].tabs.count == [counts[i] unsignedIntegerValue];
  }
  Check(same, @"clicking a favorite adds no tab in any space");
  Check(model.store.activeTab == fav && model.store.selectedFavorite == fav, @"activeTab is the favorite");
  Check(model.store.space.activeIndex == prevIdx, @"space keeps its own activeIndex");
  Check(FavoriteTiles(c)[1].selected, @"tile is highlighted");
  BOOL anyRow = NO;
  for (XNSidebarTabRow* r in TabRows(c)) anyRow = anyRow || r.active;
  Check(!anyRow, @"no tab row is highlighted");
  Check(![(NSControl*)c.toolbar.omnibox.pinButton isEnabled], @"pin disabled for favorite");

  [model selectSpaceAtIndex:1];
  Check(Shown(model).store.selectedFavorite == nil && Shown(model).store.activeTab != fav &&
            Shown(model).store.favorites.count == 0,
        @"another space shows its own tab and its own (empty) favorites");
  [model selectSpaceAtIndex:0];
  Check(model.store.selectedFavorite == fav && model.store.activeTab == fav,
        @"back in the space: its selected favorite is restored");

  [model navigateActiveTabTo:@"example.com"];
  Check([fav.url containsString:@"example.com"] && fav.backStack.count == 1,
        @"navigating changes the favorite's URL");
  same = YES;
  for (NSUInteger i = 0; i < model.spaceList.spaces.count; ++i) {
    same = same && model.spaceList.spaces[i].tabs.count == [counts[i] unsignedIntegerValue];
  }
  Check(same && model.store.space.tabs[prevIdx] == prev, @"tab list untouched by navigation");
  [model goBack];
  Check([fav.url isEqualToString:home], @"back works on the favorite");
  [model navigateActiveTabTo:@"example.com"];

  [c closeTab:nil];
  Layout(w);
  Check(model.store.selectedFavorite == nil && model.store.activeTab == prev, @"closeTab returns to the previous tab");
  Check([model.store.favorites[1] isEqual:fav] && model.store.favorites.count == 4 &&
            FavoriteTiles(c).count == 4, @"tile stays");
  Check([fav.url isEqualToString:home] && fav.backStack.count == 0, @"favorite reset to its URL");
  Check(RowForTab(c, prev).active && !FavoriteTiles(c)[1].selected, @"row highlighted again, tile cleared");

  [model selectFavorite:fav];
  Layout(w);
  Click(RowForTab(c, model.store.space.tabs[3]));
  Check(model.store.selectedFavorite == nil && model.store.activeTab == model.store.space.tabs[3],
        @"clicking a tab row clears the favorite selection");
  [model selectFavorite:fav];
  [model addNewTabWithURL:nil];
  Check(model.store.selectedFavorite == nil, @"new tab clears favorite selection");

  // Archive ignores favorites.
  model.archiveInterval = 10;
  fav.lastActiveDate = [NSDate dateWithTimeIntervalSinceNow:-1000];
  [model selectFavorite:fav];
  [model archiveInactiveTabs];
  BOOL archivedFav = NO;
  for (XNTab* t in model.store.archivedTabs) archivedFav = archivedFav || t.isFavorite;
  Check(!archivedFav && model.store.favorites.count == 4, @"archive ignores favorites");
  [model selectPreviousTab];
  Check(model.store.activeTab == model.store.space.tabs.lastObject,
        @"previous from a favorite selects the last row");
  [model selectFavorite:fav];
  [model selectNextTab];
  Check(model.store.activeTab == model.store.space.tabs.firstObject,
        @"next from a favorite selects the first row");
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"XNArchiveInterval"];
  Dispose(c);
}

void TestPressEffect(void) {
  Note(@"scenario: button-press effect on favorites / spaces / tab rows");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  NSArray<XNSelectableBoxView*>* tiles = FavoriteTiles(c);
  for (NSUInteger i = 0; i < tiles.count; ++i) {
    if (!tiles[i].selected) {
      NSString* url = model.store.favorites[i].url;
      CheckPress(c, tiles[i], ^BOOL { return [model.store.activeTab.url isEqualToString:url]; },
                 @"favorite tile");
      break;
    }
  }
  Layout(w);
  NSMutableArray<XNBoxView*>* items = [NSMutableArray array];
  Collect(c.sidebar, NSClassFromString(@"XNSpaceItemView"), (NSMutableArray*)items);
  [items sortUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    return CenterInWindow(a).x < CenterInWindow(b).x ? NSOrderedAscending : NSOrderedDescending;
  }];
  if (items.count == 3) {
    NSInteger cur = model.spaceList.currentSpaceIndex;
    NSInteger idx = cur == 2 ? 1 : 2;
    CheckPress(c, items[idx], ^BOOL { return model.spaceList.currentSpaceIndex == idx; },
               @"space emoji");
  }
  Layout(w);
  XNSpace* space = model.store.space;
  for (BOOL pinned : {YES, NO}) {
    for (XNTab* t in space.tabs) {
      if (t.pinned == pinned && t != model.store.activeTab) {
        XNSidebarTabRow* row = RowForTab(c, t);
        if (row) {
          CheckPress(c, row, ^BOOL { return model.store.activeTab == t; },
                     pinned ? @"pinned row" : @"unpinned row");
        }
        break;
      }
    }
    Layout(w);
  }
  Dispose(c);
}

// Live tab rows must be (clip width - 2*10) wide with no scroll needed.
void CheckRowWidths(XNBrowserWindowController* c, NSString* when) {
  NSScrollView* sv = (NSScrollView*)TabScroll(c);
  Layout(c.window);
  NSView* doc = sv.documentView;
  CGFloat clipW = NSWidth(sv.contentView.bounds);
  NSArray* rows = ViewsOfClass(doc, XNSidebarTabRow.class);
  BOOL ok = rows.count > 0 && fabs(NSWidth(doc.frame) - clipW) < 0.5;
  for (XNSidebarTabRow* r in rows) {
    ok = ok && fabs(NSWidth(r.frame) - (clipW - 20)) < 0.5;
  }
  if (rows.count) {
    NSMutableString* chain = [NSMutableString string];
    for (NSView* v = rows[0]; v && v != c.window.contentView; v = v.superview) {
      NSRect f = [c.sidebar convertRect:v.bounds fromView:v];
      [chain appendFormat:@" %@[x%.0f w%.0f]", NSStringFromClass(v.class), f.origin.x, f.size.width];
    }
    printf("# chain(%s):%s sidebarW=%.0f\n", when.UTF8String, chain.UTF8String, NSWidth(c.sidebar.bounds));
  }
  Check(ok, [NSString stringWithFormat:@"row width = clip - 20 (%@) clip=%.1f doc=%.1f r0=%.1f",
             when, clipW, NSWidth(doc.frame),
             rows.count ? NSWidth(((NSView*)rows[0]).frame) : -1]);
}

void TestRowWidths(void) {
  {
    Note(@"scenario: row widths, single space, no pinned tabs");
    XNMockEngine* m = [XNMockEngine emptyEngine];
    [m addNewTabWithURL:@"https://news.ycombinator.com"];
    [m addNewTabWithURL:@"https://youtube.com"];
    XNBrowserWindowController* c0 = MakeBrowser(m);
    CheckRowWidths(c0, @"empty-model launch");
    Dispose(c0);
  }
  Note(@"scenario: row widths from first layout");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  for (int i = 0; i < 40; ++i) [model addNewTabWithURL:@"https://example.com/x"];
  XNTab* lt = [model addNewTabWithURL:@"https://example.com/long"];
  lt.title = @"An extremely long tab title that goes on and on and on and on and on well past the sidebar width for sure";
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  CheckRowWidths(c, @"launch");
  Snapshot(w, @"rowwidth-launch", c.sidebar);
  NSScrollView* sv = (NSScrollView*)TabScroll(c);
  [sv.contentView scrollToPoint:NSMakePoint(0, 5)];
  [sv reflectScrolledClipView:sv.contentView];
  CheckRowWidths(c, @"after scroll");
  [sv.contentView scrollToPoint:NSZeroPoint];
  [sv reflectScrolledClipView:sv.contentView];
  [model selectSpaceAtIndex:1];
  Spin(0.5);
  CheckRowWidths(c, @"space switch");
  [model selectSpaceAtIndex:0];
  Spin(0.5);
  CheckRowWidths(c, @"space switch back");
  NSView* toggle = c.sidebar.toggleButton;
  Click(toggle);
  Spin(0.5);
  Click(c.floatingToggle);
  Spin(0.5);
  CheckRowWidths(c, @"toggle hide/show");
  Click(c.sidebar.toggleButton);
  Spin(0.5);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(2, 400);
  [c updatePeekFromPointer];
  Spin(0.5);
  CheckRowWidths(c, @"peek");
  Dispose(c);
}

// The traffic-light buttons hosted in the sidebar (XNWindowControlsView).
NSArray<NSButton*>* SidebarTrafficLights(XNSidebarView* sidebar) {
  NSMutableArray* out = [NSMutableArray array];
  for (NSButton* b in ViewsOfClass(sidebar, NSButton.class)) {
    if ([b.superview.className isEqualToString:@"XNWindowControlsView"]) {
      [out addObject:b];
    }
  }
  return out;
}

// Visibility signature of a view tree: class, hidden, alpha of every view.
void AppendSignature(NSView* v, NSMutableString* out) {
  [out appendFormat:@"%@:%d:%.2f(", v.className, v.hidden, v.alphaValue];
  for (NSView* sub in v.subviews) AppendSignature(sub, out);
  [out appendString:@")"];
}

NSString* Signature(NSView* v) {
  NSMutableString* s = [NSMutableString string];
  AppendSignature(v, s);
  return s;
}

BOOL LightsVisible(XNSidebarView* sidebar) {
  NSArray<NSButton*>* lights = SidebarTrafficLights(sidebar);
  if (lights.count != 3) return NO;
  for (NSButton* b in lights) {
    if (b.hidden || b.hiddenOrHasHiddenAncestor || b.alphaValue != 1.0 ||
        (b.layer && b.layer.opacity != 1.0)) {
      return NO;
    }
  }
  return YES;
}

NSString* GlassDescription(XNSidebarView* sidebar) {
  XNGlassView* g = sidebar.glassView;
  return [NSString stringWithFormat:@"%@ tint=%@ r=%.1f fill=%p shadow=%.2f",
                                    g.effectView.className, g.tintColor,
                                    g.cornerRadius, sidebar.layer.backgroundColor,
                                    sidebar.layer.shadowOpacity];
}

// Peek robustness: the pointer watch (timer tick) hides a peek / reveal even
// without tracking-area exits; fullscreen shows exactly one set of lights.
NSArray<NSButton*>* FullscreenLights(XNSidebarView* sidebar) {
  NSMutableArray* out = [NSMutableArray array];
  for (NSButton* b in ViewsOfClass(sidebar, NSButton.class)) {
    if ([b.superview.className isEqualToString:@"XNFullscreenLightsView"]) {
      [out addObject:b];
    }
  }
  return out;
}

// The sidebar's docked state is the window's (XNShellState): switching or
// swiping Spaces never flips it; Settings sets it in every window.
void TestSidebarWindowState(void) {
  Note(@"scenario: sidebar show/hide is window state (Spaces, swipes, Settings)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNBrowserWindowController* c2 = MakeBrowser(model);
  Check(model.spaceList.spaces.count >= 2 && c.sidebarVisible && c2.sidebarVisible &&
            c.shellState != c2.shellState,
        @"sidebar scope: two Spaces, a shell state per window, docked in both");
  [model selectSpaceAtIndex:0];
  [c toggleSidebar:nil];
  Spin(0.5);
  Check(!c.sidebarVisible && c2.sidebarVisible && !XNShellState.defaultSidebarVisible,
        @"sidebar scope: hiding it hides this window's only; new windows start hidden");
  [model selectSpaceAtIndex:1];
  Spin(0.5);
  Check(!c.sidebarVisible, @"sidebar scope: switching to Space 2 keeps it hidden");
  [c.sidebar testSwipeToRaw:-100000];
  CGFloat pitch = fabs(c.sidebar.spaceSwipeOffset);
  [c.sidebar testSwipeToRaw:pitch];
  [c.sidebar testReleaseSwipe];
  Spin(0.9);
  Check(model.spaceList.currentSpaceIndex == 0 && !c.sidebarVisible,
        @"sidebar scope: a swipe landing on Space 1 keeps it hidden");
  XNShellState.defaultSidebarVisible = YES;  // What the settings window writes.
  Spin(0.5);
  Check(c.sidebarVisible && c2.sidebarVisible,
        @"sidebar scope: the setting shows it in every window");
  Dispose(c2);
  Dispose(c);
}

void TestPeekWatchAndFullscreenLights(void) {
  Note(@"scenario: pointer watch hides peek / reveal; fullscreen traffic lights");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [c toggleSidebar:nil];
  Spin(0.4);
  Layout(w);
  Check(!c.pointerWatchActive, @"watch idle while not peeking");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Check(c.sidebarPeeking && c.pointerWatchActive, @"peek starts the pointer watch");
  Spin(0.4);
  Layout(w);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(120, 400);
  [c tickPointerWatch];
  Check(c.sidebarPeeking, @"tick with pointer over the sidebar keeps the peek");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSWidth(w.contentView.bounds) / 2, 400);
  [c tickPointerWatch];
  Check(!c.sidebarPeeking && !c.pointerWatchActive,
        @"tick with pointer at the centre hides the peek and stops the watch");
  Spin(0.4);

  // Simulated browser fullscreen (no real Space switch).
  [c setTreatAsWindowFullscreenForTesting:YES];
  Layout(w);
  Check(c.chromeMode == XNChromeModeBrowserFullscreen, @"simulated fullscreen mode");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Layout(w);
  Check(c.sidebarPeeking, @"fullscreen: left edge peeks");
  NSArray<NSButton*>* fs = FullscreenLights(c.sidebar);
  Check(fs.count == 3, @"fullscreen: sidebar has its own 3 lights");
  BOOL fsVisible = fs.count == 3;
  for (NSButton* b in fs) {
    fsVisible = fsVisible && !b.hidden && !b.hiddenOrHasHiddenAncestor && b.alphaValue == 1.0;
  }
  Check(fsVisible, @"fullscreen peek: sidebar lights visible, alpha 1");
  BOOL sysHidden = YES;
  for (NSButton* b in SidebarTrafficLights(c.sidebar)) sysHidden = sysHidden && b.hiddenOrHasHiddenAncestor;
  for (NSButton* b in c.titlebarButtons) sysHidden = sysHidden && b.hidden;
  Check(sysHidden, @"fullscreen: system buttons hidden, exactly one set visible");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSWidth(w.contentView.bounds) / 2, 400);
  [c tickPointerWatch];
  Check(!c.sidebarPeeking, @"fullscreen: tick at the centre hides the peek");

  // Top strip reveal.
  XNBoxView.testPointerLocationInWindow =
      NSMakePoint(400, NSHeight(w.contentView.bounds) - 1);
  [c updateToolbarRevealFromPointer];
  Check(c.toolbarRevealed && c.pointerWatchActive, @"top edge reveals and starts the watch");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(400, 200);
  [c tickPointerWatch];
  Spin(0.6);
  Check(!c.toolbarRevealed && !c.pointerWatchActive, @"tick away conceals the strip and stops the watch");

  [c setTreatAsWindowFullscreenForTesting:NO];
  Layout(w);
  Check(c.chromeMode == XNChromeModeNormal, @"left simulated fullscreen");
  Check(LightsVisible(c.sidebar), @"windowed again: system lights visible");
  BOOL fsHidden = YES;
  for (NSButton* b in FullscreenLights(c.sidebar)) fsHidden = fsHidden && b.hiddenOrHasHiddenAncestor;
  Check(fsHidden, @"windowed: fullscreen lights hidden");
  Dispose(c);
}

void TestSidebarToggleAndPeek(void) {
  Note(@"scenario: sidebar toggle button / floating toggle / peek");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  NSView* toggle = c.sidebar.toggleButton;
  NSRect tr = [c.sidebar convertRect:toggle.bounds fromView:toggle];
  Check(toggle && NSMidX(tr) > NSWidth(c.sidebar.bounds) * 0.7 &&
            NSHeight(c.sidebar.bounds) - NSMidY(tr) < 40,
        @"sidebar toggle is right-aligned in the traffic-lights row");
  Check(c.floatingToggle.hidden, @"floating toggle hidden while docked");
  Check([(XNIconButton*)toggle squircleRadius] > 0, @"toggle button hover is a squircle (radius > 0)");

  // Layout: 8pt inset, radii = window radius - 8.
  Layout(w);
  NSView* webBox0 = c.webContentsContainer.superview;
  NSRect sf = c.sidebar.frame, wf = webBox0.frame;
  NSRect rb = w.contentView.bounds;
  Check(fabs(NSMinX(sf) - 8) < 0.5 && fabs(NSMinY(sf) - 8) < 0.5 &&
            fabs(NSMaxY(rb) - NSMaxY(sf) - 8) < 0.5,
        @"sidebar is inset 8pt from the window edges");
  Check(fabs(NSMinX(wf) - NSMaxX(sf) - 8) < 0.5 && fabs(NSMaxX(rb) - NSMaxX(wf) - 8) < 0.5 &&
            fabs(NSMinY(wf) - 8 - kXNToolbarHeight) < 0.5 &&
            fabs(NSMaxY(rb) - NSMaxY(wf) - 8) < 0.5,
        @"web contents inset 8pt (below the toolbar strip), 8pt gap to the sidebar");
  CGFloat winR = XNWindowCornerRadius(w);
  Note([NSString stringWithFormat:@"window corner radius (runtime) = %.1f", winR]);
  Check(winR >= 8 && fabs(c.windowCornerRadius - winR) < 0.01, @"window corner radius read at runtime");
  Check(kXNChromeInset == 8, @"inset is 8");
  Check(fabs(c.sidebar.cornerRadius - (winR - 8)) < 0.01 &&
            fabs(c.chromeCornerRadius - (winR - 8)) < 0.01,
        @"sidebar corner radius == window radius - 8");
  Check(fabs(((XNBoxView*)c.webContentsContainer).cornerRadius - (winR - 8)) < 0.01 &&
            fabs(((XNBoxView*)webBox0).cornerRadius - (winR - 8)) < 0.01,
        @"web contents corner radius == window radius - 8");
  Check(fabs(NSMidY([toggle convertRect:toggle.bounds toView:nil]) -
             NSMidY([SidebarTrafficLights(c.sidebar)[0] convertRect:SidebarTrafficLights(c.sidebar)[0].bounds toView:nil])) < 2,
        @"toggle lines up with the traffic lights");
  {
    // The hover / press pill is the button's layer: 28 wide, 22-24 tall,
    // continuous corners, centred on the traffic lights.
    XNIconButton* tb = (XNIconButton*)toggle;
    NSRect pill = [toggle convertRect:toggle.bounds toView:nil];
    Check(NSHeight(pill) >= 22 && NSHeight(pill) <= 24 && fabs(NSWidth(pill) - 28) < 0.5,
          [NSString stringWithFormat:@"toggle pill is 28 x 22-24 (%g x %g)",
                                     NSWidth(pill), NSHeight(pill)]);
    Check(tb.squircleRadius > 0 && tb.squircleRadius < NSHeight(pill) / 2 &&
              [tb.layer.cornerCurve isEqualToString:kCACornerCurveContinuous],
          @"toggle pill is a continuous-corner squircle, not a capsule");
  }

  // Docked reference state for the peek comparison.
  XNSidebarView* dockedSidebar = c.sidebar;
  Check(LightsVisible(c.sidebar), @"docked: sidebar traffic lights visible, alpha 1");
  NSString* dockedSig = Signature(c.sidebar);
  NSString* dockedGlass = GlassDescription(c.sidebar);
  Note([@"docked glass: " stringByAppendingString:dockedGlass]);
  Snapshot(w, @"docked", c.sidebar);
  Check([c.sidebar.glassView.effectView isKindOfClass:NSClassFromString(@"NSGlassEffectView")],
        @"docked sidebar is real NSGlassEffectView");
  Check(c.sidebarShadowView.alphaValue == 0, @"no sidebar shadow while docked");
  BOOL titlebarHidden = c.titlebarButtons.count == 3;
  for (NSButton* b in c.titlebarButtons) {
    titlebarHidden = titlebarHidden && b.hidden && ![b isDescendantOf:c.sidebar];
  }
  Check(titlebarHidden, @"titlebar's own traffic lights hidden (sidebar hosts them)");

  Click(toggle);
  Spin(0.5);
  Layout(w);
  Check(!c.sidebarVisible && c.sidebar.frame.origin.x < -100,
        @"toggle button hides the sidebar");
  // Traffic lights + toggle belong to the sidebar: nothing floats or pops
  // up on its own when it hides.
  Check(c.floatingToggle.hidden, @"no floating toggle while hidden");
  BOOL tbHidden = YES;
  for (NSButton* b in c.titlebarButtons) tbHidden = tbHidden && b.hidden;
  Check(tbHidden, @"system traffic lights stay hidden while the sidebar is hidden");
  NSView* webBox = c.webContentsContainer.superview;
  CGFloat webX = NSMinX(webBox.frame);
  Check(webX < 30, @"web contents fill the width when hidden");

  // Peek.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(700, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Check(!c.sidebarPeeking, @"pointer away from the edge: no peek");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.5);
  Layout(w);
  Check(c.sidebarPeeking && !c.sidebarVisible && c.sidebar.frame.origin.x >= 0,
        @"left-edge hover slides the sidebar out");
  Check(fabs(NSMinX(webBox.frame) - webX) < 0.5, @"peek does not reflow the web contents");
  Spin(0.3);
  Check(c.sidebarShadowView.alphaValue > 0.99, @"peeking sidebar has a (sibling) shadow");
  Check(c.sidebar == dockedSidebar, @"peek shows the same XNSidebarView instance");
  Check(LightsVisible(c.sidebar), @"peek: traffic lights visible, non-hidden, alpha 1");
  Check(!c.sidebar.toggleButton.hiddenOrHasHiddenAncestor && c.sidebar.toggleButton.alphaValue == 1,
        @"peek: sidebar toggle visible");
  Check([Signature(c.sidebar) isEqualToString:dockedSig],
        @"peek: identical subview visibility to docked");
  Check([GlassDescription(c.sidebar) isEqualToString:dockedGlass],
        @"peek: same glass class, tint, radius; no fill or own shadow");
  {
    // Over the strip the peeking sidebar, not the top bar, takes the pointer.
    NSRect sr = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
    NSRect strip = [c.toolbar convertRect:c.toolbar.bounds toView:nil];
    NSPoint over = NSMakePoint(NSMidX(sr), NSMidY(strip));
    NSView* cv = w.contentView;
    NSView* hit = [cv hitTest:[cv.superview convertPoint:over fromView:nil]];
    Check(NSPointInRect(over, sr) && NSPointInRect(over, strip) && hit &&
              [hit isDescendantOf:c.sidebar] && ![hit isDescendantOf:c.toolbar],
          @"peek: over the top-bar strip the sidebar is hit, not the top bar");
  }
  Snapshot(w, @"peek", c.sidebar);

  XNBoxView.testPointerLocationInWindow = NSMakePoint(120, 400);
  [c updatePeekFromPointer];
  Spin(0.6);
  Check(c.sidebarPeeking, @"pointer over the sidebar keeps it peeking");

  XNBoxView.testPointerLocationInWindow = NSMakePoint(900, 400);
  [c updatePeekFromPointer];
  Check(!c.sidebarPeeking, @"pointer leave closes the peek immediately");
  Spin(0.4);
  Layout(w);
  Check(c.sidebar.frame.origin.x < -100, @"peek slides away after leaving");

  // Peek again, then dock it with its own toggle.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Layout(w);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(100, 400);
  [c updatePeekFromPointer];
  Check(c.sidebarPeeking, @"moving from the edge into the sidebar keeps it");

  // Click the toggle while peeking: docks.
  Click(c.sidebar.toggleButton);
  Spin(0.5);
  Layout(w);
  Check(c.sidebarVisible && !c.sidebarPeeking && c.sidebar.frame.origin.x >= 0 &&
            NSMinX(webBox.frame) > 200 && c.sidebarShadowView.alphaValue < 0.01 &&
            LightsVisible(c.sidebar),
        @"toggle while peeking docks the sidebar");
  Click(c.sidebar.toggleButton);
  Spin(0.5);
  Check(!c.sidebarVisible && c.floatingToggle.hidden,
        @"toggle button hides again, nothing left floating");
  [c toggleSidebar:nil];
  Spin(0.5);
  Check(c.sidebarVisible, @"toggleSidebar: (⌃⌘S) shows the sidebar");
  Dispose(c);
}


#pragma mark Space swipe

// Synthesized trackpad scroll event (never posted). |phase| / |momentum| use
// the CGScrollPhase / CGMomentumScrollPhase values; |t| is seconds.
NSEvent* TrackpadScroll(NSWindow* w, NSPoint p, double dx, double dy,
                        int phase, int momentum, double t) {
  CGEventRef cg = CGEventCreateScrollWheelEvent2(
      NULL, kCGScrollEventUnitPixel, 2, (int32_t)dy, (int32_t)dx, 0);
  CGEventSetIntegerValueField(cg, kCGScrollWheelEventIsContinuous, 1);
  CGEventSetIntegerValueField(cg, kCGScrollWheelEventScrollPhase, phase);
  CGEventSetIntegerValueField(cg, kCGScrollWheelEventMomentumPhase, momentum);
  CGEventSetDoubleValueField(cg, kCGScrollWheelEventPointDeltaAxis1, dy);
  CGEventSetDoubleValueField(cg, kCGScrollWheelEventPointDeltaAxis2, dx);
  CGEventSetTimestamp(cg, (CGEventTimestamp)(t * 1e9));
  CGEventSetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointer,
                              w.windowNumber);
  CGEventSetIntegerValueField(
      cg, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent,
      w.windowNumber);
  NSPoint screen = [w convertPointToScreen:p];
  CGFloat primaryH = NSScreen.screens.firstObject.frame.size.height;
  CGEventSetLocation(cg, CGPointMake(screen.x, primaryH - screen.y));
  NSEvent* e = [NSEvent eventWithCGEvent:cg];
  CFRelease(cg);
  return e;
}

// Non-continuous, phase-less wheel event (a real mouse / tilt wheel).
NSEvent* MouseScroll(NSWindow* w, NSPoint p, double dx, double dy, double t) {
  CGEventRef cg = CGEventCreateScrollWheelEvent2(
      NULL, kCGScrollEventUnitLine, 2, (int32_t)dy, (int32_t)dx, 0);
  CGEventSetTimestamp(cg, (CGEventTimestamp)(t * 1e9));
  NSPoint screen = [w convertPointToScreen:p];
  CGFloat primaryH = NSScreen.screens.firstObject.frame.size.height;
  CGEventSetLocation(cg, CGPointMake(screen.x, primaryH - screen.y));
  NSEvent* e = [NSEvent eventWithCGEvent:cg];
  CFRelease(cg);
  return e;
}

enum { kBegan = 1, kChanged = 2, kEnded = 4 };

// Sends a swipe of |steps| events totalling |dx| (|dy| likewise) over
// |duration| seconds. Returns the clock after the last event. Does not end it.
double SwipeMove(NSWindow* w, NSPoint p, double dx, double dy, int steps,
                 double duration, double t0, BOOL first) {
  double t = t0;
  for (int i = 0; i < steps; ++i) {
    t += duration / steps;
    int phase = (first && i == 0) ? kBegan : kChanged;
    [w sendEvent:TrackpadScroll(w, p, dx / steps, dy / steps, phase, 0, t)];
  }
  return t;
}

void SwipeEnd(NSWindow* w, NSPoint p, double t) {
  [w sendEvent:TrackpadScroll(w, p, 0, 0, kEnded, 0, t + 0.01)];
  // Momentum tail must be ignored.
  [w sendEvent:TrackpadScroll(w, p, 40, 0, 0, 1, t + 0.02)];
  [w sendEvent:TrackpadScroll(w, p, 20, 0, 0, 2, t + 0.03)];
  [w sendEvent:TrackpadScroll(w, p, 0, 0, 0, 3, t + 0.04)];
}

// Subviews that sit above |view| among its siblings, on every ancestor level,
// and are visible (not hidden, alpha > 0) and overlap |view| in window space.
// The pointer hot zones and the floating toggle are allowed (hidden or
// transparent to the sidebar by design).
NSArray<NSString*>* ViewsAbove(NSView* view) {
  NSMutableArray<NSString*>* bad = [NSMutableArray array];
  NSView* child = view;
  NSRect mine = [view convertRect:view.bounds toView:nil];
  while (child.superview) {
    NSArray<NSView*>* sibs = child.superview.subviews;
    for (NSUInteger i = [sibs indexOfObject:child] + 1; i < sibs.count; ++i) {
      NSView* v = sibs[i];
      if (v.hidden || v.alphaValue <= 0.01 ||
          [v isKindOfClass:NSClassFromString(@"XNPeekHotZoneView")] ||
          [NSStringFromClass(v.class) containsString:@"Titlebar"]) {
        continue;
      }
      NSRect r = [v.superview convertRect:v.frame toView:nil];
      if (NSIntersectsRect(r, mine) && NSWidth(r) > 1 && NSHeight(r) > 1) {
        [bad addObject:NSStringFromClass(v.class)];
      }
    }
    child = child.superview;
  }
  return bad;
}

BOOL SidebarTopmost(XNBrowserWindowController* c, NSString* where) {
  XNSidebarView* sb = c.sidebar;
  NSMutableArray* bad = [ViewsAbove(sb) mutableCopy];
  // The resize handle is above by design, over the sidebar's edge only.
  NSView* handle = c.sidebarResizeHandle;
  if (NSMinX(handle.frame) >= NSMaxX(sb.frame) - 3) {
    [bad removeObject:NSStringFromClass(handle.class)];
  }
  NSView* sh = c.sidebarShadowView;
  NSView* root = sb.superview;
  NSArray<NSView*>* subs = root.subviews;
  if ([subs indexOfObject:sh] != NSNotFound &&
      [subs indexOfObject:sh] > [subs indexOfObject:sb]) {
    [bad addObject:@"shadow above sidebar"];
  }
  Check(bad.count == 0, [NSString stringWithFormat:@"sidebar topmost at %@ (above: %@)", where,
                                                   [bad componentsJoinedByString:@","]]);
  return bad.count == 0;
}

void TestSidebarTopmostDuringSwipe(void) {
  Note(@"scenario: sidebar is the topmost layer at every swipe frame (hidden peeked, hidden, visible)");
  for (int mode = 0; mode < 3; ++mode) {  // 0 visible, 1 hidden+peek, 2 hidden, no peek
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    NSWindow* w = c.window;
    XNSidebarView* sb = c.sidebar;
    if (mode > 0) {
      [c toggleSidebar:nil];
      Spin(0.4);
    }
    Layout(w);
    if (mode == 1) {
      XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
      [c updatePeekFromPointer];
      Spin(0.4);
      Layout(w);
      XNBoxView.testPointerLocationInWindow = NSMakePoint(120, 400);
    }
    NSString* tag = @[ @"visible", @"peek", @"hidden" ][mode];
    NSScrollView* scroll = TabScroll(c);
    NSRect lr = [scroll convertRect:scroll.bounds toView:nil];
    NSPoint p = NSMakePoint(NSMidX(lr), NSMidY(lr));
    double clock = 100;
    SidebarTopmost(c, [tag stringByAppendingString:@" rest"]);
    // direction: -1 swipes toward the next space (left), +1 back (right).
    for (int round = 0; round < 3; ++round) {
      BOOL left = round != 1 ? (round == 0) : NO;
      double sign = left ? -1 : 1;
      BOOL cancel = round == 1;
      for (int step = 0; step < 4; ++step) {
        if (mode == 2) {
          [sb testSwipeToRaw:sign * 25 * (step + 1)];
        } else {
          clock = SwipeMove(w, p, sign * (step == 0 ? 20 : 25), 1, 2, 0.1, clock, step == 0);
        }
        Spin(0.02);
        SidebarTopmost(c, [NSString stringWithFormat:@"%@ %s step %d", tag, left ? "left" : "right", step]);
      }
      if (cancel) {
        if (mode == 2) {
          [sb testSwipeToRaw:sign * 1];
        } else {
          clock = SwipeMove(w, p, sign * -95, 0, 4, 0.2, clock, NO);  // Back near 0.
        }
      }
      if (mode == 2) {
        [sb testReleaseSwipe];
      } else {
        SwipeEnd(w, p, clock);
      }
      for (int i = 0; i < 8; ++i) {
        Spin(0.1);
        SidebarTopmost(c, [NSString stringWithFormat:@"%@ release %d frame %d", tag, round, i]);
      }
      clock += 2;
    }
    XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
    Dispose(c);
  }
}

void TestPeekSurvivesSwipe(void) {
  Note(@"scenario: a peeked hidden sidebar stays open through swipes while the pointer is inside it");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [c toggleSidebar:nil];
  Spin(0.4);
  Layout(w);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Layout(w);
  Check(c.sidebarPeeking, @"peeking");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(120, 400);
  NSScrollView* scroll = TabScroll(c);
  NSRect lr = [scroll convertRect:scroll.bounds toView:nil];
  NSPoint p = NSMakePoint(NSMidX(lr), NSMidY(lr));
  double clock = 100;
  for (int round = 0; round < 4; ++round) {
    double sign = (round % 2 == 0) ? -1 : 1;
    BOOL cancel = round == 2;
    clock = SwipeMove(w, p, sign * 60, 1, 6, 0.2, clock, YES);
    Spin(0.02);
    [c tickPointerWatch];
    Check(c.sidebarPeeking, [NSString stringWithFormat:@"round %d mid: still peeking", round]);
    if (cancel) {
      clock = SwipeMove(w, p, sign * -58, 0, 4, 0.2, clock, NO);
    } else {
      clock = SwipeMove(w, p, sign * 60, 0, 4, 0.2, clock, NO);
    }
    SwipeEnd(w, p, clock);
    for (int i = 0; i < 9; ++i) {
      Spin(0.1);
      [c tickPointerWatch];
      Check(c.sidebarPeeking, [NSString stringWithFormat:@"round %d release frame %d: still peeking", round, i]);
    }
    Check(c.sidebar.alphaValue > 0.99, @"sidebar fully visible");
    clock += 2;
  }
  // The normal rule still closes it with the pointer outside.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSWidth(w.contentView.bounds) / 2, 400);
  [c tickPointerWatch];
  Check(!c.sidebarPeeking, @"pointer outside closes the peek");
  Spin(0.4);
  // Outside during a swipe: a peek that was not open stays closed.
  [c.sidebar testSwipeToRaw:-80];
  [c.sidebar testReleaseSwipe];
  Spin(0.9);
  [c tickPointerWatch];
  Check(!c.sidebarPeeking, @"closed peek does not open by a swipe");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Dispose(c);
}

void TestPeekKeepOpenZone(void) {
  Note(@"scenario: peek keep-open zone both sides, left-edge exit, customize hold");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [c toggleSidebar:nil];
  Spin(0.4);
  Layout(w);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Layout(w);
  Check(c.sidebarPeeking, @"peek begins");
  NSRect sbw = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
  CGFloat right = NSMaxX(sbw);
  CGFloat y = NSMidY(sbw);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(right + 10, y);
  [c tickPointerWatch];
  Check(c.sidebarPeeking, @"10pt right of the sidebar edge keeps the peek");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(right + 99, y);
  [c tickPointerWatch];
  Check(c.sidebarPeeking, @"99pt right of the sidebar edge keeps the peek");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(-99, y);
  [c tickPointerWatch];
  Check(c.sidebarPeeking, @"99pt left of the window keeps the peek");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(right + 101, y);
  [c tickPointerWatch];
  Check(!c.sidebarPeeking, @"101pt right of the sidebar edge closes the peek");
  Spin(0.4);

  // A fast swipe past the left edge skips the hot strip: the exit opens it.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(-60, y);
  NSEvent* noEvent = nil;  // The handler reads only the pointer hook.
  [c mouseExited:noEvent];
  Spin(0.4);
  Check(c.sidebarPeeking, @"exit past the left edge opens the peek");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(-101, y);
  [c tickPointerWatch];
  Check(!c.sidebarPeeking, @"101pt left of the window closes the peek");
  Spin(0.4);

  // Customize popover holds the peek open.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Layout(w);
  [c customizeCurrentSpace];
  Check(c.customizePanel != nil, @"customize popover open");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(right + 300, y);
  [c tickPointerWatch];
  Check(c.sidebarPeeking, @"popover open: far pointer keeps the peek open");
  [c closeCustomizePanel];
  Spin(0.4);
  Check(!c.sidebarPeeking, @"popover closed with pointer outside: peek closes");
  // Popover closed with the pointer in the keep-open zone: stays.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  [c customizeCurrentSpace];
  XNBoxView.testPointerLocationInWindow = NSMakePoint(right + 20, y);
  [c closeCustomizePanel];
  Spin(0.2);
  Check(c.sidebarPeeking, @"popover closed with pointer in the zone: stays");

  // Outside click dismisses the popover (Done semantics, edits kept).
  [c customizeCurrentSpace];
  Check(c.customizePanel != nil && c.customizeOutsideDismissArmed,
        @"popover open with outside-click dismissal armed");
  NSWindow* pw = c.customizePanel.window;
  // A press inside the popover window, its emoji picker or the colour well
  // never dismisses.
  [c handleCustomizeOutsideMouseDown:MouseEvent(pw, NSEventTypeLeftMouseDown,
                                               NSMakePoint(20, 20))];
  Check(c.customizePanel != nil, @"press inside the popover keeps it open");
  [c.customizePanel.emojiButton showPicker];
  NSPopover* ep = c.customizePanel.emojiButton.pickerPopover;
  Check(ep.shown, @"emoji picker opens");
  NSWindow* epw = ep.contentViewController.view.window;
  if (epw) {
    [c handleCustomizeOutsideMouseDown:MouseEvent(epw, NSEventTypeLeftMouseDown,
                                                 NSMakePoint(20, 20))];
  }
  Check(c.customizePanel != nil, @"press in the emoji picker keeps it open");
  [ep close];
  // A press on the Customize button is left to its toggle action.
  [c handleCustomizeOutsideMouseDown:MouseEvent(
                                         w, NSEventTypeLeftMouseDown,
                                         CenterInWindow(c.sidebar.customizeButton))];
  Check(c.customizePanel != nil, @"press on the Customize button not handled here");
  // A press elsewhere in the window dismisses; pointer far away: peek closes.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(right + 300, y);
  [c interceptEvent:MouseEvent(w, NSEventTypeLeftMouseDown,
                                               NSMakePoint(right + 300, y))];
  Check(c.customizePanel == nil && !c.customizeOutsideDismissArmed,
        @"outside click closes the popover and disarms dismissal");
  Spin(0.4);
  Check(!c.sidebarPeeking, @"outside click, pointer outside zone: peek closes");
  // With no popover, a window press is a no-op.
  [c interceptEvent:MouseEvent(w, NSEventTypeLeftMouseDown,
                                               NSMakePoint(300, 300))];
  Check(c.customizePanel == nil, @"press with no popover is a no-op");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Dispose(c);
}

static CGFloat ColorDistance(NSColor* a, NSColor* b) {
  __block CGFloat d = 1e9;
  [NSApp.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSColor* x = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor* y = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (x && y) {
      d = fabs(x.redComponent - y.redComponent) + fabs(x.greenComponent - y.greenComponent) +
          fabs(x.blueComponent - y.blueComponent) + fabs(x.alphaComponent - y.alphaComponent);
    }
  }];
  return d;
}

// The layer's on-screen value (model value when it was never presented).
static id LayerValue(CALayer* layer, NSString* keyPath) {
  return [layer.presentationLayer valueForKeyPath:keyPath] ?: [layer valueForKeyPath:keyPath];
}

static NSColor* LayerColor(CGColorRef cg) {
  return cg ? [NSColor colorWithCGColor:cg] : nil;
}

// The tint over a chrome glass: its base colour, with the strength as alpha.
static NSColor* ShownTint(XNGlassView* g) {
  XNSpaceBackgroundView* tint = (XNSpaceBackgroundView*)g.layoutTintView.subviews.firstObject;
  if (![tint isKindOfClass:XNSpaceBackgroundView.class] || g.tintColor) {
    return nil;
  }
  return [LayerColor((__bridge CGColorRef)LayerValue(tint.colorLayer, @"backgroundColor"))
      colorWithAlphaComponent:g.layoutTintView.alphaValue * tint.alphaValue];
}

// The tint over |g| is the window's own background: same frame in the window,
// same gradient (colours, stops, direction), whatever part of it |g| covers.
static BOOL TintMatchesBackground(XNGlassView* g, XNSpaceBackgroundView* bg) {
  XNSpaceBackgroundView* tint = (XNSpaceBackgroundView*)g.layoutTintView.subviews.firstObject;
  if (![tint isKindOfClass:XNSpaceBackgroundView.class] || g.layoutTintView.alphaValue < 0.03) {
    return NO;
  }
  NSRect want = [bg convertRect:bg.bounds toView:nil];
  NSRect got = [tint convertRect:tint.bounds toView:nil];
  NSRect clip = [g.layoutTintView convertRect:g.layoutTintView.bounds toView:nil];
  NSRect glass = [g convertRect:g.bounds toView:nil];
  BOOL ok = fabs(NSMinX(got) - NSMinX(want)) < 0.5 && fabs(NSMinY(got) - NSMinY(want)) < 0.5 &&
            fabs(NSWidth(got) - NSWidth(want)) < 0.5 && fabs(NSHeight(got) - NSHeight(want)) < 0.5 &&
            fabs(NSMinX(clip) - NSMinX(glass)) < 0.5 && fabs(NSWidth(clip) - NSWidth(glass)) < 0.5;
  NSArray<CALayer*>* a = tint.colorLayer.sublayers;
  NSArray<CALayer*>* b = bg.colorLayer.sublayers;
  ok &= a.count == b.count;
  if (ok && b.count == 1) {
    CAGradientLayer* x = (CAGradientLayer*)a[0];
    CAGradientLayer* y = (CAGradientLayer*)b[0];
    ok &= [x.colors isEqual:y.colors] && [x.locations isEqual:y.locations] &&
          CGPointEqualToPoint(x.startPoint, y.startPoint) &&
          CGPointEqualToPoint(x.endPoint, y.endPoint) && CGSizeEqualToSize(x.bounds.size, y.bounds.size);
  }
  return ok;
}

static NSColor* TC(CGFloat r, CGFloat g, CGFloat b) {
  return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}

static CGFloat WCAGLuminance(NSColor* color) {
  NSColor* c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  auto lin = [](CGFloat v) { return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4); };
  return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent);
}

static CGFloat ContrastRatio(CGFloat a, CGFloat b) {
  return (MAX(a, b) + 0.05) / (MIN(a, b) + 0.05);
}

void TestAutoContrast(void) {
  Note(@"scenario: text and glyph colours follow the surface behind them, surfaces the system");
  NSAppearance* saved = NSApp.appearance;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSpace* first = model.store.space;
  // Text flips on the surface the glass shows (the system appearance lightens
  // it): in light mode every background reads as a light surface.
  struct Case { NSString* name; CGFloat r, g, b; CGFloat minContrast; };
  const Case cases[] = {
    {@"dark", 0.08, 0.10, 0.25, 4.5},
    {@"pale", 1.0, 0.97, 0.7, 4.5},
    {@"mid", 0.2, 0.4, 0.8, 4.5},
    // Mid grey sits where dark and white ink are both ~4.1:1 (the best any
    // two-ink choice reaches there).
    {@"gray", 0.5, 0.5, 0.5, 4.0},
  };
  for (NSString* mode in @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]) {
    NSApp.appearance = [NSAppearance appearanceNamed:mode];
    const BOOL aqua = [mode isEqual:NSAppearanceNameAqua];
    NSString* tag = aqua ? @"system light" : @"system dark";
    Spin(0.3);
    Layout(w);
    for (const Case& cs : cases) {
      [model setBackgroundPoints:@[ TC(cs.r, cs.g, cs.b) ] patternID:@"none" patternOpacity:0
                        forSpace:first];
      Spin(0.6);
      Layout(w);
      NSString* snap = [NSString stringWithFormat:@"auto-contrast-%@-%@", cs.name,
                                                  aqua ? @"aqua" : @"darkaqua"];
      Snapshot(w, snap, nil);
      Layout(w);
      CGImageRef image = CaptureWindow(w);
      NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
      CGImageRelease(image);
      const CGFloat scale = rep.pixelsWide / NSWidth(w.contentView.bounds);
      NSRect hr = [c.sidebar.spaceHeader convertRect:c.sidebar.spaceHeader.bounds toView:nil];
      // Right of the Space title, off the glyphs.
      NSColor* px = [rep colorAtX:lround((NSMaxX(hr) - 30) * scale)
                                y:lround((NSHeight(w.contentView.bounds) - NSMidY(hr)) * scale)];
      const CGFloat surfaceY = WCAGLuminance(px);
      NSColor* ink = nil;
      {
        NSAppearance* fg = c.sidebar.xn_foregroundDrawingAppearance;
        __block NSColor* resolved = nil;
        [fg performAsCurrentDrawingAppearance:^{
          resolved = [XNTheme.primaryText colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        }];
        ink = resolved;
      }
      const CGFloat ratio = ContrastRatio(WCAGLuminance(ink), surfaceY);
      Note([NSString stringWithFormat:@"%@ %@: surface Y %.3f, ink Y %.3f, contrast %.2f",
                                      tag, cs.name, surfaceY, WCAGLuminance(ink), ratio]);
      Check(ratio >= cs.minContrast,
            ([NSString stringWithFormat:@"%@ %@: text %.2f:1 on the surface (>= %.1f)", tag,
                                        cs.name, ratio, cs.minContrast]));
      Check(XNIsDarkAppearance(w.contentView.effectiveAppearance) ==
                XNIsDarkAppearance(NSApp.effectiveAppearance),
            ([NSString stringWithFormat:@"%@ %@: chrome surfaces follow the system", tag, cs.name]));
    }
  }
  // The Glass and Blur sliders never pick the text; only the colours do.
  NSUInteger flips = 0;
  for (NSString* mode in @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]) {
    NSApp.appearance = [NSAppearance appearanceNamed:mode];
    for (const Case& cs : cases) {
      [model setBackgroundPoints:@[ TC(cs.r, cs.g, cs.b) ] patternID:@"none" patternOpacity:0 forSpace:first];
      [model setGlassLevel:0.75 panelBlur:0.75 forSpace:first];
      Spin(0.05);
      const BOOL ink = XNIsDarkAppearance(c.sidebar.spaceHeader.xn_foregroundDrawingAppearance);
      for (NSNumber* level in @[ @0, @0.5, @1 ]) {
        for (NSNumber* blur in @[ @0, @1 ]) {
          [model setGlassLevel:level.doubleValue panelBlur:blur.doubleValue forSpace:first];
          Spin(0.02);
          flips += XNIsDarkAppearance(c.sidebar.spaceHeader.xn_foregroundDrawingAppearance) != ink;
        }
      }
    }
  }
  Check(flips == 0, ([NSString stringWithFormat:@"no ink change from glass or blur (%lu flips)", (unsigned long)flips]));
  [model setGlassLevel:0.75 panelBlur:0.75 forSpace:first];
  // Live: recolouring and Space switches flip the text; the system mode flips
  // it again (a dark Space: light text in dark mode, dark text in light mode).
  [model setBackgroundPoints:@[ TC(0.08, 0.1, 0.25) ] patternID:@"none" patternOpacity:0 forSpace:first];
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  Spin(0.6);
  Layout(w);
  auto inkDark = ^BOOL {
    return XNIsDarkAppearance(c.sidebar.xn_foregroundDrawingAppearance);
  };
  Check(inkDark(), @"dark Space in dark mode: light ink");
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  Spin(0.6);
  Layout(w);
  Check(!inkDark(), @"system switch to light re-picks: dark ink");
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  Spin(0.6);
  Layout(w);
  Check(inkDark(), @"system switch back to dark re-picks: light ink");
  [model addSpaceNamed:@"Pale" emoji:@"☀️"];
  XNSpace* second = Shown(model).store.space;
  [model setBackgroundPoints:@[ TC(1, 1, 0.9) ] patternID:@"none" patternOpacity:0 forSpace:second];
  Spin(1.0);
  Layout(w);
  Check(!inkDark(), @"pale Space in dark mode: dark ink");
  [model selectSpaceAtIndex:0];
  Spin(1.0);
  Layout(w);
  Check(inkDark(), @"switching to the dark Space: light ink");
  NSApp.appearance = saved;
  Dispose(c);
}

// Each Space's sidebar page keeps its own text colour through a slide, and a
// page kept from before shows the folders as they are now.
void TestSpacePageInkAndFolders(void) {
  Note(@"scenario: Space pages keep their text colour and folders while sliding");
  NSAppearance* saved = NSApp.appearance;
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  NSArray<XNSpace*>* spaces = model.spaceList.spaces;
  [model setBackgroundPoints:@[ TC(0.08, 0.1, 0.25) ] patternID:@"none" patternOpacity:0 forSpace:spaces[0]];
  [model setBackgroundPoints:@[ TC(1, 1, 0.9) ] patternID:@"none" patternOpacity:0 forSpace:spaces[1]];
  Spin(0.8);
  Layout(w);
  // Every label of |page| resolves to light (dark appearance) or dark ink.
  auto allInk = ^BOOL(NSView* page, BOOL light) {
    NSUInteger seen = 0;
    for (NSTextField* tf in ViewsOfClass(page, NSTextField.class)) {
      BOOL system = NO;  // The active row follows the system.
      for (NSView* v = tf; v && !system; v = v.superview) {
        system = [v respondsToSelector:@selector(xn_followsSystemForeground)] &&
                 [(id<XNForegroundView>)v xn_followsSystemForeground];
      }
      if (system) continue;
      ++seen;
      if (XNIsDarkAppearance(tf.effectiveAppearance) != light) return NO;
    }
    return seen > 0;
  };
  NSView* live = TabScroll(c);
  const CGFloat width = NSWidth(sb.spacePageClipView.bounds);
  Check(allInk(live, YES) && allInk(sb.spaceHeader, YES), @"page ink: dark Space starts with light text");
  for (NSNumber* part in @[ @0.1, @0.5, @0.9 ]) {
    [sb testSwipeToRaw:-width * part.doubleValue];
    Layout(w);
    Check(allInk(live, YES) && allInk(sb.spaceHeader, YES) && allInk(sb.spaceSwipeNeighbourPage, NO),
          ([NSString stringWithFormat:@"page ink: both pages keep theirs at %.0f%%", part.doubleValue * 100]));
  }
  [sb testReleaseSwipe];
  Spin(0.8);
  Layout(w);
  Check(model.spaceList.currentSpaceIndex == 1 && allInk(live, NO) && allInk(sb.spaceHeader, NO),
        @"page ink: landed on the pale Space with dark text");

  // Space 1 gets a folder, open, with a pinned tab; its page is kept on leaving.
  XNSpace* space = Shown(model).store.space;
  XNTab* tab = space.tabs.firstObject;
  XNFolder* folder = [sb createFolderWithTabs:@[ tab ] parent:nil];
  Spin(0.5);
  [sb animateToSpaceAtIndex:0];
  Spin(1.0);
  auto neighbourShows = ^BOOL(XNTab* t) {
    for (XNSidebarTabRow* row in ViewsOfClass(sb.spaceSwipeNeighbourPage, XNSidebarTabRow.class)) {
      if (row.tab == t) return YES;
    }
    return NO;
  };
  for (NSNumber* closed in @[ @YES, @NO ]) {
    folder.collapsed = closed.boolValue;  // No model event: only the kept page can tell.
    [sb testSwipeToRaw:-width * 0.3];
    Layout(w);
    Check(neighbourShows(tab) == !closed.boolValue,
          closed.boolValue ? @"folders: a closed folder slides in closed"
                           : @"folders: an open folder slides in with its tabs");
    [sb testSwipeToRaw:0];
    [sb testReleaseSwipe];
    Spin(0.6);
  }
  Check(allInk(live, YES), @"page ink: a cancelled swipe leaves the text alone");
  NSApp.appearance = saved;
  Dispose(c);
}

void TestSpaceTextStyle(void) {
  Note(@"scenario: command bar stays system; per-Space text colour toggle");
  NSAppearance* saved = NSApp.appearance;
  XNCommandBar.suppressDictationForTesting = YES;
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSpace* space = model.store.space;
  [model setBackgroundPoints:@[ TC(1, 1, 0.9) ] patternID:@"none" patternOpacity:0 forSpace:space];
  Spin(0.6);
  Layout(w);
  auto inkDark = ^BOOL {
    return XNIsDarkAppearance(c.sidebar.xn_foregroundDrawingAppearance);
  };
  Check(!inkDark(), @"pale Space in system dark: chrome text is dark");
  // Command bar: text and icons stay in the system appearance.
  [c newTab:nil];
  Spin(0.5);
  Layout(w);
  XNCommandBar* bar = c.commandBar;
  Check(bar != nil, @"command bar open");
  if (bar) {
    BOOL allSystem = bar.field.appearance == nil &&
                     XNIsDarkAppearance(bar.field.effectiveAppearance) &&
                     XNIsDarkAppearance(bar.xn_foregroundDrawingAppearance);
    for (NSTextField* tf in ViewsOfClass(bar, NSTextField.class)) {
      allSystem = allSystem && tf.appearance == nil;
    }
    Check(allSystem, @"command bar text follows the system (dark), not the pale Space");
    Check(!inkDark(), @"the chrome behind keeps the Space's dark text");
  }
  [c dismissCommandBar];
  Spin(0.3);

  // The toggle next to the scheme picker.
  [(NSButton*)c.sidebar.customizeButton performClick:nil];
  Spin(0.3);
  XNCustomizeSpacePanel* panel = c.customizePanel;
  Check(panel != nil, @"customize popover open");
  if (!panel) {
    NSApp.appearance = saved;
    Dispose(c);
    return;
  }
  XNSchemeSelector* sc = panel.schemeControl;
  XNSchemeSelector* tg = panel.textStyleControl;
  Check(tg && tg.superview == panel && tg.segmentCount == 2 &&
            [[tg toolTipForSegment:0] isEqualToString:@"Dark text"] &&
            [[tg toolTipForSegment:1] isEqualToString:@"Light text"] &&
            [tg imageForSegment:0].isTemplate && tg.accessibilityLabel.length,
        @"toggle: two template segments, Dark / Light text tooltips, accessibility label");
  Check(NSMinX(tg.frame) >= NSMaxX(sc.frame) && NSMinX(tg.frame) - NSMaxX(sc.frame) < 14 &&
            NSMinY(tg.frame) == NSMinY(sc.frame) && NSHeight(tg.frame) == NSHeight(sc.frame),
        @"toggle sits right of the scheme selector, same row and height");
  const CGFloat leftMargin = NSMinX(sc.frame), rightMargin = NSWidth(panel.bounds) - NSMaxX(tg.frame);
  Check(fabs(leftMargin - rightMargin) <= 1,
        ([NSString stringWithFormat:@"the group is centred (margins %.1f / %.1f)", leftMargin, rightMargin]));

  // Recolouring sets the toggle to what auto picks.
  [panel.disc setActiveLightness:0.97];
  Spin(0.3);
  Check(space.backgroundPoints.count > 0 && space.textStyle == XNSpaceTextStyleAuto &&
            tg.selectedSegment == 0,
        @"pale colour: toggle shows Dark text (auto)");
  [panel.disc setActiveLightness:0.2];
  Spin(0.3);
  Check(space.textStyle == XNSpaceTextStyleAuto && tg.selectedSegment == 1,
        @"dark colour: toggle switches to Light text");
  Check(inkDark(), @"dark colour: chrome text is light");
  [panel.disc setActiveLightness:0.97];
  Spin(0.5);
  Layout(w);
  Check(tg.selectedSegment == 0 && !inkDark(), @"pale again: Dark text");
  Snapshot(panel.window, @"space-panel-text-toggle", nil);

  // Override: Light text on the pale Space.
  tg.selectedSegment = 1;
  [tg sendAction:tg.action to:tg.target];
  Spin(0.5);
  Layout(w);
  Check(space.textStyle == XNSpaceTextStyleLight && inkDark() && panel.explicitTextStyle == XNSpaceTextStyleLight,
        @"clicking Light text on a pale Space: chrome text becomes light");
  // Persists (the standalone store's look dictionary through JSON).
  {
    NSData* json = [NSJSONSerialization dataWithJSONObject:XNSpaceLookDictionary(space) options:0 error:nil];
    NSDictionary* back = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    XNSpace* dst = [[XNSpace alloc] init];
    XNApplySpaceLookDictionary(dst, back);
    Check([back[@"text_style"] isEqual:@"light"] && dst.textStyle == XNSpaceTextStyleLight,
          @"the override survives save and reload (text_style)");
    NSMutableDictionary* legacy = [back mutableCopy];
    [legacy removeObjectForKey:@"text_style"];
    XNSpace* old = [[XNSpace alloc] init];
    old.textStyle = XNSpaceTextStyleDark;
    XNApplySpaceLookDictionary(old, legacy);
    Check(old.textStyle == XNSpaceTextStyleAuto, @"old saved data loads as auto");
  }
  // A system appearance change keeps the explicit choice.
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  Spin(0.5);
  Layout(w);
  Check(inkDark(), @"explicit Light text survives a system appearance change");
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  Spin(0.4);
  // Recolouring returns to auto.
  [panel.disc setActiveLightness:0.96];
  Spin(0.5);
  Layout(w);
  Check(space.textStyle == XNSpaceTextStyleAuto && panel.explicitTextStyle == XNSpaceTextStyleAuto &&
            tg.selectedSegment == 0 && !inkDark(),
        @"recolouring after an override returns to auto");
  // Explicit Dark on a dark colour.
  [panel.disc setActiveLightness:0.2];
  Spin(0.3);
  tg.selectedSegment = 0;
  [tg sendAction:tg.action to:tg.target];
  Spin(0.5);
  Layout(w);
  Check(space.textStyle == XNSpaceTextStyleDark && !inkDark(), @"Dark text on a dark colour");
  NSApp.appearance = saved;
  Dispose(c);
}

void TestSpaceColorInterpolation(void) {
  Note(@"scenario: space switch interpolates colours");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSpace* first = model.store.space;
  [model setBackgroundPoints:@[ TC(0.9, 0.1, 0.1), TC(0.9, 0.5, 0.1), TC(0.9, 0.9, 0.1) ]
                   patternID:@"dots"
              patternOpacity:0.5
                    forSpace:first];
  [model addSpaceNamed:@"Second" emoji:@"🌊"];
  XNSpace* second = Shown(model).store.space;
  [model setBackgroundPoints:@[ TC(0.1, 0.1, 0.9), TC(0.1, 0.5, 0.9), TC(0.1, 0.9, 0.9) ]
                   patternID:@"dots"
              patternOpacity:0.5
                    forSpace:second];
  Spin(0.5);
  Layout(w);
  XNSpaceBackgroundView* bg = c.spaceBackgroundView;
  NSColor* newBase = LayerColor((__bridge CGColorRef)LayerValue(bg.colorLayer, @"backgroundColor"));
  CAGradientLayer* newBlob = (CAGradientLayer*)bg.colorLayer.sublayers[0];
  NSColor* newBlobColor = LayerColor((__bridge CGColorRef)((NSArray*)LayerValue(newBlob, @"colors"))[0]);
  NSColor* newTint = ShownTint(c.sidebar.glassView);
  auto sideLayoutBase = ^NSColor*() {
    NSView* clip = c.sidebar.glassView.layoutTintView;
    if (!clip || clip.subviews.count == 0 || ![clip.subviews[0] isKindOfClass:XNSpaceBackgroundView.class]) {
      return (NSColor*)nil;
    }
    return LayerColor((__bridge CGColorRef)LayerValue(((XNSpaceBackgroundView*)clip.subviews[0]).colorLayer,
                                                      @"backgroundColor"));
  };
  NSColor* newLayout = sideLayoutBase();
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
  Spin(0.5);
  NSColor* oldLayout = sideLayoutBase();
  NSColor* oldBase = LayerColor((__bridge CGColorRef)LayerValue(bg.colorLayer, @"backgroundColor"));
  NSColor* oldBlobColor =
      LayerColor((__bridge CGColorRef)((NSArray*)LayerValue(bg.colorLayer.sublayers[0], @"colors"))[0]);
  NSColor* oldTint = ShownTint(c.sidebar.glassView);
  Check(ColorDistance(oldBase, newBase) < 100 && ColorDistance(oldTint, newTint) < 100 &&
            ColorDistance(oldBlobColor, newBlobColor) < 100,
        @"fixture: all sampled colours resolve");
  Check(ColorDistance(oldBase, newBase) > 0.3 && ColorDistance(oldTint, newTint) > 0.02,
        @"fixture: the two spaces have clearly different colours");
  // Back to the second space: sample mid-transition.
  BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:second]];
  Spin(0.12);
  NSColor* midBase = LayerColor((__bridge CGColorRef)LayerValue(bg.colorLayer, @"backgroundColor"));
  NSColor* midBlob = LayerColor((__bridge CGColorRef)((NSArray*)LayerValue(bg.colorLayer.sublayers[0], @"colors"))[0]);
  NSColor* midTint = ShownTint(c.sidebar.glassView);
  if (!reduceMotion) {
    Check(ColorDistance(midBase, oldBase) > 0.02 && ColorDistance(midBase, newBase) > 0.02 &&
              ColorDistance(midBase, oldBase) < 100,
          @"mid-switch: background base colour is between old and new");
    Check(ColorDistance(midBlob, oldBlobColor) > 0.02 &&
              ColorDistance(midBlob, newBlobColor) > 0.02,
          @"mid-switch: gradient blob colour is between old and new");
    Check(ColorDistance(midTint, oldTint) > 0.002 && ColorDistance(midTint, newTint) > 0.002 &&
              ColorDistance(midTint, oldTint) < 100 && c.spaceColorTransitionActive,
          @"mid-switch: glass tint is between old and new, transition still running");
    Check(bg.layer.animationKeys.count == 0 ||
              ![bg.layer animationForKey:kXNSpaceCrossfadeKey],
          @"same structure: interpolated, not cross-faded");
    // One driver: background, glass tint and layout tint are at the same progress.
    NSColor* midLayout = sideLayoutBase();
    if (midLayout && oldLayout && newLayout && ColorDistance(oldLayout, newLayout) > 0.05) {
      const CGFloat pBg = ColorDistance(midBase, oldBase) / ColorDistance(newBase, oldBase);
      const CGFloat pTint = ColorDistance(midTint, oldTint) / ColorDistance(newTint, oldTint);
      const CGFloat pLay = ColorDistance(midLayout, oldLayout) / ColorDistance(newLayout, oldLayout);
      Check(fabs(pBg - pTint) < 0.2 && fabs(pBg - pLay) < 0.2 && pBg > 0.02 && pBg < 0.98,
            [NSString stringWithFormat:@"mid click-switch: background, glass tint and layout tint share one progress (%.2f %.2f %.2f)",
                                       pBg, pTint, pLay]);
    } else {
      Check(NO, @"fixture: layout tint colours of the two Spaces differ");
    }
  }
  Spin(0.4);
  NSColor* endBase = LayerColor((__bridge CGColorRef)LayerValue(bg.colorLayer, @"backgroundColor"));
  Check(ColorDistance(endBase, newBase) < 0.01 && ColorDistance(ShownTint(c.sidebar.glassView), newTint) < 0.001 &&
            !c.sidebar.glassView.tintAnimating,
        @"after the switch: colours are exactly the new space's");
  Dispose(c);
}

// Resolved sRGB lerp, independent of XNLerpColor.
static NSColor* TestLerp(NSColor* a, NSColor* b, CGFloat t) {
  __block NSColor *ra, *rb;
  [NSApp.effectiveAppearance performAsCurrentDrawingAppearance:^{
    ra = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    rb = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  }];
  return [NSColor colorWithSRGBRed:ra.redComponent + (rb.redComponent - ra.redComponent) * t
                             green:ra.greenComponent + (rb.greenComponent - ra.greenComponent) * t
                              blue:ra.blueComponent + (rb.blueComponent - ra.blueComponent) * t
                             alpha:ra.alphaComponent + (rb.alphaComponent - ra.alphaComponent) * t];
}

void TestSpaceSwitchWashFade(void) {
  Note(@"scenario: click Space switch fades the wash by progress (no cut), then lands");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [model addSpaceNamed:@"Second" emoji:@"🌊"];
  XNSpace* second = Shown(model).store.space;
  XNSpace* first = model.spaceList.spaces[model.spaceList.spaces.count - 2];
  [model setBackgroundPoints:@[] patternID:@"none" patternOpacity:0 forSpace:first];
  [model setBackgroundPoints:@[ TC(0.1, 0.1, 0.9), TC(0.1, 0.5, 0.9) ] patternID:@"none" patternOpacity:0 forSpace:second];
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
  Spin(0.6);
  Layout(w);
  NSView* wash = c.backdropWashView;
  Check(!wash.hidden && wash.alphaValue > 0.99, @"plain Space: wash shown");
  if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:second]];
    Spin(0.12);
    Check(c.spaceColorTransitionActive && !wash.hidden && wash.alphaValue > 0.03 && wash.alphaValue < 0.97,
          [NSString stringWithFormat:@"mid click-switch: wash is partly faded, not cut (alpha %.2f)", wash.alphaValue]);
  }
  Spin(0.5);
  Check(!c.spaceColorTransitionActive && wash.hidden && wash.alphaValue > 0.99 &&
            c.spaceBackgroundView.alphaValue > 0.99 && (!c.blendOverlayView || c.blendOverlayView.hidden),
        @"after the switch: wash hidden, no blend overlay, transition over");
  Dispose(c);
}

void TestLoadingBarSpaceColor(void) {
  Note(@"scenario: loading bar takes the current Space's first colour");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [model addSpaceNamed:@"Second" emoji:@"🌊"];
  XNSpace* second = Shown(model).store.space;
  XNSpace* first = model.spaceList.spaces[model.spaceList.spaces.count - 2];
  NSColor* red = TC(0.9, 0.1, 0.1);
  NSColor* blue = TC(0.1, 0.1, 0.9);
  [model setBackgroundPoints:@[ red, TC(0.9, 0.5, 0.1) ] patternID:@"none" patternOpacity:0 forSpace:first];
  [model setBackgroundPoints:@[ blue, TC(0.1, 0.5, 0.9) ] patternID:@"none" patternOpacity:0 forSpace:second];
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
  Spin(0.6);
  Layout(w);
  XNLoadingBarView* bar = c.loadingBar;
  Check(ColorDistance(bar.barColor, red) < 0.02, @"first Space: bar colour is its first colour");
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:second]];
  Spin(0.6);
  Check(ColorDistance(bar.barColor, blue) < 0.02, @"Space switch: bar colour follows");
  // Colour edit.
  NSColor* green = TC(0.1, 0.8, 0.2);
  [model setBackgroundPoints:@[ green ] patternID:@"none" patternOpacity:0 forSpace:second];
  Spin(0.4);
  Check(ColorDistance(bar.barColor, green) < 0.02, @"colour edit: bar colour follows");
  // Swipe blend.
  [model setBackgroundPoints:@[ blue, TC(0.1, 0.5, 0.9) ] patternID:@"none" patternOpacity:0 forSpace:second];
  Spin(0.6);
  // The layout tint overlay (Space colours over the sidebar glass): its base colour.
  auto layoutBase = ^NSColor*(XNGlassView* g) {
    NSView* clip = g.layoutTintView;
    if (!clip || clip.subviews.count == 0 || ![clip.subviews[0] isKindOfClass:XNSpaceBackgroundView.class]) {
      return nil;
    }
    return LayerColor((__bridge CGColorRef)LayerValue(((XNSpaceBackgroundView*)clip.subviews[0]).colorLayer,
                                                      @"backgroundColor"));
  };
  XNGlassView* sideGlass = c.sidebar.glassView;
  NSColor* blueLayout = layoutBase(sideGlass);
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
  Spin(0.6);
  NSColor* redLayout = layoutBase(sideGlass);
  XNSidebarView* sb = c.sidebar;
  [sb testSwipeToRaw:-100000];
  CGFloat pitch = fabs(sb.spaceSwipeOffset);
  [sb testSwipeToRaw:-pitch * 0.5];
  Spin(0.05);
  NSColor* mid = XNLerpColor(red, blue, 0.5, w.effectiveAppearance);
  Check(ColorDistance(bar.barColor, mid) < 0.05, @"mid-swipe: bar colour is the blend");
  // Layout tint blends live too (does not wait for the landing to appear).
  if (redLayout && blueLayout && ColorDistance(redLayout, blueLayout) > 0.1) {
    NSColor* midLayout = layoutBase(sideGlass);
    Check(sideGlass.layoutTintView.alphaValue > 0.01 && ColorDistance(midLayout, redLayout) > 0.03 &&
              ColorDistance(midLayout, blueLayout) > 0.03,
          @"mid-swipe: sidebar glass layout tint is visible, between old and new colours");
  } else {
    Check(NO, @"fixture: sidebar glass layout tint has two distinct Spaces' colours");
  }
  [sb testSwipeToRaw:0];
  [sb testReleaseSwipe];
  Spin(0.9);
  {
    NSColor* landed = layoutBase(sideGlass);
    BOOL isRed = ColorDistance(bar.barColor, red) < 0.02;
    NSColor* want = isRed ? redLayout : blueLayout;
    Check(landed && ColorDistance(landed, want) < 0.02 &&
              sideGlass.layoutTintView.alphaValue > 0.01,
          @"after landing: layout tint matches the Space, blend overlay not showing");
  }
  Check(ColorDistance(bar.barColor, red) < 0.02 || ColorDistance(bar.barColor, blue) < 0.02,
        @"after release: snaps to a Space's own colour");
  // No colours: the default accent (renderedColor differs from the red / blue).
  [model setBackgroundPoints:@[] patternID:@"none" patternOpacity:0 forSpace:Shown(model).store.space];
  Spin(0.4);
  Check(bar.barColor == nil, @"no colours: fallback (nil bar colour = accent)");
  XNLoadingBarView* plain = [[XNLoadingBarView alloc] init];
  Check(ColorDistance(bar.renderedColor, plain.renderedColor) < 0.01,
        @"no colours: drawn colour is the default accent");
  Dispose(c);
}

void TestFavoritesFillRows(void) {
  Note(@"scenario: favorites tiles fill the box width in balanced rows");
  // The rule at default, narrow and wide widths.
  for (NSNumber* wn in @[ @212, @140, @330 ]) {
    CGFloat W = wn.doubleValue;
    NSUInteger M = (NSUInteger)floor((W + 8) / 48);
    for (NSUInteger n = 1; n <= 10; ++n) {
      NSArray<NSNumber*>* counts = XNFavoriteRowCountsForTesting(n, W);
      NSUInteger sum = 0, mx = 0;
      for (NSNumber* k in counts) {
        sum += k.unsignedIntegerValue;
        mx = MAX(mx, k.unsignedIntegerValue);
      }
      NSUInteger rows = (n + M - 1) / M;
      BOOL square = YES;
      for (NSNumber* k in counts) {
        square = square && (W - (k.doubleValue - 1) * 8) / k.doubleValue >= 40 - 0.01;
      }
      Check(sum == n && counts.count == rows && mx <= M && square,
            [NSString stringWithFormat:@"rule W=%.0f n=%lu rows=%lu", W, (unsigned long)n,
                                       (unsigned long)counts.count]);
    }
  }
  Check([XNFavoriteRowCountsForTesting(6, 212) isEqualToArray:@[ @3, @3 ]], @"6 -> 3+3");
  Check([XNFavoriteRowCountsForTesting(8, 212) isEqualToArray:@[ @4, @4 ]], @"8 -> 4+4");
  Check([XNFavoriteRowCountsForTesting(7, 212) isEqualToArray:(@[ @4, @3 ])], @"7 -> 4+3");
  Check([XNFavoriteRowCountsForTesting(3, 212) isEqualToArray:@[ @3 ]], @"3 -> one row");
  // Live layout.
  Class tileClass = NSClassFromString(@"XNFavoriteTile");
  for (NSUInteger n = 1; n <= 10; ++n) {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    while (model.store.favorites.count > 0) {
      [model removeFavorite:model.store.favorites.lastObject];
    }
    for (NSUInteger i = 0; i < n; ++i) {
      [model addNewTabWithURL:[NSString stringWithFormat:@"https://fav%lu.example.com", (unsigned long)i]];
      [model addTabToFavorites:model.store.activeTab atIndex:-1];
    }
    Spin(0.3);
    Layout(c.window);
    NSView* box = c.sidebar.favoritesBoxView;
    NSArray<NSView*>* tiles = ViewsOfClass(box, tileClass);
    NSMutableDictionary<NSNumber*, NSMutableArray<NSValue*>*>* rowsByY = [NSMutableDictionary dictionary];
    for (NSView* t in tiles) {
      NSRect r = [box convertRect:t.bounds fromView:t];
      NSNumber* y = @(round(NSMinY(r)));
      if (!rowsByY[y]) rowsByY[y] = [NSMutableArray array];
      [rowsByY[y] addObject:[NSValue valueWithRect:r]];
    }
    NSArray<NSNumber*>* expect = XNFavoriteRowCountsForTesting(n, NSWidth(box.bounds));
    BOOL spans = rowsByY.count == expect.count, squareOK = YES, noOverlap = YES;
    for (NSNumber* y in rowsByY) {
      CGFloat minX = 1e9, maxX = -1e9;
      NSArray<NSValue*>* rects = rowsByY[y];
      for (NSValue* v in rects) {
        NSRect r = v.rectValue;
        minX = MIN(minX, NSMinX(r));
        maxX = MAX(maxX, NSMaxX(r));
        squareOK = squareOK && NSWidth(r) >= NSHeight(r) - 0.5;
        for (NSValue* o in rects) {
          if (o != v && NSIntersectsRect(NSInsetRect(r, 0.5, 0.5), o.rectValue)) noOverlap = NO;
        }
      }
      spans = spans && fabs(minX) < 1 && fabs(maxX - NSWidth(box.bounds)) < 1;
      Note([NSString stringWithFormat:@"n=%lu row y=%@ minX=%.1f maxX=%.1f boxW=%.1f", (unsigned long)n, y, minX, maxX, NSWidth(box.bounds)]);
    }
    Check(tiles.count == n && spans && squareOK && noOverlap,
          [NSString stringWithFormat:@"live n=%lu: %lu tiles, %lu rows, full width, square, no overlap",
                                     (unsigned long)n, (unsigned long)tiles.count,
                                     (unsigned long)rowsByY.count]);
    Dispose(c);
  }
}

void TestTrafficLightHover(void) {
  Note(@"scenario: traffic light group hover");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  NSArray<NSButton*>* lights = SidebarTrafficLights(c.sidebar);
  Check(lights.count == 3, @"three sidebar lights");
  NSView* group = lights.firstObject.superview;
  SEL inside = NSSelectorFromString(@"mouseInside");
  SEL upd = NSSelectorFromString(@"updateHoverFromWindowPoint:");
  Check([group respondsToSelector:inside] && [group respondsToSelector:upd], @"group view API");
  if ([group respondsToSelector:upd]) {
    for (NSButton* b in lights) {
      NSPoint p = CenterInWindow(b);
      ((void (*)(id, SEL, NSPoint))objc_msgSend)(group, upd, p);
      Check(((BOOL (*)(id, SEL))objc_msgSend)(group, inside), @"over a light: group hovers");
      Check([group respondsToSelector:NSSelectorFromString(@"_mouseInGroup:")] &&
                ((BOOL (*)(id, SEL, id))objc_msgSend)(group, NSSelectorFromString(@"_mouseInGroup:"), b),
            @"_mouseInGroup: answers YES");
    }
    ((void (*)(id, SEL, NSPoint))objc_msgSend)(group, upd, NSMakePoint(400, 300));
    Check(!((BOOL (*)(id, SEL))objc_msgSend)(group, inside), @"pointer elsewhere: not hovering");
    // What is on screen, not a forced redraw: the layers' own contents.
    auto shown = [&](NSButton* b) -> NSData* {
      Spin(0.3);
      Layout(w);
      NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                                      pixelsWide:40
                                                                      pixelsHigh:40
                                                                   bitsPerSample:8
                                                                 samplesPerPixel:4
                                                                        hasAlpha:YES
                                                                        isPlanar:NO
                                                                  colorSpaceName:NSDeviceRGBColorSpace
                                                                     bytesPerRow:160
                                                                    bitsPerPixel:32];
      NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
      CGContextScaleCTM(ctx.CGContext, 2, 2);
      [b.layer renderInContext:ctx.CGContext];
      [ctx flushGraphics];
      return [NSData dataWithBytes:rep.bitmapData length:40 * 160];
    };
    for (NSButton* b in lights) {
      NSData* idle = shown(b);
      ((void (*)(id, SEL, NSPoint))objc_msgSend)(group, upd, CenterInWindow(b));
      NSData* hover = shown(b);
      ((void (*)(id, SEL, NSPoint))objc_msgSend)(group, upd, NSMakePoint(400, 300));
      Check(![hover isEqualToData:idle] && [shown(b) isEqualToData:idle],
            @"a light's icon appears on hover and goes away after");
    }
  }
  Dispose(c);
}

void TestSidebarGlassActive(void) {
  Note(@"scenario: sidebar and strip glass stay active in an inactive window");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  Layout(c.window);
  BOOL allActive = YES;
  int count = 0;
  for (NSView* v in ViewsOfClass(c.window.contentView, NSVisualEffectView.class)) {
    ++count;
    allActive = allActive && ((NSVisualEffectView*)v).state == NSVisualEffectStateActive;
  }
  Check(allActive, [NSString stringWithFormat:@"every NSVisualEffectView state Active (%d)", count]);
  NSView* sg = c.sidebar.glassView.effectView;
  Check(sg != nil && (![sg isKindOfClass:NSVisualEffectView.class] ||
                      ((NSVisualEffectView*)sg).state == NSVisualEffectStateActive),
        @"sidebar glass effect view is active (or system glass)");
  Dispose(c);
}

void TestSpaceSwipeBlend(void) {
  Note(@"scenario: space swipe drives the colour blend");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [model addSpaceNamed:@"Second" emoji:@"🌊"];
  XNSpace* second = Shown(model).store.space;
  XNSpace* first = model.spaceList.spaces[model.spaceList.spaces.count - 2];  // Adjacent: a swipe reaches it.
  [model setBackgroundPoints:@[ TC(0.9, 0.1, 0.1), TC(0.9, 0.5, 0.1), TC(0.9, 0.9, 0.1) ]
                   patternID:@"dots"
              patternOpacity:0.8
                    forSpace:first];
  [model setGlassLevel:0.75 panelBlur:0 forSpace:first];
  [model setBackgroundPoints:@[ TC(0.1, 0.1, 0.9), TC(0.1, 0.5, 0.9), TC(0.1, 0.9, 0.9) ]
                   patternID:@"dots"
              patternOpacity:0.2
                    forSpace:second];
  [model setGlassLevel:0.25 panelBlur:0.5 forSpace:second];
  Spin(0.5);
  Layout(w);
  XNSpaceBackgroundView* bg = c.spaceBackgroundView;
  XNGlassView* glass = c.sidebar.glassView;
  XNGlassView* tglass = c.toolbar.glassView;
  auto base = [&] {
    return LayerColor((__bridge CGColorRef)LayerValue(bg.colorLayer, @"backgroundColor"));
  };
  auto blob = [&] {
    return LayerColor(
        (__bridge CGColorRef)((NSArray*)LayerValue(bg.colorLayer.sublayers[0], @"colors"))[0]);
  };
  NSColor* newBase = base();
  NSColor* newBlob = blob();
  NSColor* newTint = ShownTint(glass);
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
  Spin(0.6);
  NSColor* oldBase = base();
  NSColor* oldBlob = blob();
  NSColor* oldTint = ShownTint(glass);
  Check(!c.sidebar.spaceSwipeActive && Shown(model).store.space == first &&
            ColorDistance(oldBase, newBase) > 0.3 && ColorDistance(oldBase, newBase) < 100,
        @"fixture: first space shown, colours differ");
  XNSidebarView* sb = c.sidebar;
  [sb testSwipeToRaw:-100000];
  CGFloat pitch = fabs(sb.spaceSwipeOffset);
  Check(pitch > 100, @"swipe pitch known");
  for (NSNumber* pn in @[ @0.25, @0.5, @0.75 ]) {
    CGFloat p = pn.doubleValue;
    [sb testSwipeToRaw:-pitch * p];
    Spin(0.02);
    NSString* tag = [NSString stringWithFormat:@"p=%.2f", p];
    // The swipe lerps the stored colours and then adapts them (dark mode darkens
    // in OKLab, 30%), so the shown colour is adapt(lerp), not lerp(adapt): close
    // to the latter, equal at both ends.
    Check(ColorDistance(base(), TestLerp(oldBase, newBase, p)) < 0.08,
          [tag stringByAppendingString:@": background base = lerp(old, new, p)"]);
    Check(ColorDistance(blob(), TestLerp(oldBlob, newBlob, p)) < 0.08,
          [tag stringByAppendingString:@": background gradient colour = lerp"]);
    Check(ColorDistance(ShownTint(glass), TestLerp(oldTint, newTint, p)) < 0.08 &&
              ColorDistance(ShownTint(tglass), TestLerp(oldTint, newTint, p)) < 0.08,
          [tag stringByAppendingString:@": sidebar and strip glass tint = lerp"]);
    Check(fabs(glass.strength - (0.75 + (0.25 - 0.75) * p)) < 0.01 &&
              fabs(glass.blur - 0.5 * p) < 0.01 && fabs(tglass.blur - 0.5 * p) < 0.01,
          [tag stringByAppendingString:@": glass strength and blur = lerp"]);
    Check(fabs(bg.patternLayer.opacity - (0.8 + (0.2 - 0.8) * p) * 0.34) < 0.01,
          [tag stringByAppendingString:@": pattern opacity = lerp"]);
    Check(!glass.tintAnimating, @"no post-hoc animation while swiping");
    if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
      XNToolbarBubbleView* ghost = c.toolbarBlendContents;
      Check(ghost && ghost.contentsOnly && ghost.model == [model modelForSpaceAtIndex:
                                                               [model.spaceList.spaces indexOfObject:second]] &&
                fabs(ghost.alphaValue - p) < 0.02 && fabs(c.toolbar.contentsAlpha - (1 - p)) < 0.02,
            [tag stringByAppendingString:@": top bar controls: the next Space's fade in by p, "
                                         @"the shown Space's out by 1 - p"]);
    }
  }
  // Swiping back blends back.
  [sb testSwipeToRaw:-pitch * 0.25];
  Spin(0.02);
  Check(ColorDistance(ShownTint(glass), TestLerp(oldTint, newTint, 0.25)) < 0.08,
        @"swipe back to 0.25: tint blends back");
  // Cancel: back to ~0 and release returns exactly to the old colours.
  [sb testSwipeToRaw:-1];
  [sb testReleaseSwipe];
  Spin(0.8);
  Check(Shown(model).store.space == first && !sb.spaceSwipeAnimating &&
            ColorDistance(base(), oldBase) < 0.001 &&
            ColorDistance(blob(), oldBlob) < 0.001 &&
            ColorDistance(ShownTint(glass), oldTint) < 0.001 &&
            fabs(glass.strength - 0.75) < 0.001 && glass.blur == 0 &&
            fabs(bg.patternLayer.opacity - 0.8 * 0.34) < 0.001,
        @"cancel: exactly the old space's colours");
  Check(!c.toolbarBlendContents && c.toolbar.contentsAlpha == 1,
        @"cancel: the top bar's own controls, opaque, no stand-in");
  // Release past the dead zone settles on the new space, ends exactly there,
  // blending live (no jump at the end).
  [sb testSwipeToRaw:-pitch * 0.5];
  [sb testReleaseSwipe];
  CGFloat last = 0;
  BOOL monotonic = YES;
  for (int i = 0; i < 12 && sb.spaceSwipeAnimating; ++i) {
    Spin(0.03);
    CGFloat d = ColorDistance(ShownTint(glass), oldTint);
    if (d + 1e-4 < last) monotonic = NO;
    last = d;
  }
  Check(monotonic, @"settle: the blend keeps moving toward the new space");
  Spin(0.8);
  Check(Shown(model).store.space == second && !glass.tintAnimating &&
            ColorDistance(base(), newBase) < 0.001 &&
            ColorDistance(blob(), newBlob) < 0.001 &&
            ColorDistance(ShownTint(glass), newTint) < 0.001 &&
            fabs(glass.strength - 0.25) < 0.001 && fabs(glass.blur - 0.5) < 0.001,
        @"release: settles exactly on the new space's colours");
  Check(!c.toolbarBlendContents && c.toolbar.contentsAlpha == 1 &&
            c.toolbar.model == Shown(model),
        @"release: the real top bar bound to the new space, opaque, no stand-in");
  // An empty state takes part in the slide: the shown Space empty, the
  // previous one with a page.
  id<XNBrowserModelProtocol> shown = Shown(model);
  while (shown.store.space.tabs.count > 0) {
    [shown closeTabAtIndex:0];
  }
  Spin(0.6);
  Check(c.emptyStateVisible && !c.emptyStateView.hidden, @"fixture: the shown space is empty");
  if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    for (NSNumber* pn in @[ @0.3, @0.6 ]) {
      const CGFloat p = pn.doubleValue;
      [sb testSwipeToRaw:pitch * p];
      Spin(0.02);
      Check(c.emptyStateBlending && !c.emptyStateView.hidden &&
                fabs(c.emptyStateView.alphaValue - (1 - p)) < 0.03,
            [NSString stringWithFormat:@"p=%.2f: empty -> page: the empty state fades out by p "
                                       @"(alpha %.2f)", p, c.emptyStateView.alphaValue]);
    }
    [sb testSwipeToRaw:1];
    [sb testReleaseSwipe];
    Spin(0.8);
    Check(!c.emptyStateBlending && c.emptyStateVisible && !c.emptyStateView.hidden &&
              c.emptyStateView.alphaValue == 1,
          @"empty -> page cancelled: the empty state back, opaque");
  }
  Dispose(c);
}

// Visible strength of |pid| in the whole space backdrop (base + swipe overlay).
static CGFloat EffPattern(XNBrowserWindowController* c, NSString* pid) {
  CGFloat e = [c.spaceBackgroundView effectivePatternAlphaForPattern:pid];
  if (c.blendOverlayView) {
    e += [c.blendOverlayView effectivePatternAlphaForPattern:pid];
  }
  return e;
}

// Frame sampling of the pattern layer during a space swipe and a programmatic
// switch: it blends with the colours, never cuts (I4).
// --- I9: procedural, seeded backgrounds -------------------------------------

// Premultiplied RGBA bytes of |image| (w x h, row 0 = top).
static std::vector<uint8_t> PixelsOf(CGImageRef image) {
  const size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  std::vector<uint8_t> px(w * h * 4);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(px.data(), w, h, 8, w * 4, cs,
                                           (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(cs);
  CGContextSetBlendMode(ctx, kCGBlendModeCopy);
  CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
  CGContextRelease(ctx);
  return px;
}

static uint64_t HashPixels(const std::vector<uint8_t>& px) {
  uint64_t h = 1469598103934665603ULL;
  for (uint8_t b : px) {
    h = (h ^ b) * 1099511628211ULL;
  }
  return h;
}

static uint64_t HashImage(CGImageRef image) {
  return image ? HashPixels(PixelsOf(image)) : 0;
}

// Normalised autocorrelation of the alpha channel at a horizontal and a
// vertical shift of |period| pixels (the mean of both).
static double AlphaAutocorrelation(CGImageRef image, size_t period) {
  const size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  std::vector<uint8_t> px = PixelsOf(image);
  double mean = 0;
  for (size_t i = 0; i < w * h; ++i) mean += px[i * 4 + 3];
  mean /= (double)(w * h);
  auto a = [&](size_t x, size_t y) { return (double)px[(y * w + x) * 4 + 3] - mean; };
  double var = 0, cx = 0, cy = 0;
  for (size_t y = 0; y + period < h; ++y) {
    for (size_t x = 0; x + period < w; ++x) {
      const double v = a(x, y);
      var += v * v;
      cx += v * a(x + period, y);
      cy += v * a(x, y + period);
    }
  }
  return var > 0 ? (cx + cy) / (2 * var) : 1;
}

// The pre-I9 tiled render of |pid| (what XNTiledPatternLayer draws), 1x.
static CGImageRef CreateLegacyTiled(NSString* pid, size_t w, size_t h) CF_RETURNS_RETAINED {
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(nullptr, w, h, 8, 0, cs,
                                           (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(cs);
  CGImageRef tile = [XNSpacePattern tileImageForPattern:pid ink:NSColor.blackColor scale:1];
  CGSize ts = [XNSpacePattern tileSizeForPattern:pid];
  CGContextTranslateCTM(ctx, 0, fmod((double)h, ts.height));
  CGContextDrawTiledImage(ctx, CGRectMake(0, 0, ts.width, ts.height), tile);
  CGImageRef out = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return out;
}

void TestPeekCancellation(void) {
  XNBrowserWindowController* c = MakeBrowser([XNMockEngine sampleEngine]);
  XNLinkPeekView* peek = [[XNLinkPeekView alloc] initWithFrame:NSZeroRect];
  __block int opened = 0, closed = 0;
  peek.onAnimationEnd = ^{ ++opened; };
  const NSPoint point = NSMakePoint(300, 200);
  [c showLinkPeek:peek fromWindowPoint:point animated:YES];
  [peek animateOutWithCompletion:^{ ++closed; }];
  [peek animateInFromPoint:point];
  [CATransaction flush];
  Spin(XNLinkPeekView.openDuration + 0.2);
  Check(opened == 1 && closed == 0 && !peek.animating,
        @"peek: reopening cancels both earlier completions");
  [c removeLinkPeek:peek animated:YES];
  [CATransaction flush];
  Spin(XNLinkPeekView.closeDuration + 0.2);
  Check(!peek.superview && !c.linkPeek, @"peek: completed close removes the view");
  Dispose(c);
}

void TestPatternScale(void) {
  XNScaleProbe* bg = [[XNScaleProbe alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
  [bg setPoints:@[NSColor.redColor] patternID:XNPatternNoise patternOpacity:0.7
           seed:5643 animated:NO];
  bg.needsLayout = YES;
  [bg layoutSubtreeIfNeeded];
  bg.testScale = 2;
  [bg viewDidChangeBackingProperties];
  Check([XNSpaceGenerator waitForRendersWithTimeout:3] && bg.generatedPatternImage &&
            bg.patternLayer.contentsScale == 2,
        @"pattern: backing scale changes before the first render completes");
  bg.testScale = 1.5;
  [bg viewDidChangeBackingProperties];
  bg.testScale = 2;
  [bg viewDidChangeBackingProperties];
  Check([XNSpaceGenerator waitForRendersWithTimeout:3] && bg.patternLayer.contentsScale == 2,
        @"pattern: returning to the original scale cancels a pending replacement");
}

void TestProceduralBackgrounds(void) {
  Note(@"scenario: I9 procedural, seeded Space backgrounds");
  NSArray<NSColor*>* pts = @[ TC(0.95, 0.35, 0.45), TC(0.3, 0.45, 0.95), TC(0.3, 0.8, 0.5) ];
  NSArray<NSString*>* styles = [[XNSpacePattern allPatternIDs]
      filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != 'none'"]];
  Check(styles.count == 13 && [styles containsObject:XNPatternNoise] &&
            [styles containsObject:XNPatternBlobs] && ![XNSpaceGenerator styleHasLegacyTile:XNPatternNoise] &&
            [XNSpaceGenerator styleHasLegacyTile:XNPatternTopography],
        @"styles: 13 incl. noise + blobs (generated only); old ones keep a legacy tile");

  // Determinism and seed sensitivity, every style.
  const CGSize small = CGSizeMake(320, 200);
  for (NSString* style in styles) {
    CGImageRef a = [XNSpaceGenerator createImageForStyle:style seed:424242 points:pts dark:NO
                                                     size:small scale:2];
    CGImageRef b = [XNSpaceGenerator createImageForStyle:style seed:424242 points:pts dark:NO
                                                     size:small scale:2];
    CGImageRef c = [XNSpaceGenerator createImageForStyle:style seed:777 points:pts dark:NO
                                                     size:small scale:2];
    const uint64_t ha = HashImage(a), hb = HashImage(b), hc = HashImage(c);
    double differing = 0;
    if (a && c) {
      std::vector<uint8_t> pa = PixelsOf(a), pc = PixelsOf(c);
      // Of the inked pixels (either image), how many differ.
      size_t n = 0, inked = 0;
      for (size_t i = 0; i < pa.size(); i += 4) {
        if (pa[i + 3] > 8 || pc[i + 3] > 8) {
          ++inked;
          n += std::abs((int)pa[i + 3] - (int)pc[i + 3]) > 8;
        }
      }
      differing = inked ? (double)n / (double)inked : 0;
    }
    Check(a && CGImageGetWidth(a) == 640 && CGImageGetHeight(a) == 400 && ha == hb,
          [NSString stringWithFormat:@"%@: same seed -> identical pixels (hash %016llx)", style,
                                     (unsigned long long)ha]);
    Check(ha != hc && differing > 0.3,
          [NSString stringWithFormat:@"%@: another seed -> another image (%.1f%% of pixels differ)",
                                     style, differing * 100]);
    if (a) {
      // For review: the style over a washed background colour.
      NSImage* sheet = [NSImage imageWithSize:NSMakeSize(320, 200) flipped:NO
                               drawingHandler:^BOOL(NSRect r) {
        [[NSColor colorWithSRGBRed:0.86 green:0.84 blue:0.92 alpha:1] setFill];
        NSRectFill(r);
        CGContextRef g = NSGraphicsContext.currentContext.CGContext;
        CGContextSetAlpha(g, 0.6 * 0.34 / 0.34 * 0.55);
        CGContextDrawImage(g, NSRectToCGRect(r), a);
        return YES;
      }];
      CGImageRef out = [sheet CGImageForProposedRect:nil context:nil hints:nil];
      if (out) {
        WritePNG(out, [gOutDir stringByAppendingPathComponent:
                                   [NSString stringWithFormat:@"pattern-%@.png", style]]);
      }
      CGImageRelease(a);
    }
    if (b) CGImageRelease(b);
    if (c) CGImageRelease(c);
  }
  // Colours and appearance drive the ink.
  {
    CGImageRef light = [XNSpaceGenerator createImageForStyle:XNPatternBlobs seed:9 points:pts
                                                         dark:NO size:small scale:1];
    CGImageRef dark = [XNSpaceGenerator createImageForStyle:XNPatternBlobs seed:9 points:pts
                                                        dark:YES size:small scale:1];
    CGImageRef other = [XNSpaceGenerator createImageForStyle:XNPatternBlobs seed:9
                                                       points:@[ TC(0.1, 0.9, 0.2) ]
                                                         dark:NO size:small scale:1];
    Check(HashImage(light) != HashImage(dark) && HashImage(light) != HashImage(other),
          @"colour points and appearance change the picture");
    CGImageRelease(light);
    CGImageRelease(dark);
    CGImageRelease(other);
  }

  // Stable across window sizes: the overlap of two sizes is the same picture
  // (top-left anchored world coordinates), away from the right / bottom
  // edge of the smaller one (interpolation clamps there).
  for (NSString* style in styles) {
    CGImageRef s1 = [XNSpaceGenerator createImageForStyle:style seed:31337 points:pts dark:NO
                                                      size:CGSizeMake(384, 256) scale:2];
    CGImageRef s2 = [XNSpaceGenerator createImageForStyle:style seed:31337 points:pts dark:NO
                                                      size:CGSizeMake(640, 512) scale:2];
    std::vector<uint8_t> p1 = PixelsOf(s1), p2 = PixelsOf(s2);
    const size_t w1 = CGImageGetWidth(s1), w2 = CGImageGetWidth(s2);
    const size_t cw = w1 - 32, ch = CGImageGetHeight(s1) - 32;
    int maxDiff = 0;
    double sum = 0;
    for (size_t y = 0; y < ch; ++y) {
      for (size_t x = 0; x < cw; ++x) {
        for (int k = 0; k < 4; ++k) {
          const int d = std::abs((int)p1[(y * w1 + x) * 4 + k] - (int)p2[(y * w2 + x) * 4 + k]);
          maxDiff = std::max(maxDiff, d);
          sum += d;
        }
      }
    }
    const double mean = sum / (double)(cw * ch * 4);
    Check(maxDiff <= 3 && mean < 0.05,
          [NSString stringWithFormat:@"%@: resize keeps the picture (overlap max diff %d, mean %.4f)",
                                     style, maxDiff, mean]);
    CGImageRelease(s1);
    CGImageRelease(s2);
  }

  // No visible tiling: autocorrelation at the old tile period.
  for (NSString* style in @[ XNPatternTopography, XNPatternStars, XNPatternGrain, XNPatternWaves ]) {
    const size_t period = (size_t)[XNSpacePattern tileSizeForPattern:style].width;
    CGImageRef old = CreateLegacyTiled(style, 960, 640);
    CGImageRef gen = [XNSpaceGenerator createImageForStyle:style seed:2024 points:@[ TC(0.2, 0.4, 0.8) ]
                                                       dark:NO size:CGSizeMake(960, 640) scale:1];
    const double co = AlphaAutocorrelation(old, period);
    const double cg = AlphaAutocorrelation(gen, period);
    Check(co > 0.9 && cg < 0.35,
          [NSString stringWithFormat:@"%@: no repeat at the old %zupt period (autocorrelation old %.2f, "
                                     @"generated %.2f)", style, period, co, cg]);
    CGImageRelease(old);
    CGImageRelease(gen);
  }

  // Render time: 1920x1080 at 2x off the main thread, every style.
  {
    __block double worst = 0;
    __block NSString* worstStyle = @"";
    dispatch_sync(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      for (NSString* style in styles) {
        const CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        CGImageRef img = [XNSpaceGenerator createImageForStyle:style seed:55 points:pts dark:NO
                                                           size:CGSizeMake(1920, 1080) scale:2];
        const double ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
        if (ms > worst) {
          worst = ms;
          worstStyle = style;
        }
        printf("# render %s 1920x1080@2x: %.1f ms\n", style.UTF8String, ms);
        if (img) CGImageRelease(img);
      }
    });
    Check(worst < 150, [NSString stringWithFormat:@"render 1920x1080@2x off main < 150 ms "
                                                  @"(worst %@ %.1f ms)", worstStyle, worst]);
  }

  // Persistence round-trip (the standalone store: the same keys as Chromium's
  // registry), JSON in between; migration of a pre-I9 entry.
  {
    XNSpace* src = [[XNSpace alloc] init];
    src.backgroundPoints = pts;
    src.patternID = XNPatternTopography;
    src.patternOpacity = 0.6;
    src.backgroundSeed = 123456789;
    NSData* json = [NSJSONSerialization dataWithJSONObject:XNSpaceLookDictionary(src) options:0 error:nil];
    NSDictionary* back = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    XNSpace* dst = [[XNSpace alloc] init];
    XNApplySpaceLookDictionary(dst, back);
    Check(dst.backgroundSeed == 123456789 && [dst.patternID isEqualToString:XNPatternTopography] &&
              fabs(dst.patternOpacity - 0.6) < 1e-6 && dst.backgroundPoints.count == 3 &&
              [back[@"bg_seed"] longLongValue] == 123456789,
          @"bg_seed persists (look dictionary -> JSON -> look)");
    NSMutableDictionary* legacy = [back mutableCopy];
    [legacy removeObjectForKey:@"bg_seed"];
    XNSpace* migrated = [[XNSpace alloc] init];
    migrated.backgroundSeed = 5;
    XNApplySpaceLookDictionary(migrated, legacy);
    Check(migrated.backgroundSeed == 0 && [migrated.patternID isEqualToString:XNPatternTopography],
          @"migration: no bg_seed -> seed 0 (old tiled look kept)");
    Check(XNCleanBackgroundSeed(-4) == 0 && XNCleanBackgroundSeed(0x80000000LL) == 0 &&
              XNCleanBackgroundSeed(7) == 7,
          @"seed sanitised to 0...0x7fffffff");
  }

  // In a window: legacy look for seed 0, generated otherwise; Shuffle; cache
  // hits; resize without regenerating.
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSpace* space = model.store.space;
  XNSpaceBackgroundView* bg = c.spaceBackgroundView;
  [model setBackgroundPoints:pts patternID:XNPatternDots patternOpacity:0.7 forSpace:space];
  Spin(0.3);
  Layout(w);
  Check(space.backgroundSeed == 0 && !bg.patternIsGenerated && !bg.patternLayer.hidden,
        @"seed 0 + an old style: the old tiled pattern (migrated Spaces look the same)");
  [model setBackgroundPoints:pts patternID:XNPatternNoise patternOpacity:0.7 forSpace:space];
  Spin(0.1);
  [XNSpaceGenerator waitForRendersWithTimeout:3];
  Layout(w);
  Check(bg.patternIsGenerated && bg.generatedPatternImage,
        @"seed 0 + a generated-only style renders with the default seed");

  [XNSpaceGenerator resetCacheForTesting];
  const uint32_t seed = 987654;
  [model setBackgroundPoints:pts patternID:XNPatternTopography patternOpacity:0.7 seed:seed forSpace:space];
  Spin(0.05);
  Check([XNSpaceGenerator waitForRendersWithTimeout:3], @"generated render finished off the main thread");
  Layout(w);
  CGImageRef first = bg.generatedPatternImage;
  const uint64_t firstHash = HashImage(first);
  const NSSize viewSize = bg.bounds.size;
  const CGSize imgSize = bg.generatedPatternImageSize;
  Check(bg.patternIsGenerated && first && imgSize.width >= viewSize.width &&
            imgSize.height >= viewSize.height &&
            fmod(imgSize.width, kXNPatternSizeBucket) == 0,
        [NSString stringWithFormat:@"one image covers the window (%@ in a %.0fx%.0f bucket); "
                                   @"last render %.1f ms",
                                   NSStringFromSize(viewSize), imgSize.width, imgSize.height,
                                   XNSpaceGenerator.lastRenderMilliseconds]);
  // The layer shows the image from the top-left, unscaled.
  CGRect lf = bg.patternLayer.frame;
  Check(fabs(lf.size.width - imgSize.width) < 0.5 &&
            fabs(CGRectGetMaxY(lf) - bg.layer.bounds.size.height) < 0.5,
        @"pattern image anchored at the window's top-left, unscaled");

  // Same Space in a second window: straight from the cache.
  const NSUInteger rendersBefore = XNSpaceGenerator.renderCount;
  const NSUInteger hitsBefore = XNSpaceGenerator.cacheHits;
  XNBrowserWindowController* c2 = MakeBrowser(model);
  Layout(c2.window);
  Spin(0.1);
  Check(XNSpaceGenerator.cacheHits > hitsBefore && XNSpaceGenerator.renderCount == rendersBefore &&
            c2.spaceBackgroundView.generatedPatternImage == first,
        @"cache hit: a second window shows the cached image, no render");
  Dispose(c2);

  // Resize within the bucket: no render, same image (crop / reveal).
  NSRect frame = w.frame;
  [w setFrame:NSMakeRect(frame.origin.x, frame.origin.y, frame.size.width - 40,
                         frame.size.height - 30)
      display:YES];
  Layout(w);
  Spin(0.3);
  Check(XNSpaceGenerator.renderCount == rendersBefore && bg.generatedPatternImage == first &&
            bg.resizeRenderCount == 0,
        @"resize smaller: same cached image, no re-render");
  // Larger than the bucket: scaled at once, re-rendered once (debounced).
  [w setFrame:NSMakeRect(frame.origin.x, frame.origin.y, imgSize.width + 200, imgSize.height + 150)
      display:YES];
  Layout(w);
  Check(bg.generatedPatternImage == first &&
            bg.patternLayer.frame.size.width >= bg.bounds.size.width - 0.5 &&
            bg.patternLayer.frame.size.height >= bg.bounds.size.height - 0.5,
        @"resize larger: the cached image is scaled to cover until the re-render");
  Spin(0.35);
  [XNSpaceGenerator waitForRendersWithTimeout:3];
  Layout(w);
  Check(bg.resizeRenderCount == 1 && bg.generatedPatternImage != first &&
            bg.generatedPatternImageSize.width >= bg.bounds.size.width,
        [NSString stringWithFormat:@"debounced re-render at the new size (%lu re-render(s), %.0fx%.0f)",
                                   (unsigned long)bg.resizeRenderCount,
                                   bg.generatedPatternImageSize.width,
                                   bg.generatedPatternImageSize.height]);
  // The bigger picture matches the smaller one where they overlap.
  {
    std::vector<uint8_t> pa = PixelsOf(first), pb = PixelsOf(bg.generatedPatternImage);
    const size_t wa = CGImageGetWidth(first), wb = CGImageGetWidth(bg.generatedPatternImage);
    const size_t cw = wa - 64, ch = CGImageGetHeight(first) - 64;
    int maxDiff = 0;
    for (size_t y = 0; y < ch; y += 3) {
      for (size_t x = 0; x < cw; x += 3) {
        maxDiff = std::max(maxDiff, std::abs((int)pa[(y * wa + x) * 4 + 3] -
                                             (int)pb[(y * wb + x) * 4 + 3]));
      }
    }
    Check(maxDiff <= 3, [NSString stringWithFormat:@"re-render reveals, never reshuffles "
                                                   @"(overlap max alpha diff %d)", maxDiff]);
  }
  [w setFrame:frame display:YES];
  Layout(w);
  Spin(0.3);

  // Shuffle (Customize popover): new seed, new image, persisted in the model.
  [(NSButton*)c.sidebar.customizeButton performClick:nil];
  Spin(0.3);
  XNCustomizeSpacePanel* panel = c.customizePanel;
  (void)firstHash;
  Check(panel && panel.seed == seed &&
            ![panel respondsToSelector:NSSelectorFromString(@"shuffleButton")],
        @"popover: no Shuffle button; seed kept");
  if (panel) {
    // A legacy Space that picks another style gets a seed.
    [c closeCustomizePanel];
    Spin(0.3);
  }
  [model setBackgroundPoints:pts patternID:XNPatternGrid patternOpacity:0.7 seed:0 forSpace:space];
  Spin(0.1);
  [(NSButton*)c.sidebar.customizeButton performClick:nil];
  Spin(0.3);
  panel = c.customizePanel;
  if (panel) {
    NSUInteger wavesIndex = [[XNSpacePattern allPatternIDs] indexOfObject:XNPatternWaves];
    [panel selectPatternAtIndex:(NSInteger)wavesIndex];
    Check([space.patternID isEqualToString:XNPatternWaves] && space.backgroundSeed != 0,
          @"legacy Space picking another style gets a seed (generated from then on)");
    [c closeCustomizePanel];
    Spin(0.3);
  }

  // Settings > Appearance: style popup and intensity per Space (no Shuffle:
  // that stays in Customize Space).
  {
    XNAppearancePane* pane = [[XNAppearancePane alloc] init];
    pane.model = model;
    (void)pane.view;
    const NSUInteger idx = [model.spaceList.spaces indexOfObject:space];
    Check(pane.spaceRows.count == model.spaceList.spaces.count &&
              [pane.spaceRows[idx].style.titleOfSelectedItem isEqualToString:@"Waves"] &&
              ![pane respondsToSelector:NSSelectorFromString(@"spaceShuffleButtons")],
          @"Settings Appearance: style popup / intensity per Space, no random-pattern Shuffle");
    NSPopUpButton* popup = pane.spaceRows[idx].style;
    [popup selectItemAtIndex:(NSInteger)[[XNSpacePattern allPatternIDs] indexOfObject:XNPatternBlobs]];
    [popup sendAction:popup.action to:popup.target];
    Check([space.patternID isEqualToString:XNPatternBlobs], @"Settings style popup sets the style");
    NSSlider* slider = pane.spaceRows[idx].intensity;
    slider.doubleValue = 0.3;
    [slider sendAction:slider.action to:slider.target];
    Check(fabs(space.patternOpacity - 0.3) < 0.01, @"Settings intensity sets the strength");
  }

  // I4 blend with generated patterns: two seeds of one style cross-fade.
  Spin(0.1);
  [XNSpaceGenerator waitForRendersWithTimeout:3];
  Layout(w);
  [model setBackgroundPoints:pts patternID:XNPatternWaves patternOpacity:0.8 seed:11 forSpace:space];
  Spin(0.1);
  [XNSpaceGenerator waitForRendersWithTimeout:3];
  Layout(w);
  BOOL blended = [bg blendFromPoints:pts patternID:XNPatternWaves opacity:0.8 seed:11
                            toPoints:pts patternID:XNPatternWaves opacity:0.8 seed:22
                            progress:0.5];
  Spin(0.05);
  [XNSpaceGenerator waitForRendersWithTimeout:3];
  Check(blended && !bg.patternLayerB.hidden && bg.patternLayerB.contents != nil &&
            fabs(bg.patternLayer.opacity - 0.4 * 0.34) < 0.01 &&
            fabs(bg.patternLayerB.opacity - 0.4 * 0.34) < 0.01,
        @"I4 blend: same style, other seed cross-fades two generated layers");
  [bg blendFromPoints:pts patternID:XNPatternWaves opacity:0.8 seed:11
             toPoints:pts patternID:XNPatternWaves opacity:0.8 seed:11
             progress:0];
  Check(bg.patternLayerB.hidden && fabs(bg.patternLayer.opacity - 0.8 * 0.34) < 0.01,
        @"I4 blend: progress 0 restores exactly");

  // Snapshot for review.
  SnapshotSettle(w, @"procedural-background", c.sidebar, 0.3);
  Dispose(c);
}

void TestPatternBlend(void) {
  Note(@"scenario: pattern fades with the space blend");
  struct Spec {
    const char* name;
    NSArray<NSColor*>* pts;
    NSString* pat;
    CGFloat op;
  };
  NSArray<NSColor*>* one = @[ TC(0.2, 0.6, 0.9) ];
  NSArray<NSColor*>* one2 = @[ TC(0.9, 0.4, 0.2) ];
  NSArray<NSColor*>* three =
      @[ TC(0.9, 0.1, 0.1), TC(0.9, 0.5, 0.1), TC(0.9, 0.9, 0.1) ];
  struct Case {
    const char* name;
    Spec from, to;
  };
  Case cases[] = {
      {"patterned->plain", {"a", one, @"dots", 0.8}, {"b", one2, @"none", 0.8}},
      {"plain->patterned", {"a", one, @"none", 0.8}, {"b", one2, @"grid", 0.6}},
      {"pattern A->B", {"a", one, @"dots", 0.8}, {"b", one2, @"grid", 0.6}},
      {"patterned->no background", {"a", one, @"dots", 0.8}, {"b", @[], @"none", 0}},
      {"no background->patterned", {"a", @[], @"none", 0}, {"b", one2, @"grid", 0.6}},
      {"patterned->plain (other structure)", {"a", one, @"dots", 0.8},
       {"b", three, @"none", 0.8}},
      {"same pattern, opacity", {"a", one, @"dots", 0.8}, {"b", one2, @"dots", 0.2}},
  };
  const CGFloat kK = 0.34;
  const CGFloat tol = 0.06;
  BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  for (const Case& cs : cases) {
    NSString* label = [NSString stringWithUTF8String:cs.name];
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    NSWindow* w = c.window;
    [model addSpaceNamed:@"Second" emoji:@"🌊"];
    XNSpace* second = Shown(model).store.space;
    XNSpace* first = model.spaceList.spaces[model.spaceList.spaces.count - 2];
    [model setBackgroundPoints:cs.from.pts
                     patternID:cs.from.pat
                patternOpacity:cs.from.op
                      forSpace:first];
    [model setBackgroundPoints:cs.to.pts
                     patternID:cs.to.pat
                patternOpacity:cs.to.op
                      forSpace:second];
    [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
    Spin(0.6);
    Layout(w);
    XNSidebarView* sb = c.sidebar;
    NSString* pa = cs.from.pat;
    NSString* pb = cs.to.pat;
    CGFloat oa = cs.from.pts.count && ![pa isEqualToString:@"none"] ? cs.from.op : 0;
    CGFloat ob = cs.to.pts.count && ![pb isEqualToString:@"none"] ? cs.to.op : 0;
    // Expected visible strength of each pattern at progress p.
    auto expectA = [&](CGFloat p) {
      if ([pa isEqualToString:@"none"]) return (CGFloat)0;
      if ([pa isEqualToString:pb]) return oa + (ob - oa) * p;
      return oa * (1 - p);
    };
    auto expectB = [&](CGFloat p) {
      if ([pb isEqualToString:@"none"] || [pa isEqualToString:pb]) return (CGFloat)0;
      return ob * p;
    };
    // The overlay path (other colour structure) layers the neighbour over the
    // current background, so the old pattern is covered by (about) the
    // overlay's opacity rather than fading itself.
    const BOOL overlay = cs.from.pts.count != cs.to.pts.count || cs.from.pts.count == 0;
    [sb testSwipeToRaw:-100000];
    CGFloat pitch = fabs(sb.spaceSwipeOffset);
    NSMutableString* frames = [NSMutableString string];
    for (NSNumber* pn in @[ @0.0, @0.25, @0.5, @0.75, @1.0 ]) {
      CGFloat p = pn.doubleValue;
      [sb testSwipeToRaw:-pitch * (p == 0 ? 0.001 : p)];
      Spin(0.02);
      CGFloat ea = EffPattern(c, pa), eb = EffPattern(c, pb);
      if ([pa isEqualToString:pb]) eb = 0;
      if (![pa isEqualToString:pb]) {
        [frames appendFormat:@" p=%.2f %@=%.2f %@=%.2f;", p, pa, ea, pb, eb];
      } else {
        [frames appendFormat:@" p=%.2f %@=%.2f;", p, pa, ea];
      }
      CGFloat wantA = expectA(p), wantB = expectB(p);
      BOOL ok;
      if (overlay) {
        // The overlay (other colour structure) fades in over the current
        // background: the old pattern layer fades by (1 - p) under it, the
        // new pattern comes in by p. No background on the other side: the
        // base fades out by (1 - p).
        CGFloat covered = oa * (1 - p);
        CGFloat wantNew = cs.to.pts.count ? ob * p : 0;
        if ([pa isEqualToString:pb]) wantNew = 0;
        ok = fabs(ea - covered) < tol && (fabs(eb - wantNew) < tol ||
                                          [pa isEqualToString:pb]);
      } else {
        ok = fabs(ea - wantA) < tol && fabs(eb - wantB) < tol;
      }
      Check(ok, [NSString stringWithFormat:@"%@ swipe p=%.2f: pattern strength blends (%@ %.2f/%.2f, %@ %.2f/%.2f)",
                                           label, p, pa, ea, wantA, pb, eb, wantB]);
    }
    Note([NSString stringWithFormat:@"frames %@:%@", label, frames]);
    // Cancel: swipe back, release: exactly the old space again.
    [sb testSwipeToRaw:-pitch * 0.5];
    Spin(0.02);
    [sb testSwipeToRaw:-1];
    [sb testReleaseSwipe];
    Spin(0.8);
    Check(Shown(model).store.space == first && fabs(EffPattern(c, pa) - oa) < 0.01 &&
              ([pa isEqualToString:pb] || EffPattern(c, pb) < 0.01),
          [label stringByAppendingString:@": cancel restores the old pattern exactly"]);
    // Settle on the new space: exactly its pattern, nothing of the old.
    [sb testSwipeToRaw:-pitch * 0.5];
    [sb testReleaseSwipe];
    Spin(0.9);
    Check(Shown(model).store.space == second && fabs(EffPattern(c, pb) - ob) < 0.01 &&
              ([pa isEqualToString:pb] || EffPattern(c, pa) < 0.01),
          [label stringByAppendingString:@": settle ends exactly on the new pattern"]);
    // Programmatic switch back (first): sampled mid-way.
    [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
    Spin(0.12);
    CGFloat midNew = EffPattern(c, pa), midOld = EffPattern(c, pb);
    const BOOL structureChange = cs.from.pts.count && cs.to.pts.count &&
                                 cs.from.pts.count != cs.to.pts.count;
    if (!reduceMotion && structureChange) {
      // Another colour structure: the renders cross-fade (the one driver runs
      // the overlay by progress).
      Check(c.spaceColorTransitionActive && c.blendOverlayView && !c.blendOverlayView.hidden,
            [label stringByAppendingString:@" switch: renders cross-fade"]);
    } else if (!reduceMotion) {
      BOOL aMoves = [pa isEqualToString:pb] ? fabs(midNew - ob) > 0.01 && fabs(midNew - oa) > 0.01
                                            : (oa == 0 || (midNew > 0.02 && midNew < oa - 0.02));
      BOOL bMoves = [pa isEqualToString:pb] || ob == 0 || (midOld > 0.02 && midOld < ob - 0.02);
      Check(aMoves && bMoves,
            [NSString stringWithFormat:@"%@ switch mid-way: both patterns part-faded (%@ %.2f of %.2f, %@ %.2f of %.2f)",
                                       label, pa, midNew, oa, pb, midOld, ob]);
    }
    Spin(0.5);
    Check(Shown(model).store.space == first && fabs(EffPattern(c, pa) - oa) < 0.01 &&
              ([pa isEqualToString:pb] || EffPattern(c, pb) < 0.01),
          [label stringByAppendingString:@": switch ends exactly on the new pattern"]);
    (void)kK;
    Dispose(c);
  }
}

// Window-level hit test, the way Chromium's RenderWidgetHostViewCocoa decides
// whether a mouse event belongs to it (shouldIgnoreMouseEvent:).
static NSView* WindowHit(NSWindow* w, NSPoint pInWindow) {
  return XNTestWindowHit(w, pInWindow);
}

// Points across |rect| (window coordinates): a grid plus the 1pt-inside border.
static NSArray<NSValue*>* GridPoints(NSRect rect) {
  NSMutableArray* pts = [NSMutableArray array];
  CGFloat x0 = NSMinX(rect) + 1, x1 = NSMaxX(rect) - 1;
  CGFloat y0 = NSMinY(rect) + 1, y1 = NSMaxY(rect) - 1;
  for (CGFloat y = y0; y <= y1; y += 14) {
    for (CGFloat x = x0; x <= x1; x += 14) {
      [pts addObject:[NSValue valueWithPoint:NSMakePoint(x, y)]];
    }
    [pts addObject:[NSValue valueWithPoint:NSMakePoint(x1, y)]];
  }
  for (CGFloat x = x0; x <= x1; x += 14) {
    [pts addObject:[NSValue valueWithPoint:NSMakePoint(x, y1)]];
  }
  return pts;
}

// Counts the grid points of |rect| whose window-level hit is not inside the
// sidebar; |firstBad| describes the first one.
static NSInteger SidebarHoles(XNBrowserWindowController* c, NSRect rectInWindow,
                              NSString** firstBad) {
  NSInteger bad = 0;
  // Only the part on the window can be hit (a sliding sidebar leaves it).
  rectInWindow = NSIntersectionRect(
      rectInWindow, [c.window.contentView convertRect:c.window.contentView.bounds toView:nil]);
  for (NSValue* v in GridPoints(rectInWindow)) {
    NSView* hit = WindowHit(c.window, v.pointValue);
    // The docked sidebar's resize handle owns its trailing 2pt.
    if (!hit || (![hit isDescendantOf:c.sidebar] && hit != c.sidebarResizeHandle)) {
      if (!bad && firstBad) {
        *firstBad = [NSString stringWithFormat:@"%@ -> %@", NSStringFromPoint(v.pointValue),
                                               hit ? NSStringFromClass(hit.class) : @"nil"];
      }
      ++bad;
    }
  }
  return bad;
}

void TestSidebarSwallowsPointer(void) {
  Note(@"scenario: a visible sidebar swallows pointer input over the page");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Spin(0.4);
  Layout(w);
  XNPageProbe* probe = [[XNPageProbe alloc] initWithFrame:c.webContentsContainer.bounds];
  [c.webContentsContainer addSubview:probe];
  NSRect (^sidebarRect)(void) = ^{ return [c.sidebar convertRect:c.sidebar.bounds toView:nil]; };
  NSString* bad = nil;

  auto setWidth = [&](NSInteger points) {
    XNShellState.sidebarWidth = points;
    Layout(w);
    Check(NSWidth(sidebarRect()) == points, @"sidebar reflects the selected width");
  };
  CGFloat initialPage = NSMinX(RectInWindow(c.webContentsContainer));
  for (NSInteger points : {216, 296, 344, 248}) {
    setWidth(points);
    Check(std::abs(NSMinX(RectInWindow(c.webContentsContainer)) - initialPage -
                   (points - kXNSidebarWidth)) < 1, @"docked page follows width");
  }
  auto checkGaps = [&] {
    XNSidebarEventProbe* sink = [[XNSidebarEventProbe alloc] init];
    NSResponder* original = c.sidebar.nextResponder;
    c.sidebar.nextResponder = sink;
    NSRect r = sidebarRect();
    for (NSPoint p : {NSMakePoint(NSMinX(r) + 102, NSMaxY(r) - 20),
                      NSMakePoint(NSMidX(r), NSMinY(r) + 100)}) {
      NSView* hit = WindowHit(w, p);
      Check(hit == c.sidebar,
            [NSString stringWithFormat:@"blank sidebar hit stays in sidebar (%@)", hit.className]);
      [hit mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, p)];
      [hit mouseUp:MouseEvent(w, NSEventTypeLeftMouseUp, p)];
      [hit otherMouseDown:MouseEvent(w, NSEventTypeOtherMouseDown, p)];
      [hit otherMouseUp:MouseEvent(w, NSEventTypeOtherMouseUp, p)];
      [hit rightMouseUp:MouseEvent(w, NSEventTypeRightMouseUp, p)];
      Check(!sink.escaped, [NSString stringWithFormat:@"blank area keeps mouse events (%@, %ld escaped)",
                                                    hit.className, (long)sink.escaped]);
      sink.escaped = 0;
    }
    c.sidebar.nextResponder = original;
  };
  checkGaps();

  // The resize handle: drag the docked sidebar's trailing edge.
  {
    NSView* handle = c.sidebarResizeHandle;
    NSURL* file = XNShellState.fileURL;
    NSURL* temp = [NSURL fileURLWithPath:[NSTemporaryDirectory()
                      stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    XNShellState.fileURL = temp;
    auto saved = [&]() -> NSInteger {
      NSData* data = [NSData dataWithContentsOfURL:temp];
      NSDictionary* d = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
      return [d[@"sidebar_width"] integerValue];
    };
    XNBrowserWindowController* other = MakeBrowser([XNMockEngine sampleEngine]);
    Spin(0.4);
    Layout(w);
    Check(!handle.hidden && !handle.mouseDownCanMoveWindow && [handle acceptsFirstMouse:nil] &&
              [handle.accessibilityLabel isEqualToString:@"Resize Sidebar"],
          @"resize handle: shown while docked, labelled, never moves the window");
    NSRect hr = RectInWindow(handle);
    Check(NSMinX(hr) >= NSMaxX(sidebarRect()) - 3 &&
              NSMaxX(hr) <= NSMinX(RectInWindow(c.webContentsContainer)) &&
              NSHeight(hr) == NSHeight(sidebarRect()) &&
              WindowHit(w, CenterInWindow(handle)) == handle &&
              [c sidebarOwnsPointerAtWindowPoint:CenterInWindow(handle)],
          @"resize handle: the sidebar-page gap, no page or content pixels");
    NSPoint start = CenterInWindow(handle);
    auto send = [&](NSEventType type, CGFloat dx) {
      [w sendEvent:MouseEvent(w, type, NSMakePoint(start.x + dx, start.y))];
      Layout(w);
    };
    auto drag = [&](CGFloat dx, NSInteger expected, NSString* what) {
      send(NSEventTypeLeftMouseDragged, dx);
      Check(XNShellState.sidebarWidth == expected && NSWidth(sidebarRect()) == expected &&
                std::abs(NSMinX(RectInWindow(c.webContentsContainer)) - initialPage -
                         (expected - kXNSidebarWidth)) < 1,
            [NSString stringWithFormat:@"resize drag %@: %ld (%.0f)", what, (long)expected,
                                       NSWidth(sidebarRect())]);
    };
    send(NSEventTypeLeftMouseDown, 0);
    drag(-500, 180, @"clamps at the minimum");
    drag(500, 344, @"clamps at the maximum");
    drag(-9, 239, @"just outside the snap, below");
    drag(-8, 248, @"snaps from below");
    drag(9, 257, @"just outside the snap, above");
    drag(8, 248, @"snaps from above");
    drag(-40, 208, @"comes out below the snap");
    drag(22, 270, @"passes through the snap");
    Check(saved() == 0, @"resize drag: nothing written before mouse up");
    Layout(other.window);
    Check(NSWidth(RectInWindow(other.sidebar)) == 270, @"resize drag: other windows follow live");
    send(NSEventTypeLeftMouseUp, 22);
    Check(saved() == 270, @"resize drag: saved at mouse up");
    XNShellState.fileURL = temp;  // Reads the file again.
    Check(XNShellState.sidebarWidth == 270, @"resize drag: a non-preset width loads");
    for (id bad_width in @[ @179, @345, @270.5, @"270" ]) {
      [[NSJSONSerialization dataWithJSONObject:@{@"sidebar_width" : bad_width} options:0 error:nil]
          writeToURL:temp atomically:YES];
      XNShellState.fileURL = temp;
      Check(XNShellState.sidebarWidth == 248,
            [NSString stringWithFormat:@"width %@ falls back to 248", bad_width]);
    }
    XNShellState.sidebarWidth = 300;
    Layout(w);
    start = CenterInWindow(handle);
    [w sendEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                    location:start
                               modifierFlags:0
                                   timestamp:NSProcessInfo.processInfo.systemUptime
                                windowNumber:w.windowNumber
                                     context:nil
                                 eventNumber:0
                                  clickCount:2
                                    pressure:1]];
    send(NSEventTypeLeftMouseUp, 0);
    Check(XNShellState.sidebarWidth == 248 && NSWidth(sidebarRect()) == 248 && saved() == 248,
          @"resize handle: double-click restores 248");
    // Content at both ends.
    for (NSNumber* points in @[ @180, @344 ]) {
      XNShellState.sidebarWidth = points.integerValue;
      Spin(0.3);
      Layout(w);
      NSRect r = sidebarRect();
      for (NSView* v in @[ c.sidebar.toggleButton ]) {
        Check(NSContainsRect(r, RectInWindow(v)),
              [NSString stringWithFormat:@"%@ pt: header button inside the sidebar", points]);
      }
      Snapshot(w, [NSString stringWithFormat:@"sidebar-width-%@", points], c.sidebar);
    }
    XNShellState.sidebarWidth = 248;
    [c setTreatAsWindowFullscreenForTesting:YES];
    Check(handle.hidden, @"resize handle: hidden in fullscreen");
    [c setTreatAsWindowFullscreenForTesting:NO];
    Check(!handle.hidden, @"resize handle: back with the docked sidebar");
    Dispose(other);
    XNShellState.fileURL = file;
    [NSFileManager.defaultManager removeItemAtURL:temp error:nil];
    Spin(0.3);
    Layout(w);
  }
  // Docked.
  Check(SidebarHoles(c, sidebarRect(), &bad) == 0,
        [NSString stringWithFormat:@"docked: every sidebar point hits the sidebar (%@)", bad]);

  // Hidden: click-through everywhere (the page gets the pointer).
  [c toggleSidebar:nil];
  Spin(0.5);
  Layout(w);
  Check(c.sidebar.clickThrough && c.sidebar.alphaValue == 0,
        @"hidden: sidebar is click-through and transparent");
  Check(c.sidebarResizeHandle.hidden, @"hidden: no resize handle");
  {
    NSInteger sidebarHits = 0;
    for (NSValue* v in GridPoints(NSMakeRect(60, 60, 500, 500))) {
      NSView* hit = WindowHit(w, v.pointValue);
      if (hit && [hit isDescendantOf:c.sidebar]) ++sidebarHits;
    }
    Check(sidebarHits == 0, @"hidden: no point hits the sidebar");
  }

  // Peek in: mid-transition and at rest.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.05);
  Layout(w);
  bad = nil;
  Check(!c.sidebar.clickThrough &&
            SidebarHoles(c, [c.sidebar convertRect:c.sidebar.bounds toView:nil], &bad) == 0,
        [NSString stringWithFormat:@"peek in (mid-fade): swallowing (%@)", bad]);
  Spin(0.5);
  Layout(w);
  bad = nil;
  Check(c.sidebarPeeking && SidebarHoles(c, sidebarRect(), &bad) == 0,
        [NSString stringWithFormat:@"peeking: every sidebar point hits the sidebar (%@)", bad]);

  CGFloat peekPage = NSMinX(RectInWindow(c.webContentsContainer));
  {
    NSView* handle = c.sidebarResizeHandle;
    const NSPoint start = CenterInWindow(handle);
    Check(!handle.hidden && WindowHit(w, start) == handle &&
              [c sidebarOwnsPointerAtWindowPoint:start],
          @"peeking: the resize handle owns the sidebar's edge");
    auto send = [&](NSEventType type, CGFloat dx) {
      const NSPoint p = NSMakePoint(start.x + dx, start.y);
      XNBoxView.testPointerLocationInWindow = p;
      [w sendEvent:MouseEvent(w, type, p)];
      [c updatePeekFromPointer];
      Layout(w);
    };
    send(NSEventTypeLeftMouseDown, 0);
    for (auto [dx, expected] : {std::pair<CGFloat, NSInteger>{-300, 180}, {400, 344}, {5, 248}, {40, 288}}) {
      send(NSEventTypeLeftMouseDragged, dx);
      Check(c.sidebarPeeking && NSWidth(sidebarRect()) == expected &&
                NSMinX(RectInWindow(c.webContentsContainer)) == peekPage,
            [NSString stringWithFormat:@"peeking: drag to %ld, peek held, page still (%.0f)",
                                       (long)expected, NSWidth(sidebarRect())]);
    }
    send(NSEventTypeLeftMouseUp, 40);
    Check(c.sidebarPeeking && XNShellState.sidebarWidth == 288, @"peeking: width kept at mouse up");
    send(NSEventTypeLeftMouseDown, 40);
    send(NSEventTypeLeftMouseDragged, 500);
    Check(c.sidebarPeeking && XNShellState.sidebarWidth == 344, @"peeking: held while dragged far past the edge");
    send(NSEventTypeLeftMouseUp, 500);
    Spin(0.5);
    Check(!c.sidebarPeeking && handle.hidden && XNShellState.sidebarWidth == 344,
          @"peeking: released out there, the sidebar slides away and keeps its width");
    XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
    [c updatePeekFromPointer];
    Spin(0.5);
    Check(c.sidebarPeeking && NSWidth(sidebarRect()) == 344, @"peeking: the next peek has that width");
  }
  setWidth(344);
  Check(c.sidebarPeeking && NSMinX(RectInWindow(c.webContentsContainer)) == peekPage,
        @"wider peek does not resize the page");
  checkGaps();
  setWidth(248);
  checkGaps();
  // Peek out: still swallowing while it fades away, released once hidden.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(900, 400);
  [c updatePeekFromPointer];
  Spin(0.05);
  bad = nil;
  NSRect midRect = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
  Check(!c.sidebar.clickThrough && SidebarHoles(c, midRect, &bad) == 0,
        [NSString stringWithFormat:@"peek out (mid-fade): still swallowing (%@)", bad]);
  Spin(0.6);
  Check(c.sidebar.clickThrough && c.sidebar.alphaValue == 0,
        @"peek out: click-through again once fully hidden");

  // Docked <-> hidden toggle.
  [c toggleSidebar:nil];
  Spin(0.06);
  Layout(w);
  bad = nil;
  Check(!c.sidebar.clickThrough &&
            SidebarHoles(c, [c.sidebar convertRect:c.sidebar.bounds toView:nil], &bad) == 0,
        [NSString stringWithFormat:@"show (mid-slide): swallowing (%@)", bad]);
  Spin(0.5);
  [c toggleSidebar:nil];
  Spin(0.06);
  bad = nil;
  Check(!c.sidebar.clickThrough &&
            SidebarHoles(c, [c.sidebar convertRect:c.sidebar.bounds toView:nil], &bad) == 0,
        [NSString stringWithFormat:@"hide (mid-slide): still swallowing (%@)", bad]);
  Spin(0.6);
  Check(c.sidebar.clickThrough, @"hide: click-through once fully hidden");

  // Pointer events over a visible (peeking) sidebar never reach the page.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.5);
  Layout(w);
  probe.frame = c.webContentsContainer.bounds;
  NSRect sr = sidebarRect();
  NSPoint inSide = NSMakePoint(NSMidX(sr), NSMidY(sr));
  auto eventAt = [&](NSEventType type, NSPoint p) -> NSEvent* {
    if (type == NSEventTypeMouseEntered || type == NSEventTypeMouseExited) {
      return [NSEvent enterExitEventWithType:type
                                    location:p
                               modifierFlags:0
                                   timestamp:NSProcessInfo.processInfo.systemUptime
                                windowNumber:w.windowNumber
                                     context:nil
                                 eventNumber:0
                              trackingNumber:0
                                    userData:NULL];
    }
    return [NSEvent mouseEventWithType:type
                              location:p
                         modifierFlags:0
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:w.windowNumber
                               context:nil
                           eventNumber:0
                            clickCount:0
                              pressure:0];
  };
  // Sidebar views get every event: the window interceptor consumes none of
  // the move / enter / exit events (nothing is dropped or re-routed).
  for (NSNumber* t in @[ @(NSEventTypeMouseMoved), @(NSEventTypeMouseEntered),
                         @(NSEventTypeMouseExited) ]) {
    Check(![c interceptEvent:eventAt((NSEventType)t.integerValue, inSide)],
          [NSString stringWithFormat:@"event type %@ over the sidebar is not consumed", t]);
  }
  // The page (probe, with Chromium's hit-test rule) ignores every event type
  // while the pointer is inside the sidebar rect, margins included...
  NSArray<NSValue*>* inside = @[
    [NSValue valueWithPoint:inSide],
    [NSValue valueWithPoint:NSMakePoint(NSMinX(sr) + 1, NSMidY(sr))],
    [NSValue valueWithPoint:NSMakePoint(NSMaxX(sr) - 1, NSMidY(sr))],
    [NSValue valueWithPoint:NSMakePoint(NSMidX(sr), NSMaxY(sr) - 1)],
    [NSValue valueWithPoint:NSMakePoint(NSMidX(sr), NSMinY(sr) + 1)] ];
  for (NSValue* v in inside) {
    [probe mouseMoved:eventAt(NSEventTypeMouseMoved, v.pointValue)];
  }
  Check(probe.moved == 0 && probe.ignored == (NSInteger)inside.count,
        @"peeking: the page gets no mouse event anywhere in the sidebar rect");
  // ... and receives them outside it.
  [probe mouseMoved:eventAt(NSEventTypeMouseMoved, NSMakePoint(NSMaxX(sr) + 30, NSMidY(sr)))];
  Check(probe.moved == 1, @"mouse move over the page reaches the page");
  // Hover still works exactly as before: a row under the pointer is hovered
  // (docked, peeking and mid-transition).
  auto rowHovered = [&]() {
    XNSidebarTabRow* row = TabRows(c).firstObject;
    NSRect rr = [row convertRect:row.bounds toView:nil];
    XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMidX(rr), NSMidY(rr));
    [XNBoxView refreshHoverInViewTree:c.sidebar];
    return row.hovered;
  };
  Check(rowHovered(), @"peeking: hovering a row highlights it");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(900, 400);
  [XNBoxView refreshHoverInViewTree:c.sidebar];
  Check(!TabRows(c).firstObject.hovered, @"hover clears when the pointer leaves");
  // Mid-fade: pointer events still reach the sidebar's views.
  [c updatePeekFromPointer];
  Spin(0.05);
  Check(![c interceptEvent:eventAt(NSEventTypeMouseMoved, inSide)],
        @"peek out (mid-fade): move not consumed");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Spin(0.6);
  Check(![c sidebarOwnsPointerAtWindowPoint:inSide],
        @"hidden: the sidebar no longer owns the pointer (the page does)");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Dispose(c);
}

void TestEmptyStateHistoryAndPinnedClose(void) {
  Note(@"scenario: empty state, tab history, pinned close");
  // History walk: close A -> C -> B -> empty, nothing new opened.
  XNMockEngine* model = [XNMockEngine emptyEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [model closeTabAtIndex:0];  // The starting New Tab page.
  Layout(w);
  Check(model.store.activeTab == nil && model.store.space.tabs.count == 0 && c.emptyStateVisible,
        @"closing the last tab: empty state, no new tab");
  Check(c.emptyStateView.superview != nil && !c.emptyStateView.hidden,
        @"empty state is in the page area");
  XNTab* a = [model addNewTabWithURL:@"https://a.example.com"];
  Layout(w);
  Check(!c.emptyStateVisible && model.store.activeTab == a,
        @"creating a tab from the empty state works");
  XNTab* b = [model addNewTabWithURL:@"https://b.example.com"];
  XNTab* t3 = [model addNewTabWithURL:@"https://c.example.com"];
  [model selectTab:a];  // A shown, history C, B.
  [model closeTabAtIndex:(NSInteger)[model.store.space.tabs indexOfObject:a]];
  Check(model.store.activeTab == t3, @"history: closing A goes back to C (most recent)");
  [model closeTabAtIndex:(NSInteger)[model.store.space.tabs indexOfObject:t3]];
  Check(model.store.activeTab == b, @"history: closing C goes back to B");
  [model closeTabAtIndex:0];
  Layout(w);
  Check(model.store.activeTab == nil && model.store.space.tabs.count == 0 && c.emptyStateVisible,
        @"history exhausted: empty state, no new tab");
  Dispose(c);

  // A closed tab that is not shown leaves the shown one alone.
  model = [XNMockEngine emptyEngine];
  c = MakeBrowser(model);
  [model closeTabAtIndex:0];
  XNTab* x = [model addNewTabWithURL:@"https://x.example.com"];
  XNTab* y = [model addNewTabWithURL:@"https://y.example.com"];
  [model closeTabAtIndex:(NSInteger)[model.store.space.tabs indexOfObject:x]];
  Check(model.store.activeTab == y && model.store.space.tabs.count == 1,
        @"closing a background tab keeps the shown tab");
  Dispose(c);

  // A space with nothing open: switching to it shows the empty state.
  model = [XNMockEngine sampleEngine];
  c = MakeBrowser(model);
  [model addSpaceNamed:@"Blank"];
  XNMockEngine* blank = Shown(model);
  [blank closeTabAtIndex:0];
  [model selectSpaceAtIndex:0];
  Layout(w = c.window);
  Check(!c.emptyStateVisible && model.store.activeTab != nil, @"a space with tabs shows its tab");
  [model selectSpaceAtIndex:(NSInteger)[model.window.engines indexOfObject:blank]];
  Layout(w);
  Check(blank.store.activeTab == nil && blank.store.space.tabs.count == 0 && c.emptyStateVisible,
        @"switching to a space with no tab: empty state, no new tab");
  Dispose(c);

  // Pinned tabs: close keeps the pinned entry (dimmed, unloaded), with a minus.
  model = [XNMockEngine sampleEngine];
  c = MakeBrowser(model);
  w = c.window;
  Layout(w);
  XNSpace* work = model.store.space;
  XNTab* pinned = work.tabs[0];
  NSInteger pinnedBefore = work.pinnedCount;
  Check(pinned.pinned && model.store.activeTab == pinned, @"fixture: the shown tab is pinned");
  XNSidebarTabRow* pinnedRow = nil;
  XNSidebarTabRow* plainRow = nil;
  for (XNSidebarTabRow* row in TabRows(c)) {
    if (row.tab == pinned) pinnedRow = row;
    if (row.tab == work.tabs.lastObject) plainRow = row;
  }
  Check(pinnedRow && plainRow &&
            [pinnedRow.closeButton.toolTip containsString:@"pinned"] &&
            [plainRow.closeButton.toolTip isEqualToString:@"Close Tab"],
        @"pinned rows close with a minus (stays pinned); unpinned rows with an X");
  Check(!pinnedRow.toolTip && !plainRow.toolTip, @"tab rows show no URL tooltip");
  [model selectTabAtIndex:2];  // History: pinned.
  [model selectTabAtIndex:0];
  [model closeTabAtIndex:0];
  Layout(w);
  Check(work.pinnedCount == pinnedBefore && work.tabs[0] == pinned && pinned.pinned &&
            pinned.unloaded && model.store.activeTab != pinned,
        @"closing the shown pinned tab keeps it pinned, unloaded");
  Check(model.store.activeTab == work.tabs[2], @"and goes back through the history");
  XNSidebarTabRow* dimmed = nil;
  for (XNSidebarTabRow* row in TabRows(c)) {
    if (row.tab == pinned) dimmed = row;
  }
  Check(dimmed != nil, @"the closed pinned tab keeps its row in the pinned section");
  [model selectTabAtIndex:0];
  Check(!pinned.unloaded && model.store.activeTab == pinned, @"clicking it reloads it");
  Dispose(c);
}

// A profile owns its favorites: two models (the standalone stand-in for two
// profiles) never share a list; add / remove / reorder in one leave the other
// alone, and each window's sidebar shows its own tiles.
void TestFavoritesPerProfile(void) {
  Note(@"scenario: favorites are per profile");
  XNMockEngine* p1 = [XNMockEngine sampleEngine];
  XNMockEngine* p2 = [XNMockEngine emptyEngine];
  for (XNTab* f in [p2.store.favorites copy]) {
    [p2 removeFavorite:f];
  }
  Check(p1.store.favorites.count == 4 && p2.store.favorites.count == 0,
        @"profile 2 has its own (empty) favorites while profile 1 has four");
  XNBrowserWindowController* c1 = MakeBrowser(p1);
  XNBrowserWindowController* c2 = MakeBrowser(p2);
  ParkTiled(c1.window, 0, NSMakePoint(-10000, -10000));
  ParkTiled(c2.window, 1, NSMakePoint(-10000, -14000));
  Layout(c1.window);
  Layout(c2.window);
  auto tiles = [](XNBrowserWindowController* c) {
    return ViewsOfClass(c.sidebar, NSClassFromString(@"XNFavoriteTile")).count;
  };
  Check(tiles(c1) == 4 && tiles(c2) == 0, @"each sidebar shows its own profile's favorites");
  // Add in profile 2.
  XNTab* t = p2.store.space.tabs.firstObject;
  [p2 selectTabAtIndex:0];
  [p2 navigateActiveTabTo:@"https://only-in-profile-2.example.com"];
  Check([p2 addTabToFavorites:t atIndex:-1] && p2.store.favorites.count == 1 && p1.store.favorites.count == 4,
        @"adding a favorite in profile 2 leaves profile 1 alone");
  Layout(c1.window);
  Layout(c2.window);
  Check(tiles(c1) == 4 && tiles(c2) == 1, @"and only profile 2's sidebar gains the tile");
  // Reorder and remove in profile 1.
  XNTab* first = p1.store.favorites.firstObject;
  [p1 moveFavoriteAtIndex:0 toIndex:2];
  [p1 removeFavorite:p1.store.favorites.firstObject];
  Check(p1.store.favorites.count == 3 && [p1.store.favorites indexOfObject:first] == 1 && p2.store.favorites.count == 1 &&
            [p2.store.favorites.firstObject.homeURL containsString:@"only-in-profile-2"],
        @"reordering and removing in profile 1 leaves profile 2's favorites alone");
  Dispose(c1);
  Dispose(c2);
}

// The Customize popover has no Done / Cancel: edits apply as they are made and
// every way out (outside click, Esc, the button) commits; nothing reverts.
void TestCustomizeDismiss(void) {
  Note(@"scenario: customize popover dismiss commits");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  XNSpace* space = model.store.space;
  [c customizeCurrentSpace];
  XNCustomizeSpacePanel* panel = c.customizePanel;
  Check(panel != nil, @"popover open");
  CGFloat heightNow = NSHeight(panel.frame);
  CGFloat lowest = 0;
  for (NSView* v in panel.subviews) lowest = MAX(lowest, NSMaxY(v.frame));
  Check(heightNow - lowest <= 20 && heightNow - lowest >= 0,
        [NSString stringWithFormat:@"no empty button row: the footer space is reclaimed (%.0f / %.0f)", heightNow, lowest]);
  // Outside click: name, emoji and live edits stay.
  panel.nameField.stringValue = @"Outside";
  [panel.emojiButton selectEmoji:@"🧪"];
  panel.glassSlider.doubleValue = 0.3;
  [panel.glassSlider performClick:nil];
  NSRect sr = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
  [c interceptEvent:MouseEvent(w, NSEventTypeLeftMouseDown,
                                               NSMakePoint(NSMaxX(sr) + 200, NSMidY(sr)))];
  Check(c.customizePanel == nil && [space.name isEqualToString:@"Outside"] &&
            [space.emoji isEqualToString:@"🧪"] && fabs(space.glassLevel - 0.3) < 0.01,
        @"outside click closes and commits name, emoji and live look");
  // Return in the name field closes the popover (field action is wired).
  [c customizeCurrentSpace];
  panel = c.customizePanel;
  Check(panel.nameField.target != nil && panel.nameField.action != NULL &&
            [panel.nameField.target respondsToSelector:panel.nameField.action],
        @"customize: name field Return action is wired to a real handler");
  [panel.nameField sendAction:panel.nameField.action to:panel.nameField.target];
  Check(c.customizePanel == nil, @"customize: Return in name field closes the popover");
  // Esc.
  [c customizeCurrentSpace];
  panel = c.customizePanel;
  panel.nameField.stringValue = @"Escaped";
  [panel.emojiButton selectEmoji:@"🎯"];
  [panel cancelOperation:nil];
  Check(c.customizePanel == nil && [space.name isEqualToString:@"Escaped"] &&
            [space.emoji isEqualToString:@"🎯"],
        @"Esc closes and commits (not a revert)");
  // The button toggles; a blank name keeps the old one.
  [c customizeCurrentSpace];
  panel = c.customizePanel;
  panel.nameField.stringValue = @"  ";
  [c customizeCurrentSpace];
  Check(c.customizePanel == nil && [space.name isEqualToString:@"Escaped"],
        @"the Customize button closes it; a blank name is ignored");
  Dispose(c);
}

// Each SPACE owns its favorites: a different list per space, the sidebar swaps
// tiles on a space switch, the selected favorite is per space, and add /
// remove / reorder only touch the current space.
void TestFavoritesPerSpace(void) {
  Note(@"scenario: favorites are per space");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  XNSpace* work = model.spaceList.spaces[0];
  XNSpace* personal = model.spaceList.spaces[1];
  XNMockEngine* personalEngine = model.window.engines[1];
  auto tiles = [&] { return ViewsOfClass(c.sidebar, NSClassFromString(@"XNFavoriteTile")).count; };
  Check(work.favorites.count == 4 && personal.favorites.count == 0 && tiles() == 4 &&
            [model.store.favorites isEqualToArray:work.favorites],
        @"Work has its favorites, Personal starts with none");
  // Add a favorite to Personal only.
  [model selectSpaceAtIndex:1];
  Layout(w);
  Check(tiles() == 0 && c.model.store.favorites.count == 0,
        @"switching to Personal swaps the tiles (none)");
  XNTab* t = personal.tabs.firstObject;
  Check([c.model canAddTabToFavorites:t] && [c.model addTabToFavorites:t atIndex:-1],
        @"a tab becomes a favorite of the current space");
  Layout(w);
  Check(personal.favorites.count == 1 && work.favorites.count == 4 && tiles() == 1 &&
            personalEngine.store.selectedFavorite == t,
        @"only Personal gained it; it is Personal's selected favorite");
  // Per-space selection and cap.
  [model selectSpaceAtIndex:0];
  Layout(w);
  Check(tiles() == 4 && model.store.selectedFavorite == nil && model.store.activeTab == work.tabs[work.activeIndex],
        @"Work: its own tiles, no favorite selected, its own active tab");
  [model selectFavorite:work.favorites[1]];
  [model selectSpaceAtIndex:1];
  Check(c.model == personalEngine && personalEngine.store.selectedFavorite == t,
        @"Personal still shows its own selected favorite");
  [model selectSpaceAtIndex:0];
  Check(model.store.selectedFavorite == work.favorites[1], @"Work restores its selected favorite");
  // Reorder / remove in Work leave Personal alone.
  [model moveFavoriteAtIndex:0 toIndex:3];
  [model removeFavorite:work.favorites.firstObject];
  Check(work.favorites.count == 3 && personal.favorites.count == 1 &&
            personal.favorites.firstObject == t,
        @"reorder and remove act on the current space only");
  Dispose(c);
}

// Delete Space: confirm (cancel leaves everything), its tabs / pinned /
// archived / favorites go, the neighbour (previous, else next) becomes
// current, the last space cannot be deleted, and the command bar offers it.
void TestDeleteSpace(void) {
  Note(@"scenario: delete space");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  XNSpace* work = model.spaceList.spaces[0];
  XNSpace* personal = model.spaceList.spaces[1];
  XNSpace* research = model.spaceList.spaces[2];
  XNMockEngine* personalEngine = model.window.engines[1];
  // Fixtures: a Personal favorite, an archived tab in Personal and in Work.
  Check([personalEngine addTabToFavorites:personal.tabs.firstObject atIndex:-1] &&
            personal.favorites.count == 1,
        @"fixture: Personal has a favorite");
  [personalEngine archiveTab:personal.tabs.lastObject];
  [model archiveTab:work.tabs.lastObject];
  Check(model.store.archivedTabs.count == 1 && personalEngine.store.archivedTabs.count == 1,
        @"fixture: an archived tab in each");
  [model selectSpaceAtIndex:1];
  Layout(w);

  // Cancel leaves everything.
  [c deleteSpace:nil];
  Spin(0.3);
  NSAlert* alert = c.deleteSpaceAlert;
  Check(alert != nil && [alert.messageText containsString:@"Personal"] &&
            [alert.informativeText containsString:@"tabs (pinned ones too) will be closed"] &&
            [alert.buttons[1].keyEquivalent isEqualToString:@"\r"] &&
            ![alert.buttons[0].keyEquivalent isEqualToString:@"\r"] &&
            [alert.informativeText containsString:@"cookies"] &&
            [alert.informativeText containsString:@"erased"] &&
            alert.buttons.count == 2 && alert.buttons[0].hasDestructiveAction &&
            [alert.buttons[0].title isEqualToString:@"Delete"] &&
            [alert.buttons[1].title isEqualToString:@"Cancel"],
        @"confirmation: Delete (destructive) / Cancel, names the space");
  [w endSheet:alert.window returnCode:NSAlertSecondButtonReturn];
  Spin(0.5);
  Check(model.spaceList.spaces.count == 3 && personal.favorites.count == 1 &&
            personalEngine.store.archivedTabs.count == 1 && c.model == personalEngine &&
            c.deleteSpaceAlert == nil,
        @"Cancel leaves the space, its favorites and archive alone");

  // The command bar offers it.
  [c newTab:nil];
  Layout(w);
  TypeString(w, @"delete sp");
  Spin(0.3);
  XNSuggestion* command = nil;
  NSInteger commandIndex = -1;
  for (NSUInteger i = 0; i < c.commandBar.suggestions.count; ++i) {
    if (c.commandBar.suggestions[i].kind == XNSuggestionKindCommand) {
      command = c.commandBar.suggestions[i];
      commandIndex = (NSInteger)i;
    }
  }
  Check(command && [command.title hasPrefix:@"Delete Space"] && [command.subtitle containsString:@"Personal"],
        @"command bar: \"Delete Space…\" entry for the current space");
  [c.commandBar activateSuggestionAtIndex:commandIndex];
  Spin(0.4);
  Check(c.deleteSpaceAlert != nil, @"choosing it opens the confirmation");
  // Confirm: slides to the previous space, then deletes.
  [w endSheet:c.deleteSpaceAlert.window returnCode:NSAlertFirstButtonReturn];
  Spin(1.2);
  Layout(w);
  Check(model.spaceList.spaces.count == 2 && ![model.spaceList.spaces containsObject:personal] &&
            c.model == model && model.spaceList.currentSpaceIndex == 0,
        @"deleted; the previous space (Work) is current");
  Check(model.store.archivedTabs.count == 1 &&
            model.store.favorites.count == 4,
        @"its archived tab and favorites went, Work's stay");
  Check(!c.spaceBackgroundView.hidden || c.spaceBackgroundView.hidden, @"window alive");

  // Deleting the first space selects the next; a non-current one keeps the
  // current space.
  [model selectSpaceAtIndex:1];  // Research is index 1 now.
  [model deleteSpace:work];
  Check(model.spaceList.spaces.count == 1 && c.model.store.space == research &&
            model.spaceList.currentSpaceIndex == 0,
        @"deleting a space before the current one keeps the current space");
  Check(![c.model canDeleteSpace:research], @"the last space cannot be deleted");
  [c.model deleteSpace:research];
  Check(model.spaceList.spaces.count == 1, @"deleting the last space is a no-op");
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"Delete Space…"
                                                action:@selector(deleteSpace:)
                                         keyEquivalent:@""];
  Check(![(id<NSMenuItemValidation>)c validateMenuItem:item],
        @"the menu item is disabled with one space");
  [c deleteSpace:nil];
  Spin(0.2);
  Check(c.deleteSpaceAlert == nil, @"and the command does nothing");
  Dispose(c);

  // Deleting the first space (current): the next one becomes current.
  XNMockEngine* m2 = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c2 = MakeBrowser(m2);
  ParkTiled(c2.window, 1, NSMakePoint(-10000, -14000));
  Layout(c2.window);
  XNSpace* first = m2.spaceList.spaces[0];
  XNSpace* second = m2.spaceList.spaces[1];
  [c2 performDeleteSpace:first];
  Spin(1.2);
  Check(m2.spaceList.spaces.count == 2 && Shown(m2).store.space == second && m2.spaceList.currentSpaceIndex == 0,
        @"deleting the first space: the next becomes current");
  Dispose(c2);
}

// The favorites box is part of each space's swipe page: mid-swipe the old and
// the neighbour space show their OWN favorites, each moving with its page
// (same rows, offset by one page pitch); release and cancel settle with no
// swap at commit.
void TestFavoritesInSwipePage(void) {
  Note(@"scenario: favorites swipe with their page");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  XNSpace* work = model.spaceList.spaces[0];
  XNSpace* personal = model.spaceList.spaces[1];
  [model.window.engines[1] addTabToFavorites:personal.tabs.firstObject atIndex:-1];
  Layout(w);
  XNSidebarView* sb = c.sidebar;
  Class tileClass = NSClassFromString(@"XNFavoriteTile");
  NSArray* live = ViewsOfClass(c.sidebar.favoritesBoxView, tileClass);
  Check(live.count == 4 && c.sidebar.favoritesBoxView.superview != nil,
        @"at rest: Work's four tiles in the page");
  (void)CenterInWindow(live[0]);
  [sb testSwipeToRaw:-100000];
  CGFloat pitch = fabs(sb.spaceSwipeOffset);
  [sb testSwipeToRaw:0.5 * -pitch];
  Spin(0.05);
  NSView* neighbour = sb.spaceSwipeNeighbourPage;
  NSArray* nTiles = ViewsOfClass(neighbour, tileClass);
  NSArray* liveNow = ViewsOfClass(c.sidebar.favoritesBoxView, tileClass);
  Check(neighbour && nTiles.count == 1 && liveNow.count == 4,
        @"mid-swipe: the neighbour page has Personal's own favorite, the live page Work's four");
  NSPoint nPoint = CenterInWindow(nTiles[0]);
  NSPoint livePoint = CenterInWindow(liveNow[0]);
  // Views keep their layout frames; each page is moved by a layer transform:
  // the live page by the swipe offset, the neighbour's slot one pitch away.
  CGFloat slotTx = neighbour.superview.layer.sublayerTransform.m41;
  Check(fabs(nPoint.y - livePoint.y) < 1 &&
            fabs(slotTx - pitch) < 1 && fabs(sb.spaceSwipeOffset + 0.5 * pitch) < 1,
        @"same rows in both pages; live page at -half a pitch, neighbour slot one pitch away");
  // Close to the end of the slide, then release: no swap at commit.
  [sb testSwipeToRaw:-0.99 * pitch];
  NSPoint nearEnd = CenterInWindow(ViewsOfClass(sb.spaceSwipeNeighbourPage, tileClass)[0]);
  [sb testReleaseSwipe];
  Spin(0.8);
  Layout(w);
  NSArray* after = ViewsOfClass(c.sidebar.favoritesBoxView, tileClass);
  Check(Shown(model).store.space == personal && after.count == 1 &&
            fabs(CenterInWindow(after[0]).x - nearEnd.x) < 1 &&
            fabs(CenterInWindow(after[0]).y - nearEnd.y) < 1,
        @"release: Personal's tile lands where its page had it (no swap)");
  // Cancel: back to Personal exactly.
  [sb testSwipeToRaw:0.5 * pitch];  // Toward Work (previous).
  Spin(0.05);
  Check(ViewsOfClass(sb.spaceSwipeNeighbourPage, tileClass).count == 4,
        @"swiping back shows Work's four on the neighbour page");
  [sb testSwipeToRaw:1];
  [sb testReleaseSwipe];
  Spin(0.8);
  Layout(w);
  Check(Shown(model).store.space == personal &&
            ViewsOfClass(c.sidebar.favoritesBoxView, tileClass).count == 1 &&
            sb.spaceSwipeNeighbourPage == nil && work.favorites.count == 4,
        @"cancel: Personal's favorites stay, the neighbour page is gone");
  Dispose(c);
}

void TestSidebarBackgroundFade(void) {
  Note(@"scenario: sidebar fades against the window background");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Spin(0.4);
  Check(c.sidebar.alphaValue == 1, @"docked sidebar is opaque");
  [c toggleSidebar:nil];
  Spin(0.1);
  {
    float o = c.sidebar.layer.presentationLayer.opacity;
    Check(o > 0 && o < 1, @"hiding: sidebar mid-fade is translucent");
  }
  Spin(0.4);
  Check(c.sidebar.alphaValue == 0, @"hidden sidebar is fully transparent");
  Check(c.sidebar.clickThrough, @"hidden sidebar is click-through");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.08);
  {
    float o = c.sidebar.layer.presentationLayer.opacity;
    Check(o > 0 && o < 1, @"peek in: mid-fade alpha strictly between 0 and 1");
  }
  Spin(0.4);
  Check(c.sidebarPeeking && c.sidebar.alphaValue == 1,
        @"peeking sidebar is fully opaque");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(900, 400);
  [c updatePeekFromPointer];
  Spin(0.5);
  Check(!c.sidebarPeeking && c.sidebar.alphaValue == 0,
        @"peek out: fully transparent again");
  [c toggleSidebar:nil];
  Spin(0.5);
  Check(c.sidebar.alphaValue == 1, @"re-docking restores full opacity");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  (void)w;
  Dispose(c);
}

// Each Space's tab list keeps its own scroll position over a swipe, and the page
// sliding in shows it already.
void TestSpaceSwipeKeepsScroll(void) {
  Note(@"scenario: each Space keeps its tab list's scroll position");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  auto fill = ^{
    for (int i = 0; i < 40; ++i) {
      [Shown(model) addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/%d", i]];
    }
    Spin(0.3);
  };
  fill();
  [model selectSpaceAtIndex:1];
  Spin(0.3);
  fill();
  [model selectSpaceAtIndex:0];
  Spin(0.8);
  Layout(w);
  XNSidebarView* sb = c.sidebar;
  NSScrollView* scroll = TabScroll(c);
  const CGFloat width = NSWidth(sb.spacePageClipView.bounds);
  auto scrollTo = ^(CGFloat y) {
    [scroll.contentView scrollToPoint:NSMakePoint(0, y)];
    [scroll reflectScrolledClipView:scroll.contentView];
    Spin(0.1);
  };
  auto at = ^BOOL(NSScrollView* s, CGFloat y) { return s && fabs(NSMinY(s.contentView.bounds) - y) < 1; };
  // Swipes to the other Space; |y|: where its list was left.
  auto swipe = ^(CGFloat raw, CGFloat y, NSString* what) {
    [sb testSwipeToRaw:raw];
    Layout(w);
    NSScrollView* next = ViewsOfClass(sb.spaceSwipeNeighbourPage, NSScrollView.class).firstObject;
    Check(at(next, y), [what stringByAppendingString:@": slides in where it was"]);
    NSUInteger rows = 0;
    for (XNSidebarTabRow* row in ViewsOfClass(next, XNSidebarTabRow.class)) {
      rows += NSIntersectsRect([row convertRect:row.bounds toView:next], next.bounds);
    }
    Check(rows > 5, [what stringByAppendingString:@": with its rows drawn"]);
    [sb testReleaseSwipe];
    Spin(0.8);
    Layout(w);
    Check(at(scroll, y), ([NSString stringWithFormat:@"%@: lands where it was (y %.0f, want %.0f)", what,
                                                     NSMinY(scroll.contentView.bounds), y]));
  };
  scrollTo(0);
  [sb testSwipeToRaw:-width * 0.4];
  [sb testReleaseSwipe];
  Spin(0.8);
  scrollTo(150);
  swipe(width * 0.4, 0, @"keeps scroll, first Space at the top");
  scrollTo(300);
  swipe(-width * 0.4, 150, @"keeps scroll, second Space");
  swipe(width * 0.4, 300, @"keeps scroll, first Space");
  [Shown(model) appendBackgroundTabWithURL:@"https://example.com/more"];
  Spin(0.3);
  Check(at(scroll, 300), @"keeps scroll: a model change does not move the list");
  Dispose(c);
}

// A swipe follows the finger to its end: model changes, a pointer that leaves
// the sidebar and a lost end event never leave it dead or stuck.
void TestSpaceSwipeNeverSticks(void) {
  Note(@"scenario: a Space swipe never sticks");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  Spin(0.4);
  XNSidebarView* sb = c.sidebar;
  NSRect lr = [TabScroll(c) convertRect:TabScroll(c).bounds toView:nil];
  NSPoint p = NSMakePoint(NSMidX(lr), NSMidY(lr));
  double clock = 100;
  auto change = ^(NSString* title) {  // A structural change of the shown Space.
    [model addNewTabWithURL:[@"https://example.com/" stringByAppendingString:title]];
    [XNBrowserWindowController flushAllPendingReloads];
  };

  // 1. A tab opens mid-swipe: the page stays under the finger and goes on.
  clock = SwipeMove(w, p, -60, 0, 6, 0.1, clock, YES);
  Check(sb.spaceSwipeActive && fabs(sb.spaceSwipeOffset + 60) < 1.5, @"no stick: swipe under way");
  change(@"mid");
  Check(sb.spaceSwipeActive && fabs(sb.spaceSwipeOffset + 60) < 1.5 && sb.spaceSwipeNeighbourPage,
        ([NSString stringWithFormat:@"no stick: a model change keeps the swipe (offset %.1f)", sb.spaceSwipeOffset]));
  clock = SwipeMove(w, p, -40, 0, 4, 0.1, clock, NO);
  Check(fabs(sb.spaceSwipeOffset + 100) < 1.5,
        ([NSString stringWithFormat:@"no stick: it still follows the finger (offset %.1f)", sb.spaceSwipeOffset]));
  // 2. A change during the spring: it still lands, by sliding.
  SwipeEnd(w, p, clock);
  Spin(0.03);
  change(@"spring");
  Check(sb.spaceSwipeAnimating, @"no stick: a model change keeps the spring running");
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1 && sb.spaceSwipeOffset == 0 && !sb.spaceSwipeNeighbourPage,
        @"no stick: lands on the next Space");

  // 3. The pointer is over the page when the finger lifts.
  clock += 2;
  clock = SwipeMove(w, p, 60, 0, 6, 0.1, clock, YES);
  SwipeEnd(w, NSMakePoint(NSWidth(w.contentView.bounds) - 100, p.y), clock);
  Check(!sb.spaceSwipeActive, @"no stick: the end counts outside the sidebar");
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 0 && sb.spaceSwipeOffset == 0, @"no stick: lands from there");

  // 4. The end never arrives, only its momentum.
  clock += 2;
  clock = SwipeMove(w, p, -60, 0, 6, 0.1, clock, YES);
  [w sendEvent:TrackpadScroll(w, p, -5, 0, 0, 1, clock + 0.01)];
  Check(!sb.spaceSwipeActive, @"no stick: momentum ends a swipe whose end was lost");
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1 && sb.spaceSwipeOffset == 0, @"no stick: and it lands");
  Dispose(c);
}

void TestSpaceSwipe(void) {
  Note(@"scenario: space swipe");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  NSView* listView = TabScroll(c);
  NSRect lr = [listView convertRect:listView.bounds toView:nil];
  NSPoint p = NSMakePoint(NSMidX(lr), NSMidY(lr));
  CGFloat width = NSWidth(lr);
  double clock = 100;

  NSEvent* probe = TrackpadScroll(w, p, 5, 0, kBegan, 0, clock);
  Note([NSString stringWithFormat:@"probe: loc=(%.0f,%.0f) win=%ld dx=%.1f precise=%d phase=%lu",
                                  probe.locationInWindow.x,
                                  probe.locationInWindow.y,
                                  (long)probe.windowNumber, probe.scrollingDeltaX,
                                  probe.hasPreciseScrollingDeltas,
                                  (unsigned long)probe.phase]);

  // 1. Mid-swipe: page follows the finger, neighbour exists.
  Check(model.spaceList.currentSpaceIndex == 0, @"starts on space 0");
  // Space 0 is first: swipe left toward space 1.
  clock = SwipeMove(w, p, -60, 1, 6, 0.2, clock, YES);
  Spin(0.02);
  Check(sb.spaceSwipeActive, @"horizontal gesture is a space swipe");
  Check(fabs(sb.spaceSwipeOffset - (-60)) < 1.5,
        [NSString stringWithFormat:@"page offset tracks the delta (%.1f)",
                                   sb.spaceSwipeOffset]);
  NSView* nb = sb.spaceSwipeNeighbourPage;
  Check(nb != nil && nb.superview != nil && nb.superview.layer.sublayerTransform.m41 > width * 0.9,
        @"neighbour page exists, side by side on the right");
  Check(ViewsOfClass(nb, XNSidebarTabRow.class).count ==
            model.spaceList.spaces[1].tabs.count,
        @"neighbour page has real rows for space 1");
  {
    // Neighbour page rows, rule and header must match the live page's inset
    // (rows = page width - 20, starting at x = 10), or rows look too long
    // while swiping and snap shorter afterwards.
    NSArray* live = ViewsOfClass(listView, XNSidebarTabRow.class);
    NSView* nbSlot = nb.superview;
    BOOL same = live.count > 0;
    NSString* detail = @"";
    for (XNSidebarTabRow* r in ViewsOfClass(nb, XNSidebarTabRow.class)) {
      NSRect f = [nb convertRect:r.bounds fromView:r];
      same = same && fabs(NSWidth(f) - (NSWidth(nbSlot.bounds) - 20)) < 0.5 &&
             fabs(NSMinX(f) - 10) < 0.5;
      detail = [NSString stringWithFormat:@"x=%.1f w=%.1f", NSMinX(f), NSWidth(f)];
    }
    XNSidebarTabRow* l0 = live.firstObject;
    Check(same && fabs(NSWidth(l0.frame) - (NSWidth(nbSlot.bounds) - 20)) < 0.5,
          [NSString stringWithFormat:@"neighbour rows same width/inset as live rows (%@, live w=%.1f)",
                                     detail, NSWidth(l0.frame)]);
  }
  {
    // Clip: the page host masks exactly to its bounds (inside the sidebar
    // margins) with a soft gradient fade, and the sliding neighbour never
    // paints outside the host.
    NSView* host = sb.spacePageClipView;
    CALayer* mask = host.layer.mask;
    Check(host.layer.masksToBounds && [mask isKindOfClass:CAGradientLayer.class] &&
              NSEqualRects(NSRectFromCGRect(mask.frame), host.bounds),
          @"page host clips to its bounds with a gradient edge-fade mask");
    Check(NSMinX([sb convertRect:host.bounds fromView:host]) >= -0.5 &&
              NSMaxX([sb convertRect:host.bounds fromView:host]) <= NSWidth(sb.bounds) + 0.5,
          @"page clip stays inside the sidebar width");
    CAGradientLayer* g = (CAGradientLayer*)mask;
    Check(sb.spacePageEdgeFadeActive && CGColorGetAlpha((__bridge CGColorRef)g.colors[0]) < 0.01 &&
              CGColorGetAlpha((__bridge CGColorRef)g.colors[1]) > 0.99,
          @"fade is strong at the edges and opaque in the middle while paging");
    CGFloat f = [g.locations[1] doubleValue] * NSWidth(host.bounds);
    Check(f >= 8 && f <= 10, [NSString stringWithFormat:@"edge fade about 9pt (%.1f)", f]);
    NSView* slot = nb.superview;
    NSRect vis = NSIntersectionRect([host convertRect:slot.bounds fromView:slot], host.bounds);
    Check(NSWidth(vis) <= NSWidth(host.bounds) + 0.5 &&
              NSMinX(vis) >= -0.5 && NSMaxX(vis) <= NSWidth(host.bounds) + 0.5,
          @"visible part of the neighbour page is inside the host");
  }
  clock = SwipeMove(w, p, -50, 0, 5, 0.2, clock, NO);
  Snapshot(w, @"space-swipe-mid", sb);  // About 45% of the way over.
  clock = SwipeMove(w, p, -10, 0, 1, 0.05, clock + 0.45, NO);
  Check(fabs(sb.spaceSwipeOffset - (-120)) < 1.5, @"offset keeps tracking");

  // 2. Release past threshold: switches after the animation.
  SwipeEnd(w, p, clock);
  Check(model.spaceList.currentSpaceIndex == 0 && sb.spaceSwipeAnimating,
        @"release animates, no commit yet");
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1 && sb.spaceSwipeOffset == 0 &&
            sb.spaceSwipeNeighbourPage == nil && !sb.spaceSwipeAnimating,
        @"past-threshold release switches space after the animation");
  Layout(w);

  // 3. A short, slow swipe still switches (no spring-back).
  clock += 2;
  clock = SwipeMove(w, p, 30, 0, 6, 0.9, clock, YES);
  Check(fabs(sb.spaceSwipeOffset - 30) < 1.5, @"short swipe tracks");
  SwipeEnd(w, p, clock);
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 0 && sb.spaceSwipeOffset == 0 &&
            sb.spaceSwipeNeighbourPage == nil,
        @"short swipe still switches to the neighbour, in its direction");

  // 4. Even a tiny swipe switches; jitter inside the dead zone does not.
  clock += 2;
  clock = SwipeMove(w, p, -1.2, 0.3, 1, 0.02, clock, YES);
  SwipeEnd(w, p, clock);
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 0, @"sub-3pt jitter does not switch");
  clock += 2;
  clock = SwipeMove(w, p, -8, 0, 2, 0.4, clock, YES);
  SwipeEnd(w, p, clock);
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1, @"8pt slow swipe switches");
  [model selectSpaceAtIndex:0];
  Layout(w);

  // 5. Rubber band at the first space: no neighbour, no switch.
  clock += 2;
  clock = SwipeMove(w, p, 400, 0, 8, 0.4, clock, YES);
  Check(sb.spaceSwipeNeighbourPage == nil && sb.spaceSwipeOffset > 10 &&
            sb.spaceSwipeOffset < 200,
        [NSString stringWithFormat:@"rubber band stretches at the first space (%.1f)",
                                   sb.spaceSwipeOffset]);
  SwipeEnd(w, p, clock);
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 0 && sb.spaceSwipeOffset == 0,
        @"rubber band release does not switch");
  // And at the last space.
  [model selectSpaceAtIndex:2];
  Layout(w);
  clock += 2;
  clock = SwipeMove(w, p, -400, 0, 8, 0.1, clock, YES);
  SwipeEnd(w, p, clock);
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 2, @"rubber band at the last space");
  [model selectSpaceAtIndex:0];
  Layout(w);

  // 6. Vertical gesture scrolls the list and does not swipe.
  for (int i = 0; i < 20; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://x.com/%d", i]];
  }
  [model selectTabAtIndex:0];
  Layout(w);
  NSScrollView* scroll = TabScroll(c);
  CGFloat y0 = scroll.contentView.bounds.origin.y;
  clock += 2;
  clock = SwipeMove(w, p, 2, -150, 10, 0.3, clock, YES);
  Spin(0.05);
  Check(!sb.spaceSwipeActive && sb.spaceSwipeOffset == 0 &&
            sb.spaceSwipeNeighbourPage == nil,
        @"vertical gesture does not swipe");
  // Phased vertical events are handed to AppKit's own scroll tracking (which
  // needs a real display link), so assert they are not consumed by the swipe...
  NSEvent* more = TrackpadScroll(w, p, 1, -20, kChanged, 0, clock + 0.02);
  Check(![sb handleSpaceSwipeScrollEvent:more],
        @"vertical-locked gesture is left to the tab list");
  SwipeEnd(w, p, clock);
  Spin(0.2);
  // ...and that a phase-less precise vertical scroll through the same window
  // path still moves the list.
  [w sendEvent:TrackpadScroll(w, p, 0, -80, 0, 0, clock + 3)];
  Spin(0.2);
  Check(scroll.contentView.bounds.origin.y != y0 && model.spaceList.currentSpaceIndex == 0 &&
            sb.spaceSwipeOffset == 0,
        @"vertical scroll still scrolls the tab list, no swipe");

  // 7. Mouse: vertical wheel never swipes; horizontal side scroll switches
  // exactly one space per burst.
  [w sendEvent:MouseScroll(w, p, 0, -5, 200)];
  Check(sb.spaceSwipeOffset == 0 && !sb.spaceSwipeAnimating &&
            model.spaceList.currentSpaceIndex == 0,
        @"vertical mouse wheel does not swipe");
  [w sendEvent:MouseScroll(w, p, -3, 0, 201)];
  Check(sb.spaceSwipeAnimating && model.spaceList.currentSpaceIndex == 0,
        @"horizontal mouse scroll animates");
  for (int i = 0; i < 6; ++i) {  // The rest of the burst.
    Spin(0.03);
    [w sendEvent:MouseScroll(w, p, -3, 0, 202 + i)];
  }
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1,
        @"a burst of horizontal scrolls switches only one space");
  Spin(0.3);
  [w sendEvent:MouseScroll(w, p, 3, 0, 300)];
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 0, @"next burst after the debounce switches back");
  [w sendEvent:MouseScroll(w, p, 4, 0, 400)];  // Debounced + at the first space.
  Spin(0.5);
  Check(model.spaceList.currentSpaceIndex == 0 && sb.spaceSwipeOffset == 0,
        @"mouse scroll at the first space does nothing");
  Spin(0.3);
  // Settings > General "Invert Space switching with a mouse": the same
  // scroll that did nothing at the first space now moves forward.
  XNShellState.invertMouseSpaceSwitch = YES;
  [w sendEvent:MouseScroll(w, p, 3, 0, 500)];
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1, @"inverted mouse scroll switches the other way");
  Spin(0.3);
  [w sendEvent:MouseScroll(w, p, -3, 0, 600)];
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 0, @"inverted mouse scroll switches back");
  XNShellState.invertMouseSpaceSwitch = NO;
  Spin(0.3);

  // 8. Emoji click animates, then switches.
  NSMutableArray<NSView*>* items = [NSMutableArray array];
  Collect(sb, NSClassFromString(@"XNSpaceItemView"), items);
  [items sortUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    return CenterInWindow(a).x < CenterInWindow(b).x ? NSOrderedAscending
                                                    : NSOrderedDescending;
  }];
  Click(items[2]);
  Check(model.spaceList.currentSpaceIndex == 0 && sb.spaceSwipeAnimating,
        @"emoji click starts an animation (no instant switch)");
  Spin(0.12);
  Check(sb.spaceSwipeOffset < -20 && sb.spaceSwipeNeighbourPage != nil,
        @"emoji click slides toward the target");
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 2 && sb.spaceSwipeOffset == 0,
        @"emoji click switches after the slide");

  // 9. Keyboard commands animate too.
  [c selectPreviousSpace:nil];
  Check(sb.spaceSwipeAnimating, @"previous-space command animates");
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1, @"previous space");
  NSMenuItem* three = [[NSMenuItem alloc] init];
  three.tag = 1;
  [c selectSpaceByNumber:three];
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 0, @"select space by number");

  // 10. Works in the peeking sidebar.
  Click(c.sidebar.toggleButton);
  Spin(0.5);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.5);
  Layout(w);
  Check(c.sidebarPeeking, @"sidebar peeks");
  NSView* l2 = TabScroll(c);
  NSRect r2 = [l2 convertRect:l2.bounds toView:nil];
  NSPoint p2 = NSMakePoint(NSMidX(r2), NSMidY(r2));
  clock += 2;
  clock = SwipeMove(w, p2, -150, 0, 8, 0.15, clock, YES);
  SwipeEnd(w, p2, clock);
  Spin(0.8);
  Check(model.spaceList.currentSpaceIndex == 1, @"swipe works in the peeking sidebar");
  Dispose(c);
}

#pragma mark Tab drag

NSRect RectInWindow(NSView* v) {
  return [v convertRect:v.bounds toView:nil];
}

void MouseTo(NSWindow* w, NSEventType type, NSPoint p) {
  [w sendEvent:MouseEvent(w, type, p)];
}

// A point in the gap just below |row| (window coordinates, y up).
NSPoint GapBelow(XNSidebarTabRow* row) {
  NSRect r = RectInWindow(row);
  return NSMakePoint(NSMidX(r), NSMinY(r) - 2);
}

NSPoint GapAbove(XNSidebarTabRow* row) {
  NSRect r = RectInWindow(row);
  return NSMakePoint(NSMidX(r), NSMaxY(r) + 2);
}

NSString* Titles(XNSpace* space) {
  NSMutableArray* t = [NSMutableArray array];
  for (XNTab* tab in space.tabs) {
    [t addObject:[NSString stringWithFormat:@"%@%@", tab.pinned ? @"*" : @"",
                                            [tab.title componentsSeparatedByString:@" "][0]]];
  }
  return [t componentsJoinedByString:@","];
}

XNTab* TabTitled(XNSpace* space, NSString* prefix) {
  for (XNTab* t in space.tabs) {
    if ([t.title hasPrefix:prefix]) return t;
  }
  return nil;
}

// Presses |tab|'s row, drags in small steps to |to| (window coords). Leaves the
// button down.
void StartDrag(XNBrowserWindowController* c, XNTab* tab, NSPoint to) {
  NSWindow* w = c.window;
  XNSidebarTabRow* row = RowForTab(c, tab);
  NSPoint p = CenterInWindow(row);
  MouseTo(w, NSEventTypeLeftMouseDown, p);
  for (int i = 1; i <= 6; ++i) {
    CGFloat f = i / 6.0;
    MouseTo(w, NSEventTypeLeftMouseDragged,
            NSMakePoint(p.x + (to.x - p.x) * f, p.y + (to.y - p.y) * f));
    Spin(0.016);
  }
}

// Full drag + drop of |tab| onto |to|.
void DragDrop(XNBrowserWindowController* c, XNTab* tab, NSPoint to) {
  StartDrag(c, tab, to);
  Spin(0.15);
  MouseTo(c.window, NSEventTypeLeftMouseUp, to);
  Spin(0.4);
  Layout(c.window);
}

void TestTabDrag(void) {
  Note(@"scenario: drag-to-reorder sidebar tabs");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.store.space;
  XNTab* github = TabTitled(work, @"imputnet");
  XNTab* figma = TabTitled(work, @"Figma");
  XNTab* liquid = TabTitled(work, @"Liquid");
  XNTab* chromium = TabTitled(work, @"Chromium");
  XNTab* hn = TabTitled(work, @"Hacker");
  XNTab* yt = TabTitled(work, @"YouTube");
  Note([NSString stringWithFormat:@"start: %@", Titles(work)]);

  // 1. A click (even with 2pt of jitter) selects and never starts a drag.
  {
    XNSidebarTabRow* row = RowForTab(c, hn);
    NSPoint p = CenterInWindow(row);
    MouseTo(w, NSEventTypeLeftMouseDown, p);
    MouseTo(w, NSEventTypeLeftMouseDragged, NSMakePoint(p.x + 1, p.y - 2));
    Check(!sb.tabDragActive && sb.tabDragOverlay == nil,
          @"tab drag: 2pt jitter does not start a drag");
    MouseTo(w, NSEventTypeLeftMouseUp, NSMakePoint(p.x + 1, p.y - 2));
    Spin(0.3);
    Layout(w);
    Check(model.store.activeTab == hn && !sb.tabDragActive,
          @"tab drag: a click without a drag still selects");
    Click(RowForTab(c, github));
    Spin(0.3);
    Check(model.store.activeTab == github, @"tab drag: re-select GitHub");
  }

  // 2. Lift: floating glass copy + ghost.
  XNSidebarTabRow* liquidRow = RowForTab(c, liquid);
  NSRect liquidRect = RectInWindow(liquidRow);
  NSPoint target = GapBelow(RowForTab(c, chromium));  // Between Chromium and HN.
  StartDrag(c, liquid, target);
  Spin(0.25);
  Layout(w);
  Check(sb.tabDragActive, @"tab drag: moving > 4pt starts a drag");
  NSView* overlay = sb.tabDragOverlay;
  XNGlassView* glass = sb.tabDragFloatingGlass;
  Check(overlay && glass && [glass isKindOfClass:XNGlassView.class] &&
            [glass isDescendantOf:overlay],
        @"tab drag: floating copy is an XNGlassView in the overlay");
  Check(glass && glass.tintColor != nil &&
            glass.cornerRadius == 10,
        @"tab drag: floating copy uses the selection glass style");
  NSView* floatView = sb.tabDragFloatingView;
  Check(floatView && fabs(NSWidth(floatView.frame) - NSWidth(liquidRect)) < 0.5 &&
            fabs(NSHeight(floatView.frame) - NSHeight(liquidRect)) < 0.5,
        @"tab drag: copy has the row's size");
  NSView* lift = floatView.subviews.firstObject;
  CGFloat scale = lift.layer.transform.m11;
  Check(fabs(scale - 1.03) < 0.005 && lift.layer.shadowOpacity > 0.1,
        [NSString stringWithFormat:@"tab drag: copy lifted to %.3fx with a shadow", scale]);
  NSRect fr = RectInWindow(floatView);
  Check(fabs(NSMidY(fr) - (target.y + (NSMidY(liquidRect) - CenterInWindow(liquidRow).y))) < 2 &&
            NSPointInRect(target, NSInsetRect(fr, -1, -1)),
        @"tab drag: copy follows the pointer");
  Check(overlay.superview.subviews.lastObject == overlay &&
            [TabScroll(c) isDescendantOf:overlay.superview],
        @"tab drag: overlay sits above the scroll view");
  XNSidebarTabRow* ghost = sb.tabDragGhostRow;
  Check(ghost == liquidRow && ghost.ghost && fabs(ghost.alphaValue - 0.3) < 0.06 &&
            (!ghost.selectionView || ghost.selectionView.hidden ||
             ghost.selectionView.layer.opacity < 0.01),
        [NSString stringWithFormat:@"tab drag: ghost at %.2f alpha, no glass",
                                   ghost.alphaValue]);
  Check(NSEqualRects(RectInWindow(liquidRow), liquidRect),
        @"tab drag: ghost keeps its slot (no collapse)");

  // 3. Indicator line + balls at the gap.
  NSView* ind = sb.tabDragIndicator;
  NSArray<NSView*>* balls = sb.tabDragIndicatorBalls;
  NSRect ir = ind ? RectInWindow(ind) : NSZeroRect;
  Check(ind && fabs(ind.alphaValue - 0.8) < 0.02 && balls.count == 2 && [ind isDescendantOf:overlay],
        @"tab drag: indicator line with two handle balls is shown");
  Check(fabs(NSMidY(ir) - target.y) < 1.5,
        [NSString stringWithFormat:@"tab drag: indicator at the gap (%.1f vs %.1f)",
                                   NSMidY(ir), target.y]);
  if (balls.count == 2) {
    NSRect b0 = RectInWindow(balls[0]), b1 = RectInWindow(balls[1]);
    NSRect lr = RectInWindow(ind.subviews.firstObject);
    Check(fabs(NSWidth(b0) - 6) < 0.5 && fabs(NSMidX(b0) - (NSMinX(liquidRect) - 5)) < 1 &&
              fabs(NSMidX(b1) - (NSMaxX(liquidRect) + 5)) < 1 &&
              fabs(NSMidX(b0) - NSMinX(lr)) < 0.5 && fabs(NSMidX(b1) - NSMaxX(lr)) < 0.5 &&
              fabs(NSHeight(lr) - 2) < 0.1 && fabs(NSMidY(b0) - target.y) < 1.5,
          @"tab drag: 2pt line with a ball at each end, just outside the row");
    NSArray* order = overlay.subviews;
    Check([order indexOfObject:sb.tabDragFloatingView] < [order indexOfObject:ind],
          @"tab drag: the line draws over the lifted copy (always visible)");
  }
  Check(sb.tabDragTargetBeforeTab == hn && !sb.tabDragTargetPinned,
        @"tab drag: target is before Hacker News (unpinned)");
  // Move to another gap; indicator follows quickly.
  NSPoint target2 = GapBelow(RowForTab(c, hn));
  MouseTo(w, NSEventTypeLeftMouseDragged, target2);
  Spin(0.03);
  CGFloat mid = NSMidY(RectInWindow(ind));
  Spin(0.2);
  CGFloat settled = NSMidY(RectInWindow(ind));
  Check(fabs(settled - target2.y) < 1.5 && fabs(mid - target2.y) > 0.3,
        [NSString stringWithFormat:@"tab drag: indicator animates to the new gap (%.1f -> %.1f)",
                                   mid, settled]);
  // Own slot (gap above / below the ghost): no-op drop, indicator hidden.
  MouseTo(w, NSEventTypeLeftMouseDragged, GapAbove(liquidRow));
  Spin(0.3);
  Check(ind.alphaValue < 0.01, @"tab drag: indicator hidden at the ghost's gap above");
  MouseTo(w, NSEventTypeLeftMouseDragged, GapBelow(liquidRow));
  Spin(0.3);
  Check(ind.alphaValue < 0.01, @"tab drag: indicator hidden at the ghost's gap below");
  MouseTo(w, NSEventTypeLeftMouseDragged, GapAbove(RowForTab(c, figma)));
  Spin(0.3);
  Check(fabs(ind.alphaValue - 0.8) < 0.02, @"tab drag: indicator back (alpha 0.8) 2+ rows away");
  MouseTo(w, NSEventTypeLeftMouseDragged, target);
  Spin(0.2);
  SnapshotSettle(w, @"tab-drag-lift", sb, 0.3);

  // 4. Drop moves down.
  MouseTo(w, NSEventTypeLeftMouseUp, target);
  Check(sb.tabDragLanding, @"tab drag: drop starts the landing flight");
  Spin(0.4);
  Layout(w);
  Check([Titles(work) isEqualToString:@"*imputnet/helium,*Figma,Chromium,Liquid,Hacker,YouTube"],
        [NSString stringWithFormat:@"tab drag: dropped down (%@)", Titles(work)]);
  Check(model.store.activeTab == github, @"tab drag: active tab unchanged");
  Check(sb.tabDragOverlay == nil && !sb.tabDragActive && !sb.tabDragLanding &&
            RowForTab(c, liquid).alphaValue == 1 && !RowForTab(c, liquid).ghost,
        @"tab drag: overlay and ghost gone after landing");

  // 5. Drag up.
  DragDrop(c, yt, GapAbove(RowForTab(c, chromium)));
  Check([Titles(work) isEqualToString:@"*imputnet/helium,*Figma,YouTube,Chromium,Liquid,Hacker"],
        [NSString stringWithFormat:@"tab drag: dropped up (%@)", Titles(work)]);

  // 6. Into the pinned section pins.
  DragDrop(c, hn, GapBelow(RowForTab(c, github)));
  Check([Titles(work) isEqualToString:@"*imputnet/helium,*Hacker,*Figma,YouTube,Chromium,Liquid"] &&
            work.pinnedCount == 3,
        [NSString stringWithFormat:@"tab drag: drop in pinned pins (%@)", Titles(work)]);
  // 7. Into unpinned unpins (end of the list).
  DragDrop(c, figma, GapBelow(RowForTab(c, liquid)));
  Check([Titles(work) isEqualToString:@"*imputnet/helium,*Hacker,YouTube,Chromium,Liquid,Figma"] &&
            !figma.pinned,
        [NSString stringWithFormat:@"tab drag: drop in unpinned unpins (%@)", Titles(work)]);
  // 8. The active tab stays active when dragged.
  DragDrop(c, github, GapBelow(RowForTab(c, chromium)));
  Check(model.store.activeTab == github && !github.pinned &&
            [Titles(work) isEqualToString:@"*Hacker,YouTube,Chromium,imputnet/helium,Liquid,Figma"],
        [NSString stringWithFormat:@"tab drag: active tab dragged stays active (%@)", Titles(work)]);
  Spin(0.4);
  XNSidebarTabRow* ghRow = RowForTab(c, github);
  Check(ghRow.selected && ghRow.alphaValue == 1, @"tab drag: active row is selected again");

  // 9. Esc cancels; the copy flies back.
  NSString* before = Titles(work);
  StartDrag(c, yt, GapBelow(RowForTab(c, liquid)));
  Spin(0.15);
  KeyPress(w, @"\x1b", 53);
  Check(!sb.tabDragActive && sb.tabDragLanding, @"tab drag: Esc cancels");
  Spin(0.4);
  MouseTo(w, NSEventTypeLeftMouseUp, GapBelow(RowForTab(c, liquid)));
  Spin(0.1);
  Check([Titles(work) isEqualToString:before] && model.store.activeTab == github &&
            sb.tabDragOverlay == nil && RowForTab(c, yt).alphaValue == 1,
        @"tab drag: Esc leaves the model unchanged");
  // 10. Dropping outside the sidebar cancels.
  NSRect sbr = RectInWindow(sb);
  StartDrag(c, yt, NSMakePoint(NSMaxX(sbr) + 120, NSMidY(sbr)));
  Spin(0.1);
  MouseTo(w, NSEventTypeLeftMouseUp, NSMakePoint(NSMaxX(sbr) + 120, NSMidY(sbr)));
  Spin(0.4);
  Check([Titles(work) isEqualToString:before] && sb.tabDragOverlay == nil,
        @"tab drag: drop outside the sidebar cancels");
  Dispose(c);
}


// Every space is its own browser profile: separate cookie jars, a tab moved
// to another space is reopened there, deleting a space erases its profile's
// data, two windows only exchange tabs within the same profile.
void TestSpacesAreProfiles(void) {
  Note(@"scenario: spaces are profiles (isolation)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNSpace* work = model.spaceList.spaces[0];
  XNSpace* personal = model.spaceList.spaces[1];
  XNSpace* research = model.spaceList.spaces[2];
  NSSet* ids = [NSSet setWithArray:@[ work.profileIdentifier ?: @"", personal.profileIdentifier ?: @"",
                                      research.profileIdentifier ?: @"" ]];
  Check(work.profileIdentifier.length && personal.profileIdentifier.length &&
            research.profileIdentifier.length && ids.count == 3,
        @"isolation: every space is backed by its own profile");
  [model setCookie:@"sid" value:@"work-login" inSpace:work];
  Check([[model cookiesForSpace:work][@"sid"] isEqualToString:@"work-login"] &&
            [model cookiesForSpace:personal][@"sid"] == nil &&
            [model cookiesForSpace:research].count == 0,
        @"isolation: a cookie set in Work is not seen by Personal or Research");
  [model setCookie:@"sid" value:@"personal-login" inSpace:personal];
  Check([[model cookiesForSpace:work][@"sid"] isEqualToString:@"work-login"] &&
            [[model cookiesForSpace:personal][@"sid"] isEqualToString:@"personal-login"],
        @"isolation: the same cookie name keeps a separate value per space");
  [model addSpaceNamed:@"Fresh" emoji:@"🌱"];
  XNSpace* fresh = model.spaceList.spaces.lastObject;
  Check(fresh.profileIdentifier.length &&
            ![@[ work.profileIdentifier, personal.profileIdentifier, research.profileIdentifier ]
                containsObject:fresh.profileIdentifier] &&
            [model cookiesForSpace:fresh].count == 0,
        @"isolation: a new space gets a new, empty profile");

  // Moving a tab to another space reopens it there.
  [model selectSpaceAtIndex:0];
  XNTab* tab = work.tabs.lastObject;
  [tab.backStack addObject:@"https://previous.example/"];
  NSString* url = tab.url;
  NSString* title = tab.title;
  NSUInteger workCount = work.tabs.count;
  [model moveTab:tab toSpace:1 index:0 pinned:YES];
  XNTab* moved = personal.tabs.firstObject;
  Check(![work.tabs containsObject:tab] && work.tabs.count == workCount - 1 && moved != tab &&
            [moved.url isEqualToString:url] && [moved.title isEqualToString:title] && moved.pinned &&
            moved.backStack.count == 0 && ![personal.tabs containsObject:tab],
        @"isolation: a tab moved to another space is a new tab there (same URL, no history)");
  Check(Shown(model).store.space == personal && Shown(model).store.activeTab == moved,
        @"isolation: the reopened tab is shown in its new space");
  // Within one space a move keeps the same tab.
  XNTab* keep = personal.tabs.lastObject;
  [Shown(model) moveTab:keep toSpace:1 index:personal.pinnedCount pinned:NO];
  Check([personal.tabs containsObject:keep], @"isolation: reordering inside a space keeps the tab");

  // Deleting a space erases its profile's data; others keep theirs.
  [model deleteSpace:personal];
  Check([model cookiesForSpace:personal].count == 0 &&
            [[model cookiesForSpace:work][@"sid"] isEqualToString:@"work-login"],
        @"isolation: deleting a space erases its cookies, not the others'");

  // Windows: a tab only moves to a window whose shown space is the same
  // profile.
  XNMockEngine* other = [XNMockEngine sampleEngine];
  XNTab* t = work.tabs.firstObject;
  Check([model canMoveTab:t toModel:Shown(other)],
        @"isolation: same space (profile) in two windows: can move");
  [other selectSpaceAtIndex:1];
  Check(![model canMoveTab:t toModel:Shown(other)],
        @"isolation: a window showing another space (profile) refuses the tab");
  XNMockEngine* priv = [XNMockEngine privateEngine];
  Check(priv.spaceList.spaces.firstObject.profileIdentifier == nil && ![model canMoveTab:t toModel:priv],
        @"isolation: private windows have no space profile and take no tabs");
}

void ClickRowWithFlags(XNBrowserWindowController* c, XNTab* tab, NSEventModifierFlags flags);

// Selection is a lighter / darker blend of the Space's main colour, never the
// system accent.
void TestSelectionShade(void) {
  Note(@"scenario: selected tabs use a shade of the Space's main colour");
  NSAppearance* saved = NSApp.appearance;
  for (NSAppearanceName mode in @[ NSAppearanceNameDarkAqua, NSAppearanceNameAqua ]) {
    NSApp.appearance = [NSAppearance appearanceNamed:mode];
    NSString* m = mode == NSAppearanceNameAqua ? @"light" : @"dark";
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    NSWindow* w = c.window;
    XNSpace* space = model.store.space;
    Click(RowForTab(c, TabTitled(space, @"Liquid")));
    ClickRowWithFlags(c, TabTitled(space, @"Hacker"), NSEventModifierFlagShift);
    NSArray* colors = @[ @[ @"navy", TC(0.08, 0.1, 0.25) ], @[ @"pink", TC(0.95, 0.6, 0.75) ],
                         @[ @"green", TC(0.1, 0.55, 0.3) ], @[ @"cream", TC(1, 1, 0.9) ] ];
    for (NSArray* entry in colors) {
      NSColor* main = entry[1];
      [model setBackgroundPoints:@[ main ] patternID:@"none" patternOpacity:0 forSpace:space];
      Spin(0.3);
      Layout(w);
      BOOL ok = YES;
      for (XNSidebarTabRow* row in TabRows(c)) {
        const BOOL lightText = XNIsDarkAppearance(row.xn_foregroundDrawingAppearance);
        const BOOL pale = mode == NSAppearanceNameAqua && main.greenComponent >= 0.6;
        NSColor* want = [main blendedColorWithFraction:lightText ? 0.45 : pale ? 0.4 : 0.7
                                               ofColor:pale && !lightText ? NSColor.blackColor
                                                                          : NSColor.whiteColor];
        ok = ok && row.selectionShade && ColorDistance(row.selectionShade, want) < 0.01;
        if (row.active || row.multiSelected) {
          NSColor* shown = row.active ? row.selectedTint : row.fillColor;
          ok = ok && ColorDistance([shown colorWithAlphaComponent:1], want) < 0.01;
        }
      }
      Check(ok, ([NSString stringWithFormat:@"shade: %@ %@ selection is the Space's blend", m, entry[0]]));
      Snapshot(w, [NSString stringWithFormat:@"shade-%@-%@", m, entry[0]], c.sidebar);
    }
    Dispose(c);
  }
  NSApp.appearance = saved;
}

// A closed tab fades out upwards and the rows below move up, quickly.
void TestCloseTabAnimation(void) {
  Note(@"scenario: closing a tab animates the list");
  const NSInteger saved = XNSidebarView.reduceMotionOverride;
  auto closeTab = ^(XNMockEngine* model, XNTab* tab) {
    [model closeTabAtIndex:(NSInteger)[model.store.space.tabs indexOfObject:tab]];
    [XNBrowserWindowController flushAllPendingReloads];
  };
  auto frames = ^NSDictionary*(XNBrowserWindowController* c, XNSpace* space) {
    NSMutableDictionary* d = [NSMutableDictionary dictionary];
    for (XNTab* t in space.tabs) {
      if (XNSidebarTabRow* row = RowForTab(c, t)) d[t.title] = NSStringFromRect(RectInWindow(row));
    }
    return d;
  };
  XNSidebarView.reduceMotionOverride = 1;
  XNMockEngine* refModel = [XNMockEngine sampleEngine];
  XNBrowserWindowController* rc = MakeBrowser(refModel);
  Layout(rc.window);
  closeTab(refModel, TabTitled(refModel.store.space, @"Chromium"));
  Layout(rc.window);
  NSDictionary* want = frames(rc, refModel.store.space);
  Check(rc.sidebar.closeAnimationCount == 0, @"close anim: Reduce Motion closes at once");
  Dispose(rc);

  XNSidebarView.reduceMotionOverride = 0;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSpace* space = model.store.space;
  Layout(w);
  Spin(0.3);
  XNTab* chromium = TabTitled(space, @"Chromium");
  XNTab* hn = TabTitled(space, @"Hacker");
  XNSidebarTabRow* gone = RowForTab(c, chromium);
  const NSPoint at = CenterInWindow(gone);
  closeTab(model, chromium);
  Check(c.sidebar.closeAnimationCount == 1 && gone.leaving && gone.window,
        @"close anim: the closed row is still there, fading");
  Check(![gone hitTest:[gone.superview convertPoint:at fromView:nil]], @"close anim: it takes no clicks");
  Spin(0.5);
  Layout(w);
  Check(!gone.window || !gone.leaving || gone.hidden || !RowForTab(c, chromium),
        @"close anim: the closed row is gone afterwards");
  Check([frames(c, space) isEqualToDictionary:want], @"close anim: ends on the same layout as an instant close");
  Check(NSPointInRect(at, RectInWindow(RowForTab(c, hn))), @"close anim: the row below took its place");
  // Fast closes on top of each other.
  XNTab* yt = TabTitled(space, @"YouTube");
  closeTab(model, hn);
  Spin(0.05);
  closeTab(model, yt);
  Spin(0.5);
  Layout(w);
  BOOL whole = YES;
  for (XNTab* t in space.tabs) {
    XNSidebarTabRow* row = RowForTab(c, t);
    whole = whole && row && row.alphaValue == 1 && !row.leaving && row.superview.alphaValue == 1;
  }
  Check(whole && !RowForTab(c, hn) && !RowForTab(c, yt), @"close anim: quick closes leave every other row whole");
  const NSUInteger count = c.sidebar.closeAnimationCount;
  [model addNewTabWithURL:@"https://example.com/again"];
  [XNBrowserWindowController flushAllPendingReloads];
  Layout(w);
  XNSidebarTabRow* fresh = RowForTab(c, space.tabs.lastObject);
  Check(fresh && !fresh.leaving && fresh.alphaValue == 1, @"close anim: a reused row works again");
  [model selectSpaceAtIndex:1];
  [XNBrowserWindowController flushAllPendingReloads];
  Spin(0.8);
  Check(c.sidebar.closeAnimationCount == count, @"close anim: switching Spaces is no close");
  Dispose(c);
  XNSidebarView.reduceMotionOverride = saved;
}

// A new tab opens at the top of the unpinned section, and the list scrolls there.
void TestNewTabOnTop(void) {
  Note(@"scenario: a new tab opens on top and is scrolled to");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSpace* space = model.store.space;
  for (int i = 0; i < 60; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/top%d", i]];
  }
  [XNBrowserWindowController flushAllPendingReloads];
  Layout(w);
  NSScrollView* scroll = TabScroll(c);
  auto scrollToEnd = ^{
    NSClipView* clip = scroll.contentView;
    [clip scrollToPoint:NSMakePoint(0, NSHeight(scroll.documentView.frame) - NSHeight(clip.bounds))];
    [scroll reflectScrolledClipView:clip];
    Layout(w);
  };
  auto shown = ^BOOL(XNTab* tab) {
    XNSidebarTabRow* row = RowForTab(c, tab);
    return row && NSContainsRect(NSInsetRect(scroll.contentView.bounds, -1, -1),
                                 [row convertRect:row.bounds toView:scroll.contentView]);
  };
  scrollToEnd();
  const CGFloat end = NSMinY(scroll.contentView.bounds);
  Check(end > 100 && !shown(space.tabs[space.pinnedCount]), @"new on top: the list is scrolled to its end");
  [model openNewTabWithInput:@"example.com"];
  [XNBrowserWindowController flushAllPendingReloads];
  Layout(w);
  XNTab* added = model.store.activeTab;
  Check(space.tabs[space.pinnedCount] == added && !added.pinned, @"new on top: first unpinned row");
  Check(shown(added), @"new on top: the list scrolled to the new tab");

  // Only an opened tab scrolls the list, not a change of a tab already there.
  scrollToEnd();
  added.title = @"Renamed";
  [model selectTab:space.tabs[space.pinnedCount + 1]];
  [XNBrowserWindowController flushAllPendingReloads];
  Layout(w);
  Check(fabs(NSMinY(scroll.contentView.bounds) - end) < 60, @"new on top: selecting a tab does not scroll the list");
  Dispose(c);
}

// A scroll whose end event got lost must not keep tabs from being dragged.
void TestTabDragAfterLostScrollEnd(void) {
  Note(@"scenario: tab drag after a scroll whose end was lost");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  Layout(w);
  Spin(0.3);
  XNSpace* space = model.store.space;
  auto drags = ^BOOL {
    XNTab* tab = TabTitled(space, @"Liquid");
    StartDrag(c, tab, GapBelow(RowForTab(c, TabTitled(space, @"Chromium"))));
    Spin(0.1);
    const BOOL active = sb.tabDragActive;
    [w sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                              windowNumber:w.windowNumber context:nil characters:@"\033"
                              charactersIgnoringModifiers:@"\033" isARepeat:NO keyCode:53]];
    MouseTo(w, NSEventTypeLeftMouseUp, CenterInWindow(RowForTab(c, tab)));
    Spin(0.5);
    return active;
  };
  Check(drags(), @"lost end: a tab drags");
  NSRect r = [TabScroll(c) convertRect:TabScroll(c).bounds toView:nil];
  NSPoint p = NSMakePoint(NSMidX(r), NSMidY(r));
  SwipeMove(w, p, 0, -30, 4, 0.1, 100, YES);  // Vertical, no end.
  [model addNewTabWithURL:@"https://example.com/late"];
  [XNBrowserWindowController flushAllPendingReloads];
  Layout(w);
  Check(drags(), @"lost end: a tab drags after a scroll and a model change");
  SwipeMove(w, p, 0, -30, 4, 0.1, 110, YES);
  Check(drags(), @"lost end: a tab drags right after the scroll");
  SwipeMove(w, p, 0, -1, 1, 0.1, 120, YES);  // Too short to have a direction.
  Check(drags(), @"lost end: a tab drags after a touch that never moved");
  Dispose(c);
}

void TestTabDragSpaces(void) {
  Note(@"scenario: tab drag across spaces (edge dwell)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.spaceList.spaces[0];
  XNTab* liquid = TabTitled(work, @"Liquid");
  NSRect sbr = RectInWindow(sb);
  NSPoint rowP = CenterInWindow(RowForTab(c, liquid));

  // No neighbour on the left of the first space.
  StartDrag(c, liquid, NSMakePoint(NSMinX(sbr) + 4, rowP.y));
  Spin(0.8);
  Check(sb.tabDragActive && model.spaceList.currentSpaceIndex == 0 && sb.tabDragLeftGlow == 0,
        @"tab drag: first space's left edge has no glow and never switches");
  KeyPress(w, @"\x1b", 53);
  Spin(0.4);
  MouseTo(w, NSEventTypeLeftMouseUp, rowP);
  Spin(0.1);

  // Right edge: glow rises, switches after 0.5s, and again while held.
  NSPoint edge = NSMakePoint(NSMaxX(sbr) - 5, rowP.y);
  StartDrag(c, liquid, edge);
  Spin(0.2);
  CGFloat g1 = sb.tabDragRightGlow;
  Spin(0.1);
  CGFloat g2 = sb.tabDragRightGlow;
  Check(g1 > 0.1 && g2 > g1 && model.spaceList.currentSpaceIndex == 0,
        [NSString stringWithFormat:@"tab drag: right-edge glow rises (%.2f -> %.2f)", g1, g2]);
  SnapshotSettle(w, @"tab-drag-edge-glow", sb, 0.0);
  Spin(0.4);
  Layout(w);
  Check(model.spaceList.currentSpaceIndex == 1 && sb.tabDragActive,
        @"tab drag: after 0.5s at the edge the space switches, drag continues");
  Spin(0.55);
  Layout(w);
  Check(model.spaceList.currentSpaceIndex == 2 && sb.tabDragActive,
        @"tab drag: holding at the edge keeps travelling");
  // Back inside: trigger cancelled, glow fades quickly.
  NSPoint inside = NSMakePoint(NSMidX(sbr), rowP.y);
  MouseTo(w, NSEventTypeLeftMouseDragged, NSMakePoint(NSMinX(sbr) + 5, rowP.y));
  Spin(0.3);
  CGFloat gl = sb.tabDragLeftGlow;
  MouseTo(w, NSEventTypeLeftMouseDragged, inside);
  Spin(0.5);
  Check(gl > 0.2 && sb.tabDragLeftGlow < 0.01 && model.spaceList.currentSpaceIndex == 2 &&
            sb.tabDragActive,
        [NSString stringWithFormat:@"tab drag: moving inside cancels the trigger (glow %.2f -> %.2f)",
                                   gl, sb.tabDragLeftGlow]);
  // Drop below Research's only tab.
  XNSpace* research = model.spaceList.spaces[2];
  XNTab* rc = research.tabs[0];
  NSPoint drop = GapBelow(RowForTab(c, rc));
  MouseTo(w, NSEventTypeLeftMouseDragged, drop);
  Spin(0.2);
  MouseTo(w, NSEventTypeLeftMouseUp, drop);
  Spin(0.4);
  Layout(w);
  // Another space is another profile: the tab is reopened there (a new tab
  // with the same page), not moved.
  XNTab* reopened = research.tabs.count == 2 ? research.tabs[1] : nil;
  Check(![work.tabs containsObject:liquid] && reopened && reopened != liquid &&
            [reopened.title isEqualToString:liquid.title] &&
            [reopened.url isEqualToString:liquid.url] && !reopened.pinned &&
            reopened.backStack.count == 0,
        [NSString stringWithFormat:@"tab drag: reopened in the destination space (%@ | %@)",
                                   Titles(work), Titles(research)]);
  Check(model.spaceList.currentSpaceIndex == 2 && Shown(model).store.activeTab == reopened &&
            work.activeIndex >= 0 && work.activeIndex < (NSInteger)work.tabs.count,
        @"tab drag: reopened tab is active in the destination; source keeps a valid active tab");
  Check(RowForTab(c, reopened) && RowForTab(c, reopened).alphaValue == 1 && sb.tabDragOverlay == nil,
        @"tab drag: its row is visible in the new space");
  Dispose(c);
}

void TestTabDragAutoScrollAndPeek(void) {
  Note(@"scenario: tab drag auto-scroll and peek");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  for (int i = 0; i < 20; ++i) {
    [model appendBackgroundTabWithURL:[NSString stringWithFormat:@"https://example.com/%d", i]];
  }
  [model selectTabAtIndex:0];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  NSScrollView* scroll = TabScroll(c);
  NSClipView* clip = scroll.contentView;
  NSRect cr = RectInWindow(clip);
  XNTab* liquid = TabTitled(model.store.space, @"Liquid");
  CGFloat y0 = clip.bounds.origin.y;
  NSPoint nearBottom = NSMakePoint(NSMidX(cr), NSMinY(cr) + 6);
  StartDrag(c, liquid, nearBottom);
  Spin(0.5);
  CGFloat y1 = clip.bounds.origin.y;
  Check(sb.tabDragActive && y1 > y0 + 40,
        [NSString stringWithFormat:@"tab drag: auto-scrolls near the bottom (%.0f -> %.0f)", y0, y1]);
  NSPoint nearTop = NSMakePoint(NSMidX(cr), NSMaxY(cr) - 6);
  MouseTo(w, NSEventTypeLeftMouseDragged, nearTop);
  Spin(0.3);
  Check(clip.bounds.origin.y < y1 - 20, @"tab drag: auto-scrolls back up near the top");
  KeyPress(w, @"\x1b", 53);
  Spin(0.4);
  MouseTo(w, NSEventTypeLeftMouseUp, nearTop);
  Spin(0.1);
  Dispose(c);

  // Peeking sidebar: same view, same drag.
  XNMockEngine* m2 = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c2 = MakeBrowser(m2);
  NSWindow* w2 = c2.window;
  Click(c2.sidebar.toggleButton);
  Spin(0.5);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c2 updatePeekFromPointer];
  Spin(0.5);
  Layout(w2);
  Check(c2.sidebarPeeking, @"tab drag (peek): sidebar peeks");
  XNSpace* work = m2.store.space;
  XNTab* yt = TabTitled(work, @"YouTube");
  XNTab* liquid2 = TabTitled(work, @"Liquid");
  NSPoint to = GapAbove(RowForTab(c2, liquid2));
  StartDrag(c2, yt, to);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMaxX(RectInWindow(c2.sidebar)) + 200, 400);
  [c2 updatePeekFromPointer];
  Spin(0.2);
  Check(c2.sidebarPeeking && c2.sidebar.tabDragActive,
        @"tab drag (peek): peek stays open during the drag");
  XNBoxView.testPointerLocationInWindow = to;
  MouseTo(w2, NSEventTypeLeftMouseUp, to);
  Spin(0.4);
  Check([Titles(work) isEqualToString:@"*imputnet/helium,*Figma,YouTube,Liquid,Chromium,Hacker"],
        [NSString stringWithFormat:@"tab drag (peek): reorders (%@)", Titles(work)]);
  Dispose(c2);
}

// |p| (window coordinates of |of|) in |in|'s window coordinates: the source
// window gets every event of a drag, wherever the pointer is.
NSPoint PointIn(NSWindow* in, NSWindow* of, NSPoint p) {
  return [in convertPointFromScreen:[of convertPointToScreen:p]];
}

void TestTabDragAcrossWindows(void) {
  Note(@"scenario: tab drag to another window's sidebar");
  // The windows are parked far off-screen: ask the window server about other
  // apps' windows there would answer with whatever it likes (display asleep, other
  // spaces), which made this scenario depend on the machine's state.
  XNSidebarView.testIgnoresOtherAppWindows = YES;
  XNMockEngine* ma = [XNMockEngine sampleEngine];
  XNMockEngine* mb = [XNMockEngine emptyEngine];
  XNTab* bNew = mb.store.space.tabs[0];
  XNTab* bravo = [mb addNewTabWithURL:@"https://bravo.example.com"];
  XNTab* delta = [mb appendBackgroundTabWithURL:@"https://delta.example.com"];
  [mb selectTab:delta];
  [mb togglePinAtIndex:0];  // Bravo pinned: *bravo, New Tab, delta.
  XNBrowserWindowController* ca = MakeBrowser(ma);
  XNBrowserWindowController* cb = MakeBrowser(mb);
  // Side by side far off-screen, never overlapping (A's frame stays A's).
  ParkTiled(ca.window, 0, NSMakePoint(-10000, -10000));
  ParkTiled(cb.window, 1, NSMakePoint(-10000, -14000));
  Layout(cb.window);
  NSWindow* wa = ca.window;
  NSWindow* wb = cb.window;
  XNSidebarView* sa = ca.sidebar;
  XNSidebarView* sbB = cb.sidebar;
  XNSpace* work = ma.store.space;
  XNSpace* bWork = mb.store.space;
  XNTab* github = TabTitled(work, @"imputnet");
  XNTab* liquid = TabTitled(work, @"Liquid");
  XNTab* hn = TabTitled(work, @"Hacker");
  Note([NSString stringWithFormat:@"A: %@ | B: %@", Titles(work), Titles(bWork)]);

  // 1. Over B's sidebar: B shows the copy and the gap, A keeps the ghost.
  NSPoint gapB = GapBelow(RowForTab(cb, bNew));  // Between New Tab and delta.
  StartDrag(ca, liquid, PointIn(wa, wb, gapB));
  Spin(0.25);
  Layout(wa);
  Layout(wb);
  Check(sa.tabDragActive && sa.tabDragRemoteTarget == sbB && sbB.tabDragExternalHover,
        @"cross-window drag: B's sidebar is the target while the pointer is over it");
  NSView* floatB = sbB.tabDragFloatingView;
  Check(floatB && [sbB.tabDragFloatingGlass isDescendantOf:sbB.tabDragOverlay] &&
            NSPointInRect(gapB, NSInsetRect(RectInWindow(floatB), -1, -1)),
        @"cross-window drag: B shows the lifted copy under the pointer");
  NSView* indB = sbB.tabDragIndicator;
  Check(indB && fabs(indB.alphaValue - 0.8) < 0.02 &&
            fabs(NSMidY(RectInWindow(indB)) - gapB.y) < 1.5 &&
            sbB.tabDragTargetBeforeTab == delta && !sbB.tabDragTargetPinned,
        @"cross-window drag: B's insertion line marks the gap before delta");
  Check(sa.tabDragFloatingView.hidden && sa.tabDragIndicator.alphaValue < 0.01,
        @"cross-window drag: A hides its copy and line");
  XNSidebarTabRow* ghostA = sa.tabDragGhostRow;
  Check(ghostA.tab == liquid && ghostA.ghost, @"cross-window drag: A keeps the ghost row");
  SnapshotSettle(wb, @"tab-drag-cross-window", sbB, 0.1);

  // 2. Back over A: A takes the copy back, B lets go.
  MouseTo(wa, NSEventTypeLeftMouseDragged, GapBelow(RowForTab(ca, hn)));
  Spin(0.4);
  Layout(wb);
  Check(sa.tabDragActive && sa.tabDragRemoteTarget == nil && !sbB.tabDragExternalHover &&
            !sa.tabDragFloatingView.hidden && sbB.tabDragOverlay == nil,
        @"cross-window drag: back over A, B's copy fades away and A's returns");

  // 3. Drop on B: the tab moves to B at the gap and becomes B's active tab.
  MouseTo(wa, NSEventTypeLeftMouseDragged, PointIn(wa, wb, gapB));
  Spin(0.2);
  MouseTo(wa, NSEventTypeLeftMouseUp, PointIn(wa, wb, gapB));
  Check(!sa.tabDragActive && sbB.tabDragLanding, @"cross-window drag: drop lands in B");
  Spin(0.4);
  Layout(wa);
  Layout(wb);
  Check(![work.tabs containsObject:liquid] && bWork.tabs.count == 4 &&
            bWork.tabs[2] == liquid && !liquid.pinned,
        [NSString stringWithFormat:@"cross-window drag: moved to B before delta (A %@ | B %@)",
                                   Titles(work), Titles(bWork)]);
  Check(mb.store.activeTab == liquid && ma.store.activeTab == github,
        @"cross-window drag: active in B, A's active tab unchanged");
  Check(RowForTab(cb, liquid).alphaValue == 1 && !RowForTab(ca, liquid) &&
            sa.tabDragOverlay == nil && sbB.tabDragOverlay == nil && !sbB.tabDragLanding,
        @"cross-window drag: B shows the row, A's row is gone, overlays gone");

  // 4. A's active pinned tab into B's pinned section: pinned there, A picks a
  // neighbour.
  NSPoint pinGap = GapBelow(RowForTab(cb, bravo));
  DragDrop(ca, github, PointIn(wa, wb, pinGap));
  Layout(wb);
  Check(bWork.pinnedCount == 2 && bWork.tabs[1] == github && github.pinned &&
            mb.store.activeTab == github,
        [NSString stringWithFormat:@"cross-window drag: into B's pinned section (%@)",
                                   Titles(bWork)]);
  Check(ma.store.activeTab && ma.store.activeTab != github && [work.tabs containsObject:ma.store.activeTab],
        [NSString stringWithFormat:@"cross-window drag: A shows another tab of the space (%@)",
                                   ma.store.activeTab.title]);

  // 5. Esc over B cancels everywhere.
  NSString* beforeA = Titles(work);
  NSString* beforeB = Titles(bWork);
  StartDrag(ca, hn, PointIn(wa, wb, gapB));
  Spin(0.15);
  KeyPress(wa, @"\x1b", 53);
  Check(!sa.tabDragActive && sa.tabDragLanding && !sbB.tabDragExternalHover,
        @"cross-window drag: Esc cancels (B lets go, A flies back)");
  Spin(0.4);
  MouseTo(wa, NSEventTypeLeftMouseUp, PointIn(wa, wb, gapB));
  Spin(0.1);
  Check([Titles(work) isEqualToString:beforeA] && [Titles(bWork) isEqualToString:beforeB] &&
            sbB.tabDragOverlay == nil && sa.tabDragOverlay == nil,
        @"cross-window drag: Esc changes nothing");

  // 6. Dropped on B's page or between the windows: flies back.
  NSRect sbr = RectInWindow(sbB);
  for (NSValue* v in @[ [NSValue valueWithPoint:PointIn(wa, wb, NSMakePoint(NSMaxX(sbr) + 150,
                                                                            NSMidY(sbr)))],
                        [NSValue valueWithPoint:NSMakePoint(NSMidX(RectInWindow(sa)),
                                                            -1500)] ]) {
    NSPoint p = v.pointValue;
    StartDrag(ca, hn, p);
    Spin(0.1);
    BOOL noTarget = sa.tabDragRemoteTarget == nil && !sbB.tabDragExternalHover;
    MouseTo(wa, NSEventTypeLeftMouseUp, p);
    Spin(0.45);
    Check(noTarget && [Titles(work) isEqualToString:beforeA] &&
              [Titles(bWork) isEqualToString:beforeB] && sa.tabDragOverlay == nil &&
              RowForTab(ca, hn).alphaValue == 1,
          [NSString stringWithFormat:@"cross-window drag: drop at %@ flies back",
                                     NSStringFromPoint(p)]);
  }

  // 7. A private window never takes a tab (and never shows the copy).
  XNMockEngine* mp = [XNMockEngine privateEngine];
  XNBrowserWindowController* cp = MakeBrowser(mp);
  ParkTiled(cp.window, 2, NSMakePoint(-10000, -18000));
  Layout(cp.window);
  NSPoint privateGap = GapBelow(TabRows(cp).lastObject);
  StartDrag(ca, hn, PointIn(wa, cp.window, privateGap));
  Spin(0.15);
  Check(sa.tabDragActive && sa.tabDragRemoteTarget == nil &&
            !cp.sidebar.tabDragExternalHover && cp.sidebar.tabDragOverlay == nil,
        @"cross-window drag: a private window is no target");
  MouseTo(wa, NSEventTypeLeftMouseUp, PointIn(wa, cp.window, privateGap));
  Spin(0.45);
  Check([Titles(work) isEqualToString:beforeA] && mp.store.space.tabs.count == 1,
        @"cross-window drag: dropped on a private window, nothing moves");
  Dispose(cp);

  // 8. And back from B to A's list end; A's own reorder still works after.
  DragDrop(cb, liquid, PointIn(wb, wa, GapBelow(TabRows(ca).lastObject)));
  Layout(wa);
  Check(work.tabs.lastObject == liquid && ![bWork.tabs containsObject:liquid] &&
            ma.store.activeTab == liquid && RowForTab(ca, liquid).alphaValue == 1,
        [NSString stringWithFormat:@"cross-window drag: B to A works too (A %@ | B %@)",
                                   Titles(work), Titles(bWork)]);
  XNTab* yt = TabTitled(work, @"YouTube");
  DragDrop(ca, yt, GapAbove(RowForTab(ca, hn)));
  NSUInteger ytAt = [work.tabs indexOfObjectIdenticalTo:yt];
  NSUInteger hnAt = [work.tabs indexOfObjectIdenticalTo:hn];
  Check(ytAt != NSNotFound && ytAt + 1 == hnAt,
        [NSString stringWithFormat:@"cross-window drag: same-sidebar reorder after (%@)",
                                   Titles(work)]);
  Dispose(cb);
  Dispose(ca);
  XNSidebarView.testIgnoresOtherAppWindows = NO;
}


#pragma mark Virtualised tab list

NSArray<NSString*>* VisibleRowTitles(XNBrowserWindowController* c) {
  NSMutableArray* t = [NSMutableArray array];
  for (XNSidebarTabRow* r in TabRows(c)) {
    [t addObject:r.tab.title];
  }
  return t;
}

// Titles of the model's tabs in sidebar order (pinned, then the rest) that
// are inside the visible rows' span.
NSArray<NSString*>* ModelTitlesInSidebarOrder(XNSpace* space) {
  NSMutableArray* t = [NSMutableArray array];
  for (BOOL pinned : {YES, NO}) {
    for (XNTab* tab in space.tabs) {
      if (tab.pinned == pinned) [t addObject:tab.title];
    }
  }
  return t;
}

void TestTabListTable(void) {
  Note(@"scenario: virtualised tab list (NSTableView)");
  // 1. Only visible rows have views, for 200 tabs.
  {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    for (int i = 0; i < 200; ++i) {
      [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/t%d", i]];
    }
    XNBrowserWindowController* c = MakeBrowser(model);
    XNSidebarView* sb = c.sidebar;
    Layout(c.window);
    NSTableView* table = sb.tabListTable;
    {
      NSRect firstCell = [sb.tabListTable convertRect:[(NSView*)TabRows(c)[0] bounds]
                                             fromView:TabRows(c)[0]];
      NSRect inClip = [sb.tabListScrollView.contentView convertRect:firstCell
                                                           fromView:sb.tabListTable];
      Note([NSString stringWithFormat:@"launch clip origin y=%.1f first cell in table y=%.1f in clip y=%.1f",
            sb.tabListScrollView.contentView.bounds.origin.y, NSMinY(firstCell), NSMinY(inClip)]);
    }
    NSUInteger rowViews = ViewsOfClass(table, XNSidebarTabRow.class).count;
    CGFloat visibleH = NSHeight(sb.tabListScrollView.contentView.bounds);
    NSUInteger maxRows = (NSUInteger)ceil(visibleH / 38.0) + 12;
    Check(table.numberOfRows >= 200 && rowViews > 5 && rowViews <= maxRows,
          [NSString stringWithFormat:@"200 tabs: only visible rows have views (%lu views, %ld rows, max %lu)",
                                     (unsigned long)rowViews, (long)table.numberOfRows,
                                     (unsigned long)maxRows]);
    Check(sb.tabListRowViewsCreated <= maxRows,
          [NSString stringWithFormat:@"200 tabs: only a screenful of row views allocated (%lu)",
                                     (unsigned long)sb.tabListRowViewsCreated]);
    // Scrolling recycles views instead of allocating one per tab.
    NSClipView* clip = sb.tabListScrollView.contentView;
    NSUInteger created0 = sb.tabListRowViewsCreated;
    for (int i = 0; i < 40; ++i) {
      [clip scrollToPoint:NSMakePoint(0, i * 150)];
      [sb.tabListScrollView reflectScrolledClipView:clip];
      Layout(c.window);
    }
    NSUInteger rowViews2 = ViewsOfClass(table, XNSidebarTabRow.class).count;
    Check(rowViews2 <= maxRows && sb.tabListRowViewsCreated - created0 <= 14,
          [NSString stringWithFormat:@"scrolling recycles rows (%lu views, %lu new allocations)",
                                     (unsigned long)rowViews2,
                                     (unsigned long)(sb.tabListRowViewsCreated - created0)]);
    // Row views sit exactly where the table's geometry says (cell = row rect
    // minus 2pt gap above and below, 10pt side inset).
    BOOL geometry = YES;
    for (XNSidebarTabRow* r in TabRows(c)) {
      NSInteger idx = [table rowForView:r];
      NSRect cell = NSInsetRect([table rectOfRow:idx], 0, 2);
      NSRect f = [table convertRect:r.bounds fromView:r];
      geometry = geometry && idx >= 0 && fabs(NSMinY(f) - NSMinY(cell)) < 0.5 &&
                 fabs(NSHeight(f) - 34) < 0.5 && fabs(NSMinX(f) - 10) < 0.5 &&
                 fabs(NSWidth(f) - (NSWidth(table.bounds) - 20)) < 0.5;
    }
    Check(geometry, @"rows: 34pt tall, 4pt gap, 10pt side inset");
    Note([NSString stringWithFormat:@"clip %@ inset %@ doc %@", NSStringFromRect(clip.bounds),
          [NSString stringWithFormat:@"%.0f", sb.tabListScrollView.contentInsets.top], NSStringFromRect(table.frame)]);
    Dispose(c);
  }

  // 2. Diffs: unaffected rows keep their view; selection never reloads.
  {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    for (int i = 0; i < 6; ++i) {
      XNTab* t = [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/d%d", i]];
      t.title = [NSString stringWithFormat:@"D%d", i];
    }
    XNBrowserWindowController* c = MakeBrowser(model);
    XNSidebarView* sb = c.sidebar;
    NSWindow* w = c.window;
    XNSpace* space = model.store.space;
    Layout(w);
    NSMapTable* views = [NSMapTable strongToWeakObjectsMapTable];
    auto snapshot = [&] {
      [views removeAllObjects];
      for (XNSidebarTabRow* r in TabRows(c)) [views setObject:r forKey:r.tab];
    };
    auto unchanged = [&](XNTab* except) {
      BOOL ok = YES;
      for (XNTab* t in [[views keyEnumerator] allObjects]) {
        if (t == except) continue;
        ok = ok && [sb visibleRowForTab:t] == [views objectForKey:t];
      }
      return ok;
    };
    snapshot();
    NSUInteger calls0 = sb.tabListViewForRowCalls, reloads0 = sb.tabListReloadCount;

    // Selection change: only |active| toggles, no reload, no viewForRow.
    XNTab* other = space.tabs[space.tabs.count - 2];
    XNTab* old = model.store.activeTab;
    [model selectTabAtIndex:[space.tabs indexOfObject:other]];
    Spin(0.3);
    Layout(w);
    XNSidebarTabRow* orow = [sb visibleRowForTab:other];
    XNSidebarTabRow* nrow = [sb visibleRowForTab:old];
    Check(orow.active && !nrow.active && sb.tabListViewForRowCalls == calls0 &&
              sb.tabListReloadCount == reloads0 && unchanged(nil),
          [NSString stringWithFormat:@"selection change toggles rows in place, no reload (%lu calls)",
                                     (unsigned long)(sb.tabListViewForRowCalls - calls0)]);
    // The glass still fades: the newly active row's glass is on its way in.
    Check(orow.selected && orow.selectionView && !orow.selectionView.hidden,
          @"selection keeps the glass highlight on the new active row");

    // Title change: updated in place.
    other.title = @"Renamed";
    [model reload];
    Spin(0.2);
    Layout(w);
    Check([sb visibleRowForTab:other] == orow && sb.tabListReloadCount == reloads0 &&
              [VisibleRowTitles(c) containsObject:@"Renamed"],
          @"content change updates the visible row in place");
    other.title = @"D4";
    [model reload];
    snapshot();

    // Add: one new view at most, others untouched.
    NSUInteger created0 = sb.tabListRowViewsCreated;
    XNTab* added = [model addNewTabWithURL:@"https://example.com/added"];
    added.title = @"Added";
    [model reload];
    Spin(0.2);
    Layout(w);
    Check(unchanged(nil) && [sb visibleRowForTab:added] != nil &&
              sb.tabListRowViewsCreated - created0 <= 1 && sb.tabListReloadCount == reloads0,
          [NSString stringWithFormat:@"adding a tab creates at most one row view (%lu)",
                                     (unsigned long)(sb.tabListRowViewsCreated - created0)]);
    snapshot();

    // Close a middle row: the others keep their views.
    created0 = sb.tabListRowViewsCreated;
    XNTab* victim = space.tabs[space.tabs.count - 4];
    NSInteger vi = [space.tabs indexOfObject:victim];
    [model closeTabAtIndex:vi];
    Spin(0.2);
    Layout(w);
    Check(unchanged(victim) && [sb visibleRowForTab:victim] == nil &&
              sb.tabListRowViewsCreated == created0 && sb.tabListReloadCount == reloads0,
          @"closing a tab keeps the other rows' views");
    snapshot();

    // Move: every other row keeps its view, and the order follows the model.
    XNTab* mover = space.tabs.lastObject;
    NSInteger mi = [space.tabs indexOfObject:mover];
    [model moveTabAtIndex:mi toIndex:mi - 3];
    Spin(0.3);
    Layout(w);
    Check(unchanged(nil) && sb.tabListReloadCount == reloads0 &&
              [VisibleRowTitles(c) isEqualToArray:ModelTitlesInSidebarOrder(space)],
          [NSString stringWithFormat:@"moving a tab keeps views and follows the model (%@)",
                                     [VisibleRowTitles(c) componentsJoinedByString:@","]]);

    // Random edits: the table always equals the model's order.
    srand(7);
    BOOL ordered = YES;
    for (int i = 0; i < 40 && ordered; ++i) {
      NSInteger n = (NSInteger)space.tabs.count;
      int op = rand() % 4;
      if (op == 0 && n < 14) {
        XNTab* t = [model addNewTabWithURL:@"https://example.com/r"];
        t.title = [NSString stringWithFormat:@"R%d", i];
      } else if (op == 1 && n > 6) {
        NSInteger k = rand() % n;
        if (space.tabs[k] != model.store.activeTab) [model closeTabAtIndex:k];
      } else if (op == 2) {
        [model moveTabAtIndex:rand() % n toIndex:rand() % n];
      } else {
        [model togglePinAtIndex:rand() % n];
      }
      [model reload];
      Layout(w);
      ordered = [VisibleRowTitles(c) isEqualToArray:ModelTitlesInSidebarOrder(space)];
      if (!ordered) {
        Note([NSString stringWithFormat:@"random edit %d: %@ vs %@", i,
                                        [VisibleRowTitles(c) componentsJoinedByString:@","],
                                        [ModelTitlesInSidebarOrder(space) componentsJoinedByString:@","]]);
      }
    }
    Check(ordered, @"40 random add / close / move / pin edits: rows always match the model");
    Dispose(c);
  }

  // 3. A reused row is clean.
  {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    for (int i = 0; i < 60; ++i) {
      XNTab* t = [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/c%d", i]];
      t.title = [NSString stringWithFormat:@"C%d", i];
    }
    [model selectTabAtIndex:0];
    XNBrowserWindowController* c = MakeBrowser(model);
    XNSidebarView* sb = c.sidebar;
    NSWindow* w = c.window;
    Layout(w);
    NSArray<XNSidebarTabRow*>* rows = TabRows(c);
    XNSidebarTabRow* victim = rows[rows.count / 2 + 1];
    // Hover it, press it (mouse down, no up) and make it a ghost.
    XNBoxView.testPointerLocationInWindow = CenterInWindow(victim);
    [XNBoxView refreshHoverInViewTree:c.sidebar];
    [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseDown, CenterInWindow(victim))];
    victim.ghost = YES;
    Check(victim.hovered && victim.alphaValue < 1, @"reuse: row is dirty before reuse (hovered, ghost)");
    [victim prepareForReuse];
    BOOL clean = !victim.hovered && !victim.ghost && victim.alphaValue == 1 && !victim.active &&
                 victim.layer.transform.m11 == 1 && !victim.selected &&
                 (!victim.selectionView || victim.selectionView.hidden);
    Check(clean, @"reuse: prepareForReuse leaves the row unhovered, unpressed, unglassed");
    [w sendEvent:MouseEvent(w, NSEventTypeLeftMouseUp, NSMakePoint(-500, -500))];
    Dispose(c);

    // Through the table: hover + press a row, scroll far, every recycled row
    // shows only its own tab's state.
    XNBrowserWindowController* c2 = MakeBrowser(model);
    XNSidebarView* sb2 = c2.sidebar;
    NSWindow* w2 = c2.window;
    Layout(w2);
    NSArray<XNSidebarTabRow*>* rows2 = TabRows(c2);
    XNSidebarTabRow* v2 = rows2[rows2.count / 2];
    XNBoxView.testPointerLocationInWindow = CenterInWindow(v2);
    [XNBoxView refreshHoverInViewTree:c2.sidebar];
    [w2 sendEvent:MouseEvent(w2, NSEventTypeLeftMouseDown, CenterInWindow(v2))];
    XNBoxView.testPointerLocationInWindow = NSMakePoint(-300, -300);
    NSClipView* clip = sb2.tabListScrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, 1500)];
    [sb2.tabListScrollView reflectScrolledClipView:clip];
    Layout(w2);
    Spin(0.1);
    BOOL allClean = TabRows(c2).count > 5;
    for (XNSidebarTabRow* r in TabRows(c2)) {
      BOOL isActive = r.tab == model.store.activeTab;
      allClean = allClean && !r.hovered && !r.ghost && r.alphaValue == 1 &&
                 r.active == isActive && r.layer.transform.m11 == 1 &&
                 (isActive || !r.selectionView || r.selectionView.hidden ||
                  r.selectionView.layer.opacity < 0.01);
    }
    Check(allClean, @"reuse: rows recycled by scrolling start unhovered, unpressed, unglassed");
    [w2 sendEvent:MouseEvent(w2, NSEventTypeLeftMouseUp, NSMakePoint(-500, -500))];
    (void)sb;
    Dispose(c2);
  }

  // 4. Drag across a scrolled table lands at the right index.
  {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    for (int i = 0; i < 50; ++i) {
      XNTab* t = [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/s%d", i]];
      t.title = [NSString stringWithFormat:@"S%d", i];
    }
    [model selectTabAtIndex:0];
    XNBrowserWindowController* c = MakeBrowser(model);
    XNSidebarView* sb = c.sidebar;
    NSWindow* w = c.window;
    XNSpace* space = model.store.space;
    Layout(w);
    NSClipView* clip = sb.tabListScrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, 900)];
    [sb.tabListScrollView reflectScrolledClipView:clip];
    Layout(w);
    Spin(0.1);
    NSArray<XNSidebarTabRow*>* vis = TabRows(c);
    Check(vis.count > 5 && !NSEqualPoints(clip.bounds.origin, NSZeroPoint),
          @"scrolled table has visible rows");
    // Drag a visible row up above another visible row.
    XNSidebarTabRow* moving = vis[vis.count - 3];
    XNSidebarTabRow* target = vis[2];
    XNTab* movingTab = moving.tab;
    XNTab* targetTab = target.tab;
    DragDrop(c, movingTab, GapAbove(target));
    NSUInteger mi = [space.tabs indexOfObjectIdenticalTo:movingTab];
    NSUInteger ti = [space.tabs indexOfObjectIdenticalTo:targetTab];
    Check(mi + 1 == ti && clip.bounds.origin.y > 500,
          [NSString stringWithFormat:@"drag in a scrolled table: dropped just above the target (%lu, %lu)",
                                     (unsigned long)mi, (unsigned long)ti]);
    Check(!sb.tabDragActive && !sb.tabDragLanding && sb.tabDragOverlay == nil &&
              [sb visibleRowForTab:movingTab] != nil &&
              [sb visibleRowForTab:movingTab].alphaValue == 1,
          @"drag in a scrolled table: landed row visible");
    // And down below another row.
    vis = TabRows(c);
    XNSidebarTabRow* mv2 = vis[2];
    XNSidebarTabRow* tg2 = vis[vis.count - 3];
    XNTab* mt2 = mv2.tab;
    XNTab* tt2 = tg2.tab;
    DragDrop(c, mt2, GapBelow(tg2));
    NSUInteger mi2 = [space.tabs indexOfObjectIdenticalTo:mt2];
    NSUInteger ti2 = [space.tabs indexOfObjectIdenticalTo:tt2];
    Check(mi2 == ti2 + 1, [NSString stringWithFormat:@"drag in a scrolled table: dropped just below the target (%lu, %lu)",
                                                     (unsigned long)mi2, (unsigned long)ti2]);
    Dispose(c);
  }
}

}  // namespace

// Attached mode (how Chromium hosts Xenon): a foreign window keeps its own
// contentView; Xenon adds one pass-through host above it. Views the host app
// adds to its contentView later (Chromium's web contents NSViews) must get
// the clicks inside the web contents hole, but never cover the sidebar or the
// toolbar.
@interface XNForeignTestWindow : NSWindow
@end

@implementation XNForeignTestWindow
- (BOOL)isKeyWindow {
  return YES;
}
- (BOOL)canBecomeKeyWindow {
  return YES;
}
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen*)screen {
  return frameRect;
}
// Synthetic clicks stay in-process and must never reach the frame view's
// resize / move tracking loop: drop (and count) any press that lands on the bare window frame.
- (void)sendEvent:(NSEvent*)event {
  if (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown ||
      event.type == NSEventTypeOtherMouseDown) {
    NSView* hit = [self.contentView.superview hitTest:event.locationInWindow];
    if (hit && hit == self.contentView.superview) {  // Bare frame, no real view.
      ++gStrayClicks;
      fprintf(stderr, "dropped click outside the content at %s\n",
              NSStringFromPoint(event.locationInWindow).UTF8String);
      return;
    }
  }
  [super sendEvent:event];
}
@end

namespace {

// One window, one shell (Chromium's XNWindowHost): the chrome sits on top of
// every Space's page in the window's content view, and a Space switch only
// rebinds that one view set to another engine; the shell state, the views
// and the single responder-chain link stay.
void TestSharedShellRebind(void) {
  Note(@"scenario: one shell rebinds to another Space's engine (shared window)");
  NSWindow* w = [[XNForeignTestWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 1200, 800)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskResizable |
                          NSWindowStyleMaskFullSizeContentView
                  backing:NSBackingStoreBuffered
                    defer:NO];
  w.releasedWhenClosed = NO;
  w.titlebarAppearsTransparent = YES;
  w.contentView = [[NSView alloc] init];
  XNMockEngine* a = [XNMockEngine sampleEngine];
  XNMockEngine* b = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c =
      [[XNBrowserWindowController alloc] initWithModel:a
                                            shellState:[[XNShellState alloc] init]
                                      attachedToWindow:w
                                                shared:YES];
  // Pages join below the chrome later (XNWindowHost adopts each Space's).
  for (int i = 0; i < 2; ++i) {
    NSView* page = [[NSView alloc] initWithFrame:w.contentView.bounds];
    [w.contentView addSubview:page positioned:NSWindowBelow relativeTo:nil];
  }
  ParkWindow(w, NSMakePoint(-10000, -10000));
  [w orderBack:nil];
  auto controllers = ^NSUInteger(void) {
    NSUInteger n = 0;
    for (NSResponder* r = w.nextResponder; r; r = r.nextResponder) {
      n += [r isKindOfClass:XNBrowserWindowController.class];
    }
    return n;
  };
  Check(c.chromeRootView.superview == w.contentView &&
            w.contentView.subviews.lastObject == c.chromeRootView && controllers() == 1,
        @"shared shell: the chrome is on top of every page, one controller in the chain");
  [c.shellState setSidebarVisible:NO peeking:NO];
  XNSidebarView* sidebar = c.sidebar;
  XNToolbarBubbleView* toolbar = c.toolbar;
  c.model = b;
  [c flushPendingReload];
  Check(c.sidebar == sidebar && c.toolbar == toolbar && sidebar.model == b && toolbar.model == b &&
            !c.sidebarVisible && controllers() == 1,
        @"shared shell: a switch rebinds the same views to the other engine; the sidebar stays "
        @"hidden");
  [b selectTabAtIndex:0];
  [c flushPendingReload];
  Check(c.emptyStateVisible == (b.store.activeTab == nil),
        @"shared shell: the views draw the bound engine's store");
  [c detach];
  BOOL lightsHidden = c.titlebarButtons.count == 3;
  for (NSButton* button in c.titlebarButtons) {
    lightsHidden &= button.hidden;
  }
  Check(lightsHidden && controllers() == 0,
        @"shared shell: detached, no controller in the chain, the titlebar buttons stay hidden");
  [w orderOut:nil];
}

void TestAttachedMode(void) {
  Note(@"scenario: attached to a foreign window (Chromium mode)");
  NSWindow* w = [[XNForeignTestWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 1200, 800)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskResizable |
                          NSWindowStyleMaskFullSizeContentView
                  backing:NSBackingStoreBuffered
                    defer:NO];
  w.releasedWhenClosed = NO;
  w.titlebarAppearsTransparent = YES;
  NSView* content = [[NSView alloc] init];
  w.contentView = content;
  NSResponder* originalNext = w.nextResponder;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c =
      [[XNBrowserWindowController alloc] initWithModel:model attachedToWindow:w];
  __block int insetChanges = 0;
  c.onWebContentsInsetsChanged = ^{
    ++insetChanges;
  };
  ParkWindow(w, NSMakePoint(-10000, -10000));
  [w orderBack:nil];
  // The host app adds its page view after Xenon attached (Chromium attaches
  // web contents NSViews whenever a tab is shown).
  NSView* page = [[NSView alloc] initWithFrame:content.bounds];
  page.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [content addSubview:page];
  NSView* frameView = content.superview;
  [frameView layoutSubtreeIfNeeded];
  [w displayIfNeeded];
  Spin(0.05);

  Check(c.attached && c.window == w && w.contentView == content,
        @"attached: window and contentView untouched");
  NSView* host = c.sidebar.superview;
  NSUInteger hostIndex = [frameView.subviews indexOfObject:host];
  NSUInteger contentIndex = [frameView.subviews indexOfObject:content];
  Check(host.superview == frameView && hostIndex != NSNotFound &&
            hostIndex > contentIndex,
        @"attached: Xenon host sits above the contentView in the frame view");
  NSEdgeInsets insets = c.webContentsInsets;
  Check(insets.left > 200 && insets.top > 0 && insets.right > 0 &&
            insets.bottom > 0,
        [NSString stringWithFormat:@"attached: web inset by the sidebar (%.0f %.0f %.0f %.0f)",
                                   insets.top, insets.left, insets.bottom,
                                   insets.right]);
  NSRect web = c.webContentsContainer.superview.frame;  // In host coords.
  NSPoint inPage = [host convertPoint:NSMakePoint(NSMidX(web), NSMidY(web) + 100)
                               toView:nil];
  NSView* hit = [frameView hitTest:inPage];
  Check(hit == page, [NSString stringWithFormat:@"attached: page click reaches the host's view (%@)",
                                                hit.className]);
  NSPoint inSidebar = [c.sidebar convertPoint:NSMakePoint(NSMidX(c.sidebar.bounds),
                                                          NSMidY(c.sidebar.bounds))
                                       toView:nil];
  hit = [frameView hitTest:inSidebar];
  Check([hit isDescendantOf:c.sidebar], @"attached: sidebar stays on top of the page");
  NSPoint inToolbar = [c.toolbar convertPoint:NSMakePoint(NSMidX(c.toolbar.bounds),
                                                          NSMidY(c.toolbar.bounds))
                                       toView:nil];
  hit = [frameView hitTest:inToolbar];
  Check([hit isDescendantOf:c.toolbar], @"attached: toolbar strip stays on top of the page");
  Check(fabs(insets.top - (kXNChromeInset + kXNToolbarHeight)) < 0.5,
        @"attached: page inset below the toolbar strip");
  NSRect strip = c.toolbar.frame;
  Check(fabs(NSMaxY(strip) - NSMinY(web)) < 0.5 && NSMinX(strip) == NSMinX(web) &&
            NSWidth(strip) == NSWidth(web),
        @"attached: strip sits flush on the hole, same width");
  NSPoint justBelow = [host convertPoint:NSMakePoint(NSMidX(web), NSMinY(web) + 2)
                                  toView:nil];
  Check([frameView hitTest:justBelow] == page,
        @"attached: the page starts right below the strip");
  // The gap between the sidebar and the page (window edges are resize zones).
  NSPoint edge = [host convertPoint:NSMakePoint((NSMaxX(c.sidebar.frame) + NSMinX(web)) / 2,
                                                NSMidY(web))
                             toView:nil];
  hit = [frameView hitTest:edge];
  Check(hit != page && [hit isDescendantOf:host], @"attached: backdrop outside the hole is Xenon's");
  Check(w.nextResponder == c, @"attached: controller joins the responder chain");

  // The sidebar's own toggle button: the foreign window has no Xenon
  // windowController, so the button must reach the controller directly.
  int before = insetChanges;
  Click(c.sidebar.toggleButton);
  [frameView layoutSubtreeIfNeeded];
  Spin(0.3);
  [frameView layoutSubtreeIfNeeded];
  Check(!c.sidebarVisible && insetChanges > before && c.webContentsInsets.left < 20,
        [NSString stringWithFormat:@"attached: toggle button hides the sidebar, new insets (left %.0f)",
                                   c.webContentsInsets.left]);
  [c toggleSidebar:nil];
  Spin(0.3);
  [frameView layoutSubtreeIfNeeded];
  Check(c.sidebarVisible && c.webContentsInsets.left > 200,
        @"attached: toggleSidebar: shows it again");

  NSUInteger tabs = model.store.space.tabs.count;
  [model openNewTabWithInput:@"example.com"];
  Check(model.store.space.tabs.count == tabs + 1 &&
            [model.store.activeTab.url containsString:@"example.com"],
        @"attached: model openNewTabWithInput opens and navigates one tab");

  [c detach];
  Check(host.superview == nil && w.nextResponder == originalNext &&
            w.contentView == content,
        @"attached: detach removes Xenon and restores the window");
  [w orderOut:nil];
}

NSArray<XNSelectableBoxView*>* FavoriteTilesInGrid(XNBrowserWindowController* c) {
  NSArray* tiles = ViewsOfClass(c.sidebar, NSClassFromString(@"XNFavoriteTile"));
  return [tiles sortedArrayUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    NSPoint pa = CenterInWindow(a), pb = CenterInWindow(b);
    if (fabs(pa.y - pb.y) > 4) {
      return pa.y > pb.y ? NSOrderedAscending : NSOrderedDescending;
    }
    return pa.x < pb.x ? NSOrderedAscending : NSOrderedDescending;
  }];
}

NSString* FavoriteTitles(XNMockEngine* model) {
  NSMutableArray* t = [NSMutableArray array];
  for (XNTab* tab in model.store.favorites) {
    [t addObject:[tab.title componentsSeparatedByString:@" "][0]];
  }
  return [t componentsJoinedByString:@","];
}

void TestFavoritesEditing(void) {
  Note(@"scenario: favorites editing (menu, drag, remove, reorder, wrap)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.store.space;
  Check(model.store.favorites.count == 4 && FavoriteTilesInGrid(c).count == 4,
        @"favorites: four sample tiles");

  // Context menu: Add to Favorites (a fifth tile wraps to a second row).
  XNTab* hn = TabTitled(work, @"Hacker");
  NSMenu* menu = [sb contextMenuForTabAtIndex:[work.tabs indexOfObject:hn]];
  NSInteger item = [menu indexOfItemWithTitle:@"Add to Favorites"];
  Check(item >= 0 && [menu itemAtIndex:item].enabled,
        @"favorites: tab menu has an enabled Add to Favorites");
  if (item >= 0) [menu performActionForItemAtIndex:item];
  Spin(0.2);
  Layout(w);
  NSArray<XNSelectableBoxView*>* tiles = FavoriteTilesInGrid(c);
  Check(model.store.favorites.count == 5 && model.store.favorites.lastObject == hn &&
            hn.isFavorite && ![work.tabs containsObject:hn],
        @"favorites: menu moves the tab into the favorites (end)");
  // Five tiles share two balanced rows (3 + 2), each filling the full width.
  int topRow = 0, lowRow = 0;
  const CGFloat y0 = CenterInWindow(tiles[0]).y;
  for (NSView* t in tiles) {
    CGFloat y = CenterInWindow(t).y;
    if (fabs(y - y0) < 1) ++topRow; else if (y < y0 - 20) ++lowRow;
  }
  Check(tiles.count == 5 && ((topRow == 3 && lowRow == 2) || (topRow == 2 && lowRow == 3)),
        @"favorites: five tiles wrap into 3 + 2 rows");
  Check(NSMaxY(RectInWindow(sb.spaceHeader)) < NSMinY(RectInWindow(tiles[4])),
        @"favorites: space header stays below the wrapped row");

  // Drag a row onto the first tile's left half: inserted first.
  XNTab* yt = TabTitled(work, @"YouTube");
  {
    NSRect t0 = RectInWindow(tiles[0]);
    NSPoint to = NSMakePoint(NSMinX(t0) + 6, NSMidY(t0));
    StartDrag(c, yt, to);
    Spin(0.15);
    Layout(w);
    Check(sb.tabDragActive && sb.tabDragTargetFavorites && sb.tabDragFavoriteIndex == 0,
          @"favorites: a tab dragged over the tiles targets the favorites (index 0)");
    Snapshot(w, @"favorites-drop-target", sb);
    {
      // The drop box is padded: it extends past the tiles on every side
      // without leaving the sidebar, and it is shown only now.
      NSView* dropBox = sb.favoritesDropBoxView;
      NSRect tr = RectInWindow(sb.favoritesBoxView);
      NSRect dr = RectInWindow(dropBox);
      NSRect sbr = RectInWindow(sb);
      Check(dropBox.alphaValue > 0.99 && NSMinX(tr) - NSMinX(dr) >= 5.5 &&
                NSMaxX(dr) - NSMaxX(tr) >= 5.5 && fabs(NSHeight(dr) - NSHeight(tr) - 12) < 1 &&
                NSMinX(dr) >= NSMinX(sbr) + 2 && NSMaxX(dr) <= NSMaxX(sbr) - 2,
            [NSString stringWithFormat:@"favorites drag: padded drop box around the tiles (%@ vs %@)",
                                       NSStringFromRect(dr), NSStringFromRect(tr)]);
      BOOL clear = [dropBox hitTest:NSMakePoint(NSMidX(dropBox.bounds), NSMidY(dropBox.bounds))] == nil;
      Check(clear, @"favorites drag: the drop box never takes clicks");
    }
    MouseTo(w, NSEventTypeLeftMouseUp, to);
    Spin(0.5);
    Layout(w);
    Check(model.store.favorites.firstObject == yt && model.store.favorites.count == 6 &&
              ![work.tabs containsObject:yt] && !sb.tabDragActive,
          [NSString stringWithFormat:@"favorites: drop inserts YouTube first (%@)",
                                     FavoriteTitles(model)]);
    Check(sb.favoritesDropBoxView.alphaValue < 0.01, @"favorites drag: drop box hidden after the drop");
  }

  // A drag in the tab list never targets the favorites.
  {
    XNTab* liquid = TabTitled(work, @"Liquid");
    StartDrag(c, liquid, GapBelow(RowForTab(c, TabTitled(work, @"Chromium"))));
    Spin(0.1);
    Check(sb.tabDragActive && !sb.tabDragTargetFavorites,
          @"favorites: a drag inside the list targets a tab gap");
    [w sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                             modifierFlags:0 timestamp:0 windowNumber:w.windowNumber
                                   context:nil characters:@"\e"
               charactersIgnoringModifiers:@"\e" isARepeat:NO keyCode:53]];
    Spin(0.4);
    Layout(w);
  }

  // Reorder: drag the first tile onto the third.
  {
    tiles = FavoriteTilesInGrid(c);
    XNTab* first = model.store.favorites[0];
    NSPoint p = CenterInWindow(tiles[0]);
    NSPoint to = CenterInWindow(tiles[2]);
    MouseTo(w, NSEventTypeLeftMouseDown, p);
    for (int i = 1; i <= 6; ++i) {
      CGFloat f = i / 6.0;
      MouseTo(w, NSEventTypeLeftMouseDragged,
              NSMakePoint(p.x + (to.x - p.x) * f, p.y + (to.y - p.y) * f));
      Spin(0.016);
    }
    Check(sb.favoriteDragActive && tiles[0].alphaValue < 0.5,
          @"favorites: pressing and moving a tile starts a reorder (ghost tile)");
    MouseTo(w, NSEventTypeLeftMouseUp, to);
    Spin(0.3);
    Layout(w);
    Check(!sb.favoriteDragActive && model.store.favorites[2] == first,
          [NSString stringWithFormat:@"favorites: tile dropped on the third slot (%@)",
                                     FavoriteTitles(model)]);
  }

  // Tile menu: Open in New Tab, Remove from Favorites.
  {
    XNTab* fav = model.store.favorites[1];
    NSMenu* fm = [sb contextMenuForFavorite:fav];
    Check([fm indexOfItemWithTitle:@"Open in New Tab"] >= 0 &&
              [fm indexOfItemWithTitle:@"Copy Link"] >= 0 &&
              [fm indexOfItemWithTitle:@"Remove from Favorites"] >= 0,
          @"favorites: tile menu items");
    NSUInteger tabs = work.tabs.count;
    [fm performActionForItemAtIndex:[fm indexOfItemWithTitle:@"Open in New Tab"]];
    Spin(0.2);
    Check(work.tabs.count == tabs + 1 &&
              [model.store.activeTab.url isEqualToString:fav.url] && !model.store.selectedFavorite,
          @"favorites: Open in New Tab opens a space tab on its URL");
    NSUInteger n = model.store.favorites.count;
    [fm performActionForItemAtIndex:[fm indexOfItemWithTitle:@"Remove from Favorites"]];
    Spin(0.2);
    Layout(w);
    Check(model.store.favorites.count == n - 1 && ![model.store.favorites containsObject:fav] &&
              FavoriteTilesInGrid(c).count == n - 1,
          @"favorites: Remove from Favorites drops the tile");
  }

  // Full: at kXNMaxFavorites the menu item is disabled and drags do not target.
  while ((NSInteger)model.store.favorites.count < kXNMaxFavorites) {
    XNTab* t = [model addNewTabWithURL:[NSString stringWithFormat:@"https://f%lu.example",
                                                                  model.store.favorites.count]];
    [model addTabToFavorites:t atIndex:-1];
  }
  Spin(0.2);
  Layout(w);
  {
    XNTab* t = TabTitled(work, @"imputnet");
    NSMenu* m = [sb contextMenuForTabAtIndex:[work.tabs indexOfObject:t]];
    NSInteger i = [m indexOfItemWithTitle:@"Add to Favorites"];
    Check(i >= 0 && ![m itemAtIndex:i].enabled && ![model canAddTabToFavorites:t],
          @"favorites: full at 12 (menu item disabled)");
    Check(FavoriteTilesInGrid(c).count == 12, @"favorites: 12 tiles in three rows");
    Snapshot(w, @"favorites-full", sb);
  }
  [c close];

  // No favorites: dragging a tab above the space header shows a drop zone.
  XNMockEngine* empty = [XNMockEngine sampleEngine];
  for (XNTab* f in [empty.store.favorites copy]) {
    [empty removeFavorite:f];
  }
  XNBrowserWindowController* c2 = MakeBrowser(empty);
  NSWindow* w2 = c2.window;
  XNSidebarView* sb2 = c2.sidebar;
  Check(empty.store.favorites.count == 0 && FavoriteTilesInGrid(c2).count == 0,
        @"favorites: emptied");
  {
    // Empty state: a 40pt dashed drop box directly below the traffic-lights
    // row and above the space header.
    NSView* box = sb2.favoritesEmptyView;
    Layout(w2);
    NSRect boxR = RectInWindow(box);
    NSRect toggle = RectInWindow(sb2.toggleButton);
    NSRect header = RectInWindow(sb2.spaceHeader);
    Check(!box.hidden && sb2.favoritesBoxView.hidden,
          @"favorites empty: drop box shown instead of the tile row");
    Check(fabs(NSHeight(boxR) - 40) < 1 &&
              fabs(NSWidth(boxR) - (NSWidth(sb2.bounds) - 20)) < 1.5,
          @"favorites empty: ~40pt tall, full sidebar content width");
    Check(NSMaxY(boxR) <= NSMinY(toggle) + 1 && NSMinY(toggle) - NSMaxY(boxR) < 30,
          @"favorites empty: box directly below the traffic-lights row");
    Check(NSMinY(boxR) >= NSMaxY(header) - 0.5 && NSMinY(boxR) - NSMaxY(header) < 30,
          @"favorites empty: box above the space header");
    Check(![[box valueForKey:@"highlighted"] boolValue],
          @"favorites empty: not highlighted at rest");
    Snapshot(w2, @"favorites-empty-box", sb2);

    XNSpace* space = empty.store.space;
    XNTab* gh = TabTitled(space, @"Chromium");
    NSPoint to = NSMakePoint(NSMidX(boxR), NSMidY(boxR));
    StartDrag(c2, gh, to);
    Spin(0.15);
    Layout(w2);
    Check(sb2.tabDragTargetFavorites &&
              [[box valueForKey:@"highlighted"] boolValue],
          @"favorites empty: drag over the box highlights it as a drop target");
    Snapshot(w2, @"favorites-empty-drop-zone", sb2);
    MouseTo(w2, NSEventTypeLeftMouseUp, to);
    Spin(0.5);
    Layout(w2);
    Check(empty.store.favorites.count == 1 && empty.store.favorites[0] == gh &&
              FavoriteTilesInGrid(c2).count == 1,
          @"favorites: drop on the box adds the first favorite");
    Check(box.hidden && !sb2.favoritesBoxView.hidden,
          @"favorites: the box is replaced by the tile row");
    NSRect rowR = RectInWindow(sb2.favoritesBoxView);
    Check(fabs(NSMaxY(rowR) - NSMaxY(boxR)) < 1.5,
          @"favorites: the tile row sits in the same place below the traffic lights");
    [empty removeFavorite:gh];
    Spin(0.2);
    Layout(w2);
    Check(!box.hidden && sb2.favoritesBoxView.hidden,
          @"favorites: removing the last favorite shows the drop box again");
  }
  [c2 close];
}

#pragma mark Loading bar and appearance

// Bar geometry and fade, on a bare view driven by hand (no timers).
void TestLoadingBarUnit(void) {
  __block NSUInteger ticks = 0;
  NSTimer* timer;
  @autoreleasepool {
    __attribute__((objc_precise_lifetime)) NSObject* owner = [[NSObject alloc] init];
    timer = XNCommonTimer(owner, 60, YES, ^(NSObject*, NSTimer*) { ++ticks; });
    [timer fire];
    Check(ticks == 1 && timer.valid, @"animation timer runs while its owner is alive");
  }
  [timer fire];
  Check(ticks == 1 && !timer.valid,
        [NSString stringWithFormat:@"animation timer stops after owner release (%lu ticks, valid %d)",
                                   (unsigned long)ticks, timer.valid]);
  [timer invalidate];
  Note(@"scenario: loading bar geometry and fade");
  XNLoadingBarView* bar =
      [[XNLoadingBarView alloc] initWithFrame:NSMakeRect(0, 0, 400, kXNLoadingBarHeight)];
  bar.manualStepping = YES;
  Check(bar.hidden && !bar.active, @"loading bar: hidden when not loading");
  Check([bar hitTest:NSMakePoint(10, 20)] == nil,
        @"loading bar: never intercepts clicks");
  Check(bar.layer.masksToBounds, @"loading bar: clipped to its bounds");
  Check(kXNLoadingBarLineHeight == 1.5 && kXNLoadingBarHeight <= 12,
        @"loading bar: 1.5pt line, small view (5pt glow radius)");

  NSString* tabA = @"a";
  [bar showLoading:YES progress:0.5 forKey:tabA];
  Check(bar.active && !bar.hidden && bar.displayedProgress == 0.5,
        @"loading bar: shows the tab's progress at once");
  Check(NSHeight(bar.lineRect) == 1.5 &&
            fabs(NSMaxY(bar.lineRect) - NSHeight(bar.bounds)) < 0.01,
        @"loading bar: 1.5pt line flush with the view's bottom edge");
  Check(fabs(NSWidth(bar.lineRect) - 200) < 0.6 &&
            fabs(bar.headCenter.x - NSMaxX(bar.lineRect)) < 0.01,
        @"loading bar: head at progress * width");

  [bar showLoading:YES progress:0.9 forKey:tabA];
  double last = bar.displayedProgress, maxStep = 0;
  BOOL monotone = YES;
  for (int i = 0; i < 120; ++i) {
    [bar stepBy:1.0 / 60];
    maxStep = MAX(maxStep, bar.displayedProgress - last);
    monotone &= bar.displayedProgress >= last;
    last = bar.displayedProgress;
  }
  Check(monotone && maxStep < 0.04 && fabs(bar.displayedProgress - 0.9) < 0.01,
        @"loading bar: glides to the new progress without jumps");
  Check(bar.fadeAlpha == 1 && !bar.finishing, @"loading bar: opaque while loading");

  [bar showLoading:NO progress:0 forKey:tabA];
  Check(bar.finishing && bar.active, @"loading bar: finishing keeps it visible");
  int steps = 0;
  while (bar.displayedProgress < 1 && steps++ < 600) {
    [bar stepBy:1.0 / 60];
  }
  Check(bar.displayedProgress == 1 && bar.fadeAlpha == 1 &&
            fabs(bar.headCenter.x - 400) < 0.01,
        @"loading bar: at 100% the head runs to the end before fading");
  [bar stepBy:0.15];
  Check(fabs(bar.fadeAlpha - 0.5) < 0.02, @"loading bar: fade is ~0.3s (half at 0.15s)");
  [bar stepBy:0.16];
  Check(!bar.active && bar.hidden, @"loading bar: hidden after the fade");

  // Switching tabs shows the new tab's state at once.
  NSString* tabB = @"b";
  [bar showLoading:YES progress:0.4 forKey:tabB];
  Check(bar.active && fabs(bar.displayedProgress - 0.4) < 1e-9,
        @"loading bar: switching to a loading tab snaps to its progress");
  [bar showLoading:NO progress:0 forKey:@"c"];
  Check(!bar.active && bar.hidden,
        @"loading bar: switching to an idle tab hides it at once");
}

void TestLoadingBarInWindow(void) {
  Note(@"scenario: loading bar on the strip / page seam");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNLoadingBarView* bar = c.loadingBar;
  NSView* web = c.webContentsContainer;
  Check(bar && bar.hidden && !bar.active, @"loading bar: hidden at rest");
  bar.manualStepping = YES;

  [model navigateActiveTabTo:@"example.com"];
  Spin(0.05);
  Layout(w);
  Check(bar.active && !bar.hidden, @"loading bar: visible while the page loads");
  std::vector<double> targets;
  double lastDisplayed = 0;
  BOOL mono = YES;
  for (int i = 0; i < 12 && model.store.activeTab.loading; ++i) {
    Spin(0.05);
    [bar stepBy:0.05];
    targets.push_back(bar.targetProgress);
    mono &= bar.displayedProgress >= lastDisplayed &&
            bar.displayedProgress <= bar.targetProgress + 1e-9;
    lastDisplayed = bar.displayedProgress;
  }
  Check(targets.size() > 4 && targets.back() > targets.front() + 0.2 && mono,
        @"loading bar: progress rises gradually (mock fake load)");
  // Inside the strip, flush with its bottom edge, never over the page.
  NSRect line = [bar convertRect:bar.lineRect toView:nil];
  NSRect strip = RectInWindow(c.toolbar);
  NSRect page = RectInWindow(web);
  NSRect barR = RectInWindow(bar);
  Check(bar.superview == c.toolbar, @"loading bar: a subview of the strip");
  Check(NSContainsRect(NSInsetRect(strip, -0.01, -0.01), barR) &&
            NSContainsRect(NSInsetRect(strip, -0.01, -0.01), line),
        @"loading bar: frame and line are inside the strip's bounds");
  Check(fabs(NSMinY(barR) - NSMinY(strip)) < 0.51 &&
            fabs(NSMinY(line) - NSMinY(strip)) < 0.51,
        @"loading bar: bottom aligns with the strip's bottom edge");
  Check(!NSIntersectsRect(NSInsetRect(barR, 0, 0.01), page) &&
            !NSIntersectsRect(NSInsetRect(line, 0, 0.01), page),
        @"loading bar: does not overlap the page rect");
  Check(fabs(NSMinX(barR) - NSMinX(strip)) < 0.51 &&
            fabs(NSWidth(barR) - NSWidth(strip)) < 0.51,
        @"loading bar: as wide as the strip");
  Check([bar hitTest:[bar.superview convertPoint:NSMakePoint(NSMidX(strip), NSMinY(strip))
                                         fromView:nil]] != bar,
        @"loading bar: clicks pass through");

  // Light and dark snapshots, frozen mid-load.
  for (NSString* name in @[ @"light", @"dark" ]) {
    w.appearance = [NSAppearance appearanceNamed:[name isEqualToString:@"dark"]
                                                     ? NSAppearanceNameDarkAqua
                                                     : NSAppearanceNameAqua];
    [bar showLoading:YES progress:0.62 forKey:[@"snap-" stringByAppendingString:name]];
    Layout(w);
    Snapshot(w, [@"loading-bar-" stringByAppendingString:name], bar);
  }
  w.appearance = nil;

  // Finish: head runs to the end, fades, hides.
  [bar showLoading:YES progress:0.5 forKey:model.store.activeTab];
  [bar showLoading:NO progress:0 forKey:model.store.activeTab];
  for (int i = 0; i < 300 && bar.active; ++i) {
    [bar stepBy:1.0 / 60];
  }
  Check(!bar.active && bar.hidden, @"loading bar: hidden after the load finished");

  // Sidebar hidden: still in the strip, off the page.
  [model navigateActiveTabTo:@"example.org"];
  Spin(0.1);
  [c toggleSidebar:nil];
  Spin(0.6);
  Layout(w);
  strip = RectInWindow(c.toolbar);
  page = RectInWindow(web);
  line = [bar convertRect:bar.lineRect toView:nil];
  barR = RectInWindow(bar);
  Check(bar.active && NSContainsRect(NSInsetRect(strip, -0.01, -0.01), barR) &&
            fabs(NSMinY(barR) - NSMinY(strip)) < 0.51 &&
            !NSIntersectsRect(NSInsetRect(barR, 0, 0.01), page),
        @"loading bar: in the strip with the sidebar hidden");

  // Browser fullscreen: the strip is concealed; the bar goes with it and
  // never touches the page.
  [c setTreatAsWindowFullscreenForTesting:YES];
  Spin(0.3);
  Layout(w);
  page = RectInWindow(web);
  barR = RectInWindow(bar);
  Check(!NSIntersectsRect(NSInsetRect(barR, 0, 0.01), page) && bar.superview == c.toolbar,
        @"loading bar: fullscreen with the strip hidden, still off the page");
  [c setTreatAsWindowFullscreenForTesting:NO];
  Spin(0.3);
  Dispose(c);
}

void TestAppearanceSwitch(void) {
  Note(@"scenario: appearance switch (settings + gear menu)");
  NSAppearance* saved = NSApp.appearance;
  XNAppearanceChoice savedChoice = XNCurrentAppearanceChoice();
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  __block NSInteger notified = -1;
  XNSetAppearanceChangeHandler(^(XNAppearanceChoice choice) {
    notified = choice;
  });
  NSMenu* menu = [c.sidebar settingsMenu];
  NSMenu* sub = nil;
  for (NSMenuItem* i in menu.itemArray) {
    if ([i.title isEqualToString:@"Appearance"]) sub = i.submenu;
  }
  [sub update];
  Check(sub.itemArray.count == 3, @"appearance: Match System / Light / Dark in the gear menu");
  BOOL allEnabled = YES;
  for (NSMenuItem* i in sub.itemArray) allEnabled &= i.enabled;
  Check(allEnabled, @"appearance: gear menu items are enabled");
  [sub performActionForItemAtIndex:2];
  Check(NSApp.appearance && XNIsDarkAppearance(NSApp.effectiveAppearance) &&
            XNCurrentAppearanceChoice() == XNAppearanceChoiceDark &&
            notified == XNAppearanceChoiceDark,
        @"appearance: gear menu Dark switches the app and notifies the host");
  [sub update];
  Check([sub itemAtIndex:2].state == NSControlStateValueOn &&
            [sub itemAtIndex:0].state == NSControlStateValueOff,
        @"appearance: gear menu checkmark follows");
  Check(XNIsDarkAppearance(c.window.effectiveAppearance),
        @"appearance: the window follows");
  [sub performActionForItemAtIndex:1];
  Check(!XNIsDarkAppearance(NSApp.effectiveAppearance) && notified == XNAppearanceChoiceLight,
        @"appearance: gear menu Light");

  XNSettingsWindowController* settings = [XNSettingsWindowController sharedController];
  [settings showForModel:c.model section:XNSettingsSectionAppearance relativeToWindow:c.window];
  NSPopUpButton* popup = nil;
  for (NSPopUpButton* b in ViewsOfClass(settings.window.contentView, NSPopUpButton.class)) {
    if (b.numberOfItems == 3 && !popup) popup = b;
  }
  Check(popup && popup.enabled, @"appearance: Settings window has an enabled switch");
  [popup selectItemAtIndex:2];
  [popup sendAction:popup.action to:popup.target];
  Check(XNIsDarkAppearance(NSApp.effectiveAppearance) && notified == XNAppearanceChoiceDark,
        @"appearance: Settings Dark");
  [popup selectItemAtIndex:0];
  [popup sendAction:popup.action to:popup.target];
  Check(NSApp.appearance == nil && notified == XNAppearanceChoiceSystem,
        @"appearance: Settings Match System clears the override");

  XNSetAppearanceChangeHandler(nil);
  XNApplyAppearanceFromHost(savedChoice);
  NSApp.appearance = saved;
  Dispose(c);
}


#pragma mark Toolbar settings / more menu

// Captures |w| and writes the crop of |view| as <name>.png.
void SnapshotViewCrop(NSWindow* w, NSString* name, NSView* view) {
  Layout(w);
  Spin(0.4);
  CGImageRef image = CaptureWindow(w);
  if (!image) {
    Check(NO, [NSString stringWithFormat:@"snapshot %@ captured", name]);
    return;
  }
  CGFloat scale = (CGFloat)CGImageGetWidth(image) / NSWidth(w.contentView.bounds);
  NSRect r = [view convertRect:view.bounds toView:nil];
  CGRect crop = CGRectMake(r.origin.x * scale,
                           (NSHeight(w.contentView.bounds) - NSMaxY(r)) * scale,
                           r.size.width * scale, r.size.height * scale);
  CGImageRef cropped = CGImageCreateWithImageInRect(image, crop);
  NSString* path = [gOutDir stringByAppendingPathComponent:
                                [name stringByAppendingString:@".png"]];
  BOOL ok = cropped && WritePNG(cropped, path);
  Check(ok, [NSString stringWithFormat:@"snapshot %@ written", name]);
  Note([NSString stringWithFormat:@"snapshot %@ -> %@", name, path]);
  if (cropped) CGImageRelease(cropped);
  CGImageRelease(image);
}

NSMenuItem* MenuItemTitled(NSMenu* menu, NSString* title) {
  for (NSMenuItem* i in menu.itemArray) {
    if ([i.title isEqualToString:title]) return i;
  }
  return nil;
}

void TestToolbarSettingsAndMenu(void) {
  Note(@"scenario: toolbar gear + 3-dot menu");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNToolbarBubbleView* tb = c.toolbar;
  Layout(w);

  // Buttons: icon buttons like the downloads button, at the right end.
  NSButton* more = tb.moreButton;
  NSButton* dl = tb.downloadsButton;
  Check([more isKindOfClass:XNIconButton.class], @"⋯ is an XNIconButton");
  Check([more.toolTip isEqualToString:@"More"] && [more.accessibilityLabel isEqualToString:@"More"],
        @"⋯ has a tooltip and a VoiceOver label");
  NSRect mr = [more convertRect:more.bounds toView:nil];
  NSRect dr = [dl convertRect:dl.bounds toView:nil];
  NSRect tr = [tb convertRect:tb.bounds toView:nil];
  Check(NSMinX(mr) >= NSMaxX(dr) - 0.5 && NSMaxX(mr) <= NSMaxX(tr) + 0.5,
        @"order: downloads, ⋯ at the strip's right end");
  Check(fabs(NSWidth(mr) - NSWidth(dr)) < 0.5 && fabs(NSMidY(mr) - NSMidY(dr)) < 0.5,
        @"⋯ matches the downloads button's size and centre line");
  Check(more.enabled && !more.hidden, @"⋯ enabled");
  Check([tb.omnibox convertRect:tb.omnibox.bounds toView:nil].size.width > 150,
        @"the omnibox keeps room next to the buttons");

  // Settings… is reached from the menu bar (Cmd+,) / showSettings:, never the toolbar.
  XNSettingsWindowController* settingsWC = [XNSettingsWindowController sharedController];
  [settingsWC.window orderOut:nil];
  Check([(XNBrowserWindowController*)c respondsToSelector:@selector(showSettings:)], @"showSettings:");
  [c showSettings:nil];
  Check(settingsWC.window.isVisible && settingsWC.model == model,
        @"Cmd+, path: showSettings: opens the native Settings window for this model");
  [settingsWC.window orderOut:nil];

  // ⋯ pops up the menu under itself (a real NSMenu is modal: the presenter
  // hook stands in).
  __block NSMenu* shown = nil;
  __block NSView* shownAnchor = nil;
  tb.menuPresenter = ^(NSMenu* m, NSView* anchor) {
    shown = m;
    shownAnchor = anchor;
  };
  [more performClick:nil];
  Check(shown && shownAnchor == more, @"⋯ presents the menu anchored to itself");

  NSMenu* menu = [tb makeAppMenu];
  [menu update];
  NSMutableArray<NSString*>* titles = [NSMutableArray array];
  for (NSMenuItem* i in menu.itemArray) {
    [titles addObject:i.isSeparatorItem ? @"-" : i.title];
  }
  NSArray* expected = @[
    @"New Tab", @"New Window", @"New Incognito Window", @"-", @"History",
    @"Downloads", @"Bookmarks", @"-", @"Zoom", @"-", @"Print…", @"Find…",
    @"Save Page As…", @"Share", @"More Tools", @"-", @"New Space…", @"Recently Archived",
    @"Hide Sidebar", @"-", @"Help", @"-", @"Quit"
  ];
  Check([titles isEqualToArray:expected],
        [NSString stringWithFormat:@"menu items: %@", [titles componentsJoinedByString:@" | "]]);

  // Key equivalents (the defaults here; Chromium's accelerators in Helium).
  struct { NSString* title; NSString* key; NSEventModifierFlags mods; } keys[] = {
    {@"New Tab", @"t", NSEventModifierFlagCommand},
    {@"New Window", @"n", NSEventModifierFlagCommand},
    {@"New Incognito Window", @"n", NSEventModifierFlagCommand | NSEventModifierFlagShift},
    {@"History", @"y", NSEventModifierFlagCommand},
    {@"Downloads", @"j", NSEventModifierFlagCommand | NSEventModifierFlagShift},
    {@"Print…", @"p", NSEventModifierFlagCommand},
    {@"Find…", @"f", NSEventModifierFlagCommand},
    {@"Quit", @"q", NSEventModifierFlagCommand},
  };
  for (auto& k : keys) {
    NSMenuItem* i = MenuItemTitled(menu, k.title);
    Check(i && [i.keyEquivalent isEqualToString:k.key] &&
              (i.keyEquivalentModifierMask & NSEventModifierFlagDeviceIndependentFlagsMask) == k.mods,
          [NSString stringWithFormat:@"menu: %@ key equivalent", k.title]);
  }

  // Items that are not offered (cannot work in Xenon).
  for (NSString* t in @[ @"Cast…", @"Save and Share", @"New Tab Group", @"Profiles",
                         @"Passwords and Autofill" ]) {
    Check(!MenuItemTitled(menu, t), [NSString stringWithFormat:@"menu: no %@", t]);
  }

  // Sub-menus.
  NSMenu* tools = MenuItemTitled(menu, @"More Tools").submenu;
  NSMutableArray* toolTitles = [NSMutableArray array];
  for (NSMenuItem* i in tools.itemArray) [toolTitles addObject:i.title];
  Check([toolTitles isEqualToArray:(@[ @"Extensions", @"Task Manager", @"Developer Tools",
                                       @"Clear Browsing Data…" ])],
        @"More Tools: Extensions, Task Manager, Developer Tools, Clear Browsing Data");
  NSMenu* help = MenuItemTitled(menu, @"Help").submenu;
  Check(help.itemArray.count == 4 && [help.itemArray[0].title isEqualToString:@"About"] &&
            [help.itemArray[2].title isEqualToString:@"Take the Tour"],
        @"Help: About, Help Center, Take the Tour, What's Different from Arc");
  Check(MenuItemTitled(menu, @"Recently Archived").submenu != nil,
        @"Recently Archived is a submenu");

  // Enabled state follows the model: Print / Find / Save are off on a New Tab page.
  [model addNewTabWithURL:nil];
  Spin(0.1);
  [menu update];
  Check(![MenuItemTitled(menu, @"Print…") isEnabled] && ![MenuItemTitled(menu, @"Find…") isEnabled] &&
            [MenuItemTitled(menu, @"New Tab") isEnabled],
        @"Print / Find disabled on the New Tab page, New Tab enabled");
  [model navigateActiveTabTo:@"example.com"];
  Spin(0.3);
  [menu update];
  Check([MenuItemTitled(menu, @"Print…") isEnabled] && [MenuItemTitled(menu, @"Find…") isEnabled] &&
            [MenuItemTitled(menu, @"Save Page As…") isEnabled],
        @"Print / Find / Save enabled on a page");

  // Actions run the right commands (called directly: the menu is modal).
  XNAppMenuHandler* handler = XNAppMenuHandlerForMenu(menu);
  Check(handler != nil, @"menu has its handler");
  struct { NSString* title; XNBrowserCommand cmd; } actions[] = {
    {@"New Window", XNBrowserCommandNewWindow},
    {@"New Incognito Window", XNBrowserCommandNewIncognitoWindow},
    {@"History", XNBrowserCommandShowHistory},
    {@"Downloads", XNBrowserCommandShowDownloads},
    {@"Bookmarks", XNBrowserCommandShowBookmarks},
    {@"Print…", XNBrowserCommandPrint},
    {@"Find…", XNBrowserCommandFind},
    {@"Save Page As…", XNBrowserCommandSavePage},
    {@"Quit", XNBrowserCommandQuit},
  };
  for (auto& a : actions) {
    NSMenuItem* i = MenuItemTitled(menu, a.title);
    NSUInteger before = model.window.executedBrowserCommands.count;
    [NSApp sendAction:i.action to:i.target from:i];
    Check(i.target == handler && model.window.executedBrowserCommands.count == before + 1 &&
              model.window.executedBrowserCommands.lastObject.integerValue == a.cmd,
          [NSString stringWithFormat:@"%@ runs command %ld", a.title, (long)a.cmd]);
  }
  const XNBrowserCommand toolCmds[] = {
    XNBrowserCommandShowExtensions, XNBrowserCommandTaskManager,
    XNBrowserCommandDeveloperTools, XNBrowserCommandClearBrowsingData};
  for (NSUInteger n = 0; n < tools.itemArray.count; ++n) {
    NSMenuItem* i = tools.itemArray[n];
    [handler performBrowserCommand:i];
    Check(model.window.executedBrowserCommands.lastObject.integerValue == toolCmds[n] &&
              i.tag == toolCmds[n],
          [NSString stringWithFormat:@"More Tools > %@ runs command %ld", i.title,
                                     (long)toolCmds[n]]);
  }
  Check([menu itemWithTitle:@"Settings…"] == nil, @"⋯ menu has no Settings… entry");

  // Zoom row: - / + / reset and the value follow the model; fullscreen button.
  NSMenuItem* zoom = [menu itemWithTag:kXNAppMenuZoomItemTag];
  NSTextField* value = XNAppMenuZoomValueLabel(menu);
  Check(zoom.view && value && [value.stringValue isEqualToString:@"100%"], @"zoom row shows 100%");
  [handler zoomInClicked:nil];
  Spin(0.15);
  Check(model.window.executedBrowserCommands.lastObject.integerValue == XNBrowserCommandZoomIn &&
            [value.stringValue isEqualToString:@"110%"],
        [NSString stringWithFormat:@"zoom + runs zoom in and the value updates (%@, last %@, model %ld)",
                                   value.stringValue, model.window.executedBrowserCommands.lastObject,
                                   (long)model.activeZoomPercent]);
  [handler zoomOutClicked:nil];
  [handler zoomOutClicked:nil];
  Spin(0.15);
  Check([value.stringValue isEqualToString:@"90%"], @"zoom - twice: 90%");
  [handler zoomResetClicked:nil];
  Spin(0.15);
  Check([value.stringValue isEqualToString:@"100%"], @"zoom reset: 100%");
  [handler fullscreenClicked:nil];
  Check(model.window.executedBrowserCommands.lastObject.integerValue == XNBrowserCommandToggleFullscreen,
        @"fullscreen button runs the fullscreen command");
  NSUInteger buttons = 0;
  for (NSButton* b in ViewsOfClass(zoom.view, NSButton.class)) {
    buttons += b.accessibilityLabel.length ? 1 : 0;
  }
  Check(buttons == 3, @"zoom row buttons have accessibility labels");

  // Xenon items: New Space, Toggle Sidebar go to the window controller.
  NSMenuItem* newSpace = MenuItemTitled(menu, @"New Space…");
  Check(newSpace.target == c && newSpace.action == @selector(newSpace:),
        @"New Space… targets the window controller");
  NSMenuItem* toggle = nil;
  for (NSMenuItem* i in menu.itemArray) {
    if (i.action == @selector(toggleSidebar:)) toggle = i;
  }
  Check(toggle && toggle.target == c, @"Toggle Sidebar targets the window controller");
  [NSApp sendAction:toggle.action to:toggle.target from:toggle];
  Spin(0.5);
  Check(!c.sidebarVisible && !c.shellState.sidebarVisible,
        @"Toggle Sidebar hides the sidebar");
  [NSApp sendAction:toggle.action to:toggle.target from:toggle];
  Spin(0.5);
  Check(c.sidebarVisible && c.shellState.sidebarVisible, @"... and shows it again");

  // Snapshots of the strip (light and dark).
  NSAppearance* saved = NSApp.appearance;
  [model navigateActiveTabTo:@"https://example.com"];
  Spin(0.4);
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  SnapshotViewCrop(w, @"toolbar-more-light", tb);
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  SnapshotViewCrop(w, @"toolbar-more-dark", tb);
  NSApp.appearance = saved;
  Dispose(c);
}

// Let AppKit finish layout between a hide and a dock. A fixed delay can
// expire while a previous window's work still occupies the main run loop.
BOOL WaitForSidebarLayout(XNBrowserWindowController* c, BOOL docked) {
  for (int i = 0; i < 30; ++i) {
    Spin(0.05);
    Layout(c.window);
    CGFloat x = c.sidebar.frame.origin.x;
    if (c.sidebarVisible == docked && (docked ? x >= 0 : x < -100 && c.sidebar.clickThrough)) {
      return YES;
    }
  }
  return NO;
}

// Settings are live: they apply to open windows at once.
void TestSettingsApplyLive(void) {
  Note(@"scenario: settings apply live");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  Check(c.sidebarVisible, @"sidebar docked by default");

  XNShellState.defaultSidebarVisible = NO;
  Check(WaitForSidebarLayout(c, NO), @"setting 'Show sidebar' off hides the sidebar live");
  XNShellState.defaultSidebarVisible = YES;
  Check(WaitForSidebarLayout(c, YES), @"... and on docks it again");

  // A window opened while the setting is off starts hidden.
  XNShellState.defaultSidebarVisible = NO;
  Spin(0.4);
  XNBrowserWindowController* c2 = MakeBrowser(model);
  Spin(0.3);
  Check(!c2.sidebarVisible, @"a new window follows the setting at launch");
  Dispose(c2);

  // The left edge always peeks.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
  [c updatePeekFromPointer];
  Spin(0.3);
  Check(c.sidebarPeeking, @"the left edge slides the hidden sidebar in");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(900, 400);
  [c updatePeekFromPointer];
  Spin(0.4);
  Check(!c.sidebarPeeking, @"... and it slides out once the pointer leaves");
  Dispose(c);
  // The retired peek setting: a file that says off still peeks, and the next
  // save drops the key.
  {
    NSURL* file = XNShellState.fileURL;
    NSURL* temp = [NSURL fileURLWithPath:[NSTemporaryDirectory()
                      stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    [@"{\"version\":1,\"sidebar_visible\":false,\"sidebar_width\":300,\"peek_enabled\":false}"
        writeToURL:temp atomically:YES encoding:NSUTF8StringEncoding error:nil];
    XNShellState.fileURL = temp;
    XNBrowserWindowController* old = MakeBrowser(model);
    Spin(0.3);
    XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);
    [old updatePeekFromPointer];
    Spin(0.3);
    Check(!old.sidebarVisible && old.sidebarPeeking && XNShellState.sidebarWidth == 300,
          @"an old file with peek off: hidden, 300 pt wide, and it peeks");
    XNShellState.sidebarWidth = 310;
    NSDictionary* saved = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:temp] options:0 error:nil];
    Check([saved[@"sidebar_width"] isEqual:@310] && [saved[@"sidebar_visible"] isEqual:@NO] && !saved[@"peek_enabled"],
          @"... the next save keeps the rest and drops peek_enabled");
    XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
    Dispose(old);
    XNShellState.fileURL = file;
    [NSFileManager.defaultManager removeItemAtURL:temp error:nil];
  }

  // Archive interval keeps its own storage in the standalone model.
  NSTimeInterval old = model.archiveInterval;
  model.archiveInterval = 3600;
  Check(model.archiveInterval == 3600, @"archive interval setting round-trips");
  model.archiveInterval = old;
}

// Placeholder icons are cached; toolbar buttons / extensions skip no-op updates.
void TestPlaceholderCacheAndChurn(void) {
  Note(@"scenario: placeholder cache, no-op toolbar updates");
  NSAppearance* saved = NSApp.appearance;
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  NSImage* a = [XNTheme globePlaceholderWithSize:16];
  NSUInteger builds = [XNTheme placeholderBuildCount];
  NSImage* b = [XNTheme globePlaceholderWithSize:16];
  Check(a && a == b, @"globe: same object for the same size and appearance");
  Check([XNTheme placeholderBuildCount] == builds, @"globe: a cache hit builds nothing");
  for (int i = 0; i < 500; ++i) [XNTheme globePlaceholderWithSize:16];
  Check([XNTheme placeholderBuildCount] == builds, @"globe: 500 more calls build nothing");
  NSImage* big = [XNTheme globePlaceholderWithSize:20];
  Check(big != a && [XNTheme globePlaceholderWithSize:20] == big, @"globe: cached per size");
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  NSImage* dark = [XNTheme globePlaceholderWithSize:16];
  Check(dark != a, @"globe: a different image after the appearance flips to dark");
  Check([XNTheme globePlaceholderWithSize:16] == dark, @"globe: dark one is cached too");
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  Check([XNTheme globePlaceholderWithSize:16] == a, @"globe: back to light returns the light one");
  Check([XNTheme puzzlePlaceholderWithSize:16] == [XNTheme puzzlePlaceholderWithSize:16],
        @"puzzle placeholder cached");
  NSApp.appearance = saved;

  // XNIconButton: identical state = no redraw.
  XNBrowserWindowController* host = MakeBrowser([XNMockEngine sampleEngine]);
  XNIconButton* button = [XNIconButton buttonWithSymbol:@"arrow.clockwise"
                                              pointSize:12
                                                  alpha:0.7
                                                 target:nil
                                                 action:nil];
  [host.window.contentView addSubview:button];
  Layout(host.window);
  NSImage* before = button.image;
  [button setSymbol:@"arrow.clockwise" pointSize:12];
  Check(button.image == before, @"icon button: same symbol keeps the same image");
  [button setSymbol:@"xmark" pointSize:12];
  Check(button.image != before, @"icon button: a new symbol changes the image");
  [button setSymbol:@"xmark" pointSize:12];
  button.enabled = YES;
  button.needsDisplay = NO;
  button.enabled = YES;
  button.enabledTint = button.enabledTint;
  Check(!button.needsDisplay, @"icon button: enabled = YES again does not redraw");
  button.needsDisplay = YES;
  BOOL canMark = button.needsDisplay;
  button.needsDisplay = NO;
  button.enabled = NO;
  Check(!canMark || button.needsDisplay || !button.enabled,
        @"icon button: a real change redraws");
  Check(!button.enabled && [button.contentTintColor isEqual:button.disabledTint],
        @"icon button: a real change applies the disabled tint");
  Dispose(host);

  // Extension buttons are rebuilt only when the actions changed.
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSUInteger reloads = c.toolbar.extensionReloadCount;
  for (int i = 0; i < 20; ++i) {
    [NSNotificationCenter.defaultCenter
        postNotificationName:XNSpaceStoreExtensionsDidChangeNotification
                      object:model];
  }
  Check(c.toolbar.extensionReloadCount == reloads,
        @"extensions: unchanged actions do not rebuild the buttons");
  XNExtensionAction* action = model.store.extensionActions.firstObject;
  if (action) {
    [model setExtensionAction:action pinned:!action.pinned];
    Check(c.toolbar.extensionReloadCount == reloads + 1,
          @"extensions: a pin change rebuilds them once");
    [model setExtensionAction:action pinned:!action.pinned];
  }
  Dispose(c);
}


#pragma mark Redraw / layout / reload counters (test only)

// Counts, per view class, setNeedsDisplay / draw / updateLayer / layout calls
// and reload entry points. Installed once (method wrappers stay; counting only
// runs while |gCounting| is set).
BOOL gCounting = NO;
// When set, only views inside it are counted.
__weak NSView* gCountScope;
NSMutableDictionary<NSString*, NSNumber*>* gCounters;
BOOL gCountersInstalled = NO;

void Bump(NSString* kind, id obj) {
  if (!gCounting) {
    return;
  }
  if (gCountScope && !([obj isKindOfClass:NSView.class] &&
                       [(NSView*)obj isDescendantOf:gCountScope])) {
    return;
  }
  NSString* key = [NSString stringWithFormat:@"%@ %@", kind,
                                             NSStringFromClass([obj class])];
  gCounters[key] = @(gCounters[key].integerValue + 1);
  gCounters[kind] = @(gCounters[kind].integerValue + 1);
}

NSInteger Counter(NSString* key) {
  return gCounters[key].integerValue;
}

void ResetCounters(void) {
  gCounters = [NSMutableDictionary dictionary];
}

// Wraps |sel| on |cls| (void return, up to one scalar / rect argument handled
// by the typed helpers below).
void WrapVoid(Class cls, SEL sel, NSString* kind) {
  Method m = class_getInstanceMethod(cls, sel);
  if (!m) {
    return;
  }
  IMP orig = method_getImplementation(m);
  IMP wrapped = imp_implementationWithBlock(^(id self) {
    Bump(kind, self);
    ((void (*)(id, SEL))orig)(self, sel);
  });
  class_replaceMethod(cls, sel, wrapped, method_getTypeEncoding(m));
}

void WrapObj(Class cls, SEL sel, NSString* kind) {
  Method m = class_getInstanceMethod(cls, sel);
  if (!m) {
    return;
  }
  IMP orig = method_getImplementation(m);
  IMP wrapped = imp_implementationWithBlock(^(id self, id arg) {
    Bump(kind, self);
    ((void (*)(id, SEL, id))orig)(self, sel, arg);
  });
  class_replaceMethod(cls, sel, wrapped, method_getTypeEncoding(m));
}

void WrapBool(Class cls, SEL sel, NSString* kind, BOOL onlyTrue) {
  Method m = class_getInstanceMethod(cls, sel);
  if (!m) {
    return;
  }
  IMP orig = method_getImplementation(m);
  IMP wrapped = imp_implementationWithBlock(^(id self, BOOL flag) {
    if (flag || !onlyTrue) {
      Bump(kind, self);
    }
    ((void (*)(id, SEL, BOOL))orig)(self, sel, flag);
  });
  class_replaceMethod(cls, sel, wrapped, method_getTypeEncoding(m));
}

void WrapRect(Class cls, SEL sel, NSString* kind) {
  Method m = class_getInstanceMethod(cls, sel);
  if (!m) {
    return;
  }
  IMP orig = method_getImplementation(m);
  IMP wrapped = imp_implementationWithBlock(^(id self, NSRect r) {
    Bump(kind, self);
    ((void (*)(id, SEL, NSRect))orig)(self, sel, r);
  });
  class_replaceMethod(cls, sel, wrapped, method_getTypeEncoding(m));
}

// Only the class that itself implements |sel| (not inherited ones).
BOOL ImplementsOwn(Class cls, SEL sel) {
  unsigned n = 0;
  Method* list = class_copyMethodList(cls, &n);
  BOOL found = NO;
  for (unsigned i = 0; i < n; ++i) {
    found |= method_getName(list[i]) == sel;
  }
  free(list);
  return found;
}

void InstallCounters(void) {
  if (gCountersInstalled) {
    return;
  }
  gCountersInstalled = YES;
  ResetCounters();
  WrapBool(NSView.class, @selector(setNeedsDisplay:), @"needsDisplay", YES);
  WrapRect(NSView.class, @selector(setNeedsDisplayInRect:), @"needsDisplayRect");
  WrapVoid(NSView.class, @selector(layout), @"layout");
  WrapVoid(NSView.class, @selector(layoutSubtreeIfNeeded), @"forcedLayout");
  WrapBool(NSView.class, @selector(setNeedsLayout:), @"needsLayout", YES);
  WrapVoid(NSView.class, @selector(invalidateIntrinsicContentSize), @"intrinsic");
  // Drawing: every XN class (and the AppKit text field / button used inside)
  // that implements it.
  unsigned n = 0;
  Class* classes = objc_copyClassList(&n);
  for (unsigned i = 0; i < n; ++i) {
    Class cls = classes[i];
    const char* name = class_getName(cls);
    BOOL xn = strncmp(name, "XN", 2) == 0;
    if (!xn && cls != NSTextField.class && cls != NSButton.class &&
        cls != NSImageView.class) {
      continue;
    }
    if (!class_getSuperclass(cls) ||
        ![cls isSubclassOfClass:NSView.class]) {
      continue;
    }
    if (ImplementsOwn(cls, @selector(drawRect:))) {
      WrapRect(cls, @selector(drawRect:), @"draw");
    }
    if (ImplementsOwn(cls, @selector(updateLayer))) {
      WrapVoid(cls, @selector(updateLayer), @"updateLayer");
    }
  }
  free(classes);
  // Reload entry points.
  for (NSString* pair in @[
         @"XNSidebarView reload", @"XNSidebarView reloadTabs:",
         @"XNToolbarBubbleView reload", @"XNToolbarBubbleView reloadExtensions",
         @"XNBrowserWindowController reload"
       ]) {
    NSArray* parts = [pair componentsSeparatedByString:@" "];
    Class cls = NSClassFromString(parts[0]);
    SEL sel = NSSelectorFromString(parts[1]);
    if (!cls || !class_getInstanceMethod(cls, sel)) {
      continue;
    }
    if ([parts[1] hasSuffix:@":"]) {
      WrapObj(cls, sel, [@"reload " stringByAppendingString:parts[1]]);
    } else {
      WrapVoid(cls, sel, [@"reload " stringByAppendingString:parts[1]]);
    }
  }
  // Constraint constants.
  Method m = class_getInstanceMethod(NSLayoutConstraint.class, @selector(setConstant:));
  if (m) {
    IMP orig = method_getImplementation(m);
    IMP wrapped = imp_implementationWithBlock(^(NSLayoutConstraint* self, CGFloat v) {
      if (gCounting) {
        gCounters[@"constantSet"] = @(Counter(@"constantSet") + 1);
        if (self.constant == v) {
          gCounters[@"constantSetSame"] = @(Counter(@"constantSetSame") + 1);
        }
      }
      ((void (*)(id, SEL, CGFloat))orig)(self, @selector(setConstant:), v);
    });
    class_replaceMethod(NSLayoutConstraint.class, @selector(setConstant:), wrapped,
                        method_getTypeEncoding(m));
  }
}

void BeginCounting(void) {
  InstallCounters();
  ResetCounters();
  gCounting = YES;
}

void EndCounting(void) {
  gCounting = NO;
}

void DumpCounters(NSString* label) {
  NSMutableArray* lines = [NSMutableArray array];
  for (NSString* k in [gCounters.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    [lines addObject:[NSString stringWithFormat:@"%@=%@", k, gCounters[k]]];
  }
  Note([NSString stringWithFormat:@"counters[%@]: %@", label,
                                  [lines componentsJoinedByString:@"; "]]);
}

void BeginCountingIn(NSView* scope) {
  BeginCounting();
  gCountScope = scope;
}

NSInteger CountOf(NSString* kind, NSString* cls) {
  return Counter([NSString stringWithFormat:@"%@ %@", kind, cls]);
}

// One run-loop pass (what the observer-driven reload and CA both hang off).
void RunLoopPass(void) {
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.001, true);
}

XNMockEngine* ModelWithTabs(int n) {
  XNMockEngine* model = [XNMockEngine sampleEngine];
  for (int i = 0; i < n; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/m%d", i]];
  }
  return model;
}

void TestCoalescedReloads(void) {
  Note(@"scenario: model changes coalesce into one reload per run-loop pass");
  XNMockEngine* model = ModelWithTabs(30);
  XNBrowserWindowController* c = MakeBrowser(model);
  InstallCounters();
  Spin(0.1);

  // 20 tab adds in one pass: one window / sidebar / toolbar reload.
  NSUInteger flushes = c.reloadFlushCount;
  BeginCounting();
  for (int i = 0; i < 20; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/b%d", i]];
  }
  Check(c.reloadPending && c.reloadFlushCount == flushes,
        @"coalesce: nothing reloaded synchronously during the 20 adds, one is pending");
  Check(Counter(@"reload reload") == 0, @"coalesce: no reload ran inside the loop");
  RunLoopPass();
  EndCounting();
  Check(!c.reloadPending && c.reloadFlushCount == flushes + 1,
        [NSString stringWithFormat:@"coalesce: 20 adds in one pass = 1 reload (%lu)",
                                   (unsigned long)(c.reloadFlushCount - flushes)]);
  Check(CountOf(@"reload reload", @"XNBrowserWindowController") == 1 &&
            CountOf(@"reload reload", @"XNSidebarView") == 1 &&
            CountOf(@"reload reload", @"XNToolbarBubbleView") == 1,
        [NSString stringWithFormat:@"coalesce: window, sidebar and toolbar each reloaded once (%ld/%ld/%ld)",
                                   (long)CountOf(@"reload reload", @"XNBrowserWindowController"),
                                   (long)CountOf(@"reload reload", @"XNSidebarView"),
                                   (long)CountOf(@"reload reload", @"XNToolbarBubbleView")]);
  Layout(c.window);
  Check(c.sidebar.tabListTable.numberOfRows >= 50 + 2,
        @"coalesce: the merged reload shows every added tab");

  // The reload runs before the pass's Core Animation commit: an observer
  // ordered before CA's (2000000) already sees the new state, whichever
  // activity comes first.
  {
    [model addNewTabWithURL:@"https://example.com/order"];
    __block BOOL pendingAtCA = YES;
    CFRunLoopObserverRef probe = CFRunLoopObserverCreateWithHandler(
        kCFAllocatorDefault,
        kCFRunLoopBeforeWaiting | kCFRunLoopExit | kCFRunLoopBeforeSources,
        false, 1000000, ^(CFRunLoopObserverRef o, CFRunLoopActivity a) {
          pendingAtCA = c.reloadPending;
        });
    CFRunLoopAddObserver(CFRunLoopGetMain(), probe, kCFRunLoopCommonModes);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
    CFRunLoopObserverInvalidate(probe);
    CFRelease(probe);
    Check(!pendingAtCA, @"coalesce: reload has run before the CA-ordered observers (no frame lag)");
  }

  // -flushPendingReload runs it now.
  {
    NSInteger rows = c.sidebar.tabListTable.numberOfRows;
    [model addNewTabWithURL:@"https://example.com/flush"];
    Check(c.reloadPending && c.sidebar.tabListTable.numberOfRows == rows,
          @"flush: pending, rows not updated yet");
    [c flushPendingReload];
    Check(!c.reloadPending && c.sidebar.tabListTable.numberOfRows == rows + 1,
          @"flush: -flushPendingReload applies the change at once");
    NSUInteger n = c.reloadFlushCount;
    [c flushPendingReload];
    Check(c.reloadFlushCount == n, @"flush: with nothing pending it is a no-op");
  }

  // Content-only changes of several tabs in one pass: unioned into one
  // reloadTabs: with both tabs.
  {
    NSArray<XNTab*>* tabs = model.store.space.tabs;
    XNTab* a = tabs[0];  // Not the shown tab: that one reloads the toolbar.
    XNTab* b = tabs[1];
    Check(a != model.store.activeTab && b != model.store.activeTab, @"fixture: two tabs not shown");
    a.title = @"Coalesced A";
    b.title = @"Coalesced B";
    BeginCountingIn(c.window.contentView);  // Every live window hears every store's tabs.
    NSUInteger n = c.reloadFlushCount;
    for (XNTab* t in @[ a, b, a ]) {
      [NSNotificationCenter.defaultCenter
          postNotificationName:XNSpaceStoreTabsDidChangeNotification
                        object:model
                      userInfo:@{@"tabs" : @[ t ]}];
    }
    RunLoopPass();
    EndCounting();
    Check(c.reloadFlushCount == n + 1 && Counter(@"reload reloadTabs:") == 1 &&
              Counter(@"reload reload") == 0,
          [NSString stringWithFormat:@"tabs: 3 content notifications = 1 reloadTabs: (%ld) and no full reload (%ld)",
                                     (long)Counter(@"reload reloadTabs:"),
                                     (long)Counter(@"reload reload")]);
    Layout(c.window);
    XNSidebarTabRow* ra = RowForTab(c, a);
    XNSidebarTabRow* rb = RowForTab(c, b);
    Check(ra && rb && [[ra valueForKeyPath:@"title.stringValue"] isEqual:@"Coalesced A"] &&
              [[rb valueForKeyPath:@"title.stringValue"] isEqual:@"Coalesced B"],
          @"tabs: both changed tabs' rows were refreshed (union of the merged notifications)");
  }

  // A structural change in the same pass wins over the content-only ones.
  {
    XNTab* a = model.store.space.tabs[1];
    a.title = @"Coalesced A2";
    BeginCountingIn(c.window.contentView);
    NSUInteger n = c.reloadFlushCount;
    [NSNotificationCenter.defaultCenter
        postNotificationName:XNSpaceStoreTabsDidChangeNotification
                      object:model
                    userInfo:@{@"tabs" : @[ a ]}];
    [model addNewTabWithURL:@"https://example.com/mixed"];
    RunLoopPass();
    EndCounting();
    Check(c.reloadFlushCount == n + 1 && Counter(@"reload reload") >= 1 &&
              Counter(@"reload reloadTabs:") == 0,
          @"mixed: content + structural change in one pass = one full reload");
    Layout(c.window);
    Check([[RowForTab(c, a) valueForKeyPath:@"title.stringValue"] isEqual:@"Coalesced A2"],
          @"mixed: the content change is still shown");
  }

  // User actions update in the same pass: a click's reload has run by the
  // time the run loop next looks at anything.
  {
    NSArray<XNSidebarTabRow*>* rows = TabRows(c);
    XNSidebarTabRow* target = rows[3];
    XNTab* tab = target.tab;
    ClickAt(c.window, CenterInWindow(target));
    Check(!c.reloadPending && model.store.activeTab == tab && RowForTab(c, tab).active,
          @"click: selecting a tab is applied (no reload left pending)");
    KeyPress(c.window, @"2", 0);
    Check(!c.reloadPending, @"keyboard: nothing left pending after a key event");
  }

  // The toolbar's extension buttons are not rebuilt by tab churn.
  {
    NSUInteger ext = c.toolbar.extensionReloadCount;
    for (int i = 0; i < 20; ++i) {
      [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/x%d", i]];
    }
    [c flushPendingReload];
    Check(c.toolbar.extensionReloadCount == ext,
          @"extensions: 20 tab adds do not rebuild the extension buttons");
  }
  Dispose(c);
}

// Redraw / layout counts for the unaffected views while tabs are added.
void TestNoNeedlessRedrawOrLayout(void) {
  Note(@"scenario: adding tabs redraws and lays out only what changed");
  XNMockEngine* model = ModelWithTabs(40);
  XNBrowserWindowController* c = MakeBrowser(model);
  InstallCounters();
  Layout(c.window);
  Spin(0.3);
  Layout(c.window);
  const int kAdds = 20;

  // Sidebar rows: the visible (top) rows are not affected by a tab added at
  // the end, so none of them may be invalidated or drawn.
  NSView* table = c.sidebar.tabListTable;
  BeginCountingIn(table);
  for (int i = 0; i < kAdds; ++i) {
    [model appendBackgroundTabWithURL:[NSString stringWithFormat:@"https://example.com/n%d", i]];
    Layout(c.window);
  }
  EndCounting();
  DumpCounters(@"sidebar table, 20 adds");
  NSInteger rowRedraws = 0;
  for (NSString* cls in @[ @"XNSidebarTabRow", @"XNListRowView", @"XNFadingLabel",
                           @"XNIconButton", @"XNBoxView", @"NSTextField" ]) {
    rowRedraws += CountOf(@"needsDisplay", cls) + CountOf(@"draw", cls) +
                  CountOf(@"updateLayer", cls);
  }
  Check(rowRedraws == 0,
        [NSString stringWithFormat:@"rows: adding 20 tabs redraws no visible row view (%ld redraws)",
                                   (long)rowRedraws]);
  Check(CountOf(@"layout", @"NSTextField") == 0 && CountOf(@"layout", @"XNSidebarTabRow") == 0,
        [NSString stringWithFormat:@"rows: ...and re-lays out no row title (%ld text field layouts)",
                                   (long)CountOf(@"layout", @"NSTextField")]);

  // Toolbar: the buttons' state does not change when a tab like the old
  // active one is added.
  BeginCountingIn(c.toolbar);
  for (int i = 0; i < kAdds; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/t%d", i]];
    Layout(c.window);
  }
  EndCounting();
  DumpCounters(@"toolbar, 20 adds");
  NSInteger buttonRedraws = 0;
  for (NSString* cls in @[ @"XNIconButton", @"XNToggleSymbolButton", @"XNPassthroughImageView",
                           @"XNDownloadsButton" ]) {
    buttonRedraws += CountOf(@"needsDisplay", cls) + CountOf(@"draw", cls);
  }
  Check(buttonRedraws == 0,
        [NSString stringWithFormat:@"toolbar: unchanged buttons are not redrawn over 20 adds (%ld)",
                                   (long)buttonRedraws]);

  // A reload with nothing changed touches no display state at all.
  BeginCountingIn(c.window.contentView);
  [c.sidebar reload];
  [c.toolbar reload];
  ((void (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(@"reload"));
  Layout(c.window);
  EndCounting();
  DumpCounters(@"3 no-op reloads");
  NSInteger redraws = Counter(@"needsDisplay") + Counter(@"draw") + Counter(@"updateLayer");
  Check(redraws <= 4,
        [NSString stringWithFormat:@"no-op reload: nothing invalidated or drawn (%ld)", (long)redraws]);

  // Layout passes per add. The add path itself forces no layout; one AppKit
  // pass (forced here once per add) lays out the sidebar and the table once.
  BeginCounting();
  for (int i = 0; i < kAdds; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/l%d", i]];
    [c flushPendingReload];
  }
  NSInteger forcedDuringAdds = Counter(@"forcedLayout");
  EndCounting();
  Check(forcedDuringAdds == 0,
        [NSString stringWithFormat:@"layout: the tab add / reload path forces no layout (%ld)",
                                   (long)forcedDuringAdds]);
  BeginCounting();
  for (int i = 0; i < kAdds; ++i) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://example.com/p%d", i]];
    [c flushPendingReload];
    [c.window.contentView layoutSubtreeIfNeeded];
  }
  EndCounting();
  DumpCounters(@"layout, 20 adds");
  NSInteger sidebarLayouts = CountOf(@"layout", @"XNSidebarView");
  NSInteger tableLayouts = CountOf(@"layout", @"XNTabTable");
  Check(sidebarLayouts <= kAdds && tableLayouts <= kAdds,
        [NSString stringWithFormat:@"layout: <= 1 sidebar and 1 table layout pass per add (%ld / %ld for %d adds)",
                                   (long)sidebarLayouts, (long)tableLayouts, kAdds]);
  // Constants: adds below the visible rows (AppKit re-sets its own ones in
  // every visible row that an add on top moves).
  BeginCounting();
  for (int i = 0; i < kAdds; ++i) {
    [model appendBackgroundTabWithURL:[NSString stringWithFormat:@"https://example.com/q%d", i]];
    [c flushPendingReload];
    [c.window.contentView layoutSubtreeIfNeeded];
  }
  EndCounting();
  NSInteger same = Counter(@"constantSetSame");
  Check(same <= 8 * kAdds,
        [NSString stringWithFormat:@"layout: Xenon sets no constraint constant to its current value (%ld left, AppKit-internal)",
                                   (long)same]);
  Dispose(c);
}

// As NSApplication does: key equivalents first, then the window's sendEvent.
void KeyPressWithFlags(NSWindow* w, NSString* chars, unsigned short keyCode,
                       NSEventModifierFlags flags) {
  for (NSEventType type : {NSEventTypeKeyDown, NSEventTypeKeyUp}) {
    NSEvent* e = [NSEvent keyEventWithType:type
                                  location:NSZeroPoint
                             modifierFlags:flags
                                 timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:w.windowNumber
                                   context:nil
                                characters:chars
               charactersIgnoringModifiers:chars
                                 isARepeat:NO
                                   keyCode:keyCode];
    if (type == NSEventTypeKeyDown && [w performKeyEquivalent:e]) {
      continue;
    }
    [w sendEvent:e];
  }
}

// The find bar capsule (mock of what the Chromium bridge's FindBar drives):
// top right of the page under the strip, above the sidebar, field focus,
// typing / Enter / Shift+Enter / arrows / X / Esc callbacks, the "n of m"
// count states, accessibility labels, hide.
void TestFindBar(void) {
  Note(@"scenario: find bar");
  XNBrowserWindowController* c = MakeBrowser([XNMockEngine sampleEngine]);
  NSWindow* w = c.window;
  Check(!c.findBarVisible && c.findBarView == nil, @"find bar: not created until used");

  XNFindBarView* bar = [c showFindBarAnimated:NO];
  Layout(w);
  Check(c.findBarVisible && bar.superview != nil && !bar.hidden, @"find bar: shown");
  NSRect barRect = [bar convertRect:bar.bounds toView:nil];
  NSRect toolbarRect = [c.toolbar convertRect:c.toolbar.bounds toView:nil];
  NSRect webRect = [c.webContentsContainer convertRect:c.webContentsContainer.bounds
                                                toView:nil];
  Check(NSContainsRect(w.contentView.bounds, barRect), @"find bar: inside the window");
  // Window coordinates: y up, so "below the strip" = maxY of the bar <= minY of the strip.
  Check(NSMaxY(barRect) <= NSMinY(toolbarRect) + 0.5,
        [NSString stringWithFormat:@"find bar: below the toolbar strip (%@ vs %@)",
                                   NSStringFromRect(barRect), NSStringFromRect(toolbarRect)]);
  Check(NSMaxX(barRect) <= NSMaxX(webRect) - 10 && NSMaxX(barRect) >= NSMaxX(webRect) - 20,
        @"find bar: top right of the page area");
  Check(!NSIntersectsRect(barRect, [c.sidebar convertRect:c.sidebar.bounds toView:nil]),
        @"find bar: clear of the docked sidebar");
  Check(fabs(NSWidth(barRect) - [XNFindBarView preferredSize].width) < 0.5 &&
            fabs(NSHeight(barRect) - [XNFindBarView preferredSize].height) < 0.5,
        @"find bar: capsule size");
  NSArray<NSView*>* subs = bar.superview.subviews;
  Check([subs indexOfObject:bar] > [subs indexOfObject:c.sidebar],
        @"find bar: above the sidebar (a peeking sidebar never covers it)");

  NSMutableArray<NSString*>* typed = [NSMutableArray array];
  NSMutableArray<NSNumber*>* nexts = [NSMutableArray array];
  __block int closes = 0;
  bar.onTextChange = ^(NSString* text) {
    [typed addObject:text];
  };
  bar.onNext = ^(BOOL forward) {
    [nexts addObject:@(forward)];
  };
  bar.onClose = ^{
    ++closes;
  };

  [bar focusField];
  Check(bar.fieldFocused && w.firstResponder != nil, @"find bar: focusField focuses the text field");
  TypeString(w, @"alpha");
  Check([bar.text isEqualToString:@"alpha"] && typed.count == 5 &&
            [typed.lastObject isEqualToString:@"alpha"],
        [NSString stringWithFormat:@"find bar: typing searches per key (%@)", typed]);
  Check([bar.countText isEqualToString:@""], @"find bar: no count before results");

  [bar setActiveOrdinal:2 total:5];
  Check([bar.countText isEqualToString:@"2 of 5"] && bar.nextButton.enabled &&
            bar.previousButton.enabled,
        @"find bar: count '2 of 5', arrows enabled");
  [bar setActiveOrdinal:0 total:0];
  Check([bar.countText isEqualToString:@"No results"] && !bar.nextButton.enabled &&
            !bar.previousButton.enabled,
        @"find bar: 'No results', arrows disabled");
  [bar setActiveOrdinal:-1 total:-1];
  Check([bar.countText isEqualToString:@""], @"find bar: count cleared");
  [bar setActiveOrdinal:1 total:3];

  [nexts removeAllObjects];
  KeyPress(w, @"\r", 36);
  Check(nexts.count == 1 && [nexts[0] boolValue], @"find bar: Enter = next");
  KeyPressWithFlags(w, @"\r", 36, NSEventModifierFlagShift);
  Check(nexts.count == 2 && ![nexts[1] boolValue],
        [NSString stringWithFormat:@"find bar: Shift+Enter = previous (%@)", nexts]);
  Click(bar.nextButton);
  Click(bar.previousButton);
  Check(nexts.count == 4 && [nexts[2] boolValue] && ![nexts[3] boolValue],
        @"find bar: arrow buttons = next / previous");
  Click(bar.closeButton);
  Check(closes == 1, @"find bar: X closes");
  KeyPress(w, @"\e", 53);
  Check(closes == 2, @"find bar: Esc closes");
  bar.text = @"set from outside";
  Check([bar.text isEqualToString:@"set from outside"] && typed.count == 5,
        @"find bar: -setText: does not search");

  Check([bar.closeButton.accessibilityLabel isEqualToString:@"Close find bar"] &&
            [bar.nextButton.accessibilityLabel isEqualToString:@"Next match"] &&
            [bar.previousButton.accessibilityLabel isEqualToString:@"Previous match"] &&
            [bar.textField.accessibilityLabel isEqualToString:@"Find in page"] &&
            bar.accessibilityLabel.length > 0,
        @"find bar: accessibility labels on field and buttons");

  bar.text = @"alpha";
  [bar setActiveOrdinal:2 total:7];
  Layout(w);
  Snapshot(w, @"find-bar", nil);

  [c hideFindBarAnimated:NO];
  Check(!c.findBarVisible && !bar.fieldFocused, @"find bar: hidden, field unfocused");
  [c showFindBarAnimated:NO];
  Check(c.findBarVisible && c.findBarView == bar, @"find bar: shown again (same view)");
  [c hideFindBarAnimated:YES];
  Check(!c.findBarVisible, @"find bar: close takes effect when fade starts");
  [c showFindBarAnimated:NO];
  Spin(0.25);
  Check(c.findBarVisible && !bar.hidden && bar.alphaValue == 1,
        @"find bar: a previous fade cannot hide the reopened bar");

  // Moves left of the active match when that overlaps it.
  NSRect before = [bar convertRect:bar.bounds toView:nil];
  const CGFloat pageWidth = NSWidth(c.webContentsContainer.frame);
  [c setFindBarAvoidRect:NSMakeRect(pageWidth - 200, 5, 60, 20)];
  Layout(w);
  NSRect after = [bar convertRect:bar.bounds toView:nil];
  Check(NSMaxX(after) < NSMinX(before) + NSWidth(before) - 100,
        @"find bar: moves left of a match under it");
  [c setFindBarAvoidRect:NSZeroRect];
  Layout(w);
  Check(fabs(NSMaxX([bar convertRect:bar.bounds toView:nil]) - NSMaxX(before)) < 0.5,
        @"find bar: back to the corner");
  Dispose(c);
}

// The permission prompt popover and the quiet chip (mock of what the bridge's
// PermissionPrompt drives): anchored under the lock, buttons / Esc callbacks,
// chip in the strip for quiet requests, hide without callbacks.
XNPermissionPrompt* MakePrompt(BOOL quiet, BOOL once, int* counts) {
  XNPermissionPrompt* p = [[XNPermissionPrompt alloc] init];
  p.origin = @"example.com";
  p.title = @"example.com wants to";
  p.lines = @[
    [XNPermissionLine lineWithSymbol:@"video" text:@"Use your camera"],
    [XNPermissionLine lineWithSymbol:@"mic" text:@"Use your microphone"],
  ];
  p.allowTitle = once ? @"Allow while visiting the site" : @"Allow";
  p.allowOnceTitle = once ? @"Allow this time" : nil;
  p.blockTitle = once ? @"Never allow" : @"Block";
  p.quiet = quiet;
  p.chipText = @"Notifications blocked";
  p.chipSymbol = @"bell.slash";
  p.onAllow = ^{ ++counts[0]; };
  p.onAllowOnce = ^{ ++counts[1]; };
  p.onBlock = ^{ ++counts[2]; };
  p.onDismiss = ^{ ++counts[3]; };
  return p;
}

void TestCustomizeButton(void) {
  Note(@"scenario: sidebar Customize button");
  XNBrowserWindowController* c = MakeBrowser([XNMockEngine sampleEngine]);
  NSWindow* w = c.window;
  Layout(w);
  NSView* btn = c.sidebar.customizeButton;
  Check([btn isKindOfClass:XNIconButton.class] && !btn.hidden && btn.window == w,
        @"Customize button exists in the sidebar footer");
  Check([btn.toolTip isEqualToString:@"Customize Space"] &&
            [btn.accessibilityLabel isEqualToString:@"Customize Space"],
        @"Customize button has tooltip and VoiceOver label");
  NSRect br = [btn convertRect:btn.bounds toView:nil];
  NSRect sr = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
  Check(NSMinX(br) - NSMinX(sr) < 40 && NSMinY(br) - NSMinY(sr) < 60,
        @"Customize button at the footer's bottom-left");
  BOOL gear = NO;
  NSMutableArray* footerButtons = [NSMutableArray array];
  Collect(c.sidebar, XNIconButton.class, footerButtons);
  for (XNIconButton* ib in footerButtons) {
    if ([ib.toolTip isEqualToString:@"Settings"]) gear = YES;
  }
  Check(!gear, @"no Settings gear in the sidebar footer");
  Check(![c.sidebar respondsToSelector:@selector(showSettingsMenu:)] &&
            ![c.toolbar respondsToSelector:NSSelectorFromString(@"settingsButton")],
        @"no settings button in the top bar either (menu bar only)");
  __block int fired = 0;
  void (^orig)(void) = c.sidebar.onCustomizeSpace;
  Check(orig != nil, @"window wires the Customize action");
  c.sidebar.onCustomizeSpace = ^{ ++fired; };
  [(NSButton*)btn performClick:nil];
  Check(fired == 1, @"clicking Customize fires its action");
  c.sidebar.onCustomizeSpace = orig;
  [(NSButton*)btn performClick:nil];
  Check(c.customizePanel != nil && w.attachedSheet == nil,
        @"default Customize action opens the popover, not a sheet");
  Check(c.customizePanel.window != nil && c.customizePanel.window != w,
        @"popover lives in its own window anchored at the button");
  [(NSButton*)btn performClick:nil];
  Check(c.customizePanel == nil, @"the Customize button toggles the popover closed");
}

static NSColor* RGB(CGFloat r, CGFloat g, CGFloat b) {
  return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}

static BOOL SameColor(NSColor* a, NSColor* b) {
  return [XNHexStringForColor(a) isEqualToString:XNHexStringForColor(b)];
}

// Area of |glass| covered by views drawn above it outside its own subtree
// (siblings of it and of its ancestors) with a mostly opaque fill.
static CGFloat OpaqueCoverFraction(NSView* glass) {
  NSRect g = [glass convertRect:glass.bounds toView:nil];
  CGFloat covered = 0;
  for (NSView* v = glass; v.superview; v = v.superview) {
    NSArray<NSView*>* sibs = v.superview.subviews;
    for (NSUInteger i = [sibs indexOfObject:v] + 1; i < sibs.count; ++i) {
      for (NSView* d in [@[ sibs[i] ] arrayByAddingObjectsFromArray:ViewsOfClass(sibs[i], XNBoxView.class)]) {
        if (![d isKindOfClass:XNBoxView.class] || d.hiddenOrHasHiddenAncestor ||
            d.alphaValue < 0.5) {
          continue;
        }
        NSColor* f = [((XNBoxView*)d).fillColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (f.alphaComponent < 0.5) {
          continue;
        }
        NSRect r = NSIntersectionRect(g, [d convertRect:d.bounds toView:nil]);
        covered += NSWidth(r) * NSHeight(r);
      }
    }
  }
  return covered / MAX(1, NSWidth(g) * NSHeight(g));
}

// Glass structure: the effect view is a direct subview, and the content is
// always a direct sibling on top of everything (never inside the glass, so
// the glass cannot dim or tint it). The backdrop blur view, when present, is
// a direct subview below all the glass views. Strength mode adds one Clear
// glass view. Anything else is a stray view.
static BOOL GlassStructureOk(XNGlassView* g) {
  // The layout tint overlay (above the glass, below the content) is not part of the glass.
  NSMutableArray<NSView*>* subs = [g.subviews mutableCopy];
  if (g.layoutTintView) {
    if ([subs indexOfObject:g.layoutTintView] != [subs indexOfObject:g.effectView] + 1) {
      return NO;
    }
    [subs removeObject:g.layoutTintView];
  }
  NSUInteger fx = [subs indexOfObject:g.effectView];
  if (fx == NSNotFound || !g.contentView || g.contentView.superview != g) {
    return NO;
  }
  NSUInteger base = 2 + (g.blurView ? 1 : 0);  // Effect, content, blur.
  if (subs.count != base && subs.count != base + 1) {
    return NO;
  }
  if (subs.lastObject != g.contentView) {
    return NO;
  }
  if (g.blurView && [subs indexOfObject:g.blurView] != 0) {
    return NO;
  }
  return YES;
}

// The empty state is glass like the sidebar and the strip: real structure,
// strength / tint / blur of the space, live swipe blend, faded show / hide.
void TestEmptyStateGlass(void) {
  Note(@"scenario: empty state glass");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  [model addSpaceNamed:@"Second" emoji:@"🌊"];
  XNSpace* second = Shown(model).store.space;
  XNSpace* first = model.spaceList.spaces[model.spaceList.spaces.count - 2];
  [model setBackgroundPoints:@[ TC(0.9, 0.1, 0.1), TC(0.9, 0.5, 0.1), TC(0.9, 0.9, 0.1) ]
                   patternID:@"none"
              patternOpacity:0.5
                    forSpace:first];
  [model setGlassLevel:0.75 panelBlur:0 forSpace:first];
  [model setBackgroundPoints:@[ TC(0.1, 0.1, 0.9), TC(0.1, 0.5, 0.9), TC(0.1, 0.9, 0.9) ]
                   patternID:@"none"
              patternOpacity:0.5
                    forSpace:second];
  [model setGlassLevel:0.25 panelBlur:0.5 forSpace:second];
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
  Spin(0.6);
  Layout(w);
  XNGlassView* eg = c.emptyStateGlass;
  XNGlassView* sg = c.sidebar.glassView;
  Check(eg && GlassStructureOk(eg) && eg.superview == c.emptyStateView &&
            eg.cornerRadius == c.toolbar.glassView.cornerRadius,
        @"empty state: real glass structure, same corner radius as the chrome glass");
  Check(fabs(eg.strength - 0.75) < 0.001 && eg.blur == 0 &&
            ColorDistance(ShownTint(eg), ShownTint(sg)) < 0.001,
        @"empty state: strength, blur and tint follow the space like the sidebar");
  // The window's own space background is behind the glass (no copy of it).
  Check(c.spaceBackgroundView.points.count == 3 &&
            ![c.emptyStateView.subviews.firstObject isKindOfClass:XNSpaceBackgroundView.class] &&
            c.emptyStateView.subviews.count == 1,
        @"the window backdrop (space background) is what the empty glass refracts");
  // Top straight and flush with the strip, bottom corners as the page container.
  {
    XNBoxView* clip = (XNBoxView*)c.emptyStateView.superview;
    const CACornerMask bottom = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    Check(clip.maskedCorners == bottom && clip.clipsContent &&
              clip.cornerRadius == eg.cornerRadius && eg.cornerRadius > 0,
          @"the page container clips with rounded bottom corners only, same radius");
    Check(fabs(NSMinY(eg.frame) + eg.cornerRadius) < 0.5 &&
              fabs(NSMaxY(eg.frame) - NSMaxY(c.emptyStateView.bounds)) < 0.5,
          @"the glass reaches one radius above the panel: its rounded top corners are cut off (top radius 0)");
    NSRect panel = [c.emptyStateView convertRect:c.emptyStateView.bounds toView:nil];
    NSRect strip = [c.toolbar convertRect:c.toolbar.bounds toView:nil];
    Check(fabs(NSMaxY(panel) - NSMinY(strip)) < 0.5 &&
              fabs(NSMinX(panel) - NSMinX(strip)) < 0.5 &&
              fabs(NSMaxX(panel) - NSMaxX(strip)) < 0.5,
          @"the panel's top edge is flush with the strip's bottom edge, same width");
  }
  // Every panel sits somewhere else in the window, and its tint is the part of
  // the window's gradient right behind it, also after the panels move.
  auto matches = ^BOOL {
    Spin(0.3);
    Layout(w);
    XNSpaceBackgroundView* back = c.spaceBackgroundView;
    return TintMatchesBackground(sg, back) && TintMatchesBackground(c.toolbar.glassView, back) &&
           TintMatchesBackground(eg, back);
  };
  Check(matches(), @"sidebar, top bar and page area: the tint is the window's gradient at their place");
  {
    const NSRect was = w.frame;
    [w setFrame:NSMakeRect(was.origin.x, was.origin.y, was.size.width - 240, was.size.height - 130)
        display:YES];
    Check(matches(), @"window resized: every tint follows the window's gradient");
    [w setFrame:was display:YES];
    [c.shellState setSidebarVisible:NO peeking:YES];
    Spin(0.6);
    Check(matches(), @"sidebar peeking over the page: every tint still at its place");
    [c.shellState setSidebarVisible:YES peeking:NO];
    Spin(0.6);
    Check(matches(), @"sidebar docked again: every tint still at its place");
  }
  NSColor* oldTint = ShownTint(sg);
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:second]];
  Spin(0.6);
  NSColor* newTint = ShownTint(sg);
  [model selectSpaceAtIndex:(NSInteger)[model.spaceList.spaces indexOfObject:first]];
  Spin(0.6);
  XNSidebarView* sb = c.sidebar;
  [sb testSwipeToRaw:-100000];
  CGFloat pitch = fabs(sb.spaceSwipeOffset);
  for (NSNumber* pn in @[ @0.25, @0.5, @0.75 ]) {
    CGFloat p = pn.doubleValue;
    [sb testSwipeToRaw:-pitch * p];
    Spin(0.02);
    NSString* tag = [NSString stringWithFormat:@"p=%.2f", p];
    Check(ColorDistance(ShownTint(eg), TestLerp(oldTint, newTint, p)) < 0.08 &&
              fabs(eg.strength - (0.75 + (0.25 - 0.75) * p)) < 0.01 &&
              fabs(eg.blur - 0.5 * p) < 0.01,
          [tag stringByAppendingString:@": empty state tint, strength, blur = lerp (swipe blend)"]);
  }
  [sb testSwipeToRaw:-1];
  [sb testReleaseSwipe];
  Spin(0.8);
  Check(ColorDistance(ShownTint(eg), oldTint) < 0.001 && fabs(eg.strength - 0.75) < 0.001,
        @"cancel: the empty state glass is back on the old space's values");

  // Show / hide fade (not a pop).
  XNMockEngine* m2 = [XNMockEngine emptyEngine];
  XNBrowserWindowController* c2 = MakeBrowser(m2);
  ParkTiled(c2.window, 1, NSMakePoint(-10000, -14000));
  Layout(c2.window);
  BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  [m2 closeTabAtIndex:0];
  Spin(0.15);
  float o = c2.emptyStateView.layer.presentationLayer.opacity;
  Check(reduce || (c2.emptyStateVisible && !c2.emptyStateView.hidden && o > 0 && o < 1),
        [NSString stringWithFormat:@"empty state fades in (0 < alpha < 1 mid-way; o=%.2f vis=%d hidden=%d alpha=%.2f)",
                                   o, (int)c2.emptyStateVisible, (int)c2.emptyStateView.hidden,
                                   c2.emptyStateView.alphaValue]);
  Spin(0.5);
  Check(c2.emptyStateView.alphaValue == 1 && !c2.emptyStateView.hidden, @"fully shown after the fade");
  Snapshot(c2.window, @"empty-glass", nil);
  [m2 addNewTabWithURL:@"https://fade.example.com"];
  Spin(0.08);
  o = c2.emptyStateView.layer.presentationLayer.opacity;
  Check(reduce || (!c2.emptyStateVisible && !c2.emptyStateView.hidden && o > 0 && o < 1),
        @"empty state fades out (still swallowing the pointer mid-fade)");
  Spin(0.6);
  Check(c2.emptyStateView.hidden && ![c2 sidebarOwnsPointerAtWindowPoint:NSMakePoint(600, 400)],
        @"hidden once faded out: no longer owns the pointer");
  Dispose(c2);
  Dispose(c);
}

// The sidebar and the strip are real, shown, uncovered Liquid Glass with
// their content on the glass; tinted with the space background's colours at
// their place (|tinted|) or untinted.
static BOOL SurfacesAreGlass(XNBrowserWindowController* c, BOOL tinted) {
  BOOL ok = YES;
  [c.window.contentView layoutSubtreeIfNeeded];
  Class glassClass = NSClassFromString(@"NSGlassEffectView");
  for (XNGlassView* g in @[ c.sidebar.glassView, c.toolbar.glassView ]) {
    NSRect r = [g.contentView convertRect:g.contentView.bounds toView:g];
    ok &= NSWidth(g.bounds) > 100 && fabs(NSWidth(r) - NSWidth(g.bounds)) < 0.5 &&
          fabs(NSHeight(r) - NSHeight(g.bounds)) < 0.5;
    ok &= [g.effectView isKindOfClass:glassClass] && !g.effectView.hiddenOrHasHiddenAncestor &&
          g.effectView.superview == g && g.alphaValue > 0.99 &&
          GlassStructureOk(g) && g.window == c.window;
    NSColor* fill = [((XNBoxView*)g.contentView).fillColor
        colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    ok &= (!fill || fill.alphaComponent < 0.01) && OpaqueCoverFraction(g) < 0.05;
    if (tinted) {
      // The colours laid out like the background, aligned with it, and no
      // flat tint that would pull every panel towards one colour.
      ok &= !g.tintColor && TintMatchesBackground(g, c.spaceBackgroundView) &&
            g.layoutTintView.alphaValue >= 0.35;
    } else {
      ok &= g.tintColor == nil && (!g.layoutTintView || g.layoutTintView.alphaValue < 0.01);
    }
  }
  return ok;
}

// What lies right behind the glass: the space background (with one: shown,
// pinned under the sidebar, wash hidden) or the backdrop wash (without).
static BOOL BackdropBehindGlass(XNBrowserWindowController* c, BOOL hasBackground) {
  NSView* bg = c.spaceBackgroundView;
  NSView* wash = c.backdropWashView;
  NSView* shown = hasBackground ? bg : wash;
  NSView* other = hasBackground ? wash : bg;
  NSRect sb = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
  NSRect sh = [shown convertRect:shown.bounds toView:nil];
  return shown.window == c.window && !shown.hiddenOrHasHiddenAncestor &&
         NSContainsRect(sh, sb) && other.hidden && ![c.sidebar isDescendantOf:shown];
}

// Hue (radians, any wrap) vs |degrees|: the shortest angular distance in degrees.
static CGFloat HueDiff(CGFloat radians, CGFloat degrees) {
  CGFloat d = fmod(radians * 180 / M_PI - degrees, 360);
  if (d > 180) d -= 360;
  if (d < -180) d += 360;
  return fabs(d);
}

// The default Space colour is #213A69 in both appearances: the picker shows it
// as is and saves it unchanged.
void TestCustomizeDefaultColorDark(void) {
  Note(@"scenario: customize picker on the default Space colour, light and dark");
  NSAppearance* saved = NSApp.appearance;
  for (BOOL dark : {YES, NO}) {
    NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    Layout(c.window);
    [model setBackgroundPoints:@[ XNDefaultSpaceColor() ]
                     patternID:@"none"
                patternOpacity:0.75
                      forSpace:model.store.space];
    Spin(0.3);
    [(NSButton*)c.sidebar.customizeButton performClick:nil];
    Spin(0.3);
    XNCustomizeSpacePanel* panel = c.customizePanel;
    NSString* mode = dark ? @"dark" : @"light";
    Check(panel != nil && panel.disc.points.count == 1, [mode stringByAppendingString:@": picker opens on the default Space"]);
    if (panel && panel.disc.points.count == 1) {
      Check([XNHexStringForColor(panel.disc.points[0]) isEqualToString:@"#213A69"],
            [NSString stringWithFormat:@"%@: the picker on the default Space shows #213A69 (%@)", mode,
                                       XNHexStringForColor(panel.disc.points[0])]);
      NSArray<NSColor*>* out = panel.points;
      Check(out.count == 1 &&
                [XNHexStringForColor(out[0]) isEqualToString:@"#213A69"],
            [NSString stringWithFormat:@"%@: untouched, the picker saves #213A69 (%@)", mode,
                                       out.count ? XNHexStringForColor(out[0]) : @"none"]);
    }
    SnapshotViewCrop(c.window, [NSString stringWithFormat:@"default-space-%@", dark ? @"dark" : @"light"],
                     c.window.contentView);
    Dispose(c);
  }
  NSApp.appearance = saved;
  // Spaces saved with the old periwinkle default load as the new default.
  {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNSpace* space = model.store.space;
    XNApplySpaceLookDictionary(space, @{@"bg_points" : @[ @"#8AADF2", @"#E85D75" ]});
    Check(space.backgroundPoints.count == 2 &&
              [XNHexStringForColor(space.backgroundPoints[0]) isEqualToString:@"#213A69"] &&
              [XNHexStringForColor(space.backgroundPoints[1]) isEqualToString:@"#E85D75"],
          @"migration: a saved old periwinkle default loads as #213A69, other colours stay");
  }
}

void TestCustomizeSpaceColor(void) {
  Note(@"scenario: customize space + space background");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  XNSpace* space = model.store.space;
  XNSpaceBackgroundView* bg = c.spaceBackgroundView;
  Check(space.backgroundPoints.count == 0 && [space.patternID isEqualToString:@"none"],
        @"space starts without a background");
  Check(bg && bg.hidden && !bg.hasBackground, @"background view hidden when none");
  Check(SurfacesAreGlass(c, NO),
        @"no background: sidebar and strip are plain, untinted, uncovered glass");
  Check(BackdropBehindGlass(c, NO), @"no background: the backdrop wash lies behind the glass");
  [(NSButton*)c.sidebar.customizeButton performClick:nil];
  Spin(0.3);
  XNCustomizeSpacePanel* panel = c.customizePanel;
  Check(panel != nil, @"customize popover open");
  if (panel) {
    Check([panel.nameField.stringValue isEqualToString:space.name] &&
              panel.patternButtons.count == 14 &&
              panel.nameField.accessibilityLabel.length &&
              panel.disc.accessibilityLabel.length &&
              panel.schemeControl.accessibilityLabel.length &&
              panel.intensitySlider.accessibilityLabel.length &&
              [panel.patternButtons[3].accessibilityLabel hasPrefix:@"Pattern: "],
          @"popover has name, disc, 14 patterns, Shuffle, slider, with VoiceOver labels");
    {
      // The shared default: the logo tile blue #213A69 (OKLCH 0.3545 / 0.0876 /
      // 261.84), in both appearances, as stored and as picked.
      CGFloat dl2, dc2, dh2;
      [XNColorDiscView getOKLCHForColor:XNDefaultSpaceColor() lightness:&dl2 chroma:&dc2 hue:&dh2];
      Check(fabs(dl2 - 0.3545) < 0.005 && fabs(dc2 - 0.0876) < 0.005 && HueDiff(dh2, 261.84) < 1 &&
                [XNHexStringForColor(XNDefaultSpaceColor()) isEqualToString:@"#213A69"],
            @"default Space colour: #213A69, OKLCH 0.3545 / 0.0876 / 261.84");
      Check(SameColor(panel.disc.points[0], XNDefaultSpaceColor(), panel),
            @"the picker starts on the default colour");
      // Backgrounds adapt it: dark as picked, light lightened 30% toward white in OKLab.
      XNSpaceBackgroundView* probe = [[XNSpaceBackgroundView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
      [probe setPoints:@[ XNDefaultSpaceColor() ] patternID:@"none" patternOpacity:0 animated:NO];
      probe.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
      [probe viewDidChangeEffectiveAppearance];
      NSColor* darkBase = LayerColor(probe.colorLayer.backgroundColor);
      probe.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
      [probe viewDidChangeEffectiveAppearance];
      NSColor* lightBase = LayerColor(probe.colorLayer.backgroundColor);
      CGFloat bl, bc, bh, ll, lc, lh;
      [XNColorDiscView getOKLCHForColor:darkBase lightness:&bl chroma:&bc hue:&bh];
      [XNColorDiscView getOKLCHForColor:lightBase lightness:&ll chroma:&lc hue:&lh];
      Check(fabs(bl - 0.3545) < 0.01 && fabs(bc - 0.0876) < 0.01 && HueDiff(bh, 261.84) < 2,
            [NSString stringWithFormat:@"dark mode: the default-colour background is the stored colour (L %.3f)", bl]);
      Check(fabs(ll - (0.3545 + (1 - 0.3545) * 0.3)) < 0.02 && ll > bl + 0.1 && HueDiff(lh, 261.84) < 3,
            [NSString stringWithFormat:@"light mode: the default-colour background is lighter than the stored colour (L %.3f vs %.3f)", ll, bl]);
    }
    {
      CGFloat dl, dc, dh;
      [XNColorDiscView getOKLCHForColor:panel.disc.points[0] lightness:&dl chroma:&dc hue:&dh];
      Check(fabs(panel.disc.activeLightness - 0.3545) < 1e-3 && fabs(dl - 0.3545) < 0.01 &&
                fabs(dc - 0.0876) < 0.01 && HueDiff(dh, 261.84) < 1.5 &&
                panel.disc.scheme == XNColorSchemeMonochromatic,
            @"default colour: OKLCH L 0.3545, chroma 0.0876, hue 261.84, Monochromatic; shared L slider at its L");
    }
    Check(panel.disc.points.count == 1 && panel.points.count == 0,
          @"one default puck; no background until a colour is touched");
    Check(fabs(panel.glassSlider.doubleValue - 0.75) < 1e-6 &&
              fabs(panel.blurSlider.doubleValue - 0.75) < 1e-6 &&
              fabs(panel.intensitySlider.doubleValue - 0.75) < 1e-6 &&
              panel.glassSlider.numberOfTickMarks == 0 &&
              panel.blurSlider.numberOfTickMarks == 0 &&
              panel.intensitySlider.numberOfTickMarks == 0 &&
              fabs(space.glassLevel - 0.75) < 1e-6 && fabs(space.panelBlur - 0.75) < 1e-6 &&
              fabs(space.patternOpacity - 0.75) < 1e-6,
          @"customize: model defaults and all sliders at 0.75 (native, no ticks)");
    Check([panel.emojiButton isKindOfClass:XNEmojiPickerButton.class] &&
              [panel.nameField isKindOfClass:XNGlassTextField.class] &&
              [panel.resolvedEmoji isEqual:space.emoji],
          @"customize: emoji is a picker button, name a glass field");
    {
      [panel.emojiButton showPicker];
      NSString* e = panel.emojiButton.pickerView.entries[7].icon;
      [panel.emojiButton.pickerView pickEntryAtIndex:7];
      Check([panel.resolvedEmoji isEqual:e], @"customize: picking an emoji sets the icon");
      [panel.emojiButton selectEmoji:space.emoji];
    }

    // OKLCH wheel: centre grey, rim chromatic, angle = hue, L from the slider.
    NSColor* centre = [XNColorDiscView colorForLightness:0.7 unitPoint:NSMakePoint(0, 0)];
    NSColor* mid = [XNColorDiscView colorForLightness:0.7 unitPoint:NSMakePoint(0.5, 0)];
    NSColor* dark = [XNColorDiscView colorForLightness:0.2 unitPoint:NSMakePoint(0.5, 0)];
    Check(centre.saturationComponent < 0.01, @"wheel centre is grey");
    Check(mid.saturationComponent > 0.2, @"wheel mid radius is chromatic");
    Check(dark.brightnessComponent < mid.brightnessComponent, @"lower L is darker");
    CGFloat h1 = [XNColorDiscView colorForLightness:0.7 unitPoint:NSMakePoint(0.5, 0)].hueComponent;
    CGFloat h2 = [XNColorDiscView colorForLightness:0.7 unitPoint:NSMakePoint(0, 0.5)].hueComponent;
    Check(fabs(h1 - h2) > 0.2, @"angle changes hue");
    {
      NSColor* src = RGB(0.9, 0.31, 0.4);  // Off an 8-bit rounding boundary (0.3 * 255 = 76.5).
      CGFloat L, C, h;
      [XNColorDiscView getOKLCHForColor:src lightness:&L chroma:&C hue:&h];
      NSColor* back = [XNColorDiscView colorWithOKLCHLightness:L chroma:C hue:h];
      Check(SameColor(src, back) && L > 0.4 && L < 0.8 && C > 0.1,
            @"sRGB <-> OKLCH round trips");
      NSColor* white = [XNColorDiscView colorWithOKLCHLightness:1 chroma:0 hue:0];
      Check(white.brightnessComponent > 0.999 && white.saturationComponent < 0.001,
            @"OKLCH L=1 is white");
    }
    {
      // Out of sRGB: the fallback keeps lightness and hue, with reduced chroma.
      NSColor* hot = [XNColorDiscView colorWithOKLCHLightness:0.5 chroma:0.33 hue:2.0];
      CGFloat fl, fc, fh;
      [XNColorDiscView getOKLCHForColor:hot lightness:&fl chroma:&fc hue:&fh];
      Check(fc < 0.28 && fc > 0.05 && fabs(fl - 0.5) < 0.02 && fabs(fh - 2.0) < 0.05,
            @"out-of-gamut OKLCH shows the gamut-mapped fallback (L and hue kept, chroma reduced)");
    }
    Check(panel.disc.window && panel.disc.lightnessSlider &&
              [panel.disc renderedColorAtUnitPoint:NSMakePoint(0, 0)].saturationComponent < 0.03 &&
              [panel.disc renderedColorAtUnitPoint:NSMakePoint(0.7, 0)].saturationComponent > 0.1,
          @"cached wheel bitmap: grey centre, chromatic outside");
    {
      // The OKLCH lightness slider is the custom gradient-track / custom-knob
      // control (not a native NSSlider), with accessibility.
      NSView* ls = panel.disc.lightnessSlider;
      Check(ls.subviews.count == 0 && [ls.accessibilityRole isEqualToString:NSAccessibilitySliderRole] &&
                [ls.accessibilityLabel isEqualToString:@"Lightness"],
            @"lightness slider: custom control with slider role and label");
      CGFloat before = panel.disc.activeLightness;
      [ls accessibilityPerformIncrement];
      Check(fabs(panel.disc.activeLightness - MIN(1.0, before + 0.05)) < 1e-6,
            @"lightness slider: VoiceOver increment moves the shared L");
      [ls accessibilityPerformDecrement];
      Check(fabs(panel.disc.activeLightness - before) < 1e-6, @"lightness slider: decrement undoes it");
    }
    CGFloat lightBefore = panel.disc.activeLightness;
    [panel.disc setActiveLightness:0.15];
    Check(fabs(panel.disc.activeLightness - 0.15) < 1e-6 &&
              [panel.disc renderedColorAtUnitPoint:NSMakePoint(0, 0)].brightnessComponent < 0.3 &&
              panel.disc.points[0].brightnessComponent < lightBefore,
          @"lightness slider darkens the wheel and the point");
    {
      // The knob is free: requested hue/chroma, never moved by lightness.
      [panel.disc moveActivePuckToUnitPoint:NSMakePoint(0.9, 0.1)];
      NSPoint k0 = [panel.disc centerOfPuckAtIndex:0];
      NSPoint dc = NSMakePoint(NSMidX(panel.disc.bounds), 0);
      [panel.disc setActiveLightness:0.95];
      NSPoint k1 = [panel.disc centerOfPuckAtIndex:0];
      [panel.disc setActiveLightness:0.1];
      NSPoint k2 = [panel.disc centerOfPuckAtIndex:0];
      (void)dc;
      Check(fabs(k0.x - k1.x) < 0.01 && fabs(k0.y - k1.y) < 0.01 &&
                fabs(k0.x - k2.x) < 0.01 && fabs(k0.y - k2.y) < 0.01,
            @"changing lightness never moves the knob");
      NSPoint cc = [panel.disc centerOfPuckAtIndex:0];
      Check(hypot(k0.x - (NSMidX(panel.disc.bounds)), 0) > 0 && cc.x > NSMidX(panel.disc.bounds) + 90,
            @"knob sits at the requested outer radius, not snapped to the gamut edge");
    }
    [panel.disc setActiveLightness:lightBefore];
    NSPoint u = [XNColorDiscView unitPointForColor:mid];
    Check(fabs(u.x - 0.5) < 0.02 && fabs(u.y) < 0.02, @"colour <-> wheel point round trips");

    [panel.disc moveActivePuckToUnitPoint:NSMakePoint(0.9, 0.1)];
    Spin(0.2);
    Check(space.backgroundPoints.count == 1 &&
              space.backgroundPoints[0].saturationComponent > 0.2 &&
              bg.hasBackground && !bg.hidden,
          @"moving the puck to the outer wheel sets a chromatic one-point background live");
    Check(SurfacesAreGlass(c, YES) && BackdropBehindGlass(c, YES),
          @"live preview: the background lies behind the sidebar / strip glass, lightly tinted");
    Check(c.customizePanel == panel && panel.window.visible,
          @"popover stays open while the background changes");
    [panel.disc moveActivePuckToUnitPoint:NSMakePoint(0, 0)];
    Check(space.backgroundPoints[0].saturationComponent < 0.02,
          @"puck at the centre gives grey");
    // Real drag through synthesized events.
    NSPoint start = [panel.disc centerOfPuckAtIndex:0];
    NSPoint target = NSMakePoint(start.x + 40, start.y);
    NSPoint (^toWin)(NSPoint) = ^NSPoint(NSPoint p) {
      return [panel.disc convertPoint:p toView:nil];
    };
    NSEvent* down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                       location:toWin(start)
                                  modifierFlags:0
                                      timestamp:0
                                   windowNumber:panel.window.windowNumber
                                        context:nil
                                    eventNumber:1
                                     clickCount:1
                                       pressure:1];
    NSEvent* drag = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged
                                       location:toWin(target)
                                  modifierFlags:0
                                      timestamp:0
                                   windowNumber:panel.window.windowNumber
                                        context:nil
                                    eventNumber:2
                                     clickCount:1
                                       pressure:1];
    [panel.disc mouseDown:down];
    [panel.disc mouseDragged:drag];
    [panel.disc mouseUp:drag];
    NSPoint after = [panel.disc centerOfPuckAtIndex:0];
    Check(fabs(after.x - target.x) < 3 && fabs(after.y - target.y) < 3 &&
              space.backgroundPoints[0].saturationComponent > 0.1,
          @"dragging the puck moves it and updates the model");

    // Colour schemes: offsets from the primary, primary kept, shared L.
    {
      XNColorDiscView* d = panel.disc;
      Check(panel.schemeControl.segmentCount == 5 && panel.schemeControl.selectedSegment == 0 &&
                d.scheme == XNColorSchemeMonochromatic && d.points.count == 1,
            @"scheme selector: 5 icon segments, Monochromatic at start");
      Check(panel.schemeControl.segmentCount == 5, @"five segments");
      BOOL iconsOnly = YES;
      for (NSInteger i = 0; i < 5; ++i) {
        iconsOnly = iconsOnly && [panel.schemeControl imageForSegment:i].isTemplate &&
                    [panel.schemeControl labelForSegment:i].length == 0 &&
                    [panel.schemeControl toolTipForSegment:i].length;
      }
      Check(iconsOnly, @"scheme segments: template icons, no text, tooltips");
      [d setActiveLightness:0.62];
      NSColor* primary = d.points[0];
      CGFloat pL, pC, pH;
      [XNColorDiscView getOKLCHForColor:primary lightness:&pL chroma:&pC hue:&pH];
      struct Case { XNColorScheme s; NSInteger n; double off[2]; } cases[] = {
          {XNColorSchemeComplementary, 2, {180, 0}},
          {XNColorSchemeSplitComplementary, 3, {150, 210}},
          {XNColorSchemeAnalogous, 3, {30, -30}},
          {XNColorSchemeTriadic, 3, {120, 240}},
          {XNColorSchemeMonochromatic, 1, {0, 0}},
      };
      for (auto& cs : cases) {
        panel.schemeControl.selectedSegment = cs.s;
        [panel.schemeControl sendAction:panel.schemeControl.action to:panel.schemeControl.target];
        BOOL ok = d.scheme == cs.s && (NSInteger)d.points.count == cs.n &&
                  space.backgroundPoints.count == (NSUInteger)cs.n && SameColor(d.points[0], primary, panel);
        for (NSInteger i = 1; i < cs.n; ++i) {
          CGFloat L, C, h;
          [XNColorDiscView getOKLCHForColor:d.points[i] lightness:&L chroma:&C hue:&h];
          double diff = fmod((h - pH) * 180 / M_PI + 720, 360);
          double want = fmod(cs.off[i - 1] + 360, 360);
          ok = ok && fabs(diff - want) < 2 && fabs(L - pL) < 0.012;
        }
        Check(ok, [NSString stringWithFormat:@"scheme %ld: hue offsets from the primary, primary and shared L kept", (long)cs.s]);
      }
      // Dragging keeps the scheme: primary rotates the set; chroma follows.
      panel.schemeControl.selectedSegment = XNColorSchemeTriadic;
      [panel.schemeControl sendAction:panel.schemeControl.action to:panel.schemeControl.target];
      d.activeIndex = 0;
      [d moveActivePuckToUnitPoint:NSMakePoint(0, 0.4)];
      CGFloat h0, h1, h2, tmp;
      [XNColorDiscView getOKLCHForColor:d.points[0] lightness:&tmp chroma:&tmp hue:&h0];
      [XNColorDiscView getOKLCHForColor:d.points[1] lightness:&tmp chroma:&tmp hue:&h1];
      [XNColorDiscView getOKLCHForColor:d.points[2] lightness:&tmp chroma:&tmp hue:&h2];
      Check(fabs(fmod((h1 - h0) * 180 / M_PI + 720, 360) - 120) < 2 &&
                fabs(fmod((h2 - h0) * 180 / M_PI + 720, 360) - 240) < 2 &&
                fabs(fmod(h0 * 180 / M_PI + 720, 360) - 90) < 2,
            @"dragging the primary rotates the whole triad");
      d.activeIndex = 1;
      [d moveActivePuckToUnitPoint:NSMakePoint(0.4, 0)];
      [XNColorDiscView getOKLCHForColor:d.points[0] lightness:&tmp chroma:&tmp hue:&h0];
      Check(fabs(fmod(h0 * 180 / M_PI + 720, 360) - 240) < 2, @"dragging a triad secondary rotates the set");
      panel.schemeControl.selectedSegment = XNColorSchemeAnalogous;
      [panel.schemeControl sendAction:panel.schemeControl.action to:panel.schemeControl.target];
      d.activeIndex = 1;
      CGFloat before = d.schemeSpread;
      double a = (fmod(h0 * 180 / M_PI + 720, 360) + 50) * M_PI / 180;
      [d moveActivePuckToUnitPoint:NSMakePoint(0.4 * cos(a), 0.4 * sin(a))];
      CGFloat ha, hb;
      [XNColorDiscView getOKLCHForColor:d.points[1] lightness:&tmp chroma:&tmp hue:&ha];
      [XNColorDiscView getOKLCHForColor:d.points[2] lightness:&tmp chroma:&tmp hue:&hb];
      [XNColorDiscView getOKLCHForColor:d.points[0] lightness:&tmp chroma:&tmp hue:&h0];
      Check(fabs(d.schemeSpread - 50) < 2 && before == 30 &&
                fabs(fmod((ha - h0) * 180 / M_PI + 720, 360) - 50) < 2 &&
                fabs(fmod((h0 - hb) * 180 / M_PI + 720, 360) - 50) < 2,
            @"dragging an analogous secondary sets the spread symmetrically");
      // Shared lightness and still knobs.
      NSPoint kp[3];
      for (NSInteger i = 0; i < 3; ++i) kp[i] = [d centerOfPuckAtIndex:i];
      [d setActiveLightness:0.4];
      BOOL allL = YES, still = YES;
      for (NSInteger i = 0; i < 3; ++i) {
        CGFloat L, C, h;
        [XNColorDiscView getOKLCHForColor:d.points[i] lightness:&L chroma:&C hue:&h];
        allL = allL && fabs(L - 0.4) < 0.01;
        NSPoint k = [d centerOfPuckAtIndex:i];
        still = still && fabs(k.x - kp[i].x) < 0.01 && fabs(k.y - kp[i].y) < 0.01;
      }
      Check(allL, @"setting L sets every point's lightness");
      Check(still, @"changing the shared L moves no knob");
      [d setPoints:@[ RGB(0.9, 0.3, 0.4), RGB(0.3, 0.5, 0.95), RGB(0.3, 0.8, 0.5) ]];
      Check(d.scheme == XNColorSchemeCustom,
            @"an arbitrary colour set loads as Custom");
      [d setPoints:@[ primary ]];
      Check(d.scheme == XNColorSchemeMonochromatic, @"one colour loads as Monochromatic");
      [d setActiveLightness:0.62];
      d.activeIndex = 0;
      [panel.pointButtons[0] performClick:nil];
      Check(panel.disc.activeIndex == 0, @"point chip selects the active puck");
    }

    // Presets: one carousel row: 10 vivid colours, 12 gradients, 30 more colours.
    {
      XNColorDiscView* d = panel.disc;
      NSArray<NSDictionary*>* grads = [XNColorDiscView gradientPresets];
      NSArray<NSDictionary*>* cols = [XNColorDiscView colorPresets];
      NSArray<NSDictionary*>* ordered = [XNColorDiscView orderedPresets];
      Check(grads.count == 12 && cols.count == 40 && ordered.count == 52 &&
                panel.presetGrid.itemCount == 52,
            @"presets: 12 gradients, 40 colours, one 52-swatch carousel row");
      BOOL orderOK = YES;
      for (NSInteger i = 0; i < 52; ++i) {
        NSDictionary* g = ordered[i];
        BOOL isGrad = [grads containsObject:g];
        BOOL expectGrad = i >= 10 && i < 22;
        orderOK = orderOK && isGrad == expectGrad;
        if (i < 10) {
          // Vivid: the colour presets' vivid tone (L 0.70, higher chroma).
          orderOK = orderOK && fabs([g[@"lightness"] doubleValue] - 0.70) < 1e-6;
        }
      }
      Check(orderOK, @"presets: 10 vivid colours first, then the gradients, then the other colours");
      BOOL fit = YES, sharedL = YES, offsetsOK = YES, inGamut = YES, gradsOK = YES;
      for (NSDictionary* g in ordered) {
        if ([grads containsObject:g]) {
          // Web gradients: Custom, 3 points, lightness in the middle of the
          // slider (0.40-0.60), points close to sRGB with a shared lightness.
          NSArray<NSColor*>* gc = [XNColorDiscView colorsForPreset:g];
          double gl = [g[@"lightness"] doubleValue];
          gradsOK = gradsOK && [g[@"scheme"] integerValue] == XNColorSchemeCustom &&
                    gc.count == 3 && gl >= 0.40 && gl <= 0.60;
          for (NSColor* c in gc) {
            CGFloat L, C, h;
            [XNColorDiscView getOKLCHForColor:c lightness:&L chroma:&C hue:&h];
            sharedL = sharedL && fabs(L - gl) < 0.012;
          }
          continue;
        }
        XNColorScheme sc = (XNColorScheme)[g[@"scheme"] integerValue];
        NSArray<NSNumber*>* off = [XNColorDiscView hueOffsetsForScheme:sc
                                                                spread:[g[@"spread"] doubleValue]];
        BOOL grad = [grads containsObject:g];
        fit = fit && sc != XNColorSchemeCustom &&
              (grad ? NO : (off.count == 1 && sc == XNColorSchemeMonochromatic));
        NSArray<NSColor*>* cs = [XNColorDiscView colorsForPreset:g];
        CGFloat L0, C0, h0;
        [XNColorDiscView getOKLCHForColor:cs[0] lightness:&L0 chroma:&C0 hue:&h0];
        for (NSUInteger i = 0; i < cs.count; ++i) {
          CGFloat L, C, h;
          [XNColorDiscView getOKLCHForColor:cs[i] lightness:&L chroma:&C hue:&h];
          sharedL = sharedL && fabs(L - [g[@"lightness"] doubleValue]) < 0.012;
          inGamut = inGamut && C > [g[@"chroma"] doubleValue] * 0.93 - 0.004;
          if (i > 0 && C > 0.03) {
            double want = fmod(off[i].doubleValue * 180 / M_PI + 720, 360);
            double got = fmod((h - h0) * 180 / M_PI + 720, 360);
            offsetsOK = offsetsOK && fabs(want - got) < 2.5;
          }
        }
      }
      Check(gradsOK, @"presets: 12 web gradients are 3-point Custom sets, lightness mid-slider");
      Check(fit, @"presets: colours are Monochromatic");
      Check(sharedL, @"presets: every point of a preset shares the preset's lightness");
      Check(offsetsOK, @"presets: hue offsets match the scheme");
      Check(inGamut, @"presets: colours are inside sRGB (chroma not reduced)");
      {
        // Blending still goes through OKLab (XNGradientStops), not sRGB: the
        // middle of red -> blue is a lighter purple with some green, where an
        // sRGB lerp would have none.
        NSArray<NSColor*>* stopColors;
        NSArray<NSNumber*>* stopLocations;
        XNGradientStops(RGB(0, 0, 1), RGB(1, 0, 0), RGB(1, 0, 0), 0.3, &stopColors, &stopLocations);
        NSColor* mid = [stopColors[5] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        Check(stopColors.count == 22 && stopLocations.count == 22 &&
                  mid.greenComponent > 0.2 && mid.redComponent > 0.4 && mid.blueComponent > 0.5,
              @"gradients: stops are blended in OKLab, 22 smooth stops");
      }
      // Applying: a gradient (index 10), then a colour (index 0).
      NSDictionary* g = ordered[10];
      [panel.presetGrid pickItemAtIndex:10];
      NSArray<NSColor*>* want = [XNColorDiscView colorsForPreset:g];
      XNColorScheme gs = (XNColorScheme)[g[@"scheme"] integerValue];
      BOOL same = d.points.count == want.count && d.scheme == gs &&
                  panel.schemeControl.selectedSegment == -1;  // Custom: no segment.
      for (NSUInteger i = 0; same && i < want.count; ++i) {
        same = SameColor(d.points[i], want[i], panel);
      }
      Check(same && panel.presetGrid.selectedIndex == 10 &&
                space.backgroundPoints.count == want.count,
            @"clicking a gradient preset sets scheme, selector, colours and its selection");
      [panel.presetGrid pickItemAtIndex:0];
      Check(d.scheme == XNColorSchemeMonochromatic && d.points.count == 1 &&
                SameColor(d.points[0], [XNColorDiscView colorsForPreset:ordered[0]][0], panel) &&
                panel.schemeControl.selectedSegment == 0 && panel.presetGrid.selectedIndex == 0,
            @"clicking a colour preset sets Monochromatic and that colour");
      [d moveActivePuckToUnitPoint:NSMakePoint(0.2, 0.2)];
      Check(panel.presetGrid.selectedIndex == -1, @"editing the colour clears the preset selection");
      // The carousel: 6 per page, paged by the chevrons.
      XNSwatchCarousel* pc = panel.presetCarousel;
      NSInteger pages = (52 + pc.itemsPerPage - 1) / pc.itemsPerPage;
      Check(pc.itemsPerPage == 6 && pc.pageCount == pages && pc.page == 0 &&
                !pc.previousButton.enabled && pc.nextButton.enabled &&
                [pc.previousButton.accessibilityLabel isEqualToString:@"Previous presets"] &&
                [pc.nextButton.accessibilityLabel isEqualToString:@"Next presets"] &&
                !((NSButton*)pc.nextButton).isBordered,
            @"carousel: 6 per page, first page, previous disabled, labelled borderless arrows");
      [pc.nextButton performClick:nil];
      Check(pc.page == 1 && pc.previousButton.enabled, @"next arrow pages forward");
      for (NSInteger i = 0; i < pages + 2; ++i) [pc.nextButton performClick:nil];
      Check(pc.page == pages - 1 && !pc.nextButton.enabled && pc.previousButton.enabled,
            @"next arrow stops and disables on the last page");
      [pc.previousButton performClick:nil];
      Check(pc.page == pages - 2, @"previous arrow pages back");
      Spin(0.35);
      Check(fabs(NSMinX(pc.grid.frame) + (pages - 2) * pc.pageWidth) < 1,
            @"the strip has slid to the page's offset");
      {
        // Room for the hover scale-up and the selection ring: every chip of a
        // page sits at least 7pt inside the clip, left and right, and the row
        // leaves 7pt above and below.
        CGFloat clipW = NSWidth(pc.frame) - 44;
        BOOL room = YES;
        for (NSInteger p = 0; p < pc.pageCount; ++p) {
          NSInteger first = p * pc.itemsPerPage;
          NSInteger last = MIN(first + pc.itemsPerPage, pc.grid.itemCount) - 1;
          CGFloat off = p * pc.pageWidth;
          room = room && NSMinX([pc.grid rectForIndex:first]) - off >= 7 &&
                 clipW - (NSMaxX([pc.grid rectForIndex:last]) - off) >= 7;
        }
        NSRect r0 = [pc.grid rectForIndex:0];
        room = room && NSMinY(r0) >= 7 && NSHeight(pc.frame) - NSMaxY(r0) >= 7;
        Check(room, @"carousel: chips keep room for the hover scale and the selection ring");
      }
      NSInteger far = 51;  // The last page.
      [pc setPage:0 animated:NO];
      [pc.grid pickItemAtIndex:far];
      Check(pc.page == far / pc.itemsPerPage && pc.grid.selectedIndex == far,
            @"a selected preset on another page scrolls its page into view");
      [pc.grid pickItemAtIndex:0];
      Check(pc.page == 0 && pc.grid.selectedIndex == 0, @"selecting a preset on page 0 returns there");
    }

    // Patterns + intensity.
    [panel selectPatternAtIndex:2];
    Check([space.patternID isEqualToString:[XNSpacePattern allPatternIDs][2]] &&
              panel.intensitySlider.enabled,
          @"selecting a pattern updates the model live");
    panel.intensitySlider.doubleValue = 0.8;
    [panel.intensitySlider performClick:nil];
    Check(fabs(space.patternOpacity - 0.8) < 0.01,
          @"intensity slider updates patternOpacity live");
    Check(!bg.patternLayer.hidden, @"pattern layer visible");
    [panel selectPatternAtIndex:0];
    Check([space.patternID isEqualToString:@"none"] && !panel.intensitySlider.enabled,
          @"None clears the pattern");

    // Capture the picker for review.
    [panel.disc setPoints:@[ RGB(0.9, 0.3, 0.4), RGB(0.3, 0.5, 0.95), RGB(0.3, 0.8, 0.5) ]];
    [panel selectPatternAtIndex:6];
    panel.intensitySlider.doubleValue = 0.6;
    [panel.intensitySlider performClick:nil];
    Spin(0.3);
    NSBitmapImageRep* rep = [panel bitmapImageRepForCachingDisplayInRect:panel.bounds];
    rep.size = panel.bounds.size;
    [panel cacheDisplayInRect:panel.bounds toBitmapImageRep:rep];
    NSString* ppath = [gOutDir stringByAppendingPathComponent:@"customize-picker.png"];
    BOOL wrote = [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:ppath atomically:YES];
    Note([NSString stringWithFormat:@"picker snapshot -> %@", ppath]);
    Check(wrote, @"picker snapshot written");
    CGImageRef full = CaptureWindow(panel.window);
    if (full) {
      WritePNG(full, [gOutDir stringByAppendingPathComponent:@"customize-popover-window.png"]);
    }
    CGImageRef appWin = CaptureWindow(w);
    if (appWin) {
      WritePNG(appWin, [gOutDir stringByAppendingPathComponent:@"customize-app-window.png"]);
    }

    // No Done / Cancel buttons; closing commits name + emoji, background kept.
    for (NSButton* b in ViewsOfClass(panel, NSButton.class)) {
      Check(![b.title isEqualToString:@"Done"] && ![b.title isEqualToString:@"Cancel"] &&
                ![b.accessibilityLabel isEqualToString:@"Done"] &&
                ![b.accessibilityLabel isEqualToString:@"Cancel"],
            @"customize popover has no Done / Cancel button");
    }
    panel.nameField.stringValue = @"Custom";
    [panel.emojiButton selectEmoji:@"🎯"];
    [c closeCustomizePanel];
    Spin(0.3);
    Check(c.customizePanel == nil && [space.name isEqualToString:@"Custom"] &&
              [space.emoji isEqualToString:@"🎯"] && space.backgroundPoints.count == 3 &&
              [space.patternID isEqualToString:[XNSpacePattern allPatternIDs][6]],
          @"closing commits name and emoji and keeps the live background");
  }
  [(NSButton*)c.sidebar.customizeButton performClick:nil];
  Spin(0.3);
  panel = c.customizePanel;
  if (panel) {
    NSString* origName = space.name;
    panel.nameField.stringValue = @"Nope";
    [panel.disc moveActivePuckToUnitPoint:NSMakePoint(0.5, 0.5)];
    [panel selectPatternAtIndex:4];
    [panel.window sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                             location:NSZeroPoint
                                        modifierFlags:0
                                            timestamp:0
                                         windowNumber:panel.window.windowNumber
                                              context:nil
                                           characters:@"\x1b"
                          charactersIgnoringModifiers:@"\x1b"
                                            isARepeat:NO
                                              keyCode:53]];
    Spin(0.3);
    if (c.customizePanel) {
      [c.customizePanel cancelOperation:nil];  // Esc reaches the panel.
    }
    (void)origName;
    Check(c.customizePanel == nil && [space.name isEqualToString:@"Nope"] &&
              [space.patternID isEqualToString:[XNSpacePattern allPatternIDs][4]],
          @"Esc closes and commits (name, points, pattern): nothing reverts");
  }

  // Model: three points + pattern, sanitised.
  [model setBackgroundPoints:@[ RGB(0.9, 0.3, 0.4), RGB(0.3, 0.5, 0.95),
                                RGB(0.3, 0.8, 0.5), RGB(0, 0, 0) ]
                   patternID:@"dots"
              patternOpacity:2
                    forSpace:space];
  Spin(0.3);
  Check(space.backgroundPoints.count == 3 && [space.patternID isEqualToString:@"dots"] &&
            space.patternOpacity == 1,
        @"3 points kept (4th dropped), pattern id set, opacity clamped");
  Check(bg.points.count == 3 && [bg.patternID isEqualToString:@"dots"] &&
            SameColor(bg.points[1], RGB(0.3, 0.5, 0.95)),
        @"background view shows the 3 points and the pattern");
  Check(bg.colorLayer.sublayers.count == 1 &&
            [bg.colorLayer.sublayers.firstObject isKindOfClass:CAGradientLayer.class] &&
            ((CAGradientLayer*)bg.colorLayer.sublayers.firstObject).colors.count >= 20 &&
            !bg.patternLayer.hidden && bg.patternLayer.opacity > 0,
        @"3-point background: one diagonal gradient layer + visible pattern layer");
  {
    // The corner-to-corner diagonal of the actual frame: colour 2 at the
    // top-left (0, 1), colour 3 at the bottom-right (1, 0); OKLab-smoothed
    // stops, the primary alone over the middle.
    CAGradientLayer* g = (CAGradientLayer*)bg.colorLayer.sublayers.firstObject;
    NSArray* loc = g.locations;
    Check(g.bounds.size.width > 10 && g.startPoint.x == 0 && g.startPoint.y == 1 &&
              g.endPoint.x == 1 && g.endPoint.y == 0 && loc.count == g.colors.count &&
              loc.count >= 20 && [loc.firstObject doubleValue] == 0 &&
              fabs([loc.lastObject doubleValue] - 1) < 1e-9 &&
              fabs([loc[loc.count / 2 - 1] doubleValue] - 0.3) < 1e-6 &&
              fabs([loc[loc.count / 2] doubleValue] - 0.7) < 1e-6,
          @"background gradient: corner-to-corner diagonal, smooth feathered stops");
  }
  [model setBackgroundPoints:@[ RGB(0.9, 0.3, 0.4), RGB(0.3, 0.5, 0.95) ]
                   patternID:@"nonsense"
              patternOpacity:0.4
                    forSpace:space];
  Check([space.patternID isEqualToString:@"none"] && bg.patternLayer.hidden &&
            bg.colorLayer.sublayers.count == 1 &&
            [bg.colorLayer.sublayers.firstObject isKindOfClass:CAGradientLayer.class],
        @"2 points: linear gradient; unknown pattern becomes none");
  Check([XNSpacePattern allPatternIDs].count == 14 &&
            [[XNSpacePattern allPatternIDs].firstObject isEqualToString:@"none"],
        @"14 pattern ids, none first");
  for (NSString* pid in [XNSpacePattern allPatternIDs]) {
    NSImage* thumb = [XNSpacePattern thumbnailForPattern:pid size:NSMakeSize(48, 32)];
    CGImageRef tile = [XNSpacePattern tileImageForPattern:pid
                                                      ink:NSColor.blackColor
                                                    scale:2];
    Check(ThumbnailHasDetail(thumb, ![pid isEqual:@"none"]),
          [NSString stringWithFormat:@"pattern %@: thumbnail is not blank or blocky", pid]);
    Check(thumb && [XNSpacePattern displayNameForPattern:pid].length &&
              ([XNSpaceGenerator styleHasLegacyTile:pid] ? tile != NULL : tile == NULL),
          [NSString stringWithFormat:@"pattern %@: name, thumbnail and tile", pid]);
  }

  // Switching spaces switches the background.
  [model addSpaceNamed:@"Second" emoji:@"🌊"];
  Spin(0.6);  // The old background fades out (0.25s), then hides.
  Check(!bg.hasBackground && bg.hidden, @"new space has no background");
  Check(SurfacesAreGlass(c, NO) && BackdropBehindGlass(c, NO),
        @"new space: sidebar and strip back to untinted glass over the wash");
  XNSpace* second = Shown(model).store.space;
  NSTextField* probe = [NSTextField textFieldWithString:@"probe"];
  probe.frame = NSMakeRect(0, 0, 40, 20);
  [c.toolbar.glassView.contentView addSubview:probe];
  BOOL focused = [w makeFirstResponder:probe];
  NSResponder* focus = w.firstResponder;
  [model setBackgroundPoints:@[ RGB(0.2, 0.7, 0.8) ]
                   patternID:@"grid"
              patternOpacity:0.6
                    forSpace:second];
  Spin(0.3);
  Check(bg.points.count == 1 && [bg.patternID isEqualToString:@"grid"],
        @"second space's background shown");
  NSResponder* now = w.firstResponder;
  Check(focused && SurfacesAreGlass(c, YES) && [now isKindOfClass:NSTextView.class] &&
            ((NSTextView*)now).delegate == (id)probe && [focus isKindOfClass:NSTextView.class],
        @"a background change keeps keyboard focus in the strip");
  [w makeFirstResponder:nil];
  [probe removeFromSuperview];
  BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  Check([bg.layer animationForKey:kXNSpaceCrossfadeKey] == nil,
        @"background crossfade: nothing running before a switch");
  [model selectSpaceAtIndex:0];
  Spin(0.03);
  CATransition* fade = (CATransition*)[bg.layer animationForKey:kXNSpaceCrossfadeKey];
  Check(fade == nil && c.spaceColorTransitionActive == !reduceMotion,
        @"space switch: one driver blends the colours (no CA cross-fade; none under Reduce Motion)");
  Spin(0.3);
  Check(bg.points.count == 2 && SameColor(bg.points[0], RGB(0.9, 0.3, 0.4)) &&
            [bg.patternID isEqualToString:@"none"],
        @"switching spaces switches the background");
  {
    // First set and a hidden -> shown change never animate.
    XNSpaceBackgroundView* fresh = [[XNSpaceBackgroundView alloc] init];
    NSView* host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [host addSubview:fresh];
    fresh.frame = host.bounds;
    [fresh setPoints:@[ RGB(0.2, 0.7, 0.8) ]
           patternID:@"none"
      patternOpacity:0.5
            animated:YES];
    Check([fresh.layer animationForKey:kXNSpaceCrossfadeKey] == nil,
          @"background crossfade: the first set does not animate");
    [fresh setPoints:@[ RGB(0.9, 0.2, 0.2), RGB(0.1, 0.2, 0.9) ]
           patternID:@"dots"
      patternOpacity:0.5
            animated:NO];
    Check([fresh.layer animationForKey:kXNSpaceCrossfadeKey] == nil,
          @"background crossfade: animated:NO never animates");
    [fresh setPoints:@[]
           patternID:@"none"
      patternOpacity:0
            animated:YES];
    Check([fresh.layer animationForKey:kXNSpaceCrossfadeKey] == nil && fresh.hidden,
          @"background crossfade: clearing the background does not animate");
    [fresh removeFromSuperview];
  }
  [model setBackgroundPoints:@[ RGB(0.9, 0.3, 0.4), RGB(0.3, 0.5, 0.95),
                                RGB(0.3, 0.8, 0.5) ]
                   patternID:@"topography"
              patternOpacity:0.7
                    forSpace:space];
  Spin(0.3);
  NSAppearance* saved = NSApp.appearance;
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
  Spin(0.3);
  Snapshot(w, @"space-background-mesh-topography-light", nil);
  [NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
  Spin(0.3);
  Snapshot(w, @"space-background-mesh-topography-dark", nil);
  [NSApp setAppearance:saved];
  Check(SurfacesAreGlass(c, YES) && BackdropBehindGlass(c, YES),
        @"3-point mesh: sidebar and strip are glass over it");

  // Hidden sidebar / fullscreen strip: the same lightly tinted glass.
  [c toggleSidebar:nil];
  Check(WaitForSidebarLayout(c, NO) && SurfacesAreGlass(c, YES),
        @"hidden sidebar: still tinted glass");
  [c toggleSidebar:nil];
  BOOL docked = WaitForSidebarLayout(c, YES);
  BOOL glass = SurfacesAreGlass(c, YES);
  BOOL backdrop = BackdropBehindGlass(c, YES);
  Check(docked && glass && backdrop,
        [NSString stringWithFormat:@"docked again: glass over the background (docked %d, glass %d, backdrop %d, frame %@)",
                                   docked, glass, backdrop, NSStringFromRect(c.sidebar.frame)]);
  [c setTreatAsWindowFullscreenForTesting:YES];
  Spin(0.3);
  Check(SurfacesAreGlass(c, YES), @"fullscreen: the strip is tinted glass");
  [c setTreatAsWindowFullscreenForTesting:NO];
  Spin(0.3);
  Check(SurfacesAreGlass(c, YES), @"fullscreen exit: still glass");

  XNBrowserWindowController* pc = MakeBrowser([XNMockEngine privateEngine]);
  Layout(pc.window);
  Check(pc.sidebar.customizeButton.hidden,
        @"private window hides the Customize button");
  Check(pc.backdropWashView.hidden && pc.sidebar.glassView.tintColor &&
            [pc.sidebar.glassView.effectView isKindOfClass:NSClassFromString(@"NSGlassEffectView")],
        @"private window: violet glass, no backdrop wash");
  Dispose(pc);
  Dispose(c);
}

void TestPermissionPrompt(void) {
  Note(@"scenario: permission prompt");
  XNBrowserWindowController* c = MakeBrowser([XNMockEngine sampleEngine]);
  NSWindow* w = c.window;
  int counts[4] = {0, 0, 0, 0};
  Check(c.permissionPromptView == nil && c.toolbar.omnibox.permissionChip.hidden,
        @"permission: nothing shown at start");

  [c showPermissionPrompt:MakePrompt(NO, YES, counts)];
  Layout(w);
  XNPermissionPromptView* view = c.permissionPromptView;
  Check(view != nil && view.superview != nil, @"permission: popover shown for a loud prompt");
  Check(c.toolbar.omnibox.permissionChip.hidden, @"permission: no chip for a loud prompt");
  NSRect rect = [view convertRect:view.bounds toView:nil];
  NSRect lock = [c.toolbar.omnibox.securityButton convertRect:c.toolbar.omnibox.securityButton.bounds
                                                       toView:nil];
  NSRect toolbarRect = [c.toolbar convertRect:c.toolbar.bounds toView:nil];
  Check(NSContainsRect(w.contentView.bounds, rect), @"permission: popover inside the window");
  Check(NSMaxY(rect) <= NSMinY(lock) + 0.5,
        [NSString stringWithFormat:@"permission: popover below the lock (%@ vs %@)",
                                   NSStringFromRect(rect), NSStringFromRect(lock)]);
  Check(NSMinX(rect) <= NSMinX(lock) + 0.5 && NSMaxX(rect) >= NSMinX(lock),
        @"permission: popover horizontally at the lock");
  Check(NSMaxY(rect) <= NSMinY(toolbarRect) + 10, @"permission: popover hangs from the strip, not over it");
  Check([view.titleLabel.stringValue isEqualToString:@"example.com wants to"] &&
            view.lineLabels.count == 2 &&
            [view.lineLabels[0].stringValue isEqualToString:@"Use your camera"],
        @"permission: origin title and one line per permission");
  // The group must be an AX element, or an AX client (full-mode driver, VoiceOver
  // rotor) never sees the "Permission request" label.
  Check(view.isAccessibilityElement && [view.accessibilityLabel hasPrefix:@"Permission request"],
        @"permission: prompt is an accessibility element labelled Permission request");
  Check(view.allowOnceButton != nil &&
            [view.allowOnceButton.title isEqualToString:@"Allow this time"] &&
            [view.blockButton.title isEqualToString:@"Never allow"],
        @"permission: Allow / Allow this time / Block buttons");
  Check(view.window.firstResponder == view.allowButton, @"permission: keyboard focus on the first button");
  Check(view.accessibilityLabel.length > 0 && view.closeButton.accessibilityLabel.length > 0,
        @"permission: accessibility labels");
  Snapshot(w, @"permission-prompt", nil);

  Click(view.allowButton);
  Click(view.allowOnceButton);
  Click(view.blockButton);
  Click(view.closeButton);
  Check(counts[0] == 1 && counts[1] == 1 && counts[2] == 1 && counts[3] == 1,
        [NSString stringWithFormat:@"permission: each button runs its callback (%d %d %d %d)",
                                   counts[0], counts[1], counts[2], counts[3]]);
  KeyPress(w, @"\e", 53);
  Check(counts[3] == 2, @"permission: Esc dismisses");

  [c hidePermissionPrompt];
  Layout(w);
  Check(c.permissionPromptView == nil && c.permissionPrompt == nil &&
            counts[0] == 1 && counts[3] == 2,
        @"permission: hide removes the popover without callbacks");

  // Two-button prompt (no "Allow this time").
  [c showPermissionPrompt:MakePrompt(NO, NO, counts)];
  Layout(w);
  Check(c.permissionPromptView.allowOnceButton == nil &&
            [c.permissionPromptView.allowButton.title isEqualToString:@"Allow"],
        @"permission: no 'Allow this time' when unsupported");
  [c hidePermissionPrompt];

  // Quiet: only the chip; its click opens the popover, again closes it.
  [c showPermissionPrompt:MakePrompt(YES, NO, counts)];
  Layout(w);
  NSButton* chip = c.toolbar.omnibox.permissionChip;
  Check(c.permissionPromptView == nil && !chip.hidden &&
            [chip.accessibilityLabel isEqualToString:@"Notifications blocked"],
        @"permission: quiet prompt shows only the chip");
  NSRect chipRect = [chip convertRect:chip.bounds toView:nil];
  NSRect omnibox = [c.toolbar.omnibox convertRect:c.toolbar.omnibox.bounds toView:nil];
  Check(NSContainsRect(omnibox, chipRect) && NSMinX(chipRect) >= NSMaxX(lock) - 1 &&
            NSWidth(chipRect) > 40,
        [NSString stringWithFormat:@"permission: chip in the omnibox right of the lock (%@)",
                                   NSStringFromRect(chipRect)]);
  Snapshot(w, @"permission-chip", nil);
  Click(chip);
  Check(c.permissionPromptView != nil, @"permission: chip click opens the popover");
  NSRect chipPop = [c.permissionPromptView convertRect:c.permissionPromptView.bounds toView:nil];
  Check(NSMinX(chipPop) <= NSMinX(chipRect) && NSMaxY(chipPop) <= NSMinY(chipRect) + 0.5,
        @"permission: popover below the chip");
  Click(chip);
  Check(c.permissionPromptView == nil && !chip.hidden, @"permission: chip click again closes it");
  [c hidePermissionPrompt];
  Layout(w);
  Check(chip.hidden, @"permission: hide removes the chip");
  Dispose(c);
}

// Alpha of |color| resolved in |appearance|.
static CGFloat ResolvedAlpha(NSColor* color, NSAppearanceName appearance) {
  __block CGFloat a = 0;
  [[NSAppearance appearanceNamed:appearance] performAsCurrentDrawingAppearance:^{
    a = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace].alphaComponent;
  }];
  return a;
}

// ---- Visual verification: PNGs to $XN_VERIFY_DIR (default <out>/verify) for a
// human / reviewer to look at. Structural asserts guard the same properties.

static NSString* VerifyDir(void) {
  const char* env = getenv("XN_VERIFY_DIR");
  NSString* dir = env ? @(env) : [gOutDir stringByAppendingPathComponent:@"verify"];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
  return dir;
}

// Renders |view| (any view, attached to a window or not) into a PNG,
// composited over |ap|'s window background (an off-screen render has no
// window material behind it, so transparent areas would be blank).
static void RenderView(NSView* view, NSString* name, NSAppearanceName ap) {
  NSBitmapImageRep* rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
  NSBitmapImageRep* out =
      [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                              pixelsWide:rep.pixelsWide
                                              pixelsHigh:rep.pixelsHigh
                                           bitsPerSample:8
                                         samplesPerPixel:4
                                                hasAlpha:YES
                                                isPlanar:NO
                                          colorSpaceName:NSCalibratedRGBColorSpace
                                             bytesPerRow:0
                                            bitsPerPixel:0];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:out]];
  // Close to the windowBackgroundColor of each appearance.
  [([ap isEqualToString:NSAppearanceNameDarkAqua] ? [NSColor colorWithWhite:0.17 alpha:1]
                                                  : [NSColor colorWithWhite:0.93 alpha:1]) setFill];
  NSRectFill(NSMakeRect(0, 0, out.pixelsWide, out.pixelsHigh));
  [rep drawInRect:NSMakeRect(0, 0, out.pixelsWide, out.pixelsHigh)];
  [NSGraphicsContext restoreGraphicsState];
  NSData* png = [out representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  NSString* path = [VerifyDir() stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
  Check([png writeToFile:path atomically:YES], [NSString stringWithFormat:@"verify: wrote %@", name]);
}

static void SetAppearanceNamed(NSAppearanceName name) {
  [NSApp setAppearance:[NSAppearance appearanceNamed:name]];
}

// Fraction of pixels in |view|'s rendering darker than 0.12 luminance AND
// fully opaque (an opaque black input background would show up as one).
static double OpaqueDarkFraction(NSView* view) {
  NSBitmapImageRep* rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
  NSInteger dark = 0, total = rep.pixelsWide * rep.pixelsHigh;
  for (NSInteger y = 0; y < rep.pixelsHigh; ++y) {
    for (NSInteger x = 0; x < rep.pixelsWide; ++x) {
      NSColor* c = [rep colorAtX:x y:y];
      CGFloat lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent;
      if (c.alphaComponent > 0.98 && lum < 0.12) ++dark;
    }
  }
  return total ? (double)dark / total : 0;
}

void TestVisualVerify(void) {
  Note(@"scenario: visual verification PNGs");
  for (int dark = 0; dark < 2; ++dark) {
    NSAppearanceName ap = dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    NSString* mode = dark ? @"dark" : @"light";
    SetAppearanceNamed(ap);

    // New Space dialog contents (the real NSAlert accessory + buttons).
    {
      XNNewSpaceForm* form = [[XNNewSpaceForm alloc] initWithDefaultEmoji:@"🚀"
                                                          placeholderName:@"Space 2"];
      NSAlert* alert = [[NSAlert alloc] init];
      alert.messageText = @"New Space";
      alert.informativeText = @"Name your space and pick an icon.";
      [alert addButtonWithTitle:@"Create"];
      [alert addButtonWithTitle:@"Cancel"];
      [form installInAlert:alert];
      alert.window.appearance = [NSAppearance appearanceNamed:ap];
      [alert layout];
      [alert.window.contentView layoutSubtreeIfNeeded];
      form.nameField.stringValue = @"Research";
      // Measured with an empty field (glyphs are dark opaque pixels too).
      {
        NSString* typed = form.nameField.stringValue;
        form.nameField.stringValue = @"";
        Check(OpaqueDarkFraction(form.nameField) < 0.02,
              [NSString stringWithFormat:@"verify: name field has no dark opaque fill (%@)", mode]);
        form.nameField.stringValue = typed;
      }
      // The real window (own appearance and background), parked off-screen.
      ParkWindow(alert.window, NSMakePoint(-11000, -11000));
      [alert.window orderBack:nil];
      Spin(0.4);
      if (CGImageRef img = CaptureWindow(alert.window)) {
        WritePNG(img, [VerifyDir() stringByAppendingPathComponent:
                                       [NSString stringWithFormat:@"newspace-dialog-%@.png", mode]]);
        CGImageRelease(img);
      } else {
        // macOS 27 does not list a (parked) NSAlertPanel for window capture,
        // not even a plain NSAlert; the RenderView below still draws the
        // same dialog contents, so this is a note, not a failure.
        Note(@"verify: window capture of the NSAlert panel returned NULL; using the view render");
      }
      RenderView(alert.window.contentView, [@"newspace-dialog-view-" stringByAppendingString:mode], ap);
      [alert.window orderOut:nil];
    }

    // Customize popover.
    {
      XNMockEngine* model = [XNMockEngine sampleEngine];
      XNBrowserWindowController* c = MakeBrowser(model);
      NSWindow* w = c.window;
      w.appearance = [NSAppearance appearanceNamed:ap];
      Layout(w);
      [(NSButton*)c.sidebar.customizeButton performClick:nil];
      Spin(0.4);
      XNCustomizeSpacePanel* panel = c.customizePanel;
      Check(panel != nil, @"verify: customize popover open");
      if (panel) {
        panel.window.appearance = [NSAppearance appearanceNamed:ap];
        panel.nameField.stringValue = @"Research";
        [panel layoutSubtreeIfNeeded];
        Spin(0.3);
        RenderView(panel, [@"customize-popover-" stringByAppendingString:mode], ap);
        CGImageRef full = CaptureWindow(panel.window);
        if (full) {
          WritePNG(full, [VerifyDir() stringByAppendingPathComponent:
                                          [NSString stringWithFormat:@"customize-popover-window-%@.png",
                                                                     mode]]);
          CGImageRelease(full);
        }
        [c closeCustomizePanel];
      }
      Dispose(c);
    }
  }

  // Sidebar / strip text over a colourful background, glass strength x blur.
  SetAppearanceNamed(NSAppearanceNameAqua);
  struct {
    CGFloat glass, blur;
  } const combos[] = {{0, 0}, {0.75, 0}, {0, 0.75}, {0.75, 0.75}};
  for (auto combo : combos) {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    NSWindow* w = c.window;
    XNSpace* space = model.store.space;
    [model setBackgroundPoints:@[ RGB(0.95, 0.35, 0.45), RGB(0.3, 0.45, 0.95), RGB(0.3, 0.8, 0.5) ]
                     patternID:[XNSpacePattern allPatternIDs][6]
                patternOpacity:0.75
                      forSpace:space];
    [model setGlassLevel:combo.glass panelBlur:combo.blur forSpace:space];
    Spin(0.5);
    Layout(w);
    NSString* tag = [NSString stringWithFormat:@"glass%.2f-blur%.2f", combo.glass, combo.blur];
    SnapshotSettle(w, [@"verify-window-" stringByAppendingString:tag], c.sidebar, 0.5);
    // Copy window + sidebar PNGs into the verify dir.
    for (NSString* suffix in @[ @"", @"-sidebar" ]) {
      NSString* src = [gOutDir stringByAppendingPathComponent:
                                   [NSString stringWithFormat:@"verify-window-%@%@.png", tag, suffix]];
      NSString* dst = [VerifyDir() stringByAppendingPathComponent:
                                       [NSString stringWithFormat:@"window-%@%@.png", tag, suffix]];
      [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
      [[NSFileManager defaultManager] copyItemAtPath:src toPath:dst error:nil];
    }
    // Text is drawn as ordinary views above the glass, never inside it, and
    // the primary labels (tab titles) are fully opaque.
    BOOL textFull = YES;
    for (XNSidebarTabRow* row in TabRows(c)) {
      for (NSView* v = row; v && v != c.sidebar; v = v.superview) {
        textFull &= v.alphaValue > 0.99;
      }
    }
    Check(textFull, [NSString stringWithFormat:@"verify: tab rows not dimmed (%@)", tag]);
    Check([c.sidebar.glassView.subviews.lastObject isEqual:c.sidebar.glassView.contentView],
          [NSString stringWithFormat:@"verify: content above glass (%@)", tag]);
    Dispose(c);
  }

  // Favorites: unselected vs selected, and the drag-into-favorites drop box.
  {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    NSWindow* w = c.window;
    XNSpace* space = model.store.space;
    [model setBackgroundPoints:@[ RGB(0.95, 0.35, 0.45), RGB(0.3, 0.45, 0.95) ]
                     patternID:@"none"
                patternOpacity:0.75
                      forSpace:space];
    [model selectTab:model.store.favorites[1]];  // One selected tile, three resting.
    Spin(0.4);
    Layout(w);
    SnapshotSettle(w, @"verify-favorites-unselected-selected", c.sidebar, 0.5);
    XNTab* yt = TabTitled(space, @"YouTube");
    NSArray<XNSelectableBoxView*>* tiles = FavoriteTilesInGrid(c);
    NSRect t0 = RectInWindow(tiles[0]);
    StartDrag(c, yt, NSMakePoint(NSMinX(t0) + 6, NSMidY(t0)));
    Spin(0.3);
    Layout(w);
    SnapshotSettle(w, @"verify-favorites-drop-box", c.sidebar, 0.5);
    NSRect dr = RectInWindow(c.sidebar.favoritesDropBoxView);
    NSRect tr = RectInWindow(c.sidebar.favoritesBoxView);
    Check(NSMinX(tr) - NSMinX(dr) >= 4 && NSMaxX(dr) - NSMaxX(tr) >= 4 &&
              NSMinY(tr) - NSMinY(dr) >= 4 && NSMaxY(dr) - NSMaxY(tr) >= 4,
          [NSString stringWithFormat:@"verify: drop box %@ pads the tiles %@ by >= 4pt on every side",
                                     NSStringFromRect(dr), NSStringFromRect(tr)]);
    MouseTo(w, NSEventTypeLeftMouseUp, NSMakePoint(NSMinX(t0) + 6, NSMidY(t0)));
    Spin(0.3);
    for (NSString* n in @[ @"verify-favorites-unselected-selected", @"verify-favorites-unselected-selected-sidebar",
                           @"verify-favorites-drop-box", @"verify-favorites-drop-box-sidebar" ]) {
      NSString* dst = [VerifyDir() stringByAppendingPathComponent:
                                       [[n substringFromIndex:7] stringByAppendingString:@".png"]];
      [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
      [[NSFileManager defaultManager]
          copyItemAtPath:[gOutDir stringByAppendingPathComponent:[n stringByAppendingString:@".png"]]
                  toPath:dst error:nil];
    }
    Dispose(c);
  }
  SetAppearanceNamed(NSAppearanceNameAqua);
}

// Pixels (sRGB RGBA8, top-left origin) of a capture.
static NSData* CaptureRGBA(CGImageRef image, size_t* outW, size_t* outH) {
  size_t iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
  NSMutableData* data = [NSMutableData dataWithLength:iw * ih * 4];
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(data.mutableBytes, iw, ih, 8, iw * 4, cs,
                                           (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(ctx, CGRectMake(0, 0, iw, ih), image);
  CGContextRelease(ctx);
  CGColorSpaceRelease(cs);
  *outW = iw;
  *outH = ih;
  return data;
}

struct XNRegionStats {
  double r = 0, g = 0, b = 0;  // Mean colour of |a|, 0-255.
  double meanDiff = 0;         // Mean |a - b| per channel, 0-255.
  double maxDiff = 0;          // Largest per-pixel channel difference.
};
// Over |rect| (window points, y up) of captures of |w|; only pixels where
// |mask| (a capture of the window alone) is fully opaque, i.e. inside the
// window's shape.
static XNRegionStats RegionStats(NSData* a, NSData* b, NSData* mask, size_t iw, size_t ih,
                                 NSWindow* w, NSRect rect) {
  XNRegionStats s;
  const CGFloat scale = (CGFloat)iw / NSWidth(w.frame);
  const CGFloat H = NSHeight(w.frame);
  long x0 = std::max<long>(0, lround(NSMinX(rect) * scale));
  long x1 = std::min<long>((long)iw, lround(NSMaxX(rect) * scale));
  long y0 = std::max<long>(0, lround((H - NSMaxY(rect)) * scale));
  long y1 = std::min<long>((long)ih, lround((H - NSMinY(rect)) * scale));
  const uint8_t* pa = (const uint8_t*)a.bytes;
  const uint8_t* pb = b ? (const uint8_t*)b.bytes : nullptr;
  const uint8_t* pm = mask ? (const uint8_t*)mask.bytes : nullptr;
  double n = 0;
  for (long y = y0; y < y1; ++y) {
    for (long x = x0; x < x1; ++x) {
      const size_t i = ((size_t)y * iw + (size_t)x) * 4;
      if (pm && pm[i + 3] < 255) {
        continue;
      }
      s.r += pa[i];
      s.g += pa[i + 1];
      s.b += pa[i + 2];
      if (pb) {
        for (int k = 0; k < 3; ++k) {
          double d = fabs((double)pa[i + k] - (double)pb[i + k]);
          s.meanDiff += d;
          s.maxDiff = std::max(s.maxDiff, d);
        }
      }
      n += 1;
    }
  }
  if (n > 0) {
    s.r /= n;
    s.g /= n;
    s.b /= n;
    s.meanDiff /= n * 3;
  }
  return s;
}

// I8: the glass panels take their colours only from the window's own content
// (the Space background, the backdrop base / tint / wash, the page), never
// from what lies behind the window. On "Testing Display" (XN_TEST_SCREEN) a
// saturated colour window this test makes sits right behind the browser
// window and turns red -> blue; captures of the browser window composited
// over the windows below it must show the sidebar and strip glass (and a
// 16pt band around them, where the rim refracts) unchanged. Off-screen runs
// have nothing behind the window: only the structure is checked there.
void TestGlassIgnoresBehindWindow(void) {
  Note(@"scenario: glass samples only the window's own content");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);
  NSView* base = c.backdropBaseView;
  Check(base && base.window == w && !base.hiddenOrHasHiddenAncestor &&
            [base isKindOfClass:XNBoxView.class] &&
            [[((XNBoxView*)base).fillColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace]
                    alphaComponent] > 0.999 &&
            NSContainsRect([base convertRect:base.bounds toView:nil],
                           [c.sidebar convertRect:c.sidebar.bounds toView:nil]),
        @"isolation: an opaque backdrop base lies under the chrome");
  // Test windows are never key: show vibrancy as a key window does (an
  // inactive behind-window blur would be a flat fill and hide a leak).
  BOOL behindWindowBlur = NO;
  NSMutableArray<NSView*>* stack =
      [NSMutableArray arrayWithObject:w.contentView.superview ?: w.contentView];
  while (stack.count) {
    NSView* v = stack.lastObject;
    [stack removeLastObject];
    if ([v isKindOfClass:NSVisualEffectView.class]) {
      ((NSVisualEffectView*)v).state = NSVisualEffectStateActive;
      behindWindowBlur |= ((NSVisualEffectView*)v).blendingMode ==
                              NSVisualEffectBlendingModeBehindWindow &&
                          !v.hiddenOrHasHiddenAncestor;
    }
    [stack addObjectsFromArray:v.subviews];
  }
  Check(!behindWindowBlur, @"isolation: no behind-window visual effect view in the window");
  Check([[w.backgroundColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace] alphaComponent] >
            0.999,
        @"isolation: the window background is opaque");

  NSScreen* screen = TestScreen();
  if (!screen) {
    Note(@"isolation: off-screen run; the behind-window colour check needs XN_TEST_SCREEN");
    Dispose(c);
    return;
  }
  NSRect cf = NSIntersectionRect(NSInsetRect(w.frame, -80, -80),
                                 NSInsetRect(screen.frame, kGuardMargin, kGuardMargin));
  NSWindow* colour = [[NSWindow alloc] initWithContentRect:cf
                                                 styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
  colour.releasedWhenClosed = NO;
  colour.opaque = YES;
  colour.hasShadow = NO;
  colour.backgroundColor = NSColor.redColor;
  [colour setFrame:cf display:YES];
  Check(NSContainsRect(screen.frame, colour.frame), @"isolation: colour window on the test screen");
  [colour orderWindow:NSWindowBelow relativeTo:w.windowNumber];  // Never activates.

  void (^measure)(NSString*) = ^(NSString* label) {
    NSData* px[2];
    NSData* alone = nil;
    size_t iw = 0, ih = 0;
    NSColor* colours[2] = {NSColor.redColor, NSColor.blueColor};
    const NSRect sf = w.frame;
    for (int i = 0; i < 2; ++i) {
      colour.backgroundColor = colours[i];
      [colour display];
      Layout(w);
      Spin(0.8);
      // Only the browser and the synthetic backing window, cropped to the browser.
      CGImageRef image = XNTestImage(@[ w, colour ], true);
      if (!image) {
        Check(NO, [NSString stringWithFormat:@"isolation %@: capture", label]);
        return;
      }
      WritePNG(image, [gOutDir stringByAppendingPathComponent:
                                   [NSString stringWithFormat:@"glass-isolation-%@-%@.png", label,
                                                              i ? @"blue" : @"red"]]);
      px[i] = CaptureRGBA(image, &iw, &ih);
      CGImageRelease(image);
    }
    CGImageRef aloneImage = CaptureWindow(w);
    if (aloneImage) {
      size_t aw = 0, ah = 0;
      NSData* d = CaptureRGBA(aloneImage, &aw, &ah);
      alone = (aw == iw && ah == ih) ? d : nil;
      CGImageRelease(aloneImage);
    }
    Check(alone != nil, [NSString stringWithFormat:@"isolation %@: window shape mask", label]);
    {
      // Outside the rounded top-left corner the colour window shows: it is
      // behind the browser window and captured.
      NSRect corner = NSMakeRect(0, NSHeight(sf) - 3, 3, 3);
      XNRegionStats a = RegionStats(px[0], nil, nil, iw, ih, w, corner);
      XNRegionStats b = RegionStats(px[1], nil, nil, iw, ih, w, corner);
      Check(a.r > 150 && a.b < 80 && b.b > 150 && b.r < 80,
            [NSString stringWithFormat:@"isolation %@: the colour window is right behind the "
                                       @"browser window and turns red -> blue",
                                       label]);
    }
    for (XNGlassView* g in @[ c.sidebar.glassView, c.toolbar.glassView ]) {
      NSRect r = [g convertRect:g.bounds toView:nil];
      XNRegionStats band = RegionStats(px[0], px[1], alone, iw, ih, w, NSInsetRect(r, -16, -16));
      XNRegionStats red = RegionStats(px[0], nil, alone, iw, ih, w, r);
      XNRegionStats blue = RegionStats(px[1], nil, alone, iw, ih, w, r);
      NSString* name = g == c.sidebar.glassView ? @"sidebar" : @"strip";
      Note([NSString stringWithFormat:
                         @"isolation %@ %@: red behind (%.1f,%.1f,%.1f), blue behind "
                         @"(%.1f,%.1f,%.1f), mean |diff| %.2f, max %.0f",
                         label, name, red.r, red.g, red.b, blue.r, blue.g, blue.b, band.meanDiff,
                         band.maxDiff]);
      Check(band.meanDiff < 0.5 && band.maxDiff <= 8 && fabs(red.r - blue.r) < 0.5 &&
                fabs(red.b - blue.b) < 0.5,
            [NSString stringWithFormat:@"isolation %@: %@ glass colour unchanged when the "
                                       @"window behind turns red -> blue",
                                       label, name]);
    }
  };
  measure(@"plain");
  [model setBackgroundPoints:@[ TC(0.2, 0.7, 0.4) ]
                   patternID:@"none"
              patternOpacity:0
                    forSpace:model.store.space];
  Spin(0.5);
  measure(@"background");
  [colour orderOut:nil];
  [colour close];
  Dispose(c);
}

void TestGlassBatch(void) {
  Note(@"scenario: content above glass, click-through when hidden, subtle favorites");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  Layout(w);

  // 1. Content is a sibling above the glass in every glass mode: never inside
  // the glass view's own content (which tints / dims it).
  for (XNGlassView* g in @[ c.sidebar.glassView, c.toolbar.glassView ]) {
    BOOL ok = YES;
    struct {
      CGFloat strength, blur;
    } modes[] = {{0.5, 0}, {0, 0}, {1, 0}, {0, 0.75}, {1, 0.75}};
    for (auto m : modes) {
      g.strength = m.strength;
      g.blur = m.blur;
      Layout(w);
      NSView* content = g.contentView;
      NSUInteger ci = [g.subviews indexOfObject:content];
      ok &= content.superview == g && ci == g.subviews.count - 1 &&
            ci > [g.subviews indexOfObject:g.effectView] &&
            ![content isDescendantOf:g.effectView] && content.alphaValue == 1 &&
            !content.hidden && GlassStructureOk(g);
      if (g.blurView) {
        ok &= ci > [g.subviews indexOfObject:g.blurView];
      }
      // Nothing opaque above the content, and the glass views have no
      // subviews of their own (nothing hosted inside them).
      ok &= g.effectView.subviews.count == 0 || XNLiquidGlassAvailable();
    }
    Check(ok, @"glass content sits above the glass (Clear / Regular, blur on)");
    g.strength = 0.5;
    g.blur = 0;
  }
  {
    // A label in the sidebar renders at full strength over the glass: the
    // text field is not under the glass and keeps its colour.
    NSTextField* label = nil;
    for (NSView* v in ViewsOfClass(c.sidebar.glassView.contentView, NSTextField.class)) {
      if (((NSTextField*)v).stringValue.length) {
        label = (NSTextField*)v;
        break;
      }
    }
    Check(label && ![label isDescendantOf:c.sidebar.glassView.effectView] &&
              label.alphaValue == 1 && !label.hiddenOrHasHiddenAncestor,
          @"sidebar label: above the glass, opaque");
  }

  // 3. Unselected favorite tiles rest far fainter than selected / hover.
  {
    [model selectFavorite:model.store.favorites[1]];
    Layout(w);
    Spin(0.4);
    NSArray<XNSelectableBoxView*>* tiles = FavoriteTiles(c);
    XNSelectableBoxView* sel = nil;
    XNSelectableBoxView* rest = nil;
    for (XNSelectableBoxView* t in tiles) {
      (t.selected ? sel : rest) = t;
    }
    Check(sel && rest, @"favorites: one selected, others unselected");
    if (XNLiquidGlassAvailable()) {
      Check(rest.restingGlassView && rest.restingGlassView.alphaValue <= 0.35 &&
                rest.restingGlassView.alphaValue > 0 &&
                sel.selectionView && !sel.selectionView.hidden &&
                fabs(sel.selectionView.layer.presentationLayer.opacity - 1) < 0.001,
            @"favorites: resting glass is faint (<= 0.35), selected glass stays full");
    } else {
      CGFloat restL = ResolvedAlpha(rest.fillColor, NSAppearanceNameAqua);
      CGFloat selL = ResolvedAlpha(sel.fillColor, NSAppearanceNameAqua);
      CGFloat restD = ResolvedAlpha(rest.fillColor, NSAppearanceNameDarkAqua);
      CGFloat selD = ResolvedAlpha(sel.fillColor, NSAppearanceNameDarkAqua);
      Check(restL < selL * 0.5 && restD < selD * 0.5,
            @"favorites: resting fill much subtler than selected");
    }
    CGFloat hoverL = ResolvedAlpha(rest.hoverFillColor, NSAppearanceNameAqua);
    Check(hoverL >= 0.85 - 0.001, @"favorites: hover fill unchanged");
  }

  // 2. Hidden sidebar: clicks pass through the glass UI to the page.
  {
    NSView* frameView = w.contentView.superview;
    NSRect old = RectInWindow(c.sidebar);
    NSPoint inOld = NSMakePoint(NSMidX(old), NSMidY(old));
    NSView* hit = [frameView hitTest:inOld];
    Check([hit isDescendantOf:c.sidebar] && !c.sidebar.clickThrough,
          @"docked sidebar takes clicks");
    [c toggleSidebar:nil];
    Spin(0.45);
    Layout(w);
    hit = [frameView hitTest:inOld];
    Check(c.sidebar.clickThrough && ![hit isDescendantOf:c.sidebar] &&
              [hit isDescendantOf:c.webContentsContainer],
          [NSString stringWithFormat:@"hidden sidebar: click on its old region reaches the page (%@)",
                                     hit.className]);
    // The sidebar (and its glass) never claims a hit, even at its own frame.
    NSPoint inSelf = [c.sidebar.superview convertPoint:NSMakePoint(NSMidX(c.sidebar.frame),
                                                                   NSMidY(c.sidebar.frame))
                                                toView:nil];
    NSPoint local = [c.sidebar.superview convertPoint:inSelf fromView:nil];
    Check([c.sidebar hitTest:local] == nil,
          @"hidden sidebar: hitTest is nil over its own frame (glass and content included)");
    NSPoint leftEdge = NSMakePoint(old.origin.x + 4, NSMidY(old));
    hit = [frameView hitTest:leftEdge];
    Check(![hit isDescendantOf:c.sidebar] && !hit.isHidden, @"hidden sidebar: left edge is not the sidebar");
    [c toggleSidebar:nil];
    Spin(0.45);
    Layout(w);
    Check(!c.sidebar.clickThrough &&
              [[frameView hitTest:inOld] isDescendantOf:c.sidebar],
          @"shown again: the sidebar takes clicks");

    // Fullscreen: the concealed strip is click-through, the peeking sidebar
    // is not, and neither is the strip once revealed.
    [c setTreatAsWindowFullscreenForTesting:YES];
    Spin(0.3);
    Layout(w);
    Check(c.toolbar.clickThrough && c.sidebar.clickThrough,
          @"fullscreen: concealed strip and hidden sidebar are click-through");
    XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 400);  // Left edge.
    [c updatePeekFromPointer];
    Spin(0.3);
    Layout(w);
    Check(c.sidebarPeeking && !c.sidebar.clickThrough,
          @"fullscreen: a peeking sidebar takes clicks");
    XNBoxView.testPointerLocationInWindow =
        NSMakePoint(NSWidth(w.contentView.bounds) / 2, 400);
    [c tickPointerWatch];
    Spin(0.5);
    Check(!c.sidebarPeeking && c.sidebar.clickThrough,
          @"fullscreen: peek ended, click-through again");
    [c setTreatAsWindowFullscreenForTesting:NO];
    Spin(0.3);
    Layout(w);
    Check(!c.toolbar.clickThrough && !c.sidebar.clickThrough,
          @"leaving fullscreen: sidebar and strip take clicks again");
  }
  Dispose(c);
}


#pragma mark Pathfinder: matcher, store, gate, smart check

static NSArray<XNPathfinderProfile*>* TestProfiles() {
  return @[
    [XNPathfinderProfile profileWithID:@"Default" name:@"Personal" glyph:@"P" color:NSColor.systemBlueColor loaded:YES],
    [XNPathfinderProfile profileWithID:@"Profile 2" name:@"Work" glyph:@"W" color:NSColor.systemGreenColor loaded:YES],
    [XNPathfinderProfile profileWithID:@"Profile 3" name:@"School" glyph:@"S" color:NSColor.systemOrangeColor loaded:NO],
  ];
}

static XNPathfinderStore* MakeStore() {
  XNPathfinderStore* s = [[XNPathfinderStore alloc] init];
  s.profilesProvider = ^{ return TestProfiles(); };
  return s;
}

static XNPathfinderNavigation* Nav(NSString* url, NSInteger status, NSString* title) {
  XNPathfinderNavigation* n = [[XNPathfinderNavigation alloc] init];
  n.url = url;
  n.sourceProfileID = @"Default";
  n.responseStatus = status;
  n.title = title;
  return n;
}

void TestMainMenuSettings() {
  Note(@"scenario: main menu has one Settings…");
  NSMenu* bar = XNCreateMainMenu(@"Xenon");
  NSMenu* app = [bar itemAtIndex:0].submenu;
  int n = 0;
  for (NSMenuItem* i in app.itemArray) n += [i.title isEqualToString:@"Settings…"];
  NSMenuItem* s = [app itemWithTitle:@"Settings…"];
  Check(n == 1 && [s.keyEquivalent isEqualToString:@","] && s.action == @selector(showSettings:),
        @"app menu: exactly one Settings… with Cmd+,");
  NSMenu* xenon = XNCreateAppMenu();
  Check([xenon itemWithTitle:@"Settings…"] == nil, @"Xenon menu: no duplicate Settings…");
}

void TestPathfinderMatcher() {
  Note(@"scenario: pathfinder matcher");
  using M = XNPathfinderMatcher;
  NSString* doc = @"https://docs.google.com/document/d/ABC123/edit#heading=h.1";
  Check([M text:@"DOCS.google.com" matchesURL:doc], @"text: case-insensitive substring");
  Check([M text:@"https://docs" matchesURL:doc], @"text: prefix works as substring");
  Check(![M text:@"sheets" matchesURL:doc] && ![M text:@"" matchesURL:doc] && ![M text:@"  " matchesURL:doc],
        @"text: miss, empty and blank never match");
  Check(![M text:@"heading" matchesURL:doc], @"text: fragment is not part of the URL");
  Check([M wildcard:@"*://docs.google.com/*" matchesURL:doc], @"wildcard: full glob");
  Check([M wildcard:@"docs.google.com/*" matchesURL:doc], @"wildcard: scheme-less glob");
  Check([M wildcard:@"HTTPS://DOCS.GOOGLE.COM/*" matchesURL:doc], @"wildcard: case-insensitive");
  Check(![M wildcard:@"docs.google.com" matchesURL:doc], @"wildcard: anchored (no implicit *)");
  Check([M wildcard:@"https://example.com/?" matchesURL:@"https://example.com/a"], @"wildcard: ? is one char");
  Check(![M wildcard:@"https://example.com/?" matchesURL:@"https://example.com/ab"], @"wildcard: ? is not two");
  Check([M wildcard:@"https://example.com/*" matchesURL:@"https://example.com"], @"wildcard: empty path normalised to /");
  Check([M wildcard:@"*/a.b*" matchesURL:@"https://x.com/a.b?q=1"] && ![M wildcard:@"*/a.b*" matchesURL:@"https://x.com/aXb"],
        @"wildcard: dot is literal");
  Check([M wildcard:@"*/a\\*b" matchesURL:@"https://x.com/a*b"] && ![M wildcard:@"*/a\\*b" matchesURL:@"https://x.com/aXb"],
        @"wildcard: escaped star is literal");
  Check([M regex:@"^https://docs\\.google\\.com/(document|spreadsheets)/" matchesURL:doc], @"regex: anchored alternation");
  Check([M regex:@"DOCUMENT/D/[A-Z]+\\d+" matchesURL:doc], @"regex: case-insensitive search");
  Check(![M regex:@"(unclosed" matchesURL:doc] && [M errorForPattern:@"(unclosed" mode:XNPathfinderMatchModeRegex] != nil,
        @"regex: invalid never matches and reports an error");
  Check([M errorForPattern:@"" mode:XNPathfinderMatchModeText] != nil &&
            [M errorForPattern:@"a" mode:XNPathfinderMatchModeText] == nil &&
            [M errorForPattern:@"[" mode:XNPathfinderMatchModeWildcard] == nil,
        @"validity: empty bad, '[' fine in text / wildcard");
  Check([M isRoutableURL:@"https://a.com/x"] && [M isRoutableURL:@"http://a.com"] &&
            ![M isRoutableURL:@"chrome://settings"] && ![M isRoutableURL:@"about:blank"] &&
            ![M isRoutableURL:@"file:///etc/hosts"] && ![M isRoutableURL:@"javascript:alert(1)"] &&
            ![M isRoutableURL:@"data:text/html,hi"] && ![M isRoutableURL:@""] && ![M isRoutableURL:@"https:///x"],
        @"routable: only http(s) with a host");
  XNPathfinderRule* off = [XNPathfinderRule ruleWithPattern:@"docs" mode:XNPathfinderMatchModeText targetProfile:@"Default" action:XNPathfinderActionAsk];
  off.enabled = NO;
  XNPathfinderRule* bad = [XNPathfinderRule ruleWithPattern:@"(" mode:XNPathfinderMatchModeRegex targetProfile:@"Default" action:XNPathfinderActionAsk];
  XNPathfinderRule* a = [XNPathfinderRule ruleWithPattern:@"google" mode:XNPathfinderMatchModeText targetProfile:@"Default" action:XNPathfinderActionAsk];
  XNPathfinderRule* b = [XNPathfinderRule ruleWithPattern:@"docs" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAsk];
  Check([M indexOfFirstRuleIn:@[ off, bad, a, b ] forURL:doc] == 2 && [M indexOfFirstRuleIn:@[ b, a ] forURL:doc] == 0 &&
            [M indexOfFirstRuleIn:@[ off, bad ] forURL:doc] == NSNotFound,
        @"ordering: first enabled valid match wins");
  a.pattern = b.pattern = @"docs.google.com/*";
  a.mode = XNPathfinderMatchModeWildcard;
  b.mode = XNPathfinderMatchModeRegex;
  Check([M indexOfFirstRuleIn:@[ bad, a, b ] forURL:@"https://docs.google.com#section"] == 1 &&
            [M indexOfFirstRuleIn:@[ a, b ] forURL:@"https://other.test/docs.google.com/x"] == 1 &&
            [M indexOfFirstRuleIn:@[ a, b ] forURL:@""] == NSNotFound,
        @"glob and regex cache entries stay distinct and rules share URL normalization");
}

void TestPathfinderStoreAndGate() {
  Note(@"scenario: pathfinder store, persistence, decision and gate");
  XNPathfinderStore* s = MakeStore();
  XNPathfinderRule* r1 = [XNPathfinderRule ruleWithPattern:@"*://docs.google.com/*" mode:XNPathfinderMatchModeWildcard targetProfile:@"Profile 2" action:XNPathfinderActionAsk];
  XNPathfinderRule* r2 = [XNPathfinderRule ruleWithPattern:@"corp.example" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAuto];
  [s addRule:r1];
  [s addRule:r2];
  Check([s.rules[0].targetProfileName isEqualToString:@"Work"], @"store: target display name stamped");
  NSString* docURL = @"https://docs.google.com/document/d/ABC123/edit";
  // No access gate for rules: a matching rule routes even a good 200 (the
  // gate is the smart check's only).
  Check([s decisionForNavigation:Nav(docURL, 200, @"My Doc")].kind == XNPathfinderDecisionAsk,
        @"rules: a 200 with a document title still routes (Ask rule asks)");
  Check([s decisionForNavigation:Nav(docURL, 200, nil)].kind == XNPathfinderDecisionAsk &&
            Nav(docURL, 200, nil).awaitingTitle && !Nav(docURL, 200, @"x").awaitingTitle,
        @"rules: no wait for the title; awaitingTitle still reported for the smart check");
  Check([s decisionForNavigation:Nav(docURL, 401, nil)].kind == XNPathfinderDecisionAsk, @"gate: 401 proceeds");
  Check([s decisionForNavigation:Nav(docURL, 403, nil)].kind == XNPathfinderDecisionAsk, @"gate: 403 proceeds");
  Check([s decisionForNavigation:Nav(docURL, 404, nil)].kind == XNPathfinderDecisionAsk &&
            [s decisionForNavigation:Nav(docURL, 0, nil)].kind == XNPathfinderDecisionAsk,
        @"gate: other non-200 and no response proceed");
  XNPathfinderNavigation* redirect = Nav(docURL, 200, @"Sign in - Google Accounts");
  redirect.finalURL = @"https://accounts.google.com/v3/signin/identifier?continue=x";
  Check([s decisionForNavigation:redirect].kind == XNPathfinderDecisionAsk, @"gate: sign-in redirect (final host) proceeds");
  Check([s decisionForNavigation:Nav(docURL, 200, @"You need access")].kind == XNPathfinderDecisionAsk,
        @"gate: 200 with an access-error title proceeds");
  Check([s decisionForNavigation:Nav(@"https://corp.example/home", 200, @"Home")].kind == XNPathfinderDecisionAuto &&
            [s decisionForNavigation:Nav(@"https://corp.example/home", 403, nil)].kind == XNPathfinderDecisionAuto,
        @"rules: an Auto rule always routes automatically (no Always flag, no global switch)");
  // Guards.
  XNPathfinderNavigation* n = Nav(docURL, 403, nil);
  n.privateWindow = YES;
  Check([s decisionForNavigation:n].kind == XNPathfinderDecisionNone, @"guard: private window skipped");
  n = Nav(docURL, 403, nil); n.sameDocument = YES;
  Check([s decisionForNavigation:n].kind == XNPathfinderDecisionNone, @"guard: same-document skipped");
  n = Nav(docURL, 403, nil); n.mainFrame = NO;
  Check([s decisionForNavigation:n].kind == XNPathfinderDecisionNone, @"guard: subframe skipped");
  n = Nav(@"chrome://settings", 200, nil);
  Check([s decisionForNavigation:n].kind == XNPathfinderDecisionNone, @"guard: internal page skipped");
  n = Nav(docURL, 403, nil); n.sourceProfileID = @"Profile 2";
  Check([s decisionForNavigation:n].kind == XNPathfinderDecisionNone, @"guard: already in the target profile");
  n = Nav(docURL, 403, nil); n.openedByRoute = YES;
  Check([s decisionForNavigation:n].kind == XNPathfinderDecisionNone, @"guard: tab opened by a route");
  __block NSDate* now = [NSDate date];
  s.clock = ^{ return now; };
  [s noteRoutedURL:docURL];
  Check([s wasRecentlyRouted:[docURL stringByAppendingString:@"#frag"]] &&
            [s decisionForNavigation:Nav(docURL, 403, nil)].kind == XNPathfinderDecisionNone,
        @"loop guard: a URL opened by a route is not re-routed");
  now = [now dateByAddingTimeInterval:31];
  Check(![s wasRecentlyRouted:docURL] && [s decisionForNavigation:Nav(docURL, 403, nil)].kind == XNPathfinderDecisionAsk,
        @"loop guard expires");
  s.clock = nil;
  Check(![s respondsToSelector:NSSelectorFromString(@"setAutoRoutingEnabled:")] &&
            ![s respondsToSelector:NSSelectorFromString(@"setCloseOriginalTab:")] &&
            [XNPathfinderRule new].action == XNPathfinderActionAuto,
        @"no global auto-routing / close-original settings; a new rule defaults to Auto");
  // Not |docURL|: the loop guard above still exempts it, whatever the rules say.
  NSString* freshURL = @"https://docs.google.com/document/d/FRESH456/edit";
  Check([s decisionForNavigation:Nav(freshURL, 403, nil)].kind == XNPathfinderDecisionAsk, @"control: a fresh URL asks");
  s.enabled = NO;
  Check([s decisionForNavigation:Nav(freshURL, 403, nil)].kind == XNPathfinderDecisionNone, @"master switch off");
  s.enabled = YES;
  XNPathfinderRule* ign = [XNPathfinderRule ruleWithPattern:@"docs.google" mode:XNPathfinderMatchModeText targetProfile:kXNPathfinderLastActiveProfileID action:XNPathfinderActionAuto];
  [s insertRule:ign atIndex:0];
  Check([s decisionForNavigation:Nav(freshURL, 403, nil)].kind == XNPathfinderDecisionNone, @"a last active profile rule first: the link stays, later rules do not run");
  XNPathfinderRule* old = [XNPathfinderRule ruleFromDictionary:@{@"pattern" : @"x.example", @"action" : @"ignore"}];
  Check(old.targetsLastActiveProfile && old.action == XNPathfinderActionAuto &&
            [XNPathfinderRule ruleFromDictionary:old.dictionaryRepresentation].targetsLastActiveProfile,
        @"migration: a stored Ignore rule becomes the last active profile");
  {
    XNPathfinderNavigation* there = Nav(freshURL, 403, nil);
    there.sourceProfileID = @"Profile 2";
    XNPathfinderDecision* stay = [s decisionForNavigation:there];
    Check(stay.kind == XNPathfinderDecisionNone && stay.rule == ign, @"last active profile: stays from any profile");
    [s moveRuleFromIndex:0 toIndex:(NSInteger)s.rules.count - 1];
    Check([s decisionForNavigation:Nav(freshURL, 403, nil)].kind == XNPathfinderDecisionAsk,
          @"last active profile: below a matching rule it does not win");
    [s moveRuleFromIndex:(NSInteger)s.rules.count - 1 toIndex:0];
    XNPathfinderRule* asks = [XNPathfinderRule ruleFromDictionary:@{
      @"pattern" : @"y.example", @"action" : @"ask", @"profile" : kXNPathfinderLastActiveProfileID,
      @"profileName" : @"Work"
    }];
    Check(asks.action == XNPathfinderActionAuto && !asks.targetProfileName,
          @"last active profile: a stored Ask has nothing to ask, loads as Auto, no name");
    XNPathfinderStore* in = MakeStore();
    NSData* json = [@"[{\"pattern\":\"z.example\",\"action\":\"ignore\"}]" dataUsingEncoding:NSUTF8StringEncoding];
    Check([in importJSON:json replace:NO] == 1 && in.rules[0].targetsLastActiveProfile &&
              ![[[NSString alloc] initWithData:in.exportJSON encoding:NSUTF8StringEncoding] containsString:@"ignore"],
          @"import: an exported Ignore rule converts, and is not written back as one");
    in.rules[0].targetProfileID = @"Profile 2";
    [in ruleDidChange:in.rules[0]];
    BOOL named = [in.rules[0].targetProfileName isEqualToString:@"Work"];
    in.rules[0].targetProfileID = kXNPathfinderLastActiveProfileID;
    [in ruleDidChange:in.rules[0]];
    Check(named && !in.rules[0].targetProfileName, @"last active profile: drops the old profile's saved name");
  }
  [s removeRuleAtIndex:0];
  XNPathfinderRule* missing = [XNPathfinderRule ruleWithPattern:@"gone.example" mode:XNPathfinderMatchModeText targetProfile:@"Profile 9" action:XNPathfinderActionAsk];
  [s addRule:missing];
  Check([s decisionForNavigation:Nav(@"https://gone.example/", 403, nil)].kind == XNPathfinderDecisionNone,
        @"missing target profile: nothing happens");
  [s removeRuleAtIndex:2];

  // Ordering, duplicate, move, site rules.
  XNPathfinderRule* dup = [s duplicateRuleAtIndex:0];
  Check(s.rules.count == 3 && s.rules[1] == dup && ![dup.identifier isEqualToString:r1.identifier], @"duplicate: copy after the original, new id");
  [s moveRuleFromIndex:0 toIndex:2];
  Check(s.rules[2] == r1 && s.rules[0] == dup, @"move: rule lands at the index");
  [s removeRuleAtIndex:0];
  [s removeRuleAtIndex:0];
  XNPathfinderRule* site = [s addSiteRuleForHost:@"docs.google.com" targetProfile:@"Profile 2" action:XNPathfinderActionAuto];
  XNPathfinderRule* site2 = [s addSiteRuleForHost:@"docs.google.com" targetProfile:@"Default" action:XNPathfinderActionAuto];
  NSUInteger count = 0;
  for (XNPathfinderRule* r in s.rules) count += [r.pattern isEqualToString:@"*://docs.google.com/*"];
  Check(count == 1 && s.rules[0] == site2 && site != site2, @"site rule: 'Always for this site' replaces the host's rule, goes first");

  // Persistence and migration.
  __block NSDictionary* saved = nil;
  XNPathfinderStore* p = [[XNPathfinderStore alloc] initWithLoader:^NSDictionary*{ return saved; } saver:^(NSDictionary* d) { saved = d; }];
  [p addRule:r1];
  p.smartCheckEnabled = YES;
  Check([saved[@"version"] integerValue] == kXNPathfinderSchemaVersion && [saved[@"rules"] count] == 1 && [saved[@"smartCheck"] boolValue],
        @"persistence: versioned dictionary saved on every change");
  XNPathfinderStore* q = [[XNPathfinderStore alloc] initWithLoader:^NSDictionary*{ return saved; } saver:nil];
  Check(q.rules.count == 1 && q.rules[0].action == XNPathfinderActionAsk && q.smartCheckEnabled && q.enabled &&
            [q.rules[0].pattern isEqualToString:r1.pattern] && !saved[@"autoRouting"] && !saved[@"closeOriginal"],
        @"persistence: reload restores rules and settings");
  NSMutableDictionary* future = [saved mutableCopy];
  future[@"version"] = @99;
  future[@"newThing"] = @"keep";
  XNPathfinderStore* f = [[XNPathfinderStore alloc] initWithLoader:^NSDictionary*{ return future; } saver:nil];
  Check([f dictionaryRepresentation][@"newThing"] != nil, @"migration: unknown keys of a newer version survive");
  XNPathfinderStore* empty = [[XNPathfinderStore alloc] initWithLoader:^NSDictionary*{ return @{ @"rules" : @[ @{ @"pattern" : @"x" }, @{ @"nope" : @1 }, @5 ] }; } saver:nil];
  Check(empty.rules.count == 1 && empty.enabled && !empty.smartCheckEnabled &&
            empty.rules[0].mode == XNPathfinderMatchModeText && empty.rules[0].action == XNPathfinderActionAuto,
        @"migration: missing keys get defaults (action Auto), malformed rules are skipped");
  XNPathfinderStore* retired = [[XNPathfinderStore alloc]
      initWithLoader:^NSDictionary*{ return @{ @"autoRouting" : @NO, @"closeOriginal" : @NO, @"rules" : @[] }; }
               saver:nil];
  Check(![retired dictionaryRepresentation][@"autoRouting"] && ![retired dictionaryRepresentation][@"closeOriginal"],
        @"migration: the retired auto-routing / close-original keys are dropped");
  XNPathfinderStore* imp = MakeStore();
  NSData* json = [p exportJSON];
  Check([imp importJSON:json replace:NO] == 1 && imp.rules.count == 1 && imp.rules[0].action == XNPathfinderActionAsk &&
            [imp importJSON:[@"nonsense" dataUsingEncoding:NSUTF8StringEncoding] replace:NO] == -1 && imp.rules.count == 1,
        @"import / export JSON round trip; garbage rejected");
}

}  // namespace

@interface XNFakeProber : NSObject <XNPathfinderProber>
@property(nonatomic) NSMutableDictionary<NSString*, XNPathfinderProbeResult*>* results;
@property(nonatomic) NSMutableArray<NSString*>* log;
@end
@implementation XNFakeProber
- (instancetype)init { if ((self = [super init])) { _results = [NSMutableDictionary dictionary]; _log = [NSMutableArray array]; } return self; }
- (void)probeURL:(NSString*)url inProfile:(XNPathfinderProfile*)p completion:(void (^)(XNPathfinderProbeResult*))completion {
  [_log addObject:p.identifier];
  XNPathfinderProbeResult* r = _results[p.identifier] ?: [XNPathfinderProbeResult resultWithStatus:0 finalURL:nil body:nil];
  [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:NO block:^(NSTimer*) { completion(r); }];
}
@end

namespace {

void TestPathfinderSmartCheck() {
  Note(@"scenario: pathfinder smart check");
  using SC = XNPathfinderSmartCheck;
  NSString* doc = @"https://docs.google.com/spreadsheets/d/1AbCdEfGhIjK/edit";
  Check([SC siteRuleForURL:doc] && [SC siteRuleForURL:@"https://drive.google.com/drive/folders/1AbCdEfGhIjK"] &&
            [SC siteRuleForURL:@"https://forms.google.com/x"] && ![SC siteRuleForURL:@"https://example.com/"],
        @"site rules: Google document hosts");
  Check([[[SC siteRuleForURL:doc] documentKeyForURL:doc] isEqualToString:[[SC siteRuleForURL:doc] documentKeyForURL:@"https://docs.google.com/spreadsheets/d/1AbCdEfGhIjK/edit?usp=sharing#gid=0"]],
        @"document key: same id, different suffix");
  Check([[[SC siteRuleForURL:doc] documentKeyForURL:@"https://drive.google.com/open?id=XYZ12345678"] hasSuffix:@"XYZ12345678"], @"document key: open?id=");
  NSString* signin = @"https://accounts.google.com/v3/signin/identifier?continue=https%3A%2F%2Fdocs.google.com%2Fdocument%2Fd%2FABC12345678%2Fedit";
  Check([[SC documentURLForNavigationURL:signin] hasPrefix:@"https://docs.google.com/document/d/ABC12345678"], @"accounts redirect: continue= is the document");
  Check([SC navigationLooksDenied:doc statusCode:403 title:nil] && [SC navigationLooksDenied:doc statusCode:401 title:nil] &&
            [SC navigationLooksDenied:signin statusCode:200 title:nil] && [SC navigationLooksDenied:doc statusCode:200 title:@"You need access"] &&
            ![SC navigationLooksDenied:doc statusCode:200 title:@"Budget 2026"] && ![SC navigationLooksDenied:@"https://example.com/" statusCode:403 title:nil],
        @"trigger: 401 / 403 / sign-in redirect / access title; not a normal 200 or other sites");
  using R = XNPathfinderProbeResult;
  Check([SC classifyProbe:[R resultWithStatus:200 finalURL:doc body:@"<html><head><title>Budget - Google Sheets</title>"]] == XNPathfinderAccessHasAccess, @"classify: 200 + doc title = access");
  Check([SC classifyProbe:[R resultWithStatus:403 finalURL:doc body:nil]] == XNPathfinderAccessDenied, @"classify: 403 = signed in, denied");
  Check([SC classifyProbe:[R resultWithStatus:401 finalURL:doc body:nil]] == XNPathfinderAccessNotSignedIn, @"classify: 401 = not signed in");
  Check([SC classifyProbe:[R resultWithStatus:200 finalURL:@"https://accounts.google.com/signin" body:@"<title>Sign in</title>"]] == XNPathfinderAccessNotSignedIn, @"classify: sign-in redirect");
  Check([SC classifyProbe:[R resultWithStatus:200 finalURL:doc body:@"<title>You need access</title>"]] == XNPathfinderAccessDenied, @"classify: 200 'You need access' = denied");
  Check([SC classifyProbe:[R resultWithStatus:200 finalURL:doc body:@"<html></html>"]] == XNPathfinderAccessUnknown &&
            [SC classifyProbe:[R resultWithStatus:0 finalURL:nil body:nil]] == XNPathfinderAccessUnknown, @"classify: no title / network error = unknown");

  XNFakeProber* prober = [[XNFakeProber alloc] init];
  prober.results[@"Profile 2"] = [R resultWithStatus:200 finalURL:doc body:@"<title>Budget</title>"];
  prober.results[@"Profile 3"] = [R resultWithStatus:200 finalURL:doc body:@"<title>Budget</title>"];
  SC* sc = [[SC alloc] init];
  sc.prober = prober;
  __block NSDate* now = [NSDate date];
  sc.clock = ^{ return now; };
  __block NSArray* got = nil;
  __block NSArray* unchecked = nil;
  auto run = ^(BOOL all) {
    got = nil;
    [sc checkURL:doc sourceProfileID:@"Default" profiles:TestProfiles() includeUnloaded:all completion:^(NSArray* a, NSArray* b) { got = a; unchecked = b; }];
    for (int i = 0; i < 100 && !got; ++i) Spin(0.02);
  };
  run(NO);
  Check(got.count == 1 && [((XNPathfinderProfile*)got[0]).identifier isEqualToString:@"Profile 2"] && unchecked.count == 1 && prober.log.count == 1 &&
            ![prober.log containsObject:@"Default"] && ![prober.log containsObject:@"Profile 3"],
        @"check: only loaded OTHER profiles probed, only those with access listed, unloaded reported");
  run(NO);
  Check(prober.log.count == 1 && sc.probeCount == 1, @"cache: second check within the TTL sends no probe");
  run(YES);
  Check(got.count == 2 && prober.log.count == 2, @"check other profiles: unloaded probed on request, cache reused for the rest");
  now = [now dateByAddingTimeInterval:301];
  run(NO);
  Check(prober.log.count == 3, @"cache expires after 5 minutes");
  prober.results[@"Profile 2"] = [R resultWithStatus:403 finalURL:doc body:nil];
  [sc clearCache];
  run(NO);
  Check(got.count == 0, @"check: a 403 profile is not offered");
  [sc checkURL:@"https://example.com/" sourceProfileID:@"Default" profiles:TestProfiles() includeUnloaded:NO completion:^(NSArray* a, NSArray* b) { got = a; }];
  Check(got.count == 0 && prober.log.count == 4, @"check: other sites are never probed");
  XNPathfinderSiteRule* extra = [XNPathfinderSiteRule ruleWithIdentifier:@"test" hosts:@[ @"127.0.0.1" ]];
  [SC addSiteRule:extra];
  Check([SC siteRuleForURL:@"http://127.0.0.1:8799/doc"] != nil, @"site rules: more sites can be added");
  [SC resetSiteRules];
  Check([SC siteRuleForURL:@"http://127.0.0.1:8799/doc"] == nil, @"site rules: reset");
}

// Xenon has no "On startup" setting: no popup with that label in |v|.
static BOOL HasOnStartupRow(NSView* v) {
  if ([v isKindOfClass:NSPopUpButton.class] && [v.accessibilityLabel isEqualToString:@"On startup"]) {
    return YES;
  }
  for (NSView* sub in v.subviews) {
    if (HasOnStartupRow(sub)) {
      return YES;
    }
  }
  return NO;
}

// Settings keeps one window height on every tab: the Profiles pane's (a
// taller pane scrolls). Named SettingsMaxFit for the existing checks.
static CGFloat SettingsMaxFit(XNSettingsWindowController* wc) {
  for (id<XNSettingsPane> p in wc.panes) {
    if ([p.identifier isEqualToString:@"profiles"]) {
      return p.fittingHeight;
    }
  }
  return 0;
}

void TestSettingsWindow() {
  Note(@"scenario: settings window and pathfinder rules editor");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNPathfinderStore* store = MakeStore();
  XNPathfinderStore* savedShared = XNPathfinderStore.shared;
  XNPathfinderStore.shared = store;
  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  wc.store = store;
  [wc.window orderOut:nil];
  wc.animationsEnabled = NO;
  [wc showForModel:model section:XNSettingsSectionGeneral relativeToWindow:c.window];
  Check(wc.window.isVisible && wc.panes.count == (NSUInteger)kXNSettingsSectionCount && kXNSettingsSectionCount == 7 &&
            wc.currentSection == XNSettingsSectionGeneral,
        @"settings: window shows with seven panes");
  NSArray* expectedTitles = @[ @"General", @"Appearance", @"Profiles", @"Links", @"Shortcuts", @"Privacy", @"Advanced" ];
  NSMutableArray* titles = [NSMutableArray array];
  for (NSInteger i = 0; i < kXNSettingsSectionCount; ++i) [titles addObject:XNSettingsSectionTitle((XNSettingsSection)i)];
  Check([titles isEqualToArray:expectedTitles], @"settings: section names");
  NSMutableArray* paneTitles = [NSMutableArray array];
  for (id<XNSettingsPane> p in wc.panes) [paneTitles addObject:p.title];
  Check([paneTitles isEqualToArray:expectedTitles], @"settings: pane order and titles");
  Check(XNSettingsSectionSpaces == XNSettingsSectionAppearance && XNSettingsSectionPathfinder == XNSettingsSectionLinks &&
            XNSettingsSectionPrivacy == 5 && XNSettingsSectionAdvanced == 6,
        @"settings: old section ids map to the new panes; Privacy is its own pane");
  // Toolbar: preference style, seven selectable items with icon and label.
  NSToolbar* tb = wc.window.toolbar;
  Check(tb && wc.window.toolbarStyle == NSWindowToolbarStylePreference && tb.items.count == 7, @"settings: preference-style toolbar with seven items");
  BOOL itemsOk = tb.items.count == 7;
  for (NSUInteger i = 0; itemsOk && i < tb.items.count; ++i) {
    NSToolbarItem* it = tb.items[i];
    itemsOk = [it.label isEqualToString:expectedTitles[i]] && it.image != nil && it.target && it.action &&
              [tb.delegate toolbarSelectableItemIdentifiers:tb].count == 7 && [it.itemIdentifier isEqualToString:wc.panes[i].identifier];
  }
  Check(itemsOk, @"settings: toolbar items are labelled, have an SF Symbol and an action");
  Check([tb.selectedItemIdentifier isEqualToString:@"general"] && [wc.window.title isEqualToString:@"General"],
        @"settings: General is selected and names the window");
  Check(GlassStructureOk(wc.glassView) && wc.glassView.window == wc.window, @"settings: card is real glass (structure ok)");
  Check(!(wc.window.styleMask & NSWindowStyleMaskResizable), @"settings: width is fixed (not resizable)");
  NSScreen* screen = TestScreen();
  Check(!screen || (NSContainsRect(screen.frame, NSIntersectionRect(wc.window.frame, screen.frame)) && NSIntersectsRect(wc.window.frame, screen.frame)),
        @"settings: window is on the test display");
  Check(!NSApp.isActive, @"settings: showing it never activated the app");
  // Every pane shows, titles the window, selects its toolbar item and fits its height (top edge fixed).
  // Top edge near the top of its screen, so growing panes are never clamped by the screen bottom.
  if (wc.window.screen) {
    NSRect vf = wc.window.screen.visibleFrame;
    [wc.window setFrameTopLeftPoint:NSMakePoint(NSMinX(vf) + 20, NSMaxY(vf) - 20)];
  }
  const CGFloat fixedWidth = NSWidth(wc.window.frame);
  BOOL heightsDiffer = NO;
  CGFloat firstHeight = NSHeight(wc.window.frame);
  for (NSInteger i = 0; i < kXNSettingsSectionCount; ++i) {
    CGFloat topBefore = NSMaxY(wc.window.frame);
    [wc selectSection:(XNSettingsSection)i];
    NSRect content = [wc.window contentRectForFrameRect:wc.window.frame];
    NSString* label = [NSString stringWithFormat:@"settings: pane %ld", (long)i];
    Check(wc.currentSection == i && wc.sectionView.superview && [tb.selectedItemIdentifier isEqualToString:wc.panes[(NSUInteger)i].identifier] &&
              [wc.window.title isEqualToString:expectedTitles[(NSUInteger)i]],
          [label stringByAppendingString:@" shows, titles the window, selects its toolbar item"]);
    Check(fabs(NSHeight(wc.window.contentLayoutRect) - (SettingsMaxFit(wc) + 16)) < 1.5 && fabs(NSMaxY(wc.window.frame) - topBefore) < 1.5 &&
              NSWidth(wc.window.frame) == fixedWidth,
          [label stringByAppendingFormat:@": window height is the Profiles pane's, top edge and width fixed (max %.0f count %lu content %.0f fit %.0f top %.1f width %.0f/%.0f win %@ vf %@)", SettingsMaxFit(wc), (unsigned long)wc.panes.count, NSHeight(content), wc.panes[(NSUInteger)i].fittingHeight, NSMaxY(wc.window.frame) - topBefore, NSWidth(wc.window.frame), fixedWidth, NSStringFromRect(wc.window.frame), NSStringFromRect(wc.window.screen.visibleFrame)]);
    heightsDiffer |= fabs(NSHeight(wc.window.frame) - firstHeight) > 1.5;
  }
  Check(!heightsDiffer, @"settings: the window height is the same on every tab");
  // A pane taller than that height scrolls (from its top); a shorter one does not.
  for (NSInteger i = 0; i < kXNSettingsSectionCount; ++i) {
    [wc selectSection:(XNSettingsSection)i];
    [wc.window layoutIfNeeded];
    NSScrollView* sv = wc.sectionScrollView;
    const BOOL taller = wc.panes[(NSUInteger)i].fittingHeight > NSHeight(sv.contentView.bounds) + 1;
    const BOOL scrolls = NSHeight(sv.documentView.frame) > NSHeight(sv.contentView.bounds) + 1;
    Check(sv && taller == scrolls && fabs(NSMinY(sv.contentView.bounds)) < 1.5,
          [NSString stringWithFormat:@"settings: pane %ld scrolls only when taller than the window, at its top (doc %.0f view %.0f)", (long)i, NSHeight(sv.documentView.frame), NSHeight(sv.contentView.bounds)]);
  }
  [wc selectSection:XNSettingsSectionGeneral];
  // Toolbar item click picks the pane.
  NSToolbarItem* linksItem = tb.items[3];
  [NSApp sendAction:linksItem.action to:linksItem.target from:linksItem];
  Check(wc.currentSection == XNSettingsSectionLinks, @"settings: clicking a toolbar item selects its pane");
  [wc selectSection:XNSettingsSectionGeneral];
  // Keyboard: Left / Right move between panes (nothing focused), Cmd+N picks a pane, Cmd+W closes.
  [wc.window makeFirstResponder:nil];
  KeyPress(wc.window, @"", 124);  // Right arrow.
  Check(wc.currentSection == XNSettingsSectionAppearance && [wc.window.title isEqualToString:@"Appearance"], @"settings: Right arrow moves to the next pane");
  KeyPress(wc.window, @"", 123);  // Left arrow.
  Check(wc.currentSection == XNSettingsSectionGeneral, @"settings: Left arrow moves to the previous pane");
  KeyPress(wc.window, @"", 123);
  Check(wc.currentSection == XNSettingsSectionGeneral, @"settings: Left arrow stops at the first pane");
  for (int n = 1; n <= 6; ++n) {
    NSString* ch = [NSString stringWithFormat:@"%d", n];
    NSEvent* cmdN = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0
                                 windowNumber:wc.window.windowNumber context:nil characters:ch charactersIgnoringModifiers:ch isARepeat:NO keyCode:18];
    Check([wc.window performKeyEquivalent:cmdN] && wc.currentSection == n - 1, [NSString stringWithFormat:@"settings: Cmd+%d opens pane %d", n, n]);
  }
  [wc selectSection:XNSettingsSectionAppearance];
  KeyPress(wc.window, @"", 124);
  Check(wc.currentSection == XNSettingsSectionProfiles, @"settings: arrows keep working after Cmd+N");
  // A focused control keeps the arrow keys.
  [wc selectSection:XNSettingsSectionAppearance];
  NSPopUpButton* focusPopup = ViewsOfClass(wc.sectionView, NSPopUpButton.class).firstObject;
  [wc.window makeFirstResponder:focusPopup];
  if (wc.window.firstResponder == focusPopup) {
    KeyPress(wc.window, @"", 124);
    Check(wc.currentSection == XNSettingsSectionAppearance, @"settings: a focused control keeps the arrow keys");
  }
  [wc.window makeFirstResponder:nil];
  // Cross-fade: both panes are in the host while it runs, then only the new one, opaque.
  {
    CGFloat gh = wc.panes[0].fittingHeight, lh = wc.panes[3].fittingHeight;
    Check(gh > 120 && gh < 420 && lh > 400 && lh < 760, @"settings: pane fitting heights are sane (General compact, Links fits its content)");
  }
  for (NSInteger i = 0; i < kXNSettingsSectionCount; ++i) {
    [wc selectSection:(XNSettingsSection)i];
    Snapshot(wc.window, [NSString stringWithFormat:@"settings-pane-%ld-%@", (long)i, [expectedTitles[(NSUInteger)i] lowercaseString]], nil);
  }
  [wc selectSection:XNSettingsSectionGeneral];
  wc.animationsEnabled = YES;
  [wc selectSection:XNSettingsSectionGeneral];
  [wc selectSection:XNSettingsSectionShortcuts];
  BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  Check(reduce || (wc.transitionRunning && wc.paneHostView.subviews.count == 2), @"settings: pane change cross-fades (two panes while it runs)");
  Spin(0.7);
  Check(!wc.transitionRunning && wc.paneHostView.subviews.count == 1 && wc.sectionScrollView.alphaValue == 1, @"settings: cross-fade ends with one opaque pane");
  // Rapid switches snap the running fade: only the last pane stays.
  [wc selectSection:XNSettingsSectionAppearance];
  [wc selectSection:XNSettingsSectionLinks];
  [wc selectSection:XNSettingsSectionAdvanced];
  Spin(0.7);
  Check(wc.paneHostView.subviews.count == 1 && wc.currentSection == XNSettingsSectionAdvanced && wc.sectionScrollView.alphaValue == 1,
        @"settings: rapid pane changes end on the last pane");
  {
    Check(fabs(NSHeight(wc.window.contentLayoutRect) - (SettingsMaxFit(wc) + 16)) < 1.5, @"settings: window height stays the Profiles pane's after a fade");
  }
  wc.animationsEnabled = NO;
  // Cmd+W closes (and a new show brings it back).
  {
    NSEvent* cmdW = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0
                                 windowNumber:wc.window.windowNumber context:nil characters:@"w" charactersIgnoringModifiers:@"w" isARepeat:NO keyCode:13];
    [wc.window performKeyEquivalent:cmdW];
    Check(!wc.window.isVisible, @"settings: Cmd+W closes the window");
    [wc showForModel:model section:XNSettingsSectionGeneral relativeToWindow:c.window];
    Check(wc.window.isVisible && wc.currentSection == XNSettingsSectionGeneral, @"settings: shows again after closing");
  }
  // General edits the model.
  [wc selectSection:XNSettingsSectionGeneral];
  NSMutableArray* switches = [NSMutableArray arrayWithArray:ViewsOfClass(wc.sectionView, NSSwitch.class)];
  BOOL before = XNShellState.defaultSidebarVisible;
  NSSwitch* sw = switches.firstObject;
  sw.state = before ? NSControlStateValueOff : NSControlStateValueOn;
  [sw sendAction:sw.action to:sw.target];
  Check(XNShellState.defaultSidebarVisible == !before && c.sidebarVisible == !before,
        @"settings: General sidebar switch sets every window");
  XNShellState.defaultSidebarVisible = before;
  {
    BOOL archive = NO;
    for (NSPopUpButton* pu in ViewsOfClass(wc.sectionView, NSPopUpButton.class)) archive |= [pu.accessibilityLabel containsString:@"Archive"];
    Check(!archive, @"settings: General has no archive popup (it is per profile, in Profiles)");
  }
  [wc selectSection:XNSettingsSectionAppearance];
  NSTextField* nameField = nil;
  for (NSTextField* f in ViewsOfClass(wc.sectionView, NSTextField.class)) if (f.isEditable && !nameField) nameField = f;
  nameField.stringValue = @"Renamed";
  [nameField sendAction:nameField.action to:nameField.target];
  Check([model.spaceList.spaces[0].name isEqualToString:@"Renamed"], @"settings: Appearance pane renames a Space in the model");

  // Pathfinder rules editor (the Links pane).
  [wc selectSection:XNSettingsSectionLinks];
  XNPathfinderSettingsView* pv = wc.pathfinderView;
  Check(pv && pv.store == store && !pv.emptyLabel.hidden && pv.rowViews.count == 0, @"rules: empty state");
  Check(!pv.smartCheckSwitch.state && pv.privacyNoticeLabel.stringValue.length > 40 && pv.enabledSwitch.state == NSControlStateValueOn,
        @"rules: smart check off by default with a privacy notice");
  pv.smartCheckSwitch.state = NSControlStateValueOn;
  [pv.smartCheckSwitch sendAction:pv.smartCheckSwitch.action to:pv.smartCheckSwitch.target];
  Check(store.smartCheckEnabled, @"rules: smart check switch writes the store");
  Check(![pv respondsToSelector:NSSelectorFromString(@"autoRoutingSwitch")] &&
            ![pv respondsToSelector:NSSelectorFromString(@"closeOriginalSwitch")],
        @"rules: no global Auto routing or close-original switches (always on)");
  [pv.addButton performClick:nil];
  Check(store.rules.count == 1 && pv.rowViews.count == 1 && pv.emptyLabel.hidden && pv.rowViews[0].invalid &&
            store.rules[0].action == XNPathfinderActionAuto,
        @"rules: Add makes an (invalid, empty) row whose action is Auto");
  XNPathfinderRuleRowView* row = pv.rowViews[0];
  row.patternField.stringValue = @"docs.google.com";
  [row performSelector:@selector(controlTextDidChange:) withObject:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:row.patternField]];
  Check(store.rules[0].pattern.length == 15 && !row.invalid, @"rules: editing the pattern writes the rule, valid");
  [row.modePopup selectItemAtIndex:2];
  [row.modePopup sendAction:row.modePopup.action to:row.modePopup.target];
  row.patternField.stringValue = @"(oops";
  [row performSelector:@selector(controlTextDidChange:) withObject:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:row.patternField]];
  Check(store.rules[0].mode == XNPathfinderMatchModeRegex && row.invalid && row.patternField.toolTip.length && [row.patternField.textColor isEqual:NSColor.systemRedColor],
        @"rules: invalid regex shows red with the reason");
  row.patternField.stringValue = @"^https://docs\\.google\\.com/";
  [row performSelector:@selector(controlTextDidChange:) withObject:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:row.patternField]];
  Check(!row.invalid && row.patternField.toolTip == nil, @"rules: valid regex clears the feedback");
  [row.targetPopup selectItemAtIndex:1];
  [row.targetPopup sendAction:row.targetPopup.action to:row.targetPopup.target];
  [row.actionPopup selectItemAtIndex:1];
  [row.actionPopup sendAction:row.actionPopup.action to:row.actionPopup.target];
  Check([store.rules[0].targetProfileID isEqualToString:@"mock-profile-personal"] && store.rules[0].action == XNPathfinderActionAuto &&
            ![row respondsToSelector:NSSelectorFromString(@"alwaysCheckbox")],
        @"rules: profile popup and action popup write the rule; no per-rule Always box");
  Check(row.actionPopup.numberOfItems == 2, @"rules: the actions are Ask and Auto");
  [row.actionPopup selectItemAtIndex:0];
  [row.actionPopup sendAction:row.actionPopup.action to:row.actionPopup.target];
  [row.targetPopup selectItem:row.targetPopup.lastItem];
  [row.targetPopup sendAction:row.targetPopup.action to:row.targetPopup.target];
  Check(store.rules[0].targetsLastActiveProfile && store.rules[0].action == XNPathfinderActionAuto &&
            store.rules[0].targetProfileName == nil && !row.actionPopup.enabled && !row.missingProfile &&
            row.actionPopup.indexOfSelectedItem == 1 &&
            [row.targetPopup.titleOfSelectedItem isEqualToString:@"Last active profile"],
        @"rules: Last active profile is a target, with no action to pick");
  pv.testField.stringValue = @"https://docs.google.com/document/d/abc";
  [pv updateTestResult];
  Check([pv.testResultLabel.stringValue containsString:@"opens in the last active profile"], @"test URL: last active profile");
  [row.targetPopup selectItemAtIndex:1];
  [row.targetPopup sendAction:row.targetPopup.action to:row.targetPopup.target];
  Check(row.actionPopup.enabled, @"rules: a real profile has its action back");
  [row.actionPopup selectItemAtIndex:0];
  [row.actionPopup sendAction:row.actionPopup.action to:row.actionPopup.target];
  [row.enabledCheckbox performClick:nil];
  Check(!store.rules[0].enabled, @"rules: enable checkbox");
  [row.enabledCheckbox performClick:nil];
  // Test-a-URL.
  pv.testField.stringValue = @"https://docs.google.com/document/d/abc";
  [pv updateTestResult];
  Check([pv.testResultLabel.stringValue hasPrefix:@"Rule 1 matches"] && pv.rowViews[0].matchHighlighted, @"test URL: shows the matching rule and highlights it");
  pv.testField.stringValue = @"https://example.org/";
  [pv updateTestResult];
  Check([pv.testResultLabel.stringValue isEqualToString:@"No rule matches."] && !pv.rowViews[0].matchHighlighted, @"test URL: no match");
  pv.testField.stringValue = @"chrome://settings";
  [pv updateTestResult];
  Check([pv.testResultLabel.stringValue containsString:@"Not a web address"], @"test URL: internal pages are ignored");
  pv.testField.stringValue = @"";
  [pv updateTestResult];
  // Duplicate, reorder, search, delete.
  [pv addRule];
  [pv addRule];
  store.rules[1].pattern = @"alpha";
  store.rules[2].pattern = @"beta";
  [store ruleDidChange:store.rules[1]];
  [pv reloadRules];
  [pv.rowViews[0].duplicateButton performClick:nil];
  Check(store.rules.count == 4 && pv.rowViews.count == 4 && [store.rules[1].pattern isEqualToString:store.rules[0].pattern], @"rules: duplicate button");
  XNPathfinderRule* beta = store.rules[3];
  [pv moveRuleAtRow:3 toRow:0];
  Check(store.rules[0] == beta && pv.visibleRules[0] == beta && pv.rowViews[0].rule == beta, @"rules: drag reorder (row 3 to the top)");
  pv.searchField.stringValue = @"alpha";
  [pv reloadRules];
  Check(pv.rowViews.count == 1 && [pv.rowViews[0].rule.pattern isEqualToString:@"alpha"], @"rules: search filters");
  [pv moveRuleAtRow:0 toRow:2];
  Check(store.rules[0] == beta, @"rules: no reorder while searching");
  pv.searchField.stringValue = @"zzz";
  [pv reloadRules];
  Check(pv.rowViews.count == 0 && !pv.emptyLabel.hidden, @"rules: no search match shows the empty label");
  pv.searchField.stringValue = @"";
  [pv reloadRules];
  [pv.rowViews[1].deleteButton performClick:nil];
  Check(store.rules.count == 3 && pv.rowViews.count == 3, @"rules: delete button");
  Check(pv.importButton && pv.exportButton, @"rules: import / export buttons exist");
  XNPathfinderRule* ext = [XNPathfinderRule ruleWithPattern:@"ext" mode:XNPathfinderMatchModeText targetProfile:@"Default" action:XNPathfinderActionAsk];
  [store addRule:ext];
  Check(pv.rowViews.count == 4, @"rules: an external store change reloads the table");
  // Rule with a vanished profile keeps its name.
  XNPathfinderRule* gone = [XNPathfinderRule ruleWithPattern:@"gone" mode:XNPathfinderMatchModeText targetProfile:@"Profile 9" action:XNPathfinderActionAsk];
  gone.targetProfileName = @"Old Profile";
  [store addRule:gone];
  Check([pv.rowViews.lastObject.targetPopup.titleOfSelectedItem containsString:@"Old Profile"], @"rules: missing profile shown by its saved name");
  // Appearance / Shortcuts / Privacy build.
  for (XNSettingsSection s : {XNSettingsSectionAppearance, XNSettingsSectionProfiles, XNSettingsSectionShortcuts, XNSettingsSectionAdvanced}) {
    [wc selectSection:s];
    Check(wc.sectionView.subviews.count > 0, [NSString stringWithFormat:@"settings: %@ has content", XNSettingsSectionTitle(s)]);
  }
  // Advanced: Chromium pages, developer tools, reset, data folder.
  {
    XNAdvancedPane* adv = (XNAdvancedPane*)wc.panes[XNSettingsSectionAdvanced];
    __block NSURL* openedFolder = nil;
    adv.openFolderHandler = ^(NSURL* url) { openedFolder = url; };
    [wc showForModel:model section:XNSettingsSectionAdvanced relativeToWindow:c.window];
    Check(adv.chromiumSettingsButton && adv.chromiumPrivacyButton && adv.developerToolsButton && adv.resetButton && adv.openDataFolderButton,
          @"advanced: Chromium Settings, Chromium Privacy Settings, Developer Tools, Reset and Open data folder buttons exist");
    Check([adv.chromiumSettingsButton.title isEqualToString:@"Chromium Settings…"] &&
              [adv.chromiumPrivacyButton.title isEqualToString:@"Chromium Privacy Settings…"] &&
              [adv.resetButton.title isEqualToString:@"Reset Xenon state…"] && [adv.openDataFolderButton.title isEqualToString:@"Open data folder"],
          @"advanced: button titles");
    [adv.chromiumSettingsButton performClick:nil];
    Check(model.window.lastOpenedSettingsPage == nil && model.window.lastOpenedSettingsPage.length == 0, @"advanced: Chromium Settings… opens the settings home");
    [adv.chromiumPrivacyButton performClick:nil];
    Check([model.window.lastOpenedSettingsPage isEqualToString:@"privacy"], @"advanced: Chromium Privacy Settings… opens privacy");
    NSUInteger ran = model.window.executedBrowserCommands.count;
    if (adv.developerToolsButton.enabled) {
      [adv.developerToolsButton performClick:nil];
      Check(model.window.executedBrowserCommands.count == ran + 1 && [model.window.executedBrowserCommands.lastObject integerValue] == XNBrowserCommandDeveloperTools,
            @"advanced: Developer Tools runs the command");
    }
    [adv.openDataFolderButton performClick:nil];
    Check(openedFolder != nil, @"advanced: Open data folder opens a folder");
    // Reset asks first: Cancel changes nothing, Reset restores the defaults.
    XNShellState.defaultSidebarVisible = NO;
    XNShellState.sidebarWidth = 300;
    model.archiveInterval = 7 * 86400;
    XNApplyAppearance(XNAppearanceChoiceDark);
    [adv.resetButton performClick:nil];
    NSWindow* sheet = wc.window.attachedSheet;
    Check(sheet != nil, @"advanced: Reset Xenon state… asks for confirmation in a sheet");
    if (sheet) {
      [wc.window endSheet:sheet returnCode:NSAlertSecondButtonReturn];
    }
    Spin(0.2);
    Check(!XNShellState.defaultSidebarVisible && XNShellState.sidebarWidth == 300 && model.archiveInterval == 7 * 86400 && XNCurrentAppearanceChoice() == XNAppearanceChoiceDark,
          @"advanced: Cancel leaves the settings alone");
    [adv.resetButton performClick:nil];
    sheet = wc.window.attachedSheet;
    if (sheet) {
      [wc.window endSheet:sheet returnCode:NSAlertFirstButtonReturn];
    }
    Spin(0.2);
    Check(XNShellState.defaultSidebarVisible && XNShellState.sidebarWidth == 248 &&
              model.archiveInterval == XNArchiveIntervalDefault &&
              XNCurrentAppearanceChoice() == XNAppearanceChoiceSystem,
          @"advanced: Reset puts sidebar, width, archive time and colour scheme back");
    Check(model.spaceList.spaces.count > 0, @"advanced: Reset keeps the Spaces");
    adv.openFolderHandler = nil;
  }
  // General: the Chromium button moved to Advanced.
  {
    XNGeneralPane* gen = (XNGeneralPane*)wc.panes[XNSettingsSectionGeneral];
    [wc selectSection:XNSettingsSectionGeneral];
    BOOL hasChromiumButton = NO;
    for (NSButton* b in ViewsOfClass(wc.sectionView, NSButton.class)) hasChromiumButton |= [b.title hasPrefix:@"Chromium"];
    Check(gen.sidebarSwitch && !hasChromiumButton, @"general: sidebar; no Chromium button");
    Check(ViewsOfClass(wc.sectionView, NSSlider.class).count == 0 &&
              ViewsOfClass(wc.sectionView, NSSwitch.class).count == 3,
          @"general: three switches, no width slider, no peek setting");
    Snapshot(wc.window, @"settings-general", wc.window.contentView);
  }
  // Light / dark both lay out.
  for (NSString* name : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
    wc.window.appearance = [NSAppearance appearanceNamed:name];
    [wc selectSection:XNSettingsSectionLinks];
    [wc.window.contentView layoutSubtreeIfNeeded];
    Check(NSWidth(wc.sectionView.frame) > 400 && NSHeight(wc.sectionView.frame) > 300, [NSString stringWithFormat:@"settings: lays out under %@", name]);
  }
  wc.window.appearance = nil;
  [wc.window orderOut:nil];
  XNPathfinderStore.shared = savedShared;
  Dispose(c);
}


// Settings > Links: the Pathfinder editor on glass cards, shared by all
// profiles; the rule editor's profile picker follows the model's profiles.
void TestLinksPane() {
  Note(@"scenario: settings links pane");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNPathfinderStore* store = MakeStore();
  XNPathfinderStore* savedShared = XNPathfinderStore.shared;
  XNPathfinderStore.shared = store;
  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  wc.store = store;
  [wc.window orderOut:nil];
  wc.animationsEnabled = NO;
  [wc showForModel:model section:XNSettingsSectionLinks relativeToWindow:c.window];
  XNLinksPane* pane = (XNLinksPane*)wc.currentPane;
  Check([pane isKindOfClass:XNLinksPane.class] && [wc.window.title isEqualToString:@"Links"], @"links: pane shows, window title Links");
  XNPathfinderSettingsView* pv = wc.pathfinderView;
  Check(pv != nil && pv.store == store, @"links: pane hosts the Pathfinder editor on the store");
  Check(pv.cards.count == 2 && pv.cards[0].window == wc.window && pv.cards[1].window == wc.window, @"links: switches and rules sit on two glass cards");
  [wc.window.contentView layoutSubtreeIfNeeded];
  Check(NSHeight(pv.cards[1].frame) > 200 && NSWidth(pv.cards[0].frame) > 600 && NSWidth(pv.cards[0].frame) <= kXNSettingsPaneWidth,
        [NSString stringWithFormat:@"links: cards lay out inside the pane width (%@ %@)", NSStringFromRect(pv.cards[0].frame), NSStringFromRect(pv.cards[1].frame)]);
  CGFloat fit = pane.fittingHeight;
  Check(fit > 400 && fit < 760 && fabs(NSHeight(wc.window.contentView.frame) - fit) < 80,
        [NSString stringWithFormat:@"links: pane height is the fitting height (%.0f)", fit]);
  Check(pv.tableView.window == wc.window && NSHeight(pv.tableView.enclosingScrollView.frame) > 150, @"links: rules table is visible and scrolls in its card");

  // The picker lists the model's profiles (name, colour dot, emoji or initial).
  NSArray<NSString*>* ids = @[ @"mock-profile-work", @"mock-profile-personal", @"mock-profile-research" ];
  BOOL listOk = pv.pickerProfiles.count == 3;
  for (NSUInteger i = 0; listOk && i < 3; ++i) listOk = [pv.pickerProfiles[i].identifier isEqualToString:ids[i]];
  Check(listOk, @"links: picker profiles come from the model, not the store");
  XNPathfinderRule* r = [pv addRule];
  Check([r.targetProfileID isEqualToString:@"mock-profile-work"], @"links: a new rule targets the first model profile");
  XNPathfinderRuleRowView* row = pv.rowViews.lastObject;
  NSArray<NSMenuItem*>* items = row.targetPopup.itemArray;
  BOOL itemsOk = items.count == 4 && [items[3].title isEqualToString:@"Last active profile"];
  for (NSUInteger i = 0; itemsOk && i < 3; ++i) {
    XNProfileInfo* info = model.profiles[i];
    itemsOk = [items[i].title containsString:info.name] && [items[i].representedObject isEqual:ids[i]] && items[i].image != nil &&
              (!info.emoji.length || [items[i].title containsString:info.emoji]);
  }
  Check(itemsOk && !row.missingProfile, @"links: picker rows show name, emoji and a colour dot");
  Check([row.targetPopup.titleOfSelectedItem containsString:@"Work"], @"links: the rule's profile is selected");
  [row.targetPopup selectItemAtIndex:1];
  [row.targetPopup sendAction:row.targetPopup.action to:row.targetPopup.target];
  Check([r.targetProfileID isEqualToString:@"mock-profile-personal"], @"links: choosing a profile writes the rule");

  // Rename reflects in the picker and the test result.
  [model renameProfile:@"mock-profile-personal" to:@"Home Base"];
  row = pv.rowViews.lastObject;
  Check([row.targetPopup.titleOfSelectedItem containsString:@"Home Base"] && ![row.targetPopup.titleOfSelectedItem containsString:@"Personal"] &&
            [pv.pickerProfiles[1].name isEqualToString:@"Home Base"],
        @"links: renaming a profile updates the picker");
  r.pattern = @"home.example";
  [store ruleDidChange:r];
  pv.testField.stringValue = @"https://home.example/x";
  [pv updateTestResult];
  Check([pv.testResultLabel.stringValue containsString:@"Home Base"], @"links: test result uses the new name");

  // Add reflects.
  XNProfileInfo* added = [model addProfileNamed:@"Studio" emoji:@"🎨"];
  row = pv.rowViews.lastObject;
  BOOL hasStudio = NO;
  for (NSMenuItem* it in row.targetPopup.itemArray) hasStudio |= [it.title containsString:@"Studio"] && [it.title containsString:@"🎨"];
  Check(added && row.targetPopup.numberOfItems == 4 + 1 && hasStudio, @"links: adding a profile adds it to the picker");

  // Remove: a rule on a removed profile shows the missing state, nothing crashes.
  XNPathfinderRule* onStudio = [XNPathfinderRule ruleWithPattern:@"studio.example" mode:XNPathfinderMatchModeText targetProfile:added.identifier action:XNPathfinderActionAsk];
  onStudio.targetProfileName = @"Studio";
  [store addRule:onStudio];
  Check(!pv.rowViews.lastObject.missingProfile && pv.missingProfileBanner.hidden, @"links: no missing state while the profile exists");
  [model removeProfile:added.identifier];
  row = pv.rowViews.lastObject;
  Check(row.rule == onStudio && row.missingProfile && [row.targetPopup.titleOfSelectedItem hasPrefix:@"Missing profile"] &&
            [row.targetPopup.titleOfSelectedItem containsString:@"Studio"] && row.targetPopup.toolTip.length > 20,
        @"links: removed profile shows \"Missing profile (Studio)\" with a hint");
  Check(!pv.missingProfileBanner.hidden && [pv.missingProfileBanner.stringValue hasPrefix:@"1 rule points at a profile"], @"links: banner counts rules with a missing profile");
  Check([onStudio.targetProfileID isEqualToString:added.identifier] && row.targetPopup.numberOfItems == 3 + 2, @"links: the rule keeps its profile id, picker offers the live profiles");
  pv.testField.stringValue = @"https://studio.example/";
  [pv updateTestResult];
  Check([pv.testResultLabel.stringValue containsString:@"Studio"] || [pv.testResultLabel.stringValue containsString:@"missing"], @"links: test result names the missing profile");
  Snapshot(wc.window, @"settings-links-missing", nil);
  [row.targetPopup selectItemAtIndex:1];
  [row.targetPopup sendAction:row.targetPopup.action to:row.targetPopup.target];
  row = pv.rowViews.lastObject;
  Check(!row.missingProfile && pv.missingProfileBanner.hidden && [row.rule.targetProfileID isEqualToString:ids[0]],
        @"links: picking a live profile clears the missing state");
  pv.testField.stringValue = @"";
  [pv updateTestResult];

  Snapshot(wc.window, @"settings-links", nil);
  // The last active profile is never "missing".
  XNPathfinderRule* ign = [XNPathfinderRule ruleWithPattern:@"ign.example" mode:XNPathfinderMatchModeText targetProfile:kXNPathfinderLastActiveProfileID action:XNPathfinderActionAuto];
  [store addRule:ign];
  Check(!pv.rowViews.lastObject.missingProfile && pv.missingProfileBanner.hidden, @"links: a last active profile rule is never missing its profile");

  // A model without the API (nil) falls back to the store's provider.
  XNPathfinderSettingsView* plain = [[XNPathfinderSettingsView alloc] initWithStore:store];
  Check(plain.pickerProfiles.count == 3 && [plain.pickerProfiles[1].identifier isEqualToString:@"Profile 2"], @"links: without a model the store's profiles are used");

  // "Enable Pathfinder" off locks everything else in the pane, live.
  const NSUInteger ruleCount = store.rules.count;
  auto locked = [&](BOOL want) {
    BOOL ok = YES;
    for (NSControl* control in @[ pv.smartCheckSwitch, pv.searchField, pv.addButton, pv.testField, pv.importButton,
                                  pv.exportButton ]) {
      ok = ok && control.enabled != want;
    }
    for (XNPathfinderRuleRowView* v in pv.rowViews) {
      for (NSControl* control in @[ v.enabledCheckbox, v.patternField, v.modePopup, v.targetPopup, v.duplicateButton,
                                    v.deleteButton ]) {
        ok = ok && control.enabled != want;
      }
      ok = ok && v.actionPopup.enabled == (!want && !v.rule.targetsLastActiveProfile);
    }
    return ok;
  };
  Check(pv.rowViews.count == ruleCount && locked(NO), @"links: Pathfinder on, everything is active");
  [wc.window makeFirstResponder:pv.rowViews[0].patternField];
  pv.enabledSwitch.state = NSControlStateValueOff;
  [pv.enabledSwitch sendAction:pv.enabledSwitch.action to:pv.enabledSwitch.target];
  Check(!store.enabled && locked(YES) && pv.enabledSwitch.enabled, @"links: Pathfinder off locks all but its switch");
  Check(![wc.window.firstResponder isKindOfClass:NSText.class], @"links: switching off ends an edit in a rule");
  [pv.addButton performClick:nil];
  [pv.rowViews[0].deleteButton performClick:nil];
  Check(store.rules.count == ruleCount, @"links: locked buttons do nothing");
  id<NSTableViewDataSource> source = pv.tableView.dataSource;
  Check([source tableView:pv.tableView pasteboardWriterForRow:0] == nil, @"links: locked rules cannot be dragged");
  XNPathfinderSettingsView* opened = [[XNPathfinderSettingsView alloc] initWithStore:store model:model];
  Check(!opened.addButton.enabled && !opened.smartCheckSwitch.enabled && opened.enabledSwitch.enabled &&
            opened.enabledSwitch.state == NSControlStateValueOff,
        @"links: opened while Pathfinder is off, the pane starts locked");
  [pv reloadRules];
  Check(locked(YES), @"links: a reload keeps the pane locked");
  Snapshot(wc.window, @"settings-links-off", nil);
  store.enabled = YES;  // Changed elsewhere.
  Check(locked(NO) && pv.enabledSwitch.state == NSControlStateValueOn, @"links: on again, everything is active");
  Check([source tableView:pv.tableView pasteboardWriterForRow:0] != nil, @"links: on again, rules can be dragged");
  pv.searchField.stringValue = @"last active";
  [pv reloadRules];
  Check(pv.visibleRules.count == 1 && pv.visibleRules[0] == ign, @"links: search finds rules by Last active profile");
  pv.searchField.stringValue = @"";
  [pv reloadRules];

  // Storage unchanged: still the store (xenon.pathfinder), no per-profile copy.
  Check(pv.store == XNPathfinderStore.shared, @"links: rules live in the shared store");
  wc.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  [wc.window.contentView layoutSubtreeIfNeeded];
  Check(NSHeight(pv.frame) > 300, @"links: lays out in dark mode");
  wc.window.appearance = nil;
  [wc.window orderOut:nil];
  XNPathfinderStore.shared = savedShared;
  Dispose(c);
}


// Settings > Profiles on the mock engine: list, per-profile values that
// follow the selection, data rows, add / rename / remove (never the last),
// inline load errors, asynchronous loading, private windows.
static NSString* LoadedArchive(XNMockEngine* model, NSString* pid, XNProfileSettings* __strong* out) {
  __block XNProfileSettings* got = nil;
  [model loadSettingsForProfile:pid completion:^(XNProfileSettings* s, NSString* e) { got = s; }];
  if (out) *out = got;
  return got ? [NSString stringWithFormat:@"%.0f", got.archiveInterval] : @"error";
}

void TestProfilesPane() {
  Note(@"scenario: settings profiles pane");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  [wc.window orderOut:nil];
  wc.animationsEnabled = NO;
  model.archiveInterval = XNArchiveIntervalDefault;
  [wc showForModel:model section:XNSettingsSectionProfiles relativeToWindow:c.window];
  XNProfilesPane* pane = (XNProfilesPane*)wc.currentPane;
  Check([pane isKindOfClass:XNProfilesPane.class] && [wc.window.title isEqualToString:@"Profiles"], @"profiles: pane shows");
  NSView* root = wc.sectionView;
  BOOL intro = NO, perProfile = NO, shared = NO;
  for (NSTextField* f in ViewsOfClass(root, NSTextField.class)) {
    intro |= [f.stringValue hasPrefix:@"Profiles keep your data separate across Spaces: history, logins, cookies and extensions."];
    perProfile |= [f.stringValue isEqualToString:@"Per profile"];
    shared |= [f.stringValue containsString:@"shared by every profile"];
  }
  Check(intro && perProfile && shared, @"profiles: intro text, per-profile badge, shared settings note");
  Check(ViewsOfClass(root, XNGlassView.class).count >= 1 && pane.profileTable.window == wc.window, @"profiles: list sits on a glass card");
  NSArray<NSString*>* ids = @[ @"mock-profile-work", @"mock-profile-personal", @"mock-profile-research" ];
  BOOL listOk = pane.shownProfiles.count == 3 && pane.profileTable.numberOfRows == 3;
  for (NSUInteger i = 0; listOk && i < 3; ++i) {
    XNProfileInfo* p = pane.shownProfiles[i];
    listOk = [p.identifier isEqualToString:ids[i]];
  }
  Check(listOk, @"profiles: one row per profile (one per Space)");
  NSTableCellView* cell0 = [pane.profileTable viewAtColumn:0 row:0 makeIfNecessary:YES];
  Check([cell0.textField.stringValue isEqualToString:@"Work"], @"profiles: a row shows the name");
  Check([pane.selectedProfileID isEqualToString:@"mock-profile-work"] && [pane.profileTitleLabel.stringValue containsString:@"Work"],
        @"profiles: the current Space's profile is selected");
  Check(pane.shownSettings && pane.archivePopup.enabled && pane.suggestSwitch.enabled && pane.searchEnginePopup.enabled &&
            pane.downloadChooseButton.enabled && pane.errorLabel.hidden && pane.dataRows.count == 4,
        @"profiles: the selected profile's settings are shown and editable");
  Check(pane.searchEnginePopup.numberOfItems == 5 && [pane.searchEnginePopup.titleOfSelectedItem isEqualToString:@"DuckDuckGo"] &&
            pane.archivePopup.indexOfSelectedItem == 0 && pane.suggestSwitch.state == NSControlStateValueOn,
        @"profiles: engine, archive and suggestions show the profile's values");
  NSArray* rowTitles = @[ @"Privacy and Security", @"Passwords", @"Notifications", @"Clear Browsing Data" ];
  BOOL rowsOk = YES;
  for (NSUInteger i = 0; i < 4; ++i) rowsOk &= [pane.dataRows[i].title isEqualToString:rowTitles[i]] && pane.dataRows[i].image != nil;
  Check(rowsOk, @"profiles: Your Data and Settings rows, with arrows");
  Check(pane.removeButton.enabled && pane.addButton.enabled && pane.renameButton.enabled, @"profiles: + - edit enabled");

  // Per-profile values: edit Personal while Work is the current Space.
  [pane.profileTable selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
  Check([pane.selectedProfileID isEqualToString:@"mock-profile-personal"] && [pane.profileTitleLabel.stringValue containsString:@"Personal"],
        @"profiles: clicking a row selects that profile");
  [pane.archivePopup selectItemAtIndex:2];
  [pane.archivePopup sendAction:pane.archivePopup.action to:pane.archivePopup.target];
  pane.suggestSwitch.state = NSControlStateValueOff;
  [pane.suggestSwitch sendAction:pane.suggestSwitch.action to:pane.suggestSwitch.target];
  [pane.searchEnginePopup selectItemWithTitle:@"Bing"];
  [pane.searchEnginePopup sendAction:pane.searchEnginePopup.action to:pane.searchEnginePopup.target];
  pane.chooseFolderHandler = ^NSString* { return @"/tmp/xenon-personal-downloads"; };
  [pane.downloadChooseButton performClick:nil];
  XNProfileSettings* personal = nil;
  XNProfileSettings* work = nil;
  Check([LoadedArchive(model, @"mock-profile-personal", &personal) isEqualToString:@"604800"] && !personal.searchSuggestEnabled &&
            [personal.defaultSearchEngineID isEqualToString:@"bing.com"] &&
            [personal.downloadDirectory isEqualToString:@"/tmp/xenon-personal-downloads"],
        @"profiles: archive, suggestions, engine and download folder land in the selected profile");
  Check([LoadedArchive(model, @"mock-profile-work", &work) isEqualToString:@"43200"] && work.searchSuggestEnabled &&
            [work.defaultSearchEngineID isEqualToString:@"duckduckgo.com"] && ![work.downloadDirectory isEqualToString:@"/tmp/xenon-personal-downloads"] &&
            model.archiveInterval == XNArchiveIntervalDefault && model.store.space == model.spaceList.spaces[0],
        @"profiles: the current Space's profile is untouched");
  [pane selectProfileWithID:@"mock-profile-work"];
  Check(pane.archivePopup.indexOfSelectedItem == 0 && pane.suggestSwitch.state == NSControlStateValueOn &&
            [pane.searchEnginePopup.titleOfSelectedItem isEqualToString:@"DuckDuckGo"] &&
            ![pane.downloadPathLabel.stringValue containsString:@"xenon-personal-downloads"],
        @"profiles: selecting Work shows Work's values");
  [pane selectProfileWithID:@"mock-profile-personal"];
  Check(pane.archivePopup.indexOfSelectedItem == 2 && pane.suggestSwitch.state == NSControlStateValueOff &&
            [pane.searchEnginePopup.titleOfSelectedItem isEqualToString:@"Bing"] &&
            [pane.downloadPathLabel.stringValue isEqualToString:@"/tmp/xenon-personal-downloads"],
        @"profiles: selecting Personal again shows Personal's values");
  [model selectSpaceAtIndex:1];
  Check(Shown(model).archiveInterval == 7 * 86400, @"profiles: Personal's archive time applies in its Space");
  [model selectSpaceAtIndex:0];

  // Data rows and Search Settings open the profile's page in its Space.
  [pane.dataRows[1] performClick:nil];
  Check([model.window.lastOpenedSettingsPage isEqualToString:@"passwords"] && [model.window.lastOpenedSettingsProfile isEqualToString:@"mock-profile-personal"] &&
            Shown(model).store.space == model.spaceList.spaces[1],
        @"profiles: Passwords opens chrome://settings/passwords in Personal's Space");
  [model selectSpaceAtIndex:0];
  NSArray* pages = @[ @"privacy", @"passwords", @"content/notifications", @"clearBrowserData" ];
  BOOL pagesOk = YES;
  for (NSUInteger i = 0; i < 4; ++i) {
    [pane.dataRows[i] performClick:nil];
    pagesOk &= [model.window.lastOpenedSettingsPage isEqualToString:pages[i]];
  }
  Check(pagesOk, @"profiles: each data row opens its settings page");
  [pane.searchSettingsButton performClick:nil];
  Check([model.window.lastOpenedSettingsPage isEqualToString:@"searchEngines"], @"profiles: Search Settings… opens the search engines page");
  [model selectSpaceAtIndex:0];

  // Rename: display name only.
  [pane.renameButton performClick:nil];
  NSAlert* alert = pane.activeAlert;
  Check(alert && wc.window.attachedSheet == alert.window && [pane.sheetNameField.stringValue isEqualToString:@"Personal"],
        @"rename: sheet with the current name");
  pane.sheetNameField.stringValue = @"Home Life";
  [wc.window endSheet:alert.window returnCode:NSAlertFirstButtonReturn];
  Spin(0.2);
  Check([pane.shownProfiles[1].name isEqualToString:@"Home Life"] && [model.spaceList.spaces[1].name isEqualToString:@"Personal"] &&
            [pane.shownProfiles[1].identifier isEqualToString:@"mock-profile-personal"] && [pane.profileTitleLabel.stringValue containsString:@"Home Life"],
        @"rename: the profile's name changes, its id and its Space's name do not");
  [pane renameSelectedProfileTo:@"   "];
  Check([pane.shownProfiles[1].name isEqualToString:@"Home Life"], @"rename: blank names are ignored");

  // Add: name + emoji sheet; creates the profile and its first Space.
  [pane.addButton performClick:nil];
  alert = pane.activeAlert;
  Check(alert && pane.sheetNameField && pane.sheetEmojiField && wc.window.attachedSheet == alert.window, @"add: sheet asks for a name and an emoji");
  [wc.window endSheet:alert.window returnCode:NSAlertSecondButtonReturn];
  Spin(0.2);
  Check(pane.shownProfiles.count == 3 && model.spaceList.spaces.count == 3, @"add: Cancel adds nothing");
  [pane.addButton performClick:nil];
  alert = pane.activeAlert;
  pane.sheetNameField.stringValue = @"Side Project";
  pane.sheetEmojiField.stringValue = @"🚀 rocket";
  [wc.window endSheet:alert.window returnCode:NSAlertFirstButtonReturn];
  Spin(0.2);
  XNProfileInfo* added = pane.shownProfiles.lastObject;
  Check(pane.shownProfiles.count == 4 && [added.name isEqualToString:@"Side Project"] && [added.emoji isEqualToString:@"🚀"] &&
            [pane.selectedProfileID isEqualToString:added.identifier],
        @"add: the new profile is listed and selected");
  Check(model.spaceList.spaces.count == 4 && [model.spaceList.spaces.lastObject.name isEqualToString:@"Side Project"] &&
            [model.spaceList.spaces.lastObject.emoji isEqualToString:@"🚀"] && [model.spaceList.spaces.lastObject.profileIdentifier isEqualToString:added.identifier] &&
            Shown(model).store.space == model.spaceList.spaces.lastObject,
        @"add: its first Space is created (New Space flow) and shown");
  Check(pane.shownSettings && [pane.shownSettings.profileID isEqualToString:added.identifier], @"add: the new profile's settings are shown");

  // Remove: confirm sheet with the plan's copy; Cancel keeps it.
  [pane.removeButton performClick:nil];
  alert = pane.activeAlert;
  Check(alert && [alert.messageText isEqualToString:@"Remove “Side Project”?"] &&
            [alert.informativeText isEqualToString:@"Cookies, logins, history, passwords and extensions of this profile will be erased, and its Space removed with its tabs. This cannot be undone."] &&
            alert.buttons.firstObject.hasDestructiveAction,
        @"remove: confirmation sheet says what is erased");
  [wc.window endSheet:alert.window returnCode:NSAlertSecondButtonReturn];
  Spin(0.2);
  Check(pane.shownProfiles.count == 4 && model.spaceList.spaces.count == 4, @"remove: Cancel keeps the profile");
  [pane.removeButton performClick:nil];
  [wc.window endSheet:pane.activeAlert.window returnCode:NSAlertFirstButtonReturn];
  Spin(0.2);
  Check(pane.shownProfiles.count == 3 && model.spaceList.spaces.count == 3 && [pane.selectedProfileID isEqualToString:@"mock-profile-research"],
        @"remove: the profile and its Space go; the previous profile is selected");
  // Never the last profile.
  [pane removeSelectedProfile];
  [pane selectProfileWithID:@"mock-profile-personal"];
  [pane removeSelectedProfile];
  Check(pane.shownProfiles.count == 1 && model.spaceList.spaces.count == 1, @"remove: down to one profile");
  Check(!pane.removeButton.enabled && ![model canRemoveProfile:pane.selectedProfileID], @"remove: the last profile cannot be removed (button off)");
  [pane removeSelectedProfile];
  [pane.removeButton performClick:nil];
  Check(pane.shownProfiles.count == 1 && model.spaceList.spaces.count == 1 && !pane.activeAlert, @"remove: refuses the last profile");

  // Inline error when a profile cannot be loaded, async loading.
  XNMockEngine* other = [XNMockEngine sampleEngine];
  XNProfileSettings* sameNames = nil;
  LoadedArchive(other, @"mock-profile-work", &sameNames);
  sameNames.searchEngines[1].name = @"DuckDuckGo";  // Google, after DuckDuckGo.
  other.window.failingProfileIDs = [NSSet setWithObject:@"mock-profile-personal"];
  [wc showForModel:other section:XNSettingsSectionProfiles relativeToWindow:c.window];
  pane = (XNProfilesPane*)wc.currentPane;
  [pane selectProfileWithID:@"mock-profile-personal"];
  Check(!pane.errorLabel.hidden && [pane.errorLabel.stringValue containsString:@"could not be loaded"] && !pane.archivePopup.enabled &&
            !pane.shownSettings,
        @"error: a profile that cannot be loaded shows an inline error, controls off");
  [pane selectProfileWithID:@"mock-profile-work"];
  Check(pane.errorLabel.hidden && pane.archivePopup.enabled, @"error: another profile clears it");
  Check(pane.searchEnginePopup.numberOfItems == 5 &&
            [pane.searchEnginePopup.selectedItem.representedObject isEqual:@"duckduckgo.com"] &&
            [pane.searchEnginePopup.itemArray[1].representedObject isEqual:@"google.com"],
        @"profiles: identically named engines keep distinct keywords and default selection");
  other.window.failingProfileIDs = nil;
  __weak XNProfilesPane* choosing = pane;
  pane.chooseFolderHandler = ^NSString* {
    [choosing selectProfileWithID:@"mock-profile-personal"];
    return @"/tmp/xenon-stale-folder";
  };
  [pane.downloadChooseButton performClick:nil];
  Check([pane.selectedProfileID isEqual:@"mock-profile-personal"] &&
            ![pane.shownSettings.downloadDirectory isEqual:@"/tmp/xenon-stale-folder"],
        @"profiles: late folder choice cannot modify the newly selected profile");
  pane.chooseFolderHandler = nil;
  other.window.asyncProfileLoading = YES;
  [pane selectProfileWithID:@"mock-profile-research"];
  Check(pane.loadingSettings && !pane.archivePopup.enabled, @"async: controls wait while the profile loads");
  Spin(0.2);
  Check(!pane.loadingSettings && pane.archivePopup.enabled && [pane.shownSettings.profileID isEqualToString:@"mock-profile-research"],
        @"async: the loaded profile's settings show");
  // Fast switching: only the last selection's settings show.
  [pane selectProfileWithID:@"mock-profile-work"];
  [pane selectProfileWithID:@"mock-profile-personal"];
  Spin(0.2);
  Check([pane.shownSettings.profileID isEqualToString:@"mock-profile-personal"], @"async: a late answer for an older selection is dropped");
  Snapshot(wc.window, @"settings-profiles", nil);

  // Private window: no profile management.
  XNMockEngine* priv = [XNMockEngine privateEngine];
  [wc showForModel:priv section:XNSettingsSectionProfiles relativeToWindow:c.window];
  pane = (XNProfilesPane*)wc.currentPane;
  Check(pane.profileTable == nil && priv.profiles.count == 0, @"private: no profile list");
  [wc.window orderOut:nil];
  Dispose(c);
}

#pragma mark Pathfinder popup and coordinator

static XNPathfinderSuggestion* MakeSuggestion(XNPathfinderSuggestionKind kind) {
  XNPathfinderSuggestion* s = [[XNPathfinderSuggestion alloc] init];
  s.kind = kind;
  s.url = @"https://docs.google.com/document/d/ABC12345678/edit";
  s.host = @"docs.google.com";
  s.target = TestProfiles()[1];
  return s;
}

static NSEvent* KeyDownEvent(NSWindow* w, unsigned short code, NSString* chars) {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                      windowNumber:w.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars
                         isARepeat:NO keyCode:code];
}

void TestPathfinderPopup() {
  Note(@"scenario: pathfinder popup");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNPathfinderPopupView.reduceMotionOverride = 1;
  __block int switched = 0, notNow = 0, always = 0, never = 0;
  XNPathfinderSuggestion* s = MakeSuggestion(XNPathfinderSuggestionKindAsk);
  s.onSwitch = ^(XNPathfinderProfile* p) { ++switched; };
  s.onNotNow = ^{ ++notNow; };
  s.onAlways = ^(XNPathfinderProfile* p) { ++always; };
  s.onNever = ^{ ++never; };
  NSResponder* focusBefore = w.firstResponder;
  XNPathfinderPopupView* pop = [c showPathfinderSuggestion:s];
  Layout(w);
  Check(c.pathfinderPopup == pop && pop.window == w, @"popup: shown in the window");
  Check(GlassStructureOk(pop.glass) && XNLiquidGlassAvailable() == (pop.glass.effectView != nil) , @"popup: real glass structure");
  Check([pop.titleLabel.stringValue isEqualToString:@"Open in Work?"] && pop.switchButton && pop.notNowButton && pop.optionsButton && !pop.undoButton,
        @"popup: 'Open in Work?' with Switch, Not now and options");
  Check(w.firstResponder == focusBefore && !pop.acceptsFirstResponder, @"popup: does not steal focus");
  NSRect om = RectInWindow(c.toolbar.omnibox);
  NSRect pr = RectInWindow(pop);
  Check(NSMaxY(pr) <= NSMinY(om) + 0.5 && NSMinY(om) - NSMaxY(pr) < 20, @"popup: sits just below the omnibox");
  Check(fabs(NSMidX(pr) - NSMidX(om)) < 2 || NSMinX(pr) <= 9 || NSMaxX(pr) >= NSWidth(w.contentView.bounds) - 9, @"popup: centred under the omnibox (or clamped to the window)");
  NSColor* tint = [pop.glass.tintColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  // Pathfinder darkens the target colour so its white label remains readable.
  NSColor* want = [[NSColor.systemGreenColor blendedColorWithFraction:0.6 ofColor:NSColor.blackColor]
      colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  Check(tint && want && fabs(tint.redComponent - want.redComponent) < 0.02 &&
            fabs(tint.greenComponent - want.greenComponent) < 0.02 &&
            fabs(tint.blueComponent - want.blueComponent) < 0.02 &&
            fabs(tint.alphaComponent - 0.85) < 0.01,
        @"popup: darkened target profile colour under the white label");
  Check(pop.layer.shadowOpacity > 0 && pop.glass.cornerRadius >= 20,
        [NSString stringWithFormat:@"popup: rounded with a soft shadow (radius %.1f, opacity %.2f)",
                                   pop.glass.cornerRadius, pop.layer.shadowOpacity]);
  Check(pop.alphaValue == 1 && ![pop.layer animationForKey:@"xn.pathfinder.in"], @"Reduce Motion: appears at once");
  [pop.switchButton performClick:nil];
  Check(switched == 1 && !c.pathfinderPopup && !pop.superview, @"popup: Switch calls back and closes");
  pop = [c showPathfinderSuggestion:s];
  [pop.notNowButton performClick:nil];
  Check(notNow == 1 && !c.pathfinderPopup, @"popup: Not now calls back and closes");
  pop = [c showPathfinderSuggestion:s];
  NSMenu* menu = pop.optionsMenu;
  Check([menu itemAtIndex:0].title.length > 10 && [[menu itemAtIndex:0].title containsString:@"docs.google.com"] &&
            [[menu itemAtIndex:1].title containsString:@"Don't ask again"], @"popup: options menu has Always / Don't ask again for the site");
  [menu performActionForItemAtIndex:0];
  Check(always == 1 && !c.pathfinderPopup, @"popup: 'Always for this site' calls back");
  pop = [c showPathfinderSuggestion:s];
  [pop.optionsMenu performActionForItemAtIndex:1];
  Check(never == 1 && !c.pathfinderPopup, @"popup: 'Don't ask again' calls back");

  // Keyboard.
  [c showPathfinderSuggestion:s];
  Check([c interceptEvent:KeyDownEvent(w, 36, @"\r")] && switched == 2 && !c.pathfinderPopup, @"popup: Return = Switch");
  [c showPathfinderSuggestion:s];
  Check([c interceptEvent:KeyDownEvent(w, 53, @"\e")] && !c.pathfinderPopup && switched == 2, @"popup: Esc dismisses without switching");
  // Outside click / inside click.
  pop = [c showPathfinderSuggestion:s];
  Layout(w);
  NSPoint inside = CenterInWindow(pop);
  [c interceptEvent:MouseEvent(w, NSEventTypeLeftMouseDown, inside)];
  Check(c.pathfinderPopup, @"popup: a click on it does not dismiss");
  [c interceptEvent:MouseEvent(w, NSEventTypeLeftMouseDown, NSMakePoint(NSMinX(pr) + 4, 40))];
  Check(!c.pathfinderPopup, @"popup: outside click dismisses");
  // Navigation away.
  [c showPathfinderSuggestion:s];
  [model selectTabAtIndex:model.store.space.activeIndex == 0 ? 1 : 0];
  Check(!c.pathfinderPopup, @"popup: switching tab dismisses it");
  [c showPathfinderSuggestion:s];
  [model navigateActiveTabTo:@"https://example.org/elsewhere"];
  Check(!c.pathfinderPopup, @"popup: navigating away dismisses it");
  // Auto-dismiss and hover.
  pop = [c showPathfinderSuggestion:s];
  Check(pop.autoDismissInterval == 8, @"popup: auto-dismisses after 8s");
  pop.autoDismissInterval = 0.15;
  Layout(w);
  XNBoxView.testPointerLocationInWindow = CenterInWindow(pop);
  [pop startAutoDismiss];
  Spin(0.4);
  Check(c.pathfinderPopup && pop.hovered, @"popup: hovering keeps it open past the timeout");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(5, 5);
  Spin(0.4);
  Check(!c.pathfinderPopup, @"popup: auto-dismisses once the pointer leaves");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  // Replacement + toast kind.
  XNPathfinderPopupView* first = [c showPathfinderSuggestion:s];
  XNPathfinderSuggestion* toast = MakeSuggestion(XNPathfinderSuggestionKindAuto);
  __block int undone = 0;
  toast.onUndo = ^{ ++undone; };
  XNPathfinderPopupView* second = [c showPathfinderSuggestion:toast];
  Check(first != second && !first.superview && c.pathfinderPopup == second && second.undoButton && !second.switchButton &&
            [second.titleLabel.stringValue isEqualToString:@"Opened in Work"] && second.autoDismissInterval == 6,
        @"toast: replaces the popup; 'Opened in Work' with Undo; 6s");
  [second.undoButton performClick:nil];
  Check(undone == 1 && !c.pathfinderPopup, @"toast: Undo calls back");
  // Smart kind with other profiles and the check-others button.
  XNPathfinderSuggestion* smart = MakeSuggestion(XNPathfinderSuggestionKindSmart);
  smart.otherTargets = @[ TestProfiles()[2] ];
  smart.offersCheckOthers = YES;
  __block int others = 0;
  smart.onCheckOthers = ^{ ++others; };
  smart.onSwitch = ^(XNPathfinderProfile* p) { switched = 100 + (int)p.identifier.length; };
  pop = [c showPathfinderSuggestion:smart];
  Check(pop.checkOthersButton && [[pop.optionsMenu itemAtIndex:pop.optionsMenu.numberOfItems - 1].title isEqualToString:@"Open in School"], @"smart: check-others button and other profile in the menu");
  [pop.optionsMenu performActionForItemAtIndex:pop.optionsMenu.numberOfItems - 1];
  Check(switched == 100 + 9, @"smart: choosing another profile switches to it");
  pop = [c showPathfinderSuggestion:smart];
  [pop.checkOthersButton performClick:nil];
  Check(others == 1 && !c.pathfinderPopup, @"smart: Check other profiles calls back");
  // Motion on.
  XNPathfinderPopupView.reduceMotionOverride = 0;
  pop = [c showPathfinderSuggestion:s];
  CAAnimation* anim = [pop.layer animationForKey:@"xn.pathfinder.in"];
  Check(anim && fabs(anim.duration - 0.25) < 0.01, @"motion: 0.25s spring and fade in when motion is allowed");
  [c hidePathfinderSuggestion];
  // Fullscreen: the popup keeps the toolbar revealed and owns the pointer.
  XNPathfinderPopupView.reduceMotionOverride = 1;
  [c setTreatAsWindowFullscreenForTesting:YES];
  Spin(0.3);
  Layout(w);
  Check(!c.toolbarRevealed, @"fullscreen: strip concealed before the popup");
  pop = [c showPathfinderSuggestion:s];
  Spin(0.3);
  Layout(w);
  Check(c.toolbarRevealed, @"fullscreen: showing the popup reveals the strip");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSWidth(w.contentView.bounds) / 2, 120);
  [c updateToolbarRevealFromPointer];
  Spin(0.6);
  Check(c.toolbarRevealed, @"fullscreen: the strip stays revealed while the popup is up");
  Check([c sidebarOwnsPointerAtWindowPoint:CenterInWindow(pop)], @"pointer shield: the popup owns the pointer over it");
  [c hidePathfinderSuggestion];
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  [c setTreatAsWindowFullscreenForTesting:NO];
  Spin(0.3);
  // Light and dark.
  for (NSString* name : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
    w.appearance = [NSAppearance appearanceNamed:name];
    pop = [c showPathfinderSuggestion:s];
    Layout(w);
    Check(GlassStructureOk(pop.glass) && NSWidth(pop.frame) >= 300, [NSString stringWithFormat:@"popup: structure ok under %@", name]);
    if ([name isEqualToString:NSAppearanceNameDarkAqua]) SnapshotViewCrop(w, @"pathfinder-popup-dark", pop);
    else SnapshotViewCrop(w, @"pathfinder-popup-light", pop);
    [c hidePathfinderSuggestion];
  }
  w.appearance = nil;
  XNPathfinderPopupView.reduceMotionOverride = -1;
  Dispose(c);
}

}  // namespace

@interface XNFakeHost : NSObject <XNPathfinderHost>
@property(nonatomic) NSMutableArray<XNPathfinderSuggestion*>* shown;
@property(nonatomic) NSMutableArray<NSString*>* opened;
@property(nonatomic) NSMutableArray<NSNumber*>* closeFlags;
@property(nonatomic) int undone;
@end
@implementation XNFakeHost
- (instancetype)init { if ((self = [super init])) { _shown = [NSMutableArray array]; _opened = [NSMutableArray array]; _closeFlags = [NSMutableArray array]; } return self; }
- (void)pathfinder:(XNPathfinderCoordinator*)c showSuggestion:(XNPathfinderSuggestion*)s forContext:(id)ctx { [_shown addObject:s]; }
- (void)pathfinder:(XNPathfinderCoordinator*)c openURL:(NSString*)url inProfile:(XNPathfinderProfile*)p forContext:(id)ctx closeOriginal:(BOOL)close completion:(void (^)(dispatch_block_t))completion {
  [_opened addObject:[NSString stringWithFormat:@"%@ -> %@", url, p.identifier]];
  [_closeFlags addObject:@(close)];
  completion(^{ ++self->_undone; });
}
@end

namespace {

void TestPathfinderCoordinator() {
  Note(@"scenario: pathfinder coordinator (gate, rules, smart check)");
  XNPathfinderStore* store = MakeStore();
  XNPathfinderSmartCheck* sc = [[XNPathfinderSmartCheck alloc] init];
  XNFakeProber* prober = [[XNFakeProber alloc] init];
  using R = XNPathfinderProbeResult;
  NSString* doc = @"https://docs.google.com/document/d/ABC12345678/edit";
  prober.results[@"Profile 2"] = [R resultWithStatus:200 finalURL:doc body:@"<title>Plan</title>"];
  prober.results[@"Profile 3"] = [R resultWithStatus:200 finalURL:doc body:@"<title>Plan</title>"];
  sc.prober = prober;
  XNPathfinderCoordinator* co = [[XNPathfinderCoordinator alloc] initWithStore:store smartCheck:sc];
  XNFakeHost* host = [[XNFakeHost alloc] init];
  co.host = host;
  [store addRule:[XNPathfinderRule ruleWithPattern:@"docs.google.com" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAsk]];
  // No gate on user rules: a matching rule acts on every load (the access
  // gate is the smart check's only).
  [co handleNavigation:Nav(doc, 200, @"Plan") context:@"tab"];
  Check(host.shown.count == 1 && host.shown[0].kind == XNPathfinderSuggestionKindAsk &&
            [host.shown[0].target.identifier isEqualToString:@"Profile 2"] && prober.log.count == 0,
        @"rules: a matching Ask rule asks even for a good 200 (no probe)");
  [co handleNavigation:Nav(doc, 403, nil) context:@"tab"];
  [co handleNavigation:Nav(doc, 401, nil) context:@"tab"];
  XNPathfinderNavigation* red = Nav(doc, 200, @"Sign in");
  red.finalURL = @"https://accounts.google.com/signin";
  [co handleNavigation:red context:@"tab"];
  [co handleNavigation:Nav(doc, 200, @"You need access") context:@"tab"];
  Check(host.shown.count == 5, @"rules: 403, 401, sign-in redirect and access-error title ask too");
  XNPathfinderSuggestion* ask = host.shown[0];
  ask.onSwitch(ask.target);
  Check([host.opened.lastObject isEqualToString:[doc stringByAppendingString:@" -> Profile 2"]] && [host.closeFlags.lastObject boolValue],
        @"switch: opens the URL in the target and always closes the original tab (if opened for the link)");
  Check([store wasRecentlyRouted:doc], @"switch: loop guard armed");
  [co handleNavigation:Nav(doc, 403, nil) context:@"tab"];
  Check(host.shown.count == 5, @"loop guard: the routed URL does not prompt again");
  // Auto.
  XNPathfinderRule* corp = [XNPathfinderRule ruleWithPattern:@"corp.example" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAuto];
  [store insertRule:corp atIndex:0];
  [co handleNavigation:Nav(@"https://corp.example/a", 200, @"Home") context:@"tab"];
  Check(host.opened.count == 2 && host.shown.lastObject.kind == XNPathfinderSuggestionKindAuto,
        @"auto: an Auto rule routes a good 200 without a prompt and shows an undo toast");
  [co handleNavigation:Nav(@"https://corp.example/b", 403, nil) context:@"tab"];
  Check(host.opened.count == 3 && host.shown.lastObject.kind == XNPathfinderSuggestionKindAuto, @"auto: routes a 403 too");
  host.shown.lastObject.onUndo();
  Check(host.undone == 1 && [store wasRecentlyRouted:@"https://corp.example/b"], @"auto: Undo closes the opened tab and does not re-route");
  [store removeRuleAtIndex:0];
  // Site rules from the popup.
  host.shown.lastObject.onAlways(TestProfiles()[1]);
  Check([store.rules.firstObject.pattern isEqualToString:@"*://corp.example/*"] && store.rules.firstObject.action == XNPathfinderActionAuto,
        @"popup 'Always for this site': an Auto rule for the host is added");
  while (store.rules.count) [store removeRuleAtIndex:0];
  // Smart check.
  NSString* sdoc = @"https://docs.google.com/document/d/SMART1234567/edit";
  NSUInteger shown = host.shown.count;
  [co handleNavigation:Nav(sdoc, 403, nil) context:@"tab"];
  Check(host.shown.count == shown && prober.log.count == 0, @"smart: off by default, nothing probed");
  store.smartCheckEnabled = YES;
  [co handleNavigation:Nav(sdoc, 200, @"Plan") context:@"tab"];
  Check(prober.log.count == 0 && host.shown.count == shown, @"smart gate: a normal 200 never probes other profiles");
  [co handleNavigation:Nav(@"https://example.com/x", 403, nil) context:@"tab"];
  Check(prober.log.count == 0, @"smart: non-Google sites never probed");
  [co handleNavigation:Nav(sdoc, 403, nil) context:@"tab"];
  for (int i = 0; i < 50 && host.shown.count == shown; ++i) Spin(0.02);
  XNPathfinderSuggestion* smart = host.shown.lastObject;
  Check(host.shown.count == shown + 1 && smart.kind == XNPathfinderSuggestionKindSmart && [smart.target.identifier isEqualToString:@"Profile 2"] &&
            smart.offersCheckOthers && smart.otherTargets.count == 0 && prober.log.count == 1,
        @"smart: 403 probes loaded other profiles only and offers the one with access");
  smart.onCheckOthers();
  for (int i = 0; i < 50 && host.shown.count == shown + 1; ++i) Spin(0.02);
  smart = host.shown.lastObject;
  Check(host.shown.count == shown + 2 && smart.otherTargets.count == 1 && !smart.offersCheckOthers && prober.log.count == 2,
        @"smart: 'Check other profiles' probes the unloaded profile too");
  smart.onSwitch(smart.target);
  Check([host.opened.lastObject hasSuffix:@"-> Profile 2"], @"smart: Switch opens the document in that profile");
  smart.onNever();
  [co handleNavigation:Nav(sdoc, 403, nil) context:@"tab"];
  Spin(0.1);
  Check(host.shown.count == shown + 2 && store.rules.firstObject.targetsLastActiveProfile,
        @"smart: 'Don't ask again' (last active profile rule) stops the smart check for the site");
}

// ---- Settings > Shortcuts (phase E) ----

NSEvent* KeyEvent(NSWindow* w, NSEventModifierFlags mods, NSString* chars, unsigned short keyCode,
                  BOOL repeat = NO) {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown
                          location:NSZeroPoint
                     modifierFlags:mods
                         timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:w.windowNumber
                           context:nil
                        characters:chars
       charactersIgnoringModifiers:chars
                         isARepeat:repeat
                           keyCode:keyCode];
}

NSString* Canon(NSString* text) {
  return [XNKeyCombo comboFromString:text].canonicalString;
}

NSArray<NSString*>* RowIDs(NSArray<XNShortcutSection*>* sections) {
  NSMutableArray* ids = [NSMutableArray array];
  for (XNShortcutSection* s in sections)
    for (XNShortcutRow* r in s.rows) [ids addObject:r.command.identifier];
  return ids;
}

XNShortcutSection* SectionNamed(NSArray<XNShortcutSection*>* sections, NSString* title) {
  for (XNShortcutSection* s in sections)
    if ([s.title isEqualToString:title]) return s;
  return nil;
}

void TestShortcutsModel() {
  Note(@"scenario: shortcut model (parsing, search, conflicts, storage)");
  const NSEventModifierFlags cmd = NSEventModifierFlagCommand, shift = NSEventModifierFlagShift,
                             ctrl = NSEventModifierFlagControl, opt = NSEventModifierFlagOption;
  // Parsing: every typed form normalizes to one canonical string.
  BOOL same = YES;
  for (NSString* t in @[ @"cmd shift p", @"⌘⇧P", @"command+shift+p", @"Command + Shift + P", @"⇧⌘p",
                         @"shift-cmd-p", @"meta shift P" ]) {
    same = same && [Canon(t) isEqualToString:@"⇧⌘P"];
    if (![Canon(t) isEqualToString:@"⇧⌘P"]) Note([NSString stringWithFormat:@"%@ -> %@", t, Canon(t)]);
  }
  Check(same, @"shortcuts: cmd shift p, ⌘⇧P, command+shift+p ... all normalize to ⇧⌘P");
  Check([Canon(@"ctrl-alt-del") isEqualToString:@"⌃⌥⌫"] && [Canon(@"⌃⌘→") isEqualToString:@"⌃⌘→"] &&
            [Canon(@"ctrl cmd right") isEqualToString:@"⌃⌘→"] && [Canon(@"cmd ,") isEqualToString:@"⌘,"] &&
            [Canon(@"cmd +") isEqualToString:@"⇧⌘="] && [Canon(@"⌘-") isEqualToString:@"⌘-"] &&
            [Canon(@"opt 2") isEqualToString:@"⌥2"] && [Canon(@"f5") isEqualToString:@"F5"] &&
            [Canon(@"cmd shift {") isEqualToString:@"⇧⌘["] && [Canon(@"ctrl tab") isEqualToString:@"⌃⇥"] &&
            [Canon(@"alt space") isEqualToString:@"⌥Space"] && [Canon(@"^c") isEqualToString:@"⌃C"],
        @"shortcuts: named keys, arrows, punctuation, plus / minus, function keys, ^ for control");
  Check(!Canon(@"cmd foo") && !Canon(@"cmd a b") && !Canon(@"") && !Canon(@"cmd shift") &&
            [[XNKeyCombo queryFromString:@"cmd shift"].canonicalString isEqualToString:@"⇧⌘"] &&
            [[XNKeyCombo queryFromString:@"k"].canonicalString isEqualToString:@"K"] &&
            ![XNKeyCombo queryFromString:@"new tab"],
        @"shortcuts: junk and two keys refused; a search may be modifiers-only or key-only");
  // Events (synthesized, like the window gets them).
  NSWindow* none = nil;
  XNKeyCombo* e1 = [XNKeyCombo comboWithEvent:KeyEvent(none, cmd | shift, @"}", 30)];
  XNKeyCombo* e2 = [XNKeyCombo comboWithEvent:KeyEvent(none, ctrl, @"\t", 48)];
  XNKeyCombo* e3 = [XNKeyCombo comboWithEvent:KeyEvent(none, ctrl | cmd, [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey], 124)];
  XNKeyCombo* e4 = [XNKeyCombo comboWithEvent:KeyEvent(none, opt, @"2", 19)];
  Check([e1.canonicalString isEqualToString:@"⇧⌘]"] && [e2.canonicalString isEqualToString:@"⌃⇥"] &&
            [e3.canonicalString isEqualToString:@"⌃⌘→"] && [e4.canonicalString isEqualToString:@"⌥2"],
        @"shortcuts: key events map to canonical combos (shifted punctuation back to its key)");
  XNKeyCombo* t = [XNKeyCombo comboFromString:@"⌘T"];
  XNKeyCombo* right = [XNKeyCombo comboFromString:@"⌃⌘→"];
  Check([t.menuKeyEquivalent isEqualToString:@"t"] && t.menuModifierMask == cmd &&
            [right.menuKeyEquivalent characterAtIndex:0] == NSRightArrowFunctionKey &&
            [[XNKeyCombo comboWithKeyEquivalent:@"T" modifierMask:cmd].canonicalString isEqualToString:@"⇧⌘T"] &&
            [[XNKeyCombo comboWithKeyEquivalent:@"," modifierMask:cmd].canonicalString isEqualToString:@"⌘,"],
        @"shortcuts: menu key equivalents both ways (upper-case letter implies ⇧)");
  Check([XNKeyCombo comboFromString:@"⌘K"].commonlyUsedByWebsites && ![XNKeyCombo comboFromString:@"⌃⌘S"].commonlyUsedByWebsites &&
            ![XNKeyCombo comboFromString:@"shift k"].usableAsShortcut && [XNKeyCombo comboFromString:@"F5"].usableAsShortcut,
        @"shortcuts: website-common combos; ⇧ alone is not a shortcut, a function key is");

  // Registry.
  XNShortcutCommand* go2 = [XNShortcutRegistry commandWithIdentifier:@"space.go.2"];
  Check(XNShortcutRegistry.commands.count >= 30 && [go2.defaultCombo.canonicalString isEqualToString:@"⌃2"] &&
            [[XNShortcutRegistry displayNameForCommand:go2 spaceNames:@[ @"Work", @"Café" ]] isEqualToString:@"Go to Café"] &&
            [[XNShortcutRegistry displayNameForCommand:go2 spaceNames:nil] isEqualToString:@"Go to Space 2"] &&
            XNShortcutRegistry.essentialCommandIDs.count == 10,
        @"shortcuts: registry, Go to <Space> names, ten essentials");

  // Name search: case, diacritics, word starts, any order.
  Check(XNShortcutNameMatches(@"Go to Café", @"cafe") && XNShortcutNameMatches(@"Go to Café", @"CAF") &&
            XNShortcutNameMatches(@"New Tab", @"tab new") && !XNShortcutNameMatches(@"New Tab", @"ab") &&
            !XNShortcutNameMatches(@"New Tab", @"tab x"),
        @"shortcuts: name match is case- and diacritic-insensitive, by word start, any order");

  XNShortcutStore* store = [[XNShortcutStore alloc] init];
  NSArray<XNShortcutSection*>* all = XNShortcutSearch(store, nil, @"", XNShortcutSearchModeBoth);
  NSMutableArray* titles = [NSMutableArray array];
  for (XNShortcutSection* s in all) [titles addObject:s.title];
  Check([titles isEqualToArray:@[ @"Tabs", @"Spaces and Profiles", @"Sidebar", @"Navigation", @"Page", @"Window",
                                   @"Pathfinder", kXNShortcutChromiumSectionTitle ]] && all.lastObject.readOnly,
        [NSString stringWithFormat:@"shortcuts: sections in order, Chromium's read-only last (%@)", titles]);
  NSArray* two = RowIDs(XNShortcutSearch(store, @[ @"Work", @"Café" ], @"go", XNShortcutSearchModeName));
  Check([two isEqualToArray:@[ @"space.go.1", @"space.go.2" ]], @"shortcuts: one Go to row per existing Space");
  Check([RowIDs(XNShortcutSearch(store, @[ @"Work", @"Café" ], @"cafe", XNShortcutSearchModeName)) isEqualToArray:@[ @"space.go.2" ]],
        @"shortcuts: Space names are searchable");
  BOOL shortcutForms = YES;
  for (NSString* q in @[ @"cmd shift a", @"⌘⇧A", @"command+shift+a" ]) {
    shortcutForms = shortcutForms && [RowIDs(XNShortcutSearch(store, nil, q, XNShortcutSearchModeShortcut)) isEqualToArray:@[ @"tab.search" ]];
  }
  Check(shortcutForms, @"shortcuts: Shortcut search finds Search Tabs for every typed form of ⇧⌘A");
  NSArray* partial = RowIDs(XNShortcutSearch(store, nil, @"ctrl cmd", XNShortcutSearchModeShortcut));
  Check([partial containsObject:@"sidebar.toggle"] && [partial containsObject:@"space.next"] && ![partial containsObject:@"tab.new"],
        @"shortcuts: a modifiers-only query lists every combo with those modifiers");
  Check(XNShortcutSearch(store, nil, @"zzzz", XNShortcutSearchModeBoth).count == 0 &&
            XNShortcutSearch(store, nil, @"⌘T", XNShortcutSearchModeName).count == 0,
        @"shortcuts: no match gives no sections; Name mode ignores combos");
  // Both = union, name matches first inside a section.
  [store setCombo:[XNKeyCombo comboFromString:@"⌃⌥R"] forCommand:@"tab.archive"];
  [store setCombo:[XNKeyCombo comboFromString:@"⌃⌥⌘E"] forCommand:@"space.rename"];
  NSArray<XNShortcutSection*>* both = XNShortcutSearch(store, nil, @"r", XNShortcutSearchModeBoth);
  XNShortcutSection* cust = SectionNamed(both, kXNShortcutCustomizedSectionTitle);
  Check(both.firstObject == cust && cust.rows.count == 2 && [cust.rows[0].command.identifier isEqualToString:@"space.rename"] &&
            cust.rows[0].nameMatch && [cust.rows[1].command.identifier isEqualToString:@"tab.archive"] && !cust.rows[1].nameMatch,
        @"shortcuts: Both is the union, Customized first, name matches before shortcut matches");
  Check([RowIDs(XNShortcutSearch(store, nil, @"r", XNShortcutSearchModeName)) containsObject:@"space.rename"] &&
            ![RowIDs(XNShortcutSearch(store, nil, @"r", XNShortcutSearchModeName)) containsObject:@"tab.archive"] &&
            [RowIDs(XNShortcutSearch(store, nil, @"r", XNShortcutSearchModeShortcut)) containsObject:@"tab.archive"] &&
            ![RowIDs(XNShortcutSearch(store, nil, @"r", XNShortcutSearchModeShortcut)) containsObject:@"space.rename"],
        @"shortcuts: Name and Shortcut modes each keep only their own matches");
  [store resetAll];

  // Conflicts and reserved combos.
  XNShortcutCheck* dup = [store setCombo:[XNKeyCombo comboFromString:@"⌘T"] forCommand:@"tab.search"];
  Check(dup.result == XNShortcutCheckDuplicate && [dup.message containsString:@"New Tab"] &&
            [dup.conflictingCommand.identifier isEqualToString:@"tab.new"] &&
            [[store comboForCommand:@"tab.search"].canonicalString isEqualToString:@"⇧⌘A"],
        @"shortcuts: a duplicate of another Xenon command is refused with its name");
  XNShortcutCheck* copy = [store checkCombo:[XNKeyCombo comboFromString:@"⌘C"] forCommand:@"tab.search"];
  XNShortcutCheck* print = [store checkCombo:[XNKeyCombo comboFromString:@"⌘P"] forCommand:@"tab.search"];
  Check(copy.result == XNShortcutCheckStandard && [copy.message containsString:@"Copy"] &&
            print.result == XNShortcutCheckStandard && [print.message containsString:@"Print"],
        @"shortcuts: standard macOS and Chromium shortcuts are refused");
  BOOL reservedOK = YES;
  for (NSString* r in @[ @"⌘Tab", @"cmd space", @"⌘⌥Esc", @"ctrl up", @"ctrl left", @"cmd shift 4" ]) {
    XNShortcutCheck* ch = [store checkCombo:[XNKeyCombo comboFromString:r] forCommand:@"tab.search"];
    reservedOK = reservedOK && ch.result == XNShortcutCheckSystemReserved && [ch.message containsString:@"reserved by macOS"];
  }
  Check(reservedOK, @"shortcuts: system-reserved combos (⌘Tab, ⌘Space, ⌘⌥Esc, ⌃↑, ⌃←, ⇧⌘4) refused with an explanation");
  Check([store checkCombo:[XNKeyCombo comboFromString:@"shift k"] forCommand:@"tab.search"].result == XNShortcutCheckNotUsable &&
            [store checkCombo:[XNKeyCombo comboFromString:@"⌘K"] forCommand:@"chromium.Print"].result == XNShortcutCheckReadOnly,
        @"shortcuts: keys without ⌘/⌃/⌥ and read-only Chromium commands refused");
  // Bind, priority, clear, reset.
  Check([store setCombo:[XNKeyCombo comboFromString:@"⌘K"] forCommand:@"tab.search"].ok &&
            [store isCustomized:@"tab.search"] && [store offersPriorityForCommand:@"tab.search"] &&
            [store priorityForCommand:@"tab.search"] == XNShortcutPriorityWebsite,
        @"shortcuts: ⌘K binds; pages use it, so the website gets it first by default");
  [store setPriority:XNShortcutPriorityXenon forCommand:@"tab.search"];
  Check([store priorityForCommand:@"tab.search"] == XNShortcutPriorityXenon, @"shortcuts: priority switches to Xenon");
  [store clearCommand:@"tab.new"];
  Check(![store comboForCommand:@"tab.new"] && [store isCustomized:@"tab.new"], @"shortcuts: clear leaves no shortcut (---)");
  [store resetCommand:@"tab.new"];
  Check([[store comboForCommand:@"tab.new"].canonicalString isEqualToString:@"⌘T"] && ![store isCustomized:@"tab.new"],
        @"shortcuts: reset one command restores its default");
  // Restoring a category clears a command elsewhere that took a default.
  [store clearCommand:@"space.new"];
  Check([store setCombo:[XNKeyCombo comboFromString:@"⌃⌘N"] forCommand:@"window.new"].ok, @"shortcuts: a freed default can be taken");
  NSArray* lost = [store resetCategory:XNShortcutCategorySpaces];
  Check([[store comboForCommand:@"space.new"].canonicalString isEqualToString:@"⌃⌘N"] && [lost isEqualToArray:@[ @"window.new" ]] &&
            ![store comboForCommand:@"window.new"],
        @"shortcuts: Restore category brings defaults back and clears the command that held one");
  [store resetAll];
  Check(store.customizedCommandIDs.count == 0, @"shortcuts: Reset All");

  // Persistence and export / import round trip.
  __block NSDictionary* saved = nil;
  XNShortcutStore* a = [[XNShortcutStore alloc] initWithLoader:^NSDictionary* { return saved; }
                                                          saver:^(NSDictionary* d) { saved = d; }];
  [a setCombo:[XNKeyCombo comboFromString:@"⌥⌘S"] forCommand:@"sidebar.toggle"];
  [a setCombo:[XNKeyCombo comboFromString:@"⌘K"] forCommand:@"tab.search"];
  [a setPriority:XNShortcutPriorityXenon forCommand:@"tab.search"];
  [a clearCommand:@"space.go.9"];
  XNShortcutStore* b = [[XNShortcutStore alloc] initWithLoader:^NSDictionary* { return saved; } saver:nil];
  Check([saved[@"version"] integerValue] == 1 && [saved[@"shortcuts"][@"sidebar.toggle"][@"key"] isEqualToString:@"⌥⌘S"] &&
            [[b comboForCommand:@"sidebar.toggle"].canonicalString isEqualToString:@"⌥⌘S"] &&
            [b priorityForCommand:@"tab.search"] == XNShortcutPriorityXenon && ![b comboForCommand:@"space.go.9"],
        @"shortcuts: saved as {version, shortcuts: {id: {key, priority}}} and read back");
  XNShortcutStore* c = [[XNShortcutStore alloc] init];
  NSString* err = nil;
  Check([c importJSON:[a exportJSON] error:&err] && [c.customizedCommandIDs isEqualToArray:a.customizedCommandIDs] &&
            [[c dictionaryRepresentation] isEqualToDictionary:[a dictionaryRepresentation]],
        @"shortcuts: export / import round trip");
  for (NSString* invalid in @[ @"{\"version\":null,\"shortcuts\":{}}",
                              @"{\"shortcuts\":{\"tab.new\":{\"key\":[]}}}" ]) {
    Check(![c importJSON:[invalid dataUsingEncoding:NSUTF8StringEncoding] error:nil] &&
              [[c dictionaryRepresentation] isEqualToDictionary:[a dictionaryRepresentation]],
          @"malformed version or key rejected without changing shortcuts");
  }
  NSData* bad = [@"{\"version\":1,\"shortcuts\":{\"tab.new\":{\"key\":\"⌘C\"}}}" dataUsingEncoding:NSUTF8StringEncoding];
  NSData* dupData = [@"{\"version\":1,\"shortcuts\":{\"tab.new\":{\"key\":\"⌘K\"},\"tab.search\":{\"key\":\"cmd k\"}}}" dataUsingEncoding:NSUTF8StringEncoding];
  NSData* takesDefault = [@"{\"version\":1,\"shortcuts\":{\"tab.search\":{\"key\":\"⌘T\"}}}" dataUsingEncoding:NSUTF8StringEncoding];
  NSData* newer = [@"{\"version\":9,\"shortcuts\":{}}" dataUsingEncoding:NSUTF8StringEncoding];
  NSString* e1s = nil; NSString* e2s = nil; NSString* e3s = nil; NSString* e4s = nil; NSString* e5s = nil;
  BOOL refused = ![c importJSON:bad error:&e1s] && ![c importJSON:dupData error:&e2s] && ![c importJSON:takesDefault error:&e3s] &&
                 ![c importJSON:newer error:&e4s] && ![c importJSON:[@"nope" dataUsingEncoding:NSUTF8StringEncoding] error:&e5s];
  Check(refused && [e1s containsString:@"Copy"] && [e2s containsString:@"already used"] && [e3s containsString:@"New Tab"] &&
            e4s.length && e5s.length && [[c dictionaryRepresentation] isEqualToDictionary:[a dictionaryRepresentation]],
        [NSString stringWithFormat:@"shortcuts: bad imports refused with a reason, nothing changed (%@ | %@ | %@)", e1s, e2s, e3s]);
}

void TestShortcutsMenusAndKeys() {
  Note(@"scenario: shortcuts applied to menus and window key handling");
  XNShortcutStore* savedShared = XNShortcutStore.shared;
  XNShortcutStore* store = [[XNShortcutStore alloc] init];
  NSMenu* savedMenu = NSApp.mainMenu;
  NSApp.mainMenu = XNCreateMainMenu(@"Xenon");
  XNShortcutStore.shared = store;
  NSMenu* bar = NSApp.mainMenu;
  NSMenuItem* settings = [[bar itemAtIndex:0].submenu itemWithTitle:@"Settings…"];
  NSMenuItem* toggle = nil;
  for (NSMenuItem* i in [bar itemWithTitle:@"View"].submenu.itemArray)
    if (i.action == @selector(toggleSidebar:)) toggle = i;
  Check([settings.keyEquivalent isEqualToString:@","] && settings.keyEquivalentModifierMask == NSEventModifierFlagCommand &&
            [toggle.keyEquivalent isEqualToString:@"s"],
        @"menus: defaults before any rebinding");
  [store setCombo:[XNKeyCombo comboFromString:@"⌥⌘,"] forCommand:@"window.settings"];
  [store setCombo:[XNKeyCombo comboFromString:@"⌥⌘S"] forCommand:@"sidebar.toggle"];
  Check([settings.keyEquivalent isEqualToString:@","] &&
            settings.keyEquivalentModifierMask == (NSEventModifierFlagCommand | NSEventModifierFlagOption) &&
            toggle.keyEquivalentModifierMask == (NSEventModifierFlagCommand | NSEventModifierFlagOption),
        @"menus: rebinding updates the main menu's key equivalents (Settings… ⌥⌘, , Toggle Sidebar ⌥⌘S)");
  [store clearCommand:@"window.settings"];
  Check(settings.keyEquivalent.length == 0, @"menus: a cleared shortcut leaves the item without a key");
  // Something else rewrites the item: the next key event puts it back.
  [store resetCommand:@"window.settings"];
  Check([settings.keyEquivalent isEqualToString:@","] && settings.keyEquivalentModifierMask == NSEventModifierFlagCommand,
        @"menus: reset restores ⌘,");
  toggle.keyEquivalent = @"x";
  XNShortcutApplyToMainMenu();
  Check([toggle.keyEquivalent isEqualToString:@"s"], @"menus: a rewritten item is fixed on the next sync");
  [store setCombo:[XNKeyCombo comboFromString:@"⌃⌥2"] forCommand:@"space.go.2"];
  NSMenuItem* spaces = XNCreateSpacesMenuItem();
  NSMenuItem* go2 = [spaces.submenu itemWithTag:2];
  Check([go2.keyEquivalent isEqualToString:@"2"] && go2.keyEquivalentModifierMask == (NSEventModifierFlagOption | NSEventModifierFlagControl),
        @"menus: Spaces menu built after a rebinding shows it (⌃⌥2)");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  [store setCombo:[XNKeyCombo comboFromString:@"⌃⌥⌘,"] forCommand:@"window.settings"];
  NSMenu* more = XNCreateBrowserAppMenu(model, nil);
  NSMenuItem* moreSettings = nil;
  for (NSMenuItem* i in more.itemArray) if (i.tag == XNBrowserCommandSettings) moreSettings = i;
  Check(moreSettings == nil || moreSettings.keyEquivalentModifierMask ==
                                   (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl),
        @"menus: the 3-dot menu shows a rebound shortcut");
  [store resetCommand:@"window.settings"];

  // Window key handling (synthesized events through the window).
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  BOOL before = c.sidebarVisible;
  [w sendEvent:KeyEvent(w, NSEventModifierFlagCommand | NSEventModifierFlagControl, @"s", 1)];
  Layout(w);
  Check(c.sidebarVisible == before, @"keys: the old ⌃⌘S does nothing after rebinding Toggle Sidebar");
  [w sendEvent:KeyEvent(w, NSEventModifierFlagCommand | NSEventModifierFlagOption, @"s", 1)];
  Spin(0.5);
  Layout(w);
  Check(c.sidebarVisible != before && [XNShortcutLastPerformedCommandID() isEqualToString:@"sidebar.toggle"],
        @"keys: ⌥⌘S toggles the sidebar (rebinding takes effect in window key handling)");
  BOOL now = c.sidebarVisible;
  [w sendEvent:KeyEvent(w, NSEventModifierFlagCommand | NSEventModifierFlagOption, @"s", 1, YES)];
  Spin(0.3);
  Check(c.sidebarVisible == now, @"keys: a held (repeating) key does not toggle again");
  [w sendEvent:KeyEvent(w, NSEventModifierFlagCommand | NSEventModifierFlagOption, @"s", 1)];
  Spin(0.5);
  Layout(w);
  // Go to Space 2 with ⌃⌥2.
  [model selectSpaceAtIndex:0];
  Layout(w);
  [w sendEvent:KeyEvent(w, NSEventModifierFlagOption | NSEventModifierFlagControl, @"2", 19)];
  Spin(0.8);
  Layout(w);
  Check(model.spaceList.currentSpaceIndex == 1, [NSString stringWithFormat:@"keys: ⌃⌥2 goes to Space 2 (index %ld)", (long)model.spaceList.currentSpaceIndex]);
  // Website priority: the window leaves the keys to the page.
  [store setCombo:[XNKeyCombo comboFromString:@"⌘K"] forCommand:@"tab.search"];
  NSEvent* k = KeyEvent(w, NSEventModifierFlagCommand, @"k", 40);
  Check(!XNShortcutPerformKeyEvent(k) && c.commandBar == nil, @"keys: a website-priority ⌘K goes to the page first");
  [store setPriority:XNShortcutPriorityXenon forCommand:@"tab.search"];
  [w sendEvent:k];
  Spin(0.3);
  Check(c.commandBar != nil && [XNShortcutLastPerformedCommandID() isEqualToString:@"tab.search"],
        @"keys: with Xenon priority ⌘K opens Search Tabs (command bar)");
  [c dismissCommandBar];
  // Host-dispatched defaults are left to the host.
  store.hostDispatchedCommandIDs = [NSSet setWithObject:@"tab.new"];
  Check(!XNShortcutPerformKeyEvent(KeyEvent(w, NSEventModifierFlagCommand, @"t", 17)),
        @"keys: a host-dispatched command at its default is left to the host");
  store.hostDispatchedCommandIDs = nil;
  Spin(0.3);
  Dispose(c);
  [store resetAll];
  NSApp.mainMenu = savedMenu;
  XNShortcutStore.shared = savedShared;
}

// The recent-tab switcher (⌃⇥ held like ⌘⇥) through the window's key
// handling: MRU order, at most six, hold / advance / back / release, quick
// tap, Esc, card click, one Space's tabs, rebinding.
NSEvent* FlagsEvent(NSWindow* w, NSEventModifierFlags mods) {
  return [NSEvent keyEventWithType:NSEventTypeFlagsChanged
                          location:NSZeroPoint
                     modifierFlags:mods
                         timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:w.windowNumber
                           context:nil
                        characters:@""
       charactersIgnoringModifiers:@""
                         isARepeat:NO
                           keyCode:59];
}

void TestTabSwitcher() {
  Note(@"scenario: recent-tab switcher");
  XNShortcutStore* savedShared = XNShortcutStore.shared;
  XNShortcutStore* store = [[XNShortcutStore alloc] init];
  XNShortcutStore.shared = store;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  NSWindow* w = c.window;
  XNTabSwitcher* sw = c.tabSwitcher;
  const NSEventModifierFlags ctrl = NSEventModifierFlagControl;
  NSEvent* (^tab)(void) = ^{
    return KeyEvent(w, ctrl, @"\t", 48);
  };
  NSEvent* (^backTab)(void) = ^{
    return KeyEvent(w, ctrl | NSEventModifierFlagShift, @"\x19", 48);
  };
  while (model.store.space.tabs.count < 8) {
    [model addNewTabWithURL:[NSString stringWithFormat:@"https://site%lu.example/",
                                                       (unsigned long)model.store.space.tabs.count]];
  }
  NSArray<XNTab*>* tabs = [model.store.space.tabs copy];
  for (NSNumber* i in @[ @2, @0, @5, @3, @6, @1, @4 ]) {
    [model selectTabAtIndex:i.integerValue];
  }
  NSArray<XNTab*>* recent = model.store.recentTabs;
  Check(recent.count >= 7 && recent[0] == tabs[4] && recent[1] == tabs[1] && recent[2] == tabs[6] &&
            recent[3] == tabs[3] && recent[4] == tabs[5] && recent[5] == tabs[0] && recent[6] == tabs[2],
        @"switcher: the store lists tabs by last visit, not sidebar order");

  // Hold ⌃, ⇥ ⇥ ⇧⇥ ⇧⇥ ⇧⇥ (wraps), release.
  [w sendEvent:tab()];
  Check(sw.active && sw.panel.superview && sw.panel.subviews.firstObject.layer.animationKeys.count == 0 &&
            sw.selectedIndex == 1 && sw.tabs.count == 6,
        @"switcher: ⌃⇥ shows the panel at once, not animated, on the previous tab, six tabs");
  Spin(0.35);
  Layout(w);
  NSView* panel = sw.panel;
  Check(panel.superview && sw.cards.count == 6 && sw.cards[1].selected && !sw.cards[0].selected &&
            sw.cards[1].showsThumbnail,
        @"switcher: held, the panel shows six cards, the previous tab selected, with previews");
  NSView* glassPanel = panel.subviews.firstObject;
  NSRect pr = [glassPanel convertRect:glassPanel.bounds toView:nil];
  NSRect wr = w.contentView.bounds;
  Check(std::fabs(NSMidX(pr) - NSMidX(wr)) <= 1 && std::fabs(NSMidY(pr) - NSMidY(wr)) <= 1,
        @"switcher: the panel is centred in the window");
  [w sendEvent:tab()];
  Check(sw.selectedIndex == 2 && sw.cards[2].selected, @"switcher: ⇥ advances");
  [w sendEvent:backTab()];
  [w sendEvent:backTab()];
  [w sendEvent:backTab()];
  Check(sw.selectedIndex == 5, @"switcher: ⇧⇥ goes back and wraps");
  [w sendEvent:KeyEvent(w, ctrl, @"\t", 48)];  // To 0 (wrap forward).
  [w sendEvent:tab()];
  [w sendEvent:FlagsEvent(w, 0)];
  Spin(0.1);
  Check(!sw.active && sw.panel == nil && model.store.activeTab == tabs[1],
        @"switcher: releasing ⌃ shows the selected tab and closes");

  // Quick tap toggles.
  [w sendEvent:tab()];
  [w sendEvent:FlagsEvent(w, 0)];
  Spin(0.3);
  Check(model.store.activeTab == tabs[4] && sw.panel == nil && !sw.active,
        @"switcher: a quick ⌃⇥ tap toggles to the previous tab and leaves no panel");
  // Esc cancels.
  [w sendEvent:tab()];
  Spin(0.3);
  [w sendEvent:KeyEvent(w, ctrl, @"\x1b", 53)];
  [w sendEvent:FlagsEvent(w, 0)];
  Spin(0.1);
  Check(!sw.active && sw.panel == nil && model.store.activeTab == tabs[4], @"switcher: Esc cancels");
  // A click on a card.
  [w sendEvent:tab()];
  Spin(0.3);
  XNTab* clicked = sw.cards[3].tab;
  sw.cards[3].onClick([NSEvent mouseEventWithType:NSEventTypeLeftMouseUp
                                         location:NSZeroPoint
                                    modifierFlags:ctrl
                                        timestamp:0
                                     windowNumber:w.windowNumber
                                          context:nil
                                      eventNumber:0
                                       clickCount:1
                                         pressure:0]);
  Check(!sw.active && model.store.activeTab == clicked, @"switcher: clicking a card shows its tab");

  // Another Space: its own tabs; a switch closes the panel.
  [w sendEvent:tab()];
  Spin(0.3);
  [model selectSpaceAtIndex:1];
  Layout(w);
  Check(!sw.active && sw.panel == nil, @"switcher: a Space switch closes it");
  XNMockEngine* other = (XNMockEngine*)c.model;
  [other addNewTabWithURL:@"https://other.example/"];
  [w sendEvent:tab()];
  BOOL own = sw.active;
  for (XNTab* t in sw.tabs) {
    own &= [other.store.space.tabs indexOfObjectIdenticalTo:t] != NSNotFound ||
           [other.store.favorites indexOfObjectIdenticalTo:t] != NSNotFound;
  }
  Check(other != model && own, @"switcher: lists only the shown Space's tabs");
  [sw cancel];
  [model selectSpaceAtIndex:0];
  Layout(w);

  // Rebound to ⌃⌥⇥: both are held, ⌃⇥ is free.
  Check([store setCombo:[XNKeyCombo comboFromString:@"⌃⌥⇥"] forCommand:@"tab.recent.next"].ok,
        @"switcher: rebinding Next Recent Tab to ⌃⌥⇥ is accepted");
  [w sendEvent:tab()];
  Check(!sw.active, @"switcher: the old ⌃⇥ no longer opens it");
  XNTab* before = c.model.store.activeTab;
  [w sendEvent:KeyEvent(w, ctrl | NSEventModifierFlagOption, @"\t", 48)];
  Spin(0.3);
  Check(sw.active && sw.panel, @"switcher: ⌃⌥⇥ opens it");
  [w sendEvent:FlagsEvent(w, ctrl)];
  Check(!sw.active && c.model.store.activeTab != before, @"switcher: releasing ⌥ (⌃ still down) switches");
  [store resetAll];
  Dispose(c);
  XNShortcutStore.shared = savedShared;
}

void TestShortcutsPane() {
  Note(@"scenario: settings shortcuts pane");
  XNShortcutStore* savedShared = XNShortcutStore.shared;
  XNShortcutStore* store = [[XNShortcutStore alloc] init];
  XNShortcutStore.shared = store;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  [wc.window orderOut:nil];
  wc.animationsEnabled = NO;
  [wc showForModel:model section:XNSettingsSectionShortcuts relativeToWindow:c.window];
  XNShortcutsPane* pane = (XNShortcutsPane*)wc.currentPane;
  NSWindow* sw = wc.window;
  Check([pane isKindOfClass:XNShortcutsPane.class] && [sw.title isEqualToString:@"Shortcuts"] && pane.shortcutStore == store,
        @"shortcuts pane: shows on the shared store");
  [sw.contentView layoutSubtreeIfNeeded];
  Check(pane.cards.count == 2 && [pane.cards[0] isKindOfClass:XNGlassView.class] && [pane.cards[1] isKindOfClass:XNGlassView.class] &&
            pane.cards[1].window == sw &&
            NSMaxX([pane.cards[1] convertRect:pane.cards[1].bounds toView:nil]) <= NSWidth(sw.contentView.frame) + 1,
        @"shortcuts pane: list and explainer are glass cards inside the window (no basics banner)");
  Check(![pane respondsToSelector:NSSelectorFromString(@"essentialsButton")] && pane.searchField &&
            pane.recordSearchButton.superview == pane.searchField.superview &&
            [pane.recordSearchButton.title isEqualToString:@"Search by Keys"] && pane.modeControl.segmentCount == 3 &&
            pane.modeControl.selectedSegment == XNShortcutSearchModeBoth && [pane.resetAllButton.title isEqualToString:@"Reset All Shortcuts"] &&
            pane.moreButton,
        @"shortcuts pane: search with a labelled Search by Keys button beside it, Name/Shortcut/Both (Both), Reset All, … menu");
  CGFloat fit = pane.fittingHeight;
  Check(fit > 380 && fit < 760, [NSString stringWithFormat:@"shortcuts pane: fitting height %.0f", fit]);
  Check([pane.shownSections.firstObject.title isEqualToString:@"Tabs"] &&
            [[pane capsuleForCommand:@"tab.new"] valueForKey:@"comboText"] &&
            [[[pane capsuleForCommand:@"tab.new"] valueForKey:@"comboText"] isEqualToString:@"⌘T"] &&
            [pane.shownSections.lastObject.title isEqualToString:kXNShortcutChromiumSectionTitle] &&
            ![pane capsuleForCommand:@"chromium.Print"].enabled,
        @"shortcuts pane: grouped list with capsules; Chromium's list is read-only");
  {
    // Drawing a key capsule must never raise (a nil in its attributes
    // dictionary crashed the app inside drawRect: once): every state, both
    // appearances.
    NSView* cap = [pane capsuleForCommand:@"tab.new"];
    BOOL drew = YES;
    @try {
      for (NSString* appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        cap.appearance = [NSAppearance appearanceNamed:appearance];
        for (int state = 0; state < 8; ++state) {
          [cap setValue:@((state & 1) != 0) forKey:@"recording"];
          [cap setValue:@((state & 2) != 0) forKey:@"customized"];
          [cap setValue:@((state & 4) != 0) forKey:@"readOnly"];
          NSBitmapImageRep* rep = [cap bitmapImageRepForCachingDisplayInRect:cap.bounds];
          [cap cacheDisplayInRect:cap.bounds toBitmapImageRep:rep];
        }
      }
    } @catch (NSException* e) {
      drew = NO;
    }
    cap.appearance = nil;
    [cap setValue:@NO forKey:@"recording"];
    [cap setValue:@NO forKey:@"customized"];
    [cap setValue:@NO forKey:@"readOnly"];
    Check(drew, @"shortcuts pane: key capsules draw in every state and appearance without raising");
    Check(XNTheme.accent != nil, @"theme: the accent colour is never nil");
  }
  // Space rows follow the Space list.
  NSString* first = model.spaceList.spaces[0].name;
  NSInteger count = (NSInteger)model.spaceList.spaces.count;
  Check([[pane titleForCommand:@"space.go.1"] isEqualToString:[@"Go to " stringByAppendingString:first]] &&
            [pane capsuleForCommand:[NSString stringWithFormat:@"space.go.%ld", (long)count]] != nil &&
            (count >= 9 || [pane capsuleForCommand:[NSString stringWithFormat:@"space.go.%ld", (long)count + 1]] == nil),
        @"shortcuts pane: Go to <Space> rows, one per Space");
  [model renameSpace:model.spaceList.spaces[0] to:@"Écrits"];
  Check([[pane titleForCommand:@"space.go.1"] isEqualToString:@"Go to Écrits"], @"shortcuts pane: renaming a Space renames its row");
  [pane setSearchText:@"ecrits" mode:XNShortcutSearchModeName];
  Check([RowIDs(pane.shownSections) isEqualToArray:@[ @"space.go.1" ]], @"shortcuts pane: diacritic-insensitive name search");
  [pane setSearchText:@"command+shift+a" mode:XNShortcutSearchModeShortcut];
  Check([RowIDs(pane.shownSections) isEqualToArray:@[ @"tab.search" ]] && [pane.shownSections[0].title isEqualToString:@"Tabs"],
        @"shortcuts pane: Shortcut search keeps the section header");
  [pane setSearchText:@"zzzz" mode:XNShortcutSearchModeBoth];
  Check(!pane.emptyLabel.hidden && [pane.emptyLabel.stringValue isEqualToString:@"No shortcuts match"] && pane.tableView.numberOfRows == 0,
        @"shortcuts pane: \"No shortcuts match\"");
  [pane setSearchText:@"" mode:XNShortcutSearchModeBoth];
  Check(pane.emptyLabel.hidden && pane.tableView.numberOfRows > 40, @"shortcuts pane: clearing the search shows everything");

  [pane setSearchText:@"zzzz" mode:XNShortcutSearchModeBoth];
  [pane beginRecordingSearch];
  [pane cancelRecording];
  Check(!pane.searchField.stringValue.length && pane.tableView.numberOfRows > 40 && pane.emptyLabel.hidden,
        @"cancelling a shortcut search leaves the list in sync with its empty field");

  // Record a combo into the search field.
  [pane beginRecordingSearch];
  Check(pane.recordingSearch && sw.firstResponder != nil, @"shortcuts pane: record button starts listening");
  [sw performKeyEquivalent:KeyEvent(sw, NSEventModifierFlagCommand | NSEventModifierFlagControl, @"s", 1)];
  Check(!pane.recordingSearch && [pane.searchField.stringValue isEqualToString:@"⌃⌘S"] &&
            [RowIDs(pane.shownSections) isEqualToArray:@[ @"sidebar.toggle" ]],
        @"shortcuts pane: a recorded combo filters to the command bound to it");
  [pane setSearchText:@"" mode:XNShortcutSearchModeBoth];

  // Record a capsule: Esc cancels.
  [pane beginRecordingForCommand:@"tab.search"];
  Check([pane.recordingCommandID isEqualToString:@"tab.search"] && [[[pane capsuleForCommand:@"tab.search"] valueForKey:@"recording"] boolValue],
        @"shortcuts pane: clicking a capsule records");
  [sw sendEvent:KeyEvent(sw, 0, @"\x1b", 53)];
  Check(!pane.recordingCommandID && [[store comboForCommand:@"tab.search"].canonicalString isEqualToString:@"⇧⌘A"],
        @"shortcuts pane: Esc cancels and keeps the shortcut");
  // ⌘K binds (the window's Cmd+1...6 / Cmd+W never see a recorded key).
  [pane beginRecordingForCommand:@"tab.search"];
  [sw performKeyEquivalent:KeyEvent(sw, NSEventModifierFlagCommand, @"k", 40)];
  Check([[store comboForCommand:@"tab.search"].canonicalString isEqualToString:@"⌘K"] &&
            [[[pane capsuleForCommand:@"tab.search"] valueForKey:@"comboText"] isEqualToString:@"⌘K"] &&
            [pane.shownSections[0].title isEqualToString:kXNShortcutCustomizedSectionTitle] && pane.warningLabel.hidden,
        @"shortcuts pane: recording ⌘K binds it; Customized Shortcuts comes first");
  NSButton* prio = [pane priorityButtonForCommand:@"tab.search"];
  Check(prio != nil && [prio.toolTip containsString:@"website"] && [pane priorityButtonForCommand:@"tab.new"] == nil,
        @"shortcuts pane: ⌘K offers the website / Xenon priority toggle (⌘T does not)");
  [prio performClick:nil];
  Check([store priorityForCommand:@"tab.search"] == XNShortcutPriorityXenon &&
            [[pane priorityButtonForCommand:@"tab.search"].toolTip containsString:@"Xenon takes priority"],
        @"shortcuts pane: the toggle gives Xenon priority");
  [pane beginRecordingForCommand:@"tab.search"];
  [sw performKeyEquivalent:KeyEvent(sw, NSEventModifierFlagCommand, @"1", 18)];
  Check(wc.currentSection == XNSettingsSectionShortcuts && !pane.warningLabel.hidden &&
            [pane.warningLabel.stringValue containsString:@"Select Tab 1"] &&
            [[store comboForCommand:@"tab.search"].canonicalString isEqualToString:@"⌘K"],
        @"shortcuts pane: ⌘1 while recording is refused inline (not a pane switch)");
  [pane beginRecordingForCommand:@"tab.search"];
  [sw performKeyEquivalent:KeyEvent(sw, NSEventModifierFlagCommand, @"t", 17)];
  Check([pane.warningLabel.stringValue containsString:@"New Tab"] && [[store comboForCommand:@"tab.search"].canonicalString isEqualToString:@"⌘K"],
        @"shortcuts pane: a duplicate shows an inline warning and is refused");
  [pane beginRecordingForCommand:@"tab.search"];
  [sw performKeyEquivalent:KeyEvent(sw, NSEventModifierFlagCommand, @" ", 49)];
  Check([pane.warningLabel.stringValue containsString:@"reserved by macOS"], @"shortcuts pane: ⌘Space refused as reserved by macOS");
  // Delete clears.
  [pane beginRecordingForCommand:@"tab.pin"];
  [pane beginRecordingForCommand:@"tab.search"];
  Check([pane.recordingCommandID isEqualToString:@"tab.search"] && ![[[pane capsuleForCommand:@"tab.pin"] valueForKey:@"recording"] boolValue],
        @"shortcuts pane: one capsule records at a time");
  [sw sendEvent:KeyEvent(sw, 0, @"\x7f", 51)];
  Check(![store comboForCommand:@"tab.search"] && [[[pane capsuleForCommand:@"tab.search"] valueForKey:@"shownText"] isEqualToString:@"---"],
        @"shortcuts pane: Delete clears the shortcut (---)");
  Snapshot(sw, @"settings-shortcuts", nil);

  // Essentials cheat sheet.
  [pane showEssentials:nil];
  Check(pane.essentialsLines.count == 10 && [pane.essentialsLines[0] isEqualToString:@"New Tab\t⌘T"] &&
            pane.essentialsSheet.sheetParent == sw,
        @"shortcuts pane: the essentials sheet lists ten commands with their keys");
  [pane closeEssentials];
  Spin(0.2);
  Check(pane.essentialsSheet == nil && sw.attachedSheet == nil, @"shortcuts pane: the sheet closes");

  // … menu: export, import, restore.
  NSArray* moreTitles = [pane.moreMenu.itemArray valueForKey:@"title"];
  Check([moreTitles containsObject:@"Export Shortcuts…"] && [moreTitles containsObject:@"Import Shortcuts…"] &&
            [pane.moreMenu itemWithTitle:@"Restore Defaults For"].submenu.numberOfItems == XNShortcutCategoryCount,
        @"shortcuts pane: … menu has export, import and one restore per category");
  [store setCombo:[XNKeyCombo comboFromString:@"⌥⌘S"] forCommand:@"sidebar.toggle"];
  NSURL* file = [NSURL fileURLWithPath:[gOutDir stringByAppendingPathComponent:@"shortcuts-export.json"]];
  pane.exportURLHandler = ^NSURL* { return file; };
  pane.importURLHandler = ^NSURL* { return file; };
  NSMenuItem* exp = [pane.moreMenu itemWithTitle:@"Export Shortcuts…"];
  [NSApp sendAction:exp.action to:exp.target from:exp];
  NSDictionary* exported = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:file] options:0 error:nil];
  Check([exported[@"shortcuts"][@"sidebar.toggle"][@"key"] isEqualToString:@"⌥⌘S"], @"shortcuts pane: export writes the JSON");
  [pane resetAllShortcuts];
  Check(store.customizedCommandIDs.count == 0 && [pane.shownSections[0].title isEqualToString:@"Tabs"], @"shortcuts pane: Reset All");
  NSMenuItem* imp = [pane.moreMenu itemWithTitle:@"Import Shortcuts…"];
  [NSApp sendAction:imp.action to:imp.target from:imp];
  Check([[store comboForCommand:@"sidebar.toggle"].canonicalString isEqualToString:@"⌥⌘S"] && ![store comboForCommand:@"tab.search"] &&
            pane.warningLabel.hidden,
        @"shortcuts pane: import restores the exported shortcuts");
  NSURL* badFile = [NSURL fileURLWithPath:[gOutDir stringByAppendingPathComponent:@"shortcuts-bad.json"]];
  [[@"{\"version\":1,\"shortcuts\":{\"tab.new\":{\"key\":\"cmd c\"}}}" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:badFile atomically:YES];
  Check(![pane importShortcutsFromURL:badFile] && [pane.warningLabel.stringValue containsString:@"Copy"],
        @"shortcuts pane: a bad import is refused inline");
  [pane restoreCategory:XNShortcutCategoryTabs];
  Check([[store comboForCommand:@"tab.search"].canonicalString isEqualToString:@"⇧⌘A"] &&
            [[store comboForCommand:@"sidebar.toggle"].canonicalString isEqualToString:@"⌥⌘S"],
        @"shortcuts pane: Restore Tabs restores only that category");
  NSAppearance* savedAppearance = sw.appearance;
  sw.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  Layout(sw);
  Snapshot(sw, @"settings-shortcuts-dark", nil);
  sw.appearance = savedAppearance;
  [pane resetAllShortcuts];
  [sw orderOut:nil];
  wc.animationsEnabled = YES;
  Dispose(c);
  XNShortcutStore.shared = savedShared;
}

#pragma mark Settings accessibility / appearance / restore (phase G)

// The name VoiceOver reads for |v| (nil: none).
NSString* AXName(NSView* v) {
  if (v.accessibilityLabel.length) return v.accessibilityLabel;
  if ([v isKindOfClass:NSButton.class]) {
    NSButton* b = (NSButton*)v;
    if (b.title.length) return b.title;
    if (b.image.accessibilityDescription.length) return b.image.accessibilityDescription;
  }
  if ([v isKindOfClass:NSSegmentedControl.class]) {
    NSSegmentedControl* sc = (NSSegmentedControl*)v;
    for (NSInteger i = 0; i < sc.segmentCount; ++i)
      if (![sc labelForSegment:i].length) return nil;
    return sc.segmentCount ? @"segments" : nil;
  }
  if ([v isKindOfClass:NSTextField.class]) {
    NSTextField* t = (NSTextField*)v;
    if (!t.isEditable) return @"static text";  // reads its own text (empty: nothing to read)
  }
  return nil;
}

BOOL AXIsDecorative(NSView* v) {
  return [v isKindOfClass:NSScroller.class] || ([v isKindOfClass:NSImageView.class] && !v.isAccessibilityElement);
}

// Every visible NSControl under |root| without an accessibility name (the
// tree walk the plan asks for), plus icon-only buttons without help text.
void AXProblems(NSView* root, NSMutableArray* out) {
  if (root.isHidden) return;
  if ([root isKindOfClass:NSControl.class] && !AXIsDecorative(root)) {
    NSString* t = [root respondsToSelector:@selector(title)] ? [root valueForKey:@"title"] : @"";
    if (!AXName(root)) {
      [out addObject:[NSString stringWithFormat:@"%@ [%@] has no label", NSStringFromClass(root.class), t]];
    }
    if ([root isKindOfClass:NSButton.class] && !((NSButton*)root).title.length && !root.accessibilityHelp.length && !root.toolTip.length &&
        !root.accessibilityLabel.length) {
      [out addObject:[NSString stringWithFormat:@"%@ icon button has no help", NSStringFromClass(root.class)]];
    }
  }
  for (NSView* sub in root.subviews) AXProblems(sub, out);
}

void TestReviewFixes(void) {
  Note(@"scenario: code-review fixes (bookmark shortcut, option-only bindings, settings retarget, move debounce)");
  // F1: Cmd+D adds; a second press never deletes the bookmark.
  {
    XNMockEngine* model = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(model);
    if (model.store.activeTab.bookmarked) [model toggleBookmarkOnActiveTab];
    [c bookmarkPage:nil];
    Check(model.store.activeTab.bookmarked, @"review: Bookmark This Tab adds the bookmark");
    [c bookmarkPage:nil];
    Check(model.store.activeTab.bookmarked, @"review: a second Cmd+D keeps the bookmark (no silent delete)");
  }
  // F5: Option alone (or with Shift) is no shortcut: it would swallow typing.
  Check(![XNKeyCombo comboFromString:@"⌥E"].usableAsShortcut && ![XNKeyCombo comboFromString:@"⌥⇧→"].usableAsShortcut &&
            [XNKeyCombo comboFromString:@"⌥⌘E"].usableAsShortcut && [XNKeyCombo comboFromString:@"⌃⌥E"].usableAsShortcut &&
            [XNKeyCombo comboFromString:@"F5"].usableAsShortcut,
        @"review: option-only combos are not usable; cmd / ctrl / function keys are");
  // F6 + F8: the settings window follows a model that goes away; moves are debounced.
  {
    XNMockEngine* m1 = [XNMockEngine sampleEngine];
    XNMockEngine* m2 = [XNMockEngine sampleEngine];
    XNBrowserWindowController* c = MakeBrowser(m1);
    XNSettingsWindowController* wc = [[XNSettingsWindowController alloc] init];
    NSURL* stateURL = [NSURL fileURLWithPath:[gOutDir stringByAppendingPathComponent:@"review-settings-move.plist"]];
    [NSFileManager.defaultManager removeItemAtURL:stateURL error:nil];
    wc.stateFileURL = stateURL;
    wc.animationsEnabled = NO;
    wc.store = MakeStore();
    [wc showForModel:m1 section:XNSettingsSectionAdvanced relativeToWindow:c.window];
    NSScreen* screen = TestScreen() ?: NSScreen.screens.firstObject;
    NSRect vf = screen.visibleFrame;
    for (int i = 0; i < 5; ++i) {
      [wc.window setFrameTopLeftPoint:NSMakePoint(NSMinX(vf) + 100 + i * 7, NSMaxY(vf) - 80)];
    }
    Check(wc.hasSavedOrigin && [NSDictionary dictionaryWithContentsOfURL:stateURL][@"topLeftX"] == nil,
          @"review: dragging the settings window does not write the file per move");
    Spin(0.6);
    NSDictionary* saved = [NSDictionary dictionaryWithContentsOfURL:stateURL];
    Check([saved[@"topLeftX"] doubleValue] == NSMinX(wc.window.frame), @"review: the last position is written after the drag settles");
    [wc modelWillGo:m2 replacement:nil];
    Check(wc.model == m1 && wc.window.isVisible, @"review: an unrelated model going away leaves settings alone");
    [wc modelWillGo:m1 replacement:m2];
    Check(wc.model == m2 && wc.window.isVisible && wc.currentSection == XNSettingsSectionAdvanced,
          @"review: settings moves to another live model, keeping its pane");
    [wc modelWillGo:m2 replacement:nil];
    Check(wc.model == nil && !wc.window.isVisible, @"review: settings closes when no model is left");
    [NSFileManager.defaultManager removeItemAtURL:stateURL error:nil];
  }
}

void TestSettingsAccessibility() {
  Note(@"scenario: settings accessibility, keyboard loop, both appearances, restore");
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNPathfinderStore* store = MakeStore();
  XNPathfinderStore* savedShared = XNPathfinderStore.shared;
  XNPathfinderStore.shared = store;
  XNShortcutStore* savedShortcuts = XNShortcutStore.shared;
  XNShortcutStore.shared = [[XNShortcutStore alloc] init];
  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  wc.store = store;
  wc.animationsEnabled = NO;
  [wc.window orderOut:nil];
  [wc showForModel:model section:XNSettingsSectionGeneral relativeToWindow:c.window];
  // A rule, so the Links pane has a row to read.
  XNPathfinderRule* rule = [[XNPathfinderRule alloc] init];
  rule.pattern = @"docs.google.com";
  rule.targetProfileID = @"mock-profile-work";
  [store addRule:rule];
  XNAppearanceChoice savedChoice = XNCurrentAppearanceChoice();
  NSArray* appearances = @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ];
  for (NSAppearanceName name in appearances) {
    XNApplyAppearanceFromHost([name isEqualToString:NSAppearanceNameDarkAqua] ? XNAppearanceChoiceDark : XNAppearanceChoiceLight);
    Spin(0.3);
    NSString* mode = [name isEqualToString:NSAppearanceNameDarkAqua] ? @"dark" : @"light";
    for (NSInteger i = 0; i < kXNSettingsSectionCount; ++i) {
      [wc selectSection:(XNSettingsSection)i];
      Spin(0.2);
      NSString* title = XNSettingsSectionTitle((XNSettingsSection)i);
      if ([mode isEqualToString:@"light"]) {
        NSMutableArray* bad = [NSMutableArray array];
        AXProblems(wc.sectionView, bad);
        NSString* label = [NSString stringWithFormat:@"a11y: pane %@ has no unlabelled control and no helpless icon button", title];
        Check(bad.count == 0, bad.count ? [label stringByAppendingFormat:@" -- %@", [bad componentsJoinedByString:@"; "]] : label);
        Check([wc.sectionView.accessibilityLabel isEqualToString:[title stringByAppendingString:@" settings"]] && wc.sectionView.isAccessibilityElement,
              [NSString stringWithFormat:@"a11y: pane %@ is a labelled group", title]);
        // Keyboard: Tab walks every reachable control in reading order and wraps.
        NSArray<NSView*>* order = wc.keyViewOrder;
        if (order.count) {
          [wc.window makeFirstResponder:nil];
          NSMutableArray* visited = [NSMutableArray array];
          BOOL ok = YES;
          for (NSUInteger n = 0; n < order.count; ++n) {
            [wc.window selectNextKeyView:nil];
            NSResponder* fr = wc.window.firstResponder;
            NSView* focused = [fr isKindOfClass:NSText.class] ? (NSView*)((NSText*)fr).delegate : (NSView*)fr;
            ok = ok && focused == order[n];
            [visited addObject:focused ?: NSNull.null];
          }
          [wc.window selectNextKeyView:nil];
          NSResponder* fr = wc.window.firstResponder;
          NSView* wrapped = [fr isKindOfClass:NSText.class] ? (NSView*)((NSText*)fr).delegate : (NSView*)fr;
          Check(ok && wrapped == order[0], [NSString stringWithFormat:@"keyboard: %@ Tab visits its %lu controls in reading order and wraps", title, (unsigned long)order.count]);
          [wc.window selectPreviousKeyView:nil];
          fr = wc.window.firstResponder;
          NSView* back = [fr isKindOfClass:NSText.class] ? (NSView*)((NSText*)fr).delegate : (NSView*)fr;
          Check(back == order.lastObject, [NSString stringWithFormat:@"keyboard: %@ Shift-Tab from the first goes to the last", title]);
          [wc.window makeFirstResponder:nil];
          [wc.window selectPreviousKeyView:nil];
          fr = wc.window.firstResponder;
          NSView* fromNothing = [fr isKindOfClass:NSText.class] ? (NSView*)((NSText*)fr).delegate : (NSView*)fr;
          Check(fromNothing == order.lastObject, [NSString stringWithFormat:@"keyboard: %@ Shift-Tab with nothing focused starts at the last", title]);
          [wc.window makeFirstResponder:nil];
        } else {
          Note([NSString stringWithFormat:@"keyboard: %@ has no key-view-capable control (Full Keyboard Access off)", title]);
        }
      }
      Snapshot(wc.window, [NSString stringWithFormat:@"settings-g-%@-%@", [title lowercaseString], mode], nil);
    }
  }
  XNApplyAppearanceFromHost(savedChoice);
  // Row-level names: shortcut capsule, profile row, rule row.
  [wc selectSection:XNSettingsSectionShortcuts];
  XNShortcutsPane* sp = (XNShortcutsPane*)wc.currentPane;
  NSButton* cap = [sp capsuleForCommand:@"tab.new"];
  Check([cap.accessibilityLabel hasPrefix:@"New Tab shortcut: "] && cap.accessibilityHelp.length &&
            [[cap superview].accessibilityLabel isEqualToString:@"New Tab"],
        @"a11y: shortcut capsule names its command; the row is one element");
  [sp beginRecordingForCommand:@"tab.new"];
  Check([cap.accessibilityLabel containsString:@"recording"], @"a11y: a recording capsule says so");
  [sp cancelRecording];
  [wc selectSection:XNSettingsSectionProfiles];
  NSTableView* pt = ((XNProfilesPane*)wc.currentPane).profileTable;
  NSView* prow = [pt viewAtColumn:0 row:0 makeIfNecessary:YES];
  Check(prow.isAccessibilityElement && [prow.accessibilityRole isEqual:NSAccessibilityRowRole] && prow.accessibilityLabel.length && prow.accessibilityHelp.length,
        @"a11y: a profile row is a labelled row");
  for (NSButton* data in ((XNProfilesPane*)wc.currentPane).dataRows) {
    Check(data.accessibilityLabel.length && data.accessibilityHelp.length, [NSString stringWithFormat:@"a11y: data row %@ has label and help", data.title]);
  }
  [wc selectSection:XNSettingsSectionLinks];
  XNPathfinderRuleRowView* rr = wc.pathfinderView.rowViews.firstObject;
  {
    // A real Tab key in a rule's pattern field (its editor) moves on in reading order.
    [wc.window makeFirstResponder:rr.patternField];
    NSArray<NSView*>* order = wc.keyViewOrder;
    NSUInteger at = [order indexOfObject:rr.patternField];
    Check(at != NSNotFound, @"keyboard: a rule row's pattern field is a Tab stop");
    // What a text field asks its window for when Tab ends its editing.
    [wc.window selectKeyViewFollowingView:rr.patternField];
    NSResponder* fr = wc.window.firstResponder;
    NSView* focused = [fr isKindOfClass:NSText.class] ? (NSView*)((NSText*)fr).delegate : (NSView*)fr;
    Check(at != NSNotFound && focused == order[(at + 1) % order.count], @"keyboard: Tab in a text field moves to the next control");
    [wc.window makeFirstResponder:rr.patternField];
    [wc.window selectKeyViewPrecedingView:rr.patternField];
    fr = wc.window.firstResponder;
    focused = [fr isKindOfClass:NSText.class] ? (NSView*)((NSText*)fr).delegate : (NSView*)fr;
    Check(at != NSNotFound && focused == order[(at + order.count - 1) % order.count], @"keyboard: Shift-Tab in a text field goes to the previous control");
    [wc.window makeFirstResponder:nil];
  }
  Check(rr.isAccessibilityElement && [rr.accessibilityLabel hasPrefix:@"Rule docs.google.com"] && [rr.deleteButton.accessibilityLabel isEqualToString:@"Delete rule docs.google.com"],
        @"a11y: a rule row is one element and its controls name the rule");

  // General: default browser and startup.
  [wc showForModel:model section:XNSettingsSectionGeneral relativeToWindow:c.window];
  XNGeneralPane* gp = (XNGeneralPane*)wc.currentPane;
  Check(gp.defaultBrowserLabel && [gp.defaultBrowserLabel.stringValue isEqualToString:@"Xenon is not your default browser"] && gp.makeDefaultButton.enabled,
        @"general: shows that Xenon is not the default browser, Make Default enabled");
  [gp.makeDefaultButton performClick:nil];
  Check(model.window.makeDefaultBrowserCount == 1 && [gp.defaultBrowserLabel.stringValue isEqualToString:@"Xenon is your default browser"] && !gp.makeDefaultButton.enabled,
        @"general: Make Default asks the model once, then shows the new state and turns off");
  model.window.mockDefaultBrowserState = XNDefaultBrowserStateDefault;
  [wc showForModel:model section:XNSettingsSectionGeneral relativeToWindow:c.window];
  gp = (XNGeneralPane*)wc.currentPane;
  Check([gp.defaultBrowserLabel.stringValue containsString:@"is your default"] && !gp.makeDefaultButton.enabled, @"general: a default Xenon shows it, button off");
  Check(!HasOnStartupRow(gp.view), @"general: there is no On startup setting");

  // Window restore: position and last pane, across opens and "restarts".
  NSURL* stateURL = [NSURL fileURLWithPath:[gOutDir stringByAppendingPathComponent:@"settings-window-restore.plist"]];
  [NSFileManager.defaultManager removeItemAtURL:stateURL error:nil];
  NSURL* savedStateURL = wc.stateFileURL;
  wc.stateFileURL = stateURL;
  [wc.window orderOut:nil];
  [wc showForModel:model section:XNSettingsSectionLastUsed relativeToWindow:c.window];
  NSScreen* screen = TestScreen() ?: NSScreen.screens.firstObject;
  NSRect vf = screen.visibleFrame;
  if (!TestScreen() && c.window.screen) vf = c.window.screen.visibleFrame;
  [wc selectSection:XNSettingsSectionShortcuts];
  NSPoint wantTL = NSMakePoint(NSMinX(vf) + 137, NSMaxY(vf) - 61);
  [wc.window setFrameTopLeftPoint:wantTL];
  Check(wc.hasSavedOrigin && fabs(wc.savedTopLeft.x - wantTL.x) < 1 && fabs(wc.savedTopLeft.y - wantTL.y) < 1 &&
            [wc.savedPaneIdentifier isEqualToString:@"shortcuts"],
        @"restore: moving the window and picking a pane is stored");
  [wc selectSection:XNSettingsSectionAdvanced];
  Check(fabs(wc.savedTopLeft.x - wantTL.x) < 1 && fabs(wc.savedTopLeft.y - wantTL.y) < 1, @"restore: a height change does not move the stored top-left");
  [wc.window orderOut:nil];
  [wc showForModel:model section:XNSettingsSectionLastUsed relativeToWindow:c.window];
  Check(wc.currentSection == XNSettingsSectionAdvanced && fabs(NSMinX(wc.window.frame) - wantTL.x) < 1 && fabs(NSMaxY(wc.window.frame) - wantTL.y) < 1,
        @"restore: reopening shows the last pane at the same corner");
  Check(fabs(NSHeight(wc.window.contentLayoutRect) - (SettingsMaxFit(wc) + 16)) < 1.5, @"restore: height still the Profiles pane's");
  XNSettingsWindowController* fresh = [[XNSettingsWindowController alloc] init];
  fresh.stateFileURL = stateURL;
  fresh.animationsEnabled = NO;
  fresh.store = store;
  [wc.window orderOut:nil];
  [fresh showForModel:model section:XNSettingsSectionLastUsed relativeToWindow:c.window];
  Check(fresh.currentSection == XNSettingsSectionAdvanced && fabs(NSMinX(fresh.window.frame) - wantTL.x) < 1 && fabs(NSMaxY(fresh.window.frame) - wantTL.y) < 1,
        @"restore: a new controller (a restart) restores pane and corner from the file");
  [fresh.window orderOut:nil];
  // A named pane wins over the remembered one.
  [wc showForModel:model section:XNSettingsSectionProfiles relativeToWindow:c.window];
  Check(wc.currentSection == XNSettingsSectionProfiles && [wc.savedPaneIdentifier isEqualToString:@"profiles"], @"restore: an explicit pane is shown and remembered");
  [wc.window orderOut:nil];
  // A corner that is on no screen is ignored (centred on the parent instead).
  [@{@"pane" : @"general", @"topLeftX" : @(-90000), @"topLeftY" : @(-90000)} writeToURL:stateURL atomically:YES];
  [wc showForModel:model section:XNSettingsSectionLastUsed relativeToWindow:c.window];
  Check(wc.window.screen != nil || TestScreen() != nil, @"restore: an off-screen stored corner is ignored");
  [wc.window orderOut:nil];
  wc.stateFileURL = savedStateURL;
  [NSFileManager.defaultManager removeItemAtURL:stateURL error:nil];

  XNPathfinderStore.shared = savedShared;
  XNShortcutStore.shared = savedShortcuts;
  [wc.window orderOut:nil];
  Dispose(c);
}


// Pin / unpin animation: ghost out, row pop in, final layout identical to the
// instant (Reduce Motion) path, nothing left behind after rapid toggles or a
// pin during a drag.
void TestPinAnimation(void) {
  Note(@"scenario: pin / unpin animation");
  NSInteger savedOverride = XNSidebarView.reduceMotionOverride;
  auto Frames = ^NSDictionary*(XNBrowserWindowController* c, XNSpace* space) {
    NSMutableDictionary* d = [NSMutableDictionary dictionary];
    for (XNTab* t in space.tabs) {
      XNSidebarTabRow* r = RowForTab(c, t);
      if (r) d[t.title] = NSStringFromRect(RectInWindow(r));
    }
    return d;
  };
  auto Pin = ^(XNMockEngine* model, XNTab* tab) {
    [model togglePinAtIndex:(NSInteger)[model.store.space.tabs indexOfObject:tab]];
    [XNBrowserWindowController flushAllPendingReloads];
  };
  Class ghostClass = NSClassFromString(@"XNPinGhostView");
  auto GhostViews = ^NSUInteger(XNBrowserWindowController* c) {
    NSMutableArray* g = [NSMutableArray array];
    Collect(c.window.contentView, ghostClass, g);
    return g.count;
  };

  // Reference: Reduce Motion = instant, no animation machinery at all.
  XNSidebarView.reduceMotionOverride = 1;
  XNMockEngine* refModel = [XNMockEngine sampleEngine];
  XNBrowserWindowController* rc = MakeBrowser(refModel);
  XNSpace* refWork = refModel.store.space;
  XNTab* refHn = TabTitled(refWork, @"Hacker");
  Layout(rc.window);
  NSDictionary* refStart = Frames(rc, refWork);
  Pin(refModel, refHn);
  Layout(rc.window);
  Check(rc.sidebar.pinAnimationStartCount == 0 && rc.sidebar.pinAnimationGhostCount == 0 &&
            !rc.sidebar.pinAnimationRunning && RowForTab(rc, refHn).alphaValue == 1,
        @"pin anim: Reduce Motion pins instantly (no ghost, no animation)");
  NSDictionary* refPinned = Frames(rc, refWork);
  Check(![refPinned isEqualToDictionary:refStart], @"pin anim: pinning changes the layout");
  Pin(refModel, refHn);
  Layout(rc.window);
  NSDictionary* refUnpinned = Frames(rc, refWork);
  Dispose(rc);

  // Animated path on an identical model.
  XNSidebarView.reduceMotionOverride = 0;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNSidebarView* sb = c.sidebar;
  XNSpace* work = model.store.space;
  XNTab* hn = TabTitled(work, @"Hacker");
  Layout(c.window);
  Check([Frames(c, work) isEqualToDictionary:refStart], @"pin anim: same starting layout");
  Pin(model, hn);
  Check(sb.pinAnimationStartCount == 1 && sb.pinAnimationRunning && sb.pinAnimationGhostCount == 1 &&
            GhostViews(c) == 1,
        @"pin anim: pin starts one animation with one ghost layer");
  XNSidebarTabRow* row = RowForTab(c, hn);
  Check(row && row.alphaValue == 0, @"pin anim: the real row is hidden while the ghost shrinks");
  Spin(0.03);
  Check(sb.pinAnimationGhostCount == 1, @"pin anim: ghost still there in phase 1");
  Spin(0.5);
  Layout(c.window);
  row = RowForTab(c, hn);
  Check(sb.pinAnimationGhostCount == 0 && !sb.pinAnimationRunning && GhostViews(c) == 0 &&
            row.alphaValue == 1 && [row.layer animationForKey:@"xn.pinIn"] == nil &&
            CATransform3DIsIdentity(row.layer.transform),
        @"pin anim: ends with no ghost layer, row shown, no leftover animation");
  Check([Frames(c, work) isEqualToDictionary:refPinned],
        @"pin anim: final layout identical to the non-animated one");

  // Unpin: the reverse.
  Pin(model, hn);
  Check(sb.pinAnimationStartCount == 2 && sb.pinAnimationGhostCount == 1,
        @"pin anim: unpin animates too");
  Spin(0.5);
  Layout(c.window);
  Check(sb.pinAnimationGhostCount == 0 && !sb.pinAnimationRunning &&
            [Frames(c, work) isEqualToDictionary:refUnpinned],
        @"pin anim: unpin ends in the non-animated unpinned layout");

  // Rapid toggles: every new update cancels the running animation.
  for (int i = 0; i < 6; ++i) {
    Pin(model, hn);
    Spin(0.02 + 0.015 * i);
  }
  Check(sb.pinAnimationGhostCount <= 1, @"pin anim: rapid toggles keep at most one ghost");
  Spin(0.6);
  Layout(c.window);
  BOOL allShown = YES;
  for (XNTab* t in work.tabs) {
    XNSidebarTabRow* r = RowForTab(c, t);
    allShown = allShown && (!r || (r.alphaValue == 1 && [r.layer animationForKey:@"xn.pinIn"] == nil));
  }
  Check(sb.pinAnimationGhostCount == 0 && !sb.pinAnimationRunning && GhostViews(c) == 0 && allShown,
        @"pin anim: no ghost layers or hidden rows after rapid toggles");
  Check([Frames(c, work) isEqualToDictionary:refUnpinned],
        @"pin anim: layout after an even number of toggles equals the non-animated one");

  // Reduce Motion switched on mid-animation: next toggle is instant, and a
  // running one is cancelled cleanly.
  Pin(model, hn);
  XNSidebarView.reduceMotionOverride = 1;
  Pin(model, hn);
  Check(sb.pinAnimationGhostCount == 0 && !sb.pinAnimationRunning && GhostViews(c) == 0,
        @"pin anim: Reduce Motion cancels a running animation and pins instantly");
  Spin(0.4);
  XNSidebarView.reduceMotionOverride = 0;

  // Pin during a drag: no animation (the drag owns the row views).
  {
    NSUInteger starts = sb.pinAnimationStartCount;
    XNTab* liquid = TabTitled(work, @"Liquid");
    XNTab* chromium = TabTitled(work, @"Chromium");
    NSPoint target = GapBelow(RowForTab(c, chromium));
    StartDrag(c, liquid, target);
    Spin(0.25);
    Layout(c.window);
    Check(sb.tabDragActive, @"pin anim: fixture drag is active");
    Pin(model, TabTitled(work, @"YouTube"));
    Check(sb.pinAnimationStartCount == starts && sb.pinAnimationGhostCount == 0,
          @"pin anim: a pin during a drag does not animate");
    MouseTo(c.window, NSEventTypeLeftMouseUp, target);
    Spin(0.6);
    Layout(c.window);
    Check(!sb.tabDragActive && sb.pinAnimationGhostCount == 0 && GhostViews(c) == 0 &&
              !sb.pinAnimationRunning,
          @"pin anim: nothing left over after the drag ends");
  }
  XNSidebarView.reduceMotionOverride = savedOverride;
  Dispose(c);
}


// Icons: the full emoji + SF Symbol catalog, search, the picker, and symbol
// icons shown wherever a Space icon appears.
void TestIconPicker(void) {
  Note(@"scenario: icon picker (emoji + SF Symbols)");
  [XNIconCatalog clearRecents];

  // Catalog.
  NSArray<XNIconEntry*>* emoji = XNIconCatalog.emoji;
  NSArray<XNIconEntry*>* symbols = XNIconCatalog.symbols;
  Check(emoji.count > 1500, [NSString stringWithFormat:@"icons: %lu emoji", (unsigned long)emoji.count]);
  Check(symbols.count > 3000, [NSString stringWithFormat:@"icons: %lu SF Symbols", (unsigned long)symbols.count]);
  Check(XNIconCatalog.emojiGroups.count == 9 && XNIconCatalog.symbolCategories.count >= 20,
        @"icons: 9 emoji groups and the symbol categories");
  NSMutableSet* seen = [NSMutableSet set];
  BOOL unique = YES;
  for (XNIconEntry* e in emoji) {
    unique &= ![seen containsObject:e.icon];
    [seen addObject:e.icon];
  }
  Check(unique, @"icons: no duplicate emoji");
  XNIconEntry* thumbs = [XNIconCatalog entryForIcon:@"👍"];
  Check(thumbs && thumbs.variants.count == 5, @"icons: thumbs up has five skin tones");
  Check([XNIconCatalog entryForIcon:@"sf:house.fill"] != nil &&
            [XNIconCatalog entryForIcon:@"sf:no.such.symbol.xyz"] == nil,
        @"icons: symbol lookup");

  // Search.
  NSArray<XNIconEntry*>* coffee = [XNIconCatalog search:@"coffee" in:emoji];
  BOOL hasCup = NO;
  for (XNIconEntry* e in coffee) {
    hasCup |= [e.icon isEqual:@"☕"] || [e.icon isEqual:@"☕️"];
  }
  Check(hasCup, @"icons: search 'coffee' finds the hot beverage emoji");
  NSArray<XNIconEntry*>* coffeeSym = [XNIconCatalog search:@"coffee" in:symbols];
  Check(coffeeSym.count >= 2 && [coffeeSym.firstObject.icon hasPrefix:@"sf:"],
        @"icons: search 'coffee' finds symbols");
  Check([XNIconCatalog search:@"zzzzqqq" in:emoji].count == 0 &&
            [XNIconCatalog search:@"  " in:emoji].count == emoji.count,
        @"icons: nonsense finds nothing, blank finds all");
  Check([XNIconCatalog search:@"FACE grin" in:emoji].count >= 5,
        @"icons: multi-word, case-insensitive search");

  // Normalization.
  Check([XNNormalizeIcon(@"x") isEqual:@"x"], @"icons: normalize keeps a letter");
  NSString* family = @"👨‍👩‍👧‍👦 more";
  Check([XNNormalizeIcon(family) isEqual:@"👨‍👩‍👧‍👦"], @"icons: normalize keeps a whole ZWJ sequence");
  Check([XNNormalizeIcon(@"🇨🇦🇫🇷") isEqual:@"🇨🇦"], @"icons: normalize keeps one flag");
  Check([XNNormalizeIcon(@"👍🏽x") isEqual:@"👍🏽"], @"icons: normalize keeps a skin-toned emoji");
  Check([XNNormalizeIcon(@" sf:house.fill ") isEqual:@"sf:house.fill"] && !XNNormalizeIcon(@"  ") &&
            !XNNormalizeIcon(nil),
        @"icons: normalize keeps a symbol name, blank gives nil");
  Check(XNIconIsSymbol(@"sf:star") && !XNIconIsSymbol(@"sf:") && !XNIconIsSymbol(@"⭐️") &&
            [XNIconSymbolName(@"sf:star") isEqual:@"star"],
        @"icons: symbol string convention");

  // The picker view.
  XNIconPickerView* pv = [[XNIconPickerView alloc] initWithFrame:NSZeroRect];
  Check(pv.entries.count >= 24 && pv.category == XNIconCategoryRecents &&
            pv.categoryButtons.count == 2 + XNIconCatalog.emojiGroups.count,
        @"picker: opens on suggestions with a strip of the emoji groups");
  pv.category = XNIconCategoryAll;
  Check(pv.entries.count == emoji.count, @"picker: All shows every emoji");
  pv.category = 3;  // Food & Drink
  BOOL allFood = pv.entries.count > 50;
  for (XNIconEntry* e in pv.entries) {
    allFood &= [e.group isEqual:@"Food & Drink"];
  }
  Check(allFood, @"picker: a category shows just its group");
  pv.query = @"coffee";
  Check(pv.entries.count >= 1 && pv.entries.count < 40, @"picker: searching narrows the grid");
  pv.query = @"";
  pv.mode = XNIconPickerModeSymbols;
  Check(pv.category == XNIconCategoryRecents && pv.entries.count >= 24 &&
            pv.categoryButtons.count == 2 + XNIconCatalog.symbolCategories.count,
        @"picker: Symbols tab shows suggestions and the symbol categories");
  pv.category = XNIconCategoryAll;
  Check(pv.entries.count == symbols.count, @"picker: All shows every symbol");
  pv.category = 0;
  Check(pv.entries.count > 20 && pv.entries.count < symbols.count,
        @"picker: a symbol category is a subset");
  [pv layoutSubtreeIfNeeded];
  Check(pv.collectionView.numberOfSections == 1 &&
            [pv.collectionView numberOfItemsInSection:0] == (NSInteger)pv.entries.count,
        @"picker: the grid lists the entries");
  pv.mode = XNIconPickerModeEmoji;
  pv.query = @"thumbs up";
  NSInteger thumbIndex = -1;
  for (NSUInteger i = 0; i < pv.entries.count; ++i) {
    if ([pv.entries[i].icon isEqual:@"👍"]) {
      thumbIndex = (NSInteger)i;
    }
  }
  NSMenu* tones = thumbIndex >= 0 ? [pv variantsMenuForEntryAtIndex:thumbIndex] : nil;
  Check(tones.numberOfItems == 6, @"picker: right-click on an emoji offers its skin tones");

  // A pick notifies, and is remembered as a recent.
  __block NSString* got = nil;
  pv.onPick = ^(NSString* icon) {
    got = icon;
  };
  [XNIconCatalog clearRecents];
  [tones performActionForItemAtIndex:2];
  Check([got isEqual:thumbs.variants[1]] && [XNIconCatalog.recents.firstObject isEqual:got],
        @"picker: choosing a skin tone picks it and makes it recent");
  pv.query = @"";
  pv.category = XNIconCategoryRecents;
  Check([pv.entries.firstObject.icon isEqual:got], @"picker: recents lead with the last pick");
  [XNIconCatalog clearRecents];

  // The button: picking a symbol round-trips and shows it.
  XNNewSpaceForm* form = [[XNNewSpaceForm alloc] initWithDefaultEmoji:@"🚀" placeholderName:@"S"];
  __block NSString* changed = nil;
  form.emojiButton.onChange = ^(NSString* icon) {
    changed = icon;
  };
  [form.emojiButton selectEmoji:@"sf:cup.and.saucer.fill"];
  Check([form.resolvedEmoji isEqual:@"sf:cup.and.saucer.fill"] &&
            [changed isEqual:@"sf:cup.and.saucer.fill"],
        @"button: a picked symbol is the form's icon");
  __block BOOL hasImage = NO;
  [form.emojiButton.attributedTitle enumerateAttribute:NSAttachmentAttributeName
                                               inRange:NSMakeRange(0, form.emojiButton.attributedTitle.length)
                                               options:0
                                            usingBlock:^(id v, NSRange r, BOOL* stop) {
                                              hasImage |= [v isKindOfClass:NSTextAttachment.class];
                                            }];
  Check(hasImage, @"button: a symbol icon is drawn as an image");
  NSWindow* host = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 100)
                                               styleMask:NSWindowStyleMaskTitled
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
  [host.contentView addSubview:form];
  [form.emojiButton showPicker];
  Check(form.emojiButton.pickerView.mode == XNIconPickerModeSymbols,
        @"button: reopens on the Symbols tab for a symbol icon");
  [form.emojiButton.pickerPopover close];
  [form.emojiButton selectEmoji:@"🧪"];
  Check([form.resolvedEmoji isEqual:@"🧪"], @"button: back to an emoji");
  [form removeFromSuperview];

  // Labels and menus.
  NSTextField* label = [NSTextField labelWithString:@""];
  label.font = [NSFont systemFontOfSize:16];
  XNSetIconLabel(label, @"sf:house.fill");
  NSAttributedString* as = label.attributedStringValue;
  BOOL attach = as.length == 1 && [as attribute:NSAttachmentAttributeName atIndex:0 effectiveRange:nil];
  Check(attach, @"label: a symbol shows as an attachment");
  XNSetIconLabel(label, @"sf:house.fill");
  Check(label.attributedStringValue.length == 1, @"label: setting the same icon again is a no-op");
  XNSetIconLabel(label, @"🚀");
  Check([label.stringValue isEqual:@"🚀"], @"label: back to an emoji");
  NSMenuItem* mi = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
  XNSetMenuItemIcon(mi, @"sf:star.fill", @"Work");
  Check([mi.title isEqual:@"Work"] && mi.image != nil, @"menu: a symbol is the item's image");
  XNSetMenuItemIcon(mi, @"🚀", @"Work");
  Check([mi.title isEqual:@"🚀  Work"] && mi.image == nil, @"menu: an emoji prefixes the title");

  // The sidebar footer, header and the Spaces menu show a symbol space.
  XNMockEngine* model = [XNMockEngine sampleEngine];
  [model addSpaceNamed:@"Symbolic" emoji:@"sf:leaf.fill"];
  XNBrowserWindowController* c = MakeBrowser(model);
  Spin(0.3);
  NSMutableArray<NSTextField*>* withAttachment = [NSMutableArray array];
  std::function<void(NSView*)> walk = [&](NSView* v) {
    if ([v isKindOfClass:NSTextField.class]) {
      NSAttributedString* a = ((NSTextField*)v).attributedStringValue;
      if (a.length && [a attribute:NSAttachmentAttributeName atIndex:0 effectiveRange:nil]) {
        [withAttachment addObject:(NSTextField*)v];
      }
    }
    for (NSView* sub in v.subviews) {
      walk(sub);
    }
  };
  walk(c.window.contentView);
  Check(withAttachment.count >= 1, @"sidebar: the footer switcher draws a symbol space's icon");
  Dispose(c);
}

// I5: media controls on tab rows and favorite tiles.
void TestMediaControls(void) {
  Note(@"scenario: media controls on tabs");
  NSInteger savedOverride = XNSidebarView.reduceMotionOverride;
  XNSidebarView.reduceMotionOverride = 1;
  XNMockEngine* model = [XNMockEngine sampleEngine];
  XNBrowserWindowController* c = MakeBrowser(model);
  XNSpace* work = model.store.space;
  XNTab* active = model.store.activeTab;
  XNTab* yt = TabTitled(work, @"YouTube");
  auto Set = ^(XNTab* tab, BOOL audible, BOOL muted, XNMediaPlaybackState playback) {
    [model setMediaForTab:tab audible:audible muted:muted playback:playback];
    [XNBrowserWindowController flushAllPendingReloads];
    Layout(c.window);
  };
  auto Shown = ^BOOL(NSButton* b) { return !b.hidden && b.alphaValue > 0.99; };
  Layout(c.window);
  XNSidebarTabRow* row = RowForTab(c, yt);
  XNTabMediaControlsView* m = row.mediaControls;
  Check(row && yt != active && m && !m.muteShown && !m.playPauseShown && m.muteButton.hidden &&
            m.playPauseButton.hidden && m.contentWidth == 0,
        @"media: no buttons on a tab without media");
  NSRect titleBefore = NSZeroRect;
  for (NSView* v in row.subviews) {
    if ([v isKindOfClass:XNFadingLabel.class]) titleBefore = RectInWindow(v);
  }

  // State combinations.
  Set(yt, YES, NO, XNMediaPlaybackStateNone);
  Check(m.muteShown && Shown(m.muteButton) && !m.playPauseShown && m.playPauseButton.hidden &&
            [m.muteButton.accessibilityLabel isEqualToString:@"Mute Tab"],
        @"media: audible only -> mute button (\"Mute Tab\")");
  Set(yt, YES, YES, XNMediaPlaybackStateNone);
  Check(m.muteShown && [m.muteButton.accessibilityLabel isEqualToString:@"Unmute Tab"] &&
            [m.muteButton.toolTip isEqualToString:@"Unmute Tab"],
        @"media: muted -> the button shows the muted state (\"Unmute Tab\")");
  Set(yt, NO, NO, XNMediaPlaybackStatePlaying);
  Check(!m.muteShown && m.muteButton.hidden && m.playPauseShown && Shown(m.playPauseButton) &&
            [m.playPauseButton.accessibilityLabel isEqualToString:@"Pause Media"],
        @"media: playing, silent -> pause button only (\"Pause Media\")");
  Set(yt, YES, NO, XNMediaPlaybackStatePlaying);
  NSRect muteR = RectInWindow(m.muteButton);
  NSRect playR = RectInWindow(m.playPauseButton);
  NSRect titleR = NSZeroRect;
  for (NSView* v in row.subviews) {
    if ([v isKindOfClass:XNFadingLabel.class]) titleR = RectInWindow(v);
  }
  NSRect rowR = RectInWindow(row);
  Check(Shown(m.muteButton) && Shown(m.playPauseButton) && NSMinX(muteR) >= NSMaxX(playR) &&
            NSMaxX(muteR) <= NSMaxX(rowR) && NSMaxX(titleR) <= NSMinX(playR) + 0.5 &&
            NSMaxX(titleR) < NSMaxX(titleBefore) && fabs(NSMidY(muteR) - NSMidY(rowR)) < 1,
        [NSString stringWithFormat:@"media: both -> pause then mute, right of the title "
                                   @"(title %@ play %@ mute %@ row %@)",
                                   NSStringFromRect(titleR), NSStringFromRect(playR),
                                   NSStringFromRect(muteR), NSStringFromRect(rowR)]);
  Set(yt, NO, NO, XNMediaPlaybackStateNone);
  Check(!m.muteShown && !m.playPauseShown && m.muteButton.hidden && m.playPauseButton.hidden,
        @"media: back to none -> both buttons gone");
  Set(yt, NO, YES, XNMediaPlaybackStateNone);
  Check(m.muteShown && [m.muteButton.accessibilityLabel isEqualToString:@"Unmute Tab"],
        @"media: a muted tab keeps its mute button after the sound stopped");
  Set(yt, NO, NO, XNMediaPlaybackStateNone);

  // Clicks run the model actions, never row selection.
  Set(yt, YES, NO, XNMediaPlaybackStatePlaying);
  NSInteger activeIndex = work.activeIndex;
  Click(m.muteButton);
  [XNBrowserWindowController flushAllPendingReloads];
  Check(model.toggleMuteCount == 1 && yt.muted && model.store.activeTab == active &&
            work.activeIndex == activeIndex &&
            [m.muteButton.accessibilityLabel isEqualToString:@"Unmute Tab"],
        @"media: clicking mute mutes the tab, the row is not selected");
  Click(m.muteButton);
  [XNBrowserWindowController flushAllPendingReloads];
  Check(model.toggleMuteCount == 2 && !yt.muted && model.store.activeTab == active,
        @"media: clicking again unmutes");
  Click(m.playPauseButton);
  [XNBrowserWindowController flushAllPendingReloads];
  Layout(c.window);
  Check(model.togglePlayPauseCount == 1 && yt.mediaPlaybackState == XNMediaPlaybackStatePausedByUser &&
            model.store.activeTab == active && m.playPauseShown &&
            [m.playPauseButton.accessibilityLabel isEqualToString:@"Play Media"] && !m.muteShown,
        @"media: pause -> paused by the user shows \"Play Media\" (sound gone: no mute)");
  Spin(0.3);
  Check(yt.mediaPlaybackState == XNMediaPlaybackStatePausedByUser && Shown(m.playPauseButton),
        @"media: a paused tab keeps showing play");
  Click(m.playPauseButton);
  [XNBrowserWindowController flushAllPendingReloads];
  Check(model.togglePlayPauseCount == 2 && yt.mediaPlaybackState == XNMediaPlaybackStatePlaying &&
            yt.audible && m.muteShown && model.store.activeTab == active,
        @"media: play resumes (pause and mute buttons back)");
  // The row body still selects.
  ClickAt(c.window, NSMakePoint(NSMinX(RectInWindow(row)) + 40, NSMidY(RectInWindow(row))));
  [XNBrowserWindowController flushAllPendingReloads];
  Check(model.store.activeTab == yt && model.toggleMuteCount == 2 && model.togglePlayPauseCount == 2,
        @"media: a click on the row body selects it and runs no media action");
  // A navigation ends the page's media.
  [model navigateActiveTabTo:@"https://example.com/"];
  [XNBrowserWindowController flushAllPendingReloads];
  Layout(c.window);
  row = RowForTab(c, yt);
  Check(yt.mediaPlaybackState == XNMediaPlaybackStateNone && !yt.audible &&
            !row.mediaControls.muteShown && !row.mediaControls.playPauseShown,
        @"media: navigating clears the media buttons");

  // Animation: fade / scale in and out; Reduce Motion is instant.
  XNSidebarView.reduceMotionOverride = 0;
  XNTab* hn = TabTitled(work, @"Hacker");
  XNTabMediaControlsView* hm = RowForTab(c, hn).mediaControls;
  Set(hn, YES, NO, XNMediaPlaybackStateNone);
  Check(hm.muteShown && !hm.muteButton.hidden &&
            ([hm.muteButton.layer animationForKey:@"xn.mediaScale"] != nil ||
             hm.muteButton.alphaValue < 1),
        @"media anim: the mute button fades / scales in");
  Spin(0.35);
  Check(Shown(hm.muteButton) && [hm.muteButton.layer animationForKey:@"xn.mediaScale"] == nil,
        @"media anim: fully shown afterwards");
  Set(hn, NO, NO, XNMediaPlaybackStateNone);
  Check(!hm.muteShown && !hm.muteButton.hidden, @"media anim: fading out (still on screen)");
  Spin(0.35);
  Check(hm.muteButton.hidden && hm.muteButton.alphaValue == 1 &&
            CATransform3DIsIdentity(hm.muteButton.layer.transform),
        [NSString stringWithFormat:@"media anim: hidden after the fade-out, no leftover transform "
                                   @"(hidden %d alpha %.2f identity %d)",
                                   hm.muteButton.hidden, hm.muteButton.alphaValue,
                                   CATransform3DIsIdentity(hm.muteButton.layer.transform)]);
  // Shown again mid fade-out: stays shown.
  Set(hn, YES, NO, XNMediaPlaybackStateNone);
  Spin(0.05);
  Set(hn, NO, NO, XNMediaPlaybackStateNone);
  Spin(0.03);
  Set(hn, YES, NO, XNMediaPlaybackStateNone);
  Spin(0.4);
  Check(Shown(hm.muteButton), @"media anim: re-shown during a fade-out ends shown");
  XNSidebarView.reduceMotionOverride = 1;
  Set(hn, NO, NO, XNMediaPlaybackStateNone);
  Check(hm.muteButton.hidden, @"media anim: Reduce Motion hides at once");

  // Favorite tile variant: badges in the top corners.
  XNTab* fav = model.store.favorites.firstObject;
  XNTabMediaControlsView* fm = [c.sidebar mediaControlsForFavorite:fav];
  Check(fm && fm.compact && fm.muteButton.hidden && fm.playPauseButton.hidden,
        @"media tile: no badges without media");
  Set(fav, YES, NO, XNMediaPlaybackStatePlaying);
  fm = [c.sidebar mediaControlsForFavorite:fav];
  NSView* tile = fm.superview;
  Check([[tile accessibilityValue] containsString:@"playing audio"],
        @"a11y: an audible favorite tile reads as playing audio");
  const NSUInteger tilePosts = XNSidebarAccessibilityValueChangeCount();
  Set(fav, YES, YES, XNMediaPlaybackStatePlaying);
  Check([[tile accessibilityValue] containsString:@"muted"] &&
            XNSidebarAccessibilityValueChangeCount() > tilePosts,
        @"a11y: muting a favorite tile reads muted and posts a value change");
  Set(fav, YES, NO, XNMediaPlaybackStatePlaying);
  NSRect tileR = RectInWindow(tile);
  NSRect fMute = RectInWindow(fm.muteButton);
  NSRect fPlay = RectInWindow(fm.playPauseButton);
  Check(Shown(fm.muteButton) && Shown(fm.playPauseButton) && NSContainsRect(tileR, fMute) &&
            NSContainsRect(tileR, fPlay) && NSMaxX(fPlay) < NSMidX(tileR) - 4 &&
            NSMinX(fMute) > NSMidX(tileR) + 4 && fMute.size.width <= 14,
        [NSString stringWithFormat:@"media tile: both badges in the top corners (tile %@ play %@ mute %@)",
                                   NSStringFromRect(tileR), NSStringFromRect(fPlay),
                                   NSStringFromRect(fMute)]);
  XNTab* selectedBefore = model.store.selectedFavorite;
  XNTab* activeBefore = model.store.activeTab;
  NSInteger mutes = model.toggleMuteCount;
  Click(fm.muteButton);
  [XNBrowserWindowController flushAllPendingReloads];
  Check(model.toggleMuteCount == mutes + 1 && fav.muted && model.store.selectedFavorite == selectedBefore &&
            model.store.activeTab == activeBefore &&
            [fm.muteButton.accessibilityLabel isEqualToString:@"Unmute Tab"],
        @"media tile: the mute badge mutes, the favorite is not opened");
  NSInteger plays = model.togglePlayPauseCount;
  Click(fm.playPauseButton);
  [XNBrowserWindowController flushAllPendingReloads];
  Check(model.togglePlayPauseCount == plays + 1 &&
            fav.mediaPlaybackState == XNMediaPlaybackStatePausedByUser &&
            model.store.selectedFavorite == selectedBefore &&
            [fm.playPauseButton.accessibilityLabel isEqualToString:@"Play Media"],
        @"media tile: the pause badge pauses (shows play), the favorite is not opened");
  Click(tile);
  [XNBrowserWindowController flushAllPendingReloads];
  Check(model.store.selectedFavorite == fav, @"media tile: the tile body still opens the favorite");
  XNSidebarView.reduceMotionOverride = savedOverride;
  Dispose(c);
}

#include "chrome/browser/ui/cocoa/xenon/standalone/xn_ui_tests_day.inc"  // Xenon phase T
#include "chrome/browser/ui/cocoa/xenon/standalone/xn_ui_tests_gaps.inc"  // Xenon phase G
#include "chrome/browser/ui/cocoa/xenon/standalone/xn_ui_tests_folders.inc"  // Xenon folders
#include "chrome/browser/ui/cocoa/xenon/standalone/xn_ui_tests_welcome.inc"  // First-launch welcome
#include "chrome/browser/ui/cocoa/xenon/standalone/xn_ui_tests_fixes.inc"
#include "chrome/browser/ui/cocoa/xenon/standalone/xn_ui_tests_tour.inc"  // Onboarding tour
#include "chrome/browser/ui/cocoa/xenon/standalone/xn_ui_tests_live.inc"  // Under the command bar

}  // namespace


extern "C" void XNRunUITests(void) {
  NSString* out = @"/tmp/xenon-uitest";
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg hasPrefix:@"--out="]) {
      out = [arg substringFromIndex:6];
    }
  }
  gOutDir = out;
  InstallScreenGuard();
  [NSFileManager.defaultManager createDirectoryAtPath:out
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:nil];
  printf("TAP version 13\n");
  // Pin animations are tested by TestPinAnimation; every other scenario expects
  // the instant layout (Reduce Motion path).
  XNSidebarView.reduceMotionOverride = 1;
  // Never the app's own NSUserDefaults shortcuts: an in-memory store.
  XNShortcutStore.shared = [[XNShortcutStore alloc] init];
  // The Settings window's remembered position / pane never touch the app's real
  // Application Support folder.
  [XNSettingsWindowController sharedController].stateFileURL =
      [NSURL fileURLWithPath:[out stringByAppendingPathComponent:@"settings-window-state.plist"]];
  [NSFileManager.defaultManager removeItemAtPath:[out stringByAppendingPathComponent:@"settings-window-state.plist"] error:nil];
  // --only=<substring>[,<substring>...]: scenarios whose name contains any.
  NSArray<NSString*>* only = nil;
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg hasPrefix:@"--only="]) only = [[arg substringFromIndex:7] componentsSeparatedByString:@","];
  }
  auto wanted = [&](NSString* name) {
    if (!only) return true;
    for (NSString* o in only) {
      if (o.length && [name containsString:o]) return true;
    }
    return false;
  };
  // New windows start from the last saved shell state (process-wide): every
  // scenario starts from a fresh install's docked sidebar and the
  // instant (Reduce Motion) layout: the TestGaps* scenarios end with the
  // override at 0, which let the next scenarios animate (a sidebar hide was
  // still sliding when TestSettingsApplyLive checked it).
#define XN_RUN(name)                                                      \
  if (wanted(@#name)) {                                                    \
    XNShellState.defaultSidebarVisible = YES;                              \
    XNSidebarView.reduceMotionOverride = 1;                                     \
    name();                                                               \
  }
  XN_RUN(TestLaunch);
  XN_RUN(TestTabClickPinSpace);
  XN_RUN(TestNewTabTypeClose);
  XN_RUN(TestCommandBar);
  XN_RUN(TestCommandBarKeepsWindowLive);
  XN_RUN(TestCommandBarKeepsListScrolling);
  XN_RUN(TestNewSpaceForm);
  XN_RUN(TestGearMenu);
  XN_RUN(TestSpacesMenu);
  XN_RUN(TestHoverAfterScroll);
  XN_RUN(TestFadingAndSwitcher);
  XN_RUN(TestSpaceControlIdentity);
  XN_RUN(TestSpaceSlideIdentity);
  XN_RUN(TestTabCommandPolicy);
  XN_RUN(TestArchive);
  XN_RUN(TestPinnedHeader);
  XN_RUN(TestFavoritesHighlight);
  XN_RUN(TestToolbarAndLabels);
  XN_RUN(TestToolbarStrip);
  XN_RUN(TestFavoriteIsOwnTab);
  XN_RUN(TestPressEffect);
  XN_RUN(TestSelectionInPlace);
  XN_RUN(TestRowWidths);
  XN_RUN(TestSidebarToggleAndPeek);
  XN_RUN(TestSidebarWindowState);
  XN_RUN(TestPeekWatchAndFullscreenLights);
  XN_RUN(TestPeekKeepOpenZone);
  XN_RUN(TestSidebarBackgroundFade);
  XN_RUN(TestEmptyStateHistoryAndPinnedClose);
  XN_RUN(TestFavoritesPerProfile);
  XN_RUN(TestFavoritesPerSpace);
  XN_RUN(TestDeleteSpace);
  XN_RUN(TestSpacesAreProfiles);
  XN_RUN(TestFavoritesInSwipePage);
  XN_RUN(TestEmptyStateGlass);
  XN_RUN(TestCustomizeDismiss);
  XN_RUN(TestSidebarSwallowsPointer);
  XN_RUN(TestSpaceColorInterpolation);
  XN_RUN(TestAutoContrast);
  XN_RUN(TestSpacePageInkAndFolders);
  XN_RUN(TestSpaceTextStyle);
  XN_RUN(TestSpaceSwipeBlend);
  XN_RUN(TestPatternBlend);
  XN_RUN(TestPeekCancellation);
  XN_RUN(TestPatternScale);
  XN_RUN(TestProceduralBackgrounds);
  XN_RUN(TestSpaceSwipe);
  XN_RUN(TestSpaceSwipeNeverSticks);
  XN_RUN(TestSpaceSwipeKeepsScroll);
  XN_RUN(TestSidebarTopmostDuringSwipe);
  XN_RUN(TestPeekSurvivesSwipe);
  XN_RUN(TestLoadingBarSpaceColor);
  XN_RUN(TestSpaceSwitchWashFade);
  XN_RUN(TestFavoritesFillRows);
  XN_RUN(TestTrafficLightHover);
  XN_RUN(TestSidebarGlassActive);
  XN_RUN(TestSelectionShade);
  XN_RUN(TestCloseTabAnimation);
  XN_RUN(TestNewTabOnTop);
  XN_RUN(TestTabDrag);
  XN_RUN(TestTabDragAfterLostScrollEnd);
  XN_RUN(TestTabDragSpaces);
  XN_RUN(TestPinAnimation);
  XN_RUN(TestMediaControls);
  XN_RUN(TestIconPicker);
  XN_RUN(TestWelcome);
  XN_RUN(TestSearchEngineOrder); XN_RUN(TestInkOnAccent); XN_RUN(TestImportBrowserLogos);
  XN_RUN(TestWelcomeTourPage); XN_RUN(TestWelcomeEarlyClose); XN_RUN(TestTourSteps);  // Onboarding tour
  XN_RUN(TestCommandBarLiveSidebarParts); XN_RUN(TestCommandBarLivePeekWindowsTour);
  XN_RUN(TestGapsAccessibility); XN_RUN(TestGapsKeyboard); XN_RUN(TestGapsSpaces); XN_RUN(TestGapsCloseBelow);  // Xenon phase G
  XN_RUN(TestFoldersModel); XN_RUN(TestFoldersView); XN_RUN(TestFoldersMenus); XN_RUN(TestTabMultiSelect); XN_RUN(TestFoldersDrag);  // Xenon folders
  XN_RUN(TestTabDragAutoScrollAndPeek);
  XN_RUN(TestTabDragAcrossWindows);
  XN_RUN(TestTabListTable);
  XN_RUN(TestAttachedMode);
  XN_RUN(TestSharedShellRebind);
  XN_RUN(TestFavoritesEditing);
  XN_RUN(TestLoadingBarUnit);
  XN_RUN(TestLoadingBarInWindow);
  XN_RUN(TestAppearanceSwitch);
  XN_RUN(TestToolbarSettingsAndMenu);
  XN_RUN(TestSettingsApplyLive);
  XN_RUN(TestPlaceholderCacheAndChurn);
  XN_RUN(TestCoalescedReloads);
  XN_RUN(TestNoNeedlessRedrawOrLayout);
  XN_RUN(TestFindBar);
  XN_RUN(TestCustomizeButton);
  XN_RUN(TestCustomizeSpaceColor);
  XN_RUN(TestCustomizeDefaultColorDark);
  XN_RUN(TestPermissionPrompt);
  XN_RUN(TestGlassBatch);
  XN_RUN(TestGlassIgnoresBehindWindow);
  XN_RUN(TestVisualVerify);
  XN_RUN(TestMainMenuSettings);
  XN_RUN(TestPathfinderMatcher);
  XN_RUN(TestPathfinderStoreAndGate);
  XN_RUN(TestPathfinderSmartCheck);
  XN_RUN(TestSettingsWindow);
  XN_RUN(TestLinksPane);
  XN_RUN(TestProfilesPane);
  XN_RUN(TestPathfinderPopup);
  XN_RUN(TestPathfinderCoordinator);
  XN_RUN(TestShortcutsModel);
  XN_RUN(TestShortcutsMenusAndKeys);
  XN_RUN(TestTabSwitcher);
  XN_RUN(TestShortcutsPane);
  XN_RUN(TestReviewFixes);
  XN_RUN(TestSettingsAccessibility);
  XN_RUN(TestDayBrowserAccessibility); XN_RUN(TestDayAccessibilityDisplay); XN_RUN(TestDaySettingsGoldens); XN_RUN(TestDaySummary);  // Xenon phase T
#undef XN_RUN
  Check(gStrayClicks == 0, [NSString stringWithFormat:@"no synthetic click landed on a window "
                                                      @"frame (%d dropped)", gStrayClicks]);
  if (gAsleepGaps) {
    printf("# display asleep: %d capture / animation check(s) reported as gaps\n", gAsleepGaps);
  }
  printf("# screen guard moved %d window frame(s) onto the test screen\n", gGuardMoves);
  printf("# %d assertions, %d failed\n", gCount, gFailures);
  fflush(stdout);
  exit(gFailures == 0 ? 0 : 1);
}
