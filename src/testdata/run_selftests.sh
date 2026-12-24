#!/bin/bash
# Runs every Xenon `--xenon-selftest` phase against out/Default/Xenon.app,
# each in a throw-away profile, launched with `open -g -n -W` (background,
# never activated). Needs `he build` done. Usage:
#   run_selftests.sh [phase ...]    (default: all phases)
# Fixtures: regenerated into $FIX (default /tmp/xenon-fixtures) every run, and
# served on 127.0.0.1:8799 by xn_slow_server.py for the duration of the run.
# Results: $FIX/logs/<phase>.log, summary on stdout.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${SRC:-$(cd "$HERE/../../../../../.." && pwd)}"   # build/src
# Run from the repo's src/ (not through the link in the tree): use build/src.
[ -d "$SRC/chrome" ] || SRC="$(cd "$HERE/../../build/src" && pwd)"
APP="${APP:-$SRC/out/Default/Xenon.app}"   # APP=build/release-tree/build/src/out/Default/Xenon.app for a release build
FIX="${FIX:-/tmp/xenon-fixtures}"
PORT=8799
BASE="http://127.0.0.1:$PORT/"
bash "$HERE/make_fixtures.sh" "$FIX" >/dev/null
mkdir -p "$FIX/logs"
if lsof -nP -iTCP:$PORT -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $PORT busy (stale fixture server?); kill it and rerun" >&2; exit 2
fi
# Phase T: xn_day_server.py = xn_slow_server.py + /day/* routes (+ TLS on $HTTPS_PORT
# with a throw-away self-signed certificate when openssl is there).
HTTPS_PORT=8800; TLS=()
if openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=127.0.0.1 -days 2 \
     -keyout "$FIX/tls-key.pem" -out "$FIX/tls-cert.pem" >/dev/null 2>&1; then
  TLS=($HTTPS_PORT "$FIX/tls-cert.pem" "$FIX/tls-key.pem")
fi
python3 "$HERE/xn_day_server.py" $PORT "$FIX/www" ${TLS[@]+"${TLS[@]}"} &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
sleep 1

# Strict: every window must open on the test display. XN_EXTRA_ARGS must carry
# --window-position/--window-size inside that display's frame.
case "${XN_EXTRA_ARGS:-}" in *--window-position=*) ;; *)
  echo "set XN_EXTRA_ARGS=\"--window-position=X,Y --window-size=W,H\" inside the test display" >&2; exit 2;; esac

FS_FEATURES=RWHVMacHasFocusReturnsFalseForNonKeyWindow,SuppressFullscreenFromUnfocusedView
EXTS="$FIX/ext/test,$FIX/ext/badge,$FIX/ext/spin,$FIX/ext/noicon,$FIX/ext/disabled"

status=0
run() { # phase, extra args...
  local ph=$1; shift
  local pn=$ph   # *-2 phases reuse their first phase's profile (a restart)
  case $ph in persist-2) pn=persist-1;; spaces-2) pn=spaces-1;; spaces-migrate-2) pn=spaces-migrate;;
    browser-import-restart) pn=browser-import;;
    settings-persist-2) pn=settings-persist-1;;
    datasafety-kill-2) pn=datasafety-kill-1;; datasafety-purge-2) pn=datasafety-purge-1;;
    shell-2) pn=shell-1;; esac
  local prof="/tmp/xenon-prof-$pn" log="$FIX/logs/$ph.log"
  [ "$pn" = "$ph" ] && rm -rf "$prof"
  if [ "$ph" = spaces-migrate ]; then
    # A phase F user data dir: three Spaces sharing the Default profile, their
    # records in Default's Xenon State.
    mkdir -p "$prof/Default"
    cp "$HERE/phase-f-local-state.json" "$prof/Local State"
    cp "$HERE/phase-f-state.json" "$prof/Default/Xenon State"
  fi
  if [ "$ph" = shell-migrate ]; then
    mkdir -p "$prof"
    # Local State from before the Xenon Shell State file: sidebar hidden, no peek.
    printf '{"xenon":{"browser_sidebar_visible":false,"browser_sidebar_peek":false}}' > "$prof/Local State"
  fi
  if [ "$ph" = datasafety-corrupt ]; then
    # An unreadable Xenon State (truncated JSON plus binary noise).
    mkdir -p "$prof/Default"
    { printf '{"version": 3, "spaces": [{"id": 1, "name": "Ho'; head -c 512 /dev/urandom; } \
      > "$prof/Default/Xenon State"
  fi
  rm -rf /tmp/xenon-selftest
  : > "$log"
  local sel=--xenon-selftest=$ph
  [ "$ph" = full ] && sel=--xenon-selftest=/tmp/xenon-selftest
  local limit=600
  [ "$ph" = soak ] && limit=$(( ${XN_SOAK_MIN:-30} * 60 + 600 ))
  timeout $limit open -g -n -W "$APP" --stderr "$log" --args --user-data-dir="$prof" \
    --use-mock-keychain --no-first-run --no-default-browser-check \
    --disable-backgrounding-occluded-windows ${XN_EXTRA_ARGS:-} --xenon-selftest-screen="${XN_TEST_SCREEN:-Testing Display}" "$sel" "$@" about:blank
  local failures
  failures=$(grep -c 'XENON-SELFTEST FAIL:' "$log")
  printf '%-12s PASS=%s FAIL=%s GAP=%s\n' "$ph" \
    "$(grep -c 'XENON-SELFTEST PASS:' "$log")" "$failures" \
    "$(grep -c 'XENON-SELFTEST # GAP:' "$log")"
  if [ "$failures" -gt 0 ]; then
    grep -m 10 'XENON-SELFTEST FAIL:' "$log"
    status=1
  fi
  # A crash or timeout can truncate a log before its first failed assertion.
  local end='^XENON-SELFTEST # [0-9]+ assertions, [0-9]+ failed$'
  [ "$ph" = datasafety-kill-1 ] && end='^XENON-SELFTEST # kill-1: SIGKILL now$'
  if ! grep -Eq "$end" "$log"; then
    echo "$ph incomplete; see $log" >&2
    status=1
  fi
}

PHASES=("$@")
[ ${#PHASES[@]} -eq 0 ] && PHASES=(full windows ${XN_FULLSCREEN:+fullscreen} app appearance loading prompts find \
  settings browser-import browser-import-restart media crosswindow customize persist-1 persist-2 favorites archive permissions external-protocol pepc peek extension-install empty delspace pathfinder profiles shortcuts tab-switcher \
  text spaces-1 spaces-2 spaces-migrate spaces-migrate-2 shared shared-close close-procs shared-fs shared-frames shared-pointer shared-slide \
  shell-1 shell-2 shell-migrate tour welcome \
  tabs-extra spaces-extra nav pagefeat downloads window-extra settings-persist-1 settings-persist-2 perf
  datasafety-kill-1 datasafety-kill-2 datasafety-corrupt datasafety-purge-1 datasafety-purge-2 \
  gaps gaps-corrupt helium-compat)
# Opt-in only (named on the command line): soak (XN_SOAK_MIN, default 30 min),
# tabs-crash (real chrome://crash), bench, onscreen, ubo, fullscreen, helium-ui
# (stock Helium chrome must not be drawn; prints XENON-HELIUMUI lines).
REPO="${REPO:-$(cd "$SRC/../.." && pwd)}"   # the xenon repo
THRESHOLDS="$REPO/testdata/fullmode/thresholds.env"
PERF_COL=$(python3 "$HERE/xn_perf_report.py" --build-kind "$APP") || exit 2
PERF_ARGS=(--xenon-selftest-page-base=$BASE --xenon-perf-thresholds="$THRESHOLDS" --xenon-perf-column=$PERF_COL)
for ph in "${PHASES[@]}"; do
  case $ph in
    full) run full --load-extension="$EXTS" \
            --disable-features=DisableLoadExtensionCommandLineSwitch \
            --xenon-selftest-download-url=${BASE}xenon-test.bin \
            --xenon-selftest-favicon-url=${BASE}fav.html \
            --xenon-selftest-autocomplete-base=$BASE --xenon-selftest-page-base=$BASE ;;
    # Fullscreen scenarios switch macOS Spaces on screen: only with XN_FULLSCREEN=1.
    windows) run windows --xenon-selftest-page-base=$BASE ${XN_FULLSCREEN:+--xenon-selftest-fullscreen} \
               --load-extension="$EXTS" \
               --disable-features=DisableLoadExtensionCommandLineSwitch,$FS_FEATURES ;;
    fullscreen) run fullscreen --xenon-selftest-page-base=$BASE --disable-features=$FS_FEATURES ;;
    app) run app --app=${BASE}xn-app.html ;;
    appearance|loading|prompts|pathfinder|media|peek|helium-ui|welcome|external-protocol) run $ph --xenon-selftest-page-base=$BASE ;;
    # The page embedded permission element (<usermedia type=camera>): fake
    # capture devices, never a real camera; macOS permission faked in-process.
    pepc) run pepc --xenon-selftest-page-base=$BASE --use-fake-device-for-media-stream \
            --enable-blink-features=UserMediaElementLegacy ;;
    spaces-1|spaces-migrate|spaces-migrate-2)
      run $ph --profile-directory=Default --xenon-selftest-page-base=$BASE ;;
    spaces-2) run $ph --xenon-selftest-page-base=$BASE ;;   # Chromium picks the profile
    # The window's shell state (XNShellState); -2 is the restart.
    shell-1|shell-2|shell-migrate) run $ph --profile-directory=Default ;;
    # One native window for every Space (XNWindowHost).
    shared|shared-close|close-procs|shared-fs|shared-frames|shared-pointer|shared-slide|tab-switcher|popover-click|tour)
      run $ph --profile-directory=Default --xenon-selftest-page-base=$BASE \
        --load-extension="$EXTS" \
        --disable-features=DisableLoadExtensionCommandLineSwitch ;;
    persist-2) run persist-2 --restore-last-session --xenon-selftest-favicon-url=${BASE}fav.html ;;
    persist-1|favorites) run $ph --profile-directory=Default --xenon-selftest-favicon-url=${BASE}fav.html ;;
    archive) run archive --archive-after=5 ;;
    # Phase T (chromium/xn_selftest_day.inc).
    nav) run nav --xenon-selftest-page-base=$BASE ${TLS:+--xenon-selftest-https-base=https://127.0.0.1:$HTTPS_PORT/} ;;
    gaps|gaps-corrupt|helium-compat|tabs-extra|tabs-crash|spaces-extra|pagefeat|downloads|window-extra|datasafety-purge-1|datasafety-purge-2)
      run $ph --xenon-selftest-page-base=$BASE ;;
    settings-persist-1|settings-persist-2|datasafety-kill-1|datasafety-kill-2|datasafety-corrupt)
      run $ph --profile-directory=Default --xenon-selftest-page-base=$BASE ;;
    perf) run perf "${PERF_ARGS[@]}"
          python3 "$HERE/xn_perf_report.py" "$FIX/logs/perf.log" "$REPO/docs/xenon-verify" "$APP" perf ;;
    soak) run soak "${PERF_ARGS[@]}" --xenon-soak-minutes="${XN_SOAK_MIN:-30}"
          python3 "$HERE/xn_perf_report.py" "$FIX/logs/soak.log" "$REPO/docs/xenon-verify" "$APP" soak ;;
    *) run $ph ;;
  esac
done
exit "$status"
