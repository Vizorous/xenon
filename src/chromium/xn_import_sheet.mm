// Copyright 2026 The Xenon Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The browser import: steps (choose, include, reading, review, importing, done)
// that cross-fade in place, in one of two shells: the sheet window (the menu
// path) or a view the Welcome puts in its own pane.

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../xn_browser_model.h"
#import "../xn_import_art.h"
#import "../xn_space_icon.h"
#import "../xn_theme.h"
#import "../xn_welcome.h"
#import "../xn_welcome_apps.h"
#import "../xn_welcome_search_menu.h"
#import "xn_import.h"
#import "xn_window_host.h"
#import "xn_import_reader.h"
#import "xn_space_registry.h"

namespace {
NSString* const kSignInNotice =
    @"Xenon won’t import or save passwords: Helium disables Chromium’s built-in password saving, so use a "
    @"third-party password manager. Without cookies, you’ll need to sign in again.";

const CGFloat kW = 640, kH = 540, kFooter = 68, kMargin = 32, kContentTop = 100;
// Embedded in the Welcome pane, which gives the size: the content column, the
// room for the button at the foot, the margin of the Welcome's Back link, and
// the browser cards (smaller, so every browser shows without scrolling).
const CGFloat kEmbeddedColumn = 576, kEmbeddedFooter = 80, kEmbeddedSide = 38;
const CGFloat kEmbeddedCardW = 96, kEmbeddedCardGap = 10;

NSFont* Font(CGFloat size, NSFontWeight weight) {
  return [XNTheme fontOfSize:size weight:weight];
}

NSTextField* Label(NSString* text, CGFloat size, NSFontWeight weight, NSColor* color) {
  NSTextField* f = [NSTextField labelWithString:text ?: @""];
  f.font = Font(size, weight);
  f.textColor = color;
  f.lineBreakMode = NSLineBreakByTruncatingTail;
  return f;
}

NSImage* Symbol(NSString* name, CGFloat size, NSFontWeight weight = NSFontWeightRegular) {
  return [XNTheme symbol:name pointSize:size weight:weight];
}

NSImageView* SymbolView(NSString* name, CGFloat size, NSColor* tint, NSRect frame,
                        NSFontWeight weight = NSFontWeightRegular) {
  NSImageView* v = [[NSImageView alloc] initWithFrame:frame];
  v.image = Symbol(name, size, weight);
  v.contentTintColor = tint;
  v.imageScaling = NSImageScaleProportionallyDown;
  v.accessibilityElement = NO;
  return v;
}

NSColor* ParseHex(NSString* hex) {
  NSString* s = [hex hasPrefix:@"#"] ? [hex substringFromIndex:1] : hex;
  unsigned value = 0;
  if (s.length != 6 || ![[NSScanner scannerWithString:s] scanHexInt:&value])
    return nil;
  return XNHex(value, 1);
}

NSString* Plural(NSUInteger n, NSString* one, NSString* many) {
  return [NSString stringWithFormat:@"%lu %@", static_cast<unsigned long>(n), n == 1 ? one : many];
}

NSString* BundleID(NSString* name) {
  static NSDictionary* ids = @{
    @"Arc" : @"company.thebrowser.Browser",
    @"Dia" : @"company.thebrowser.dia",
    @"Chrome" : @"com.google.Chrome",
    @"Brave" : @"com.brave.Browser",
    @"Edge" : @"com.microsoft.edgemac",
    @"Opera" : @"com.operasoftware.Opera",
    @"Opera GX" : @"com.operasoftware.OperaGX",
    @"Vivaldi" : @"com.vivaldi.Vivaldi",
    @"Chromium" : @"org.chromium.Chromium",
    @"Helium" : @"net.imput.helium",
    @"Firefox" : @"org.mozilla.firefox",
    @"Zen" : @"app.zen-browser.zen",
    @"Safari" : @"com.apple.Safari",
  };
  return ids[name];
}

NSImage* AppIcon(NSString* name) {
  NSString* bundle = BundleID(name);
  NSURL* url = bundle ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundle] : nil;
  if (url) {
    NSImage* icon = [NSWorkspace.sharedWorkspace iconForFile:url.path];
    icon.size = NSMakeSize(64, 64);
    return icon;
  }
  // Not installed: the bundled logo, else a rounded tile with a globe, drawn
  // in the current appearance.
  if (NSImage* logo = XNImportBrowserLogo(name)) return logo;
  NSImage* glyph = Symbol(@"globe", 26, NSFontWeightLight);
  return [NSImage imageWithSize:NSMakeSize(64, 64) flipped:NO drawingHandler:^BOOL(NSRect r) {
    [[XNTheme textWithAlpha:0.10] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 2, 2) xRadius:14 yRadius:14] fill];
    NSImage* tinted = [glyph copy];
    [tinted lockFocus];
    [XNTheme.secondaryText set];
    NSRectFillUsingOperation(NSMakeRect(0, 0, tinted.size.width, tinted.size.height), NSCompositingOperationSourceIn);
    [tinted unlockFocus];
    [tinted drawInRect:NSMakeRect((64 - glyph.size.width) / 2, (64 - glyph.size.height) / 2, glyph.size.width, glyph.size.height)];
    return YES;
  }];
}

// A switch at its real size (it varies by macOS version), its right edge at
// |right| and centred on |midY|.
NSSwitch* SwitchAt(CGFloat right, CGFloat midY) {
  NSSwitch* sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
  const NSSize size = sw.intrinsicContentSize;
  sw.frame = NSMakeRect(right - size.width, round(midY - size.height / 2), size.width, size.height);
  return sw;
}
}  // namespace

// MARK: Views

@interface XNImportFlipView : NSView
@end
@implementation XNImportFlipView
- (BOOL)isFlipped { return YES; }
@end

// Rounded rectangle with dynamic fill and stroke. Radius 0 is a plain rect.
@interface XNImportBox : NSView
@property(strong) NSColor* fill;
@property(strong) NSColor* stroke;
@property CGFloat radius;
@end
@implementation XNImportBox
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
  if (_radius <= 0) {
    [_fill setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    return;
  }
  NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                       xRadius:_radius
                                                       yRadius:_radius];
  if (_fill) { [_fill setFill]; [path fill]; }
  if (_stroke) { [_stroke setStroke]; path.lineWidth = 1; [path stroke]; }
}
@end

// A space's icon with its visible pixels centred in the view. Text layout
// centres the glyph's line box instead, which leaves emoji off centre.
@interface XNImportGlyph : NSView
@property(strong, nonatomic) NSAttributedString* text;
@end
@implementation XNImportGlyph {
  NSPoint _origin;
}
- (void)setText:(NSAttributedString*)text {
  _text = text;
  constexpr NSInteger kScale = 2;
  const CGFloat pad = 8;
  const NSSize size = text.size;
  const NSInteger w = ceil(size.width + 2 * pad) * kScale, h = ceil(size.height + 2 * pad) * kScale;
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                                  pixelsWide:w
                                                                  pixelsHigh:h
                                                               bitsPerSample:8
                                                             samplesPerPixel:4
                                                                    hasAlpha:YES
                                                                    isPlanar:NO
                                                              colorSpaceName:NSDeviceRGBColorSpace
                                                                 bytesPerRow:0
                                                                bitsPerPixel:0];
  rep.size = NSMakeSize(w / kScale, h / kScale);
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  [text drawAtPoint:NSMakePoint(pad, pad)];
  [NSGraphicsContext restoreGraphicsState];
  NSInteger left = w, right = -1, top = h, bottom = -1;
  for (NSInteger y = 0; y < h; ++y) {
    for (NSInteger x = 0; x < w; ++x) {
      // Skip the soft shadow some glyphs carry.
      if ([rep colorAtX:x y:y].alphaComponent < 0.2) continue;
      left = MIN(left, x);
      right = MAX(right, x);
      top = MIN(top, y);
      bottom = MAX(bottom, y);
    }
  }
  NSPoint centre = NSMakePoint(pad + size.width / 2, pad + size.height / 2);
  if (right >= 0)
    centre = NSMakePoint((left + right + 1) / 2.0 / kScale, (h - (top + bottom + 1) / 2.0) / kScale);
  _origin = NSMakePoint(NSMidX(self.bounds) + pad - centre.x, NSMidY(self.bounds) + pad - centre.y);
  self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty { [_text drawAtPoint:_origin]; }
@end

// Browser card: icon, name, caption. Dimmed when the browser has no data.
@interface XNImportChoice : NSButton
@property(strong) NSImage* icon;
@property(copy) NSString* caption;
@property BOOL chosen;
@property BOOL dimmed;
@property BOOL hovered;
@property BOOL focusable;                // Embedded: Tab reaches the cards.
@property(strong) NSColor* captionColor;
@property(strong) NSColor* markColor;  // The chosen card's ring and check; nil: the accent.
@end
@implementation XNImportChoice
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return _focusable; }
- (NSRect)focusRingMaskBounds { return self.bounds; }
- (void)drawFocusRingMask {
  if (_focusable)
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:12 yRadius:12] fill];
}
- (BOOL)accessibilityPerformPress {
  [self performClick:nil];
  return YES;
}
- (void)updateTrackingAreas {
  for (NSTrackingArea* a in self.trackingAreas)
    [self removeTrackingArea:a];
  [self addTrackingArea:[[NSTrackingArea alloc]
                            initWithRect:self.bounds
                                 options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways |
                                         NSTrackingInVisibleRect
                                   owner:self
                                userInfo:nil]];
  [super updateTrackingAreas];
}
- (void)mouseEntered:(NSEvent*)e { _hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent*)e { _hovered = NO; [self setNeedsDisplay:YES]; }
- (void)drawRect:(NSRect)dirty {
  NSRect b = self.bounds;
  NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 0.5, 0.5) xRadius:12 yRadius:12];
  NSColor* mark = _markColor ?: XNTheme.accent;
  [(_chosen ? [mark colorWithAlphaComponent:0.14] : [XNTheme textWithAlpha:_hovered ? 0.10 : 0.05]) setFill];
  [path fill];
  if (_chosen) {
    NSBezierPath* ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 1, 1) xRadius:12 yRadius:12];
    ring.lineWidth = 2;
    [mark setStroke];
    [ring stroke];
  }
  CGFloat alpha = _dimmed && !_chosen ? 0.5 : 1;
  NSMutableParagraphStyle* para = [NSMutableParagraphStyle new];
  para.alignment = NSTextAlignmentCenter;
  para.lineBreakMode = NSLineBreakByTruncatingTail;
  [_icon drawInRect:NSMakeRect((NSWidth(b) - 48) / 2, 12, 48, 48) fromRect:NSZeroRect
          operation:NSCompositingOperationSourceOver fraction:alpha respectFlipped:YES hints:nil];
  [self.title drawInRect:NSMakeRect(8, 68, NSWidth(b) - 16, 16)
          withAttributes:@{NSFontAttributeName : Font(13, NSFontWeightMedium),
                           NSForegroundColorAttributeName : [XNTheme.primaryText colorWithAlphaComponent:alpha],
                           NSParagraphStyleAttributeName : para}];
  [_caption drawInRect:NSMakeRect(8, 86, NSWidth(b) - 16, 14)
        withAttributes:@{NSFontAttributeName : Font(11, NSFontWeightRegular),
                         NSForegroundColorAttributeName : _captionColor ?: XNTheme.secondaryText,
                         NSParagraphStyleAttributeName : para}];
  if (_chosen) {
    NSImage* tinted = [Symbol(@"checkmark.circle.fill", 15, NSFontWeightRegular) copy];
    [tinted lockFocus];
    [mark set];
    NSRectFillUsingOperation(NSMakeRect(0, 0, tinted.size.width, tinted.size.height), NSCompositingOperationSourceIn);
    [tinted unlockFocus];
    [tinted drawInRect:NSMakeRect(NSWidth(b) - 26, 10, 16, 16) fromRect:NSZeroRect
             operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
  }
}
@end

// MARK: Sources

@interface XNImportSource : NSObject
@property(copy) NSString* name;
@property(copy) NSArray<NSArray<NSString*>*>* profiles;  // @[path, label]
@property(copy) NSString* caption;
@property BOOL found;           // has data on this Mac
@property BOOL labelsProfiles;  // reader results take the profile's display name
@end
@implementation XNImportSource
@end

@class XNImportController;

@interface XNImportSheetWindow : NSWindow
@property(strong) XNImportController* controller;
@end
@implementation XNImportSheetWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

typedef NS_ENUM(NSInteger, XNImportStep) {
  XNImportStepChoose,
  XNImportStepInclude,
  XNImportStepReading,
  XNImportStepReview,
  XNImportStepImporting,
  XNImportStepDone
};

@interface XNImportController : NSObject
@property(weak) NSWindow* parent;
@property(strong) XNImportSheetWindow* sheet;  // Nil when embedded.
// Runs once, when the person leaves the steps; YES after Done on a result with
// new spaces.
@property(copy) void (^closed)(BOOL created);
// The Welcome's search engine pick, or nil.
@property(copy) NSString* searchFallback;
// Reading, or importing in the sheet: the steps must not be taken away. In the
// Welcome the import runs on in the background.
@property(nonatomic, readonly) BOOL busy;
// XNWelcomeImportSteps' callbacks (embedded only).
@property(copy) void (^started)(NSString* browser);
@property(copy) BOOL (^failed)(void);
// Tests: the browser a preview's spaces came from.
@property(copy) NSString* previewBrowser;
- (void)showChoose;
- (void)showReviewWithSpaces:(NSArray<XNImportSpace*>*)spaces routes:(BOOL)routes note:(NSString*)note;
- (void)layoutForHost;
- (void)escape;
- (void)detach;
- (void)testStep:(NSString*)step;
@end

// The embedded shell. The view owns the controller; the controller only holds
// it weakly. |start| shows the first step once the view is in the pane, sized.
@interface XNImportEmbeddedView : NSView <XNWelcomeImportSteps>
@property(strong) XNImportController* controller;
@property(copy) void (^start)(void);
@end
@implementation XNImportEmbeddedView
- (void)viewDidMoveToSuperview {
  [super viewDidMoveToSuperview];
  if (!self.superview) [_controller detach];
}
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  if (self.window && _start) {
    void (^start)(void) = _start;
    _start = nil;
    [_controller layoutForHost];
    start();
  }
}
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)importing { return _controller.busy; }
- (void (^)(NSString*))started { return _controller.started; }
- (void)setStarted:(void (^)(NSString*))started { _controller.started = started; }
- (BOOL (^)(void))failed { return _controller.failed; }
- (void)setFailed:(BOOL (^)(void))failed { _controller.failed = failed; }
- (void)escape { [_controller escape]; }
@end

// The Welcome is gone: the person is told over a browser window, once one is on
// screen (|tries| times 250 ms).
static void AlertImportFailed(NSString* browser, NSArray<NSString*>* lines, int tries) {
  for (XNWindowHost* host in XNWindowHost.allHosts) {
    NSWindow* window = host.hostWindow;
    if (!window.isVisible || window.attachedSheet) continue;
    NSAlert* alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = browser ? [NSString stringWithFormat:@"The import from %@ didn’t finish completely", browser]
                                : @"The import didn’t finish completely";
    alert.informativeText = [lines componentsJoinedByString:@"\n"];
    [alert beginSheetModalForWindow:window completionHandler:nil];
    return;
  }
  if (tries <= 0) {
    NSLog(@"Xenon import failed: %@", [lines componentsJoinedByString:@" "]);
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    AlertImportFailed(browser, lines, tries - 1);
  });
}

@implementation XNImportController {
  __weak NSView* _canvas;  // The sheet's content, or the embedded view.
  BOOL _embedded;
  BOOL _ended;
  // The step views' size (the shell above the footer) and layout.
  CGFloat _pageW, _pageH, _margin, _contentTop, _footer;
  NSView* _stepView;
  // XNImportButton in the sheet, XNWelcomeNavigationButton embedded.
  NSView* _secondary;
  NSView* _primary;
  XNImportStep _step;
  BOOL _hasChoose;

  NSArray<XNImportSource*>* _sources;
  NSInteger _sourceIndex;
  BOOL _cookies, _history, _extensions, _routes;

  NSArray<XNImportSpace*>* _spaces;
  NSMutableArray<NSNumber*>* _on;
  NSString* _note;
  BOOL _previewRoutes;
  NSUInteger _token;
  NSUInteger _resultCreated;
  NSString* _importedFrom;
}

- (instancetype)initWithParent:(NSWindow*)parent {
  if ((self = [super init])) {
    _parent = parent;
    _sourceIndex = -1;
    [self buildShell];
  }
  return self;
}

- (instancetype)initEmbeddedWithWindow:(NSWindow*)window host:(NSView*)host {
  if ((self = [super init])) {
    _parent = window;
    _canvas = host;
    _embedded = YES;
    _sourceIndex = -1;
  }
  return self;
}

#pragma mark Shell

// The pane's text is white on glass: brighter than the sheet's secondary grey.
- (NSColor*)secondaryColor {
  return _embedded ? [XNTheme textWithAlpha:0.76] : XNTheme.secondaryText;
}

- (void)layoutForHost {
  _pageW = NSWidth(_canvas.bounds);
  _footer = kEmbeddedFooter;
  _pageH = NSHeight(_canvas.bounds) - _footer;
  _margin = floor((_pageW - kEmbeddedColumn) / 2);
  _contentTop = 124;
  _secondary = [self welcomeButton:@"Back" primary:NO];
  _primary = [self welcomeButton:@"Continue" primary:YES];
}

- (XNWelcomeNavigationButton*)welcomeButton:(NSString*)title primary:(BOOL)primary {
  XNWelcomeNavigationButton* b = [[XNWelcomeNavigationButton alloc]
      initWithTitle:title
              style:primary ? XNWelcomeButtonPrimary : XNWelcomeButtonLink];
  b.target = self;
  b.action = primary ? @selector(primaryPressed:) : @selector(secondaryPressed:);
  b.hidden = YES;
  [_canvas addSubview:b];
  return b;
}

- (void)buildShell {
  XNImportSheetWindow* w = [[XNImportSheetWindow alloc] initWithContentRect:NSMakeRect(0, 0, kW, kH)
                                                                  styleMask:NSWindowStyleMaskBorderless
                                                                    backing:NSBackingStoreBuffered
                                                                      defer:NO];
  w.opaque = NO;
  w.backgroundColor = NSColor.clearColor;
  w.hasShadow = YES;
  w.releasedWhenClosed = NO;
  w.controller = self;
  if (_parent)
    w.appearance = _parent.effectiveAppearance;
  _sheet = w;
  _pageW = kW;
  _pageH = kH - kFooter;
  _margin = kMargin;
  _contentTop = kContentTop;
  _footer = kFooter;
  NSVisualEffectView* effect = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, kW, kH)];
  effect.material = NSVisualEffectMaterialSheet;
  effect.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  effect.state = NSVisualEffectStateActive;
  effect.wantsLayer = YES;
  effect.layer.cornerRadius = 16;
  effect.layer.masksToBounds = YES;
  w.contentView = effect;
  _canvas = effect;

  XNImportBox* line = [[XNImportBox alloc] initWithFrame:NSMakeRect(0, kFooter - 1, kW, 1)];
  line.fill = [XNTheme textWithAlpha:0.12];
  [effect addSubview:line];

  XNImportButton* secondary = [self footerButton:@"Cancel" primary:NO];
  XNImportButton* primary = [self footerButton:@"Continue" primary:YES];
  secondary.keyEquivalent = @"\e";
  primary.keyEquivalent = @"\r";
  _secondary = secondary;
  _primary = primary;
}

- (XNImportButton*)footerButton:(NSString*)title primary:(BOOL)primary {
  XNImportButton* b = [[XNImportButton alloc] initWithFrame:NSMakeRect(0, (kFooter - 32) / 2, 96, 32)];
  b.bordered = NO;
  b.title = title;
  b.primary = primary;
  b.target = self;
  b.action = primary ? @selector(primaryPressed:) : @selector(secondaryPressed:);
  b.accessibilityLabel = title;
  [_canvas addSubview:b];
  return b;
}

// Embedded: Back / Cancel at the top left and the step's action centred at the
// foot, as on the Welcome's other pages.
- (void)configureWelcomeSecondary:(NSString*)secondary primary:(NSString*)primary primaryEnabled:(BOOL)enabled {
  XNWelcomeNavigationButton* back = (XNWelcomeNavigationButton*)_secondary;
  XNWelcomeNavigationButton* next = (XNWelcomeNavigationButton*)_primary;
  back.hidden = !secondary;
  next.hidden = !primary;
  if (secondary) {
    [back setTitle:[@"←  " stringByAppendingString:secondary]];
    back.accessibilityLabel = secondary;
    [back setFrameOrigin:NSMakePoint(kEmbeddedSide, NSHeight(_canvas.bounds) - 36 - NSHeight(back.frame))];
  }
  if (primary) {
    [next setTitle:primary];
    next.enabled = enabled;
    next.alphaValue = enabled ? 1 : 0.4;
    [next setFrameOrigin:NSMakePoint(floor((_pageW - NSWidth(next.frame)) / 2), floor((_footer - NSHeight(next.frame)) / 2))];
  }
}

- (void)addKeyViewsIn:(NSView*)view to:(NSMutableArray<NSView*>*)chain {
  if ([view isKindOfClass:NSSwitch.class] || [view isKindOfClass:XNImportChoice.class]) {
    [chain addObject:view];
    return;
  }
  for (NSView* sub in view.subviews) [self addKeyViewsIn:sub to:chain];
}

// Tab order of the current step, and focus on the pane (no ring until Tab).
- (void)linkKeyViews {
  NSMutableArray<NSView*>* chain = [NSMutableArray array];
  if (!_secondary.hidden) [chain addObject:_secondary];
  [self addKeyViewsIn:_stepView to:chain];
  if (!_primary.hidden) [chain addObject:_primary];
  for (NSUInteger i = 0; i < chain.count; ++i) chain[i].nextKeyView = chain[(i + 1) % chain.count];
  _canvas.nextKeyView = chain.firstObject;
  // Hidden: the import finished while the Welcome shows a later page.
  if (!_canvas.window.attachedSheet && !_canvas.hiddenOrHasHiddenAncestor)
    [_canvas.window makeFirstResponder:_canvas];
  NSAccessibilityPostNotification(_canvas, NSAccessibilityLayoutChangedNotification);
}

- (void)configureSecondary:(NSString*)secondary primary:(NSString*)primary primaryEnabled:(BOOL)enabled {
  if (_embedded) {
    [self configureWelcomeSecondary:secondary primary:primary primaryEnabled:enabled];
    [self linkKeyViews];
    return;
  }
  XNImportButton* primaryButton = (XNImportButton*)_primary;
  XNImportButton* secondaryButton = (XNImportButton*)_secondary;
  CGFloat x = kW - kMargin;
  CGFloat y = (kFooter - 32) / 2;
  if (primary) {
    CGFloat w = MAX(96, ceil([primary sizeWithAttributes:@{NSFontAttributeName : Font(13, NSFontWeightMedium)}].width) + 40);
    primaryButton.title = primary;
    _primary.accessibilityLabel = primary;
    primaryButton.enabled = enabled;
    _primary.frame = NSMakeRect(x - w, y, w, 32);
    _primary.hidden = NO;
    x -= w + 12;
  } else {
    _primary.hidden = YES;
  }
  if (secondary) {
    secondaryButton.title = secondary;
    _secondary.accessibilityLabel = secondary;
    _secondary.frame = NSMakeRect(x - 96, y, 96, 32);
    _secondary.hidden = NO;
  } else {
    _secondary.hidden = YES;
  }
  [_primary setNeedsDisplay:YES];
  [_secondary setNeedsDisplay:YES];
}

- (void)present {
  [_parent beginSheet:_sheet completionHandler:nil];
}

- (void)close {
  // The sheet or the Welcome drops its reference on the way out.
  XNImportController* __attribute__((objc_precise_lifetime)) keep = self;
  (void)keep;
  if (_ended) return;
  _ended = YES;
  _token++;
  if (_sheet) {
    NSWindow* parent = _parent;
    [parent endSheet:_sheet];
    [_sheet orderOut:nil];
    _sheet.controller = nil;
  }
  void (^closed)(BOOL) = _closed;
  _closed = nil;
  // Only leaving from the result counts: Back and Cancel import nothing.
  if (closed) closed(_step == XNImportStepDone && _resultCreated > 0);
}

// The host took the embedded view away: nothing more to show or report.
- (void)detach {
  _ended = YES;
  _token++;
  _closed = nil;
}

- (BOOL)busy {
  return _step == XNImportStepReading || (_step == XNImportStepImporting && !_embedded);
}

// Esc in the Welcome: what the sheet's Esc (its secondary button) does.
- (void)escape {
  if (_secondary && !_secondary.hidden) [self secondaryPressed:nil];
}

#pragma mark Steps

- (void)show:(XNImportStep)step view:(NSView*)view {
  _step = step;
  view.frame = NSMakeRect(0, _footer, _pageW, _pageH);
  NSView* old = _stepView;
  _stepView = view;
  view.alphaValue = old ? 0 : 1;
  [_canvas addSubview:view positioned:NSWindowBelow relativeTo:nil];
  if (old) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.2;
      view.animator.alphaValue = 1;
      old.animator.alphaValue = 0;
    } completionHandler:^{ [old removeFromSuperview]; }];
  }
}

// Same header on every page: title at y=28 (22pt), subtitle 6 below, content at
// 100. Embedded, centred and in the Welcome's heading face, content at 124.
- (XNImportFlipView*)pageWithTitle:(NSString*)title subtitle:(NSString*)subtitle icon:(NSImage*)icon {
  XNImportFlipView* v = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, _pageW, _pageH)];
  CGFloat textWidth = _pageW - 2 * _margin - (icon && !_embedded ? 64 : 0);
  NSTextField* t = Label(title, 22, NSFontWeightSemibold, XNTheme.primaryText);
  t.frame = NSMakeRect(_margin, 28, textWidth, 26);
  if (_embedded) {
    t.font = [NSFont fontWithName:@"Poppins-SemiBold" size:28] ?:
        [NSFont systemFontOfSize:28 weight:NSFontWeightSemibold];
    t.alignment = NSTextAlignmentCenter;
    t.frame = NSMakeRect(_margin, 34, textWidth, 42);
  }
  [v addSubview:t];
  if (subtitle) {
    NSTextField* s = Label(subtitle, _embedded ? 15 : 13, NSFontWeightRegular, self.secondaryColor);
    s.frame = NSMakeRect(_margin, 60, textWidth, 16);
    if (_embedded) {
      s.alignment = NSTextAlignmentCenter;
      s.frame = NSMakeRect(_margin, 84, textWidth, 20);
    }
    [v addSubview:s];
  }
  if (icon) {
    CGFloat right = _embedded ? kEmbeddedSide : kMargin;
    NSImageView* iv = [[NSImageView alloc] initWithFrame:NSMakeRect(_pageW - right - 48, 28, 48, 48)];
    iv.image = icon;
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    iv.accessibilityElement = NO;
    [v addSubview:iv];
  }
  return v;
}

- (NSScrollView*)scrollWithDocument:(NSView*)doc top:(CGFloat)top bottom:(CGFloat)bottom {
  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, top, _pageW, _pageH - top - bottom)];
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = NSHeight(doc.frame) > NSHeight(scroll.frame);
  scroll.autohidesScrollers = YES;
  scroll.borderType = NSNoBorder;
  scroll.documentView = doc;
  if (_embedded && scroll.hasVerticalScroller) {
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    XNWelcomeInstallEdgeFade(scroll, 24);
  }
  return scroll;
}

#pragma mark Choose

- (void)detectSources {
  NSString* support = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
  NSFileManager* fm = NSFileManager.defaultManager;
  NSMutableArray* found = [NSMutableArray array];
  NSMutableArray* missing = [NSMutableArray array];
  NSArray* chromium = XNChromiumBrowsers();
  NSMutableArray* names = [NSMutableArray arrayWithObjects:@"Arc", @"Dia", nil];
  [names addObjectsFromArray:chromium];
  [names addObjectsFromArray:@[ @"Firefox", @"Zen" ]];
  for (NSString* name in names) {
    XNImportSource* s = [XNImportSource new];
    s.name = name;
    NSMutableArray* profiles = [NSMutableArray array];
    if ([chromium containsObject:name]) {
      [profiles addObjectsFromArray:XNChromiumProfiles(name)];
      s.labelsProfiles = YES;
    } else {
      NSString* sub = @{@"Firefox" : @"Firefox/Profiles", @"Zen" : @"zen/Profiles"}[name] ?: name;
      NSString* path = [support stringByAppendingPathComponent:sub];
      if ([name isEqual:@"Arc"] || [name isEqual:@"Dia"]) {
        if ([fm fileExistsAtPath:path])
          [profiles addObject:@[ path, @"This Mac" ]];
      } else {
        s.labelsProfiles = YES;
        for (NSString* profile in
             [[fm contentsOfDirectoryAtPath:path error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
          if (![profile hasPrefix:@"."])
            [profiles addObject:@[ [path stringByAppendingPathComponent:profile], profile ]];
        }
      }
    }
    s.profiles = profiles;
    s.found = profiles.count > 0;
    s.caption = !s.found ? @"Not found" : profiles.count == 1 ? @"This Mac" : Plural(profiles.count, @"profile", @"profiles");
    [s.found ? found : missing addObject:s];
  }
  [found addObjectsFromArray:missing];
  _sources = found;
}

- (XNImportSource*)selected {
  return _sourceIndex >= 0 && _sourceIndex < static_cast<NSInteger>(_sources.count) ? _sources[_sourceIndex] : nil;
}

// The first step's way out: the Welcome calls it Back, like its other pages.
- (NSString*)leaveTitle {
  return _embedded ? @"Back" : @"Cancel";
}

- (void)showChoose {
  _hasChoose = YES;
  if (!_sources)
    [self detectSources];
  [self show:XNImportStepChoose view:[self buildChooseView]];
  [self configureSecondary:self.leaveTitle primary:@"Continue" primaryEnabled:[self selected] != nil];
}

- (NSView*)buildChooseView {
  XNImportFlipView* root = [self pageWithTitle:@"Import from another browser"
                                      subtitle:@"Choose the browser to bring into Xenon. Close it first."
                                          icon:nil];
  const CGFloat cardW = _embedded ? kEmbeddedCardW : 132, cardH = 112, gap = _embedded ? kEmbeddedCardGap : 16;
  const int cols = _embedded ? MAX(1, static_cast<int>((_pageW - 2 * kEmbeddedSide + gap) / (cardW + gap))) : 4;
  const CGFloat left = _embedded ? floor((_pageW - cols * cardW - (cols - 1) * gap) / 2) : kMargin;
  NSUInteger rows = (_sources.count + cols - 1) / cols;
  CGFloat height = rows * cardH + (rows - 1) * gap;
  NSView* doc = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, _pageW, height)];
  for (NSUInteger i = 0; i < _sources.count; ++i) {
    XNImportSource* s = _sources[i];
    XNImportChoice* c = [[XNImportChoice alloc]
        initWithFrame:NSMakeRect(left + (i % cols) * (cardW + gap), (i / cols) * (cardH + gap), cardW, cardH)];
    c.bordered = NO;
    c.title = s.name;
    c.tag = i;
    c.target = self;
    c.action = @selector(sourcePicked:);
    c.icon = AppIcon(s.name);
    c.caption = s.caption;
    c.dimmed = !s.found;
    c.chosen = static_cast<NSInteger>(i) == _sourceIndex;
    c.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", s.name, s.caption];
    c.focusable = _embedded;
    c.captionColor = self.secondaryColor;
    // The accent can vanish into the pane's own colour.
    c.markColor = _embedded ? XNTheme.primaryText : nil;
    [doc addSubview:c];
  }
  [root addSubview:[self scrollWithDocument:doc top:_contentTop bottom:0]];
  return root;
}

- (void)sourcePicked:(NSButton*)sender {
  _sourceIndex = sender.tag;
  BOOL doubleClick = NSApp.currentEvent.type == NSEventTypeLeftMouseUp && NSApp.currentEvent.clickCount >= 2;
  for (XNImportChoice* c in sender.superview.subviews)
    if ([c isKindOfClass:XNImportChoice.class]) {
      c.chosen = c.tag == _sourceIndex;
      [c setNeedsDisplay:YES];
    }
  [self configureSecondary:self.leaveTitle primary:@"Continue" primaryEnabled:YES];
  if (doubleClick) [self continueFromChoose];
}

// A browser with no data on this Mac asks for its profile folder first.
- (void)continueFromChoose {
  XNImportSource* s = [self selected];
  if (!s) return;
  if (s.found) {
    [self showInclude];
    return;
  }
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseFiles = NO;
  panel.canChooseDirectories = YES;
  panel.message = [NSString stringWithFormat:@"Choose %@ profile folder…", s.name];
  panel.prompt = @"Choose";
  [panel beginSheetModalForWindow:_sheet ?: _parent completionHandler:^(NSModalResponse result) {
    if (self->_ended || result != NSModalResponseOK || !panel.URL.path.length) return;
    s.profiles = @[ @[ panel.URL.path, panel.URL.lastPathComponent ] ];
    [self showInclude];
  }];
}

#pragma mark Include

- (void)showInclude {
  XNImportSource* s = [self selected];
  if (!s) return;
  XNImportFlipView* root = [self pageWithTitle:[NSString stringWithFormat:@"Import from %@", s.name]
                                      subtitle:@"Choose what to bring along."
                                          icon:AppIcon(s.name)];
  BOOL arc = [s.name isEqual:@"Arc"];
  NSMutableArray* rows = [NSMutableArray array];
  [rows addObject:@[ @"lock.shield", @"Stay signed in", @"Copies cookies. macOS asks permission to unlock them.",
                     @(_cookies), @"toggleCookies:" ]];
  [rows addObject:@[ @"clock.arrow.circlepath", @"Browsing history", @"Copies visited pages into each new space.",
                     @(_history), @"toggleHistory:" ]];
  [rows addObject:@[ @"puzzlepiece.extension", @"Extensions", @"Review Chromium extensions for Web Store installation",
                     @(_extensions), @"toggleExtensions:" ]];
  if (arc)
    [rows addObject:@[ @"arrow.triangle.branch", @"Arc link rules", @"Import space link rules as suggestions.",
                       @(_routes), @"toggleRoutes:" ]];
  const CGFloat width = _pageW - 2 * _margin, rowH = 56;
  XNImportBox* box = [[XNImportBox alloc] initWithFrame:NSMakeRect(_margin, _contentTop, width, rowH * rows.count)];
  box.fill = [XNTheme textWithAlpha:0.05];
  box.radius = 12;
  [root addSubview:box];
  for (NSUInteger i = 0; i < rows.count; ++i) {
    NSArray* r = rows[i];
    CGFloat ry = i * rowH;
    [box addSubview:SymbolView(r[0], 16, _embedded ? XNTheme.primaryText : XNTheme.accent, NSMakeRect(16, ry + 18, 20, 20))];
    NSTextField* t = Label(r[1], 13, NSFontWeightMedium, XNTheme.primaryText);
    t.frame = NSMakeRect(48, ry + 12, width - 48 - 86, 16);
    [box addSubview:t];
    NSTextField* d = Label(r[2], 11, NSFontWeightRegular, self.secondaryColor);
    d.frame = NSMakeRect(48, ry + 30, width - 48 - 86, 14);
    [box addSubview:d];
    NSSwitch* sw = SwitchAt(width - 20, ry + rowH / 2);
    sw.state = [r[3] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    sw.target = self;
    sw.action = NSSelectorFromString(r[4]);
    sw.accessibilityLabel = r[1];
    sw.accessibilityHelp = r[2];
    [box addSubview:sw];
    if (i + 1 < rows.count) {
      XNImportBox* sep = [[XNImportBox alloc] initWithFrame:NSMakeRect(48, ry + rowH - 1, width - 48, 1)];
      sep.fill = [XNTheme textWithAlpha:0.10];
      [box addSubview:sep];
    }
  }
  [self show:XNImportStepInclude view:root];
  [self configureSecondary:@"Back" primary:@"Continue" primaryEnabled:YES];
}

- (void)toggleCookies:(NSSwitch*)s { _cookies = s.state == NSControlStateValueOn; }
- (void)toggleHistory:(NSSwitch*)s { _history = s.state == NSControlStateValueOn; }
- (void)toggleExtensions:(NSSwitch*)s { _extensions = s.state == NSControlStateValueOn; }
- (void)toggleRoutes:(NSSwitch*)s { _routes = s.state == NSControlStateValueOn; }

#pragma mark Reading

- (NSView*)busyPageWithTitle:(NSString*)title subtitle:(NSString*)subtitle icon:(NSImage*)icon lines:(NSArray<NSString*>*)lines {
  XNImportFlipView* v = [self pageWithTitle:title subtitle:subtitle icon:icon];
  CGFloat y = _contentTop + 100;
  NSProgressIndicator* spin = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect((_pageW - 24) / 2, y, 24, 24)];
  spin.style = NSProgressIndicatorStyleSpinning;
  spin.indeterminate = YES;
  [spin startAnimation:nil];
  spin.accessibilityLabel = title;
  [v addSubview:spin];
  y += 40;
  for (NSString* line in lines) {
    NSTextField* l = Label(line, 13, NSFontWeightRegular, self.secondaryColor);
    l.alignment = NSTextAlignmentCenter;
    l.frame = NSMakeRect(_margin, y, _pageW - 2 * _margin, 16);
    [v addSubview:l];
    y += 24;
  }
  return v;
}

- (void)showReading {
  XNImportSource* s = [self selected];
  NSMutableArray* lines = [NSMutableArray array];
  if (_cookies) [lines addObject:@"macOS may ask for permission to unlock cookies."];
  [self show:XNImportStepReading
        view:[self busyPageWithTitle:[NSString stringWithFormat:@"Reading %@…", s.name]
                            subtitle:@"No spaces are created until you confirm."
                                icon:AppIcon(s.name)
                               lines:lines]];
  [self configureSecondary:@"Cancel" primary:nil primaryEnabled:NO];
}

- (void)primaryPressed:(id)sender {
  switch (_step) {
    case XNImportStepChoose: [self continueFromChoose]; break;
    case XNImportStepInclude: [self readAll]; break;
    case XNImportStepReview: [self importPressed]; break;
    case XNImportStepImporting:
      if (_started) _started(_importedFrom);
      break;
    case XNImportStepDone:
      [self close];
      break;
    default: break;
  }
}

- (void)secondaryPressed:(id)sender {
  switch (_step) {
    case XNImportStepInclude:
      [self showChoose];
      break;
    case XNImportStepReading:
      _token++;
      [self showInclude];
      break;
    case XNImportStepReview:
      if (_hasChoose) [self showInclude]; else [self close];
      break;
    default:
      [self close];
  }
}

- (void)readAll {
  XNImportSource* s = [self selected];
  if (!s) return;
  NSString* name = s.name;
  NSArray* profiles = s.profiles;
  BOOL label = s.labelsProfiles;
  BOOL visits = _history, addons = _extensions, signIn = _cookies, routes = _routes;
  [self showReading];
  NSUInteger token = ++_token;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSMutableArray* all = [NSMutableArray array];
    NSMutableArray* notes = [NSMutableArray array];
    for (NSArray* profile in profiles) {
      NSArray* result = XNReadBrowser(name, profile[0], visits, addons);
      // macOS may ask for permission here. The read waits for the answer.
      NSString* note = signIn && result.count ? XNReadCookies(name, profile[0], result) : nil;
      if (note && ![notes containsObject:note]) [notes addObject:note];
      if (label)
        for (XNImportSpace* space in result) space.sourceProfile = profile[1];
      [all addObjectsFromArray:result];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (token != self->_token || self->_ended) return;
      [self showReviewWithSpaces:all routes:routes note:notes.count ? [notes componentsJoinedByString:@" "] : nil];
    });
  });
}

#pragma mark Review

- (void)showReviewWithSpaces:(NSArray<XNImportSpace*>*)spaces routes:(BOOL)routes note:(NSString*)note {
  _spaces = spaces;
  _previewRoutes = routes;
  _note = note;
  _on = [NSMutableArray array];
  for (NSUInteger i = 0; i < spaces.count; ++i) [_on addObject:@YES];
  if (!spaces.count) {
    XNImportFlipView* v = [self pageWithTitle:@"No spaces found"
                                     subtitle:@"Close the other browser, check its data and try again."
                                         icon:nil];
    [v addSubview:SymbolView(@"tray", 44, self.secondaryColor, NSMakeRect((_pageW - 60) / 2, _contentTop + 90, 60, 60),
                             NSFontWeightLight)];
    [self show:XNImportStepReview view:v];
    [self configureSecondary:_hasChoose ? @"Back" : @"Close" primary:nil primaryEnabled:NO];
    return;
  }
  [self show:XNImportStepReview view:[self buildReviewView]];
  [self updateImportButton];
}

- (NSUInteger)selectedCount {
  NSUInteger n = 0;
  for (NSNumber* b in _on) if (b.boolValue) ++n;
  return n;
}

- (void)updateImportButton {
  NSUInteger n = [self selectedCount];
  [self configureSecondary:_hasChoose ? @"Back" : @"Cancel"
                   primary:[NSString stringWithFormat:@"Import %lu %@", static_cast<unsigned long>(n), n == 1 ? @"space" : @"spaces"]
            primaryEnabled:n > 0];
}

- (NSArray<NSString*>*)chipsForSpace:(XNImportSpace*)s skipped:(BOOL*)hasSkipped {
  NSUInteger favorites = MIN(s.favorites.count, static_cast<NSUInteger>(kXNMaxFavorites));
  NSUInteger pins = MIN(kXNMaxStoredTabs, s.pins.count + s.favorites.count - favorites);
  NSUInteger tabs = MIN(kXNMaxStoredTabs - pins, s.tabs.count);
  NSUInteger archive = MIN(kXNMaxArchivedTabs, s.archive.count);
  NSUInteger skipped = s.skipped + s.archive.count - archive + s.favorites.count - favorites + s.pins.count +
                       s.tabs.count - pins - tabs;
  NSMutableArray* chips = [NSMutableArray array];
  if (favorites) [chips addObject:Plural(favorites, @"favorite", @"favorites")];
  if (pins) [chips addObject:Plural(pins, @"pin", @"pins")];
  if (tabs) [chips addObject:Plural(tabs, @"tab", @"tabs")];
  if (archive) [chips addObject:[NSString stringWithFormat:@"%lu archived", static_cast<unsigned long>(archive)]];
  if (s.history.count) [chips addObject:[NSString stringWithFormat:@"%lu history", static_cast<unsigned long>(s.history.count)]];
  if (s.cookies.count) [chips addObject:Plural(s.cookies.count, @"cookie", @"cookies")];
  if (s.extensions.count) [chips addObject:Plural(s.extensions.count, @"extension", @"extensions")];
  if (_previewRoutes && s.rules.count) [chips addObject:Plural(s.rules.count, @"link rule", @"link rules")];
  *hasSkipped = skipped > 0;
  if (skipped) [chips addObject:[NSString stringWithFormat:@"%lu skipped", static_cast<unsigned long>(skipped)]];
  return chips;
}

- (NSView*)spaceCardAtIndex:(NSUInteger)i width:(CGFloat)width caption:(BOOL)showCaption {
  XNImportSpace* s = _spaces[i];
  BOOL skipped = NO;
  NSArray* chips = [self chipsForSpace:s skipped:&skipped];
  const CGFloat pad = 16, chipH = 21, chipGap = 6, textX = pad + 36 + 12;
  CGFloat chipX = 0, chipY = 0, chipArea = width - textX - pad;
  NSMutableArray* chipViews = [NSMutableArray array];
  for (NSUInteger c = 0; c < chips.count; ++c) {
    BOOL muted = skipped && c == chips.count - 1;
    NSTextField* l = Label(chips[c], 11, NSFontWeightMedium, muted ? [XNTheme textWithAlpha:_embedded ? 0.55 : 0.45] : self.secondaryColor);
    [l sizeToFit];
    CGFloat w = ceil(NSWidth(l.frame)) + 16;
    if (chipX + w > chipArea && chipX > 0) { chipX = 0; chipY += chipH + chipGap; }
    XNImportBox* pill = [[XNImportBox alloc] initWithFrame:NSMakeRect(chipX, chipY, w, chipH)];
    pill.fill = [XNTheme textWithAlpha:muted ? 0.04 : 0.07];
    pill.radius = chipH / 2;
    l.frame = NSMakeRect(8, (chipH - NSHeight(l.frame)) / 2, ceil(NSWidth(l.frame)), NSHeight(l.frame));
    [pill addSubview:l];
    [chipViews addObject:pill];
    chipX += w + chipGap;
  }
  CGFloat chipsH = chips.count ? chipY + chipH : 0;
  CGFloat cardH = pad + 36 + (chipsH ? 10 + chipsH : 0) + pad;
  XNImportBox* card = [[XNImportBox alloc] initWithFrame:NSMakeRect(0, 0, width, cardH)];
  card.fill = [XNTheme textWithAlpha:0.05];
  card.radius = 12;
  XNImportBox* badge = [[XNImportBox alloc] initWithFrame:NSMakeRect(pad, pad, 36, 36)];
  NSColor* tint = s.colors.count ? ParseHex(s.colors[0]) : nil;
  badge.radius = 18;
  badge.fill = tint ? [tint colorWithAlphaComponent:s.icon.length ? 0.28 : 1] : [XNTheme textWithAlpha:0.08];
  [card addSubview:badge];
  NSString* emoji = XNNormalizeIcon(s.icon);
  if (emoji.length) {
    XNImportGlyph* glyph = [[XNImportGlyph alloc] initWithFrame:badge.bounds];
    glyph.text = XNIconAttributedString(emoji, Font(16, NSFontWeightRegular), XNTheme.primaryText);
    [badge addSubview:glyph];
  }
  BOOL caption = showCaption && s.sourceProfile.length && ![s.sourceProfile isEqual:s.name];
  NSTextField* name = Label(s.name, 13, NSFontWeightSemibold, XNTheme.primaryText);
  name.frame = NSMakeRect(textX, caption ? pad + 3 : pad + 10, width - textX - 20 - 66, 16);
  [card addSubview:name];
  if (caption) {
    NSTextField* cap = Label(s.sourceProfile, 11, NSFontWeightRegular, self.secondaryColor);
    cap.frame = NSMakeRect(textX, pad + 21, width - textX - 20 - 66, 14);
    [card addSubview:cap];
  }
  for (NSView* chip in chipViews) {
    chip.frame = NSOffsetRect(chip.frame, textX, pad + 36 + 10);
    [card addSubview:chip];
  }
  NSSwitch* sw = SwitchAt(width - 20, pad + 18);
  sw.state = [_on[i] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
  sw.tag = i;
  sw.target = self;
  sw.action = @selector(spaceToggled:);
  sw.accessibilityLabel = [@"Import " stringByAppendingString:s.name];
  [card addSubview:sw];
  return card;
}

- (NSView*)buildReviewView {
  XNImportFlipView* root = [self pageWithTitle:@"Choose spaces"
                                      subtitle:@"Each space gets a new profile with its history and favorites."
                                          icon:nil];
  const CGFloat width = _pageW - 2 * _margin;
  CGFloat top = _contentTop;
  if (_note.length) {
    XNImportBox* banner = [[XNImportBox alloc] initWithFrame:NSMakeRect(_margin, top, width, 48)];
    banner.fill = XNDynamicColor(XNHex(0xFFCC00, 0.22), XNHex(0xFFD60A, 0.16));
    banner.radius = 10;
    [banner addSubview:SymbolView(@"exclamationmark.triangle.fill", 15, XNDynamicColor(XNHex(0xB77900, 1), XNHex(0xFFD60A, 1)),
                                  NSMakeRect(16, 15, 20, 18))];
    NSTextField* t = [NSTextField wrappingLabelWithString:_note];
    t.font = Font(11, NSFontWeightRegular);
    t.textColor = XNTheme.primaryText;
    t.maximumNumberOfLines = 2;
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    NSSize ts = [t.cell cellSizeForBounds:NSMakeRect(0, 0, width - 64, 32)];
    CGFloat th = MIN(32, ceil(ts.height));
    t.frame = NSMakeRect(48, (48 - th) / 2, width - 48 - 16, th);
    [banner addSubview:t];
    [root addSubview:banner];
    top += 48 + 12;
  }
  // Footnote: two lines.
  NSTextField* foot = [NSTextField wrappingLabelWithString:kSignInNotice];
  foot.font = Font(11, NSFontWeightRegular);
  foot.textColor = self.secondaryColor;
  NSSize fsize = [foot.cell cellSizeForBounds:NSMakeRect(0, 0, width - 24, 1000)];
  CGFloat footH = ceil(fsize.height);
  CGFloat footY = _pageH - (_embedded ? 4 : 16) - footH;
  foot.frame = NSMakeRect(_margin + 24, footY, width - 24, footH);
  [root addSubview:foot];
  [root addSubview:SymbolView(@"info.circle", 13, self.secondaryColor, NSMakeRect(_margin, footY + 1, 16, 14))];

  // Sections by source profile.
  NSMutableArray<NSString*>* titles = [NSMutableArray array];
  NSMutableDictionary<NSString*, NSMutableArray*>* groups = [NSMutableDictionary dictionary];
  for (NSUInteger i = 0; i < _spaces.count; ++i) {
    NSString* key = _spaces[i].sourceProfile ?: @"";
    if (!groups[key]) { groups[key] = [NSMutableArray array]; [titles addObject:key]; }
    [groups[key] addObject:@(i)];
  }
  BOOL headers = titles.count > 1;
  NSView* doc = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, _pageW, 10)];
  CGFloat y = 0;
  for (NSUInteger g = 0; g < titles.count; ++g) {
    if (headers) {
      if (g) y += 20;
      NSTextField* h = Label(titles[g].length ? titles[g] : @"Other", 11, NSFontWeightSemibold, self.secondaryColor);
      h.frame = NSMakeRect(_margin, y, width, 14);
      [doc addSubview:h];
      y += 14 + 8;
    }
    for (NSNumber* idx in groups[titles[g]]) {
      NSView* card = [self spaceCardAtIndex:idx.unsignedIntegerValue width:width caption:!headers];
      card.frame = NSMakeRect(_margin, y, width, NSHeight(card.frame));
      [doc addSubview:card];
      y += NSHeight(card.frame) + 8;
    }
  }
  doc.frame = NSMakeRect(0, 0, _pageW, MAX(0, y - 8));
  CGFloat bottom = _pageH - footY + 12;
  [root addSubview:[self scrollWithDocument:doc top:top bottom:bottom]];
  return root;
}

- (void)spaceToggled:(NSSwitch*)sw {
  _on[sw.tag] = @(sw.state == NSControlStateValueOn);
  [self updateImportButton];
}

#pragma mark Import

- (void)importPressed {
  NSMutableArray<XNImportSpace*>* selected = [NSMutableArray array];
  for (NSUInteger i = 0; i < _spaces.count; ++i)
    if ([_on[i] boolValue]) [selected addObject:_spaces[i]];
  if (!selected.count) return;
  BOOL needsPrompts = NO;
  for (XNImportSpace* s in selected) if (s.extensions.count) needsPrompts = YES;
  NSWindow* parent = _parent;
  BOOL routes = _previewRoutes;
  _importedFrom = [self selected].name ?: _previewBrowser;
  [self show:XNImportStepImporting
        view:[self busyPageWithTitle:[NSString stringWithFormat:@"Importing %@…", Plural(selected.count, @"space", @"spaces")]
                            subtitle:_embedded ? @"It keeps going while you set up the rest." : @"This can take a moment."
                                icon:nil
                               lines:@[]]];
  [self configureSecondary:nil primary:_embedded ? @"Continue" : nil primaryEnabled:_embedded];
  NSString* source = _importedFrom;
  // Extension prompts attach to the window, so step aside while they can appear.
  // Embedded, they attach to the Welcome window over the steps.
  if (needsPrompts && _sheet) {
    [parent endSheet:_sheet];
    [_sheet orderOut:nil];
  }
  XNImportSpaces(parent, selected, routes, _searchFallback, ^(NSArray* created, NSArray* errors) {
    NSMutableArray* details = [errors mutableCopy];
    if (created.count)
      [details addObject:[selected indexOfObjectPassingTest:^BOOL(XNImportSpace* s, NSUInteger i, BOOL* stop) {
        return s.cookies.count > 0;
      }] == NSNotFound
                             ? @"Open your new spaces in the sidebar. Sign in to websites in each space."
                             : @"Open your new spaces in the sidebar. Sign in again where a site doesn’t accept the imported cookies."];
    if (needsPrompts && self->_sheet && parent.isVisible)
      [parent beginSheet:self->_sheet completionHandler:nil];
    // Detached: the Welcome closed meanwhile.
    if (!self->_ended) [self showDoneCreated:created.count lines:details];
    const BOOL wrong = created.count < selected.count ||
                       [errors indexOfObjectPassingTest:^BOOL(NSString* line, NSUInteger i, BOOL* stop) {
                         return [line hasPrefix:@"History unavailable"];
                       }] != NSNotFound;
    if (self->_embedded && wrong && !(self.failed && self.failed()))
      AlertImportFailed(source, details, 40);
  });
  // Last: the Welcome moves on, the import stays behind it.
  if (_started) _started(source);
}

- (void)showDoneCreated:(NSUInteger)created lines:(NSArray<NSString*>*)lines {
  _resultCreated = created;
  BOOL ok = created > 0;
  NSString* title = [NSString stringWithFormat:@"Created %lu %@", static_cast<unsigned long>(created),
                                               created == 1 ? @"space" : @"spaces"];
  XNImportFlipView* v = [self pageWithTitle:title subtitle:nil icon:nil];
  CGFloat width = _pageW - 2 * _margin;
  NSImageView* icon = SymbolView(ok ? @"checkmark.circle.fill" : @"exclamationmark.circle.fill", 40,
                                 ok ? [NSColor systemGreenColor] : [NSColor systemOrangeColor],
                                 _embedded ? NSMakeRect((_pageW - 48) / 2, 92, 48, 48)
                                           : NSMakeRect(_pageW - kMargin - 48, 28, 48, 48));
  icon.accessibilityLabel = ok ? @"Success" : @"Nothing created";
  [v addSubview:icon];
  if (lines.count) {
    XNImportFlipView* doc = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, _pageW, 10)];
    CGFloat y = 0;
    for (NSUInteger i = 0; i < lines.count; ++i) {
      NSTextField* l = [NSTextField wrappingLabelWithString:lines[i]];
      l.font = Font(13, NSFontWeightRegular);
      l.textColor = self.secondaryColor;
      if (_embedded) l.alignment = NSTextAlignmentCenter;
      NSSize size = [l.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)];
      l.frame = NSMakeRect(_margin, y, width, ceil(size.height));
      [doc addSubview:l];
      y += ceil(size.height) + 8;
    }
    doc.frame = NSMakeRect(0, 0, _pageW, MAX(0, y - 8));
    [v addSubview:[self scrollWithDocument:doc top:_embedded ? 164 : kContentTop - 24 bottom:_embedded ? 0 : 16]];
  }
  [self show:XNImportStepDone view:v];
  [self configureSecondary:nil primary:@"Done" primaryEnabled:YES];
}

#pragma mark Testing

- (void)testStep:(NSString*)step {
  if ([step isEqual:@"choose"]) {
    [self showChoose];
  } else if ([step isEqual:@"include"] || [step isEqual:@"reading"]) {
    if (!_sources) [self detectSources];
    if (_sourceIndex < 0) _sourceIndex = 0;
    if ([step isEqual:@"include"]) [self showInclude]; else [self showReading];
  } else if ([step isEqual:@"review"]) {
    if (_spaces) [self showReviewWithSpaces:_spaces routes:_previewRoutes note:_note];
  } else if ([step isEqual:@"importing"]) {
    [self show:XNImportStepImporting
          view:[self busyPageWithTitle:@"Importing 2 spaces…"
                            subtitle:_embedded ? @"It keeps going while you set up the rest." : @"This can take a moment."
                                icon:nil
                               lines:@[]]];
    [self configureSecondary:nil primary:_embedded ? @"Continue" : nil primaryEnabled:_embedded];
  } else if ([step isEqual:@"done"]) {
    [self showDoneCreated:2
                    lines:@[ @"Personal received 412 of 420 cookies.",
                             @"Office has 3 Web Store links in Review extensions.",
                             @"Open your new spaces in the sidebar. Sign in again where a site doesn’t accept the imported cookies." ]];
  } else if ([step isEqual:@"empty"]) {
    NSArray* keep = _spaces;
    [self showReviewWithSpaces:@[] routes:NO note:nil];
    _spaces = keep;
  }
}

@end

// MARK: Entry points

void XNImportSheetShowStepForTesting(NSWindow* sheet, NSString* step) {
  if ([sheet isKindOfClass:XNImportSheetWindow.class])
    [((XNImportSheetWindow*)sheet).controller testStep:step];
}

void XNImportStepsSetSourceForTesting(NSView* steps, NSString* browser) {
  if ([steps isKindOfClass:XNImportEmbeddedView.class])
    ((XNImportEmbeddedView*)steps).controller.previewBrowser = browser;
}

void XNImportStepsShowForTesting(NSView* steps, NSString* step) {
  if ([steps isKindOfClass:XNImportEmbeddedView.class])
    [((XNImportEmbeddedView*)steps).controller testStep:step];
}

namespace {
XNImportController* SheetImport(NSWindow* window, NSString* searchFallback, void (^finished)(void)) {
  XNImportController* c = [[XNImportController alloc] initWithParent:window];
  c.closed = ^(BOOL created) {
    if (created && finished) finished();
  };
  c.searchFallback = searchFallback;
  return c;
}

XNImportEmbeddedView* EmbeddedImport(NSWindow* window, NSString* searchFallback, void (^closed)(BOOL)) {
  XNImportEmbeddedView* view = [[XNImportEmbeddedView alloc] initWithFrame:NSZeroRect];
  view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];  // As the Welcome's pages.
  view.wantsLayer = YES;
  view.accessibilityElement = YES;
  view.accessibilityRole = NSAccessibilityGroupRole;
  view.accessibilityLabel = @"Import from another browser";
  XNImportController* c = [[XNImportController alloc] initEmbeddedWithWindow:window host:view];
  c.closed = closed;
  c.searchFallback = searchFallback;
  view.controller = c;
  return view;
}
}  // namespace

void XNPreviewBrowserImport(NSWindow* window,
                            NSArray<XNImportSpace*>* spaces,
                            BOOL routes,
                            NSString* searchFallback,
                            void (^finished)(void)) {
  XNPreviewBrowserImportWithNote(window, spaces, routes, nil, searchFallback, finished);
}

void XNPreviewBrowserImportWithNote(NSWindow* window,
                                    NSArray<XNImportSpace*>* spaces,
                                    BOOL routes,
                                    NSString* note,
                                    NSString* searchFallback,
                                    void (^finished)(void)) {
  XNImportController* c = SheetImport(window, searchFallback, finished);
  [c present];
  [c showReviewWithSpaces:spaces routes:routes note:note];
}

void XNShowBrowserImport(NSWindow* window, NSString* searchFallback, void (^finished)(void)) {
  if (!window || !XNSpaceRegistry.shared)
    return;
  XNImportController* c = SheetImport(window, searchFallback, finished);
  [c present];
  [c showChoose];
}

NSView<XNWelcomeImportSteps>* XNEmbeddedBrowserImport(NSWindow* window,
                                                      NSString* searchFallback,
                                                      void (^closed)(BOOL)) {
  if (!window || !XNSpaceRegistry.shared)
    return nil;
  XNImportEmbeddedView* view = EmbeddedImport(window, searchFallback, closed);
  __weak XNImportController* c = view.controller;
  view.start = ^{ [c showChoose]; };
  return view;
}

NSView<XNWelcomeImportSteps>* XNEmbeddedBrowserImportPreview(NSWindow* window,
                                                             NSArray<XNImportSpace*>* spaces,
                                                             BOOL routes,
                                                             NSString* note,
                                                             NSString* searchFallback,
                                                             void (^closed)(BOOL)) {
  XNImportEmbeddedView* view = EmbeddedImport(window, searchFallback, closed);
  __weak XNImportController* c = view.controller;
  view.start = ^{ [c showReviewWithSpaces:spaces routes:routes note:note]; };
  return view;
}
