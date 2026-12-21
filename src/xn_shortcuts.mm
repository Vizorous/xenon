// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/xn_shortcuts.h"

NSNotificationName const XNShortcutsDidChangeNotification = @"XNShortcutsDidChangeNotification";
NSString* const kXNShortcutCustomizedSectionTitle = @"Customized Shortcuts";
NSString* const kXNShortcutChromiumSectionTitle = @"Chromium Shortcuts (read-only)";

namespace {

const NSEventModifierFlags kCtrl = NSEventModifierFlagControl;
const NSEventModifierFlags kOpt = NSEventModifierFlagOption;
const NSEventModifierFlags kShift = NSEventModifierFlagShift;
const NSEventModifierFlags kCmd = NSEventModifierFlagCommand;
const NSEventModifierFlags kModMask = kCtrl | kOpt | kShift | kCmd;

NSString* const kDefaultsKey = @"XNShortcuts";
const NSInteger kFormatVersion = 1;

NSString* Char(unichar c) {
  return [NSString stringWithCharacters:&c length:1];
}

// Shifted US punctuation and digits back to their key.
NSDictionary<NSString*, NSString*>* ShiftedKeys() {
  static NSDictionary* map = @{
    @"{" : @"[", @"}" : @"]", @"|" : @"\\", @":" : @";", @"\"" : @"'", @"<" : @",",
    @">" : @".", @"?" : @"/", @"~" : @"`", @"_" : @"-", @"+" : @"=", @"!" : @"1",
    @"@" : @"2", @"#" : @"3", @"$" : @"4", @"%" : @"5", @"^" : @"6", @"&" : @"7",
    @"*" : @"8", @"(" : @"9", @")" : @"0",
  };
  return map;
}

// Named keys: canonical token -> menu key equivalent.
NSDictionary<NSString*, NSString*>* NamedKeyEquivalents() {
  static NSDictionary* map = ^{
    NSMutableDictionary* m = [@{
      @"↑" : Char(NSUpArrowFunctionKey),
      @"↓" : Char(NSDownArrowFunctionKey),
      @"←" : Char(NSLeftArrowFunctionKey),
      @"→" : Char(NSRightArrowFunctionKey),
      @"⇥" : @"\t",
      @"↩" : @"\r",
      @"⎋" : @"\x1b",
      @"⌫" : @"\b",
      @"⌦" : Char(NSDeleteFunctionKey),
      @"↖" : Char(NSHomeFunctionKey),
      @"↘" : Char(NSEndFunctionKey),
      @"⇞" : Char(NSPageUpFunctionKey),
      @"⇟" : Char(NSPageDownFunctionKey),
      @"Space" : @" ",
    } mutableCopy];
    for (int i = 1; i <= 20; ++i) {
      m[[NSString stringWithFormat:@"F%d", i]] = Char((unichar)(NSF1FunctionKey + i - 1));
    }
    return [m copy];
  }();
  return map;
}

BOOL IsFunctionKeyToken(NSString* key) {
  return key.length >= 2 && [key characterAtIndex:0] == 'F' &&
         [[NSCharacterSet decimalDigitCharacterSet] characterIsMember:[key characterAtIndex:1]];
}

// One character (from an event, a key equivalent or typed text) as a key
// token; |shift| is set for shifted punctuation. Nil when it is no key.
NSString* TokenForCharacter(NSString* s, BOOL* shift) {
  if (s.length == 0) {
    return nil;
  }
  unichar c = [s characterAtIndex:0];
  if (s.length == 1) {
    switch (c) {
      case '\t': return @"⇥";
      case 0x19: *shift = YES; return @"⇥";  // Back tab.
      case '\r': case '\n': case 0x03: return @"↩";
      case 0x1b: return @"⎋";
      case 0x7f: case '\b': return @"⌫";
      case ' ': return @"Space";
      case NSUpArrowFunctionKey: return @"↑";
      case NSDownArrowFunctionKey: return @"↓";
      case NSLeftArrowFunctionKey: return @"←";
      case NSRightArrowFunctionKey: return @"→";
      case NSDeleteFunctionKey: return @"⌦";
      case NSHomeFunctionKey: return @"↖";
      case NSEndFunctionKey: return @"↘";
      case NSPageUpFunctionKey: return @"⇞";
      case NSPageDownFunctionKey: return @"⇟";
      default: break;
    }
    if (c >= NSF1FunctionKey && c <= NSF1FunctionKey + 19) {
      return [NSString stringWithFormat:@"F%d", (int)(c - NSF1FunctionKey + 1)];
    }
    if (c >= 0xF700 && c <= 0xF8FF) {
      return nil;  // Other function keys (insert, help...).
    }
    if (c < 0x20) {
      return nil;
    }
    if ([@"↑↓←→⇥↩⎋⌫⌦↖↘⇞⇟" rangeOfString:s].location != NSNotFound) {
      return s;
    }
    if (c == 0x23CE || c == 0x2324) {  // ⏎ ⌤
      return @"↩";
    }
    if (NSString* base = ShiftedKeys()[s]) {
      *shift = YES;
      return base;
    }
  }
  // A composed character (letters with accents, other layouts).
  NSRange whole = [s rangeOfComposedCharacterSequenceAtIndex:0];
  if (whole.length != s.length) {
    return nil;
  }
  NSString* upper = s.uppercaseString;
  return upper;
}

NSEventModifierFlags ModifierForWord(NSString* w) {
  static NSDictionary<NSString*, NSNumber*>* words = @{
    @"cmd" : @(kCmd), @"command" : @(kCmd), @"⌘" : @(kCmd), @"meta" : @(kCmd), @"super" : @(kCmd),
    @"shift" : @(kShift), @"⇧" : @(kShift), @"opt" : @(kOpt), @"option" : @(kOpt), @"alt" : @(kOpt),
    @"⌥" : @(kOpt), @"ctrl" : @(kCtrl), @"control" : @(kCtrl), @"ctl" : @(kCtrl), @"⌃" : @(kCtrl),
    @"^" : @(kCtrl),
  };
  return (NSEventModifierFlags)[words[w] unsignedIntegerValue];
}

NSString* KeyForWord(NSString* w, BOOL* shift) {
  static NSDictionary<NSString*, NSString*>* names = @{
    @"space" : @"Space", @"spacebar" : @"Space", @"tab" : @"⇥", @"return" : @"↩",
    @"enter" : @"↩", @"esc" : @"⎋", @"escape" : @"⎋", @"delete" : @"⌫", @"del" : @"⌫",
    @"backspace" : @"⌫", @"bksp" : @"⌫", @"forwarddelete" : @"⌦", @"fwddelete" : @"⌦",
    @"fwddel" : @"⌦", @"up" : @"↑", @"uparrow" : @"↑", @"arrowup" : @"↑", @"down" : @"↓",
    @"downarrow" : @"↓", @"arrowdown" : @"↓", @"left" : @"←", @"leftarrow" : @"←",
    @"arrowleft" : @"←", @"right" : @"→", @"rightarrow" : @"→", @"arrowright" : @"→",
    @"home" : @"↖", @"end" : @"↘", @"pageup" : @"⇞", @"pgup" : @"⇞", @"pagedown" : @"⇟",
    @"pgdn" : @"⇟", @"comma" : @",", @"period" : @".", @"dot" : @".", @"slash" : @"/",
    @"backslash" : @"\\", @"semicolon" : @";", @"quote" : @"'", @"apostrophe" : @"'",
    @"minus" : @"-", @"dash" : @"-", @"hyphen" : @"-", @"equal" : @"=", @"equals" : @"=",
    @"bracketleft" : @"[", @"leftbracket" : @"[", @"bracketright" : @"]",
    @"rightbracket" : @"]", @"grave" : @"`", @"backtick" : @"`", @"backquote" : @"`",
  };
  if (NSString* k = names[w]) {
    return k;
  }
  if ([w isEqualToString:@"plus"]) {
    *shift = YES;
    return @"=";
  }
  if (w.length >= 2 && w.length <= 3 && [w characterAtIndex:0] == 'f') {
    NSInteger n = [w substringFromIndex:1].integerValue;
    if (n >= 1 && n <= 20 &&
        [[NSString stringWithFormat:@"f%ld", (long)n] isEqualToString:w]) {
      return [NSString stringWithFormat:@"F%ld", (long)n];
    }
  }
  return nil;
}

BOOL IsModifierGlyph(unichar c) {
  return c == 0x2303 || c == 0x2325 || c == 0x21E7 || c == 0x2318 || c == '^';
}

NSEventModifierFlags ModifierForGlyph(unichar c) {
  switch (c) {
    case 0x2303: case '^': return kCtrl;
    case 0x2325: return kOpt;
    case 0x21E7: return kShift;
    case 0x2318: return kCmd;
    default: return 0;
  }
}

// One word (no separators left): modifiers and / or one key. NO when the
// word is neither.
BOOL ParseWord(NSString* word, NSEventModifierFlags* mods, NSString** key) {
  if (!word.length) {
    return YES;
  }
  // Leading modifier glyphs ("⌘⇧P", "⌃⌘→", "^c").
  NSUInteger i = 0;
  while (i < word.length && IsModifierGlyph([word characterAtIndex:i]) &&
         !([word characterAtIndex:i] == '^' && i + 1 == word.length && i > 0)) {
    *mods |= ModifierForGlyph([word characterAtIndex:i]);
    ++i;
  }
  NSString* rest = [word substringFromIndex:i];
  if (!rest.length) {
    return YES;
  }
  NSString* lower = rest.lowercaseString;
  if (NSEventModifierFlags m = ModifierForWord(lower)) {
    *mods |= m;
    return YES;
  }
  BOOL shift = NO;
  NSString* k = KeyForWord(lower, &shift);
  if (!k) {
    // "ctrl-alt-del": dashes separate words inside one token.
    if (rest.length > 1 && [rest containsString:@"-"]) {
      NSArray<NSString*>* parts = [rest componentsSeparatedByString:@"-"];
      for (NSUInteger p = 0; p < parts.count; ++p) {
        NSString* part = parts[p];
        if (!part.length) {
          if (p + 1 == parts.count && p > 0) {  // Trailing "-": the minus key.
            if (*key) return NO;
            *key = @"-";
          }
          continue;
        }
        if (!ParseWord(part, mods, key)) {
          return NO;
        }
      }
      return YES;
    }
    if ([rest rangeOfComposedCharacterSequenceAtIndex:0].length == rest.length) {
      k = TokenForCharacter(rest, &shift);
    }
  }
  if (!k || *key) {
    return NO;  // Unknown word, or a second key.
  }
  *key = k;
  if (shift) {
    *mods |= kShift;
  }
  return YES;
}

XNKeyCombo* Parse(NSString* text, BOOL allowPartial) {
  NSString* s = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!s.length) {
    return nil;
  }
  NSEventModifierFlags mods = 0;
  NSString* key = nil;
  // A literal "+" or "-" key at the end ("cmd +", "⌘-", "cmd++", "ctrl--").
  if (s.length == 1 && ([s isEqualToString:@"+"] || [s isEqualToString:@"-"])) {
    key = [s isEqualToString:@"+"] ? @"=" : @"-";
    mods |= [s isEqualToString:@"+"] ? kShift : 0;
    s = @"";
  } else if (s.length >= 2) {
    unichar last = [s characterAtIndex:s.length - 1];
    unichar prev = [s characterAtIndex:s.length - 2];
    if ((last == '+' || last == '-') &&
        (prev == '+' || prev == '-' || prev == ' ' || IsModifierGlyph(prev))) {
      key = last == '+' ? @"=" : @"-";
      mods |= last == '+' ? kShift : 0;
      NSUInteger cut = (prev == '+' || prev == '-') ? 2 : 1;
      s = [s substringToIndex:s.length - cut];
    }
  }
  NSMutableCharacterSet* separators = [NSMutableCharacterSet whitespaceCharacterSet];
  [separators addCharactersInString:@"+"];
  for (NSString* word in [s componentsSeparatedByCharactersInSet:separators]) {
    NSString* parsedKey = nil;
    if (!ParseWord(word, &mods, &parsedKey)) {
      return nil;
    }
    if (parsedKey) {
      if (key) {
        return nil;
      }
      key = parsedKey;
    }
  }
  if (!key && !mods) {
    return nil;
  }
  if (!key && !allowPartial) {
    return nil;
  }
  return [XNKeyCombo comboWithModifiers:mods key:key];
}

NSSet<NSString*>* WebsiteCombos() {
  static NSSet* set = [NSSet setWithArray:@[
    @"⌘K", @"⌘/", @"⌘B", @"⌘I", @"⌘U", @"⌘E", @"⌘J", @"⌘F", @"⌘G", @"⌘S", @"⌘P", @"⌘O",
    @"⌘L", @"⌘D", @"⌘[", @"⌘]", @"⌘↩", @"⌘.", @"⌘\\", @"⌘;", @"⌘'", @"⇧⌘K", @"⇧⌘P",
    @"⇧⌘F", @"⇧⌘L", @"⇧⌘E", @"⇧⌘/", @"⇧⌘7", @"⇧⌘8", @"⇧⌘X", @"⌥⌘K", @"⌥⌘↑", @"⌥⌘↓",
  ]];
  return set;
}

}  // namespace

#pragma mark - XNKeyCombo

@implementation XNKeyCombo

+ (instancetype)comboWithModifiers:(NSEventModifierFlags)modifiers key:(NSString*)key {
  NSEventModifierFlags m = modifiers & kModMask;
  if (!key.length && !m) {
    return nil;
  }
  XNKeyCombo* c = [[self alloc] init];
  c->_modifiers = m;
  c->_key = key.length ? [key copy] : nil;
  return c;
}

+ (instancetype)comboFromString:(NSString*)text {
  return Parse(text, NO);
}

+ (instancetype)queryFromString:(NSString*)text {
  return Parse(text, YES);
}

+ (instancetype)comboWithEvent:(NSEvent*)event {
  if (event.type != NSEventTypeKeyDown) {
    return nil;
  }
  NSEventModifierFlags mods = event.modifierFlags & kModMask;
  BOOL shift = NO;
  NSString* key = TokenForCharacter(event.charactersIgnoringModifiers, &shift);
  if (!key) {
    // Dead keys and the like: the physical key.
    static NSDictionary<NSNumber*, NSString*>* codes = @{
      @48 : @"⇥", @36 : @"↩", @76 : @"↩", @53 : @"⎋", @51 : @"⌫", @117 : @"⌦", @49 : @"Space",
      @123 : @"←", @124 : @"→", @125 : @"↓", @126 : @"↑", @115 : @"↖", @119 : @"↘", @116 : @"⇞",
      @121 : @"⇟", @122 : @"F1", @120 : @"F2", @99 : @"F3", @118 : @"F4", @96 : @"F5", @97 : @"F6",
      @98 : @"F7", @100 : @"F8", @101 : @"F9", @109 : @"F10", @103 : @"F11", @111 : @"F12",
    };
    key = codes[@(event.keyCode)];
  }
  if (!key) {
    return nil;
  }
  if (shift) {
    mods |= kShift;
  }
  return [self comboWithModifiers:mods key:key];
}

+ (instancetype)comboWithKeyEquivalent:(NSString*)keyEquivalent modifierMask:(NSEventModifierFlags)mask {
  if (!keyEquivalent.length) {
    return nil;
  }
  BOOL shift = NO;
  NSString* key = TokenForCharacter(keyEquivalent, &shift);
  if (!key) {
    return nil;
  }
  NSEventModifierFlags mods = mask & kModMask;
  unichar c = [keyEquivalent characterAtIndex:0];
  if (shift || (keyEquivalent.length == 1 && c < 0x80 && isupper(c))) {
    mods |= kShift;
  }
  return [self comboWithModifiers:mods key:key];
}

- (id)copyWithZone:(NSZone*)zone {
  return self;
}

- (BOOL)isEqual:(id)other {
  if (![other isKindOfClass:XNKeyCombo.class]) {
    return NO;
  }
  XNKeyCombo* o = other;
  return o->_modifiers == _modifiers && (o->_key == _key || [o->_key isEqualToString:_key]);
}

- (NSUInteger)hash {
  return _key.hash ^ (NSUInteger)_modifiers;
}

- (NSString*)canonicalString {
  NSMutableString* s = [NSMutableString string];
  if (_modifiers & kCtrl) [s appendString:@"⌃"];
  if (_modifiers & kOpt) [s appendString:@"⌥"];
  if (_modifiers & kShift) [s appendString:@"⇧"];
  if (_modifiers & kCmd) [s appendString:@"⌘"];
  if (_key) [s appendString:_key];
  return s;
}

- (NSString*)description {
  return self.canonicalString;
}

- (NSString*)menuKeyEquivalent {
  if (!_key) {
    return @"";
  }
  if (NSString* named = NamedKeyEquivalents()[_key]) {
    return named;
  }
  return _key.lowercaseString;
}

- (NSEventModifierFlags)menuModifierMask {
  return _modifiers;
}

- (BOOL)isComplete {
  return _key != nil && _modifiers != 0;
}

- (BOOL)isUsableAsShortcut {
  if (!_key) {
    return NO;
  }
  // Option alone types characters and moves by word in every text field, so a
  // Xenon binding on it would swallow text input: Cmd or Ctrl is required.
  return (_modifiers & (kCmd | kCtrl)) != 0 || IsFunctionKeyToken(_key);
}

- (BOOL)commonlyUsedByWebsites {
  return [WebsiteCombos() containsObject:self.canonicalString];
}

- (BOOL)queryMatchesCombo:(XNKeyCombo*)combo {
  if (!combo) {
    return NO;
  }
  if (_key && _modifiers) {
    return [self isEqual:combo];
  }
  if (_key) {
    return [combo.key isEqualToString:_key];
  }
  return (combo.modifiers & _modifiers) == _modifiers;
}

- (BOOL)matchesEvent:(NSEvent*)event {
  return [self isEqual:[XNKeyCombo comboWithEvent:event]];
}

@end

#pragma mark - Commands and registry

NSString* XNShortcutCategoryTitle(XNShortcutCategory category) {
  switch (category) {
    case XNShortcutCategoryTabs: return @"Tabs";
    case XNShortcutCategorySpaces: return @"Spaces and Profiles";
    case XNShortcutCategorySidebar: return @"Sidebar";
    case XNShortcutCategoryNavigation: return @"Navigation";
    case XNShortcutCategoryPage: return @"Page";
    case XNShortcutCategoryWindow: return @"Window";
    case XNShortcutCategoryPathfinder: return @"Pathfinder";
    default: return @"";
  }
}

@interface XNShortcutCommand ()
@property(nonatomic, readwrite, copy) NSString* identifier;
@property(nonatomic, readwrite, copy) NSString* name;
@property(nonatomic, readwrite) XNShortcutCategory category;
@property(nonatomic, readwrite, nullable) XNKeyCombo* defaultCombo;
@property(nonatomic, readwrite, nullable) SEL action;
@property(nonatomic, readwrite) NSInteger tag;
@property(nonatomic, readwrite) BOOL editable;
@property(nonatomic, readwrite) NSInteger spaceNumber;
@property(nonatomic) NSInteger browserCommand;  // Zero for responder-only actions.
@end

@implementation XNShortcutCommand
- (NSString*)description {
  return [NSString stringWithFormat:@"<%@ %@>", _identifier, _defaultCombo.canonicalString ?: @"---"];
}
@end

namespace {

XNShortcutCommand* Cmd(NSString* identifier, NSString* name, XNShortcutCategory category,
                       NSString* combo, SEL action, NSInteger browserCommand = 0) {
  XNShortcutCommand* c = [[XNShortcutCommand alloc] init];
  c.identifier = identifier;
  c.name = name;
  c.category = category;
  c.defaultCombo = combo ? [XNKeyCombo comboFromString:combo] : nil;
  c.action = action;
  c.browserCommand = browserCommand;
  c.editable = YES;
  return c;
}

XNShortcutCommand* ReadOnly(NSString* name, NSString* combo, NSInteger browserCommand = 0) {
  XNShortcutCommand* c = Cmd([@"chromium." stringByAppendingString:name], name,
                             XNShortcutCategoryWindow, combo, nullptr, browserCommand);
  c.editable = NO;
  return c;
}

}  // namespace

@implementation XNShortcutRegistry

+ (NSArray<XNShortcutCommand*>*)commands {
  static NSArray* commands = ^{
    NSMutableArray* a = [NSMutableArray array];
    const XNShortcutCategory tabs = XNShortcutCategoryTabs, spaces = XNShortcutCategorySpaces,
            sidebar = XNShortcutCategorySidebar, nav = XNShortcutCategoryNavigation,
            page = XNShortcutCategoryPage, window = XNShortcutCategoryWindow,
            pf = XNShortcutCategoryPathfinder;
    [a addObject:Cmd(@"tab.new", @"New Tab", tabs, @"⌘T", @selector(newTab:), XNBrowserCommandNewTab)];
    [a addObject:Cmd(@"tab.search", @"Search Tabs", tabs, @"⇧⌘A", @selector(searchTabs:))];
    // ⌃⇥ is the recent-tab switcher (Arc); sidebar order keeps Chromium's
    // ⌥⌘→ / ⇧⌘] and can get a key here.
    [a addObject:Cmd(@"tab.recent.next", @"Next Recent Tab", tabs, @"⌃⇥",
                     @selector(selectNextRecentTab:))];
    [a addObject:Cmd(@"tab.recent.previous", @"Previous Recent Tab", tabs, @"⌃⇧⇥",
                     @selector(selectPreviousRecentTab:))];
    [a addObject:Cmd(@"tab.next", @"Next Tab", tabs, nil, @selector(selectNextTab:))];
    [a addObject:Cmd(@"tab.previous", @"Previous Tab", tabs, nil, @selector(selectPreviousTab:))];
    [a addObject:Cmd(@"tab.pin", @"Pin or Unpin Tab", tabs, nil, @selector(togglePinTab:))];
    [a addObject:Cmd(@"tab.archive", @"Archive Tab", tabs, nil, @selector(archiveTab:))];
    [a addObject:Cmd(@"space.new", @"New Space", spaces, @"⌃⌘N", @selector(newSpace:))];
    [a addObject:Cmd(@"space.next", @"Next Space", spaces, @"⌃⌘→", @selector(selectNextSpace:))];
    [a addObject:Cmd(@"space.previous", @"Previous Space", spaces, @"⌃⌘←",
                     @selector(selectPreviousSpace:))];
    for (NSInteger n = 1; n <= 9; ++n) {
      XNShortcutCommand* go = Cmd([NSString stringWithFormat:@"space.go.%ld", (long)n],
                                  [NSString stringWithFormat:@"Go to Space %ld", (long)n], spaces,
                                  [NSString stringWithFormat:@"⌃%ld", (long)n],
                                  @selector(selectSpaceByNumber:));
      go.tag = n;
      go.spaceNumber = n;
      [a addObject:go];
    }
    [a addObject:Cmd(@"space.rename", @"Rename Space", spaces, nil, @selector(renameSpace:))];
    [a addObject:Cmd(@"space.delete", @"Delete Space", spaces, nil, @selector(deleteSpace:))];
    [a addObject:Cmd(@"profiles.manage", @"Manage Profiles", spaces, nil,
                     @selector(showProfilesSettings:))];
    [a addObject:Cmd(@"sidebar.toggle", @"Toggle Sidebar", sidebar, @"⌃⌘S", @selector(toggleSidebar:))];
    // Free combo (⌃⌘S is Toggle Sidebar, ⌃⌘N New Space, ⌃⌘F full screen): ⌃⌘T for Tabs.
    [a addObject:Cmd(@"sidebar.focus", @"Focus Sidebar", sidebar, @"⌃⌘T", @selector(focusSidebar:))];
    [a addObject:Cmd(@"nav.location", @"Open Location", nav, @"⌘L", @selector(focusLocation:))];
    [a addObject:Cmd(@"nav.back", @"Back", nav, @"⌘[", @selector(goBack:))];
    [a addObject:Cmd(@"nav.forward", @"Forward", nav, @"⌘]", @selector(goForward:))];
    [a addObject:Cmd(@"nav.reload", @"Reload Page", nav, @"⌘R", @selector(reloadPage:))];
    [a addObject:Cmd(@"page.bookmark", @"Bookmark This Tab", page, @"⌘D", @selector(bookmarkPage:))];
    [a addObject:Cmd(@"page.savePassword", @"Save Password", page, nil,
                     @selector(showSavePasswordBubble:))];
    [a addObject:Cmd(@"window.new", @"New Window", window, @"⌘N", @selector(newWindow:), XNBrowserCommandNewWindow)];
    [a addObject:Cmd(@"window.settings", @"Settings", window, @"⌘,", @selector(showSettings:), XNBrowserCommandSettings)];
    [a addObject:Cmd(@"pathfinder.switch", @"Switch to Suggested Profile", pf, nil,
                     @selector(pathfinderSwitchProfile:))];
    [a addObject:Cmd(@"pathfinder.dismiss", @"Dismiss Link Suggestion", pf, nil,
                     @selector(pathfinderDismissSuggestion:))];
    [a addObject:Cmd(@"pathfinder.settings", @"Links Settings", pf, nil, @selector(showLinksSettings:))];
    return [a copy];
  }();
  return commands;
}

+ (NSArray<XNShortcutCommand*>*)readOnlyCommands {
  static NSArray* commands = ^{
    NSMutableArray* a = [NSMutableArray array];
    [a addObject:ReadOnly(@"Close Tab", @"⌘W")];
    [a addObject:ReadOnly(@"Close Window", @"⇧⌘W")];
    [a addObject:ReadOnly(@"Reopen Closed Tab", @"⇧⌘T")];
    for (int i = 1; i <= 8; ++i) {
      [a addObject:ReadOnly([NSString stringWithFormat:@"Select Tab %d", i],
                            [NSString stringWithFormat:@"⌘%d", i])];
    }
    [a addObject:ReadOnly(@"Select Last Tab", @"⌘9")];
    [a addObject:ReadOnly(@"Next Tab (alternative)", @"⌥⌘→")];
    [a addObject:ReadOnly(@"Previous Tab (alternative)", @"⌥⌘←")];
    [a addObject:ReadOnly(@"Next Tab (brackets)", @"⇧⌘]")];
    [a addObject:ReadOnly(@"Previous Tab (brackets)", @"⇧⌘[")];
    [a addObject:ReadOnly(@"New Private Window", @"⇧⌘N", XNBrowserCommandNewIncognitoWindow)];
    [a addObject:ReadOnly(@"New Split Tab", @"⌥⌘N")];
    [a addObject:ReadOnly(@"Open File", @"⌘O")];
    [a addObject:ReadOnly(@"Print", @"⌘P", XNBrowserCommandPrint)];
    [a addObject:ReadOnly(@"Save Page As", @"⌘S", XNBrowserCommandSavePage)];
    [a addObject:ReadOnly(@"Find", @"⌘F", XNBrowserCommandFind)];
    [a addObject:ReadOnly(@"Find Next", @"⌘G")];
    [a addObject:ReadOnly(@"Find Previous", @"⇧⌘G")];
    [a addObject:ReadOnly(@"Search the Web", @"⌥⌘F")];
    [a addObject:ReadOnly(@"Copy URL", @"⇧⌘C")];
    [a addObject:ReadOnly(@"History", @"⌘Y", XNBrowserCommandShowHistory)];
    [a addObject:ReadOnly(@"Downloads", @"⇧⌘J", XNBrowserCommandShowDownloads)];
    [a addObject:ReadOnly(@"Bookmark Manager", @"⌥⌘B", XNBrowserCommandShowBookmarks)];
    [a addObject:ReadOnly(@"Bookmark All Tabs", @"⇧⌘D")];
    [a addObject:ReadOnly(@"Home", @"⇧⌘H")];
    [a addObject:ReadOnly(@"Stop Loading", @"⌘.")];
    [a addObject:ReadOnly(@"Reload Ignoring Cache", @"⇧⌘R")];
    [a addObject:ReadOnly(@"Zoom In", @"⌘=")];
    [a addObject:ReadOnly(@"Zoom In (plus)", @"⇧⌘=")];
    [a addObject:ReadOnly(@"Zoom Out", @"⌘-")];
    [a addObject:ReadOnly(@"Actual Size", @"⌘0")];
    [a addObject:ReadOnly(@"Enter Full Screen", @"⌃⌘F")];
    [a addObject:ReadOnly(@"Developer Tools", @"⌥⌘I", XNBrowserCommandDeveloperTools)];
    [a addObject:ReadOnly(@"JavaScript Console", @"⌥⌘J")];
    [a addObject:ReadOnly(@"Inspect Elements", @"⌥⌘C")];
    [a addObject:ReadOnly(@"View Source", @"⌥⌘U")];
    [a addObject:ReadOnly(@"Clear Browsing Data", @"⇧⌘⌫", XNBrowserCommandClearBrowsingData)];
    [a addObject:ReadOnly(@"Help", @"⇧⌘/")];
    return [a copy];
  }();
  return commands;
}

+ (XNShortcutCommand*)commandForBrowserCommand:(XNBrowserCommand)command {
  static NSDictionary* commands = ^{
    NSMutableDictionary* map = [NSMutableDictionary dictionary];
    for (XNShortcutCommand* c in [self.commands arrayByAddingObjectsFromArray:self.readOnlyCommands]) {
      if (c.browserCommand) map[@(c.browserCommand)] = c;
    }
    return [map copy];
  }();
  return commands[@(command)];
}

+ (XNShortcutCommand*)commandWithIdentifier:(NSString*)identifier {
  static NSDictionary<NSString*, XNShortcutCommand*>* byID = ^{
    NSMutableDictionary* d = [NSMutableDictionary dictionary];
    for (XNShortcutCommand* c in self.commands) d[c.identifier] = c;
    for (XNShortcutCommand* c in self.readOnlyCommands) d[c.identifier] = c;
    return [d copy];
  }();
  return identifier ? byID[identifier] : nil;
}

+ (NSString*)displayNameForCommand:(XNShortcutCommand*)command spaceNames:(NSArray<NSString*>*)names {
  NSInteger n = command.spaceNumber;
  if (n < 1) {
    return command.name;
  }
  if (n == 9 && names.count > 9) {
    return [NSString stringWithFormat:@"Go to Last Space (%@)", names.lastObject];
  }
  if ((NSInteger)names.count >= n && names[n - 1].length) {
    return [NSString stringWithFormat:@"Go to %@", names[n - 1]];
  }
  return command.name;
}

+ (NSArray<NSString*>*)essentialCommandIDs {
  return @[
    @"tab.new", @"nav.location", @"tab.search", @"sidebar.toggle", @"space.next", @"space.previous",
    @"space.go.1", @"space.new", @"tab.recent.next", @"window.settings",
  ];
}

+ (NSString*)systemReservedReasonForCombo:(XNKeyCombo*)combo {
  static NSDictionary<NSString*, NSString*>* reserved = @{
    @"⌘⇥" : @"the app switcher",
    @"⇧⌘⇥" : @"the app switcher",
    @"⌘Space" : @"Spotlight",
    @"⌥⌘Space" : @"Finder search",
    @"⌃Space" : @"switching input sources",
    @"⌃⌥Space" : @"switching input sources",
    @"⌃⌘Space" : @"the Character Viewer",
    @"⌥⌘⎋" : @"Force Quit",
    @"⌃↑" : @"Mission Control",
    @"⌃↓" : @"App Exposé",
    @"⌃←" : @"moving between desktops",
    @"⌃→" : @"moving between desktops",
    @"⇧⌘3" : @"screenshots",
    @"⇧⌘4" : @"screenshots",
    @"⇧⌘5" : @"screenshots",
    @"⇧⌘6" : @"screenshots",
    @"⌃⇧⌘3" : @"screenshots",
    @"⌃⇧⌘4" : @"screenshots",
    @"⌃⌘Q" : @"Lock Screen",
    @"⌥⌘D" : @"showing and hiding the Dock",
    @"⌘F5" : @"VoiceOver",
    @"⌥⌘F5" : @"Accessibility Shortcuts",
    @"⌃F2" : @"focusing the menu bar",
    @"⌃F3" : @"focusing the Dock",
  };
  return reserved[combo.canonicalString];
}

+ (NSString*)standardShortcutNameForCombo:(XNKeyCombo*)combo {
  static NSDictionary<NSString*, NSString*>* standard = @{
    @"⌘C" : @"Copy", @"⌘V" : @"Paste", @"⌘X" : @"Cut", @"⌘Z" : @"Undo", @"⇧⌘Z" : @"Redo",
    @"⌘A" : @"Select All", @"⌥⇧⌘V" : @"Paste and Match Style", @"⇧⌘V" : @"Paste and Match Style",
    @"⌘Q" : @"Quit", @"⌘H" : @"Hide", @"⌥⌘H" : @"Hide Others", @"⌘M" : @"Minimize",
    @"⌘`" : @"Cycle Through Windows", @"⇧⌘`" : @"Cycle Through Windows",
  };
  NSString* canonical = combo.canonicalString;
  if (NSString* name = standard[canonical]) {
    return name;
  }
  for (XNShortcutCommand* c in self.readOnlyCommands) {
    if ([c.defaultCombo isEqual:combo]) {
      return c.name;
    }
  }
  return nil;
}

@end

#pragma mark - Check

@interface XNShortcutCheck ()
@property(nonatomic, readwrite) XNShortcutCheckResult result;
@property(nonatomic, readwrite, copy) NSString* message;
@property(nonatomic, readwrite, nullable) XNShortcutCommand* conflictingCommand;
@end

@implementation XNShortcutCheck
+ (instancetype)result:(XNShortcutCheckResult)r message:(NSString*)m {
  XNShortcutCheck* c = [[self alloc] init];
  c.result = r;
  c.message = m ?: @"";
  return c;
}
- (BOOL)isOK {
  return _result == XNShortcutCheckOK;
}
@end

#pragma mark - Store

namespace {

XNShortcutStore* gShared;
id gSharedObserver;

NSString* PriorityString(XNShortcutPriority p) {
  return p == XNShortcutPriorityWebsite ? @"website" : @"xenon";
}

}  // namespace

@implementation XNShortcutStore {
  NSDictionary* _Nullable (^_loader)(void);
  void (^_saver)(NSDictionary*);
  // id -> {"key"?: canonical | "", "priority"?: "xenon" | "website"}.
  NSMutableDictionary<NSString*, NSDictionary*>* _custom;
  // canonical -> command id (effective editable bindings).
  NSDictionary<NSString*, NSString*>* _byCombo;
}

- (instancetype)initWithLoader:(NSDictionary* (^)(void))loader saver:(void (^)(NSDictionary*))saver {
  if ((self = [super init])) {
    _loader = [loader copy];
    _saver = [saver copy];
    _custom = [NSMutableDictionary dictionary];
    [self loadFrom:_loader ? _loader() : nil];
  }
  return self;
}

- (instancetype)init {
  return [self initWithLoader:nil saver:nil];
}

+ (XNShortcutStore*)shared {
  if (!gShared) {
    self.shared = [[XNShortcutStore alloc]
        initWithLoader:^NSDictionary* {
          id d = [NSUserDefaults.standardUserDefaults objectForKey:kDefaultsKey];
          return [d isKindOfClass:NSDictionary.class] ? d : nil;
        }
        saver:^(NSDictionary* dict) {
          [NSUserDefaults.standardUserDefaults setObject:dict forKey:kDefaultsKey];
        }];
  }
  return gShared;
}

+ (void)setShared:(XNShortcutStore*)shared {
  gShared = shared;
  if (!gSharedObserver) {
    gSharedObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:XNShortcutsDidChangeNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification* note) {
                  if (note.object == gShared && NSApp.mainMenu) {
                    XNShortcutApplyToMenu(NSApp.mainMenu);
                  }
                }];
  }
  if (NSApp.mainMenu) {
    XNShortcutApplyToMenu(NSApp.mainMenu);
  }
}

- (void)loadFrom:(NSDictionary*)dict {
  [_custom removeAllObjects];
  NSDictionary* shortcuts = [dict isKindOfClass:NSDictionary.class] ? dict[@"shortcuts"] : nil;
  if ([shortcuts isKindOfClass:NSDictionary.class]) {
    for (NSString* identifier in shortcuts) {
      XNShortcutCommand* c = [XNShortcutRegistry commandWithIdentifier:identifier];
      NSDictionary* entry = shortcuts[identifier];
      if (!c.editable || ![entry isKindOfClass:NSDictionary.class]) {
        continue;
      }
      NSMutableDictionary* clean = [NSMutableDictionary dictionary];
      id key = entry[@"key"];
      if ([key isKindOfClass:NSString.class]) {
        XNKeyCombo* combo = [key length] ? [XNKeyCombo comboFromString:key] : nil;
        if ([key length] && !combo) {
          continue;  // Unreadable: keep the default.
        }
        clean[@"key"] = combo ? combo.canonicalString : @"";
      }
      id priority = entry[@"priority"];
      if ([priority isEqual:@"website"] || [priority isEqual:@"xenon"]) {
        clean[@"priority"] = priority;
      }
      _custom[identifier] = clean;
      [self normalize:identifier];
    }
  }
  [self rebuildIndex];
}

- (void)reload {
  if (!_loader) {
    return;  // In memory: nothing to re-read.
  }
  [self loadFrom:_loader()];
  [self changed:NO];
}

- (void)rebuildIndex {
  NSMutableDictionary* by = [NSMutableDictionary dictionary];
  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    XNKeyCombo* combo = [self comboForCommand:c.identifier];
    if (combo && !by[combo.canonicalString]) {
      by[combo.canonicalString] = c.identifier;
    }
  }
  _byCombo = [by copy];
}

- (void)changed:(BOOL)persist {
  [self rebuildIndex];
  if (persist && _saver) {
    _saver([self dictionaryRepresentation]);
  }
  [NSNotificationCenter.defaultCenter postNotificationName:XNShortcutsDidChangeNotification object:self];
}

// Drops what equals the default; removes the entry when nothing is left.
- (void)normalize:(NSString*)identifier {
  XNShortcutCommand* c = [XNShortcutRegistry commandWithIdentifier:identifier];
  NSMutableDictionary* e = [_custom[identifier] mutableCopy];
  if (!c || !e) {
    [_custom removeObjectForKey:identifier];
    return;
  }
  NSString* key = e[@"key"];
  if (key && [key isEqualToString:c.defaultCombo.canonicalString ?: @""]) {
    [e removeObjectForKey:@"key"];
  }
  [_custom setObject:e forKey:identifier];
  XNKeyCombo* combo = [self comboForCommand:identifier];
  XNShortcutPriority def =
      combo.commonlyUsedByWebsites ? XNShortcutPriorityWebsite : XNShortcutPriorityXenon;
  if (e[@"priority"] && [e[@"priority"] isEqualToString:PriorityString(def)]) {
    [e removeObjectForKey:@"priority"];
  }
  if (e.count) {
    _custom[identifier] = e;
  } else {
    [_custom removeObjectForKey:identifier];
  }
}

- (XNKeyCombo*)comboForCommand:(NSString*)commandID {
  XNShortcutCommand* c = [XNShortcutRegistry commandWithIdentifier:commandID];
  if (!c) {
    return nil;
  }
  NSString* key = c.editable ? _custom[commandID][@"key"] : nil;
  if (key) {
    return key.length ? [XNKeyCombo comboFromString:key] : nil;
  }
  return c.defaultCombo;
}

- (XNShortcutPriority)priorityForCommand:(NSString*)commandID {
  NSString* p = _custom[commandID][@"priority"];
  if (p) {
    return [p isEqualToString:@"website"] ? XNShortcutPriorityWebsite : XNShortcutPriorityXenon;
  }
  return [self comboForCommand:commandID].commonlyUsedByWebsites ? XNShortcutPriorityWebsite
                                                                 : XNShortcutPriorityXenon;
}

- (BOOL)offersPriorityForCommand:(NSString*)commandID {
  XNKeyCombo* combo = [self comboForCommand:commandID];
  return combo && [XNShortcutRegistry commandWithIdentifier:commandID].editable &&
         (combo.commonlyUsedByWebsites || _custom[commandID][@"priority"] != nil);
}

- (BOOL)isCustomized:(NSString*)commandID {
  return _custom[commandID] != nil;
}

- (NSArray<NSString*>*)customizedCommandIDs {
  NSMutableArray* ids = [NSMutableArray array];
  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    if (_custom[c.identifier]) [ids addObject:c.identifier];
  }
  return ids;
}

- (XNShortcutCheck*)checkCombo:(XNKeyCombo*)combo forCommand:(NSString*)commandID {
  XNShortcutCommand* c = [XNShortcutRegistry commandWithIdentifier:commandID];
  if (!c.editable) {
    return [XNShortcutCheck result:XNShortcutCheckReadOnly
                           message:@"This shortcut belongs to Chromium and can't be changed here."];
  }
  return [self checkCombo:combo forCommand:c bindings:nil];
}

// |bindings|: id -> combo (NSNull = none) to check against instead of the
// current ones (import).
- (XNShortcutCheck*)checkCombo:(XNKeyCombo*)combo
                    forCommand:(XNShortcutCommand*)c
                      bindings:(NSDictionary<NSString*, id>*)bindings {
  NSString* shown = combo.canonicalString ?: @"";
  if (!combo.usableAsShortcut) {
    return [XNShortcutCheck
        result:XNShortcutCheckNotUsable
       message:[NSString stringWithFormat:@"%@ can't be a shortcut: add ⌘ or ⌃ (or use a "
                                          @"function key).",
                                          shown.length ? shown : @"This key"]];
  }
  if (NSString* why = [XNShortcutRegistry systemReservedReasonForCombo:combo]) {
    return [XNShortcutCheck
        result:XNShortcutCheckSystemReserved
       message:[NSString stringWithFormat:@"%@ is reserved by macOS for %@ and can't be used.",
                                          shown, why]];
  }
  if (NSString* name = [XNShortcutRegistry standardShortcutNameForCombo:combo]) {
    return [XNShortcutCheck
        result:XNShortcutCheckStandard
       message:[NSString stringWithFormat:@"%@ is the standard shortcut for “%@”.", shown, name]];
  }
  for (XNShortcutCommand* other in XNShortcutRegistry.commands) {
    if ([other.identifier isEqualToString:c.identifier]) {
      continue;
    }
    id bound = bindings ? bindings[other.identifier] : [self comboForCommand:other.identifier];
    if ([bound isKindOfClass:XNKeyCombo.class] && [bound isEqual:combo]) {
      XNShortcutCheck* r = [XNShortcutCheck
          result:XNShortcutCheckDuplicate
         message:[NSString stringWithFormat:@"%@ is already used by “%@”.", shown, other.name]];
      r.conflictingCommand = other;
      return r;
    }
  }
  return [XNShortcutCheck result:XNShortcutCheckOK message:@""];
}

- (XNShortcutCheck*)setCombo:(XNKeyCombo*)combo forCommand:(NSString*)commandID {
  XNShortcutCheck* check = [self checkCombo:combo forCommand:commandID];
  if (!check.ok) {
    return check;
  }
  // A new combo starts with its own default priority.
  _custom[commandID] = @{@"key" : combo.canonicalString};
  [self normalize:commandID];
  [self changed:YES];
  return check;
}

- (void)clearCommand:(NSString*)commandID {
  if (![XNShortcutRegistry commandWithIdentifier:commandID].editable) {
    return;
  }
  _custom[commandID] = @{@"key" : @""};
  [self normalize:commandID];
  [self changed:YES];
}

- (void)setPriority:(XNShortcutPriority)priority forCommand:(NSString*)commandID {
  if (![XNShortcutRegistry commandWithIdentifier:commandID].editable) {
    return;
  }
  NSMutableDictionary* e = [_custom[commandID] mutableCopy] ?: [NSMutableDictionary dictionary];
  e[@"priority"] = PriorityString(priority);
  _custom[commandID] = e;
  [self normalize:commandID];
  [self changed:YES];
}

// Clears any other customized command that now duplicates a restored default.
- (NSArray<NSString*>*)resolveDuplicatesKeeping:(NSSet<NSString*>*)restored {
  NSMutableArray* cleared = [NSMutableArray array];
  for (NSString* identifier in restored) {
    XNKeyCombo* combo = [self comboForCommand:identifier];
    if (!combo) continue;
    for (NSString* other in [_custom.allKeys copy]) {
      if ([restored containsObject:other]) continue;
      if ([[self comboForCommand:other] isEqual:combo]) {
        _custom[other] = @{@"key" : @""};
        [self normalize:other];
        [cleared addObject:other];
      }
    }
  }
  return cleared;
}

- (void)resetCommand:(NSString*)commandID {
  [_custom removeObjectForKey:commandID];
  [self resolveDuplicatesKeeping:[NSSet setWithObject:commandID]];
  [self changed:YES];
}

- (void)resetAll {
  [_custom removeAllObjects];
  [self changed:YES];
}

- (NSArray<NSString*>*)resetCategory:(XNShortcutCategory)category {
  NSMutableSet* restored = [NSMutableSet set];
  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    if (c.category == category) {
      [_custom removeObjectForKey:c.identifier];
      [restored addObject:c.identifier];
    }
  }
  NSArray* cleared = [self resolveDuplicatesKeeping:restored];
  [self changed:YES];
  return cleared;
}

- (NSDictionary*)dictionaryRepresentation {
  NSMutableDictionary* shortcuts = [NSMutableDictionary dictionary];
  [_custom enumerateKeysAndObjectsUsingBlock:^(NSString* k, NSDictionary* v, BOOL*) {
    shortcuts[k] = [v copy];
  }];
  return @{@"version" : @(kFormatVersion), @"shortcuts" : shortcuts};
}

- (NSData*)exportJSON {
  return [NSJSONSerialization dataWithJSONObject:[self dictionaryRepresentation]
                                         options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                           error:nil];
}

- (BOOL)importJSON:(NSData*)data error:(NSString**)error {
  id obj = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
  if (![obj isKindOfClass:NSDictionary.class] ||
      ![obj[@"shortcuts"] isKindOfClass:NSDictionary.class]) {
    if (error) *error = @"This file is not a Xenon shortcuts file.";
    return NO;
  }
  if ([obj[@"version"] integerValue] > kFormatVersion) {
    if (error) *error = @"These shortcuts were exported by a newer version of Xenon.";
    return NO;
  }
  NSDictionary* incoming = obj[@"shortcuts"];
  // Build the candidate bindings, then check every one against the others.
  NSMutableDictionary<NSString*, NSDictionary*>* candidate = [NSMutableDictionary dictionary];
  for (NSString* identifier in incoming) {
    XNShortcutCommand* c = [XNShortcutRegistry commandWithIdentifier:identifier];
    NSDictionary* entry = incoming[identifier];
    if (!c.editable || ![entry isKindOfClass:NSDictionary.class]) {
      continue;  // Unknown or read-only: ignored.
    }
    NSMutableDictionary* clean = [NSMutableDictionary dictionary];
    id key = entry[@"key"];
    if ([key isKindOfClass:NSString.class]) {
      XNKeyCombo* combo = [key length] ? [XNKeyCombo comboFromString:key] : nil;
      if ([key length] && !combo) {
        if (error) *error = [NSString stringWithFormat:@"“%@”: “%@” is not a shortcut.", c.name, key];
        return NO;
      }
      clean[@"key"] = combo ? combo.canonicalString : @"";
    }
    id priority = entry[@"priority"];
    if ([priority isEqual:@"website"] || [priority isEqual:@"xenon"]) {
      clean[@"priority"] = priority;
    }
    candidate[identifier] = clean;
  }
  NSMutableDictionary<NSString*, id>* bindings = [NSMutableDictionary dictionary];
  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    NSString* key = candidate[c.identifier][@"key"];
    XNKeyCombo* combo = key ? (key.length ? [XNKeyCombo comboFromString:key] : nil) : c.defaultCombo;
    bindings[c.identifier] = combo ?: (id)NSNull.null;
  }
  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    id combo = bindings[c.identifier];
    if (![combo isKindOfClass:XNKeyCombo.class] || !candidate[c.identifier][@"key"]) {
      continue;  // Defaults never conflict with each other.
    }
    XNShortcutCheck* check = [self checkCombo:combo forCommand:c bindings:bindings];
    if (!check.ok) {
      if (error) *error = [NSString stringWithFormat:@"“%@”: %@", c.name, check.message];
      return NO;
    }
  }
  // A default that an imported binding now duplicates.
  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    id combo = bindings[c.identifier];
    if (candidate[c.identifier][@"key"] || ![combo isKindOfClass:XNKeyCombo.class]) continue;
    XNShortcutCheck* check = [self checkCombo:combo forCommand:c bindings:bindings];
    if (check.result == XNShortcutCheckDuplicate) {
      if (error) *error = [NSString stringWithFormat:@"“%@”: %@", check.conflictingCommand.name,
                                                     check.message];
      return NO;
    }
  }
  [_custom setDictionary:candidate];
  for (NSString* identifier in candidate.allKeys) {
    [self normalize:identifier];
  }
  [self changed:YES];
  return YES;
}

- (XNShortcutCommand*)commandForKeyEvent:(NSEvent*)event {
  XNKeyCombo* combo = [XNKeyCombo comboWithEvent:event];
  NSString* identifier = combo ? _byCombo[combo.canonicalString] : nil;
  return identifier ? [XNShortcutRegistry commandWithIdentifier:identifier] : nil;
}

@end

#pragma mark - Applying

namespace {

// Items Xenon wrote a key equivalent into (weak) -> command id.
NSMapTable<NSMenuItem*, NSString*>* Touched() {
  static NSMapTable* table = [NSMapTable weakToStrongObjectsMapTable];
  return table;
}

// The main menu's matched items (weak) -> command id, from the last full walk.
NSMapTable<NSMenuItem*, NSString*>* MainMenuCache() {
  static NSMapTable* table = [NSMapTable weakToStrongObjectsMapTable];
  return table;
}
__weak NSMenu* gCachedMainMenu;
NSUInteger gCachedCount = 0;
NSString* gLastPerformed;
NSEvent* gCurrentEvent;  // The key event whose command is running.

XNShortcutCommand* CommandForItem(NSMenuItem* item, XNShortcutStore* store) {
  if (item.separatorItem || !item.action) {
    return nil;
  }
  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    if (c.action && item.action == c.action && (c.tag == 0 || item.tag == c.tag)) {
      return c;
    }
  }
  if (store.hostMenuItemMatcher) {
    for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
      if (store.hostMenuItemMatcher(item, c)) {
        return c;
      }
    }
  }
  return nil;
}

void ApplyToItem(NSMenuItem* item, XNShortcutCommand* c, XNShortcutStore* store) {
  if (![store isCustomized:c.identifier] && ![Touched() objectForKey:item] &&
      ![store.hostReplacedCommandIDs containsObject:c.identifier]) {
    return;  // At its default and never changed by Xenon: the host's.
  }
  XNKeyCombo* combo = [store comboForCommand:c.identifier];
  NSString* key = combo ? combo.menuKeyEquivalent : @"";
  NSEventModifierFlags mask = combo ? combo.menuModifierMask : 0;
  if (![item.keyEquivalent isEqualToString:key]) {
    item.keyEquivalent = key;
  }
  if (item.keyEquivalentModifierMask != mask) {
    item.keyEquivalentModifierMask = mask;
  }
  [Touched() setObject:c.identifier forKey:item];
}

void Walk(NSMenu* menu, XNShortcutStore* store, NSMapTable* cache) {
  for (NSMenuItem* item in menu.itemArray) {
    if (XNShortcutCommand* c = CommandForItem(item, store)) {
      ApplyToItem(item, c, store);
      [cache setObject:c.identifier forKey:item];
    }
    if (item.submenu && item.submenu != NSApp.servicesMenu) {
      Walk(item.submenu, store, cache);
    }
  }
}

// The responder chain from |window|'s first responder. NSWindow's own
// generic implementations (it answers toggleSidebar: for tab bars) only win
// when nothing after it in the chain (Xenon's window controller) answers.
id TargetInChain(NSWindow* window, SEL action) {
  id windowFallback = nil;
  for (NSResponder* r = window.firstResponder ?: window; r; r = r.nextResponder) {
    if ([r respondsToSelector:action]) {
      if ([r isKindOfClass:NSWindow.class]) {
        windowFallback = windowFallback ?: r;
        continue;
      }
      return r;
    }
  }
  if ([window.delegate respondsToSelector:action]) return window.delegate;
  if ([window.windowController respondsToSelector:action]) return window.windowController;
  if (windowFallback) return windowFallback;
  if ([window respondsToSelector:action]) return window;
  if ([NSApp respondsToSelector:action]) return NSApp;
  if ([NSApp.delegate respondsToSelector:action]) return NSApp.delegate;
  return nil;
}

BOOL Validate(id target, NSMenuItem* item) {
  if ([target respondsToSelector:@selector(validateMenuItem:)]) {
    return [target validateMenuItem:item];
  }
  if ([target respondsToSelector:@selector(validateUserInterfaceItem:)]) {
    return [target validateUserInterfaceItem:item];
  }
  return YES;
}

}  // namespace

void XNShortcutApplyToMenu(NSMenu* menu) {
  if (!menu) {
    return;
  }
  XNShortcutStore* store = XNShortcutStore.shared;
  if (menu == NSApp.mainMenu) {
    NSMapTable* cache = MainMenuCache();
    [cache removeAllObjects];
    Walk(menu, store, cache);
    gCachedMainMenu = menu;
    gCachedCount = cache.count;
    return;
  }
  Walk(menu, store, nil);
}

void XNShortcutApplyToMainMenu(void) {
  NSMenu* main = NSApp.mainMenu;
  if (!main) {
    return;
  }
  NSMapTable* cache = MainMenuCache();
  // A full walk when the menu changed or an item went away.
  if (gCachedMainMenu != main || cache.count != gCachedCount) {
    XNShortcutApplyToMenu(main);
    return;
  }
  XNShortcutStore* store = XNShortcutStore.shared;
  for (NSMenuItem* item in cache.keyEnumerator.allObjects) {
    XNShortcutCommand* c = [XNShortcutRegistry commandWithIdentifier:[cache objectForKey:item]];
    if (c) {
      ApplyToItem(item, c, store);
    }
  }
}

BOOL XNShortcutPerformKeyEvent(NSEvent* event) {
  if (event.type != NSEventTypeKeyDown) {
    return NO;
  }
  // Before any key equivalent runs: put back what the host may have
  // rewritten (Helium re-applies its own accelerators on window activation).
  if (event.modifierFlags & (kCmd | kCtrl | kOpt)) {
    XNShortcutApplyToMainMenu();
  }
  XNShortcutStore* store = XNShortcutStore.shared;
  XNShortcutCommand* c = [store commandForKeyEvent:event];
  if (!c) {
    return NO;
  }
  if ([store priorityForCommand:c.identifier] == XNShortcutPriorityWebsite) {
    return NO;
  }
  if (![store isCustomized:c.identifier] &&
      [store.hostDispatchedCommandIDs containsObject:c.identifier]) {
    return NO;
  }
  NSWindow* window = event.window ?: NSApp.keyWindow;
  // The main-menu item: the host's own command path (Chromium's
  // commandDispatch: with the IDC tag) when it has one.
  NSMenuItem* menuItem = nil;
  NSMapTable* cache = MainMenuCache();
  for (NSMenuItem* item in cache.keyEnumerator.allObjects) {
    if ([[cache objectForKey:item] isEqualToString:c.identifier] && !item.hidden) {
      menuItem = item;
      break;
    }
  }
  SEL action = menuItem ? menuItem.action : c.action;
  if (!action) {
    return NO;
  }
  NSMenuItem* sender = menuItem;
  if (!sender) {
    sender = [[NSMenuItem alloc] initWithTitle:c.name action:action keyEquivalent:@""];
    sender.tag = c.tag;
  }
  id target = menuItem.target ?: TargetInChain(window, action);
  if (!target || !Validate(target, sender) || sender.hidden) {
    return NO;
  }
  if (event.ARepeat && c.spaceNumber == 0 && action != @selector(selectNextTab:) &&
      action != @selector(selectPreviousTab:) && action != @selector(selectNextRecentTab:) &&
      action != @selector(selectPreviousRecentTab:)) {
    return YES;  // Held keys do not repeat commands (tab cycling excepted).
  }
  gLastPerformed = c.identifier;
  gCurrentEvent = event;
  [NSApp sendAction:action to:target from:sender];
  gCurrentEvent = nil;
  return YES;
}

NSEvent* XNShortcutCurrentKeyEvent(void) {
  return gCurrentEvent;
}

NSString* XNShortcutLastPerformedCommandID(void) {
  return gLastPerformed;
}

#pragma mark - Search

@interface XNShortcutRow ()
@property(nonatomic, readwrite) XNShortcutCommand* command;
@property(nonatomic, readwrite, copy) NSString* title;
@property(nonatomic, readwrite, nullable) XNKeyCombo* combo;
@property(nonatomic, readwrite) BOOL customized;
@property(nonatomic, readwrite) BOOL nameMatch;
@end
@implementation XNShortcutRow
- (NSString*)description {
  return [NSString stringWithFormat:@"%@ %@", _title, _combo.canonicalString ?: @"---"];
}
@end

@interface XNShortcutSection ()
@property(nonatomic, readwrite, copy) NSString* title;
@property(nonatomic, readwrite) NSArray<XNShortcutRow*>* rows;
@property(nonatomic, readwrite) BOOL readOnly;
@end
@implementation XNShortcutSection
@end

namespace {

NSString* Fold(NSString* s) {
  return [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch |
                                       NSWidthInsensitiveSearch
                                locale:nil];
}

}  // namespace

BOOL XNShortcutNameMatches(NSString* name, NSString* query) {
  NSArray<NSString*>* nameWords =
      [Fold(name) componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet];
  NSArray<NSString*>* queryWords =
      [Fold(query) componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  BOOL any = NO;
  for (NSString* q in queryWords) {
    if (!q.length) continue;
    any = YES;
    BOOL found = NO;
    for (NSString* w in nameWords) {
      if (w.length && [w hasPrefix:q]) {
        found = YES;
        break;
      }
    }
    if (!found) return NO;
  }
  return any;
}

NSArray<XNShortcutSection*>* XNShortcutSearch(XNShortcutStore* store, NSArray<NSString*>* spaceNames,
                                             NSString* query, XNShortcutSearchMode mode) {
  NSString* q = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  XNKeyCombo* comboQuery = q.length ? [XNKeyCombo queryFromString:q] : nil;
  NSMutableArray<XNShortcutRow*>* customized = [NSMutableArray array];
  NSMutableArray<NSMutableArray<XNShortcutRow*>*>* byCategory = [NSMutableArray array];
  for (NSInteger i = 0; i < XNShortcutCategoryCount; ++i) [byCategory addObject:[NSMutableArray array]];
  NSMutableArray<XNShortcutRow*>* readOnly = [NSMutableArray array];

  // Returns nil when the row does not match.
  XNShortcutRow* (^row)(XNShortcutCommand*) = ^XNShortcutRow*(XNShortcutCommand* c) {
    XNShortcutRow* r = [[XNShortcutRow alloc] init];
    r.command = c;
    r.title = [XNShortcutRegistry displayNameForCommand:c spaceNames:spaceNames];
    r.combo = [store comboForCommand:c.identifier];
    r.customized = c.editable && [store isCustomized:c.identifier];
    if (!q.length) {
      r.nameMatch = YES;
      return r;
    }
    BOOL byName = mode != XNShortcutSearchModeShortcut && XNShortcutNameMatches(r.title, q);
    BOOL byKeys = mode != XNShortcutSearchModeName && [comboQuery queryMatchesCombo:r.combo];
    if (!byName && !byKeys) return nil;
    r.nameMatch = byName;
    return r;
  };

  for (XNShortcutCommand* c in XNShortcutRegistry.commands) {
    if (c.spaceNumber > 0 && spaceNames) {
      NSInteger count = (NSInteger)spaceNames.count;
      if (c.spaceNumber > count) continue;
    }
    XNShortcutRow* r = row(c);
    if (!r) continue;
    if (r.customized) {
      [customized addObject:r];
    } else {
      [byCategory[c.category] addObject:r];
    }
  }
  for (XNShortcutCommand* c in XNShortcutRegistry.readOnlyCommands) {
    if (XNShortcutRow* r = row(c)) [readOnly addObject:r];
  }

  NSMutableArray<XNShortcutSection*>* sections = [NSMutableArray array];
  void (^add)(NSString*, NSArray<XNShortcutRow*>*, BOOL) =
      ^(NSString* title, NSArray<XNShortcutRow*>* rows, BOOL ro) {
        if (!rows.count) return;
        // Name matches first, otherwise in registry order (stable).
        NSMutableArray* names = [NSMutableArray array];
        NSMutableArray* keys = [NSMutableArray array];
        for (XNShortcutRow* r in rows) [(r.nameMatch ? names : keys) addObject:r];
        XNShortcutSection* s = [[XNShortcutSection alloc] init];
        s.title = title;
        s.rows = [names arrayByAddingObjectsFromArray:keys];
        s.readOnly = ro;
        [sections addObject:s];
      };
  add(kXNShortcutCustomizedSectionTitle, customized, NO);
  for (NSInteger i = 0; i < XNShortcutCategoryCount; ++i) {
    add(XNShortcutCategoryTitle((XNShortcutCategory)i), byCategory[i], NO);
  }
  add(kXNShortcutChromiumSectionTitle, readOnly, YES);
  return sections;
}
