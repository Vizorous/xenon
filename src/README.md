# Xenon

Native macOS (AppKit, Objective-C++, ARC) browser UI with Liquid Glass chrome.
It currently runs standalone with an in-memory model and a fake web page; it
has no Chromium dependency.

## Figma node to class

| Figma node | Class |
|---|---|
| Window | `XNBrowserWindowController` |
| Sidebar (glass, 248 wide) | `XNSidebarView` (`XNGlassView`) |
| Traffic lights | `XNWindowControlsView` |
| Favorite tile (top 4) | `XNFavoriteTile` |
| Pinned tab row | `XNSidebarTabRow` (pinned section) |
| Tab row | `XNSidebarTabRow` |
| Space switcher (emoji, collapses to dots) | `XNSpaceSwitcherView` |
| Selected-state Liquid Glass | `XNSelectableBoxView` |
| Fading title label | `XNFadingLabel` |
| Settings window | `XNSettingsWindowController` |
| Web contents (radius = window radius - 4) | `XNMockPageView` in `webContentsContainer` |
| Command bar (Cmd+T / Cmd+L) | `XNCommandBar` |
| Toolbar capsule (860x44) | `XNToolbarBubbleView` |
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
Run `pkill -x Xenon` before running anything.

## Sidebar notes

- Order: favorites, pinned tabs, separator, "+ New Tab", unpinned tabs.
  Each space keeps one `tabs` array with pinned tabs sorted first, so tab
  indices are unchanged; moves are clamped to their section.
- Pinned tabs scroll with everything else: pinned rows, the separator,
  "+ New Tab" and unpinned tabs share one scroll view. Pinned only means
  "never auto-archived" (Arc model), not "locked in place".
- Auto-archive: unpinned, non-active tabs idle for longer than the archive
  interval (Settings: 12 hours default, 24 hours, 7 days, 30 days, Never;
  `--archive-after=<seconds>` overrides it for testing) are closed by a
  30s timer in every space. They land in `XNBrowserModel.archivedTabs`
  (newest first, max 50) and can be reopened from "Recently Archived" in the
  gear menu and History menu. Favorites, pinned tabs and the active tab are
  never archived.
- Space switcher: small emojis, selection by opacity only, 16pt gaps that
  shrink to 4pt before collapsing to dots. `--spaces=N` sets the count.
- Footer: gear (app menu, formerly the toolbar "..."), centred space
  switcher, "+" new space. The pin button is next to the omnibox star.
- Selected tabs / tiles / space emojis are real `NSGlassEffectView`s on
  macOS 26+, flat fills below. Long titles fade (24pt mask), not "...".

- Space swipe: a two-finger horizontal trackpad swipe over the sidebar slides
  the space page (header + pinned + tab list; favorites and footer stay) and
  a real neighbour page, pager style, rubber-banding at the ends. Any
  release past a ~2.5pt dead zone switches to the neighbour in the swipe
  direction (no spring-back, except at the first/last space) with a critically
  damped spring; horizontal mouse scrolls switch one space per burst (150ms
  debounce after the animation); the footer
  emojis cross-fade live. Emoji clicks, next/previous space (⌘⌥←/→) and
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

- Layout: 4pt from the window edge to the sidebar and web contents, 4pt
  between them. Corner radii are concentric: window radius (read at runtime
  via `-[NSWindow _cornerRadius]`, 16pt on macOS 26/27 for this style) - 4.
- Peek is the same `XNSidebarView` instance as docked, with no mode-specific
  styling; only its position changes, plus a sibling shadow view while it
  overlaps the page. Never use `-standardWindowButton:` to hide the titlebar
  buttons: once the sidebar hosts its own, AppKit returns those.

## Command bar

Cmd+T and the sidebar "+ New Tab" open a floating Liquid Glass bar over the
web contents; nothing is created until Enter (new tab + navigate, or Switch
to Tab). Esc, Cmd+T again or a click outside dismisses it. Cmd+L opens it
prefilled with the current URL and Enter navigates the current tab. Always
six suggestions: typed text, open tabs (all spaces), favorites, history
(`XNBrowserModel.history`), popular sites, then searches.

macOS 26+ APIs (`NSGlassEffectView`) are guarded with `@available`; the
deployment target is 14.0.

## Plan for Chromium integration

1. `XNBrowserModel` (spaces/tabs) becomes a view of `TabStripModel`, via a
   `TabStripModelObserver` that posts the same change notifications.
2. `XNMockPageView` is replaced by the `WebContents` native view
   (`web_contents->GetNativeView()`) hosted in `webContentsContainer`.
3. `xn_commands` actions call `chrome::ExecuteCommand(browser, IDC_*)`
   (new tab, close tab, focus location, back/forward/reload).
4. The omnibox feeds `OmniboxController`; navigation goes through
   `chrome::Navigate`.
5. Add `//chrome/browser/ui/cocoa/xenon` to the browser UI deps once wired.
