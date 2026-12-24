// Synthetic fixtures only. No windows or user profiles.
#include <CommonCrypto/CommonCrypto.h>
#include <CommonCrypto/CommonDigest.h>
#include <compression.h>
#include <sqlite3.h>
#include <cassert>
#import "../chromium/xn_import_reader.h"

namespace {
NSString* root;
NSString* File(NSString* name) {
  return [root stringByAppendingPathComponent:name];
}
void Write(NSString* name, NSDictionary* record) {
  NSData* data = [NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
  if ([name hasSuffix:@"lz4"]) {
    NSMutableData* compressed = [NSMutableData dataWithLength:data.length + 128];
    uint8_t* bytes = (uint8_t*)compressed.mutableBytes;
    memcpy(bytes, "mozLz40\0", 8);
    uint32_t size = data.length;
    memcpy(bytes + 8, &size, 4);
    size_t n = compression_encode_buffer(bytes + 12, compressed.length - 12, (const uint8_t*)data.bytes, size,
                                         nullptr, COMPRESSION_LZ4_RAW);
    assert(n);
    compressed.length = n + 12;
    data = compressed;
  }
  assert([data writeToFile:File(name) atomically:YES]);
}
void Arc() {
  NSDictionary* profile = @{@"default" : @YES};
  NSDictionary* tab =
      @{@"data" : @{@"tab" : @{@"savedTitle" : @"Page", @"savedURL" : @"https://example.test/"}}};
  NSDictionary* space = @{
    @"title" : @"Work",
    @"profile" : profile,
    @"customInfo" : @{
      @"iconType" : @{@"emoji_v2" : @"🦊"},
      @"windowTheme" : @{@"primaryColorPalette" : @{@"midTone" : @{@"red" : @1, @"blue" : @0.5}}}
    },
    @"containerIDs" : @[ @"pinned", @"p", @"unpinned", @"u" ]
  };
  NSArray* items = @[
    @"p",
    @{@"childrenIds" : @[ @"folder" ]}, @"folder",
    @{@"data" : @{@"list" : @{}},
      @"childrenIds" : @[ @"pin", @"folder" ]},
    @"pin", tab, @"u",
    @{@"childrenIds" : @[ @"today", @"bad" ]}, @"today", tab, @"bad",
    @{@"data" : @{@"tab" : @{@"savedURL" : @"javascript:alert(1)"}}}, @"top",
    @{
      @"data" : @{@"itemContainer" : @{@"containerType" : @{@"topApps" : @{@"_0" : profile}}}},
      @"childrenIds" : @[ @"fav" ]
    },
    @"fav", tab
  ];
  Write(
      @"StorableSidebar.json", @{
        @"sidebar" : @{
          @"containers" : @[
            @{@"spaces" : @[]},
            @{@"spaces" : @[ @"a", space, @"b", space ],
              @"items" : items}
          ]
        }
      });
  Write(
      @"StorableArchiveItems.json", @{
        @"items" : @[
          @{@"source" : @{@"space" : @{@"_0" : @"a"}},
            @"sidebarItem" : tab,
            @"archivedAt" : @100}
        ]
      });
  Write(
      @"StorableLinkRouting.json", @{
        @"rules" : @[ @{
          @"destination" : @{@"space" : @{@"_0" : @"b"}},
          @"sourceComponents" : @[
            @{@"componentType" : @{@"urlMatch" : @{@"_1" : @"example.test", @"_0" : @{@"contains" : @{}}}}}
          ]
        } ]
      });
  NSArray<XNImportSpace*>* spaces = XNReadBrowser(@"Arc", root, NO, NO);
  assert(spaces.count == 2 && spaces[0].archive.count == 1 && !spaces[1].archive.count);
  assert(spaces[1].rules.count == 1 && !spaces[0].rules.count);
  for (XNImportSpace* s in spaces) {
    assert([s.sourceProfile isEqual:@"Default"] && [s.icon isEqual:@"🦊"]);
    assert([s.colors.firstObject isEqual:@"#FF0080"]);
    assert(s.pins.count == 1 && s.favorites.count == 1 && s.tabs.count == 1 && s.skipped == 2);
    assert([s.pins[0][@"parent"] isEqual:s.folders[0][@"id"]]);
  }
}
void Chrome() {
  Write(
      @"Bookmarks", @{
        @"roots" : @{
          @"bookmark_bar" : @{
            @"children" : @[
              @{@"name" : @"Folder",
                @"children" : @[ @{@"url" : @"https://example.test/"} ]}
            ]
          }
        }
      });
  sqlite3* db = nullptr;
  assert(sqlite3_open(File(@"History").fileSystemRepresentation, &db) == SQLITE_OK);
  assert(sqlite3_exec(db,
                      "CREATE TABLE urls(url,title,visit_count,last_visit_time); INSERT INTO urls "
                      "VALUES('https://example.test/','Visit',3,11644473601000000)",
                      nullptr, nullptr, nullptr) == SQLITE_OK);
  sqlite3_close(db);
  uint32_t words[] = {0x53534e53, 3};
  NSMutableData* data = [NSMutableData dataWithBytes:words length:8];
  const char url[] = "https://example.test";
  uint32_t nav[] = {36, 1, 0, sizeof(url) - 1};
  uint8_t header[] = {41, 0, 6};
  [data appendBytes:header length:3];
  [data appendBytes:nav length:16];
  [data appendBytes:url length:20];
  uint32_t zero = 0;
  [data appendBytes:&zero length:4];
  assert([data writeToFile:File(@"Current Session") atomically:YES]);
  XNImportSpace* s = XNReadBrowser(@"Chrome", root, YES, NO).firstObject;
  assert(s.pins.count == 1 && s.folders.count == 1 && s.tabs.count == 1);
  assert([s.history.firstObject[@"date"] timeIntervalSince1970] == 1);
  assert(!XNReadBrowser(@"Chrome", root, NO, NO).firstObject.history.count);
}
void ExtensionInventory() {
  NSString* installed = @"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
  NSString* disabled = @"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
  Write(
      @"Preferences", @{
        @"extensions" : @{
          @"settings" : @{
            installed : @{@"location" : @1, @"from_webstore" : @YES},
            disabled : @{@"location" : @1},
            @"cccccccccccccccccccccccccccccccc" : @{@"location" : @5},
            @"dddddddddddddddddddddddddddddddd" : @{@"location" : @4},
            @"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" : @{@"location" : @1, @"state" : @0},
            @"ffffffffffffffffffffffffffffffff" : @{@"location" : @1, @"from_webstore" : @NO},
            @"invalid" : @{@"location" : @1}
          }
        }
      });
  Write(
      @"Secure Preferences",
      @{@"extensions" : @{@"settings" : @{disabled : @{@"location" : @1, @"disable_reasons" : @[ @1 ]}}}});
  assert([XNReadBrowser(@"Chrome", root, NO, YES).firstObject.extensions isEqual:@[ installed ]]);
  assert(!XNReadBrowser(@"Chrome", root, NO, NO).firstObject.extensions.count);
}

void DiaProfiles() {
  assert([NSFileManager.defaultManager
            createDirectoryAtPath:File(@"User Data/Profile 2/Extensions/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
      withIntermediateDirectories:YES
                       attributes:nil
                            error:nil]);
  Write(
      @"User Data/Local State",
      @{@"profile" : @{@"info_cache" : @{@"Profile 2" : @{@"name" : @"Office"}}}});
  Write(
      @"User Data/Profile 2/Bookmarks",
      @{@"roots" : @{@"bookmark_bar" : @{@"children" : @[ @{@"url" : @"https://office.test/"} ]}}});
  Write(
      @"StorableAutoArchive.json", @{
        @"containers" : @[
          @{@"archivedTabs" : @[
            @{@"tab" : @{@"url" : @"https://old.test/"},
              @"archivedAt" : @5}
          ]}
        ]
      });
  NSArray<XNImportSpace*>* plans = XNReadBrowser(@"Dia", root, NO, YES);
  assert(plans.count == 2 && plans[0].archive.count == 1 && !plans[0].extensions.count);
  assert([plans[1].name isEqual:@"Office"] && [plans[1].sourceProfile isEqual:@"Profile 2"]);
  assert(plans[1].pins.count == 1 && plans[1].tabs.count == 0 && plans[1].extensions.count == 1);
}
void Others() {
  assert([@"# One\n## Favorites\n- https://a.test/\n## Projects\n### Design\n- https://b.test/\n# Two\n"
      writeToFile:File(@"Arc Data Export.md")
       atomically:YES
         encoding:NSUTF8StringEncoding
            error:nil]);
  NSArray<XNImportSpace*>* exportSpaces = XNReadBrowser(@"Arc Markdown", File(@"Arc Data Export.md"), NO, NO);
  assert(exportSpaces.count == 2 && exportSpaces[0].favorites.count == 1 && exportSpaces[0].pins.count == 1);
  assert([exportSpaces[0].folders[1][@"parent"] isEqual:exportSpaces[0].folders[0][@"id"]]);
  NSDictionary* page = @{@"title" : @"One", @"url" : @"https://example.test/"};
  NSDictionary* tab = @{@"entries" : @[ page ], @"zenWorkspace" : @"a", @"pinned" : @YES};
  Write(
      @"zen-sessions.jsonlz4",
      @{@"spaces" : @[ @{@"uuid" : @"a", @"name" : @"Office"} ],
        @"tabs" : @[ tab ]});
  assert(XNReadBrowser(@"Zen", root, NO, NO).firstObject.pins.count == 1);
  Write(@"zen-sessions.jsonlz4", @{
    @"spaces" : @[ @{@"uuid" : @"a", @"name" : @"Office"} ],
    @"folders" : @[ @{@"id" : @"g", @"name" : @"Links"} ],
    @"tabs" : @[
      @{@"entries" : @[ page ], @"zenWorkspace" : @"gone", @"groupId" : @"g"},
      @{@"entries" : @[ @{@"url" : @"https://second.test/"} ], @"zenWorkspace" : @"a", @"groupId" : @"g"}
    ]
  });
  XNImportSpace* fallback = XNReadBrowser(@"Zen", root, NO, NO).firstObject;
  assert(fallback.folders.count == 1 && fallback.pins.count == 2);
  for (NSDictionary* pin in fallback.pins)
    assert([pin[@"parent"] isEqual:fallback.folders.firstObject[@"id"]]);
  Write(
      @"sessionstore.jsonlz4",
      @{@"windows" : @[
        @{@"tabs" : @[ tab ]},
        @{@"isPrivate" : @YES,
          @"tabs" : @[ tab ]}
      ]});
  assert(XNReadBrowser(@"Firefox", root, NO, NO).firstObject.pins.count == 1);
  Write(
      @"StorableProfileContainers.json", @{
        @"containers" : @[
          @{@"tabs" : @[
            @{@"contents" : @[
              @{@"variant" : @{@"webContent" : @{@"_0" : page}}}
            ]}
          ]}
        ]
      });
  assert(XNReadBrowser(@"Dia", root, NO, NO).firstObject.tabs.count == 1);
  assert([@"<DT><H3>Favorites</H3><DL><DT><A HREF=\"https://example.test/\">A &amp; B</A></DL>"
      writeToFile:File(@"Bookmarks.html")
       atomically:YES
         encoding:NSUTF8StringEncoding
            error:nil]);
  Write(
      @"History.json", @{
        @"history" : @[
          @{@"url" : @"https://example.test/",
            @"time_usec" : @1234000000,
            @"visits_count" : @4}
        ]
      });
  NSDictionary* visit = XNReadBrowser(@"Safari", root, YES, NO).firstObject.history.firstObject;
  assert([visit[@"date"] timeIntervalSince1970] == 1234 && [visit[@"count"] intValue] == 4);
  assert(XNReadBrowser(@"Bookmarks HTML", File(@"Bookmarks.html"), NO, NO).firstObject.favorites.count == 1);
  assert([XNReadBrowser(@"Safari", root, NO, NO).firstObject.favorites[0][@"title"] isEqual:@"A & B"]);
}

void SearchEngines() {
  NSString* saved = root;
  NSString* dir = File(@"engines");
  NSFileManager* fm = NSFileManager.defaultManager;
  __block int run = 0;
  // Each case reads a fresh profile folder holding only the given files.
  auto fresh = ^{
    root = [dir stringByAppendingFormat:@"-%d", run++];
    assert([fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil]);
    Write(@"Bookmarks",
          @{@"roots" : @{@"bookmark_bar" : @{@"children" : @[ @{@"url" : @"https://example.test/"} ]}}});
  };
  auto read = ^(NSString* browser) {
    return XNReadBrowser(browser, root, NO, NO).firstObject;
  };
  auto provider = ^NSDictionary*(NSString* key, id value) {
    return @{@"default_search_provider_data" : @{key : value}};
  };
  auto is = ^(XNImportSpace* s, NSString* keyword, NSString* name) {
    return (bool)((keyword ? [s.searchKeyword isEqual:keyword] : !s.searchKeyword) &&
                  (name ? [s.searchName isEqual:name] : !s.searchName));
  };
  NSDictionary* ddg = @{
    @"keyword" : @"d",
    @"short_name" : @"DuckDuckGo",
    @"url" : @"https://duckduckgo.com/?q={searchTerms}",
    @"prepopulate_id" : @1
  };
  // Secure Preferences wins, then Preferences, then the mirrored copy.
  fresh();
  Write(@"Secure Preferences", provider(@"template_url_data", ddg));
  Write(@"Preferences", provider(@"template_url_data", @{@"url" : @"https://www.bing.com/search?q={searchTerms}"}));
  assert(is(read(@"Chrome"), @"duckduckgo.com", @"DuckDuckGo"));
  fresh();
  Write(@"Preferences", provider(@"mirrored_template_url_data",
                                 @{@"keyword" : @"google.com",
                                   @"short_name" : @"Google",
                                   @"url" : @"{google:baseURL}search?q={searchTerms}"}));
  assert(is(read(@"Brave"), @"google.com", @"Google"));
  // Country domains are Google; lookalikes and custom engines are not.
  NSDictionary* hosts = @{
    @"www.google.co.uk" : @"google.com",
    @"google.de" : @"google.com",
    @"google.com.au" : @"google.com",
    @"search.brave.com" : @"search.brave.com",
    @"google.evil.test" : @"",
    @"notgoogle.com" : @"",
    @"google.com.evil.test" : @"",
    @"bing.com.evil.test" : @""
  };
  for (NSString* host in hosts) {
    fresh();
    Write(@"Preferences", provider(@"template_url_data",
                                   @{@"keyword" : @"google.com",
                                     @"short_name" : @"Custom",
                                     @"url" : [NSString stringWithFormat:@"https://%@/s?q={searchTerms}", host]}));
    assert(is(read(@"Chrome"), [hosts[host] length] ? hosts[host] : nil, @"Custom"));
  }
  // No entry, readable prefs: the browser's own default where it is certain.
  for (NSString* browser in @[ @"Chrome", @"Chromium", @"Opera", @"Opera GX" ]) {
    fresh();
    Write(@"Preferences", @{});
    assert(is(read(browser), @"google.com", @"Google"));
  }
  fresh();
  Write(@"Secure Preferences", @{});
  assert(is(read(@"Edge"), @"bing.com", @"Bing"));
  for (NSString* browser in @[ @"Brave", @"Vivaldi", @"Helium" ])
    assert(is(read(browser), nil, nil));
  fresh();
  assert(is(read(@"Chrome"), nil, nil));  // No prefs file at all.
  // Wrong types are ignored, never guessed around.
  for (id bad in @[ @"text", @7, @[ @1 ], NSNull.null, @{}, @{@"keyword" : @5, @"url" : @[]} ]) {
    fresh();
    Write(@"Preferences", provider(@"template_url_data", bad));
    XNImportSpace* s = read(@"Chrome");
    assert(!s.searchKeyword && !s.searchName);
  }
  fresh();
  Write(@"Preferences", @{@"default_search_provider_data" : @"text"});
  Write(@"Secure Preferences", @{@"default_search_provider_data" : @[]});
  assert(is(read(@"Chrome"), @"google.com", @"Google"));
  // Arc spaces sharing a profile folder all get its engine.
  fresh();
  assert([fm createDirectoryAtPath:File(@"User Data/Default")
       withIntermediateDirectories:YES
                        attributes:nil
                             error:nil]);
  NSDictionary* space = @{@"title" : @"Work", @"profile" : @{@"default" : @YES}};
  Write(@"StorableSidebar.json",
        @{@"sidebar" : @{@"containers" : @[ @{@"spaces" : @[ @"a", space, @"b", space ], @"items" : @[]} ]}});
  Write(@"User Data/Default/Preferences", provider(@"template_url_data", ddg));
  NSArray<XNImportSpace*>* arc = XNReadBrowser(@"Arc", root, NO, NO);
  assert(arc.count == 2 && is(arc[0], @"duckduckgo.com", @"DuckDuckGo") &&
         is(arc[1], @"duckduckgo.com", @"DuckDuckGo"));
  // Firefox and Zen: by engine id, or by name in older files.
  auto firefox = ^(NSDictionary* meta, NSArray* engines) {
    fresh();
    Write(@"search.json.mozlz4", @{@"metaData" : meta, @"engines" : engines});
    Write(@"zen-sessions.jsonlz4", @{
      @"spaces" : @[ @{@"uuid" : @"a", @"name" : @"A"}, @{@"uuid" : @"b", @"name" : @"B"} ],
      @"tabs" : @[
        @{@"entries" : @[ @{@"url" : @"https://a.test/"} ], @"zenWorkspace" : @"a"},
        @{@"entries" : @[ @{@"url" : @"https://b.test/"} ], @"zenWorkspace" : @"b"}
      ]
    });
    return XNReadBrowser(@"Zen", root, NO, NO);
  };
  NSArray* engines = @[
    @{@"id" : @"g", @"_name" : @"Google"}, @{@"id" : @"d", @"_name" : @"DuckDuckGo"},
    @{@"id" : @"c", @"_name" : @"Google",
      @"_urls" : @[ @{@"template" : @"https://search.test/?q={searchTerms}"} ]}
  ];
  NSArray<XNImportSpace*>* zen = firefox(@{@"defaultEngineId" : @"d", @"appDefaultEngineId" : @"g"}, engines);
  assert(zen.count == 2 && is(zen[0], @"duckduckgo.com", @"DuckDuckGo") &&
         is(zen[1], @"duckduckgo.com", @"DuckDuckGo"));
  assert(is(firefox(@{@"defaultEngineId" : @"", @"appDefaultEngineId" : @"g"}, engines)[0], @"google.com",
            @"Google"));
  // A user engine that only borrows a known name stays unknown.
  assert(is(firefox(@{@"defaultEngineId" : @"c"}, engines)[0], nil, @"Google"));
  assert(is(firefox(@{@"current" : @"Bing"}, @[])[0], @"bing.com", @"Bing"));
  assert(is(firefox(@{@"current" : @"DuckDuckGo"}, engines)[0], @"duckduckgo.com", @"DuckDuckGo"));
  assert(is(firefox(@{@"defaultEngineId" : @"gone"}, engines)[0], nil, nil));
  assert(is(firefox(@{}, engines)[0], nil, nil));
  assert(is(firefox(@{@"defaultEngineId" : @5, @"current" : @[]}, @[ @"x", @3 ])[0], nil, nil));
  fresh();
  Write(@"search.json.mozlz4", @{@"metaData" : @"not a dictionary", @"engines" : @"not a list, but long enough to compress"});
  assert(is(read(@"Firefox"), nil, nil));
  root = saved;
}

NSData* Encrypt(NSData* plain, NSString* secret) {
  uint8_t key[kCCKeySizeAES128], iv[kCCBlockSizeAES128];
  memset(iv, ' ', sizeof(iv));
  assert(CCKeyDerivationPBKDF(kCCPBKDF2, secret.UTF8String, strlen(secret.UTF8String),
                              (const uint8_t*)"saltysalt", 9, kCCPRFHmacAlgSHA1, 1003, key,
                              sizeof(key)) == kCCSuccess);
  NSMutableData* out = [NSMutableData dataWithBytes:"v10" length:3];
  NSMutableData* cipher = [NSMutableData dataWithLength:plain.length + kCCBlockSizeAES128];
  size_t moved = 0;
  assert(CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, key, sizeof(key), iv, plain.bytes,
                 plain.length, cipher.mutableBytes, cipher.length, &moved) == kCCSuccess);
  [out appendBytes:cipher.bytes length:moved];
  return out;
}
void Exec(NSString* file, const char* sql, NSArray* blobs = nil) {
  sqlite3* db = nullptr;
  assert(sqlite3_open(File(file).fileSystemRepresentation, &db) == SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  assert(sqlite3_prepare_v2(db, sql, -1, &stmt, nullptr) == SQLITE_OK);
  for (NSUInteger i = 0; i < blobs.count; ++i)
    sqlite3_bind_blob(stmt, (int)i + 1, [blobs[i] bytes], (int)[blobs[i] length], SQLITE_TRANSIENT);
  assert(sqlite3_step(stmt) == SQLITE_DONE);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
}
void Cookies() {
  NSString* dir = File(@"cookies");
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:nil];
  NSString* saved = root;
  root = dir;
  // Chromium v24: SHA-256 of the host, then the value, encrypted with the Keychain secret.
  Exec(@"Cookies", "CREATE TABLE meta(key,value)");
  Exec(@"Cookies", "INSERT INTO meta VALUES('version','24')");
  Exec(@"Cookies",
       "CREATE TABLE cookies(host_key,top_frame_site_key,name,value,encrypted_value,path,creation_utc,"
       "last_access_utc,expires_utc,is_secure,is_httponly,samesite)");
  uint8_t digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(".example.test", 13, digest);
  NSMutableData* plain = [NSMutableData dataWithBytes:digest length:sizeof(digest)];
  [plain appendData:[@"session-token" dataUsingEncoding:NSUTF8StringEncoding]];
  int64_t future = 99999999999999999;
  NSString* row = @"INSERT INTO cookies VALUES('.example.test','','sid','',?,'/',1,2,%lld,1,1,1)";
  Exec(@"Cookies", [NSString stringWithFormat:row, future].UTF8String, @[ Encrypt(plain, @"secret") ]);
  Exec(@"Cookies", "INSERT INTO cookies VALUES('old.test','','x','v',NULL,'/',1,2,5,0,0,-1)");
  Exec(@"Cookies",
       "INSERT INTO cookies VALUES('third.test','https://top.test','p','v',NULL,'/',1,2,0,1,0,0)");
  Exec(@"Cookies", "INSERT INTO cookies VALUES('plain.test','','theme','dark',NULL,'/',1,2,0,0,0,-1)");
  NSArray<XNImportSpace*>* spaces = @[ [XNImportSpace new] ];
  assert(!XNReadCookiesForTesting(@"Chrome", dir, spaces, @"secret"));
  NSArray* cookies = spaces[0].cookies;
  assert(cookies.count == 2);
  NSDictionary* sid = [cookies filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name == 'sid'"]][0];
  assert([sid[@"value"] isEqual:@"session-token"] && [sid[@"host"] isEqual:@".example.test"]);
  assert([sid[@"secure"] boolValue] && [sid[@"httpOnly"] boolValue] && [sid[@"sameSite"] intValue] == 1);
  // A wrong key is reported and its rows are dropped.
  spaces = @[ [XNImportSpace new] ];
  assert([XNReadCookiesForTesting(@"Chrome", dir, spaces, @"wrong") containsString:@"couldn’t be decrypted"]);
  assert(spaces[0].cookies.count == 1);
  assert([XNReadCookiesForTesting(@"Safari", dir, spaces, @"secret") containsString:@"can’t import"]);
  // Other Chromium browsers share Chrome's reader and cookie format.
  assert(([XNChromiumBrowsers() isEqual:@[ @"Chrome", @"Brave", @"Edge", @"Opera", @"Opera GX", @"Vivaldi",
                                           @"Chromium", @"Helium" ]]));
  for (NSString* browser in XNChromiumBrowsers()) {
    spaces = @[ [XNImportSpace new] ];
    assert(!XNReadCookiesForTesting(browser, dir, spaces, @"secret") && spaces[0].cookies.count == 2);
  }
  assert([XNReadCookiesForTesting(@"Netscape", dir, spaces, @"secret") containsString:@"can’t import"]);
  // Firefox: plain values, expiry in milliseconds since Firefox 136, containers skipped.
  Exec(@"cookies.sqlite",
       "CREATE TABLE moz_cookies(host,name,value,path,creationTime,lastAccessed,expiry,isSecure,"
       "isHttpOnly,sameSite,originAttributes)");
  Exec(@"cookies.sqlite",
       "INSERT INTO moz_cookies VALUES('.mozilla.test','a','1','/',1000000,2000000,4102444800000,0,1,0,'')");
  Exec(@"cookies.sqlite",
       "INSERT INTO moz_cookies VALUES('box.test','b','2','/',1,1,4102444800,1,0,1,'^userContextId=1')");
  Exec(@"cookies.sqlite", "INSERT INTO moz_cookies VALUES('gone.test','c','3','/',1,1,5,1,0,1,'')");
  spaces = @[ [XNImportSpace new] ];
  assert(!XNReadCookiesForTesting(@"Firefox", dir, spaces, nil));
  assert(spaces[0].cookies.count == 1);
  NSDictionary* a = spaces[0].cookies[0];
  assert([a[@"sameSite"] intValue] == -1 && [a[@"httpOnly"] boolValue]);
  assert([a[@"expires"] longLongValue] == (4102444800LL + 11644473600LL) * 1000000);
  assert([a[@"created"] longLongValue] == 11644473601LL * 1000000);
  root = saved;
}
}  // namespace
int main() {
  @autoreleasepool {
    root = [@"/private/tmp" stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert([NSFileManager.defaultManager createDirectoryAtPath:root
                                   withIntermediateDirectories:NO
                                                    attributes:nil
                                                         error:nil]);
    Arc();
    Chrome();
    ExtensionInventory();
    Others();
    DiaProfiles();
    SearchEngines();
    Cookies();
    assert([NSFileManager.defaultManager removeItemAtPath:root error:nil]);
    puts("PASS Arc, Chrome, Zen, Firefox, Dia, Safari, search engines, cookies");
  }
}
