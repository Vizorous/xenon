// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_shortcuts.h"

#import <AppKit/AppKit.h>

#include <string>

#include "base/strings/sys_string_conversions.h"
#include "chrome/app/chrome_command_ids.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "components/prefs/pref_service.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"

namespace xenon {
namespace {

bool g_installed = false;

// Xenon commands that are Chromium accelerators Xenon owns: Chromium's menu
// item with this tag carries the key equivalent, and Chromium dispatches the
// default binding itself (reserved commands before the page).
NSDictionary<NSString*, NSNumber*>* CommandMap() {
  static NSDictionary* map = @{
    @"tab.new" : @(IDC_NEW_TAB),
    @"tab.search" : @(IDC_TAB_SEARCH),
    @"tab.next" : @(IDC_CYCLE_TO_NEXT_TAB),
    @"tab.previous" : @(IDC_CYCLE_TO_PREV_TAB),
    @"tab.pin" : @(IDC_WINDOW_PIN_TAB),
    @"nav.location" : @(IDC_FOCUS_LOCATION),
    @"nav.back" : @(IDC_BACK),
    @"nav.forward" : @(IDC_FORWARD),
    @"nav.reload" : @(IDC_RELOAD),
    @"page.bookmark" : @(IDC_BOOKMARK_THIS_TAB),
    @"window.new" : @(IDC_NEW_WINDOW),
    @"window.settings" : @(IDC_OPTIONS),
  };
  return map;
}

NSDictionary* Load() {
  PrefService* ls = g_browser_process ? g_browser_process->local_state() : nullptr;
  if (!ls) {
    return nil;
  }
  NSData* data = [base::SysUTF8ToNSString(ls->GetString(xprefs::kShortcuts))
      dataUsingEncoding:NSUTF8StringEncoding];
  id obj = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

void Save(NSDictionary* dict) {
  PrefService* ls = g_browser_process ? g_browser_process->local_state() : nullptr;
  NSData* data = [NSJSONSerialization dataWithJSONObject:dict
                                                 options:NSJSONWritingSortedKeys
                                                   error:nil];
  if (ls && data) {
    ls->SetString(xprefs::kShortcuts,
                  std::string(static_cast<const char*>(data.bytes), data.length));
  }
}

}  // namespace

int ChromiumCommandForShortcut(const char* command_id) {
  NSNumber* idc = CommandMap()[base::SysUTF8ToNSString(command_id)];
  return idc ? idc.intValue : 0;
}

void EnsureShortcuts() {
  if (g_installed || !g_browser_process || !g_browser_process->local_state()) {
    return;
  }
  g_installed = true;
  XNShortcutStore* store = [[XNShortcutStore alloc] initWithLoader:^NSDictionary* {
    return Load();
  }
                                                             saver:^(NSDictionary* dict) {
                                                               Save(dict);
                                                             }];
  // Chromium binds ⌃⇥ / ⌃⇧⇥ to Next / Previous Tab; Xenon gives them to the
  // recent-tab switcher, so those two are Xenon's to show and dispatch.
  NSSet* replaced = [NSSet setWithArray:@[ @"tab.next", @"tab.previous" ]];
  NSMutableSet* dispatched = [NSMutableSet setWithArray:CommandMap().allKeys];
  [dispatched minusSet:replaced];
  store.hostDispatchedCommandIDs = dispatched;
  store.hostReplacedCommandIDs = replaced;
  NSMutableDictionary* byTag = [NSMutableDictionary dictionary];
  for (NSString* identifier in CommandMap()) {
    byTag[CommandMap()[identifier]] = [XNShortcutRegistry commandWithIdentifier:identifier];
  }
  store.hostMenuCommand = ^XNShortcutCommand*(NSMenuItem* item) {
    SEL action = item.action;
    bool matches = item.tag == IDC_OPTIONS
        ? action == NSSelectorFromString(@"showPreferences:")
        : action == NSSelectorFromString(@"commandDispatch:") ||
          action == NSSelectorFromString(@"commandDispatchUsingKeyModifiers:");
    return matches ? byTag[@(item.tag)] : nil;
  };
  XNShortcutStore.shared = store;
  // Helium rewrites the accelerators of its menu items when a browser window
  // becomes active: put Xenon's bindings back right after.
  [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeKeyNotification
                                                  object:nil
                                                   queue:nil
                                              usingBlock:^(NSNotification*) {
                                                dispatch_async(dispatch_get_main_queue(), ^{
                                                  XNShortcutApplyToMainMenu();
                                                });
                                              }];
}

}  // namespace xenon
