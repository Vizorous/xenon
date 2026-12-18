// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_space_icon.h"

#import <CoreText/CoreText.h>
#import <objc/runtime.h>

#include <iterator>

NSString* const XNSymbolIconPrefix = @"sf:";

namespace {
const void* const kShownIconKey = &kShownIconKey;
}  // namespace

BOOL XNIconIsSymbol(NSString* icon) {
  return icon.length > XNSymbolIconPrefix.length &&
         [icon hasPrefix:XNSymbolIconPrefix];
}

NSString* XNIconSymbolName(NSString* icon) {
  return XNIconIsSymbol(icon)
             ? [icon substringFromIndex:XNSymbolIconPrefix.length]
             : nil;
}

NSString* XNIconForSymbolName(NSString* name) {
  return [XNSymbolIconPrefix stringByAppendingString:name];
}

NSString* XNNormalizeIcon(NSString* icon) {
  NSString* t = [icon stringByTrimmingCharactersInSet:
                          NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!t.length) {
    return nil;
  }
  if (XNIconIsSymbol(t)) {
    return t;
  }
  return [t substringWithRange:[t rangeOfComposedCharacterSequenceAtIndex:0]];
}

NSImage* XNIconSymbolImage(NSString* icon, CGFloat pointSize, NSFontWeight weight) {
  NSString* name = XNIconSymbolName(icon);
  if (!name) {
    return nil;
  }
  NSImage* image = [NSImage imageWithSystemSymbolName:name
                             accessibilityDescription:nil];
  if (!image) {
    return nil;
  }
  NSImage* sized = [image imageWithSymbolConfiguration:
                              [NSImageSymbolConfiguration
                                  configurationWithPointSize:pointSize
                                                      weight:weight]];
  [sized setTemplate:YES];
  return sized;
}

NSAttributedString* XNIconAttributedString(NSString* icon, NSFont* font, NSColor* color) {
  NSDictionary* attrs = @{
    NSFontAttributeName : font,
    NSForegroundColorAttributeName : color,
  };
  NSImage* image = XNIconSymbolImage(icon, font.pointSize, NSFontWeightRegular);
  if (!image) {
    // An emoji, or a symbol this macOS does not have (shown as a dot).
    return [[NSAttributedString alloc]
        initWithString:XNIconIsSymbol(icon) ? @"\u25CF" : (icon ?: @"")
            attributes:attrs];
  }
  NSTextAttachment* attachment = [[NSTextAttachment alloc] init];
  attachment.image = image;
  // Centre the glyph on the text's x-height band, as an emoji sits.
  CGSize s = image.size;
  CGFloat y = (font.capHeight - s.height) / 2;
  attachment.bounds = CGRectMake(0, y, s.width, s.height);
  NSMutableAttributedString* out = [[NSAttributedString
      attributedStringWithAttachment:attachment] mutableCopy];
  [out addAttributes:attrs range:NSMakeRange(0, out.length)];
  return out;
}

void XNSetIconLabel(NSTextField* label, NSString* icon) {
  NSString* wanted = icon ?: @"";
  NSString* shown = objc_getAssociatedObject(label, kShownIconKey);
  if ([shown isEqualToString:wanted]) {
    return;
  }
  objc_setAssociatedObject(label, kShownIconKey, [wanted copy],
                           OBJC_ASSOCIATION_COPY_NONATOMIC);
  if (XNIconIsSymbol(wanted)) {
    label.attributedStringValue = XNIconAttributedString(
        wanted, label.font ?: [NSFont systemFontOfSize:13],
        label.textColor ?: NSColor.labelColor);
  } else {
    label.stringValue = wanted;
  }
}

void XNSetMenuItemIcon(NSMenuItem* item, NSString* icon, NSString* name) {
  if (XNIconIsSymbol(icon)) {
    item.title = name;
    item.image = XNIconSymbolImage(icon, 13, NSFontWeightRegular);
  } else {
    item.title = icon.length ? [NSString stringWithFormat:@"%@  %@", icon, name]
                             : name;
    item.image = nil;
  }
}

#pragma mark - Catalog

namespace {

struct EmojiRow {
  const char* group;
  const char* emoji;
  const char* name;
  const char* keywords;
  const char* variants;  // tone variants joined by '\n'
};

const EmojiRow kEmojiRows[] = {
#include "chrome/browser/ui/cocoa/xenon/xn_emoji_data.inc"
};

struct SymbolCategoryRow {
  const char* key;
  const char* label;
  const char* symbol;
};

struct SymbolRow {
  const char* name;
  uint32_t mask;
  const char* keywords;
};

const SymbolCategoryRow kSymbolCategoryRows[] = {
#define XN_SYMBOL_CATEGORIES
#include "chrome/browser/ui/cocoa/xenon/xn_symbol_data.inc"
#undef XN_SYMBOL_CATEGORIES
};

const SymbolRow kSymbolRows[] = {
#define XN_SYMBOL_ENTRIES
#include "chrome/browser/ui/cocoa/xenon/xn_symbol_data.inc"
#undef XN_SYMBOL_ENTRIES
};

NSString* S(const char* s) {
  return [NSString stringWithUTF8String:s];
}

// True when this macOS draws |emoji| as one Apple Color Emoji glyph (a newer
// Unicode sequence it does not know falls apart into several glyphs).
BOOL CanDrawEmoji(NSString* emoji) {
  static CTFontRef font = CTFontCreateWithName(CFSTR("Apple Color Emoji"), 20, nullptr);
  NSAttributedString* a = [[NSAttributedString alloc]
      initWithString:emoji
          attributes:@{(__bridge NSString*)kCTFontAttributeName : (__bridge id)font}];
  CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)a);
  BOOL ok = NO;
  CFArrayRef runs = CTLineGetGlyphRuns(line);
  if (CFArrayGetCount(runs) == 1) {
    CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, 0);
    NSDictionary* attrs = (__bridge NSDictionary*)CTRunGetAttributes(run);
    CTFontRef rf = (__bridge CTFontRef)attrs[(__bridge NSString*)kCTFontAttributeName];
    ok = CTRunGetGlyphCount(run) == 1 && rf &&
         [CFBridgingRelease(CTFontCopyPostScriptName(rf)) hasPrefix:@"AppleColorEmoji"];
  }
  CFRelease(line);
  return ok;
}

// Names of the SF Symbols this macOS ships (CoreGlyphs' own index, the one
// gen_symbol_data.py reads), or nil if it cannot be read. Checking a name here
// costs a dictionary lookup; asking NSImage for each symbol loaded and cached
// every glyph: ~0.8 s and ~550 MB of browser memory that was never given back.
NSDictionary* AvailableSymbolNames() {
  NSURL* url = [NSURL fileURLWithPath:@"/System/Library/CoreServices/CoreGlyphs.bundle/"
                                      @"Contents/Resources/name_availability.plist"];
  NSDictionary* plist = [NSDictionary dictionaryWithContentsOfURL:url];
  NSDictionary* names = [plist isKindOfClass:NSDictionary.class] ? plist[@"symbols"] : nil;
  return [names isKindOfClass:NSDictionary.class] && names.count ? names : nil;
}

NSString* const kRecentsKey = @"XenonRecentIcons";
constexpr NSUInteger kMaxRecents = 24;

}  // namespace

@implementation XNIconEntry {
  NSString* _search;  // lowercased name + keywords
}
- (instancetype)initWithIcon:(NSString*)icon
                        name:(NSString*)name
                       group:(NSString*)group
                    keywords:(NSString*)keywords
                    variants:(NSArray<NSString*>*)variants
                        mask:(uint32_t)mask {
  if ((self = [super init])) {
    _icon = [icon copy];
    _name = [name copy];
    _group = [group copy];
    _variants = [variants copy];
    _categoryMask = mask;
    _search = [[NSString stringWithFormat:@"%@ %@", name, keywords] lowercaseString];
  }
  return self;
}
- (NSString*)searchText {
  return _search;
}
@end

@interface XNIconEntry (Private)
- (NSString*)searchText;
@end

@implementation XNIconCatalog

+ (NSArray<XNIconEntry*>*)emoji {
  static NSArray<XNIconEntry*>* all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray* out = [NSMutableArray arrayWithCapacity:std::size(kEmojiRows)];
    for (const EmojiRow& r : kEmojiRows) {
      NSString* e = S(r.emoji);
      if (!CanDrawEmoji(e)) {
        continue;
      }
      NSMutableArray<NSString*>* vs = [NSMutableArray array];
      if (r.variants[0]) {
        for (NSString* v in [S(r.variants) componentsSeparatedByString:@"\n"]) {
          if (CanDrawEmoji(v)) {
            [vs addObject:v];
          }
        }
      }
      [out addObject:[[XNIconEntry alloc] initWithIcon:e
                                                  name:S(r.name)
                                                 group:S(r.group)
                                              keywords:S(r.keywords)
                                              variants:vs
                                                  mask:0]];
    }
    all = out;
  });
  return all;
}

+ (NSArray<XNIconEntry*>*)symbols {
  static NSArray<XNIconEntry*>* all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray* out = [NSMutableArray arrayWithCapacity:std::size(kSymbolRows)];
    NSArray<NSString*>* cats = [self symbolCategories];
    NSDictionary* available = AvailableSymbolNames();
    for (const SymbolRow& r : kSymbolRows) {
      NSString* n = S(r.name);
      if (available ? !available[n]
                    : ![NSImage imageWithSystemSymbolName:n accessibilityDescription:nil]) {
        continue;  // newer than this macOS
      }
      NSString* group = @"";
      for (NSUInteger i = 0; i < cats.count; ++i) {
        if (r.mask & (1u << i)) {
          group = cats[i];
          break;
        }
      }
      // Search by the readable name too ("cup.and.saucer" -> "cup and saucer").
      NSString* spoken = [n stringByReplacingOccurrencesOfString:@"." withString:@" "];
      [out addObject:[[XNIconEntry alloc] initWithIcon:XNIconForSymbolName(n)
                                                  name:spoken
                                                 group:group
                                              keywords:S(r.keywords)
                                              variants:@[]
                                                  mask:r.mask]];
    }
    all = out;
  });
  return all;
}

+ (NSArray<NSString*>*)emojiGroups {
  static NSArray<NSString*>* g;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray* out = [NSMutableArray array];
    for (const EmojiRow& r : kEmojiRows) {
      NSString* name = S(r.group);
      if (![out containsObject:name]) {
        [out addObject:name];
      }
    }
    g = out;
  });
  return g;
}

+ (NSArray<NSString*>*)symbolCategories {
  static NSArray<NSString*>* g;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray* out = [NSMutableArray array];
    for (const SymbolCategoryRow& r : kSymbolCategoryRows) {
      [out addObject:S(r.label)];
    }
    g = out;
  });
  return g;
}

+ (NSArray<NSString*>*)symbolCategorySymbols {
  static NSArray<NSString*>* g;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray* out = [NSMutableArray array];
    for (const SymbolCategoryRow& r : kSymbolCategoryRows) {
      [out addObject:S(r.symbol)];
    }
    g = out;
  });
  return g;
}

+ (NSArray<XNIconEntry*>*)search:(NSString*)query in:(NSArray<XNIconEntry*>*)pool {
  NSString* q = [[query stringByTrimmingCharactersInSet:
                            NSCharacterSet.whitespaceAndNewlineCharacterSet]
      lowercaseString];
  if (!q.length) {
    return pool;
  }
  NSArray<NSString*>* words = [q componentsSeparatedByCharactersInSet:
                                     NSCharacterSet.whitespaceCharacterSet];
  NSMutableArray<XNIconEntry*>* nameHits = [NSMutableArray array];
  NSMutableArray<XNIconEntry*>* otherHits = [NSMutableArray array];
  for (XNIconEntry* e in pool) {
    NSString* text = [e searchText];
    BOOL all = YES, inName = YES;
    NSString* lname = e.name.lowercaseString;
    for (NSString* w in words) {
      if (!w.length) {
        continue;
      }
      if ([text rangeOfString:w].location == NSNotFound) {
        all = NO;
        break;
      }
      if ([lname rangeOfString:w].location == NSNotFound) {
        inName = NO;
      }
    }
    if (all) {
      [(inName ? nameHits : otherHits) addObject:e];
    }
  }
  [nameHits addObjectsFromArray:otherHits];
  return nameHits;
}

// Emoji and symbols are indexed apart: an emoji lookup (the picker's Recents
// on open) must not build the symbol catalog, whose availability check costs
// ~0.5-0.8 s (one NSImage per SF Symbol) and made the picker slow to open.
// (Now a name lookup in CoreGlyphs' index, a few ms; the split stays.)
+ (XNIconEntry*)entryForIcon:(NSString*)icon {
  NSString* n = XNNormalizeIcon(icon);
  if (!n) {
    return nil;
  }
  if (XNIconIsSymbol(n)) {
    static NSDictionary<NSString*, XNIconEntry*>* symbolIndex;
    static dispatch_once_t symbolOnce;
    dispatch_once(&symbolOnce, ^{
      NSMutableDictionary* d = [NSMutableDictionary dictionary];
      for (XNIconEntry* e in [self symbols]) {
        d[e.icon] = e;
      }
      symbolIndex = d;
    });
    return symbolIndex[n];
  }
  static NSDictionary<NSString*, XNIconEntry*>* emojiIndex;
  static dispatch_once_t emojiOnce;
  dispatch_once(&emojiOnce, ^{
    NSMutableDictionary* d = [NSMutableDictionary dictionary];
    for (XNIconEntry* e in [self emoji]) {
      d[e.icon] = e;
      // A skin-toned variant is its own icon (a recent can be one).
      for (NSString* v in e.variants) {
        d[v] = [[XNIconEntry alloc] initWithIcon:v
                                            name:e.name
                                           group:e.group
                                        keywords:@""
                                        variants:@[]
                                            mask:0];
      }
    }
    emojiIndex = d;
  });
  return emojiIndex[n];
}

+ (void)prewarm {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      @autoreleasepool {
        [self entryForIcon:@"\U0001F600"];
        [self entryForIcon:XNIconForSymbolName(@"star")];
      }
    });
  });
}

+ (NSArray<NSString*>*)recents {
  NSArray* r = [NSUserDefaults.standardUserDefaults arrayForKey:kRecentsKey];
  return [r isKindOfClass:NSArray.class] ? r : @[];
}

+ (void)noteRecent:(NSString*)icon {
  NSString* n = XNNormalizeIcon(icon);
  if (!n) {
    return;
  }
  NSMutableArray* r = [[self recents] mutableCopy];
  [r removeObject:n];
  [r insertObject:n atIndex:0];
  while (r.count > kMaxRecents) {
    [r removeLastObject];
  }
  [NSUserDefaults.standardUserDefaults setObject:r forKey:kRecentsKey];
}

+ (void)clearRecents {
  [NSUserDefaults.standardUserDefaults removeObjectForKey:kRecentsKey];
}

@end
