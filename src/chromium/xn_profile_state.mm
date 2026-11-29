// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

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

std::string ReadStateFile(const base::FilePath& path) {
  std::string data;
  if (!base::ReadFileToString(path, &data)) {
    return std::string();
  }
  if (!data.empty() && !base::JSONReader::ReadDict(data, base::JSON_PARSE_RFC)) {
    KeepCorruptStateFile(path);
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

// The split's safety copy of a state file written before spaces were
// profiles. Never overwritten (the first, oldest copy is the one to keep).
constexpr base::FilePath::CharType kBackupFileName[] =
    FILE_PATH_LITERAL("Xenon State.pre-spaces-backup");

void BackupStateFile(const base::FilePath& dir) {
  const base::FilePath from = dir.Append(kStateFileName);
  const base::FilePath to = dir.Append(kBackupFileName);
  if (base::PathExists(from) && !base::PathExists(to)) {
    base::CopyFile(from, to);
  }
}

// A split-off space's seed: a new profile directory holding only its
// `Xenon State` (the profile itself is created later, by the registry).
void WriteSeedState(const base::FilePath& dir, const std::string& json) {
  if (!base::CreateDirectory(dir)) {
    return;
  }
  const base::FilePath file = dir.Append(kStateFileName);
  if (!base::PathExists(file)) {
    base::WriteFile(file, json);
  }
}

// A moved Space's seed (see -writeSeedOfSpace:...): true when the directory
// now holds a state file of its own and it is ours.
bool WriteNewSeedState(const base::FilePath& dir, const std::string& json) {
  if (!base::CreateDirectory(dir)) {
    return false;
  }
  const base::FilePath file = dir.Append(kStateFileName);
  if (base::PathExists(file)) {
    return false;  // Never someone else's state.
  }
  return base::WriteFile(file, json);
}

XNProfileStateLoadHook g_load_hook = nil;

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
  scoped_refptr<base::SequencedTaskRunner> runner() const { return runner_; }
  const base::FilePath& path() const { return path_; }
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
  NSMutableArray<XNStoredSpace*>* _migratedSpaces;
  // Set while -loadSerializedForTesting: applies data: never split.
  BOOL _noSplit;
  // Registry ids of the Spaces this profile backs (xn_space_registry.h).
  NSArray<NSNumber*>* _boundSpaceIDs;
  // The spaces carry registry ids already: the file was marked "bound", or
  // the state was bound in this run (see -rebind).
  BOOL _bound;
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
  if (persistent) {
    [XNSpaceRegistry shared];  // Its load hook binds the state to its Space.
  }
  XNProfileState* state = [[XNProfileState alloc] initPersistent:persistent];
  if (persistent) {
    state->_profileDir =
        base::SysUTF8ToNSString(profile->GetPath().BaseName().AsUTF8Unsafe());
  }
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
    _migratedSpaces = [NSMutableArray array];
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

- (NSArray<XNStoredSpace*>*)migratedSpaces {
  return _migratedSpaces;
}

- (void)clearMigratedSpaces {
  if (_migratedSpaces.count) {
    [_migratedSpaces removeAllObjects];
    [self setNeedsSave];
  }
}

- (NSInteger)boundSpaceID {
  return _boundSpaceIDs.count ? _boundSpaceIDs.firstObject.integerValue : 0;
}

- (void)setBoundSpaceID:(NSInteger)boundSpaceID {
  self.boundSpaceIDs = boundSpaceID > 0 ? @[ @(boundSpaceID) ] : @[];
}

- (NSArray<NSNumber*>*)boundSpaceIDs {
  return _boundSpaceIDs ?: @[];
}

- (void)setBoundSpaceIDs:(NSArray<NSNumber*>*)ids {
  NSMutableArray<NSNumber*>* clean = [NSMutableArray array];
  for (NSNumber* n in ids) {
    if (n.integerValue > 0 && ![clean containsObject:n]) {
      [clean addObject:@(n.integerValue)];
    }
  }
  _boundSpaceIDs = [clean copy];
  if (_boundSpaceIDs.count) {
    [self rebind];
  }
}

// Makes the state's spaces the registry's Spaces of this profile
// (|_boundSpaceIDs|, see the header), moving or dropping every record with
// its space.
- (void)rebind {
  NSArray<NSNumber*>* ids = _boundSpaceIDs;
  if (!ids.count || !_spaces.count) {
    return;
  }
  const NSInteger primary = ids.firstObject.integerValue;
  NSMutableArray<XNStoredSpace*>* strays = [NSMutableArray array];
  NSMutableSet<NSNumber*>* present = [NSMutableSet set];
  for (XNStoredSpace* space in _spaces) {
    if ([ids containsObject:@(space.identifier)]) {
      [present addObject:@(space.identifier)];
    } else {
      [strays addObject:space];
    }
  }
  NSMutableArray<NSNumber*>* missing = [NSMutableArray array];
  for (NSNumber* sid in ids) {
    if (![present containsObject:sid]) {
      [missing addObject:sid];
    }
  }
  // Old space id -> new space id; dropped space ids.
  NSMutableDictionary<NSNumber*, NSNumber*>* remap = [NSMutableDictionary dictionary];
  NSMutableSet<NSNumber*>* dropped = [NSMutableSet set];
  NSMutableDictionary<NSNumber*, XNStoredSpace*>* renamed = [NSMutableDictionary dictionary];
  if (_bound && present.count) {
    // Removed from this profile while it was not loaded (or just now).
    for (XNStoredSpace* stray in strays) {
      [dropped addObject:@(stray.identifier)];
    }
  } else {
    for (NSUInteger i = 0; i < strays.count; ++i) {
      if (i < missing.count) {
        remap[@(strays[i].identifier)] = missing[i];
        renamed[missing[i]] = strays[i];
      } else {
        remap[@(strays[i].identifier)] = @(primary);
      }
    }
  }
  // Where a record of space |sid| goes: -1 = dropped.
  NSInteger (^target)(NSInteger) = ^NSInteger(NSInteger sid) {
    if ([dropped containsObject:@(sid)]) {
      return -1;
    }
    if (NSNumber* to = remap[@(sid)]) {
      return to.integerValue;
    }
    return [ids containsObject:@(sid)] ? sid : primary;
  };
  BOOL changed = NO;
  if (dropped.count && !_removedItemIDs) {
    _removedItemIDs = [NSMutableSet set];
  }
  for (NSMutableArray<XNStoredItem*>* list in @[ _favorites, _tabs ]) {
    for (XNStoredItem* item in [list copy]) {
      const NSInteger to = target(item.spaceID);
      if (to < 0) {
        [_removedItemIDs addObject:item.identifier];
        [list removeObjectIdenticalTo:item];
        changed = YES;
      } else if (to != item.spaceID) {
        item.spaceID = to;
        changed = YES;
      }
    }
  }
  for (XNStoredFolder* folder in [_folders copy]) {
    if (!folder.spaceID) {
      continue;  // The favorites area.
    }
    const NSInteger to = target(folder.spaceID);
    if (to < 0) {
      [_folders removeObjectIdenticalTo:folder];
      changed = YES;
    } else if (to != folder.spaceID) {
      folder.spaceID = to;
      changed = YES;
    }
  }
  for (XNStoredArchivedTab* tab in [_archive copy]) {
    if (!tab.spaceID) {
      continue;  // Unknown space: kept.
    }
    const NSInteger to = target(tab.spaceID);
    if (to < 0) {
      [_archive removeObjectIdenticalTo:tab];
      changed = YES;
    } else if (to != tab.spaceID) {
      tab.spaceID = to;
      changed = YES;
    }
  }
  // The spaces, in registry order.
  NSMutableArray<XNStoredSpace*>* spaces = [NSMutableArray array];
  for (NSNumber* sid in ids) {
    XNStoredSpace* space = [self spaceWithID:sid.integerValue];
    if (![present containsObject:sid]) {
      space = renamed[sid];
      if (!space) {
        space = [[XNStoredSpace alloc] init];
        space.name = @"Space";
        space.emoji = @"✨";
      }
      space.identifier = sid.integerValue;
      changed = YES;
    }
    [spaces addObject:space];
  }
  if (![spaces isEqualToArray:_spaces]) {
    changed = YES;
  }
  [_spaces setArray:spaces];
  const NSInteger current = target(_currentSpaceID);
  _currentSpaceID = current > 0 && [self spaceWithID:current] ? current : primary;
  for (NSNumber* sid in ids) {
    _nextSpaceID = std::max(_nextSpaceID, sid.integerValue);
  }
  _bound = YES;
  if (changed && _loaded) {
    if (dropped.count) {
      [self changed];  // Windows of the profile close the dropped pages.
    } else {
      [self setNeedsSave];
    }
  }
}

// A file from before spaces were profiles: the first space stays here; every
// other one (with its tab items, pins, folders, favorites and archive) is
// written as the seed state of a new profile directory, after a backup of
// the file. The registry turns |_migratedSpaces| into spaces and creates
// their profiles. Cookies, logins and history stay with this profile.
- (void)splitExtraSpaces {
  if (!_holder || !_holder->runner() || _spaces.count < 2) {
    return;
  }
  const base::FilePath profileDir = _holder->path().DirName();
  const base::FilePath userDataDir = profileDir.DirName();
  scoped_refptr<base::SequencedTaskRunner> runner = _holder->runner();
  runner->PostTask(FROM_HERE, base::BindOnce(&BackupStateFile, profileDir));
  NSArray<XNStoredSpace*>* extras =
      [_spaces subarrayWithRange:NSMakeRange(1, _spaces.count - 1)];
  for (XNStoredSpace* extra in extras) {
    const NSInteger sid = extra.identifier;
    XNProfileState* seed = [[XNProfileState alloc] initPersistent:NO];
    [seed->_spaces setArray:@[ extra ]];
    seed->_currentSpaceID = sid;
    seed->_nextSpaceID = sid;
    for (XNStoredItem* item in [_favorites copy]) {
      if (item.spaceID == sid) {
        [seed->_favorites addObject:item];
        [_favorites removeObjectIdenticalTo:item];
      }
    }
    for (XNStoredItem* item in [_tabs copy]) {
      if (item.spaceID == sid) {
        item.owner = nil;
        item.active = NO;
        [seed->_tabs addObject:item];
        [_tabs removeObjectIdenticalTo:item];
      }
    }
    for (XNStoredFolder* folder in [_folders copy]) {
      if (folder.spaceID == sid) {
        [seed->_folders addObject:folder];
        [_folders removeObjectIdenticalTo:folder];
      }
    }
    for (XNStoredArchivedTab* tab in [_archive copy]) {
      if (tab.spaceID == sid) {
        [seed->_archive addObject:tab];
        [_archive removeObjectIdenticalTo:tab];
      }
    }
    std::string hex = xenon::NewItemID().substr(0, 8);
    NSString* dir = [NSString stringWithFormat:@"Space %s", hex.c_str()];
    runner->PostTask(
        FROM_HERE,
        base::BindOnce(&WriteSeedState,
                       userDataDir.Append(base::FilePath::FromUTF8Unsafe(Str(dir))),
                       [seed serialized]));
    XNStoredSpace* record = xenon::SpaceFromDict(xenon::SpaceToDict(extra));
    record.profileDir = dir;
    [_migratedSpaces addObject:record];
  }
  [_spaces removeObjectsInRange:NSMakeRange(1, _spaces.count - 1)];
  _currentSpaceID = _spaces.firstObject.identifier;
  [self setNeedsSave];  // Queued after the backup and the seeds.
}

- (void)writeSeedOfSpace:(NSInteger)spaceID
            toProfileDir:(NSString*)dir
              completion:(void (^)(BOOL written))completion {
  void (^done)(BOOL) = [completion copy];
  XNStoredSpace* space = [self spaceWithID:spaceID];
  if (!_persistent || !_loaded || !space || !dir.length || !_holder || !_holder->runner()) {
    done(NO);
    return;
  }
  XNProfileState* seed = [[XNProfileState alloc] initPersistent:NO];
  [seed->_spaces setArray:@[ space ]];
  seed->_currentSpaceID = spaceID;
  seed->_nextSpaceID = spaceID;
  for (XNStoredItem* item in _favorites) {
    if (item.spaceID == spaceID) {
      [seed->_favorites addObject:item];
    }
  }
  for (XNStoredItem* item in _tabs) {
    if (item.spaceID == spaceID) {
      [seed->_tabs addObject:item];
    }
  }
  for (XNStoredFolder* folder in _folders) {
    if (folder.spaceID == spaceID) {
      [seed->_folders addObject:folder];
    }
  }
  for (XNStoredArchivedTab* tab in _archive) {
    if (tab.spaceID == spaceID) {
      [seed->_archive addObject:tab];
    }
  }
  const base::FilePath target =
      _holder->path().DirName().DirName().Append(base::FilePath::FromUTF8Unsafe(Str(dir)));
  _holder->runner()->PostTaskAndReplyWithResult(
      FROM_HERE, base::BindOnce(&WriteNewSeedState, target, [seed serialized]),
      base::BindOnce(^(bool written) {
        done(written);
      }));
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
  [_migratedSpaces removeAllObjects];
  [self addDefaultSpace];
  if (_boundSpaceIDs.count) {
    [self rebind];
  }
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
  _noSplit = YES;
  [self applyLoadedData:Str(json)];
  _noSplit = NO;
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
    spaces.Append(xenon::SpaceToDict(space));
  }
  root.Set("spaces", std::move(spaces));
  if (_bound && _persistent) {
    root.Set("bound", true);  // Registry ids: never split (see the header).
  }
  if (_migratedSpaces.count) {
    base::ListValue migrated;
    for (XNStoredSpace* space in _migratedSpaces) {
      migrated.Append(xenon::SpaceToDict(space));
    }
    root.Set("migrated_spaces", std::move(migrated));
  }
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
        XNStoredSpace* space = d ? xenon::SpaceFromDict(*d) : nil;
        if (!space || [self spaceIn:spaces withID:space.identifier]) {
          continue;
        }
        space.profileDir = nil;
        [spaces addObject:space];
        maxID = std::max(maxID, space.identifier);
      }
    }
    const BOOL fileBound = root->FindBool("bound").value_or(false);
    if (spaces.count) {
      [_spaces setArray:spaces];
      _bound = fileBound;
      _nextSpaceID = std::max<NSInteger>(
          maxID, root->FindInt("next_space_id").value_or(0));
      NSInteger current = root->FindInt("current_space_id").value_or(0);
      _currentSpaceID =
          [self spaceWithID:current] ? current : spaces.firstObject.identifier;
    }
    if (const base::ListValue* list = root->FindList("migrated_spaces")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        XNStoredSpace* space = d ? xenon::SpaceFromDict(*d) : nil;
        if (space.profileDir.length) {
          [_migratedSpaces addObject:space];
        }
      }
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
      // Opened before the file was read: the Space whose window opened it
      // (bound already), else this profile's own space (the first one: any
      // other is split off below).
      if (_persistent && !_noSplit) {
        if (![_boundSpaceIDs containsObject:@(item.spaceID)]) {
          item.spaceID = _spaces.firstObject.identifier;
        }
      } else {
        item.spaceID = _currentSpaceID;
      }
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
    if (_persistent && !_noSplit && !fileBound && _spaces.count > 1) {
      [self splitExtraSpaces];
    }
  }
  if (_persistent && g_load_hook && !_noSplit) {
    g_load_hook(self);
  }
  if (_boundSpaceIDs.count && !_noSplit) {
    [self rebind];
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

std::string ReadStateFileForTesting(const base::FilePath& path) {
  return ReadStateFile(path);
}

std::string NewItemID() {
  return base::Uuid::GenerateRandomV4().AsLowercaseString();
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
        [hexes addObject:hex];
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
  space.pinnedCollapsed = d.FindBool("pinned_collapsed").value_or(false);
  NSString* profile = NS(d.FindString("profile"));
  space.profileDir = profile.length ? profile : nil;
  return space;
}

}  // namespace xenon
