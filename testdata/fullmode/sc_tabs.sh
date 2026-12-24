# shellcheck shell=bash
# Folders, multi-selection, archive, many tabs, favorites order, sidebar, Spaces.
# Sourced by scenarios.sh. Selectors come from the sources; none of these
# scenarios has been seen in a real run yet (all UNVERIFIED).

# A point on the empty sidebar below the last row (opens the Space menu).
EMPTY_Y=$((WIN_Y + WIN_H - 150))
folder_of() { # folder-name url-substring: that tab is in that folder
  check "any(t.get('folder') == f['id'] and '$2' in t.get('url','') for f in F.get('folders', []) if f.get('name') == '$1' for t in F.get('tabs', []))"
}
new_folder_with() { # row-prefix name
  ctx "$1" "New Folder with Tab"; expect_ax "Folder Name" 4
  drv key cmd+a; drv type "$2"; drv key return; sleep 1
}
expect_no_row() { # prefix: no sidebar row
  [ -n "${DRY:-}" ] && { say "[dry] expect no row \"$1\""; return 0; }
  alive; sleep 0.8
  XN_AX_RECT="$SIDEBAR_RECT" drv ax-find "$1" AXRow >/dev/null 2>&1 && fail "sidebar row \"$1\" still shown"
  return 0
}

sc_folder_create_collapse() { # New Folder with Tab, name it, collapse and expand by click
  launch folder
  open_tabs xn-red xn-blue
  new_folder_with "^xn-red" "Work"
  folder_of Work xn-red
  click_row "^Work"; check 'F["folders"][0].get("collapsed") is True'
  expect_no_row "^xn-red"
  click_row "^Work"; check 'not F["folders"][0].get("collapsed")'
  click_row "^xn-red"; visible xn-red
  quit_app
}
sc_folder_add_remove() { # row menu: Add to Folder > name, Remove from Folder
  launch folderadd
  open_tabs xn-red xn-blue
  new_folder_with "^xn-red" "Work"
  ctx "^xn-blue" "Add to Folder"; expect_menuitem "Work" 3; click_menuitem "Work"
  folder_of Work xn-blue
  ctx "^xn-blue" "Remove from Folder"
  check 'all(not t.get("folder") for t in F["tabs"] if "xn-blue" in t["url"])'
  quit_app
}
sc_folder_menu_rename_sub() { # Space menu New Folder; folder menu Rename, New Subfolder
  launch foldersub
  open_tabs xn-red
  drv click "$SIDEBAR_X" "$EMPTY_Y" right; expect_menuitem "New Folder" 3; click_menuitem "New Folder"
  expect_ax "Folder Name" 4; drv key cmd+a; drv type "Alpha"; drv key return; sleep 1
  check '[f["name"] for f in F.get("folders", [])] == ["Alpha"]'
  ctx "^Alpha" "Rename"; expect_ax "Folder Name" 4; drv key cmd+a; drv type "Beta"; drv key return; sleep 1
  check '[f["name"] for f in F.get("folders", [])] == ["Beta"]'
  ctx "^Beta" "New Subfolder"; sleep 0.8; drv type "Child"; drv key return; sleep 1
  check 'any(f.get("parent") for f in F["folders"] if f["name"] == "Child")'
  quit_app
}
sc_folder_delete() { # Delete Folder: Cancel keeps it, confirm removes it
  launch folderdel
  open_tabs xn-red xn-blue
  new_folder_with "^xn-red" "Gone"
  ctx "^Gone" "Delete Folder"; expect_ax "~Delete the folder" 4
  click_role "Cancel" AXButton; check 'len(F.get("folders", [])) == 1'
  ctx "^Gone" "Delete Folder"; expect_ax "~Delete the folder" 4
  click_role "Delete Folder" AXButton; check 'len(F.get("folders", [])) == 0'
  expect_no_row "^Gone"
  quit_app
}
sc_folder_persist() { # folder, membership and collapsed state survive Cmd+Q and kill -9
  launch folderkeep
  open_tabs xn-red xn-blue
  new_folder_with "^xn-red" "Kept"
  click_row "^Kept"; sleep 2; quit_app
  launch folderkeep
  folder_of Kept xn-red
  check 'F["folders"][0].get("collapsed") is True'
  expect_ax "^Kept" 5
  sleep 1; logrun kill-9 "test browser"
  [ -n "${DRY:-}" ] || kill -9 "$APP_PID"
  sleep 1
  launch folderkeep
  folder_of Kept xn-red
  quit_app
}

sc_tab_multiselect_cmd() { # Cmd+click two rows: plural menu, Close 2 Tabs
  launch multisel
  open_tabs xn-red xn-blue fm-find
  click_row "^xn-red"; sleep 0.5; click_row "^xn-blue" cmd; sleep 0.5
  click_row "^xn-blue" right
  expect_menuitem "Pin Tabs" 3; expect_menuitem "New Folder with 2 Tabs" 3; expect_menuitem "Close 2 Tabs" 3
  click_menuitem "Close 2 Tabs"; sleep 1
  expect_tabs 1; check 'len(F["tabs"]) == 1 and "fm-find" in F["tabs"][0]["url"]'
  quit_app
}
sc_tab_multiselect_shift() { # Shift+click a range, Cmd+W closes the selection
  launch multishift
  open_tabs xn-red xn-blue fm-find fm-anchors
  click_row "^xn-red"; sleep 0.5; click_row "^fm-find" shift; sleep 0.5
  drv key cmd+w; sleep 1.5
  expect_tabs 1; check 'len(F["tabs"]) == 1 and "fm-anchors" in F["tabs"][0]["url"]'
  quit_app
}

sc_tab_auto_archive() { # --archive-after=5: idle tabs are archived; restore from More > Recently Archived
  launch archive --archive-after=5
  open_tabs xn-red xn-blue fm-find
  check 'len(F.get("archive", [])) >= 2 and len(F.get("tabs", [])) == 1' 80   # the timer runs every 30 s
  quit_app
  launch archive
  check 'len(F.get("archive", [])) >= 2'
  ui_menu "Recently Archived"
  expect_menuitem "~xn-red" 4; click_menuitem "~xn-red"; sleep 1.5
  check 'any("xn-red" in t["url"] for t in F["tabs"]) and not any("xn-red" in a["url"] for a in F["archive"])'
  quit_app
}

sc_tab_many() { # 24 tabs: the list scrolls, first and last rows reachable, restart keeps order
  launch manytabs
  goto_url "${BASE}fm-title.html?t=row01"; wait_url "t=row01" >/dev/null
  local i n
  for i in $(seq 2 24); do n=$(printf 'row%02d' "$i"); newtab_url "${BASE}fm-title.html?t=$n"; wait_url "t=$n" >/dev/null; done
  check 'len(F["tabs"]) == 24'
  drv scroll "$SIDEBAR_X" "$((WIN_Y + 400))" 0 3000; sleep 1
  click_row "^row01"; sleep 0.8; visible "t=row01"
  drv scroll "$SIDEBAR_X" "$((WIN_Y + 400))" 0 -3000; sleep 1
  click_row "^row24"; sleep 0.8; visible "t=row24"
  shot many >/dev/null
  quit_app
  launch manytabs
  check '[t["url"][-5:] for t in F["tabs"]] == ["row%02d" % i for i in range(1, 25)]'
  quit_app
}

sc_fav_drag_reorder() { # drag a favorite tile before another; order persists
  launch favdrag
  open_tabs xn-red xn-blue
  ctx "^xn-red" "Add to Favorites"; sleep 1
  ctx "^xn-blue" "Add to Favorites"; sleep 1
  check '["red" in f["url"] for f in F["favorites"]] == [True, False]'
  if [ -z "${DRY:-}" ]; then
    local ax ay aw ah bx by bw bh
    read -r ax ay aw ah < <(XN_AX_RECT="$SIDEBAR_RECT" drv ax-rect "^xn-red" AXButton) || fail "no red tile"
    read -r bx by bw bh < <(XN_AX_RECT="$SIDEBAR_RECT" drv ax-rect "^xn-blue" AXButton) || fail "no blue tile"
    [ -n "${ah:-}" ] && [ -n "${bh:-}" ] || fail "favorite tiles not found"
    drv drag $((bx + bw / 2)) $((by + bh / 2)) $((ax + 6)) $((ay + ah / 2))
  else drv drag "$SIDEBAR_X" 300 "$SIDEBAR_X" 260; fi
  check '["blue" in f["url"] for f in F["favorites"]] == [True, False]'
  quit_app
  launch favdrag
  check '["blue" in f["url"] for f in F["favorites"]] == [True, False]'
  quit_app
}

# ---- sidebar

drag_splitter() { # target-x
  local xy
  xy=$(drv ax-find "Resize Sidebar") || fail "no sidebar resize handle"
  # shellcheck disable=SC2086
  set -- $xy "$1"
  if [ -n "${DRY:-}" ]; then set -- "$SIDEBAR_X" "$PAGE_Y" "$3"; fi
  drv drag "$1" "$2" "$3" "$2"; sleep 1
}
sc_sidebar_resize_limits() { # drag the right edge: grows, stops at 344 and 180, double-click resets 248
  launch resize
  open_tabs xn-red
  drag_splitter $((WIN_X + 310)); check '285 <= H.get("sidebar_width", 0) <= 335'
  drag_splitter $((WIN_X + 600)); check 'H.get("sidebar_width") == 344'
  drag_splitter $((WIN_X + 60));  check 'H.get("sidebar_width") == 180'
  local xy; xy=$(drv ax-find "Resize Sidebar") || fail "no sidebar resize handle"
  # shellcheck disable=SC2086
  drv click $xy double; check 'H.get("sidebar_width") == 248'
  quit_app
}
sc_sidebar_width_persist() { # a dragged width survives Cmd+Q
  launch width
  drag_splitter $((WIN_X + 310)); check 'H.get("sidebar_width", 248) > 270'
  local w; w=$(peek_state 'H["sidebar_width"]')
  quit_app
  launch width
  [ -n "${DRY:-}" ] || [ "$(peek_state 'H["sidebar_width"]')" = "$w" ] || fail "width changed by the restart"
  quit_app
}
sc_sidebar_peek_resize() { # hidden sidebar: hover the left edge, drag the peek's edge; it slides away after
  launch peekresize
  open_tabs xn-red
  drv key ctrl+cmd+s; check 'H.get("sidebar_visible") is False'; sleep 1.2
  drv move $((WIN_X + 2)) $((WIN_Y + 400)); expect_ax "Customize Space" 3
  drag_splitter $((WIN_X + 310)); check '285 <= H.get("sidebar_width", 0) <= 335'
  expect_ax "Customize Space" 2; shot peek-wide >/dev/null
  drag_splitter $((WIN_X + 600)); check 'H.get("sidebar_width") == 344'
  sleep 1; expect_no_ax "Customize Space"
  check 'H.get("sidebar_visible") is False'
  quit_app
}
sc_sidebar_lights_hover() { # traffic lights: the icons show while the pointer is over the group
  launch lights
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  # The row of lights at the sidebar's top left, in display points.
  local rx=$((WIN_X - DISP_X + 8)) ry=$((WIN_Y - DISP_Y + 8)) a b c on off
  drv move "$PAGE_X" "$PAGE_Y"; sleep 1; a=$(shot idle)
  drv move $((WIN_X + 28)) $((WIN_Y + 25)); sleep 1; b=$(shot hover)
  drv move "$PAGE_X" "$PAGE_Y"; sleep 1; c=$(shot after)
  on=$(diff_shots "$a" "$b" $rx $ry 80 36); off=$(diff_shots "$a" "$c" $rx $ry 80 36)
  say "lights diff: hover $on, after $off"
  [ -n "${DRY:-}" ] || python3 -c "import sys; sys.exit(0 if $on > 0.005 and $off < $on / 4 else 1)" ||
    fail "light icons: hover diff $on, after $off"
  quit_app
}
sc_sidebar_hidden_persist() { # Ctrl+Cmd+S hidden survives Cmd+Q
  launch hidden
  expect_ax "Customize Space" 5
  drv key ctrl+cmd+s; check 'H.get("sidebar_visible") is False'
  quit_app
  launch hidden
  check 'H.get("sidebar_visible") is False'; expect_no_ax "Customize Space"
  drv key ctrl+cmd+s; check 'H.get("sidebar_visible") is True'; expect_ax "Customize Space" 5
  quit_app
}

# ---- Spaces

customize_paint() { new_space "Paint"; click_ax "Customize Space"; expect_ax "^Pattern: " 4; }
sc_spaces_theme_persist() { # text colour, preset, glass, blur, pattern and intensity; all survive restart
  launch theme
  customize_paint
  local v
  v=$(peek_state 'sp("Paint").get("text_style")')
  click_role "Light text" AXRadioButton; check 'sp("Paint").get("text_style") == "light"'
  v=$(peek_state 'sp("Paint").get("bg_points")')
  click_role "Colour 5" AXRadioButton; expect_changed 'sp("Paint").get("bg_points")' "$v"
  v=$(peek_state 'sp("Paint").get("glass_level")')
  click_slider "Glass level" 15; expect_changed 'sp("Paint").get("glass_level")' "$v"
  v=$(peek_state 'sp("Paint").get("panel_blur")')
  click_slider "Panel blur" 20; expect_changed 'sp("Paint").get("panel_blur")' "$v"
  v=$(peek_state 'sp("Paint").get("bg_pattern")')
  click_ax "^Pattern: Dots"; expect_changed 'sp("Paint").get("bg_pattern")' "$v"
  v=$(peek_state 'sp("Paint").get("bg_pattern_opacity")')
  click_slider "Pattern intensity" 85; expect_changed 'sp("Paint").get("bg_pattern_opacity")' "$v"
  drv key escape; sleep 2
  local all='[sp("Paint").get(k) for k in ("text_style", "bg_points", "glass_level", "panel_blur", "bg_pattern", "bg_pattern_opacity")]'
  v=$(peek_state "$all")
  quit_app
  launch theme
  [ -n "${DRY:-}" ] || [ "$(peek_state "$all")" = "$v" ] || fail "theme changed by the restart: $(peek_state "$all"), was $v"
  quit_app
}
sc_spaces_icon() { # icon picker: search, pick, persists
  launch icon
  customize_paint
  click_ax "Space icon"; expect_ax "Search icons" 4; drv type "rocket"; sleep 1
  click_lowest "rocket"; check 'sp("Paint").get("emoji") == "🚀"'
  drv key escape; sleep 2; quit_app
  launch icon
  check 'sp("Paint").get("emoji") == "🚀"'
  quit_app
}
sc_spaces_cookie_isolation() { # two Spaces do not share cookies; each keeps its own over a restart
  launch cookies
  goto_url "${FM_BASE}cookie/set?v=home"; wait_url "cookie/set" >/dev/null
  expect_eval cookie/set 'document.title' cookie-set
  new_space "Other"
  goto_url "${FM_BASE}cookie/get?n=other"; wait_url "n=other" >/dev/null
  expect_eval "n=other" 'document.title' cookie-none
  drv key ctrl+1; sleep 1
  newtab_url "${FM_BASE}cookie/get?n=home"; wait_url "n=home" >/dev/null
  expect_eval "n=home" 'document.title' cookie-home
  check 'sp("Other").get("profile") != sp("Home").get("profile")'
  sleep 3; quit_app
  launch cookies
  newtab_url "${FM_BASE}cookie/get?n=again"; wait_url "n=again" >/dev/null
  expect_eval "n=again" 'document.title' cookie-home
  quit_app
}
