// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon element gallery: one window, a grid of tiles. Every tile hosts a LIVE
// instance of the real production Xenon class (compiled from the same .mm
// files as the standalone app), fed only through the mock engine and public
// model APIs. Edit e.g. xn_command_bar.mm, run ./build.sh run, and the tile
// shows the change.
//
// Each tile: title, class name + source file, a state picker, Reload, and Open
// (a fresh instance of the same element in its own resizable window).
// Menus are real NSMenu objects built by Xenon code; the tile lists their live
// items and "Pop up" shows the real menu.
//
// Env: XN_GALLERY_TESTING_DISPLAY=1 puts the window on the screen named
// "Testing Display" (and never activates the app).

#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include <functional>
#import "chrome/browser/ui/cocoa/xenon/standalone/xn_mock_engine.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_find_bar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_icon_picker.h"
#import "chrome/browser/ui/cocoa/xenon/xn_mock_page_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"
#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_panes.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_engine.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tab_switcher.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"


// Private builders of XNToolbarBubbleView (the popover contents). Declared
// here only; the implementation is the production one.
@interface XNToolbarBubbleView (XNGalleryPrivate)
- (NSView*)extensionsMenuView;
- (NSView*)downloadsView;
@end

static XNMockEngine* gEngine;

static NSTextField* Label(NSString* s, CGFloat size, NSFontWeight w, NSColor* c) {
  NSTextField* l = [NSTextField labelWithString:s];
  l.font = [NSFont systemFontOfSize:size weight:w];
  l.textColor = c;
  l.lineBreakMode = NSLineBreakByTruncatingMiddle;
  l.translatesAutoresizingMaskIntoConstraints = NO;
  return l;
}

static XNSpace* CurrentSpace() {
  id<XNSpaceList> list = gEngine.spaceList;
  return list.spaces[(NSUInteger)list.currentSpaceIndex];
}

static NSArray<XNPathfinderProfile*>* MockProfiles() {
  return @[
    [XNPathfinderProfile profileWithID:@"Default" name:@"Personal" glyph:@"P"
                                 color:NSColor.systemBlueColor loaded:YES],
    [XNPathfinderProfile profileWithID:@"Profile 2" name:@"Work" glyph:@"W"
                                 color:NSColor.systemGreenColor loaded:YES],
    [XNPathfinderProfile profileWithID:@"Profile 3" name:@"School" glyph:@"S"
                                 color:NSColor.systemOrangeColor loaded:NO],
  ];
}

#pragma mark Menu mirror

// Lists a real NSMenu's items (title, image, key equivalent, submenu, state)
// as AppKit shows them; "Pop up" opens the real menu.
@interface XNGalleryMenuView : NSView
- (instancetype)initWithMenu:(NSMenu*)menu;
@property(nonatomic, readonly) NSMenu* mirroredMenu;
@end

@implementation XNGalleryMenuView
- (instancetype)initWithMenu:(NSMenu*)menu {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 260, 100)])) {
    _mirroredMenu = menu;
    [menu update];
    NSStackView* stack = [NSStackView stackViewWithViews:@[]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 1;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    NSButton* pop = [NSButton buttonWithTitle:@"Pop up real menu"
                                       target:self
                                       action:@selector(popUp:)];
    pop.controlSize = NSControlSizeSmall;
    [stack addArrangedSubview:pop];
    for (NSMenuItem* item in menu.itemArray) {
      if (item.hidden) continue;
      if (item.separatorItem) {
        NSBox* sep = [[NSBox alloc] init];
        sep.boxType = NSBoxSeparator;
        [stack addArrangedSubview:sep];
        [sep.widthAnchor constraintEqualToConstant:240].active = YES;
        continue;
      }
      NSMutableString* key = [NSMutableString string];
      if (item.keyEquivalent.length) {
        NSEventModifierFlags m = item.keyEquivalentModifierMask;
        if (m & NSEventModifierFlagControl) [key appendString:@"⌃"];
        if (m & NSEventModifierFlagOption) [key appendString:@"⌥"];
        if (m & NSEventModifierFlagShift) [key appendString:@"⇧"];
        if (m & NSEventModifierFlagCommand) [key appendString:@"⌘"];
        [key appendString:item.keyEquivalent.uppercaseString];
      }
      NSString* text = [NSString stringWithFormat:@"%@%@%@%@",
                        item.state == NSControlStateValueOn ? @"✓ " : @"   ",
                        item.title.length ? item.title : item.attributedTitle.string ?: @"",
                        item.hasSubmenu ? @"  ▸" : @"",
                        key.length ? [@"    " stringByAppendingString:key] : @""];
      NSTextField* l = Label(text, 12, NSFontWeightRegular,
                             item.enabled ? NSColor.labelColor : NSColor.tertiaryLabelColor);
      if (item.image) {
        NSImageView* iv = [NSImageView imageViewWithImage:item.image];
        NSStackView* row = [NSStackView stackViewWithViews:@[ iv, l ]];
        row.spacing = 4;
        [stack addArrangedSubview:row];
      } else {
        [stack addArrangedSubview:l];
      }
    }
    [self addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
      [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:4],
      [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
      [stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor],
      [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-4],
    ]];
    self.frame = NSMakeRect(0, 0, 280, stack.fittingSize.height + 8);
  }
  return self;
}
- (BOOL)isFlipped {
  return YES;
}
- (void)popUp:(id)sender {
  [_mirroredMenu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, 0) inView:sender];
}
@end

#pragma mark Tile spec

typedef NSView* (^XNBuild)(NSString* state, NSView* host);

@interface XNGallerySpec : NSObject
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* className;
@property(nonatomic, copy) NSString* file;
@property(nonatomic, copy) NSString* note;  // "mocked page content", etc.
@property(nonatomic, copy) NSArray<NSString*>* states;
@property(nonatomic, copy) XNBuild build;
// Element fills the host (overlays) instead of being centred at its size.
@property(nonatomic) BOOL fill;
@property(nonatomic) BOOL scroll;  // Tall element: put it in a scroll view.
// Sits over web content in the browser: the tile offers a page backdrop
// (XNMockPageView) and places the element where the browser does.
@property(nonatomic) BOOL overPage;
@property(nonatomic) NSInteger placement;  // XNPlace*.
@property(nonatomic) NSSize openSize;
@end
@implementation XNGallerySpec
@end

static XNGallerySpec* Spec(NSString* title, NSString* cls, NSString* file,
                           NSArray<NSString*>* states, XNBuild build) {
  XNGallerySpec* s = [[XNGallerySpec alloc] init];
  s.title = title;
  s.className = cls;
  s.file = file;
  s.states = states.count ? states : @[ @"default" ];
  s.build = build;
  s.openSize = NSMakeSize(900, 700);
  return s;
}

// Puts |element| in |host|: fill, centred at its own size, or scrollable.
enum { XNPlaceCenter = 0, XNPlaceTopRight, XNPlaceTopLeft, XNPlaceTopCenter };

static NSArray<NSString*>* BackdropNames() {
  return @[ @"light page", @"dark page", @"colourful page", @"plain" ];
}

// The real web-contents stand-in, fed a mock tab: the GitHub/Helium sample
// site (headline, text, image blocks, buttons) in light or dark, or the
// generic page with a coloured hero.
static NSView* MakeBackdrop(NSString* name, NSRect frame) {
  if ([name isEqualToString:@"plain"] || !name) return nil;
  XNMockPageView* page = [[XNMockPageView alloc] initWithFrame:frame];
  page.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  if ([name isEqualToString:@"colourful page"]) {
    page.tab = [XNTab tabWithTitle:@"Summer Festival 2026"
                               url:@"https://festival.example.org/lineup"
                      faviconColor:NSColor.systemPinkColor];
    page.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  } else {
    page.tab = [XNTab tabWithTitle:@"imputnet/helium"
                               url:@"https://github.com/imputnet/helium"
                      faviconColor:NSColor.systemGrayColor];
    page.appearance = [NSAppearance appearanceNamed:[name isEqualToString:@"dark page"]
                                                        ? NSAppearanceNameDarkAqua
                                                        : NSAppearanceNameAqua];
  }
  return page;
}

// NSPopover's own frame (AppKit's popover material) around a popover's
// content view, as the browser shows it; the content is the real Xenon view.
static NSView* InPopoverFrame(NSView* content, CGFloat width) {
  // Exactly what the browser puts in the NSPopover (XNPopoverContent).
  NSView* host = [XNToolbarBubbleView popoverHostForContent:content width:width];
  NSVisualEffectView* fx = [[NSVisualEffectView alloc] initWithFrame:host.bounds];
  fx.material = NSVisualEffectMaterialPopover;
  fx.blendingMode = NSVisualEffectBlendingModeWithinWindow;
  fx.state = NSVisualEffectStateActive;
  fx.wantsLayer = YES;
  fx.layer.cornerRadius = 12;
  fx.layer.masksToBounds = YES;
  host.frame = fx.bounds;
  [fx addSubview:host];
  return fx;
}

static void Mount(XNGallerySpec* spec, NSView* host, NSString* state,
                  NSString* backdrop) {
  for (NSView* v in [host.subviews copy]) [v removeFromSuperview];
  if (spec.overPage) {
    NSView* page = MakeBackdrop(backdrop, host.bounds);
    if (page) [host addSubview:page];
  }
  NSView* element = spec.build(state, host);
  if (!element) return;
  if (element.superview == host) return;  // The builder mounted it (overlays).
  if (spec.fill) {
    element.frame = host.bounds;
    element.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [host addSubview:element];
    return;
  }
  NSSize size = element.frame.size;
  // fittingSize only for constraint-based elements, before they join a
  // window: on frame-based views it recursed in updateConstraints (crash).
  NSSize fit = size;
  if (!element.translatesAutoresizingMaskIntoConstraints)
    fit = element.fittingSize;
  if (size.width < 1 || size.height < 1 || fit.height > size.height) {
    size = NSMakeSize(MAX(size.width, fit.width), MAX(size.height, fit.height));
    element.translatesAutoresizingMaskIntoConstraints = YES;
    element.frame = NSMakeRect(0, 0, size.width, size.height);
  }
  if (spec.scroll || size.height > host.bounds.size.height ||
      size.width > host.bounds.size.width) {
    NSScrollView* sv = [[NSScrollView alloc] initWithFrame:host.bounds];
    sv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    sv.hasVerticalScroller = YES;
    sv.hasHorizontalScroller = YES;
    sv.drawsBackground = NO;
    XNFlippedView* doc = [[XNFlippedView alloc]
        initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    element.frame = NSMakeRect(0, 0, size.width, size.height);
    [doc addSubview:element];
    sv.documentView = doc;
    [host addSubview:sv];
    return;
  }
  const NSSize H = host.bounds.size;
  const CGFloat top = H.height - size.height - 10;  // Browser: 10 below the content top.
  NSPoint o = NSMakePoint(floor((H.width - size.width) / 2),
                          floor((H.height - size.height) / 2));
  NSAutoresizingMaskOptions mask = NSViewMinXMargin | NSViewMaxXMargin |
                                   NSViewMinYMargin | NSViewMaxYMargin;
  switch (spec.placement) {
    case XNPlaceTopRight:  // Find bar (kFindBarMargin 14), toolbar bubbles.
      o = NSMakePoint(H.width - size.width - 14, top);
      mask = NSViewMinXMargin | NSViewMinYMargin;
      break;
    case XNPlaceTopLeft:  // Bubbles anchored under the omnibox.
      o = NSMakePoint(14, top);
      mask = NSViewMaxXMargin | NSViewMinYMargin;
      break;
    case XNPlaceTopCenter:
      o.y = top;
      mask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin;
      break;
  }
  element.frame = NSMakeRect(o.x, o.y, size.width, size.height);
  element.autoresizingMask = mask;
  [host addSubview:element];
}

#pragma mark Tile view

@interface XNGalleryTile : NSView
- (instancetype)initWithSpec:(XNGallerySpec*)spec;
@property(nonatomic, readonly) XNGallerySpec* spec;
- (void)reload;
@end

@implementation XNGalleryTile {
  NSPopUpButton* _statePopup;
  NSPopUpButton* _backdropPopup;
  NSView* _host;
  NSMutableArray<NSWindow*>* _openWindows;
}

- (instancetype)initWithSpec:(XNGallerySpec*)spec {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 460, 400)])) {
    _spec = spec;
    _openWindows = [NSMutableArray array];
    self.wantsLayer = YES;
    self.layer.cornerRadius = 10;
    self.layer.borderWidth = 1;

    NSTextField* title = Label(spec.title, 13, NSFontWeightSemibold, NSColor.labelColor);
    NSString* meta = [NSString stringWithFormat:@"%@ · %@%@", spec.className, spec.file,
                      spec.note.length ? [NSString stringWithFormat:@" · %@", spec.note] : @""];
    NSTextField* sub = Label(meta, 10.5, NSFontWeightRegular, NSColor.secondaryLabelColor);
    sub.toolTip = meta;
    _statePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _statePopup.controlSize = NSControlSizeSmall;
    _statePopup.font = [NSFont systemFontOfSize:11];
    [_statePopup addItemsWithTitles:spec.states];
    _statePopup.target = self;
    _statePopup.action = @selector(reload);
    _statePopup.translatesAutoresizingMaskIntoConstraints = NO;
    NSButton* reload = [NSButton buttonWithTitle:@"Reload" target:self action:@selector(reload)];
    NSButton* open = [NSButton buttonWithTitle:@"Open" target:self action:@selector(openFull:)];
    for (NSButton* b in @[ reload, open ]) {
      b.controlSize = NSControlSizeSmall;
      b.font = [NSFont systemFontOfSize:11];
      b.translatesAutoresizingMaskIntoConstraints = NO;
    }
    _host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 440, 320)];
    _host.wantsLayer = YES;
    _host.layer.masksToBounds = YES;
    _host.layer.cornerRadius = 6;
    _host.translatesAutoresizingMaskIntoConstraints = NO;
    _backdropPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _backdropPopup.controlSize = NSControlSizeMini;
    _backdropPopup.font = [NSFont systemFontOfSize:10];
    [_backdropPopup addItemsWithTitles:BackdropNames()];
    _backdropPopup.target = self;
    _backdropPopup.action = @selector(reload);
    _backdropPopup.translatesAutoresizingMaskIntoConstraints = NO;
    _backdropPopup.hidden = !spec.overPage;
    _backdropPopup.toolTip = @"Backdrop (XNMockPageView)";
    for (NSView* v in @[ title, sub, _statePopup, reload, open, _backdropPopup, _host ])
      [self addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
      [_backdropPopup.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
      [_backdropPopup.centerYAnchor constraintEqualToAnchor:sub.centerYAnchor],
    ]];
    [NSLayoutConstraint activateConstraints:@[
      [title.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
      [title.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
      [title.trailingAnchor constraintLessThanOrEqualToAnchor:_statePopup.leadingAnchor constant:-6],
      [open.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
      [open.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
      [reload.trailingAnchor constraintEqualToAnchor:open.leadingAnchor constant:-4],
      [reload.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
      [_statePopup.trailingAnchor constraintEqualToAnchor:reload.leadingAnchor constant:-4],
      [_statePopup.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
      [_statePopup.widthAnchor constraintLessThanOrEqualToConstant:150],
      [sub.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:2],
      [sub.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
      [sub.trailingAnchor constraintEqualToAnchor:spec.overPage ? _backdropPopup.leadingAnchor
                                                                 : self.trailingAnchor
                                         constant:-10],
      [_host.topAnchor constraintEqualToAnchor:sub.bottomAnchor constant:6],
      [_host.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
      [_host.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
      [_host.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-8],
    ]];
  }
  return self;
}

- (void)updateLayer {
  self.layer.backgroundColor = [NSColor.controlBackgroundColor colorWithAlphaComponent:0.6].CGColor;
  self.layer.borderColor = NSColor.separatorColor.CGColor;
  _host.layer.backgroundColor = [NSColor.windowBackgroundColor blendedColorWithFraction:0.04
                                                                                ofColor:NSColor.labelColor].CGColor;
}

- (BOOL)wantsUpdateLayer {
  return YES;
}

- (void)reload {
  [self layoutSubtreeIfNeeded];
  @try {
    Mount(_spec, _host, _statePopup.titleOfSelectedItem ?: @"default",
          _backdropPopup.titleOfSelectedItem);
  } @catch (NSException* e) {
    NSTextField* l = Label([NSString stringWithFormat:@"Exception: %@", e.reason], 11,
                           NSFontWeightRegular, NSColor.systemRedColor);
    l.frame = NSInsetRect(_host.bounds, 8, 8);
    l.translatesAutoresizingMaskIntoConstraints = YES;
    [_host addSubview:l];
  }
}

- (void)openFull:(id)sender {
  NSWindow* w = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, _spec.openSize.width, _spec.openSize.height)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskResizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  w.releasedWhenClosed = NO;
  w.title = [NSString stringWithFormat:@"%@ — %@", _spec.title, _statePopup.titleOfSelectedItem];
  [w center];
  [w makeKeyAndOrderFront:nil];
  [_openWindows addObject:w];
  Mount(_spec, w.contentView, _statePopup.titleOfSelectedItem ?: @"default",
        _backdropPopup.titleOfSelectedItem);
}
@end

#pragma mark The elements

static NSView* Centered(NSView* v) {
  return v;
}

static NSArray<XNGallerySpec*>* AllSpecs() {
  NSMutableArray<XNGallerySpec*>* specs = [NSMutableArray array];
  XNGallerySpec* s;

  // Command bar: an overlay that fills its host and centres its panel.
  s = Spec(@"Command bar", @"XNCommandBar", @"xn_command_bar.mm",
           @[ @"empty", @"typing 'git'", @"typing 'xenon'", @"long text", @"new-tab mode" ],
           ^NSView*(NSString* state, NSView* host) {
             XNCommandBar.suppressDictationForTesting = YES;
             XNCommandBar* bar = [[XNCommandBar alloc] initWithModel:gEngine];
             bar.frame = host.bounds;
             bar.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
             [host addSubview:bar];
             if ([state isEqualToString:@"new-tab mode"]) bar.mode = XNCommandBarModeNewTab;
             __weak XNCommandBar* weakBar = bar;
             bar.onDismiss = ^{
               [weakBar removeFromSuperview];
             };
             [bar layoutSubtreeIfNeeded];
             bar.contentRect = host.bounds;
             NSString* text = @"";
             if ([state hasPrefix:@"typing 'git'"]) text = @"git";
             if ([state hasPrefix:@"typing 'xenon'"]) text = @"xenon";
             if ([state isEqualToString:@"long text"])
               text = @"https://example.com/a/very/long/path/that/keeps/going/and/going?q=liquid+glass+browser";
             [bar presentWithText:text];
             return bar;
           });
  s.fill = YES;
  s.note = @"mock autocomplete";
  [specs addObject:s];

  // Permission prompt.
  s = Spec(@"Permission prompt", @"XNPermissionPromptView", @"xn_permission_prompt_view.mm",
           @[ @"2 choices", @"3 choices", @"multi-permission", @"long origin" ],
           ^NSView*(NSString* state, NSView* host) {
             XNPermissionPrompt* p = [[XNPermissionPrompt alloc] init];
             p.origin = [state isEqualToString:@"long origin"]
                            ? @"subdomain.of.a-really-long-example-domain.co.uk"
                            : @"maps.example.com";
             p.title = [NSString stringWithFormat:@"%@ wants to", p.origin];
             p.lines = @[ [XNPermissionLine lineWithSymbol:@"location" text:@"Know your location"] ];
             if ([state isEqualToString:@"multi-permission"]) {
               p.lines = @[
                 [XNPermissionLine lineWithSymbol:@"camera" text:@"Use your camera"],
                 [XNPermissionLine lineWithSymbol:@"mic" text:@"Use your microphone"],
               ];
             }
             p.allowTitle = @"Allow while visiting the site";
             p.blockTitle = @"Never allow";
             if (![state isEqualToString:@"2 choices"]) p.allowOnceTitle = @"Allow this time";
             else p.allowTitle = @"Allow";
             p.chipText = @"Location blocked";
             p.chipSymbol = @"location.slash";
             return [[XNPermissionPromptView alloc] initWithPrompt:p];
           });
  s.note = @"mocked page content (origin)";
  [specs addObject:s];

  // Find bar.
  s = Spec(@"Find bar", @"XNFindBarView", @"xn_find_bar_view.mm",
           @[ @"empty", @"3 of 12", @"no matches", @"long query" ],
           ^NSView*(NSString* state, NSView* host) {
             NSSize size = XNFindBarView.preferredSize;
             XNFindBarView* bar = [[XNFindBarView alloc]
                 initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
             if ([state isEqualToString:@"3 of 12"]) {
               bar.text = @"xenon";
               [bar setActiveOrdinal:3 total:12];
             } else if ([state isEqualToString:@"no matches"]) {
               bar.text = @"zzqx";
               [bar setActiveOrdinal:0 total:0];
             } else if ([state isEqualToString:@"long query"]) {
               bar.text = @"a rather long search phrase that overflows";
               [bar setActiveOrdinal:1 total:2];
             }
             return bar;
           });
  s.note = @"mocked page content (match counts)";
  [specs addObject:s];

  // Emoji / icon picker (the popover content of XNEmojiPickerButton).
  s = Spec(@"Emoji / icon picker", @"XNIconPickerView", @"xn_icon_picker.mm",
           @[ @"emoji", @"symbols", @"emoji search 'cat'", @"symbols search 'star'" ],
           ^NSView*(NSString* state, NSView* host) {
             XNIconPickerView* v = [[XNIconPickerView alloc] initWithFrame:NSZeroRect];
             v.currentIcon = CurrentSpace().emoji;
             if ([state hasPrefix:@"symbols"]) v.mode = XNIconPickerModeSymbols;
             if ([state hasSuffix:@"'cat'"]) v.query = @"cat";
             if ([state hasSuffix:@"'star'"]) v.query = @"star";
             [v reload];
             return v;
           });
  s.openSize = NSMakeSize(500, 520);
  [specs addObject:s];

  // Emoji picker button (opens the real NSPopover).
  s = Spec(@"Emoji picker button", @"XNEmojiPickerButton", @"xn_dialogs.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             XNEmojiPickerButton* b = [[XNEmojiPickerButton alloc]
                 initWithFrame:NSMakeRect(0, 0, 44, 44)];
             b.emoji = CurrentSpace().emoji;
             return b;
           });
  s.note = @"click: real popover";
  [specs addObject:s];

  // Customize Space panel (NSPopover content in the browser).
  s = Spec(@"Customize Space", @"XNCustomizeSpacePanel", @"xn_dialogs.mm",
           @[ @"current space", @"second space" ],
           ^NSView*(NSString* state, NSView* host) {
             NSArray<XNSpace*>* spaces = gEngine.spaceList.spaces;
             XNSpace* space = [state isEqualToString:@"second space"] && spaces.count > 1
                                  ? spaces[1] : CurrentSpace();
             XNCustomizeSpacePanel* panel = [[XNCustomizeSpacePanel alloc] initWithSpace:space];
             panel.onBackgroundChanged = ^(NSArray<NSColor*>* points, NSString* pattern,
                                           CGFloat opacity, uint32_t seed) {
               [gEngine setBackgroundPoints:points patternID:pattern patternOpacity:opacity
                                       seed:seed forSpace:space];
             };
             return panel;
           });
  s.openSize = NSMakeSize(520, 760);
  [specs addObject:s];

  // New Space form (NSAlert accessory in the browser).
  s = Spec(@"New Space form", @"XNNewSpaceForm", @"xn_dialogs.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             return [[XNNewSpaceForm alloc] initWithDefaultEmoji:@"🚀"
                                                 placeholderName:@"Space 4"];
           });
  s.note = @"alert accessory";
  [specs addObject:s];

  // Save password bubble.
  s = Spec(@"Save password bubble", @"XNSavePasswordBubbleView", @"xn_dialogs.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             return [[XNSavePasswordBubbleView alloc] initWithUsername:@"test@example.com"
                                                              password:@"fixture-pw"];
           });
  s.note = @"mocked page content";
  [specs addObject:s];

  // Ctrl+Tab switcher: the real switcher draws its panel into the host.
  s = Spec(@"Ctrl+Tab tab switcher", @"XNTabSwitcher", @"xn_tab_switcher.mm",
           @[ @"next (Ctrl+Tab)", @"next x2", @"previous (Ctrl+Shift+Tab)" ],
           ^NSView*(NSString* state, NSView* host) {
             static NSMutableArray* keep;
             if (!keep) keep = [NSMutableArray array];
             [keep removeAllObjects];
             XNFlippedView* root = [[XNFlippedView alloc] initWithFrame:host.bounds];
             root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
             [host addSubview:root];
             XNTabSwitcher.showDelay = 0;
             XNTabSwitcher* sw = [[XNTabSwitcher alloc]
                 initWithHostView:root
                    modelProvider:^id<XNBrowserModelProtocol> { return gEngine; }];
             [keep addObject:sw];
             // A synthesized key event object (never posted): Ctrl held.
             NSEvent* ev = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                       modifierFlags:NSEventModifierFlagControl timestamp:0
                                        windowNumber:host.window.windowNumber context:nil
                                          characters:@"\t" charactersIgnoringModifiers:@"\t"
                                           isARepeat:NO keyCode:48];
             NSInteger step = [state hasPrefix:@"previous"] ? -1 : 1;
             [sw stepBy:step event:ev];
             [sw stepBy:0 event:ev];  // Shows the panel at once.
             if ([state isEqualToString:@"next x2"]) [sw stepBy:1 event:ev];
             return root;
           });
  s.note = @"mocked page content (thumbnails)";
  [specs addObject:s];

  // Toolbar ⋯ app menu.
  s = Spec(@"Toolbar ⋯ menu", @"NSMenu via XNCreateBrowserAppMenu",
           @"xn_commands.mm / xn_toolbar_bubble_view.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             XNToolbarBubbleView* tb = [[XNToolbarBubbleView alloc] initWithModel:gEngine];
             objc_setAssociatedObject(host, "tb", tb, OBJC_ASSOCIATION_RETAIN);
             return [[XNGalleryMenuView alloc] initWithMenu:[tb makeAppMenu]];
           });
  s.scroll = YES;
  [specs addObject:s];

  // Extensions menu popover content.
  s = Spec(@"Extensions menu (puzzle)", @"XNToolbarBubbleView -extensionsMenuView",
           @"xn_toolbar_bubble_view.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             XNToolbarBubbleView* tb = [[XNToolbarBubbleView alloc] initWithModel:gEngine];
             objc_setAssociatedObject(host, "tb", tb, OBJC_ASSOCIATION_RETAIN);
             return InPopoverFrame([tb extensionsMenuView], 320);
           });
  s.note = @"mock extensions";
  [specs addObject:s];

  // Downloads popover content.
  s = Spec(@"Downloads bubble", @"XNToolbarBubbleView -downloadsView",
           @"xn_toolbar_bubble_view.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             XNToolbarBubbleView* tb = [[XNToolbarBubbleView alloc] initWithModel:gEngine];
             objc_setAssociatedObject(host, "tb", tb, OBJC_ASSOCIATION_RETAIN);
             return InPopoverFrame([tb downloadsView], 360);
           });
  s.note = @"mock downloads";
  [specs addObject:s];

  // Pathfinder link-routing popup / undo toast.
  s = Spec(@"Link routing (Pathfinder)", @"XNPathfinderPopupView", @"xn_pathfinder_popup.mm",
           @[ @"ask", @"auto (undo toast)", @"smart check" ],
           ^NSView*(NSString* state, NSView* host) {
             NSArray<XNPathfinderProfile*>* profiles = MockProfiles();
             XNPathfinderSuggestion* sug = [[XNPathfinderSuggestion alloc] init];
             sug.url = @"https://github.com/example/repo";
             sug.host = @"github.com";
             sug.target = profiles[1];
             sug.otherTargets = @[ profiles[0], profiles[2] ];
             sug.kind = [state hasPrefix:@"auto"]    ? XNPathfinderSuggestionKindAuto
                        : [state hasPrefix:@"smart"] ? XNPathfinderSuggestionKindSmart
                                                     : XNPathfinderSuggestionKindAsk;
             sug.offersCheckOthers = sug.kind == XNPathfinderSuggestionKindSmart;
             XNPathfinderPopupView* v = [[XNPathfinderPopupView alloc] initWithSuggestion:sug];
             return v;
           });
  [specs addObject:s];

  // Pathfinder options menu.
  s = Spec(@"Link routing options menu", @"XNPathfinderPopupView.optionsMenu",
           @"xn_pathfinder_popup.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             NSArray<XNPathfinderProfile*>* profiles = MockProfiles();
             XNPathfinderSuggestion* sug = [[XNPathfinderSuggestion alloc] init];
             sug.url = @"https://github.com/example";
             sug.host = @"github.com";
             sug.target = profiles[1];
             sug.otherTargets = @[ profiles[0] ];
             XNPathfinderPopupView* v = [[XNPathfinderPopupView alloc] initWithSuggestion:sug];
             objc_setAssociatedObject(host, "pf", v, OBJC_ASSOCIATION_RETAIN);
             return [[XNGalleryMenuView alloc] initWithMenu:v.optionsMenu];
           });
  [specs addObject:s];

  // Sidebar context menus (real menus from XNSidebarView).
  NSArray* menus = @[ @"tab context menu", @"favorite context menu", @"space menu",
                      @"settings menu" ];
  s = Spec(@"Sidebar context menus", @"XNSidebarView menus", @"xn_sidebar_view.mm", menus,
           ^NSView*(NSString* state, NSView* host) {
             XNSidebarView* sb = [[XNSidebarView alloc] initWithModel:gEngine];
             [sb reload];
             objc_setAssociatedObject(host, "sb", sb, OBJC_ASSOCIATION_RETAIN);
             NSMenu* m = nil;
             if ([state hasPrefix:@"tab"]) m = [sb contextMenuForTabAtIndex:0];
             else if ([state hasPrefix:@"favorite"]) {
               XNTab* fav = CurrentSpace().favorites.firstObject;
               m = fav ? [sb contextMenuForFavorite:fav] : nil;
             } else if ([state hasPrefix:@"space"]) m = [sb spaceMenu];
             else m = [sb settingsMenu];
             if (!m) return Label(@"(no menu for this state)", 12, NSFontWeightRegular,
                                  NSColor.secondaryLabelColor);
             return [[XNGalleryMenuView alloc] initWithMenu:m];
           });
  s.scroll = YES;
  [specs addObject:s];

  // Icon picker variants menu (skin tones).
  s = Spec(@"Emoji variants menu", @"XNIconPickerView -variantsMenuForEntryAtIndex:",
           @"xn_icon_picker.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             XNIconPickerView* v = [[XNIconPickerView alloc] initWithFrame:NSZeroRect];
             v.query = @"thumbs";
             [v reload];
             objc_setAssociatedObject(host, "ip", v, OBJC_ASSOCIATION_RETAIN);
             for (NSInteger i = 0; i < (NSInteger)v.entries.count; ++i) {
               NSMenu* m = [v variantsMenuForEntryAtIndex:i];
               if (m) return [[XNGalleryMenuView alloc] initWithMenu:m];
             }
             return Label(@"(no entry with variants)", 12, NSFontWeightRegular,
                          NSColor.secondaryLabelColor);
           });
  [specs addObject:s];

  // Settings panes (the real pane objects; the settings window hosts these).
  struct PaneDef { NSString* title; Class cls; };
  PaneDef panes[] = {
    { @"General", [XNGeneralPane class] },   { @"Appearance", [XNAppearancePane class] },
    { @"Profiles", [XNProfilesPane class] }, { @"Links", [XNLinksPane class] },
    { @"Shortcuts", [XNShortcutsPane class] }, { @"Privacy", [XNPrivacyPane class] },
    { @"Advanced", [XNAdvancedPane class] },
  };
  for (const PaneDef& def : panes) {
    Class cls = def.cls;
    s = Spec([@"Settings: " stringByAppendingString:def.title], NSStringFromClass(cls),
             @"xn_settings_panes.mm", @[],
             ^NSView*(NSString* state, NSView* host) {
               XNSettingsPaneBase* pane = [[cls alloc] init];
               pane.model = gEngine;
               pane.store = XNPathfinderStore.shared;
               pane.hostWindow = host.window;
               objc_setAssociatedObject(host, "pane", pane, OBJC_ASSOCIATION_RETAIN);
               [pane willShow];
               NSView* v = pane.view;
               v.translatesAutoresizingMaskIntoConstraints = YES;
               v.frame = NSMakeRect(0, 0, kXNSettingsPaneWidth, pane.fittingHeight);
               return v;
             });
    s.scroll = YES;
    s.openSize = NSMakeSize(kXNSettingsPaneWidth + 20, 760);
    [specs addObject:s];
  }

  // Mock page (what the gallery uses in place of WebContents).
  s = Spec(@"Mock page (WebContents stand-in)", @"XNMockPageView", @"xn_mock_page_view.mm", @[],
           ^NSView*(NSString* state, NSView* host) {
             XNMockPageView* v = [[XNMockPageView alloc] initWithFrame:host.bounds];
             return v;
           });
  s.fill = YES;
  s.note = @"mocked page content";
  [specs addObject:s];
  (void)Centered;
  // Elements that overlay page content in the browser, and where they sit.
  NSDictionary<NSString*, NSNumber*>* overPage = @{
    @"Command bar" : @(XNPlaceCenter),
    @"Permission prompt" : @(XNPlaceTopLeft),
    @"Find bar" : @(XNPlaceTopRight),
    @"Save password bubble" : @(XNPlaceTopLeft),
    @"Ctrl+Tab tab switcher" : @(XNPlaceCenter),
    @"Extensions menu (puzzle)" : @(XNPlaceTopRight),
    @"Downloads bubble" : @(XNPlaceTopRight),
    @"Link routing (Pathfinder)" : @(XNPlaceTopLeft),
  };
  for (XNGallerySpec* spec in specs) {
    NSNumber* place = overPage[spec.title];
    if (place) {
      spec.overPage = YES;
      spec.placement = place.integerValue;
    }
  }
  return specs;
}

#pragma mark App

// Test-capture window that draws as the active window without activating the
// app (never steals focus).
@interface XNAlwaysActiveWindow : NSWindow
@end
@implementation XNAlwaysActiveWindow
- (BOOL)isKeyWindow { return YES; }
- (BOOL)isMainWindow { return YES; }
@end

@interface XNGalleryDelegate : NSObject <NSApplicationDelegate>
@end

@implementation XNGalleryDelegate {
  NSWindow* _window;
  NSMutableArray<XNGalleryTile*>* _tiles;
  NSView* _grid;
  NSScrollView* _scroll;
}

- (void)applicationDidFinishLaunching:(NSNotification*)note {
  NSApp.mainMenu = XNCreateMainMenu(@"Xenon Gallery");
  XNPathfinderStore.shared.profilesProvider = ^NSArray<XNPathfinderProfile*>* {
    return MockProfiles();
  };
  gEngine = [XNMockEngine sampleEngine];

  // --snapshot=<tile title> --out=<png> [--state=<state>] [--size=WxH]: renders
  // the tile into an off-screen window (never shown) to a PNG and exits.
  NSString *snapTile = nil, *snapOut = nil, *snapState = nil;
  NSSize snapSize = NSZeroSize;
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg hasPrefix:@"--snapshot="]) snapTile = [arg substringFromIndex:11];
    if ([arg hasPrefix:@"--out="]) snapOut = [arg substringFromIndex:6];
    if ([arg hasPrefix:@"--state="]) snapState = [arg substringFromIndex:8];
    if ([arg hasPrefix:@"--size="]) {
      NSArray* wh = [[arg substringFromIndex:7] componentsSeparatedByString:@"x"];
      if (wh.count == 2) snapSize = NSMakeSize([wh[0] doubleValue], [wh[1] doubleValue]);
    }
  }
  // --popover-snapshot=<png> [--dump]: shows a real NSPopover from a window on
  // "Testing Display" (never the real displays), captures the popover window
  // and exits.
  NSString* popSnap = nil;
  BOOL dump = NO;
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg hasPrefix:@"--popover-snapshot="]) popSnap = [arg substringFromIndex:19];
    if ([arg isEqualToString:@"--dump"]) dump = YES;
  }
  // --bg-snapshot=<png> [--count=2|3]: the Space background on Testing Display.
  NSString* bgSnap = nil;
  int bgCount = 3;
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg hasPrefix:@"--bg-snapshot="]) bgSnap = [arg substringFromIndex:14];
    if ([arg hasPrefix:@"--count="]) bgCount = [[arg substringFromIndex:8] intValue];
  }
  // --tile-live=<title> --out=<png>: the tile in a real (shown) window on
  // Testing Display, captured through the window server.
  NSString* liveTile = nil;
  for (NSString* arg in NSProcessInfo.processInfo.arguments) {
    if ([arg hasPrefix:@"--tile-live="]) liveTile = [arg substringFromIndex:12];
  }
  if (liveTile && snapOut) {
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    NSScreen* test = nil;
    for (NSScreen* sc in NSScreen.screens) {
      if ([sc.localizedName hasPrefix:@"Testing Display"]) { test = sc; break; }
    }
    if (!test) { fprintf(stderr, "no Testing Display\n"); exit(2); }
    for (XNGallerySpec* spec in AllSpecs()) {
      if (![spec.title isEqualToString:liveTile]) continue;
      NSRect f = test.frame;
      NSWindow* w = [[XNAlwaysActiveWindow alloc] initWithContentRect:NSMakeRect(NSMinX(f) + 200, NSMinY(f) + 300, 700, 500)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
      w.releasedWhenClosed = NO;
      w.backgroundColor = [NSColor colorWithWhite:0.6 alpha:1];
      Mount(spec, w.contentView, snapState ?: spec.states.firstObject ?: @"default", nil);
      [w orderFront:nil];
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
      system([NSString stringWithFormat:@"/usr/sbin/screencapture -x -o -l %ld '%@'",
                                        (long)w.windowNumber, snapOut].UTF8String);
    }
    exit(0);
  }
  if (bgSnap) {
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    NSScreen* test = nil;
    for (NSScreen* sc in NSScreen.screens) {
      if ([sc.localizedName hasPrefix:@"Testing Display"]) { test = sc; break; }
    }
    if (!test) { fprintf(stderr, "no Testing Display\n"); exit(2); }
    NSRect f = test.frame;
    NSWindow* w = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(f) + 100, NSMinY(f) + 200, 1280, 720)
                                              styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.releasedWhenClosed = NO;
    XNSpaceBackgroundView* bg = [[XNSpaceBackgroundView alloc] initWithFrame:NSMakeRect(0, 0, 1280, 720)];
    bg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [w.contentView addSubview:bg];
    bg.hidden = NO;
    NSArray* pts = bgCount == 2
        ? @[ [NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1], [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1] ]
        : @[ [NSColor colorWithSRGBRed:0 green:0.8 blue:0 alpha:1], [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1],
             [NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1] ];
    [bg setPoints:pts patternID:@"none" patternOpacity:0 animated:NO];
    [w orderFront:nil];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
    system([NSString stringWithFormat:@"/usr/sbin/screencapture -x -o -l %ld '%@'",
                                      (long)w.windowNumber, bgSnap].UTF8String);
    exit(0);
  }
  if (popSnap) {
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    NSScreen* test = nil;
    for (NSScreen* sc in NSScreen.screens) {
      if ([sc.localizedName hasPrefix:@"Testing Display"]) { test = sc; break; }
    }
    if (!test) { fprintf(stderr, "no Testing Display\n"); exit(2); }
    NSRect f = test.frame;
    NSWindow* w = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(f) + 200, NSMinY(f) + 300, 700, 500)
                                              styleMask:NSWindowStyleMaskTitled
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.releasedWhenClosed = NO;
    w.backgroundColor = [NSColor colorWithWhite:0.6 alpha:1];
    [w orderFront:nil];
    NSView* anchor = [[NSView alloc] initWithFrame:NSMakeRect(40, 380, 120, 30)];
    [w.contentView addSubview:anchor];
    XNCustomizeSpacePanel* panel = [[XNCustomizeSpacePanel alloc] initWithSpace:CurrentSpace()];
    NSViewController* vc = [[NSViewController alloc] init];
    vc.view = panel;
    NSPopover* pop = [[NSPopover alloc] init];
    pop.behavior = NSPopoverBehaviorApplicationDefined;
    pop.contentViewController = vc;
    pop.contentSize = panel.frame.size;
    [pop showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMaxX];
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
    XNApplyCommandBarMaterialToPopover(pop);
    for (NSString* arg in NSProcessInfo.processInfo.arguments) {
      if ([arg hasPrefix:@"--page="]) {
        [panel.presetCarousel setPage:[[arg substringFromIndex:7] integerValue] animated:NO];
      }
    }
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.6]];
    NSWindow* pw = panel.window;
    if (dump) {
      std::function<void(NSView*, int)> rec = [&](NSView* v, int d) {
        fprintf(stderr, "%*s%s %s\n", d * 2, "", NSStringFromClass(v.class).UTF8String,
                NSStringFromRect(v.frame).UTF8String);
        if (d < 3) for (NSView* c in v.subviews) rec(c, d + 1);
      };
      fprintf(stderr, "popover window %s %s\n", NSStringFromClass(pw.class).UTF8String,
              NSStringFromRect(pw.frame).UTF8String);
      rec(pw.contentView.superview, 0);
    }
    system([NSString stringWithFormat:@"/usr/sbin/screencapture -x -o -l %ld '%@'",
                                      (long)pw.windowNumber, popSnap].UTF8String);
    exit(0);
  }
  if (snapTile && snapOut) {
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    for (XNGallerySpec* spec in AllSpecs()) {
      if (![spec.title isEqualToString:snapTile]) continue;
      NSSize size = NSEqualSizes(snapSize, NSZeroSize) ? spec.openSize : snapSize;
      NSWindow* w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
      w.releasedWhenClosed = NO;
      Mount(spec, w.contentView, snapState ?: spec.states.firstObject ?: @"default", nil);
      [w.contentView layoutSubtreeIfNeeded];
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
      NSView* v = w.contentView;
      NSBitmapImageRep* rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
      [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
      [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:snapOut
                                                                              atomically:YES];
    }
    exit(0);
  }

  _window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 1880, 1000)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  _window.title = @"Xenon Gallery";
  _window.releasedWhenClosed = NO;
  NSView* content = _window.contentView;

  NSSegmentedControl* appearance = [NSSegmentedControl
      segmentedControlWithLabels:@[ @"System", @"Light", @"Dark" ]
                    trackingMode:NSSegmentSwitchTrackingSelectOne
                          target:self
                          action:@selector(appearanceChanged:)];
  appearance.selectedSegment = XNCurrentAppearanceChoice();
  NSColorWell* well = [NSColorWell colorWellWithStyle:NSColorWellStyleMinimal];
  well.color = CurrentSpace().backgroundPoints.firstObject ?: NSColor.systemPurpleColor;
  well.target = self;
  well.action = @selector(accentChanged:);
  NSButton* reloadAll = [NSButton buttonWithTitle:@"Reload all" target:self
                                           action:@selector(reloadAll:)];
  NSTextField* hint = Label(@"Live production classes · mock engine · Space accent:",
                            12, NSFontWeightRegular, NSColor.secondaryLabelColor);
  NSStackView* bar = [NSStackView stackViewWithViews:@[ appearance, hint, well, reloadAll ]];
  bar.spacing = 10;
  bar.translatesAutoresizingMaskIntoConstraints = NO;
  [content addSubview:bar];

  _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
  _scroll.hasVerticalScroller = YES;
  _scroll.drawsBackground = NO;
  _scroll.translatesAutoresizingMaskIntoConstraints = NO;
  _grid = [[XNFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 1880, 100)];
  _scroll.documentView = _grid;
  [content addSubview:_scroll];
  [NSLayoutConstraint activateConstraints:@[
    [bar.topAnchor constraintEqualToAnchor:content.topAnchor constant:10],
    [bar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14],
    [_scroll.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:10],
    [_scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
    [_scroll.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    [_scroll.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
  ]];

  _tiles = [NSMutableArray array];
  for (XNGallerySpec* spec in AllSpecs()) {
    XNGalleryTile* tile = [[XNGalleryTile alloc] initWithSpec:spec];
    tile.translatesAutoresizingMaskIntoConstraints = YES;
    [_grid addSubview:tile];
    [_tiles addObject:tile];
  }
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(layoutGrid)
                                               name:NSWindowDidResizeNotification
                                             object:_window];

  BOOL testing = [NSProcessInfo.processInfo.environment[@"XN_GALLERY_TESTING_DISPLAY"]
      isEqualToString:@"1"];
  NSScreen* target = nil;
  if (testing) {
    for (NSScreen* screen in NSScreen.screens) {
      if ([screen.localizedName hasPrefix:@"Testing Display"]) target = screen;
    }
    if (!target) {
      fprintf(stderr, "xn_gallery: no \"Testing Display\" screen; refusing to show.\n");
      exit(2);
    }
    NSRect f = target.visibleFrame;
    [_window setFrame:NSMakeRect(f.origin.x, f.origin.y, f.size.width, f.size.height)
              display:NO];
    [_window orderFrontRegardless];  // Never activates the app.
    fprintf(stderr, "xn_gallery: window %ld on Testing Display %s\n",
            (long)_window.windowNumber, NSStringFromRect(_window.frame).UTF8String);
  } else if (NSString* want = NSProcessInfo.processInfo.environment[@"XN_GALLERY_SCREEN"]) {
    // XN_GALLERY_SCREEN=<name prefix>: open on that screen (owner viewing).
    for (NSScreen* screen in NSScreen.screens) {
      if ([screen.localizedName hasPrefix:want]) target = screen;
    }
    NSRect f = (target ?: NSScreen.mainScreen).visibleFrame;
    [_window setFrame:NSInsetRect(f, 20, 20) display:NO];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
  } else {
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
  }
  [self layoutGrid];
  [self reloadAll:nil];
  // XN_GALLERY_SCROLL=<y>: scroll the grid (for captures without input).
  NSString* y = NSProcessInfo.processInfo.environment[@"XN_GALLERY_SCROLL"];
  if (y.length) [_grid scrollPoint:NSMakePoint(0, y.doubleValue)];
}

- (void)layoutGrid {
  const CGFloat w = 460, h = 420, gap = 12;
  CGFloat avail = MAX(w, _scroll.contentSize.width - gap);
  NSInteger cols = MAX(1, (NSInteger)floor(avail / (w + gap)));
  NSInteger i = 0;
  for (XNGalleryTile* t in _tiles) {
    t.frame = NSMakeRect(gap + (i % cols) * (w + gap), gap + (i / cols) * (h + gap), w, h);
    ++i;
  }
  NSInteger rows = ((NSInteger)_tiles.count + cols - 1) / cols;
  _grid.frame = NSMakeRect(0, 0, avail + gap, gap + rows * (h + gap));
}

- (void)reloadAll:(id)sender {
  [_grid layoutSubtreeIfNeeded];
  for (XNGalleryTile* t in _tiles) [t reload];
}

- (void)appearanceChanged:(NSSegmentedControl*)sender {
  XNApplyAppearance((XNAppearanceChoice)sender.selectedSegment);
  [self reloadAll:nil];
}

- (void)accentChanged:(NSColorWell*)sender {
  XNSpace* space = CurrentSpace();
  [gEngine setBackgroundPoints:@[ sender.color ]
                     patternID:space.patternID ?: @"none"
                patternOpacity:space.patternOpacity
                      forSpace:space];
  [self reloadAll:nil];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)app {
  return YES;
}
@end

int main(int argc, const char** argv) {
  @autoreleasepool {
    // No window restoration and no "reopen windows?" prompt after a kill.
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
      @"ApplePersistenceIgnoreState" : @YES,
      @"NSQuitAlwaysKeepsWindows" : @NO,
    }];
    NSApplication* app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    for (int i = 1; i < argc; ++i) {
      if (!strcmp(argv[i], "--appearance=dark")) XNApplyAppearance(XNAppearanceChoiceDark);
      if (!strcmp(argv[i], "--appearance=light")) XNApplyAppearance(XNAppearanceChoiceLight);
    }
    XNGalleryDelegate* delegate = [[XNGalleryDelegate alloc] init];
    app.delegate = delegate;
    [app run];
  }
  return 0;
}
