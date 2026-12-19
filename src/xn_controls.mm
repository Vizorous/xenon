// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

namespace {

NSButton* GlassButton(NSString* title, id target, SEL action, BOOL primary) {
  NSButton* button = [NSButton buttonWithTitle:title
                                        target:target
                                        action:action];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  button.font = [XNTheme fontOfSize:13 weight:NSFontWeightMedium];
  if (@available(macOS 26.0, *)) {
    button.bezelStyle = NSBezelStyleGlass;
    button.tintProminence =
        primary ? NSTintProminencePrimary : NSTintProminenceAutomatic;
    if (primary) {
      button.bezelColor = XNTheme.accent;
    }
  } else {
    button.bezelStyle = NSBezelStylePush;
    if (primary) {
      button.bezelColor = XNTheme.accent;
      button.keyEquivalent = @"\r";
    }
  }
  return button;
}

}  // namespace

NSButton* XNCreatePrimaryButton(NSString* title, id target, SEL action) {
  return GlassButton(title, target, action, YES);
}

NSButton* XNCreateSecondaryButton(NSString* title, id target, SEL action) {
  return GlassButton(title, target, action, NO);
}

NSButton* XNCreateTextButton(NSString* title, id target, SEL action) {
  NSButton* button = [NSButton buttonWithTitle:title
                                        target:target
                                        action:action];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  button.bordered = NO;
  button.attributedTitle = [[NSAttributedString alloc]
      initWithString:title
          attributes:@{
            NSFontAttributeName : [XNTheme fontOfSize:13
                                               weight:NSFontWeightMedium],
            NSForegroundColorAttributeName : XNTheme.accent,
          }];
  return button;
}

NSButton* XNCreateCheckbox(NSString* title, BOOL checked, id target,
                           SEL action) {
  NSButton* box = [NSButton checkboxWithTitle:title target:target action:action];
  box.translatesAutoresizingMaskIntoConstraints = NO;
  box.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
  box.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
  return box;
}

NSButton* XNCreateRadioButton(NSString* title, BOOL selected, id target,
                              SEL action) {
  NSButton* radio = [NSButton radioButtonWithTitle:title
                                            target:target
                                            action:action];
  radio.translatesAutoresizingMaskIntoConstraints = NO;
  radio.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
  radio.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
  return radio;
}

NSSwitch* XNCreateToggle(BOOL on, id target, SEL action) {
  NSSwitch* toggle = [[NSSwitch alloc] init];
  toggle.translatesAutoresizingMaskIntoConstraints = NO;
  toggle.state = on ? NSControlStateValueOn : NSControlStateValueOff;
  toggle.target = target;
  toggle.action = action;
  return toggle;
}

NSPopUpButton* XNCreateCombobox(NSArray<NSString*>* items,
                                NSInteger selectedIndex) {
  NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect
                                                    pullsDown:NO];
  popup.translatesAutoresizingMaskIntoConstraints = NO;
  popup.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
  [popup addItemsWithTitles:items];
  if (selectedIndex >= 0 && selectedIndex < (NSInteger)items.count) {
    [popup selectItemAtIndex:selectedIndex];
  }
  return popup;
}

double XNSliderSnappedValue(double value) {
  return fabs(value - XNSliderDefaultValue) <= XNSliderSnapRange
             ? XNSliderDefaultValue
             : value;
}

// Slider cell with one tick mark, at 0.75, that the knob snaps to.
@interface XNDetentSliderCell : NSSliderCell
@property(nonatomic, strong, nullable) NSColor* knobTint;
@end

@implementation XNDetentSliderCell
// Tinted: a knob disc in the colour with a thin white rim and a soft shadow
// (the native knob's proportions); untinted: the system knob.
- (void)drawKnob:(NSRect)knobRect {
  if (!_knobTint) {
    [super drawKnob:knobRect];
    return;
  }
  NSRect r = NSInsetRect(knobRect, 2.5, 2.5);
  CGFloat d = MIN(NSWidth(r), NSHeight(r));
  r = NSMakeRect(NSMidX(r) - d / 2, NSMidY(r) - d / 2, d, d);
  [NSGraphicsContext saveGraphicsState];
  NSShadow* shadow = [[NSShadow alloc] init];
  shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.3];
  shadow.shadowBlurRadius = 2;
  shadow.shadowOffset = NSMakeSize(0, -0.5);
  [shadow set];
  NSBezierPath* disc = [NSBezierPath bezierPathWithOvalInRect:r];
  [_knobTint setFill];
  [disc fill];
  [NSGraphicsContext restoreGraphicsState];
  [[NSColor colorWithWhite:1 alpha:0.9] setStroke];
  disc.lineWidth = 1.5;
  [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, 0.75, 0.75)] stroke];
}
- (NSInteger)numberOfTickMarks {
  return 1;
}
- (double)tickMarkValueAtIndex:(NSInteger)index {
  return XNSliderDefaultValue;
}
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index {
  NSRect track = [self trackRect];
  CGFloat knob = [self knobThickness];
  CGFloat x = NSMinX(track) + knob / 2 +
              XNSliderDefaultValue * (NSWidth(track) - knob);
  return NSMakeRect(x - 1, NSMinY(track), 2, NSHeight(track));
}
- (BOOL)continueTracking:(NSPoint)lastPoint
                      at:(NSPoint)currentPoint
                  inView:(NSView*)controlView {
  BOOL more = [super continueTracking:lastPoint
                                   at:currentPoint
                               inView:controlView];
  double snapped = XNSliderSnappedValue(self.doubleValue);
  if (snapped != self.doubleValue) {
    self.doubleValue = snapped;
  }
  return more;
}
@end

@interface XNDetentSlider : NSSlider
@end

@implementation XNDetentSlider
+ (Class)cellClass {
  return [XNDetentSliderCell class];
}
@end

NSSlider* XNCreateSlider(double value) {
  NSSlider* slider = [XNDetentSlider sliderWithValue:value
                                      minValue:0
                                      maxValue:1
                                        target:nil
                                        action:nil];
  slider.translatesAutoresizingMaskIntoConstraints = NO;
  return slider;
}

void XNSetSliderTint(NSSlider* slider, NSColor* tint) {
  if ([slider.cell isKindOfClass:XNDetentSliderCell.class]) {
    XNDetentSliderCell* cell = slider.cell;
    cell.knobTint = tint;
    slider.trackFillColor = tint;  // nil: the system's.
    slider.needsDisplay = YES;
  }
}

NSColor* XNSliderTint(NSSlider* slider) {
  return [slider.cell isKindOfClass:XNDetentSliderCell.class]
             ? ((XNDetentSliderCell*)slider.cell).knobTint
             : nil;
}

NSProgressIndicator* XNCreateProgressBar(double fraction) {
  NSProgressIndicator* bar = [[NSProgressIndicator alloc] init];
  bar.translatesAutoresizingMaskIntoConstraints = NO;
  bar.style = NSProgressIndicatorStyleBar;
  bar.indeterminate = NO;
  bar.minValue = 0;
  bar.maxValue = 1;
  bar.doubleValue = fraction;
  return bar;
}

NSProgressIndicator* XNCreateThrobber(void) {
  NSProgressIndicator* spinner = [[NSProgressIndicator alloc] init];
  spinner.translatesAutoresizingMaskIntoConstraints = NO;
  spinner.style = NSProgressIndicatorStyleSpinning;
  spinner.controlSize = NSControlSizeSmall;
  spinner.indeterminate = YES;
  spinner.displayedWhenStopped = NO;
  XNSetSize(spinner, 16, 16);
  [spinner startAnimation:nil];
  return spinner;
}

NSBox* XNCreateSeparator(void) {
  NSBox* box = [[NSBox alloc] init];
  box.translatesAutoresizingMaskIntoConstraints = NO;
  box.boxType = NSBoxSeparator;
  return box;
}

#pragma mark - XNTextFieldView

@interface XNTextFieldView () <NSTextFieldDelegate>
@end

@implementation XNTextFieldView {
  BOOL _focused;
}

- (instancetype)initWithPlaceholder:(NSString*)placeholder secure:(BOOL)secure {
  if ((self = [super initWithFrame:NSZeroRect])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.fillColor = XNTheme.fieldFill;
    self.cornerRadius = 8;
    self.borderWidth = 1;
    self.borderColor = XNTheme.fieldBorder;

    Class cls = secure ? [NSSecureTextField class] : [NSTextField class];
    _textField = [[cls alloc] initWithFrame:NSZeroRect];
    _textField.translatesAutoresizingMaskIntoConstraints = NO;
    _textField.bezeled = NO;
    _textField.bordered = NO;
    _textField.drawsBackground = NO;
    _textField.focusRingType = NSFocusRingTypeNone;
    _textField.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
    _textField.textColor = XNTheme.primaryText;
    _textField.usesSingleLineMode = YES;
    _textField.lineBreakMode = NSLineBreakByTruncatingTail;
    _textField.delegate = self;
    _textField.placeholderAttributedString = [[NSAttributedString alloc]
        initWithString:placeholder
            attributes:@{
              NSFontAttributeName : _textField.font,
              NSForegroundColorAttributeName : XNTheme.fieldPlaceholder,
            }];
    [self addSubview:_textField];
    XNActivate(@[
      [self.heightAnchor constraintEqualToConstant:30],
      [_textField.leadingAnchor constraintEqualToAnchor:self.leadingAnchor
                                               constant:10],
      [_textField.trailingAnchor constraintEqualToAnchor:self.trailingAnchor
                                                constant:-10],
      [_textField.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]);
    NSLayoutConstraint* w = [self.widthAnchor constraintEqualToConstant:222];
    w.priority = NSLayoutPriorityDefaultLow;
    w.active = YES;
  }
  return self;
}

- (NSString*)stringValue {
  return _textField.stringValue;
}

- (void)setStringValue:(NSString*)stringValue {
  _textField.stringValue = stringValue ?: @"";
}

- (void)setInvalid:(BOOL)invalid {
  _invalid = invalid;
  [self refreshRing];
}

- (void)refreshRing {
  if (_invalid) {
    self.borderColor = XNTheme.destructive;
    self.borderWidth = 2;
  } else if (_focused) {
    self.borderColor = [XNTheme.accent colorWithAlphaComponent:0.7];
    self.borderWidth = 2;
  } else {
    self.borderColor = XNTheme.fieldBorder;
    self.borderWidth = 1;
  }
}

- (void)mouseDown:(NSEvent*)event {
  [self.window makeFirstResponder:_textField];
}

- (void)controlTextDidBeginEditing:(NSNotification*)note {
  _focused = YES;
  [self refreshRing];
}

- (void)controlTextDidEndEditing:(NSNotification*)note {
  _focused = NO;
  [self refreshRing];
}

- (void)controlTextDidChange:(NSNotification*)note {
  if ([_delegate respondsToSelector:@selector(textFieldViewDidChange:)]) {
    [_delegate textFieldViewDidChange:self];
  }
}

- (BOOL)control:(NSControl*)control
               textView:(NSTextView*)textView
    doCommandBySelector:(SEL)selector {
  if (selector == @selector(insertNewline:) &&
      [_delegate respondsToSelector:@selector(textFieldViewDidSubmit:)]) {
    [_delegate textFieldViewDidSubmit:self];
    return YES;
  }
  return NO;
}

@end

XNTextFieldView* XNCreateTextfield(NSString* placeholder, BOOL secure) {
  return [[XNTextFieldView alloc] initWithPlaceholder:placeholder
                                               secure:secure];
}
