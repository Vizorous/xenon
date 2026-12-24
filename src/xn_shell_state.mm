// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"

#include <algorithm>
#include <cmath>

NSNotificationName const XNShellStateDidChangeNotification = @"XNShellStateDidChangeNotification";

namespace {

NSString* const kSidebarWidthKey = @"sidebar_width";
NSString* const kSidebarVisibleKey = @"sidebar_visible";
NSString* const kPeekEnabledKey = @"peek_enabled";
NSString* const kInvertMouseSpaceSwitchKey = @"invert_mouse_space_switch";
NSString* const kWarnBeforeClosingWindowKey = @"warn_before_closing_window";

NSURL* g_file_url;

constexpr NSInteger kDefaultSidebarWidth = 248;  // == kXNSidebarWidth.
constexpr NSInteger kSidebarSnapDistance = 8;

struct Saved {
  BOOL loaded = NO;
  BOOL sidebar_visible = YES;
  NSInteger sidebar_width = kDefaultSidebarWidth;
  BOOL peek_enabled = YES;
  BOOL invert_mouse_space_switch = NO;
  BOOL warn_before_closing_window = YES;
};

// Read once per process: a few bytes, before the first window is drawn.
Saved& SavedValues() {
  static Saved saved;
  if (!saved.loaded) {
    saved.loaded = YES;
    NSData* data = g_file_url ? [NSData dataWithContentsOfURL:g_file_url] : nil;
    NSDictionary* dict = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([dict isKindOfClass:NSDictionary.class]) {
      NSNumber* width = dict[kSidebarWidthKey];
      if ([width isKindOfClass:NSNumber.class] &&
          width.doubleValue == std::floor(width.doubleValue) &&
          width.doubleValue >= XNShellState.minSidebarWidth &&
          width.doubleValue <= XNShellState.maxSidebarWidth) {
        saved.sidebar_width = width.integerValue;
      }
      id visible = dict[kSidebarVisibleKey];
      id peek = dict[kPeekEnabledKey];
      saved.sidebar_visible = [visible isKindOfClass:NSNumber.class] ? [visible boolValue] : YES;
      saved.peek_enabled = [peek isKindOfClass:NSNumber.class] ? [peek boolValue] : YES;
      id invert = dict[kInvertMouseSpaceSwitchKey];
      saved.invert_mouse_space_switch = [invert isKindOfClass:NSNumber.class] ? [invert boolValue] : NO;
      id warn = dict[kWarnBeforeClosingWindowKey];
      saved.warn_before_closing_window = [warn isKindOfClass:NSNumber.class] ? [warn boolValue] : YES;
    }
  }
  return saved;
}

// Written at once (atomically): a toggle followed by a quit must stick, and
// it only happens on a user action.
void Save() {
  if (!g_file_url) {
    return;
  }
  const Saved& saved = SavedValues();
  NSDictionary* dict = @{
    @"version" : @1,
    kSidebarVisibleKey : @(saved.sidebar_visible),
    kSidebarWidthKey : @(saved.sidebar_width),
    kPeekEnabledKey : @(saved.peek_enabled),
    kInvertMouseSpaceSwitchKey : @(saved.invert_mouse_space_switch),
    kWarnBeforeClosingWindowKey : @(saved.warn_before_closing_window),
  };
  [[NSJSONSerialization dataWithJSONObject:dict options:NSJSONWritingSortedKeys error:nil]
      writeToURL:g_file_url
      atomically:YES];
}

NSHashTable<XNShellState*>* LiveStates() {
  static NSHashTable<XNShellState*>* states = [NSHashTable weakObjectsHashTable];
  return states;
}

}  // namespace

@implementation XNShellState

+ (NSURL*)fileURL {
  return g_file_url;
}

+ (void)setFileURL:(NSURL*)url {
  g_file_url = [url copy];
  SavedValues() = Saved{};
}

+ (NSInteger)minSidebarWidth {
  return 180;
}

+ (NSInteger)maxSidebarWidth {
  return 344;
}

+ (NSInteger)snappedSidebarWidth:(CGFloat)width {
  const NSInteger points = std::clamp<NSInteger>(std::lround(width), self.minSidebarWidth,
                                                 self.maxSidebarWidth);
  return std::abs(points - kDefaultSidebarWidth) <= kSidebarSnapDistance ? kDefaultSidebarWidth
                                                                         : points;
}

+ (NSInteger)sidebarWidth {
  return SavedValues().sidebar_width;
}

+ (void)setSidebarWidth:(NSInteger)width {
  if (width == self.sidebarWidth || width < self.minSidebarWidth || width > self.maxSidebarWidth) {
    return;
  }
  [self previewSidebarWidth:width];
  Save();
}

+ (void)saveSidebarWidth {
  Save();
}

+ (void)previewSidebarWidth:(NSInteger)width {
  if (width == self.sidebarWidth || width < self.minSidebarWidth || width > self.maxSidebarWidth) {
    return;
  }
  SavedValues().sidebar_width = width;
  for (XNShellState* state in LiveStates()) {
    [NSNotificationCenter.defaultCenter postNotificationName:XNShellStateDidChangeNotification
                                                      object:state];
  }
}

+ (BOOL)defaultSidebarVisible {
  return SavedValues().sidebar_visible;
}

+ (void)setDefaultSidebarVisible:(BOOL)visible {
  SavedValues().sidebar_visible = visible;
  Save();
  for (XNShellState* state in LiveStates()) {
    [state setSidebarVisible:visible peeking:NO];
  }
}

+ (BOOL)defaultPeekEnabled {
  return SavedValues().peek_enabled;
}

+ (void)setDefaultPeekEnabled:(BOOL)enabled {
  SavedValues().peek_enabled = enabled;
  Save();
  for (XNShellState* state in LiveStates()) {
    state.peekEnabled = enabled;
  }
}

+ (BOOL)warnsBeforeClosingWindow {
  return SavedValues().warn_before_closing_window;
}

+ (void)setWarnsBeforeClosingWindow:(BOOL)warns {
  SavedValues().warn_before_closing_window = warns;
  Save();
}

+ (BOOL)invertMouseSpaceSwitch {
  return SavedValues().invert_mouse_space_switch;
}

+ (void)setInvertMouseSpaceSwitch:(BOOL)invert {
  SavedValues().invert_mouse_space_switch = invert;
  Save();
}

- (instancetype)init {
  if ((self = [super init])) {
    _sidebarVisible = SavedValues().sidebar_visible;
    _peekEnabled = SavedValues().peek_enabled;
    _swipeTarget = -1;
    [LiveStates() addObject:self];
  }
  return self;
}

- (void)setSidebarVisible:(BOOL)visible peeking:(BOOL)peeking {
  if (visible == _sidebarVisible && peeking == _peeking) {
    return;
  }
  // Settings saves once before broadcasting the change to every window.
  if (visible != _sidebarVisible && visible != SavedValues().sidebar_visible) {
    SavedValues().sidebar_visible = visible;
    Save();
  }
  _sidebarVisible = visible;
  _peeking = peeking;
  [NSNotificationCenter.defaultCenter postNotificationName:XNShellStateDidChangeNotification
                                                    object:self];
}

- (void)setPeeking:(BOOL)peeking {
  [self setSidebarVisible:_sidebarVisible peeking:peeking];
}

- (void)setSwipeTarget:(NSInteger)target progress:(CGFloat)progress {
  _swipeTarget = progress > 0 ? target : -1;
  _swipeProgress = progress > 0 ? progress : 0;
}

- (void)setPeekEnabled:(BOOL)enabled {
  if (enabled == _peekEnabled) {
    return;
  }
  _peekEnabled = enabled;
  if (SavedValues().peek_enabled != enabled) {
    SavedValues().peek_enabled = enabled;
    Save();
  }
  [NSNotificationCenter.defaultCenter postNotificationName:XNShellStateDidChangeNotification
                                                    object:self];
}

@end
