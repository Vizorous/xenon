# Cost of the stock Helium chrome Xenon hides (2026-12-20)

Measurement only. Release app copied to the scratchpad, run with a throwaway
--user-data-dir, --use-mock-keychain, on Testing Display (window 3417,60 1800x900).
Source tree and out/Release untouched (a probe phase was drafted, not built; see Limits).

| Item | Result | Confidence |
|---|---|---|
| Stock views per Browser, 2 levels deep (existing `helium-ui` log) | ~36 views under BrowserView outside contents/infobar; all 0x0 or not drawn except one: TabStripControlButton drawn (28x34, in-window; the known STOCK-DRAWN fail) | high |
| Full-depth view / ui::Layer count | NOT measured (needs a rebuild; ui-devtools did not answer, `heap` cannot read PartitionAlloc) | n/a |
| Browser-process footprint, 1 Space, idle | 166-176 MB | high |
| Browser-process footprint, 3 Spaces (phase-f seed), idle | 304-340 MB | medium |
| Delta per extra Space/Browser | ~70-87 MB total (Browser, WebContents, NSWindow proxy, Xenon shell, tabs) | medium |
| Plausible stock-chrome share of that delta | ~2-8 MB per Browser (tree of a few hundred views, no layers for 0-size views, icon/image caches). Guess from object sizes, not measured | LOW |
| Idle CPU, 1 Space, 20 s sample | 0.01 s CPU / 20 s (~0.05%); main thread 16450/16454 samples in mach_msg | high |
| Idle CPU, 3 Spaces, 20 s sample | 0.02 s CPU / 20 s (~0.1%); main thread 15618/15630 idle | high |
| Stock frames in idle samples (ToolbarView, BookmarkBarView, TabStrip, LocationBar, ExtensionsToolbarContainer, views::, cc paint) | none in either sample; only the base timer/task wake-ups | high |
| Idle wakeups (top IDLEW) | ~159 in 5 s, all message-pump/timer, none attributable to stock views | medium |
| Tab open / Space switch CPU | NOT measured (needs in-process synthesized input; external input is forbidden) | n/a |
| Startup, Browser::Create (1 Space) | 53 ms total; Widget::Init + NSWindow 27 ms; BrowserView ctor ~9 ms; ToolbarView::Init ~4 ms; AddedToWidget ~4-7 ms; BrowserView::Layout 4-10 ms | medium (1 ms sampling, one run each) |
| Stock-chrome share of Browser::Create | ~15-25 ms (~30-45%) per Browser, ctor+Init+AddedToWidget+first layout. Includes some Xenon layout work in BrowserView::Layout | medium-low |

## Limits
- No cheap rebuild: cloning out/Release to a second out dir made siso rebuild all 82k steps (stopped at 3k, dir deleted). In-place rebuild is forbidden (owner runs it).
- Hence no full-depth counts, no per-class memory, no Layout/OnPaint call counters, no tab/switch CPU.
- Probe phase draft (full-depth walk, footprint + malloc per added Space, create ms, idle/tab/switch windows for `sample`) saved at
  /private/tmp/claude-501/s/679640240799/scratchpad/helium-cost-probe.mm.txt; it goes into xn_selftest.mm `RunHeliumCost` with a one-line dispatch. Not compiled.

## Recommendation
Idle CPU: nothing to gain, the stock views do no idle work (0.05-0.1% total, none theirs).
Memory: likely small, single-digit MB per Space (low confidence); the ~70-87 MB per Space is mostly page/WebContents/window, not stock chrome.
Startup: the one real gain, roughly 15-25 ms per Browser (about 100 ms for 5 Spaces at launch, and per New Space), unproven.
Not constructing the stock views is a deep Chromium change (BrowserView, toolbar_, tab_strip_region_view_, bookmark_bar_ and many cross-references) for a modest win. Worth doing only if startup/New Space latency matters; not for memory or CPU. Cheaper step first: fix the one drawn TabStripControlButton, and build the probe phase to confirm full-depth counts before deciding.
