// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_test_hooks.h"

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <sys/sysctl.h>
#include <unistd.h>

#include <algorithm>
#include <map>
#include <string>
#include <vector>

#include "base/callback_list.h"
#include "base/command_line.h"
#include "base/functional/bind.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/lifetime/application_lifetime_desktop.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "content/public/browser/web_contents.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"

namespace xenon {
namespace {

constexpr char kPerfLogSwitch[] = "xenon-perf-log";
constexpr char kTestStateSwitch[] = "xenon-test-state";
// A Space switch is "in progress" while a window host swaps or for this long
// after the shown / displayed Space last changed (the sidebar slide).
constexpr double kSwitchTailSeconds = 0.6;
constexpr double kDroppedFrameMs = 17.5;

double Now() {
  return NSDate.date.timeIntervalSince1970;
}

double ProcessStart() {
  int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, (int)getpid()};
  struct kinfo_proc info;
  size_t size = sizeof(info);
  if (sysctl(mib, 4, &info, &size, nullptr, 0) != 0) {
    return 0;
  }
  return info.kp_proc.p_starttime.tv_sec + info.kp_proc.p_starttime.tv_usec / 1e6;
}

}  // namespace
}  // namespace xenon

// Observes once per display frame (CADisplayLink on macOS 14+, a 120 Hz timer
// before): Space switches and new tabs for the perf log, state changes for
// the state file.
@interface XNTestHooks : NSObject
@property(nonatomic, copy) NSString* perfPath;
@property(nonatomic, copy) NSString* statePath;
- (void)start;
@end

@implementation XNTestHooks {
  NSFileHandle* _perf;
  id _link;  // CADisplayLink or NSTimer.
  double _lastFrame;
  // Space switch tracking.
  NSString* _spaceKey;
  NSUInteger _windowCount;  // Hosts + Xenon windows when _spaceKey was taken.
  BOOL _closingAll;         // Cmd+Q / Quit: chrome::OnClosingAllBrowsers(true).
  base::CallbackListSubscription _closingAllSubscription;
  double _switchUntil;
  double _switchStart;
  int _switchFrames;
  int _switchDropped;
  double _switchWorst;
  // Tab open tracking: WebContents -> insert time.
  std::map<content::WebContents*, double> _pendingTabs;
  std::map<content::WebContents*, bool> _knownTabs;
  // State file.
  NSData* _lastState;
  double _nextStateCheck;
  NSInteger _seq;
}

@synthesize perfPath = _perfPath;
@synthesize statePath = _statePath;

- (void)start {
  // A quit starts with "closing all browsers" (on the Mac before
  // browser_shutdown::IsTryingToQuit() is set); from then on window changes
  // are teardown, never a Space switch.
  __weak XNTestHooks* weakSelf = self;
  _closingAllSubscription = chrome::AddClosingAllBrowsersCallback(base::BindRepeating(^(bool closing) {
    XNTestHooks* me = weakSelf;
    if (me) {
      me->_closingAll = closing;
    }
  }));
  if (_perfPath.length) {
    [NSFileManager.defaultManager createFileAtPath:_perfPath contents:nil attributes:nil];
    _perf = [NSFileHandle fileHandleForWritingAtPath:_perfPath];
    [_perf seekToEndOfFile];
    double start = xenon::ProcessStart();
    if (start > 0) {
      [self emit:@{@"event" : @"startup", @"ms" : @((xenon::Now() - start) * 1000)}];
    }
  }
  if (_statePath.length) {
    for (NSNotificationName name in @[ XNProfileStateDidChangeNotification, XNSpaceRegistryDidChangeNotification ]) {
      [NSNotificationCenter.defaultCenter addObserver:self
                                             selector:@selector(stateChanged:)
                                                 name:name
                                               object:nil];
    }
  }
  _lastFrame = CACurrentMediaTime();
  if (@available(macOS 14.0, *)) {
    NSScreen* screen = NSScreen.mainScreen;
    for (xenon::XenonWindow* xw : xenon::XenonWindow::All()) {
      if (xw->controller().window.screen) {
        screen = xw->controller().window.screen;
        break;
      }
    }
    CADisplayLink* link = [screen displayLinkWithTarget:self selector:@selector(tick:)];
    [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    _link = link;
  } else {
    NSTimer* timer = [NSTimer timerWithTimeInterval:1.0 / 120
                                             target:self
                                           selector:@selector(tick:)
                                           userInfo:nil
                                            repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    _link = timer;
  }
}

- (void)emit:(NSDictionary*)event {
  if (!_perf) {
    return;
  }
  NSMutableDictionary* d = [event mutableCopy];
  d[@"t"] = @(xenon::Now());
  NSData* json = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
  if (!json) {
    return;
  }
  NSMutableData* line = [json mutableCopy];
  [line appendBytes:"\n" length:1];
  [_perf writeData:line];
}

- (void)stateChanged:(NSNotification*)note {
  _nextStateCheck = 0;  // Check on the next frame.
}

// "<shown space id per host>|<bound space index per window>". |windows|: the
// number of hosts and Xenon windows it was taken from.
- (NSString*)spaceKeyAndSwapping:(BOOL*)swapping windows:(NSUInteger*)windows {
  NSMutableArray* parts = [NSMutableArray array];
  *swapping = NO;
  *windows = XNWindowHost.allHosts.count + xenon::XenonWindow::All().size();
  for (XNWindowHost* host in XNWindowHost.allHosts) {
    [parts addObject:[NSString stringWithFormat:@"h%ld", (long)host.shownSpaceID]];
    *swapping |= host.swapping;
  }
  for (xenon::XenonWindow* xw : xenon::XenonWindow::All()) {
    XNChromiumBrowserModel* m = xw->model();
    if (m) {
      [parts addObject:[NSString stringWithFormat:@"d%ld.%ld", (long)m.spaceID, (long)m.spaceList.currentSpaceIndex]];
    }
  }
  return [parts componentsJoinedByString:@","];
}

- (void)tick:(id)sender {
  const double frame = CACurrentMediaTime();
  const double interval = (frame - _lastFrame) * 1000;
  _lastFrame = frame;
  if (_perf) {
    [self trackSpaceSwitch:frame interval:interval];
    [self trackTabs];
  }
  if (_statePath.length && frame >= _nextStateCheck) {
    _nextStateCheck = frame + 0.25;
    [self writeState];
  }
}

- (void)trackSpaceSwitch:(double)frame interval:(double)interval {
  if (_closingAll || browser_shutdown::IsTryingToQuit() || browser_shutdown::HasShutdownStarted()) {
    // Quitting closes the windows one by one, which changes the shown / bound
    // Spaces: that is teardown, not a Space switch (a Cmd+Q right after a
    // switch otherwise logged its close work as a switch frame).
    _switchUntil = 0;
    return;
  }
  BOOL swapping = NO;
  NSUInteger windows = 0;
  NSString* key = [self spaceKeyAndSwapping:&swapping windows:&windows];
  // A window that opened or closed changes the key too, but a Space switch
  // never changes the set of windows (the full-mode run's Cmd+Q right after
  // the switches logged its close work as one ~55 ms "switch" frame, 1 s
  // after the last switch had ended).
  const BOOL changed = _spaceKey && ![key isEqualToString:_spaceKey] && windows == _windowCount;
  _spaceKey = key;
  _windowCount = windows;
  const BOOL active = frame < _switchUntil;
  if (changed || swapping) {
    if (!active) {
      _switchStart = frame;
      _switchFrames = 0;
      _switchDropped = 0;
      _switchWorst = 0;
    }
    _switchUntil = frame + xenon::kSwitchTailSeconds;
  }
  if (frame < _switchUntil) {
    if (active || changed || swapping) {
      [self emit:@{@"event" : @"space_switch_frame", @"ms" : @(interval)}];
      ++_switchFrames;
      _switchDropped += interval > xenon::kDroppedFrameMs;
      _switchWorst = std::max(_switchWorst, interval);
    }
  } else if (active) {
    [self emit:@{
      @"event" : @"space_switch",
      @"ms" : @((frame - _switchStart - xenon::kSwitchTailSeconds) * 1000),
      @"frames" : @(_switchFrames),
      @"worst_ms" : @(_switchWorst),
      @"dropped" : @(_switchDropped)
    }];
  }
}

- (void)trackTabs {
  std::map<content::WebContents*, bool> seen;
  const bool first = _knownTabs.empty();
  for (xenon::XenonWindow* xw : xenon::XenonWindow::All()) {
    TabStripModel* strip = xw->browser() ? xw->browser()->GetTabStripModel() : nullptr;
    for (int i = 0; strip && i < strip->count(); ++i) {
      content::WebContents* wc = strip->GetWebContentsAt(i);
      seen[wc] = true;
      if (!first && !_knownTabs.count(wc) && !_pendingTabs.count(wc)) {
        _pendingTabs[wc] = xenon::Now();
      }
    }
  }
  for (auto it = _pendingTabs.begin(); it != _pendingTabs.end();) {
    content::WebContents* wc = it->first;
    if (!seen.count(wc)) {
      it = _pendingTabs.erase(it);  // Closed (or moved away) before loading.
      continue;
    }
    if (!wc->IsLoading() && wc->GetLastCommittedURL().is_valid()) {
      [self emit:@{
        @"event" : @"tab_open",
        @"ms" : @((xenon::Now() - it->second) * 1000),
        @"url" : base::SysUTF8ToNSString(wc->GetLastCommittedURL().spec())
      }];
      it = _pendingTabs.erase(it);
      continue;
    }
    ++it;
  }
  _knownTabs = seen;
}

static NSDictionary* XNTabDictionary(XNTab* tab, BOOL active) {
  return @{
    @"title" : tab.title ?: @"",
    @"url" : tab.url ?: @"",
    @"pinned" : @(tab.pinned),
    @"active" : @(active),
    @"loading" : @(tab.loading),
    @"unloaded" : @(tab.unloaded),
    @"muted" : @(tab.muted),
    @"audible" : @(tab.audible),
  };
}

// The state file's schema.
static NSDictionary* XNTestStateDictionary() {
  NSMutableArray* windows = [NSMutableArray array];
  NSArray* profiles = @[];
  NSMutableArray* downloads = [NSMutableArray array];
  for (xenon::XenonWindow* xw : xenon::XenonWindow::All()) {
    XNChromiumBrowserModel* model = xw->model();
    XNBrowserWindowController* c = xw->controller();
    if (!model || !c) {
      continue;
    }
    XNWindowHost* host = [XNWindowHost hostOfModel:model];
    if (host && host.shownWindow != xw) {
      continue;  // A hidden member of a shared window: its host shows another Space.
    }
    NSWindow* w = host ? (NSWindow*)host.hostWindow : c.window;
    NSMutableArray* spaces = [NSMutableArray array];
    for (XNSpace* space in model.spaceList.spaces) {
      NSMutableArray* tabs = [NSMutableArray array];
      const BOOL current = space == model.store.space;
      for (NSUInteger i = 0; i < space.tabs.count; ++i) {
        [tabs addObject:XNTabDictionary(space.tabs[i], current && (NSInteger)i == space.activeIndex &&
                                                            !model.store.selectedFavorite)];
      }
      NSMutableArray* favorites = [NSMutableArray array];
      for (XNTab* fav in space.favorites) {
        [favorites addObject:@{
          @"title" : fav.homeTitle ?: fav.title ?: @"",
          @"url" : fav.homeURL ?: fav.url ?: @"",
          @"selected" : @(fav == model.store.selectedFavorite)
        }];
      }
      [spaces addObject:@{
        @"id" : @(space.identifier),
        @"name" : space.name ?: @"",
        @"emoji" : space.emoji ?: @"",
        @"current" : @(current),
        @"pinned_collapsed" : @(space.pinnedCollapsed),
        @"tabs" : tabs,
        @"favorites" : favorites,
      }];
    }
    NSMutableArray* archived = [NSMutableArray array];
    for (XNTab* tab in model.store.archivedTabs) {
      [archived addObject:@{@"title" : tab.title ?: @"", @"url" : tab.url ?: @""}];
    }
    NSRect f = w.frame;
    [windows addObject:@{
      @"number" : @(w.windowNumber),
      @"frame" : @[ @(NSMinX(f)), @(NSMinY(f)), @(NSWidth(f)), @(NSHeight(f)) ],
      @"screen" : w.screen.localizedName ?: @"",
      @"visible" : @(w.visible),
      @"miniaturized" : @(w.miniaturized),
      @"fullscreen" : @((w.styleMask & NSWindowStyleMaskFullScreen) != 0),
      @"private" : @(model.privateWindow),
      @"shared" : @(host != nil),
      @"shown_space_id" : @(model.spaceID),
      @"current_space" : model.store.space.name ?: @"",
      @"sidebar_visible" : @(c.sidebarVisible),
      @"command_bar_open" : @(c.commandBar != nil),
      @"spaces" : spaces,
      @"archived" : archived,
    }];
    if (!profiles.count) {
      NSMutableArray* list = [NSMutableArray array];
      for (XNProfileInfo* p in model.profiles) {
        [list addObject:@{@"id" : p.identifier ?: @"", @"name" : p.name ?: @""}];
      }
      profiles = list;
      for (XNDownloadItem* d in model.store.downloads) {
        [downloads addObject:@{
          @"file" : d.fileName ?: @"",
          @"state" : @(d.state),
          @"paused" : @(d.paused),
          @"received" : @(d.receivedBytes),
          @"total" : @(d.totalBytes)
        }];
      }
    }
  }
  NSMutableDictionary* settings = [@{@"open" : @NO, @"pane" : @""} mutableCopy];
  for (NSWindow* w in NSApp.windows) {
    if (w.visible && [w.identifier isEqualToString:@"XenonSettingsWindow"]) {
      XNSettingsWindowController* sc = [XNSettingsWindowController sharedController];
      settings[@"open"] = @YES;
      settings[@"pane"] = sc.currentPane.identifier ?: @"";
    }
  }
  return @{
    @"version" : @1,
    @"pid" : @(getpid()),
    @"windows" : windows,
    @"settings" : settings,
    @"profiles" : profiles,
    @"downloads" : downloads,
  };
}

- (void)writeState {
  NSData* body = [NSJSONSerialization dataWithJSONObject:XNTestStateDictionary()
                                                 options:NSJSONWritingSortedKeys
                                                   error:nil];
  if (!body || [body isEqualToData:_lastState]) {
    return;
  }
  _lastState = body;
  ++_seq;
  NSMutableDictionary* out =
      [[NSJSONSerialization JSONObjectWithData:body options:0 error:nil] mutableCopy];
  out[@"seq"] = @(_seq);
  out[@"written_at"] = @(xenon::Now());
  NSData* data = [NSJSONSerialization dataWithJSONObject:out
                                                 options:NSJSONWritingSortedKeys | NSJSONWritingPrettyPrinted
                                                   error:nil];
  [data writeToFile:_statePath atomically:YES];
}

@end

namespace xenon {

void MaybeStartTestHooks() {
  static XNTestHooks* hooks = nil;
  if (hooks) {
    return;
  }
  const base::CommandLine* cl = base::CommandLine::ForCurrentProcess();
  NSString* perf = cl->HasSwitch(kPerfLogSwitch)
                       ? base::SysUTF8ToNSString(cl->GetSwitchValueASCII(kPerfLogSwitch))
                       : nil;
  NSString* state = cl->HasSwitch(kTestStateSwitch)
                        ? base::SysUTF8ToNSString(cl->GetSwitchValueASCII(kTestStateSwitch))
                        : nil;
  if (!perf.length && !state.length) {
    return;
  }
  hooks = [[XNTestHooks alloc] init];
  hooks.perfPath = perf;
  hooks.statePath = state;
  [hooks start];
}

}  // namespace xenon
