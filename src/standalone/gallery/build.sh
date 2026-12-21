#!/bin/bash
# Builds the Xenon element gallery: every element outside the main window
# chrome, hosted live from the real Xenon sources (same files as
# ../build.sh) and the mock engine.
#
#   ./build.sh            -> out/XenonGallery.app
#   ./build.sh run [args] -> build, then launch in the background (open -g -n)
#   XN_GALLERY_TESTING_DISPLAY=1 ./build.sh run   -> window on "Testing Display"
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
STANDALONE="$(dirname "$HERE")"
XENON="$(dirname "$STANDALONE")"
SRC_ROOT="$(cd "$XENON/../../../../.." && pwd)"   # helium/build/src
# Run from the repo's src/ (not through the link in the tree): use helium/build/src.
[ -d "$SRC_ROOT/chrome" ] || SRC_ROOT="$(cd "$XENON/../helium/build/src" && pwd)"
OUT="${OUT_DIR:-$HERE/out}"
APP="$OUT/XenonGallery.app"
mkdir -p "$OUT/obj" "$APP/Contents/MacOS"

# The standalone app's Xenon sources, minus its main.mm and UI tests.
SOURCES=()
while IFS= read -r line; do
  SOURCES+=("$line")
done < <(sed -n '/^SOURCES=(/,/^)/p' "$STANDALONE/build.sh" | grep -o '"\$[A-Z]*"/[a-z_]*\.mm' |
         grep -v 'xn_ui_tests.mm\|main.mm' |
         sed -e "s|\"\$XENON\"|$XENON|" -e "s|\"\$HERE\"|$STANDALONE|")
SOURCES+=("$HERE/xn_gallery.mm")

CFLAGS=(
  -x objective-c++ -std=c++20 -fobjc-arc -fmodules -fcxx-modules
  -mmacosx-version-min=14.0
  -Wall -Wextra -Werror -Wno-unused-parameter -Wunguarded-availability
  -I "$SRC_ROOT" -g -O1
)

OBJS=()
for src in "${SOURCES[@]}"; do
  obj="$OUT/obj/$(basename "${src%.*}").o"
  if [[ ! -f "$obj" || "$src" -nt "$obj" || -n "$(find "$XENON" \( -name '*.h' -o -name '*.inc' \) -newer "$obj" -print -quit)" ]]; then
    echo "  CXX $(basename "$src")"
    nice -n 10 xcrun clang++ "${CFLAGS[@]}" -c "$src" -o "$obj"
  fi
  OBJS+=("$obj")
done

echo "  LINK XenonGallery"
xcrun clang++ -fobjc-arc -mmacosx-version-min=14.0 "${OBJS[@]}" \
  -framework AppKit -framework CoreText -framework Carbon -framework QuartzCore -framework Symbols \
  -framework UniformTypeIdentifiers \
  -o "$APP/Contents/MacOS/XenonGallery"
sed -e 's|<string>Xenon</string>|<string>XenonGallery</string>|g' \
    -e 's|net.lithium.xenon-ui|net.lithium.xenon-gallery|' \
    "$STANDALONE/Info.plist" > "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"

if [[ "${1:-}" == "run" ]]; then
  shift
  pkill -f "$APP/Contents/MacOS/XenonGallery" 2>/dev/null || true
  if [[ "${XN_GALLERY_TESTING_DISPLAY:-}" == "1" ]]; then
    open -g -n --env XN_GALLERY_TESTING_DISPLAY=1 "$APP" --args "$@"
  else
    open -n "$APP" --args "$@"
  fi
fi
