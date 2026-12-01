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
constexpr CGFloat kPromptInset = 18;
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
  NSTextField* title =
      XNLabel(prompt.title, [XNTheme fontOfSize:14 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  title.lineBreakMode = NSLineBreakByWordWrapping;
  title.maximumNumberOfLines = 2;
  title.preferredMaxLayoutWidth = kPromptWidth - 2 * kPromptInset - 28;
  title.accessibilityRole = NSAccessibilityStaticTextRole;
  [title setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                  forOrientation:
                                      NSLayoutConstraintOrientationHorizontal];

  XNIconButton* close = [XNIconButton buttonWithSymbol:@"xmark"
                                             pointSize:11
                                                 alpha:0.6
                                                target:nil
                                                action:nil];
  close.diameter = 24;
  close.toolTip = @"Dismiss (Esc)";
  close.accessibilityLabel = @"Dismiss permission request";

  NSStackView* header =
      [NSStackView stackViewWithViews:@[ title, XNFlexibleSpacer(), close ]];
  header.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  header.alignment = NSLayoutAttributeTop;
  header.spacing = 8;
  header.translatesAutoresizingMaskIntoConstraints = NO;

  NSMutableArray<NSView*>* views = [NSMutableArray arrayWithObject:header];
  NSMutableArray<NSTextField*>* labels = [NSMutableArray array];
  for (XNPermissionLine* line in prompt.lines) {
    NSImageView* icon = [NSImageView
        imageViewWithImage:[XNTheme symbol:line.symbol
                                 pointSize:15
                                    weight:NSFontWeightRegular]];
    icon.contentTintColor = [XNTheme textWithAlpha:0.75];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.accessibilityElement = NO;
    [icon.widthAnchor constraintEqualToConstant:22].active = YES;
    NSTextField* label =
        XNLabel(line.text, [XNTheme fontOfSize:13 weight:NSFontWeightRegular],
                XNTheme.primaryText);
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.maximumNumberOfLines = 3;
    label.preferredMaxLayoutWidth = kPromptWidth - 2 * kPromptInset - 30;
    [labels addObject:label];
    NSStackView* row = [NSStackView stackViewWithViews:@[ icon, label ]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 8;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [views addObject:row];
  }

  NSButton* allow = XNCreatePrimaryButton(prompt.allowTitle, nil, nil);
  NSButton* once = prompt.allowOnceTitle
                       ? XNCreateSecondaryButton(prompt.allowOnceTitle, nil, nil)
                       : nil;
  NSButton* block = XNCreateSecondaryButton(prompt.blockTitle, nil, nil);
  allow.keyEquivalent = @"\r";
  NSMutableArray<NSView*>* buttons = [NSMutableArray arrayWithObject:allow];
  if (once) {
    [buttons addObject:once];
  }
  [buttons addObject:block];
  NSStackView* buttonStack = [NSStackView stackViewWithViews:buttons];
  buttonStack.orientation = NSUserInterfaceLayoutOrientationVertical;
  buttonStack.alignment = NSLayoutAttributeLeading;
  buttonStack.spacing = 8;
  buttonStack.translatesAutoresizingMaskIntoConstraints = NO;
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
    self.stack.spacing = 12;
    const CGFloat inner = kPromptWidth - 2 * kPromptInset;
    for (NSView* v in views) {
      [v.widthAnchor constraintEqualToConstant:inner].active = YES;
    }
    for (NSButton* b in buttons) {
      [b.widthAnchor constraintEqualToConstant:inner].active = YES;
    }
    for (NSButton* b in @[ allow, block, close ]) {
      b.target = self;
    }
    once.target = self;
    allow.action = @selector(allowClicked:);
    once.action = @selector(allowOnceClicked:);
    block.action = @selector(blockClicked:);
    close.action = @selector(closeClicked:);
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
