// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Shared window (feature "XenonSharedWindow", Phase 0 spike): several
// Browsers of different profiles (one per Space) live in ONE native window.
//
// Mechanism ("member proxy windows"). The host is an ordinary Chromium
// browser NSWindow (the first Space's). Every other member keeps its complete
// views::Widget (BrowserView, compositor, focus manager), but:
// - its content view (BridgedContentView, which carries the widget's
//   compositor layer and the web contents NSViews) is moved into the host
//   window's frame view, next to the host's own content view. This is the
//   "moved content view" case Chromium already supports for immersive
//   fullscreen (views::NativeWidgetMacNSWindowHost::kMovedContentNSView,
//   -[BridgedContentView adjustUiEventLocation:...]);
// - its own NSWindow becomes a proxy that is never ordered on screen.
//   Xenon installs overrides on Chromium's browser NSWindow class once (at
//   runtime, Xenon side; a non-proxy window runs the original code; the class
//   cannot be swapped per instance because the windows are KVO-observed).
//   A proxy reports the host's state to Chromium: visible / key / main / occlusion only while the
//   member is the shown one, the host's screen, zoom and miniaturize state,
//   and a frame kept equal to the host's (so the widget's bounds, restored
//   bounds and maximized state are the host's). Ordering, key, zoom,
//   fullscreen and frame requests Chromium sends to the proxy go to the host.
// - BrowserView::GetNativeWindow() returns the host (one hook).
// A switch is a visibility toggle of the members' views plus mirrored key
// status (which makes the shown Browser the last active one).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SHARED_WINDOW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SHARED_WINDOW_H_

#import <AppKit/AppKit.h>

namespace views {
class Widget;
}

NS_ASSUME_NONNULL_BEGIN

namespace xenon {

// Whether new Space members share their group's window.
bool SharedWindowEnabled();

// Moves |widget|'s content view into |host| (frame view, above every
// existing content of the host) and turns the widget's NSWindow into a member
// proxy of |host|, initially hidden. Returns the moved content view, nil when
// it cannot (already a proxy, no content view).
NSView* _Nullable SharedWindowAdopt(views::Widget* widget, NSWindow* host);

bool SharedWindowIsProxy(NSWindow* _Nullable window);
// The host of a proxy (nil: not a proxy, or released).
NSWindow* _Nullable SharedWindowHostOf(NSWindow* _Nullable proxy);
// The moved content view of a proxy.
NSView* _Nullable SharedWindowContentOf(NSWindow* _Nullable proxy);

// Shown: the proxy reports the host's visibility, occlusion and key status
// (and takes over key status from the previously shown member); hidden: it
// reports hidden and not key. Its content view is shown / hidden with it.
void SharedWindowSetShown(NSWindow* proxy, BOOL shown);
BOOL SharedWindowIsShown(NSWindow* proxy);

// Proxy frame = host frame (Chromium then reports the host's geometry).
void SharedWindowSyncFrame(NSWindow* proxy);

// Forwards a host notification (key, main, fullscreen, screen) to the
// proxy's Chromium window delegate, as if the proxy had received it.
void SharedWindowForward(NSWindow* proxy, NSNotificationName name);

// Puts the content view back into the proxy and makes it a plain (hidden)
// window again; used before a member or its host closes.
void SharedWindowRelease(NSWindow* proxy);

// Called when Chromium asks a proxy to come on screen (Show(), a link from
// another app) or to go away (Hide()).
void SharedWindowSetOrderRequestHandler(
    void (^_Nullable handler)(NSWindow* proxy, BOOL show));

}  // namespace xenon

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SHARED_WINDOW_H_
