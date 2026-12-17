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

say() { echo "[$SCEN] $*"; }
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
  local xy
  xy=$(XN_AX_RECT="$SIDEBAR_RECT" drv ax-find "$1") || fail "no sidebar row \"$1\""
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
click_role() { # label role: the control with that AX role (a toolbar tab can share the label)
  local xy
  xy=$(drv ax-find "$1" "$2") || fail "no $2 \"$1\""
  # shellcheck disable=SC2086
  drv click $xy || fail "click on \"$1\" refused"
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
  sleep 0.5; drv ax-find "$1" >/dev/null 2>&1 && fail "element \"$1\" still present"; return 0
}

goto_url() { # Cmd+L, type, Enter
  drv key cmd+l; drv type "$1"; drv key return
}

# watch KEY|click:X,Y X Y W H MS -> "frames=N total=T intermediate=K ...": a ScreenCaptureKit
# stream of the region around the action (one screencapture is slower than the animations).
watch_frames() { drv watch "$@"; }
intermediate_of() { sed -n 's/.*intermediate=\([0-9]*\).*/\1/p'; }

# Cmd+T opens the command bar in new-tab mode; Cmd+L would switch it to
# current-tab mode and navigate the active tab instead, so type straight away.
newtab_url() { drv key cmd+t; drv type "$1"; drv key return; }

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
  python3 - "$PROF/Default/Xenon State" "$1" <<'PY' || fail "Xenon State check failed: $1"
import json, sys
s = json.load(open(sys.argv[1]))
sys.exit(0 if eval(sys.argv[2]) else 1)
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
  expect_eval fm-video.html 'String(!!document.fullscreenElement)' true
  sleep 1.5; shot fullscreen
  drv key escape
  expect_eval fm-video.html 'String(!!document.fullscreenElement)' false
  # The window leaves native fullscreen with an animation; AppKit ignores a close
  # (so Cmd+Q hangs) while it runs. Let it settle before quitting.
  sleep 3; drv windows
  quit_app
}

sc_day_quit_relaunch() { # pinned + Spaces + tabs survive Cmd+Q
  launch relaunch
  goto_url "${BASE}xn-red.html"; wait_url xn-red.html >/dev/null
  drv key ctrl+cmd+n; expect_ax "Space name"; drv type "Kept"; drv key return
  sleep 2; quit_app
  launch relaunch
  [ -z "${DRY:-}" ] && metric startup_warm_window "$LAST_STARTUP_MS" ms STARTUP_WARM_WINDOW_MS
  expect_ax "^Kept"                           # Space in the switcher, UNVERIFIED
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
  # A rule only suggests when "always" is set or the page failed to open.
  sleep 1; click_ax "^Always route"; sleep 0.5
  drv key cmd+w
  goto_url "${BASE}fm-links.html"; wait_url fm-links.html >/dev/null
  drv click "$PAGE_X" "$((WIN_Y + 140))"   # link to fm-route.html
  expect_ax "Pathfinder suggestion" 5
  click_ax "^Switch to Work"
  sleep 2
  [ -z "${DRY:-}" ] && { grep -rl "fm-route" "$PROF"/*/"Xenon State" 2>/dev/null | grep -qv '/Default/' ||
                         fail "fm-route did not land in the Work profile"; }
  quit_app
}

# The sidebar row is one AX element: its Mute / Pause buttons are exposed as
# custom actions ("Mute Tab", "Pause Media"), not as labelled children.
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
  page_eval xn-audio.html '(document.getElementById("a").play(), 1)' >/dev/null  # no autoplay attribute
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
  # Space gets one first (Add colour point), then Dots.
  click_ax "Add colour point"; sleep 0.5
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
perf-startup|perf|3 cold + 3 warm launches, median startup
perf-memory|perf|RSS with 1, 3 and 6 Spaces
perf-space-frames|perf|frame times while switching Spaces (needs --xenon-perf-log)
soak|perf|30 min loop: memory growth, windows, crashes'

case "${1:-}" in
  list) echo "$LIST" ;;
  run)
    SCEN="$2"; fn="sc_${2//-/_}"
    declare -F "$fn" >/dev/null || { echo "unknown scenario $2" >&2; exit 2; }
    "$fn"; rc=$?
    [ $rc -eq 0 ] && echo "PASS" >> "$RUN/scen-$SCEN.result"
    exit $rc ;;
  *) echo "usage: scenarios.sh list | run <name>" >&2; exit 2 ;;
esac
