// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>
#include <iterator>
#include <vector>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_generator.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

namespace {

constexpr CGFloat kBubbleWidth = 340;
constexpr NSUInteger kMinPasswordLength = 8;

NSStackView* Row(NSArray<NSView*>* views, CGFloat spacing) {
  NSStackView* s = [NSStackView stackViewWithViews:views];
  s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  s.alignment = NSLayoutAttributeCenterY;
  s.spacing = spacing;
  s.translatesAutoresizingMaskIntoConstraints = NO;
  return s;
}

// Flat native macOS push button (rounded bezel), as in the toolbar popovers.
NSButton* NativeButton(NSString* title, BOOL isDefault) {
  NSButton* b = [NSButton buttonWithTitle:title target:nil action:nil];
  b.translatesAutoresizingMaskIntoConstraints = NO;
  b.bezelStyle = NSBezelStyleRounded;
  b.controlSize = NSControlSizeLarge;
  b.font = [XNTheme fontOfSize:13 weight:NSFontWeightMedium];
  b.keyEquivalent = isDefault ? @"\r" : @"\e";
  return b;
}

}  // namespace

#pragma mark - XNDialogBubbleView

@implementation XNDialogBubbleView {
  XNGlassView* _glass;
  CGFloat _width;
  // Set while intrinsicContentSize measures the stack: that measuring can
  // ask this view for its size again; it gets the last size, not a loop.
  BOOL _measuring;
  NSSize _lastSize;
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

    // The shared Xenon material: plain default glass (as the command bar).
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
  if (_measuring) {
    return _lastSize.height > 0
               ? _lastSize
               : NSMakeSize(_width, NSViewNoIntrinsicMetric);
  }
  _measuring = YES;
  [_stack layoutSubtreeIfNeeded];
  NSSize fit = _stack.fittingSize;
  _measuring = NO;
  _lastSize = NSMakeSize(_width, fit.height);
  return _lastSize;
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
      XNLabel(@"Xenon will remember this password.",
              [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
              XNSecondaryTextColor());
  XNTextFieldView* user = XNCreateTextfield(@"Username", NO);
  user.stringValue = username;
  XNTextFieldView* pass = XNCreateTextfield(@"Password", YES);
  pass.stringValue = password;
  NSTextField* error =
      XNLabel(@"Password is too short",
              [XNTheme fontOfSize:11 weight:NSFontWeightRegular],
              XNTheme.destructive);
  NSButton* remember = XNCreateCheckbox(@"Remember my choice", YES, nil, nil);
  NSButton* cancel = NativeButton(@"Cancel", NO);
  NSButton* save = NativeButton(@"Save", YES);
  // Two equal buttons filling the row, 8pt apart; Save is the default.
  NSStackView* buttons = Row(@[ cancel, save ], 8);
  buttons.distribution = NSStackViewDistributionFillEqually;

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
    // One grid: every row spans the content width (stack width - 2 * 20),
    // so fields, checkbox and buttons share both edges.
    for (NSView* v in @[ user, pass, buttons ]) {
      [v.widthAnchor constraintEqualToAnchor:self.stack.widthAnchor
                                    constant:-40]
          .active = YES;
    }
    [self.stack setCustomSpacing:4 afterView:title];
    [self.stack setCustomSpacing:18 afterView:subtitle];
    [self.stack setCustomSpacing:10 afterView:user];
    [self.stack setCustomSpacing:12 afterView:pass];
    [self.stack setCustomSpacing:18 afterView:remember];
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
    // Darkens (dark) / lightens (light) the window behind the bubble.
    XNPopupScrimView* scrim = [[XNPopupScrimView alloc] initWithFrame:NSZeroRect];
    scrim.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:scrim];
    XNPinEdges(scrim, self, NSEdgeInsetsZero);
    [self addSubview:bubble];
    bubble.translatesAutoresizingMaskIntoConstraints = NO;
    _top = [bubble.topAnchor constraintEqualToAnchor:self.topAnchor];
    _trailing = [bubble.trailingAnchor constraintEqualToAnchor:self.leadingAnchor];
    XNActivate(@[ _top, _trailing ]);
  }
  return self;
}

// Popup text follows the system appearance (its glass), not the Space's text colour.
- (BOOL)xn_followsSystemForeground {
  return YES;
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

#pragma mark Glass field + emoji picker

namespace {

// Translucent field chrome shared by the name field and the emoji button.
void ApplyFieldChrome(NSView* v, BOOL focused, NSColor* tint = nil) {
  [v.effectiveAppearance performAsCurrentDrawingAppearance:^{
    v.layer.backgroundColor =
        [NSColor.labelColor colorWithAlphaComponent:0.07].CGColor;
    v.layer.borderColor =
        (focused ? (tint ?: XNTheme.accent)
                 : [NSColor.labelColor colorWithAlphaComponent:0.16])
            .CGColor;
    v.layer.borderWidth = focused ? 1.5 : 0.5;
  }];
  v.layer.cornerRadius = 9;
}

// Caret and selection of a field editor in |tint| (nil: the system's).
void ApplyEditorTint(NSTextView* editor, NSColor* tint) {
  editor.insertionPointColor = tint ?: NSColor.textInsertionPointColor;
  editor.selectedTextAttributes = tint
      ? @{NSBackgroundColorAttributeName : [tint colorWithAlphaComponent:0.35],
          NSForegroundColorAttributeName : NSColor.textColor}
      : @{NSBackgroundColorAttributeName : NSColor.selectedTextBackgroundColor,
          NSForegroundColorAttributeName : NSColor.selectedTextColor};
}

}  // namespace

// Text cell with horizontal padding and vertical centring, since the field
// has no bezel to provide either.
@interface XNGlassTextFieldCell : NSTextFieldCell
@end

@implementation XNGlassTextFieldCell
- (NSRect)paddedRect:(NSRect)r {
  NSRect inset = NSInsetRect(r, 9, 0);
  CGFloat h = [self cellSizeForBounds:r].height;
  if (h < inset.size.height) {
    inset.origin.y += floor((inset.size.height - h) / 2);
    inset.size.height = h;
  }
  return inset;
}
- (NSRect)drawingRectForBounds:(NSRect)r {
  return [self paddedRect:[super drawingRectForBounds:r]];
}
- (void)editWithFrame:(NSRect)r inView:(NSView*)v editor:(NSText*)t
             delegate:(id)d event:(NSEvent*)e {
  [super editWithFrame:[self paddedRect:r] inView:v editor:t delegate:d event:e];
}
- (void)selectWithFrame:(NSRect)r inView:(NSView*)v editor:(NSText*)t
               delegate:(id)d start:(NSInteger)s length:(NSInteger)l {
  [super selectWithFrame:[self paddedRect:r] inView:v editor:t delegate:d
                   start:s length:l];
}
@end

@implementation XNGlassTextField
@synthesize tintColor = _tintColor;

- (void)setTintColor:(NSColor*)tint {
  _tintColor = tint;
  ApplyFieldChrome(self, _focused, tint);
  if ([self.currentEditor isKindOfClass:NSTextView.class]) {
    ApplyEditorTint((NSTextView*)self.currentEditor, tint);
  }
}

+ (Class)cellClass {
  return [XNGlassTextFieldCell class];
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self) {
    self.bezeled = NO;
    self.bordered = NO;
    self.drawsBackground = NO;
    self.focusRingType = NSFocusRingTypeNone;
    self.font = [XNTheme fontOfSize:13 weight:NSFontWeightRegular];
    self.wantsLayer = YES;
    ApplyFieldChrome(self, NO);
  }
  return self;
}

// An action sent to a target that does not implement it (Return in a field
// whose target lost its handler) is an unrecognized-selector crash; drop it.
- (BOOL)sendAction:(SEL)action to:(id)target {
  if (action && target && ![target respondsToSelector:action]) {
    return NO;
  }
  return [super sendAction:action to:target];
}

- (BOOL)becomeFirstResponder {
  BOOL ok = [super becomeFirstResponder];
  if (ok) {
    _focused = YES;
    ApplyFieldChrome(self, YES, _tintColor);
    if ([self.currentEditor isKindOfClass:NSTextView.class]) {
      ApplyEditorTint((NSTextView*)self.currentEditor, _tintColor);
    }
  }
  return ok;
}

- (void)textDidEndEditing:(NSNotification*)n {
  if ([self.currentEditor isKindOfClass:NSTextView.class]) {
    ApplyEditorTint((NSTextView*)self.currentEditor, nil);  // Shared editor.
  }
  [super textDidEndEditing:n];
  _focused = NO;
  ApplyFieldChrome(self, NO, _tintColor);
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  ApplyFieldChrome(self, _focused, _tintColor);
}

@end

@implementation XNEmojiPickerButton {
  NSString* _emoji;
  XNIconPickerView* _pickerView;
}
@synthesize tintColor = _tintColor;

+ (NSArray<NSString*>*)emojiChoices {
  static NSArray<NSString*>* choices;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    choices = @[
      @"🚀", @"🎨", @"📚", @"🎧", @"🌱", @"🧪", @"🎮", @"☕️",
      @"✈️", @"🔥", @"💼", @"🏠", @"💡", @"🎬", @"🎵", @"📷",
      @"🛒", @"💻", @"📝", @"🧠", @"⚡️", @"🌍", @"🌙", @"☀️",
      @"⭐️", @"❤️", @"🍕", @"🍎", @"🐱", @"🐶", @"🦊", @"🐼",
      @"🏀", @"⚽️", @"🎯", @"🧩", @"🔧", @"🧭", @"📈", @"💰",
      @"🎓", @"🏔️", @"🌊", @"🌸", @"🎁", @"🔒", @"🧳", @"🛠️",
    ];
  });
  return choices;
}

- (void)setTintColor:(NSColor*)tint {
  _tintColor = tint;
  ApplyFieldChrome(self, _pickerPopover.shown, tint);
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self) {
    // Build the icon catalogs off the main thread before the picker opens.
    [XNIconCatalog prewarm];
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.title = @"";
    self.wantsLayer = YES;
    self.focusRingType = NSFocusRingTypeNone;
    self.toolTip = @"Choose icon";
    self.accessibilityLabel = @"Space icon";
    self.target = self;
    self.action = @selector(showPicker);
    _emoji = @"🚀";
    [self updateTitle];
    ApplyFieldChrome(self, NO);
  }
  return self;
}

- (NSString*)emoji {
  return _emoji;
}

- (void)setEmoji:(NSString*)emoji {
  NSString* icon = XNNormalizeIcon(emoji);
  if (!icon) {
    return;
  }
  _emoji = [icon copy];
  [self updateTitle];
}

- (void)updateTitle {
  NSMutableParagraphStyle* para = [[NSMutableParagraphStyle alloc] init];
  para.alignment = NSTextAlignmentCenter;
  NSMutableAttributedString* title = [XNIconAttributedString(
      _emoji, [NSFont systemFontOfSize:18], NSColor.labelColor) mutableCopy];
  [title addAttribute:NSParagraphStyleAttributeName
                value:para
                range:NSMakeRange(0, title.length)];
  self.attributedTitle = title;
  self.accessibilityValue = XNIconIsSymbol(_emoji) ? XNIconSymbolName(_emoji) : _emoji;
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  ApplyFieldChrome(self, _pickerPopover.shown, _tintColor);
  [self updateTitle];
}

- (XNIconPickerView*)pickerView {
  if (!_pickerView) {
    _pickerView = [[XNIconPickerView alloc] initWithFrame:NSZeroRect];
    __weak XNEmojiPickerButton* weakSelf = self;
    _pickerView.onPick = ^(NSString* icon) {
      [weakSelf selectEmoji:icon];
    };
  }
  return _pickerView;
}

- (void)showPicker {
  if (_pickerPopover.shown) {
    [_pickerPopover close];
    return;
  }
  if (!self.window) {
    return;  // A popover needs an on-screen anchor.
  }
  XNIconPickerView* picker = self.pickerView;
  picker.currentIcon = _emoji;
  picker.mode = XNIconIsSymbol(_emoji) ? XNIconPickerModeSymbols : XNIconPickerModeEmoji;
  picker.query = @"";
  NSViewController* vc = [[NSViewController alloc] init];
  vc.view = picker;
  _pickerPopover = [[NSPopover alloc] init];
  _pickerPopover.behavior = NSPopoverBehaviorTransient;
  _pickerPopover.contentViewController = vc;
  _pickerPopover.contentSize = picker.frame.size;
  _pickerPopover.appearance = self.effectiveAppearance;
  [_pickerPopover showRelativeToRect:self.bounds
                        ofView:self
                 preferredEdge:NSRectEdgeMaxY];
  XNApplyCommandBarMaterialToPopover(_pickerPopover);
  ApplyFieldChrome(self, YES, _tintColor);
}

- (void)selectEmoji:(NSString*)emoji {
  self.emoji = emoji;
  [_pickerPopover close];
  ApplyFieldChrome(self, NO, _tintColor);
  if (_onChange) {
    _onChange(_emoji);
  }
}

@end

#pragma mark - XNNewSpaceForm

@implementation XNNewSpaceForm

- (instancetype)initWithDefaultEmoji:(NSString*)defaultEmoji
                   placeholderName:(NSString*)placeholder {
  constexpr CGFloat kNameWidth = 220, kEmojiWidth = 44, kGap = 8, kHeight = 28;
  self = [super initWithFrame:NSMakeRect(0, 0, kNameWidth + kGap + kEmojiWidth,
                                         kHeight)];
  if (self) {
    _nameField = [[XNGlassTextField alloc]
        initWithFrame:NSMakeRect(0, 0, kNameWidth, kHeight)];
    _nameField.placeholderString = placeholder;
    _nameField.accessibilityLabel = @"Space name";
    _emojiButton = [[XNEmojiPickerButton alloc]
        initWithFrame:NSMakeRect(kNameWidth + kGap, 0, kEmojiWidth, kHeight)];
    _emojiButton.emoji = defaultEmoji;
    _nameField.nextKeyView = _emojiButton;
    [self addSubview:_nameField];
    [self addSubview:_emojiButton];
  }
  return self;
}

- (NSString*)resolvedName {
  return _nameField.stringValue.length ? _nameField.stringValue
                                       : _nameField.placeholderString;
}

- (NSString*)resolvedEmoji {
  return _emojiButton.emoji;
}

- (void)installInAlert:(NSAlert*)alert {
  alert.accessoryView = self;
  alert.window.initialFirstResponder = _nameField;
  [alert layout];
  [self layoutSubtreeIfNeeded];
}

@end

#pragma mark Colour disc

namespace {

constexpr CGFloat kDiscPuckRadius = 11;
constexpr CGFloat kDiscWheelDiameter = 220;
constexpr CGFloat kDiscWheelTop = 8;
constexpr CGFloat kDiscSliderGap = 14;
constexpr CGFloat kDiscSliderHeight = 22;
constexpr CGFloat kDiscSliderInset = 14;
constexpr CGFloat kDiscBottomPad = 6;
// Chroma at the wheel's rim. sRGB tops out near 0.323 (magenta-blue).
constexpr double kDiscMaxChroma = 0.33;
constexpr CFTimeInterval kSchemeGlide = 0.25;

bool ReduceMotion() {
  return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

constexpr int kHueBins = 1024;

// OKLab / OKLCH <-> sRGB (Bjorn Ottosson, https://bottosson.github.io/posts/oklab/).
struct OKLCH {
  double L, C, h;  // L 0...1, C >= 0, h radians.
};

double MaxChromaInGamut(double L, double h) {
  return XNGamutLimit(L, cos(h), sin(h), kDiscMaxChroma);
}

// Encoded sRGB (0...1) of an OKLCH colour with chroma clamped to the gamut.
void SRGBFromOKLCH(double L, double C, double h, double out[3], double maxC = -1) {
  L = std::min(1.0, std::max(0.0, L));
  if (maxC < 0) {
    maxC = MaxChromaInGamut(L, h);
  }
  C = std::min(C, maxC);
  XNOKLabToSRGB(L, C * cos(h), C * sin(h), out);
}

NSColor* ColorFromOKLCH(double L, double C, double h) {
  double o[3];
  SRGBFromOKLCH(L, C, h, o);
  return [NSColor colorWithSRGBRed:o[0] green:o[1] blue:o[2] alpha:1];
}

OKLCH OKLCHFromColor(NSColor* color) {
  NSColor* c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  CGFloat r = 1, g = 1, b = 1, a = 1;
  [c getRed:&r green:&g blue:&b alpha:&a];
  double lab[3];
  XNSRGBToOKLab(r, g, b, lab);
  return {lab[0], hypot(lab[1], lab[2]), atan2(lab[2], lab[1])};
}

}  // namespace

// Horizontal lightness slider; the track shows the active colour's hue and
// chroma from black to white.
@interface XNLightnessSlider : NSView
@property(nonatomic) CGFloat value;  // 0...1
@property(nonatomic) double hue;
@property(nonatomic) double chroma;
@property(nonatomic, copy) void (^onChange)(CGFloat value);
@end

@implementation XNLightnessSlider {
  BOOL _dragging;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.accessibilityRole = NSAccessibilitySliderRole;
    self.accessibilityLabel = @"Lightness";
    _value = 0.7;
  }
  return self;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (NSRect)trackRect {
  CGFloat r = NSHeight(self.bounds) / 2;
  return NSMakeRect(r, NSMidY(self.bounds) - 6, NSWidth(self.bounds) - 2 * r, 12);
}

- (void)setValue:(CGFloat)value {
  _value = std::min<CGFloat>(1, std::max<CGFloat>(0, value));
  self.needsDisplay = YES;
}

- (void)setHue:(double)hue {
  _hue = hue;
  self.needsDisplay = YES;
}

- (void)setChroma:(double)chroma {
  _chroma = chroma;
  self.needsDisplay = YES;
}

- (void)moveToPoint:(NSPoint)p {
  NSRect t = [self trackRect];
  self.value = (p.x - NSMinX(t)) / NSWidth(t);
  if (_onChange) {
    _onChange(_value);
  }
}

- (void)mouseDown:(NSEvent*)event {
  _dragging = YES;
  [self moveToPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)mouseDragged:(NSEvent*)event {
  if (_dragging) {
    [self moveToPoint:[self convertPoint:event.locationInWindow fromView:nil]];
  }
}

- (void)mouseUp:(NSEvent*)event {
  _dragging = NO;
}

- (void)drawRect:(NSRect)dirty {
  NSRect t = [self trackRect];
  NSMutableArray<NSColor*>* colors = [NSMutableArray array];
  const int n = 24;
  for (int i = 0; i <= n; ++i) {
    [colors addObject:ColorFromOKLCH((double)i / n, _chroma, _hue)];
  }
  NSBezierPath* track = [NSBezierPath bezierPathWithRoundedRect:t xRadius:6 yRadius:6];
  [[[NSGradient alloc] initWithColors:colors] drawInBezierPath:track angle:0];
  [[NSColor colorWithWhite:0.5 alpha:0.35] setStroke];
  NSBezierPath* edge = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(t, 0.5, 0.5)
                                                       xRadius:5.5
                                                       yRadius:5.5];
  edge.lineWidth = 1;
  [edge stroke];
  CGFloat x = NSMinX(t) + _value * NSWidth(t);
  CGFloat kr = 9;
  NSRect knob = NSMakeRect(x - kr, NSMidY(self.bounds) - kr, kr * 2, kr * 2);
  NSShadow* shadow = [[NSShadow alloc] init];
  shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.4];
  shadow.shadowBlurRadius = 3;
  shadow.shadowOffset = NSMakeSize(0, -1);
  [NSGraphicsContext saveGraphicsState];
  [shadow set];
  [NSColor.whiteColor setFill];
  [[NSBezierPath bezierPathWithOvalInRect:knob] fill];
  [NSGraphicsContext restoreGraphicsState];
  [ColorFromOKLCH(_value, _chroma, _hue) setFill];
  [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(knob, 2.5, 2.5)] fill];
}

- (id)accessibilityValue {
  return @(lround(_value * 100));
}

- (BOOL)accessibilityPerformIncrement {
  self.value = _value + 0.05;
  if (_onChange) {
    _onChange(_value);
  }
  return YES;
}

- (BOOL)accessibilityPerformDecrement {
  self.value = _value - 0.05;
  if (_onChange) {
    _onChange(_value);
  }
  return YES;
}

@end

@implementation XNColorDiscView {
  NSArray<NSColor*>* _points;
  // Requested OKLCH per point; the chroma is clamped to the sRGB gamut for the
  // colour and the knob, but kept so a lightness change can restore it.
  std::vector<OKLCH> _lch;
  NSBitmapImageRep* _bitmap;  // Cached wheel at one lightness and size.
  NSInteger _bitmapLightnessKey;
  XNLightnessSlider* _slider;
  BOOL _dragging;
  XNColorScheme _scheme;
  double _spread;  // Degrees; Analogous and Split-Complementary only.
  // Knob glide after a scheme switch (unit-wheel start points, empty: idle).
  std::vector<NSPoint> _animFrom;
  CFTimeInterval _animStart;
  NSTimer* _animTimer;
}

+ (NSArray<NSNumber*>*)hueOffsetsForScheme:(XNColorScheme)scheme spread:(CGFloat)spread {
  double s = spread * M_PI / 180;
  switch (scheme) {
    case XNColorSchemeMonochromatic: return @[ @0 ];
    case XNColorSchemeComplementary: return @[ @0, @(M_PI) ];
    case XNColorSchemeSplitComplementary: return @[ @0, @(M_PI - s), @(M_PI + s) ];
    case XNColorSchemeAnalogous: return @[ @0, @(s), @(-s) ];
    case XNColorSchemeTriadic: return @[ @0, @(2 * M_PI / 3), @(4 * M_PI / 3) ];
    case XNColorSchemeCustom: break;
  }
  return @[];
}

// 12 gradients from webgradients.com (start, middle, end colour of each),
// kept as OKLCH hue and chroma per point, with one shared lightness lowered
// to the middle of the slider (the web originals are mostly pale) so they
// work on dark backgrounds too. They are Custom point sets: the primary
// (middle of the swatch) is the web gradient's middle colour, colour 2 its
// start, colour 3 its end.
+ (NSArray<NSDictionary*>*)gradientPresets {
  struct Row { NSString* name; double L; double c[3][2]; };  // c: {chroma, hue deg}.
  static const Row rows[] = {
    {@"Sweet Period", 0.53, {{0.153, 271.4}, {0.111, 329.1}, {0.112, 80.5}}},
    {@"Purple Division", 0.54, {{0.252, 291.7}, {0.147, 302.7}, {0.067, 348.8}}},
    {@"Sky Glider", 0.55, {{0.075, 190.4}, {0.113, 269.1}, {0.223, 288.3}}},
    {@"Love Kiss", 0.58, {{0.253, 20.1}, {0.174, 25.1}, {0.098, 37.8}}},
    {@"Phoenix Start", 0.58, {{0.233, 33.3}, {0.175, 59.4}, {0.174, 95.6}}},
    {@"Plum Bath", 0.42, {{0.222, 348.0}, {0.208, 318.9}, {0.247, 292.9}}},
    {@"North Miracle", 0.58, {{0.138, 196.5}, {0.127, 303.6}, {0.321, 327.7}}},
    {@"Fabled Sunset", 0.42, {{0.112, 285.5}, {0.160, 299.0}, {0.251, 12.6}}},
    {@"Tempting Azure", 0.58, {{0.149, 154.5}, {0.094, 179.6}, {0.083, 229.9}}},
    {@"Happy Fisher", 0.58, {{0.102, 200.9}, {0.110, 234.4}, {0.146, 256.9}}},
    {@"Spiky Naga", 0.42, {{0.082, 280.9}, {0.083, 277.9}, {0.086, 280.7}}},
    {@"Strong Bliss", 0.58, {{0.131, 8.7}, {0.164, 9.4}, {0.145, 18.0}}},
  };
  static NSArray* presets;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray* out = [NSMutableArray array];
    for (const Row& r : rows) {
      // Points in preset order: primary (middle), colour 2 (start), colour 3 (end).
      NSMutableArray* pts = [NSMutableArray array];
      for (int k : {1, 0, 2}) {
        [pts addObject:@[ @(r.c[k][0]), @(r.c[k][1]) ]];
      }
      [out addObject:@{
        @"name" : r.name, @"scheme" : @(XNColorSchemeCustom), @"lightness" : @(r.L),
        @"points" : pts
      }];
    }
    presets = out;
  });
  return presets;
}

// 40 single colours (Monochromatic): 12 hues at a light, a vivid and a deep
// tone, plus four neutrals.
+ (NSArray<NSDictionary*>*)colorPresets {
  struct Row { double hue, chroma, L; };
  static const Row rows[] = {
    {25, 0.096, 0.82},
    {25, 0.150, 0.70},
    {25, 0.140, 0.52},
    {55, 0.100, 0.82},
    {55, 0.150, 0.70},
    {55, 0.122, 0.52},
    {85, 0.100, 0.82},
    {85, 0.136, 0.70},
    {85, 0.101, 0.52},
    {110, 0.100, 0.82},
    {110, 0.145, 0.70},
    {110, 0.108, 0.52},
    {140, 0.100, 0.82},
    {140, 0.150, 0.70},
    {140, 0.140, 0.52},
    {165, 0.100, 0.82},
    {165, 0.140, 0.70},
    {165, 0.104, 0.52},
    {195, 0.100, 0.82},
    {195, 0.113, 0.70},
    {195, 0.084, 0.52},
    {225, 0.100, 0.82},
    {225, 0.126, 0.70},
    {225, 0.094, 0.52},
    {255, 0.087, 0.82},
    {255, 0.150, 0.70},
    {255, 0.140, 0.52},
    {285, 0.089, 0.82},
    {285, 0.150, 0.70},
    {285, 0.140, 0.52},
    {315, 0.100, 0.82},
    {315, 0.150, 0.70},
    {315, 0.140, 0.52},
    {350, 0.100, 0.82},
    {350, 0.150, 0.70},
    {350, 0.140, 0.52},
    {260, 0.012, 0.92},
    {260, 0.012, 0.74},
    {260, 0.012, 0.54},
    {260, 0.012, 0.34}
  };
  static NSArray* presets;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray* out = [NSMutableArray array];
    NSInteger n = 1;
    for (const Row& r : rows) {
      [out addObject:@{
        @"name" : [NSString stringWithFormat:@"Colour %ld", (long)n++],
        @"scheme" : @(XNColorSchemeMonochromatic), @"hue" : @(r.hue),
        @"chroma" : @(r.chroma), @"lightness" : @(r.L), @"spread" : @0
      }];
    }
    presets = out;
  });
  return presets;
}

// One row: 10 vivid single colours, the 12 gradients, then the other 30
// single colours (light and deep tones, two more vivid hues, the neutrals).
+ (NSArray<NSDictionary*>*)orderedPresets {
  static NSArray* ordered;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSArray<NSDictionary*>* cols = [self colorPresets];
    // Colours are hue-major, three tones per hue (light, vivid, deep), then
    // the neutrals: the vivid tone of a hue is index 3h + 1.
    const int vividHues[10] = {0, 1, 2, 4, 5, 7, 8, 9, 10, 11};
    NSMutableIndexSet* picked = [NSMutableIndexSet indexSet];
    NSMutableArray* out = [NSMutableArray array];
    for (int h : vividHues) {
      [picked addIndex:3 * h + 1];
      [out addObject:cols[3 * h + 1]];
    }
    [out addObjectsFromArray:[self gradientPresets]];
    [cols enumerateObjectsUsingBlock:^(NSDictionary* c, NSUInteger i, BOOL*) {
      if (![picked containsIndex:i]) [out addObject:c];
    }];
    ordered = out;
  });
  return ordered;
}

// The preset's colours in scheme order (primary first).
+ (NSArray<NSColor*>*)colorsForPreset:(NSDictionary*)preset {
  NSMutableArray* colors = [NSMutableArray array];
  if (NSArray<NSArray<NSNumber*>*>* pts = preset[@"points"]) {
    for (NSArray<NSNumber*>* p in pts) {
      [colors addObject:ColorFromOKLCH([preset[@"lightness"] doubleValue], p[0].doubleValue,
                                       p[1].doubleValue * M_PI / 180)];
    }
    return colors;
  }
  XNColorScheme scheme = (XNColorScheme)[preset[@"scheme"] integerValue];
  double hue = [preset[@"hue"] doubleValue] * M_PI / 180;
  for (NSNumber* o in [self hueOffsetsForScheme:scheme spread:[preset[@"spread"] doubleValue]]) {
    [colors addObject:ColorFromOKLCH([preset[@"lightness"] doubleValue],
                                     [preset[@"chroma"] doubleValue], hue + o.doubleValue)];
  }
  return colors;
}

// Sets scheme, spread, primary hue/chroma and the shared lightness at once;
// the knobs glide and the selector follows (through onChange).
- (void)applyPreset:(NSDictionary*)preset {
  std::vector<NSPoint> from;
  for (NSUInteger i = 0; i < _lch.size(); ++i) {
    from.push_back([self unitPointAtIndex:i]);
  }
  _scheme = (XNColorScheme)[preset[@"scheme"] integerValue];
  if (NSArray<NSArray<NSNumber*>*>* pts = preset[@"points"]) {
    // Explicit point set (Custom scheme): no regeneration from the primary.
    _lch.clear();
    for (NSArray<NSNumber*>* p in pts) {
      _lch.push_back(OKLCH{[preset[@"lightness"] doubleValue], p[0].doubleValue,
                           p[1].doubleValue * M_PI / 180});
    }
    NSMutableArray* colors = [NSMutableArray array];
    for (NSUInteger i = 0; i < _lch.size(); ++i) {
      [colors addObject:[self colorForLCHAtIndex:i]];
    }
    _points = colors;
    _activeIndex = 0;
    [self syncSlider];
    [self startKnobGlideFrom:from];
    if (_onChange) {
      _onChange();
    }
    return;
  }
  double spread = [preset[@"spread"] doubleValue];
  if (spread > 0) {
    _spread = spread;
  }
  _lch.assign(1, OKLCH{[preset[@"lightness"] doubleValue], [preset[@"chroma"] doubleValue],
                       [preset[@"hue"] doubleValue] * M_PI / 180});
  _activeIndex = 0;
  [self regenerateFromPrimary];
  [self startKnobGlideFrom:from];
  if (_onChange) {
    _onChange();
  }
}

- (XNColorScheme)scheme {
  return _scheme;
}

- (CGFloat)schemeSpread {
  return _spread;
}

// Primary (point 0) keeps its hue/chroma; the others are rebuilt from it with
// the shared lightness. Chroma is shared across the scheme.
- (void)regenerateFromPrimary {
  NSArray<NSNumber*>* off = [XNColorDiscView hueOffsetsForScheme:_scheme spread:_spread];
  OKLCH primary = _lch[0];
  std::vector<OKLCH> next;
  for (NSNumber* o in off) {
    next.push_back({primary.L, primary.C, primary.h + o.doubleValue});
  }
  _lch = next;
  NSMutableArray* colors = [NSMutableArray array];
  for (NSUInteger i = 0; i < _lch.size(); ++i) {
    [colors addObject:[self colorForLCHAtIndex:i]];
  }
  _points = colors;
  _activeIndex = MIN(_activeIndex, (NSInteger)_points.count - 1);
  [self syncSlider];
  self.needsDisplay = YES;
}

- (void)setScheme:(XNColorScheme)scheme {
  if (scheme == XNColorSchemeCustom) {
    _scheme = scheme;
    self.needsDisplay = YES;
    return;
  }
  std::vector<NSPoint> from;
  for (NSUInteger i = 0; i < _lch.size(); ++i) {
    from.push_back([self unitPointAtIndex:i]);
  }
  _scheme = scheme;
  [self regenerateFromPrimary];
  [self startKnobGlideFrom:from];
  if (_onChange) {
    _onChange();
  }
}

// Knobs glide (polar: hue sweeps the short way, chroma blends) to their new
// places with the same ease-out as the selector pill; none with Reduce Motion.
- (void)startKnobGlideFrom:(std::vector<NSPoint>)from {
  if (ReduceMotion() || !self.window || from.empty()) {
    return;
  }
  _animFrom = from;
  _animStart = CACurrentMediaTime();
  [_animTimer invalidate];
  _animTimer = XNCommonTimer(self, 1.0 / 60, YES, ^(XNColorDiscView* me, NSTimer* t) {
    if (CACurrentMediaTime() - me->_animStart >= kSchemeGlide) {
      [t invalidate];
      me->_animFrom.clear();
      me->_animTimer = nil;
    }
    me.needsDisplay = YES;
  });
}

- (NSPoint)drawUnitPointAtIndex:(NSInteger)i {
  NSPoint to = [self unitPointAtIndex:i];
  if (_animFrom.empty()) {
    return to;
  }
  double t = std::min(1.0, (CACurrentMediaTime() - _animStart) / kSchemeGlide);
  double e = 1 - pow(1 - t, 3);
  NSPoint from = i < (NSInteger)_animFrom.size() ? _animFrom[i] : _animFrom[0];
  double r0 = hypot(from.x, from.y), r1 = hypot(to.x, to.y);
  double a0 = r0 > 1e-4 ? atan2(from.y, from.x) : atan2(to.y, to.x);
  double a1 = r1 > 1e-4 ? atan2(to.y, to.x) : a0;
  double d = fmod(a1 - a0, 2 * M_PI);
  if (d > M_PI) d -= 2 * M_PI;
  if (d < -M_PI) d += 2 * M_PI;
  double a = a0 + d * e, r = r0 + (r1 - r0) * e;
  return NSMakePoint(r * cos(a), r * sin(a));
}

// Derives the scheme of the current points from their hues relative to the
// first one (Custom when none fits).
- (void)detectScheme {
  _scheme = XNColorSchemeCustom;
  if (_lch.size() == 1) {
    _scheme = XNColorSchemeMonochromatic;
    return;
  }
  auto wrap = [](double a) {
    a = fmod(a, 2 * M_PI);
    return a < 0 ? a + 2 * M_PI : a;
  };
  const double tol = 4 * M_PI / 180;
  if (_lch.size() == 2) {
    if (fabs(wrap(_lch[1].h - _lch[0].h) - M_PI) < tol) {
      _scheme = XNColorSchemeComplementary;
    }
    return;
  }
  if (_lch.size() != 3) {
    return;
  }
  double a = wrap(_lch[1].h - _lch[0].h), b = wrap(_lch[2].h - _lch[0].h);
  if (fabs(a - 2 * M_PI / 3) < tol && fabs(b - 4 * M_PI / 3) < tol) {
    _scheme = XNColorSchemeTriadic;
    return;
  }
  // Split: 180 -/+ s. Analogous: +s / -s (s as a), symmetric around the primary.
  if (fabs((a + b) - 2 * M_PI) < tol * 2 && a < M_PI && b > M_PI &&
      a > 5 * M_PI / 180 && a < 90 * M_PI / 180) {
    _scheme = XNColorSchemeAnalogous;
    _spread = a * 180 / M_PI;
    return;
  }
  if (fabs((a + b) - 2 * M_PI) < tol * 2 && a > M_PI / 2 && a < M_PI &&
      b > M_PI && a < 175 * M_PI / 180) {
    _scheme = XNColorSchemeSplitComplementary;
    _spread = 180 - a * 180 / M_PI;
  }
}

+ (CGFloat)preferredHeight {
  return kDiscWheelTop + kDiscWheelDiameter + kDiscSliderGap + kDiscSliderHeight +
         kDiscBottomPad;
}

+ (NSColor*)colorForLightness:(CGFloat)lightness unitPoint:(NSPoint)p {
  CGFloat r = MIN(1.0, hypot(p.x, p.y));
  return ColorFromOKLCH(lightness, r * kDiscMaxChroma, atan2(p.y, p.x));
}

+ (NSColor*)colorWithOKLCHLightness:(CGFloat)L chroma:(CGFloat)C hue:(CGFloat)h {
  return ColorFromOKLCH(L, C, h);
}

+ (void)getOKLCHForColor:(NSColor*)color
               lightness:(CGFloat*)L
                  chroma:(CGFloat*)C
                     hue:(CGFloat*)h {
  OKLCH v = OKLCHFromColor(color);
  if (L) *L = v.L;
  if (C) *C = v.C;
  if (h) *h = v.h;
}

+ (NSPoint)unitPointForColor:(NSColor*)color {
  OKLCH v = OKLCHFromColor(color);
  CGFloat r = MIN(1.0, v.C / kDiscMaxChroma);
  return NSMakePoint(r * cos(v.h), r * sin(v.h));
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _bitmapLightnessKey = -1;
    _scheme = XNColorSchemeMonochromatic;
    _spread = 30;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Colour picker";
    self.accessibilityHelp =
        @"Drag the marker around the wheel to choose hue and chroma, and use "
        @"the lightness slider below it.";
    _slider = [[XNLightnessSlider alloc]
        initWithFrame:NSMakeRect(kDiscSliderInset, kDiscBottomPad,
                                 MAX(40, NSWidth(frame) - 2 * kDiscSliderInset),
                                 kDiscSliderHeight)];
    _slider.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    __weak XNColorDiscView* weakSelf = self;
    _slider.onChange = ^(CGFloat v) {
      [weakSelf setActiveLightness:v];
    };
    [self addSubview:_slider];
    // The default colour (a new Space's first pick): the logo tile blue
    // #213A69 (OKLCH 0.3545 / 0.0876 / 261.84), Monochromatic; the shared
    // Lightness slider starts at its L.
    self.points = @[ XNDefaultSpaceColor() ];
  }
  return self;
}

- (NSView*)lightnessSlider {
  return _slider;
}

- (NSColor*)colorForLCHAtIndex:(NSInteger)i {
  return ColorFromOKLCH(_lch[i].L, _lch[i].C, _lch[i].h);
}

- (void)syncSlider {
  if (_lch.empty()) {
    return;
  }
  const OKLCH& v = _lch[_activeIndex];
  _slider.value = v.L;
  _slider.hue = v.h;
  _slider.chroma = v.C;
}

- (NSArray<NSColor*>*)points {
  return _points;
}

- (void)setPoints:(NSArray<NSColor*>*)points {
  NSArray<NSColor*>* next = points.count ? [points copy] : @[ NSColor.whiteColor ];
  if (next.count > 3) {
    next = [next subarrayWithRange:NSMakeRange(0, 3)];
  }
  std::vector<OKLCH> lch;
  BOOL used[8] = {NO};
  BOOL anyKept = NO;
  double keptL = 0;
  for (NSUInteger i = 0; i < next.count; ++i) {
    NSInteger old = -1;  // Same colour as an earlier point: keep its request.
    for (NSUInteger j = 0; j < _lch.size() && j < _points.count; ++j) {
      if ([_points[j] isEqual:next[i]] && !used[j]) {
        old = j;
        break;
      }
    }
    if (old >= 0) {
      used[old] = YES;
      anyKept = YES;
      keptL = _lch[old].L;
      lch.push_back(_lch[old]);
      continue;
    }
    OKLCH v = OKLCHFromColor(next[i]);
    if (v.C < 1e-4) {
      v.h = i < _lch.size() ? _lch[i].h : 0;  // Grey: no hue of its own.
      v.C = 0;
    }
    lch.push_back(v);
  }
  // All points share one lightness: an earlier point's when any is kept,
  // else the average of the loaded colours. Hue and chroma stay per point.
  double shared = 0;
  if (anyKept) {
    shared = keptL;
  } else {
    for (const OKLCH& v : lch) {
      shared += v.L;
    }
    shared /= lch.size();
  }
  for (OKLCH& v : lch) {
    v.L = shared;
  }
  _lch = lch;
  NSMutableArray* colors = [NSMutableArray array];
  for (NSUInteger i = 0; i < _lch.size(); ++i) {
    [colors addObject:[self colorForLCHAtIndex:i]];
  }
  _points = colors;
  _activeIndex = MIN(_activeIndex, (NSInteger)_points.count - 1);
  [self detectScheme];
  [self syncSlider];
  self.needsDisplay = YES;
}

- (void)setActiveIndex:(NSInteger)index {
  _activeIndex = MAX(0, MIN(index, (NSInteger)_points.count - 1));
  [self syncSlider];
  self.needsDisplay = YES;
}

- (CGFloat)activeLightness {
  return _lch[_activeIndex].L;
}

// One lightness for every point: the slider sets it for all of them. Hue and
// chroma, hence the knob positions, do not change.
- (void)setActiveLightness:(CGFloat)L {
  CGFloat shared = std::min<CGFloat>(1, std::max<CGFloat>(0, L));
  NSMutableArray* next = [NSMutableArray array];
  for (NSUInteger i = 0; i < _lch.size(); ++i) {
    _lch[i].L = shared;
    [next addObject:[self colorForLCHAtIndex:i]];
  }
  _points = next;
  if (_slider.value != shared) {
    _slider.value = shared;
  }
  _slider.hue = _lch[_activeIndex].h;
  _slider.chroma = _lch[_activeIndex].C;
  self.needsDisplay = YES;
  if (_onChange) {
    _onChange();
  }
}

- (BOOL)isFlipped {
  return NO;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (CGFloat)discRadius {
  return MIN(kDiscWheelDiameter / 2, (NSWidth(self.bounds) - 16) / 2);
}

- (NSPoint)discCenter {
  return NSMakePoint(NSMidX(self.bounds),
                     NSHeight(self.bounds) - kDiscWheelTop - [self discRadius]);
}

- (NSPoint)viewPointForUnit:(NSPoint)u {
  NSPoint c = [self discCenter];
  CGFloat R = [self discRadius];
  return NSMakePoint(c.x + u.x * R, c.y + u.y * R);
}

- (NSPoint)unitForViewPoint:(NSPoint)p {
  NSPoint c = [self discCenter];
  CGFloat R = [self discRadius];
  NSPoint u = NSMakePoint((p.x - c.x) / R, (p.y - c.y) / R);
  CGFloat len = hypot(u.x, u.y);
  if (len > 1) {
    u.x /= len;
    u.y /= len;
  }
  return u;
}

// Knob position: the requested hue (angle) and chroma (radius). Never snapped
// to the gamut edge and independent of lightness; only the colour is mapped.
- (NSPoint)unitPointAtIndex:(NSInteger)i {
  const OKLCH& v = _lch[i];
  CGFloat r = MIN(1.0, v.C / kDiscMaxChroma);
  return NSMakePoint(r * cos(v.h), r * sin(v.h));
}

- (NSPoint)centerOfPuckAtIndex:(NSInteger)index {
  return [self viewPointForUnit:[self unitPointAtIndex:index]];
}

// Free for Custom point sets. In a scheme the set moves as one: the primary
// rotates everything (offsets kept); a secondary of Analogous / Split changes
// the spread symmetrically, one of Complementary / Triadic rotates the set.
// Chroma is shared by the whole scheme and follows the dragged knob's radius.
- (void)moveActivePuckToUnitPoint:(NSPoint)p {
  CGFloat len = hypot(p.x, p.y);
  if (len > 1) {
    p = NSMakePoint(p.x / len, p.y / len);
    len = 1;
  }
  double C = len * kDiscMaxChroma;
  if (_scheme == XNColorSchemeCustom) {
    OKLCH& v = _lch[_activeIndex];
    v.C = C;
    if (len > 1e-4) {
      v.h = atan2(p.y, p.x);
    }
    NSMutableArray* next = [_points mutableCopy];
    next[_activeIndex] = [self colorForLCHAtIndex:_activeIndex];
    _points = next;
  } else {
    double h = len > 1e-4 ? atan2(p.y, p.x) : _lch[_activeIndex].h;
    NSArray<NSNumber*>* off = [XNColorDiscView hueOffsetsForScheme:_scheme spread:_spread];
    double primaryHue = _lch[0].h;
    if (_activeIndex == 0 || len <= 1e-4) {
      primaryHue = _activeIndex == 0 ? h : primaryHue;
    } else if (_scheme == XNColorSchemeAnalogous || _scheme == XNColorSchemeSplitComplementary) {
      double o = fmod(h - primaryHue, 2 * M_PI);
      if (o < 0) o += 2 * M_PI;
      double s;
      if (_scheme == XNColorSchemeAnalogous) {
        s = _activeIndex == 1 ? (o < M_PI ? o : o - 2 * M_PI) : (o > M_PI ? 2 * M_PI - o : -o);
        _spread = std::min(90.0, std::max(10.0, s * 180 / M_PI));
      } else {
        s = _activeIndex == 1 ? M_PI - o : o - M_PI;
        _spread = std::min(80.0, std::max(10.0, s * 180 / M_PI));
      }
    } else {
      primaryHue = h - [off[_activeIndex] doubleValue];
    }
    _lch[0].h = primaryHue;
    _lch[0].C = C;
    [self regenerateFromPrimary];
  }
  _slider.hue = _lch[_activeIndex].h;
  _slider.chroma = _lch[_activeIndex].C;
  self.needsDisplay = YES;
  if (_onChange) {
    _onChange();
  }
}

- (void)mouseDown:(NSEvent*)event {
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  NSInteger hit = -1;
  CGFloat best = kDiscPuckRadius + 3;
  for (NSInteger i = 0; i < (NSInteger)_points.count; ++i) {
    NSPoint c = [self centerOfPuckAtIndex:i];
    CGFloat d = hypot(c.x - p.x, c.y - p.y);
    if (d <= best) {
      best = d;
      hit = i;
    }
  }
  if (hit >= 0) {
    self.activeIndex = hit;
    _dragging = YES;
    if (_onChange) {
      _onChange();
    }
    return;
  }
  NSPoint c = [self discCenter];
  if (hypot(p.x - c.x, p.y - c.y) <= [self discRadius] + 2) {
    _dragging = YES;
    [self moveActivePuckToUnitPoint:[self unitForViewPoint:p]];
  }
}

- (void)mouseDragged:(NSEvent*)event {
  if (_dragging) {
    [self moveActivePuckToUnitPoint:
              [self unitForViewPoint:[self convertPoint:event.locationInWindow
                                               fromView:nil]]];
  }
}

- (void)mouseUp:(NSEvent*)event {
  _dragging = NO;
}

// The wheel at the active lightness, cached until the lightness or size
// changes. Out-of-gamut points show the gamut-clamped colour.
- (NSBitmapImageRep*)bitmapForDiameter:(CGFloat)diameter scale:(CGFloat)scale {
  NSInteger px = MAX(1, (NSInteger)ceil(diameter * scale));
  double L = _lch.empty() ? 0.7 : _lch[_activeIndex].L;
  NSInteger key = lround(L * 1000);
  if (_bitmap && _bitmap.pixelsWide == px && _bitmapLightnessKey == key) {
    return _bitmap;
  }
  L = key / 1000.0;
  double maxC[kHueBins + 1];
  for (int i = 0; i <= kHueBins; ++i) {
    maxC[i] = MaxChromaInGamut(L, 2 * M_PI * i / kHueBins - M_PI);
  }
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:NULL
                    pixelsWide:px
                    pixelsHigh:px
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSCalibratedRGBColorSpace
                   bytesPerRow:px * 4
                  bitsPerPixel:32];
  uint8_t* data = rep.bitmapData;
  CGFloat half = px / 2.0;
  for (NSInteger y = 0; y < px; ++y) {
    for (NSInteger x = 0; x < px; ++x) {
      double ux = (x + 0.5 - half) / half;
      double uy = (half - (y + 0.5)) / half;
      double len = hypot(ux, uy);
      uint8_t* o = data + y * rep.bytesPerRow + x * 4;
      // Feather the rim over ~1px; the draw clip is antialiased as well.
      double cover = std::min(1.0, std::max(0.0, (1 - len) * half + 0.5));
      if (cover <= 0) {
        o[0] = o[1] = o[2] = o[3] = 0;
        continue;
      }
      double h = atan2(uy, ux);
      double f = (h + M_PI) / (2 * M_PI) * kHueBins;
      int i0 = std::min(kHueBins - 1, (int)f);
      double t = f - i0;
      double mc = maxC[i0] * (1 - t) + maxC[i0 + 1] * t;
      double rgb[3];
      SRGBFromOKLCH(L, std::min(len, 1.0) * kDiscMaxChroma, h, rgb, mc);
      o[0] = (uint8_t)lround(rgb[0] * 255);
      o[1] = (uint8_t)lround(rgb[1] * 255);
      o[2] = (uint8_t)lround(rgb[2] * 255);
      o[3] = (uint8_t)lround(cover * 255);
    }
  }
  rep.size = NSMakeSize(diameter, diameter);
  NSBitmapImageRep* tagged =
      [rep bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
  _bitmap = tagged ?: rep;
  _bitmapLightnessKey = key;
  return _bitmap;
}

- (NSColor*)renderedColorAtUnitPoint:(NSPoint)p {
  NSBitmapImageRep* rep = [self bitmapForDiameter:[self discRadius] * 2 scale:2];
  CGFloat half = rep.pixelsWide / 2.0;
  NSInteger x = MAX(0, MIN(rep.pixelsWide - 1, (NSInteger)(half + p.x * half)));
  NSInteger y = MAX(0, MIN(rep.pixelsHigh - 1, (NSInteger)(half - p.y * half)));
  return [rep colorAtX:x y:y];
}

- (void)drawRect:(NSRect)dirty {
  NSPoint c = [self discCenter];
  CGFloat R = [self discRadius];
  CGFloat scale = MAX(2.0, self.window.backingScaleFactor);
  NSBitmapImageRep* rep = [self bitmapForDiameter:R * 2 scale:scale];
  NSRect discRect = NSMakeRect(c.x - R, c.y - R, R * 2, R * 2);
  NSGraphicsContext.currentContext.shouldAntialias = YES;
  NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
  [NSGraphicsContext saveGraphicsState];
  [[NSBezierPath bezierPathWithOvalInRect:discRect] addClip];
  [rep drawInRect:discRect
          fromRect:NSZeroRect
         operation:NSCompositingOperationSourceOver
          fraction:1
    respectFlipped:YES
             hints:@{NSImageHintInterpolation : @(NSImageInterpolationHigh)}];
  [NSGraphicsContext restoreGraphicsState];
  NSBezierPath* rim = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(discRect, 0.5, 0.5)];
  [[NSColor colorWithWhite:0.5 alpha:0.35] setStroke];
  rim.lineWidth = 1;
  [rim stroke];

  // Harmony diagram lines between the knobs (antialiased, subtle).
  if (_points.count > 1) {
    // Analogous is a chain side - primary - side, not a closed triangle.
    BOOL chain = _scheme == XNColorSchemeAnalogous && _points.count == 3;
    NSInteger order[3] = {chain ? 1 : 0, chain ? 0 : 1, 2};
    NSBezierPath* lines = [NSBezierPath bezierPath];
    for (NSInteger n = 0; n < (NSInteger)_points.count; ++n) {
      NSPoint k = [self viewPointForUnit:[self drawUnitPointAtIndex:order[n]]];
      n == 0 ? [lines moveToPoint:k] : [lines lineToPoint:k];
    }
    if (_points.count > 2 && !chain) {
      [lines closePath];
    }
    lines.lineWidth = 1.25;
    lines.lineJoinStyle = NSLineJoinStyleRound;
    [NSGraphicsContext saveGraphicsState];
    NSShadow* glow = [[NSShadow alloc] init];
    glow.shadowColor = [NSColor colorWithWhite:0 alpha:0.35];
    glow.shadowBlurRadius = 1.5;
    glow.shadowOffset = NSZeroSize;
    [glow set];
    [[NSColor.labelColor colorWithAlphaComponent:0.6] setStroke];
    [lines stroke];
    [NSGraphicsContext restoreGraphicsState];
  }
  for (NSInteger i = (NSInteger)_points.count - 1; i >= 0; --i) {
    if (i != _activeIndex) {
      [self drawPuck:i active:NO];
    }
  }
  [self drawPuck:_activeIndex active:YES];
}

- (void)drawPuck:(NSInteger)i active:(BOOL)active {
  NSPoint p = [self viewPointForUnit:[self drawUnitPointAtIndex:i]];
  // The primary (point 0) is the larger knob.
  CGFloat r = i == 0 ? kDiscPuckRadius : kDiscPuckRadius - 3;
  NSRect rect = NSMakeRect(p.x - r, p.y - r, r * 2, r * 2);
  NSShadow* shadow = [[NSShadow alloc] init];
  shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.4];
  shadow.shadowBlurRadius = 3;
  shadow.shadowOffset = NSMakeSize(0, -1);
  [NSGraphicsContext saveGraphicsState];
  [shadow set];
  [NSColor.whiteColor setFill];
  [[NSBezierPath bezierPathWithOvalInRect:rect] fill];
  [NSGraphicsContext restoreGraphicsState];
  NSRect inner = NSInsetRect(rect, 2.5, 2.5);
  [_points[i] setFill];
  [[NSBezierPath bezierPathWithOvalInRect:inner] fill];
  if (active) {
    [[NSColor colorWithWhite:0 alpha:0.55] setStroke];
    NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(rect, -1.5, -1.5)];
    ring.lineWidth = 1.5;
    [ring stroke];
  }
}

@end

#pragma mark Customize Space panel

namespace {
constexpr CGFloat kPanelWidth = 300;
constexpr CGFloat kPanelPad = 16;
constexpr NSInteger kMaxPoints = 3;
}  // namespace

namespace {

NSArray<NSString*>* SchemeNames() {
  return @[
    @"Monochromatic", @"Complementary", @"Split-Complementary", @"Analogous", @"Triadic"
  ];
}

// Template glyph: dots on an imaginary circle joined by thin lines, no outline.
NSImage* SchemeIcon(XNColorScheme scheme) {
  NSArray<NSNumber*>* off = [XNColorDiscView
      hueOffsetsForScheme:scheme
                   spread:scheme == XNColorSchemeAnalogous ? 75 : 30];  // Icon only: wider
  NSImage* img = [NSImage imageWithSize:NSMakeSize(20, 16)
                                flipped:NO
                         drawingHandler:^BOOL(NSRect r) {
    NSPoint c = NSMakePoint(NSMidX(r), NSMidY(r));
    CGFloat R = scheme == XNColorSchemeAnalogous ? 9 : 5.5;  // Analogous: wide arc.
    NSMutableArray<NSValue*>* pts = [NSMutableArray array];
    for (NSNumber* o in off) {
      CGFloat a = M_PI / 2 + M_PI / 4 + o.doubleValue;  // Turned 45 degrees.
      [pts addObject:[NSValue valueWithPoint:NSMakePoint(c.x + R * cos(a), c.y + R * sin(a))]];
    }
    // Optical centring: the glyph's bounding box (dot centres) sits at the
    // icon centre, whatever the scheme (a lone dot, an arc, a triangle).
    CGFloat minX = 1e9, maxX = -1e9, minY = 1e9, maxY = -1e9;
    for (NSValue* v in pts) {
      minX = std::min(minX, v.pointValue.x);
      maxX = std::max(maxX, v.pointValue.x);
      minY = std::min(minY, v.pointValue.y);
      maxY = std::max(maxY, v.pointValue.y);
    }
    CGFloat dx = c.x - (minX + maxX) / 2, dy = c.y - (minY + maxY) / 2;
    for (NSUInteger i = 0; i < pts.count; ++i) {
      NSPoint q = pts[i].pointValue;
      pts[i] = [NSValue valueWithPoint:NSMakePoint(q.x + dx, q.y + dy)];
    }
    [NSColor.blackColor setStroke];
    [NSColor.blackColor setFill];
    if (pts.count > 1) {
      // Analogous is a chain side - primary - side, not a closed triangle.
      BOOL chain = scheme == XNColorSchemeAnalogous && pts.count == 3;
      NSUInteger order[3] = {chain ? 1u : 0u, chain ? 0u : 1u, 2u};
      NSBezierPath* line = [NSBezierPath bezierPath];
      for (NSUInteger k = 0; k < pts.count; ++k) {
        NSPoint q = pts[order[k]].pointValue;
        k == 0 ? [line moveToPoint:q] : [line lineToPoint:q];
      }
      if (pts.count > 2 && !chain) {
        [line closePath];
      }
      line.lineWidth = 1;
      [line stroke];
    }
    for (NSUInteger i = 0; i < pts.count; ++i) {
      NSPoint p = pts[i].pointValue;
      CGFloat d = i == 0 ? 2.3 : 1.7;
      [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - d, p.y - d, d * 2, d * 2)] fill];
    }
    return YES;
  }];
  [img setTemplate:YES];
  return img;
}

NSArray<NSImage*>* SchemeIcons() {
  NSMutableArray* icons = [NSMutableArray array];
  for (NSInteger i = 0; i < 5; ++i) {
    NSImage* img = SchemeIcon((XNColorScheme)i);
    img.accessibilityDescription = SchemeNames()[i];
    [icons addObject:img];
  }
  return icons;
}

// Template glyphs of the text colour toggle: an "A" in a disc. Dark text: a
// solid disc with the letter knocked out (ink); light text: a ring around a
// solid letter.
NSArray<NSImage*>* TextStyleIcons() {
  NSMutableArray* icons = [NSMutableArray array];
  for (NSInteger i = 0; i < 2; ++i) {
    const BOOL dark = i == 0;
    NSImage* img = [NSImage imageWithSize:NSMakeSize(20, 16)
                                  flipped:NO
                           drawingHandler:^BOOL(NSRect r) {
      NSRect disc = NSMakeRect(NSMidX(r) - 7, NSMidY(r) - 7, 14, 14);
      NSFont* font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightBold];
      NSDictionary* attrs = @{NSFontAttributeName : font, NSForegroundColorAttributeName : NSColor.blackColor};
      NSSize ts = [@"A" sizeWithAttributes:attrs];
      NSPoint at = NSMakePoint(NSMidX(disc) - ts.width / 2, NSMidY(disc) - ts.height / 2);
      if (dark) {
        [NSColor.blackColor setFill];
        [[NSBezierPath bezierPathWithOvalInRect:disc] fill];
        [NSGraphicsContext.currentContext saveGraphicsState];
        NSGraphicsContext.currentContext.compositingOperation = NSCompositingOperationDestinationOut;
        [@"A" drawAtPoint:at withAttributes:attrs];
        [NSGraphicsContext.currentContext restoreGraphicsState];
      } else {
        [NSColor.blackColor setStroke];
        NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(disc, 0.6, 0.6)];
        ring.lineWidth = 1.2;
        [ring stroke];
        [@"A" drawAtPoint:at withAttributes:attrs];
      }
      return YES;
    }];
    [img setTemplate:YES];
    [icons addObject:img];
  }
  return icons;
}

NSArray<NSString*>* TextStyleNames() {
  return @[ @"Dark text", @"Light text" ];
}

}  // namespace

// ---- Scheme selector: rounded track, 5 icon buttons, a pill that glides.

namespace {
constexpr CGFloat kSchemeCellW = 34;
constexpr CGFloat kSchemeH = 28;
constexpr CGFloat kSchemeInset = 2;
}  // namespace

@interface XNSchemeRadio : NSAccessibilityElement
@property(nonatomic, copy) void (^onPress)(void);
@end
@implementation XNSchemeRadio
- (BOOL)accessibilityPerformPress {
  if (_onPress) {
    _onPress();
  }
  return YES;
}
@end

@implementation XNSchemeSelector {
  NSInteger _selected;
  NSInteger _hover;
  NSInteger _pressed;
  CALayer* _pill;
  CALayer* _hoverLayer;
  NSMutableArray<CALayer*>* _iconLayers;
  NSArray<NSImage*>* _icons;
  NSArray<XNSchemeRadio*>* _radios;
  NSColor* _tint;
  NSInteger _count;
  NSArray<NSString*>* _names;
}

- (instancetype)initWithFrame:(NSRect)frame {
  return [self initWithFrame:frame icons:SchemeIcons() names:SchemeNames() label:@"Colour scheme"];
}

- (instancetype)initWithFrame:(NSRect)frame
                        icons:(NSArray<NSImage*>*)icons
                        names:(NSArray<NSString*>*)names
                        label:(NSString*)label {
  frame.size = NSMakeSize(kSchemeCellW * icons.count + 2 * kSchemeInset, kSchemeH);
  if ((self = [super initWithFrame:frame])) {
    _selected = 0;
    _hover = -1;
    _pressed = -1;
    _icons = icons;
    _names = names;
    _count = (NSInteger)icons.count;
    self.wantsLayer = YES;
    self.layer.cornerRadius = kSchemeH / 2;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    _hoverLayer = [CALayer layer];
    _hoverLayer.cornerRadius = (kSchemeH - 2 * kSchemeInset) / 2;
    _hoverLayer.opacity = 0;
    [self.layer addSublayer:_hoverLayer];
    _pill = [CALayer layer];
    _pill.cornerRadius = (kSchemeH - 2 * kSchemeInset) / 2;
    [self.layer addSublayer:_pill];
    _iconLayers = [NSMutableArray array];
    NSMutableArray* radios = [NSMutableArray array];
    for (NSInteger i = 0; i < _count; ++i) {
      CALayer* icon = [CALayer layer];
      icon.frame = [self iconRectForIndex:i];
      CALayer* mask = [CALayer layer];
      mask.frame = icon.bounds;
      mask.contentsScale = 2;
      NSRect r = NSMakeRect(0, 0, 40, 32);
      CGImageRef cg = [_icons[i] CGImageForProposedRect:&r context:nil hints:nil];
      mask.contents = (__bridge id)cg;
      icon.mask = mask;
      [self.layer addSublayer:icon];
      [_iconLayers addObject:icon];
      [self addToolTipRect:[self cellRectForIndex:i] owner:self userData:(void*)(intptr_t)i];
      XNSchemeRadio* radio = [[XNSchemeRadio alloc] init];
      radio.accessibilityRole = NSAccessibilityRadioButtonRole;
      radio.accessibilityLabel = _names[i];
      radio.accessibilityParent = self;
      radio.accessibilityFrameInParentSpace = [self cellRectForIndex:i];
      __weak XNSchemeSelector* weak = self;
      radio.onPress = ^{
        [weak chooseSegment:i];
      };
      [radios addObject:radio];
    }
    _radios = radios;
    self.accessibilityRole = NSAccessibilityRadioGroupRole;
    self.accessibilityLabel = label;
    self.focusRingType = NSFocusRingTypeDefault;
    [self layoutSelectionAnimated:NO];
    [self applyColors];
    NSTrackingArea* ta = [[NSTrackingArea alloc]
        initWithRect:self.bounds
             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                     NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:ta];
  }
  return self;
}

- (NSRect)cellRectForIndex:(NSInteger)i {
  return NSMakeRect(kSchemeInset + i * kSchemeCellW, kSchemeInset, kSchemeCellW,
                    kSchemeH - 2 * kSchemeInset);
}

- (NSRect)iconRectForIndex:(NSInteger)i {
  NSRect c = [self cellRectForIndex:i];
  return NSMakeRect(NSMidX(c) - 10, NSMidY(c) - 8, 20, 16);
}

- (NSInteger)segmentCount {
  return _count;
}

- (NSImage*)imageForSegment:(NSInteger)i {
  return _icons[i];
}

- (NSString*)labelForSegment:(NSInteger)i {
  return @"";  // Icons only.
}

- (NSString*)toolTipForSegment:(NSInteger)i {
  return _names[i];
}

- (NSString*)view:(NSView*)view
    stringForToolTip:(NSToolTipTag)tag
               point:(NSPoint)point
            userData:(void*)data {
  return _names[(NSInteger)(intptr_t)data];
}

- (NSArray*)accessibilityChildren {
  return _radios;
}

- (NSInteger)selectedSegment {
  return _selected;
}

- (void)setSelectedSegment:(NSInteger)i {
  if (i == _selected) {
    return;
  }
  _selected = i;
  [self layoutSelectionAnimated:YES];
}

- (NSColor*)tintColor {
  return _tint;
}

- (void)setTintColor:(NSColor*)tint {
  _tint = tint;
  [self applyColors];
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (BOOL)isFlipped {
  return NO;
}

- (void)drawFocusRingMask {
  [[NSBezierPath bezierPathWithRoundedRect:self.bounds
                                   xRadius:kSchemeH / 2
                                   yRadius:kSchemeH / 2] fill];
}

- (NSRect)focusRingMaskBounds {
  return self.bounds;
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self applyColors];
}

// Colours resolved for the current appearance. The layers animate colour
// changes themselves, which cross-fades the icon tints.
- (void)applyColors {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    BOOL tinted = _tint != nil;
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.08].CGColor;
    _pill.backgroundColor = (tinted ? _tint : [NSColor.labelColor colorWithAlphaComponent:0.16])
                                .CGColor;
    _hoverLayer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.1].CGColor;
    NSColor* onPill = NSColor.labelColor;
    if (tinted) {
      NSColor* t = [_tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      onPill = t.brightnessComponent > 0.62 && t.saturationComponent < 0.8 ? NSColor.blackColor
                                                                              : NSColor.whiteColor;
    }
    for (NSInteger i = 0; i < _count; ++i) {
      _iconLayers[i].backgroundColor =
          (i == _selected ? onPill : XNPopupSecondaryTextColor()).CGColor;
    }
  }];
}

- (void)layoutSelectionAnimated:(BOOL)animated {
  BOOL animate = animated && !ReduceMotion() && self.window;
  [CATransaction begin];
  if (animate) {
    [CATransaction setAnimationDuration:kSchemeGlide];
    [CATransaction
        setAnimationTimingFunction:[CAMediaTimingFunction functionWithControlPoints:0.2:0.9:0.3:1.0]];
  } else {
    [CATransaction setDisableActions:YES];
  }
  _pill.hidden = _selected < 0;
  if (_selected >= 0) {
    _pill.frame = [self cellRectForIndex:_selected];
  }
  [self applyColors];
  [CATransaction commit];
  self.accessibilityValue = _selected >= 0 ? _names[_selected] : nil;
  for (NSInteger i = 0; i < _count; ++i) {
    _radios[i].accessibilityValue = @(i == _selected);
  }
  self.needsDisplay = YES;
}

- (NSInteger)indexForPoint:(NSPoint)p {
  NSInteger i = (NSInteger)floor((p.x - kSchemeInset) / kSchemeCellW);
  return i >= 0 && i < _count && p.y >= 0 && p.y <= kSchemeH ? i : -1;
}

- (void)setHover:(NSInteger)i pressed:(BOOL)pressed {
  _hover = i;
  [CATransaction begin];
  [CATransaction setAnimationDuration:0.12];
  if (i >= 0 && i != _selected) {
    _hoverLayer.frame = [self cellRectForIndex:i];
    _hoverLayer.opacity = pressed ? 1 : 0.55;
  } else {
    _hoverLayer.opacity = 0;
  }
  [CATransaction commit];
}

- (void)mouseEntered:(NSEvent*)e {
  [self mouseMoved:e];
}

- (void)mouseMoved:(NSEvent*)e {
  [self setHover:[self indexForPoint:[self convertPoint:e.locationInWindow fromView:nil]]
         pressed:NO];
}

- (void)mouseExited:(NSEvent*)e {
  [self setHover:-1 pressed:NO];
}

- (void)mouseDown:(NSEvent*)e {
  _pressed = [self indexForPoint:[self convertPoint:e.locationInWindow fromView:nil]];
  [self setHover:_pressed pressed:YES];
}

- (void)mouseDragged:(NSEvent*)e {
  NSInteger i = [self indexForPoint:[self convertPoint:e.locationInWindow fromView:nil]];
  [self setHover:i == _pressed ? i : -1 pressed:i == _pressed];
}

- (void)mouseUp:(NSEvent*)e {
  NSInteger i = [self indexForPoint:[self convertPoint:e.locationInWindow fromView:nil]];
  NSInteger pressed = _pressed;
  _pressed = -1;
  [self setHover:i pressed:NO];
  if (i >= 0 && i == pressed) {
    [self chooseSegment:i];
  }
}

- (void)chooseSegment:(NSInteger)i {
  self.selectedSegment = i;
  [self sendAction:self.action to:self.target];
}

- (void)keyDown:(NSEvent*)e {
  NSString* k = e.charactersIgnoringModifiers;
  NSInteger cur = _selected < 0 ? 0 : _selected;
  if (k.length && [k characterAtIndex:0] == NSLeftArrowFunctionKey && cur > 0) {
    [self chooseSegment:cur - 1];
  } else if (k.length && [k characterAtIndex:0] == NSRightArrowFunctionKey &&
             cur < _count - 1) {
    [self chooseSegment:cur + 1];
  } else if ([k isEqualToString:@" "] && _selected < 0) {
    [self chooseSegment:0];
  } else {
    [super keyDown:e];
  }
}

@end

// ---- Swatch strip for the colour presets (gradient chips or single dots),
// one row holding every swatch; XNSwatchCarousel pages it.

@implementation XNSwatchGridView {
  NSInteger _hover;
  NSInteger _pressed;
  NSArray<XNSchemeRadio*>* _radios;
  std::vector<CGFloat> _scale;  // Current per-swatch scale (hover / press).
  NSTimer* _scaleTimer;
}

// Target scale: 1.18 hovered, 0.94 pressed, else 1.
- (CGFloat)targetScaleForIndex:(NSInteger)i {
  if (i != _hover) {
    return 1;
  }
  return i == _pressed ? 0.94 : 1.18;
}

// Eases every swatch toward its target scale in about 0.15s (a frame lerp
// of 0.3 at 60fps is an ease-out); with Reduce Motion it jumps.
- (void)animateScales {
  _scale.resize(_items.count, 1);
  BOOL moving = NO;
  for (NSInteger i = 0; i < (NSInteger)_scale.size(); ++i) {
    CGFloat target = [self targetScaleForIndex:i];
    if (ReduceMotion()) {
      _scale[i] = target;
    } else if (fabs(_scale[i] - target) > 0.004) {
      _scale[i] += (target - _scale[i]) * 0.3;
      moving = YES;
    } else {
      _scale[i] = target;
    }
  }
  self.needsDisplay = YES;
  if (moving && !_scaleTimer) {
    _scaleTimer = XNCommonTimer(self, 1.0 / 60, YES, ^(XNSwatchGridView* me, NSTimer*) {
      [me animateScales];
    });
  } else if (!moving && _scaleTimer) {
    [_scaleTimer invalidate];
    _scaleTimer = nil;
  }
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _hover = -1;
    _pressed = -1;
    _selectedIndex = -1;
    self.accessibilityRole = NSAccessibilityRadioGroupRole;
    [self addTrackingArea:[[NSTrackingArea alloc]
                              initWithRect:NSZeroRect
                                   options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                           NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                     owner:self
                                  userInfo:nil]];
  }
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (NSInteger)itemCount {
  return (NSInteger)_items.count;
}

// One shape for every swatch: a rounded chip. 6 per page in the carousel's
// 224pt clip: 28pt chips on a 36pt pitch (8pt apart), starting 8pt in. The
// next page's first chip then starts exactly at the clip's edge (hidden) and
// the page's own first and last chips keep 8pt of room for the hover scale-up
// (+2.5pt) and the selection ring (about 4pt out), so nothing is cut off.
- (NSSize)itemSize {
  return NSMakeSize(28, 28);
}

- (CGFloat)gap {
  return 8;
}

+ (CGFloat)edgeInset {
  return 8;
}

- (CGFloat)stride {
  return [self itemSize].width + [self gap];
}

+ (CGFloat)rowHeight {
  return 28 + 2 * 10;  // 10pt above and below for the hover scale-up and the ring.
}

- (NSRect)rectForIndex:(NSInteger)i {
  NSSize sz = [self itemSize];
  return NSMakeRect([XNSwatchGridView edgeInset] + i * [self stride], 10, sz.width, sz.height);
}

- (void)setItems:(NSArray<NSArray<NSColor*>*>*)items {
  _items = [items copy];
  NSMutableArray* radios = [NSMutableArray array];
  for (NSUInteger i = 0; i < _items.count; ++i) {
    XNSchemeRadio* r = [[XNSchemeRadio alloc] init];
    r.accessibilityRole = NSAccessibilityRadioButtonRole;
    r.accessibilityParent = self;
    __weak XNSwatchGridView* weak = self;
    r.onPress = ^{
      [weak pickItemAtIndex:(NSInteger)i];
    };
    [radios addObject:r];
  }
  _radios = radios;
  [self setFrameSize:NSMakeSize([XNSwatchGridView edgeInset] + _items.count * [self stride],
                                [XNSwatchGridView rowHeight])];
  self.needsDisplay = YES;
}

- (void)setNames:(NSArray<NSString*>*)names {
  _names = [names copy];
  for (NSUInteger i = 0; i < _radios.count && i < names.count; ++i) {
    _radios[i].accessibilityLabel = names[i];
  }
}

- (void)setSelectedIndex:(NSInteger)i {
  if (i == _selectedIndex) {
    return;
  }
  _selectedIndex = i;
  for (NSUInteger k = 0; k < _radios.count; ++k) {
    _radios[k].accessibilityValue = @((NSInteger)k == i);
  }
  self.needsDisplay = YES;
}

- (NSArray*)accessibilityChildren {
  for (NSUInteger i = 0; i < _radios.count; ++i) {
    _radios[i].accessibilityFrameInParentSpace = [self rectForIndex:i];
  }
  return _radios;
}

- (NSInteger)indexForPoint:(NSPoint)p {
  for (NSInteger i = 0; i < (NSInteger)_items.count; ++i) {
    if (NSPointInRect(p, NSInsetRect([self rectForIndex:i], -3, -3))) {
      return i;
    }
  }
  return -1;
}

- (void)pickItemAtIndex:(NSInteger)i {
  if (i >= 0 && i < (NSInteger)_items.count && _onPick) {
    _onPick(i);
  }
}

- (void)mouseMoved:(NSEvent*)e {
  NSInteger i = [self indexForPoint:[self convertPoint:e.locationInWindow fromView:nil]];
  if (i != _hover) {
    _hover = i;
    [self animateScales];
  }
}

- (void)mouseEntered:(NSEvent*)e {
  [self mouseMoved:e];
}

- (void)mouseExited:(NSEvent*)e {
  _hover = -1;
  [self animateScales];
}

- (void)mouseDown:(NSEvent*)e {
  _pressed = [self indexForPoint:[self convertPoint:e.locationInWindow fromView:nil]];
  [self animateScales];
}

- (void)mouseUp:(NSEvent*)e {
  NSInteger i = [self indexForPoint:[self convertPoint:e.locationInWindow fromView:nil]];
  NSInteger pressed = _pressed;
  _pressed = -1;
  [self animateScales];
  if (i >= 0 && i == pressed) {
    [self pickItemAtIndex:i];
  }
}

// The same diagonal as the Space background, scaled to the chip: colour 2 at
// the top-left corner, the primary over the middle, colour 3 at the
// bottom-right corner, OKLab-smoothed. Like the background's unit-square
// gradient, the iso-lines run parallel to the other diagonal, so the
// direction is perpendicular to it (this view is flipped: +y is down).
static void FillSwatch(NSBezierPath* shape, NSRect r, NSArray<NSColor*>* cs) {
  if (cs.count == 1) {
    [cs[0] setFill];
    [shape fill];
    return;
  }
  // Every colour owns an equal share of the chip (a third for three, a half
  // for two), solid at the middle of its share and OKLab-blended between, so
  // each one stays visible. Order along the diagonal: colour 2, primary,
  // colour 3.
  NSMutableArray<NSColor*>* seq = [NSMutableArray array];
  if (cs.count > 1) [seq addObject:cs[1]];
  [seq addObject:cs[0]];
  if (cs.count > 2) [seq addObject:cs[2]];
  NSMutableArray<NSColor*>* colors = [NSMutableArray array];
  std::vector<CGFloat> locVec;
  const CGFloat share = 1.0 / seq.count;
  const CGFloat half = share * 0.17;  // Solid plateau: a third of the share.
  for (NSUInteger k = 0; k < seq.count; ++k) {
    const CGFloat mid = (k + 0.5) * share;
    // Plateau of colour k (the first and last extend to the chip's corners).
    [colors addObject:seq[k]];
    locVec.push_back(k == 0 ? 0 : mid - half);
    [colors addObject:seq[k]];
    locVec.push_back(k + 1 == seq.count ? 1 : mid + half);
    if (k + 1 < seq.count) {
      // Smooth OKLab blend from this plateau to the next one.
      NSArray<NSColor*>* blend;
      NSArray<NSNumber*>* bl;
      XNGradientStops(seq[k + 1], seq[k], seq[k + 1], 0.5, &blend, &bl);
      const CGFloat a = mid + half, b = mid + share - half;
      for (int n = 1; n < 10; ++n) {  // Inside the blend; its ends are the plateaus.
        [colors addObject:blend[n]];
        locVec.push_back(a + (b - a) * n / 10.0);
      }
    }
  }
  NSGradient* g = [[NSGradient alloc] initWithColors:colors
                                         atLocations:locVec.data()
                                          colorSpace:NSColorSpace.sRGBColorSpace];
  CGFloat w = NSWidth(r), h = NSHeight(r);
  CGFloat k = 2 * w * h / (w * w + h * h);
  NSPoint tl = NSMakePoint(NSMinX(r), NSMinY(r));
  [NSGraphicsContext saveGraphicsState];
  [shape addClip];
  [g drawFromPoint:tl
           toPoint:NSMakePoint(tl.x + k * h, tl.y + k * w)
           options:NSGradientDrawsBeforeStartingLocation | NSGradientDrawsAfterEndingLocation];
  [NSGraphicsContext restoreGraphicsState];
}

- (void)drawRect:(NSRect)dirty {
  NSGraphicsContext.currentContext.shouldAntialias = YES;
  // The hovered swatch is drawn last, on top of its neighbours.
  std::vector<NSInteger> order;
  for (NSInteger i = 0; i < (NSInteger)_items.count; ++i) {
    if (i != _hover) order.push_back(i);
  }
  if (_hover >= 0 && _hover < (NSInteger)_items.count) order.push_back(_hover);
  for (NSInteger i : order) {
    NSRect r = [self rectForIndex:i];
    CGFloat sc = i < (NSInteger)_scale.size() ? _scale[i] : 1;
    NSRect body = NSInsetRect(r, -NSWidth(r) * (sc - 1) / 2, -NSHeight(r) * (sc - 1) / 2);
    if (!NSIntersectsRect(body, NSInsetRect(dirty, -8, -8))) {
      continue;
    }
    NSBezierPath* shape = [NSBezierPath bezierPathWithRoundedRect:body xRadius:6 yRadius:6];
    FillSwatch(shape, body, _items[i]);
    [[NSColor colorWithWhite:0.5 alpha:0.35] setStroke];
    shape.lineWidth = 0.5;
    [shape stroke];
    if (i == _selectedIndex) {
      // Selection: a ring around the swatch (hover only scales, no border).
      NSRect ring = NSInsetRect(body, -3, -3);
      NSBezierPath* rp = [NSBezierPath bezierPathWithRoundedRect:ring xRadius:9 yRadius:9];
      rp.lineWidth = 1.75;
      [NSColor.labelColor setStroke];
      [rp stroke];
    }
  }
}

@end

// One row of swatches, a page at a time, with chevron buttons at the sides.
@implementation XNSwatchCarousel {
  NSView* _clip;
  NSInteger _page;
  XNIconButton* _prev;
  XNIconButton* _next;
  CGFloat _swipe;
  BOOL _swipeLocked;
}

- (instancetype)initWithGrid:(XNSwatchGridView*)grid
                     perPage:(NSInteger)perPage
                        noun:(NSString*)noun
                       width:(CGFloat)width {
  CGFloat h = [XNSwatchGridView rowHeight];
  if ((self = [super initWithFrame:NSMakeRect(0, 0, width, h)])) {
    _grid = grid;
    _itemsPerPage = perPage;
    _prev = [XNIconButton buttonWithSymbol:@"chevron.left"
                                 pointSize:11
                                     alpha:0.75
                                    target:self
                                    action:@selector(previousPage:)];
    _next = [XNIconButton buttonWithSymbol:@"chevron.right"
                                 pointSize:11
                                     alpha:0.75
                                    target:self
                                    action:@selector(nextPage:)];
    for (XNIconButton* b in @[ _prev, _next ]) {
      b.diameter = 22;
      b.bordered = NO;
      b.focusRingType = NSFocusRingTypeNone;
      b.translatesAutoresizingMaskIntoConstraints = YES;
    }
    _prev.frame = NSMakeRect(0, (h - 22) / 2, 22, 22);
    _next.frame = NSMakeRect(width - 22, (h - 22) / 2, 22, 22);
    _prev.accessibilityLabel = [@"Previous " stringByAppendingString:noun];
    _next.accessibilityLabel = [@"Next " stringByAppendingString:noun];
    _prev.toolTip = _prev.accessibilityLabel;
    _next.toolTip = _next.accessibilityLabel;
    _clip = [[NSView alloc] initWithFrame:NSMakeRect(22, 0, width - 44, h)];
    _clip.wantsLayer = YES;
    _clip.layer.masksToBounds = YES;
    [self addSubview:_clip];
    [_clip addSubview:grid];
    [self addSubview:_prev];
    [self addSubview:_next];
    [self setPage:0 animated:NO];
  }
  return self;
}

- (NSButton*)previousButton {
  return _prev;
}
- (NSButton*)nextButton {
  return _next;
}
- (NSInteger)page {
  return _page;
}
- (NSInteger)pageCount {
  return MAX(1, (_grid.itemCount + _itemsPerPage - 1) / _itemsPerPage);
}
- (CGFloat)pageWidth {
  return _itemsPerPage * [_grid stride];
}

- (void)setPage:(NSInteger)page animated:(BOOL)animated {
  page = MAX(0, MIN(page, self.pageCount - 1));
  _page = page;
  NSPoint origin = NSMakePoint(-page * _itemsPerPage * [_grid stride], 0);
  if (animated && !ReduceMotion() && self.window) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = kSchemeGlide;
      ctx.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2:0.9:0.3:1.0];
      ctx.allowsImplicitAnimation = YES;
      [_grid.animator setFrameOrigin:origin];
    }];
  } else {
    [_grid setFrameOrigin:origin];
  }
  _prev.enabled = page > 0;
  _next.enabled = page < self.pageCount - 1;
}

- (void)setPage:(NSInteger)page {
  [self setPage:page animated:NO];
}

// The page holding the selected swatch (when there is one).
- (void)showSelectedPage {
  if (_grid.selectedIndex >= 0) {
    [self setPage:_grid.selectedIndex / _itemsPerPage animated:YES];
  }
}

- (void)previousPage:(id)sender {
  [self setPage:_page - 1 animated:YES];
}

- (void)nextPage:(id)sender {
  [self setPage:_page + 1 animated:YES];
}

- (void)scrollWheel:(NSEvent*)e {
  if (fabs(e.scrollingDeltaX) <= fabs(e.scrollingDeltaY)) {
    [super scrollWheel:e];
    return;
  }
  if (e.phase == NSEventPhaseBegan || e.phase == NSEventPhaseMayBegin) {
    _swipe = 0;
    _swipeLocked = NO;
  }
  if (_swipeLocked) {
    return;
  }
  _swipe += e.scrollingDeltaX;
  if (fabs(_swipe) > 24) {
    [self setPage:_page + (_swipe < 0 ? 1 : -1) animated:YES];  // Swipe left: next.
    _swipe = 0;
    _swipeLocked = YES;  // One page per gesture.
  }
}

- (BOOL)isFlipped {
  return YES;
}

@end

@implementation XNCustomizeSpacePanel {
  NSMutableArray<NSButton*>* _pointButtons;
  BOOL _colorTouched;
  XNSpaceTextStyle _explicitTextStyle;  // The owner's choice; Auto until clicked.
}

- (instancetype)initWithSpace:(XNSpace*)space {
  self = [super initWithFrame:NSMakeRect(0, 0, kPanelWidth, 580)];
  if (!self) {
    return nil;
  }
  _patternID = [XNSpacePattern isValidPatternID:space.patternID]
                   ? [space.patternID copy]
                   : @"none";
  _seed = space.backgroundSeed;
  _colorTouched = space.backgroundPoints.count > 0;
  CGFloat contentWidth = kPanelWidth - 2 * kPanelPad;
  CGFloat y = kPanelPad;

  _nameField = [[XNGlassTextField alloc]
      initWithFrame:NSMakeRect(kPanelPad, y, contentWidth - 52, 28)];
  _nameField.stringValue = space.name;
  _nameField.accessibilityLabel = @"Space name";
  _nameField.target = self;
  _nameField.action = @selector(dismissRequested:);
  _emojiButton = [[XNEmojiPickerButton alloc]
      initWithFrame:NSMakeRect(kPanelPad + contentWidth - 44, y, 44, 28)];
  _emojiButton.emoji = space.emoji;
  [self addSubview:_nameField];
  [self addSubview:_emojiButton];
  y += 28 + 12;

  _disc = [[XNColorDiscView alloc]
      initWithFrame:NSMakeRect(kPanelPad, y, contentWidth,
                                       [XNColorDiscView preferredHeight])];
  _disc.autoresizingMask = NSViewNotSizable;
  if (space.backgroundPoints.count) {
    _disc.points = space.backgroundPoints;
  }
  __weak XNCustomizeSpacePanel* weakSelf = self;
  _disc.onChange = ^{
    [weakSelf discChanged];
  };
  [self addSubview:_disc];
  y += [XNColorDiscView preferredHeight] + 8;

  _pointButtons = [NSMutableArray array];
  for (NSInteger i = 0; i < kMaxPoints; ++i) {
    NSButton* b = [[NSButton alloc] initWithFrame:NSMakeRect(0, y, 28, 28)];
    b.title = @"";
    b.bordered = NO;
    b.tag = i;
    b.target = self;
    b.action = @selector(pointButtonClicked:);
    b.wantsLayer = YES;
    b.layer.cornerRadius = 14;
    [self addSubview:b];
    [_pointButtons addObject:b];
  }
  y += 28 + 12;  // The selector sits below the chips row.
  // The scheme picker and the text colour toggle form one group, centred.
  constexpr CGFloat kGroupGap = 8;
  _schemeControl = [[XNSchemeSelector alloc] initWithFrame:NSMakeRect(0, y, 174, 28)];
  _textStyleControl = [[XNSchemeSelector alloc] initWithFrame:NSMakeRect(0, y, 72, 28)
                                                        icons:TextStyleIcons()
                                                        names:TextStyleNames()
                                                        label:@"Text colour"];
  _explicitTextStyle = space.textStyle;
  _textStyleControl.target = self;
  _textStyleControl.action = @selector(textStyleChosen:);
  {
    const CGFloat groupW = NSWidth(_schemeControl.frame) + kGroupGap + NSWidth(_textStyleControl.frame);
    const CGFloat x0 = std::round((kPanelWidth - groupW) / 2);
    _schemeControl.frame = NSMakeRect(x0, y, NSWidth(_schemeControl.frame), 28);
    _textStyleControl.frame = NSMakeRect(x0 + NSWidth(_schemeControl.frame) + kGroupGap, y,
                                         NSWidth(_textStyleControl.frame), 28);
  }
  [self addSubview:_textStyleControl];
  _schemeControl.target = self;
  _schemeControl.action = @selector(schemeChanged:);
  [self addSubview:_schemeControl];
  y += 28 + 12;

  // Presets: one carousel row, no section labels: 10 vivid colours, the 12
  // web gradients, then the other colours.
  {
    NSArray<NSDictionary*>* presets = [XNColorDiscView orderedPresets];
    _presetGrid = [[XNSwatchGridView alloc] initWithFrame:NSZeroRect];
    _presetGrid.accessibilityLabel = @"Colour and gradient presets";
    NSMutableArray* items = [NSMutableArray array];
    NSMutableArray* names = [NSMutableArray array];
    for (NSDictionary* g in presets) {
      // Primary first, then the secondaries; the chip draws colour 2, the
      // primary, colour 3 in equal thirds on a 45 degree diagonal.
      [items addObject:[XNColorDiscView colorsForPreset:g]];
      [names addObject:g[@"name"]];
    }
    _presetGrid.items = items;
    _presetGrid.names = names;
    _presetCarousel = [[XNSwatchCarousel alloc] initWithGrid:_presetGrid
                                                     perPage:6
                                                        noun:@"presets"
                                                       width:contentWidth];
    _presetCarousel.frame = NSMakeRect(kPanelPad, y, contentWidth, NSHeight(_presetCarousel.frame));
    [self addSubview:_presetCarousel];
    y += NSHeight(_presetCarousel.frame) + 22;
    __weak XNCustomizeSpacePanel* weak = self;
    _presetGrid.onPick = ^(NSInteger i) {
      XNCustomizeSpacePanel* me = weak;
      if (me) [me->_disc applyPreset:presets[i]];
    };
  }

  NSTextField* patternLabel = XNLabel(
      @"Pattern", [XNTheme fontOfSize:12 weight:NSFontWeightSemibold],
      XNSecondaryTextColor());
  patternLabel.frame = NSMakeRect(kPanelPad, y, contentWidth, 16);
  [self addSubview:patternLabel];
  y += 22;

  NSArray<NSString*>* ids = [XNSpacePattern allPatternIDs];
  NSMutableArray<NSButton*>* patternButtons = [NSMutableArray array];
  constexpr CGFloat kCellW = 60, kCellH = 40, kCellGap = 9.33;
  for (NSUInteger i = 0; i < ids.count; ++i) {
    NSUInteger col = i % 4, row = i / 4;
    NSButton* b = [[NSButton alloc]
        initWithFrame:NSMakeRect(kPanelPad + col * (kCellW + kCellGap),
                                 y + row * (kCellH + 8), kCellW, kCellH)];
    b.title = @"";
    b.bordered = NO;
    b.imageScaling = NSImageScaleAxesIndependently;
    b.image = [XNSpacePattern thumbnailForPattern:ids[i]
                                             size:NSMakeSize(kCellW, kCellH)];
    b.tag = (NSInteger)i;
    b.target = self;
    b.action = @selector(patternClicked:);
    NSString* name = [XNSpacePattern displayNameForPattern:ids[i]];
    b.toolTip = name;
    b.accessibilityLabel = [NSString stringWithFormat:@"Pattern: %@", name];
    b.wantsLayer = YES;
    b.layer.cornerRadius = 8;
    b.layer.masksToBounds = YES;
    [self addSubview:b];
    [patternButtons addObject:b];
  }
  _patternButtons = patternButtons;
  y += ((ids.count + 3) / 4) * (kCellH + 8) + 4;

  auto addSlider = [&](NSString* title, NSString* label, CGFloat value, SEL action) {
    NSTextField* text = XNLabel(title, [XNTheme fontOfSize:12 weight:NSFontWeightSemibold],
                                XNSecondaryTextColor());
    text.frame = NSMakeRect(kPanelPad, y + 2, 64, 16);
    [self addSubview:text];
    NSSlider* slider = XNCreateSlider(value);
    slider.frame = NSMakeRect(kPanelPad + 70, y, contentWidth - 70, 20);
    slider.target = self;
    slider.action = action;
    slider.accessibilityLabel = label;
    [self addSubview:slider];
    y += 20;
    return slider;
  };
  _intensitySlider = addSlider(@"Intensity", @"Pattern intensity", space.patternOpacity,
                               @selector(intensityChanged:));
  y += 10;
  _glassSlider = addSlider(@"Glass", @"Glass level", space.glassLevel, @selector(lookChanged:));
  y += 10;
  _blurSlider = addSlider(@"Blur", @"Panel blur", space.panelBlur, @selector(lookChanged:));
  // No button row: every edit applies as it is made; the popover closes by
  // an outside click, Esc, Return in the name field or the Customize button.
  y += kPanelPad;
  [self setFrameSize:NSMakeSize(kPanelWidth, y)];
  [self refreshControls];
  return self;
}

- (BOOL)isFlipped {
  return YES;
}

- (NSArray<NSButton*>*)pointButtons { return _pointButtons; }
- (NSColor*)spaceTint { return _colorTouched ? _disc.points.firstObject : nil; }
- (CGFloat)glassLevel { return _glassSlider.doubleValue; }
- (CGFloat)panelBlur { return _blurSlider.doubleValue; }
- (CGFloat)patternOpacity { return _intensitySlider.doubleValue; }

- (NSArray<NSColor*>*)points {
  return _colorTouched ? _disc.points : @[];
}

- (NSString*)resolvedEmoji {
  return _emojiButton.emoji;
}

// The Space's colour (its first point; none until one is chosen) tints the
// name / emoji fields, their caret and selection, and the slider knobs.
- (void)applySpaceTint {
  NSColor* tint = _colorTouched ? _disc.points.firstObject : nil;
  ((XNGlassTextField*)_nameField).tintColor = tint;
  _schemeControl.tintColor = tint;
  _textStyleControl.tintColor = tint;
  _emojiButton.tintColor = tint;
  for (NSSlider* sl in @[ _intensitySlider, _glassSlider, _blurSlider ]) {
    XNSetSliderTint(sl, tint);
  }
}

- (void)refreshControls {
  [self applySpaceTint];
  NSInteger count = _disc.points.count;
  for (NSInteger i = 0; i < kMaxPoints; ++i) {
    NSButton* b = _pointButtons[i];
    b.hidden = i >= count;
    // The visible chips are centred in the panel.
    CGFloat rowW = count * 28 + (count - 1) * 6;
    b.frame = NSMakeRect((kPanelWidth - rowW) / 2 + i * 34, NSMinY(b.frame), 28, 28);
    if (i < count) {
      b.layer.backgroundColor = _disc.points[i].CGColor;
      b.layer.borderWidth = i == _disc.activeIndex ? 2.5 : 1;
      b.layer.borderColor = (i == _disc.activeIndex ? NSColor.labelColor
                                                    : NSColor.tertiaryLabelColor)
                                .CGColor;
      NSString* label = i == 0 ? @"Primary colour"
                               : [NSString stringWithFormat:@"Colour %ld", (long)i + 1];
      b.toolTip = label;
      b.accessibilityLabel = label;
      b.accessibilityValue = i == _disc.activeIndex ? @"selected" : @"";
    }
  }
  _schemeControl.selectedSegment =
      _disc.scheme == XNColorSchemeCustom ? -1 : (NSInteger)_disc.scheme;
  [self refreshTextStyleControl];
  NSInteger sel = _colorTouched ? [self matchingPresetIn:[XNColorDiscView orderedPresets]] : -1;
  BOOL selNew = sel != _presetGrid.selectedIndex;
  _presetGrid.selectedIndex = sel;
  // A matching preset on another page: scroll to its page.
  if (selNew) [_presetCarousel showSelectedPage];
  NSArray<NSString*>* ids = [XNSpacePattern allPatternIDs];
  for (NSUInteger i = 0; i < _patternButtons.count; ++i) {
    BOOL on = [ids[i] isEqualToString:_patternID];
    NSButton* b = _patternButtons[i];
    b.layer.borderWidth = on ? 2.5 : 1;
    b.layer.borderColor =
        (on ? XNTheme.accent : NSColor.separatorColor).CGColor;
    b.accessibilityValue = on ? @"selected" : @"";
  }
  _intensitySlider.enabled = ![_patternID isEqualToString:@"none"];
}

- (void)setAutoTextStyle:(XNSpaceTextStyle (^)(NSArray<NSColor*>*, CGFloat))block {
  _autoTextStyle = [block copy];
  [self refreshTextStyleControl];
}

- (XNSpaceTextStyle)shownTextStyle {
  if (_explicitTextStyle != XNSpaceTextStyleAuto) {
    return _explicitTextStyle;
  }
  return _autoTextStyle ? _autoTextStyle(self.points, _glassSlider.doubleValue)
                        : XNSpaceTextStyleDark;
}

// The toggle shows the Space's explicit choice, else the one auto picks now.
- (void)refreshTextStyleControl {
  _textStyleControl.selectedSegment =
      [self shownTextStyle] == XNSpaceTextStyleLight ? 1 : 0;
}

- (XNSpaceTextStyle)explicitTextStyle {
  return _explicitTextStyle;
}

- (void)textStyleChosen:(XNSchemeSelector*)sender {
  _explicitTextStyle =
      sender.selectedSegment == 1 ? XNSpaceTextStyleLight : XNSpaceTextStyleDark;
  if (_onTextStyleChanged) {
    _onTextStyleChanged(_explicitTextStyle);
  }
}

// Index of the preset whose colours equal the current ones, else -1.
- (NSInteger)matchingPresetIn:(NSArray<NSDictionary*>*)presets {
  NSArray<NSColor*>* now = _disc.points;
  for (NSUInteger i = 0; i < presets.count; ++i) {
    NSArray<NSColor*>* c = [XNColorDiscView colorsForPreset:presets[i]];
    if (c.count != now.count) {
      continue;
    }
    BOOL same = YES;
    for (NSUInteger k = 0; k < c.count && same; ++k) {
      CGFloat r1, g1, b1, a1, r2, g2, b2, a2;
      [[c[k] colorUsingColorSpace:NSColorSpace.sRGBColorSpace] getRed:&r1 green:&g1 blue:&b1 alpha:&a1];
      [[now[k] colorUsingColorSpace:NSColorSpace.sRGBColorSpace] getRed:&r2 green:&g2 blue:&b2 alpha:&a2];
      same = fabs(r1 - r2) < 0.012 && fabs(g1 - g2) < 0.012 && fabs(b1 - b2) < 0.012;
    }
    if (same) {
      return (NSInteger)i;
    }
  }
  return -1;
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self refreshControls];
}

- (void)notify {
  if (_onBackgroundChanged) {
    _onBackgroundChanged(self.points, _patternID, _intensitySlider.doubleValue, _seed);
  }
}

- (void)discChanged {
  _colorTouched = YES;
  // A new colour hands the text back to auto (the toggle shows what it picks).
  if (_explicitTextStyle != XNSpaceTextStyleAuto) {
    _explicitTextStyle = XNSpaceTextStyleAuto;
    if (_onTextStyleChanged) {
      _onTextStyleChanged(XNSpaceTextStyleAuto);
    }
  }
  [self refreshControls];
  [self notify];
}

- (void)pointButtonClicked:(NSButton*)sender {
  _disc.activeIndex = sender.tag;
  [self refreshControls];
}

- (void)schemeChanged:(XNSchemeSelector*)sender {
  if (sender.selectedSegment >= 0) {
    _disc.scheme = (XNColorScheme)sender.selectedSegment;  // Notifies.
  }
}

- (void)selectPatternAtIndex:(NSInteger)index {
  CGFloat opacity = _intensitySlider.doubleValue;
  NSString* pattern = XNSelectPattern(index, _patternID, &_seed, &opacity);
  if (!pattern) return;
  _patternID = pattern;
  _intensitySlider.doubleValue = opacity;
  [self refreshControls];
  [self notify];
}

- (void)patternClicked:(NSButton*)sender {
  [self selectPatternAtIndex:sender.tag];
}

- (void)intensityChanged:(id)sender {
  [self notify];
}

- (void)lookChanged:(id)sender {
  [self refreshTextStyleControl];  // Auto depends on the glass level.
  if (_onLookChanged) {
    _onLookChanged(_glassSlider.doubleValue, _blurSlider.doubleValue);
  }
}

// Esc and Return in the name field close the popover; edits are kept (the
// window controller commits the name and emoji on every close).
- (void)dismissRequested:(id)sender {
  if (_onDismiss) {
    _onDismiss();
  }
}

- (void)cancelOperation:(id)sender {
  [self dismissRequested:sender];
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
      XNSecondaryTextColor());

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

  NSSlider* slider = XNCreateSlider(0.75);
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
