#!/bin/bash
# Xenon vs stock Helium benchmark driver. Background launches only, fresh
# /tmp profiles, mock keychain. Never touches /Applications or other instances.
#   xn_bench.sh <Helium.app> <out-dir> [runs]
# Writes <out-dir>/{xenon,stock}-*.log; summarise with xn_bench_summary.py.
set -u
APP="${1:?Helium.app}"; OUT="${2:?out dir}"; RUNS="${3:-5}"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT/site"; [ -n "${ONLY_FULL:-}" ] && rm -f "$OUT"/*-full-*.log || rm -f "$OUT"/*.log
python3 - "$OUT/site" <<'PY'
import sys, random
d = sys.argv[1]
random.seed(1)
rows = "".join(
    f'<div class="r{i%7}" style="padding:{i%5}px"><span>item {i}</span> <b>{"lorem ipsum "*(i%6)}</b>'
    f'<i style="color:#{random.randrange(0x1000000):06x}">x</i></div>' for i in range(6000))
open(d + "/heavy.html", "w").write(
    "<!doctype html><title>heavy</title><style>" +
    "".join(f".r{i}{{border-bottom:1px solid #ddd;font:{10+i}px sans-serif;display:flex;gap:{i}px}}" for i in range(7)) +
    "</style><body>" + rows +
    "<script>let s=0;for(let i=0;i<15;i++){const e=document.createElement('div');e.textContent=i;document.body.appendChild(e);s+=document.body.offsetHeight}document.title='heavy'+s</script>")
open(d + "/light.html", "w").write("<!doctype html><title>light</title><h1>light</h1><p>hello</p>")
PY
python3 -m http.server 8801 --bind 127.0.0.1 --directory "$OUT/site" >/dev/null 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null' EXIT
sleep 1
BASE=http://127.0.0.1:8801/
BIN="$APP/Contents/MacOS/$(ls "$APP/Contents/MacOS" | head -1)"
COMMON="--use-mock-keychain --no-first-run --no-default-browser-check --disable-backgrounding-occluded-windows"

launch() {  # mode profile log phases [extra...]
  local mode=$1 prof=$2 log=$3 phases=$4; shift 4
  local feat=""; [ "$mode" = stock ] && feat="--disable-features=XenonUI"
  open -g -n "$APP" --stderr "$log" --args --user-data-dir="$prof" $COMMON $feat \
    --xenon-selftest=bench --xenon-bench-base=$BASE --xenon-bench-phases=$phases "$@" ${BASE}light.html
}
wait_exit() {  # profile
  for _ in $(seq 1 1800); do pgrep -f "user-data-dir=$1" >/dev/null || return 0; sleep 0.5; done
  pkill -f "user-data-dir=$1"
}

for mode in xenon stock; do
  # Startup: fresh profile, then the same profile again (warm).
  [ -n "${ONLY_FULL:-}" ] || for i in $(seq 1 "$RUNS"); do
    P=/tmp/xenon-bench-$mode-$i; rm -rf "$P"
    launch $mode "$P" "$OUT/$mode-startup-cold-$i.log" startup; wait_exit "$P"
    launch $mode "$P" "$OUT/$mode-startup-warm-$i.log" startup; wait_exit "$P"
    rm -rf "$P"
  done
  # Everything else in one process per run.
  for i in $(seq 1 2); do
    P=/tmp/xenon-bench-$mode-full-$i; rm -rf "$P"
    launch $mode "$P" "$OUT/$mode-full-$i.log" startup,load,newtab,switch,sidebar \
      --xenon-bench-public=${PUBLIC:-}
    wait_exit "$P"; rm -rf "$P"
  done
done
