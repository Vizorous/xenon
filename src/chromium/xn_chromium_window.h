// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// One per Chromium browser window: owns the Chromium-backed Xenon model (the
// Space's engine). A private window owns its Xenon chrome too; a Space's
// Browser lives in its Xenon window host, whose one shell draws it
// (xn_window_host.h).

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

namespace xenon {
class XenonFindBar;
}

namespace views {
class View;
}

namespace xenon {

// Routes the application menu’s Import from Another Browser… to Xenon.
// Adds "Chromium Settings…" (no shortcut, opens chrome://settings) after the
// app menu's "Settings…" (Cmd+,, which opens Xenon's native window). Once;
// returns whether the item exists afterwards.
bool InstallChromiumSettingsMenuItem();

class XenonWindow : public views::WidgetObserver {
 public:
  // |browser_view| is the BrowserView (as a views::View) hosted in |window|;
  // it is relaid out whenever the Xenon web contents area moves.
  // |shared_member|: a Space's Browser living in its Xenon window host's
  // |window|.
  XenonWindow(BrowserWindowInterface* browser,
              views::View* browser_view,
              NSWindow* window,
              bool shared_member = false);
  XenonWindow(const XenonWindow&) = delete;
  XenonWindow& operator=(const XenonWindow&) = delete;
  ~XenonWindow() override;

  // The Xenon window of |browser|, or nullptr.
  static XenonWindow* FromBrowser(BrowserWindowInterface* browser);
  // Every live Xenon window (self-test).
  static std::vector<XenonWindow*> All();

  BrowserWindowInterface* browser() const { return browser_; }
  // The views drawing this window: its own (private) or its host's shell,
  // which may be bound to another Space's engine (see ShellShowsThis()).
  XNBrowserWindowController* controller() const;
  XNChromiumBrowserModel* model() const { return model_; }
  // The shell draws this engine's Space now.
  bool ShellShowsThis() const;
  // The shell was just bound to this engine: what this Browser shows over
  // its page comes back (an open find bar).
  void ShellBound();
  void set_find_bar(XenonFindBar* find_bar) { find_bar_ = find_bar; }
  XenonFindBar* find_bar() const { return find_bar_; }
  views::View* browser_view() const { return browser_view_; }
  // Lives in its Xenon window host's window (a Space member).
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

 private:
  void Detach();
  // FullscreenController: page (tab) fullscreen started or ended.
  void OnFullscreenStateChanged();

  raw_ptr<BrowserWindowInterface> browser_;
  raw_ptr<views::View> browser_view_;
  XNChromiumBrowserModel* __strong model_;
  XNBrowserWindowController* __strong controller_;  // Private windows only.
  raw_ptr<XenonFindBar> find_bar_ = nullptr;
  base::ScopedObservation<views::Widget, views::WidgetObserver>
      widget_observation_{this};
  base::CallbackListSubscription fullscreen_subscription_;
  bool fullscreen_observed_ = false;
  bool shared_member_ = false;
};

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_WINDOW_H_
