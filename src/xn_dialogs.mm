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
  NSButton* cancel = NativeButton(@"Cancel", NO);
  NSButton* save = NativeButton(@"Save", YES);
  NSStackView* buttons = Row(@[ XNFlexibleSpacer(), cancel, save ], 10);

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
    [cancel.widthAnchor constraintEqualToAnchor:save.widthAnchor].active = YES;
    [save.widthAnchor constraintEqualToConstant:96].active = YES;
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

@implementation XNGlassTextField {
  BOOL _focused;
}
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

- (BOOL)focused {
  return _focused;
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
  NSPopover* _popover;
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
  ApplyFieldChrome(self, _popover.shown, tint);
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
  ApplyFieldChrome(self, _popover.shown, _tintColor);
  [self updateTitle];
}

- (NSPopover*)pickerPopover {
  return _popover;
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
  if (_popover.shown) {
    [_popover close];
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
  _popover = [[NSPopover alloc] init];
  _popover.behavior = NSPopoverBehaviorTransient;
  _popover.contentViewController = vc;
  _popover.contentSize = picker.frame.size;
  _popover.appearance = self.effectiveAppearance;
  [_popover showRelativeToRect:self.bounds
                        ofView:self
                 preferredEdge:NSRectEdgeMaxY];
  ApplyFieldChrome(self, YES, _tintColor);
}

- (void)selectEmoji:(NSString*)emoji {
  self.emoji = emoji;
  [_popover close];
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
constexpr int kHueBins = 1024;

// OKLab / OKLCH <-> sRGB (Bjorn Ottosson, https://bottosson.github.io/posts/oklab/).
struct OKLCH {
  double L, C, h;  // L 0...1, C >= 0, h radians.
};

inline double SRGBDecode(double v) {
  return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4);
}

inline double SRGBEncode(double v) {
  v = std::min(1.0, std::max(0.0, v));
  return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055;
}

// Linear sRGB (may be out of gamut) for an OKLab colour.
void LinearSRGBFromOKLab(double L, double a, double b, double rgb[3]) {
  double l_ = L + 0.3963377774 * a + 0.2158037573 * b;
  double m_ = L - 0.1055613458 * a - 0.0638541728 * b;
  double s_ = L - 0.0894841775 * a - 1.2914855480 * b;
  double l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_;
  rgb[0] = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
  rgb[1] = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
  rgb[2] = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
}

OKLCH OKLCHFromSRGB(double r, double g, double b) {
  double lr = SRGBDecode(r), lg = SRGBDecode(g), lb = SRGBDecode(b);
  double l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
  double m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
  double s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
  double L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
  double A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  double B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
  return {L, hypot(A, B), atan2(B, A)};
}

bool InGamut(double L, double C, double h) {
  double rgb[3];
  LinearSRGBFromOKLab(L, C * cos(h), C * sin(h), rgb);
  const double eps = 1e-5;
  return rgb[0] >= -eps && rgb[0] <= 1 + eps && rgb[1] >= -eps && rgb[1] <= 1 + eps &&
         rgb[2] >= -eps && rgb[2] <= 1 + eps;
}

// Largest chroma (<= kDiscMaxChroma) in the sRGB gamut at |L|, |h|.
double MaxChromaInGamut(double L, double h) {
  if (L <= 0 || L >= 1) {
    return 0;
  }
  if (InGamut(L, kDiscMaxChroma, h)) {
    return kDiscMaxChroma;
  }
  double lo = 0, hi = kDiscMaxChroma;
  for (int i = 0; i < 20; ++i) {
    double mid = (lo + hi) / 2;
    (InGamut(L, mid, h) ? lo : hi) = mid;
  }
  return lo;
}

// Encoded sRGB (0...1) of an OKLCH colour with chroma clamped to the gamut.
void SRGBFromOKLCH(double L, double C, double h, double out[3], double maxC = -1) {
  L = std::min(1.0, std::max(0.0, L));
  if (maxC < 0) {
    maxC = MaxChromaInGamut(L, h);
  }
  C = std::min(C, maxC);
  double rgb[3];
  LinearSRGBFromOKLab(L, C * cos(h), C * sin(h), rgb);
  for (int i = 0; i < 3; ++i) {
    out[i] = SRGBEncode(rgb[i]);
  }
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
  return OKLCHFromSRGB(r, g, b);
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
    self.points = @[ [NSColor colorWithSRGBRed:0.35 green:0.55 blue:1 alpha:1] ];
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

- (void)moveActivePuckToUnitPoint:(NSPoint)p {
  CGFloat len = hypot(p.x, p.y);
  if (len > 1) {
    p = NSMakePoint(p.x / len, p.y / len);
    len = 1;
  }
  OKLCH& v = _lch[_activeIndex];
  v.C = len * kDiscMaxChroma;
  if (len > 1e-4) {
    v.h = atan2(p.y, p.x);
  }
  NSMutableArray* next = [_points mutableCopy];
  next[_activeIndex] = [self colorForLCHAtIndex:_activeIndex];
  _points = next;
  _slider.hue = v.h;
  _slider.chroma = v.C;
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

  for (NSInteger i = 0; i < (NSInteger)_points.count; ++i) {
    if (i != _activeIndex) {
      [self drawPuck:i active:NO];
    }
  }
  [self drawPuck:_activeIndex active:YES];
}

- (void)drawPuck:(NSInteger)i active:(BOOL)active {
  NSPoint p = [self centerOfPuckAtIndex:i];
  CGFloat r = active ? kDiscPuckRadius : kDiscPuckRadius - 2;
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
  if (_points.count > 1) {
    NSString* n = [NSString stringWithFormat:@"%ld", (long)i + 1];
    NSColor* ink = _lch[i].L > 0.62 ? NSColor.blackColor : NSColor.whiteColor;
    NSDictionary* attrs = @{
      NSFontAttributeName : [NSFont systemFontOfSize:10 weight:NSFontWeightBold],
      NSForegroundColorAttributeName : ink
    };
    NSSize sz = [n sizeWithAttributes:attrs];
    [n drawAtPoint:NSMakePoint(p.x - sz.width / 2, p.y - sz.height / 2)
        withAttributes:attrs];
  }
}

@end

#pragma mark Customize Space panel

namespace {
constexpr CGFloat kPanelWidth = 300;
constexpr CGFloat kPanelPad = 16;
constexpr NSInteger kMaxPoints = 3;
}  // namespace

@implementation XNCustomizeSpacePanel {
  NSTextField* _nameField;
  XNEmojiPickerButton* _emojiButton;
  XNColorDiscView* _disc;
  NSMutableArray<NSButton*>* _pointButtons;
  NSButton* _addButton;
  NSButton* _removeButton;
  NSArray<NSButton*>* _patternButtons;
  NSButton* _shuffleButton;
  uint32_t _seed;
  NSSlider* _slider;
  NSSlider* _glassSlider;
  NSSlider* _blurSlider;
  NSString* _patternID;
  BOOL _colorTouched;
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
    NSButton* b = [[NSButton alloc] initWithFrame:NSMakeRect(kPanelPad + i * 34, y, 28, 28)];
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
  _removeButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"minus"
                                                    accessibilityDescription:@"Remove colour"]
                                     target:self
                                     action:@selector(removeActivePoint)];
  _removeButton.frame = NSMakeRect(kPanelPad + contentWidth - 64, y, 28, 28);
  _removeButton.toolTip = @"Remove colour point";
  _removeButton.accessibilityLabel = @"Remove colour point";
  _addButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"plus"
                                                   accessibilityDescription:@"Add colour"]
                                  target:self
                                  action:@selector(addPoint)];
  _addButton.frame = NSMakeRect(kPanelPad + contentWidth - 28, y, 28, 28);
  _addButton.toolTip = @"Add colour point (up to 3)";
  _addButton.accessibilityLabel = @"Add colour point";
  [self addSubview:_removeButton];
  [self addSubview:_addButton];
  y += 28 + 14;

  NSTextField* patternLabel = XNLabel(
      @"Pattern", [XNTheme fontOfSize:12 weight:NSFontWeightSemibold],
      XNTheme.secondaryText);
  patternLabel.frame = NSMakeRect(kPanelPad, y, contentWidth - 90, 16);
  [self addSubview:patternLabel];
  _shuffleButton = [NSButton buttonWithTitle:@"Shuffle" target:self action:@selector(shuffle)];
  _shuffleButton.image = [NSImage imageWithSystemSymbolName:@"shuffle"
                                   accessibilityDescription:nil];
  _shuffleButton.imagePosition = NSImageLeading;
  _shuffleButton.bezelStyle = NSBezelStyleInline;
  _shuffleButton.controlSize = NSControlSizeSmall;
  _shuffleButton.font = [XNTheme fontOfSize:11 weight:NSFontWeightMedium];
  [_shuffleButton sizeToFit];
  NSRect sf = _shuffleButton.frame;
  _shuffleButton.frame = NSMakeRect(kPanelPad + contentWidth - sf.size.width, y - 3,
                                    sf.size.width, 20);
  _shuffleButton.toolTip = @"New random pattern";
  _shuffleButton.accessibilityLabel = @"Shuffle pattern";
  [self addSubview:_shuffleButton];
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

  NSTextField* intensityLabel = XNLabel(
      @"Intensity", [XNTheme fontOfSize:12 weight:NSFontWeightSemibold],
      XNTheme.secondaryText);
  intensityLabel.frame = NSMakeRect(kPanelPad, y + 2, 64, 16);
  [self addSubview:intensityLabel];
  _slider = XNCreateSlider(space.patternOpacity);
  _slider.frame = NSMakeRect(kPanelPad + 70, y, contentWidth - 70, 20);
  _slider.target = self;
  _slider.action = @selector(intensityChanged:);
  _slider.accessibilityLabel = @"Pattern intensity";
  [self addSubview:_slider];
  y += 20 + 10;

  NSTextField* glassLabel = XNLabel(
      @"Glass", [XNTheme fontOfSize:12 weight:NSFontWeightSemibold],
      XNTheme.secondaryText);
  glassLabel.frame = NSMakeRect(kPanelPad, y + 2, 64, 16);
  [self addSubview:glassLabel];
  _glassSlider = XNCreateSlider(space.glassLevel);
  _glassSlider.frame = NSMakeRect(kPanelPad + 70, y, contentWidth - 70, 20);
  _glassSlider.target = self;
  _glassSlider.action = @selector(lookChanged:);
  _glassSlider.accessibilityLabel = @"Glass level";
  [self addSubview:_glassSlider];
  y += 20 + 10;

  NSTextField* blurLabel = XNLabel(
      @"Blur", [XNTheme fontOfSize:12 weight:NSFontWeightSemibold],
      XNTheme.secondaryText);
  blurLabel.frame = NSMakeRect(kPanelPad, y + 2, 64, 16);
  [self addSubview:blurLabel];
  _blurSlider = XNCreateSlider(space.panelBlur);
  _blurSlider.frame = NSMakeRect(kPanelPad + 70, y, contentWidth - 70, 20);
  _blurSlider.target = self;
  _blurSlider.action = @selector(lookChanged:);
  _blurSlider.accessibilityLabel = @"Panel blur";
  [self addSubview:_blurSlider];
  y += 20;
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

- (NSTextField*)nameField { return _nameField; }
- (XNEmojiPickerButton*)emojiButton { return _emojiButton; }
- (XNColorDiscView*)disc { return _disc; }
- (NSArray<NSButton*>*)pointButtons { return _pointButtons; }
- (NSButton*)addPointButton { return _addButton; }
- (NSButton*)removePointButton { return _removeButton; }
- (NSArray<NSButton*>*)patternButtons { return _patternButtons; }
- (NSColor*)spaceTint { return _colorTouched ? _disc.points.firstObject : nil; }
- (NSSlider*)intensitySlider { return _slider; }
- (NSSlider*)glassSlider { return _glassSlider; }
- (CGFloat)glassLevel { return _glassSlider.doubleValue; }
- (NSSlider*)blurSlider { return _blurSlider; }
- (CGFloat)panelBlur { return _blurSlider.doubleValue; }
- (NSString*)patternID { return _patternID; }
- (uint32_t)seed { return _seed; }
- (NSButton*)shuffleButton { return _shuffleButton; }
- (CGFloat)patternOpacity { return _slider.doubleValue; }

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
  _emojiButton.tintColor = tint;
  for (NSSlider* sl in @[ _slider, _glassSlider, _blurSlider ]) {
    XNSetSliderTint(sl, tint);
  }
}

- (void)refreshControls {
  [self applySpaceTint];
  NSInteger count = _disc.points.count;
  for (NSInteger i = 0; i < kMaxPoints; ++i) {
    NSButton* b = _pointButtons[i];
    b.hidden = i >= count;
    if (i < count) {
      b.layer.backgroundColor = _disc.points[i].CGColor;
      b.layer.borderWidth = i == _disc.activeIndex ? 2.5 : 1;
      b.layer.borderColor = (i == _disc.activeIndex ? NSColor.labelColor
                                                    : NSColor.tertiaryLabelColor)
                                .CGColor;
      NSString* label = [NSString stringWithFormat:@"Colour point %ld", (long)i + 1];
      b.toolTip = label;
      b.accessibilityLabel = label;
      b.accessibilityValue = i == _disc.activeIndex ? @"selected" : @"";
    }
  }
  _addButton.enabled = count < kMaxPoints;
  _removeButton.enabled = count > 1;
  NSArray<NSString*>* ids = [XNSpacePattern allPatternIDs];
  for (NSUInteger i = 0; i < _patternButtons.count; ++i) {
    BOOL on = [ids[i] isEqualToString:_patternID];
    NSButton* b = _patternButtons[i];
    b.layer.borderWidth = on ? 2.5 : 1;
    b.layer.borderColor =
        (on ? XNTheme.accent : NSColor.separatorColor).CGColor;
    b.accessibilityValue = on ? @"selected" : @"";
  }
  _slider.enabled = ![_patternID isEqualToString:@"none"];
  _shuffleButton.enabled = ![_patternID isEqualToString:@"none"];
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self refreshControls];
}

- (void)notify {
  if (_onBackgroundChanged) {
    _onBackgroundChanged(self.points, _patternID, _slider.doubleValue, _seed);
  }
}

- (void)discChanged {
  _colorTouched = YES;
  [self refreshControls];
  [self notify];
}

- (void)pointButtonClicked:(NSButton*)sender {
  _disc.activeIndex = sender.tag;
  [self refreshControls];
}

- (void)addPoint {
  if ((NSInteger)_disc.points.count >= kMaxPoints) {
    return;
  }
  CGFloat L = 0.7, C = 0, hue = 0;
  [XNColorDiscView getOKLCHForColor:_disc.points[_disc.activeIndex]
                          lightness:&L
                             chroma:&C
                                hue:&hue];
  NSMutableArray* next = [_disc.points mutableCopy];
  [next addObject:[XNColorDiscView colorWithOKLCHLightness:L
                                                    chroma:MAX(C, 0.12)
                                                       hue:hue + 2.1]];
  _disc.points = next;
  _disc.activeIndex = next.count - 1;
  [self discChanged];
}

- (void)removeActivePoint {
  if (_disc.points.count <= 1) {
    return;
  }
  NSMutableArray* next = [_disc.points mutableCopy];
  [next removeObjectAtIndex:_disc.activeIndex];
  _disc.points = next;
  _disc.activeIndex = MIN(_disc.activeIndex, (NSInteger)next.count - 1);
  [self discChanged];
}

- (void)selectPatternAtIndex:(NSInteger)index {
  NSArray<NSString*>* ids = [XNSpacePattern allPatternIDs];
  if (index < 0 || index >= (NSInteger)ids.count) {
    return;
  }
  // A Space still on its old tiled look (seed 0) gets a seed with a new
  // style: from here on it is generated.
  if (_seed == 0 && ![ids[index] isEqualToString:_patternID] &&
      ![ids[index] isEqualToString:@"none"]) {
    _seed = [XNSpaceGenerator newSeed];
  }
  _patternID = ids[index];
  if (![_patternID isEqualToString:@"none"] && _slider.doubleValue < 0.05) {
    _slider.doubleValue = XNSliderDefaultValue;
  }
  [self refreshControls];
  [self notify];
}

- (void)shuffle {
  if ([_patternID isEqualToString:@"none"]) {
    return;
  }
  uint32_t next = [XNSpaceGenerator newSeed];
  while (next == _seed) {
    next = [XNSpaceGenerator newSeed];
  }
  _seed = next;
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
