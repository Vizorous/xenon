// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_find_bar_view.h"

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {
constexpr CGFloat kFindBarWidth = 340;
constexpr CGFloat kFindBarHeight = 40;
}  // namespace

@interface XNFindBarView () <NSTextFieldDelegate>
@end

@implementation XNFindBarView {
  XNGlassView* _glass;
  NSTextField* _field;
  NSTextField* _count;
  XNIconButton* _prev;
  XNIconButton* _next;
  XNIconButton* _close;
}

+ (NSSize)preferredSize {
  return NSMakeSize(kFindBarWidth, kFindBarHeight);
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, kFindBarWidth,
                                              kFindBarHeight)])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.shadow = [[NSShadow alloc] init];
    self.shadow.shadowColor = XNRGBA(0, 0, 0, 0.22);
    self.shadow.shadowBlurRadius = 18;
    self.shadow.shadowOffset = NSMakeSize(0, -6);
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Find in page";

    // Legible over any page (a white form, a saturated hero image): Regular
    // glass, fully (no Clear layer), over a within-window backdrop blur,
    // under a frosted fill and a hairline rim. The page still tints it, the
    // text never sits on raw page pixels.
    _glass = [[XNGlassView alloc] initWithFrame:self.bounds];
    _glass.cornerRadius = kFindBarHeight / 2;
    _glass.glassStyleClear = NO;
    _glass.strength = 1;
    _glass.blur = 1;
    [self addSubview:_glass];
    XNPinEdges(_glass, self, NSEdgeInsetsZero);
    XNBoxView* content = [[XNBoxView alloc] initWithFrame:self.bounds];
    content.capsule = YES;
    content.fillColor = XNDynamicColor(XNRGBA(250, 250, 252, 0.72), XNRGBA(38, 38, 42, 0.70));
    content.borderColor = XNDynamicColor(XNRGBA(0, 0, 0, 0.10), XNRGBA(255, 255, 255, 0.14));
    content.borderWidth = 0.5;
    _glass.contentView = content;

    NSImageView* magnifier = [NSImageView
        imageViewWithImage:[XNTheme symbol:@"magnifyingglass"
                                 pointSize:12
                                    weight:NSFontWeightMedium]];
    magnifier.contentTintColor = [XNTheme textWithAlpha:0.55];
    magnifier.translatesAutoresizingMaskIntoConstraints = NO;
    magnifier.accessibilityElement = NO;

    _field = [[NSTextField alloc] init];
    _field.translatesAutoresizingMaskIntoConstraints = NO;
    _field.bezeled = NO;
    _field.bordered = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
    _field.textColor = XNTheme.primaryText;
    _field.usesSingleLineMode = YES;
    _field.lineBreakMode = NSLineBreakByTruncatingTail;
    _field.cell.scrollable = YES;
    _field.placeholderAttributedString = [[NSAttributedString alloc]
        initWithString:@"Find in page"
            attributes:@{
              NSFontAttributeName : _field.font,
              NSForegroundColorAttributeName : [XNTheme textWithAlpha:0.45],
            }];
    _field.delegate = self;
    _field.accessibilityLabel = @"Find in page";
    [_field setContentHuggingPriority:1
                       forOrientation:NSLayoutConstraintOrientationHorizontal];

    _count = XNLabel(@"", [NSFont monospacedDigitSystemFontOfSize:12
                                                           weight:NSFontWeightRegular],
                     XNTheme.secondaryText);
    _count.alignment = NSTextAlignmentRight;
    _count.accessibilityLabel = @"Match count";
    [_count setContentHuggingPriority:NSLayoutPriorityRequired
                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_count setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                     forOrientation:
                                         NSLayoutConstraintOrientationHorizontal];

    _prev = [XNIconButton buttonWithSymbol:@"chevron.up"
                                 pointSize:12
                                     alpha:0.8
                                    target:self
                                    action:@selector(previousClicked:)];
    _prev.toolTip = @"Previous match (Shift+Return, ⇧⌘G)";
    _prev.accessibilityLabel = @"Previous match";
    _next = [XNIconButton buttonWithSymbol:@"chevron.down"
                                 pointSize:12
                                     alpha:0.8
                                    target:self
                                    action:@selector(nextClicked:)];
    _next.toolTip = @"Next match (Return, ⌘G)";
    _next.accessibilityLabel = @"Next match";
    _close = [XNIconButton buttonWithSymbol:@"xmark"
                                  pointSize:11
                                      alpha:0.8
                                     target:self
                                     action:@selector(closeClicked:)];
    _close.toolTip = @"Close (Esc)";
    _close.accessibilityLabel = @"Close find bar";
    for (XNIconButton* b in @[ _prev, _next, _close ]) {
      b.diameter = 28;
    }
    _prev.enabled = NO;
    _next.enabled = NO;

    NSStackView* row = [NSStackView stackViewWithViews:@[
      magnifier, _field, _count, _prev, _next, _close
    ]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 4;
    [row setCustomSpacing:8 afterView:magnifier];
    [row setCustomSpacing:8 afterView:_field];
    row.edgeInsets = NSEdgeInsetsMake(0, 14, 0, 6);
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:row];
    XNPinEdges(row, content, NSEdgeInsetsZero);

    XNActivate(@[
      [self.widthAnchor constraintEqualToConstant:kFindBarWidth],
      [self.heightAnchor constraintEqualToConstant:kFindBarHeight],
    ]);
  }
  return self;
}

- (NSSize)intrinsicContentSize {
  return NSMakeSize(kFindBarWidth, kFindBarHeight);
}

- (NSTextField*)textField {
  return _field;
}
- (NSButton*)previousButton {
  return _prev;
}
- (NSButton*)nextButton {
  return _next;
}
- (NSButton*)closeButton {
  return _close;
}

- (NSString*)text {
  return _field.stringValue;
}

- (void)setText:(NSString*)text {
  if (![_field.stringValue isEqualToString:text]) {
    _field.stringValue = text;
  }
}

- (NSString*)countText {
  return _count.stringValue;
}

- (void)setActiveOrdinal:(NSInteger)ordinal total:(NSInteger)total {
  NSString* text = @"";
  if (_field.stringValue.length) {
    if (total == 0) {
      text = @"No results";
    } else if (total > 0) {
      text = [NSString stringWithFormat:@"%ld of %ld",
                                        (long)MAX(ordinal, 0), (long)total];
    }
  }
  if (![_count.stringValue isEqualToString:text]) {
    _count.stringValue = text;
    _count.accessibilityValue = text;
  }
  const BOOL has_match = total > 0 && _field.stringValue.length;
  _prev.enabled = has_match;
  _next.enabled = has_match;
  _count.textColor = (total == 0 && _field.stringValue.length)
                         ? XNTheme.destructive
                         : XNTheme.secondaryText;
}

- (void)focusField {
  NSWindow* window = self.window;
  if (!window) {
    return;
  }
  [window makeFirstResponder:_field];
  [_field selectText:nil];
}

- (BOOL)isFieldFocused {
  NSResponder* first = self.window.firstResponder;
  return first == _field ||
         ([first isKindOfClass:NSTextView.class] &&
          ((NSTextView*)first).delegate == (id)_field);
}

// Shift+Return = previous match. The field editor reports plain Return and
// Shift+Return as the same command, so the key is taken here, from the event.
- (BOOL)performKeyEquivalent:(NSEvent*)event {
  if (event.type == NSEventTypeKeyDown &&
      (event.keyCode == 36 || event.keyCode == 76) &&
      (event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) ==
          NSEventModifierFlagShift &&
      self.fieldFocused) {
    if (_onNext && _field.stringValue.length) {
      _onNext(NO);
    }
    return YES;
  }
  return [super performKeyEquivalent:event];
}

#pragma mark Actions

- (void)previousClicked:(id)sender {
  if (_onNext) {
    _onNext(NO);
  }
}

- (void)nextClicked:(id)sender {
  if (_onNext) {
    _onNext(YES);
  }
}

- (void)closeClicked:(id)sender {
  if (_onClose) {
    _onClose();
  }
}

#pragma mark NSTextFieldDelegate

- (void)controlTextDidChange:(NSNotification*)note {
  // The composition text (IME) is not what the user is looking for: wait for
  // it to be committed.
  NSTextView* editor = (NSTextView*)_field.currentEditor;
  if ([editor respondsToSelector:@selector(hasMarkedText)] &&
      editor.hasMarkedText) {
    return;
  }
  if (_onTextChange) {
    _onTextChange(_field.stringValue);
  }
}

- (BOOL)control:(NSControl*)control
               textView:(NSTextView*)textView
    doCommandBySelector:(SEL)selector {
  if (selector == @selector(cancelOperation:)) {
    [self closeClicked:nil];
    return YES;
  }
  if (selector == @selector(insertNewline:) ||
      selector == @selector(insertNewlineIgnoringFieldEditor:)) {
    if (_onNext && _field.stringValue.length) {
      _onNext(YES);
    }
    return YES;
  }
  return NO;
}

@end
