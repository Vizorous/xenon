# A smaller Xenon with the same UI

**Replace whole implementations that repeat the same job.** Start with the two tab engines, the two ways of building a sidebar page, and the seven Settings panes. Keep the AppKit views that produce Xenon’s look. Change how they get their data, build their controls and respond to actions.

**Design target — 5,000 fewer lines, from 56,338 to 51,338 (8.9%).** Current sizes are measured. Replacement budgets are planning targets. Settings, sidebar, window host and tab engine account for 3,750 of the proposed cuts. There is no measured saving or speedup yet. Keep going below the target wherever another implementation can be removed without making the remaining code harder to follow.

## Where the lines should come out

“Now” counts the entire area. “Selected” counts the blocks listed at the end. “Replacement budget” includes all code kept in those blocks plus any new code needed to replace them. The common controls can grow by 100 lines so their callers can delete repeated setup.

| Area | Now | Selected | Replacement budget | Net cut | Goal |
|---|---:|---:|---:|---:|---:|
| Engine | 7,555 | 2,688 | 1,838 | 850 | 6,705 |
| Host | 7,347 | 3,151 | 2,301 | 850 | 6,497 |
| Sidebar | 6,222 | 3,182 | 2,232 | 950 | 5,272 |
| Settings | 6,382 | 3,636 | 2,536 | 1,100 | 5,282 |
| Commands | 2,585 | 1,417 | 1,067 | 350 | 2,235 |
| Controls | 3,531 | 1,626 | 1,726 | -100 | 3,631 |
| Toolbar | 3,677 | 2,320 | 1,920 | 400 | 3,277 |
| Overlays | 4,814 | 1,721 | 1,421 | 300 | 4,514 |
| Customize | 8,243 | 2,191 | 1,891 | 300 | 7,943 |
| Other | 5,982 | 0 | 0 | 0 | 5,982 |
| **Total** | **56,338** | **21,932** | **16,932** | **5,000** | **51,338** |

The [source ranges](#source-ranges) at the end let a reviewer challenge each budget. The 34,406 lines outside those ranges carry no assumed saving. Count changes there too. If a 300-line feature moves into a new 320-line helper, the cost went **up 20**. Do not count fewer comments, shorter names, packed statements, generated code, excluded tests or moves between targets as a win.

## What the finished browser should look like inside

| Keep one of these | It owns | Remove from its callers |
|---|---|---|
| Profile data per regular profile | Ordered saved items, favorite homes, folders, archive, item lookup and writes | Direct edits to shared arrays and repeated validation |
| Window’s view of a Space | Which rows belong here, loaded pages, selection, recency, live values | A second editable tab list in the engine |
| Chromium or standalone page provider | Open, close, navigate, observe, load an icon or thumbnail | Pin, favorite, archive, ordering and close-fallback rules |
| Window host | Requested Space, interactive member, visible page and pending switch | Model methods that forward window operations |
| Window controller | One set of controls, active bindings, focus, transient UI and animation | Separate watchers and lifecycle logic in each popup |
| Command and setting definitions | Labels, identifiers, defaults, enabled rules and actions | Per-menu key maps and per-pane control wiring |

Use the existing common Objective-C++ target. The shared implementation must build in standalone without linking Chromium. Keep Chromium types behind the existing bridge. Keep one real visible window, hidden per-profile proxies, independent private windows and live background Spaces. The [approved shell behavior](xenon-shell-plan.md) and [UI decisions](xenon-decisions.md) remain the reference.

Two examples show the change in direction.

- **A page changes its title.** Chromium identifies the page → its Space updates one row → the visible row and, if active, the toolbar update. No registry read, table diff, archive rebuild or strip sort.
- **A user pins a tab.** Menu, shortcut and drag all request the same move → the shared tab code validates and applies it once → the table moves the existing row → Chromium adjusts loaded page order after its observer returns. Standalone runs the same move with a fake page.

## 1. Replace the second browser model with a fake page provider

**Problem.** `standalone/xn_mock_engine.mm` has its own pinning, favorites, history, archiving and tab movement. The attached implementation does those jobs again in `chromium/xn_chromium_browser_model.mm`. They already disagree. The mock rejects a pinned manual archive at line 495, the bridge at 2345 checks only for a favorite, and menu validation also rejects New Tab. A passing mock test can therefore miss a real bug.

**Build one implementation.** Put the plain saved-item types and ordered collection operations in the common target. Keep `XNProfileState` responsible for reading and writing those records. Give standalone the same collection backed by memory. Evolve `XNSpaceStore` into the single writer of displayed rows. Keep its public reads and existing notification names during conversion.

| Operation | Shared behavior | Only the provider does this |
|---|---|---|
| Open or select | Resolve the owner and row, handle an unloaded item, update selection on acceptance | Create or activate a page, report its identity |
| Pin or move | Check eligibility, calculate destination once, update order and emit one move | Reorder loaded pages after Chromium callbacks finish |
| Convert to favorite | Reuse item ID, clear pin and folder, enforce 12 tiles, preserve the home URL | Keep the existing page alive in the source window |
| Close or archive | Decide whether the row stays unloaded, becomes archived or disappears. Choose the fallback once. | Request close and report refused, cancelled, detached or deleted |
| Navigate | Keep visible URL separate from committed URL. Save only committed values. | Read real history and page state, or simulate them in standalone |

Use **one ordered collection plus one ID lookup** per profile. The lookup points at the same records. It never owns another ordering. Each window keeps a live page association and stable row objects. Give mock rows stable local IDs. Keep distinct tabs with identical URLs. An open favorite in two windows shares a home and has two independent live pages.

**Remove these implementations together**

- Replace the mock’s event construction and tab rules at 353–523 and 539–991 with calls to the shared implementation. Keep fixtures, fake loads, cookies, media and command recording. A mock may refuse an operation its provider cannot perform.
- Retire the bridge’s `structureSignature`, before/after list comparisons, repeated owner searches, parallel archive arrays and broad refresh after a registry edit. Retain one reconstruction path for first load, unsupported Chromium changes and recovery.
- Replace the two event builders and the all-fields `XNSpaceEvent` bag with named store operations for row values, selection, membership and services. A change can carry multiple affected IDs. Update state synchronously, merge draws before display. Do not copy the full array per getter.
- Reduce the 78 instance methods declared across `XNSpaceEngine` and `XNBrowserModelProtocol`. Window switching goes to the host, settings to the relevant preference owner and menu actions to commands. Remove forwarding methods after their last caller changes. A row needs its data and click actions.

**Hard case — archive.** Mark a request before calling Chromium because deletion can be synchronous. Commit only on confirmed deletion. Refusal or Stay clears the request. A later ordinary close must not archive that page. An unloaded row can be archived directly. Keep a separate blank page when needed to preserve the final window. Do not archive a page merely detached for transfer. Use a stable archive handle in the menu, since another window can change the order while it is open. See `chrome/browser/ui/tabs/tab_strip_model.cc:4199–4240, 4387–4406` under `build/src/`.

**Do not merge** the recent-tab switcher and close fallback into one list. The switcher can include visited favorites and restored rows. Close fallback selects a loaded ordinary row from recent history. Share the bookkeeping and keep the two eligibility rules.

## 2. Build one sidebar page and reuse it during a swipe

**Problem.** `xn_sidebar_view.mm` builds the current page in pieces at 3185–3391 and 3458–3730. At 3822–3917 it builds a second version for the neighboring Space. They already share `XNTabList`. They still assemble the header, favorite grid, empty view and margins separately. The neighboring list even receives a hard-coded nil selected favorite. The cache then builds a string containing every row to detect stale previews.

**Replacement.** Give a sidebar page exactly three children, the favorite area, header and existing virtualized list. Construct those children once. Bind a page to one store and one interaction mode. The window controls, footer, pointer shields and drag overlay stay on the sidebar.

1. Make the live page use the same builder as a preview. Apply the same selected favorite, collapsed pins, media, scroll position policy, width and appearance to both. Keep any intentional preview differences as explicit inputs.
2. Keep the current page and at most the two adjacent pages. A preview cannot receive clicks, keyboard focus, accessibility focus or command dispatch. Only the active page can issue actions.
3. On landing, promote the incoming page, demote the outgoing page and update focus. When a row is reused, clear hover, press, old callbacks, accessibility values and media state. Resolve the current owner at click time. A drag retains its original source.
4. Replace the string fingerprint with store identity, sidebar revision, width, scale and appearance. Increment the revision on any change visible in a preview. A progress-bar tick alone does not invalidate a sidebar.

**Remove** `xn_buildFavoritesViewForSpace:`, separate preview constraints, copied favorite layout, `XNNeighbourPageFingerprint` and the rebuild of the page that just slid in. Keep one favorite grid implementation for zero, partial and full rows. Preserve hidden favorites in private windows.

### Remove the second calculation of every move

Today the list rebuilds item wrappers, creates old and new index maps and computes a longest increasing subsequence at 2513–2660. Drag separately walks all rows and constructs every gap at 5058–5129. Keyboard navigation creates another list.

Use the shared engine’s accepted edits directly. The table needs only an ordered list of row IDs, stable IDs for the separator and New Tab, section ranges and a row lookup. Convert a normal move to one table move. Capture the existing row for the pin animation before applying the edit. Recompute the visible pinned section when collapsed selection changes. Use the same order for VoiceOver, keyboard focus and drop placement.

For drag, use the pointer’s nearest table row, its two edges and section boundaries. Resolve the destination by the item **after** the gap. Keep earlier-gap tie breaking, empty-section targets and no-op gaps. A local drop and a remote drop use the same calculation. A separate favorite-grid calculation still handles two dimensions.

Delete the general move solver only when multi-row edits also preserve the unaffected views. For a bulk reorder, replay the ordered edits from the collection. Reserve a full reload for a genuinely new page or recovery. Keep autoscroll, drag lift, glow, ghost, pin animation and the existing virtualized row count.

## 3. Replace independent switch, preview and input lifecycles

**Problem.** The sidebar commits an index, the controller forwards it, the model translates it back to a Space ID and the host decides if it can show that Space. Meanwhile the toolbar and sidebar have independent preview timers. Rebinding calls reload in the child setters and again in the controller.

**Fix.** Pass a stable destination ID to the host once. The existing swap token identifies the request. All progress updates use that same request. Bind a single preview record containing the sidebar page, toolbar contents and empty-state values. One idle task prepares a missing neighbor at a time. A frame callback for an old token has no effect.

| Moment | Single owner action | What disappears |
|---|---|---|
| Start or reverse | Host chooses the destination and wakes its page. The sidebar supplies progress. | Engine slide forwarding and repeated registry position lookups |
| During swipe | Controller applies progress to both panels, empty state, glass tint and page fade. | Separate guesses about current progress |
| Land | Host hands off interaction. Controller attaches observers and draws once. Hold the opaque cover until the destination is ready. | Child setter reloads, repeated page construction and competing completion callbacks |
| Cancel or delete target | Host invalidates the request. Restore the surviving original page and its focus. | Cleanup spread between timer callbacks and view reloads |

Keep the requested, bound and visible member distinct while a page loads. The host can delay a swap under a held mouse button. Never commit profile deletion on animation completion alone. All affected hosts must have a safe destination and the registry must still allow removal.

**Fold input monitoring into the window.** Use the existing event interceptor to route overlay dismissal, key holds, sidebar hover and traffic-light hover to the relevant visible control. Share one pointer sample when the hidden sidebar and fullscreen bar both need polling. Stop polling when neither needs it. Keep native tracking areas, nested menu tracking and any required separate event mask. No global monitor.

Keep the proxies in `chromium/xn_shared_window.mm`. They preserve Chromium’s mapping back to its Browser, focus, native sheets and fullscreen. One Browser shared across different profiles would break isolation.

## 4. Make Settings describe fields instead of rebuilding screens

**Problem.** Seven panes already use `FormRow`, `GroupCard` and `WrapPane`. They still construct controls, wire actions, find values again on refresh and keep parallel arrays of controls. The privacy pane declares `PrivacyToggle.needsServices` at `xn_settings_panes.mm:401–405`, then repeats the list of keys that need services in `refreshValues` at 531–541.

**Use that existing privacy list as the first conversion.** Keep a small typed row definition in the source with the field ID, visible title, control kind, optional accessibility text, choice values and enable rule. One builder creates the native control. One refresh loop reads the value and managed status from the appropriate owner. One action takes the field ID and typed value back to that owner. No new file format, runtime selector strings or external UI framework.

For example, the definition for Extension Proxy already gives its title and dependency. Reuse that same entry when drawing the switch and when deciding if it is enabled. Re-enabling services must restore the stored preference. Disabling a control must never write a false value.

| Screen | Replace | Preserve |
|---|---|---|
| General and Privacy | Repeated toggle setup, parallel refresh logic and one-method-per-switch handlers | Default browser check, errors, policy, screen reader names, service dependencies |
| Appearance | Five arrays for names, styles, sliders and move buttons. Use one row object keyed by Space ID. | Reorder while editing, first and last move rules, name validation, 0.75 slider detent and disabled intensity for None |
| Profiles | Reuse the name and icon form, list card and settings rows. Return the profile just created instead of looking up the last registry entry. | Profile display overrides, separate search engine IDs, managed settings, folder picker, private restrictions and destructive confirmation |
| Shortcuts | Keep row data and let the table request visible views. Delete the second array of prebuilt views and dictionaries of live controls. | Recorder and selected command ID live outside reusable cells. Restore focus after scrolling. Keep category headers, priority, conflicts and read-only entries. |
| Links | Give the rules table the same list container and reusable cells. Edit the rule by its ID, including during filtering. | First-match order, drag policy while filtered, URL tester, profile targeting, import and export |
| Advanced | Use the same field, button and confirmation helpers. | Exact reset scope, feedback, links and browser commands |

**List cards.** Profiles, Links and Shortcuts need a scroll view, a table, insets, an empty state and a footer. Build that container once. Leave each table’s row content and selection policy with the pane. Never turn the Pathfinder editor or shortcut recorder into a generic text field.

**Updates.** Replace broad pane invalidation in `xn_settings_window.mm:590–645` with explicit changes for Space list, appearance, profile fields, shortcuts and browser preferences. Refresh a visible affected row in place. A hidden pane reads the latest value when shown. An asynchronous answer must match both the selected profile ID and the request number. Preserve the 720-point pane width, minimum 30-point row, wrapping, saved window position, adaptive height and transition timing.

**Remove** the extra registry notification for profile creation, the Pathfinder editor’s string-based registry observer, redundant parallel controls and repeated panel plumbing for file import and export. The common file picker returns a URL. Each format retains its own parser, validation and error message.

## 5. Define each command once, then list where it appears

**Problem.** New Tab appears in the shortcut registry, standalone menus, toolbar menu, default-key switch, browser-command conversion, accelerator mapping and Chromium callback switch. A changed shortcut can have different labels or behavior in different menus.

**Fix.** Extend the existing `XNShortcutCommand` definition for actions shared with menus. Keep the stable ID, default combo, category, action and optional argument. Add the browser command and an enable rule where applicable. Keep overrides in `XNShortcutStore`. Keep one Chromium-only table mapping browser commands to Chromium IDs, including aliases. UI-only actions need no Chromium ID.

| For New Tab | Value or rule |
|---|---|
| Stored ID and default | `tab.new`, ⌘T, editable |
| AppKit action | `newTab:` on the current window controller |
| Chromium input | `IDC_NEW_TAB` opens the same command bar. Do not dispatch it back to Chromium. |
| Menu placements | File menu, standalone app menu and toolbar menu reference this ID. Keep each menu’s ordering and punctuation. |
| Visible result | Show the command bar once. No page exists until the user accepts. Escape creates nothing. |

Derive the title, key equivalent, disabled state and action from the same entry wherever possible. Keep custom menu views for zoom, dynamic archive entries and Space names. Generate numbered items from a range. Keep the difference between tab 9, Space 9 and other numbered selections.

**Delete** the temporary menu in `WithShortcut`, the per-menu custom shortcut test in `BrowserItem`, duplicated default keys in `DefaultKeyFor` and the repeated one-line forwarding cases. Keep one explicit escape path for commands Chromium still owns. Respect Peek’s first chance at Close, Find and navigation, the shortcut recorder, website priority, macOS reserved keys and Control-Tab’s recent-tab behavior.

Before deleting a mapping, compare all menus for default, reassigned, cleared and reset shortcuts, including after Helium reactivates a window. One physical key press must invoke exactly one action.

## 6. Use a few AppKit components everywhere

The shared control budget allows a **net addition of 100 lines**. Make room by reusing existing helpers in `xn_controls`, `xn_views` and `xn_settings_support.h`. Charge common code here even when it first appears in a feature file.

| Repeated work | Keep one implementation | Keep separate |
|---|---|---|
| Horizontal and vertical stacks, edge constraints and row heights | Move the identical stack construction from toolbar and Settings to the existing common helpers. Use `XNPinEdges` for four matching edges. | Different priorities, fitting sizes, custom drawing and animated constraints |
| Icon actions | Extend `XNIconButton` construction with a meaningful label, optional help, diameter and tint. Derive the tooltip where identical. | Animated symbol replacement, download ring and extension badges |
| Hover, press, drag arming | Keep the reset and press behavior in `XNBoxView`. Share the distance check and single cancellation of click tracking. | Ghost rows, child media controls, right-click and inactive-window behavior |
| Repeated animation setup | A small function owns a common-mode timer, elapsed time, invalidation and owner lifetime. Use it only for matching loops. | Physics, easing, delayed dismissal, renderer waiters and reduced motion |
| Simple getters | Use synthesized properties when the backing variable, ownership and lifecycle match. | Lazy values, custom accessors, weak references, inherited methods, C++ ownership and access needed by tests |

The scan found 310 methods whose whole body returns one instance variable, occupying 704 lines. Only 128 return the matching underscored variable, occupying 312 lines. Check declarations and ownership individually. These counts overlap the table above. They are **not extra savings**.

### Toolbar, downloads and search

Use one native popover list for extensions and downloads. It owns the header, four-point row spacing, twelve-point header and footer gaps, row width, live update and footer action. Each feature supplies an ordered list of IDs and configures its own row. Resolve the ID again on click so a completed download or removed extension cannot redirect an action.

Remove the repeated stack assembly at `xn_toolbar_bubble_view.mm:1648–1656` and 1840–1848. Replace separate padding, sizing and replacement paths with the existing `XNPopoverContent`. Keep extension pin order and three-button limit. Keep unknown-size progress, aggregate bytes, completed-but-unseen badges, Finder, cancellation and real Chromium popup anchors.

Use a single result presenter for `xn_command_bar.mm:649–665` and 831–844. Standalone supplies local matches. Chromium supplies provider matches. Merge commands, cap at six, bind or clear rows and reset selection once. Remove the duplicate limit at `chromium/xn_chromium_autocomplete.mm:50`. A row retains its provider identity even when a command is inserted above it. Only an explicit command selection opens Delete Space. With no provider result, Return still accepts ordinary typed input.

Keep the toolbar’s inline URL editor distinct from the command bar. Reuse field setup, caret color restoration and artwork loading. Preserve marked text and composition, selection after inline completion, drag selection, dictation, deletion, Escape, switch-to-tab and Chromium’s history learning.

## 7. Share how temporary UI is presented

**Problem.** Find, permission requests, Pathfinder, Peek, the tab switcher and the command bar repeat some combination of positioning, event filtering, dismissal and interrupted animation cleanup. Their decisions differ.

**Fix.** The window owns a small list of currently presented views. Each entry records the originating member, view, anchor, input policy, previous responder if applicable and one close callback. Allow simultaneous entries where they work today. Do not introduce a single global popup slot. Keep AppKit popovers and sheets native.

| UI | Common host handles | Feature must keep |
|---|---|---|
| Find | Install, resize, remove and restore focus | Match counts, next and previous, avoid the active result, rebind to the right Browser |
| Pathfinder | Anchor, outside click, Escape and expiry | Never steal typing focus. Check the navigation is still current. Keep Switch, Never and Undo. |
| Permissions | Placement, blocking backdrop and teardown | Quiet indicator, standard and element prompts, OS permission steps and exactly one response |
| Peek | Overlay order, frame updates and interruption cleanup | Its own page, blur, transform, promotion, navigation and restoration when switching back |
| Tab switcher | Key release, cancellation and cleanup | Quick release without a panel, held preview, up to six cards and late thumbnail rejection |
| Command bar | Attachment, outside click and focus restoration | Input session, default action, inline completion and dismiss-before-close behavior |

When closing, remove the entry before invoking its callback. Only the current presentation may restore focus or remove its backing layer. An old completion cannot close a newer view. Keep one path for each shared operation and delete the corresponding per-feature monitor, observer or timer only after its input and lifetime behavior match.

## 8. Share color calculations while keeping every rendering mode

- `xn_dialogs.mm:619–709` and `xn_space_pattern.mm:510–583` both implement linear sRGB and OKLab conversions and gamut checks. Keep one double-precision implementation. Keep picker hue and chroma, appearance adaptation, alpha and the original iteration limits as separate inputs. Compare saturated, grayscale and boundary values before deleting either copy.
- A single Space appearance edit takes old appearance, selected pattern, explicit shuffle and intensity. Both Customize and Settings use the result. Preserve seed zero, selected default color, dark-mode adaptation, cancel and live feedback. Persist the chosen source value, never a display-only transformation.
- Use one set of swatch data for drawing and choosing a preset. Keep keyboard navigation, focus rings, hover scaling, multi-point editing and color-disc gestures. Use the existing icon picker in all icon buttons and keep emoji variants, symbol fallback, search and recents.
- Describe welcome steps together with title, subtitle, action title and content. Delete the parallel step switches in `xn_welcome_view.mm:854–880`. Reuse the privacy setting IDs while retaining onboarding’s own text, commit point, animation, sound and Back behavior.

Keep both legacy tiled patterns and seeded images, the custom glass fallback, the welcome artwork and picker precision. Removing one renderer or replacing live glass with a static image would change existing profiles or the UI.

## Where to cut further after the first replacements

Once the main changes work, look for code that has lost its last caller. These opportunities carry no extra line credit until measured.

1. **Remove rebuilt extension descriptions.** The toolbar constructs an array of every visible action property in `extensionSignature`, compares it and constructs it again on reload. Publish a changed action ID from the service for ordinary updates. Compare the displayed fields once in the store. Only add, remove, pin and initial load need a new order. Preserve tab-specific badge, enabled state, icon changes and extension shutdown. Then delete the toolbar signature and the full menu replacement for one changed badge.
2. **Share popup anchor setup.** `chromium/xn_chromium_services.mm:251–289` creates two variations of the same hidden Views anchor. Use one creation helper for the three existing slots. Keep the location, app menu and extension anchors distinct. The extension callback must read the latest action ID and survive the action being removed.
3. **Remove the second profile lookup.** Settings and Pathfinder both need profile identity and display metadata. Share lookup by profile directory in the registry. Keep separate list ordering and eligibility. Pathfinder must still see eligible unloaded profiles, omit excluded ones and check access in the correct profile. Settings must still show the registry order.
4. **Delete transitional APIs in batches.** After the last view consumes row IDs, search the common headers, gallery, standalone, attached tests, patch hooks, responder selectors and accessibility actions for index-based commands. Remove unused declarations, implementations, test adapters and callback fields together. Do the same for preview-only constructors and per-pane control arrays. Keep a typed way for tests to inspect the same visible controls.
5. **Challenge the common helpers too.** If only one caller remains, inline the helper when that removes code. If a helper has one branch per screen, keep only its common layout and move the unique behavior to that screen. Recount both the helper and its callers after every pass.

## Order of work

| Step | Replace in one change | Evidence before removing the old implementation |
|---|---|---|
| 1 | Shared controls, then one General card, one Privacy group and the toolbar list footer | Show the same controls and accessibility tree. Count helper cost and caller savings together before converting the other panes. |
| 2 | Shared tab rules and fake provider | Run identical command sequences in standalone and Chromium. Compare ordered IDs, visible values, favorites, archive, focus and stored records after each action. |
| 3 | Direct row updates, movement and drag | Compare against an independent reconstruction. Run pinned, collapsed, empty, 12-favorite, duplicate URL, close cancellation and multi-window cases. |
| 4 | One sidebar page, preview scheduling and switch ownership | Compare both directions halfway through a swipe, after a reversal and after landing. Exercise a target removed during transition. |
| 5 | Command definitions, remaining Settings screens and profile creation | Compare every menu’s title, shortcut, enabled state and result. Edit a Space during reorder. Change selected profile while its settings load. |
| 6 | Popovers, overlays and appearance helpers | Check input routing, actual page anchors, permission outcomes, color values, saved seed and screenshots. |
| 7 | Delete the last unused declarations, forwarding methods, old builders and comparison-only branches | Build standalone, gallery, attached and feature-off configurations. Inspect target manifests and patch parity. Record the final source delta. |

Keep the old implementation as a test reference only during conversion. Remove it as soon as the replacement passes the same cases. Do not leave permanent old/new switches. Preserve every public feature, including standalone-only ones. When two paths genuinely have different jobs, keep the smallest explicit difference.

### Checks for every change

- **UI.** Compare the same fixture, OS, size, scale and appearance. Include minimum 820×560, normal and fullscreen windows, light and dark, reduced motion, older glass fallback, long titles and an empty Space. Check geometry, fonts, contrast, masks, hit areas, cursor, keyboard and VoiceOver order. Inspect live glass and animation frames separately from static captures.
- **Window and data.** One native window per host. Background audio and downloads continue. A hidden Space cannot steal focus. Same-profile transfers retain the page. Cross-profile moves reopen the URL with independent cookies. Test last window versus quit, restore, malformed state, cancelled archive, delayed write and interrupted migration. Preserve all old data formats. See [the detailed state and cancellation cases](xenon-architecture-refactor-codex.md).
- **Interaction.** Test tab close while Peek is open, Escape during recording, typing through an input method, a permission request during a switch, cancelling a destructive sheet, a background download finishing while its list is open and deleting a Space with two windows. Check both action result and which view receives the next keystroke.
- **Performance.** Use 10, 200 and 2,000 tabs. Record median and 95th-percentile duration, allocations and peak memory for a background title burst, select, pin, drag, open Settings and switch Spaces. Count structural passes, rows visited and draws. A title-only burst must cause no strip sort. A selection must keep unrelated cells. A completed switch draws each bound control once before later page events. Avoid a smaller implementation that makes normal interaction slower.
- **Existing tests.** Extend the incremental comparison in `chromium/xn_selftest.mm` and keep standalone `xn_ui_tests.mm` coverage. Run the quiet suite, including `shared-slide`, `shared-frames`, `shared-close`, `shared-fs`, `crosswindow`, `favorites`, `archive`, `tab-switcher`, `settings`, `shortcuts`, `profiles`, `customize`, `permissions`, `pepc`, `peek`, `find`, `downloads`, `pathfinder`, persistence, migration and `helium-compat`. Verify phase completion and actual failure counts.
- **Execution.** Follow [project test rules](../AGENTS.md). Use Testing Display only, explicit in-bounds placement, background launch, quiet input, placement verification and the required standalone watchdog. Stop on misplaced windows. Full mode requires separate approval while the owner is away. This document involved no build, test launch or source edits.

## Source ranges

Baseline commit `785a25c`, `patches/xenon/xenon-ui.patch` blob `5dd4cdd5be`. Source paths below are relative to `build/src/chrome/browser/ui/cocoa/xenon/`. The 103 counted files matched the patch at review time. This snapshot supersedes the line counts in the earlier reviews.

Count physical lines of top-level `.h`, `.mm` and `.cc` files here and in `chromium/`, excluding filenames containing `test`, plus the two `standalone/xn_mock_engine` files. This includes comments and blanks. As a cross-check, 45,846 lines remain after excluding blank lines and lines starting with `//` after whitespace. Report both counts. Add any replacement source, templates or generated implementations outside that list to the comparison. Keep generated catalogs, tests and upstream Chromium separate. The 5,000-line goal includes standalone savings. Report the shared and Chromium change separately so a smaller mock cannot conceal a larger browser.

<details>
<summary>Exact replacement boundaries, inclusive. These are review areas, not instructions to delete every line.</summary>

| Area | File | Lines | Count |
|---|---|---|---:|
| Engine | `chromium/xn_chromium_browser_model.mm` | 618-651, 708-769, 856-1006, 1203-1462, 1553-1602, 1864-1892, 1999-2030, 2053-2215, 2280-2566, 2587-2657, 2684-3020 | 1,476 |
| Engine | `standalone/xn_mock_engine.mm` | 353-523, 539-991, 1025-1046 | 646 |
| Engine | `xn_browser_model.h` | 343-474 | 132 |
| Engine | `xn_space_engine.h` | Whole file | 199 |
| Engine | `xn_space_store.h` | Whole file | 117 |
| Engine | `xn_space_store.mm` | Whole file | 118 |
| Host | `xn_browser_window_controller.mm` | 690-859, 909-1087, 1187-1468, 1520-1845, 1846-2297, 2316-2443, 2628-2837, 2913-3209, 3210-3341, 3713-4021, 4059-4122, 4178-4429 | 2,801 |
| Host | `chromium/xn_window_host.mm` | 692-771, 1089-1136, 1256-1352, 1739-1863 | 350 |
| Sidebar | `xn_sidebar_view.mm` | 453-1059, 2062-2110, 2511-2750, 2880-2913, 3185-3391, 3458-3730, 3822-4119, 4445-5497, 5499-5744, 5764-5938 | 3,182 |
| Settings | `xn_settings_panes.mm` | 29-364, 397-723 | 663 |
| Settings | `xn_settings_profiles.mm` | 131-911 | 781 |
| Settings | `xn_settings_shortcuts.mm` | 167-604, 730-930 | 639 |
| Settings | `xn_settings_pathfinder_view.mm` | 100-752, 804-913 | 763 |
| Settings | `xn_settings_window.mm` | 366-647, 688-761 | 356 |
| Settings | `xn_settings_support.h` | Whole file | 136 |
| Settings | `xn_settings_panes.h` | Whole file | 195 |
| Settings | `chromium/xn_chromium_profiles.mm` | 149-251 | 103 |
| Commands | `xn_commands.mm` | Whole file | 561 |
| Commands | `xn_commands.h` | Whole file | 155 |
| Commands | `xn_shortcuts.mm` | 450-694, 915-1119, 1122-1325 | 654 |
| Commands | `chromium/xn_chromium_shortcuts.mm` | 22-42, 83-108 | 47 |
| Controls | `xn_controls.mm` | Whole file | 299 |
| Controls | `xn_views.mm` | 153-427, 1278-1648, 2024-2285 | 908 |
| Controls | `xn_theme.mm` | Whole file | 419 |
| Toolbar | `xn_toolbar_bubble_view.mm` | 39-93, 167-385, 517-949, 950-1387, 1410-1899 | 1,635 |
| Toolbar | `xn_command_bar.mm` | 92-292, 370-539, 608-921 | 685 |
| Overlays | `xn_tab_switcher.mm` | 73-162, 309-424 | 206 |
| Overlays | `xn_permission_prompt_view.mm` | 31-409 | 379 |
| Overlays | `xn_pathfinder_popup.mm` | 45-349 | 305 |
| Overlays | `xn_find_bar_view.mm` | Whole file | 280 |
| Overlays | `xn_link_peek_view.mm` | 30-199, 407-506 | 270 |
| Overlays | `chromium/xn_chromium_permission_prompt.mm` | 121-292, 296-376, 520-547 | 281 |
| Customize | `xn_dialogs.mm` | 50-592, 619-709, 842-1045, 1094-1119, 1741-2018, 2037-2090, 2448-2816 | 1,565 |
| Customize | `xn_space_pattern.mm` | 510-583, 811-858, 1058-1088 | 153 |
| Customize | `xn_icon_picker.mm` | 202-410 | 209 |
| Customize | `xn_welcome_view.mm` | 606-842, 854-880 | 264 |

</details>

<details>
<summary>Whole-file groups used for the first table</summary>

- **Engine** — `chromium/xn_chromium_browser_model`, `chromium/xn_profile_state`, `standalone/xn_mock_engine`, `xn_browser_model`, `xn_space_engine`, `xn_space_store`
- **Host** — `chromium/xn_window_host`, `xn_browser_window_controller`, `xn_shell_state`
- **Sidebar** — `xn_sidebar_view`
- **Settings** — `chromium/xn_chromium_profiles`, `chromium/xn_helium_settings`, `chromium/xn_space_registry`, `xn_settings_pane`, `xn_settings_panes`, `xn_settings_pathfinder_view`, `xn_settings_profiles`, `xn_settings_shortcuts`, `xn_settings_support`, `xn_settings_window`
- **Commands** — `chromium/xn_chromium_shortcuts`, `xn_commands`, `xn_shortcuts`
- **Controls** — `xn_controls`, `xn_theme`, `xn_views`
- **Toolbar** — `chromium/xn_chromium_autocomplete`, `xn_command_bar`, `xn_toolbar_bubble_view`
- **Overlays** — `chromium/xn_chromium_find_bar`, `chromium/xn_chromium_permission_prompt`, `chromium/xn_link_peek`, `xn_find_bar_view`, `xn_link_peek_view`, `xn_pathfinder_popup`, `xn_permission_prompt_view`, `xn_tab_switcher`
- **Customize** — `xn_dialogs`, `xn_icon_picker`, `xn_space_generator`, `xn_space_icon`, `xn_space_pattern`, `xn_welcome_view`
- **Other** — `chromium/xenon_anchor_hooks`, `chromium/xenon_feature`, `chromium/xenon_hooks`, `chromium/xenon_peek_hooks`, `chromium/xenon_permission_hooks`, `chromium/xenon_prefs`, `chromium/xn_browser_view_layout`, `chromium/xn_chromium_pathfinder`, `chromium/xn_chromium_services`, `chromium/xn_chromium_window`, `chromium/xn_shared_window`, `chromium/xn_tab_media`, `xn_mock_page_view`, `xn_pathfinder`

</details>
