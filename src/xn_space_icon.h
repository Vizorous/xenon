// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// A Space's (or profile's) icon is one persisted string: an emoji ("🚀") or
// an SF Symbol written "sf:<symbol name>" ("sf:house.fill"). No schema change:
// the same prefs fields hold both. These helpers show either one wherever an
// icon appears (labels, menus, the picker button) and normalize what a picker
// hands back.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ICON_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ICON_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString* const XNSymbolIconPrefix;  // @"sf:"

BOOL XNIconIsSymbol(NSString* _Nullable icon);
// "sf:house.fill" -> "house.fill"; nil for an emoji.
NSString* _Nullable XNIconSymbolName(NSString* _Nullable icon);
NSString* XNIconForSymbolName(NSString* name);

// A symbol icon keeps its whole name; anything else keeps only its first
// composed character sequence (one emoji, ZWJ and flag sequences included).
// nil/blank gives nil.
NSString* _Nullable XNNormalizeIcon(NSString* _Nullable icon);

// The symbol as a template image (nil when the name is unknown here).
NSImage* _Nullable XNIconSymbolImage(NSString* _Nullable icon,
                                     CGFloat pointSize,
                                     NSFontWeight weight);

// |icon| drawn in |font| and |color| (an emoji as text, a symbol as an inline
// template image that takes |color|).
NSAttributedString* XNIconAttributedString(NSString* _Nullable icon,
                                           NSFont* font,
                                           NSColor* color);

// Shows |icon| in |label| with the label's own font and text colour. A no-op
// when it already shows that icon, so row updates can call it every time.
void XNSetIconLabel(NSTextField* label, NSString* _Nullable icon);

// A menu item titled |name|; an emoji icon is prefixed to the title, a symbol
// is the item's image.
void XNSetMenuItemIcon(NSMenuItem* item, NSString* _Nullable icon, NSString* name);


#pragma mark - Catalog (everything the picker offers)

// One emoji or SF Symbol the picker can offer.
@interface XNIconEntry : NSObject
// The persisted string: the emoji itself, or "sf:<name>".
@property(nonatomic, readonly, copy) NSString* icon;
// "grinning face" / "cup and saucer".
@property(nonatomic, readonly, copy) NSString* name;
// Emoji group ("Food & Drink") or the symbol's first category label.
@property(nonatomic, readonly, copy) NSString* group;
// Skin-tone variants of an emoji (empty for the rest).
@property(nonatomic, readonly, copy) NSArray<NSString*>* variants;
// Bit i set: member of XNIconCatalog.symbolCategories[i] (symbols only).
@property(nonatomic, readonly) uint32_t categoryMask;
@end

@interface XNIconCatalog : NSObject
// Every emoji / symbol this macOS can draw (the generated tables may be ahead
// of the OS; rows it cannot draw are dropped). Built once, then cached.
@property(class, nonatomic, readonly) NSArray<XNIconEntry*>* emoji;
@property(class, nonatomic, readonly) NSArray<XNIconEntry*>* symbols;
// Emoji groups in display order, and symbol category labels (mask bit order).
@property(class, nonatomic, readonly) NSArray<NSString*>* emojiGroups;
@property(class, nonatomic, readonly) NSArray<NSString*>* symbolCategories;
@property(class, nonatomic, readonly) NSArray<NSString*>* symbolCategorySymbols;

// Entries of |pool| matching every word of |query| (name and keywords,
// case-insensitive); name matches first. An empty query returns |pool|.
+ (NSArray<XNIconEntry*>*)search:(NSString* _Nullable)query
                              in:(NSArray<XNIconEntry*>*)pool;
// The entry for a persisted icon string, or nil.
+ (XNIconEntry* _Nullable)entryForIcon:(NSString* _Nullable)icon;
// Builds the emoji and symbol catalogs on a background queue (once), so the
// picker opens without the ~0.5 s symbol availability scan on the main thread.
+ (void)prewarm;

// Most recently picked icons first (persisted in user defaults).
@property(class, nonatomic, readonly) NSArray<NSString*>* recents;
+ (void)noteRecent:(NSString*)icon;
+ (void)clearRecents;
@end

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SPACE_ICON_H_
