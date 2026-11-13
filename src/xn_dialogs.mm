// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"

#import <QuartzCore/QuartzCore.h>

#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {

constexpr CGFloat kBubbleWidth = 340;
constexpr NSUInteger kMinPasswordLength = 8;

// Settings "Archive inactive tabs after" choices, in seconds (0 = never).
constexpr NSTimeInterval kArchiveChoices[] = {
    12 * 3600, 24 * 3600, 7 * 86400, 30 * 86400, 0};

// -1 (no selection) for a value that is not one of the choices, e.g. the
// `--archive-after=` testing override.
NSInteger ArchiveIndexForInterval(NSTimeInterval interval) {
  for (NSUInteger i = 0; i < std::size(kArchiveChoices); ++i) {
    if (kArchiveChoices[i] == interval) {
      return i;
    }
  }
  return -1;
}

NSStackView* Row(NSArray<NSView*>* views, CGFloat spacing) {
  NSStackView* s = [NSStackView stackViewWithViews:views];
  s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  s.alignment = NSLayoutAttributeCenterY;
  s.spacing = spacing;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  return s;
}

}  // namespace

#pragma mark - XNDialogBubbleView

@implementation XNDialogBubbleView {
  XNGlassView* _glass;
  CGFloat _width;
}

- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views {
  return [self initWithArrangedViews:views width:kBubbleWidth];
}

- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views
                                width:(CGFloat)width {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, width, 200)])) {
    _width = width;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    // Figma: 0 16 40 rgba(0,0,0,.25).
    self.shadow = [[NSShadow alloc] init];
    self.shadow.shadowColor = XNRGBA(0, 0, 0, 0.25);
    self.shadow.shadowBlurRadius = 40;
    self.shadow.shadowOffset = NSMakeSize(0, -16);

    _glass = [[XNGlassView alloc] initWithFrame:self.bounds];
    _glass.cornerRadius = 20;
    [self addSubview:_glass];
    XNPinEdges(_glass, self, NSEdgeInsetsZero);

    XNBoxView* content = [[XNBoxView alloc] initWithFrame:self.bounds];
    _glass.contentView = content;

    _stack = [NSStackView stackViewWithViews:views];
    _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _stack.alignment = NSLayoutAttributeLeading;
    _stack.spacing = 14;
    _stack.edgeInsets = NSEdgeInsetsMake(20, 20, 20, 20);
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_stack];
    XNPinEdges(_stack, content, NSEdgeInsetsZero);

    // The glass content view is frame-based, so size the bubble from the
    // stack's fitting height.
    [self.widthAnchor constraintEqualToConstant:width].active = YES;
  }
  return self;
}

- (void)layout {
  [super layout];
}

- (NSSize)intrinsicContentSize {
  [_stack layoutSubtreeIfNeeded];
  NSSize fit = _stack.fittingSize;
  return NSMakeSize(_width, fit.height);
}

- (void)shake {
  CAKeyframeAnimation* a =
      [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
  a.values = @[ @0, @-10, @10, @-7, @7, @-3, @3, @0 ];
  a.duration = 0.4;
  [self.layer addAnimation:a forKey:@"shake"];
}

@end

#pragma mark - XNSavePasswordBubbleView

@interface XNSavePasswordBubbleView () <XNTextFieldViewDelegate>
@end

@implementation XNSavePasswordBubbleView {
  XNTextFieldView* _username;
  XNTextFieldView* _password;
  NSTextField* _error;
  NSButton* _remember;
}

- (instancetype)initWithUsername:(NSString*)username
                        password:(NSString*)password {
  NSTextField* title =
      XNLabel(@"Save password?", [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  NSTextField* subtitle =
      XNLabel(@"Xenon will store this in the macOS Keychain.",
              [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
              XNTheme.secondaryText);
  XNTextFieldView* user = XNCreateTextfield(@"Username", NO);
  user.stringValue = username;
  XNTextFieldView* pass = XNCreateTextfield(@"Password", YES);
  pass.stringValue = password;
  NSTextField* error =
      XNLabel(@"Password is too short",
              [XNTheme fontOfSize:11 weight:NSFontWeightRegular],
              XNTheme.destructive);
  NSButton* remember = XNCreateCheckbox(@"Remember my choice", YES, nil, nil);
  NSButton* cancel = XNCreateSecondaryButton(@"Cancel", nil, nil);
  NSButton* save = XNCreatePrimaryButton(@"Save", nil, nil);
  save.keyEquivalent = @"\r";
  cancel.keyEquivalent = @"\e";
  NSStackView* buttons = Row(@[ XNFlexibleSpacer(), cancel, save ], 8);

  if ((self = [super initWithArrangedViews:@[
         title, subtitle, user, pass, error, remember, buttons
       ]])) {
    _username = user;
    _password = pass;
    _error = error;
    _remember = remember;
    user.delegate = self;
    pass.delegate = self;
    cancel.target = self;
    cancel.action = @selector(cancel:);
    save.target = self;
    save.action = @selector(save:);
    [buttons.widthAnchor constraintEqualToAnchor:self.stack.widthAnchor
                                        constant:-40]
        .active = YES;
    [self validate];
  }
  return self;
}

- (NSView*)initialFirstResponder {
  return _password.textField;
}

- (BOOL)validate {
  BOOL valid = _password.stringValue.length >= kMinPasswordLength;
  _password.invalid = !valid;
  _error.hidden = valid;
  [self invalidateIntrinsicContentSize];
  return valid;
}

- (void)textFieldViewDidChange:(XNTextFieldView*)view {
  [self validate];
}

- (void)textFieldViewDidSubmit:(XNTextFieldView*)view {
  [self save:nil];
}

- (void)cancel:(id)sender {
  if (self.onFinish) {
    self.onFinish(NO);
  }
}

- (void)save:(id)sender {
  if (![self validate]) {
    [self shake];
    [self.window makeFirstResponder:_password.textField];
    return;
  }
  if (self.onFinish) {
    self.onFinish(YES);
  }
}

@end

#pragma mark - XNBubbleOverlayView

@implementation XNBubbleOverlayView {
  NSLayoutConstraint* _top;
  NSLayoutConstraint* _trailing;
}

- (instancetype)initWithBubble:(NSView*)bubble {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _bubble = bubble;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:bubble];
    bubble.translatesAutoresizingMaskIntoConstraints = NO;
    _top = [bubble.topAnchor constraintEqualToAnchor:self.topAnchor];
    _trailing = [bubble.trailingAnchor constraintEqualToAnchor:self.leadingAnchor];
    XNActivate(@[ _top, _trailing ]);
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (void)anchorBelowRect:(NSRect)anchorRect {
  _top.constant = NSMaxY(anchorRect) + 8;
  CGFloat right = MIN(NSMaxX(anchorRect) + 16, NSWidth(self.bounds) - 12);
  right = MAX(right, NSWidth(_bubble.frame) + 12);
  _trailing.constant = right;
}

- (NSView*)hitTest:(NSPoint)point {
  NSView* hit = [super hitTest:point];
  return hit ?: nil;
}

- (void)mouseDown:(NSEvent*)event {
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  if (!NSPointInRect(p, _bubble.frame) && _onDismiss) {
    _onDismiss();
  }
}

- (void)cancelOperation:(id)sender {
  if (_onDismiss) {
    _onDismiss();
  }
}

@end

#pragma mark - XNControlsGalleryWindowController

@implementation XNNewSpaceForm {
  NSString* _defaultEmoji;
}

- (instancetype)initWithDefaultEmoji:(NSString*)defaultEmoji
                   placeholderName:(NSString*)placeholder {
  constexpr CGFloat kNameWidth = 220, kEmojiWidth = 48, kGap = 8, kHeight = 24;
  self = [super initWithFrame:NSMakeRect(0, 0, kNameWidth + kGap + kEmojiWidth,
                                         kHeight)];
  if (self) {
    _defaultEmoji = [defaultEmoji copy];
    _nameField = [NSTextField textFieldWithString:@""];
    _nameField.placeholderString = placeholder;
    _nameField.frame = NSMakeRect(0, 0, kNameWidth, kHeight);
    _emojiField = [NSTextField textFieldWithString:defaultEmoji];
    _emojiField.alignment = NSTextAlignmentCenter;
    _emojiField.font = [NSFont systemFontOfSize:16];
    _emojiField.toolTip = @"Emoji";
    _emojiField.frame =
        NSMakeRect(kNameWidth + kGap, 0, kEmojiWidth, kHeight);
    [self addSubview:_nameField];
    [self addSubview:_emojiField];
  }
  return self;
}

- (NSString*)resolvedName {
  return _nameField.stringValue.length ? _nameField.stringValue
                                       : _nameField.placeholderString;
}

- (NSString*)resolvedEmoji {
  NSString* s = _emojiField.stringValue;
  if (!s.length) {
    return _defaultEmoji;
  }
  return [s substringWithRange:[s rangeOfComposedCharacterSequenceAtIndex:0]];
}

@end

@implementation XNCustomizeSpaceForm {
  NSString* _defaultEmoji;
  NSArray<NSButton*>* _swatches;
}

- (instancetype)initWithSpace:(XNSpace*)space {
  constexpr CGFloat kNameWidth = 220, kEmojiWidth = 48, kGap = 8, kHeight = 24,
                    kSwatch = 20, kSwatchGap = 8, kRowGap = 14;
  self = [super initWithFrame:NSMakeRect(0, 0, kNameWidth + kGap + kEmojiWidth,
                                         kHeight * 2 + kRowGap)];
  if (self) {
    _defaultEmoji = [space.emoji copy];
    // The swatch row sets a flat colour: preselect the one the space has.
    _selectedColorIndex = 0;
    if (space.backgroundPoints.count == 1) {
      NSString* hex = XNHexStringForColor(space.backgroundPoints[0]);
      for (NSInteger i = 1; i <= XNSpaceColorCount(); ++i) {
        if ([XNHexStringForColor(XNSpaceColorForIndex(i)) isEqualToString:hex]) {
          _selectedColorIndex = i;
        }
      }
    }
    CGFloat top = kHeight + kRowGap;
    _nameField = [NSTextField textFieldWithString:space.name];
    _nameField.frame = NSMakeRect(0, top, kNameWidth, kHeight);
    _emojiField = [NSTextField textFieldWithString:space.emoji];
    _emojiField.alignment = NSTextAlignmentCenter;
    _emojiField.font = [NSFont systemFontOfSize:16];
    _emojiField.toolTip = @"Emoji";
    _emojiField.frame = NSMakeRect(kNameWidth + kGap, top, kEmojiWidth, kHeight);
    [self addSubview:_nameField];
    [self addSubview:_emojiField];
    NSMutableArray<NSButton*>* swatches = [NSMutableArray array];
    for (NSInteger i = 0; i <= XNSpaceColorCount(); ++i) {
      NSButton* b = [[NSButton alloc]
          initWithFrame:NSMakeRect(i * (kSwatch + kSwatchGap), 2, kSwatch,
                                   kSwatch)];
      b.title = @"";
      b.bordered = NO;
      b.tag = i;
      b.toolTip = XNSpaceColorNameForIndex(i);
      b.accessibilityLabel = [NSString
          stringWithFormat:@"%@ colour", XNSpaceColorNameForIndex(i)];
      b.target = self;
      b.action = @selector(swatchClicked:);
      b.wantsLayer = YES;
      b.layer.cornerRadius = kSwatch / 2;
      NSColor* color = XNSpaceColorForIndex(i);
      b.layer.backgroundColor = (color ?: NSColor.clearColor).CGColor;
      if (!color) {
        b.layer.borderColor = NSColor.tertiaryLabelColor.CGColor;
      }
      [self addSubview:b];
      [swatches addObject:b];
    }
    _swatches = swatches;
    [self updateSelection];
  }
  return self;
}

- (void)updateSelection {
  for (NSButton* b in _swatches) {
    BOOL on = b.tag == _selectedColorIndex;
    if (on) {
      b.layer.borderWidth = 2.5;
      b.layer.borderColor = NSColor.labelColor.CGColor;
    } else {
      b.layer.borderWidth = b.tag == 0 ? 1 : 0;
      b.layer.borderColor = NSColor.tertiaryLabelColor.CGColor;
    }
  }
}

- (void)swatchClicked:(NSButton*)sender {
  self.selectedColorIndex = sender.tag;
  if (_onColorChanged) {
    _onColorChanged(sender.tag);
  }
}

- (void)setSelectedColorIndex:(NSInteger)index {
  _selectedColorIndex = index;
  [self updateSelection];
}

- (NSString*)resolvedEmoji {
  NSString* s = _emojiField.stringValue;
  if (!s.length) {
    return _defaultEmoji;
  }
  return [s substringWithRange:[s rangeOfComposedCharacterSequenceAtIndex:0]];
}

@end

@implementation XNControlsGalleryWindowController

+ (instancetype)sharedController {
  static XNControlsGalleryWindowController* shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [[XNControlsGalleryWindowController alloc] init];
  });
  return shared;
}

- (instancetype)init {
  NSWindow* window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 738, 420)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskFullSizeContentView
                  backing:NSBackingStoreBuffered
                    defer:YES];
  window.title = @"Native Controls";
  window.titlebarAppearsTransparent = YES;
  window.titleVisibility = NSWindowTitleHidden;
  window.releasedWhenClosed = NO;
  if ((self = [super initWithWindow:window])) {
    [self buildContent];
    [window center];
  }
  return self;
}

- (void)buildContent {
  XNBoxView* root = [[XNBoxView alloc] init];
  root.fillColor = XNTheme.galleryBackground;
  root.draggable = YES;
  self.window.contentView = root;

  NSTextField* title =
      XNLabel(@"Xenon — native AppKit atoms",
              [XNTheme fontOfSize:20 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  NSTextField* subtitle = XNLabel(
      @"Each maps 1:1 to a views::CreateX() factory → NSView on macOS 26 "
      @"(Liquid Glass bezels).",
      [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
      XNTheme.secondaryText);

  NSStackView* buttons = Row(@[
    XNCreatePrimaryButton(@"Continue", nil, nil),
    XNCreateSecondaryButton(@"Cancel", nil, nil),
    XNCreateTextButton(@"Learn more", nil, nil),
  ], 20);

  NSStackView* toggles = Row(@[
    XNCreateCheckbox(@"Remember my choice", YES, nil, nil),
    XNCreateRadioButton(@"Always allow", YES, nil, nil),
    XNCreateToggle(YES, nil, nil),
  ], 20);

  XNTextFieldView* field = XNCreateTextfield(@"Search or enter address", NO);
  XNTextFieldView* invalid = XNCreateTextfield(@"Email", NO);
  invalid.stringValue = @"not-an-email";
  invalid.invalid = YES;
  NSStackView* fields = Row(@[
    field, invalid, XNCreateCombobox(@[ @"English", @"Deutsch", @"日本語" ], 0)
  ], 20);

  NSSlider* slider = XNCreateSlider(0.5);
  [slider.widthAnchor constraintEqualToConstant:178].active = YES;
  NSProgressIndicator* bar = XNCreateProgressBar(0.6);
  [bar.widthAnchor constraintEqualToConstant:200].active = YES;
  NSBox* separator = XNCreateSeparator();
  [separator.widthAnchor constraintEqualToConstant:220].active = YES;
  NSStackView* indicators =
      Row(@[ slider, bar, XNCreateThrobber(), separator ], 20);

  XNTab* sample = [XNTab tabWithTitle:@"Tab title"
                                  url:@"https://example.com"
                         faviconColor:XNHex(0x8e8e93, 1)];
  XNSidebarTabRow* tabRow = [[XNSidebarTabRow alloc] initWithTab:sample
                                                          active:NO];
  [tabRow.widthAnchor constraintEqualToConstant:214].active = YES;
  XNSidebarTabRow* activeRow =
      [[XNSidebarTabRow alloc] initWithTab:sample active:YES];
  [activeRow.widthAnchor constraintEqualToConstant:214].active = YES;
  NSStackView* tabs = Row(@[ tabRow, activeRow ], 20);

  NSStackView* stack = [NSStackView stackViewWithViews:@[
    title, subtitle, buttons, toggles, fields, indicators, tabs
  ]];
  stack.orientation = NSUserInterfaceLayoutOrientationVertical;
  stack.alignment = NSLayoutAttributeLeading;
  stack.spacing = 24;
  stack.edgeInsets = NSEdgeInsetsMake(44, 32, 32, 32);
  [root addSubview:stack];
  XNPinEdges(stack, root, NSEdgeInsetsZero);
}

@end

#pragma mark - XNSettingsWindowController

@implementation XNSettingsWindowController {
  NSPopUpButton* _appearance;
  NSSwitch* _sidebar;
  NSPopUpButton* _archive;
}

+ (instancetype)sharedController {
  static XNSettingsWindowController* controller;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    controller = [[XNSettingsWindowController alloc] init];
  });
  return controller;
}

- (instancetype)init {
  NSWindow* window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 360, 215)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                  backing:NSBackingStoreBuffered
                    defer:YES];
  window.title = @"Settings";
  window.releasedWhenClosed = NO;
  if ((self = [super initWithWindow:window])) {
    [self buildContent];
    [window center];
  }
  return self;
}

- (void)buildContent {
  XNBoxView* root = [[XNBoxView alloc] init];
  root.fillColor = XNTheme.galleryBackground;
  self.window.contentView = root;

  NSTextField* appearanceLabel =
      XNLabel(@"Appearance", [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
              XNTheme.primaryText);
  _appearance = XNCreateCombobox(@[ @"Match System", @"Light", @"Dark" ],
                                 XNCurrentAppearanceChoice());
  _appearance.target = self;
  _appearance.action = @selector(appearanceChanged:);

  NSTextField* sidebarLabel =
      XNLabel(@"Show sidebar", [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
              XNTheme.primaryText);
  _sidebar = XNCreateToggle(YES, self, @selector(sidebarToggled:));

  NSStackView* appearanceRow =
      Row(@[ appearanceLabel, XNFlexibleSpacer(), _appearance ], 12);
  NSStackView* sidebarRow =
      Row(@[ sidebarLabel, XNFlexibleSpacer(), _sidebar ], 12);
  NSTextField* archiveLabel = XNLabel(
      @"Archive inactive tabs after",
      [XNTheme fontOfSize:13 weight:NSFontWeightRegular], XNTheme.primaryText);
  _archive = XNCreateCombobox(
      @[ @"12 hours", @"24 hours", @"7 days", @"30 days", @"Never" ], 0);
  _archive.target = self;
  _archive.action = @selector(archiveChanged:);
  NSStackView* archiveRow =
      Row(@[ archiveLabel, XNFlexibleSpacer(), _archive ], 12);
  NSTextField* archiveNote = XNLabel(
      @"Pinned tabs are never archived.",
      [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
      XNTheme.secondaryText);

  NSStackView* stack = [NSStackView stackViewWithViews:@[
    appearanceRow, XNCreateSeparator(), sidebarRow, XNCreateSeparator(),
    archiveRow, archiveNote
  ]];
  stack.orientation = NSUserInterfaceLayoutOrientationVertical;
  stack.alignment = NSLayoutAttributeLeading;
  stack.spacing = 14;
  stack.edgeInsets = NSEdgeInsetsMake(24, 24, 24, 24);
  [root addSubview:stack];
  XNPinEdges(stack, root, NSEdgeInsetsZero);
  [stack setCustomSpacing:6 afterView:archiveRow];
  for (NSView* v in @[
         appearanceRow, sidebarRow, stack.arrangedSubviews[1],
         stack.arrangedSubviews[3], archiveRow
       ]) {
    [v.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-48]
        .active = YES;
  }
}

- (void)showWindow:(id)sender {
  [_appearance selectItemAtIndex:XNCurrentAppearanceChoice()];
  _sidebar.state = (!_sidebarVisibleProvider || _sidebarVisibleProvider())
                       ? NSControlStateValueOn
                       : NSControlStateValueOff;
  [_archive selectItemAtIndex:ArchiveIndexForInterval(
                                  _archiveIntervalProvider
                                      ? _archiveIntervalProvider()
                                      : XNArchiveIntervalDefault)];
  [super showWindow:sender];
}

- (void)archiveChanged:(NSPopUpButton*)sender {
  NSInteger index = sender.indexOfSelectedItem;
  if (_onArchiveIntervalChanged && index >= 0 &&
      index < (NSInteger)std::size(kArchiveChoices)) {
    _onArchiveIntervalChanged(kArchiveChoices[index]);
  }
}

- (void)appearanceChanged:(NSPopUpButton*)sender {
  XNApplyAppearance((XNAppearanceChoice)sender.indexOfSelectedItem);
}

- (void)sidebarToggled:(NSSwitch*)sender {
  if (_onSidebarVisibleChanged) {
    _onSidebarVisibleChanged(sender.state == NSControlStateValueOn);
  }
}

@end
