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

// A filled button that shows the key that presses it.
@interface XNKeyHintButton : NSButton
- (instancetype)initWithTitle:(NSString*)title hint:(NSString*)hint primary:(BOOL)primary;
@end

@implementation XNKeyHintButton {
  NSString* _hint;
  BOOL _primary;
}

- (instancetype)initWithTitle:(NSString*)title hint:(NSString*)hint primary:(BOOL)primary {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _hint = [hint copy];
    _primary = primary;
    self.title = title;
    self.bordered = NO;
    self.buttonType = NSButtonTypeMomentaryPushIn;
    self.font = [XNTheme fontOfSize:14 weight:NSFontWeightSemibold];
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [self setContentHuggingPriority:NSLayoutPriorityRequired
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
  }
  return self;
}

- (NSDictionary*)attributesWithFont:(NSFont*)font color:(NSColor*)color {
  return @{NSFontAttributeName : font, NSForegroundColorAttributeName : color};
}

- (NSFont*)hintFont {
  return [XNTheme fontOfSize:11 weight:NSFontWeightBold];
}

- (CGFloat)hintWidth {
  return MAX(28, ceil([_hint sizeWithAttributes:@{NSFontAttributeName : self.hintFont}].width) + 12);
}

- (NSSize)intrinsicContentSize {
  const CGFloat text = ceil([self.title sizeWithAttributes:@{NSFontAttributeName : self.font}].width);
  return NSMakeSize(12 + text + 10 + self.hintWidth + 12, 37);
}

- (void)drawRect:(NSRect)dirtyRect {
  const NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
  NSColor* ink = _primary ? XNTheme.inkOnAccent : XNPopupInkColor(1);
  NSBezierPath* shape = [NSBezierPath bezierPathWithRoundedRect:r xRadius:9 yRadius:9];
  [_primary ? XNTheme.accent : XNPopupInkColor(0.08) setFill];
  [shape fill];
  [[ink colorWithAlphaComponent:_primary ? 0.25 : 0.18] setStroke];
  [shape stroke];
  if (self.highlighted) {
    [XNRGBA(0, 0, 0, 0.15) setFill];
    [shape fill];
  }

  const CGFloat hintWidth = self.hintWidth;
  const NSRect chip = NSMakeRect(NSMaxX(self.bounds) - 12 - hintWidth,
                                 NSMidY(self.bounds) - 10, hintWidth, 20);
  [[ink colorWithAlphaComponent:0.14] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:chip xRadius:5 yRadius:5] fill];

  NSDictionary* hint = [self attributesWithFont:self.hintFont
                                          color:[ink colorWithAlphaComponent:0.8]];
  const NSSize hintSize = [_hint sizeWithAttributes:hint];
  [_hint drawAtPoint:NSMakePoint(NSMidX(chip) - hintSize.width / 2,
                                 NSMidY(chip) - hintSize.height / 2)
      withAttributes:hint];
  NSMutableParagraphStyle* style = [[NSMutableParagraphStyle alloc] init];
  style.lineBreakMode = NSLineBreakByTruncatingTail;
  NSMutableDictionary* title = [[self attributesWithFont:self.font color:ink] mutableCopy];
  title[NSParagraphStyleAttributeName] = style;
  const CGFloat height = ceil([self.title sizeWithAttributes:title].height);
  [self.title drawInRect:NSMakeRect(12, NSMidY(self.bounds) - height / 2,
                                    NSMinX(chip) - 10 - 12 + 1, height)
          withAttributes:title];
}

- (void)drawFocusRingMask {
  [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:9 yRadius:9] fill];
}

- (NSRect)focusRingMaskBounds {
  return self.bounds;
}

@end

@implementation XNPermissionScrimView

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    // Click catcher only: the page behind a popup is not dimmed.
    self.layer.backgroundColor = NSColor.clearColor.CGColor;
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
constexpr CGFloat kInstallWidth = 450;
constexpr CGFloat kInstallInset = 32;
constexpr CGFloat kInstallIconSize = 60;
// Taller permission lists scroll.
constexpr CGFloat kInstallListMaxHeight = 220;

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

NSTextField* WrappingLabel(NSString* text, NSFont* font, NSColor* color, CGFloat width) {
  NSTextField* label = XNLabel(text, font, color);
  label.lineBreakMode = NSLineBreakByWordWrapping;
  label.maximumNumberOfLines = 0;
  label.preferredMaxLayoutWidth = width;
  return label;
}

NSImageView* PictureView(NSImage* image, CGFloat size) {
  NSImageView* view = [NSImageView imageViewWithImage:image];
  view.translatesAutoresizingMaskIntoConstraints = NO;
  view.imageScaling = NSImageScaleProportionallyUpOrDown;
  view.accessibilityElement = NO;
  XNSetSize(view, size, size);
  return view;
}
}  // namespace

@implementation XNPermissionPromptView {
  NSMutableArray<NSTextField*>* _lineLabels;
}

// Popup text follows the system appearance (its glass), not the Space's text colour.
- (BOOL)xn_followsSystemForeground {
  return YES;
}

- (instancetype)initWithInstallPrompt:(XNPermissionPrompt*)prompt {
  const CGFloat inner = kInstallWidth - 2 * kInstallInset;
  NSImageView* arrow = [NSImageView
      imageViewWithImage:[XNTheme symbol:@"arrow.left" pointSize:22 weight:NSFontWeightMedium]];
  arrow.contentTintColor = XNPopupInkColor(0.35);
  arrow.accessibilityElement = NO;
  NSStackView* icons =
      Stack(@[ PictureView(NSApp.applicationIconImage, kInstallIconSize + 8), arrow,
               PictureView(prompt.badgeImage ?: [XNTheme puzzlePlaceholderWithSize:kInstallIconSize],
                       kInstallIconSize) ],
            NSUserInterfaceLayoutOrientationHorizontal, 16);
  NSTextField* title =
      WrappingLabel(prompt.title, [XNTheme fontOfSize:18 weight:NSFontWeightSemibold],
                    XNPopupInkColor(1), inner);
  title.accessibilityRole = NSAccessibilityStaticTextRole;
  NSMutableArray<NSView*>* views = [NSMutableArray arrayWithObjects:icons, title, nil];

  NSMutableArray<NSTextField*>* labels = [NSMutableArray array];
  XNBoxView* panel = nil;
  if (prompt.lines.count) {
    NSFont* font = [XNTheme fontOfSize:14 weight:NSFontWeightRegular];
    NSColor* color = XNPopupSecondaryTextColor();
    const CGFloat width = inner - 24;
    NSMutableArray<NSView*>* rows = [NSMutableArray array];
    if (prompt.listHeading.length) {
      [rows addObject:WrappingLabel(prompt.listHeading, font, color, width)];
    }
    for (XNPermissionLine* line in prompt.lines) {
      NSTextField* bullet = XNLabel(@"•", font, color);
      bullet.accessibilityElement = NO;
      NSTextField* label = WrappingLabel(line.text, font, color, width - 24);
      [labels addObject:label];
      NSMutableArray<NSView*>* texts = [NSMutableArray arrayWithObject:label];
      if (line.detail.length) {
        [texts addObject:WrappingLabel(line.detail,
                                       [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
                                       XNPopupTertiaryTextColor(), width - 24)];
      }
      NSStackView* row =
          Stack(@[ bullet, Stack(texts, NSUserInterfaceLayoutOrientationVertical, 2) ],
                NSUserInterfaceLayoutOrientationHorizontal, 8);
      row.alignment = NSLayoutAttributeFirstBaseline;
      row.edgeInsets = NSEdgeInsetsMake(0, 6, 0, 0);
      [rows addObject:row];
    }
    NSStackView* list = Stack(rows, NSUserInterfaceLayoutOrientationVertical, 6);
    list.edgeInsets = NSEdgeInsetsMake(12, 12, 12, 12);
    [list.widthAnchor constraintEqualToConstant:inner].active = YES;
    panel = [[XNBoxView alloc] init];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.cornerRadius = 10;
    panel.fillColor = XNPopupInkColor(0.07);
    const CGFloat height = list.fittingSize.height;
    if (height > kInstallListMaxHeight) {
      NSScrollView* scroll = [[NSScrollView alloc] init];
      scroll.translatesAutoresizingMaskIntoConstraints = NO;
      scroll.drawsBackground = NO;
      scroll.hasVerticalScroller = YES;
      XNFlippedView* document = [[XNFlippedView alloc] init];
      document.translatesAutoresizingMaskIntoConstraints = NO;
      [document addSubview:list];
      XNPinEdges(list, document, NSEdgeInsetsZero);
      scroll.documentView = document;
      XNActivate(@[
        [document.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor],
        [document.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
        [scroll.heightAnchor constraintEqualToConstant:kInstallListMaxHeight],
      ]);
      [panel addSubview:scroll];
      XNPinEdges(scroll, panel, NSEdgeInsetsZero);
    } else {
      [panel addSubview:list];
      XNPinEdges(list, panel, NSEdgeInsetsZero);
    }
    [views addObject:panel];
  }

  XNKeyHintButton* block = [[XNKeyHintButton alloc] initWithTitle:prompt.blockTitle
                                                             hint:@"ESC"
                                                          primary:NO];
  XNKeyHintButton* allow = [[XNKeyHintButton alloc] initWithTitle:prompt.allowTitle
                                                             hint:@"↩"
                                                          primary:YES];
  allow.keyEquivalent = @"\r";
  NSStackView* buttons = Stack(@[ XNFlexibleSpacer(), block, allow ],
                               NSUserInterfaceLayoutOrientationHorizontal, 8);
  [views addObject:buttons];

  if ((self = [super initWithArrangedViews:views width:kInstallWidth])) {
    _prompt = prompt;
    _titleLabel = title;
    _lineLabels = labels;
    _allowButton = allow;
    _blockButton = block;
    _choiceButtons = @[];
    self.stack.edgeInsets =
        NSEdgeInsetsMake(kInstallInset, kInstallInset, kInstallInset - 4, kInstallInset);
    self.stack.spacing = 14;
    [self.stack setCustomSpacing:24 afterView:panel ?: title];
    for (NSView* v in @[ title, panel ?: title, buttons ]) {
      [v.widthAnchor constraintEqualToConstant:inner].active = YES;
    }
    allow.target = block.target = self;
    allow.action = @selector(allowClicked:);
    block.action = @selector(blockClicked:);
    allow.nextKeyView = block;
    block.nextKeyView = allow;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = prompt.title;
  }
  return self;
}

- (instancetype)initWithPrompt:(XNPermissionPrompt*)prompt {
  if (prompt.installCard) {
    return [self initWithInstallPrompt:prompt];
  }
  const CGFloat inner = kPromptWidth - 2 * kPromptInset;
  const BOOL modal = prompt.pageModal;
  // Without the close X the text gets its room.
  const CGFloat textWidth = inner - kBadgeSize - 12 - (modal ? 0 : 24 + 4);
  const BOOL single = prompt.lines.count == 1;

  NSTextField* title =
      XNLabel(prompt.title, [XNTheme fontOfSize:15 weight:NSFontWeightSemibold],
              XNTheme.primaryText);
  title.lineBreakMode = NSLineBreakByWordWrapping;
  title.maximumNumberOfLines = prompt.lines.count && !modal ? 2 : 3;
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
    // A page modal's message starts with the origin: as it is.
    NSTextField* label = XNLabel(modal ? line.text : Capitalized(line.text),
                                 [XNTheme fontOfSize:single ? 12 : 13 weight:NSFontWeightRegular],
                                 single ? XNSecondaryTextColor() : XNTheme.primaryText);
    label.lineBreakMode = NSLineBreakByWordWrapping;
    // Never cut a security message (the origin is in it).
    label.maximumNumberOfLines = modal ? 0 : 3;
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
  NSView* badge = nil;
  if (prompt.badgeImage) {
    NSImageView* picture = [NSImageView imageViewWithImage:prompt.badgeImage];
    picture.translatesAutoresizingMaskIntoConstraints = NO;
    picture.imageScaling = NSImageScaleProportionallyUpOrDown;
    picture.accessibilityElement = NO;
    XNActivate(@[
      [picture.widthAnchor constraintEqualToConstant:kBadgeSize],
      [picture.heightAnchor constraintEqualToConstant:kBadgeSize],
    ]);
    badge = picture;
  } else {
    badge = Badge(badgeSymbol ?: @"hand.raised", spinner);
  }
  NSStackView* header = Stack(modal ? @[ badge, text, XNFlexibleSpacer() ]
                                    : @[ badge, text, XNFlexibleSpacer(), close ],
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

  NSButton* checkbox = nil;
  if (prompt.checkboxTitle) {
    checkbox = [NSButton checkboxWithTitle:prompt.checkboxTitle target:nil action:nil];
    checkbox.translatesAutoresizingMaskIntoConstraints = NO;
    checkbox.font = [XNTheme fontOfSize:12 weight:NSFontWeightRegular];
    checkbox.state = prompt.checkboxChecked ? NSControlStateValueOn : NSControlStateValueOff;
    checkbox.lineBreakMode = NSLineBreakByWordWrapping;
    [checkbox setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    [views addObject:checkbox];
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
    // A page modal's Return cancels: it must not open anything.
    allow = ChoiceButton(prompt.allowTitle, !modal);
    block = ChoiceButton(prompt.blockTitle, modal);
    // Two: side by side, equal widths filling the row, Allow trailing.
    buttons = @[ block, allow ];
    buttonStack = Stack(buttons, NSUserInterfaceLayoutOrientationHorizontal, 8);
    buttonStack.distribution = NSStackViewDistributionFillEqually;
    // A long app name: full-width rows instead of a cut title.
    if (MAX(allow.fittingSize.width, block.fittingSize.width) > (inner - 8) / 2) {
      // The default on top.
      buttons = modal ? @[ block, allow ] : @[ allow, block ];
      buttonStack = Stack(buttons, NSUserInterfaceLayoutOrientationVertical, 8);
      for (NSButton* b in buttons) {
        [b setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
        [b.widthAnchor constraintEqualToConstant:inner].active = YES;
        ((NSButtonCell*)b.cell).lineBreakMode = NSLineBreakByTruncatingMiddle;
      }
    }
  }
  if (buttonStack) {
    [views addObject:buttonStack];
  }

  if ((self = [super initWithArrangedViews:views width:kPromptWidth])) {
    _prompt = prompt;
    _titleLabel = title;
    _lineLabels = labels;
    _allowButton = allow;
    _allowOnceButton = once;
    _blockButton = block;
    _closeButton = close;
    _checkbox = checkbox;
    checkbox.target = self;
    checkbox.action = @selector(checkboxClicked:);
    _choiceButtons = choiceButtons;
    _progressIndicator = spinner;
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
      block.nextKeyView = checkbox ?: allow;
      checkbox.nextKeyView = allow;
    }
    self.accessibilityElement = YES;  // a plain NSView is otherwise skipped by AX
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel =
        modal ? prompt.title
              : [NSString stringWithFormat:@"Permission request: %@", prompt.title];
  }
  return self;
}

- (NSArray<NSTextField*>*)lineLabels {
  return _lineLabels;
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

- (void)checkboxClicked:(NSButton*)sender {
  _prompt.checkboxChecked = sender.state == NSControlStateValueOn;
}

- (void)allowClicked:(id)sender {
  if (_prompt.canAllow && !_prompt.canAllow()) {
    return;
  }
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
  // A page modal's Return is its own only while the focus is its own or
  // nowhere: not while the user types elsewhere (the other split page).
  if (_prompt.pageModal) {
    NSResponder* focus = self.window.firstResponder;
    if (focus && focus != self.window &&
        !([focus isKindOfClass:NSView.class] && [(NSView*)focus isDescendantOf:self])) {
      return NO;
    }
  }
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
