// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest.h"

#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import "chrome/browser/ui/cocoa/xenon/testdata/xn_test_capture.h"
#include <functional>
#include <set>
#include <objc/runtime.h>
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <signal.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <initializer_list>
#include <vector>

#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/strings/stringprintf.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/current_thread.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/app/chrome_command_ids.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "chrome/browser/profiles/profile_window.h"
#include "chrome/browser/ui/browser_window/public/global_browser_collection.h"
#include "base/files/file_path.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/bookmarks/bookmark_model_factory.h"
#include "components/bookmarks/browser/bookmark_model.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/keep_alive/profile_keep_alive_types.h"
#include "chrome/browser/profiles/keep_alive/scoped_profile_keep_alive.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/navigator/browser_navigator.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "base/threading/thread_restrictions.h"
#include "chrome/browser/themes/theme_service.h"
#include "chrome/browser/themes/theme_service_factory.h"
#include "chrome/browser/ui/browser_commands.h"
#include "chrome/browser/ui/profiles/profile_picker.h"
#include "chrome/browser/ui/startup/startup_browser_creator.h"
#include "components/find_in_page/find_types.h"
#include "base/functional/callback_helpers.h"
#include "chrome/browser/ui/page_info/page_info_dialog.h"
#include "chrome/browser/ui/views/bookmarks/bookmark_bubble_view.h"
#include "chrome/browser/ui/views/bubble_anchor_util_views.h"
#include "chrome/browser/ui/views/download/bubble/download_toolbar_ui_controller.h"
#include "chrome/browser/ui/views/frame/browser_view.h"
#include "components/web_modal/web_contents_modal_dialog_host.h"
#include "chrome/browser/ui/views/location_bar/zoom_bubble_coordinator.h"
#include "chrome/browser/ui/views/location_bar/zoom_bubble_view.h"
#include "chrome/browser/extensions/extension_install_prompt.h"
#include "ui/views/controls/button/md_text_button.h"
#include "chrome/browser/ui/extensions/extension_install_ui.h"
#include "extensions/browser/crx_file_info.h"
#include "extensions/browser/crx_installer.h"
#include "extensions/browser/extension_creator.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/webstore_data_fetcher.h"
#include "extensions/browser/load_error_reporter.h"
#include "extensions/browser/unpacked_installer.h"
#include "chrome/browser/ui/views/extensions/extension_popup.h"
#include "chrome/browser/ui/views/extensions/extension_popup.h"
#include "chrome/browser/ui/views/page_info/page_info_bubble_view_base.h"
#include "chrome/common/pref_names.h"
#include "base/metrics/histogram_base.h"
#include "base/metrics/histogram_samples.h"
#include "base/metrics/statistics_recorder.h"
#include "chrome/browser/external_protocol/external_protocol_handler.h"
#include "chrome/browser/shell_integration.h"
#include "chrome/browser/ui/tabs/split_tab_metrics.h"
#include "components/split_tabs/split_tab_visual_data.h"
#include "content/public/browser/weak_document_ptr.h"
#include "components/prefs/pref_service.h"
#include "components/helium_services/pref_names.h"
#include "components/helium_services/schema.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_services.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/permissions/system/platform_handle.h"
#include "chrome/browser/permissions/system/system_permission_settings.h"
#include "chrome/browser/ui/find_bar/find_bar.h"
#include "chrome/browser/infobars/confirm_infobar_creation_allowlist.h"
#include "chrome/browser/infobars/simple_alert_infobar_creator.h"
#include "components/infobars/content/content_infobar_manager.h"
#include "components/javascript_dialogs/tab_modal_dialog_manager.h"
#include "components/web_modal/web_contents_modal_dialog_manager.h"
#include "content/public/browser/host_zoom_map.h"
#include "chrome/browser/ui/views/infobars/infobar_container_view.h"
#include "chrome/browser/ui/find_bar/find_bar_controller.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "components/content_settings/core/common/pref_names.h"
#include "components/find_in_page/find_tab_helper.h"
#include "chrome/browser/ui/cocoa/xenon/xn_find_bar_view.h"
#include "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_link_peek_view.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_link_peek.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_welcome_favicons.h"  // Xenon welcome
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_welcome_install.h"  // Xenon welcome
#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"  // Xenon welcome
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_search_menu.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_pathfinder.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_helium_settings.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"
#include "ui/compositor/compositor.h"
#include "ui/compositor/layer.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/render_process_host.h"
#include "chrome/browser/lifetime/application_lifetime.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "content/public/browser/visibility.h"
#import "xn_import.h"
#import "xn_import_reader.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#include "base/files/file_util.h"
#include "base/files/scoped_temp_dir.h"
#include "components/crx_file/crx_verifier.h"
#include "chrome/browser/profiles/nuke_profile_directory_utils.h"
#include "content/public/browser/storage_partition.h"
#include "net/cookies/canonical_cookie.h"
#include "services/network/public/mojom/cookie_manager.mojom.h"
#include "chrome/browser/prefs/session_startup_pref.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/views/bookmarks/bookmark_bar_view.h"
#include "chrome/browser/ui/views/frame/multi_contents_view.h"
#include "chrome/browser/ui/views/frame/top_container_view.h"
#include "chrome/browser/ui/views/toolbar/toolbar_view.h"
#include "ui/gfx/geometry/rounded_corners_f.h"
#include "ui/views/view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_shortcuts.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tab_switcher.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"
#include "content/public/browser/media_session.h"
#include "services/media_session/public/mojom/media_session.mojom.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/common/page_type.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/common/isolated_world_ids.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface_iterator.h"
#include "ui/base/base_window.h"
#include "base/files/file_util.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/views/bubble/bubble_dialog_delegate_view.h"
#include "ui/views/widget/widget.h"
#include "url/gurl.h"
#include "ui/base/page_transition_types.h"
#include "chrome/browser/ui/tabs/tab_strip_model_delegate.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_day.h"  // Xenon phase T
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/history/history_service_factory.h"
#include "components/history/core/browser/history_service.h"
#include "base/task/cancelable_task_tracker.h"
#include "chrome/browser/favicon/favicon_service_factory.h"  // Xenon welcome
#include "components/favicon/core/favicon_service.h"  // Xenon welcome
#include "components/favicon_base/favicon_types.h"  // Xenon welcome
#include "components/keyed_service/core/service_access_type.h"  // Xenon welcome
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_test_hooks.h"  // Xenon phase T

// Private routing of the attached controller (its local event monitor);
// [NSWindow sendEvent:] bypasses monitors, so the test offers events itself.
@interface XNProfileState (XNSelfTest)
- (instancetype)initPersistent:(BOOL)persistent;
@end

@interface XNWindowHost (XNSelfTest)
- (void)coverPageUntilReady:(NSInteger)sid force:(BOOL)force;
+ (void)applyWelcomeChoices:(XNWelcomeChoices*)choices
                      hosts:(NSArray<XNWindowHost*>*)hosts
                  triesLeft:(int)tries;
@end

@interface XNBrowserWindowController (XNSelfTest)
- (BOOL)interceptEvent:(NSEvent*)event;
@end

#pragma mark - Switch frame capture (global scope: Objective-C)

enum class PageHue { kBlank, kRed, kBlue, kOther };

struct CapturedFrame {
  int phase;
  double time;
  PageHue hue;
  int r, g, b;
  CGImageRef image;  // Owned.
  // The sidebar's empty area (the Space's tint) and the three traffic lights'
  // contrast against the sidebar next to them.
  int side[3] = {0, 0, 0};
  int lights[3] = {0, 0, 0};
  // The window's top-left corner (inside the sidebar's rounded corner, left of
  // the traffic lights): the largest
  // deviation of any pixel in the region from the region's mean (a flat glass
  // area is nearly uniform; a stray glyph is not).
  int corner = 0;
  // Luma of the sidebar's tab area and of the omnibox text strip (zero-mean
  // compared across frames: a doubled or blended sidebar / URL matches neither
  // the outgoing nor the incoming Space's).
  std::vector<float> sideLuma, omniLuma;
  // A row across the page area at the page's centre: how many samples are
  // the red / the blue page, and their mean x (0 to 1 across the page), so
  // the live slide's two pages and their split are measurable.
  int rowRed = 0, rowBlue = 0, rowSamples = 0;
  // The row's colour range (sum over R, G, B of max - min): a page blend in
  // place is uniform across the row; pages side by side or moved are not.
  int rowSpread = 0;
  float rowRedX = 0, rowBlueX = 0;
};

PageHue HueOf(int r, int g, int b) {
  if (r > 150 && b < 110 && g < 110) {
    return PageHue::kRed;
  }
  if (b > 150 && r < 110 && g < 140) {
    return PageHue::kBlue;
  }
  if (r > 225 && g > 225 && b > 225) {
    return PageHue::kBlank;
  }
  return PageHue::kOther;
}

const char* HueName(PageHue h) {
  switch (h) {
    case PageHue::kRed: return "R";
    case PageHue::kBlue: return "B";
    case PageHue::kBlank: return "W";
    default: return "?";
  }
}

API_AVAILABLE(macos(13.0))
@interface XNFrameSink : NSObject <SCStreamOutput, SCStreamDelegate>
@property(atomic) int phase;
// Page centre in window points, top-left origin; the window's size in points.
@property(nonatomic) NSPoint samplePoint;
@property(nonatomic) NSSize windowSize;
// Sidebar tint sample and the three traffic light centres (window points,
// top-left origin).
@property(nonatomic) NSPoint sidePoint;
@property(nonatomic) NSPoint lightPoints0;
@property(nonatomic) NSPoint lightPoints1;
@property(nonatomic) NSPoint lightPoints2;
// The page area's left and right edges (window points).
@property(nonatomic) CGFloat pageMinX;
@property(nonatomic) CGFloat pageMaxX;
@property(atomic) int total;
@property(atomic) NSString* failure;
- (std::vector<CapturedFrame>)takeFrames;
@end

@implementation XNFrameSink {
  NSLock* _lock;
  std::vector<CapturedFrame> _frames;
}

- (instancetype)init {
  if ((self = [super init])) {
    _lock = [[NSLock alloc] init];
  }
  return self;
}

- (std::vector<CapturedFrame>)takeFrames {
  [_lock lock];
  std::vector<CapturedFrame> out = std::move(_frames);
  _frames.clear();
  [_lock unlock];
  return out;
}

- (void)stream:(SCStream*)stream didStopWithError:(NSError*)error {
  self.failure = error.localizedDescription;
}

- (void)stream:(SCStream*)stream
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
                   ofType:(SCStreamOutputType)type {
  if (type != SCStreamOutputTypeScreen) {
    return;
  }
  CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
  if (!attachments || CFArrayGetCount(attachments) == 0) {
    return;
  }
  NSDictionary* info = (__bridge NSDictionary*)CFArrayGetValueAtIndex(attachments, 0);
  if ([info[SCStreamFrameInfoStatus] integerValue] != SCFrameStatusComplete) {
    return;
  }
  CVImageBufferRef buffer = CMSampleBufferGetImageBuffer(sampleBuffer);
  if (!buffer) {
    return;
  }
  self.total = self.total + 1;
  const int phase = self.phase;
  if (!phase) {
    return;
  }
  CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
  const size_t w = CVPixelBufferGetWidth(buffer);
  const size_t h = CVPixelBufferGetHeight(buffer);
  const size_t stride = CVPixelBufferGetBytesPerRow(buffer);
  auto* base = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddress(buffer));
  CapturedFrame frame = {phase, CACurrentMediaTime(), PageHue::kOther, 0, 0, 0,
                                nullptr};
  if (base && w && h) {
    // Mean colour of a 5x5 block around window point |p|.
    auto mean = [&](NSPoint p, int out[3]) {
      const long px0 = std::lround(p.x / _windowSize.width * w);
      const long py0 = std::lround(p.y / _windowSize.height * h);
      long acc[3] = {0, 0, 0};
      int count = 0;
      for (long y = std::max(0L, py0 - 2); y <= std::min<long>(h - 1, py0 + 2); ++y) {
        for (long x = std::max(0L, px0 - 2); x <= std::min<long>(w - 1, px0 + 2); ++x) {
          const uint8_t* q = base + y * stride + x * 4;  // BGRA
          acc[0] += q[2];
          acc[1] += q[1];
          acc[2] += q[0];
          ++count;
        }
      }
      for (int i = 0; i < 3; ++i) {
        out[i] = count ? (int)(acc[i] / count) : 0;
      }
    };
    mean(_sidePoint, frame.side);
    const NSPoint lightCentres[3] = {_lightPoints0, _lightPoints1, _lightPoints2};
    for (int i = 0; i < 3; ++i) {
      int on[3], off[3];
      mean(lightCentres[i], on);
      mean(NSMakePoint(lightCentres[i].x, lightCentres[i].y + 17), off);
      frame.lights[i] = abs(on[0] - off[0]) + abs(on[1] - off[1]) + abs(on[2] - off[2]);
    }
    {
      const long x0 = std::lround(12 / _windowSize.width * w);
      const long x1 = std::lround(21 / _windowSize.width * w);
      const long y0 = std::lround(12 / _windowSize.height * h);
      const long y1 = std::lround(22 / _windowSize.height * h);
      long acc[3] = {0, 0, 0};
      long count = 0;
      for (long y = y0; y <= y1 && y < (long)h; ++y) {
        for (long x = x0; x <= x1 && x < (long)w; ++x) {
          const uint8_t* q = base + y * stride + x * 4;
          acc[0] += q[2];
          acc[1] += q[1];
          acc[2] += q[0];
          ++count;
        }
      }
      int worst = 0;
      if (count) {
        for (long y = y0; y <= y1 && y < (long)h; ++y) {
          for (long x = x0; x <= x1 && x < (long)w; ++x) {
            const uint8_t* q = base + y * stride + x * 4;
            worst = std::max(worst, (int)(std::labs(q[2] - acc[0] / count) +
                                          std::labs(q[1] - acc[1] / count) +
                                          std::labs(q[0] - acc[2] / count)));
          }
        }
      }
      frame.corner = worst;
    }
    // |perRow|: each row's own mean is taken off, not the region's. The
    // toolbar is glass over the page: for the one frame between the chrome's
    // swap and the page's first crossfade step the compositor still blurs the
    // old page behind the new chrome, a vertical gradient (worst 1.9 against
    // the text gap of 5.3) that is not text. A real text blend stays visible
    // in the rows' horizontal structure.
    auto lumaOf = [&](NSRect r, std::vector<float>* out, bool perRow) {
      const long x0 = std::lround(NSMinX(r) / _windowSize.width * w);
      const long x1 = std::lround(NSMaxX(r) / _windowSize.width * w);
      const long y0 = std::lround(NSMinY(r) / _windowSize.height * h);
      const long y1 = std::lround(NSMaxY(r) / _windowSize.height * h);
      double acc = 0;
      for (long y = y0; y < y1 && y < (long)h; ++y) {
        const size_t rowStart = out->size();
        double rowAcc = 0;
        for (long x = x0; x < x1 && x < (long)w; ++x) {
          const uint8_t* q = base + y * stride + x * 4;
          out->push_back((q[0] + q[1] + q[2]) / 3.0f);
          acc += out->back();
          rowAcc += out->back();
        }
        if (perRow && out->size() > rowStart) {
          // High-pass along the row (each sample minus its +-8 px
          // neighbourhood): the glass's refraction of the page under it
          // changes slowly across the strip (a sliding page's edge is a
          // gradient there); text strokes do not.
          std::vector<float> row(out->begin() + rowStart, out->end());
          const long m = (long)row.size();
          for (long k = 0; k < m; ++k) {
            double local = 0;
            int cnt = 0;
            for (long j = std::max(0L, k - 8); j <= std::min(m - 1, k + 8); ++j) {
              local += row[j];
              ++cnt;
            }
            (*out)[rowStart + k] = row[k] - (float)(local / cnt);
          }
          (void)rowAcc;
        }
      }
      if (!perRow) {
        const float mean = out->empty() ? 0 : (float)(acc / out->size());
        for (float& v : *out) {
          v -= mean;
        }
      }
    };
    lumaOf(NSMakeRect(24, 100, 224, 160), &frame.sideLuma, false);
    lumaOf(NSMakeRect(370, 16, 190, 20), &frame.omniLuma, true);
    const long cx = std::lround(_samplePoint.x / _windowSize.width * w);
    const long cy = std::lround(_samplePoint.y / _windowSize.height * h);
    long sum[3] = {0, 0, 0};
    int n = 0;
    for (long y = std::max(0L, cy - 2); y <= std::min<long>(h - 1, cy + 2); ++y) {
      for (long x = std::max(0L, cx - 2); x <= std::min<long>(w - 1, cx + 2); ++x) {
        const uint8_t* px = base + y * stride + x * 4;  // BGRA
        sum[0] += px[2];
        sum[1] += px[1];
        sum[2] += px[0];
        ++n;
      }
    }
    if (_pageMaxX > _pageMinX + 40) {
      constexpr int kRow = 48;
      int rowLo[3] = {255, 255, 255}, rowHi[3] = {0, 0, 0};
      for (int k = 0; k < kRow; ++k) {
        const CGFloat fx = (k + 0.5) / kRow;
        const CGFloat x = _pageMinX + 8 + fx * (_pageMaxX - _pageMinX - 16);
        const long px = std::lround(x / _windowSize.width * w);
        if (px < 0 || px >= (long)w) {
          continue;
        }
        const uint8_t* q = base + cy * stride + px * 4;  // BGRA
        const PageHue hue = HueOf(q[2], q[1], q[0]);
        for (int c = 0; c < 3; ++c) {
          rowLo[c] = std::min(rowLo[c], (int)q[2 - c]);
          rowHi[c] = std::max(rowHi[c], (int)q[2 - c]);
        }
        ++frame.rowSamples;
        if (hue == PageHue::kRed) {
          ++frame.rowRed;
          frame.rowRedX += fx;
        } else if (hue == PageHue::kBlue) {
          ++frame.rowBlue;
          frame.rowBlueX += fx;
        }
      }
      if (frame.rowRed) {
        frame.rowRedX /= frame.rowRed;
      }
      if (frame.rowBlue) {
        frame.rowBlueX /= frame.rowBlue;
      }
      if (frame.rowSamples) {
        frame.rowSpread = (rowHi[0] - rowLo[0]) + (rowHi[1] - rowLo[1]) + (rowHi[2] - rowLo[2]);
      }
    }
    if (n) {
      frame.r = (int)(sum[0] / n);
      frame.g = (int)(sum[1] / n);
      frame.b = (int)(sum[2] / n);
      frame.hue = HueOf(frame.r, frame.g, frame.b);
    }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(const_cast<uint8_t*>(base), w, h, 8, stride, space,
                                             kCGImageAlphaPremultipliedFirst |
                                                 kCGBitmapByteOrder32Little);
    if (ctx) {
      frame.image = CGBitmapContextCreateImage(ctx);  // Copies the pixels.
      CGContextRelease(ctx);
    }
    CGColorSpaceRelease(space);
  }
  CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
  [_lock lock];
  _frames.push_back(frame);
  [_lock unlock];
}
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
// Base URL (http://host:port/) serving xn-popup.html (any page with a
// <title>XNPopup</title>) for the windows / app scenarios. Optional: without
// it the popup is about:blank filled in by script.
constexpr char kPageBaseSwitch[] = "xenon-selftest-page-base";
// The `windows` phase runs its browser / page fullscreen scenarios only with
// this switch (they switch macOS Spaces on the screen).
constexpr char kFullscreenSwitch[] = "xenon-selftest-fullscreen";

// Whether this process was already frontmost when the test started (launched
// directly, not with `open -g`: the OS activates a freshly exec'd app before
// any Xenon code runs). Then "never became frontmost" cannot be judged.
bool g_started_frontmost = false;

void CheckNeverFrontmost();
void RunSpaces1();
struct Env;
bool FollowNewSpace(Env& e, NSString* name);
NSString* RegistrySummary();
bool SwitchToSpace(Env& e, NSString* name);
void FollowShownWindow(Env& e);
void FollowGroup(Env& e, XNWindowHost* group);
XNStoredSpace* RegisteredSpaceNamed(NSString* name);
void RunSpaces2();
void RunShared();
void RunSharedClose();
void RunCloseProcs();
void RunSharedFullscreen();
void RunSharedFrames();
void RunSharedSlide();
void RunSharedPointer();
void RunShellState(int part);
int ShellStateFileValue(NSString* key);
NSWindow* OwnNSWindow(BrowserWindowInterface* b);
NSArray<NSNumber*>* OnScreenAppWindows();
void CheckOnlyShownVisible(Env& e, NSString* label);
void RunHeliumUI();
bool OneShell(XNWindowHost* host);
void RunSpacesMigrate(bool again);
std::vector<XenonWindow*> ShownWindows();

int g_count = 0;
int g_failures = 0;
NSString* g_out_dir = @"/tmp/xenon-selftest";
// `--xenon-selftest=<scenario>`: persist-1 / persist-2 / favorites /
// windows / app / ubo / archive / fullscreen / crosswindow run only that
// scenario (empty: the full self-test).
std::string g_scenario;
NSDate* g_start = nil;
NSArray<NSString*>* NewCrashReports();
BOOL g_saw_loading = NO;

// Every window the process owns, visible or not, must sit on the test
// display (--xenon-selftest-screen) at all times. Scanned from every Check(),
// every Spin() and every run-loop wake-up; each offending window fails once,
// naming its class, frame, state and the step (last Note) it appeared under.
NSString* g_last_note = @"start";
NSMutableSet<NSValue*>* g_stray_seen = nil;
// helium-compat: Chromium's native "Leave site?" alert is expected.
bool g_expect_leave_alert = false;

NSScreen* SelfTestScreen() {
  std::string name = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
      "xenon-selftest-screen");
  for (NSScreen* s in NSScreen.screens) {
    if (!name.empty() && [s.localizedName isEqualToString:@(name.c_str())]) {
      return s;
    }
  }
  return nil;
}

void ScanStrayWindows() {
  static BOOL scanning = NO;
  if (scanning) {
    return;
  }
  scanning = YES;
  NSScreen* want = SelfTestScreen();
  if (want) {
    if (!g_stray_seen) {
      g_stray_seen = [NSMutableSet set];
    }
    for (NSWindow* w in [NSApp.windows copy]) {
      NSRect f = w.frame;
      if (NSIsEmptyRect(f) ||
          NSPointInRect(NSMakePoint(NSMidX(f), NSMidY(f)), want.frame)) {
        continue;
      }
      NSValue* key = [NSValue valueWithPointer:(__bridge const void*)w];
      if ([g_stray_seen containsObject:key]) {
        continue;
      }
      [g_stray_seen addObject:key];
      if (g_expect_leave_alert && [w.delegate isKindOfClass:NSAlert.class] &&
          [((NSAlert*)w.delegate).messageText hasPrefix:@"Leave"]) {
        continue;
      }
      if ([w.delegate isKindOfClass:NSAlert.class] &&
          [((NSAlert*)w.delegate).messageText containsString:@"unexpectedly quit while reopening"]) {
        // AppKit's restoration prompt (see DisableActivation): decline it.
        fprintf(stderr, "XENON-SELFTEST # AppKit window-restoration prompt dismissed\n");
        if (NSApp.modalWindow == w) {
          [NSApp stopModalWithCode:NSAlertSecondButtonReturn];
        }
        [w orderOut:nil];
        continue;
      }
      NSString* what = [NSString
          stringWithFormat:@"window off the test display: %@ delegate=%@ frame=%@ "
                           @"visible=%d title='%@' step='%@'",
                           NSStringFromClass(w.class), NSStringFromClass([w.delegate class]),
                           NSStringFromRect(f), w.visible, w.title, g_last_note];
      what = [what stringByAppendingFormat:@" parent=%@ %@ content=%@ subviews=%@ level=%ld style=%lx",
                                           NSStringFromClass(w.parentWindow.class),
                                           NSStringFromRect(w.parentWindow.frame),
                                           NSStringFromClass(w.contentView.class),
                                           w.contentView.subviews, (long)w.level, (long)w.styleMask];
      if ([w.delegate isKindOfClass:NSAlert.class]) {
        NSAlert* alert = (NSAlert*)w.delegate;
        what = [what stringByAppendingFormat:@" alert='%@' / '%@'", alert.messageText,
                                             alert.informativeText];
      }
      ++g_count;
      ++g_failures;
      fprintf(stderr, "XENON-SELFTEST FAIL: %d - %s\n", g_count, what.UTF8String);
    }
  }
  scanning = NO;
}

// The test display is asleep (the owner is away): WindowServer composites and
// captures nothing for it, display-link driven animations and layout stall.
bool TestDisplayAsleep() {
  NSScreen* screen = SelfTestScreen();
  NSNumber* number = screen.deviceDescription[@"NSScreenNumber"];
  return number && CGDisplayIsAsleep((CGDirectDisplayID)number.unsignedIntValue);
}

// While > 0, a failing check on a sleeping test display is a GAP (reported,
// not counted as a failure): the checks that need animations or captures.
int g_gap_if_display_asleep = 0;

struct GapIfDisplayAsleep {
  GapIfDisplayAsleep() { ++g_gap_if_display_asleep; }
  ~GapIfDisplayAsleep() { --g_gap_if_display_asleep; }
};

void Check(bool ok, NSString* name) {
  ScanStrayWindows();
  if (!ok && g_gap_if_display_asleep > 0 && TestDisplayAsleep()) {
    fprintf(stderr, "XENON-SELFTEST # GAP: %s -- the test display is asleep (animation / layout needs an "
                    "awake display)\n",
            name.UTF8String);
    fflush(stderr);
    return;
  }
  ++g_count;
  if (!ok) {
    ++g_failures;
  }
  fprintf(stderr, "XENON-SELFTEST %s: %d - %s\n", ok ? "PASS" : "FAIL", g_count,
          name.UTF8String);
  fflush(stderr);
}

void Note(NSString* text) {
  g_last_note = [text copy];
  fprintf(stderr, "XENON-SELFTEST # %s\n", text.UTF8String);
  fflush(stderr);
}

void Spin(NSTimeInterval seconds) {
  ScanStrayWindows();
  // Model changes reload the UI once per run-loop pass; apply a pending one.
  [XNBrowserWindowController flushAllPendingReloads];
  // The self-test body runs inside a base task (RunAndQuit), so a delayed
  // task it posts on this thread (the synthesized key events run Chromium
  // code synchronously, e.g. FindRequestManager's 400 ms delay for short
  // find text) is not handed to the pump: the work deduplicator is "in
  // DoWork" and leaves the wake-up to the end of that DoWork, which never
  // comes while we spin a native nested loop. It ran only when some unrelated
  // immediate task happened to arrive (seconds later on a quiet page). An
  // empty immediate task runs a nested DoWork, which schedules the pending
  // delayed wake-up. Real input arrives outside any task and is not affected.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
                                                              base::DoNothing());
  [NSRunLoop.currentRunLoop
      runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

// base::DirectoryExists asserts blocking is allowed; the selftest runs on the
// UI thread, where it is not.
bool DirExists(const base::FilePath& path) {
  base::ScopedAllowBlockingForTesting allow;
  return base::DirectoryExists(path);
}

// One Space per profile, one Space per store: every engine's store holds
// exactly its own Space, each Space has its own profile directory, and the
// host lists every registry Space.
bool StoresHoldOneSpaceEach(XNWindowHost* host) {
  NSArray<XNStoredSpace*>* spaces = XNSpaceRegistry.shared.spaces;
  NSSet* dirs = [NSSet setWithArray:[spaces valueForKey:@"profileDir"]];
  bool ok = host && host.spaces.count == spaces.count && dirs.count == spaces.count;
  for (XNStoredSpace* space in spaces) {
    XNChromiumBrowserModel* model = [host modelForSpace:space.identifier];
    ok &= !model || (model.store.space.identifier == space.identifier &&
                     model.spaceList == host && model.spaceID == space.identifier);
  }
  return ok;
}

bool WaitFor(bool (^condition)(void), NSTimeInterval timeout) {
  NSDate* end = [NSDate dateWithTimeIntervalSinceNow:timeout];
  // The condition may read UI state that a pending coalesced reload updates.
  [XNBrowserWindowController flushAllPendingReloads];
  while (!condition()) {
    if ([end timeIntervalSinceNow] < 0) {
      return false;
    }
    Spin(0.05);
  }
  return true;
}

IMP g_activate_with_options = nullptr;

void CheckNeverFrontmost() {
  const bool front =
      NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == getpid();
  if (g_started_frontmost) {
    Check(true, @"never became the frontmost app (n/a: launched frontmost, "
                @"use `open -g` for this check)");
  } else {
    Check(!front, @"never became the frontmost app");
  }
}

// Gives the user's app back the focus after a fullscreen test (AppKit
// activates the app whose window enters / leaves fullscreen).
void RestoreFrontmost(NSRunningApplication* app) {
  if (!app || app.processIdentifier == getpid() || !g_activate_with_options) {
    return;
  }
  reinterpret_cast<BOOL (*)(id, SEL, NSApplicationActivationOptions)>(
      g_activate_with_options)(app, @selector(activateWithOptions:), 0);
}

void RedirectWindowCreation();

// No activation during the run: the browser must never steal focus from
// whoever is using the Mac (new windows ask AppKit to activate the app).
void DisableActivation() {
  // AppKit asks "The last time you opened Xenon, it unexpectedly quit while
  // reopening windows" after a test process was killed (datasafety-kill) or
  // timed out, and centres that alert on the main display. Window restoration
  // is off for test runs (registered only in this process, never written to
  // the owner's preferences).
  [NSUserDefaults.standardUserDefaults registerDefaults:@{
    @"ApplePersistenceIgnoreState" : @YES,
    @"NSQuitAlwaysKeepsWindows" : @NO,
  }];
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
  RedirectWindowCreation();
  IMP noopOptions = imp_implementationWithBlock(
      ^BOOL(id self, NSApplicationActivationOptions options) {
        return NO;
      });
  if (Method m = class_getInstanceMethod(NSRunningApplication.class,
                                         @selector(activateWithOptions:))) {
    g_activate_with_options = method_setImplementation(m, noopOptions);
  }
}

// A window's creation rectangle moved onto the test display when it is not
// already there. AppKit and Chromium create some windows at their own default
// bounds ({0,0} for AppKit's text-input helper window, near the origin for
// 1x1 anchor widgets) before the owner positions them; in a test run none may
// ever exist on another display, so the creation rect itself is redirected.
NSRect RedirectToTestScreen(NSRect rect, NSString* what) {
  NSScreen* want = SelfTestScreen();
  if (!want ||
      NSPointInRect(NSMakePoint(NSMidX(rect), NSMidY(rect)), want.frame)) {
    return rect;
  }
  NSRect vis = want.visibleFrame;
  NSRect out = rect;
  out.origin = NSMakePoint(NSMidX(vis) - NSWidth(rect) / 2, NSMidY(vis) - NSHeight(rect) / 2);
  fprintf(stderr, "XENON-SELFTEST # window created off the test display (%s, %s): moved to %s\n",
          what.UTF8String, NSStringFromRect(rect).UTF8String,
          NSStringFromRect(out).UTF8String);
  return out;
}

char kEmulatedMiniaturizedKey;

// The Dock's minimise/restore effect flies the window across the Dock's own
// display (the built-in one), and the test display must be the only one to
// see a test window. In a test run minimising is emulated: the window is
// ordered out and reports -isMiniaturized with the same notifications and no
// Dock animation.
void EmulateMiniaturize() {
  auto setFlag = ^(NSWindow* w, BOOL on) {
    objc_setAssociatedObject(w, &kEmulatedMiniaturizedKey, on ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  };
  IMP mini = imp_implementationWithBlock(^(NSWindow* self, id sender) {
    if ([objc_getAssociatedObject(self, &kEmulatedMiniaturizedKey) boolValue]) {
      return;
    }
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillMiniaturizeNotification
                                                      object:self];
    setFlag(self, YES);
    [self orderOut:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidMiniaturizeNotification
                                                      object:self];
  });
  IMP demini = imp_implementationWithBlock(^(NSWindow* self, id sender) {
    if (![objc_getAssociatedObject(self, &kEmulatedMiniaturizedKey) boolValue]) {
      return;
    }
    setFlag(self, NO);
    [self orderFront:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidDeminiaturizeNotification
                                                      object:self];
  });
  IMP isMini = imp_implementationWithBlock(^BOOL(NSWindow* self) {
    return [objc_getAssociatedObject(self, &kEmulatedMiniaturizedKey) boolValue];
  });
  method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(miniaturize:)), mini);
  method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(deminiaturize:)),
                           demini);
  method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(isMiniaturized)),
                           isMini);
}

// Installed for the whole test process by DisableActivation().
void RedirectWindowCreation() {
  EmulateMiniaturize();
  // Chromium creates every widget as a 1x1 window and sizes it afterwards
  // (NativeWidgetNSWindowBridge::SetInitialBounds, bubbles centered on the
  // main display before their anchor repositions them), so the frame setters
  // are redirected too.
  {
    Method m = class_getInstanceMethod(NSWindow.class, @selector(setFrame:display:animate:));
    __block IMP orig = method_getImplementation(m);
    method_setImplementation(
        m, imp_implementationWithBlock(^(id self, NSRect r, BOOL display, BOOL animate) {
          ((void (*)(id, SEL, NSRect, BOOL, BOOL))orig)(
              self, @selector(setFrame:display:animate:),
              RedirectToTestScreen(r, NSStringFromClass([self class])), display, animate);
        }));
  }
  {
    Method m = class_getInstanceMethod(NSWindow.class, @selector(setFrame:display:));
    __block IMP orig = method_getImplementation(m);
    method_setImplementation(
        m, imp_implementationWithBlock(^(id self, NSRect r, BOOL display) {
          ((void (*)(id, SEL, NSRect, BOOL))orig)(
              self, @selector(setFrame:display:),
              RedirectToTestScreen(r, NSStringFromClass([self class])), display);
        }));
  }
  {
    Method m = class_getInstanceMethod(
        NSWindow.class, @selector(initWithContentRect:styleMask:backing:defer:));
    __block IMP orig = nullptr;
    IMP imp = imp_implementationWithBlock(
        ^id(id self, NSRect r, NSWindowStyleMask style, NSBackingStoreType backing, BOOL defer) {
          return ((id(*)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL))orig)(
              self, @selector(initWithContentRect:styleMask:backing:defer:),
              RedirectToTestScreen(r, NSStringFromClass([self class])), style, backing, defer);
        });
    orig = method_setImplementation(m, imp);
  }
  {
    Method m = class_getInstanceMethod(
        NSWindow.class, @selector(initWithContentRect:styleMask:backing:defer:screen:));
    __block IMP orig = nullptr;
    IMP imp = imp_implementationWithBlock(
        ^id(id self, NSRect r, NSWindowStyleMask style, NSBackingStoreType backing, BOOL defer,
            NSScreen* screen) {
          return ((id(*)(id, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL, NSScreen*))
                      orig)(
              self, @selector(initWithContentRect:styleMask:backing:defer:screen:),
              RedirectToTestScreen(r, NSStringFromClass([self class])), style, backing, defer,
              screen);
        });
    orig = method_setImplementation(m, imp);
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
    // The queued event comes back with a shifted location (AppKit re-derives
    // it for posted events), so deliver a fresh one at |p|.
    Send(c, MouseEvent(w, NSEventTypeLeftMouseUp, p));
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

NSBitmapImageRep* WindowImage(NSWindow* w) {
  CGImageRef image = w ? XNTestImage(@[ w ]) : nullptr;
  NSBitmapImageRep* rep = image ? [[NSBitmapImageRep alloc] initWithCGImage:image] : nil;
  if (image) {
    CGImageRelease(image);
  }
  return rep;
}

void SnapshotWindows(NSArray<NSWindow*>* windows, NSString* name) {
  Spin(0.5);
  CGImageRef image = XNTestImage(windows);
  if (!image) {
    Note([NSString stringWithFormat:@"snapshot %@: no image", name]);
    return;
  }
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
  CGImageRelease(image);
  NSString* path = [g_out_dir
      stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
  [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
      writeToFile:path atomically:YES];
  Note([NSString stringWithFormat:@"snapshot %@", path]);
}

void Snapshot(NSWindow* w, NSString* name) {
  SnapshotWindows(w ? @[ w ] : @[], name);
}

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
  NSView* any = nil;
  // Every Space's content view is in the frame view; only the shown one's
  // page is visible.
  for (NSView* v in ViewsOfClass(w.contentView.superview ?: w.contentView,
                                 NSClassFromString(@"RenderWidgetHostViewCocoa"))) {
    if (!v.hiddenOrHasHiddenAncestor) {
      rwhv = v;
    }
    any = v;
  }
  // A window on another Space / fully occluded hides its page views; their
  // frames are still laid out.
  if (!rwhv && w.occlusionState & NSWindowOcclusionStateVisible) {
    any = nil;
  }
  rwhv = rwhv ?: any;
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
  for (XNExtensionAction* a in model.store.extensionActions) {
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
                                     @"r=%g bottom, no rounded frame (%s)",
                                     label, r,
                                     mcv ? mcv->GetBackgroundRadii().ToString().c_str()
                                         : "no MultiContentsView"]);
  }

  // The backdrop must contrast with the hole whatever the default Space
  // looks like: with the opaque window base (I8) and seeded backgrounds (I9)
  // the plain default is within a few levels of the hole. Paint a flat
  // saturated background for the snapshot, then put the Space back.
  id<XNBrowserModelProtocol> geometryModel = c.model;
  XNSpace* geometrySpace = geometryModel.store.space;
  NSArray<NSColor*>* savedPoints = [geometrySpace.backgroundPoints copy];
  NSString* savedPattern = [geometrySpace.patternID copy];
  const CGFloat savedOpacity = geometrySpace.patternOpacity;
  const uint32_t savedSeed = geometrySpace.backgroundSeed;
  [geometryModel setBackgroundPoints:@[ [NSColor colorWithSRGBRed:0.1 green:0.3 blue:0.9 alpha:1] ]
                           patternID:@"none"
                      patternOpacity:savedOpacity
                                seed:savedSeed
                            forSpace:geometrySpace];
  Spin(0.4);
  NSAppearance* saved = NSApp.appearance;
  NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  Spin(0.4);
  NSBitmapImageRep* rep = WindowImage(w);
  NSApp.appearance = saved;
  [geometryModel setBackgroundPoints:savedPoints ?: @[]
                           patternID:savedPattern ?: @"none"
                      patternOpacity:savedOpacity
                                seed:savedSeed
                            forSpace:geometrySpace];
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
  // WindowServer captures of a window on a sleeping display are pure black
  // (the owner is away and the displays slept): nothing to compare, and not a
  // product failure. Reported as a gap; the geometry checks above still ran.
  if (inside.r == 0 && inside.g == 0 && inside.b == 0 && bottomEdge.r == 0 && belowHole.r == 0 &&
      topEdge.r == 0 && bottomLeft.r == 0 && bottomRight.r == 0 && topLeft.r == 0 && topRight.r == 0) {
    Note([NSString stringWithFormat:@"GAP: %@ hole pixel checks -- window capture is black (display asleep)",
                                    label]);
    return;
  }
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
    WaitFor(^{ return model.store.activeTab.securityState != XNSecurityStateNeutral; }, 5);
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
                                    (long)model.store.activeTab.securityState,
                                    c.toolbar.omnibox.securitySymbol]);
    Check(!https || (model.store.activeTab.securityState == XNSecurityStateSecure &&
                     [c.toolbar.omnibox.securitySymbol isEqualToString:@"lock.fill"]),
          [NSString stringWithFormat:@"https page shows the lock from the real security "
                                     @"level (%s)", url.c_str()]);
    ClickAt(c, CenterInWindow(c.toolbar.omnibox.securityButton));
    WaitFor(^{ return PageInfoBubbleViewBase::IsShowing(contents); }, 3);
    Check(PageInfoBubbleViewBase::IsShowing(contents),
          @"lock click opens Chromium's page info bubble");
    if (views::BubbleDialogDelegateView* bubble =
            PageInfoBubbleViewBase::GetPageInfoBubbleForTesting(contents)) {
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

  Note(@"scenario: bookmark via model (no star button)");
  {
    content::WebContents* contents = strip->GetActiveWebContents();
    GURL url = contents->GetLastCommittedURL();
    BOOL before = services->IsBookmarked(url);
    if (before) {
      [model toggleBookmarkOnActiveTab];  // Start unbookmarked.
      Spin(0.3);
    }
    [model toggleBookmarkOnActiveTab];
    WaitFor(^{ return model.store.activeTab.bookmarked; }, 3);
    Check(services->IsBookmarked(url) && model.store.activeTab.bookmarked,
          [NSString stringWithFormat:@"bookmark toggle creates a bookmark in BookmarkModel (%s)",
                                     url.spec().c_str()]);
    Spin(0.4);
    SnapshotAppearances(w, @"07-toolbar");
    [model toggleBookmarkOnActiveTab];
    WaitFor(^{ return !model.store.activeTab.bookmarked; }, 3);
    Check(!services->IsBookmarked(url) && !model.store.activeTab.bookmarked,
          @"second toggle removes the bookmark");
  }

  Note(@"scenario: extensions");
  {
    WaitFor(^{ return TestExtension(model) != nil; }, 10);
    XNExtensionAction* ext = TestExtension(model);
    Check(ext != nil, [NSString stringWithFormat:@"installed test extension is listed (%lu actions)",
                                                 (unsigned long)model.store.extensionActions.count]);
    if (ext) {
      Check(ext.icon != nil, @"extension action has its real icon");
      if (ext.pinned) {
        [model setExtensionAction:ext pinned:NO];
        WaitFor(^{ return !TestExtension(model).pinned; }, 3);
      }
      // Every other action takes a slot first, so the test extension's is the
      // only "Pin to toolbar" row (the strip shows at most 3).
      for (XNExtensionAction* a in model.store.extensionActions) {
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
      for (XNExtensionAction* a in model.store.extensionActions) {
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
      // The badge loop above unpinned the badge extension too, when it was
      // pinned to begin with: compare with what is pinned now.
      auto testButtonGone = ^bool {
        NSUInteger pinned = 0;
        for (XNExtensionAction* a in model.store.extensionActions) {
          pinned += a.pinned;
        }
        for (NSButton* bb in c.toolbar.extensionButtons) {
          if ([bb.toolTip isEqualToString:kTestExtensionName]) {
            return false;
          }
        }
        return c.toolbar.extensionButtons.count == pinned;
      };
      WaitFor(testButtonGone, 3);
      Check(testButtonGone(), @"unpin removes the button again");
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
      for (XNExtensionAction* a in model.store.extensionActions) {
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
            postNotificationName:XNSpaceStoreExtensionsDidChangeNotification
                          object:model];
        for (XNExtensionAction* a in model.store.extensionActions) {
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
      for (XNExtensionAction* a in model.store.extensionActions) {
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
    NSUInteger before = model.store.downloads.count;
    [model navigateActiveTabTo:base::SysUTF8ToNSString(url)];
    XNDownloadItem* (^find)(void) = ^XNDownloadItem*(void) {
      for (XNDownloadItem* d in model.store.downloads) {
        if ([d.fileName hasPrefix:name.stringByDeletingPathExtension]) return d;
      }
      return nil;
    };
    WaitFor(^{ return model.store.downloads.count > before && find() != nil; }, 10);
    Check(find() != nil, [NSString stringWithFormat:@"download of %@ appears in the model", name]);
    WaitFor(^{ return find().state == XNDownloadStateComplete; }, 15);
    Check(find().state == XNDownloadStateComplete && find().receivedBytes > 0,
          @"download completes (DownloadManager)");
    Spin(0.5);
    Check(c.toolbar.popoverKind == XNToolbarPopoverDownloads || c.toolbar.downloadsBadgeShown,
          @"a finished download opens the popover or leaves the dot");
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
  Check(XNTheme.symbolPlaceholders, @"Xenon mode uses symbol placeholders");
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
  XNTab* tab = model.store.activeTab;
  WaitFor(^{ return model.store.activeTab.favicon != nil; }, 10);
  Check(model.store.activeTab.favicon != nil, @"active tab got the page's real favicon (FaviconDriver)");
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
  // Typed twice: Chromium only inline-completes URLs with typed_count > 1
  // (or 4+ visits), so a single typed visit never completes.
  for (const char* name : {"pangolin", "narwhal", "pangolin", "narwhal", "quokka"}) {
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

  // A long query stays on one line: it scrolls and fades at the edge it runs
  // past, the field never grows a second line.
  {
    BarType(c, b, @"x");
    Spin(0.2);
    NSTextField* field = c.commandBar.field;
    const CGFloat h0 = NSHeight(field.frame);
    NSString* longText = @"https://drive.google.com/drive/folders/1E7yC6bN_5WusPYl_GxEolW3I4SfXLNDd"
                         @"?dmr=1&ec=wgc-drive-hero-goto&long=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    c.commandBar.queryText = longText;
    [c.window makeFirstResponder:field];
    NSText* editor = field.currentEditor;
    editor.selectedRange = NSMakeRange(longText.length, 0);
    [editor scrollRangeToVisible:editor.selectedRange];
    Spin(0.2);
    [c.window.contentView layoutSubtreeIfNeeded];
    XNEdgeFadeTextField* fade = [field isKindOfClass:XNEdgeFadeTextField.class] ? (XNEdgeFadeTextField*)field : nil;
    [fade updateEdgeFade];
    const NSRect used = [((NSTextView*)editor).layoutManager usedRectForTextContainer:((NSTextView*)editor).textContainer];
    Check(fade && !field.cell.wraps && field.cell.isScrollable && fabs(NSHeight(field.frame) - h0) < 0.5 &&
              NSHeight(used) < field.font.pointSize * 1.6 && fade.fadesLeadingEdge && !fade.fadesTrailingEdge,
          [NSString stringWithFormat:@"command bar: a long URL stays on one line and fades at the edge "
                                     @"(height %.1f -> %.1f, text height %.1f, fade lead %d trail %d)",
                                     h0, NSHeight(field.frame), NSHeight(used), fade.fadesLeadingEdge,
                                     fade.fadesTrailingEdge]);
    editor.selectedRange = NSMakeRange(0, 0);
    [editor scrollRangeToVisible:editor.selectedRange];
    Spin(0.2);
    [fade updateEdgeFade];
    Check(fade && !fade.fadesLeadingEdge && fade.fadesTrailingEdge,
          @"command bar: caret at the start: the text fades out at the trailing edge");
    KeyPress(w, @"\x1b", 53);
    Spin(0.3);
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
    Check(c.commandBar == nil && ShownWindows().size() == 1,
          @"fast open / type / dismiss cycles: no crash, bar gone");
  }
}

void RunIncrementalScenarios();
void RunShortcutScenarios();
void RunFindBarScenarios();
void RunPermissionScenarios();
void RunPromptsScenarios();
void RunSettingsScenarios();

// Diagnostic: where the window lives (Space, occlusion, screen).
NSString* WindowEnv(NSWindow* w) {
  return [NSString stringWithFormat:@"win %ld activeSpace=%d occluded=%d visible=%d screen=%@ "
                                    @"frame=%@ listed(active spaces)=%d",
                                    (long)w.windowNumber, w.onActiveSpace,
                                    !(w.occlusionState & NSWindowOcclusionStateVisible),
                                    w.visible, NSStringFromRect(w.screen.frame),
                                    NSStringFromRect(w.frame),
                                    [[NSWindow windowNumbersWithOptions:0]
                                        containsObject:@(w.windowNumber)]];
}

void RunSelfTest() {
  base::CurrentThread::ScopedAllowApplicationTasksInNativeNestedLoop allow;
  std::vector<XenonWindow*> all = ShownWindows();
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
      addObserverForName:XNSpaceStoreDidChangeNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification* note) {
                for (XNSpace* space in model.spaceList.spaces) {
                  for (XNTab* tab in space.tabs) {
                    g_saw_loading |= tab.loading;
                  }
                }
              }];
  XNCommandBar.suppressDictationForTesting = YES;
  Note([NSString stringWithFormat:@"frontmost at start: %@",
                                  NSWorkspace.sharedWorkspace.frontmostApplication
                                      .localizedName]);

  {
    // Saved rows of earlier runs (Xenon State) would add sidebar rows.
    XNProfileState* state = [XNProfileState stateForProfile:b->GetProfile()];
    WaitFor(^{ return (bool)state.loaded; }, 10);
    [state resetForTesting];
    Spin(0.3);
  }
  Note(@"scenario: launch");
  WaitFor(^{ return ActiveDoneLoading(strip); }, 10);
  Spin(0.5);
  // Beside Chromium's content view: in the frame view of the Browser's own
  // window, inside the host's content view of a shared window (one Browser per
  // Space; never beside the window's content view there, see
  // xenon::SharedWindowAdopt()).
  NSView* const content = OwnNSWindow(b).contentView;  // A proxy's: its moved one.
  NSView* holder = content.superview;
  const bool shared = xenon::SharedWindowIsProxy(OwnNSWindow(b));
  Check(c.attached && content && c.sidebar.superview.superview == holder &&
            holder == (shared ? w.contentView : frameView),
        [NSString stringWithFormat:@"Xenon host attached next to Chromium's content view, in the "
                                   @"%@", shared ? @"shared window's content view" : @"frame view"]);
  NSUInteger hostIndex = [holder.subviews indexOfObject:c.sidebar.superview];
  NSUInteger contentIndex = [holder.subviews indexOfObject:content];
  Check(hostIndex != NSNotFound && hostIndex > contentIndex,
        @"Xenon host above Chromium's contentView");
  bool lightsHidden = true;
  for (NSButton* button in c.titlebarButtons) {
    lightsHidden &= button.hidden;
  }
  Check(lightsHidden && c.titlebarButtons.count == 3,
        @"titlebar traffic lights hidden (sidebar hosts its own)");
  NSArray* rwhvs = ViewsOfClass(content, NSClassFromString(@"RenderWidgetHostViewCocoa"));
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
  Check(hit && [hit isDescendantOf:content],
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
    // The event has no window (windowNumber 0), so NSEvent reads the CG
    // location as locationInWindow in the primary screen's flipped space:
    // give it the window-relative point, not a screen point (a screen point
    // only worked for windows parked near the primary display's origin).
    CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
    CGEventSetLocation(cg, CGPointMake(inPage.x, top - inPage.y));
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
  WaitFor(^{ return strip->active_index() == 0; }, 3);
  Check(strip->count() == 2 && strip->active_index() == 0 &&
            ActiveTitle(strip) == "Bravo",
        [NSString stringWithFormat:@"Enter opens a real tab and navigates (count %d, "
                                   @"active %d, title %s)",
                                   strip->count(), strip->active_index(),
                                   ActiveTitle(strip).c_str()]);
  Check(c.commandBar == nil, @"bar closes after Enter");
  Check(TabRows(c).firstObject.active, @"the new tab is the first row");
  // To the end: the next scenarios list the pages in the order they opened.
  [model moveTabAtIndex:0 toIndex:1];

  CommandBarOpen(c, b, IDC_NEW_TAB, @"example.com");
  WaitFor(^{ return ActiveURL(strip).find("example.com") != std::string::npos &&
                    ActiveDoneLoading(strip); }, 15);
  Check(strip->count() == 3 && strip->active_index() == 0 &&
            ActiveURL(strip).find("example.com") != std::string::npos,
        [NSString stringWithFormat:@"typed host opens a third tab on top (%s)",
                                   ActiveURL(strip).c_str()]);
  [model moveTabAtIndex:0 toIndex:2];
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

  Note(@"scenario: the window stays live under the command bar");
  {
    chrome::ExecuteCommand(b, IDC_NEW_TAB);
    Spin(0.4);
    XNCommandBar* bar = c.commandBar;
    XNSidebarTabRow* row = TabRows(c)[0];
    const NSPoint overRow = CenterInWindow(row);
    Check(bar && [[frameView hitTest:overRow] isDescendantOf:row],
          @"a sidebar tab is hit with the bar open");
    [row mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered
                                             location:overRow
                                        modifierFlags:0
                                            timestamp:NSProcessInfo.processInfo.systemUptime
                                         windowNumber:w.windowNumber
                                              context:nil
                                          eventNumber:0
                                       trackingNumber:0
                                             userData:nil]];
    Check(row.hovered && c.commandBar == bar, @"a sidebar tab hovers with the bar open");
    const NSPoint low = NSMakePoint(NSMidX(hole), NSMinY(hole) + 20);
    Check([[frameView hitTest:low] isDescendantOf:content], @"the page is hit beside the panel");
    ClickAt(c, overRow);
    WaitFor(^{ return strip->active_index() == 0; }, 3);
    Check(strip->active_index() == 0 && strip->count() == 3 && c.commandBar == nil,
          @"one click selects the tab and closes the bar");
    Spin(0.3);
    ClickAt(c, CenterInWindow(TabRows(c)[2]));
    WaitFor(^{ return strip->active_index() == 2 && ActiveDoneLoading(strip); }, 5);
  }

  Note(@"scenario: select");
  ClickAt(c, CenterInWindow(TabRows(c)[0]));
  WaitFor(^{ return strip->active_index() == 0; }, 2);
  Check(strip->active_index() == 0 && ActiveTitle(strip) == "scrolled",
        [NSString stringWithFormat:@"clicking the first row activates strip tab 0 "
                                   @"(active %d)", strip->active_index()]);
  {
    // One click beside the command bar's panel closes the bar and is the page's.
    chrome::ExecuteCommand(b, IDC_NEW_TAB);
    Spin(0.4);
    const NSPoint low = NSMakePoint(NSMidX(hole), NSMinY(hole) + 20);
    NSView* target = [frameView hitTest:low];
    Check(c.commandBar && [target isDescendantOf:content], @"the bar is open, the page is hit beside it");
    // To the view itself, as above: the window is never activated here.
    NSEvent* down = MouseEvent(w, NSEventTypeLeftMouseDown, low);
    Check(![c interceptEvent:down] && c.commandBar == nil, @"a press on the page closes the bar and goes on");
    [target mouseDown:down];
    [target mouseUp:MouseEvent(w, NSEventTypeLeftMouseUp, low)];
    WaitFor(^{ return ActiveTitle(strip) == "clicked"; }, 3);
    Check(ActiveTitle(strip) == "clicked" && strip->count() == 3, @"the same click reaches the page");
  }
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
    Check(strip->count() == 3 && ActiveTitle(strip) == "Charlie" && model.store.activeTab.canGoBack,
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
    Check(glass && ViewsOfClass(c.toolbar, glass).count && ViewsOfClass(c.sidebar, glass).count,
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
    Note(WindowEnv(w));
    NSView* toggle = c.sidebar.toggleButton;
    const NSRect docked = PageRect(w);
    const NSRect dockedHole = RectInWindow(c.webContentsContainer.superview);
    Check(c.sidebarVisible && NSWidth(docked) > 0 &&
              NSMinX(docked) > NSMaxX(RectInWindow(c.sidebar)),
          [NSString stringWithFormat:@"docked: page %@ right of the sidebar",
                                     RectString(docked)]);
    GapIfDisplayAsleep sidebarAnimationChecks;  // To the end of this block.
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
    Check(c.sidebar.alphaValue == 1, @"peek: sidebar faded fully in");
    {
      // The page must get no pointer input over the peeking sidebar: Chromium
      // judges every mouse event with [window.contentView hitTest:], so the
      // shield (above every page in that view, under the chrome when the
      // chrome shares it) or the sidebar must answer there, and only there.
      NSRect sr = RectInWindow(c.sidebar);
      NSPoint over = NSMakePoint(NSMidX(sr), NSMidY(sr));
      NSView* cv = c.window.contentView;
      auto chromiumHit = [&](NSPoint p) {
        return [cv hitTest:[cv.superview convertPoint:p fromView:nil]];
      };
      NSArray<NSView*>* layers = cv.subviews;
      const NSUInteger at = [layers indexOfObjectIdenticalTo:c.pointerShield];
      Check(c.pointerShield && at != NSNotFound &&
                (at + 1 == layers.count || layers[at + 1] == c.chromeRootView),
            @"peek: the pointer shield is above every page in Chromium's hit-test root");
      NSView* overHit = chromiumHit(over);
      Check(overHit == c.pointerShield || [overHit isDescendantOf:c.sidebar],
            @"peek: over the sidebar Chromium's hit test answers Xenon (not the page)");
      for (NSValue* v in @[ [NSValue valueWithPoint:NSMakePoint(NSMinX(sr) + 1, NSMidY(sr))],
                            [NSValue valueWithPoint:NSMakePoint(NSMaxX(sr) - 1, NSMidY(sr))],
                            [NSValue valueWithPoint:NSMakePoint(NSMidX(sr), NSMaxY(sr) - 1)],
                            [NSValue valueWithPoint:NSMakePoint(NSMidX(sr), NSMinY(sr) + 1)] ]) {
        NSView* edgeHit = chromiumHit(v.pointValue);
        // nil: outside the contentView. The resize handle covers the page side.
        Check(edgeHit == c.pointerShield || !edgeHit || edgeHit == c.sidebarResizeHandle ||
                  [edgeHit isDescendantOf:c.sidebar],
              [NSString stringWithFormat:@"peek: the page is not hit at the sidebar edge %@ (%@)",
                                         NSStringFromPoint(v.pointValue),
                                         edgeHit.className]);
      }
      NSView* onPage = chromiumHit(NSMakePoint(NSMaxX(sr) + 40, NSMidY(sr)));
      Check(onPage && onPage != c.pointerShield && ![onPage isDescendantOf:c.sidebar],
            @"peek: beside the sidebar Chromium's hit test finds the page");
      // The top bar underneath gets none of it: the sidebar answers hit tests
      // over the strip, and tracking-area entry (which ignores z-order) does
      // not hover the strip's buttons there.
      {
        NSRect strip = RectInWindow(c.toolbar);
        NSPoint overStrip = NSMakePoint(NSMidX(sr), NSMidY(strip));
        Check(NSPointInRect(overStrip, strip) && NSPointInRect(overStrip, sr),
              @"peek: the sidebar overlaps the top-bar strip");
        NSView* stripHit = chromiumHit(overStrip);
        Check(stripHit && [stripHit isDescendantOf:c.sidebar] &&
                  ![stripHit isDescendantOf:c.toolbar],
              [NSString stringWithFormat:@"peek: over the strip the sidebar, not the top bar, "
                                         @"is hit (%@)",
                                         stripHit.className]);
        NSButton* under = nil;
        for (NSButton* b in ViewsOfClass(c.toolbar, NSButton.class)) {
          NSRect br = RectInWindow(b);
          if (!b.hidden && NSWidth(br) > 0 && NSPointInRect(NSMakePoint(NSMidX(br), NSMidY(br)), sr)) {
            under = b;
            break;
          }
        }
        Check(under, @"peek: a top-bar button sits under the sidebar");
        if (under) {
          NSRect br = RectInWindow(under);
          NSEvent* enter = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered
                                                  location:NSMakePoint(NSMidX(br), NSMidY(br))
                                             modifierFlags:0
                                                 timestamp:NSProcessInfo.processInfo.systemUptime
                                              windowNumber:w.windowNumber
                                                   context:nil
                                               eventNumber:0
                                            trackingNumber:0
                                                  userData:NULL];
          [under mouseEntered:enter];
          Check(![[under valueForKey:@"hovered"] boolValue],
                @"peek: a top-bar button under the sidebar does not hover");
        }
      }
      // Sidebar views still get every event, and their hover works.
      Check(![c interceptEvent:MouseEvent(w, NSEventTypeMouseMoved, over)],
            @"peek: the interceptor does not consume mouse moves over the sidebar");
      // The window is never key here (tests never activate), so hover is
      // driven the way AppKit does it: tracking-area enter / exit events to
      // the row (none of which the interceptor touches).
      XNSidebarTabRow* row = TabRows(c).firstObject;
      NSRect rr = RectInWindow(row);
      auto crossing = [&](NSEventType type) {
        return [NSEvent enterExitEventWithType:type
                                      location:NSMakePoint(NSMidX(rr), NSMidY(rr))
                                 modifierFlags:0
                                     timestamp:NSProcessInfo.processInfo.systemUptime
                                  windowNumber:w.windowNumber
                                       context:nil
                                   eventNumber:0
                                trackingNumber:0
                                      userData:NULL];
      };
      Check(![c interceptEvent:crossing(NSEventTypeMouseEntered)] &&
                ![c interceptEvent:crossing(NSEventTypeMouseExited)],
            @"peek: the interceptor passes enter / exit events over the sidebar");
      [row mouseEntered:crossing(NSEventTypeMouseEntered)];
      Check(row.hovered, @"peek: a real sidebar row hovers on entry");
      [row mouseExited:crossing(NSEventTypeMouseExited)];
      Check(!row.hovered, @"peek: and unhovers on exit");
      XNBoxView.testPointerLocationInWindow =
          NSMakePoint(NSMinX(RectInWindow(c.sidebar.superview)) + 2,
                      NSMidY(RectInWindow(c.sidebar.superview)));
    }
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
    Check(c.sidebar.alphaValue == 0 && c.sidebar.clickThrough,
          @"peek: hidden sidebar fully faded and click-through");

    // Keep-open zone: 99pt either side stays, 101pt closes.
    XNBoxView.testPointerLocationInWindow =
        NSMakePoint(NSMinX(root) + 2, NSMidY(root));
    [c updatePeekFromPointer];
    Spin(0.4);
    {
      CGFloat sbRight = NSMaxX(RectInWindow(c.sidebar));
      XNBoxView.testPointerLocationInWindow =
          NSMakePoint(sbRight + 99, NSMidY(root));
      [c tickPointerWatch];
      Check(c.sidebarPeeking, @"peek: 99pt right of the sidebar keeps it open");
      XNBoxView.testPointerLocationInWindow =
          NSMakePoint(NSMinX(root) - 99, NSMidY(root));
      [c tickPointerWatch];
      Check(c.sidebarPeeking, @"peek: 99pt left of the window keeps it open");
      XNBoxView.testPointerLocationInWindow =
          NSMakePoint(NSMinX(root) - 101, NSMidY(root));
      [c tickPointerWatch];
      Spin(0.4);
      Check(!c.sidebarPeeking, @"peek: 101pt left of the window closes it");
      // A fast swipe past the left edge skips the hot strip: the exit opens it.
      XNBoxView.testPointerLocationInWindow =
          NSMakePoint(NSMinX(root) - 60, NSMidY(root));
      [c mouseExited:nil];
      Spin(0.4);
      Check(c.sidebarPeeking, @"peek: exiting past the left edge opens it");
      XNBoxView.testPointerLocationInWindow =
          NSMakePoint(sbRight + 101, NSMidY(root));
      [c tickPointerWatch];
      Spin(0.4);
      Check(!c.sidebarPeeking, @"peek: 101pt right of the sidebar closes it");
    }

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
    Spin(0.3);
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
    WaitFor(^{ return ShownWindows().size() == 2; }, 10);
    Check(ShownWindows().size() == 2, @"Cmd+N window gets its own Xenon");
    XenonWindow* other = nullptr;
    for (XenonWindow* x : ShownWindows()) {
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
      WaitFor(^{ return ShownWindows().size() == 1; }, 10);
      Spin(1);
      Check(ShownWindows().size() == 1, @"closing the second window detaches its Xenon");
    }
    Check(c.sidebar.window == w && TabRows(c).count == 1,
          @"first window still intact");
  }

  RunIconScenarios(xw);
  RunAutocompleteScenarios(xw);
  RunIncrementalScenarios();
  RunShortcutScenarios();
  RunFindBarScenarios();
  RunPermissionScenarios();
  RunSettingsScenarios();

  NSArray* crashes = NewCrashReports();
  Check(crashes.count == 0,
        [NSString stringWithFormat:@"no new crash reports (%@)",
                                   [crashes componentsJoinedByString:@", "]]);
  CheckNeverFrontmost();
  fprintf(stderr, "XENON-SELFTEST # %d assertions, %d failed\n", g_count,
          g_failures);
  fflush(stderr);
}

#pragma mark Persistence and favorites scenarios

// The Xenon windows the user sees: the shown Space of each Xenon window
// host, and windows outside hosts (private). Hidden Spaces are not counted.
std::vector<XenonWindow*> ShownWindows() {
  std::vector<XenonWindow*> out;
  for (XenonWindow* w : XenonWindow::All()) {
    XNWindowHost* host = w->model() ? [XNWindowHost hostOfModel:w->model()] : nil;
    if (!host || host.shownWindow == w) {
      out.push_back(w);
    }
  }
  return out;
}

struct Env {
  XenonWindow* xw = nullptr;
  BrowserWindowInterface* b = nullptr;
  XNBrowserWindowController* c = nil;
  XNChromiumBrowserModel* model = nil;
  TabStripModel* strip = nullptr;
  XNProfileState* state = nil;
};

bool MakeEnv(Env* env) {
  std::vector<XenonWindow*> all = ShownWindows();
  if (all.empty()) {
    Note(@"no Xenon window");
    return false;
  }
  env->xw = all.front();
  env->b = env->xw->browser();
  env->c = env->xw->controller();
  env->model = env->xw->model();
  env->strip = env->b->GetTabStripModel();
  env->state = [XNProfileState stateForProfile:env->b->GetProfile()];
  XNCommandBar.suppressDictationForTesting = YES;
  {
    // Every test window must sit on the chosen test display, never another.
    std::string name = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
        "xenon-selftest-screen");
    NSScreen* want = nil;
    for (NSScreen* s in NSScreen.screens) {
      if (!name.empty() && [s.localizedName isEqualToString:@(name.c_str())]) {
        want = s;
      }
    }
    NSWindow* ww = env->c.window;
    NSRect f = ww.frame;
    BOOL ok = want && NSPointInRect(NSMakePoint(NSMinX(f) + 1, NSMaxY(f) - 1),
                                    want.frame);
    Check(ok, [NSString stringWithFormat:@"test window %@ on the test display %s",
                                         NSStringFromRect(f), name.c_str()]);
    if (!ok) {
      Note(@"ABORT: test window not on the test display");
      return false;
    }
  }
  XNProfileState* state = env->state;
  WaitFor(^{ return (bool)state.loaded; }, 10);
  Check(state.loaded, @"Xenon profile state loaded");
  return true;
}

XNSpace* SpaceNamed(id<XNBrowserModelProtocol> model, NSString* name) {
  for (XNSpace* space in model.spaceList.spaces) {
    if ([space.name isEqualToString:name]) {
      return space;
    }
  }
  return nil;
}

NSInteger SpaceIndex(id<XNBrowserModelProtocol> model, NSString* name) {
  NSArray<XNSpace*>* spaces = model.spaceList.spaces;
  for (NSUInteger i = 0; i < spaces.count; ++i) {
    if ([spaces[i].name isEqualToString:name]) {
      return (NSInteger)i;
    }
  }
  return -1;
}

// A test page's name: its title, or (restored, not loaded yet: Chromium
// shows the URL) the <title> inside its data: URL.
NSString* PageNameOfTitle(NSString* title) {
  if ([title hasPrefix:@"data:"]) {
    NSRange open = [title rangeOfString:@"<title>"];
    NSRange close = [title rangeOfString:@"</title>"];
    if (open.location != NSNotFound && close.location != NSNotFound &&
        close.location > NSMaxRange(open)) {
      return [title substringWithRange:NSMakeRange(NSMaxRange(open),
                                                   close.location - NSMaxRange(open))];
    }
  }
  return title;
}

NSString* PageName(XNTab* tab) {
  return PageNameOfTitle(tab.title ?: @"");
}

// "P1*,U1" (pinned marked with *), space tab order.
NSString* SpaceSummary(XNSpace* space) {
  NSMutableArray* parts = [NSMutableArray array];
  for (XNTab* tab in space.tabs) {
    [parts addObject:[NSString stringWithFormat:@"%@%@", PageName(tab),
                                                tab.pinned ? @"*" : @""]];
  }
  return [parts componentsJoinedByString:@","];
}

// A second, real profile next to the window's (created on first use, same
// user data dir): favorites are per profile, so its state starts empty and is
// saved in its own directory.
Profile* SecondProfile(Env& e) {
  base::ScopedAllowBlockingForTesting allow;
  base::FilePath dir =
      e.b->GetProfile()->GetPath().DirName().Append(FILE_PATH_LITERAL("Profile 2"));
  return g_browser_process->profile_manager()->GetProfile(dir);
}

NSString* FavoriteSummary(id<XNBrowserModelProtocol> model) {
  NSMutableArray* parts = [NSMutableArray array];
  for (XNTab* tab in model.store.favorites) {
    [parts addObject:tab.homeTitle ?: tab.title ?: @""];
  }
  return [parts componentsJoinedByString:@","];
}

// Moves |tab| below every other row of its Space.
void MoveToEnd(id<XNBrowserModelProtocol> model, XNTab* tab) {
  NSArray<XNTab*>* tabs = model.store.space.tabs;
  const NSUInteger at = [tabs indexOfObjectIdenticalTo:tab];
  if (at != NSNotFound && at + 1 < tabs.count) {
    [model moveTabAtIndex:(NSInteger)at toIndex:(NSInteger)tabs.count - 1];
    Spin(0.1);
  }
}

// Opens a titled test page in a new tab of the current space; waits for it.
// A new tab opens on top of the unpinned section (checked here); it is then
// moved to the end, so scenarios list their pages in the order they open them.
XNTab* OpenPage(Env& e, NSString* title, NSString* color) {
  XNTab* tab = [e.model addNewTabWithURL:PageURL(title, color)];
  TabStripModel* strip = e.strip;
  std::string want = base::SysNSStringToUTF8(title);
  WaitFor(^{ return ActiveTitle(strip) == want && ActiveDoneLoading(strip); }, 10);
  Spin(0.2);
  XNSpace* space = e.model.store.space;
  const NSUInteger at = [space.tabs indexOfObjectIdenticalTo:tab];
  if (tab && (NSInteger)at != space.pinnedCount) {
    Check(false, [NSString stringWithFormat:@"new tab %@ opens on top of the unpinned tabs (row %lu)",
                                            title, (unsigned long)at]);
  }
  MoveToEnd(e.model, tab);
  return tab;
}

void PinTab(Env& e, XNTab* tab) {
  NSUInteger i = [e.model.store.space.tabs indexOfObjectIdenticalTo:tab];
  if (i != NSNotFound && !tab.pinned) {
    [e.model togglePinAtIndex:(NSInteger)i];
  }
  Spin(0.1);
}

XNTab* TabTitled(XNSpace* space, NSString* title) {
  for (XNTab* tab in space.tabs) {
    if ([PageName(tab) isEqualToString:title]) {
      return tab;
    }
  }
  return nil;
}

NSArray<XNSelectableBoxView*>* FavoriteTiles(XNBrowserWindowController* c) {
  NSArray* tiles = ViewsOfClass(c.sidebar, NSClassFromString(@"XNFavoriteTile"));
  return [tiles sortedArrayUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    NSPoint pa = CenterInWindow(a), pb = CenterInWindow(b);
    if (std::fabs(pa.y - pb.y) > 4) {
      return pa.y > pb.y ? NSOrderedAscending : NSOrderedDescending;
    }
    return pa.x < pb.x ? NSOrderedAscending : NSOrderedDescending;
  }];
}

void PerformMenuItem(NSMenu* menu, NSString* title) {
  NSInteger index = [menu indexOfItemWithTitle:title];
  Check(index >= 0 && [menu itemAtIndex:index].enabled,
        [NSString stringWithFormat:@"menu item \"%@\" present and enabled", title]);
  if (index >= 0) {
    [menu performActionForItemAtIndex:index];
  }
  Spin(0.3);
}

// Back to one Home space, no favorites / archive, a single tab. Other Spaces
// (other profiles) of earlier scenarios are deleted.
void ResetXenon(Env& e) {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  if (group && group.shownWindow != e.xw) {
    [group showSpaceNow:e.model.spaceID];
    WaitFor(^{ return !group.swapping; }, 5);
  }
  const NSInteger own = e.model.spaceID;
  for (XNStoredSpace* space in [registry.spaces copy]) {
    if (own && space.identifier != own) {
      [registry removeSpace:space.identifier];
    }
  }
  if (own) {
    WaitFor(^{ return registry.spaces.count == 1 && group.memberWindows.count == 1; }, 15);
  }
  [e.model renameSpace:e.model.store.space to:@"Home"];
  [e.state resetForTesting];
  while (e.strip->count() > 1) {
    e.strip->CloseWebContentsAt(e.strip->count() - 1, TabCloseTypes::CLOSE_NONE);
  }
  Spin(0.3);
}

void Drag(XNBrowserWindowController* c, NSPoint from, NSPoint to,
          bool (^whileDragging)(void), NSString* name) {
  NSWindow* w = c.window;
  Send(c, MouseEvent(w, NSEventTypeLeftMouseDown, from));
  for (int i = 1; i <= 10; ++i) {
    CGFloat f = i / 10.0;
    Send(c, MouseEvent(w, NSEventTypeLeftMouseDragged,
                       NSMakePoint(from.x + (to.x - from.x) * f,
                                   from.y + (to.y - from.y) * f)));
    Spin(0.02);
  }
  Spin(0.15);
  if (whileDragging) {
    Check(whileDragging(), name);
  }
  Send(c, MouseEvent(w, NSEventTypeLeftMouseUp, to));
  Spin(0.6);
}

// Rows of |space| except New Tab pages (startup / empty-space pages are not
// saved).
NSString* SavedSummary(XNSpace* space) {
  NSMutableArray* parts = [NSMutableArray array];
  for (XNTab* tab in space.tabs) {
    if (!tab.isNewTabPage) {
      [parts addObject:[NSString stringWithFormat:@"%@%@", PageName(tab),
                                                  tab.pinned ? @"*" : @""]];
    }
  }
  return [parts componentsJoinedByString:@","];
}

std::vector<content::WebContents*> StripContents(TabStripModel* strip) {
  std::vector<content::WebContents*> out;
  for (int i = 0; i < strip->count(); ++i) {
    out.push_back(strip->GetWebContentsAt(i));
  }
  return out;
}

// WebContents of |strip| on |url| (visible URL).
int ContentsOnURL(TabStripModel* strip, NSString* url) {
  int n = 0;
  for (int i = 0; i < strip->count(); ++i) {
    n += url.length &&
         [base::SysUTF8ToNSString(strip->GetWebContentsAt(i)->GetVisibleURL().spec())
             isEqualToString:url];
  }
  return n;
}

bool IsBlankTab(content::WebContents* contents) {
  const GURL& url = contents->GetVisibleURL();
  return url.is_empty() || url.IsAboutBlank() ||
         (url.SchemeIs("chrome") &&
          (url.host() == "newtab" || url.host() == "new-tab-page"));
}

XNSidebarTabRow* RowTitled(XNBrowserWindowController* c, NSString* title) {
  for (XNSidebarTabRow* row in TabRows(c)) {
    if ([PageName(row.tab) isEqualToString:title]) {
      return row;
    }
  }
  return nil;
}

NSDictionary* StateJSON(Env& e) {
  [e.state flush];
  Spin(1.5);
  NSString* path = base::SysUTF8ToNSString(
      e.b->GetProfile()->GetPath().Append("Xenon State").value());
  NSData* data = [NSData dataWithContentsOfFile:path];
  id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]
                 : nil;
  return [json isKindOfClass:NSDictionary.class] ? json : nil;
}

NSArray<NSString*>* JSONTitles(NSDictionary* json, NSString* key) {
  NSMutableArray* titles = [NSMutableArray array];
  for (NSDictionary* item in json[key]) {
    [titles addObject:PageNameOfTitle(item[@"title"] ?: @"")];
  }
  return titles;
}

// Run 1: Home (P1 pinned, U1, U2, U3, pinned collapsed), Work (W2 pinned,
// W1), two favorites (F2 in a folder), W3 archived, Work / W1 current; then
// quit (IDC_EXIT). Chromium's startup setting is "Continue where you left
// off": its session restore must not bring anything back (Xenon owns normal
// windows' tabs).
// Incremental model updates must equal a full rebuild; the favicon cache is
// bounded and keyed by host.
void RunIncrementalScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: incremental model updates");
  ResetXenon(e);
  XNChromiumBrowserModel* model = e.model;
  TabStripModel* strip = e.strip;
  __block int verified = 0;
  __block int mismatches = 0;
  auto Verify = ^(NSString* label) {
    // Let the coalesced per-tab updates land first (Chromium itself delays
    // title / loading notifications by up to 200 ms).
    Spin(0.5);
    // Settle: no tab may be mid-navigation, or its title is legitimately
    // ahead of its notification.
    WaitFor(^{
      for (int i = 0; i < strip->count(); ++i) {
        if (strip->GetWebContentsAt(i)->IsLoading()) return false;
      }
      return true;
    }, 5);
    Spin(0.4);
    NSString* diff = [model testIncrementalMatchesFullRebuild];
    if (diff) {
      // A load that starts after the settle (a tab's own script, a slow
      // machine) is only reported after Chromium's notification delay: look
      // again before calling it a mismatch.
      WaitFor(^{
        for (int i = 0; i < strip->count(); ++i) {
          if (strip->GetWebContentsAt(i)->IsLoading()) return false;
        }
        return true;
      }, 10);
      Spin(0.6);
      diff = [model testIncrementalMatchesFullRebuild];
    }
    ++verified;
    if (diff) {
      ++mismatches;
      Check(false, [NSString stringWithFormat:@"incremental == full rebuild after %@: %@",
                                              label, diff]);
    }
  };

  // Plain inserts only touch the new tab.
  const NSUInteger full0 = model.fullRebuildCount;
  const NSUInteger refreshed0 = model.tabsRefreshedCount;
  const NSUInteger incr0 = model.incrementalUpdateCount;
  const NSUInteger pages0 = model.pageUpdateCount;
  for (int i = 0; i < 24; ++i) {
    [model addNewTabWithURL:PageURL([NSString stringWithFormat:@"Inc%d", i], @"white")];
    Spin(0.05);
  }
  WaitFor(^{
    for (int i = 0; i < strip->count(); ++i) {
      if (strip->GetWebContentsAt(i)->IsLoading()) return false;
    }
    return true;
  }, 20);
  Verify(@"24 inserts");
  Check(model.pageUpdateCount > pages0, @"page updates bypass structural rebuilds");
  const NSUInteger refreshed = model.tabsRefreshedCount - refreshed0;
  Check(model.incrementalUpdateCount > incr0 && model.fullRebuildCount - full0 <= 2,
        [NSString stringWithFormat:@"24 inserts: incremental updates (%lu), few full rebuilds (%lu)",
                                   (unsigned long)(model.incrementalUpdateCount - incr0),
                                   (unsigned long)(model.fullRebuildCount - full0)]);
  Check(refreshed < 24 * 12,
        [NSString stringWithFormat:@"24 inserts: only changed tabs re-read (%lu tab refreshes; "
                                   @"a full rebuild per insert would be ~%d)",
                                   (unsigned long)refreshed, 24 * 25 / 2]);

  // Random operations, compared with a full rebuild.
  __block uint32_t seed = 0x1234567;
  auto Rand = ^(uint32_t n) {
    seed = seed * 1664525u + 1013904223u;
    return (seed >> 8) % n;
  };
  int named = 100;
  for (int step = 0; step < 90; ++step) {
    XNSpace* space = model.store.space;
    const NSInteger count = (NSInteger)space.tabs.count;
    const uint32_t op = Rand(12);
    NSString* label = [NSString stringWithFormat:@"op %d/%u", step, op];
    switch (op) {
      case 0:
      case 1:
        [model addNewTabWithURL:PageURL([NSString stringWithFormat:@"R%d", named++], @"white")];
        break;
      case 2:
        if (count > 2) [model closeTabAtIndex:(NSInteger)Rand((uint32_t)count)];
        break;
      case 3:
        if (count > 1) [model togglePinAtIndex:(NSInteger)Rand((uint32_t)count)];
        break;
      case 4:
        if (count > 2) {
          [model moveTabAtIndex:(NSInteger)Rand((uint32_t)count)
                        toIndex:(NSInteger)Rand((uint32_t)count)];
        }
        break;
      case 5:
        [model navigateActiveTabTo:PageURL([NSString stringWithFormat:@"N%d", named++], @"pink")];
        break;
      case 6:
        if (count > 0) [model selectTabAtIndex:(NSInteger)Rand((uint32_t)count)];
        break;
      case 7:
        // Another Space is another profile and window (spaces-* phases);
        // this model's rows stay in its own Space: pin the last tab.
        if (count > 1) [model togglePinAtIndex:(NSInteger)(count - 1)];
        break;
      case 8:
        if (count > 1) [model duplicateTabAtIndex:(NSInteger)Rand((uint32_t)count)];
        break;
      case 9:
        // Straight through Chromium's tab strip, bypassing the model's
        // commands: close one.
        if (strip->count() > 3) {
          strip->CloseWebContentsAt((int)Rand((uint32_t)strip->count()),
                                    TabCloseTypes::CLOSE_NONE);
        }
        break;
      case 10:
        // Chromium-side move.
        if (strip->count() > 3) {
          strip->MoveWebContentsAt((int)Rand((uint32_t)strip->count()),
                                   (int)Rand((uint32_t)strip->count()), false);
        }
        break;
      case 11:
        [model toggleBookmarkOnActiveTab];
        break;
    }
    if (step % 3 == 2) {
      Verify(label);
    }
  }
  Verify(@"the random sequence");
  Check(mismatches == 0 && verified >= 30,
        [NSString stringWithFormat:@"incremental == full rebuild at %d checkpoints (%d mismatches)",
                                   verified, mismatches]);
  // Sidebar rows still agree with the model.
  {
    NSInteger rows = (NSInteger)TabRows(e.c).count;
    Check(rows > 0 && rows <= (NSInteger)model.store.space.tabs.count,
          [NSString stringWithFormat:@"sidebar shows rows of the current space (%ld)", (long)rows]);
  }
  ResetXenon(e);
  Verify(@"reset");

  // Coalesced reloads: tab adds in one run-loop pass reload the window,
  // sidebar and toolbar once (not once per add).
  {
    [XNBrowserWindowController flushAllPendingReloads];
    Spin(0.3);
    const NSUInteger flushes0 = e.c.reloadFlushCount;
    const NSUInteger extReloads0 = e.c.toolbar.extensionReloadCount;
    const NSInteger rows0 = (NSInteger)e.c.sidebar.tabListTable.numberOfRows;
    for (int i = 0; i < 20; ++i) {
      [model addNewTabWithURL:PageURL([NSString stringWithFormat:@"Co%d", i], @"white")];
    }
    Check(e.c.reloadPending,
          @"coalesce: 20 Chromium tab adds leave one reload pending");
    [e.c flushPendingReload];
    Check(e.c.reloadFlushCount - flushes0 == 1 && !e.c.reloadPending,
          [NSString stringWithFormat:@"coalesce: 20 tab adds in one pass = 1 reload (%lu)",
                                     (unsigned long)(e.c.reloadFlushCount - flushes0)]);
    Check((NSInteger)e.c.sidebar.tabListTable.numberOfRows >= rows0 + 20,
          @"coalesce: the one reload shows all 20 new tabs");
    Check(e.c.toolbar.extensionReloadCount == extReloads0,
          @"coalesce: extension buttons are not rebuilt by tab adds");
    WaitFor(^{
      for (int i = 0; i < strip->count(); ++i) {
        if (strip->GetWebContentsAt(i)->IsLoading()) return false;
      }
      return true;
    }, 20);
    Verify(@"20 coalesced adds");
    ResetXenon(e);
    Verify(@"reset after coalesced adds");
  }

  // Favicon cache: bounded, keyed by host.
  {
    NSImage* image = [NSImage imageWithSize:NSMakeSize(16, 16)
                                    flipped:NO
                             drawingHandler:^BOOL(NSRect r) {
                               return YES;
                             }];
    [model testStoreFavicon:image forPageURL:@"https://same.example/a"];
    Check([model testCachedFaviconForPageURL:@"https://same.example/b/c?x=1"] == image,
          @"favicon cache: another page of the same host hits (host key)");
    Check([model testCachedFaviconForPageURL:@"https://other.example/a"] == nil,
          @"favicon cache: another host misses");
    for (int i = 0; i < 3000; ++i) {
      [model testStoreFavicon:image
                   forPageURL:[NSString stringWithFormat:@"https://same.example/page/%d", i]];
    }
    Check([model testCachedFaviconForPageURL:@"https://same.example/zzz"] == image,
          @"favicon cache: 3000 pages of one host are one entry");
    const int kHosts = 4000;
    for (int i = 0; i < kHosts; ++i) {
      [model testStoreFavicon:image
                   forPageURL:[NSString stringWithFormat:@"https://h%d.example/", i]];
    }
    int hits = 0;
    for (int i = 0; i < kHosts; ++i) {
      hits += [model testCachedFaviconForPageURL:
                         [NSString stringWithFormat:@"https://h%d.example/x", i]] != nil;
    }
    Check(hits == 500,
          [NSString stringWithFormat:@"favicon cache: bounded (%d of %d hosts kept, limit 500)",
                                     hits, kHosts]);
    Check([model testCachedFaviconForPageURL:@"https://h3999.example/"] == image,
          @"favicon cache: the newest entry is kept");
  }
}

// Chromium's profile picker never appears under Xenon (Spaces are profiles).
// No Helium onboarding (chrome://setup) anywhere: no tab of any window shows
// it, and every loaded profile (the startup one and each Space's) reads the
// Xenon defaults: onboarding completed, services consented, current services
// schema accepted (xenon::xprefs::OverrideHeliumOnboardingDefaults).
void CheckNoOnboarding(NSString* label) {
  int setupTabs = 0;
  for (BrowserWindowInterface* bw : GetAllBrowserWindowInterfaces()) {
    TabStripModel* strip = bw->GetTabStripModel();
    for (int i = 0; strip && i < strip->count(); ++i) {
      content::WebContents* wc = strip->GetWebContentsAt(i);
      const GURL url = wc ? wc->GetVisibleURL() : GURL();
      if (url.SchemeIs("chrome") && url.host() == "setup") {
        ++setupTabs;
      }
    }
  }
  Check(setupTabs == 0,
        [NSString stringWithFormat:@"%@: no onboarding (chrome://setup) tab (%d found)",
                                   label, setupTabs]);
  for (Profile* p : g_browser_process->profile_manager()->GetLoadedProfiles()) {
    if (p->IsOffTheRecord() || p->IsGuestSession() || p->IsSystemProfile()) {
      continue;
    }
    PrefService* pr = p->GetPrefs();
    NSString* name = base::SysUTF8ToNSString(p->GetBaseName().AsUTF8Unsafe());
    Check(pr->GetBoolean(prefs::kHeliumDidOnboarding) &&
              pr->GetBoolean(prefs::kHeliumServicesConsented) &&
              !helium::ShouldShowSchemaNotification(*pr),
          [NSString stringWithFormat:@"%@: profile %@ needs no onboarding (done %d, "
                                     @"consent %d, schema %d)",
                                     label, name,
                                     pr->GetBoolean(prefs::kHeliumDidOnboarding),
                                     pr->GetBoolean(prefs::kHeliumServicesConsented),
                                     pr->GetInteger(prefs::kHeliumSchemaVersion)]);
  }
}

// Chromium's profile pages are never shown (picker, profile customization,
// settings People / Manage profile), and Chromium's theme colour follows the
// shown Space's main colour.
SkColor SkFromNS(NSColor* c) {
  c = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  auto b = [](CGFloat v) { return static_cast<int>(std::lround(v * 255)); };
  return SkColorSetRGB(b(c.redComponent), b(c.greenComponent), b(c.blueComponent));
}

void CheckProfilePagesAndTheme(Env& e) {
  for (NSString* url in @[ @"chrome://profile-picker/", @"chrome://profile-customization/",
                           @"chrome://settings/manageProfile", @"chrome://settings/people" ]) {
    [e.model navigateActiveTabTo:url];
    Spin(0.4);
    content::WebContents* wc = e.strip->GetActiveWebContents();
    const GURL shown = wc ? wc->GetLastCommittedURL() : GURL();
    const GURL visible = wc ? wc->GetVisibleURL() : GURL();
    const bool blocked =
        shown.path() != "/manageProfile" && shown.path() != "/people" &&
        shown.host() != "profile-picker" && shown.host() != "profile-customization";
    Check(blocked, [NSString stringWithFormat:@"profile pages: %@ does not load (at %s / %s)", url,
                                              shown.spec().c_str(), visible.spec().c_str()]);
  }
  XNSpace* space = e.model.store.space;
  NSArray<NSColor*>* before = space.backgroundPoints;
  NSColor* red = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
  ThemeService* theme = ThemeServiceFactory::GetForProfile(e.b->GetProfile()->GetOriginalProfile());
  [e.model setBackgroundPoints:@[ red ]
                     patternID:space.patternID
                patternOpacity:space.patternOpacity
                      forSpace:space];
  WaitFor(^{ return theme->GetUserColor() == SK_ColorRED; }, 5);
  Check(theme->GetUserColor() == SK_ColorRED, @"theme: the Space's main colour is Chromium's theme colour");
  [e.model setBackgroundPoints:before
                     patternID:space.patternID
                patternOpacity:space.patternOpacity
                      forSpace:space];
  const SkColor back = SkFromNS(before.firstObject);
  WaitFor(^{ return theme->GetUserColor() == back; }, 5);
  Check(theme->GetUserColor() == back, @"theme: restoring the colour restores the theme colour");
}

// Settings > Profiles > a "Your Data and Settings" row: the window shows that
// profile's Space and the page opens as a tab there (not in a stray window).
// Every row, for both profiles, from another Space and from the shown one,
// and a second click on the same row (the page is already open).
void CheckOpenProfileSetting(Env& e, NSString* spaceName) {
  XNStoredSpace* target = RegisteredSpaceNamed(spaceName);
  Check(target != nil, @"profile row: target Space exists");
  if (!target) {
    return;
  }
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  const size_t windowsBefore = GetAllBrowserWindowInterfaces().size();
  const std::string dir = base::SysNSStringToUTF8(target.profileDir);
  auto tabsOfProfile = [&dir]() {
    int n = 0;
    for (BrowserWindowInterface* bw : GetAllBrowserWindowInterfaces()) {
      if (bw->GetProfile()->GetBaseName().AsUTF8Unsafe() == dir) {
        n += bw->GetTabStripModel()->count();
      }
    }
    return n;
  };
  auto shownIs = ^bool {
    XNSpace* shown = group.shownWindow ? group.shownWindow->model().space : nil;
    return [shown.name isEqualToString:spaceName] && !group.swapping;
  };
  auto activeURL = ^std::string {
    BrowserWindowInterface* b = group.shownWindow ? group.shownWindow->browser() : nullptr;
    content::WebContents* wc = b ? b->GetTabStripModel()->GetActiveWebContents() : nullptr;
    return wc ? std::string(wc->GetVisibleURL().spec()) : std::string();
  };
  // The real path: Settings > Profiles, select the profile, click the row.
  XNSettingsWindowController* ns = [XNSettingsWindowController sharedController];
  [ns showForModel:e.model section:XNSettingsSectionProfiles relativeToWindow:e.c.window];
  XNProfilesPane* pp = (XNProfilesPane*)ns.currentPane;
  Check([pp isKindOfClass:XNProfilesPane.class] && pp.dataRows.count == 4, @"profile row: Profiles pane shows 4 rows");
  [pp selectProfileWithID:target.profileDir];
  WaitFor(^{ return !pp.loadingSettings && pp.shownSettings != nil && pp.dataRows.firstObject.enabled; }, 15);
  Check(pp.dataRows.firstObject.enabled, @"profile row: rows enabled for the selected profile");
  NSArray<NSString*>* want = @[ @"chrome://settings/privacy", @"chrome://password-manager",
                                @"chrome://settings/content/notifications",
                                @"chrome://settings/clearBrowserData" ];
  for (NSUInteger row = 0; row < 4 && pp.dataRows.count == 4; ++row) {
    for (int click = 0; click < 2; ++click) {  // The second: the page is already open.
      const int tabsBefore = tabsOfProfile();
      const std::string wantURL = base::SysNSStringToUTF8(want[row]);
      [pp.dataRows[row] performClick:nil];
      WaitFor(^{ return shownIs() && activeURL().find(wantURL) == 0; }, 15);
      Spin(0.4);
      const std::string url = activeURL();
      NSString* label = [NSString stringWithFormat:@"profile row %@ row %lu click %d", spaceName,
                                                   (unsigned long)row, click + 1];
      Check(shownIs() && url.find(wantURL) == 0,
            [NSString stringWithFormat:@"%@: shows %@ at %s (wanted %s)", label, spaceName,
                                       url.c_str(), wantURL.c_str()]);
      Check(tabsOfProfile() == tabsBefore + (click == 0 ? 1 : 0),
            [NSString stringWithFormat:@"%@: tabs %d -> %d", label, tabsBefore, tabsOfProfile()]);
    }
    // Leave the Space as it was: close the tab the row opened.
    BrowserWindowInterface* b = group.shownWindow ? group.shownWindow->browser() : nullptr;
    if (b && b->GetTabStripModel()->count() > 1) {
      b->GetTabStripModel()->CloseWebContentsAt(b->GetTabStripModel()->active_index(),
                                                TabCloseTypes::CLOSE_NONE);
      Spin(0.3);
    }
  }
  Check(GetAllBrowserWindowInterfaces().size() == windowsBefore,
        @"profile row: no extra Chromium window");
}

// Needs 2+ profiles (call it after a Space made a second one): startup would
// have shown the picker; none of the entry points opens it; the profile menu,
// avatar menu, add/manage/guest commands are gone or disabled.
void CheckNoProfilePicker(Env& e) {
  size_t n = g_browser_process->profile_manager()->GetNumberOfProfiles();
  Check(n >= 2, [NSString stringWithFormat:@"picker: %zu profiles present", n]);
  PrefService* local = g_browser_process->local_state();
  local->SetBoolean(prefs::kBrowserShowProfilePickerOnStartup, true);
  Check(ProfilePicker::GetStartupMode() == StartupProfileMode::kBrowserWindow,
        @"picker: startup with 2+ profiles and 'ask on startup' opens a window");
  local->SetInteger(prefs::kBrowserProfilePickerAvailabilityOnStartup, 2);
  Check(ProfilePicker::GetStartupMode() == StartupProfileMode::kBrowserWindow,
        @"picker: startup stays a window even when policy forces the picker");
  local->ClearPref(prefs::kBrowserProfilePickerAvailabilityOnStartup);
  local->ClearPref(prefs::kBrowserShowProfilePickerOnStartup);
  using EP = ProfilePicker::EntryPoint;
  for (EP ep : {EP::kOnStartup, EP::kProfileMenuManageProfiles,
                EP::kProfileMenuAddNewProfile,
                EP::kOpenNewWindowAfterProfileDeletion, EP::kProfileLocked,
                EP::kNewSessionOnExistingProcess,
                EP::kAppMenuProfileSubMenuManageProfiles,
                EP::kAppMenuProfileSubMenuAddNewProfile}) {
    ProfilePicker::Show(ProfilePicker::Params::FromEntryPoint(ep));
    Spin(0.05);
    Check(!ProfilePicker::IsOpen(),
          [NSString stringWithFormat:@"picker: entry point %d does not open it",
                                     static_cast<int>(ep)]);
  }
  // The background-mode entry has its own constructor (FromEntryPoint()
  // CHECK-fails for it).
  ProfilePicker::Show(ProfilePicker::Params::ForBackgroundManager(GURL()));
  Spin(0.05);
  Check(!ProfilePicker::IsOpen(), @"picker: the background-mode entry does not open it");
  for (int cmd : {IDC_SHOW_AVATAR_MENU, IDC_ADD_NEW_PROFILE,
                  IDC_MANAGE_CHROME_PROFILES, IDC_OPEN_GUEST_PROFILE}) {
    Check(!chrome::IsCommandEnabled(e.b, cmd),
          [NSString stringWithFormat:@"picker: command %d is disabled", cmd]);
  }
  chrome::ExecuteCommand(e.b, IDC_SHOW_AVATAR_MENU);  // Cmd+Shift+M
  chrome::ExecuteCommand(e.b, IDC_MANAGE_CHROME_PROFILES);
  Spin(0.1);
  Check(!ProfilePicker::IsOpen(), @"picker: Cmd+Shift+M / Manage do nothing");
  Check([NSApp.mainMenu itemWithTag:IDC_PROFILE_MAIN_MENU] == nil,
        @"picker: no Profiles menu in the menu bar");
}

NSButton* ImportSheetButton(NSWindow* sheet, NSString* label) {
  for (NSButton* b in ViewsOfClass(sheet.contentView, NSButton.class))
    if ([b.accessibilityLabel isEqual:label] && !b.hiddenOrHasHiddenAncestor) return b;
  return nil;
}
bool PressImportButton(NSWindow* sheet, NSString* label) {
  NSButton* b = ImportSheetButton(sheet, label);
  return b && b.enabled && [b accessibilityPerformPress];
}
// The import steps inside the welcome pane, or nil.
NSView* EmbeddedImportSteps(NSView* page) {
  return ViewsOfClass(page, NSClassFromString(@"XNImportEmbeddedView")).firstObject;
}
XNWelcomeAction* EmbeddedImportButton(NSView* page, NSString* label) {
  for (NSView* b in ViewsOfClass(EmbeddedImportSteps(page), NSClassFromString(@"XNWelcomeNavigationButton")))
    if ([b.accessibilityLabel isEqual:label] && !b.hiddenOrHasHiddenAncestor) return (XNWelcomeAction*)b;
  return nil;
}
bool PressEmbedded(NSView* page, NSString* label) {
  XNWelcomeAction* b = EmbeddedImportButton(page, label);
  bool pressed = b && b.enabled && [b accessibilityPerformPress];
  Spin(0.4);  // The button finishes its press before it takes another.
  return pressed;
}
// Esc, Return or Cmd+W as the welcome window receives them. |spin| 0: nothing
// asynchronous (an import finishing) can happen before the next statement.
void WelcomeKey(NSWindow* pane, NSString* key, unsigned short code, NSEventModifierFlags flags = 0,
                double spin = 0.4) {
  [pane performKeyEquivalent:[NSEvent keyEventWithType:NSEventTypeKeyDown
                                              location:NSZeroPoint
                                         modifierFlags:flags
                                             timestamp:0
                                          windowNumber:pane.windowNumber
                                               context:nil
                                            characters:key
                           charactersIgnoringModifiers:key
                                             isARepeat:NO
                                               keyCode:code]];
  if (spin > 0) Spin(spin);
}
// The welcome window itself (over grey: the glass has only its own window here).
void SnapshotWelcomeImport(NSWindow* pane, NSString* name) {
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/Xenon/ImportSelftest"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  for (NSString* mode in @[@"light", @"dark"]) {
    pane.appearance = [NSAppearance appearanceNamed:[mode isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    Spin(0.45);
    CGImageRef shot = XNTestImage(@[pane]);
    Check(shot != nullptr, [NSString stringWithFormat:@"welcome import capture %@ %@", name, mode]);
    if (!shot) continue;
    NSSize size = pane.frame.size;
    NSImage* out = [[NSImage alloc] initWithSize:size];
    [out lockFocus];
    [([mode isEqual:@"dark"] ? [NSColor colorWithWhite:0.12 alpha:1] : [NSColor colorWithWhite:0.80 alpha:1]) setFill];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    [[[NSImage alloc] initWithCGImage:shot size:size] drawInRect:NSMakeRect(0, 0, size.width, size.height)];
    [out unlockFocus];
    CGImageRelease(shot);
    NSBitmapImageRep* png = [[NSBitmapImageRep alloc] initWithData:out.TIFFRepresentation];
    [[png representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[dir stringByAppendingFormat:@"/welcome-%@-%@.png", name, mode] atomically:YES];
  }
  pane.appearance = nil;
}

// Renders the sheet's content offscreen over a plain backdrop (vibrancy does
// not render in a cached display) and writes a PNG.
void SnapshotImportSheet(NSWindow* sheet, NSWindow* parent, NSString* name) {
  NSString* dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/Xenon/ImportSelftest"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  for (NSString* mode in @[@"light", @"dark"]) {
    NSAppearance* appearance = [NSAppearance appearanceNamed:[mode isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    sheet.appearance = appearance;
    Spin(0.35);
    NSView* view = sheet.contentView;
    [view layoutSubtreeIfNeeded];
    NSBitmapImageRep* rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSImage* out = [[NSImage alloc] initWithSize:NSMakeSize(680, 580)];
    [out lockFocus];
    [([mode isEqual:@"dark"] ? [NSColor colorWithWhite:0.12 alpha:1] : [NSColor colorWithWhite:0.80 alpha:1]) setFill];
    NSRectFill(NSMakeRect(0, 0, 680, 580));
    NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(20, 20, 640, 540) xRadius:16 yRadius:16];
    [NSGraphicsContext saveGraphicsState];
    [clip addClip];
    [([mode isEqual:@"dark"] ? [NSColor colorWithWhite:0.20 alpha:1] : [NSColor colorWithWhite:0.96 alpha:1]) setFill];
    NSRectFill(NSMakeRect(20, 20, 640, 540));
    [rep drawInRect:NSMakeRect(20, 20, 640, 540)];
    [NSGraphicsContext restoreGraphicsState];
    [out unlockFocus];
    NSBitmapImageRep* png = [[NSBitmapImageRep alloc] initWithData:out.TIFFRepresentation];
    [[png representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[dir stringByAppendingFormat:@"/%@-%@.png", name, mode] atomically:YES];
  }
}

XenonWindow* OpenSecondWindow(Env& e, const std::vector<XenonWindow*>& existing);

void RunBrowserImport() {
  Env e;
  if (!MakeEnv(&e)) return;
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  NSUInteger before = registry.spaces.count;
  NSArray* favorites = @[@{@"title":@"Inbox", @"url":@"https://example.test/"}];
  NSMutableArray* plans = [NSMutableArray array];
  for (NSString* name in @[@"Personal", @"Office"]) {
    XNImportSpace* plan = [XNImportSpace new];
    plan.name = name;
    plan.icon = @"🌳";
    plan.colors = @[@"#558833"];
    [plan.favorites addObjectsFromArray:favorites];
    [plan.folders addObject:@{@"name":@"Projects", @"id":@"folder"}];
    [plan.pins addObject:@{@"title":@"Work", @"url":@"https://example.test/work", @"parent":@"folder"}];
    [plan.tabs addObjectsFromArray:favorites];
    [plan.archive addObject:@{@"title":@"Old", @"url":@"https://example.test/old", @"date":NSDate.date}];
    [plan.extensions addObject:@"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"];
    [plan.history addObject:@{@"title":@"Visit", @"url":@"https://example.test/visit", @"date":NSDate.date, @"count":@2}];
    if (!plans.count)
      [plan.rules addObject:@{@"pattern":@"example.test", @"exact":@NO}];
    // One engine every profile has, one Xenon does not include.
    if (!plans.count) {
      plan.searchKeyword = @"bing.com";
      plan.searchName = @"Bing";
    } else {
      plan.searchName = @"Example Search";
    }
    [plans addObject:plan];
  }
  NSWindow* window = e.c.window;
  __block bool accepted = false;
  NSMenu* application = [NSApp.mainMenu itemAtIndex:0].submenu;
  xenon::InstallChromiumSettingsMenuItem();
  NSString* importTitle = @"Import from Another Browser…";
  NSMenuItem* command = [application itemWithTitle:importTitle];
  NSUInteger importCount = 0;
  for (NSMenuItem* item in application.itemArray) {
    if (item.tag == IDC_IMPORT_SETTINGS || [item.title isEqual:importTitle] || [item.title isEqual:@"Import…"])
      ++importCount;
  }
  Check(command && command.tag == IDC_IMPORT_SETTINGS && importCount == 1 && command.target,
        @"Xenon menu has one Import from Another Browser… command");
  auto checkSignInNotice = ^(NSView* root, bool needsText) {
    bool disclosed = !needsText;
    for (NSTextField* field in ViewsOfClass(root, NSTextField.class)) {
      if ([field.stringValue containsString:@"won’t import or save passwords"] &&
          [field.stringValue containsString:@"Helium"] &&
          [field.stringValue containsString:@"Chromium’s built-in password saving"] &&
          [field.stringValue containsString:@"third-party password manager"] &&
          [field.stringValue containsString:@"sign in again"])
        disclosed = true;
    }
    Check(disclosed, @"import warns that passwords are not saved and sites need a new sign-in");
    for (NSButton* button in ViewsOfClass(root, NSButton.class)) {
      if ([button.title localizedCaseInsensitiveContainsString:@"password"] ||
          [button.title localizedCaseInsensitiveContainsString:@"CSV"]) {
        Check(false, @"import must not offer to read a password file");
        return;
      }
    }
    Check(root != nil, @"no password import option");
  };
  if (command) [NSApp sendAction:command.action to:command.target from:command];
  Check(WaitFor(^{ return window.attachedSheet != nil; }, 2), @"import source sheet opens");
  checkSignInNotice(window.attachedSheet.contentView, false);
  XNImportSheetShowStepForTesting(window.attachedSheet, @"include");
  Spin(0.3);
  {
    NSControl* cookieOption = nil;
    for (NSSwitch* option in ViewsOfClass(window.attachedSheet.contentView, NSSwitch.class))
      if ([option.accessibilityLabel isEqual:@"Stay signed in"]) cookieOption = option;
    Check(cookieOption && [(NSSwitch*)cookieOption state] == NSControlStateValueOff,
          @"cookie import is offered and off until chosen");
    SnapshotImportSheet(window.attachedSheet, window, @"2-include");
    XNImportSheetShowStepForTesting(window.attachedSheet, @"reading");
    Spin(0.3);
    SnapshotImportSheet(window.attachedSheet, window, @"3-reading");
    XNImportSheetShowStepForTesting(window.attachedSheet, @"choose");
    Spin(0.3);
    SnapshotImportSheet(window.attachedSheet, window, @"1-choose");
  }
  Check(PressImportButton(window.attachedSheet, @"Cancel"), @"source sheet has Cancel");
  Check(WaitFor(^{ return window.attachedSheet == nil; }, 2), @"Cancel closes the source sheet");
  Spin(0.2);
  {
    NSMutableArray* shots = [NSMutableArray array];
    NSArray* rows = @[@[@"Personal", @"Default", @"🌳"], @[@"Side projects", @"Default", @"🚀"],
                      @[@"Office", @"Work", @"💼"], @[@"Research", @"Work", @"🔬"]];
    for (NSArray* row in rows) {
      XNImportSpace* shot = [XNImportSpace new];
      shot.name = row[0]; shot.sourceProfile = row[1]; shot.icon = row[2];
      shot.colors = @[@"#558833"];
      [shot.favorites addObjectsFromArray:favorites];
      [shot.pins addObject:@{@"title":@"Work", @"url":@"https://example.test/work"}];
      [shot.tabs addObjectsFromArray:favorites];
      [shot.history addObject:@{@"title":@"Visit", @"url":@"https://example.test/visit", @"date":NSDate.date, @"count":@2}];
      [shot.extensions addObject:@"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"];
      [shot.cookies addObject:@{@"host":@"example.test"}];
      shot.skipped = 3;
      [shots addObject:shot];
    }
    XNPreviewBrowserImportWithNote(window, shots, NO, @"Cookies for Work could not be read: access to Chrome Safe Storage was denied.", nil, nil);
    Check(WaitFor(^{ return window.attachedSheet != nil; }, 2), @"multi-profile review opens");
    SnapshotImportSheet(window.attachedSheet, window, @"4-spaces-note");
    PressImportButton(window.attachedSheet, @"Cancel");
    WaitFor(^{ return window.attachedSheet == nil; }, 2);
    Spin(0.2);
    XNPreviewBrowserImport(window, @[shots[0], shots[2], shots[3]], NO, nil, nil);
    Check(WaitFor(^{ return window.attachedSheet != nil; }, 2), @"two-profile review opens");
    SnapshotImportSheet(window.attachedSheet, window, @"4-spaces-profiles");
    PressImportButton(window.attachedSheet, @"Cancel");
    WaitFor(^{ return window.attachedSheet == nil; }, 2);
    Spin(0.2);
  }
  XNPreviewBrowserImport(window,plans,NO,nil,^{ accepted = true; });
  Check(WaitFor(^{ return window.attachedSheet != nil; }, 2), @"space selection sheet opens");
  checkSignInNotice(window.attachedSheet.contentView, true);
  SnapshotImportSheet(window.attachedSheet, window, @"4-spaces");
  XNImportSheetShowStepForTesting(window.attachedSheet, @"importing");
  Spin(0.3);
  SnapshotImportSheet(window.attachedSheet, window, @"5-importing");
  XNImportSheetShowStepForTesting(window.attachedSheet, @"done");
  Spin(0.3);
  SnapshotImportSheet(window.attachedSheet, window, @"6-done");
  XNImportSheetShowStepForTesting(window.attachedSheet, @"empty");
  Spin(0.3);
  SnapshotImportSheet(window.attachedSheet, window, @"7-empty");
  XNImportSheetShowStepForTesting(window.attachedSheet, @"review");
  Spin(0.3);
  Check(PressImportButton(window.attachedSheet, @"Cancel"), @"review sheet has Cancel");
  Check(WaitFor(^{ return window.attachedSheet == nil; }, 2), @"Cancel closes the review sheet");
  Spin(0.2);
  Check(!accepted && registry.spaces.count == before, @"cancelling preview leaves profiles untouched");
  XNImportSpace* uiPlan = [XNImportSpace new];
  uiPlan.name = @"UI import";
  [uiPlan.extensions addObjectsFromArray:@[@"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                                          @"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"]];
  NSMutableArray* requested = [NSMutableArray array];
  xenon::SetWelcomeInstallHookForTesting(
      base::BindRepeating(^(const std::string& key, const std::string& route) {
        if (route == "install") [requested addObject:base::SysUTF8ToNSString(key)];
      }));
  [e.model setBrowserSetting:XNBrowserSettingHeliumServices value:@YES];
  [e.model setBrowserSetting:XNBrowserSettingExtensionProxy value:@YES];
  [uiPlan.pins addObjectsFromArray:favorites];
  // Exercise the actual welcome window, keeping the source browser untouched.
  // Cancel the source picker first, then supply the fixture at preview time.
  XNWelcomeController* welcome = [[XNWelcomeController alloc] initWithScreen:window.screen quiet:YES];
  __block bool useFixture = false;
  __block bool completed = false;
  __block NSString* handedOver = nil;
  __block NSArray* fixtures = nil;
  __block NSString* fixtureNote = nil;
  welcome.onImport = ^(NSWindow* parent, NSString* searchEngine, void (^closed)(BOOL)) {
    handedOver = searchEngine;
    if (useFixture)
      return XNEmbeddedBrowserImportPreview(parent, fixtures, NO, fixtureNote, searchEngine, closed);
    return XNEmbeddedBrowserImport(parent, searchEngine, closed);
  };
  [welcome showWithCompletion:^(XNWelcomeChoices* choices) { completed = choices.completed; }];
  NSWindow* pane = welcome.window;
  auto atPage = ^bool(int page) {
    return WaitFor(^{ return welcome.page == page && !pane.ignoresMouseEvents && !pane.attachedSheet; }, 4);
  };
  auto navigationButton = ^NSView*(NSString* title) {
    for (NSView* button in ViewsOfClass(welcome.pageView, NSClassFromString(@"XNWelcomeNavigationButton"))) {
      if ([button.accessibilityLabel isEqual:title] && !button.hiddenOrHasHiddenAncestor) return button;
    }
    return nil;
  };
  auto press = ^bool(NSString* title) {
    return [navigationButton(title) accessibilityPerformPress];
  };
  Check(WaitFor(^{ return welcome.introComplete && welcome.startButton.alphaValue > 0.99; }, 15) &&
            [welcome.startButton accessibilityPerformPress] && atPage(1),
        @"Get Started opens the import choice");
  for (NSString* label in @[@"Back", @"Import from another browser", @"Start fresh"]) {
    NSView* button = navigationButton(label);
    NSPoint center = NSMakePoint(NSMidX(button.bounds), NSMidY(button.bounds));
    Check(button && [welcome.pageView hitTest:[button convertPoint:center toView:welcome.pageView.superview]] == button,
          [NSString stringWithFormat:@"welcome choice receives clicks on %@", label]);
  }
  auto steps = ^NSView*() { return EmbeddedImportSteps(welcome.pageView); };
  auto importStep = ^bool(NSString* title) { return PressEmbedded(welcome.pageView, title); };
  auto choicesBack = ^bool() { return !steps() && navigationButton(@"Start fresh") != nil && atPage(1); };
  Check(press(@"Import from another browser") && WaitFor(^{ return steps() != nil; }, 3) && !pane.attachedSheet &&
            !navigationButton(@"Start fresh"),
        @"welcome import shows the browser step in the pane, with no sheet");
  Spin(0.5);
  checkSignInNotice(steps(), false);
  Check(pane.firstResponder == steps(),
        [NSString stringWithFormat:@"the embedded steps take the focus (%@)", pane.firstResponder.className]);
  Check(EmbeddedImportButton(welcome.pageView, @"Continue") && !EmbeddedImportButton(welcome.pageView, @"Continue").enabled,
        @"no browser chosen: Continue is off");
  {
    NSView* back = EmbeddedImportButton(welcome.pageView, @"Back");
    NSPoint center = NSMakePoint(NSMidX(back.bounds), NSMidY(back.bounds));
    Check(back && [pane.contentView hitTest:[back convertPoint:center toView:nil]] == back,
          @"the embedded Back receives clicks");
  }
  SnapshotWelcomeImport(pane, @"1-choose");
  WelcomeKey(pane, @"\x1b", 53);
  Check(choicesBack() && registry.spaces.count == before, @"Esc on the browser step returns to the two choices");
  Check([handedOver isEqual:@"duckduckgo"], @"the default engine reaches the import");
  Check(press(@"Import from another browser") && WaitFor(^{ return steps() != nil; }, 3), @"the steps open again");
  Spin(0.5);
  Check(importStep(@"Back") && choicesBack(), @"Back on the browser step returns to the two choices");
  Spin(0.3);
  Check(press(@"Import from another browser") && WaitFor(^{ return steps() != nil; }, 3), @"the steps open a third time");
  Spin(0.5);
  // Shown only, never continued: nothing of the owner's browsers is read.
  XNImportStepsShowForTesting(steps(), @"include");
  Spin(0.4);
  SnapshotWelcomeImport(pane, @"2-include");
  XNImportStepsShowForTesting(steps(), @"reading");
  Spin(0.4);
  SnapshotWelcomeImport(pane, @"3-reading");
  WelcomeKey(pane, @"w", 13, NSEventModifierFlagCommand);
  Check(steps() && pane.visible && welcome.page == 1 && !welcome.finished, @"Cmd+W while reading does nothing");
  WelcomeKey(pane, @"\x1b", 53);
  Check(steps() && EmbeddedImportButton(welcome.pageView, @"Continue").enabled,
        @"Esc while reading is Cancel: back to Include");
  WelcomeKey(pane, @"\x1b", 53);
  Check(ViewsOfClass(steps(), NSClassFromString(@"XNImportChoice")).count > 0,
        @"Esc on Include goes back one step, to the browsers");
  SnapshotWelcomeImport(pane, @"1-choose-picked");
  WelcomeKey(pane, @"\x1b", 53);
  Check(choicesBack() && registry.spaces.count == before, @"then out to the two choices, nothing imported");
  Check(press(@"Start fresh") && atPage(2) &&
            [welcome.pageView isKindOfClass:NSClassFromString(@"XNWelcomeStylePicker")] &&
            registry.spaces.count == before, @"Start fresh goes directly to Style");
  Check(press(@"Back") && atPage(1), @"Style returns to the import choice");
  // Every later step, with synthetic spaces.
  {
    NSMutableArray* shots = [NSMutableArray array];
    for (NSArray* row in @[@[@"Personal", @"Default", @"🌳"], @[@"Side projects", @"Default", @"🚀"],
                           @[@"Office", @"Work", @"💼"], @[@"Research", @"Work", @"🔬"]]) {
      XNImportSpace* shot = [XNImportSpace new];
      shot.name = row[0]; shot.sourceProfile = row[1]; shot.icon = row[2];
      shot.colors = @[@"#558833"];
      [shot.favorites addObjectsFromArray:favorites];
      [shot.pins addObject:@{@"title":@"Work", @"url":@"https://example.test/work"}];
      [shot.tabs addObjectsFromArray:favorites];
      [shot.cookies addObject:@{@"host":@"example.test"}];
      shot.skipped = 3;
      [shots addObject:shot];
    }
    fixtures = shots;
    fixtureNote = @"Cookies for Work could not be read: access to Chrome Safe Storage was denied.";
    useFixture = true;
    Check(press(@"Import from another browser") && WaitFor(^{ return steps() != nil; }, 3), @"synthetic review opens");
    Spin(0.5);
    checkSignInNotice(steps(), true);
    SnapshotWelcomeImport(pane, @"4-spaces");
    for (NSArray* shot in @[@[@"importing", @"5-importing"], @[@"done", @"6-done"], @[@"empty", @"7-empty"]]) {
      XNImportStepsShowForTesting(steps(), shot[0]);
      Spin(0.4);
      SnapshotWelcomeImport(pane, shot[1]);
      if ([shot[0] isEqual:@"importing"]) {
        Check(steps() && welcome.page == 1 && EmbeddedImportButton(welcome.pageView, @"Continue") &&
                  !EmbeddedImportButton(welcome.pageView, @"Cancel"),
              @"the progress step offers Continue, not Cancel");
      }
    }
    XNImportStepsShowForTesting(steps(), @"review");
    Spin(0.4);
    Check(importStep(@"Cancel") && choicesBack() && registry.spaces.count == before,
          @"Cancel on the synthetic review imports nothing");
  }
  Spin(0.3);
  fixtures = @[uiPlan];
  fixtureNote = nil;
  Check(press(@"Import from another browser") && WaitFor(^{ return steps() != nil; }, 3),
        @"welcome can import after returning from Style");
  Spin(0.5);
  SnapshotWelcomeImport(pane, @"4-spaces-one");
  WelcomeKey(pane, @"\r", 36, 0, 0);
  Check(welcome.page == 2 && !welcome.finished, @"Return starts the import; the welcome moves on at once");
  auto says = ^bool(NSString* text) {
    for (NSTextField* field in ViewsOfClass(welcome.pageView, NSTextField.class)) {
      if ([field.stringValue containsString:text] && !field.hiddenOrHasHiddenAncestor) return true;
    }
    return false;
  };
  Check(atPage(2) && says(@"weren’t imported") && says(@"Helium") &&
            says(@"Chromium’s built-in password saving") && says(@"third-party password manager"),
        @"the welcome moves on while the import runs; the password page says passwords were not imported");
  SnapshotWelcomeImport(pane, @"8-passwords-imported");
  // Another browser: Style and Apps follow. A Space shown meanwhile does not
  // take them: see RunWelcome for the first Space.
  Check(press(@"Skip for now") && atPage(3) &&
            [welcome.pageView isKindOfClass:NSClassFromString(@"XNWelcomeStylePicker")],
        @"another browser: Style follows the passwords");
  Check(WaitFor(^{ return registry.spaces.count == before+1; }, 15) &&
            [registry.spaces.lastObject.name isEqual:@"UI import"],
        @"the import creates one space behind the later pages");
  Check(press(@"Back") && atPage(2) && press(@"Back") && atPage(1) &&
            WaitFor(^{ return EmbeddedImportButton(welcome.pageView, @"Done") != nil; }, 15),
        @"the result waits on the import page");
  Spin(0.4);
  SnapshotWelcomeImport(pane, @"6-done-one");
  Check(importStep(@"Done"), @"result has Done");
  Check(atPage(2) && !EmbeddedImportSteps(pane.contentView), @"dismissing import results moves on");
  {
    Profile* made = [registry loadedProfileForSpace:registry.spaces.lastObject];
    TemplateURLService* turls = made ? ChromeAutocompleteProviderClient(made).GetTemplateURLService() : nullptr;
    const TemplateURL* dsp = turls ? turls->GetDefaultSearchProvider() : nullptr;
    Check(dsp && dsp->keyword() == u"duckduckgo.com", @"a space without an old engine gets the default");
  }
  Check(press(@"Back") && atPage(1) && !navigationButton(@"Start fresh") &&
            press(@"Continue") && atPage(2) && registry.spaces.count == before+1,
        @"going back after import offers Continue without duplicating the import");
  Check(press(@"Skip for now") && atPage(3) && press(@"Continue") && atPage(4) &&
            press(@"Skip for now") && atPage(5) && press(@"Continue") && atPage(6) &&
            press(@"I'm juggling a few right now") && atPage(7) &&
            press(@"Leave me alone, I know what I'm doing") &&
            WaitFor(^{ return completed && !pane.visible; }, 4),
        @"remaining welcome pages complete without a second import prompt");
  Check([requested isEqual:uiPlan.extensions], @"one Web Store prompt requested per extension in order");
  xenon::SetWelcomeInstallHookForTesting(xenon::WelcomeInstallHook());
  // Exercise Chromium's real installer and completion callback without a
  // network request or approval prompt. Reject an invalid store response.
  extensions::FetchItemSnippetResponse response;
  response.set_logo_uri("https://[invalid");
  extensions::WebstoreDataFetcher::SetMockItemSnippetReponseForTesting(&response);
  __block bool fallback = false;
  const std::string fixture_id = "abcdefghijklmnopabcdefghijklmnop";
  xenon::RequestWebStoreInstall(e.b->GetProfile(), gfx::NativeWindow(window), fixture_id,
                               ^(bool needs_store_page) { fallback = needs_store_page; });
  extensions::WebstoreDataFetcher::SetMockItemSnippetReponseForTesting(nullptr);
  Check(response.item_id() == fixture_id && fallback,
        @"Web Store rejection returns a review link through Chromium's installer");
  if (window.attachedSheet) [window endSheet:window.attachedSheet returnCode:NSAlertFirstButtonReturn];
  Spin(0.4);
  before = registry.spaces.count;
  __block NSArray<XNStoredSpace*>* added = nil;
  XNImportSpaces(nil,plans,YES,@"google",^(NSArray* created, NSArray* errors) {
    NSArray* links = [errors filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"SELF CONTAINS 'Web Store links'"]];
    Check(links.count == 2, @"offline extensions use Web Store fallback");
    NSArray* engines = [errors filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"SELF CONTAINS 'was not available'"]];
    Check(errors.count == 3 && engines.count == 1 && [engines.firstObject containsString:@"Office uses Google"] &&
              [engines.firstObject containsString:@"Example Search"],
          @"an engine Xenon lacks is named in the results");
    added = created;
  });
  Check(WaitFor(^{ return added != nil; }, 25) && added.count == 2 && registry.spaces.count == before+2,
        @"import creates two spaces without replacing existing spaces");
  if (added.count != 2) return;
  XNPathfinderRule* link = XNPathfinderStore.shared.rules.lastObject;
  Check([link.targetProfileID isEqual:added.firstObject.profileDir] &&
        link.action == XNPathfinderActionAsk && [link matchesURL:@"https://example.test/path"] &&
        ![link matchesURL:@"https://exampleXtest/path"], @"Arc rule targets new profile and escapes literal dots");
  Check(![added[0].profileDir isEqual:added[1].profileDir], @"shared favorites, separate profiles");
  {
    auto engineOf = ^std::u16string(Profile* profile) {
      TemplateURLService* turls =
          profile ? ChromeAutocompleteProviderClient(profile).GetTemplateURLService() : nullptr;
      const TemplateURL* dsp = turls ? turls->GetDefaultSearchProvider() : nullptr;
      return dsp ? dsp->keyword() : std::u16string();
    };
    const std::u16string known = engineOf([registry loadedProfileForSpace:added[0]]);
    const std::u16string fallback = engineOf([registry loadedProfileForSpace:added[1]]);
    Check(known == u"bing.com", @"the old engine wins over the Welcome pick");
    Check(fallback == u"google.com", @"an engine Xenon lacks falls back to the Welcome pick");
  }
  for (XNStoredSpace* space in added) {
    Profile* profile = [registry loadedProfileForSpace:space];
    Check(profile && profile != e.b->GetProfile(), @"new Chromium profile");
    if (!profile) continue;
    XNProfileState* state = [XNProfileState stateForProfile:profile];
    Check([space.backgroundHexes.firstObject isEqual:@"#558833"] && [space.emoji isEqual:@"🌳"], @"space look");
    Check(state.favorites.count == 1 && state.archive.count == 1, @"favorites and archive");
    Check(state.tabs.count == 3 && state.tabs.firstObject.pinned &&
          [state.tabs.firstObject.folderID isEqual:@"folder"] && !state.tabs.lastObject.pinned,
          @"lazy pin, extension and open tab");
    Check(state.folders.count == 2 && [state.folders.lastObject.name isEqual:@"Review extensions"],
          @"imported folders and extension review");
  }
  // A second host has its own tab rows but shares all folder records. Verify
  // ownership in the importing host before a restart can hide a bad handoff.
  XNWindowHost* original = [XNWindowHost hostOfModel:e.model];
  XenonWindow* other = OpenSecondWindow(e, ShownWindows());
  Check(other != nullptr, @"second window for import");
  if (!other) return;
  XNWindowHost* importing = [XNWindowHost hostOfModel:other->model()];
  XNImportSpace* extra = [XNImportSpace new];
  extra.name = @"Second window import";
  extra.searchName = @"Example Search";  // From the menu: no Welcome pick.
  [extra.folders addObject:@{@"id": @"nested", @"name": @"Nested"}];
  [extra.pins addObject:@{@"title": @"Inside", @"url": @"https://example.test/in", @"parent": @"nested"}];
  [extra.pins addObject:@{@"title": @"Loose", @"url": @"https://example.test/out"}];
  __block XNStoredSpace* target = nil;
  __block NSArray* engineLines = nil;
  XNImportSpaces(importing.hostWindow, @[extra], NO, nil, ^(NSArray* created, NSArray* errors) {
    engineLines = errors;
    target = created.firstObject;
  });
  BOOL ready = WaitFor(^{
    return target && [importing isSpaceReady:target.identifier] && [original isSpaceReady:target.identifier];
  }, 15);
  Check(ready, @"both windows attached to the imported profile");
  if (!ready) return;
  {
    Profile* made = [registry loadedProfileForSpace:target];
    TemplateURLService* turls = made ? ChromeAutocompleteProviderClient(made).GetTemplateURLService() : nullptr;
    TemplateURLService* home = ChromeAutocompleteProviderClient(e.b->GetProfile()).GetTemplateURLService();
    Check(engineLines.count == 1 && [engineLines.firstObject containsString:@"keeps Xenon’s default"] &&
              turls && home && turls->GetDefaultSearchProvider() && home->GetDefaultSearchProvider() &&
              turls->GetDefaultSearchProvider()->keyword() == home->GetDefaultSearchProvider()->keyword(),
          @"without a Welcome pick the default stays, and the result says so");
  }
  XNChromiumBrowserModel* member = [importing modelForSpace:target.identifier];
  XNChromiumBrowserModel* peer = [original modelForSpace:target.identifier];
  XNTab* inside = TabTitled(member.store.space, @"Inside");
  Check(inside.pinned && [inside.folderID isEqual:@"nested"] &&
        TabTitled(member.store.space, @"Loose").pinned && !TabTitled(peer.store.space, @"Inside"),
        @"importing window owns both pins before restart");
  XNProfileState* state = [XNProfileState stateForProfile:[registry loadedProfileForSpace:target]];
  XNStoredItem* loose = [state tabWithID:TabTitled(member.store.space, @"Loose").itemID];
  loose.owner = nil;
  [state changed];
  [importing showSpace:target.identifier];
  Check(WaitFor(^{
    return importing.shownSpaceID == target.identifier && loose.owner == member &&
           TabTitled(member.store.space, @"Loose").pinned;
  }, 10), @"showing the space recovers an unowned pin");
  [peer adoptPendingTabs];
  Check(!TabTitled(peer.store.space, @"Inside") && !TabTitled(peer.store.space, @"Loose"),
        @"another window cannot claim owned pins");
}

// Run only against the first phase's synthetic profiles and mock Keychain.
// Validate the live sidebar after switching, plus the persistent backing stores.
void RunBrowserImportRestart() {
  Env e;
  if (!MakeEnv(&e)) return;
  XNStoredSpace* personal = RegisteredSpaceNamed(@"Personal");
  XNStoredSpace* office = RegisteredSpaceNamed(@"Office");
  bool fixture = base::CommandLine::ForCurrentProcess()->HasSwitch("use-mock-keychain") &&
                 personal && office && RegisteredSpaceNamed(@"UI import") &&
                 ![personal.profileDir isEqual:office.profileDir];
  Check(fixture, @"imported spaces reappear as separate profiles after restart");
  if (!fixture) return;
  XNPathfinderRule* link = XNPathfinderStore.shared.rules.lastObject;
  Check([link.targetProfileID isEqual:personal.profileDir] && link.action == XNPathfinderActionAsk &&
        [link matchesURL:@"https://example.test/path"], @"imported link rule retains its destination");
  for (XNStoredSpace* space in @[personal, office]) {
    bool shown = e.model.spaceID == space.identifier || SwitchToSpace(e,space.name);
    Check(shown, [NSString stringWithFormat:@"reopened imported space %@",space.name]);
    if (!shown) continue;
    Profile* profile = e.b->GetProfile();
    XNProfileState* state = [XNProfileState stateForProfile:profile];
    Check(WaitFor(^{ return !!state.loaded; },10) && [state.profileDir isEqual:space.profileDir],
          @"visible imported profile matches registry");
    XNTab* work = TabTitled(e.model.store.space,@"Work");
    XNTab* today = TabTitled(e.model.store.space,@"Inbox");
    Check(work && work.pinned && work.unloaded && today && !today.pinned && today.unloaded,
          @"pinned and open tabs remain unloaded after restart");
    Check([state.favorites.firstObject.url isEqual:@"https://example.test/"] &&
          [state.archive.firstObject.url isEqual:@"https://example.test/old"] &&
          [space.backgroundHexes.firstObject isEqual:@"#558833"] && [space.emoji isEqual:@"🌳"],
          @"favorites, archive and appearance survive restart");
    Check(state.tabs.count == 3 && [[state folderWithID:state.tabs.firstObject.folderID].name isEqual:@"Projects"] &&
          [[state folderWithID:state.tabs[1].folderID].name isEqual:@"Review extensions"] &&
          [state.tabs[1].url hasPrefix:@"https://chromewebstore.google.com/detail/"],
          @"restored pins keep folder membership and Web Store destination");

    history::HistoryService* service =
        HistoryServiceFactory::GetForProfile(profile,ServiceAccessType::EXPLICIT_ACCESS);
    base::CancelableTaskTracker tracker;
    __block bool queried = false;
    __block bool found = false;
    if (service) {
      service->QueryURL(GURL("https://example.test/visit"),base::BindOnce(^(history::QueryURLResult result) {
        found = result.success && result.row.title() == u"Visit" && result.row.visit_count() == 2;
        queried = true;
      }),&tracker);
    }
    Check(service && WaitFor(^{ return queried; },10) && found, @"imported history survives restart");
  }
}

void RunPersist1() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: persist-1 (fill Xenon State, then quit)");
  CheckNoOnboarding(@"startup");
  SessionStartupPref::SetStartupPref(e.b->GetProfile(),
                                     SessionStartupPref(SessionStartupPref::LAST));
  ResetXenon(e);
  XNChromiumBrowserModel* model = e.model;
  TabStripModel* strip = e.strip;
  [model navigateActiveTabTo:PageURL(@"P1", @"lavender")];
  WaitFor(^{ return ActiveTitle(strip) == "P1"; }, 10);
  Spin(0.3);
  PinTab(e, model.store.activeTab);
  OpenPage(e, @"U1", @"honeydew");
  OpenPage(e, @"U2", @"azure");
  OpenPage(e, @"U3", @"beige");
  std::string fav = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
      kFaviconSwitch);
  if (!fav.empty()) {
    [model addNewTabWithURL:base::SysUTF8ToNSString(fav)];
    WaitFor(^{ return model.store.activeTab.favicon != nil && ActiveDoneLoading(strip); },
            15);
    Spin(1);
    Check(model.store.activeTab.favicon != nil, @"favicon page has its favicon");
    MoveToEnd(model, model.store.activeTab);
  }
  XNSpace* home = model.store.space;
  [model setPinnedCollapsed:YES forSpace:home];
  NSString* homeWant = fav.empty() ? @"P1*,U1,U2,U3" : nil;
  Check(!homeWant || [SpaceSummary(home) isEqualToString:homeWant],
        [NSString stringWithFormat:@"Home: %@", SpaceSummary(home)]);

  // Work is another Space: another profile, so another window of the group.
  [model addSpaceNamed:@"Work" emoji:@"💼"];
  Check(FollowNewSpace(e, @"Work"), @"Work's window (its own profile) is shown");
  CheckNoProfilePicker(e);
  CheckProfilePagesAndTheme(e);
  CheckOpenProfileSetting(e, @"Home");
  FollowShownWindow(e);
  CheckOpenProfileSetting(e, @"Work");
  FollowShownWindow(e);
  [[XNSettingsWindowController sharedController].window orderOut:nil];
  SwitchToSpace(e, @"Work");
  FollowShownWindow(e);
  CheckNoOnboarding(@"new Space (Work)");
  model = e.model;
  strip = e.strip;
  Check(model.store.space.backgroundPoints.count == 1 &&
            [XNHexStringForColor(model.store.space.backgroundPoints[0])
                isEqualToString:XNHexStringForColor(XNDefaultSpaceColor())] &&
            home.backgroundPoints.count == 1,
        @"new Spaces and the fresh profile's first Space start with the default colour (#213A69)");
  SessionStartupPref::SetStartupPref(e.b->GetProfile(),
                                     SessionStartupPref(SessionStartupPref::LAST));
  [model setBackgroundPoints:@[ XNColorFromHexString(@"#E85D75"),
                                XNColorFromHexString(@"#4F8CF2"),
                                XNColorFromHexString(@"#4DCB80") ]
                   patternID:@"waves"
              patternOpacity:0.6
                        seed:13579
                    forSpace:model.store.space];
  Check(model.store.space.backgroundPoints.count == 3 &&
            [model.store.space.patternID isEqualToString:@"waves"] &&
            model.store.space.backgroundSeed == 13579,
        @"Work space background set (3 points + waves, bg_seed 13579)");
  NSArray* palette = model.store.space.backgroundPoints;
  [model navigateActiveTabTo:PageURL(@"W1", @"mistyrose")];
  WaitFor(^{ return ActiveTitle(strip) == "W1"; }, 10);
  Spin(0.2);
  Check(model.store.space.backgroundPoints == palette,
        @"tab updates reuse the resolved Space palette");
  XNTab* w2 = OpenPage(e, @"W2", @"lightcyan");
  PinTab(e, w2);
  XNTab* w3 = OpenPage(e, @"W3", @"wheat");
  XNTab* f1 = OpenPage(e, @"F1", @"lightyellow");
  Check([model addTabToFavorites:f1 atIndex:-1], @"F1 added to favorites");
  XNTab* f2 = OpenPage(e, @"F2", @"thistle");
  Check([model addTabToFavorites:f2 atIndex:-1], @"F2 added to favorites");
  // Favorites are per space: Home gets its own, Work's stay Work's.
  {
    SwitchToSpace(e, @"Home");
    model = e.model;
    strip = e.strip;
    Check(model.store.favorites.count == 0, @"Home starts with no favorites");
    XNTab* h1 = OpenPage(e, @"H1", @"pink");
    Check([model addTabToFavorites:h1 atIndex:-1], @"H1 added to Home's favorites");
    Spin(0.3);
    Check([FavoriteSummary(model) isEqualToString:@"H1"] &&
              SpaceNamed(model, @"Work").favorites.count == 2,
          [NSString stringWithFormat:@"Home shows H1 only (%@); Work keeps two",
                                     FavoriteSummary(model)]);
    Check(model.store.selectedFavorite != nil &&
              [model.store.selectedFavorite.homeTitle isEqualToString:@"H1"],
          @"Home's selected favorite is its own (H1)");
    SwitchToSpace(e, @"Work");
    model = e.model;
    strip = e.strip;
    Check(model.store.selectedFavorite != nil &&
              [model.store.selectedFavorite.homeTitle isEqualToString:@"F2"] &&
              [FavoriteSummary(model) isEqualToString:@"F1,F2"],
          @"back in Work: its selected favorite (F2) and its own two tiles");
  }
  [e.model archiveTab:w3];
  Spin(0.3);
  // A folder (no UI yet): F2 lives in it.
  XNFolder* folder = [[XNFolder alloc] init];
  folder.identifier = @"folder-reading";
  folder.name = @"Reading";
  folder.inFavorites = YES;
  [e.state.folders addObject:folder];
  e.state.favorites.lastObject.folderID = folder.identifier;
  [e.state changed];
  XNSpace* work = SpaceNamed(model, @"Work");
  // Pinned-area folders (nested): W2 in "Specs" inside "Docs"; Docs open,
  // Specs closed. Folders and membership live in Xenon State.
  {
    XNFolder* docs = [model createFolderNamed:@"Docs" parent:nil];
    XNFolder* specs = [model createFolderNamed:@"Specs" parent:docs];
    XNFolder* misc = [model createFolderNamed:@"Misc" parent:nil];
    Check(docs && specs && misc && [work folderWithID:docs.identifier] == docs &&
              [specs.parentID isEqualToString:docs.identifier],
          @"folders: created through the Chromium model");
    XNTab* first = TabTitled(work, @"W1");
    XNTab* second = TabTitled(work, @"W2");
    NSUInteger updates = model.incrementalUpdateCount;
    [model moveTabs:@[ second, first, second ] toFolder:specs beforeTab:nil];
    Check(model.incrementalUpdateCount == updates + 1 &&
              [[work pinnedTabsInFolder:specs] isEqualToArray:@[ second, first ]] &&
              model.store.selectedFavorite == work.favorites.lastObject,
          @"folders: a group move preserves order and favorite selection in one update");
    [model togglePinAtIndex:[work.tabs indexOfObjectIdenticalTo:first]];
    [model setFolder:specs collapsed:YES];
    Spin(0.3);
    XNFolder* docs2 = [work folderWithID:docs.identifier];
    Check(docs2 == docs && [e.state folderWithID:docs.identifier] == docs &&
              [[work pinnedTabsInFolder:specs].firstObject.title isEqualToString:@"W2"] &&
              specs.collapsed && !docs.collapsed && [SpaceSummary(work) isEqualToString:@"W2*,W1"],
          @"folders: W2 in Specs (closed) in Docs; the folder objects keep their identity");
    // The space menu and the tab menu on the real model.
    NSMutableArray* titles = [NSMutableArray array];
    for (NSMenuItem* item in [e.c.sidebar spaceMenu].itemArray) {
      [titles addObject:item.isSeparatorItem ? @"-" : item.title];
    }
    Check([titles isEqualToArray:@[ @"Edit Space…", @"-", @"New Folder", @"-", @"Manage Spaces…", @"-",
                                    @"Delete Space" ]],
          [NSString stringWithFormat:@"folders: space menu items (%@)", [titles componentsJoinedByString:@" | "]]);
    NSMenu* tabMenu = [e.c.sidebar contextMenuForTab:TabTitled(work, @"W1")];
    Check([tabMenu itemWithTitle:@"Add to Folder"].submenu.numberOfItems == 5 &&
              [tabMenu itemWithTitle:@"New Folder with Tab"] != nil,
          @"folders: tab menu has Add to Folder (3 folders, separator, New Folder) and New Folder with Tab");
    // Deleting a folder keeps its tabs: Misc is empty, goes without a trace.
    [model deleteFolder:misc];
    Spin(0.2);
    Check(![work folderWithID:misc.identifier] && work.folders.count == 2, @"folders: an empty folder deletes");
  }
  [model selectTab:TabTitled(work, @"W1")];
  WaitFor(^{ return ActiveTitle(strip) == "W1"; }, 5);
  Spin(0.5);
  Check([SpaceSummary(work) isEqualToString:@"W2*,W1"],
        [NSString stringWithFormat:@"Work: %@", SpaceSummary(work)]);
  Check([FavoriteSummary(model) isEqualToString:@"F1,F2"],
        [NSString stringWithFormat:@"favorites: %@", FavoriteSummary(model)]);
  Check(model.store.archivedTabs.count == 1 &&
            [model.store.archivedTabs.firstObject.title isEqualToString:@"W3"],
        @"W3 archived");
  Check([model.store.space.name isEqualToString:@"Work"] &&
            ActiveTitle(strip) == "W1",
        @"current space Work, W1 active");
  {
    // The Customize popover has no Done / Cancel: edits made in it persist
    // (checked after the restart in persist-2).
    [e.c customizeCurrentSpace];
    XNCustomizeSpacePanel* panel = e.c.customizePanel;
    Check(panel != nil, @"customize popover open");
    if (panel) {
      for (NSButton* b in ViewsOfClass(panel, NSButton.class)) {
        Check(![b.title isEqualToString:@"Done"] && ![b.title isEqualToString:@"Cancel"],
              @"customize popover has no Done / Cancel button");
      }
      [panel.emojiButton selectEmoji:@"🧳"];
      panel.glassSlider.doubleValue = 0.4;
      [panel.glassSlider performClick:nil];
      [e.c closeCustomizePanel];
      Spin(0.3);
    }
    Check([model.store.space.emoji isEqualToString:@"🧳"] &&
              std::fabs(model.store.space.glassLevel - 0.4) < 0.01,
          @"closing the popover committed the emoji and the live glass level");
  }
  NSDictionary* json = StateJSON(e);
  // Work's own profile's file: its favorites only (H1 is in Home's).
  Check([json[@"version"] intValue] == 4 &&
            [JSONTitles(json, @"favorites") isEqualToArray:@[ @"F1", @"F2" ]] &&
            [json[@"folders"] count] == 3 && [json[@"spaces"] count] == 1,
        [NSString stringWithFormat:@"Xenon State v4 written (one space) (tabs %@)",
                                   JSONTitles(json, @"tabs")]);
  // Favorites per profile: every Space is a profile now (spaces-* phases).
  {
    // Delete Space persists: a space with a pinned tab, a favorite and an
    // archived tab is deleted; the file keeps no trace after the restart.
    [model addSpaceNamed:@"Gone" emoji:@"👻"];
    FollowNewSpace(e, @"Gone");
    model = e.model;
    strip = e.strip;
    XNSpace* gone = model.store.space;
    XNTab* g1 = OpenPage(e, @"G1", @"pink");
    PinTab(e, g1);
    XNTab* g2 = OpenPage(e, @"G2", @"khaki");
    XNTab* g3 = OpenPage(e, @"G3", @"plum");
    Check([model addTabToFavorites:g2 atIndex:-1], @"G2 is Gone's favorite");
    [model archiveTab:g3];
    Spin(0.5);
    XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
    [e.c performDeleteSpace:gone];
    XNSpaceRegistry* registry = XNSpaceRegistry.shared;
    WaitFor(^{ return registry.spaces.count == 2 && !group.swapping; }, 10);
    Spin(1.0);
    FollowGroup(e, group);
    model = e.model;
    strip = e.strip;
    NSString* raw = [e.state serializedForTesting];
    Check(!SpaceNamed(model, @"Gone") && ![raw containsString:@"Gone"] &&
              ![raw containsString:@"G1"] && ![raw containsString:@"G2"] &&
              ![raw containsString:@"G3"] && registry.spaces.count == 2 &&
              [model.store.space.name isEqualToString:@"Work"],
          [NSString stringWithFormat:@"Gone deleted with its profile (tabs, favorite, archive); "
                                     @"Work is current (current %@, registry %lu, gone listed %d, "
                                     @"in state %d)", model.store.space.name,
                                     (unsigned long)registry.spaces.count,
                                     SpaceNamed(model, @"Gone") != nil, [raw containsString:@"Gone"]]);
  }
  Spin(1);
}

// Run 2 (`--restore-last-session` on top of "Continue where you left off"):
// the sidebar is back from Xenon State alone, nothing is loaded, a click
// opens exactly one tab, and unloaded rows can be moved, pinned, closed and
// archived. Then a version 1 file is migrated, and everything is reset.
void RunPersist2() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: persist-2 (after restart: lazy rows from Xenon State)");
  id<XNBrowserModelProtocol> model = e.model;
  XNBrowserWindowController* c = e.c;
  TabStripModel* strip = e.strip;
  // The Space shown at quit (Work) reopened; Home's window is made (hidden).
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  XNStoredSpace* homeEntry = RegisteredSpaceNamed(@"Home");
  WaitFor(^{ return (bool)TabTitled(SpaceNamed(model, @"Work"), @"W1") &&
                    homeEntry && [group isSpaceReady:homeEntry.identifier] &&
                    (bool)TabTitled(SpaceNamed(model, @"Home"), @"U1"); }, 25);
  Spin(2);  // Anything Chromium would restore would have shown up by now.
  XNSpace* home = SpaceNamed(model, @"Home");
  XNSpace* work = SpaceNamed(model, @"Work");
  Check(strip->count() == 0 || (strip->count() == 1 &&
                                IsBlankTab(strip->GetWebContentsAt(0))),
        [NSString stringWithFormat:@"no tab loaded at launch: the strip has "
                                   @"one blank tab (%d: %@)",
                                   strip->count(), StripTitles(strip)]);
  Check(ShownWindows().size() == 1, @"one window (Chromium restored none)");
  Check(model.spaceList.spaces.count == 2 && home && work &&
            [home.emoji isEqualToString:@"🏠"] && [work.emoji isEqualToString:@"🧳"] &&
            std::fabs(work.glassLevel - 0.4) < 0.01 &&
            SpaceIndex(model, @"Home") == 0,
        [NSString stringWithFormat:@"spaces back in order (%lu)",
                                   (unsigned long)model.spaceList.spaces.count]);
  Check([model.store.space.name isEqualToString:@"Work"],
        [NSString stringWithFormat:@"current space Work (%@)", model.store.space.name]);
  Check(work.backgroundPoints.count == 3 &&
            [XNHexStringForColor(work.backgroundPoints[1]) isEqualToString:@"#4F8CF2"] &&
            [work.patternID isEqualToString:@"waves"] &&
            fabs(work.patternOpacity - 0.6) < 0.001 && work.backgroundSeed == 13579 &&
            home.backgroundSeed == 0 &&
            home.backgroundPoints.count == 1 && [home.patternID isEqualToString:@"none"],
        [NSString stringWithFormat:@"space backgrounds persisted incl. bg_seed (Home %lu, "
                                   @"Work %lu %@ seed %u)",
                                   (unsigned long)home.backgroundPoints.count,
                                   (unsigned long)work.backgroundPoints.count,
                                   work.patternID, work.backgroundSeed]);
  std::string fav = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
      kFaviconSwitch);
  NSString* homeSaved = SavedSummary(home);
  if (!fav.empty() && [homeSaved hasSuffix:@",U3"] == NO) {
    // The favicon page's title is whatever the fixture says: drop it.
    NSMutableArray* parts = [[homeSaved componentsSeparatedByString:@","] mutableCopy];
    [parts removeLastObject];
    homeSaved = [parts componentsJoinedByString:@","];
  }
  Check([homeSaved isEqualToString:@"P1*,U1,U2,U3"],
        [NSString stringWithFormat:@"Home rows and pin back: %@", SavedSummary(home)]);
  Check([SavedSummary(work) isEqualToString:@"W2*,W1"],
        [NSString stringWithFormat:@"Work rows and pin back: %@", SavedSummary(work)]);
  Check(home.pinnedCollapsed && !work.pinnedCollapsed,
        @"pinned-collapsed back per space");
  Check(!SpaceNamed(model, @"Gone") && XNSpaceRegistry.shared.spaces.count == 2 &&
            e.state.space.identifier == e.model.spaceID,
        @"a space deleted before the restart stays deleted");
  Check([FavoriteSummary(model) isEqualToString:@"F1,F2"] &&
            FavoriteTiles(c).count == 2 && home.favorites.count == 1 &&
            [home.favorites.firstObject.homeTitle isEqualToString:@"H1"] &&
            work.favorites.count == 2,
        [NSString stringWithFormat:@"favorites back per space: Work %@, Home %lu",
                                   FavoriteSummary(model),
                                   (unsigned long)home.favorites.count]);
  Check(model.store.archivedTabs.count == 1 &&
            [model.store.archivedTabs.firstObject.title isEqualToString:@"W3"],
        @"Recently Archived back (W3)");
  XNFolder* folder = [e.state folderWithID:@"folder-reading"];
  Check(folder && [folder.name isEqualToString:@"Reading"] &&
            [e.state.favorites.lastObject.folderID isEqualToString:@"folder-reading"] &&
            !e.state.favorites.firstObject.folderID,
        @"folder and the favorite's folder id back");
  {
    // The pinned-area folder tree: names, nesting, membership, open state.
    XNFolder* docs = nil;
    XNFolder* specs = nil;
    for (XNFolder* f in work.folders) {
      if ([f.name isEqualToString:@"Docs"]) docs = f;
      if ([f.name isEqualToString:@"Specs"]) specs = f;
    }
    XNTab* w2 = TabTitled(work, @"W2");
    Check(work.folders.count == 2 && docs && specs && !docs.parentID && !docs.collapsed &&
              [specs.parentID isEqualToString:docs.identifier] && specs.collapsed &&
              w2.pinned && [w2.folderID isEqualToString:specs.identifier] &&
              [[work pinnedTabsInFolder:specs] containsObject:w2],
          [NSString stringWithFormat:@"folders back: Docs (open) > Specs (closed) > W2 (%lu folders)",
                                     (unsigned long)work.folders.count]);
    // The row list: Docs, then Specs (closed: no W2 row).
    NSArray* items = [work pinnedRowItems];
    Check(items.count == 2 && items[0] == docs && items[1] == specs,
          @"folders back: the pinned rows are Docs and the closed Specs");
    Check(![[SpaceNamed(model, @"Home") folders] count], @"folders are per profile: Home has none");
  }
  // Every saved row and tile is unloaded; no item shows twice.
  bool allUnloaded = true;
  NSMutableSet* ids = [NSMutableSet set];
  NSUInteger rows = 0;
  for (XNSpace* space in model.spaceList.spaces) {
    for (XNTab* tab in space.tabs) {
      if (tab.isNewTabPage) {
        continue;
      }
      allUnloaded &= (bool)tab.unloaded;
      if (tab.itemID) {
        [ids addObject:tab.itemID];
      }
      ++rows;
    }
  }
  for (XNTab* tile in model.store.favorites) {
    allUnloaded &= (bool)tile.unloaded;
    [ids addObject:tile.itemID ?: @""];
    ++rows;
  }
  Check(allUnloaded, @"saved rows and tiles are unloaded");
  Check(ids.count == rows, [NSString stringWithFormat:@"no duplicate rows (%lu ids, "
                                                      @"%lu rows)",
                                                      (unsigned long)ids.count,
                                                      (unsigned long)rows]);
  if (!fav.empty()) {
    XNTab* icon = home.tabs.count > 4 ? home.tabs[4] : nil;
    Check(icon.unloaded && icon.favicon != nil,
          [NSString stringWithFormat:@"unloaded row shows its saved favicon (%@)",
                                     icon.title]);
  }
  NSDate* launch = g_start;
  XNTab* u2 = TabTitled(home, @"U2");
  Check(u2 && [u2.lastActiveDate compare:launch] == NSOrderedAscending,
        @"unloaded rows keep their saved last-active time (auto-archive)");
  NSDictionary* json = StateJSON(e);
  NSString* raw = [[NSString alloc]
      initWithData:[NSJSONSerialization dataWithJSONObject:json ?: @{} options:0 error:nil]
          encoding:NSUTF8StringEncoding];
  Check([json[@"version"] intValue] == 4 && ![raw containsString:@"xenon_tab_id"],
        @"Xenon State is version 4");
  Snapshot(c.window, @"persist-01-lazy");

  // A click opens exactly one tab, on the saved URL; the blank startup tab
  // it replaces goes.
  {
    XNTab* w1 = TabTitled(work, @"W1");
    XNStoredItem* item = [e.state tabWithID:w1.itemID];
    NSString* url = item.url;
    std::vector<content::WebContents*> before = StripContents(strip);
    XNSidebarTabRow* row = RowTitled(c, @"W1");
    Check(row != nil, @"W1 row visible");
    if (row) {
      ClickAt(c, CenterInWindow(row));
    }
    WaitFor(^{ return ActiveTitle(strip) == "W1" && ActiveDoneLoading(strip); }, 10);
    Spin(0.5);
    int fresh = 0;
    for (content::WebContents* contents : StripContents(strip)) {
      fresh += std::find(before.begin(), before.end(), contents) == before.end();
    }
    Check(fresh == 1 && ContentsOnURL(strip, url) == 1 && ActiveTitle(strip) == "W1",
          [NSString stringWithFormat:@"clicking W1 opens one tab on its URL (%d new, "
                                     @"%d on the URL)",
                                     fresh, ContentsOnURL(strip, url)]);
    Check(strip->count() == 1 && !w1.unloaded && TabTitled(work, @"W1") == w1,
          [NSString stringWithFormat:@"the blank startup tab was replaced, same row "
                                     @"(%d: %@)",
                                     strip->count(), StripTitles(strip)]);
    Check(!w1.canGoBack, @"no back history: the tab starts at its saved page");
    ClickAt(c, CenterInWindow(RowTitled(c, @"W1") ?: row));
    Spin(0.3);
    Check(strip->count() == 1, @"clicking the loaded row again opens nothing");
  }
  // A favorite tile: one tab, the favorite's page.
  if (FavoriteTiles(c).count == 0 || model.store.favorites.count == 0) {
    Check(false, @"Work's favorite tiles are back (none: skipping the tile clicks)");
  } else {
    int before = strip->count();
    ClickAt(c, CenterInWindow(FavoriteTiles(c)[0]));
    WaitFor(^{ return ActiveTitle(strip) == "F1"; }, 10);
    Spin(0.3);
    Check(ActiveTitle(strip) == "F1" && strip->count() == before + 1 &&
              model.store.selectedFavorite == model.store.favorites[0] &&
              ContentsOnURL(strip, model.store.favorites[0].homeURL) == 1,
          [NSString stringWithFormat:@"clicking F1 opens its page once (%d -> %d)",
                                     before, strip->count()]);
    ClickAt(c, CenterInWindow(FavoriteTiles(c)[0]));
    Spin(0.3);
    Check(strip->count() == before + 1, @"clicking F1 again opens nothing");
  }
  // Unloaded rows: pin, move to another space, reorder, close, archive.
  {
    const int count = strip->count();
    XNTab* w2 = TabTitled(work, @"W2");
    [model selectTab:TabTitled(work, @"W1")];
    Spin(0.3);
    NSUInteger i = [work.tabs indexOfObjectIdenticalTo:w2];
    [model togglePinAtIndex:(NSInteger)i];
    Spin(0.3);
    // Unpinning starts the unpinned section.
    Check(!w2.pinned && w2.unloaded && [SavedSummary(work) isEqualToString:@"W2,W1"] &&
              strip->count() == count,
          [NSString stringWithFormat:@"unpinning an unloaded row (%@)", SavedSummary(work)]);
    // Another Space is another profile: the row is copied into Home's state
    // (a new item, still unloaded) and leaves Work.
    [model moveTab:w2 toSpace:SpaceIndex(model, @"Home") index:home.tabs.count pinned:NO];
    Spin(0.5);
    XNTab* homeW2 = TabTitled(home, @"W2");
    Check(!TabTitled(work, @"W2") && homeW2 && homeW2 != w2 && homeW2.unloaded &&
              strip->count() == count &&
              [model.store.space.name isEqualToString:@"Work"],
          [NSString stringWithFormat:@"moving an unloaded row to Home (%@ / %@)",
                                     SavedSummary(work), SavedSummary(home)]);
    Check(SwitchToSpace(e, @"Home"), @"switched to Home's window");
    model = e.model;
    c = e.c;
    strip = e.strip;
    const int homeCount = strip->count();
    Check([model.store.space.name isEqualToString:@"Home"] && homeCount == 1 &&
              model.store.activeTab == nil,
          [NSString stringWithFormat:@"switching to a space with only saved rows shows the "
                                     @"empty state, loads none (%d)", homeCount]);
    // Sidebar drag of an unloaded row: U3 above U2.
    XNSidebarTabRow* u3row = RowTitled(c, @"U3");
    XNSidebarTabRow* u2row = RowTitled(c, @"U2");
    if (u3row && u2row) {
      NSRect target = RectInWindow(u2row);
      XNSidebarView* sidebar = c.sidebar;
      Drag(c, CenterInWindow(u3row), NSMakePoint(NSMidX(target), NSMaxY(target) - 3),
           ^bool { return sidebar.tabDragActive; }, @"dragging an unloaded row");
    }
    NSString* homeNow = SavedSummary(home);
    Check([homeNow hasPrefix:@"P1*,U1,U3,U2"] && strip->count() == homeCount &&
              TabTitled(home, @"U3").unloaded,
          [NSString stringWithFormat:@"drag reorders unloaded rows (%@)", homeNow]);
    XNTab* u1 = TabTitled(home, @"U1");
    [model closeTabAtIndex:(NSInteger)[home.tabs indexOfObjectIdenticalTo:u1]];
    Spin(0.3);
    Check(!TabTitled(home, @"U1") && strip->count() == homeCount,
          @"closing an unloaded row removes it, no tab involved");
    [e.model archiveTab:TabTitled(home, @"U2")];
    Spin(0.3);
    Check(!TabTitled(home, @"U2") && model.store.archivedTabs.count == 1 &&
              [model.store.archivedTabs.firstObject.title isEqualToString:@"U2"] &&
              strip->count() == homeCount,
          @"archiving an unloaded row (into Home's own archive)");
    // P1 (pinned, collapsed section): loads from the empty state.
    [model selectTab:TabTitled(home, @"P1")];
    WaitFor(^{ return ActiveTitle(strip) == "P1"; }, 10);
    Spin(0.3);
    Check(ActiveTitle(strip) == "P1" && strip->count() >= 1 &&
              ContentsOnURL(strip, [e.state tabWithID:TabTitled(home, @"P1").itemID].url) == 1,
          [NSString stringWithFormat:@"selecting P1 loads it from the empty state "
                                     @"(%d: %@)",
                                     strip->count(), StripTitles(strip)]);
    NSDictionary* saved = StateJSON(e);
    NSArray* titles = JSONTitles(saved, @"tabs");
    Check(![titles containsObject:@"U1"] && ![titles containsObject:@"U2"] &&
              [titles containsObject:@"W2"] && [titles containsObject:@"U3"],
          [NSString stringWithFormat:@"Xenon State follows (tabs %@)", titles]);
  }
  // Live tabs keep their item current.
  {
    // W1 is Work's: selecting it shows Work's window.
    [model selectTab:TabTitled(work, @"W1")];
    WaitFor(^{ return group.shownSpaceID != e.model.spaceID && !group.swapping; }, 10);
    FollowShownWindow(e);
    model = e.model;
    strip = e.strip;
    WaitFor(^{ return ActiveTitle(strip) == "W1"; }, 5);
    XNTab* w1 = model.store.activeTab;
    [model navigateActiveTabTo:PageURL(@"W1b", @"pink")];
    WaitFor(^{ return ActiveTitle(strip) == "W1b" && ActiveDoneLoading(strip); }, 10);
    Spin(0.5);
    XNStoredItem* item = [e.state tabWithID:w1.itemID];
    Check([PageNameOfTitle(item.title) isEqualToString:@"W1b"] &&
              [item.url containsString:@"W1b"],
          [NSString stringWithFormat:@"navigating updates the item (%@)", item.title]);
  }
  // Version 1 (ea34724) files: favorites, archive and pinned tabs migrate
  // into the profile's one space (an unmarked file's spaces fold into its
  // first); unpinned records (Chromium-session based) are dropped.
  {
    NSString* v1 =
        @"{\"version\":1,\"next_space_id\":5,\"current_space_id\":5,"
        @"\"spaces\":[{\"id\":4,\"name\":\"Alpha\",\"emoji\":\"🅰️\"},"
        @"{\"id\":5,\"name\":\"Beta\",\"emoji\":\"🅱️\",\"pinned_collapsed\":true}],"
        @"\"favorites\":[{\"id\":\"f-1\",\"url\":\"https://example.com/\",\"title\":\"FV\"}],"
        @"\"archive\":[{\"title\":\"AV\",\"url\":\"https://example.org/\",\"time\":1}],"
        @"\"tabs\":{\"t-1\":{\"space\":5,\"pinned\":true,\"url\":\"https://example.net/\","
        @"\"title\":\"PV\",\"order\":0,\"seen\":1},"
        @"\"t-2\":{\"space\":4,\"pinned\":false,\"url\":\"https://example.edu/\","
        @"\"title\":\"UV\",\"order\":1,\"seen\":1}}}";
    [e.state loadSerializedForTesting:v1];
    Spin(0.5);
    XNStoredItem* pv = [e.state tabWithID:@"t-1"];
    const NSInteger own = e.model.spaceID;
    Check(e.state.space.identifier == own && [e.state.space.name isEqualToString:@"Alpha"] &&
              e.state.favorites.count == 1 && [e.state.favorites[0].title isEqualToString:@"FV"] &&
              pv.pinned &&
              ![e.state tabWithID:@"t-2"] && e.state.archive.count == 1,
          @"version 1 state migrated into the one space (favorite, pinned tab of the other "
          @"space, archive; unpinned record dropped)");
    Check([[e.state serializedForTesting] containsString:@"\"version\": 4"],
          @"migrated state saves as version 4");
    // Version 2: one global favorite list.
    NSString* v2 =
        @"{\"version\":2,\"spaces\":[{\"id\":6,\"name\":\"One\",\"emoji\":\"1\"},"
        @"{\"id\":7,\"name\":\"Two\",\"emoji\":\"2\"}],"
        @"\"favorites\":[{\"id\":\"g-1\",\"url\":\"https://a.example/\",\"title\":\"GA\"},"
        @"{\"id\":\"g-2\",\"url\":\"https://b.example/\",\"title\":\"GB\"}],"
        @"\"tabs\":[]}";
    [e.state loadSerializedForTesting:v2];
    Spin(0.5);
    Check(e.state.favorites.count == 2,
          @"version 2 favorites (global) are the space's");
    // A live window adopts restored rows and adds its open tabs immediately.
    // Check the exact decoded record counts before any window can change them.
    XNProfileState* isolated = [[XNProfileState alloc] initPersistent:NO];
    [isolated loadSerializedForTesting:
        @R"({"version":2,"folders":[{"id":"a","parent":"b"},{"id":"b","parent":"a"}],
             "favorites":[{"id":"x","url":"https://a.example/"},{"id":"x","url":"https://b.example/"}],
             "tabs":[{"id":"x","url":"https://a.example/"},{"id":"y","url":"https://y.example/"},
                     {"id":"y","url":"https://y.example/"}]})"];
    Check(isolated.favorites.count == 1 &&
              [[isolated favoriteWithID:@"x"].url isEqual:@"https://a.example/"],
          @"restore keeps the first favorite for each ID");
    Check(isolated.tabs.count == 1 && [isolated tabWithID:@"y"] && ![isolated tabWithID:@"x"],
          @"restore keeps exactly one tab and no tab with a favorite ID");
    Check(isolated.folders.count == 2 && ![isolated folderWithID:@"b"].parentID &&
              [[isolated folderWithID:@"a"].parentID isEqual:@"b"],
          @"restore breaks a folder cycle without dropping either folder");
    // Version 3 with registry ids (phase F, two Spaces in this profile): only
    // this Space's records stay; the other one's moved to its own profile.
    NSString* v3 = [NSString
        stringWithFormat:
            @"{\"version\":3,\"bound\":true,"
            @"\"spaces\":[{\"id\":%ld,\"name\":\"Un\",\"emoji\":\"1\"},"
            @"{\"id\":99,\"name\":\"Deux\",\"emoji\":\"2\"}],"
            @"\"favorites\":[{\"id\":\"h-1\",\"url\":\"https://a.example/\",\"title\":\"HA\",\"space\":%ld},"
            @"{\"id\":\"h-2\",\"url\":\"https://b.example/\",\"title\":\"HB\",\"space\":99}],"
            @"\"tabs\":[{\"id\":\"k-1\",\"url\":\"https://c.example/\",\"space\":99}]}",
            (long)own, (long)own];
    [e.state loadSerializedForTesting:v3];
    Spin(0.5);
    Check(e.state.favorites.count == 1 && [e.state.favorites[0].title isEqualToString:@"HA"] &&
              ![e.state tabWithID:@"k-1"] && [e.state.space.name isEqualToString:@"Un"],
          @"version 3 bound state keeps only this Space's records");
  }
  Note(@"cleanup: reset Xenon state");
  ResetXenon(e);
  [e.state flush];
  Spin(1);
}

// Delete Space on real tabs: the confirmation (cancel keeps everything), its
// pages, pinned and unpinned items, favorites and archived tabs go with it,
// this window lands on the previous space, and the command bar offers it.
void RunDeleteSpace() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: delete space");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  XNBrowserWindowController* c = e.c;
  TabStripModel* strip = e.strip;
  [model navigateActiveTabTo:PageURL(@"KeepA", @"white")];
  WaitFor(^{ return ActiveTitle(strip) == "KeepA"; }, 10);
  Check(![model canDeleteSpace:model.store.space], @"the only space cannot be deleted");
  Env home = e;
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  [model addSpaceNamed:@"Doomed" emoji:@"💣"];
  Check(FollowNewSpace(e, @"Doomed"), @"Doomed's window (its own profile) is shown");
  model = e.model;
  c = e.c;
  strip = e.strip;
  XNSpace* doomed = model.store.space;
  const base::FilePath doomedPath = e.b->GetProfile()->GetPath();
  [model navigateActiveTabTo:PageURL(@"D1", @"mistyrose")];
  WaitFor(^{ return ActiveTitle(strip) == "D1"; }, 10);
  PinTab(e, model.store.activeTab);
  OpenPage(e, @"D2", @"lightcyan");
  XNTab* d3 = OpenPage(e, @"D3", @"wheat");
  XNTab* d4 = OpenPage(e, @"D4", @"azure");
  Check([model addTabToFavorites:d3 atIndex:-1], @"D3 is a favorite of Doomed");
  [model archiveTab:d4];
  Spin(0.5);
  Check(doomed.favorites.count == 1 && model.store.archivedTabs.count == 1 &&
            [model canDeleteSpace:doomed],
        @"fixture: Doomed has a favorite, an archived tab and can be deleted");
  // The command bar offers it.
  [c newTab:nil];
  c.commandBar.queryText = @"delete space";
  WaitFor(^{
    for (XNSuggestion* s in c.commandBar.suggestions) {
      if (s.kind == XNSuggestionKindCommand) return true;
    }
    return false;
  }, 10);
  BOOL offered = NO;
  for (XNSuggestion* s in c.commandBar.suggestions) {
    offered |= s.kind == XNSuggestionKindCommand && [s.title hasPrefix:@"Delete Space"];
  }
  Check(offered, @"command bar: Delete Space… is offered");
  [c dismissCommandBar];
  Spin(0.3);
  const NSUInteger itemsBefore = e.state.tabs.count;
  // Cancel leaves everything.
  [c deleteSpace:nil];
  Spin(0.4);
  NSAlert* alert = c.deleteSpaceAlert;
  Check(alert != nil && alert.buttons[0].hasDestructiveAction &&
            [alert.informativeText containsString:@"cookies"],
        @"confirmation sheet is up and says the Space's cookies and data are erased");
  [c.window endSheet:alert.window returnCode:NSAlertSecondButtonReturn];
  Spin(0.5);
  Check(model.spaceList.spaces.count == 2 && doomed.favorites.count == 1 && e.state.tabs.count == itemsBefore &&
            model.store.archivedTabs.count == 1 && XNSpaceRegistry.shared.spaces.count == 2,
        @"Cancel keeps the space, its items, favorites and archive");
  // Confirm: the window slides to Home, Home's window shows, Doomed's profile goes.
  [c deleteSpace:nil];
  Spin(0.4);
  [c.window endSheet:c.deleteSpaceAlert.window returnCode:NSAlertFirstButtonReturn];
  WaitFor(^{ return XNSpaceRegistry.shared.spaces.count == 1 && group.shownWindow == home.xw &&
                    !group.swapping; }, 15);
  Spin(1.0);
  e = home;
  model = e.model;
  c = e.c;
  strip = e.strip;
  XNSpace* only = model.spaceList.spaces.firstObject;
  Check(model.spaceList.spaces.count == 1 && model.store.space == only && ![only.name isEqualToString:@"Doomed"] &&
            model.store.archivedTabs.count == 0 &&
            group.shownWindow == home.xw && home.c.window.visible,
        @"deleted: the space and its profile's items, favorites and archive are gone; Home is shown");
  Check(WaitFor(^{ return IsProfileDirectoryMarkedForDeletion(doomedPath); }, 10),
        @"Doomed's profile directory is scheduled for deletion");
  BOOL pageLeft = NO;
  for (int i = 0; i < strip->count(); ++i) {
    NSString* t = base::SysUTF8ToNSString(base::UTF16ToUTF8(strip->GetWebContentsAt(i)->GetTitle()));
    pageLeft |= [PageNameOfTitle(t) hasPrefix:@"D"] && ![PageNameOfTitle(t) isEqualToString:@""];
  }
  Check(!pageLeft && strip->count() >= 1 && ShownWindows().size() == 1,
        @"its pages and window are closed, the Xenon window stays");
  Check(model.store.activeTab && [PageName(model.store.activeTab) isEqualToString:@"KeepA"],
        @"the neighbour's own page shows");
  NSString* raw = [e.state serializedForTesting];
  Check(![raw containsString:@"Doomed"] && ![raw containsString:@"D3"],
        @"Xenon State holds no trace of the deleted space");
  ResetXenon(e);
}

// Favorites: context menu, drag onto the row, open, Cmd+W reset, remove,
// open in new tab, reorder by drag.
// Empty state, tab history and pinned close, on real tabs: closing the shown
// tab walks the history (most recent first), then shows the empty state with
// no New Tab page; a pinned tab only closes its page; a space with nothing
// open shows the empty state; a tab can be created from it.
void RunEmptyState() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: empty state");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  XNBrowserWindowController* c = e.c;
  TabStripModel* strip = e.strip;
  [model navigateActiveTabTo:PageURL(@"EA", @"white")];
  WaitFor(^{ return ActiveTitle(strip) == "EA"; }, 10);
  OpenPage(e, @"EB", @"thistle");
  OpenPage(e, @"EC", @"honeydew");
  XNSpace* home = model.store.space;
  auto closeShown = [&] {
    NSInteger i = (NSInteger)[model.store.space.tabs indexOfObjectIdenticalTo:model.store.activeTab];
    if (i >= 0) [model closeTabAtIndex:i];
    Spin(0.4);
  };
  auto shownName = [&]() -> NSString* {
    return model.store.activeTab ? PageName(model.store.activeTab) : @"(none)";
  };
  [model selectTab:TabTitled(home, @"EA")];
  Spin(0.3);
  Check([shownName() isEqualToString:@"EA"], @"A shown (history: C, B)");
  closeShown();
  Check([shownName() isEqualToString:@"EC"], @"close A: back to C (most recent)");
  closeShown();
  Check([shownName() isEqualToString:@"EB"], @"close C: back to B");
  closeShown();
  Check(model.store.activeTab == nil && home.tabs.count == 0 && c.emptyStateVisible,
        @"history exhausted: empty state, no tab");
  Check(strip->count() == 1 && c.window != nil,
        [NSString stringWithFormat:@"no New Tab page created, the window stays (%d)",
                                   strip->count()]);
  Check(c.emptyStateView.superview != nil && !c.emptyStateView.hidden,
        @"the empty state covers the page area");
  {
    // Chromium's hit test finds nothing of the page over the empty state.
    NSView* cv = c.window.contentView;
    NSRect r = [c.emptyStateView convertRect:c.emptyStateView.bounds toView:nil];
    NSPoint mid = NSMakePoint(NSMidX(r), NSMidY(r));
    NSView* hit = [cv hitTest:[cv.superview convertPoint:mid fromView:nil]];
    Check(hit == c.pointerShield || [hit isDescendantOf:c.emptyStateView],
          @"Xenon owns the empty state (the hidden page gets no pointer)");
  }
  // Create a tab from the empty state (command bar / sidebar path).
  XNTab* created = OpenPage(e, @"ED", @"lightcyan");
  Spin(0.3);
  Check(!c.emptyStateVisible && model.store.activeTab == created && home.tabs.count == 1 &&
            strip->count() == 1,
        [NSString stringWithFormat:@"creating a tab ends the empty state (strip %d)",
                                   strip->count()]);

  // Pinned: close keeps it pinned (unloaded), history takes over.
  XNTab* pinned = OpenPage(e, @"EP", @"wheat");
  PinTab(e, pinned);
  XNTab* other = OpenPage(e, @"EQ", @"azure");
  [model selectTab:pinned];
  Spin(0.3);
  closeShown();
  Check(pinned.pinned && pinned.unloaded && home.pinnedCount == 1 && model.store.activeTab == other,
        @"closing the shown pinned tab keeps it pinned, unloaded; history shows Q");
  XNSidebarTabRow* prow = nil;
  for (XNSidebarTabRow* row in TabRows(c)) {
    if (row.tab == pinned) prow = row;
  }
  Check(prow && [prow.closeButton.toolTip containsString:@"pinned"],
        @"the pinned row closes with a minus (stays pinned)");
  [model selectTab:pinned];
  WaitFor(^{ return ActiveTitle(strip) == "EP"; }, 10);
  Spin(0.4);
  Check(!pinned.unloaded && model.store.activeTab == pinned, @"clicking the closed pinned tab reloads it");

  // A space with nothing open: switching to it shows the empty state.
  [model addSpaceNamed:@"Blank" emoji:@"⬜"];
  FollowNewSpace(e, @"Blank");  // Its own profile's window.
  model = e.model;
  c = e.c;
  strip = e.strip;
  XNSpace* blank = model.store.space;
  closeShown();  // Its New Tab page.
  Check(model.store.activeTab == nil && c.emptyStateVisible,
        [NSString stringWithFormat:@"closing the new space's only tab: empty (active %@, visible %d, "
                                   @"space %@, tabs %lu, strip %d)",
                                   model.store.activeTab.title, (int)c.emptyStateVisible,
                                   model.store.space.name,
                                   (unsigned long)model.store.space.tabs.count, strip->count()]);
  NSUInteger itemsBefore = e.state.tabs.count;
  SwitchToSpace(e, @"Home");
  model = e.model;
  c = e.c;
  strip = e.strip;
  Check(model.store.activeTab != nil && !c.emptyStateVisible, @"back in Home: its tab shows");
  SwitchToSpace(e, @"Blank");
  model = e.model;
  c = e.c;
  strip = e.strip;
  Check(model.store.activeTab == nil && c.emptyStateVisible && blank.tabs.count == 0 &&
            e.state.tabs.count == itemsBefore,
        @"switching to a space with no tab: empty state, no new tab");
  Snapshot(c.window, @"empty-state");
  SwitchToSpace(e, @"Home");
  ResetXenon(e);
}

void RunFavorites() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: favorites");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  XNBrowserWindowController* c = e.c;
  TabStripModel* strip = e.strip;
  [model navigateActiveTabTo:PageURL(@"Home0", @"white")];
  WaitFor(^{ return ActiveTitle(strip) == "Home0"; }, 10);
  XNTab* a = OpenPage(e, @"FavA", @"lightyellow");
  OpenPage(e, @"FavB", @"thistle");
  OpenPage(e, @"FavC", @"honeydew");
  Spin(0.3);
  Check(model.store.favorites.count == 0 && FavoriteTiles(c).count == 0, @"no favorites yet");

  // 1. Context menu "Add to Favorites".
  content::WebContents* aContents = nullptr;
  for (int i = 0; i < strip->count(); ++i) {
    if (base::UTF16ToUTF8(strip->GetWebContentsAt(i)->GetTitle()) == "FavA") {
      aContents = strip->GetWebContentsAt(i);
    }
  }
  NSUInteger ai = [model.store.space.tabs indexOfObjectIdenticalTo:a];
  PerformMenuItem([c.sidebar contextMenuForTabAtIndex:(NSInteger)ai],
                  @"Add to Favorites");
  Check(model.store.favorites.count == 1 && FavoriteTiles(c).count == 1 &&
            [FavoriteSummary(model) isEqualToString:@"FavA"],
        [NSString stringWithFormat:@"context menu adds FavA (%@)",
                                   FavoriteSummary(model)]);
  Check(!TabTitled(model.store.space, @"FavA") && aContents &&
            strip->GetIndexOfWebContents(aContents) != TabStripModel::kNoTab,
        @"FavA left the sidebar; its WebContents stays in the strip");
  {
    NSMenu* full = [c.sidebar contextMenuForTabAtIndex:0];
    NSInteger idx = [full indexOfItemWithTitle:@"Add to Favorites"];
    Check(idx >= 0, @"tab menu lists Add to Favorites");
  }

  // 2. Drag FavB's row onto the favorites.
  {
    XNSidebarTabRow* row = nil;
    for (XNSidebarTabRow* r in TabRows(c)) {
      if ([r.tab.title isEqualToString:@"FavB"]) {
        row = r;
      }
    }
    NSArray* tiles = FavoriteTiles(c);
    NSRect tile = RectInWindow(tiles.lastObject);
    NSPoint to = NSMakePoint(NSMaxX(tile) + 20, NSMidY(tile));
    Check(row != nil, @"FavB row found");
    if (row) {
      XNSidebarView* sidebar = c.sidebar;
      Drag(c, CenterInWindow(row), to, ^bool {
        return sidebar.tabDragTargetFavorites && sidebar.tabDragFavoriteIndex == 1;
      }, @"dragging a row over the favorites targets them (index 1)");
    }
    Check([FavoriteSummary(model) isEqualToString:@"FavA,FavB"] &&
              FavoriteTiles(c).count == 2 && !TabTitled(model.store.space, @"FavB"),
          [NSString stringWithFormat:@"drop adds FavB after FavA (%@; space %@)",
                                     FavoriteSummary(model),
                                     SpaceSummary(model.store.space)]);
    Snapshot(c.window, @"fav-01-two");
  }

  // 3. Open (click a tile): its own page, no sidebar row selected.
  [model selectTab:TabTitled(model.store.space, @"FavC")];
  WaitFor(^{ return ActiveTitle(strip) == "FavC"; }, 5);
  int count = strip->count();
  ClickAt(c, CenterInWindow(FavoriteTiles(c)[0]));
  WaitFor(^{ return ActiveTitle(strip) == "FavA"; }, 5);
  Check(ActiveTitle(strip) == "FavA" && strip->count() == count &&
            model.store.selectedFavorite == model.store.favorites[0],
        @"clicking FavA shows its page (same WebContents)");
  bool anyActiveRow = false;
  for (XNSidebarTabRow* r in TabRows(c)) {
    anyActiveRow |= r.active;
  }
  Check(!anyActiveRow, @"no sidebar row highlighted while a favorite shows");
  CommandBarOpen(c, e.b, IDC_FOCUS_LOCATION, PageURL(@"FavAMoved", @"pink"));
  WaitFor(^{ return ActiveTitle(strip) == "FavAMoved"; }, 10);
  Check(ActiveTitle(strip) == "FavAMoved" && model.store.selectedFavorite,
        @"navigating inside the favorite keeps it the favorite");

  // 4. Cmd+W resets it: page closed, back to the space's tab, tile stays.
  chrome::ExecuteCommand(e.b, IDC_CLOSE_TAB);
  Spin(0.5);
  Check(strip->count() == count - 1 && model.store.selectedFavorite == nil &&
            ActiveTitle(strip) == "FavC" && model.store.favorites.count == 2,
        [NSString stringWithFormat:@"Cmd+W closes the favorite page, back to FavC "
                                   @"(%s, %d)",
                                   ActiveTitle(strip).c_str(), strip->count()]);
  Check([model.store.favorites[0].url hasPrefix:@"data:"] &&
            [model.store.favorites[0].url containsString:@"FavA"] &&
            ![model.store.favorites[0].url containsString:@"FavAMoved"],
        @"tile back on its saved URL");
  ClickAt(c, CenterInWindow(FavoriteTiles(c)[0]));
  WaitFor(^{ return ActiveTitle(strip) == "FavA"; }, 10);
  Check(ActiveTitle(strip) == "FavA" && strip->count() == count &&
            model.store.selectedFavorite == model.store.favorites[0],
        @"clicking the reset favorite opens its saved page in a new WebContents");

  // 5. Open in New Tab: a normal tab of the current space.
  PerformMenuItem([c.sidebar contextMenuForFavorite:model.store.favorites[1]],
                  @"Open in New Tab");
  WaitFor(^{ return ActiveTitle(strip) == "FavB"; }, 10);
  Check(ActiveTitle(strip) == "FavB" && TabTitled(model.store.space, @"FavB") &&
            model.store.favorites.count == 2 && !model.store.selectedFavorite,
        @"Open in New Tab opens FavB as a space tab");

  // 6. Reorder by dragging the first tile onto the second.
  {
    NSArray* tiles = FavoriteTiles(c);
    XNSidebarView* sidebar = c.sidebar;
    Drag(c, CenterInWindow(tiles[0]), CenterInWindow(tiles[1]), ^bool {
      return sidebar.favoriteDragActive;
    }, @"dragging a tile starts a favorite drag");
    Check([FavoriteSummary(model) isEqualToString:@"FavB,FavA"],
          [NSString stringWithFormat:@"drop reorders the favorites (%@)",
                                     FavoriteSummary(model)]);
  }

  // 7. Remove from Favorites: the open page (FavA) becomes a normal tab.
  {
    XNTab* favA = nil;
    for (XNTab* f in model.store.favorites) {
      if ([f.homeTitle isEqualToString:@"FavA"]) {
        favA = f;
      }
    }
    int stripCount = strip->count();
    PerformMenuItem([c.sidebar contextMenuForFavorite:favA], @"Remove from Favorites");
    Check([FavoriteSummary(model) isEqualToString:@"FavB"] &&
              FavoriteTiles(c).count == 1 && strip->count() == stripCount &&
              TabTitled(model.store.space, @"FavA"),
          [NSString stringWithFormat:@"remove keeps the open page as a space tab "
                                     @"(%@; %@)",
                                     FavoriteSummary(model),
                                     SpaceSummary(model.store.space)]);
  }
  Snapshot(c.window, @"fav-02-end");
  ResetXenon(e);
  [e.state flush];
  Spin(0.5);
}

#pragma mark Window types and fullscreen

std::string PageBase() {
  return base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
      kPageBaseSwitch);
}

void RunJS(content::WebContents* contents, NSString* js, bool gesture) {
  if (!contents) {
    return;
  }
  content::RenderFrameHost* frame = contents->GetPrimaryMainFrame();
  const std::u16string script = base::SysNSStringToUTF16(js);
  if (gesture) {
    // A real user activation, as Chromium's own fullscreen / popup tests do.
    frame->ExecuteJavaScriptWithUserGestureForTests(
        script, base::NullCallback(), content::ISOLATED_WORLD_ID_GLOBAL);
  } else {
    frame->ExecuteJavaScriptForTests(script, base::NullCallback(),
                                     content::ISOLATED_WORLD_ID_GLOBAL);
  }
}

NSWindow* WindowOf(BrowserWindowInterface* b) {
  ui::BaseWindow* window = b ? b->GetWindow() : nullptr;
  return window ? window->GetNativeWindow().GetNativeNSWindow() : nil;
}

BrowserWindowInterface* BrowserOfType(BrowserWindowInterface::Type type) {
  for (BrowserWindowInterface* b : GetAllBrowserWindowInterfaces()) {
    if (b->GetType() == type) {
      return b;
    }
  }
  return nullptr;
}

XenonWindow* XenonWindowWhere(bool (^predicate)(XenonWindow* xw)) {
  for (XenonWindow* xw : ShownWindows()) {
    if (predicate(xw)) {
      return xw;
    }
  }
  return nullptr;
}

// No Xenon chrome in |w|: no Xenon host view in its frame view, no Xenon
// window registered for |b|, and Chromium's page is visible in it.
void CheckNoXenon(BrowserWindowInterface* b, NSString* label) {
  NSWindow* w = WindowOf(b);
  NSView* frame = w.contentView.superview;
  bool hasHost = false;
  for (NSView* v in frame.subviews) {
    hasHost |= [NSStringFromClass(v.class) hasPrefix:@"XN"];
  }
  Check(w && !XenonWindow::FromBrowser(b) && !hasHost &&
            ViewsOfClass(frame, XNSidebarView.class).count == 0,
        [NSString stringWithFormat:@"%@: no Xenon chrome (Chromium's own frame)",
                                   label]);
  NSRect page = PageRect(w);
  Check(NSWidth(page) > 100 && NSHeight(page) > 100 &&
            std::fabs(NSWidth(page) - NSWidth(w.contentView.bounds)) <= 1,
        [NSString stringWithFormat:@"%@: page visible, full window width "
                                   @"(page %@, window %@)",
                                   label, RectString(page),
                                   RectString(w.contentView.bounds)]);
}

NSData* FileBytes(NSString* path) {
  return [NSData dataWithContentsOfFile:path] ?: [NSData data];
}

// Crash reports written since the self-test started (any Xenon process).
NSArray<NSString*>* NewCrashReports() {
  NSMutableArray* found = [NSMutableArray array];
  NSString* dir = [NSHomeDirectory()
      stringByAppendingPathComponent:@"Library/Logs/DiagnosticReports"];
  for (NSString* name in [NSFileManager.defaultManager
           contentsOfDirectoryAtPath:dir
                               error:nil]) {
    if (![name hasPrefix:@"Xenon"]) {
      continue;
    }
    NSDictionary* attrs = [NSFileManager.defaultManager
        attributesOfItemAtPath:[dir stringByAppendingPathComponent:name]
                         error:nil];
    if ([attrs.fileModificationDate compare:g_start] == NSOrderedDescending) {
      [found addObject:name];
    }
  }
  return found;
}

// Cmd+1...9, Ctrl+Tab / Ctrl+Shift+Tab: sidebar order of the current space
// (pinned, then unpinned); a favorite's hidden page in the strip never counts.
void RunTabNumberScenario(Env& e) {
  Note(@"scenario: Cmd+1...9 / Ctrl+Tab follow the sidebar");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  TabStripModel* strip = e.strip;
  [model navigateActiveTabTo:PageURL(@"N0", @"white")];
  WaitFor(^{ return ActiveTitle(strip) == "N0" && ActiveDoneLoading(strip); }, 10);
  XNTab* fav = OpenPage(e, @"NF", @"lightyellow");
  OpenPage(e, @"NA", @"thistle");
  OpenPage(e, @"NB", @"honeydew");
  XNTab* pinned = OpenPage(e, @"NP", @"lavender");
  PinTab(e, pinned);
  [model addTabToFavorites:fav atIndex:-1];
  Spin(0.4);
  Check(model.store.favorites.count == 1 && strip->count() == 5,
        [NSString stringWithFormat:@"favorite page hidden but in the strip "
                                   @"(strip %@, sidebar %@)",
                                   StripTitles(strip),
                                   SpaceSummary(model.store.space)]);
  BrowserWindowInterface* b = e.b;
  auto select = [&](int command, const char* want, NSString* label) {
    chrome::ExecuteCommand(b, command);
    std::string w = want;
    WaitFor(^{ return ActiveTitle(strip) == w; }, 2);
    Check(ActiveTitle(strip) == want && !model.store.selectedFavorite,
          [NSString stringWithFormat:@"%@ selects %s (got %s; sidebar %@)", label,
                                     want, ActiveTitle(strip).c_str(),
                                     SpaceSummary(model.store.space)]);
  };
  select(IDC_SELECT_TAB_0, "NP", @"Cmd+1 (pinned first)");
  select(IDC_SELECT_TAB_1, "N0", @"Cmd+2");
  select(IDC_SELECT_TAB_2, "NA", @"Cmd+3 (skips the hidden favorite)");
  select(IDC_SELECT_TAB_3, "NB", @"Cmd+4");
  select(IDC_SELECT_LAST_TAB, "NB", @"Cmd+9 (last sidebar tab)");
  select(IDC_SELECT_NEXT_TAB, "NP", @"Ctrl+Tab wraps to the first sidebar tab");
  select(IDC_SELECT_PREVIOUS_TAB, "NB", @"Ctrl+Shift+Tab wraps back");
  chrome::ExecuteCommand(b, IDC_SELECT_TAB_7);
  Spin(0.2);
  Check(ActiveTitle(strip) == "NB",
        @"Cmd+8 past the end does nothing (no hidden favorite either)");
  ResetXenon(e);
}

// A key press through the window's real key-equivalent path (Chromium's
// CommandDispatcher: views accelerators for extension commands, the main menu
// and the hidden shortcuts, then Browser commands). Never through the window
// server.
bool PressKey(NSWindow* w, NSString* chars, unsigned short code,
              NSEventModifierFlags flags) {
  NSEvent* e = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                location:NSZeroPoint
                           modifierFlags:flags
                               timestamp:NSProcessInfo.processInfo.systemUptime
                            windowNumber:w.windowNumber
                                 context:nil
                              characters:chars
             charactersIgnoringModifiers:chars.lowercaseString
                               isARepeat:NO
                                 keyCode:code];
  bool handled = [w performKeyEquivalent:e];
  Spin(0.3);
  return handled;
}

int ContentsOnTitle(TabStripModel* strip, const char* title) {
  int n = 0;
  for (int i = 0; i < strip->count(); ++i) {
    n += base::UTF16ToUTF8(strip->GetWebContentsAt(i)->GetTitle()) == title;
  }
  return n;
}

NSString* SidebarTitles(XNSpace* space) {
  NSMutableArray* parts = [NSMutableArray array];
  for (XNTab* tab in space.tabs) {
    [parts addObject:PageName(tab)];
  }
  return [parts componentsJoinedByString:@","];
}

NSMenuItem* MenuItemTitled(NSMenu* menu, NSString* title) {
  NSInteger i = [menu indexOfItemWithTitle:title];
  return i >= 0 ? [menu itemAtIndex:i] : nil;
}

gfx::Rect ScreenRectOfNSView(NSView* view) {
  return gfx::ScreenRectFromNSRect(
      [view.window convertRectToScreen:RectInWindow(view)]);
}

// The Xenon toolbar's screen rect.
gfx::Rect ToolbarScreenRect(XNBrowserWindowController* c) {
  return ScreenRectOfNSView(c.toolbar);
}

constexpr NSEventModifierFlags kCmd = NSEventModifierFlagCommand;
constexpr NSEventModifierFlags kShift = NSEventModifierFlagShift;
constexpr NSEventModifierFlags kCtrl = NSEventModifierFlagControl;
constexpr NSEventModifierFlags kOpt = NSEventModifierFlagOption;

NSString* FnKey(unichar key) {
  return [NSString stringWithFormat:@"%C", key];
}

// Extension with an `_execute_action` command (popup) and a named command
// (sets the badge), written to a temp dir and loaded unpacked.
NSString* WriteCommandExtension() {
  NSString* dir = [NSTemporaryDirectory()
      stringByAppendingPathComponent:@"xenon-test-ext-commands"];
  [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
  [NSFileManager.defaultManager createDirectoryAtPath:dir
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:nil];
  NSDictionary* manifest = @{
    @"manifest_version" : @3,
    @"name" : @"Xenon Command Extension",
    @"version" : @"1.0",
    @"action" : @{
      @"default_title" : @"Xenon Command Extension",
      @"default_popup" : @"popup.html"
    },
    @"background" : @{@"service_worker" : @"bg.js"},
    @"commands" : @{
      @"_execute_action" : @{
        @"suggested_key" : @{@"mac" : @"Command+Shift+K"},
        @"description" : @"Open the popup"
      },
      @"mark" : @{
        @"suggested_key" : @{@"mac" : @"MacCtrl+Shift+U"},
        @"description" : @"Set the badge"
      }
    }
  };
  [[NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil]
      writeToFile:[dir stringByAppendingPathComponent:@"manifest.json"]
       atomically:YES];
  [@"<html><body style='width:120px;height:60px'>cmd popup</body></html>"
      writeToFile:[dir stringByAppendingPathComponent:@"popup.html"]
       atomically:YES
         encoding:NSUTF8StringEncoding
            error:nil];
  [@"chrome.commands.getAll(cs => chrome.action.setBadgeText({text:"
   @" cs.map(c => c.shortcut || '-').join('|')}));"
   @"chrome.commands.onCommand.addListener(c => { if (c !== 'mark') return;"
   @" chrome.action.setBadgeText({text: 'MK'});"
   // Then, as Bitwarden does on every tab update: re-set the same icon and
   // badge over and over (40 x 50 ms). The toolbar must not redraw for it.
   @" const cv = new OffscreenCanvas(16, 16); const g = cv.getContext('2d');"
   @" g.fillStyle = '#1a73e8'; g.fillRect(2, 2, 12, 12);"
   @" const img = g.getImageData(0, 0, 16, 16); let n = 0;"
   @" const t = setInterval(() => { chrome.action.setIcon({imageData: img});"
   @" chrome.action.setBadgeText({text: 'MK'}); if (++n >= 40) clearInterval(t); }, 50);"
   @" });"
      writeToFile:[dir stringByAppendingPathComponent:@"bg.js"]
       atomically:YES
         encoding:NSUTF8StringEncoding
            error:nil];
  return dir;
}

// Keyboard shortcuts through the real accelerator path, Xenon's menu items in
// Chromium's menu bar, extension commands and the bubble anchors.
void RunShortcutScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: keyboard shortcuts (key equivalents)");
  ResetXenon(e);
  NSWindow* w = e.c.window;
  id<XNBrowserModelProtocol> model = e.model;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  ChromiumServices* services = e.model.services;
  [model navigateActiveTabTo:PageURL(@"S0", @"white")];
  WaitFor(^{ return ActiveTitle(strip) == "S0" && ActiveDoneLoading(strip); }, 10);
  XNTab* fav = OpenPage(e, @"SF", @"lightyellow");
  OpenPage(e, @"SA", @"thistle");
  OpenPage(e, @"SB", @"honeydew");
  [model addTabToFavorites:fav atIndex:-1];
  Spin(0.4);
  Check(model.store.favorites.count == 1 && strip->count() == 4 &&
            [SidebarTitles(model.store.space) isEqualToString:@"S0,SA,SB"],
        [NSString stringWithFormat:@"setup: sidebar S0,SA,SB, favorite hidden in the "
                                   @"strip (%@ / %@)", SidebarTitles(model.store.space),
                                   StripTitles(strip)]);
  auto active = ^{ return base::SysUTF8ToNSString(ActiveTitle(strip)); };
  auto expect = ^(NSString* want, NSString* label) {
    WaitFor(^{ return [active() isEqualToString:want]; }, 2);
    Check([active() isEqualToString:want] && !model.store.selectedFavorite,
          [NSString stringWithFormat:@"%@ -> %@ (got %@)", label, want, active()]);
  };
  [model selectTabAtIndex:0];
  Spin(0.3);
  // ⌃⇥ is Xenon's recent-tab switcher (phase tab-switcher); ⌃PgDn / ⌃PgUp
  // are Chromium's sidebar-order keys.
  Check(PressKey(w, FnKey(NSPageDownFunctionKey), 121, kCtrl), @"Ctrl+PgDn is handled");
  expect(@"SA", @"Ctrl+PgDn skips the hidden favorite");
  PressKey(w, FnKey(NSPageDownFunctionKey), 121, kCtrl);
  expect(@"SB", @"Ctrl+PgDn");
  PressKey(w, FnKey(NSPageDownFunctionKey), 121, kCtrl);
  expect(@"S0", @"Ctrl+PgDn wraps within the space");
  PressKey(w, FnKey(NSPageUpFunctionKey), 116, kCtrl);
  expect(@"SB", @"Ctrl+PgUp wraps back");
  PressKey(w, FnKey(NSRightArrowFunctionKey), 124, kCmd | kOpt);
  expect(@"S0", @"Cmd+Opt+Right = next tab");
  PressKey(w, FnKey(NSLeftArrowFunctionKey), 123, kCmd | kOpt);
  expect(@"SB", @"Cmd+Opt+Left = previous tab");
  PressKey(w, @"}", 30, kCmd | kShift);
  expect(@"S0", @"Cmd+Shift+] = next tab");
  PressKey(w, @"{", 33, kCmd | kShift);
  expect(@"SB", @"Cmd+Shift+[ = previous tab");
  PressKey(w, @"2", 19, kCmd);
  expect(@"SA", @"Cmd+2 = second sidebar tab (the favorite does not count)");
  PressKey(w, @"9", 25, kCmd);
  expect(@"SB", @"Cmd+9 = last sidebar tab");

  // Move Tab Next / Previous (Ctrl+Shift+PgDn / PgUp) move in the sidebar.
  // (The synthesized key resolves to Ctrl+PgDn = next tab in Chromium's key
  // matching here, so the move runs through its command, as the menu would.)
  [model selectTabAtIndex:1];
  expect(@"SA", @"select the second tab");
  chrome::ExecuteCommand(b, IDC_MOVE_TAB_NEXT);
  Spin(0.4);
  Check([SidebarTitles(model.store.space) isEqualToString:@"S0,SB,SA"] &&
            [active() isEqualToString:@"SA"],
        [NSString stringWithFormat:@"Move Tab Next moves the tab down the sidebar "
                                   @"(%@)", SidebarTitles(model.store.space)]);
  chrome::ExecuteCommand(b, IDC_MOVE_TAB_PREVIOUS);
  Spin(0.4);
  Check([SidebarTitles(model.store.space) isEqualToString:@"S0,SA,SB"] &&
            [active() isEqualToString:@"SA"],
        [NSString stringWithFormat:@"Move Tab Previous moves it back (%@)",
                                   SidebarTitles(model.store.space)]);

  // Pin / unpin (Tab > Pin Tab) acts on the sidebar item.
  chrome::ExecuteCommand(b, IDC_WINDOW_PIN_TAB);
  Spin(0.3);
  Check(model.store.activeTab.pinned && model.store.space.pinnedCount == 1,
        @"Pin Tab pins the sidebar tab");
  chrome::ExecuteCommand(b, IDC_WINDOW_PIN_TAB);
  Spin(0.3);
  Check(!model.store.activeTab.pinned, @"Pin Tab again unpins it");

  // Close Other Tabs only closes this space's tabs: the favorite's page and
  // other spaces keep theirs.
  // (Other Spaces are other profiles and windows: never touched here.)
  if (XNTab* sa = TabTitled(model.store.space, @"SA")) {
    [model selectTab:sa];
  }
  Spin(0.2);
  chrome::ExecuteCommand(b, IDC_WINDOW_CLOSE_OTHER_TABS);
  Spin(0.5);
  Check([SidebarTitles(model.store.space) isEqualToString:@"SA"] &&
            model.store.favorites.count == 1 && ContentsOnTitle(strip, "SF") == 1,
        [NSString stringWithFormat:@"Close Other Tabs: this space only (%@, favorite page kept)",
                                   SidebarTitles(model.store.space)]);

  // Cmd+D toggles the bookmark star (Chromium's bubble would anchor at the
  // hidden toolbar); Cmd+Shift+A opens the command bar.
  GURL url = strip->GetActiveWebContents()->GetLastCommittedURL();
  if (services->IsBookmarked(url)) {
    [model toggleBookmarkOnActiveTab];
    Spin(0.2);
  }
  PressKey(w, @"d", 2, kCmd);
  Check(services->IsBookmarked(url) && !BookmarkBubbleView::bookmark_bubble(),
        @"Cmd+D bookmarks the page through the star (no Chromium bubble)");
  PressKey(w, @"d", 2, kCmd);
  // Review fix: the star is gone, so a second Cmd+D must not silently delete
  // the bookmark it cannot show (Bookmark This Tab only ever adds).
  Check(services->IsBookmarked(url), @"Cmd+D again keeps the bookmark (add-only)");
  PressKey(w, @"A", 0, kCmd | kShift);
  Check(e.c.commandBar != nil, @"Cmd+Shift+A opens the command bar (tab search)");
  [e.c dismissCommandBar];
  Spin(0.3);
  PressKey(w, @"t", 17, kCmd);
  Check(e.c.commandBar != nil && e.c.commandBar.mode == XNCommandBarModeNewTab,
        @"Cmd+T opens the command bar");
  [e.c dismissCommandBar];
  Spin(0.3);

  Note(@"scenario: Xenon menu items in Chromium's menu bar");
  {
    NSMenu* bar = NSApp.mainMenu;
    NSInteger tabIndex = -1, spacesIndex = -1;
    for (NSInteger i = 0; i < bar.numberOfItems; ++i) {
      NSMenuItem* top = [bar itemAtIndex:i];
      if (top.tag == IDC_TAB_MENU) tabIndex = i;
      if ([top.title isEqualToString:@"Spaces"]) spacesIndex = i;
    }
    Check(tabIndex >= 0 && spacesIndex == tabIndex + 1,
          [NSString stringWithFormat:@"\"Spaces\" menu follows the Tab menu (%ld, %ld)",
                                     (long)spacesIndex, (long)tabIndex]);
    int spacesMenus = 0;
    for (NSMenuItem* top in bar.itemArray) {
      spacesMenus += [top.title isEqualToString:@"Spaces"];
    }
    Check(spacesMenus == 1, @"Xenon's menu items are installed once");
    NSMenu* spaces = spacesIndex >= 0 ? [bar itemAtIndex:spacesIndex].submenu : nil;
    struct Expect {
      NSString* title;
      SEL action;
      NSString* key;
      NSEventModifierFlags mask;
    };
    const Expect items[] = {
        {@"New Space…", @selector(newSpace:), @"n", kCmd | kCtrl},
        {@"Rename Space…", @selector(renameSpace:), @"", kCmd},
        {@"Next Space", @selector(selectNextSpace:),
         FnKey(NSRightArrowFunctionKey), kCmd | kCtrl},
        {@"Previous Space", @selector(selectPreviousSpace:),
         FnKey(NSLeftArrowFunctionKey), kCmd | kCtrl},
        {@"Select Space 1", @selector(selectSpaceByNumber:), @"1", kCtrl},
        {@"Select Space 9", @selector(selectSpaceByNumber:), @"9", kCtrl},
    };
    for (const Expect& x : items) {
      NSMenuItem* item = MenuItemTitled(spaces, x.title);
      Check(item && item.action == x.action && item.target == nil &&
                [item.keyEquivalent isEqualToString:x.key] &&
                (item.keyEquivalentModifierMask &
                 NSEventModifierFlagDeviceIndependentFlagsMask) == x.mask,
            [NSString stringWithFormat:@"Spaces > %@: action, key equivalent", x.title]);
    }
    // No clash with Chromium's own key equivalents.
    int clashes = 0;
    for (NSMenuItem* item in spaces.itemArray) {
      if (!item.keyEquivalent.length) continue;
      for (NSMenuItem* top in bar.itemArray) {
        if (top == [bar itemAtIndex:spacesIndex]) continue;
        for (NSMenuItem* other in top.submenu.itemArray) {
          clashes += other.keyEquivalent.length &&
                     [other.keyEquivalent isEqualToString:item.keyEquivalent] &&
                     other.keyEquivalentModifierMask == item.keyEquivalentModifierMask;
        }
      }
    }
    Check(clashes == 0, @"no Spaces key equivalent clashes with another menu item");

    NSMenuItem* viewTop = nil;
    NSMenuItem* historyTop = nil;
    NSMenuItem* tabTop = [bar itemAtIndex:tabIndex];
    for (NSMenuItem* top in bar.itemArray) {
      if (top.tag == IDC_VIEW_MENU) viewTop = top;
      if (top.tag == IDC_HISTORY_MENU) historyTop = top;
    }
    // The item's title follows the state (validateMenuItem:): Hide / Show.
    NSMenuItem* sidebarItem = MenuItemTitled(viewTop.submenu, @"Hide Sidebar") ?:
                              MenuItemTitled(viewTop.submenu, @"Show Sidebar") ?:
                              MenuItemTitled(viewTop.submenu, @"Toggle Sidebar");
    {
      NSMutableArray* viewTitles = [NSMutableArray array];
      for (NSMenuItem* item in viewTop.submenu.itemArray) {
        [viewTitles addObject:[NSString stringWithFormat:@"%@[%@/%lx/%@]", item.title, item.keyEquivalent,
                                                         (unsigned long)item.keyEquivalentModifierMask,
                                                         NSStringFromSelector(item.action)]];
      }
      Note([NSString stringWithFormat:@"View menu: %@", [viewTitles componentsJoinedByString:@", "]]);
    }
    Check(sidebarItem && sidebarItem.action == @selector(toggleSidebar:) &&
              [sidebarItem.keyEquivalent isEqualToString:@"s"] &&
              (sidebarItem.keyEquivalentModifierMask &
               NSEventModifierFlagDeviceIndependentFlagsMask) == (kCmd | kCtrl),
          @"View > Toggle Sidebar (Ctrl+Cmd+S)");
    NSMenuItem* archived = MenuItemTitled(historyTop.submenu, @"Recently Archived");
    Check(archived && archived.submenu && archived.submenu.delegate,
          @"History > Recently Archived submenu");
    NSMenuItem* archiveTab = MenuItemTitled(tabTop.submenu, @"Archive Tab");
    Check(archiveTab && archiveTab.action == @selector(archiveTab:),
          @"Tab > Archive Tab");
    // Chromium's own items are not duplicated.
    int pin = 0, copyUrl = 0, openLocation = 0;
    for (NSMenuItem* top in bar.itemArray) {
      for (NSMenuItem* item in top.submenu.itemArray) {
        pin += item.tag == IDC_WINDOW_PIN_TAB;
        copyUrl += item.tag == IDC_COPY_URL;
        openLocation += item.tag == IDC_FOCUS_LOCATION;
      }
    }
    Check(pin == 1 && copyUrl <= 1 && openLocation <= 1,
          @"Pin Tab / Copy URL / Open Location stay Chromium's single items");

    // Validate and trigger through the responder-chain actions. A second
    // Space is a second profile: its own window in this window's group.
    XNBrowserWindowController* c = e.c;
    XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
    const NSInteger homeID = e.model.spaceID;
    [model addSpaceNamed:@"SpaceTwo" emoji:@"2"];
    WaitFor(^{ return group.shownSpaceID != homeID && !group.swapping; }, 25);
    const NSInteger twoID = group.shownSpaceID;
    [group showSpaceNow:homeID];
    WaitFor(^{ return group.shownSpaceID == homeID && !group.swapping; }, 5);
    Spin(0.3);
    NSMenuItem* select2 = nil;
    NSMenuItem* select1 = nil;
    for (NSMenuItem* item in spaces.itemArray) {
      if ([item.title isEqualToString:@"Select Space 2"]) select2 = item;
      if ([item.title isEqualToString:@"Select Space 1"]) select1 = item;
    }
    Check([c validateMenuItem:select1] && [c validateMenuItem:select2] &&
              model.spaceList.spaces.count == 2 && twoID != homeID,
          @"Select Space n enabled for the existing spaces");
    NSMenuItem* select5 = nil;
    for (NSMenuItem* item in spaces.itemArray) {
      if ([item.title isEqualToString:@"Select Space 5"]) select5 = item;
    }
    Check(![c validateMenuItem:select5] && select5.hidden,
          @"Select Space 5 is disabled and hidden with two spaces");
    Check(![c validateMenuItem:MenuItemTitled(spaces, @"Previous Space")] == (model.spaceList.currentSpaceIndex == 0),
          @"Previous Space validates against the current space");
    [NSApp sendAction:select2.action to:c from:select2];
    WaitFor(^{ return group.shownSpaceID == twoID && !group.swapping; }, 10);
    XNBrowserWindowController* c2 = group.shownWindow ? group.shownWindow->controller() : nil;
    Check(group.shownSpaceID == twoID && c2.model.spaceList.currentSpaceIndex == 1,
          @"Select Space 2 switches to space 2 (its window)");
    Check([c2 validateMenuItem:MenuItemTitled(spaces, @"Previous Space")] &&
              ![c2 validateMenuItem:MenuItemTitled(spaces, @"Next Space")],
          @"Next / Previous Space validate (last space)");
    [NSApp sendAction:MenuItemTitled(spaces, @"Previous Space").action
                   to:c2
                 from:MenuItemTitled(spaces, @"Previous Space")];
    WaitFor(^{ return group.shownSpaceID == homeID && !group.swapping; }, 10);
    Check(group.shownSpaceID == homeID && model.spaceList.currentSpaceIndex == 0,
          @"Previous Space switches back");
    [NSApp sendAction:MenuItemTitled(spaces, @"Next Space").action
                   to:c
                 from:MenuItemTitled(spaces, @"Next Space")];
    WaitFor(^{ return group.shownSpaceID == twoID && !group.swapping; }, 10);
    Check(group.shownSpaceID == twoID, @"Next Space switches forward");
    [group showSpaceNow:homeID];
    WaitFor(^{ return group.shownSpaceID == homeID && !group.swapping; }, 5);
    Spin(0.3);

    // Rename (the model call the sheet makes).
    XNSpace* current = model.store.space;
    [model renameSpace:current to:@"  Renamed  "];
    WaitFor(^{ return [model.store.space.name isEqualToString:@"Renamed"]; }, 3);
    Check([model.store.space.name isEqualToString:@"Renamed"],
          @"Rename Space renames (trimmed)");
    [model renameSpace:model.store.space to:@"   "];
    Spin(0.2);
    Check([model.store.space.name isEqualToString:@"Renamed"],
          @"a blank name is ignored");
    Check([c validateMenuItem:MenuItemTitled(spaces, @"Rename Space…")] &&
              [c validateMenuItem:MenuItemTitled(spaces, @"New Space…")],
          @"New / Rename Space validate in a normal window");

    // Toggle Sidebar.
    BOOL visible = c.sidebarVisible;
    [c validateMenuItem:sidebarItem];
    Check([sidebarItem.title isEqualToString:visible ? @"Hide Sidebar" : @"Show Sidebar"],
          @"Toggle Sidebar title follows the state");
    [NSApp sendAction:sidebarItem.action to:c from:sidebarItem];
    Spin(0.6);
    Check(c.sidebarVisible != visible, @"Toggle Sidebar toggles");
    [NSApp sendAction:sidebarItem.action to:c from:sidebarItem];
    Spin(0.6);
    Check(c.sidebarVisible == visible, @"and toggles back");

    // Archive Tab (not for pinned tabs) and Recently Archived.
    XNTab* victim = model.store.activeTab;
    NSUInteger archivedBefore = model.store.archivedTabs.count;
    Check([c validateMenuItem:archiveTab], @"Archive Tab enabled for a normal tab");
    [NSApp sendAction:archiveTab.action to:c from:archiveTab];
    Spin(0.5);
    Check(model.store.archivedTabs.count == archivedBefore + 1 &&
              [model.store.archivedTabs.firstObject.url isEqualToString:victim.url],
          @"Archive Tab archives the active tab");
    NSMenu* archivedMenu = [[NSMenu alloc] init];
    [c populateArchivedTabsMenu:archivedMenu];
    Check(archivedMenu.numberOfItems >= 1 &&
              [archivedMenu itemAtIndex:0].action == @selector(reopenArchivedTab:),
          @"Recently Archived lists the archived tab");
    [model selectTabAtIndex:0];
    Spin(0.2);
    [model togglePinOnActiveTab];
    Spin(0.3);
    Check(![c validateMenuItem:archiveTab], @"Archive Tab disabled for a pinned tab");
  }

  Note(@"scenario: bubbles Chromium opens anchor at Xenon's toolbar");
  {
    XNBrowserWindowController* c = e.c;
    gfx::Rect toolbar = ToolbarScreenRect(c);
    gfx::Rect lock = ScreenRectOfNSView(c.toolbar.omnibox.securityButton);
    Check(!toolbar.IsEmpty() && !lock.IsEmpty() && toolbar.Contains(lock),
          [NSString stringWithFormat:@"the lock %s is inside the toolbar %s",
                                     lock.ToString().c_str(),
                                     toolbar.ToString().c_str()]);
    auto bubbleRect = [](bubble_anchor_util::AnchorConfiguration config) {
      views::View* view = config.anchor.GetIfView();
      return view ? view->GetAnchorBoundsInScreen() : gfx::Rect();
    };
    gfx::Rect pageInfo = bubbleRect(bubble_anchor_util::GetPageInfoAnchorConfiguration(b));
    Check(pageInfo == lock && toolbar.Contains(pageInfo),
          [NSString stringWithFormat:@"page info anchor %s is the lock, inside the "
                                     @"toolbar", pageInfo.ToString().c_str()]);
    gfx::Rect permission = bubbleRect(
        bubble_anchor_util::GetPermissionPromptBubbleAnchorConfiguration(
            strip->GetActiveWebContents()));
    Check(permission == lock && toolbar.Contains(permission),
          [NSString stringWithFormat:@"permission prompt anchor %s is the lock, "
                                     @"inside the toolbar",
                                     permission.ToString().c_str()]);
    gfx::Rect appMenu = bubbleRect(bubble_anchor_util::GetAppMenuAnchorConfiguration(b));
    Check(!appMenu.IsEmpty() && toolbar.Contains(appMenu),
          [NSString stringWithFormat:@"app menu style anchor %s is inside the "
                                     @"toolbar", appMenu.ToString().c_str()]);
    // The anchor follows the control, not a stale rect.
    views::View* live = bubble_anchor_util::GetPageInfoAnchorConfiguration(b)
                            .anchor.GetIfView();
    NSRect frame = w.frame;
    [w setFrameOrigin:NSMakePoint(frame.origin.x + 40, frame.origin.y)];
    Spin(0.2);
    Check(live && live->GetAnchorBoundsInScreen().x() == lock.x() + 40,
          @"the anchor follows the window when it moves");
    [w setFrameOrigin:frame.origin];
    Spin(0.2);

    // Chromium's own page info dialog path (what permission "site settings"
    // links and the like use): a real bubble hangs under the lock icon, not
    // at the window's top-left corner.
    OpenPage(e, @"PageInfoPage", @"azure");
    ShowPageInfoDialog(strip->GetActiveWebContents(), base::DoNothing(),
                       bubble_anchor_util::Anchor::kLocationBar);
    WaitFor(^{ return PageInfoBubbleViewBase::GetPageInfoBubbleForTesting(strip->GetActiveWebContents()) != nullptr; }, 5);
    if (views::BubbleDialogDelegateView* bubbleView =
            PageInfoBubbleViewBase::GetPageInfoBubbleForTesting(strip->GetActiveWebContents())) {
      gfx::Rect anchor = bubbleView->GetAnchorRect();
      lock = ScreenRectOfNSView(c.toolbar.omnibox.securityButton);  // Layout moved.
      Check(anchor == lock && toolbar.Contains(anchor),
            [NSString stringWithFormat:@"Chromium's page info bubble anchors at the "
                                       @"lock %s (inside the toolbar)",
                                       anchor.ToString().c_str()]);
      NSWindow* bubbleWindow =
          bubbleView->GetWidget()->GetNativeWindow().GetNativeNSWindow();
      NSRect lockNS = [w convertRectToScreen:RectInWindow(c.toolbar.omnibox.securityButton)];
      NSRect bf = bubbleWindow.frame;
      Check(NSMaxY(bf) <= NSMinY(lockNS) + 12 && NSMaxY(bf) >= NSMinY(lockNS) - 60 &&
                NSMinX(bf) < NSMaxX(lockNS) + 4 && NSMaxX(bf) > NSMinX(lockNS),
            [NSString stringWithFormat:@"the bubble window %@ hangs just under the "
                                       @"lock %@", NSStringFromRect(bf),
                                       NSStringFromRect(lockNS)]);
      SnapshotWindows(@[ w, bubbleWindow ], @"10-page-info-anchor");
      bubbleView->GetWidget()->CloseNow();
      Spin(0.3);
    } else {
      Check(false, @"Chromium's page info dialog opened");
    }
    // Zoom bubble (best effort: it needs an active window to stay open).
    ZoomBubbleCoordinator* zoom = ZoomBubbleCoordinator::From(b);
    if (zoom) {
      zoom->Show(strip->GetActiveWebContents(),
                 LocationBarBubbleDelegateView::USER_GESTURE);
      Spin(0.3);
      if (ZoomBubbleView* bubbleView = zoom->bubble()) {
        gfx::Rect anchor = bubbleView->GetAnchorRect();
        Check(anchor == lock, [NSString stringWithFormat:@"zoom bubble anchors at the "
                                                         @"lock (%s)",
                                                         anchor.ToString().c_str()]);
        zoom->Hide();
      } else {
        Note(@"zoom bubble did not stay open without an active window: not checked");
      }
    }
    chrome::ExecuteCommand(b, IDC_ZOOM_NORMAL);
    Spin(0.3);

    // Native sheets / constrained dialogs hang below Xenon's strip.
    if (BrowserView* bv = BrowserView::GetBrowserViewForBrowser(b)) {
      int top = bv->GetWebContentsModalDialogHost()->GetDialogPosition(gfx::Size()).y();
      const int stripBottom = (int)std::lround(c.webContentsInsets.top);
      Check(top >= stripBottom - 4 && top <= stripBottom,
            [NSString stringWithFormat:@"dialog top %d is just under the strip (%d)",
                                       top, stripBottom]);
    }
  }

  Note(@"scenario: extension commands (_execute_action, named command)");
  {
    XNBrowserWindowController* c = e.c;
    // Routing alone: any action id anchors at the toolbar's puzzle button.
    views::View* anchor = ExtensionPopupAnchorView(b, "no-such-extension");
    gfx::Rect puzzle = ScreenRectOfNSView(c.toolbar.puzzleButton);
    Check(anchor && anchor->GetAnchorBoundsInScreen() == puzzle &&
              ToolbarScreenRect(c).Contains(puzzle),
          @"unpinned action popups anchor at Xenon's puzzle button");
    NSString* dir = WriteCommandExtension();
    // Unpacked extensions need developer mode (test profile only).
    b->GetProfile()->GetPrefs()->SetBoolean(prefs::kExtensionsUIDeveloperMode, true);
    extensions::UnpackedInstaller::Create(b->GetProfile())
        ->Load(base::FilePath(base::SysNSStringToUTF8(dir)));
    NSString* const name = @"Xenon Command Extension";
    bool loaded = WaitFor(^{ return ExtensionNamed(model, name) != nil; }, 10);
    if (!loaded) {
      auto* registry = extensions::ExtensionRegistry::Get(b->GetProfile());
      for (const auto& ext : registry->GenerateInstalledExtensionsSet()) {
        Note([NSString stringWithFormat:@"installed: %s (%s) enabled=%d",
                                        ext->name().c_str(), ext->id().c_str(),
                                        registry->enabled_extensions().Contains(ext->id())]);
      }
      for (XNExtensionAction* a in model.store.extensionActions) {
        Note([NSString stringWithFormat:@"action: %@", a.name]);
      }
      if (const auto* errors = extensions::LoadErrorReporter::GetInstance()->GetErrors()) {
        for (const auto& err : *errors) {
          Note([NSString stringWithFormat:@"extension load error: %s",
                                          base::UTF16ToUTF8(err).c_str()]);
        }
      }
    }
    Check(loaded, @"command test extension loaded (unpacked)");
    if (loaded) {
      XNExtensionAction* ext = ExtensionNamed(model, name);
      std::string id = base::SysNSStringToUTF8(ext.identifier);
      Spin(1.5);  // Service worker + command registration.
      // Named command: sets the badge.
      WaitFor(^{ return ExtensionNamed(model, name).badgeText.length > 0; }, 5);
      Note([NSString stringWithFormat:@"assigned shortcuts (chrome.commands.getAll): %@",
                                      ExtensionNamed(model, name).badgeText]);
      PressKey(w, @"U", 32, kCtrl | kShift);
      bool badge = WaitFor(^{
        return [ExtensionNamed(model, name).badgeText isEqualToString:@"MK"];
      }, 8);
      Check(badge, @"Ctrl+Shift+U runs the named command (chrome.commands.onCommand)");
      // No blink: the same icon and badge set again and again keep the
      // button's image and badge view (no toolbar rebuild).
      if (badge) {
        const bool wasPinned = ExtensionNamed(model, name).pinned;
        if (!wasPinned) {
          services->SetExtensionPinned(id, true);
        }
        auto findButton = ^XNExtensionButton* {
          for (NSButton* bb in c.toolbar.extensionButtons) {
            if ([bb.identifier isEqualToString:ext.identifier] &&
                [bb isKindOfClass:XNExtensionButton.class]) {
              return (XNExtensionButton*)bb;
            }
          }
          return nil;
        };
        WaitFor(^{ return findButton() != nil && ExtensionNamed(model, name).icon != nil; }, 3);
        Spin(0.3);  // The first setIcon calls land.
        XNExtensionButton* eb = findButton();
        NSImage* image0 = eb.image;
        XNExtensionBadgeView* badge0 = eb.badgeView;
        NSImage* icon0 = ExtensionNamed(model, name).icon;
        const NSUInteger reloads0 = c.toolbar.extensionReloadCount;
        Spin(1.0);
        XNExtensionButton* eb1 = findButton();
        // (Toolbar reloads may still happen: the "spin" fixture changes its
        // badge every 40 ms. This button must not change.)
        Check(eb && eb1 == eb && eb.image == image0 && badge0 && eb.badgeView == badge0 &&
                  ExtensionNamed(model, name).icon == icon0,
              [NSString stringWithFormat:@"extension: re-setting the same icon / badge keeps the button "
                                         @"as is (image same %d, badge same %d, icon same %d, toolbar reloads %lu)",
                                         eb.image == image0, eb.badgeView == badge0,
                                         ExtensionNamed(model, name).icon == icon0,
                                         (unsigned long)(c.toolbar.extensionReloadCount - reloads0)]);
        if (!wasPinned && ExtensionNamed(model, name).pinned) {
          services->SetExtensionPinned(id, false);
        }
        Spin(0.3);
      }
      // _execute_action: popup anchored at Xenon's toolbar.
      PressKey(w, @"K", 40, kCmd | kShift);
      bool shown = WaitFor(^{ return ExtensionPopup::last_popup_for_testing() != nullptr; }, 8);
      Check(shown, @"Cmd+Shift+K opens the extension popup (_execute_action)");
      if (ExtensionPopup* popup = ExtensionPopup::last_popup_for_testing()) {
        gfx::Rect popupAnchor = popup->GetAnchorRect();
        gfx::Rect toolbarRect = ToolbarScreenRect(c);
        NSButton* button = nil;
        for (NSButton* bb in c.toolbar.extensionButtons) {
          if ([bb.identifier isEqualToString:ext.identifier]) button = bb;
        }
        gfx::Rect expected = button ? ScreenRectOfNSView(button)
                                    : ScreenRectOfNSView(c.toolbar.puzzleButton);
        Check(popupAnchor == expected && toolbarRect.Contains(popupAnchor),
              [NSString stringWithFormat:@"popup anchor %s is Xenon's %@ button, "
                                         @"inside the toolbar %s",
                                         popupAnchor.ToString().c_str(),
                                         button ? @"extension" : @"puzzle",
                                         toolbarRect.ToString().c_str()]);
        Spin(0.8);
        SnapshotWindows(@[ w, popup->GetWidget()->GetNativeWindow().GetNativeNSWindow() ],
                        @"11-extension-command-popup");
        // The same key again closes it (Chromium's toggle).
        PressKey(w, @"K", 40, kCmd | kShift);
        Spin(0.5);
        Check(ExtensionPopup::last_popup_for_testing() == nullptr ||
                  !ExtensionPopup::last_popup_for_testing()->GetWidget()->IsVisible(),
              @"the shortcut again closes the popup");
      }
      services->HideExtensionPopups();
    }
  }
  [model selectSpaceAtIndex:0];
  ResetXenon(e);
}


#pragma mark Find bar and permission prompts

NSString* FindPageURL(NSString* name, NSString* body) {
  return [NSString stringWithFormat:@"data:text/html,<title>%@</title>"
                                    @"<body%%20style='font-size:28px'>%@",
                                    name, body];
}

find_in_page::FindTabHelper* FindHelper(TabStripModel* strip) {
  return find_in_page::FindTabHelper::FromWebContents(strip->GetActiveWebContents());
}

NSString* FindCount(XNBrowserWindowController* c) {
  return c.findBarView.countText ?: @"";
}

bool WaitCount(XNBrowserWindowController* c, NSString* want) {
  return WaitFor(^{ return [FindCount(c) isEqualToString:want]; }, 5);
}

void RunFindBarScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: native find bar");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  // The find pasteboard is global (as in Chromium on macOS): keep the user's.
  NSPasteboard* find_board = [NSPasteboard pasteboardWithName:NSPasteboardNameFind];
  NSString* saved_find = [find_board stringForType:NSPasteboardTypeString];

  OpenPage(e, @"FindA", @"white");  // Replaced below: a page with repeated words.
  [e.model navigateActiveTabTo:FindPageURL(@"FindA", @"foo bar foo baz foo qux foo")];
  WaitFor(^{ return ActiveTitle(strip) == "FindA" && ActiveDoneLoading(strip); }, 10);
  Spin(0.3);
  FindBarController* controller = FindBarController::From(b);
  Check(!c.findBarVisible, @"find: no bar before Cmd+F");

  Check(PressKey(w, @"f", 3, kCmd), @"find: Cmd+F is handled");
  XNFindBarView* bar = c.findBarView;
  Check(bar != nil && c.findBarVisible && bar.fieldFocused,
        @"find: Cmd+F opens the Xenon find bar with the field focused");
  Check(controller->HasFindBar() && controller->find_bar()->IsFindBarVisible() &&
            controller->find_bar()->GetFindBarTesting() != nullptr &&
            FindHelper(strip)->find_ui_active(),
        @"find: FindBar / FindTabHelper state follows (visible, ui active)");
  {
    NSRect r = RectInWindow(bar);
    NSRect page = RectInWindow(c.webContentsContainer);
    NSRect strip_rect = RectInWindow(c.toolbar);
    NSRect sidebar = RectInWindow(c.sidebar);
    Check(NSContainsRect(page, r) && NSMaxY(r) <= NSMinY(strip_rect) + 0.5 &&
              !NSIntersectsRect(r, sidebar) && NSMaxX(r) > NSMaxX(page) - 30,
          [NSString stringWithFormat:@"find: bar %@ is top right of the page %@, "
                                     @"under the strip, clear of the sidebar",
                                     NSStringFromRect(r), NSStringFromRect(page)]);
  }

  TypeString(w, @"foo");
  Check(WaitCount(c, @"1 of 4"),
        [NSString stringWithFormat:@"find: typing 'foo' finds 4 matches, 1 of 4 (%@)",
                                   FindCount(c)]);
  Check(FindHelper(strip)->find_result().number_of_matches() == 4 &&
            FindHelper(strip)->find_result().active_match_ordinal() == 1 &&
            !FindHelper(strip)->find_result().selection_rect().IsEmpty(),
        @"find: FindTabHelper result: 4 matches, active 1, active-match rect set");
  gfx::Rect first_rect = FindHelper(strip)->find_result().selection_rect();
  Check(controller->find_bar()->GetFindBarTesting()->GetMatchCountText() == u"1 of 4",
        @"find: FindBarTesting reports the match count text");

  PressKey(w, @"g", 5, kCmd);
  Check(WaitCount(c, @"2 of 4"), [NSString stringWithFormat:@"find: Cmd+G -> 2 of 4 (%@)", FindCount(c)]);
  Check(FindHelper(strip)->find_result().selection_rect() != first_rect,
        @"find: the active-match rect moves with Cmd+G");
  PressKey(w, @"G", 5, kCmd | kShift);
  Check(WaitCount(c, @"1 of 4"), [NSString stringWithFormat:@"find: Cmd+Shift+G -> 1 of 4 (%@)", FindCount(c)]);
  [bar focusField];
  KeyPress(w, @"\r", 36);
  Check(WaitCount(c, @"2 of 4"), [NSString stringWithFormat:@"find: Enter -> 2 of 4 (%@)", FindCount(c)]);
  PressKey(w, @"\r", 36, kShift);
  Check(WaitCount(c, @"1 of 4"), [NSString stringWithFormat:@"find: Shift+Enter -> 1 of 4 (%@)", FindCount(c)]);
  [bar.nextButton performClick:nil];
  Check(WaitCount(c, @"2 of 4"), @"find: the next arrow button -> 2 of 4");
  [bar.previousButton performClick:nil];
  Check(WaitCount(c, @"1 of 4"), @"find: the previous arrow button -> 1 of 4");

  // No match.
  TypeString(w, @"zzz");
  Check(WaitCount(c, @"No results") && !bar.nextButton.enabled,
        [NSString stringWithFormat:@"find: 'foozzz' = No results, arrows off (%@)", FindCount(c)]);
  // Robust against focus moving during the (slow) 'No results' search: make
  // sure the field editor owns the keyboard, clear it wholesale (not by
  // counting characters: a lost keystroke or a late focus change left
  // 'foozzzfoo' once), wait for the empty text to settle, then type.
  [bar focusField];
  WaitFor(^{ return FieldEditor(w) != nil; }, 3);
  [FieldEditor(w) selectAll:nil];
  [FieldEditor(w) deleteBackward:nil];
  WaitFor(^{ return c.findBarView.text.length == 0; }, 3);
  Spin(0.2);
  TypeString(w, @"foo");
  Check(WaitCount(c, @"1 of 4"),
        [NSString stringWithFormat:@"find: deleting back to 'foo' finds 4 again (text '%@', count '%@', editor %d)",
                                   c.findBarView.text, FindCount(c), FieldEditor(w) != nil]);
  Snapshot(w, @"find-bar-chromium");

  // Per-tab state: another tab has no find bar; coming back restores it.
  XNTab* tabB = OpenPage(e, @"FindB", @"white");
  [e.model navigateActiveTabTo:FindPageURL(@"FindB", @"foo foo bar")];
  WaitFor(^{ return ActiveTitle(strip) == "FindB" && ActiveDoneLoading(strip); }, 10);
  Spin(0.3);
  Check(!c.findBarVisible && !controller->find_bar()->IsFindBarVisible(),
        @"find: switching to another tab hides the bar");
  Check(PressKey(w, @"f", 3, kCmd) && c.findBarVisible && c.findBarView.fieldFocused,
        @"find: Cmd+F in the second tab opens it there");
  TypeString(w, @"bar");
  Check(WaitCount(c, @"1 of 1"),
        [NSString stringWithFormat:@"find: second tab searches its own page: 'foobar'... (%@)",
                                   FindCount(c)]);
  // Back to the first tab.
  XNTab* tabA = TabTitled(e.model.store.space, @"FindA");
  [e.model selectTab:tabA];
  WaitFor(^{ return ActiveTitle(strip) == "FindA"; }, 5);
  Spin(0.5);
  Check(c.findBarVisible && FindHelper(strip)->find_ui_active(),
        @"find: back on the first tab its find bar is shown again");
  // The find text is global on macOS (find pasteboard), as in Chromium: the
  // first tab searches the text typed in the second one, and keeps its bar.
  Check(WaitFor(^{ return [FindCount(c) hasSuffix:@" of 1"]; }, 5) &&
            [c.findBarView.text isEqualToString:@"bar"] &&
            FindHelper(strip)->find_text() == u"bar",
        [NSString stringWithFormat:@"find: first tab's bar shows the shared text and its own "
                                   @"result (%@ / %@)", c.findBarView.text, FindCount(c)]);
  [e.model selectTab:tabB];
  WaitFor(^{ return ActiveTitle(strip) == "FindB"; }, 5);
  Spin(0.4);
  Check(c.findBarVisible && FindHelper(strip)->find_ui_active(),
        @"find: second tab's bar is still its own");

  // Esc closes and clears the highlight; focus goes back to the page.
  [c.findBarView focusField];
  KeyPress(w, @"\e", 53);
  Spin(0.4);
  Check(!c.findBarVisible && !controller->find_bar()->IsFindBarVisible() &&
            !FindHelper(strip)->find_ui_active() &&
            FindHelper(strip)->find_text().empty() &&
            FindHelper(strip)->find_result().number_of_matches() == -1,
        @"find: Esc closes the bar and ends the find session (highlight cleared)");
  Check(!c.findBarView.fieldFocused, @"find: focus left the find field");
  // The command state follows: Esc-to-close is no longer a find action.
  Check(PressKey(w, @"f", 3, kCmd) && c.findBarVisible,
        @"find: Cmd+F opens it again");
  chrome::ExecuteCommand(b, IDC_CLOSE_FIND_OR_STOP);
  Spin(0.4);
  Check(!c.findBarVisible, @"find: IDC_CLOSE_FIND_OR_STOP (Esc with the page focused) closes it");
  Check(c.findBarView.accessibilityLabel.length > 0 &&
            c.findBarView.closeButton.accessibilityLabel.length > 0,
        @"find: accessibility labels");

  if (saved_find) {
    [find_board clearContents];
    [find_board setString:saved_find forType:NSPasteboardTypeString];
  }
  ResetXenon(e);
}

NSString* PermissionPageURL() {
  NSString* path = [NSTemporaryDirectory()
      stringByAppendingPathComponent:@"xenon-permission-page.html"];
  NSString* html =
      @"<!doctype html><title>perm</title><script>"
      @"function ask(){Notification.requestPermission().then(p=>{"
      @"document.title='notif:'+p})}"
      @"function geo(){navigator.geolocation.getCurrentPosition("
      @"()=>{document.title='geo:ok'},e=>{document.title='geo:err'+e.code})}"
      @"function status(){navigator.permissions.query({name:'notifications'}).then("
      @"r=>{document.title='status:'+r.state})}"
      @"</script><body>permission page";
  [html writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
  return [@"file://" stringByAppendingString:path];
}

void ResetPermissions(Profile* profile) {
  HostContentSettingsMap* map = HostContentSettingsMapFactory::GetForProfile(profile);
  map->ClearSettingsForOneType(ContentSettingsType::NOTIFICATIONS);
  map->ClearSettingsForOneType(ContentSettingsType::GEOLOCATION);
}

void RunPermissionScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: native permission prompts");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  Profile* profile = b->GetProfile();
  ResetPermissions(profile);

  [e.model addNewTabWithURL:PermissionPageURL()];
  WaitFor(^{ return ActiveTitle(strip) == "perm" && ActiveDoneLoading(strip); }, 10);
  Spin(0.3);
  Check(ActiveTitle(strip) == "perm", @"permission: test page loaded");
  content::WebContents* page = strip->GetActiveWebContents();
  auto title = ^{ return base::SysUTF8ToNSString(ActiveTitle(strip)); };
  auto waitTitle = ^(NSString* want) {
    return WaitFor(^{ return [title() isEqualToString:want]; }, 6);
  };
  auto reload = ^{
    RunJS(page, @"document.title='x'", false);
    chrome::ExecuteCommand(b, IDC_RELOAD);
    WaitFor(^{ return ActiveTitle(strip) == "perm" && ActiveDoneLoading(strip); }, 10);
    Spin(0.3);
  };
  auto waitPrompt = ^(bool shown) {
    return WaitFor(^{ return (c.permissionPromptView != nil) == shown; }, 6);
  };

  // Loud, geolocation (one-time capable): popover with Allow / Allow this
  // time / Block under the lock. Only Block is pressed: never touches
  // CoreLocation.
  RunJS(page, @"geo()", false);
  Check(waitPrompt(true), @"permission: a geolocation request shows Xenon's popover");
  XNPermissionPromptView* view = c.permissionPromptView;
  if (view) {
    Spin(0.4);
    NSRect r = RectInWindow(view);
    NSRect lock = RectInWindow(c.toolbar.omnibox.securityButton);
    NSRect sidebar = RectInWindow(c.sidebar);
    Check(NSContainsRect(w.contentView.bounds, r) && NSMaxY(r) <= NSMinY(lock) + 0.5 &&
              NSMinX(r) <= NSMinX(lock) + 0.5 && NSMaxX(r) >= NSMinX(lock) &&
              !NSIntersectsRect(r, sidebar),
          [NSString stringWithFormat:@"permission: popover %@ hangs under the lock %@",
                                     NSStringFromRect(r), NSStringFromRect(lock)]);
    Check(view.titleLabel.stringValue.length > 0 && view.lineLabels.count == 1 &&
              view.lineLabels[0].stringValue.length > 0,
          [NSString stringWithFormat:@"permission: title '%@' and line '%@'",
                                     view.titleLabel.stringValue,
                                     view.lineLabels.count ? view.lineLabels[0].stringValue : @""]);
    Check(view.allowOnceButton != nil &&
              [view.allowOnceButton.title isEqualToString:@"Allow this time"],
          @"permission: geolocation offers 'Allow this time'");
    Check(c.toolbar.omnibox.permissionChip.hidden, @"permission: no chip for a loud request");
    Snapshot(w, @"permission-prompt-chromium");
    [view.blockButton performClick:nil];
    Check(waitPrompt(false) && waitTitle(@"geo:err1"),
          [NSString stringWithFormat:@"permission: Block denies geolocation (%@)", title()]);
  }

  // Notifications: Allow.
  ResetPermissions(profile);
  reload();
  RunJS(page, @"ask()", false);
  Check(waitPrompt(true), @"permission: a notification request shows the popover");
  view = c.permissionPromptView;
  if (view) {
    Check(view.allowOnceButton == nil && [view.allowButton.title isEqualToString:@"Allow"],
          @"permission: notifications offer Allow / Block only");
    // Balanced choices: Allow is the (native, unfilled-title) Return default;
    // Block and Allow sit side by side at one width.
    BOOL filled = NO;
    if (@available(macOS 26.0, *)) {
      filled = view.allowButton.tintProminence == NSTintProminencePrimary;
    }
    Check([view.allowButton.keyEquivalent isEqualToString:@"\r"] && !filled &&
              fabs(NSWidth(view.allowButton.frame) - NSWidth(view.blockButton.frame)) < 1 &&
              fabs(NSMidY([view.allowButton convertRect:view.allowButton.bounds toView:nil]) -
                   NSMidY([view.blockButton convertRect:view.blockButton.bounds toView:nil])) < 1,
          @"permission: Allow is the Return default; Block / Allow are equal and side by side");
    [view.allowButton performClick:nil];
    Check(waitPrompt(false) && waitTitle(@"notif:granted"),
          [NSString stringWithFormat:@"permission: Allow grants notifications (%@)", title()]);
  }

  // Notifications: Block.
  ResetPermissions(profile);
  reload();
  RunJS(page, @"ask()", false);
  Check(waitPrompt(true), @"permission: second notification request shows the popover");
  if (c.permissionPromptView) {
    [c.permissionPromptView.blockButton performClick:nil];
    Check(waitPrompt(false) && waitTitle(@"notif:denied"),
          [NSString stringWithFormat:@"permission: Block denies notifications (%@)", title()]);
  }

  // Tab switch: the prompt goes with the tab and comes back.
  ResetPermissions(profile);
  reload();
  RunJS(page, @"ask()", false);
  Check(waitPrompt(true),
        [NSString stringWithFormat:@"permission: request pending (title %@)", title()]);
  XNTab* permTab = e.model.store.activeTab;
  OpenPage(e, @"OtherTab", @"white");
  Check(waitPrompt(false), @"permission: switching tabs hides the prompt");
  [e.model selectTab:permTab];
  Check(waitPrompt(true), @"permission: coming back restores the prompt");
  if (c.permissionPromptView) {
    [c.permissionPromptView.closeButton performClick:nil];  // Dismiss.
    Check(waitPrompt(false), @"permission: the X dismisses it");
  }

  // Quiet UI: a chip in the strip, no popover until it is clicked.
  ResetPermissions(profile);
  PrefService* prefs = profile->GetPrefs();
  const bool quiet_before =
      prefs->GetBoolean(prefs::kEnableQuietNotificationPermissionUi);
  prefs->SetBoolean(prefs::kEnableQuietNotificationPermissionUi, true);
  reload();
  RunJS(page, @"ask()", false);
  bool chip = WaitFor(^{ return !c.toolbar.omnibox.permissionChip.hidden; }, 6);
  Check(chip && c.permissionPromptView == nil,
        @"permission: a quiet request shows only the chip in the toolbar");
  if (chip) {
    Spin(0.2);
    [c.window.contentView.superview layoutSubtreeIfNeeded];
    NSButton* chipButton = c.toolbar.omnibox.permissionChip;
    NSRect cr = RectInWindow(chipButton);
    Check(NSContainsRect(RectInWindow(c.toolbar.omnibox), cr) && chipButton.accessibilityLabel.length > 0,
          [NSString stringWithFormat:@"permission: chip '%@' inside the omnibox (chip %@ omnibox %@)",
                                     chipButton.accessibilityLabel, NSStringFromRect(cr),
                                     NSStringFromRect(RectInWindow(c.toolbar.omnibox))]);
    Snapshot(w, @"permission-chip-chromium");
    [chipButton performClick:nil];
    Check(c.permissionPromptView != nil, @"permission: the chip opens the popover");
    [c.permissionPromptView.allowButton performClick:nil];
    Check(waitPrompt(false) && c.toolbar.omnibox.permissionChip.hidden &&
              waitTitle(@"notif:granted"),
          [NSString stringWithFormat:@"permission: Allow from the quiet popover grants (%@)",
                                     title()]);
  }
  prefs->SetBoolean(prefs::kEnableQuietNotificationPermissionUi, quiet_before);
  ResetPermissions(profile);
  ResetXenon(e);
}

#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_external.inc"

// ---------------------------------------------------------------------------
// `--xenon-selftest=prompts`: Chromium's built-in bars and prompts under
// Xenon (see PROMPTS.md): triggers what can be triggered in-process, asserts
// the rect is inside the window, not under the sidebar and not under the
// toolbar strip, and logs `XENON-PROMPT` lines (feature, shown, rect, keyboard,
// accessibility) that PROMPTS.md summarises.

NSRect ScreenNSRect(const gfx::Rect& r) {
  return gfx::ScreenRectToNSRect(r);
}

void PromptLine(NSString* feature, bool shown, NSRect rect, NSString* a11y,
                NSString* note) {
  fprintf(stderr, "XENON-PROMPT %s | shown=%d | rect=%s | a11y=%s | %s\n",
          feature.UTF8String, shown, NSStringFromRect(rect).UTF8String,
          a11y.UTF8String, note.UTF8String);
}

// |rect| in screen coordinates: inside the window, clear of the docked
// sidebar, below (or at most |overlap| pt into) the toolbar strip.
void CheckPromptRect(Env& e, NSString* feature, NSRect rect, CGFloat overlap,
                     bool own_window = false) {
  NSWindow* w = e.c.window;
  const NSRect win = w.frame;
  const NSRect sidebar = [w convertRectToScreen:RectInWindow(e.c.sidebar)];
  const NSRect strip = [w convertRectToScreen:RectInWindow(e.c.toolbar)];
  // A popover is its own window: it may hang past the window's edge (the
  // arrow stays on the button); it must still start inside the window.
  Check(own_window ? (NSMinX(rect) >= NSMinX(win) - 1 && NSMaxY(rect) <= NSMaxY(win) + 1 &&
                      NSMinY(rect) >= NSMinY(win) - 1)
                   : NSContainsRect(NSInsetRect(win, -1, -1), rect),
        [NSString stringWithFormat:@"prompts: %@ %@ is inside the window %@", feature,
                                   NSStringFromRect(rect), NSStringFromRect(win)]);
  Check(!e.c.sidebarVisible || !NSIntersectsRect(rect, sidebar),
        [NSString stringWithFormat:@"prompts: %@ is not under the sidebar", feature]);
  const NSRect inter = NSIntersectionRect(rect, strip);
  Check(NSHeight(inter) <= overlap && !NSIsEmptyRect(rect),
        [NSString stringWithFormat:@"prompts: %@ is not under the toolbar strip (overlap %.0fpt)",
                                   feature, NSHeight(inter)]);
}

NSString* A11yOf(views::Widget* widget) {
  if (!widget || !widget->GetRootView()) {
    return @"(no widget)";
  }
  views::View* contents = widget->GetContentsView() ?: widget->GetRootView();
  return [NSString
      stringWithFormat:@"role=%d name='%@'", (int)contents->GetViewAccessibility().GetCachedRole(),
                       base::SysUTF16ToNSString(contents->GetViewAccessibility().GetCachedName())];
}

NSString* A11yOf(NSView* view) {
  return [NSString stringWithFormat:@"role=%@ label='%@'", view.accessibilityRole,
                                    view.accessibilityLabel ?: @""];
}

NSArray<NSWindow*>* NewWindows(NSSet<NSWindow*>* before) {
  NSMutableArray* out = [NSMutableArray array];
  for (NSWindow* win in NSApp.windows) {
    if (![before containsObject:win] && win.visible) {
      [out addObject:win];
    }
  }
  return out;
}

void RunPromptsScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: built-in bars and prompts (PROMPTS.md)");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  TabStripModel* strip = e.strip;
  BrowserWindowInterface* b = e.b;
  OpenPage(e, @"PromptsPage", @"white");
  content::WebContents* page = strip->GetActiveWebContents();

  // Zoom: Cmd+= / Cmd+- / Cmd+0 and the bubble.
  {
    Check(PressKey(w, @"+", 24, kCmd | kShift), @"prompts: Cmd+= (Zoom In) is handled");
    bool zoomed = WaitFor(^{ return content::HostZoomMap::GetZoomLevel(page) > 0; }, 3);
    Check(zoomed, @"prompts: Cmd+= zooms in");
    PressKey(w, @"-", 27, kCmd);
    PressKey(w, @"-", 27, kCmd);
    bool out = WaitFor(^{ return content::HostZoomMap::GetZoomLevel(page) < 0; }, 3);
    Check(out, @"prompts: Cmd+- zooms out");
    ZoomBubbleCoordinator* zoom = ZoomBubbleCoordinator::From(b);
    ZoomBubbleView* bubble = zoom ? zoom->bubble() : nullptr;
    if (bubble) {
      NSRect r = ScreenNSRect(bubble->GetWidget()->GetWindowBoundsInScreen());
      CheckPromptRect(e, @"zoom bubble", r, 12);
      PromptLine(@"zoom bubble", true, r, A11yOf(bubble->GetWidget()),
                 @"shown by Cmd+=/-, anchored at Xenon lock");
    } else {
      Note(@"zoom bubble not open in a background window (Cmd+= works)");
      PromptLine(@"zoom bubble", false, NSZeroRect, @"-", @"not open in background window");
    }
    PressKey(w, @"0", 29, kCmd);
    Check(WaitFor(^{ return content::HostZoomMap::GetZoomLevel(page) == 0; }, 3),
          @"prompts: Cmd+0 resets the zoom");
    if (zoom) {
      zoom->Hide();
    }
  }

  // Bookmark (Cmd+D): the Xenon star, no Chromium bubble.
  {
    BOOL before = e.model.store.activeTab.bookmarked;
    PressKey(w, @"d", 2, kCmd);
    Spin(0.5);
    Check(e.model.store.activeTab.bookmarked != before, @"prompts: Cmd+D toggles the bookmark star");
    Check(BookmarkBubbleView::bookmark_bubble() == nullptr,
          @"prompts: no Chromium bookmark bubble (Xenon's star toggles directly)");
    PromptLine(@"bookmark bubble (Cmd+D)", false, NSZeroRect, A11yOf(c.toolbar.omnibox.pinButton),
               @"Cmd+D toggles, no edit bubble, no star");
    if (e.model.store.activeTab.bookmarked != before) {
      PressKey(w, @"d", 2, kCmd);
      Spin(0.3);
    }
  }

  // VoiceOver labels of Xenon's strip buttons: words, not SF Symbol names.
  {
    for (NSButton* button : @[ (NSButton*)c.toolbar.omnibox.pinButton,
                               c.toolbar.downloadsButton, c.toolbar.puzzleButton,
                               c.toolbar.omnibox.securityButton ]) {
      NSString* label = button.accessibilityLabel;
      Check(label.length > 0 && ![label containsString:@"."] &&
                [button.accessibilityRole isEqualToString:NSAccessibilityButtonRole],
            [NSString stringWithFormat:@"prompts: strip button label '%@' is a word and role is button",
                                       label]);
    }
  }

  // Infobars: Chromium's container at the bottom of the page area.
  {
    infobars::ContentInfoBarManager* manager =
        infobars::ContentInfoBarManager::FromWebContents(page);
    CreateSimpleAlertInfoBar(
        ConfirmInfoBarCreationAllowlist::GetPassKeyForTesting(), manager, infobars::InfoBarDelegate::BAD_FLAGS_INFOBAR_DELEGATE,
                             nullptr, u"Xenon test infobar", false, false);
    Spin(0.8);
    BrowserView* bv = BrowserView::GetBrowserViewForBrowser(b);
    views::View* container = bv ? bv->infobar_container() : nullptr;
    if (container && container->GetVisible() && !container->bounds().IsEmpty()) {
      NSRect r = ScreenNSRect(container->GetBoundsInScreen());
      CheckPromptRect(e, @"infobar", r, 0);
      Check(NSContainsRect(NSInsetRect([w convertRectToScreen:RectInWindow(c.webContentsContainer)], -2, -2), r),
            @"prompts: the infobar is inside the page area");
      PromptLine(@"infobar", true, r,
                 [NSString stringWithFormat:@"role=%d", (int)container->GetViewAccessibility().GetCachedRole()],
                 @"bottom of page area");
    } else {
      Check(false, @"prompts: the infobar container is shown");
      PromptLine(@"infobar", false, NSZeroRect, @"-", @"container not visible");
    }
    manager->RemoveAllInfoBars(false);
    Spin(0.3);
  }

  // Downloads (Cmd+Opt+L): Xenon's popover.
  {
    chrome::ExecuteCommand(b, IDC_SHOW_DOWNLOADS);
    Spin(0.6);
    NSPopover* pop = c.toolbar.popover;
    if (pop && pop.contentViewController.view.window) {
      NSRect r = pop.contentViewController.view.window.frame;
      CheckPromptRect(e, @"download bubble (Xenon popover)", r, 14, true);
      PromptLine(@"download bubble", true, r, A11yOf(c.toolbar.downloadsButton),
                 @"Xenon NSPopover under the downloads button");
      [c.toolbar closePopover];
    } else {
      Check(false, @"prompts: Cmd+Opt+L shows Xenon's downloads popover");
      PromptLine(@"download bubble", false, NSZeroRect, @"-", @"no popover");
    }
  }

  // Sharing: Share in Xenon's ⋯ menu, the macOS share menu (the Chromium
  // sharing hub is never shown). No toolbar button.
  {
    __block NSMenu* shown = nil;
    c.toolbar.menuPresenter = ^(NSMenu* m, NSView* anchor) {
      shown = m;
    };
    [c.toolbar.moreButton performClick:nil];
    c.toolbar.menuPresenter = nil;
    NSMenuItem* share = [shown itemWithTitle:@"Share"];
    Check(share != nil && share.enabled && (share.submenu != nil || share.action != nil) && !ButtonWithToolTip(c.toolbar, @"Share"),
          @"prompts: Share is a macOS share menu in the ⋯ menu (no toolbar button)");
    PromptLine(@"sharing", false, NSZeroRect, @"⋯ menu > Share",
               @"NSSharingServicePicker standardShareMenuItem (not popped up)");
  }

  // JavaScript dialogs: tab-modal views dialogs.
  {
    javascript_dialogs::TabModalDialogManager* manager =
        javascript_dialogs::TabModalDialogManager::FromWebContents(page);
    struct Case { NSString* name; NSString* js; };
    Case cases[] = {
        {@"JS alert", @"setTimeout(()=>{alert('xenon alert')},0)"},
        {@"JS confirm", @"setTimeout(()=>{confirm('xenon confirm')},0)"},
        {@"JS prompt", @"setTimeout(()=>{prompt('xenon prompt','x')},0)"},
    };
    for (const Case& cs : cases) {
      // Chromium suppresses a dialog right after another one: fresh page.
      chrome::ExecuteCommand(b, IDC_RELOAD);
      WaitFor(^{ return ActiveTitle(strip) == "PromptsPage" && ActiveDoneLoading(strip); }, 10);
      Spin(1.5);
      NSSet* before = [NSSet setWithArray:NSApp.windows];
      RunJS(page, cs.js, false);
      bool shown = manager && WaitFor(^{ return manager->IsShowingDialogForTesting(); }, 6);
      Check(shown, [NSString stringWithFormat:@"prompts: %@ dialog shown", cs.name]);
      if (shown) {
        Spin(0.5);
        NSArray<NSWindow*>* fresh = NewWindows(before);
        NSRect r = NSZeroRect;
        for (NSWindow* win in fresh) {
          r = NSUnionRect(r, win.frame);
        }
        BrowserView* bv = BrowserView::GetBrowserViewForBrowser(b);
        gfx::Point pos = bv->GetWebContentsModalDialogHost()->GetDialogPosition(gfx::Size());
        Note([NSString stringWithFormat:@"%@: %lu new window(s) %@, dialog host top y=%d",
                                        cs.name, (unsigned long)fresh.count,
                                        NSStringFromRect(r), pos.y()]);
        if (!NSIsEmptyRect(r)) {
          CheckPromptRect(e, cs.name, r, 6);
        } else {
          const int strip_bottom = (int)std::lround(c.webContentsInsets.top);
          Check(pos.y() >= strip_bottom - 4 && pos.y() <= strip_bottom + 4,
                [NSString stringWithFormat:@"prompts: %@ hangs from the dialog host at y=%d "
                                           @"(strip bottom %d)", cs.name, pos.y(), strip_bottom]);
        }
        PromptLine(cs.name, true, r, [NSString stringWithFormat:@"dialog host y=%d", pos.y()],
                   @"tab-modal views dialog");
        manager->ClickDialogButtonForTesting(false, u"");
        Spin(0.4);
      } else {
        PromptLine(cs.name, false, NSZeroRect, @"-", @"not shown");
      }
    }
  }

  // HTTP auth (needs --xenon-selftest-page-base=http://127.0.0.1:8799/, whose
  // xn_slow_server.py answers /auth with 401).
  if (!PageBase().empty()) {
    NSSet* before = [NSSet setWithArray:NSApp.windows];
    [e.model navigateActiveTabTo:base::SysUTF8ToNSString(PageBase() + "auth")];
    web_modal::WebContentsModalDialogManager* modal =
        web_modal::WebContentsModalDialogManager::FromWebContents(
            strip->GetActiveWebContents());
    WaitFor(^{ return modal && modal->IsDialogActive(); }, 8);
    Spin(0.8);
    NSArray<NSWindow*>* fresh = NewWindows(before);
    NSRect r = NSZeroRect;
    for (NSWindow* win in fresh) {
      r = NSUnionRect(r, win.frame);
    }
    BrowserView* bv = BrowserView::GetBrowserViewForBrowser(b);
    gfx::Point pos = bv->GetWebContentsModalDialogHost()->GetDialogPosition(gfx::Size());
    bool shown = modal && modal->IsDialogActive();
    Note([NSString stringWithFormat:@"HTTP auth: url=%s title=%s modal=%d fresh=%lu loading=%d",
                                    ActiveURL(strip).c_str(), ActiveTitle(strip).c_str(), shown,
                                    (unsigned long)fresh.count, !ActiveDoneLoading(strip)]);
    Check(shown, @"prompts: HTTP auth dialog shown");
    if (shown && !NSIsEmptyRect(r)) {
      CheckPromptRect(e, @"HTTP auth", r, 6);
    }
    PromptLine(@"HTTP auth", shown, r, [NSString stringWithFormat:@"dialog host y=%d", pos.y()],
               @"tab-modal login dialog");
    [e.model navigateActiveTabTo:@"about:blank"];
    Spin(0.8);
  } else {
    PromptLine(@"HTTP auth", false, NSZeroRect, @"-", @"needs --xenon-selftest-page-base (401 server)");
  }

  // Print preview (Cmd+P).
  {
    [e.model navigateActiveTabTo:PageURL(@"PrintPage", @"white")];
    WaitFor(^{ return ActiveTitle(strip) == "PrintPage" && ActiveDoneLoading(strip); }, 10);
    Spin(0.5);
    // The preview needs a visible tab: n/a for a window on another Space or
    // fully covered (the user is using the Mac).
    if (!(e.c.window.occlusionState & NSWindowOcclusionStateVisible)) {
      PromptLine(@"print", false, NSZeroRect, @"-",
                 @"n/a: window not visible (other Space / covered)");
      Check(true, @"prompts: the print preview dialog is shown (n/a: window not visible)");
    } else {
    NSSet* before = [NSSet setWithArray:NSApp.windows];
    chrome::ExecuteCommand(b, IDC_PRINT);
    Spin(3);
    NSArray<NSWindow*>* fresh = NewWindows(before);
    NSRect r = NSZeroRect;
    for (NSWindow* win in fresh) {
      r = NSUnionRect(r, win.frame);
    }
    PromptLine(@"print", !NSIsEmptyRect(r), r, @"-",
               [NSString stringWithFormat:@"IDC_PRINT (print preview): %lu new window(s)",
                                          (unsigned long)fresh.count]);
    Check(!NSIsEmptyRect(r), @"prompts: the print preview dialog is shown");
    if (!NSIsEmptyRect(r)) {
      CheckPromptRect(e, @"print", r, 6);
      // The preview goes away with the initiator's navigation.
      [e.model navigateActiveTabTo:@"about:blank"];
      Spin(1.5);
    }
    }
  }

  // Not triggerable in-process without taking over the UI or a real form
  // submission: see PROMPTS.md.
  PromptLine(@"page context menu", false, NSZeroRect, @"native NSMenu",
             @"not popped up (tracking loop would take over the UI)");
  PromptLine(@"passwords bubble", false, NSZeroRect, @"-",
             @"needs a real credential form submission: not triggered");
  ResetXenon(e);
}

// Incognito / guest: a full Xenon window with the private look, one fixed
// space, no favorites, nothing persisted.
void CheckPrivateWindow(XenonWindow* xw, NSString* name, NSString* label) {
  XNBrowserWindowController* c = xw->controller();
  id<XNBrowserModelProtocol> model = c.model;
  Spin(1);
  Check(c.attached && c.privateWindow && model.privateWindow,
        [NSString stringWithFormat:@"%@: Xenon attached, private model", label]);
  Check(model.spaceList.spaces.count == 1 && [model.store.space.name isEqualToString:name] &&
            ViewHasLabel(c.sidebar.spaceHeader, name),
        [NSString stringWithFormat:@"%@: one space, \"%@\" in the header (%@)",
                                   label, name, model.store.space.name]);
  NSView* newSpace = ButtonWithToolTip(c.sidebar, @"New Space");
  Check(newSpace && newSpace.hiddenOrHasHiddenAncestor &&
            [c.sidebar.spaceHeader menuForEvent:(NSEvent* _Nonnull)nil] == nil,
        [NSString stringWithFormat:@"%@: no space switcher, no new space, no "
                                   @"space menu", label]);
  Check(model.store.favorites.count == 0 && FavoriteTiles(c).count == 0,
        [NSString stringWithFormat:@"%@: favorites hidden", label]);
  NSAppearance* appearance = c.sidebar.effectiveAppearance;
  Check([[appearance bestMatchFromAppearancesWithNames:@[
          NSAppearanceNameAqua, NSAppearanceNameDarkAqua
        ]] isEqualToString:NSAppearanceNameDarkAqua] &&
            ColorsMatch(c.sidebar.glassView.tintColor, XNTheme.privateGlassTint) &&
            ColorsMatch(c.toolbar.glassView.tintColor, XNTheme.privateGlassTint),
        [NSString stringWithFormat:@"%@: dark, violet-tinted glass", label]);
  // Space and favorite commands are no-ops.
  [model addSpaceNamed:@"Nope" emoji:@"❌"];
  [c newSpace:nil];
  Spin(0.2);
  XNTab* tab = [model addNewTabWithURL:PageURL(@"PrivA", @"plum")];
  TabStripModel* strip = xw->browser()->GetTabStripModel();
  WaitFor(^{ return ActiveTitle(strip) == "PrivA"; }, 10);
  NSUInteger i = [model.store.space.tabs indexOfObjectIdenticalTo:tab];
  if (i != NSNotFound) {
    [model togglePinAtIndex:(NSInteger)i];
  }
  Spin(0.3);
  NSMenu* menu = [c.sidebar contextMenuForTabAtIndex:0];
  Check(model.spaceList.spaces.count == 1 && ![model canAddTabToFavorites:tab] &&
            [menu indexOfItemWithTitle:@"Add to Favorites"] < 0 &&
            TabRows(c).count == 2,
        [NSString stringWithFormat:@"%@: no new spaces / favorites; tabs and pins "
                                   @"work (%@)",
                                   label, SpaceSummary(model.store.space)]);
  XNProfileState* state = [XNProfileState stateForProfile:xw->browser()->GetProfile()];
  Check(!state.persistent, [NSString stringWithFormat:@"%@: in-memory Xenon state",
                                                      label]);
}

void RunPrivateScenarios(Env& e) {
  Note(@"scenario: incognito window");
  NSString* statePath = base::SysUTF8ToNSString(
      e.b->GetProfile()->GetPath().Append("Xenon State").value());
  [e.state flush];
  Spin(1.5);
  NSData* before = FileBytes(statePath);
  NSDate* beforeDate = [[NSFileManager.defaultManager
      attributesOfItemAtPath:statePath error:nil] fileModificationDate];
  XenonWindow* main = e.xw;
  chrome::ExecuteCommand(e.b, IDC_NEW_INCOGNITO_WINDOW);
  WaitFor(^{
    return XenonWindowWhere(^bool(XenonWindow* x) {
             return x->browser()->GetProfile()->IsOffTheRecord() &&
                    !x->browser()->GetProfile()->IsGuestSession();
           }) != nullptr;
  }, 10);
  XenonWindow* incognito = XenonWindowWhere(^bool(XenonWindow* x) {
    return x->browser()->GetProfile()->IsOffTheRecord() &&
           !x->browser()->GetProfile()->IsGuestSession();
  });
  Check(incognito != nullptr, @"incognito window gets Xenon");
  if (incognito) {
    CheckPrivateWindow(incognito, @"Private", @"incognito");
    XNBrowserWindowController* ic = incognito->controller();
    XNBrowserWindowController* mc = main->controller();
    Check(!mc.privateWindow && mc.model.spaceList.spaces.count >= 1 &&
              !SpaceNamed(mc.model, @"Private"),
          @"the normal window is unaffected (no Private space)");
    Snapshot(ic.window, @"win-01-incognito");
    BrowserWindowInterface* ib = incognito->browser();
    chrome::ExecuteCommand(ib, IDC_CLOSE_WINDOW);
    WaitFor(^{ return ShownWindows().size() == 1; }, 10);
  }
  [e.state flush];
  Spin(1.5);
  NSData* after = FileBytes(statePath);
  NSDate* afterDate = [[NSFileManager.defaultManager
      attributesOfItemAtPath:statePath error:nil] fileModificationDate];
  NSString* text = [[NSString alloc] initWithData:after encoding:NSUTF8StringEncoding];
  Check([before isEqualToData:after] &&
            (!beforeDate || [beforeDate isEqualToDate:afterDate]) &&
            ![text containsString:@"PrivA"] && ![text containsString:@"Private"],
        [NSString stringWithFormat:@"incognito wrote nothing to Xenon State "
                                   @"(%lu -> %lu bytes)",
                                   (unsigned long)before.length,
                                   (unsigned long)after.length]);

  Note(@"scenario: guest window");
  // The menu command is disabled (no profile UI besides Spaces, Step 0); a
  // guest window can still come from elsewhere and must get Xenon.
  Check(!chrome::IsCommandEnabled(e.b, IDC_OPEN_GUEST_PROFILE),
        @"guest: the Open Guest command is disabled (Spaces are the profile UI)");
  profiles::SwitchToGuestProfile();
  auto isGuest = ^bool(XenonWindow* x) {
    return x->browser()->GetProfile()->IsGuestSession();
  };
  WaitFor(^{ return XenonWindowWhere(isGuest) != nullptr; }, 15);
  XenonWindow* guest = XenonWindowWhere(isGuest);
  Check(guest != nullptr, @"guest window gets Xenon");
  if (guest) {
    CheckPrivateWindow(guest, @"Guest", @"guest");
    Snapshot(guest->controller().window, @"win-02-guest");
    chrome::ExecuteCommand(guest->browser(), IDC_CLOSE_WINDOW);
    WaitFor(^{ return XenonWindowWhere(isGuest) == nullptr; }, 10);
    Spin(1);
  }
}

// window.open with features: Chromium's popup frame, no Xenon; a link from
// it lands in the normal window's current space.
void RunPopupScenario(Env& e) {
  Note(@"scenario: popup window");
  ResetXenon(e);
  TabStripModel* strip = e.strip;
  [e.model navigateActiveTabTo:PageURL(@"Opener", @"white")];
  WaitFor(^{ return ActiveTitle(strip) == "Opener" && ActiveDoneLoading(strip); },
          10);
  const std::string base = PageBase();
  NSString* url = base.empty() ? @"about:blank"
                               : [NSString stringWithFormat:@"%sxn-popup.html",
                                                            base.c_str()];
  RunJS(strip->GetActiveWebContents(),
        [NSString stringWithFormat:
                      @"w=window.open('%@','xnpopup','popup,width=480,height="
                      @"360,left=80,top=80');if('%@'=='about:blank'){w.document."
                      @"write('<title>XNPopup</title><body style=\"background:"
                      @"gold\"><h1>popup</h1>');w.document.close()}",
                      url, url],
        true);
  WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_POPUP) != nullptr; },
          10);
  BrowserWindowInterface* popup = BrowserOfType(BrowserWindowInterface::TYPE_POPUP);
  Check(popup != nullptr, @"window.open with features makes a popup window");
  if (!popup) {
    return;
  }
  TabStripModel* pstrip = popup->GetTabStripModel();
  WaitFor(^{ return ActiveTitle(pstrip) == "XNPopup" && ActiveDoneLoading(pstrip); },
          10);
  Spin(0.8);
  Check(ActiveTitle(pstrip) == "XNPopup", [NSString stringWithFormat:
            @"popup page renders (title %s)", ActiveTitle(pstrip).c_str()]);
  CheckNoXenon(popup, @"popup");
  Snapshot(WindowOf(popup), @"win-03-popup");

  // A link opened from the popup goes to the tabbed (Xenon) window.
  const int before = strip->count();
  XNSpace* space = e.model.store.space;
  NSString* link = base.empty() ? PageURL(@"FromPopup", @"wheat")
                                : [NSString stringWithFormat:@"%sxn-popup.html?tab",
                                                             base.c_str()];
  if (base.empty()) {
    // data: URLs cannot be opened by a page; open a blank tab and fill it.
    RunJS(pstrip->GetActiveWebContents(),
          @"t=window.open('about:blank','_blank');t.document.write("
          @"'<title>FromPopup</title>');t.document.close()",
          true);
  } else {
    RunJS(pstrip->GetActiveWebContents(),
          [NSString stringWithFormat:@"window.open('%@','_blank')", link], true);
  }
  WaitFor(^{ return strip->count() == before + 1; }, 10);
  Spin(0.8);
  Check(strip->count() == before + 1 && pstrip->count() == 1,
        [NSString stringWithFormat:@"link from the popup opens a tab in the "
                                   @"normal window (%@)", StripTitles(strip)]);
  Check(e.model.store.space == space && space.tabs.count == (NSUInteger)before + 1 &&
            TabRows(e.c).count == (NSUInteger)before + 1,
        [NSString stringWithFormat:@"it lands in the current Xenon space (%@)",
                                   SpaceSummary(e.model.store.space)]);
  WindowOf(popup).isVisible ? (void)popup->GetWindow()->Close() : (void)0;
  WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_POPUP) == nullptr; },
          10);
  Spin(0.5);
  Check(!BrowserOfType(BrowserWindowInterface::TYPE_POPUP) &&
            e.c.sidebar.window == e.c.window,
        @"closing the popup is fine; the Xenon window is intact");
  ResetXenon(e);
}

// Undocked DevTools and document picture-in-picture: their own windows,
// never Xenon.
void RunDevToolsAndPipScenario(Env& e) {
  Note(@"scenario: undocked DevTools / picture-in-picture");
  PrefService* prefs = e.b->GetProfile()->GetPrefs();
  {
    base::DictValue dict = prefs->GetDict(prefs::kDevToolsPreferences).Clone();
    dict.Set("currentDockState", "\"undocked\"");
    prefs->SetDict(prefs::kDevToolsPreferences, std::move(dict));
  }
  chrome::ExecuteCommand(e.b, IDC_DEV_TOOLS);
  WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_DEVTOOLS) != nullptr; },
          10);
  BrowserWindowInterface* devtools =
      BrowserOfType(BrowserWindowInterface::TYPE_DEVTOOLS);
  Check(devtools != nullptr, @"undocked DevTools opens its own window");
  if (devtools) {
    Spin(1.5);
    CheckNoXenon(devtools, @"undocked DevTools");
    devtools->GetWindow()->Close();
    WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_DEVTOOLS) == nullptr; },
            10);
  }
  {
    base::DictValue dict = prefs->GetDict(prefs::kDevToolsPreferences).Clone();
    dict.Remove("currentDockState");
    prefs->SetDict(prefs::kDevToolsPreferences, std::move(dict));
  }
  Check(PageRect(e.c.window).size.width > 0 && e.c.sidebar.window == e.c.window,
        @"Xenon window intact after DevTools");

  TabStripModel* strip = e.strip;
  const std::string base = PageBase();
  if (!base.empty()) {
    // Document PiP needs a secure context (http://127.0.0.1 is one).
    [e.model navigateActiveTabTo:[NSString stringWithFormat:@"%sxn-popup.html",
                                                            base.c_str()]];
    WaitFor(^{ return ActiveTitle(strip) == "XNPopup" && ActiveDoneLoading(strip); },
            10);
  }
  RunJS(strip->GetActiveWebContents(),
        @"window.documentPictureInPicture&&documentPictureInPicture."
        @"requestWindow({width:320,height:200}).then(w=>{w.document.body."
        @"innerHTML='<h1>pip</h1>'})",
        true);
  WaitFor(^{
    return BrowserOfType(BrowserWindowInterface::TYPE_FLOATING) != nullptr;
  }, 6);
  BrowserWindowInterface* pip =
      BrowserOfType(BrowserWindowInterface::TYPE_FLOATING);
  if (!pip) {
    Note(@"document picture-in-picture unavailable here; PiP check skipped");
  } else {
    Spin(1);
    Check(!XenonWindow::FromBrowser(pip) &&
              ViewsOfClass(WindowOf(pip).contentView.superview,
                           XNSidebarView.class).count == 0,
          @"picture-in-picture window: no Xenon chrome");
    Snapshot(WindowOf(pip), @"win-04-pip");
    pip->GetWindow()->Close();
    WaitFor(^{
      return BrowserOfType(BrowserWindowInterface::TYPE_FLOATING) ==
             nullptr;
    }, 10);
  }
  Check(e.c.sidebar.window == e.c.window && ShownWindows().size() == 1,
        @"Xenon window intact after PiP");
}

// Move tab to new window: the tab keeps its space in the new window.
void RunMoveTabScenario(Env& e) {
  Note(@"scenario: move tab to new window");
  ResetXenon(e);
  id<XNBrowserModelProtocol> model = e.model;
  TabStripModel* strip = e.strip;
  [model navigateActiveTabTo:PageURL(@"Stay", @"white")];
  WaitFor(^{ return ActiveTitle(strip) == "Stay"; }, 10);
  // Work is its own profile: its window (of this Xenon window's group).
  Env home = e;
  Env we = e;
  [model addSpaceNamed:@"Work" emoji:@"💼"];
  FollowNewSpace(we, @"Work");
  model = we.model;
  strip = we.strip;
  [model navigateActiveTabTo:PageURL(@"Mover", @"lightblue")];
  WaitFor(^{ return ActiveTitle(strip) == "Mover" && ActiveDoneLoading(strip); }, 10);
  XNSpace* work = SpaceNamed(model, @"Work");
  XNTab* mover = model.store.activeTab;
  OpenPage(we, @"WorkStays", @"white");
  [model selectTab:mover];
  WaitFor(^{ return ActiveTitle(strip) == "Mover"; }, 5);
  const NSInteger workID = work.identifier;
  Check(model.store.space == work && strip->count() == 2,
        @"Mover is the active tab of Work");
  chrome::ExecuteCommand(we.b, IDC_MOVE_TAB_TO_NEW_WINDOW);
  WaitFor(^{ return ShownWindows().size() == 2; }, 10);
  XenonWindow* moved = XenonWindowWhere(^bool(XenonWindow* x) {
    return x != we.xw && x != home.xw;
  });
  Check(moved != nullptr && strip->count() == 1,
        @"the tab moved to a new Xenon window");
  if (moved) {
    Spin(1);
    id<XNBrowserModelProtocol> m2 = moved->controller().model;
    Check(m2.store.space.identifier == workID &&
              [PageName(m2.store.activeTab) isEqualToString:@"Mover"] &&
              TabRows(moved->controller()).count == 1,
          [NSString stringWithFormat:@"it keeps its space there (%@: %@)",
                                     m2.store.space.name,
                                     SpaceSummary(m2.store.space)]);
    Check(!TabTitled(work, @"Mover") && !TabTitled(model.store.space, @"Mover"),
          @"the old window no longer lists it");
    chrome::ExecuteCommand(moved->browser(), IDC_CLOSE_WINDOW);
    WaitFor(^{ return ShownWindows().size() == 1; }, 10);
    Spin(0.5);
  }
  ResetXenon(e);  // Back to the Home window; Work's profile is deleted.
}

#pragma mark Cross-window tab drag

// |p| (window coordinates of |of|) in |in|'s coordinates: the window where a
// drag started gets all of its events.

NSPoint PointIn(NSWindow* in, NSWindow* of, NSPoint p) {
  return [in convertPointFromScreen:[of convertPointToScreen:p]];
}

NSPoint GapBelowRow(XNSidebarTabRow* row) {
  NSRect r = RectInWindow(row);
  return NSMakePoint(NSMidX(r), NSMinY(r) - 2);
}

// Presses |row| in |c|'s window and drags to |to| (|c|'s window coordinates,
// anywhere on screen); |whileDragging| is checked before the release.
void DragRowTo(XNBrowserWindowController* c, XNSidebarTabRow* row, NSPoint to,
               bool (^whileDragging)(void), NSString* name) {
  if (!row) {
    Check(false, [NSString stringWithFormat:@"%@ (no row)", name]);
    return;
  }
  Drag(c, CenterInWindow(row), to, whileDragging, name);
}

// A new Cmd+N window's Xenon (nil after 10s).
XenonWindow* OpenSecondWindow(Env& e, const std::vector<XenonWindow*>& existing) {
  const size_t want = existing.size() + 1;
  chrome::ExecuteCommand(e.b, IDC_NEW_WINDOW);
  WaitFor(^{ return ShownWindows().size() == want; }, 10);
  for (XenonWindow* x : ShownWindows()) {
    if (std::find(existing.begin(), existing.end(), x) == existing.end()) {
      Spin(1);
      return x;
    }
  }
  return nullptr;
}

// `--xenon-selftest=crosswindow`: tab rows dragged from one real window's
// sidebar onto another's move the page (same WebContents, same item) there;
// a private window and a drop elsewhere refuse (fly back); a window's last
// tab dragged out closes it. Windows are laid side by side on the screen
// but never activated (events only through -[NSWindow sendEvent:]). Also
// part of `windows`.
void RunCrossWindowScenario(Env& e) {
  Note(@"scenario: cross-window tab drag");
  ResetXenon(e);
  XNSidebarView.testIgnoresOtherAppWindows = YES;
  id<XNBrowserModelProtocol> ma = e.model;
  TabStripModel* sa = e.strip;
  XNBrowserWindowController* ca = e.c;
  NSWindow* wa = ca.window;
  [ma navigateActiveTabTo:PageURL(@"Alpha", @"white")];
  WaitFor(^{ return ActiveTitle(sa) == "Alpha" && ActiveDoneLoading(sa); }, 10);
  OpenPage(e, @"Bravo", @"lightblue");
  OpenPage(e, @"Charlie", @"mistyrose");

  XenonWindow* xb = OpenSecondWindow(e, {e.xw});
  Check(xb != nullptr, @"crosswindow: a second Xenon window");
  if (!xb) {
    XNSidebarView.testIgnoresOtherAppWindows = NO;
    return;
  }
  XNBrowserWindowController* cb = xb->controller();
  id<XNBrowserModelProtocol> mb = cb.model;
  TabStripModel* sb = xb->browser()->GetTabStripModel();
  NSWindow* wb = cb.window;
  [mb navigateActiveTabTo:PageURL(@"Delta", @"lightgreen")];
  WaitFor(^{ return ActiveTitle(sb) == "Delta" && ActiveDoneLoading(sb); }, 10);
  XNTab* echo = [mb addNewTabWithURL:PageURL(@"Echo", @"khaki")];
  WaitFor(^{ return ActiveTitle(sb) == "Echo" && ActiveDoneLoading(sb); }, 10);
  MoveToEnd(mb, echo);

  // Side by side, not overlapping (A's frame is always A's own).
  const NSRect frameA = wa.frame;
  // The test display, never whatever -screen reports for a host window.
  const NSRect vf = (SelfTestScreen() ?: wa.screen).visibleFrame;
  const CGFloat ww = std::min<CGFloat>(720, NSWidth(vf) / 2 - 12);
  const CGFloat wh = std::min<CGFloat>(640, NSHeight(vf) - 20);
  [wa setFrame:NSMakeRect(NSMinX(vf) + 4, NSMaxY(vf) - wh - 4, ww, wh) display:YES];
  [wb setFrame:NSMakeRect(NSMinX(vf) + ww + 16, NSMaxY(vf) - wh - 4, ww, wh) display:YES];
  Spin(0.8);
  Check(!NSIntersectsRect(wa.frame, wb.frame) && TabRows(ca).count == 3 &&
            TabRows(cb).count == 2,
        [NSString stringWithFormat:@"crosswindow: A %@ | B %@", RowTitles(ca),
                                   RowTitles(cb)]);

  Note(WindowEnv(wa));
  Note(WindowEnv(wb));
  // B steps aside to the test display's right edge (never off the display: a
  // window pushed out of the display gets clamped onto another one).
  const NSPoint homeB = wb.frame.origin;
  const NSPoint parkedB = NSMakePoint(NSMaxX(vf) - NSWidth(wb.frame) - 4, homeB.y);
  XNSidebarView* sideA = ca.sidebar;
  XNSidebarView* sideB = cb.sidebar;
  const NSUInteger items = e.state.tabs.count;

  // 1. Bravo (not active) between Delta and Echo.
  content::WebContents* bravo = nullptr;
  for (int i = 0; i < sa->count(); ++i) {
    if (base::UTF16ToUTF8(sa->GetWebContentsAt(i)->GetTitle()) == "Bravo") {
      bravo = sa->GetWebContentsAt(i);
    }
  }
  NSString* bravoItem = TabTitled(ma.store.space, @"Bravo").itemID;
  XNTab* echoB = TabTitled(mb.store.space, @"Echo");
  NSPoint gapB = GapBelowRow(RowTitled(cb, @"Delta"));
  DragRowTo(ca, RowTitled(ca, @"Bravo"), PointIn(wa, wb, gapB), ^bool {
    return sideA.tabDragActive && sideA.tabDragRemoteTarget == sideB &&
           sideB.tabDragExternalHover && sideB.tabDragTargetBeforeTab == echoB &&
           sideB.tabDragFloatingView != nil && sideA.tabDragFloatingView.hidden &&
           sideA.tabDragGhostRow != nil;
  }, @"crosswindow: over B's sidebar, B shows the copy and the gap before Echo, A the ghost");
  WaitFor(^{ return [StripTitles(sb) isEqualToString:@"Delta,Bravo,Echo"]; }, 5);
  Check(bravo && sa->GetIndexOfWebContents(bravo) == TabStripModel::kNoTab &&
            sb->GetIndexOfWebContents(bravo) != TabStripModel::kNoTab &&
            sb->GetActiveWebContents() == bravo,
        [NSString stringWithFormat:@"crosswindow: the same WebContents moved to B, active "
                                   @"there (A %@ | B %@)",
                                   StripTitles(sa), StripTitles(sb)]);
  Check([RowTitles(cb) isEqualToString:@"Delta,Bravo,Echo"] &&
            [RowTitles(ca) isEqualToString:@"Alpha,Charlie"] &&
            [StripTitles(sb) isEqualToString:@"Delta,Bravo,Echo"],
        [NSString stringWithFormat:@"crosswindow: rows follow (A %@ | B %@ strip %@)",
                                   RowTitles(ca), RowTitles(cb), StripTitles(sb)]);
  Check([TabTitled(mb.store.space, @"Bravo").itemID isEqualToString:bravoItem] &&
            e.state.tabs.count == items && ActiveTitle(sa) == "Charlie",
        @"crosswindow: same item (no copy), A's active tab unchanged");
  Check(!sideA.tabDragActive && !sideB.tabDragExternalHover && sideA.tabDragOverlay == nil &&
            sideB.tabDragOverlay == nil && RowTitled(cb, @"Bravo").alphaValue == 1,
        @"crosswindow: drag state cleared in both windows");
  Snapshot(wb, @"crosswindow-01-dropped");
  if (bravo && sb->GetActiveWebContents() == bravo) {
    XNTab* moved = TabTitled(mb.store.space, @"Bravo");
    [mb toggleMuteForTab:moved];
    Check(WaitFor(^{ return moved.muted && bravo->IsAudioMuted(); }, 3),
          @"crosswindow: transferred tab reports mute to the destination model");
    [mb toggleMuteForTab:moved];
    Check(WaitFor(^{ return !moved.muted && !bravo->IsAudioMuted(); }, 3),
          @"crosswindow: transferred tab reports unmute to the destination model");
  }

  // 2. A's active tab to the end of B: A shows its loaded neighbour.
  NSPoint endB = GapBelowRow(TabRows(cb).lastObject);
  DragRowTo(ca, RowTitled(ca, @"Charlie"), PointIn(wa, wb, endB), nil, nil);
  WaitFor(^{ return [StripTitles(sb) isEqualToString:@"Delta,Bravo,Echo,Charlie"]; }, 5);
  Check([StripTitles(sb) isEqualToString:@"Delta,Bravo,Echo,Charlie"] &&
            ActiveTitle(sb) == "Charlie" && ActiveTitle(sa) == "Alpha" && sa->count() == 1 &&
            [RowTitles(ca) isEqualToString:@"Alpha"],
        [NSString stringWithFormat:@"crosswindow: active tab moved, A shows Alpha (A %@ | B %@)",
                                   StripTitles(sa), StripTitles(sb)]);

  // 3. Dropped on B's page: flies back.
  NSRect sbr = RectInWindow(sideB);
  NSPoint page = NSMakePoint(NSMaxX(sbr) + 120, NSMidY(sbr));
  DragRowTo(ca, RowTitled(ca, @"Alpha"), PointIn(wa, wb, page), ^bool {
    return sideA.tabDragActive && sideA.tabDragRemoteTarget == nil &&
           !sideB.tabDragExternalHover;
  }, @"crosswindow: over B's page, no target");
  Check(sa->count() == 1 && sb->count() == 4 && sideA.tabDragOverlay == nil &&
            RowTitled(ca, @"Alpha").alphaValue == 1,
        @"crosswindow: drop on B's page flies back, nothing moves");

  // 4. An incognito window never takes a tab.
  chrome::ExecuteCommand(e.b, IDC_NEW_INCOGNITO_WINDOW);
  WaitFor(^{
    return XenonWindowWhere(^bool(XenonWindow* x) {
             return x->browser()->GetProfile()->IsOffTheRecord();
           }) != nullptr;
  }, 10);
  XenonWindow* xi = XenonWindowWhere(^bool(XenonWindow* x) {
    return x->browser()->GetProfile()->IsOffTheRecord();
  });
  Check(xi != nullptr, @"crosswindow: an incognito window");
  if (xi) {
    Spin(1);
    XNBrowserWindowController* ci = xi->controller();
    NSWindow* wi = ci.window;
    [wi setFrame:wb.frame display:YES];
    [wb setFrameOrigin:parkedB];
    Spin(0.8);
    TabStripModel* si = xi->browser()->GetTabStripModel();
    NSPoint gapI = GapBelowRow(TabRows(ci).lastObject);
    DragRowTo(ca, RowTitled(ca, @"Alpha"), PointIn(wa, wi, gapI), ^bool {
      return sideA.tabDragActive && sideA.tabDragRemoteTarget == nil &&
             !ci.sidebar.tabDragExternalHover && ci.sidebar.tabDragOverlay == nil;
    }, @"crosswindow: incognito sidebar is no target");
    Check(sa->count() == 1 && si->count() == 1 && ActiveTitle(sa) == "Alpha",
          @"crosswindow: dropped on incognito, nothing moves");
    chrome::ExecuteCommand(xi->browser(), IDC_CLOSE_WINDOW);
    WaitFor(^{ return ShownWindows().size() == 2; }, 10);
    [wb setFrameOrigin:homeB];
    Spin(0.5);
  }

  // 5. A window's only tab dragged out: the tab moves, the window closes.
  XenonWindow* xc = OpenSecondWindow(e, ShownWindows());
  Check(xc != nullptr, @"crosswindow: a third window");
  if (xc) {
    XNBrowserWindowController* cc = xc->controller();
    TabStripModel* sc = xc->browser()->GetTabStripModel();
    [cc.model navigateActiveTabTo:PageURL(@"Foxtrot", @"lavender")];
    WaitFor(^{ return ActiveTitle(sc) == "Foxtrot" && ActiveDoneLoading(sc); }, 10);
    NSWindow* wc = cc.window;
    [wc setFrame:wb.frame display:YES];
    [wb setFrameOrigin:parkedB];
    Spin(0.8);
    content::WebContents* foxtrot = sc->GetActiveWebContents();
    NSPoint endA = GapBelowRow(TabRows(ca).lastObject);
    DragRowTo(cc, RowTitled(cc, @"Foxtrot"), PointIn(wc, wa, endA), ^bool {
      return cc.sidebar.tabDragRemoteTarget == sideA && sideA.tabDragExternalHover;
    }, @"crosswindow: the third window's tab over A");
    WaitFor(^{ return ShownWindows().size() == 2; }, 10);
    Spin(0.5);
    Check(ShownWindows().size() == 2 && sa->GetIndexOfWebContents(foxtrot) !=
                                                TabStripModel::kNoTab &&
              ActiveTitle(sa) == "Foxtrot" && [RowTitles(ca) isEqualToString:@"Alpha,Foxtrot"],
          [NSString stringWithFormat:@"crosswindow: its only tab moved to A, the window "
                                     @"closed (A %@)",
                                     RowTitles(ca)]);
    [wb setFrameOrigin:homeB];
    Spin(0.5);
  }

  // 6. Back from B to A, then a plain reorder in A still works.
  DragRowTo(cb, RowTitled(cb, @"Bravo"), PointIn(wb, wa, GapBelowRow(RowTitled(ca, @"Alpha"))),
            nil, nil);
  WaitFor(^{ return [StripTitles(sa) isEqualToString:@"Alpha,Bravo,Foxtrot"]; }, 5);
  Check([StripTitles(sa) isEqualToString:@"Alpha,Bravo,Foxtrot"] &&
            [StripTitles(sb) isEqualToString:@"Delta,Echo,Charlie"] &&
            sa->GetActiveWebContents() == bravo,
        [NSString stringWithFormat:@"crosswindow: B to A at the gap (A %@ | B %@)",
                                   StripTitles(sa), StripTitles(sb)]);
  DragRowTo(ca, RowTitled(ca, @"Foxtrot"), GapBelowRow(RowTitled(ca, @"Alpha")), nil, nil);
  WaitFor(^{ return [StripTitles(sa) isEqualToString:@"Alpha,Foxtrot,Bravo"]; }, 5);
  Check([RowTitles(ca) isEqualToString:@"Alpha,Foxtrot,Bravo"] &&
            [StripTitles(sa) isEqualToString:@"Alpha,Foxtrot,Bravo"],
        [NSString stringWithFormat:@"crosswindow: same-window reorder after (%@)",
                                   RowTitles(ca)]);
  Check(e.state.tabs.count == items + 1 && !sideA.tabDragActive && !sideB.tabDragActive,
        @"crosswindow: one item per tab, no drag left");

  chrome::ExecuteCommand(xb->browser(), IDC_CLOSE_WINDOW);
  WaitFor(^{ return ShownWindows().size() == 1; }, 10);
  Spin(0.5);
  XNSidebarView.testIgnoresOtherAppWindows = NO;
  [wa setFrame:frameA display:YES];
  Spin(0.5);
  ResetXenon(e);
}

void RunCrossWindowDrag() {
  Env e;
  if (MakeEnv(&e)) {
    RunCrossWindowScenario(e);
  }
}

// A page whose title tracks document.fullscreenElement.
NSString* FullscreenPageURL() {
  return @"data:text/html,<title>fs-off</title><body%20style='margin:0;"
         @"background:lightseagreen'><h1>fullscreen</h1><script>document."
         @"onfullscreenchange=()=>{document.title=document.fullscreenElement?"
         @"'fs-on':'fs-off'}</script>";
}

bool Near(NSRect a, NSRect b) {
  return std::fabs(NSMinX(a) - NSMinX(b)) <= 1 && std::fabs(NSMinY(a) - NSMinY(b)) <= 1 &&
         std::fabs(NSWidth(a) - NSWidth(b)) <= 1 && std::fabs(NSHeight(a) - NSHeight(b)) <= 1;
}

// The window's bounds when it covers its screen's width and height (menu
// bar excepted), else an empty rect.
NSRect FullscreenBounds(NSWindow* w) {
  const NSRect screen = w.screen.frame;
  const bool covers = std::fabs(NSWidth(w.frame) - NSWidth(screen)) <= 1 &&
                      NSHeight(w.frame) >= NSHeight(screen) - 40 &&
                      std::fabs(NSMinY(w.frame) - NSMinY(screen)) <= 1;
  return covers ? NSMakeRect(0, 0, NSWidth(w.frame), NSHeight(w.frame))
                : NSZeroRect;
}

void NoteGeometry(XNBrowserWindowController* c, NSString* label) {
  NSWindow* w = c.window;
  Note([NSString stringWithFormat:
                     @"%@: mode %ld fs %d frame %@ screen %@ frameView %@ root %@ "
                     @"strip %@ sidebar %@ page %@ hidden sb %d tb %d",
                     label, (long)c.chromeMode,
                     (int)((w.styleMask & NSWindowStyleMaskFullScreen) != 0),
                     RectString(w.frame), RectString(w.screen.frame),
                     RectString(w.contentView.superview.bounds),
                     RectString(RectInWindow(c.sidebar.superview)),
                     RectString(RectInWindow(c.toolbar)),
                     RectString(RectInWindow(c.sidebar)), RectString(PageRect(w)),
                     c.sidebar.hiddenOrHasHiddenAncestor,
                     c.toolbar.hiddenOrHasHiddenAncestor]);
}

void CheckPageOnly(XenonWindow* xw, NSString* label) {
  XNBrowserWindowController* c = xw->controller();
  NSWindow* w = c.window;
  NoteGeometry(c, label);
  Note([NSString stringWithFormat:@"title %s",
                                  ActiveTitle(xw->browser()->GetTabStripModel()).c_str()]);
  // The fullscreen window = the screen (minus the menu bar when the user
  // keeps it shown in fullscreen).
  const NSRect screen = FullscreenBounds(w);
  Check(c.chromeMode == XNChromeModeContentFullscreen &&
            Near(PageRect(w), screen),
        [NSString stringWithFormat:@"%@: the page alone fills the screen (page %@)",
                                   label, RectString(PageRect(w))]);
  Check(c.sidebar.hiddenOrHasHiddenAncestor && c.toolbar.hiddenOrHasHiddenAncestor,
        [NSString stringWithFormat:@"%@: no Xenon chrome", label]);
  NSRect root = RectInWindow(c.sidebar.superview);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMinX(root) + 2, NSMidY(root));
  [c updatePeekFromPointer];
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMidX(root), NSMaxY(root) - 1);
  [c updateToolbarRevealFromPointer];
  Spin(0.4);
  Check(!c.sidebarPeeking && !c.toolbarRevealed,
        [NSString stringWithFormat:@"%@: no peek, no strip reveal", label]);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMidX(root), NSMidY(root));
}

// Page fullscreen needs the requesting WebContents to be focused
// (WebContentsImpl::EnterFullscreenMode). The window becomes key inside the
// app only: the app is not activated (activation is disabled for the run).
void FocusPage(NSWindow* w, content::WebContents* contents) {
  if (!w.isKeyWindow) {
    [w makeKeyWindow];
  }
  contents->Focus();
  Spin(0.3);
}

void RunFullscreenScenarios(Env& e) {
  NSRunningApplication* frontmost =
      NSWorkspace.sharedWorkspace.frontmostApplication;
  XenonWindow* xw = e.xw;
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  TabStripModel* strip = e.strip;
  ResetXenon(e);
  [e.model navigateActiveTabTo:FullscreenPageURL()];
  WaitFor(^{ return ActiveTitle(strip) == "fs-off" && ActiveDoneLoading(strip); }, 10);
  Spin(0.5);
  const NSRect normalPage = PageRect(w);
  const NSRect normalHole = RectInWindow(c.webContentsContainer.superview);
  const NSRect normalBar = RectInWindow(c.toolbar);
  const float r = xw->GetContentsCornerRadius();
  MultiContentsView* mcv = FindMultiContentsView(xw->browser_view());
  Check(c.chromeMode == XNChromeModeNormal && c.sidebarVisible && r > 0,
        @"normal window before fullscreen");

  Note(@"scenario: browser fullscreen");
  // Park the (test) pointer mid-window: the real pointer is the user's.
  const NSRect normalRoot = RectInWindow(c.sidebar.superview);
  XNBoxView.testPointerLocationInWindow =
      NSMakePoint(NSMidX(normalRoot), NSMidY(normalRoot));
  [w toggleFullScreen:nil];
  WaitFor(^{
    return (w.styleMask & NSWindowStyleMaskFullScreen) &&
           c.chromeMode == XNChromeModeBrowserFullscreen &&
           NSWidth(PageRect(w)) >= NSWidth(w.screen.frame) - 1;
  }, 10);
  Spin(1.2);
  NoteGeometry(c, @"browser fullscreen");
  const NSRect screen = FullscreenBounds(w);
  const NSRect fsPage = PageRect(w);
  Check(c.chromeMode == XNChromeModeBrowserFullscreen && Near(fsPage, screen),
        [NSString stringWithFormat:@"browser fullscreen: contents rect = screen "
                                   @"(%@ vs %@)",
                                   RectString(fsPage), RectString(screen)]);
  Check(Near(RectInWindow(c.webContentsContainer.superview), screen) &&
            xw->GetContentsCornerRadius() == 0 && mcv &&
            mcv->GetBackgroundRadii() == gfx::RoundedCornersF(0, 0, 0, 0),
        [NSString stringWithFormat:@"browser fullscreen: edge to edge, square "
                                   @"corners (%s)",
                                   mcv ? mcv->GetBackgroundRadii().ToString().c_str()
                                       : "?"]);
  NSRect root = RectInWindow(c.sidebar.superview);
  Check(!c.sidebarVisible && !c.sidebarPeeking &&
            NSMaxX(RectInWindow(c.sidebar)) <= NSMinX(root) + 1,
        @"browser fullscreen: sidebar auto-hidden");
  Check(!c.toolbarRevealed && NSMinY(RectInWindow(c.toolbar)) >= NSMaxY(root) - 0.5,
        [NSString stringWithFormat:@"browser fullscreen: strip hidden above the "
                                   @"top edge (%@)",
                                   RectString(RectInWindow(c.toolbar))]);
  bool lightsHidden = true;
  for (NSButton* button in c.titlebarButtons) {
    lightsHidden &= button.hiddenOrHasHiddenAncestor;
  }
  Check(lightsHidden && ViewsOfClass(c.sidebar, NSClassFromString(@"XNWindowControlsView"))
                                .count == 1,
        @"browser fullscreen: one set of traffic lights (the sidebar's)");
  Snapshot(w, @"fs-01-browser");

  // Peek from the left edge.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMinX(root) + 2, NSMidY(root));
  [c updatePeekFromPointer];
  WaitFor(^{ return NSMinX(RectInWindow(c.sidebar)) >= kXNChromeInset - 1; }, 2);
  Spin(0.2);
  Check(c.sidebarPeeking && Near(PageRect(w), fsPage),
        @"browser fullscreen: left edge peeks the sidebar over the page");
  // Reveal the strip from the top edge.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMidX(root), NSMaxY(root) - 1);
  [c updatePeekFromPointer];
  [c updateToolbarRevealFromPointer];
  WaitFor(^{ return std::fabs(NSMaxY(RectInWindow(c.toolbar)) - NSMaxY(root)) <= 1; },
          2);
  Spin(0.2);
  const NSRect bar = RectInWindow(c.toolbar);
  Check(c.toolbarRevealed && std::fabs(NSMaxY(bar) - NSMaxY(root)) <= 1 &&
            std::fabs(NSWidth(bar) - NSWidth(root)) <= 1 &&
            Near(PageRect(w), fsPage),
        [NSString stringWithFormat:@"browser fullscreen: top edge slides the strip "
                                   @"in over the page (%@)", RectString(bar)]);
  XNBoxView.testPointerLocationInWindow =
      NSMakePoint(NSMidX(root), NSMaxY(root) - kXNToolbarHeight / 2);
  [c updateToolbarRevealFromPointer];
  Spin(0.5);
  Check(c.toolbarRevealed, @"browser fullscreen: strip stays while hovered");
  Snapshot(w, @"fs-02-reveal");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NSMidX(root), NSMidY(root));
  [c updateToolbarRevealFromPointer];
  [c updatePeekFromPointer];
  WaitFor(^{ return !c.toolbarRevealed &&
                    NSMinY(RectInWindow(c.toolbar)) >= NSMaxY(root) - 0.5; }, 2);
  Spin(0.3);
  Check(!c.toolbarRevealed && !c.sidebarPeeking &&
            NSMinY(RectInWindow(c.toolbar)) >= NSMaxY(root) - 0.5,
        @"browser fullscreen: leaving hides the strip and the sidebar");

  Note(@"scenario: page fullscreen from browser fullscreen");
  FocusPage(w, strip->GetActiveWebContents());
  RunJS(strip->GetActiveWebContents(),
        @"document.documentElement.requestFullscreen().catch(e=>{document."
        @"title='fs-err '+e.message})", true);
  WaitFor(^{ return ActiveTitle(strip) == "fs-on" &&
                    c.chromeMode == XNChromeModeContentFullscreen; }, 10);
  Spin(1);
  CheckPageOnly(xw, @"page fullscreen (from browser fullscreen)");
  Snapshot(w, @"fs-03-content");
  RunJS(strip->GetActiveWebContents(), @"document.exitFullscreen()", false);
  WaitFor(^{ return ActiveTitle(strip) == "fs-off" &&
                    c.chromeMode == XNChromeModeBrowserFullscreen; }, 10);
  Spin(1);
  Check(c.chromeMode == XNChromeModeBrowserFullscreen &&
            (w.styleMask & NSWindowStyleMaskFullScreen) && Near(PageRect(w), fsPage) &&
            !c.sidebar.hiddenOrHasHiddenAncestor,
        @"exiting page fullscreen returns to browser fullscreen");

  Note(@"scenario: leave browser fullscreen");
  [w toggleFullScreen:nil];
  WaitFor(^{
    return !(w.styleMask & NSWindowStyleMaskFullScreen) &&
           c.chromeMode == XNChromeModeNormal && Near(PageRect(w), normalPage);
  }, 10);
  Spin(1.2);
  Check(c.chromeMode == XNChromeModeNormal && c.sidebarVisible &&
            Near(PageRect(w), normalPage) &&
            Near(RectInWindow(c.webContentsContainer.superview), normalHole) &&
            Near(RectInWindow(c.toolbar), normalBar),
        [NSString stringWithFormat:@"exit: page / hole / strip rects restored "
                                   @"(page %@, was %@)",
                                   RectString(PageRect(w)), RectString(normalPage)]);
  Check(xw->GetContentsCornerRadius() == r && mcv &&
            mcv->GetBackgroundRadii() == gfx::RoundedCornersF(0, 0, r, r),
        @"exit: rounded page corners restored");
  CheckPageGeometry(xw, strip, @"after fullscreen");

  Note(@"scenario: page fullscreen from a normal window");
  FocusPage(w, strip->GetActiveWebContents());
  RunJS(strip->GetActiveWebContents(),
        @"document.documentElement.requestFullscreen().catch(e=>{document."
        @"title='fs-err '+e.message})", true);
  WaitFor(^{ return ActiveTitle(strip) == "fs-on" &&
                    (w.styleMask & NSWindowStyleMaskFullScreen) &&
                    NSWidth(PageRect(w)) >= NSWidth(w.screen.frame) - 1; }, 10);
  Spin(1.2);
  CheckPageOnly(xw, @"page fullscreen (from a window)");
  RunJS(strip->GetActiveWebContents(), @"document.exitFullscreen()", false);
  WaitFor(^{
    return !(w.styleMask & NSWindowStyleMaskFullScreen) &&
           c.chromeMode == XNChromeModeNormal && Near(PageRect(w), normalPage);
  }, 10);
  Spin(1.2);
  Check(c.chromeMode == XNChromeModeNormal && c.sidebarVisible &&
            Near(PageRect(w), normalPage) && !c.toolbar.hiddenOrHasHiddenAncestor,
        @"exiting page fullscreen restores the normal window");
  if (w.styleMask & NSWindowStyleMaskFullScreen) {
    [w toggleFullScreen:nil];  // Never leave the window fullscreen.
    WaitFor(^{ return !(w.styleMask & NSWindowStyleMaskFullScreen); }, 10);
  }
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Spin(0.5);
  RestoreFrontmost(frontmost);
  Spin(0.5);
}

void RunWindows() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: windows");
  RunTabNumberScenario(e);
  RunShortcutScenarios();
  RunPrivateScenarios(e);
  RunPopupScenario(e);
  RunDevToolsAndPipScenario(e);
  RunMoveTabScenario(e);
  RunCrossWindowScenario(e);
  // Fullscreen moves the window to its own Space on the user's screen: only
  // with --xenon-selftest-fullscreen.
  if (base::CommandLine::ForCurrentProcess()->HasSwitch(kFullscreenSwitch)) {
    RunFullscreenScenarios(e);
  } else {
    Note(@"fullscreen scenarios skipped (pass --xenon-selftest-fullscreen)");
  }
  ResetXenon(e);
  [e.state flush];
  Spin(0.5);
}

// `--xenon-selftest=ubo --xenon-selftest-page-base=<url> [--xenon-selftest-watch-seconds=N]`:
// cycles real navigations over three tabs and logs every change of the
// uBlock Origin toolbar badge (live blocking, never touches the desktop).
void RunUbo() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: uBlock Origin badge watch");
  base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  std::string base = cl->GetSwitchValueASCII(kPageBaseSwitch);
  int seconds = 300;
  if (cl->HasSwitch("xenon-selftest-watch-seconds")) {
    base::StringToInt(cl->GetSwitchValueASCII("xenon-selftest-watch-seconds"), &seconds);
  }
  id<XNBrowserModelProtocol> model = e.model;
  auto uboAction = ^XNExtensionAction*() {
    for (XNExtensionAction* a in model.store.extensionActions) {
      if ([a.name hasPrefix:@"uBlock"]) {
        return a;
      }
    }
    return (XNExtensionAction*)nil;
  };
  WaitFor(^{ return uboAction() != nil; }, 60);
  for (XNExtensionAction* a in model.store.extensionActions) {
    Note([NSString stringWithFormat:@"action '%@' id=%@ pinned=%d", a.name, a.identifier, a.pinned]);
  }
  Check(uboAction() != nil, @"uBlock Origin is a toolbar action");
  if (!uboAction() || base.empty()) {
    return;
  }
  int iter = 0;
  auto pageURL = ^NSString*() {
    return base::SysUTF8ToNSString(base + "page-" + std::to_string(iter % 3) + ".html?k=" +
                                   std::to_string(iter));
  };
  [model navigateActiveTabTo:pageURL()];
  for (int i = 1; i < 3; ++i) {
    ++iter;
    [model openNewTabWithInput:pageURL()];
    Spin(1.0);
  }
  NSString* last = nil;
  int changes = 0;
  NSMutableSet<NSString*>* seen = [NSMutableSet set];
  NSDate* end = [NSDate dateWithTimeIntervalSinceNow:seconds];
  NSDate* nextNav = [NSDate dateWithTimeIntervalSinceNow:4];
  while ([end timeIntervalSinceNow] > 0) {
    XNExtensionAction* a = uboAction();
    NSString* text = a.badgeText.length ? a.badgeText : @"";
    if (!last || ![text isEqualToString:last]) {
      Note([NSString stringWithFormat:@"UBO-BADGE change #%d: '%@' -> '%@' (tab %d, %s)", changes,
                                      last ?: @"(start)", text, e.strip->active_index(),
                                      ActiveURL(e.strip).c_str()]);
      if (last) ++changes;
      last = text;
      if (text.length) [seen addObject:text];
    }
    if ([nextNav timeIntervalSinceNow] < 0) {
      ++iter;
      e.strip->ActivateTabAt(iter % e.strip->count());
      [model navigateActiveTabTo:pageURL()];
      nextNav = [NSDate dateWithTimeIntervalSinceNow:4];
    }
    Spin(0.1);
  }
  Note([NSString stringWithFormat:@"UBO-BADGE total changes %d, %lu distinct non-empty values, %d navigations",
                                  changes, (unsigned long)seen.count, iter]);
  Check(changes >= 5 && seen.count >= 2, @"uBlock badge changed repeatedly");
}

// Launched with --app=<url>: an app window, Chromium's own frame, no Xenon.
void RunApp() {
  Note(@"scenario: --app window");
  WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_APP) != nullptr; }, 10);
  BrowserWindowInterface* app = BrowserOfType(BrowserWindowInterface::TYPE_APP);
  Check(app != nullptr, @"--app opens an app window");
  if (!app) {
    return;
  }
  TabStripModel* strip = app->GetTabStripModel();
  WaitFor(^{ return ActiveDoneLoading(strip) && !ActiveTitle(strip).empty(); }, 10);
  Spin(1);
  Note([NSString stringWithFormat:@"app page: %s (%s)", ActiveTitle(strip).c_str(),
                                  ActiveURL(strip).c_str()]);
  Check(ShownWindows().empty(), @"no Xenon window at all");
  CheckNoXenon(app, @"app window");
  Snapshot(WindowOf(app), @"win-05-app");
}

// `--xenon-selftest=archive --archive-after=5`: the switch overrides the
// archive interval for this run only (defaults stay untouched).
void RunArchive() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: archive (--archive-after=5)");
  ResetXenon(e);
  NSUserDefaults* d = NSUserDefaults.standardUserDefaults;
  id before = [d objectForKey:@"XNArchiveInterval"];
  id<XNBrowserModelProtocol> model = e.model;
  Check(model.archiveInterval == 5, @"--archive-after=5 sets the interval");
  XNTab* stale = OpenPage(e, @"ArcStale", @"lightyellow");
  XNTab* pinned = OpenPage(e, @"ArcPinned", @"thistle");
  PinTab(e, pinned);
  XNTab* fresh = OpenPage(e, @"ArcFresh", @"honeydew");
  XNTab* active = OpenPage(e, @"ArcActive", @"white");
  NSDate* old = [NSDate dateWithTimeIntervalSinceNow:-60];
  stale.lastActiveDate = old;
  pinned.lastActiveDate = old;
  active.lastActiveDate = old;  // active tab is never archived
  fresh.lastActiveDate = [NSDate date];
  [model archiveInactiveTabs];
  Spin(0.5);
  XNSpace* cur = model.store.space;
  Check(!TabTitled(cur, @"ArcStale"), @"inactive unpinned tab archived");
  Check(TabTitled(cur, @"ArcPinned") != nil, @"pinned tab stays");
  Check(TabTitled(cur, @"ArcActive") != nil, @"active tab stays");
  Check(TabTitled(cur, @"ArcFresh") != nil, @"recently used tab stays");
  bool inArchive = false;
  for (XNTab* t in model.store.archivedTabs) {
    inArchive |= [t.title isEqualToString:@"ArcStale"];
  }
  Check(inArchive, @"archived tab is in Recently Archived");
  id after = [d objectForKey:@"XNArchiveInterval"];
  Check((before == nil && after == nil) || [before isEqual:after],
        @"old NSUserDefaults archive interval untouched");
  Check(!e.b->GetProfile()->GetPrefs()->GetUserPrefValue(
            xenon::xprefs::kArchiveAfterSeconds),
        @"--archive-after does not write the xenon.archive_after_seconds pref");
  Check(model.archiveInterval == 5, @"override still active");

  // The periodic timer path: fire the model's own archive timer (no direct
  // archiveInactiveTabs call).
  XNTab* timed = OpenPage(e, @"ArcTimer", @"lavender");
  NSString* timedURL = [timed.url copy];
  XNTab* active2 = OpenPage(e, @"ArcActive2", @"white");
  timed.lastActiveDate = old;
  active2.lastActiveDate = old;
  fresh.lastActiveDate = [NSDate date];
  NSTimer* timer = [(NSObject*)model valueForKey:@"_archiveTimer"];
  Check(timer.valid, @"model has a live archive timer");
  Check(TabTitled(model.store.space, @"ArcTimer") != nil, @"ArcTimer open before the timer fires");
  [timer fire];
  Spin(0.5);
  Check(!TabTitled(model.store.space, @"ArcTimer"), @"archive timer archives the inactive tab");
  Check(TabTitled(model.store.space, @"ArcActive2") != nil, @"timer keeps the active tab");
  Check(TabTitled(model.store.space, @"ArcFresh") != nil, @"timer keeps the recently used tab");

  // Restore through the model.
  auto archiveIndex = ^NSInteger(NSString* url) {
    for (NSUInteger i = 0; i < model.store.archivedTabs.count; ++i) {
      if ([model.store.archivedTabs[i].url isEqualToString:url]) {
        return (NSInteger)i;
      }
    }
    return -1;
  };
  NSInteger staleIdx = archiveIndex(PageURL(@"ArcStale", @"lightyellow"));
  NSInteger timerIdx = archiveIndex(timedURL);
  Check(staleIdx >= 0 && timerIdx >= 0, @"both archived tabs are in the list");
  NSUInteger tabsBefore = model.store.space.tabs.count;
  NSUInteger archBefore = model.store.archivedTabs.count;
  [model restoreArchivedTabAtIndex:staleIdx];
  WaitFor(^{ return ActiveTitle(e.strip) == "ArcStale" && ActiveDoneLoading(e.strip); }, 10);
  Spin(0.3);
  Check(model.store.space.tabs.count == tabsBefore + 1 &&
            model.store.archivedTabs.count == archBefore - 1,
        @"restoreArchivedTabAtIndex: reopens the tab (tab count +1, archive -1)");
  Check(TabTitled(model.store.space, @"ArcStale") != nil &&
            [model.store.activeTab.url isEqualToString:PageURL(@"ArcStale", @"lightyellow")],
        @"restored tab is active with the archived URL");

  // Restore through the menu action (Recently Archived item).
  NSInteger idx2 = archiveIndex(timedURL);
  Check(idx2 >= 0, @"ArcTimer still archived");
  tabsBefore = model.store.space.tabs.count;
  archBefore = model.store.archivedTabs.count;
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"x"
                                                action:@selector(reopenArchivedTab:)
                                         keyEquivalent:@""];
  item.tag = idx2;
  [e.c reopenArchivedTab:item];
  WaitFor(^{ return ActiveTitle(e.strip) == "ArcTimer" && ActiveDoneLoading(e.strip); }, 10);
  Spin(0.3);
  Check(model.store.space.tabs.count == tabsBefore + 1 &&
            model.store.archivedTabs.count == archBefore - 1,
        @"reopenArchivedTab: reopens the tab (tab count +1, archive -1)");
  Check([model.store.activeTab.url isEqualToString:timedURL],
        @"menu-restored tab has the archived URL");
}

// `--xenon-selftest=loading --xenon-selftest-page-base=http://127.0.0.1:8799/`
// (xn_slow_server.py): the loading bar follows a slow real page load.
void RunLoading() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: loading bar");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  XNLoadingBarView* bar = c.loadingBar;
  const std::string base = PageBase();
  Check(!base.empty(), @"page base given");
  // The startup tab's own (real) page load can take a while on a busy
  // machine; the bar follows it, so wait for it to finish.
  WaitFor(^{ return !bar.active; }, 30);
  Check(bar && bar.hidden && !bar.active, @"loading bar hidden when idle");
  NSString* url = [base::SysUTF8ToNSString(base) stringByAppendingString:@"slow.html"];
  TabStripModel* strip = e.strip;
  [e.model navigateActiveTabTo:url];
  std::vector<double> samples;
  bool seamOk = true, widthOk = true, shown = false;
  NSRect web = RectInWindow(c.webContentsContainer);
  for (int i = 0; i < 100; ++i) {
    Spin(0.1);
    content::WebContents* contents = strip->GetActiveWebContents();
    if (bar.active && !bar.hidden) {
      shown = true;
      samples.push_back(bar.displayedProgress);
      NSRect line = [bar convertRect:bar.lineRect toView:nil];
      NSRect strip_r = RectInWindow(c.toolbar);
      NSRect page = RectInWindow(c.webContentsContainer);
      NSRect br = RectInWindow(bar);
      seamOk &= NSContainsRect(NSInsetRect(strip_r, -0.01, -0.01), br) &&
                std::fabs(NSMinY(br) - NSMinY(strip_r)) < 0.51 &&
                std::fabs(NSMinY(line) - NSMinY(strip_r)) < 0.51 &&
                !NSIntersectsRect(NSInsetRect(br, 0, 0.01), page);
      widthOk &= std::fabs(NSWidth(br) - NSWidth(strip_r)) < 0.51 &&
                 std::fabs(NSMinX(br) - NSMinX(strip_r)) < 0.51;
    }
    if (contents && !contents->IsLoading() && !bar.active) {
      break;
    }
    if (i == 20) {
      Snapshot(c.window, @"loading-bar-helium-light");
    }
  }
  (void)web;
  Check(shown, @"loading bar visible while the page loads");
  bool rising = samples.size() > 5, distinct = false;
  for (size_t i = 1; i < samples.size(); ++i) {
    rising &= samples[i] >= samples[i - 1];
    distinct |= samples[i] > samples[i - 1] + 0.02;
  }
  Check(rising && distinct && samples.back() > samples.front() + 0.2,
        [NSString stringWithFormat:@"progress rises gradually (%zu samples, %.2f -> %.2f)",
                                   samples.size(), samples.empty() ? 0 : samples.front(),
                                   samples.empty() ? 0 : samples.back()]);
  Check(seamOk, @"bar is inside the strip, flush with its bottom, off the page");
  Check(widthOk, @"bar is as wide as the strip");
  WaitFor(^{ return !bar.active; }, 3);
  Check(bar.hidden && !bar.active, @"bar hidden after the load");

  // Dark snapshot mid-load of a second load.
  XNApplyAppearance(XNAppearanceChoiceDark);
  [e.model navigateActiveTabTo:[url stringByAppendingString:@"?2"]];
  for (int i = 0; i < 6; ++i) {
    Spin(0.4);
    Note([NSString stringWithFormat:@"t=%.1f active=%d disp=%.2f tgt=%.2f loading=%d prog=%.2f",
                                    (i + 1) * 0.4, bar.active, bar.displayedProgress,
                                    bar.targetProgress, e.model.store.activeTab.loading,
                                    e.model.store.activeTab.loadProgress]);
  }
  Check(bar.active, @"bar active again on a second load");
  Snapshot(c.window, @"loading-bar-helium-dark");

  // Sidebar hidden, then browser fullscreen look (no real Space).
  [c toggleSidebar:nil];
  Spin(0.6);
  NSRect line = [bar convertRect:bar.lineRect toView:nil];
  NSRect strip_r = RectInWindow(c.toolbar);
  Check(!bar.active || std::fabs(NSMinY(line) - NSMinY(strip_r)) < 0.51,
        @"bar in the strip with the sidebar hidden");
  [c toggleSidebar:nil];
  Spin(0.4);
  [c setTreatAsWindowFullscreenForTesting:YES];
  Spin(0.3);
  if (bar.active) {
    line = [bar convertRect:bar.lineRect toView:nil];
    NSRect page = RectInWindow(c.webContentsContainer);
    Check(!NSIntersectsRect(NSInsetRect(RectInWindow(bar), 0, 0.01), page),
          @"bar off the page in fullscreen with the strip hidden");
  }
  [c setTreatAsWindowFullscreenForTesting:NO];
  XNApplyAppearance(XNAppearanceChoiceSystem);
  WaitFor(^{ return !bar.active; }, 8);
}

// `--xenon-selftest=appearance --xenon-selftest-page-base=http://127.0.0.1:8799/`:
// the colour mode switch drives Xenon, Chromium and prefers-color-scheme.
// In-process render: the Xenon windows can be occluded (they run in the
// background), where `screencapture -l` has nothing to grab. Layer-only
// content (glass buttons, popover chrome) is not drawn by cacheDisplay.
void SavePNGOfView(NSView* v, NSString* path) {
  NSBitmapImageRep* rep =
      [v bitmapImageRepForCachingDisplayInRect:v.bounds];
  [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
  [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
      writeToFile:path
       atomically:YES];
}

namespace {
// Glass structure: the effect view is a direct subview, and the content is
// always a direct sibling on top of everything (never inside the glass, so
// the glass cannot dim or tint it). The backdrop blur view, when present, is
// a direct subview below all the glass views. Strength mode adds one Clear
// glass view. Anything else is a stray view.
BOOL GlassStructureOk(XNGlassView* g) {
  // The layout tint overlay (above the glass, below the content) is not part
  // of the glass structure.
  NSMutableArray<NSView*>* subs = [g.subviews mutableCopy];
  if (g.layoutTintView) {
    if ([subs indexOfObject:g.layoutTintView] != [subs indexOfObject:g.effectView] + 1) {
      return NO;
    }
    [subs removeObject:g.layoutTintView];
  }
  NSUInteger fx = [subs indexOfObject:g.effectView];
  if (fx == NSNotFound || !g.contentView || g.contentView.superview != g) {
    return NO;
  }
  NSUInteger base = 2 + (g.blurView ? 1 : 0);  // Effect, content, blur.
  if (subs.count != base && subs.count != base + 1) {
    return NO;
  }
  if (subs.lastObject != g.contentView) {
    return NO;
  }
  if (g.blurView && [subs indexOfObject:g.blurView] != 0) {
    return NO;
  }
  return YES;
}

}  // namespace

void RunCustomize() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: customize");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  // The sidebar and the strip: real Liquid Glass, shown, with nothing opaque
  // on or over it, tinted with the space background's colours at their place
  // (|tinted|) or untinted; right behind it the space background (with one)
  // or the backdrop wash (without).
  auto surfaces = ^bool(bool tinted) {
    [c.window.contentView.superview layoutSubtreeIfNeeded];
    Class glassClass = NSClassFromString(@"NSGlassEffectView");
    bool ok = true;
    for (XNGlassView* g in @[ c.sidebar.glassView, c.toolbar.glassView ]) {
      NSColor* fill = [((XNBoxView*)g.contentView).fillColor
          colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      ok &= [g.effectView isKindOfClass:glassClass] && !g.effectView.hiddenOrHasHiddenAncestor &&
            g.effectView.superview == g && g.alphaValue > 0.99 &&
            GlassStructureOk(g) && (!fill || fill.alphaComponent < 0.01);
      if (tinted) {
        // The window's background again, aligned with it; no flat tint.
        NSView* tint = g.layoutTintView.subviews.firstObject;
        NSView* back = c.spaceBackgroundView;
        NSRect got = [tint convertRect:tint.bounds toView:nil];
        NSRect want = [back convertRect:back.bounds toView:nil];
        ok &= !g.tintColor && tint && g.layoutTintView.alphaValue >= 0.35 &&
              fabs(NSMinX(got) - NSMinX(want)) < 1 && fabs(NSMinY(got) - NSMinY(want)) < 1 &&
              fabs(NSWidth(got) - NSWidth(want)) < 1 && fabs(NSHeight(got) - NSHeight(want)) < 1;
      } else {
        ok &= !g.tintColor;
      }
    }
    NSView* shown = tinted ? (NSView*)c.spaceBackgroundView : c.backdropWashView;
    NSView* other = tinted ? c.backdropWashView : (NSView*)c.spaceBackgroundView;
    NSRect sb = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
    ok &= shown.window == c.window && !shown.hiddenOrHasHiddenAncestor && other.hidden &&
          NSContainsRect([shown convertRect:shown.bounds toView:nil], sb);
    return ok;
  };
  // The window as the window server composites it (glass included; the
  // in-process cacheDisplay renders cannot draw glass).
  auto capture = ^(NSString* path) {
    NSBitmapImageRep* rep = WindowImage(c.window);
    BOOL wrote = [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:path
         atomically:YES];
    Note([NSString stringWithFormat:@"glass capture %@: %@ (%ldx%ld, win %ld, occl %d)", path,
                                    wrote ? @"ok" : @"FAILED", (long)rep.pixelsWide,
                                    (long)rep.pixelsHigh, (long)c.window.windowNumber,
                                    (int)(c.window.occlusionState &
                                          NSWindowOcclusionStateVisible)]);
  };
  system("mkdir -p /tmp/xenon-live");
  // The Space starts with the default periwinkle colour now; this check is
  // about a Space with no background, so clear it explicitly first.
  [e.model setBackgroundPoints:@[]
                     patternID:XNPatternNone
                patternOpacity:0
                      forSpace:e.model.store.space];
  Spin(0.3);
  Check(c.sidebarVisible && !c.spaceBackgroundView.hasBackground && surfaces(false),
        @"no background: sidebar and strip are untinted glass over the backdrop wash");
  Spin(0.5);
  capture(@"/tmp/xenon-live/helium-window-glass-nobg.png");
  NSArray<NSColor*>* pts = @[
    [NSColor colorWithSRGBRed:0.95 green:0.35 blue:0.45 alpha:1],
    [NSColor colorWithSRGBRed:0.98 green:0.80 blue:0.30 alpha:1],
    [NSColor colorWithSRGBRed:0.25 green:0.45 blue:0.95 alpha:1]
  ];
  NSString* pat = XNPatternTopography;
  [e.model setBackgroundPoints:pts
                     patternID:pat
                patternOpacity:0.6
                      forSpace:e.model.store.space];
  Spin(0.5);
  Check(surfaces(true), @"3-point background: right behind the sidebar / strip glass, lightly tinted");
  e.c.sidebar.onCustomizeSpace();
  Spin(1.5);
  XNCustomizeSpacePanel* panel = e.c.customizePanel;
  Check(panel != nil && panel.window != nil, @"customize popover open");
  Check(e.c.customizeOutsideDismissArmed, @"popover: outside-click monitor armed");
  [e.c handleCustomizeOutsideMouseDown:MouseEvent(panel.window,
                                                  NSEventTypeLeftMouseDown,
                                                  NSMakePoint(20, 20))];
  Check(e.c.customizePanel == panel, @"popover: press inside keeps it open");
  Check(panel.points.count == 3, @"popover shows 3 gradient points");
  {
    NSTextView* ed = (NSTextView*)panel.nameField.currentEditor;
    Check(ed && ed.selectedRange.length == 0 && ed.selectedRange.location == ed.string.length,
          @"popover: the name opens with the caret at the end, nothing selected");
    NSColor* tint = panel.spaceTint;
    Check(tint && [((XNGlassTextField*)panel.nameField).tintColor isEqual:tint] &&
              [panel.emojiButton.tintColor isEqual:tint] &&
              [XNSliderTint(panel.intensitySlider) isEqual:tint] &&
              [XNSliderTint(panel.glassSlider) isEqual:tint] &&
              [XNSliderTint(panel.blurSlider) isEqual:tint],
          @"popover: name / emoji focus ring and the three slider knobs take the Space colour");
    Check(ed && [ed.insertionPointColor isEqual:tint] &&
              [ed.selectedTextAttributes[NSBackgroundColorAttributeName]
                  isEqual:[tint colorWithAlphaComponent:0.35]],
          @"popover: the name's caret and selection take the Space colour");
  }
  // Live preview: the popover (anchored in the sidebar) stays up while the
  // background is cleared and set again.
  [e.model setBackgroundPoints:@[]
                     patternID:XNPatternNone
                patternOpacity:0
                      forSpace:e.model.store.space];
  Spin(0.3);
  Check(surfaces(false), @"background cleared live: untinted glass over the wash");
  [e.model setBackgroundPoints:pts
                     patternID:pat
                patternOpacity:0.6
                      forSpace:e.model.store.space];
  Spin(0.3);
  Check(surfaces(true) && panel.window.visible && e.c.customizePanel == panel,
        @"background set live: glass over it, popover stays open");
  capture(@"/tmp/xenon-live/helium-window-glass.png");
  SavePNGOfView(e.c.window.contentView.superview,
                @"/tmp/xenon-live/helium-window-render.png");
  if (panel.window) {
    SavePNGOfView(panel.window.contentView.superview,
                  @"/tmp/xenon-live/helium-popover-render.png");
  }
  // The emoji picker opens at once (Recents) and offers emoji.
  if (panel.emojiButton) {
    const CFTimeInterval start = CACurrentMediaTime();
    [panel.emojiButton performClick:nil];
    const CFTimeInterval ms = (CACurrentMediaTime() - start) * 1000;
    Spin(0.4);
    XNIconPickerView* picker = panel.emojiButton.pickerView;
    Check(ms < 250 && panel.emojiButton.pickerPopover.shown && picker,
          [NSString stringWithFormat:@"customize: the emoji picker opens fast (%.0f ms, shown %d)", ms,
                                     (int)panel.emojiButton.pickerPopover.shown]);
    [panel.emojiButton.pickerPopover close];
    Spin(0.3);
  }
  [e.c closeCustomizePanel];
  Spin(0.3);
  // Blur slider: a backdrop blur (within-window NSVisualEffectView faded in
  // to alpha = blur) under the sidebar / strip glass; removed again at 0.
  // Captured over Clear glass (level 0), where the background shows most.
  XNSpace* space = e.model.store.space;
  CGFloat glass = space.glassLevel;
  Check(std::fabs(space.panelBlur - 0.75) < 1e-6 &&
            std::fabs(space.glassLevel - 0.75) < 1e-6,
        @"customize defaults: glass and blur 0.75");
  [e.model setGlassLevel:0 panelBlur:0 forSpace:space];
  Spin(0.8);
  capture(@"/tmp/xenon-live/helium-window-blur0.png");
  [e.model setGlassLevel:0 panelBlur:1 forSpace:space];
  Spin(0.8);
  NSView* sideBlur = c.sidebar.glassView.blurView;
  NSArray<NSView*>* stack = c.sidebar.glassView.subviews;
  Check(space.panelBlur > 0.99 && sideBlur && c.toolbar.glassView.blurView &&
            [sideBlur isKindOfClass:NSVisualEffectView.class] &&
            sideBlur.alphaValue > 0.99 && stack.firstObject == sideBlur &&
            stack.lastObject == c.sidebar.glassView.contentView,
        @"panel blur 1: backdrop blur under the sidebar / strip glass, content above");
  capture(@"/tmp/xenon-live/helium-window-blur1.png");
  [e.model setGlassLevel:0 panelBlur:0.5 forSpace:space];
  Spin(0.3);
  CGFloat half = c.sidebar.glassView.blurView.alphaValue;
  Check(half > 0.49 && half < 0.51, @"panel blur 0.5: blur half faded in");
  XNApplyAppearance(XNAppearanceChoiceLight);
  [e.model setGlassLevel:0 panelBlur:1 forSpace:space];
  Spin(0.8);
  capture(@"/tmp/xenon-live/helium-window-blur1-light.png");
  [e.model setGlassLevel:0 panelBlur:0 forSpace:space];
  Spin(0.8);
  capture(@"/tmp/xenon-live/helium-window-blur0-light.png");
  [e.model setGlassLevel:glass panelBlur:0 forSpace:space];
  Spin(0.3);
  Check(!c.sidebar.glassView.blurView && !c.toolbar.glassView.blurView,
        @"panel blur back to 0: blur view removed");
  XNApplyAppearance(XNAppearanceChoiceLight);
  Spin(0.8);
  capture(@"/tmp/xenon-live/helium-window-glass-light.png");
  XNApplyAppearance(XNAppearanceChoiceDark);
  Spin(0.8);
  capture(@"/tmp/xenon-live/helium-window-glass-dark.png");
  Check(surfaces(true), @"dark: still lightly tinted glass over the background");
  XNApplyAppearance(XNAppearanceChoiceSystem);
  Spin(0.3);
  [e.model setBackgroundPoints:@[]
                     patternID:XNPatternNone
                patternOpacity:0
                      forSpace:e.model.store.space];
  Spin(0.3);
  Check(surfaces(false), @"background removed: untinted glass over the wash again");

  // Content above the glass (Clear and Regular, blur on): the content is a
  // sibling over every glass view, fully opaque.
  {
    bool ok = true;
    for (XNGlassView* g in @[ c.sidebar.glassView, c.toolbar.glassView ]) {
      for (CGFloat level : {0.0, 1.0}) {
        [e.model setGlassLevel:level panelBlur:0.75 forSpace:e.model.store.space];
        Spin(0.3);
        ok &= GlassStructureOk(g) && g.contentView.alphaValue == 1 &&
              ![g.contentView isDescendantOf:g.effectView];
      }
    }
    Check(ok, @"content above the glass in Clear / Regular with blur on");
    [e.model setGlassLevel:0.75 panelBlur:0.75 forSpace:e.model.store.space];
    Spin(0.3);
  }
  // Hidden sidebar: clicks over its old region reach what is below it.
  {
    NSView* frameView = c.window.contentView.superview;
    NSRect old = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
    NSPoint at = NSMakePoint(NSMidX(old), NSMidY(old));
    Check([[frameView hitTest:at] isDescendantOf:c.sidebar] && !c.sidebar.clickThrough,
          @"docked sidebar takes clicks");
    [c toggleSidebar:nil];
    Spin(0.5);
    NSView* hit = [frameView hitTest:at];
    Check(c.sidebar.clickThrough && ![hit isDescendantOf:c.sidebar] &&
              ![hit isDescendantOf:c.toolbar],
          @"hidden sidebar: click on its old region passes through the glass");
    [c toggleSidebar:nil];
    Spin(0.5);
    Check(!c.sidebar.clickThrough && [[frameView hitTest:at] isDescendantOf:c.sidebar],
          @"shown again: the sidebar takes clicks");
  }
  ResetXenon(e);
}


// ---- `--xenon-selftest=onscreen` -----------------------------------------
// Quiet on-screen verification with the same window capture path as the suite.
namespace {
NSString* const kOnscreenDir = @"/tmp/xenon-onscreen";

// The screen test windows are parked on: --xenon-selftest-screen=<localized
// name> (e.g. the virtual "Testing Display"). Never falls back to another
// display: nil when the switch is missing or names no screen.
NSScreen* BuiltInScreen() {
  std::string name = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(
      "xenon-selftest-screen");
  for (NSScreen* s in NSScreen.screens) {
    if (!name.empty() && [s.localizedName isEqualToString:@(name.c_str())]) {
      return s;
    }
  }
  return nil;
}

void WritePNGRep(NSBitmapImageRep* rep, NSString* name) {
  [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
      writeToFile:[NSString stringWithFormat:@"%@/%@.png", kOnscreenDir, name]
       atomically:YES];
}

// The window alone.
void ShotWin(NSWindow* win, NSString* name) {
  Spin(0.7);
  NSBitmapImageRep* rep = WindowImage(win);
  Note([NSString stringWithFormat:@"shot %@ win=%ld %@ onBuiltIn=%d", name,
                                  (long)win.windowNumber, rep ? @"ok" : @"FAILED",
                                  (int)(win.screen != nil)]);
  if (rep) {
    WritePNGRep(rep, name);
  }
}

// |view| (cropped from its window's capture).
void ShotView(NSView* view, NSString* name) {
  Spin(0.7);
  NSWindow* win = view.window;
  NSBitmapImageRep* rep = WindowImage(win);
  if (!rep) {
    Note([NSString stringWithFormat:@"shot %@ FAILED", name]);
    return;
  }
  CGFloat scale = rep.pixelsWide / win.frame.size.width;
  NSRect r = [view convertRect:view.bounds toView:nil];
  NSRect px = NSMakeRect(r.origin.x * scale,
                         (win.frame.size.height - NSMaxY(r)) * scale, r.size.width * scale,
                         r.size.height * scale);
  px = NSIntersectionRect(px, NSMakeRect(0, 0, rep.pixelsWide, rep.pixelsHigh));
  CGImageRef cg = CGImageCreateWithImageInRect(rep.CGImage, NSRectToCGRect(px));
  NSBitmapImageRep* out = [[NSBitmapImageRep alloc] initWithCGImage:cg];
  CGImageRelease(cg);
  Note([NSString stringWithFormat:@"shot %@ win=%ld ok", name, (long)win.windowNumber]);
  WritePNGRep(out, name);
}

// Average sRGB colour of |px| (top-left origin, in image pixels) of |rep|.
void AverageColor(NSBitmapImageRep* rep, NSRect px, double out[3]) {
  double sum[3] = {0, 0, 0};
  int n = 0;
  for (NSInteger y = (NSInteger)px.origin.y; y < (NSInteger)NSMaxY(px); y += 2) {
    for (NSInteger x = (NSInteger)px.origin.x; x < (NSInteger)NSMaxX(px); x += 2) {
      NSColor* c = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      sum[0] += c.redComponent;
      sum[1] += c.greenComponent;
      sum[2] += c.blueComponent;
      ++n;
    }
  }
  for (int i = 0; i < 3; ++i) {
    out[i] = n ? sum[i] / n * 255 : 0;
  }
}
}  // namespace

// A click delivered straight to the view under |p| (the window is neither
// key nor active, so window-level routing would swallow it): what AppKit would
// do for an active window, minus the activation.
void DirectClick(XNBrowserWindowController* c, NSPoint p) {
  NSWindow* w = c.window;
  NSView* hit = [FrameView(w) hitTest:p];
  Note([NSString stringWithFormat:@"direct click %@ -> %@", NSStringFromPoint(p),
                                  hit.className]);
  if (!hit) {
    return;
  }
  [NSApp postEvent:MouseEvent(w, NSEventTypeLeftMouseUp, p) atStart:NO];
  [hit mouseDown:MouseEvent(w, NSEventTypeLeftMouseDown, p)];
  NSEvent* leftover = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseUp
                                         untilDate:nil
                                            inMode:NSDefaultRunLoopMode
                                           dequeue:YES];
  if (leftover) {
    [hit mouseUp:MouseEvent(w, NSEventTypeLeftMouseUp, p)];  // see ClickAt
  }
  Spin(0.1);
}

// Command bar with a URL selected: the field editor's view / layer tree is
// logged, the caret colour checked; holds while /tmp/xenon-hold exists so a
// capture from outside (screencapture in the caller's shell) can be taken.
void CommandBarLook(Env& e) {
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  id<XNBrowserModelProtocol> model = e.model;
  chrome::ExecuteCommand(e.b, IDC_FOCUS_LOCATION);
  Spin(0.6);
  XNCommandBar* bar = c.commandBar;
  Check(bar != nil, @"command bar opens");
  bar.queryText = @"https://meet.google.com/home";
  [w makeFirstResponder:bar.field];
  [bar.field selectText:nil];
  [bar.field applyCaretColor];
  Spin(0.6);
  NSTextView* fe = (NSTextView*)bar.field.currentEditor;
  auto dump = [](auto& visit, NSView* v, int depth) -> void {
    CALayer* l = v.layer;
    Note([NSString stringWithFormat:@"cmdbar tree %*s%@ frame=%@ layer=%@ border=%.1f bg=%d mask=%d sub=%lu",
                                    depth * 2, "", v.className, NSStringFromRect(v.frame),
                                    l.className, l.borderWidth, l.backgroundColor != nil,
                                    l.mask != nil, (unsigned long)l.sublayers.count]);
    for (NSView* sv in v.subviews) {
      visit(visit, sv, depth + 1);
    }
  };
  dump(dump, bar.field, 0);
  for (CALayer* sl in fe.layer.sublayers) {
    Note([NSString stringWithFormat:@"cmdbar editor sublayer %@ frame=%@ bg=%@ hidden=%d",
                                    sl.className, NSStringFromRect(sl.frame),
                                    sl.backgroundColor, (int)sl.hidden]);
  }
  for (CALayer* sl in bar.field.layer.sublayers) {
    Note([NSString stringWithFormat:@"cmdbar field sublayer %@ frame=%@ bg=%@ hidden=%d",
                                    sl.className, NSStringFromRect(sl.frame),
                                    sl.backgroundColor, (int)sl.hidden]);
  }
  NSColor* spaceColor = XNCleanBackgroundPoints(model.store.space.backgroundPoints).firstObject;
  Check(spaceColor && [fe.insertionPointColor isEqual:spaceColor],
        @"command bar caret takes the Space's colour");
  Check(spaceColor && [bar.spaceColor isEqual:spaceColor] &&
            [fe.selectedTextAttributes[NSBackgroundColorAttributeName]
                isEqual:[spaceColor colorWithAlphaComponent:0.35]],
        @"command bar row selection and text selection take the Space's colour");
  Note([NSString stringWithFormat:@"cmdbar editor=%@ insertionPointColor=%@ superview=%@",
                                  fe.className, fe.insertionPointColor, fe.superview.className]);
  // Hold for an external window capture while /tmp/xenon-hold exists.
  [fe setSelectedRange:NSMakeRange(fe.string.length, 0)];
  for (int i = 0; i < 300 && [NSFileManager.defaultManager fileExistsAtPath:@"/tmp/xenon-hold"]; ++i) {
    Spin(0.2);
  }
  [c dismissCommandBar];
  Spin(0.4);
}

void RunCommandBarLook() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: cmdbar-look");
  ResetXenon(e);
  NSScreen* test = BuiltInScreen();
  if (!test) {
    Check(false, @"cmdbar-look: pass --xenon-selftest-screen=<display name>");
    return;
  }
  NSRect vis = test.visibleFrame;
  [e.c.window setFrame:NSMakeRect(vis.origin.x + 80, vis.origin.y + 40, 1180, 780) display:YES];
  [e.c.window orderBack:nil];
  Spin(1.0);
  XNSpace* space = e.model.store.space;
  [e.model setBackgroundPoints:@[
    [NSColor colorWithSRGBRed:0.95 green:0.35 blue:0.45 alpha:1],
    [NSColor colorWithSRGBRed:0.25 green:0.45 blue:0.95 alpha:1]
  ] patternID:XNPatternTopography patternOpacity:0.6 forSpace:space];
  Spin(0.5);
  CommandBarLook(e);
  ResetXenon(e);
}

void RunOnscreen() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: onscreen");
  system([NSString stringWithFormat:@"rm -rf %@; mkdir -p %@", kOnscreenDir, kOnscreenDir]
             .UTF8String);
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  id<XNBrowserModelProtocol> model = e.model;
  NSScreen* builtIn = BuiltInScreen();
  if (!builtIn) {
    Check(false, @"onscreen: pass --xenon-selftest-screen=<display name>; refusing to use another display");
    return;
  }
  NSRect vis = builtIn.visibleFrame;
  Note([NSString stringWithFormat:@"built-in screen frame=%@ (screens=%lu, primary=%@)",
                                  NSStringFromRect(builtIn.frame),
                                  (unsigned long)NSScreen.screens.count,
                                  NSStringFromRect(NSScreen.screens.firstObject.frame)]);
  [w setFrame:NSMakeRect(vis.origin.x + 80, vis.origin.y + 40, 1180,
                         std::min<CGFloat>(780, vis.size.height - 80))
      display:YES];
  // Never activated or raised: the user is working in other windows.
  [w orderBack:nil];
  Spin(1.0);
  Check(w.screen == builtIn, @"test window is on the chosen test display");
  Note([NSString stringWithFormat:@"app active=%d key=%d frame=%@ appearance=%@",
                                  (int)NSApp.active, (int)w.isKeyWindow,
                                  NSStringFromRect(w.frame),
                                  NSApp.effectiveAppearance.name]);

  // Tabs, favorites, gradient background.
  XNTab* a = OpenPage(e, @"Alpha", @"lightyellow");
  OpenPage(e, @"Beta", @"thistle");
  XNTab* g = OpenPage(e, @"Gamma", @"honeydew");
  OpenPage(e, @"Delta", @"lightcyan");
  (void)g;
  for (NSString* n in @[ @"Alpha", @"Beta" ]) {
    XNTab* t = TabTitled(model.store.space, n);
    NSUInteger i = [model.store.space.tabs indexOfObjectIdenticalTo:t];
    PerformMenuItem([c.sidebar contextMenuForTabAtIndex:(NSInteger)i], @"Add to Favorites");
  }
  (void)a;
  NSArray<NSColor*>* pts = @[
    [NSColor colorWithSRGBRed:0.95 green:0.35 blue:0.45 alpha:1],
    [NSColor colorWithSRGBRed:0.98 green:0.80 blue:0.30 alpha:1],
    [NSColor colorWithSRGBRed:0.25 green:0.45 blue:0.95 alpha:1]
  ];
  XNSpace* space = model.store.space;
  [model setBackgroundPoints:pts patternID:XNPatternTopography patternOpacity:0.6
                    forSpace:space];
  Spin(0.5);
  Check(model.store.favorites.count == 2, @"two favorites for the favorites shots");

  // 1. Glass x blur, dark (system) appearance.
  struct {
    CGFloat glass, blur;
  } const combos[] = {{0, 0}, {0.75, 0}, {0, 0.75}, {0.75, 0.75}};
  for (auto k : combos) {
    [model setGlassLevel:k.glass panelBlur:k.blur forSpace:space];
    NSString* tag = [NSString stringWithFormat:@"glass%.2f-blur%.2f", k.glass, k.blur];
    ShotWin(w, [@"dark-window-" stringByAppendingString:tag]);
    ShotView(c.sidebar, [@"dark-sidebar-" stringByAppendingString:tag]);
  }
  // Light.
  w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  for (auto k : {combos[0], combos[3]}) {
    [model setGlassLevel:k.glass panelBlur:k.blur forSpace:space];
    NSString* tag = [NSString stringWithFormat:@"glass%.2f-blur%.2f", k.glass, k.blur];
    ShotWin(w, [@"light-window-" stringByAppendingString:tag]);
    ShotView(c.sidebar, [@"light-sidebar-" stringByAppendingString:tag]);
  }
  w.appearance = nil;
  [model setGlassLevel:0.75 panelBlur:0.75 forSpace:space];

  // 2. Favorites: unselected vs selected.
  Spin(0.3);
  ShotView(c.sidebar, @"dark-favorites-unselected");
  [model selectFavorite:model.store.favorites[1]];
  Spin(0.4);
  ShotView(c.sidebar, @"dark-favorites-selected");
  w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  Spin(0.5);
  ShotView(c.sidebar, @"light-favorites-selected");
  [model selectTab:TabTitled(model.store.space, @"Delta")];
  Spin(0.4);
  ShotView(c.sidebar, @"light-row-selected");
  w.appearance = nil;
  Spin(0.4);

  // 3. Customize popover and its emoji grid, dark then light.
  for (int light = 0; light < 2; ++light) {
    NSString* mode = light ? @"light" : @"dark";
    w.appearance = light ? [NSAppearance appearanceNamed:NSAppearanceNameAqua] : nil;
    Spin(0.4);
    c.sidebar.onCustomizeSpace();
    Spin(1.2);
    XNCustomizeSpacePanel* panel = c.customizePanel;
    Check(panel && panel.window, [NSString stringWithFormat:@"customize popover open (%@)", mode]);
    if (!panel) {
      continue;
    }
    panel.nameField.stringValue = @"Research";
    NSRect pr = panel.window.frame;
    ShotWin(w, [@"popover-" stringByAppendingString:mode]);
    const CFTimeInterval clickStart = CACurrentMediaTime();
    [panel.emojiButton performClick:nil];
    const CFTimeInterval clickMs = (CACurrentMediaTime() - clickStart) * 1000;
    // The picker opens on its Recents page without building the SF Symbol
    // catalog on the main thread (that took ~0.5-0.8 s).
    Check(clickMs < 250, [NSString stringWithFormat:@"customize: the emoji picker opens fast (%.0f ms, %@)",
                                                    clickMs, mode]);
    Spin(1.0);
    NSRect all = NSUnionRect(pr, w.frame);
    for (NSWindow* child in w.childWindows) {
      all = NSUnionRect(all, child.frame);
    }
    for (NSWindow* aw in NSApp.windows) {
      if (aw.visible && aw != w && aw != panel.window) {
        all = NSUnionRect(all, aw.frame);
      }
    }
    ShotWin(w, [@"popover-emoji-" stringByAppendingString:mode]);
    [panel.emojiButton selectEmoji:panel.emojiButton.emoji];
    Spin(0.4);
    [c closeCustomizePanel];
    Spin(0.5);
  }
  w.appearance = nil;

  // 4. New Space dialog (the real alert window, shown non-modally).
  for (int light = 0; light < 2; ++light) {
    NSString* mode = light ? @"light" : @"dark";
    XNNewSpaceForm* form = [[XNNewSpaceForm alloc] initWithDefaultEmoji:@"\U0001F680"
                                                        placeholderName:@"Space 2"];
    NSAlert* alert = [[NSAlert alloc] init];
    alert.messageText = @"New Space";
    alert.informativeText = @"Name your space and pick an icon.";
    [alert addButtonWithTitle:@"Create"];
    [alert addButtonWithTitle:@"Cancel"];
    [form installInAlert:alert];
    alert.window.appearance = [NSAppearance appearanceNamed:light ? NSAppearanceNameAqua
                                                                  : NSAppearanceNameDarkAqua];
    [alert layout];
    form.nameField.stringValue = @"Research";
    {
      // Regression: Return in the name field once hit an unimplemented action.
      BOOL ok = YES;
      @try {
        [form.nameField sendAction:form.nameField.action to:form.nameField.target];
      } @catch (NSException*) {
        ok = NO;
      }
      Check(ok, [NSString stringWithFormat:@"new space: Return in name field is safe (%@)", mode]);
    }
    NSRect fr = alert.window.frame;
    [alert.window setFrameOrigin:NSMakePoint(vis.origin.x + 20, vis.origin.y + 20)];
    [alert.window orderBack:nil];
    Spin(0.5);
    ShotWin(alert.window, [@"newspace-dialog-" stringByAppendingString:mode]);
    [alert.window orderOut:nil];
  }
  [w orderBack:nil];
  Spin(0.4);

  // 5. Drag a tab into the favorites: the drop box pads the tiles.
  {
    XNSidebarTabRow* row = nil;
    for (XNSidebarTabRow* r in TabRows(c)) {
      if ([r.tab.title isEqualToString:@"Gamma"]) {
        row = r;
      }
    }
    NSArray* tiles = FavoriteTiles(c);
    Check(row && tiles.count, @"drag: Gamma row and favorite tiles found");
    if (row && tiles.count) {
      NSRect tile = RectInWindow(tiles.lastObject);
      NSPoint to = NSMakePoint(NSMaxX(tile) + 20, NSMidY(tile));
      XNSidebarView* sidebar = c.sidebar;
      Drag(c, CenterInWindow(row), to, ^bool {
        ShotView(c.sidebar, @"dark-drag-into-favorites");
        NSRect dr = RectInWindow(sidebar.favoritesDropBoxView);
        NSRect tr = RectInWindow(sidebar.favoritesBoxView);
        Note([NSString stringWithFormat:@"drop box %@ tiles %@", NSStringFromRect(dr),
                                        NSStringFromRect(tr)]);
        return NSMinX(tr) - NSMinX(dr) >= 4 && NSMaxX(dr) - NSMaxX(tr) >= 4 &&
               NSMinY(tr) - NSMinY(dr) >= 4 && NSMaxY(dr) - NSMaxY(tr) >= 4 &&
               sidebar.tabDragTargetFavorites;
      }, @"drag into favorites: drop box pads the tiles by >= 4pt, target is favorites");
    }
    Check(model.store.favorites.count == 3, @"drop added a third favorite");
  }

  // 6. Click-through (in-process NSEvents into the real window: this tool has
  // no Accessibility trust, so real CGEvents cannot be posted).
  {
    [model selectTab:TabTitled(model.store.space, @"Delta")];
    Spin(0.4);
    [model navigateActiveTabTo:@"data:text/html,<title>t0</title><body%20style='margin:0'>"
                               @"<button%20style='position:fixed;left:0;top:0;width:100vw;"
                               @"height:100vh;font-size:40px'%20onclick=\"document.title="
                               @"'clicked'\">hit</button>"];
    TabStripModel* strip = e.strip;
    WaitFor(^{ return ActiveTitle(strip) == "t0" && ActiveDoneLoading(strip); }, 10);
    Spin(0.5);
    NSRect old = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
    NSPoint rowAt = NSMakePoint(NSMidX(old), NSMidY(old));
    XNSidebarTabRow* active = nil;
    for (XNSidebarTabRow* r in TabRows(c)) {
      if (r.tab == model.store.activeTab) {
        active = r;
      }
    }
    NSPoint atRow = active ? CenterInWindow(active) : rowAt;
    ShotWin(w, @"click-visible-before");
    DirectClick(c, atRow);
    Spin(0.6);
    Check(ActiveTitle(strip) == "t0", @"visible sidebar: click on its row did not reach the page");
    DirectClick(c, NSMakePoint(NSMidX(old), NSMinY(old) + 60));
    Spin(0.6);
    Check(ActiveTitle(strip) == "t0",
          @"visible sidebar: click on its empty area did not reach the page");
    [c toggleSidebar:nil];
    Spin(0.8);
    Check(!c.sidebarVisible && c.sidebar.clickThrough, @"sidebar hidden, click-through set");
    ShotWin(w, @"click-hidden-before");
    DirectClick(c, rowAt);
    bool got = WaitFor(^{ return ActiveTitle(strip) == "clicked"; }, 3);
    Check(got, @"hidden sidebar: click on its old region reached the page (title -> clicked)");
    ShotWin(w, @"click-hidden-after");
    [c toggleSidebar:nil];
    Spin(0.8);
  }

  // 7. Space switch crossfade: frames from the window server while switching.
  {
    [model addSpaceNamed:@"Second" emoji:@"\U0001F33F"];
    FollowNewSpace(e, @"Second");
    model = e.model;
    XNSpace* two = model.store.space;
    NSArray<NSColor*>* green = @[
      [NSColor colorWithSRGBRed:0.10 green:0.75 blue:0.35 alpha:1],
      [NSColor colorWithSRGBRed:0.05 green:0.55 blue:0.60 alpha:1]
    ];
    [model setBackgroundPoints:green patternID:XNPatternNone patternOpacity:0
                      forSpace:two];
    Spin(0.6);
    [model selectSpaceAtIndex:0];
    Spin(0.8);
    CGFloat scale = w.backingScaleFactor;
    NSRect side = [c.sidebar convertRect:c.sidebar.bounds toView:nil];
    // Sidebar interior box, image coords (top-left origin).
    NSRect box = NSMakeRect((side.origin.x + 10) * scale,
                            (w.frame.size.height - NSMaxY(side) + 120) * scale,
                            (side.size.width - 20) * scale, 60 * scale);
    NSBitmapImageRep* r0 = WindowImage(w);
    double start[3], end[3];
    AverageColor(r0, box, start);
    Note([NSString stringWithFormat:@"crossfade start (space 1) avg %.0f,%.0f,%.0f", start[0],
                                    start[1], start[2]]);
    [model selectSpaceAtIndex:1];
    NSMutableArray<NSBitmapImageRep*>* frames = [NSMutableArray array];
    NSMutableArray<NSNumber*>* times = [NSMutableArray array];
    NSDate* t0 = [NSDate date];
    for (int i = 0; i < 14; ++i) {
      NSBitmapImageRep* f = WindowImage(w);
      if (f) {
        [frames addObject:f];
        [times addObject:@(-[t0 timeIntervalSinceNow])];
      }
      Spin(0.02);
    }
    Spin(0.8);
    AverageColor(WindowImage(w), box, end);
    Note([NSString stringWithFormat:@"crossfade end (space 2) avg %.0f,%.0f,%.0f", end[0],
                                    end[1], end[2]]);
    int inbetween = 0;
    bool flash = false;
    double lo[3], hi[3];
    for (int i = 0; i < 3; ++i) {
      lo[i] = std::min(start[i], end[i]) - 12;
      hi[i] = std::max(start[i], end[i]) + 12;
    }
    NSInteger idx = 0;
    for (NSBitmapImageRep* f in frames) {
      double avg[3];
      AverageColor(f, box, avg);
      bool within = true, nearStart = true, nearEnd = true;
      for (int i = 0; i < 3; ++i) {
        within &= avg[i] >= lo[i] && avg[i] <= hi[i];
        nearStart &= std::fabs(avg[i] - start[i]) < 6;
        nearEnd &= std::fabs(avg[i] - end[i]) < 6;
      }
      inbetween += !nearStart && !nearEnd;
      flash |= !within;
      Note([NSString stringWithFormat:@"crossfade frame %ld t=%.3f avg %.0f,%.0f,%.0f", (long)idx,
                                      times[idx].doubleValue, avg[0], avg[1], avg[2]]);
      if (idx == 2 || idx == 4 || idx == 6) {
        [[f representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
            writeToFile:[NSString stringWithFormat:@"%@/crossfade-frame%ld.png", kOnscreenDir,
                                                   (long)idx]
             atomically:YES];
      }
      ++idx;
    }
    Check(inbetween >= 2, [NSString stringWithFormat:@"crossfade: %d frames blended between the "
                                                      @"two backgrounds",
                                                     inbetween]);
    Check(!flash, @"crossfade: no frame outside the two backgrounds (no flash)");
  }
  CommandBarLook(e);
  ResetXenon(e);
}

void RunAppearance() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: appearance");
  Check(ShownWindows().size() == 1 &&
            !BrowserOfType(BrowserWindowInterface::TYPE_POPUP) &&
            !BrowserOfType(BrowserWindowInterface::TYPE_APP) &&
            !BrowserOfType(BrowserWindowInterface::TYPE_APP_POPUP),
        @"startup opens only the main Xenon window");
  ResetXenon(e);
  const std::string base = PageBase();
  NSString* url = [base::SysUTF8ToNSString(base) stringByAppendingString:@"scheme.html"];
  TabStripModel* strip = e.strip;
  Profile* profile = e.b->GetProfile();
  ThemeService* theme = ThemeServiceFactory::GetForProfile(profile);
  [e.model navigateActiveTabTo:url];
  WaitFor(^{
    return ActiveTitle(strip).rfind("scheme-", 0) == 0;
  }, 10);

  NSMenu* menu = [e.c.sidebar settingsMenu];
  NSMenu* sub = nil;
  for (NSMenuItem* i in menu.itemArray) {
    if ([i.title isEqualToString:@"Appearance"]) sub = i.submenu;
  }
  [sub update];
  bool enabled = sub.itemArray.count == 3;
  for (NSMenuItem* i in sub.itemArray) enabled &= i.enabled;
  Check(enabled, @"gear menu Appearance items present and enabled");

  auto expect = ^(NSString* title, NSString* label) {
    bool ok = WaitFor(^{
      return ActiveTitle(strip) == base::SysNSStringToUTF8(title);
    }, 5);
    Check(ok, [NSString stringWithFormat:@"%@: page prefers-color-scheme -> %@ (title %s)",
                                         label, title, ActiveTitle(strip).c_str()]);
  };
  // Gear menu: Dark.
  [sub performActionForItemAtIndex:2];
  Spin(0.3);
  Check(theme->GetBrowserColorScheme() == ThemeService::BrowserColorScheme::kDark,
        @"Dark: Chromium browser colour scheme pref is kDark");
  Check(XNIsDarkAppearance(NSApp.effectiveAppearance) &&
            XNIsDarkAppearance(e.c.window.effectiveAppearance),
        @"Dark: Xenon app and window appearance are dark");
  expect(@"scheme-dark", @"Dark");
  Check(profile->GetPrefs()->GetInteger(::prefs::kBrowserColorScheme) == 2,
        @"Dark persisted in the profile pref");
  // Gear menu: Light.
  [sub performActionForItemAtIndex:1];
  Spin(0.3);
  Check(theme->GetBrowserColorScheme() == ThemeService::BrowserColorScheme::kLight &&
            !XNIsDarkAppearance(NSApp.effectiveAppearance),
        @"Light: pref kLight and Xenon light");
  expect(@"scheme-light", @"Light");
  // Settings window popup: Dark, then Match System.
  XNSettingsWindowController* settings = [XNSettingsWindowController sharedController];
  [settings showForModel:e.model section:XNSettingsSectionAppearance relativeToWindow:e.c.window];
  NSPopUpButton* popup = nil;
  for (NSPopUpButton* b in ViewsOfClass(settings.window.contentView, NSPopUpButton.class)) {
    if (b.numberOfItems == 3 && !popup) popup = b;
  }
  Check(popup != nil, @"Settings window has the appearance switch");
  [popup selectItemAtIndex:2];
  [popup sendAction:popup.action to:popup.target];
  expect(@"scheme-dark", @"Settings Dark");
  [popup selectItemAtIndex:0];
  [popup sendAction:popup.action to:popup.target];
  Spin(0.3);
  Check(theme->GetBrowserColorScheme() == ThemeService::BrowserColorScheme::kSystem &&
            NSApp.appearance == nil,
        @"Match System: pref kSystem, no app override");
  NSString* osTitle = XNIsDarkAppearance(NSApp.effectiveAppearance) ? @"scheme-dark"
                                                                    : @"scheme-light";
  expect(osTitle, @"Match System (follows the OS)");
  // Launch sync: Xenon takes the profile's scheme.
  theme->SetBrowserColorScheme(ThemeService::BrowserColorScheme::kDark);
  Spin(0.2);
  XNApplyAppearanceFromHost(XNAppearanceChoiceLight);
  Check(!XNIsDarkAppearance(NSApp.effectiveAppearance), @"host-only apply is light");
  theme->SetBrowserColorScheme(ThemeService::BrowserColorScheme::kSystem);
  XNApplyAppearanceFromHost(XNAppearanceChoiceSystem);
}



// ---- Settings: xenon.* prefs, gear, 3-dot menu ---------------------------

// Settings entry points (phase A of docs/xenon-settings-plan.md): tabs
// showing chrome://settings in every browser, and visible native Settings
// windows (XNSettingsWindowController's, identifier XenonSettingsWindow).
int ChromiumSettingsTabCount() {
  int n = 0;
  for (BrowserWindowInterface* bw : GetAllBrowserWindowInterfaces()) {
    TabStripModel* s = bw->GetTabStripModel();
    for (int i = 0; s && i < s->count(); ++i) {
      n += s->GetWebContentsAt(i)->GetVisibleURL().spec().rfind("chrome://settings", 0) == 0;
    }
  }
  return n;
}

int NativeSettingsWindowCount() {
  int n = 0;
  for (NSWindow* w in NSApp.windows) {
    n += w.visible && [w.identifier isEqualToString:@"XenonSettingsWindow"];
  }
  return n;
}

// |w|'s centre is on the display named by --xenon-selftest-screen.
bool OnSelftestScreen(NSWindow* w) {
  std::string name =
      base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII("xenon-selftest-screen");
  for (NSScreen* sc in NSScreen.screens) {
    if ([sc.localizedName isEqualToString:@(name.c_str())]) {
      NSRect f = w.frame;
      return NSPointInRect(NSMakePoint(NSMidX(f), NSMidY(f)), sc.frame);
    }
  }
  return false;
}

// One entry point: with the native window closed, |open| must show exactly
// one native Settings window for |model| on the test display, and no
// chrome://settings tab may appear. Then it runs again with the window open:
// still one window (brought front, not a second one).
void CheckSettingsEntry(NSString* name, id model, void (^open)(void)) {
  XNSettingsWindowController* settings = [XNSettingsWindowController sharedController];
  [settings.window orderOut:nil];
  const int tabs = ChromiumSettingsTabCount();
  open();
  WaitFor(^{ return settings.window.isVisible; }, 10);
  Spin(0.5);
  Check(settings.window.isVisible && NativeSettingsWindowCount() == 1 &&
            (!model || settings.model == model),
        [NSString stringWithFormat:@"settings entry %@: opens one native Settings window (visible %d, windows %d, "
                                   @"model %@ want %@)",
                                   name, (int)settings.window.isVisible, NativeSettingsWindowCount(),
                                   settings.model, model]);
  Check(ChromiumSettingsTabCount() == tabs,
        [NSString stringWithFormat:@"settings entry %@: no chrome://settings tab", name]);
  Check(settings.window.toolbarStyle == NSWindowToolbarStylePreference && settings.window.toolbar.items.count == 7 &&
            settings.panes.count == 7 && [settings.window.title isEqualToString:settings.currentPane.title] &&
            [settings.window.toolbar.selectedItemIdentifier isEqualToString:settings.currentPane.identifier],
        [NSString stringWithFormat:@"settings entry %@: toolbar-tab window (seven panes, title = pane)", name]);
  Check(OnSelftestScreen(settings.window),
        [NSString stringWithFormat:@"settings entry %@: window on the test display", name]);
  open();
  Spin(0.5);
  Check(settings.window.isVisible && NativeSettingsWindowCount() == 1 &&
            ChromiumSettingsTabCount() == tabs,
        [NSString stringWithFormat:@"settings entry %@: again keeps one window (visible %d, windows %d, "
                                   @"chromium settings tabs %d was %d)",
                                   name, (int)settings.window.isVisible, NativeSettingsWindowCount(),
                                   ChromiumSettingsTabCount(), tabs]);
}

// `--xenon-selftest=settings` only (it closes every window): Settings… with
// no browser window opens a window, then the native Settings window for it.
void RunSettingsNoWindow() {
  Note(@"scenario: settings with no browser window");
  XNSettingsWindowController* settings = [XNSettingsWindowController sharedController];
  [settings.window orderOut:nil];
  for (XNWindowHost* host in [XNWindowHost.allHosts copy]) {
    [host closeWindow];
  }
  for (XenonWindow* xw : XenonWindow::All()) {
    if (!xw->shared_member()) {
      xw->browser()->GetWindow()->Close();
    }
  }
  WaitFor(^{ return XenonWindow::All().empty(); }, 15);
  Check(XenonWindow::All().empty(), @"settings/no window: every window closed");
  if (!XenonWindow::All().empty()) {
    return;
  }
  Spin(0.5);
  CheckSettingsEntry(@"Settings… with no window", nil, ^{
    [NSApp sendAction:NSSelectorFromString(@"showPreferences:") to:NSApp.delegate from:nil];
    WaitFor(^{ return !XenonWindow::All().empty(); }, 15);
  });
  std::vector<XenonWindow*> all = XenonWindow::All();
  Check(!all.empty() && OnSelftestScreen(all.front()->controller().window),
        @"settings/no window: the window opened for Settings is on the test display");
  [settings.window orderOut:nil];
}

void RunSettingsScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: settings (xenon.* prefs, toolbar gear, 3-dot menu)");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  XNChromiumBrowserModel* model = e.model;
  Profile* profile = e.b->GetProfile();
  PrefService* prefs = profile->GetPrefs();
  TabStripModel* strip = e.strip;

  // Registered with the right defaults, and reachable from chrome://settings.
  Check(prefs->FindPreference(xenon::xprefs::kArchiveAfterSeconds),
        @"settings: archive-after is a profile pref");
  prefs->ClearPref(xenon::xprefs::kArchiveAfterSeconds);
  Spin(0.3);
  Check(model.archiveInterval == 12 * 60 * 60 && XNShellState.defaultSidebarVisible &&
            c.sidebarVisible,
        @"settings: defaults 12h, sidebar shown");

  // Live: archive-after.
  prefs->SetInteger(xenon::xprefs::kArchiveAfterSeconds, 7 * 24 * 3600);
  Check(model.archiveInterval == 7 * 24 * 3600,
        @"settings: archive-after pref change applies at once");
  model.archiveInterval = 0;
  Check(prefs->GetInteger(xenon::xprefs::kArchiveAfterSeconds) == 0,
        @"settings: setting archiveInterval writes the pref");
  // A shorter interval archives a stale tab right away.
  XNTab* stale = OpenPage(e, @"SetStale", @"lightyellow");
  OpenPage(e, @"SetActive", @"white");
  stale.lastActiveDate = [NSDate dateWithTimeIntervalSinceNow:-7200];
  prefs->SetInteger(xenon::xprefs::kArchiveAfterSeconds, 3600);
  Spin(0.5);
  bool archived = false;
  for (XNTab* t in model.store.archivedTabs) {
    archived |= [t.title isEqualToString:@"SetStale"];
  }
  Check(archived, @"settings: lowering archive-after archives idle tabs live");
  prefs->ClearPref(xenon::xprefs::kArchiveAfterSeconds);

  // Live: sidebar visible (Settings > General writes the defaults,
  // every open window follows).
  XNShellState.defaultSidebarVisible = NO;
  Spin(0.6);
  Check(!c.sidebarVisible && !c.shellState.sidebarVisible,
        @"settings: Show the sidebar off hides it live");
  XNShellState.defaultSidebarVisible = YES;
  Spin(0.6);
  Check(c.sidebarVisible, @"settings: Show the sidebar on docks it again");
  [c toggleSidebar:nil];
  Spin(0.5);
  Check(!XNShellState.defaultSidebarVisible && ShellStateFileValue(@"sidebar_visible") == 0,
        @"settings: the sidebar toggle saves the shell state file");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 300);
  [c updatePeekFromPointer];
  Spin(0.3);
  Check(c.sidebarPeeking, @"settings: the left edge peeks");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  [c toggleSidebar:nil];  // Pin it open (also from peek).
  Spin(0.5);
  Check(c.sidebarVisible && !c.sidebarPeeking && ShellStateFileValue(@"sidebar_visible") == 1,
        @"settings: pinned open from the peek: docked, saved");

  // Mapped Helium pref: "Show progress bar" is Xenon's loading bar.
  prefs->SetBoolean(::prefs::kHeliumShowProgressBar, false);
  Check(!model.showLoadingBar, @"settings: show_progress_bar=false hides the loading bar");
  prefs->ClearPref(::prefs::kHeliumShowProgressBar);
  Check(model.showLoadingBar, @"settings: show_progress_bar default shows it");

  // Mode: the browser colour scheme pref (the Xenon card's dropdown).
  prefs->SetInteger(::prefs::kBrowserColorScheme, 2);
  Spin(0.3);
  Check(XNCurrentAppearanceChoice() == XNAppearanceChoiceDark &&
            XNIsDarkAppearance(NSApp.effectiveAppearance),
        @"settings: colour mode pref = dark applies to Xenon live");
  prefs->SetInteger(::prefs::kBrowserColorScheme, 0);
  Spin(0.3);
  Check(XNCurrentAppearanceChoice() == XNAppearanceChoiceSystem,
        @"settings: colour mode pref = system applies live");

  // No gear in the toolbar; Settings… (Cmd+,) is in the app menu and opens
  // Xenon's native window; "Chromium Settings…" (no shortcut) opens chrome://settings.
  XNToolbarBubbleView* tb = c.toolbar;
  Check(tb.moreButton && ![tb respondsToSelector:NSSelectorFromString(@"settingsButton")],
        @"settings: toolbar has ⋯ and no gear");
  NSMenu* appMenu = [NSApp.mainMenu itemAtIndex:0].submenu;
  int nativeCount = 0, chromiumCount = 0;
  for (NSMenuItem* i in appMenu.itemArray) {
    nativeCount += [i.title isEqualToString:@"Settings…"];
    chromiumCount += [i.title isEqualToString:@"Chromium Settings…"];
  }
  NSMenuItem* nativeItem = [appMenu itemWithTitle:@"Settings…"];
  NSMenuItem* chromiumItem = [appMenu itemWithTitle:@"Chromium Settings…"];
  Check(nativeCount == 1 && chromiumCount == 1 && [nativeItem.keyEquivalent isEqualToString:@","] &&
            chromiumItem.keyEquivalent.length == 0,
        @"settings: app menu has one 'Settings…' (Cmd+,) and one 'Chromium Settings…' (no shortcut)");
  XNSettingsWindowController* nativeSettings = [XNSettingsWindowController sharedController];
  // Every Settings entry point opens the one native window, never
  // chrome://settings. The app menu's item is AppController's
  // -showPreferences: (Cmd+, is its key equivalent: Chromium never turns it
  // into IDC_OPTIONS), hooked by xenon::ShowNativeSettings().
  Check(nativeItem.action == NSSelectorFromString(@"showPreferences:") &&
            nativeItem.target == NSApp.delegate,
        @"settings: the app menu's Settings… is AppController -showPreferences:");
  BrowserWindowInterface* browser = e.b;
  CheckSettingsEntry(@"IDC_OPTIONS (3-dot menu)", model, ^{
    chrome::ExecuteCommand(browser, IDC_OPTIONS);
  });
  CheckSettingsEntry(@"app menu Settings…", model, ^{
    [NSApp sendAction:nativeItem.action to:nativeItem.target from:nativeItem];
  });
  CheckSettingsEntry(@"Cmd+, (key equivalent)", model, ^{
    // The window's key-equivalent path first, then the main menu (what
    // -[NSApplication sendEvent:] does), all in process.
    NSEvent* ev = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                   location:NSZeroPoint
                              modifierFlags:NSEventModifierFlagCommand
                                  timestamp:NSProcessInfo.processInfo.systemUptime
                               windowNumber:c.window.windowNumber
                                    context:nil
                                 characters:@","
                charactersIgnoringModifiers:@","
                                  isARepeat:NO
                                    keyCode:43 /* kVK_ANSI_Comma */];
    if (![c.window performKeyEquivalent:ev]) {
      [NSApp.mainMenu performKeyEquivalent:ev];
    }
  });
  CheckSettingsEntry(@"AppController -showPreferences:", model, ^{
    [NSApp sendAction:NSSelectorFromString(@"showPreferences:") to:NSApp.delegate from:nil];
  });
  CheckSettingsEntry(@"AppController IDC_OPTIONS (no key browser window)", model, ^{
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"Settings…"
                                                  action:NSSelectorFromString(@"commandDispatch:")
                                           keyEquivalent:@""];
    item.tag = IDC_OPTIONS;
    [NSApp sendAction:item.action to:NSApp.delegate from:item];
  });
  {
    // A window without Xenon chrome (undocked DevTools) in front.
    PrefService* p = e.b->GetProfile()->GetPrefs();
    base::DictValue dict = p->GetDict(prefs::kDevToolsPreferences).Clone();
    dict.Set("currentDockState", "\"undocked\"");
    p->SetDict(prefs::kDevToolsPreferences, std::move(dict));
    chrome::ExecuteCommand(e.b, IDC_DEV_TOOLS);
    WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_DEVTOOLS) != nullptr; }, 10);
    BrowserWindowInterface* devtools = BrowserOfType(BrowserWindowInterface::TYPE_DEVTOOLS);
    Check(devtools != nullptr, @"settings: undocked DevTools opened");
    if (devtools) {
      Spin(1);
      // Chromium disables IDC_OPTIONS in windows without the main UI (DevTools),
      // so the command itself does nothing there; Cmd+, still reaches Xenon's
      // Settings through the window's key equivalents / the main menu.
      Check(!chrome::IsCommandEnabled(devtools, IDC_OPTIONS),
            @"settings: IDC_OPTIONS is disabled in a DevTools window (Chromium)");
      CheckSettingsEntry(@"Cmd+, in DevTools", model, ^{
        NSWindow* dw = OwnNSWindow(devtools);
        NSEvent* ev = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                       location:NSZeroPoint
                                  modifierFlags:NSEventModifierFlagCommand
                                      timestamp:NSProcessInfo.processInfo.systemUptime
                                   windowNumber:dw.windowNumber
                                        context:nil
                                     characters:@","
                    charactersIgnoringModifiers:@","
                                      isARepeat:NO
                                        keyCode:43];
        if (![dw performKeyEquivalent:ev]) {
          [NSApp.mainMenu performKeyEquivalent:ev];
        }
      });
      CheckSettingsEntry(@"Settings… with DevTools in front", model, ^{
        [NSApp sendAction:nativeItem.action to:nativeItem.target from:nativeItem];
      });
      devtools->GetWindow()->Close();
      WaitFor(^{ return BrowserOfType(BrowserWindowInterface::TYPE_DEVTOOLS) == nullptr; }, 10);
    }
    dict = p->GetDict(prefs::kDevToolsPreferences).Clone();
    dict.Remove("currentDockState");
    p->SetDict(prefs::kDevToolsPreferences, std::move(dict));
  }
  // The Links (Pathfinder) section is there, on the shared store.
  [nativeSettings showForModel:model section:XNSettingsSectionPathfinder relativeToWindow:c.window];
  Check(nativeSettings.pathfinderView != nil && nativeSettings.pathfinderView.window == nativeSettings.window &&
            nativeSettings.store == XNPathfinderStore.shared,
        @"settings: the Pathfinder section shows (shared local-state store)");
  Check([nativeSettings.currentPane.identifier isEqualToString:@"links"] &&
            [nativeSettings.window.title isEqualToString:@"Links"],
        @"settings: the old Pathfinder section id opens the Links pane");
  {
    // The Links pane is global and its picker lists the model's profiles.
    XNPathfinderSettingsView* links = nativeSettings.pathfinderView;
    NSArray<XNProfileInfo*>* infos = model.profiles;
    BOOL same = links.pickerProfiles.count == infos.count && infos.count > 0;
    for (NSUInteger i = 0; same && i < infos.count; ++i) {
      same = [links.pickerProfiles[i].identifier isEqualToString:infos[i].identifier] &&
             [links.pickerProfiles[i].name isEqualToString:infos[i].name];
    }
    Check(same && links.cards.count == 2,
          @"settings: Links pane lists the model's profiles in the picker");
    // Routing is always automatic: no global Auto-routing / close-original
    // switches, no per-rule Always box; a new rule's action is Auto.
    Check(![links respondsToSelector:NSSelectorFromString(@"autoRoutingSwitch")] &&
              ![links respondsToSelector:NSSelectorFromString(@"closeOriginalSwitch")] &&
              ![XNPathfinderRuleRowView instancesRespondToSelector:NSSelectorFromString(@"alwaysCheckbox")] &&
              [XNPathfinderRule new].action == XNPathfinderActionAuto,
          @"settings: Links has no Auto-routing / close-original / Always options; rules default to Auto");
    // Every switch row in the Links pane is the settings row height.
    [links.window.contentView layoutSubtreeIfNeeded];
    BOOL uniform = YES;
    NSUInteger switches = 0;
    for (NSSwitch* sw in @[ links.enabledSwitch, links.smartCheckSwitch ]) {
      ++switches;
      uniform = uniform && fabs(NSHeight(sw.superview.frame) - 30) < 0.5;
    }
    Check(uniform && switches == 2 && links.tableView.rowHeight == 30,
          [NSString stringWithFormat:@"settings: Links switch and rule rows are 30 pt (switch row %.1f, rule row %.1f)",
                                     NSHeight(links.enabledSwitch.superview.frame), links.tableView.rowHeight]);
  }
  {
    // Advanced: the Chromium buttons and the data folder (the user data dir).
    [nativeSettings showForModel:model section:XNSettingsSectionAdvanced relativeToWindow:c.window];
    XNAdvancedPane* advanced = (XNAdvancedPane*)nativeSettings.currentPane;
    Check([advanced isKindOfClass:XNAdvancedPane.class] && advanced.chromiumSettingsButton && advanced.chromiumPrivacyButton &&
              advanced.resetButton && advanced.openDataFolderButton.enabled && advanced.dataFolderURL.isFileURL,
          @"settings: Advanced pane has the Chromium buttons, reset and the data folder");
  }
  {
    // General: default browser (the real shell_integration check answers).
    [nativeSettings showForModel:model section:XNSettingsSectionGeneral relativeToWindow:c.window];
    XNGeneralPane* general = (XNGeneralPane*)nativeSettings.currentPane;
    Check([general isKindOfClass:XNGeneralPane.class] && general.defaultBrowserLabel && general.makeDefaultButton,
          @"settings: General pane has the default browser row");
    WaitFor(^{ return ![general.defaultBrowserLabel.stringValue hasPrefix:@"Checking"]; }, 10);
    Check([general.defaultBrowserLabel.stringValue containsString:@"default browser"] &&
              ![general.defaultBrowserLabel.stringValue hasPrefix:@"Checking"],
          @"settings: General pane shows the real default-browser state");
    // The window's position and pane are stored in the user data dir.
    [nativeSettings selectSection:XNSettingsSectionLinks];
    NSString* folder = model.dataFolderURL.path;
    Check([nativeSettings.stateFileURL.path hasPrefix:folder] && [nativeSettings.savedPaneIdentifier isEqualToString:@"links"],
          @"settings: the Settings window stores its last pane in the user data dir");
    [nativeSettings selectSection:XNSettingsSectionGeneral];
  }
  [nativeSettings.window orderOut:nil];
  [NSApp sendAction:chromiumItem.action to:chromiumItem.target from:chromiumItem];
  WaitFor(^{ return ActiveURL(strip).find("chrome://settings") == 0; }, 10);
  Check(ActiveURL(strip).find("chrome://settings") == 0,
        @"settings: 'Chromium Settings…' opens chrome://settings");

  // The 3-dot menu: contents, commands, key equivalents, enabled state.
  NSMenu* menu = [tb makeAppMenu];
  [menu update];
  Check([menu itemWithTitle:@"New Incognito Window"] != nil &&
            [menu itemWithTitle:@"Settings…"] == nil && [menu itemWithTitle:@"Quit"] != nil,
        @"menu: built from the real model");
  struct { XNBrowserCommand cmd; int idc; } map[] = {
    {XNBrowserCommandNewTab, IDC_NEW_TAB},
    {XNBrowserCommandNewWindow, IDC_NEW_WINDOW},
    {XNBrowserCommandNewIncognitoWindow, IDC_NEW_INCOGNITO_WINDOW},
    {XNBrowserCommandShowHistory, IDC_SHOW_HISTORY},
    {XNBrowserCommandShowDownloads, IDC_SHOW_DOWNLOADS},
    {XNBrowserCommandShowBookmarks, IDC_SHOW_BOOKMARK_MANAGER},
    {XNBrowserCommandZoomOut, IDC_ZOOM_MINUS},
    {XNBrowserCommandZoomReset, IDC_ZOOM_NORMAL},
    {XNBrowserCommandZoomIn, IDC_ZOOM_PLUS},
    {XNBrowserCommandToggleFullscreen, IDC_FULLSCREEN},
    {XNBrowserCommandPrint, IDC_PRINT},
    {XNBrowserCommandFind, IDC_FIND},
    {XNBrowserCommandSavePage, IDC_SAVE_PAGE},
    {XNBrowserCommandShowExtensions, IDC_MANAGE_EXTENSIONS},
    {XNBrowserCommandTaskManager, IDC_TASK_MANAGER},
    {XNBrowserCommandDeveloperTools, IDC_DEV_TOOLS},
    {XNBrowserCommandClearBrowsingData, IDC_CLEAR_BROWSING_DATA},
    {XNBrowserCommandSettings, IDC_OPTIONS},
    {XNBrowserCommandAbout, IDC_ABOUT},
    {XNBrowserCommandHelp, IDC_HELP_PAGE_VIA_MENU},
    {XNBrowserCommandQuit, IDC_EXIT},
  };
  bool mapped = true, enabledMatches = true;
  for (auto& m : map) {
    mapped &= XNChromiumCommandForBrowserCommand(m.cmd) == m.idc;
    enabledMatches &= [model isBrowserCommandEnabled:m.cmd] ==
                      chrome::IsCommandEnabled(e.b, m.idc);
  }
  Check(mapped, @"menu: every command maps to its IDC_*");
  Check(enabledMatches, @"menu: enabled state is chrome::IsCommandEnabled");
  Check([[menu itemWithTitle:@"New Tab"] isEnabled], @"menu: New Tab enabled");

  // Actions run the right Chromium commands (logged, not executed).
  [model setLogsBrowserCommandsOnly:YES];
  XNAppMenuHandler* handler = XNAppMenuHandlerForMenu(menu);
  NSMutableArray<NSNumber*>* expected = [NSMutableArray array];
  auto run = [&](NSMenuItem* item) {
    if (item.isSeparatorItem || item.view || item.action != @selector(performBrowserCommand:)) {
      return;
    }
    [handler performBrowserCommand:item];
    [expected addObject:@(XNChromiumCommandForBrowserCommand((XNBrowserCommand)item.tag))];
  };
  for (NSMenuItem* i in menu.itemArray) {
    run(i);
    for (NSMenuItem* sub in i.submenu.itemArray) {
      run(sub);
    }
  }
  [handler zoomInClicked:nil];
  [expected addObject:@(IDC_ZOOM_PLUS)];
  [handler zoomOutClicked:nil];
  [expected addObject:@(IDC_ZOOM_MINUS)];
  [handler zoomResetClicked:nil];
  [expected addObject:@(IDC_ZOOM_NORMAL)];
  [handler fullscreenClicked:nil];
  [expected addObject:@(IDC_FULLSCREEN)];
  Check([model.loggedChromiumCommands isEqualToArray:expected] && expected.count >= 20,
        [NSString stringWithFormat:@"menu: actions invoke %@ (got %@)", expected,
                                   model.loggedChromiumCommands]);
  [model setLogsBrowserCommandsOnly:NO];

  // Key equivalents are Chromium's (its main menu), when it has them.
  NSMenuItem* native = model.browserMenuItems[@(XNBrowserCommandNewTab)];
  NSMenuItem* newTab = [menu itemWithTitle:@"New Tab"];
  Check(!native || ([newTab.keyEquivalent isEqualToString:native.keyEquivalent] &&
                    newTab.keyEquivalentModifierMask == native.keyEquivalentModifierMask),
        @"menu: New Tab shows Chromium's accelerator");

  // Zoom for real: + zooms the page, reset restores.
  OpenPage(e, @"ZoomPage", @"white");
  [handler zoomInClicked:nil];
  Spin(0.3);
  Check(model.activeZoomPercent > 100, @"menu: zoom + zooms the page");
  [handler zoomResetClicked:nil];
  Spin(0.3);
  Check(model.activeZoomPercent == 100, @"menu: zoom reset");

  // Presenter hook: ⋯ builds the menu and hands it to the presenter.
  __block bool presented = false;
  __block NSMenu* shown = nil;
  tb.menuPresenter = ^(NSMenu* m, NSView* anchor) {
    presented = m.itemArray.count > 10 && anchor == tb.moreButton;
    shown = m;
  };
  [tb.moreButton performClick:nil];
  tb.menuPresenter = nil;
  Check(presented, @"menu: ⋯ presents the menu under itself");
  // Share is in the ⋯ menu (after Save Page As…), not a toolbar button.
  {
    NSInteger shareAt = [shown indexOfItemWithTitle:@"Share"];
    NSInteger saveAt = [shown indexOfItemWithTitle:@"Save Page As…"];
    BOOL buttonInBar = NO;
    NSMutableArray<NSView*>* views = [NSMutableArray arrayWithObject:tb];
    while (views.count) {
      NSView* v = views.lastObject;
      [views removeLastObject];
      if ([v isKindOfClass:NSButton.class] && ([v.toolTip isEqualToString:@"Share"] ||
                                               [((NSButton*)v).title isEqualToString:@"Share"])) {
        buttonInBar = YES;
      }
      [views addObjectsFromArray:v.subviews];
    }
    Check(shareAt >= 0 && shareAt == saveAt + 1 && !buttonInBar,
          [NSString stringWithFormat:@"menu: Share sits in the ⋯ menu after Save Page As… (at %ld, save %ld), "
                                     @"no Share button in the top bar (%d)",
                                     (long)shareAt, (long)saveAt, buttonInBar]);
  }
  Snapshot(c.window, @"settings-toolbar");
}

// ---- Benchmark (`--xenon-selftest=bench`) -------------------------------
// Runs with Xenon on or off (`--disable-features=XenonUI`): everything but the
// sidebar / command bar steps uses plain Chromium APIs. Results go to stderr
// as `XENON-BENCH <key> <value>` lines. See xenon/BENCHMARKS.md.
//   --xenon-bench-base=http://127.0.0.1:PORT/   (light.html, heavy.html)
//   --xenon-bench-public=url1,url2,url3         (optional)
//   --xenon-bench-phases=startup,load,newtab,switch,sidebar (default: all;
//                         `startup` alone quits right after the first load)
double g_bench_window_visible = 0, g_bench_first_load = 0;  // epoch seconds
NSTimer* g_bench_timer = nil;

double Wall() {
  return NSDate.date.timeIntervalSince1970;
}

double ProcessStartWall() {
  int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, (int)getpid()};
  struct kinfo_proc info;
  size_t size = sizeof(info);
  if (sysctl(mib, 4, &info, &size, nullptr, 0) != 0) {
    return 0;
  }
  return info.kp_proc.p_starttime.tv_sec + info.kp_proc.p_starttime.tv_usec / 1e6;
}

void BenchEmit(NSString* key, double value) {
  fprintf(stderr, "XENON-BENCH %s %.3f\n", key.UTF8String, value);
  fflush(stderr);
}

// Starts at the first call (window creation), before the window shows.
void BenchStartTimer() {
  if (g_bench_timer) {
    return;
  }
  g_bench_timer = [NSTimer
      scheduledTimerWithTimeInterval:0.002
                             repeats:YES
                               block:^(NSTimer* t) {
    std::vector<BrowserWindowInterface*> all = GetAllBrowserWindowInterfaces();
    if (all.empty()) {
      return;
    }
    if (g_bench_window_visible == 0) {
      NSWindow* w = WindowOf(all.front());
      if (w && w.visible) {
        g_bench_window_visible = Wall();
      }
    }
    content::WebContents* c = all.front()->GetTabStripModel()->GetActiveWebContents();
    if (g_bench_first_load == 0 && g_bench_window_visible != 0 && c &&
        !c->IsLoading() && c->GetLastCommittedURL().SchemeIsHTTPOrHTTPS()) {
      g_bench_first_load = Wall();
      [t invalidate];
    }
  }];
  [NSRunLoop.mainRunLoop addTimer:g_bench_timer forMode:NSRunLoopCommonModes];
}

double NowS() {
  return NSProcessInfo.processInfo.systemUptime;
}

// Navigates the active tab; returns ms until committed and loaded (-1 on
// timeout).
double TimedLoad(content::WebContents* wc, const GURL& url) {
  const content::NavigationEntry* before = wc->GetController().GetLastCommittedEntry();
  double t0 = NowS();
  content::NavigationController::LoadURLParams params(url);
  params.transition_type = ui::PAGE_TRANSITION_TYPED;
  wc->GetController().LoadURLWithParams(params);
  while (NowS() - t0 < 30) {
    const content::NavigationEntry* now = wc->GetController().GetLastCommittedEntry();
    if (now && now != before && !wc->IsLoading() && !wc->GetController().GetPendingEntry()) {
      return (NowS() - t0) * 1000;
    }
    Spin(0.001);
  }
  return -1;
}

double RssMB() {
  mach_task_basic_info info;
  mach_msg_type_number_t n = MACH_TASK_BASIC_INFO_COUNT;
  if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &n) !=
      KERN_SUCCESS) {
    return 0;
  }
  return info.resident_size / 1048576.0;
}

// Main-thread drain: time until three chained zero-delay main-queue blocks
// ran (queued layout / coalesced model updates included).
double DrainMs(double t0) {
  __block int hops = 0;
  __block void (^recur)(void) = nil;
  recur = ^{
    if (++hops < 3) {
      dispatch_async(dispatch_get_main_queue(), recur);
    }
  };
  dispatch_async(dispatch_get_main_queue(), recur);
  while (hops < 3) {
    Spin(0.0005);
  }
  recur = nil;  // Break the block's self-reference.
  return (NowS() - t0) * 1000;
}

void RunBench() {
  const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  std::string base_url = cl->GetSwitchValueASCII("xenon-bench-base");
  std::string pub = cl->GetSwitchValueASCII("xenon-bench-public");
  std::string phases = cl->HasSwitch("xenon-bench-phases")
                           ? cl->GetSwitchValueASCII("xenon-bench-phases")
                           : "startup,load,newtab,switch,sidebar";
  auto has = [&](const char* p) { return phases.find(p) != std::string::npos; };
  const bool xenon = !ShownWindows().empty();
  fprintf(stderr, "XENON-BENCH mode %s\n", xenon ? "xenon" : "stock");

  WaitFor(^{ return g_bench_first_load != 0; }, 60);
  double start = ProcessStartWall();
  BenchEmit(@"startup_window_ms", (g_bench_window_visible - start) * 1000);
  BenchEmit(@"startup_firstload_ms", (g_bench_first_load - start) * 1000);
  if (!has("load")) {
    return;
  }
  std::vector<BrowserWindowInterface*> all = GetAllBrowserWindowInterfaces();
  BrowserWindowInterface* b = all.front();
  TabStripModel* strip = b->GetTabStripModel();
  NSWindow* win = WindowOf(b);
  XenonWindow* xw = xenon ? ShownWindows().front() : nullptr;
  XNBrowserWindowController* c = xw ? xw->controller() : nil;
  Spin(2);

  // Page load.
  for (int i = 0; i < 7; ++i) {
    BenchEmit(@"load_local_heavy_ms",
              TimedLoad(strip->GetActiveWebContents(),
                        GURL(base_url + "heavy.html?r=" + std::to_string(i))));
    Spin(0.3);
  }
  if (!pub.empty()) {
    size_t pos = 0;
    while (pos < pub.size()) {
      size_t comma = pub.find(',', pos);
      std::string site = pub.substr(pos, comma == std::string::npos ? comma : comma - pos);
      pos = comma == std::string::npos ? pub.size() : comma + 1;
      for (int i = 0; i < 5; ++i) {
        BenchEmit([NSString stringWithFormat:@"load_public_%s_ms", site.c_str()],
                  TimedLoad(strip->GetActiveWebContents(), GURL(site)));
        Spin(0.5);
      }
    }
  }
  TimedLoad(strip->GetActiveWebContents(), GURL(base_url + "light.html"));
  Spin(3);
  BenchEmit(@"rss_1tab_mb", RssMB());

  // New tab: Cmd+T -> command bar (Xenon) / New Tab Page loaded (stock); then
  // Enter -> page committed.
  if (has("newtab")) {
    for (int i = 0; i < 7; ++i) {
      int count = strip->count();
      double t0 = NowS();
      chrome::ExecuteCommand(b, IDC_NEW_TAB);
      double ms = -1;
      while (NowS() - t0 < 10) {
        if (xenon) {
          if (FieldEditor(win)) {
            ms = (NowS() - t0) * 1000;
            break;
          }
        } else if (strip->count() == count + 1 && strip->GetActiveWebContents() &&
                   !strip->GetActiveWebContents()->IsLoading() &&
                   strip->GetActiveWebContents()->GetLastCommittedURL().is_valid()) {
          ms = (NowS() - t0) * 1000;
          break;
        }
        Spin(0.001);
      }
      BenchEmit(@"newtab_visible_ms", ms);
      Spin(0.3);
      std::string target = base_url + "light.html?n=" + std::to_string(i);
      double e0 = NowS(), e1 = -1;
      if (xenon) {
        NSTextView* fe = FieldEditor(win);
        [fe selectAll:nil];
        [fe insertText:base::SysUTF8ToNSString(target) replacementRange:fe.selectedRange];
        Spin(0.15);
        e0 = NowS();
        KeyPress(win, @"\r", 36);
        while (NowS() - e0 < 15) {
          content::WebContents* wc = strip->GetActiveWebContents();
          if (strip->count() == count + 1 && wc && !wc->IsLoading() &&
              wc->GetLastCommittedURL().spec() == target) {
            e1 = NowS();
            break;
          }
          Spin(0.001);
        }
      } else {
        content::WebContents* wc = strip->GetActiveWebContents();
        e0 = NowS();
        e1 = TimedLoad(wc, GURL(target)) >= 0 ? NowS() : -1;
      }
      BenchEmit(@"newtab_enter_commit_ms", e1 < 0 ? -1 : (e1 - e0) * 1000);
      Spin(0.3);
      while (strip->count() > 1) {
        strip->CloseWebContentsAt(strip->count() - 1, TabCloseTypes::CLOSE_NONE);
      }
      Spin(0.3);
    }
  }

  // 30 tabs: memory, tab switch.
  if (has("switch")) {
    for (int i = 1; i < 30; ++i) {
      if (xenon) {
        [c.model addNewTabWithURL:base::SysUTF8ToNSString(base_url + "light.html?t=" +
                                                         std::to_string(i))];
      } else {
        b->GetTabStripModel()->delegate()->AddTabAt(
            GURL(base_url + "light.html?t=" + std::to_string(i)), -1, true);
      }
      Spin(0.05);
    }
    WaitFor(^{
      for (int i = 0; i < strip->count(); ++i) {
        if (strip->GetWebContentsAt(i)->IsLoading()) {
          return false;
        }
      }
      return strip->count() >= 30;
    }, 60);
    Spin(4);
    BenchEmit(@"rss_30tabs_mb", RssMB());
    for (int round = 0; round < 3; ++round) {
      for (int i = 0; i < strip->count(); ++i) {
        int target = (i * 7 + round) % strip->count();
        double t0 = NowS();
        strip->ActivateTabAt(target);
        double sync = (NowS() - t0) * 1000;
        BenchEmit(@"tabswitch_sync_ms", sync);
        BenchEmit(@"tabswitch_settled_ms", DrainMs(t0));
        Spin(0.02);
      }
    }
  }

  // 200 tabs: build time, window relayout, sidebar scroll.
  if (has("sidebar")) {
    double t0 = NowS();
    for (int i = strip->count(); i < 200; ++i) {
      if (xenon) {
        [c.model addNewTabWithURL:[NSString stringWithFormat:
            @"data:text/html,<title>Tab number %d lorem ipsum dolor</title>", i]];
      } else {
        strip->delegate()->AddTabAt(
            GURL(base::StringPrintf("data:text/html,<title>Tab number %d lorem ipsum dolor</title>", i)),
            -1, true);
      }
      DrainMs(NowS());
    }
    BenchEmit(@"add_to_200tabs_total_ms", (NowS() - t0) * 1000);
    Spin(3);
    BenchEmit(@"rss_200tabs_mb", RssMB());
    NSRect f0 = win.frame;
    for (int i = 0; i < 30; ++i) {
      NSRect f = f0;
      f.size.width -= (i % 2) ? 0 : 60;
      double t1 = NowS();
      [win setFrame:f display:YES];
      [win.contentView layoutSubtreeIfNeeded];
      [win displayIfNeeded];
      BenchEmit(@"relayout_200tabs_ms", DrainMs(t1));
      Spin(0.02);
    }
    [win setFrame:f0 display:YES];
    if (xenon) {
      NSScrollView* sv = nil;
      for (NSScrollView* v in ViewsOfClass(c.sidebar, NSScrollView.class)) {
        if (!sv || NSHeight(v.frame) > NSHeight(sv.frame)) sv = v;
      }
      if (sv) {
        NSClipView* clip = sv.contentView;
        CGFloat maxY = MAX(0, NSHeight(sv.documentView.frame) - NSHeight(clip.bounds));
        BenchEmit(@"sidebar_scroll_range_pt", maxY);
        for (int i = 0; i < 120; ++i) {
          CGFloat y = maxY * (i <= 60 ? i / 60.0 : (120 - i) / 60.0);
          double t1 = NowS();
          [clip scrollToPoint:NSMakePoint(0, y)];
          [sv reflectScrolledClipView:clip];
          [win displayIfNeeded];
          BenchEmit(@"sidebar_scroll_frame_ms", (NowS() - t1) * 1000);
          Spin(0.004);
        }
      }
    }
  }
}

// Settings > Profiles on real profiles: the pane adds a profile (a new
// profile directory and its first Space), writes profile B's own prefs
// (archive time, download folder, search suggestions, default engine) while
// Space A is the one shown, opens B's chrome://settings pages in B's Space,
// renames B (display name only) and removes it (its directory is deleted).
void RunProfiles() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: profiles (Settings > Profiles)");
  ResetXenon(e);
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNChromiumBrowserModel* home = e.model;
  Profile* homeProfile = e.b->GetProfile();
  PrefService* homePrefs = homeProfile->GetPrefs();
  homePrefs->ClearPref(xenon::xprefs::kArchiveAfterSeconds);
  // Explicit, not cleared: Helium's default is off, the checks below want a
  // known "on" in both profiles to see Beta's switch change only Beta.
  homePrefs->SetBoolean(::prefs::kSearchSuggestEnabled, true);
  const std::string homeDownloads =
      DownloadPrefs::FromBrowserContext(homeProfile)->DownloadPath().value();
  NSString* homeDir = base::SysUTF8ToNSString(homeProfile->GetPath().BaseName().AsUTF8Unsafe());
  XNWindowHost* group = [XNWindowHost hostOfModel:home];
  Check(home.profiles.count == 1 &&
            [home.profiles[0].identifier isEqualToString:homeDir] &&
            [home.profiles[0].name isEqualToString:@"Home"],
        @"profiles: one profile (Home's directory) backing one Space");
  Check(![home canRemoveProfile:homeDir], @"profiles: the last profile cannot be removed");

  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  wc.animationsEnabled = NO;
  [wc showForModel:home section:XNSettingsSectionProfiles relativeToWindow:e.c.window];
  XNProfilesPane* pane = (XNProfilesPane*)wc.currentPane;
  Check([pane isKindOfClass:XNProfilesPane.class] && OnSelftestScreen(wc.window),
        @"profiles: the pane shows on the test display");
  WaitFor(^{ return pane.shownSettings != nil; }, 10);
  Check(pane.shownSettings && [pane.shownSettings.profileID isEqualToString:homeDir] &&
            pane.shownSettings.searchEngines.count > 0 && !pane.removeButton.enabled,
        @"profiles: Home's settings and search engines are read; remove is off");

  // Add: a profile directory and its first Space.
  const size_t dirsBefore = registry.profileDirs.count;
  [pane addProfileNamed:@"Beta" emoji:@"🅱️"];
  NSString* betaDir = pane.selectedProfileID;
  XNStoredSpace* betaSpace = [registry spaceForProfileDir:betaDir];
  Check(registry.profileDirs.count == dirsBefore + 1 && betaDir.length && ![betaDir isEqualToString:homeDir] &&
            [betaSpace.name isEqualToString:@"Beta"] && [[registry displayNameForProfileDir:betaDir] isEqualToString:@"Beta"],
        [NSString stringWithFormat:@"profiles: Add makes profile %@ with its first Space (%@)", betaDir,
                                   RegistrySummary()]);
  const base::FilePath betaPath = [registry profilePathForSpace:betaSpace];
  Check(WaitFor(^{ return [registry loadedProfileForSpace:betaSpace] != nullptr &&
                          DirExists(betaPath); }, 20),
        @"profiles: the new profile's directory is created and loaded");
  Check(FollowNewSpace(e, @"Beta"), @"profiles: the window shows the new Space (New Space flow)");
  Check(SwitchToSpace(e, @"Home") && e.model == home, @"profiles: back on Home (Space A shown)");
  Profile* beta = [registry loadedProfileForSpace:betaSpace];
  beta->GetPrefs()->SetBoolean(::prefs::kSearchSuggestEnabled, true);
  WaitFor(^{ return [pane.shownSettings.profileID isEqualToString:betaDir]; }, 10);
  Check([pane.selectedProfileID isEqualToString:betaDir] && pane.shownSettings && pane.archivePopup.enabled,
        [NSString stringWithFormat:@"profiles: Beta is selected with its settings (selected %@ want %@, shown %@, "
                                   @"archive enabled %d, loading %d, error '%@', currentPane %@ same %d)",
                                   pane.selectedProfileID, betaDir, pane.shownSettings.profileID,
                                   pane.archivePopup.enabled, pane.isLoadingSettings,
                                   pane.errorLabel.stringValue, wc.currentPane,
                                   wc.currentPane == pane]);

  // Helium's setup (chrome://setup) never shows, for the first profile or a
  // new one; Helium's settings are browser-wide (Settings > Privacy).
  {
    CheckNoOnboarding(@"profiles (Home + new Beta)");
    Check(xenon::helium_settings::AttachedProfileCountForTesting() >= 2,
          [NSString stringWithFormat:@"profiles: the Helium settings sync follows both profiles (%zu)",
                                     xenon::helium_settings::AttachedProfileCountForTesting()]);
    // Set in Xenon's Settings (Privacy pane): every profile follows.
    [wc selectSection:XNSettingsSectionPrivacy];
    XNPrivacyPane* privacy = (XNPrivacyPane*)wc.currentPane;
    NSSwitch* bangs = [privacy isKindOfClass:XNPrivacyPane.class]
                          ? [privacy switchForSetting:XNBrowserSettingBangs]
                          : nil;
    Check(bangs && bangs.state == NSControlStateValueOn && bangs.enabled &&
              ![privacy switchForSetting:@"helium.services.browser_updates"] &&
              privacy.crashReportingPopup.numberOfItems == 3,
          @"settings: Privacy pane shows Helium's settings (bangs on), no automatic update toggle");
    if (bangs) {
      bangs.state = NSControlStateValueOff;
      [bangs sendAction:bangs.action to:bangs.target];
    }
    Check(!homePrefs->GetBoolean(::prefs::kHeliumBangsEnabled) &&
              !beta->GetPrefs()->GetBoolean(::prefs::kHeliumBangsEnabled) &&
              [[home browserSettingValue:XNBrowserSettingBangs] isEqual:@NO],
          [NSString stringWithFormat:@"profiles: turning bangs off in Settings applies to every profile "
                                     @"(home %d beta %d)",
                                     homePrefs->GetBoolean(::prefs::kHeliumBangsEnabled),
                                     beta->GetPrefs()->GetBoolean(::prefs::kHeliumBangsEnabled)]);
    // Changed in one profile's own prefs (its chrome://settings): the other
    // follows, and the pane shows it.
    beta->GetPrefs()->SetBoolean(::prefs::kHeliumGlobalPrivacyControl, true);
    Spin(0.1);
    NSSwitch* gpc = [privacy switchForSetting:XNBrowserSettingGlobalPrivacyControl];
    Check(homePrefs->GetBoolean(::prefs::kHeliumGlobalPrivacyControl) &&
              [[home browserSettingValue:XNBrowserSettingGlobalPrivacyControl] isEqual:@YES] &&
              gpc.state == NSControlStateValueOn,
          [NSString stringWithFormat:@"profiles: GPC turned on in Beta's prefs reaches Home and the pane "
                                     @"(home %d, switch %ld)",
                                     homePrefs->GetBoolean(::prefs::kHeliumGlobalPrivacyControl),
                                     (long)gpc.state]);
    // Helium services off: its dependent switches grey out.
    [home setBrowserSetting:XNBrowserSettingHeliumServices value:@NO];
    Check(!homePrefs->GetBoolean(::prefs::kHeliumServicesEnabled) &&
              !beta->GetPrefs()->GetBoolean(::prefs::kHeliumServicesEnabled) &&
              ![privacy switchForSetting:XNBrowserSettingExtensionProxy].enabled,
          @"profiles: Helium services off applies to every profile; its options grey out");
    [home setBrowserSetting:XNBrowserSettingHeliumServices value:@YES];
    [home setBrowserSetting:XNBrowserSettingBangs value:@YES];
    [home setBrowserSetting:XNBrowserSettingGlobalPrivacyControl value:@NO];
    Check(homePrefs->GetBoolean(::prefs::kHeliumServicesEnabled) && beta->GetPrefs()->GetBoolean(::prefs::kHeliumBangsEnabled) &&
              !beta->GetPrefs()->GetBoolean(::prefs::kHeliumGlobalPrivacyControl),
          @"profiles: Helium settings restored in every profile");
    [wc selectSection:XNSettingsSectionProfiles];
  }

  // The Links pane's rule picker follows the profile list: add, rename, remove.
  XNPathfinderRule* betaRule = [XNPathfinderRule ruleWithPattern:@"beta-selftest.example" mode:XNPathfinderMatchModeText
                                                   targetProfile:betaDir
                                                          action:XNPathfinderActionAsk];
  betaRule.targetProfileName = @"Beta";
  [XNPathfinderStore.shared addRule:betaRule];
  XNPathfinderRuleRowView* (^betaRow)(void) = ^XNPathfinderRuleRowView* {
    [wc selectSection:XNSettingsSectionLinks];
    for (XNPathfinderRuleRowView* r in wc.pathfinderView.rowViews) {
      if (r.rule == betaRule) {
        return r;
      }
    }
    return nil;
  };
  BOOL (^pickerMatchesProfiles)(XNPathfinderRuleRowView*) = ^BOOL(XNPathfinderRuleRowView* row) {
    NSArray<XNProfileInfo*>* infos = home.profiles;
    BOOL ok = row && !row.missingProfile && row.targetPopup.numberOfItems == (NSInteger)infos.count + 1 && infos.count == 2;  // + Last active
    for (NSUInteger i = 0; ok && i < infos.count; ++i) {
      ok = [row.targetPopup.itemArray[i].title containsString:infos[i].name] &&
           [row.targetPopup.itemArray[i].representedObject isEqual:infos[i].identifier];
    }
    return ok && [row.targetPopup.titleOfSelectedItem containsString:@"Beta"];
  };
  {
    XNPathfinderRuleRowView* row = betaRow();
    Check(pickerMatchesProfiles(row) && [wc.window.title isEqualToString:@"Links"],
          @"links: the picker lists both profiles (Home, Beta) and selects Beta");
    [wc selectSection:XNSettingsSectionProfiles];
  }

  // Per-profile writes land in Beta's prefs, not Home's (Home is key).
  [pane.archivePopup selectItemAtIndex:3];  // 30 days.
  [pane.archivePopup sendAction:pane.archivePopup.action to:pane.archivePopup.target];
  Check(WaitFor(^{ return beta->GetPrefs()->GetInteger(xenon::xprefs::kArchiveAfterSeconds) == 30 * 86400; }, 5) &&
            homePrefs->GetInteger(xenon::xprefs::kArchiveAfterSeconds) == 12 * 3600 &&
            home.archiveInterval == 12 * 3600,
        @"profiles: Archive tabs after lands in Beta's prefs, Home keeps its own");
  NSString* folder = @"/tmp/xenon-selftest-profile-b-downloads";
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
  pane.chooseFolderHandler = ^NSString* { return folder; };
  [pane.downloadChooseButton performClick:nil];
  Check(WaitFor(^{ return DownloadPrefs::FromBrowserContext(beta)->DownloadPath().value() == folder.UTF8String; }, 5) &&
            DownloadPrefs::FromBrowserContext(homeProfile)->DownloadPath().value() == homeDownloads &&
            [pane.downloadPathLabel.stringValue isEqualToString:folder],
        @"profiles: Download location lands in Beta's download.default_directory only");
  pane.suggestSwitch.state = NSControlStateValueOff;
  [pane.suggestSwitch sendAction:pane.suggestSwitch.action to:pane.suggestSwitch.target];
  Check(!beta->GetPrefs()->GetBoolean(::prefs::kSearchSuggestEnabled) &&
            homePrefs->GetBoolean(::prefs::kSearchSuggestEnabled),
        [NSString stringWithFormat:@"profiles: suggestions switch writes Beta's search.suggest_enabled only "
                                   @"(beta %d home %d, action %@ target %@)",
                                   beta->GetPrefs()->GetBoolean(::prefs::kSearchSuggestEnabled),
                                   homePrefs->GetBoolean(::prefs::kSearchSuggestEnabled),
                                   NSStringFromSelector(pane.suggestSwitch.action), pane.suggestSwitch.target]);
  {
    TemplateURLService* betaTurls = ChromeAutocompleteProviderClient(beta).GetTemplateURLService();
    TemplateURLService* homeTurls = ChromeAutocompleteProviderClient(homeProfile).GetTemplateURLService();
    // Nobody chose an engine in this fresh profile: Helium's own default
    // (Xenon no longer forces Google; the welcome sets the pick).
    Check(WaitFor(^{
            return homeTurls && homeTurls->loaded() && homeTurls->GetDefaultSearchProvider();
          }, 5),
          [NSString stringWithFormat:@"profiles: a new profile has a default search engine (%@)",
                                     homeTurls && homeTurls->GetDefaultSearchProvider()
                                         ? base::SysUTF16ToNSString(homeTurls->GetDefaultSearchProvider()->short_name())
                                         : @"none"]);
    const TemplateURL* homeDsp = homeTurls ? homeTurls->GetDefaultSearchProvider() : nullptr;
    std::u16string homeKeyword = homeDsp ? homeDsp->keyword() : std::u16string();
    NSInteger other = -1;
    for (NSInteger i = 0; i < pane.searchEnginePopup.numberOfItems; ++i) {
      NSString* kw = [pane.searchEnginePopup itemAtIndex:i].representedObject;
      if (kw && ![kw isEqualToString:pane.shownSettings.defaultSearchEngineID]) {
        other = i;
        break;
      }
    }
    if (other < 0 || !betaTurls || pane.shownSettings.searchEngineManaged) {
      Note(@"profiles: one search engine only (or managed); engine switch skipped");
    } else {
      NSString* wanted = [pane.searchEnginePopup itemAtIndex:other].representedObject;
      [pane.searchEnginePopup selectItemAtIndex:other];
      [pane.searchEnginePopup sendAction:pane.searchEnginePopup.action to:pane.searchEnginePopup.target];
      const TemplateURL* dsp = betaTurls->GetDefaultSearchProvider();
      const TemplateURL* homeNow = homeTurls ? homeTurls->GetDefaultSearchProvider() : nullptr;
      Check(dsp && base::SysUTF16ToNSString(dsp->keyword()).length &&
                [base::SysUTF16ToNSString(dsp->keyword()) isEqualToString:wanted] &&
                (!homeNow || homeNow->keyword() == homeKeyword),
            @"profiles: the search engine popup sets Beta's default engine, Home keeps its own");
    }
  }
  // Selection switches the values shown.
  [pane selectProfileWithID:homeDir];
  WaitFor(^{ return [pane.shownSettings.profileID isEqualToString:homeDir]; }, 5);
  Check(pane.archivePopup.indexOfSelectedItem == 0 && pane.suggestSwitch.state == NSControlStateValueOn,
        [NSString stringWithFormat:@"profiles: selecting Home shows Home's values (archive %ld, suggest %ld, "
                                   @"shown %@)", (long)pane.archivePopup.indexOfSelectedItem,
                                   (long)pane.suggestSwitch.state, pane.shownSettings.profileID]);
  [pane selectProfileWithID:betaDir];
  WaitFor(^{ return [pane.shownSettings.profileID isEqualToString:betaDir]; }, 5);
  Check(pane.archivePopup.indexOfSelectedItem == 3 && pane.suggestSwitch.state == NSControlStateValueOff,
        @"profiles: selecting Beta shows Beta's values");

  // A data row opens Beta's page in Beta's Space and switches to it.
  [pane.dataRows[1] performClick:nil];  // Passwords.
  Check(WaitFor(^{ return group.shownSpaceID == betaSpace.identifier && !group.swapping; }, 20),
        @"profiles: Passwords switches the window to Beta's Space");
  XNChromiumBrowserModel* betaModel = [group modelForSpace:betaSpace.identifier];
  TabStripModel* betaStrip = betaModel.browser ? betaModel.browser->GetTabStripModel() : nullptr;
  __block std::string passwordsURL;
  auto allURLs = [&]() {
    std::string all;
    for (int i = 0; betaStrip && i < betaStrip->count(); ++i) {
      all += betaStrip->GetWebContentsAt(i)->GetVisibleURL().spec() + " ";
    }
    return all;
  };
  Check(betaStrip && WaitFor(^{
          for (int i = 0; i < betaStrip->count(); ++i) {
            const GURL& u = betaStrip->GetWebContentsAt(i)->GetVisibleURL();
            if (u.SchemeIs("chrome") && (u.spec().find("passwords") != std::string::npos ||
                                         u.host() == "password-manager")) {
              passwordsURL = u.spec();
              return true;
            }
          }
          return false;
        }, 10),
        [NSString stringWithFormat:@"profiles: chrome://settings/passwords opens in Beta's browser (%s; tabs: %s)",
                                   passwordsURL.c_str(), allURLs().c_str()]);
  bool homeHasIt = false;
  for (int i = 0; i < home.browser->GetTabStripModel()->count(); ++i) {
    homeHasIt |= home.browser->GetTabStripModel()->GetWebContentsAt(i)->GetVisibleURL().SchemeIs("chrome");
  }
  Check(!homeHasIt, @"profiles: nothing opened in Home's browser");
  [pane.dataRows[0] performClick:nil];  // Privacy and Security.
  Check(WaitFor(^{
          for (int i = 0; i < betaStrip->count(); ++i) {
            if (betaStrip->GetWebContentsAt(i)->GetVisibleURL().spec().find("chrome://settings/privacy") == 0) {
              return true;
            }
          }
          return false;
        }, 10),
        @"profiles: Privacy and Security opens chrome://settings/privacy in Beta's browser");
  // The data rows moved the window to Beta's Space: follow it, then go back.
  FollowGroup(e, group);
  Check(SwitchToSpace(e, @"Home") && e.model == home, @"profiles: back on Home");

  // Rename: the display name only.
  [pane selectProfileWithID:betaDir];
  [pane renameSelectedProfileTo:@"Beta Renamed"];
  ProfileAttributesEntry* entry = g_browser_process->profile_manager()
                                      ->GetProfileAttributesStorage()
                                      .GetProfileAttributesWithPath(betaPath);
  Check([[registry displayNameForProfileDir:betaDir] isEqualToString:@"Beta Renamed"] &&
            [[registry spaceForProfileDir:betaDir].name isEqualToString:@"Beta"] &&
            entry && entry->GetLocalProfileName() == u"Beta Renamed" &&
            [pane.shownProfiles[1].name isEqualToString:@"Beta Renamed"] && DirExists(betaPath),
        @"profiles: rename changes the profile list name only (Space name and directory kept)");
  {
    XNPathfinderRuleRowView* row = betaRow();
    Check(WaitFor(^{ return [betaRow().targetPopup.titleOfSelectedItem containsString:@"Beta Renamed"]; }, 5) &&
              pickerMatchesProfiles(betaRow()),
          @"links: renaming the profile updates the rule picker");
    (void)row;
    [wc selectSection:XNSettingsSectionProfiles];
  }

  // Remove: its Space goes and its directory is deleted; Home stays.
  [pane selectProfileWithID:betaDir];
  [pane removeSelectedProfile];
  Check(WaitFor(^{ return registry.spaces.count == 1 && group.memberWindows.count == 1; }, 15) &&
            ![registry spaceForProfileDir:betaDir] && home.profiles.count == 1,
        @"profiles: Remove drops the profile and its Space");
  Check(WaitFor(^{ return IsProfileDirectoryMarkedForDeletion(betaPath); }, 10),
        @"profiles: the removed profile's directory is scheduled for deletion");
  Check([pane.selectedProfileID isEqualToString:homeDir] && !pane.removeButton.enabled,
        @"profiles: Home is selected and cannot be removed");
  {
    // The rule keeps its (now missing) profile: the picker says so, nothing crashes.
    XNPathfinderRuleRowView* row = betaRow();
    Check(WaitFor(^{ return betaRow().missingProfile; }, 5) && row.targetPopup.numberOfItems == 3 &&
              [betaRow().targetPopup.titleOfSelectedItem hasPrefix:@"Missing profile"] &&
              !wc.pathfinderView.missingProfileBanner.hidden,
          @"links: a rule on the removed profile shows the missing-profile state");
    [XNPathfinderStore.shared removeRuleAtIndex:[XNPathfinderStore.shared.rules indexOfObjectIdenticalTo:betaRule]];
    [wc selectSection:XNSettingsSectionProfiles];
  }
  [wc.window orderOut:nil];
  ResetXenon(e);
}


// Settings > Shortcuts under Chromium: a rebinding reaches the main menu
// (Xenon's own item and a Chromium IDC item), runs from the window's key
// handling, is kept in local state, and the old keys stop working.
NSEvent* ShortcutKey(NSWindow* w, NSEventModifierFlags mods, NSString* chars, unsigned short code) {
  return [NSEvent keyEventWithType:NSEventTypeKeyDown
                          location:NSZeroPoint
                     modifierFlags:mods
                         timestamp:NSProcessInfo.processInfo.systemUptime
                      windowNumber:w.windowNumber
                           context:nil
                        characters:chars
       charactersIgnoringModifiers:chars
                         isARepeat:NO
                           keyCode:code];
}

NSMenuItem* MainMenuItem(NSMenu* menu, BOOL (^match)(NSMenuItem*)) {
  for (NSMenuItem* item in menu.itemArray) {
    if (match(item)) return item;
    if (item.submenu) {
      if (NSMenuItem* found = MainMenuItem(item.submenu, match)) return found;
    }
  }
  return nil;
}

void RunShortcuts() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: shortcuts (rebinding, main menu, key handling, local state)");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  xenon::EnsureShortcuts();
  XNShortcutStore* store = XNShortcutStore.shared;
  PrefService* local = g_browser_process->local_state();
  Check(local->FindPreference(xenon::xprefs::kShortcuts) && store.hostDispatchedCommandIDs.count > 0 &&
            xenon::ChromiumCommandForShortcut("tab.new") == IDC_NEW_TAB,
        @"shortcuts: local state pref registered, Chromium commands mapped");
  [store resetAll];
  NSMenuItem* toggle = MainMenuItem(NSApp.mainMenu, ^BOOL(NSMenuItem* i) { return i.action == @selector(toggleSidebar:); });
  NSMenuItem* newTab = MainMenuItem(NSApp.mainMenu, ^BOOL(NSMenuItem* i) {
    return i.tag == IDC_NEW_TAB && i.action == NSSelectorFromString(@"commandDispatch:");
  });
  NSMenuItem* settings = MainMenuItem(NSApp.mainMenu, ^BOOL(NSMenuItem* i) {
    return i.tag == IDC_OPTIONS && i.action == NSSelectorFromString(@"showPreferences:");
  });
  Check(toggle && newTab && settings && [toggle.keyEquivalent isEqualToString:@"s"] &&
            [newTab.keyEquivalent isEqualToString:@"t"] && [settings.keyEquivalent isEqualToString:@","],
        @"shortcuts: default key equivalents (⌃⌘S, ⌘T, ⌘,)");

  // Xenon's own command: Toggle Sidebar to ⌥⌘S.
  const NSEventModifierFlags optCmd = NSEventModifierFlagOption | NSEventModifierFlagCommand;
  Check([store setCombo:[XNKeyCombo comboFromString:@"⌥⌘S"] forCommand:@"sidebar.toggle"].ok &&
            toggle.keyEquivalentModifierMask == optCmd,
        @"shortcuts: rebinding Toggle Sidebar updates the View menu item (⌥⌘S)");
  BOOL before = c.sidebarVisible;
  Send(c, ShortcutKey(w, NSEventModifierFlagControl | NSEventModifierFlagCommand, @"s", 1));
  Spin(0.4);
  Check(c.sidebarVisible == before, @"shortcuts: the old ⌃⌘S no longer toggles the sidebar");
  {
    NSEvent* probe = ShortcutKey(w, optCmd, @"s", 1);
    XNShortcutCommand* hit = [store commandForKeyEvent:probe];
    Note([NSString stringWithFormat:@"shortcuts: ⌥⌘S event -> command %@ priority %ld customized %d host-dispatched %d "
                                    @"combo %@ interceptable %d",
                                    hit.identifier, (long)(hit ? [store priorityForCommand:hit.identifier] : -1),
                                    (int)(hit ? [store isCustomized:hit.identifier] : 0),
                                    (int)(hit ? [store.hostDispatchedCommandIDs containsObject:hit.identifier] : 0),
                                    hit ? [store comboForCommand:hit.identifier].canonicalString : @"-",
                                    (int)[c interceptEvent:probe]]);
    before = c.sidebarVisible;
  }
  Send(c, ShortcutKey(w, optCmd, @"s", 1));
  Check(WaitFor(^{ return c.sidebarVisible != before; }, 3), @"shortcuts: ⌥⌘S toggles the sidebar (window key handling)");
  Send(c, ShortcutKey(w, optCmd, @"s", 1));
  WaitFor(^{ return c.sidebarVisible == before; }, 3);

  // A Chromium accelerator Xenon owns: New Tab to ⌥⌘T (Chromium's menu item).
  Check([store setCombo:[XNKeyCombo comboFromString:@"⌥⌘T"] forCommand:@"tab.new"].ok &&
            [newTab.keyEquivalent isEqualToString:@"t"] && newTab.keyEquivalentModifierMask == optCmd,
        @"shortcuts: rebinding New Tab updates Chromium's File > New Tab item (⌥⌘T)");
  // Helium re-applies its accelerators on activation: the next key puts it back.
  newTab.keyEquivalentModifierMask = NSEventModifierFlagCommand;
  Send(c, ShortcutKey(w, optCmd, @"t", 17));
  Check(newTab.keyEquivalentModifierMask == optCmd, @"shortcuts: a rewritten Chromium item is restored before keys run");
  Check(WaitFor(^{ return c.commandBar != nil; }, 3) &&
            [XNShortcutLastPerformedCommandID() isEqualToString:@"tab.new"],
        @"shortcuts: ⌥⌘T opens the command bar (new tab)");
  [c dismissCommandBar];
  Spin(0.3);
  // Settings (AppController item) to ⌥⌘,.
  Check([store setCombo:[XNKeyCombo comboFromString:@"⌥⌘,"] forCommand:@"window.settings"].ok &&
            settings.keyEquivalentModifierMask == optCmd,
        @"shortcuts: Settings… follows the map (⌥⌘,)");

  // Persisted in local state.
  std::string json = local->GetString(xenon::xprefs::kShortcuts);
  Check(json.find("sidebar.toggle") != std::string::npos && json.find("tab.new") != std::string::npos &&
            json.find("\"version\":1") != std::string::npos,
        [NSString stringWithFormat:@"shortcuts: saved in local state xenon.shortcuts (%s)", json.c_str()]);
  XNShortcutStore* reread = [[XNShortcutStore alloc] initWithLoader:^NSDictionary* {
    NSData* d = [NSData dataWithBytes:json.data() length:json.size()];
    return [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
  } saver:nil];
  Check([[reread comboForCommand:@"tab.new"].canonicalString isEqualToString:@"⌥⌘T"],
        @"shortcuts: the saved map reads back");

  // The Shortcuts pane edits the same store.
  XNSettingsWindowController* wc = [XNSettingsWindowController sharedController];
  wc.animationsEnabled = NO;
  [wc showForModel:e.model section:XNSettingsSectionShortcuts relativeToWindow:w];
  XNShortcutsPane* pane = (XNShortcutsPane*)wc.currentPane;
  Check([pane isKindOfClass:XNShortcutsPane.class] && pane.shortcutStore == store &&
            [pane.shownSections.firstObject.title isEqualToString:kXNShortcutCustomizedSectionTitle],
        @"shortcuts: the Settings pane lists the customized shortcuts first");
  [wc.window orderOut:nil];

  // Reset: defaults back on the menu items.
  [store resetAll];
  Check(newTab.keyEquivalentModifierMask == NSEventModifierFlagCommand && [settings.keyEquivalent isEqualToString:@","] &&
            settings.keyEquivalentModifierMask == NSEventModifierFlagCommand &&
            toggle.keyEquivalentModifierMask == (NSEventModifierFlagControl | NSEventModifierFlagCommand) &&
            local->GetString(xenon::xprefs::kShortcuts).find("tab.new") == std::string::npos,
        @"shortcuts: Reset All restores the menu keys and clears local state");
  ResetXenon(e);
}

// I5: media controls on tab rows, against a real page playing a quiet tone
// (testdata/make_fixtures.sh: xn-audio.html + xn-tone.wav at -66 dBFS, just
// above Chromium's audible threshold). The tab is muted before it plays and
// unmuted only for a moment.
NSString* MediaSessionSummary(content::WebContents* contents) {
  content::MediaSession* session = content::MediaSession::GetIfExists(contents);
  if (!session) {
    return @"none";
  }
  media_session::mojom::MediaSessionInfoPtr info = session->GetMediaSessionInfoSync();
  return info ? [NSString stringWithFormat:@"state %d playback %d", (int)info->state, (int)info->playback_state]
              : @"no info";
}

void RunMedia() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: media controls (mute, pause / play)");
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  XNChromiumBrowserModel* model = e.model;
  TabStripModel* strip = e.strip;
  const std::string base = PageBase();
  Check(!base.empty(), @"media: page base given");
  if (base.empty()) {
    return;
  }
  NSString* audioURL = [base::SysUTF8ToNSString(base) stringByAppendingString:@"xn-audio.html"];
  XNTab* audioTab = [model addNewTabWithURL:audioURL];
  content::WebContents* audio = strip->GetActiveWebContents();
  WaitFor(^{ return ActiveTitle(strip) == "AudioReady" && ActiveDoneLoading(strip); }, 10);
  Check(audioTab && audio && ActiveTitle(strip) == "AudioReady", @"media: audio page loaded");
  if (!audioTab || !audio) {
    return;
  }
  // Muted before any sound.
  [model toggleMuteForTab:audioTab];
  Check(WaitFor(^{ return audio->IsAudioMuted() && audioTab.muted; }, 3),
        @"media: toggleMuteForTab mutes the WebContents (model follows)");
  Check(!audioTab.audible && audioTab.mediaPlaybackState == XNMediaPlaybackStateNone,
        @"media: nothing audible or playing before play()");
  RunJS(audio, @"document.getElementById('a').play()", true);
  // A muted tab is audible to Chromium (AUDIO_MUTING) but asks for no audio
  // focus, so it never joins the media session: mute button only, no pause.
  Check(WaitFor(^{
          return std::string(base::UTF16ToUTF8(audio->GetTitle())) == "playing" && audioTab.audible;
        }, 10),
        [NSString stringWithFormat:@"media: playing muted -> audible (AUDIO_MUTING) (audible %d, session %@)",
                                   audioTab.audible, MediaSessionSummary(audio)]);
  Check(audioTab.mediaPlaybackState == XNMediaPlaybackStateNone,
        @"media: a muted tab has no media session to pause (no playback state)");

  // Another tab in front: the audio tab's buttons must not select it.
  NSString* other = [base::SysUTF8ToNSString(base) stringByAppendingString:@"xn-red.html"];
  XNTab* front = [model addNewTabWithURL:other];
  WaitFor(^{ return ActiveTitle(strip) == "xn-red.html"; }, 10);
  [XNBrowserWindowController flushAllPendingReloads];
  XNSidebarTabRow* row = [c.sidebar visibleRowForTab:audioTab];
  XNTabMediaControlsView* m = row.mediaControls;
  Check(row && m.muteShown && !m.playPauseShown && !m.muteButton.hidden &&
            [m.muteButton.accessibilityLabel isEqualToString:@"Unmute Tab"],
        @"media: the muted row shows the mute button (\"Unmute Tab\") and no pause button");
  const int frontIndex = strip->active_index();
  // Unmuting (the tone is about -66 dBFS, barely audible) lets the tab join
  // the media session: from here on the pause / play controls work.
  [m.muteButton performClick:nil];
  Check(WaitFor(^{ return !audio->IsAudioMuted(); }, 3) && strip->active_index() == frontIndex &&
            model.store.activeTab == front,
        @"media: the mute button unmutes the WebContents, the row is not selected");
  Check(WaitFor(^{
          [XNBrowserWindowController flushAllPendingReloads];
          return audioTab.mediaPlaybackState == XNMediaPlaybackStatePlaying && m.playPauseShown &&
                 [m.playPauseButton.accessibilityLabel isEqualToString:@"Pause Media"] &&
                 [m.muteButton.accessibilityLabel isEqualToString:@"Mute Tab"];
        }, 10),
        [NSString stringWithFormat:@"media: unmuted -> the media session plays, the row shows pause and "
                                   @"\"Mute Tab\" (state %ld, session %@)",
                                   (long)audioTab.mediaPlaybackState, MediaSessionSummary(audio)]);

  // Pause through the media session.
  [m.playPauseButton performClick:nil];
  Check(WaitFor(^{
          [XNBrowserWindowController flushAllPendingReloads];
          return std::string(base::UTF16ToUTF8(audio->GetTitle())) == "paused" &&
                 audioTab.mediaPlaybackState == XNMediaPlaybackStatePausedByUser &&
                 [m.playPauseButton.accessibilityLabel isEqualToString:@"Play Media"];
        }, 5),
        [NSString stringWithFormat:@"media: pause suspends the media session (page paused), the button shows "
                                   @"play (title %s, state %ld, session %@)",
                                   base::UTF16ToUTF8(audio->GetTitle()).c_str(),
                                   (long)audioTab.mediaPlaybackState, MediaSessionSummary(audio)]);
  Check(strip->active_index() == frontIndex, @"media: pausing did not select the row");
  Spin(3);  // Longer than RecentlyAudibleHelper's 2 s.
  [XNBrowserWindowController flushAllPendingReloads];
  Check(audioTab.mediaPlaybackState == XNMediaPlaybackStatePausedByUser && m.playPauseShown &&
            !audioTab.audible && !m.muteShown,
        @"media: still \"play\" after the sound stopped; the mute button went with the sound");
  [m.playPauseButton performClick:nil];
  Check(WaitFor(^{
          [XNBrowserWindowController flushAllPendingReloads];
          return std::string(base::UTF16ToUTF8(audio->GetTitle())) == "playing" &&
                 audioTab.mediaPlaybackState == XNMediaPlaybackStatePlaying &&
                 [m.playPauseButton.accessibilityLabel isEqualToString:@"Pause Media"];
        }, 5),
        @"media: play resumes the media session");

  // Paused, then the page navigates: the "play" state ends.
  [m.playPauseButton performClick:nil];
  WaitFor(^{ return audioTab.mediaPlaybackState == XNMediaPlaybackStatePausedByUser; }, 5);
  RunJS(audio, @"location.href = 'xn-blue.html'", false);
  Check(WaitFor(^{
          [XNBrowserWindowController flushAllPendingReloads];
          return std::string(base::UTF16ToUTF8(audio->GetTitle())) == "xn-blue.html" &&
                 audioTab.mediaPlaybackState == XNMediaPlaybackStateNone && !audioTab.audible;
        }, 10),
        @"media: navigating ends paused-by-user (no media left)");
  XNSidebarTabRow* after = [c.sidebar visibleRowForTab:audioTab];
  Check(after && !after.mediaControls.muteShown && !after.mediaControls.playPauseShown,
        @"media: no media buttons on the navigated tab");
  // Chromium's per-tab mute survives navigation.
  [model toggleMuteForTab:audioTab];
  Check(WaitFor(^{ return audio->IsAudioMuted() && audioTab.muted; }, 3), @"media: the tab is muted again");
  RunJS(audio, @"location.href = 'xn-red.html'", false);
  WaitFor(^{ return std::string(base::UTF16ToUTF8(audio->GetTitle())) == "xn-red.html"; }, 10);
  Check(audio->IsAudioMuted() && audioTab.muted, @"media: the tab stays muted across navigation");
  ResetXenon(e);
}

void RunPathfinder();
void RunText();

#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_day.inc"  // Xenon phase T
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_gaps.inc"  // Xenon phase G
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_compat.inc"  // Helium compat
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_switcher.inc"  // Recent-tab switcher
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_peek.inc"  // Peek
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_extensions.inc"  // Extension install
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_selftest_welcome.inc"  // First-launch welcome

// popover-click: a press inside a toolbar popover (puzzle, downloads) stays
// in the popover; the page under it never gets it.
void ProbePopoverClicks(Env& e, NSString* kind) {
  XNBrowserWindowController* c = e.c;
  content::WebContents* page = e.strip->GetActiveWebContents();
  NSView* root = PopoverView(c);
  NSWindow* pw = root.window;
  Check(pw != nil && pw.parentWindow == c.window,
        [NSString stringWithFormat:@"popover-click: %@ popover is shown, a child of the browser window", kind]);
  if (!pw) {
    return;
  }
  // The window server's hit test (alpha-aware: it skips alpha-0 pixels of a
  // non-opaque window) finds the popover at every point of its content.
  const NSRect bubble = [pw convertRectToScreen:[root convertRect:root.bounds toView:nil]];
  int miss = 0;
  for (int y = 0; y < 6; ++y) {
    for (int x = 0; x < 6; ++x) {
      NSPoint p = NSMakePoint(NSMinX(bubble) + (x + 0.5) * NSWidth(bubble) / 6,
                              NSMinY(bubble) + (y + 0.5) * NSHeight(bubble) / 6);
      miss += [NSWindow windowNumberAtPoint:p belowWindowWithWindowNumber:0] != pw.windowNumber;
    }
  }
  Check(miss == 0, [NSString stringWithFormat:@"popover-click: the window server finds the %@ popover "
                                              @"over all of it (%d of 36 points elsewhere)",
                                              kind, miss]);
  // A page listener counting presses; a press on the page itself is seen.
  RunJS(page,
        @"window.__xnDowns=0;document.title='d0';if(!window.__xnListening){window.__xnListening=1;"
        @"addEventListener('mousedown',e=>{document.title='d'+(++window.__xnDowns)},true);"
        @"addEventListener('click',e=>e.stopPropagation(),true)}",
        false);
  WaitFor(^{ return ActiveTitle(e.strip) == "d0"; }, 3);
  {
    NSRect hole = RectInWindow(c.webContentsContainer);
    NSPoint inPage = NSMakePoint(NSMinX(hole) + 40, NSMinY(hole) + 40);
    NSView* target = [FrameView(c.window) hitTest:inPage];
    [target mouseDown:MouseEvent(c.window, NSEventTypeLeftMouseDown, inPage)];
    [target mouseUp:MouseEvent(c.window, NSEventTypeLeftMouseUp, inPage)];
    Check(WaitFor(^{ return ActiveTitle(e.strip) == "d1"; }, 2),
          [NSString stringWithFormat:@"popover-click: control: a press on the page reaches it (%s)",
                                     ActiveTitle(e.strip).c_str()]);
    RunJS(page, @"window.__xnDowns=0;document.title='d0'", false);
    WaitFor(^{ return ActiveTitle(e.strip) == "d0"; }, 3);
  }
  // Presses in the popover, as AppKit dispatches them in an active app: the
  // view the popover window hit-tests (unhandled ones walk its responder
  // chain: popover, its window, the browser window).
  NSPoint points[] = {[root convertPoint:NSMakePoint(6, 6) toView:nil],
                      [root convertPoint:NSMakePoint(NSMidX(root.bounds), NSMaxY(root.bounds) - 6)
                                  toView:nil],
                      [root.subviews.firstObject convertPoint:NSMakePoint(4, 4) toView:nil]};
  for (NSPoint p : points) {
    NSView* hit = [pw.contentView.superview hitTest:p];
    [hit mouseDown:MouseEvent(pw, NSEventTypeLeftMouseDown, p)];
    [hit mouseUp:MouseEvent(pw, NSEventTypeLeftMouseUp, p)];
    Spin(0.3);
  }
  Check(ActiveTitle(e.strip) == "d0",
        [NSString stringWithFormat:@"popover-click: presses inside the %@ popover never reach the page (%s)",
                                   kind, ActiveTitle(e.strip).c_str()]);
  // A press (or move) that still lands in the browser window under the
  // popover stops at the pointer shield: Chromium's own hit test does not
  // find the page there either.
  {
    NSPoint q = [c.window convertPointFromScreen:NSMakePoint(NSMidX(bubble), NSMidY(bubble))];
    NSView* hit = [FrameView(c.window) hitTest:q];
    NSView* chromiumHit = [c.window.contentView hitTest:[c.window.contentView.superview convertPoint:q
                                                                                           fromView:nil]];
    Check(hit == c.pointerShield && chromiumHit == c.pointerShield,
          [NSString stringWithFormat:@"popover-click: under the %@ popover the browser window hits the "
                                     @"pointer shield, not the page (%@ / %@)",
                                     kind, hit.className, chromiumHit.className]);
    [hit mouseDown:MouseEvent(c.window, NSEventTypeLeftMouseDown, q)];
    [hit mouseUp:MouseEvent(c.window, NSEventTypeLeftMouseUp, q)];
    Spin(0.3);
    Check(ActiveTitle(e.strip) == "d0",
          [NSString stringWithFormat:@"popover-click: a press in the browser window under the %@ "
                                     @"popover never reaches the page (%s)",
                                     kind, ActiveTitle(e.strip).c_str()]);
    NSPoint beside = [c.window convertPointFromScreen:NSMakePoint(NSMinX(bubble) - 40, NSMidY(bubble))];
    NSView* pageHit = [FrameView(c.window) hitTest:beside];
    Check([pageHit.className containsString:@"RenderWidgetHostView"],
          [NSString stringWithFormat:@"popover-click: beside the %@ popover the page is hit (%@)", kind,
                                     pageHit.className]);
  }
}

// The downloads popover keeps its height while a row is pressed, when the
// list is rebuilt with the same rows, and a click on a finished row opens it
// and closes the popover in one step.
void ProbeDownloadsPopoverHeight(Env& e) {
  XNBrowserWindowController* c = e.c;
  id<XNBrowserModelProtocol> model = e.model;
  Profile* profile = e.b->GetProfile();
  base::FilePath dir("/tmp/xenon-selftest-downloads-popover");
  {
    base::ScopedAllowBlockingForTesting allow;
    base::DeletePathRecursively(dir);
    base::CreateDirectory(dir);
  }
  DownloadPrefs::FromBrowserContext(profile)->SetDownloadPath(dir);
  profile->GetPrefs()->SetBoolean(prefs::kPromptForDownload, false);
  NSString* base = base::SysUTF8ToNSString(PageBase());
  for (int i = 0; i < 2; ++i) {
    NSUInteger before = model.store.downloads.count;
    [model navigateActiveTabTo:[base stringByAppendingString:@"xenon-test.bin"]];
    WaitFor(^{ return model.store.downloads.count > before; }, 10);
  }
  WaitFor(^{
    NSUInteger done = 0;
    for (XNDownloadItem* d in model.store.downloads) {
      done += d.state == XNDownloadStateComplete;
    }
    return done >= 2;
  }, 15);
  Check(model.store.downloads.count >= 2,
        [NSString stringWithFormat:@"popover-click: two finished downloads (%lu)",
                                   (unsigned long)model.store.downloads.count]);
  [c.toolbar showDownloads:nil];
  Spin(0.8);
  NSView* root = PopoverView(c);
  NSWindow* pw = root.window;
  const CGFloat h0 = NSHeight(pw.frame);
  XNSelectableBoxView* (^finishedRow)(void) = ^XNSelectableBoxView*(void) {
    for (XNSelectableBoxView* r in ViewsOfClass(PopoverView(c), XNSelectableBoxView.class)) {
      if ([r.toolTip isEqualToString:@"Open"]) {
        return r;
      }
    }
    return nil;
  };
  XNSelectableBoxView* row = finishedRow();
  Check(row != nil, @"popover-click: the downloads popover lists a finished row");
  if (row) {
    // Press (the row's shrink and glass), release outside (nothing opens).
    NSPoint p = [row convertPoint:NSMakePoint(NSMidX(row.bounds), NSMidY(row.bounds)) toView:nil];
    [row mouseDown:MouseEvent(pw, NSEventTypeLeftMouseDown, p)];
    Spin(0.4);
    const CGFloat pressed = NSHeight(pw.frame);
    [row mouseUp:MouseEvent(pw, NSEventTypeLeftMouseUp, NSMakePoint(-50, -50))];
    Spin(0.4);
    Check(pressed == h0 && NSHeight(pw.frame) == h0 && c.toolbar.popover.shown,
          [NSString stringWithFormat:@"popover-click: pressing a download row keeps the popover and its "
                                     @"height (%.0f, %.0f, %.0f)",
                                     h0, pressed, NSHeight(pw.frame)]);
  }
  // The rebuild an item update causes, same rows.
  for (int i = 0; i < 3; ++i) {
    [NSNotificationCenter.defaultCenter postNotificationName:XNSpaceStoreDownloadsDidChangeNotification
                                                      object:model];
    Spin(0.4);
  }
  Check(NSHeight(PopoverView(c).window.frame) == h0,
        [NSString stringWithFormat:@"popover-click: rebuilding the downloads list with the same rows "
                                   @"keeps the popover height (%.0f -> %.0f)",
                                   h0, NSHeight(PopoverView(c).window.frame)]);
  // A full click on a finished row (opening stubbed: never launch an app).
  row = finishedRow();
  if (row) {
    Method m = class_getInstanceMethod(object_getClass(model), @selector(openDownload:));
    __block int opened = 0;
    IMP original = method_setImplementation(
        m, imp_implementationWithBlock(^(id self_, XNDownloadItem* item) {
          ++opened;
        }));
    pw = row.window;
    NSPoint p = [row convertPoint:NSMakePoint(NSMidX(row.bounds), NSMidY(row.bounds)) toView:nil];
    [row mouseDown:MouseEvent(pw, NSEventTypeLeftMouseDown, p)];
    [row mouseUp:MouseEvent(pw, NSEventTypeLeftMouseUp, p)];
    Spin(0.4);
    method_setImplementation(m, original);
    Check(opened == 1 && !c.toolbar.popover && !pw.visible,
          [NSString stringWithFormat:@"popover-click: clicking a finished row opens it once and closes "
                                     @"the popover (opened %d)",
                                     opened]);
  }
  [c.toolbar closePopover];
  Spin(0.3);
}

void RunPopoverClick() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: popover-click");
  ResetXenon(e);
  OpenPage(e, @"PopoverPage", @"white");
  Spin(0.8);
  [e.c.toolbar showExtensionsMenu:nil];
  Spin(0.8);
  ProbePopoverClicks(e, @"extensions");
  [e.c.toolbar closePopover];
  Spin(0.3);
  [e.c.toolbar showDownloads:nil];
  Spin(0.8);
  ProbePopoverClicks(e, @"downloads");
  [e.c.toolbar closePopover];
  Spin(0.3);
  ProbeDownloadsPopoverHeight(e);
  ResetXenon(e);
}

// ---------------------------------------------------------------------------
// `--xenon-selftest=tour`: every button of the walkthrough takes a real click
// (hit-tested from the window's frame view, as AppKit routes it), sits in line
// inside the bubble, and an installed extension opens no dialog.

void CheckTourButtons(const Env& e, XNTourController* tour, NSString* step) {
  XNTourCalloutView* callout = tour.callout;
  [e.c.window.contentView layoutSubtreeIfNeeded];
  NSMutableArray<NSButton*>* buttons = [NSMutableArray array];
  for (NSButton* b in ViewsOfClass(callout, NSButton.class)) {
    if (!b.hiddenOrHasHiddenAncestor) [buttons addObject:b];
  }
  Check([buttons containsObject:callout.nextButton],
        [NSString stringWithFormat:@"tour %@: the Next button shows", step]);
  for (NSButton* b in buttons) {
    const NSPoint p = CenterInWindow(b);
    NSView* hit = [FrameView(e.c.window) hitTest:p];
    Check(hit && [hit isDescendantOf:b],
          [NSString stringWithFormat:@"tour %@: a click on \"%@\" reaches it (%@)", step, b.title, hit.className]);
    Check([e.c sidebarOwnsPointerAtWindowPoint:p],
          [NSString stringWithFormat:@"tour %@: the page does not own the pointer over \"%@\"", step, b.title]);
    Check(NSContainsRect(callout.bounds, b.frame),
          [NSString stringWithFormat:@"tour %@: \"%@\" is inside the bubble (%@)", step, b.title,
                                     NSStringFromRect(b.frame)]);
    for (NSView* other in callout.subviews) {
      const bool content = [other isKindOfClass:NSButton.class] || [other isKindOfClass:NSTextField.class];
      if (other == b || other.hidden || !content) continue;
      Check(!NSIntersectsRect(b.frame, other.frame),
            [NSString stringWithFormat:@"tour %@: \"%@\" overlaps nothing", step, b.title]);
    }
  }
  if (NSButton* skip = callout.skipButton; !skip.hidden) {
    Check(fabs(NSMidY(skip.frame) - NSMidY(callout.nextButton.frame)) <= 0.5 &&
              NSMaxX(skip.frame) <= NSMinX(callout.nextButton.frame),
          [NSString stringWithFormat:@"tour %@: Skip tour is in line, left of Next", step]);
  }
}

void RunTour() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: tour");
  ResetXenon(e);
  OpenPage(e, @"TourPage", @"white");
  Spin(0.8);
  __block NSDictionary* state = @{};
  [XNTourStore setLoader:^NSDictionary* { return state; }
                   saver:^(NSDictionary* s) { state = [s copy]; }];
  id<XNTourHost> host = (id<XNTourHost>)e.c;
  for (XNTourTrack track : {XNTourTrackFull, XNTourTrackArc}) {
    XNTourController* tour = [XNTourController startTrack:track forHost:host];
    Spin(0.4);
    Check(tour.active && tour.callout.window == e.c.window, @"tour: starts in the window");
    while (tour.active) {
      const NSInteger i = tour.stepIndex;
      NSString* step = tour.currentStep.identifier;
      Spin(0.3);
      CheckTourButtons(e, tour, step);
      if ([step isEqualToString:@"switcher"]) {
        NSView* page = e.c.webContentsContainer;
        Check(NSContainsRect([page convertRect:page.bounds toView:nil],
                             [tour.callout convertRect:tour.callout.bounds toView:nil]),
              @"tour switcher: the bubble stays inside the page, off the toolbar");
      }
      Snapshot(e.c.window, [NSString stringWithFormat:@"tour-%ld-%02ld-%@", (long)track, (long)i, step]);
      ClickAt(e.c, CenterInWindow(tour.callout.nextButton));
      Spin(0.1);
      // (A step that cannot work now, such as Pathfinder with one Space, is skipped.)
      const bool moved = tour.finished || tour.stepIndex > i;
      Check(moved, [NSString stringWithFormat:@"tour %@: a click on its Next button moves on", step]);
      if (!moved) break;
    }
  }
  XNTourController* skipped = [XNTourController startTrack:XNTourTrackFull forHost:host];
  Spin(0.4);
  ClickAt(e.c, CenterInWindow(skipped.callout.skipButton));
  Spin(0.1);
  Check(skipped.finished && !skipped.active, @"tour: a click on Skip tour ends it");

  // Installing an extension: no dialog, whose sheet would block the window.
  Profile* profile = e.b->GetProfile();
  scoped_refptr<const extensions::Extension> extension;
  for (const auto& it : extensions::ExtensionRegistry::Get(profile)->enabled_extensions()) {
    if (it->is_extension()) extension = it;
  }
  Check(extension != nullptr, @"tour: a test extension is loaded");
  if (extension) {
    const NSUInteger children = e.c.window.childWindows.count;
    std::unique_ptr<ExtensionInstallUI> ui = ExtensionInstallUI::Create(profile);
    SkBitmap icon;
    ui->OnInstallSuccess(extension, &icon);
    Spin(1.5);
    Check(!e.c.window.attachedSheet && e.c.window.childWindows.count == children,
          @"tour: an installed extension opens no dialog over the window");

    // The permission question before an install: a sheet whose buttons work.
    __block bool answered = false;
    ExtensionInstallPrompt prompt(
        profile, gfx::NativeWindow(OwnNSWindow(e.b)),
        std::make_unique<extensions::InstallPromptData>(extensions::InstallPromptData::INSTALL_PROMPT));
    prompt.ShowDialog(base::BindOnce(^(ExtensionInstallPrompt::DoneCallbackPayload payload) {
                        answered = payload.result == ExtensionInstallPrompt::Result::USER_CANCELED;
                      }),
                      extension.get(), &icon, ExtensionInstallPrompt::GetDefaultShowDialogCallback());
    Check(WaitFor(^{ return e.c.window.attachedSheet != nil; }, 5), @"install prompt: a sheet of the window");
    NSWindow* sheet = e.c.window.attachedSheet;
    views::Widget* widget = sheet ? views::Widget::GetWidgetForNativeWindow(gfx::NativeWindow(sheet)) : nullptr;
    views::DialogDelegate* dialog = widget ? widget->widget_delegate()->AsDialogDelegate() : nullptr;
    Check(dialog && dialog->GetCancelButton(), @"install prompt: has a Cancel button");
    if (dialog && dialog->GetCancelButton()) {
      Spin(1);
      views::View* cancel = dialog->GetCancelButton();
      const NSRect r = ScreenNSRect(cancel->GetBoundsInScreen());
      const NSPoint p = [sheet convertPointFromScreen:NSMakePoint(NSMidX(r), NSMidY(r))];
      [sheet sendEvent:MouseEvent(sheet, NSEventTypeLeftMouseDown, p)];
      [sheet sendEvent:MouseEvent(sheet, NSEventTypeLeftMouseUp, p)];
      Check(WaitFor(^{ return answered && e.c.window.attachedSheet == nil; }, 5),
            @"install prompt: a click on Cancel answers and closes it");
    }
  }
  ResetXenon(e);
}

// ---------------------------------------------------------------------------
// `--xenon-selftest=pepc`: the page embedded permission element
// (<usermedia type=camera>, as Meet's "Use camera") gets Xenon's
// element-anchored prompt, not Chromium's Views bubble, for every screen of
// Chromium's flow. The macOS side is a fake PlatformHandle: no real camera,
// no TCC prompt, no System Settings.

class FakeSystemPermissions : public system_permission_settings::PlatformHandle {
 public:
  bool can_prompt = false;
  bool denied = false;
  int opened_settings = 0;
  int requests = 0;
  std::vector<system_permission_settings::SystemPermissionResponseCallback> pending;

  bool CanPrompt(ContentSettingsType) override { return can_prompt; }
  bool IsDenied(ContentSettingsType) override { return denied; }
  bool IsAllowed(ContentSettingsType) override { return !denied && !can_prompt; }
  bool HasInitializedPermissionState(ContentSettingsType) const override {
    return true;
  }
  void IsDeniedFresh(
      ContentSettingsType,
      system_permission_settings::SystemPermissionDeniedCallback callback) override {
    std::move(callback).Run(denied);
  }
  void OpenSystemSettings(content::WebContents*, ContentSettingsType) override {
    ++opened_settings;
  }
  void Request(
      ContentSettingsType,
      system_permission_settings::SystemPermissionResponseCallback callback) override {
    ++requests;
    pending.push_back(std::move(callback));
  }
  std::unique_ptr<system_permission_settings::ScopedObservation> Observe(
      system_permission_settings::SystemPermissionChangedCallback) override {
    return nullptr;
  }
};

void RunPepcScenarios() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: page embedded permission element prompt");
  if (PageBase().empty()) {
    Check(false, @"pepc: needs --xenon-selftest-page-base (fixture server)");
    return;
  }
  ResetXenon(e);
  XNBrowserWindowController* c = e.c;
  NSWindow* w = c.window;
  TabStripModel* strip = e.strip;
  Profile* profile = e.b->GetProfile();
  HostContentSettingsMap* map = HostContentSettingsMapFactory::GetForProfile(profile);
  map->ClearSettingsForOneType(ContentSettingsType::MEDIASTREAM_CAMERA);
  static FakeSystemPermissions fake;
  system_permission_settings::SetInstanceForTesting(&fake);

  const std::string url = PageBase() + "xn-pepc.html";
  const GURL origin(url);
  [e.model addNewTabWithURL:base::SysUTF8ToNSString(url)];
  WaitFor(^{ return ActiveTitle(strip) == "pepc" && ActiveDoneLoading(strip); }, 10);
  Check(ActiveTitle(strip) == "pepc", @"pepc: fixture page loaded");
  content::WebContents* page = strip->GetActiveWebContents();
  auto title = ^{ return base::SysUTF8ToNSString(ActiveTitle(strip)); };
  // The element's centre in window coordinates (its rect from the page).
  RunJS(page, @"rect()", false);
  WaitFor(^{ return [title() hasPrefix:@"rect:"]; }, 5);
  NSArray<NSString*>* parts =
      [[title() substringFromIndex:MIN((NSUInteger)5, title().length)]
          componentsSeparatedByString:@","];
  NSRect css = parts.count == 4 ? NSMakeRect(parts[0].doubleValue, parts[1].doubleValue,
                                             parts[2].doubleValue, parts[3].doubleValue)
                                : NSZeroRect;
  Check(NSWidth(css) > 10 && NSHeight(css) > 10,
        [NSString stringWithFormat:@"pepc: <usermedia> laid out (%@)", title()]);
  NSView* pageView = page->GetNativeView().GetNativeNSView();
  auto toWindow = ^NSRect(NSRect r) {
    NSRect v = NSMakeRect(NSMinX(r), pageView.isFlipped ? NSMinY(r)
                                                        : NSHeight(pageView.bounds) - NSMaxY(r),
                          NSWidth(r), NSHeight(r));
    return [pageView convertRect:v toView:nil];
  };
  const NSRect element = toWindow(css);
  const NSPoint elementCenter = NSMakePoint(NSMidX(element), NSMidY(element));

  auto waitPrompt = ^(bool shown) {
    return WaitFor(^{ return (c.permissionPromptView != nil) == shown; }, 6);
  };
  auto setting = ^ContentSetting(bool* one_time) {
    content_settings::SettingInfo info;
    ContentSetting cs = map->GetContentSetting(
        origin, origin, ContentSettingsType::MEDIASTREAM_CAMERA, &info);
    if (one_time) {
      *one_time = info.metadata.session_model() ==
                  content_settings::mojom::SessionModel::ONE_TIME;
    }
    return cs;
  };
  auto persisted = ^bool {
    const base::DictValue& exceptions = profile->GetPrefs()->GetDict(
        "profile.content_settings.exceptions.media_stream_camera");
    for (const auto [key, value] : exceptions) {
      if (key.find("127.0.0.1") != std::string::npos) {
        return true;
      }
    }
    return false;
  };
  __block NSSet<NSWindow*>* before = nil;
  // Clicks the element (a trusted in-process mouse click, the window is never
  // activated) and waits for Xenon's prompt; no Views widget may appear.
  auto clickElement = ^bool(NSString* label) {
    Spin(0.7);  // The element refuses a second request within 500ms.
    before = [NSSet setWithArray:NSApp.windows];
    DirectClick(c, elementCenter);
    const bool shown = waitPrompt(true);
    Spin(0.3);
    bool views_widget = false;
    for (NSWindow* win in NewWindows(before)) {
      if ([win.className containsString:@"NativeWidget"]) {
        views_widget = true;
      }
    }
    Check(shown && !views_widget && c.permissionPromptView.prompt.elementAnchored,
          [NSString stringWithFormat:@"pepc: %@: clicking the element shows Xenon's "
                                     @"element-anchored prompt, no Views bubble",
                                     label]);
    return shown;
  };
  auto choiceTitles = ^NSString* {
    NSMutableArray* out = [NSMutableArray array];
    for (NSButton* b in c.permissionPromptView.choiceButtons) {
      [out addObject:b.title];
    }
    return [out componentsJoinedByString:@" | "];
  };
  auto pressChoice = ^(NSUInteger i) {
    NSArray<NSButton*>* buttons = c.permissionPromptView.choiceButtons;
    if (i < buttons.count) {
      [buttons[i] performClick:nil];
    }
  };
  auto camState = ^NSString* {
    RunJS(page, @"cam()", false);
    WaitFor(^{ return [title() hasPrefix:@"cam:"]; }, 5);
    NSString* t = title();
    RunJS(page, @"document.title='pepc'", false);
    WaitFor(^{ return ActiveTitle(strip) == "pepc"; }, 3);
    return t;
  };

  // 1. Ask: "Allow while visiting the site" (Return default) / "Allow this
  // time", the X. Anchored under the element, the page dimmed behind.
  if (clickElement(@"ask")) {
    XNPermissionPromptView* view = c.permissionPromptView;
    Check(view.choiceButtons.count == 2 &&
              [view.choiceButtons[0].title isEqualToString:@"Allow while visiting the site"] &&
              [view.choiceButtons[1].title isEqualToString:@"Allow this time"] &&
              [view.allowButton.keyEquivalent isEqualToString:@"\r"] &&
              view.allowButton == view.choiceButtons[0],
          [NSString stringWithFormat:@"pepc: ask offers %@ (Allow is the Return default)",
                                     choiceTitles()]);
    Check([view.titleLabel.stringValue containsString:@"127.0.0.1"] &&
              view.lineLabels.count == 1 &&
              [view.lineLabels[0].stringValue.lowercaseString containsString:@"camera"],
          [NSString stringWithFormat:@"pepc: ask title '%@' line '%@'",
                                     view.titleLabel.stringValue,
                                     view.lineLabels.firstObject.stringValue]);
    const NSRect r = RectInWindow(view);
    Check((NSMaxY(r) <= NSMinY(element) + 0.5 || NSMinY(r) >= NSMaxY(element) - 0.5) &&
              NSMinX(r) < NSMaxX(element) && NSMaxX(r) > NSMinX(element) &&
              fabs(NSMaxY(r) - NSMinY(element)) < 40,
          [NSString stringWithFormat:@"pepc: prompt %@ anchored under the element %@",
                                     NSStringFromRect(r), NSStringFromRect(element)]);
    NSView* hit = [FrameView(w) hitTest:elementCenter];
    Check([hit isKindOfClass:XNPermissionScrimView.class],
          [NSString stringWithFormat:@"pepc: a scrim covers the page (hit %@)", hit.className]);
    Snapshot(w, @"pepc-ask");
    pressChoice(1);  // Allow this time.
    bool one_time = false;
    Check(waitPrompt(false) && setting(&one_time) == CONTENT_SETTING_ALLOW && one_time,
          [NSString stringWithFormat:@"pepc: 'Allow this time' grants once (one-time %d)",
                                     one_time]);
    Check(!persisted(), @"pepc: the one-time grant is not persisted in prefs");
    Check([camState() isEqualToString:@"cam:granted"], @"pepc: the page sees camera granted");
    Check(fake.requests == 0 && fake.opened_settings == 0,
          @"pepc: no macOS prompt / System Settings while macOS allows the camera");
  }

  // 2. Previously granted: Continue allowing / Stop allowing (= Deny).
  if (clickElement(@"previously granted")) {
    XNPermissionPromptView* view = c.permissionPromptView;
    Check(view.choiceButtons.count == 2 &&
              [view.choiceButtons[0].title isEqualToString:@"Continue allowing"] &&
              [view.choiceButtons[1].title isEqualToString:@"Stop allowing"] &&
              [view.titleLabel.stringValue containsString:@"allowed"],
          [NSString stringWithFormat:@"pepc: previously granted '%@': %@",
                                     view.titleLabel.stringValue, choiceTitles()]);
    pressChoice(0);  // Continue allowing: acknowledge, nothing changes.
    bool one_time = false;
    Check(waitPrompt(false) && setting(&one_time) == CONTENT_SETTING_ALLOW && one_time,
          @"pepc: 'Continue allowing' keeps the grant");
  }
  if (clickElement(@"stop allowing")) {
    pressChoice(1);
    Check(waitPrompt(false) && setting(nullptr) == CONTENT_SETTING_BLOCK,
          @"pepc: 'Stop allowing' blocks the camera");
  }

  // 3. Previously denied: Continue not allowing / Allow this time; the X and
  // the scrim dismiss and keep the block.
  if (clickElement(@"previously denied")) {
    XNPermissionPromptView* view = c.permissionPromptView;
    Check(view.choiceButtons.count == 2 &&
              [view.choiceButtons[0].title isEqualToString:@"Continue not allowing"] &&
              [view.choiceButtons[1].title isEqualToString:@"Allow this time"],
          [NSString stringWithFormat:@"pepc: previously denied '%@': %@",
                                     view.titleLabel.stringValue, choiceTitles()]);
    [view.closeButton performClick:nil];
    Check(waitPrompt(false) && setting(nullptr) == CONTENT_SETTING_BLOCK,
          @"pepc: the X dismisses, the block stays");
  }
  if (clickElement(@"scrim")) {
    DirectClick(c, NSMakePoint(NSMinX(RectInWindow(c.webContentsContainer)) + 30,
                               NSMinY(RectInWindow(c.webContentsContainer)) + 30));
    Check(waitPrompt(false) && setting(nullptr) == CONTENT_SETTING_BLOCK,
          @"pepc: a click on the dimmed page dismisses, the block stays");
  }
  if (clickElement(@"esc")) {
    KeyPress(w, @"\e", 53);
    Check(waitPrompt(false), @"pepc: Esc dismisses");
  }
  if (clickElement(@"continue not allowing")) {
    pressChoice(0);
    Check(waitPrompt(false) && setting(nullptr) == CONTENT_SETTING_BLOCK,
          @"pepc: 'Continue not allowing' keeps the block");
  }
  if (clickElement(@"denied, allow this time")) {
    pressChoice(1);
    bool one_time = false;
    Check(waitPrompt(false) && setting(&one_time) == CONTENT_SETTING_ALLOW && one_time &&
              !persisted(),
          @"pepc: 'Allow this time' after a block grants once, not persisted");
  }

  // 4. Ask, "Allow while visiting the site": a lasting grant.
  map->ClearSettingsForOneType(ContentSettingsType::MEDIASTREAM_CAMERA);
  if (clickElement(@"allow")) {
    KeyPress(w, @"\r", 36);  // Return: the default.
    bool one_time = true;
    Check(waitPrompt(false) && setting(&one_time) == CONTENT_SETTING_ALLOW && !one_time &&
              persisted(),
          @"pepc: Return ('Allow while visiting the site') grants durably");
  }

  // 5. macOS has the camera off for the app: "Camera is off" screen with the
  // System Settings button; back in the window, the flow moves on.
  map->ClearSettingsForOneType(ContentSettingsType::MEDIASTREAM_CAMERA);
  fake.denied = true;
  if (clickElement(@"os settings")) {
    XNPermissionPromptView* view = c.permissionPromptView;
    Check(view.choiceButtons.count == 1 &&
              [view.choiceButtons[0].title containsString:@"settings"],
          [NSString stringWithFormat:@"pepc: OS denied '%@': %@", view.titleLabel.stringValue,
                                     choiceTitles()]);
    pressChoice(0);
    Spin(0.3);
    Check(fake.opened_settings == 1 && c.permissionPromptView == view,
          @"pepc: the button opens System Settings (fake) and the prompt stays");
    fake.denied = false;
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification
                                                      object:w];
    Check(WaitFor(^{ return c.permissionPromptView != nil && c.permissionPromptView != view &&
                            c.permissionPromptView.choiceButtons.count == 2; }, 6),
          [NSString stringWithFormat:@"pepc: back in the window with macOS allowing, the ask "
                                     @"screen follows (%@)", choiceTitles()]);
    [c.permissionPromptView.closeButton performClick:nil];
    Check(waitPrompt(false) && setting(nullptr) == CONTENT_SETTING_ASK,
          @"pepc: dismissing the ask screen leaves the camera undecided");
  }

  // 6. macOS not yet asked: Allow, then the waiting screen (spinner, no
  // buttons) while the (fake) macOS prompt is up; its answer finishes it.
  fake.can_prompt = true;
  if (clickElement(@"os prompt")) {
    pressChoice(0);
    Check(WaitFor(^{ return c.permissionPromptView.progressIndicator != nil; }, 6) &&
              c.permissionPromptView.choiceButtons.count == 0 && fake.requests == 1,
          [NSString stringWithFormat:@"pepc: after Allow, the 'needs permission' screen "
                                     @"waits for macOS ('%@', requests %d)",
                                     c.permissionPromptView.titleLabel.stringValue,
                                     fake.requests]);
    Snapshot(w, @"pepc-os-prompt");
    fake.can_prompt = false;
    for (auto& callback : fake.pending) {
      std::move(callback).Run();
    }
    fake.pending.clear();
    Check(waitPrompt(false) && setting(nullptr) == CONTENT_SETTING_ALLOW,
          @"pepc: macOS answered: the prompt closes, the grant stays");
  }

  // 7. Switching tabs drops the request (kDestroyPromptAndIgnoreRequest).
  map->ClearSettingsForOneType(ContentSettingsType::MEDIASTREAM_CAMERA);
  if (clickElement(@"tab switch")) {
    XNTab* pepcTab = e.model.store.activeTab;
    OpenPage(e, @"OtherTab", @"white");
    Check(waitPrompt(false), @"pepc: switching tabs closes the prompt");
    [e.model selectTab:pepcTab];
    Spin(0.8);
    Check(c.permissionPromptView == nil && setting(nullptr) == CONTENT_SETTING_ASK,
          @"pepc: coming back, the request is gone (ignored), nothing decided");
  }

  system_permission_settings::SetInstanceForTesting(nullptr);
  map->ClearSettingsForOneType(ContentSettingsType::MEDIASTREAM_CAMERA);
  ResetXenon(e);
}

void RunScenario() {
  base::CurrentThread::ScopedAllowApplicationTasksInNativeNestedLoop allow;
  [NSFileManager.defaultManager createDirectoryAtPath:g_out_dir
                          withIntermediateDirectories:YES
                                           attributes:nil
                                                error:nil];
  if (g_scenario == "browser-import") {
    RunBrowserImport();
  } else if (g_scenario == "browser-import-restart") {
    RunBrowserImportRestart();
  } else if (g_scenario == "persist-1") {
    RunPersist1();
  } else if (g_scenario == "persist-2") {
    RunPersist2();
  } else if (g_scenario == "favorites") {
    RunFavorites();
  } else if (g_scenario == "windows") {
    RunWindows();
  } else if (g_scenario == "app") {
    RunApp();
  } else if (g_scenario == "ubo") {
    RunUbo();
  } else if (g_scenario == "archive") {
    RunArchive();
  } else if (g_scenario == "find") {
    RunFindBarScenarios();
  } else if (g_scenario == "permissions") {
    RunPermissionScenarios();
  } else if (g_scenario == "external-protocol") {
    RunExternalProtocolScenarios();
  } else if (g_scenario == "pepc") {
    RunPepcScenarios();
  } else if (g_scenario == "peek") {
    RunPeek();
  } else if (g_scenario == "extension-install") {
    RunExtensionInstall();
  } else if (g_scenario == "welcome") {
    RunWelcome();
  } else if (g_scenario == "prompts") {
    RunPromptsScenarios();
  } else if (g_scenario == "settings") {
    RunSettingsScenarios();
    RunSettingsNoWindow();
  } else if (g_scenario == "shortcuts") {
    RunShortcuts();
  } else if (g_scenario == "tab-switcher") {
    RunTabSwitcher();
  } else if (g_scenario == "media") {
    RunMedia();
  } else if (g_scenario == "text") {
    RunText();
  } else if (g_scenario == "bench") {
    RunBench();
  } else if (g_scenario == "loading") {
    RunLoading();
  } else if (g_scenario == "customize") {
    RunCustomize();
  } else if (g_scenario == "cmdbar-look") {
    RunCommandBarLook();
  } else if (g_scenario == "onscreen") {
    RunOnscreen();
  } else if (g_scenario == "appearance") {
    RunAppearance();
  } else if (g_scenario == "crosswindow") {
    RunCrossWindowDrag();
  } else if (g_scenario == "empty") {
    RunEmptyState();
  } else if (g_scenario == "delspace") {
    RunDeleteSpace();
  } else if (g_scenario == "pathfinder") {
    RunPathfinder();
  } else if (g_scenario == "profiles") {
    RunProfiles();
  } else if (g_scenario == "spaces-1") {
    RunSpaces1();
  } else if (g_scenario == "spaces-2") {
    RunSpaces2();
  } else if (g_scenario == "tour") {
    RunTour();
  } else if (g_scenario == "popover-click") {
    RunPopoverClick();
  } else if (g_scenario == "shared") {
    RunShared();
  } else if (g_scenario == "shared-close") {
    RunSharedClose();
  } else if (g_scenario == "close-procs") {
    RunCloseProcs();
  } else if (g_scenario == "shared-fs") {
    RunSharedFullscreen();
  } else if (g_scenario == "shared-frames") {
    RunSharedFrames();
  } else if (g_scenario == "shared-slide") {
    RunSharedSlide();
  } else if (g_scenario == "shared-pointer") {
    RunSharedPointer();
  } else if (g_scenario == "shell-1") {
    RunShellState(1);
  } else if (g_scenario == "shell-2") {
    RunShellState(2);
  } else if (g_scenario == "shell-migrate") {
    RunShellState(0);
  } else if (g_scenario == "spaces-migrate") {
    RunSpacesMigrate(false);
  } else if (g_scenario == "spaces-migrate-2") {
    RunSpacesMigrate(true);
  } else if (g_scenario == "helium-compat") {
    RunCompat();
  } else if (g_scenario == "helium-ui") {
    RunHeliumUI();

  } else if (g_scenario == "fullscreen") {
    Env e;
    if (MakeEnv(&e)) {
      RunFullscreenScenarios(e);
      ResetXenon(e);
    }
  }
  RunDayScenario(g_scenario);  // Xenon phase T (no-op for other scenarios)
  RunGapsScenario(g_scenario);  // Xenon phase G (no-op for other scenarios)
  NSArray* crashes = NewCrashReports();
  Check(crashes.count == 0,
        [NSString stringWithFormat:@"no new crash reports (%@)",
                                   [crashes componentsJoinedByString:@", "]]);
  CheckNeverFrontmost();
  fprintf(stderr, "XENON-SELFTEST # %d assertions, %d failed\n", g_count,
          g_failures);
  fflush(stderr);
}


#pragma mark Pathfinder

// Opens |url| in a new tab of the window and waits for it to load.
XNTab* OpenURLTab(Env& e, NSString* url, const char* needle) {
  XNTab* tab = [e.model addNewTabWithURL:url];
  TabStripModel* strip = e.strip;
  std::string want = needle;
  WaitFor(^{ return ActiveURL(strip).find(want) != std::string::npos && ActiveDoneLoading(strip); }, 10);
  return tab;
}

// OpenURLTab, then until the page has committed and stopped loading:
// OpenURLTab can return while the URL is only pending, and a script run then
// would hit the previous page (cookies would not be set on the origin).
XNTab* OpenCommittedURLTab(Env& e, NSString* url, const char* needle) {
  XNTab* tab = OpenURLTab(e, url, needle);
  content::WebContents* page = e.strip->GetActiveWebContents();
  std::string want = needle;
  WaitFor(^{
    return !page->IsLoading() &&
           page->GetLastCommittedURL().spec().find(want) != std::string::npos;
  }, 30);
  return tab;
}

BrowserWindowInterface* BrowserOfProfile(Profile* profile) {
  for (BrowserWindowInterface* bw : GetAllBrowserWindowInterfaces()) {
    if (bw->GetProfile() == profile) {
      return bw;
    }
  }
  return nullptr;
}

std::string ActiveURLOf(BrowserWindowInterface* bw) {
  content::WebContents* c = bw ? bw->GetTabStripModel()->GetActiveWebContents() : nullptr;
  return c ? c->GetVisibleURL().spec() : std::string();
}

bool WindowOnTestDisplay(NSWindow* w) {
  std::string name = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII("xenon-selftest-screen");
  for (NSScreen* sc in NSScreen.screens) {
    if ([sc.localizedName isEqualToString:@(name.c_str())]) {
      NSRect f = w.frame;
      return NSPointInRect(NSMakePoint(NSMinX(f) + 1, NSMaxY(f) - 1), sc.frame);
    }
  }
  return false;
}

#pragma mark Text audit

NSString* EvalJS(content::WebContents* contents, NSString* js);

// `--xenon-selftest=text`: no user-visible text says "Helium" (the product is
// Xenon). Walks the app menu, the Dock menu, window titles, native tooltips,
// and the rendered text of chrome://settings (several subpages), the About
// page (chrome://settings/help), chrome://flags, chrome://version,
// chrome://crashes and chrome://extensions. Allowlist: the open-source licence
// text and credits (chrome://credits is only checked for Xenon's own entries; a
// line that mentions a licence or credits is skipped).
bool HeliumAllowed(NSString* line) {
  NSString* l = line.lowercaseString;
  return [l containsString:@"licen"] || [l containsString:@"credits"] ||
         [l containsString:@"gpl"] || [l containsString:@"helium authors"];
}

// "Helium" as a word the user reads: not inside a URL (services.helium.imput.net,
// the service endpoint) or a flag / setting identifier (#helium-update-channel),
// which are technical names, not product text.
bool HeliumInVisibleWords(NSString* line) {
  // The services, servers and project stay Helium by design (the Xenon name
  // pass, devutils/xenon_names.py, KEEP_AFTER): only the browser is renamed.
  line = [line stringByReplacingOccurrencesOfString:
                   @"Helium(['\u2019]s)?( (services?|servers?|partners?|projects?|authors?)\\b|-based)"
                                        withString:@""
                                           options:NSRegularExpressionSearch | NSCaseInsensitiveSearch
                                             range:NSMakeRange(0, line.length)];
  for (NSString* token in [line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
    if ([token rangeOfString:@"helium" options:NSCaseInsensitiveSearch].location == NSNotFound) {
      continue;
    }
    // A lowercase hyphenated token is an identifier; a URL has "://" or dots.
    BOOL technical = [token containsString:@"://"] || [token containsString:@"/"] ||
                     [token containsString:@"."] || [token containsString:@"_"] ||
                     ([token containsString:@"-"] && [token isEqualToString:token.lowercaseString]);
    if (!technical) {
      return true;
    }
  }
  return false;
}

// First visible line containing "Helium" (case-insensitive) in |text|, or nil.
NSString* FirstHeliumLine(NSString* text) {
  for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
    if ([line rangeOfString:@"helium" options:NSCaseInsensitiveSearch].location != NSNotFound &&
        !HeliumAllowed(line) && HeliumInVisibleWords(line)) {
      return line;
    }
  }
  return nil;
}

void CollectMenuTitles(NSMenu* menu, NSMutableArray<NSString*>* out) {
  [out addObject:menu.title ?: @""];
  for (NSMenuItem* item in menu.itemArray) {
    [out addObject:item.title ?: @""];
    [out addObject:item.toolTip ?: @""];
    if (item.submenu) {
      CollectMenuTitles(item.submenu, out);
    }
  }
}

void CollectViewText(NSView* v, NSMutableArray<NSString*>* out) {
  [out addObject:v.toolTip ?: @""];
  [out addObject:v.accessibilityLabel ?: @""];
  if ([v isKindOfClass:NSButton.class]) {
    [out addObject:((NSButton*)v).title ?: @""];
  }
  if ([v isKindOfClass:NSTextField.class]) {
    [out addObject:((NSTextField*)v).stringValue ?: @""];
  }
  for (NSView* sub in v.subviews) {
    CollectViewText(sub, out);
  }
}

// All text of the page, descending into open shadow roots, plus the aria-label,
// title, placeholder and label attributes.
NSString* const kPageTextJS =
    @"(function(){var o=[];function w(n){if(n.nodeType==3){o.push(n.nodeValue);return;}"
    @"if(n.nodeType==1){var t=n.tagName;if(t=='SCRIPT'||t=='STYLE')return;"
    @"['aria-label','title','placeholder','label','alt'].forEach(function(k){"
    @"var a=n.getAttribute&&n.getAttribute(k);if(a)o.push(a);});"
    @"if(n.shadowRoot)w(n.shadowRoot);}"
    @"for(var c=n.firstChild;c;c=c.nextSibling)w(c);}"
    @"w(document.documentElement);return o.join('\\n');})()";

// The About page: Xenon's copyright line and credits, and the xenon:// link,
// which must open the credits page in a new tab.
void CheckAboutPage(Env& e, NSString* text) {
  NSString* version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
  Check([text containsString:[NSString stringWithFormat:@"Version %@ (", version]],
        [NSString stringWithFormat:@"about: shows the app's version (%@)", version]);
  Check([text containsString:@"The Xenon Authors"], @"about: copyright names The Xenon Authors");
  for (NSString* name in @[ @"Helium Authors", @"Ungoogled Chromium", @"Chromium Project", @"Arc Browser" ]) {
    Check([text containsString:name], [NSString stringWithFormat:@"about: credits name %@", name]);
  }
  Check([text containsString:@"GNU General Public License, version 3"], @"about: states Xenon's license");
  int tabs = e.strip->count();
  NSString* hrefs = EvalJS(e.strip->GetActiveWebContents(),
      @"(() => { const o = []; const w = r => { for (const n of r.querySelectorAll('*')) {"
      @" if (n.matches('a[href]')) o.push(n.getAttribute('href'));"
      @" if (n.shadowRoot) w(n.shadowRoot); } }; w(document); return o.join('\\n'); })()");
  Check([hrefs containsString:@"https://www.gnu.org/licenses/gpl-3.0.html"] &&
            [[hrefs componentsSeparatedByString:@"\n"] containsObject:@"https://github.com/Vizorous/xenon"],
        @"about: links to the license and to the source code");
  NSString* clicked = EvalJS(e.strip->GetActiveWebContents(),
      @"(() => { const find = r => { for (const n of r.querySelectorAll('*')) {"
      @" if (n.matches('a[href^=\"xenon://credits\"]')) return n;"
      @" const f = n.shadowRoot && find(n.shadowRoot); if (f) return f; } return null; };"
      @" const a = find(document); if (!a) return 'no link'; a.click(); return 'clicked'; })()");
  Check([clicked isEqualToString:@"clicked"],
        [NSString stringWithFormat:@"about: has a xenon://credits link (%@)", clicked]);
  Spin(2);
  Check(e.strip->count() == tabs + 1, @"about: the credits link opens one new tab");
}

void CheckCreditsPage(Env& e) {
  OpenURLTab(e, @"chrome://credits/", "credits");
  Spin(2);
  NSString* names = EvalJS(e.strip->GetActiveWebContents(),
      @"[...document.querySelectorAll('.product .title')].map(n => n.textContent.trim()).join('\\n')");
  if (names.length == 0) {
    Note(@"credits: sample page (generate_about_credits is Release only), not checked");
    return;
  }
  NSArray<NSString*>* list = [names componentsSeparatedByString:@"\n"];
  for (NSString* name in @[ @"Xenon", @"Helium", @"Ardia", @"Cra", @"ungoogled-chromium" ]) {
    Check([list containsObject:name], [NSString stringWithFormat:@"credits: lists %@", name]);
  }
}

void RunText() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: text (no \"Helium\" in visible text)");
  ResetXenon(e);

  NSMutableArray<NSString*>* native = [NSMutableArray array];
  CollectMenuTitles(NSApp.mainMenu, native);
  NSMenu* dock = [NSApp.delegate respondsToSelector:@selector(applicationDockMenu:)]
                     ? [NSApp.delegate applicationDockMenu:NSApp]
                     : nil;
  if (dock) {
    CollectMenuTitles(dock, native);
  }
  for (NSWindow* w in NSApp.windows) {
    [native addObject:w.title ?: @""];
    if (w.contentView) {
      CollectViewText(w.contentView, native);
    }
  }
  NSString* bad = FirstHeliumLine([native componentsJoinedByString:@"\n"]);
  Check(bad == nil, [NSString stringWithFormat:@"text: app menu, Dock menu, window titles and "
                                               @"native tooltips say no Helium (%@)",
                                               bad ?: @"ok"]);

  NSArray<NSString*>* urls = @[
    @"chrome://settings/", @"chrome://settings/help", @"chrome://settings/privacy",
    @"chrome://settings/privacy/services", @"chrome://settings/privacy/noise",
    @"chrome://settings/appearance", @"chrome://settings/search", @"chrome://settings/onStartup",
    @"chrome://settings/downloads", @"chrome://settings/system",
    @"chrome://flags/", @"chrome://version/", @"chrome://crashes/", @"chrome://extensions/"
  ];
  for (NSString* url in urls) {
    NSString* needle = [url substringFromIndex:[url rangeOfString:@"://"].location + 3];
    needle = [needle hasSuffix:@"/"] ? [needle substringToIndex:needle.length - 1] : needle;
    OpenURLTab(e, url, needle.UTF8String);
    Spin(1.5);  // Lit pages render after load.
    NSString* text = EvalJS(e.strip->GetActiveWebContents(), kPageTextJS);
    Check(text.length > 20, [NSString stringWithFormat:@"text: %@ rendered text (%lu chars)", url,
                                                       (unsigned long)text.length]);
    NSString* line = FirstHeliumLine(text ?: @"");
    Check(line == nil, [NSString stringWithFormat:@"text: %@ says no Helium (%@)", url,
                                                  line ? [line substringToIndex:MIN(line.length, 80)] : @"ok"]);
    if ([url hasSuffix:@"settings/help"]) {
      CheckAboutPage(e, text);
    }
  }
  CheckCreditsPage(e);
}

void RunPathfinder() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: pathfinder");
  ResetXenon(e);
  xenon::EnsurePathfinder();
  XNPathfinderStore* store = XNPathfinderStore.shared;
  [store loadDictionary:nil];
  XNPathfinderSmartCheck* smart = xenon::PathfinderSmartCheck();
  XNPathfinderPopupView.reduceMotionOverride = 1;
  std::string base = base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kPageBaseSwitch);
  if (base.empty()) {
    Check(false, @"pathfinder: pass --xenon-selftest-page-base");
    return;
  }
  NSString* B = [NSString stringWithUTF8String:base.c_str()];
  Profile* p1 = e.b->GetProfile();
  Profile* p2 = SecondProfile(e);
  Spin(1.0);
  Check(p2 && p2 != p1 && XNPathfinderStore.shared == store && [store profileWithID:@"Default"] &&
            [store profileWithID:@"Profile 2"],
        @"pathfinder: store is installed and lists both real profiles");
  // Local state persistence (shared by every profile).
  PrefService* ls = g_browser_process->local_state();
  [store addRule:[XNPathfinderRule ruleWithPattern:@"/pf/denied" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAsk]];
  Check(ls->GetString(xenon::xprefs::kPathfinder).find("denied") != std::string::npos,
        @"pathfinder: rules are saved in local state");
  XNPathfinderStore* reread = [[XNPathfinderStore alloc] initWithLoader:^NSDictionary* {
    NSData* d = [@(ls->GetString(xenon::xprefs::kPathfinder).c_str()) dataUsingEncoding:NSUTF8StringEncoding];
    return [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
  } saver:nil];
  Check(reread.rules.count == 1 && [reread.rules[0].pattern isEqualToString:@"/pf/denied"], @"pathfinder: rules reload from local state");
  [store removeRuleAtIndex:0];
  // A saved Ignore rule (up to 0.1.0.2), through the browser's own loader.
  ls->SetString(xenon::xprefs::kPathfinder,
                R"({"version":1,"enabled":true,"rules":[{"id":"old","enabled":true,"pattern":"old.example","mode":"text","action":"ignore"}]})");
  [store reload];
  Check(store.rules.count == 1 && store.rules[0].targetsLastActiveProfile &&
            store.rules[0].action == XNPathfinderActionAuto && !store.rules[0].validityError,
        @"pathfinder: a saved Ignore rule loads as a last active profile rule");
  [store ruleDidChange:store.rules[0]];
  Check(ls->GetString(xenon::xprefs::kPathfinder).find("old.example") != std::string::npos &&
            ls->GetString(xenon::xprefs::kPathfinder).find("ignore") == std::string::npos,
        @"pathfinder: ... and the next save drops the Ignore action");
  while (store.rules.count) [store removeRuleAtIndex:0];

  // Profile 2 signs in (its own cookie jar) by visiting the login page.
  NavigateParams login(p2, GURL(base + "pf/login"), ui::PAGE_TRANSITION_LINK);
  login.disposition = WindowOpenDisposition::kNewForegroundTab;
  login.window_action = NavigateParams::WindowAction::kShowWindowInactive;
  Navigate(&login);
  WaitFor(^{ return BrowserOfProfile(p2) != nullptr && ActiveURLOf(BrowserOfProfile(p2)).find("pf/login") != std::string::npos; }, 10);
  Spin(1.0);
  BrowserWindowInterface* b2 = BrowserOfProfile(p2);
  Check(b2 != nullptr, @"pathfinder: a window of profile 2 exists");
  if (!b2) {
    return;
  }
  XenonWindow* xw2 = XenonWindow::FromBrowser(b2);
  Check(xw2 && WindowOnTestDisplay(xw2->controller().window), @"pathfinder: profile 2's window is on the test display");
  // Profile 2 opened a normal window: it is a Space now, and this window's
  // group gets a (hidden) window for it. Routes land there.
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  XNStoredSpace* p2Space = [XNSpaceRegistry.shared spaceForProfile:p2];
  WaitFor(^{ return p2Space && [group isSpaceReady:p2Space.identifier]; }, 25);
  Check(p2Space && [group isSpaceReady:p2Space.identifier],
        @"pathfinder: profile 2 is a Space; this window's group has its window");
  b2 = [group modelForSpace:p2Space.identifier].browser;
  auto backHome = [&] {
    [group showSpaceNow:e.model.spaceID];
    WaitFor(^{ return !group.swapping; }, 5);
    Spin(0.3);
  };

  // 1-2. No access gate for rules: a 200, 403, 401 and a 200 'You need
  // access' page all ask (Ask rule), nothing routes before Switch.
  [store addRule:[XNPathfinderRule ruleWithPattern:@"/pf/" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAsk]];
  for (NSString* page in @[ @"pf/ok", @"pf/denied", @"pf/unauth", @"pf/needaccess" ]) {
    OpenURLTab(e, [B stringByAppendingString:page], page.UTF8String);
    bool shown = WaitFor(^{ return e.c.pathfinderPopup != nil; }, 8);
    XNPathfinderPopupView* pop = e.c.pathfinderPopup;
    Check(shown && pop.suggestion.kind == XNPathfinderSuggestionKindAsk && [pop.suggestion.target.identifier isEqualToString:@"Profile 2"],
          [NSString stringWithFormat:@"pathfinder: %@ shows 'Open in <profile>?'", page]);
    if (shown) {
      NSRect om = e.c.toolbar.omnibox.window ? [e.c.window convertRectToScreen:[e.c.toolbar.omnibox convertRect:e.c.toolbar.omnibox.bounds toView:nil]] : NSZeroRect;
      NSRect pr = [e.c.window convertRectToScreen:[pop convertRect:pop.bounds toView:nil]];
      Check(NSMaxY(pr) <= NSMinY(om) + 1 && WindowOnTestDisplay(e.c.window), @"pathfinder: popup sits below the omnibox");
      [pop.notNowButton performClick:nil];
    }
  }
  // 3. Switch opens the URL in profile 2 (a window of that profile, flagged as a route).
  OpenURLTab(e, [B stringByAppendingString:@"pf/denied?switch"], "pf/denied?switch");
  WaitFor(^{ return e.c.pathfinderPopup != nil; }, 8);
  XNPathfinderPopupView* pop = e.c.pathfinderPopup;
  NSUInteger tabsBefore = e.strip->count();
  Check(pop != nil, @"pathfinder: popup for the Switch test");
  [pop.switchButton performClick:nil];
  bool opened = WaitFor(^{ return ActiveURLOf(b2).find("pf/denied?switch") != std::string::npos; }, 10);
  Check(opened && xenon::PathfinderOpenedByRoute(b2->GetTabStripModel()->GetActiveWebContents()),
        @"pathfinder: Switch opens the URL in profile 2's Space, marked as opened by a route");
  WaitFor(^{ return group.shownSpaceID == p2Space.identifier && !group.swapping; }, 10);
  Check(group.shownSpaceID == p2Space.identifier && ShownWindows().size() == 2,
        @"pathfinder: the window shows profile 2's Space (no extra window)");
  Spin(1.0);
  Check(XenonWindow::FromBrowser(b2)->controller().pathfinderPopup == nil &&
            e.strip->count() == tabsBefore - 1,
        [NSString stringWithFormat:@"pathfinder: loop guard: no popup in the target; the original tab, "
                                   @"opened just for the link, is closed (%d of %lu tabs)",
                                   e.strip->count(), (unsigned long)tabsBefore]);
  backHome();
  // 4. Auto: even a 200 routes, an undo toast shows, Undo closes the opened tab.
  while (store.rules.count) [store removeRuleAtIndex:0];
  XNPathfinderRule* autoRule = [XNPathfinderRule ruleWithPattern:@"/pf/ok" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAuto];
  [store addRule:autoRule];
  OpenURLTab(e, [B stringByAppendingString:@"pf/ok?auto2"], "pf/ok?auto2");
  bool routed = WaitFor(^{ return ActiveURLOf(b2).find("pf/ok?auto2") != std::string::npos; }, 10);
  // The window switches to profile 2's Space: the toast shows there.
  XNPathfinderPopupView* toast =
      XenonWindow::FromBrowser(b2)->controller().pathfinderPopup ?: e.c.pathfinderPopup;
  Check(routed && toast && toast.suggestion.kind == XNPathfinderSuggestionKindAuto && toast.undoButton,
        @"pathfinder: an Auto rule routes a 200 with no prompt and shows an undo toast");
  NSInteger tabs2 = b2->GetTabStripModel()->count();
  [toast.undoButton performClick:nil];
  WaitFor(^{ return b2->GetTabStripModel()->count() < tabs2; }, 10);
  Check(b2->GetTabStripModel()->count() == tabs2 - 1, @"pathfinder: Undo closes the routed tab");
  backHome();
  while (store.rules.count) [store removeRuleAtIndex:0];

  // 4b. What keeps a link where it opened, above the same Auto rule: a last
  // active profile rule, Pathfinder off, and the popup's "Don't ask again".
  auto stays = [&](NSString* page) {
    const int before = b2->GetTabStripModel()->count();
    OpenURLTab(e, [B stringByAppendingString:page], page.UTF8String);
    Spin(1.5);
    return e.c.pathfinderPopup == nil && b2->GetTabStripModel()->count() == before &&
           group.shownSpaceID == e.model.spaceID &&
           ActiveURLOf(e.b).find(page.UTF8String) != std::string::npos;
  };
  [store addRule:[XNPathfinderRule ruleWithPattern:@"/pf/ok" mode:XNPathfinderMatchModeText targetProfile:kXNPathfinderLastActiveProfileID action:XNPathfinderActionAuto]];
  [store addRule:autoRule];
  Check(stays(@"pf/ok?lastactive"), @"pathfinder: a last active profile rule keeps the link here, ahead of an Auto rule");
  [store removeRuleAtIndex:0];
  store.enabled = NO;
  Check(ls->GetString(xenon::xprefs::kPathfinder).find("\"enabled\":false") != std::string::npos,
        @"pathfinder: off is saved in local state");
  Check(stays(@"pf/ok?off"), @"pathfinder: off, an Auto rule routes nothing");
  store.enabled = YES;
  store.rules[0].action = XNPathfinderActionAsk;
  [store ruleDidChange:store.rules[0]];
  OpenURLTab(e, [B stringByAppendingString:@"pf/ok?never"], "pf/ok?never");
  WaitFor(^{ return e.c.pathfinderPopup != nil; }, 8);
  XNPathfinderPopupView* asking = e.c.pathfinderPopup;
  NSMenuItem* never = nil;
  for (NSMenuItem* item in asking.optionsMenu.itemArray) {
    if ([item.title hasPrefix:@"Don't ask again"]) never = item;
  }
  Check(never != nil, @"pathfinder: on again, the rule asks; the popup offers Don't ask again");
  if (never) [NSApp sendAction:never.action to:never.target from:never];
  Check(store.rules.count == 2 && store.rules[0].targetsLastActiveProfile,
        @"pathfinder: Don't ask again adds a last active profile rule on top");
  Check(stays(@"pf/ok?never2"), @"pathfinder: ... and the site is not asked about again");
  while (store.rules.count) [store removeRuleAtIndex:0];

  // 5. Incognito is never routed.
  [store addRule:[XNPathfinderRule ruleWithPattern:@"/pf/denied" mode:XNPathfinderMatchModeText targetProfile:@"Profile 2" action:XNPathfinderActionAuto]];
  chrome::ExecuteCommand(e.b, IDC_NEW_INCOGNITO_WINDOW);
  WaitFor(^{ return XenonWindowWhere(^bool(XenonWindow* x) { return x->browser()->GetProfile()->IsOffTheRecord() && !x->browser()->GetProfile()->IsGuestSession(); }) != nullptr; }, 10);
  XenonWindow* inc = XenonWindowWhere(^bool(XenonWindow* x) { return x->browser()->GetProfile()->IsOffTheRecord() && !x->browser()->GetProfile()->IsGuestSession(); });
  Check(inc != nullptr, @"pathfinder: incognito window opened");
  if (inc) {
    Check(WindowOnTestDisplay(inc->controller().window), @"pathfinder: incognito window is on the test display");
    NSInteger before = b2->GetTabStripModel()->count();
    [inc->controller().model navigateActiveTabTo:[B stringByAppendingString:@"pf/denied?incognito"]];
    Spin(2.0);
    Check(inc->controller().pathfinderPopup == nil && b2->GetTabStripModel()->count() == before,
          @"pathfinder: incognito navigations are never routed or asked about");
    chrome::ExecuteCommand(inc->browser(), IDC_CLOSE_WINDOW);
    WaitFor(^{ return ShownWindows().size() <= 2; }, 10);
    backHome();
  }
  while (store.rules.count) [store removeRuleAtIndex:0];

  // 6. Smart check against the local server (profile 2 signed in, profile 1 not).
  [XNPathfinderSmartCheck addSiteRule:[XNPathfinderSiteRule ruleWithIdentifier:@"xn-test" hosts:@[ @"127.0.0.1" ]]];
  OpenURLTab(e, [B stringByAppendingString:@"pf/guarded/doc1"], "pf/guarded/doc1");
  Spin(1.0);
  Check(e.c.pathfinderPopup == nil && smart.probeCount == 0, @"smart: off by default: no popup, nothing probed");
  store.smartCheckEnabled = YES;
  store.enabled = NO;
  OpenURLTab(e, [B stringByAppendingString:@"pf/guarded/doc0"], "pf/guarded/doc0");
  Spin(1.0);
  Check(e.c.pathfinderPopup == nil && smart.probeCount == 0, @"smart: Pathfinder off, its switch on: nothing probed");
  store.enabled = YES;
  OpenURLTab(e, [B stringByAppendingString:@"pf/ok"], "pf/ok");
  Spin(1.0);
  Check(smart.probeCount == 0 && e.c.pathfinderPopup == nil, @"smart: a normal 200 never probes other profiles");
  OpenURLTab(e, [B stringByAppendingString:@"pf/guarded/doc2"], "pf/guarded/doc2");
  bool sm = WaitFor(^{ return e.c.pathfinderPopup != nil; }, 10);
  pop = e.c.pathfinderPopup;
  Check(sm && pop.suggestion.kind == XNPathfinderSuggestionKindSmart && [pop.suggestion.target.identifier isEqualToString:@"Profile 2"] &&
            smart.probeCount == 1,
        @"smart: 403 here, profile 2 (signed in) answers 200 with a title: it is offered");
  [pop.notNowButton performClick:nil];
  OpenURLTab(e, [B stringByAppendingString:@"pf/guarded/doc2?again"], "pf/guarded/doc2?again");
  Spin(1.0);
  Check(smart.probeCount == 1 || smart.probeCount == 2, @"smart: second visit uses the cache or one more probe at most");
  OpenURLTab(e, [B stringByAppendingString:@"pf/unauth"], "pf/unauth");
  Spin(2.0);
  Check(e.c.pathfinderPopup == nil, @"smart: a profile that also gets 401 is not offered");
  store.smartCheckEnabled = NO;
  [XNPathfinderSmartCheck resetSiteRules];
  while (store.rules.count) [store removeRuleAtIndex:0];
  XNPathfinderPopupView.reduceMotionOverride = -1;
  [store loadDictionary:nil];
  ResetXenon(e);
}


// ---- Spaces are profiles -----------------------------------------------------

// |e| follows the Space |group| shows now (a Space switch changes Browser).
void FollowGroup(Env& e, XNWindowHost* group) {
  WaitFor(^{ return !group.swapping; }, 5);
  XenonWindow* shown = group.shownWindow;
  if (!shown || shown == e.xw) {
    return;
  }
  e.xw = shown;
  e.b = shown->browser();
  e.c = shown->controller();
  e.model = shown->model();
  e.strip = e.b->GetTabStripModel();
  e.state = [XNProfileState stateForProfile:e.b->GetProfile()];
}

void FollowShownWindow(Env& e) {
  FollowGroup(e, [XNWindowHost hostOfModel:e.model]);
}

// After New Space: waits for the group to show the new Space's window (its own
// profile) and follows it.
bool FollowNewSpace(Env& e, NSString* name) {
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  bool ok = WaitFor(^{
    XNSpace* shown = group.shownWindow ? group.shownWindow->model().space : nil;
    return [shown.name isEqualToString:name] && !group.swapping;
  }, 25);
  Spin(0.3);
  FollowShownWindow(e);
  return ok;
}

// Selects Space |name| through the sidebar (its slide), waits for the group to
// show that Space's window and follows it.
bool SwitchToSpace(Env& e, NSString* name) {
  NSInteger index = SpaceIndex(e.model, name);
  if (index < 0) {
    return false;
  }
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  const NSInteger target = e.model.spaceList.spaces[index].identifier;
  [e.c.sidebar animateToSpaceAtIndex:index];
  Spin(0.5);
  Note([NSString stringWithFormat:@"switch to %@: index %ld (current %ld), engine %ld, shown %ld, group %d",
                                  name, (long)index, (long)e.model.spaceList.currentSpaceIndex,
                                  (long)e.model.spaceID, (long)group.shownSpaceID, group != nil]);
  bool ok = WaitFor(^{ return group.shownSpaceID == target && !group.swapping; }, 20);
  Spin(0.3);
  FollowGroup(e, group);
  Note([NSString stringWithFormat:@"switched to %@: ok %d, shown %ld, own %ld, target %ld", name, ok,
                                  (long)group.shownSpaceID, (long)e.model.spaceID, (long)target]);
  return ok && e.model.spaceID == target;
}

// The value of |js| in |contents|' main frame (nil on timeout).
NSString* EvalJS(content::WebContents* contents, NSString* js) {
  if (!contents) {
    return nil;
  }
  __block NSString* result = nil;
  __block bool done = false;
  contents->GetPrimaryMainFrame()->ExecuteJavaScriptForTests(
      base::SysNSStringToUTF16(js), base::BindOnce(^(base::Value value) {
        if (value.is_string()) {
          result = base::SysUTF8ToNSString(value.GetString());
        } else {
          result = @"";
        }
        done = true;
      }),
      content::ISOLATED_WORLD_ID_GLOBAL);
  WaitFor(^{ return done; }, 5);
  return result;
}

// "name=value;..." of every cookie in |profile|'s own cookie store (the
// network service's jar of its default storage partition).
NSString* CookieJar(Profile* profile) {
  if (!profile) {
    return nil;
  }
  __block NSString* result = nil;
  __block bool done = false;
  profile->GetDefaultStoragePartition()
      ->GetCookieManagerForBrowserProcess()
      ->GetAllCookies(base::BindOnce(^(const net::CookieList& cookies) {
        NSMutableArray* parts = [NSMutableArray array];
        for (const net::CanonicalCookie& cookie : cookies) {
          [parts addObject:[NSString stringWithFormat:@"%s=%s", cookie.Name().c_str(),
                                                      cookie.Value().c_str()]];
        }
        [parts sortUsingSelector:@selector(compare:)];
        result = [parts componentsJoinedByString:@";"];
        done = true;
      }));
  WaitFor(^{ return done; }, 5);
  return result;
}

XNStoredSpace* RegisteredSpaceNamed(NSString* name) {
  for (XNStoredSpace* space in XNSpaceRegistry.shared.spaces) {
    if ([space.name isEqualToString:name]) {
      return space;
    }
  }
  return nil;
}

NSString* RegistrySummary() {
  NSMutableArray* parts = [NSMutableArray array];
  for (XNStoredSpace* space in XNSpaceRegistry.shared.spaces) {
    [parts addObject:[NSString stringWithFormat:@"%@(%@)", space.name, space.profileDir]];
  }
  return [parts componentsJoinedByString:@","];
}

// Phase 1 of 2 (same user data dir): a second Space is a second profile with
// its own cookie jar; switching swaps the windows; moving a tab reopens it.
void RunSpaces1() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: spaces-1 (Spaces are profiles, separate cookie jars)");
  ResetXenon(e);
  std::string base =
      base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kPageBaseSwitch);
  if (base.empty()) {
    Check(false, @"spaces: pass --xenon-selftest-page-base");
    return;
  }
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  Check(registry.spaces.count == 1 &&
            [registry.spaces.firstObject.profileDir isEqualToString:@"Default"] &&
            e.model.spaceID == registry.spaces.firstObject.identifier &&
            e.state.space.identifier == e.model.spaceID,
        [NSString stringWithFormat:@"spaces: a fresh user data dir has one Space, the "
                                   @"Default profile (%@)", RegistrySummary()]);
  Check(group && group.shownWindow == e.xw, @"spaces: the window is its group's shown Space window");
  Check(g_browser_process->local_state()->GetString(xenon::xprefs::kSpaces).find("Default") !=
            std::string::npos,
        @"spaces: the Space list is in local state (xenon.spaces)");
  [e.model renameSpace:e.model.store.space to:@"Home"];
  Profile* homeProfile = e.b->GetProfile();
  SessionStartupPref::SetStartupPref(homeProfile, SessionStartupPref(SessionStartupPref::LAST));

  // A cookie in Home (persistent, so it survives the restart of phase 2).
  NSString* B = @(base.c_str());
  NSString* page = [B stringByAppendingString:@"xn-popup.html"];
  OpenCommittedURLTab(e, page, "xn-popup.html");
  EvalJS(e.strip->GetActiveWebContents(),
         @"document.cookie = 'xnspace=home; max-age=86400; path=/'; document.cookie");
  bool homeSet = WaitFor(^{
    return [CookieJar(homeProfile) containsString:@"xnspace=home"];
  }, 5);
  Check(homeSet, @"spaces: Home's page set a cookie in Home's jar");

  // New Space = new profile; the window switches to it.
  NSWindow* homeWindow = e.c.window;
  const NSRect homeFrame = homeWindow.frame;
  XNChromiumBrowserModel* homeModel = e.model;
  [e.model addSpaceNamed:@"Iso" emoji:@"🧪"];
  XNStoredSpace* iso = RegisteredSpaceNamed(@"Iso");
  Check(iso && e.model.spaceList.spaces.count == 2 && e.c.model == homeModel &&
            [homeModel.store.space.name isEqualToString:@"Home"],
        @"spaces: New Space is listed at once; the shell stays on Home until Iso's engine is ready");
  bool switched = WaitFor(^{ return group.shownSpaceID == iso.identifier && !group.swapping; }, 25);
  Spin(0.5);
  FollowShownWindow(e);
  Profile* isoProfile = e.b->GetProfile();
  Check(switched && isoProfile != homeProfile &&
            [@(isoProfile->GetPath().BaseName().AsUTF8Unsafe().c_str()) isEqualToString:iso.profileDir] &&
            ![iso.profileDir isEqualToString:@"Default"] && DirExists(isoProfile->GetPath()),
        [NSString stringWithFormat:@"spaces: the new Space is shown, backed by a new profile directory (%@)",
                                   iso.profileDir]);
  Check(switched && e.c.model == e.model && e.model.spaceID == iso.identifier &&
            e.model.store.space.identifier == iso.identifier &&
            homeModel.store.space.identifier == homeModel.spaceID && StoresHoldOneSpaceEach(group),
        @"spaces: the switch to the just-created Space binds the shell to its own engine (no "
        @"stand-in); every store holds exactly its one Space");
  Check(e.c.window == homeWindow && NSEqualRects(e.c.window.frame, homeFrame) &&
            e.c.window.visible,
        @"spaces: the new Space shows in the same window (same frame, still on screen)");
  CheckOnlyShownVisible(e, @"spaces: after New Space");
  Check([e.model.store.space.name isEqualToString:@"Iso"] && e.model.spaceList.spaces.count == 2 &&
            [e.model.spaceList.spaces.firstObject.name isEqualToString:@"Home"],
        @"spaces: the shown window lists every Space, its own current");
  Check(e.strip->count() == 1 && e.model.store.activeTab.isNewTabPage,
        @"spaces: a new Space starts with a New Tab page");

  // Iso does not see Home's cookie.
  OpenCommittedURLTab(e, page, "xn-popup.html");
  NSString* seen = EvalJS(e.strip->GetActiveWebContents(), @"document.cookie");
  Check(seen && ![seen containsString:@"xnspace=home"],
        [NSString stringWithFormat:@"spaces: Iso's page does not see Home's cookie (\"%@\")", seen]);
  Check(![CookieJar(isoProfile) containsString:@"xnspace=home"],
        @"spaces: Iso's cookie jar has no Home cookie");
  EvalJS(e.strip->GetActiveWebContents(),
         @"document.cookie = 'xnspace=iso; max-age=86400; path=/'; document.cookie");
  WaitFor(^{ return [CookieJar(isoProfile) containsString:@"xnspace=iso"]; }, 5);
  NSString* homeJar = CookieJar(homeProfile);
  NSString* isoJar = CookieJar(isoProfile);
  Check([homeJar containsString:@"xnspace=home"] && ![homeJar containsString:@"xnspace=iso"] &&
            [isoJar containsString:@"xnspace=iso"] && ![isoJar containsString:@"xnspace=home"],
        [NSString stringWithFormat:@"spaces: separate cookie jars (Home: %@ / Iso: %@)", homeJar,
                                   isoJar]);

  // Switching back swaps the windows again (the sidebar slide).
  Check(SwitchToSpace(e, @"Home") && e.b->GetProfile() == homeProfile,
        @"spaces: switching back shows Home's window (Home's profile)");
  CheckOnlyShownVisible(e, @"spaces: back in Home");
  NSString* homeSees = EvalJS(e.strip->GetActiveWebContents(), @"location.href + ' | ' + document.cookie");
  Check([homeSees containsString:@"xnspace=home"] && ![homeSees containsString:@"xnspace=iso"],
        [NSString stringWithFormat:@"spaces: Home's page still sees only its cookie (\"%@\")",
                                   homeSees]);

  // A tab moved to another Space is reopened there (not the same page).
  XNTab* mover = OpenPage(e, @"MoveMe", @"#88aa44");
  content::WebContents* moverContents = e.strip->GetActiveWebContents();
  const NSInteger isoIndex = SpaceIndex(e.model, @"Iso");
  [e.model moveTab:mover toSpace:isoIndex index:0 pinned:YES];
  bool moved = WaitFor(^{ return group.shownSpaceID == iso.identifier && !group.swapping; }, 10);
  Spin(0.5);
  FollowShownWindow(e);
  WaitFor(^{ return ActiveTitle(e.strip) == "MoveMe"; }, 10);
  XNTab* there = TabTitled(e.model.store.space, @"MoveMe");
  Check(moved && e.b->GetProfile() == isoProfile && there && there != mover && there.pinned &&
            e.strip->GetActiveWebContents() != moverContents &&
            ActiveTitle(e.strip) == "MoveMe",
        @"spaces: moving a loaded tab to Iso reopens its URL there (new page, pinned) and follows it");
  XNSpace* homeSpace = SpaceNamed(e.model, @"Home");
  Check(homeSpace && !TabTitled(homeSpace, @"MoveMe"),
        @"spaces: the moved tab left Home");
  Check([e.model canDeleteSpace:e.model.store.space] &&
            [e.c respondsToSelector:@selector(deleteSpace:)],
        @"spaces: a Space can be deleted while there are two");
  SessionStartupPref::SetStartupPref(isoProfile, SessionStartupPref(SessionStartupPref::LAST));
  [[XNProfileState stateForProfile:homeProfile] flush];
  [e.state flush];
  Spin(1.5);  // Local state and the states are written.
  Note(@"spaces-1 done: quitting with Iso shown");
}

// Phase 2: after a restart: the Spaces, their profiles and their separate
// cookies are back; only the shown Space's profile reopened; deleting a Space
// asks first (cookies and data are erased) and deletes its profile.
void RunSpaces2() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: spaces-2 (after restart)");
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNStoredSpace* home = RegisteredSpaceNamed(@"Home");
  XNStoredSpace* iso = RegisteredSpaceNamed(@"Iso");
  Check(registry.spaces.count == 2 && home && iso && [home.profileDir isEqualToString:@"Default"] &&
            registry.spaces.firstObject == home,
        [NSString stringWithFormat:@"spaces-2: both Spaces are back in order (%@)", RegistrySummary()]);
  Check(ShownWindows().size() == 1,
        [NSString stringWithFormat:@"spaces-2: one Xenon window on screen (%zu)", ShownWindows().size()]);
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  Check(group && e.model.spaceID == iso.identifier,
        @"spaces-2: the Space shown at quit (Iso) is the one that reopened");
  bool members = WaitFor(^{
    return [group isSpaceReady:home.identifier] && [group isSpaceReady:iso.identifier];
  }, 20);
  Check(members, @"spaces-2: the group made a window for each Space");
  CheckOnlyShownVisible(e, @"spaces-2: after restart");
  Profile* isoProfile = e.b->GetProfile();
  Profile* homeProfile = [registry loadedProfileForSpace:home];
  NSString* homeJar = CookieJar(homeProfile);
  NSString* isoJar = CookieJar(isoProfile);
  Check(homeProfile && [homeJar containsString:@"xnspace=home"] &&
            ![homeJar containsString:@"xnspace=iso"] && [isoJar containsString:@"xnspace=iso"] &&
            ![isoJar containsString:@"xnspace=home"],
        [NSString stringWithFormat:@"spaces-2: each Space's cookie survived the restart in its own jar "
                                   @"(Home: %@ / Iso: %@)", homeJar, isoJar]);
  XNTab* moved = TabTitled(e.model.store.space, @"MoveMe");
  Check(moved && moved.pinned && moved.unloaded,
        @"spaces-2: the tab moved to Iso is saved in Iso (pinned, unloaded row)");
  Check(SwitchToSpace(e, @"Home") && e.b->GetProfile() == homeProfile,
        @"spaces-2: switching to Home shows Home's window");
  CheckOnlyShownVisible(e, @"spaces-2: Home");

  // Delete Iso: confirm sheet names the data loss; the profile goes.
  Check(SwitchToSpace(e, @"Iso"), @"spaces-2: back to Iso to delete it");
  const base::FilePath isoPath = isoProfile->GetPath();
  [e.c deleteSpace:nil];
  Spin(0.5);
  NSAlert* alert = e.c.deleteSpaceAlert;
  Check(alert && [alert.informativeText containsString:@"cookies"] &&
            [alert.informativeText containsString:@"erased"],
        [NSString stringWithFormat:@"spaces-2: Delete Space asks first and says cookies and data are "
                                   @"erased (\"%@\")", alert.informativeText]);
  if (alert) {
    [e.c.window endSheet:alert.window returnCode:NSAlertFirstButtonReturn];
  }
  bool gone = WaitFor(^{ return registry.spaces.count == 1 && group.shownSpaceID == home.identifier &&
                                !group.swapping; }, 15);
  Spin(0.5);
  FollowGroup(e, group);
  Check(gone && e.b->GetProfile() == homeProfile && registry.spaces.firstObject == home,
        @"spaces-2: Iso is gone; the window shows Home");
  bool marked = WaitFor(^{ return IsProfileDirectoryMarkedForDeletion(isoPath); }, 10);
  Check(marked && [registry.deletedProfileDirs containsObject:iso.profileDir],
        @"spaces-2: Iso's profile is scheduled for deletion (its cookies and data)");
  bool wiped = WaitFor(^{
    base::ScopedAllowBlockingForTesting allow;
    return !base::PathExists(isoPath.Append(FILE_PATH_LITERAL("Cookies")));
  }, 20);
  Check(wiped, @"spaces-2: Iso's cookie database is gone from disk");
  Check(![e.model canDeleteSpace:e.model.store.space],
        @"spaces-2: the last Space can never be deleted");
  CheckOnlyShownVisible(e, @"spaces-2: after delete");
}

// A phase F user data dir (written by run_selftests.sh): Home, Work and Play
// share the Default profile, their records in Default's Xenon State. Home
// stays in Default; Work and Play move to "Space <id>" with their tabs, pins,
// folders, favorites and archive, never cookies. The second start finds the
// split done: nothing moves again.
void RunSpacesMigrate(bool again) {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(again ? @"scenario: spaces-migrate-2 (second start)" : @"scenario: spaces-migrate");
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  XNStoredSpace* home = RegisteredSpaceNamed(@"Home");
  XNStoredSpace* work = RegisteredSpaceNamed(@"Work");
  XNStoredSpace* play = RegisteredSpaceNamed(@"Play");
  Check(registry.spaces.count == 3 && registry.spaces[0] == home && registry.spaces[1] == work &&
            registry.spaces[2] == play,
        [NSString stringWithFormat:@"migrate: three Spaces in the old order (%@)", RegistrySummary()]);
  Check([registry.profileDirs isEqualToArray:(@[ @"Default", @"Space 2", @"Space 3" ])],
        [NSString stringWithFormat:@"migrate: Home keeps Default, Work and Play got their own profile "
                                   @"directories (%@)", RegistrySummary()]);
  Check([work.emoji isEqualToString:@"💼"] && work.backgroundHexes.count == 1 && work.pinnedCollapsed,
        @"migrate: a Space keeps its emoji, background and pinned-collapsed state");
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  bool ready = WaitFor(^{
    return [group isSpaceReady:work.identifier] && [group isSpaceReady:play.identifier];
  }, 25);
  Check(ready, @"migrate: each moved Space's profile loaded and got its window");
  Check(e.model.spaceID == home.identifier && [SavedSummary(e.model.space) isEqualToString:@"H1*,H2"],
        [NSString stringWithFormat:@"migrate: Default keeps only Home's tabs (%@)",
                                   SavedSummary(e.model.space)]);
  XNChromiumBrowserModel* workModel = [group modelForSpace:work.identifier];
  XNChromiumBrowserModel* playModel = [group modelForSpace:play.identifier];
  XNSpace* workSpace = workModel.space;
  XNSpace* playSpace = playModel.space;
  Check([SavedSummary(workSpace) isEqualToString:@"W1*,W2"] &&
            [SavedSummary(playSpace) isEqualToString:@"P1"],
        [NSString stringWithFormat:@"migrate: Work's and Play's tabs and pins moved with them "
                                   @"(Work %@ / Play %@)", SavedSummary(workSpace), SavedSummary(playSpace)]);
  NSMutableArray* favs = [NSMutableArray array];
  for (XNTab* t in workSpace.favorites) {
    [favs addObject:t.homeTitle ?: @""];
  }
  Check([[favs componentsJoinedByString:@","] isEqualToString:@"WF1"] &&
            workModel.store.archivedTabs.count == 1u &&
            [workModel.store.archivedTabs.firstObject.title isEqualToString:@"WA"] &&
            e.model.store.archivedTabs.count == 1u && e.model.space.favorites.count == 1u,
        [NSString stringWithFormat:@"migrate: favorites and archive moved per Space (Work favorites %@, "
                                   @"archive %lu / Home archive %lu)", favs,
                                   (unsigned long)workModel.store.archivedTabs.count,
                                   (unsigned long)e.model.store.archivedTabs.count]);
  Profile* workProfile = [registry loadedProfileForSpace:work];
  XNProfileState* workState = workProfile ? [XNProfileState stateForProfile:workProfile] : nil;
  Check(workState.folders.count == 1 && workState.space.identifier == work.identifier &&
            workState.favorites.firstObject.folderID.length,
        @"migrate: Work's folder moved (its favorite still in it); its state is bound to Work's id");
  Check([CookieJar(workProfile) length] == 0,
        @"migrate: cookies stay with the original profile (none copied)");
  Check(StoresHoldOneSpaceEach(group), @"migrate: every store holds exactly its one Space");
  [e.state flush];
  const base::FilePath defaultState = e.b->GetProfile()->GetPath().Append(FILE_PATH_LITERAL("Xenon State"));
  bool rewritten = WaitFor(^{
    base::ScopedAllowBlockingForTesting allow;
    std::string data;
    base::ReadFileToString(defaultState, &data);
    return data.find("\"version\": 4") != std::string::npos &&
           data.find("w1.example") == std::string::npos && data.find("h1.example") != std::string::npos;
  }, 10);
  Check(rewritten, @"migrate: Default's Xenon State now holds one Space (version 4, Home's records only)");
  Check(SwitchToSpace(e, @"Work") && [SavedSummary(e.model.store.space) isEqualToString:@"W1*,W2"],
        @"migrate: switching to Work shows Work's own window and rows");
  CheckOnlyShownVisible(e, @"migrate: Work");
  if (!again) {
    SwitchToSpace(e, @"Home");
  }
  [e.state flush];
  Spin(1.5);
}

// ---- One window, a Browser per Space (XNWindowHost) --------------------------

// The member's own NSWindow (its proxy).
NSWindow* OwnNSWindow(BrowserWindowInterface* b) {
  BrowserView* view = b ? BrowserView::GetBrowserViewForBrowser(b) : nullptr;
  views::Widget* widget = view ? view->GetWidget() : nullptr;
  return widget ? widget->GetNativeWindow().GetNativeNSWindow() : nil;
}

// Windows of this process the window server has on screen at the normal
// level (what Mission Control, Cmd-` and the Dock see).
NSArray<NSNumber*>* OnScreenAppWindows() {
  NSMutableArray* out = [NSMutableArray array];
  CFArrayRef info = CGWindowListCopyWindowInfo(
      kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
  for (NSDictionary* d in (__bridge NSArray*)info) {
    if ([d[(id)kCGWindowOwnerPID] intValue] == getpid() &&
        [d[(id)kCGWindowLayer] intValue] == 0) {
      [out addObject:d[(id)kCGWindowNumber]];
    }
  }
  if (info) {
    CFRelease(info);
  }
  return out;
}

content::Visibility ActiveVisibility(BrowserWindowInterface* b) {
  content::WebContents* wc = b ? b->GetTabStripModel()->GetActiveWebContents() : nullptr;
  return wc ? wc->GetVisibility() : content::Visibility::HIDDEN;
}

NSString* VisName(content::Visibility v) {
  switch (v) {
    case content::Visibility::VISIBLE:
      return @"visible";
    case content::Visibility::OCCLUDED:
      return @"occluded";
    case content::Visibility::HIDDEN:
      return @"hidden";
  }
  return @"?";
}

// Whether the widget draws: Chromium hides its root layer and suspends the
// compositor while its window is hidden.
bool CompositorVisible(BrowserWindowInterface* b) {
  BrowserView* view = BrowserView::GetBrowserViewForBrowser(b);
  views::Widget* widget = view ? view->GetWidget() : nullptr;
  ui::Compositor* compositor = widget ? widget->GetCompositor() : nullptr;
  return compositor && compositor->IsVisible() && widget->GetLayer() &&
         widget->GetLayer()->visible();
}

// `--xenon-selftest=helium-ui`: is any stock Helium / Chromium chrome that Xenon
// replaces (tab strip, toolbar, bookmark bar, side panels, ...) still drawn?
// Walks every Space's BrowserView (two levels) and prints one XENON-HELIUMUI
// line per view. Allowed to draw: the contents view (multi_contents_view, the
// page), the infobar container (XenonBrowserViewLayout lays it out along the
// page bottom on purpose) and the window scrim (modal-dialog dimming, kept by
// the layout). Anything else drawn with non-empty bounds inside the window
// FAILS.
void HeliumUIWalk(Env& e, NSString* tag) {
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  NSMutableArray* members = [NSMutableArray array];
  for (NSValue* v in host.memberWindows) {
    [members addObject:v];
  }
  int index = 0;
  for (NSValue* mv in members) {
    auto* w = static_cast<XenonWindow*>(mv.pointerValue);
    BrowserView* bv = BrowserView::GetBrowserViewForBrowser(w->browser());
    if (!bv) {
      continue;
    }
    const bool shown = w == host.shownWindow;
    const bool comp = CompositorVisible(w->browser());
    NSLog(@"XENON-HELIUMUI %@ space#%d shown=%d widget-compositor-visible=%d", tag, index, shown, comp);
    const gfx::Rect window_rect = bv->GetBoundsInScreen();
    std::set<views::View*> allowed;
    allowed.insert(bv->multi_contents_view());
    allowed.insert(bv->infobar_container());
    std::vector<std::pair<std::string, views::View*>> list;
    std::function<void(views::View*, int)> walk = [&](views::View* parent, int depth) {
      for (views::View* child : parent->children()) {
        list.push_back({std::string(depth == 1 ? "" : "  ") + std::string(child->GetClassName()), child});
        if (depth < 2 && !allowed.count(child)) {
          walk(child, depth + 1);
        }
      }
    };
    walk(bv, 1);
    auto named = [&](views::View* v) -> std::string {
      if (v == static_cast<views::View*>(bv->top_container())) return " [top_container]";
      if (v == static_cast<views::View*>(bv->toolbar())) return " [toolbar]";
      if (v == static_cast<views::View*>(bv->bookmark_bar())) return " [bookmark_bar]";
      if (v == bv->infobar_container()) return " [infobar_container]";
      if (v == bv->multi_contents_view()) return " [contents]";
      return "";
    };
    int bad = 0;
    for (auto& [name, v] : list) {
      const gfx::Rect r = v->GetBoundsInScreen();
      const bool layer = v->layer() ? v->layer()->visible() : false;
      const bool in_window = r.Intersects(window_rect);
      bool ok_view = false;
      for (views::View* a = v; a; a = a->parent()) {
        ok_view |= allowed.count(a) > 0;
      }
      ok_view |= std::string(v->GetClassName()).find("WindowScrim") != std::string::npos;
      const bool stock_drawn = !ok_view && v->IsDrawn() && !r.IsEmpty() && in_window && comp;
      bad += stock_drawn ? 1 : 0;
      NSLog(@"XENON-HELIUMUI %@ space#%d %s%s visible=%d drawn=%d bounds=%s%s layer=%d in-window=%d%s",
            tag, index, name.c_str(), named(v).c_str(), v->GetVisible(), v->IsDrawn(),
            r.ToString().c_str(), r.IsEmpty() ? "(empty)" : "", layer, in_window,
            ok_view ? " allowed" : (stock_drawn ? " STOCK-DRAWN" : ""));
    }
    Check(bad == 0, [NSString stringWithFormat:@"helium-ui: %@ space#%d: no stock chrome view drawn "
                                               @"(%d drawn)", tag, index, bad]);
    ++index;
  }
  Check(index > 0, [NSString stringWithFormat:@"helium-ui: %@: walked %d Space(s)", tag, index]);
}

void RunHeliumUI() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: stock Helium chrome not drawn");
  ResetXenon(e);
  const std::string base = PageBase();
  Check(!base.empty(), @"helium-ui: page base given");
  if (!base.empty()) {
    OpenURLTab(e, [base::SysUTF8ToNSString(base) stringByAppendingString:@"xn-red.html"],
               "xn-red.html");
  }
  Spin(0.5);
  HeliumUIWalk(e, @"1-space-with-page");
  XNWindowHost* group = [XNWindowHost hostOfModel:e.model];
  [e.model addSpaceNamed:@"HU2" emoji:@"2"];
  WaitFor(^{ return group.memberWindows.count >= 2 && !group.swapping; }, 25);
  Spin(0.8);
  FollowShownWindow(e);
  HeliumUIWalk(e, @"2-spaces");
  [e.model addNewTabWithURL:@"about:blank"];
  Spin(0.5);
  HeliumUIWalk(e, @"2-spaces-new-tab");
  ResetXenon(e);
}

void CheckOnlyShownVisible(Env& e, NSString* label) {
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  NSWindow* hw = host.hostWindow;
  int shownViews = 0;
  int visibleProxies = 0;
  bool shownOK = false;
  for (NSValue* v in host.memberWindows) {
    auto* w = static_cast<XenonWindow*>(v.pointerValue);
    NSWindow* own = OwnNSWindow(w->browser());
    NSView* content = xenon::SharedWindowContentOf(own);
    // The shown Space's proxy reports the window's visibility (by design).
    visibleProxies += own.visible && w != host.shownWindow ? 1 : 0;
    const bool viewsShown = content && content.window == hw && !content.hiddenOrHasHiddenAncestor;
    shownViews += viewsShown ? 1 : 0;
    shownOK |= w == host.shownWindow && viewsShown;
  }
  NSArray* onScreen = OnScreenAppWindows();
  Check(hw && onScreen.count == 1 && [onScreen.firstObject integerValue] == hw.windowNumber &&
            shownViews == 1 && shownOK && visibleProxies == 0 && ShownWindows().size() == 1 &&
            e.c.window == hw && WindowOnTestDisplay(hw) && OneShell(host),
        [NSString stringWithFormat:@"%@: one native window on screen (the host, on the test "
                                   @"display), only the shown Space's views visible in it "
                                   @"(%lu on screen, %d shown, %d proxies visible)",
                                   label, (unsigned long)onScreen.count, shownViews, visibleProxies]);
}

// The window has one view set: one sidebar and one toolbar strip, the shell's,
// bound to the shown Space's engine.
bool OneShell(XNWindowHost* host) {
  NSView* root = host.hostWindow.contentView;
  XNBrowserWindowController* shell = host.shell;
  NSArray* sidebars = ViewsOfClass(root, XNSidebarView.class);
  // A Space slide's stand-in controls (contents only, on the strip's glass)
  // are not a second strip.
  NSArray* strips = [ViewsOfClass(root, XNToolbarBubbleView.class)
      filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id v, NSDictionary*) {
        return ![(XNToolbarBubbleView*)v isContentsOnly];
      }]];
  const bool ok = shell && sidebars.count == 1 && sidebars.firstObject == shell.sidebar &&
                  strips.count == 1 && strips.firstObject == shell.toolbar &&
                  host.shownWindow && shell.model == host.shownWindow->model() &&
                  shell.shellState.spaceID == host.shownSpaceID;
  if (!ok) {
    Note([NSString stringWithFormat:@"one shell? %lu sidebars, %lu strips, bound %ld, shown %ld",
                                    (unsigned long)sidebars.count, (unsigned long)strips.count,
                                    (long)shell.shellState.spaceID, (long)host.shownSpaceID]);
  }
  return ok;
}

// Only |shown|'s page is visible in the one window, under the one shell; its
// page draws, the others' do not.
void CheckSharedShown(XNWindowHost* host, BrowserWindowInterface* shown,
                      std::vector<BrowserWindowInterface*> hidden, NSString* label) {
  NSWindow* hw = host.hostWindow;
  NSArray* onScreen = OnScreenAppWindows();
  Check(onScreen.count == 1 && [onScreen.firstObject integerValue] == hw.windowNumber,
        [NSString stringWithFormat:@"%@: one native window on screen, the host (%@ vs %ld)", label,
                                   onScreen, (long)hw.windowNumber]);
  NSView* sc = xenon::SharedWindowContentOf(OwnNSWindow(shown));
  XenonWindow* sx = XenonWindow::FromBrowser(shown);
  bool hiddenOK = true;
  bool hiddenPages = true;
  bool hiddenCompositors = true;
  bool hiddenInactive = true;
  NSMutableArray* pages = [NSMutableArray array];
  for (BrowserWindowInterface* b : hidden) {
    NSView* hc = xenon::SharedWindowContentOf(OwnNSWindow(b));
    hiddenOK &= hc.window == hw && hc.hiddenOrHasHiddenAncestor;
    hiddenPages &= ActiveVisibility(b) != content::Visibility::VISIBLE;
    hiddenCompositors &= !CompositorVisible(b);
    hiddenInactive &= !b->GetWindow()->IsActive() && !b->GetWindow()->IsVisible();
    [pages addObject:VisName(ActiveVisibility(b))];
  }
  Check(sc.window == hw && !sc.hiddenOrHasHiddenAncestor && hiddenOK,
        [NSString stringWithFormat:@"%@: every Space's content view is in the host; only the shown "
                                   @"one is visible", label]);
  Check(sx && sx->controller() == host.shell && OneShell(host),
        [NSString stringWithFormat:@"%@: one Xenon view set in the window, bound to the shown "
                                   @"Space", label]);
  {
    // Clicks reach the shown Space's chrome and page, never a hidden Space's
    // views above them.
    XNBrowserWindowController* sc2 = sx->controller();
    NSView* sideHit = [FrameView(hw) hitTest:CenterInWindow(sc2.sidebar)];
    NSRect hole = RectInWindow(sc2.webContentsContainer.superview);
    NSView* pageHit = [FrameView(hw) hitTest:NSMakePoint(NSMidX(hole), NSMidY(hole))];
    Check([sideHit isDescendantOf:sc2.sidebar] && (!pageHit || [pageHit isDescendantOf:sc] ||
                                                   [pageHit isDescendantOf:sc2.sidebar.superview]),
          [NSString stringWithFormat:@"%@: clicks hit the shown Space's sidebar (%@) and page (%@)",
                                     label, sideHit.className, pageHit.className]);
  }
  Check(ActiveVisibility(shown) == content::Visibility::VISIBLE && hiddenPages,
        [NSString stringWithFormat:@"%@: shown page %@, hidden pages %@", label,
                                   VisName(ActiveVisibility(shown)), pages]);
  Check(CompositorVisible(shown) && hiddenCompositors,
        [NSString stringWithFormat:@"%@: only the shown Space's compositor draws", label]);
  Check(shown->GetWindow()->IsVisible() && hiddenInactive,
        [NSString stringWithFormat:@"%@: only the shown Space's Browser window is visible; hidden "
                                   @"ones are neither visible nor active", label]);
  BrowserWindowInterface* last = GetLastActiveBrowserWindowInterfaceWithAnyProfile();
  Check(last == shown,
        [NSString stringWithFormat:@"%@: the shown Space's Browser is the last active one (%s)", label,
                                   last == shown ? "shown" : last ? "another" : "none"]);
}

// The hidden members' own NSWindows never show up anywhere.
void CheckProxiesInvisible(XNWindowHost* host, NSString* label) {
  NSWindow* hw = host.hostWindow;
  NSMutableArray<NSWindow*>* proxies = [NSMutableArray array];
  for (NSValue* v in host.memberWindows) {
    if (NSWindow* own = OwnNSWindow(static_cast<XenonWindow*>(v.pointerValue)->browser())) {
      [proxies addObject:own];
    }
  }
  bool flags = proxies.count > 0;
  NSMutableArray* why = [NSMutableArray array];
  for (NSWindow* p : proxies) {
    const bool proxy = xenon::SharedWindowIsProxy(p) && xenon::SharedWindowHostOf(p) == hw;
    // The shown Space's proxy reports the window's visibility to Chromium
    // (by design); it is never on screen itself (window server, below).
    const bool shownProxy = host.shownWindow && OwnNSWindow(host.shownWindow->browser()) == p;
    const bool ok = proxy && (shownProxy || !p.visible) && p.excludedFromWindowsMenu &&
                    p.sharingType == NSWindowSharingNone && !p.restorable &&
                    !p.accessibilityElement && !p.canBecomeKeyWindow;
    if (!ok) {
      [why addObject:[NSString stringWithFormat:@"proxy %d visible %d excluded %d sharing %lu "
                                                @"restorable %d ax %d canKey %d",
                                                proxy, p.visible, p.excludedFromWindowsMenu,
                                                (unsigned long)p.sharingType, p.restorable,
                                                p.accessibilityElement, p.canBecomeKeyWindow]];
    }
    flags &= ok;
  }
  Check(flags, [NSString stringWithFormat:@"%@: every Space's own NSWindow is a hidden proxy "
                                          @"(not visible, not in the Window menu, not shareable, "
                                          @"not restorable, not an accessibility element) %@",
                                          label, why]);
  // Cmd-` cycles windows that can become key and are on screen.
  bool cycle = hw.canBecomeKeyWindow;
  for (NSWindow* p : proxies) {
    cycle &= !p.canBecomeKeyWindow && !p.canBecomeMainWindow;
  }
  Check(cycle, [NSString stringWithFormat:@"%@: Cmd-` can only reach the window (no proxy can become "
                                          @"key or main)", label]);
  bool menus = true;
  for (NSMenu* menu in @[ NSApp.windowsMenu ?: [[NSMenu alloc] init],
                          [NSApp.delegate respondsToSelector:@selector(applicationDockMenu:)]
                              ? ([(id<NSApplicationDelegate>)NSApp.delegate applicationDockMenu:NSApp]
                                     ?: [[NSMenu alloc] init])
                              : [[NSMenu alloc] init] ]) {
    for (NSMenuItem* item in menu.itemArray) {
      for (NSWindow* p : proxies) {
        menus &= item.target != p && item.representedObject != p &&
                 ![item.title isEqualToString:@"Untitled"];
      }
    }
  }
  Check(menus, [NSString stringWithFormat:@"%@: no proxy in the Window menu or the Dock menu", label]);
  NSArray* axWindows = NSApp.accessibilityWindows ?: @[];
  bool ax = true;
  for (NSWindow* p : proxies) {
    ax &= ![axWindows containsObject:p];
  }
  Check(ax, [NSString stringWithFormat:@"%@: no proxy in the app's accessibility window list "
                                       @"(%lu windows)", label, (unsigned long)axWindows.count]);
  bool server = true;
  CFArrayRef info = CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID);
  for (NSDictionary* d in (__bridge NSArray*)info) {
    for (NSWindow* p : proxies) {
      if ([d[(id)kCGWindowNumber] integerValue] == p.windowNumber) {
        server &= ![d[(id)kCGWindowIsOnscreen] boolValue];
      }
    }
  }
  if (info) {
    CFRelease(info);
  }
  Check(server, [NSString stringWithFormat:@"%@: the window server has no proxy on screen (Mission "
                                           @"Control, screen sharing, capture)", label]);
}

// The shell is the one controller in the window's responder chain
// (nil-targeted Xenon menu actions), and the window stands for the shown
// Space's Browser (Chromium's menus and their validation).
void CheckMenuRouting(XNWindowHost* host, BrowserWindowInterface* shown, NSString* label) {
  NSWindow* hw = host.hostWindow;
  XenonWindow* sx = XenonWindow::FromBrowser(shown);
  int controllers = 0;
  bool shownInChain = false;
  for (NSResponder* r = hw.nextResponder; r; r = r.nextResponder) {
    if ([r isKindOfClass:XNBrowserWindowController.class]) {
      ++controllers;
      shownInChain |= r == sx->controller();
    }
  }
  Check(controllers == 1 && shownInChain && host.shell.model == sx->model(),
        [NSString stringWithFormat:@"%@: the shell, bound to the shown Space, is the one "
                                   @"controller in the window's responder chain (%d)", label,
                                   controllers]);
  BrowserWindowInterface* found =
      GlobalBrowserCollection::GetInstance()->FindBrowserWithWindow(gfx::NativeWindow(hw));
  Check(found == shown,
        [NSString stringWithFormat:@"%@: FindBrowserWithWindow(window) is the shown Space's Browser",
                                   label]);
  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"New Tab"
                                                action:@selector(commandDispatch:)
                                         keyEquivalent:@""];
  item.tag = IDC_NEW_TAB;
  Check([hw validateUserInterfaceItem:item],
        [NSString stringWithFormat:@"%@: the window validates Chromium's menu items for the shown "
                                   @"Space", label]);
}

// A permission prompt and an alert in the shown Space anchor to the window.
void CheckSharedPrompts(Env& e, XNWindowHost* host, NSString* label) {
  NSWindow* hw = host.hostWindow;
  XNBrowserWindowController* c = e.c;
  TabStripModel* strip = e.strip;
  ResetPermissions(e.b->GetProfile());
  Check(GetLastActiveBrowserWindowInterfaceWithAnyProfile() == e.b,
        [NSString stringWithFormat:@"%@: the shown Space's Browser is the last active one", label]);
  [e.model addNewTabWithURL:PermissionPageURL()];
  WaitFor(^{ return ActiveTitle(strip) == "perm" && ActiveDoneLoading(strip); }, 10);
  Spin(0.3);
  content::WebContents* page = strip->GetActiveWebContents();
  RunJS(page, @"geo()", false);
  bool prompt = WaitFor(^{ return c.permissionPromptView != nil; }, 6);
  XNPermissionPromptView* view = c.permissionPromptView;
  Check(prompt && view.window == hw && !view.hiddenOrHasHiddenAncestor &&
            NSContainsRect(hw.contentView.bounds, RectInWindow(view)) && c == host.shell &&
            [view isDescendantOf:c.chromeRootView] && c.model == e.model,
        [NSString stringWithFormat:@"%@: a permission prompt shows in the window, in the shell "
                                   @"bound to the shown Space", label]);
  if (view) {
    [view.blockButton performClick:nil];
    WaitFor(^{ return c.permissionPromptView == nil; }, 4);
  }
  javascript_dialogs::TabModalDialogManager* manager =
      javascript_dialogs::TabModalDialogManager::FromWebContents(page);
  NSSet* before = [NSSet setWithArray:NSApp.windows];
  RunJS(page, @"setTimeout(()=>{alert('xenon shared alert')},0)", false);
  bool shown = manager && WaitFor(^{ return manager->IsShowingDialogForTesting(); }, 6);
  Spin(0.5);
  NSArray<NSWindow*>* fresh = NewWindows(before);
  bool anchored = fresh.count > 0;
  for (NSWindow* w in fresh) {
    anchored = anchored && w.parentWindow == hw && NSContainsRect(hw.frame, w.frame);
  }
  Check(shown && anchored,
        [NSString stringWithFormat:@"%@: an alert dialog is a child of the window, inside its "
                                   @"frame (manager %d, showing %d, %lu new window(s))", label,
                                   manager != nullptr, shown, (unsigned long)fresh.count]);
  if (shown) {
    manager->HandleJavaScriptDialog(page, true, nullptr);
    Spin(0.4);
  }
}

// Switches to Space |name| through the sidebar while sampling the window at
// every run-loop turn (each one is a possible CoreAnimation commit): exactly
// one Space's views are visible at every sample (never none: no blank frame,
// never two, except exactly two during the short crossfade), and the incoming Space's views first appear with its page
// having a frame of its own (no white / empty page).
void CheckSwitchFrames(Env& e, XNWindowHost* host, NSString* name, NSString* label) {
  NSWindow* hw = host.hostWindow;
  __block int samples = 0;
  __block int bad = 0;
  __block bool incomingSeen = false;
  __block bool incomingReady = false;
  XNStoredSpace* target = RegisteredSpaceNamed(name);
  CFRunLoopObserverRef observer = CFRunLoopObserverCreateWithHandler(
      kCFAllocatorDefault, kCFRunLoopBeforeWaiting, true, 0,
      ^(CFRunLoopObserverRef, CFRunLoopActivity) {
        int visible = 0;
        for (NSValue* v in host.memberWindows) {
          auto* w = static_cast<XenonWindow*>(v.pointerValue);
          NSView* content = xenon::SharedWindowContentOf(OwnNSWindow(w->browser()));
          if (content.window == hw && !content.hidden) {
            ++visible;
            if (target && w->model().spaceID == target.identifier && !incomingSeen) {
              incomingSeen = true;
              content::WebContents* wc = w->browser()->GetTabStripModel()->GetActiveWebContents();
              content::RenderWidgetHostView* rwhv = wc ? wc->GetRenderWidgetHostView() : nullptr;
              incomingReady = !w->model().activeTab || (rwhv && rwhv->IsSurfaceAvailableForCopy());
            }
          }
        }
        ++samples;
        // During the crossfade or the live slide both Spaces' views are
        // visible (never fewer).
        bad += (host.fading || host.liveSliding) ? visible != 2 : visible != 1;
      });
  CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
  const bool ok = SwitchToSpace(e, name);
  CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
  CFRelease(observer);
  Check(ok && samples > 0 && bad == 0 && incomingSeen && incomingReady && host.lastSwapPageReady,
        [NSString stringWithFormat:@"%@: no blank or doubled frame during the switch (%d samples, "
                                   @"%d bad), the incoming page had its own frame when shown "
                                   @"(%d / %d), waited %.0f ms", label, samples, bad, incomingReady,
                                   host.lastSwapPageReady, host.lastSwapWait * 1000]);
}

// Adds Space |name| and waits for the window to show it; returns its Browser.
BrowserWindowInterface* AddSharedSpace(Env& e, XNWindowHost* host, NSString* name) {
  XNChromiumBrowserModel* before = e.model;
  [e.model addSpaceNamed:name emoji:@"🧪"];
  XNStoredSpace* space = RegisteredSpaceNamed(name);
  Spin(0.05);
  // While its Browser is made, the shell stays on the previous Space's own
  // engine: nothing stands in for the new one. Once that engine is ready the
  // shell binds to it, ahead of the page (shownSpaceID waits for its frame).
  Check(host.shownSpaceID == space.identifier ||
            (host.shell.model == before && before.store.space.identifier == before.spaceID) ||
            ([host isSpaceReady:space.identifier] &&
             host.shell.model == [host modelForSpace:space.identifier]),
        [NSString stringWithFormat:@"shared: New Space %@: the shell waits on its own engine "
                                   @"(shown %ld, new %ld, shell on previous model %d, previous "
                                   @"store space %ld / spaceID %ld)",
                                   name, (long)host.shownSpaceID, (long)space.identifier,
                                   (int)(host.shell.model == before),
                                   (long)before.store.space.identifier, (long)before.spaceID]);
  bool switched = WaitFor(^{
    return space && host.shownSpaceID == space.identifier && !host.swapping;
  }, 25);
  Spin(0.8);
  FollowShownWindow(e);
  Check(switched && host.shell.model == e.model && e.model.spaceID == space.identifier &&
            StoresHoldOneSpaceEach(host),
        [NSString stringWithFormat:@"shared: New Space %@ is shown, bound to its own engine", name]);
  return switched ? e.b : nullptr;
}

// The value |key| has in the Xenon Shell State file: 1 / 0, -1 when absent.
int ShellStateFileValue(NSString* key) {
  base::ScopedAllowBlockingForTesting allow;
  NSURL* url = XNShellState.fileURL;
  NSData* data = url ? [NSData dataWithContentsOfURL:url] : nil;
  NSDictionary* dict = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  id value = [dict isKindOfClass:NSDictionary.class] ? dict[key] : nil;
  return [value isKindOfClass:NSNumber.class] ? [value intValue] : -1;
}

// |host|'s one shell shows the sidebar |docked|.
bool ShellDocked(XNWindowHost* host, bool docked) {
  return OneShell(host) && (bool)host.shell.sidebarVisible == docked;
}

// The sidebar's docked state is one window-level fact (XNShellState): the
// header button hides it, a Space switch or a swipe landing never brings it
// back, and the next launch starts that way (shell-1, then shell-2 in the
// same profile). shell-migrate: a Local State from before the shell state
// file moves into it once.
void RunShellState(int part) {
  GapIfDisplayAsleep asleepGap;
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  PrefService* local = g_browser_process->local_state();
  if (part == 0) {
    Note(@"scenario: shell-migrate (Local State sidebar settings move to Xenon Shell State)");
    Check(ShellStateFileValue(@"sidebar_visible") == 0,
          @"shell-migrate: the file holds the old hidden sidebar");
    Check(!local->GetUserPrefValue(xenon::xprefs::kSidebarVisible),
          @"shell-migrate: the Local State key is gone");
    Check(!e.c.sidebarVisible, @"shell-migrate: the window starts hidden");
    return;
  }
  if (part == 2) {
    Note(@"scenario: shell-2 (relaunch keeps the hidden sidebar)");
    Check(!e.c.sidebarVisible && !e.c.shellState.sidebarVisible &&
              ShellStateFileValue(@"sidebar_visible") == 0,
          @"shell-2: the window starts with the sidebar hidden");
    WaitFor(^{ return host.memberWindows.count >= 2; }, 20);
    Check(host.memberWindows.count >= 2 && ShellDocked(host, false),
          @"shell-2: the window's one shell starts hidden");
    [e.c toggleSidebar:nil];
    Spin(0.6);
    Check(ShellDocked(host, true) && ShellStateFileValue(@"sidebar_visible") == 1,
          @"shell-2: shown again, saved");
    Check(NSWidth(RectInWindow(e.c.sidebar)) == 270 && XNShellState.sidebarWidth == 270,
          @"shell-2: the width survives switching Spaces and relaunching");
    return;
  }
  Note(@"scenario: shell-1 (hide, switch, swipe: the sidebar stays hidden)");
  ResetXenon(e);
  [e.model renameSpace:e.model.store.space to:@"Home"];
  BrowserWindowInterface* homeB = e.b;
  BrowserWindowInterface* isoB = AddSharedSpace(e, host, @"Iso");
  Check(isoB && WindowOnTestDisplay(host.hostWindow), @"shell-1: two Spaces in one window");
  if (!isoB) {
    return;
  }
  const NSInteger homeID = RegisteredSpaceNamed(@"Home").identifier;
  const NSInteger isoID = RegisteredSpaceNamed(@"Iso").identifier;
  Check(XenonWindow::FromBrowser(homeB)->controller() == host.shell && e.c == host.shell &&
            ShellDocked(host, true),
        @"shell-1: one shell for both Spaces, docked");

  OpenPage(e, @"UnderSidebar", @"white");
  RunJS(e.strip->GetActiveWebContents(),
        @"for (const type of ['pointerdown','pointerup','click']) "
        @"window.addEventListener(type, () => document.title = 'Leaked');"
        @"document.title = 'Ready';", false);
  Check(WaitFor(^{ return ActiveTitle(e.strip) == "Ready"; }, 5),
        @"shell-1: page is listening for clicks");
  NSRect pageBefore = PageRect(e.c.window);
  XNShellState.sidebarWidth = 296;
  Spin(0.4);
  Check(NSWidth(RectInWindow(e.c.sidebar)) == 296 && ShellStateFileValue(@"sidebar_width") == 296 &&
            NSMinX(PageRect(e.c.window)) == NSMinX(pageBefore) + 296 - kXNSidebarWidth,
        @"shell-1: wider sidebar updates the Chromium page inset and saved width");
  for (NSPoint gap : {NSMakePoint(106, NSMaxY(RectInWindow(e.c.sidebar)) - 20),
                      NSMakePoint(140, NSMinY(RectInWindow(e.c.sidebar)) + 100)}) {
    NSView* cv = e.c.window.contentView;
    NSView* hit = [cv hitTest:[cv.superview convertPoint:gap fromView:nil]];
    Check(hit == e.c.sidebar && [e.c sidebarOwnsPointerAtWindowPoint:gap],
          [NSString stringWithFormat:@"shell-1: blank area targets the sidebar (%@)", hit.className]);
  }

  // Dragging the sidebar's trailing edge, with window-routed events.
  {
    NSView* handle = e.c.sidebarResizeHandle;
    NSWindow* w = e.c.window;
    NSView* cv = w.contentView;
    const NSPoint start = CenterInWindow(handle);
    NSView* hit = [cv hitTest:[cv.superview convertPoint:start fromView:nil]];
    Check(!handle.hidden && [FrameView(w) hitTest:start] == handle &&
              (hit == e.c.pointerShield || hit == handle),
          [NSString stringWithFormat:@"shell-1: the resize handle owns the gap (%@)", hit.className]);
    auto send = [&](NSEventType type, CGFloat dx) {
      [w sendEvent:MouseEvent(w, type, NSMakePoint(start.x + dx, start.y))];
      Spin(0.1);
    };
    auto drag = [&](CGFloat dx, NSInteger expected) {
      send(NSEventTypeLeftMouseDragged, dx);
      Check(NSWidth(RectInWindow(e.c.sidebar)) == expected &&
                NSMinX(PageRect(w)) == NSMinX(pageBefore) + expected - kXNSidebarWidth,
            [NSString stringWithFormat:@"shell-1: drag to %ld, page follows (%.0f)", (long)expected,
                                       NSWidth(RectInWindow(e.c.sidebar))]);
    };
    send(NSEventTypeLeftMouseDown, 0);  // At 296.
    drag(-500, 180);
    drag(500, 344);
    drag(-56, 248);  // 240: snaps from below.
    drag(-40, 248);  // 256: snaps from above.
    drag(-26, 270);
    Check(ShellStateFileValue(@"sidebar_width") == 296,
          @"shell-1: nothing written during the drag");
    send(NSEventTypeLeftMouseUp, -26);
    Check(ShellStateFileValue(@"sidebar_width") == 270, @"shell-1: saved at mouse up");
  }

  // The header button (the sidebar's toggle).
  NSControl* button = (NSControl*)e.c.sidebar.toggleButton;
  [NSApp sendAction:button.action to:button.target from:button];
  Spin(0.6);
  Check(!e.c.sidebarVisible && ShellDocked(host, false) &&
            ShellStateFileValue(@"sidebar_visible") == 0 &&
            !local->GetUserPrefValue(xenon::xprefs::kSidebarVisible),
        @"shell-1: the header button hides it, saved in the shell state file only");

  Check(e.c.sidebarResizeHandle.hidden, @"shell-1: hidden sidebar, no resize handle");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(2, 300);
  [e.c updatePeekFromPointer];
  Spin(0.5);
  NSRect peek = RectInWindow(e.c.sidebar);
  NSPoint bottom = NSMakePoint(NSMidX(peek), NSMinY(peek) + 100);
  Check(e.c.sidebarPeeking && NSPointInRect(bottom, PageRect(e.c.window)),
        @"shell-1: blank sidebar overlaps the live page");
  {
    NSView* handle = e.c.sidebarResizeHandle;
    NSWindow* w = e.c.window;
    NSView* cv = w.contentView;
    const NSPoint start = CenterInWindow(handle);
    NSView* hit = [cv hitTest:[cv.superview convertPoint:start fromView:nil]];
    const NSRect page = PageRect(w);
    Check(!handle.hidden && [FrameView(w) hitTest:start] == handle &&
              (hit == e.c.pointerShield || hit == handle),
          [NSString stringWithFormat:@"shell-1: peeking, the handle owns the edge (%@)", hit.className]);
    auto send = [&](NSEventType type, CGFloat dx) {
      XNBoxView.testPointerLocationInWindow = NSMakePoint(start.x + dx, start.y);
      [w sendEvent:MouseEvent(w, type, NSMakePoint(start.x + dx, start.y))];
      Spin(0.2);
    };
    send(NSEventTypeLeftMouseDown, 0);  // At 270.
    send(NSEventTypeLeftMouseDragged, 50);
    Check(e.c.sidebarPeeking && NSWidth(RectInWindow(e.c.sidebar)) == 320 &&
              NSEqualRects(PageRect(w), page),
          @"shell-1: a peek resizes by its edge, the page stays");
    send(NSEventTypeLeftMouseDragged, 0);
    send(NSEventTypeLeftMouseUp, 0);
    Check(e.c.sidebarPeeking && XNShellState.sidebarWidth == 270 && ActiveTitle(e.strip) == "Ready",
          @"shell-1: dragged back, the page saw nothing");
  }
  DirectClick(e.c, NSMakePoint(NSMinX(peek) + 102, NSMaxY(peek) - 20));
  DirectClick(e.c, bottom);
  Spin(0.3);
  Check(ActiveTitle(e.strip) == "Ready" && e.c.sidebarPeeking,
        @"shell-1: header and empty tab-list clicks stay off the page");
  XNBoxView.testPointerLocationInWindow = NSMakePoint(700, 300);
  [e.c updatePeekFromPointer];
  Spin(0.5);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  DirectClick(e.c, bottom);
  Check(WaitFor(^{ return ActiveTitle(e.strip) == "Leaked"; }, 3),
        @"shell-1: the same click reaches the page once the sidebar is hidden");

  Check(SwitchToSpace(e, @"Home") && e.b == homeB, @"shell-1: switch to Home");
  Check(!e.c.sidebarVisible && !e.c.sidebarPeeking && ShellDocked(host, false),
        @"shell-1: after a switch the sidebar stays hidden, one sidebar and one strip");
  {
    // The top bar's controls cross-fade WITH the slide: Iso's fade in over
    // Home's by the slide's progress (the glass only blends its colours), a
    // cancel puts Home's back, a landing ends on the real strip, opaque.
    XNSidebarView* sb = e.c.sidebar;
    XNToolbarBubbleView* strip = e.c.toolbar;
    id<XNBrowserModelProtocol> isoModel = XenonWindow::FromBrowser(isoB)->model();
    [sb testSwipeToRaw:-100000];
    Spin(0.05);
    const CGFloat pitch = fabs(sb.spaceSwipeOffset);
    [sb testSwipeToRaw:0];
    [sb testReleaseSwipe];
    Spin(0.6);
    Check(pitch > 50 && !e.c.toolbarBlendContents && strip.contentsAlpha == 1,
          [NSString stringWithFormat:@"shell-1: at rest no top-bar blend (pitch %.0f)", pitch]);
    int off = 0, samples = 0;
    NSMutableString* seen = [NSMutableString string];
    for (CGFloat f : {0.3, 0.6}) {
      [sb testSwipeToRaw:-pitch * f];
      Spin(0.05);
      const CGFloat p = e.c.shellState.swipeProgress;
      XNToolbarBubbleView* ghost = e.c.toolbarBlendContents;
      const bool ok = ghost && ghost.contentsOnly && ghost.model == isoModel &&
                      ghost.superview && [ghost isDescendantOf:strip] &&
                      fabs(ghost.alphaValue - p) < 0.02 &&
                      fabs(strip.contentsAlpha - (1 - p)) < 0.02 && strip.alphaValue == 1 &&
                      strip.glassView.alphaValue == 1 && fabs(p - f) < 0.1;
      [seen appendFormat:@" p %.2f: Iso %.2f Home %.2f;", p, ghost.alphaValue,
                         strip.contentsAlpha];
      off += ok ? 0 : 1;
      ++samples;
    }
    Check(samples == 2 && off == 0,
          [NSString stringWithFormat:@"shell-1: mid-swipe the top bar's controls blend with the "
                                     @"slide: Iso's = p, Home's = 1 - p, glass opaque (%@)", seen]);
    [sb testSwipeToRaw:0];
    [sb testReleaseSwipe];
    Spin(0.6);
    Check(!e.c.toolbarBlendContents && strip.contentsAlpha == 1 && e.c.model != isoModel &&
              host.shownSpaceID == homeID,
          @"shell-1: a cancelled swipe puts Home's top bar back, opaque, no stand-in left");
    [sb testSwipeToRaw:-pitch * 0.6];
    Spin(0.05);
    [sb testReleaseSwipe];
    bool landed = WaitFor(^{
      return !host.liveSliding && !host.swapping && host.shownSpaceID == isoID;
    }, 5);
    Check(landed && !e.c.toolbarBlendContents && strip.contentsAlpha == 1 &&
              e.c.model == isoModel && strip.model == isoModel && OneShell(host),
          @"shell-1: a landed swipe ends on the real top bar bound to Iso, opaque, no stand-in");
    Spin(0.3);
    FollowShownWindow(e);
    Check(SwitchToSpace(e, @"Home") && !e.c.toolbarBlendContents && e.c.toolbar.contentsAlpha == 1,
          @"shell-1: a click switch back to Home ends on the real top bar too");
  }

  // Swipes that land: Home to Iso, then back.
  for (NSInteger target : {isoID, homeID}) {
    XNSidebarView* sb = e.c.sidebar;
    [sb testSwipeToRaw:target == isoID ? -120 : 120];
    Spin(0.05);
    [sb testReleaseSwipe];
    const bool landed = WaitFor(^{
      return !host.liveSliding && !host.swapping && host.shownSpaceID == target;
    }, 5);
    Spin(0.3);
    FollowShownWindow(e);
    Check(landed && !e.c.sidebarVisible && !e.c.sidebarPeeking && ShellDocked(host, false),
          [NSString stringWithFormat:@"shell-1: a swipe landing on %@ keeps it hidden, one "
                                     @"sidebar and one strip",
                                     target == isoID ? @"Iso" : @"Home"]);
  }

  // A peek is window state too: it carries over a switch, then ends.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(3, 300);
  [e.c updatePeekFromPointer];
  Spin(0.4);
  Check(e.c.sidebarPeeking, @"shell-1: hovering the left edge peeks");
  Check(SwitchToSpace(e, @"Iso") && e.c.sidebarPeeking && !e.c.sidebarVisible,
        @"shell-1: the peek carries over a switch, still not docked");
  // Over the page, not off the window: leaving through the left edge keeps a peek open.
  XNBoxView.testPointerLocationInWindow = NSMakePoint(900, 300);
  WaitFor(^{ return !e.c.sidebarPeeking; }, 3);
  XNBoxView.testPointerLocationInWindow = NSMakePoint(NAN, NAN);
  Check(!e.c.sidebarPeeking && ShellDocked(host, false) &&
            ShellStateFileValue(@"sidebar_visible") == 0,
        @"shell-1: the peek ends, the sidebar stays hidden for the relaunch");
  [e.state flush];
}

void RunShared() {
  // On-screen window lists and renderer visibility need an awake display.
  GapIfDisplayAsleep asleepGap;
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: shared (one native window, a Browser per Space)");
  ResetXenon(e);
  std::string base =
      base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kPageBaseSwitch);
  Check(!base.empty(), @"shared: page base given");
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  XNHostWindow* hw = host.hostWindow;
  Check(host && [hw isKindOfClass:XNHostWindow.class] && e.c.window == hw &&
            xenon::SharedWindowHostOf(OwnNSWindow(e.b)) == hw && WindowOnTestDisplay(hw),
        @"shared: the window is Xenon's host (no Browser owns it); the first Space's own "
        @"NSWindow is a proxy of it");
  [e.model renameSpace:e.model.store.space to:@"Home"];
  BrowserWindowInterface* homeB = e.b;
  Profile* homeProfile = homeB->GetProfile();
  NSString* page = [@(base.c_str()) stringByAppendingString:@"xn-popup.html"];
  OpenURLTab(e, page, "xn-popup.html");
  EvalJS(e.strip->GetActiveWebContents(),
         @"document.cookie = 'xnspace=home; max-age=86400; path=/'; document.cookie");
  WaitFor(^{ return [CookieJar(homeProfile) containsString:@"xnspace=home"]; }, 5);

  // New Spaces (profiles) join the same window.
  BrowserWindowInterface* isoB = AddSharedSpace(e, host, @"Iso");
  Check(isoB && isoB->GetProfile() != homeProfile && e.c.window == hw &&
            xenon::SharedWindowHostOf(OwnNSWindow(isoB)) == hw,
        @"shared: New Space makes a Browser of a new profile living in the same window");
  Profile* isoProfile = isoB ? isoB->GetProfile() : nullptr;
  BrowserWindowInterface* thirdB = AddSharedSpace(e, host, @"Third");
  Check(thirdB && thirdB->GetProfile() != homeProfile && thirdB->GetProfile() != isoProfile &&
            host.memberWindows.count == 3,
        @"shared: a third Space joins it too (three Browsers, three profiles)");
  if (!isoB || !thirdB) {
    return;
  }
  CheckSharedShown(host, thirdB, {homeB, isoB}, @"shared (Third shown)");
  CheckProxiesInvisible(host, @"shared (Third shown)");
  CheckMenuRouting(host, thirdB, @"shared (Third shown)");

  // Switching through the sidebar between three Spaces.
  Check(SwitchToSpace(e, @"Home") && e.b == homeB, @"shared: the sidebar switches to Home");
  Note([NSString stringWithFormat:@"shared: swap waited %.0f ms for the page's frame (got it: %d)",
                                  host.lastSwapWait * 1000, host.lastSwapGotFrame]);
  Check(host.lastSwapWait < 0.25,
        [NSString stringWithFormat:@"shared: the swap waited at most a few frames for the incoming "
                                   @"page (%.0f ms)", host.lastSwapWait * 1000]);
  CheckSharedShown(host, homeB, {isoB, thirdB}, @"shared (Home shown)");
  CheckMenuRouting(host, homeB, @"shared (Home shown)");
  Check(SwitchToSpace(e, @"Iso") && e.b == isoB, @"shared: to Iso");
  CheckSharedShown(host, isoB, {homeB, thirdB}, @"shared (Iso shown)");
  CheckProxiesInvisible(host, @"shared (Iso shown)");
  CheckMenuRouting(host, isoB, @"shared (Iso shown)");
  CheckSwitchFrames(e, host, @"Third", @"shared frames (Iso to Third)");
  Check(e.b == thirdB, @"shared: to Third");
  CheckSwitchFrames(e, host, @"Home", @"shared frames (Third to Home)");
  Check(SwitchToSpace(e, @"Third") && e.b == thirdB, @"shared: back to Third");
  CheckSharedShown(host, thirdB, {homeB, isoB}, @"shared (Third again)");
  Check(SwitchToSpace(e, @"Iso") && e.b == isoB, @"shared: back to Iso");

  // The sidebar's docked state is the window's: one shell draws every Space.
  {
    XNBrowserWindowController* shell = host.shell;
    Check(XenonWindow::FromBrowser(isoB)->controller() == shell &&
              XenonWindow::FromBrowser(homeB)->controller() == shell &&
              XenonWindow::FromBrowser(thirdB)->controller() == shell,
          @"shared sidebar: one shell for the window's Spaces");
    [shell toggleSidebar:nil];  // Hide it in Iso.
    Spin(0.6);
    Check(ShellDocked(host, false), @"shared sidebar: hidden in Iso");
    Check(SwitchToSpace(e, @"Home") && e.b == homeB && ShellDocked(host, false),
          @"shared sidebar: Home shows it hidden");
    [shell toggleSidebar:nil];
    Spin(0.6);
    Check(SwitchToSpace(e, @"Iso") && e.b == isoB && ShellDocked(host, true),
          @"shared sidebar: shown again from Home, shown in Iso");
  }

  // Prompts anchor to the window, for either Space.
  CheckSharedPrompts(e, host, @"shared prompts (Iso)");
  Check(SwitchToSpace(e, @"Home"), @"shared prompts: switch to Home");
  CheckSharedPrompts(e, host, @"shared prompts (Home)");
  Check(SwitchToSpace(e, @"Iso"), @"shared prompts: back to Iso");
  {
    // A permission request that reaches a Space while the shell shows another
    // one (the rebind-to-page-swap gap) waits in that Space's store and shows
    // once the shell is bound to it.
    XNChromiumBrowserModel* homeModel = [host modelForSpace:RegisteredSpaceNamed(@"Home").identifier];
    XNPermissionPrompt* queued = [[XNPermissionPrompt alloc] init];
    queued.origin = @"queued.example";
    queued.title = @"queued.example wants to";
    queued.lines = @[];
    queued.allowTitle = @"Allow";
    queued.blockTitle = @"Block";
    [homeModel showPermissionPrompt:queued];
    Spin(0.2);
    Check(host.shell.permissionPrompt != queued && homeModel.store.permissionPrompt == queued,
          @"shared permission: a request for Home waits in Home's store while Iso is shown");
    Check(SwitchToSpace(e, @"Home") && host.shell.permissionPrompt == queued &&
              host.shell.permissionPromptView.window == hw,
          @"shared permission: it shows once the shell is bound to Home");
    [homeModel hidePermissionPrompt:queued];
    Spin(0.2);
    Check(!host.shell.permissionPrompt && !homeModel.store.permissionPrompt,
          @"shared permission: answered, it leaves the store and the shell");
    Check(SwitchToSpace(e, @"Iso"), @"shared permission: back to Iso");
  }

  // Find, the omnibox (command bar) and an extension popup in the shown
  // Space, drawn by the shell.
  XNBrowserWindowController* shell = host.shell;
  OpenURLTab(e, page, "xn-popup.html");
  {
    FindBarController* isoFind = FindBarController::From(isoB);
    FindBarController* homeFind = FindBarController::From(homeB);
    auto open = [](FindBarController* fc) {
      return fc && fc->find_bar()->IsFindBarVisible();
    };
    Check(PressKey(hw, @"f", 3, kCmd) && shell.findBarVisible && shell.findBarView.window == hw &&
              open(isoFind) && !open(homeFind),
          @"shared: Cmd+F in the window opens the shown Space's find bar, in the shell");
    Check(SwitchToSpace(e, @"Home") && !shell.findBarVisible && open(isoFind),
          @"shared: Home shows no find bar (Iso's stays open for Iso)");
    Check(SwitchToSpace(e, @"Iso") && shell.findBarVisible && open(isoFind) &&
              [shell.findBarView.text
                  isEqualToString:base::SysUTF16ToNSString(
                                      std::u16string(isoFind->find_bar()->GetFindText()))],
          @"shared: back in Iso, its find bar is drawn again with its text");
    if (isoFind) {
      isoFind->EndFindSession(find_in_page::SelectionAction::kKeep,
                              find_in_page::ResultAction::kKeep);
    }
  }
  Spin(0.3);
  PressKey(hw, @"l", 37, kCmd);
  Check(shell.commandBar != nil && shell.model == e.model &&
            shell.commandBar.mode == XNCommandBarModeCurrentTab,
        @"shared: Cmd+L opens the command bar (omnibox) for the shown Space");
  [shell dismissCommandBar];
  {
    // The main menu's New Tab (nil-targeted -commandDispatch:) reaches the
    // shown Space through the window.
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:@"New Tab"
                                                  action:@selector(commandDispatch:)
                                           keyEquivalent:@""];
    item.tag = IDC_NEW_TAB;
    [NSApp sendAction:@selector(commandDispatch:) to:hw from:item];
    Spin(0.3);
    Check(shell.commandBar != nil && shell.model == e.model,
          @"shared: a main menu command sent to the window acts on the shown Space");
    [shell dismissCommandBar];
    Spin(0.2);
  }
  {
    XNExtensionAction* action = ExtensionNamed(e.model, kTestExtensionName);
    ChromiumServices* services = e.model.services;
    if (action && !action.pinned) {
      [e.model setExtensionAction:action pinned:YES];
      WaitFor(^{ return ExtensionNamed(e.model, kTestExtensionName).pinned; }, 3);
      Spin(0.5);
    }
    NSButton* button = nil;
    for (NSButton* bb in e.c.toolbar.extensionButtons) {
      if ([bb.toolTip isEqualToString:kTestExtensionName]) button = bb;
    }
    if (button) {
      std::string id = base::SysNSStringToUTF8(button.identifier);
      NSButton* target = button;
      WaitFor(^{
        return [[FrameView(hw) hitTest:CenterInWindow(target)] isDescendantOf:target];
      }, 3);
      ClickAt(e.c, CenterInWindow(button));
      WaitFor(^{ return services->IsExtensionPopupShowing(id); }, 5);
      ExtensionPopup* popup = ExtensionPopup::last_popup_for_testing();
      NSWindow* pw = popup ? popup->GetWidget()->GetNativeWindow().GetNativeNSWindow() : nil;
      Check(services->IsExtensionPopupShowing(id) && pw && pw.parentWindow == hw,
            [NSString stringWithFormat:@"shared: the extension popup opens from the shown Space's "
                                       @"button, a child of the window (parent %s)",
                                       pw.parentWindow == hw ? "window" : "other"]);
      if (popup) {
        popup->GetWidget()->Close();
        Spin(0.5);
      }
    } else {
      Check(false, @"shared: the shown Space has the test extension's button");
    }
  }

  // Window-level commands act on the shown Space only, also when sent to a
  // hidden Space's Browser.
  {
    const int isoTabs = isoB->GetTabStripModel()->count();
    const int homeTabs = homeB->GetTabStripModel()->count();
    content::WebContents* homeActive = homeB->GetTabStripModel()->GetActiveWebContents();
    CommandBarOpen(shell, homeB, IDC_NEW_TAB, @"about:blank#xn-new");
    WaitFor(^{ return isoB->GetTabStripModel()->count() == isoTabs + 1; }, 6);
    Check(isoB->GetTabStripModel()->count() == isoTabs + 1 &&
              homeB->GetTabStripModel()->count() == homeTabs && shell.commandBar == nil,
          [NSString stringWithFormat:@"shared: Cmd+T sent to a hidden Space opens the tab in the "
                                     @"shown one (Iso %d -> %d, Home %d -> %d)", isoTabs,
                                     isoB->GetTabStripModel()->count(), homeTabs,
                                     homeB->GetTabStripModel()->count()]);
    Check(PressKey(hw, @"w", 13, kCmd) && WaitFor(^{
            return isoB->GetTabStripModel()->count() == isoTabs;
          }, 5) && homeB->GetTabStripModel()->count() == homeTabs &&
              homeB->GetTabStripModel()->GetActiveWebContents() == homeActive,
          @"shared: Cmd+W (key equivalent on the window) closes Iso's tab; Home is untouched");
  }

  // Geometry: moving / resizing / zooming the window changes what every
  // Space's BrowserWindow reports, hidden ones included.
  {
    NSRect f = hw.frame;
    NSRect moved = NSMakeRect(NSMinX(f) + 40, NSMinY(f) - 30, NSWidth(f) - 120, NSHeight(f) - 80);
    [hw setFrame:moved display:YES];
    Spin(0.5);
    const gfx::Rect want = gfx::ScreenRectFromNSRect(hw.frame);
    auto describe = ^NSString*(BrowserWindowInterface* b) {
      ui::BaseWindow* w = b->GetWindow();
      return [NSString stringWithFormat:@"%s restored %s max %d min %d fs %d",
                                        w->GetBounds().ToString().c_str(),
                                        w->GetRestoredBounds().ToString().c_str(), w->IsMaximized(),
                                        w->IsMinimized(), w->IsFullscreen()];
    };
    for (BrowserWindowInterface* b : {homeB, isoB, thirdB}) {
      ui::BaseWindow* w = b->GetWindow();
      Check(w->GetBounds() == want && w->GetRestoredBounds() == want &&
                w->IsMaximized() == (bool)hw.zoomed && !w->IsFullscreen(),
            [NSString stringWithFormat:@"shared geometry: %@ reports the window frame %s (%@)",
                                       b == isoB ? @"Iso (shown)" : b == homeB ? @"Home (hidden)"
                                                                                : @"Third (hidden)",
                                       want.ToString().c_str(), describe(b)]);
    }
    const gfx::Size contentSize(NSWidth(hw.contentView.frame), NSHeight(hw.contentView.frame));
    bool sized = true;
    for (BrowserWindowInterface* b : {homeB, isoB, thirdB}) {
      NSView* content = xenon::SharedWindowContentOf(OwnNSWindow(b));
      BrowserView* view = BrowserView::GetBrowserViewForBrowser(b);
      sized &= NSEqualRects(content.frame, hw.contentView.frame) &&
               view->GetWidget()->GetRootView()->size() == contentSize;
    }
    Check(sized, @"shared geometry: every Space's views already have the window's content size");
    [hw zoom:nil];
    Spin(1.0);
    const gfx::Rect zoomed = gfx::ScreenRectFromNSRect(hw.frame);
    bool maxed = hw.zoomed && WindowOnTestDisplay(hw);
    for (BrowserWindowInterface* b : {homeB, isoB, thirdB}) {
      maxed &= b->GetWindow()->IsMaximized() && b->GetWindow()->GetBounds() == zoomed;
    }
    Check(maxed, [NSString stringWithFormat:@"shared geometry: zoom: every Space is maximized with "
                                            @"the window's bounds (%@ / %@)", describe(homeB),
                                            describe(thirdB)]);
    // Chromium asks a hidden Space's window to restore: the window restores.
    thirdB->GetWindow()->Restore();
    Spin(1.0);
    Check(!hw.zoomed && !homeB->GetWindow()->IsMaximized() && !isoB->GetWindow()->IsMaximized() &&
              !thirdB->GetWindow()->IsMaximized(),
          [NSString stringWithFormat:@"shared geometry: Restore() on a hidden Space restores the "
                                     @"window (%@)", describe(isoB)]);
    // Chromium resizes a hidden Space's window: the window moves; all follow.
    const gfx::Rect asked(want.x() + 10, want.y() + 10, want.width() - 40, want.height() - 40);
    homeB->GetWindow()->SetBounds(asked);
    Spin(0.6);
    Check(gfx::ScreenRectFromNSRect(hw.frame) == asked && isoB->GetWindow()->GetBounds() == asked &&
              thirdB->GetWindow()->GetBounds() == asked,
          [NSString stringWithFormat:@"shared geometry: SetBounds() on a hidden Space moves the "
                                     @"window; every Space follows (%s / window %s)",
                                     thirdB->GetWindow()->GetBounds().ToString().c_str(),
                                     gfx::ScreenRectFromNSRect(hw.frame).ToString().c_str()]);
    // Minimise from a hidden Space's window: the window goes, every Space is
    // minimised; Restore() from another brings it back.
    homeB->GetWindow()->Minimize();
    bool mini = WaitFor(^{ return (bool)hw.miniaturized; }, 5);
    Spin(0.5);
    Check(mini && homeB->GetWindow()->IsMinimized() && isoB->GetWindow()->IsMinimized() &&
              thirdB->GetWindow()->IsMinimized() && !isoB->GetWindow()->IsVisible(),
          [NSString stringWithFormat:@"shared geometry: Minimize() on a hidden Space minimises the "
                                     @"window; every Space reports minimised (%@)", describe(isoB)]);
    isoB->GetWindow()->Restore();
    bool back = WaitFor(^{ return !hw.miniaturized && hw.visible; }, 5);
    Spin(0.8);
    Check(back && !homeB->GetWindow()->IsMinimized() && !thirdB->GetWindow()->IsMinimized() &&
              isoB->GetWindow()->IsVisible() && !homeB->GetWindow()->IsVisible() &&
              ActiveVisibility(isoB) == content::Visibility::VISIBLE,
          [NSString stringWithFormat:@"shared geometry: Restore() brings the window back; only the "
                                     @"shown Space is visible again (%@)", describe(isoB)]);
    // A hidden Space shown after the resize has the right size at once.
    Check(SwitchToSpace(e, @"Home"), @"shared geometry: switch to Home after the resize");
    BrowserView* homeView = BrowserView::GetBrowserViewForBrowser(homeB);
    gfx::Rect pageRect = homeView->multi_contents_view()
                             ? homeView->multi_contents_view()->GetBoundsInScreen()
                             : gfx::Rect();
    NSRect hole = [hw convertRectToScreen:RectInWindow(shell.webContentsContainer.superview)];
    Check(!pageRect.IsEmpty() && pageRect == gfx::ScreenRectFromNSRect(hole),
          [NSString stringWithFormat:@"shared geometry: Home's page fills its Xenon page area right "
                                     @"after the switch (%s vs %s)", pageRect.ToString().c_str(),
                                     gfx::ScreenRectFromNSRect(hole).ToString().c_str()]);
    [hw setFrame:f display:YES];
    Spin(0.5);
  }

  // A cookie of one Space is not visible in another.
  Check(SwitchToSpace(e, @"Iso"), @"shared: to Iso for the cookie check");
  OpenURLTab(e, page, "xn-popup.html");
  NSString* seen = EvalJS(e.strip->GetActiveWebContents(), @"document.cookie");
  Check(seen && ![seen containsString:@"xnspace=home"] &&
            ![CookieJar(isoProfile) containsString:@"xnspace=home"] &&
            [CookieJar(homeProfile) containsString:@"xnspace=home"],
        [NSString stringWithFormat:@"shared: Iso does not see Home's cookie (\"%@\")", seen]);

  // A link routed to another Space (Pathfinder, xenon routes) shows it in the
  // same window.
  {
    XNStoredSpace* third = RegisteredSpaceNamed(@"Third");
    const GURL routed(base + "xn-popup.html?routed");
    content::WebContents* opened = [host openURL:routed inSpace:third.identifier];
    bool shownThere = WaitFor(^{
      return host.shownSpaceID == third.identifier && !host.swapping;
    }, 10);
    Spin(0.5);
    FollowShownWindow(e);
    Check(opened && shownThere && e.b == thirdB && OnScreenAppWindows().count == 1 &&
              thirdB->GetTabStripModel()->GetActiveWebContents() == opened,
          @"shared: a link routed to a hidden Space opens there and the same window shows it");
  }

  // A link from another app opens in the shown Space's Browser (the last
  // active one), in the same window.
  {
    const int before = thirdB->GetTabStripModel()->count();
    NSURL* url = [NSURL URLWithString:@((base + "xn-popup.html?fromapp").c_str())];
    [(id<NSApplicationDelegate>)NSApp.delegate application:NSApp openURLs:@[ url ]];
    bool arrived = WaitFor(^{
      for (BrowserWindowInterface* b : {homeB, isoB, thirdB}) {
        if (ActiveURLOf(b).find("fromapp") != std::string::npos) {
          return true;
        }
      }
      return false;
    }, 10);
    Spin(1.0);
    Note([NSString stringWithFormat:@"from app: arrived %d, Home %s, Iso %s, Third %s (%d -> %d), "
                                    @"shown %ld, browsers %zu, last used %s",
                                    arrived, ActiveURLOf(homeB).c_str(), ActiveURLOf(isoB).c_str(),
                                    ActiveURLOf(thirdB).c_str(), before,
                                    thirdB->GetTabStripModel()->count(), (long)host.shownSpaceID,
                                    GetAllBrowserWindowInterfaces().size(),
                                    g_browser_process->profile_manager()
                                        ->GetLastUsedProfileDir()
                                        .BaseName()
                                        .AsUTF8Unsafe()
                                        .c_str()]);
    Check(arrived && ActiveURLOf(thirdB).find("fromapp") != std::string::npos &&
              host.shownSpaceID == RegisteredSpaceNamed(@"Third").identifier &&
              OnScreenAppWindows().count == 1,
          [NSString stringWithFormat:@"shared: a link from another app opens in the shown Space, "
                                     @"same window (%lu windows on screen)",
                                     (unsigned long)OnScreenAppWindows().count]);
  }

  // A hidden Space's JS dialog stays with its Space: nothing shows over the
  // shown Space; it appears when its Space is shown.
  {
    Check(SwitchToSpace(e, @"Third"), @"shared hidden dialog: show Third");
    content::WebContents* isoPage = isoB->GetTabStripModel()->GetActiveWebContents();
    javascript_dialogs::TabModalDialogManager* manager =
        javascript_dialogs::TabModalDialogManager::FromWebContents(isoPage);
    RunJS(isoPage, @"setTimeout(()=>{alert('xenon hidden alert')},0)", false);
    Spin(1.5);
    bool overShown = false;
    for (NSWindow* child in hw.childWindows) {
      overShown |= child.visible && child.occlusionState & NSWindowOcclusionStateVisible;
    }
    int visibleChildren = 0;
    for (NSWindow* child in hw.childWindows) {
      visibleChildren += child.visible;
    }
    Check(visibleChildren == 0,
          [NSString stringWithFormat:@"shared hidden dialog: Iso's alert does not show over Third "
                                     @"(%d visible child windows)", visibleChildren]);
    (void)overShown;
    Check(SwitchToSpace(e, @"Iso"), @"shared hidden dialog: show Iso");
    bool shownThere = manager && WaitFor(^{
      if (!manager->IsShowingDialogForTesting()) {
        return false;
      }
      for (NSWindow* child in hw.childWindows) {
        if (child.visible) {
          return true;
        }
      }
      return false;
    }, 6);
    Check(shownThere, @"shared hidden dialog: the alert shows once its Space is shown");
    if (manager && manager->IsShowingDialogForTesting()) {
      // A simulated button callback assumes the native sheet already closed.
      // Dismiss the actual sheet before measuring the remaining windows.
      manager->HandleJavaScriptDialog(isoPage, true, nullptr);
      Check(WaitFor(^{ return OnScreenAppWindows().count == 1; }, 4),
            @"shared hidden dialog: dismissing the alert leaves only the host");
    }
  }

  // Closing the shown Space's last tab keeps the window on that Space with
  // its empty state (Arc): through Xenon (Cmd+W) and when the page itself
  // goes (its Browser closes and is made again).
  {
    Check(SwitchToSpace(e, @"Iso") && e.b == isoB, @"shared last tab: on Iso");
    TabStripModel* isoStrip = isoB->GetTabStripModel();
    while (isoStrip->count() > 1) {
      isoStrip->CloseWebContentsAt(isoStrip->count() - 1, TabCloseTypes::CLOSE_NONE);
      Spin(0.2);
    }
    XNStoredSpace* isoSpace = RegisteredSpaceNamed(@"Iso");
    const bool hadBar = e.c.commandBar != nil;
    [e.c closeTab:nil];
    Spin(1.0);
    NSArray* visible = OnScreenAppWindows();
    const bool sameBrowser = host.shownWindow && host.shownWindow->browser() == isoB;
    Check(host.shownSpaceID == isoSpace.identifier && sameBrowser && e.c.emptyStateVisible &&
              visible.count == 1,
          [NSString stringWithFormat:@"shared last tab: Cmd+W keeps the Space and shows its empty state "
                                     @"(shown %ld, expected %ld, same browser %d, empty %d, command bar %d, windows %@)",
                                     (long)host.shownSpaceID, (long)isoSpace.identifier,
                                     sameBrowser, e.c.emptyStateVisible, hadBar, visible]);
    // The page's Browser goes (window.close() of its last tab, a drag out).
    isoStrip->CloseWebContentsAt(0, TabCloseTypes::CLOSE_NONE);
    bool again = WaitFor(^{
      return host.shownSpaceID == isoSpace.identifier && host.shownWindow &&
             host.shownWindow->browser() != isoB && !host.swapping;
    }, 15);
    Spin(0.8);
    FollowGroup(e, host);
    Check(again && OnScreenAppWindows().count == 1 && hw.visible && e.c.emptyStateVisible &&
              [e.model.store.space.name isEqualToString:@"Iso"],
          [NSString stringWithFormat:@"shared last tab: the Space's Browser closing keeps the window "
                                     @"on Iso (made again, empty state %d, current %@)",
                                     e.c.emptyStateVisible, e.model.store.space.name]);
    isoB = e.b;
  }

  // Deleting the Space the window was opened for never closes the window.
  {
    const NSInteger windowNumber = hw.windowNumber;
    Check(SwitchToSpace(e, @"Home"), @"shared delete: to Home (the window's first Space)");
    XNStoredSpace* home = RegisteredSpaceNamed(@"Home");
    [e.c performDeleteSpace:e.model.store.space];
    bool gone = WaitFor(^{
      return ![XNSpaceRegistry.shared spaceWithID:home.identifier] && host.shownSpaceID &&
             host.shownSpaceID != home.identifier && !host.swapping &&
             host.memberWindows.count == 2;
    }, 15);
    Spin(1.0);
    Note([NSString stringWithFormat:@"delete Home: gone %d, registry %@, shown %ld (home %ld), "
                                    @"members %lu, swapping %d, visible %d",
                                    gone, RegistrySummary(), (long)host.shownSpaceID,
                                    (long)home.identifier, (unsigned long)host.memberWindows.count,
                                    host.swapping, hw.visible]);
    FollowGroup(e, host);  // Home's model is gone with its Browser.
    Check(gone && hw.visible && hw.windowNumber == windowNumber &&
              [XNWindowHost hostOfModel:e.model] == host && e.c.window == hw &&
              OnScreenAppWindows().count == 1,
          @"shared delete: deleting the shown first Space keeps the window; another Space shows");
    CheckOnlyShownVisible(e, @"shared delete: after deleting Home");
    // A hidden Space goes too: the window stays.
    XNStoredSpace* hidden = nil;
    for (XNStoredSpace* s in XNSpaceRegistry.shared.spaces) {
      if (s.identifier != host.shownSpaceID) hidden = s;
    }
    [XNSpaceRegistry.shared removeSpace:hidden.identifier];
    bool hiddenGone = WaitFor(^{ return host.memberWindows.count == 1; }, 15);
    Spin(0.5);
    Check(hiddenGone && hw.visible && OnScreenAppWindows().count == 1 &&
              host.shownWindow == e.xw,
          @"shared delete: deleting a hidden Space keeps the window and the shown Space");
  }
  Check(OnScreenAppWindows().count == 1, @"shared: still one native window at the end");
  Note(@"shared done: quitting with the window alive (no crash on quit)");
}

// Fullscreen without macOS Spaces: the host window simulates it
// (XNHostWindow.simulatesFullscreen: a screen-sized frame, the fullscreen
// style bit and the will / did enter / exit notifications). Chromium's and
// Xenon's fullscreen code run for real; AppKit's own transition does not
// (the `fullscreen` phase and XN_FULLSCREEN cover that on a real Space).
bool MembersFullscreen(XNWindowHost* host, bool want) {
  for (NSValue* v in host.memberWindows) {
    auto* w = static_cast<XenonWindow*>(v.pointerValue);
    if (w->browser()->GetWindow()->IsFullscreen() != want) {
      return false;
    }
  }
  return true;
}

// Every member (hidden ones too) reports |rect| (AppKit coordinates) as its
// bounds.
bool MembersBounds(XNWindowHost* host, NSRect rect) {
  for (NSValue* v in host.memberWindows) {
    auto* w = static_cast<XenonWindow*>(v.pointerValue);
    if (!Near(gfx::ScreenRectToNSRect(w->browser()->GetWindow()->GetBounds()), rect)) {
      return false;
    }
  }
  return true;
}

bool MembersRestoredBounds(XNWindowHost* host, NSRect rect) {
  for (NSValue* v in host.memberWindows) {
    auto* w = static_cast<XenonWindow*>(v.pointerValue);
    if (!Near(gfx::ScreenRectToNSRect(w->browser()->GetWindow()->GetRestoredBounds()), rect)) {
      return false;
    }
  }
  return true;
}

// Every member's content view fills the host's frame view.
bool MembersFillHost(XNWindowHost* host) {
  NSWindow* hw = host.hostWindow;
  const NSRect root = hw.contentView.superview.bounds;
  for (NSValue* v in host.memberWindows) {
    auto* w = static_cast<XenonWindow*>(v.pointerValue);
    NSView* content = xenon::SharedWindowContentOf(OwnNSWindow(w->browser()));
    if (!content || !Near(content.frame, root)) {
      return false;
    }
  }
  return true;
}

void RunSharedFullscreen() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: shared-fs (simulated fullscreen, no macOS Spaces)");
  ResetXenon(e);
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  XNHostWindow* hw = host.hostWindow;
  [e.model renameSpace:e.model.store.space to:@"Home"];
  BrowserWindowInterface* homeB = e.b;
  BrowserWindowInterface* isoB = AddSharedSpace(e, host, @"Iso");
  BrowserWindowInterface* thirdB = AddSharedSpace(e, host, @"Third");
  Check(isoB && thirdB && host.memberWindows.count == 3 && host.shownSpaceID != 0 &&
            WindowOnTestDisplay(hw),
        @"shared fs: three Spaces in one window on the test display");
  if (!isoB || !thirdB) {
    return;
  }
  hw.simulatesFullscreen = YES;
  const NSRect windowed = hw.frame;
  const NSRect screen = hw.screen.frame;
  Check(MembersFullscreen(host, false) && !(hw.styleMask & NSWindowStyleMaskFullScreen) &&
            MembersBounds(host, windowed),
        @"shared fs: before: no member is fullscreen, every member's bounds are the host's");

  // A Chromium fullscreen request (IDC_FULLSCREEN) from the shown member goes
  // to the host window.
  const NSInteger toggles = hw.toggleFullScreenCount;
  chrome::ExecuteCommand(e.b, IDC_FULLSCREEN);
  bool entered = WaitFor(^{
    return (hw.styleMask & NSWindowStyleMaskFullScreen) && MembersFullscreen(host, true);
  }, 10);
  Spin(0.6);
  Check(entered && hw.toggleFullScreenCount == toggles + 1,
        [NSString stringWithFormat:@"shared fs: the shown member's fullscreen request reached the "
                                   @"host (%ld toggle) and every member (hidden ones too) reports "
                                   @"fullscreen", (long)(hw.toggleFullScreenCount - toggles)]);
  for (NSValue* v in host.memberWindows) {
    auto* w = static_cast<XenonWindow*>(v.pointerValue);
    Note([NSString stringWithFormat:@"shared fs: member bounds %@ restored %@ fs %d proxy %@",
        RectString(gfx::ScreenRectToNSRect(w->browser()->GetWindow()->GetBounds())),
        RectString(gfx::ScreenRectToNSRect(w->browser()->GetWindow()->GetRestoredBounds())),
        (int)w->browser()->GetWindow()->IsFullscreen(), RectString(OwnNSWindow(w->browser()).frame)]);
  }
  Check(Near(hw.frame, screen) && MembersBounds(host, screen),
        [NSString stringWithFormat:@"shared fs: the host covers its screen and every member's bounds "
                                   @"are that (%@)", RectString(hw.frame)]);
  Check(MembersRestoredBounds(host, windowed),
        @"shared fs: every member's restored bounds are the windowed frame");
  Check(MembersFillHost(host) && e.c.chromeMode == XNChromeModeBrowserFullscreen &&
            Near(PageRect(hw), NSMakeRect(0, 0, NSWidth(screen), NSHeight(screen))),
        [NSString stringWithFormat:@"shared fs: the shown Space is laid out at full-screen size "
                                   @"(mode %ld, page %@)", (long)e.c.chromeMode,
                                   RectString(PageRect(hw))]);
  Snapshot(hw, @"shared-fs-01-third");
  Spin(1.5);
  Note([NSString stringWithFormat:@"shared fs: page later %@ mode %ld", RectString(PageRect(hw)), (long)e.c.chromeMode]);
  NoteGeometry(e.c, @"shared fs fullscreen");

  // Switch Spaces while fullscreen: fullscreen holds, the incoming Space is
  // laid out at full-screen size.
  const NSInteger togglesBefore = hw.toggleFullScreenCount;
  Check(SwitchToSpace(e, @"Home") && e.b == homeB, @"shared fs: switch to Home while fullscreen");
  Spin(0.5);
  Note([NSString stringWithFormat:@"shared fs: after switch: fs %d frame %@ screen %@ mfs %d mb %d toggles %ld/%ld",
        (int)((hw.styleMask & NSWindowStyleMaskFullScreen) != 0), RectString(hw.frame), RectString(screen),
        MembersFullscreen(host, true), MembersBounds(host, screen), (long)hw.toggleFullScreenCount, (long)togglesBefore]);
  Check((hw.styleMask & NSWindowStyleMaskFullScreen) && Near(hw.frame, screen) &&
            MembersFullscreen(host, true) && MembersBounds(host, screen) &&
            hw.toggleFullScreenCount == togglesBefore,
        @"shared fs: the switch keeps fullscreen (host and every member), no toggle sent");
  Check(MembersFillHost(host) && e.c.chromeMode == XNChromeModeBrowserFullscreen &&
            Near(PageRect(hw), NSMakeRect(0, 0, NSWidth(screen), NSHeight(screen))) &&
            MembersRestoredBounds(host, windowed),
        [NSString stringWithFormat:@"shared fs: the incoming Space is laid out at full-screen size "
                                   @"(mode %ld, page %@), restored bounds kept",
                                   (long)e.c.chromeMode, RectString(PageRect(hw))]);
  Check(SwitchToSpace(e, @"Iso") && e.b == isoB &&
            (hw.styleMask & NSWindowStyleMaskFullScreen) && MembersFullscreen(host, true) &&
            e.c.chromeMode == XNChromeModeBrowserFullscreen && MembersFillHost(host) &&
            Near(PageRect(hw), NSMakeRect(0, 0, NSWidth(screen), NSHeight(screen))),
        @"shared fs: and to Iso, still fullscreen at full-screen size");

  // A hidden member's request (a proxy that is not the shown one) acts on
  // the host: it exits fullscreen for every member.
  NSWindow* hiddenProxy = OwnNSWindow(thirdB);
  Check(hiddenProxy && hiddenProxy != OwnNSWindow(e.b) && xenon::SharedWindowIsProxy(hiddenProxy),
        @"shared fs: Third is a hidden member (a proxy)");
  const NSInteger togglesExit = hw.toggleFullScreenCount;
  [hiddenProxy toggleFullScreen:nil];
  bool exited = WaitFor(^{
    return !(hw.styleMask & NSWindowStyleMaskFullScreen) && MembersFullscreen(host, false);
  }, 10);
  Spin(0.6);
  Check(exited && hw.toggleFullScreenCount == togglesExit + 1,
        @"shared fs: a hidden member's toggle reached the host and exited fullscreen for every "
        @"member");
  Check(Near(hw.frame, windowed) && MembersBounds(host, windowed) &&
            MembersRestoredBounds(host, windowed),
        [NSString stringWithFormat:@"shared fs: exit restores the host and every member's bounds "
                                   @"(%@)", RectString(hw.frame)]);
  Check(MembersFillHost(host) && e.c.chromeMode == XNChromeModeNormal && e.c.sidebarVisible,
        @"shared fs: the shown Space is back to its normal layout");

  // A second round trip started from a member Chromium's own way, then a
  // switch, then exit from the (new) shown member.
  chrome::ExecuteCommand(e.b, IDC_FULLSCREEN);
  Check(WaitFor(^{ return MembersFullscreen(host, true); }, 10), @"shared fs: enter again");
  Spin(0.4);
  Check(SwitchToSpace(e, @"Third") && e.b == thirdB && MembersFullscreen(host, true) &&
            MembersFillHost(host),
        @"shared fs: switch while fullscreen once more");
  chrome::ExecuteCommand(e.b, IDC_FULLSCREEN);
  Check(WaitFor(^{ return MembersFullscreen(host, false); }, 10) && Near(hw.frame, windowed) &&
            MembersRestoredBounds(host, windowed),
        @"shared fs: exit from the Space shown at that point");
  hw.simulatesFullscreen = NO;
  Note(@"shared fs: simulated (AppKit's transition and Space change are not exercised)");
}

#pragma mark Switch frame capture (ScreenCaptureKit)

bool SavePNG(CGImageRef image, NSString* path) {
  NSURL* url = [NSURL fileURLWithPath:path];
  CGImageDestinationRef dest =
      CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, nullptr);
  if (!dest) {
    return false;
  }
  CGImageDestinationAddImage(dest, image, nullptr);
  const bool ok = CGImageDestinationFinalize(dest);
  CFRelease(dest);
  return ok;
}

// Captures the host window with ScreenCaptureKit (its own window only, the
// GPU layers included) across two Space switches between a solid red page
// (Home) and a solid blue one (Iso).
// The live slide's view state: both pages' horizontal offsets (layer
// transforms and frames; the blend never moves them), opacities, masks and
// visibility.
struct SlideViews {
  CGFloat homeX = 0, isoX = 0;
  CGFloat homeAlpha = 1, isoAlpha = 1;
  bool isoAbove = false;
  bool homeMasked = false, isoMasked = false, homeHidden = true, isoHidden = true;
  // How much of the page area is Iso's page (0: Home's only, 1: Iso's only).
  CGFloat IsoWeight() const { return isoAbove ? isoAlpha : 1 - homeAlpha; }
  // The lower page is opaque (only the upper one carries the blend).
  bool LowerOpaque() const { return isoAbove ? homeAlpha == 1 : isoAlpha == 1; }
};
SlideViews ReadSlideViews(NSView* home, NSView* iso) {
  SlideViews v;
  v.homeX = home.layer.sublayerTransform.m41 + home.layer.transform.m41 + NSMinX(home.frame);
  v.isoX = iso.layer.sublayerTransform.m41 + iso.layer.transform.m41 + NSMinX(iso.frame);
  v.homeAlpha = home.alphaValue;
  v.isoAlpha = iso.alphaValue;
  NSArray<NSView*>* order = home.superview.subviews;
  v.isoAbove = [order indexOfObject:iso] > [order indexOfObject:home];
  v.homeMasked = home.layer.mask != nil;
  v.isoMasked = iso.layer.mask != nil;
  v.homeHidden = home.hidden;
  v.isoHidden = iso.hidden;
  return v;
}

// The sidebar's recycled rows act on the shown Space (the shell rebinds the
// one sidebar's model on a switch), and an empty state takes part in the
// slide like a page: page -> empty, empty -> page, empty -> empty.
void SharedSlideRowsAndEmpty(Env& e, XNWindowHost* host, const std::string& base) {
  FollowGroup(e, host);
  const NSInteger homeID = RegisteredSpaceNamed(@"Home").identifier;
  const NSInteger isoID = RegisteredSpaceNamed(@"Iso").identifier;
  NSString* page = [@(base.c_str()) stringByAppendingString:@"xn-red.html"];
  XNSidebarView* sb = e.c.sidebar;

  // Selecting a tab through its row, in each Space (rows made while the
  // other Space was bound), and the New Tab row.
  for (NSString* name : @[ @"Iso", @"Home" ]) {
    Check(SwitchToSpace(e, name), [NSString stringWithFormat:@"shared slide rows: %@ shown", name]);
    id<XNBrowserModelProtocol> model = e.model;
    if (model.store.space.tabs.count < 2) {
      OpenURLTab(e, page, "xn-red.html");
    }
    XNTab* active = model.store.activeTab;
    __block XNSidebarTabRow* target = nil;
    WaitFor(^{
      for (XNSidebarTabRow* row in ViewsOfClass(sb, XNSidebarTabRow.class)) {
        if (row.tab && row.tab != active &&
            [model.store.space.tabs indexOfObjectIdenticalTo:row.tab] != NSNotFound) {
          target = row;
          return true;
        }
      }
      return false;
    }, 3);
    XNTab* wanted = target.tab;
    if (target.onSelect) {
      target.onSelect();
    }
    const bool selected = WaitFor(^{ return model.store.activeTab == wanted; }, 3);
    Check(wanted && selected && e.c.model == model,
          [NSString stringWithFormat:@"shared slide rows: in %@ a click on another tab's row "
                                     @"selects it in %@'s own model", name, name]);
    const NSUInteger before = model.store.space.tabs.count;
    NSArray<NSView*>* cells = ViewsOfClass(sb, NSClassFromString(@"XNNewTabCell"));
    XNBoxView* cell = (XNBoxView*)cells.firstObject;
    // The shell opens the command bar for it; without that hook the row adds
    // a tab through the sidebar's model itself (the path that kept a stale
    // model).
    void (^onNewTab)(void) = sb.onNewTab;
    sb.onNewTab = nil;
    if (cell.onClick) {
      cell.onClick(nil);
    }
    sb.onNewTab = onNewTab;
    const bool added = WaitFor(^{ return model.store.space.tabs.count == before + 1; }, 5);
    Check(cell && added,
          [NSString stringWithFormat:@"shared slide rows: in %@ the New Tab row opens a tab in "
                                     @"%@ (%lu -> %lu)", name, name, (unsigned long)before,
                                     (unsigned long)model.store.space.tabs.count]);
    Spin(0.5);
  }
  // Home shown. Pitch of one Space.
  [sb testSwipeToRaw:-100000];
  Spin(0.05);
  const CGFloat pitch = fabs(sb.spaceSwipeOffset);
  [sb testSwipeToRaw:0];
  [sb testReleaseSwipe];
  Spin(0.6);
  NSView* homeContent = xenon::SharedWindowContentOf([host proxyForSpace:homeID]);
  NSView* isoContent = xenon::SharedWindowContentOf([host proxyForSpace:isoID]);
  NSView* empty = e.c.emptyStateView;

  // |dir| -1: toward Iso (the next Space), +1: toward Home. |emptyFrom|: the
  // shown Space has its empty state; |emptyTo|: the target has.
  auto midSlide = [&](CGFloat dir, bool emptyFrom, bool emptyTo, NSString* tag) {
    NSMutableString* seen = [NSMutableString string];
    int off = 0;
    for (CGFloat f : {0.3, 0.6}) {
      [sb testSwipeToRaw:dir * pitch * f];
      Spin(0.05);
      const CGFloat p = host.liveSlideProgress;
      const CGFloat want = emptyFrom == emptyTo ? 1 : (emptyFrom ? 1 - p : p);
      const CGFloat fill = e.c.backdropHoleFill;
      const bool ok = host.liveSliding && fabs(p - f) < 0.1 && !empty.hidden &&
                      fabs(empty.alphaValue - want) < 0.02 &&
                      (emptyFrom == emptyTo ? !e.c.emptyStateBlending
                                            : (e.c.emptyStateBlending &&
                                               fabs(fill - want) < 0.02)) &&
                      !host.fading;
      [seen appendFormat:@" p %.2f: empty %.2f (want %.2f) hole fill %.2f;", p,
                         empty.alphaValue, want, fill];
      off += ok ? 0 : 1;
    }
    Check(off == 0, [NSString stringWithFormat:@"shared slide empty: %@: mid-gesture the live "
                                               @"slide runs and the empty state's share follows "
                                               @"the progress (%@)", tag, seen]);
  };
  auto cancelAndLand = [&](CGFloat dir, NSInteger fromID, NSInteger toID, bool emptyTo,
                           NSString* tag) {
    [sb testSwipeToRaw:0];
    [sb testReleaseSwipe];
    Spin(0.6);
    const bool emptyFrom = e.c.emptyStateVisible;
    Check(!host.liveSliding && host.shownSpaceID == fromID && !e.c.emptyStateBlending &&
              empty.hidden == !emptyFrom && empty.alphaValue == 1 &&
              e.c.backdropHoleFill == 0 && homeContent.alphaValue == 1 &&
              isoContent.alphaValue == 1,
          [NSString stringWithFormat:@"shared slide empty: %@: a cancel puts the shown Space's "
                                     @"page area back exactly", tag]);
    [sb testSwipeToRaw:dir * pitch * 0.6];
    Spin(0.05);
    [sb testReleaseSwipe];
    __block int fades = 0;
    const bool landed = WaitFor(^{
      if (host.fading) {
        ++fades;
      }
      return host.shownSpaceID == toID && !host.swapping && !host.liveSliding;
    }, 5);
    // No fade after the landing either (the empty state's own 0.25 s fade).
    const bool emptyAnimating = [empty.layer animationForKey:@"opacity"] != nil;
    Spin(0.4);
    FollowGroup(e, host);
    Check(landed && fades == 0 && !emptyAnimating && e.c.emptyStateVisible == emptyTo &&
              empty.hidden == !emptyTo && empty.alphaValue == 1 && !e.c.emptyStateBlending &&
              !e.c.toolbarBlendContents,
          [NSString stringWithFormat:@"shared slide empty: %@: the landing shows the target at "
                                     @"once, no crossfade or empty-state fade after the slide "
                                     @"(%d fade samples, empty animating %d)", tag, fades,
                                     emptyAnimating]);
  };

  XNChromiumBrowserModel* isoModel = [host modelForSpace:isoID];
  XNChromiumBrowserModel* homeModel = [host modelForSpace:homeID];
  [isoModel showEmptyState];
  Spin(0.5);
  Check(!isoModel.activeTab && homeModel.activeTab && host.shownSpaceID == homeID,
        @"shared slide empty: Iso shows its empty state, Home a page");
  midSlide(-1, false, true, @"page -> empty");
  cancelAndLand(-1, homeID, isoID, true, @"page -> empty");
  midSlide(1, true, false, @"empty -> page");
  cancelAndLand(1, isoID, homeID, false, @"empty -> page");
  [homeModel showEmptyState];
  Spin(0.6);
  Check(!homeModel.activeTab && e.c.emptyStateVisible, @"shared slide empty: Home empty too");
  midSlide(-1, true, true, @"empty -> empty");
  cancelAndLand(-1, homeID, isoID, true, @"empty -> empty");
}

// The pages blend with the sidebar's slide, in lockstep, in place; the
// switch of Chromium's state happens only when the slide lands; the window's
// first frame on screen is never a see-through hole (launch and Cmd+N).
void RunSharedSlide() {
  // On-screen window lists and renderer visibility need an awake display.
  GapIfDisplayAsleep asleepGap;
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: shared-slide (the pages move with the sidebar's slide)");
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  XNHostWindow* hw = host.hostWindow;
  Check(host && host.firstShowRecorded && host.firstShowHadChrome && host.firstShowPageOk,
        [NSString stringWithFormat:@"shared slide: launch: the window came on screen with its "
                                   @"chrome shown (%d) and its page area drawn or covered by the "
                                   @"backdrop, never a see-through hole (%d); pages covered so far "
                                   @"%ld", host.firstShowHadChrome, host.firstShowPageOk,
                                   (long)host.pageCoverCount]);
  if (!host) {
    return;
  }
  ResetXenon(e);
  std::string base =
      base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kPageBaseSwitch);
  Check(!base.empty(), @"shared slide: page base given");
  [e.model renameSpace:e.model.store.space to:@"Home"];
  OpenURLTab(e, [@(base.c_str()) stringByAppendingString:@"xn-red.html"], "xn-red.html");
  // Rebinding the same Space while waiting for compositor frames must
  // not strand its cover until the four-second safety timeout.
  const NSInteger covered = host.shownSpaceID;
  [host coverPageUntilReady:covered force:YES];
  Check(e.c.pageHoleClosed && WaitFor(^{
    if (!e.c.pageHoleClosed) return true;
    [host coverPageUntilReady:covered force:YES];
    return false;
  }, 2), @"shared slide: repeated reveals finish the original page cover");
  BrowserWindowInterface* homeB = e.b;
  BrowserWindowInterface* isoB = AddSharedSpace(e, host, @"Iso");
  Check(isoB && WindowOnTestDisplay(hw), @"shared slide: two Spaces in one window on the test display");
  if (!isoB) {
    return;
  }
  OpenURLTab(e, [@(base.c_str()) stringByAppendingString:@"xn-blue.html"], "xn-blue.html");
  Check(SwitchToSpace(e, @"Home"), @"shared slide: Home shown");
  Spin(1.0);
  const NSInteger homeID = e.model.spaceID;
  const NSInteger isoID = RegisteredSpaceNamed(@"Iso").identifier;
  NSView* homeContent = xenon::SharedWindowContentOf([host proxyForSpace:homeID]);
  NSView* isoContent = xenon::SharedWindowContentOf([host proxyForSpace:isoID]);
  NSWindow* homeProxy = [host proxyForSpace:homeID];
  NSWindow* isoProxy = [host proxyForSpace:isoID];
  const NSEdgeInsets in = e.c.webContentsInsets;
  const CGFloat pageW = NSWidth(homeContent.bounds) - in.left - in.right;
  Check(homeContent && isoContent && pageW > 100 && isoContent.hidden &&
            ActiveVisibility(isoB) == content::Visibility::HIDDEN,
        [NSString stringWithFormat:@"shared slide: at rest only Home's page is in the window, Iso's "
                                   @"sleeps (page width %.0f)", pageW]);

  // A finger on the trackpad: the sidebar follows it, so must both pages.
  XNSidebarView* sb = e.c.sidebar;
  [sb testSwipeToRaw:-70];
  Spin(0.15);
  const CGFloat p1 = host.liveSlideProgress;
  SlideViews v1 = ReadSlideViews(homeContent, isoContent);
  Check(host.liveSliding && host.liveSlideTarget == isoID && p1 > 0.05 && p1 < 0.6,
        [NSString stringWithFormat:@"shared slide: mid-gesture (finger down) the live slide runs to "
                                   @"Iso at progress %.2f", p1]);
  NSArray<NSView*>* layers = hw.contentView.subviews;
  const NSUInteger shellAt = [layers indexOfObjectIdenticalTo:e.c.chromeRootView];
  Check(!v1.homeHidden && !v1.isoHidden && !v1.homeMasked && !v1.isoMasked &&
            shellAt != NSNotFound && shellAt > [layers indexOfObjectIdenticalTo:homeContent] &&
            shellAt > [layers indexOfObjectIdenticalTo:isoContent] &&
            ActiveVisibility(isoB) == content::Visibility::VISIBLE,
        [NSString stringWithFormat:@"shared slide: mid-gesture both pages are in the window under "
                                   @"the one shell (its backdrop shows only the page area), and "
                                   @"Iso's page is awake (visibility %@)",
                                   VisName(ActiveVisibility(isoB))]);
  Check(v1.homeX == 0 && v1.isoX == 0 && fabs(v1.IsoWeight() - p1) < 0.01 && v1.LowerOpaque(),
        [NSString stringWithFormat:@"shared slide: mid-gesture the pages stay in place (offsets "
                                   @"%.1f / %.1f) and blend at the sidebar's progress: Iso %.2f "
                                   @"(want %.2f; Iso %@, alphas Home %.2f Iso %.2f)", v1.homeX,
                                   v1.isoX, v1.IsoWeight(), p1, v1.isoAbove ? @"above" : @"below",
                                   v1.homeAlpha, v1.isoAlpha]);
  XNShellState* shellState = e.c.shellState;
  Check(host.shownSpaceID == homeID && xenon::SharedWindowIsShown(homeProxy) &&
            !xenon::SharedWindowIsShown(isoProxy) && shellState.spaceID == homeID &&
            shellState.swipeTarget == SpaceIndex(e.model, @"Iso") &&
            fabs(shellState.swipeProgress - p1) < 0.02 && OneShell(host),
        [NSString stringWithFormat:@"shared slide: mid-gesture Home is still the shown Space for "
                                   @"Chromium (key, active) and the shell's; the shell state holds "
                                   @"the swipe (to %ld at %.2f)", (long)shellState.swipeTarget,
                                   shellState.swipeProgress]);
  {
    // Every engine keeps running while hidden: Iso's page changes its title
    // and Iso's engine mutes it; its store has both and the swipe's
    // neighbour page draws the new title.
    XNChromiumBrowserModel* isoModel = [host modelForSpace:isoID];
    XNTab* isoTab = isoModel.store.activeTab;
    EvalJS(isoB->GetTabStripModel()->GetActiveWebContents(),
           @"document.title = 'xn background title'; document.title");
    if (isoTab) {
      [isoModel toggleMuteForTab:isoTab];
    }
    const bool drawn = WaitFor(^{
      for (XNSidebarTabRow* row in ViewsOfClass(sb.spaceSwipeNeighbourPage,
                                                XNSidebarTabRow.class)) {
        for (NSTextField* field in ViewsOfClass(row, NSTextField.class)) {
          if (row.tab == isoTab && [field.stringValue isEqualToString:@"xn background title"]) {
            return true;
          }
        }
      }
      return false;
    }, 4);
    Check(isoTab && [isoTab.title isEqualToString:@"xn background title"] && isoTab.muted &&
              drawn && host.liveSliding,
          [NSString stringWithFormat:@"shared slide: mid-swipe, Iso's hidden page retitled and "
                                     @"muted: its store has both (\"%@\", muted %d) and the "
                                     @"neighbour page draws the title (%d)",
                                     isoTab.title, isoTab.muted, drawn]);
    if (isoTab) {
      [isoModel toggleMuteForTab:isoTab];
    }
  }
  [sb testSwipeToRaw:-150];
  Spin(0.1);
  const CGFloat p2 = host.liveSlideProgress;
  SlideViews v2 = ReadSlideViews(homeContent, isoContent);
  Check(p2 > p1 + 0.05 && v2.homeX == 0 && v2.isoX == 0 && fabs(v2.IsoWeight() - p2) < 0.01,
        [NSString stringWithFormat:@"shared slide: the blend follows the finger (progress %.2f to "
                                   @"%.2f, Iso %.2f, no offset)", p1, p2, v2.IsoWeight()]);

  // The finger goes back: cancel. Iso's page leaves and sleeps again.
  [sb testSwipeToRaw:0];
  [sb testReleaseSwipe];
  Spin(0.6);
  SlideViews v3 = ReadSlideViews(homeContent, isoContent);
  Check(!host.liveSliding && host.shownSpaceID == homeID && v3.isoHidden && !v3.homeHidden &&
            v3.homeX == 0 && v3.isoX == 0 && !v3.homeMasked && !v3.isoMasked &&
            v3.homeAlpha == 1 && v3.isoAlpha == 1 &&
            ActiveVisibility(isoB) == content::Visibility::HIDDEN,
        [NSString stringWithFormat:@"shared slide: cancelled, the blend goes back: Home alone and "
                                   @"opaque, Iso hidden and asleep (%@), no mask or alpha left",
                                   VisName(ActiveVisibility(isoB))]);

  // Released mid-way: the spring completes the slide, pages with it; the
  // switch of Chromium's state happens when it lands.
  [sb testSwipeToRaw:-120];
  Spin(0.05);
  [sb testReleaseSwipe];
  int samples = 0, backwards = 0, shownEarly = 0, offBy = 0;
  CGFloat last = 0;
  NSDate* end = [NSDate dateWithTimeIntervalSinceNow:3];
  while (host.liveSliding && [end timeIntervalSinceNow] > 0) {
    const CGFloat p = host.liveSlideProgress;
    SlideViews v = ReadSlideViews(homeContent, isoContent);
    if (p + 0.002 < last) {
      ++backwards;
    }
    if (host.shownSpaceID != homeID) {
      ++shownEarly;
    }
    if (v.homeX != 0 || v.isoX != 0 || fabs(v.IsoWeight() - p) > 0.01 || !v.LowerOpaque()) {
      ++offBy;
    }
    last = p;
    ++samples;
    Spin(0.008);
  }
  bool landed = WaitFor(^{ return host.shownSpaceID == isoID && !host.swapping; }, 5);
  Spin(0.3);
  SlideViews v4 = ReadSlideViews(homeContent, isoContent);
  Check(samples >= 3 && backwards == 0 && shownEarly == 0 && offBy == 0,
        [NSString stringWithFormat:@"shared slide: after release the blend rides the spring to Iso "
                                   @"(%d samples, last progress %.2f, %d backwards, %d with Iso "
                                   @"shown before landing, %d off the sidebar)", samples, last,
                                   backwards, shownEarly, offBy]);
  Check(landed && v4.homeHidden && !v4.isoHidden && v4.homeX == 0 && v4.isoX == 0 &&
            !v4.homeMasked && !v4.isoMasked && v4.isoAlpha == 1 && v4.homeAlpha == 1 &&
            xenon::SharedWindowIsShown(isoProxy) &&
            !xenon::SharedWindowIsShown(homeProxy) && !host.fading,
        @"shared slide: landed on Iso: its page and chrome shown, Home's hidden, no offset, mask, "
        @"alpha or crossfade left");
  Spin(0.5);
  Check(ActiveVisibility(homeB) == content::Visibility::HIDDEN &&
            ActiveVisibility(isoB) == content::Visibility::VISIBLE,
        @"shared slide: Chromium: Iso visible, Home hidden after the landing");
  FollowGroup(e, host);

  // A click on Home's Space dot: the same slide, the pages blend with it.
  const NSInteger homeIndex = SpaceIndex(e.model, @"Home");
  [e.c.sidebar animateToSpaceAtIndex:homeIndex];
  int clickSamples = 0, clickMid = 0, clickWrong = 0;
  end = [NSDate dateWithTimeIntervalSinceNow:3];
  while (host.shownSpaceID != homeID && [end timeIntervalSinceNow] > 0) {
    if (host.liveSliding) {
      const CGFloat p = host.liveSlideProgress;
      SlideViews v = ReadSlideViews(homeContent, isoContent);
      ++clickSamples;
      if (p > 0.15 && p < 0.85) {
        ++clickMid;
      }
      // Home is the incoming page now.
      if (v.homeX != 0 || v.isoX != 0 || fabs((1 - v.IsoWeight()) - p) > 0.01 ||
          !v.LowerOpaque()) {
        ++clickWrong;
      }
    }
    Spin(0.008);
  }
  landed = WaitFor(^{ return host.shownSpaceID == homeID && !host.swapping; }, 5);
  Spin(0.3);
  Check(landed && clickMid >= 2 && clickWrong == 0,
        [NSString stringWithFormat:@"shared slide: a click slide blends the pages with the sidebar "
                                   @"(%d live samples, %d mid-slide, %d off)",
                                   clickSamples, clickMid, clickWrong]);
  FollowGroup(e, host);

  // Cmd+N: the new window's first frame on screen.
  chrome::ExecuteCommand(e.b, IDC_NEW_WINDOW);
  __block XNWindowHost* second = nil;
  bool made = WaitFor(^{
    for (XNWindowHost* h in XNWindowHost.allHosts) {
      if (h != host) {
        second = h;
      }
    }
    return second && second.hostWindow.visible;
  }, 25);
  Spin(1.0);
  Check(made && second.firstShowRecorded && second.firstShowHadChrome && second.firstShowPageOk &&
            WindowOnTestDisplay(second.hostWindow),
        [NSString stringWithFormat:@"shared slide: Cmd+N: the new window came on screen with its "
                                   @"chrome (%d) and its page drawn or covered (%d), on the test "
                                   @"display", second.firstShowHadChrome, second.firstShowPageOk]);
  if (second) {
    [second.hostWindow performClose:nil];
    second = nil;
    WaitFor(^{ return XNWindowHost.allHosts.count == 1; }, 15);
    Spin(0.5);
  }
  SharedSlideRowsAndEmpty(e, host, base);
}

void RunSharedFrames() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: shared-frames (ScreenCaptureKit, the host window only)");
  if (NSProcessInfo.processInfo.environment[@"XN_TEST_CAPTURE_DIR"].length) {
    Note(@"shared frames: SKIPPED, external runner supports still images only");
    return;
  }
  if (!CGPreflightScreenCaptureAccess()) {
    Note(@"shared frames: SKIPPED, this app has no Screen Recording permission (not requested, TCC "
         @"untouched); nothing verified");
    return;
  }
  ResetXenon(e);
  std::string base =
      base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kPageBaseSwitch);
  Check(!base.empty(), @"shared frames: page base given");
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  XNHostWindow* hw = host.hostWindow;
  [e.model renameSpace:e.model.store.space to:@"Home"];
  NSString* red = [@(base.c_str()) stringByAppendingString:@"xn-red.html"];
  NSString* blue = [@(base.c_str()) stringByAppendingString:@"xn-blue.html"];
  OpenURLTab(e, red, "xn-red.html");
  BrowserWindowInterface* isoB = AddSharedSpace(e, host, @"Iso");
  Check(isoB && WindowOnTestDisplay(hw), @"shared frames: two Spaces in one window on the test display");
  OpenURLTab(e, blue, "xn-blue.html");
  Check(SwitchToSpace(e, @"Home"), @"shared frames: Home (red page) shown");
  // Distinct Space themes, so the colour blend across the slide is measurable.
  for (XNSpace* space in e.model.spaceList.spaces) {
    const bool home = [space.name isEqualToString:@"Home"];
    [e.model setBackgroundPoints:@[ XNColorFromHexString(home ? @"#E8A33D" : @"#2FB5A0"),
                                    XNColorFromHexString(home ? @"#D9576B" : @"#3D6FE8"),
                                    XNColorFromHexString(home ? @"#7A3DE8" : @"#1F8F5F") ]
                       patternID:@"none"
                  patternOpacity:0.5
                        forSpace:space];
  }
  Spin(1.0);
  const NSRect page = PageRect(hw);
  Check(!NSIsEmptyRect(page), @"shared frames: the page area is known");

  if (@available(macOS 13.0, *)) {
    XNFrameSink* sink = [[XNFrameSink alloc] init];
    sink.windowSize = hw.frame.size;
    sink.samplePoint = NSMakePoint(NSMidX(page), NSHeight(hw.frame) - NSMidY(page));
    sink.pageMinX = NSMinX(page);
    sink.pageMaxX = NSMaxX(page);
    sink.sidePoint = NSMakePoint(130, 560);
    sink.lightPoints0 = NSMakePoint(30, 28);
    sink.lightPoints1 = NSMakePoint(50, 28);
    sink.lightPoints2 = NSMakePoint(70, 28);
    __block SCWindow* target = nil;
    __block bool listed = false;
    __block NSString* listError = nil;
    [SCShareableContent
        getShareableContentExcludingDesktopWindows:NO
                               onScreenWindowsOnly:NO
                                 completionHandler:^(SCShareableContent* content, NSError* error) {
                                   for (SCWindow* w in content.windows) {
                                     if (w.windowID == (CGWindowID)hw.windowNumber) {
                                       target = w;
                                     }
                                   }
                                   listError = error.localizedDescription;
                                   listed = true;
                                 }];
    WaitFor(^{ return listed; }, 10);
    if (!target) {
      Check(false, [NSString stringWithFormat:@"shared frames: the host window is capturable (%@)",
                                              listError ?: @"not listed"]);
      return;
    }
    SCContentFilter* filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
    SCStreamConfiguration* config = [[SCStreamConfiguration alloc] init];
    config.width = (size_t)NSWidth(hw.frame);
    config.height = (size_t)NSHeight(hw.frame);
    config.minimumFrameInterval = CMTimeMake(1, 60);
    config.pixelFormat = kCVPixelFormatType_32BGRA;
    config.showsCursor = NO;
    config.queueDepth = 8;
    if (@available(macOS 14.0, *)) {
      config.ignoreShadowsSingleWindow = YES;
    }
    SCStream* stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:sink];
    dispatch_queue_t queue = dispatch_queue_create("xenon.selftest.frames", DISPATCH_QUEUE_SERIAL);
    NSError* addError = nil;
    [stream addStreamOutput:sink type:SCStreamOutputTypeScreen sampleHandlerQueue:queue error:&addError];
    __block bool started = false;
    __block NSString* startError = nil;
    [stream startCaptureWithCompletionHandler:^(NSError* error) {
      startError = error.localizedDescription;
      started = true;
    }];
    WaitFor(^{ return started; }, 10);
    const bool gotFrames = !startError && WaitFor(^{ return sink.total > 0; }, 5);
    Check(gotFrames, [NSString stringWithFormat:@"shared frames: capture of the host window started, "
                                                @"frames arrive (%d, %@)", sink.total,
                                                startError ?: addError.localizedDescription ?: @"ok"]);
    if (!gotFrames) {
      return;
    }

    sink.phase = 1;
    Spin(0.25);
    const bool one = SwitchToSpace(e, @"Iso");
    const double swap1 = host.lastRevealTime;
    Spin(0.3);
    sink.phase = 0;
    Spin(0.4);
    sink.phase = 2;
    Spin(0.25);
    const bool two = SwitchToSpace(e, @"Home");
    const double swap2 = host.lastRevealTime;
    Spin(0.3);
    sink.phase = 0;
    Spin(0.4);
    // A finger held mid-way, then going back (cancel): the window shows both
    // pages split where the sidebar is, then Home's alone again.
    sink.phase = 3;
    Spin(0.2);
    [e.c.sidebar testSwipeToRaw:-60];
    Spin(0.05);
    [e.c.sidebar testSwipeToRaw:-130];
    Spin(0.35);
    const CGFloat heldProgress = [XNWindowHost hostOfModel:e.model].liveSlideProgress;
    [e.c.sidebar testSwipeToRaw:0];
    [e.c.sidebar testReleaseSwipe];
    Spin(0.6);
    sink.phase = 0;
    Check(one && two, @"shared frames: the two switches (Home to Iso, Iso to Home) ran");
    __block bool stopped = false;
    [stream stopCaptureWithCompletionHandler:^(NSError*) { stopped = true; }];
    WaitFor(^{ return stopped; }, 10);

    std::vector<CapturedFrame> frames = [sink takeFrames];
    NSString* dir = @"/tmp/xenon-switch-frames";
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:dir
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
    for (int phase = 1; phase <= 2; ++phase) {
      const PageHue from = phase == 1 ? PageHue::kRed : PageHue::kBlue;
      const PageHue to = phase == 1 ? PageHue::kBlue : PageHue::kRed;
      std::vector<CapturedFrame*> fs;
      for (CapturedFrame& f : frames) {
        if (f.phase == phase) {
          fs.push_back(&f);
        }
      }
      const int n = (int)fs.size();
      if (n < 3) {
        Check(false, [NSString stringWithFormat:@"shared frames: switch %d: only %d frames", phase, n]);
        continue;
      }
      // The Spaces' sidebar tints: the first frames (resting on the source
      // Space) and the last ones (the target).
      const CapturedFrame* srcRef = fs.front();
      const CapturedFrame* dstRef = fs.back();
      auto dist = [](const int* a, const int* b) {
        return abs(a[0] - b[0]) + abs(a[1] - b[1]) + abs(a[2] - b[2]);
      };
      const int tintGap = dist(srcRef->side, dstRef->side);
      const int tol = std::max(4, tintGap / 8);
      int bad = 0, backwards = 0, noLights = 0, blended = 0, maxCorner = 0;
      int mismatchLanded = 0;   // The target's sidebar next to the source's page.
      int mismatchSource = 0;   // The source's sidebar next to the target's page.
      int firstMixed = -1, firstTo = -1, lastMixed = -1, landed = -1;
      int minLight = 1000;
      std::string hues;
      // Live slide: frames whose page row shows both pages, the worst gap
      // between the row's split and the sidebar's colour blend, and frames
      // with the incoming page on the wrong side.
      // Live blend: frames whose page is a mix of the two (in place), the
      // worst gap between the page's mix and the sidebar's colour blend,
      // frames where the page row is not uniform (a page moved or split).
      int blendFrames = 0, offsetFrames = 0, overSidebar = 0, worstSpread = 0;
      double worstLock = 0;
      // The page's own colours (first frame: the source, last: the target); a
      // sample near neither is a crossfade frame.
      const int srcPage[3] = {srcRef->r, srcRef->g, srcRef->b};
      const int dstPage[3] = {dstRef->r, dstRef->g, dstRef->b};
      for (int i = 0; i < n; ++i) {
        CapturedFrame& f = *fs[i];
        const int pageRgb[3] = {f.r, f.g, f.b};
        if (f.hue != PageHue::kBlank) {
          f.hue = dist(pageRgb, srcPage) <= 18 ? from
                  : dist(pageRgb, dstPage) <= 18 ? to : PageHue::kOther;
        }
        hues += HueName(f.hue);
        if (f.hue == PageHue::kBlank) {
          ++bad;
        }
        const int dFrom = dist(f.side, srcRef->side);
        const int dTo = dist(f.side, dstRef->side);
        const bool sideSrc = dFrom <= tol;
        const bool sideDst = dTo <= tol;
        if (!sideSrc && !sideDst && dFrom < tintGap + tol && dTo < tintGap + tol) {
          ++blended;
        }
        // The slide landed: the colour blend reaches the target Space's exactly
        // (progress 1) in the same run-loop turn the sidebar and the model
        // settle, and stays.
        if (landed < 0 && dTo <= 1) {
          landed = i;
        }
        if (landed >= 0 && f.hue == from) {
          ++mismatchLanded;
        }
        // The new page already shown while the sidebar is still far (over a
        // quarter of the blend) from the new Space.
        if (f.hue == to && dTo > tintGap * 3 / 4) {
          ++mismatchSource;
        }
        if (HueOf(f.side[0], f.side[1], f.side[2]) == PageHue::kRed ||
            HueOf(f.side[0], f.side[1], f.side[2]) == PageHue::kBlue) {
          ++overSidebar;  // A page drawn over the sidebar (unclipped).
        }
        if (f.hue != PageHue::kBlank && tintGap >= 20) {
          const int dSrc = dist(pageRgb, srcPage);
          const int dDst = dist(pageRgb, dstPage);
          const double pageFrac = (double)dSrc / std::max(1, dSrc + dDst);
          const double tintFrac =
              std::clamp((double)dFrom / std::max(1, dFrom + dTo), 0.0, 1.0);
          worstLock = std::max(worstLock, fabs(pageFrac - tintFrac));
          if (pageFrac > 0.1 && pageFrac < 0.9) {
            ++blendFrames;
          }
        }
        worstSpread = std::max(worstSpread, f.rowSpread);
        if (f.rowSpread > 24) {
          ++offsetFrames;
        }
        if (f.hue != from && f.hue != to && firstMixed < 0) {
          firstMixed = i;
        }
        if (f.hue != from && f.hue != to) {
          lastMixed = i;
        }
        if (f.hue == to && firstTo < 0) {
          firstTo = i;
        }
        if (f.hue == from && firstTo >= 0) {
          ++backwards;
        }
        if (f.hue == from && firstMixed >= 0) {
          ++backwards;
        }
        for (int k = 0; k < 3; ++k) {
          minLight = std::min(minLight, f.lights[k]);
        }
        maxCorner = std::max(maxCorner, f.corner);
        if (std::min({f.lights[0], f.lights[1], f.lights[2]}) < 12) {
          ++noLights;
        }
        if (f.image) {
          SavePNG(f.image, [NSString stringWithFormat:@"%@/switch%d_%03d.png", dir, phase, i]);
        }
      }
      const double span = fs.back()->time - fs.front()->time;
      const double fadeMs =
          firstMixed >= 0 && firstTo >= 0 ? (fs[firstTo]->time - fs[firstMixed]->time) * 1000 : 0;
      Note([NSString stringWithFormat:@"shared frames: switch %d: %d frames over %.2f s (%.0f fps), "
                                      @"page centre by frame: %s", phase, n, span,
                                      span > 0 ? (n - 1) / span : 0.0, hues.c_str()]);
      Note([NSString stringWithFormat:@"shared frames: switch %d: slide lands at frame %d, the "
                                      @"page starts changing at %d, is the new one at %d (crossfade "
                                      @"%.0f ms, %d mixed frame(s)); sidebar tint gap %d (tolerance "
                                      @"%d), %d blended frame(s); weakest traffic light contrast %d",
                                      phase, landed, firstMixed, firstTo, fadeMs,
                                      firstMixed >= 0 ? lastMixed - firstMixed + 1 : 0, tintGap, tol,
                                      blended, minLight]);
      Check(tintGap >= 20, [NSString stringWithFormat:@"shared frames: switch %d: the two Spaces' "
                                                      @"sidebar tints differ (gap %d)", phase, tintGap]);
      Check(n >= 3 && bad == 0 && backwards == 0 && firstTo >= 0 && fs.front()->hue == from,
            [NSString stringWithFormat:@"shared frames: switch %d: %d frames, no blank / white "
                                       @"page frame (%d), the page goes %s to %s once through the "
                                       @"crossfade, never back (%d)", phase, n, bad,
                                       phase == 1 ? "red" : "blue", phase == 1 ? "blue" : "red",
                                       backwards]);
      // Sidebar, toolbar and page change as one unit: once the sidebar has
      // landed the old page may show for a frame or two only, and the new
      // page never shows beside the old sidebar. The crossfade is a short
      // one, ending within a quarter second.
      Check(mismatchLanded <= 2 && mismatchSource == 0,
            [NSString stringWithFormat:@"shared frames: switch %d: sidebar and page agree: the new "
                                       @"sidebar next to the old page in %d frame(s) (max 2), the "
                                       @"old sidebar next to the new page in %d", phase,
                                       mismatchLanded, mismatchSource]);
      Note([NSString stringWithFormat:@"shared frames: switch %d: %d frame(s) show the two pages "
                                      @"blended; worst gap between the page's mix and the sidebar's "
                                      @"colour blend %.2f; widest page row range %d", phase,
                                      blendFrames, worstLock, worstSpread]);
      Check(blendFrames >= 2,
            [NSString stringWithFormat:@"shared frames: switch %d: the pages blend with the sidebar's "
                                       @"slide (%d mixed frame(s), at least 2)", phase, blendFrames]);
      Check(offsetFrames == 0,
            [NSString stringWithFormat:@"shared frames: switch %d: the pages stay in place: the page "
                                       @"row is uniform in every frame, no offset or seam (%d "
                                       @"frame(s) not, widest range %d, at most 24)", phase,
                                       offsetFrames, worstSpread]);
      Check(overSidebar == 0,
            [NSString stringWithFormat:@"shared frames: switch %d: the blended pages stay inside the "
                                       @"page area, never over the sidebar (%d frame(s))", phase,
                                       overSidebar]);
      Check(worstLock <= 0.25,
            [NSString stringWithFormat:@"shared frames: switch %d: the page's mix follows the "
                                       @"sidebar's progress in every frame (worst gap %.2f, at most "
                                       @"0.25)", phase, worstLock]);
      // The live blend spans the slide (its mixed frames are checked above);
      // the fallback crossfade must stay short.
      Check(blendFrames > 0 || firstMixed < 0 || fadeMs <= 250,
            [NSString stringWithFormat:@"shared frames: switch %d: the page crossfade lasts %.0f ms "
                                       @"(at most 250)", phase, fadeMs]);
      // The spring's first half takes about 3 display frames and the
      // capture runs at 43 to 55 fps, so few in-between frames are caught
      // here; the held finger below checks the blend at rest mid-way.
      Check(blended >= 1,
            [NSString stringWithFormat:@"shared frames: switch %d: the Space colour blends across "
                                       @"the slide (%d in-between frames)", phase, blended]);
      {
        auto diff = [](const std::vector<float>& a, const std::vector<float>& b) {
          if (a.size() != b.size() || a.empty()) {
            return 1e9;
          }
          double acc = 0;
          for (size_t k = 0; k < a.size(); ++k) {
            acc += fabs(a[k] - b[k]);
          }
          return acc / a.size();
        };
        // Sidebar: from the swap on, only the incoming Space's, at rest.
        // Omnibox text: always the outgoing or the incoming one, never a mix.
        double worstSide = 0, worstOmni = 0, refGap = diff(fs.front()->omniLuma, fs.back()->omniLuma);
        // The chrome swaps when the slide lands (live slide) or when the
        // page crossfade starts (the fallback path), whichever is first.
        // The first frame captured after the views swapped (three display
        // frames of slack: the window server and the new chrome's glass
        // backdrop settle a frame or two after the swap; measured up to 2.2
        // at +30 ms, 0 to 1.4 after).
        int firstSwapped = n;
        const double swapAt = phase == 1 ? swap1 : swap2;
        for (int i = 0; i < n; ++i) {
          if (fs[i]->time > swapAt + 0.05) {
            firstSwapped = i;
            break;
          }
        }
        for (int i = 0; i < n; ++i) {
          worstOmni = std::max(worstOmni, std::min(diff(fs[i]->omniLuma, fs.front()->omniLuma),
                                                   diff(fs[i]->omniLuma, fs.back()->omniLuma)));
          if (i >= firstSwapped) {
            worstSide = std::max(worstSide, diff(fs[i]->sideLuma, fs.back()->sideLuma));
          }
        }
        Note([NSString stringWithFormat:@"shared frames: switch %d: sidebar vs incoming after the "
                                        @"swap %.2f, omnibox vs nearest reference %.2f (the two "
                                        @"differ by %.2f)", phase, worstSide, worstOmni, refGap]);
        Check(worstSide <= 1.5,
              [NSString stringWithFormat:@"shared frames: switch %d: from the swap on the sidebar "
                                         @"is only the incoming Space's (worst difference %.2f, at "
                                         @"most 1.5)", phase, worstSide]);
        Check(worstOmni <= 1.5,
              [NSString stringWithFormat:@"shared frames: switch %d: the omnibox text is always one "
                                         @"Space's, never a blend (worst %.2f, at most 1.5)", phase,
                                         worstOmni]);
      }
      Check(maxCorner <= 8,
            [NSString stringWithFormat:@"shared frames: switch %d: the window's top-left corner "
                                       @"stays clean in every frame (largest deviation %d, at most "
                                       @"8)", phase, maxCorner]);
      Check(noLights == 0,
            [NSString stringWithFormat:@"shared frames: switch %d: the traffic lights are drawn in "
                                       @"every frame (%d without, weakest contrast %d)", phase,
                                       noLights, minLight]);
    }
    {
      // The held finger (phase 3): Home red, Iso blue blended in at the
      // held progress, the page uniform across its row (no offset).
      int held = 0, heldMixed = 0, heldOff = 0, heldSpread = 0, blank = 0;
      int endRed = 0, tintMoved = 0;
      const int* restTint = nullptr;
      double heldMix = 0;
      std::string mixes;
      const int red[3] = {220, 40, 40}, blue[3] = {41, 79, 219};
      auto dist = [](const int* a, const int* b) {
        return abs(a[0] - b[0]) + abs(a[1] - b[1]) + abs(a[2] - b[2]);
      };
      for (CapturedFrame& f : frames) {
        if (f.phase != 3) {
          continue;
        }
        ++held;
        if (f.hue == PageHue::kBlank) {
          ++blank;
        }
        const int rgb[3] = {f.r, f.g, f.b};
        const double mix = (double)dist(rgb, red) / std::max(1, dist(rgb, red) + dist(rgb, blue));
        if (!restTint) {
          restTint = f.side;
        }
        if (mix > 0.25 && mix < 0.75) {
          if (dist(f.side, restTint) >= 10) {
            ++tintMoved;  // The sidebar's colour blend held mid-way too.
          }
          ++heldMixed;
          heldMix = mix;
          if (fabs(mix - heldProgress) > 0.15) {
            ++heldOff;
          }
        }
        heldSpread = std::max(heldSpread, f.rowSpread);
        char buf[16];
        snprintf(buf, sizeof(buf), "%.2f ", mix);
        mixes += buf;
        endRed = f.rowRed;
      }
      Note([NSString stringWithFormat:@"shared frames: held finger at progress %.2f: %d frames, "
                                      @"Iso's share of the page by frame: %s", heldProgress, held,
                                      mixes.c_str()]);
      Check(tintMoved >= 5,
            [NSString stringWithFormat:@"shared frames: mid-gesture the Space colour is blended "
                                       @"with the page (%d of %d mixed frames)", tintMoved,
                                       heldMixed]);
      Check(held >= 10 && heldMixed >= 5 && heldOff == 0 && heldSpread <= 24 && blank == 0 &&
                endRed >= 44,
            [NSString stringWithFormat:@"shared frames: mid-gesture (finger held) the page area shows "
                                       @"Home's page and Iso's blended at the sidebar's progress "
                                       @"(%d of %d frames mixed, last %.2f, %d off), in place (row "
                                       @"range %d), then Home alone after the cancel (%d of 48 red, "
                                       @"%d blank)", heldMixed, held, heldMix, heldOff, heldSpread,
                                       endRed, blank]);
    }
    for (CapturedFrame& f : frames) {
      if (f.image) {
        CGImageRelease(f.image);
      }
    }
    Note([NSString stringWithFormat:@"shared frames: PNGs in %@", dir]);
  } else {
    Note(@"shared frames: SKIPPED, ScreenCaptureKit needs macOS 13");
  }
}


// Cmd+N makes a second window with every Space; closing a window closes all
// its Spaces' Browsers.
// Pointer traffic as AppKit sends it while the mouse moves over the shared
// window: a mouse-moved event to the window, then -cursorUpdate: (the
// NSTrackingCursorUpdate path: Chromium's BridgedContentView tracking area,
// through CrTrackingAreaOwnerProxy) to every live cursor-update area under
// the point. A cursor update nobody handles goes up the responder chain; from
// a view outside the window's content view NSThemeFrame forwards it to
// [contentView hitTest:]'s answer, so that answer must lie inside the content
// view (else it loops until the stack runs out: the owner's 2026-11-27 crash).
// Returns the number of points where that contract is broken.
int g_cursor_updates = 0;  // Cursor updates sent (the sweep reached an area).
int SweepPointer(XNWindowHost* host, NSMutableArray<NSString*>* bad) {
  XNHostWindow* hw = host.hostWindow;
  NSView* cv = hw.contentView;
  NSView* frame = cv.superview;
  if (!hw.visible || !cv || !frame) {
    return 0;
  }
  NSMutableArray<NSValue*>* points = [NSMutableArray array];
  if (XenonWindow* xw = host.shownWindow) {
    XNBrowserWindowController* c = xw->controller();
    for (NSView* v in @[ c.sidebar, c.toolbar, c.webContentsContainer ]) {
      if (v.window == hw && !v.hiddenOrHasHiddenAncestor) {
        [points addObject:[NSValue valueWithPoint:CenterInWindow(v)]];
      }
    }
  }
  const NSRect b = cv.bounds;
  for (int i = 0; i < 6; ++i) {
    for (int j = 0; j < 4; ++j) {
      [points addObject:[NSValue valueWithPoint:NSMakePoint(NSMinX(b) + (i + 0.5) * NSWidth(b) / 6,
                                                            NSMinY(b) + (j + 0.5) * NSHeight(b) / 4)]];
    }
  }
  int broken = 0;
  for (NSValue* value in points) {
    const NSPoint p = value.pointValue;
    NSView* hit = [cv hitTest:[frame convertPoint:p fromView:nil]];
    if (hit && ![hit isDescendantOf:cv]) {
      ++broken;
      if (bad.count < 4) {
        [bad addObject:[NSString stringWithFormat:@"%@ -> %@ (outside the content view)",
                                                  NSStringFromPoint(p), hit.className]];
      }
      // Still sent: AppKit would (this is what overflowed the stack).
    }
    [hw sendEvent:MouseEvent(hw, NSEventTypeMouseMoved, p)];
    NSMutableArray<NSTrackingArea*>* areas = [NSMutableArray array];
    NSMutableArray<NSView*>* stack = [NSMutableArray arrayWithObject:frame];
    while (stack.count) {
      NSView* v = stack.lastObject;
      [stack removeLastObject];
      if (v.hidden) {
        continue;
      }
      [stack addObjectsFromArray:v.subviews];
      for (NSTrackingArea* a in v.trackingAreas) {
        if (!(a.options & NSTrackingCursorUpdate)) {
          continue;
        }
        const NSRect r = (a.options & NSTrackingInVisibleRect) ? v.visibleRect : a.rect;
        if (NSPointInRect([v convertPoint:p fromView:nil], r)) {
          [areas addObject:a];
        }
      }
    }
    for (NSTrackingArea* a in areas) {
      NSEvent* update = [NSEvent enterExitEventWithType:NSEventTypeCursorUpdate
                                               location:p
                                          modifierFlags:0
                                              timestamp:NSProcessInfo.processInfo.systemUptime
                                           windowNumber:hw.windowNumber
                                                context:nil
                                            eventNumber:0
                                         trackingNumber:(NSInteger)(__bridge void*)a
                                               userData:nil];
      [hw sendEvent:update];
      [a.owner cursorUpdate:update];
      ++g_cursor_updates;
    }
  }
  return broken;
}

void CheckSweep(XNWindowHost* host, NSString* label) {
  NSMutableArray<NSString*>* bad = [NSMutableArray array];
  const int before = g_cursor_updates;
  const int broken = SweepPointer(host, bad);
  const bool minimised = host.hostWindow.miniaturized || !host.hostWindow.visible;
  Check(broken == 0 && (minimised || g_cursor_updates > before),
        [NSString stringWithFormat:@"%@: mouse moves and cursor updates (%d sent) over sidebar, "
                                   @"toolbar and page reach only the content view's own views "
                                   @"(%d bad: %@)", label, g_cursor_updates - before, broken,
                                   [bad componentsJoinedByString:@"; "]]);
}

// Switches to |name| through the sidebar while the pointer keeps moving.
bool SwitchSweeping(Env& e, XNWindowHost* host, NSString* name, int* broken) {
  NSInteger index = SpaceIndex(e.model, name);
  if (index < 0) {
    return false;
  }
  const NSInteger target = e.model.spaceList.spaces[index].identifier;
  [e.c.sidebar animateToSpaceAtIndex:index];
  NSMutableArray<NSString*>* bad = [NSMutableArray array];
  NSDate* end = [NSDate dateWithTimeIntervalSinceNow:20];
  bool ok = false;
  int sweeps = 0;
  while ([end timeIntervalSinceNow] > 0) {
    *broken += SweepPointer(host, bad);
    ++sweeps;
    if (host.shownSpaceID == target && !host.swapping && sweeps > 10) {
      ok = true;
      break;
    }
    Spin(0.02);
  }
  Spin(0.3);
  FollowGroup(e, host);
  return ok && e.model.spaceID == target;
}

void RunSharedPointer() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: shared-pointer (real pointer traffic over the shared window)");
  ResetXenon(e);
  std::string base =
      base::CommandLine::ForCurrentProcess()->GetSwitchValueASCII(kPageBaseSwitch);
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  XNHostWindow* hw = host.hostWindow;
  Check(host && hw && WindowOnTestDisplay(hw), @"shared pointer: the shared window is up");
  if (!host) {
    return;
  }
  [e.model renameSpace:e.model.store.space to:@"Home"];
  if (!base.empty()) {
    OpenURLTab(e, [@(base.c_str()) stringByAppendingString:@"xn-popup.html"], "xn-popup.html");
  }
  CheckSweep(host, @"shared pointer (one Space)");
  BrowserWindowInterface* isoB = AddSharedSpace(e, host, @"Iso");
  BrowserWindowInterface* thirdB = AddSharedSpace(e, host, @"Third");
  BrowserWindowInterface* fourthB = AddSharedSpace(e, host, @"Fourth");
  Check(isoB && thirdB && fourthB && host.memberWindows.count == 4,
        @"shared pointer: four Spaces share the window");
  if (!isoB || !thirdB || !fourthB) {
    return;
  }
  CheckSweep(host, @"shared pointer (four Spaces, Fourth shown)");
  for (NSString* name in @[ @"Home", @"Iso", @"Third", @"Fourth", @"Home" ]) {
    int broken = 0;
    bool ok = SwitchSweeping(e, host, name, &broken);
    Check(ok && broken == 0,
          [NSString stringWithFormat:@"shared pointer: switch to %@ with the pointer moving "
                                     @"(switched %d, %d bad points)", name, ok, broken]);
    CheckSweep(host, [NSString stringWithFormat:@"shared pointer (after the switch to %@)", name]);
  }

  // Every Space hidden (minimised window) and shown again.
  e.b->GetWindow()->Minimize();
  bool mini = WaitFor(^{ return (bool)hw.miniaturized; }, 5);
  CheckSweep(host, @"shared pointer (minimised)");
  isoB->GetWindow()->Restore();
  bool back = WaitFor(^{ return !hw.miniaturized && hw.visible; }, 5);
  Spin(0.8);
  Check(mini && back, @"shared pointer: minimise and restore");
  CheckSweep(host, @"shared pointer (restored)");

  // The shown Space's Browser goes and is made again (its last tab closed).
  {
    Check(SwitchToSpace(e, @"Iso"), @"shared pointer: on Iso");
    BrowserWindowInterface* oldIso = e.b;
    TabStripModel* strip = oldIso->GetTabStripModel();
    while (strip->count() > 1) {
      strip->CloseWebContentsAt(strip->count() - 1, TabCloseTypes::CLOSE_NONE);
      Spin(0.1);
    }
    strip->CloseWebContentsAt(0, TabCloseTypes::CLOSE_NONE);
    NSMutableArray<NSString*>* bad = [NSMutableArray array];
    int broken = 0;
    NSDate* end = [NSDate dateWithTimeIntervalSinceNow:15];
    bool again = false;
    while ([end timeIntervalSinceNow] > 0) {
      broken += SweepPointer(host, bad);
      if (host.shownWindow && host.shownWindow->browser() != oldIso && !host.swapping) {
        again = true;
        break;
      }
      Spin(0.02);
    }
    Spin(0.8);
    FollowGroup(e, host);
    Check(again && broken == 0,
          [NSString stringWithFormat:@"shared pointer: Iso's Browser closes and is made again with "
                                     @"the pointer moving (%d bad: %@)", broken,
                                     [bad componentsJoinedByString:@"; "]]);
    CheckSweep(host, @"shared pointer (Iso made again)");
  }

  // Deleting the shown Space, then a hidden one.
  {
    Check(SwitchToSpace(e, @"Third"), @"shared pointer: on Third");
    XNStoredSpace* third = RegisteredSpaceNamed(@"Third");
    [e.c performDeleteSpace:e.model.store.space];
    int broken = 0;
    NSMutableArray<NSString*>* bad = [NSMutableArray array];
    NSDate* end = [NSDate dateWithTimeIntervalSinceNow:15];
    bool gone = false;
    while ([end timeIntervalSinceNow] > 0) {
      broken += SweepPointer(host, bad);
      if (![XNSpaceRegistry.shared spaceWithID:third.identifier] && host.shownSpaceID &&
          host.shownSpaceID != third.identifier && !host.swapping &&
          host.memberWindows.count == 3) {
        gone = true;
        break;
      }
      Spin(0.02);
    }
    Spin(0.8);
    FollowGroup(e, host);
    Check(gone && broken == 0,
          [NSString stringWithFormat:@"shared pointer: deleting the shown Space with the pointer "
                                     @"moving (%d bad: %@)", broken,
                                     [bad componentsJoinedByString:@"; "]]);
    CheckSweep(host, @"shared pointer (after deleting the shown Space)");
    XNStoredSpace* hidden = nil;
    for (XNStoredSpace* s in XNSpaceRegistry.shared.spaces) {
      if (s.identifier != host.shownSpaceID) hidden = s;
    }
    [XNSpaceRegistry.shared removeSpace:hidden.identifier];
    WaitFor(^{ return host.memberWindows.count == 2; }, 15);
    Spin(0.5);
    CheckSweep(host, @"shared pointer (after deleting a hidden Space)");
  }
  Check(OnScreenAppWindows().count == 1, @"shared pointer: still one native window");
}

void RunSharedClose() {
  // On-screen window lists and renderer visibility need an awake display.
  GapIfDisplayAsleep asleepGap;
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: shared-close");
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  NSWindow* hw = host.hostWindow;
  BrowserWindowInterface* isoB = AddSharedSpace(e, host, @"Iso");
  BrowserWindowInterface* thirdB = AddSharedSpace(e, host, @"Third");
  Check(isoB && thirdB && GetAllBrowserWindowInterfaces().size() == 3 &&
            host.memberWindows.count == 3,
        @"shared close: three Browsers (three profiles) share the window");
  {
    // Memory per Space (docs/xenon-decisions.md, lazy members): the page
    // process of each Space's tab, for a measurement from outside.
    NSMutableArray* pids = [NSMutableArray array];
    for (NSValue* v in host.memberWindows) {
      auto* w = static_cast<XenonWindow*>(v.pointerValue);
      content::WebContents* wc = w->browser()->GetTabStripModel()->GetActiveWebContents();
      if (wc && wc->GetPrimaryMainFrame()->GetProcess()->GetProcess().IsValid()) {
        [pids addObject:@(wc->GetPrimaryMainFrame()->GetProcess()->GetProcess().Pid())];
      }
    }
    Note([NSString stringWithFormat:@"memory: page processes %@", [pids componentsJoinedByString:@","]]);
  }

  // Cmd+N: a new window with every Space.
  chrome::ExecuteCommand(e.b, IDC_NEW_WINDOW);
  __block XNWindowHost* second = nil;
  bool made = WaitFor(^{
    for (XNWindowHost* h in XNWindowHost.allHosts) {
      if (h != host) {
        second = h;
      }
    }
    if (!second || second.memberWindows.count != 3) {
      return false;
    }
    for (XNStoredSpace* s in XNSpaceRegistry.shared.spaces) {
      if (![second isSpaceReady:s.identifier]) {
        return false;
      }
    }
    return true;
  }, 25);
  Spin(1.0);
  Check(made && second.hostWindow != hw && second.hostWindow.visible &&
            OnScreenAppWindows().count == 2 && WindowOnTestDisplay(second.hostWindow),
        [NSString stringWithFormat:@"shared close: Cmd+N opens a second window with every Space "
                                   @"(%lu members, %lu windows on screen)",
                                   (unsigned long)second.memberWindows.count,
                                   (unsigned long)OnScreenAppWindows().count]);
  Check(second.shownWindow && second.shownWindow->browser()->GetProfile() == e.b->GetProfile(),
        @"shared close: the new window shows the Space Cmd+N came from");
  if (second) {
    CheckProxiesInvisible(second, @"shared close (second window)");
    // The user closes the second window (its close button).
    __weak NSWindow* weakSecond = second.hostWindow;
    [second.hostWindow performClose:nil];
    second = nil;
    bool closed = WaitFor(^{
      return XNWindowHost.allHosts.count == 1 && GetAllBrowserWindowInterfaces().size() == 3;
    }, 15);
    Spin(1.0);
    Check(closed && !weakSecond.visible && OnScreenAppWindows().count == 1 && hw.visible &&
              host.memberWindows.count == 3,
          [NSString stringWithFormat:@"shared close: closing the second window closes its three "
                                     @"Browsers; the first window keeps its Spaces (%zu Browsers)",
                                     GetAllBrowserWindowInterfaces().size()]);
  }

  // Close Window (Cmd+Shift+W) from the shown Space closes the whole window.
  NSWindow* isoOwn = OwnNSWindow(isoB);
  __weak NSWindow* weakHost = hw;
  __weak NSWindow* weakProxy = isoOwn;
  BrowserWindowInterface* shown = e.b;
  isoOwn = nil;
  hw = nil;
  host = nil;
  e = Env();
  chrome::ExecuteCommand(shown, IDC_CLOSE_WINDOW);
  bool closed = WaitFor(^{ return GetAllBrowserWindowInterfaces().empty(); }, 15);
  Spin(1.0);
  Check(closed, [NSString stringWithFormat:@"shared close: Close Window closes every Space's Browser "
                                           @"(%zu left)", GetAllBrowserWindowInterfaces().size()]);
  Check(OnScreenAppWindows().count == 0 && !weakProxy.visible && !weakHost.visible &&
            XNWindowHost.allHosts.count == 0,
        @"shared close: no window left on screen");
}

// The NSAlert sheet on |window| whose title starts with |prefix|.
NSAlert* CloseSheet(NSWindow* window, NSString* prefix) {
  __block NSAlert* found = nil;
  WaitFor(^{
    NSWindow* sheet = window.attachedSheet;
    if ([sheet.delegate isKindOfClass:NSAlert.class] &&
        [((NSAlert*)sheet.delegate).messageText hasPrefix:prefix]) {
      found = (NSAlert*)sheet.delegate;
    }
    return found != nil;
  }, 8);
  Spin(0.4);
  return found;
}

// Closing the window: pages that ask to stay (beforeunload) ask first, each
// shown while it asks; then the tab count; then every tab of every Space ends,
// unpinned tabs for good, pinned ones only closed.
void RunCloseProcs() {
  Env e;
  if (!MakeEnv(&e)) {
    return;
  }
  Note(@"scenario: close-procs");
  XNShellState.warnsBeforeClosingWindow = YES;
  XNWindowHost* host = [XNWindowHost hostOfModel:e.model];
  NSWindow* hw = host.hostWindow;
  BrowserWindowInterface* firstB = e.b;
  Profile* firstProfile = e.b->GetProfile();
  XNChromiumBrowserModel* firstModel = e.model;
  const NSInteger firstID = host.shownSpaceID;
  BrowserWindowInterface* secondB = AddSharedSpace(e, host, @"Hidden");
  Check(secondB && secondB != firstB && host.memberWindows.count == 2,
        @"close: two Spaces share the window");
  if (!secondB) {
    return;
  }
  Profile* secondProfile = secondB->GetProfile();
  const NSInteger secondID = host.shownSpaceID;
  // Their saved tabs are read after the windows are gone.
  ScopedProfileKeepAlive keepFirst(firstProfile, ProfileKeepAliveOrigin::kProfileCreationFlow);
  ScopedProfileKeepAlive keepSecond(secondProfile, ProfileKeepAliveOrigin::kProfileCreationFlow);
  NSMutableArray<NSNumber*>* pids = [NSMutableArray array];
  std::vector<content::WebContents*> asking;
  for (BrowserWindowInterface* b : {firstB, secondB}) {
    for (int kind = 0; kind < 3; ++kind) {  // Asks to stay, pinned, plain.
      const char* const page =
          kind == 0 ? "data:text/html,<title>stay</title><script>onbeforeunload=e=>{"
                      "e.preventDefault();return 'x'}</script>stay"
          : kind == 1 ? "data:text/html,<title>pin</title>pin"
                      : "data:text/html,<title>plain</title>plain";
      b->GetTabStripModel()->delegate()->AddTabAt(GURL(page), -1, true);
      content::WebContents* wc = b->GetTabStripModel()->GetActiveWebContents();
      WaitFor(^{ return !wc->IsLoading(); }, 10);
      Spin(0.3);
      if (kind == 0) {
        RunJS(wc, @"document.body.dataset.used = 1", /*gesture=*/true);
        asking.push_back(wc);
      } else if (kind == 1) {
        XNChromiumBrowserModel* m = [host modelForSpace:b == firstB ? firstID : secondID];
        Env pin = e;
        pin.model = m;
        PinTab(pin, m.store.activeTab);
      }
      const base::Process& process = wc->GetPrimaryMainFrame()->GetProcess()->GetProcess();
      if (process.IsValid()) {
        [pids addObject:@(process.Pid())];
      }
    }
  }
  Check(pids.count == 6, @"close: six live pages");
  const NSUInteger unpinned =
      firstModel.unpinnedTabCount + [host modelForSpace:secondID].unpinnedTabCount;
  Check(unpinned >= 4, [NSString stringWithFormat:@"close: %lu unpinned tabs", (unsigned long)unpinned]);

  // The shown Space's page asks first, in front, on the window.
  [hw performClose:nil];
  NSAlert* leave = CloseSheet(hw, @"Leave");
  Check(leave && host.shownSpaceID == secondID &&
            secondB->GetTabStripModel()->GetActiveWebContents() == asking[1],
        @"close: the shown Space's page is shown and asks on the window");
  Snapshot(hw, @"close-leave");
  if (!leave) {
    return;
  }
  CompatClickAlert(leave, @"Cancel");
  Spin(1);
  Check(!hw.attachedSheet && hw.visible && GetAllBrowserWindowInterfaces().size() == 2 &&
            host.shownSpaceID == secondID,
        @"close: staying keeps the window, on that page");

  // Leave: the hidden Space's page is shown next and asks.
  auto leaveBoth = ^{
    [hw performClose:nil];
    NSAlert* one = CloseSheet(hw, @"Leave");
    const bool firstOk = one != nil;
    const bool shownFirst = host.shownSpaceID == secondID;
    if (one) CompatClickAlert(one, @"Leave");
    WaitFor(^{ return hw.attachedSheet != one.window; }, 5);
    NSAlert* two = CloseSheet(hw, @"Leave");
    WaitFor(^{ return host.shownSpaceID != 0 && !host.swapping; }, 5);
    const NSInteger now = host.shownSpaceID;
    const NSInteger other = shownFirst ? firstID : secondID;
    TabStripModel* strip = (shownFirst ? firstB : secondB)->GetTabStripModel();
    Check(firstOk && two && now == other &&
              strip->GetActiveWebContents() == asking[shownFirst ? 0 : 1],
          [NSString stringWithFormat:@"close: the other Space's page is shown and asks next "
                                     @"(Space %ld, want %ld)", (long)now, (long)other]);
    if (two) CompatClickAlert(two, @"Leave");
    WaitFor(^{ return hw.attachedSheet != two.window; }, 5);
  };
  leaveBoth();
  NSString* want = [NSString stringWithFormat:@"Close window and %lu tabs?", (unsigned long)unpinned];
  NSAlert* count = CloseSheet(hw, @"Close window");
  Check(count && [count.messageText isEqualToString:want] && count.showsSuppressionButton,
        [NSString stringWithFormat:@"close: then the tab count, with a tick box ('%@')",
                                   count.messageText]);
  Snapshot(hw, @"close-count");
  if (!count) {
    return;
  }
  CompatClickAlert(count, @"Cancel");
  Spin(1);
  int alive = 0;
  for (NSNumber* pid in pids) {
    alive += kill(pid.intValue, 0) == 0;
  }
  Check(hw.visible && !hw.attachedSheet && alive == 6 && XNShellState.warnsBeforeClosingWindow &&
            GetAllBrowserWindowInterfaces().size() == 2,
        [NSString stringWithFormat:@"close: Cancel keeps the window and every page (%d)", alive]);

  // For real, with the tick.
  leaveBoth();
  count = CloseSheet(hw, @"Close window");
  Check(count != nil, @"close: asks again after Cancel");
  if (!count) {
    return;
  }
  count.suppressionButton.state = NSControlStateValueOn;
  __weak NSWindow* weakHost = hw;
  CompatClickAlert(count, @"Close");
  host = nil;
  firstModel = nil;
  e = Env();
  bool closed = WaitFor(^{
    return GetAllBrowserWindowInterfaces().empty() && XNWindowHost.allHosts.count == 0 &&
           !weakHost.visible;
  }, 12);
  Check(closed, [NSString stringWithFormat:@"close: the window and every Space's Browser are gone "
                                           @"(%zu Browsers, %lu windows left, visible %d)",
                                           GetAllBrowserWindowInterfaces().size(),
                                           (unsigned long)XNWindowHost.allHosts.count,
                                           (int)weakHost.visible]);
  auto left = ^{
    int n = 0;
    for (NSNumber* pid in pids) {
      n += kill(pid.intValue, 0) == 0;
    }
    return n;
  };
  WaitFor(^{ return left() == 0; }, 8);
  Check(left() == 0, [NSString stringWithFormat:@"close: no page process is left (%d of 6)", left()]);
  Check(!XNShellState.warnsBeforeClosingWindow, @"close: the tick turns the message off");
  hw = nil;

  // What the next window opens with.
  for (Profile* p : {firstProfile, secondProfile}) {
    NSArray<XNStoredItem*>* tabs = [XNProfileState stateForProfile:p].tabs;
    Check(tabs.count == 1 && tabs.firstObject.pinned && [tabs.firstObject.url containsString:@"pin"],
          [NSString stringWithFormat:@"close: only the pinned tab is kept (%lu tabs)",
                                     (unsigned long)tabs.count]);
  }
  chrome::NewEmptyWindow(firstProfile);
  bool back = WaitFor(^{ return !ShownWindows().empty(); }, 20);
  Spin(1.5);
  if (back && MakeEnv(&e)) {
    NSUInteger pinned = 0, others = 0;
    for (XNTab* tab in e.model.store.space.tabs) {
      if (tab.pinned) {
        ++pinned;
      } else if (![PageName(tab) isEqualToString:@"New Tab"] && tab.url.length &&
                 ![tab.url isEqualToString:XNNewTabURL]) {
        ++others;
      }
    }
    Check(pinned == 1 && others == 0,
          [NSString stringWithFormat:@"close: the next window has the pin and no old tabs (%lu, %lu)",
                                     (unsigned long)pinned, (unsigned long)others]);
    Snapshot(e.c.window, @"close-next-window");

    // With another window open: the closed one's pinned tab moves there, its
    // unpinned ones go.
    XNChromiumBrowserModel* stays = e.model;
    XNWindowHost* staysHost = [XNWindowHost hostOfModel:stays];
    chrome::NewEmptyWindow(firstProfile);
    __block XNWindowHost* other = nil;
    WaitFor(^{
      for (XNWindowHost* h in XNWindowHost.allHosts) {
        if (h != staysHost && [h modelForSpace:stays.spaceID]) other = h;
      }
      return other != nil;
    }, 20);
    Spin(1.5);
    XNChromiumBrowserModel* goes = [other modelForSpace:stays.spaceID];
    if (goes) {
      Env second = e;
      second.model = goes;
      for (const char* page : {"data:text/html,<title>pin2</title>pin2",
                               "data:text/html,<title>gone2</title>gone2"}) {
        goes.browser->GetTabStripModel()->delegate()->AddTabAt(GURL(page), -1, true);
        content::WebContents* wc = goes.browser->GetTabStripModel()->GetActiveWebContents();
        WaitFor(^{ return !wc->IsLoading(); }, 10);
        Spin(0.3);
        if (std::string_view(page).find("pin2") != std::string_view::npos) {
          PinTab(second, goes.store.activeTab);
        }
      }
      [other.hostWindow performClose:nil];
    }
    goes = nil;
    other = nil;
    const bool one = WaitFor(^{ return XNWindowHost.allHosts.count == 1; }, 12);
    Spin(0.5);
    NSMutableArray<NSString*>* rows = [NSMutableArray array];
    for (XNTab* tab in stays.store.space.tabs) {
      [rows addObject:[PageName(tab) stringByAppendingString:tab.pinned ? @"*" : @""]];
    }
    Check(one && [rows containsObject:@"pin2*"] && ![rows containsObject:@"gone2"] &&
              [rows containsObject:@"pin*"],
          [NSString stringWithFormat:@"close: a second window's pin moves to the open window, its "
                                     @"other tabs go (%@)", [rows componentsJoinedByString:@","]]);
  } else {
    Check(false, @"close: a new window opens");
  }
}

void RunAndQuit() {
  // Windows close without the tab count; close-procs turns it on.
  XNShellState.warnsBeforeClosingWindow = NO;
  if (g_scenario.empty()) {
    RunSelfTest();
  } else {
    RunScenario();
  }
  // Quit through the normal path (exercises Xenon teardown on exit).
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, base::BindOnce([] {
        std::vector<BrowserWindowInterface*> all = GetAllBrowserWindowInterfaces();
        if (!all.empty()) {
          chrome::ExecuteCommand(all.front(), IDC_EXIT);
        } else {
          chrome::AttemptExit();  // Every window was closed by the scenario.
        }
        // A quit that never finishes is a failure, not a hung test run.
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
            FROM_HERE, base::BindOnce([] {
              fprintf(stderr, "XENON-SELFTEST FAIL: quit did not finish within 30s (%zu browsers left)\n",
                      GetAllBrowserWindowInterfaces().size());
              fflush(stderr);
              _exit(1);
            }),
            base::Seconds(30));
      }),
      base::Seconds(1));
}

}  // namespace

namespace {
bool g_started = false;
}  // namespace

void MaybeStartSelfTestWithoutXenonWindow() {
  if (g_started) {
    return;
  }
  const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  const std::string scenario = cl->GetSwitchValueASCII(kSwitch);
  if (scenario == "app" || scenario == "bench") {
    MaybeStartSelfTest();
  }
}

void MaybeStartSelfTest() {
  MaybeStartTestHooks();  // Xenon phase T: --xenon-perf-log / --xenon-test-state.
  const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  if (g_started || !cl->HasSwitch(kSwitch)) {
    return;
  }
  g_started = true;
  g_start = [NSDate date];
  g_started_frontmost =
      NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == getpid();
  std::string out = cl->GetSwitchValueASCII(kSwitch);
  if (out == "browser-import" || out == "browser-import-restart" || out == "persist-1" || out == "persist-2" ||
      out == "favorites" || out == "windows" || out == "app" ||
      out == "fullscreen" || out == "ubo" || out == "archive" ||
      out == "loading" || out == "appearance" || out == "bench" ||
      out == "find" || out == "permissions" || out == "external-protocol" || out == "pepc" || out == "peek" || out == "extension-install" || out == "welcome" || out == "prompts" ||
      out == "settings" || out == "shortcuts" || out == "tab-switcher" || out == "media" || out == "crosswindow" ||
      out == "customize" || out == "cmdbar-look" || out == "onscreen" || out == "empty" ||
      out == "delspace" || out == "pathfinder" || out == "profiles" || out == "spaces-1" ||
      out == "spaces-2" || out == "spaces-migrate" || out == "spaces-migrate-2" ||
      out == "shared" || out == "shared-close" || out == "close-procs" || out == "shared-fs" ||
      out == "shared-frames" || out == "shared-pointer" || out == "shared-slide" ||
      out == "shell-1" || out == "popover-click" || out == "tour" ||
      out == "shell-2" || out == "shell-migrate" || out == "text" || out == "gaps" || out == "gaps-corrupt" || out == "helium-compat" || out == "helium-ui" ||  IsDayScenario(out)) {
    g_scenario = out;
    if (out == "bench") {
      BenchStartTimer();
    }
  } else if (!out.empty()) {
    g_out_dir = base::SysUTF8ToNSString(out);
  }
  DisableActivation();
  // Scenarios expect the instant pin layout; the pin animation is covered by
  // the standalone suite (TestPinAnimation).
  [XNSidebarView setReduceMotionOverride:1];
  // Catch windows that live only between two checks: scan on every run-loop
  // wake-up and sleep.
  CFRunLoopObserverRef scanner = CFRunLoopObserverCreateWithHandler(
      kCFAllocatorDefault, kCFRunLoopAfterWaiting | kCFRunLoopBeforeWaiting, true, 0,
      ^(CFRunLoopObserverRef, CFRunLoopActivity) {
        ScanStrayWindows();
      });
  CFRunLoopAddObserver(CFRunLoopGetMain(), scanner, kCFRunLoopCommonModes);
  // The test app is never frontmost and its windows sit on a virtual display:
  // without this, App Nap throttles its timers (sidebar slide animations
  // then take seconds) in a way a real, frontmost user session never sees.
  static id<NSObject> activity = [NSProcessInfo.processInfo
      beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep |
                               NSActivityLatencyCritical
                        reason:@"Xenon self-test"];
  (void)activity;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, base::BindOnce(&RunAndQuit), base::Seconds(2));
}

}  // namespace xenon
