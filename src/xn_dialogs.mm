// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_dialogs.h"

#import <QuartzCore/QuartzCore.h>

#include <iterator>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"
#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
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

#pragma mark Glass field + emoji picker

namespace {

// Translucent field chrome shared by the name field and the emoji button.
void ApplyFieldChrome(NSView* v, BOOL focused) {
  [v.effectiveAppearance performAsCurrentDrawingAppearance:^{
    v.layer.backgroundColor =
        [NSColor.labelColor colorWithAlphaComponent:0.07].CGColor;
    v.layer.borderColor =
        (focused ? NSColor.controlAccentColor
                 : [NSColor.labelColor colorWithAlphaComponent:0.16])
            .CGColor;
    v.layer.borderWidth = focused ? 1.5 : 0.5;
  }];
  v.layer.cornerRadius = 9;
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
    ApplyFieldChrome(self, YES);
  }
  return ok;
}

- (void)textDidEndEditing:(NSNotification*)n {
  [super textDidEndEditing:n];
  _focused = NO;
  ApplyFieldChrome(self, NO);
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  ApplyFieldChrome(self, _focused);
}

@end

@implementation XNEmojiPickerButton {
  NSString* _emoji;
  NSPopover* _popover;
  NSArray<NSButton*>* _gridButtons;
  NSView* _grid;
}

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

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self) {
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.title = @"";
    self.wantsLayer = YES;
    self.focusRingType = NSFocusRingTypeNone;
    self.toolTip = @"Choose emoji";
    self.accessibilityLabel = @"Space emoji";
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
  if (!emoji.length) {
    return;
  }
  _emoji = [[emoji substringWithRange:[emoji rangeOfComposedCharacterSequenceAtIndex:0]]
      copy];
  [self updateTitle];
}

- (void)updateTitle {
  NSMutableParagraphStyle* para = [[NSMutableParagraphStyle alloc] init];
  para.alignment = NSTextAlignmentCenter;
  self.attributedTitle = [[NSAttributedString alloc]
      initWithString:_emoji
          attributes:@{
            NSFontAttributeName : [NSFont systemFontOfSize:18],
            NSParagraphStyleAttributeName : para,
          }];
  self.accessibilityValue = _emoji;
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  ApplyFieldChrome(self, _popover.shown);
}

- (NSPopover*)pickerPopover {
  return _popover;
}

- (void)buildGrid {
  if (_grid) {
    return;
  }
  NSArray<NSString*>* choices = [XNEmojiPickerButton emojiChoices];
  constexpr NSInteger kCols = 8;
  constexpr CGFloat kCell = 34, kPad = 10;
  NSInteger rows = ((NSInteger)choices.count + kCols - 1) / kCols;
  _grid = [[NSView alloc]
      initWithFrame:NSMakeRect(0, 0, kCols * kCell + 2 * kPad,
                               rows * kCell + 2 * kPad)];
  NSMutableArray<NSButton*>* buttons = [NSMutableArray array];
  for (NSInteger i = 0; i < (NSInteger)choices.count; ++i) {
    NSInteger col = i % kCols, row = i / kCols;
    NSButton* b = [[NSButton alloc]
        initWithFrame:NSMakeRect(kPad + col * kCell,
                                 _grid.frame.size.height - kPad - (row + 1) * kCell,
                                 kCell, kCell)];
    b.bordered = NO;
    b.title = choices[i];
    b.font = [NSFont systemFontOfSize:22];
    b.tag = i;
    b.target = self;
    b.action = @selector(gridButtonClicked:);
    b.accessibilityLabel = choices[i];
    b.wantsLayer = YES;
    b.layer.cornerRadius = 8;
    [_grid addSubview:b];
    [buttons addObject:b];
  }
  _gridButtons = buttons;
}

- (NSArray<NSButton*>*)pickerButtons {
  [self buildGrid];
  return _gridButtons;
}

- (void)gridButtonClicked:(NSButton*)sender {
  [self selectEmoji:[XNEmojiPickerButton emojiChoices][sender.tag]];
}

- (void)showPicker {
  if (_popover.shown) {
    [_popover close];
    return;
  }
  [self buildGrid];
  NSViewController* vc = [[NSViewController alloc] init];
  vc.view = _grid;
  _popover = [[NSPopover alloc] init];
  _popover.behavior = NSPopoverBehaviorTransient;
  _popover.contentViewController = vc;
  _popover.contentSize = _grid.frame.size;
  _popover.appearance = self.effectiveAppearance;
  [_popover showRelativeToRect:self.bounds
                        ofView:self
                 preferredEdge:NSRectEdgeMaxY];
  ApplyFieldChrome(self, YES);
}

- (void)selectEmoji:(NSString*)emoji {
  self.emoji = emoji;
  [_popover close];
  ApplyFieldChrome(self, NO);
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

- (void)setProfileChoices:(NSArray<XNProfileInfo*>*)profiles selected:(NSString*)selected {
  if (!profiles.count || _profilePopup) {
    return;
  }
  constexpr CGFloat kRowHeight = 26, kGap = 8, kNoteHeight = 30, kLabelWidth = 52;
  const CGFloat width = NSWidth(self.frame);
  _profilePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  NSInteger selectedIndex = 0;
  for (XNProfileInfo* p in profiles) {
    NSString* title = [NSString stringWithFormat:@"%@ %@ (%@)", p.emoji ?: @"👤", p.name,
                                                 p.spaceCountText];
    [_profilePopup addItemWithTitle:title];
    _profilePopup.lastItem.representedObject = p.identifier;
    if ([p.identifier isEqualToString:selected]) {
      selectedIndex = _profilePopup.numberOfItems - 1;
    }
  }
  [_profilePopup.menu addItem:[NSMenuItem separatorItem]];
  [_profilePopup addItemWithTitle:@"New Profile"];
  _profilePopup.lastItem.representedObject = nil;
  [_profilePopup selectItemAtIndex:selectedIndex];
  _profilePopup.accessibilityLabel = @"Profile";
  _profilePopup.target = self;
  _profilePopup.action = @selector(profileChosen:);
  NSTextField* label = XNLabel(@"Profile", [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
                               XNTheme.secondaryText);
  _profileNote = XNLabel(@"", [XNTheme fontOfSize:11 weight:NSFontWeightRegular],
                         XNTheme.secondaryText);
  _profileNote.lineBreakMode = NSLineBreakByWordWrapping;
  _profileNote.maximumNumberOfLines = 2;
  _profileNote.preferredMaxLayoutWidth = width;
  // Non-flipped: the name row moves to the top, profile row and note below.
  const CGFloat height = kRowHeight + kGap + kRowHeight + 4 + kNoteHeight;
  [self setFrameSize:NSMakeSize(width, height)];
  NSRect nameFrame = _nameField.frame;
  nameFrame.origin.y = height - NSHeight(nameFrame);
  _nameField.frame = nameFrame;
  NSRect emojiFrame = _emojiButton.frame;
  emojiFrame.origin.y = height - NSHeight(emojiFrame);
  _emojiButton.frame = emojiFrame;
  const CGFloat rowY = kNoteHeight + 4;
  label.frame = NSMakeRect(0, rowY + 4, kLabelWidth, 16);
  _profilePopup.frame = NSMakeRect(kLabelWidth, rowY, width - kLabelWidth, kRowHeight);
  _profileNote.frame = NSMakeRect(0, 0, width, kNoteHeight);
  for (NSView* v in @[ label, _profilePopup, _profileNote ]) {
    v.translatesAutoresizingMaskIntoConstraints = YES;
    [self addSubview:v];
  }
  _emojiButton.nextKeyView = _profilePopup;
  [self profileChosen:_profilePopup];
}

- (void)profileChosen:(id)sender {
  _profileNote.stringValue =
      self.resolvedProfileID
          ? @"Shares this profile's cookies, logins and history. Its tabs are its own."
          : @"A new profile: its own cookies, logins, history and extensions.";
}

- (NSString*)resolvedProfileID {
  id pid = _profilePopup.selectedItem.representedObject;
  return [pid isKindOfClass:NSString.class] ? pid : nil;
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

constexpr CGFloat kDiscMinBrightness = 0.08;
constexpr CGFloat kDiscPuckRadius = 11;
constexpr CGFloat kDiscInset = 14;

NSColor* SRGBFromHSB(CGFloat h, CGFloat s, CGFloat v) {
  h = h - floor(h);
  CGFloat r = v, g = v, b = v;
  if (s > 0) {
    CGFloat sector = h * 6;
    int i = (int)floor(sector);
    CGFloat f = sector - i;
    CGFloat p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    switch (i % 6) {
      case 0: r = v; g = t; b = p; break;
      case 1: r = q; g = v; b = p; break;
      case 2: r = p; g = v; b = t; break;
      case 3: r = p; g = q; b = v; break;
      case 4: r = t; g = p; b = v; break;
      default: r = v; g = p; b = q; break;
    }
  }
  return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}

}  // namespace

@implementation XNColorDiscView {
  NSArray<NSColor*>* _points;
  NSBitmapImageRep* _bitmap;
  CGFloat _bitmapDiameter;
  BOOL _dragging;
}

// Radius 0...0.5: white -> fully saturated. 0.5...1: saturated -> dark.
+ (NSColor*)colorForUnitPoint:(NSPoint)p {
  CGFloat r = MIN(1.0, hypot(p.x, p.y));
  CGFloat hue = r < 1e-6 ? 0 : atan2(p.y, p.x) / (2 * M_PI);
  if (r <= 0.5) {
    return SRGBFromHSB(hue, r / 0.5, 1);
  }
  CGFloat t = (r - 0.5) / 0.5;
  return SRGBFromHSB(hue, 1, 1 - t * (1 - kDiscMinBrightness));
}

+ (NSPoint)unitPointForColor:(NSColor*)color {
  NSColor* c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  CGFloat h = 0, s = 0, b = 1, a = 1;
  [c getHue:&h saturation:&s brightness:&b alpha:&a];
  CGFloat r;
  if (s < 0.999) {
    r = s * 0.5;
  } else {
    r = 0.5 + MIN(1.0, (1 - b) / (1 - kDiscMinBrightness)) * 0.5;
  }
  CGFloat angle = h * 2 * M_PI;
  return NSMakePoint(r * cos(angle), r * sin(angle));
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _points = @[ [NSColor colorWithSRGBRed:0.35 green:0.55 blue:1 alpha:1] ];
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Colour picker";
    self.accessibilityHelp =
        @"Drag the markers to choose colours. White is in the centre, dark "
        @"colours are toward the edge.";
  }
  return self;
}

- (NSArray<NSColor*>*)points {
  return _points;
}

- (void)setPoints:(NSArray<NSColor*>*)points {
  _points = points.count ? [points copy] : @[ NSColor.whiteColor ];
  if (_points.count > 3) {
    _points = [_points subarrayWithRange:NSMakeRange(0, 3)];
  }
  _activeIndex = MIN(_activeIndex, (NSInteger)_points.count - 1);
  self.needsDisplay = YES;
}

- (void)setActiveIndex:(NSInteger)index {
  _activeIndex = MAX(0, MIN(index, (NSInteger)_points.count - 1));
  self.needsDisplay = YES;
}

- (BOOL)isFlipped {
  return NO;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event {
  return YES;
}

- (NSPoint)discCenter {
  return NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
}

- (CGFloat)discRadius {
  return MIN(NSWidth(self.bounds), NSHeight(self.bounds)) / 2 - kDiscInset;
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

- (NSPoint)centerOfPuckAtIndex:(NSInteger)index {
  return [self viewPointForUnit:[XNColorDiscView
                                    unitPointForColor:_points[index]]];
}

- (void)moveActivePuckToUnitPoint:(NSPoint)p {
  CGFloat len = hypot(p.x, p.y);
  if (len > 1) {
    p = NSMakePoint(p.x / len, p.y / len);
  }
  NSMutableArray* next = [_points mutableCopy];
  next[_activeIndex] = [XNColorDiscView colorForUnitPoint:p];
  _points = next;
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

- (NSBitmapImageRep*)bitmapForDiameter:(CGFloat)diameter scale:(CGFloat)scale {
  NSInteger px = MAX(1, (NSInteger)ceil(diameter * scale));
  if (_bitmap && _bitmap.pixelsWide == px) {
    return _bitmap;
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
      CGFloat ux = (x + 0.5 - half) / half;
      CGFloat uy = (half - (y + 0.5)) / half;
      CGFloat len = hypot(ux, uy);
      uint8_t* o = data + y * rep.bytesPerRow + x * 4;
      if (len > 1) {
        o[0] = o[1] = o[2] = o[3] = 0;
        continue;
      }
      NSColor* c = [XNColorDiscView colorForUnitPoint:NSMakePoint(ux, uy)];
      CGFloat r, g, b, a;
      [c getRed:&r green:&g blue:&b alpha:&a];
      o[0] = (uint8_t)lround(r * 255);
      o[1] = (uint8_t)lround(g * 255);
      o[2] = (uint8_t)lround(b * 255);
      o[3] = 255;
    }
  }
  rep.size = NSMakeSize(diameter, diameter);
  _bitmap = rep;
  return rep;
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
  CGFloat scale = self.window.backingScaleFactor ?: 2;
  NSBitmapImageRep* rep = [self bitmapForDiameter:R * 2 scale:scale];
  NSRect discRect = NSMakeRect(c.x - R, c.y - R, R * 2, R * 2);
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
    BOOL active = i == _activeIndex;
    if (i == _activeIndex) {
      continue;
    }
    [self drawPuck:i active:active];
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
    NSColor* ink = [_points[i] brightnessComponent] > 0.6 ? NSColor.blackColor
                                                           : NSColor.whiteColor;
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
  return [self initWithSpace:space profileText:nil profileNote:nil];
}

- (instancetype)initWithSpace:(XNSpace*)space
                  profileText:(NSString*)profileText
                  profileNote:(NSString*)profileNote {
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
      initWithFrame:NSMakeRect(kPanelPad, y, contentWidth, contentWidth)];
  _disc.autoresizingMask = NSViewNotSizable;
  if (space.backgroundPoints.count) {
    _disc.points = space.backgroundPoints;
  }
  __weak XNCustomizeSpacePanel* weakSelf = self;
  _disc.onChange = ^{
    [weakSelf discChanged];
  };
  [self addSubview:_disc];
  y += contentWidth + 8;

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
  if (profileText.length) {
    // Read-only: a Space keeps its profile (moving it would leave its
    // cookies and logins behind; docs/xenon-decisions.md, phase F).
    y += 12;
    NSTextField* profileTitle = XNLabel(
        @"Profile", [XNTheme fontOfSize:12 weight:NSFontWeightSemibold],
        XNTheme.secondaryText);
    profileTitle.frame = NSMakeRect(kPanelPad, y + 2, 64, 16);
    [self addSubview:profileTitle];
    _profileLabel = XNLabel(profileText, [XNTheme fontOfSize:12 weight:NSFontWeightRegular],
                            XNTheme.primaryText);
    _profileLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _profileLabel.frame = NSMakeRect(kPanelPad + 70, y + 2, contentWidth - 70, 16);
    _profileLabel.accessibilityLabel = @"Profile";
    _profileLabel.accessibilityValue = profileText;
    [self addSubview:_profileLabel];
    y += 20;
    if (profileNote.length) {
      _profileNoteLabel = XNLabel(profileNote, [XNTheme fontOfSize:11 weight:NSFontWeightRegular],
                                  XNTheme.secondaryText);
      _profileNoteLabel.lineBreakMode = NSLineBreakByWordWrapping;
      _profileNoteLabel.maximumNumberOfLines = 3;
      _profileNoteLabel.preferredMaxLayoutWidth = contentWidth;
      // Plain frame (no constraints): keep the measured two-line height.
      _profileNoteLabel.translatesAutoresizingMaskIntoConstraints = YES;
      const CGFloat noteHeight =
          ceil([_profileNoteLabel sizeThatFits:NSMakeSize(contentWidth, CGFLOAT_MAX)].height);
      _profileNoteLabel.frame = NSMakeRect(kPanelPad, y + 2, contentWidth, MAX(noteHeight, 14));
      [self addSubview:_profileNoteLabel];
      y += MAX(noteHeight, 14) + 2;
    }
  }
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

- (void)refreshControls {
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
        (on ? NSColor.controlAccentColor : NSColor.separatorColor).CGColor;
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
  NSPoint u = [XNColorDiscView unitPointForColor:_disc.points[_disc.activeIndex]];
  CGFloat hue = atan2(u.y, u.x) / (2 * M_PI) + 1.0 / 3;
  NSMutableArray* next = [_disc.points mutableCopy];
  [next addObject:SRGBFromHSB(hue, 0.7, 1)];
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
