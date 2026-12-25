// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "base/base64.h"
#include "base/files/file_enumerator.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/files/important_file_writer.h"
#include "base/json/json_reader.h"
#include "base/logging.h"
#include "base/json/json_writer.h"
#include "base/memory/raw_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/stringprintf.h"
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
// 4: one space, the profile's (Spaces are profiles). Older files are bound
//    to it on read (see the header).
constexpr int kVersion = 4;
// Larger favicon PNGs are not kept (the encoder makes ~1-3 KB ones).
constexpr NSUInteger kMaxFaviconBytes = 24 * 1024;

std::string Str(NSString* s) {
  return s ? base::SysNSStringToUTF8(s) : std::string();
}

NSString* NS(const std::string* s) {
  return s ? base::SysUTF8ToNSString(*s) : nil;
}

// An unparsable `Xenon State` is copied to `Xenon State.corrupt-<timestamp>`
// before the next save overwrites it (at most kMaxCorruptBackups are kept, the
// newest). Runs on the state's own sequence, so it is done before any write.
constexpr size_t kMaxCorruptBackups = 3;
constexpr base::FilePath::CharType kCorruptPrefix[] =
    FILE_PATH_LITERAL("Xenon State.corrupt-");

void KeepCorruptStateFile(const base::FilePath& path) {
  const base::Time::Exploded t = [] {
    base::Time::Exploded e;
    base::Time::Now().UTCExplode(&e);
    return e;
  }();
  const std::string stamp = base::StringPrintf(
      "%04d%02d%02d-%02d%02d%02d-%03d", t.year, t.month, t.day_of_month,
      t.hour, t.minute, t.second, t.millisecond);
  const base::FilePath dir = path.DirName();
  const base::FilePath backup =
      dir.Append(std::string(base::FilePath(kCorruptPrefix).AsUTF8Unsafe()) + stamp);
  if (!base::CopyFile(path, backup)) {
    LOG(WARNING) << "Xenon: could not back up the unreadable state file " << path;
    return;
  }
  LOG(WARNING) << "Xenon: " << path.BaseName()
               << " is unreadable; kept a copy as " << backup.BaseName();
  // Newest three only (the time stamp sorts by age).
  std::vector<base::FilePath> backups;
  base::FileEnumerator files(dir, false, base::FileEnumerator::FILES,
                             std::string(base::FilePath(kCorruptPrefix).AsUTF8Unsafe()) + "*");
  for (base::FilePath f = files.Next(); !f.empty(); f = files.Next()) {
    backups.push_back(f);
  }
  std::sort(backups.begin(), backups.end());
  while (backups.size() > kMaxCorruptBackups) {
    base::DeleteFile(backups.front());
    backups.erase(backups.begin());
  }
}

// Parse once on the file sequence. Keep the backup ahead of any queued save.
std::optional<base::DictValue> ReadStateFile(const base::FilePath& path) {
  std::string data;
  if (!base::ReadFileToString(path, &data) || data.empty()) return std::nullopt;
  auto root = base::JSONReader::ReadDict(data, base::JSON_PARSE_RFC);
  if (!root) KeepCorruptStateFile(path);
  return root;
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

// Every profile's state file is read and written on this one sequence, so
// the registry's migration (xenon::SplitSharedProfileStates) is done before
// any state is read.
scoped_refptr<base::SequencedTaskRunner> StateTaskRunner() {
  static base::NoDestructor<scoped_refptr<base::SequencedTaskRunner>> runner(
      base::ThreadPool::CreateSequencedTaskRunner(
          {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
           base::TaskShutdownBehavior::BLOCK_SHUTDOWN}));
  return *runner;
}

// Space |id|'s part of state file |root| (its space and every record that
// names it) as a version 4 file; nullopt when |root| has no such space.
std::optional<std::string> SeedOf(const base::DictValue& root, int id) {
  base::DictValue seed;
  seed.Set("version", kVersion);
  for (const char* key : {"spaces", "folders", "favorites", "tabs", "archive"}) {
    const char* id_key = std::string_view(key) == "spaces" ? "id" : "space";
    base::ListValue kept;
    if (const base::ListValue* list = root.FindList(key)) {
      for (const base::Value& v : *list) {
        if (v.is_dict() && v.GetDict().FindInt(id_key) == id) {
          kept.Append(v.Clone());
        }
      }
    }
    if (std::string_view(key) == "spaces" && kept.empty()) {
      return std::nullopt;
    }
    seed.Set(key, std::move(kept));
  }
  return base::WriteJson(seed);
}

XNProfileStateLoadHook g_load_hook = nil;

}  // namespace

@implementation XNStoredSpace {
  NSArray<NSColor*>* _backgroundPoints;
}

// Shared by windows and sidebar previews. Resolve colors only when the stored
// palette changes, never on a title, audio or progress update.
- (void)setBackgroundHexes:(NSArray<NSString*>*)hexes {
  if ([_backgroundHexes isEqualToArray:hexes]) return;
  _backgroundHexes = [hexes copy];
  _backgroundPoints = nil;
}

- (NSArray<NSColor*>*)backgroundPoints {
  if (!_backgroundPoints) {
    NSMutableArray* points = [NSMutableArray arrayWithCapacity:3];
    for (NSString* hex in _backgroundHexes) {
      if (NSColor* color = XNColorFromHexString(XNMigratedSpaceHex(hex))) [points addObject:color];
      if (points.count == 3) break;
    }
    _backgroundPoints = [points copy];
  }
  return _backgroundPoints;
}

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

@implementation XNStoredItem {
  NSImage* _faviconImage;
  BOOL _decoded;
}

- (instancetype)init {
  return [self initWithIdentifier:base::SysUTF8ToNSString(xenon::NewItemID())];
}

- (instancetype)initWithIdentifier:(NSString*)identifier {
  if ((self = [super init])) {
    _identifier = [identifier copy];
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
- (void)applyLoadedState:(const std::optional<base::DictValue>&)root;
- (void)holderGone;
@end

namespace {

template <class Record>
Record* FindRecord(NSArray<Record*>* records, NSString* identifier) {
  if (!identifier.length) return nil;
  for (Record* record in records) {
    if ([record.identifier isEqualToString:identifier]) return record;
  }
  return nil;
}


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
    runner_ = StateTaskRunner();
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
        base::BindOnce(^(std::optional<base::DictValue> root) {
          [weak applyLoadedState:root];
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
}

+ (void)setLoadHook:(XNProfileStateLoadHook)hook {
  g_load_hook = [hook copy];
}

+ (XNProfileState*)existingStateForProfile:(Profile*)profile {
  auto* holder =
      profile ? static_cast<StateHolder*>(profile->GetUserData(kStateUserDataKey))
              : nullptr;
  return holder ? holder->state() : nil;
}

+ (XNProfileState*)stateForProfile:(Profile*)profile {
  auto* holder =
      static_cast<StateHolder*>(profile->GetUserData(kStateUserDataKey));
  if (holder) {
    return holder->state();
  }
  BOOL persistent = !profile->IsOffTheRecord() && !profile->IsGuestSession();
  XNProfileState* state = [[XNProfileState alloc] initPersistent:persistent];
  if (persistent) {
    state->_profileDir =
        base::SysUTF8ToNSString(profile->GetPath().BaseName().AsUTF8Unsafe());
    // Bound before the file is read: the read keeps this Space's records.
    // Creating the registry also queues its migration ahead of the read.
    state->_space.identifier = [XNSpaceRegistry.shared spaceForProfile:profile].identifier;
  } else {
    // Private windows (incognito / guest): the space's name is the "Private"
    // / "Guest" label in the sidebar header.
    state->_space.name = profile->IsGuestSession() ? @"Guest" : @"Private";
    state->_space.emoji = profile->IsGuestSession() ? @"👤" : @"🕶️";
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
    _folders = [NSMutableArray array];
    _favorites = [NSMutableArray array];
    _tabs = [NSMutableArray array];
    _archive = [NSMutableArray array];
    _windowModels = [NSHashTable weakObjectsHashTable];
    _space = [self homeSpaceWithID:1];
  }
  return self;
}

- (XNStoredSpace*)homeSpaceWithID:(NSInteger)identifier {
  XNStoredSpace* home = [[XNStoredSpace alloc] init];
  home.identifier = identifier;
  home.name = @"Home";
  home.emoji = @"🏠";
  // A fresh profile's first Space starts with the default colour; Spaces read
  // from a saved state keep whatever they saved (including none).
  home.backgroundHexes = @[ XNHexStringForColor(XNDefaultSpaceColor()) ];
  return home;
}

- (void)holderGone {
  _holder = nullptr;
}

- (XNFolder*)folderWithID:(NSString*)identifier {
  return FindRecord<XNFolder>(_folders, identifier);
}

- (XNStoredItem*)favoriteWithID:(NSString*)identifier {
  return FindRecord<XNStoredItem>(_favorites, identifier);
}

- (XNStoredItem*)tabWithID:(NSString*)identifier {
  return FindRecord<XNStoredItem>(_tabs, identifier);
}

- (void)changed {
  while (_archive.count > kXNMaxArchivedTabs) {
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
  [_folders removeAllObjects];
  [_favorites removeAllObjects];
  [_tabs removeAllObjects];
  [_archive removeAllObjects];
  _space = [self homeSpaceWithID:_space.identifier];
  [self changed];
}

- (NSString*)serializedForTesting {
  return base::SysUTF8ToNSString([self serialized]);
}

- (void)loadSerializedForTesting:(NSString*)json {
  [_folders removeAllObjects];
  [_favorites removeAllObjects];
  [_tabs removeAllObjects];
  [_archive removeAllObjects];
  _loaded = NO;
  [self applyLoadedState:base::JSONReader::ReadDict(Str(json), base::JSON_PARSE_RFC)];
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
  d.Set("space", static_cast<int>(_space.identifier));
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
  root.Set("spaces", base::ListValue().Append(xenon::SpaceToDict(_space)));
  base::ListValue folders;
  for (XNFolder* folder in _folders) {
    base::DictValue d;
    d.Set("id", Str(folder.identifier));
    d.Set("name", Str(folder.name));
    d.Set("space", folder.inFavorites ? 0 : static_cast<int>(_space.identifier));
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
    d.Set("space", static_cast<int>(_space.identifier));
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
  XNStoredItem* item = [[XNStoredItem alloc] initWithIdentifier:identifier];
  item.url = url;
  item.title = NS(d.FindString("title")) ?: url;
  item.faviconURL = NS(d.FindString("favicon_url"));
  item.faviconPNG = GetPNG(d);
  item.pinned = d.FindBool("pinned").value_or(false);
  item.folderID = NS(d.FindString("folder"));
  item.lastActive = GetDate(d, "last_active");
  return item;
}

// Version 1 tab records: {id: {space, pinned, favorite, url, title, order}}.
// They only made sense with Chromium's session restore, so only pinned tabs
// (which version 1 reopened on every start) are kept, by space and order.
- (NSArray<XNStoredItem*>*)migratedV1Tabs:(const base::DictValue&)records {
  NSMutableArray<XNStoredItem*>* items = [NSMutableArray array];
  NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* order = [NSMutableDictionary dictionary];
  for (const auto [key, v] : records) {
    const base::DictValue* d = v.GetIfDict();
    NSString* url = d ? NS(d->FindString("url")) : nil;
    if (!d || !d->FindBool("pinned").value_or(false) || !url.length ||
        d->FindString("favorite") || key.empty() || key.size() > 64) {
      continue;
    }
    XNStoredItem* item = [[XNStoredItem alloc] initWithIdentifier:base::SysUTF8ToNSString(key)];
    item.url = url;
    item.title = NS(d->FindString("title")) ?: url;
    item.pinned = YES;
    item.lastActive = GetDate(*d, "seen");
    order[item.identifier] = @[ @(d->FindInt("space").value_or(0)), @(d->FindInt("order").value_or(0)) ];
    [items addObject:item];
  }
  [items sortUsingComparator:^NSComparisonResult(XNStoredItem* a, XNStoredItem* b) {
    NSArray<NSNumber*>* x = order[a.identifier];
    NSArray<NSNumber*>* y = order[b.identifier];
    NSComparisonResult bySpace = [x[0] compare:y[0]];
    return bySpace != NSOrderedSame ? bySpace : [x[1] compare:y[1]];
  }];
  return items;
}

- (void)applyLoadedState:(const std::optional<base::DictValue>&)root {
  if (_loaded) {
    return;
  }
  _loaded = YES;
  if (root) {
    const int version = root->FindInt("version").value_or(1);
    // The file's space that is this state's: the bound one of a file with
    // registry ids (its other spaces moved to their own profiles), else the
    // first, into which the file's other spaces fold (an unmarked file, or
    // registry ids the registry no longer knows).
    BOOL bound = version >= 4 || root->FindBool("bound").value_or(false);
    XNStoredSpace* first = nil;
    XNStoredSpace* kept = nil;
    if (const base::ListValue* list = root->FindList("spaces")) {
      for (const base::Value& v : *list) {
        XNStoredSpace* space = v.is_dict() ? xenon::SpaceFromDict(v.GetDict()) : nil;
        first = first ?: space;
        if (!kept && space.identifier == _space.identifier) {
          kept = space;
        }
      }
    }
    if (!bound || !kept) {
      bound = NO;
      kept = first;
    }
    const NSInteger fileID = kept.identifier;
    const NSInteger own = _space.identifier ?: (fileID ?: 1);
    if (kept) {
      kept.profileDir = nil;
      _space = kept;
    }
    _space.identifier = own;
    BOOL (^mine)(NSInteger) = ^BOOL(NSInteger sid) {
      return !bound || (fileID && sid == fileID);
    };
    // Folders (space 0: the favorites area). Include records made during startup.
    NSMutableDictionary<NSString*, XNFolder*>* folders = [NSMutableDictionary dictionary];
    for (XNFolder* folder in _folders) folders[folder.identifier] = folder;
    if (const base::ListValue* list = root->FindList("folders")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        NSString* fid = d ? NS(d->FindString("id")) : nil;
        const NSInteger sid = d ? d->FindInt("space").value_or(0) : 0;
        if (!fid.length || folders[fid] || (sid && !mine(sid))) {
          continue;
        }
        XNFolder* folder = [[XNFolder alloc] init];
        folder.identifier = fid;
        folder.name = NS(d->FindString("name")) ?: @"Folder";
        folder.inFavorites = sid == 0;
        folder.parentID = NS(d->FindString("parent"));
        folder.collapsed = d->FindBool("collapsed").value_or(false);
        folders[fid] = folder;
        [_folders addObject:folder];
      }
    }
    // A parent cycle leaves a whole branch unreachable from the sidebar.
    // Mark each chain by its start so shared ancestors are only walked once.
    NSMutableDictionary<NSString*, XNFolder*>* visited = [NSMutableDictionary dictionary];
    for (XNFolder* start in _folders) {
      XNFolder* node = start;
      while (node.parentID && !visited[node.identifier]) {
        visited[node.identifier] = start;
        XNFolder* parent = folders[node.parentID];
        if (!parent || parent.inFavorites != node.inFavorites || visited[parent.identifier] == start) {
          node.parentID = nil;
          break;
        }
        node = parent;
      }
    }

    // Favorites (before the ones made since startup, if any). Version 2 and
    // older had one global list: it is this space's.
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    for (XNStoredItem* item in _favorites) [seen addObject:item.identifier];
    NSMutableArray<XNStoredItem*>* favorites = [NSMutableArray array];
    if (const base::ListValue* list = root->FindList("favorites")) {
      for (const base::Value& v : *list) {
        if (favorites.count >= (NSUInteger)kXNMaxFavorites) break;
        const base::DictValue* d = v.GetIfDict();
        if (!d || (version >= 3 && !mine(d->FindInt("space").value_or(0)))) continue;
        XNStoredItem* item = [self itemFromDict:*d];
        if (!item || [seen containsObject:item.identifier]) continue;
        [seen addObject:item.identifier];
        item.pinned = NO;
        [favorites addObject:item];
      }
    }
    [favorites addObjectsFromArray:_favorites];
    [_favorites setArray:favorites];
    // Tabs, unowned (the first window adopts them), then the tabs opened
    // since startup (before the file was read).
    NSMutableArray<XNStoredItem*>* tabs = [NSMutableArray array];
    auto keepTab = [&](XNStoredItem* item) {
      if (!item || [seen containsObject:item.identifier]) return;
      [seen addObject:item.identifier];
      [tabs addObject:item];
    };
    if (version < 2) {
      if (const base::DictValue* records = root->FindDict("tabs")) {
        for (XNStoredItem* item in [self migratedV1Tabs:*records]) keepTab(item);
      }
    } else if (const base::ListValue* list = root->FindList("tabs")) {
      for (const base::Value& v : *list) {
        if (tabs.count >= kXNMaxStoredTabs) break;
        const base::DictValue* d = v.GetIfDict();
        if (d && mine(d->FindInt("space").value_or(0))) keepTab([self itemFromDict:*d]);
      }
    }
    for (XNStoredItem* item in _tabs) keepTab(item);
    [_tabs setArray:tabs];
    // Folder references that went away.
    for (NSArray<XNStoredItem*>* list in @[ _favorites, _tabs ]) {
      for (XNStoredItem* item in list) {
        if (item.folderID && !folders[item.folderID]) {
          item.folderID = nil;
        }
      }
    }
    // Archive (space 0: unknown, kept).
    if (const base::ListValue* list = root->FindList("archive")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        NSString* url = d ? NS(d->FindString("url")) : nil;
        const NSInteger sid = d ? d->FindInt("space").value_or(0) : 0;
        if (!url.length || (sid && !mine(sid))) {
          continue;
        }
        XNStoredArchivedTab* tab = [[XNStoredArchivedTab alloc] init];
        tab.url = url;
        tab.title = NS(d->FindString("title")) ?: url;
        tab.faviconURL = NS(d->FindString("favicon_url"));
        tab.faviconPNG = GetPNG(*d);
        tab.date = GetDate(*d, "time");
        [_archive addObject:tab];
      }
    }
    if (version < kVersion) {
      [self setNeedsSave];  // Rewrite as one space.
    }
  }
  if (_persistent && g_load_hook) {
    g_load_hook(self);
  }
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNProfileStateDidLoadNotification
                    object:self];
  [self changed];
}

@end

namespace xenon {

void PrepareProfileState(Profile* profile) {
  if (profile) {
    [XNProfileState stateForProfile:profile];
  }
}

bool ReadStateFileForTesting(const base::FilePath& path) {
  return ReadStateFile(path).has_value();
}

std::string NewItemID() {
  return base::Uuid::GenerateRandomV4().AsLowercaseString();
}

void SplitSharedProfileStates(std::vector<StateSplit> splits) {
  StateTaskRunner()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](std::vector<StateSplit> splits) {
                       for (const StateSplit& split : splits) {
                         const base::FilePath to = split.to.Append(kStateFileName);
                         std::string data;
                         if (base::PathExists(to) ||
                             !base::ReadFileToString(split.from.Append(kStateFileName), &data)) {
                           continue;  // Done by an earlier run, or nothing to move.
                         }
                         std::optional<base::DictValue> root =
                             base::JSONReader::ReadDict(data, base::JSON_PARSE_RFC);
                         std::optional<std::string> seed =
                             root ? SeedOf(*root, split.space_id) : std::nullopt;
                         if (seed && base::CreateDirectory(split.to)) {
                           base::WriteFile(to, *seed);
                         }
                       }
                     },
                     std::move(splits)));
}

base::DictValue SpaceToDict(XNStoredSpace* space) {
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
    d.Set("bg_seed", static_cast<int>(space.backgroundSeed));
  }
  d.Set("glass_level", static_cast<double>(space.glassLevel));
  d.Set("panel_blur", static_cast<double>(space.panelBlur));
  if (NSString* text = XNSpaceTextStyleName(space.textStyle)) {
    d.Set("text_style", Str(text));
  }
  d.Set("pinned_collapsed", static_cast<bool>(space.pinnedCollapsed));
  if (space.profileDir.length) {
    d.Set("profile", Str(space.profileDir));
  }
  return d;
}

XNStoredSpace* SpaceFromDict(const base::DictValue& d) {
  std::optional<int> sid = d.FindInt("id");
  if (!sid || *sid <= 0) {
    return nil;
  }
  XNStoredSpace* space = [[XNStoredSpace alloc] init];
  space.identifier = *sid;
  space.name = NS(d.FindString("name")) ?: @"Space";
  space.emoji = NS(d.FindString("emoji")) ?: @"✨";
  NSMutableArray<NSString*>* hexes = [NSMutableArray array];
  if (const base::ListValue* points = d.FindList("bg_points")) {
    for (const base::Value& pv : *points) {
      NSString* hex = NS(pv.GetIfString());
      if (hex.length && hexes.count < 3) {
        [hexes addObject:XNMigratedSpaceHex(hex)];
      }
    }
  } else if (int legacy = d.FindInt("color").value_or(0); legacy > 0) {
    // Pre-background saves: the accent colour becomes a flat background.
    NSColor* c = XNSpaceColorForIndex(legacy);
    if (c) {
      [hexes addObject:XNHexStringForColor(c)];
    }
  }
  space.backgroundHexes = hexes;
  space.patternID = XNCleanPatternID(NS(d.FindString("bg_pattern")));
  space.patternOpacity =
      XNCleanPatternOpacity(d.FindDouble("bg_pattern_opacity").value_or(0.75));
  // Saved before I9 (no "bg_seed"): seed 0 keeps the old tiled pattern until
  // the owner shuffles or picks another style.
  space.backgroundSeed = XNCleanBackgroundSeed(d.FindInt("bg_seed").value_or(0));
  space.glassLevel = XNCleanGlassLevel(d.FindDouble("glass_level").value_or(0.75));
  // "panel_blur", not the retired "bg_blur" (which blurred the background
  // itself and stays ignored).
  space.panelBlur = XNCleanPanelBlur(d.FindDouble("panel_blur").value_or(0.75));
  space.textStyle = XNSpaceTextStyleFromName(NS(d.FindString("text_style")));
  space.pinnedCollapsed = d.FindBool("pinned_collapsed").value_or(false);
  NSString* profile = NS(d.FindString("profile"));
  space.profileDir = profile.length ? profile : nil;
  return space;
}

}  // namespace xenon
