// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_toolbar_bubble_view.h"

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

const CGFloat kXNToolbarHeight = 44;
const CGFloat kXNToolbarMaxWidth = 860;

#pragma mark - XNOmniboxView

@interface XNOmniboxView () <NSTextFieldDelegate>
@end

@implementation XNOmniboxView {
  id<XNBrowserModelProtocol> _model;
  XNBoxView* _pill;
  NSImageView* _securityIcon;
  NSTextField* _host;
  NSTextField* _path;
  NSTextField* _editor;
  XNIconButton* _star;
  XNIconButton* _pin;
  NSString* _urlBeforeEditing;
  BOOL _selectingText;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _model = model;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    // Figma 3:34: h 32, capsule, pl 10, pr 6, gap 8.
    _pill = [[XNBoxView alloc] init];
    _pill.capsule = YES;
    _pill.fillColor = XNTheme.omniboxFill;
    __weak XNOmniboxView* weakSelf = self;
    _pill.onClick = ^(NSEvent* event) {
      if (weakSelf.onOpenRequest) {
        weakSelf.onOpenRequest();
      } else {
        [weakSelf beginEditing];
      }
    };
    [self addSubview:_pill];
    XNPinEdges(_pill, self, NSEdgeInsetsZero);

    _securityIcon = [[NSImageView alloc] init];
    _securityIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _securityIcon.contentTintColor = [XNTheme textWithAlpha:0.6];
    [_pill addSubview:_securityIcon];

    _host = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightMedium],
                    XNTheme.primaryText);
    _path = XNLabel(@"", [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
                    [XNTheme textWithAlpha:0.5]);
    [_host setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                    forOrientation:
                                        NSLayoutConstraintOrientationHorizontal];
    [_path setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:
                                        NSLayoutConstraintOrientationHorizontal];
    [_pill addSubview:_host];
    [_pill addSubview:_path];

    _editor = [[NSTextField alloc] init];
    _editor.translatesAutoresizingMaskIntoConstraints = NO;
    _editor.bezeled = NO;
    _editor.bordered = NO;
    _editor.drawsBackground = NO;
    _editor.focusRingType = NSFocusRingTypeNone;
    _editor.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
    _editor.textColor = XNTheme.primaryText;
    _editor.usesSingleLineMode = YES;
    _editor.lineBreakMode = NSLineBreakByTruncatingTail;
    _editor.cell.scrollable = YES;
    _editor.placeholderAttributedString = [[NSAttributedString alloc]
        initWithString:@"Search or enter address"
            attributes:@{
              NSFontAttributeName : _editor.font,
              NSForegroundColorAttributeName : [XNTheme textWithAlpha:0.45],
            }];
    _editor.delegate = self;
    _editor.hidden = YES;
    [_pill addSubview:_editor];

    _star = [XNIconButton buttonWithSymbol:@"star"
                                 pointSize:13
                                     alpha:0.6
                                    target:self
                                    action:@selector(starClicked:)];
    _star.toolTip = @"Bookmark this tab";
    [_pill addSubview:_star];

    _pin = [XNIconButton buttonWithSymbol:@"pin"
                                pointSize:13
                                    alpha:0.6
                                   target:self
                                   action:@selector(pinClicked:)];
    _pin.toolTip = @"Pin tab";
    [_pill addSubview:_pin];

    XNActivate(@[
      [self.heightAnchor constraintEqualToConstant:32],
      [_securityIcon.leadingAnchor constraintEqualToAnchor:_pill.leadingAnchor
                                                  constant:10],
      [_securityIcon.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_securityIcon.widthAnchor constraintEqualToConstant:11],
      [_host.leadingAnchor constraintEqualToAnchor:_securityIcon.trailingAnchor
                                          constant:8],
      [_host.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_path.leadingAnchor constraintEqualToAnchor:_host.trailingAnchor
                                          constant:8],
      [_path.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_path.trailingAnchor
          constraintLessThanOrEqualToAnchor:_pin.leadingAnchor
                                   constant:-8],
      [_editor.leadingAnchor constraintEqualToAnchor:_host.leadingAnchor],
      [_editor.trailingAnchor constraintEqualToAnchor:_pin.leadingAnchor
                                             constant:-4],
      [_pin.trailingAnchor constraintEqualToAnchor:_star.leadingAnchor],
      [_pin.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_editor.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
      [_star.trailingAnchor constraintEqualToAnchor:_pill.trailingAnchor
                                           constant:-6],
      [_star.centerYAnchor constraintEqualToAnchor:_pill.centerYAnchor],
    ]);
    [self setContentHuggingPriority:1
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:
                                       NSLayoutConstraintOrientationHorizontal];
    [self reload];
  }
  return self;
}

- (NSView*)starButton {
  return _star;
}

- (NSView*)pinButton {
  return _pin;
}

- (void)reload {
  XNTab* tab = _model.activeTab;
  BOOL ntp = !tab || tab.isNewTabPage;
  NSString* host = @"";
  NSString* rest = @"";
  BOOL secure = NO;
  if (!ntp) {
    NSURLComponents* c = [NSURLComponents componentsWithString:tab.url];
    secure = [c.scheme isEqualToString:@"https"];
    host = c.host ?: tab.url;
    if ([host hasPrefix:@"www."]) {
      host = [host substringFromIndex:4];
    }
    NSMutableString* tail = [NSMutableString string];
    if (c.percentEncodedPath.length > 1) {
      [tail appendString:c.path];
    }
    if (c.query.length) {
      [tail appendFormat:@"?%@", c.query];
    }
    rest = tail;
  }
  _host.stringValue = ntp ? @"Search or enter address" : host;
  _host.font = [XNTheme fontOfSize:13
                            weight:ntp ? NSFontWeightRegular
                                       : NSFontWeightMedium];
  _host.textColor = ntp ? [XNTheme textWithAlpha:0.45] : XNTheme.primaryText;
  _path.stringValue = rest;
  NSString* icon = ntp ? @"magnifyingglass"
                       : (secure ? @"lock.fill" : @"info.circle");
  _securityIcon.image = [XNTheme symbol:icon
                              pointSize:9
                                 weight:NSFontWeightMedium];

  _star.enabled = !ntp;
  BOOL starred = tab.bookmarked && !ntp;
  [_star setSymbol:starred ? @"star.fill" : @"star" pointSize:13];
  _star.enabledTint = starred ? XNTheme.accent : [XNTheme textWithAlpha:0.6];
  _star.toolTip = starred ? @"Edit bookmark" : @"Bookmark this tab";

  _pin.enabled = tab != nil && !tab.isFavorite;  // Favorites can't be pinned.
  BOOL pinned = tab.pinned;
  [_pin setSymbol:pinned ? @"pin.fill" : @"pin" pointSize:13];
  _pin.enabledTint = pinned ? XNTheme.accent : [XNTheme textWithAlpha:0.6];
  _pin.toolTip = pinned ? @"Unpin tab" : @"Pin tab";
}

- (void)pinClicked:(id)sender {
  [_model togglePinOnActiveTab];
}

- (void)starClicked:(id)sender {
  [_model toggleBookmarkOnActiveTab];
}

#pragma mark Editing

- (void)beginEditing {
  if (_editing) {
    [self selectEditorText];
    return;
  }
  _editing = YES;
  XNTab* tab = _model.activeTab;
  _urlBeforeEditing = (tab && !tab.isNewTabPage) ? tab.url : @"";
  _editor.stringValue = _urlBeforeEditing;
  _editor.hidden = NO;
  _host.hidden = YES;
  _path.hidden = YES;
  _securityIcon.image = [XNTheme symbol:@"magnifyingglass"
                              pointSize:9
                                 weight:NSFontWeightMedium];
  [self.window makeFirstResponder:_editor];
  [self selectEditorText];
}

// -selectText: resigns and re-acquires the field editor, which posts
// NSControlTextDidEndEditing; that must not be mistaken for the user leaving
// the omnibox (it used to cancel editing right after it began).
- (void)selectEditorText {
  _selectingText = YES;
  [_editor selectText:nil];
  _selectingText = NO;
}

- (void)endEditing {
  if (!_editing) {
    return;
  }
  _editing = NO;
  _editor.hidden = YES;
  _host.hidden = NO;
  _path.hidden = NO;
  if (self.window.firstResponder == _editor.currentEditor) {
    [self.window makeFirstResponder:nil];
  }
  [self reload];
}

- (BOOL)control:(NSControl*)control
               textView:(NSTextView*)textView
    doCommandBySelector:(SEL)selector {
  if (selector == @selector(insertNewline:)) {
    NSString* input = _editor.stringValue;
    [self endEditing];
    [_model navigateActiveTabTo:input];
    return YES;
  }
  if (selector == @selector(cancelOperation:)) {
    [self endEditing];
    return YES;
  }
  return NO;
}

- (void)controlTextDidEndEditing:(NSNotification*)note {
  if (_selectingText) {
    return;
  }
  [self endEditing];
}

@end

#pragma mark - Popover content

// Small view controller wrapper so popovers can host plain views.
@interface XNPopoverContent : NSViewController
- (instancetype)initWithView:(NSView*)view size:(NSSize)size;
@end

@implementation XNPopoverContent {
  NSView* _content;
  NSSize _size;
}
- (instancetype)initWithView:(NSView*)view size:(NSSize)size {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _content = view;
    _size = size;
  }
  return self;
}
- (void)loadView {
  XNFlippedView* root =
      [[XNFlippedView alloc] initWithFrame:NSMakeRect(0, 0, _size.width,
                                                      _size.height)];
  [root addSubview:_content];
  XNPinEdges(_content, root, NSEdgeInsetsMake(16, 16, 16, 16));
  self.view = root;
  self.preferredContentSize = _size;
}
@end

#pragma mark - XNToolbarBubbleView

namespace {

struct ExtensionInfo {
  NSString* name;
  uint32_t color;
};

// Figma 3:42: three extension actions (16pt r4 swatches) + the puzzle menu.
const ExtensionInfo kExtensions[] = {
    {@"uBlock Origin", 0xe5322d},
    {@"Evergreen Notes", 0x2e7d32},
    {@"Violet Reader", 0x7c4dff},
};

NSStackView* HStack(NSArray<NSView*>* views, CGFloat spacing) {
  NSStackView* s = [NSStackView stackViewWithViews:views];
  s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  s.spacing = spacing;
  s.alignment = NSLayoutAttributeCenterY;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  return s;
}

NSStackView* VStack(NSArray<NSView*>* views, CGFloat spacing) {
  NSStackView* s = [NSStackView stackViewWithViews:views];
  s.orientation = NSUserInterfaceLayoutOrientationVertical;
  s.spacing = spacing;
  s.alignment = NSLayoutAttributeLeading;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  return s;
}

}  // namespace

@implementation XNToolbarBubbleView {
  id<XNBrowserModelProtocol> _model;
  XNGlassView* _glass;
  XNIconButton* _back;
  XNIconButton* _forward;
  XNIconButton* _reload;
  XNIconButton* _downloads;
  XNIconButton* _share;
  XNIconButton* _puzzle;
  NSArray<XNIconButton*>* _extensionButtons;
  NSPopover* _popover;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, kXNToolbarMaxWidth,
                                              kXNToolbarHeight)])) {
    _model = model;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _glass = [[XNGlassView alloc] initWithFrame:self.bounds];
    _glass.cornerRadius = kXNToolbarHeight / 2;
    [self addSubview:_glass];
    XNPinEdges(_glass, self, NSEdgeInsetsZero);

    XNBoxView* content = [[XNBoxView alloc] initWithFrame:self.bounds];
    _glass.contentView = content;

    // Navigation (Figma 4:33). Back 80%, forward 35% when disabled.
    _back = [XNIconButton buttonWithSymbol:@"chevron.left"
                                 pointSize:14
                                     alpha:0.8
                                    target:self
                                    action:@selector(goBack:)];
    _back.toolTip = @"Back";
    _forward = [XNIconButton buttonWithSymbol:@"chevron.right"
                                    pointSize:14
                                        alpha:0.8
                                       target:self
                                       action:@selector(goForward:)];
    _forward.toolTip = @"Forward";
    _reload = [XNIconButton buttonWithSymbol:@"arrow.clockwise"
                                   pointSize:13
                                       alpha:0.8
                                      target:self
                                      action:@selector(reloadOrStop:)];
    _reload.toolTip = @"Reload";
    NSStackView* nav = HStack(@[ _back, _forward, _reload ], 0);

    _omnibox = [[XNOmniboxView alloc] initWithModel:model];

    NSMutableArray* extButtons = [NSMutableArray array];
    for (const ExtensionInfo& ext : kExtensions) {
      XNIconButton* b = [XNIconButton
          buttonWithImage:[XNTheme swatchWithColor:XNHex(ext.color, 1)
                                              size:16
                                      cornerRadius:4]
                   target:self
                   action:@selector(extensionClicked:)];
      b.toolTip = ext.name;
      [extButtons addObject:b];
    }
    _extensionButtons = extButtons;
    _puzzle = [XNIconButton buttonWithSymbol:@"puzzlepiece.extension"
                                   pointSize:13
                                       alpha:0.7
                                      target:self
                                      action:@selector(showExtensionsMenu:)];
    _puzzle.toolTip = @"Extensions";
    NSStackView* extensions =
        HStack([extButtons arrayByAddingObject:_puzzle], 2);

    _share = [XNIconButton buttonWithSymbol:@"square.and.arrow.up"
                                  pointSize:13
                                      alpha:0.75
                                     target:self
                                     action:@selector(share:)];
    _share.toolTip = @"Share";
    _downloads = [XNIconButton buttonWithSymbol:@"arrow.down.circle"
                                      pointSize:13
                                          alpha:0.75
                                         target:self
                                         action:@selector(showDownloads:)];
    _downloads.toolTip = @"Downloads";
    NSStackView* row = HStack(@[ nav, _omnibox, extensions, _share, _downloads ], 2);
    // No separator rules; extra spacing keeps the groups reading as groups.
    for (NSView* v in @[ nav, _omnibox, extensions ]) {
      [row setCustomSpacing:8 afterView:v];
    }
    row.edgeInsets = NSEdgeInsetsMake(0, 6, 0, 6);
    [row setHuggingPriority:NSLayoutPriorityDefaultHigh
             forOrientation:NSLayoutConstraintOrientationHorizontal];
    [content addSubview:row];
    XNPinEdges(row, content, NSEdgeInsetsZero);

    [self reload];
  }
  return self;
}

- (void)reload {
  XNTab* tab = _model.activeTab;
  _back.enabled = tab.canGoBack;
  _forward.enabled = tab.canGoForward;
  BOOL loading = tab.loading;
  [_reload setSymbol:loading ? @"xmark" : @"arrow.clockwise" pointSize:13];
  _reload.toolTip = loading ? @"Stop loading this page" : @"Reload";
  _reload.enabled = tab && !tab.isNewTabPage;
  _share.enabled = tab && !tab.isNewTabPage;
  if (!_omnibox.editing) {
    [_omnibox reload];
  }
}

#pragma mark Actions

- (void)goBack:(id)sender {
  [_model goBack];
}

- (void)goForward:(id)sender {
  [_model goForward];
}

- (void)reloadOrStop:(id)sender {
  if (_model.activeTab.loading) {
    [_model stopLoading];
  } else {
    [_model reload];
  }
}

- (void)showPopoverWithView:(NSView*)view
                       size:(NSSize)size
                 relativeTo:(NSView*)anchor {
  [_popover close];
  NSPopover* popover = [[NSPopover alloc] init];
  popover.behavior = NSPopoverBehaviorTransient;
  popover.contentViewController = [[XNPopoverContent alloc] initWithView:view
                                                                    size:size];
  [popover showRelativeToRect:anchor.bounds
                       ofView:anchor
                preferredEdge:NSRectEdgeMaxY];
  _popover = popover;
}

- (void)extensionClicked:(XNIconButton*)sender {
  NSTextField* name =
      XNLabel(sender.toolTip, [XNTheme fontOfSize:13 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  NSTextField* site = XNLabel(
      [NSString stringWithFormat:@"Can read and change data on %@",
                                 [NSURL URLWithString:_model.activeTab.url].host
                                     ?: @"this site"],
      [XNTheme fontOfSize:11 weight:NSFontWeightRegular], XNTheme.secondaryText);
  NSTextField* allowLabel =
      XNLabel(@"Allow on this site",
              [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
              XNTheme.primaryText);
  NSSwitch* toggle = XNCreateToggle(YES, nil, nil);
  toggle.controlSize = NSControlSizeSmall;
  NSStackView* allowRow = HStack(@[ allowLabel, XNFlexibleSpacer(), toggle ], 8);
  NSButton* manage = XNCreateTextButton(@"Manage extension", nil, nil);
  NSStackView* stack =
      VStack(@[ name, site, XNCreateSeparator(), allowRow, manage ], 10);
  [allowRow.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
  [self showPopoverWithView:stack size:NSMakeSize(280, 150) relativeTo:sender];
}

- (void)showExtensionsMenu:(id)sender {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Extensions"];
  for (XNIconButton* b in _extensionButtons) {
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:b.toolTip
                                                  action:@selector(extensionMenuItem:)
                                           keyEquivalent:@""];
    item.target = self;
    item.image = b.image;
    item.representedObject = b;
    [menu addItem:item];
  }
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:@"Manage Extensions" action:nil keyEquivalent:@""];
  [menu popUpMenuPositioningItem:nil
                      atLocation:NSMakePoint(0, NSHeight(_puzzle.bounds) + 6)
                          inView:_puzzle];
}

- (void)extensionMenuItem:(NSMenuItem*)item {
  [self extensionClicked:item.representedObject];
}

- (void)share:(id)sender {
  NSURL* url = [NSURL URLWithString:_model.activeTab.url];
  if (!url) {
    return;
  }
  NSSharingServicePicker* picker =
      [[NSSharingServicePicker alloc] initWithItems:@[ url ]];
  [picker showRelativeToRect:_share.bounds
                      ofView:_share
               preferredEdge:NSRectEdgeMaxY];
}

- (NSView*)downloadRowNamed:(NSString*)name
                     detail:(NSString*)detail
                   progress:(double)progress {
  XNBoxView* icon = [[XNBoxView alloc] init];
  icon.fillColor = [XNTheme textWithAlpha:0.12];
  icon.cornerRadius = 6;
  XNSetSize(icon, 28, 28);
  NSImageView* glyph = [NSImageView
      imageViewWithImage:[XNTheme symbol:@"doc.fill"
                               pointSize:12
                                  weight:NSFontWeightRegular]];
  glyph.translatesAutoresizingMaskIntoConstraints = NO;
  glyph.contentTintColor = [XNTheme textWithAlpha:0.6];
  [icon addSubview:glyph];
  XNActivate(@[
    [glyph.centerXAnchor constraintEqualToAnchor:icon.centerXAnchor],
    [glyph.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor],
  ]);
  NSTextField* title =
      XNLabel(name, [XNTheme fontOfSize:13 weight:NSFontWeightMedium],
              XNTheme.primaryText);
  NSTextField* sub =
      XNLabel(detail, [XNTheme fontOfSize:11 weight:NSFontWeightRegular],
              XNTheme.secondaryText);
  NSMutableArray* lines = [NSMutableArray arrayWithObjects:title, sub, nil];
  NSProgressIndicator* bar = nil;
  if (progress < 1) {
    bar = XNCreateProgressBar(progress);
    bar.controlSize = NSControlSizeSmall;
    [lines insertObject:bar atIndex:1];
  }
  NSStackView* text = VStack(lines, 4);
  if (bar) {
    [bar.widthAnchor constraintEqualToAnchor:text.widthAnchor].active = YES;
  }
  XNIconButton* reveal = [XNIconButton buttonWithSymbol:@"magnifyingglass"
                                              pointSize:11
                                                  alpha:0.6
                                                 target:nil
                                                 action:nil];
  reveal.diameter = 24;
  reveal.toolTip = @"Show in Finder";
  NSStackView* row = HStack(@[ icon, text, reveal ], 10);
  return row;
}

- (void)showDownloads:(id)sender {
  NSTextField* header =
      XNLabel(@"Downloads", [XNTheme fontOfSize:13 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  NSView* a = [self downloadRowNamed:@"helium_0.21.1.1_arm64.dmg"
                              detail:@"112 MB of 186 MB — 8 seconds left"
                            progress:0.6];
  NSView* b = [self downloadRowNamed:@"xenon-ui-spec.pdf"
                              detail:@"2.4 MB — Done"
                            progress:1];
  NSButton* all = XNCreateTextButton(@"Show all downloads", nil, nil);
  NSStackView* stack =
      VStack(@[ header, a, XNCreateSeparator(), b, all ], 12);
  for (NSView* v in @[ a, b ]) {
    [v.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
  }
  [self showPopoverWithView:stack
                       size:NSMakeSize(320, 210)
                 relativeTo:_downloads];
}

@end
