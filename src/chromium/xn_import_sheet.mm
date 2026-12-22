// Copyright 2026 The Xenon Authors
// Use of this source code is governed by a BSD-style license.
//
// The browser import sheet: one window whose steps (choose, reading, review,
// importing, done) cross-fade in place.

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../xn_browser_model.h"
#import "../xn_space_icon.h"
#import "../xn_theme.h"
#import "xn_import.h"
#import "xn_import_reader.h"
#import "xn_space_registry.h"

namespace {
NSString* const kSignInNotice =
    @"Xenon won’t import or save passwords: Helium disables Chromium’s built-in password saving, so use a "
    @"third-party password manager. Without cookies, you’ll need to sign in again.";

const CGFloat kW = 640, kH = 540, kFooter = 68, kMargin = 32, kContentTop = 100;
const CGFloat kContentH = kH - kFooter;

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
  // Not installed: a rounded tile with a globe, drawn in the current appearance.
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

// Footer button. Primary is accent-filled, secondary a soft grey pill.
@interface XNImportButton : NSButton
@property BOOL primary;
@end
@implementation XNImportButton
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)accessibilityPerformPress {
  if (!self.enabled) return NO;
  [self performClick:nil];
  return YES;
}
- (void)drawRect:(NSRect)dirty {
  NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
  NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:NSHeight(r) / 2 yRadius:NSHeight(r) / 2];
  NSColor* fill = _primary ? XNTheme.accent : [XNTheme textWithAlpha:0.08];
  if (self.isHighlighted)
    fill = [fill blendedColorWithFraction:0.2 ofColor:NSColor.blackColor] ?: fill;
  [fill setFill];
  [path fill];
  NSColor* ink = _primary ? NSColor.whiteColor : XNTheme.primaryText;
  NSDictionary* attrs = @{
    NSFontAttributeName : Font(13, NSFontWeightMedium),
    NSForegroundColorAttributeName : ink
  };
  NSSize size = [self.title sizeWithAttributes:attrs];
  [self.title drawAtPoint:NSMakePoint(NSMidX(self.bounds) - size.width / 2, NSMidY(self.bounds) - size.height / 2)
           withAttributes:attrs];
  if (!self.enabled) {
    [[NSColor.windowBackgroundColor colorWithAlphaComponent:0.55] setFill];
    [path fill];
  }
}
@end

// Browser card: icon, name, caption. Dimmed when the browser has no data.
@interface XNImportChoice : NSButton
@property(strong) NSImage* icon;
@property(copy) NSString* caption;
@property BOOL chosen;
@property BOOL dimmed;
@property BOOL hovered;
@end
@implementation XNImportChoice
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return NO; }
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
  [(_chosen ? [XNTheme.accent colorWithAlphaComponent:0.14] : [XNTheme textWithAlpha:_hovered ? 0.10 : 0.05]) setFill];
  [path fill];
  if (_chosen) {
    NSBezierPath* ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 1, 1) xRadius:12 yRadius:12];
    ring.lineWidth = 2;
    [XNTheme.accent setStroke];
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
                         NSForegroundColorAttributeName : XNTheme.secondaryText,
                         NSParagraphStyleAttributeName : para}];
  if (_chosen) {
    NSImage* tinted = [Symbol(@"checkmark.circle.fill", 15, NSFontWeightRegular) copy];
    [tinted lockFocus];
    [XNTheme.accent set];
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
@property(strong) XNImportSheetWindow* sheet;
@property(copy) void (^finished)(void);
@end

@implementation XNImportController {
  NSVisualEffectView* _effect;
  NSView* _stepView;
  XNImportButton* _secondary;
  XNImportButton* _primary;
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
}

- (instancetype)initWithParent:(NSWindow*)parent {
  if ((self = [super init])) {
    _parent = parent;
    _sourceIndex = -1;
    [self buildShell];
  }
  return self;
}

#pragma mark Shell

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
  _effect = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, kW, kH)];
  _effect.material = NSVisualEffectMaterialSheet;
  _effect.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  _effect.state = NSVisualEffectStateActive;
  _effect.wantsLayer = YES;
  _effect.layer.cornerRadius = 16;
  _effect.layer.masksToBounds = YES;
  w.contentView = _effect;

  XNImportBox* line = [[XNImportBox alloc] initWithFrame:NSMakeRect(0, kFooter - 1, kW, 1)];
  line.fill = [XNTheme textWithAlpha:0.12];
  [_effect addSubview:line];

  _secondary = [self footerButton:@"Cancel" primary:NO];
  _primary = [self footerButton:@"Continue" primary:YES];
  _secondary.keyEquivalent = @"\e";
  _primary.keyEquivalent = @"\r";
}

- (XNImportButton*)footerButton:(NSString*)title primary:(BOOL)primary {
  XNImportButton* b = [[XNImportButton alloc] initWithFrame:NSMakeRect(0, (kFooter - 32) / 2, 96, 32)];
  b.bordered = NO;
  b.title = title;
  b.primary = primary;
  b.target = self;
  b.action = primary ? @selector(primaryPressed:) : @selector(secondaryPressed:);
  b.accessibilityLabel = title;
  [_effect addSubview:b];
  return b;
}

- (void)configureSecondary:(NSString*)secondary primary:(NSString*)primary primaryEnabled:(BOOL)enabled {
  CGFloat x = kW - kMargin;
  CGFloat y = (kFooter - 32) / 2;
  if (primary) {
    CGFloat w = MAX(96, ceil([primary sizeWithAttributes:@{NSFontAttributeName : Font(13, NSFontWeightMedium)}].width) + 40);
    _primary.title = primary;
    _primary.accessibilityLabel = primary;
    _primary.enabled = enabled;
    _primary.frame = NSMakeRect(x - w, y, w, 32);
    _primary.hidden = NO;
    x -= w + 12;
  } else {
    _primary.hidden = YES;
  }
  if (secondary) {
    _secondary.title = secondary;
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

- (void)closeSheet {
  _token++;
  NSWindow* parent = _parent;
  [parent endSheet:_sheet];
  [_sheet orderOut:nil];
  _sheet.controller = nil;
}

#pragma mark Steps

- (void)show:(XNImportStep)step view:(NSView*)view {
  _step = step;
  view.frame = NSMakeRect(0, kFooter, kW, kH - kFooter);
  NSView* old = _stepView;
  _stepView = view;
  view.alphaValue = old ? 0 : 1;
  [_effect addSubview:view positioned:NSWindowBelow relativeTo:nil];
  if (old) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
      ctx.duration = 0.2;
      view.animator.alphaValue = 1;
      old.animator.alphaValue = 0;
    } completionHandler:^{ [old removeFromSuperview]; }];
  }
}

// Same header on every page: title at y=28 (22pt), subtitle 6 below, content at 100.
- (XNImportFlipView*)pageWithTitle:(NSString*)title subtitle:(NSString*)subtitle icon:(NSImage*)icon {
  XNImportFlipView* v = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, kW, kH - kFooter)];
  CGFloat textWidth = kW - 2 * kMargin - (icon ? 64 : 0);
  NSTextField* t = Label(title, 22, NSFontWeightSemibold, XNTheme.primaryText);
  t.frame = NSMakeRect(kMargin, 28, textWidth, 26);
  [v addSubview:t];
  if (subtitle) {
    NSTextField* s = Label(subtitle, 13, NSFontWeightRegular, XNTheme.secondaryText);
    s.frame = NSMakeRect(kMargin, 60, textWidth, 16);
    [v addSubview:s];
  }
  if (icon) {
    NSImageView* iv = [[NSImageView alloc] initWithFrame:NSMakeRect(kW - kMargin - 48, 28, 48, 48)];
    iv.image = icon;
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    iv.accessibilityElement = NO;
    [v addSubview:iv];
  }
  return v;
}

- (NSScrollView*)scrollWithDocument:(NSView*)doc top:(CGFloat)top bottom:(CGFloat)bottom {
  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, top, kW, kH - kFooter - top - bottom)];
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = NSHeight(doc.frame) > NSHeight(scroll.frame);
  scroll.autohidesScrollers = YES;
  scroll.borderType = NSNoBorder;
  scroll.documentView = doc;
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

- (void)showChoose {
  _hasChoose = YES;
  if (!_sources)
    [self detectSources];
  [self show:XNImportStepChoose view:[self buildChooseView]];
  [self configureSecondary:@"Cancel" primary:@"Continue" primaryEnabled:[self selected] != nil];
}

- (NSView*)buildChooseView {
  XNImportFlipView* root = [self pageWithTitle:@"Import from another browser"
                                      subtitle:@"Choose the browser to bring into Xenon. Close it first."
                                          icon:nil];
  const int cols = 4;
  const CGFloat cardW = 132, cardH = 112, gap = 16;
  NSUInteger rows = (_sources.count + cols - 1) / cols;
  CGFloat height = rows * cardH + (rows - 1) * gap;
  NSView* doc = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, kW, height)];
  for (NSUInteger i = 0; i < _sources.count; ++i) {
    XNImportSource* s = _sources[i];
    XNImportChoice* c = [[XNImportChoice alloc]
        initWithFrame:NSMakeRect(kMargin + (i % cols) * (cardW + gap), (i / cols) * (cardH + gap), cardW, cardH)];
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
    [doc addSubview:c];
  }
  [root addSubview:[self scrollWithDocument:doc top:kContentTop bottom:0]];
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
  [self configureSecondary:@"Cancel" primary:@"Continue" primaryEnabled:YES];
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
  [panel beginSheetModalForWindow:_sheet completionHandler:^(NSModalResponse result) {
    if (result != NSModalResponseOK || !panel.URL.path.length) return;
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
  const CGFloat width = kW - 2 * kMargin, rowH = 56;
  XNImportBox* box = [[XNImportBox alloc] initWithFrame:NSMakeRect(kMargin, kContentTop, width, rowH * rows.count)];
  box.fill = [XNTheme textWithAlpha:0.05];
  box.radius = 12;
  [root addSubview:box];
  for (NSUInteger i = 0; i < rows.count; ++i) {
    NSArray* r = rows[i];
    CGFloat ry = i * rowH;
    [box addSubview:SymbolView(r[0], 16, XNTheme.accent, NSMakeRect(16, ry + 18, 20, 20))];
    NSTextField* t = Label(r[1], 13, NSFontWeightMedium, XNTheme.primaryText);
    t.frame = NSMakeRect(48, ry + 12, width - 48 - 70, 16);
    [box addSubview:t];
    NSTextField* d = Label(r[2], 11, NSFontWeightRegular, XNTheme.secondaryText);
    d.frame = NSMakeRect(48, ry + 30, width - 48 - 70, 14);
    [box addSubview:d];
    NSSwitch* sw = [[NSSwitch alloc] initWithFrame:NSMakeRect(width - 16 - 38, ry + (rowH - 22) / 2, 38, 22)];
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
  CGFloat y = 200;
  NSProgressIndicator* spin = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect((kW - 24) / 2, y, 24, 24)];
  spin.style = NSProgressIndicatorStyleSpinning;
  spin.indeterminate = YES;
  [spin startAnimation:nil];
  spin.accessibilityLabel = title;
  [v addSubview:spin];
  y += 40;
  for (NSString* line in lines) {
    NSTextField* l = Label(line, 13, NSFontWeightRegular, XNTheme.secondaryText);
    l.alignment = NSTextAlignmentCenter;
    l.frame = NSMakeRect(kMargin, y, kW - 2 * kMargin, 16);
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
    case XNImportStepDone: {
      void (^finished)(void) = _finished;
      BOOL created = _resultCreated > 0;
      [self closeSheet];
      if (created && finished) finished();
      break;
    }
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
      if (_hasChoose) [self showInclude]; else [self closeSheet];
      break;
    default:
      [self closeSheet];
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
      if (token != self->_token || !self->_sheet.controller) return;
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
    [v addSubview:SymbolView(@"tray", 44, XNTheme.secondaryText, NSMakeRect((kW - 60) / 2, 190, 60, 60), NSFontWeightLight)];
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
    NSTextField* l = Label(chips[c], 11, NSFontWeightMedium, muted ? [XNTheme textWithAlpha:0.45] : XNTheme.secondaryText);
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
    NSTextField* e = Label(emoji, 19, NSFontWeightRegular, XNTheme.primaryText);
    e.alignment = NSTextAlignmentCenter;
    e.frame = NSMakeRect(0, 5, 36, 26);
    [badge addSubview:e];
  }
  BOOL caption = showCaption && s.sourceProfile.length && ![s.sourceProfile isEqual:s.name];
  NSTextField* name = Label(s.name, 13, NSFontWeightSemibold, XNTheme.primaryText);
  name.frame = NSMakeRect(textX, caption ? pad + 3 : pad + 10, width - textX - pad - 52, 16);
  [card addSubview:name];
  if (caption) {
    NSTextField* cap = Label(s.sourceProfile, 11, NSFontWeightRegular, XNTheme.secondaryText);
    cap.frame = NSMakeRect(textX, pad + 21, width - textX - pad - 52, 14);
    [card addSubview:cap];
  }
  for (NSView* chip in chipViews) {
    chip.frame = NSOffsetRect(chip.frame, textX, pad + 36 + 10);
    [card addSubview:chip];
  }
  NSSwitch* sw = [[NSSwitch alloc] initWithFrame:NSMakeRect(width - pad - 38, pad + 7, 38, 22)];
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
  const CGFloat width = kW - 2 * kMargin;
  CGFloat top = kContentTop;
  if (_note.length) {
    XNImportBox* banner = [[XNImportBox alloc] initWithFrame:NSMakeRect(kMargin, top, width, 48)];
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
  foot.textColor = XNTheme.secondaryText;
  NSSize fsize = [foot.cell cellSizeForBounds:NSMakeRect(0, 0, width - 24, 1000)];
  CGFloat footH = ceil(fsize.height);
  CGFloat footY = kH - kFooter - 16 - footH;
  foot.frame = NSMakeRect(kMargin + 24, footY, width - 24, footH);
  [root addSubview:foot];
  [root addSubview:SymbolView(@"info.circle", 13, XNTheme.secondaryText, NSMakeRect(kMargin, footY + 1, 16, 14))];

  // Sections by source profile.
  NSMutableArray<NSString*>* titles = [NSMutableArray array];
  NSMutableDictionary<NSString*, NSMutableArray*>* groups = [NSMutableDictionary dictionary];
  for (NSUInteger i = 0; i < _spaces.count; ++i) {
    NSString* key = _spaces[i].sourceProfile ?: @"";
    if (!groups[key]) { groups[key] = [NSMutableArray array]; [titles addObject:key]; }
    [groups[key] addObject:@(i)];
  }
  BOOL headers = titles.count > 1;
  NSView* doc = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, kW, 10)];
  CGFloat y = 0;
  for (NSUInteger g = 0; g < titles.count; ++g) {
    if (headers) {
      if (g) y += 20;
      NSTextField* h = Label(titles[g].length ? titles[g] : @"Other", 11, NSFontWeightSemibold, XNTheme.secondaryText);
      h.frame = NSMakeRect(kMargin, y, width, 14);
      [doc addSubview:h];
      y += 14 + 8;
    }
    for (NSNumber* idx in groups[titles[g]]) {
      NSView* card = [self spaceCardAtIndex:idx.unsignedIntegerValue width:width caption:!headers];
      card.frame = NSMakeRect(kMargin, y, width, NSHeight(card.frame));
      [doc addSubview:card];
      y += NSHeight(card.frame) + 8;
    }
  }
  doc.frame = NSMakeRect(0, 0, kW, MAX(0, y - 8));
  CGFloat bottom = kH - kFooter - footY + 12;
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
  [self show:XNImportStepImporting
        view:[self busyPageWithTitle:[NSString stringWithFormat:@"Importing %@…", Plural(selected.count, @"space", @"spaces")]
                            subtitle:@"This can take a moment."
                                icon:nil
                               lines:@[]]];
  [self configureSecondary:nil primary:nil primaryEnabled:NO];
  // Extension prompts attach to the window, so step aside while they can appear.
  if (needsPrompts) {
    [parent endSheet:_sheet];
    [_sheet orderOut:nil];
  }
  XNImportSpaces(parent, selected, routes, ^(NSArray* created, NSArray* errors) {
    NSMutableArray* details = [errors mutableCopy];
    if (created.count)
      [details addObject:[selected indexOfObjectPassingTest:^BOOL(XNImportSpace* s, NSUInteger i, BOOL* stop) {
        return s.cookies.count > 0;
      }] == NSNotFound
                             ? @"Open your new spaces in the sidebar. Sign in to websites in each space."
                             : @"Open your new spaces in the sidebar. Sign in again where a site doesn’t accept the imported cookies."];
    if (needsPrompts && parent.isVisible)
      [parent beginSheet:self->_sheet completionHandler:nil];
    [self showDoneCreated:created.count lines:details];
  });
}

- (void)showDoneCreated:(NSUInteger)created lines:(NSArray<NSString*>*)lines {
  _resultCreated = created;
  BOOL ok = created > 0;
  NSString* title = [NSString stringWithFormat:@"Created %lu %@", static_cast<unsigned long>(created),
                                               created == 1 ? @"space" : @"spaces"];
  XNImportFlipView* v = [self pageWithTitle:title subtitle:nil icon:nil];
  CGFloat width = kW - 2 * kMargin;
  NSImageView* icon = SymbolView(ok ? @"checkmark.circle.fill" : @"exclamationmark.circle.fill", 40,
                                 ok ? [NSColor systemGreenColor] : [NSColor systemOrangeColor],
                                 NSMakeRect(kW - kMargin - 48, 28, 48, 48));
  icon.accessibilityLabel = ok ? @"Success" : @"Nothing created";
  [v addSubview:icon];
  if (lines.count) {
    XNImportFlipView* doc = [[XNImportFlipView alloc] initWithFrame:NSMakeRect(0, 0, kW, 10)];
    CGFloat y = 0;
    for (NSUInteger i = 0; i < lines.count; ++i) {
      NSTextField* l = [NSTextField wrappingLabelWithString:lines[i]];
      l.font = Font(13, NSFontWeightRegular);
      l.textColor = XNTheme.secondaryText;
      NSSize size = [l.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)];
      l.frame = NSMakeRect(kMargin, y, width, ceil(size.height));
      [doc addSubview:l];
      y += ceil(size.height) + 8;
    }
    doc.frame = NSMakeRect(0, 0, kW, MAX(0, y - 8));
    [v addSubview:[self scrollWithDocument:doc top:kContentTop - 24 bottom:16]];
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
          view:[self busyPageWithTitle:@"Importing 2 spaces…" subtitle:@"This can take a moment." icon:nil lines:@[]]];
    [self configureSecondary:nil primary:nil primaryEnabled:NO];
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

void XNPreviewBrowserImport(NSWindow* window,
                            NSArray<XNImportSpace*>* spaces,
                            BOOL routes,
                            void (^finished)(void)) {
  XNPreviewBrowserImportWithNote(window, spaces, routes, nil, finished);
}

void XNPreviewBrowserImportWithNote(NSWindow* window,
                                    NSArray<XNImportSpace*>* spaces,
                                    BOOL routes,
                                    NSString* note,
                                    void (^finished)(void)) {
  XNImportController* c = [[XNImportController alloc] initWithParent:window];
  c.finished = finished;
  [c present];
  [c showReviewWithSpaces:spaces routes:routes note:note];
}

void XNShowBrowserImport(NSWindow* window, void (^finished)(void)) {
  if (!window || !XNSpaceRegistry.shared)
    return;
  XNImportController* c = [[XNImportController alloc] initWithParent:window];
  c.finished = finished;
  [c present];
  [c showChoose];
}
