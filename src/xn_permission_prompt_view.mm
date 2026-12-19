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

@implementation XNPermissionChoice
+ (instancetype)choiceWithTitle:(NSString*)title handler:(void (^)(void))handler {
  XNPermissionChoice* choice = [[XNPermissionChoice alloc] init];
  choice.title = title;
  choice.handler = handler;
  return choice;
}
@end

@implementation XNPermissionPrompt
@end

@implementation XNPermissionScrimView

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.backgroundColor =
        [NSColor.blackColor colorWithAlphaComponent:0.28].CGColor;
    self.accessibilityElement = NO;
  }
  return self;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (NSView*)hitTest:(NSPoint)point {
  return [super hitTest:point] ? self : nil;
}

- (void)mouseDown:(NSEvent*)event {
  if (_onClick) {
    _onClick();
  }
}
- (void)rightMouseDown:(NSEvent*)event {
  [self mouseDown:event];
}
- (void)otherMouseDown:(NSEvent*)event {
  [self mouseDown:event];
}
- (void)mouseUp:(NSEvent*)event {
}
- (void)mouseDragged:(NSEvent*)event {
}
- (void)scrollWheel:(NSEvent*)event {
}
- (void)cursorUpdate:(NSEvent*)event {
  [NSCursor.arrowCursor set];
}

@end

namespace {
constexpr CGFloat kPromptWidth = 340;
constexpr CGFloat kPromptInset = 20;
constexpr CGFloat kBadgeSize = 36;

// Same family as the save-password bubble and the toolbar popovers: Liquid
// Glass, 20pt insets, a 15pt semibold title with a secondary subtitle (4pt
// apart), 18pt between sections. The permission's symbol sits in an
// accent-tinted squircle badge; the choices are flat native rounded buttons
// of one size across the row, and Allow is the default.
NSView* Badge(NSString* symbol, NSProgressIndicator* spinner) {
  XNBoxView* badge = [[XNBoxView alloc] init];
  badge.translatesAutoresizingMaskIntoConstraints = NO;
  badge.cornerRadius = 10;
  badge.fillColor = [XNTheme.accent colorWithAlphaComponent:0.16];
  badge.borderColor = [XNTheme.accent colorWithAlphaComponent:0.22];
  badge.borderWidth = 0.5;
  NSView* icon = spinner;
  if (!icon) {
    NSImageView* image = [NSImageView
        imageViewWithImage:[XNTheme symbol:symbol pointSize:17 weight:NSFontWeightMedium]
                               ?: [[NSImage alloc] init]];
    image.contentTintColor = XNTheme.accent;
    icon = image;
  }
  icon.translatesAutoresizingMaskIntoConstraints = NO;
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

// Flat native rounded push button, as in the save-password bubble and the
// toolbar popovers. Allow is the default (Return); Esc closes the prompt.
NSButton* ChoiceButton(NSString* title, BOOL isDefault) {
  NSButton* b = [NSButton buttonWithTitle:title target:nil action:nil];
  b.translatesAutoresizingMaskIntoConstraints = NO;
  b.bezelStyle = NSBezelStyleRounded;
  b.controlSize = NSControlSizeLarge;
  b.font = [XNTheme fontOfSize:13 weight:NSFontWeightMedium];
  b.keyEquivalent = isDefault ? @"\r" : @"";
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
  NSArray<NSButton*>* _choiceButtons;
  NSProgressIndicator* _spinner;
}

- (instancetype)initWithPrompt:(XNPermissionPrompt*)prompt {
  const CGFloat inner = kPromptWidth - 2 * kPromptInset;
  const CGFloat textWidth = inner - kBadgeSize - 12 - 24 - 4;
  const BOOL single = prompt.lines.count == 1;

  NSTextField* title =
      XNLabel(prompt.title, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  title.lineBreakMode = NSLineBreakByWordWrapping;
  title.maximumNumberOfLines = prompt.lines.count ? 2 : 3;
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
                                 [XNTheme fontOfSize:single ? 12 : 13 weight:NSFontWeightRegular],
                                 single ? XNSecondaryTextColor() : XNTheme.primaryText);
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
    icon.contentTintColor = XNSecondaryTextColor();
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.accessibilityElement = NO;
    [icon.widthAnchor constraintEqualToConstant:20].active = YES;
    label.preferredMaxLayoutWidth = inner - 24 - 28;
    [listRows addObject:Stack(@[ icon, label ], NSUserInterfaceLayoutOrientationHorizontal, 8)];
  }

  NSString* badgeSymbol =
      prompt.badgeSymbol ?: (single ? prompt.lines.firstObject.symbol : @"hand.raised");
  NSProgressIndicator* spinner = nil;
  if (prompt.showsProgress) {
    // Waiting for the macOS prompt (Chromium's loading icon).
    spinner = [[NSProgressIndicator alloc] init];
    spinner.style = NSProgressIndicatorStyleSpinning;
    spinner.controlSize = NSControlSizeSmall;
    spinner.displayedWhenStopped = NO;
    [spinner startAnimation:nil];
  }
  NSStackView* text = Stack(headerText, NSUserInterfaceLayoutOrientationVertical, 4);
  NSStackView* header = Stack(@[ Badge(badgeSymbol ?: @"hand.raised", spinner), text, XNFlexibleSpacer(), close ],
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

  NSButton* allow = nil;
  NSButton* once = nil;
  NSButton* block = nil;
  NSArray<NSButton*>* buttons;
  NSMutableArray<NSButton*>* choiceButtons = [NSMutableArray array];
  NSStackView* buttonStack = nil;
  if (prompt.choices) {
    // Element-anchored prompt: Chromium's choices, one full-width row each,
    // the first is the Return default.
    for (XNPermissionChoice* choice in prompt.choices) {
      [choiceButtons addObject:ChoiceButton(choice.title, choiceButtons.count == 0)];
    }
    allow = choiceButtons.firstObject;
    buttons = choiceButtons;
    if (buttons.count) {
      buttonStack = Stack(buttons, NSUserInterfaceLayoutOrientationVertical, 8);
    }
  } else if (prompt.allowOnceTitle) {
    allow = ChoiceButton(prompt.allowTitle, YES);
    once = ChoiceButton(prompt.allowOnceTitle, NO);
    block = ChoiceButton(prompt.blockTitle, NO);
    // Three choices: full-width rows, the lasting grant first.
    buttons = @[ allow, once, block ];
    buttonStack = Stack(buttons, NSUserInterfaceLayoutOrientationVertical, 8);
  } else {
    allow = ChoiceButton(prompt.allowTitle, YES);
    block = ChoiceButton(prompt.blockTitle, NO);
    // Two: side by side, equal widths filling the row, Allow trailing.
    buttons = @[ block, allow ];
    buttonStack = Stack(buttons, NSUserInterfaceLayoutOrientationHorizontal, 8);
    buttonStack.distribution = NSStackViewDistributionFillEqually;
  }
  if (buttonStack) {
    [views addObject:buttonStack];
  }

  if ((self = [super initWithArrangedViews:views width:kPromptWidth])) {
    _prompt = prompt;
    _title = title;
    _lineLabels = labels;
    _allow = allow;
    _once = once;
    _block = block;
    _close = close;
    _choiceButtons = choiceButtons;
    _spinner = spinner;
    self.stack.edgeInsets =
        NSEdgeInsetsMake(kPromptInset, kPromptInset, kPromptInset, kPromptInset);
    self.stack.spacing = 18;
    for (NSView* v in views) {
      [v.widthAnchor constraintEqualToConstant:inner].active = YES;
    }
    if (once || prompt.choices) {
      for (NSButton* b in buttons) {
        [b.widthAnchor constraintEqualToConstant:inner].active = YES;
      }
    }
    close.target = self;
    close.action = @selector(closeClicked:);
    if (prompt.choices) {
      for (NSUInteger i = 0; i < choiceButtons.count; ++i) {
        NSButton* b = choiceButtons[i];
        b.target = self;
        b.action = @selector(choiceClicked:);
        b.tag = (NSInteger)i;
        b.nextKeyView = choiceButtons[(i + 1) % choiceButtons.count];
      }
    } else {
      for (NSButton* b in @[ allow, block ]) {
        b.target = self;
      }
      once.target = self;
      allow.action = @selector(allowClicked:);
      once.action = @selector(allowOnceClicked:);
      block.action = @selector(blockClicked:);
      // Tab order: the lasting grant, then the others.
      allow.nextKeyView = once ?: block;
      once.nextKeyView = block;
      block.nextKeyView = allow;
    }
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
- (NSArray<NSButton*>*)choiceButtons {
  return _choiceButtons;
}
- (NSProgressIndicator*)progressIndicator {
  return _spinner;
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
- (void)choiceClicked:(NSButton*)sender {
  NSArray<XNPermissionChoice*>* choices = _prompt.choices;
  const NSInteger i = sender.tag;
  if (i >= 0 && i < (NSInteger)choices.count && choices[i].handler) {
    choices[i].handler();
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
