#!/bin/bash
# Builds the Xenon UI as a standalone AppKit app (no Chromium needed).
#
#   ./build.sh            -> out/Xenon.app
#   ./build.sh run [args] -> build, then launch with args
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
XENON="$(dirname "$HERE")"
SRC_ROOT="$(cd "$XENON/../../../../.." && pwd)"   # build/src
# Run from the repo's src/ (not through the link in the tree): use build/src.
[ -d "$SRC_ROOT/chrome" ] || SRC_ROOT="$(cd "$XENON/../build/src" && pwd)"
NAME=Xenon
SOURCES=("$XENON"/xn_*.mm "$HERE/xn_mock_engine.mm")
HEADERS=("$XENON"/*.{h,inc} "$HERE"/*.h)
if [[ "${1:-}" == --gallery ]]; then
  shift
  NAME=XenonGallery
  SOURCES+=("$HERE/gallery/xn_gallery.mm")
  OUT="${OUT_DIR:-$HERE/gallery/out}"
else
  SOURCES+=("$HERE/xn_ui_tests.mm" "$HERE/main.mm")
  HEADERS+=("$HERE"/*.inc "$XENON/testdata/xn_test_capture.h")
  OUT="${OUT_DIR:-$HERE/out}"
fi
APP="$OUT/$NAME.app"
BIN="$APP/Contents/MacOS/$NAME"
mkdir -p "$OUT/obj" "$APP/Contents/MacOS"

min_os="$(plutil -extract LSMinimumSystemVersion raw "$HERE/Info.plist")"
CFLAGS=(
  -x objective-c++ -std=c++20 -fobjc-arc -fmodules -fcxx-modules
  -Wall -Wextra -Werror -Wno-unused-parameter -Wunguarded-availability
  -I "$SRC_ROOT"
  -g -O1
)

# Compare shared headers once, outside the object loop. Keep separate
# app manifests so a removed source or header also triggers a rebuild.
inputs="$OUT/obj/$NAME.inputs"
if ! printf '%s\n' "${SOURCES[@]}" "${HEADERS[@]}" | cmp -s - "$inputs"; then
  printf '%s\n' "${SOURCES[@]}" "${HEADERS[@]}" > "$inputs"
fi
latest="$0"
for path in "$HERE/Info.plist" "$inputs" "${HEADERS[@]}"; do
  if [[ "$path" -nt "$latest" ]]; then latest="$path"; fi
done

OBJS=()
link=0
for src in "${SOURCES[@]}"; do
  file=${src##*/}
  obj="$OUT/obj/${file%.*}.o"
  if [[ ! -f "$obj" || "$src" -nt "$obj" || "$latest" -nt "$obj" ]]; then
    echo "  CXX $file"
    target=$min_os
    # Only the test harness uses CGWindowListCreateImageFromArray, obsoleted
    # for deployment targets >= 15. The app still links with its real minimum.
    if [[ "$file" == xn_ui_tests.mm ]]; then target=14.0; fi
    xcrun clang++ "${CFLAGS[@]}" "-mmacosx-version-min=$target" -c "$src" -o "$obj"
  fi
  OBJS+=("$obj")
  if [[ "$obj" -nt "$BIN" ]]; then link=1; fi
done

plist="$APP/Contents/Info.plist"
if [[ "$link" == 1 || ! -f "$BIN" || ! -f "$plist" || "$HERE/Info.plist" -nt "$plist" ]]; then
  echo "  LINK $NAME"
  xcrun clang++ -fobjc-arc "-mmacosx-version-min=$min_os" "${OBJS[@]}" \
    -framework AppKit -framework CoreText -framework Carbon -framework QuartzCore -framework Symbols \
    -framework UniformTypeIdentifiers -framework AVFAudio -framework AVFoundation -framework CoreMedia -o "$BIN"
  if [[ "$NAME" == XenonGallery ]]; then
    sed -e 's|<string>Xenon</string>|<string>XenonGallery</string>|g' \
        -e 's|net.lithium.xenon-ui|net.lithium.xenon-gallery|' "$HERE/Info.plist" > "$plist"
  else
    cp "$HERE/Info.plist" "$plist"
  fi
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
# The welcome's resources (fonts, sound, logos), as Chromium bundles them.
WELCOME_RES="$XENON/resources/welcome"
if [[ "$NAME" == Xenon && ( ! -d "$APP/Contents/Resources/Welcome" || -n "$(find "$WELCOME_RES" -newer "$APP/Contents/Resources/Welcome" 2>/dev/null | head -1)" ) ]]; then
  rm -rf "$APP/Contents/Resources/Welcome"
  mkdir -p "$APP/Contents/Resources"
  cp -R "$WELCOME_RES" "$APP/Contents/Resources/Welcome"
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
# The tour's page and clips, next to the welcome's files (Welcome/Tour).
TOUR_RES="$XENON/resources/tour"
if [[ "$NAME" == Xenon && -d "$TOUR_RES" && ( ! -d "$APP/Contents/Resources/Welcome/Tour" || -n "$(find "$TOUR_RES" -newer "$APP/Contents/Resources/Welcome/Tour" 2>/dev/null | head -1)" ) ]]; then
  rm -rf "$APP/Contents/Resources/Welcome/Tour"
  mkdir -p "$APP/Contents/Resources/Welcome"
  cp -R "$TOUR_RES" "$APP/Contents/Resources/Welcome/Tour"
  codesign --force --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "Built $APP"

if [[ "${1:-}" == "run" ]]; then
  shift
  pkill -f "$BIN" 2>/dev/null || true
  if [[ "$NAME" == XenonGallery && "${XN_GALLERY_TESTING_DISPLAY:-}" == 1 ]]; then
    open -g -n --env XN_GALLERY_TESTING_DISPLAY=1 "$APP" --args "$@"
  else
    open -n "$APP" --args "$@"
  fi
fi
