// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Dialog bubbles and the native controls gallery.
//  - XNSavePasswordBubbleView: Figma 1:206 "Dialog bubble (NSGlassEffectView)"
//  - XNControlsGalleryWindowController: Figma 1:2 "Native controls (AppKit)"

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

NS_ASSUME_NONNULL_BEGIN

// Generic glass dialog bubble: 340pt wide, r=20, 20pt padding, 14pt gap.
@interface XNDialogBubbleView : NSView
- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views;
- (instancetype)initWithArrangedViews:(NSArray<NSView*>*)views
                                width:(CGFloat)width;
@property(nonatomic, readonly) NSStackView* stack;
// Short horizontal shake, used to reject invalid input.
- (void)shake;
@end

@interface XNSavePasswordBubbleView : XNDialogBubbleView
- (instancetype)initWithUsername:(NSString*)username
                        password:(NSString*)password;
// Called with YES when saved, NO when cancelled.
@property(nonatomic, copy, nullable) void (^onFinish)(BOOL saved);
@property(nonatomic, readonly) NSView* initialFirstResponder;
@end

// Transparent overlay that hosts a bubble anchored to a view and dismisses
// on outside click or Escape.
@interface XNBubbleOverlayView : NSView
- (instancetype)initWithBubble:(NSView*)bubble;
@property(nonatomic, readonly) NSView* bubble;
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
// Positions the bubble so its top-right sits under |anchorRect| (in the
// overlay's coordinate space).
- (void)anchorBelowRect:(NSRect)anchorRect;
@end

// Rounded, translucent single-line field (no opaque dark fill): a faint
// label-colour wash with a hairline border that turns accent when editing.
@interface XNGlassTextField : NSTextField
@property(nonatomic, readonly) BOOL focused;
@end

// Emoji choice button: shows the current emoji; a click opens an NSPopover
// grid of emoji. There is no free-text entry.
@interface XNEmojiPickerButton : NSButton
+ (NSArray<NSString*>*)emojiChoices;
@property(nonatomic, copy) NSString* emoji;
// Called after the user picks an emoji.
@property(nonatomic, copy, nullable) void (^onChange)(NSString* emoji);
@property(nonatomic, readonly, nullable) NSPopover* pickerPopover;
// One button per choice, in |emojiChoices| order (builds the grid lazily).
@property(nonatomic, readonly) NSArray<NSButton*>* pickerButtons;
- (void)showPicker;
// What a click on a grid button does: set |emoji|, close, notify.
- (void)selectEmoji:(NSString*)emoji;
@end

// Accessory view of the "New Space" alert: a 220pt name field and a compact
// emoji field, laid out with plain frames (a stack view without a width
// constraint collapsed the name field to ~20pt). Factored out of the modal so
// tests can check the layout and the result mapping.
@interface XNNewSpaceForm : NSView
- (instancetype)initWithDefaultEmoji:(NSString*)defaultEmoji
                   placeholderName:(NSString*)placeholder;
@property(nonatomic, readonly) NSTextField* nameField;
@property(nonatomic, readonly) XNEmojiPickerButton* emojiButton;
// Typed name, or the placeholder when empty.
@property(nonatomic, readonly) NSString* resolvedName;
// The emoji chosen in the picker (the default until one is picked).
@property(nonatomic, readonly) NSString* resolvedEmoji;
// Installs the form as |alert|'s accessory view, makes the name field the
// initial first responder and lays the alert out.
- (void)installInAlert:(NSAlert*)alert;
// Shared profiles: adds a "Profile" popup under the name row (every profile,
// then "New Profile"), |selected| chosen (nil or unknown: the first profile;
// no profiles: no popup), and a note on what sharing means. Call before
// -installInAlert:.
- (void)setProfileChoices:(NSArray<XNProfileInfo*>*)profiles
                 selected:(nullable NSString*)selected;
@property(nonatomic, readonly, nullable) NSPopUpButton* profilePopup;
@property(nonatomic, readonly, nullable) NSTextField* profileNote;
// The chosen profile's id; nil = a new profile (also without a popup).
@property(nonatomic, readonly, nullable) NSString* resolvedProfileID;
@end

// Colour disc: white in the centre, saturated hues around it (angle = hue),
// darker toward the rim. Up to 3 draggable pucks, one active.
@interface XNColorDiscView : NSView
// Maps a point of the unit disc (-1...1 each axis, +y up) to a colour, and back.
+ (NSColor*)colorForUnitPoint:(NSPoint)p;
+ (NSPoint)unitPointForColor:(NSColor*)color;
@property(nonatomic, copy) NSArray<NSColor*>* points;  // 1...3
@property(nonatomic) NSInteger activeIndex;
// Called on every change from the user (drag or programmatic hook).
@property(nonatomic, copy, nullable) void (^onChange)(void);
// Moves the active puck to |p| on the unit disc (clamped) and notifies.
- (void)moveActivePuckToUnitPoint:(NSPoint)p;
// Colour of the cached bitmap at |p| on the unit disc, for tests.
- (NSColor*)renderedColorAtUnitPoint:(NSPoint)p;
// Centre of puck |index| in the view's coordinates.
- (NSPoint)centerOfPuckAtIndex:(NSInteger)index;
@end

// Content of the Customize Space popover: name, emoji, colour disc with up to
// 3 gradient points, pattern (style) grid, Shuffle and intensity. Background
// edits are reported live through |onBackgroundChanged|.
@interface XNCustomizeSpacePanel : NSView
- (instancetype)initWithSpace:(XNSpace*)space;
// |profileText| (nil: no row): a read-only "Profile" row at the bottom, the
// Space's profile and who shares it, with |profileNote| under it (a Space
// never changes profile: its cookies and logins belong to the profile).
- (instancetype)initWithSpace:(XNSpace*)space
                  profileText:(nullable NSString*)profileText
                  profileNote:(nullable NSString*)profileNote;
@property(nonatomic, readonly, nullable) NSTextField* profileLabel;
@property(nonatomic, readonly, nullable) NSTextField* profileNoteLabel;
@property(nonatomic, readonly) NSTextField* nameField;
@property(nonatomic, readonly) XNEmojiPickerButton* emojiButton;
@property(nonatomic, readonly) XNColorDiscView* disc;
@property(nonatomic, readonly) NSArray<NSButton*>* pointButtons;  // Per point.
@property(nonatomic, readonly) NSButton* addPointButton;
@property(nonatomic, readonly) NSButton* removePointButton;
@property(nonatomic, readonly) NSArray<NSButton*>* patternButtons;  // 14.
// New seed for the generated pattern (disabled for "none").
@property(nonatomic, readonly) NSButton* shuffleButton;
@property(nonatomic, readonly) NSSlider* intensitySlider;
@property(nonatomic, readonly) NSString* resolvedEmoji;
// Current background choice. Empty points until a colour is first touched.
@property(nonatomic, readonly) NSArray<NSColor*>* points;
@property(nonatomic, readonly) NSString* patternID;
@property(nonatomic, readonly) CGFloat patternOpacity;
// The pattern seed: the Space's, a new one after Shuffle, and a new one when
// a legacy (seed 0) Space picks another style.
@property(nonatomic, readonly) uint32_t seed;
@property(nonatomic, copy, nullable) void (^onBackgroundChanged)(
    NSArray<NSColor*>* points, NSString* patternID, CGFloat opacity, uint32_t seed);
// "Glass" slider (0...1, Clear to Regular) and "Blur" slider (0...1, panel
// backdrop blur); both reported live through |onLookChanged|.
@property(nonatomic, readonly) NSSlider* glassSlider;
@property(nonatomic, readonly) CGFloat glassLevel;
@property(nonatomic, readonly) NSSlider* blurSlider;
@property(nonatomic, readonly) CGFloat panelBlur;
@property(nonatomic, copy, nullable) void (^onLookChanged)(CGFloat glassLevel,
                                                           CGFloat panelBlur);
// Esc / Return in the name field: close the popover (edits are kept).
@property(nonatomic, copy, nullable) void (^onDismiss)(void);
- (void)selectPatternAtIndex:(NSInteger)index;
- (void)shuffle;
- (void)addPoint;
- (void)removeActivePoint;
@end

@interface XNControlsGalleryWindowController : NSWindowController
+ (instancetype)sharedController;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_DIALOGS_H_
