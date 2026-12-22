// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon's "Open <App>?" prompt: ExternalProtocolDialog
// (chrome/browser/ui/views/external_protocol_dialog.cc) drawn by Xenon. It is
// a security boundary, so it keeps that dialog's behaviour: Cancel is the
// default, Open is input protected, every dismissal is a Cancel, and each
// request resolves exactly once. Tab modality (show / hide with the tab,
// close with it and on cross-site navigation, one dialog at a time, the page
// takes no input) is Chromium's own WebContentsModalDialogManager: this is one
// of its SingleWebContentsDialogManagers.

#import <AppKit/AppKit.h>

#include <memory>
#include <utility>

#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/types/optional_util.h"
#include "chrome/browser/external_protocol/external_protocol_handler.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xenon_external_protocol_hooks.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#include "chrome/common/pref_names.h"
#include "chrome/grit/generated_resources.h"
#include "components/prefs/pref_service.h"
#include "components/tabs/public/tab_interface.h"
#include "components/url_formatter/elide_url.h"
#include "components/web_modal/single_web_contents_dialog_manager.h"
#include "components/web_modal/web_contents_modal_dialog_manager.h"
#include "content/public/browser/web_contents.h"
#include "net/base/apple/url_conversions.h"
#include "ui/base/l10n/l10n_util.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/gfx/text_elider.h"

// What AppKit calls for one prompt: the reposition / occlusion tick and the
// window and app activations that re-arm the input protection.
@interface XNExternalProtocolWatcher : NSObject
@property(nonatomic, copy) void (^onTick)(void);
@property(nonatomic, copy) void (^onActivate)(void);
- (void)startForWindow:(NSWindow*)window;
- (void)startTicking;
- (void)stop;
- (void)invalidate;
@end

@implementation XNExternalProtocolWatcher {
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
  __weak XNExternalProtocolWatcher* weakSelf = self;
  _timer = [NSTimer timerWithTimeInterval:0.1
                                  repeats:YES
                                    block:^(NSTimer*) {
                                      XNExternalProtocolWatcher* me = weakSelf;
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

// As ExternalProtocolDialog::GetWindowTitle().
constexpr int kMaxCommandCharsToDisplay = 32;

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

class ExternalProtocolPrompt final
    : public web_modal::SingleWebContentsDialogManager {
 public:
  ExternalProtocolPrompt(content::WebContents* web_contents,
                         const GURL& url,
                         const std::u16string& program_name,
                         const std::optional<url::Origin>& initiating_origin,
                         content::WeakDocumentPtr initiator_document,
                         NSPoint window_origin)
      : web_contents_(web_contents->GetWeakPtr()),
        url_(url),
        initiating_origin_(initiating_origin),
        initiator_document_(std::move(initiator_document)) {
    // The manager tells its dialogs apart by window: an empty one of our own
    // (never ordered in).
    key_window_ = [[NSWindow alloc] initWithContentRect:{window_origin, NSZeroSize}
                                              styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered
                                                  defer:YES];
    key_window_.releasedWhenClosed = NO;
    BuildPrompt(program_name);
    watcher_ = [[XNExternalProtocolWatcher alloc] init];
    base::WeakPtr<ExternalProtocolPrompt> weak = weak_factory_.GetWeakPtr();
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

  ExternalProtocolPrompt(const ExternalProtocolPrompt&) = delete;
  ExternalProtocolPrompt& operator=(const ExternalProtocolPrompt&) = delete;

  ~ExternalProtocolPrompt() override {
    Detach();
    [watcher_ invalidate];
  }

  void set_delegate(web_modal::SingleWebContentsDialogManagerDelegate* delegate) {
    delegate_ = delegate;
  }

  // web_modal::SingleWebContentsDialogManager:
  void Show() override {
    shown_ = true;
    [watcher_ startTicking];
    Update();
  }

  void Hide() override {
    shown_ = false;
    [watcher_ invalidate];
    Detach();
  }

  // Cross-site navigation, the tab closing.
  void Close() override { Cancel(); }

  void Focus() override {
    if (view_) {
      [view_.window makeFirstResponder:view_.blockButton];
    }
  }

  void Pulse() override {}
  void HostChanged(web_modal::WebContentsModalDialogHost*) override {
    Update();
  }
  gfx::NativeWindow dialog() override { return gfx::NativeWindow(key_window_); }
  bool IsActive() const override { return view_ != nil; }

 private:
  void BuildPrompt(const std::u16string& program_name) {
    prompt_ = [[XNPermissionPrompt alloc] init];
    prompt_.pageModal = YES;
    std::u16string elided;
    gfx::ElideString(program_name, kMaxCommandCharsToDisplay, &elided);
    prompt_.title = base::SysUTF16ToNSString(
        l10n_util::GetStringFUTF16(IDS_EXTERNAL_PROTOCOL_TITLE, elided));
    const std::u16string message =
        !initiating_origin_ || initiating_origin_->opaque()
            ? l10n_util::GetStringUTF16(IDS_EXTERNAL_PROTOCOL_MESSAGE)
            : l10n_util::GetStringFUTF16(
                  IDS_EXTERNAL_PROTOCOL_MESSAGE_WITH_INITIATING_ORIGIN,
                  url_formatter::FormatOriginForSecurityDisplay(
                      *initiating_origin_));
    prompt_.lines = @[ [XNPermissionLine
        lineWithSymbol:@"arrow.up.forward.app"
                  text:base::SysUTF16ToNSString(message)] ];
    prompt_.allowTitle = base::SysUTF16ToNSString(l10n_util::GetStringFUTF16(
        IDS_EXTERNAL_PROTOCOL_OK_BUTTON_TEXT, program_name));
    prompt_.blockTitle = base::SysUTF16ToNSString(l10n_util::GetStringUTF16(
        IDS_EXTERNAL_PROTOCOL_CANCEL_BUTTON_TEXT));
    NSURL* ns_url = net::NSURLWithGURL(url_);
    NSURL* app = ns_url ? [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:ns_url]
                        : nil;
    if (app.path) {
      prompt_.badgeImage = [NSWorkspace.sharedWorkspace iconForFile:app.path];
    }

    Profile* profile =
        Profile::FromBrowserContext(web_contents_->GetBrowserContext());
    if (profile->GetPrefs()->GetBoolean(
            prefs::kExternalProtocolDialogShowAlwaysOpenCheckbox) &&
        ExternalProtocolHandler::MayRememberAllowDecisionsForThisOrigin(
            base::OptionalToPtr(initiating_origin_))) {
      prompt_.checkboxTitle = base::SysUTF16ToNSString(l10n_util::GetStringFUTF16(
          IDS_EXTERNAL_PROTOCOL_CHECKBOX_PER_ORIGIN_TEXT,
          url_formatter::FormatOriginForSecurityDisplay(
              initiating_origin_.value(),
              url_formatter::SchemeDisplay::OMIT_CRYPTOGRAPHIC)));
    }

    base::WeakPtr<ExternalProtocolPrompt> weak = weak_factory_.GetWeakPtr();
    prompt_.canAllow = ^BOOL {
      return weak && weak->MayOpen();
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
  void Update() {
    if (!shown_ || !web_contents_) {
      return;
    }
    XenonWindow* window = WindowFor(web_contents_.get());
    if (!window && BrowserOf(web_contents_.get())) {
      // The tab moved to a window Xenon cannot draw in: a Cancel (deferred:
      // the manager may be calling).
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&ExternalProtocolPrompt::Cancel,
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

  void Detach() {
    if (!view_) {
      return;
    }
    [watcher_ stop];
    [controller_ hidePageModal:view_];
    view_ = nil;
    controller_ = nil;
  }

  void Arm() { armed_at_ = NSProcessInfo.processInfo.systemUptime; }

  // The input protection, as views::InputEventActivationProtector: nothing
  // within a double click interval of the card appearing, and no rapid
  // repeats (each attempt counts). Nothing while covered, or from a held key.
  bool MayOpen() {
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

  void Accept() {
    const bool remember = prompt_.checkboxTitle && prompt_.checkboxChecked;
    // Closing deletes |this|.
    const base::WeakPtr<content::WebContents> web_contents = web_contents_;
    const GURL url = url_;
    const std::optional<url::Origin> origin = initiating_origin_;
    content::WeakDocumentPtr document = initiator_document_;
    if (!CloseOnce()) {
      return;
    }
    ExternalProtocolHandler::RecordHandleStateMetrics(
        remember, ExternalProtocolHandler::DONT_BLOCK);
    if (!web_contents) {
      return;
    }
    if (remember) {
      CHECK(origin);
      ExternalProtocolHandler::SetBlockState(
          url.GetScheme(), *origin, ExternalProtocolHandler::DONT_BLOCK,
          Profile::FromBrowserContext(web_contents->GetBrowserContext()));
    }
    ExternalProtocolHandler::LaunchUrlWithoutSecurityCheck(
        url, web_contents.get(), std::move(document));
  }

  void Cancel() {
    if (CloseOnce()) {
      ExternalProtocolHandler::RecordHandleStateMetrics(
          false, ExternalProtocolHandler::BLOCK);
    }
  }

  // Resolves the request: true once. Deletes |this|.
  bool CloseOnce() {
    if (resolved_) {
      return false;
    }
    resolved_ = true;
    Hide();
    delegate_->WillClose(dialog());
    return true;
  }

  const base::WeakPtr<content::WebContents> web_contents_;
  const GURL url_;
  const std::optional<url::Origin> initiating_origin_;
  const content::WeakDocumentPtr initiator_document_;

  raw_ptr<web_modal::SingleWebContentsDialogManagerDelegate> delegate_ = nullptr;
  NSWindow* __strong key_window_ = nil;
  XNPermissionPrompt* __strong prompt_ = nil;
  XNExternalProtocolWatcher* __strong watcher_ = nil;
  XNPermissionPromptView* __strong view_ = nil;
  XNBrowserWindowController* __weak controller_ = nil;
  bool shown_ = false;
  bool resolved_ = false;
  bool covered_ = false;
  NSTimeInterval armed_at_ = 0;
  NSTimeInterval last_attempt_ = 0;
  base::WeakPtrFactory<ExternalProtocolPrompt> weak_factory_{this};
};

}  // namespace

bool MaybeRunExternalProtocolDialog(
    const GURL& url,
    content::WebContents* web_contents,
    const std::optional<url::Origin>& initiating_origin,
    const content::WeakDocumentPtr& initiator_document,
    const std::u16string& program_name) {
  XenonWindow* window = WindowFor(web_contents);
  if (!window || !window->controller().chromeRootView) {
    return false;
  }
  auto* manager =
      web_modal::WebContentsModalDialogManager::FromWebContents(web_contents);
  if (!manager || !manager->delegate()) {
    return false;
  }
  auto prompt = std::make_unique<ExternalProtocolPrompt>(
      web_contents, url, program_name, initiating_origin, initiator_document,
      window->controller().window.frame.origin);
  prompt->set_delegate(manager);
  const gfx::NativeWindow key = prompt->dialog();
  manager->ShowDialogWithManager(key, std::move(prompt));
  return true;
}

}  // namespace xenon
