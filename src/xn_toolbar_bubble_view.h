// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// The toolbar bubble: a single Liquid Glass capsule (NSGlassEffectView)
// floating over the web contents. It holds back / forward / reload, the
// omnibox, extension actions, share and downloads. The app menu lives behind the
// sidebar's settings button.
// Figma nodes 3:33 (light) / 3:58 (dark).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_TOOLBAR_BUBBLE_VIEW_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_TOOLBAR_BUBBLE_VIEW_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@protocol XNBrowserModelProtocol;

extern const CGFloat kXNToolbarHeight;     // 44
extern const CGFloat kXNToolbarMaxWidth;   // 860

// The pill-shaped location bar inside the bubble (Figma 3:34).
@interface XNOmniboxView : NSView
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
- (void)reload;
- (void)beginEditing;
// When set, clicking the URL pill calls this instead of editing inline.
@property(nonatomic, copy, nullable) void (^onOpenRequest)(void);
@property(nonatomic, readonly, getter=isEditing) BOOL editing;
// The star button, used to anchor bubbles (bookmark / save password).
@property(nonatomic, readonly) NSView* starButton;
// Toggles the active tab's pinned state; sits right next to the star.
@property(nonatomic, readonly) NSView* pinButton;
@end

@interface XNToolbarBubbleView : NSView
- (instancetype)initWithModel:(id<XNBrowserModelProtocol>)model;
@property(nonatomic, readonly) XNOmniboxView* omnibox;
- (void)reload;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_TOOLBAR_BUBBLE_VIEW_H_
