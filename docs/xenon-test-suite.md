# Xenon test suite: quiet mode and full mode

Design for phase T of `docs/xenon-settings-plan.md` (section 7). It maps every
bullet of the coverage map (7.2) to concrete scenarios, says which mode runs
each one, sets the performance and stability thresholds, and says where
results go. Part 1 (this commit) adds the design, the full-mode runner and its
dry run. The new quiet-mode selftest phases listed below are added by a
follow-up worker after the `out/Default` rebuild.

## 1. Two modes

| | Quiet mode (default) | Full mode |
|---|---|---|
| When | any time, also while the owner uses the Mac | only after the owner said in chat they are away **for this run** |
| Gate | none | `XN_FULLMODE=1`, set by the assistant after that go-ahead; the runner refuses without it |
| Input | synthesized `NSEvent`s inside the process (`[window sendEvent:]`, test pointer hooks) | real `CGEvent` mouse, keyboard, scroll / swipe; app activation of the test browser |
| Windows | "Testing Display" only, `open -g -n`, never activated | "Testing Display" only; every input point is checked against its bounds |
| Runners | standalone `--uitest` (`standalone/run_ui_tests.sh`), Helium `--xenon-selftest=<phase>` (`testdata/run_selftests.sh`, `run_onscreen.sh`) under `build/src/chrome/browser/ui/cocoa/xenon/` | `testdata/run_fullmode.sh` (repo root) |
| Versioned in | `patches/xenon/xenon-ui.patch` (build/src is gitignored) | repo root `testdata/` (git) |

Full mode never starts from a schedule or from another suite. The quiet rules
in `CLAUDE.md` stay in force for every other run.

## 2. Quiet mode

### 2.1 Structure

1. Standalone suite (`standalone/run_ui_tests.sh`, `XN_TEST_SCREEN="Testing Display"`,
   under `timeout 900`): shared Cocoa code, mock engine (`standalone/xn_mock_engine.*`, one `XNMockEngine` per Space
   behind an `XNMockWindow`, replacing the old mock model), pixels of Xenon's own views.
2. Helium selftests (`testdata/run_selftests.sh [phase ...]`): real Chromium tabs, one
   throwaway profile per phase, fixtures from `make_fixtures.sh` on 127.0.0.1:8799.
3. On-screen captures (`testdata/run_onscreen.sh`): window-only screenshots, light / dark.
4. Bench (`chromium/xn_bench.sh` + `--xenon-selftest=bench`): Xenon vs stock numbers.

Each failing check is fixed or quarantined with a written reason in
`docs/xenon-decisions.md`; no retry-until-green.

### 2.2 Selftest phases: present and to add

Present today (dispatch in `chromium/xn_selftest.mm`, `RunScenario`; run list in
`testdata/run_selftests.sh`): `full` (default out-dir run), `windows`, `fullscreen`
(only with `XN_FULLSCREEN=1`, switches macOS Spaces), `app`, `ubo`, `appearance`,
`loading`, `prompts`, `find`, `settings`, `media`, `crosswindow`, `customize`,
`persist-1`/`persist-2`, `favorites`, `archive`, `permissions`, `empty`, `delspace`,
`pathfinder`, `profiles`, `shortcuts`, `text`, `bench`, `onscreen`, `spaces-1`/`spaces-2`,
`spaces-migrate`/`spaces-migrate-2`, `shared`, `shared-close`, `shared-fs`, `shared-frames`,
`shared-pointer`, `shared-slide`.

Opt-in phase `helium-ui` (`run_selftests.sh helium-ui`): walks every Space's BrowserView (two levels, 1 Space, 2 Spaces, after a new tab) and prints `XENON-HELIUMUI <class> visible= drawn= bounds= layer=` per view plus the widget compositor visibility. FAILs when stock Helium chrome (tab strip, toolbar, bookmark bar, side panel, ...) is drawn with non-empty bounds inside the window. Allowed to draw: the contents view, the infobar container (Xenon's layout places it under the page on purpose) and the window scrim (modal dimming).

Standalone tests present (selection): `TestTabDrag*`, `TestPinAnimation`, `TestPinnedHeader`,
`TestFavorites*`, `TestArchive`, `TestSpaceSwipe*`, `TestSpacesMenu`, `TestDeleteSpace`,
`TestProfiles*`, `TestPathfinder*`, `TestLinksPane`, `TestShortcuts*`, `TestSettings*`,
`TestMediaControls`, `TestPatternBlend`, `TestSidebarBackgroundFade`,
`TestGlassIgnoresBehindWindow`, `TestProceduralBackgrounds`, `TestAppearanceSwitch`,
`TestPermissionPrompt`, `TestFindBar`, `TestCommandBar`, `TestVisualVerify`, `TestWindow*`.

To add (follow-up worker, after the rebuild; all in `xn_selftest.mm` + `run_selftests.sh`):

| New phase | Covers | Notes |
|---|---|---|
| `perf` | startup marks, Space switch frame intervals, Cmd+T latency, memory with 1 / 3 / 6 Spaces | prints `XENON-PERF key value`; same thresholds file as full mode (`testdata/fullmode/thresholds.env`); prefer `out/Release` |
| `soak` | open / navigate / close / switch loop for `XN_SOAK_MIN` (default 30) min | RSS each minute, window and renderer counts, crash reports |
| `nav` | back / forward / reload / stop, error page, offline (`--host-resolver-rules`), redirect, HTTPS warning, `target=_blank`, `window.open`, links from other apps (`application:openURLs:` in process) | server: add `/redirect` and a self-signed TLS sibling of `xn_slow_server.py` |
| `tabs-extra` | close others / to the right, duplicate, reopen closed, crashed tab (`chrome://crash`), loading states, tooltips, tab search | |
| `pagefeat` | zoom, print preview, save page, view source, DevTools, context menus, text selection | copy / paste only on a private named pasteboard, never the general one |
| `downloads` | start, pause, resume, open, show in Finder (asserted at the call, Finder not activated) | |
| `extensions` | install, enable, disable, remove, popup, per-profile state | |
| `cookies` | cookie isolation between Spaces (profiles) | |
| `datasafety` | kill -9 during save, corrupt `Xenon State`, profile deletion leaves no files | runner-side kill and file corruption, then a second phase checks |
| `a11y` | keyboard traversal of sidebar, settings, dialogs; every control labelled | |
| `golden` | screenshots per control state vs approved goldens in `docs/xenon-verify/golden/` | tolerance and masks in the phase; window-only capture |
| `visual-a11y` | Reduce Motion, Reduce Transparency, Increase Contrast via in-process overrides | never the system setting in quiet mode |
| `bg-seed-1` / `bg-seed-2` | seeded backgrounds identical across restart and window resize (I9) | restart pair like `persist-1/2` |

Also wanted from the app for both modes (small hooks, to add with the phases):
`--xenon-perf-log=<file>` (frame intervals during Space transitions, one ms value per
line) and `--xenon-test-state=<file>` (JSON dump of windows, Spaces, rows, pinned,
favorites, open bubbles on every model change). Until they exist, full mode reads
state through CDP, `Xenon State` and the accessibility tree (section 3.3), and
`perf-space-frames` reports SKIP.

## 3. Full mode

### 3.1 Files

| File | Role |
|---|---|
| `testdata/run_fullmode.sh` | runner: gate, plan print, preflight, display, fixtures, caffeinate, watchdog, per-scenario timeout, failure shots and video, report |
| `testdata/fullmode/xn_driver.swift` | driver, compiled to `build/fullmode/xn_driver` (gitignored) with `swiftc` |
| `testdata/fullmode/scenarios.sh` | scenarios and helpers; `list` / `smoke` / `run <name>` |
| `testdata/fullmode/lib_more.sh`, `sc_*.sh` | page readiness, state checks, further scenarios (sourced by `scenarios.sh`) |
| `testdata/fullmode/make_fm_fixtures.sh`, `fm_server.py` | extra fixture pages, test extension; second local server (port 8798) |
| `testdata/fullmode/thresholds.env` | every threshold and timeout, DEV and REL columns |

The fixture generator and server stay where quiet mode has them
(`build/src/chrome/browser/ui/cocoa/xenon/testdata/make_fixtures.sh`,
`chromium/xn_slow_server.py`, in `xenon-ui.patch`); the runner adds its own
`fm-*.html` pages to the same served folder and serves on port 8797 (quiet mode
uses 8799, so both can coexist).

### 3.2 Safety

- Gate: without `XN_FULLMODE=1` the runner prints the plan and exits 7; the driver
  independently refuses any real event without it (exit 7).
- Display: "Testing Display" bounds come from `NSScreen` + `CGDisplayBounds` (global,
  top-left origin). Missing: the runner creates it with the BetterDisplay CLI
  (1920x1080) and stops if that fails. The dry run never creates it.
- Points: every point of every path (moves, drags, swipes) must lie inside the
  display; one outside is refused, never clamped onto it (exit 4).
- Focus: before every event the frontmost app must be the test browser (exit 6). For
  pointer events the topmost window under the point must belong to the test browser
  (or be the menu bar while it is frontmost). So no input can reach another app.
- Profiles: `/tmp/xenon-fullmode.*/prof-<name>`, pre-seeded download and save folders
  inside it, `--use-mock-keychain`, `--no-first-run`, no sign-in.
- Network: `--host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE 127.0.0.1"`,
  `--disable-background-networking`, `--disable-component-update`.
- Awake: `caffeinate -dimsu -w <runner pid>`.
- Timeouts: per scenario (`SCENARIO_TIMEOUT`, soak `SOAK_TIMEOUT`) through `timeout -k`,
  per run (`RUN_TIMEOUT`) through the watchdog, which kills every process of the
  throwaway user-data-dirs and the runner. `cleanup` (EXIT trap) kills browsers, the
  recorder, the server, caffeinate and restores appearance.
- Appearance: system dark mode and the accessibility display settings are
  snapshotted at start and restored after each scenario and at exit if they changed.
  Scenarios change appearance through the app's own Settings, not the system.
- Log: every input (driver events, launches, kill -9, activation) is one line in
  `input.log`: time, `real`/`dry`, kind, detail, pid. The report links it.
- One run at a time: `/tmp/xenon-fullmode.lock`. Only the throwaway processes are ever
  killed, never the owner's Xenon.
- macOS permissions (Accessibility for CGEvent and AX, Screen Recording for
  `screencapture`) are granted by the owner to the terminal; the runner only checks.

### 3.3 Driver and app state

`xn_driver` posts input with human-like timing: eased, slightly curved mouse paths at
8-14 ms per step, press 55-110 ms, key down 45-95 ms and 80-160 ms between keys,
drags with a hold before and after, swipes as continuous two-finger scroll
events with began / changed / ended phases. Jitter is seeded (`--seed`), so a run can
be replayed.

State is read through what exists today:

| Source | Used for |
|---|---|
| Chromium remote debugging, `--remote-debugging-port=9333` on 127.0.0.1 (`cdp-list`, `cdp-eval`) | open tabs and URLs, page state (`document.fullscreenElement`, title set by fixture pages) |
| `<profile>/<dir>/Xenon State` (JSON) | pinned tabs, Spaces, favorites, restore |
| Accessibility tree (`ax-find`, `ax-value`, labels from `accessibilityLabel` in the Xenon sources) | Settings panes, recorder capsule, find bar match count, media buttons ("Mute Tab", "Pause Media"), permission prompt, Pathfinder suggestion |
| `CGWindowListCopyWindowInfo` (`windows`, `wait-window`) | window geometry, all on the Testing Display, startup time |
| `screencapture -R` of the display region | screenshots, pixel diffs (`imgdiff`), failure shots |

Selectors marked UNVERIFIED in `scenarios.sh` have not been seen in a real run yet.

### 3.4 Scenarios

"A normal day" (7.3): `day-launch`, `day-restore`, `day-search`, `day-tabs`, `day-pin`,
`day-spaces`, `day-download`, `day-permission`, `day-find`, `day-shortcut-rebind`,
`day-fullscreen-video`, `day-quit-relaunch`, `day-crash-recovery`.
Settings plan: `set-entry-points`, `set-profiles`, `set-links-rule`, `feat-media`,
`feat-pin-animation`, `feat-background-fade`, `feat-glass-behind`, `vis-light-dark`,
`text-no-helium`. Performance: `perf-startup`, `perf-memory`, `perf-space-frames`,
`soak`. `testdata/run_fullmode.sh --list` prints them with one line each.

Coverage expansions (2026-12-20 and 2026-12-24). The 2026-12-24 scenarios and fixes have
only been dry run: treat every selector and coordinate in them as UNVERIFIED until a real run.
There are no note-only checks: a selector that is not found fails the scenario.

| Area | Scenarios |
|---|---|
| Tabs | `tab-drag-reorder`, `tab-context-menu`, `tab-close-reopen`, `tab-keys-switch`, `tab-search`, `tab-empty-state`, `tab-hover-tooltip`, `tab-crashed`, `tab-pinned-unpin`, `tab-pinned-kept`, `tab-multiselect-cmd`, `tab-multiselect-shift`, `tab-auto-archive` (`--archive-after`, restore from More > Recently Archived), `tab-many`, `media-other-space` |
| Folders | `folder-create-collapse`, `folder-add-remove`, `folder-menu-rename-sub`, `folder-delete`, `folder-persist` |
| Favorites | `fav-add-remove`, `fav-restore`, `fav-drag-reorder` |
| Sidebar | `sidebar-collapse-peek`, `sidebar-resize-limits`, `sidebar-width-persist`, `sidebar-hidden-persist`, `sidebar-peek-resize`, `sidebar-lights-hover`, `sidebar-width-windows`, `sidebar-old-peek-setting` |
| Navigation | `nav-history`, `nav-stop-loading`, `nav-error-offline`, `nav-redirect`, `nav-popups`, `nav-https-warning`, `nav-command-bar`, `nav-command-bar-menus`, `nav-type-after-enter` (regression for lost characters), `nav-anchors`, `nav-server-redirect`, `nav-http-errors`, `nav-long-url`, `nav-toolbar-buttons` |
| Peek | `peek-shift-click`, `peek-animation`, `peek-commands` |
| Spaces | `spaces-click-menu`, `spaces-reorder-delete`, `spaces-rename-settings`, `spaces-customize`, `spaces-drag-tab`, `spaces-own-tabs`, `spaces-theme-persist`, `spaces-icon`, `spaces-cookie-isolation` |
| Page | `page-zoom`, `page-view-source-devtools`, `page-context-menu`, `page-print-save`, `page-selection-copy`, `page-downloads-popover`, `page-permission-deny`, `page-password-prompt`, `page-password-fill`, `page-file-upload`, `page-extensions`, `page-alert`, `page-confirm`, `page-prompt`, `page-beforeunload`, `page-basic-auth`, `page-pdf`, `page-paste-undo`, `page-text-drag`, `page-iframe`, `page-find-nomatch-case`, `page-pip`, `page-fullscreen-exits`, `page-download-cancel`, `page-download-failure`, `page-external-protocol-cancel` |
| Extensions | `ext-popup`, `ext-pin`, `ext-pin-per-space`, `ext-disable-remove` (unpacked fixture, `--load-extension`) |
| Window | `win-multi`, `win-private`, `win-fullscreen`, `win-close-cancel`, `win-close-accept`, `win-close-warning-off`, `win-move`, `win-resize-min`, `win-zoom`, `win-two-restore-quit`, `win-two-restore-kill`, `win-private-no-trace` |
| Settings | `set-panes-walk`, `set-links-test-url`, `set-shortcuts-search`, `set-appearance-persist`, `vis-space-colors`, `set-general-switches`, `set-general-tour-button`, `set-appearance-spaces`, `set-appearance-choice`, `set-profiles-options`, `set-profiles-rename`, `set-privacy-switches`, `set-privacy-crash-popup`, `set-links-rule-edit`, `set-links-off`, `links-dont-ask`, `set-shortcuts-reset`, `set-shortcuts-persist-import`, `set-advanced-reset`, `set-advanced-links` |
| Menus | `menu-tabs-file`, `menu-spaces-help` (app menu bar by AXPress, driver `ax-menu`), `menu-more-button` |
| Welcome, tour | `welcome-*` (first run), `welcome-tour-full` / `-arc` / `-none`, `tour-full-replay`, `tour-arc-replay` |
| Data, a11y, stability | `data-corrupt-state`, `data-kill-during-save`, `a11y-main-labels`, `a11y-keyboard-sidebar`, `a11y-keyboard-settings`, `stress-random-a`, `stress-random-b`, `soak` |

Sources: `scenarios.sh` sources `lib_more.sh` (page readiness, state checks, helpers),
`sc_tabs.sh`, `sc_window_nav.sh`, `sc_page.sh` and `sc_settings.sh`. Extra fixtures come from
`make_fm_fixtures.sh` (pages, unpacked extension) and `fm_server.py` (port 8798: Basic auth
with a throwaway fixture pair, status codes, redirect, cookies, PDF, slow and broken downloads).

Selecting: `--only a,b`, `--area tabs,spaces` (second column of `--list`), `--smoke` (11 main
path scenarios, roughly 5 minutes, estimated). A full run of all scenarios with the 30 minute
soak is estimated at 2 to 2.5 hours. `XN_STRESS_SEED` / `XN_STRESS_STEPS` replay or resize the
random runs; the plan is saved in the run folder.

Page readiness: after Enter, `goto_url` / `newtab_url` wait through CDP for
`document.readyState == complete` and two animation frames (best effort, 6 s), then 0.3 s.
`nav-type-after-enter` deliberately bypasses the helpers.

#### Not covered (reason)

- Import from another browser, including opening the import page: the importer reads
  `NSHomeDirectory()` and has no override for fixture data, so it would read the owner's browsers.
- Dragging a page link into the sidebar: the sidebar registers no dragged types (not implemented).
- Tour resumed after a restart: no resume code in `xn_tour.mm`; the replay scenario only checks
  that a finished tour does not come back.
- Sidebar width menu or Settings slider: neither exists (drag the edge only). There is no
  "On startup" setting either.
- Download pause / resume: the Xenon popover has no such control. "Show in Finder" and "Open
  data folder" are never pressed (they open Finder).
- Camera, microphone, location, `getUserMedia`: not scripted, because it is not verified that
  fake-device flags avoid macOS TCC dialogs.
- "Make Xenon the default browser" and "You are my favorite": macOS dialogs.
- Exporting shortcuts: the save panel's folder cannot be guaranteed to be inside the throwaway
  folder.
- Reduce Motion / Transparency, Increase Contrast: the app reads the system setting only; there
  is no app flag, and the suite does not change system settings.
- Trackpad back / forward gestures, Cmd+H, minimize, Dock, links from other apps, launching
  other apps (the mailto prompt is only cancelled), VoiceOver, address autofill on / off,
  extension installation from the web store.

Each scenario: launch a fresh throwaway profile on the display, activate it, real
input, assertions on state (CDP, `Xenon State`, AX) and screenshots, quit with Cmd+Q
(kill only on hang). Results: PASS, FAIL, SKIP (missing hook), TIMEOUT, ABORTED (run
timeout); PLANNED in the dry run.

Harness notes (first real run, 2026-12-01): Chromium's "Warn before quitting" is on by
default, so a tapped Cmd+Q only shows "Hold Cmd+Q to Quit"; the scenarios seed
`Local State` with `browser.confirm_to_quit=false`. AX lookups ignore the main menu bar and
only match elements whose centre is on the Testing Display (menu-bar items share labels with
in-window ones). Preflight reports foreign windows over the Testing Display (e.g. a
"quit unexpectedly" dialog); the owner dismisses them.

### 3.5 Dry run

`testdata/run_fullmode.sh --dry-run` sends no input and launches no app. It checks the
tools, compiles the driver, runs the driver selfcheck (bounds, refusal of points left /
right / below the display and at the centre of every other display, key table),
finds the display, checks the window rect, checks the gate (a real event without
`XN_FULLMODE=1` exits 7), generates fixtures and fetches some of them from both
servers, then runs every scenario in plan mode: each driver call is validated
against the display bounds and logged as `dry`, launches and assertions are only
printed. It ends by checking that the input log has 0 `real` lines and that no
browser runs. Report: `/tmp/xenon-fullmode.*/fullmode-dryrun-<date>.md` (not in docs).

## 4. Coverage map (7.2) to scenarios

Q = quiet (existing phase or standalone test), Q+ = quiet phase to add (2.2), F = full-mode
scenario in part 1, F+ = full-mode scenario to add later, M = manual or not automated.

| Area / bullet | Quiet | Full |
|---|---|---|
| Tabs: open, close, switch, reorder by drag | Q `full`, `TestTabDrag`, `TestNewTabTypeClose` | F `day-tabs`, `tab-drag-reorder` |
| Tabs: reopen closed, duplicate, close others / to the right | Q+ `tabs-extra` | F `tab-close-reopen`, `tab-context-menu` |
| Tabs: pin / unpin incl. animation | Q `favorites`, `TestPinAnimation` | F `day-pin`, `feat-pin-animation`, `day-shortcut-rebind`, `tab-pinned-unpin`, `tab-pinned-kept` |
| Tabs: favorites add / remove / reorder, folders | Q `favorites`, `TestFavorites*` | F `fav-add-remove`, `fav-restore`, `fav-drag-reorder`, `folder-*` |
| Tabs: archive after N hours, Recently Archived | Q `archive`, `TestArchive` | F `tab-auto-archive`, `menu-tabs-file` |
| Tabs: tab search, hover and tooltips, loading states | Q `windows` (Cmd+Shift+A), `loading`, Q+ `tabs-extra` | F `tab-search`, `tab-hover-tooltip`, `nav-stop-loading` |
| Tabs: crashed tab | Q+ `tabs-extra` | F `tab-crashed` |
| Tabs: media icons (audio, video, both) | Q `media`, `TestMediaControls` | F `feat-media` |
| Spaces: create, rename, reorder, delete | Q `spaces-1/2`, `delspace`, `TestSpacesMenu`, `TestDeleteSpace` | F `day-spaces` (create), `spaces-rename-settings`, `spaces-reorder-delete`, `menu-spaces-help` |
| Spaces: switch by click, swipe, shortcut, menu | Q `shared-slide`, `TestSpaceSwipe*`, `windows` | F `day-spaces` (keys, number, swipe), `spaces-click-menu`, `spaces-drag-tab` |
| Spaces: background fade patterned <-> plain | Q `TestPatternBlend`, `TestSidebarBackgroundFade` | F `feat-background-fade` |
| Spaces: sidebar visibility same in every Space | Q `shared`, `TestSidebarBrowserWide` | F `spaces-own-tabs`, `sidebar-collapse-peek` |
| Spaces: cookie isolation | Q+ `cookies` | F `spaces-cookie-isolation` |
| Profiles: add, rename, remove | Q `profiles`, `TestProfiles*` | F `set-profiles`, `set-profiles-rename` |
| Pathfinder routing between profiles | Q `pathfinder`, `TestPathfinder*` | F `set-links-rule`, `set-links-rule-edit` |
| Navigation: omnibox typing, suggestions, search, URL entry | Q `full` (autocomplete base), `TestCommandBar` | F `day-search`, `day-tabs` |
| Navigation: back / forward / reload / stop | Q `full` (back / forward / reload), Q+ `nav` (stop) | F `nav-history`, `nav-stop-loading` |
| Navigation: NTP, error pages, offline, HTTPS warnings, redirects | Q+ `nav` | F `nav-error-offline`, `nav-redirect`, `nav-https-warning`, `nav-server-redirect`, `nav-http-errors` |
| Navigation: `target=_blank`, `window.open`, links from other apps | Q `windows` (popup), Q+ `nav` | F `nav-popups`, `peek-shift-click` (other apps: M, never drives another app) |
| Page: find in page | Q `find`, `TestFindBar` | F `day-find`, `page-find-nomatch-case`, `page-iframe` |
| Page: zoom, print preview, save, view source, DevTools | Q `prompts` (zoom, print), `windows` (DevTools), Q+ `pagefeat` | F `page-zoom`, `page-view-source-devtools`, `page-print-save` |
| Page: selection, copy / paste, drag and drop of links and files, context menus | Q+ `pagefeat` | F `page-selection-copy`, `page-context-menu`, `page-paste-undo`, `page-text-drag` (clipboard saved and restored) |
| Page: downloads start / pause / resume / open / show in Finder | Q `full` (start), Q+ `downloads` | F `day-download`, `page-downloads-popover`, `page-download-cancel`, `page-download-failure` |
| Page: permission prompts (camera, mic, location, notifications) | Q `permissions`, `TestPermissionPrompt` | F `day-permission` (notifications); `page-permission-deny`; camera / mic / location M (system TCC dialogs) |
| Page: password and autofill prompts | Q `prompts` | F `page-password-prompt`, `page-password-fill` (mock keychain only) |
| Page: fullscreen video, picture-in-picture | Q `fullscreen` (XN_FULLSCREEN=1), `windows` (PiP) | F `day-fullscreen-video`, `page-fullscreen-exits`, `page-pip` |
| Page: file upload dialogs | M | F `page-file-upload` (Escape cancels the panel) |
| Extensions: install, enable, disable, remove, popup, toolbar, per-profile | Q `full`, `windows` (popup, commands), Q+ `extensions` | F `page-extensions`, `ext-*` |
| Window: move, resize, minimize, multiple windows | Q `full` (Cmd+N), `crosswindow`, `TestWindow` | F `feat-glass-behind`, `win-*` (move, resize, zoom, close confirmation, two windows, private) |
| Window: native fullscreen and exit, split screen, Mission Control | Q `fullscreen`, `shared-fs` (XN_FULLSCREEN=1) | F `win-fullscreen` (full mode only: switches macOS Spaces) |
| Window: Cmd+H and Cmd+Q, quit and relaunch with session restore | Q `persist-1/2` | F `day-restore`, `day-quit-relaunch` |
| Window: crash recovery (kill -9) | Q+ `datasafety` | F `day-crash-recovery` |
| Window: Dock icon and menu, default browser handoff | M (Dock is not on the Testing Display) | M |
| Settings: each pane from every entry point | Q `settings`, `TestMainMenuSettings`, `TestGearMenu` | F `set-entry-points` |
| Settings: every control persists after restart, per-profile vs global | Q `settings`, `TestSettingsApplyLive`, Q+ restart pair | F `set-panes-walk`, `set-general-*`, `set-appearance-*`, `set-profiles-options`, `set-privacy-*`, `set-advanced-*` |
| Settings: shortcut recording, conflicts, search by name / combo / both, Reset All | Q `shortcuts`, `TestShortcuts*` | F `day-shortcut-rebind`, `set-shortcuts-reset`, `set-shortcuts-persist-import` |
| Settings: Pathfinder rules end to end | Q `pathfinder`, `TestPathfinderCoordinator` | F `set-links-rule` |
| Visual: light and dark, accent colours | Q `appearance`, `onscreen`, `TestAppearanceSwitch` | F `vis-light-dark` |
| Visual: Reduce Motion / Transparency, Increase Contrast, display scale | Q+ `visual-a11y` | F+ `vis-space-colors` for colours; Reduce Motion etc. (system settings restored by the watchdog) |
| Visual: glass independent of what is behind (I8) | Q `TestGlassIgnoresBehindWindow` | F `feat-glass-behind` |
| Visual: seeded backgrounds stable across restart and resize (I9) | Q `TestProceduralBackgrounds`, Q+ `bg-seed-1/2` | F `spaces-customize` (restart) |
| Visual: golden images per control state | Q `TestVisualVerify`, Q+ `golden` | M (goldens approved by the owner) |
| Accessibility: labels, keyboard navigation, VoiceOver order | Q `TestSettingsAccessibility`, Q+ `a11y` | F `a11y-main-labels`, `a11y-keyboard-sidebar`, `a11y-keyboard-settings`; VoiceOver M |
| Text: "Helium" never visible (I3) | Q `text` | F `text-no-helium` |
| Perf: startup | Q `bench` (`xn_bench.sh`), Q+ `perf` | F `perf-startup`, `day-launch`, `day-restore` |
| Perf: Space switch frame times | Q `shared-frames`, Q+ `perf` | F `perf-space-frames` (SKIP until `--xenon-perf-log`) |
| Perf: tab-open latency | Q `bench`, Q+ `perf` | F `day-tabs` |
| Perf: memory 1 / 3 / 6 Spaces | Q+ `perf` | F `perf-memory` |
| Stability: 30 min soak, random input | Q+ `soak` | F `soak`, `stress-random-a`, `stress-random-b` |
| Data safety: migration of old `Xenon State` | Q `spaces-migrate/-2` | M |
| Data safety: kill during save, corrupt state, profile deletion leaves no files | Q+ `datasafety` | F `day-crash-recovery`, `data-kill-during-save`, `data-corrupt-state` |

## 5. Thresholds

Numbers live in `testdata/fullmode/thresholds.env` (one file for both modes; the
quiet `perf` / `soak` phases will read it too). DEV = `out/Default` (component build),
REL = `out/Release`; the runner picks REL when the app path is under `out/Release/`.
Baselines: `chrome/browser/ui/cocoa/xenon/BENCHMARKS.md` (dev build, M1 Pro: cold
window visible 2614 ms median, new tab visible 20 ms, browser RSS 345 MB with one tab).

| Metric | DEV | REL | Measured by |
|---|---|---|---|
| Startup cold, window visible (median of 3) | 3500 ms | 1500 ms | `open` -> first window of the pid on the display |
| Startup warm, window visible | 3200 ms | 1200 ms | same, existing profile |
| Startup -> first local page loaded | 6000 ms | 2500 ms | CDP |
| Cmd+T -> command bar focused (median) | 120 ms | 60 ms | key-down -> first changed frame of the browsing area (ScreenCaptureKit stream, `xn_driver watch`); AX polling and `screencapture` add 200+ ms of their own |
| Enter -> page committed (median) | 1200 ms | 500 ms | CDP url |
| Space switch frame interval p95 | 25 ms | 17 ms | `--xenon-perf-log` (to add) |
| Space switch worst frame | 50 ms | 34 ms | same |
| Space switch dropped frames (> 17.5 ms) | 10 % | 5 % | same |
| Browser RSS, 1 / 3 / 6 Spaces | 450 / 650 / 950 MB | 300 / 450 / 700 MB | `proc_pidinfo` |
| All processes physical footprint, 1 / 3 / 6 Spaces | 1200 / 2000 / 3200 MB | 900 / 1500 / 2400 MB | `footprint -p` over the user-data-dir (summed RSS double-counts shared dylib pages: 1.6 GB RSS = 0.74 GB footprint; the bundled uBlock Origin process alone is about 340 MB) |
| Soak 30 min: browser RSS growth after 5 min warm-up | <= 15 % and <= 120 MB | same | one sample per minute |
| Soak: RSS slope after warm-up | <= 3 MB/min | same | least squares |
| Soak: extra windows / renderers / new crash reports | 0 / 2 / 0 | same | CGWindowList, `ps`, DiagnosticReports |
| Glass behind window diff (I8) | <= 0.2 % px | same | `imgdiff` sidebar region |
| Background fade (I4) / pin animation (I7): in-between frames | >= 2 / >= 2 frames at 60 fps that differ from both ends | same | `xn_driver watch` (ScreenCaptureKit; one `screencapture` starts slower than the 250 ms animation) |

A threshold changes only with a line in `docs/xenon-decisions.md` saying why.

## 6. Results in `docs/xenon-verify/`

- Full mode: `fullmode-<date>.md` (pass / fail per scenario, time, reason, measured
  metrics with limits, preflight checks) and `fullmode-<date>/` with failure
  screenshots (display region only), the last two video chunks before the failure
  (`screencapture -v -V 20 -R <display>`, about 40 s at most) and `input.log`. A second
  run on the same day adds `-HHMM`.
- Trend: `perf-history.tsv` (date, mode, build, scenario, metric, value, unit, limit),
  appended by full mode and, once added, by the quiet `perf` / `soak` phases.
- Quiet mode (with the follow-up): `quiet-<date>.md` from a small wrapper that collects
  `run_selftests.sh` summaries, the standalone pass / fail counts and `XENON-PERF`
  lines. On-screen PNGs stay in `onscreen/`.

## 7. Known limits

- Swipes are continuous scroll events with phases; whether AppKit's swipe tracking in
  Xenon accepts them as a trackpad swipe is unverified (key and number switching cover
  the same feature if not).
- `screencapture -R` with negative global coordinates (display left of / above the main
  one) and `-v -V` for video are unverified until the first real run.
- Camera, microphone and location prompts would raise macOS TCC dialogs: not scripted.
- The menu bar is on the Testing Display only when it holds the frontmost app's menu, so it
  is never clicked. `menu-*` scenarios use `ax-menu` (AXPress on the item, same
  `XN_FULLMODE` and frontmost gate as real input); the others use keys and the "More" menu.
- Dry run proves only that the scripts parse and that planned points stay on the display:
  no selector, state key or timing is exercised by it.
