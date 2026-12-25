// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Settings > Shortcuts under Chromium: the shared XNShortcutStore persisted in
// local state ("xenon.shortcuts", one setting for every profile), and the
// mapping from Xenon command ids to the Chromium main-menu items (IDC tags)
// whose key equivalents follow the user's bindings.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_SHORTCUTS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_SHORTCUTS_H_

namespace xenon {

// Installs the local-state store once (before any Xenon menu is built). Safe
// to call repeatedly.
void EnsureShortcuts();

// The IDC command of a Xenon shortcut command id (0 when it has none).
int ChromiumCommandForShortcut(const char* command_id);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_SHORTCUTS_H_
