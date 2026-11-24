# Xenon: virtualized sidebar tab list (NSTableView)

A self-contained brief for a fresh session or agent. Goal: make the Xenon sidebar scale to hundreds of
tabs, close to stock Helium, without changing how it looks or behaves.

## How to run this
In a new Claude Code session in this repo, say:

> Implement docs/xenon-sidebar-table.md using the `xenon-worker` agent.

Use Sonnet to save cost, or Opus for more safety. This is a big refactor of the most-tested file.

The `xenon-worker` agent (`.claude/agents/xenon-worker.md`) already has the standing rules: code locations, quilt
setup, the build command (with `DEVELOPER_DIR`), testing without taking over the Mac, and how to commit. Read it first.

## Background
- Xenon: a native AppKit / Liquid Glass browser UI. Code: `build/src/chrome/browser/ui/cocoa/xenon/`. Read its `README.md`
  and `BENCHMARKS.md`. It ships as quilt patches `patches/xenon/xenon-ui.patch` (Xenon files) and
  `patches/xenon/xenon-chromium-hooks.patch` (tiny Chromium hooks). This work should touch only `xenon-ui.patch`.
- Sidebar: `xn_sidebar_view.{h,mm}` (~3.3k lines). The tab list is built from `NSStackView`s: `_pinnedStack` and
  `_tabStack` inside a scroll view, with one swipe page per space (`_pageStack`, built by `xn_buildPageForSpace`). Every tab
  has a live `XNSidebarTabRow`. `reload` diffs by tab identity, but still keeps every row alive and laid out.

## Problem (from BENCHMARKS.md, Xenon vs stock Helium, M-series, 200 tabs)
| Metric | Xenon | Stock |
|---|---|---|
| Add 200 tabs (total) | ~18.2 s (91 ms/tab) | ~6.3 s (31 ms/tab) |
| Window relayout | 39.5 ms | 14.4 ms |
| Sidebar scroll frame | 28.7 ms (~35 fps) | n/a |
| Browser RSS | 1119 MB | 808 MB |

Cause: one view (with layers, glass and labels) per tab, laid out every pass.

## Design
1. **One `NSTableView` per space page** (view-based, single column, no header, clear background, no grid or
   selection highlight; Xenon draws its own glass selection). It replaces `_pinnedStack` + separator + "+ New Tab" +
   `_tabStack`. All of these become rows of the same table, so pinned and unpinned scroll together (Arc semantics, as now):
   - row kinds: `pinnedTab`, `pinnedHeader` (optional), `separator`, `newTab`, `tab`, plus a collapsed-pinned placeholder
     when needed
   - `heightOfRow`: tab 34 pt, intercell spacing 4 pt (matches `kTabRowHeight` / `kTabRowGap`); separator and New Tab use
     their current sizes
   - rows reuse `XNSidebarTabRow` through `makeViewWithIdentifier:` + `prepareForReuse`. Its look stays the same: glass
     highlight, `XNFadingLabel` title, press effect, close X, loading spinner, unloaded/lazy rows
2. **Change only what changed.** Keep a row-identity snapshot. On model change, compute
   inserts, removes and moves, and apply them with `beginUpdates` / `insertRowsAtIndexes` / `removeRowsAtIndexes` /
   `moveRowAtIndex` / `endUpdates`. Use `reloadDataForRowIndexes` only for content changes (title, favicon, loading,
   active). Selection or active changes must NOT reload the table; just toggle `active` on visible rows. Keep the
   existing glass fade-in/out on selection.
3. **What stays outside the table:** traffic lights, toggle, favorites tiles or empty drop box, space header (keep
   it above the table, as now), footer.
4. **Pinned collapse:** the header animates the pinned rows away with an insert/remove animation, keeping
   the active pinned row visible when collapsed (as now).
5. **Drag (keep the custom implementation).** Lift, glass copy, ghost at 30%, insertion line with two balls,
   hide the line on a no-op target, auto-scroll, edge glow, then switch space after 0.5 s, cross-space drop, drop into
   favorites. Port it to read row rects from the table (`rectOfRow:`, `rowAtPoint:`), and auto-scroll via the table's
   clip view. Don't switch to NSTableView's built-in drag and drop; it can't do this look.
6. **Space swipe:** the neighbour page is a second table for that space. Match row widths and insets
   (a past bug: the neighbour page used 20 pt too-wide rows).
7. **Hover after scroll:** keep `refreshHoverInViewTree` behaviour. With reuse, a recycled row must start
   unhovered and unpressed.
8. **Context menus, middle-click close, close X:** must resolve the tab by row, through the model, at
   click time. Never capture a stale index.
9. **Favicons:** keep the existing caches. Never decode synchronously in `viewForRow`.

## Acceptance criteria
- **Look:** standalone and Helium look identical to before. Compare light/dark sidebar snapshots before vs after
  with Read.
- **Tests:** all existing tests pass after porting (standalone `standalone/run_ui_tests.sh`, currently 458; the Helium
  `--xenon-selftest` phases, currently 159 + phases). Update tests that poke `_tabStack`/`arrangedSubviews` to use
  the table, and keep their intent.
- **New tests:**
  - only visible rows exist (≤ ~visible+overscan views for 200 tabs)
  - inserts/removes/moves don't recreate unaffected row views
  - selection change doesn't reload rows
  - a reused row is clean (not hovered, pressed or glassed when not active)
  - drag across a scrolled table lands at the right index
- **Performance:** re-run `xn_bench.sh` (see BENCHMARKS.md for method). Targets at 200 tabs:
  - add all: ≤ 8 s
  - window relayout: ≤ 18 ms
  - scroll frame: ≤ 8 ms
  - RSS: noticeably closer to stock
  Update BENCHMARKS.md with before/after numbers.
- **Patches and commits:** only `patches/xenon/xenon-ui.patch` changes. Commit with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Suggested order
1. Snapshot the current sidebar (light/dark, standalone and Helium) and record the baseline benchmark.
2. Add the table and data source behind a temporary internal switch. Port rendering of pinned, separator, New Tab
   and tabs.
3. Port reload, then diffing, selection, collapse, hover and menus.
4. Port drag, then swipe pages.
5. Remove the stack-based list. Fix tests, then run the benchmarks and compare snapshots.
6. Update README.md (sidebar section) and BENCHMARKS.md, then commit.

## Rules reminder
- **Don't take over the Mac:** no real input, cursor moves or focus stealing.
- **Background only:** Helium test runs go in the background with `/tmp` profiles and `--use-mock-keychain`.
- **Leave the user's apps alone:** don't touch `/Applications/Xenon.app` or the user's dev profile
  `com.vizorous.xenon.dev`. You may relaunch the dev instance at the end with `open -g`.
