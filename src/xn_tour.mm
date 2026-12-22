// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_tour.h"

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

#import "chrome/browser/ui/cocoa/xenon/xn_controls.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_settings_window.h"
#import "chrome/browser/ui/cocoa/xenon/xn_shell_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_sidebar_view.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"
#import "chrome/browser/ui/cocoa/xenon/xn_views.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"

namespace {

constexpr CGFloat kBubbleWidth = 340;
constexpr CGFloat kPad = 18;
constexpr CGFloat kArrow = 10;
constexpr CGFloat kClipHeight = 150;
NSString* const kStateKey = @"XNOnboarding";

NSTimeInterval gCheckmarkDuration = 0.6;
NSDictionary* (^gLoader)(void);
void (^gSaver)(NSDictionary*);
id<XNTourHost> (^gHostProvider)(void);

NSString* TrackName(XNTourTrack t) {
  return t == XNTourTrackFull ? @"full" : t == XNTourTrackArc ? @"arc" : @"none";
}

XNTourTrack TrackFromName(id name) {
  if ([name isEqual:@"full"]) return XNTourTrackFull;
  if ([name isEqual:@"arc"]) return XNTourTrackArc;
  return XNTourTrackNone;
}

NSColor* BubbleTint() { return [NSColor colorWithSRGBRed:0.07 green:0.08 blue:0.11 alpha:0.9]; }

BOOL ReduceMotion() { return [XNSidebarView reduceMotion]; }

NSMapTable<NSWindow*, XNTourController*>* Controllers() {
  static NSMapTable* table = [NSMapTable weakToStrongObjectsMapTable];
  return table;
}

// Height of |field| wrapped at |width|.
CGFloat TextHeight(NSTextField* field, CGFloat width) {
  return ceil([field.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height);
}

NSTextField* Wrapping(NSString* text, CGFloat size, NSFontWeight weight, CGFloat alpha) {
  NSTextField* f = [NSTextField wrappingLabelWithString:text ?: @""];
  f.font = [NSFont systemFontOfSize:size weight:weight];
  f.textColor = [NSColor colorWithWhite:1 alpha:alpha];
  f.selectable = NO;
  f.refusesFirstResponder = YES;
  return f;
}

NSButton* Quiet(NSButton* b) {
  b.refusesFirstResponder = YES;
  return b;
}

}  // namespace

NSString* XNTourResourcePath(NSString* name, NSString* type) {
  return XNWelcomeResourcePath(name, type, @"Tour");
}

#pragma mark - Anchor

@implementation XNTourAnchor
+ (instancetype)anchorWithView:(NSView*)view rect:(NSRect)rect {
  XNTourAnchor* a = [[XNTourAnchor alloc] init];
  a->_view = view;
  a->_rect = NSIsEmptyRect(rect) ? view.bounds : rect;
  return a;
}
+ (instancetype)anchorWithView:(NSView*)view {
  return [self anchorWithView:view rect:NSZeroRect];
}
@end

#pragma mark - Step

@implementation XNTourStep
@end

namespace {

XNTourStep* Step(NSString* identifier, NSInteger chapter, NSString* title, NSString* body,
                 NSString* presentation, XNTourTarget target, NSArray<NSNumber*>* actions) {
  XNTourStep* s = [[XNTourStep alloc] init];
  s.identifier = identifier;
  s.chapter = chapter;
  s.title = title;
  s.body = body;
  s.presentation = presentation;
  s.target = target;
  s.actions = actions;
  return s;
}

NSNumber* A(XNTourAction a) { return @(a); }

}  // namespace

NSArray<NSString*>* XNTourChapterTitles(void) {
  return @[ @"Tabs", @"Spaces", @"Power tools" ];
}

NSArray<XNTourStep*>* XNTourStepsForTrack(XNTourTrack track) {
  if (track == XNTourTrackFull) {
    XNTourStep* sidebar = Step(@"sidebar", 0, @"Your tabs live on the left",
        @"Tabs run top to bottom in the sidebar. Hide it with Ctrl+Cmd+S and see the page full width.",
        @"Try it", XNTourTargetSidebar, @[ A(XNTourActionSidebarHidden), A(XNTourActionSidebarShown) ]);
    sidebar.bodyAfterFirstAction =
        @"Now bring it back: press Ctrl+Cmd+S again, or move the pointer to the left edge to peek.";
    sidebar.setup = XNTourSetupPeek;
    XNTourStep* command = Step(@"command", 0, @"One bar for everything",
        @"Cmd+T opens a new tab or searches. Cmd+L edits the address. Type a few letters and your open tabs "
        @"show up too.",
        @"Try it", XNTourTargetToolbar, @[ A(XNTourActionCommandBarOpened) ]);
    XNTourStep* favorites = Step(@"favorites", 0, @"Favorites and media controls",
        @"Favorites sit at the top of each Space. A tab that plays sound shows mute and play controls right "
        @"in its row.",
        @"Try it", XNTourTargetFavorites, @[]);
    XNTourStep* pinned = Step(@"pinned", 0, @"Pin what you always need",
        @"Right-click a tab and choose Pin Tab. Pinned tabs scroll with the list and are never archived. "
        @"Everything else archives itself after a while; find it under Recently Archived.",
        @"Try it", XNTourTargetTabList, @[ A(XNTourActionTabPinned) ]);
    pinned.clip = @"archive";
    pinned.setup = XNTourSetupArchive;
    XNTourStep* folders = Step(@"folders", 0, @"Folders and multi-select",
        @"Cmd-click two tabs, then right-click and choose New Folder. Pinned tabs can live in folders.",
        @"Try it", XNTourTargetPinnedArea, @[ A(XNTourActionFolderMade) ]);
    XNTourStep* spaces = Step(@"spaces", 1, @"Spaces are separate profiles",
        @"Each Space has its own logins, cookies and extensions. Make a second Space, then swipe two fingers "
        @"across the sidebar to move to it.",
        @"Try it", XNTourTargetSpaceSwitcher,
        @[ A(XNTourActionSpaceCreated), A(XNTourActionSpaceSwitched) ]);
    spaces.bodyAfterFirstAction = @"Now swipe two fingers across the sidebar (or press Ctrl+Cmd+Right) to switch.";
    spaces.commandTitle = @"New Space…";
    spaces.command = XNTourCommandNewSpaceForm;
    spaces.clip = @"swipe";
    spaces.setup = XNTourSetupInvertMouse;
    XNTourStep* edge = Step(@"edge-drag", 1, @"Move a tab to another Space",
        @"Drag a tab to the left or right edge of the sidebar and hold. The sidebar slides to the next Space; "
        @"drop the tab there.",
        @"Try it", XNTourTargetSidebar, @[ A(XNTourActionTabMovedToSpace) ]);
    edge.clip = @"edge-drag";
    XNTourStep* customize = Step(@"customize", 1, @"Make a Space yours",
        @"Colours, a pattern, an icon and a name. A text colour switch in Customize sets light or dark text "
        @"for this Space.",
        @"Try it", XNTourTargetCustomize, @[ A(XNTourActionCustomizeOpened) ]);
    customize.commandTitle = @"Customize this Space";
    customize.command = XNTourCommandCustomizeSpace;
    XNTourStep* switcher = Step(@"switcher", 1, @"Flip through recent tabs",
        @"Hold Ctrl and press Tab to cycle through your recent tabs. Let go to open the one you picked.",
        @"Try it", XNTourTargetPage, @[ A(XNTourActionSwitcherShown) ]);
    XNTourStep* peek = Step(@"peek", 2, @"Peek",
        @"A link to another site from a pinned tab or a Favorite opens in Peek: a card over the page that "
        @"belongs to that tab.",
        @"Try it", XNTourTargetFavorites, @[ A(XNTourActionPeekOpened) ]);
    peek.clip = @"peek";
    XNTourStep* split = Step(@"split", 2, @"Split view",
        @"Press Opt+Cmd+N to open a second tab beside this one.", @"Try it", XNTourTargetPage,
        @[ A(XNTourActionSplitOpened) ]);
    XNTourStep* pathfinder = Step(@"pathfinder", 2, @"Pathfinder",
        @"Open a link this profile cannot see and Pathfinder offers the Space that can. This is an example: "
        @"nothing is opened.",
        @"Example", XNTourTargetToolbar, @[ A(XNTourActionDemoSwitched) ]);
    pathfinder.commandTitle = @"Show the example";
    pathfinder.command = XNTourCommandShowDemoPathfinder;
    pathfinder.setup = XNTourSetupPathfinder;
    XNTourStep* settings = Step(@"settings", 2, @"Settings and shortcuts",
        @"Everything is in Settings (Cmd+,). The Shortcuts pane remaps any key.", @"Try it",
        XNTourTargetSidebar, @[ A(XNTourActionSettingsOpened) ]);
    settings.commandTitle = @"Open Settings";
    settings.command = XNTourCommandOpenSettings;
    return @[ sidebar, command, favorites, pinned, folders, spaces, edge, customize, switcher, peek, split,
              pathfinder, settings ];
  }
  if (track == XNTourTrackArc) {
    XNTourStep* spaces = Step(@"arc-spaces", -1, @"Spaces are real profiles",
        @"Each Space has its own cookies and logins, not shared ones. Pathfinder sends a link to the Space "
        @"that can open it. This is an example: nothing is opened.",
        @"Example", XNTourTargetToolbar, @[ A(XNTourActionDemoSwitched) ]);
    spaces.commandTitle = @"Show the example";
    spaces.command = XNTourCommandShowDemoPathfinder;
    spaces.setup = XNTourSetupPathfinder;
    XNTourStep* edge = Step(@"arc-edge", -1, @"Moving a tab to another Space",
        @"Drag the tab to the sidebar edge and hold. The sidebar slides to the next Space; drop it there.",
        @"Watch", XNTourTargetSidebar, @[ A(XNTourActionTabMovedToSpace) ]);
    edge.clip = @"edge-drag";
    XNTourStep* pinned = Step(@"arc-pinned", -1, @"Pinned tabs scroll with the list",
        @"Pinned means never archived, and pinned tabs sit in the list instead of a separate strip. Other "
        @"tabs archive after a while.",
        @"Try it", XNTourTargetTabList, @[ A(XNTourActionTabPinned) ]);
    pinned.setup = XNTourSetupArchive;
    XNTourStep* command = Step(@"arc-command", -1, @"The command bar and shortcuts",
        @"Cmd+T and Cmd+L both open the command bar. Ctrl+Tab flips through recent tabs and Opt+Cmd+N opens "
        @"a split. Every key can be remapped in Settings > Shortcuts.",
        @"Try it", XNTourTargetToolbar, @[ A(XNTourActionCommandBarOpened) ]);
    XNTourStep* where = Step(@"arc-where", -1, @"Where things are",
        @"Settings is Cmd+,. Archived tabs are under Recently Archived in the menu.", @"Try it",
        XNTourTargetSidebar, @[ A(XNTourActionSettingsOpened) ]);
    where.commandTitle = @"Open Settings";
    where.command = XNTourCommandOpenSettings;
    XNTourStep* end = Step(@"arc-end", -1, @"Want the full tour?",
        @"Choose Help > Take the Tour any time.", @"", XNTourTargetWindow, @[]);
    return @[ spaces, edge, pinned, command, where, end ];
  }
  return @[];
}

#pragma mark - Store

@implementation XNTourStore

+ (void)setLoader:(NSDictionary* (^)(void))loader saver:(void (^)(NSDictionary*))saver {
  gLoader = [loader copy];
  gSaver = [saver copy];
}

+ (NSDictionary*)state {
  NSDictionary* d = gLoader ? gLoader() : [NSUserDefaults.standardUserDefaults dictionaryForKey:kStateKey];
  return [d isKindOfClass:NSDictionary.class] ? d : @{};
}

+ (void)updateState:(void (^)(NSMutableDictionary*))update {
  NSMutableDictionary* d = [[self state] mutableCopy];
  update(d);
  if (gSaver) {
    gSaver([d copy]);
  } else if (!gLoader) {
    [NSUserDefaults.standardUserDefaults setObject:[d copy] forKey:kStateKey];
  }
}

+ (void)reset {
  if (gSaver) {
    gSaver(@{});
  } else if (!gLoader) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kStateKey];
  }
}

@end

#pragma mark - Views

// Triangle pointing at the anchor. |side| is the bubble side it sits on; it
// points away from the bubble. (Not flipped: y runs up.)
typedef NS_ENUM(NSInteger, XNTourSide) { XNTourSideLeft, XNTourSideRight, XNTourSideTop, XNTourSideBottom };

@interface XNTourArrowView : NSView
@property(nonatomic) XNTourSide side;
@end

@implementation XNTourArrowView
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirty {
  NSBezierPath* p = [NSBezierPath bezierPath];
  const NSRect b = self.bounds;
  switch (_side) {
    case XNTourSideLeft:
      [p moveToPoint:NSMakePoint(NSMinX(b), NSMidY(b))];
      [p lineToPoint:NSMakePoint(NSMaxX(b), NSMinY(b))];
      [p lineToPoint:NSMakePoint(NSMaxX(b), NSMaxY(b))];
      break;
    case XNTourSideRight:
      [p moveToPoint:NSMakePoint(NSMaxX(b), NSMidY(b))];
      [p lineToPoint:NSMakePoint(NSMinX(b), NSMinY(b))];
      [p lineToPoint:NSMakePoint(NSMinX(b), NSMaxY(b))];
      break;
    case XNTourSideTop:
      [p moveToPoint:NSMakePoint(NSMidX(b), NSMaxY(b))];
      [p lineToPoint:NSMakePoint(NSMinX(b), NSMinY(b))];
      [p lineToPoint:NSMakePoint(NSMaxX(b), NSMinY(b))];
      break;
    case XNTourSideBottom:
      [p moveToPoint:NSMakePoint(NSMidX(b), NSMinY(b))];
      [p lineToPoint:NSMakePoint(NSMinX(b), NSMaxY(b))];
      [p lineToPoint:NSMakePoint(NSMaxX(b), NSMaxY(b))];
      break;
  }
  [p closePath];
  [BubbleTint() setFill];
  [p fill];
}
@end

@interface XNTourDotsView : NSView
@property(nonatomic) NSInteger count;
@property(nonatomic) NSInteger current;
@end

@implementation XNTourDotsView
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirty {
  for (NSInteger i = 0; i < _count; ++i) {
    NSRect r = NSMakeRect(i * 12, (NSHeight(self.bounds) - 6) / 2, 6, 6);
    [[NSColor colorWithWhite:1 alpha:i == _current ? 0.95 : 0.3] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:r] fill];
  }
}
@end

@implementation XNTourCalloutView {
  XNGlassView* _glass;
  XNTourDotsView* _dots;
  NSTextField* _tag;
  NSView* _clip;
  AVQueuePlayer* _player;
  AVPlayerLooper* _looper;
  XNTourArrowView* _arrow;
  NSImageView* _check;
  BOOL _checkmark;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)isOpaque { return NO; }
- (BOOL)isAccessibilityElement { return NO; }

- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  self.wantsLayer = YES;
  self.layer.masksToBounds = NO;
  self.layer.shadowColor = NSColor.blackColor.CGColor;
  self.layer.shadowOpacity = 0.3;
  self.layer.shadowRadius = 18;
  self.layer.shadowOffset = CGSizeMake(0, -6);
  _glass = [[XNGlassView alloc] initWithFrame:self.bounds];
  _glass.cornerRadius = 18;
  _glass.strength = 0.8;
  _glass.blur = 0.6;
  _glass.tintColor = BubbleTint();
  _glass.passthrough = YES;
  _glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [self addSubview:_glass];
  _arrow = [[XNTourArrowView alloc] initWithFrame:NSMakeRect(0, 0, kArrow, 2 * kArrow)];
  _arrow.hidden = YES;
  [self addSubview:_arrow];
  _tag = Wrapping(@"", 11, NSFontWeightSemibold, 0.55);
  _titleLabel = Wrapping(@"", 16, NSFontWeightSemibold, 1);
  _bodyLabel = Wrapping(@"", 13, NSFontWeightRegular, 0.8);
  [self addSubview:_tag];
  [self addSubview:_titleLabel];
  [self addSubview:_bodyLabel];
  _dots = [[XNTourDotsView alloc] initWithFrame:NSMakeRect(0, 0, 100, 14)];
  [self addSubview:_dots];
  _nextButton = Quiet(XNCreatePrimaryButton(@"Next", nil, nil));
  _skipButton = Quiet(XNCreateTextButton(@"Skip tour", nil, nil));
  [self addSubview:_nextButton];
  [self addSubview:_skipButton];
  _nextButton.accessibilityLabel = @"Next";
  _skipButton.accessibilityLabel = @"Skip tour";
  _check = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"checkmark.circle.fill"
                                                         accessibilityDescription:@"Done"]];
  _check.contentTintColor = [NSColor colorWithSRGBRed:0.35 green:0.85 blue:0.5 alpha:1];
  _check.frame = NSMakeRect(kBubbleWidth - kPad - 22, kPad - 2, 22, 22);
  _check.hidden = YES;
  [self addSubview:_check];
  return self;
}

- (NSView*)arrowView { return _arrow; }
- (BOOL)arrowShown { return !_arrow.hidden; }
- (NSView*)clipView { return _clip; }
- (BOOL)checkmarkShown { return _checkmark; }

- (void)dealloc {
  [_player pause];
}

- (void)setCheckmark:(BOOL)on {
  _checkmark = on;
  _check.hidden = !on;
}

// Lays the bubble out for |step| at the fixed width; returns its height.
// |buttonTitle| the Next button, |later|: show "Finish later".
- (CGFloat)configureWithStep:(XNTourStep*)step
                        body:(NSString*)body
                         tag:(NSString*)tag
                  dotsCount:(NSInteger)count
                 dotsCurrent:(NSInteger)current
                 nextTitle:(NSString*)nextTitle
                      later:(BOOL)later
                       skip:(BOOL)skip
                 setupText:(nullable NSString*)setup {
  for (NSView* v in @[ _laterButton ?: NSNull.null, _commandButton ?: NSNull.null, _setupLabel ?: NSNull.null,
                       _setupButton ?: NSNull.null, _clip ?: NSNull.null ]) {
    if ([v isKindOfClass:NSView.class]) [v removeFromSuperview];
  }
  _laterButton = nil;
  _commandButton = nil;
  _setupLabel = nil;
  _setupButton = nil;
  [_player pause];
  _player = nil;
  _looper = nil;
  _clip = nil;
  [self setCheckmark:NO];

  const CGFloat w = kBubbleWidth - 2 * kPad;
  _tag.stringValue = tag.uppercaseString;
  _titleLabel.stringValue = step.title;
  _bodyLabel.stringValue = body;
  CGFloat y = kPad;
  _tag.frame = NSMakeRect(kPad, y, w, 14);
  y += 18;
  _titleLabel.frame = NSMakeRect(kPad, y, w - 26, TextHeight(_titleLabel, w - 26));
  y = NSMaxY(_titleLabel.frame) + 6;
  _bodyLabel.frame = NSMakeRect(kPad, y, w, TextHeight(_bodyLabel, w));
  y = NSMaxY(_bodyLabel.frame) + 12;

  if (step.clip) {
    if (NSString* path = XNTourResourcePath(step.clip, @"mp4")) {
      _clip = [[NSView alloc] initWithFrame:NSMakeRect(kPad, y, w, kClipHeight)];
      _clip.wantsLayer = YES;
      _clip.layer.cornerRadius = 10;
      _clip.layer.masksToBounds = YES;
      _clip.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.3].CGColor;
      AVPlayerItem* item = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]];
      _player = [AVQueuePlayer queuePlayerWithItems:@[]];
      _player.muted = YES;
      _looper = [AVPlayerLooper playerLooperWithPlayer:_player templateItem:item];
      AVPlayerLayer* layer = [AVPlayerLayer playerLayerWithPlayer:_player];
      layer.frame = _clip.bounds;
      layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
      [_clip.layer addSublayer:layer];
      if (!ReduceMotion()) [_player play];
      [self addSubview:_clip];
      y = NSMaxY(_clip.frame) + 12;
    }
  }
  if (step.commandTitle) {
    _commandButton = Quiet(XNCreateSecondaryButton(step.commandTitle, nil, nil));
    _commandButton.accessibilityLabel = step.commandTitle;
    [_commandButton sizeToFit];
    _commandButton.frame = NSMakeRect(kPad, y, NSWidth(_commandButton.frame), 28);
    [self addSubview:_commandButton];
    y = NSMaxY(_commandButton.frame) + 12;
  }
  if (setup.length) {
    _setupLabel = Wrapping(setup, 12, NSFontWeightRegular, 0.7);
    _setupLabel.frame = NSMakeRect(kPad, y, w, TextHeight(_setupLabel, w));
    [self addSubview:_setupLabel];
    y = NSMaxY(_setupLabel.frame) + 6;
    _setupButton = Quiet(XNCreateSecondaryButton(@"Open Settings", nil, nil));
    _setupButton.accessibilityLabel = @"Open Settings";
    [_setupButton sizeToFit];
    _setupButton.frame = NSMakeRect(kPad, y, NSWidth(_setupButton.frame), 26);
    [self addSubview:_setupButton];
    y = NSMaxY(_setupButton.frame) + 12;
  }

  // Bottom row: dots on the left, buttons on the right.
  _nextButton.title = nextTitle;
  _nextButton.accessibilityLabel = nextTitle;
  [_nextButton sizeToFit];
  CGFloat x = kBubbleWidth - kPad;
  _nextButton.frame = NSMakeRect(x - NSWidth(_nextButton.frame), y, NSWidth(_nextButton.frame), 30);
  x = NSMinX(_nextButton.frame) - 6;
  _skipButton.hidden = !skip;
  if (skip) {
    [_skipButton sizeToFit];
    _skipButton.frame = NSMakeRect(x - NSWidth(_skipButton.frame), y, NSWidth(_skipButton.frame), 30);
    x = NSMinX(_skipButton.frame) - 4;
  }
  if (later) {
    _laterButton = Quiet(XNCreateTextButton(@"Finish later", nil, nil));
    _laterButton.accessibilityLabel = @"Finish later";
    [_laterButton sizeToFit];
    _laterButton.frame = NSMakeRect(x - NSWidth(_laterButton.frame), y, NSWidth(_laterButton.frame), 30);
    [self addSubview:_laterButton];
  }
  _dots.count = count;
  _dots.current = current;
  _dots.frame = NSMakeRect(kPad, y + 8, MAX(1, count) * 12, 14);
  _dots.hidden = count <= 1;
  [_dots setNeedsDisplay:YES];
  const CGFloat height = y + 30 + kPad;
  [self setFrameSize:NSMakeSize(kBubbleWidth, height)];
  return height;
}

// |side|: the bubble side the arrow sits on; |offset|: its centre along that
// side (from the bubble's top or left).
- (void)pointArrowSide:(XNTourSide)side offset:(CGFloat)offset hidden:(BOOL)hidden {
  _arrow.hidden = hidden;
  if (hidden) return;
  const NSSize b = self.bounds.size;
  _arrow.side = side;
  switch (side) {
    case XNTourSideLeft:
      _arrow.frame = NSMakeRect(-kArrow, offset - kArrow, kArrow, 2 * kArrow);
      break;
    case XNTourSideRight:
      _arrow.frame = NSMakeRect(b.width, offset - kArrow, kArrow, 2 * kArrow);
      break;
    case XNTourSideTop:
      _arrow.frame = NSMakeRect(offset - kArrow, -kArrow, 2 * kArrow, kArrow);
      break;
    case XNTourSideBottom:
      _arrow.frame = NSMakeRect(offset - kArrow, b.height, 2 * kArrow, kArrow);
      break;
  }
  [_arrow setNeedsDisplay:YES];
}

@end

// Dims the page a little, except around the anchor.
@interface XNTourSpotlightView : NSView
@property(nonatomic) NSRect hole;
- (void)setHole:(NSRect)hole animated:(BOOL)animated;
@end

@implementation XNTourSpotlightView {
  CAShapeLayer* _dim;
  CAShapeLayer* _ring;
}

- (BOOL)isOpaque { return NO; }
- (NSView*)hitTest:(NSPoint)point { return nil; }

- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  _dim = [CAShapeLayer layer];
  _dim.fillRule = kCAFillRuleEvenOdd;
  _dim.fillColor = [NSColor colorWithWhite:0 alpha:0.22].CGColor;
  _ring = [CAShapeLayer layer];
  _ring.fillColor = nil;
  _ring.strokeColor = [NSColor colorWithWhite:1 alpha:0.55].CGColor;
  _ring.lineWidth = 2;
  [self.layer addSublayer:_dim];
  [self.layer addSublayer:_ring];
  self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  return self;
}

- (CGPathRef)pathForHole:(NSRect)hole full:(BOOL)full CF_RETURNS_RETAINED {
  CGMutablePathRef path = CGPathCreateMutable();
  if (full) CGPathAddRect(path, nullptr, self.bounds);
  if (!NSIsEmptyRect(hole)) {
    CGPathAddRoundedRect(path, nullptr, NSInsetRect(hole, -4, -4), 12, 12);
  }
  return path;
}

- (void)setHole:(NSRect)hole animated:(BOOL)animated {
  _hole = hole;
  _dim.frame = self.bounds;
  _ring.frame = self.bounds;
  CGPathRef dim = [self pathForHole:hole full:YES];
  CGPathRef ring = [self pathForHole:hole full:NO];
  if (NSIsEmptyRect(hole)) {
    CGPathRelease(ring);
    ring = CGPathCreateMutable();
  }
  if (animated && !ReduceMotion()) {
    for (CAShapeLayer* layer in @[ _dim, _ring ]) {
      CABasicAnimation* a = [CABasicAnimation animationWithKeyPath:@"path"];
      a.fromValue = (__bridge id)(layer == _dim ? _dim.path : _ring.path);
      a.duration = 0.25;
      a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
      [layer addAnimation:a forKey:@"path"];
    }
  }
  _dim.path = dim;
  _ring.path = ring;
  CGPathRelease(dim);
  CGPathRelease(ring);
}

- (void)layout {
  [super layout];
  [self setHole:_hole animated:NO];
}
@end

// Passes everything but the bubble through to what is below.
@interface XNTourOverlayView : NSView
@property(nonatomic, weak) NSView* bubble;
@end

@implementation XNTourOverlayView
- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)isOpaque { return NO; }
- (BOOL)isAccessibilityElement { return NO; }
- (NSView*)hitTest:(NSPoint)point {
  NSView* bubble = _bubble;
  if (!bubble || bubble.hidden) return nil;
  NSPoint local = [bubble convertPoint:point fromView:self.superview];
  if (!NSPointInRect(local, bubble.bounds)) return nil;
  return [bubble hitTest:point];
}
@end

#pragma mark - Controller

namespace {

enum class Tip { kPathfinder, kArchive, kPeek, kAlone };

NSString* TipID(Tip t) {
  switch (t) {
    case Tip::kPathfinder: return @"pathfinder";
    case Tip::kArchive: return @"archive";
    case Tip::kPeek: return @"peek";
    case Tip::kAlone: return @"alone";
  }
}

NSInteger SnapshotInt(NSDictionary* s, NSString* key) { return [s[key] integerValue]; }

}  // namespace

@implementation XNTourController {
  __weak id<XNTourHost> _host;
  XNTourTrack _track;
  NSArray<XNTourStep*>* _steps;
  NSInteger _index;
  NSInteger _phase;
  XNTourOverlayView* _overlay;
  XNTourSpotlightView* _spot;
  XNTourCalloutView* _callout;
  BOOL _finished, _active, _tip, _checking, _waitingForFocus;
  NSTimer* _checkTimer;
  NSTimer* _pollTimer;
  NSTimer* _tipTimer;
  NSDictionary* _snapshot;
  id _resizeObserver;
  id _shellObserver;
  id _keyMonitor;
  XNTourStep* _tipStep;
  NSString* _tipID;
  NSString* _shownBody;
  NSInteger _stepStartSpaces;
}

+ (NSTimeInterval)checkmarkDuration { return gCheckmarkDuration; }
+ (void)setCheckmarkDuration:(NSTimeInterval)d { gCheckmarkDuration = d; }

+ (XNTourController*)controllerForWindow:(NSWindow*)window {
  return window ? [Controllers() objectForKey:window] : nil;
}

- (XNTourTrack)track { return _track; }
- (NSArray<XNTourStep*>*)steps { return _steps; }
- (NSInteger)stepIndex { return _index; }
- (XNTourStep*)currentStep {
  if (_tip) return _tipStep;
  return _index >= 0 && _index < (NSInteger)_steps.count ? _steps[_index] : nil;
}
- (BOOL)isActive { return _active; }
- (XNTourCalloutView*)callout { return _callout; }
- (NSView*)overlay { return _overlay; }
- (NSRect)spotlightRect { return _spot.hole; }
- (BOOL)isFinished { return _finished; }
- (BOOL)isShowingTip { return _tip && _callout != nil; }

- (instancetype)initWithHost:(id<XNTourHost>)host track:(XNTourTrack)track {
  if (!(self = [super init])) return nil;
  _host = host;
  _track = track;
  _steps = XNTourStepsForTrack(track);
  return self;
}

+ (XNTourController*)startTrack:(XNTourTrack)track forHost:(id<XNTourHost>)host {
  NSWindow* window = host.window;
  if (!window || [host tourIsPrivate]) return nil;
  [[Controllers() objectForKey:window] stop];
  [XNTourStore updateState:^(NSMutableDictionary* s) {
    s[@"track"] = TrackName(track);
    s[@"step"] = @0;
    s[@"done"] = @(track == XNTourTrackNone);
    s[@"resumed"] = @NO;
  }];
  XNTourController* c = [[XNTourController alloc] initWithHost:host track:track];
  [Controllers() setObject:c forKey:window];
  if (track == XNTourTrackNone) {
    // One quiet toast, once.
    [c performSelector:@selector(showAloneToast) withObject:nil afterDelay:1.5];
  } else {
    [c begin];
  }
  return c;
}

+ (void)setHostProvider:(id<XNTourHost> (^)(void))provider {
  gHostProvider = [provider copy];
}

+ (XNTourController*)startTrackInFrontWindow:(XNTourTrack)track {
  id<XNTourHost> host = gHostProvider ? gHostProvider() : nil;
  if (!host) {
    for (NSWindow* w in NSApp.orderedWindows) {
      if (w.visible && [w.windowController conformsToProtocol:@protocol(XNTourHost)]) {
        host = (id<XNTourHost>)w.windowController;
        break;
      }
    }
  }
  if (!host) return nil;
  if (track == XNTourTrackNone) {
    track = TrackFromName([XNTourStore state][@"track"]) == XNTourTrackArc ? XNTourTrackArc : XNTourTrackFull;
  }
  return [self startTrack:track forHost:host];
}

+ (XNTourController*)resumeForHost:(id<XNTourHost>)host {
  NSWindow* window = host.window;
  if (!window || [host tourIsPrivate]) return nil;
  NSDictionary* state = [XNTourStore state];
  XNTourTrack track = TrackFromName(state[@"track"]);
  if (track == XNTourTrackNone || [state[@"done"] boolValue]) return nil;
  if ([state[@"resumed"] boolValue]) {
    [XNTourStore updateState:^(NSMutableDictionary* s) { s[@"done"] = @YES; }];
    return nil;
  }
  [XNTourStore updateState:^(NSMutableDictionary* s) { s[@"resumed"] = @YES; }];
  [[Controllers() objectForKey:window] stop];
  XNTourController* c = [[XNTourController alloc] initWithHost:host track:track];
  c->_index = MAX(0, MIN((NSInteger)[state[@"step"] integerValue], (NSInteger)c->_steps.count - 1));
  [Controllers() setObject:c forKey:window];
  [c begin];
  return c;
}

#pragma mark Overlay

- (void)installOverlay {
  id<XNTourHost> host = _host;
  if (_overlay || !host) return;
  NSView* root = [host tourOverlayHostView];
  _overlay = [[XNTourOverlayView alloc] initWithFrame:root.bounds];
  _overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  _overlay.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  _spot = [[XNTourSpotlightView alloc] initWithFrame:_overlay.bounds];
  [_overlay addSubview:_spot];
  [root addSubview:_overlay positioned:NSWindowAbove relativeTo:nil];
  __weak XNTourController* weakSelf = self;
  _resizeObserver = [NSNotificationCenter.defaultCenter
      addObserverForName:NSWindowDidResizeNotification
                  object:host.window
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(NSNotification*) { [weakSelf relayout]; }];
  _shellObserver = [NSNotificationCenter.defaultCenter
      addObserverForName:XNShellStateDidChangeNotification
                  object:nil
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(NSNotification*) { [weakSelf noteReload]; }];
  _snapshot = [host tourSnapshot];
  _pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.4
                                               repeats:YES
                                                 block:^(NSTimer*) { [weakSelf noteReload]; }];
  // Split view is a Chromium command: its key is watched, never consumed.
  _keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                      handler:^NSEvent*(NSEvent* e) {
    const NSEventModifierFlags f = e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if ((f & (NSEventModifierFlagOption | NSEventModifierFlagCommand)) ==
            (NSEventModifierFlagOption | NSEventModifierFlagCommand) &&
        e.keyCode == 45 /* N */ && e.window == [weakSelf window]) {
      [weakSelf noteAction:XNTourActionSplitOpened];
    }
    return e;
  }];
}

- (NSWindow*)window { return _host.window; }

- (void)removeOverlay {
  [_pollTimer invalidate];
  _pollTimer = nil;
  [_checkTimer invalidate];
  _checkTimer = nil;
  [_tipTimer invalidate];
  _tipTimer = nil;
  if (_resizeObserver) [NSNotificationCenter.defaultCenter removeObserver:_resizeObserver];
  if (_shellObserver) [NSNotificationCenter.defaultCenter removeObserver:_shellObserver];
  if (_keyMonitor) [NSEvent removeMonitor:_keyMonitor];
  _resizeObserver = _shellObserver = _keyMonitor = nil;
  [_overlay removeFromSuperview];
  _overlay = nil;
  _spot = nil;
  _callout = nil;
}

- (void)stop {
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  _active = NO;
  [self removeOverlay];
  NSWindow* window = self.window;
  if (window && [Controllers() objectForKey:window] == self) [Controllers() removeObjectForKey:window];
}

#pragma mark Steps

- (void)begin {
  _active = YES;
  _tip = NO;
  [self installOverlay];
  [self presentCurrentStep];
}

static BOOL NeedsKeyboard(XNTourStep* step) {
  for (NSNumber* a in step.actions) {
    switch ((XNTourAction)a.integerValue) {
      case XNTourActionSidebarHidden:
      case XNTourActionCommandBarOpened:
      case XNTourActionSwitcherShown:
      case XNTourActionSplitOpened:
        return YES;
      default:
        break;
    }
  }
  return NO;
}

// A field editor holds the keyboard (the person is typing).
- (BOOL)typing {
  NSResponder* r = self.window.firstResponder;
  return [r isKindOfClass:NSTextView.class] && ((NSTextView*)r).isFieldEditor;
}

// Skips steps that cannot work now (Pathfinder with one Space) and adapts the
// ones that depend on what the person has.
- (BOOL)skippable:(XNTourStep*)step snapshot:(NSDictionary*)snap {
  return _track == XNTourTrackFull && [step.identifier isEqual:@"pathfinder"] &&
         SnapshotInt(snap, @"spaces") < 2;
}

- (void)presentCurrentStep {
  id<XNTourHost> host = _host;
  if (!host || !_overlay) return;
  while (_index < (NSInteger)_steps.count && [self skippable:_steps[_index] snapshot:[host tourSnapshot]]) {
    ++_index;
  }
  if (_index >= (NSInteger)_steps.count) {
    [self finishTour];
    return;
  }
  XNTourStep* step = _steps[_index];
  _phase = 0;
  _checking = NO;
  [XNTourStore updateState:^(NSMutableDictionary* s) { s[@"step"] = @(self->_index); }];
  if (NeedsKeyboard(step) && [self typing] && !_waitingForFocus) {
    // Not over somebody typing: wait until the field lets go.
    _waitingForFocus = YES;
    _callout.hidden = YES;
    [self performSelector:@selector(retryPresent) withObject:nil afterDelay:0.5];
    return;
  }
  _waitingForFocus = NO;
  if ([step.identifier isEqual:@"switcher"] && SnapshotInt([host tourSnapshot], @"tabs") < 2) {
    [host tourPerformCommand:XNTourCommandSampleTabs];  // Two tabs to flip between.
  }
  _snapshot = [host tourSnapshot];
  _stepStartSpaces = SnapshotInt(_snapshot, @"spaces");
  [self layoutCallout];
}

- (void)retryPresent {
  if (!_active) return;
  _waitingForFocus = NO;
  [self presentCurrentStep];
}

// The actions this step still waits for, adapted to what exists now.
- (NSArray<NSNumber*>*)pendingActionsOf:(XNTourStep*)step {
  NSArray<NSNumber*>* all = step.actions;
  if ([step.identifier isEqual:@"spaces"] && _stepStartSpaces >= 2) {
    return @[ A(XNTourActionSpaceSwitched) ];  // A second Space is already there.
  }
  return all;
}

- (NSString*)bodyOf:(XNTourStep*)step {
  NSDictionary* snap = [_host tourSnapshot];
  NSString* id = step.identifier;
  if ([id isEqual:@"favorites"] && SnapshotInt(snap, @"favorites") == 0) {
    return @"Favorites sit at the top of each Space. Add one by dragging a tab up there. A tab that plays "
           @"sound shows mute and play controls right in its row.";
  }
  if ([id isEqual:@"edge-drag"] || [id isEqual:@"arc-edge"]) {
    if (SnapshotInt(snap, @"spaces") < 2) {
      return @"With two Spaces, drag a tab to the left or right edge of the sidebar and hold. The sidebar "
             @"slides to the next Space; drop the tab there.";
    }
  }
  if ([id isEqual:@"peek"] && SnapshotInt(snap, @"favorites") == 0) {
    return @"A link to another site from a pinned tab or a Favorite opens in Peek: a card over the page that "
           @"belongs to that tab. Add a Favorite to try it.";
  }
  if (_phase > 0 && step.bodyAfterFirstAction) return step.bodyAfterFirstAction;
  return step.body;
}

- (NSString*)presentationOf:(XNTourStep*)step {
  NSDictionary* snap = [_host tourSnapshot];
  NSString* id = step.identifier;
  if (([id isEqual:@"favorites"] && SnapshotInt(snap, @"favorites") == 0) ||
      (([id isEqual:@"edge-drag"] || [id isEqual:@"arc-edge"]) && SnapshotInt(snap, @"spaces") < 2) ||
      ([id isEqual:@"peek"] && SnapshotInt(snap, @"favorites") == 0)) {
    return @"Watch";
  }
  return step.presentation;
}

// The setup line text, nil when the setting is already right.
- (nullable NSString*)setupTextFor:(XNTourStep*)step section:(NSInteger*)section {
  NSDictionary* snap = [_host tourSnapshot];
  switch (step.setup) {
    case XNTourSetupPeek:
      *section = XNSettingsSectionGeneral;
      return XNShellState.defaultPeekEnabled
                 ? nil
                 : @"Turn on “Peek at the hidden sidebar” so it slides back in from the left edge.";
    case XNTourSetupInvertMouse:
      *section = XNSettingsSectionGeneral;
      return XNShellState.invertMouseSpaceSwitch
                 ? nil
                 : @"If the swipe feels backwards, switch on “Invert mouse Space switching”.";
    case XNTourSetupArchive:
      *section = XNSettingsSectionProfiles;
      return SnapshotInt(snap, @"archiveInterval") == 0
                 ? @"“Archive tabs after” is set to Never, so tabs are never archived. Pick a time."
                 : nil;
    case XNTourSetupPathfinder: {
      *section = XNSettingsSectionLinks;
      XNPathfinderStore* store = XNPathfinderStore.shared;
      if (!store.enabled) return @"Pathfinder is off. Turn on “Enable Pathfinder”.";
      if (!store.smartCheckEnabled && store.rules.count == 0) {
        return @"Pathfinder only speaks up with “Check access across profiles” on, or a rule. Turn one on.";
      }
      return nil;
    }
    default:
      return nil;
  }
}

- (void)layoutCallout {
  id<XNTourHost> host = _host;
  XNTourStep* step = self.currentStep;
  if (!host || !step || !_overlay) return;
  if (!_callout) {
    _callout = [[XNTourCalloutView alloc] initWithFrame:NSMakeRect(0, 0, kBubbleWidth, 200)];
    _overlay.bubble = _callout;
    [_overlay addSubview:_callout];
  }
  _callout.hidden = NO;
  NSInteger section = XNSettingsSectionGeneral;
  NSString* setup = _tip ? nil : [self setupTextFor:step section:&section];
  NSString* body = _tip ? step.body : [self bodyOf:step];
  NSString* tag = @"";
  NSInteger dots = 0, current = 0;
  BOOL later = NO;
  NSString* nextTitle = @"Next";
  BOOL skip = YES;
  if (_tip) {
    tag = @"Tip";
    nextTitle = @"Got it";
    skip = NO;
  } else {
    NSString* chapterName = @"";
    NSInteger first = 0, last = (NSInteger)_steps.count - 1;
    if (step.chapter >= 0) {
      first = 0;
      while (first < (NSInteger)_steps.count && _steps[first].chapter != step.chapter) ++first;
      last = first;
      while (last + 1 < (NSInteger)_steps.count && _steps[last + 1].chapter == step.chapter) ++last;
      chapterName = XNTourChapterTitles()[step.chapter];
      later = _index == last && last + 1 < (NSInteger)_steps.count;
    }
    dots = last - first + 1;
    current = _index - first;
    NSString* kind = [self presentationOf:step];
    if (step.chapter >= 0) {
      tag = [NSString stringWithFormat:@"%@ · %ld of %ld%@%@", chapterName, (long)(current + 1), (long)dots,
                                       kind.length ? @" · " : @"", kind];
    } else {
      tag = [NSString stringWithFormat:@"%ld of %ld%@%@", (long)(_index + 1), (long)_steps.count,
                                       kind.length ? @" · " : @"", kind];
    }
    if (_index == (NSInteger)_steps.count - 1) {
      nextTitle = @"Done";
      skip = NO;
    }
  }
  const CGFloat height = [_callout configureWithStep:step
                                                body:body
                                                 tag:tag
                                           dotsCount:dots
                                         dotsCurrent:current
                                           nextTitle:nextTitle
                                               later:later
                                                skip:skip
                                           setupText:setup];
  (void)height;
  _shownBody = body;
  _callout.nextButton.target = self;
  _callout.nextButton.action = @selector(nextClicked:);
  _callout.skipButton.target = self;
  _callout.skipButton.action = @selector(skipClicked:);
  _callout.laterButton.target = self;
  _callout.laterButton.action = @selector(laterClicked:);
  _callout.commandButton.target = self;
  _callout.commandButton.action = @selector(commandClicked:);
  _callout.setupButton.target = self;
  _callout.setupButton.action = @selector(setupClicked:);
  _callout.setupButton.tag = section;
  [self placeCallout];
}

- (void)placeCallout {
  id<XNTourHost> host = _host;
  XNTourStep* step = self.currentStep;
  if (!host || !step || !_callout || !_overlay) return;
  [_overlay.superview addSubview:_overlay positioned:NSWindowAbove relativeTo:nil];
  _overlay.frame = _overlay.superview.bounds;
  const NSRect bounds = _overlay.bounds;
  const NSSize size = _callout.frame.size;
  NSRect target = NSZeroRect;
  XNTourAnchor* anchor = step.target == XNTourTargetWindow ? nil : [host tourAnchorForTarget:step.target];
  if (anchor.view.window == _overlay.window && anchor.view.window) {
    NSRect r = [_overlay convertRect:anchor.rect fromView:anchor.view];
    if (!NSIsEmptyRect(NSIntersectionRect(r, bounds))) target = NSIntersectionRect(r, bounds);
  }
  [_spot setHole:target animated:YES];
  const CGFloat margin = 12;
  NSPoint origin;
  if (NSIsEmptyRect(target)) {
    origin = NSMakePoint(NSMidX(bounds) - size.width / 2, NSMidY(bounds) - size.height / 2);
    [_callout pointArrowSide:XNTourSideLeft offset:0 hidden:YES];
  } else {
    // Overlay coordinates run up. The bubble goes right of the anchor when
    // there is room, else left, below or above; its arrow sits on the side
    // that faces the anchor.
    XNTourSide side = XNTourSideLeft;
    const CGFloat room = kArrow + margin;
    if (NSMaxX(target) + room + size.width <= NSMaxX(bounds)) {
      origin = NSMakePoint(NSMaxX(target) + room, NSMidY(target) - size.height / 2);
      side = XNTourSideLeft;
    } else if (NSMinX(target) - room - size.width >= NSMinX(bounds)) {
      origin = NSMakePoint(NSMinX(target) - room - size.width, NSMidY(target) - size.height / 2);
      side = XNTourSideRight;
    } else if (NSMinY(target) - room - size.height >= NSMinY(bounds)) {
      origin = NSMakePoint(NSMidX(target) - size.width / 2, NSMinY(target) - room - size.height);
      side = XNTourSideTop;
    } else {
      origin = NSMakePoint(NSMidX(target) - size.width / 2, NSMaxY(target) + room);
      side = XNTourSideBottom;
    }
    origin.x = MAX(NSMinX(bounds) + margin, MIN(origin.x, NSMaxX(bounds) - size.width - margin));
    origin.y = MAX(NSMinY(bounds) + margin, MIN(origin.y, NSMaxY(bounds) - size.height - margin));
    const NSRect frame = NSMakeRect(origin.x, origin.y, size.width, size.height);
    CGFloat offset;
    if (side == XNTourSideLeft || side == XNTourSideRight) {
      offset = NSMaxY(frame) - NSMidY(target);  // From the bubble's top.
      offset = MAX(26, MIN(size.height - 26, offset));
    } else {
      offset = NSMidX(target) - NSMinX(frame);
      offset = MAX(26, MIN(size.width - 26, offset));
    }
    [_callout pointArrowSide:side offset:offset hidden:NO];
  }
  _callout.frame = NSMakeRect(round(origin.x), round(origin.y), size.width, size.height);
}

- (void)relayout {
  if (!_active || !_callout) return;
  [self placeCallout];
}

#pragma mark Advancing

- (void)nextClicked:(id)sender { [self next]; }
- (void)skipClicked:(id)sender { [self skip]; }
- (void)laterClicked:(id)sender { [self finishLater]; }

- (void)commandClicked:(id)sender {
  XNTourStep* step = self.currentStep;
  if (step.command != XNTourCommandNone) [_host tourPerformCommand:step.command];
}

- (void)setupClicked:(NSButton*)sender {
  [_host tourOpenSettingsSection:sender.tag];
}

- (void)next {
  if (!_active) return;
  if (_tip) {
    [self endTip];
    return;
  }
  [_checkTimer invalidate];
  _checkTimer = nil;
  _checking = NO;
  if (_index + 1 >= (NSInteger)_steps.count) {
    [self finishTour];
    return;
  }
  ++_index;
  [self presentCurrentStep];
}

- (void)finishTour {
  [XNTourStore updateState:^(NSMutableDictionary* s) { s[@"done"] = @YES; }];
  _finished = YES;
  [self stop];
}

- (void)skip {
  if (_tip) {
    [self endTip];
    return;
  }
  [self finishTour];
}

- (void)finishLater {
  // Keeps the step, not done: the next launch resumes once.
  [XNTourStore updateState:^(NSMutableDictionary* s) {
    s[@"step"] = @(MIN(self->_index + 1, (NSInteger)self->_steps.count - 1));
  }];
  _finished = YES;
  [self stop];
}

- (void)finishCheckmarkNow {
  if (!_checking) return;
  [_checkTimer invalidate];
  _checkTimer = nil;
  _checking = NO;
  [self next];
}

- (void)noteAction:(XNTourAction)action {
  if (!_active || _tip) return;
  XNTourStep* step = self.currentStep;
  if (!step || _checking || _waitingForFocus) return;
  NSArray<NSNumber*>* pending = [self pendingActionsOf:step];
  if (!pending.count) return;
  // The expected next action, or a later one (the earlier part was done before).
  NSInteger match = NSNotFound;
  for (NSInteger i = _phase; i < (NSInteger)pending.count; ++i) {
    if (pending[i].integerValue == action) {
      match = i;
      break;
    }
  }
  if (match == NSNotFound) return;
  _phase = match + 1;
  if (_phase < (NSInteger)pending.count) {
    [self layoutCallout];  // The body moves on to the second part.
    return;
  }
  _checking = YES;
  [_callout setCheckmark:YES];
  __weak XNTourController* weakSelf = self;
  _checkTimer = [NSTimer scheduledTimerWithTimeInterval:gCheckmarkDuration
                                                repeats:NO
                                                  block:^(NSTimer*) { [weakSelf finishCheckmarkNow]; }];
  [self placeCallout];
}

- (void)noteReload {
  id<XNTourHost> host = _host;
  if (!host || !_overlay) return;
  NSDictionary* now = [host tourSnapshot];
  NSDictionary* before = _snapshot;
  _snapshot = now;
  if (before) {
    // Counts belong to one Space: a switch compares nothing.
    const BOOL sameSpace = SnapshotInt(now, @"spaceIndex") == SnapshotInt(before, @"spaceIndex") &&
                           SnapshotInt(now, @"spaces") == SnapshotInt(before, @"spaces");
    if (sameSpace && SnapshotInt(now, @"pinned") > SnapshotInt(before, @"pinned")) {
      [self noteAction:XNTourActionTabPinned];
    }
    if (sameSpace && SnapshotInt(now, @"folders") > SnapshotInt(before, @"folders")) {
      [self noteAction:XNTourActionFolderMade];
    }
    if (SnapshotInt(now, @"spaces") > SnapshotInt(before, @"spaces")) [self noteAction:XNTourActionSpaceCreated];
    if (SnapshotInt(now, @"spaceIndex") != SnapshotInt(before, @"spaceIndex") &&
        SnapshotInt(now, @"spaces") == SnapshotInt(before, @"spaces")) {
      [self noteAction:XNTourActionSpaceSwitched];
    }
    if (SnapshotInt(before, @"sidebarVisible") && !SnapshotInt(now, @"sidebarVisible")) {
      [self noteAction:XNTourActionSidebarHidden];
    }
    if (!SnapshotInt(before, @"sidebarVisible") && SnapshotInt(now, @"sidebarVisible")) {
      [self noteAction:XNTourActionSidebarShown];
    }
    if (!SnapshotInt(before, @"customizeOpen") && SnapshotInt(now, @"customizeOpen")) {
      [self noteAction:XNTourActionCustomizeOpened];
    }
    if (sameSpace && SnapshotInt(now, @"archived") > SnapshotInt(before, @"archived")) {
      [self noteAction:XNTourActionTabArchived];
    }
  }
  if (_active && _callout && !_checking && !_waitingForFocus) {
    // Settings or the model changed: the setup line, the body and the anchor.
    XNTourStep* step = self.currentStep;
    NSInteger section = 0;
    NSString* setup = _tip ? nil : [self setupTextFor:step section:&section];
    const BOOL hasSetup = _callout.setupLabel != nil;
    NSString* body = _tip ? step.body : [self bodyOf:step];
    if (hasSetup != (setup != nil) || (setup && ![_callout.setupLabel.stringValue isEqual:setup]) ||
        ![body isEqual:_shownBody]) {
      [self layoutCallout];
    } else {
      [self placeCallout];
    }
  }
}

#pragma mark Tips

- (void)showAloneToast {
  if (!_active && !_overlay) {
    if (![self tipAllowed:TipID(Tip::kAlone)]) return;
    [self showTip:TipID(Tip::kAlone)];
  }
}

- (BOOL)tipAllowed:(NSString*)tipID {
  NSArray* shown = [XNTourStore state][@"tips"];
  return ![shown containsObject:tipID];
}

- (void)showTip:(NSString*)tipID {
  XNTourStep* s = nil;
  if ([tipID isEqual:@"pathfinder"]) {
    s = Step(@"tip-pathfinder", -1, @"Pathfinder offers another Space",
             @"This link may work better in another Space. Switch opens it there, Not now keeps it here. "
             @"The ⋯ menu can always open a site in a Space you pick.",
             @"", XNTourTargetToolbar, @[]);
  } else if ([tipID isEqual:@"archive"]) {
    s = Step(@"tip-archive", -1, @"A tab was archived",
             @"Tabs you leave alone are archived after a while. Find them under Recently Archived in the "
             @"menu. Pin a tab to keep it.",
             @"", XNTourTargetSidebar, @[]);
  } else if ([tipID isEqual:@"peek"]) {
    s = Step(@"tip-peek", -1, @"That is Peek",
             @"Links to other sites from pinned tabs and Favorites open in a card over the page that "
             @"belongs to the tab you opened it from.",
             @"", XNTourTargetPage, @[]);
  } else if ([tipID isEqual:@"alone"]) {
    s = Step(@"tip-alone", -1, @"Tour anytime", @"Choose Help > Take the Tour whenever you want it.", @"",
             XNTourTargetWindow, @[]);
  }
  if (!s) return;
  [XNTourStore updateState:^(NSMutableDictionary* st) {
    NSMutableArray* shown = [(NSArray*)st[@"tips"] mutableCopy] ?: [NSMutableArray array];
    [shown addObject:tipID];
    st[@"tips"] = shown;
  }];
  _tip = YES;
  _tipStep = s;
  _tipID = tipID;
  _active = YES;
  [self installOverlay];
  [self layoutCallout];
  __weak XNTourController* weakSelf = self;
  const NSTimeInterval life = [tipID isEqual:@"alone"] ? 4 : 12;
  _tipTimer = [NSTimer scheduledTimerWithTimeInterval:life
                                              repeats:NO
                                                block:^(NSTimer*) { [weakSelf endTip]; }];
}

- (void)endTip {
  if (!_tip) return;
  [self stop];
}

// A first-time tip for |window|, once, when a tour was ever chosen (not for
// "Leave me alone") and none is on screen.
+ (void)noteTip:(Tip)tip window:(NSWindow*)window {
  XNTourController* c = [Controllers() objectForKey:window];
  if (c.active) return;
  NSDictionary* state = [XNTourStore state];
  if (TrackFromName(state[@"track"]) == XNTourTrackNone) return;
  if ([(NSArray*)state[@"tips"] containsObject:TipID(tip)]) return;
  id host = window.windowController;
  if (![host conformsToProtocol:@protocol(XNTourHost)] || [(id<XNTourHost>)host tourIsPrivate]) return;
  XNTourController* t = [[XNTourController alloc] initWithHost:host track:XNTourTrackNone];
  [Controllers() setObject:t forKey:window];
  [t showTip:TipID(tip)];
}

@end

void XNTourNoteAction(NSWindow* window, XNTourAction action) {
  if (!window) return;
  XNTourController* c = [XNTourController controllerForWindow:window];
  if (c.active && !c.showingTip) {
    [c noteAction:action];
    return;
  }
  switch (action) {
    case XNTourActionPathfinderShown: [XNTourController noteTip:Tip::kPathfinder window:window]; break;
    case XNTourActionPeekOpened: [XNTourController noteTip:Tip::kPeek window:window]; break;
    case XNTourActionTabArchived: [XNTourController noteTip:Tip::kArchive window:window]; break;
    default: break;
  }
}

void XNTourNoteReload(NSWindow* window) {
  if (!window) return;
  XNTourController* c = [XNTourController controllerForWindow:window];
  if (c.active) [c noteReload];
}
