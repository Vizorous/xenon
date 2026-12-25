// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// XNBrowserWindowController as the tour's host (xn_tour.h): anchors, the
// numbers the tour reacts to, and the staging it asks for. Only public API of
// the window controller, so the main file stays as it is.

#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"
#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"

@interface XNBrowserWindowController (Tour) <XNTourHost>
@end

@implementation XNBrowserWindowController (Tour)

- (NSView*)tourOverlayHostView {
  return self.chromeRootView ?: self.window.contentView;
}

- (BOOL)tourIsPrivate {
  return self.privateWindow;
}

- (XNTourAnchor*)tourAnchorForTarget:(XNTourTarget)target {
  XNSidebarView* sidebar = self.sidebar;
  id<XNBrowserModelProtocol> model = self.model;
  XNSpace* space = model.store.space;
  // A hidden sidebar: nothing of it to point at but the floating toggle.
  const BOOL sidebarShown = self.sidebarVisible || self.sidebarPeeking;
  auto sidebarPart = [&](NSView* view) -> XNTourAnchor* {
    if (!sidebarShown || !view || !view.window || view.hidden) return nil;
    return [XNTourAnchor anchorWithView:view];
  };
  switch (target) {
    case XNTourTargetSidebar:
    case XNTourTargetSidebarEdge:
      if (sidebarShown) return sidebarPart(sidebar);
      return self.floatingToggle.window ? [XNTourAnchor anchorWithView:self.floatingToggle] : nil;
    case XNTourTargetTabList: {
      XNTab* active = model.store.activeTab;
      XNSidebarTabRow* row = active ? [sidebar visibleRowForTab:active] : nil;
      return sidebarPart(row) ?: sidebarPart(sidebar.tabListScrollView);
    }
    case XNTourTargetPinnedArea: {
      XNTab* firstPinned = space.pinnedCount > 0 ? space.tabs.firstObject : nil;
      XNSidebarTabRow* row = firstPinned ? [sidebar visibleRowForTab:firstPinned] : nil;
      return sidebarPart(row) ?: sidebarPart(sidebar.spaceHeader);
    }
    case XNTourTargetFavorites:
      return sidebarPart(space.favorites.count ? sidebar.favoritesBoxView : sidebar.favoritesEmptyView);
    case XNTourTargetSpaceSwitcher:
      return sidebarPart(sidebar.spaceHeader);
    case XNTourTargetCustomize:
      return sidebarPart(sidebar.customizeButton);
    case XNTourTargetCommandBar:
      return self.commandBar ? [XNTourAnchor anchorWithView:self.commandBar] : nil;
    case XNTourTargetToolbar: {
      if (self.commandBar) return [XNTourAnchor anchorWithView:self.commandBar];
      NSView* bar = self.toolbar;
      return bar.window && !bar.hidden ? [XNTourAnchor anchorWithView:bar] : nil;
    }
    case XNTourTargetPage: {
      NSView* page = self.webContentsContainer;
      return page.window ? [XNTourAnchor anchorWithView:page] : nil;
    }
    case XNTourTargetWindow:
      return nil;
  }
  return nil;
}

- (NSDictionary<NSString*, NSNumber*>*)tourSnapshot {
  id<XNBrowserModelProtocol> model = self.model;
  XNSpace* space = model.store.space;
  return @{
    @"spaces" : @(model.spaceList.spaces.count),
    @"spaceIndex" : @(model.spaceList.currentSpaceIndex),
    @"pinned" : @(space.pinnedCount),
    @"folders" : @(space.folders.count),
    @"tabs" : @(space.tabs.count),
    @"favorites" : @(space.favorites.count),
    @"archived" : @(model.store.archivedTabs.count),
    @"sidebarVisible" : @(self.sidebarVisible),
    @"customizeOpen" : @(self.customizePanel != nil),
    @"archiveInterval" : @((NSInteger)model.archiveInterval),
  };
}

- (NSString*)tourSpaceNameAtIndex:(NSInteger)index {
  NSArray<XNSpace*>* spaces = self.model.spaceList.spaces;
  if (index >= 0 && index < (NSInteger)spaces.count && spaces[index].name.length) {
    return spaces[index].name;
  }
  return @"Work";
}

- (void)tourOpenSettingsSection:(NSInteger)section {
  [[XNSettingsWindowController sharedController] showForModel:self.model
                                                      section:(XNSettingsSection)section
                                             relativeToWindow:self.window];
}

- (void)tourPerformCommand:(XNTourCommand)command {
  id<XNBrowserModelProtocol> model = self.model;
  switch (command) {
    case XNTourCommandNewSpaceForm:
      [self newSpace:nil];
      self.spaceCreationForm.nameField.stringValue = @"Work";
      break;
    case XNTourCommandCustomizeSpace:
      [self customizeCurrentSpace];
      break;
    case XNTourCommandSampleTabs:
      while (model.store.space.tabs.count < 2) {
        [model addNewTabWithURL:model.store.space.tabs.count ? @"https://example.org/" : @"https://example.com/"];
      }
      break;
    case XNTourCommandOpenSettings:
      [self showSettings:nil];
      break;
    case XNTourCommandShowAccessPage: {
      NSString* path = XNTourResourcePath(@"you-need-access", @"html");
      if (path) [model addNewTabWithURL:[NSURL fileURLWithPath:path].absoluteString];
      break;
    }
    case XNTourCommandShowDemoPathfinder: {
      // The bundled "You need access" page, and the real popup naming the
      // next Space. Switch only animates: nothing navigates.
      [self tourPerformCommand:XNTourCommandShowAccessPage];
      NSArray<XNSpace*>* spaces = model.spaceList.spaces;
      NSInteger other = model.spaceList.currentSpaceIndex == 0 ? 1 : 0;
      XNSpace* target = other < (NSInteger)spaces.count ? spaces[other] : nil;
      NSColor* color = target.backgroundPoints.firstObject ?: [NSColor systemBlueColor];
      XNPathfinderSuggestion* s = [[XNPathfinderSuggestion alloc] init];
      s.kind = XNPathfinderSuggestionKindAsk;
      s.url = @"https://docs.example.com/you-need-access";
      s.host = @"docs.example.com";
      s.target = [XNPathfinderProfile profileWithID:@"xenon-tour-example"
                                               name:[self tourSpaceNameAtIndex:other]
                                              glyph:target.emoji.length ? target.emoji : @"W"
                                              color:color
                                             loaded:YES];
      XNPathfinderPopupView* popup = [self showPathfinderSuggestion:s];
      popup.demo = YES;
      __weak NSWindow* window = self.window;
      popup.onDemoSwitch = ^{
        XNTourNoteAction(window, XNTourActionDemoSwitched);
      };
      break;
    }
    case XNTourCommandNone:
      break;
  }
}

// Help > Take the Tour (tag: the track; Settings "Show tour again": tag 0, the
// track picked in the welcome, Full when there was none).
- (void)takeTour:(id)sender {
  const NSInteger tag = [sender respondsToSelector:@selector(tag)] ? [sender tag] : 0;
  if (tag == XNTourTrackFull || tag == XNTourTrackArc) {
    [XNTourController startTrack:(XNTourTrack)tag forHost:self];
  } else {
    id saved = [XNTourStore state][@"track"];
    [XNTourController startTrack:[saved isEqual:@"arc"] ? XNTourTrackArc : XNTourTrackFull forHost:self];
  }
}

@end
