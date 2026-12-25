// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Member proxy windows: several Browsers of different profiles (one per
// Space) live in ONE native window, the Xenon window host's NSWindow (see
// xn_window_host.h). No Browser owns that window.
//
// Every member keeps its complete views::Widget (BrowserView, compositor,
// focus manager), but:
// - its content view (BridgedContentView, which carries the widget's
//   compositor layer and the web contents NSViews) is moved into the host
//   window's content view (inside it, never beside it in the frame view:
//   AppKit forwards unhandled events such as -cursorUpdate: from views
//   outside the content view to [contentView hitTest:]'s answer, which must
//   then lie inside it). This is the "moved content view" case Chromium
//   already supports for immersive fullscreen
//   (views::NativeWidgetMacNSWindowHost::kMovedContentNSView,
//   -[BridgedContentView adjustUiEventLocation:...]);
// - its own NSWindow becomes a proxy that is never ordered on screen (not in
//   the Window menu, Cmd-`, Mission Control, the Dock menu, window
//   restoration, the accessibility window list or screen sharing).
//   Xenon installs overrides on Chromium's browser NSWindow class once (at
//   runtime; a non-proxy window runs the original code; the class cannot be
//   swapped per instance because the windows are KVO-observed).
//   A proxy reports the host's state to Chromium: visible / occlusion only
//   while its member is visible, key / main only while it is the shown one,
//   the host's screen, zoom and miniaturize state, and a frame kept equal to
//   the host's (so the widget's bounds, restored bounds and maximized state
//   are the host's). Ordering, key, zoom, fullscreen, frame, sheet and child
//   window requests Chromium sends to the proxy go to the host.
// BrowserView::GetNativeWindow() of a member stays its proxy: Chromium maps
// Browser -> BrowserView through it (docs/xenon-decisions.md, Phase 0 spike).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SHARED_WINDOW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SHARED_WINDOW_H_

#import <AppKit/AppKit.h>

namespace views {
class Widget;
}

NS_ASSUME_NONNULL_BEGIN

// What a host window offers its proxies (XNHostWindow implements it).
@protocol XNSharedWindowHost
// -[NSWindow performKeyEquivalent:] of the host itself (the view walk), for
// a member's CommandDispatcher (-defaultPerformKeyEquivalent:).
- (BOOL)xn_viewsPerformKeyEquivalent:(NSEvent*)event;
// Whether views may activate the app when it shows a member (NO except
// during a background launch).
- (bool)activationIndependence;
// The window's own content view (below every member's views).
- (NSView*)xn_realContentView;
@end

namespace xenon {

// Moves |widget|'s content view into |host| (into the host's own content
// view, below the members already there) and turns the widget's NSWindow into a member
// proxy of |host|, hidden. Returns the moved content view, nil when it cannot
// (already a proxy, no content view).
NSView* _Nullable SharedWindowAdopt(views::Widget* widget, NSWindow* host);

bool SharedWindowIsProxy(NSWindow* _Nullable window);
// The host of a proxy (nil: not a proxy, or released).
NSWindow* _Nullable SharedWindowHostOf(NSWindow* _Nullable proxy);
// The moved content view of a proxy.
NSView* _Nullable SharedWindowContentOf(NSWindow* _Nullable proxy);

// Shown: the member's views are visible in the host and the proxy reports
// the host's visibility, occlusion and key / main status (taking key status
// over from the previously shown member when the host is key). Hidden: its
// views are hidden and it reports hidden (its page stops drawing) and not key.
void SharedWindowSetShown(NSWindow* proxy, BOOL shown);
BOOL SharedWindowIsShown(NSWindow* proxy);
// Before a switch: the proxy reports visible to Chromium (its compositor and
// page start drawing) while its views stay hidden.
void SharedWindowSetVisible(NSWindow* proxy, BOOL visible);
// Chromium activates the member (last-active Browser, last-used profile) as
// if its window became key, then deactivates it again unless the host is key.
void SharedWindowActivate(NSWindow* proxy);
// Chromium re-reads the proxy's visibility (the host was ordered in / out).
void SharedWindowPokeVisibility(NSWindow* proxy);

// Proxy frame = host frame (Chromium then reports the host's geometry).
void SharedWindowSyncFrame(NSWindow* proxy);

// Forwards a host notification (key, main, fullscreen, screen) to the
// proxy's Chromium window delegate, as if the proxy had received it.
void SharedWindowForward(NSWindow* proxy, NSNotificationName name);

// Puts the content view back into the proxy and makes it a plain (hidden)
// window again; used before a member closes.
void SharedWindowRelease(NSWindow* proxy);

// Called (synchronously, from inside Chromium) when Chromium asks a proxy to
// come on screen (Show(), Activate(), a link from another app; |key| when it
// asked for key status) or to go away (Hide()).
void SharedWindowSetOrderRequestHandler(
    void (^_Nullable handler)(NSWindow* proxy, BOOL show, BOOL key));

// The proxy whose moved content view holds |view| (nil: none).
NSWindow* _Nullable SharedWindowProxyOfView(NSView* _Nullable view);

// Marks |view| (outside every moved content view, e.g. in the Xenon chrome)
// as belonging to |proxy|: SharedWindowProxyOfView() and Chromium's widget
// lookup (NativeWidgetMacNSWindowHost::GetFromNativeView) answer |proxy| for
// it and its subviews. nil |proxy| clears it.
void SharedWindowSetViewOwner(NSView* view, NSWindow* _Nullable proxy);

// Called when a proxy's widget closes, before its content view leaves the
// host.
void SharedWindowSetCloseHandler(void (^_Nullable handler)(NSWindow* proxy));

}  // namespace xenon

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SHARED_WINDOW_H_
