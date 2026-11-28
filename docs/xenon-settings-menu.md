# Xenon Settings window

Xenon's own Settings window is a Safari-style preferences window: a toolbar of selectable tabs (icon above label) picks one pane; the window title is the pane name; the height follows the pane and the width is fixed. Code: `xn_settings_window.{h,mm}` (shell), `xn_settings_pane.{h,mm}` (pane protocol and base class), `xn_settings_panes.{h,mm}` (General, Appearance, Links, Advanced), `xn_settings_profiles.mm`, `xn_settings_pathfinder_view.mm`, `xn_settings_shortcuts.mm`, `xn_shortcuts.{h,mm}` (shortcut model).

## Entry points

Every entry opens the same single window (`XNSettingsWindowController sharedController`), never Chromium's web page:

- The app menu's `Settings…` (Cmd+,). In Chromium this is the existing `IDC_OPTIONS` item; `AppController -showPreferences:` is hooked (`xenon::ShowNativeSettings`, `// Xenon` in `xenon-chromium-hooks.patch`) and with no window open one is opened first. In the standalone app `XNCreateMainMenu` has the same item.
- `IDC_OPTIONS` from the 3-dot menu, DevTools and popups.
- There is no toolbar gear, and no Settings item in the 3-dot or sidebar menus.
- `Chromium Settings…` (no shortcut) sits right after `Settings…` in the app menu (`xenon::InstallChromiumSettingsMenuItem()`), and the Advanced pane has `Chromium Settings…` and `Chromium Privacy Settings…`; both open chrome://settings.
- Entry points that do not name a pane (`XNSettingsSectionLastUsed`: Cmd+, the app menu) show the pane used last. Profiles and Links settings (Pathfinder popup, profile switches) name their pane.

## Panes

| Pane | Content | Scope |
| --- | --- | --- |
| General | Default browser (state and "Make Default"), On startup (new tab / continue where you left off), show the sidebar, peek at the hidden sidebar | Browser-wide. Startup is written to every loaded profile. |
| Appearance | Colour scheme (Match System / Light / Dark), Spaces list (rename, add) | Browser-wide (Spaces are the window's) |
| Profiles | Profile list (add, rename, remove), per-profile search engine, suggestions, archive time, download folder, "Your Data and Settings" links | Per profile, written to the selected profile |
| Links | Pathfinder rules editor (switches, rules table, test a URL, import / export) | Global: one rule set for all profiles |
| Shortcuts | Searchable, recordable shortcut list, priority toggle, essentials sheet, reset, export / import | Global |
| Advanced | Chromium Settings buttons, Developer Tools, clear Pathfinder cache, Reset Xenon state, Open data folder | Browser-wide |

## Where each thing is stored

| Data | Storage |
| --- | --- |
| Sidebar shown, peek | Local state `xenon.browser_sidebar_visible`, `xenon.browser_sidebar_peek` (one value for the whole browser) |
| Colour scheme | App-level user default (`NSUserDefaults`) |
| On startup | Profile pref `session.restore_on_startup`, written to every loaded non-incognito profile; read from the window's profile; policy-managed makes the control read-only |
| Default browser | The system (LaunchServices), checked and set through `shell_integration::DefaultBrowserWorker` |
| Archive time, search engine, suggestions, download folder | The selected profile's own prefs |
| Profile names and emoji | The Space registry JSON (`xenon.spaces`, key `profiles`) |
| Pathfinder rules and switches | Local state `xenon.pathfinder` |
| Shortcuts | Local state `xenon.shortcuts` (JSON: only customised commands, canonical key, priority); the export / import file has the same format |
| Settings window position and last pane | `Xenon Settings Window.plist` in the user data dir (Chromium) or `~/Library/Application Support/<bundle id>/` (standalone): `topLeftX`, `topLeftY`, `pane` |

## Behaviour notes

- Position: the window stores its top-left corner when the person moves it (not for its own height changes); it reopens there, after a restart too, if that corner is on a screen now (otherwise it centres on the key window). The height follows the pane; the top edge stays put.
- Keyboard: Cmd+1...6 pick a pane, Cmd+W / Esc close, Left / Right switch panes while no control has the keyboard. Tab and Shift-Tab are handled by the window: they walk the pane's controls in reading order (top to bottom, left to right), including controls inside table rows (rule rows, shortcut capsules), and wrap. With nothing focused Tab starts at the first control. Buttons and switches take Tab only with macOS "Full keyboard access" on (AppKit rule).
- Accessibility: every control has a label, icon-only buttons have help text, profile rows, rule rows and shortcut rows are single labelled elements ("New Tab shortcut: ⌘T"), panes are labelled groups ("General settings"), toolbar items have a label, tooltip and image description. The standalone test walks each pane's view tree and fails on any unlabelled control.
- Tests: standalone `TestSettingsWindow`, `TestProfilesPane`, `TestLinksPane`, `TestShortcutsPane`, `TestSettingsAccessibility`, `TestMainMenuSettings`; selftest phases `settings`, `profiles`, `shortcuts`.
