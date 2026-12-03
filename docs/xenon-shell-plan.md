# Xenon shell

Status: approved by the owner 2026-12-01; implemented through step 6 (quiet, standalone and full-mode suites pass, 26/26 scenarios; only the owner check is pending, it needs the owner). Replaces the per-member UI wiring of phase F.

## Design

One shell per window owns all Xenon UI and state. Each profile's Chromium `Browser` is a content
engine: it runs pages and reports what changed. Each Space is exactly one profile.

```
XNShell (per host window)
 ├─ XNShellState      sidebar visible, peek on/off, peeking, chrome mode, toolbar reveal,
 │                    current Space, swipe position          → Xenon Shell State (own file)
 ├─ XNSpaceStore ×N   one per Space/profile, in memory, always live:
 │                    tabs (title, URL, favicon, loading, audio, muted, crashed), active tab,
 │                    pins, folders, favorites, archive, downloads, extensions, progress
 │                                                           → <profile>/Xenon State
 ├─ views (one set)   sidebar, top bar / toolbar, loading bar, command bar, find bar,
 │                    permission bubble, Pathfinder popup, downloads, empty state,
 │                    Space background + blend, window controls, hot zones
 └─ page slot         the current Space's active WebContents view

XNSpaceEngine ×N      one per Space: Chromium Browser + hidden proxy NSWindow
                      commands in → Chromium; Chromium changes out → events
```

### Rules

1. **One owner.** Shell state and views exist once, in the shell. Engines hold no UI and no shell state.
2. **One-way data flow.** The UI sends a command to the Space's engine, and Chromium applies it. The engine then emits an event, the store updates, and the UI redraws.
   - The shell never edits a store directly.
   - Chromium-initiated changes take the same path: links, `window.open`, extensions, crashes and background loads.
3. **All Spaces live.** Every store stays current while its Space is hidden. Background audio, downloads and loads keep updating it. The sidebar can draw any Space at any time, including both sides of a swipe.
4. **Switching only rebinds.** A switch, or a swipe landing:
   - binds the sidebar and top bar to store B;
   - puts B's active WebContents into the page slot;
   - leaves `XNShellState` untouched.
5. **One Space per profile.**
   - The registry maps Space ↔ profile 1:1.
   - New Space = new profile. Deleting a Space deletes its profile; the last Space can't be deleted.
   - Migration: a profile with several Spaces keeps its first. Each extra Space moves to a new profile with its tabs, pins, folders and favorites; cookies and logins stay with the original profile. The owner's data is already 1:1.
6. **Persistence.**
   - Stores write `<profile>/Xenon State`, debounced.
   - The shell writes `Xenon Shell State` (sidebar, peek, appearance, startup) in the user data dir.
   - The Space registry stays in Local State.
   - Migration reads the current Local State keys once.

## What goes away

These parts exist only to keep N copies in step, or to let one profile act for another:

- Per-member chrome: each Space's `XNBrowserWindowController` with its own sidebar, toolbar, overlays, background and hot zones.
- Sidebar setting replay: `writeSidebarSetting`, `applySettings` toggling, `syncSettingsFromModel`, `_applyingSettings`, `_sidebarVisibleBeforeFullscreen` per member, and the Local State sidebar observers in every model.
- `adoptPeekFromController:`, `endPeekImmediately`, `raiseChromeRoot`, and chrome masking across two members during a slide.
- `displaySpace:`, `XN_FORWARD` / `XN_FORWARD_VALUE` and the "own Space is the most recently shown" logic. These were multiple Spaces per profile and cross-profile forwarding.
- Per-member event monitors and responder-chain splicing, replaced by one shell monitor.
- `XNProfileState` per-Space sections inside one profile file. With one Space per profile the file holds one Space; a v3 file is read once and migrated.
- The legacy profile-pref migration paths once the shell store has migrated.

## Chromium boundary (unchanged surface)

These stay in place:
- one `BrowserWindow` per `Browser`, with the hidden proxy window and overrides in `chromium/xn_shared_window.mm`;
- session restore through Xenon State;
- the hook list in `xenon-chromium-hooks.patch`.

These hooks are retargeted from "that Browser's controller" to "the shell, for that engine":
- bubble anchors;
- find bar;
- permission prompt;
- `HandleBrowserCommand`.

## Work order

Each step builds, passes the quiet Helium selftests on Testing Display, and is committed.

1. **Engine/store boundary.** Define `XNSpaceEngine` (commands) and the events. `XNSpaceStore` is built from the events, and the one-way flow is in place.
2. **Shell state.** `XNShellState` plus its file; remove the sidebar/peek replay and settings sync.
3. **One shell view set.** Move the sidebar, top bar and overlays into the shell, bound to the current store. Switching and swipes rebind; delete the per-member chrome.
4. **One Space per profile.** Registry lock, Space create/delete, migration. Remove `displaySpace:` / `XN_FORWARD`.
5. **Cleanup.** Delete dead code and tests that covered the removed wiring. Update `docs/xenon-test-suite.md`, the architecture page and the standalone harness: the mock engine replaces the mock model.
6. **Verify.**
   - Full quiet suites.
   - Standalone suite and full mode with the owner away. The standalone suite dimmed the owner's screens, cause unknown.
   - Owner check: hide with the header button, then swipe.

## Code standard

- Small types with one job.
- No compatibility shims for the removed wiring, no dead branches and no `respondsToSelector:` checks for required protocol methods.
- Comments state why, not what.
- New code is shorter than the code it replaces.
