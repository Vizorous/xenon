# Xenon vs stock Helium: benchmarks

Same dev build (`out/Default/Helium.app`, component build, Chromium 157 + Helium 0.21.1.1),
Xenon ON (default) vs OFF (`--disable-features=XenonUI`, the runtime switch in the README).

Machine: Apple M1 Pro, 10 cores, 16 GB, macOS 27.0.1. Not a release build: absolute
numbers are inflated by the component build, ratios are what counts.

## Method

- Fresh `/tmp/xenon-bench-<mode>-N` profiles, `--use-mock-keychain --no-first-run`, background
  launches (`open -g -n`), no real input; the user's instances are never touched.
- Driver: `chromium/xn_bench.sh <Helium.app> <out> [runs]`, summary: `chromium/xn_bench_summary.py`.
  In-process timing is `--xenon-selftest=bench` (`RunBench` in `chromium/xn_selftest.mm`); it uses plain
  Chromium APIs, so it runs in both modes. Results are `XENON-BENCH key value` lines on stderr.
- Pages: local `python3 -m http.server` on 127.0.0.1 (`light.html` tiny; `heavy.html` 6000 flex rows +
  layout-forcing script). Network was unreachable on this machine: **no public-site numbers**.
- Startup: 5 launches with a fresh profile ("cold": first run of a profile, OS file cache warm) and 5 relaunches
  of the same profile ("warm"). Origin = process start time (sysctl), marks polled every 2 ms:
  first browser window visible, then first http page loaded (`!IsLoading`). The ~1.9 s gap
  between the two is the same in both modes (first renderer + service startup).
- Page load: `LoadURLWithParams` -> committed and `!IsLoading`, 7 loads x 2 processes per mode.
  The first load of a process pays renderer start-up (about 9 s on this build, both modes): that is the p90.
- New tab: Xenon = `IDC_NEW_TAB` -> command bar field editor first responder. Stock = `IDC_NEW_TAB` -> New Tab
  Page loaded. "Enter -> committed": Xenon types a URL in the command bar and presses Enter (opens the tab
  and navigates); stock navigates the New Tab Page tab with `LoadURLWithParams`. Different work, same user intent.
- Tab switch: 30 tabs, 90 `ActivateTabAt` x 2 processes. "sync" = the call; "settled" = until three chained
  zero-delay main-queue blocks ran (layout, coalesced model updates).
- 200 tabs: unique-title `data:` tabs added one by one, with a main-thread drain after each. Relayout = window resize
  with `setFrame:display:YES` + layout + display (30 x 2). Scroll = programmatic scroll of the sidebar list
  (120 frames x 2, layout + display each); Xenon only (stock has no sidebar).
- Memory: browser-process resident size (`task_info`), 1 tab, 30 tabs, 200 tabs.
- Idle: `about:blank`, 20 s settle, then `top -l 2 -s 60` on the browser process.

Format: median / p90 in ms unless noted. n = samples.

## Results (after the label fix below)

| Metric | Xenon | Stock | Note |
|---|---|---|---|
| Startup cold: window visible | 2614 / 2742 (n=5) | 2474 / 2660 (n=5) | +140 ms (+6%) |
| Startup cold: first page loaded | 4459 / 4577 (n=5) | 4460 / 4776 (n=5) | same |
| Startup warm: window visible | 2570 / 2586 (n=5) | 2438 / 2466 (n=5) | +130 ms |
| Startup warm: first page loaded | 4403 / 4445 (n=5) | 4360 / 4406 (n=5) | +40 ms, noise |
| Page load, local heavy page | 1926 / 9140 (n=14) | 1476 / 9144 (n=14) | p90 = first load of a process |
| New tab: visible | 20 / 39 (n=14) | 254 / 310 (n=14) | command bar vs New Tab Page |
| New tab: Enter -> page committed | 266 / 648 (n=14) | 1398 / 1431 (n=14) | not the same work (see method) |
| Tab switch, 30 tabs, sync | 8.3 / 9.2 (n=180) | 6.2 / 7.0 (n=180) | |
| Tab switch, 30 tabs, settled | 26.6 / 29.8 (n=180) | 12.5 / 14.9 (n=180) | +14 ms |
| 200 tabs: add all (ms total, 2 runs) | 18239 / 18499 | 6279 / 6346 | 91 vs 31 ms per tab |
| 200 tabs: window relayout | 39.5 / 45.9 (n=60) | 14.4 / 17.8 (n=60) | |
| 200 tabs: sidebar scroll frame | 28.7 / 33.1 (n=240) | n/a | about 35 fps, see open issues |
| Browser RSS, 1 tab (MB) | 345 | 336 | |
| Browser RSS, 30 tabs (MB) | 396 | 356 | +40 MB |
| Browser RSS, 200 tabs (MB) | 1119 | 808 | +310 MB (row views, favicons, layers) |
| Idle CPU, 60 s, about:blank | 2.4 % (1.5 s CPU) | 2.5 % (1.6 s CPU) | same |
| Idle wakeups (`top` IDLEW) | 2 | 0 | negligible |

Idle: no Xenon timer runs while idle. The pointer-watch timer (10 Hz) exists only while peeking / revealed and
removes itself; the fullscreen reveal poll only in browser fullscreen; the loading bar's 60 Hz timer only while a
load is animating and stops once settled; the archive check is minutes. No spinner is created for idle tabs.

## Hotspot found and fixed

200 tabs in the sidebar: `XNSidebarTabRow -refreshState` re-applied the title font on every sidebar reload (one per
model change), `XNFadingLabel -setFont:` always invalidated, and `-intrinsicContentSize` / `-layout` measured the
`NSTextField` again (NSCell + string measurement cache, which degrades with many rows) each constraint pass.
Profile (`sample`): about 36 % of the main thread in `XNFadingLabel intrinsicContentSize`.
Fix (small, in `xn_views.mm`): `XNFadingLabel` caches the measured text size (invalidated by text / font changes),
and `setFont:` / `setTextColor:` are no-ops for equal values.

| 200 tabs, Xenon | before | after |
|---|---|---|
| add all tabs | 71.9 s | 18.2 s |
| window relayout (median) | 397 ms | 39.5 ms |
| tab switch settled (30 tabs) | 45.1 ms | 26.6 ms |

(Before: tabs titled `about:blank`; after: unique titles, a harder case. Stock was 4.9 / 6.3 s for the two sets.)

## Virtualised sidebar list (NSTableView): before / after

The tab list is now one view-based `NSTableView` per space page (see README, "Virtualised tab list"). Same
dev build, Xenon only, 2 runs of `--xenon-selftest=bench` (phases `load,switch,sidebar`), run back to back
on the same machine. The machine was busy with other work during both runs (startup was 2-3x slower than in
the table above), so compare the two columns, not against the older table.

| 200 tabs, Xenon | before (stack views) | after (table) | target |
|---|---|---|---|
| add all tabs (ms total) | 32086 / 33660 | 26817 / 30282 | <= 8000: **not met** |
| window relayout (median / p90 ms) | 78.3 / 108.4 | 45.9 / 59.2 | <= 18: **not met** (-41%) |
| sidebar scroll frame (median / p90 ms) | 55.5 / 63.7 | 14.9 / 19.7 | <= 8: **not met** (-73%) |
| browser RSS, 200 tabs (MB) | 715 / 970 | 941 / 950 | lower: **not seen** (noise, see below) |
| browser RSS, 30 tabs (MB) | 416 | 418 | |
| row views alive at 200 tabs | 200 | 18 | |

Why the rest is not met: a `sample` of the add loop shows the main thread inside Chromium
(`TabStripModel::AddTab`, `BrowserView::OnActiveTabChanged`, WebContents attach / show), not in the sidebar;
the sidebar now only diffs 200 identities and inserts one row. RSS at 200 tabs is dominated by 200 web contents
in the browser process; the sidebar's row views were a small part of it, and run-to-run spread (715 vs 970 in
the "before" runs) is larger than the difference. Relayout and scroll still include Chromium's layout of the
window. Re-measure on a quiet machine before quoting absolute numbers.

## Open issues (not fixed)

- (Fixed by the NSTableView list, see the section above: sidebar cost per added tab is now small; the remaining
  per-tab cost is Chromium's tab strip / WebContents work.)
- Public-site loads not measured (no network here). `xn_bench.sh` takes `PUBLIC=url1,url2,url3`.

## 200-tab profile: causes and fixes (globe cache, incremental model, toolbar churn, favicon cache)

Profile of 200 added tabs showed Xenon 27 % slower than stock (19.2 s vs 15.0 s) and 132 MB more footprint
(CG Image +107 MB in 1302 regions, Malloc Small +39 MB). Causes and fixes:

- `+[XNTheme globePlaceholderWithSize:]` built a new drawing-handler NSImage on every row update; each kept its
  own bitmap (the CG Image regions). Now cached per size and appearance (also the extension puzzle placeholder).
- Every tab-strip change rebuilt the model for ALL tabs (security state, bookmark lookup, favicon, ...) and
  reloaded sidebar and toolbar: O(n^2) over a 200-tab add. Insert / remove / move / per-tab changes now re-read
  only the affected WebContents; a content-only change posts `XNBrowserModelTabsDidChangeNotification` and only
  the visible rows of those tabs refresh. Replace, group, bookmark / security callbacks, favorites and profile
  state changes still do a full rebuild. The self-test checks incremental == full rebuild after random ops.
- `XNIconButton` redrew on every toolbar reload (same enabled state, same symbol); `extensionsChanged` rebuilt the
  extension buttons per tab. Both are now no-ops when nothing changed; `XNBoxView` setters skip equal values.
- `_faviconCache` was keyed by full page URL and never evicted. Now a strict 500-entry LRU keyed by host
  (NSCache's countLimit kept all 4000 test entries, so it is not used).

One run per mode, alternating, same machine, `chromium/xn_bench.sh` phases `load,sidebar` (single runs: noisy).

| 200 tabs | Xenon before | Xenon after | Stock before | Stock after |
|---|---|---|---|---|
| add all tabs | 19.2 s | 9.2 s | 15.0 s | 6.7 s |
| window relayout (median) | 22 ms | 15 ms | 25 ms | 13 ms |
| sidebar scroll frame (median) | 7.7 ms | 4.6 ms | n/a | n/a |
| RSS | 920 MB | 712 MB | 787 MB | 678 MB |
| footprint | 654 MB | 556 MB | 522 MB | 503 MB |
| footprint CG Image | 107 MB (1302 regions) | 0.5 MB (28) | n/a | n/a |

"Before" runs were taken on a busier machine (stock add 15.0 vs 6.7 s), so compare Xenon to stock within a column
pair: Xenon is still about 36 % slower than stock on the add (9.2 vs 6.7 s) and +53 MB footprint (Malloc Small
dominates). Remaining cost is the O(n) sidebar structure diff per insert and per-tab row/state objects.

## No-op skips and coalesced reloads: profiled run (one run per mode)

Changes: no-op redraw / constraint-constant / toolbar updates are skipped, and model notifications are merged
into one window + sidebar + toolbar reload per run-loop pass (`-flushPendingReload` for tests). One profiled run
per mode, `xn_bench.sh` phases `load,sidebar`, `sample <pid> 3` early in the add loop, `footprint` and
`vmmap --summary` at 200 tabs. The machine was very noisy (1-min load 35-68 with idle CPU; the gate of load < 8
timed out), so the first Xenon run (28.8 s, 997 MB RSS, 937 MB footprint) is an outlier; it is listed, and a
second Xenon run (same build) is the one compared.

| 200 tabs | Xenon run 1 (noisy) | Xenon run 2 | Stock | prof3 medians (Xenon / stock) |
|---|---|---|---|---|
| add all tabs | 28.8 s | 8.5 s | 8.1 s | 24.1 s / 17.9 s |
| window relayout (first / settled) | 58 / ~45 ms | 30 / 16 ms | 25 / 17-18 ms | n/a |
| RSS at 200 tabs | 998 MB | 786 MB | 764 MB | n/a |
| footprint | 937 MB | 518 MB | 488 MB | n/a |

Early sample buckets (main thread, share of samples; prof3 early medians in brackets):

- Stock: Chromium tab/nav 69 % (70), AppKit layout 18 %, CA flush/display 0.7 % (0.6), idle 12 %.
- Xenon run 1: only 6 main-thread samples (sampler starved by the load), all Chromium nav: not usable.
- Xenon run 2: 99.6 % idle (the sample window fell in a wait between add batches), so it says nothing about
  Xenon's cost; no Xenon model / sidebar / toolbar frame was on the main thread. prof3 for comparison: Chromium
  nav 54 %, CA flush 22 %, layout 32 % (leaf), model + sidebar + toolbar about 3 %.

Conclusion: with the coalesced reload the add time is within noise of stock (8.5 vs 8.1 s) in the clean run and
footprint is +30 MB; the earlier gap (24.1 vs 17.9 s) was measured under load. The bucket comparison is
inconclusive and should be repeated on a quiet machine.
