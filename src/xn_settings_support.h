// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Small layout helpers shared by the Settings window's panes (labels, form
// rows, stacks). Header-only; `using namespace xnsettings;` in a .mm.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_SUPPORT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_SUPPORT_H_

#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace xnsettings {

// Each pane owns selection, drag policy and row content.
inline NSScrollView* TableScroll(NSTableView* table, NSString* columnID, NSString* label,
                                 id<NSTableViewDataSource, NSTableViewDelegate> owner) {
  NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:columnID];
  column.resizingMask = NSTableColumnAutoresizingMask;
  [table addTableColumn:column];
  table.headerView = nil;
  table.backgroundColor = NSColor.clearColor;
  table.accessibilityLabel = label;
  table.dataSource = owner;
  table.delegate = owner;
  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:table.frame];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  scroll.documentView = table;
  scroll.hasVerticalScroller = YES;
  scroll.drawsBackground = NO;
  scroll.borderType = NSNoBorder;
  return scroll;
}

// A proposed file name means export. Import always chooses an existing file.
inline void PickJSON(NSWindow* host, NSString* name, void (^useURL)(NSURL*)) {
  NSSavePanel* panel = name ? NSSavePanel.savePanel : NSOpenPanel.openPanel;
  if (name) panel.nameFieldStringValue = name;
  panel.allowedContentTypes = @[ UTTypeJSON ];
  auto done = ^(NSModalResponse response) {
    if (response == NSModalResponseOK && panel.URL) useURL(panel.URL);
  };
  if (host) [panel beginSheetModalForWindow:host completionHandler:done];
  else done([panel runModal]);
}

// Fixed content width of every pane (the window never changes width).
inline constexpr CGFloat kPaneWidth = 720;
// Width a wrapped note may use inside a pane's insets.
inline constexpr CGFloat kNoteWidth = 640;

inline NSFont* BodyFont() { return [XNTheme fontOfSize:13 weight:NSFontWeightRegular]; }
inline NSFont* SmallFont() { return [XNTheme fontOfSize:12 weight:NSFontWeightRegular]; }

inline NSTextField* Body(NSString* text) { return XNLabel(text, BodyFont(), XNTheme.primaryText); }

inline NSTextField* Note(NSString* text) {
  NSTextField* f = XNLabel(text, SmallFont(), XNTheme.secondaryText);
  f.lineBreakMode = NSLineBreakByWordWrapping;
  f.maximumNumberOfLines = 0;
  f.preferredMaxLayoutWidth = kNoteWidth;
  [f setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                              forOrientation:NSLayoutConstraintOrientationHorizontal];
  return f;
}

inline NSTextField* Title(NSString* text) {
  return XNLabel(text, [XNTheme fontOfSize:22 weight:NSFontWeightSemibold], XNTheme.primaryText);
}

// "label ............ control".
// Every settings row (a label and its control, a list row, a button row) is
// this tall, in every pane, so switches, pop-ups, buttons and fields line up
// to one rhythm. Taller content (a wrapped note, a stacked control) keeps its
// natural height: the row grows, it is never squashed.
inline constexpr CGFloat kSettingsRowHeight = 30;

inline void ApplyRowHeight(NSView* row) {
  [row.heightAnchor constraintGreaterThanOrEqualToConstant:kSettingsRowHeight].active = YES;
  NSLayoutConstraint* exact = [row.heightAnchor constraintEqualToConstant:kSettingsRowHeight];
  // Above a stack view's hugging (750), below the content's required fit.
  exact.priority = NSLayoutPriorityDefaultHigh + 10;
  exact.active = YES;
}

// Horizontal stack at the uniform row height.
inline NSStackView* SettingRow(NSArray<NSView*>* views, CGFloat spacing) {
  NSStackView* s = XNHStack(views, spacing);
  ApplyRowHeight(s);
  return s;
}

inline NSStackView* FormRow(NSString* title, NSView* control) {
  return SettingRow(@[ Body(title), XNFlexibleSpacer(), control ], 12);
}

// Stretches |rows| to the width of |stack| (minus its insets).
inline void FillWidth(NSStackView* stack, NSArray<NSView*>* rows) {
  for (NSView* v in rows) {
    [v.widthAnchor constraintEqualToAnchor:stack.widthAnchor
                                  constant:-(stack.edgeInsets.left + stack.edgeInsets.right)]
        .active = YES;
  }
}

// A pane body: |views| stacked under a title, pinned to the top; the container
// is at least as tall as the stack, so its fitting height is the stack's.
inline NSView* WrapPane(NSArray<NSView*>* views, NSArray<NSView*>* wide) {
  NSView* container = [[NSView alloc] init];
  container.translatesAutoresizingMaskIntoConstraints = NO;
  NSStackView* stack = XNVStack(views, 10);
  stack.edgeInsets = NSEdgeInsetsMake(18, 28, 22, 28);
  [container addSubview:stack];
  [stack.topAnchor constraintEqualToAnchor:container.topAnchor].active = YES;
  [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor].active = YES;
  [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor].active = YES;
  [stack.bottomAnchor constraintLessThanOrEqualToAnchor:container.bottomAnchor].active = YES;
  FillWidth(stack, wide);
  return container;
}

// One topic of a pane: |rows| on a glass card, a hairline between them (Arc's
// partitions). Add the card to the pane's wide views.
inline NSView* GroupCard(NSArray<NSView*>* rows) {
  NSMutableArray<NSView*>* items = [NSMutableArray array];
  for (NSView* row in rows) {
    if (items.count) {
      NSBox* line = [[NSBox alloc] init];
      line.boxType = NSBoxSeparator;
      line.translatesAutoresizingMaskIntoConstraints = NO;
      [items addObject:line];
    }
    [items addObject:row];
  }
  NSStackView* stack = XNVStack(items, 3);
  stack.edgeInsets = NSEdgeInsetsMake(4, 14, 4, 14);
  FillWidth(stack, items);
  XNGlassView* card = [[XNGlassView alloc] initWithFrame:NSMakeRect(0, 0, 100, 40)];
  card.translatesAutoresizingMaskIntoConstraints = NO;
  card.cornerRadius = 12;
  card.contentView = stack;
  return card;
}

}  // namespace xnsettings

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SETTINGS_SUPPORT_H_
