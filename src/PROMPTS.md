# Built-in bars and prompts under Xenon

Measured in-process by `--xenon-selftest=prompts` (add
`--xenon-selftest-page-base=http://127.0.0.1:8799/` with `chromium/xn_slow_server.py`
for HTTP auth), plus `find` / `permissions` (also in the default run). Rects are
screen coordinates from the run; every triggered one is asserted inside the window,
clear of the docked sidebar and not under the toolbar strip. "Read" = the label /
role was read programmatically (`NSView` accessibility, or the views
`ViewAccessibility` of the dialog); "code" = from reading Chromium, not run.

| Feature | Works? | Anchor / location | Keyboard | A11y | Action needed |
|---|---|---|---|---|---|
| Find bar | Yes. Native Xenon capsule (`XNFindBarView`, `xn_chromium_find_bar`). Search, count, per-tab state, Esc, Cmd+G verified | Top right of the page, under the strip, above the sidebar; moves left of the active match | Cmd+F focuses the field; Enter / Shift+Enter, Cmd+G / Cmd+Shift+G, Esc; arrows and X are buttons | Read: group "Find in page", field, buttons "Previous match" / "Next match" / "Close find bar", count label | Case-sensitive / whole-word not offered (Chromium has none on macOS); enterprise DLP check on selection prefill not wired (`CanPopulateFromSelectedText` returns true) |
| Permission prompt (loud) | Yes. Native glass popover (`XNPermissionPromptView`, `xn_chromium_permission_prompt`). Geolocation Block, notifications Allow and Block, tab switch hide / restore, X = dismiss verified | Under the lock (left edge at the lock), above the sidebar | Focus lands on Allow; Return = Allow, Esc = dismiss, Tab between buttons | Read: group labelled "Permission request: ...", button titles, X "Dismiss permission request" | "Allow this time" shown only for kinds that support it (geolocation, camera, mic). Pointer / keyboard lock, the page permission element and geolocation accuracy chooser still use Chromium's bubble (anchored at the lock). Allow for camera / mic / location not pressed in tests (OS prompts) |
| Permission prompt (quiet) | Yes. Chip in the omnibox right of the lock; click opens the same popover. Notifications Allow verified | Chip inside the omnibox pill | Chip is a button (Space / Return when focused); popover as above | Read: chip label = chip text ("Notifications blocked") | Quiet geolocation chip text comes from Chromium; not exercised |
| Infobars | Yes (Chromium's `InfoBarContainerView`) | Bottom of the page area (rect inside the page, not under strip or sidebar) | Chromium views: buttons reachable with Tab only after focusing the container (F6 pane cycling is Chromium's, not Xenon's) | Read: container role present (views); text via views | Check Tab / F6 reaches the bar: Xenon's sidebar and strip are not part of Chromium's focus traversal |
| Page context menu | Yes (code). Native `NSMenu` at the click | At the pointer | macOS context menu key / Ctrl+click | Native NSMenu: full VoiceOver | Not triggered in-process (popup tracking loop would take over the UI) |
| Zoom (Cmd+= / Cmd+- / Cmd+0) | Yes. Keys handled, zoom level changes, Cmd+0 resets | Chromium's zoom bubble anchored at the lock; did not stay open in a background window, so its rect was not measured here (earlier anchor test checks it at the lock) | Cmd+= / Cmd+- / Cmd+0 | Bubble: views accessibility | No Xenon zoom indicator in the strip: after the bubble closes there is no sign of a non-100% zoom. Add a "110%" chip (reuse the permission chip slot) |
| Print preview (Cmd+P) | Yes. Tab-modal print preview shows | Page area, centred, inside the window, below the strip (3pt overlap with the strip's rounded edge) | Cmd+P, Esc, Tab inside the web dialog | Web dialog: page accessibility | None found |
| JS alert / confirm / prompt | Yes (three triggered) | Tab-modal dialog host: top centre, hangs from the strip bottom (dialog top y=41 against strip bottom 44) | Default button focused, Return = OK, Esc = Cancel (views dialog) | Views dialog: role dialog, title read from delegate | None |
| HTTP auth | Yes. Dialog shown for a 401 | Same host as JS dialogs (dialog top y=41); no separate window | Tab between user / password / Log In / Cancel; Return / Esc | Views dialog | None |
| Download bubble | Xenon popover (Cmd+Opt+L, button; opens by itself for 5s when downloads finish). Chromium's own bubble shows only for a dangerous / insecure download | NSPopover under the downloads button; its own window hangs up to ~120pt past the window's right edge (arrow on the button) | Cmd+Opt+L opens it; Esc closes | Read: button "Downloads", role button | Xenon's list has no keep / discard, so download warnings stay in Chromium's bubble |
| Bookmark bubble (Cmd+D) | Partly. Cmd+D toggles the star; no edit bubble (no name / folder editing) | The star in the omnibox | Cmd+D | Read: star is a button, label "Add / Remove bookmark" | Add an edit popover (name, folder) anchored at the star; Cmd+D then focuses it |
| Passwords bubble | Unknown. Not triggered (needs a real credential form submit). Code: Chromium's bubble anchors at the hidden passwords page action, i.e. the lock fallback only if the anchor hook covers it | Unverified | Chromium views | Chromium views | Trigger with a login form page and measure; Xenon's `XNSavePasswordBubbleView` is a demo, not wired |
| Sharing | Xenon's share button exists (label "Share"); Chromium's sharing hub is not used | Button in the strip; picker not popped up in tests | Button only (no shortcut) | Read: button "Share" | Verify the `NSSharingServicePicker` anchor by hand |

## Fixed on the way

- Xenon's icon buttons (`XNIconButton`) read their SF Symbol name to VoiceOver
  ("arrow.down.circle"), and the star had no label. They now read the
  explicit accessibility label, else the tooltip, and have the button role.
- Abusive / quiet notification and geolocation prompts were invisible (Chromium's quiet icon lives in the
  hidden location bar). They now show as a toolbar chip.

## Not verified

Page context menu, passwords bubble and Chromium's download warning bubble were
not triggered. Zoom bubble geometry was not measured in the background window.

Keyboard behavior of the views dialogs (JS dialogs, HTTP auth, print) is Chromium's dialog default,
not driven by the test.
