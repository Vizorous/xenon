// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// One per Chromium browser window: owns the Chromium-backed Xenon model and
// the Xenon chrome attached to the browser's NSWindow.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_WINDOW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_WINDOW_H_

#import <AppKit/AppKit.h>

#include <string>
#include <vector>

#include "base/callback_list.h"
#include "base/memory/raw_ptr.h"
#include "base/scoped_observation.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_anchor_hooks.h"
#include "ui/gfx/geometry/insets.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/views/widget/widget.h"
#include "ui/views/widget/widget_observer.h"

class BrowserWindowInterface;
@class XNBrowserWindowController;
@class XNChromiumBrowserModel;

namespace views {
class View;
}

namespace xenon {

// Adds "Chromium Settings…" (no shortcut, opens chrome://settings) after the
// app menu's "Settings…" (Cmd+,, which opens Xenon's native window). Once;
// returns whether the item exists afterwards.
bool InstallChromiumSettingsMenuItem();

class XenonWindow : public views::WidgetObserver {
 public:
  // |browser_view| is the BrowserView (as a views::View) hosted in |window|;
  // it is relaid out whenever the Xenon web contents area moves.
  // |content_view|: Chromium's content view when it is not |window|'s own
  // (a Space member living in a shared window, feature XenonSharedWindow).
  XenonWindow(BrowserWindowInterface* browser,
              views::View* browser_view,
              NSWindow* window,
              NSView* content_view = nil);
  XenonWindow(const XenonWindow&) = delete;
  XenonWindow& operator=(const XenonWindow&) = delete;
  ~XenonWindow() override;

  // The Xenon window of |browser|, or nullptr.
  static XenonWindow* FromBrowser(BrowserWindowInterface* browser);
  // Every live Xenon window (self-test).
  static std::vector<XenonWindow*> All();

  BrowserWindowInterface* browser() const { return browser_; }
  XNBrowserWindowController* controller() const { return controller_; }
  XNChromiumBrowserModel* model() const { return model_; }
  views::View* browser_view() const { return browser_view_; }
  // Lives in another Browser's native window (shared window member).
  bool shared_member() const { return shared_member_; }

  // Insets of the web contents area from the window's content edges (DIPs).
  gfx::Insets GetContentsInsets() const;
  // Before attaching: docked sidebar, Xenon's standard insets.
  static gfx::Insets DefaultContentsInsets();
  // Radius of the page's bottom corners (= the backdrop hole's), DIPs.
  float GetContentsCornerRadius() const;
  static constexpr float kDefaultContentsCornerRadius = 12;

  // Subscribes to the browser's FullscreenController once it exists.
  void MaybeObserveFullscreen();

  // See xenon::HandleBrowserCommand().
  bool HandleCommand(int command_id);

  // Screen rect (DIPs) of the Xenon toolbar control |kind| anchors at, or the
  // button of extension action |action_id| (when not empty).
  gfx::Rect AnchorScreenRect(BubbleAnchorKind kind,
                             const std::string& action_id) const;

  // views::WidgetObserver:
  void OnWidgetDestroying(views::Widget* widget) override;
  void OnWidgetVisibilityChanged(views::Widget* widget, bool visible) override;

 private:
  void Detach();
  // FullscreenController: page (tab) fullscreen started or ended.
  void OnFullscreenStateChanged();

  raw_ptr<BrowserWindowInterface> browser_;
  raw_ptr<views::View> browser_view_;
  XNChromiumBrowserModel* __strong model_;
  XNBrowserWindowController* __strong controller_;
  base::ScopedObservation<views::Widget, views::WidgetObserver>
      widget_observation_{this};
  base::CallbackListSubscription fullscreen_subscription_;
  bool fullscreen_observed_ = false;
  bool shared_member_ = false;
};

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_WINDOW_H_
