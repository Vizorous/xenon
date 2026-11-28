// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_settings_pane.h"

#import "chrome/browser/ui/cocoa/xenon/xn_settings_support.h"

const CGFloat kXNSettingsPaneWidth = xnsettings::kPaneWidth;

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

- (CGFloat)fittingHeight {
  if (_fixedHeight > 0) {
    return _fixedHeight;
  }
  NSView* v = self.view;
  // Measured at the pane width, whatever its superview is doing.
  return ceil(MAX(80, v.fittingSize.height));
}

@end
