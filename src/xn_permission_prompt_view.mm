// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_permission_prompt_view.h"

#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

@implementation XNPermissionLine
+ (instancetype)lineWithSymbol:(NSString*)symbol text:(NSString*)text {
  XNPermissionLine* line = [[XNPermissionLine alloc] init];
  line.symbol = symbol;
  line.text = text;
  return line;
}
@end

@implementation XNPermissionPrompt
@end

namespace {
constexpr CGFloat kPromptWidth = 320;
constexpr CGFloat kPromptInset = 16;
constexpr CGFloat kBadgeSize = 36;

// Same family as the sidebar / top bar: the bubble is Liquid Glass; the
// permission's symbol sits in an accent-tinted squircle badge (like a macOS
// alert's icon), the request reads as a title + subtitle next to it, and the
// choices are equal glass buttons. Nothing is pre-selected: no accent-filled
// default, no Return key equivalent; Allow only carries an accent title.
NSView* Badge(NSString* symbol) {
  XNBoxView* badge = [[XNBoxView alloc] init];
  badge.translatesAutoresizingMaskIntoConstraints = NO;
  badge.cornerRadius = 10;
  badge.fillColor = [XNTheme.accent colorWithAlphaComponent:0.16];
  badge.borderColor = [XNTheme.accent colorWithAlphaComponent:0.22];
  badge.borderWidth = 0.5;
  NSImageView* icon = [NSImageView
      imageViewWithImage:[XNTheme symbol:symbol pointSize:17 weight:NSFontWeightMedium]
                             ?: [[NSImage alloc] init]];
  icon.translatesAutoresizingMaskIntoConstraints = NO;
  icon.contentTintColor = XNTheme.accent;
  icon.accessibilityElement = NO;
  [badge addSubview:icon];
  XNActivate(@[
    [badge.widthAnchor constraintEqualToConstant:kBadgeSize],
    [badge.heightAnchor constraintEqualToConstant:kBadgeSize],
    [icon.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
    [icon.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
  ]);
  badge.accessibilityElement = NO;
  return badge;
}

NSString* Capitalized(NSString* text) {
  if (!text.length) {
    return text ?: @"";
  }
  return [[text substringToIndex:1].localizedUppercaseString
      stringByAppendingString:[text substringFromIndex:1]];
}

NSButton* ChoiceButton(NSString* title, BOOL emphasized) {
  NSButton* b = XNCreateSecondaryButton(title, nil, nil);
  b.controlSize = NSControlSizeLarge;
  b.font = [XNTheme fontOfSize:13 weight:emphasized ? NSFontWeightSemibold : NSFontWeightMedium];
  if (emphasized) {
    b.attributedTitle = [[NSAttributedString alloc]
        initWithString:title
            attributes:@{
              NSFontAttributeName : b.font,
              NSForegroundColorAttributeName : XNTheme.accent,
            }];
  }
  b.keyEquivalent = @"";
  return b;
}

NSStackView* Stack(NSArray<NSView*>* views,
                   NSUserInterfaceLayoutOrientation orientation,
                   CGFloat spacing) {
  NSStackView* s = [NSStackView stackViewWithViews:views];
  s.orientation = orientation;
  s.alignment = orientation == NSUserInterfaceLayoutOrientationHorizontal
                    ? NSLayoutAttributeCenterY
                    : NSLayoutAttributeLeading;
  s.spacing = spacing;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  return s;
}
}  // namespace

@implementation XNPermissionPromptView {
  XNPermissionPrompt* _prompt;
  NSTextField* _title;
  NSMutableArray<NSTextField*>* _lineLabels;
  NSButton* _allow;
  NSButton* _once;
  NSButton* _block;
  NSButton* _close;
}

- (instancetype)initWithPrompt:(XNPermissionPrompt*)prompt {
  const CGFloat inner = kPromptWidth - 2 * kPromptInset;
  const CGFloat textWidth = inner - kBadgeSize - 12 - 24 - 4;
  const BOOL single = prompt.lines.count == 1;

  NSTextField* title =
      XNLabel(prompt.title, [XNTheme fontOfSize:13 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  title.lineBreakMode = NSLineBreakByWordWrapping;
  title.maximumNumberOfLines = 2;
  title.preferredMaxLayoutWidth = textWidth;
  title.accessibilityRole = NSAccessibilityStaticTextRole;
  [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];

  XNIconButton* close = [XNIconButton buttonWithSymbol:@"xmark"
                                             pointSize:10
                                                 alpha:0.55
                                                target:nil
                                                action:nil];
  close.diameter = 24;
  close.toolTip = @"Dismiss (Esc)";
  close.accessibilityLabel = @"Dismiss permission request";

  NSMutableArray<NSTextField*>* labels = [NSMutableArray array];
  NSMutableArray<NSView*>* headerText = [NSMutableArray arrayWithObject:title];
  NSMutableArray<NSView*>* listRows = [NSMutableArray array];
  for (XNPermissionLine* line in prompt.lines) {
    NSTextField* label = XNLabel(Capitalized(line.text),
                                 [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
                                 single ? XNTheme.secondaryText : XNTheme.primaryText);
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 3;
    [labels addObject:label];
    if (single) {
      // One request: its text is the subtitle under the title.
      label.preferredMaxLayoutWidth = textWidth;
      [headerText addObject:label];
      continue;
    }
    NSImageView* icon = [NSImageView
        imageViewWithImage:[XNTheme symbol:line.symbol pointSize:13 weight:NSFontWeightRegular]
                               ?: [[NSImage alloc] init]];
    icon.contentTintColor = XNTheme.secondaryText;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.accessibilityElement = NO;
    [icon.widthAnchor constraintEqualToConstant:20].active = YES;
    label.preferredMaxLayoutWidth = inner - 24 - 28;
    [listRows addObject:Stack(@[ icon, label ], NSUserInterfaceLayoutOrientationHorizontal, 8)];
  }

  NSString* badgeSymbol = single ? prompt.lines.firstObject.symbol : @"hand.raised";
  NSStackView* text = Stack(headerText, NSUserInterfaceLayoutOrientationVertical, 2);
  NSStackView* header = Stack(@[ Badge(badgeSymbol ?: @"hand.raised"), text, XNFlexibleSpacer(), close ],
                              NSUserInterfaceLayoutOrientationHorizontal, 12);
  header.alignment = NSLayoutAttributeTop;
  [header setCustomSpacing:4 afterView:text];
  [text.widthAnchor constraintLessThanOrEqualToConstant:textWidth].active = YES;
  // The title block centres on the badge when it is one or two short lines.
  [text.centerYAnchor constraintEqualToAnchor:header.views.firstObject.centerYAnchor].priority =
      NSLayoutPriorityDefaultLow;

  NSMutableArray<NSView*>* views = [NSMutableArray arrayWithObject:header];
  if (listRows.count) {
    // Several requests: listed on a faint inset panel.
    NSStackView* list = Stack(listRows, NSUserInterfaceLayoutOrientationVertical, 8);
    list.edgeInsets = NSEdgeInsetsMake(10, 12, 10, 12);
    XNBoxView* panel = [[XNBoxView alloc] init];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.cornerRadius = 12;
    panel.fillColor = [XNTheme textWithAlpha:0.05];
    [panel addSubview:list];
    XNPinEdges(list, panel, NSEdgeInsetsZero);
    [views addObject:panel];
  }

  NSButton* allow = ChoiceButton(prompt.allowTitle, YES);
  NSButton* once = prompt.allowOnceTitle ? ChoiceButton(prompt.allowOnceTitle, NO) : nil;
  NSButton* block = ChoiceButton(prompt.blockTitle, NO);
  NSArray<NSButton*>* buttons;
  NSStackView* buttonStack;
  if (once) {
    // Three choices: full-width rows, the lasting grant first.
    buttons = @[ allow, once, block ];
    buttonStack = Stack(buttons, NSUserInterfaceLayoutOrientationVertical, 8);
  } else {
    // Two: side by side, equal widths, Allow on the trailing side (macOS).
    buttons = @[ block, allow ];
    buttonStack = Stack(buttons, NSUserInterfaceLayoutOrientationHorizontal, 8);
    buttonStack.distribution = NSStackViewDistributionFillEqually;
  }
  [views addObject:buttonStack];

  if ((self = [super initWithArrangedViews:views width:kPromptWidth])) {
    _prompt = prompt;
    _title = title;
    _lineLabels = labels;
    _allow = allow;
    _once = once;
    _block = block;
    _close = close;
    self.stack.edgeInsets =
        NSEdgeInsetsMake(kPromptInset, kPromptInset, kPromptInset, kPromptInset);
    self.stack.spacing = 14;
    for (NSView* v in views) {
      [v.widthAnchor constraintEqualToConstant:inner].active = YES;
    }
    if (once) {
      for (NSButton* b in buttons) {
        [b.widthAnchor constraintEqualToConstant:inner].active = YES;
      }
    }
    for (NSButton* b in @[ allow, block, close ]) {
      b.target = self;
    }
    once.target = self;
    allow.action = @selector(allowClicked:);
    once.action = @selector(allowOnceClicked:);
    block.action = @selector(blockClicked:);
    close.action = @selector(closeClicked:);
    // Tab order: the lasting grant, then the others.
    allow.nextKeyView = once ?: block;
    once.nextKeyView = block;
    block.nextKeyView = allow;
    self.accessibilityElement = YES;  // a plain NSView is otherwise skipped by AX
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel =
        [NSString stringWithFormat:@"Permission request: %@", prompt.title];
  }
  return self;
}

- (XNPermissionPrompt*)prompt {
  return _prompt;
}
- (NSButton*)allowButton {
  return _allow;
}
- (NSButton*)allowOnceButton {
  return _once;
}
- (NSButton*)blockButton {
  return _block;
}
- (NSButton*)closeButton {
  return _close;
}
- (NSTextField*)titleLabel {
  return _title;
}
- (NSArray<NSTextField*>*)lineLabels {
  return _lineLabels;
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

- (void)allowClicked:(id)sender {
  if (_prompt.onAllow) {
    _prompt.onAllow();
  }
}
- (void)allowOnceClicked:(id)sender {
  if (_prompt.onAllowOnce) {
    _prompt.onAllowOnce();
  }
}
- (void)blockClicked:(id)sender {
  if (_prompt.onBlock) {
    _prompt.onBlock();
  }
}
- (void)closeClicked:(id)sender {
  if (_prompt.onDismiss) {
    _prompt.onDismiss();
  }
}

- (void)cancelOperation:(id)sender {
  [self closeClicked:nil];
}

- (BOOL)performKeyEquivalent:(NSEvent*)event {
  // Esc while a button in the prompt has focus.
  if (event.keyCode == 53 && !(event.modifierFlags & NSEventModifierFlagCommand)) {
    NSResponder* first = self.window.firstResponder;
    if ([first isKindOfClass:NSView.class] &&
        [(NSView*)first isDescendantOf:self]) {
      [self closeClicked:nil];
      return YES;
    }
  }
  return [super performKeyEquivalent:event];
}

@end
