// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"

NSNotificationName const XNPathfinderStoreDidChangeNotification =
    @"XNPathfinderStoreDidChangeNotification";
const NSInteger kXNPathfinderSchemaVersion = 1;

static const NSUInteger kMaxMatchLength = 4096;  // Longer URLs are cut.

#pragma mark - Helpers

static NSString* Trimmed(NSString* s) {
  return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSString* HostOfURL(NSString* url) {
  NSURLComponents* c = [NSURLComponents componentsWithString:url];
  return c.host.lowercaseString ?: @"";
}

static NSString* SchemeOfURL(NSString* url) {
  NSRange r = [url rangeOfString:@"://"];
  if (r.location == NSNotFound || r.location == 0) {
    return @"";
  }
  return [url substringToIndex:r.location].lowercaseString;
}

#pragma mark - XNPathfinderProfile

@implementation XNPathfinderProfile
+ (instancetype)profileWithID:(NSString*)identifier
                         name:(NSString*)name
                        glyph:(NSString*)glyph
                        color:(NSColor*)color
                       loaded:(BOOL)loaded {
  XNPathfinderProfile* p = [[XNPathfinderProfile alloc] init];
  p.identifier = identifier;
  p.name = name;
  p.glyph = glyph;
  p.color = color;
  p.loaded = loaded;
  return p;
}
@end

#pragma mark - Matcher

@implementation XNPathfinderMatcher

+ (NSString*)normalizedURL:(NSString*)url {
  NSString* s = url ?: @"";
  NSRange hash = [s rangeOfString:@"#"];
  if (hash.location != NSNotFound) {
    s = [s substringToIndex:hash.location];
  }
  NSRange scheme = [s rangeOfString:@"://"];
  if (scheme.location != NSNotFound) {
    const NSUInteger start = NSMaxRange(scheme);
    NSRange pathStart = [s rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?"]
                                           options:0
                                             range:NSMakeRange(start, s.length - start)];
    if (pathStart.location == NSNotFound) {
      s = [s stringByAppendingString:@"/"];
    } else if ([s characterAtIndex:pathStart.location] == '?') {
      s = [NSString stringWithFormat:@"%@/%@", [s substringToIndex:pathStart.location],
                                     [s substringFromIndex:pathStart.location]];
    }
  }
  if (s.length > kMaxMatchLength) {
    s = [s substringToIndex:kMaxMatchLength];
  }
  return s;
}

+ (BOOL)isRoutableURL:(NSString*)url {
  NSString* scheme = SchemeOfURL(url ?: @"");
  if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
    return NO;
  }
  return HostOfURL(url).length > 0;
}

// The URL minus "scheme://": what a pattern like "docs.google.com/*" means.
static NSString* WithoutScheme(NSString* url) {
  NSRange r = [url rangeOfString:@"://"];
  return r.location == NSNotFound ? url : [url substringFromIndex:NSMaxRange(r)];
}

+ (BOOL)text:(NSString*)pattern matchesURL:(NSString*)url {
  NSString* p = Trimmed(pattern ?: @"");
  if (p.length == 0 || url.length == 0) {
    return NO;
  }
  return [[self normalizedURL:url] rangeOfString:p options:NSCaseInsensitiveSearch].location !=
         NSNotFound;
}

static NSCache<NSString*, NSRegularExpression*>* RegexCache() {
  static NSCache* cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    cache = [[NSCache alloc] init];
    cache.countLimit = 256;
  });
  return cache;
}

// Glob -> anchored regex source. \* \? \\ are literals.
static NSString* RegexSourceForWildcard(NSString* pattern) {
  NSMutableString* out = [NSMutableString stringWithString:@"^"];
  for (NSUInteger i = 0; i < pattern.length; ++i) {
    unichar c = [pattern characterAtIndex:i];
    if (c == '\\' && i + 1 < pattern.length) {
      unichar n = [pattern characterAtIndex:++i];
      [out appendString:[NSRegularExpression escapedPatternForString:[NSString stringWithCharacters:&n length:1]]];
    } else if (c == '*') {
      [out appendString:@".*"];
    } else if (c == '?') {
      [out appendString:@"."];
    } else {
      [out appendString:[NSRegularExpression escapedPatternForString:[NSString stringWithCharacters:&c length:1]]];
    }
  }
  [out appendString:@"$"];
  return out;
}

static NSRegularExpression* CachedRegex(NSString* source,
                                        NSRegularExpressionOptions options,
                                        NSString* kind) {
  NSString* key = [NSString stringWithFormat:@"%@:%lu:%@", kind, (unsigned long)options, source];
  NSRegularExpression* re = [RegexCache() objectForKey:key];
  if (!re) {
    re = [NSRegularExpression regularExpressionWithPattern:source options:options error:nil];
    if (re) {
      [RegexCache() setObject:re forKey:key];
    }
  }
  return re;
}

static BOOL FullMatch(NSRegularExpression* re, NSString* s) {
  return re && [re firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
}

+ (BOOL)wildcard:(NSString*)pattern matchesURL:(NSString*)url {
  NSString* p = Trimmed(pattern ?: @"");
  if (p.length == 0 || url.length == 0) {
    return NO;
  }
  NSRegularExpression* re = CachedRegex(
      RegexSourceForWildcard(p),
      NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators, @"w");
  NSString* full = [self normalizedURL:url];
  return FullMatch(re, full) || FullMatch(re, WithoutScheme(full));
}

+ (BOOL)regex:(NSString*)pattern matchesURL:(NSString*)url {
  if (Trimmed(pattern ?: @"").length == 0 || url.length == 0) {
    return NO;
  }
  NSRegularExpression* re = CachedRegex(pattern, NSRegularExpressionCaseInsensitive, @"r");
  if (!re) {
    return NO;
  }
  NSString* full = [self normalizedURL:url];
  return [re firstMatchInString:full options:0 range:NSMakeRange(0, full.length)] != nil;
}

+ (BOOL)pattern:(NSString*)pattern mode:(XNPathfinderMatchMode)mode matchesURL:(NSString*)url {
  switch (mode) {
    case XNPathfinderMatchModeText: return [self text:pattern matchesURL:url];
    case XNPathfinderMatchModeWildcard: return [self wildcard:pattern matchesURL:url];
    case XNPathfinderMatchModeRegex: return [self regex:pattern matchesURL:url];
  }
  return NO;
}

+ (NSString*)errorForPattern:(NSString*)pattern mode:(XNPathfinderMatchMode)mode {
  if (Trimmed(pattern ?: @"").length == 0) {
    return @"Enter a pattern";
  }
  if (mode == XNPathfinderMatchModeRegex &&
      !CachedRegex(pattern, NSRegularExpressionCaseInsensitive, @"r")) {
    return @"Invalid regular expression";
  }
  return nil;
}

+ (NSInteger)indexOfFirstRuleIn:(NSArray<XNPathfinderRule*>*)rules forURL:(NSString*)url {
  for (NSUInteger i = 0; i < rules.count; ++i) {
    XNPathfinderRule* rule = rules[i];
    if (rule.enabled && !rule.validityError && [rule matchesURL:url]) {
      return (NSInteger)i;
    }
  }
  return NSNotFound;
}

@end

#pragma mark - Rule

static NSString* ModeName(XNPathfinderMatchMode m) {
  switch (m) {
    case XNPathfinderMatchModeText: return @"text";
    case XNPathfinderMatchModeWildcard: return @"wildcard";
    case XNPathfinderMatchModeRegex: return @"regex";
  }
  return @"text";
}

static NSString* ActionName(XNPathfinderAction a) {
  switch (a) {
    case XNPathfinderActionAsk: return @"ask";
    case XNPathfinderActionAuto: return @"auto";
    case XNPathfinderActionIgnore: return @"ignore";
  }
  return @"ask";
}

@implementation XNPathfinderRule

+ (instancetype)ruleWithPattern:(NSString*)pattern
                           mode:(XNPathfinderMatchMode)mode
                  targetProfile:(NSString*)profileID
                         action:(XNPathfinderAction)action {
  XNPathfinderRule* r = [[XNPathfinderRule alloc] init];
  r.pattern = pattern;
  r.mode = mode;
  r.targetProfileID = profileID;
  r.action = action;
  return r;
}

- (instancetype)init {
  if ((self = [super init])) {
    _identifier = NSUUID.UUID.UUIDString;
    _enabled = YES;
    _pattern = @"";
    _action = XNPathfinderActionAsk;
  }
  return self;
}

- (id)copyWithZone:(NSZone*)zone {
  XNPathfinderRule* r = [[XNPathfinderRule alloc] init];
  r.alwaysRoute = _alwaysRoute;
  r.identifier = _identifier;
  r.enabled = _enabled;
  r.pattern = _pattern;
  r.mode = _mode;
  r.targetProfileID = _targetProfileID;
  r.targetProfileName = _targetProfileName;
  r.action = _action;
  return r;
}

- (NSString*)validityError {
  return [XNPathfinderMatcher errorForPattern:_pattern mode:_mode];
}

- (BOOL)matchesURL:(NSString*)url {
  return [XNPathfinderMatcher pattern:_pattern mode:_mode matchesURL:url];
}

- (NSDictionary*)dictionaryRepresentation {
  NSMutableDictionary* d = [@{
    @"id" : _identifier,
    @"enabled" : @(_enabled),
    @"pattern" : _pattern,
    @"mode" : ModeName(_mode),
    @"action" : ActionName(_action),
    @"always" : @(_alwaysRoute),
  } mutableCopy];
  if (_targetProfileID) {
    d[@"profile"] = _targetProfileID;
  }
  if (_targetProfileName) {
    d[@"profileName"] = _targetProfileName;
  }
  return d;
}

+ (instancetype)ruleFromDictionary:(NSDictionary*)dict {
  if (![dict isKindOfClass:NSDictionary.class] ||
      ![dict[@"pattern"] isKindOfClass:NSString.class]) {
    return nil;
  }
  XNPathfinderRule* r = [[XNPathfinderRule alloc] init];
  r.pattern = dict[@"pattern"];
  if ([dict[@"id"] isKindOfClass:NSString.class] && [dict[@"id"] length]) {
    r.identifier = dict[@"id"];
  }
  if ([dict[@"enabled"] respondsToSelector:@selector(boolValue)]) {
    r.enabled = [dict[@"enabled"] boolValue];
  }
  NSString* mode = [dict[@"mode"] isKindOfClass:NSString.class] ? dict[@"mode"] : @"";
  r.mode = [mode isEqualToString:@"wildcard"] ? XNPathfinderMatchModeWildcard
           : [mode isEqualToString:@"regex"]  ? XNPathfinderMatchModeRegex
                                              : XNPathfinderMatchModeText;
  NSString* action = [dict[@"action"] isKindOfClass:NSString.class] ? dict[@"action"] : @"";
  r.action = [action isEqualToString:@"auto"]     ? XNPathfinderActionAuto
             : [action isEqualToString:@"ignore"] ? XNPathfinderActionIgnore
                                                  : XNPathfinderActionAsk;
  if ([dict[@"always"] isKindOfClass:NSNumber.class]) {
    r.alwaysRoute = [dict[@"always"] boolValue];
  }
  if ([dict[@"profile"] isKindOfClass:NSString.class] && [dict[@"profile"] length]) {
    r.targetProfileID = dict[@"profile"];
  }
  if ([dict[@"profileName"] isKindOfClass:NSString.class]) {
    r.targetProfileName = dict[@"profileName"];
  }
  return r;
}

@end

#pragma mark - Suggestion, navigation, decision

@implementation XNPathfinderSuggestion
- (instancetype)init {
  if ((self = [super init])) {
    _url = @"";
    _host = @"";
    _otherTargets = @[];
  }
  return self;
}
@end

@implementation XNPathfinderNavigation
- (instancetype)init {
  if ((self = [super init])) {
    _url = @"";
    _sourceProfileID = @"";
    _mainFrame = YES;
  }
  return self;
}

- (BOOL)awaitingTitle {
  return _responseStatus == 200 && _title == nil &&
         !(_finalURL.length && [HostOfURL(_finalURL) hasPrefix:@"accounts.google."]);
}

- (BOOL)hasAccessProblem {
  if (_finalURL.length && [HostOfURL(_finalURL) hasPrefix:@"accounts.google."]) {
    return YES;
  }
  if (_responseStatus != 200) {
    return YES;
  }
  return [XNPathfinderSmartCheck titleLooksLikeAccessError:_title];
}
@end

@implementation XNPathfinderDecision
- (instancetype)init {
  if ((self = [super init])) {
    _reason = @"";
  }
  return self;
}
@end

#pragma mark - Store

static XNPathfinderStore* gSharedStore;

@implementation XNPathfinderStore {
  NSMutableArray<XNPathfinderRule*>* _rules;
  NSDictionary* (^_loader)(void);
  void (^_saver)(NSDictionary*);
  NSDictionary* _extra;  // Unknown top-level keys (written by a newer version).
  NSMutableDictionary<NSString*, NSDate*>* _routed;
  BOOL _loading;
}

+ (XNPathfinderStore*)shared {
  if (!gSharedStore) {
    gSharedStore = [XNPathfinderStore userDefaultsStoreWithKey:@"XNPathfinder"];
  }
  return gSharedStore;
}

+ (void)setShared:(XNPathfinderStore*)store {
  gSharedStore = store;
}

+ (instancetype)userDefaultsStoreWithKey:(NSString*)key {
  return [[XNPathfinderStore alloc]
      initWithLoader:^NSDictionary* {
        id v = [NSUserDefaults.standardUserDefaults objectForKey:key];
        return [v isKindOfClass:NSDictionary.class] ? v : nil;
      }
      saver:^(NSDictionary* d) {
        [NSUserDefaults.standardUserDefaults setObject:d forKey:key];
      }];
}

- (instancetype)init {
  return [self initWithLoader:nil saver:nil];
}

- (instancetype)initWithLoader:(NSDictionary* (^)(void))loader
                         saver:(void (^)(NSDictionary*))saver {
  if ((self = [super init])) {
    _rules = [NSMutableArray array];
    _loader = [loader copy];
    _saver = [saver copy];
    _enabled = YES;
    _autoRoutingEnabled = YES;
    _loopGuardSeconds = 30;
    _routed = [NSMutableDictionary dictionary];
    _extra = @{};
    [self reload];
  }
  return self;
}

- (void)reload {
  if (_loader) {
    [self loadDictionary:_loader()];
  }
}

- (NSArray<XNPathfinderRule*>*)rules {
  return _rules;
}

- (NSDate*)now {
  return _clock ? _clock() : NSDate.date;
}

#pragma mark Persistence

- (NSDictionary*)dictionaryRepresentation {
  NSMutableArray* rules = [NSMutableArray array];
  for (XNPathfinderRule* r in _rules) {
    [rules addObject:r.dictionaryRepresentation];
  }
  NSMutableDictionary* d = [_extra mutableCopy];
  d[@"version"] = @(kXNPathfinderSchemaVersion);
  d[@"enabled"] = @(_enabled);
  d[@"autoRouting"] = @(_autoRoutingEnabled);
  d[@"smartCheck"] = @(_smartCheckEnabled);
  d[@"closeOriginal"] = @(_closeOriginalTab);
  d[@"rules"] = rules;
  return d;
}

// Migration-safe: every field has a default; unknown keys survive a round
// trip (a newer version's data is never dropped); malformed rules are skipped.
- (void)loadDictionary:(NSDictionary*)dict {
  _loading = YES;
  [_rules removeAllObjects];
  _enabled = YES;
  _autoRoutingEnabled = YES;
  _smartCheckEnabled = NO;
  _closeOriginalTab = NO;
  NSDictionary* d = [dict isKindOfClass:NSDictionary.class] ? dict : @{};
  auto flag = ^(NSString* key, BOOL fallback) {
    id v = d[key];
    return [v isKindOfClass:NSNumber.class] ? [v boolValue] : fallback;
  };
  _enabled = flag(@"enabled", YES);
  _autoRoutingEnabled = flag(@"autoRouting", YES);
  _smartCheckEnabled = flag(@"smartCheck", NO);
  _closeOriginalTab = flag(@"closeOriginal", NO);
  NSMutableSet* seen = [NSMutableSet set];
  if ([d[@"rules"] isKindOfClass:NSArray.class]) {
    for (id item in d[@"rules"]) {
      XNPathfinderRule* r = [XNPathfinderRule ruleFromDictionary:item];
      if (!r) {
        continue;
      }
      if ([seen containsObject:r.identifier]) {
        r.identifier = NSUUID.UUID.UUIDString;
      }
      [seen addObject:r.identifier];
      [_rules addObject:r];
    }
  }
  NSMutableDictionary* extra = [NSMutableDictionary dictionary];
  NSSet* known = [NSSet setWithObjects:@"version", @"enabled", @"autoRouting", @"smartCheck",
                                       @"closeOriginal", @"rules", nil];
  for (NSString* key in d) {
    if (![known containsObject:key]) {
      extra[key] = d[key];
    }
  }
  _extra = extra;
  _loading = NO;
  [NSNotificationCenter.defaultCenter postNotificationName:XNPathfinderStoreDidChangeNotification
                                                    object:self];
}

- (void)commit {
  if (_loading) {
    return;
  }
  if (_saver) {
    _saver([self dictionaryRepresentation]);
  }
  [NSNotificationCenter.defaultCenter postNotificationName:XNPathfinderStoreDidChangeNotification
                                                    object:self];
}

- (void)setEnabled:(BOOL)v { if (v != _enabled) { _enabled = v; [self commit]; } }
- (void)setAutoRoutingEnabled:(BOOL)v { if (v != _autoRoutingEnabled) { _autoRoutingEnabled = v; [self commit]; } }
- (void)setSmartCheckEnabled:(BOOL)v { if (v != _smartCheckEnabled) { _smartCheckEnabled = v; [self commit]; } }
- (void)setCloseOriginalTab:(BOOL)v { if (v != _closeOriginalTab) { _closeOriginalTab = v; [self commit]; } }

#pragma mark Rules

- (void)stampName:(XNPathfinderRule*)rule {
  XNPathfinderProfile* p = [self profileWithID:rule.targetProfileID];
  if (p) {
    rule.targetProfileName = p.name;
  }
}

- (void)addRule:(XNPathfinderRule*)rule {
  [self insertRule:rule atIndex:(NSInteger)_rules.count];
}

- (void)insertRule:(XNPathfinderRule*)rule atIndex:(NSInteger)index {
  index = MAX(0, MIN(index, (NSInteger)_rules.count));
  [self stampName:rule];
  [_rules insertObject:rule atIndex:(NSUInteger)index];
  [self commit];
}

- (void)removeRuleAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_rules.count) {
    return;
  }
  [_rules removeObjectAtIndex:(NSUInteger)index];
  [self commit];
}

- (void)moveRuleFromIndex:(NSInteger)from toIndex:(NSInteger)to {
  const NSInteger n = (NSInteger)_rules.count;
  if (from < 0 || from >= n) {
    return;
  }
  to = MAX(0, MIN(to, n - 1));
  if (to == from) {
    return;
  }
  XNPathfinderRule* r = _rules[(NSUInteger)from];
  [_rules removeObjectAtIndex:(NSUInteger)from];
  [_rules insertObject:r atIndex:(NSUInteger)to];
  [self commit];
}

- (XNPathfinderRule*)duplicateRuleAtIndex:(NSInteger)index {
  if (index < 0 || index >= (NSInteger)_rules.count) {
    return nil;
  }
  XNPathfinderRule* copy = [_rules[(NSUInteger)index] copy];
  copy.identifier = NSUUID.UUID.UUIDString;
  [_rules insertObject:copy atIndex:(NSUInteger)index + 1];
  [self commit];
  return copy;
}

- (void)ruleDidChange:(XNPathfinderRule*)rule {
  [self stampName:rule];
  [self commit];
}

- (XNPathfinderRule*)addSiteRuleForHost:(NSString*)host
                          targetProfile:(NSString*)profileID
                                 action:(XNPathfinderAction)action {
  NSString* pattern = [NSString stringWithFormat:@"*://%@/*", host];
  for (NSInteger i = (NSInteger)_rules.count - 1; i >= 0; --i) {
    XNPathfinderRule* old = _rules[(NSUInteger)i];
    if (old.mode == XNPathfinderMatchModeWildcard &&
        [old.pattern caseInsensitiveCompare:pattern] == NSOrderedSame) {
      [_rules removeObjectAtIndex:(NSUInteger)i];
    }
  }
  XNPathfinderRule* r = [XNPathfinderRule ruleWithPattern:pattern
                                                     mode:XNPathfinderMatchModeWildcard
                                            targetProfile:action == XNPathfinderActionIgnore ? nil : profileID
                                                   action:action];
  [self insertRule:r atIndex:0];
  return r;
}

#pragma mark Profiles

- (NSArray<XNPathfinderProfile*>*)profiles {
  return _profilesProvider ? _profilesProvider() : @[];
}

- (XNPathfinderProfile*)profileWithID:(NSString*)identifier {
  if (!identifier) {
    return nil;
  }
  for (XNPathfinderProfile* p in self.profiles) {
    if ([p.identifier isEqualToString:identifier]) {
      return p;
    }
  }
  return nil;
}

#pragma mark Decision

- (void)noteRoutedURL:(NSString*)url {
  NSString* key = [XNPathfinderMatcher normalizedURL:url];
  const NSDate* now = [self now];
  for (NSString* k in [_routed allKeys]) {  // Drop expired entries.
    if ([now timeIntervalSinceDate:_routed[k]] > _loopGuardSeconds) {
      [_routed removeObjectForKey:k];
    }
  }
  _routed[key] = [self now];
}

- (BOOL)wasRecentlyRouted:(NSString*)url {
  NSDate* when = _routed[[XNPathfinderMatcher normalizedURL:url]];
  return when && [[self now] timeIntervalSinceDate:when] <= _loopGuardSeconds;
}

- (XNPathfinderDecision*)decisionForNavigation:(XNPathfinderNavigation*)nav {
  XNPathfinderDecision* d = [[XNPathfinderDecision alloc] init];
  auto none = ^(NSString* why) {
    d.kind = XNPathfinderDecisionNone;
    d.reason = why;
    return d;
  };
  if (!_enabled) return none(@"disabled");
  if (nav.privateWindow) return none(@"private window");
  if (!nav.mainFrame) return none(@"not the main frame");
  if (nav.sameDocument) return none(@"same-document navigation");
  if (![XNPathfinderMatcher isRoutableURL:nav.url]) return none(@"not a web URL");
  if (nav.openedByRoute || [self wasRecentlyRouted:nav.url]) return none(@"opened by a route");
  NSInteger i = [XNPathfinderMatcher indexOfFirstRuleIn:_rules forURL:nav.url];
  if (i == NSNotFound) return none(@"no rule");
  XNPathfinderRule* rule = _rules[(NSUInteger)i];
  d.rule = rule;
  if (rule.action == XNPathfinderActionIgnore) return none(@"ignored by rule");
  XNPathfinderProfile* target = [self profileWithID:rule.targetProfileID];
  if (!target) return none(@"target profile missing");
  if ([target.identifier isEqualToString:nav.sourceProfileID]) return none(@"already in the target profile");
  if (!rule.alwaysRoute && !nav.hasAccessProblem) {
    return none(nav.awaitingTitle ? @"page loaded (title pending)" : @"profile can open the page");
  }
  d.target = target;
  d.kind = (rule.action == XNPathfinderActionAuto && _autoRoutingEnabled)
               ? XNPathfinderDecisionAuto
               : XNPathfinderDecisionAsk;
  return d;
}

#pragma mark JSON

- (NSData*)exportJSON {
  return [NSJSONSerialization dataWithJSONObject:[self dictionaryRepresentation]
                                         options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                           error:nil];
}

- (NSInteger)importJSON:(NSData*)data replace:(BOOL)replace {
  id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  NSArray* items = nil;
  if ([obj isKindOfClass:NSDictionary.class]) {
    items = [obj[@"rules"] isKindOfClass:NSArray.class] ? obj[@"rules"] : nil;
  } else if ([obj isKindOfClass:NSArray.class]) {
    items = obj;
  }
  if (!items) {
    return -1;
  }
  NSMutableArray<XNPathfinderRule*>* read = [NSMutableArray array];
  for (id item in items) {
    XNPathfinderRule* r = [XNPathfinderRule ruleFromDictionary:item];
    if (r) {
      r.identifier = NSUUID.UUID.UUIDString;  // Never collides with existing rules.
      [read addObject:r];
    }
  }
  if (replace) {
    [_rules removeAllObjects];
  }
  [_rules addObjectsFromArray:read];
  [self commit];
  return (NSInteger)read.count;
}

@end

#pragma mark - Probe result

@implementation XNPathfinderProbeResult
+ (instancetype)resultWithStatus:(NSInteger)status
                        finalURL:(NSString*)finalURL
                            body:(NSString*)body {
  XNPathfinderProbeResult* r = [[XNPathfinderProbeResult alloc] init];
  r.statusCode = status;
  r.finalURL = finalURL;
  r.body = body;
  return r;
}
@end

#pragma mark - Site rule

@implementation XNPathfinderSiteRule
+ (instancetype)ruleWithIdentifier:(NSString*)identifier hosts:(NSArray<NSString*>*)hosts {
  XNPathfinderSiteRule* r = [[XNPathfinderSiteRule alloc] init];
  r.identifier = identifier;
  NSMutableArray* lower = [NSMutableArray array];
  for (NSString* h in hosts) {
    [lower addObject:h.lowercaseString];
  }
  r.hosts = lower;
  return r;
}

- (BOOL)matchesURL:(NSString*)url {
  if (![XNPathfinderMatcher isRoutableURL:url]) {
    return NO;
  }
  return [_hosts containsObject:HostOfURL(url)];
}

- (NSString*)documentKeyForURL:(NSString*)url {
  NSURLComponents* c = [NSURLComponents componentsWithString:url];
  NSString* host = c.host.lowercaseString ?: @"";
  NSString* path = c.path ?: @"";
  static NSRegularExpression* re;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    re = [NSRegularExpression regularExpressionWithPattern:@"^(.*?/(?:d|folders)/(?:e/)?)([A-Za-z0-9_-]{8,})"
                                                   options:0
                                                     error:nil];
  });
  NSTextCheckingResult* m = [re firstMatchInString:path options:0 range:NSMakeRange(0, path.length)];
  if (m) {
    return [NSString stringWithFormat:@"%@%@%@", host, [path substringWithRange:[m rangeAtIndex:1]],
                                      [path substringWithRange:[m rangeAtIndex:2]]];
  }
  for (NSURLQueryItem* q in c.queryItems) {  // drive.google.com/open?id=<id>
    if ([q.name isEqualToString:@"id"] && q.value.length) {
      return [NSString stringWithFormat:@"%@/id/%@", host, q.value];
    }
  }
  return [host stringByAppendingString:path];
}
@end

#pragma mark - Smart check

static NSMutableArray<XNPathfinderSiteRule*>* gSiteRules;

static NSMutableArray<XNPathfinderSiteRule*>* DefaultSiteRules() {
  return [@[ [XNPathfinderSiteRule
      ruleWithIdentifier:@"google-docs"
                   hosts:@[ @"docs.google.com", @"drive.google.com", @"sheets.google.com",
                            @"slides.google.com", @"forms.google.com" ]] ] mutableCopy];
}

@implementation XNPathfinderSmartCheck {
  NSMutableDictionary<NSString*, NSDictionary*>* _cache;
  NSInteger _probeCount;
}

+ (NSMutableArray<XNPathfinderSiteRule*>*)mutableSiteRules {
  if (!gSiteRules) {
    gSiteRules = DefaultSiteRules();
  }
  return gSiteRules;
}
+ (NSArray<XNPathfinderSiteRule*>*)siteRules {
  return [self mutableSiteRules];
}
+ (void)addSiteRule:(XNPathfinderSiteRule*)rule {
  [[self mutableSiteRules] addObject:rule];
}
+ (void)resetSiteRules {
  gSiteRules = DefaultSiteRules();
}
+ (XNPathfinderSiteRule*)siteRuleForURL:(NSString*)url {
  for (XNPathfinderSiteRule* r in [self mutableSiteRules]) {
    if ([r matchesURL:url]) {
      return r;
    }
  }
  return nil;
}

static BOOL IsGoogleSignInURL(NSString* url) {
  NSString* host = HostOfURL(url);
  return [host hasPrefix:@"accounts.google."];
}

+ (NSString*)documentURLForNavigationURL:(NSString*)url {
  if ([self siteRuleForURL:url]) {
    return url;
  }
  if (IsGoogleSignInURL(url)) {
    for (NSURLQueryItem* q in [NSURLComponents componentsWithString:url].queryItems) {
      if (([q.name isEqualToString:@"continue"] || [q.name isEqualToString:@"followup"]) &&
          q.value.length && [self siteRuleForURL:q.value]) {
        return q.value;
      }
    }
  }
  return nil;
}

// Titles Google shows when the signed-in account may not open the document.
+ (BOOL)titleLooksLikeAccessError:(NSString*)title {
  NSString* t = title.lowercaseString;
  if (t.length == 0) {
    return NO;
  }
  for (NSString* marker in @[ @"you need access", @"you need permission", @"request access",
                              @"access denied", @"permission denied" ]) {
    if ([t containsString:marker]) {
      return YES;
    }
  }
  return NO;
}

static BOOL TitleLooksLikeSignIn(NSString* title) {
  NSString* t = title.lowercaseString;
  return [t hasPrefix:@"sign in"] || [t hasPrefix:@"sign-in"] || [t containsString:@"google accounts"];
}

+ (BOOL)navigationLooksDenied:(NSString*)url statusCode:(NSInteger)status title:(NSString*)title {
  if (![self documentURLForNavigationURL:url]) {
    return NO;
  }
  return status == 401 || status == 403 || IsGoogleSignInURL(url) ||
         [self titleLooksLikeAccessError:title];
}

+ (NSString*)titleFromHTML:(NSString*)html {
  if (html.length == 0) {
    return nil;
  }
  NSRange open = [html rangeOfString:@"<title" options:NSCaseInsensitiveSearch];
  if (open.location == NSNotFound) {
    return nil;
  }
  NSRange gt = [html rangeOfString:@">" options:0
                             range:NSMakeRange(open.location, html.length - open.location)];
  if (gt.location == NSNotFound) {
    return nil;
  }
  NSUInteger start = NSMaxRange(gt);
  NSRange close = [html rangeOfString:@"</title" options:NSCaseInsensitiveSearch
                                range:NSMakeRange(start, html.length - start)];
  if (close.location == NSNotFound) {
    return nil;
  }
  NSString* t = Trimmed([html substringWithRange:NSMakeRange(start, close.location - start)]);
  t = [t stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
  t = [t stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
  t = [t stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
  return t.length ? t : nil;
}

+ (XNPathfinderAccess)classifyProbe:(XNPathfinderProbeResult*)result {
  if (result.finalURL.length && IsGoogleSignInURL(result.finalURL)) {
    return XNPathfinderAccessNotSignedIn;
  }
  switch (result.statusCode) {
    case 401: return XNPathfinderAccessNotSignedIn;
    case 403:
    case 404: return XNPathfinderAccessDenied;
    case 200: {
      NSString* title = [self titleFromHTML:result.body];
      if ([self titleLooksLikeAccessError:title]) {
        return XNPathfinderAccessDenied;
      }
      if (TitleLooksLikeSignIn(title)) {
        return XNPathfinderAccessNotSignedIn;
      }
      return title.length ? XNPathfinderAccessHasAccess : XNPathfinderAccessUnknown;
    }
    default: return XNPathfinderAccessUnknown;
  }
}

- (instancetype)init {
  if ((self = [super init])) {
    _cache = [NSMutableDictionary dictionary];
    _cacheSeconds = 300;
  }
  return self;
}

- (NSDate*)now {
  return _clock ? _clock() : NSDate.date;
}

- (NSInteger)probeCount {
  return _probeCount;
}

- (void)clearCache {
  [_cache removeAllObjects];
}

- (void)checkURL:(NSString*)url
    sourceProfileID:(NSString*)sourceProfileID
           profiles:(NSArray<XNPathfinderProfile*>*)profiles
    includeUnloaded:(BOOL)includeUnloaded
         completion:(void (^)(NSArray<XNPathfinderProfile*>*, NSArray<XNPathfinderProfile*>*))completion {
  NSString* docURL = [XNPathfinderSmartCheck documentURLForNavigationURL:url];
  XNPathfinderSiteRule* site = docURL ? [XNPathfinderSmartCheck siteRuleForURL:docURL] : nil;
  id<XNPathfinderProber> prober = _prober;
  if (!site || !prober) {
    completion(@[], @[]);
    return;
  }
  NSString* docKey = [site documentKeyForURL:docURL];
  NSMutableArray<XNPathfinderProfile*>* notChecked = [NSMutableArray array];
  NSMutableArray<XNPathfinderProfile*>* toProbe = [NSMutableArray array];
  NSMutableDictionary<NSString*, NSNumber*>* results = [NSMutableDictionary dictionary];
  NSMutableArray<XNPathfinderProfile*>* candidates = [NSMutableArray array];
  for (XNPathfinderProfile* p in profiles) {
    if ([p.identifier isEqualToString:sourceProfileID]) {
      continue;
    }
    if (!p.loaded && !includeUnloaded) {
      [notChecked addObject:p];
      continue;
    }
    [candidates addObject:p];
    NSString* cacheKey = [NSString stringWithFormat:@"%@|%@", docKey, p.identifier];
    NSDictionary* hit = _cache[cacheKey];
    if (hit && [[self now] timeIntervalSinceDate:hit[@"date"]] < _cacheSeconds) {
      results[p.identifier] = hit[@"access"];
    } else {
      [toProbe addObject:p];
    }
  }
  __block NSUInteger pending = toProbe.count;
  void (^finish)(void) = ^{
    NSMutableArray* withAccess = [NSMutableArray array];
    for (XNPathfinderProfile* p in candidates) {
      if ([results[p.identifier] integerValue] == XNPathfinderAccessHasAccess) {
        [withAccess addObject:p];
      }
    }
    completion(withAccess, notChecked);
  };
  if (pending == 0) {
    finish();
    return;
  }
  for (XNPathfinderProfile* p in toProbe) {
    ++_probeCount;
    [prober probeURL:docURL
           inProfile:p
          completion:^(XNPathfinderProbeResult* r) {
            XNPathfinderAccess access = [XNPathfinderSmartCheck classifyProbe:r];
            results[p.identifier] = @(access);
            if (access != XNPathfinderAccessUnknown) {
              self->_cache[[NSString stringWithFormat:@"%@|%@", docKey, p.identifier]] =
                  @{@"access" : @(access), @"date" : [self now]};
            }
            if (--pending == 0) {
              finish();
            }
          }];
  }
}

@end

#pragma mark - Coordinator

@implementation XNPathfinderCoordinator {
  XNPathfinderStore* _store;
  XNPathfinderSmartCheck* _smart;
  NSMutableSet<NSString*>* _inFlight;
}

- (instancetype)initWithStore:(XNPathfinderStore*)store smartCheck:(XNPathfinderSmartCheck*)smart {
  if ((self = [super init])) {
    _store = store;
    _smart = smart;
    _inFlight = [NSMutableSet set];
  }
  return self;
}

- (XNPathfinderStore*)store { return _store; }
- (XNPathfinderSmartCheck*)smartCheck { return _smart; }

static NSString* HostForSuggestion(NSString* url) {
  return HostOfURL(url);
}

- (void)routeURL:(NSString*)url
       toProfile:(XNPathfinderProfile*)profile
         context:(id)context
   closeOriginal:(BOOL)close
        showToast:(XNPathfinderSuggestion*)toast {
  id<XNPathfinderHost> host = _host;
  [_store noteRoutedURL:url];
  XNPathfinderStore* store = _store;
  [host pathfinder:self
           openURL:url
         inProfile:profile
        forContext:context
     closeOriginal:close
        completion:^(dispatch_block_t undo) {
          if (!toast) {
            return;
          }
          toast.onUndo = ^{
            if (undo) undo();
            [store noteRoutedURL:url];  // Do not bounce straight back into a route.
          };
          [host pathfinder:self showSuggestion:toast forContext:context];
        }];
}

- (XNPathfinderSuggestion*)suggestionKind:(XNPathfinderSuggestionKind)kind
                                      url:(NSString*)url
                                   target:(XNPathfinderProfile*)target
                                  context:(id)context {
  XNPathfinderSuggestion* s = [[XNPathfinderSuggestion alloc] init];
  s.kind = kind;
  s.url = url;
  s.host = HostForSuggestion(url);
  s.target = target;
  XNPathfinderStore* store = _store;
  __weak XNPathfinderCoordinator* weakSelf = self;
  s.onSwitch = ^(XNPathfinderProfile* p) {
    [weakSelf routeURL:url toProfile:p context:context closeOriginal:store.closeOriginalTab showToast:nil];
  };
  s.onAlways = ^(XNPathfinderProfile* p) {
    [store addSiteRuleForHost:HostForSuggestion(url) targetProfile:p.identifier action:XNPathfinderActionAuto];
    [weakSelf routeURL:url toProfile:p context:context closeOriginal:store.closeOriginalTab showToast:nil];
  };
  s.onNever = ^{
    [store addSiteRuleForHost:HostForSuggestion(url) targetProfile:nil action:XNPathfinderActionIgnore];
  };
  return s;
}

- (XNPathfinderDecision*)handleNavigation:(XNPathfinderNavigation*)nav context:(id)context {
  XNPathfinderDecision* d = [_store decisionForNavigation:nav];
  if (d.kind == XNPathfinderDecisionAuto) {
    XNPathfinderSuggestion* toast = [self suggestionKind:XNPathfinderSuggestionKindAuto
                                                     url:nav.url
                                                  target:d.target
                                                 context:context];
    [self routeURL:nav.url toProfile:d.target context:context closeOriginal:NO showToast:toast];
  } else if (d.kind == XNPathfinderDecisionAsk) {
    [_host pathfinder:self
        showSuggestion:[self suggestionKind:XNPathfinderSuggestionKindAsk url:nav.url target:d.target context:context]
            forContext:context];
  } else if (_store.smartCheckEnabled && [d.reason isEqualToString:@"no rule"]) {
    [self smartCheckNavigation:nav context:context includeUnloaded:NO];
  }
  return d;
}

- (void)smartCheckNavigation:(XNPathfinderNavigation*)nav
                     context:(id)context
             includeUnloaded:(BOOL)includeUnloaded {
  NSString* checkedURL = nav.finalURL.length ? nav.finalURL : nav.url;
  // A sign-in page's own URL is not the document: the navigation's requested
  // URL (or the sign-in page's continue= target) is.
  NSString* docURL = [XNPathfinderSmartCheck documentURLForNavigationURL:nav.url]
                         ?: [XNPathfinderSmartCheck documentURLForNavigationURL:checkedURL];
  if (!docURL || nav.awaitingTitle) {
    return;
  }
  const BOOL denied =
      [XNPathfinderSmartCheck navigationLooksDenied:docURL statusCode:nav.responseStatus title:nav.title] ||
      [XNPathfinderSmartCheck navigationLooksDenied:checkedURL statusCode:nav.responseStatus title:nav.title];
  if (!denied) {
    return;  // The gate: this profile opened it fine.
  }
  NSString* key = docURL;
  if ([_inFlight containsObject:key]) {
    return;
  }
  [_inFlight addObject:key];
  __weak XNPathfinderCoordinator* weakSelf = self;
  [_smart checkURL:docURL
      sourceProfileID:nav.sourceProfileID
             profiles:_store.profiles
      includeUnloaded:includeUnloaded
           completion:^(NSArray<XNPathfinderProfile*>* withAccess, NSArray<XNPathfinderProfile*>* notChecked) {
             XNPathfinderCoordinator* s = weakSelf;
             if (!s) {
               return;
             }
             [s->_inFlight removeObject:key];
             if (withAccess.count == 0) {
               return;
             }
             XNPathfinderSuggestion* sug = [s suggestionKind:XNPathfinderSuggestionKindSmart
                                                         url:docURL
                                                      target:withAccess.firstObject
                                                     context:context];
             sug.otherTargets = [withAccess subarrayWithRange:NSMakeRange(1, withAccess.count - 1)];
             sug.offersCheckOthers = notChecked.count > 0 && !includeUnloaded;
             sug.onCheckOthers = ^{
               [s smartCheckNavigation:nav context:context includeUnloaded:YES];
             };
             [s->_host pathfinder:s showSuggestion:sug forContext:context];
           }];
}

@end
