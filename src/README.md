# Xenon

Native macOS (AppKit, Objective-C++, ARC) browser UI with Liquid Glass chrome.
The UI itself has no Chromium dependency: it runs standalone with an
in-memory model and a fake web page, and inside Helium it is attached to the
real browser window with a Chromium-backed model (see "Chromium
integration").

## Figma node to class

| Figma node | Class |
|---|---|
| Window | `XNBrowserWindowController` |
| Sidebar (glass, 248 pt default) | `XNSidebarView` (`XNGlassView`) |
| Traffic lights | `XNWindowControlsView` |
| Favorite tile (4 per row, max 12) | `XNFavoriteTile` |
| Pinned tab row | `XNSidebarTabRow` (pinned section) |
| Tab row | `XNSidebarTabRow` |
| Space switcher (emoji, collapses to dots) | `XNSpaceSwitcherView` |
| Selected-state Liquid Glass | `XNSelectableBoxView` |
| Fading title label | `XNFadingLabel` |
| Settings window (Cmd+, / gear; Safari-style toolbar tabs General, Appearance, Profiles, Links, Shortcuts, Privacy, Advanced) | `XNSettingsWindowController` (`xn_settings_window.{h,mm}`); panes: `XNSettingsPane` protocol / `XNSettingsPaneBase` (`xn_settings_pane.{h,mm}`), `XNGeneralPane`... `XNAdvancedPane` (`xn_settings_panes.{h,mm}`), Pathfinder editor (`xn_settings_pathfinder_view.mm`), layout helpers (`xn_settings_support.h`) |
| Pathfinder suggestion pill under the omnibox | `XNPathfinderPopupView` (`xn_pathfinder_popup.{h,mm}`) |
| Web contents (radius = window radius - 8, bottom corners only) | `XNMockPageView` in `webContentsContainer` (standalone); Chromium's contents through the backdrop hole (attached) |
| Command bar (Cmd+T / Cmd+L) | `XNCommandBar` |
| Toolbar strip (36pt, glass, on top of the page) | `XNToolbarBubbleView` |
| Omnibox | `XNOmniboxView` |
| Save-password dialog | `XNSavePasswordBubbleView`, `XNBubbleOverlayView` |
| Native controls | `xn_controls`, `XNControlsGalleryWindowController` |
| Tokens | `XNTheme` |
| Primitives | `XNBoxView`, `XNGlassView`, `XNIconButton` |

## Build and run standalone

    cd standalone
    ./build.sh                          # out/Xenon.app
    ./build.sh run --appearance=dark    # light|dark
    ./build.sh run --password-bubble
    ./build.sh run --gallery
    ./build.sh run --many-spaces        # ~13 spaces: switcher collapses to dots

## UI self-test (headless, never touches your desktop)

    cd standalone
    ./run_ui_tests.sh [out-dir]    # builds, runs `Xenon --uitest`, exit 0 = pass

`--uitest` (standalone/xn_ui_tests.mm) runs as an Accessory app that never
activates, with the browser window parked at (-10000, -10000). Input is
synthesized `NSEvent`s delivered only via `-[NSWindow sendEvent:]`; hover uses
`XNBoxView.testPointerLocationInWindow`; snapshots capture only its own window
(`CGWindowListCreateImage`) into the out dir (default /tmp/xenon-uitest).

**Rule: tests must never take over the UI.** No CGEvent posting, no cursor
warping, no osascript/System Events, no `open` without `-g`, no activation or
`makeKeyAndOrderFront`, no full-screen `screencapture`, no popped-up NSMenus.
Run `pkill -f standalone/out/Xenon.app` before running the standalone suite (never `pkill -x Xenon`: the browser is also named Xenon).

## Sidebar notes

- Order: favorites, pinned tabs, separator, "+ New Tab", unpinned tabs.
  Each space keeps one `tabs` array with pinned tabs sorted first, so tab
  indices are unchanged; moves are clamped to their section.
- Pinned tabs scroll with everything else: pinned rows, the separator,
  "+ New Tab" and unpinned tabs share one scroll view. Pinned only means
  "never auto-archived" (Arc model), not "locked in place".
- Virtualised tab list: each space page's list is one view-based `NSTableView`
  (`XNTabList` / `XNTabTable` in xn_sidebar_view.mm), so only the visible rows
  have views (200 tabs = about 18 row views). Row kinds: pinned tab, separator
  (1pt rule, 12pt above / below), "+ New Tab", tab (`XNListItem`). Row
  height 34, `intercellSpacing` (20, 4): AppKit insets cells by half of it, so
  the 10pt side padding and the 4pt gap come from the table; the 2pt of gap
  above the first cell is hidden by a clipping container, so the first cell is
  flush with the list top as before. `XNSidebarTabRow` is recycled through
  `makeViewWithIdentifier:` + `-prepareForReuse` (a reused row starts
  unhovered, unpressed, unglassed unless active; `-configureWithTab:active:`
  re-targets it without a fade). Model changes diff a row-identity snapshot:
  removes, then moves (the longest in-order run stays), then inserts, in one
  `beginUpdates` / `endUpdates` (instant: zero-duration animation group;
  animated only for the pinned collapse: fade + slide, active pinned row
  stays). A selection or content change touches only the visible row views
  (`active` toggle with the glass fade, `updateFromTab`), never reloads;
  `reloadData` runs once, for the first population. The table never selects
  and never takes focus. Click, close X, middle click and the context menu
  resolve the tab from the row view's current tab through the model at click
  time (rows are recycled, nothing captures an index). The swipe neighbour
  page is a second `XNTabList` (same widths and insets). Favicons use the
  existing in-memory images; `viewForRow` never decodes. Drag-to-reorder reads
  geometry from `rectOfRow:` (so gaps exist for scrolled-out rows) and
  auto-scrolls the clip view; it does not use the table's own drag and drop.
  Tests: `TestTabListTable` (standalone) checks view counts, in-place
  selection, diffs, reuse and drag in a scrolled table.
- Pin / unpin animation (`XNTabList`): a row that switches between the pinned
  and unpinned section shrinks and fades out as a snapshot ghost (0.11 s) while
  the table moves the hidden real row (0.25 s group), then the real row pops in
  (scale 0.6 -> 1.08 -> 1, 0.14 s). Cancelled by any newer list update; skipped
  for drags, swipes, off-screen rows and Reduce Motion
  (`+[XNSidebarView reduceMotion]`, test override). Standalone `TestPinAnimation`.
- Coalesced reloads: `XNBrowserWindowController` does not reload on each
  model notification. The first `XNSpaceStoreDidChangeNotification` /
  `...TabsDidChangeNotification` of a run-loop pass schedules one reload
  (window + sidebar + toolbar + loading bar) through a one-shot `CFRunLoopObserver`
  (common modes, order 0, so it runs before Core Animation's commit observer at
  2000000: same frame, never a frame late). Later notifications in the pass merge
  into it (content-only ones union their tabs for `-reloadTabs:`; a structural one
  makes it a full reload). Code that needs the new UI at once calls
  `-flushPendingReload` (the sidebar does after it mutates the model itself:
  drag landing, space swipe commit, pinned collapse, via
  `XNSidebarView.flushModelChanges`); tests call `+flushAllPendingReloads`
  (standalone `Layout()`, `--xenon-selftest` `Spin()`) instead of sleeping.
  Extension buttons are rebuilt only when `extensionSignature` changes.
- Redraw rules: a refresh that changes nothing must touch nothing. Setters
  compare first (`XNSetToolTipIfChanged`, `XNSetHiddenIfChanged`,
  `XNSetConstantIfChanged`, `XNBoxView` setters, `XNFadingLabel`, `XNIconButton`,
  `XNMockPageView.tab`, `XNSidebarTabRow.active`). `XNTheme` colours are cached
  (dynamic `NSColor`s are only `-isEqual:` to themselves, so every fresh one
  looked like a change). `XNListRowView` draws nothing and ignores invalidation.
  Tests: `TestCoalescedReloads`, `TestNoNeedlessRedrawOrLayout` (method-wrapper
  counters for `setNeedsDisplay`, `drawRect:`, `updateLayer`, `layout`, forced
  layout, constraint constants and the reload entry points).
- Auto-archive: unpinned, non-active tabs idle for longer than the archive
  interval (setting `xenon.archive_after_seconds`: 12 hours default, 24 hours,
  7 days, 30 days, Never; `--archive-after=<seconds>` overrides it for testing
  until the setting is changed) are closed by a
  30s timer in every space. They land in the Space store's `archivedTabs`
  (newest first, max 50) and can be reopened from "Recently Archived" in the
  gear menu and History menu. Favorites, pinned tabs and the active tab are
  never archived.
- Sidebar width: drag the right edge of the visible sidebar, docked or
  peeking (there is no setting for it). Any whole point from 180 to 344,
  snapping to 248 within 8 pt; a double-click on the edge restores 248. The
  width lives in Xenon Shell State (a drag writes it once, at mouse up) and
  applies to all windows. Docked pages resize with the sidebar. A peek
  overlays the existing page.
- Empty header and tab-list areas belong to the sidebar. Unhandled mouse
  events stop there. The page regains the area when the sidebar hides.
- Space switcher: small emojis, selection by opacity only, 16pt gaps that
  shrink to 4pt before collapsing to dots. `--spaces=N` sets the count.
- Footer: gear (app menu, formerly the toolbar "..."), centred space
  switcher, "+" new space. The omnibox pill ends with the pin button (no bookmark star: bookmark with Cmd+D or the Bookmarks menu).
- Selected tabs / tiles / space emojis are real `NSGlassEffectView`s on
  macOS 26 and later. Long titles fade (24pt mask), not "...".

- Space swipe: a two-finger horizontal trackpad swipe over the sidebar slides
  the space page (header + pinned + tab list; favorites and footer stay) and
  a real neighbour page, pager style, rubber-banding at the ends. Any
  release past a ~2.5pt dead zone switches to the neighbour in the swipe
  direction (no spring-back, except at the first/last space) with a critically
  damped spring; horizontal mouse scrolls switch one space per burst (150ms
  debounce after the animation); the footer
  emojis cross-fade live. Emoji clicks, next/previous space (⌃⌘←/→) and
  ⌃1…⌃9 animate the same way. Scroll events are offered to the sidebar by
  `XNBrowserWindow.sendEvent:` (axis locks on the first ~3pt; momentum is
  ignored; the vertical wheel still scrolls the list).

- Drag to reorder: press a tab row and move >4pt. A Liquid Glass copy lifts
  (1.03x, shadow) into an overlay above the sidebar content; the slot keeps a
  30% ghost; an accent line with a ball at each end marks the nearest gap
  (pinned gaps pin, unpinned gaps unpin); the list auto-scrolls near its
  top / bottom. Holding the pointer within 14pt of the left / right edge
  brightens a glow for 0.5s, then slides to the neighbouring space (repeats
  while held; moving inside cancels). Drop = `moveTab:toSpace:index:pinned:`
  and the copy flies into the slot; Esc or a drop outside the sidebar flies
  it back. `XNBrowserWindow.eventInterceptor` routes the drag's mouse events
  and Esc to the sidebar; peek stays open during a drag.
- Drag to another window: the source window keeps getting the drag's events
  (AppKit mouse capture), so the source sidebar hit-tests the pointer in
  screen coordinates: its own window wins anywhere inside its frame; elsewhere
  the front-most of the app's windows (`+[NSWindow windowNumbersWithOptions:]`)
  decides, and another app's window on top refuses. A sidebar there (every
  `XNSidebarView` registers in a weak table) that is visible under the pointer
  and whose model accepts (`-canMoveTab:toModel:`: same profile, both normal
  windows) becomes the target: it shows the lifted copy, the insertion line
  and its own edge dwell / auto-scroll (pointer fed by the source); the source
  hides its copy and keeps the ghost. Drop = `-moveTab:toModel:space:index:
  pinned:` into the target's current space at the gap (never its favorites),
  the moved tab is active there and the copy lands in its row; refused, Esc
  or leaving the target = the target's copy fades, the source flies back.
  Chromium: the item changes owner, a loaded page is
  `DetachTabAtForInsertion` + `InsertDetachedTabAt(ADD_ACTIVE)` (same
  WebContents, no window activated; split tabs refused); the source shows a
  loaded neighbour (or a New Tab page) as on close, and a window whose only
  tab leaves closes. Private / incognito / guest and cross-profile targets
  are ignored (no copy, fly back). No tear-off: a drop outside every sidebar
  flies back (Move Tab to New Window stays in the menu). Tests:
  `TestTabDragAcrossWindows` (standalone), `--xenon-selftest=crosswindow`.

- Layout: 4pt from the window edge to the sidebar and web contents, 4pt
  between them. Corner radii are concentric: window radius (read at runtime
  via `-[NSWindow _cornerRadius]`, 16pt on macOS 26/27 for this style) - 4.
- Peek is the same `XNSidebarView` instance as docked, with no mode-specific
  styling; only its position changes, plus a sibling shadow view while it
  overlaps the page. Never use `-standardWindowButton:` to hide the titlebar
  buttons: once the sidebar hosts its own, AppKit returns those.

### Folders, the space menu and multi-tab selection

- **Folders (Arc model).** `XNFolder` (id, name, parentID, collapsed) lives in
  `XNSpace.folders`; a pinned tab points at its folder with `XNTab.folderID`.
  Folders nest to any depth (indentation is capped at 5 levels) and only exist
  in the pinned section. Row order: each top-level folder (open ones followed
  by their subfolders, then their tabs), then the loose pinned tabs
  (`-[XNSpace pinnedRowItems]`). Commands (`XNTabCommands`): `createFolderNamed:parent:`,
  `renameFolder:to:`, `setFolder:collapsed:`, `deleteFolder:`,
  `moveFolder:toParent:beforeFolder:` (refuses a folder into itself or its own
  folders), `moveTabs:toFolder:beforeTab:` (pins; favorites are skipped).
  Unpinning a tab clears its folder.
  Each profile shares its `XNFolder` objects across windows. Each window
  keeps its own list of pinned rows. `-foldersChanged` saves the ordered
  folders and notifies the windows. The existing `<profile>/Xenon State`
  format preserves nesting, collapse state, order and `XNStoredItem.folderID`.
- **Delete Folder** removes only the folder: its tabs and subfolders move up
  into its parent (nothing is closed). It asks first when the folder has
  contents.
- **UI.** `XNSidebarFolderRow` (chevron, folder icon, name; click toggles;
  in-place rename; outline-row accessibility with level and expanded state).
  Menus: space menu (right-click on the header or on empty sidebar
  background): Edit Space... / New Folder / Manage Spaces... / Delete Space
  (one confirmation, Cancel is the default button). The old space list,
  Move Space Left / Right and New Space entries are gone from it: the footer
  space strip switches, drags to reorder and has "+", and Settings >
  Appearance lists, reorders and adds Spaces. Tab menu: Add to Folder >,
  New Folder with Tab / N Tabs, Remove from Folder. Folder menu: Rename, New
  Subfolder, Delete Folder.
- **Drag and drop.** The tab drag machinery also drops into folders: over a
  folder row's middle = into it (row highlights); between rows = the folder
  level the pointer's x picks. Folder rows drag too (into a folder, a gap, the
  top level); cycles are refused (no line, the drop flies back). Dropping an
  unpinned tab into a folder pins it. A selected tab drags the whole selection.
- **Multi-select.** Plain click selects one (anchor); Shift = anchor-to-row
  range; Cmd toggles a row (new anchor); Cmd+Shift adds the range; Esc or a
  plain click clears. Rows are the visible ones in order (closed folders'
  tabs are skipped). The context menu and Cmd+W act on the selection.
- Tests: standalone `TestFoldersModel`, `TestFoldersView`, `TestFoldersMenus`,
  `TestTabMultiSelect`, `TestFoldersDrag` (`xn_ui_tests_folders.inc`); Helium
  `--xenon-selftest=persist-1` / `persist-2` (folder tree round trip, menus).

## Toolbar strip

A Liquid Glass strip (same `XNGlassView` as the sidebar) attached to the top
of the browsing area: same width as the web contents, top corners at the
web contents' radius, square bottom edge flush on the page, whose own top
corners are square (`XNBoxView.maskedCorners`), so strip + page read as one
rounded container. The glass is taller than the strip by its radius and
clipped, which removes its bottom corners and rim. `webContentsInsets.top`
= 8 + 36, so Chromium's contents start below the strip and end at the 8pt
bottom inset. The backdrop hole has square top / rounded bottom corners; its
mask path is in the view's flipped (y-down) coordinates (a y-up path moves
the hole up by the strip height and hides the page bottom). Chromium's own
page corners match: `xenon::OwnsContentsFrame()` turns Helium's rounded frame
off, and the Xenon layout sets `MultiContentsView` background radii to
(0, 0, r, r). The self-test checks contents view = page rect (docked,
resized, sidebar hidden), the CSS viewport size, the radii, and the hole's
corners / edges on a light window snapshot.

- Security icon: `XNTab.securityState` (Chromium:
  `chrome_security_state::GetSecurityLevel`, refreshed on
  `DidChangeVisibleSecurityState`). Click = Chromium's `PageInfoBubbleView`
  anchored at the icon (standalone: a stand-in popover).
- Pin: SF Symbol replace transition (Magic Replace on macOS 15+) and a
  1.25x spring bounce; filled glyphs use `XNTheme.primaryText`. The pin is
  Xenon's per-space pin. There is no bookmark star in the top bar; Cmd+D and
  Bookmarks > Bookmark This Tab toggle the URL in `BookmarkModel`.
- Extensions: `model.extensionActions` (Chromium: `ToolbarActionsModel` +
  one `ExtensionActionViewModel` per action with a Xenon
  `ExtensionActionDelegate`). Pinned actions get buttons (max 3); the puzzle
  popover lists all with pin / unpin and "Manage Extensions"
  (chrome://extensions). Click runs the action; its `ExtensionPopup` anchors
  at the button. Live via `XNSpaceStoreExtensionsDidChangeNotification`.
- Downloads: `model.downloads` (Chromium: the profile's `DownloadManager`
  via `AllDownloadItemNotifier`, coalesced 200ms). Progress ring while
  downloading, a dot for unseen finished downloads; the popover opens /
  reveals / cancels and links chrome://downloads. Live via
  `XNSpaceStoreDownloadsDidChangeNotification`.
- Views bubbles need a views anchor: `chromium/xn_chromium_services.mm` adds
  a zero-size `AnchorView` to the BrowserView whose
  `GetAnchorBoundsInScreen()` is the Xenon button's screen rect.

## Command bar

Cmd+T and the sidebar "+ New Tab" open a floating Liquid Glass bar over the
web contents; nothing is created until Enter (new tab + navigate, or Switch
to Tab). Esc, Cmd+T again or a click outside dismisses it. Cmd+L opens it
prefilled with the current URL and Enter navigates the current tab. Always
six suggestions: typed text, open tabs (all spaces), favorites, history
(the engine's `history`), popular sites, then searches.

### Autocomplete

The rows come from `id<XNAutocompleteSession>` (xn_command_bar.h) when the
model implements the optional `makeAutocompleteSession`; otherwise (mock,
standalone) the bar computes the canned suggestions above. Chromium:
`chromium/xn_chromium_autocomplete.mm`, one `AutocompleteController`
(`ChromeAutocompleteProviderClient`, `DefaultOmniboxProviders()`: history
URL / quick, bookmarks, search + suggest as the profile allows, shortcuts,
zero-suggest...) per bar.

- Every edit restarts it (`Start`, page classification NTP for Cmd+T, OTHER +
  current URL for Cmd+L); rows refresh on `OnResultChanged` (max 6, MATCH
  classifications drawn semibold); dismissal `Stop`s it (`session.stopped`).
- Empty input: zero-suggest matches topped up with recent HistoryService pages.
- Inline autocompletion: the default match's `inline_autocompletion` is
  appended selected in the field editor. Programmatic text (Cmd+L prefill),
  deletions and a caret not at the end set `prevent_inline_autocomplete`.
- Switch to Tab = matches with `has_tab_match` (TabMatcher); Enter selects
  that tab through the owning Xenon model (`selectTab:`, spaces aware, any
  window), never a new tab.
- Enter on other rows navigates `destination_url` with `transition |
  FROM_ADDRESS_BAR` (history is recorded by the navigation) via
  `openAutocompleteURL:transition:newTab:`; learning = `ShortcutsBackend::
  AddOrUpdateShortcut` (+ keyword usage count), as the omnibox does.
- Self-test: `--xenon-selftest-autocomplete-base=http://127.0.0.1:8765/`
  serving `ac-{quokka,narwhal,pangolin,wombat}.html` (any distinct titles)
  seeds history + a bookmark and checks history / bookmark / Switch to Tab /
  search engine rows, inline completion + Backspace, and Esc stopping it.

Xenon requires macOS 26 or later. The standalone build reads its deployment
target from its Info.plist. The browser sets Chromium’s `mac_min_system_version`
and checks direct executable launches in `xenon-macos-26.patch`. Keep the
`@available` guards for AppKit APIs because Chromium compiles with an older
deployment target. Both browser trees use the same startup requirement.

## Chromium integration

Xenon replaces all Helium / Chromium browser chrome on macOS: the window
shows only the web contents (page, split view, docked DevTools, infobars)
inside Xenon's layout, with Xenon's sidebar, toolbar bubble and command bar.
Build flag: GN `enable_xenon_ui` (xenon.gni, default `is_mac`). Runtime:
feature `XenonUI` (on by default; `--disable-features=XenonUI` gives back
the Helium UI).

### Decision: attach to Chromium's window (option a)

BrowserView keeps owning the NSWindow (views::NativeWidgetMac). Xenon never
replaces the contentView, the window delegate or the window class:

- `XNBrowserWindowController initWithModel:attachedToWindow:` adds one
  pass-through host view (`XNChromeHostView`) to the window's frame view,
  directly **above** Chromium's contentView (`BridgedContentView`). Chromium
  adds web contents NSViews (`RenderWidgetHostViewCocoa`) to its contentView
  whenever a tab is shown; living in a sibling above it, Xenon's sidebar and
  toolbar can never be covered by them, with no re-ordering.
- On Mac the page pixels are drawn by the views compositor (the
  `ViewsCompositorSuperview` layer), not by the web NSViews. The Xenon
  backdrop (`XNBackdropView`) covers the whole window with a rounded **hole**
  over the web contents rect: Chromium's compositor output shows through
  there (so its square corners are hidden by the hole's radius), and the
  hole is transparent to hit testing, so clicks / scrolls reach the page.
  Outside the hole a click drags the window.
- Chromium's layout is told where the hole is (`webContentsInsets`) and puts
  only the contents there; everything else Chromium would draw is hidden.
- Traffic lights: the titlebar buttons are captured and hidden (re-hidden on
  every layout / fullscreen change); the sidebar hosts its own, as standalone.
- Standalone conveniences re-created without owning the window: window
  notifications via NSNotificationCenter, `XNBrowserWindow`'s scroll / drag
  interception via a local NSEvent monitor filtered to this window, and the
  controller joins the responder chain after the window so the nil-targeted
  gear-menu items reach it.
- Multiple windows: one `xenon::XenonWindow` (model + controller) per
  BrowserView, created lazily on its first layout.
- Fullscreen: see "Window types & fullscreen".

Bridge sources (only in the GN target `chromium/`, never in standalone):

| File | Role |
|---|---|
| `chromium/xenon_hooks.h` | the only API Chromium calls (plain C++) |
| `chromium/xn_browser_view_layout.{h,mm}` | `XenonBrowserViewLayout` (a `BrowserViewLayoutImpl`), `kXenonUI`, hook entry points |
| `chromium/xn_chromium_window.{h,mm}` | per-window glue: model + attached controller, command routing |
| `chromium/xn_chromium_browser_model.{h,mm}` | `XNChromiumBrowserModel` (TabStripModelObserver) |
| `chromium/xn_chromium_autocomplete.{h,mm}` | command bar suggestions from `AutocompleteController` |
| `chromium/xn_chromium_services.{h,mm}` | page info, security level, extensions, downloads, bookmarks for the toolbar strip |
| `chromium/xn_profile_state.{h,mm}` | per-profile Xenon state (the profile's one Space: folders, favorites, pinned / unpinned tab items, archive), `<profile>/Xenon State`; splits legacy multi-space files |
| `chromium/xn_space_registry.{h,mm}` | the Space list (local state `xenon.spaces`): order, look, profile directory per Space; creates / deletes Space profiles |
| `chromium/xn_window_host.{h,mm}` | one Xenon window: `XNHostWindow` (Xenon's own NSWindow) holds one Browser per Space; switching toggles views |
| `chromium/xn_shared_window.{h,mm}` | member proxy windows: a Space Browser's own NSWindow, never shown, reports the host's state |
| `chromium/xenon_feature.{h,cc}` | the `XenonUI` feature and the session hook; GN `:feature`, //base only (used by `chrome/browser/sessions`) |
| `chromium/xn_selftest.{h,mm}` | `--xenon-selftest[=<out dir>\|<scenario>]`: in-process test against real Chromium tabs |

- Helium's rounded frame is off under Xenon (hook above). Split view still
  insets the page inside MultiContentsView (margin + outline ring); the Xenon
  layout outsets MultiContentsView by that much, so the page fills the hole
  exactly and the ring sits under the backdrop.
- Startup windows of a background launch (`open -g`: app not active while
  its first windows are built, within 10s) are made activation-independent
  until on screen, so views does not activate the app and steal focus.
- Toolbar / row icon buttons accept the first mouse (act on an inactive
  window, like Chromium's toolbar).

### Chromium self-test

One command runs every phase (regenerates fixtures, serves them on
127.0.0.1:8799, `open -g -n -W` per phase, throw-away profiles):

    build/src/chrome/browser/ui/cocoa/xenon/testdata/run_selftests.sh [phase ...]

Fixtures (extensions, pages, download file) come from
`testdata/make_fixtures.sh [dir]` (default `/tmp/xenon-fixtures`); the server is
`chromium/xn_slow_server.py <port> <root>`. The paths in the manual commands
below (`/tmp/xenon-dl`, `/tmp/xenon-test-ext`, port 8765) are the old layout:
use the generated `$FIX/www` and `$FIX/ext/*` instead. Standalone visual PNGs:
`XN_VERIFY_DIR=/tmp/xenon-verify standalone/run_ui_tests.sh`.

    # Optional: a test extension (MV3, action + popup) and a file to download.
    python3 -m http.server 8765 --bind 127.0.0.1 --directory /tmp/xenon-dl &
    open -g -n out/Default/Xenon.app --stderr /tmp/xenon-selftest.log --args \
      --user-data-dir=/tmp/xenon-profile --use-mock-keychain --no-first-run \
      --disable-backgrounding-occluded-windows \
      --load-extension=/tmp/xenon-test-ext \
      --disable-features=DisableLoadExtensionCommandLineSwitch \
      --xenon-selftest=/tmp/xenon-selftest \
      --xenon-selftest-download-url=http://127.0.0.1:8765/xenon-test.bin about:blank
    grep XENON-SELFTEST /tmp/xenon-selftest.log

Test windows never leave the `--xenon-selftest-screen` display. The run installs
creation-time guards (`RedirectWindowCreation`): every NSWindow init / setFrame
whose rect is off that display is moved onto it (AppKit's text-input helper
window and Chromium's 1x1 widgets, bubbles centered on the main display), and
minimise/restore is emulated (the Dock's genie would fly across the built-in
display). `ScanStrayWindows` (from every `Check()`, `Spin()` and run-loop
wake-up) fails once per window of the process whose frame centre is on another
display, naming class, frame and step. Tests must park windows on that display,
never by a far offset.

Extra scenarios use more fixtures (all optional): extensions
`/tmp/xenon-test-ext-{badge,spin,noicon,disabled}` (changing badge, no icon,
`action.disable()`; add them to `--load-extension`) and
`--xenon-selftest-favicon-url=http://127.0.0.1:8765/fav.html` (a page with a
`<link rel=icon>`, served from the same /tmp/xenon-dl server). In Helium mode
(`XNTheme.symbolPlaceholders`) a missing favicon is a neutral globe, search
is `magnifyingglass`, never a coloured swatch.

Checks real state (TabStripModel count / active index / order, WebContents
URL / title): layout (page rect = hole, traffic lights), hit testing, page
click + wheel scroll (page title records them), Cmd+T / Cmd+L command bar,
new tab, row select, Ctrl+Tab, drag reorder, back / forward / reload, row
close and Cmd+W, toolbar strip geometry (on top of the hole, no overlap),
lock icon + page info bubble anchored at it, bookmark toggle = BookmarkModel add /
remove (no star button), test extension listed / pinned / popup anchored at its button,
download (into /tmp/xenon-selftest-downloads) listed in the popover, glass views, Cmd+N second window + close, never frontmost;
then quits through IDC_EXIT. Same safety rules as the standalone test: events
only via `-[NSWindow sendEvent:]` (the page click goes to the hit-tested view
directly, since Chromium never takes an inactive window's first click), app
activation is disabled for the run. Window snapshots (`CGWindowListCreateImage`)
show the Xenon chrome but not the page (remote compositor layers).

### Window types & fullscreen

| Window | Xenon |
|---|---|
| Normal (`TYPE_NORMAL`) | full Xenon chrome |
| Incognito / guest | full Xenon, private look: always dark, violet backdrop tint and violet glass (`XNTheme.privateWindowTint` / `privateGlassTint`); one fixed space labelled "Private" / "Guest" (no switcher, no "+", no space menu, no swipe); favorites hidden (decision: hidden, not read-only, so no private page can land in the profile's favorites; "Add to Favorites" is gone). `XNBrowserModelProtocol.privateWindow`. State is in-memory only (`XNProfileState.persistent == NO`), never written |
| Popup (`window.open` with features, OAuth), app (`--app=`, PWA), DevTools (undocked), picture-in-picture | none: Chromium's own frame. The layout hook only fires for `TYPE_NORMAL`; `XenonWindow::FromBrowser()` is null for them, so the command hook does nothing either |

Tabs entering a normal window keep or get a space: "Move tab to new
window" / drag-out carry the tab's item id (`XenonTabData`; items and
space ids are profile wide), a link opened from a popup lands in the tabbed window's current
space.

Chrome modes (`XNChromeMode`, `XNBrowserWindowController.chromeMode`):

- Normal.
- Browser fullscreen (⌃⌘F, green button; `NSWindowWillEnterFullScreen` switches
  the layout before AppKit animates): `webContentsInsets` = 0 and page radius
  0 (backdrop hole and `MultiContentsView` radii), so the page is edge to edge.
  The sidebar is hidden (docked state remembered for the exit) and peeks from
  the left edge; ⌃⌘S / the toggle slide it in and out (never docks). The
  strip is a full-width, square overlay above the top edge, revealed by a
  4pt top hot zone (tracking area + a 0.1s pointer poll for the menu bar
  area), kept while the pointer is over it (+10pt), the command bar /
  popover is open or the pointer is in a bubble anchored at it; hidden 0.3s
  after leaving. Revealed below the menu bar (Carbon menu bar reveal events,
  as Chromium's FullscreenMenubarTracker). Traffic lights: Helium suppresses
  AppKit's fullscreen titlebar overlay (helium-immersive-fullscreen.patch,
  its hosted controls live in the hidden tab strip / toolbar), so the only
  ones are the sidebar's, visible while it peeks.
- Page fullscreen (HTML5 / video; `fullscreen_utils::IsInContentFullscreen`,
  i.e. Helium's own test, refreshed by `FullscreenController::
  RegisterOnFullscreenStateChanged`): only the page, sidebar and strip hidden,
  no peek / reveal; AppKit's titlebar reveal is left to Chromium / Helium (as
  in Chrome). Exiting returns to browser fullscreen or the normal window.

The host view is sized by explicit constants from the frame view's real
bounds: pinned by autoresizing it followed the window engine's stale
"NSWindow-current-width" (priority 500) and kept the windowed width in
fullscreen.

Self-test scenarios (fixtures `xn-popup.html` / `xn-app.html` served from
/tmp/xenon-dl, see above):

    $S --xenon-selftest=windows --xenon-selftest-page-base=http://127.0.0.1:8765/ \
       --disable-features=RWHVMacHasFocusReturnsFalseForNonKeyWindow,SuppressFullscreenFromUnfocusedView
    $S --xenon-selftest=fullscreen --disable-features=...same...
    $S --xenon-selftest=app --app=http://127.0.0.1:8765/xn-app.html

`settings` (`$S --xenon-selftest=settings`): Xenon prefs, the 3-dot menu, and every Settings entry point (IDC_OPTIONS, app menu Settings…, Cmd+, key equivalent, AppController `-showPreferences:` / `-commandDispatch:`, DevTools in front) opens exactly one native Settings window on the test display and no chrome://settings tab; run alone it then closes every window and checks Settings… with no browser window.

`text` (`$S --xenon-selftest=text`, no fixtures): no visible text says "Helium" (app and Dock menu, window titles, tooltips, `chrome://settings` subpages, About, flags, version, crashes, extensions; licence and credits lines are allowed). User-visible `.grd`/`.grdp` strings and flag texts are rebranded in `xenon-branding.patch`.

`crosswindow` (`$S --xenon-selftest=crosswindow`, no fixtures): two (then
three) real windows side by side, never activated; rows dragged between
their sidebars move the same WebContents and item (gap, active tab, strip
order), a drop on a page or an incognito sidebar flies back, a window whose
only tab is dragged out closes, same-window reorder still works. Also run
by `windows`.

`windows`: Cmd+1...9 / Ctrl+Tab with a hidden favorite page; keyboard shortcuts
through `-[NSWindow performKeyEquivalent:]` (Ctrl+Tab, Cmd+Opt+arrows,
Cmd+Shift+[ ], Cmd+D, Cmd+Shift+A, ...), Xenon's menu items in Chromium's
menu bar, bubble anchors (page info, permission, zoom bubble, dialog top) and
extension commands with an unpacked test extension (`_execute_action` popup
anchored in Xenon's toolbar, named command; also in the default run); incognito and
guest (private look, one space, no favorites, `Xenon State` byte-identical
before / after); `window.open` popup (no Xenon, renders, a link from it lands
in the current space, closes cleanly); undocked DevTools and document PiP (no
Xenon); move tab to new window (keeps its space). The fullscreen scenarios
switch macOS Spaces on the screen, so `windows` skips them unless
`--xenon-selftest-fullscreen` is passed (`--xenon-selftest=fullscreen` runs
only them). The
fullscreen part toggles the test window itself (`toggleFullScreen:`),
parks `XNBoxView.testPointerLocationInWindow` mid-window (the real pointer
is ignored), checks contents = fullscreen window bounds, square corners,
hidden sidebar / strip, peek, top-edge reveal + conceal, page fullscreen from
browser fullscreen and from a window (`requestFullscreen()` with a test user
gesture; the two features above let a non-key window's page be "focused"),
restored rects and radii, then gives the focus back to the previously
frontmost app. `app` starts without a Xenon window (from the contents frame
hook) and checks the app window has Chromium's frame. Every scenario fails
on new `Xenon*` crash reports in ~/Library/Logs/DiagnosticReports.

#### Fullscreen verification (done)

Selftests, with `--disable-features=RWHVMacHasFocusReturnsFalseForNonKeyWindow,SuppressFullscreenFromUnfocusedView`
and `--xenon-selftest-page-base=http://127.0.0.1:8765/`: `--xenon-selftest=fullscreen`
30 PASS / 0 fail; `--xenon-selftest=windows --xenon-selftest-fullscreen` 74 PASS / 0 fail.
An earlier 73-assertion run with 5 page-fullscreen failures logged Chromium's
"Cannot enter fullscreen without a transient activation": the test page never got the
activation (environment / focus), not a Xenon regression. Rerun is clean.

Real-pointer sweep (CGWarpMouseCursorPosition + posted mouseMoved, green light click, a
page with a `requestFullscreen` button): browser fullscreen edge to edge with sidebar and
strip hidden; cursor at x=1 peeks the sidebar with one set of traffic lights; centre hides
it in under 0.8s; top edge reveals strip + menu bar and centre hides them; green light
exits to the restored window. Page fullscreen from a window: page only, no peek at the left
edge, top edge shows only AppKit's own titlebar and menu bar (no Xenon strip); holding Esc
restores the window. Posting Ctrl+Cmd+F to the pid did not toggle fullscreen; click the green light.

### Model

One-way data flow (docs/xenon-shell-plan.md): views send commands to a
Space's engine (`XNSpaceEngine`, xn_space_engine.h; the model protocol
extends it), Chromium applies them, the engine emits an `XNSpaceEvent` and
its `XNSpaceStore` (xn_space_store.h) applies it and posts
`XNSpaceStore*DidChangeNotification` (object = the engine). Views read only
`model.store`; nothing but the engine's events changes a store. Changes
Chromium makes by itself (links, `window.open`, extensions, crashes,
background loads) reach the store the same way, and every member keeps
emitting while its Space is hidden. The views are bound to one engine at a
time (`XNBrowserWindowController.model`, also `XNSidebarView.model`,
`XNToolbarBubbleView.model`); a Space switch sets it.
Views only see `id<XNBrowserModelProtocol>` (xn_browser_model.h).
`XNMockEngine` (standalone/xn_mock_engine.h) is the in-memory stand-in
(standalone, UI tests): one per Space, each with its own store, fake pages
and loading, listed by an `XNMockWindow` that rebinds the shell like
`XNWindowHost`. `XNChromiumBrowserModel` wraps `TabStripModel`: one stable `XNTab` per
WebContents (title, visible URL, real favicon via `ContentFaviconDriver`,
loading, can go back / forward). Spaces and Arc-style pins are Xenon
items in Xenon State (see "Persistence & favorites"); each WebContents
carries the id of the item it shows (`WebContentsUserData`). New tabs join
the space a Xenon command opens them in, else their opener's, else the
current one. The sidebar lists the current space (pinned first, each
section in item order, loaded or not); the current space always follows
the active tab, and switching to a space with no open page opens a New Tab
page there. Commands: select = `ActivateTabAt` (or open an unloaded
row's URL), close = `CloseWebContentsAt` (picks a loaded neighbour in the
same space first) or drop the item, reorder / pin / move to space = item
order (the strip follows), duplicate = `chrome::DuplicateTabAt`,
command bar Enter = `Navigate()` with `NEW_FOREGROUND_TAB` (input resolved by
`AutocompleteClassifier`, i.e. the profile's search engine), Cmd+L Enter =
`CURRENT_TAB`, back / forward / reload / stop = `chrome::ExecuteCommand`.
Command bar suggestions are Chromium's autocomplete (see "Autocomplete").
Spaces, pins, favorites and the archive persist: see "Persistence &
favorites".

### Media controls on tabs

Rows (and favorite tiles, as corner badges) show a mute button while the
tab is audible (Chromium: `RecentlyAudibleHelper`, the source of the
AUDIO_PLAYING / AUDIO_MUTING tab alerts; muted state = "Unmute Tab") and a
pause button while its media session plays; pausing from it
(`MediaSession::Suspend(kUI)`) shows "play" until the media plays again or
the tab navigates. Each WebContents has one media watcher. Row refreshes bind
it weakly to the current model, so only that model receives media changes.
`XNTabMediaControlsView` (xn_sidebar_view.h): its own click targets, fade /
scale in and out, instant with Reduce Motion. Tests: standalone
`TestMediaControls`, selftest phase `media`. Decisions: docs/xenon-decisions.md (I5).

### Spaces are profiles

Every Space is its own Chromium profile (own cookies, storage, logins,
history, passwords, extensions), one Space per profile. The Space list is
browser-wide (`XNSpaceRegistry`, local state `xenon.spaces`); each profile's
`Xenon State` holds its one Space's tabs / pins / folders / favorites /
archive (version 4). A user data dir from phase F (several Spaces sharing a
profile) is split when the registry is first read: each profile keeps its
first Space, every other one moves to `Space <id>` with its records
(`xenon::SplitSharedProfileStates`, queued on the one state sequence ahead of
any state read), cookies and logins stay behind. A Browser belongs to one
profile, so a Xenon window is a host (`XNWindowHost`) with one Browser per
Space (members keyed by Space id), all in ONE native window
(`XNHostWindow`, owned by no Browser): each Space's content view (its page)
lives in it, its own Chromium NSWindow is a never-shown proxy. The window
has ONE Xenon view set, its shell (`XNWindowHost.shell`, an
`XNBrowserWindowController` made with `shared:YES`): sidebar, strip,
loading bar, command bar, find bar, permission prompt, Pathfinder popup,
downloads, empty state, background + blend, window controls and hot zones,
on top of every page in the host's content view, with one event monitor and
one responder-chain link. Each engine's `XNSpaceStore` holds exactly its own
Space; the host is the window's `XNSpaceList` (every Space in registry order,
each read from its engine's store; `model.spaceList`), which the switcher,
the swipe's neighbour page and Settings read. Switching slides the sidebar
(slide, colour blend, empty state as before), rebinds the shell to the
target Space's engine (`model` setter; `XNShellState` is untouched), then
swaps the page views at the incoming page's first frame (no window is
ordered). A target whose engine is not ready yet (a new Space, a Browser
made again) is waited for; nothing stands in for it. A permission request
goes into its Space's store, so the shell shows it whenever it shows that
Space, also one that came while the shell was bound elsewhere. Chromium's per-Browser UI (find bar, permission prompt, Pathfinder
popup) draws in the shell only while it shows that Browser's Space
(`XenonWindow::ShellShowsThis()`; an open find bar comes back on
`ShellBound()`). Every Space's Browser
is created up front (about 80 MB per Space; lazy creation decided against,
see docs/xenon-decisions.md). Closing a Space's last tab keeps the window on
that Space with its empty state; a hidden Space's dialogs wait for it. Moving a tab
to another Space reopens its URL there. New Space = a new profile; Delete
Space = confirm, then the Space and its profile are deleted ("cookies ...
erased"); the last Space is never deleted. Details and reasoning:
docs/xenon-decisions.md ("Spaces are profiles"). Selftests: `spaces-1`,
`spaces-2` (new profile per Space, cookie isolation across a restart, delete
removes the profile), `spaces-migrate`, `spaces-migrate-2` (a phase F user
data dir split 1:1, then a restart), `shared`, `shared-close` (one window: visibility,
routing, geometry, delete, Cmd+N, close), `shared-fs` (fullscreen without
macOS Spaces: `XNHostWindow.simulatesFullscreen` gives a screen-sized frame,
the fullscreen style bit and the will/did notifications; AppKit's own
transition is not exercised), `shared-frames` (ScreenCaptureKit capture of the
host window across two Space switches between a red and a blue page, PNGs in
/tmp/xenon-switch-frames; skips itself, saying so, without Screen Recording
permission; `open -g -n` gives the app no permission, a direct launch of the
binary from a permitted terminal does), `shared-pointer` (four Spaces; mouse
moves and cursor updates, sent as AppKit sends them for Chromium's tracking
area, over sidebar, toolbar and page during and after switches, minimise,
a Browser made again, Space deletes: `[contentView hitTest:]` never answers
outside the host's content view, which looped AppKit's cursor-update
forwarding until the stack ran out), `shared-slide` (live page blend:
mid-gesture both pages are stacked in place, the incoming one blended at the
sidebar's progress and following the finger, cancel blends back and puts the
incoming page back to sleep, release rides the spring and swaps Chromium's
state only on landing, a click slide blends the pages too; the window's
first frame at launch and after Cmd+N has its chrome and a drawn or covered
page area), `tour` (every walkthrough button takes a real click; installing an
extension opens no dialog), `popover-click` (puzzle and downloads popovers: the window
server's alpha-aware hit test finds the popover over all of its content,
presses inside it never reach the page, a press or move that lands in the
browser window under it stops at the pointer shield while the page beside it
still takes clicks; with two real downloads the popover keeps its height
while a row is pressed and across same-row rebuilds, and a click on a
finished row opens it once, stubbed, and closes the popover). A slide driven by the sidebar blends the two Spaces' page views
in place with its progress (`-slideFromSpace:toSpace:progress:side:`, the
upper view's opacity; the shell's backdrop above both shows only the page
area); a shown page without a frame is covered by the backdrop
(`pageHoleClosed`), never a see-through hole. Every member's content view and
the shell live inside the host's content view (`XNHostContentView`), not
beside it in the frame view.

### Persistence & favorites

**Own storage only.** (Since Spaces are profiles: the Space list is in the
registry, see above; a profile's state holds its one Space.) Everything Xenon
keeps lives in `XNProfileState`
(chromium/xn_profile_state.h), one per Profile (Profile user data), shared by
all its windows, saved as JSON in `<profile dir>/Xenon State` by
`base::ImportantFileWriter` (atomic, 1s debounce, one BLOCK_SHUTDOWN sequence
for every profile,
flushed when a window goes and when the profile goes away), read
asynchronously at the first window's layout. Chromium bookmarks, Chromium
pinned tabs and Chromium session restore are not used for it. Incognito and
guest profiles get an in-memory state, never written. The file holds state
only; settings are Chromium prefs (see "Settings").

**Schema (version 4).** `spaces` (the one space: id, name, emoji,
pinned-collapsed), `folders` (id, name, space: 0 = favorites area, parent,
collapsed; saved and loaded, no UI yet), `favorites` and `tabs` (items),
`archive` (title, URL, favicon URL + PNG, time; newest first, max 50). An
item is only what an unloaded row needs: `id` (uuid), `url`, `title`,
`favicon_url`, `favicon_png` (base64, 32px, so rows show the real icon
without loading anything), `space`, `folder` (nullable), `pinned`,
`last_active`. Order is array order. No back / forward history. Unpinned
New Tab pages are not saved. Version 1 files (ea34724: tab records tied to
Chromium's session data via a `xenon_tab_id` extended-info entry) are
migrated: favorites, archive and pinned tabs are kept, unpinned records are
dropped, and the file is rewritten as version 4.

**Lazy tabs.** At launch the window's rows come from the file with no
WebContents (`XNTab.unloaded`, drawn like any other row, Arc style: saved
title + favicon). Selecting a row (click, Cmd+1...9, Ctrl+Tab, command bar
"open tabs") or a favorite tile opens its saved URL in a new tab
(`PAGE_TRANSITION_AUTO_BOOKMARK`); an untouched blank New Tab page that was
showing (the startup tab, an empty space's tab) is closed, so a click opens
exactly one tab. Switching to a space with no open page opens a New Tab page
there; saved rows never load by themselves. Closing the active tab picks the
nearest loaded neighbour in the space (else a New Tab page). A WebContents
carries its item id (WebContentsUserData); a loaded tab keeps its item's
URL, title and favicon current as it navigates (a favorite keeps its saved
URL; only its icon follows the site). Unloaded rows: close = remove the
item; drag, pin / unpin, move to another space, duplicate (opens a copy),
add to favorites and auto-archive (by the saved `last_active`; an active
tab is saved as active "now") all work on them. The sidebar is built from
the items, not from the tab strip; the hidden strip is re-sorted to sidebar
order afterwards (deferred: the strip cannot change inside its observer).

**Chromium restore is off for Xenon windows.** One guarded hook,
`SessionService::ShouldRestoreWindowOfType()`, returns false for
`TYPE_NORMAL` while XenonUI is on (`xenon::OwnsNormalWindowSessions()`): the
session service neither records normal windows nor restores them (startup
"Continue where you left off", `--restore-last-session`, crash restore,
"reopen closed window" across restarts). On quit Xenon records only the front Space
as the startup profile. On launch, even if an older session or a crash left
several active profiles, one main window hosts every Space. Chromium's saved
popup and app windows are skipped during local session restore. New windows,
popups and explicit app launches remain available. Incognito has no session service. The
window starts with Chromium's one blank tab, then the sidebar fills from the
file. Closed-tab restore (Cmd+Shift+T within a run) is unchanged: it opens a
new tab in the current space. Xenon never changes the startup setting.

**Windows (decision).** Spaces, folders and favorites belong to the profile
and show in every window; each window has its own current space and its own
tabs. Each tab item has a runtime owner (never saved). At launch all saved
tabs are unowned and the first window adopts them all; Cmd+N windows start
empty. A tab moved to another window takes its item along (same id; Move
Tab to New Window keeps its space, a drop on another window's sidebar puts it
in that window's current space at the gap). Closing a window removes its unpinned
tabs for good; pinned tabs and favorites only close, and another window of the
Space (or the next one opened) takes the pinned ones over. Quitting keeps everything (every window's tabs come back in the
first window). A favorite can be open in several windows at once.

**Favorites.** Up to 12 (`kXNMaxFavorites`), 4 per row, the row wraps.
- Add: tab context menu "Add to Favorites", or drag a tab row onto the
  favorites (the tiles tint; with no favorites a "Drop to add to Favorites"
  zone shows above the space header; the drop index follows the pointer).
  The tab moves into the favorites (Arc): its WebContents becomes the
  favorite's open page, an active tab becomes the selected favorite.
- Tile menu: Open in New Tab (current page as a space tab), Copy Link,
  Remove from Favorites (an open page stays as a normal tab of the current
  space). Drag a tile onto another to reorder (released away from the
  favorites = cancelled).
- Behaviour (Arc): a favorite is its own tab. Helium strategy: its page is a
  real WebContents in the TabStripModel tagged with the favorite id and kept
  out of every space's list (so Xenon's space-scoped commands never touch
  it); clicking a tile activates it, or opens the saved URL in a new tagged
  WebContents. Cmd+W returns to the space's tab and closes that WebContents
  (CLOSE_NONE, no history entry); the tile stays on its saved URL. Tiles
  show the open page's favicon, else the favicon database's for the saved
  URL. Cmd+1...9 and Ctrl+(Shift+)Tab go through Xenon (command hook) and
  use the sidebar order of the current space, so hidden favorite pages never
  count.
- Standalone (mock engine): in memory only.

**Self-tests.** `--xenon-selftest=<scenario>` runs one scenario (out dir
/tmp/xenon-selftest):

    S="open -g -n -W out/Default/Xenon.app --stderr /tmp/xn.log --args \
      --user-data-dir=/tmp/xenon-persist --use-mock-keychain --no-first-run \
      --disable-backgrounding-occluded-windows \
      --xenon-selftest-favicon-url=http://127.0.0.1:8765/fav.html"
    $S --xenon-selftest=persist-1                         # fill, quit
    $S --xenon-selftest=persist-2 --restore-last-session  # lazy restore
    $S --xenon-selftest=favorites
    $S --xenon-selftest=archive --archive-after=5          # auto-archive; --archive-after overrides the interval for this run only (not persisted)

persist-1 sets Chromium's startup setting to "Continue where you left off",
resets Xenon, builds Home (P1 pinned, U1, U2, U3, the favicon page,
pinned-collapsed) and Work (W2 pinned, W1), two favorites (F2 in a folder),
archives W3 and quits with Work / W1 current. persist-2 (also passing
`--restore-last-session`) checks: one window whose strip holds only one
blank tab (Chromium restored nothing), spaces / order / emojis / pins /
pinned-collapsed / favorites / folder / archive / current space, every row
and tile unloaded, no duplicate items, a saved favicon on an unloaded row,
saved last-active times, schema version 2; a row click opens exactly one tab
on the saved URL (replacing the blank tab, same row, no back history), a
second click opens nothing, a tile click opens one tab; unloaded rows:
unpin, move to Home, space switch opens a blank tab only, sidebar drag
reorder, close, archive; the file follows; a navigating tab updates its
item; a version 1 file migrates. Then it resets Xenon (the full self-test
also resets at its start). favorites: context menu add, drag onto the row,
click = same WebContents, navigate inside, Cmd+W reset + reopen, Open in New
Tab, tile drag reorder, Remove from Favorites. The standalone suite covers
the same UI against the mock (`TestFavoritesEditing`: wrap, drop index,
empty drop zone, full at 12).

### Keyboard shortcuts and menu bar

Chromium's key equivalents arrive at the (still Chromium-owned) window,
`ChromeCommandDispatcherDelegate` maps them to `IDC_*` commands and
`BrowserCommandController::HandleCommandWithDisposition` forwards to
`XenonWindow::HandleCommand` first (hook above), so a command that would act
on the hidden tab strip is redirected to the sidebar. Standard Chromium
meaning is kept unless Xenon needs the key.

| Keys | Chromium command | Under Xenon |
|---|---|---|
| ⌘T | `IDC_NEW_TAB` | command bar (new tab) |
| ⌘L, Open Location | `IDC_FOCUS_LOCATION`, `IDC_FOCUS_SEARCH` | command bar (current tab) |
| ⌘W | `IDC_CLOSE_TAB` | closes the sidebar tab (or dismisses the bar) |
| ⌃⇥ / ⌃⇧⇥ | Xenon (Next / Previous Recent Tab) | the recent-tab switcher (`xn_tab_switcher.h`): the current Space's six most recently visited tabs, held like ⌘⇥, a tap toggles to the previous tab. Runs from the shell's key monitor before the page; Chromium's ⌃⇥ menu key is cleared |
| Tab > Next / Previous Tab | `IDC_CYCLE_TO_NEXT_TAB` / `PREV` | next / previous tab of the **current space** (sidebar order, wraps; hidden favorite pages never count). No default key (rebindable) |
| ⌘⇧] / ⌘⇧[, ⌃PgDn / ⌃PgUp, ⌘⌥→ / ⌘⌥← | `IDC_SELECT_NEXT_TAB` / `PREVIOUS` | same (⌘⌥← / → stay Chromium's tab keys, so spaces use ⌃⌘←/→) |
| ⌘1...8, ⌘9 | `IDC_SELECT_TAB_n`, `IDC_SELECT_LAST_TAB` | n-th / last tab of the current space in sidebar order |
| ⌃⇧PgDn / ⌃⇧PgUp, Tab > Move... | `IDC_MOVE_TAB_NEXT` / `PREVIOUS` | moves the tab one place in the sidebar (within its pinned / unpinned section) |
| ⌘D, Bookmarks > Bookmark This Tab | `IDC_BOOKMARK_THIS_TAB` | toggles the bookmark (no star, no Chromium bubble) |
| ⌘⇧A, Tab > Search Tabs | `IDC_TAB_SEARCH` | command bar (it lists the open tabs) |
| Tab > Pin Tab | `IDC_WINDOW_PIN_TAB` | pins / unpins the sidebar tab |
| Tab > New Tab to the Right | `IDC_NEW_TAB_TO_RIGHT` | command bar |
| Tab > Close Other Tabs / Close Tabs to the Right | `IDC_WINDOW_CLOSE_OTHER_TABS` / `..._TO_RIGHT` | this space's tabs only (never other spaces or favorites) |
| ⌘⌥L (and Downloads) | `IDC_SHOW_DOWNLOADS` | Xenon's downloads popover |
| tab group keys, ⌘⇧L (zen), ⌘⇧M (avatar) | `IDC_*GROUP*`, `IDC_TOGGLE_ZEN_MODE_TOP_CHROME_PIN`, `IDC_SHOW_AVATAR_MENU` | swallowed (their UI is the hidden Chromium chrome) |
| ⌘N, ⌘⇧N, ⌘⌥N | new window, incognito, split tab | Chromium's |
| ⌘, | app menu Settings… (AppController `-showPreferences:`, not a command) | Xenon's native Settings window (`xenon::ShowNativeSettings`); "Chromium Settings…" opens `chrome://settings` |
| ⌃⌘S | Xenon | toggle sidebar (also View menu) |
| ⌃1...⌃9 | Xenon | select space n |
| ⌃⌘→ / ⌃⌘← | Xenon | next / previous space |
| ⌃⌘N | Xenon | new space (⌘⇧N is incognito) |

User shortcuts (Settings > Shortcuts): the table above lists the defaults.
`xn_shortcuts.{h,mm}` is the model (registry of the commands Xenon owns,
canonical combos ⌃⌥⇧⌘ + key, parsing of any typed form, conflict / reserved
checks, search, persistence). Bindings live in local state `xenon.shortcuts`
(JSON, only customized commands; standalone: NSUserDefaults `XNShortcuts`),
installed by `chromium/xn_chromium_shortcuts.mm` (`EnsureShortcuts`, which also
maps command ids to `IDC_*` menu tags). They take effect in two places:
`XNShortcutApplyToMenu` rewrites the key equivalents of matching main-menu items
(Xenon's by action + tag, Chromium's by `commandDispatch:` + IDC tag, Settings…
by `IDC_OPTIONS`; items at their default are never touched unless Xenon changed
them before), and `XNShortcutPerformKeyEvent` (the attached event monitor /
`XNBrowserWindow` interceptor) runs a Xenon-priority binding before the page.
Website-priority bindings (default for combos pages use: ⌘K, ⌘/, ⌘F, ⌘L...)
are left to the page and then reach the menu. Chromium accelerators at their
default stay on Chromium's own path; Helium rewrites menu accelerators on window
activation, so the bindings are re-synced on every modified key-down and on
`NSWindowDidBecomeKey`. Chromium accelerators Xenon does not own (⌘W, ⌘1...9,
⌘P, ⌘F...) are a read-only list and count as conflicts. Selftest:
`--xenon-selftest=shortcuts`.

Extension install (`chromium/xn_chromium_extension_install.mm`): Chromium's
"Add extension?" dialog is Xenon's card (`XNPermissionPrompt.installCard`),
centred over the dimmed page of the tab that asked. Return adds, Esc cancels;
adding is ignored for a double click interval after the card appears. The card
and the "Open App?" prompt share `PageModalDialog` (`xn_page_modal.{h,mm}`).
Chromium's dialog stays for windows without Xenon chrome and for administrator
and parent requests. New extensions are not pinned
(`patches/xenon/xenon-no-auto-pin.patch`). Selftest:
`--xenon-selftest=extension-install`.

Recent-tab switcher (`xn_tab_switcher.{h,mm}`): each Space's store records
the order tabs were shown in (`XNSpaceStore.recentTabs`, from every event's
active tab; seeded once from the saved `lastActiveDate`). The commands Next /
Previous Recent Tab (⌃⇥ / ⌃⇧⇥) start a session that holds the binding's ⌃ / ⌥ /
⌘ (read from the key event, `XNShortcutCurrentKeyEvent`); while it runs the
shell's key monitor gives it every key and flags change first, so the page sees
none of them. The panel shows on the first press, with no delay or animation.
Previews: `-[XNSpaceEngine thumbnailForTab:completion:]`
(Chromium: a surface copy of the shown page, else `ThumbnailTabHelper`'s
preview from when the tab was left). Selftest: `--xenon-selftest=tab-switcher`;
standalone `TestTabSwitcher`.

Menu bar: `XenonWindow` installs Xenon's items into Chromium's main menu once
(`InstallMainMenuItems`, first window): a **Spaces** menu after Tab (New
Space, Rename Space, Next / Previous Space, Select Space 1...9; items past the
number of spaces hide), **Toggle Sidebar** at the top of View, **Recently
Archived** (lazily filled submenu) after Forward in History and **Archive
Tab** at the end of Tab. Pin Tab, Copy URL, Open Location, New Tab and Search
Tabs are Chromium's items and are not duplicated (their commands are hooked
instead). All Xenon items are nil-targeted: the window controller sits in the
responder chain of the Chromium window, answers the actions and
`validateMenuItem:` (disabled when no Xenon window is key, in private windows
for spaces, `Archive Tab` for pinned / favorite / new-tab pages). The Recently
Archived item carries the tag of Forward because `HistoryMenuBridge`
asserts on unknown History item tags. The standalone app's main menu uses the
same builders (`XNCreateSpacesMenuItem()` etc., `xn_commands.h`).

Extension commands: named `chrome.commands` register on the BrowserView's
FocusManager (`ExtensionKeybindingRegistryViews`, no UI) and work unchanged.
`_execute_action` stays registered by Chromium's hidden extensions toolbar,
whose popup anchor is redirected (hook above) to the action's button in
Xenon's strip (the puzzle button when unpinned). Xenon's own view-model
delegates keep `RegisterCommand()` empty: a second registration of the same
accelerator would race with the hidden one (only one high-priority handler
per accelerator).

Bubble anchors: Chromium bubbles anchored to the hidden location bar /
toolbar use a zero-size views anchor whose bounds are asked from the Xenon
toolbar whenever the bubble positions itself (so they follow the window):
the lock icon for page info, permission prompts and zoom, the downloads button
for app-menu style bubbles. Native sheets and constrained dialogs hang from
the strip's bottom: `XenonBrowserViewLayout` reports the strip as the hidden
toolbar's bounds (`GetDialogTop`).

### Find bar and permission prompts

Both are native Xenon views driven through Chromium's own interfaces.
`chromium/xn_chromium_find_bar.{h,mm}`: `XenonFindBar` implements `FindBar` /
`FindBarTesting` (created by the hook in `BrowserView::CreateFindBar`); it shows
`XNFindBarView` (glass capsule top right of the page, above the sidebar) through
`-[XNBrowserWindowController showFindBarAnimated:]` and forwards typing, Enter,
Shift+Enter, the arrows and Esc / X to `FindTabHelper` / `FindBarController`;
results come back through `UpdateUIForFindResult`. Per-tab state, Cmd+G and the
find pasteboard stay Chromium's. `chromium/xn_chromium_permission_prompt.mm`:
`XenonPermissionPrompt` (a `permissions::PermissionPrompt`, created by the hook at
the top of `CreatePermissionPrompt`) shows `XNPermissionPromptView` under the lock
(`-showPermissionPrompt:`), or only a chip in the omnibox for quiet requests;
Allow / Allow this time / Block / X call `Accept` / `AcceptThisTime` / `Deny` /
`Dismiss`; a tab switch destroys it and Chromium rebuilds it. The page embedded
permission element (`<usermedia>`, e.g. Meet's "Use camera") gets
`XenonEmbeddedPermissionPrompt`, Chromium's `EmbeddedPermissionPrompt` flow in
the same view: one screen per `EmbeddedPermissionPromptFlowModel::Variant` (ask,
previously allowed / not allowed, administrator, waiting for the macOS prompt,
macOS has it off with a System Settings button), the same delegate calls, the
page covered by a clear `XNPermissionScrimView` (a click dismisses), anchored under the
element; a tab switch ignores the request. Pointer / keyboard lock and the
geolocation accuracy chooser stay Chromium's. See `PROMPTS.md`
for every other built-in bar and prompt. Selftests: `--xenon-selftest=find`,
`=permissions`, `=pepc` (fixture server, fake macOS permissions), `=prompts`
(all also run in the default self-test except prompts and pepc).

**External protocol ("Open <App>?").** `chromium/xn_chromium_external_protocol.mm`
takes `ExternalProtocolHandler::RunExternalProtocolDialog` in windows with Xenon
chrome (the hook falls through to Chromium's `ExternalProtocolDialog` elsewhere)
and shows the permission card as a page modal (`-showPageModal:focus:`): centred
over its own page (split view), Cancel the Return default, no close X, the
permission popover stepping aside meanwhile. It is one of
`WebContentsModalDialogManager`'s dialogs, so tab switches, tab close, cross-site
navigation, queueing and input blocking are Chromium's. Open is input protected
(double click interval after it appears or the window is activated again, no
rapid repeats or held keys) and ignored under a floating (Picture-in-Picture)
window. `--xenon-selftest=external-protocol` (fake scheme, launches intercepted).

### Peek

Arc-style Peek, with one change from Arc (owner's choice): only the card's X
(or Cmd+W) closes it. A click on the dimmed page and Esc do nothing.

- Triggers (`chromium/xn_link_peek.mm`, hooks in `xenon_peek_hooks.h`):
  a main-frame link click with a user gesture in a pinned or favorite tab to
  another site (registrable domain; `PeekNavigationThrottle`, cancels and
  reopens in the peek); shift+click on any link (`NEW_WINDOW` from the page, in
  `BrowserWebContentsDelegate::OpenURLFromTab` / `AddNewContents`); a pinned or
  favorite tab opening a new foreground tab (target=_blank, `window.open()` from
  a click; the opener is kept for `window.open`). `window.open()` with features
  (popups, sign-in) stays a popup. Same-site links stay in the tab. A trigger
  while a peek is open navigates it.
- The page is a `tabs::TabModel` made for the Browser's TabStripModel but not
  inserted: every tab feature (history, find, permissions, downloads, context
  menus, zoom, JS dialogs). `xenon::LinkPeek` is its `WebContentsDelegate`:
  in-page navigation and shift+click stay in the peek; new tabs, keyboard
  shortcuts, file choosers and media requests go to the Browser's delegate;
  `window.close()` closes the peek. One peek per Browser; it stays with its
  Space (hidden while another Space is shown, back on `ShellBound()`).
- View: `XNLinkPeekView` (pure UI, standalone too): spans the window's height
  over the page area's width; a card from the top bar's top to the page's
  bottom with a shadow masked to outside it, a thin frosted strip (square
  bottom; back, forward, host + title, copy link), larger round frosted close
  / open-in-new-tab buttons outside the card's right edge, and a page hole.
  While a peek is open the background (top bar + page) contracts to 98% as
  one window (layer transforms on the toolbar, `_web` and Chromium's content
  view; the backdrop hole follows), shows at 60% (toolbar alpha, backdrop
  hole fill 0.4), blurs a little (CIGaussianBlur 1.5 on those layers) and darkens
  (`XNPeekDimView`, 15% black); all of it is removed on close. The card grows
  from the click point (the last mouse down, else its centre) and shrinks
  back to it on close.
- The WebContents NSView sits in the card (`contentView`, in a rounded
  container), above the Xenon chrome: in the Browser's own content view it
  was under the chrome's backdrop and top bar and showed only through the
  normal page's hole. `SharedWindowSetViewOwner` marks the container with
  the Space's proxy so Chromium finds its widget (menus, bubbles), and
  `[contentView hitTest:]` reaches it. Glass shows in the hole until the page
  has painted, then the page fades in. The rest of the overlay swallows every
  pointer event; the pointer shield owns it too, so the page below never gets
  a hover.
- Commands while open: Cmd+W / IDC_CLOSE_TAB closes the peek; back, forward,
  reload, stop, find (the find bar is moved to the peek) and copy URL act on
  it; Cmd+L shows its URL and Enter navigates it.
- Open in New Tab: `InsertDetachedTabAt(..., ADD_ACTIVE)` with the same
  WebContents (no reload); the Xenon model files it like any tab Chromium
  opened. Close destroys the WebContents.
- Selftest: `--xenon-selftest=peek` (fixtures `xn-peek*.html`; 127.0.0.1 and
  localhost are the two sites).

### Hooks (patches/xenon/xenon-chromium-hooks.patch)

Everything else is new files in xenon-ui.patch. Each hook is guarded by
`BUILDFLAG(ENABLE_XENON_UI)` and marked `// Xenon`.

| Where | What | Why | Rebase risk |
|---|---|---|---|
| `chrome/browser/ui/views/frame/layout/browser_view_layout.cc:148` (`BrowserViewLayout::CreateLayout`, `TYPE_NORMAL`) + include at :27 | returns `xenon::MaybeCreateBrowserViewLayout()` when non-null | the one place that decides how a browser window is laid out: contents in Xenon's rect, all chrome hidden (hidden views cannot take focus) | low: a factory switch; Helium patches the layout impls, not this |
| `chrome/browser/ui/browser_command_controller.cc:706` (`HandleCommandWithDisposition`) + include at :208 | `xenon::HandleBrowserCommand()` first | Cmd+T opens the command bar instead of an NTP, Cmd+L / Cmd+W / Ctrl+Tab act on Xenon (space-scoped); every menu / shortcut / API path funnels here | low: top of a function |
| `chrome/browser/ui/views/frame/BUILD.gn:2996` (`browser_view_layout_core_impl`) | dep on `//chrome/browser/ui/cocoa/xenon:hooks` | link + buildflag header | low |
| `chrome/browser/ui/views/frame/multi_contents_view.cc` (`ShouldUseRoundedFrame`) + include, `BUILD.gn` (`multi_contents_view_impl`) dep | returns false when `xenon::OwnsContentsFrame()` | Helium's rounded frame rounds the page's top corners and adds a margin / ring; Xenon frames the page itself (square top under the strip) | low: top of a function |
| `chrome/browser/ui/BUILD.gn:681` (`browser_command_controller_impl`) | same dep | same | low |
| `chrome/browser/sessions/session_service.cc` (`SessionService::ShouldRestoreWindowOfType`) + include, `chrome/browser/sessions/BUILD.gn` (`impl`) dep on `:feature_hooks` | returns false for `TYPE_NORMAL` when `xenon::OwnsNormalWindowSessions()` | Xenon State is the only source of normal windows' tabs: Chromium neither records nor restores them (no double restore); popups / apps untouched | low: top of a one-line function; `:feature_hooks` is buildflag + a //base-only target, so no GN cycle |
| `chrome/browser/ui/views/bubble_anchor_util_views.cc` (`GetPageInfoAnchorConfiguration`) + include, `views/BUILD.gn` (`bubble_anchor_util_views_impl`) dep on `:feature_hooks` | returns `xenon::BubbleAnchorView()` when non-null | page info, permission prompts, file-system / chooser / safety-tip bubbles anchor at the hidden location bar (window top-left corner); now at Xenon's lock icon (app-menu style bubbles: Xenon's downloads button) | low: top of a function |
| `chrome/browser/ui/views/frame/browser_view.cc` (`CreateFindBar`) + include, `frame/BUILD.gn` (`browser_view`) dep `:feature_hooks` | returns `xenon::MaybeCreateFindBar()` when non-null | the find bar is Xenon's capsule | low |
| `chrome/browser/ui/views/permissions/permission_prompt_factory.cc` (`CreatePermissionPrompt`) + include, `permissions/BUILD.gn` dep `:permission_hooks` | returns `xenon::MaybeCreatePermissionPrompt()` when non-null | native permission popover / quiet chip | low |
| `chrome/browser/ui/views/location_bar/zoom_bubble_manager_views.cc` (`GetZoomBubbleAnchor`) + include, `location_bar/BUILD.gn` (`impl`) dep | same | the zoom bubble anchors at the (hidden) zoom page action | low |
| `chrome/browser/ui/views/extensions/extensions_toolbar_desktop.cc` (`GetReferenceButtonForPopup`) + include, `extensions/BUILD.gn` (`extensions_toolbar_desktop`) dep | returns `xenon::ExtensionPopupAnchorView()` when non-null | a popup opened by a keyboard shortcut (`_execute_action`) goes through Chromium's hidden toolbar delegate (the shortcut stays registered there); it anchors at the action's Xenon button (the puzzle button if unpinned) | low |
| `chrome/browser/ui/views/download/bubble/download_toolbar_ui_controller.cc` (`ShowDetails`) + include, `download/BUILD.gn` (`download`) dep `:feature_hooks` | returns when `xenon::MaybeShowFinishedDownloads()` is true | finished downloads open Xenon's downloads popover, not Chromium's bubble; Chromium's still shows for dangerous / insecure downloads (keep / discard) | low: top of a function |
| `chrome/browser/ui/browser_web_contents_delegate/browser_web_contents_delegate.cc` (`OpenURLFromTab`, `AddNewContents`) + include, `BUILD.gn` dep `:feature_hooks` | `xenon::MaybeOpenURLInPeek()` / `MaybeAddContentsToPeek()` first | Peek: shift+click and a pinned tab's new tabs open in the window's peek | low: top of functions |
| `chrome/browser/chrome_content_browser_client_navigation_throttles.cc` (`CreateAndAddChromeThrottlesForNavigation`) + include | `xenon::MaybeAddPeekNavigationThrottle()` after the metrics throttle | Peek: a pinned tab's link to another site opens in the peek | low |

`xenon_anchor_hooks.h` (declarations only, in the light `:feature` target) holds the two anchor hooks so these low-level targets depend on
`:feature_hooks` only.

`:hooks` is a group: the buildflag header, plus the bridge when enabled. The
bridge only depends on targets the hooked targets already depend on, so the
hooks cannot create a GN cycle (verified with `gn gen` + `gn check`).

## Pathfinder and the native Settings window

Every Settings entry opens `XNSettingsWindowController` (one instance, on the
key window's screen): the app menu's Settings… and Cmd+, (AppController
`-showPreferences:`, hooked: `xenon::ShowNativeSettings` in
`xn_chromium_window.mm`; with no window one is opened first), `IDC_OPTIONS`
(3-dot menu, DevTools, popups) and the sidebar menu; the
Chromium page is still there (Advanced pane: "Chromium Settings…", "Chromium
Privacy Settings…", and chrome://settings). The window is a Safari-style
preferences window: an `NSToolbar` (`NSWindowToolbarStylePreference`) of seven
selectable items picks one pane (General, Appearance, Profiles, Links,
Shortcuts, Privacy, Advanced; the window title is the pane name), panes cross-fade and
the window height follows the pane (timer-driven, top edge and width fixed,
Reduce Motion: instant). The window sits on the browser's own backdrop (base,
Space tint, wash; full-size content view, transparent title bar) with the
pane on a Liquid Glass card like the sidebar's. Every row is 36 pt
(`kSettingsRowHeight`, `SettingRow` / `FormRow` in `xn_settings_support.h`);
taller content keeps its natural height. Old section ids still work (`Spaces`
is Appearance, `Pathfinder` is Links). New panes implement
`XNSettingsPane` (identifier, title, SF Symbol, view, fittingHeight,
willShow / didHide). Profiles pane (`xn_settings_profiles.mm`): the profiles ("N Spaces" each;
add with a new Space or moving an existing one, rename, remove with all its
Spaces) and the selected profile's own settings (search
engine and suggestions, archive time, download folder, links to its
chrome://settings pages, opened in its Space), through the model's profiles
API (`xn_browser_model.h`; Chromium: `chromium/xn_chromium_profiles.mm`,
names in the registry's `"profiles"` key). Writes go to the selected profile,
loaded first if needed; failures show inline. Selftest phase `profiles`.
General (`XNGeneralPane`): default browser (model `checkDefaultBrowser:` /
`makeDefaultBrowser:`, Chromium `shell_integration::DefaultBrowserWorker`),
On startup (`startupBehavior`, `session.restore_on_startup` on every loaded
profile), sidebar and peek. Privacy (`XNPrivacyPane`): Helium's own settings,
browser-wide (one value for every profile and Space): Helium services and
what they may do (extension proxy, bangs, filter lists, services instance),
Global Privacy Control, fingerprinting noise, history / bookmark suggestions,
crash reports. These are what Helium's onboarding (chrome://setup, never shown
in Xenon) and its per-profile settings offer. Model: `browserSettingValue:` /
`setBrowserSetting:value:` (`XNBrowserSettingKey` = Helium pref name);
Chromium: `chromium/xn_helium_settings.{h,mm}` keeps the value in local state
(`xenon.helium_settings`), writes it to every loaded profile and to each
profile loaded later (ProfileManagerObserver), and carries a change made in
one profile's chrome://settings to the others; crash mode is local state
already (`helium::SetCrashReportingMode`). Every attached profile also records
onboarding as done. Deliberately left out: the automatic browser update toggle
(`helium.services.browser_updates`), to become a Xenon General setting later.
Polish: every control, row and pane is
labelled for VoiceOver (base pass in `xn_settings_pane.mm`; the standalone test
`TestSettingsAccessibility` fails on an unlabelled control); Tab / Shift-Tab are
handled by the window and walk the pane's controls in reading order, table
rows included (`-keyViewOrder`); the window remembers its top-left corner and
last pane in `Xenon Settings Window.plist` (user data dir; `stateFileURL`,
`XNSettingsSectionLastUsed`). Summary: docs/xenon-settings-menu.md, decisions in
docs/xenon-decisions.md ("Phase G").
Pathfinder routing is always automatic: a matching rule routes at once (with
Undo) unless its action is Ask (then the popup asks); new rules are Auto.
The target "Last active profile" (`kXNPathfinderLastActiveProfileID`) leaves
the link in the profile it opened in: a link from another app opens in the
profile used last. It replaces the retired Ignore action (stored `ignore`
rules load as it) and is what "Don't ask again" adds.
There is no global auto-routing switch, no per-rule "Always" and no "close the
original tab" option: a tab opened only for the routed link always closes
(Switch), an Auto route keeps it for Undo. Retired keys (`always`,
`autoRouting`, `closeOriginal`) are dropped on load. Model and
matcher: `xn_pathfinder.{h,mm}`; popup: `xn_pathfinder_popup.{h,mm}`; Chromium
bridge: `chromium/xn_chromium_pathfinder.{h,mm}` (rules in local state pref
`xenon.pathfinder`). Details and assumptions: docs/xenon-decisions.md
("Native Settings window", "Pathfinder"). Tests: standalone `--uitest --only=Pathfinder`
/ `--only=TestSettingsWindow`, selftest phase `pathfinder` (fixtures `/pf/*` in
`chromium/xn_slow_server.py`).

## Settings

One home: **chrome://settings > Appearance > "Xenon"** (a card in place of
Helium's Layout card). Everything is a Chromium profile pref, observed live
(`PrefChangeRegistrar` in `XNChromiumBrowserModel`; changes post
`XNBrowserModelSettingsDidChangeNotification`, windows apply them at once).
`Xenon State` keeps spaces / tabs / favorites / archive, not settings. The
native Settings window (see "Pathfinder and the native Settings window") is
what Settings… / ⌘, open; chrome://settings is reached through "Chromium
Settings…" and the window's own buttons (`-openSettingsPage:`).

| Setting | Pref | UI | Where it was |
|---|---|---|---|
| Archive inactive tabs after (12 h / 24 h / 7 d / 30 d / never) | `xenon.archive_after_seconds` (int, 43200) | Xenon card | NSUserDefaults `XNArchiveInterval` (migrated once, `xenon.defaults_migrated`) |
| Show the sidebar | `Xenon Shell State` file (`sidebar_visible`, true), see below | native Settings > General | Local State `xenon.browser_sidebar_visible` (moved once, then cleared) |
| Mode (system / light / dark) | `browser.theme.color_scheme2` (Chromium's) | Xenon card | pref + NSUserDefaults `XNAppearanceChoice` mirror (kept as the in-process / standalone cache) |
| Show progress bar | `helium.browser.show_progress_bar` (Helium's) = Xenon's loading bar | Xenon card | Helium layout page |

**Shell state (xn_shell_state.h).** Whether the sidebar is docked and whether
it is peeking (a hidden one always peeks at the left edge), the chrome mode, the toolbar
reveal, the Space the views are bound to and the swipe position are one
`XNShellState` per Xenon window, owned by its one view set, so a Space
switch or a swipe landing never changes it (no replay, no per-Space copy). The sidebar toggle (header button, ⌃⌘S, menu) changes this
window's state; Settings > General sets every open window. The docked
choice is saved at once to `<user data dir>/Xenon Shell State` (JSON,
`version` 1) and each new window starts from it. The first start with the
file absent moves the Local State key into it and clears it. Fullscreen
never docks; the docked choice comes back on exit. Selftests: `shell-1`
(header button, switch, swipe landings, a peek across a switch), `shell-2`
(relaunch keeps it), `shell-migrate`.

Hooks: prefs registered in `browser_ui_prefs.cc` (`chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.{h,cc}`,
in the `:feature` target), settings_private allowlist (`prefs_util.cc`),
loadTimeData `xenonUi` + strings (`settings_localized_strings_provider.cc`,
`settings_strings.grdp`), the card (`appearance_xenon_page.*`, registered in
`appearance_page_index`). While Xenon is active (`xenonUi`) these Helium /
Chromium settings do nothing and are hidden: Layout card (layout, vertical
tabs, centered / minimal location bar, zen mode; progress bar is mapped to
the Xenon card), rounded frame, native frame materials, tab styling (glass),
home button, bookmarks bar, tab groups in the bookmarks bar, customize
toolbar, page zoom indicator, Ctrl+Tab MRU, and in Behavior: new tab next to
active, MRU tab cycling, vertical collapse shortcut, auto-pin tab groups,
split view drag and drop.

### Toolbar gear and 3-dot menu

The strip ends with `settingsButton` (gear, opens chrome://settings/appearance:
the page with the Xenon card) and `moreButton` (ellipsis). The menu
(`XNCreateBrowserAppMenu`, xn_commands.mm) is built per click from the model:
New Tab / Window / Incognito Window; History, Downloads, Bookmarks; a Zoom row
(- value + and a fullscreen button, buttons keep the menu open); Print, Find,
Save Page As; More Tools (Extensions, Task Manager, Developer Tools, Clear
Browsing Data); New Space, Recently Archived, Toggle Sidebar; Settings, Help
(About, Help Center); Quit. Each browser item has tag = `XNBrowserCommand`;
`XNChromiumBrowserModel` maps it to `IDC_*` (`chrome::ExecuteCommand`, enabled
by `chrome::IsCommandEnabled`, key equivalent read from Chromium's Mac main
menu item with that tag, so Helium's custom shortcuts show). Left out because
they cannot work under Xenon: Cast, tab groups, profile / avatar, bookmarks
bar toggles, the Chromium zoom bubble. Tests build the menu and call the
actions (`XNAppMenuHandler`), never pop it up (`menuPresenter` hook).

## Loading bar, colour mode, favorites drop box

- `XNLoadingBarView` (xn_views): 2pt line + comet head on the strip / page
  seam, as wide as the web contents, never takes clicks. Driven by
  `XNTab.loadProgress` (Chromium: `WebContentsObserver::LoadProgressChanged`
  of the active tab -> `XNSpaceStoreLoadProgressDidChangeNotification`;
  mock: the fake load). Glides without jumps, runs to the end at 100%, fades
  0.3s. A different tab snaps to its own state. Fullscreen with the strip
  hidden: the top of the page.
- Appearance (gear menu > Appearance, or the Xenon card's Mode dropdown) works in Helium too:
  `XNApplyAppearance` sets NSApp / window appearance and calls a handler that
  stores `ThemeService::SetBrowserColorScheme(kSystem/kLight/kDark)` (profile
  pref; web `prefers-color-scheme` and Chromium UI follow). A window syncs
  Xenon from the pref when it opens.
- Empty favorites show a dashed 40pt drop box below the traffic-lights row
  ("Drag tabs here for Favorites"); it highlights as a drop target and is
  replaced by the tile row once a favorite exists.
- Selftests: `--xenon-selftest=loading` and `=appearance` with
  `--xenon-selftest-page-base=http://127.0.0.1:8799/` served by
  `python3 chromium/xn_slow_server.py 8799`.
- Benchmarks (Xenon vs `--disable-features=XenonUI`): `BENCHMARKS.md`; `chromium/xn_bench.sh` + `--xenon-selftest=bench`.

## Space background surfaces

A space with a background (Customize: colour / gradient points / pattern)
tints the whole chrome, Arc style. `XNSpaceBackgroundView` sits behind
everything, directly under the docked sidebar and the toolbar strip, which
stay real Liquid Glass (`NSGlassEffectView`, style Regular) over it: the glass
blurs and refracts the colours and the pattern, with its specular rim and
rounded corners, tinted by `XNGlassView`'s layout tint: the window's
background drawn again over the glass, window-sized and placed by the panel's
position in the window (followed on every move and resize), so each part of
the sidebar, the strip and the empty page area takes the colour behind it.
There is no flat average tint. Strength: `+layoutTintAlphaForGlassLevel:`.
Nothing opaque sits between the background and the glass or on the glass;
the page card stays opaque. No background: `XNBackdropWashView` lays soft
colour pools (light pastels / deep tones) over the backdrop tint where the
sidebar and the strip sit, so the glass has something to refract. Private
windows: violet tint, no wash. The window controller applies it on model changes
(`-applySpaceBackground`), so the Customize popover previews live. One more
per-space slider (`XNSpace.glassLevel`, default 0.5; persisted as
`glass_level`; a stored `bg_blur` is ignored): Glass crossfades the sidebar /
strip glass from Clear (0) to Regular (1) through `XNGlassView.strength` (a
Clear `NSGlassEffectView` under a Regular one at alpha = strength, content
hosted above both), and maps the glass tint alpha 0.04...0.16...0.5. Blur
(`XNSpace.panelBlur`, default 0; persisted as `panel_blur`) sets
`XNGlassView.blur`: a within-window `NSVisualEffectView` (HUD material,
alpha = blur) under the glass views blurs whatever is behind the panel (page,
background), clipped to the glass corners; the content above stays sharp; at
0 the view is removed. (CALayer `backgroundFilters` with `CIGaussianBlur` do
not render in a real window, so the radius is fixed and the slider fades the
blur in.) Liquid Glass already blurs the backdrop, so the visible change over
a docked background is mostly a softer, slightly darker panel. Private
windows: always 0. Both set via `-setGlassLevel:panelBlur:forSpace:`; Cancel
reverts both. Selected tab rows and
favorite tiles use Clear glass (`XNSelectableBoxView.glassStyleClear`);
favorite tiles also keep a much fainter Clear glass as their resting
background (`restingGlass`, alpha `kXNRestGlassAlpha` 0.3; fallback fill
`pinnedTileRestFill`); selected / hover / press are unchanged.
`XNGlassView.contentView` is always a sibling above all glass and blur views
(never inside `NSGlassEffectView`), so text and icons are not tinted or dimmed
by the glass. A hidden sidebar (slid out, not peeking) and a concealed
fullscreen strip set `clickThrough` and return nil from `-hitTest:`: clicks
reach the page (`-updateClickThrough`). While a tab is dragged over the
favorites, `favoritesDropBoxView` (under the tiles, never takes clicks)
fades in 6pt past the tiles on every side. Switching spaces cross-fades the
background 0.25s (`CATransition`, key `kCATransition`; none on the first set,
without a previous background, in private windows, or under Reduce Motion).
Colours only from the window (I8): the bottom of the backdrop is an opaque
base (`XNTheme.windowBase`, also the window's own background; the window is
non-opaque only for its rounded corners), never a behind-window blur, so the
glass refracts only the window's own content (background, tint, wash, page)
and never the desktop or other apps behind the window. Standalone
`TestGlassIgnoresBehindWindow` checks the structure and, with
`XN_TEST_SCREEN`, that the sidebar / strip glass pixels stay the same while a
colour window right behind turns red -> blue.
Procedural patterns (I9, `xn_space_generator.{h,mm}`): a Space's pattern is
one non-repeating image generated from (style, seed `XNSpace.backgroundSeed`,
persisted as `bg_seed`, colour points, appearance) instead of a repeating
tile. Every style is a function of the world point in points from the
window's top-left at a fixed feature scale, so a bigger window reveals more of
the same picture and a smaller one crops it. Styles: grain, noise (layered
clouds + ridges), dots, grid, lines, waves (per-row wavelength / amplitude +
noise drift), topography (contours of a seeded fractal field, per-pixel
distance to the nearest level, index line every 5th), blobs (soft shapes per
300 pt cell, one colour point each), hexagons, checker, zigzag, plus, stars
(scattered per 46 pt cell). The old lattice styles keep their tile shapes,
laid from the top-left with a seed offset and an alpha modulated by
low-frequency noise. Ink = a deep shade (light) / light tint (dark) of the
colour points, spread by low-frequency noise; strength is still the layer
opacity (intensity x 0.34), so the I4 blend is unchanged (a pattern's
identity is now id + seed). Own hash (lowbias32) + PCG32 + Perlin, no
`rand()`. Renders on a serial background queue (QoS user-initiated) at the
view size rounded up to 128 pt buckets and the backing scale; results come
back as a run-loop block in common modes. Main-thread LRU cache (192 MB) per
(style, seed, colours, appearance, bucket, scale); a cached image that covers
the view shows at once (second window, Space switch back), a resize inside the
bucket only crops, a larger one scales the cached image to cover and
re-renders after 0.15 s. A new picture fades in (0.2 s, none under Reduce
Motion); the same style keeps its old image until the new one is ready.
Seed 0 (Spaces saved before I9, no `bg_seed`): the old tiled path, pixel for
pixel, until Shuffle or another style assigns a seed; noise / blobs use a
fixed default seed. Controls: Customize popover (style grid, Shuffle,
intensity) and Settings > Appearance (per Space: style popup, intensity,
Shuffle). Tests: standalone `TestProceduralBackgrounds`; Helium persist-1 /
persist-2 check `bg_seed`.
Tests (also `TestGlassBatch`):
standalone `TestCustomizeSpaceColor` (asserts the glass is present, shown and
uncovered; window captures through the window server include the glass),
Helium `--xenon-selftest=customize` (same asserts; writes
`/tmp/xenon-live/helium-window-glass*.png` captured through the window
server, plus in-process renders, which cannot draw glass).

### Xenon.app and the old Helium profile

The dev build is `out/Default/Xenon.app` (bundle id `com.vizorous.xenon`, helpers
`Xenon Helper*.app`). `dev.sh` runs it with profile
`~/Library/Application Support/com.vizorous.xenon.dev`, which starts empty. The
old `net.imput.helium.dev` profile is untouched (backup). To carry it over, with
Xenon not running:

    cp -R "$HOME/Library/Application Support/net.imput.helium.dev" "$HOME/Library/Application Support/com.vizorous.xenon.dev"

(Encrypted data such as saved passwords/cookies will not decrypt: the keychain
item is now "Xenon Storage Key".)

## Welcome: pages and import

"Get Started" leads to "Import data or start fresh?"; the choice orders the rest (`-orderPages`,
xn_welcome.mm; the three orders are listed in xn_welcome.h). The choices go to the first Space.

The import page runs the import in its own pane: `onImport` returns a view (`XNWelcomeImportSteps`)
that replaces the page's content until it reports closed. The steps are the sheet's
(`chromium/xn_import_sheet.mm`, one controller, two shells). Once the import starts, the welcome
moves on and the import runs behind it; a failure brings the welcome back to the result, or shows
an alert when the welcome has closed. See docs/xenon-browser-import.md.

## Onboarding tour

`xn_tour.{h,mm}` (controller, steps, callout, store), `xn_browser_window_controller_tour.mm` (the window
controller as `XNTourHost`: anchors, snapshot, staging). The welcome's last page picks the track
(`XNWelcomeChoices.tour`); the host starts it after the welcome. A quit ends it: a tour is never resumed.
Hooks: `XNTourNoteAction(window, action)` and `XNTourNoteReload(window)`. State: `XNOnboarding`
(standalone) / `xenon.onboarding` (local state). Plan: docs/xenon-onboarding-plan.md. Tests:
`--only=TestWelcomeTourPage,TestTourSteps`. Clips go in `src/resources/tour/`.
