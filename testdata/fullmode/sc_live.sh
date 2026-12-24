# shellcheck shell=bash
# Command bar over a live window, sidebar width across windows, old shell state,
# and the popup's "Don't ask again". Sourced by scenarios.sh. UNVERIFIED in a real run.

sc_nav_command_bar_menus() { # open command bar: a right click keeps it, the toolbar's More button closes it
  launch cmdbarmenus
  open_tabs xn-red xn-blue
  drv key cmd+t; sleep 0.6
  click_row "^xn-red" right; expect_menuitem "Pin Tab" 3; drv key escape; sleep 0.6
  # The bar is still there and takes the typing: a third tab.
  drv type "${BASE}fm-title.html"; drv key return; wait_url fm-title.html >/dev/null
  expect_tabs 3
  drv key cmd+t; sleep 0.6
  click_ax "More"; expect_menuitem "Find…" 4; drv key escape; sleep 0.6
  # The bar is closed: what is typed now opens nothing.
  drv type "${BASE}fm-find.html"; drv key return; sleep 1.5
  expect_tabs 3
  quit_app
}
sc_sidebar_width_windows() { # dragging the edge in one window resizes the other one's sidebar
  launch widthwindows
  open_tabs xn-red
  drv key cmd+n; sleep 2; expect_windows 2; no_off_display
  win_rect; drag_splitter $((WX + 310)); check '285 <= H.get("sidebar_width", 0) <= 335'
  drv key cmd+w; sleep 1.5; expect_windows 1; win_rect
  if [ -z "${DRY:-}" ]; then
    local w x y ew eh
    w=$(peek_state 'H["sidebar_width"]')
    read -r x y ew eh < <(drv ax-rect "Resize Sidebar") || fail "no sidebar resize handle"
    # The handle starts 2 pt inside the sidebar, which is inset 8 pt.
    python3 -c "import sys; sys.exit(0 if abs($x - $WX - 8 - $w) <= 5 else 1)" ||
      fail "first window: sidebar ends at $((x - WX - 8)), width is $w"
  fi
  quit_app
}
sc_sidebar_old_peek_setting() { # a saved "peek off" from 0.1.0.1 is ignored: the hidden sidebar still peeks
  launch oldpeek
  open_tabs xn-red
  drv key ctrl+cmd+s; check 'H.get("sidebar_visible") is False'
  quit_app
  if [ -z "${DRY:-}" ]; then
    python3 - "$PROF/Xenon Shell State" <<'PY' || fail "could not write the old setting"
import json, sys
s = json.load(open(sys.argv[1])); s["peek_enabled"] = False
json.dump(s, open(sys.argv[1], "w"))
PY
  fi
  launch oldpeek
  expect_no_ax "Customize Space"
  drv move $((WIN_X + 2)) $((WIN_Y + 400)); expect_ax "Customize Space" 4
  drv move "$PAGE_X" "$PAGE_Y"; sleep 1.5; expect_no_ax "Customize Space"
  drv key ctrl+cmd+s; check 'H.get("sidebar_visible") is True and "peek_enabled" not in H'
  quit_app
}
sc_links_dont_ask() { # an Ask rule: the popup's "Don't ask again" adds a Last active profile rule on top
  launch dontask
  new_space "Work"; drv key ctrl+1; sleep 1
  open_pane Links; expect_ax "Add rule" 5
  click_ax "Add rule"; expect_ax "^Profile for" 5; drv type "fm-route"; drv key return
  click_ax "^Profile for"; click_menuitem "~Work"; sleep 0.5
  click_ax "^Action for"; click_menuitem "Ask"; sleep 0.5
  close_settings
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"; expect_ax "Pathfinder suggestion" 5
  click_ax "More options"; expect_menuitem "^Don't ask again" 3; click_menuitem "^Don't ask again"; sleep 1
  check '[r["pattern"] for r in json.loads(L["xenon"]["pathfinder"])["rules"]][1:] == ["fm-route"]'
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"; wait_url fm-route.html >/dev/null; sleep 1.5
  expect_no_ax "Pathfinder suggestion"
  open_pane Links; expect_ax "Last active profile" 3
  close_settings; quit_app
}
