#!/bin/bash
# Xenon FULL-MODE test runner (docs/xenon-test-suite.md, docs/xenon-settings-plan.md 7.3).
#
# Real mouse and keyboard (CGEvent), app activation, screen capture of the
# "Testing Display". Run it ONLY after the owner said in chat that they are
# away for this run; the assistant then sets XN_FULLMODE=1. Never from a
# schedule or another suite. Everything else (quiet mode) is in
# src/testdata/run_selftests.sh and the
# standalone --uitest suite.
#
# Usage:
#   testdata/run_fullmode.sh --dry-run            validate everything, send nothing, launch nothing
#   XN_FULLMODE=1 testdata/run_fullmode.sh [--app PATH] [--only a,b] [--area x,y] [--smoke] [--soak-min N]
#   testdata/run_fullmode.sh --list
#
# Safety: windows and every input point stay on "Testing Display" (the driver
# refuses any point outside it and any event while another app is frontmost);
# throwaway user-data-dirs under /tmp/xenon-fullmode.*, --use-mock-keychain,
# network limited to the local fixture server (host resolver rules);
# caffeinate for the run; hard timeout per scenario and per run; a watchdog
# kills the test browser and restores appearance settings; every input is
# logged; report in docs/xenon-verify/fullmode-<date>.md.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$REPO/build/src"
XEN="$SRC/chrome/browser/ui/cocoa/xenon"   # make_fixtures.sh, xn_slow_server.py (repo src/, linked into the tree)
FM="$REPO/testdata/fullmode"
DRIVER="$REPO/build/fullmode/xn_driver"
THRESHOLDS="$FM/thresholds.env"
APP="$SRC/out/Default/Xenon.app"
DRY=""; ONLY=""; LIST=""; AREA=""
DISPLAY_NAME="${XN_TEST_SCREEN:-Testing Display}"  # the driver also accepts "<name> (N)" unless XN_TEST_SCREEN is set
PORT=8797; FM_PORT=8798; CDP_PORT=9333
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --list) LIST=1 ;;
    --app) APP="$2"; shift ;;
    --only) ONLY="$2"; shift ;;
    --area) AREA="$2"; shift ;;
    --smoke) ONLY=$(bash "$FM/scenarios.sh" smoke) ;;
    --soak-min) export XN_SOAK_MIN="$2"; shift ;;
    -h|--help) sed -n 2,24p "$0"; exit 0 ;;
    *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done
# shellcheck disable=SC1090
source "$THRESHOLDS"
BUILD_KIND=$(python3 "$REPO/src/testdata/xn_perf_report.py" --build-kind "$APP") || exit 2

SCENARIOS=$(bash "$FM/scenarios.sh" list)
if [ -n "$ONLY" ]; then
  SCENARIOS=$(echo "$SCENARIOS" | grep -E "^($(echo "$ONLY" | tr ',' '|'))\|")
  [ -n "$SCENARIOS" ] || { echo "no scenario matches --only $ONLY" >&2; exit 2; }
fi
if [ -n "$AREA" ]; then
  SCENARIOS=$(echo "$SCENARIOS" | awk -F'|' -v a="$AREA" 'BEGIN{n=split(a,w,","); for(i=1;i<=n;i++) k[w[i]]=1} k[$2]')
  [ -n "$SCENARIOS" ] || { echo "no scenario in area $AREA" >&2; exit 2; }
fi
if [ -n "$LIST" ]; then echo "$SCENARIOS" | column -t -s '|'; exit 0; fi

# ------------------------------------------------------------- plan + gate
cat <<EOF
Xenon full mode $( [ -n "$DRY" ] && echo "(DRY RUN: no input, no app launch)" )
  app:        $APP ($BUILD_KIND thresholds)
  display:    "$DISPLAY_NAME" only; every input point is checked against its bounds
  input:      real CGEvent mouse / keyboard / swipe into the test browser only,
              app activation of the test browser; all logged
  profiles:   throwaway, /tmp/xenon-fullmode.*/prof-*, --use-mock-keychain
  network:    local fixture servers 127.0.0.1:$PORT and :$FM_PORT only (other hosts unresolvable)
  awake:      caffeinate for the run (no display sleep)
  limits:     $SCENARIO_TIMEOUT s per scenario (soak $SOAK_TIMEOUT s), $RUN_TIMEOUT s per run
  report:     docs/xenon-verify/fullmode-<date>.md (+ failure shots and short videos)
  scenarios:  $(echo "$SCENARIOS" | wc -l | tr -d ' ')
$(echo "$SCENARIOS" | awk -F'|' '{printf "    %-22s %s\n", $1, $3}')
EOF
if [ -z "$DRY" ] && [ "${XN_FULLMODE:-}" != 1 ]; then
  echo
  echo "REFUSED: full mode needs XN_FULLMODE=1, set only after the owner said in chat" >&2
  echo "that they are away for this run. Use --dry-run to validate." >&2
  exit 7
fi

# ------------------------------------------------------------- state
TMPROOT=$(mktemp -d /tmp/xenon-fullmode.XXXXXX)
RUN="$TMPROOT/run"; mkdir -p "$RUN/shots" "$RUN/video" "$RUN/logs"
INPUT_LOG="$RUN/input.log"; : > "$INPUT_LOG"; : > "$RUN/metrics.tsv"; : > "$RUN/pids"
STAMP=$(date +%Y-%m-%d)
CHECKS=()   # dry-run / preflight check lines: "ok|FAIL text"
check() { # status text
  CHECKS+=("$1|$2"); printf '  %-4s %s\n' "$1" "$2"
}
SERVER=""; SERVER2=""; CAFF=""; WATCHDOG=""; RECORDER=""

kill_browsers() { # only processes of our throwaway user-data-dirs
  pkill -9 -f -- "--user-data-dir=$TMPROOT" 2>/dev/null
  while read -r p; do [ -n "$p" ] && kill -9 "$p" 2>/dev/null; done < "$RUN/pids"
  return 0
}
appearance_snapshot() {
  {
    echo "dark=$(defaults read -g AppleInterfaceStyle 2>/dev/null || echo Light)"
    for k in reduceMotion reduceTransparency increaseContrast; do
      echo "$k=$(defaults read com.apple.universalaccess "$k" 2>/dev/null || echo unset)"
    done
  } > "$1"
}
restore_appearance() {
  [ -f "$RUN/appearance.before" ] || return 0
  appearance_snapshot "$RUN/appearance.now"
  cmp -s "$RUN/appearance.before" "$RUN/appearance.now" && return 0
  echo "restoring appearance settings" | tee -a "$INPUT_LOG"
  [ -n "$DRY" ] && return 0
  local before; before=$(grep '^dark=' "$RUN/appearance.before" | cut -d= -f2)
  local now; now=$(grep '^dark=' "$RUN/appearance.now" | cut -d= -f2)
  if [ "$before" != "$now" ]; then
    local v=false; [ "$before" = Dark ] && v=true
    osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $v"
  fi
  local k b
  for k in reduceMotion reduceTransparency increaseContrast; do
    b=$(grep "^$k=" "$RUN/appearance.before" | cut -d= -f2)
    if [ "$b" = unset ]; then defaults delete com.apple.universalaccess "$k" 2>/dev/null
    else defaults write com.apple.universalaccess "$k" -bool "$b"; fi
  done
}
stop_recorder() {
  [ -n "$RECORDER" ] || return 0
  kill "$RECORDER" 2>/dev/null; wait "$RECORDER" 2>/dev/null
  pkill -INT -f "screencapture .*$RUN/video/" 2>/dev/null; RECORDER=""
}
cleanup() {
  stop_recorder
  kill_browsers
  restore_appearance
  [ -n "$WATCHDOG" ] && kill "$WATCHDOG" 2>/dev/null
  [ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null
  [ -n "$SERVER2" ] && kill "$SERVER2" 2>/dev/null
  [ -n "$CAFF" ] && kill "$CAFF" 2>/dev/null
  rmdir /tmp/xenon-fullmode.lock 2>/dev/null
  return 0
}
trap cleanup EXIT
trap 'echo "interrupted"; exit 130' INT TERM

if [ -z "$DRY" ]; then
  mkdir /tmp/xenon-fullmode.lock 2>/dev/null || { echo "another full-mode run holds /tmp/xenon-fullmode.lock" >&2; exit 2; }
fi

# No GNU timeout (fresh Mac without coreutils): same interface in perl,
# `timeout [-k KILL_S] LIMIT_S cmd...`, 124 on timeout.
if ! command -v timeout >/dev/null; then
  timeout() {
    local k=0
    if [ "$1" = -k ]; then k=$2; shift 2; fi
    local limit=$1; shift
    perl -e 'my ($l, $k) = (shift, shift); my $pid = fork; if (!$pid) { exec @ARGV or exit 127 }
      $SIG{ALRM} = sub { kill "TERM", $pid; sleep $k if $k; kill "KILL", $pid; waitpid($pid, 0); exit 124 };
      alarm $l; waitpid($pid, 0); exit(($? & 127) ? 128 + ($? & 127) : $? >> 8)' "$limit" "$k" "$@"
  }
fi

echo; echo "Preflight"
# Tools.
for t in python3 timeout screencapture caffeinate pgrep; do
  command -v "$t" >/dev/null && check ok "tool $t" || check FAIL "tool $t missing"
done

# Driver (compiled into build/, which git ignores).
if [ -z "${DEVELOPER_DIR:-}" ]; then
  if [ -d /Applications/Xcode.app/Contents/Developer ]; then
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  else
    DEVELOPER_DIR="$(xcode-select -p)"   # Command Line Tools are enough for swiftc
  fi
fi
export DEVELOPER_DIR
if [ ! -x "$DRIVER" ] || [ "$FM/xn_driver.swift" -nt "$DRIVER" ]; then
  mkdir -p "$(dirname "$DRIVER")"
  if xcrun swiftc -O "$FM/xn_driver.swift" -o "$DRIVER" > "$RUN/logs/swiftc.log" 2>&1; then
    check ok "driver compiled ($DRIVER)"
  else
    check FAIL "driver does not compile (see $RUN/logs/swiftc.log)"; cat "$RUN/logs/swiftc.log"; exit 9
  fi
else
  check ok "driver up to date ($DRIVER)"
fi
"$DRIVER" --display "$DISPLAY_NAME" selfcheck >"$RUN/logs/selfcheck.log" 2>&1 && check ok "driver selfcheck (bounds, refusals, key table)" \
  || check FAIL "driver selfcheck: $(grep -v '^ok' "$RUN/logs/selfcheck.log" | head -3 | tr '\n' ' ')"

# Testing Display.
DJSON=$("$DRIVER" --display "$DISPLAY_NAME" display 2>/dev/null)
if [ -z "$DJSON" ]; then
  if [ -n "$DRY" ]; then
    check FAIL "\"$DISPLAY_NAME\" missing (a real run creates it with BetterDisplay, 1920x1080, or stops)"
  else
    BD=/Applications/BetterDisplay.app/Contents/MacOS/BetterDisplay
    "$BD" create -type=VirtualScreen -virtualScreenName="$DISPLAY_NAME" -aspectWidth=16 -aspectHeight=9 \
      -resolutionList=1920x1080 -useResolutionList=on &&
      "$BD" set -nameLike="$DISPLAY_NAME" -resolution=1920x1080
    sleep 3
    DJSON=$("$DRIVER" --display "$DISPLAY_NAME" display 2>/dev/null)
    [ -n "$DJSON" ] || { check FAIL "could not create \"$DISPLAY_NAME\"; stopping"; exit 3; }
    check ok "created \"$DISPLAY_NAME\" with BetterDisplay"
  fi
fi
if [ -n "$DJSON" ]; then
  eval "$(echo "$DJSON" | python3 -c 'import json,sys; d=json.load(sys.stdin)
print("DISP_X=%d DISP_Y=%d DISP_W=%d DISP_H=%d DISP_SCALE=%d" % (d["x"], d["y"], d["w"], d["h"], round(d["scale"])))')"
  check ok "\"$DISPLAY_NAME\" at $DISP_X,$DISP_Y ${DISP_W}x$DISP_H @${DISP_SCALE}x"
  [ "$DISP_W" -ge 1280 ] && [ "$DISP_H" -ge 800 ] && check ok "display large enough (>= 1280x800)" \
    || check FAIL "display smaller than 1280x800"
  "$DRIVER" --display "$DISPLAY_NAME" check-point $((DISP_X + 80)) $((DISP_Y + 60)) >/dev/null 2>&1 &&
  "$DRIVER" --display "$DISPLAY_NAME" check-point $((DISP_X + DISP_W - 81)) $((DISP_Y + DISP_H - 81)) >/dev/null 2>&1 &&
    check ok "test window rect inside the display" || check FAIL "test window rect leaves the display"
  "$DRIVER" --dry-run --display "$DISPLAY_NAME" click $((DISP_X - 5)) $((DISP_Y + 10)) >/dev/null 2>&1
  [ $? -eq 4 ] && check ok "point left of the display refused (exit 4)" || check FAIL "point outside the display not refused"
  "$DRIVER" --dry-run --display "$DISPLAY_NAME" click $((DISP_X + DISP_W + 5)) $((DISP_Y + 10)) >/dev/null 2>&1
  [ $? -eq 4 ] && check ok "point right of the display refused (exit 4)" || check FAIL "point outside the display not refused"
  if [ -n "$DRY" ]; then
    # Gate: a real event inside the display without XN_FULLMODE=1 must be refused before posting.
    env -u XN_FULLMODE "$DRIVER" --display "$DISPLAY_NAME" --pid 1 click $((DISP_X + 200)) $((DISP_Y + 200)) >/dev/null 2>&1
    [ $? -eq 7 ] && check ok "real input refused without XN_FULLMODE=1 (exit 7)" || check FAIL "real input not gated"
  fi
fi
export DISP_X DISP_Y DISP_W DISP_H DISP_SCALE
# Foreign windows (e.g. a leftover "Xenon quit unexpectedly" dialog) on the Testing Display swallow
# clicks. Reported up front; the owner dismisses them, the runner never touches them.
if [ -n "${DISP_W:-}" ]; then
  BLOCKERS=$("$DRIVER" --display "$DISPLAY_NAME" blockers 2>/dev/null)
  if [ -n "$BLOCKERS" ]; then
    while IFS= read -r l; do check WARN "foreign window over the Testing Display (owner must dismiss it; clicks under it are refused): $l"; done <<< "$BLOCKERS"
  else
    check ok "no foreign dialogs over the Testing Display"
  fi
fi

# macOS privacy permissions of the terminal that runs this (granted by the owner, never by us).
if [ "$("$DRIVER" ax-trusted 2>/dev/null)" = yes ]; then check ok "Accessibility granted (CGEvent, AX)"
elif [ -n "$DRY" ]; then check ok "Accessibility NOT granted: a real run would fail; the owner grants it in System Settings"
else check FAIL "Accessibility not granted to this terminal (System Settings > Privacy > Accessibility)"; fi

# App (never launched in --dry-run).
if [ -d "$APP" ]; then check ok "app present: $APP"
elif [ -n "$DRY" ]; then check ok "app not present (fine for --dry-run): $APP"
else check FAIL "app missing: $APP"; exit 2; fi

# Ports.
for p in $PORT $FM_PORT $CDP_PORT; do
  lsof -nP -iTCP:$p -sTCP:LISTEN >/dev/null 2>&1 && check FAIL "port $p busy" || check ok "port $p free"
done

# Fixtures: the quiet-mode set plus full-mode pages (fm-*.html).
FIX="$TMPROOT/fixtures"
if bash "$XEN/testdata/make_fixtures.sh" "$FIX" > "$RUN/logs/fixtures.log" 2>&1; then
  check ok "fixtures generated ($FIX)"
else
  check FAIL "make_fixtures.sh failed"
fi
W="$FIX/www"; mkdir -p "$W"
cat > "$W/fm-find.html" <<'EOF'
<!doctype html><title>fm-find</title><body style="font:20px sans-serif;padding:40px">
<p>A pangolin walks.</p><p>Second pangolin here.</p><p>Third pangolin, then nothing.</p></body>
EOF
cat > "$W/fm-download.html" <<'EOF'
<!doctype html><title>fm-download</title><body style="margin:0">
<a href="xenon-test.bin" download style="display:block;height:200px;background:#cde;font:28px sans-serif;
padding:40px">Download xenon-test.bin</a></body>
EOF
cat > "$W/fm-perm.html" <<'EOF'
<!doctype html><title>fm-perm</title><body style="margin:0">
<button style="display:block;width:100%;height:200px;font:28px sans-serif"
 onclick="Notification.requestPermission().then(p => document.title = 'perm-' + p)">Ask</button></body>
EOF
cat > "$W/fm-video.html" <<'EOF'
<!doctype html><title>fm-video</title><body style="margin:0;background:#111">
<canvas id=c width=640 height=360 hidden></canvas>
<video id=v autoplay muted playsinline style="width:100%;height:100vh"></video>
<script>
const c = document.getElementById('c'), g = c.getContext('2d'), v = document.getElementById('v');
let f = 0; (function draw() { g.fillStyle = `hsl(${f++ % 360},70%,50%)`; g.fillRect(0, 0, 640, 360);
  requestAnimationFrame(draw); })();
v.srcObject = c.captureStream(30);
v.addEventListener('dblclick', () => v.requestFullscreen());
</script></body>
EOF
cat > "$W/fm-links.html" <<'EOF'
<!doctype html><title>fm-links</title><body style="margin:0">
<a href="fm-route.html" style="display:block;height:200px;background:#dec;font:28px sans-serif;
padding:40px">Open fm-route</a></body>
EOF
echo '<!doctype html><title>fm-route</title><h1>routed</h1>' > "$W/fm-route.html"
echo '<!doctype html><title>fm-behind</title><body style="margin:0;background:#ff0000">' > "$W/fm-behind.html"
cat > "$W/fm-popups.html" <<'EOF'
<!doctype html><title>fm-popups</title><body style="margin:0;font:28px sans-serif">
<a href="fm-route.html?b=1" target="_blank" style="display:block;height:150px;background:#dec;padding:40px;box-sizing:border-box">target=_blank</a>
<a href="#" onclick="window.open('fm-route.html?w=1');return false" style="display:block;height:150px;background:#cde;padding:40px;box-sizing:border-box">window.open</a>
<a href="#" onclick="window.open('fm-route.html?p=1','p','popup,width=500,height=400');return false" style="display:block;height:150px;background:#edc;padding:40px;box-sizing:border-box">popup window</a>
</body>
EOF
echo '<!doctype html><title>fm-redirect</title><meta http-equiv="refresh" content="0;url=fm-route.html?r=1">' > "$W/fm-redirect.html"
cat > "$W/fm-login.html" <<'EOF'
<!doctype html><title>fm-login</title><body style="margin:0;font:24px sans-serif;padding:40px">
<form action="fm-route.html" method="get"><input name="u" autocomplete="username" autofocus style="font:24px sans-serif">
<input name="p" type="password" autocomplete="current-password" style="font:24px sans-serif"><button>Sign in</button></form></body>
EOF
cat > "$W/fm-upload.html" <<'EOF'
<!doctype html><title>fm-upload</title><body style="margin:0">
<input id=f type=file style="display:none" onchange="document.title='picked-'+this.files.length">
<button style="display:block;width:100%;height:200px;font:28px sans-serif" onclick="f.click()">Choose file</button></body>
EOF
echo '<!doctype html><title>fm-hover</title><body style="margin:0;background:#fe9;height:100vh">hover</body>' > "$W/fm-hover.html"
FM_EXT="$TMPROOT/fixtures/extension"
if bash "$FM/make_fm_fixtures.sh" "$W" "$FM_EXT" > "$RUN/logs/fm-fixtures.log" 2>&1; then
  check ok "full-mode pages and test extension written (fm-*.html)"
else
  check FAIL "make_fm_fixtures.sh failed"
fi

python3 "$XEN/chromium/xn_slow_server.py" $PORT "$W" > "$RUN/logs/server.log" 2>&1 &
SERVER=$!
python3 "$FM/fm_server.py" $FM_PORT > "$RUN/logs/fm-server.log" 2>&1 &
SERVER2=$!
sleep 1
for pg in fm-find.html fm-video.html xn-audio.html xenon-test.bin; do
  curl -fsS -o /dev/null "http://127.0.0.1:$PORT/$pg" && check ok "server serves $pg" || check FAIL "server does not serve $pg"
done
for pg in cookie/get doc.pdf redirect; do
  curl -sS -o /dev/null "http://127.0.0.1:$FM_PORT/$pg" && check ok "second server serves $pg" || check FAIL "second server does not serve $pg"
done
BASE="http://127.0.0.1:$PORT/"

export DRY DRIVER APP RUN TMPROOT INPUT_LOG BASE CDP_PORT BUILD_KIND THRESHOLDS FM_EXT

if printf '%s\n' "${CHECKS[@]}" | grep -q '^FAIL'; then
  echo "preflight failed"; PREFLIGHT_FAIL=1
else
  PREFLIGHT_FAIL=0
fi

# ------------------------------------------------------------- run
if [ -z "$DRY" ] && [ $PREFLIGHT_FAIL -eq 0 ]; then
  caffeinate -dimsu -w $$ & CAFF=$!
  appearance_snapshot "$RUN/appearance.before"
  RUNNER=$$
  ( sleep "$RUN_TIMEOUT"; echo "RUN TIMEOUT" > "$RUN/ABORT"
    pkill -9 -f -- "--user-data-dir=$TMPROOT"; kill -TERM "$RUNNER" ) & WATCHDOG=$!

  # Warm-up: the first exec of a newly written app bundle (a fresh link, or
  # just a clone of it) stalls about 1.2 s in the kernel before dyld runs its
  # first instruction (`sample` shows the main thread at _dyld_start for the
  # whole stall; a second launch of the same file: ~350 ms). No app code runs
  # then, and a user pays it once per installed binary. day-launch measures a
  # cold *profile* start (STARTUP_COLD_WINDOW_MS), so the binary runs once
  # here: background launch on the Testing Display, no input, killed once its
  # window is up. Its time is logged, not judged.
  WARM="$TMPROOT/prof-warmup"; mkdir -p "$WARM"
  echo '{"browser":{"confirm_to_quit":false}}' > "$WARM/Local State"
  printf '%s\treal\tlaunch\twarm-up %s (no input)\tpid=0\n' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$APP" >> "$INPUT_LOG"
  open -g -n "$APP" --args --user-data-dir="$WARM" --use-mock-keychain --no-first-run \
    --no-default-browser-check --disable-background-networking --disable-component-update \
    --window-position="$((DISP_X + 80)),$((DISP_Y + 60))" --window-size=1200,800 \
    --xenon-perf-log="$RUN/warmup-perf.log" about:blank
  for _ in $(seq 1 400); do grep -q '"startup"' "$RUN/warmup-perf.log" 2>/dev/null && break; sleep 0.05; done
  WARM_MS=$(sed -n 's/.*"event":"startup","ms":\([0-9.]*\).*/\1/p' "$RUN/warmup-perf.log" 2>/dev/null | head -1)
  sleep 1
  pkill -TERM -f -- "--user-data-dir=$WARM" 2>/dev/null; sleep 2
  pkill -9 -f -- "--user-data-dir=$WARM" 2>/dev/null
  check ok "warm-up launch: first exec of this binary, process start -> window ${WARM_MS:-?} ms (not judged)"
fi

start_recorder() { # rolling short chunks of the Testing Display region; kept only on failure
  [ -n "$DRY" ] && return 0
  # XN_FULLMODE_VIDEO=0: no video. On macOS 26 `screencapture -v` puts a
  # layer-1499 window over every display (it dims them and blocks the
  # driver's own-window check); failure screenshots still work.
  [ "${XN_FULLMODE_VIDEO:-1}" = 0 ] && return 0
  local dir="$RUN/video/$1"; mkdir -p "$dir"
  ( i=0; while :; do
      screencapture -x -v -V "$FAIL_VIDEO_SECONDS" -R"$DISP_X,$DISP_Y,$DISP_W,$DISP_H" "$dir/chunk-$i.mov" >/dev/null 2>&1
      i=$((i + 1)); ls -t "$dir"/chunk-*.mov 2>/dev/null | tail -n +3 | xargs rm -f
    done ) & RECORDER=$!
}

RESULTS=()
echo; echo "Scenarios$( [ -n "$DRY" ] && echo " (dry: planned and validated, nothing sent)")"
if [ $PREFLIGHT_FAIL -eq 0 ]; then
while IFS='|' read -r name area desc; do
  [ -f "$RUN/ABORT" ] && { RESULTS+=("$name|$area|ABORTED|run timeout|0"); continue; }
  limit=$SCENARIO_TIMEOUT
  case "$name" in
    soak) limit=$SOAK_TIMEOUT ;;
    tab-many|tab-auto-archive|set-*|menu-*|tour-*|welcome-*|stress-*|nav-long-url) limit=$LONG_TIMEOUT ;;
  esac
  [ -n "$DRY" ] && limit=120
  start_recorder "$name"
  t0=$(date +%s)
  timeout -k 10 "$limit" env SCEN="$name" bash "$FM/scenarios.sh" run "$name" > "$RUN/logs/$name.log" 2>&1
  rc=$?
  secs=$(( $(date +%s) - t0 ))
  stop_recorder
  case $rc in
    0) st=PASS; [ -n "$DRY" ] && st=PLANNED ;;
    77) st=SKIP ;;
    124|137) st=TIMEOUT ;;
    *) st=FAIL ;;
  esac
  # The reason is the scenario's own FAIL / SKIP line, never driver chatter.
  why=$(grep -E '^\[.*\] (FAIL|SKIP):' "$RUN/logs/$name.log" | tail -1 | sed 's/^\[[^]]*\] //')
  [ -z "$why" ] && why=$(sed -n -E 's/^(FAIL|SKIP) //p' "$RUN/scen-$name.result" 2>/dev/null | tail -1)
  [ "$st" = TIMEOUT ] && why="no result within $limit s${why:+ ($why)}"
  [ -z "$why" ] && [ "$st" = FAIL ] &&
    why="exit $rc without a FAIL line: $(grep -v '^xn_driver: display' "$RUN/logs/$name.log" | tail -2 | tr '\n|' '  ')"
  if [ -z "$DRY" ]; then
    if [ "$st" = FAIL ] || [ "$st" = TIMEOUT ]; then
      screencapture -x -R"$DISP_X,$DISP_Y,$DISP_W,$DISP_H" "$RUN/shots/$name-failure.png"
    else
      rm -rf "$RUN/video/$name"
    fi
    kill_browsers; restore_appearance
  fi
  printf '  %-8s %-22s %4ss  %s\n' "$st" "$name" "$secs" "$why"
  RESULTS+=("$name|$area|$st|$why|$secs")
done <<< "$SCENARIOS"
fi

# Every input line must be dry in a dry run.
INPUTS=$(grep -c . "$INPUT_LOG")
if [ -n "$DRY" ]; then
  REAL=$(cut -f2 "$INPUT_LOG" | grep -c '^real$')
  [ "$REAL" -eq 0 ] && check ok "input log: $INPUTS planned lines, 0 real events" || check FAIL "input log has $REAL real events"
  pgrep -f -- "--user-data-dir=$TMPROOT" >/dev/null && check FAIL "a browser was launched" || check ok "no browser launched"
fi

# ------------------------------------------------------------- report
if [ -n "$DRY" ]; then
  REPORT="$TMPROOT/fullmode-dryrun-$STAMP.md"; ASSETS="$TMPROOT/report-assets"
else
  REPORT="$REPO/docs/xenon-verify/fullmode-$STAMP.md"; ASSETS="$REPO/docs/xenon-verify/fullmode-$STAMP"
  [ -e "$REPORT" ] && { REPORT="${REPORT%.md}-$(date +%H%M).md"; ASSETS="$ASSETS-$(date +%H%M)"; }
fi
mkdir -p "$ASSETS"
pass=0; fail=0; other=0
for r in ${RESULTS[@]+"${RESULTS[@]}"}; do
  case "$(echo "$r" | cut -d'|' -f3)" in PASS|PLANNED) pass=$((pass+1));; FAIL|TIMEOUT|ABORTED) fail=$((fail+1));; *) other=$((other+1));; esac
done
{
  echo "# Xenon full mode: $STAMP$( [ -n "$DRY" ] && echo " (dry run)")"
  echo
  echo "- App: \`$APP\` ($BUILD_KIND thresholds, \`testdata/fullmode/thresholds.env\`)"
  echo "- Display: \"$DISPLAY_NAME\" ${DISP_X:-?},${DISP_Y:-?} ${DISP_W:-?}x${DISP_H:-?}"
  echo "- Runner: \`testdata/run_fullmode.sh$( [ -n "$DRY" ] && echo " --dry-run")\`, driver \`testdata/fullmode/xn_driver.swift\`"
  echo "- Result: $pass $( [ -n "$DRY" ] && echo planned || echo passed ), $fail failed, $other skipped; $INPUTS input log lines"
  echo
  echo "## Preflight"
  echo
  for c in "${CHECKS[@]}"; do echo "- ${c%%|*}: ${c#*|}"; done
  echo
  echo "## Scenarios"
  echo
  echo "| Scenario | Area | Result | Time (s) | Note |"
  echo "|---|---|---|---|---|"
  for r in ${RESULTS[@]+"${RESULTS[@]}"}; do
    IFS='|' read -r n a s w t <<< "$r"
    note="$w"
    if [ -z "$DRY" ] && { [ "$s" = FAIL ] || [ "$s" = TIMEOUT ]; }; then
      cp "$RUN/shots/$n-failure.png" "$ASSETS/" 2>/dev/null && note="$note ![]($(basename "$ASSETS")/$n-failure.png)"
      for v in "$RUN/video/$n"/chunk-*.mov; do [ -f "$v" ] && cp "$v" "$ASSETS/$n-$(basename "$v")" &&
        note="$note [video]($(basename "$ASSETS")/$n-$(basename "$v"))"; done
    fi
    echo "| $n | $a | $s | $t | $note |"
  done
  echo
  echo "## Measured (vs threshold)"
  echo
  if [ -s "$RUN/metrics.tsv" ]; then
    echo "| Scenario | Metric | Value | Unit | Limit |"
    echo "|---|---|---|---|---|"
    awk -F'\t' '{printf "| %s | %s | %s | %s | %s |\n", $1, $2, $3, $4, $5}' "$RUN/metrics.tsv"
  else
    echo "None$( [ -n "$DRY" ] && echo " (dry run measures nothing)")."
  fi
  echo
  echo "Input log: \`$INPUT_LOG\` (kept with the run folder \`$TMPROOT\`)."
} > "$REPORT"
cp "$INPUT_LOG" "$ASSETS/input.log" 2>/dev/null
# Reports are public: write the home folder as ~.
sed -i '' "s#$HOME#~#g" "$REPORT"
[ -f "$ASSETS/input.log" ] && sed -i '' "s#$HOME#~#g" "$ASSETS/input.log"
# Trend file across runs (quiet-mode perf phases append to the same file).
if [ -z "$DRY" ] && [ -s "$RUN/metrics.tsv" ]; then
  HIST="$REPO/docs/xenon-verify/perf-history.tsv"
  [ -f "$HIST" ] || printf 'date\tmode\tbuild\tscenario\tmetric\tvalue\tunit\tlimit\n' > "$HIST"
  awk -F'\t' -v d="$(date +%Y-%m-%dT%H:%M)" -v b="$BUILD_KIND" \
    '{printf "%s\tfull\t%s\t%s\t%s\t%s\t%s\t%s\n", d, b, $1, $2, $3, $4, $5}' "$RUN/metrics.tsv" >> "$HIST"
fi
rmdir "$ASSETS" 2>/dev/null
echo
echo "Report: $REPORT"
[ $PREFLIGHT_FAIL -eq 0 ] && [ $fail -eq 0 ] && ! printf '%s\n' "${CHECKS[@]}" | grep -q '^FAIL'
