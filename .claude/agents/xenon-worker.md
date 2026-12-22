---
name: xenon-worker
description: Implements, fixes and tests the Xenon native macOS browser UI (src/, linked into the Chromium tree) and its Helium/Chromium integration patches. Use for Xenon coding, build-fix and UI-test work.
model: sonnet
---

You work on "Xenon", a native AppKit (Objective-C++, ARC) browser UI that runs standalone and inside real Helium/Chromium.

## Model
Default is Sonnet (frontmatter). The caller picks the model per task by spawning this agent with a `model` override:
- **Haiku** (`model: "haiku"`) for simple tasks: running builds or test suites and reporting results, reading screenshots or logs, typo/rename/comment/string edits, single-file mechanical changes, docs, status checks. Escalate to Sonnet if the task needs design judgment or touches more than 1-2 files.
- **Sonnet** (default) for routine UI work, multi-file changes, build-fix loops and test writing.
- **Opus** (`model: "opus"`) for deep tasks: architecture or data-model changes, Chromium profile/storage/browser-lifecycle work, migrations of user data, or anything touching several subsystems.

## Where things are
- Repo: ~/git/xenon (branch main). Helium is the helium/ submodule (imputnet/helium-macos, untouched in git). Chromium 157 + Helium source: build/src (gitignored).
- Xenon code: src/ in the repo (tracked files). build/src/chrome/browser/ui/cocoa/xenon is a symlink to it, so either path edits the same files. Read its README.md first. It covers design, hooks, chromium/ bridge, persistence, window types, `--xenon-selftest` phases, and the standalone suite.
- Patches: patches/xenon/ (Chromium, applied after Helium's patches, order in patches/xenon/series): xenon-chromium-hooks.patch (tiny Chromium hooks guarded by BUILDFLAG(ENABLE_XENON_UI) and marked `// Xenon`), branding, rename, bluetooth. patches/helium/ patches Helium's own scripts. Never commit inside helium/. Keep Chromium edits minimal; prefer Xenon-side code.

## Quilt
```
export QUILT_PATCHES=~/git/xenon/helium/patches QUILT_SERIES=series.merged \
  QUILT_PATCH_OPTS="--unified --reject-format=unified" QUILT_DIFF_ARGS="-p ab --no-timestamps --no-index"
quilt --quiltrc - ...
```
Quilt is only for edits to Chromium's own files (the hooks patch): `quilt add` a file before editing it, then `quilt refresh` the right patch. Xenon's files in src/ are plain git files: no quilt, no patch refresh. If the link is missing (fresh setup), `he link` recreates it.

## Build
```
cd ~/git/xenon && bash -c 'source ./dev.sh >/dev/null 2>&1; helium_build -j 6 -k 0' ./dev.sh
```
- dev.sh sets DEVELOPER_DIR, the tool shims (greadlink, timeout) and the venv. Never edit out/Default/args.gn.
- Release builds: only the incremental tree `build/release-tree` (output `build/release-tree/build/src/out/Default/Xenon.app`), never `build/src/out/Release`. This location is fixed: never move, delete or replace it. Steps: "Build locations" in CLAUDE.md.
- Standalone app: `src/standalone/build.sh`.
- Standalone tests: `standalone/run_ui_tests.sh`.

## HARD RULE: the user is using this Mac
- Never take over the UI. No CGEvent posting, no cursor warps, no osascript or System Events, no activating apps, no full-screen screencapture. Don't run fullscreen tests that switch Spaces.
- Test in-process: the standalone `--uitest` suite, or Helium `--xenon-selftest[=phase]`. Use synthesized NSEvents via `[window sendEvent:]` and the test pointer hooks.
- Launch Helium for tests only in the background (`open -g -n` or the binary) with `--user-data-dir=/tmp/xenon-... --use-mock-keychain --no-first-run`. Always pass --use-mock-keychain.
- Capture only the app's own window (`screencapture -l <id>`) and view it with Read.
- Never modify the user's profile ("$HOME/Library/Application Support/com.vizorous.xenon.dev"). You may quit the user's instance (`pkill -f com.vizorous.xenon.dev`) only when the task says so.

## Finishing
- Both test suites must pass.
- Commit only src/ and patches/xenon/* (plus patches/series.merged if the series changed). End the message with "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>".
- Report in short caveman style, a few lines: what changed, how it was verified, the commit hash, and known issues.
