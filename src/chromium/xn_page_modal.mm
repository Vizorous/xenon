// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_page_modal.h"

#include <utility>

#include "base/functional/bind.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#include "components/tabs/public/tab_interface.h"
#include "components/web_modal/web_contents_modal_dialog_manager.h"
#include "content/public/browser/web_contents.h"
#include "ui/gfx/mac/coordinate_conversion.h"

// What AppKit calls for one prompt: the reposition / occlusion tick and the
// window and app activations that re-arm the input protection.
@interface XNPageModalWatcher : NSObject
@property(nonatomic, copy) void (^onTick)(void);
@property(nonatomic, copy) void (^onActivate)(void);
- (void)startForWindow:(NSWindow*)window;
- (void)startTicking;
- (void)stop;
- (void)invalidate;
@end

@implementation XNPageModalWatcher {
  NSTimer* _timer;
}

- (void)startForWindow:(NSWindow*)window {
  [self stop];
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  for (NSNotificationName name in
       @[ NSWindowDidBecomeKeyNotification, NSWindowDidBecomeMainNotification ]) {
    [center addObserver:self selector:@selector(activated:) name:name object:window];
  }
  [center addObserver:self
             selector:@selector(activated:)
                 name:NSApplicationDidBecomeActiveNotification
               object:nil];
}

- (void)startTicking {
  if (_timer) {
    return;
  }
  __weak XNPageModalWatcher* weakSelf = self;
  _timer = [NSTimer timerWithTimeInterval:0.1
                                  repeats:YES
                                    block:^(NSTimer*) {
                                      XNPageModalWatcher* me = weakSelf;
                                      if (me.onTick) {
                                        me.onTick();
                                      }
                                    }];
  [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)activated:(NSNotification*)note {
  if (_onActivate) {
    _onActivate();
  }
}

- (void)stop {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)invalidate {
  [self stop];
  [_timer invalidate];
  _timer = nil;
}

@end

namespace xenon {

namespace {

BrowserWindowInterface* BrowserOf(content::WebContents* contents) {
  tabs::TabInterface* tab =
      contents ? tabs::TabInterface::MaybeGetFromContents(contents) : nullptr;
  return tab ? tab->GetBrowserWindowInterface() : nullptr;
}

XenonWindow* WindowFor(content::WebContents* contents) {
  BrowserWindowInterface* browser = BrowserOf(contents);
  return browser ? XenonWindow::FromBrowser(browser) : nullptr;
}

// A floating window of ours (Picture-in-Picture, video or document) lies over
// |view|: what PictureInPictureOcclusionObserver reports for a views dialog.
bool IsCovered(NSView* view) {
  NSWindow* window = view.window;
  if (!window) {
    return false;
  }
  const NSRect card =
      [window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
  for (NSWindow* other in NSApp.windows) {
    if (other != window && other.visible && other.level >= NSFloatingWindowLevel &&
        other.alphaValue > 0.01 && !other.ignoresMouseEvents &&
        NSIntersectsRect(other.frame, card)) {
      return true;
    }
  }
  return false;
}

}  // namespace

// static
bool PageModalDialog::CanShow(content::WebContents* web_contents) {
  XenonWindow* window = WindowFor(web_contents);
  if (!window || !window->controller().chromeRootView) {
    return false;
  }
  auto* manager =
      web_modal::WebContentsModalDialogManager::FromWebContents(web_contents);
  return manager && manager->delegate();
}

// static
void PageModalDialog::ShowForTab(std::unique_ptr<PageModalDialog> dialog) {
  auto* manager = web_modal::WebContentsModalDialogManager::FromWebContents(
      dialog->web_contents());
  dialog->delegate_ = manager;
  const gfx::NativeWindow key = dialog->dialog();
  manager->ShowDialogWithManager(key, std::move(dialog));
}

PageModalDialog::PageModalDialog(content::WebContents* web_contents)
    : web_contents_(web_contents->GetWeakPtr()) {
  const NSPoint origin =
      WindowFor(web_contents)->controller().window.frame.origin;
  // The manager tells its dialogs apart by window: an empty one of our own
  // (never ordered in).
  key_window_ = [[NSWindow alloc] initWithContentRect:{origin, NSZeroSize}
                                            styleMask:NSWindowStyleMaskBorderless
                                              backing:NSBackingStoreBuffered
                                                defer:YES];
  key_window_.releasedWhenClosed = NO;
  watcher_ = [[XNPageModalWatcher alloc] init];
  base::WeakPtr<PageModalDialog> weak = weak_factory_.GetWeakPtr();
  watcher_.onTick = ^{
    if (weak) {
      weak->Update();
    }
  };
  watcher_.onActivate = ^{
    if (weak) {
      weak->Arm();
    }
  };
}

PageModalDialog::~PageModalDialog() {
  Detach();
  [watcher_ invalidate];
}

void PageModalDialog::Show() {
  shown_ = true;
  [watcher_ startTicking];
  Update();
}

void PageModalDialog::Hide() {
  shown_ = false;
  [watcher_ invalidate];
  Detach();
}

void PageModalDialog::Close() {
  Cancel();
}

void PageModalDialog::Focus() {
  if (view_) {
    [view_.window makeFirstResponder:view_.blockButton];
  }
}

void PageModalDialog::HostChanged(web_modal::WebContentsModalDialogHost*) {
  Update();
}

gfx::NativeWindow PageModalDialog::dialog() {
  return gfx::NativeWindow(key_window_);
}

bool PageModalDialog::IsActive() const {
  return view_ != nil;
}

void PageModalDialog::SetPrompt(XNPermissionPrompt* prompt) {
  prompt_ = prompt;
  prompt_.pageModal = YES;
  base::WeakPtr<PageModalDialog> weak = weak_factory_.GetWeakPtr();
  prompt_.canAllow = ^BOOL {
    return weak && weak->MayAccept();
  };
  prompt_.onAllow = ^{
    if (weak) {
      weak->Accept();
    }
  };
  void (^cancel)(void) = ^{
    if (weak) {
      weak->Cancel();
    }
  };
  prompt_.onBlock = cancel;
  prompt_.onDismiss = cancel;
  prompt_.anchorRectInScreen = ^NSRect {
    return weak && weak->web_contents_
               ? gfx::ScreenRectToNSRect(weak->web_contents_->GetContainerBounds())
               : NSZeroRect;
  };
}

// Puts the card over the page, keeps it there, takes it away: whatever the
// shell shows now.
void PageModalDialog::Update() {
  if (!shown_ || !web_contents_) {
    return;
  }
  XenonWindow* window = WindowFor(web_contents_.get());
  if (!window && BrowserOf(web_contents_.get())) {
    // The tab moved to a window Xenon cannot draw in: a Cancel (deferred:
    // the manager may be calling).
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&PageModalDialog::Cancel,
                                  weak_factory_.GetWeakPtr()));
    Detach();
    return;
  }
  XNBrowserWindowController* controller =
      window && window->ShellShowsThis() ? window->controller() : nil;
  if (view_ && controller != controller_) {
    Detach();
  }
  if (!controller) {
    return;
  }
  if (!view_) {
    tabs::TabInterface* tab =
        tabs::TabInterface::MaybeGetFromContents(web_contents_.get());
    view_ = [controller showPageModal:prompt_ focus:tab && tab->IsActivated()];
    if (!view_) {
      return;
    }
    controller_ = controller;
    [watcher_ startForWindow:view_.window];
    // A tab shown again, too.
    Arm();
    return;
  }
  [controller repositionPageModals];
  const bool covered = IsCovered(view_);
  if (covered_ && !covered) {
    Arm();
  }
  covered_ = covered;
}

void PageModalDialog::Detach() {
  if (!view_) {
    return;
  }
  [watcher_ stop];
  [controller_ hidePageModal:view_];
  view_ = nil;
  controller_ = nil;
}

void PageModalDialog::Arm() { armed_at_ = NSProcessInfo.processInfo.systemUptime; }

// The input protection, as views::InputEventActivationProtector: nothing
// within a double click interval of the card appearing, and no rapid
// repeats (each attempt counts). Nothing while covered, or from a held key.
bool PageModalDialog::MayAccept() {
  const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
  const NSTimeInterval interval = NSEvent.doubleClickInterval;
  const bool early = now < armed_at_ + interval;
  const bool repeated = now < last_attempt_ + interval;
  last_attempt_ = now;
  if (!view_ || IsCovered(view_)) {
    covered_ = true;
    return false;
  }
  if (covered_) {
    covered_ = false;
    Arm();
    return false;
  }
  NSEvent* event = NSApp.currentEvent;
  if (event.type == NSEventTypeKeyDown && event.ARepeat) {
    return false;
  }
  return !early && !repeated;
}

void PageModalDialog::Accept() {
  if (!resolved_) {
    CloseAndRun(TakeAccept());
  }
}

void PageModalDialog::Cancel() {
  if (!resolved_) {
    CloseAndRun(TakeCancel());
  }
}

void PageModalDialog::CloseAndRun(base::OnceClosure result) {
  resolved_ = true;
  Hide();
  delegate_->WillClose(dialog());
  std::move(result).Run();
}

}  // namespace xenon
