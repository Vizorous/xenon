// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_profile_state.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

#include <algorithm>
#include <memory>
#include <optional>
#include <string>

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
#include "components/sessions/content/content_serialized_navigation_driver.h"
#include "components/sessions/content/extended_info_handler.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/web_contents.h"

NSNotificationName const XNProfileStateDidChangeNotification =
    @"XNProfileStateDidChangeNotification";
NSNotificationName const XNProfileStateDidLoadNotification =
    @"XNProfileStateDidLoadNotification";

namespace {

constexpr char kTabIDKey[] = "xenon_tab_id";  // Session extended info key.
constexpr base::FilePath::CharType kStateFileName[] =
    FILE_PATH_LITERAL("Xenon State");
constexpr int kVersion = 1;
constexpr NSUInteger kMaxArchived = 50;
constexpr NSUInteger kMaxTabRecords = 2000;
constexpr NSTimeInterval kTabRecordLifetime = 14 * 24 * 3600;

// The Xenon id carried by a NavigationEntry. Not cloned: a duplicated tab
// gets its own id.
class EntryTabID : public base::SupportsUserData::Data {
 public:
  explicit EntryTabID(std::string id) : id(std::move(id)) {}
  std::string id;
};

const char kEntryKey[] = "XenonEntryTabID";

const std::string* EntryID(content::NavigationEntry* entry) {
  auto* data = static_cast<EntryTabID*>(entry->GetUserData(kEntryKey));
  return data ? &data->id : nullptr;
}

class TabIDHandler : public sessions::ExtendedInfoHandler {
 public:
  std::string GetExtendedInfo(content::NavigationEntry* entry) const override {
    const std::string* id = EntryID(entry);
    return id ? *id : std::string();
  }
  void RestoreExtendedInfo(const std::string& info,
                           content::NavigationEntry* entry) override {
    if (!info.empty() && info.size() < 64) {
      entry->SetUserData(kEntryKey, std::make_unique<EntryTabID>(info));
    }
  }
};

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

}  // namespace

@implementation XNStoredSpace
@end
@implementation XNStoredFavorite
@end
@implementation XNStoredArchivedTab
@end
@implementation XNStoredTab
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
    _favorites = [NSMutableArray array];
    _archive = [NSMutableArray array];
    _tabs = [NSMutableDictionary dictionary];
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

- (XNStoredFavorite*)favoriteWithID:(NSString*)identifier {
  if (!identifier) {
    return nil;
  }
  for (XNStoredFavorite* favorite in _favorites) {
    if ([favorite.identifier isEqualToString:identifier]) {
      return favorite;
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
  [_favorites removeAllObjects];
  [_archive removeAllObjects];
  [_tabs removeAllObjects];
  [self addDefaultSpace];
  [self changed];
}

#pragma mark Serialization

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
    d.Set("pinned_collapsed", static_cast<bool>(space.pinnedCollapsed));
    spaces.Append(std::move(d));
  }
  root.Set("spaces", std::move(spaces));
  base::ListValue favorites;
  for (XNStoredFavorite* favorite in _favorites) {
    base::DictValue d;
    d.Set("id", Str(favorite.identifier));
    d.Set("url", Str(favorite.url));
    d.Set("title", Str(favorite.title));
    favorites.Append(std::move(d));
  }
  root.Set("favorites", std::move(favorites));
  base::ListValue archive;
  for (XNStoredArchivedTab* tab in _archive) {
    base::DictValue d;
    d.Set("title", Str(tab.title));
    d.Set("url", Str(tab.url));
    if (tab.faviconURL.length) {
      d.Set("favicon_url", Str(tab.faviconURL));
    }
    d.Set("time", tab.date.timeIntervalSince1970);
    archive.Append(std::move(d));
  }
  root.Set("archive", std::move(archive));
  base::DictValue tabs;
  for (NSString* key in _tabs) {
    XNStoredTab* tab = _tabs[key];
    base::DictValue d;
    d.Set("space", static_cast<int>(tab.spaceID));
    d.Set("pinned", static_cast<bool>(tab.pinned));
    if (tab.favoriteID.length) {
      d.Set("favorite", Str(tab.favoriteID));
    }
    if (tab.url.length) {
      d.Set("url", Str(tab.url));
    }
    if (tab.title.length) {
      d.Set("title", Str(tab.title));
    }
    d.Set("order", static_cast<int>(tab.order));
    d.Set("seen", tab.seen.timeIntervalSince1970);
    tabs.Set(Str(key), std::move(d));
  }
  root.Set("tabs", std::move(tabs));
  std::string out;
  base::JSONWriter::WriteWithOptions(
      root, base::JSONWriter::OPTIONS_PRETTY_PRINT, &out);
  return out;
}

- (void)applyLoadedData:(const std::string&)data {
  if (_loaded) {
    return;
  }
  _loaded = YES;
  std::optional<base::DictValue> root =
      data.empty() ? std::nullopt : base::JSONReader::ReadDict(data, base::JSON_PARSE_RFC);
  if (root) {
    NSMutableArray<XNStoredSpace*>* spaces = [NSMutableArray array];
    NSInteger maxID = 0;
    if (const base::ListValue* list = root->FindList("spaces")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        std::optional<int> sid = d ? d->FindInt("id") : std::nullopt;
        if (!sid || *sid <= 0) {
          continue;
        }
        XNStoredSpace* space = [[XNStoredSpace alloc] init];
        space.identifier = *sid;
        space.name = NS(d->FindString("name")) ?: @"Space";
        space.emoji = NS(d->FindString("emoji")) ?: @"✨";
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
    NSMutableArray<XNStoredFavorite*>* favorites = [NSMutableArray array];
    if (const base::ListValue* list = root->FindList("favorites")) {
      for (const base::Value& v : *list) {
        const base::DictValue* d = v.GetIfDict();
        NSString* fid = d ? NS(d->FindString("id")) : nil;
        NSString* url = d ? NS(d->FindString("url")) : nil;
        if (!fid.length || !url.length || favorites.count >= (NSUInteger)kXNMaxFavorites) {
          continue;
        }
        XNStoredFavorite* favorite = [[XNStoredFavorite alloc] init];
        favorite.identifier = fid;
        favorite.url = url;
        favorite.title = NS(d->FindString("title")) ?: url;
        [favorites addObject:favorite];
      }
    }
    [favorites addObjectsFromArray:_favorites];
    [_favorites setArray:favorites];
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
        tab.date = [NSDate
            dateWithTimeIntervalSince1970:d->FindDouble("time").value_or(0)];
        [archive addObject:tab];
      }
    }
    [_archive insertObjects:archive
                  atIndexes:[NSIndexSet indexSetWithIndexesInRange:
                                            NSMakeRange(_archive.count,
                                                        archive.count)]];
    NSDate* cutoff = [NSDate dateWithTimeIntervalSinceNow:-kTabRecordLifetime];
    if (const base::DictValue* tabs = root->FindDict("tabs")) {
      for (const auto [key, v] : *tabs) {
        const base::DictValue* d = v.GetIfDict();
        NSString* tid = base::SysUTF8ToNSString(key);
        if (!d || _tabs[tid]) {
          continue;  // Records made since startup win.
        }
        XNStoredTab* tab = [[XNStoredTab alloc] init];
        tab.spaceID = d->FindInt("space").value_or(0);
        tab.pinned = d->FindBool("pinned").value_or(false);
        tab.favoriteID = NS(d->FindString("favorite"));
        tab.url = NS(d->FindString("url"));
        tab.title = NS(d->FindString("title"));
        tab.order = d->FindInt("order").value_or(0);
        tab.seen =
            [NSDate dateWithTimeIntervalSince1970:d->FindDouble("seen").value_or(0)];
        // Pinned tabs never go stale: they come back on every start.
        if (!tab.pinned && [tab.seen compare:cutoff] == NSOrderedAscending) {
          continue;
        }
        _tabs[tid] = tab;
      }
    }
    if (_tabs.count > kMaxTabRecords) {
      NSArray<NSString*>* keys =
          [_tabs keysSortedByValueUsingComparator:^NSComparisonResult(
                     XNStoredTab* a, XNStoredTab* b) {
            if (a.pinned != b.pinned) {
              return a.pinned ? NSOrderedAscending : NSOrderedDescending;
            }
            return [b.seen compare:a.seen];
          }];
      [_tabs removeObjectsForKeys:[keys subarrayWithRange:NSMakeRange(
                                            kMaxTabRecords,
                                            keys.count - kMaxTabRecords)]];
    }
  }
  [NSNotificationCenter.defaultCenter
      postNotificationName:XNProfileStateDidLoadNotification
                    object:self];
  [self changed];
}

@end

namespace xenon {

void PrepareProfileState(Profile* profile) {
  static bool registered = false;
  if (!registered) {
    registered = true;
    sessions::ContentSerializedNavigationDriver::GetInstance()
        ->RegisterExtendedInfoHandler(kTabIDKey,
                                      std::make_unique<TabIDHandler>());
  }
  if (profile) {
    [XNProfileState stateForProfile:profile];
  }
}

std::string GetStampedTabID(content::WebContents* contents) {
  content::NavigationController& controller = contents->GetController();
  if (content::NavigationEntry* entry = controller.GetLastCommittedEntry()) {
    if (const std::string* id = EntryID(entry)) {
      return *id;
    }
  }
  for (int i = controller.GetEntryCount() - 1; i >= 0; --i) {
    if (const std::string* id = EntryID(controller.GetEntryAtIndex(i))) {
      return *id;
    }
  }
  if (content::NavigationEntry* pending = controller.GetPendingEntry()) {
    if (const std::string* id = EntryID(pending)) {
      return *id;
    }
  }
  return std::string();
}

void StampTabID(content::WebContents* contents, const std::string& id) {
  if (id.empty()) {
    return;
  }
  content::NavigationController& controller = contents->GetController();
  for (int i = 0; i < controller.GetEntryCount(); ++i) {
    content::NavigationEntry* entry = controller.GetEntryAtIndex(i);
    const std::string* current = EntryID(entry);
    if (current && *current == id) {
      continue;
    }
    entry->SetUserData(kEntryKey, std::make_unique<EntryTabID>(id));
    if (!entry->IsInitialEntry()) {
      // Re-serialized into the session by SessionTabHelper.
      controller.NotifyEntryChanged(entry);
    }
  }
  if (content::NavigationEntry* pending = controller.GetPendingEntry()) {
    const std::string* current = EntryID(pending);
    if (!current || *current != id) {
      pending->SetUserData(kEntryKey, std::make_unique<EntryTabID>(id));
    }
  }
}

std::string NewTabID() {
  return base::Uuid::GenerateRandomV4().AsLowercaseString();
}

}  // namespace xenon
