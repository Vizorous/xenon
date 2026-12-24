# shellcheck shell=bash
# Window and navigation scenarios. Sourced by scenarios.sh. UNVERIFIED in a real run.

sc_nav_type_after_enter() { # regression: Cmd+T + URL right after Enter must not lose characters
  launch typerace
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  local i=0 pause lost=""
  for pause in 0 0 0 0.1 0.3 0.6; do
    i=$((i + 1))
    drv key cmd+l; drv type "${BASE}xn-red.html?n=$i"; drv key return
    sleep "$pause"
    drv key cmd+t; drv type "${BASE}fm-find.html?race=$i"; drv key return
    if [ -z "${DRY:-}" ]; then
      sleep 2.5
      cdp_urls | grep -qF -- "${BASE}fm-find.html?race=$i" || lost="$lost #$i(after ${pause}s)"
      shot "race-$i" >/dev/null
      drv key escape; sleep 0.5
    fi
  done
  [ -z "$lost" ] || fail "typed address lost or altered:$lost; tabs: $(cdp_urls | cut -d' ' -f2 | tr '\n' ' ')"
  quit_app
}
sc_nav_anchors() { # in-page anchor, Back returns to the top
  launch anchors
  goto_url "${BASE}fm-anchors.html"; wait_url fm-anchors.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"
  wait_url "#bottom" >/dev/null; expect_eval fm-anchors.html 'String(scrollY > 500)' true
  drv key "cmd+["; sleep 1; expect_eval fm-anchors.html 'String(scrollY < 100)' true
  drv key "cmd+]"; sleep 1; expect_eval fm-anchors.html 'String(scrollY > 500)' true
  quit_app
}
sc_nav_server_redirect() { # HTTP 302 lands on the target; Back does not bounce
  launch redirect302
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  goto_url "${FM_BASE}redirect"; wait_url "landed?from=302" >/dev/null
  expect_eval landed 'document.title' landed
  drv key "cmd+["; wait_url xn-red.html >/dev/null
  quit_app
}
sc_nav_http_errors() { # 404 and 500 pages render, the tab stays usable
  launch httperr
  goto_url "${FM_BASE}status/404"; wait_url status/404 >/dev/null; expect_eval status/404 'document.title' status-404
  goto_url "${FM_BASE}status/500"; wait_url status/500 >/dev/null; expect_eval status/500 'document.title' status-500
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null; alive
  quit_app
}
sc_nav_long_url() { # an 8000 character address: loads, shows in the bar, copies, restores
  launch longurl
  goto_url "${BASE}fm-longlink.html"; wait_url fm-longlink.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"; wait_url "t=longurl" >/dev/null
  expect_eval "t=longurl" 'String(location.href.length > 8000)' true
  local saved="$TMPROOT/pasteboard.saved"
  [ -n "${DRY:-}" ] || pbpaste > "$saved"
  drv key cmd+shift+c; sleep 0.8
  if [ -z "${DRY:-}" ]; then
    local n; n=$(pbpaste | wc -c | tr -d ' '); pbcopy < "$saved"
    [ "$n" -gt 8000 ] || fail "Copy URL gave $n characters"
  fi
  sleep 2; quit_app
  launch longurl
  check 'any(len(t["url"]) > 8000 for t in F["tabs"])'
  quit_app
}
sc_nav_toolbar_buttons() { # toolbar Back / Forward / Reload, then History menu Back / Forward
  launch toolbar
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  click_role "Back" AXButton; wait_url xn-red.html >/dev/null
  click_role "Forward" AXButton; wait_url xn-blue.html >/dev/null
  wait_ready xn-blue.html; page_eval xn-blue.html 'window.__mark = 1' >/dev/null
  click_role "Reload" AXButton; sleep 1.5; expect_eval xn-blue.html 'String(window.__mark)' undefined
  menu_cmd "History" "Back"; wait_url xn-red.html >/dev/null
  menu_cmd "History" "Forward"; wait_url xn-blue.html >/dev/null
  quit_app
}

# ---- windows

two_tabs_and_close_sheet() { open_tabs xn-red xn-blue; drv key cmd+shift+w; expect_ax "Close window and 2 tabs?" 4; }
sc_win_close_cancel() { # closing a window with tabs asks; Cancel keeps everything
  launch closecancel
  two_tabs_and_close_sheet
  click_role "Cancel" AXButton; sleep 1
  expect_windows 1; expect_tabs 2
  quit_app
}
sc_win_close_accept() { # Close really closes the window and drops its unpinned tabs
  launch closeok
  two_tabs_and_close_sheet
  click_role "Close" AXButton; sleep 1.5
  expect_gone_window 0
  check 'len(F.get("tabs", [])) == 0'
  quit_app
}
sc_win_close_warning_off() { # Settings switch off: the window closes without asking
  launch closeoff
  drv key cmd+,; click_ax "General"; click_role "Ask before closing a window" AXCheckBox
  check 'H.get("warn_before_closing_window") is False'
  drv key cmd+w; sleep 0.8
  open_tabs xn-red xn-blue
  drv key cmd+shift+w; sleep 1.5
  expect_gone_window 0
  quit_app
}
sc_win_move() { # drag the window by its top edge; it stays on the Testing Display
  launch winmove
  win_rect; local x0=$WX y0=$WY
  drv drag "$((WX + WW / 2))" "$((WY + 6))" "$((WX + WW / 2 + 50))" "$((WY + 46))"; sleep 1
  no_off_display; win_rect
  [ -n "${DRY:-}" ] || [ "$WX,$WY" != "$x0,$y0" ] || fail "the window did not move from $x0,$y0"
  quit_app
}
sc_win_resize_min() { # shrink past the minimum: stops at a usable size, grows back
  launch winmin
  open_tabs xn-red
  win_rect; local w0=$WW h0=$WH x0=$WX y0=$WY
  drv drag "$((WX + WW - 2))" "$((WY + WH - 2))" "$((WX + 120))" "$((WY + 100))"; sleep 1
  win_rect
  if [ -z "${DRY:-}" ]; then
    { [ "$WW" -lt "$w0" ] && [ "$WH" -lt "$h0" ]; } || fail "window did not shrink (${WW}x$WH)"
    { [ "$WW" -ge 300 ] && [ "$WH" -ge 200 ]; } || fail "window shrank below a usable size (${WW}x$WH)"
    say "minimum window ${WW}x$WH"
  fi
  shot minimum >/dev/null; alive
  drv drag "$((WX + WW - 2))" "$((WY + WH - 2))" "$((x0 + w0 - 2))" "$((y0 + h0 - 2))"; sleep 1
  visible xn-red
  quit_app
}
sc_win_zoom() { # Window > Zoom twice: bigger or smaller, then back
  launch winzoom
  win_rect; local r0="$WX,$WY ${WW}x$WH"
  menu_cmd "Window" "Zoom"; sleep 1; no_off_display; win_rect
  [ -n "${DRY:-}" ] || [ "$WX,$WY ${WW}x$WH" != "$r0" ] || fail "Zoom changed nothing ($r0)"
  menu_cmd "Window" "Zoom"; sleep 1; win_rect
  [ -n "${DRY:-}" ] || [ "$WX,$WY ${WW}x$WH" = "$r0" ] || fail "second Zoom gave $WX,$WY ${WW}x$WH, was $r0"
  quit_app
}
two_windows_restart() { # profile quit|kill: the first window adopts every saved tab
  launch "$1"
  open_tabs xn-red
  drv key cmd+n; sleep 2; expect_windows 2; no_off_display
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  sleep 3
  if [ "$2" = quit ]; then quit_app
  else logrun kill-9 "test browser"; [ -n "${DRY:-}" ] || kill -9 "$APP_PID"; sleep 1; fi
  launch "$1"
  expect_windows 1
  check 'all(any(p in t["url"] for t in F["tabs"]) for p in ("xn-red", "xn-blue"))'
  quit_app
}
sc_win_two_restore_quit() { two_windows_restart twoquit quit; }
sc_win_two_restore_kill() { two_windows_restart twokill kill; }
sc_win_private_no_trace() { # private browsing leaves nothing in the profile
  launch privtrace
  goto_url "${BASE}fm-title.html?t=seenpublic"; wait_url "t=seenpublic" >/dev/null
  drv key cmd+shift+n; sleep 2.5; expect_windows 2; no_off_display
  goto_url "${BASE}fm-title.html?t=secretzebra"; wait_url "t=secretzebra" >/dev/null
  drv key cmd+w; sleep 1.5
  [ -n "${DRY:-}" ] || [ "$(windows_count)" = 1 ] || { drv key cmd+w; sleep 1.5; }
  expect_windows 1; sleep 3; quit_app
  [ -n "${DRY:-}" ] && { say "[dry] search the profile for the private address"; return 0; }
  grep -rqa seenpublic "$PROF" || fail "control: the normal visit is not in the profile"
  local hit; hit=$(grep -rla secretzebra "$PROF" | head -3 | sed "s#$PROF/##" | tr '\n' ' ')
  [ -z "$hit" ] || fail "private address found in: $hit"
}
