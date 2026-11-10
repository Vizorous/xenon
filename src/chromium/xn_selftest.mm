// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest.h"

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include <objc/runtime.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <initializer_list>
#include <vector>

#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/current_thread.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/app/chrome_command_ids.h"
#include "base/files/file_path.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/bookmarks/bookmark_model_factory.h"
#include "components/bookmarks/browser/bookmark_model.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/views/extensions/extension_popup.h"
#include "chrome/browser/ui/views/page_info/page_info_bubble_view_base.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_services.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/views/frame/multi_contents_view.h"
#include "ui/gfx/geometry/rounded_corners_f.h"
#include "ui/views/view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/common/page_type.h"
#include "content/public/browser/web_contents.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/views/bubble/bubble_dialog_delegate_view.h"
#include "ui/views/widget/widget.h"
#include "url/gurl.h"

// Private routing of the attached controller (its local event monitor);
// [NSWindow sendEvent:] bypasses monitors, so the test offers events itself.
@interface XNBrowserWindowController (XNSelfTest)
- (BOOL)interceptEvent:(NSEvent*)event;
@end

namespace xenon {

namespace {

constexpr char kSwitch[] = "xenon-selftest";
// URL of a small file served over HTTP: the downloads scenario fetches it.
constexpr char kDownloadSwitch[] = "xenon-selftest-download-url";
// Name of an unpacked extension loaded with --load-extension.
NSString* const kTestExtensionName = @"Xenon Test Extension";
NSString* const kBadgeExtensionName = @"Xenon Badge Extension";
// Robustness extensions (/tmp/xenon-test-ext-{spin,noicon,disabled}).
NSString* const kSpinExtensionName = @"Xenon Robust Spin Extension";
NSString* const kNoIconExtensionName = @"Xenon Robust NoIcon Extension";
NSString* const kDisabledExtensionName = @"Xenon Robust Disabled Extension";
// A page served over HTTP with a <link rel=icon>.
constexpr char kFaviconSwitch[] = "xenon-selftest-favicon-url";
// Base URL (http://host:port/) serving ac-{quokka,narwhal,pangolin,wombat}.html
// for the autocomplete scenario.
constexpr char kAutocompleteSwitch[] = "xenon-selftest-autocomplete-base";

int g_count = 0;
int g_failures = 0;
NSString* g_out_dir = @"/tmp/xenon-selftest";
BOOL g_saw_loading = NO;

void Check(bool ok, NSString* name) {
  ++g_count;
  if (!ok) {
    ++g_failures;
  }
  fprintf(stderr, "XENON-SELFTEST %s: %d - %s\n", ok ? "PASS" : "FAIL", g_count,
          name.UTF8String);
  fflush(stderr);
}

void Note(NSString* text) {
  fprintf(stderr, "XENON-SELFTEST # %s\n", text.UTF8String);
  fflush(stderr);
}

void Spin(NSTimeInterval seconds) {
  [NSRunLoop.currentRunLoop
      runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

bool WaitFor(bool (^condition)(void), NSTimeInterval timeout) {
  NSDate* end = [NSDate dateWithTimeIntervalSinceNow:timeout];
  while (!condition()) {
    if ([end timeIntervalSinceNow] < 0) {
      return false;
    }
    Spin(0.05);
  }
  return true;
}

// No activation during the run: the browser must never steal focus from
// whoever is using the Mac (new windows ask AppKit to activate the app).
void DisableActivation() {
  IMP noop1 = imp_implementationWithBlock(^(id self, BOOL flag) {
  });
  IMP noop0 = imp_implementationWithBlock(^(id self) {
  });
  if (Method m = class_getInstanceMethod(
          NSApplication.class, @selector(activateIgnoringOtherApps:))) {
    method_setImplementation(m, noop1);
  }
  if (Method m = class_getInstanceMethod(NSApplication.class,
                                         @selector(activate))) {
    method_setImplementation(m, noop0);
  }
  IMP noopOptions = imp_implementationWithBlock(
      ^BOOL(id self, NSApplicationActivationOptions options) {
        return NO;
      });
  if (Method m = class_getInstanceMethod(NSRunningApplication.class,
                                         @selector(activateWithOptions:))) {
    method_setImplementation(m, noopOptions);
  }
}

void Collect(NSView* root, Class cls, NSMutableArray* out) {
  if (!cls) {
    return;
  }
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

NSRect RectInWindow(NSView* v) {
  return [v convertRect:v.bounds toView:nil];
}

NSPoint CenterInWindow(NSView* view) {
  NSRect r = RectInWindow(view);
  return NSMakePoint(NSMidX(r), NSMidY(r));
}

NSView* FrameView(NSWindow* w) {
  return w.contentView.superview;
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

// What the attached controller's local event monitor would do, then the
// window. Never through the window server.
void Send(XNBrowserWindowController* c, NSEvent* e) {
  if ([c interceptEvent:e]) {
    return;
  }
  [c.window sendEvent:e];
}

void ClickAt(XNBrowserWindowController* c, NSPoint p) {
  NSWindow* w = c.window;
  NSView* hit = [FrameView(w) hitTest:p];
  Note([NSString stringWithFormat:@"click %@ -> %@ (%@)", NSStringFromPoint(p),
                                  hit.className,
                                  [hit isKindOfClass:NSButton.class]
                                      ? ((NSButton*)hit).toolTip
                                      : @""]);
  // Controls track inside mouseDown: queue the up in-process first.
  NSEvent* up = MouseEvent(w, NSEventTypeLeftMouseUp, p);
  [NSApp postEvent:up atStart:NO];
  Send(c, MouseEvent(w, NSEventTypeLeftMouseDown, p));
  NSEvent* leftover = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp
                                         untilDate:nil
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
  if (leftover) {
    Send(c, leftover);
  }
  Spin(0.1);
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

NSTextView* FieldEditor(NSWindow* w) {
  NSResponder* fr = w.firstResponder;
  return [fr isKindOfClass:NSTextView.class] && [(NSTextView*)fr isFieldEditor]
             ? (NSTextView*)fr
             : nil;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#pragma clang diagnostic ignored "-Wunguarded-availability"
#pragma clang diagnostic ignored "-Wunguarded-availability-new"
void Snapshot(NSWindow* w, NSString* name) {
  Spin(0.5);
  CGImageRef image = CGWindowListCreateImage(
      CGRectNull, kCGWindowListOptionIncludingWindow,
      (CGWindowID)w.windowNumber, kCGWindowImageBoundsIgnoreFraming);
  if (!image) {
    Note([NSString stringWithFormat:@"snapshot %@: no image", name]);
    return;
  }
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
  CGImageRelease(image);
  NSData* png = [rep representationUsingType:NSBitmapImageFileTypePNG
                                  properties:@{}];
  NSString* path = [g_out_dir
      stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
  [png writeToFile:path atomically:YES];
  Note([NSString stringWithFormat:@"snapshot %@", path]);
}
#pragma clang diagnostic pop

// A test page: |name| is its title; a click sets the title to "clicked", a
// scroll to "scrolled".
NSString* PageURL(NSString* name, NSString* color) {
  return [NSString
      stringWithFormat:
          @"data:text/html,<title>%@</title><body%%20style='margin:0;height:"
          @"5000px;background:%@'%%20onclick=\"document.title='clicked'\">"
          @"<h1>%@</h1><script>onscroll=()=>{document.title='scrolled'}"
          @"</script>",
          name, color, name];
}

std::string ActiveTitle(TabStripModel* strip) {
  content::WebContents* contents = strip->GetActiveWebContents();
  return contents ? base::UTF16ToUTF8(contents->GetTitle()) : std::string();
}

std::string ActiveURL(TabStripModel* strip) {
  content::WebContents* contents = strip->GetActiveWebContents();
  return contents ? contents->GetVisibleURL().spec() : std::string();
}

bool ActiveDoneLoading(TabStripModel* strip) {
  content::WebContents* contents = strip->GetActiveWebContents();
  return contents && !contents->IsLoading();
}

// Visible tab rows of the current space, top first.
NSArray<XNSidebarTabRow*>* TabRows(XNBrowserWindowController* c) {
  NSMutableArray* rows = [NSMutableArray array];
  for (XNSidebarTabRow* row in ViewsOfClass(c.sidebar, XNSidebarTabRow.class)) {
    if (row.window && !row.hiddenOrHasHiddenAncestor) {
      [rows addObject:row];
    }
  }
  return [rows sortedArrayUsingComparator:^NSComparisonResult(
                   XNSidebarTabRow* a, XNSidebarTabRow* b) {
    CGFloat ya = CenterInWindow(a).y, yb = CenterInWindow(b).y;
    return ya < yb ? NSOrderedDescending : NSOrderedAscending;
  }];
}

// The tab strip's contents, in strip order, as titles.
NSString* StripTitles(TabStripModel* strip) {
  NSMutableArray* t = [NSMutableArray array];
  for (int i = 0; i < strip->count(); ++i) {
    [t addObject:base::SysUTF16ToNSString(strip->GetWebContentsAt(i)->GetTitle())];
  }
  return [t componentsJoinedByString:@","];
}

NSString* RowTitles(XNBrowserWindowController* c) {
  NSMutableArray* t = [NSMutableArray array];
  for (XNSidebarTabRow* row in TabRows(c)) {
    [t addObject:row.tab.title ?: @""];
  }
  return [t componentsJoinedByString:@","];
}

NSButton* ButtonWithToolTip(NSView* root, NSString* tip) {
  for (NSButton* b in ViewsOfClass(root, NSButton.class)) {
    if ([b.toolTip isEqualToString:tip]) {
      return b;
    }
  }
  return nil;
}

NSButton* ButtonWithAction(NSView* root, SEL action) {
  for (NSButton* b in ViewsOfClass(root, NSButton.class)) {
    if (b.action == action) {
      return b;
    }
  }
  return nil;
}

NSString* OmniboxText(XNBrowserWindowController* c) {
  NSMutableArray* parts = [NSMutableArray array];
  for (NSTextField* f in ViewsOfClass(c.toolbar.omnibox, NSTextField.class)) {
    if (!f.hiddenOrHasHiddenAncestor && f.stringValue.length) {
      [parts addObject:f.stringValue];
    }
  }
  return [parts componentsJoinedByString:@"|"];
}

// Opens the command bar with Cmd+T's command, types |text| (first characters
// as key events, the rest inserted) and presses Enter.
void CommandBarOpen(XNBrowserWindowController* c,
                    BrowserWindowInterface* b,
                    int command,
                    NSString* text) {
  chrome::ExecuteCommand(b, command);
  Spin(0.3);
  NSTextView* fe = FieldEditor(c.window);
  if (!fe) {
    Note(@"command bar: no field editor");
    return;
  }
  [fe selectAll:nil];
  NSUInteger typed = std::min<NSUInteger>(text.length, 4);
  TypeString(c.window, [text substringToIndex:typed]);
  if (typed < text.length) {
    // Replaces an inline autocompletion (selected) if there is one.
    [fe insertText:[text substringFromIndex:typed]
        replacementRange:fe.selectedRange];
  }
  Spin(0.1);
  KeyPress(c.window, @"\r", 36);
  Spin(0.2);
}

// The visible page view (RenderWidgetHostViewCocoa) in window coordinates:
// where Chromium's layout put the web contents.
NSRect PageRect(NSWindow* w) {
  NSView* rwhv = nil;
  for (NSView* v in ViewsOfClass(w.contentView,
                                 NSClassFromString(@"RenderWidgetHostViewCocoa"))) {
    if (!v.hiddenOrHasHiddenAncestor) {
      rwhv = v;
    }
  }
  return rwhv ? RectInWindow(rwhv) : NSZeroRect;
}

// ⌃⌘S, offered like a real key event (local monitor first, then window).
void ToggleShortcut(XNBrowserWindowController* c) {
  for (NSEventType type : {NSEventTypeKeyDown, NSEventTypeKeyUp}) {
    Send(c, [NSEvent keyEventWithType:type
                             location:NSZeroPoint
                        modifierFlags:NSEventModifierFlagCommand |
                                      NSEventModifierFlagControl
                            timestamp:NSProcessInfo.processInfo.systemUptime
                         windowNumber:c.window.windowNumber
                              context:nil
                           characters:@"\x13"
          charactersIgnoringModifiers:@"s"
                            isARepeat:NO
                              keyCode:1]);
  }
}

NSString* RectString(NSRect r) {
  return NSStringFromRect(r);
}

NSView* PopoverView(XNBrowserWindowController* c) {
  return c.toolbar.popover.contentViewController.view;
}

BOOL ViewHasLabel(NSView* root, NSString* text) {
  for (NSTextField* f in ViewsOfClass(root, NSTextField.class)) {
    if ([f.stringValue isEqualToString:text]) {
      return YES;
    }
  }
  return NO;
}

XNExtensionAction* ExtensionNamed(id<XNBrowserModelProtocol> model, NSString* name) {
  for (XNExtensionAction* a in model.extensionActions) {
    if ([a.name isEqualToString:name]) {
      return a;
    }
  }
  return nil;
}

XNExtensionAction* TestExtension(id<XNBrowserModelProtocol> model) {
  return ExtensionNamed(model, kTestExtensionName);
}

BOOL ColorsMatch(NSColor* a, NSColor* b) {
  NSColor* x = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  NSColor* y = [b colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  return x && y && fabs(x.redComponent - y.redComponent) < 0.02 &&
         fabs(x.greenComponent - y.greenComponent) < 0.02 &&
         fabs(x.blueComponent - y.blueComponent) < 0.02;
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

void SnapshotAppearances(NSWindow* w, NSString* name) {
  NSAppearance* saved = NSApp.appearance;
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  Spin(0.3);
  Snapshot(w, [name stringByAppendingString:@"-light"]);
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  Spin(0.3);
  Snapshot(w, [name stringByAppendingString:@"-dark"]);
  NSApp.appearance = saved;
  Spin(0.2);
}

// Colour of the window snapshot at |p| (window coordinates, y up).
struct Pixel {
  int r = -1, g = -1, b = -1;
  bool Near(const Pixel& o, int tolerance = 6) const {
    return r >= 0 && o.r >= 0 && std::abs(r - o.r) <= tolerance &&
           std::abs(g - o.g) <= tolerance && std::abs(b - o.b) <= tolerance;
  }
  NSString* String() const {
    return [NSString stringWithFormat:@"#%02x%02x%02x", r, g, b];
  }
};

Pixel PixelAt(NSBitmapImageRep* rep, NSWindow* w, NSPoint p) {
  Pixel px;
  if (!rep) {
    return px;
  }
  const CGFloat scale = rep.pixelsWide / NSWidth(w.frame);
  NSInteger x = std::lround(p.x * scale);
  NSInteger y = std::lround((NSHeight(w.frame) - p.y) * scale);
  if (x < 0 || y < 0 || x >= rep.pixelsWide || y >= rep.pixelsHigh) {
    return px;
  }
  NSColor* color = [[rep colorAtX:x y:y]
      colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  px.r = std::lround(color.redComponent * 255);
  px.g = std::lround(color.greenComponent * 255);
  px.b = std::lround(color.blueComponent * 255);
  return px;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#pragma clang diagnostic ignored "-Wunguarded-availability"
#pragma clang diagnostic ignored "-Wunguarded-availability-new"
NSBitmapImageRep* WindowImage(NSWindow* w) {
  CGImageRef image = CGWindowListCreateImage(
      CGRectNull, kCGWindowListOptionIncludingWindow,
      (CGWindowID)w.windowNumber, kCGWindowImageBoundsIgnoreFraming);
  if (!image) {
    return nil;
  }
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
  CGImageRelease(image);
  return rep;
}
#pragma clang diagnostic pop

// A page reporting its CSS viewport in its title ("vp<width>x<height>").
NSString* ViewportPageURL() {
  return @"data:text/html,<title>vp</title><body%20style='margin:0;height:"
         @"5000px;background:white'><script>f=()=>{document.title='vp'+"
         @"innerWidth+'x'+innerHeight};onresize=f;f()</script>";
}

// Chromium's own page frame under Xenon: Helium's rounded frame is off
// and the page's corners are square on top, the hole's radius at the bottom.
MultiContentsView* FindMultiContentsView(views::View* view) {
  if (auto* mcv = views::AsViewClass<MultiContentsView>(view)) {
    return mcv;
  }
  for (views::View* child : view->children()) {
    if (auto* mcv = FindMultiContentsView(child)) {
      return mcv;
    }
  }
  return nullptr;
}

// The page geometry contract: Chromium's contents view exactly fills
// Xenon's page rect (below the strip, down to the window inset), the
// page's CSS viewport is that size (so the bottom of a scrolled page is
// visible), and the backdrop hole has that rect with a square top and
// rounded bottom corners (checked on a light window snapshot, where the
// backdrop and the hole differ).
void CheckPageGeometry(XenonWindow* xw,
                       TabStripModel* strip,
                       NSString* label) {
  XNBrowserWindowController* c = xw->controller();
  NSWindow* w = c.window;
  [w.contentView.superview layoutSubtreeIfNeeded];
  Spin(0.4);
  const NSRect page = PageRect(w);
  const NSRect hole = RectInWindow(c.webContentsContainer.superview);
  const NSRect bar = RectInWindow(c.toolbar);
  const NSRect root = RectInWindow(c.sidebar.superview);
  auto near = [](CGFloat a, CGFloat b) { return std::fabs(a - b) <= 1; };
  Check(NSWidth(page) > 0 && near(NSMinX(page), NSMinX(hole)) &&
            near(NSMaxX(page), NSMaxX(hole)) &&
            near(NSMinY(page), NSMinY(hole)) && near(NSMaxY(page), NSMaxY(hole)),
        [NSString stringWithFormat:@"%@: contents view = page rect (contents %@, "
                                   @"page %@)",
                                   label, RectString(page), RectString(hole)]);
  Check(near(NSMaxY(page), NSMinY(bar)) &&
            near(NSMinY(page), NSMinY(root) + kXNChromeInset) &&
            near(NSMaxX(page), NSMaxX(root) - kXNChromeInset),
        [NSString stringWithFormat:@"%@: contents top = strip bottom (%g / %g), "
                                   @"bottom = window inset (%g)",
                                   label, NSMaxY(page), NSMinY(bar),
                                   NSMinY(page) - NSMinY(root)]);
  NSString* viewport =
      [NSString stringWithFormat:@"vp%dx%d", (int)std::lround(NSWidth(hole)),
                                 (int)std::lround(NSHeight(hole))];
  if (ActiveTitle(strip).rfind("vp", 0) == 0) {
    WaitFor(^{ return ActiveTitle(strip) == viewport.UTF8String; }, 3);
    Check(ActiveTitle(strip) == viewport.UTF8String,
          [NSString stringWithFormat:@"%@: CSS viewport = page rect (%s, want %@)",
                                     label, ActiveTitle(strip).c_str(), viewport]);
  }

  if (xw) {
    MultiContentsView* mcv = FindMultiContentsView(xw->browser_view());
    const float r = xw->GetContentsCornerRadius();
    Check(mcv && !mcv->ShouldUseRoundedFrame() &&
              mcv->GetBackgroundRadii() == gfx::RoundedCornersF(0, 0, r, r),
          [NSString stringWithFormat:@"%@: Chromium's page corners: square top, "
                                     @"r=%g bottom, no Helium rounded frame (%s)",
                                     label, r,
                                     mcv ? mcv->GetBackgroundRadii().ToString().c_str()
                                         : "no MultiContentsView"]);
  }

  NSAppearance* saved = NSApp.appearance;
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  Spin(0.4);
  NSBitmapImageRep* rep = WindowImage(w);
  NSApp.appearance = saved;
  const Pixel inside = PixelAt(rep, w, NSMakePoint(NSMidX(hole), NSMidY(hole)));
  const Pixel bottomEdge =
      PixelAt(rep, w, NSMakePoint(NSMidX(hole), NSMinY(hole) + 1.5));
  const Pixel belowHole =
      PixelAt(rep, w, NSMakePoint(NSMidX(hole), NSMinY(hole) - 2.5));
  const Pixel topEdge =
      PixelAt(rep, w, NSMakePoint(NSMidX(hole), NSMaxY(hole) - 1.5));
  const Pixel topLeft =
      PixelAt(rep, w, NSMakePoint(NSMinX(hole) + 1, NSMaxY(hole) - 1));
  const Pixel topRight =
      PixelAt(rep, w, NSMakePoint(NSMaxX(hole) - 1, NSMaxY(hole) - 1));
  const Pixel bottomLeft =
      PixelAt(rep, w, NSMakePoint(NSMinX(hole) + 1, NSMinY(hole) + 1));
  const Pixel bottomRight =
      PixelAt(rep, w, NSMakePoint(NSMaxX(hole) - 1, NSMinY(hole) + 1));
  Note([NSString stringWithFormat:@"%@ pixels: inside %@ bottom edge %@ below %@ "
                                  @"top edge %@ corners TL %@ TR %@ BL %@ BR %@",
                                  label, inside.String(), bottomEdge.String(),
                                  belowHole.String(), topEdge.String(),
                                  topLeft.String(), topRight.String(),
                                  bottomLeft.String(), bottomRight.String()]);
  Check(bottomEdge.Near(inside) && !belowHole.Near(inside),
        [NSString stringWithFormat:@"%@: hole reaches the page bottom, not past it",
                                   label]);
  Check(topEdge.Near(inside), [NSString stringWithFormat:
                                  @"%@: hole starts right under the strip", label]);
  Check(topLeft.Near(inside) && topRight.Near(inside),
        [NSString stringWithFormat:@"%@: hole top corners are square", label]);
  Check(!bottomLeft.Near(inside) && !bottomRight.Near(inside),
        [NSString stringWithFormat:@"%@: hole bottom corners are rounded", label]);
}

// Toolbar strip: page info, extensions, downloads, bookmarks against real
// Chromium state. The active tab is an https page (example.com).
void RunToolbarScenarios(XenonWindow* xw) {
  BrowserWindowInterface* b = xw->browser();
  XNBrowserWindowController* c = xw->controller();
  id<XNBrowserModelProtocol> model = c.model;
  ChromiumServices* services = xw->model().services;
  TabStripModel* strip = b->GetTabStripModel();
  NSWindow* w = c.window;
  Check(services != nullptr, @"Chromium services attached to the model");
  if (!services) {
    return;
  }

  Note(@"scenario: security icon / page info");
  {
    content::WebContents* contents = strip->GetActiveWebContents();
    std::string url = ActiveURL(strip);
    WaitFor(^{ return model.activeTab.securityState != XNSecurityStateNeutral; }, 5);
    // The https page must really have loaded: offline (or a certificate
    // error) it is an error page, which is correctly not "secure".
    content::NavigationEntry* entry = contents->GetController().GetLastCommittedEntry();
    BOOL loaded = entry && entry->GetPageType() == content::PAGE_TYPE_NORMAL &&
                  !entry->GetURL().is_empty() && !contents->IsLoading();
    BOOL https = url.rfind("https://", 0) == 0 && loaded;
    if (url.rfind("https://", 0) == 0 && !loaded) {
      Note(@"https page did not load (offline?): lock check skipped");
    }
    Note([NSString stringWithFormat:@"active %s security %ld symbol %@", url.c_str(),
                                    (long)model.activeTab.securityState,
                                    c.toolbar.omnibox.securitySymbol]);
    Check(!https || (model.activeTab.securityState == XNSecurityStateSecure &&
                     [c.toolbar.omnibox.securitySymbol isEqualToString:@"lock.fill"]),
          [NSString stringWithFormat:@"https page shows the lock from the real security "
                                     @"level (%s)", url.c_str()]);
    ClickAt(c, CenterInWindow(c.toolbar.omnibox.securityButton));
    WaitFor(^{ return PageInfoBubbleViewBase::IsShowing(contents); }, 3);
    Check(PageInfoBubbleViewBase::IsShowing(contents),
          @"lock click opens Chromium's page info bubble");
    if (views::BubbleDialogDelegateView* bubble =
            PageInfoBubbleViewBase::GetPageInfoBubbleForTesting()) {
      NSRect icon = [w convertRectToScreen:RectInWindow(c.toolbar.omnibox.securityButton)];
      gfx::Rect anchor = bubble->GetAnchorRect();
      gfx::Rect expected = gfx::ScreenRectFromNSRect(icon);
      Note([NSString stringWithFormat:@"page info anchor %s, icon %s",
                                      anchor.ToString().c_str(),
                                      expected.ToString().c_str()]);
      Check(anchor == expected, @"page info is anchored at the lock icon");
      Snapshot(bubble->GetWidget()->GetNativeWindow().GetNativeNSWindow(),
               @"08-page-info");
      bubble->GetWidget()->CloseNow();
    }
    Spin(0.3);
  }

  Note(@"scenario: bookmark star");
  {
    content::WebContents* contents = strip->GetActiveWebContents();
    GURL url = contents->GetLastCommittedURL();
    BOOL before = services->IsBookmarked(url);
    if (before) {
      [model toggleBookmarkOnActiveTab];  // Start unbookmarked.
      Spin(0.3);
    }
    ClickAt(c, CenterInWindow(c.toolbar.omnibox.starButton));
    WaitFor(^{ return model.activeTab.bookmarked; }, 3);
    Check(services->IsBookmarked(url) && model.activeTab.bookmarked,
          [NSString stringWithFormat:@"star click creates a bookmark in BookmarkModel (%s)",
                                     url.spec().c_str()]);
    NSButton* star = c.toolbar.omnibox.starButton;
    Check([star.layer animationForKey:@"xn.bounce"] != nil, @"star bounces on toggle");
    __block BOOL primary = NO;
    [star.effectiveAppearance performAsCurrentDrawingAppearance:^{
      NSColor* a = [star.contentTintColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      NSColor* p = [XNTheme.primaryText colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      primary = a && p && std::fabs(a.redComponent - p.redComponent) < 0.01 &&
                std::fabs(a.blueComponent - p.blueComponent) < 0.01 &&
                std::fabs(a.alphaComponent - p.alphaComponent) < 0.01;
    }];
    Check(primary, @"filled star uses the primary text colour");
    Spin(0.4);
    SnapshotAppearances(w, @"07-toolbar");
    ClickAt(c, CenterInWindow(c.toolbar.omnibox.starButton));
    WaitFor(^{ return !model.activeTab.bookmarked; }, 3);
    Check(!services->IsBookmarked(url) && !model.activeTab.bookmarked,
          @"second star click removes the bookmark");
  }

  Note(@"scenario: extensions");
  {
    WaitFor(^{ return TestExtension(model) != nil; }, 10);
    XNExtensionAction* ext = TestExtension(model);
    Check(ext != nil, [NSString stringWithFormat:@"installed test extension is listed (%lu actions)",
                                                 (unsigned long)model.extensionActions.count]);
    if (ext) {
      Check(ext.icon != nil, @"extension action has its real icon");
      if (ext.pinned) {
        [model setExtensionAction:ext pinned:NO];
        WaitFor(^{ return !TestExtension(model).pinned; }, 3);
      }
      // Every other action takes a slot first, so the test extension's is the
      // only "Pin to toolbar" row (the strip shows at most 3).
      for (XNExtensionAction* a in model.extensionActions) {
        if (a != ext && ![a.name isEqualToString:kTestExtensionName] &&
            ![a.name hasPrefix:@"Xenon Robust"] && !a.pinned) {
          [model setExtensionAction:a pinned:YES];
        }
      }
      Spin(0.3);
      [c.toolbar showExtensionsMenu:nil];
      Spin(0.3);
      Check(c.toolbar.popoverKind == XNToolbarPopoverExtensionsMenu &&
                ViewHasLabel(PopoverView(c), kTestExtensionName),
            @"puzzle menu lists the installed extension");
      for (XNExtensionAction* a in model.extensionActions) {
        Note([NSString stringWithFormat:@"action '%@' pinned=%d badge=%@", a.name, a.pinned,
                                        a.badgeText]);
      }
      NSButton* pin = nil;
      for (NSButton* pb in ViewsOfClass(PopoverView(c), NSButton.class)) {
        if ([pb.toolTip isEqualToString:@"Pin to toolbar"] &&
            [pb.identifier isEqualToString:ext.identifier]) {
          pin = pb;
        }
      }
      NSUInteger buttons = c.toolbar.extensionButtons.count;
      [pin performClick:nil];
      WaitFor(^{ return c.toolbar.extensionButtons.count == buttons + 1; }, 3);
      Check(TestExtension(model).pinned && c.toolbar.extensionButtons.count == buttons + 1,
            @"pin from the menu adds a toolbar button (ToolbarActionsModel)");
      [c.toolbar closePopover];
      NSButton* button = nil;
      for (NSButton* bb in c.toolbar.extensionButtons) {
        if ([bb.toolTip isEqualToString:kTestExtensionName]) button = bb;
      }
      Check(button != nil, @"toolbar shows the pinned extension's button");
      // Badge counters (real extension action badge: text + colours; the icon
      // itself has no baked-in badge). Two extensions: "88" and "999+".
      struct {
        NSString* name;
        NSString* text;
        NSColor* fill;
        NSColor* fg;
      } const kBadges[] = {
          {kTestExtensionName, @"88", XNHex(0xd93025, 1), XNHex(0xffff00, 1)},
          {kBadgeExtensionName, @"999+", XNHex(0x188038, 1), XNHex(0xffffff, 1)},
      };
      for (const auto& e : kBadges) {
        XNExtensionAction* a = ExtensionNamed(model, e.name);
        if (a && !a.pinned) {
          [model setExtensionAction:a pinned:YES];
        }
        WaitFor(^{
          XNExtensionAction* x = ExtensionNamed(model, e.name);
          return x.pinned && x.badgeText.length > 0;
        }, 8);
        NSButton* bb = nil;
        for (NSButton* cand in c.toolbar.extensionButtons) {
          if ([cand.toolTip isEqualToString:e.name]) bb = cand;
        }
        Check(bb != nil, [NSString stringWithFormat:@"badge ext '%@' has a toolbar button",
                                                    e.name]);
        if (!bb) continue;
        Spin(0.3);
        [w.contentView layoutSubtreeIfNeeded];
        for (NSButton* cand in c.toolbar.extensionButtons) {
          if ([cand.toolTip isEqualToString:e.name]) bb = cand;
        }
        a = ExtensionNamed(model, e.name);
        Check([a.badgeText isEqualToString:e.text],
              [NSString stringWithFormat:@"action badge text from the extension API (%@)",
                                         a.badgeText]);
        CheckBadgeLayout(bb, e.text, e.name);
        XNExtensionBadgeView* bv = ((XNExtensionButton*)bb).badgeView;
        Check(bv && ColorsMatch(bv.fillColor, e.fill) && ColorsMatch(bv.textColor, e.fg),
              @"badge background and text colours match the action's");
        Check(NSWidth(bb.frame) >= 28 && NSHeight(bb.frame) >= 28,
              @"extension button is at least 28x28");
      }
      Snapshot(w, @"09-extension-badges");
      if (XNExtensionAction* b2 = ExtensionNamed(model, kBadgeExtensionName)) {
        if (b2.pinned) {
          [model setExtensionAction:b2 pinned:NO];
          WaitFor(^{ return !ExtensionNamed(model, kBadgeExtensionName).pinned; }, 3);
        }
      }
      // The strip rebuilds and re-lays out its buttons on every change: let it
      // settle, then look the button up again.
      Spin(0.5);
      [w.contentView layoutSubtreeIfNeeded];
      button = nil;
      for (NSButton* bb in c.toolbar.extensionButtons) {
        if ([bb.toolTip isEqualToString:kTestExtensionName]) button = bb;
      }
      if (button) {
        std::string id = base::SysNSStringToUTF8(button.identifier);
        // Buttons slide into place after the unpin: click once it is hit.
        NSButton* target = button;
        WaitFor(^{
          [w.contentView layoutSubtreeIfNeeded];
          return [[FrameView(w) hitTest:CenterInWindow(target)] isDescendantOf:target];
        }, 3);
        ClickAt(c, CenterInWindow(button));
        WaitFor(^{ return services->IsExtensionPopupShowing(id); }, 5);
        Check(services->IsExtensionPopupShowing(id) &&
                  ExtensionPopup::last_popup_for_testing() != nullptr,
              @"clicking the button runs the action and opens its popup");
        if (ExtensionPopup* popup = ExtensionPopup::last_popup_for_testing()) {
          gfx::Rect anchor = popup->GetAnchorRect();
          // The strip rebuilds on every badge change: use the live button.
          for (NSButton* bb in c.toolbar.extensionButtons) {
            if ([bb.toolTip isEqualToString:kTestExtensionName]) button = bb;
          }
          NSRect r = [w convertRectToScreen:RectInWindow(button)];
          Check(anchor == gfx::ScreenRectFromNSRect(r),
                @"extension popup is anchored at the button");
          Spin(1);
          Snapshot(popup->GetWidget()->GetNativeWindow().GetNativeNSWindow(),
                   @"09-extension-popup");
        }
        services->HideExtensionPopups();
        Spin(0.3);
      }
      [model setExtensionAction:TestExtension(model) pinned:NO];
      WaitFor(^{ return c.toolbar.extensionButtons.count == buttons; }, 3);
      Check(c.toolbar.extensionButtons.count == buttons, @"unpin removes the button again");
    }
  }

  Note(@"scenario: extension robustness (changing badge, no icon, disabled)");
  {
    WaitFor(^{
      return ExtensionNamed(model, kSpinExtensionName) &&
             ExtensionNamed(model, kNoIconExtensionName) &&
             ExtensionNamed(model, kDisabledExtensionName);
    }, 10);
    XNExtensionAction* spin = ExtensionNamed(model, kSpinExtensionName);
    XNExtensionAction* noicon = ExtensionNamed(model, kNoIconExtensionName);
    XNExtensionAction* disabled = ExtensionNamed(model, kDisabledExtensionName);
    Check(spin && noicon && disabled, @"robustness extensions are listed");
    if (spin && noicon && disabled) {
      // Only these three on the strip.
      for (XNExtensionAction* a in model.extensionActions) {
        BOOL mine = [a.name hasPrefix:@"Xenon Robust"];
        if (a.pinned != mine) {
          [model setExtensionAction:a pinned:mine];
        }
      }
      WaitFor(^{ return c.toolbar.extensionButtons.count == 3; }, 5);
      Check(c.toolbar.extensionButtons.count == 3, @"three robustness buttons on the strip");
      // Rapid badge changes (the extension runs setInterval) while the model
      // keeps announcing extension changes and the strip reloads.
      NSDate* end = [NSDate dateWithTimeIntervalSinceNow:3];
      NSUInteger rounds = 0;
      NSMutableSet<NSString*>* texts = [NSMutableSet set];
      while (end.timeIntervalSinceNow > 0) {
        [NSNotificationCenter.defaultCenter
            postNotificationName:XNBrowserModelExtensionsDidChangeNotification
                          object:model];
        for (XNExtensionAction* a in model.extensionActions) {
          if (a.badgeText) [texts addObject:a.badgeText];
          if (a.icon) (void)a.icon.TIFFRepresentation;  // Forces rendering.
        }
        ++rounds;
        Spin(0.02);
      }
      Check(rounds > 20, [NSString stringWithFormat:@"survived %lu rapid change rounds "
                                                    @"(%lu distinct badge texts)",
                                                    (unsigned long)rounds,
                                                    (unsigned long)texts.count]);
      Check(texts.count > 1, @"the badge really changed during the burst");
      spin = ExtensionNamed(model, kSpinExtensionName);
      Check(spin.icon != nil && spin.icon.TIFFRepresentation.length > 0,
            @"changing-badge extension: icon renders (no baked-in badge)");
      NSButton* (^buttonFor)(NSString*) = ^NSButton*(NSString* name) {
        for (NSButton* bb in c.toolbar.extensionButtons) {
          if ([bb.toolTip isEqualToString:name]) return bb;
        }
        return nil;
      };
      NSButton* nb = buttonFor(kNoIconExtensionName);
      Check(nb.image != nil && nb.image.size.width > 0 &&
                nb.image.TIFFRepresentation.length > 0,
            @"extension without an icon still shows an image on its button");
      Check(ExtensionNamed(model, kNoIconExtensionName).badgeText.length == 0,
            @"no-icon extension has no badge");
      WaitFor(^{ return ExtensionNamed(model, kDisabledExtensionName).disabled; }, 5);
      Check(ExtensionNamed(model, kDisabledExtensionName).disabled &&
                !ExtensionNamed(model, kSpinExtensionName).disabled,
            @"action.disable() shows as disabled, others enabled");
      NSButton* db = buttonFor(kDisabledExtensionName);
      NSButton* sb = buttonFor(kSpinExtensionName);
      Check(db && sb && db.alphaValue < 0.7 && sb.alphaValue > 0.99,
            @"disabled action is greyed out on the strip");
      Check(db.image.TIFFRepresentation.length > 0, @"disabled action still has an icon");
      Snapshot(w, @"09-extension-robust");
      for (XNExtensionAction* a in model.extensionActions) {
        if ([a.name hasPrefix:@"Xenon Robust"]) [model setExtensionAction:a pinned:NO];
      }
      Spin(0.3);
    }
  }

  Note(@"scenario: downloads");
  {
    const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
    std::string url = cl->GetSwitchValueASCII(kDownloadSwitch);
    if (url.empty()) {
      Note(@"no --xenon-selftest-download-url; skipped");
      return;
    }
    Profile* profile = b->GetProfile();
    // Never write into the user's Downloads folder.
    base::FilePath dir("/tmp/xenon-selftest-downloads");
    DownloadPrefs::FromBrowserContext(profile)->SetDownloadPath(dir);
    profile->GetPrefs()->SetBoolean(prefs::kPromptForDownload, false);
    NSString* name = base::SysUTF8ToNSString(GURL(url).ExtractFileName());
    NSUInteger before = model.downloads.count;
    [model navigateActiveTabTo:base::SysUTF8ToNSString(url)];
    XNDownloadItem* (^find)(void) = ^XNDownloadItem*(void) {
      for (XNDownloadItem* d in model.downloads) {
        if ([d.fileName hasPrefix:name.stringByDeletingPathExtension]) return d;
      }
      return nil;
    };
    WaitFor(^{ return model.downloads.count > before && find() != nil; }, 10);
    Check(find() != nil, [NSString stringWithFormat:@"download of %@ appears in the model", name]);
    WaitFor(^{ return find().state == XNDownloadStateComplete; }, 15);
    Check(find().state == XNDownloadStateComplete && find().receivedBytes > 0,
          @"download completes (DownloadManager)");
    Spin(0.5);
    Check(c.toolbar.downloadsBadgeShown, @"downloads button shows the finished dot");
    [c.toolbar showDownloads:nil];
    Spin(0.4);
    NSView* list = PopoverView(c);
    Check(c.toolbar.popoverKind == XNToolbarPopoverDownloads &&
              ViewHasLabel(list, find().fileName) &&
              ButtonWithToolTip(list, @"Show in Finder") != nil,
          @"downloads popover lists the real download");
    Check(!c.toolbar.downloadsBadgeShown, @"opening the popover clears the dot");
    Snapshot(list.window, @"10-downloads");
    [c.toolbar closePopover];
  }
}

// The command bar's icons are never placeholder swatches: real favicons when
// Chromium has them, else the magnifyingglass / globe symbols.
void CheckBarIcons(XNBrowserWindowController* c, NSString* label) {
  NSArray<XNSuggestion*>* list = c.commandBar.suggestions;
  BOOL ok = list.count > 0;
  for (XNSuggestion* sug in list) {
    BOOL good = sug.iconKind == XNSuggestionIconFavicon ||
                (sug.iconKind == XNSuggestionIconSymbol &&
                 ([sug.iconSymbol isEqualToString:@"magnifyingglass"] ||
                  [sug.iconSymbol isEqualToString:@"globe"]));
    if (!good) {
      Note([NSString stringWithFormat:@"%@: bad icon kind %ld symbol %@ for '%@'", label,
                                      (long)sug.iconKind, sug.iconSymbol, sug.title]);
    }
    ok &= good;
    if (sug.kind == XNSuggestionKindSearch) {
      ok &= sug.iconKind == XNSuggestionIconSymbol &&
            [sug.iconSymbol isEqualToString:@"magnifyingglass"];
    }
  }
  for (NSView* row in c.commandBar.rowViews) {
    if (row.hidden) continue;
    NSImageView* iv = [row valueForKey:@"icon"];
    ok &= iv.image != nil;
  }
  Check(ok, [NSString stringWithFormat:@"%@: every row icon is a favicon or "
                                       @"magnifyingglass / globe (no swatches)", label]);
}

XNSuggestion* SuggestionWithKind(XNBrowserWindowController* c,
                                 XNSuggestionKind kind,
                                 NSString* urlPart) {
  for (XNSuggestion* sug in c.commandBar.suggestions) {
    NSString* u = sug.tab ? sug.tab.url : sug.input;
    if (sug.kind == kind && [u containsString:urlPart]) return sug;
  }
  return nil;
}

void RunIconScenarios(XenonWindow* xw) {
  BrowserWindowInterface* b = xw->browser();
  XNBrowserWindowController* c = xw->controller();
  id<XNBrowserModelProtocol> model = c.model;
  TabStripModel* strip = b->GetTabStripModel();
  NSWindow* w = c.window;

  Note(@"scenario: command bar / sidebar icons");
  Check(XNTheme.symbolPlaceholders, @"Helium mode uses symbol placeholders");
  // Typed search / URL with nothing known yet.
  chrome::ExecuteCommand(b, IDC_NEW_TAB);
  Spin(0.3);
  TypeString(w, @"zzqx");
  Spin(0.2);
  CheckBarIcons(c, @"search text");
  XNSuggestion* typed = SuggestionWithKind(c, XNSuggestionKindTyped, @"zzqx");
  Check(typed && [typed.iconSymbol isEqualToString:@"magnifyingglass"],
        @"typed search shows magnifyingglass");
  c.commandBar.queryText = @"nosuchhost-xenon.com";
  Spin(0.3);
  typed = nil;
  for (XNSuggestion* sug in c.commandBar.suggestions) {
    if (sug.kind == XNSuggestionKindTyped && [sug.symbol isEqualToString:@"globe"] &&
        [sug.input containsString:@"nosuchhost-xenon.com"]) {
      typed = sug;
    }
  }
  Check(typed && [typed.iconSymbol isEqualToString:@"globe"],
        @"typed URL without a favicon shows the globe");
  CheckBarIcons(c, @"typed URL");
  Snapshot(w, @"11-commandbar-symbols");
  KeyPress(w, @"\x1b", 53);
  Spin(0.3);

  std::string fav = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
      kFaviconSwitch);
  if (fav.empty()) {
    Note(@"no --xenon-selftest-favicon-url; favicon rows skipped");
    return;
  }
  NSString* favURL = base::SysUTF8ToNSString(fav);
  NSString* favPath = base::SysUTF8ToNSString(GURL(fav).path());
  [model navigateActiveTabTo:favURL];
  WaitFor(^{ return ActiveURL(strip).find(fav) != std::string::npos && ActiveDoneLoading(strip); }, 15);
  XNTab* tab = model.activeTab;
  WaitFor(^{ return model.activeTab.favicon != nil; }, 10);
  Check(model.activeTab.favicon != nil, @"active tab got the page's real favicon (FaviconDriver)");
  // Sidebar row: favicon, not a swatch / placeholder.
  Spin(0.5);
  BOOL rowHasFavicon = NO;
  for (XNSidebarTabRow* row in TabRows(c)) {
    if (row.active) {
      XNBoxView* box = [row valueForKey:@"favicon"];
      rowHasFavicon = box.contentsImage != nil && box.fillColor == nil;
    }
  }
  Check(rowHasFavicon, @"sidebar row shows the real favicon");
  (void)tab;
  // Let the history entry be recorded, then open the bar with no text:
  // history rows look the favicon up by page URL (FaviconService).
  Spin(1.0);
  chrome::ExecuteCommand(b, IDC_NEW_TAB);
  Spin(0.3);
  Check(SuggestionWithKind(c, XNSuggestionKindHistory, favPath) != nil ||
            SuggestionWithKind(c, XNSuggestionKindSwitchTab, favPath) != nil,
        @"fav page is suggested (history or open tab)");
  WaitFor(^{
    XNSuggestion* h = SuggestionWithKind(c, XNSuggestionKindHistory, favPath)
                          ?: SuggestionWithKind(c, XNSuggestionKindSwitchTab, favPath);
    return h.iconKind == XNSuggestionIconFavicon;
  }, 8);
  XNSuggestion* h = SuggestionWithKind(c, XNSuggestionKindHistory, favPath)
                        ?: SuggestionWithKind(c, XNSuggestionKindSwitchTab, favPath);
  Check(h.iconKind == XNSuggestionIconFavicon,
        [NSString stringWithFormat:@"history row shows the real favicon (kind %ld)",
                                   (long)h.iconKind]);
  CheckBarIcons(c, @"empty query");
  Snapshot(w, @"12-commandbar-favicons");
  // "Switch to Tab" row: the tab's current favicon.
  c.commandBar.queryText = favPath;
  WaitFor(^{
    XNSuggestion* x = SuggestionWithKind(c, XNSuggestionKindSwitchTab, favPath)
                          ?: SuggestionWithKind(c, XNSuggestionKindHistory, favPath);
    return x.iconKind == XNSuggestionIconFavicon;
  }, 5);
  XNSuggestion* sw = SuggestionWithKind(c, XNSuggestionKindSwitchTab, favPath)
                         ?: SuggestionWithKind(c, XNSuggestionKindHistory, favPath);
  Check(sw && sw.iconKind == XNSuggestionIconFavicon,
        @"autocomplete row for the open page shows its favicon");
  CheckBarIcons(c, @"query matching the tab");
  KeyPress(w, @"\x1b", 53);
  Spin(0.3);
}

// Index of the first row whose URL (tab or destination) contains |part|
// (and, when |kind| >= 0, has that kind); -1 if none.
NSInteger RowIndex(XNBrowserWindowController* c, NSString* part, NSInteger kind) {
  NSArray<XNSuggestion*>* list = c.commandBar.suggestions;
  for (NSUInteger i = 0; i < list.count; ++i) {
    XNSuggestion* sug = list[i];
    NSString* u = sug.tab.url ?: sug.input;
    if ([u containsString:part] && (kind < 0 || sug.kind == kind)) return i;
  }
  return -1;
}

NSString* RowsDescription(XNBrowserWindowController* c) {
  NSMutableArray* out = [NSMutableArray array];
  for (XNSuggestion* sug in c.commandBar.suggestions) {
    [out addObject:[NSString stringWithFormat:@"[%ld %@ | %@ | %@]", (long)sug.kind,
                                              sug.title, sug.subtitle,
                                              sug.tab.url ?: sug.input]];
  }
  return [out componentsJoinedByString:@" "];
}

// Opens a fresh Cmd+T bar and types |text| as key events.
void BarType(XNBrowserWindowController* c, BrowserWindowInterface* b, NSString* text) {
  if (!c.commandBar) {
    chrome::ExecuteCommand(b, IDC_NEW_TAB);
    Spin(0.3);
  }
  NSTextView* fe = FieldEditor(c.window);
  [fe selectAll:nil];
  TypeString(c.window, text);
}

void RunAutocompleteScenarios(XenonWindow* xw) {
  BrowserWindowInterface* b = xw->browser();
  XNBrowserWindowController* c = xw->controller();
  id<XNBrowserModelProtocol> model = c.model;
  TabStripModel* strip = b->GetTabStripModel();
  NSWindow* w = c.window;
  std::string base = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
      kAutocompleteSwitch);
  Note(@"scenario: real autocomplete");
  if (base.empty()) {
    Note(@"no --xenon-selftest-autocomplete-base; autocomplete scenario skipped");
    return;
  }
  GURL baseURL(base);
  auto page = [&](const char* name) {
    return baseURL.Resolve(std::string("ac-") + name + ".html");
  };
  NSString* (^spec)(const GURL&) = ^NSString*(const GURL& u) {
    return base::SysUTF8ToNSString(u.spec());
  };
  // Seed history: typed navigations of the active tab.
  for (const char* name : {"pangolin", "narwhal", "quokka"}) {
    GURL u = page(name);
    [model navigateActiveTabTo:spec(u)];
    WaitFor(^{ return ActiveURL(strip) == u.spec() && ActiveDoneLoading(strip); }, 10);
  }
  Check(ActiveURL(strip) == page("quokka").spec(),
        [NSString stringWithFormat:@"seeded history from %s", base.c_str()]);
  // A bookmark that was never visited.
  Profile* profile = b->GetProfile();
  bookmarks::BookmarkModel* bm = BookmarkModelFactory::GetForBrowserContext(profile);
  WaitFor(^{ return bm && bm->loaded(); }, 5);
  GURL wombat = page("wombat");
  if (bm && bm->loaded() && !bm->IsBookmarked(wombat)) {
    bm->AddURL(bm->other_node(), 0, u"Wombat Burrow Xenon", wombat);
  }
  Check(bm && bm->IsBookmarked(wombat), @"bookmark added");
  Spin(1.5);  // History DB + in-memory URL index.

  // History match by title.
  BarType(c, b, @"narwh");
  Check(c.commandBar.autocompleteSession != nil, @"Chromium model gives the bar a real session");
  WaitFor(^{ return RowIndex(c, @"ac-narwhal", -1) >= 0; }, 5);
  Check(RowIndex(c, @"ac-narwhal", -1) >= 0,
        [NSString stringWithFormat:@"history match for 'narwh' (%@)", RowsDescription(c)]);
  // Bookmark match by title.
  BarType(c, b, @"wombat burr");
  WaitFor(^{ return RowIndex(c, @"ac-wombat", -1) >= 0; }, 5);
  Check(RowIndex(c, @"ac-wombat", -1) >= 0,
        [NSString stringWithFormat:@"bookmark match for 'wombat burr' (%@)", RowsDescription(c)]);
  Check(c.commandBar.suggestions.count <= (NSUInteger)kXNCommandBarRowCount,
        @"at most six rows");
  // Several real results for the snapshot.
  BarType(c, b, @"xenon ac");
  WaitFor(^{ return c.commandBar.suggestions.count >= 3 && c.commandBar.autocompleteSession.done; }, 5);
  Note([NSString stringWithFormat:@"rows for 'xenon ac': %@", RowsDescription(c)]);
  CheckBarIcons(c, @"autocomplete");
  Snapshot(w, @"13-commandbar-autocomplete");
  KeyPress(w, @"\x1b", 53);
  Spin(0.3);

  // Switch to Tab: the quokka page open in another (inactive) tab.
  {
    content::WebContents* quokkaTab = strip->GetActiveWebContents();
    [model openNewTabWithInput:spec(page("pangolin"))];
    WaitFor(^{ return ActiveURL(strip) == page("pangolin").spec(); }, 10);
    int count = strip->count();
    BarType(c, b, @"quokka");
    WaitFor(^{ return RowIndex(c, @"ac-quokka", XNSuggestionKindSwitchTab) >= 0; }, 5);
    NSInteger i = RowIndex(c, @"ac-quokka", XNSuggestionKindSwitchTab);
    Check(i >= 0, [NSString stringWithFormat:@"open tab gives a Switch to Tab row (%@)",
                                             RowsDescription(c)]);
    if (i >= 0) {
      Check([c.commandBar.suggestions[i].subtitle isEqualToString:@"Switch to Tab"],
            @"Switch to Tab row style");
      [c.commandBar selectSuggestionAtIndex:i];
      KeyPress(w, @"\r", 36);
      Spin(0.5);
    }
    Check(strip->count() == count && strip->GetActiveWebContents() == quokkaTab &&
              c.commandBar == nil,
          [NSString stringWithFormat:@"choosing it activates the tab, no new tab (%d -> %d)",
                                     count, strip->count()]);
    // Leave one tab (quokka) for the next scenarios.
    int other = strip->GetIndexOfWebContents(quokkaTab) == 0 ? 1 : 0;
    if (strip->count() > 1) {
      strip->CloseWebContentsAt(other, TabCloseTypes::CLOSE_NONE);
      Spin(0.3);
    }
  }

  // Inline autocompletion of a typed URL prefix; Backspace removes it and
  // does not bring it back.
  {
    GURL narwhal = page("narwhal");
    std::string hostPort = std::string(narwhal.host()) + ":" + std::string(narwhal.port());
    NSString* prefix = base::SysUTF8ToNSString(hostPort + "/ac-narw");
    NSString* full = base::SysUTF8ToNSString(hostPort + "/ac-narwhal.html");
    // A fresh profile's typed visits reach the history backend a little
    // after the navigations: retype until they do.
    for (int attempt = 0; attempt < 4; ++attempt) {
      BarType(c, b, prefix);
      if (WaitFor(^{ return [FieldEditor(w).string isEqualToString:full]; }, 2)) break;
      Note([NSString stringWithFormat:@"inline attempt %d: '%@'", attempt, FieldEditor(w).string]);
      KeyPress(w, @"\x1b", 53);
      Spin(1.0);
    }
    NSTextView* fe = FieldEditor(w);
    Check([fe.string isEqualToString:full] &&
              NSEqualRanges(fe.selectedRange, NSMakeRange(prefix.length, full.length - prefix.length)),
          [NSString stringWithFormat:@"inline autocomplete fills '%@' selected (field '%@' sel %@)",
                                     full, fe.string, NSStringFromRange(fe.selectedRange)]);
    KeyPress(w, @"\x7f", 51);
    Spin(0.6);
    Check([FieldEditor(w).string isEqualToString:prefix],
          [NSString stringWithFormat:@"Backspace removes the completion and does not "
                                     @"re-autocomplete ('%@')", FieldEditor(w).string]);
    // Typing on re-enables it.
    TypeString(w, @"h");
    WaitFor(^{ return [FieldEditor(w).string isEqualToString:full]; }, 5);
    Check([FieldEditor(w).string isEqualToString:full], @"typing again inline-completes");
    KeyPress(w, @"\x1b", 53);
    Spin(0.3);
  }

  // Default search engine row; Enter navigates to the engine's search URL.
  {
    ChromeAutocompleteProviderClient client(profile);
    TemplateURLService* turls = client.GetTemplateURLService();
    const TemplateURL* dsp = turls ? turls->GetDefaultSearchProvider() : nullptr;
    if (!dsp) {
      Note(@"no default search engine; search row skipped");
    } else {
      GURL expected(dsp->url_ref().ReplaceSearchTerms(
          TemplateURLRef::SearchTermsArgs(u"zebra fjord"), turls->search_terms_data(),
          nullptr));
      NSString* host = base::SysUTF8ToNSString(expected.host());
      int count = strip->count();
      BarType(c, b, @"zebra fjord");
      WaitFor(^{ return RowIndex(c, host, XNSuggestionKindTyped) >= 0; }, 5);
      NSInteger i = RowIndex(c, host, XNSuggestionKindTyped);
      if (i < 0) i = RowIndex(c, host, XNSuggestionKindSearch);
      Check(i >= 0 && [c.commandBar.suggestions[i].iconSymbol isEqualToString:@"magnifyingglass"],
            [NSString stringWithFormat:@"search row for the default engine %@ (%@)", host,
                                       RowsDescription(c)]);
      if (i >= 0) {
        [c.commandBar selectSuggestionAtIndex:i];
        KeyPress(w, @"\r", 36);
      }
      WaitFor(^{ return strip->count() == count + 1; }, 5);
      content::WebContents* tab = strip->GetActiveWebContents();
      GURL went = tab ? tab->GetVisibleURL() : GURL();
      Check(strip->count() == count + 1 && went.host() == expected.host() &&
                went.spec().find("zebra") != std::string::npos,
            [NSString stringWithFormat:@"Enter opens a new tab on the search URL (%s, want %s)",
                                       went.spec().c_str(), expected.spec().c_str()]);
      if (strip->count() == count + 1) {
        chrome::ExecuteCommand(b, IDC_CLOSE_TAB);
        WaitFor(^{ return strip->count() == count; }, 3);
      }
    }
  }

  // Cmd+L opens the bar on the current URL, no inline completion; Enter on
  // it keeps the tab count.
  {
    int count = strip->count();
    chrome::ExecuteCommand(b, IDC_FOCUS_LOCATION);
    Spin(0.4);
    Check(c.commandBar && [c.commandBar.queryText isEqualToString:base::SysUTF8ToNSString(ActiveURL(strip))],
          [NSString stringWithFormat:@"Cmd+L prefills the current URL ('%@')",
                                     c.commandBar.queryText]);
    KeyPress(w, @"\r", 36);
    Spin(0.5);
    Check(strip->count() == count && c.commandBar == nil, @"Cmd+L Enter stays in the tab");
  }

  // Esc stops the controller; quick re-open / dismiss cycles are safe.
  {
    BarType(c, b, @"pango");
    id<XNAutocompleteSession> session = c.commandBar.autocompleteSession;
    KeyPress(w, @"\x1b", 53);
    Spin(0.05);
    Check(session && session.stopped && c.commandBar == nil, @"Esc stops the autocomplete session");
    for (int i = 0; i < 4; ++i) {
      chrome::ExecuteCommand(b, IDC_NEW_TAB);
      TypeString(w, @"na");
      KeyPress(w, @"\x1b", 53);
    }
    chrome::ExecuteCommand(b, IDC_NEW_TAB);
    chrome::ExecuteCommand(b, IDC_NEW_TAB);  // Toggle closed.
    Spin(1.0);
    Check(c.commandBar == nil && XenonWindow::All().size() == 1,
          @"fast open / type / dismiss cycles: no crash, bar gone");
  }
}

void RunSelfTest() {
  base::CurrentThread::ScopedAllowApplicationTasksInNativeNestedLoop allow;
  std::vector<XenonWindow*> all = XenonWindow::All();
  if (all.empty()) {
    Note(@"no Xenon window");
    return;
  }
  XenonWindow* xw = all.front();
  BrowserWindowInterface* b = xw->browser();
  XNBrowserWindowController* c = xw->controller();
  id<XNBrowserModelProtocol> model = c.model;
  TabStripModel* strip = b->GetTabStripModel();
  NSWindow* w = c.window;
  NSView* frameView = FrameView(w);
  [NSFileManager.defaultManager createDirectoryAtPath:g_out_dir
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:nil];
  [NSNotificationCenter.defaultCenter
      addObserverForName:XNBrowserModelDidChangeNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification* note) {
                for (XNSpace* space in model.spaces) {
                  for (XNTab* tab in space.tabs) {
                    g_saw_loading |= tab.loading;
                  }
                }
              }];
  XNCommandBar.suppressDictationForTesting = YES;
  Note([NSString stringWithFormat:@"frontmost at start: %@",
                                  NSWorkspace.sharedWorkspace.frontmostApplication
                                      .localizedName]);

  Note(@"scenario: launch");
  WaitFor(^{ return ActiveDoneLoading(strip); }, 10);
  Spin(0.5);
  Check(c.attached && w.contentView && c.sidebar.superview.superview == frameView,
        @"Xenon host attached to the browser's frame view");
  NSUInteger hostIndex = [frameView.subviews indexOfObject:c.sidebar.superview];
  NSUInteger contentIndex = [frameView.subviews indexOfObject:w.contentView];
  Check(hostIndex != NSNotFound && hostIndex > contentIndex,
        @"Xenon host above Chromium's contentView");
  bool lightsHidden = true;
  for (NSButton* button in c.titlebarButtons) {
    lightsHidden &= button.hidden;
  }
  Check(lightsHidden && c.titlebarButtons.count == 3,
        @"titlebar traffic lights hidden (sidebar hosts its own)");
  NSArray* rwhvs = ViewsOfClass(w.contentView,
                                NSClassFromString(@"RenderWidgetHostViewCocoa"));
  NSView* rwhv = nil;
  for (NSView* v in rwhvs) {
    if (!v.hiddenOrHasHiddenAncestor) {
      rwhv = v;
    }
  }
  NSRect hole = RectInWindow(c.webContentsContainer.superview);
  NSRect pageRect = rwhv ? RectInWindow(rwhv) : NSZeroRect;
  Check(rwhv && std::fabs(NSMinX(pageRect) - NSMinX(hole)) <= 1 &&
            std::fabs(NSMaxX(pageRect) - NSMaxX(hole)) <= 1 &&
            std::fabs(NSMinY(pageRect) - NSMinY(hole)) <= 1 &&
            std::fabs(NSMaxY(pageRect) - NSMaxY(hole)) <= 1,
        [NSString stringWithFormat:@"web contents fill the Xenon hole (page %@, hole %@)",
                                   NSStringFromRect(pageRect),
                                   NSStringFromRect(hole)]);
  {
    NSRect bar = RectInWindow(c.toolbar);
    Check(NSHeight(bar) >= 34 && NSHeight(bar) <= 36 &&
              std::fabs(NSMinY(bar) - NSMaxY(hole)) <= 0.5 &&
              std::fabs(NSMinX(bar) - NSMinX(hole)) <= 0.5 &&
              std::fabs(NSWidth(bar) - NSWidth(hole)) <= 0.5,
          [NSString stringWithFormat:@"toolbar strip sits on top of the hole, same width "
                                     @"(strip %@)", NSStringFromRect(bar)]);
    Check(rwhv && NSMaxY(pageRect) <= NSMinY(bar) + 0.5,
          @"the page starts below the strip (no overlap)");
    NSView* stripHit = [frameView hitTest:NSMakePoint(NSMidX(bar), NSMidY(bar))];
    Check([stripHit isDescendantOf:c.toolbar], @"strip area hits the toolbar, not the page");
  }
  Check(strip->count() == 1 && TabRows(c).count == 1,
        [NSString stringWithFormat:@"one real tab, one sidebar row (%d / %lu)",
                                   strip->count(),
                                   (unsigned long)TabRows(c).count]);
  Snapshot(w, @"01-launch");

  Note(@"scenario: hit testing");
  NSPoint inPage = NSMakePoint(NSMidX(hole), NSMidY(hole) - 100);
  NSView* hit = [frameView hitTest:inPage];
  Check(hit && [hit isDescendantOf:w.contentView],
        [NSString stringWithFormat:@"page point hits Chromium (%@)", hit.className]);
  hit = [frameView hitTest:CenterInWindow(c.sidebar)];
  Check([hit isDescendantOf:c.sidebar], @"sidebar point hits the Xenon sidebar");
  hit = [frameView hitTest:CenterInWindow(c.toolbar)];
  Check([hit isDescendantOf:c.toolbar], @"toolbar point hits the Xenon toolbar");

  // Real page interaction: a test page whose title records clicks / scrolls.
  CommandBarOpen(c, b, IDC_FOCUS_LOCATION, PageURL(@"Alpha", @"lavender"));
  WaitFor(^{ return ActiveTitle(strip) == "Alpha"; }, 10);
  Check(strip->count() == 1 && ActiveTitle(strip) == "Alpha",
        [NSString stringWithFormat:@"Cmd+L Enter navigates the current tab (%s)",
                                   ActiveTitle(strip).c_str()]);
  Spin(0.5);
  // A click on a window of an inactive app is an activation click, which
  // AppKit only forwards when -acceptsFirstMouse: says so (Chromium's page
  // view says no). The app is never activated here, so deliver the click to
  // the view the window hit-tests, as AppKit does once the window is active.
  {
    NSView* target = [frameView hitTest:inPage];
    Note([NSString stringWithFormat:@"page click target %@ (window key %d)",
                                    target.className, w.isKeyWindow]);
    [target mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, inPage)];
    [target mouseUp:MouseEvent(w, NSEventTypeLeftMouseUp, inPage)];
  }
  WaitFor(^{ return ActiveTitle(strip) == "clicked"; }, 3);
  Check(ActiveTitle(strip) == "clicked",
        [NSString stringWithFormat:@"click in the hole reaches the page (title %s)",
                                   ActiveTitle(strip).c_str()]);
  {
    CGEventRef cg = CGEventCreateScrollWheelEvent(
        nullptr, kCGScrollEventUnitPixel, 2, -120, 0);
    NSPoint screen = [w convertPointToScreen:inPage];
    CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
    CGEventSetLocation(cg, CGPointMake(screen.x, top - screen.y));
    CGEventSetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointer,
                                w.windowNumber);
    CGEventSetIntegerValueField(
        cg, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent,
        w.windowNumber);
    NSEvent* scroll = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    Note([NSString stringWithFormat:@"scroll event window %ld at %@",
                                    (long)scroll.windowNumber,
                                    NSStringFromPoint(scroll.locationInWindow)]);
    for (int i = 0; i < 3; ++i) {
      Send(c, scroll);
      Spin(0.05);
    }
    WaitFor(^{ return ActiveTitle(strip) == "scrolled"; }, 3);
    Check(ActiveTitle(strip) == "scrolled",
          [NSString stringWithFormat:@"scroll wheel in the hole scrolls the page (title %s)",
                                     ActiveTitle(strip).c_str()]);
  }

  Note(@"scenario: command bar new tab");
  chrome::ExecuteCommand(b, IDC_NEW_TAB);
  Spin(0.3);
  Check(c.commandBar != nil && strip->count() == 1,
        @"IDC_NEW_TAB (Cmd+T) opens the command bar, no tab yet");
  Check(FieldEditor(w) != nil, @"command bar field is first responder");
  TypeString(w, @"ab");
  Check([c.commandBar.queryText hasPrefix:@"ab"], @"key events reach the field");
  Snapshot(w, @"02-commandbar");
  KeyPress(w, @"\x1b", 53);
  Spin(0.3);
  Check(c.commandBar == nil && strip->count() == 1, @"Esc dismisses without a tab");

  CommandBarOpen(c, b, IDC_NEW_TAB, PageURL(@"Bravo", @"lightyellow"));
  WaitFor(^{ return ActiveTitle(strip) == "Bravo"; }, 10);
  Check(strip->count() == 2 && strip->active_index() == 1 &&
            ActiveTitle(strip) == "Bravo",
        [NSString stringWithFormat:@"Enter opens a real tab and navigates (count %d, "
                                   @"active %d, title %s)",
                                   strip->count(), strip->active_index(),
                                   ActiveTitle(strip).c_str()]);
  Check(c.commandBar == nil, @"bar closes after Enter");

  CommandBarOpen(c, b, IDC_NEW_TAB, @"example.com");
  WaitFor(^{ return ActiveURL(strip).find("example.com") != std::string::npos &&
                    ActiveDoneLoading(strip); }, 15);
  Check(strip->count() == 3 && strip->active_index() == 2 &&
            ActiveURL(strip).find("example.com") != std::string::npos,
        [NSString stringWithFormat:@"typed host opens a third tab (%s)",
                                   ActiveURL(strip).c_str()]);
  Spin(0.5);
  Check([OmniboxText(c) containsString:@"example.com"],
        [NSString stringWithFormat:@"toolbar shows the active URL (%@)", OmniboxText(c)]);
  Check(g_saw_loading, @"loading state reached the model");
  WaitFor(^{ return [RowTitles(c) isEqualToString:StripTitles(strip)]; }, 3);
  Check([RowTitles(c) isEqualToString:StripTitles(strip)],
        [NSString stringWithFormat:@"sidebar rows = real tabs with real titles (%@ / %@)",
                                   RowTitles(c), StripTitles(strip)]);
  {
    XNSidebarTabRow* active = nil;
    for (XNSidebarTabRow* row in TabRows(c)) {
      if (row.active) active = row;
    }
    Check(active == TabRows(c).lastObject, @"active row is the active tab");
  }
  Snapshot(w, @"03-three-tabs");
  RunToolbarScenarios(xw);
  // Back to the example.com tab state the next scenarios expect.
  WaitFor(^{ return ActiveDoneLoading(strip); }, 5);

  Note(@"scenario: select");
  ClickAt(c, CenterInWindow(TabRows(c)[0]));
  WaitFor(^{ return strip->active_index() == 0; }, 2);
  Check(strip->active_index() == 0 && ActiveTitle(strip) == "scrolled",
        [NSString stringWithFormat:@"clicking the first row activates strip tab 0 "
                                   @"(active %d)", strip->active_index()]);
  Spin(0.3);
  Check(![OmniboxText(c) containsString:@"example.com"],
        [NSString stringWithFormat:@"toolbar follows the active tab (%@)", OmniboxText(c)]);
  ClickAt(c, CenterInWindow(TabRows(c)[1]));
  WaitFor(^{ return strip->active_index() == 1; }, 2);
  Check(strip->active_index() == 1, @"clicking the second row activates strip tab 1");
  chrome::ExecuteCommand(b, IDC_SELECT_NEXT_TAB);
  Spin(0.2);
  Check(strip->active_index() == 2, @"Ctrl+Tab (IDC_SELECT_NEXT_TAB) selects the next tab");

  Note(@"scenario: reorder");
  {
    content::WebContents* first = strip->GetWebContentsAt(0);
    NSArray<XNSidebarTabRow*>* rows = TabRows(c);
    NSPoint p = CenterInWindow(rows[0]);
    NSRect last = RectInWindow(rows[2]);
    NSPoint to = NSMakePoint(NSMidX(last), NSMinY(last) - 2);
    Send(c, MouseEvent(w, NSEventTypeLeftMouseDown, p));
    for (int i = 1; i <= 8; ++i) {
      CGFloat f = i / 8.0;
      Send(c, MouseEvent(w, NSEventTypeLeftMouseDragged,
                         NSMakePoint(p.x + (to.x - p.x) * f,
                                     p.y + (to.y - p.y) * f)));
      Spin(0.02);
    }
    Check(c.sidebar.tabDragActive, @"dragging a row starts a tab drag");
    Spin(0.15);
    Send(c, MouseEvent(w, NSEventTypeLeftMouseUp, to));
    Spin(0.6);
    Check(strip->GetIndexOfWebContents(first) == 2,
          [NSString stringWithFormat:@"drop below the last row moves the tab to strip "
                                     @"index 2 (now %d: %@)",
                                     strip->GetIndexOfWebContents(first),
                                     StripTitles(strip)]);
    Check([RowTitles(c) isEqualToString:StripTitles(strip)],
          @"sidebar order matches the strip after the move");
    content::WebContents* moved = strip->GetWebContentsAt(2);
    [model moveTabAtIndex:2 toIndex:0];
    Spin(0.2);
    Check(strip->GetIndexOfWebContents(moved) == 0,
          @"model moveTabAtIndex moves it back to strip index 0");
  }

  Note(@"scenario: back / forward / reload");
  {
    // Active: example.com (index 2 after the moves). Navigate it to a page.
    strip->ActivateTabAt(2);
    Spin(0.2);
    std::string start = ActiveURL(strip);
    CommandBarOpen(c, b, IDC_FOCUS_LOCATION, PageURL(@"Charlie", @"mistyrose"));
    WaitFor(^{ return ActiveTitle(strip) == "Charlie"; }, 10);
    Spin(0.3);
    Check(strip->count() == 3 && ActiveTitle(strip) == "Charlie" && model.activeTab.canGoBack,
          @"Cmd+L navigation keeps the tab count, back enabled");
    NSButton* back = ButtonWithToolTip(c.toolbar, @"Back");
    NSButton* forward = ButtonWithToolTip(c.toolbar, @"Forward");
    Check(back && back.enabled, @"toolbar back button enabled");
    if (back) {
      ClickAt(c, CenterInWindow(back));
    }
    WaitFor(^{ return ActiveURL(strip) == start && ActiveDoneLoading(strip); }, 10);
    Check(ActiveURL(strip) == start,
          [NSString stringWithFormat:@"Back returns to %s (%s)", start.c_str(),
                                     ActiveURL(strip).c_str()]);
    Spin(0.3);
    Check(forward && forward.enabled, @"forward enabled after back");
    if (forward) {
      ClickAt(c, CenterInWindow(forward));
    }
    WaitFor(^{ return ActiveTitle(strip) == "Charlie"; }, 10);
    Check(ActiveTitle(strip) == "Charlie",
          [NSString stringWithFormat:@"Forward goes forward again (%s, can %d, "
                                     @"button %d)",
                                     ActiveURL(strip).c_str(),
                                     strip->GetActiveWebContents()
                                         ->GetController()
                                         .CanGoForward(),
                                     forward.enabled]);
    if (back) {
      ClickAt(c, CenterInWindow(back));
    }
    WaitFor(^{ return ActiveURL(strip) == start && ActiveDoneLoading(strip); }, 10);
    Spin(0.3);
    g_saw_loading = NO;
    content::WebContents* contents = strip->GetActiveWebContents();
    base::Time (^stamp)(void) = ^{
      content::NavigationEntry* entry =
          contents->GetController().GetLastCommittedEntry();
      return entry ? entry->GetTimestamp() : base::Time();
    };
    const base::Time before = stamp();
    NSButton* reload = ButtonWithToolTip(c.toolbar, @"Reload");
    if (reload) {
      ClickAt(c, CenterInWindow(reload));
      WaitFor(^{ return stamp() != before && !contents->IsLoading(); }, 10);
    }
    Note([NSString stringWithFormat:@"reload: button %d enabled %d url %s",
                                    reload != nil, reload.enabled,
                                    ActiveURL(strip).c_str()]);
    Check(reload && stamp() != before,
          @"toolbar reload reloads the page (WebContents loaded again)");
  }

  Note(@"scenario: close");
  {
    int before = strip->count();
    content::WebContents* active = strip->GetActiveWebContents();
    XNSidebarTabRow* activeRow = nil;
    for (XNSidebarTabRow* row in TabRows(c)) {
      if (row.active) activeRow = row;
    }
    NSButton* close = activeRow ? ButtonWithAction(activeRow, @selector(closeClicked:))
                                : nil;
    Check(close && !close.hiddenOrHasHiddenAncestor, @"active row shows its close button");
    if (close) {
      ClickAt(c, CenterInWindow(close));
    }
    WaitFor(^{ return strip->count() == before - 1; }, 3);
    Check(strip->count() == before - 1 &&
              strip->GetIndexOfWebContents(active) == TabStripModel::kNoTab,
          [NSString stringWithFormat:@"row close button closes the real tab (%d -> %d)",
                                     before, strip->count()]);
    Spin(0.3);
    Check(TabRows(c).count == (NSUInteger)strip->count(), @"sidebar drops the row");
    chrome::ExecuteCommand(b, IDC_CLOSE_TAB);
    WaitFor(^{ return strip->count() == before - 2; }, 3);
    Check(strip->count() == before - 2, @"Cmd+W (IDC_CLOSE_TAB) closes the active tab");
    Spin(0.3);
    Check(TabRows(c).count == 1, @"one row left");
  }

  Note(@"scenario: glass");
  {
    Class glass = NSClassFromString(@"NSGlassEffectView");
    Check(!glass || ViewsOfClass(c.toolbar, glass).count + ViewsOfClass(c.sidebar, glass).count > 0,
          @"toolbar / sidebar use NSGlassEffectView (macOS 26+)");
    Snapshot(w, @"04-glass");
  }

  Note(@"scenario: sidebar toggle");
  {
    // Before the fix the button sent toggleSidebar: to the window's
    // windowController, which in attached mode is not Xenon's controller.
    id oldTarget = [NSApp targetForAction:@selector(toggleSidebar:)
                                       to:w.windowController
                                     from:nil];
    Note([NSString stringWithFormat:@"window.windowController %@, old route "
                                    @"target %@ (key %d)",
                                    [w.windowController className],
                                    [oldTarget className], w.isKeyWindow]);
    NSView* toggle = c.sidebar.toggleButton;
    const NSRect docked = PageRect(w);
    const NSRect dockedHole = RectInWindow(c.webContentsContainer.superview);
    Check(c.sidebarVisible && NSWidth(docked) > 0 &&
              NSMinX(docked) > NSMaxX(RectInWindow(c.sidebar)),
          [NSString stringWithFormat:@"docked: page %@ right of the sidebar",
                                     RectString(docked)]);
    ClickAt(c, CenterInWindow(toggle));
    WaitFor(^{ return NSMinX(PageRect(w)) <= kXNChromeInset + 1; }, 3);
    Spin(0.3);
    NSRect hidden = PageRect(w);
    NSRect hiddenHole = RectInWindow(c.webContentsContainer.superview);
    Check(!c.sidebarVisible && !c.sidebarPeeking,
          @"clicking the sidebar toggle hides the sidebar");
    Check(NSMaxX(RectInWindow(c.sidebar)) <= NSMinX(RectInWindow(c.sidebar.superview)) + 1,
          @"hidden sidebar is slid off the window");
    Check(std::fabs(NSMinX(hidden) - kXNChromeInset) <= 1 &&
              std::fabs(NSMaxX(hidden) - NSMaxX(docked)) <= 1 &&
              NSWidth(hidden) >= NSWidth(docked) + kXNSidebarWidth - 1,
          [NSString stringWithFormat:@"Chromium's contents expand to the window "
                                     @"(%@ -> %@)",
                                     RectString(docked), RectString(hidden)]);
    Check(std::fabs(NSMinX(hidden) - NSMinX(hiddenHole)) <= 1 &&
              std::fabs(NSWidth(hidden) - NSWidth(hiddenHole)) <= 1 &&
              NSWidth(hiddenHole) > NSWidth(dockedHole),
          [NSString stringWithFormat:@"Xenon hole follows (%@)",
                                     RectString(hiddenHole)]);
    Snapshot(w, @"05-sidebar-hidden");

    // Peek: pointer at the left edge slides the sidebar over the page.
    NSRect root = RectInWindow(c.sidebar.superview);
    XNBoxView.testPointerLocationInWindow =
        NSMakePoint(NSMinX(root) + 2, NSMidY(root));
    [c updatePeekFromPointer];
    WaitFor(^{ return NSMinX(RectInWindow(c.sidebar)) >= kXNChromeInset - 1; }, 2);
    Spin(0.2);
    Check(c.sidebarPeeking && !c.sidebarVisible &&
              std::fabs(NSMinX(RectInWindow(c.sidebar)) - kXNChromeInset) <= 1,
          @"peek: left-edge hover slides the sidebar in");
    Check(NSEqualRects(PageRect(w), hidden),
          @"peek: Chromium's contents do not reflow");
    Snapshot(w, @"06-sidebar-peek");
    XNBoxView.testPointerLocationInWindow =
        NSMakePoint(NSMidX(hidden), NSMidY(hidden));
    [c updatePeekFromPointer];
    Spin(0.4);
    Check(!c.sidebarPeeking &&
              NSMaxX(RectInWindow(c.sidebar)) <= NSMinX(root) + 1,
          @"peek: leaving the sidebar slides it away");

    // Peek again, then click the toggle (in the peeking sidebar): docks.
    XNBoxView.testPointerLocationInWindow =
        NSMakePoint(NSMinX(root) + 2, NSMidY(root));
    [c updatePeekFromPointer];
    Spin(0.4);
    ClickAt(c, CenterInWindow(toggle));
    XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
    WaitFor(^{ return std::fabs(NSMinX(PageRect(w)) - NSMinX(docked)) <= 1; }, 3);
    Spin(0.3);
    Check(c.sidebarVisible && !c.sidebarPeeking,
          @"clicking the toggle again shows (docks) the sidebar");
    Check(NSEqualRects(PageRect(w), docked) &&
              NSEqualRects(RectInWindow(c.webContentsContainer.superview), dockedHole),
          [NSString stringWithFormat:@"Chromium's contents shrink back (%@)",
                                     RectString(PageRect(w))]);

    // ⌃⌘S (Chromium's menu has no such item: Xenon's event monitor).
    ToggleShortcut(c);
    WaitFor(^{ return NSMinX(PageRect(w)) <= kXNChromeInset + 1; }, 3);
    Check(!c.sidebarVisible && NSEqualRects(PageRect(w), hidden),
          @"Ctrl+Cmd+S hides the sidebar and expands the contents");
    ToggleShortcut(c);
    WaitFor(^{ return std::fabs(NSMinX(PageRect(w)) - NSMinX(docked)) <= 1; }, 3);
    Spin(0.3);
    Check(c.sidebarVisible && NSEqualRects(PageRect(w), docked),
          @"Ctrl+Cmd+S shows it again");
    NSRect tr = RectInWindow(toggle);
    Check(NSHeight(tr) >= 21 && NSHeight(tr) <= 24 && NSWidth(tr) >= 26,
          [NSString stringWithFormat:@"toggle pill is %gx%g", NSWidth(tr),
                                     NSHeight(tr)]);
  }

  Note(@"scenario: page geometry");
  {
    CommandBarOpen(c, b, IDC_FOCUS_LOCATION, ViewportPageURL());
    WaitFor(^{ return ActiveTitle(strip).rfind("vp", 0) == 0 &&
                      ActiveTitle(strip).size() > 2; }, 10);
    CheckPageGeometry(xw, strip, @"docked");
    SnapshotAppearances(w, @"09-geometry-docked");
    const NSRect frame = w.frame;
    [w setFrame:NSInsetRect(frame, 70, 50) display:YES];
    WaitFor(^{ return std::fabs(NSHeight(PageRect(w)) -
                                NSHeight(RectInWindow(
                                    c.webContentsContainer.superview))) <= 1 &&
                      NSHeight(PageRect(w)) < NSHeight(frame) - 150; }, 3);
    CheckPageGeometry(xw, strip, @"resized");
    SnapshotAppearances(w, @"09-geometry-resized");
    ToggleShortcut(c);
    WaitFor(^{ return NSMinX(PageRect(w)) <= kXNChromeInset + 1; }, 3);
    Spin(0.4);
    CheckPageGeometry(xw, strip, @"resized, sidebar hidden");
    SnapshotAppearances(w, @"09-geometry-hidden");
    [w setFrame:frame display:YES];
    WaitFor(^{ return NSWidth(PageRect(w)) > NSWidth(frame) - 20; }, 3);
    CheckPageGeometry(xw, strip, @"sidebar hidden");
    ToggleShortcut(c);
    WaitFor(^{ return NSMinX(PageRect(w)) > kXNChromeInset + 100; }, 3);
    Spin(0.4);
    CheckPageGeometry(xw, strip, @"docked again");
  }

  Note(@"scenario: second window");
  {
    chrome::ExecuteCommand(b, IDC_NEW_WINDOW);
    WaitFor(^{ return XenonWindow::All().size() == 2; }, 10);
    Check(XenonWindow::All().size() == 2, @"Cmd+N window gets its own Xenon");
    XenonWindow* other = nullptr;
    for (XenonWindow* x : XenonWindow::All()) {
      if (x != xw) other = x;
    }
    if (other) {
      XNBrowserWindowController* c2 = other->controller();
      Spin(1.5);
      Check(c2.attached && c2.window != w && c2.sidebar.window == c2.window &&
                other->browser()->GetTabStripModel()->count() == 1,
            @"second window: Xenon attached, one tab");
      Check(TabRows(c2).count == 1 && TabRows(c).count == 1,
            @"each window lists only its own tabs");
      Snapshot(c2.window, @"05-second-window");
      chrome::ExecuteCommand(other->browser(), IDC_CLOSE_WINDOW);
      WaitFor(^{ return XenonWindow::All().size() == 1; }, 10);
      Spin(1);
      Check(XenonWindow::All().size() == 1, @"closing the second window detaches its Xenon");
    }
    Check(c.sidebar.window == w && TabRows(c).count == 1,
          @"first window still intact");
  }

  RunIconScenarios(xw);
  RunAutocompleteScenarios(xw);

  Check(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier !=
            getpid(),
        @"never became the frontmost app");
  fprintf(stderr, "XENON-SELFTEST # %d assertions, %d failed\n", g_count,
          g_failures);
  fflush(stderr);
}

void RunAndQuit() {
  RunSelfTest();
  // Quit through the normal path (exercises Xenon teardown on exit).
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, base::BindOnce([] {
        std::vector<XenonWindow*> all = XenonWindow::All();
        if (!all.empty()) {
          chrome::ExecuteCommand(all.front()->browser(), IDC_EXIT);
        }
      }),
      base::Seconds(1));
}

}  // namespace

void MaybeStartSelfTest() {
  static bool started = false;
  const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  if (started || !cl->HasSwitch(kSwitch)) {
    return;
  }
  started = true;
  std::string out = cl->GetSwitchValueASCII(kSwitch);
  if (!out.empty()) {
    g_out_dir = base::SysUTF8ToNSString(out);
  }
  DisableActivation();
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, base::BindOnce(&RunAndQuit), base::Seconds(2));
}

}  // namespace xenon
