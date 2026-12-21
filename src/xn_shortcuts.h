// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon's keyboard shortcut model (no Chromium, no UI): the registry of the
// commands Xenon owns and their defaults, key combos (parsing any typed form,
// one canonical form), the user's bindings and their persistence, conflict
// and reserved-combo checks, search, and the two places a binding takes
// effect: menu key equivalents (XNShortcutApplyToMenu) and the window's key
// handling (XNShortcutPerformKeyEvent).
//
// Canonical combo string: modifiers in Apple's order ⌃⌥⇧⌘ then the key: an
// upper-case letter, a digit, a punctuation character ("[", ",", "/"...) or a
// named key: ↑ ↓ ← → ⇥ ↩ ⎋ ⌫ ⌦ ↖ (home) ↘ (end) ⇞ (page up) ⇟ (page down),
// "Space", "F1"..."F20". Examples: "⌘T", "⌃⇧⌘C", "⌥2", "⌃⇥". The same string
// is what the Settings pane shows in the key capsule ("---" when unset).
//
// Persistence (version 1), the same dictionary for storage, export and import:
//   {"version": 1,
//    "shortcuts": {"<command id>": {"key": "<canonical>" | "",
//                                   "priority": "xenon" | "website"}}}
// Only customized commands are stored. "key" missing = the default combo,
// "" = no shortcut; "priority" missing = the default priority (website for
// combos pages commonly use, see XNKeyCombo.commonlyUsedByWebsites, else
// Xenon). Chromium keeps it in local state "xenon.shortcuts" (one setting for
// the whole browser, every profile); the standalone app in NSUserDefaults.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_SHORTCUTS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_SHORTCUTS_H_

#import <AppKit/AppKit.h>

#import "chrome/browser/ui/cocoa/xenon/xn_commands.h"

NS_ASSUME_NONNULL_BEGIN

// Posted by an XNShortcutStore whenever a binding changes (object = store).
extern NSNotificationName const XNShortcutsDidChangeNotification;

#pragma mark - Key combos

// A key plus modifiers (⌃ ⌥ ⇧ ⌘ only). Immutable; equal when both match.
@interface XNKeyCombo : NSObject <NSCopying>
// Device-independent subset of Control | Option | Shift | Command.
@property(nonatomic, readonly) NSEventModifierFlags modifiers;
// Canonical key token (see the file comment); nil for a modifiers-only query.
@property(nonatomic, readonly, copy, nullable) NSString* key;

+ (nullable instancetype)comboWithModifiers:(NSEventModifierFlags)modifiers
                                        key:(nullable NSString*)key;
// Any typed form: "⌘⇧P", "cmd shift p", "command+shift+p", "ctrl-alt-del",
// "⌃⌘→", "opt 2", "cmd ,", "cmd plus". Needs exactly one key; nil otherwise.
+ (nullable instancetype)comboFromString:(NSString*)text;
// The same parser for search: also accepts a modifiers-only or key-only query
// ("cmd shift", "k"). Nil when the text is not a combo at all.
+ (nullable instancetype)queryFromString:(NSString*)text;
// The key-down event's combo (layout characters, shifted US punctuation mapped
// back to its key). Nil for modifier-only, key-up and unknown keys.
+ (nullable instancetype)comboWithEvent:(NSEvent*)event;
// From a menu item's key equivalent (an upper-case letter implies ⇧).
+ (nullable instancetype)comboWithKeyEquivalent:(NSString*)keyEquivalent
                                   modifierMask:(NSEventModifierFlags)mask;

// "⌃⌥⇧⌘K". For a query: the modifiers, then the key when there is one.
@property(nonatomic, readonly) NSString* canonicalString;
// NSMenuItem key equivalent and modifier mask ("" for a modifiers-only query).
@property(nonatomic, readonly) NSString* menuKeyEquivalent;
@property(nonatomic, readonly) NSEventModifierFlags menuModifierMask;
// Has a key and at least one modifier.
@property(nonatomic, readonly, getter=isComplete) BOOL complete;
// The combo can be a shortcut: a key with ⌘, ⌃ or ⌥ (⇧ alone is typing), or
// a function key F1...F20 with any modifiers.
@property(nonatomic, readonly, getter=isUsableAsShortcut) BOOL usableAsShortcut;
// Web pages commonly handle this combo themselves (⌘K, ⌘/, ⌘B, ⌘F...): the
// binding gets a priority choice and defaults to "website first".
@property(nonatomic, readonly) BOOL commonlyUsedByWebsites;
// Search: a combo with key and modifiers matches equal combos only; a
// partial query (key only, or modifiers only) matches every combo that
// contains it.
- (BOOL)queryMatchesCombo:(nullable XNKeyCombo*)combo;
- (BOOL)matchesEvent:(NSEvent*)event;
@end

#pragma mark - Commands

typedef NS_ENUM(NSInteger, XNShortcutCategory) {
  XNShortcutCategoryTabs = 0,
  XNShortcutCategorySpaces,  // "Spaces and Profiles"
  XNShortcutCategorySidebar,
  XNShortcutCategoryNavigation,
  XNShortcutCategoryPage,
  XNShortcutCategoryWindow,
  XNShortcutCategoryPathfinder,
  XNShortcutCategoryCount,
};
NSString* XNShortcutCategoryTitle(XNShortcutCategory category);

typedef NS_ENUM(NSInteger, XNShortcutPriority) {
  XNShortcutPriorityXenon = 0,    // Runs before the page sees the keys.
  XNShortcutPriorityWebsite = 1,  // The page first; Xenon when it does not use them.
};

// One command Xenon owns (editable) or a Chromium accelerator it does not
// (read-only, `editable` NO, listed for search and conflicts).
@interface XNShortcutCommand : NSObject
@property(nonatomic, readonly, copy) NSString* identifier;  // "tab.new", "space.go.3"
@property(nonatomic, readonly, copy) NSString* name;        // "New Tab"
@property(nonatomic, readonly) XNShortcutCategory category;
@property(nonatomic, readonly, nullable) XNKeyCombo* defaultCombo;
// Responder-chain action (nil-targeted) and the sender's tag (0: any tag).
// NULL for read-only Chromium entries.
@property(nonatomic, readonly, nullable) SEL action;
@property(nonatomic, readonly) NSInteger tag;
@property(nonatomic, readonly, getter=isEditable) BOOL editable;
// "Go to Space n": n (1...9); 0 otherwise.
@property(nonatomic, readonly) NSInteger spaceNumber;
@end

// The registry. Order = list order inside a category.
@interface XNShortcutRegistry : NSObject
// Every editable command (Go to Space 1...9 included).
@property(class, nonatomic, readonly) NSArray<XNShortcutCommand*>* commands;
// Chromium accelerators Xenon does not own (read-only list, conflicts).
@property(class, nonatomic, readonly) NSArray<XNShortcutCommand*>* readOnlyCommands;
+ (nullable XNShortcutCommand*)commandForBrowserCommand:(XNBrowserCommand)command;
+ (nullable XNShortcutCommand*)commandWithIdentifier:(NSString*)identifier;
// "Go to <Space name>" for space commands (generic "Go to Space n" when
// |spaceNames| has no name there; "Go to Last Space (<name>)" for 9 when
// there are more than nine Spaces); the plain name otherwise.
+ (NSString*)displayNameForCommand:(XNShortcutCommand*)command
                        spaceNames:(nullable NSArray<NSString*>*)spaceNames;
// The ten most used commands (the cheat sheet), in order.
@property(class, nonatomic, readonly) NSArray<NSString*>* essentialCommandIDs;
// Why macOS keeps |combo| (Spotlight, app switcher...): nil when it is free.
+ (nullable NSString*)systemReservedReasonForCombo:(XNKeyCombo*)combo;
// The name of the standard macOS / Chromium shortcut using |combo| (Copy,
// Quit, Print...): nil when none does.
+ (nullable NSString*)standardShortcutNameForCombo:(XNKeyCombo*)combo;
@end

#pragma mark - Store

typedef NS_ENUM(NSInteger, XNShortcutCheckResult) {
  XNShortcutCheckOK = 0,
  XNShortcutCheckNotUsable,  // No ⌘ / ⌃ / ⌥ (and not a function key).
  XNShortcutCheckSystemReserved,
  XNShortcutCheckStandard,   // A standard macOS / Chromium shortcut.
  XNShortcutCheckDuplicate,  // Another Xenon command has it.
  XNShortcutCheckReadOnly,   // The command cannot be rebound (or is unknown).
};

@interface XNShortcutCheck : NSObject
@property(nonatomic, readonly) XNShortcutCheckResult result;
// User-facing sentence (empty for OK).
@property(nonatomic, readonly, copy) NSString* message;
// The other command for Duplicate.
@property(nonatomic, readonly, nullable) XNShortcutCommand* conflictingCommand;
@property(nonatomic, readonly, getter=isOK) BOOL ok;
@end

@interface XNShortcutStore : NSObject
// Loader returns the persisted dictionary (or nil); saver writes it.
- (instancetype)initWithLoader:(nullable NSDictionary* _Nullable (^)(void))loader
                         saver:(nullable void (^)(NSDictionary* dict))saver
    NS_DESIGNATED_INITIALIZER;
// In memory only (tests).
- (instancetype)init;
// The process-wide store. Created on first use: NSUserDefaults key
// "XNShortcuts" (standalone) unless the host sets one first (Chromium: local
// state). Setting it re-applies the bindings to NSApp.mainMenu.
@property(class, nonatomic, strong) XNShortcutStore* shared;

// Effective binding (custom or default). Nil combo = no shortcut.
- (nullable XNKeyCombo*)comboForCommand:(NSString*)commandID;
- (XNShortcutPriority)priorityForCommand:(NSString*)commandID;
// The priority choice is offered for this command's current combo (pages
// commonly use it, or the user chose website priority before).
- (BOOL)offersPriorityForCommand:(NSString*)commandID;
- (BOOL)isCustomized:(NSString*)commandID;
@property(nonatomic, readonly) NSArray<NSString*>* customizedCommandIDs;

// Would |combo| be accepted for |commandID|? (Never changes anything.)
- (XNShortcutCheck*)checkCombo:(XNKeyCombo*)combo forCommand:(NSString*)commandID;
// Binds when -checkCombo: is OK; returns the check (the binding is
// unchanged otherwise).
- (XNShortcutCheck*)setCombo:(XNKeyCombo*)combo forCommand:(NSString*)commandID;
// "---": the command keeps no shortcut.
- (void)clearCommand:(NSString*)commandID;
- (void)setPriority:(XNShortcutPriority)priority forCommand:(NSString*)commandID;
- (void)resetCommand:(NSString*)commandID;
- (void)resetAll;
// Resets every command of |category|. A customized command elsewhere that
// holds one of the restored defaults loses its shortcut (returned).
- (NSArray<NSString*>*)resetCategory:(XNShortcutCategory)category;

// The persisted form (also the export format).
- (NSDictionary*)dictionaryRepresentation;
- (NSData*)exportJSON;
// Replaces every binding with |data|'s, after checking the whole result
// (unknown ids ignored; an invalid, reserved, standard or duplicate combo
// refuses the import and nothing changes). NO + |error| text on refusal.
- (BOOL)importJSON:(NSData*)data error:(NSString* _Nullable* _Nullable)error;
// Reloads from the loader (another window or process wrote it).
- (void)reload;

// The editable command bound to |event|'s combo (nil when none).
- (nullable XNShortcutCommand*)commandForKeyEvent:(NSEvent*)event;

// Host hooks (Chromium). A menu item that carries |command| although its
// action is the host's (Chromium's commandDispatch: with the IDC tag).
@property(nonatomic, copy, nullable) BOOL (^hostMenuItemMatcher)
    (NSMenuItem* item, XNShortcutCommand* command);
// Commands whose default binding the host already dispatches itself
// (Chromium's own accelerators): window key handling leaves them alone while
// they are not customized.
@property(nonatomic, copy, nullable) NSSet<NSString*>* hostDispatchedCommandIDs;
// Commands whose host menu item carries a host key Xenon's default replaces
// (Chromium's ⌃⇥ Next Tab, now the recent-tab switcher's): their items always
// show Xenon's binding.
@property(nonatomic, copy, nullable) NSSet<NSString*>* hostReplacedCommandIDs;
@end

#pragma mark - Applying

// Sets the key equivalent of every item of |menu| (recursively) that carries
// an editable command: matched by action (+ tag), or by the shared store's
// hostMenuItemMatcher. Items of commands at their default are written only
// when Xenon changed them before (so the host's own state is left alone).
void XNShortcutApplyToMenu(NSMenu* menu);
// NSApp.mainMenu; cheap when nothing changed (cached items are re-checked
// and fixed when something else rewrote them).
void XNShortcutApplyToMainMenu(void);
// Window key handling: when |event| is bound to a command with Xenon
// priority, runs it (its main-menu item when it has one and it is enabled,
// else the nil-targeted action with a sender carrying the tag) and returns
// YES. Website-priority bindings, host-dispatched defaults and unbound keys
// return NO (the event continues: page first, then the menu).
BOOL XNShortcutPerformKeyEvent(NSEvent* event);
// Tests: the last command XNShortcutPerformKeyEvent ran (nil before).
NSString* _Nullable XNShortcutLastPerformedCommandID(void);
// The key event XNShortcutPerformKeyEvent is running a command for (nil
// otherwise, e.g. a menu click): the recent-tab switcher reads which
// modifiers the user holds.
NSEvent* _Nullable XNShortcutCurrentKeyEvent(void);

#pragma mark - Search

typedef NS_ENUM(NSInteger, XNShortcutSearchMode) {
  XNShortcutSearchModeName = 0,
  XNShortcutSearchModeShortcut = 1,
  XNShortcutSearchModeBoth = 2,
};

// One row of the Shortcuts list.
@interface XNShortcutRow : NSObject
@property(nonatomic, readonly) XNShortcutCommand* command;
@property(nonatomic, readonly, copy) NSString* title;
@property(nonatomic, readonly, nullable) XNKeyCombo* combo;
@property(nonatomic, readonly) BOOL customized;
// Set by the search: the row matched by name (else by shortcut only).
@property(nonatomic, readonly) BOOL nameMatch;
@end

@interface XNShortcutSection : NSObject
@property(nonatomic, readonly, copy) NSString* title;
@property(nonatomic, readonly) NSArray<XNShortcutRow*>* rows;
@property(nonatomic, readonly) BOOL readOnly;
@end

extern NSString* const kXNShortcutCustomizedSectionTitle;  // "Customized Shortcuts"
extern NSString* const kXNShortcutChromiumSectionTitle;    // "Chromium Shortcuts (read-only)"

// The list: "Customized Shortcuts" first, then each category, then the
// read-only Chromium accelerators. Space rows only for the Spaces that exist
// (|spaceNames|; nil = all nine). Empty query: everything. Otherwise:
//  Name: every query word is the start of a word of the name (case- and
//        diacritic-insensitive, any order);
//  Shortcut: the query parsed as a combo (any typed form) matches the row's
//        combo (XNKeyCombo -queryMatchesCombo:);
//  Both: the union; inside each section name matches come first.
// Sections keep their headers; empty sections are dropped.
NSArray<XNShortcutSection*>* XNShortcutSearch(XNShortcutStore* store,
                                             NSArray<NSString*>* _Nullable spaceNames,
                                             NSString* query,
                                             XNShortcutSearchMode mode);
// Name matching alone (tests).
BOOL XNShortcutNameMatches(NSString* name, NSString* query);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_SHORTCUTS_H_
