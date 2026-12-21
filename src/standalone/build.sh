#!/bin/bash
# Builds the Xenon UI as a standalone AppKit app (no Chromium needed).
#
#   ./build.sh            -> out/Xenon.app
#   ./build.sh run [args] -> build, then launch with args
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
XENON="$(dirname "$HERE")"
SRC_ROOT="$(cd "$XENON/../../../../.." && pwd)"   # helium/build/src
# Run from the repo's src/ (not through the link in the tree): use helium/build/src.
[ -d "$SRC_ROOT/chrome" ] || SRC_ROOT="$(cd "$XENON/../helium/build/src" && pwd)"
OUT="${OUT_DIR:-$HERE/out}"
APP="$OUT/Xenon.app"

mkdir -p "$OUT/obj" "$APP/Contents/MacOS"

SOURCES=(
  "$XENON"/xn_theme.mm
  "$XENON"/xn_space_pattern.mm
  "$XENON"/xn_space_icon.mm
  "$XENON"/xn_icon_picker.mm
  "$XENON"/xn_space_generator.mm
  "$XENON"/xn_views.mm
  "$XENON"/xn_controls.mm
  "$XENON"/xn_pathfinder.mm
  "$XENON"/xn_pathfinder_popup.mm
  "$XENON"/xn_space_store.mm
  "$XENON"/xn_shell_state.mm
  "$XENON"/xn_browser_model.mm
  "$XENON"/xn_shortcuts.mm
  "$XENON"/xn_commands.mm
  "$XENON"/xn_sidebar_view.mm
  "$XENON"/xn_toolbar_bubble_view.mm
  "$XENON"/xn_mock_page_view.mm
  "$XENON"/xn_dialogs.mm
  "$XENON"/xn_settings_pane.mm
  "$XENON"/xn_settings_panes.mm
  "$XENON"/xn_settings_pathfinder_view.mm
  "$XENON"/xn_settings_profiles.mm
  "$XENON"/xn_settings_shortcuts.mm
  "$XENON"/xn_settings_window.mm
  "$XENON"/xn_find_bar_view.mm
  "$XENON"/xn_permission_prompt_view.mm
  "$XENON"/xn_link_peek_view.mm
  "$XENON"/xn_command_bar.mm
  "$XENON"/xn_tab_switcher.mm
  "$XENON"/xn_browser_window_controller.mm
  "$HERE"/xn_mock_engine.mm
  "$HERE"/xn_ui_tests.mm
  "$HERE"/main.mm
)

CFLAGS=(
  -x objective-c++ -std=c++20 -fobjc-arc -fmodules -fcxx-modules
  -mmacosx-version-min=14.0
  -Wall -Wextra -Werror -Wno-unused-parameter -Wunguarded-availability
  -I "$SRC_ROOT"
  -g -O1
)

OBJS=()
for src in "${SOURCES[@]}"; do
  obj="$OUT/obj/$(basename "${src%.*}").o"
  if [[ ! -f "$obj" || "$src" -nt "$obj" || -n "$(find "$XENON" \( -name '*.h' -o -name '*.inc' \) -newer "$obj" -print -quit)" ]]; then
    echo "  CXX $(basename "$src")"
    xcrun clang++ "${CFLAGS[@]}" -c "$src" -o "$obj"
  fi
  OBJS+=("$obj")
done

echo "  LINK Xenon"
xcrun clang++ -fobjc-arc -mmacosx-version-min=14.0 "${OBJS[@]}" \
  -framework AppKit -framework CoreText -framework Carbon -framework QuartzCore -framework Symbols \
  -framework UniformTypeIdentifiers \
  -o "$APP/Contents/MacOS/Xenon"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"

if [[ "${1:-}" == "run" ]]; then
  shift
  pkill -f "$HERE/out/Xenon.app/Contents/MacOS/Xenon" 2>/dev/null || true
  open -n "$APP" --args "$@"
fi
