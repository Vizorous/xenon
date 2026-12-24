// Copyright 2026 The Xenon Authors
// Portions adapted from Cra's Importers, ChromiumImporter, FirefoxImporter,
// ZenImporter and SafariImporter (https://github.com/crabrowser/cra).
// See CRA_LICENSE for the MIT license.

#import "xn_import_reader.h"

#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>

#include <CommonCrypto/CommonCrypto.h>
#include <CommonCrypto/CommonDigest.h>
#include <compression.h>
#include <sqlite3.h>

#include <limits.h>
#include <stdlib.h>

#include <algorithm>
#include <map>
#include <set>

@implementation XNImportSpace
@synthesize name = _name;
@synthesize sourceProfile = _sourceProfile;
@synthesize icon = _icon;
@synthesize colors = _colors;
@synthesize folders = _folders;
@synthesize favorites = _favorites;
@synthesize pins = _pins;
@synthesize tabs = _tabs;
@synthesize archive = _archive;
@synthesize rules = _rules;
@synthesize history = _history;
@synthesize extensions = _extensions;
@synthesize cookies = _cookies;
@synthesize skipped = _skipped;
@synthesize searchKeyword = _searchKeyword;
@synthesize searchName = _searchName;
- (instancetype)init {
  if ((self = [super init])) {
    _folders = [NSMutableArray array];
    _favorites = [NSMutableArray array];
    _pins = [NSMutableArray array];
    _tabs = [NSMutableArray array];
    _archive = [NSMutableArray array];
    _rules = [NSMutableArray array];
    _history = [NSMutableArray array];
    _extensions = [NSMutableArray array];
    _cookies = [NSMutableArray array];
    _colors = @[];
    _icon = @"";
  }
  return self;
}
@end

namespace {
constexpr NSUInteger kMaxBytes = 64 << 20;

NSDictionary* Dict(id v) {
  return [v isKindOfClass:NSDictionary.class] ? v : nil;
}
NSArray* List(id v) {
  return [v isKindOfClass:NSArray.class] ? v : nil;
}
NSString* Str(id v) {
  return [v isKindOfClass:NSString.class] && [v length] ? v : nil;
}
NSNumber* Num(id v) {
  return [v isKindOfClass:NSNumber.class] ? v : nil;
}
NSString* Path(NSString* root, NSString* name) {
  return [root stringByAppendingPathComponent:name];
}

id Field(id obj, NSString* path) {
  for (NSString* key in [path componentsSeparatedByString:@"."])
    obj = Dict(obj)[key];
  return obj;
}

NSData* Read(NSString* file) {
  NSDictionary* attrs = [NSFileManager.defaultManager attributesOfItemAtPath:file error:nil];
  if (![attrs.fileType isEqual:NSFileTypeRegular] || attrs.fileSize > kMaxBytes)
    return nil;
  NSData* data = [NSData dataWithContentsOfFile:file];
  return data.length <= kMaxBytes ? data : nil;
}

uint32_t Word(const void* bytes) {
  uint32_t value;
  memcpy(&value, bytes, sizeof(value));
  return value;
}

NSDictionary* JSON(NSString* file) {
  NSData* data = Read(file);
  if (data.length >= 12 && !memcmp(data.bytes, "mozLz40\0", 8)) {
    const uint8_t* bytes = static_cast<const uint8_t*>(data.bytes);
    NSUInteger size = Word(bytes + 8);
    if (!size || size > kMaxBytes)
      return nil;
    NSMutableData* output = [NSMutableData dataWithLength:size];
    if (compression_decode_buffer(static_cast<uint8_t*>(output.mutableBytes), size, bytes + 12,
                                  data.length - 12, nullptr, COMPRESSION_LZ4_RAW) != size)
      return nil;
    data = output;
  }
  return data ? Dict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]) : nil;
}

XNImportSpace* Space(NSString* name) {
  XNImportSpace* space = [XNImportSpace new];
  space.name = Str(name) ?: @"Space";
  return space;
}

NSString* Folder(XNImportSpace* space, id name, NSString* parent) {
  NSString* key = NSUUID.UUID.UUIDString;
  [space.folders addObject:@{@"id" : key, @"name" : Str(name) ?: @"Folder", @"parent" : parent ?: @""}];
  return key;
}

NSMutableDictionary* Page(XNImportSpace* space,
                          NSMutableArray* rows,
                          id url,
                          id title,
                          NSString* folder = nil) {
  NSURL* u = Str(url) ? [NSURL URLWithString:url] : nil;
  if (!u.host.length || u.user || u.password ||
      ![@[ @"http", @"https" ] containsObject:u.scheme.lowercaseString]) {
    ++space.skipped;
    return nil;
  }
  NSMutableDictionary* page =
      [@{@"url" : u.absoluteString, @"title" : Str(title) ?: u.host, @"parent" : folder ?: @""} mutableCopy];
  [rows addObject:page];
  return page;
}

// Arc encodes ordered maps as alternating keys and values.
NSDictionary* Pairs(id value, NSMutableArray* order = nil) {
  if (Dict(value)) {
    [order addObjectsFromArray:[Dict(value).allKeys sortedArrayUsingSelector:@selector(compare:)]];
    return value;
  }
  NSArray* pairs = List(value);
  NSMutableDictionary* result = [NSMutableDictionary dictionary];
  for (NSUInteger i = 1; i < pairs.count; i += 2) {
    NSString* key = Str(pairs[i - 1]);
    if (!key)
      continue;
    if (!result[key])
      [order addObject:key];
    result[key] = pairs[i];
  }
  return result;
}

void ArcTree(XNImportSpace* space,
             NSDictionary* items,
             NSDictionary* node,
             NSMutableArray* rows,
             NSString* parent,
             NSMutableSet* seen,
             int depth) {
  if (depth > 64) {
    ++space.skipped;
    return;
  }
  for (id key in List(node[@"childrenIds"])) {
    if (!Str(key) || [seen containsObject:key]) {
      ++space.skipped;
      continue;
    }
    [seen addObject:key];
    NSDictionary* item = Dict(items[key]);
    NSDictionary* data = Dict(item[@"data"]);
    NSDictionary* tab = Dict(data[@"tab"]);
    if (tab) {
      Page(space, rows, tab[@"savedURL"], Str(item[@"title"]) ?: tab[@"savedTitle"], parent);
    } else if (data[@"list"] || data[@"splitView"] || data[@"tabGroup"]) {
      NSString* folder = parent;
      if (data[@"list"] && rows == space.pins)
        folder = Folder(space, item[@"title"], parent);
      ArcTree(space, items, item, rows, folder, seen, depth + 1);
    } else {
      ++space.skipped;
    }
  }
}

void ArcLook(XNImportSpace* space, NSDictionary* info) {
  NSDictionary* icon = Dict(info[@"iconType"]);
  NSString* emoji = Str(icon[@"emoji_v2"]);
  uint32_t scalar = Num(icon[@"emoji"]).unsignedIntValue;
  if (!emoji && scalar && scalar <= 0x10ffff)
    emoji = [[NSString alloc] initWithBytes:&scalar length:4 encoding:NSUTF32LittleEndianStringEncoding];
  NSString* arc = Str(icon[@"icon"]);
  NSDictionary* symbols = @{
    @"flash" : @"bolt.fill",
    @"notifications" : @"bell.fill",
    @"planet" : @"globe",
    @"bulb" : @"lightbulb.fill",
    @"apps" : @"square.grid.2x2.fill",
    @"people" : @"person.2.fill",
    @"sunny" : @"sun.max.fill",
    @"paw" : @"pawprint.fill",
    @"mail" : @"envelope.fill",
    @"musicalNote" : @"music.note",
    @"construction" : @"wrench.and.screwdriver.fill"
  };
  NSString* symbol = Str(icon[@"symbol"]) ?: symbols[arc ?: @""] ?: arc;
  space.icon = emoji ?: (symbol ? [@"sf:" stringByAppendingString:symbol] : @"");
  NSDictionary* bg = Dict(Field(info, @"windowTheme.background"));
  id variant = Field(bg, @"appearanceBased.light") ?: Field(bg, @"appearanceBased.dark") ?: Field(bg, @"single._0");
  id color = Field(variant, @"style.color._0");
  id solid =
      Field(color, @"blendedSingleColor._0.color") ?: Field(info, @"windowTheme.primaryColorPalette.midTone");
  NSArray* colors = List(Field(color, @"blendedGradient._0.baseColors"));
  if (!colors.count && solid)
    colors = @[ solid ];
  NSMutableArray* result = [NSMutableArray array];
  for (id c in colors) {
    if (!Num(Dict(c)[@"red"]))
      continue;
    auto channel = ^int(NSString* key) {
      return lround(std::clamp(Num(Dict(c)[key]).doubleValue, 0., 1.) * 255);
    };
    [result addObject:[NSString stringWithFormat:@"#%02X%02X%02X", channel(@"red"), channel(@"green"),
                                                 channel(@"blue")]];
    if (result.count == 3)
      break;
  }
  space.colors = result;
}

XNImportSpace* Destination(id value, NSDictionary* spaces) {
  if (Str(value))
    return spaces[value];
  for (id child in List(value) ?: Dict(value).allValues) {
    XNImportSpace* match = Destination(child, spaces);
    if (match)
      return match;
  }
  return nil;
}

NSArray* Arc(NSString* root) {
  NSDictionary* sidebar = JSON(Path(root, @"StorableSidebar.json"));
  NSDictionary* main = nil;
  NSDictionary* items = nil;
  for (id container in List(Field(sidebar, @"sidebar.containers"))) {
    if (!Dict(container)[@"spaces"])
      continue;
    NSDictionary* candidate = Pairs(Dict(container)[@"items"]);
    if (!main || candidate.count > items.count) {
      main = container;
      items = candidate;
    }
  }
  NSMutableArray* order = [NSMutableArray array];
  NSDictionary* records = Pairs(main[@"spaces"], order);
  NSMutableDictionary<NSString*, XNImportSpace*>* spaces = [NSMutableDictionary dictionary];
  NSMutableArray* favorites = [NSMutableArray array];
  for (id item in items.allValues)
    if (Field(item, @"data.itemContainer.containerType.topApps"))
      [favorites addObject:item];
  for (NSString* key in order) {
    NSDictionary* record = Dict(records[key]);
    if (!record)
      continue;
    XNImportSpace* space = Space(record[@"title"]);
    spaces[key] = space;
    NSString* profile = Str(Field(record, @"profile.custom._0.directoryBasename"));
    if (Num(Field(record, @"profile.default")).boolValue || !record[@"profile"])
      space.sourceProfile = @"Default";
    else if ([profile hasPrefix:@"Profile "] && [profile isEqual:profile.lastPathComponent])
      space.sourceProfile = profile;
    ArcLook(space, Dict(record[@"customInfo"]));
    NSMutableSet* seen = [NSMutableSet set];
    for (NSDictionary* fav in favorites) {
      id owner = Field(fav, @"data.itemContainer.containerType.topApps._0");
      if ([owner isEqual:record[@"profile"]] || (!owner && !record[@"profile"]))
        ArcTree(space, items, fav, space.favorites, nil, seen, 0);
    }
    NSDictionary* ids = Pairs(record[@"containerIDs"]);
    for (NSString* section in @[ @"pinned", @"unpinned" ]) {
      if (!Str(ids[section]))
        continue;
      ArcTree(space, items, Dict(items[ids[section]]), [section isEqual:@"pinned"] ? space.pins : space.tabs,
              nil, seen, 0);
    }
  }
  for (id entry in List(JSON(Path(root, @"StorableArchiveItems.json"))[@"items"])) {
    XNImportSpace* space = spaces[Str(Field(entry, @"source.space._0")) ?: @""];
    if (!space && spaces.count == 1)
      space = spaces.allValues.firstObject;
    if (!space)
      continue;
    NSDictionary* item = Dict(Dict(entry)[@"sidebarItem"]);
    NSDictionary* tab = Dict(Field(item, @"data.tab"));
    Page(space, space.archive, tab[@"savedURL"], Str(item[@"title"]) ?: tab[@"savedTitle"])[@"date"] =
        [NSDate dateWithTimeIntervalSinceReferenceDate:Num(Dict(entry)[@"archivedAt"]).doubleValue];
  }
  for (id rule in List(JSON(Path(root, @"StorableLinkRouting.json"))[@"rules"])) {
    XNImportSpace* space = Destination(Field(rule, @"destination.space"), spaces);
    NSArray* parts = List(Dict(rule)[@"sourceComponents"]);
    NSDictionary* match = Dict(Field(parts.firstObject, @"componentType.urlMatch"));
    if (space && parts.count == 1 && Str(match[@"_1"]))
      [space.rules addObject:@{@"pattern" : match[@"_1"], @"exact" : @(Field(match, @"_0.matches") != nil)}];
  }
  NSMutableArray* result = [NSMutableArray array];
  for (NSString* key in order) {
    XNImportSpace* space = spaces[key];
    if (!space)
      continue;
    [space.archive sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO] ]];
    [result addObject:space];
  }
  return result;
}

void Bookmarks(XNImportSpace* space, id value, NSString* parent, int depth) {
  NSDictionary* node = Dict(value);
  if (depth > 64) {
    ++space.skipped;
    return;
  }
  if (List(node[@"children"]).count) {
    NSString* folder = depth ? Folder(space, node[@"name"], parent) : nil;
    for (id child in List(node[@"children"]))
      Bookmarks(space, child, folder, depth + 1);
  } else if (node[@"url"]) {
    Page(space, space.pins, node[@"url"], node[@"name"], parent);
  }
}

// Chromium SNSS v1/v3. Take the selected navigation only. No page state,
// form data or back-forward list is copied to the new profile.
void Session(XNImportSpace* space, NSString* root) {
  NSString* dir = Path(root, @"Sessions");
  NSArray* files = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]
      sortedArrayUsingSelector:@selector(compare:)];
  NSString* file = Path(root, @"Current Session");
  for (NSString* name in files)
    if ([name hasPrefix:@"Session_"])
      file = Path(dir, name);
  NSData* data = Read(file);
  if (!data)
    return;
  const uint8_t* b = static_cast<const uint8_t*>(data.bytes);
  if (data.length < 8 || memcmp(b, "SNSS", 4) || (Word(b + 4) != 1 && Word(b + 4) != 3)) {
    ++space.skipped;
    return;
  }
  struct Tab {
    uint32_t window = 0, index = 0, selected = UINT32_MAX;
    bool pinned = false;
    std::map<uint32_t, NSDictionary * __strong> nav;
  };
  std::map<uint32_t, Tab> tabs;
  std::set<uint32_t> closed, windows;
  for (NSUInteger pos = 8; pos + 3 <= data.length;) {
    NSUInteger size = b[pos] + 256u * b[pos + 1];
    if (!size || pos + 2 + size > data.length)
      break;
    int command = b[pos + 2];
    const uint8_t* p = b + pos + 3;
    pos += 2 + size;
    NSUInteger n = size - 1;
    if (n < 4)
      continue;
    uint32_t first = Word(p);
    if (command == 16)
      closed.insert(first);
    if (command == 17)
      windows.insert(first);
    if (command == 12 && n >= 5)
      tabs[first].pinned = p[4];
    if (n < 8)
      continue;
    uint32_t second = Word(p + 4);
    if (command == 0)
      tabs[second].window = first;
    if (command == 2)
      tabs[first].index = second;
    if (command == 7)
      tabs[first].selected = second;
    if (command != 6 || n < 16)
      continue;
    NSUInteger length = Word(p + 12);
    if (length > n - 16)
      continue;
    NSString* url = [[NSString alloc] initWithBytes:p + 16 length:length encoding:NSUTF8StringEncoding];
    NSUInteger offset = 16 + ((length + 3) & ~NSUInteger(3));
    NSString* title = nil;
    if (offset + 4 <= n && Word(p + offset) <= (n - offset - 4) / 2)
      title = [[NSString alloc] initWithBytes:p + offset + 4
                                       length:2 * Word(p + offset)
                                     encoding:NSUTF16LittleEndianStringEncoding];
    tabs[second].nav[Word(p + 8)] = @{@"url" : url ?: @"", @"title" : title ?: @""};
  }
  std::multimap<std::pair<uint32_t, uint32_t>, uint32_t> order;
  for (auto& [key, tab] : tabs)
    if (!closed.count(key) && !windows.count(tab.window) && !tab.nav.empty())
      order.emplace(std::make_pair(tab.window, tab.index), key);
  for (auto& entry : order) {
    Tab& tab = tabs[entry.second];
    NSDictionary* nav = tab.nav.count(tab.selected) ? tab.nav[tab.selected] : tab.nav.rbegin()->second;
    Page(space, tab.pinned ? space.pins : space.tabs, nav[@"url"], nav[@"title"]);
  }
}

void Query(NSString* file, const char* sql, void (^row)(sqlite3_stmt*)) {
  sqlite3* db = nullptr;
  if (sqlite3_open_v2(file.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW,
                      nullptr) == SQLITE_OK) {
    sqlite3_db_config(db, SQLITE_DBCONFIG_TRUSTED_SCHEMA, 0, nullptr);
    sqlite3_stmt* stmt = nullptr;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, nullptr) == SQLITE_OK)
      while (sqlite3_step(stmt) == SQLITE_ROW)
        row(stmt);
    sqlite3_finalize(stmt);
  }
  sqlite3_close(db);
}

NSString* Column(sqlite3_stmt* stmt, int index) {
  const unsigned char* str = sqlite3_column_text(stmt, index);
  return str ? [NSString stringWithUTF8String:reinterpret_cast<const char*>(str)] : nil;
}

void History(XNImportSpace* space, NSString* root, bool firefox) {
  Query(Path(root, firefox ? @"places.sqlite" : @"History"),
        firefox ? "SELECT url,title,visit_count,last_visit_date FROM moz_places WHERE last_visit_date>0"
                : "SELECT url,title,visit_count,last_visit_time FROM urls WHERE last_visit_time>0",
        ^(sqlite3_stmt* stmt) {
          @autoreleasepool {
            NSMutableDictionary* page = Page(space, space.history, Column(stmt, 0), Column(stmt, 1));
            page[@"count"] = @(sqlite3_column_int(stmt, 2));
            double seconds = sqlite3_column_double(stmt, 3) / 1e6 - (firefox ? 0 : 11644473600.);
            page[@"date"] = [NSDate dateWithTimeIntervalSince1970:seconds];
          }
        });
}

void FirefoxBookmarks(XNImportSpace* space, NSString* root) {
  NSMutableDictionary* groups = [NSMutableDictionary dictionary];
  NSMutableArray* rows = [NSMutableArray array];
  Query(Path(root, @"places.sqlite"),
        "SELECT b.id,b.parent,b.title,p.url,b.type FROM moz_bookmarks b LEFT JOIN moz_places p ON b.fk=p.id "
        "ORDER BY b.position",
        ^(sqlite3_stmt* stmt) {
          NSNumber* key = @(sqlite3_column_int64(stmt, 0));
          NSDictionary* record = @{
            @"parent" : @(sqlite3_column_int64(stmt, 1)),
            @"title" : Column(stmt, 2) ?: @"",
            @"url" : Column(stmt, 3) ?: @""
          };
          if (sqlite3_column_int(stmt, 4) == 2)
            groups[key] = record;
          if (sqlite3_column_int(stmt, 4) == 1)
            [rows addObject:record];
        });
  NSMutableDictionary* ids = [NSMutableDictionary dictionary];
  for (NSDictionary* row in rows) {
    NSMutableArray* chain = [NSMutableArray array];
    NSNumber* key = row[@"parent"];
    while (groups[key] && [groups[key][@"parent"] integerValue] > 1 && chain.count < 64 &&
           ![chain containsObject:key]) {
      [chain addObject:key];
      key = groups[key][@"parent"];
    }
    NSString* parent = nil;
    for (NSNumber* group in chain.reverseObjectEnumerator) {
      if (!ids[group])
        ids[group] = Folder(space, groups[group][@"title"], parent);
      parent = ids[group];
    }
    Page(space, space.pins, row[@"url"], row[@"title"], parent);
  }
}

bool Flag(id value) {
  return Num(value).boolValue || [Str(value) isEqual:@"true"];
}

NSArray* Firefox(NSString* browser, NSString* root) {
  NSDictionary* zen = [browser isEqual:@"Zen"] ? JSON(Path(root, @"zen-sessions.jsonlz4")) : nil;
  if ([browser isEqual:@"Zen"] && !List(zen[@"spaces"]).count)
    zen = JSON(Path(root, @"zen-sessions-backup/clean.jsonlz4"));
  NSMutableArray* spaces = [NSMutableArray array];
  NSMutableDictionary* byID = [NSMutableDictionary dictionary];
  NSMutableDictionary* groups = [NSMutableDictionary dictionary];
  NSMutableDictionary* folderIDs = [NSMutableDictionary dictionary];
  NSString* firstKey = nil;
  for (id s in List(zen[@"spaces"])) {
    NSString* key = Str(Dict(s)[@"uuid"]);
    if (!key || byID[key])
      continue;
    XNImportSpace* space = Space(Dict(s)[@"name"]);
    NSString* icon = Str(Dict(s)[@"icon"]);
    if (icon && ![icon containsString:@"/"])
      space.icon = icon;
    byID[key] = space;
    [spaces addObject:space];
    if (!firstKey) firstKey = key;
  }
  if (!spaces.count)
    [spaces addObject:Space(browser)];
  for (id f in List(zen[@"folders"]))
    if (Str(Dict(f)[@"id"]))
      groups[Dict(f)[@"id"]] = f;
  NSArray* windows = zen ? @[ zen ] : nil;
  for (NSString* file in @[
         @"sessionstore-backups/recovery.jsonlz4", @"sessionstore.jsonlz4",
         @"sessionstore-backups/previous.jsonlz4"
       ]) {
    if (windows.count)
      break;
    windows = List(JSON(Path(root, file))[@"windows"]);
  }
  for (id window in windows) {
    if (Flag(Dict(window)[@"isPrivate"]))
      continue;
    for (id value in List(Dict(window)[@"tabs"])) {
      NSDictionary* tab = Dict(value);
      if (Flag(tab[@"zenIsGlance"]) || Flag(tab[@"zenIsEmpty"]))
        continue;
      NSArray* entries = List(tab[@"entries"]);
      NSUInteger index = Num(tab[@"index"]).unsignedIntegerValue;
      NSDictionary* page = Dict(index && index <= entries.count ? entries[index - 1] : entries.lastObject);
      bool essential = Flag(tab[@"zenEssential"]);
      bool pinned = Flag(tab[@"pinned"]);
      if (pinned || essential)
        page = Dict(Field(tab, @"_zenPinnedInitialState.entry")) ?: page;
      if (!page)
        continue;
      NSString* title = Str(tab[@"zenStaticLabel"]) ?: page[@"title"];
      if (essential) {
        for (XNImportSpace* space in spaces)
          Page(space, space.favorites, page[@"url"], title);
        continue;
      }
      NSString* key = Str(tab[@"zenWorkspace"]) ?: @"";
      // Unknown workspaces fall back to the first Space, including its folder map.
      if (!byID[key]) key = firstKey ?: @"";
      XNImportSpace* space = byID[key] ?: spaces.firstObject;
      NSString* group = Str(tab[@"groupId"]);
      if (!group || !groups[group]) {
        Page(space, pinned ? space.pins : space.tabs, page[@"url"], title);
        continue;
      }
      NSMutableDictionary* ids = folderIDs[key];
      if (!ids) folderIDs[key] = ids = [NSMutableDictionary dictionary];
      NSMutableArray* chain = [NSMutableArray array];
      while (group && !ids[group] && groups[group] && chain.count < 64 && ![chain containsObject:group]) {
        [chain addObject:group];
        group = Str(groups[group][@"parentId"]);
      }
      NSString* parent = group ? ids[group] : nil;
      for (NSString* g in chain.reverseObjectEnumerator) {
        if (Flag(groups[g][@"splitViewGroup"]))
          continue;
        parent = Folder(space, groups[g][@"name"], parent);
        ids[g] = parent;
      }
      Page(space, pinned || parent ? space.pins : space.tabs, page[@"url"], title, parent);
    }
  }
  FirefoxBookmarks(spaces.firstObject, root);
  return spaces;
}

NSString* Unescape(NSString* text) {
  NSDictionary* entities = @{@"&lt;" : @"<", @"&gt;" : @">", @"&quot;" : @"\"", @"&#39;" : @"'"};
  for (NSString* key in entities)
    text = [text stringByReplacingOccurrencesOfString:key withString:entities[key]];
  return [text stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
}

// Arc Data Export.md puts loose pins, favorites and Today in one list.
// Keep those links together and let Xenon's usual overflow rule pin extras.
NSArray* Markdown(NSString* file) {
  NSData* data = Read(file);
  if (!data)
    return @[];
  NSString* markdown = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  NSMutableArray* result = [NSMutableArray array];
  NSMutableArray* folders = [NSMutableArray array];
  XNImportSpace* space = nil;
  for (NSString* line in [markdown componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
    if ([line hasPrefix:@"# "]) {
      space = Space([line substringFromIndex:2]);
      [result addObject:space];
      [folders removeAllObjects];
    } else if (space && [line hasPrefix:@"##"]) {
      NSUInteger level = [line rangeOfString:@" "].location;
      if (level > 65 || level < 2)
        continue;
      while (folders.count >= level - 1)
        [folders removeLastObject];
      NSString* title = [line substringFromIndex:level + 1];
      if (level != 2 || ![title isEqual:@"Favorites"])
        [folders addObject:Folder(space, title, folders.lastObject)];
    } else if (space && [line hasPrefix:@"- "]) {
      Page(space, folders.count ? space.pins : space.favorites, [line substringFromIndex:2], nil,
           folders.lastObject);
    }
  }
  return result;
}

void HTML(XNImportSpace* space, NSString* file) {
  NSData* data = Read(file);
  NSString* html = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
  NSRegularExpression* tags = [NSRegularExpression
      regularExpressionWithPattern:@"<H3[^>]*>(.*?)</H3>|<A\\s+[^>]*?HREF=\"([^\"]*)\"[^>]*>(.*?)</A>|</DL>"
                           options:NSRegularExpressionCaseInsensitive |
                                   NSRegularExpressionDotMatchesLineSeparators
                             error:nil];
  NSMutableArray<NSString*>* stack = [NSMutableArray array];
  for (NSTextCheckingResult* tag in [tags matchesInString:html ?: @""
                                                  options:0
                                                    range:NSMakeRange(0, html.length)]) {
    NSString* parent = Str(stack.lastObject);
    if ([tag rangeAtIndex:1].location != NSNotFound) {
      NSString* title = Unescape([html substringWithRange:[tag rangeAtIndex:1]]);
      BOOL favorites = !stack.count && [@[ @"favorites", @"favourites", @"favorites bar" ]
                                           containsObject:title.lowercaseString];
      [stack addObject:favorites ? @"" : Folder(space, title, parent)];
    } else if ([tag rangeAtIndex:2].location != NSNotFound) {
      Page(space, parent ? space.pins : space.favorites,
           Unescape([html substringWithRange:[tag rangeAtIndex:2]]),
           Unescape([html substringWithRange:[tag rangeAtIndex:3]]), parent);
    } else if (stack.count) {
      [stack removeLastObject];
    }
  }
}

void Safari(XNImportSpace* space, NSString* root, BOOL history) {
  HTML(space, Path(root, @"Bookmarks.html"));
  if (!history)
    return;
  for (id item in List(JSON(Path(root, @"History.json"))[@"history"])) {
    NSDictionary* visit = Dict(item);
    NSMutableDictionary* row = Page(space, space.history, visit[@"url"], visit[@"title"]);
    row[@"count"] = Num(visit[@"visits_count"]) ?: Num(visit[@"visit_count"]) ?: @1;
    NSNumber* micros = Num(visit[@"time_usec"]);
    NSTimeInterval seconds = micros ? micros.doubleValue / 1e6 : Num(visit[@"last_visit_time"]).doubleValue;
    row[@"date"] = seconds > 0 ? [NSDate dateWithTimeIntervalSince1970:seconds] : NSDate.date;
  }
}

NSDictionary* ArchivedPage(id node, int depth) {
  if (depth > 16)
    return nil;
  if (Str(Dict(node)[@"url"]))
    return Dict(node);
  for (id child in List(node) ?: Dict(node).allValues) {
    NSDictionary* page = ArchivedPage(child, depth + 1);
    if (page)
      return page;
  }
  return nil;
}

NSArray* DiaProfiles(NSString* root) {
  NSString* data = Path(root, @"User Data");
  NSMutableArray* folders = [NSMutableArray arrayWithObject:@"Default"];
  NSFileManager* fm = NSFileManager.defaultManager;
  for (NSString* name in [[fm contentsOfDirectoryAtPath:data error:nil]
           sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
    if ([name hasPrefix:@"Profile "] &&
        [[fm attributesOfItemAtPath:Path(data, name) error:nil].fileType isEqual:NSFileTypeDirectory])
      [folders addObject:name];
  }
  NSDictionary* names = Dict(Field(JSON(Path(data, @"Local State")), @"profile.info_cache"));
  NSMutableArray* spaces = [NSMutableArray array];
  for (NSString* folder in folders) {
    NSString* title = Str(Dict(names[folder])[@"name"]);
    XNImportSpace* space = Space(title ?: ([folder isEqual:@"Default"] ? @"Dia" : folder));
    space.sourceProfile = folder;
    [spaces addObject:space];
  }
  return spaces;
}

void Dia(XNImportSpace* space, NSString* root) {
  for (id container in List(JSON(Path(root, @"StorableAutoArchive.json"))[@"containers"])) {
    for (id tab in List(Dict(container)[@"archivedTabs"])) {
      NSDictionary* page = ArchivedPage(tab, 0);
      if (!page)
        continue;
      NSNumber* time = Num(Dict(tab)[@"archivedAt"]) ?: Num(Dict(tab)[@"archiveDate"]) ?: Num(Dict(tab)[@"date"]);
      Page(space, space.archive, page[@"url"], page[@"title"])[@"date"] =
          [NSDate dateWithTimeIntervalSinceReferenceDate:time.doubleValue];
    }
  }
  [space.archive sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO] ]];
  for (id container in List(JSON(Path(root, @"StorableProfileContainers.json"))[@"containers"])) {
    BOOL favorite = Field(container, @"id.container.favorites") != nil;
    for (id tab in List(Dict(container)[@"tabs"])) {
      for (id part in List(Dict(tab)[@"contents"])) {
        NSDictionary* web = Dict(Field(part, @"variant.webContent._0"));
        if (web)
          Page(space, favorite ? space.favorites : space.tabs, web[@"url"], web[@"title"]);
      }
    }
  }
}

void Extensions(XNImportSpace* space, NSString* dir) {
  NSCharacterSet* invalid =
      [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnop"].invertedSet;
  // Prefer Chromium's installed inventory to leftover version directories.
  NSMutableDictionary* settings = [NSMutableDictionary dictionary];
  for (NSString* file in @[ @"Preferences", @"Secure Preferences" ]) {
    NSDictionary* entries = Dict(Field(JSON(Path(dir, file)), @"extensions.settings"));
    if (entries)
      [settings addEntriesFromDictionary:entries];
  }
  NSArray* candidates = settings.count
                            ? settings.allKeys
                            : [NSFileManager.defaultManager contentsOfDirectoryAtPath:Path(dir, @"Extensions")
                                                                                error:nil];
  for (NSString* name in [candidates sortedArrayUsingSelector:@selector(compare:)]) {
    if (name.length != 32 || [name rangeOfCharacterFromSet:invalid].location != NSNotFound)
      continue;
    if (settings.count) {
      NSDictionary* entry = Dict(settings[name]);
      if (Num(entry[@"location"]).integerValue != 1 || [Num(entry[@"from_webstore"]) isEqual:@NO] ||
          [Num(entry[@"state"]) isEqual:@0] || List(entry[@"disable_reasons"]).count ||
          Num(entry[@"disable_reasons"]).integerValue)
        continue;
    }
    [space.extensions addObject:name];
  }
}
// Search engines. Only an exact, known domain counts: a custom engine must not
// turn into a different one.
NSString* SearchDomain(NSString* host) {
  host = host.lowercaseString;
  if (!host.length)
    return nil;
  if ([host hasPrefix:@"www."])
    host = [host substringFromIndex:4];
  if ([host rangeOfString:@"^google\\.(com|[a-z]{2}|com?\\.[a-z]{2})$" options:NSRegularExpressionSearch]
          .location != NSNotFound)
    return @"google.com";
  if ([host isEqual:@"search.yahoo.com"])
    return @"yahoo.com";
  return [@[
    @"bing.com", @"duckduckgo.com", @"search.brave.com", @"ecosia.org", @"qwant.com", @"startpage.com",
    @"kagi.com", @"yahoo.com"
  ] containsObject:host ?: @""]
             ? host
             : nil;
}

// The domain of a search URL template: "" when it has no plain http(s) host.
NSString* TemplateDomain(NSString* url) {
  if ([url hasPrefix:@"{google:baseURL}"])
    return @"google.com";
  NSRange scheme = [url rangeOfString:@"^https?://" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch];
  if (scheme.location == NSNotFound)
    return @"";
  NSString* rest = [url substringFromIndex:NSMaxRange(scheme)];
  NSRange end = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
  NSString* host = end.location == NSNotFound ? rest : [rest substringToIndex:end.location];
  return SearchDomain(host) ?: @"";
}

void SetEngine(XNImportSpace* space, NSString* domain, NSString* name) {
  space.searchKeyword = domain.length ? domain : nil;
  // The name ends up in a result line: one line, bounded.
  name = [[name componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet]
      componentsJoinedByString:@" "];
  if (name.length > 60)
    name = [name substringWithRange:[name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 60)]];
  space.searchName = name.length ? name : space.searchKeyword;
}

void ChromiumEngine(XNImportSpace* space, NSString* browser, NSString* dir) {
  NSDictionary* secure = JSON(Path(dir, @"Secure Preferences"));
  NSDictionary* prefs = JSON(Path(dir, @"Preferences"));
  id entry = Field(secure, @"default_search_provider_data.template_url_data")
                 ?: Field(prefs, @"default_search_provider_data.template_url_data")
                 ?: Field(prefs, @"default_search_provider_data.mirrored_template_url_data");
  if (!entry) {
    // Nothing saved means the browser's own default, where that is certain.
    if (!secure && !prefs)
      return;
    if ([browser isEqual:@"Edge"])
      SetEngine(space, @"bing.com", @"Bing");
    else if ([@[ @"Chrome", @"Chromium", @"Arc", @"Dia", @"Opera", @"Opera GX" ] containsObject:browser])
      SetEngine(space, @"google.com", @"Google");
    return;
  }
  NSDictionary* data = Dict(entry);
  NSString* keyword = Str(data[@"keyword"]);
  NSString* url = Str(data[@"url"]);
  // prepopulate_id is not used: forks number their engines differently.
  NSString* domain = url ? TemplateDomain(url) : SearchDomain(keyword);
  SetEngine(space, domain, Str(data[@"short_name"]) ?: keyword);
}

void FirefoxEngine(XNImportSpace* space, NSString* root) {
  NSDictionary* file = JSON(Path(root, @"search.json.mozlz4"));
  NSDictionary* meta = Dict(file[@"metaData"]);
  NSString* key = Str(meta[@"defaultEngineId"]) ?: Str(meta[@"appDefaultEngineId"]);
  NSString* current = Str(meta[@"current"]);  // Older files name the engine.
  NSDictionary* engine = nil;
  for (id value in List(file[@"engines"])) {
    NSDictionary* row = Dict(value);
    if (key ? [Str(row[@"id"]) isEqual:key] : current && [Str(row[@"_name"]) isEqual:current]) {
      engine = row;
      break;
    }
  }
  NSString* name = Str(engine[@"_name"]) ?: (key ? nil : current);
  if (!name)
    return;
  // A user-added engine carries its URL, which outranks its name.
  NSString* url = nil;
  for (id value in List(engine[@"_urls"])) {
    NSDictionary* row = Dict(value);
    if (!row[@"type"] || [Str(row[@"type"]) isEqual:@"text/html"]) {
      url = Str(row[@"template"]);
      break;
    }
  }
  NSDictionary* names = @{
    @"google" : @"google.com",
    @"bing" : @"bing.com",
    @"duckduckgo" : @"duckduckgo.com",
    @"brave" : @"search.brave.com",
    @"brave search" : @"search.brave.com",
    @"ecosia" : @"ecosia.org",
    @"qwant" : @"qwant.com",
    @"startpage" : @"startpage.com",
    @"kagi" : @"kagi.com",
    @"yahoo" : @"yahoo.com",
    @"yahoo!" : @"yahoo.com"
  };
  SetEngine(space, url ? TemplateDomain(url) : names[name.lowercaseString], name);
}
}  // namespace

NSArray<XNImportSpace*>* XNReadBrowser(NSString* browser, NSString* root, BOOL history, BOOL extensions) {
  if ([browser isEqual:@"Arc Markdown"])
    return Markdown(root);
  if ([browser isEqual:@"Bookmarks HTML"]) {
    XNImportSpace* space = Space(root.lastPathComponent.stringByDeletingPathExtension);
    HTML(space, root);
    return space.favorites.count || space.pins.count ? @[ space ] : @[];
  }
  BOOL firefox = [browser isEqual:@"Firefox"] || [browser isEqual:@"Zen"];
  BOOL arc = [browser isEqual:@"Arc"];
  BOOL dia = [browser isEqual:@"Dia"];
  NSArray* spaces = arc       ? Arc(root)
                    : dia     ? DiaProfiles(root)
                    : firefox ? Firefox(browser, root)
                              : @[ Space(browser) ];
  NSMutableArray* result = [NSMutableArray array];
  NSMutableDictionary* profiles = [NSMutableDictionary dictionary];
  for (XNImportSpace* space in spaces) {
    NSString* dir = root;
    if ([browser isEqual:@"Safari"]) {
      Safari(space, root, history);
    } else {
      if (arc)
        dir = space.sourceProfile ? Path(Path(root, @"User Data"), space.sourceProfile) : nil;
      if (dia) {
        if ([space.sourceProfile isEqual:@"Default"])
          Dia(space, root);
        dir = Path(Path(root, @"User Data"), space.sourceProfile);
      }
      if (!arc && !firefox) {
        NSDictionary* roots = Dict(JSON(Path(dir, @"Bookmarks"))[@"roots"]);
        for (NSString* key in @[ @"bookmark_bar", @"other", @"synced" ])
          Bookmarks(space, roots[key], nil, 0);
        if (!dia || !space.tabs.count)
          Session(space, dir);
      }
      if (dir && profiles[dir]) {
        XNImportSpace* prior = profiles[dir];
        space.history = prior.history;
        space.extensions = prior.extensions;
        space.cookies = prior.cookies;
        space.searchKeyword = prior.searchKeyword;
        space.searchName = prior.searchName;
      } else if (dir) {
        if (firefox)
          FirefoxEngine(space, dir);
        else
          ChromiumEngine(space, browser, dir);
        if (history)
          History(space, dir, firefox);
        if (extensions && !firefox)
          Extensions(space, dir);
        profiles[dir] = space;
      }
    }
    if (arc || space.archive.count || space.pins.count || space.tabs.count || space.favorites.count ||
        space.history.count || space.extensions.count || space.folders.count)
      [result addObject:space];
  }
  return result;
}

// Cookies. Adapted from Cra's CredentialImport and ChromiumImporter (MIT).
namespace {
struct ChromiumBrowser {
  NSString* name;
  NSString* folder;   // Under ~/Library/Application Support.
  NSString* service;  // Keychain item that encrypts cookies.
  NSString* account;
};

// From Cra's BrowserSources. Helium names its Keychain item differently.
const ChromiumBrowser kChromiumBrowsers[] = {
    {@"Chrome", @"Google/Chrome", @"Chrome Safe Storage", @"Chrome"},
    {@"Brave", @"BraveSoftware/Brave-Browser", @"Brave Safe Storage", @"Brave"},
    {@"Edge", @"Microsoft Edge", @"Microsoft Edge Safe Storage", @"Microsoft Edge"},
    {@"Opera", @"com.operasoftware.Opera", @"Opera Safe Storage", @"Opera"},
    {@"Opera GX", @"com.operasoftware.OperaGX", @"Opera GX Safe Storage", @"Opera GX"},
    {@"Vivaldi", @"Vivaldi", @"Vivaldi Safe Storage", @"Vivaldi"},
    {@"Chromium", @"Chromium", @"Chromium Safe Storage", @"Chromium"},
    {@"Helium", @"net.imput.helium", @"Helium Storage Key", @"Helium"},
    {@"Arc", nil, @"Arc Safe Storage", @"Arc"},
    {@"Dia", nil, @"Dia Safe Storage", @"Dia"},
};

const ChromiumBrowser* FindChromium(NSString* name) {
  for (const ChromiumBrowser& browser : kChromiumBrowsers)
    if ([browser.name isEqual:name])
      return &browser;
  return nullptr;
}

bool HasProfileData(NSString* dir) {
  NSFileManager* fm = NSFileManager.defaultManager;
  for (NSString* file in @[ @"Bookmarks", @"History", @"Cookies", @"Network/Cookies", @"Current Session" ])
    if ([fm fileExistsAtPath:Path(dir, file)])
      return true;
  return false;
}

constexpr int64_t kWindowsEpochSeconds = 11644473600;
constexpr NSUInteger kMaxCookies = 10000;

int64_t ChromiumNow() {
  return static_cast<int64_t>((NSDate.date.timeIntervalSince1970 + kWindowsEpochSeconds) * 1e6);
}

// Chromium on macOS: v10 = AES-128-CBC, IV of spaces, key PBKDF2-SHA1 of the
// Keychain secret with salt "saltysalt" and 1003 rounds.
NSData* ChromiumKey(NSString* secret) {
  NSData* password = [secret dataUsingEncoding:NSUTF8StringEncoding];
  NSMutableData* key = [NSMutableData dataWithLength:kCCKeySizeAES128];
  static const uint8_t salt[] = "saltysalt";
  if (CCKeyDerivationPBKDF(kCCPBKDF2, static_cast<const char*>(password.bytes), password.length, salt, 9,
                           kCCPRFHmacAlgSHA1, 1003, static_cast<uint8_t*>(key.mutableBytes),
                           kCCKeySizeAES128) != kCCSuccess)
    return nil;
  return key;
}

// nil for a wrong key too. CommonCrypto does not check PKCS#7 padding when
// asked not to strip it, so the padding is checked here.
NSData* ChromiumDecrypt(NSData* blob, NSData* key) {
  if (blob.length <= 3 || memcmp(blob.bytes, "v10", 3) || (blob.length - 3) % kCCBlockSizeAES128)
    return nil;
  uint8_t iv[kCCBlockSizeAES128];
  memset(iv, ' ', sizeof(iv));
  NSMutableData* out = [NSMutableData dataWithLength:blob.length];
  size_t moved = 0;
  if (CCCrypt(kCCDecrypt, kCCAlgorithmAES, 0, key.bytes, key.length, iv,
              static_cast<const uint8_t*>(blob.bytes) + 3, blob.length - 3, out.mutableBytes, out.length,
              &moved) != kCCSuccess || !moved)
    return nil;
  const uint8_t* bytes = static_cast<const uint8_t*>(out.bytes);
  size_t pad = bytes[moved - 1];
  if (pad < 1 || pad > kCCBlockSizeAES128 || pad > moved)
    return nil;
  for (size_t i = moved - pad; i < moved; ++i)
    if (bytes[i] != pad)
      return nil;
  out.length = moved - pad;
  return out;
}

NSString* KeychainSecret(NSString* service, NSString* account, OSStatus* status) {
  CFTypeRef result = nullptr;
  *status = SecItemCopyMatching((__bridge CFDictionaryRef) @{
    (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword,
    (__bridge id)kSecAttrService : service,
    (__bridge id)kSecAttrAccount : account,
    (__bridge id)kSecReturnData : @YES,
    (__bridge id)kSecMatchLimit : (__bridge id)kSecMatchLimitOne
  },
                                &result);
  NSData* data = CFBridgingRelease(result);
  return *status == errSecSuccess && data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                                          : nil;
}

// Owner-only copies of a database and its journals, so a running browser's
// lock does not block the read and the original is never opened for writing.
NSString* Snapshot(NSString* file) {
  NSFileManager* fm = NSFileManager.defaultManager;
  NSDictionary* attrs = [fm attributesOfItemAtPath:file error:nil];
  if (![attrs.fileType isEqual:NSFileTypeRegular] || attrs.fileSize > kMaxBytes)
    return nil;
  // Query opens with SQLITE_OPEN_NOFOLLOW, so resolve /var -> /private/var.
  char temp[PATH_MAX];
  if (!realpath(NSTemporaryDirectory().fileSystemRepresentation, temp))
    return nil;
  NSString* dir = Path([fm stringWithFileSystemRepresentation:temp length:strlen(temp)],
                       [@"xenon-cookies-" stringByAppendingString:NSUUID.UUID.UUIDString]);
  if (![fm createDirectoryAtPath:dir
          withIntermediateDirectories:NO
                           attributes:@{NSFilePosixPermissions : @0700}
                                error:nil])
    return nil;
  for (NSString* suffix in @[ @"", @"-wal", @"-journal" ]) {
    NSString* from = [file stringByAppendingString:suffix];
    NSDictionary* fromAttrs = [fm attributesOfItemAtPath:from error:nil];
    if (![fromAttrs.fileType isEqual:NSFileTypeRegular])
      continue;
    if (![fm copyItemAtPath:from
                     toPath:Path(dir, [file.lastPathComponent stringByAppendingString:suffix])
                      error:nil]) {
      [fm removeItemAtPath:dir error:nil];
      return nil;
    }
  }
  return Path(dir, file.lastPathComponent);
}

int64_t Int(sqlite3_stmt* stmt, int index) {
  return sqlite3_column_int64(stmt, index);
}

NSData* Blob(sqlite3_stmt* stmt, int index) {
  const void* bytes = sqlite3_column_blob(stmt, index);
  int size = sqlite3_column_bytes(stmt, index);
  return bytes && size > 0 ? [NSData dataWithBytes:bytes length:size] : nil;
}

bool Valid(NSString* host, NSString* name, NSString* path) {
  NSString* bare = [host hasPrefix:@"."] ? [host substringFromIndex:1] : host;
  return bare.length && [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound &&
         [path hasPrefix:@"/"];
}

void AddCookie(NSMutableArray* rows,
               NSString* host,
               NSString* name,
               NSString* value,
               NSString* path,
               int64_t created,
               int64_t accessed,
               int64_t expires,
               bool secure,
               bool httpOnly,
               int sameSite) {
  if (rows.count >= kMaxCookies || !Valid(host, name ?: @"", path ?: @"/") || !value)
    return;
  [rows addObject:@{
    @"host" : host,
    @"name" : name ?: @"",
    @"value" : value,
    @"path" : path ?: @"/",
    @"created" : @(created),
    @"accessed" : @(MAX(accessed, created)),
    @"expires" : @(expires),
    @"secure" : @(secure),
    @"httpOnly" : @(httpOnly),
    @"sameSite" : @(sameSite >= -1 && sameSite <= 2 ? sameSite : -1)
  }];
}

// Unexpired, unpartitioned cookies. Version 24 databases prefix each value with
// SHA-256 of the host, which also proves the key was right.
NSMutableArray* ChromiumCookies(NSString* dir, NSData* key, bool* found, NSUInteger* undecrypted) {
  NSMutableArray* rows = [NSMutableArray array];
  NSString* file = Path(dir, @"Cookies");
  if (![NSFileManager.defaultManager fileExistsAtPath:file])
    file = Path(dir, @"Network/Cookies");
  NSString* copy = Snapshot(file);
  if (!copy)
    return rows;
  *found = true;
  __block int version = 0;
  Query(copy, "SELECT value FROM meta WHERE key='version'", ^(sqlite3_stmt* stmt) {
    version = sqlite3_column_int(stmt, 0);
  });
  __block bool partitioned = false;
  Query(copy, "SELECT 1 FROM pragma_table_info('cookies') WHERE name='top_frame_site_key'",
        ^(sqlite3_stmt* stmt) {
          partitioned = true;
        });
  NSString* sql = [NSString
      stringWithFormat:@"SELECT host_key,name,value,encrypted_value,path,creation_utc,last_access_utc,"
                       @"expires_utc,is_secure,is_httponly,samesite FROM cookies WHERE "
                       @"(expires_utc=0 OR expires_utc>%lld)%@",
                       ChromiumNow(), partitioned ? @" AND top_frame_site_key=''" : @""];
  Query(copy, sql.UTF8String, ^(sqlite3_stmt* stmt) {
    @autoreleasepool {
      NSString* host = Column(stmt, 0);
      NSString* value = Column(stmt, 2) ?: @"";
      NSData* blob = Blob(stmt, 3);
      if (!value.length && blob) {
        NSData* plain = ChromiumDecrypt(blob, key);
        if (plain && version >= 24) {
          uint8_t digest[CC_SHA256_DIGEST_LENGTH];
          NSData* bytes = [host dataUsingEncoding:NSUTF8StringEncoding];
          CC_SHA256(bytes.bytes, static_cast<CC_LONG>(bytes.length), digest);
          plain = plain.length >= sizeof(digest) && !memcmp(plain.bytes, digest, sizeof(digest))
                      ? [plain subdataWithRange:NSMakeRange(sizeof(digest), plain.length - sizeof(digest))]
                      : nil;
        }
        value = plain ? [[NSString alloc] initWithData:plain encoding:NSUTF8StringEncoding] : nil;
        if (!value)
          ++*undecrypted;
      }
      AddCookie(rows, host, Column(stmt, 1), value, Column(stmt, 4), Int(stmt, 5), Int(stmt, 6), Int(stmt, 7),
                Int(stmt, 8), Int(stmt, 9), sqlite3_column_int(stmt, 10));
    }
  });
  [NSFileManager.defaultManager removeItemAtPath:copy.stringByDeletingLastPathComponent error:nil];
  return rows;
}

// Firefox times: creation and access in microseconds since 1970, expiry in
// seconds (milliseconds from Firefox 136). SameSite 0 is None, 1 Lax,
// 2 Strict and 256 unset. Container and partitioned cookies are skipped.
NSMutableArray* FirefoxCookies(NSString* dir, bool* found) {
  NSMutableArray* rows = [NSMutableArray array];
  NSString* copy = Snapshot(Path(dir, @"cookies.sqlite"));
  if (!copy)
    return rows;
  *found = true;
  int64_t epoch = kWindowsEpochSeconds * 1000000;
  int64_t now = ChromiumNow();
  Query(copy,
        "SELECT host,name,value,path,creationTime,lastAccessed,expiry,isSecure,isHttpOnly,sameSite "
        "FROM moz_cookies WHERE originAttributes=''",
        ^(sqlite3_stmt* stmt) {
          @autoreleasepool {
            int64_t expiry = Int(stmt, 6);
            int64_t expires = expiry > 100000000000 ? (expiry * 1000 + epoch) : (expiry * 1000000 + epoch);
            if (expiry <= 0 || expires <= now)
              return;
            bool secure = Int(stmt, 7);
            int sameSite = sqlite3_column_int(stmt, 9);
            sameSite = sameSite == 1 || sameSite == 2 ? sameSite : (sameSite == 0 && secure ? 0 : -1);
            AddCookie(rows, Column(stmt, 0), Column(stmt, 1), Column(stmt, 2) ?: @"", Column(stmt, 3),
                      Int(stmt, 4) + epoch, Int(stmt, 5) + epoch, expires, secure, Int(stmt, 8), sameSite);
          }
        });
  [NSFileManager.defaultManager removeItemAtPath:copy.stringByDeletingLastPathComponent error:nil];
  return rows;
}

bool AuthorizeFirefox(NSString* browser) {
  LAContext* context = [LAContext new];
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block bool allowed = false;
  [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication
          localizedReason:[NSString stringWithFormat:@"read %@’s cookies so you stay signed in", browser]
                    reply:^(BOOL success, NSError* error) {
                      allowed = success;
                      dispatch_semaphore_signal(done);
                    }];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  return allowed;
}

NSString* ReadCookies(NSString* browser,
                      NSString* root,
                      NSArray<XNImportSpace*>* spaces,
                      NSString* secret,
                      bool prompt) {
  BOOL firefox = [browser isEqual:@"Firefox"] || [browser isEqual:@"Zen"];
  BOOL arc = [browser isEqual:@"Arc"];
  BOOL dia = [browser isEqual:@"Dia"];
  const ChromiumBrowser* chromium = FindChromium(browser);
  if (!firefox && !chromium)
    return [NSString stringWithFormat:@"Xenon can’t import cookies from %@.", browser];
  NSData* key = nil;
  if (firefox) {
    if (prompt && !AuthorizeFirefox(browser))
      return [NSString stringWithFormat:@"Cookies not imported: macOS didn’t confirm access to %@’s data.", browser];
  } else {
    if (prompt) {
      OSStatus status = errSecSuccess;
      secret = KeychainSecret(chromium->service, chromium->account, &status);
      if (!secret)
        return status == errSecItemNotFound
                   ? [NSString stringWithFormat:@"Cookies not imported: %@ isn’t in your Keychain.",
                                                chromium->service]
                   : [NSString stringWithFormat:@"Cookies not imported: macOS didn’t unlock %@’s data.", browser];
    }
    key = ChromiumKey(secret ?: @"");
  }
  NSMutableDictionary* byDir = [NSMutableDictionary dictionary];
  bool found = false;
  NSUInteger read = 0, undecrypted = 0;
  for (XNImportSpace* space in spaces) {
    NSString* dir = root;
    if (arc || dia)
      dir = space.sourceProfile ? Path(Path(root, @"User Data"), space.sourceProfile) : nil;
    if (!dir)
      continue;
    if (!byDir[dir]) {
      byDir[dir] = firefox ? FirefoxCookies(dir, &found) : ChromiumCookies(dir, key, &found, &undecrypted);
      read += [byDir[dir] count];
    }
    space.cookies = byDir[dir];
  }
  if (!found)
    return [NSString stringWithFormat:@"Cookies not imported: no %@ cookie database was found.", browser];
  if (!read && undecrypted)
    return [NSString stringWithFormat:@"Cookies not imported: %@’s cookies didn’t decrypt with its Keychain key.",
                                      browser];
  if (undecrypted)
    return [NSString stringWithFormat:@"%lu %@ cookies couldn’t be decrypted and were skipped.",
                                      static_cast<unsigned long>(undecrypted), browser];
  return nil;
}
}  // namespace

NSString* XNReadCookies(NSString* browser, NSString* root, NSArray<XNImportSpace*>* spaces) {
  return ReadCookies(browser, root, spaces, nil, true);
}

NSString* XNReadCookiesForTesting(NSString* browser,
                                  NSString* root,
                                  NSArray<XNImportSpace*>* spaces,
                                  NSString* secret) {
  return ReadCookies(browser, root, spaces, secret, false);
}

NSArray<NSString*>* XNChromiumBrowsers(void) {
  NSMutableArray* names = [NSMutableArray array];
  for (const ChromiumBrowser& browser : kChromiumBrowsers)
    if (browser.folder)
      [names addObject:browser.name];
  return names;
}

NSArray<NSArray<NSString*>*>* XNChromiumProfiles(NSString* browser) {
  const ChromiumBrowser* chromium = FindChromium(browser);
  if (!chromium || !chromium->folder)
    return @[];
  NSString* data = Path(Path(NSHomeDirectory(), @"Library/Application Support"), chromium->folder);
  NSDictionary* names = Dict(Field(JSON(Path(data, @"Local State")), @"profile.info_cache"));
  NSFileManager* fm = NSFileManager.defaultManager;
  NSMutableSet* folders = [NSMutableSet setWithArray:names.allKeys ?: @[]];
  for (NSString* name in [fm contentsOfDirectoryAtPath:data error:nil])
    if ([name isEqual:@"Default"] || [name hasPrefix:@"Profile "])
      [folders addObject:name];
  [folders minusSet:[NSSet setWithObjects:@"System Profile", @"Guest Profile", @"", nil]];
  NSArray* sorted = [folders.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
    if ([a isEqual:@"Default"] || [b isEqual:@"Default"])
      return [a isEqual:@"Default"] ? NSOrderedAscending : NSOrderedDescending;
    return [a localizedStandardCompare:b];
  }];
  NSMutableArray* profiles = [NSMutableArray array];
  for (NSString* folder in sorted) {
    if ([folder containsString:@"/"] || [folder hasPrefix:@"."])
      continue;
    NSString* dir = Path(data, folder);
    if (!HasProfileData(dir))
      continue;
    NSString* title = Str(Dict(names[folder])[@"name"]);
    [profiles addObject:@[ dir, title && ![title isEqual:folder] ? [NSString stringWithFormat:@"%@ (%@)", title, folder] : folder ]];
  }
  if (!profiles.count && HasProfileData(data))
    [profiles addObject:@[ data, @"Default" ]];
  return profiles;
}
