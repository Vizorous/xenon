// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"

#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"

const CGFloat kXNSettingsPaneWidth = xnsettings::kPaneWidth;

namespace {

// Gives every control under |view| the accessibility data a pane author may
// have skipped: a missing name falls back to the tooltip, a missing help text
// to the tooltip (when it adds something), and decorative images stay out of
// the accessibility tree.
void ApplyAccessibilityDefaults(NSView* view) {
  if ([view isKindOfClass:NSImageView.class]) {
    if (!view.accessibilityLabel.length) {
      view.accessibilityElement = NO;
    }
  } else if ([view isKindOfClass:NSControl.class] && ![view isKindOfClass:NSScroller.class]) {
    NSString* tip = view.toolTip;
    if (!view.accessibilityLabel.length && tip.length) {
      NSButton* b = [view isKindOfClass:NSButton.class] ? (NSButton*)view : nil;
      if (!b || !b.title.length) {
        view.accessibilityLabel = tip;
      }
    }
    if (!view.accessibilityHelp.length && tip.length && ![tip isEqualToString:view.accessibilityLabel]) {
      view.accessibilityHelp = tip;
    }
  }
  for (NSView* sub in view.subviews) {
    ApplyAccessibilityDefaults(sub);
  }
}

}  // namespace

@implementation XNSettingsPaneBase {
  NSString* _identifier;
  NSString* _title;
  NSString* _symbolName;
  NSView* _view;
  NSLayoutConstraint* _widthConstraint;
}

@synthesize model = _model;
@synthesize store = _store;
@synthesize hostWindow = _hostWindow;
@synthesize fixedHeight = _fixedHeight;

- (instancetype)initWithIdentifier:(NSString*)identifier
                             title:(NSString*)title
                        symbolName:(NSString*)symbolName {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _title = [title copy];
    _symbolName = [symbolName copy];
  }
  return self;
}

- (instancetype)init {
  return [self initWithIdentifier:@"" title:@"" symbolName:@"circle"];
}

- (NSString*)identifier { return _identifier; }
- (NSString*)title { return _title; }
- (NSString*)symbolName { return _symbolName; }
- (BOOL)viewLoaded { return _view != nil; }

- (NSView*)buildView {
  return [[NSView alloc] init];
}

- (NSView*)view {
  if (!_view) {
    _view = [self buildView];
    _view.translatesAutoresizingMaskIntoConstraints = NO;
    _view.accessibilityElement = YES;
    _view.accessibilityRole = NSAccessibilityGroupRole;
    _view.accessibilityLabel = [NSString stringWithFormat:@"%@ settings", _title];
    ApplyAccessibilityDefaults(_view);
    _widthConstraint = [_view.widthAnchor constraintEqualToConstant:kXNSettingsPaneWidth];
    _widthConstraint.priority = NSLayoutPriorityDefaultHigh;
    _widthConstraint.active = YES;
  }
  return _view;
}

- (void)invalidate {
  [_view removeFromSuperview];
  _view = nil;
  _widthConstraint = nil;
}

- (void)willShow {
}

- (void)didHide {
}

- (CGFloat)fittingHeight {
  if (_fixedHeight > 0) {
    return _fixedHeight;
  }
  NSView* v = self.view;
  // Measured at the pane width, whatever its superview is doing.
  return ceil(MAX(80, v.fittingSize.height));
}

@end
