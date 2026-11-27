# Xenon: one window, one Chromium profile per Space (development plan)

Status: DONE (Step 0, Phases 0 to 3; see docs/xenon-decisions.md, "Phases 1 and 2" and "Phase 3"). Native fullscreen across Spaces is coded and covered by the simulated `shared-fs` selftest; the owner decided on 2026-11-27 to skip the real on-screen fullscreen run (it switches macOS Spaces).

## 1. Goal

Xenon is an Arc-like browser. The premise, which is not negotiable:

1. There is exactly ONE native window per Xenon window. Spaces never become extra windows.
2. Every Space is backed by its own Chromium profile (own cookies, storage, logins, history, passwords, extensions).
3. Switching Spaces happens inside that one window, with the existing sidebar slide, colour blend and empty state.

## 2. Where we are

Commits `67d6505` and `1578425` made every Space its own profile, but with the wrong window model: `XNSpaceGroup` (`build/src/chrome/browser/ui/cocoa/xenon/chromium/xn_space_group.{h,mm}`) creates one ordinary Chromium window per Space and stacks them at the same frame, ordering one in and one out. That breaks the premise (several native windows, visible in Mission Control, Cmd-`, the Dock, fullscreen). It is replaced by this plan.

Keep as is (not part of the rewrite):
- Space registry (`xenon.spaces`, `xn_space_registry.*`), per-profile `Xenon State`, migration with backup, delete-Space flow with confirm, Pathfinder.
- Standalone `--uitest` suite and selftest phases, with adjustments.

Replace: `XNSpaceGroup` and everything that assumes one native window per Space.

### Decision: replace the window layer, do not revert or rewrite

The two commits that introduced `XNSpaceGroup` are `67d6505` (`xenon: Spaces are profiles (own cookie jars), window groups, migration`, which only changes `patches/xenon/xenon-ui.patch`) and `1578425` (docs). Both are local and unpushed.

Only the window layer (`XNSpaceGroup` and code assuming one native window per Space) is wrong. Everything else in `67d6505` is needed for one window with a profile per Space: the Space registry, per-profile `Xenon State`, migration with backup, delete-Space flow, and the cookie-isolation and migration tests. Reverting both commits would discard that and drop the migration, which the owner's dev profile has already gone through.

Order of work:
1. Run the Phase 0 spike first. The stacked-window code stays in place as the fallback while the spike runs.
2. If the spike passes, replace `XNSpaceGroup` with the shared-window host (Phase 1) and delete the old code as part of that phase. No `git revert`.
3. If the spike fails, stop and report. Rewrite from scratch only if the report shows the registry and state design cannot work with a shared window; this is not expected.

## 3. Benchmark

- **Arc:** all Spaces live in one window; a Space can be assigned a profile with its own cookies and history; switching Spaces swaps profiles. Internals are not documented publicly, so how it hosts several profiles in one window is unconfirmed. Sources: [TidBITS](https://tidbits.com/2023/05/01/arc-will-change-the-way-you-work-on-the-web/), [How-To Geek](https://www.howtogeek.com/888738/ways-arc-transforms-your-web-browser-experience/).
- **Zen:** Firefox-based; a workspace can be assigned a Firefox container, which separates cookies but not history or extensions. Firefox containers are built into the engine, so this does not transfer to Chromium. Source: [Zen docs](https://docs.zen-browser.app/user-manual/workspaces).
- **Takeaway:** the Arc model (profile per Space, one window) is the target. Zen shows the UX; Chromium needs its own mechanism.

## 4. Target architecture

One native window (`NSWindow`, the Xenon window) is the host. Each Space has a real Chromium `Browser` in that Space's profile. Each Browser keeps its own tab strip, WebContents and `XNChromiumBrowserModel`, but its `BrowserWindow` is a virtual window that draws into the shared host instead of owning an `NSWindow`.

- **Hosting:** each Space's content view (and its toolbar, find bar and other Browser views) is a subview of the host's content stack. A switch changes which one is visible. Nothing is re-parented between native windows; hidden Spaces stay alive but hidden.
- **Native window identity:** every member's `BrowserWindow::GetNativeWindow()` returns the shared host window. Permission prompts, find, extension popups, page info and dialogs therefore anchor to the one window.
- **Active Browser:** on a switch the target Space's Browser becomes Chromium's last-active Browser (`BrowserList::SetLastActive`), so menus, Cmd-L, Cmd-F and tab shortcuts act on the visible Space.
- **Focus and keyboard:** the host window's first responder and key equivalents route to the visible member.
- **Lifecycle:** closing the host closes every member. Cmd+N creates a new host with all members. Quit saves each profile's state and records the Spaces to reopen.
- **Window geometry, fullscreen, restore:** owned by the host only.
- **Incognito and guest:** unchanged, no Spaces.

## 5. Phases

Each phase ends with an exit criterion; do not start the next phase before it is met. A phase that fails its criterion produces a written report (what blocked it, the options), not a workaround stacked on top.

### Step 0: Rebrand to Xenon and disable the profile picker (code only, no rebuild)

Both are source changes. Do them first, commit them, and do NOT rebuild or run test suites for them on their own: one rebuild at the end covers all development (see "Build policy" below).

**Rebrand.** Commit `3ff79a9` renamed scripts, DMG config and two patch strings, but the Chromium branding (`build/src/chrome/app/theme/chromium/BRANDING`: `PRODUCT_FULLNAME`, `PRODUCT_SHORTNAME`, `MAC_BUNDLE_ID=net.imput.helium`, company and copyright, installer names) still said Helium, so `out/Default` still builds `Helium.app`. A fix is staged in the working tree (`patches/xenon/xenon-branding.patch`, `patches/helium/macos/change-keychain-name.patch`, edits to the Xenon patches and `docs/xenon-decisions.md`), never built or committed.
1. Review the staged changes and keep them as repo patches/resources, not only edits in `build/src`.
2. Target: `Xenon.app` with `Xenon Helper*` helpers, bundle id `com.vizorous.xenon`, product name and user-visible strings Xenon, Xenon icon kept, profile directory `com.vizorous.xenon`.
3. Update scripts and tests that hardcode `Helium.app` or `MacOS/Helium` (`run_selftests.sh` default `APP`, `run_onscreen.sh`, pgrep patterns, docs).

**Profile picker.** Never shown at startup, from the profile menu or avatar, or when a profile is deleted; Spaces is the only profile switcher. Minimal patch-based change in `patches/xenon/xenon-chromium-hooks.patch`, guarded by `BUILDFLAG(ENABLE_XENON_UI)` and marked `// Xenon`; hide the menu items that open it; try to keep Space profiles out of any remaining stock profile list. Add the selftest check (with 2+ profiles, startup shows no picker); it runs at the final test pass.

Notes: the new profile `~/Library/Application Support/com.vizorous.xenon.dev` starts empty; the old `net.imput.helium.dev` stays untouched as a backup and is never copied automatically. Do not launch the owner's instance; the owner starts it.

Exit: changes written as patches/resources and committed locally. Nothing built.

### Phase 0: Spike (go/no-go)

Build the smallest prototype of section 4 behind a flag, with two profiles in one native window.

Must prove, on real Chromium (not the standalone app):
1. Two Browsers of different profiles draw into one `NSWindow`; switching toggles them.
2. `GetNativeWindow()` returning the host works for prompts: a permission prompt and an alert dialog appear anchored to the host, for either Space.
3. Find (Cmd-F), the omnibox, and an extension popup work in the visible Space.
4. `SetLastActive` routing: Cmd-T, Cmd-W, Cmd-L act on the visible Space; the other Space is untouched.
5. Closing the host closes both Browsers cleanly; no crash on quit.
6. A cookie set in Space A is not visible in Space B (kept from the existing selftest).

Exit: a short report in `docs/xenon-decisions.md` with pass/fail per item and the Chromium touch points needed. If an item fails, say which Chromium assumption blocks it and list alternatives, then stop and ask the owner.

### Phase 1: Shared window host

Replace `XNSpaceGroup` with a host object (working name `XNWindowHost`). Move member creation, readiness, switching and the sidebar hand-off into it. Switching keeps the existing animation, colour blend and empty state; the swap is a view-visibility change, with no window ordering.

Exit: sidebar swipe and click switching work between at least three Spaces in one native window; selftest asserts one `NSWindow` for the group.

Status: done. The host is a neutral Xenon NSWindow (no Browser owns it), see docs/xenon-decisions.md.

### Phase 2: Behaviour parity

- Active-Browser routing and key-window handling, including app menu validation.
- New Space creates a profile and member; delete Space removes the member and profile (existing confirm).
- Pathfinder and links routed to a Space show that Space in the same window.
- Tab move between Spaces stays "reopen the URL" (live pages cannot cross profiles).
- Window restore, quit and relaunch, Cmd+N, links from other apps, close.
- Native fullscreen with Space switching.

Exit: every behaviour listed has a selftest or standalone test.

Status: done (selftests `shared`, `shared-close`, `spaces-*`, `pathfinder`, `delspace`). Fullscreen is covered by selftest `shared-fs` (simulated: no macOS Space change); AppKit's real transition is still not run (it switches Spaces). Switch frames: `shared-frames`.

### Phase 3: Cleanup and hardening

- Delete the stacked-window code and anything only it used.
- Memory: lazy creation of Space content for Spaces never visited (decide and document the trade-off; the spike result decides whether lazy creation is safe).
- Regenerate patches (`patches/xenon/xenon-ui.patch`, `xenon-chromium-hooks.patch`); keep Chromium edits minimal, guarded by `BUILDFLAG(ENABLE_XENON_UI)` and marked `// Xenon`.
- Update `docs/xenon-decisions.md` and the Xenon README.

Exit: all suites green; patches regenerate cleanly; docs describe the final design.

Status: done. Stacked-window code removed; lazy creation measured and decided against (eager members, about 80 MB per never-visited Space; see docs/xenon-decisions.md); the views lookup is an inert resolver hook; patches pop / push cleanly.

### Build policy

One rebuild of `out/Default`, after all development (Step 0, Phases 1 to 3) is written. Exception: the Phase 0 spike must run on real Chromium to decide go/no-go, so it is the only build before the end; it builds on top of Step 0 so it already carries the new name and picker change. After the final rebuild, run the standalone `--uitest` and the selftests once, on Testing Display.

## 6. Test plan

All UI tests run only on the virtual display "Testing Display" (see `CLAUDE.md`): `open -g -n`, no real input, no activation.

- Standalone `--uitest`: model and sidebar behaviour, isolation tests for per-Space state.
- Helium selftests (`testdata/run_selftests.sh`): keep `spaces-1`/`spaces-2` (cookie isolation, restart) and `spaces-migrate*`; add checks for one native window per group, prompt anchoring, find, active-Browser routing, close and quit.
- Not covered by automation until proven otherwise: native fullscreen across Spaces, the `onscreen` crossfade scenario.

## 7. Risks

- Chromium assumes a Browser owns its window in many places (window lookup by `NSWindow`, bubble anchoring, the active-Browser list). The spike exists to find these early.
- Hidden Spaces keep pages and a Browser alive: memory grows with Spaces.
- Extensions and the toolbar belong to the Browser; sharing one window means each member's toolbar must be shown or hidden with its Space.
- Edits to Chromium sources raise the cost of future rebases; keep them small.
- Space profiles still appear in Chromium's stock profile picker, which is scheduled to be disabled (section 8).

## 8. Pending work

None parked: the rebrand and the profile picker are Step 0 in section 5.

## 9. Working rules

- Deep work (architecture, Chromium profile and window internals): spawn `xenon-worker` with `model: "opus"`. Routine work stays on Sonnet.
- Commit locally in small logical commits; do not push.
- Do not commit the unrelated merge artifacts (deleted `patches/series`, `helium-chromium` submodule state, generated `patches/` directories, `setup-logs/`).
- Dev build: `build/src/out/Default`. Never touch `out/Release`. Run long builds in the background.
- Document every assumption in `docs/xenon-decisions.md`.
