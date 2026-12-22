# Xenon native performance and code reduction

Working tree compared with `86bf78a` in `git/xenon`. Includes the [earlier sidebar and folder pass](xenon-folder-performance-codex.md). Upstream Chromium and Helium sources, integration patches, approved image references and persisted schemas remain unchanged.

## Change in size

Counted physical lines in 101 tracked production source files. The count covers shared headers and implementations directly in `src/`, the non-test files in `src/chromium/` and the standalone mock engine. It excludes test drivers, generated catalogs, documentation, gallery, build artifacts and dependencies.

| Area | Before | After | Reduction |
| --- | ---: | ---: | ---: |
| Shared UI and models | 38,374 | 37,781 | 593 |
| Chromium adapter | 14,984 | 14,726 | 258 |
| Standalone mock | 1,393 | 1,395 | −2 |
| **Production** | **54,751** | **53,902** | **849** |

Production fell by 1.55%. Build and naming tools lost 60 lines. Tests, the standalone entry point, display watchdog and local fixtures grew by 236 lines. Across 56 tracked files, the net reduction was 673 lines. The two new review notes are excluded. The earlier folder work accounts for 238 of the 849 production lines.

## Changes since the folder pass

- **Settings and shortcuts.** Reuse parsed key combinations for dispatch, search and conflict checks. Parse imports before replacing bindings. Reject invalid version objects and malformed keys without losing saved shortcuts. Avoid duplicate pane reloads. Keep identically named search providers selectable by keyword. Discard a folder choice or delayed sheet action after the profile changes.
- **Command bar and navigation.** Stop collecting matches when the available rows are filled, refresh only the two affected rows on selection changes and keep one destination URL per Chromium match. Share checks for the current find helper. Treat a favorite as outside the row list for previous and next tab commands.
- **Downloads and extensions.** Filter the download manager's returned vector in place and partially sort the newest 20. Track completion badges per space. Apply the ring and badge together. Reuse extension buttons, avoiding a second icon copy on creation.
- **Routing and icons.** Normalize a URL once per Pathfinder rule scan. Translate wildcard expressions on cache misses and keep them distinct from raw regular expressions. Route unmatched links to Smart Check using an explicit flag. Rank icon hits using the first offset in the precomputed search text.
- **Window and view lifetime.** Share common-mode timers across 16 call sites while preserving their intervals. Invalidate orphaned repeating timers, guard stale sheet, rename and preset callbacks and share the outer shadow mask layout. Skip repeated settings file writes when broadcasting a change to multiple windows.
- **Media and permissions.** Bind each media watcher weakly to the current model instead of broadcasting across all spaces. Both permission prompt types rebind to the requesting tab's model and detach their old activation observer. Their distinct grant choices and tab-switch policies stay separate.
- **Closing tabs.** Resolve identities during multi-close to handle synchronous reorder. The main menu now follows Close Tabs Below and preserves pinned pages. Removed obsolete sidebar actions after checking that Manage Spaces already owned reordering on the baseline.
- **Preview cards.** Share opening and closing animation setup. Discard completion callbacks from canceled animations. The Chromium page and its loading glass use one rounded host. Promotion restores page opacity even before the first paint, clears unowned pointers and keeps the same WebContents. Removed redundant layout and tab-change tasks that reset the same widget owner.
- **Space windows.** Repeated reveals keep the compositor callback and deadline for the current page cover. Previously the old callback was invalidated while its waiter blocked a new one, leaving the cover up until the four-second timeout. Inset changes now invalidate member layouts without creating a temporary array of boxed pointers. Empty Spaces and pages awaiting their first frame still have distinct readiness rules.
- **Generated backgrounds.** Only accept completions for the requested pattern and backing scale. Reuse an image that already covers the host and skip obsolete resize work. Track cache cost incrementally and evict in least-recently-used order within the existing 192 MiB budget, retaining a single oversized image as before.
- **Menus.** Collect Chromium key equivalents in one traversal per menu opening. Index shortcut commands by action and host tag. Preserve editable overrides, native accelerators, reserved keys and numbered Space actions. Keep mock command effects separate from real browser dispatch.
- **Build tools and fixtures.** Share the standalone and gallery source list, flags, link and signing steps. Check header timestamps once per invocation and skip linking unchanged apps. Discover branding inputs in one tree walk and send translation fingerprints once per worker. Share handling of expected client disconnects across local fixture routes.

## Local measurements

Median of seven samples in microseconds per operation. A standalone driver linked the baseline and revised objects and used the same inputs for both. The search tests used warmed catalogs. No browser-wide FPS, memory or startup improvement is inferred.

| Operation | Before | After |
| --- | ---: | ---: |
| Shortcut search for “new tab” | 101.09 | 68.67 |
| Import default shortcut settings | 106.74 | 8.38 |
| Pathfinder, last match in 100 wildcard rules | 690.51 | 76.33 |
| Emoji search for “coffee”, 1,908 entries | 564.10 | 417.47 |
| Symbol search for “coffee”, 4,969 entries | 1,221.40 | 757.01 |

Ordered result lists matched across eight test queries on each icon catalog. Timing samples exclude browser rendering, I/O and cold catalog creation.

Five consecutive unchanged standalone builds took 0.26–0.27 seconds each before and 0.01 seconds each after, measured with `/usr/bin/time -p`. The revised script did no compile or link work. These figures do not measure a clean build.

## Verification

Standalone, gallery and Chromium development builds succeeded. Both standalone app signatures verified. All UI checks used quiet mode with a separate Codex capture process. No approved images or tolerances changed.

| Suite | Final result |
| --- | --- |
| Standalone | 2,225 assertions passed, including 14 Settings reference comparisons |
| Chromium | 1,517 assertions passed across 35 distinct phases |
| Combined | 3,742 assertions passed, zero failures in completed phases |

Counted only completed phases from the latest build. Earlier focused runs and reruns are excluded. The existing tab menu test omitted the folder commands. The space ordering test still referred to removed menu actions. The corrected test enters Manage Spaces, drives the Settings controls and checks saved order, active space and keyboard mapping. The browser phase named `full` is a quiet self-test. Real-input full mode was not run.

Completed Chromium phases covered persistence, shell migration, cross-window transfers, shared windows, preview cards, pinned tabs, favorites, archive, tab switching, media, customization, profiles, shortcuts, Pathfinder, Find, normal and embedded permission prompts, downloads, compatibility, navigation, the empty state, loading, Settings persistence across restarts, Space switching by shortcut and menu, and the browser integration scenario. Embedded permission tests used simulated hardware and OS decisions.

Compared all 150 same-name standalone images against the earlier folder checkpoint. In 148 of them, no pixel differed by more than 40 in any channel. The patterned background differed at 0.199% of pixels and the Customize window at 0.074%. These diagnostic comparisons did not change acceptance criteria. Two native alert captures returned empty on both attempts and used the view-render fallback. Their outer frames remain unverified.

The standalone test runner now lets main-queue callbacks run while a scenario spins the event loop. Before the fixes, reopening a preview ran both canceled completions, and both simulated display-scale transitions displayed the wrong bitmap. All three checks passed after the fixes. The Chromium repeated-reveal test failed on the preceding implementation and passed with the fix.

### Display watchdog interruption and recovery

On 21 December 2026 the watchdog stopped the first `spaces-1` attempt after reporting a window at (3457, 100). Testing Display (1) started the batch at (5277, 0) and had moved to (3357, 0) when checked after the stop. The reported window fits the updated virtual display. Its exact placement at detection could not be confirmed. The previous watchdog used the other monitors’ bounds from process startup.

The watchdog now refreshes active display bounds on each sample and stops the test if the selected display or window list becomes unavailable. The verification runner looked up the target position again before each launch. Both Space restart phases, loading and the browser integration phase finished under the rebuilt watchdog. Counts exclude the 13 partial checks in the interrupted attempt.

## Integration checks and limits

All six active Xenon patches passed `git apply --reverse --check` against the current local Chromium tree (63 file checks). This verifies that the patched contexts are present in this checkout. It does not establish compatibility with a future Chromium release. The naming tool comparison used a separate fixture tree, including ignored files, multiple worker batches and a late translation. The baseline and revised outputs, state and reports matched. Dry run, repeated translation processing and restoration from the generated backup also passed.

Review covered the Xenon-owned shared UI, Chromium adapter, mock implementation, build paths and integration patches. Upstream engines and generated catalogs were outside the refactor. No release packaging, real-input run or end-to-end performance comparison was performed.
