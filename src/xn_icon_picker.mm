// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_icon_picker.h"

#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

const NSInteger XNIconCategoryRecents = -2;
const NSInteger XNIconCategoryAll = -1;

namespace {

constexpr CGFloat kPickerWidth = 360, kPickerHeight = 400;
constexpr CGFloat kPad = 10, kCell = 38;
NSUserInterfaceItemIdentifier const kCellId = @"xn.icon.cell";

NSArray<NSString*>* SuggestedEmoji() {
  return @[
    @"🚀", @"🎨", @"📚", @"🎧", @"🌱", @"🧪", @"🎮", @"☕️", @"✈️", @"🔥", @"💼", @"🏠",
    @"💡", @"🎬", @"🎵", @"📷", @"🛒", @"💻", @"📝", @"🧠", @"⚡️", @"🌍", @"🌙", @"☀️",
    @"⭐️", @"❤️", @"🍕", @"🍎", @"🐱", @"🐶", @"🦊", @"🐼", @"🏀", @"⚽️", @"🎯", @"🧩",
    @"🔧", @"🧭", @"📈", @"💰", @"🎓", @"🏔️", @"🌊", @"🌸", @"🎁", @"🔒", @"🧳", @"🛠️",
  ];
}

NSArray<NSString*>* SuggestedSymbols() {
  NSMutableArray* out = [NSMutableArray array];
  for (NSString* n in @[
         @"house.fill", @"star.fill", @"heart.fill", @"briefcase.fill", @"book.fill",
         @"laptopcomputer", @"gamecontroller.fill", @"music.note", @"camera.fill",
         @"cart.fill", @"graduationcap.fill", @"leaf.fill", @"flame.fill", @"bolt.fill",
         @"globe", @"moon.fill", @"sun.max.fill", @"paintpalette.fill", @"hammer.fill",
         @"flask.fill", @"airplane", @"cup.and.saucer.fill", @"film", @"newspaper.fill",
         @"folder.fill", @"bookmark.fill", @"person.fill", @"bell.fill", @"lock.fill",
         @"chart.line.uptrend.xyaxis", @"banknote.fill", @"brain.head.profile",
       ]) {
    [out addObject:XNIconForSymbolName(n)];
  }
  return out;
}

// SF Symbol standing for an emoji group in the strip.
NSString* GroupSymbol(NSString* group) {
  static NSDictionary* map = @{
    @"Smileys & Emotion" : @"face.smiling",
    @"People & Body" : @"hand.wave",
    @"Animals & Nature" : @"pawprint",
    @"Food & Drink" : @"fork.knife",
    @"Travel & Places" : @"car",
    @"Activities" : @"sportscourt",
    @"Objects" : @"lightbulb",
    @"Symbols" : @"heart",
    @"Flags" : @"flag",
  };
  return map[group] ?: @"circle";
}

NSImage* StripImage(NSString* symbol, NSString* label) {
  NSImage* i = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
                   ?: [NSImage imageWithSystemSymbolName:@"circle"
                                accessibilityDescription:label];
  return [i imageWithSymbolConfiguration:
                [NSImageSymbolConfiguration configurationWithPointSize:14
                                                                weight:NSFontWeightRegular]];
}

}  // namespace

#pragma mark - Cell

@interface XNIconCellView : NSView
@property(nonatomic, copy) NSString* icon;
@property(nonatomic) BOOL highlighted;  // selected or the current icon
@property(nonatomic, copy, nullable) void (^onContext)(NSEvent* event);
@property(nonatomic, copy, nullable) void (^onHover)(BOOL inside);
@end

@implementation XNIconCellView {
  BOOL _hover;
  NSTrackingArea* _tracking;
}

- (BOOL)isFlipped {
  return YES;
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_tracking) {
    [self removeTrackingArea:_tracking];
  }
  _tracking = [[NSTrackingArea alloc]
      initWithRect:self.bounds
           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways |
                   NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent*)e {
  _hover = YES;
  self.needsDisplay = YES;
  if (_onHover) {
    _onHover(YES);
  }
}

- (void)mouseExited:(NSEvent*)e {
  _hover = NO;
  self.needsDisplay = YES;
  if (_onHover) {
    _onHover(NO);
  }
}

- (void)rightMouseDown:(NSEvent*)e {
  if (_onContext) {
    _onContext(e);
  } else {
    [super rightMouseDown:e];
  }
}

- (void)setIcon:(NSString*)icon {
  _icon = [icon copy];
  self.accessibilityLabel = icon;
  self.needsDisplay = YES;
}

- (void)setHighlighted:(BOOL)h {
  _highlighted = h;
  self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
  NSRect r = NSInsetRect(self.bounds, 2, 2);
  if (_highlighted || _hover) {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
      [(_highlighted ? [XNTheme.accent colorWithAlphaComponent:0.35]
                     : [NSColor.labelColor colorWithAlphaComponent:0.10]) setFill];
      [[NSBezierPath bezierPathWithRoundedRect:r xRadius:8 yRadius:8] fill];
    }];
  }
  if (!_icon.length) {
    return;
  }
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    if (XNIconIsSymbol(_icon)) {
      NSImage* img = XNIconSymbolImage(_icon, 18, NSFontWeightRegular);
      if (!img) {
        return;
      }
      NSSize s = img.size;
      NSColor* color = NSColor.labelColor;
      NSImage* tinted = [NSImage
           imageWithSize:s
                 flipped:NO
          drawingHandler:^BOOL(NSRect rect) {
            [img drawInRect:rect];
            [color set];
            NSRectFillUsingOperation(rect, NSCompositingOperationSourceIn);
            return YES;
          }];
      [tinted drawInRect:NSMakeRect(NSMidX(r) - s.width / 2, NSMidY(r) - s.height / 2,
                                    s.width, s.height)
                fromRect:NSZeroRect
               operation:NSCompositingOperationSourceOver
                fraction:1
          respectFlipped:YES
                   hints:nil];
    } else {
      NSDictionary* attrs = @{NSFontAttributeName : [NSFont systemFontOfSize:24]};
      NSSize s = [_icon sizeWithAttributes:attrs];
      [_icon drawAtPoint:NSMakePoint(NSMidX(r) - s.width / 2, NSMidY(r) - s.height / 2)
          withAttributes:attrs];
    }
  }];
}

@end

@interface XNIconCellItem : NSCollectionViewItem
@property(nonatomic, readonly) XNIconCellView* cell;
@end

@implementation XNIconCellItem
- (void)loadView {
  self.view = [[XNIconCellView alloc] initWithFrame:NSMakeRect(0, 0, kCell, kCell)];
}
- (XNIconCellView*)cell {
  return (XNIconCellView*)self.view;
}
- (void)setSelected:(BOOL)selected {
  [super setSelected:selected];
  self.cell.highlighted = selected;
}
@end

#pragma mark - Picker

@implementation XNIconPickerView {
  NSSegmentedControl* _modeControl;
  NSSearchField* _search;
  NSScrollView* _strip;
  NSView* _stripDoc;
  NSArray<NSButton*>* _categoryButtons;
  NSScrollView* _scroll;
  NSCollectionView* _collection;
  NSTextField* _footer;
  NSArray<XNIconEntry*>* _entries;
  NSString* _query;
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:NSMakeRect(0, 0, kPickerWidth, kPickerHeight)];
  if (!self) {
    return nil;
  }
  [XNIconCatalog prewarm];
  _query = @"";
  _category = XNIconCategoryRecents;
  self.accessibilityLabel = @"Icon picker";

  CGFloat top = kPickerHeight - kPad;
  _modeControl = [NSSegmentedControl
      segmentedControlWithLabels:@[ @"Emoji", @"Symbols" ]
                    trackingMode:NSSegmentSwitchTrackingSelectOne
                          target:self
                          action:@selector(modeChanged:)];
  _modeControl.selectedSegment = 0;
  _modeControl.frame = NSMakeRect(kPad, top - 24, 150, 24);
  _modeControl.accessibilityLabel = @"Icon kind";
  [self addSubview:_modeControl];

  _search = [[NSSearchField alloc]
      initWithFrame:NSMakeRect(kPad + 150 + 8, top - 24,
                               kPickerWidth - 2 * kPad - 158, 24)];
  _search.placeholderString = @"Search";
  _search.delegate = self;
  _search.accessibilityLabel = @"Search icons";
  [self addSubview:_search];

  _strip = [[NSScrollView alloc]
      initWithFrame:NSMakeRect(0, top - 24 - 6 - 30, kPickerWidth, 30)];
  _strip.hasHorizontalScroller = NO;
  _strip.hasVerticalScroller = NO;
  _strip.drawsBackground = NO;
  _strip.horizontalScrollElasticity = NSScrollElasticityAllowed;
  _strip.verticalScrollElasticity = NSScrollElasticityNone;
  _stripDoc = [[NSView alloc] initWithFrame:_strip.bounds];
  _strip.documentView = _stripDoc;
  [self addSubview:_strip];

  NSCollectionViewFlowLayout* layout = [[NSCollectionViewFlowLayout alloc] init];
  layout.itemSize = NSMakeSize(kCell, kCell);
  layout.minimumInteritemSpacing = 0;
  layout.minimumLineSpacing = 0;
  layout.sectionInset = NSEdgeInsetsMake(2, 6, 2, 6);
  _collection = [[NSCollectionView alloc] initWithFrame:NSZeroRect];
  _collection.collectionViewLayout = layout;
  _collection.dataSource = self;
  _collection.delegate = self;
  _collection.selectable = YES;
  _collection.allowsMultipleSelection = NO;
  _collection.backgroundColors = @[ NSColor.clearColor ];
  [_collection registerClass:XNIconCellItem.class forItemWithIdentifier:kCellId];
  CGFloat gridTop = NSMinY(_strip.frame) - 2;
  _scroll = [[NSScrollView alloc]
      initWithFrame:NSMakeRect(0, 30, kPickerWidth, gridTop - 30)];
  _scroll.hasVerticalScroller = YES;
  _scroll.autohidesScrollers = YES;
  _scroll.drawsBackground = NO;
  _scroll.documentView = _collection;
  [self addSubview:_scroll];

  _footer = [NSTextField labelWithString:@""];
  _footer.frame = NSMakeRect(kPad, 6, kPickerWidth - 2 * kPad, 18);
  _footer.font = [NSFont systemFontOfSize:12];
  _footer.textColor = NSColor.secondaryLabelColor;
  _footer.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:_footer];

  [self rebuildStrip];
  [self reload];
  return self;
}

- (NSSearchField*)searchField { return _search; }
- (NSSegmentedControl*)modeControl { return _modeControl; }
- (NSCollectionView*)collectionView { return _collection; }
- (NSArray<NSButton*>*)categoryButtons { return _categoryButtons; }
- (NSArray<XNIconEntry*>*)entries { return _entries; }
- (NSString*)query { return _query; }

- (void)setQuery:(NSString*)query {
  _query = [query copy] ?: @"";
  if (![_search.stringValue isEqualToString:_query]) {
    _search.stringValue = _query;
  }
  [self reload];
}

- (void)setMode:(XNIconPickerMode)mode {
  if (_mode == mode && _categoryButtons) {
    return;
  }
  _mode = mode;
  _modeControl.selectedSegment = mode;
  _category = XNIconCategoryRecents;
  [self rebuildStrip];
  [self reload];
}

- (void)setCategory:(NSInteger)category {
  _category = category;
  [self updateStripSelection];
  [self reload];
  [_scroll.contentView scrollToPoint:NSZeroPoint];
  [_scroll reflectScrolledClipView:_scroll.contentView];
}

- (void)setCurrentIcon:(NSString*)icon {
  _currentIcon = [icon copy];
  [_collection reloadData];
}

#pragma mark Strip

- (void)rebuildStrip {
  for (NSView* v in [_stripDoc.subviews copy]) {
    [v removeFromSuperview];
  }
  NSMutableArray<NSButton*>* buttons = [NSMutableArray array];
  NSMutableArray<NSNumber*>* tags = [NSMutableArray array];
  NSMutableArray<NSString*>* labels = [NSMutableArray array];
  NSMutableArray<NSString*>* symbols = [NSMutableArray array];
  [tags addObject:@(XNIconCategoryRecents)];
  [labels addObject:@"Recents & suggestions"];
  [symbols addObject:@"clock"];
  [tags addObject:@(XNIconCategoryAll)];
  [labels addObject:@"All"];
  [symbols addObject:@"square.grid.2x2"];
  if (_mode == XNIconPickerModeEmoji) {
    NSArray<NSString*>* groups = XNIconCatalog.emojiGroups;
    for (NSUInteger i = 0; i < groups.count; ++i) {
      [tags addObject:@(i)];
      [labels addObject:groups[i]];
      [symbols addObject:GroupSymbol(groups[i])];
    }
  } else {
    NSArray<NSString*>* cats = XNIconCatalog.symbolCategories;
    for (NSUInteger i = 0; i < cats.count; ++i) {
      [tags addObject:@(i)];
      [labels addObject:cats[i]];
      [symbols addObject:XNIconCatalog.symbolCategorySymbols[i]];
    }
  }
  constexpr CGFloat kStripCell = 30;
  CGFloat x = kPad - 2;
  for (NSUInteger i = 0; i < tags.count; ++i) {
    NSButton* b = [NSButton buttonWithImage:StripImage(symbols[i], labels[i])
                                     target:self
                                     action:@selector(stripClicked:)];
    b.bordered = NO;
    b.imagePosition = NSImageOnly;
    b.tag = tags[i].integerValue;
    b.toolTip = labels[i];
    b.accessibilityLabel = labels[i];
    b.frame = NSMakeRect(x, 0, kStripCell, kStripCell);
    b.wantsLayer = YES;
    b.layer.cornerRadius = 7;
    b.contentTintColor = NSColor.secondaryLabelColor;
    [_stripDoc addSubview:b];
    [buttons addObject:b];
    x += kStripCell;
  }
  _stripDoc.frame = NSMakeRect(0, 0, MAX(x + kPad, kPickerWidth), kStripCell);
  _categoryButtons = buttons;
  [self updateStripSelection];
  [_strip.contentView scrollToPoint:NSZeroPoint];
}

- (void)updateStripSelection {
  for (NSButton* b in _categoryButtons) {
    BOOL on = b.tag == _category;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
      b.layer.backgroundColor =
          on ? [NSColor.labelColor colorWithAlphaComponent:0.14].CGColor : nil;
    }];
    b.contentTintColor = on ? NSColor.labelColor : NSColor.secondaryLabelColor;
  }
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self updateStripSelection];
  [_collection reloadData];
}

- (void)stripClicked:(NSButton*)sender {
  _search.stringValue = @"";
  _query = @"";
  self.category = sender.tag;
}

- (void)modeChanged:(NSSegmentedControl*)sender {
  self.mode = (XNIconPickerMode)sender.selectedSegment;
}

#pragma mark Data

- (NSArray<XNIconEntry*>*)pool {
  return _mode == XNIconPickerModeEmoji ? XNIconCatalog.emoji : XNIconCatalog.symbols;
}

- (NSArray<XNIconEntry*>*)entriesForCurrentCategory {
  NSArray<XNIconEntry*>* pool = [self pool];
  if (_category == XNIconCategoryAll) {
    return pool;
  }
  if (_category == XNIconCategoryRecents) {
    NSMutableArray<XNIconEntry*>* out = [NSMutableArray array];
    NSMutableSet* seen = [NSMutableSet set];
    BOOL emoji = _mode == XNIconPickerModeEmoji;
    NSArray<NSString*>* icons =
        [XNIconCatalog.recents arrayByAddingObjectsFromArray:
                                   emoji ? SuggestedEmoji() : SuggestedSymbols()];
    for (NSString* icon in icons) {
      if (XNIconIsSymbol(icon) == emoji || [seen containsObject:icon]) {
        continue;
      }
      XNIconEntry* e = [XNIconCatalog entryForIcon:icon];
      if (e) {
        [seen addObject:icon];
        [out addObject:e];
      }
    }
    return out;
  }
  NSMutableArray<XNIconEntry*>* out = [NSMutableArray array];
  if (_mode == XNIconPickerModeEmoji) {
    NSArray<NSString*>* groups = XNIconCatalog.emojiGroups;
    if ((NSUInteger)_category < groups.count) {
      for (XNIconEntry* e in pool) {
        if ([e.group isEqualToString:groups[_category]]) {
          [out addObject:e];
        }
      }
    }
  } else {
    uint32_t bit = 1u << _category;
    for (XNIconEntry* e in pool) {
      if (e.categoryMask & bit) {
        [out addObject:e];
      }
    }
  }
  return out;
}

- (void)reload {
  if (_query.length) {
    _entries = [XNIconCatalog search:_query in:[self pool]];
  } else {
    _entries = [self entriesForCurrentCategory];
  }
  [_collection reloadData];
  [_scroll.contentView scrollToPoint:NSZeroPoint];
  [_scroll reflectScrolledClipView:_scroll.contentView];
  _footer.stringValue = _entries.count ? @"" : @"No results";
}

- (void)controlTextDidChange:(NSNotification*)n {
  _query = _search.stringValue ?: @"";
  [self reload];
}

- (void)searchFieldDidEndSearching:(NSSearchField*)sender {
  _query = @"";
  [self reload];
}

#pragma mark Collection view

- (NSInteger)collectionView:(NSCollectionView*)cv
     numberOfItemsInSection:(NSInteger)section {
  return (NSInteger)_entries.count;
}

- (NSCollectionViewItem*)collectionView:(NSCollectionView*)cv
    itemForRepresentedObjectAtIndexPath:(NSIndexPath*)path {
  XNIconCellItem* item = [cv makeItemWithIdentifier:kCellId forIndexPath:path];
  XNIconEntry* e = _entries[path.item];
  XNIconCellView* cell = item.cell;
  cell.icon = e.icon;
  cell.toolTip = e.name;
  cell.accessibilityLabel = e.name;
  cell.highlighted = [e.icon isEqualToString:_currentIcon ?: @""];
  __weak XNIconPickerView* weakSelf = self;
  __weak XNIconCellView* weakCell = cell;
  NSInteger index = path.item;
  cell.onHover = ^(BOOL inside) {
    XNIconPickerView* s = weakSelf;
    if (s && index < (NSInteger)s->_entries.count) {
      s->_footer.stringValue = inside ? s->_entries[index].name
                                      : (s->_entries.count ? @"" : @"No results");
    }
  };
  cell.onContext = ^(NSEvent* event) {
    XNIconPickerView* s = weakSelf;
    XNIconCellView* c = weakCell;
    NSMenu* m = [s variantsMenuForEntryAtIndex:index];
    if (m && c) {
      [NSMenu popUpContextMenu:m withEvent:event forView:c];
    }
  };
  return item;
}

- (void)collectionView:(NSCollectionView*)cv
    didSelectItemsAtIndexPaths:(NSSet<NSIndexPath*>*)paths {
  NSIndexPath* p = paths.anyObject;
  if (p) {
    [cv deselectItemsAtIndexPaths:paths];
    [self pickEntryAtIndex:p.item];
  }
}

- (void)pickEntryAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_entries.count) {
    return;
  }
  [self pickIcon:_entries[index].icon];
}

- (void)pickIcon:(NSString*)icon {
  [XNIconCatalog noteRecent:icon];
  if (_onPick) {
    _onPick(icon);
  }
}

- (NSMenu*)variantsMenuForEntryAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_entries.count) {
    return nil;
  }
  XNIconEntry* e = _entries[index];
  if (!e.variants.count) {
    return nil;
  }
  NSMenu* menu = [[NSMenu alloc] initWithTitle:e.name];
  for (NSString* icon in [@[ e.icon ] arrayByAddingObjectsFromArray:e.variants]) {
    NSMenuItem* mi = [[NSMenuItem alloc] initWithTitle:icon
                                                action:@selector(variantChosen:)
                                         keyEquivalent:@""];
    mi.target = self;
    mi.representedObject = icon;
    mi.attributedTitle = [[NSAttributedString alloc]
        initWithString:icon
            attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:22]}];
    [menu addItem:mi];
  }
  return menu;
}

- (void)variantChosen:(NSMenuItem*)item {
  [self pickIcon:item.representedObject];
}

@end
