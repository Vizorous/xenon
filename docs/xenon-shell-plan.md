# Xenon shell: one UI shell, Chromium browsers as data sources

Status: proposed (2026-12-01). Supersedes the per-member sync of shell state added in 3630d19.

## Why

Since phase F every Space is its own Chromium `Browser` (own profile), and each one builds its own
`XNBrowserWindowController` with its own sidebar, toolbar, loading bar, find bar, command bar,
background, hot zones and fullscreen mode. The shared host window (`chromium/xn_window_host.mm`)
only stacks the members and shows one.

So state that belongs to the window is held N times and kept in step by side channels:

- sidebar visible / peek: each controller's `_sidebarVisible`, `_peeking`; written to local-state
  prefs, every model observes them, every controller replays `toggleSidebar:` in `applySettings`
  (`xn_browser_window_controller.mm` 2537-2561), plus `syncSettingsFromModel` and
  `adoptPeekFromController:` on every switch (`xn_window_host.mm` 1535-1539);
- fullscreen: each controller keeps its own `_mode` and observes the host's notifications;
- swipe: the outgoing member's sidebar runs the gesture, the host masks two members' chrome,
  `raiseChromeRoot` fights z-order, and the incoming member's chrome appears with whatever state it
  had last.

Any path that misses one of those syncs (owner's case: hide with the sidebar header button, then
two-finger swipe to the next profile) shows two disagreeing shells. More syncing would fix one path at
a time and leave the class of bug in place.

## Target

```
XNShell  (one per host window; owns shell UI + shell state)
 ├─ XNShellState      sidebar visible, peek on/off, peeking, chrome mode (fullscreen),
 │                    toolbar revealed, focus target, current Space, swipe position
 ├─ shell views       window controls, hot zones, sidebar container + shadow, ONE sidebar,
 │                    toolbar, loading bar, command bar, find bar, permission bubble,
 │                    Pathfinder popup, empty state, Space background + blend
 └─ space adapters    one XNSpaceAdapter per Space: data in, commands out
        └─ XNChromiumSpaceAdapter ⇄ Chromium Browser (profile) + its hidden proxy NSWindow
                                   + its web contents view (the only per-Space view left)
```

Rules:

1. The shell is the only owner of shell state. Members never store, persist or replay it.
2. Chromium browsers are data sources and command sinks. They publish tabs, favorites, downloads,
   load progress, extensions, permission requests and find results, and they execute commands. They
   hold no UI state about the shell.
3. Per-Space content stays per Space: tabs, pins, folders, favorites, archive, history and downloads,
   as today in `XNProfileState` and the profile prefs. The sidebar shows the current adapter's data.
4. Switching Space changes which adapter the shell is bound to and which web contents view is in the
   page slot. It never changes shell state. Sidebar visibility can't change on a switch, because
   nothing per Space holds it.

## Data the shell owns, and where it persists

| State | Today | Shell |
|---|---|---|
| sidebar visible, peek enabled | local-state prefs `xenon.browser_sidebar_*`, copied per controller | `XNShellState`, persisted in a Xenon-owned store (below) |
| peeking, pointer watch, hot zones | per controller | shell |
| chrome mode (window / browser fullscreen / content fullscreen) | per controller `_mode` | shell; content fullscreen is requested by the active adapter |
| toolbar reveal (fullscreen) | per controller | shell |
| Space list, order, colours, pattern, glass | `XNSpaceRegistry` singleton | unchanged (already app-level); the shell reads it |
| appearance choice, startup choice | local state | moves into the shell store with the sidebar keys |
| settings window target | rebound per model | the shell plus the active adapter |

Shell store: a Xenon-owned JSON file in the user data dir (`Xenon Shell State`, written like `Xenon State`).
It holds the shell keys and no Chromium prefs. Migration on first run reads the current local-state
keys, then the legacy per-profile keys. The local-state keys stay registered, unread, for one release.

## Adapter interface (`XNSpaceAdapter`)

This is a narrowed `XNBrowserModelProtocol` (`xn_browser_model.h` 341-663) without the shell parts.

- Out (notifications, as today): tabs, favorites, archive, history, downloads, load progress,
  extensions, permission request, find result, content fullscreen request, title/URL.
- In (commands, as today): tab, favorite and folder operations; navigate; find; downloads;
  permission responses; browser commands (IDC_*).
- Removed from the per-Space surface: `sidebarVisibleSetting`, `sidebarPeekEnabled`,
  `displaySpace:` and the `XN_FORWARD` forwarding (21 sites in
  `chromium/xn_chromium_browser_model.mm`). The shell talks to the target Space's adapter directly
  instead of asking another Space's model to forward.
- Standalone harness: `XNBrowserModel` becomes a mock adapter. The standalone suite keeps testing
  the shell without Chromium.

## Phases

Each phase ships on its own, keeps the quiet suites at 0 FAIL, and ends with a local commit.

**0. Lock the behaviour (tests first).** Add quiet selftests (Helium `--xenon-selftest`, Testing
Display only) for these invariants:
- sidebar visibility stays identical across a command switch, a live swipe (commit and cancel), a
  new Space, a new window and a relaunch, starting from each hide path (header button, menu,
  shortcut, peek-pin);
- a peek survives a swipe;
- fullscreen survives a switch.

Several fail today. That's expected; they are the acceptance criteria.

**1. `XNShellState` on the host (fixes the bug).**
- `XNWindowHost` creates an `XNShell` holding the state and the store.
- Controllers read and write sidebar visible / peek / peeking / mode through it and observe its
  changes, so they never replay toggles.
- Delete `writeSidebarSetting`, `applySettings`' toggling, `syncSettingsFromModel`,
  `adoptPeekFromController:` and `_sidebarVisibleBeforeFullscreen` per member.
- Every member's chrome still exists, but all members render one state, so a swipe can't show a
  mismatch.

Small and low risk. This is option 1 from the discussion.

**2. Move the sidebar into the shell.**
- One `XNSidebarView` lives in the shell's chrome root, bound to the current adapter. Its swipe
  already pages between Spaces' rows (`displaySpace:`). It now pages between adapters' data.
- The host's live slide moves only the page views. `raiseChromeRoot` and the two-member chrome
  masking go away.
- Tab and favorite drags between Spaces become shell operations calling two adapters
  (`moveTab:` today).

**3. Move the remaining shell chrome.** Toolbar, loading bar (colour from the registry,
visibility from a shell setting), command bar, find bar, permission bubble, Pathfinder popup,
downloads popover, empty state, Space background and blend, traffic lights, hot zones, and the
event monitor and responder chain. One shell instance replaces the per-member duplicates.

Chromium hooks to retarget:
- bubble anchors (`AnchorScreenRect`, CW 531-560) read the shell toolbar;
- `FindBar` per Browser routes to the shell find bar while that Browser is active;
- the permission prompt factory hands its prompt to the shell;
- IDC_* commands from `XenonWindow::HandleCommand` go to the shell, or to the adapter for page
  commands.

**4. Fullscreen in the shell.** Window and browser fullscreen become shell modes. Content fullscreen
is a request from the active adapter (its `FullscreenController`) that the shell grants. Proxies
still receive the forwarded host notifications that Chromium needs.

**5. Shrink the members.** `XNBrowserWindowController` per Space reduces to an adapter plus its web
contents view and proxy window. Remove the dead per-member code. Update `docs/xenon-test-suite.md`
and the standalone suite.

**6. Verify.**
- Full quiet suites.
- One full-mode run with the owner away: day-spaces, swipe, peek, fullscreen, restore, soak.
- A manual check by the owner: hide with the header button, then swipe.

## What stays as is

- Chromium's one `BrowserWindow` per `Browser`. The hidden proxy NSWindow and the overrides in
  `chromium/xn_shared_window.mm` stay. Chromium keeps talking to its proxy; the shell is what the
  user sees.
- Session restore through Xenon State (`OwnsNormalWindowSessions`), and profiles as Spaces.

## Risks

- **Swipe feel.** Phase 2 rewrites who animates what. Frame-time checks (perf-space-frames) and
  full mode guard it.
- **Bubble and popup anchoring.** Extensions, permissions and downloads anchor to per-Browser views
  today; retargeting can misplace bubbles. Selftests check the anchor rects.
- **Size.** Phases 2-3 touch most of `xn_browser_window_controller.mm` (3.6k lines),
  `xn_sidebar_view.mm` (5.7k) and `chromium/xn_window_host.mm` (2.1k). Phase 1 alone delivers the
  user-visible fix and can land first.
- **Patch upkeep.** The changes stay inside `patches/xenon/xenon-ui.patch` (new files). Chromium hook
  changes (anchors, find bar, permission factory) go in `xenon-chromium-hooks.patch` and are kept
  minimal.

## Order of work

Phase 0 and phase 1 together are one session of work and fix the reported bug. Phases 2-5 are the
real separation and can follow one at a time, each verified in quiet mode. Phase 6 needs the owner
away.
