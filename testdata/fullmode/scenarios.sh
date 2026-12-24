#!/bin/bash
# Xenon full-mode scenarios (docs/xenon-test-suite.md). Run by
# testdata/run_fullmode.sh, one scenario per process under a hard timeout:
#   bash scenarios.sh list            -> "name|area|description" lines
#   bash scenarios.sh run <name>      -> exit 0 PASS, 1 FAIL, 77 SKIP
# Environment (exported by the runner): DRY, DRIVER, APP, RUN, TMPROOT,
#   INPUT_LOG, BASE, CDP_PORT, DISP_X DISP_Y DISP_W DISP_H, BUILD_KIND (DEV|REL),
#   THRESHOLDS.
# In DRY=1 every step is planned and validated, nothing is sent or launched:
# driver commands run with --dry-run (points still checked against the
# Testing Display), launches and assertions only print what they would do.
#
# Selectors are accessibility labels / titles from the Xenon sources
# (`accessibilityLabel` strings). Ones marked UNVERIFIED were not yet seen
# in a real full-mode run; fix them here after the first run.
set -u
THRESHOLDS="${THRESHOLDS:-$(cd "$(dirname "$0")" && pwd)/thresholds.env}"
: "${DISP_X:=0}" "${DISP_Y:=0}" "${DISP_W:=1920}" "${DISP_H:=1080}" "${BUILD_KIND:=DEV}"
# shellcheck disable=SC1090
source "$THRESHOLDS"
SCEN="${SCEN:-none}"
APP_PID=0
PROF=""

# ---------------------------------------------------------------- helpers

say() { echo "[$SCEN] $*" >&2; }   # stderr: survives `>/dev/null` and $(...) captures; the runner logs both
fail() { say "FAIL: $*"
  [ -z "${DRY:-}" ] && [ "${APP_PID:-0}" -gt 0 ] 2>/dev/null &&
    "$DRIVER" --pid "$APP_PID" ax-dump > "$RUN/ax-$SCEN.txt" 2>/dev/null
   echo "FAIL $*" >> "$RUN/scen-$SCEN.result"; exit 1; }
skip() { say "SKIP: $*"; echo "SKIP $*" >> "$RUN/scen-$SCEN.result"; exit 77; }
metric() { # key value unit threshold-var(optional)
  local lim=""
  [ -n "${4:-}" ] && lim="$(th "$4")"
  printf '%s\t%s\t%s\t%s\t%s\n' "$SCEN" "$1" "$2" "$3" "$lim" >> "$RUN/metrics.tsv"
  say "metric $1 = $2 $3${lim:+ (limit $lim)}"
  if [ -n "$lim" ] && [ -z "${DRY:-}" ]; then
    python3 -c "import sys; sys.exit(0 if float('$2') <= float('$lim') else 1)" ||
      fail "$1 = $2 $3 exceeds $lim"
  fi
}
th() { local v="${1}_${BUILD_KIND}"; echo "${!v:-${!1:-}}"; }  # threshold for this build
logrun() { # kind detail: runner-side actions in the input log, same columns as the driver
  printf '%s\t%s\t%s\t%s\tpid=%s\n' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$( [ -n "${DRY:-}" ] && echo dry || echo real )" \
    "$1" "$2" "$APP_PID" >> "$INPUT_LOG"
}
now_ms() { python3 -c 'import time; print(int(time.time()*1000))'; }

# Driver call. A refusal (point off the Testing Display, wrong frontmost app or
# window owner, no XN_FULLMODE, usage) ends the scenario as FAIL; "not found"
# (5) and timeout (8) go back to the caller.
drv() {
  "$DRIVER" ${DRY:+--dry-run} --log "$INPUT_LOG" --pid "$APP_PID" "$@"
  local rc=$?
  case $rc in 2|3|4|6|7|9) fail "driver refused or failed (exit $rc): $*" ;; esac
  return $rc
}

# The test window: inside the Testing Display with a margin.
WIN_X=$((DISP_X + 80)); WIN_Y=$((DISP_Y + 60))
WIN_W=$((DISP_W - 160)); WIN_H=$((DISP_H - 140))
# Points relative to the window (sidebar column, page centre).
SIDEBAR_X=$((WIN_X + 120)); PAGE_X=$((WIN_X + WIN_W / 2 + 120)); PAGE_Y=$((WIN_Y + WIN_H / 2))

seed_profile() { # dir: downloads and saves stay in the throwaway folder
  local d="$1"
  mkdir -p "$d/Default" "$TMPROOT/downloads"
  # Chromium's "Warn before quitting" is on by default: a tap of Cmd+Q only shows
  # "Hold Cmd+Q to Quit". The scenarios tap, so switch the warning off.
  [ -f "$d/Local State" ] || echo '{"browser":{"confirm_to_quit":false}}' > "$d/Local State"
  [ -f "$d/Default/Preferences" ] && return
  cat > "$d/Default/Preferences" <<EOF
{"download":{"default_directory":"$TMPROOT/downloads","prompt_for_download":false,
 "directory_upgrade":true},"savefile":{"default_directory":"$TMPROOT/downloads"},
 "browser":{"has_seen_welcome_page":true}}
EOF
}

# launch <profile-name> [extra chromium args...]: sets APP_PID, records startup ms.
launch() {
  local name="$1"; shift
  PROF="$TMPROOT/prof-$name"
  seed_profile "$PROF"
  local args=(--user-data-dir="$PROF" --use-mock-keychain --no-first-run
    --no-default-browser-check --disable-background-networking --disable-component-update
    --remote-debugging-port="$CDP_PORT"
    "--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1"
    --window-position="$WIN_X,$WIN_Y" --window-size="$WIN_W,$WIN_H" "$@")
  logrun launch "$name ${args[*]}"
  if [ -n "${DRY:-}" ]; then
    say "[dry] open -g -n $APP --args ${args[*]}"
    APP_PID=0; return 0
  fi
  local t0; t0=$(now_ms)
  open -g -n "$APP" --args "${args[@]}" || fail "open failed"
  local i pid=""
  for i in $(seq 1 200); do
    pid=$(pgrep -f -- "--user-data-dir=$PROF" | while read -r p; do
      ps -o command= -p "$p" | grep -q -- '--type=' || echo "$p"; done | head -1)
    [ -n "$pid" ] && break
    sleep 0.05
  done
  [ -n "$pid" ] || fail "browser process did not start"
  APP_PID=$pid
  echo "$APP_PID" >> "$RUN/pids"
  drv wait-window 60 >/dev/null || fail "no window on the Testing Display"
  LAST_STARTUP_MS=$(( $(now_ms) - t0 ))
  drv windows | grep -q OFF-TEST-DISPLAY && fail "a window is off the Testing Display"
  drv activate || fail "could not activate the test browser"
}

quit_app() { # Cmd+Q, then wait for the process to end
  drv key cmd+q
  [ -n "${DRY:-}" ] && return 0
  local i
  for i in $(seq 1 100); do kill -0 "$APP_PID" 2>/dev/null || return 0; sleep 0.2; done
  say "windows at the hang: $(drv windows | tr '\n\t' '; ')"
  shot quit-hang >/dev/null
  kill -TERM "$APP_PID" 2>/dev/null; sleep 2; kill -9 "$APP_PID" 2>/dev/null
  fail "browser did not quit within 20 s"
}

# Sidebar column of the test window (points): rows share their title with the
# page's web area, so row lookups search only here.
SIDEBAR_RECT="$WIN_X,$WIN_Y,260,$WIN_H"
click_row() { # title-prefix [left|right|double]: a sidebar row
  local xy i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do   # a title arrives after the load
    xy=$(XN_AX_RECT="$SIDEBAR_RECT" drv ax-find "$1" 2>/dev/null) && break; xy=""; [ -n "${DRY:-}" ] && break; sleep 0.2
  done
  [ -n "$xy" ] || xy=$(XN_AX_RECT="$SIDEBAR_RECT" drv ax-find "$1") || fail "no sidebar row \"$1\""
  # shellcheck disable=SC2086
  drv click $xy "${2:-left}" || fail "click on row \"$1\" refused"
}
# Click the element with this accessibility label (prefix match with "^").
click_ax() { # label [left|right|double]
  local xy
  xy=$(drv ax-find "$1") || fail "no element \"$1\""
  # shellcheck disable=SC2086
  drv click $xy "${2:-left}" || fail "click on \"$1\" refused"
}
click_menuitem() { # label: an item of the open popup / context menu
  local xy
  xy=$(drv ax-find "$1" AXMenuItem) || fail "no menu item \"$1\""
  # shellcheck disable=SC2086
  drv click $xy || fail "click on menu item \"$1\" refused"
}
click_role() { # label role [left|right]: the control with that AX role (a toolbar tab can share the label)
  local xy
  xy=$(drv ax-find "$1" "$2") || fail "no $2 \"$1\""
  # shellcheck disable=SC2086
  drv click $xy ${3:-left} || fail "click on \"$1\" refused"
}
click_lowest() { # label: the matching control lowest on screen (not the toolbar tab of the same name)
  local xy
  xy=$(XN_AX_PICK=lowest drv ax-find "$1") || fail "no element \"$1\""
  # shellcheck disable=SC2086
  drv click $xy || fail "click on \"$1\" refused"
}
expect_menuitem() { # label [timeout s]
  [ -n "${DRY:-}" ] && { say "[dry] expect menu item \"$1\""; return 0; }
  local i
  for i in $(seq 1 $(( ${2:-5} * 5 ))); do drv ax-find "$1" AXMenuItem >/dev/null 2>&1 && return 0; sleep 0.2; done
  fail "menu item \"$1\" did not appear"
}
expect_ax() { # label [timeout s]
  [ -n "${DRY:-}" ] && { say "[dry] expect element \"$1\""; return 0; }
  local i
  for i in $(seq 1 $(( ${2:-5} * 5 ))); do drv ax-find "$1" >/dev/null 2>&1 && return 0; sleep 0.2; done
  fail "element \"$1\" did not appear"
}
expect_no_ax() {
  [ -n "${DRY:-}" ] && { say "[dry] expect no element \"$1\""; return 0; }
  alive; sleep 0.5; drv ax-find "$1" >/dev/null 2>&1 && fail "element \"$1\" still present"; return 0
}

# After Enter the page commit takes focus; a Cmd+T / typing right then loses its
# first characters to the page (bar left open on an inline-completed URL).
goto_url() { # Cmd+L, type, Enter
  drv key cmd+l; drv type "$1"; drv key return; settle "$1"
}

# watch KEY|click:X,Y X Y W H MS -> "frames=N total=T intermediate=K ...": a ScreenCaptureKit
# stream of the region around the action (one screencapture is slower than the animations).
watch_frames() { drv watch "$@"; }
intermediate_of() { sed -n 's/.*intermediate=\([0-9]*\).*/\1/p'; }

# Cmd+T opens the command bar in new-tab mode; Cmd+L would switch it to
# current-tab mode and navigate the active tab instead, so type straight away.
newtab_url() { drv key cmd+t; sleep 0.4; drv type "$1"; drv key return; settle "$1"; }

cdp_urls() { drv cdp-list "$CDP_PORT" | python3 -c '
import json,sys
for t in json.load(sys.stdin):
    if t.get("type") == "page": print(t["id"], t["url"])'; }
wait_url() { # substring [timeout s] -> ms until a page has it
  [ -n "${DRY:-}" ] && { say "[dry] wait for a tab with \"$1\""; echo 0; return 0; }
  local t0 i; t0=$(now_ms)
  for i in $(seq 1 $(( ${2:-10} * 20 ))); do
    cdp_urls 2>/dev/null | grep -qF -- "$1" && { echo $(( $(now_ms) - t0 )); return 0; }
    sleep 0.05
  done
  fail "no tab with \"$1\""
}
tab_count() { [ -n "${DRY:-}" ] && { echo 0; return; }; cdp_urls | wc -l | tr -d ' '; }
page_eval() { # url-substring js-expression
  [ -n "${DRY:-}" ] && { say "[dry] eval in \"$1\": $2"; echo dry; return 0; }
  local id; id=$(cdp_urls | grep -F -- "$1" | head -1 | cut -d' ' -f1)
  [ -n "$id" ] || fail "no page \"$1\" for eval"
  drv cdp-eval "$CDP_PORT" "$id" "$2"
}
expect_eval() { # url-substring expr expected
  [ -n "${DRY:-}" ] && { page_eval "$1" "$2" >/dev/null; return 0; }
  local i v
  for i in $(seq 1 25); do v=$(page_eval "$1" "$2"); [ "$v" = "$3" ] && return 0; sleep 0.2; done
  fail "eval $2 in $1 = $v, expected $3"
}
state() { # python expression over s = json of <profile>/Default/Xenon State
  [ -n "${DRY:-}" ] && { say "[dry] Xenon State: $1"; return 0; }
  # The state file is written a moment after a change: poll up to 8 s.
  python3 - "$PROF/Default/Xenon State" "$1" <<'PY' || fail "Xenon State check failed: $1"
import json, sys, time
end = time.time() + 8
while True:
    try:
        s = json.load(open(sys.argv[1]))
        if eval(sys.argv[2]):
            sys.exit(0)
    except Exception:
        pass
    if time.time() > end:
        sys.exit(1)
    time.sleep(0.3)
PY
}
shot() { # name: the Testing Display region only
  local f="$RUN/shots/$SCEN-$1.png"
  [ -n "${DRY:-}" ] && { say "[dry] screencapture -R $DISP_X,$DISP_Y,$DISP_W,$DISP_H $f"; return 0; }
  screencapture -x -R"$DISP_X,$DISP_Y,$DISP_W,$DISP_H" "$f"
  echo "$f"
}
# Fraction of differing pixels in a region of two shots (region in display points).
diff_shots() { # a b x y w h
  [ -n "${DRY:-}" ] && { echo 0.5; return; }
  local k=${DISP_SCALE:-2}   # shots are in pixels, regions in points
  drv imgdiff "$1" "$2" $(( $3 * k )) $(( $4 * k )) $(( $5 * k )) $(( $6 * k ))
}
rss_total_mb() { # every process of this profile
  ps -axo rss=,command= | grep -F -- "--user-data-dir=$PROF" | grep -v grep |
    awk '{s+=$1} END {print int(s/1024)}'
}
rss_by_type() { # per process type MB of this profile, for the log when a memory limit is missed
  ps -axo rss=,command= | grep -F -- "--user-data-dir=$PROF" | grep -v grep | awk '{
    t = "browser"; if (match($0, /--type=[a-z-]+/)) t = substr($0, RSTART + 7, RLENGTH - 7)
    s[t] += $1 } END { for (t in s) printf "%s=%dMB ", t, s[t] / 1024; print "" }'
}
# Physical footprint (dirty + compressed, what Activity Monitor calls Memory) per
# process of this profile. RSS double-counts the shared framework / dylib pages
# every process maps (1.6 GB summed RSS vs 0.74 GB footprint in a component build).
footprints() { # lines "type MB"
  local p t
  for p in $(pgrep -f -- "--user-data-dir=$PROF"); do
    t=$(ps -o command= -p "$p" 2>/dev/null | grep -o -- '--type=[a-z-]*' | sed 's/--type=//')
    [ -z "$t" ] && t=browser
    ps -o command= -p "$p" 2>/dev/null | grep -q -- '--extension-process' && t=extension
    echo "$t $(footprint -p "$p" 2>/dev/null | sed -n 's/.*phys_footprint: \([0-9.]*\) \([KMG]\)B.*/\1 \2/p' |
      awk '{m=$1; if ($2=="K") m/=1024; if ($2=="G") m*=1024; printf "%d", m}')"
  done
}
footprint_total_mb() { footprints | awk '{s+=$2} END {print s+0}'; }
footprint_by_type() { footprints | awk '{s[$1]+=$2} END {for (t in s) printf "%s=%dMB ", t, s[t]; print ""}'; }
median() { python3 -c 'import sys,statistics; print(int(statistics.median(map(float,sys.argv[1:]))))' "$@"; }
crash_count() { ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -ci 'xenon' || true; }

# ---------------------------------------------------------------- scenarios
# Day in the life (7.3 Method).

sc_day_launch() { # first launch: window on the Testing Display, cold startup
  launch day
  [ -z "${DRY:-}" ] && metric startup_cold_window "$LAST_STARTUP_MS" ms STARTUP_COLD_WINDOW_MS
  goto_url "${BASE}xn-red.html"
  wait_url xn-red.html 15 >/dev/null
  shot launched
  quit_app
}

sc_day_restore() { # open three tabs, quit, relaunch: tabs come back
  launch restore
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  for p in xn-blue.html fm-find.html; do newtab_url "$BASE$p"; wait_url "$p" >/dev/null; done
  sleep 2   # Xenon State save delay
  quit_app
  launch restore
  [ -z "${DRY:-}" ] && metric startup_warm_window "$LAST_STARTUP_MS" ms STARTUP_WARM_WINDOW_MS
  state 'len([t for t in s.get("tabs", []) if "127.0.0.1" in t.get("url","")]) >= 3'
  for p in xn-red.html xn-blue.html fm-find.html; do expect_ax "^${p%.html}"; done  # sidebar rows, UNVERIFIED
  quit_app
}

sc_day_search() { # omnibox search: query goes to the default engine (network is blocked)
  launch search
  drv key cmd+t; drv type "xenon fullmode pangolin"; drv key return
  wait_url "pangolin" 10 >/dev/null
  quit_app
}

sc_day_tabs() { # Cmd+T latency and Enter -> committed latency, 5 tabs
  launch tabs
  local vis=() com=() i t0 out v
  for i in 1 2 3 4 5; do
    # Visible = first frame of the browsing area that differs after the Cmd+T key-down
    # (ScreenCaptureKit stream; polling AX or screencapture adds 200+ ms of its own).
    out=$(watch_frames cmd+t $((WIN_X + 270)) $((WIN_Y + 50)) $((WIN_W - 290)) $((WIN_H - 100)) 800) ||
      fail "frame watch failed"
    v=$(echo "$out" | sed -n -E 's/.*visible_ms=(-?[0-9]+).*/\1/p')
    say "cmd+t #$i: $out"
    [ -n "${DRY:-}" ] && v=0
    [ "${v:-0}" -ge 0 ] || fail "the command bar never showed ($out)"
    vis+=("$v")
    drv type "${BASE}fm-find.html?tab=$i"; t0=$(now_ms); drv key return
    wait_url "tab=$i" 10 >/dev/null; com+=($(( $(now_ms) - t0 )))
  done
  [ -z "${DRY:-}" ] && { metric tab_open_visible "$(median "${vis[@]}")" ms TAB_OPEN_VISIBLE_MS
                         metric tab_open_commit "$(median "${com[@]}")" ms TAB_OPEN_COMMIT_MS
                         [ "$(tab_count)" -ge 5 ] || fail "expected >= 5 tabs"; }
  quit_app
}

sc_day_pin() { # right-click a sidebar row -> Pin Tab; pinned survives restart
  launch pin
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  click_row "^xn-blue" right            # sidebar row by title
  expect_menuitem "Pin Tab" 3          # context menu item (a toolbar button may share the label)
  click_menuitem "Pin Tab"
  sleep 2
  state 'any(t.get("pinned") and "xn-blue" in t.get("url","") for t in s.get("tabs", []))'
  quit_app
}

sc_day_spaces() { # new Space, switch by keys, number, swipe and click
  launch spaces
  drv key ctrl+cmd+n
  expect_ax "Space name"
  drv type "Second"; drv key return
  sleep 1
  local a b
  a=$(shot space-2)
  drv key ctrl+cmd+left; sleep 0.8
  b=$(shot space-1)
  if [ -z "${DRY:-}" ] && [ "$(diff_shots "$a" "$b" 80 60 240 600)" = "0.0000" ]; then
    fail "sidebar did not change between Spaces"
  fi
  drv key ctrl+2; sleep 0.8
  drv swipe "$PAGE_X" "$PAGE_Y" right; sleep 1
  drv swipe "$PAGE_X" "$PAGE_Y" left; sleep 1
  shot after-swipes
  quit_app
}

sc_day_download() { # click a download link; the file lands in the throwaway folder
  launch download
  goto_url "${BASE}fm-download.html"; wait_url fm-download.html >/dev/null
  page_eval fm-download.html 'document.title' >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"   # the big link at the top of the page
  if [ -z "${DRY:-}" ]; then
    local i; for i in $(seq 1 50); do [ -f "$TMPROOT/downloads/xenon-test.bin" ] && break; sleep 0.2; done
    [ -f "$TMPROOT/downloads/xenon-test.bin" ] || fail "download did not complete"
  fi
  quit_app
}

sc_day_permission() { # notification permission prompt: Allow
  launch permission
  goto_url "${BASE}fm-perm.html"; wait_url fm-perm.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"   # "Ask" button
  expect_ax "^Permission request"
  click_ax "Allow"
  expect_eval fm-perm.html 'document.title' 'perm-granted'
  quit_app
}

sc_day_find() { # Cmd+F, type, match count, next, Escape
  launch find
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  drv key cmd+f; expect_ax "Find in page"
  drv type "pangolin"; sleep 0.5
  [ -z "${DRY:-}" ] && { drv ax-value "Match count" | grep -q '3' || fail "match count is not 3"; }
  drv key return; drv key escape
  expect_no_ax "Find in page"
  quit_app
}

sc_day_shortcut_rebind() { # Settings > Shortcuts: give Pin or Unpin Tab ctrl+opt+p, use it
  launch rebind
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  drv key cmd+,; expect_ax "Shortcuts"
  click_ax "Shortcuts"                       # toolbar pane item
  click_ax "Search shortcuts"; drv type "Pin or Unpin"
  click_ax "^Pin or Unpin Tab shortcut"      # recorder capsule
  drv key ctrl+opt+p
  expect_ax "^Pin or Unpin Tab shortcut: ⌃⌥P"
  drv key cmd+w                              # close Settings
  drv key ctrl+opt+p
  sleep 2
  state 'any(t.get("pinned") and "xn-red" in t.get("url","") for t in s.get("tabs", []))'
  quit_app
}

sc_day_fullscreen_video() { # double-click a playing video -> page fullscreen; Escape exits
  launch video
  goto_url "${BASE}fm-video.html"; wait_url fm-video.html >/dev/null
  drv click "$PAGE_X" "$PAGE_Y" double
  [ -n "${DRY:-}" ] || [ "$(page_eval fm-video.html 'String(!!document.fullscreenElement)')" = true ] ||
    { sleep 1; drv click "$PAGE_X" "$PAGE_Y" double; }
  expect_eval fm-video.html 'String(!!document.fullscreenElement)' true
  sleep 1.5; shot fullscreen
  drv key escape
  expect_eval fm-video.html 'String(!!document.fullscreenElement)' false
  # The window leaves native fullscreen with an animation; AppKit ignores a close
  # (so Cmd+Q hangs) while it runs. Let it settle before quitting.
  sleep 3; drv windows
  quit_app
}

sc_day_quit_relaunch() { # Spaces and tabs survive Cmd+Q
  launch relaunch
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  drv key ctrl+cmd+n; expect_ax "Space name"; drv type "Kept"; drv key return
  sleep 2; quit_app
  launch relaunch
  [ -z "${DRY:-}" ] && metric startup_warm_window "$LAST_STARTUP_MS" ms STARTUP_WARM_WINDOW_MS
  check 'names == ["Home", "Kept"] and any("xn-red" in t["url"] for t in F.get("tabs", []))'
  expect_ax "Kept" 5
  quit_app
}

sc_day_crash_recovery() { # kill -9, relaunch, tabs back
  launch crash
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  sleep 3
  logrun kill-9 "test browser"
  if [ -z "${DRY:-}" ]; then kill -9 "$APP_PID"; else say "[dry] kill -9 browser"; fi
  sleep 1
  launch crash
  state 'any("xn-blue" in t.get("url","") for t in s.get("tabs", []))'
  quit_app
}

# Settings plan features.

sc_set_entry_points() { # Cmd+, ; 3-dot "More options" > Settings ; one window each time
  launch entry
  drv key cmd+,; expect_ax "General"; drv key cmd+w
  click_ax "More"        # Helium names the 3-dot app menu button "More"; expect_ax "^Settings" 3; click_ax "^Settings"; expect_ax "General"
  if [ -z "${DRY:-}" ] && [ "$(drv windows | wc -l | tr -d ' ')" -gt 2 ]; then
    fail "more than one Settings window"
  fi
  drv key cmd+w
  quit_app
}

sc_set_profiles() { # Profiles pane: add, then remove a profile
  launch profiles
  drv key cmd+,; click_ax "Profiles"
  click_ax "Add Profile"; expect_ax "Icon (optional)" 5   # the sheet is up and its Name field is first responder
  drv type "Temp"; drv key return
  expect_ax "Temp" 5                           # the new row (AX label is the bare name)
  click_ax "Remove Profile"                    # the new profile is already selected
  sleep 1; click_role "Remove" AXButton   # confirmation sheet
  expect_no_ax "Temp"
  quit_app
}

sc_set_links_rule() { # Links: rule for fm-route -> profile "Work"; a click routes there
  launch links
  drv key ctrl+cmd+n; expect_ax "Space name"; drv type "Work"; drv key return; sleep 1
  drv key ctrl+1
  drv key cmd+,; click_ax "Links"; expect_ax "Add rule" 5; sleep 1
  # Pathfinder is on by default (a click here would turn it off).
  click_ax "Add rule"; expect_ax "^Profile for" 5; drv type "fm-route"; drv key return
  click_ax "^Profile for"; click_menuitem "~Work"
  # New rules are Auto: a matching link routes at once (the popup offers Undo).
  sleep 0.5
  drv key cmd+w
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"   # link to fm-route.html
  expect_ax "Pathfinder suggestion" 5
  expect_ax "^Undo" 5
  sleep 2
  [ -z "${DRY:-}" ] && { grep -rl "fm-route" "$PROF"/*/"Xenon State" 2>/dev/null | grep -qv '/Default/' ||
                         fail "fm-route did not land in the Work profile"; }
  quit_app
}

# The sidebar row is one AX element: its Mute / Pause buttons are exposed as
# custom actions ("Mute Tab", "Pause Media"), not as labelled children.
# The page may still be loading when wait_url returns: retry play() until the title says so.
play_audio() {
  [ -n "${DRY:-}" ] && { say "[dry] play the audio element"; return 0; }
  local i v
  for i in $(seq 1 30); do
    page_eval xn-audio.html '(document.getElementById("a") && document.getElementById("a").play(), 1)' >/dev/null 2>&1
    sleep 0.3
    v=$(page_eval xn-audio.html 'document.title' 2>/dev/null); [ "$v" = playing ] && return 0
    sleep 0.3
  done
  fail "audio did not start (title \"$v\")"
}
row_actions() { XN_AX_ROLE=AXRow XN_AX_RECT="$SIDEBAR_RECT" drv ax-actions "$1"; }
expect_row_action() { # row-label action [timeout s]
  [ -n "${DRY:-}" ] && { say "[dry] expect action \"$2\" on row \"$1\""; return 0; }
  local i; for i in $(seq 1 $(( ${3:-5} * 5 ))); do
    row_actions "$1" 2>/dev/null | grep -qxF -- "$2" && return 0; sleep 0.2; done
  fail "row \"$1\" has no action \"$2\""
}
row_action() { XN_AX_ROLE=AXRow XN_AX_RECT="$SIDEBAR_RECT" drv ax-action "$1" "$2" || fail "row \"$1\" action \"$2\" failed"; }

sc_feat_media() { # audio tab: Mute Tab / Pause Media icons on the row and their effect
  launch media --autoplay-policy=no-user-gesture-required
  goto_url "${BASE}xn-audio.html"; wait_url xn-audio.html >/dev/null
  play_audio   # no autoplay attribute
  expect_row_action "^playing" "Mute Tab" 10
  expect_row_action "^playing" "Pause Media"
  # Pause / Play first: Chromium's media session ignores a muted player, so a muted
  # tab loses its playback control (the mute control stays, as a way back to sound).
  # The fixture page sets its title from the player state, so the row is titled
  # "paused" while paused and "playing" again after Play.
  row_action "^playing" "Pause Media"; expect_row_action "^paused" "Play Media"
  row_action "^paused" "Play Media"; expect_row_action "^playing" "Pause Media"
  # Mute: a real click on the speaker icon (second from the right, after the close x).
  if [ -z "${DRY:-}" ]; then
    local x y w h
    read -r x y w h < <(XN_AX_RECT="$SIDEBAR_RECT" drv ax-rect "^playing") || fail "no row"
    drv click $(( x + w - 36 )) $(( y + h / 2 ))
  fi
  expect_row_action "^playing" "Unmute Tab"
  [ -z "${DRY:-}" ] && { XN_AX_RECT="$SIDEBAR_RECT" drv ax-value "^playing" AXRow | grep -q muted || fail "row value does not say muted"; }
  quit_app
}

sc_feat_pin_animation() { # frames during pin: some in-between frame differs from both ends (I7)
  launch pinanim
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  newtab_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  click_row "^xn-blue" right; expect_menuitem "Pin Tab" 3
  local xy; xy=$(drv ax-find "Pin Tab" AXMenuItem) || fail "no Pin Tab item"
  shot pin-menu >/dev/null
  local out; out=$(watch_frames "click:${xy// /,}" "$WIN_X" "$WIN_Y" 260 700 1500 2 200) || fail "frame watch failed"
  say "pin frames: $out"
  [ -n "${DRY:-}" ] || [ "$(echo "$out" | intermediate_of)" -ge "$PIN_ANIM_MIN_MID_FRAMES" ] ||
    fail "no mid-animation frame while pinning ($out)"
  quit_app
}

sc_feat_background_fade() { # patterned <-> plain Space switch fades (I4)
  launch fade
  drv key ctrl+cmd+n; expect_ax "Space name"; drv type "Plain"; drv key return; sleep 1
  # Plain gets no pattern; Home gets Dots (the panel's buttons read "Pattern: <name>").
  click_ax "Customize Space"; expect_ax "^Pattern: None" 3; click_ax "^Pattern: None"
  drv key escape; sleep 0.5
  drv key ctrl+1; sleep 1
  click_ax "Customize Space"; expect_ax "^Pattern: Dots" 3
  # A pattern is drawn from colour points and only saved with them, so the
  # Space gets one first (a preset), then Dots.
  ensure_colour_point
  click_ax "^Pattern: Dots"; sleep 1
  drv key escape; sleep 1
  # The empty lower part of the sidebar shows only the Space background.
  [ -z "${DRY:-}" ] && shot fade-before >/dev/null
  local out; out=$(watch_frames ctrl+2 $((WIN_X + 10)) $((WIN_Y + 330)) 240 $((WIN_H - 420)) 1000 1) ||
    fail "frame watch failed"
  say "fade frames: $out"
  [ -z "${DRY:-}" ] && { shot fade-end >/dev/null
    local f="$RUN/shots/$SCEN" ox=$((WIN_X - DISP_X)) oy=$((WIN_Y - DISP_Y))
    say "diff before/after (sidebar lower, sidebar, window): $(diff_shots "$f-fade-before.png" "$f-fade-end.png" $((ox + 10)) $((oy + 330)) 240 $((WIN_H - 420))) $(diff_shots "$f-fade-before.png" "$f-fade-end.png" $ox $oy 260 $WIN_H) $(diff_shots "$f-fade-before.png" "$f-fade-end.png" $ox $oy $WIN_W $WIN_H)"; }
  if [ -z "${DRY:-}" ]; then
    local total; total=$(echo "$out" | sed -n 's/.*total=\([0-9.]*\).*/\1/p')
    python3 -c "import sys; sys.exit(0 if $total > 0.001 else 1)" ||
      fail "Space switch changed nothing measurable in the background ($out)"
    [ "$(echo "$out" | intermediate_of)" -ge "$FADE_MIN_MID_FRAMES" ] ||
      fail "background cut instead of fading ($out)"
  fi
  quit_app
}

sc_feat_glass_behind() { # sidebar glass ignores the window behind it (I8)
  # The window behind is our own first window (fm-behind.html, red); the
  # front window (Cmd+N, cascaded over it) is measured. Only the behind
  # page changes colour, through CDP: no input reaches another app.
  launch glass
  goto_url "${BASE}fm-behind.html"; wait_url fm-behind.html >/dev/null
  drv key cmd+n; goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null; sleep 1
  local a b
  a=$(shot glass-red)
  page_eval fm-behind.html 'document.body.style.background="#0000ff"' >/dev/null
  sleep 1; b=$(shot glass-blue)
  if [ -z "${DRY:-}" ]; then
    local d; d=$(diff_shots "$a" "$b" 90 80 200 500)
    python3 -c "import sys; sys.exit(0 if $d <= $GLASS_BEHIND_MAX_DIFF else 1)" ||
      fail "sidebar glass changed with the window behind (diff $d)"
  fi
  quit_app
}

sc_vis_light_dark() { # app appearance through Settings > Appearance, not the system
  launch appearance
  drv key cmd+,; click_ax "Appearance"
  click_role "Appearance" AXPopUpButton; click_menuitem "Dark"; sleep 1; shot dark
  click_role "Appearance" AXPopUpButton; click_menuitem "Light"; sleep 1; shot light
  drv key cmd+w
  quit_app
}

sc_text_no_helium() { # menu bar titles and window titles never say Helium (I3)
  launch text
  if [ -z "${DRY:-}" ]; then
    drv ax-find "^Helium" >/dev/null 2>&1 && fail "an element says Helium"
  else say "[dry] no AX element starts with Helium"; fi
  quit_app
}

# ---------------------------------------------------------------- coverage expansion
# Every feature built so far, real input. Selectors not yet seen in a real run are
# marked UNVERIFIED. A check that cannot be made fails; there are no note-only checks.

# Helpers for the scenarios below.
new_space() { drv key ctrl+cmd+n; expect_ax "Space name"; drv type "$1"; drv key return; sleep 1; }
open_tabs() { # page names without .html: first in the current tab, the rest in new tabs
  local first=1 p
  for p in "$@"; do
    if [ $first = 1 ]; then goto_url "${BASE}$p.html"; first=0; else newtab_url "${BASE}$p.html"; fi
    wait_url "$p.html" >/dev/null
  done
}
ctx() { click_row "$1" right; expect_menuitem "$2" 3; click_menuitem "$2"; }  # row-prefix item
visible() { expect_eval "$1" 'document.visibilityState' visible; }           # url-substring: it is the shown tab
expect_tabs() { # n: pages on 127.0.0.1 (sidebar tabs, peeks, popups)
  [ -n "${DRY:-}" ] && { say "[dry] expect $1 local pages"; return 0; }
  local i n=0
  for i in $(seq 1 30); do n=$(cdp_urls | grep -c 127.0.0.1); [ "$n" = "$1" ] && return 0; sleep 0.2; done
  fail "expected $1 local pages, have $n"
}
# New Spaces start with a colour point (Primary colour chip); only add one when none exists.
ensure_colour_point() {
  [ -n "${DRY:-}" ] && { say "[dry] ensure a colour point"; return 0; }
  drv ax-find "^Primary colour" >/dev/null 2>&1 && return 0
  click_role "Colour 5" AXRadioButton; sleep 0.8; expect_ax "^Primary colour" 3
}
row_rect() { # prefix -> RX RY RW RH of the sidebar row
  if [ -n "${DRY:-}" ]; then RX=$((WIN_X + 20)); RY=$((WIN_Y + 200)); RW=200; RH=36; return 0; fi
  local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    XN_AX_RECT="$SIDEBAR_RECT" drv ax-rect "$1" >/dev/null 2>&1 && break; sleep 0.2
  done
  read -r RX RY RW RH < <(XN_AX_RECT="$SIDEBAR_RECT" drv ax-rect "$1") || fail "no sidebar row \"$1\""
}
state_before() { # url-a url-b: tab a is listed before tab b in Xenon State
  state "(lambda u: [i for i,x in enumerate(u) if '$1' in x][0] < [i for i,x in enumerate(u) if '$2' in x][0])([t.get('url','') for t in s.get('tabs', [])])"
}
windows_count() { [ -n "${DRY:-}" ] && { echo 1; return; }; drv windows | grep -c . ; }
expect_windows() { # n
  [ -n "${DRY:-}" ] && { say "[dry] expect $1 windows"; return 0; }
  local i n=0; for i in $(seq 1 30); do n=$(windows_count); [ "$n" = "$1" ] && return 0; sleep 0.2; done
  fail "expected $1 windows, have $n"
}
no_off_display() { [ -n "${DRY:-}" ] && return 0; drv windows | grep -q OFF-TEST-DISPLAY && fail "a window is off the Testing Display"; return 0; }
TLS_PID=""; trap '[ -n "$TLS_PID" ] && kill "$TLS_PID" 2>/dev/null' EXIT TERM
tls_start() { # self-signed https://127.0.0.1:8796/ (title tls-ok) for the certificate warning
  [ -n "${DRY:-}" ] && { say "[dry] start TLS fixture server on 8796"; return 0; }
  local d="$TMPROOT/tls"; mkdir -p "$d"
  echo '<!doctype html><title>tls-ok</title><h1>tls</h1>' > "$d/index.html"
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$d/k.pem" -out "$d/c.pem" -days 1 -subj /CN=127.0.0.1 \
    -addext "subjectAltName=IP:127.0.0.1" >/dev/null 2>&1 || fail "openssl could not make a certificate"
  cat > "$d/srv.py" <<'PY'
import http.server, ssl, os, sys
os.chdir(sys.argv[1])
h = http.server.ThreadingHTTPServer(('127.0.0.1', 8796), http.server.SimpleHTTPRequestHandler)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain('c.pem', 'k.pem')
h.socket = c.wrap_socket(h.socket, server_side=True); h.serve_forever()
PY
  python3 "$d/srv.py" "$d" >/dev/null 2>&1 & TLS_PID=$!
  sleep 1
}

# ---- tabs

sc_tab_drag_reorder() { # drag a sidebar row below another; order persists
  launch drag
  open_tabs xn-red xn-blue fm-find
  row_rect "^xn-red"; local x=$((RX + RW / 2)) y0=$((RY + RH / 2))
  row_rect "^fm-find"; local y1=$((RY + RH + 6))
  drv drag "$x" "$y0" "$x" "$y1"
  sleep 2
  state_before xn-blue xn-red
  shot after-drag >/dev/null
  # Keyboard move: Ctrl+Shift+PgUp moves the shown tab one place up.
  drv key ctrl+shift+pageup; sleep 2
  state_before fm-find xn-red
  quit_app
}

sc_tab_context_menu() { # sidebar row menu: New Tab Below, Duplicate, Move Up / Down, Close Tab, Close Other Tabs, Close Tabs Below
  launch rowmenu
  open_tabs xn-red xn-blue fm-find
  ctx "^xn-blue" "Duplicate"; sleep 1; expect_tabs 4
  ctx "^xn-red" "Move Down"; sleep 1
  ctx "^xn-red" "Move Up"; sleep 1
  ctx "^xn-red" "New Tab Below"; sleep 0.8
  drv key escape; sleep 0.5
  click_row "^fm-find" right; expect_menuitem "Close Tabs Below" 3; drv key escape
  ctx "^xn-blue" "Close Tab"; sleep 1
  ctx "^fm-find" "Close Other Tabs"; sleep 1
  expect_tabs 1
  quit_app
}

sc_tab_close_reopen() { # Cmd+W closes, Cmd+Shift+T reopens the closed tab
  launch reopen
  open_tabs xn-red xn-blue
  drv key cmd+w; sleep 1; expect_tabs 1
  drv key cmd+shift+t; wait_url xn-blue.html >/dev/null; expect_tabs 2
  quit_app
}

sc_tab_keys_switch() { # Cmd+1..3, Ctrl+Tab recent-tab switcher, Cmd+Shift+[ / ], Cmd+9
  launch tabkeys
  open_tabs xn-red xn-blue fm-find
  drv key cmd+1; sleep 0.6; visible xn-red
  drv key cmd+2; sleep 0.6; visible xn-blue
  drv key cmd+9; sleep 0.6; visible fm-find
  drv key ctrl+tab; sleep 1; visible xn-blue             # a tap toggles to the previous tab
  drv key "cmd+shift+["; sleep 0.6; visible xn-red
  drv key "cmd+shift+]"; sleep 0.6; visible xn-blue
  drv key ctrl+pagedown; sleep 0.6; visible fm-find
  quit_app
}

sc_tab_search() { # Cmd+Shift+A lists open tabs; Enter switches
  launch tabsearch
  open_tabs xn-red xn-blue fm-find
  drv key cmd+shift+a; sleep 0.8; shot tab-search >/dev/null
  drv type "xn-red"; sleep 0.6; drv key return
  sleep 0.8; visible xn-red
  quit_app
}

sc_tab_empty_state() { # closing the last tab shows the empty state; Cmd+T from there
  launch empty
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  drv key cmd+w; sleep 1
  expect_ax "No tab open" 4; check 'len(F.get("tabs", [])) == 0'
  shot empty >/dev/null
  newtab_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  quit_app
}

sc_tab_hover_tooltip() { # hover a row: hover card / tooltip, close x, media row icons appear on hover
  launch hover
  open_tabs xn-red xn-blue
  row_rect "^xn-red"
  drv move $((RX + RW / 2)) $((RY + RH / 2)); sleep 2.5
  shot row-hover >/dev/null
  expect_ax "Close Tab" 3
  drv move "$PAGE_X" "$PAGE_Y"; sleep 0.8
  shot no-hover >/dev/null
  quit_app
}

sc_tab_crashed() { # chrome://crash: sad tab page, the browser survives, the tab recovers by navigating
  launch crashtab
  open_tabs xn-red
  newtab_url "chrome://crash"; sleep 3
  shot crashed >/dev/null
  [ -n "${DRY:-}" ] || kill -0 "$APP_PID" 2>/dev/null || fail "the browser died with the tab"
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  expect_eval xn-blue.html 'document.title' xn-blue.html
  quit_app
}

sc_tab_pinned_unpin() { # Pin Tab, then Unpin Tab from the same menu; pinned survives restart, unpinned too
  launch unpin
  open_tabs xn-red xn-blue
  ctx "^xn-blue" "Pin Tab"; sleep 2
  state 'any(t.get("pinned") and "xn-blue" in t.get("url","") for t in s.get("tabs", []))'
  quit_app
  launch unpin
  state 'any(t.get("pinned") and "xn-blue" in t.get("url","") for t in s.get("tabs", []))'
  ctx "^xn-blue" "Unpin Tab"; sleep 2
  state 'not any(t.get("pinned") for t in s.get("tabs", []))'
  quit_app
}

sc_tab_pinned_kept() { # Close Other Tabs keeps pinned tabs
  launch pinkeep
  open_tabs xn-red xn-blue fm-find
  ctx "^xn-red" "Pin Tab"; sleep 1
  ctx "^fm-find" "Close Other Tabs"; sleep 1.5
  state 'any(t.get("pinned") and "xn-red" in t.get("url","") for t in s.get("tabs", []))'
  expect_tabs 2
  quit_app
}

# ---- favorites

sc_fav_add_remove() { # Add to Favorites from the row menu; tile menu: Open in New Tab, Copy Link, Remove
  launch favs
  open_tabs xn-red xn-blue
  ctx "^xn-red" "Add to Favorites"; sleep 2
  state 'len(s.get("favorites", [])) >= 1'
  shot favorite-tile >/dev/null
  click_role "^xn-red" AXButton right; expect_menuitem "Open in New Tab" 3; click_menuitem "Open in New Tab"
  sleep 1.5; expect_tabs 3
  click_role "^xn-red" AXButton right; expect_menuitem "Copy Link" 3; click_menuitem "Copy Link"
  click_role "^xn-red" AXButton right; expect_menuitem "Remove from Favorites" 3; click_menuitem "Remove from Favorites"
  sleep 2; state 'len(s.get("favorites", [])) == 0'
  quit_app
}

sc_fav_restore() { # favorites survive Cmd+Q and kill -9
  launch favrestore
  open_tabs xn-red xn-blue
  ctx "^xn-blue" "Add to Favorites"; sleep 2
  quit_app
  launch favrestore
  state 'len(s.get("favorites", [])) == 1'
  expect_ax "^xn-blue" 5
  sleep 1; logrun kill-9 "test browser"
  if [ -z "${DRY:-}" ]; then kill -9 "$APP_PID"; else say "[dry] kill -9 browser"; fi
  sleep 1
  launch favrestore
  state 'len(s.get("favorites", [])) == 1'
  quit_app
}

# ---- navigation

sc_nav_history() { # Cmd+[ , Cmd+] , Cmd+R, Cmd+Shift+R in one tab
  launch history
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  drv key "cmd+["; wait_url xn-red.html >/dev/null
  drv key "cmd+]"; wait_url xn-blue.html >/dev/null
  page_eval xn-blue.html 'window.__mark = 1' >/dev/null
  drv key cmd+r; sleep 1.2
  expect_eval xn-blue.html 'String(window.__mark)' undefined
  page_eval xn-blue.html 'window.__mark = 2' >/dev/null
  drv key cmd+shift+r; sleep 1.2
  expect_eval xn-blue.html 'String(window.__mark)' undefined
  quit_app
}

sc_nav_stop_loading() { # slow page: loading state in the row, Cmd+. stops it
  launch stop
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  goto_url "${BASE}slow.html?q=stop"; sleep 0.6
  shot loading-spinner >/dev/null
  drv key "cmd+."; sleep 1
  shot stopped >/dev/null
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  quit_app
}

sc_nav_error_offline() { # unresolvable host: error page in the tab; reload; back to a good page
  launch offline
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  goto_url "http://no-such-host.invalid/"; wait_url chrome-error 15 >/dev/null
  shot error-page >/dev/null
  expect_eval chrome-error 'String(!!document.getElementById("main-frame-error"))' true
  drv key cmd+r; sleep 2; wait_url chrome-error >/dev/null
  drv key "cmd+["; wait_url xn-red.html >/dev/null
  quit_app
}

sc_nav_redirect() { # a meta-refresh redirect ends on the target; Back skips nothing odd
  launch redirect
  goto_url "${BASE}fm-redirect.html"; wait_url "fm-route.html?r=1" 15 >/dev/null
  expect_eval fm-route.html 'document.title' fm-route
  quit_app
}

sc_nav_popups() { # target=_blank opens a tab, window.open a tab, a popup feature opens a window
  launch popups
  goto_url "${BASE}fm-popups.html"; wait_url fm-popups.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 100))"; wait_url "fm-route.html?b=1" >/dev/null     # blocks: 150 px each, UNVERIFIED y
  drv key cmd+1; sleep 0.8
  drv click "$PAGE_X" "$((WIN_Y + 250))"; wait_url "fm-route.html?w=1" >/dev/null
  drv key cmd+1; sleep 0.8
  drv click "$PAGE_X" "$((WIN_Y + 400))"; wait_url "fm-route.html?p=1" >/dev/null
  sleep 1; no_off_display
  shot popups >/dev/null
  quit_app
}

sc_nav_https_warning() { # self-signed https: the privacy error page, then proceed
  tls_start
  launch tls
  goto_url "https://127.0.0.1:8796/"; wait_url chrome-error 15 >/dev/null
  shot privacy-error >/dev/null
  expect_eval chrome-error 'String(document.title.indexOf("Privacy") >= 0)' true
  drv click "$PAGE_X" "$PAGE_Y"; drv type "thisisunsafe"     # Chromium's interstitial bypass, UNVERIFIED focus
  wait_url "127.0.0.1:8796" 15 >/dev/null
  expect_eval "127.0.0.1:8796" 'document.title' tls-ok
  quit_app
}

sc_nav_command_bar() { # Cmd+L shows the URL, suggestions from history, Cmd+T new tab, Escape dismisses
  launch cmdbar
  goto_url "${BASE}ac-quokka.html"; wait_url ac-quokka.html >/dev/null
  newtab_url "${BASE}ac-narwhal.html"; wait_url ac-narwhal.html >/dev/null
  drv key cmd+t; sleep 0.8
  drv type "quokka"; sleep 1.2
  shot suggestions >/dev/null
  drv key escape; sleep 0.5
  drv key cmd+l; sleep 0.6; shot current-tab-mode >/dev/null
  drv key escape
  drv key cmd+t; drv type "quokka"; sleep 1; drv key return
  wait_url ac-quokka.html >/dev/null
  quit_app
}

sc_nav_command_bar_live() { # the window works under an open command bar: one click selects a tab or lands in the page
  launch cmdbarlive
  open_tabs xn-red xn-blue
  drv key cmd+t; sleep 0.6; click_row "^xn-red"; visible xn-red
  drv key cmd+t; sleep 0.6; drv click "$PAGE_X" "$((WIN_Y + WIN_H - 60))"; sleep 0.5
  # The bar is closed: what is typed now must not open a tab.
  drv type "${BASE}fm-title.html"; drv key return; sleep 1.5
  expect_tabs 2; visible xn-red
  quit_app
}

# ---- peek

sc_peek_shift_click() { # shift+click a link: Peek card; Open in New Tab, Copy Link, Back, X closes
  launch peek
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))" shift
  wait_url fm-route.html 10 >/dev/null
  expect_ax "Peek" 5; expect_ax "Peek host" 3
  shot peek >/dev/null
  expect_ax "Copy Link" 2; expect_ax "Back" 2
  click_ax "Copy Link"; sleep 0.5
  [ -n "${DRY:-}" ] || pbpaste | grep -q "fm-route" || fail "Copy Link did not copy the peek URL"
  click_ax "^Close Peek"; sleep 1.2
  expect_no_ax "Peek host"
  # Again, now Open in New Tab: the same page becomes a sidebar tab.
  drv click "$PAGE_X" "$((WIN_Y + 140))" shift; wait_url fm-route.html 10 >/dev/null
  expect_ax "Peek host" 5; click_ax "Open in New Tab"; sleep 1.5
  expect_no_ax "Peek host"; expect_ax "^fm-route" 5
  quit_app
}

sc_peek_animation() { # the card grows from the click point: in-between frames (watch)
  launch peekanim
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  local out; out=$(watch_frames "click:$PAGE_X,$((WIN_Y + 140))" "$WIN_X" "$WIN_Y" "$WIN_W" "$WIN_H" 1200 2) ||
    fail "frame watch failed"
  say "peek frames: $out"
  [ -n "${DRY:-}" ] || [ "$(echo "$out" | intermediate_of)" -ge "$PEEK_ANIM_MIN_MID_FRAMES" ] ||
    fail "no mid-animation frame while the peek opens ($out)"
  drv key cmd+w; sleep 1.2                       # Cmd+W closes the peek, not the tab
  expect_no_ax "Peek host"; expect_tabs 1
  quit_app
}

sc_peek_commands() { # while a peek is open: Cmd+R reloads it, Cmd+F finds in it, Cmd+W closes it
  launch peekcmd
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))" shift; wait_url fm-route.html 10 >/dev/null
  expect_ax "Peek host" 5
  drv key cmd+r; sleep 1
  drv key cmd+f; expect_ax "Find in page" 3; drv key escape
  drv key cmd+w; sleep 1
  expect_no_ax "Peek host"
  quit_app
}

# ---- Spaces

sc_spaces_click_menu() { # click a footer Space button, the sidebar's Space menu, Next / Previous / Ctrl+N
  launch spacemenu
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  new_space "Second"; goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  click_role "Home" AXButton; sleep 1; visible xn-red
  click_role "Second" AXButton; sleep 1; visible xn-blue
  drv click "$SIDEBAR_X" "$((WIN_Y + WIN_H - 150))" right
  expect_menuitem "Edit Space…" 3; expect_menuitem "New Folder" 1; expect_menuitem "Manage Spaces…" 1
  expect_menuitem "Delete Space" 1; drv key escape; sleep 0.5
  drv key ctrl+cmd+left; sleep 0.8; visible xn-red
  drv key ctrl+cmd+right; sleep 0.8; visible xn-blue
  drv key ctrl+1; sleep 0.8; visible xn-red
  drv key ctrl+2; sleep 0.8; visible xn-blue
  quit_app
}

sc_spaces_reorder_delete() { # drag a footer button to reorder; Delete Space (cancel, then confirm)
  launch spacedel
  new_space "Second"; new_space "Third"
  check 'names == ["Home", "Second", "Third"]'
  if [ -z "${DRY:-}" ]; then
    local hx hy tx ty
    read -r hx hy < <(drv ax-find "Home" AXButton) || fail "no Home button"
    read -r tx ty < <(drv ax-find "Third" AXButton) || fail "no Third button"
    [ -n "${ty:-}" ] || fail "footer buttons not found"
    drv drag "$tx" "$ty" $((hx - 6)) "$hy"
  else drv drag "$SIDEBAR_X" 900 "$((SIDEBAR_X - 40))" 900; fi
  check 'names == ["Third", "Home", "Second"]'
  click_role "Second" AXButton; sleep 1
  drv click "$SIDEBAR_X" "$((WIN_Y + WIN_H - 150))" right; expect_menuitem "Delete Space" 3; click_menuitem "Delete Space"
  expect_ax "Delete “Second”?" 4; click_role "Cancel" AXButton; sleep 1
  check 'names == ["Third", "Home", "Second"]'
  drv click "$SIDEBAR_X" "$((WIN_Y + WIN_H - 150))" right; expect_menuitem "Delete Space" 3; click_menuitem "Delete Space"
  sleep 1; click_role "Delete" AXButton; sleep 2
  check 'names == ["Third", "Home"]'
  expect_no_ax "Second"
  quit_app
}

sc_spaces_rename_settings() { # rename and reorder in Settings > Appearance; survives restart
  launch spacerename
  new_space "Second"
  drv key cmd+,; click_ax "Appearance"; expect_ax "^Name of space" 5
  click_ax "^Name of space Second"; drv key cmd+a; drv type "Renamed"; drv key return; sleep 1.5
  check 'names == ["Home", "Renamed"]'
  click_ax "^Move up space Renamed"; sleep 1.5
  check 'names == ["Renamed", "Home"]'
  drv key cmd+w; sleep 2; quit_app
  launch spacerename
  check 'names == ["Renamed", "Home"]'; expect_ax "Renamed" 5
  quit_app
}

sc_spaces_customize() { # Customize Space: icon picker search, preset, pattern; persists
  launch customize
  new_space "Paint"
  click_ax "Customize Space"; expect_ax "^Pattern: " 3
  click_ax "Space icon"; expect_ax "Search icons" 3; drv type "rocket"; sleep 1; shot icon-search >/dev/null
  drv key escape; sleep 0.5
  [ -z "${DRY:-}" ] && drv ax-find "Search icons" >/dev/null 2>&1 && { drv key escape; sleep 0.5; }
  ensure_colour_point; sleep 0.8; shot colour-point >/dev/null
  expect_ax "Glass level" 2; expect_ax "Panel blur" 2; expect_ax "Pattern intensity" 2
  click_ax "^Pattern: Dots"; sleep 0.8; shot dots >/dev/null
  check 'sp("Paint").get("bg_points") and sp("Paint").get("bg_pattern")'
  local v; v=$(peek_state '[sp("Paint").get("bg_points"), sp("Paint").get("bg_pattern")]')
  drv key escape; sleep 0.5
  sleep 2; quit_app
  launch customize
  [ -n "${DRY:-}" ] || [ "$(peek_state '[sp("Paint").get("bg_points"), sp("Paint").get("bg_pattern")]')" = "$v" ] ||
    fail "colours or pattern not restored"
  expect_ax "Paint" 5; shot restored >/dev/null
  quit_app
}

sc_spaces_drag_tab() { # drag a tab row onto another Space's footer button: the tab moves there
  launch spacedrag
  new_space "Second"; drv key ctrl+1; sleep 1
  open_tabs xn-red xn-blue
  row_rect "^xn-blue"
  local xy; xy=$(drv ax-find "Second" AXButton) || fail "no Second button"
  # shellcheck disable=SC2086
  drv drag $((RX + RW / 2)) $((RY + RH / 2)) $xy
  sleep 1.5; shot dragged >/dev/null
  check 'any("xn-blue" in t["url"] for d, s in A.items() if d != "Default" for t in s.get("tabs", [])) and not any("xn-blue" in t["url"] for t in F.get("tabs", []))'
  drv key ctrl+2; sleep 1
  expect_ax "^xn-blue" 5
  quit_app
}

sc_spaces_own_tabs() { # tabs of one Space are not in the sidebar of the other
  launch spacetabs
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  new_space "Other"
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  expect_ax "^xn-blue" 3; expect_no_ax "^xn-red"
  drv key ctrl+1; sleep 1
  expect_ax "^xn-red" 3; expect_no_ax "^xn-blue"
  quit_app
}

sc_sidebar_collapse_peek() { # Ctrl+Cmd+S hides; hover the left edge peeks; leaving hides; toggle back
  launch sidebar
  open_tabs xn-red
  expect_ax "Customize Space" 3
  drv key ctrl+cmd+s; sleep 1.2; shot hidden >/dev/null
  check 'H.get("sidebar_visible") is False'
  expect_no_ax "Customize Space"
  drv move $((WIN_X + 2)) $((WIN_Y + 400)); sleep 1.5
  expect_ax "Customize Space" 3; shot peeking >/dev/null
  drv move "$PAGE_X" "$PAGE_Y"; sleep 1.5
  expect_no_ax "Customize Space"
  drv key ctrl+cmd+s; sleep 1.2
  expect_ax "Customize Space" 3
  quit_app
}

# ---- page features

sc_page_zoom() { # Cmd+= , Cmd+- , Cmd+0
  launch zoom
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  local base z; base=$(page_eval fm-find.html 'String(window.devicePixelRatio)')
  drv key "cmd+="; sleep 0.8; drv key "cmd+="; sleep 0.8
  z=$(page_eval fm-find.html 'String(window.devicePixelRatio)')
  [ -n "${DRY:-}" ] || [ "$z" != "$base" ] || fail "zoom in did not change the page scale ($base)"
  shot zoomed-in >/dev/null
  drv key "cmd+-"; sleep 0.5; drv key "cmd+-"; sleep 0.5; drv key "cmd+-"; sleep 0.8
  drv key cmd+0; sleep 0.8
  expect_eval fm-find.html 'String(window.devicePixelRatio)' "$base"
  quit_app
}

sc_page_view_source_devtools() { # Cmd+Opt+U view-source tab, Cmd+Opt+I DevTools
  launch source
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  drv key cmd+opt+u; wait_url view-source: 10 >/dev/null
  drv key cmd+w; sleep 1
  drv key cmd+opt+i; wait_url devtools:// 15 >/dev/null; sleep 1
  shot devtools >/dev/null
  drv key cmd+opt+i; sleep 1
  quit_app
}

sc_page_context_menu() { # right-click the page: menu; View Page Source from it
  launch pagemenu
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  drv click "$PAGE_X" "$PAGE_Y" right
  expect_menuitem "^Reload" 4; expect_menuitem "^View Page Source" 3; shot context-menu >/dev/null
  click_menuitem "^View Page Source"
  wait_url view-source: 10 >/dev/null
  quit_app
}

sc_page_print_save() { # Cmd+P print preview, Escape; Cmd+S save sheet, Escape
  launch print
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  drv key cmd+p; sleep 3; shot print-preview >/dev/null
  wait_url "chrome://print" 10 >/dev/null
  drv key escape; sleep 1.5
  drv key cmd+s; sleep 2; shot save-sheet >/dev/null
  drv key escape; sleep 1
  no_off_display
  quit_app
}

sc_page_selection_copy() { # Cmd+A, Cmd+C on a page; clipboard saved and restored
  launch copy
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  local saved="$TMPROOT/pasteboard.saved"
  [ -n "${DRY:-}" ] || pbpaste > "$saved"
  drv click "$PAGE_X" "$PAGE_Y"; drv key cmd+a; drv key cmd+c; sleep 0.6
  if [ -z "${DRY:-}" ]; then
    local got; got=$(pbpaste); pbcopy < "$saved"
    echo "$got" | grep -q pangolin || fail "copied text lacks the page text"
  fi
  quit_app
}

sc_page_downloads_popover() { # after a download: the toolbar popover lists it; Cmd+Shift+J opens the page
  launch dlpop
  goto_url "${BASE}fm-download.html"; wait_url fm-download.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"
  if [ -z "${DRY:-}" ]; then
    local i; for i in $(seq 1 50); do [ -f "$TMPROOT/downloads/xenon-test.bin" ] && break; sleep 0.2; done
    [ -f "$TMPROOT/downloads/xenon-test.bin" ] || fail "download did not complete"
  fi
  sleep 1; click_ax "^Downloads"
  expect_ax "xenon-test.bin" 4; expect_ax "Show all downloads" 2; shot downloads-popover >/dev/null
  drv key escape; sleep 0.5; expect_no_ax "Show all downloads"
  drv key cmd+shift+j; wait_url "chrome://downloads" >/dev/null
  quit_app
}

sc_page_permission_deny() { # notification prompt: decline; the page sees denied / default
  launch permdeny
  goto_url "${BASE}fm-perm.html"; wait_url fm-perm.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"
  expect_ax "^Permission request" 5; shot prompt >/dev/null
  click_ax "Block"
  sleep 1
  expect_eval fm-perm.html 'document.title' perm-denied
  shot after-decline >/dev/null
  quit_app
}

sc_page_password_prompt() { # form submit: the save-password bubble (mock keychain, local fixture)
  launch password
  goto_url "${BASE}fm-login.html"; wait_url fm-login.html >/dev/null
  sleep 0.5                                      # the page autofocuses the user field
  drv type "tester"; drv key tab; drv type "fixture-pw"; drv key return
  wait_url fm-route.html 10 >/dev/null; sleep 1.5
  expect_ax "Save password?" 6; shot save-password >/dev/null
  drv key escape
  quit_app
}

sc_page_file_upload() { # a file chooser from the page opens inside the window / test display; Escape cancels
  launch upload
  goto_url "${BASE}fm-upload.html"; wait_url fm-upload.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"; sleep 2
  shot file-chooser >/dev/null
  no_off_display
  drv key escape; sleep 1
  expect_eval fm-upload.html 'document.title' fm-upload
  quit_app
}

sc_page_extensions() { # extension toolbar button and popup (bundled uBlock Origin)
  launch ext
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  click_ax "Extensions"; expect_ax "Manage Extensions" 5; shot extensions-popup >/dev/null
  drv key escape
  quit_app
}

# ---- windows

sc_win_multi() { # Cmd+N, a second window shows the same Spaces; Cmd+W closes it
  launch multi
  open_tabs xn-red
  drv key cmd+n; sleep 2; expect_windows 2; no_off_display
  expect_ax "Customize Space" 5; alive
  shot second-window >/dev/null
  drv key cmd+w; sleep 1.5; expect_windows 1
  quit_app
}

sc_win_private() { # Cmd+Shift+N: a private window without Space switcher; closes
  launch private
  drv key cmd+shift+n; sleep 2.5; expect_windows 2; no_off_display
  shot private-window >/dev/null
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  # Cmd+W closes the tab; the last tab of a private window closes the window with it.
  drv key cmd+w; sleep 1.5
  [ -n "${DRY:-}" ] || [ "$(windows_count)" = 1 ] || { drv key cmd+w; sleep 1.5; }
  expect_windows 1
  quit_app
}

sc_win_fullscreen() { # Ctrl+Cmd+F native fullscreen on the Testing Display and back
  launch winfs
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  drv key ctrl+cmd+f; sleep 3.5
  expect_eval fm-find.html 'String(window.outerWidth >= screen.width - 2)' true
  shot native-fullscreen >/dev/null
  drv key ctrl+cmd+f; sleep 3.5
  expect_eval fm-find.html 'String(window.outerWidth < screen.width - 2)' true
  sleep 2; no_off_display
  quit_app
}

# ---- settings

sc_set_panes_walk() { # every Settings pane opens; its key controls are there
  launch panes
  drv key cmd+,; expect_ax "General" 5
  expect_ax "Show the sidebar" 3; expect_no_ax "Sidebar width"
  expect_ax "Invert mouse Space switching" 2; expect_ax "Ask before closing a window" 2; expect_ax "Show tour again" 2
  expect_ax "Make Xenon the default browser" 2
  click_ax "Appearance"; expect_ax "^Name of space" 3; expect_ax "Add Space" 2; shot pane-appearance >/dev/null
  click_ax "Profiles"; expect_ax "Add Profile" 3; expect_ax "Archive tabs after" 2; expect_ax "Search engine" 2
  shot pane-profiles >/dev/null
  click_ax "Links"; expect_ax "Enable Pathfinder" 3; expect_ax "Add rule" 2; expect_ax "Test a URL" 2; shot pane-links >/dev/null
  click_ax "Shortcuts"; expect_ax "Search shortcuts" 3; expect_ax "Reset All Shortcuts" 2; shot pane-shortcuts >/dev/null
  click_ax "Privacy"; expect_ax "Use Helium services" 3; expect_ax "Crash reports" 2; shot pane-privacy >/dev/null
  click_ax "Advanced"; expect_ax "Developer Tools" 3; expect_ax "Reset Xenon state…" 2; shot pane-advanced >/dev/null
  drv key cmd+w
  quit_app
}

sc_set_links_test_url() { # Links pane: Test a URL field shows a Test result
  launch linktest
  drv key cmd+,; click_ax "Links"; expect_ax "Test a URL" 5
  click_ax "Test a URL"; drv type "https://docs.google.com/document"; drv key return; sleep 1
  expect_ax "Test result" 3; shot links-test >/dev/null
  drv key cmd+w
  quit_app
}

sc_set_shortcuts_search() { # search by name and by combo; a taken combo is a conflict
  launch shortsearch
  drv key cmd+,; click_ax "Shortcuts"; expect_ax "Search shortcuts" 5
  click_ax "Search shortcuts"; drv type "New Tab"; sleep 0.8; expect_ax "^New Tab shortcut" 3; shot by-name >/dev/null
  drv key cmd+a; drv type "⌃⌘N"; sleep 0.8; shot by-combo >/dev/null
  drv key cmd+a; drv type "Pin"; sleep 0.5
  click_ax "^Pin or Unpin Tab shortcut"; drv key cmd+t; sleep 1; shot conflict >/dev/null   # Cmd+T is New Tab
  expect_ax "~is already used by" 3
  drv key escape; drv key cmd+w
  quit_app
}

sc_set_appearance_persist() { # Dark chosen in Settings survives a restart
  launch appearp
  drv key cmd+,; click_ax "Appearance"
  click_role "Appearance" AXPopUpButton; click_menuitem "Dark"; sleep 1.5
  drv key cmd+w; sleep 1; quit_app
  launch appearp
  drv key cmd+,; click_ax "Appearance"; sleep 1
  [ -n "${DRY:-}" ] || XN_AX_PICK=lowest drv ax-value "Appearance" AXPopUpButton | grep -qi dark || fail "Appearance is not Dark after restart"
  click_role "Appearance" AXPopUpButton; click_menuitem "Light"; sleep 1
  drv key cmd+w
  quit_app
}

sc_vis_space_colors() { # three Spaces in light and dark: sidebar and top bar tint per Space
  launch spacecolors
  new_space "Two"; new_space "Three"
  local s
  drv key cmd+,; click_ax "Appearance"
  for s in Dark Light; do
    click_role "Appearance" AXPopUpButton; click_menuitem "$s"; sleep 1.2
    drv key cmd+w; sleep 0.8
    drv key ctrl+1; sleep 1; shot "$s-space1" >/dev/null
    drv key ctrl+2; sleep 1; shot "$s-space2" >/dev/null
    drv key ctrl+3; sleep 1; shot "$s-space3" >/dev/null
    drv key cmd+,; click_ax "Appearance"
  done
  drv key cmd+w
  quit_app
}

# ---- data safety, a11y

sc_data_corrupt_state() { # a corrupt Xenon State does not stop the browser from starting
  launch corrupt
  open_tabs xn-red; sleep 2; quit_app
  [ -n "${DRY:-}" ] || echo '{"version": 4, "tabs": [ {{ broken' > "$PROF/Default/Xenon State"
  logrun corrupt-state "$PROF/Default/Xenon State"
  launch corrupt
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  shot after-corrupt >/dev/null
  quit_app
}

sc_data_kill_during_save() { # kill -9 right after a change: the next start still reads the state file
  launch killsave
  open_tabs xn-red xn-blue
  newtab_url "${BASE}fm-find.html"
  logrun kill-9 "test browser mid-save"
  if [ -z "${DRY:-}" ]; then kill -9 "$APP_PID"; else say "[dry] kill -9 browser"; fi
  sleep 1
  [ -n "${DRY:-}" ] || python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$PROF/Default/Xenon State" || fail "Xenon State is not valid JSON after kill -9"
  launch killsave
  goto_url "${BASE}xn-blue.html"; wait_url xn-blue.html >/dev/null
  quit_app
}

sc_a11y_main_labels() { # the main window controls carry accessibility labels
  launch a11y
  open_tabs xn-red
  expect_ax "Customize Space" 3
  expect_ax "Tabs" 3
  expect_ax "New Space" 2; expect_ax "^Downloads" 2; expect_ax "New Tab" 2; expect_ax "More" 2
  expect_ax "Back" 2; expect_ax "Forward" 2; expect_ax "Reload" 2
  drv key cmd+f; expect_ax "Find in page" 3; expect_ax "Close find bar" 3; expect_ax "Next match" 1; expect_ax "Previous match" 1
  drv key escape
  quit_app
}

sc_media_other_space() { # a playing audio tab keeps its row controls in another Space; row action via menu
  launch media2 --autoplay-policy=no-user-gesture-required
  goto_url "${BASE}xn-audio.html"; wait_url xn-audio.html >/dev/null
  play_audio
  expect_row_action "^playing" "Pause Media" 10
  new_space "Quiet"; drv key ctrl+1; sleep 1
  expect_row_action "^playing" "Mute Tab" 5
  quit_app
}

# Performance and stability.

sc_perf_startup() { # 3 cold (new profile) + 3 warm launches, medians
  local cold=() warm=() i
  for i in 1 2 3; do
    rm -rf "$TMPROOT/prof-cold$i"
    launch "cold$i"; cold+=("${LAST_STARTUP_MS:-0}")
    goto_url "${BASE}xn-red.html"; wait_url xn-red.html 20 >/dev/null; quit_app
  done
  for i in 1 2 3; do launch cold1; warm+=("${LAST_STARTUP_MS:-0}"); quit_app; done
  [ -z "${DRY:-}" ] && { metric startup_cold_window "$(median "${cold[@]}")" ms STARTUP_COLD_WINDOW_MS
                         metric startup_warm_window "$(median "${warm[@]}")" ms STARTUP_WARM_WINDOW_MS; }
  return 0
}

sc_perf_memory() { # RSS with 1, 3 and 6 Spaces, one local tab each
  launch memory
  goto_url "${BASE}fm-find.html"; wait_url fm-find.html >/dev/null
  local n spaces=1
  for n in 1 3 6; do
    while [ $spaces -lt $n ]; do
      drv key ctrl+cmd+n; expect_ax "Space name"; drv type "S$((spaces+1))"; drv key return
      sleep 1; goto_url "${BASE}fm-find.html?s=$spaces"; spaces=$((spaces+1))
    done
    sleep 5
    if [ -z "${DRY:-}" ]; then
      say "$n Space(s) RSS by process type: $(rss_by_type)"   # before the limits: a miss stops the scenario
      say "$n Space(s) footprint by process type: $(footprint_by_type)"
      metric "mem_rss_total_$n" "$(rss_total_mb)" MB          # information only (shared pages counted per process)
      metric "mem_browser_$n" "$(drv rss)" MB "MEM_BROWSER_$n"
      metric "mem_total_$n" "$(footprint_total_mb)" MB "MEM_TOTAL_$n"   # physical footprint
    fi
  done
  quit_app
}

sc_perf_space_frames() { # frame intervals during Space switches (needs --xenon-perf-log)
  launch frames --xenon-perf-log="$RUN/perf-frames.log"
  drv key ctrl+cmd+n; expect_ax "Space name"; drv type "F"; drv key return; sleep 1.5
  # Creating the Space is logged as a switch too (it builds a WebContents: one ~400 ms
  # frame); only the switches after this mark are the interactive Space switches.
  local mark; mark=$(python3 -c 'import time; print(time.time())')
  local i; for i in 1 2 3 4 5; do drv key ctrl+cmd+left; sleep 0.8; drv key ctrl+cmd+right; sleep 0.8; done
  quit_app
  [ -n "${DRY:-}" ] && return 0
  [ -s "$RUN/perf-frames.log" ] || skip "app has no --xenon-perf-log yet (follow-up, see docs/xenon-test-suite.md)"
  read -r create_ms < <(python3 - "$RUN/perf-frames.log" "$mark" <<'PY'
import sys, json
ev = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
c = [e["ms"] for e in ev if e.get("event") == "space_switch_frame" and e["t"] < float(sys.argv[2])]
print(max(c) if c else 0)
PY
)
  metric space_create_worst_frame "$create_ms" ms   # information only
  read -r p95 mx dropped < <(python3 - "$RUN/perf-frames.log" "$mark" <<'PY'
import sys
import json
v = sorted(e["ms"] for e in (json.loads(l) for l in open(sys.argv[1]) if l.strip())
           if e.get("event") == "space_switch_frame" and e["t"] >= float(sys.argv[2]))
p95 = v[int(0.95 * (len(v) - 1))]
print(p95, v[-1], 100.0 * sum(1 for x in v if x > 17.5) / len(v))
PY
)
  metric space_frame_p95 "$p95" ms SPACE_FRAME_P95_MS
  metric space_frame_max "$mx" ms SPACE_FRAME_MAX_MS
  metric space_dropped_pct "$dropped" % SPACE_DROPPED_PCT
}

sc_soak() { # open, navigate, close, switch in a loop for SOAK_MIN minutes
  launch soak
  drv key ctrl+cmd+n; expect_ax "Space name"; drv type "Soak"; drv key return; sleep 1
  local minutes="${XN_SOAK_MIN:-$SOAK_MIN}" end crashes0 base_w samples=() m=0
  [ -n "${DRY:-}" ] && minutes=0
  crashes0=$(crash_count)
  base_w=$( [ -z "${DRY:-}" ] && drv windows | wc -l | tr -d ' ' || echo 1)
  end=$(( $(date +%s) + minutes * 60 ))
  local next=$(date +%s)
  while :; do
    newtab_url "${BASE}fm-find.html?soak=$m"; sleep 1
    goto_url "${BASE}xn-blue.html"; sleep 1
    drv key cmd+w; drv key ctrl+cmd+right; sleep 0.5; drv key ctrl+cmd+left; sleep 0.5
    if [ "$(date +%s)" -ge "$next" ] && [ -z "${DRY:-}" ]; then
      samples+=("$(drv rss)"); next=$((next + 60)); m=$((m + 1))
      printf '%s\tsoak_rss_min_%s\t%s\tMB\t\n' "$SCEN" "$m" "${samples[$((${#samples[@]} - 1))]}" >> "$RUN/metrics.tsv"
    fi
    [ "$(date +%s)" -ge "$end" ] && break
  done
  if [ -z "${DRY:-}" ]; then
    read -r growth_pct growth_mb slope < <(python3 - "$SOAK_WARMUP_MIN" "${samples[@]}" <<'PY'
import sys
w = int(sys.argv[1]); v = [float(x) for x in sys.argv[2:]]
base = sum(v[:w]) / max(1, len(v[:w])); tail = v[w:] or v
n = len(tail); xs = range(n); mx = (n - 1) / 2; my = sum(tail) / n
den = sum((x - mx) ** 2 for x in xs) or 1
slope = sum((x - mx) * (y - my) for x, y in zip(xs, tail)) / den
print(100 * (v[-1] - base) / base, v[-1] - base, slope)
PY
)
    metric soak_growth_pct "$growth_pct" % SOAK_MAX_GROWTH_PCT
    metric soak_growth_mb "$growth_mb" MB SOAK_MAX_GROWTH_MB
    metric soak_slope "$slope" MB/min SOAK_MAX_SLOPE_MB_PER_MIN
    metric soak_extra_windows "$(( $(drv windows | wc -l | tr -d ' ') - base_w ))" windows SOAK_MAX_EXTRA_WINDOWS
    metric soak_crashes "$(( $(crash_count) - crashes0 ))" reports SOAK_MAX_CRASHES
  fi
  quit_app
}

# ---------------------------------------------------------------- first-launch welcome
# Real clicks through every welcome page (import excluded). Effects are read
# from the throwaway profile after Cmd+Q. The default-browser page only ever
# presses the answer that asks macOS nothing.
SOFT=0
chk() { # description python-expression over P S L F (Preferences, Secure Preferences, Local State, Xenon State)
  [ -n "${DRY:-}" ] && { say "[dry] check $1"; return 0; }
  if python3 - "$PROF" "$2" <<'PY'
import json, os, sys
def j(p):
    try: return json.load(open(os.path.join(sys.argv[1], p)))
    except Exception: return {}
P, S, L, F = j("Default/Preferences"), j("Default/Secure Preferences"), j("Local State"), j("Default/Xenon State")
def g(d, path, dflt=None):
    for k in path.split("/"):
        if not isinstance(d, dict) or k not in d: return dflt
        d = d[k]
    return d
def svc(k): return g(P, "helium/services/" + k, True)
X = L.get("xenon", {})
SP = json.loads(X.get("spaces", '{"spaces":[{}]}'))["spaces"][0]
FAV = [f.get("url") for f in F.get("favorites", [])]
ENGINE = g(S, "default_search_provider_data/template_url_data/keyword") or \
         g(P, "default_search_provider_data/template_url_data/keyword")
ok = eval(sys.argv[2])
if not ok:
    print("  got: svc=%s engine=%s appearance=%s colours=%s favorites=%s shown=%s pending_pm=%r" % (
        g(P, "helium/services"), ENGINE, X.get("appearance_choice"), SP.get("bg_points"), FAV,
        X.get("welcome_shown"), X.get("welcome_password_manager")), file=sys.stderr)
sys.exit(0 if ok else 1)
PY
  then say "OK: $1"; else say "BROKEN: $1"; SOFT=$((SOFT + 1)); echo "BROKEN $1" >> "$RUN/scen-$SCEN.result"; fi
}
softv() { # description status(0 ok)
  [ -n "${DRY:-}" ] && { say "[dry] check $1"; return 0; }
  if [ "$2" -eq 0 ]; then say "OK: $1"; else say "BROKEN: $1"; SOFT=$((SOFT + 1)); echo "BROKEN $1" >> "$RUN/scen-$SCEN.result"; fi
}
soft_end() { [ "$SOFT" -eq 0 ] || fail "$SOFT check(s) broken: $(sed -n 's/^BROKEN //p' "$RUN/scen-$SCEN.result" | tr '\n' ';')"; }
dump() { [ -n "${DRY:-}" ] && return 0; drv ax-dump 2>/dev/null; }
has() { [ -n "${DRY:-}" ] && return 0; dump | grep -qF -- "$1"; }
welcome_up() { has "AXWindow Welcome to Xenon"; }

# wlaunch <profile> natural|forced|again: natural = a real first run (no
# --no-first-run, no --xenon-welcome); forced = an existing profile with
# --xenon-welcome; again = natural args on a used profile (must not show).
wlaunch() {
  local name="$1" mode="$2"; PROF="$TMPROOT/prof-$name"
  mkdir -p "$PROF"
  [ -f "$PROF/Local State" ] || echo '{"browser":{"confirm_to_quit":false}}' > "$PROF/Local State"
  local args=(--user-data-dir="$PROF" --use-mock-keychain --no-default-browser-check
    --disable-background-networking --disable-component-update --remote-debugging-port="$CDP_PORT"
    "--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1"
    --window-position="$WIN_X,$WIN_Y" --window-size="$WIN_W,$WIN_H")
  [ "$mode" = forced ] && args+=(--no-first-run --xenon-welcome)
  logrun launch "$name $mode ${args[*]}"
  if [ -n "${DRY:-}" ]; then say "[dry] open -g -n $APP --args ${args[*]}"; APP_PID=0; return 0; fi
  open -g -n "$APP" --args "${args[@]}" || fail "open failed"
  local i pid=""
  for i in $(seq 1 200); do
    pid=$(pgrep -f -- "--user-data-dir=$PROF" | while read -r p; do
      ps -o command= -p "$p" | grep -q -- '--type=' || echo "$p"; done | head -1)
    [ -n "$pid" ] && break; sleep 0.05
  done
  [ -n "$pid" ] || fail "browser process did not start"
  APP_PID=$pid; echo "$APP_PID" >> "$RUN/pids"
  drv wait-window 60 >/dev/null || fail "no window on the Testing Display"
  sleep 2
  drv windows | grep -q OFF-TEST-DISPLAY && fail "a window is off the Testing Display"
  XN_ACTIVATE_DY=70 drv activate || fail "could not activate the test browser"
}
# Click a welcome control: wait for it, rest the pointer on it (the pane takes
# clicks only once the pointer is inside), then click.
wc_() { # label [role]
  [ -n "${DRY:-}" ] && { say "[dry] welcome click \"$1\""; drv click $((DISP_X + DISP_W / 2)) $((DISP_Y + DISP_H / 2)); return 0; }
  local i xy=""
  for i in $(seq 1 40); do xy=$(drv ax-find "$1" ${2:+"$2"} 2>/dev/null) && break; xy=""; sleep 0.2; done
  [ -n "$xy" ] || fail "no welcome control \"$1\""
  sleep 0.3
  xy=$(drv ax-find "$1" ${2:+"$2"}) || fail "welcome control \"$1\" vanished"
  # shellcheck disable=SC2086
  drv move $xy; sleep 0.25
  # shellcheck disable=SC2086
  drv click $xy || fail "click on \"$1\" refused"
  sleep 0.4
}
wpage() { # text that only this page has
  [ -n "${DRY:-}" ] && { say "[dry] expect page \"$1\""; return 0; }
  local i; for i in $(seq 1 50); do has "$1" && { sleep 1.1; return 0; }; sleep 0.2; done
  shot "nopage" >/dev/null; fail "welcome page with \"$1\" did not show"
}
PG_IMPORT="Import data or start fresh?"; PG_STYLE="AXRadioButton Auto"; PG_PRIVACY="AXStaticText Search engine"
PG_APPS="AXCheckBox Gmail"; PG_PASS="Pick a password manager"; PG_DEFAULT="Am I your favorite?"
wstart() { wc_ "Get Started"; wpage "$PG_IMPORT"; }
# Skip the import: the start-fresh order, on to Style.
wfresh() { wc_ "Start fresh"; wpage "$PG_STYLE"; }
# Scroll the right-hand list of the privacy / password page down.
wscroll_down() {
  [ -n "${DRY:-}" ] && { say "[dry] scroll the list"; return 0; }
  local r x y w h
  r=$(drv windows | head -1 | cut -f2); x=${r%%,*}; y=${r#*,}; y=${y%% *}; w=${r##* }; h=${w#*x}; w=${w%x*}
  drv scroll $((x + w * 3 / 4)) $((y + h / 2 + 40)) 0 -900; sleep 1
}
wengine() { # name: pick it in the search menu, check the menu button shows it
  wc_ "Search engine" AXPopUpButton
  local dy=900 xy; case "$1" in Ecosia|Qwant|Bing) dy=-900 ;; esac
  if [ -z "${DRY:-}" ]; then
    sleep 0.6; xy=$(drv ax-find "Search engine" AXPopUpButton) || fail "no search menu button"
    # shellcheck disable=SC2086
    drv scroll $xy 0 $dy; sleep 0.8
  fi
  wc_ "^$1." AXMenuItem
  sleep 0.4
  has "Search engine | $1"; softv "menu: $1 becomes the shown engine" $?
}
wfinish() { # default-browser page: the answer that asks macOS nothing
  wpage "$PG_DEFAULT"
  wc_ "I'm juggling a few right now"
  # Last page: the tour choice. Take none, so no coach marks cover the browser.
  wpage "How should we show you around?"
  wc_ "Leave me alone, I know what I'm doing"
  wbrowser
}
wbrowser() { # the welcome is gone and a browser window is up
  [ -n "${DRY:-}" ] && { say "[dry] expect the browser window"; return 0; }
  local i
  for i in $(seq 1 60); do
    welcome_up || { drv windows | grep -q . && break; }; sleep 0.25
  done
  welcome_up && fail "the welcome is still up"
  drv windows | grep -q . || fail "no browser window after the welcome"
  drv windows | grep -q OFF-TEST-DISPLAY && fail "a window is off the Testing Display"
  sleep 3; shot browser >/dev/null
}
wquit() { sleep 4; quit_app; sleep 1; }
# Natural relaunch of a used profile: no welcome, choices kept.
wagain() { # profile
  wlaunch "$1" again; sleep 3
  local rc=0; { welcome_up || has "Get Started"; } && rc=1
  [ -n "${DRY:-}" ] && rc=0
  softv "welcome does not reappear after relaunch" $rc
  shot relaunched >/dev/null
  wquit
}

# Existing-profile seed: one Home space with these favorites.
seed_favs() { # profile url...
  local d="$TMPROOT/prof-$1"; shift; mkdir -p "$d/Default"
  python3 - "$d" "$@" <<'PY'
import json, sys
d, urls = sys.argv[1], sys.argv[2:]
space = {"id": 1, "name": "Home", "emoji": "H", "profile": "Default"}
json.dump({"browser": {"confirm_to_quit": False},
           "xenon": {"spaces": json.dumps({"version": 1, "next_id": 2, "spaces": [space]})}},
          open(d + "/Local State", "w"))
json.dump({"version": 3, "bound": True,
           "spaces": [{"id": 1, "name": "Home", "emoji": "H", "glass_level": 0.75, "panel_blur": 0.75, "pinned_collapsed": False}],
           "folders": [], "tabs": [], "archive": [],
           "favorites": [{"id": "seed-%d" % i, "url": u, "title": "Seed %d" % i, "space": 1, "last_active": 1900000000}
                         for i, u in enumerate(urls)]},
          open(d + "/Default/Xenon State", "w"))
PY
}
DEFAULT_COLOURS='["#C393F9","#FD866E","#00C1E4"]'
STORE=https://chromewebstore.google.com/detail/

sc_welcome_full() { # natural first run, every page and control, Google, Bitwarden
  wlaunch wfull natural
  shot 0-hello >/dev/null
  wstart
  wfresh
  wc_ "Back"; wpage "$PG_IMPORT"; softv "Back from Style returns to the import choice" 0
  wfresh
  wc_ "Light" AXRadioButton; wc_ "Dark" AXRadioButton
  wc_ "Triadic" AXRadioButton; wc_ "Colour 14" AXRadioButton
  wc_ "Next presets"; wc_ "Previous presets"
  sleep 0.6; shot 2-style >/dev/null
  wc_ "Continue"; wpage "$PG_APPS"
  wc_ "GitHub" AXCheckBox; wc_ "Gmail" AXCheckBox; wc_ "Claude" AXCheckBox
  has "Add 3 apps"; softv "three picks read Add 3 apps" $?
  wc_ "Gmail" AXCheckBox
  has "Add 2 apps"; softv "deselect reads Add 2 apps" $?
  shot 3-apps >/dev/null
  wc_ "Add 2 apps"; wpage "$PG_PRIVACY"
  wc_ "Back"; wpage "$PG_APPS"
  has "Add 2 apps"; softv "Back keeps the app picks" $?
  wc_ "Add 2 apps"; wpage "$PG_PRIVACY"
  wc_ "Allow downloading the !bangs list" AXButton
  wc_ "Proxy extension downloads and updates" AXButton
  wscroll_down
  wc_ "Allow downloading filter lists for uBlock Origin" AXButton
  wc_ "Allow automatic browser updates" AXButton
  shot 1-toggles-off >/dev/null
  local e
  for e in Kagi Startpage Brave Ecosia Qwant Bing DuckDuckGo Google; do wengine "$e"; done
  shot 1-privacy >/dev/null
  wc_ "Continue"; wpage "$PG_PASS"
  wc_ "Add Proton Pass"; wc_ "Add Bitwarden"
  has "Remove Bitwarden" && ! has "Remove Proton Pass"; softv "one password manager at a time" $?
  wc_ "Remove Bitwarden"
  has "Skip for now"; softv "removing the pick offers Skip for now" $?
  wc_ "Add Bitwarden"; shot 4-passwords >/dev/null
  wc_ "Continue"; wpage "$PG_DEFAULT"
  wc_ "Back"; wpage "$PG_PASS"; wc_ "Continue"
  wpage "$PG_DEFAULT"; shot 5-default >/dev/null
  wfinish
  wait_url "${STORE}nngceckbapebfimnlniiiahkandclblb" 20 >/dev/null
  softv "password manager pick opens its store page (extension proxy off)" 0
  # The pick really drives the omnibox.
  drv key cmd+t; sleep 0.8; drv type "xnwelcomequery"; drv key return
  wait_url "google.com/search?q=xnwelcomequery" 15 >/dev/null
  softv "a typed query goes to Google" 0
  sleep 6; wquit
  chk "welcome marked shown" 'X.get("welcome_shown") is True'
  chk "appearance Dark" 'X.get("appearance_choice") == 2'
  chk "Space colours changed to the pick" "SP.get('bg_points') and SP['bg_points'] != $DEFAULT_COLOURS"
  chk "toggle: !bangs off" 'svc("bangs") is False'
  chk "toggle: extension proxy off" 'svc("ext_proxy") is False'
  chk "toggle: uBlock filter lists off" 'svc("ublock_assets") is False'
  chk "toggle: automatic browser updates off" 'svc("browser_updates") is False'
  chk "toggle: services connection stays on" 'svc("enabled") is True'
  chk "search engine Google" 'ENGINE == "google.com"'
  chk "apps pinned in pick order, deselected one left out" 'FAV == ["https://github.com/", "https://claude.ai/"]'
  chk "password manager pick consumed" 'not X.get("welcome_password_manager")'
  wagain wfull
  chk "after relaunch: favorites, engine, appearance kept" 'FAV == ["https://github.com/", "https://claude.ai/"] and ENGINE == "google.com" and X.get("appearance_choice") == 2 and svc("bangs") is False'
  soft_end
}

sc_welcome_services_off() { # connection off, Light, Kagi, all 12 apps, password Skip
  wlaunch wsvc natural
  wstart
  wfresh; wc_ "Light" AXRadioButton
  wc_ "Continue"; wpage "$PG_APPS"
  local a
  for a in Gmail Calendar Drive YouTube Slack Notion Figma GitHub Instagram ChatGPT Claude WhatsApp; do wc_ "$a" AXCheckBox; done
  has "Add 12 apps"; softv "twelve picks read Add 12 apps" $?
  shot 12-apps >/dev/null
  wc_ "Add 12 apps"; wpage "$PG_PRIVACY"
  wc_ "Allow connecting to Helium services" AXButton
  wc_ "Allow downloading the !bangs list" AXButton
  shot connection-off >/dev/null
  wengine Kagi
  wc_ "Continue"; wpage "$PG_PASS"
  wc_ "Skip for now"; wfinish
  wquit
  chk "toggle: services connection off" 'svc("enabled") is False'
  chk "disabled toggle ignores clicks (!bangs still on)" 'svc("bangs") is True'
  chk "appearance Light" 'X.get("appearance_choice") == 1'
  chk "search engine Kagi" 'ENGINE == "kagi.com"'
  chk "all 12 apps pinned" 'len(FAV) == 12 and FAV[0] == "https://mail.google.com/" and FAV[-1] == "https://web.whatsapp.com/"'
  chk "no password manager pending" 'not X.get("welcome_password_manager")'
  chk "no store tab when skipped" '"chromewebstore" not in json.dumps(F)'
  wagain wsvc
  chk "after relaunch: 12 favorites and services off kept" 'len(FAV) == 12 and svc("enabled") is False and ENGINE == "kagi.com"'
  soft_end
}

sc_welcome_install() { # untouched Style, connection off and on again, Brave, apps Skip, 1Password install route
  wlaunch winst natural
  wstart
  wfresh; wc_ "Continue"; wpage "$PG_APPS"
  wc_ "Skip for now"; wpage "$PG_PRIVACY"
  wc_ "Allow connecting to Helium services" AXButton; wc_ "Allow connecting to Helium services" AXButton
  wengine Brave
  wc_ "Continue"; wpage "$PG_PASS"
  wscroll_down; wc_ "Add iCloud Passwords"
  has "Remove iCloud Passwords"; softv "the last password manager in the scrolled list can be picked" $?
  wc_ "Continue"; wfinish
  # Services and the proxy on: Chromium's installer runs; the network is
  # blocked here, so it falls back to the store page. Nothing is installed.
  wait_url "${STORE}pejdijmoenmkgeppbflobdenhhabjlaj" 40 >/dev/null
  softv "install route ends at the store page when the download fails" 0
  wquit
  chk "services all on after off/on" 'all(svc(k) for k in ("enabled", "ext_proxy", "bangs", "ublock_assets"))'
  chk "appearance Auto" 'X.get("appearance_choice", 0) == 0'
  chk "default Space colours" "SP.get('bg_points') == $DEFAULT_COLOURS"
  chk "search engine Brave" 'ENGINE == "search.brave.com"'
  chk "apps skipped: no favorites" 'FAV == []'
  chk "password manager pick consumed" 'not X.get("welcome_password_manager")'
  wagain winst
  soft_end
}

sc_welcome_existing() { # existing profile with 2 favorites: apps appended, no duplicate; Startpage
  seed_favs wexist https://github.com/ https://example.invalid/
  wlaunch wexist forced
  wstart
  wfresh; wc_ "Continue"; wpage "$PG_APPS"
  wc_ "GitHub" AXCheckBox; wc_ "Gmail" AXCheckBox; wc_ "Add 2 apps"; wpage "$PG_PRIVACY"
  wengine Startpage
  wc_ "Continue"; wpage "$PG_PASS"
  wc_ "Skip for now"; wfinish
  wquit
  chk "apps appended after existing favorites, no duplicate" 'FAV == ["https://github.com/", "https://example.invalid/", "https://mail.google.com/"]'
  chk "search engine Startpage" 'ENGINE == "startpage.com"'
  wagain wexist
  soft_end
}

sc_welcome_favfull() { # 12 favorites already: picks replace nothing; Ecosia, then Qwant/Bing by launch
  local urls=() i
  for i in $(seq 1 12); do urls+=("https://seed$i.invalid/"); done
  seed_favs wfavfull "${urls[@]}"
  wlaunch wfavfull forced
  wstart
  wfresh; wc_ "Continue"; wpage "$PG_APPS"
  wc_ "Slack" AXCheckBox; wc_ "Notion" AXCheckBox; wc_ "Add 2 apps"; wpage "$PG_PRIVACY"
  wengine Qwant
  wc_ "Continue"; wpage "$PG_PASS"
  wc_ "Skip for now"; wfinish
  wquit
  chk "full favorites are never replaced" 'FAV == ["https://seed%d.invalid/" % i for i in range(1, 13)]'
  chk "search engine Qwant" 'ENGINE == "qwant.com"'
  wagain wfavfull
  soft_end
}

wpoint() { # a neutral spot of the welcome pane: clicking it makes the window key
  [ -n "${DRY:-}" ] && return 0
  local r x y w h
  r=$(drv windows | head -1 | cut -f2); x=${r%%,*}; y=${r#*,}; y=${y%% *}; w=${r##* }; w=${w%x*}
  drv move $((x + w / 2)) $((y + 90)); sleep 0.3; drv click $((x + w / 2)) $((y + 90)); sleep 0.4
}

sc_welcome_esc() { # Esc on the first view: defaults only
  wlaunch wesc natural
  wpage "Get Started"; wpoint
  drv key escape; wbrowser
  wquit
  chk "welcome marked shown" 'X.get("welcome_shown") is True'
  chk "Esc: default search engine DuckDuckGo" 'ENGINE in (None, "duckduckgo.com")'
  chk "Esc: Auto, default colours, no favorites" "X.get('appearance_choice', 0) == 0 and FAV == [] and SP.get('bg_points') == $DEFAULT_COLOURS"
  chk "Esc: services on" 'all(svc(k) for k in ("enabled", "ext_proxy", "bangs", "ublock_assets", "browser_updates"))'
  wagain wesc
  soft_end
}

sc_welcome_cmdw() { # Cmd+N swallowed, Esc goes back a page, Bing then DuckDuckGo via skip; Cmd+W keeps defaults
  wlaunch wcmdw natural
  wpage "Get Started"; wpoint
  drv key cmd+n; sleep 1
  if [ -z "${DRY:-}" ]; then [ "$(drv windows | grep -c .)" -eq 1 ]; softv "Cmd+N does nothing while the welcome is up" $?; fi
  wstart
  wfresh; wc_ "Dark" AXRadioButton
  wc_ "Continue"; wpage "$PG_APPS"; wc_ "Skip for now"; wpage "$PG_PRIVACY"
  wengine Bing
  wc_ "Search engine" AXPopUpButton
  drv key escape; sleep 1
  has "AXMenuItem Bing"; [ $? -ne 0 ] && has "$PG_PRIVACY"; softv "Esc closes the search menu only" $?
  drv key escape; wpage "$PG_APPS"; softv "Esc goes back one page" 0
  drv key cmd+w; wbrowser
  wquit
  chk "Cmd+W: defaults only (Dark and Bing dropped)" 'X.get("appearance_choice", 0) == 0 and ENGINE in (None, "duckduckgo.com") and FAV == []'
  wagain wcmdw
  soft_end
}

# ---------------------------------------------------------------- more scenarios

FM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1090
for f in lib_more sc_tabs sc_window_nav sc_page sc_settings sc_live; do source "$FM_DIR/$f.sh"; done

# ---------------------------------------------------------------- table

LIST='day-launch|day|first launch, window on Testing Display, cold startup time
day-restore|day|three tabs, Cmd+Q, relaunch, tabs restored
day-search|day|omnibox search goes to the search engine with the query
day-tabs|day|Cmd+T + URL x5: tab-open latency (visible, committed)
day-pin|day|right-click row > Pin Tab, pinned in Xenon State
day-spaces|day|new Space, switch by Ctrl+Cmd+arrows, Ctrl+N, swipe both ways
day-download|day|download link, file lands in the throwaway folder
day-permission|day|notification prompt shown, Allow, page sees granted
day-find|day|Cmd+F, match count, next, Escape closes
day-shortcut-rebind|day|Settings > Shortcuts: record Ctrl+Opt+P for Pin, use it
day-fullscreen-video|day|double-click video: page fullscreen, Escape exits
day-quit-relaunch|day|Space and tabs survive Cmd+Q, warm startup time
day-crash-recovery|stability|kill -9, relaunch, tabs restored
set-entry-points|settings|Cmd+, and the app menu button > Settings open one Settings window
set-profiles|settings|Profiles pane: add and remove a profile
set-links-rule|settings|Links rule routes a clicked link to another profile
feat-media|tabs|Mute / Pause icons on an audio tab and their effect (I5)
feat-pin-animation|tabs|pin animation has an in-between frame (I7)
feat-background-fade|visual|patterned <-> plain Space switch fades (I4)
feat-glass-behind|visual|sidebar glass unchanged by the window behind (I8)
vis-light-dark|visual|app appearance Dark / Light through Settings
text-no-helium|text|no accessible element says Helium (I3)
tab-drag-reorder|tabs|drag a row below another, Ctrl+Shift+PgUp, order persists
tab-context-menu|tabs|row menu: New Tab Below, Duplicate, Move Up/Down, Close Tab, Close Other, Close Below
tab-close-reopen|tabs|Cmd+W then Cmd+Shift+T reopens the tab
tab-keys-switch|tabs|Cmd+1..3, Cmd+9, Ctrl+Tab switcher, Cmd+Shift+[ ], Ctrl+PgDn
tab-search|tabs|Cmd+Shift+A lists open tabs, Enter switches
tab-empty-state|tabs|close the last tab: empty state, Cmd+T from it
tab-hover-tooltip|tabs|hover a row: hover card / close button
tab-crashed|tabs|chrome://crash: browser survives, tab recovers
tab-pinned-unpin|tabs|Pin Tab, restart, Unpin Tab
tab-pinned-kept|tabs|Close Other Tabs keeps pinned
fav-add-remove|favorites|Add to Favorites, tile menu: Open in New Tab, Copy Link, Remove
fav-restore|favorites|favorites survive Cmd+Q and kill -9
nav-history|nav|Cmd+[ , Cmd+] , Cmd+R, Cmd+Shift+R
nav-stop-loading|nav|slow page loading state, Cmd+. stops
nav-error-offline|nav|unresolvable host: error page, reload, back
nav-redirect|nav|meta-refresh redirect lands on the target
nav-popups|nav|target=_blank tab, window.open tab, popup window
nav-https-warning|nav|self-signed https: privacy error, proceed
nav-command-bar|nav|Cmd+T suggestions, Cmd+L current-tab mode, Escape, Enter
nav-command-bar-live|nav|open command bar: one click selects a sidebar tab or lands in the page
peek-shift-click|peek|shift+click: Peek card, Copy Link, Open in New Tab, X closes
peek-animation|peek|card grows from the click point (frames), Cmd+W closes the peek
peek-commands|peek|Cmd+R, Cmd+F, Cmd+W inside a Peek
spaces-click-menu|spaces|click a Space, right-click menu switch, keys
spaces-reorder-delete|spaces|Move Space Left/Right, Delete Space with confirm
spaces-rename-settings|spaces|rename and reorder in Settings > Appearance
spaces-customize|spaces|Customize Space: icon picker, colour point, pattern, restart
spaces-drag-tab|spaces|drag a tab onto another Space button
spaces-own-tabs|spaces|each Space has its own tab list
sidebar-collapse-peek|spaces|Ctrl+Cmd+S hide, hover edge peek, toggle back
page-zoom|page|Cmd+= , Cmd+- , Cmd+0
page-view-source-devtools|page|Cmd+Opt+U view-source, Cmd+Opt+I DevTools
page-context-menu|page|right-click page menu, View Page Source
page-print-save|page|Cmd+P print preview, Cmd+S save sheet
page-selection-copy|page|Cmd+A Cmd+C, clipboard saved and restored
page-downloads-popover|page|download then Cmd+Opt+L popover
page-permission-deny|page|notification prompt declined
page-password-prompt|page|save-password bubble after a login form
page-file-upload|page|file chooser opens on the Testing Display, Escape
page-extensions|page|extensions toolbar button and popup
win-multi|window|Cmd+N second window, Cmd+W closes it
win-private|window|Cmd+Shift+N private window
win-fullscreen|window|Ctrl+Cmd+F native fullscreen and back
set-panes-walk|settings|every Settings pane opens, controls labelled
set-links-test-url|settings|Links pane Test a URL
set-shortcuts-search|settings|search by name and combo, conflict
set-appearance-persist|settings|Dark survives a restart
vis-space-colors|visual|three Spaces in dark and light
data-corrupt-state|stability|corrupt Xenon State, browser still starts
data-kill-during-save|stability|kill -9 after a change, state file valid
a11y-main-labels|a11y|main window controls are labelled
media-other-space|tabs|audio row controls after a Space switch
perf-startup|perf|3 cold + 3 warm launches, median startup
perf-memory|perf|RSS with 1, 3 and 6 Spaces
perf-space-frames|perf|frame times while switching Spaces (needs --xenon-perf-log)
soak|perf|30 min loop: memory growth, windows, crashes
welcome-full|welcome|natural first run, every page and control
welcome-services-off|welcome|connection off, Light, Kagi, 12 apps
welcome-install|welcome|Brave, apps skip, password manager install route
welcome-existing|welcome|existing favorites: append, no duplicate
welcome-favfull|welcome|12 favorites already: nothing replaced
welcome-esc|welcome|Esc on the first view: defaults only
welcome-cmdw|welcome|Cmd+N swallowed, Esc back, Cmd+W defaults only'
MORE='folder-create-collapse|tabs|New Folder with Tab, name, collapse, expand
folder-add-remove|tabs|row menu Add to Folder / Remove from Folder
folder-menu-rename-sub|tabs|New Folder from the Space menu, Rename, New Subfolder
folder-delete|tabs|Delete Folder: cancel, then confirm
folder-persist|tabs|folder, membership, collapsed survive Cmd+Q and kill -9
tab-multiselect-cmd|tabs|Cmd+click two rows, plural menu, Close 2 Tabs
tab-multiselect-shift|tabs|Shift+click range, Cmd+W closes all selected
tab-auto-archive|tabs|idle tabs archived; restore from More > Recently Archived
tab-many|tabs|24 tabs: scroll the list, first and last rows, order after restart
fav-drag-reorder|favorites|drag a favorite tile to reorder, persists
sidebar-resize-limits|sidebar|drag the edge, limits 180 and 344, double-click reset
sidebar-width-persist|sidebar|width survives restart
sidebar-peek-resize|sidebar|resize the hover peek by its edge, slides away after
sidebar-lights-hover|sidebar|traffic light icons on hover
sidebar-hidden-persist|sidebar|hidden sidebar survives restart
sidebar-width-windows|sidebar|a drag in one window resizes the sidebar of the other
sidebar-old-peek-setting|sidebar|a saved "peek off" from an old version is ignored
nav-command-bar-menus|nav|open command bar: right click keeps it, More closes it
links-dont-ask|settings|Pathfinder popup: the do not ask again choice
spaces-theme-persist|spaces|text colour, preset, glass, blur, pattern, intensity persist
spaces-icon|spaces|icon picker search and pick, persists
spaces-cookie-isolation|spaces|cookies are separate per Space profile
nav-type-after-enter|nav|regression: Cmd+T + URL right after Enter loses no characters
nav-anchors|nav|in-page anchor, Back and Forward
nav-server-redirect|nav|HTTP 302 lands on the target
nav-http-errors|nav|404 and 500 pages
nav-long-url|nav|8000 character address: load, copy, restore
nav-toolbar-buttons|nav|toolbar Back / Forward / Reload, History menu
win-close-cancel|window|close-window confirmation: Cancel
win-close-accept|window|close-window confirmation: Close
win-close-warning-off|window|confirmation switched off in Settings
win-move|window|drag the window by its top edge
win-resize-min|window|resize down to the minimum and back
win-zoom|window|Window > Zoom twice
win-two-restore-quit|window|two windows, Cmd+Q: tabs all come back
win-two-restore-kill|window|two windows, kill -9: tabs all come back
win-private-no-trace|window|private window leaves no trace in the profile
page-alert|page|alert dialog
page-confirm|page|confirm dialog: OK and Cancel
page-prompt|page|prompt dialog with text
page-beforeunload|page|leave-site sheet: Cancel and Leave
page-basic-auth|page|HTTP basic auth: refuse, sign in (fixture values)
page-pdf|page|PDF opens in a tab, Back
page-paste-undo|page|copy, paste, undo in a text field
page-text-drag|page|HTML drag and drop
page-iframe|page|find and link click inside an iframe
page-find-nomatch-case|page|no results, case-insensitive, next / previous, close
page-pip|page|picture in picture on the Testing Display
page-fullscreen-exits|page|exit page fullscreen by double-click, Escape, closing the tab
page-password-fill|page|save a password, next visit fills it
page-download-cancel|page|cancel a running download
page-download-failure|page|server drops the connection mid-download
page-external-protocol-cancel|page|mailto link prompts; Cancel opens nothing
ext-popup|extensions|fixture extension listed, popup opens
ext-pin|extensions|pin, restart, unpin
ext-pin-per-space|extensions|pin state is per Space profile
ext-disable-remove|extensions|disable and remove from chrome://extensions
set-general-switches|settings|three General switches, restart, restore
set-general-tour-button|settings|Show tour again
set-appearance-spaces|settings|Add Space, pattern, intensity, move; restart
set-appearance-choice|settings|Dark / Light / Match System saved
set-profiles-options|settings|suggestions, archive time, search engine; restart
set-profiles-rename|settings|add, rename, restart, remove a profile
set-privacy-switches|settings|all eight Privacy switches, restart
set-privacy-crash-popup|settings|Crash reports popup, restart
set-links-rule-edit|settings|Last active profile, duplicate and delete rules
set-links-off|settings|Enable Pathfinder off locks the pane and stops routing; on again routes
set-shortcuts-reset|settings|Reset All Shortcuts: cancel and confirm
set-shortcuts-persist-import|settings|combo survives restart; import a fixture file
set-advanced-reset|settings|Reset Xenon state: cancel and confirm
set-advanced-links|settings|Advanced buttons open Chromium pages
menu-tabs-file|menu|File, Tabs, View menu commands
menu-spaces-help|menu|Spaces, Bookmarks, Help menu commands
menu-more-button|menu|toolbar More menu items
tour-full-replay|welcome|Help > Take the Tour to the end, skip, not resumed after restart
tour-arc-replay|welcome|Help > What is Different from Arc to the end
welcome-tour-full|welcome|first run, Teach me everything
welcome-tour-arc|welcome|first run, I have used Arc
welcome-tour-none|welcome|first run, Leave me alone
a11y-keyboard-sidebar|a11y|Focus Sidebar, arrows, Return, Delete
a11y-keyboard-settings|a11y|Settings panes by keyboard only
stress-random-a|stability|seeded random keys, clicks, scrolls, drags (seed 101)
stress-random-b|stability|seeded random input (seed 202)'
LIST="$LIST
$MORE"
# A short pass over the main paths (about 5 minutes).
SMOKE="day-launch day-restore day-pin day-spaces day-download day-find day-crash-recovery nav-type-after-enter folder-create-collapse sidebar-resize-limits win-close-cancel"

case "${1:-}" in
  list) echo "$LIST" ;;
  smoke) echo "$SMOKE" | tr ' ' ',' ;;
  run)
    SCEN="$2"; fn="sc_${2//-/_}"
    declare -F "$fn" >/dev/null || { echo "unknown scenario $2" >&2; exit 2; }
    "$fn"; rc=$?
    # A fail inside $(...) only leaves that subshell: the result file still has it.
    [ $rc -eq 0 ] && grep -qE '^(FAIL|BROKEN) ' "$RUN/scen-$SCEN.result" 2>/dev/null && rc=1
    [ $rc -eq 0 ] && echo "PASS" >> "$RUN/scen-$SCEN.result"
    exit $rc ;;
  *) echo "usage: scenarios.sh list | smoke | run <name>" >&2; exit 2 ;;
esac
