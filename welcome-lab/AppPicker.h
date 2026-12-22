#pragma once

#import <AppKit/AppKit.h>

// The hit target stays still while the glass and artwork animate.
@interface WelcomeAction : NSView
@property(nonatomic) BOOL enabled;
@property(nonatomic, readonly) BOOL trackingPress;
@property(nonatomic) BOOL pointerInside;
@property(nonatomic) BOOL defaultAction;
@property(nonatomic, weak) id target;
@property(nonatomic) SEL action;
// Pointer inside or keyboard focus. Subclasses redraw in -refresh.
@property(nonatomic, readonly) BOOL hovered;
- (void)refresh;
@end

typedef NS_ENUM(NSInteger, WelcomeButtonStyle) {
  WelcomeButtonStart,
  WelcomeButtonPrimary,
  WelcomeButtonLink,
};

@interface WelcomeNavigationButton : WelcomeAction
- (instancetype)initWithTitle:(NSString*)title style:(WelcomeButtonStyle)style;
- (void)pulseGlass;
- (void)setTitle:(NSString*)title;
- (BOOL)containsPoint:(NSPoint)point;
@end

@interface AppPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
// A nil selection means "Skip for now". Identifiers are in pin order.
@property(nonatomic, copy) void (^onFinish)(NSArray<NSString*>* identifiers);
- (instancetype)initWithFrame:(NSRect)frame pinnedApps:(NSArray<NSString*>*)pinned;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
- (void)previewSelection;
@end
