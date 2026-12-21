#!/bin/bash
# On-screen verification: runs `--xenon-selftest=onscreen` against
# out/Default/Xenon.app in a throw-away profile, launched with `open -g -n`
# (background, never activated). The window is ordered back on the built-in
# display (default "Testing Display", XN_TEST_SCREEN) and captured by CGWindowID with `screencapture -x -o -l`; no clicks,
# no cursor, no system appearance change (light/dark via NSWindow.appearance).
# PNGs: /tmp/xenon-onscreen/*.png, log: /tmp/xenon-onscreen.log.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${SRC:-$(cd "$HERE/../../../../../.." && pwd)}"
# Run from the repo's src/ (not through the link in the tree): use helium/build/src.
[ -d "$SRC/chrome" ] || SRC="$(cd "$HERE/../../helium/build/src" && pwd)"
APP="$SRC/out/Default/Xenon.app"
PROF=/tmp/xenon-onscreen-profile
rm -rf "$PROF"
: > /tmp/xenon-onscreen.log
timeout 300 open -g -n -W "$APP" --stderr /tmp/xenon-onscreen.log --args \
  --user-data-dir="$PROF" --use-mock-keychain --no-first-run --no-default-browser-check \
  --disable-backgrounding-occluded-windows --xenon-selftest-screen="${XN_TEST_SCREEN:-Testing Display}" ${XN_EXTRA_ARGS:-} --xenon-selftest=onscreen about:blank
grep 'XENON-SELFTEST' /tmp/xenon-onscreen.log | grep -v ' PASS' | head -80
