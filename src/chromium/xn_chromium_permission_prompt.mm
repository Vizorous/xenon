// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import <AppKit/AppKit.h>

#include <algorithm>
#include <variant>

#include "base/memory/raw_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "components/tabs/public/tab_interface.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_permission_hooks.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#include "chrome/grit/generated_resources.h"
#include "components/permissions/features.h"
#include "components/permissions/permission_request.h"
#include "components/permissions/permission_util.h"
#include "components/permissions/permission_uma_constants.h"
#include "components/permissions/request_type.h"
#include "components/strings/grit/components_strings.h"
#include "components/url_formatter/elide_url.h"
#include "content/public/browser/web_contents.h"
#include "ui/base/l10n/l10n_util.h"
#include "ui/gfx/mac/coordinate_conversion.h"

namespace xenon {

namespace {

using permissions::RequestType;

XenonWindow* WindowFor(content::WebContents* web_contents) {
  tabs::TabInterface* tab =
      web_contents ? tabs::TabInterface::MaybeGetFromContents(web_contents)
                   : nullptr;
  BrowserWindowInterface* browser =
      tab ? tab->GetBrowserWindowInterface() : nullptr;
  return browser ? XenonWindow::FromBrowser(browser) : nullptr;
}

NSString* SymbolFor(RequestType type) {
  switch (type) {
    case RequestType::kCameraStream:
    case RequestType::kCameraPanTiltZoom:
      return @"video";
    case RequestType::kMicStream:
      return @"mic";
    case RequestType::kGeolocation:
      return @"location";
    case RequestType::kNotifications:
      return @"bell";
    case RequestType::kClipboard:
      return @"doc.on.clipboard";
    case RequestType::kMidiSysex:
      return @"pianokeys";
    case RequestType::kLocalFonts:
      return @"textformat";
    case RequestType::kIdleDetection:
      return @"clock";
    case RequestType::kMultipleDownloads:
      return @"arrow.down.circle";
    case RequestType::kFileSystemAccess:
    case RequestType::kDiskQuota:
      return @"folder";
    case RequestType::kStorageAccess:
    case RequestType::kTopLevelStorageAccess:
      return @"externaldrive";
    case RequestType::kRegisterProtocolHandler:
      return @"link";
    case RequestType::kSensors:
      return @"gyroscope";
    case RequestType::kWindowManagement:
      return @"rectangle.on.rectangle";
    case RequestType::kWebAppInstallation:
      return @"plus.app";
    case RequestType::kCapturedSurfaceControl:
      return @"rectangle.dashed";
    default:
      return @"hand.raised";
  }
}

NSString* QuietSymbolFor(RequestType type) {
  return type == RequestType::kNotifications ? @"bell.slash"
         : type == RequestType::kGeolocation  ? @"location.slash"
                                              : SymbolFor(type);
}

// Whether the Xenon prompt can express every request ("Allow this time"
// exists only when all requested types support temporary grants, as in
// PermissionPromptBubbleBaseView::IsOneTimePermission()).
bool IsOneTimePermission(permissions::PermissionPrompt::Delegate* delegate) {
  for (const auto& request : delegate->Requests()) {
    auto setting =
        permissions::RequestTypeToContentSettingsType(request->request_type());
    if (!setting.has_value() ||
        !permissions::PermissionUtil::DoesSupportTemporaryGrants(*setting)) {
      return false;
    }
  }
  return !delegate->Requests().empty();
}

class XenonPermissionPrompt : public permissions::PermissionPrompt {
 public:
  XenonPermissionPrompt(content::WebContents* web_contents,
                        permissions::PermissionPrompt::Delegate* delegate)
      : web_contents_(web_contents), delegate_(delegate) {
    Show();
  }
  XenonPermissionPrompt(const XenonPermissionPrompt&) = delete;
  XenonPermissionPrompt& operator=(const XenonPermissionPrompt&) = delete;

  ~XenonPermissionPrompt() override { Hide(); }

  // permissions::PermissionPrompt:
  bool UpdateAnchor() override {
    XenonWindow* window = WindowFor(web_contents_);
    if (window != shown_in_) {
      // The tab moved to another window: show it there.
      Hide();
      Show();
    } else if (window) {
      [window->controller() repositionPermissionPrompt];
    }
    return true;
  }

  TabSwitchingBehavior GetTabSwitchingBehavior() override {
    // As Chromium's desktop prompts: the prompt goes with the tab switch (the
    // request stays pending) and is rebuilt when the tab comes back.
    return kDestroyPromptButKeepRequestPending;
  }

  permissions::PermissionPromptDisposition GetPromptDisposition()
      const override {
    return delegate_->ShouldCurrentRequestUseQuietUI()
               ? permissions::PermissionPromptDisposition::
                     LOCATION_BAR_LEFT_QUIET_CHIP
               : permissions::PermissionPromptDisposition::ANCHORED_BUBBLE;
  }

  bool IsAskPrompt() const override { return true; }

  std::optional<gfx::Rect> GetViewBoundsInScreen() const override {
    XNBrowserWindowController* controller = shown_in_ ? shown_in_->controller() : nil;
    XNPermissionPromptView* view =
        controller.permissionPrompt == prompt_ ? controller.permissionPromptView : nil;
    if (!view || !view.window) {
      return std::nullopt;
    }
    return gfx::ScreenRectFromNSRect([view.window
        convertRectToScreen:[view convertRect:view.bounds toView:nil]]);
  }

  std::vector<permissions::ElementAnchoredBubbleVariant> GetPromptVariants()
      const override {
    return {};
  }

  std::optional<permissions::feature_params::PermissionElementPromptPosition>
  GetPromptPosition() const override {
    return std::nullopt;
  }

 private:
  // In the window's shell, only while it shows this tab's Space (a hidden
  // Space's page gets no prompt: Chromium rebuilds it once the page shows).
  void Show() {
    XenonWindow* window = WindowFor(web_contents_);
    if (!window || !window->ShellShowsThis()) {
      return;
    }
    shown_in_ = window;
    base::WeakPtr<permissions::PermissionPrompt::Delegate> weak =
        delegate_->GetWeakPtr();
    const bool quiet = delegate_->ShouldCurrentRequestUseQuietUI();
    const bool one_time = !quiet && IsOneTimePermission(delegate_);

    XNPermissionPrompt* prompt = [[XNPermissionPrompt alloc] init];
    const std::u16string origin = url_formatter::FormatUrlForSecurityDisplay(
        delegate_->GetRequestingOrigin(),
        url_formatter::SchemeDisplay::OMIT_CRYPTOGRAPHIC);
    prompt.origin = base::SysUTF16ToNSString(origin);
    prompt.title = base::SysUTF16ToNSString(
        l10n_util::GetStringFUTF16(IDS_PERMISSIONS_BUBBLE_PROMPT, origin));
    NSMutableArray<XNPermissionLine*>* lines = [NSMutableArray array];
    std::u16string chip_text;
    NSString* chip_symbol = @"hand.raised";
    for (const auto& request : delegate_->Requests()) {
      [lines addObject:[XNPermissionLine
                           lineWithSymbol:SymbolFor(request->request_type())
                                     text:base::SysUTF16ToNSString(
                                              request->GetMessageTextFragment())]];
      if (chip_text.empty()) {
        chip_symbol = QuietSymbolFor(request->request_type());
        if (auto text = request->GetRequestChipText(
                permissions::PermissionRequest::ChipTextType::QUIET_REQUEST)) {
          chip_text = *text;
        } else if (auto loud = request->GetRequestChipText(
                       permissions::PermissionRequest::ChipTextType::
                           LOUD_REQUEST)) {
          chip_text = *loud;
        } else {
          chip_text = request->GetMessageTextFragment();
        }
      }
    }
    prompt.lines = lines;
    prompt.quiet = quiet;
    prompt.chipText = base::SysUTF16ToNSString(chip_text);
    prompt.chipSymbol = chip_symbol;

    const auto& requests = delegate_->Requests();
    std::u16string allow = l10n_util::GetStringUTF16(IDS_PERMISSION_ALLOW);
    std::u16string block = l10n_util::GetStringUTF16(IDS_PERMISSION_DENY);
    if (one_time) {
      allow = requests.size() == 1 && requests[0]->GetAllowAlwaysText()
                  ? *requests[0]->GetAllowAlwaysText()
                  : l10n_util::GetStringUTF16(
                        IDS_PERMISSION_ALLOW_WHILE_VISITING);
      block = requests.size() == 1 && requests[0]->GetBlockText()
                  ? *requests[0]->GetBlockText()
                  : l10n_util::GetStringUTF16(IDS_PERMISSION_NEVER_ALLOW);
      prompt.allowOnceTitle =
          base::SysUTF16ToNSString(l10n_util::GetStringUTF16(
              IDS_PERMISSION_ALLOW_THIS_TIME));
    }
    prompt.allowTitle = base::SysUTF16ToNSString(allow);
    prompt.blockTitle = base::SysUTF16ToNSString(block);

    prompt.onAllow = ^{
      if (weak) {
        weak->Accept(std::monostate());
      }
    };
    prompt.onAllowOnce = ^{
      if (weak) {
        weak->AcceptThisTime(std::monostate());
      }
    };
    prompt.onBlock = ^{
      if (weak) {
        weak->Deny(std::monostate());
      }
    };
    prompt.onDismiss = ^{
      if (weak) {
        weak->Dismiss(std::monostate());
      }
    };
    prompt_ = prompt;
    [window->controller() showPermissionPrompt:prompt];
  }

  void Hide() {
    XenonWindow* window = shown_in_;
    shown_in_ = nullptr;
    XNBrowserWindowController* controller = window ? window->controller() : nil;
    // Another prompt may have replaced ours (tab switch); leave that one.
    if (controller && controller.permissionPrompt == prompt_) {
      [controller hidePermissionPrompt];
    }
    prompt_ = nil;
  }

  raw_ptr<content::WebContents> web_contents_;
  raw_ptr<permissions::PermissionPrompt::Delegate> delegate_;
  // The window the prompt is shown in (looked up again on every use through
  // the registry: a window going away takes its controller with it).
  raw_ptr<XenonWindow> shown_in_ = nullptr;
  XNPermissionPrompt* __strong prompt_ = nil;
};

}  // namespace

std::unique_ptr<permissions::PermissionPrompt> MaybeCreatePermissionPrompt(
    content::WebContents* web_contents,
    permissions::PermissionPrompt::Delegate* delegate) {
  if (!WindowFor(web_contents) || delegate->Requests().empty()) {
    return nullptr;
  }
  // Left to Chromium's own prompts (anchored at Xenon's lock): pointer /
  // keyboard lock (exclusive access UI), the page embedded permission element
  // and the geolocation accuracy chooser.
  const auto& requests = delegate->Requests();
  const bool all_locks = std::ranges::all_of(requests, [](const auto& r) {
    return r->request_type() == RequestType::kPointerLock ||
           r->request_type() == RequestType::kKeyboardLock;
  });
  if (all_locks ||
      permissions::PermissionUtil::
          ShouldCurrentRequestUsePermissionElementSecondaryUI(
              delegate, web_contents) ||
      delegate->GetGeolocationPromptType().has_value()) {
    return nullptr;
  }
  return std::make_unique<XenonPermissionPrompt>(web_contents, delegate);
}

}  // namespace xenon
