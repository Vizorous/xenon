#!/bin/bash
# Builds Xenon and runs the in-process, off-screen UI self-test.
# Never touches the real desktop: no activation, no posted events, off-screen
# window. Usage: ./run_ui_tests.sh [out-dir]   (default /tmp/xenon-uitest)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-/tmp/xenon-uitest}"
# Windows go on this display (the run aborts when it is missing); set it empty
# for a run off every screen, which skips the welcome scenarios.
export XN_TEST_SCREEN="${XN_TEST_SCREEN-Testing Display}"

bash "$HERE/build.sh" || exit 2  # quilt does not keep exec bits
pkill -f "$HERE/out/Xenon.app/Contents/MacOS/Xenon" 2>/dev/null || true
sleep 0.3
rm -rf "$OUT"; mkdir -p "$OUT"

"$HERE/out/Xenon.app/Contents/MacOS/Xenon" --uitest --out="$OUT" \
  >"$OUT/results.txt" 2>"$OUT/stderr.txt" &
PID=$!
wait "$PID"
STATUS=$?
cat "$OUT/results.txt"
if [[ -s "$OUT/stderr.txt" ]]; then echo "--- stderr ---"; head -20 "$OUT/stderr.txt"; fi
echo "exit status: $STATUS (snapshots in $OUT)"
exit "$STATUS"
