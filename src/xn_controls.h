// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Native AppKit atoms. Each factory maps 1:1 to a views::CreateX() factory
// (see the Figma "Native controls (AppKit)" frame) so that, once connected,
// Chromium's views layer can hand out these NSViews directly.
//
//   Button/Primary    -> XNCreatePrimaryButton   (CreateMdTextButton kProminent)
//   Button/Secondary  -> XNCreateSecondaryButton (MdTextButton kTonal)
//   Button/Text       -> XNCreateTextButton      (MdTextButton kText)
//   Checkbox          -> XNCreateCheckbox        (CreateCheckbox)
//   Radio             -> XNCreateRadioButton     (CreateRadioButton)
//   Toggle            -> XNCreateToggle          (CreateToggleButton)
//   TextField/*       -> XNCreateTextfield       (CreateTextfield)
//   PopUpButton       -> XNCreateCombobox        (CreateCombobox)
//   Slider            -> XNCreateSlider          (CreateSlider)
//   ProgressBar       -> XNCreateProgressBar     (CreateProgressBar)
//   Spinner           -> XNCreateThrobber        (CreateThrobber)
//   Separator         -> XNCreateSeparator       (CreateSeparator)

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_CONTROLS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_CONTROLS_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_views.h"

NS_ASSUME_NONNULL_BEGIN

// NSButton bezelStyle=Glass, tintProminence=Primary (blue pill).
NSButton* XNCreatePrimaryButton(NSString* title,
                                id _Nullable target,
                                SEL _Nullable action);
// NSButton bezelStyle=Glass, tintProminence=Automatic (clear glass pill).
NSButton* XNCreateSecondaryButton(NSString* title,
                                  id _Nullable target,
                                  SEL _Nullable action);
// Borderless accent-colored button.
NSButton* XNCreateTextButton(NSString* title,
                             id _Nullable target,
                             SEL _Nullable action);
NSButton* XNCreateCheckbox(NSString* title,
                           BOOL checked,
                           id _Nullable target,
                           SEL _Nullable action);
NSButton* XNCreateRadioButton(NSString* title,
                              BOOL selected,
                              id _Nullable target,
                              SEL _Nullable action);
NSSwitch* XNCreateToggle(BOOL on, id _Nullable target, SEL _Nullable action);
NSPopUpButton* XNCreateCombobox(NSArray<NSString*>* items,
                                NSInteger selectedIndex);
// Every 0...1 slider defaults to, and has a detent (no tick mark: the native
// Liquid Glass slider is kept) at, 0.75: dragging within XNSliderSnapRange of
// it snaps to it.
constexpr double XNSliderDefaultValue = 0.75;
constexpr double XNSliderSnapRange = 0.03;
// |value| snapped to the detent when within XNSliderSnapRange of it.
double XNSliderSnappedValue(double value);
NSSlider* XNCreateSlider(double value);  // 0...1, detent at 0.75
// Tints the filled track of a slider from XNCreateSlider through the native
// trackFillColor (the knob stays the system's glass knob); nil: the system look.
void XNSetSliderTint(NSSlider* slider, NSColor* _Nullable tint);
NSColor* _Nullable XNSliderTint(NSSlider* slider);
NSProgressIndicator* XNCreateProgressBar(double fraction);  // 0...1
NSProgressIndicator* XNCreateThrobber(void);
NSBox* XNCreateSeparator(void);

NSStackView* XNHStack(NSArray<NSView*>* views, CGFloat spacing);
NSStackView* XNVStack(NSArray<NSView*>* views, CGFloat spacing);

@class XNTextFieldView;

@protocol XNTextFieldViewDelegate <NSObject>
@optional
- (void)textFieldViewDidChange:(XNTextFieldView*)view;
- (void)textFieldViewDidSubmit:(XNTextFieldView*)view;
@end

// NSTextField hosted in a rounded 30pt well. Invalid state draws the
// systemRed 2px ring from the design (NativeControlMac::SetInvalid).
@interface XNTextFieldView : XNBoxView
- (instancetype)initWithPlaceholder:(NSString*)placeholder secure:(BOOL)secure;
@property(nonatomic, readonly) NSTextField* textField;
@property(nonatomic, copy) NSString* stringValue;
@property(nonatomic, getter=isInvalid) BOOL invalid;
@property(nonatomic, weak, nullable) id<XNTextFieldViewDelegate> delegate;
@end

XNTextFieldView* XNCreateTextfield(NSString* placeholder, BOOL secure);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_CONTROLS_H_
