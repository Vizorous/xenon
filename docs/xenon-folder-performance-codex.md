# Xenon sidebar and folder performance

Compared with `86bf78a` in `git/xenon` on 2026-12-21. This pass changes Xenon's native UI, the Chromium adapter and the standalone model. Helium, Chromium patches, the saved profile format and approved images are unchanged.

## What changed

- Build the visible pinned rows and their indentation together. Index child folders and tabs once per traversal. A separate menu mode includes collapsed descendants. Spaces without folders skip the index.
- Use one folder type for profile storage and the UI. Ignore duplicate folder IDs on load. Reject stale destinations and moves into descendants, including beyond 64 levels. Dropping a folder before itself preserves its position.
- Move a group of tabs in one model update. Preserve visual order, active selection and favorites. Resolve menu commands against the clicked tab at execution time, so a reorder or close cannot redirect an action to its old row.
- Reuse the current display order to collect a selection. Compute sidebar row moves with integer indices and keep the minimum number of moves. Share drag cleanup, menu construction, media actions and Customize slider layout.
- Coalesce repeated Chromium notifications of the same kind. Skip rebuilding the reverse lookup when the backing tab strip is already ordered.

## Line counts

Counted physical lines in 101 tracked production headers and implementation files under `src/`, `src/chromium/` and the standalone mock engine. Excludes tests, gallery, documentation, build output and upstream code.

| Area | Before | After | Reduction |
| --- | ---: | ---: | ---: |
| Shared UI and model | 38,374 | 38,173 | 201 |
| Chromium integration | 14,984 | 14,944 | 40 |
| Standalone mock | 1,393 | 1,396 | −3 |
| **Total** | **54,751** | **54,513** | **238** |

Test code grew by 48 lines. Net reduction across the 14 changed files in `src/` was 190 lines.

## Isolated timings

Median of seven samples per case, in microseconds per operation. These are synthetic local measurements. They exclude rendering, startup and navigation. No browser-wide speedup was measured.

| Operation | Input | Before (µs) | After (µs) |
| --- | --- | ---: | ---: |
| Pinned rows and depths | 0 folders, 10 tabs | 1.052 | 0.345 |
| | 10 folders, 20 tabs | 26.825 | 3.409 |
| | 50 folders, 100 tabs | 1,234.389 | 15.880 |
| | 100 folders, 200 tabs | 8,638.188 | 31.833 |
| | 200 folders, 400 tabs | 62,995.855 | 68.271 |
| Selected tabs in visual order | 5 of 10 rows | 0.208 | 0.192 |
| | 50 of 100 rows | 10.416 | 1.400 |
| | 250 of 500 rows | 279.797 | 5.461 |
| | 500 of 1,000 rows | 940.878 | 9.825 |

The folder driver used the standalone model with three children per parent and two pins per folder. It compared listing rows and querying each depth against building both together. The selection driver compared sorting by repeated identity lookups with scanning rows against an existing membership set. Both used prebuilt inputs.

## Verification

- Standalone, gallery and Chromium builds succeeded. UI runs used quiet mode on Testing Display, with captures handled outside Xenon.
- Standalone passed 2,206 assertions and all 14 Settings image comparisons. Two native alert captures returned empty. Those checks used the view render, which excludes native window framing.
- Chromium passed 1,304 assertions across 25 phases, counting each phase's final run once. Incremental updates matched full rebuilds at 32 checkpoints. All display watchdogs finished without a violation. Real-input full mode was outside this run.
- The first run exposed an outdated tab-menu assertion. The baseline already offered Add to Folder and New Folder with Tab. The test now requires both in their original order. All 26 tab checks passed after rebuilding.
- Empty captures caused 15 pixel failures and a missing Find snapshot. With a fresh Codex capture helper, Find and the 422-check browser phase passed. All 29 browser snapshots were saved. The cause of the earlier empty captures remains unknown.
- The long drag and Customize sequence exposed a docking timing failure on the untouched baseline. The test now waits up to three seconds for the actual layout and checks docking and click-through behavior. All 559 focused assertions passed. No visual tolerance changed.
- Compared 13 before and after captures in matching test order. All eight folder and multiselection images had zero pixels exceeding a 40-level channel difference. The largest fraction above that threshold in the other five images was 0.18% on the Customize background.
- An independent longest-increasing-subsequence check verified correct order and minimum moves for all 409,114 permutations of zero through nine rows, including removed positions.
