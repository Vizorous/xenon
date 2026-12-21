# Xenon architecture refactor

**Make one tab change cost one tab update. Make one Space switch bind the UI once. Save a close only after Chromium accepts it.** These are the three changes I would build around.

Today Chromium tells Xenon which page changed. Xenon often throws away that detail, walks the tab strip, recreates the sidebar order, compares the result with the previous order and schedules a check of Chromium’s order. Even when the only change was a title.

The remedy is to change who can write each piece of state. Splitting the large files into smaller files would leave those walks in place.

**Where to start**

| Goal | Read first | Result to check |
|---|---|---|
| Protect saved tabs | §7, §2, §3 | A failed read or cancelled close leaves the last good data intact. |
| Reduce work on every update | §1, §5, §6 | A title edit and a drag step no longer visit every tab. |
| Keep the right Space active | §4, §5 | Reordering during a slide cannot redirect the switch. |
| Remove repeated logic | §8, §9 | One setting change or menu action reaches one decision point. |

Static review only. Failure cases and performance targets still need runtime checks. Paths start at `build/src/chrome/browser/ui/cocoa/xenon/`. **Bridge** means `chromium/xn_chromium_browser_model.mm`. **Controller** means `xn_browser_window_controller.mm`. Chromium paths starting with `chrome/` or `content/` are relative to `build/src/`.

## What should own what

| Owner | Only this owner changes | What other code gets |
|---|---|---|
| Chromium | Live pages, navigation, actual selection, close outcome, loading, audio, permissions | Page events and commands to request changes |
| `XNProfileState` | Stored items, their window assignment, pin order, favorite homes, folders and archive | Ordered, read-only records and lookup by item ID |
| `XNSpaceRegistry` | Space ID, profile directory, name, order and appearance for regular Spaces | A list of Spaces and the IDs and fields that changed |
| `XNSpaceStore` | The rows and tiles shown for **one window’s view of one Space**, displayed selection, recent-tab order and live UI values | Stable row objects and a description of what changed |
| `XNWindowHost` | Which Space is requested, bound to controls and showing a page | One switch in progress, shared by the sidebar, toolbar and page |
| AppKit views | Layout, hover, focus, animation and temporary edits | Actions against specific items |

Keep one visible native window per host, one shell and one live Chromium Browser per Space in that host. A second window on the same profile shares saved data but has its own selection and loaded pages. Hidden Spaces still receive events. Private windows keep their own temporary state. Keep the proxy windows in `chromium/xn_shared_window.mm` and the existing Chromium hook boundary. These are required by [the shell design](xenon-shell-plan.md).

## 1. Stop rebuilding the tab list for page changes

**Issue.** `XNTabStripObserver` knows the change type. At Bridge lines 286–342, insertions keep a list of pages but moves, removals and selections reach the next stage as the same empty list. A title change keeps its page pointer at 748–757, then enters the same rebuild. At 1213–1459 Xenon clears the page map, looks up stored items, rebuilds rows and tiles, hashes appearance and compares arrays of pointers. At 1553–1602 it constructs the reverse map again to check strip order.

The stored lookup at `chromium/xn_profile_state.mm:401–411` is a linear search. A pass over 2,000 loaded tabs matching 2,000 distinct stored tabs can make 2,001,000 ID comparisons. That describes one loop, not elapsed time.

**Fix.** Keep the change type all the way to the store. Use two paths.

| Input | Work allowed | UI result |
|---|---|---|
| Title, icon, loading, mute or playback | Resolve the existing row from the live page map. Read that page once. Update its saved fields only when committed values changed. | Update its visible row or tile. Touch the toolbar only for the displayed page. |
| Load fraction | Keep the direct progress callback. | Only the active loading bar changes. |
| Selection | Update previous and next selection, activity dates and history. Reattach the progress observer. | Change highlights, toolbar, empty state and focus. Keep other rows. |
| Insert, remove, reorder, pin, favorite or transfer | Apply the named edit synchronously. Recompute row order for the affected owner when necessary. | Send one structural change. Check strip order only if loaded row order could differ. |
| Initial load, unknown ownership, complex replacement or inconsistent mapping | Reconstruct from profile records and the live strip once. | Restore a consistent store and report why the fallback ran. |

Keep the existing deferred strip move. Chromium cannot be reordered inside its own observer. When Xenon moves a page, compare the resulting order with the requested order before scheduling another move. Keep structural updates synchronous so New Tab Below can immediately position the new tab.

For a queued page update, capture the item ID and a binding number. Resolve the live page again when draining. Discard a stale callback after a replacement, close or move. Never dereference an old page pointer from the queue. Preserve two URL values. The toolbar can show a pending URL while restore must use the last committed URL. A favorite’s saved home must survive navigation.

**Delete** `structureSignature`, its stored vector, the full-list comparison on page edits, and unconditional strip synchronization. Keep one reconstruction function for initial load and recovery. Replace the broad “any favorite changed” reload with the tile update already in `xn_sidebar_view.mm:3696–3710`.

**Proof.** Change one background tab’s title 100 times in one run-loop turn. After the burst settles, expect one page read, zero structural passes, zero strip-order checks and no active toolbar refresh. Repeat for a favorite and a hidden Space. Then replace the page while a favicon callback is pending.

## 2. Give saved items one writer and visible rows one writer

**Issue.** The arrays marked `readonly` in `chromium/xn_profile_state.h:143–155` are mutable. The bridge removes, inserts and reassigns items directly. `XNSpace` also exposes mutable arrays in `xn_browser_model.h:212–221`. The engine edits those arrays before sending the same Space and favorites through `emit:` to `XNSpaceStore.apply:`. A consumer can see new data before the event describing it.

**Fix.** Put insert, move, convert-to-favorite, unload, archive and remove operations on the existing profile state. Keep an ordered list and an ID lookup together. Only these operations mutate either. Build the lookup during restore. Preserve order from the list. Reject duplicate IDs across rows and favorites, even when the URLs differ. Two separate IDs may have identical URLs.

Let the bridge keep the live page association. Let the store keep the existing `XNTab` objects for display. Update those objects inside the store, then notify observers. Expose read-only collections without copying an entire array on every getter. Keep mutation on the UI thread. Pass only the affected IDs and changed fields. A full snapshot is needed at initial bind and recovery only.

**Identity rules**

- A saved row uses profile plus item ID. A live tile or page also needs the owning window because two windows can open the same favorite independently. Give temporary rows a local identity until attached.
- Same-profile drag keeps the item ID and transfers the existing page. Cross-profile drag creates a new item and opens its URL in the destination profile. Never transfer a live page across profiles. Keep the split-tab and private-window restrictions at Bridge lines 2875–3004.
- A pinned close leaves a dim unloaded row. A favorite close restores its home. Closing the last displayed ordinary tab can leave an empty Space. Chromium’s hidden placeholder page never becomes a visible row.
- Closing one window, closing the last window and quitting have different persistence rules. Preserve `windowGone` at Bridge lines 786–829. Never infer user deletion from shutdown removals.

**Example — turning a tab into a favorite.** Bridge 2150–2164 edits two arrays and posts a profile-wide change. Replace that with one profile operation taking the original owner, item ID and destination slot. Check capacity and eligibility before touching either list. Move the same record, clear its pin and folder, and publish one change. The source window keeps its live page and switches its highlight to the tile. Another window adds the tile at its home URL without taking the live page. If a thirteenth favorite is attempted, neither window changes.

**Delete** the engine’s parallel presentation arrays as each caller moves to the store, the two event builders at Bridge 624–650 and `standalone/xn_mock_engine.mm:405–417`, and owner searches through every member’s `allValues`. Replace the builders with store operations for the changes in §1. Keep the two different representations that matter, durable records and live display values.

## 3. Make archive follow the actual close

**Issue.** Bridge lines 2353–2398 remove every record before asking Chromium to close its page. Chromium can refuse a close at `chrome/browser/ui/tabs/tab_strip_model.cc:4199–4215` or defer it for a page dialog at 4387–4406. Xenon still adds the record to Recently Archived. A user who chooses Stay can have a live page and an archived copy. The next rebuild can also mistake the surviving page for a new item.

**Fix.** For an unloaded item, move the record immediately. For a loaded item, record the archive request against that specific live page and item **before** requesting close. The callback can run synchronously. Keep the original record until the outcome is known.

| Outcome | Action |
|---|---|
| Actual deletion reported by `XNTabStripObserver` | Consume the matching request once in `tabContentsClosed:`. Move the original record to the archive instead of applying ordinary deletion. |
| Close refused, user chooses Stay, page replaced or tab detached for transfer | Clear the request. Preserve the row and do not add an archive entry. Use `OnTabCloseCancelled` for refusal and the page’s `BeforeUnloadFired(false)` for cancelled unload. They cover different paths. |
| Window teardown or quit | Clear pending requests and honor the existing frozen-state rules. |
| Batch with mixed outcomes | Archive only confirmed items, preserve the original ordering rule and apply the 50-entry limit once in profile state. |

The cancellation hooks are in `chrome/browser/ui/tabs/tab_strip_model_observer.h:543` and `content/public/browser/web_contents_observer.h:868–874`. Observe only while a close is pending. Test refusal, Stay, then a later ordinary close of the same tab. That last close must not archive it.

**Last live page.** Bridge 1912–1948 sometimes keeps the final page as a hidden placeholder. That path never reports a deletion. For an archive request, first provide a separate blank placeholder if closing the page would destroy the window. Keep the original page selected until acceptance. On cancellation remove the spare. On success show the empty Space and exclude the placeholder from rows, history and saves. Keep this separate from an ordinary pinned close.

**Second issue.** Controller lines 3993–4021 put the archive array index in a menu tag. Another window can prepend a record while the menu is open. Bridge lines 2400–2410 then reopen whichever record now occupies that index, removing it before opening succeeds.

**Fix.** Bind the menu item to a stable archive entry and its profile. An in-memory handle is enough for an open menu. Revalidate membership on click, open the chosen entry, and consume it only after the new tab is accepted. A stale selection does nothing. Test two identical URLs with different titles and a second window archiving a third tab.

**Delete** `_archivedRecords` and the parallel index contract. Produce one display entry with a handle. Rebuild the archive menu only when the archive changes. `profileStateChanged:` at Bridge lines 862–884 currently reconstructs archive rows and decodes saved icons even for unrelated profile edits.

## 4. Give Space switching one owner

**Issue.** The sidebar stores an array position in `_animCommit`. The controller forwards slide callbacks to the current model. The model looks up the Space ID again from the current registry order, then calls the host. A reorder between gesture start and landing can change what that position means. The sidebar also calls its completion after asking for a switch, even if the host still needs to wait for the target.

See `xn_sidebar_view.mm:4378–4439`, Controller 1272–1282 and 2785–2802, Bridge 2415–2466, and `chromium/xn_window_host.mm:1258–1342`.

**Fix.** Extend the window’s existing Space list with switch operations. Resolve source and destination IDs once when the user commits. Let the host own one request with those IDs, progress, direction and the existing swap token. Keep the mock window responsible for the same operations in standalone.

1. **Preview.** The sidebar supplies gesture progress. The host sends the same progress to the sidebar, background, toolbar, empty panel and page. Keep the original page interactive until the handoff. Do not steal keyboard focus while tracking.
2. **Commit.** Check the target still exists and belongs to this host. Wake it. If it was reordered, follow its ID. If deleted, cancel. Keep pending target, bound controls and visible page distinct while waiting. Route user commands to the currently interactive member and page callbacks to their original member.
3. **Land.** Bind the controls once. Reveal when ready, or use the existing opaque cover until the first frame. Finish the request once the destination owns the shell and page slot. Run any follow-up action such as confirmed Space deletion only after success and a fresh eligibility check.
4. **Cancel or supersede.** Invalidate the token, remove preview views, restore the original binding and focus if still available, and ignore late frame callbacks. If the source has vanished, use the host’s existing next-ready-Space rule.

**Delete** the model’s three slide forwarding methods, repeated index-to-ID conversions and the sidebar’s authority to decide that a switch succeeded. Keep animation math in views and proxy visibility, renderer readiness and focus in the host. Preserve the difference between `ShellShowsThis()` in `chromium/xn_chromium_window.mm:514` and `shownBrowserFor:` in `chromium/xn_window_host.mm:607`.

**Proof.** Exercise A → B → C before B draws, cancel halfway, reorder or delete B during a swipe, hold a mouse button, enter fullscreen and close the host while waiting. The final title, toolbar, page, profile, keyboard commands and selected Space must agree. No late callback may bring B back.

## 5. Bind once and stop scanning hidden sidebars

**Issue.** Controller 821–858 assigns the sidebar and toolbar models and calls `reload`. The sidebar setter at `xn_sidebar_view.mm:3691` already reloads. The toolbar setter calls `observeModel`, which reloads at `xn_toolbar_bubble_view.mm:1174–1196`. Controller 1974–1991 calls both again. Sidebar reload can finish or cancel a swipe, so the duplicate work affects behavior too.

**Fix.** Have one bind operation detach old observers, cancel old pending row updates, set the new references, attach observers and draw once. Keep extension and download initialization explicit. Preserve the existing before-display flush for later changes. Make first construction, standalone and preview toolbars use the same initial draw rule. Recycled rows must resolve the current model when clicked. Context menus and drags must keep the item and owner they started with and reject stale actions.

Dismiss the old command bar, switcher and temporary popovers. Restore Find and Peek through the destination’s existing `ShellBound()`. Show a permission request only from the bound store. A callback from the previous binding must never dismiss a newly opened view.

**Issue.** `XNNeighbourPageFingerprint` at `xn_sidebar_view.mm:2893–2910` builds a string containing every tab’s title, URL, image pointers and flags. The cache checks it when taking and preparing a page. Sidebar and toolbar separately find their neighbors and schedule work at 100 and 150 ms.

**Fix.** Increment a store revision when a field shown on a cached sidebar changes. Key the cached page by store identity, revision, width and appearance. Include selection, collapsed pins, media, icons and Space name. Exclude progress-only updates. Replace both neighbor scans and timers with one window-owned idle task. Prepare one missing view per turn, keep at most the current Space and its two neighbors, and drop entries when a model is replaced or deleted. Keep live updates flowing while hidden.

**Delete** the fingerprint builder, separate pruning lists and duplicate scheduling. Only remove the fingerprint after comparing cache decisions against it under test. Verify same-ID model replacement, background audio changes, scale or appearance changes, reduced motion and a swipe immediately after a rename. Count one initial sidebar draw and one toolbar refresh per completed bind, excluding later page events.

## 6. Use the table’s row order for drawing, keys and drops

**Issue.** `XNTabList` builds display rows at `xn_sidebar_view.mm:2513–2546`. Drag handling at 5053–5129 partitions those rows again, fetches every row rectangle and builds a list of gaps for every pointer update. Keyboard navigation at 5740 onward has to recover tab positions too.

**Fix.** When the table order changes, keep the pinned range, separator, New Tab row, ordinary range and mapping from item ID to row. Use that order for keyboard focus, accessibility actions and drag targets. For a drag, convert the pointer into table coordinates and examine the nearest row edges plus section boundaries. If it falls between rows, find the neighboring rows by vertical position. Preserve the empty-section targets and the existing earlier-gap tie break. Resolve the destination by the item immediately after the gap when dropping.

Keep the virtualized table and its row reuse. In collapsed mode only the active pinned row is shown. A selection change that reveals a different pinned row **does** change that visible section. Update that section alone. Keep the favorite grid’s separate two-dimensional hit test.

**Delete** the per-pointer pinned, ordinary and gap vectors. Compare old and new drop targets for each boundary, midpoint, scrolled edge, both sides of the dragged item, empty list, collapsed pins and cross-window drops. Record row rectangles queried per pointer update at 10, 200 and 2,000 tabs. The count should stay bounded or grow logarithmically.

## 7. Separate a successful read from a request to save

**Issue.** `chromium/xn_profile_state.mm:105–114, 582–595, 710–720` parses state twice, treats read failures like empty data and ends a load by posting both loaded and changed. The bridge handles both by rebuilding. `changed` also schedules a write. Opening a newer file can rewrite it in the older format. Chromium skips its own normal-window session handling at `chrome/browser/sessions/session_service.cc:595–599`, so this file matters for recovery.

**Fix.** Read and parse once on the existing file sequence. Return one of the following results to the UI thread.

| Result | Behavior |
|---|---|
| Missing file | Start fresh. Write on the first real change. |
| Supported file | Merge startup edits, validate and publish once. Write only for actual edits or completed repairs. |
| Older file | Convert to the current representation once. Keep the original until the replacement is verified. |
| Malformed, unreadable or newer file | Preserve the source, keep automatic replacement disabled and surface recovery status. A failed backup must not authorize overwriting the original. |

Gate scheduled saves **and forced flushes** until load and merge succeed. Preserve the registry’s appearance adoption hook before notifying windows. The first window adopts unowned rows once. Keep startup placeholder removal, pinned New Tab and private-window behavior.

Two boundaries need explicit handling.

- **Favorites.** At 642–655 the loader checks the old list while building a second list. Reserve slots for startup favorites, accept unique IDs in disk order, cap the combined list at 12 and retain overflow for recovery. Never silently discard a duplicate ID carrying different data.
- **Tabs.** At 503–512 the writer can emit more than 2,000 items. At 662–683 the reader caps the list before deduplication. Count unique accepted records. If the safety bound is exceeded, preserve the original and keep excess records recoverable before any rewrite. Test 1,999, 2,000 and 2,001 valid items over two restarts.

**Migration failure.** `chromium/xn_space_registry.mm:135–151` commits new directories before `SplitSharedProfileStates` at `chromium/xn_profile_state.mm:741–762` reports success. It currently has no success reply. A destination that merely exists is skipped, even if incomplete.

Stage the mapping separately. Keep the source intact. Atomically write and verify each destination against its expected Space ID and records, then commit the registry. On restart, reuse a verified copy. Never overwrite a conflicting destination. Block affected profile writes and member creation until the mapping is resolved. Test interruption after each copy and immediately before and after the registry commit. Cookies and logins remain with the original profile.

**Delete** the second JSON parse, unconditional post-load save and duplicate rebuild. Keep the existing sequenced file writer, backup rotation, shutdown handling and old-format fixtures.

## 8. Stop notifying every window about every setting

**Issue.** A Space edit can call `XNSpaceRegistry.changed`, save the entire registry, walk all profile names and notify every member. Bridge 2023–2029 rebuilds tabs before deciding whether the edit was visible. `xn_settings_window.mm:590–645` can invalidate unrelated panes. `xn_settings_pathfinder_view.mm:388–417` listens to every store and a Chromium notification named by string.

**Fix.** Include the affected Space ID and the kind of edit in the existing list notification. Deliver it through the host list in both engines.

| Edit | Update | Leave alone |
|---|---|---|
| Rename or emoji | Header, switcher, affected profile label, shortcut names, Pathfinder choices and cached preview | Tab strip and archive |
| Background, glass or intensity | Affected visuals and their preview. Show changes live and save the final edit. | Profile names, shortcut rows and other tabs |
| Reorder | Switcher order, numbered shortcuts, neighbor cache and Settings order | Live pages and stored item ownership |
| Add or remove | Registry, affected host members and dependent choices | Unrelated profile contents |

Use stable Space IDs in Settings controls. `xn_settings_panes.mm:300–339` resolves a tag against the latest array order. A delayed edit must still affect the Space the user saw. Keep text selection, shortcut recording and scroll position across unrelated updates.

**Simplify profile creation.** `chromium/xn_space_registry.mm:236–251` already returns the created Space. Bridge 2474–2479 drops that result, then `chromium/xn_chromium_profiles.mm:168–187` guesses the new profile from the last array entry and writes again. Return the created record, apply optional profile name and emoji before the first notification, and switch to that exact ID. Preserve separate profile display overrides.

**Delete** the rebuild on registry-only changes, the string-based Pathfinder observer and the second create notification. Keep browser-wide Helium choices in the existing `chromium/xn_helium_settings.mm` synchronizer, archive interval per profile and sidebar preferences in shell state.

## 9. Share rules between the real browser and standalone

**Issue.** `XNSpaceEngine` and `XNBrowserModelProtocol` together declare 78 instance methods and 10 properties. A tab row can be given an object capable of deleting a profile. The mock and Chromium engines also implement some rules differently.

**Fix.** Pass read-only store values and the few required actions to rows and tiles. Pass the window’s Space list to switch controls. Give settings panes the relevant preference or profile operations. Keep Chromium navigation and page ownership in the bridge. Put shared decisions in plain functions in the existing common target so both engines use them. Avoid creating a forwarding class for each view.

| Rule | Current evidence | Shared implementation |
|---|---|---|
| Archive eligibility | Controller 4086 rejects pins, favorites and New Tab. Bridge 2345 rejects only favorites. `standalone/xn_mock_engine.mm:496` also rejects pins. | One manual eligibility check used by menu validation and execution. Automatic archive separately excludes the active page and respects Never. Keep one cap of 50 and one sorting rule. |
| Recently used tabs | `xn_space_store.mm:40–71` searches the arrays once per recent item. Bridge 1864–1891 and mock 420–441 repeat close-history logic. | Share a per-window history implementation with two distinct lists. The switcher includes visited favorites and seeds from saved dates. Close fallback considers only previously shown loaded rows, up to 50. Filter by indexed membership. Keep these behaviors distinct. |
| Pattern choice | `xn_dialogs.mm:2771–2788` and `xn_settings_panes.mm:316–339` separately choose seed and opacity. | One function returns the seed, opacity and enabled state for both controls. Preserve legacy seed zero, None, the 0.05 threshold, default 0.75 and cancel behavior. |
| Menu commands | `xn_shortcuts.mm:515`, `xn_commands.mm:319–429`, Bridge 383 onward and `chromium/xn_chromium_shortcuts.mm:25–42` each describe New Tab. | Attach the optional browser command to the existing shortcut definition. Derive menu labels and customized keys from it. Keep one Chromium-only ID mapping and fallback keys for commands outside the registry. |

For shortcuts, keep website priority, disabled bindings, standard macOS commands and the special Control-Tab switcher. Preserve Chromium’s own dispatch for defaults it handles. Test one action per key press through both menus and after a window becomes key. Keep `chrome/browser/ui/browser_command_controller.cc:707–711` and `chromium/xn_browser_view_layout.mm:83–105` as the entry points for Chromium commands.

## Implementation order and checks

1. **Record current behavior first.** Extend `chromium/xn_selftest.mm:3206–3347`. It counts refreshed tabs, which misses scans that read no page fields. Count structural passes, records visited, strip checks, sidebar reloads, toolbar reloads and saves. Capture current screenshots and focus behavior before changing anything.
2. **Fix load, archive and ownership first** (§7, §2, §3). Test two windows on the same profile, failed closes, delayed load and restart. Use `persist-1`, `persist-2`, `spaces-migrate`, `spaces-migrate-2`, `datasafety-corrupt`, `archive`, `favorites`, `empty` and `crosswindow`.
3. **Replace the full walk on page edits** (§1). Compare the new result against reconstruction after randomized operations. The current `testIncrementalMatchesFullRebuild` rebuilds the live model. Add a comparison on a separate copy so a check cannot repair the next test’s starting state. Include selection, ownership, loaded status, favorite home, archive, media and persisted order.
4. **Replace the switch and bind paths together** (§4–5). Use `shared-slide`, `shared-frames`, `shared-fs`, `shared-close`, `shell-1`, `shell-2`, `permissions`, `peek` and `find`. Check both directions at intermediate progress, final landing and cancellation. Verify glass stays opaque behind controls, pages fade in place, hidden controls pass clicks through and recycled rows act in the new Space.
5. **Remove the remaining duplicate work** (§6, §8–9). Run standalone and attached checks for drag, accessibility, Settings, shortcuts, Pathfinder and the tab switcher. Compare light and dark mode, reduced motion, long labels and 820×560. Check that recording a shortcut survives an unrelated tab update.
6. **Measure and remove superseded paths.** Compare the same fixture and build at 10, 200 and 2,000 tabs. Report median and p95 time for title bursts, selection, dragging and switching, plus peak memory and save counts. Retain tests for behavior after comparison code is removed. Verify the expanded tree matches the regenerated `patches/xenon/xenon-ui.patch`. Check feature-off startup still uses Chromium’s own UI.

Future UI tests must follow [project display rules](../AGENTS.md). Use Testing Display only, explicit in-bounds placement, background launch, quiet mode and the standalone watchdog. Stop on a misplaced window. Full mode requires separate owner-away approval for that run. No UI tests were launched for this document.

## How to count the reduction

The baseline is `patches/xenon/xenon-ui.patch` at commit `32044c5` (Git blob `a0fe539dbe`). Xenon source line references use that snapshot. The shared and Chromium source directories contain **54,674 physical lines** across 101 top-level `.h`, `.mm` and `.cc` files excluding filenames containing `test`. The standalone mock pair adds 1,632. This count includes comments and blank lines. Count the expanded files once, never their patch copies. Report tests, generated data and build files separately.

The working tree gained separate appearance edits in `xn_dialogs.mm`, `xn_space_pattern.h` and `xn_space_pattern.mm` during review. Preserve the distinction between stored colors and colors displayed in dark mode when sharing the pattern controls in §9. Compare against the latest source before implementing.

Track actual lines added and removed after each step, including replacement helpers. The clearest deletions are the structure comparison, page fingerprint, repeated drag scans, model slide forwarding, parallel archive array and broad change handlers. The persistence and cancellation fixes may add code. A net line estimate before those replacements exist would be a guess.
