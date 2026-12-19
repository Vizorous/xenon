// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import <AppKit/AppKit.h>

#include <algorithm>
#include <functional>
#include <variant>

#include "base/barrier_callback.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/permissions/system/system_permission_settings.h"
#include "chrome/grit/branded_strings.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "components/permissions/embedded_permission_prompt_flow_model.h"
#include "components/permissions/permission_uma_util.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "ui/display/screen.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "components/tabs/public/tab_interface.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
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
  // Into the Space's store: the window's shell shows it whenever it shows
  // that Space, also when the request came while the shell was bound to
  // another one (xn_space_store.h).
  void Show() {
    XenonWindow* window = WindowFor(web_contents_);
    if (!window || !window->model()) {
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
    [window->model() showPermissionPrompt:prompt];
  }

  // Another prompt may have replaced ours (tab switch); the model keeps that.
  void Hide() {
    if (shown_in_) {
      [shown_in_->model() hidePermissionPrompt:prompt_];
    }
    shown_in_ = nullptr;
    prompt_ = nil;
  }

  raw_ptr<content::WebContents> web_contents_;
  raw_ptr<permissions::PermissionPrompt::Delegate> delegate_;
  // The window whose Space's store holds the prompt.
  raw_ptr<XenonWindow> shown_in_ = nullptr;
  XNPermissionPrompt* __strong prompt_ = nil;
};

// The page embedded permission element's prompt (<usermedia>, <geolocation>):
// Chromium's EmbeddedPermissionPrompt (chrome/browser/ui/views/permissions/
// embedded_permission_prompt*.cc) drawn by Xenon. One prompt per screen of
// the flow (EmbeddedPermissionPromptFlowModel::Variant); the request manager
// recreates it through the factory when the flow advances (e.g. Allow, then
// the macOS prompt). Same delegate calls, metrics and texts as Chromium.
class XenonEmbeddedPermissionPrompt : public permissions::PermissionPrompt {
 public:
  using Variant = permissions::EmbeddedPermissionPromptFlowModel::Variant;

  XenonEmbeddedPermissionPrompt(content::WebContents* web_contents,
                                permissions::PermissionPrompt::Delegate* delegate)
      : web_contents_(web_contents),
        delegate_(delegate),
        model_(delegate->GetEmbeddedPromptFlowModel()) {
    CHECK(model_);
    ComputeElementRect();
    switch (variant()) {
      case Variant::kOsPrompt:
        model_->StartFirstDisplayTime();
        PromptForOsPermission();
        break;
      case Variant::kOsSystemSettings:
        model_->StartFirstDisplayTime();
        break;
      default:
        break;
    }
    model_->RecordElementAnchoredBubbleVariantUMA(variant());
    Show();
  }
  XenonEmbeddedPermissionPrompt(const XenonEmbeddedPermissionPrompt&) = delete;
  XenonEmbeddedPermissionPrompt& operator=(const XenonEmbeddedPermissionPrompt&) =
      delete;

  ~XenonEmbeddedPermissionPrompt() override {
    if (key_observer_) {
      [NSNotificationCenter.defaultCenter removeObserver:key_observer_];
    }
    Hide();
  }

  // permissions::PermissionPrompt:
  bool UpdateAnchor() override {
    XenonWindow* window = WindowFor(web_contents_);
    if (window != shown_in_) {
      Hide();
      Show();
    } else if (window) {
      [window->controller() repositionPermissionPrompt];
    }
    return true;
  }

  TabSwitchingBehavior GetTabSwitchingBehavior() override {
    return TabSwitchingBehavior::kDestroyPromptAndIgnoreRequest;
  }

  permissions::PermissionPromptDisposition GetPromptDisposition()
      const override {
    return permissions::PermissionPromptDisposition::ELEMENT_ANCHORED_BUBBLE;
  }

  bool IsAskPrompt() const override { return variant() == Variant::kAsk; }

  std::optional<gfx::Rect> GetViewBoundsInScreen() const override {
    // Modal over the page, as Chromium's: the whole content area.
    if (!prompt_) {
      return std::nullopt;
    }
    return web_contents_->GetContainerBounds();
  }

  std::vector<permissions::ElementAnchoredBubbleVariant> GetPromptVariants()
      const override {
    return model_->GetPromptVariants();
  }

  std::optional<permissions::feature_params::PermissionElementPromptPosition>
  GetPromptPosition() const override {
    using Position = permissions::feature_params::PermissionElementPromptPosition;
    // Near the element when its rect is known, else under the lock (Chromium's
    // legacy placement at the page info / chip).
    return element_rect_.IsEmpty() ? Position::kLegacyPrompt
                                   : Position::kNearElement;
  }

 private:
  Variant variant() const { return model_->prompt_variant(); }

  // As EmbeddedPermissionPromptBaseView: the element's rect in the root
  // frame, in DIPs, relative to the web contents.
  void ComputeElementRect() {
    const auto& request = delegate_->Requests()[0];
    element_rect_ = request->GetAnchorElementPosition().value_or(gfx::Rect());
    content::RenderFrameHost* rfh =
        content::RenderFrameHost::FromID(request->get_requesting_frame_id());
    if (rfh && rfh->GetView()) {
      element_rect_ = gfx::Rect(
          rfh->GetView()->TransformPointToRootCoordSpace(element_rect_.origin()),
          element_rect_.size());
    }
    const float scale =
        display::Screen::Get()
            ->GetPreferredScaleFactorForWindow(web_contents_->GetTopLevelNativeWindow())
            .value_or(1.0f);
    element_rect_ = gfx::ScaleToEnclosedRect(element_rect_, 1.f / scale);
  }

  std::u16string PermissionName() const {
    const auto& requests = delegate_->Requests();
    return requests.size() == 2
               ? l10n_util::GetStringUTF16(
                     IDS_CAMERA_AND_MICROPHONE_PERMISSION_NAME_FRAGMENT)
               : requests[0]->GetPermissionNameTextFragment();
  }

  // Wraps a handler: runs only while this prompt (and its delegate) live.
  using Handler = void (^)(void);
  Handler Bound(void (XenonEmbeddedPermissionPrompt::*method)()) {
    base::WeakPtr<XenonEmbeddedPermissionPrompt> weak = weak_factory_.GetWeakPtr();
    return ^{
      if (weak) {
        ((*weak).*method)();
      }
    };
  }

  void Show() {
    XenonWindow* window = WindowFor(web_contents_);
    if (!window || !window->model()) {
      return;
    }
    shown_in_ = window;
    const auto& requests = delegate_->Requests();
    const std::u16string origin = url_formatter::FormatUrlForSecurityDisplay(
        delegate_->GetRequestingOrigin(),
        url_formatter::SchemeDisplay::OMIT_CRYPTOGRAPHIC);
    const std::u16string name = PermissionName();
    NSString* symbol = SymbolFor(requests[0]->request_type());

    XNPermissionPrompt* prompt = [[XNPermissionPrompt alloc] init];
    prompt.elementAnchored = YES;
    prompt.origin = base::SysUTF16ToNSString(origin);
    prompt.lines = @[];
    prompt.chipText = @"";
    prompt.chipSymbol = symbol;
    prompt.allowTitle = @"";
    prompt.blockTitle = @"";
    auto choice = [](int message_id, void (^handler)(void)) {
      return [XNPermissionChoice
          choiceWithTitle:base::SysUTF16ToNSString(l10n_util::GetStringUTF16(message_id))
                  handler:handler];
    };
    std::u16string title;
    NSArray<XNPermissionChoice*>* choices = @[];
    switch (variant()) {
      case Variant::kAsk: {
        title = l10n_util::GetStringFUTF16(IDS_PERMISSIONS_BUBBLE_PROMPT, origin);
        NSMutableArray<XNPermissionLine*>* lines = [NSMutableArray array];
        for (const auto& request : requests) {
          [lines addObject:[XNPermissionLine
                               lineWithSymbol:SymbolFor(request->request_type())
                                         text:base::SysUTF16ToNSString(
                                                  request->GetMessageTextFragment())]];
        }
        prompt.lines = lines;
        const std::u16string allow =
            requests.size() == 1 && requests[0]->GetAllowAlwaysText()
                ? *requests[0]->GetAllowAlwaysText()
                : l10n_util::GetStringUTF16(IDS_PERMISSION_ALLOW_WHILE_VISITING);
        choices = @[
          [XNPermissionChoice choiceWithTitle:base::SysUTF16ToNSString(allow)
                                      handler:Bound(&XenonEmbeddedPermissionPrompt::Allow)],
          choice(IDS_PERMISSION_ALLOW_THIS_TIME,
                 Bound(&XenonEmbeddedPermissionPrompt::AllowThisTime)),
        ];
        break;
      }
      case Variant::kPreviouslyGranted:
        title = l10n_util::GetStringFUTF16(IDS_EMBEDDED_PROMPT_PREVIOUSLY_ALLOWED, name);
        choices = @[
          choice(IDS_EMBEDDED_PROMPT_CONTINUE_ALLOWING,
                 Bound(&XenonEmbeddedPermissionPrompt::Acknowledge)),
          choice(IDS_EMBEDDED_PROMPT_STOP_ALLOWING,
                 Bound(&XenonEmbeddedPermissionPrompt::StopAllowing)),
        ];
        break;
      case Variant::kPreviouslyDenied:
        title =
            l10n_util::GetStringFUTF16(IDS_EMBEDDED_PROMPT_PREVIOUSLY_NOT_ALLOWED, name);
        choices = @[
          choice(IDS_EMBEDDED_PROMPT_CONTINUE_NOT_ALLOWING,
                 Bound(&XenonEmbeddedPermissionPrompt::Acknowledge)),
          choice(IDS_PERMISSION_ALLOW_THIS_TIME,
                 Bound(&XenonEmbeddedPermissionPrompt::AllowThisTime)),
        ];
        break;
      case Variant::kOsPrompt:
        // Waiting for the macOS prompt: no buttons, a spinner.
        title = l10n_util::GetStringFUTF16(
            IDS_PERMISSION_CHROME_NEEDS_PERMISSION,
            l10n_util::GetStringUTF16(IDS_SHORT_PRODUCT_NAME), name);
        prompt.showsProgress = YES;
        break;
      case Variant::kOsSystemSettings: {
        title = l10n_util::GetStringFUTF16(
            IDS_PERMISSION_OFF_FOR_CHROME, name,
            l10n_util::GetStringUTF16(IDS_SHORT_PRODUCT_NAME));
        prompt.badgeSymbol = @"gearshape";
        choices = @[ [XNPermissionChoice
            choiceWithTitle:base::SysUTF16ToNSString(l10n_util::GetStringFUTF16(
                                IDS_EMBEDDED_PROMPT_OPEN_SYSTEM_SETTINGS,
                                l10n_util::GetStringUTF16(IDS_MACOS_NAME_FRAGMENT)))
                    handler:Bound(&XenonEmbeddedPermissionPrompt::ShowSystemSettings)] ];
        ObserveWindowActivation(window);
        break;
      }
      case Variant::kAdministratorGranted:
      case Variant::kAdministratorDenied:
        title = l10n_util::GetStringFUTF16(
            variant() == Variant::kAdministratorGranted
                ? IDS_EMBEDDED_PROMPT_ADMIN_ALLOWED
                : IDS_EMBEDDED_PROMPT_ADMIN_BLOCKED,
            name);
        prompt.badgeSymbol = @"building.2";
        choices = @[ choice(IDS_EMBEDDED_PROMPT_OK_LABEL,
                            Bound(&XenonEmbeddedPermissionPrompt::Acknowledge)) ];
        break;
      case Variant::kUninitialized:
        NOTREACHED();
    }
    if (!prompt.badgeSymbol && prompt.lines.count == 0) {
      prompt.badgeSymbol = symbol;
    }
    prompt.title = base::SysUTF16ToNSString(title);
    prompt.choices = choices;
    prompt.onDismiss = Bound(&XenonEmbeddedPermissionPrompt::Dismiss);
    prompt.onScrimClick = Bound(&XenonEmbeddedPermissionPrompt::DismissScrim);
    if (!element_rect_.IsEmpty()) {
      base::WeakPtr<XenonEmbeddedPermissionPrompt> weak = weak_factory_.GetWeakPtr();
      prompt.anchorRectInScreen = ^NSRect {
        if (!weak) {
          return NSZeroRect;
        }
        gfx::Rect r = weak->element_rect_;
        r.Offset(weak->web_contents_->GetContainerBounds().OffsetFromOrigin());
        return gfx::ScreenRectToNSRect(r);
      };
    }
    prompt_ = prompt;
    [window->model() showPermissionPrompt:prompt];
  }

  void Hide() {
    if (shown_in_) {
      [shown_in_->model() hidePermissionPrompt:prompt_];
    }
    shown_in_ = nullptr;
    prompt_ = nil;
  }

  // EmbeddedPermissionPromptViewDelegate, as EmbeddedPermissionPrompt. Each
  // delegate call may delete |this|.
  void Allow() {
    model_->PrecalculateVariantsForMetrics();
    model_->RecordPermissionActionUKM(
        permissions::ElementAnchoredBubbleAction::kGranted);
    delegate_->Accept(std::monostate());
  }

  void AllowThisTime() {
    model_->PrecalculateVariantsForMetrics();
    model_->RecordPermissionActionUKM(
        permissions::ElementAnchoredBubbleAction::kGrantedOnce);
    delegate_->AcceptThisTime(std::monostate());
  }

  // The X, Esc.
  void Dismiss() {
    model_->PrecalculateVariantsForMetrics();
    permissions::PermissionUmaUtil::RecordElementAnchoredBubbleDismiss(
        delegate_->Requests(), permissions::DismissedReason::kDismissedXButton);
    model_->RecordOsMetrics(permissions::OsScreenAction::kDismissedXButton);
    model_->RecordPermissionActionUKM(
        permissions::ElementAnchoredBubbleAction::kDismissedXButton);
    delegate_->Dismiss(std::monostate());
  }

  // A click on the dimmed page.
  void DismissScrim() { model_->DismissScrim(); }

  void Acknowledge() {
    model_->RecordPermissionActionUKM(permissions::ElementAnchoredBubbleAction::kOk);
    delegate_->Dismiss(std::monostate());
  }

  void StopAllowing() {
    model_->PrecalculateVariantsForMetrics();
    model_->RecordPermissionActionUKM(
        permissions::ElementAnchoredBubbleAction::kDenied);
    delegate_->Deny(std::monostate());
  }

  void ShowSystemSettings() {
    model_->RecordOsMetrics(permissions::OsScreenAction::kSystemSettings);
    model_->RecordPermissionActionUKM(
        permissions::ElementAnchoredBubbleAction::kSystemSettings);
    for (const auto& request : delegate_->Requests()) {
      if (system_permission_settings::IsDenied(request->GetContentSettingsType())) {
        system_permission_settings::OpenSystemSettings(
            delegate_->GetAssociatedWebContents(),
            request->GetContentSettingsType());
        return;
      }
    }
    // Not observed: the system permission may have been granted meanwhile.
    SystemPermissionsNoLongerDenied();
  }

  void SystemPermissionsNoLongerDenied() {
    CHECK(variant() == Variant::kOsSystemSettings);
    model_->PrecalculateVariantsForMetrics();
    delegate_->AdvanceOrFinalizeEmbeddedPromptFlow();
  }

  // As EmbeddedPermissionPromptSystemSettingsView::OnWidgetTreeActivated: when
  // the browser window becomes key again (back from System Settings), check
  // afresh and move on once nothing is denied any more.
  void ObserveWindowActivation(XenonWindow* window) {
    if (key_observer_) {
      return;
    }
    NSWindow* ns_window = [window->controller() window];
    base::WeakPtr<XenonEmbeddedPermissionPrompt> weak = weak_factory_.GetWeakPtr();
    key_observer_ = [NSNotificationCenter.defaultCenter
        addObserverForName:NSWindowDidBecomeKeyNotification
                    object:ns_window
                     queue:nil
                usingBlock:^(NSNotification*) {
                  if (weak) {
                    weak->RecheckSystemPermissions();
                  }
                }];
  }

  void RecheckSystemPermissions() {
    if (system_settings_resolved_) {
      return;
    }
    const auto& requests = delegate_->Requests();
    auto barrier = base::BarrierCallback<bool>(
        requests.size(),
        base::BindOnce(&XenonEmbeddedPermissionPrompt::OnPermissionChecksDone,
                       weak_factory_.GetWeakPtr()));
    for (const auto& request : requests) {
      system_permission_settings::IsDeniedFresh(request->GetContentSettingsType(),
                                                barrier);
    }
  }

  void OnPermissionChecksDone(const std::vector<bool>& results) {
    if (system_settings_resolved_ || std::ranges::any_of(results, std::identity())) {
      return;
    }
    system_settings_resolved_ = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&XenonEmbeddedPermissionPrompt::SystemPermissionsNoLongerDenied,
                       weak_factory_.GetWeakPtr()));
  }

  // As EmbeddedPermissionPrompt::PromptForOsPermission (<= 2 grouped).
  void PromptForOsPermission() {
    const auto& requests = delegate_->Requests();
    CHECK_LE(requests.size(), 2U);
    std::vector<ContentSettingsType> types;
    for (const auto& request : requests) {
      types.push_back(request->GetContentSettingsType());
    }
    for (size_t i = 0; i < types.size(); ++i) {
      system_permission_settings::Request(
          types[i],
          base::BindOnce(&XenonEmbeddedPermissionPrompt::OnSystemPermissionResponse,
                         weak_factory_.GetWeakPtr(), types[i],
                         types.size() == 2U ? types[1U - i]
                                            : ContentSettingsType::DEFAULT));
    }
  }

  void OnSystemPermissionResponse(ContentSettingsType type,
                                  ContentSettingsType other_type) {
    if (system_permission_settings::CanPrompt(type)) {
      return;  // Not determined: no action, as Chromium.
    }
    if (other_type != ContentSettingsType::DEFAULT &&
        system_permission_settings::CanPrompt(other_type)) {
      return;  // Wait for the other one.
    }
    delegate_->AdvanceOrFinalizeEmbeddedPromptFlow();
  }

  raw_ptr<content::WebContents> web_contents_;
  raw_ptr<permissions::PermissionPrompt::Delegate> delegate_;
  raw_ptr<permissions::EmbeddedPermissionPromptFlowModel> model_;
  gfx::Rect element_rect_;
  raw_ptr<XenonWindow> shown_in_ = nullptr;
  XNPermissionPrompt* __strong prompt_ = nil;
  id __strong key_observer_ = nil;
  bool system_settings_resolved_ = false;
  base::WeakPtrFactory<XenonEmbeddedPermissionPrompt> weak_factory_{this};
};

}  // namespace

std::unique_ptr<permissions::PermissionPrompt> MaybeCreatePermissionPrompt(
    content::WebContents* web_contents,
    permissions::PermissionPrompt::Delegate* delegate) {
  if (!WindowFor(web_contents) || delegate->Requests().empty()) {
    return nullptr;
  }
  // Left to Chromium's own prompts (anchored at Xenon's lock): pointer /
  // keyboard lock (exclusive access UI) and the geolocation accuracy chooser
  // (also from a <geolocation> element: GEOLOCATION_WITH_OPTIONS).
  const auto& requests = delegate->Requests();
  const bool all_locks = std::ranges::all_of(requests, [](const auto& r) {
    return r->request_type() == RequestType::kPointerLock ||
           r->request_type() == RequestType::kKeyboardLock;
  });
  const bool with_options = std::ranges::any_of(requests, [](const auto& r) {
    return r->GetContentSettingsType() ==
           ContentSettingsType::GEOLOCATION_WITH_OPTIONS;
  });
  if (all_locks || with_options ||
      delegate->GetGeolocationPromptType().has_value()) {
    return nullptr;
  }
  // The page embedded permission element: Xenon's element-anchored prompt.
  if (permissions::PermissionUtil::
          ShouldCurrentRequestUsePermissionElementSecondaryUI(delegate,
                                                              web_contents)) {
    permissions::EmbeddedPermissionPromptFlowModel* model =
        delegate->GetEmbeddedPromptFlowModel();
    if (!model ||
        model->prompt_variant() ==
            permissions::EmbeddedPermissionPromptFlowModel::Variant::
                kUninitialized) {
      return nullptr;
    }
    return std::make_unique<XenonEmbeddedPermissionPrompt>(web_contents,
                                                           delegate);
  }
  return std::make_unique<XenonPermissionPrompt>(web_contents, delegate);
}

}  // namespace xenon
