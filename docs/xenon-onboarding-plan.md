# Onboarding guide plan

Status: draft, not built. 2026-12-22.

## Goal

At the end of the welcome, ask how much help the person wants, then teach
Xenon in the real browser window at that depth:

| Track | Who | Length |
|---|---|---|
| Teach me everything | New to sidebar browsers | 12 steps in 3 chapters |
| I've used Arc | Knows vertical tabs, Spaces, Peek | 5 steps, only what differs |
| Leave me alone, I know what I'm doing | Wants the browser now | 0 steps |

## Feature inventory

F = Teach me everything step, A = I've used Arc step, - = not in the tour.

| Feature | Tour |
|---|---|
| Sidebar: vertical tabs, hide / show, peeks on left-edge hover | F1 |
| Command bar: new tab, address, search tabs | F2, A4 |
| Favorites per Space, media controls on tabs | F3 |
| Pinned tabs and auto-archive | F4, A3, A5 |
| Folders and multi-tab selection | F5 |
| Spaces are profiles (own logins); swipe to switch | F6, A1 |
| Drag a tab to the sidebar edge to move it to another Space | F7, A2 |
| Customize a Space: colours, pattern, icon, name, text colour | F8 |
| Ctrl+Tab recent-tab switcher | F9 |
| Peek | F10 |
| Pathfinder: links open in the Space that can see them | F12, A1 |
| Settings window and remappable shortcuts | F13, A4, A5 |
| Tab actions: duplicate, close others / below, reopen, Cmd+1...9, drag to another window | - |
| Auto light / dark text on the Space background | - |
| Toolbar strip, find bar, permission and password prompts | - |
| Private / guest windows, picture-in-picture, fullscreen | - |
| Privacy options, appearance, default browser, import | - (welcome / Settings) |

## 1. The choice: a last welcome page

- New page after "Am I your favorite?" (default browser), before the pane
  fades out. Title "How should we show you around?", three stacked glass
  buttons, same look as the welcome's other choice pages.
- `XNWelcomeChoicePicker` takes two choices today. Generalise it to N
  choices (`initWithFrame:title:subtitle:choices:`, `onChoose(NSInteger)`),
  keep the import / default pages on it with two.
- `finishWithDefault:` stops finishing the welcome; it records the default
  and goes to the new page. The new page's choice finishes it.
- `XNWelcomeChoices.tour` (enum `XNTourTrack`: `Full`, `Arc`, `None`).
  Default `Full` for a completed welcome; `None` when the welcome is closed
  early (Esc / Cmd+W): someone who skips the welcome skipped the tour too.
- Preselect `Arc` (focused, not chosen) when the Import page imported from
  Arc. Hint only; the person still picks.
- `--preview-interaction` script gains one step (picks Full).

## 2. The tour: coach marks in the real window

Runs after the welcome closes and the browser window is shown
(`XNApplyWelcomeChoices` -> host starts the tour).

- `XNTourController` (new, `src/xn_tour.{h,mm}`, no Chromium types): owns
  the step list and state; one per browser, attached to the key Xenon window.
- `XNTourCalloutView` (new): glass bubble with an arrow, anchored to a real
  view (sidebar, a tab row, the space switcher, the command bar). Title,
  one or two lines, step dots, "Next", "Skip tour". Page behind is not
  dimmed except a soft spotlight hole around the anchor.
- Steps advance two ways: "Next", or doing the thing (press Cmd+T, switch
  Space, pin a tab). Doing it gives a short checkmark, then moves on.
  Every step can be skipped; nothing blocks normal use of the browser.
- Anchors come from the window controller through a small protocol
  (`-tourAnchorForTarget:` returns a view + rect, or nil). A missing anchor
  (sidebar hidden, no tabs) falls back to a centred callout without arrow.
- Never takes focus from a web page the person is typing into; a step whose
  action needs the keyboard waits until the page has no focused text field.
- Reduce Motion: no spotlight animation, instant callouts.

### How a step shows its feature

- **Live:** the person does it in the real UI; the step waits for it.
- **Staged:** the real UI piece with sample data and no side effects (no
  navigation, no data written). Labelled "Example".
- **Clip:** a 2-4 s looping video in the callout, recorded from the real UI
  on the Testing Display, shipped in the app's resources. For gestures and
  things that take hours.
- **First-time tip:** a one-time callout the first time the feature fires
  for real, after the tour. For features that can't happen on demand.

A step uses the first that works at that moment and falls back down the
list (no second Space: clip instead of live, and so on).

**Setup line.** When a feature depends on a setting, the callout ends with
one line saying what to switch on or off, and a button that opens that
Settings pane. If the setting is already right, the line is hidden.

### Track: Teach me everything

| # | Step | Shown as | Setup line |
|---|---|---|---|
| 1 | Sidebar: tabs top to bottom, hide with Ctrl+Cmd+S, comes back at the left edge | Live (hide and bring back) | "Peek at the hidden sidebar" on, Settings > General |
| 2 | Command bar: Cmd+T new tab / search, Cmd+L address, search open tabs | Live | - |
| 3 | Favorites and media controls | Live if Apps were picked, else staged (sample tiles) | - |
| 4 | Pinned tabs and auto-archive | Live (pin a tab) + clip (a tab fading into the archive) | "Archive tabs after": 12 h by default, Never turns it off, Settings > Profiles |
| 5 | Folders and multi-select | Live (Cmd-click two tabs, New Folder) | - |
| 6 | Spaces: own logins; make a second Space and swipe to it | Live (New Space form filled in with "Work" and a colour) + clip (two-finger swipe). Skipped Space: clip only | "Invert mouse Space switching" if the swipe feels backwards, Settings > General |
| 7 | Drag a tab to the sidebar edge to move it to another Space | Live with 2+ Spaces, else clip | - |
| 8 | Customize a Space | Live (opens Customize on the new Space) | Per-Space text colour toggle, in Customize |
| 9 | Ctrl+Tab recent tabs | Live (opens 2 sample tabs if fewer than 2) | - |
| 10 | Peek: a link to another site from a pinned tab or Favorite opens in Peek | Live from a Favorite if there is one, else clip | - |
| 11 | Pathfinder | Staged: a bundled "You need access" page and the real Pathfinder popup naming the second Space; Switch plays the animation only. One Space: skipped. First-time tip later | "Enable Pathfinder" on (default), and either "Check access across profiles" on or a rule added, Settings > Links. Without one of the two, Pathfinder never fires |
| 12 | Settings and remappable shortcuts, Cmd+, | Live (opens Settings) | - |

Three chapters (Tabs 1-5, Spaces 6-9, Power tools 10-12).

First-time tips after the tour (both tracks, each once): Pathfinder,
auto-archive (first archived tab), Peek (first peek).

### Track: I've used Arc

Only the differences, each one step:

1. Spaces are real profiles: separate cookie jars, not shared logins.
   Pathfinder sends links to the Space that can open them. Staged
   Pathfinder popup; setup line as in Full step 12.
2. Moving a tab to another Space: drag it to the sidebar edge and hold.
   Clip.
3. Pinned tabs scroll with the list (pinned = never archived). Setup line
   for "Archive tabs after".
4. Command bar and shortcut differences (short table of the ones that
   differ from Arc's defaults; link to the Shortcuts pane).
5. Where things are: Settings window, Archived tabs.

Final card: "Want the full tour? Help > Take the Tour."

### Track: Leave me alone

No tour. One quiet toast after the first page load, 4 s:
"Tour anytime: Help > Take the Tour." Shown once.

## 3. Always reachable later

- Help menu: "Take the Tour", "What's different from Arc".
- Command bar command "Tour" (both tracks).
- Settings > General: "Show tour again".

## 4. State

- Local state pref `xenon.onboarding` (JSON): `{track, tips}`.
  Browser-wide, not per profile.
- Quit mid-tour: the tour ends, it is never resumed.
- Not shown in private windows or guest.
- Standalone: NSUserDefaults key `XNOnboarding`.

## 5. Files

- `src/xn_welcome.mm`, `xn_welcome.h`: new last page, `tour` choice.
- `src/xn_welcome_default.{h,mm}`: N-choice picker.
- `src/xn_tour.{h,mm}` (new): controller, steps, callout view, clip player
  (AVPlayerLayer, muted, looping), setup line with "Open Settings".
- `src/xn_pathfinder_popup.{h,mm}`: demo mode (sample data, Switch only
  animates). Bundled access-denied page in `src/resources/tour/`.
- `src/resources/tour/*.mp4`: clips (swipe, edge drag, archive, peek).
- `src/xn_browser_window_controller.mm`: anchor protocol, action hooks
  (sidebar hidden / shown, command bar opened, folder made, Space created,
  space switched, tab pinned, tab moved to another
  Space by edge drag, folder made, Ctrl+Tab switcher shown, peek opened).
- `src/chromium/xn_welcome_install.mm` / `xn_chromium_window.mm`: start the
  tour after the welcome, pref storage.
- `src/xn_commands.h`, menus: "Take the Tour".

## 6. Tests (quiet mode, Testing Display only)

- Standalone `--uitest`: `TestWelcomeTourPage` (three choices, early close =
  None), `TestTourSteps` (each track's steps advance by Next and by action;
  missing anchor fallback; Skip ends it).
- Selftest phase `onboarding`: welcome -> Full track in the real window,
  callouts anchored inside the window bounds, pref written.
- Snapshot each callout light and dark.

## Open questions

1. Clips: record once per release, or render from the standalone build in
   CI?
2. Arc-track step list: anything to add or drop?
3. Toast for "Leave me alone": keep or drop?
