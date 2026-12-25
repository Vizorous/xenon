// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// First-launch welcome (xn_welcome.h): the shared button primitives, the
// welcome's resources, and the "Choose your favorite apps" page.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_APPS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_APPS_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// The welcome's bundled resources live in a Welcome/ folder of the app's
// resources (Chromium: the framework's; standalone: the app's).
// |folder| is a subfolder of Welcome/ (nil: Welcome/ itself). Nil if missing.
NSString* _Nullable XNWelcomeResourcePath(NSString* name, NSString* type, NSString* _Nullable folder);
// Registers the bundled Poppins faces for this process (once).
void XNWelcomeRegisterFonts(void);

// The hit target stays still while the glass and artwork animate.
@interface XNWelcomeAction : NSView
@property(nonatomic) BOOL enabled;
@property(nonatomic, readonly) BOOL trackingPress;
@property(nonatomic) BOOL pointerInside;
@property(nonatomic) BOOL defaultAction;
@property(nonatomic, weak, nullable) id target;
@property(nonatomic, nullable) SEL action;
// Pointer inside or keyboard focus. Subclasses redraw in -refresh.
@property(nonatomic, readonly) BOOL hovered;
- (void)refresh;
@end

typedef NS_ENUM(NSInteger, XNWelcomeButtonStyle) {
  XNWelcomeButtonStart,
  XNWelcomeButtonPrimary,
  XNWelcomeButtonLink,
};

@interface XNWelcomeNavigationButton : XNWelcomeAction
- (instancetype)initWithTitle:(NSString*)title style:(XNWelcomeButtonStyle)style;
- (void)pulseGlass;
- (void)setTitle:(NSString*)title;
- (BOOL)containsPoint:(NSPoint)point;
@end

@interface XNWelcomeAppPicker : NSView
@property(nonatomic, copy) void (^onBack)(void);
// A nil selection means "Skip for now". Identifiers are in pin order, at most
// kXNMaxFavorites.
@property(nonatomic, copy) void (^onFinish)(NSArray<NSString*>* _Nullable identifiers);
- (instancetype)initWithFrame:(NSRect)frame pinnedApps:(nullable NSArray<NSString*>*)pinned;
- (void)setReveal:(double)progress reduceMotion:(BOOL)reduceMotion;
- (void)previewSelection;
// The site an app identifier stands for (nil: unknown identifier).
+ (nullable NSString*)URLForApp:(NSString*)identifier;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_WELCOME_APPS_H_
