// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_command_bar.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

const NSInteger kXNCommandBarRowCount = 6;

namespace {

constexpr CGFloat kPanelWidth = 740;
constexpr CGFloat kInputHeight = 56;
constexpr CGFloat kRowHeight = 44;
constexpr CGFloat kListInset = 8;
constexpr CGFloat kPanelRadius = 18;
constexpr CGFloat kPanelHeight =
    kInputHeight + 1 + kListInset * 2 + kRowHeight * 6;
constexpr CGFloat kAppearScale = 0.96;
constexpr NSTimeInterval kAppearDuration = 0.2;
constexpr NSTimeInterval kDismissDuration = 0.15;
constexpr CGFloat kMicSize = 32;

BOOL gSuppressDictation = NO;

struct Site {
  NSString* title;
  NSString* url;
};
const Site kSites[] = {
    {@"Google", @"https://www.google.com"},
    {@"YouTube", @"https://www.youtube.com"},
    {@"GitHub", @"https://github.com"},
    {@"Wikipedia", @"https://en.wikipedia.org"},
    {@"Reddit", @"https://www.reddit.com"},
    {@"Hacker News", @"https://news.ycombinator.com"},
    {@"Apple", @"https://www.apple.com"},
    {@"Amazon", @"https://www.amazon.com"},
};

NSColor* ColorFor(NSString* s) {
  static NSArray<NSColor*>* palette;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    palette = @[
      XNHex(0x0a84ff, 1), XNHex(0x34c759, 1), XNHex(0xff9f0a, 1),
      XNHex(0xaf52de, 1), XNHex(0xff375f, 1), XNHex(0x5ac8fa, 1),
      XNHex(0x5856d6, 1), XNHex(0xffcc00, 1)
    ];
  });
  NSString* host = [NSURL URLWithString:s].host ?: s;
  NSUInteger h = 0;
  for (NSUInteger i = 0; i < host.length; ++i) {
    h = h * 31 + [host characterAtIndex:i];
  }
  return palette[h % palette.count];
}

NSString* Key(NSString* url) {
  NSString* k = url.lowercaseString;
  while ([k hasSuffix:@"/"]) {
    k = [k substringToIndex:k.length - 1];
  }
  return k;
}

CATransform3D CentredScale(NSView* view, CGFloat scale) {
  CGFloat cx = NSMidX(view.bounds), cy = NSMidY(view.bounds);
  return CATransform3DTranslate(
      CATransform3DScale(CATransform3DMakeTranslation(cx, cy, 0), scale, scale,
                         1),
      -cx, -cy, 0);
}

}  // namespace

@implementation XNSuggestion
- (instancetype)init {
  if ((self = [super init])) {
    _matchIndex = -1;
  }
  return self;
}
@end

#pragma mark - Row

@interface XNCommandBarRow : XNSelectableBoxView
// The Space colour the selected row takes (nil: the neutral selection).
@property(nonatomic, strong, nullable) NSColor* spaceColor;
- (void)configureWith:(nullable XNSuggestion*)s
                model:(nullable id<XNBrowserModelProtocol>)model;
@end

@implementation XNCommandBarRow {
  NSImageView* _icon;
  NSTextField* _title;
  NSTextField* _subtitle;
  XNSuggestion* _current;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.cornerRadius = 11;
    self.selectedTint = XNTheme.selectionGlassTint;
    self.pressEffect = YES;
    self.pressStyle = XNPressStyleShrink;
    _icon = [[NSImageView alloc] init];
    _icon.translatesAutoresizingMaskIntoConstraints = NO;
    _icon.imageScaling = NSImageScaleProportionallyDown;
    _title = XNLabel(@"", [XNTheme fontOfSize:14 weight:NSFontWeightMedium],
                     XNTheme.primaryText);
    _subtitle = XNLabel(@"", [XNTheme fontOfSize:12.5 weight:NSFontWeightRegular],
                        [XNTheme textWithAlpha:0.5]);
    for (NSTextField* t in @[ _title, _subtitle ]) {
      t.translatesAutoresizingMaskIntoConstraints = NO;
      t.lineBreakMode = NSLineBreakByTruncatingTail;
      t.usesSingleLineMode = YES;
    }
    [_title setContentCompressionResistancePriority:760
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_subtitle setContentCompressionResistancePriority:740
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:_icon];
    [self addSubview:_title];
    [self addSubview:_subtitle];
    NSLayoutConstraint* titleMax = [_title.trailingAnchor
        constraintLessThanOrEqualToAnchor:self.trailingAnchor
                                 constant:-14];
    XNActivate(@[
      [_icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
      [_icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_icon.widthAnchor constraintEqualToConstant:22],
      [_icon.heightAnchor constraintEqualToConstant:22],
      [_title.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor
                                           constant:12],
      [_title.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      titleMax,
      [_subtitle.leadingAnchor constraintEqualToAnchor:_title.trailingAnchor
                                              constant:10],
      [_subtitle.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [_subtitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor
                                                         constant:-14],
      [self.heightAnchor constraintEqualToConstant:kRowHeight - 2],
    ]);
  }
  return self;
}

- (void)showSymbol:(NSString*)name
         secondary:(BOOL)secondary
        suggestion:(XNSuggestion*)s {
  _icon.image = [XNTheme symbol:name pointSize:15 weight:NSFontWeightRegular];
  _icon.contentTintColor =
      secondary ? NSColor.secondaryLabelColor : [XNTheme textWithAlpha:0.7];
  s.iconKind = XNSuggestionIconSymbol;
  s.iconSymbol = name;
}

- (void)showFavicon:(NSImage*)image suggestion:(XNSuggestion*)s {
  NSImage* copy = [image copy];
  copy.size = NSMakeSize(16, 16);
  _icon.image = copy;
  _icon.contentTintColor = nil;
  s.iconKind = XNSuggestionIconFavicon;
  s.iconSymbol = nil;
}

// |text| with |matches| emphasised (autocomplete match classification).
- (void)setText:(NSString*)text
        matches:(NSArray<NSValue*>*)matches
        onLabel:(NSTextField*)label
           font:(NSFont*)font
       boldFont:(NSFont*)bold
          color:(NSColor*)color {
  text = text ?: @"";
  if (matches.count == 0) {
    label.attributedStringValue = [[NSAttributedString alloc] initWithString:@""];
    label.font = font;
    label.textColor = color;
    label.stringValue = text;
    return;
  }
  NSMutableAttributedString* a = [[NSMutableAttributedString alloc]
      initWithString:text
          attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : color}];
  for (NSValue* v in matches) {
    NSRange r = NSIntersectionRange(v.rangeValue, NSMakeRange(0, text.length));
    if (r.length) {
      [a addAttribute:NSFontAttributeName value:bold range:r];
    }
  }
  NSMutableParagraphStyle* p = [[NSMutableParagraphStyle alloc] init];
  p.lineBreakMode = NSLineBreakByTruncatingTail;
  [a addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(0, text.length)];
  label.attributedStringValue = a;
}

- (void)applyText {
  XNSuggestion* s = _current;
  if (!s) return;
  [self setText:s.title
          matches:s.titleMatches
          onLabel:_title
             font:[XNTheme fontOfSize:14 weight:NSFontWeightRegular]
         boldFont:[XNTheme fontOfSize:14 weight:NSFontWeightSemibold]
            color:XNTheme.primaryText];
  if (s.titleMatches.count == 0) {
    _title.font = [XNTheme fontOfSize:14 weight:NSFontWeightMedium];
  }
  [self setText:s.subtitle
          matches:s.subtitleMatches
          onLabel:_subtitle
             font:[XNTheme fontOfSize:12.5 weight:NSFontWeightRegular]
         boldFont:[XNTheme fontOfSize:12.5 weight:NSFontWeightSemibold]
            color:[XNTheme textWithAlpha:self.selected ? 0.62 : 0.5]];
}

- (void)configureWith:(XNSuggestion*)s model:(id<XNBrowserModelProtocol>)model {
  _current = s;
  self.hidden = s == nil;
  if (!s) {
    return;
  }
  [self applyText];
  if (!XNTheme.symbolPlaceholders) {
    // Mock look (standalone).
    if (s.swatch) {
      _icon.image = [XNTheme swatchWithColor:s.swatch size:20 cornerRadius:6];
      _icon.contentTintColor = nil;
      s.iconKind = XNSuggestionIconSwatch;
    } else {
      [self showSymbol:s.symbol ?: @"magnifyingglass" secondary:NO suggestion:s];
    }
    return;
  }
  // Real browser: favicon when there is one, else a symbol. Never a swatch.
  if (s.kind == XNSuggestionKindCommand) {
    [self showSymbol:s.symbol ?: @"gearshape" secondary:NO suggestion:s];
    return;
  }
  if (s.kind == XNSuggestionKindSearch ||
      (s.kind == XNSuggestionKindTyped && ![s.symbol isEqualToString:@"globe"])) {
    [self showSymbol:@"magnifyingglass" secondary:NO suggestion:s];
    return;
  }
  if (s.kind == XNSuggestionKindSwitchTab && s.tab.favicon) {
    [self showFavicon:s.tab.favicon suggestion:s];
    return;
  }
  NSString* url = s.tab.url ?: (XNURLForInput(s.input ?: @"") ?: s.input);
  [self showSymbol:@"globe" secondary:YES suggestion:s];
  if (!url.length) {
    return;
  }
  __weak XNCommandBarRow* weakSelf = self;
  NSImage* cached = [model faviconForPageURL:url
                                  completion:^(NSImage* image) {
                                    XNCommandBarRow* row = weakSelf;
                                    if (row && image && row->_current == s) {
                                      [row showFavicon:image suggestion:s];
                                    }
                                  }];
  if (cached) {
    [self showFavicon:cached suggestion:s];
  }
}

- (void)setSelected:(BOOL)selected {
  [super setSelected:selected];
  BOOL glass = XNSelectableBoxView.usesGlassSelection;
  self.fillColor = (selected && !glass)
                       ? (_spaceColor ? [_spaceColor colorWithAlphaComponent:0.26] : XNTheme.tabActiveFill)
                       : nil;
  [self applyText];
}

- (void)setSpaceColor:(NSColor*)color {
  _spaceColor = color;
  self.selectedTint = color ? [color colorWithAlphaComponent:0.32] : XNTheme.selectionGlassTint;
  [self setSelected:self.selected];
}

@end

#pragma mark - XNCommandBar

@interface XNCommandBar () <NSTextFieldDelegate>
@end

@implementation XNCommandBar {
  __weak id<XNBrowserModelProtocol> _model;
  XNBoxView* _dim;
  NSView* _panel;
  CALayer* _shadowLayer;
  XNGlassView* _glass;
  XNEdgeFadeTextField* _field;
  XNGlassView* _micGlass;
  XNIconButton* _mic;
  NSMutableArray<XNCommandBarRow*>* _rows;
  NSArray<XNSuggestion*>* _suggestions;
  NSInteger _selected;
  BOOL _listening;
  BOOL _closing;
  CGFloat _targetScale;
  CGFloat _targetAlpha;
  // Real autocomplete (nil with the mock engine).
  id<XNAutocompleteSession> _session;
  // What the user typed (the field may also hold an inline completion).
  NSString* _userText;
  BOOL _sessionPrepared;
}

+ (BOOL)suppressDictationForTesting {
  return gSuppressDictation;
}
+ (void)setSuppressDictationForTesting:(BOOL)v {
  gSuppressDictation = v;
}

- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model {
  if ((self = [self initDeferringSessionWithModel:model])) {
    [self prepareSession];
    [self reloadSuggestions];
  }
  return self;
}

- (instancetype)initDeferringSessionWithModel:(id<XNBrowserModelProtocol>)model {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _model = model;
    _rows = [NSMutableArray array];
    _targetScale = 1;
    _targetAlpha = 1;
    self.wantsLayer = YES;

    _dim = [[XNBoxView alloc] init];
    _dim.fillColor = XNDynamicColor(XNRGBA(0, 0, 0, 0.10), XNRGBA(0, 0, 0, 0.22));
    // A click on the dim (outside the panel) dismisses. Being clickable also
    // makes it take the first click and never drag the window.
    __weak XNCommandBar* weakSelf = self;
    _dim.onClick = ^(NSEvent* e) {
      [weakSelf requestDismiss];
    };
    [self addSubview:_dim];
    XNPinEdges(_dim, self, NSEdgeInsetsZero);

    _panel = [[XNFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPanelWidth, kPanelHeight)];
    _panel.wantsLayer = YES;
    [self addSubview:_panel];
    _shadowLayer = [CALayer layer];
    [_panel.layer addSublayer:_shadowLayer];

    // Same material as the find bar (xn_find_bar_view.mm): Regular glass,
    // fully, over a within-window backdrop blur, under a frosted fill and a
    // hairline rim, so it stays legible over any page.
    _glass = [[XNGlassView alloc] initWithFrame:_panel.bounds];
    _glass.cornerRadius = kPanelRadius;
    _glass.glassStyleClear = NO;
    _glass.strength = 1;
    _glass.blur = 1;
    _glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [_panel addSubview:_glass];
    XNBoxView* frost = [[XNBoxView alloc] initWithFrame:_panel.bounds];
    frost.cornerRadius = kPanelRadius;
    frost.fillColor = XNDynamicColor(XNRGBA(250, 250, 252, 0.72),
                                     XNRGBA(38, 38, 42, 0.70));
    frost.borderColor = XNDynamicColor(XNRGBA(0, 0, 0, 0.10),
                                       XNRGBA(255, 255, 255, 0.14));
    frost.borderWidth = 0.5;
    _glass.contentView = frost;
    XNFlippedView* content = [[XNFlippedView alloc] initWithFrame:frost.bounds];
    content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [frost addSubview:content];
    [self buildContent:content];
    _userText = @"";
  }
  return self;
}

- (id<XNBrowserModelProtocol>)model {
  return _model;
}

- (void)setModel:(id<XNBrowserModelProtocol>)model {
  if (!_sessionPrepared) {
    _model = model;
  }
}

- (void)prepareSession {
  if (_sessionPrepared || _closing) {
    return;
  }
  _sessionPrepared = YES;
  _session = [_model makeAutocompleteSession];
  [self observeSession];
}

- (void)buildContent:(NSView*)content {
  NSImageView* search = [NSImageView
      imageViewWithImage:[XNTheme symbol:@"magnifyingglass"
                               pointSize:17
                                  weight:NSFontWeightMedium]];
  search.translatesAutoresizingMaskIntoConstraints = NO;
  search.contentTintColor = [XNTheme textWithAlpha:0.5];
  [content addSubview:search];

  // Single line: a long URL scrolls and fades at the edge, never wraps.
  _field = [[XNEdgeFadeTextField alloc] init];
  _field.translatesAutoresizingMaskIntoConstraints = NO;
  _field.bordered = NO;
  _field.bezeled = NO;
  _field.drawsBackground = NO;
  _field.focusRingType = NSFocusRingTypeNone;
  _field.font = [XNTheme fontOfSize:18 weight:NSFontWeightRegular];
  _field.textColor = XNTheme.primaryText;
  _field.placeholderAttributedString = [[NSAttributedString alloc]
      initWithString:@"Search or enter address"
          attributes:@{
            NSFontAttributeName : [XNTheme fontOfSize:18 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName : [XNTheme textWithAlpha:0.38],
          }];
  _field.delegate = self;
  _field.usesSingleLineMode = YES;
  [content addSubview:_field];

  _mic = [XNIconButton buttonWithSymbol:@"mic"
                              pointSize:14
                                  alpha:0.7
                                 target:self
                                 action:@selector(toggleDictation:)];
  _mic.diameter = kMicSize;
  _mic.toolTip = @"Dictate";
  _micGlass = [[XNGlassView alloc] init];
  _micGlass.translatesAutoresizingMaskIntoConstraints = NO;
  _micGlass.cornerRadius = kMicSize / 2;
  _micGlass.contentView = _mic;
  [content addSubview:_micGlass];

  XNBoxView* rule = [[XNBoxView alloc] init];
  rule.fillColor = XNTheme.sidebarHairline;
  [content addSubview:rule];

  XNActivate(@[
    [search.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
    [search.centerYAnchor constraintEqualToAnchor:content.topAnchor
                                         constant:kInputHeight / 2],
    [_field.leadingAnchor constraintEqualToAnchor:search.trailingAnchor constant:12],
    [_field.trailingAnchor constraintEqualToAnchor:_micGlass.leadingAnchor
                                          constant:-10],
    [_field.centerYAnchor constraintEqualToAnchor:search.centerYAnchor],
    [_micGlass.trailingAnchor constraintEqualToAnchor:content.trailingAnchor
                                             constant:-14],
    [_micGlass.centerYAnchor constraintEqualToAnchor:search.centerYAnchor],
    [_micGlass.widthAnchor constraintEqualToConstant:kMicSize],
    [_micGlass.heightAnchor constraintEqualToConstant:kMicSize],
    [rule.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
    [rule.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    [rule.topAnchor constraintEqualToAnchor:content.topAnchor constant:kInputHeight],
    [rule.heightAnchor constraintEqualToConstant:1],
  ]);

  __weak XNCommandBar* weakSelf = self;
  for (NSInteger i = 0; i < kXNCommandBarRowCount; ++i) {
    XNCommandBarRow* row = [[XNCommandBarRow alloc] init];
    NSInteger index = i;
    row.onHoverChanged = ^(BOOL hovered) {
      if (hovered) [weakSelf selectSuggestionAtIndex:index];
    };
    row.onClick = ^(NSEvent* e) {
      [weakSelf activateSuggestionAtIndex:index];
    };
    [content addSubview:row];
    XNActivate(@[
      [row.leadingAnchor constraintEqualToAnchor:content.leadingAnchor
                                        constant:kListInset],
      [row.trailingAnchor constraintEqualToAnchor:content.trailingAnchor
                                         constant:-kListInset],
      [row.topAnchor constraintEqualToAnchor:content.topAnchor
                                    constant:kInputHeight + 1 + kListInset +
                                             i * kRowHeight + 1],
    ]);
    row.spaceColor = _spaceColor;
    [_rows addObject:row];
  }
}

#pragma mark Layout

- (BOOL)isFlipped {
  return YES;
}

- (void)layout {
  [super layout];
  // Centred on the window, top edge at 30% of its height.
  NSRect area = self.bounds;
  CGFloat w = std::min(kPanelWidth, NSWidth(area) - 32);
  CGFloat x = NSMidX(area) - w / 2;
  CGFloat y = NSMinY(area) + NSHeight(area) * 0.30;
  NSRect frame = NSMakeRect(x, round(y), w, kPanelHeight);
  if (!NSEqualRects(_panel.frame, frame)) {
    _panel.frame = frame;
  }
  [self updateShadow];
}

- (void)setContentRect:(NSRect)contentRect {
  _contentRect = contentRect;
  self.needsLayout = YES;
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  self.needsLayout = YES;
}

// Soft shadow outside the glass only, so it never shows through the glass.
- (void)updateShadow {
  NSRect b = _panel.bounds;
  CGFloat pad = 120;
  _shadowLayer.frame = NSInsetRect(b, -pad, -pad);
  CGRect local = CGRectMake(pad, pad, NSWidth(b), NSHeight(b));
  CGPathRef round = CGPathCreateWithRoundedRect(local, kPanelRadius, kPanelRadius, nullptr);
  CGMutablePathRef outside = CGPathCreateMutable();
  CGPathAddRect(outside, nullptr, _shadowLayer.bounds);
  CGPathAddPath(outside, nullptr, round);
  CAShapeLayer* mask = [CAShapeLayer layer];
  mask.frame = _shadowLayer.bounds;
  mask.path = outside;
  mask.fillRule = kCAFillRuleEvenOdd;
  _shadowLayer.mask = mask;
  _shadowLayer.shadowPath = round;
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    self->_shadowLayer.shadowColor =
        XNDynamicColor(XNRGBA(0, 0, 0, 0.28), XNRGBA(0, 0, 0, 0.55)).CGColor;
  }];
  _shadowLayer.shadowOpacity = 1;
  _shadowLayer.shadowRadius = 28;
  _shadowLayer.shadowOffset = CGSizeMake(0, -12);
  CGPathRelease(round);
  CGPathRelease(outside);
}

#pragma mark Events

- (NSView*)hitTest:(NSPoint)point {
  if (_closing) {
    return nil;
  }
  return [super hitTest:point];
}

- (void)mouseDown:(NSEvent*)event {
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  if (!NSPointInRect(p, _panel.frame)) {
    [self requestDismiss];
  }
}

- (void)cancelOperation:(id)sender {
  [self requestDismiss];
}

- (void)requestDismiss {
  if (_onDismiss) {
    _onDismiss();
  } else {
    [self dismissAnimated];
  }
}

- (BOOL)control:(NSControl*)control
               textView:(NSTextView*)textView
    doCommandBySelector:(SEL)selector {
  if (selector == @selector(insertNewline:)) {
    [self activateSelection];
    return YES;
  }
  if (selector == @selector(cancelOperation:)) {
    [self requestDismiss];
    return YES;
  }
  if (selector == @selector(moveDown:) || selector == @selector(insertTab:)) {
    [self moveSelectionBy:1];
    return YES;
  }
  if (selector == @selector(moveUp:) || selector == @selector(insertBacktab:)) {
    [self moveSelectionBy:-1];
    return YES;
  }
  return NO;
}

- (void)controlTextDidChange:(NSNotification*)note {
  if (!_session) {
    [self reloadSuggestions];
    return;
  }
  NSString* old = _userText ?: @"";
  NSString* text = _field.currentEditor.string ?: _field.stringValue;
  _userText = [text copy];
  // As the omnibox: no inline completion right after a deletion (Backspace
  // removing the completion, or shrinking the text), or with the caret
  // anywhere but at the end.
  BOOL deleted = text.length <= old.length && [old hasPrefix:text];
  NSText* editor = _field.currentEditor;
  BOOL caretAtEnd = !editor || (editor.selectedRange.location == text.length &&
                                editor.selectedRange.length == 0);
  [self startAutocompletePreventingInline:deleted || !caretAtEnd];
}

#pragma mark Suggestions

- (NSString*)queryText {
  return _field.stringValue;
}

- (void)setQueryText:(NSString*)text {
  _field.stringValue = text ?: @"";
  NSText* editor = _field.currentEditor;
  if (editor) {
    editor.string = _field.stringValue;
  }
  _userText = [_field.stringValue copy];
  [self reloadSuggestions];
}

- (id<XNAutocompleteSession>)autocompleteSession {
  return _session;
}

- (void)observeSession {
  __weak XNCommandBar* weakSelf = self;
  _session.onUpdate = ^(NSArray<XNSuggestion*>* list, NSString* inlineText) {
    [weakSelf showSessionSuggestions:list inlineAutocompletion:inlineText];
  };
}

- (void)setMode:(XNCommandBarMode)mode {
  if (_mode == mode) return;
  _mode = mode;
  if (_session && !_closing) {
    [self startAutocompletePreventingInline:YES];
  }
}

- (void)startAutocompletePreventingInline:(BOOL)prevent {
  [_session startWithText:_userText ?: @""
                     newTab:_mode == XNCommandBarModeNewTab
  preventInlineAutocomplete:prevent];
}

- (void)showSessionSuggestions:(NSArray<XNSuggestion*>*)list
          inlineAutocompletion:(NSString*)inlineText {
  if (_closing) return;
  NSMutableArray<XNSuggestion*>* merged = [list mutableCopy];
  NSArray<XNSuggestion*>* commands = [self commandSuggestionsForText:_userText ?: @""];
  for (XNSuggestion* command in commands) {
    [merged insertObject:command atIndex:MIN((NSUInteger)1, merged.count)];
  }
  while ((NSInteger)merged.count > kXNCommandBarRowCount) [merged removeLastObject];
  _suggestions = [merged copy];
  for (NSInteger i = 0; i < kXNCommandBarRowCount; ++i) {
    XNSuggestion* s = i < (NSInteger)_suggestions.count ? _suggestions[i] : nil;
    [_rows[i] configureWith:s model:_model];
  }
  _selected = 0;
  [self applySelection];
  // Inline autocompletion: the rest of the default match, selected, after
  // what the user typed (only while the field still holds exactly that,
  // possibly plus a previous completion).
  NSText* editor = _field.currentEditor;
  NSString* user = _userText ?: @"";
  if (!editor) return;
  NSString* now = editor.string;
  NSRange sel = editor.selectedRange;
  BOOL plain = [now isEqualToString:user] && sel.location == user.length && sel.length == 0;
  BOOL completed = now.length > user.length && [now hasPrefix:user] &&
                   sel.location == user.length && NSMaxRange(sel) == now.length;
  if (!plain && !completed) return;
  NSString* want = inlineText.length ? [user stringByAppendingString:inlineText] : user;
  if (![now isEqualToString:want]) {
    editor.string = want;
  }
  editor.selectedRange = NSMakeRange(user.length, want.length - user.length);
}

- (NSArray<XNSuggestion*>*)suggestions {
  return _suggestions;
}

- (void)setSpaceColor:(NSColor*)color {
  _spaceColor = color;
  for (XNCommandBarRow* row in _rows) {
    row.spaceColor = color;
  }
}

- (NSInteger)selectedIndex {
  return _selected;
}

- (NSArray<NSView*>*)rowViews {
  return _rows;
}

// Actions that match what was typed (Delete Space… for "delete", "space", ...).
- (NSArray<XNSuggestion*>*)commandSuggestionsForText:(NSString*)text {
  NSString* needle = [text stringByTrimmingCharactersInSet:
                               NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
  NSMutableArray<XNSuggestion*>* out = [NSMutableArray array];
  if (needle.length >= 3 && [_model canDeleteSpace:_model.store.space] &&
      ([@"delete space" containsString:needle] || [needle hasPrefix:@"delete"])) {
    XNSuggestion* s = [[XNSuggestion alloc] init];
    s.kind = XNSuggestionKindCommand;
    s.title = @"Delete Space…";
    s.subtitle = [NSString stringWithFormat:@"Delete “%@” and everything in it",
                                            _model.store.space.name];
    s.symbol = @"trash";
    s.commandName = @"deleteSpace";
    [out addObject:s];
  }
  return out;
}

- (NSArray<XNSuggestion*>*)computeSuggestions {
  NSString* text = [_field.stringValue
      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSMutableArray<XNSuggestion*>* out = [NSMutableArray array];
  NSMutableSet<NSString*>* seen = [NSMutableSet set];
  auto full = [&] { return (NSInteger)out.count >= kXNCommandBarRowCount; };
  auto add = [&](XNSuggestionKind kind, NSString* title, NSString* subtitle,
                 NSString* input, XNTab* tab, NSString* symbol, NSColor* swatch,
                 NSString* dedupe) {
    if (full()) return;
    if (dedupe) {
      if ([seen containsObject:Key(dedupe)]) return;
      [seen addObject:Key(dedupe)];
    }
    XNSuggestion* s = [[XNSuggestion alloc] init];
    s.kind = kind;
    s.title = title;
    s.subtitle = subtitle;
    s.input = input;
    s.tab = tab;
    s.symbol = symbol;
    s.swatch = swatch;
    [out addObject:s];
  };

  // Open tabs: the current space first, then the others; favorites last.
  NSMutableArray<XNTab*>* tabs = [NSMutableArray array];
  NSArray<XNSpace*>* spaces = _model.spaceList.spaces;
  NSMutableArray<XNSpace*>* order = [NSMutableArray arrayWithObject:_model.store.space];
  for (XNSpace* s in spaces) {
    if (s != _model.store.space) [order addObject:s];
  }
  for (XNSpace* s in order) {
    for (XNTab* t in s.tabs) {
      if (!t.isNewTabPage) [tabs addObject:t];
    }
  }
  for (XNTab* t in _model.store.favorites) {
    if (!t.isNewTabPage) [tabs addObject:t];
  }
  auto addTab = [&](XNTab* t) {
    add(XNSuggestionKindSwitchTab, t.title, @"Switch to Tab", nil, t, nil,
        t.faviconColor, t.url);
  };
  auto addHistory = [&](XNHistoryEntry* e) {
    add(XNSuggestionKindHistory, e.title, e.url, e.url, nil, nil,
        e.faviconColor ?: ColorFor(e.url), e.url);
  };
  auto addSite = [&](const Site& s) {
    add(XNSuggestionKindSite, s.title, s.url, s.url, nil, nil, ColorFor(s.url),
        s.url);
  };

  if (text.length == 0) {
    // Recent history, then open tabs, then popular sites.
    NSInteger n = 0;
    for (XNHistoryEntry* e in _model.history) {
      if (n++ >= 3) break;
      addHistory(e);
    }
    for (XNTab* t in tabs) {
      if (t != _model.store.activeTab) addTab(t);
    }
    for (XNHistoryEntry* e in _model.history) addHistory(e);
    for (const Site& s : kSites) addSite(s);
    return out;
  }

  // 1. The typed text itself.
  BOOL isURL = XNInputLooksLikeURL(text);
  add(XNSuggestionKindTyped, text,
      isURL ? (XNURLForInput(text) ?: text) : @"Search", text, nil,
      isURL ? @"globe" : @"magnifyingglass", nil, nil);

  // Matching actions (Delete Space…).
  for (XNSuggestion* command in [self commandSuggestionsForText:text]) {
    if (!full()) [out addObject:command];
  }

  // 2. Matches (at most 4, so at least one search suggestion remains).
  NSString* needle = text.lowercaseString;
  auto matches = [&](NSString* title, NSString* url) {
    return [title.lowercaseString containsString:needle] ||
           [url.lowercaseString containsString:needle];
  };
  NSInteger limit = kXNCommandBarRowCount - 2;  // Typed row + 1 search.
  auto room = [&] { return (NSInteger)out.count <= limit; };
  for (XNTab* t in tabs) {
    if (room() && matches(t.title, t.url)) addTab(t);
  }
  for (XNHistoryEntry* e in _model.history) {
    if (room() && matches(e.title, e.url)) addHistory(e);
  }
  for (const Site& s : kSites) {
    if (room() && matches(s.title, s.url)) addSite(s);
  }

  // 3. Search suggestions fill the rest.
  for (NSString* suffix in @[
         @"wikipedia", @"reviews", @"news", @"meaning", @"youtube", @"price",
         @"images", @"tutorial"
       ]) {
    NSString* q = [NSString stringWithFormat:@"%@ %@", text, suffix];
    add(XNSuggestionKindSearch, q, @"Search", q, nil, @"magnifyingglass", nil,
        [@"search:" stringByAppendingString:q]);
  }
  return out;
}

- (void)reloadSuggestions {
  if (_session) {
    // Prefilled / programmatic text: never inline-complete it.
    [self startAutocompletePreventingInline:YES];
    return;
  }
  _suggestions = [self computeSuggestions];
  for (NSInteger i = 0; i < kXNCommandBarRowCount; ++i) {
    XNSuggestion* s = i < (NSInteger)_suggestions.count ? _suggestions[i] : nil;
    [_rows[i] configureWith:s model:_model];
  }
  _selected = 0;
  [self applySelection];
}

- (void)applySelection {
  for (NSInteger i = 0; i < (NSInteger)_rows.count; ++i) {
    _rows[i].selected = i == _selected;
  }
}

- (void)selectSuggestionAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_suggestions.count ||
      index == _selected) {
    return;
  }
  _selected = index;
  [self applySelection];
}

- (void)moveSelectionBy:(NSInteger)delta {
  NSInteger n = _suggestions.count;
  if (n == 0) return;
  NSInteger next = ((_selected + delta) % n + n) % n;
  _selected = -1;  // Force the change through selectSuggestionAtIndex:.
  [self selectSuggestionAtIndex:next];
}

- (void)activateSelection {
  [self activateSuggestionAtIndex:_selected];
}

- (void)activateSuggestionAtIndex:(NSInteger)index {
  if (_closing) {
    return;
  }
  if (index >= 0 && index < (NSInteger)_suggestions.count &&
      _suggestions[index].kind == XNSuggestionKindCommand) {
    NSString* name = _suggestions[index].commandName;
    [self stopSession];
    [self requestDismiss];
    if (_onCommand && name) {
      _onCommand(name);
    }
    return;
  }
  if (_session) {
    BOOL newTab = _mode == XNCommandBarModeNewTab;
    if (index >= 0 && index < (NSInteger)_suggestions.count) {
      [_session openSuggestion:_suggestions[index] newTab:newTab];
    } else if (index == 0 && _field.stringValue.length) {
      // Nothing came back (e.g. no search engine): plain navigation.
      if (newTab) {
        [_model openNewTabWithInput:_field.stringValue];
      } else {
        [_model navigateActiveTabTo:_field.stringValue];
      }
    } else {
      return;
    }
    [self stopSession];
    [self requestDismiss];
    return;
  }
  if (index < 0 || index >= (NSInteger)_suggestions.count) {
    return;
  }
  XNSuggestion* s = _suggestions[index];
  id<XNBrowserModelProtocol> model = _model;
  if (s.kind == XNSuggestionKindSwitchTab && s.tab) {
    [model selectTab:s.tab];
  } else if (s.input.length) {
    if (_mode == XNCommandBarModeNewTab) {
      [model openNewTabWithInput:s.input];
    } else {
      [model navigateActiveTabTo:s.input];
    }
  }
  [self requestDismiss];
}

#pragma mark Dictation

- (BOOL)listening {
  return _listening;
}

- (NSView*)micButton {
  return _mic;
}

- (NSView*)panel {
  return _panel;
}

- (NSTextField*)field {
  return _field;
}

- (void)toggleDictation:(id)sender {
  if (_listening) {
    if (!gSuppressDictation) {
      [NSApp sendAction:@selector(stopDictation:) to:nil from:self];
    }
    [self setListening:NO];
    return;
  }
  if (!gSuppressDictation) {
    [self.window makeFirstResponder:_field];
    // Unavailable dictation just leaves the visual state toggled.
    [NSApp sendAction:@selector(startDictation:) to:nil from:self];
  }
  [self setListening:YES];
}

- (void)setListening:(BOOL)listening {
  _listening = listening;
  [_mic setSymbol:listening ? @"mic.fill" : @"mic" pointSize:14];
  _mic.enabledTint = listening ? XNTheme.accent : [XNTheme textWithAlpha:0.7];
  _micGlass.tintColor =
      listening ? [XNTheme.accent colorWithAlphaComponent:0.28] : nil;
  _micGlass.wantsLayer = YES;
  CALayer* layer = _micGlass.layer;
  [layer removeAnimationForKey:@"xn.pulse"];
  if (listening) {
    CABasicAnimation* pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
    pulse.fromValue = @1.0;
    pulse.toValue = @0.55;
    pulse.duration = 0.8;
    pulse.autoreverses = YES;
    pulse.repeatCount = HUGE_VALF;
    pulse.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [layer addAnimation:pulse forKey:@"xn.pulse"];
  }
}

#pragma mark Presentation

- (CGFloat)targetScale {
  return _targetScale;
}
- (CGFloat)targetAlpha {
  return _targetAlpha;
}

- (CGFloat)shownScale {
  CALayer* l = _panel.layer;
  CALayer* shown = l.presentationLayer ?: l;
  return shown.transform.m11;
}

- (CGFloat)shownAlpha {
  CALayer* l = _panel.layer;
  CALayer* shown = l.presentationLayer ?: l;
  return shown.opacity;
}

// One transaction: panel scale + panel alpha + dim alpha, together.
- (void)animateToScale:(CGFloat)scale
                 alpha:(CGFloat)alpha
              duration:(NSTimeInterval)duration
            completion:(void (^)(void))completion {
  [self layoutSubtreeIfNeeded];
  CALayer* layer = _panel.layer;
  CALayer* dimLayer = _dim.layer;
  CALayer* shown = layer.presentationLayer ?: layer;
  CATransform3D fromT = shown.transform;
  float fromA = shown.opacity;
  CATransform3D toT = scale == 1 ? CATransform3DIdentity : CentredScale(_panel, scale);
  _targetScale = scale;
  _targetAlpha = alpha;
  [CATransaction begin];
  [CATransaction setAnimationDuration:duration];
  [CATransaction setAnimationTimingFunction:
      [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
  if (completion) {
    [CATransaction setCompletionBlock:completion];
  }
  layer.transform = toT;
  layer.opacity = alpha;
  dimLayer.opacity = alpha;
  CABasicAnimation* t = [CABasicAnimation animationWithKeyPath:@"transform"];
  t.fromValue = [NSValue valueWithCATransform3D:fromT];
  t.toValue = [NSValue valueWithCATransform3D:toT];
  CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"opacity"];
  a.fromValue = @(fromA);
  a.toValue = @(alpha);
  CABasicAnimation* d = [CABasicAnimation animationWithKeyPath:@"opacity"];
  d.fromValue = @(fromA);
  d.toValue = @(alpha);
  for (CABasicAnimation* anim in @[ t, a, d ]) {
    anim.duration = duration;
    anim.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  }
  [layer addAnimation:t forKey:@"xn.bar.scale"];
  [layer addAnimation:a forKey:@"xn.bar.alpha"];
  [dimLayer addAnimation:d forKey:@"xn.bar.alpha"];
  [CATransaction commit];
}

- (void)presentWithText:(NSString*)text {
  _closing = NO;
  self.queryText = text;
  [self layoutSubtreeIfNeeded];
  // Start hidden so there is no flash before the animation's first frame.
  _panel.layer.opacity = 0;
  _panel.layer.transform = CentredScale(_panel, kAppearScale);
  _dim.layer.opacity = 0;
  [self.window makeFirstResponder:_field];
  [_field selectText:nil];
  [_field applyCaretColor];
  [self animateToScale:1 alpha:1 duration:kAppearDuration completion:nil];
}

- (void)stopSession {
  [_session stop];
  _session.onUpdate = nil;
  _session = nil;
}

- (void)dealloc {
  [_session stop];
}

- (void)dismissAnimated {
  if (_closing) return;
  _closing = YES;
  [self stopSession];
  if (_listening) {
    [self toggleDictation:nil];
  }
  NSWindow* window = self.window;
  if (_field.currentEditor && window.firstResponder == _field.currentEditor) {
    [window makeFirstResponder:nil];
  }
  [self animateToScale:kAppearScale
                 alpha:0
              duration:kDismissDuration
            completion:nil];
  // A run-loop timer, not the transaction's completion block (which needs
  // the render server to report back, never the case off-screen) nor a
  // main-queue block (stalls while the main queue is busy).
  [self performSelector:@selector(removeFromSuperview)
             withObject:nil
             afterDelay:kDismissDuration];
}

@end
