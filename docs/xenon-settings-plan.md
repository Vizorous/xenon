# Xenon Settings: Safari-style preferences window (development plan)

Status: phases A to E and G are implemented (A `89b605a`, B `28ea1a5`, C `1ac5dd5`, D `03efc7d`, E `baa8ba4`, G see git log). Phase F is superseded by `docs/xenon-shell-plan.md` (one shell per window, one Space per profile; steps 1–6 committed through `1209d61`). Rebuild and quiet, standalone and full-mode suites ran on 2026-12-02: full mode 20/26 first run, then the 6 failures fixed and passing on rerun (`docs/xenon-decisions.md`, "Shell step 6b"). Still open: one clean 26/26 full-mode run in a single pass, and the owner's sidebar hide + swipe check.

## 1. Problem

- Pathfinder, Shortcuts and profile management are not reachable or not usable in the running app, and "Settings…" can end up on Chromium's web settings page instead of Xenon's native window.
- The current native window (`xn_settings_window.mm`, 1206 lines) is a source-list sidebar with six sections (General, Appearance, Spaces, Pathfinder, Shortcuts, Privacy). The owner wants a different layout: a Safari-style preferences window with a toolbar of tabs on top (reference: the owner's screenshot of Arc's settings, tabs General / Profiles / Links / Shortcuts / Icon / Advanced).
- Profiles are now real Chromium profiles (one per Space), so there must be a proper Profiles pane.

## 2. Target design

A Safari/System-Settings-style preferences window:
- **Toolbar tabs** (`NSToolbar`, `toolbarStyle = NSWindowToolbarStylePreference`, selectable items, icon above label, selected item highlighted). The window title is the selected pane's name.
- **One pane at a time**, cross-faded; the window resizes in height to the pane (Safari behaviour), width fixed.
- Native AppKit controls, Liquid Glass chrome kept consistent with the sidebar and toolbar (reuse `XNGlassView` and the theme; follow the owner's colour scheme).
- Keyboard: Cmd+, opens it, Cmd+W closes, Cmd+1..6 pick a pane, arrow keys move between toolbar items.

Panes (order): **General, Appearance, Profiles, Links, Shortcuts, Advanced.** The Pathfinder pane is named **Links** in the toolbar (the feature keeps its name elsewhere in the docs and code).
- General: existing items (sidebar visible, sidebar peek, default browser, startup). Sidebar visible and peek are browser-wide, see item I1.
- Appearance: existing colour scheme and Space look controls (per-Space background, pattern, glass; kept from the current Appearance and Spaces sections).
- Profiles: new, section 3.
- Links (Pathfinder): existing model and rules editor moved into the pane, section 4.
- Shortcuts: new editor, section 5.
- Advanced: "Chromium Settings…" and "Chromium Privacy Settings…" buttons, developer options, reset Xenon state, open data folder.

## 3. Profiles pane (from the screenshot)

Layout, matching the screenshot:
- Top: intro text, "Profiles keep your data separate across Spaces: history, logins, cookies and extensions."
- Left card "Your Profiles": list of profiles, each row = name and "N Space(s)"; footer buttons: **+** (add profile), **−** (remove profile), **edit** (rename).
- Right column for the selected profile:
  - Search engine popup, "Search Settings…" button, "Include search engine suggestions" switch.
  - "Archive tabs after" popup (the existing `archiveInterval`, per profile).
  - "Download location" chooser (profile pref `download.default_directory`).
  - "Your Data and Settings" rows with arrows: Privacy and Security, Passwords, Credit Cards (payment methods), Notifications, Clear Browsing Data. Each opens the matching Chromium page (`chrome://settings/...`) in a tab of that profile's Space; the Space is switched to if needed.
- Not copied from the screenshot: "New documents" (Arc specific; no Xenon equivalent).

Model:
- Today each Space has exactly one profile (`xenon.spaces`, entry `profile`). The screenshot copy ("use any Profile across one or more Spaces") implies many Spaces per profile. **Assumption (documented in `xenon-decisions.md` when built): support both.** Phase 1 ships the pane with the 1:1 model and honest counts (every row says "1 Space"). Phase 2 lets several Spaces share a profile, which needs the shared-window host to key members by profile instead of by Space (`XNSpaceGroup` successor); per-Space tabs already live in the profile's `Xenon State` per space id, so this is a host change, not a data change.
- Add profile: asks for a name (and optional avatar emoji), creates a Chromium profile, and creates a first Space in it (or lets the user attach an existing Space in Phase 2).
- Remove profile: confirm sheet ("cookies, logins, history, passwords and extensions of this profile will be erased, and its N Space(s) removed"); never the last profile. Reuses the delete flow that exists for Spaces.
- Rename: display name only; the directory name never changes.
- Per-profile settings are written to the selected profile's prefs, not the key window's, so editing profile B while Space A is shown is correct. If that profile's Browser is not loaded yet, load it first (as Pathfinder's profile switch already does).
- Settings that are global (Spaces list, Pathfinder, Shortcuts) stay in local state and are labelled so; the pane makes clear which ones are per profile.

## 4. Links (Pathfinder) pane

- Move the existing Pathfinder UI (model, rules table, enable, auto routing, smart check, close original, per-rule "Always route") into the pane unchanged in behaviour; only the container changes.
- Rule editor profile picker lists the Profiles from section 3 (name and colour).
- Storage unchanged: local state `xenon.pathfinder` (shared by all profiles).
- Verify why the UI was not visible in the owner's run: reproduce on the real build, see section 6 phase A.

## 5. Shortcuts pane

Reference: the owner's second screenshot (Arc's Shortcuts). Everything is Liquid Glass (`XNGlassView` panels, theme colours), like the rest of the window.

Layout:
- Top banner: "Start with the basics" with a button "Learn the Essential Shortcuts" that opens a short native cheat sheet (the ten most used commands).
- Left: a glass card with a **search field** and, under it, a list grouped by sections (first "Customized Shortcuts", then categories: Tabs, Spaces and Profiles, Sidebar, Navigation, Page, Window, Pathfinder). Each row: command name on the left, a key capsule on the right (`⌥2`, `⌃⇧⌘C`, `---` when unset). Click a capsule to record; Esc cancels; Delete clears.
- Right: an explainer panel (large key-cap artwork, "Custom Shortcuts", a sentence on what it does) with **Reset All Shortcuts** and a **…** menu (export, import, restore a single category).
- Rows for Spaces are generated from the Space list: "Go to <Space name>" (default `⌥1..⌥9`), so renaming or reordering Spaces updates the list.
- Per-shortcut priority: a toggle "Xenon takes priority / the website takes priority" for shortcuts that pages commonly use (for example `⌘K`, `⌘/`), as in the reference ("choose whether the browser or a website takes priority").

Search (the owner's requirement): the field searches the **command name AND the key combination**, and a segmented control beside it lets the user choose **Name**, **Shortcut** or **Both** (default Both).
- Name: case-insensitive, diacritic-insensitive, matches words anywhere in the name.
- Shortcut: matches typed combos (`cmd shift p`, `⌘⇧P`, `command+shift+p`) normalized to a canonical form, and also accepts a recorded combo: a "record" icon in the field captures the next key press and filters to commands bound to it.
- Both: union of the two, name matches first.
- Results keep their section headers; an empty result shows "No shortcuts match".

Behaviour:
- Conflict detection (other Xenon commands and standard Cmd shortcuts) shows an inline warning and refuses duplicates; refuses system-reserved combos with an explanation.
- Storage: local state `xenon.shortcuts` (JSON map command id to key equivalent and priority), applied to the app menu (`NSMenuItem.keyEquivalent`) and to the window key handling so Cmd+, and the Chromium accelerators Xenon owns follow the map.
- Chromium accelerators that Xenon does not own stay read-only in their own list.

## 6. Phases

A. **[Opus]** **Diagnose and fix the entry points** (small, first). Reproduce "Settings… opens chrome://settings" and "no Pathfinder UI": check the app menu `Settings…`, Cmd+, with and without a key Xenon window, the Dock menu, and `AppController showPreferences:` (the path with no Xenon hook, which can open Chromium's page). Add a minimal hook in `patches/xenon/xenon-chromium-hooks.patch` (guarded by `BUILDFLAG(ENABLE_XENON_UI)`, marked `// Xenon`) so every Settings entry opens the native window. Selftest: each entry opens exactly one native Settings window on Testing Display.
B. **[Sonnet]** **New window shell**: replace the source list with the toolbar-tab window and the pane container with resize and cross-fade. Move General, Appearance, Advanced in. Keep the standalone app and Chromium in sync (shared Cocoa code).
C. **[Opus]** **Profiles pane (1:1 model)**: list, add, remove, rename, per-profile settings, data rows opening Chromium pages.
D. **[Sonnet]** **Links (Pathfinder) pane**: move in, wire the profile picker.
E. **[Opus]** **Shortcuts pane**: table, recorder, conflicts, storage, application to menu and key handling.
F. **[Opus]** **Shared profiles across Spaces** (separate step, after the single-window host is stable): many Spaces per profile, host keyed by profile, Add/Remove semantics, counts.
G. **[Sonnet]** **Polish and docs** (last of the settings phases): accessibility labels, dark/light, window restore position, update `docs/xenon-settings-menu.md` and `xenon-decisions.md`, regenerate `patches/xenon/*.patch`.

Build policy: write all phases first, then ONE rebuild of `out/Default` and one test pass (standalone `--uitest`, Helium selftests) on Testing Display, per `CLAUDE.md` (`open -g -n`, no real input, no activation).

## 6b. Additional work items (from the owner, in this plan too)

Each item is a phase of its own, written before the single rebuild. Items marked "observe" must be reproduced on the running app first (switching Space 1 to Space 2), not guessed.

- **I1. Sidebar show/hide is browser-wide.** Today `kSidebarVisible` and `kSidebarPeek` are per-profile prefs, so the sidebar's shown/hidden state changes when switching Spaces (each profile remembers its own). Move both to local state so there is one setting for the whole browser; switching Spaces never flips it. Migrate by taking the value of the first Space's profile. `[Sonnet]`
- **I2. Remove the Helium onboarding.** Delete the first-run / welcome onboarding UI, including the one that opens every time a profile is created. Assumption: remove it entirely (the owner said "we don't need it"); if one first-run screen per browser is wanted later it can come back as a Xenon page. Find it in the Helium patches (`patches/helium/`, onboarding page and the launch hook) and disable it with a patch under `BUILDFLAG(ENABLE_XENON_UI)`. `[Opus]` (Chromium startup and profile-creation paths)
- **I3. Helium to Xenon text audit.** Search every user-visible string: menus, About page, error pages, `chrome://` pages, settings, onboarding remnants, Dock menu, `Info.plist` and permission strings (`NSCameraUsageDescription` and others), update and keychain messages, window titles, tooltips, `.grd`/`.grdp` strings and `.xtb` translations. Fix in patches/resources; add a selftest that walks the app menu, the About page and `chrome://settings` and fails on the word "Helium" in visible text (allowlist for the open-source license text and credits). Runs together with Step 0. `[Sonnet]`
- **I4. Background fade between patterned and plain Spaces (observe).** Switching between a Space with a patterned background and one without cuts in instead of fading with the slide. Reproduce on the running app (Space 1 to Space 2), find why the pattern layer is not part of the cross-fade (the pattern layer is probably swapped, not blended, in `XNSpaceBackgroundView`), and drive pattern opacity with the same swipe-progress as the colour blend. Test with a standalone frame-sampling check at several progress values. `[Sonnet]`
- **I5. Media controls on tabs.** In each tab row (and favorites tiles where it fits): a **mute** icon when audio is playing (toggles muted state, shows muted state), a **pause** icon when media is playing (suspends via the media session; shows play when paused by the user), **both icons** when both apply. Source: Chromium tab alert state (`TabAlertState`: audio playing, audio muted) and the media session playback state per WebContents. Click targets are separate from the row click; icons animate in and out. `[Opus]`
- **I6. Remove the star (bookmark) icon from the top bar.** Remove the bookmark star from the toolbar. Bookmarking stays reachable through the menu and shortcut. `[Sonnet]`
- **I7. Pin animation.** When a tab is pinned: it scales down and fades out in place while the list below it closes up and shrinks (animated), then it pops into the pinned area (scale up with a short overshoot). Fluid and fast (about 0.25 s total, one continuous animation, no layout jumps); the reverse for unpin. Respect Reduce Motion. `[Sonnet]`
- **I8. Colours only from the background, never from outside the window.** The glass panels (`NSGlassEffectView`) sample whatever is behind the window, including other apps, which gives odd tints. Make the blend come from the Space background only. Approach: stop the window being see-through to the desktop (opaque window backing or a window-owned backdrop) and sample only the Xenon background layer; this overlaps the custom `CABackdropLayer` glass plan in `TODO.md` and `tools/glass-lab/NOTES.md`, so do them together: a custom backdrop that samples only the window's own content. Test with a window placed over a saturated colour and assert the panel colour is unchanged. `[Opus]`
- **I9. Procedural, seeded backgrounds.** Today patterns tile and visibly repeat. Replace tiling with a generator that renders one non-repeating image per Space from a **seed** (persisted per Space as `bg_seed`, so it looks the same after restart and is stable across window sizes): layered noise, topography, blobs, waves and similar styles driven by the seed plus the Space's colour points, rendered at the window size (cached, resized without regenerating). Controls: style popup, intensity (existing), a **Shuffle** button for a new seed. Existing Spaces keep their current look until the owner shuffles (migration sets a default seed that matches the current style as closely as possible). `[Opus]` for the generator design, `[Sonnet]` for the UI.

Order of work (all code first, one rebuild, one test pass; the test suite work is phase T below): Step 0 (rebrand, picker), I2 and I3 (they touch the same files as the rebrand), I1, phases A to G, I6, I7, I5, I4, I8, I9, then phase T (test suite, section 7), then Phase F (shared profiles) last and only after the single-window host is stable. The final step is the production build (section 10).

## 7. Test suite (robust, day-to-day coverage) and full mode

Owner: `[Opus]` for the design, the runner and the scenarios (Sonnet may add routine cases under Opus's structure). Goal: the suite must catch what a real person hits in a normal day, not only what the code paths touch.

### 7.1 Quiet mode (default, runs while the owner uses the Mac)

Test target: the dev build (`out/Default`), or the production build (`out/Release`) when it exists. The owner allowed using the production build for testing at any point; prefer it for performance numbers (startup, frame times, memory), because the dev build is a component build and is slower. Never rebuild `out/Release` while a test is running against it.

Rules unchanged from `CLAUDE.md`: only on "Testing Display", `open -g -n`, no real input, no CGEvent or osascript, no activation, no display sleep. Standalone `--uitest` and Helium `--xenon-selftest` phases, run in the background. Every new feature in this plan adds quiet-mode checks. Flaky checks are fixed or quarantined with a written reason, never retried until green.

### 7.2 Coverage map (every area gets scenarios in both modes where it makes sense)

- **Tabs:** open, close, reopen closed, switch, reorder by drag, duplicate, pin and unpin (including the pin animation), favorites add/remove/reorder, folders, archive after N hours, Recently Archived, close others and to the right, tab search, hover and tooltips, loading states, crashed tab, media icons (audio, video, both).
- **Spaces and profiles:** create, rename, reorder, delete, switch by click, swipe, shortcut and menu; per-Space backgrounds fade (patterned to plain and back); sidebar visibility is the same in every Space; cookie isolation between Spaces; profile add, rename, remove; Pathfinder routing between profiles.
- **Navigation:** omnibox typing, suggestions, search, URL entry, back/forward, reload, stop, new tab page, error pages, offline, HTTPS warnings, redirects, `target=_blank` and `window.open`, links from other apps.
- **Page features:** find in page, zoom, print preview, save, view source, DevTools, text selection and copy/paste, drag and drop of links and files, context menus, downloads (start, pause, resume, open, show in Finder), permission prompts (camera, mic, location, notifications), password and autofill prompts, fullscreen video, picture-in-picture, file upload dialogs.
- **Extensions:** install, enable, disable, remove, popup, toolbar, per-profile state, mirrored set across profiles if built.
- **Window:** move, resize, minimize, native fullscreen and exit, split screen, multiple windows, Mission Control, Cmd+H and Cmd+Q, quit and relaunch with session restore, crash recovery (kill -9 then relaunch), Dock icon and menu, default browser handoff.
- **Settings:** each pane opens from every entry point, every control persists after restart, per-profile versus global settings land in the right place, shortcut recording and conflicts, shortcut search by name, by combo and by both, Reset All, Pathfinder rules end to end (create, match, route, undo).
- **Visual:** light and dark, accent colours, Reduce Motion, Reduce Transparency, Increase Contrast, different display scale, glass colour is independent of what is behind the window (I8), seeded backgrounds are stable across restart and window resize (I9), no visible tiling, screenshots compared with approved golden images per control state (tolerance and masks documented).
- **Accessibility:** every control has an accessibility label, full keyboard navigation of the sidebar, settings and dialogs, VoiceOver traversal order spot-checks.
- **Text:** the word "Helium" never appears in visible UI (I3).
- **Performance and stability:** startup time, Space switch frame times, tab-open latency, memory with 1, 3 and 6 Spaces, a 30 minute soak (open, navigate, close, switch in a loop) checking memory growth, leaked windows and crashes; thresholds written in the suite and tracked in `docs/xenon-verify/`.
- **Data safety:** migration of an old `Xenon State`, kill during save, corrupt state file, profile deletion leaves no files behind.

### 7.3 Full mode (owner away; full use of the computer)

A separate runner (`testdata/run_fullmode.sh`) for when the owner is NOT using the laptop. It is the realistic end-to-end pass: real mouse and real keyboard, real focus.

- **Authorization:** it runs only when the owner has said they are away in chat for that run. It is never started on a schedule or by another suite. The runner refuses to start without `XN_FULLMODE=1` (set by the assistant after the owner's go-ahead) and prints what it will do. This is the one exception to the `CLAUDE.md` "no real input" rule, which stays in force for every other run; the work updates `CLAUDE.md` to describe the two modes.
- **Allowed in full mode:** app activation and focus changes, `CGEvent` mouse moves, clicks, drags, scroll and trackpad-style swipe gestures, `CGEvent`/`osascript` keyboard typing and shortcuts including Cmd combinations, menu bar clicks, Dock interaction, native fullscreen and Space switching, Mission Control, `screencapture` and screen recording of the Testing Display, `caffeinate` to keep the machine and display awake for the duration (no display sleep or lock during the run), switching the app's appearance and accessibility settings through the app or `defaults` and restoring them after.
- **Still required:** the windows live on "Testing Display" and input targets coordinates inside it (CLAUDE.md display rules: never discard or alter other displays; if the display is missing, create it via BetterDisplay or stop and report). No other apps are driven or quit, no files outside the project and the throwaway profiles are touched, no real accounts are signed in; web content comes from local fixture servers (`xn_slow_server.py` and siblings) so no real network is needed. Throwaway user-data-dirs under a temp folder, `--use-mock-keychain`.
- **Method:** scripted scenarios in plain code (a small Swift or Python driver around `CGEvent` plus the app's own test hooks to read state), each scenario: setup, real inputs with human-like timing (move then click, key down and up with delays, realistic drag paths), assert on app state and on screenshots, record a short video on failure. Scenarios mirror the coverage map (a normal day: open the browser, restore tabs, search, open several tabs, pin one, switch Spaces by swipe and keys, download a file, answer a permission prompt, find in page, use settings and shortcuts, rebind a key and use it, full-screen a video, quit, relaunch).
- **Safety:** a hard timeout per scenario and per run, a watchdog that kills the test browser and restores appearance settings if a scenario hangs, a log of every real input sent, and a final report (`docs/xenon-verify/fullmode-<date>.md`) with pass/fail per scenario, screenshots of failures and the thresholds measured.
- **Run it:** against the dev build first, and against the production build (allowed at any time, and always at the end, see section 10).

## 8. Risks and open points

- Shared profiles across Spaces (phase F) touches the window host; keep it separate so phases A to E do not depend on it.
- The key recorder must not capture system-reserved shortcuts; refuse and explain.
- Reading and writing another profile's prefs while its Browser is unloaded needs the profile loaded first; handle failure with an inline error, not a silent no-op.
- Some Arc features in the screenshot (account tab, icon picker, "Max") have no Xenon equivalent and are out of scope.

## 9. Working rules

- Model per phase is tagged `[Opus]` or `[Sonnet]` in section 6. Opus is for the hard parts: Chromium command routing (A), profile creation, deletion and cross-profile prefs (C), key handling and menu application of shortcuts (E), and the shared-window host change (F). Spawn those with `xenon-worker` and `model: "opus"`. Pane UI, moving existing UI, tests and docs stay on Sonnet.
- The test suite design, the full-mode runner and the scenarios are `[Opus]`; routine extra cases may be Sonnet.
- Full mode runs only after the owner says they are away; every other run follows the quiet-mode rules.
- Local commits only, no push. Do not commit merge artifacts (deleted `patches/series`, `helium-chromium` submodule state, generated `patches/` directories, `setup-logs/`).
- Dev build `build/src/out/Default`; never touch `out/Release`.
## 10. Production build (the last step)

After all code, the single dev rebuild, the quiet-mode pass and a green full-mode run on the dev build:
1. Make a full production build in `build/src/out/Release` (official build, non-component, arm64) using the settings recorded in `docs/xenon-decisions.md` (`chrome_pgo_phase=2`, `use_thin_lto=false`, `symbol_level=0`), with the new Xenon branding. It takes hours; run it in the background and do not touch `out/Default` meanwhile so dev builds stay possible.
2. Smoke-test the Release app: `APP=<out/Release/Xenon.app> testdata/run_selftests.sh app` in quiet mode, then the full-mode suite against the Release app when the owner is away.
3. Signing, packaging and the DMG are NOT part of this step unless the owner asks.
4. Record the build (commit hash, size, build time, test results) in `docs/xenon-decisions.md`.

Never start the production build while another build of the same tree is running.
