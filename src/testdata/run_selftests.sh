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
APP="${APP:-$SRC/out/Default/Xenon.app}"   # APP=.../out/Release/Xenon.app for a release build
FIX="${FIX:-/tmp/xenon-fixtures}"
PORT=8799
BASE="http://127.0.0.1:$PORT/"
bash "$HERE/make_fixtures.sh" "$FIX" >/dev/null
mkdir -p "$FIX/logs"
if lsof -nP -iTCP:$PORT -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $PORT busy (stale fixture server?); kill it and rerun" >&2; exit 2
fi
python3 "$HERE/../chromium/xn_slow_server.py" $PORT "$FIX/www" &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
sleep 1

# Strict: every window must open on the test display. XN_EXTRA_ARGS must carry
# --window-position/--window-size inside that display's frame.
case "${XN_EXTRA_ARGS:-}" in *--window-position=*) ;; *)
  echo "set XN_EXTRA_ARGS=\"--window-position=X,Y --window-size=W,H\" inside the test display" >&2; exit 2;; esac

FS_FEATURES=RWHVMacHasFocusReturnsFalseForNonKeyWindow,SuppressFullscreenFromUnfocusedView
EXTS="$FIX/ext/test,$FIX/ext/badge,$FIX/ext/spin,$FIX/ext/noicon,$FIX/ext/disabled"

run() { # phase, extra args...
  local ph=$1; shift
  local pn=$ph   # *-2 phases reuse their first phase's profile (a restart)
  case $ph in persist-2) pn=persist-1;; spaces-2) pn=spaces-1;; spaces-migrate-2) pn=spaces-migrate;; esac
  local prof="/tmp/xenon-prof-$pn" log="$FIX/logs/$ph.log"
  [ "$pn" = "$ph" ] && rm -rf "$prof"
  if [ "$ph" = spaces-migrate ]; then
    # A user data dir from before Spaces were profiles: three spaces in
    # Default's Xenon State.
    mkdir -p "$prof/Default"
    cp "$HERE/legacy-spaces-state.json" "$prof/Default/Xenon State"
  fi
  rm -rf /tmp/xenon-selftest
  : > "$log"
  local sel=--xenon-selftest=$ph
  [ "$ph" = full ] && sel=--xenon-selftest=/tmp/xenon-selftest
  timeout 600 open -g -n -W "$APP" --stderr "$log" --args --user-data-dir="$prof" \
    --use-mock-keychain --no-first-run --no-default-browser-check \
    --disable-backgrounding-occluded-windows ${XN_EXTRA_ARGS:-} --xenon-selftest-screen="${XN_TEST_SCREEN:-Testing Display}" "$sel" "$@" about:blank
  printf '%-12s PASS=%s FAIL=%s\n' "$ph" \
    "$(grep -c 'XENON-SELFTEST.*PASS' "$log")" \
    "$(grep 'XENON-SELFTEST' "$log" | grep -c 'FAIL')"
  grep 'XENON-SELFTEST' "$log" | grep 'FAIL' | head -10
}

PHASES=("$@")
[ ${#PHASES[@]} -eq 0 ] && PHASES=(full windows ${XN_FULLSCREEN:+fullscreen} app appearance loading prompts find \
  settings media crosswindow customize persist-1 persist-2 favorites archive permissions empty delspace pathfinder profiles shortcuts \
  text spaces-1 spaces-2 spaces-migrate spaces-migrate-2 shared shared-close shared-fs shared-frames shared-pointer shared-slide)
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
    appearance|loading|prompts|pathfinder|media) run $ph --xenon-selftest-page-base=$BASE ;;
    spaces-1|spaces-migrate|spaces-migrate-2)
      run $ph --profile-directory=Default --xenon-selftest-page-base=$BASE ;;
    spaces-2) run $ph --xenon-selftest-page-base=$BASE ;;   # Chromium picks the profile
    # One native window for every Space (XNWindowHost).
    shared|shared-close|shared-fs|shared-frames|shared-pointer|shared-slide)
      run $ph --profile-directory=Default --xenon-selftest-page-base=$BASE \
        --load-extension="$EXTS" \
        --disable-features=DisableLoadExtensionCommandLineSwitch ;;
    persist-2) run persist-2 --restore-last-session --xenon-selftest-favicon-url=${BASE}fav.html ;;
    persist-1|favorites) run $ph --profile-directory=Default --xenon-selftest-favicon-url=${BASE}fav.html ;;
    archive) run archive --archive-after=5 ;;
    *) run $ph ;;
  esac
done
