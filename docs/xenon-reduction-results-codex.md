# Xenon code reduction and verification

This implementation covers part of the [redesign plan](xenon-code-reduction-redesign-codex.md). The measured reduction is **1,771 production lines** against `cec8802`. That is 3.22% of the current baseline. The plan used an older 56,338-line snapshot. The 5,000-line reduction remains a design target.

## What changed

| Production source | Before | After | Removed, net |
| --- | ---: | ---: | ---: |
| Shared UI and model | 38,048 | 36,916 | 1,132 |
| Chromium integration | 15,305 | 14,914 | 391 |
| Standalone mock engine | 1,632 | 1,384 | 248 |
| Total | 54,985 | 53,214 | 1,771 |

Count the expanded files in [xenon-ui.patch](../patches/xenon/xenon-ui.patch) in both revisions. Include top-level and Chromium implementation files and headers plus the two standalone mock engine files. Exclude tests, gallery, scripts, build files and assets. Removing blank and full-line `//` comments from both counts leaves 44,704 and 43,070 lines, a reduction of 1,634. The patch itself shrank by 1,565 lines including tests and capture support.

| Area | Implementation and behavior to preserve |
| --- | --- |
| Tabs | `XNTabEngine` shares selection, movement, pinning, favorite placement and conversion policy, close-other selection, archive timing, profile creation defaults and event construction. `XNSpaceStore` owns recent selection, visit history and archive eligibility. Chromium commits pending archives on confirmed deletion and clears archive and empty-state intent together on cancellation. Closing normally after a declined archive must leave no archive entry. |
| Chromium | Window lookup shares one member scan. Folder, favorite and tab lookup share one typed search. Unloaded favorites retain their previous icon until the home icon arrives. Content updates resolve changed pages directly. Structural changes retain a rebuild path. The 24-insert test counted 120 tab refreshes, 75 incremental updates and one full rebuild. Its estimate of about 300 refreshes assumes rebuilding on every insert. No wall-clock speedup was measured. |
| Sidebar and host | Live and swipe pages share layout. The sidebar uses tab identity directly and skips structural diff work on selection. Slide completion follows the destination Space ID through reorder and drops a deleted destination. Standalone and attached windows share event routing. Peek and fullscreen share one timer. The old deferred peek dismissal was never scheduled. Synthetic pointer events no longer consult physical mouse buttons. The docking test now waits for the actual position in both directions. |
| Settings | Space rows group controls by stable identity. Shortcuts builds cells on demand and reuses them. Links resolves current table views after reattachment. Profile creation uses the returned Space. Late profile settings callbacks check identity and generation. Profiles, Links and Shortcuts share table setup. JSON import and export share native file selection. |
| Controls and appearance | Shared stack and menu builders, shortcut lookups, pattern selection, gradient and color calculations replace duplicated paths. Toolbar buttons retain identity across extension changes. Adjustable toolbar edges reuse the same constraints as the sidebar. Pathfinder and permission popups share positioning constraints. A Find bar transition counter prevents a stale fade from hiding a reopened field. |

## Recent-tab lookup

Time per read of `XNSpaceStore.recentTabs` in microseconds. Each sample used a fresh autorelease pool per read, checked result size and last item, and ran `max(25, 100000 / tabCount)` iterations. Values are the median of seven samples. Both builds also returned the expected ordering before and after a middle tab was removed. This local benchmark linked the standalone objects from each build and ran without a window.

| Open tabs | Original | Revised |
| ---: | ---: | ---: |
| 10 | 0.376 | 0.384 |
| 100 | 3.471 | 1.961 |
| 500 | 45.906 | 9.126 |
| 1,000 | 141.500 | 18.227 |
| 2,000 | 515.982 | 41.615 |

The old loop searched the live arrays for each recent tab. The new loop builds a live set once, then filters the ordered list. It uses temporary memory proportional to the number of open tabs. Timings at ten tabs were similar. These numbers measure lookup only. Browser startup, frame latency and total memory remain unmeasured.

## Evidence

Standalone, gallery and Chromium built. With `enable_xenon_ui=false`, the three hook targets built with only the build flag as a dependency. The flag was zero. A complete disabled Chromium build and an interactive gallery run remain unverified.

**Standalone passed all 2,100 assertions.** This included the interrupted Find animation, peek exit, docking and 14 Settings comparisons against the repository's approved references. Every Settings comparison reported 0.00% of pixels outside the tolerance. There were 142 PNGs. Both native new-Space alerts used the suite's content-view fallback when a window image was unavailable. The native alert frames remain visually unverified.

**Chromium passed all 1,065 assertions in 19 phases.** The final run produced the empty-state image that had been missing from an earlier run. The capture helper reported no empty results. All 19 display watchdogs completed without a violation. These tests covered Xenon and the browser features it integrates with. They do not cover the entire upstream Chromium tree.

| Chromium test phases | Passed |
| --- | ---: |
| `profiles`, `shortcuts`, `settings`, `pathfinder` | 176 |
| `find`, `permissions` | 57 |
| `shared-slide`, `shared-close` | 59 |
| `favorites`, `downloads`, `customize`, `tab-switcher`, `archive` | 121 |
| `persist-1`, `persist-2` | 157 |
| `helium-compat`, `empty`, `tabs-extra` | 73 |
| `full` | 422 |

The first full standalone run reproduced all 14 failures seen on the unmodified baseline. Twelve were stale Settings dimensions after all panes switched to the Profiles height. With owner approval, the twelve references now come directly from the original build. The two Privacy references, comparison mask and tolerance are unchanged. The Pathfinder tint test now checks the intended darkening and alpha. The popup now restores its shadow when attached to a window.

Quiet tests used Testing Display (1) and the screen watchdog. The external runner used a private `XN_TEST_CAPTURE_DIR` and `testdata/capture_test_windows.mm` to restrict stills to the test executable's own windows on that display. The glass check included only the browser and its synthetic backdrop. The helper handles stills only. ScreenCaptureKit frame recording and real-input mode were excluded. Future runs must start the helper and pass its directory to use this mode.

The patch applied in an empty directory. All 142 resulting files matched the expanded sources byte for byte at build verification. A second clean application matched that saved snapshot. `git diff --check` passed.

**Concurrent work.** Seven expanded sources changed after the verified build, including folder support in the two browser model files, the two sidebar files, the Space engine header and both provider implementations. Those edits are outside the tested patch. Preserve them before reapplying any patch, then reconcile their changes and rerun the affected suites. The measurements above describe the tested patch.

## Remaining redesign work

1. Compare the providers on duplicate URLs, multi-window ownership, persistence and unload decisions before moving more page operations into shared code.
2. Consolidate host switching and previews where cancellation and teardown agree. Keep independent input decisions for permission requests, Peek and command entry.
3. Evaluate the remaining Settings and command definitions for shared construction. Preserve filtered ordering, managed preferences and focus across edits.
4. Measure frame delivery, allocation cost and memory on representative browser sessions before claiming a browser-wide performance gain.
