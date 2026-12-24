# Xenon optimization and verification · 23 December 2026

Initial revision `658a4ea`. Local audit in `~/git/xenon`. This log separates automated coverage, targeted code review and executed scenarios. A scan alone cannot establish UI parity or eliminate every bug.

## Scope and method

The baseline at `658a4ea` had 201 tracked source, integration, build and test files (116,838 lines). The breakdown was 45,208 native UI and resource lines, 19,528 Chromium integration lines, 2,827 standalone lines, 37,963 test and benchmark lines, 6,928 generated data lines, 2,409 patch lines and 1,975 tool and build lines. The final scan also includes 21 files from the two independent labs (6,686 lines). Total scope including labs was 123,524 lines before and 123,589 after. Counts include comments. The pass added 65 lines net, including regression tests and defensive checks. Vendor Chromium and Helium are outside this line count. The review includes Xenon's changes to them.

1. Record file digests and scan loops, searches, bounds, asynchronous callbacks, I/O and layout. Syntax-check Python and shell tools. Inspect flagged paths, state transitions and touched Chromium hooks. Run Clang static analysis on native Objective-C++.
2. Measure the existing component app on Testing Display, isolate regressions and add targeted assertions. Use temporary profiles and the display watchdog. Never change performance thresholds or golden images to force a pass.
3. Validate native and Chromium behavior, build incrementally in the two fixed trees, sign a staged local app, package and verify a disk image. No distribution or publishing.

Local evidence is under `build/opt-23/`. The final inventory and review candidates are `final-review.tsv` and `final-hot`. Scanning covers all 222 files. Manual review focused on high-risk paths and changes. The labs were scanned only and are outside the app build. Records of the pre-change run are under `before/`. Test runners use a separate profile and report directory for each run.

## Changes

- Profile startup parsed the same JSON twice, once to validate and again on the UI thread. Transfer the parsed dictionary from the file sequence. Preserve corrupt-file backup ordering. Skip records from other Spaces before decoding favicons and stop at capacity. Block adding favorites until profile restore has established the number of free slots. Welcome uses its existing retry when app picks are waiting on this step. This avoids dropping a saved favorite if a user tries to add one early to a grid that was already full. Merge stored tabs and live tabs without two intermediate arrays.
- Share ID tracking across favorites and tabs. Duplicates could create two favorites with one identity. Recover cyclic and broken parent links during restore so the sidebar can reach the branch. Test with a malformed, syntactically valid state alongside migrations in `persist-2`.
- For folder deletion, use the existing preorder traversal including collapsed descendants. Count membership once and move direct children by identifier. This bounds the work by folders plus tabs instead of repeatedly searching every ancestor. Exercise nested collapsed folders in the standalone tests.
- Permission button setup reuses the existing button list. This removes a redundant allocation and a potential nil element flagged by the analyzer. The warning alone does not demonstrate a user-visible crash.
- Both build trees use `out/Default`. Fix quiet tests, full-mode classification and report generation to use the same Release detection. Keep existing thresholds and legacy paths. Read the performance log once.

## Baseline

The first quiet component run had 15 passing checks and one failure. Startup to visible window took 6,220.5 ms against 3,500 ms. Median tab commit took 1,227.7 ms, command bar rendered in 18.3 ms, Space frame p95 was 9.1 ms, and browser RSS with one Space was 503 MB. First-launch effects may have contributed. Repeat before attributing differences to a change.

## Additional findings and coverage

- Checked the 12 active patches against both live Chromium trees. Of 78 touched paths, 65 were identical and the other 13 contained release-specific domain substitutions. Reverse application checks succeeded for 11 patches. The branding patch has changed context because the subsequent name pass also changes adjacent messages. All 64 nonempty added lines were present in both trees. No Chromium file needs a manual transplant for this pass.
- Clang analyzed 45 native and standalone translation units. Reviewed ownership reports on the pattern generator. The helpers return Create-rule images, so the callers already balance them. Add ownership annotations to describe the actual behavior. Keep permission button targets and guard the Welcome style callback.
- Welcome only updates reveal transforms on visible or newly transitioning pages. Recompute the page order on Continue after a failed second import. Exercise a successful Chrome import followed by an empty Zen retry. Direct Start fresh and successful sidebar paths remain covered.
- Zen import now uses the destination Space's folder map when a saved workspace is missing. Do not allocate an ancestor chain for ungrouped tabs. Reuse already materialized ancestors. Synthetic reader tests passed for Arc, Chrome, Zen, Firefox, Dia, Safari, search engines and cookies.
- The app declares macOS 13 as its minimum. Use the accent color when the newer caret API is unavailable and a direct glyph replacement before symbol transitions. Keep the macOS 14 transition and macOS 15 Magic Replace. The Welcome glass path already exits before display link creation below macOS 26. Older OS paths require separate runtime testing.
- Cache the resolved immutable sRGB palette on the stored Space, invalidate on color changes, compare the actual colors in the model fingerprint, and avoid allocating descriptions and joined strings on every update. Restore saved item IDs directly without generating throwaway UUIDs. Add a palette reuse check to the persistence test.
- Remove unused image-compositing helpers and a recursive diagnostic block's self-retain in the Chromium test. The native new-tab assertion now measures its count before opening the tab. Clean up dead assignments without removing event dispatch. Static analyzer reports on test fixtures are tracked separately from shipping code.

## Verification trail

- Initial Default build completed in 44 steps, 25.39 seconds. This preceded the final palette and compatibility edits.
- The standalone runner uses a private copy of the approved references. The Codex helper restricts image requests to test-owned window IDs inside Testing Display. A separate watchdog checks placement.

- Final component compilation and local signing succeeded in 39 incremental steps, 21.53 seconds, four jobs. The first standalone suite ran 2,589 assertions, with two failing image comparisons and zero gaps. All 14 existing references were compared, none created. Both General settings references predate the close-warning switch and replay-tour button. A separate standalone executable built from unmodified `658a4ea` reproduced the same mismatches at 10.96% light and 1.61% dark. Comparing the two new General images against the unmodified build showed **0 of 1,801,728 pixels** outside the 40/255 tolerance in each appearance. See `baseline-gold/` and `suite/`. No changes to the 1.5% limit.
- The quiet suite runner now reports failed or incomplete scenarios via process status, recognizes the deliberate SIGKILL in the data safety phase and includes Welcome. Fixed the Codex capture helper after observing zero-byte replies from the first Chromium trial. macOS returned a second hard link to the same executable from its code-sign clone. The helper compares device and inode, still checks the PID and window IDs and requires each frame to be entirely within the testing screen. Discarded the partial run and restarted with the corrected helper.

## Folder count microbenchmark

Local harness `build/opt-23/counts.mm` links the standalone model and the two original counting methods extracted from `658a4ea`. Binary tree with every third folder collapsed, four pinned tabs per folder. Asserted matching results at the root, inner node and leaves. Alternated the old and new counting paths for 15 runs each, measured time to produce both counts, excluded AppKit dialog presentation and actual deletion. Results are specific to this operation.

| Folders | Tabs | Before, median µs | After, median µs |
|---:|---:|---:|---:|
| 8 | 32 | 6.3 | 2.9 |
| 64 | 256 | 196.6 | 22.1 |
| 256 | 1,024 | 2,618.2 | 104.9 |

## Chromium results

Ran 61 Default phases under the watchdog in `dev-suite`. Two checks failed initially. Both passed after targeted fixes and incremental rebuilds.

- The live window immediately merges its own open tabs with restored records. Isolated the exact count assertions on a profile with no window. Both real migration phases still run. `rerun` passed 121 and 49 checks in persist-1 and persist-2.
- In the shared-window scenario, window metadata identified the preceding JavaScript alert as the second window. Chromium's simulated button callback skips closing the native dialog by design. Dismiss through HandleJavaScriptDialog and check the host stands alone before exercising last-tab closure. `shared-final` passed 123 checks. No change to shipping window semantics.
- The shared-window diagnostic rebuild took 19.23 seconds (three steps). The subsequent Default startup guard rebuild took 13.01 seconds (five steps). Quiet perf passed all 16 checks. Startup 1,414.4 ms, median tab commit 1,034.6 ms, bar render 18.8 ms, Space p95 9.9 ms, browser RSS 412.3 MB. Single runs differ in cache warmth and system load. These numbers do not establish a general speedup.

## Release

Official incremental Release succeeded in 59 steps (37.37 seconds). Local packaging signed a staged copy and generated the signed appcast under `build/opt-23/package/v0.1/`. The dated copy `build/Xenon_0.1_arm64_2026-12-23.dmg` passed hdiutil verify. Nothing published. The original mounted and extracted apps passed strict signature checks and the extracted app passed 438 assertions in six phases. This was before the final favorite startup guard.

## Final verification

The component app is at `build/src/out/Default/Xenon.app`. Official Release has its own Chromium checkout and GN settings at `build/release-tree/build/src/out/Default`. Both use the directory name Default. Kept the existing build caches. A final checksum dry run of the source sync found no differences after excluding standalone output.

- After the startup guard change, seven Default phases passed all 462 assertions in `verified-dev`. Counting the latest result for each of 61 phases gives **2,549 passing assertions** across the original run and targeted reruns. The final binary received the seven affected phases. See `python3 build/opt-23/verify.py verified-dev final-smoke` for the log, assertion and watchdog checks.
- Standalone passed **2,587 of 2,589**. Both historical General references still fail. Compared all 14 Settings images from the unchanged baseline against this pass, without masking. Twelve had zero pixels over the per-channel limit of 40, including both General images. Profiles differed by 0.1116% in light and 0.1250% in dark, below the 1.5% threshold. See `before-after.tsv`. Left approved references untouched. All UI checks used quiet mode on Testing Display. No real-input run.
- Rechecked the permission prompt, Space generator and Welcome implementation with Clang. All three were clean. Clang also flagged a potential nil dictionary key at `xn_import_reader.mm:515`. Its path requires the same immutable JSON element to change class between the nonempty string check and the repeated lookup. The parser uses immutable containers. No reproducible crash. A future cleanup can bind the validated key once.
- Final incremental Release took eight steps and 21.48 seconds. Signed the staged app locally with Xenon Dev Signing. Verified the disk image, Applications link and strict deep signature both on the mounted volume and on an extracted copy. The extracted copy passed **573 of 573** checks across favorites, Welcome, import and restart, two persistence phases, shared windows, Settings and permissions. Ejected the volume. The matched first-pass image is preserved under `package/v0.1/` in the evidence directory.
- The final local arm64 artifact is `build/Xenon_0.1_arm64_2026-12-23.dmg` (114 MiB). It matches `build/opt-23/final-package/v0.1/Xenon_0.1_arm64.dmg` byte for byte and passed a second disk image verification. SHA-256 `2536afca525e289be8094438f479689a37b5696132131dfc8464a47341817084`. Retained version 0.1. No notarization or publishing.

## Release performance limits still exceeded

Separate quiet tests used the official Release tree, fresh temporary profiles and the existing Release limits. Memory is total physical footprint across the browser and its child processes. The browser's own RSS passed at every Space count in the four standard runs.

| Run | Startup ms | 3 Spaces MB | 6 Spaces MB | Passed |
|---|---:|---:|---:|---:|
| Limit | 1,500 | 1,500 | 2,400 | 16 |
| rel-perf | 1,523.0 | 2,087.8 | 3,332.4 | 13 |
| rel-repeat | 367.4 | 1,789.5 | 3,527.4 | 14 |
| rel-third | 313.0 | 1,864.5 | 3,331.0 | 14 |
| rel-profile | 330.2 | 1,833.2 | 3,721.2 | 14 |

The first launch missed by 23 ms. All four runs exceeded both multi-Space memory limits. The corrected build detection exposes the Release limits. These measurements alone cannot establish a regression relative to the original source.

Sampled the test process tree every half second with `proc_pid_rusage`. In one six-Space sample, extension renderers accounted for 2,691 of 3,603 MB, compared with 277 MB for regular renderers. The sample and the benchmark read memory at different times. See `rel-profile-footprint.log`. A fifth diagnostic run (`rel-control`) tried disabling extensions with command-line switches on a throwaway profile. Six extension renderers still ran, so this did not isolate an individual extension. Helium loads uBlock as a component in `chrome/browser/extensions/component_loader.cc`. Attribution to a specific extension remains unproven.

Next investigation should map renderer IDs to extension IDs and compare fresh profile initialization with steady state after filter lists load. Verify blocking on first navigation and profile isolation before changing initialization. Kept all extensions, per-Space isolation and limits intact in the app. Treat the DMG as a local test build with open performance failures.
