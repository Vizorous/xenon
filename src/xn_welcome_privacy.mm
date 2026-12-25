// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_welcome_privacy.h"

#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cmath>

#import "chrome/browser/ui/cocoa/xenon/xn_welcome.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_apps.h"
#import "chrome/browser/ui/cocoa/xenon/xn_welcome_search_menu.h"
#include "chrome/browser/ui/cocoa/xenon/xn_welcome_water.h"

namespace {

constexpr CGFloat kColumn = 430;  // Left edge of the services list.
constexpr CGFloat kColumnWidth = 340;
constexpr CGFloat kRowPad = 12;

NSColor* White(CGFloat opacity) { return [NSColor colorWithWhite:1 alpha:opacity]; }

NSTextField* Label(NSView* parent, NSString* text, NSFont* font, CGFloat alpha, NSRect frame) {
  NSTextField* label = [NSTextField labelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  label.frame = frame;
  [parent addSubview:label];
  return label;
}

NSTextField* Wrapping(NSString* text, NSFont* font, CGFloat alpha, CGFloat width) {
  NSTextField* label = [NSTextField wrappingLabelWithString:text];
  label.font = font;
  label.textColor = White(alpha);
  label.preferredMaxLayoutWidth = width;
  label.selectable = NO;
  // fittingSize can stop a line short; measure the wrapped cell instead.
  [label setFrameSize:NSMakeSize(width, std::ceil([label.cell cellSizeForBounds:
      NSMakeRect(0, 0, width, CGFLOAT_MAX)].height))];
  return label;
}

// Helium's strings (components/helium_onboarding/helium_onboarding_strings.grdp,
// branded Xenon in this tree), with the services named as Helium's.
struct Service {
  NSString* pref;
  NSString* title;
  NSString* desc;
};

[[clang::no_destroy]] const Service kConnection = {
    @"services.enabled", @"Allow connecting to Helium services",
    @"Xenon will use Helium services to provide additional functionality, such as: extension downloads, native !bangs, "
    @"filter list updates, and browser updates. When disabled, none of these features will work, but "
    @"Xenon will not make any web requests."};

// The macOS set, in Helium's order (spell check files are not offered on macOS).
[[clang::no_destroy]] const Service kServices[] = {
    {@"services.ext_proxy", @"Proxy extension downloads and updates",
     @"When enabled, Xenon will proxy extension downloads and updates to protect your privacy. When "
     @"disabled, downloading and updating extensions will not work."},
    {@"services.bangs", @"Allow downloading the !bangs list",
     @"Xenon will fetch a list of bangs that help you browse the Internet faster, such as !w or !gh. "
     @"When disabled, bangs will not work."},
    {@"services.ublock_assets", @"Allow downloading filter lists for uBlock Origin",
     @"Xenon will fetch fresh filter lists for uBlock Origin. All requests to lists are proxied to "
     @"protect your privacy. When disabled, default filter lists will be loaded from local storage, "
     @"which are only updated along with Xenon. Optional filter lists will be requested without proxying."},
    {@"services.browser_updates", @"Allow automatic browser updates",
     @"Xenon will automatically check for updates and install them. This includes browser and component "
     @"updates. We recommend keeping this setting enabled to ensure you get the latest features and "
     @"security updates."},
};

struct Engine {
  NSString* keyword;
  NSString* name;
  int category;  // 0 private, 1 small, 2 mainstream.
  NSString* desc;
};

// Shown in XNSearchEngineKeywords' order: DuckDuckGo (the default) and Google
// first, then the rest sorted by privacy as Helium lists them
// (search-engine-config.ts).
[[clang::no_destroy]] const Engine kEngines[] = {
    {@"duckduckgo", @"DuckDuckGo", 0,
     @"Privacy-focused. Relies on Bing for results. Promises not to track or profile you."},
    {@"google", @"Google", 2,
     @"It's Google. It dominates the search market, collects extensive personal data, and profiles you."},
    {@"kagi", @"Kagi", 0,
     @"Privacy-focused. Doesn't use Google or Bing. Has custom ranking. Requires a paid account. No ads, "
     @"tracking, or profiling."},
    {@"startpage", @"Startpage", 0,
     @"Privacy-focused. Relies on Google and Bing for results. Promises not to track or profile you."},
    {@"brave", @"Brave", 0,
     @"Privacy-focused. Doesn't use Google or Bing. Promises not to track or profile you. May show "
     @"promotions related to Brave services."},
    {@"ecosia", @"Ecosia", 1,
     @"May plant trees for clicking ads. Relies on Google and Bing for results. Sends tracking data to "
     @"Google and Microsoft."},
    {@"qwant", @"Qwant", 1,
     @"Based in Europe. Relies on Bing for results. Sends tracking data to Microsoft."},
    {@"bing", @"Bing", 2,
     @"Collects extensive personal data. Privacy controls are buried and limited. Subjectively "
     @"overwhelming UI."},
};

}  // namespace

// Lays rows out top-down inside the scroll view.
@interface XNWelcomePrivacyList : NSView
@end
@implementation XNWelcomePrivacyList
- (BOOL)isFlipped { return YES; }
@end

@implementation XNWelcomePrivacyPicker {
  NSView* _intro;
  NSView* _list;
  CAGradientLayer* _light;
  XNWelcomeNavigationButton* _back;
  XNWelcomeNavigationButton* _continue;
  XNWelcomeSearchMenu* _engine;
  NSSwitch* _connection;
  NSMutableArray<NSSwitch*>* _switches;
  NSMutableArray<NSView*>* _rows;  // Dimmed with the connection toggle off.
}

- (instancetype)initWithFrame:(NSRect)frame
                     services:(NSDictionary<NSString*, NSNumber*>*)services
                 searchEngine:(NSString*)engine {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.wantsLayer = YES;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  _light = [CAGradientLayer layer];
  _light.type = kCAGradientLayerRadial;
  _light.frame = self.bounds;
  _light.startPoint = CGPointMake(0.74, 0.5);
  _light.endPoint = CGPointMake(1.2, 1.3);
  _light.colors = @[(__bridge id)White(0.06).CGColor, (__bridge id)White(0).CGColor];
  [self.layer addSublayer:_light];

  _intro = [[NSView alloc] initWithFrame:self.bounds];
  _intro.wantsLayer = YES;
  [self addSubview:_intro];
  _back = [[XNWelcomeNavigationButton alloc] initWithTitle:@"←  Back" style:XNWelcomeButtonLink];
  [_back setFrameOrigin:NSMakePoint(38, NSHeight(frame) - 36 - NSHeight(_back.frame))];
  _back.accessibilityLabel = @"Back";
  _back.target = self;
  _back.action = @selector(back:);
  [_intro addSubview:_back];

  NSFont* heading = [NSFont fontWithName:@"Poppins-SemiBold" size:36] ?:
      [NSFont systemFontOfSize:36 weight:NSFontWeightSemibold];
  NSFont* body = [NSFont systemFontOfSize:16];
  Label(_intro, @"It's your browser,", heading, 1, NSMakeRect(48, 356, 370, 54));
  Label(_intro, @"just yours.", heading, 1, NSMakeRect(48, 313, 370, 54));
  Label(_intro, @"Xenon is built on Helium, so Helium's", body, 0.76, NSMakeRect(49, 284, 370, 23));
  Label(_intro, @"privacy features come baked in. Its services", body, 0.76, NSMakeRect(49, 262, 370, 23));
  Label(_intro, @"only connect once you say so.", body, 0.76, NSMakeRect(49, 240, 370, 23));

  // Search engine: a menu, with Helium's privacy note for the choice below it.
  Label(_intro, @"Search engine", [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], 0.6,
        NSMakeRect(49, 202, 200, 16));
  NSMutableArray* engines = [NSMutableArray array];
  for (NSString* keyword in XNSearchEngineKeywords()) {
    for (const Engine& e : kEngines) {
      if ([e.keyword isEqualToString:keyword]) {
        [engines addObject:@{@"keyword": e.keyword, @"name": e.name, @"category": @(e.category), @"desc": e.desc}];
      }
    }
  }
  _engine = [[XNWelcomeSearchMenu alloc] initWithFrame:NSMakeRect(46, 160, 240, 36) engines:engines
                                     selected:engine ?: @"duckduckgo"];
  _engine.host = self;
  // The descriptions live in the menu itself.
  [_intro addSubview:_engine];

  _continue = [[XNWelcomeNavigationButton alloc] initWithTitle:@"Continue" style:XNWelcomeButtonPrimary];
  // Continue follows the search menu instead of sitting at the pane's foot.
  [_continue setFrameOrigin:NSMakePoint(50, 160 - 26 - NSHeight(_continue.frame))];
  _continue.target = self;
  _continue.action = @selector(next:);
  [_intro addSubview:_continue];

  // Xenon services, Helium's consent page in a scrolling column.
  Label(self, @"Helium-based services", [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold], 1,
        NSMakeRect(kColumn + 2, 440, kColumnWidth, 20));
  NSTextField* subtitle = Wrapping(@"Services are not active until you consent to using them. Changes will be "
                                   @"applied after you go to the next page.",
                                   [NSFont systemFontOfSize:12], 0.62, kColumnWidth - 4);
  [subtitle setFrameOrigin:NSMakePoint(kColumn + 2, 434 - NSHeight(subtitle.frame))];
  [self addSubview:subtitle];

  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:
      NSMakeRect(kColumn, 30, kColumnWidth + 12, NSMinY(subtitle.frame) - 10 - 30)];
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.scrollerStyle = NSScrollerStyleOverlay;
  scroll.autohidesScrollers = YES;
  scroll.automaticallyAdjustsContentInsets = NO;
  scroll.contentInsets = NSEdgeInsetsMake(0, 0, 8, 0);
  [self addSubview:scroll];
  _list = scroll;

  XNWelcomePrivacyList* rows = [[XNWelcomePrivacyList alloc] initWithFrame:NSMakeRect(0, 0, kColumnWidth, 10)];
  _switches = [NSMutableArray array];
  _rows = [NSMutableArray array];
  CGFloat y = 0;
  auto addRow = [&](const Service& service) {
    const CGFloat textWidth = kColumnWidth - 2 * kRowPad - 50;
    NSTextField* title = Wrapping(service.title, [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], 1,
                                  textWidth);
    NSTextField* desc = Wrapping(service.desc, [NSFont systemFontOfSize:11.5], 0.6, textWidth);
    const CGFloat height = kRowPad + NSHeight(title.frame) + 3 + NSHeight(desc.frame) + kRowPad;
    NSView* card = [[NSView alloc] initWithFrame:NSMakeRect(0, y, kColumnWidth, height)];
    card.wantsLayer = YES;
    card.layer.backgroundColor = White(0.055).CGColor;
    card.layer.cornerRadius = 14;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    // Card coordinates are unflipped: lay the text out from the top.
    [title setFrameOrigin:NSMakePoint(kRowPad, height - kRowPad - NSHeight(title.frame))];
    [desc setFrameOrigin:NSMakePoint(kRowPad, NSMinY(title.frame) - 3 - NSHeight(desc.frame))];
    [card addSubview:title];
    [card addSubview:desc];
    NSSwitch* toggle = [[NSSwitch alloc] init];
    toggle.controlSize = NSControlSizeSmall;
    [toggle sizeToFit];
    [toggle setFrameOrigin:NSMakePoint(kColumnWidth - kRowPad - NSWidth(toggle.frame),
                                       NSMaxY(title.frame) - NSHeight(toggle.frame) + 1)];
    NSNumber* saved = services[service.pref];
    toggle.state = !saved || saved.boolValue ? NSControlStateValueOn : NSControlStateValueOff;
    toggle.accessibilityLabel = service.title;
    toggle.identifier = service.pref;
    toggle.target = self;
    toggle.action = @selector(toggled:);
    [card addSubview:toggle];
    [rows addSubview:card];
    y += height + 8;
    return std::make_pair(card, toggle);
  };
  _connection = addRow(kConnection).second;
  y += 6;
  for (const Service& service : kServices) {
    auto [card, toggle] = addRow(service);
    [_switches addObject:toggle];
    [_rows addObject:card];
  }
  NSTextField* instance = Wrapping(@"You can host your own instance of Helium services and use it in Xenon "
                                   @"instead of the pre-hosted server. If you have one, you can set it in "
                                   @"Xenon settings.",
                                   [NSFont systemFontOfSize:11.5], 0.5, kColumnWidth - 2 * kRowPad);
  [instance setFrameOrigin:NSMakePoint(kRowPad, y + 2)];
  [rows addSubview:instance];
  [_rows addObject:instance];
  [rows setFrameSize:NSMakeSize(kColumnWidth, NSMaxY(instance.frame) + 4)];
  scroll.documentView = rows;
  XNWelcomeInstallEdgeFade(scroll, 28);
  [self toggled:_connection];

  _back.nextKeyView = _engine;
  _engine.nextKeyView = _connection;
  NSView* previous = _connection;
  for (NSSwitch* toggle in _switches) {
    previous.nextKeyView = toggle;
    previous = toggle;
  }
  previous.nextKeyView = _continue;
  _continue.nextKeyView = _back;
  self.nextKeyView = _back;
  return self;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (void)back:(id)sender { self.onBack(); }
- (void)next:(id)sender { self.onContinue(); }

- (NSDictionary<NSString*, NSNumber*>*)services {
  NSMutableDictionary* values = [NSMutableDictionary dictionary];
  for (NSSwitch* toggle in [@[_connection] arrayByAddingObjectsFromArray:_switches]) {
    values[toggle.identifier] = @(toggle.state == NSControlStateValueOn);
  }
  return values;
}

- (NSString*)searchEngine { return _engine.selectedKeyword; }

+ (NSArray<NSString*>*)serviceKeys {
  NSMutableArray<NSString*>* keys = [NSMutableArray arrayWithObject:kConnection.pref];
  for (const Service& service : kServices) [keys addObject:service.pref];
  return keys;
}

- (BOOL)closeMenu { return [_engine close]; }

// With the connection off nothing else can connect, as in Helium.
- (void)toggled:(NSSwitch*)sender {
  const BOOL on = _connection.state == NSControlStateValueOn;
  for (NSSwitch* toggle in _switches) toggle.enabled = on;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
    context.duration = 0.18;
    for (NSView* row in self->_rows) row.animator.alphaValue = on ? 1 : 0.42;
  }];
}

- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion {
  _light.opacity = progress;
  _intro.alphaValue = reduceMotion ? progress : xn_water::smooth(0.20, 0.78, progress);
  if (!reduceMotion) [_intro setFrameOrigin:NSMakePoint(0, -10 * (1 - _intro.alphaValue))];
  const CGFloat p = reduceMotion ? progress : xn_water::smooth(0.30, 0.85, progress);
  for (NSView* view in self.subviews) {
    if (view == _intro) continue;
    view.alphaValue = p;
    if (!reduceMotion) view.layer.affineTransform = CGAffineTransformMakeTranslation(12 * (1 - p), -8 * (1 - p));
  }
}

- (void)previewStep:(int)step {
  switch (step) {
    case 0: {
      NSSwitch* bangs = _switches[1];
      bangs.state = NSControlStateValueOff;
      [self toggled:bangs];
      break;
    }
    case 1:
      _engine.selectedKeyword = @"kagi";
      break;
    default: [_continue accessibilityPerformPress]; break;
  }
}
@end
