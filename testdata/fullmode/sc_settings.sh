# shellcheck shell=bash
# Settings controls, menu bar, tour, welcome tour choices, keyboard-only and
# seeded random input. Sourced by scenarios.sh. UNVERIFIED in a real run.
# Never pressed: "Make Xenon the default browser", "You are my favorite",
# "Open data folder", "Show in Finder".

open_pane() { drv key cmd+,; click_ax "$1"; sleep 0.8; }
close_settings() { drv key cmd+w; sleep 0.8; }
popup_pick() { # popup-label item
  reveal "$1" AXPopUpButton; click_role "$1" AXPopUpButton; sleep 0.5; click_menuitem "$2"; sleep 1
}

sc_set_general_switches() { # the three switches flip, are saved, and survive a restart
  launch gswitch
  open_pane General
  local l
  for l in "Invert mouse Space switching" "Ask before closing a window" "Show the sidebar"; do
    reveal "$l" AXCheckBox; click_role "$l" AXCheckBox; sleep 0.8
  done
  local want='H.get("sidebar_visible") is False and H.get("invert_mouse_space_switch") is True and H.get("warn_before_closing_window") is False'
  check "$want"; close_settings; sleep 1; quit_app
  launch gswitch
  check "$want"; expect_no_ax "Customize Space"
  open_pane General
  for l in "Show the sidebar" "Invert mouse Space switching" "Ask before closing a window"; do
    reveal "$l" AXCheckBox; click_role "$l" AXCheckBox; sleep 0.8
  done
  check 'H.get("sidebar_visible") is True and H.get("invert_mouse_space_switch") is False and H.get("warn_before_closing_window") is True'
  close_settings; quit_app
}
sc_set_general_tour_button() { # "Show tour again" starts the tour
  launch gtour
  open_pane General; reveal "Show tour again"; click_ax "Show tour again"; sleep 2
  expect_ax "Skip tour" 6; click_ax "Skip tour"; sleep 1; expect_no_ax "Skip tour"
  quit_app
}
sc_set_appearance_spaces() { # Add Space, pattern, intensity, move down; all persist
  launch appspaces
  open_pane Appearance
  reveal "Add Space"; click_ax "Add Space"; check '"New Space" in names'
  local v
  v=$(peek_state 'sp("Home").get("bg_pattern")')
  popup_pick "Pattern of space Home" "Dots"; expect_changed 'sp("Home").get("bg_pattern")' "$v"
  v=$(peek_state 'sp("Home").get("bg_pattern_opacity")')
  reveal "Pattern intensity of space Home" AXSlider; click_slider "Pattern intensity of space Home" 85
  expect_changed 'sp("Home").get("bg_pattern_opacity")' "$v"
  reveal "Move down space Home"; click_ax "Move down space Home"; check 'names == ["New Space", "Home"]'
  v=$(peek_state '[sp("Home").get("bg_pattern"), sp("Home").get("bg_pattern_opacity")]')
  close_settings; sleep 2; quit_app
  launch appspaces
  check 'names == ["New Space", "Home"]'
  [ -n "${DRY:-}" ] || [ "$(peek_state '[sp("Home").get("bg_pattern"), sp("Home").get("bg_pattern_opacity")]')" = "$v" ] ||
    fail "pattern not kept"
  quit_app
}
sc_set_appearance_choice() { # Match System / Light / Dark saved as 0 / 1 / 2
  launch appchoice
  open_pane Appearance
  popup_pick "Appearance" "Dark";         check 'L["xenon"].get("appearance_choice") == 2'
  popup_pick "Appearance" "Light";        check 'L["xenon"].get("appearance_choice") == 1'
  popup_pick "Appearance" "Match System"; check 'L["xenon"].get("appearance_choice", 0) == 0'
  popup_pick "Appearance" "Dark"; close_settings; sleep 2; quit_app
  launch appchoice
  check 'L["xenon"].get("appearance_choice") == 2'
  quit_app
}
sc_set_profiles_options() { # suggestions switch, archive time, search engine; kept after restart
  launch popts
  open_pane Profiles
  reveal "Include search engine suggestions" AXCheckBox; click_role "Include search engine suggestions" AXCheckBox
  check 'P.get("search", {}).get("suggest_enabled") is False'
  popup_pick "Archive tabs after" "7 days"
  check '604800 in (P.get("xenon", {}).get("archive_after_seconds"), L.get("xenon", {}).get("archive_after_seconds"))'
  popup_pick "Search engine" "~Bing"
  check '"bing" in json.dumps([P.get("default_search_provider_data"), SEC.get("default_search_provider_data")])'
  close_settings; sleep 3; quit_app
  launch popts
  drv key cmd+t; drv type "xnpane"; drv key return; wait_url "bing.com/search?q=xnpane" 15 >/dev/null
  check 'P.get("search", {}).get("suggest_enabled") is False'
  quit_app
}
sc_set_profiles_rename() { # add, rename, restart, remove
  launch prename
  open_pane Profiles
  click_ax "Add Profile"; expect_ax "Icon (optional)" 5; drv type "Temp"; drv key return; expect_ax "Temp" 5
  click_ax "Rename Profile"; sleep 1; drv key cmd+a; drv type "Renamed"; drv key return
  expect_ax "Renamed" 5; check '"Renamed" in json.dumps(L)'
  close_settings; sleep 3; quit_app
  launch prename
  open_pane Profiles; expect_ax "Renamed" 5
  click_ax "Renamed"; click_ax "Remove Profile"; sleep 1; click_role "Remove" AXButton
  expect_no_ax "Renamed"
  close_settings; quit_app
}
PRIVACY_SWITCHES=("Use Helium services" "Install and update extensions through Helium"
  "Bangs in the address bar (!w, !gh, …)" "Keep ad-blocking filter lists up to date"
  "Ask websites not to sell or share my data (GPC)" "Add noise to fingerprinting APIs"
  "Suggest pages from history" "Suggest bookmarks")
sc_set_privacy_switches() { # every Privacy switch flips and the value survives a restart
  launch privacy
  open_pane Privacy
  local i n=${#PRIVACY_SWITCHES[@]} want=() l b
  # Bottom first: "Use Helium services" (index 0) disables the three under it.
  for ((i = n - 1; i >= 0; i--)); do
    l="${PRIVACY_SWITCHES[$i]}"
    reveal "$l" AXCheckBox; b=$(ax_val "$l" AXCheckBox)
    click_role "$l" AXCheckBox; sleep 0.8
    want[$i]=$(ax_val "$l" AXCheckBox)
    [ -n "${DRY:-}" ] || [ "${want[$i]}" != "$b" ] || fail "switch \"$l\" did not flip"
  done
  close_settings; sleep 3; quit_app
  launch privacy
  open_pane Privacy
  for ((i = 0; i < n; i++)); do
    l="${PRIVACY_SWITCHES[$i]}"
    reveal "$l" AXCheckBox
    [ -n "${DRY:-}" ] || [ "$(ax_val "$l" AXCheckBox)" = "${want[$i]}" ] || fail "switch \"$l\" not kept"
  done
  close_settings; quit_app
}
sc_set_privacy_crash_popup() { # Crash reports popup keeps the choice
  launch crashpop
  open_pane Privacy; popup_pick "Crash reports" "Don't send"; close_settings; sleep 2; quit_app
  launch crashpop
  open_pane Privacy; reveal "Crash reports" AXPopUpButton
  local v; v=$(ax_val "Crash reports" AXPopUpButton)
  [ -n "${DRY:-}" ] || [ "$v" = "Don't send" ] || fail "crash reports = $v"
  close_settings; quit_app
}
sc_set_links_rule_edit() { # Last active profile and Delete rule: the link stays in this Space
  launch linkedit
  new_space "Work"; drv key ctrl+1; sleep 1
  open_pane Links; expect_ax "Add rule" 5
  click_ax "Add rule"; expect_ax "^Profile for" 5; drv type "fm-route"; drv key return
  click_ax "^Profile for"; click_menuitem "Last active profile"; sleep 1
  close_settings
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"; wait_url fm-route.html >/dev/null
  expect_no_ax "Pathfinder suggestion"
  check 'any("fm-route" in t["url"] for t in F["tabs"])'
  open_pane Links
  click_ax "^Duplicate rule"; sleep 1; expect_ax "^Delete rule" 3
  click_ax "^Delete rule"; sleep 0.8; click_ax "^Delete rule"; sleep 0.8
  expect_no_ax "^Delete rule"
  close_settings; quit_app
}
sc_set_links_off() { # Enable Pathfinder off: pane locked, link stays, kept after a restart; on again it routes
  launch linksoff
  new_space "Work"; drv key ctrl+1; sleep 1
  open_pane Links; expect_ax "Add rule" 5
  click_ax "Add rule"; expect_ax "^Profile for" 5; drv type "fm-route"; drv key return
  click_ax "^Profile for"; click_menuitem "~Work"; sleep 0.5
  click_role "Enable Pathfinder" AXCheckBox; sleep 0.8; shot locked >/dev/null
  check 'json.loads(L["xenon"]["pathfinder"])["enabled"] is False'
  click_ax "Add rule"; click_ax "^Delete rule"; sleep 1   # Locked: nothing happens.
  check 'len(json.loads(L["xenon"]["pathfinder"])["rules"]) == 1'
  close_settings
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"; wait_url fm-route.html >/dev/null
  expect_no_ax "Pathfinder suggestion"
  check 'any("fm-route" in t["url"] for t in F["tabs"])'
  quit_app
  launch linksoff
  check 'json.loads(L["xenon"]["pathfinder"])["enabled"] is False'
  open_pane Links; click_role "Enable Pathfinder" AXCheckBox; sleep 0.8; close_settings
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"
  expect_ax "Pathfinder suggestion" 5; expect_ax "^Undo" 5
  quit_app
}
sc_set_shortcuts_reset() { # record a combo, Reset All (cancel, then confirm)
  launch screset
  open_pane Shortcuts
  click_ax "Search shortcuts"; drv type "Pin or Unpin"
  click_ax "^Pin or Unpin Tab shortcut"; drv key ctrl+opt+p; expect_ax "^Pin or Unpin Tab shortcut: ⌃⌥P"
  click_ax "Reset All Shortcuts"; expect_ax "Reset all shortcuts?" 3; click_role "Cancel" AXButton
  expect_ax "^Pin or Unpin Tab shortcut: ⌃⌥P"
  click_ax "Reset All Shortcuts"; click_role "Reset All" AXButton; sleep 1
  expect_ax "^Pin or Unpin Tab shortcut: not set"
  close_settings; quit_app
}
sc_set_shortcuts_persist_import() { # a recorded combo survives restart; Import reads a fixture file
  launch scimport
  open_pane Shortcuts
  click_ax "Search shortcuts"; drv type "Pin or Unpin"
  click_ax "^Pin or Unpin Tab shortcut"; drv key ctrl+opt+p; sleep 1
  close_settings; sleep 2; quit_app
  launch scimport
  open_pane Shortcuts
  click_ax "Search shortcuts"; drv type "Pin or Unpin"
  expect_ax "^Pin or Unpin Tab shortcut: ⌃⌥P"
  local f="$TMPROOT/shortcuts-import.json"
  printf '{"version":1,"shortcuts":{"tab.pin":{"key":"⌃⌥K"}}}\n' > "$f"
  click_ax "More shortcut actions"; click_menuitem "Import Shortcuts…"; sleep 2
  drv key cmd+shift+g; sleep 1; drv type "$f"; drv key return; sleep 1; drv key return; sleep 1.5
  expect_ax "^Pin or Unpin Tab shortcut: ⌃⌥K" 6
  close_settings; quit_app
}
sc_set_advanced_reset() { # Reset Xenon state: cancel keeps, Reset restores window settings
  launch advreset
  open_pane General; click_role "Ask before closing a window" AXCheckBox
  check 'H.get("warn_before_closing_window") is False'
  click_ax "Advanced"; sleep 0.8
  reveal "Reset Xenon state…"; click_ax "Reset Xenon state…"; expect_ax "Reset Xenon state?" 3
  click_role "Cancel" AXButton; sleep 1; check 'H.get("warn_before_closing_window") is False'
  click_ax "Reset Xenon state…"; click_role "Reset" AXButton
  check 'H.get("warn_before_closing_window") is True'
  close_settings; quit_app
}
sc_set_advanced_links() { # Chromium Settings, Privacy Settings, Developer Tools buttons open their pages
  launch advlinks
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  open_pane Advanced; click_ax "Chromium Settings…"; wait_url "chrome://settings" >/dev/null; sleep 1
  open_pane Advanced; click_ax "Chromium Privacy Settings…"; wait_url "chrome://settings/privacy" >/dev/null; sleep 1
  open_pane Advanced; reveal "Clear Pathfinder Access Cache"; click_ax "Clear Pathfinder Access Cache"; sleep 1; alive
  close_settings; quit_app
}

# ---- menu bar (AXPress on the app's own items; Quit, Hide, Minimize never)

sc_menu_tabs_file() { # File, Tabs and View menu commands
  launch menufile
  open_tabs xn-red xn-blue
  menu_cmd "File" "New Tab"; drv key escape; sleep 0.5
  menu_cmd "File" "Open Location…"; drv key escape; sleep 0.5
  menu_cmd "Tabs" "Select Previous Tab"; visible xn-red
  menu_cmd "Tabs" "Select Next Tab"; visible xn-blue
  menu_cmd "Tabs" "Select Tab 1"; visible xn-red
  menu_cmd "View" "Toggle Sidebar"; check 'H.get("sidebar_visible") is False'
  menu_cmd "View" "Toggle Sidebar"; check 'H.get("sidebar_visible") is True'
  menu_cmd "View" "Appearance" "Dark"; check 'L["xenon"].get("appearance_choice") == 2'
  menu_cmd "View" "Appearance" "Match System"; check 'L["xenon"].get("appearance_choice", 0) == 0'
  page_eval xn-red.html 'window.__mark = 1' >/dev/null
  menu_cmd "View" "Reload Page"; expect_eval xn-red.html 'String(window.__mark)' undefined
  menu_cmd "Tabs" "Archive Tab"
  check 'any("xn-red" in a["url"] for a in F.get("archive", []))'
  menu_cmd "File" "Close Tab"; expect_tabs 0
  menu_cmd "File" "New Window"; expect_windows 2; no_off_display
  menu_cmd "File" "Close Window"; sleep 1; expect_windows 1
  quit_app
}
sc_menu_spaces_help() { # Spaces, Bookmarks and Help menu commands
  launch menuspaces
  menu_cmd "Spaces" "New Space…"; expect_ax "Space name" 4; drv type "Menu"; drv key return; check 'names == ["Home", "Menu"]'
  menu_cmd "Spaces" "Rename Space…"; sleep 0.8; drv key cmd+a; drv type "Named"; drv key return; check 'names == ["Home", "Named"]'
  menu_cmd "Spaces" "Previous Space"; menu_cmd "Spaces" "Next Space"; menu_cmd "Spaces" "Select Space 2"
  menu_cmd "Spaces" "Delete Space…"; sleep 0.8; click_role "Delete" AXButton; check 'names == ["Home"]'
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  menu_cmd "Bookmarks" "Bookmark This Tab…"; shot bookmark >/dev/null; drv key return; sleep 3
  check 'any("xn-red" in open(os.path.join(root, d, "Bookmarks")).read() for d in A if os.path.exists(os.path.join(root, d, "Bookmarks")))'
  menu_cmd "Help" "Take the Tour"; expect_ax "Skip tour" 6; click_ax "Skip tour"; sleep 1
  menu_cmd "Help" "What's Different from Arc"; expect_ax "Skip tour" 6; click_ax "Skip tour"
  quit_app
}
sc_menu_more_button() { # the toolbar More menu items that stay inside the window
  launch moremenu
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  ui_menu "Find…"; expect_ax "Find in page" 3; drv key escape
  ui_menu "History"; wait_url "chrome://history" >/dev/null
  ui_menu "Downloads"; wait_url "chrome://downloads" >/dev/null
  ui_menu "More Tools" "Extensions"; wait_url "chrome://extensions" >/dev/null
  ui_menu "Recently Archived"; expect_menuitem "No Archived Tabs" 3; drv key escape; drv key escape
  ui_menu "New Incognito Window"; sleep 1.5; expect_windows 2; no_off_display
  drv key cmd+w; sleep 1.5
  [ -n "${DRY:-}" ] || [ "$(windows_count)" = 1 ] || { drv key cmd+w; sleep 1.5; }
  expect_windows 1
  quit_app
}

# ---- tour

tour_walk() { # expected-track: advance with the callout's button until it is gone
  expect_ax "Skip tour" 8
  local i n=0
  for i in $(seq 1 30); do
    [ -n "${DRY:-}" ] && break
    drv ax-find "Skip tour" >/dev/null 2>&1 || break
    local b xy=""
    for b in "Next" "Done" "Got it"; do xy=$(drv ax-find "$b" AXButton 2>/dev/null) && break; xy=""; done
    # shellcheck disable=SC2086
    [ -n "$xy" ] && { drv click $xy; n=$((n + 1)); }
    sleep 1.2; no_off_display
  done
  [ -n "${DRY:-}" ] || { say "tour: $n steps"; [ "$n" -ge 3 ] || fail "the tour showed only $n steps"; }
  expect_no_ax "Skip tour"
  check "json.loads(L['xenon']['onboarding']).get('track') == '$1'"
}
sc_tour_full_replay() { # More > Help > Take the Tour, to the end; again, skipped
  launch tourfull
  ui_menu "Help" "Take the Tour"; tour_walk full
  ui_menu "Help" "Take the Tour"; expect_ax "Skip tour" 8; click_ax "Skip tour"; sleep 1; expect_no_ax "Skip tour"
  quit_app
  launch tourfull
  sleep 3; expect_no_ax "Skip tour"
  quit_app
}
sc_tour_arc_replay() { # More > Help > What's Different from Arc, to the end
  launch tourarc
  ui_menu "Help" "What's Different from Arc"; tour_walk arc
  quit_app
}
welcome_pick_tour() { # profile choice
  wlaunch "$1" natural; wstart; wfresh
  wc_ "Continue"; wpage "$PG_APPS"; wc_ "Skip for now"; wpage "$PG_PRIVACY"
  wc_ "Continue"; wpage "$PG_PASS"; wc_ "Skip for now"
  wpage "$PG_DEFAULT"; wc_ "I'm juggling a few right now"
  wpage "How should we show you around?"; wc_ "$2"
  wbrowser
}
sc_welcome_tour_full() { welcome_pick_tour wtfull "Teach me everything"; tour_walk full; wquit; }
sc_welcome_tour_arc() { welcome_pick_tour wtarc "I've used Arc"; tour_walk arc; wquit; }
sc_welcome_tour_none() {
  welcome_pick_tour wtnone "Leave me alone, I know what I'm doing"
  sleep 3; expect_no_ax "Skip tour"; wquit
  chk "tour declined" 'json.loads(X.get("onboarding", "{}")).get("track") == "none"'
  soft_end
}

# ---- keyboard only

sc_a11y_keyboard_sidebar() { # Focus Sidebar, arrows, Return, Delete
  launch kbside
  open_tabs xn-red xn-blue fm-find
  drv key ctrl+cmd+t; sleep 0.8; drv key up; drv key return; sleep 1; visible xn-blue
  drv key ctrl+cmd+t; sleep 0.8; drv key up; drv key return; sleep 1; visible xn-red
  drv key ctrl+cmd+t; sleep 0.8; drv key delete; sleep 1; expect_tabs 2
  drv key escape; check 'len(F["tabs"]) == 2 and not any("xn-red" in t["url"] for t in F["tabs"])'
  quit_app
}
sc_a11y_keyboard_settings() { # Settings by keys only: Cmd+1..7, arrows, Tab, Escape (nothing is activated)
  launch kbset
  drv key cmd+,; expect_ax "Show the sidebar" 5
  drv key cmd+2; expect_ax "Add Space" 3
  drv key cmd+3; expect_ax "Add Profile" 3
  drv key cmd+4; expect_ax "Add rule" 3
  drv key cmd+5; expect_ax "Search shortcuts" 3
  drv key cmd+6; expect_ax "Use Helium services" 3
  drv key cmd+7; expect_ax "Developer Tools" 3
  drv key cmd+1; expect_ax "Show the sidebar" 3
  drv key right; expect_ax "Add Space" 3
  drv key left; expect_ax "Show the sidebar" 3
  local i; for i in 1 2 3 4 5 6 7 8; do drv key tab; done; shot focus-ring >/dev/null
  drv key escape; sleep 1; expect_windows 1
  quit_app
}

# ---- seeded random input, inside the browser window only

stress_run() { # seed steps
  local seed=$1 steps=$2
  launch "stress$seed"
  open_tabs xn-red xn-blue fm-find fm-links
  new_space "Two"; drv key ctrl+1; sleep 1
  local crashes0; crashes0=$(crash_count)
  local plan="$RUN/stress-$seed.plan"
  # Excluded on purpose: quit / hide / minimise, Cmd+O, Cmd+P, Cmd+S, Cmd+,
  # right clicks (page and sidebar menus reach Services and Settings).
  python3 - "$seed" "$steps" > "$plan" <<'PY'
import random, sys
r = random.Random(int(sys.argv[1]))
KEYS = ["cmd+t", "cmd+w", "cmd+l", "cmd+f", "cmd+r", "cmd+[", "cmd+]", "cmd+d", "cmd+shift+t", "cmd+shift+a",
        "ctrl+tab", "ctrl+cmd+left", "ctrl+cmd+right", "ctrl+1", "ctrl+2", "ctrl+cmd+s", "cmd+1", "cmd+9",
        "escape", "return", "tab", "up", "down", "left", "right", "delete"]
for _ in range(int(sys.argv[2])):
    k = r.random()
    if k < 0.40: print("click", r.randrange(1000), r.randrange(1000))
    elif k < 0.70: print("key", r.choice(KEYS))
    elif k < 0.80: print("type", "".join(r.choice("abcdefghijklmnopqrstuvwxyz") for _ in range(r.randint(1, 8))))
    elif k < 0.90: print("scroll", r.randrange(1000), r.randrange(1000), r.choice([-600, -200, 200, 600]))
    else: print("drag", r.randrange(1000), r.randrange(1000), r.randrange(1000), r.randrange(1000))
PY
  say "stress seed $seed, $steps steps, plan $plan (replay: XN_STRESS_SEED=$seed)"
  local n=0 kind a b c d
  # fd 3: nothing inside the loop can eat the plan from stdin.
  while read -r kind a b c d <&3; do
    n=$((n + 1))
    if [ -z "${DRY:-}" ]; then
      alive
      [ "$(windows_count)" -gt 0 ] || { drv key cmd+n; sleep 1.5; }
      drv ax-find "Make Xenon the default browser" >/dev/null 2>&1 && drv key cmd+w
      if drv ax-find "Dictate" >/dev/null 2>&1 && [ "$kind" != key ] && [ "$kind" != type ]; then drv key escape; fi
    fi
    win_rect
    # Below the top bar (traffic lights, toolbar menus) and inside the edges.
    local xa=$((WX + 6)) ya=$((WY + 90)) xs=$((WW - 12)) ys=$((WH - 96))
    case $kind in
      click) drv click $((xa + xs * a / 1000)) $((ya + ys * b / 1000)) ;;
      key) drv key "$a" ;;
      type) drv type "$a" ;;
      scroll) drv scroll $((xa + xs * a / 1000)) $((ya + ys * b / 1000)) 0 "$c" ;;
      drag) drv drag $((xa + xs * a / 1000)) $((ya + ys * b / 1000)) $((xa + xs * c / 1000)) $((ya + ys * d / 1000)) ;;
    esac
    [ $((n % 25)) -eq 0 ] && { no_off_display; say "stress step $n/$steps"; shot "step$n" >/dev/null; }
    [ -n "${DRY:-}" ] && [ "$n" -ge 10 ] && break
    sleep 0.15
  done 3< "$plan"
  alive; no_off_display
  [ "$(windows_count)" -gt 0 ] || { drv key cmd+n; sleep 1.5; }
  drv key escape; drv key escape; sleep 1
  # Not hung: a new tab still loads and runs script.
  newtab_url "${BASE}fm-title.html?t=alive"; wait_url "t=alive" 15 >/dev/null; expect_eval "t=alive" 'document.title' alive
  check 'F.get("version") is not None and isinstance(F.get("tabs"), list) and len(names) >= 1'
  [ -n "${DRY:-}" ] || [ "$(crash_count)" = "$crashes0" ] || fail "a crash report appeared (seed $seed)"
  [ -n "${DRY:-}" ] || ! ls "$PROF"/*/"Xenon State".corrupt-* >/dev/null 2>&1 || fail "state file was quarantined (seed $seed)"
  quit_app
}
sc_stress_random_a() { stress_run "${XN_STRESS_SEED:-101}" "${XN_STRESS_STEPS:-150}"; }
sc_stress_random_b() { stress_run "${XN_STRESS_SEED:-202}" "${XN_STRESS_STEPS:-150}"; }
