// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"

#include <objc/message.h>
#include <objc/runtime.h>
#include <string.h>

#include <map>
#include <utility>

#include "base/logging.h"
#include "ui/views/cocoa/native_widget_mac_ns_window_host.h"
#include "ui/views/widget/widget.h"

namespace {

char kStateKey;
char kContentOwnerKey;  // On a moved content view: its proxy (weak box).

}  // namespace

// Per proxy: its host, its moved content view, whether its member is
// visible to Chromium / the shown one, and a re-entrancy count (while > 0
// the proxy's own NSWindow behaviour is used: Xenon is syncing it, not
// Chromium asking for something).
@interface XNMemberProxyState : NSObject {
 @public
  __weak NSWindow* host;
  NSView* content;
  BOOL visible;    // Reported visible to Chromium (compositor, page).
  BOOL shown;      // The member on screen: key / main with the host.
  BOOL forceKey;   // SharedWindowActivate() in progress.
  BOOL hiddenByChromium;  // Widget::Hide() while shown (closing, quitting).
  int syncing;
}
@end

@implementation XNMemberProxyState
@end

@interface XNWeakWindowBox : NSObject {
 @public
  __weak NSWindow* window;
}
@end

@implementation XNWeakWindowBox
@end

namespace {

void (^g_order_handler)(NSWindow*, BOOL, BOOL) = nil;
void (^g_close_handler)(NSWindow*) = nil;

XNMemberProxyState* StateOf(id window) {
  return window ? objc_getAssociatedObject(window, &kStateKey) : nil;
}

// The proxy's host while it is a live proxy.
NSWindow* LiveHost(id window) {
  XNMemberProxyState* s = StateOf(window);
  return s ? s->host : nil;
}

// The member windows' class (Chromium's browser NSWindow class) gets the
// proxy behaviour installed once: each overridden method checks whether
// |self| is a live proxy and otherwise runs the original implementation.
// (Swapping the class of one instance does not work: AppKit / Chromium
// KVO-observe browser windows, so their isa is already KVO's subclass.)
std::map<std::pair<Class, SEL>, IMP>& Originals() {
  static std::map<std::pair<Class, SEL>, IMP>* originals =
      new std::map<std::pair<Class, SEL>, IMP>();
  return *originals;
}

IMP OriginalFor(id self, SEL cmd) {
  for (Class c = object_getClass(self); c; c = class_getSuperclass(c)) {
    auto it = Originals().find({c, cmd});
    if (it != Originals().end()) {
      return it->second;
    }
  }
  return nullptr;
}

template <typename R, typename... Args>
R Super(id self, SEL cmd, Args... args) {
  IMP imp = OriginalFor(self, cmd);
  CHECK(imp);
  return reinterpret_cast<R (*)(id, SEL, Args...)>(imp)(self, cmd, args...);
}

// Sends |sel| (a ViewsNSWindowDelegate selector taking a notification) to
// the proxy's Chromium delegate.
void SendToDelegate(NSWindow* proxy, SEL sel, NSNotificationName name) {
  id delegate = proxy.delegate;
  if (![delegate respondsToSelector:sel]) {
    return;
  }
  NSNotification* note = [NSNotification notificationWithName:name ?: @"XNSharedWindow"
                                                        object:proxy];
  reinterpret_cast<void (*)(id, SEL, id)>(objc_msgSend)(delegate, sel, note);
}

// Chromium re-reads -isVisible / -occlusionState of the proxy.
void PokeVisibility(NSWindow* proxy) {
  SendToDelegate(proxy, NSSelectorFromString(@"onWindowOrderChanged:"), nil);
  SendToDelegate(proxy, @selector(windowDidChangeOcclusionState:),
                 NSWindowDidChangeOcclusionStateNotification);
}

void HandleOrder(NSWindow* proxy, BOOL show, BOOL key) {
  // Chromium's own view of the proxy: hidden after Hide() until a show.
  StateOf(proxy)->hiddenByChromium = !show;
  if (g_order_handler) {
    g_order_handler(proxy, show, key);
  }
  PokeVisibility(proxy);
}

bool IsKeyish(NSNotificationName name) {
  return [name isEqualToString:NSWindowDidBecomeKeyNotification] ||
         [name isEqualToString:NSWindowDidResignKeyNotification] ||
         [name isEqualToString:NSWindowDidBecomeMainNotification] ||
         [name isEqualToString:NSWindowDidResignMainNotification];
}

}  // namespace

// Method bodies installed on the browser window class (never instantiated).
// |self| is always the proxy; the original behaviour is reached through
// Super() (the original implementation), not `super`.
@interface XNMemberProxyTemplate : NSWindow
@end

@implementation XNMemberProxyTemplate

- (BOOL)isVisible {
  NSWindow* host = LiveHost(self);
  if (!host) {
    return Super<BOOL>(self, _cmd);
  }
  XNMemberProxyState* s = StateOf(self);
  return s->visible && !s->hiddenByChromium && host.visible;
}

- (NSWindowOcclusionState)occlusionState {
  NSWindow* host = LiveHost(self);
  if (!host) {
    return Super<NSWindowOcclusionState>(self, _cmd);
  }
  return StateOf(self)->visible ? host.occlusionState : 0;
}

- (BOOL)isOnActiveSpace {
  NSWindow* host = LiveHost(self);
  return host ? host.onActiveSpace : Super<BOOL>(self, _cmd);
}

- (BOOL)isKeyWindow {
  NSWindow* host = LiveHost(self);
  if (!host) {
    return Super<BOOL>(self, _cmd);
  }
  XNMemberProxyState* s = StateOf(self);
  return s->forceKey || (s->shown && host.keyWindow);
}

- (BOOL)hasKeyAppearance {
  NSWindow* host = LiveHost(self);
  if (!host) {
    return Super<BOOL>(self, _cmd);
  }
  return StateOf(self)->shown && host.keyWindow;
}

- (BOOL)isMainWindow {
  NSWindow* host = LiveHost(self);
  return host ? (StateOf(self)->shown && host.mainWindow) : Super<BOOL>(self, _cmd);
}

// Chromium reads a browser window's content view as the window's root view
// (platform_util::GetViewForWindow(), bubble parents): the moved one.
- (NSView*)contentView {
  XNMemberProxyState* s = StateOf(self);
  return s && s->host && s->content ? s->content : Super<NSView*>(self, _cmd);
}

- (NSScreen*)screen {
  NSWindow* host = LiveHost(self);
  return host ? host.screen : Super<NSScreen*>(self, _cmd);
}

- (CGFloat)backingScaleFactor {
  NSWindow* host = LiveHost(self);
  return host ? host.backingScaleFactor : Super<CGFloat>(self, _cmd);
}

- (BOOL)isZoomed {
  NSWindow* host = LiveHost(self);
  return host ? host.zoomed : Super<BOOL>(self, _cmd);
}

- (BOOL)isMiniaturized {
  NSWindow* host = LiveHost(self);
  return host ? host.miniaturized : Super<BOOL>(self, _cmd);
}

// Views activates the app before showing a window unless this is true: the
// host decides (only a background launch keeps the app inactive).
- (bool)activationIndependence {
  NSWindow* host = LiveHost(self);
  if (!host) {
    return Super<bool>(self, _cmd);
  }
  return [host respondsToSelector:@selector(activationIndependence)]
             ? [(id<XNSharedWindowHost>)host activationIndependence]
             : true;
}

// Never anywhere a window can be listed or captured.
- (BOOL)isExcludedFromWindowsMenu {
  return LiveHost(self) ? YES : Super<BOOL>(self, _cmd);
}

- (NSWindowSharingType)sharingType {
  return LiveHost(self) ? NSWindowSharingNone : Super<NSWindowSharingType>(self, _cmd);
}

- (BOOL)isRestorable {
  return LiveHost(self) ? NO : Super<BOOL>(self, _cmd);
}

- (BOOL)_isConsideredOpenForPersistentState {
  return LiveHost(self) ? NO : Super<BOOL>(self, _cmd);
}

- (BOOL)isAccessibilityElement {
  return LiveHost(self) ? NO : Super<BOOL>(self, _cmd);
}

- (BOOL)canBecomeKeyWindow {
  return LiveHost(self) ? NO : Super<BOOL>(self, _cmd);
}

- (BOOL)canBecomeMainWindow {
  return LiveHost(self) ? NO : Super<BOOL>(self, _cmd);
}

// The Window menu, Mission Control and the Dock show the host's title: the
// shown member's.
- (void)setTitle:(NSString*)title {
  Super<void>(self, _cmd, title);
  NSWindow* host = LiveHost(self);
  if (host && StateOf(self)->shown && title) {
    host.title = title;
  }
}

// Sheets (open / save panels, window-modal alerts) hang from the host.
- (void)beginSheet:(NSWindow*)sheet completionHandler:(void (^)(NSModalResponse))handler {
  NSWindow* host = LiveHost(self);
  host ? [host beginSheet:sheet completionHandler:handler]
       : Super<void>(self, _cmd, sheet, handler);
}

- (void)beginCriticalSheet:(NSWindow*)sheet
         completionHandler:(void (^)(NSModalResponse))handler {
  NSWindow* host = LiveHost(self);
  host ? [host beginCriticalSheet:sheet completionHandler:handler]
       : Super<void>(self, _cmd, sheet, handler);
}

- (void)endSheet:(NSWindow*)sheet {
  NSWindow* host = LiveHost(self);
  host ? [host endSheet:sheet] : Super<void>(self, _cmd, sheet);
}

- (void)endSheet:(NSWindow*)sheet returnCode:(NSModalResponse)code {
  NSWindow* host = LiveHost(self);
  host ? [host endSheet:sheet returnCode:code] : Super<void>(self, _cmd, sheet, code);
}

- (NSWindow*)attachedSheet {
  NSWindow* host = LiveHost(self);
  return host ? host.attachedSheet : Super<NSWindow*>(self, _cmd);
}

- (NSArray<NSWindow*>*)sheets {
  NSWindow* host = LiveHost(self);
  return host ? host.sheets : Super<NSArray<NSWindow*>*>(self, _cmd);
}

// The member's CommandDispatcher walks the views: they live in the host.
- (BOOL)defaultPerformKeyEquivalent:(NSEvent*)event {
  NSWindow* host = LiveHost(self);
  if (host && [host respondsToSelector:@selector(xn_viewsPerformKeyEquivalent:)]) {
    return [(id<XNSharedWindowHost>)host xn_viewsPerformKeyEquivalent:event];
  }
  return Super<BOOL>(self, _cmd, event);
}

- (void)orderWindow:(NSWindowOrderingMode)mode relativeTo:(NSInteger)other {
  XNMemberProxyState* s = StateOf(self);
  if (!s || !s->host || s->syncing) {
    Super<void>(self, _cmd, mode, other);
    return;
  }
  HandleOrder(self, mode != NSWindowOut, NO);
}

- (void)orderWindowByShuffling:(NSWindowOrderingMode)mode relativeTo:(NSInteger)other {
  XNMemberProxyState* s = StateOf(self);
  if (!s || !s->host || s->syncing) {
    Super<void>(self, _cmd, mode, other);
    return;
  }
  HandleOrder(self, mode != NSWindowOut, NO);
}

- (void)orderFront:(id)sender {
  LiveHost(self) ? HandleOrder(self, YES, NO) : Super<void>(self, _cmd, sender);
}

- (void)orderFrontRegardless {
  LiveHost(self) ? HandleOrder(self, YES, NO) : Super<void>(self, _cmd);
}

- (void)orderBack:(id)sender {
  LiveHost(self) ? HandleOrder(self, YES, NO) : Super<void>(self, _cmd, sender);
}

- (void)orderOut:(id)sender {
  XNMemberProxyState* s = StateOf(self);
  if (s && s->host && !s->syncing) {
    HandleOrder(self, NO, NO);
    return;
  }
  Super<void>(self, _cmd, sender);
}

- (void)makeKeyAndOrderFront:(id)sender {
  NSWindow* host = LiveHost(self);
  if (!host) {
    Super<void>(self, _cmd, sender);
    return;
  }
  HandleOrder(self, YES, YES);
  if (StateOf(self)->shown) {
    [host makeKeyWindow];
  }
}

- (void)makeKeyWindow {
  NSWindow* host = LiveHost(self);
  if (!host) {
    Super<void>(self, _cmd);
  } else if (StateOf(self)->shown) {
    [host makeKeyWindow];
  }
}

- (void)makeMainWindow {
  NSWindow* host = LiveHost(self);
  if (!host) {
    Super<void>(self, _cmd);
  } else if (StateOf(self)->shown) {
    [host makeMainWindow];
  }
}

// Geometry belongs to the host: Chromium's requests on a member go there;
// the host's notifications then sync every proxy.
- (void)toggleFullScreen:(id)sender {
  XNMemberProxyState* s = StateOf(self);
  if (!s || !s->host) {
    Super<void>(self, _cmd, sender);
  } else if (!s->syncing) {
    [s->host toggleFullScreen:sender];
  }
}

- (void)performZoom:(id)sender {
  NSWindow* host = LiveHost(self);
  host ? [host performZoom:sender] : Super<void>(self, _cmd, sender);
}

- (void)zoom:(id)sender {
  NSWindow* host = LiveHost(self);
  host ? [host zoom:sender] : Super<void>(self, _cmd, sender);
}

- (void)miniaturize:(id)sender {
  NSWindow* host = LiveHost(self);
  host ? [host miniaturize:sender] : Super<void>(self, _cmd, sender);
}

- (void)performMiniaturize:(id)sender {
  NSWindow* host = LiveHost(self);
  host ? [host performMiniaturize:sender] : Super<void>(self, _cmd, sender);
}

- (void)deminiaturize:(id)sender {
  NSWindow* host = LiveHost(self);
  host ? [host deminiaturize:sender] : Super<void>(self, _cmd, sender);
}

// The host owns the geometry: a proxy mirrors its frame exactly. AppKit
// would clamp a titled window below the menu bar, so the proxy of a
// fullscreen host would end up shorter than the host.
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen*)screen {
  return LiveHost(self) ? frameRect : Super<NSRect>(self, _cmd, frameRect, screen);
}

- (void)setFrame:(NSRect)frame display:(BOOL)display {
  XNMemberProxyState* s = StateOf(self);
  if (s && s->host && !s->syncing) {
    [s->host setFrame:frame display:display];
    return;
  }
  Super<void>(self, _cmd, frame, display);
}

- (void)setFrame:(NSRect)frame display:(BOOL)display animate:(BOOL)animate {
  XNMemberProxyState* s = StateOf(self);
  if (s && s->host && !s->syncing) {
    [s->host setFrame:frame display:display animate:animate];
    return;
  }
  Super<void>(self, _cmd, frame, display, animate);
}

// Focus: the member's views live in the host, so the host's first responder
// is theirs.
- (BOOL)makeFirstResponder:(NSResponder*)responder {
  XNMemberProxyState* s = StateOf(self);
  NSWindow* host = s ? s->host : nil;
  if (!host) {
    return Super<BOOL>(self, _cmd, responder);
  }
  if (!responder) {
    id current = host.firstResponder;
    if ([current isKindOfClass:NSView.class] && s->content &&
        [(NSView*)current isDescendantOf:s->content]) {
      return [host makeFirstResponder:nil];
    }
    return YES;
  }
  if ([responder isKindOfClass:NSView.class] && ((NSView*)responder).window == host) {
    // A hidden member never takes the window's focus from the shown one.
    return s->shown ? [host makeFirstResponder:responder] : NO;
  }
  return Super<BOOL>(self, _cmd, responder);
}

- (NSResponder*)firstResponder {
  XNMemberProxyState* s = StateOf(self);
  NSWindow* host = s ? s->host : nil;
  if (host) {
    id current = host.firstResponder;
    if ([current isKindOfClass:NSView.class] && s->content &&
        [(NSView*)current isDescendantOf:s->content]) {
      return current;
    }
  }
  return Super<NSResponder*>(self, _cmd);
}

// Bubbles and menus of a member hang from the host.
- (void)addChildWindow:(NSWindow*)child ordered:(NSWindowOrderingMode)place {
  NSWindow* host = LiveHost(self);
  host ? [host addChildWindow:child ordered:place]
       : Super<void>(self, _cmd, child, place);
}

- (void)removeChildWindow:(NSWindow*)child {
  NSWindow* host = LiveHost(self);
  if (host && child.parentWindow == host) {
    [host removeChildWindow:child];
    return;
  }
  Super<void>(self, _cmd, child);
}

- (void)close {
  if (StateOf(self)) {
    if (LiveHost(self) && g_close_handler) {
      // The host shows another member before this one's views leave it.
      g_close_handler(self);
    }
    xenon::SharedWindowRelease(self);  // A plain window again.
  }
  Super<void>(self, _cmd);
}

@end

// Installed on Chromium's content view class: -[BridgedContentView hitTest:]
// answers for its root view without checking whether it is hidden, so a
// hidden Space's content view above the shown one would take its clicks.
@interface XNMemberContentTemplate : NSView
@end

@implementation XNMemberContentTemplate
- (NSView*)hitTest:(NSPoint)point {
  if (self.hidden) {
    return nil;
  }
  return Super<NSView*>(self, _cmd, point);
}
@end

namespace {

// Installs |tmpl|'s methods on |base| (once per class and template).
bool InstallMethods(Class base, Class tmpl) {
  static NSMutableSet<NSString*>* installed = [NSMutableSet set];
  NSString* key = [NSString stringWithFormat:@"%s/%s", class_getName(base), class_getName(tmpl)];
  if ([installed containsObject:key]) {
    return true;
  }
  unsigned int count = 0;
  Method* methods = class_copyMethodList(tmpl, &count);
  for (unsigned int i = 0; i < count; ++i) {
    SEL sel = method_getName(methods[i]);
    Method existing = class_getInstanceMethod(base, sel);
    if (!existing) {
      continue;  // Nothing to override (e.g. a selector this class lacks).
    }
    Originals()[{base, sel}] = method_getImplementation(existing);
    IMP imp = method_getImplementation(methods[i]);
    if (!class_addMethod(base, sel, imp, method_getTypeEncoding(existing))) {
      // |base| defines it itself: replace in place (original kept above).
      method_setImplementation(class_getInstanceMethod(base, sel), imp);
    }
  }
  free(methods);
  [installed addObject:key];
  return true;
}

bool InstallProxyMethods(Class base) {
  return InstallMethods(base, XNMemberProxyTemplate.class);
}

// The host's own content view (an XNSharedWindowHost reports the shown
// member's as its -contentView).
NSView* HostContentView(NSWindow* host) {
  return [host respondsToSelector:@selector(xn_realContentView)]
             ? [(id<XNSharedWindowHost>)host xn_realContentView]
             : host.contentView;
}

views::Widget* WidgetOf(NSWindow* window) {
  return window ? views::Widget::GetWidgetForNativeWindow(gfx::NativeWindow(window))
                : nullptr;
}

}  // namespace

namespace xenon {

NSView* SharedWindowAdopt(views::Widget* widget, NSWindow* host) {
  NSWindow* window = widget ? widget->GetNativeWindow().GetNativeNSWindow() : nil;
  DVLOG(1) << "XENON-SHARED adopt window=" << (window != nil) << " host=" << (host != nil)
             << " same=" << (window == host) << " class="
             << (window ? class_getName(object_getClass(window)) : "-")
             << " content=" << (window.contentView != nil)
             << " hostContent=" << (HostContentView(host) != nil);
  if (!window || !host || window == host || StateOf(window)) {
    return nil;
  }
  NSView* content = window.contentView;
  NSView* hostContent = HostContentView(host);
  if (!content || !hostContent) {
    return nil;
  }
  // -class is the real class even under KVO.
  if (!InstallProxyMethods(window.class) ||
      !InstallMethods(content.class, XNMemberContentTemplate.class)) {
    return nil;
  }
  XNMemberProxyState* s = [[XNMemberProxyState alloc] init];
  s->host = host;
  s->content = content;
  s->shown = NO;
  // Chromium's contract for a widget whose content view lives in another
  // window (see NativeWidgetMac::GetNativeView()).
  widget->SetNativeWindowProperty(views::NativeWidgetMacNSWindowHost::kMovedContentNSView,
                                  (__bridge void*)content);
  objc_setAssociatedObject(window, &kStateKey, s, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  XNWeakWindowBox* box = [[XNWeakWindowBox alloc] init];
  box->window = window;
  objc_setAssociatedObject(content, &kContentOwnerKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (window.visible) {
    ++s->syncing;  // Never on screen from now on.
    [window orderOut:nil];
    --s->syncing;
  }
  content.hidden = YES;
  // Inside the host's content view, never beside it: AppKit forwards an
  // event no view handles (-cursorUpdate: from Chromium's tracking area)
  // from a view outside the window's content view to [contentView hitTest:]'s
  // answer, and from inside it up to the window. A member's views beside the
  // host's content view, answered by its -hitTest:, sent every cursor update
  // round that loop until the stack ran out. Below the earlier members (and
  // their Xenon chrome, which is built next to this view).
  [hostContent addSubview:content positioned:NSWindowBelow relativeTo:nil];
  content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  content.frame = hostContent.bounds;
  SharedWindowSyncFrame(window);
  if (host.styleMask & NSWindowStyleMaskFullScreen) {
    // Joins a fullscreen window: Chromium's fullscreen state follows.
    SharedWindowForward(window, NSWindowWillEnterFullScreenNotification);
    SharedWindowForward(window, NSWindowDidEnterFullScreenNotification);
  }
  PokeVisibility(window);
  return content;
}

bool SharedWindowIsProxy(NSWindow* window) {
  return LiveHost(window) != nil;
}

NSWindow* SharedWindowHostOf(NSWindow* proxy) {
  return LiveHost(proxy);
}

NSView* SharedWindowContentOf(NSWindow* proxy) {
  XNMemberProxyState* s = StateOf(proxy);
  return s ? s->content : nil;
}

BOOL SharedWindowIsShown(NSWindow* proxy) {
  XNMemberProxyState* s = StateOf(proxy);
  return s && s->shown;
}

void SharedWindowSetShown(NSWindow* proxy, BOOL shown) {
  XNMemberProxyState* s = StateOf(proxy);
  NSWindow* host = s ? s->host : nil;
  if (!host) {
    return;
  }
  const BOOL was = s->shown;
  s->shown = shown;
  s->visible = shown;
  s->hiddenByChromium = NO;
  if (s->content.superview && s->content.window == host) {
    s->content.frame = HostContentView(host).bounds;
    s->content.hidden = !shown;
  }
  if (shown) {
    NSString* title = proxy.title;
    if (title.length) {
      host.title = title;
    }
  }
  PokeVisibility(proxy);
  if (host.keyWindow && was != shown) {
    // Key status follows the shown member: Chromium activates its widget
    // (focus restore, last-active Browser) or deactivates the hidden one.
    SendToDelegate(proxy, shown ? @selector(windowDidBecomeKey:) : @selector(windowDidResignKey:),
                   shown ? NSWindowDidBecomeKeyNotification : NSWindowDidResignKeyNotification);
  }
  if (host.mainWindow && was != shown) {
    SendToDelegate(proxy, shown ? @selector(windowDidBecomeMain:) : @selector(windowDidResignMain:),
                   shown ? NSWindowDidBecomeMainNotification : NSWindowDidResignMainNotification);
  }
}

void SharedWindowSetVisible(NSWindow* proxy, BOOL visible) {
  XNMemberProxyState* s = StateOf(proxy);
  if (!s || !s->host || s->shown || s->visible == visible) {
    return;
  }
  s->visible = visible;
  s->hiddenByChromium = NO;
  PokeVisibility(proxy);
}

void SharedWindowActivate(NSWindow* proxy) {
  XNMemberProxyState* s = StateOf(proxy);
  NSWindow* host = s ? s->host : nil;
  if (!host || (s->shown && host.keyWindow)) {
    return;  // Already active.
  }
  s->forceKey = YES;
  SendToDelegate(proxy, @selector(windowDidBecomeKey:), NSWindowDidBecomeKeyNotification);
  s->forceKey = NO;
  SendToDelegate(proxy, @selector(windowDidResignKey:), NSWindowDidResignKeyNotification);
}

void SharedWindowPokeVisibility(NSWindow* proxy) {
  if (LiveHost(proxy)) {
    PokeVisibility(proxy);
  }
}

void SharedWindowSyncFrame(NSWindow* proxy) {
  XNMemberProxyState* s = StateOf(proxy);
  NSWindow* host = s ? s->host : nil;
  if (!host) {
    return;
  }
  ++s->syncing;
  const NSRect frame = host.frame;
  if (!NSEqualRects(proxy.frame, frame)) {
    [proxy setFrame:frame display:NO];
  }
  // An ordered-out window may not post its own move / resize: Chromium
  // re-reads the frame either way.
  SendToDelegate(proxy, @selector(windowDidResize:), NSWindowDidResizeNotification);
  --s->syncing;
}

void SharedWindowForward(NSWindow* proxy, NSNotificationName name) {
  XNMemberProxyState* s = StateOf(proxy);
  if (!s || !s->host) {
    return;
  }
  if (IsKeyish(name) && !s->shown) {
    return;  // Only the shown member is ever key.
  }
  // NSWindowDidBecomeKeyNotification -> -windowDidBecomeKey:
  NSString* stem = [[name stringByReplacingOccurrencesOfString:@"NSWindow" withString:@""]
      stringByReplacingOccurrencesOfString:@"Notification"
                                withString:@""];
  SEL sel = NSSelectorFromString([NSString stringWithFormat:@"window%@:", stem]);
  ++s->syncing;
  SendToDelegate(proxy, sel, name);
  --s->syncing;
}

void SharedWindowRelease(NSWindow* proxy) {
  XNMemberProxyState* s = StateOf(proxy);
  if (!s) {
    return;
  }
  NSView* content = s->content;
  s->host = nil;
  objc_setAssociatedObject(proxy, &kStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (content) {
    objc_setAssociatedObject(content, &kContentOwnerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [content removeFromSuperview];
    content.hidden = NO;
    if (!proxy.contentView) {
      proxy.contentView = content;
    }
  }
  if (views::Widget* widget = WidgetOf(proxy)) {
    widget->SetNativeWindowProperty(views::NativeWidgetMacNSWindowHost::kMovedContentNSView,
                                    nullptr);
  }
}

NSWindow* SharedWindowProxyOfView(NSView* view) {
  for (NSView* v = view; v; v = v.superview) {
    XNWeakWindowBox* box = objc_getAssociatedObject(v, &kContentOwnerKey);
    if (box) {
      NSWindow* proxy = box->window;
      return LiveHost(proxy) ? proxy : nil;
    }
  }
  return nil;
}

void SharedWindowSetOrderRequestHandler(void (^handler)(NSWindow*, BOOL, BOOL)) {
  g_order_handler = [handler copy];
}

void SharedWindowSetViewOwner(NSView* view, NSWindow* proxy) {
  if (!view) {
    return;
  }
  XNWeakWindowBox* box = nil;
  if (proxy) {
    box = [[XNWeakWindowBox alloc] init];
    box->window = proxy;
  }
  objc_setAssociatedObject(view, &kContentOwnerKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void SharedWindowSetCloseHandler(void (^handler)(NSWindow*)) {
  g_close_handler = [handler copy];
}

}  // namespace xenon
