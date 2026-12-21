# Xenon refactor and correctness review | Codex

20 December 2026 · Documentation only · Independent working-tree review

**Start with state migration and restore.** A failed copy can leave the registry pointing to an empty profile. Then fix shortcut import and stale suggestions. For speed, remove repeated tab lookups and drag geometry scans first. For size, collapse duplicate rendering and input paths. Keep separate code wherever the behavior actually differs.

## Scope and confidence

Paths below start at `build/src/chrome/browser/ui/cocoa/xenon/` unless marked as repository paths. All 139 non-document files there matched the additions in `patches/xenon/xenon-ui.patch` line for line. The 94,352 lines include headers, generated data, tests and fixtures. Count the patch and its expanded tree once. Reviewed the three companion patches and repository test and signing support in the inventory below. Excluded compiled output, unrelated upstream Chromium, lab prototypes and backup files.

Whole-tree checks covered file contents, parity, symbols and repeated source. Manual review focused on the cited paths. Findings describe static behavior. Timing, UI effects and performance gains still need runtime verification. No build, UI launch or measurements performed. Each proposed test below is a future acceptance check.

## 1. Protect user data

### 1.1 High · Commit a Space split only after successful copy

`chromium/xn_space_registry.mm:130–151` changes profile directories, posts the split and commits local state immediately. `chromium/xn_profile_state.mm:741–761` skips existing destinations, ignores the write result and has no success reply. Sequencing protects later reads on that runner. The registry commit runs independently. A failed write, truncated destination or crash between those operations can strand a Space. A subsequent save of the original profile can discard the other Space's records.

- Stage the existing ID-to-directory mapping. Copy via atomic replacement, check the outcome and verify the destination contains the expected Space. Preserve a valid destination on retry. Treat an unrelated or partial file as a conflict.
- Publish the mapping only after all required copies succeed. Hold affected reads and source rewrites until resolved. Retain original state on failure. Reuse deterministic directory names and the existing sequenced runner.
- Test the phase-F fixtures with a failed directory creation, failed write, interrupted commit and second launch. Compare Space IDs, ordered tabs, pins, folders, favorites, archive and selected profile. Zero duplicates, no missing items.

### 1.2 High · Distinguish empty, unreadable and newer profiles

`chromium/xn_profile_state.mm:105–114, 264–287, 481–485, 583–595, 710–720`. A failed read returns the same empty string as absent state. A valid future version is accepted as version ≥4. Load ends in `changed`, which schedules serialization as v4 even when nothing changed. This can overwrite an unreadable file after a transient failure or strip newer fields on downgrade. The worker and main thread also parse the same JSON twice.

- Return a load result with status and the parsed dictionary. Distinguish first run, supported data, malformed data, I/O failure and newer version. Keep unreadable and newer state protected against writes. Preserve corrupt backups and handle backup failure explicitly.
- Separate notification from dirtying. Signal load once, retain the existing hook order, save actual migrations, repairs and startup edits. Remove the extra migration save request once that decision has one owner. Keep pending edits until load completes so a forced flush cannot serialize partial startup state.
- Verify clean launch causes no profile rewrite. Compare file bytes after read failure, future-version load and early quit. Exercise slow load with a tab opened meanwhile, v1–4 migration, bad JSON, backup retention and private windows. Keep archive trimming currently performed by `changed` when separating responsibilities.

### 1.3 High · Enforce favorite uniqueness and capacity across the whole merge

`chromium/xn_profile_state.mm:389–411, 642–685`. The loop checks existing favorites while collecting disk entries into a separate array. Two disk entries with the same ID both pass. The cap applies before appending startup favorites. Twelve stored tiles plus one new tile can produce thirteen. Tab deduplication happens later and cannot fix the favorites array.

Use one set of accepted IDs across favorites and tabs. Reserve room for startup favorites, preserve disk order and the existing startup-wins collision rule. Decide how to retain overflow before persisting repairs, for example as recoverable ordinary tabs. Keep distinct IDs with the same URL. Test duplicate disk IDs, startup collisions, favorite versus tab collisions, full capacity, invalid folder references and a second save/load. Assert one tile per ID, at most 12 tiles and a working active selection.

### 1.4 High · Preserve tabs beyond the restore limit

`chromium/xn_profile_state.mm:54,503–512,662–683,719`. The writer emits every eligible tab. The list reader stops accepting records at 2,000 **before** deduplication. A file with 2,001 distinct regular URLs loses its last row on load. A duplicate early in the list also consumes a slot. The automatic save can make that loss permanent.

Keep a bound on resource use. Count accepted unique records and preserve overflow for recovery before replacing any source file. Decide whether the limit governs materialized rows or persisted tabs. For a display limit, keep overflow lazy. For a product limit, enforce it before new entries and provide recovery for old files. Never silently truncate at save. Round-trip 1,999, 2,000 and 2,001 records, duplicates at the boundary, pinned New Tab, excluded blank unpinned New Tab, and a startup edit. Compare IDs after two restarts.

## 2. Fix visible behavior and asynchronous state

| Priority | Evidence and trigger | Smallest change and acceptance check |
|---|---|---|
| High | `xn_shortcuts.mm:1042–1054` sends `integerValue` to any JSON version. A file such as `{"version":null,"shortcuts":{}}` passes the outer checks and can raise an unrecognized selector exception. | Validate version type and supported range before conversion. Define missing-version compatibility separately. Reject null, objects, arrays, fractional and future versions with a visible error. Keep previous shortcuts and menu equivalents intact on failure. |
| High | `xn_browser_window_controller.mm:2698–2707` promotes a weak controller then directly writes `me->_deleteSpaceAlert`. If the controller has gone away, direct ivar access can crash. | Return immediately when the strong local is nil. Test closing a window with the sheet pending, cancel, confirm once, and a target removed by another window. Keep the existing model eligibility recheck. |
| Medium | `xn_command_bar.mm:650–665,704–720,873–900` inserts Delete Space at index zero when the provider returns no results. Return then opens a destructive confirmation in place of the plain navigation fallback. Confirmation still protects deletion. | Keep typed input as the default in the empty-provider case. Offer the command separately with explicit selection. Test “space” and “delete” with zero, one and many matches in both modes. Verify Return, arrows, Escape, confirmation and actual provider match identity. |
| Medium | `xn_pathfinder.mm:1076–1106` uses only the document URL for in-flight suppression. `chromium/xn_chromium_pathfinder.mm:68,211–233,419` shares the coordinator globally. Two tabs checking the same URL can lose the second result. A live active tab can also navigate elsewhere before the first result arrives. | Track navigation identity per tab and source profile. Validate it again before showing a Smart suggestion. Preserve intentional Auto routing to the destination Space. Test two profiles, two tabs, redirects, same-tab navigation, late replies and closing the source. |
| Medium | `xn_pathfinder.mm:882–898,925–958` checks freshness on lookup but leaves expired keys resident. Clear empties the dictionary while outstanding probes can repopulate it. | Bound entries, expire old keys and invalidate writes from pre-clear requests with a generation. Always finish pending bookkeeping. Test clear during a probe, cache expiry, unknown results, profile removal and repeated distinct documents. Keep candidate order independent of reply order. |

## 3. Remove work on frequent paths

1. **Tab refresh.** `chromium/xn_chromium_browser_model.mm:1213–1318` traverses the strip even on an incremental refresh. Each normal tab calls the linear `tabWithID:` in `chromium/xn_profile_state.mm:401–411`. For 2,000 unique loaded items matching 2,000 stored records, successful lookups alone can take 2,001,000 comparisons. Build one temporary ID index per rebuild, maintain it as new items appear and preserve the ordered array for rows. This takes expected linear lookup work with linear temporary space. Preserve duplicate-content handling, ownership transfer, frozen state, unloaded rows and pinned-first order. Compare incremental output with a forced full rebuild after each mutation.
2. **Sidebar drag.** `xn_sidebar_view.mm:5062–5116` partitions all rows, builds gaps from every row rect and scans again for the nearest gap. First remove the three temporary vectors by evaluating candidates in order as rows are visited. Then measure whether inspecting only neighboring rows plus section boundaries is worthwhile. Preserve tie order, empty sections, collapsed pins, auto-scroll, no-op drops, ghost placement and the separate favorite target. Compare old and proposed targets across every gap and midpoint.
3. **Cross-Space selection.** `chromium/xn_chromium_browser_model.mm:2613–2635` scans contents and materializes two `allValues` arrays per candidate member. Where an item ID exists, check identity against its mapped object. Keep a fallback for pages lacking an item ID. Verify favorite pages, other windows and identical URLs in distinct Spaces.
4. **Command bar.** `xn_command_bar.mm:775–828` continues enumerating tabs and history after capacity is reached. Stop each loop once its budget is full. Preserve duplicate suppression and the search slot. Measure standalone separately because the attached session uses Chromium autocomplete.
5. **Background rendering.** `xn_space_generator.mm:642–675,782–819` already coalesces in-flight work. Insertion recounts bytes and repeatedly scans for eviction. The last entry may exceed the 192 MiB target. Measure peak cost and eviction churn first. If material, maintain byte totals on insert, eviction and reset, deliver oversized images without caching, and preserve scale-aware fallback. Avoid introducing a general cache framework for a small list.

Record before/after p50 and p95 refresh and drag time, allocations, frame stalls and peak resident memory at 10, 100 and 2,000 tabs. Use the same build type, display scale and fixture. Compare changed-row counts, cache hits and pending renders. Keep a speed change only when outputs match and measured benefit warrants any extra code.

## 4. Reduce production code in small independent changes

| Source | Reduction | Output to preserve |
|---|---|---|
| `xn_command_bar.mm:650–665,830–845` | Share the assignment, fixed-row configuration, clearing and selection reset in one method. Calculate `Key(dedupe)` once at 731–734. | Keep query generation separate. Preserve IME composition, caret selection, inline completion, stale favicon guards, switch-to-tab and navigation fallback. |
| `xn_sidebar_view.mm:784–805,907–928` | Share drag threshold, disarm and cancel-tracking logic between rows and tiles. Keep the distinct arm predicates at mouse-down. | Ghost rows stay inert. Click below threshold activates once. Drag above threshold starts once. Media badges remain separately clickable. |
| `xn_sidebar_view.mm:2073–2102` | Remove the two reserved list kinds if no external numeric consumers exist. Replace the eight-object singleton table with stable identities for separator and New Tab. | Preserve pointer identity during table diffs and selection during inserts. Keep implicit zero defaults such as `XNPressStyleGrow` even if only declared once. |
| `xn_space_engine.h:92–102`, `chromium/xn_chromium_browser_model.mm:2536–2551`, `standalone/xn_mock_engine.mm:616–631` | Keep the seed-aware operation. Convert unseeded callers, including gallery and tests, to pass the current seed or use a single shared convenience function. Delete both forwarding bodies. | Legacy zero seed stays tiled until the style changes. No extra writes or random reseeding during opacity changes. |
| `xn_dialogs.mm:2771–2788`, `xn_settings_panes.mm:316–339` | Share the pattern transition returning seed and opacity. Set both slider value and enabled state from the result. Settings currently updates enabled state locally while Customize updates the value. | At opacity below 0.05 a non-none pattern restores the slider default. Switching to None disables intensity. Test both surfaces, live preview, cancel and reopening. |
| `xn_settings_shortcuts.mm:246–263,444–458` | Model notifications rebuild search results, dictionaries and views. Compare the ordered Space names before reloading for model-only changes. Keep shortcut store, query and mode updates immediate. | Renaming and reordering update Go to Space labels. Tab title changes should leave an active recorder, scroll position and focus alone. |
| `xn_shortcuts.mm:915–952,1078–1108` | The custom binding pass checks every other binding including defaults. Prove the second default-versus-custom pass redundant with import fixtures, then remove it. Retain the shared interactive validator. | Default collision, swap, reserved combo, disabled key, unknown ID, priority-only edit and export/import round trip. One notification on success, none on failure. |
| `chromium/xn_chromium_permission_prompt.mm:134,252–270,333,535–540` | Keep prompt-specific geometry and permission lifecycle separate. Share repeated action binding only if the weak lifetime and one-shot behavior remain obvious. | Allow once, persistent allow, deny, dismiss, system permission retry, element movement and close during callback. |
| `chromium/BUILD.gn:71–80` | Measure linked self-test contribution separately from production code. If release requirements permit, gate test sources and their entry points together. Retain a build capable of testing the actual release configuration. | No missing symbols with tests disabled. Keep standalone and attached suites runnable. Exclude generated catalogs and tests from production line-reduction targets. |

**Deletion rule.** Compare production lines added and removed, public selectors, state owners and allocations per operation. Prefer a local deletion when possible. A new helper should remove a repeated rule or a measurable cost. Moving methods to more files alone saves nothing. Avoid shortening code by merging independent lifetime checks, dropping fallback UI or compressing several actions onto one line.

## 5. Integration and UI contracts

| Surface | Verification after changes |
|---|---|
| Window host, shared window, shell and layout hooks | One visible shell per host. Change Spaces rapidly during resize, fullscreen and close. Verify native focus, content bounds, toolbar anchors, sidebar persistence and correct active profile. Hidden sidebar and concealed strip pass clicks through. Revealed controls accept them. |
| Tabs, favorites and switcher | Compare mock and Chromium sequences for pin, reorder, archive, undo, restore, move and close-last. Check title, favicon, media, unloaded state, 12-tile limit and MRU. Quick switch commits without showing panel. Held switch shows up to six cards. Escape cancels. |
| Toolbar, services, find and Peek | Check back/forward, loading, zoom, bookmark, extensions, downloads, password bubble, search count and focus restoration. Close and reopen Peek during animation. Preserve generation checks in `xn_browser_window_controller.mm:3563–3608` so an old completion cannot clear new transforms or blur. |
| Settings and profile isolation | Native choices in `xn_settings_profiles.mm:30` match WebUI in repository `patches/xenon/xenon-chromium-hooks.patch:903–907`. Verify 12 h default, 24 h, 7 d, 30 d and Never = 0 through both surfaces and restart. Keep per-profile archive preference separate from local-state appearance, shortcuts and Space registry. Test private windows leave no persistent edits. |
| Appearance, welcome, controls and icons | Light, dark, reduced motion, fallback glass, 1×/2×, minimum 820×560 and fullscreen. Check text contrast, focus ring, keyboard access, accessibility names, long titles, emoji variants, missing symbols, recents and onboarding dismissal. Keep emoji and symbol initialization independent. |
| Chromium integration | Check GN disabled, enabled with runtime XenonUI off, and on. Compare stock session restore, command enablement, WebUI visibility, profile picker and popup ownership. Keep repository branding and Bluetooth patches independent. Preserve the paired-device lock around both entry points during rebases. |

## 6. Make test results trustworthy before relying on them

- `testdata/run_selftests.sh:74–82` prints counts after launch and finishes the function with a pipeline ending in `head`. `testdata/run_onscreen.sh:15–18` similarly loses launch status. A timeout, empty log or FAIL can appear successful. Capture launch status immediately, require the phase-specific completion signal, distinguish expected termination phases, and aggregate failures across phases. Check with synthetic logs for pass, fail, timeout, missing log, teardown failure and expected kill. Keep GAP reporting separate.
- `standalone/run_ui_tests.sh:9–17` uses a broad process match, deletes a caller-selected output path and launches the binary directly. Use a unique owned run directory, track only the launched process, and preserve prior artifacts. `testdata/run_onscreen.sh` also uses fixed temporary paths. Replace stale built-in display guidance.
- For future quiet UI runs, resolve **Testing Display** first, require explicit in-bounds window placement, launch with `open -g -n`, verify all windows and run the standalone screen watchdog. Stop if placement fails. No activation or real input. Run one heavy process at a time. Repository `testdata/run_fullmode.sh` remains separately gated on explicit owner-away approval for that run.
- After runner fixes, run isolated import and state fixtures, standalone UI, attached persistence and migration, shared window and tab switcher, permissions and Peek, then perf and soak. Keep the same fixtures for baseline and candidate. Record regressions per action and screenshot state. Verify patch regeneration against a clean expansion before shipping.

## 7. Coverage ledger

The table groups matching headers and implementations under their stem. Counts include physical lines and generated data. The inventory distinguishes mechanical coverage from the cited manual findings above. Companion files use repository paths. Python files were parsed with AST and Bash scripts with Bash shebangs checked with `bash -n`. No scripts were executed.

### Expanded Xenon tree

| File stem | Extensions | Lines |
|---|---|---:|
| `BUILD` | .gn | 120 |
| `chromium/BUILD` | .gn | 189 |
| `chromium/xenon_anchor_hooks` | .h | 56 |
| `chromium/xenon_feature` | .cc, .h | 102 |
| `chromium/xenon_hooks` | .h | 44 |
| `chromium/xenon_peek_hooks` | .h | 51 |
| `chromium/xenon_permission_hooks` | .h | 32 |
| `chromium/xenon_prefs` | .cc, .h | 115 |
| `chromium/xn_bench` | .sh | 58 |
| `chromium/xn_bench_summary` | .py | 26 |
| `chromium/xn_browser_view_layout` | .h, .mm | 330 |
| `chromium/xn_chromium_autocomplete` | .h, .mm | 397 |
| `chromium/xn_chromium_browser_model` | .h, .mm | 3577 |
| `chromium/xn_chromium_find_bar` | .h, .mm | 445 |
| `chromium/xn_chromium_pathfinder` | .h, .mm | 494 |
| `chromium/xn_chromium_permission_prompt` | .mm | 745 |
| `chromium/xn_chromium_profiles` | .mm | 385 |
| `chromium/xn_chromium_services` | .h, .mm | 940 |
| `chromium/xn_chromium_shortcuts` | .h, .mm | 138 |
| `chromium/xn_chromium_window` | .h, .mm | 848 |
| `chromium/xn_helium_settings` | .h, .mm | 365 |
| `chromium/xn_link_peek` | .h, .mm | 1097 |
| `chromium/xn_profile_state` | .h, .mm | 1050 |
| `chromium/xn_selftest` | .h, .mm | 13400 |
| `chromium/xn_selftest_compat` | .inc | 216 |
| `chromium/xn_selftest_day` | .h, .inc | 1202 |
| `chromium/xn_selftest_gaps` | .inc | 213 |
| `chromium/xn_selftest_peek` | .inc | 313 |
| `chromium/xn_selftest_switcher` | .inc | 245 |
| `chromium/xn_shared_window` | .h, .mm | 910 |
| `chromium/xn_slow_server` | .py | 98 |
| `chromium/xn_space_registry` | .h, .mm | 522 |
| `chromium/xn_tab_media` | .h, .mm | 281 |
| `chromium/xn_test_hooks` | .h, .mm | 477 |
| `chromium/xn_window_host` | .h, .mm | 2332 |
| `gen_emoji_data` | .py | 53 |
| `gen_symbol_data` | .py | 72 |
| `standalone/Info` | .plist | 28 |
| `standalone/build` | .sh | 84 |
| `standalone/gallery/build` | .sh | 64 |
| `standalone/gallery/xn_gallery` | .mm | 1112 |
| `standalone/main` | .mm | 206 |
| `standalone/run_ui_tests` | .sh | 22 |
| `standalone/xn_mock_engine` | .h, .mm | 1632 |
| `standalone/xn_ui_tests` | .mm | 11827 |
| `standalone/xn_ui_tests_day` | .inc | 444 |
| `standalone/xn_ui_tests_gaps` | .inc | 450 |
| `testdata/make_fixtures` | .sh | 120 |
| `testdata/phase-f-local-state` | .json | 5 |
| `testdata/phase-f-state` | .json | 27 |
| `testdata/run_onscreen` | .sh | 18 |
| `testdata/run_selftests` | .sh | 142 |
| `testdata/xn_day_server` | .py | 76 |
| `testdata/xn_perf_report` | .py | 57 |
| `xenon` | .gni | 8 |
| `xn_browser_model` | .h, .mm | 862 |
| `xn_browser_window_controller` | .h, .mm | 4705 |
| `xn_command_bar` | .h, .mm | 1236 |
| `xn_commands` | .h, .mm | 716 |
| `xn_controls` | .h, .mm | 390 |
| `xn_dialogs` | .h, .mm | 3166 |
| `xn_emoji_data` | .inc | 1925 |
| `xn_find_bar_view` | .h, .mm | 324 |
| `xn_icon_picker` | .h, .mm | 627 |
| `xn_link_peek_view` | .h, .mm | 717 |
| `xn_mock_page_view` | .h, .mm | 295 |
| `xn_pathfinder` | .h, .mm | 1484 |
| `xn_pathfinder_popup` | .h, .mm | 412 |
| `xn_permission_prompt_view` | .h, .mm | 497 |
| `xn_settings_pane` | .h, .mm | 188 |
| `xn_settings_panes` | .h, .mm | 905 |
| `xn_settings_pathfinder_view` | .mm | 913 |
| `xn_settings_profiles` | .mm | 911 |
| `xn_settings_shortcuts` | .mm | 930 |
| `xn_settings_support` | .h | 136 |
| `xn_settings_window` | .h, .mm | 1114 |
| `xn_shell_state` | .h, .mm | 212 |
| `xn_shortcuts` | .h, .mm | 1731 |
| `xn_sidebar_view` | .h, .mm | 6212 |
| `xn_space_engine` | .h | 199 |
| `xn_space_generator` | .h, .mm | 974 |
| `xn_space_icon` | .h, .mm | 537 |
| `xn_space_pattern` | .h, .mm | 1667 |
| `xn_space_store` | .h, .mm | 235 |
| `xn_symbol_data` | .inc | 5003 |
| `xn_tab_switcher` | .h, .mm | 504 |
| `xn_theme` | .h, .mm | 530 |
| `xn_toolbar_bubble_view` | .h, .mm | 2044 |
| `xn_views` | .h, .mm | 2515 |
| `xn_welcome_view` | .h, .mm | 1276 |

### Companion files

| File stem | Extensions | Lines |
|---|---|---:|
| `devutils/sign_xenon` | .sh | 40 |
| `patches/xenon/xenon-bluetooth-deadlock` | .patch | 61 |
| `patches/xenon/xenon-branding` | .patch | 601 |
| `patches/xenon/xenon-chromium-hooks` | .patch | 1274 |
| `testdata/fullmode/scenarios` | .sh | 1512 |
| `testdata/fullmode/thresholds` | .env | 54 |
| `testdata/fullmode/xn_driver` | .swift | 910 |
| `testdata/run_fullmode` | .sh | 474 |
| `testdata/screen_watchdog` | .swift | 44 |
