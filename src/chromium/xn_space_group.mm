// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_group.h"

#include <algorithm>
#include <map>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/logging.h"
#include "base/no_destructor.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/lifetime/application_lifetime_desktop.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profiles_state.h"
#include "chrome/browser/ui/browser.h"
#include "chrome/browser/ui/browser_tabstrip.h"
#include "chrome/browser/ui/browser_window.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/create_browser_window.h"
#include "chrome/browser/ui/views/frame/browser_view.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/common/pref_names.h"
#include "chrome/common/webui_url_constants.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"
#include "content/public/browser/web_contents.h"
#include "ui/base/base_window.h"
#include "ui/gfx/mac/coordinate_conversion.h"
#include "ui/views/widget/widget.h"
#include "url/gurl.h"

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_shared_window.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"

namespace {

// How long the outgoing window stays on top of the incoming one (which sits
// right below it at the same frame) so the incoming page has drawn.
constexpr double kSwapRevealSeconds = 0.08;
// Give up waiting for a Space's window after this long.
constexpr double kSwitchTimeoutSeconds = 20;

struct Member {
  raw_ptr<BrowserWindowInterface> browser = nullptr;
  raw_ptr<xenon::XenonWindow> window = nullptr;
  bool shown_once = false;
};

NSMutableArray<XNSpaceGroup*>* Groups() {
  static NSMutableArray<XNSpaceGroup*>* groups = [NSMutableArray array];
  return groups;
}

// Browsers a group created, until their XenonWindow attaches: browser ->
// (group, space id).
std::map<BrowserWindowInterface*, std::pair<__weak XNSpaceGroup*, NSInteger>>&
PendingBrowsers() {
  static base::NoDestructor<
      std::map<BrowserWindowInterface*, std::pair<__weak XNSpaceGroup*, NSInteger>>>
      pending;
  return *pending;
}

// The member being created right now: its XenonWindow may attach while its
// browser is still being built (the first layout), before the browser is
// known.
struct Creating {
  __weak XNSpaceGroup* group = nil;
  NSInteger space = 0;
  raw_ptr<Profile> profile = nullptr;
};
Creating& CurrentCreation() {
  static base::NoDestructor<Creating> creating;
  return *creating;
}

NSWindow* WindowOf(xenon::XenonWindow* window) {
  return window ? window->controller().window : nil;
}

bool Quitting() {
  return browser_shutdown::IsTryingToQuit() ||
         browser_shutdown::HasShutdownStarted();
}

}  // namespace

@interface XNSpaceGroup ()
+ (void)rememberShownProfiles;
- (BOOL)sharedSwapTo:(NSInteger)sid;
- (void)observeHost;
@end

namespace {

// Quitting: Chromium reopens every profile that had a browser (hidden members
// included) when "Continue where you left off" is on. Only the shown windows'
// Spaces are recorded; ProfileManager stops updating the list once closing
// all browsers started.
void InstallQuitObserver() {
  static base::NoDestructor<base::CallbackListSubscription> subscription(
      chrome::AddClosingAllBrowsersCallback(base::BindRepeating([](bool closing) {
        if (closing) {
          [XNSpaceGroup rememberShownProfiles];
        }
      })));
}

}  // namespace

@implementation XNSpaceGroup {
  std::map<NSInteger, Member> _members;
  std::set<NSInteger> _creating;
  NSInteger _shown;
  NSInteger _wanted;
  NSDate* _wantedSince;
  BOOL _pumpScheduled;
  BOOL _swapping;
  BOOL _closing;
  // Feature XenonSharedWindow.
  BOOL _shared;
  NSInteger _hostSpace;
  NSMutableArray* _hostObservers;
}

+ (NSArray<XNSpaceGroup*>*)allGroups {
  return [Groups() copy];
}

+ (XNSpaceGroup*)groupOfWindow:(xenon::XenonWindow*)window {
  for (XNSpaceGroup* group in Groups()) {
    for (const auto& [sid, member] : group->_members) {
      if (member.window == window) {
        return group;
      }
    }
  }
  return nil;
}

+ (XNSpaceGroup*)groupOfModel:(XNChromiumBrowserModel*)model {
  for (XNSpaceGroup* group in Groups()) {
    for (const auto& [sid, member] : group->_members) {
      if (member.window && member.window->model() == model) {
        return group;
      }
    }
  }
  return nil;
}

+ (void)attachWindow:(xenon::XenonWindow*)window {
  XNChromiumBrowserModel* model = window->model();
  DVLOG(1) << "XENON-GROUP attach space=" << (model ? model.ownSpaceID : -1)
               << " pending=" << PendingBrowsers().count(window->browser());
  if (!model || model.privateWindow || model.ownSpaceID <= 0) {
    return;
  }
  InstallQuitObserver();
  auto& pending = PendingBrowsers();
  auto it = pending.find(window->browser());
  Creating& creating = CurrentCreation();
  if (it == pending.end() && creating.group &&
      creating.profile == window->browser()->GetProfile()) {
    pending[window->browser()] = {creating.group, creating.space};
    it = pending.find(window->browser());
  }
  if (it != pending.end()) {
    XNSpaceGroup* group = it->second.first;
    const NSInteger sid = it->second.second;
    pending.erase(it);
    if (group && !group->_closing && !group->_members.count(sid) &&
        sid == model.ownSpaceID) {
      group->_members[sid] = Member{window->browser(), window, false};
      if (group->_shared) {
        [group setMember:window shown:NO];
      }
      [group memberChanged:nil];
      [group pump];
      return;
    }
  }
  XNSpaceGroup* group = [[XNSpaceGroup alloc] init];
  group->_shown = model.ownSpaceID;
  group->_members[model.ownSpaceID] = Member{window->browser(), window, true};
  group->_shared = xenon::SharedWindowEnabled();
  group->_hostSpace = model.ownSpaceID;
  [Groups() addObject:group];
  if (group->_shared) {
    [group observeHost];
  }
  [NSNotificationCenter.defaultCenter addObserver:group
                                         selector:@selector(registryChanged:)
                                             name:XNSpaceRegistryDidChangeNotification
                                           object:nil];
  [NSNotificationCenter.defaultCenter addObserver:group
                                         selector:@selector(memberChanged:)
                                             name:XNBrowserModelDidChangeNotification
                                           object:nil];
  // After the window finished attaching (its frame is final).
  __weak XNSpaceGroup* weak = group;
  dispatch_async(dispatch_get_main_queue(), ^{
    [weak ensureMembers];
  });
}

+ (void)detachWindow:(xenon::XenonWindow*)window {
  XNSpaceGroup* group = [self groupOfWindow:window];
  if (!group) {
    return;
  }
  NSInteger gone = 0;
  for (const auto& [sid, member] : group->_members) {
    if (member.window == window) {
      gone = sid;
    }
  }
  // The shown window went because its last tab left (moved to another
  // window), not because the user closed it: another Space's window takes
  // its place, the group stays.
  BrowserWindowInterface* goneBrowser = window->browser();
  if (group->_shared) {
    [group detachShared:gone];
    return;
  }
  const bool lastTabLeft = gone == group->_shown && !Quitting() &&
                           goneBrowser && goneBrowser->GetTabStripModel() &&
                           !goneBrowser->GetTabStripModel()->closing_all();
  group->_members.erase(gone);
  if (lastTabLeft) {
    for (const auto& [sid, member] : group->_members) {
      if ([group isSpaceReady:sid]) {
        group->_shown = 0;
        [group swapTo:sid];
        break;
      }
    }
  }
  if (gone == group->_shown && !group->_swapping) {
    // The user closed the window: every Space's window of the group goes.
    group->_closing = YES;
    group->_shown = 0;
    if (!Quitting()) {
      std::vector<BrowserWindowInterface*> others;
      for (const auto& [sid, member] : group->_members) {
        if (member.browser) {
          others.push_back(member.browser);
        }
      }
      for (BrowserWindowInterface* browser : others) {
        if (browser->GetWindow()) {
          browser->GetWindow()->Close();
        }
      }
    }
  }
  if (group->_members.empty()) {
    [NSNotificationCenter.defaultCenter removeObserver:group];
    [Groups() removeObjectIdenticalTo:group];
  }
}

+ (void)window:(xenon::XenonWindow*)window visibilityChanged:(BOOL)visible {
  XNSpaceGroup* group = [self groupOfWindow:window];
  // Shared: members' visibility is Xenon's own toggle; Chromium's requests to
  // show a member arrive through the proxy's order handler.
  if (!group || !visible || group->_swapping || group->_closing || group->_shared) {
    return;
  }
  NSInteger sid = 0;
  for (auto& [space, member] : group->_members) {
    if (member.window == window) {
      sid = space;
      member.shown_once = true;
    }
  }
  if (sid && sid != group->_shown) {
    // Chromium showed a hidden Space window by itself: it becomes the shown
    // one, in place of the window the user was looking at.
    [group adoptShownSpace:sid];
  }
}

- (NSInteger)shownSpaceID {
  return _shown;
}

- (BOOL)swapping {
  return _swapping;
}

- (xenon::XenonWindow*)shownWindow {
  auto it = _members.find(_shown);
  return it == _members.end() ? nullptr : it->second.window.get();
}

- (NSArray<NSValue*>*)memberWindows {
  NSMutableArray* out = [NSMutableArray array];
  if (xenon::XenonWindow* shown = self.shownWindow) {
    [out addObject:[NSValue valueWithPointer:shown]];
  }
  for (const auto& [sid, member] : _members) {
    if (sid != _shown && member.window) {
      [out addObject:[NSValue valueWithPointer:member.window.get()]];
    }
  }
  return out;
}

- (XNChromiumBrowserModel*)modelForSpace:(NSInteger)spaceID {
  auto it = _members.find(spaceID);
  return it == _members.end() || !it->second.window ? nil
                                                    : it->second.window->model();
}

- (BOOL)isSpaceReady:(NSInteger)spaceID {
  XNChromiumBrowserModel* model = [self modelForSpace:spaceID];
  return model && model.readyForSpaces && WindowOf(_members[spaceID].window);
}

#pragma mark Members

// Every Space gets its window (hidden), created from its profile.
- (void)ensureMembers {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (!registry || _closing || Quitting() || !WindowOf(self.shownWindow)) {
    return;
  }
  for (XNStoredSpace* space in registry.spaces) {
    const NSInteger sid = space.identifier;
    if (_members.count(sid) || _creating.count(sid)) {
      continue;
    }
    _creating.insert(sid);
    __weak XNSpaceGroup* weakSelf = self;
    [registry loadProfileForSpace:space
                       completion:^(Profile* profile) {
                         [weakSelf createMemberForSpace:sid profile:profile];
                       }];
  }
}

- (void)createMemberForSpace:(NSInteger)sid profile:(Profile*)profile {
  _creating.erase(sid);
  DVLOG(1) << "XENON-GROUP create member space=" << sid << " profile=" << (profile != nullptr);
  NSWindow* shown = WindowOf(self.shownWindow);
  if (!profile || _closing || Quitting() || _members.count(sid) || !shown ||
      ![XNSpaceRegistry.shared spaceWithID:sid]) {
    return;
  }
  BrowserWindowCreateParams params(profile, /*from_user_gesture=*/false);
  params.initial_bounds = gfx::ScreenRectFromNSRect(shown.frame);
  params.omit_from_session_restore = true;
  params.should_trigger_session_restore = false;
  Creating& creating = CurrentCreation();
  creating.group = self;
  creating.space = sid;
  creating.profile = profile;
  BrowserWindowInterface* browser = CreateBrowserWindow(std::move(params));
  if (!browser) {
    creating = Creating();
    return;
  }
  if (!_members.count(sid)) {
    PendingBrowsers()[browser] = {self, sid};
  }
  chrome::AddTabAt(browser, GURL(chrome::kChromeUINewTabURL), -1, true);
  // The Xenon window attaches on the first layout; lay the hidden window out
  // now so it is ready to be shown.
  if (BrowserView* view = BrowserView::GetBrowserViewForBrowser(browser)) {
    if (views::Widget* widget = view->GetWidget()) {
      view->InvalidateLayout();
      widget->LayoutRootViewIfNecessary();
    }
  }
  creating = Creating();
}

- (void)registryChanged:(NSNotification*)note {
  XNSpaceRegistry* registry = XNSpaceRegistry.shared;
  if (_closing || !registry) {
    return;
  }
  // A deleted Space: leave it first if it is shown, then close its window.
  std::vector<NSInteger> doomed;
  for (const auto& [sid, member] : _members) {
    if (![registry spaceWithID:sid]) {
      doomed.push_back(sid);
    }
  }
  for (NSInteger sid : doomed) {
    if (sid == _shown) {
      NSInteger next = 0;
      for (XNStoredSpace* space in registry.spaces) {
        if ([self isSpaceReady:space.identifier]) {
          next = next ?: space.identifier;
          if (space.identifier == _wanted) {
            next = _wanted;
          }
        }
      }
      if (!next || ![self swapTo:next]) {
        continue;  // Nothing to show instead (never the last Space).
      }
    }
    BrowserWindowInterface* browser = _members[sid].browser;
    _members.erase(sid);
    if (browser && browser->GetWindow()) {
      browser->GetWindow()->Close();
    }
  }
  [self ensureMembers];
  [self memberChanged:nil];
}

// A member's rows changed: the shown window may be displaying them (the
// neighbour page of a swipe, a Space it is switching to).
- (void)memberChanged:(NSNotification*)note {
  XNChromiumBrowserModel* changed = note.object;
  if (note && ![changed isKindOfClass:XNChromiumBrowserModel.class]) {
    return;
  }
  XNChromiumBrowserModel* shown = [self modelForSpace:_shown];
  if (!shown || changed == shown) {
    return;
  }
  if (note) {
    BOOL mine = NO;
    for (const auto& [sid, member] : _members) {
      mine |= member.window && member.window->model() == changed;
    }
    if (!mine) {
      return;
    }
  }
  [shown groupMemberChanged];
}

#pragma mark Switching

- (void)showSpace:(NSInteger)spaceID {
  DVLOG(1) << "XENON-GROUP showSpace " << spaceID << " shown=" << _shown;
  if (spaceID <= 0 || spaceID == _shown) {
    _wanted = 0;
    return;
  }
  _wanted = spaceID;
  _wantedSince = [NSDate date];
  [self ensureMembers];
  [self pump];
}

- (BOOL)showSpaceNow:(NSInteger)spaceID {
  if (spaceID == _shown) {
    return YES;
  }
  if (![self isSpaceReady:spaceID]) {
    return NO;
  }
  _wanted = 0;
  return [self swapTo:spaceID];
}

- (void)pump {
  if (!_wanted || _wanted == _shown || _closing) {
    _wanted = 0;
    return;
  }
  if (![XNSpaceRegistry.shared spaceWithID:_wanted] ||
      -_wantedSince.timeIntervalSinceNow > kSwitchTimeoutSeconds) {
    // Gone, or its window never came: the shown window shows its own Space.
    _wanted = 0;
    [[self modelForSpace:_shown] spaceShown];
    return;
  }
  // A held mouse button: a tab drag may be dwelling at the sidebar's edge or
  // a swipe may still be tracking; the window must not change under it.
  if (![self isSpaceReady:_wanted] || NSEvent.pressedMouseButtons != 0 ||
      _swapping) {
    XNChromiumBrowserModel* wm = [self modelForSpace:_wanted];
    DVLOG(1) << "XENON-GROUP wait " << _wanted << " model=" << (wm != nil)
                 << " ready=" << (wm && wm.readyForSpaces) << " buttons="
                 << NSEvent.pressedMouseButtons << " swapping=" << _swapping;
    if (!_pumpScheduled) {
      _pumpScheduled = YES;
      __weak XNSpaceGroup* weakSelf = self;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC),
                     dispatch_get_main_queue(), ^{
                       XNSpaceGroup* me = weakSelf;
                       if (me) {
                         me->_pumpScheduled = NO;
                         [me pump];
                       }
                     });
    }
    return;
  }
  const NSInteger target = _wanted;
  _wanted = 0;
  DVLOG(1) << "XENON-GROUP swap to " << target;
  [self swapTo:target];
}

// The swap: the incoming window goes right below the outgoing one at the same
// frame, already showing its Space; the outgoing one is ordered out a few
// frames later.
- (BOOL)swapTo:(NSInteger)sid {
  DVLOG(1) << "XENON-GROUP swapTo " << sid << " from " << _shown;
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window) {
    return NO;
  }
  if (_shared) {
    return [self sharedSwapTo:sid];
  }
  Member& incoming = it->second;
  xenon::XenonWindow* oldWindow = self.shownWindow;
  NSWindow* ow = WindowOf(oldWindow);
  NSWindow* nw = WindowOf(incoming.window);
  if (!nw) {
    return NO;
  }
  XNChromiumBrowserModel* oldModel = oldWindow ? oldWindow->model() : nil;
  XNChromiumBrowserModel* newModel = incoming.window->model();
  _swapping = YES;
  _shown = sid;
  const BOOL fromVisible = ow && ow.visible && !ow.miniaturized;
  const NSRect frame = fromVisible ? ow.frame : nw.frame;
  const BOOL wasKey = ow.isKeyWindow;
  const BOOL fullscreen =
      fromVisible && (ow.styleMask & NSWindowStyleMaskFullScreen) != 0;
  [newModel spaceShown];
  [incoming.window->controller() flushPendingReload];
  if (!incoming.shown_once) {
    incoming.shown_once = true;
    nw.alphaValue = 0;  // Chromium orders it in on top; it goes below next.
    if (incoming.browser && incoming.browser->GetWindow()) {
      incoming.browser->GetWindow()->ShowInactive();
    }
  }
  if (!fullscreen) {
    [nw setFrame:frame display:NO];
  }
  if (fromVisible) {
    [nw orderWindow:NSWindowBelow relativeTo:ow.windowNumber];
  } else {
    [nw orderWindow:NSWindowAbove relativeTo:0];
  }
  nw.alphaValue = 1;
  if (fullscreen && !(nw.styleMask & NSWindowStyleMaskFullScreen)) {
    [nw toggleFullScreen:nil];  // macOS animates into the window's own space.
  }
  __weak XNSpaceGroup* weakSelf = self;
  __weak NSWindow* weakOld = ow;
  __weak NSWindow* weakNew = nw;
  __weak XNChromiumBrowserModel* weakOldModel = oldModel;
  dispatch_after(
      dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSwapRevealSeconds * NSEC_PER_SEC)),
      dispatch_get_main_queue(), ^{
        NSWindow* o = weakOld;
        NSWindow* n = weakNew;
        if (wasKey && NSApp.active && n.visible) {
          [n makeKeyWindow];
        }
        if (o && o != n) {
          [o orderOut:nil];
        }
        [weakOldModel spaceHidden];
        XNSpaceGroup* me = weakSelf;
        if (me) {
          me->_swapping = NO;
          [me pump];
        }
      });
  return YES;
}

// Chromium put a hidden member on screen: it takes the shown window's place.
- (void)adoptShownSpace:(NSInteger)sid {
  DVLOG(1) << "XENON-GROUP adopt shown " << sid << " was " << _shown;
  if (_shared) {
    [[self modelForSpace:_shown] displaySpace:sid];
    [self sharedSwapTo:sid];
    return;
  }
  xenon::XenonWindow* oldWindow = self.shownWindow;
  NSWindow* ow = WindowOf(oldWindow);
  NSWindow* nw = WindowOf(_members[sid].window);
  _shown = sid;
  _wanted = 0;
  [[self modelForSpace:sid] spaceShown];
  if (ow && nw && ow != nw && ow.visible) {
    if (!(ow.styleMask & NSWindowStyleMaskFullScreen)) {
      [nw setFrame:ow.frame display:YES];
    }
    [ow orderOut:nil];
  }
  if (oldWindow) {
    [oldWindow->model() spaceHidden];
  }
}

- (content::WebContents*)openURL:(const GURL&)url inSpace:(NSInteger)spaceID {
  XNChromiumBrowserModel* model = [self modelForSpace:spaceID];
  if (!model || ![self isSpaceReady:spaceID]) {
    return nullptr;
  }
  content::WebContents* contents = [model openURLInOwnSpace:url];
  if (spaceID != _shown) {
    [[self modelForSpace:_shown] displaySpace:spaceID];
    [self showSpace:spaceID];
  }
  return contents;
}

#pragma mark Shared window (feature XenonSharedWindow)

- (BOOL)shared {
  return _shared;
}

- (NSInteger)hostSpaceID {
  return _hostSpace;
}

- (NSWindow*)hostWindow {
  if (!_shared) {
    return nil;
  }
  auto it = _members.find(_hostSpace);
  return it == _members.end() ? nil : WindowOf(it->second.window);
}

// The member's own NSWindow (the host for the host member, a proxy else).
static NSWindow* MemberNSWindow(xenon::XenonWindow* window) {
  views::View* view = window ? window->browser_view() : nullptr;
  views::Widget* widget = view ? view->GetWidget() : nullptr;
  return widget ? widget->GetNativeWindow().GetNativeNSWindow() : nil;
}

+ (NSWindow*)sharedHostForNewBrowser:(BrowserWindowInterface*)browser {
  if (!xenon::SharedWindowEnabled() || !browser) {
    return nil;
  }
  XNSpaceGroup* group = nil;
  auto& pending = PendingBrowsers();
  auto it = pending.find(browser);
  if (it != pending.end()) {
    group = it->second.first;
  } else {
    Creating& creating = CurrentCreation();
    if (creating.group && creating.profile == browser->GetProfile()) {
      group = creating.group;
    }
  }
  DVLOG(1) << "XENON-SHARED host for new browser: group=" << (group != nil)
             << " pending=" << (it != pending.end())
             << " host=" << (group.hostWindow != nil);
  return group && group->_shared && !group->_closing ? group.hostWindow : nil;
}

+ (BrowserWindowInterface*)sharedShownBrowserFor:(BrowserWindowInterface*)browser {
  for (XNSpaceGroup* group in Groups()) {
    if (!group->_shared || group->_closing) {
      continue;
    }
    for (const auto& [sid, member] : group->_members) {
      if (member.browser == browser) {
        if (sid == group->_shown) {
          return nullptr;
        }
        auto shown = group->_members.find(group->_shown);
        return shown == group->_members.end() ? nullptr
                                              : shown->second.browser.get();
      }
    }
  }
  return nullptr;
}

+ (XNSpaceGroup*)groupOfProxy:(NSWindow*)proxy sid:(NSInteger*)sid {
  for (XNSpaceGroup* group in Groups()) {
    for (const auto& [space, member] : group->_members) {
      if (member.window && MemberNSWindow(member.window) == proxy) {
        *sid = space;
        return group;
      }
    }
  }
  return nil;
}

// Shows or hides one member inside the shared window: its views (Chromium's
// content view and its Xenon chrome) and, for a proxy, what Chromium is told
// (visible, key).
- (void)setMember:(xenon::XenonWindow*)window shown:(BOOL)shown {
  if (!window) {
    return;
  }
  NSWindow* own = MemberNSWindow(window);
  window->controller().memberHidden = !shown;
  if (xenon::SharedWindowIsProxy(own)) {
    xenon::SharedWindowSyncFrame(own);
    xenon::SharedWindowSetShown(own, shown);
  } else if (own) {
    own.contentView.hidden = !shown;  // The host member's own content view.
  }
}

- (BOOL)sharedSwapTo:(NSInteger)sid {
  auto it = _members.find(sid);
  if (it == _members.end() || !it->second.window || !self.hostWindow) {
    return NO;
  }
  DVLOG(1) << "XENON-SHARED switch to " << sid << " from " << _shown;
  Member& incoming = it->second;
  xenon::XenonWindow* oldWindow = sid == _shown ? nullptr : self.shownWindow;
  XNChromiumBrowserModel* oldModel = oldWindow ? oldWindow->model() : nil;
  XNChromiumBrowserModel* newModel = incoming.window->model();
  _swapping = YES;
  _shown = sid;
  incoming.shown_once = true;
  [newModel spaceShown];
  [incoming.window->controller() flushPendingReload];
  // Show first, then hide: both happen in this run loop turn (one commit).
  [self setMember:incoming.window shown:YES];
  [self setMember:oldWindow shown:NO];
  [oldModel spaceHidden];
  if (content::WebContents* contents =
          incoming.browser ? incoming.browser->GetTabStripModel()->GetActiveWebContents()
                           : nullptr) {
    if (self.hostWindow.keyWindow) {
      contents->Focus();
    }
  }
  _swapping = NO;
  [self pump];
  return YES;
}

// Host geometry, key status and fullscreen are mirrored to every proxy, so
// each member's BrowserWindow reports the host's bounds / state, hidden ones
// included.
- (void)observeHost {
  NSWindow* host = self.hostWindow;
  if (!host || _hostObservers) {
    return;
  }
  _hostObservers = [NSMutableArray array];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    xenon::SharedWindowSetOrderRequestHandler(^(NSWindow* proxy, BOOL show) {
      NSInteger sid = 0;
      XNSpaceGroup* group = [XNSpaceGroup groupOfProxy:proxy sid:&sid];
      DVLOG(1) << "XENON-SHARED order request space=" << sid << " show=" << show;
      if (group && show && sid != group->_shown && !group->_closing && !Quitting()) {
        [group adoptShownSpace:sid];
      }
    });
  });
  __weak XNSpaceGroup* weakSelf = self;
  NSArray<NSNotificationName>* geometry = @[
    NSWindowDidResizeNotification, NSWindowDidMoveNotification,
    NSWindowDidEndLiveResizeNotification
  ];
  NSArray<NSNotificationName>* forwarded = @[
    NSWindowDidBecomeKeyNotification, NSWindowDidResignKeyNotification,
    NSWindowDidBecomeMainNotification, NSWindowDidResignMainNotification,
    NSWindowWillEnterFullScreenNotification, NSWindowDidEnterFullScreenNotification,
    NSWindowWillExitFullScreenNotification, NSWindowDidExitFullScreenNotification,
    NSWindowDidChangeScreenNotification, NSWindowDidChangeBackingPropertiesNotification,
    NSWindowDidChangeOcclusionStateNotification, NSWindowDidMiniaturizeNotification,
    NSWindowDidDeminiaturizeNotification
  ];
  for (NSNotificationName name in [geometry arrayByAddingObjectsFromArray:forwarded]) {
    const BOOL forward = [forwarded containsObject:name];
    [_hostObservers addObject:[NSNotificationCenter.defaultCenter
                                  addObserverForName:name
                                              object:host
                                               queue:nil
                                          usingBlock:^(NSNotification* note) {
                                            [weakSelf hostNotified:name forward:forward];
                                          }]];
  }
}

- (void)hostNotified:(NSNotificationName)name forward:(BOOL)forward {
  for (const auto& [sid, member] : _members) {
    NSWindow* own = MemberNSWindow(member.window);
    if (!xenon::SharedWindowIsProxy(own)) {
      continue;
    }
    if (forward) {
      xenon::SharedWindowForward(own, name);
    }
    xenon::SharedWindowSyncFrame(own);
  }
}

- (void)stopObservingHost {
  for (id token in _hostObservers) {
    [NSNotificationCenter.defaultCenter removeObserver:token];
  }
  _hostObservers = nil;
}

// A member goes away. The host member closing (the user closed the window)
// closes every member; other members' content views are put back in their
// own windows first. Any other member only leaves the shared window.
- (void)detachShared:(NSInteger)gone {
  const BOOL hostGone = gone == _hostSpace;
  if (hostGone) {
    _closing = YES;
    [self stopObservingHost];
    std::vector<BrowserWindowInterface*> others;
    for (const auto& [sid, member] : _members) {
      NSWindow* own = MemberNSWindow(member.window);
      if (xenon::SharedWindowIsProxy(own)) {
        member.window->controller().memberHidden = YES;
        xenon::SharedWindowRelease(own);
      }
      if (member.browser && sid != gone) {
        others.push_back(member.browser);
      }
    }
    _members.clear();
    _shown = 0;
    if (!Quitting()) {
      for (BrowserWindowInterface* browser : others) {
        if (browser->GetWindow()) {
          browser->GetWindow()->Close();
        }
      }
    }
  } else {
    _members.erase(gone);
    if (gone == _shown && !_closing) {
      _shown = 0;
      [self sharedSwapTo:_hostSpace];
    }
  }
  if (_members.empty()) {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [Groups() removeObjectIdenticalTo:self];
  }
}

#pragma mark Quit

+ (void)rememberShownProfiles {
  PrefService* local_state = g_browser_process ? g_browser_process->local_state() : nullptr;
  if (!local_state) {
    return;
  }
  std::vector<std::string> dirs;
  std::string front;
  for (XNSpaceGroup* group in Groups()) {
    xenon::XenonWindow* window = group.shownWindow;
    if (!window || !window->browser()) {
      continue;
    }
    std::string dir =
        window->browser()->GetProfile()->GetPath().BaseName().AsUTF8Unsafe();
    NSWindow* w = WindowOf(window);
    if (front.empty() || w.isKeyWindow || w.isMainWindow) {
      front = dir;
    }
    if (std::find(dirs.begin(), dirs.end(), dir) == dirs.end()) {
      dirs.push_back(dir);
    }
  }
  if (dirs.empty()) {
    return;
  }
  ScopedListPrefUpdate update(local_state, prefs::kProfilesLastActive);
  update->clear();
  for (const std::string& dir : dirs) {
    update->Append(dir);
  }
  profiles::SetLastUsedProfile(base::FilePath::FromUTF8Unsafe(front));
}

@end
