// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The Settings window shell: toolbar tabs, the pane host (cross-fade, height
// animation) and the keyboard. The panes are in xn_settings_panes.mm, the
// Pathfinder editor in xn_settings_pathfinder_view.mm.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"

#include <algorithm>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

const NSInteger kXNSettingsSectionCount = 7;
NSNotificationName const XNSettingsDidResetNotification = @"XNSettingsDidReset";

namespace {

// Margin between the window and the glass card the panes sit on.
constexpr CGFloat kCardInset = 8;
constexpr NSTimeInterval kFadeDuration = 0.2;
constexpr NSTimeInterval kResizeDuration = 0.2;

// The screen |frame| overlaps most (|NSWindow.screen| is unreliable for a window
// that is not on screen yet).
NSScreen* ScreenOfFrame(NSRect frame) {
  NSScreen* best = nil;
  CGFloat bestArea = 0;
  for (NSScreen* s in NSScreen.screens) {
    NSRect i = NSIntersectionRect(s.frame, frame);
    if (NSWidth(i) * NSHeight(i) > bestArea) {
      bestArea = NSWidth(i) * NSHeight(i);
      best = s;
    }
  }
  return best;
}

NSString* const kPaneIdentifiers[] = {@"general",   @"appearance", @"profiles", @"links",
                                      @"shortcuts", @"privacy",    @"advanced"};
NSString* const kPaneTitles[] = {@"General",   @"Appearance", @"Profiles", @"Links",
                                 @"Shortcuts", @"Privacy",    @"Advanced"};

}  // namespace

NSString* XNSettingsSectionTitle(XNSettingsSection section) {
  return section >= 0 && section < kXNSettingsSectionCount ? kPaneTitles[section] : @"";
}

NSString* XNSettingsSectionIdentifier(XNSettingsSection section) {
  return section >= 0 && section < kXNSettingsSectionCount ? kPaneIdentifiers[section] : @"";
}

#pragma mark - Window

@interface XNSettingsWindow : NSWindow
@property(nonatomic, weak) XNSettingsWindowController* owner;
@end

@implementation XNSettingsWindow
@synthesize owner = _owner;
- (BOOL)canBecomeKeyWindow { return YES; }
- (NSTimeInterval)animationResizeTime:(NSRect)newFrame { return 0.18; }

// Cmd+1...7 pick a pane, Cmd+W closes. A key recorder (Shortcuts pane) that
// has the keyboard gets every key equivalent first.
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  id fr = self.firstResponder;
  if ([fr conformsToProtocol:@protocol(XNSettingsKeyCapturing)] &&
      [(id<XNSettingsKeyCapturing>)fr xn_captureKeyEvent:event]) {
    return YES;
  }
  const NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
  if (mods == NSEventModifierFlagCommand && event.charactersIgnoringModifiers.length == 1) {
    unichar c = [event.charactersIgnoringModifiers characterAtIndex:0];
    if (c >= '1' && c < '1' + kXNSettingsSectionCount) {
      [_owner selectSection:(XNSettingsSection)(c - '1')];
      return YES;
    }
    if (c == 'w') {
      [self performClose:nil];
      return YES;
    }
  }
  return [super performKeyEquivalent:event];
}

// Left / Right move between the toolbar items while no control has the
// keyboard (the toolbar, or nothing, is focused).
- (void)keyDown:(NSEvent*)event {
  const NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
  NSResponder* fr = self.firstResponder;
  BOOL controlFocused = [fr isKindOfClass:NSControl.class] || [fr isKindOfClass:NSText.class] ||
                        [fr isKindOfClass:NSTableView.class];
  if ((mods & ~NSEventModifierFlagFunction & ~NSEventModifierFlagNumericPad) == 0 && !controlFocused) {
    if (event.keyCode == 123) {  // Left.
      [_owner selectPaneByOffset:-1];
      return;
    }
    if (event.keyCode == 124) {  // Right.
      [_owner selectPaneByOffset:1];
      return;
    }
  }
  [super keyDown:event];
}

- (void)cancelOperation:(id)sender {
  [self performClose:nil];
}

// Tab / Shift-Tab (also from a text field's editor) walk the pane's controls
// in reading order, rows of tables included.
- (void)selectNextKeyView:(id)sender { [_owner moveKeyFocusFrom:nil delta:1]; }
- (void)selectPreviousKeyView:(id)sender { [_owner moveKeyFocusFrom:nil delta:-1]; }
- (void)selectKeyViewFollowingView:(NSView*)view { [_owner moveKeyFocusFrom:view delta:1]; }
- (void)selectKeyViewPrecedingView:(NSView*)view { [_owner moveKeyFocusFrom:view delta:-1]; }
@end

#pragma mark - Controller

@interface XNSettingsWindowController () <NSToolbarDelegate>
@end

// A flipped clip view: a pane taller than the window starts at its top.
@interface XNSettingsClipView : NSClipView
@end
@implementation XNSettingsClipView
- (BOOL)isFlipped { return YES; }
@end

@implementation XNSettingsWindowController {
  __weak id<XNBrowserModelProtocol> _model;
  XNPathfinderStore* _store;
  NSArray<id<XNSettingsPane>>* _panes;
  XNGlassView* _glass;
  NSView* _host;
  NSToolbar* _toolbar;
  NSInteger _current;
  NSView* _currentView;
  // The scroll view that holds |_currentView| in the host (fades and removal).
  NSView* _currentContainer;
  id<XNSettingsPane> _currentPane;
  // Bumped when a transition starts or is snapped, so a stale completion
  // handler does nothing.
  NSUInteger _generation;
  BOOL _fadeRunning;
  NSTimer* _resizeTimer;
  NSRect _resizeFrom, _resizeTo;
  CFTimeInterval _resizeStart;
  BOOL _animationsEnabled;
  // -setStore: was called (tests): keep that store instead of following
  // XNPathfinderStore.shared.
  BOOL _customStore;
  // The model's store and its Space list (xn_space_store.h).
  NSArray* _modelObservers;
  id _resetObserver;
  id _moveObserver;
  NSURL* _stateFileURL;
  // Our own -setFrame: calls are not the person moving the window.
  BOOL _settingFrame;
  // A moved window's corner not written yet (debounced: a drag posts many
  // move notifications). Reads of the saved state already include it.
  NSDictionary* _pendingMove;
  NSTimer* _moveFlushTimer;
}

static XNSettingsWindowController* gSharedSettingsController;

+ (instancetype)sharedController {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    gSharedSettingsController = [[XNSettingsWindowController alloc] init];
  });
  return gSharedSettingsController;
}

+ (instancetype)existingSharedController {
  return gSharedSettingsController;
}

- (instancetype)init {
  XNSettingsWindow* window = [[XNSettingsWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, kXNSettingsPaneWidth + 2 * kCardInset, 420)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable
                  backing:NSBackingStoreBuffered
                    defer:YES];
  window.title = @"General";
  window.releasedWhenClosed = NO;
  window.identifier = @"XenonSettingsWindow";
  window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  if ((self = [super initWithWindow:window])) {
    window.owner = self;
    _animationsEnabled = YES;
    _store = XNPathfinderStore.shared;
    _panes = @[
      [[XNGeneralPane alloc] init],   [[XNAppearancePane alloc] init], [[XNProfilesPane alloc] init],
      [[XNLinksPane alloc] init],     [[XNShortcutsPane alloc] init],  [[XNPrivacyPane alloc] init],
      [[XNAdvancedPane alloc] init],
    ];
    [self buildChrome];
    [self buildToolbar];
  }
  return self;
}

- (id<XNBrowserModelProtocol>)model { return _model; }
- (void)setModel:(id<XNBrowserModelProtocol>)model { _model = model; }
- (XNPathfinderStore*)store { return _store; }
- (void)setStore:(XNPathfinderStore*)store {
  _store = store;
  _customStore = YES;
  [self configurePanes];
}
- (XNSettingsSection)currentSection { return (XNSettingsSection)_current; }
- (NSArray<id<XNSettingsPane>>*)panes { return _panes; }
- (id<XNSettingsPane>)currentPane { return _currentPane ?: _panes[(NSUInteger)_current]; }
- (BOOL)animationsEnabled { return _animationsEnabled; }
- (void)setAnimationsEnabled:(BOOL)on { _animationsEnabled = on; }
- (BOOL)transitionRunning { return _fadeRunning || _resizeTimer != nil; }
- (XNGlassView*)glassView { return _glass; }
- (NSView*)sectionView { return _currentView; }
- (NSView*)paneHostView { return _host; }
- (NSScrollView*)sectionScrollView { return (NSScrollView*)_currentContainer; }
- (XNPathfinderSettingsView*)pathfinderView {
  for (id<XNSettingsPane> p in _panes) {
    if ([p isKindOfClass:XNLinksPane.class]) {
      return ((XNLinksPane*)p).viewLoaded ? ((XNLinksPane*)p).pathfinderView : nil;
    }
  }
  return nil;
}

- (BOOL)shouldAnimate {
  return _animationsEnabled && self.window.isVisible &&
         !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

#pragma mark Saved state

static NSString* const kStatePaneKey = @"pane";
static NSString* const kStateTopLeftXKey = @"topLeftX";
static NSString* const kStateTopLeftYKey = @"topLeftY";

- (NSURL*)stateFileURL {
  if (_stateFileURL) {
    return _stateFileURL;
  }
  NSURL* folder = [_model dataFolderURL];
  if (!folder) {
    NSString* bundle = NSBundle.mainBundle.bundleIdentifier;
    NSURL* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    folder = bundle.length ? [support URLByAppendingPathComponent:bundle isDirectory:YES] : nil;
  }
  return [folder URLByAppendingPathComponent:@"Xenon Settings Window.plist"];
}

- (void)setStateFileURL:(NSURL*)url {
  [self flushPendingMove];  // To the file it was meant for.
  _stateFileURL = [url copy];
}

- (NSDictionary*)savedState {
  NSURL* url = self.stateFileURL;
  NSDictionary* d = url ? [NSDictionary dictionaryWithContentsOfURL:url] : nil;
  if (_pendingMove) {
    NSMutableDictionary* m = [(d ?: @{}) mutableCopy];
    [m addEntriesFromDictionary:_pendingMove];
    return m;
  }
  return d ?: @{};
}

- (void)flushPendingMove {
  [_moveFlushTimer invalidate];
  _moveFlushTimer = nil;
  if (!_pendingMove) {
    return;
  }
  NSDictionary* pending = _pendingMove;
  _pendingMove = nil;
  NSURL* url = self.stateFileURL;
  if (!url) {
    return;
  }
  NSMutableDictionary* m = [[self savedState] mutableCopy];
  [m addEntriesFromDictionary:pending];
  [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                         withIntermediateDirectories:YES
                                          attributes:nil
                                               error:nil];
  [m writeToURL:url atomically:YES];
}

- (void)saveStateValue:(id)value forKey:(NSString*)key {
  NSURL* url = self.stateFileURL;
  if (!url) {
    return;
  }
  [self flushPendingMove];
  NSMutableDictionary* d = [[self savedState] mutableCopy];
  d[key] = value;
  [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                         withIntermediateDirectories:YES
                                          attributes:nil
                                               error:nil];
  [d writeToURL:url atomically:YES];
}

- (NSString*)savedPaneIdentifier {
  NSString* ident = [self savedState][kStatePaneKey];
  return [ident isKindOfClass:NSString.class] ? ident : nil;
}

- (BOOL)hasSavedOrigin {
  NSDictionary* d = [self savedState];
  return [d[kStateTopLeftXKey] isKindOfClass:NSNumber.class] && [d[kStateTopLeftYKey] isKindOfClass:NSNumber.class];
}

- (NSPoint)savedTopLeft {
  NSDictionary* d = [self savedState];
  return NSMakePoint([d[kStateTopLeftXKey] doubleValue], [d[kStateTopLeftYKey] doubleValue]);
}

- (void)windowMoved:(NSNotification*)note {
  if (_settingFrame || !self.window.isVisible) {
    return;
  }
  NSRect f = self.window.frame;
  _pendingMove = @{kStateTopLeftXKey : @(NSMinX(f)), kStateTopLeftYKey : @(NSMaxY(f))};
  [_moveFlushTimer invalidate];
  __weak XNSettingsWindowController* weakSelf = self;
  _moveFlushTimer = [NSTimer scheduledTimerWithTimeInterval:0.3
                                                    repeats:NO
                                                      block:^(NSTimer* t) { [weakSelf flushPendingMove]; }];
}

// The frame (size of |f|) with its top-left at the saved corner, when that
// corner is on a screen now (a display that went away is not trusted); kept
// inside that screen's visible frame. Returns NO when there is none.
- (BOOL)restoredFrameFor:(NSRect)f result:(NSRect*)result {
  if (!self.hasSavedOrigin) {
    return NO;
  }
  NSPoint tl = self.savedTopLeft;
  for (NSScreen* s in NSScreen.screens) {
    NSRect sf = s.frame;
    if (tl.x >= NSMinX(sf) - 1 && tl.x < NSMaxX(sf) - 40 && tl.y > NSMinY(sf) + 40 && tl.y <= NSMaxY(sf) + 1) {
      NSRect vf = s.visibleFrame;
      f.origin = NSMakePoint(tl.x, tl.y - NSHeight(f));
      f.origin.x = MAX(NSMinX(vf), MIN(f.origin.x, NSMaxX(vf) - NSWidth(f)));
      f.origin.y = MAX(NSMinY(vf), MIN(f.origin.y, NSMaxY(vf) - NSHeight(f)));
      *result = f;
      return YES;
    }
  }
  return NO;
}

#pragma mark Chrome

- (void)buildChrome {
  // The browser window's backdrop (xn_browser_window_controller.mm): an
  // opaque base, the Figma tint and soft colour pools, under the whole window
  // (the toolbar too: full-size content, transparent title bar), so the glass
  // card has something to refract and the window reads like the sidebar
  // instead of a flat black / grey sheet.
  NSWindow* window = self.window;
  window.styleMask |= NSWindowStyleMaskFullSizeContentView;
  window.titlebarAppearsTransparent = YES;
  // See-through: the window is not opaque and a behind-window blur shows the
  // desktop (and its colours) through a dark shade, instead of an opaque base.
  window.opaque = NO;
  window.backgroundColor = NSColor.clearColor;
  XNBoxView* root = [[XNBoxView alloc] init];
  root.fillColor = NSColor.clearColor;
  window.contentView = root;
  NSVisualEffectView* behind = [[NSVisualEffectView alloc] init];
  behind.translatesAutoresizingMaskIntoConstraints = NO;
  behind.material = NSVisualEffectMaterialHUDWindow;
  behind.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  behind.state = NSVisualEffectStateActive;
  [root addSubview:behind];
  XNPinEdges(behind, root, NSEdgeInsetsZero);
  // No colour wash (the blue / pink / teal pools): the settings stay neutral dark.

  _glass = [[XNGlassView alloc] init];
  _glass.translatesAutoresizingMaskIntoConstraints = NO;
  _glass.cornerRadius = 16;
  _glass.strength = 0.75;
  _glass.blur = 0.75;
  [root addSubview:_glass];

  // The panes' host: clips them (a fading pane stretches with the window) and
  // carries the card outline.
  XNBoxView* host = [[XNBoxView alloc] init];
  host.translatesAutoresizingMaskIntoConstraints = NO;
  host.cornerRadius = 16;
  // Dark and see-through in both appearances (the window is always dark): the
  // glass and the backdrop behind show through a dark shade.
  host.fillColor = XNRGBA(0, 0, 0, 0.5);
  host.borderColor = XNTheme.toolbarSeparator;
  host.borderWidth = 0.5;
  host.clipsContent = YES;
  _host = host;
  _glass.contentView = host;
  XNPinEdges(host, _glass, NSEdgeInsetsZero);
  // Below the title bar and toolbar (the content view runs under them).
  NSLayoutGuide* layout = (NSLayoutGuide*)window.contentLayoutGuide;
  XNActivate(@[
    [_glass.topAnchor constraintEqualToAnchor:layout.topAnchor constant:kCardInset],
    [_glass.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kCardInset],
    [_glass.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-kCardInset],
    [_glass.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-kCardInset],
  ]);
}

// Title bar + toolbar height: the content view runs under them.
- (CGFloat)chromeHeight {
  NSWindow* w = self.window;
  const CGFloat h = NSHeight(w.frame) - NSHeight(w.contentLayoutRect);
  return h > 0 ? h : 0;
}

- (void)buildToolbar {
  _toolbar = [[NSToolbar alloc] initWithIdentifier:@"XenonSettingsToolbar"];
  _toolbar.delegate = self;
  _toolbar.allowsUserCustomization = NO;
  _toolbar.displayMode = NSToolbarDisplayModeIconAndLabel;
  _toolbar.selectedItemIdentifier = kPaneIdentifiers[0];
  self.window.toolbar = _toolbar;
  self.window.toolbarStyle = NSWindowToolbarStylePreference;
}

- (NSArray<NSToolbarItemIdentifier>*)toolbarAllowedItemIdentifiers:(NSToolbar*)toolbar {
  return [self paneIdentifiers];
}
- (NSArray<NSToolbarItemIdentifier>*)toolbarDefaultItemIdentifiers:(NSToolbar*)toolbar {
  return [self paneIdentifiers];
}
- (NSArray<NSToolbarItemIdentifier>*)toolbarSelectableItemIdentifiers:(NSToolbar*)toolbar {
  return [self paneIdentifiers];
}

- (NSArray<NSString*>*)paneIdentifiers {
  NSMutableArray* ids = [NSMutableArray array];
  for (id<XNSettingsPane> p in _panes) {
    [ids addObject:p.identifier];
  }
  return ids;
}

- (NSToolbarItem*)toolbar:(NSToolbar*)toolbar
        itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
    willBeInsertedIntoToolbar:(BOOL)flag {
  for (id<XNSettingsPane> p in _panes) {
    if ([p.identifier isEqualToString:identifier]) {
      NSToolbarItem* item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
      item.label = p.title;
      item.paletteLabel = p.title;
      item.toolTip = p.title;
      item.image = [NSImage imageWithSystemSymbolName:p.symbolName accessibilityDescription:p.title];
      item.target = self;
      item.action = @selector(paneItemClicked:);
      return item;
    }
  }
  return nil;
}

- (void)paneItemClicked:(NSToolbarItem*)sender {
  [self selectPaneWithIdentifier:sender.itemIdentifier];
}

#pragma mark Showing

- (void)configurePanes {
  for (id<XNSettingsPane> p in _panes) {
    XNSettingsPaneBase* pane = (XNSettingsPaneBase*)p;
    pane.model = _model;
    pane.store = _store;
    pane.hostWindow = self.window;
    [pane invalidate];
  }
  [self removeHostedViews];
}

- (void)removeHostedViews {
  _generation++;
  _fadeRunning = NO;
  [self stopResizeTimer];
  for (NSView* v in [_host.subviews copy]) {
    [v removeFromSuperview];
  }
  _currentView = nil;
  _currentContainer = nil;
  _currentPane = nil;
}

- (void)showForModel:(id<XNBrowserModelProtocol>)model
             section:(XNSettingsSection)section
    relativeToWindow:(NSWindow*)parent {
  [self setModel:model];
  if (section == XNSettingsSectionLastUsed) {
    section = XNSettingsSectionGeneral;
    NSString* saved = self.savedPaneIdentifier;
    for (NSUInteger i = 0; saved && i < _panes.count; ++i) {
      if ([_panes[i].identifier isEqualToString:saved]) {
        section = (XNSettingsSection)i;
      }
    }
  }
  [self observeMoves];
  // The shared store may have been installed after this controller was made
  // (Chromium: local state's `xenon.pathfinder`, set up with the first window).
  if (!_customStore) {
    _store = XNPathfinderStore.shared;
  }
  [self configurePanes];
  [self observeChanges];
  // Built hidden: no animation; the frame is right before it is shown.
  [self showPaneAtIndex:section force:YES animated:NO];
  NSRect restored;
  if (!self.window.isVisible && [self restoredFrameFor:self.window.frame result:&restored]) {
    _settingFrame = YES;
    [self.window setFrame:restored display:NO];
    _settingFrame = NO;
  } else if (parent && !self.window.isVisible) {
    NSRect pf = parent.frame;
    NSRect f = self.window.frame;
    f.origin.x = NSMidX(pf) - NSWidth(f) / 2;
    f.origin.y = NSMidY(pf) - NSHeight(f) / 2;
    // Entirely on |parent|'s screen (a small or off-centre parent, e.g. a
    // DevTools window, must not push it onto another display).
    NSScreen* screen = ScreenOfFrame(pf) ?: parent.screen;
    if (screen) {
      NSRect vf = screen.visibleFrame;
      f.size.width = MIN(NSWidth(f), NSWidth(vf));
      f.size.height = MIN(NSHeight(f), NSHeight(vf));
      f.origin.x = MAX(NSMinX(vf), MIN(f.origin.x, NSMaxX(vf) - NSWidth(f)));
      f.origin.y = MAX(NSMinY(vf), MIN(f.origin.y, NSMaxY(vf) - NSHeight(f)));
    }
    _settingFrame = YES;
    [self.window setFrame:f display:NO];
    _settingFrame = NO;
  } else if (!self.window.isVisible) {
    _settingFrame = YES;
    [self.window center];
    _settingFrame = NO;
  }
  // Ordered in, never made the active app: the caller (menu / Cmd+,) is
  // already running in the foreground, a test must not steal focus.
  [self.window orderFront:nil];
  [self.window makeKeyWindow];
}

- (void)modelWillGo:(id<XNBrowserModelProtocol>)gone
        replacement:(id<XNBrowserModelProtocol>)replacement {
  if (!gone || _model != gone) {
    return;
  }
  if (!replacement) {
    [self setModel:nil];
    [self.window orderOut:nil];
    return;
  }
  [self setModel:replacement];
  [self configurePanes];
  [self observeChanges];
  [self showPaneAtIndex:_current force:YES animated:NO];
}

- (void)observeMoves {
  if (!_moveObserver) {
    __weak XNSettingsWindowController* weakSelf = self;
    _moveObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:NSWindowDidMoveNotification
                    object:self.window
                     queue:nil
                usingBlock:^(NSNotification* note) { [weakSelf windowMoved:note]; }];
  }
}

- (void)observeChanges {
  for (id observer in _modelObservers) {
    [NSNotificationCenter.defaultCenter removeObserver:observer];
  }
  if (_resetObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_resetObserver];
    _resetObserver = nil;
  }
  __weak XNSettingsWindowController* weakSelf = self;
  // The Spaces list (in Appearance) follows the model and its window's list.
  void (^changed)(NSNotification*) = ^(NSNotification* note) {
    XNSettingsWindowController* s = weakSelf;
    if (s && s->_current == XNSettingsSectionAppearance && s.window.isVisible &&
        (note.object == s->_model || note.object == s->_model.spaceList)) {
      [s reloadCurrentPane];
    }
  };
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  _modelObservers = @[
    [center addObserverForName:XNSpaceStoreDidChangeNotification object:nil queue:nil usingBlock:changed],
    [center addObserverForName:XNSpaceListDidChangeNotification object:nil queue:nil usingBlock:changed],
  ];
  _resetObserver = [NSNotificationCenter.defaultCenter
      addObserverForName:XNSettingsDidResetNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification* note) {
                XNSettingsWindowController* s = weakSelf;
                if (s && s.window.isVisible) {
                  [s reloadCurrentPane];
                }
              }];
}

- (void)dealloc {
  [_moveFlushTimer invalidate];
  if (_moveObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_moveObserver];
  }
  for (id observer in _modelObservers) {
    [NSNotificationCenter.defaultCenter removeObserver:observer];
  }
  if (_resetObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_resetObserver];
  }
}

// Rebuilds the visible pane from the model (no fade) and refits the window.
- (void)reloadCurrentPane {
  // Other panes are rebuilt when they are shown.
  for (id<XNSettingsPane> p in _panes) {
    if (p != _currentPane) {
      [(XNSettingsPaneBase*)p invalidate];
    }
  }
  [self showPaneAtIndex:_current force:YES animated:NO];
}

#pragma mark Selecting

- (void)selectSection:(XNSettingsSection)section {
  [self showPaneAtIndex:section force:NO animated:YES];
}

- (void)selectPaneWithIdentifier:(NSString*)identifier {
  for (NSUInteger i = 0; i < _panes.count; ++i) {
    if ([_panes[i].identifier isEqualToString:identifier]) {
      [self selectSection:(XNSettingsSection)i];
      return;
    }
  }
}

- (void)selectPaneByOffset:(NSInteger)delta {
  NSInteger i = _current + delta;
  if (i >= 0 && i < (NSInteger)_panes.count) {
    [self selectSection:(XNSettingsSection)i];
  }
}

// Ends a running cross-fade at once: only the current view stays, opaque.
- (void)snapTransition {
  _generation++;
  _fadeRunning = NO;
  for (NSView* v in [_host.subviews copy]) {
    if (v != _currentContainer) {
      [v removeFromSuperview];
    }
  }
  if (_currentContainer) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0;
      _currentContainer.animator.alphaValue = 1;
    }];
    _currentContainer.alphaValue = 1;
  }
}

- (void)showPaneAtIndex:(NSInteger)index force:(BOOL)force animated:(BOOL)animated {
  index = MAX(0, MIN(index, (NSInteger)_panes.count - 1));
  id<XNSettingsPane> pane = _panes[(NSUInteger)index];
  _current = index;
  if (![pane.identifier isEqualToString:self.savedPaneIdentifier]) {
    [self saveStateValue:pane.identifier forKey:kStatePaneKey];
  }
  _toolbar.selectedItemIdentifier = pane.identifier;
  self.window.title = pane.title;
  if (!force && _currentView && pane == _currentPane) {
    return;
  }
  [self snapTransition];
  NSView* old = _currentContainer;
  id<XNSettingsPane> oldPane = _currentPane;
  if (oldPane != pane) {
    [oldPane didHide];
  }
  [pane willShow];
  NSView* paneView = pane.view;
  NSView* view = [self installView:paneView];
  _currentView = paneView;
  _currentContainer = view;
  _currentPane = pane;
  BOOL fade = animated && old && [self shouldAnimate];
  if (fade) {
    view.alphaValue = 0;
    NSUInteger gen = ++_generation;
    _fadeRunning = YES;
    __weak XNSettingsWindowController* weakSelf = self;
    // Finishes the fade (drops the old pane). The animation's completion
    // handler never runs while the window is occluded, so a timer backs it up.
    void (^finish)(void) = ^{
      XNSettingsWindowController* s = weakSelf;
      if (s && gen == s->_generation) {
        [old removeFromSuperview];
        s->_fadeRunning = NO;
      }
    };
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = kFadeDuration;
      ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
      old.animator.alphaValue = 0;
      view.animator.alphaValue = 1;
    }
        completionHandler:finish];
    [NSTimer scheduledTimerWithTimeInterval:kFadeDuration + 0.1
                                    repeats:NO
                                      block:^(NSTimer* t) { finish(); }];
  } else {
    [old removeFromSuperview];
    view.alphaValue = 1;
  }
  [self fitWindowToCurrentPaneAnimated:animated];
  [self configureKeyLoop];
}

// Tab is handled by the window (see XNSettingsWindow), not AppKit's key view
// loop: a loop would miss the controls inside table rows and go stale when
// rows change. Nothing is forced to be the initial first responder, so a
// fresh window keeps the keyboard on the toolbar and Left / Right still
// switch panes until Tab moves into the pane.
- (void)configureKeyLoop {
  self.window.initialFirstResponder = nil;
}

static void CollectKeyViews(NSView* view, NSMutableArray<NSView*>* out) {
  if (!view || view.isHidden || view.alphaValue == 0) {
    return;
  }
  NSUInteger before = out.count;
  for (NSView* sub in view.subviews) {
    CollectKeyViews(sub, out);
  }
  BOOL control = [view isKindOfClass:NSControl.class] && ![view isKindOfClass:NSScroller.class] &&
                 ![view isKindOfClass:NSImageView.class];
  if (control && ((NSControl*)view).isEnabled && view.canBecomeKeyView) {
    NSTextField* tf = [view isKindOfClass:NSTextField.class] ? (NSTextField*)view : nil;
    BOOL staticText = tf && !tf.isEditable && !tf.isSelectable;
    // A table with key-capable controls in its rows is skipped: the controls
    // are the stops (a table without any stays one stop: arrows pick rows).
    BOOL tableWithStops = [view isKindOfClass:NSTableView.class] && out.count > before;
    if (!staticText && !tableWithStops) {
      [out addObject:view];
    }
  }
}

- (NSArray<NSView*>*)keyViewOrder {
  NSMutableArray<NSView*>* views = [NSMutableArray array];
  CollectKeyViews(_currentView, views);
  // Sorted in reading order; controls on one line (within 6 points) by x.
  [views sortUsingComparator:^NSComparisonResult(NSView* a, NSView* b) {
    NSRect ra = [a convertRect:a.bounds toView:nil], rb = [b convertRect:b.bounds toView:nil];
    CGFloat ya = NSMidY(ra), yb = NSMidY(rb);
    if (fabs(ya - yb) > 6) {
      return ya > yb ? NSOrderedAscending : NSOrderedDescending;
    }
    return NSMinX(ra) < NSMinX(rb) ? NSOrderedAscending : NSOrderedDescending;
  }];
  return views;
}

- (NSView*)moveKeyFocusFrom:(NSView*)from delta:(NSInteger)delta {
  NSArray<NSView*>* order = [self keyViewOrder];
  if (order.count == 0) {
    return nil;
  }
  if (!from) {
    NSResponder* fr = self.window.firstResponder;
    if ([fr isKindOfClass:NSText.class] && [((NSText*)fr).delegate isKindOfClass:NSView.class]) {
      from = (NSView*)((NSText*)fr).delegate;
    } else if ([fr isKindOfClass:NSView.class]) {
      from = (NSView*)fr;
    }
  }
  // |from| may be inside a stop (a cell's text view): the nearest ancestor stop.
  NSInteger index = -1;
  for (NSView* v = from; v && index < 0; v = v.superview) {
    NSUInteger i = [order indexOfObjectIdenticalTo:v];
    if (i != NSNotFound) {
      index = (NSInteger)i;
    }
  }
  NSInteger count = (NSInteger)order.count;
  NSInteger next = index < 0 ? (delta > 0 ? 0 : count - 1) : ((index + delta) % count + count) % count;
  NSView* target = order[(NSUInteger)next];
  [self.window makeFirstResponder:target];
  return target;
}

// Puts a pane's view in the host, inside a scroll view that fills the host: a
// pane taller than the window (the window is as tall as the Profiles pane)
// scrolls; a shorter one sits at the top. The pane's own constraints stay
// inside the scroll view, so they never push the window's minimum size
// around. Returns the scroll view.
- (NSView*)installView:(NSView*)view {
  [view removeFromSuperview];
  NSScrollView* scroll = [[NSScrollView alloc] init];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  scroll.drawsBackground = NO;
  scroll.borderType = NSNoBorder;
  scroll.hasVerticalScroller = YES;
  scroll.hasHorizontalScroller = NO;
  scroll.autohidesScrollers = YES;
  scroll.scrollerStyle = NSScrollerStyleOverlay;
  scroll.verticalScrollElasticity = NSScrollElasticityAutomatic;
  XNSettingsClipView* clip = [[XNSettingsClipView alloc] init];
  clip.drawsBackground = NO;
  scroll.contentView = clip;
  scroll.documentView = view;
  scroll.accessibilityElement = NO;
  [_host addSubview:scroll];
  NSView* host = _host;
  NSClipView* contentView = scroll.contentView;
  XNActivate(@[
    [scroll.topAnchor constraintEqualToAnchor:host.topAnchor],
    [scroll.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
    [scroll.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
    [scroll.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
    [view.topAnchor constraintEqualToAnchor:contentView.topAnchor],
    [view.leadingAnchor constraintEqualToAnchor:contentView.leadingAnchor],
    [view.trailingAnchor constraintEqualToAnchor:contentView.trailingAnchor],
  ]);
  return scroll;
}

// The frame that shows the current pane: top edge and left edge fixed, width
// fixed; kept inside the screen's visible frame.
- (NSRect)frameForCurrentPane {
  // Full-size content: the frame is the card plus its insets plus the title
  // bar and toolbar (measured, not derived from the style mask).
  // Same height on every tab: the Profiles pane's. A taller pane scrolls.
  CGFloat paneHeight = self.currentPane.fittingHeight;
  for (id<XNSettingsPane> p in _panes) {
    if ([p.identifier isEqualToString:@"profiles"]) {
      paneHeight = p.fittingHeight;
    }
  }
  CGFloat height = paneHeight + 2 * kCardInset + [self chromeHeight];
  NSRect cur = self.window.frame;
  NSRect f = NSMakeRect(0, 0, kXNSettingsPaneWidth + 2 * kCardInset, height);
  f.origin.x = cur.origin.x;
  f.origin.y = NSMaxY(cur) - NSHeight(f);
  NSScreen* screen = self.window.screen;
  if (screen && self.window.isVisible) {
    NSRect vf = screen.visibleFrame;
    if (NSHeight(f) > NSHeight(vf)) {
      f.size.height = NSHeight(vf);
    }
    f.origin.y = MAX(NSMinY(vf), MIN(f.origin.y, NSMaxY(vf) - NSHeight(f)));
  }
  return f;
}

- (void)fitWindowToCurrentPaneAnimated:(BOOL)animated {
  NSRect f = [self frameForCurrentPane];
  [self stopResizeTimer];
  if (NSEqualRects(f, self.window.frame)) {
    return;
  }
  if (!(animated && [self shouldAnimate])) {
    _settingFrame = YES;
    [self.window setFrame:f display:self.window.isVisible];
    _settingFrame = NO;
    return;
  }
  // Driven by a timer, not -setFrame:animate: (its nested animation can stop a
  // tick short and ignores a new target while it runs).
  _resizeFrom = self.window.frame;
  _resizeTo = f;
  _resizeStart = CACurrentMediaTime();
  __weak XNSettingsWindowController* weakSelf = self;
  _resizeTimer = [NSTimer timerWithTimeInterval:1.0 / 60
                                        repeats:YES
                                          block:^(NSTimer* t) { [weakSelf resizeTick]; }];
  [NSRunLoop.currentRunLoop addTimer:_resizeTimer forMode:NSRunLoopCommonModes];
}

- (void)stopResizeTimer {
  [_resizeTimer invalidate];
  _resizeTimer = nil;
}

- (void)resizeTick {
  double t = MIN(1.0, (CACurrentMediaTime() - _resizeStart) / kResizeDuration);
  double e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2;  // ease in-out
  NSRect f = t >= 1.0 ? _resizeTo : NSMakeRect(
      NSMinX(_resizeFrom) + (NSMinX(_resizeTo) - NSMinX(_resizeFrom)) * e,
      NSMinY(_resizeFrom) + (NSMinY(_resizeTo) - NSMinY(_resizeFrom)) * e,
      NSWidth(_resizeFrom) + (NSWidth(_resizeTo) - NSWidth(_resizeFrom)) * e,
      NSHeight(_resizeFrom) + (NSHeight(_resizeTo) - NSHeight(_resizeFrom)) * e);
  _settingFrame = YES;
  [self.window setFrame:f display:YES];
  _settingFrame = NO;
  if (t >= 1.0) {
    [self stopResizeTimer];
  }
}

@end
