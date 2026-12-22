# Project instructions

## Repo layout

- Xenon's own repo. Helium is the `helium/` submodule (imputnet/helium-macos, with helium-chromium inside) and stays untouched in git: never commit inside `helium/`.
- `src/`: Xenon's source, linked into the Chromium tree at `build/src/chrome/browser/ui/cocoa/xenon` (`he link`). Plain git files, no patch refresh.
- `patches/xenon/`: Chromium patches applied after Helium's (order in `patches/xenon/series`). `patches/helium/`: patches to Helium's own scripts. `resources/assets/`: icons copied over Helium's. `devutils/xenon_names.py`: the Xenon name pass (Helium -> Xenon in grd/grdp/xtb strings, "Helium services" kept), run after Helium's name substitution and translations by `he namesub|translate|sub` and `prepare_sources`; wired in `dev.sh`, reversible by `he nameunsub|unsub`. helium-chromium itself is never edited.
- `source dev.sh` loads Helium's dev.sh and adds `he prepare` / `he link` / `he pull` (update Helium, re-apply Xenon). Build tree: `build/src`.

## UI testing (Xenon / Helium)

Always run UI tests inside the virtual display named "Testing Display".

- Every test window (Helium `--xenon-selftest=<phase>`, `src/testdata/run_selftests.sh`, `src/testdata/run_onscreen.sh`, standalone `--uitest`) must open on that display only.
- Never place test windows on the built-in or any external display, including default placement.
- Find the display via `system_profiler SPDisplaysDataType` or `NSScreen` frame, then pass `--window-position` inside its bounds.
- Verify no window landed on another display. If one did, stop and report.
  Standalone suite: run `testdata/screen_watchdog` (build: `xcrun swiftc -O testdata/screen_watchdog.swift -o build/tools/screen_watchdog`) alongside, with the process pattern and "Testing Display"; it kills any test process showing a window elsewhere.
- If "Testing Display" is missing, create it with BetterDisplay at Full HD (1920x1080), then run tests on it. Never fall back to a real display.
  ```bash
  /Applications/BetterDisplay.app/Contents/MacOS/BetterDisplay create -type=VirtualScreen -virtualScreenName="Testing Display" -aspectWidth=16 -aspectHeight=9 -resolutionList=1920x1080 -useResolutionList=on
  ```
  Then set it to 1920x1080 (`set -nameLike="Testing Display" -resolution=1920x1080`). Needs BetterDisplay running with CLI integration enabled. If creation fails, report it and stop.
- Do not discard or alter any other display.
- Launch with `open -g -n`. No real input, no CGEvent/osascript, no app activation, no display sleep or lock (quiet mode, below).

### Two test modes

Design: `docs/xenon-test-suite.md`.

- **Quiet mode (default, always):** standalone `--uitest`, Helium `--xenon-selftest` phases, `run_selftests.sh`, `run_onscreen.sh`. All rules above apply: in-process synthesized events only, never frontmost, Testing Display only. Use it any time, also while the owner works.
- **Full mode (exception, owner away):** `testdata/run_fullmode.sh` uses real mouse and keyboard (CGEvent), activates the test browser, captures and records the Testing Display region, keeps the Mac awake with `caffeinate`.
  - Start it only after the owner said in chat that they are away for that run. Never from a schedule, a hook or another suite. One go-ahead covers one run.
  - Then set `XN_FULLMODE=1`; without it the runner and the driver refuse real input. `testdata/run_fullmode.sh --dry-run` (no input, no launch) is always allowed.
  - Still Testing Display only: windows on it, every input point inside it (the driver refuses any other point and any event while another app is frontmost). Throwaway user-data-dirs, `--use-mock-keychain`, local fixture server only, no real accounts, no other app driven or quit, no files touched outside the project and the throwaway folders.
  - Report: `docs/xenon-verify/fullmode-<date>.md`. If the owner comes back mid-run, stop it (Ctrl+C or kill the runner; the trap and watchdog kill the test browser and restore appearance).

## Build locations

| Build | Chromium tree | Output |
| --- | --- | --- |
| Dev (component, tests) | `build/src` | `build/src/out/Default/Xenon.app` |
| Release (install, DMG) | `build/release-tree/build/src` | `build/release-tree/build/src/out/Default/Xenon.app` |

- These locations are fixed. Always use exactly these; never move, rename, delete or replace them, or start a build tree elsewhere, unless the owner says so in chat.
- `build/release-tree` is a git worktree with its own Chromium tree. Its output folder is named `Default`, but its `args.gn` is official Release.
- Never create `build/src/out/Release`: that starts a full Chromium build (about 80,000 steps, hours). `build/src-157` is the old version 157; do not build there.
- Release build, always incremental:
  1. Sync the code: `rsync -rc --exclude standalone/out src/ build/release-tree/src/`, and copy `patches/xenon/`.
  2. Copy each Chromium file changed in `build/src` to the same path in `build/release-tree/build/src`. Copy only files whose sole difference is the Xenon change: the release tree is domain-substituted, `build/src` is not. For other files, apply just the changed hunk.
  3. Run `zsh build/release_build.zsh`.
- If a Release build plans tens of thousands of steps, stop it and find out why before going on.
- DMGs go in `build/`, named `Xenon_<version>_arm64_<date>.dmg`.

## Builds (M5 Pro, 15 cores, 24 GB)

- Use `-j 6`, e.g. `helium_build -j 6 -k 0`, under `renice -n 10`. This replaces the old `-j 3` from the previous Mac.
- Only one heavy process (compile or test suite) at a time. No parallel agents building or testing.
- Before a build, check `memory_pressure` and `sysctl vm.swapusage`. If free memory is under about 20% or swap is nearly full, use `-j 4`. If the Mac slows down or the owner is working, drop lower.
- Never go above `-j 8`: the Mac crashed from overload on 2026-11-28.
