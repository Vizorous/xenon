// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "base/base64.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/files/important_file_writer.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/raw_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "base/supports_user_data.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/task_traits.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "base/uuid.h"
#include "base/values.h"
#include "chrome/browser/profiles/profile.h"

NSNotificationName const XNProfileStateDidChangeNotification =
    @"XNProfileStateDidChangeNotification";
NSNotificationName const XNProfileStateDidLoadNotification =
    @"XNProfileStateDidLoadNotification";

namespace {

constexpr base::FilePath::CharType kStateFileName[] =
    FILE_PATH_LITERAL("Xenon State");
// 1: ea34724 (tab records keyed by an id in Chromium's session data).
// 2: items (favorites / pinned / unpinned tabs) are Xenon's own, lazy.
// 3: favorites belong to a space ("space" on each favorite). Older files'
//    favorites (one global list) move to the first space.
constexpr int kVersion = 3;
constexpr NSUInteger kMaxArchived = 50;
constexpr NSUInteger kMaxTabs = 2000;
// Larger favicon PNGs are not kept (the encoder makes ~1-3 KB ones).
constexpr NSUInteger kMaxFaviconBytes = 24 * 1024;

std::string Str(NSString* s) {
  return s ? base::SysNSStringToUTF8(s) : std::string();
}

NSString* NS(const std::string* s) {
  return s ? base::SysUTF8ToNSString(*s) : nil;
}

std::string ReadStateFile(const base::FilePath& path) {
  std::string data;
  if (!base::ReadFileToString(path, &data)) {
    return std::string();
  }
  return data;
}

void SetPNG(base::DictValue& d, NSData* png) {
  if (png.length && png.length <= kMaxFaviconBytes) {
    d.Set("favicon_png",
          base::Base64Encode(std::string_view(
              static_cast<const char*>(png.bytes), png.length)));
  }
}

NSData* GetPNG(const base::DictValue& d) {
  const std::string* b64 = d.FindString("favicon_png");
  if (!b64 || b64->empty() || b64->size() > kMaxFaviconBytes * 2) {
    return nil;
  }
  std::optional<std::vector<uint8_t>> bytes = base::Base64Decode(*b64);
  if (!bytes || bytes->empty()) {
    return nil;
  }
  return [NSData dataWithBytes:bytes->data() length:bytes->size()];
}

NSDate* GetDate(const base::DictValue& d, const char* key) {
  return [NSDate dateWithTimeIntervalSince1970:d.FindDouble(key).value_or(0)];
}

}  // namespace

@implementation XNStoredSpace
- (instancetype)init {
  if ((self = [super init])) {
    _backgroundHexes = @[];
    _patternID = @"none";
    _patternOpacity = 0.75;
    _glassLevel = 0.75;
    _panelBlur = 0.75;
  }
  return self;
}
@end

@implementation XNStoredFolder
@end

@implementation XNStoredItem {
  NSImage* _faviconImage;
  BOOL _decoded;
}

- (instancetype)init {
  if ((self = [super init])) {
    _identifier = base::SysUTF8ToNSString(xenon::NewItemID());
    _url = @"";
    _title = @"";
    _lastActive = [NSDate date];
  }
  return self;
}

- (void)setFaviconPNG:(NSData*)faviconPNG {
  _faviconPNG = [faviconPNG copy];
  _faviconImage = nil;
  _decoded = NO;
}

- (NSImage*)faviconImage {
  if (!_decoded) {
    _decoded = YES;
    _faviconImage =
        _faviconPNG.length ? [[NSImage alloc] initWithData:_faviconPNG] : nil;
    // 32px bitmap drawn at 16pt: sharp on Retina.
    _faviconImage.size = NSMakeSize(16, 16);
  }
  return _faviconImage;
}

@end

@implementation XNStoredArchivedTab
@end

@interface XNProfileState ()
- (instancetype)initPersistent:(BOOL)persistent NS_DESIGNATED_INITIALIZER;
- (std::string)serialized;
- (void)applyLoadedData:(const std::string&)data;
- (void)holderGone;
@end

namespace {

// Owned by the Profile (user data): keeps the state alive for the profile's
// lifetime and writes it. A pending write is flushed when the profile goes.
class StateHolder : public base::SupportsUserData::Data,
                    public base::ImportantFileWriter::DataSerializer {
 public:
  StateHolder(XNProfileState* state, const base::FilePath& dir)
      : state_(state) {
    if (dir.empty()) {
      return;
    }
    runner_ = base::ThreadPool::CreateSequencedTaskRunner(
        {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
         base::TaskShutdownBehavior::BLOCK_SHUTDOWN});
    path_ = dir.Append(kStateFileName);
    writer_ = std::make_unique<base::ImportantFileWriter>(
        path_, runner_, base::Seconds(1));
  }
  ~StateHolder() override {
    Flush();
    writer_.reset();
    [state_ holderGone];
  }

  void Load() {
    if (!runner_) {
      return;
    }
    __weak XNProfileState* weak = state_;
    runner_->PostTaskAndReplyWithResult(
        FROM_HERE, base::BindOnce(&ReadStateFile, path_),
        base::BindOnce(^(std::string data) {
          [weak applyLoadedData:data];
        }));
  }
  void ScheduleSave() {
    if (writer_) {
      writer_->ScheduleWrite(this);
    }
  }
  void Flush() {
    if (writer_ && writer_->HasPendingWrite()) {
      writer_->DoScheduledWrite();
    }
  }

  XNProfileState* state() const { return state_; }

  // base::ImportantFileWriter::DataSerializer:
  std::optional<std::string> SerializeData() override {
    return [state_ serialized];
  }

 private:
  XNProfileState* __strong state_;
  scoped_refptr<base::SequencedTaskRunner> runner_;
  base::FilePath path_;
  std::unique_ptr<base::ImportantFileWriter> writer_;
};

const char kStateUserDataKey[] = "XenonProfileState";

}  // namespace

@implementation XNProfileState {
  raw_ptr<StateHolder> _holder;
  NSMutableArray<XNStoredSpace*>* _spaces;
  NSInteger _nextSpaceID;
  NSMutableSet<NSString*>* _removedItemIDs;
}

+ (XNProfileState*)stateForProfile:(Profile*)profile {
  auto* holder =
      static_cast<StateHolder*>(profile->GetUserData(kStateUserDataKey));
  if (holder) {
    return holder->state();
  }
  BOOL persistent = !profile->IsOffTheRecord() && !profile->IsGuestSession();
  XNProfileState* state = [[XNProfileState alloc] initPersistent:persistent];
  if (!persistent) {
    // Private windows (incognito / guest) have one fixed space; its name is
    // the "Private" / "Guest" label in the sidebar header.
    XNStoredSpace* only = state->_spaces.firstObject;
    only.name = profile->IsGuestSession() ? @"Guest" : @"Private";
    only.emoji = profile->IsGuestSession() ? @"👤" : @"🕶️";
  }
  auto owned = std::make_unique<StateHolder>(
      state, persistent ? profile->GetPath() : base::FilePath());
  StateHolder* raw = owned.get();
  state->_holder = raw;
  profile->SetUserData(kStateUserDataKey, std::move(owned));
  if (persistent) {
    raw->Load();
  } else {
    state->_loaded = YES;
  }
  return state;
}

- (instancetype)initPersistent:(BOOL)persistent {
  if ((self = [super init])) {
    _persistent = persistent;
    _spaces = [NSMutableArray array];
    _folders = [NSMutableArray array];
    _favorites = [NSMutableArray array];
    _tabs = [NSMutableArray array];
    _archive = [NSMutableArray array];
    _windowModels = [NSHashTable weakObjectsHashTable];
    [self addDefaultSpace];
  }
  return self;
}

- (void)addDefaultSpace {
  XNStoredSpace* home = [[XNStoredSpace alloc] init];
  home.identifier = ++_nextSpaceID;
  home.name = @"Home";
  home.emoji = @"🏠";
  [_spaces addObject:home];
  _currentSpaceID = home.identifier;
}

- (void)holderGone {
  _holder = nullptr;
}

- (NSArray<XNStoredSpace*>*)spaces {
  return _spaces;
}

- (XNStoredSpace*)spaceWithID:(NSInteger)identifier {
  for (XNStoredSpace* space in _spaces) {
    if (space.identifier == identifier) {
      return space;
    }
  }
  return nil;
}

- (NSSet<NSString*>*)removedItemIDs {
  return _removedItemIDs ?: [NSSet set];
}

- (BOOL)removeSpace:(NSInteger)spaceID {
  XNStoredSpace* space = [self spaceWithID:spaceID];
  if (!_persistent || !space || _spaces.count < 2) {
    return NO;
  }
  if (!_removedItemIDs) {
    _removedItemIDs = [NSMutableSet set];
  }
  NSUInteger index = [_spaces indexOfObjectIdenticalTo:space];
  for (XNStoredItem* item in [_favorites copy]) {
    if (item.spaceID == spaceID) {
      [_removedItemIDs addObject:item.identifier];
      [_favorites removeObjectIdenticalTo:item];
    }
  }
  for (XNStoredItem* item in [_tabs copy]) {
    if (item.spaceID == spaceID) {
      [_removedItemIDs addObject:item.identifier];
      [_tabs removeObjectIdenticalTo:item];
    }
  }
  for (XNStoredArchivedTab* tab in [_archive copy]) {
    if (tab.spaceID == spaceID) {
      [_archive removeObjectIdenticalTo:tab];
    }
  }
  for (XNStoredFolder* folder in [_folders copy]) {
    if (folder.spaceID == spaceID) {
      [_folders removeObjectIdenticalTo:folder];
    }
  }
  [_spaces removeObjectIdenticalTo:space];
  if (_currentSpaceID == spaceID) {
    _currentSpaceID = _spaces[index > 0 ? index - 1 : 0].identifier;
  }
  [self changed];
  return YES;
}

- (XNStoredSpace*)addSpaceNamed:(NSString*)name emoji:(NSString*)emoji {
  if (!_persistent) {
    return _spaces.firstObject;  // Private: one space, never more.
  }
  XNStoredSpace* space = [[XNStoredSpace alloc] init];
  space.identifier = ++_nextSpaceID;
  space.name = name.length ? name : @"Space";
  space.emoji = emoji.length ? emoji : @"✨";
  [_spaces addObject:space];
  [self changed];
  return space;
}

- (void)setCurrentSpaceID:(NSInteger)currentSpaceID {
  if (_currentSpaceID == currentSpaceID) {
    return;
  }
  _currentSpaceID = currentSpaceID;
  [self setNeedsSave];
}

- (XNStoredFolder*)folderWithID:(NSString*)identifier {
  if (!identifier.length) {
    return nil;
  }
  for (XNStoredFolder* folder in _folders) {
    if ([folder.identifier isEqualToString:identifier]) {
      return folder;
    }
  }
  return nil;
}

- (XNStoredItem*)favoriteWithID:(NSString*)identifier {
  if (!identifier.length) {
    return nil;
  }
  for (XNStoredItem* item in _favorites) {
    if ([item.identifier isEqualToString:identifier]) {
      return item;
    }
  }
  return nil;
}

- (XNStoredItem*)tabWithID:(NSString*)identifier {
  if (!identifier.length) {
    return nil;
  }
  for (XNStoredItem* item in _tabs) {
    if ([item.identifier isEqualToString:identifier]) {
      return item;
    }
  }
  return nil;
}

- (void)changed {
  while (_archive.count > kMaxArchived) {
    [_archive removeLastObject];
  }
  [self setNeedsSave];
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNProfileStateDidChangeNotification
                    object:self];
}

- (void)setNeedsSave {
  if (_persistent && _holder) {
    _holder->ScheduleSave();
  }
}

- (void)flush {
  if (_holder) {
    _holder->Flush();
  }
}

- (void)resetForTesting {
  [_spaces removeAllObjects];
  [_folders removeAllObjects];
  [_favorites removeAllObjects];
  [_tabs removeAllObjects];
  [_archive removeAllObjects];
  [self addDefaultSpace];
  [self changed];
}

- (NSString*)serializedForTesting {
  return base::SysUTF8ToNSString([self serialized]);
}

- (void)loadSerializedForTesting:(NSString*)json {
  [_spaces removeAllObjects];
  [_folders removeAllObjects];
  [_favorites removeAllObjects];
  [_tabs removeAllObjects];
  [_archive removeAllObjects];
  [self addDefaultSpace];
  _loaded = NO;
  [self applyLoadedData:Str(json)];
}

#pragma mark Serialization

- (base::DictValue)dictForItem:(XNStoredItem*)item favorite:(BOOL)favorite {
  base::DictValue d;
  d.Set("id", Str(item.identifier));
  d.Set("url", Str(item.url));
  d.Set("title", Str(item.title));
  if (item.faviconURL.length) {
    d.Set("favicon_url", Str(item.faviconURL));
  }
  SetPNG(d, item.faviconPNG);
  d.Set("space", static_cast<int>(item.spaceID));
  if (!favorite) {
    d.Set("pinned", static_cast<bool>(item.pinned));
  }
  if (item.folderID.length) {
    d.Set("folder", Str(item.folderID));
  }
  // An active tab was in use until now (quit while looking at it).
  NSDate* lastActive = item.active ? [NSDate date] : item.lastActive;
  d.Set("last_active", lastActive.timeIntervalSince1970);
  return d;
}

- (std::string)serialized {
  base::DictValue root;
  root.Set("version", kVersion);
  root.Set("next_space_id", static_cast<int>(_nextSpaceID));
  root.Set("current_space_id", static_cast<int>(_currentSpaceID));
  base::ListValue spaces;
  for (XNStoredSpace* space in _spaces) {
    base::DictValue d;
    d.Set("id", static_cast<int>(space.identifier));
    d.Set("name", Str(space.name));
    d.Set("emoji", Str(space.emoji));
    if (space.backgroundHexes.count) {
      base::ListValue points;
      for (NSString* hex in space.backgroundHexes) {
        points.Append(Str(hex));
      }
      d.Set("bg_points", std::move(points));
      d.Set("bg_pattern", Str(space.patternID));
      d.Set("bg_pattern_opacity", static_cast<double>(space.patternOpacity));
    }
    d.Set("glass_level", static_cast<double>(space.glassLevel));
    d.Set("panel_blur", static_cast<double>(space.panelBlur));
    d.Set("pinned_collapsed", static_cast<bool>(space.pinnedCollapsed));
    spaces.Append(std::move(d));
  }
  root.Set("spaces", std::move(spaces));
  base::ListValue folders;
  for (XNStoredFolder* folder in _folders) {
    base::DictValue d;
    d.Set("id", Str(folder.identifier));
    d.Set("name", Str(folder.name));
    d.Set("space", static_cast<int>(folder.spaceID));
    if (folder.parentID.length) {
      d.Set("parent", Str(folder.parentID));
    }
    d.Set("collapsed", static_cast<bool>(folder.collapsed));
    folders.Append(std::move(d));
  }
  root.Set("folders", std::move(folders));
  base::ListValue favorites;
  for (XNStoredItem* item in _favorites) {
    favorites.Append([self dictForItem:item favorite:YES]);
  }
  root.Set("favorites", std::move(favorites));
  base::ListValue tabs;
  for (XNStoredItem* item in _tabs) {
    // A blank New Tab page carries nothing worth bringing back.
    if (!item.url.length ||
        (!item.pinned && [item.url isEqualToString:XNNewTabURL])) {
      continue;
    }
    tabs.Append([self dictForItem:item favorite:NO]);
  }
  root.Set("tabs", std::move(tabs));
  base::ListValue archive;
  for (XNStoredArchivedTab* tab in _archive) {
    base::DictValue d;
    d.Set("title", Str(tab.title));
    d.Set("url", Str(tab.url));
    if (tab.faviconURL.length) {
      d.Set("favicon_url", Str(tab.faviconURL));
    }
    SetPNG(d, tab.faviconPNG);
    d.Set("time", tab.date.timeIntervalSince1970);
    if (tab.spaceID) {
      d.Set("space", static_cast<int>(tab.spaceID));
    }
    archive.Append(std::move(d));
  }
  root.Set("archive", std::move(archive));
  std::string out;
  base::JSONWriter::WriteWithOptions(
      root, base::JSONWriter::OPTIONS_PRETTY_PRINT, &out);
  return out;
}

- (XNStoredItem*)itemFromDict:(const base::DictValue&)d {
  NSString* identifier = NS(d.FindString("id"));
  NSString* url = NS(d.FindString("url"));
  if (!identifier.length || identifier.length > 64 || !url.length) {
    return nil;
  }
  XNStoredItem* item = [[XNStoredItem alloc] init];
  item.identifier = identifier;
  item.url = url;
  item.title = NS(d.FindString("title")) ?: url;
  item.faviconURL = NS(d.FindString("favicon_url"));
  item.faviconPNG = GetPNG(d);
  item.spaceID = d.FindInt("space").value_or(0);
  item.pinned = d.FindBool("pinned").value_or(false);
  item.folderID = NS(d.FindString("folder"));
  item.lastActive = GetDate(d, "last_active");
  return item;
}

// Version 1 tab records: {id: {space, pinned, favorite, url, title, order}}.
// They only made sense with Chromium's session restore, so only pinned tabs
// (which version 1 reopened on every start) are kept.
- (NSArray<XNStoredItem*>*)migratedV1Tabs:(const base::DictValue&)records {
  NSMutableArray<XNStoredItem*>* items = [NSMutableArray array];
  NSMutableDictionary<NSString*, NSNumber*>* order = [NSMutableDictionary dictionary];
  for (const auto [key, v] : records) {
    const base::DictValue* d = v.GetIfDict();
    NSString* url = d ? NS(d->FindString("url")) : nil;
    if (!d || !d->FindBool("pinned").value_or(false) || !url.length ||
        d->FindString("favorite") || key.empty() || key.size() > 64) {
      continue;
    }
    XNStoredItem* item = [[XNStoredItem alloc] init];
    item.identifier = base::SysUTF8ToNSString(key);
    item.url = url;
    item.title = NS(d->FindString("title")) ?: url;
    item.spaceID = d->FindInt("space").value_or(0);
    item.pinned = YES;
    item.lastActive = GetDate(*d, "seen");
    order[item.identifier] = @(d->FindInt("order").value_or(0));
    [items addObject:item];
  }
  [items sortUsingComparator:^NSComparisonResult(XNStoredItem* a, XNStoredItem* b) {
    if (a.spaceID != b.spaceID) {
      return a.spaceID < b.spaceID ? NSOrderedAscending : NSOrderedDescending;
    }
    return [order[a.identifier] compare:order[b.identifier]];
  }];
  return items;
}

- (void)applyLoadedData:(const std::string&)data {
  if (_loaded) {
    return;
  }
  _loaded = YES;
  std::optional<base::DictValue> root =
      data.empty() ? std::nullopt
                   : base::JSONReader::ReadDict(data, base::JSON_PARSE_RFC);
  if (root) {
    const int version = root->FindInt("version").value_or(1);
    // Spaces.
    NSMutableArray<XNStoredSpace*>* spaces = [NSMutableArray array];
    NSInteger maxID = 0;
    if (const base::ListValue* list = root->FindList("spaces")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        std::optional<int> sid = d ? d->FindInt("id") : std::nullopt;
        if (!sid || *sid <= 0 || [self spaceIn:spaces withID:*sid]) {
          continue;
        }
        XNStoredSpace* space = [[XNStoredSpace alloc] init];
        space.identifier = *sid;
        space.name = NS(d->FindString("name")) ?: @"Space";
        space.emoji = NS(d->FindString("emoji")) ?: @"✨";
        NSMutableArray<NSString*>* hexes = [NSMutableArray array];
        if (const base::ListValue* points = d->FindList("bg_points")) {
          for (const base::Value& pv : *points) {
            NSString* hex = NS(pv.GetIfString());
            if (hex.length && hexes.count < 3) {
              [hexes addObject:hex];
            }
          }
        } else if (int legacy = d->FindInt("color").value_or(0); legacy > 0) {
          // Pre-background saves: the accent colour becomes a flat background.
          NSColor* c = XNSpaceColorForIndex(legacy);
          if (c) {
            [hexes addObject:XNHexStringForColor(c)];
          }
        }
        space.backgroundHexes = hexes;
        space.patternID = XNCleanPatternID(NS(d->FindString("bg_pattern")));
        space.patternOpacity = XNCleanPatternOpacity(
            d->FindDouble("bg_pattern_opacity").value_or(0.75));
        space.glassLevel =
            XNCleanGlassLevel(d->FindDouble("glass_level").value_or(0.75));
        // "panel_blur", not the retired "bg_blur" (which blurred the
        // background itself and stays ignored).
        space.panelBlur =
            XNCleanPanelBlur(d->FindDouble("panel_blur").value_or(0.75));
        space.pinnedCollapsed = d->FindBool("pinned_collapsed").value_or(false);
        [spaces addObject:space];
        maxID = std::max(maxID, space.identifier);
      }
    }
    if (spaces.count) {
      [_spaces setArray:spaces];
      _nextSpaceID = std::max<NSInteger>(
          maxID, root->FindInt("next_space_id").value_or(0));
      NSInteger current = root->FindInt("current_space_id").value_or(0);
      _currentSpaceID =
          [self spaceWithID:current] ? current : spaces.firstObject.identifier;
    }
    // Folders.
    if (const base::ListValue* list = root->FindList("folders")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        NSString* fid = d ? NS(d->FindString("id")) : nil;
        if (!fid.length || [self folderWithID:fid]) {
          continue;
        }
        XNStoredFolder* folder = [[XNStoredFolder alloc] init];
        folder.identifier = fid;
        folder.name = NS(d->FindString("name")) ?: @"Folder";
        folder.spaceID = d->FindInt("space").value_or(0);
        folder.parentID = NS(d->FindString("parent"));
        folder.collapsed = d->FindBool("collapsed").value_or(false);
        if (folder.spaceID && ![self spaceWithID:folder.spaceID]) {
          continue;
        }
        [_folders addObject:folder];
      }
    }
    // Favorites (before the ones made since startup, if any).
    // Per space (version 3); version 2 and older had one global list: it
    // goes to the first space, any favorite of an unknown space too.
    NSMutableArray<XNStoredItem*>* favorites = [NSMutableArray array];
    NSMutableDictionary<NSNumber*, NSNumber*>* perSpace = [NSMutableDictionary dictionary];
    if (const base::ListValue* list = root->FindList("favorites")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        XNStoredItem* item = d ? [self itemFromDict:*d] : nil;
        if (!item || [self favoriteWithID:item.identifier]) {
          continue;
        }
        if (version < 3 || ![self spaceWithID:item.spaceID]) {
          item.spaceID = _spaces.firstObject.identifier;
        }
        NSNumber* key = @(item.spaceID);
        if (perSpace[key].unsignedIntegerValue >= (NSUInteger)kXNMaxFavorites) {
          continue;
        }
        perSpace[key] = @(perSpace[key].unsignedIntegerValue + 1);
        item.pinned = NO;
        [favorites addObject:item];
      }
    }
    [favorites addObjectsFromArray:_favorites];
    [_favorites setArray:favorites];
    // Tabs, unowned (the first window adopts them). Tabs opened since
    // startup (before the file was read) follow them in the start space.
    NSMutableArray<XNStoredItem*>* tabs = [NSMutableArray array];
    if (version < 2) {
      if (const base::DictValue* records = root->FindDict("tabs")) {
        [tabs addObjectsFromArray:[self migratedV1Tabs:*records]];
      }
    } else if (const base::ListValue* list = root->FindList("tabs")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        XNStoredItem* item = d ? [self itemFromDict:*d] : nil;
        if (item && tabs.count < kMaxTabs) {
          [tabs addObject:item];
        }
      }
    }
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    NSMutableArray<XNStoredItem*>* kept = [NSMutableArray array];
    for (XNStoredItem* item in tabs) {
      if ([seen containsObject:item.identifier] ||
          [self favoriteWithID:item.identifier] ||
          [self tabWithID:item.identifier]) {
        continue;  // Ids are unique across favorites and tabs.
      }
      [seen addObject:item.identifier];
      if (![self spaceWithID:item.spaceID]) {
        item.spaceID = _currentSpaceID;
      }
      [kept addObject:item];
    }
    for (XNStoredItem* item in _tabs) {
      item.spaceID = _currentSpaceID;
    }
    [kept addObjectsFromArray:_tabs];
    [_tabs setArray:kept];
    // Folder references that went away.
    for (NSArray<XNStoredItem*>* list in @[ _favorites, _tabs ]) {
      for (XNStoredItem* item in list) {
        if (item.folderID && ![self folderWithID:item.folderID]) {
          item.folderID = nil;
        }
      }
    }
    // Archive.
    NSMutableArray<XNStoredArchivedTab*>* archive = [NSMutableArray array];
    if (const base::ListValue* list = root->FindList("archive")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        NSString* url = d ? NS(d->FindString("url")) : nil;
        if (!url.length) {
          continue;
        }
        XNStoredArchivedTab* tab = [[XNStoredArchivedTab alloc] init];
        tab.url = url;
        tab.title = NS(d->FindString("title")) ?: url;
        tab.faviconURL = NS(d->FindString("favicon_url"));
        tab.faviconPNG = GetPNG(*d);
        tab.date = GetDate(*d, "time");
        tab.spaceID = d->FindInt("space").value_or(0);
        [archive addObject:tab];
      }
    }
    [_archive addObjectsFromArray:archive];
    if (version < 3) {
      [self setNeedsSave];  // Rewrite as version 3.
    }
  }
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNProfileStateDidLoadNotification
                    object:self];
  [self changed];
}

- (XNStoredSpace*)spaceIn:(NSArray<XNStoredSpace*>*)spaces
                   withID:(NSInteger)identifier {
  for (XNStoredSpace* space in spaces) {
    if (space.identifier == identifier) {
      return space;
    }
  }
  return nil;
}

@end

namespace xenon {

void PrepareProfileState(Profile* profile) {
  if (profile) {
    [XNProfileState stateForProfile:profile];
  }
}

std::string NewItemID() {
  return base::Uuid::GenerateRandomV4().AsLowercaseString();
}

}  // namespace xenon
