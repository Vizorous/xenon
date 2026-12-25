// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// The body of the icon popover, in the manner of the macOS emoji picker: a
// search field, an Emoji | Symbols switch, a strip of categories, and a
// scrolling grid that only builds the cells on screen (about 1,900 emoji and
// 4,900 SF Symbols). Right-click an emoji for its skin tones.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_ICON_PICKER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_ICON_PICKER_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, XNIconPickerMode) {
  XNIconPickerModeEmoji = 0,
  XNIconPickerModeSymbols = 1,
};

// Category strip selection besides the real categories (index >= 0).
extern const NSInteger XNIconCategoryRecents;  // -2
extern const NSInteger XNIconCategoryAll;      // -1

@interface XNIconPickerView : NSView <NSCollectionViewDataSource,
                                      NSCollectionViewDelegate,
                                      NSSearchFieldDelegate>
// Called with the persisted icon string when the user picks one.
@property(nonatomic, copy, nullable) void (^onPick)(NSString* icon);
// The icon currently in use (drawn highlighted when visible).
@property(nonatomic, copy, nullable) NSString* currentIcon;
@property(nonatomic) XNIconPickerMode mode;
@property(nonatomic) NSInteger category;
@property(nonatomic, copy) NSString* query;
// What the grid shows now, in order.
@property(nonatomic, readonly) NSArray<XNIconEntry*>* entries;
@property(nonatomic, readonly) NSSearchField* searchField;
@property(nonatomic, readonly) NSSegmentedControl* modeControl;
@property(nonatomic, readonly) NSCollectionView* collectionView;
// One button per category in the strip for the current mode (Recents and All
// first).
@property(nonatomic, readonly) NSArray<NSButton*>* categoryButtons;
// Picks |entries[index]| (what a click does).
- (void)pickEntryAtIndex:(NSInteger)index;
// The skin-tone menu a right-click on |entries[index]| would show (nil when
// the emoji has none).
- (nullable NSMenu*)variantsMenuForEntryAtIndex:(NSInteger)index;
// Re-reads the data (after recents change or the mode switches).
- (void)reload;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_ICON_PICKER_H_
