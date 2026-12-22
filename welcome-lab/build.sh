#!/bin/bash
# Builds the welcome lab (no Xenon code). ./build.sh [run]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/out/WelcomeLab.app"
mkdir -p "$APP/Contents/MacOS"
xcrun clang++ -fobjc-arc -std=c++17 -mmacosx-version-min=14.0 -Wall -Wextra -Werror -Wno-unused-parameter -g -O2 \
  -I "$HERE" "$HERE/main.mm" "$HERE/AppPicker.mm" "$HERE/StylePicker.mm" "$HERE/PrivacyPicker.mm" "$HERE/SearchMenu.mm" "$HERE/DefaultPicker.mm" "$HERE/PasswordPicker.mm" "$HERE/XenonPickers.mm" \
  -framework AppKit -framework QuartzCore -framework CoreText -framework AVFAudio \
  -o "$APP/Contents/MacOS/WelcomeLab"
mkdir -p "$APP/Contents/Resources/PasswordIcons" "$APP/Contents/Resources/AppIcons" "$APP/Contents/Resources/SearchIcons" "$APP/Contents/Resources/Fonts"
cp "$HERE"/SearchIcons/*.svg "$HERE/SearchIcons/NOTICE.txt" "$APP/Contents/Resources/SearchIcons/"
cp "$HERE"/AppIcons/*.svg "$HERE/AppIcons/NOTICE.txt" "$APP/Contents/Resources/AppIcons/"
cp "$HERE"/PasswordIcons/*.png "$HERE/PasswordIcons/NOTICE.txt" "$APP/Contents/Resources/PasswordIcons/"
cp "$HERE"/Fonts/Poppins-*.ttf "$HERE/Fonts/OFL.txt" "$APP/Contents/Resources/Fonts/"
cp "$HERE/WaterDrop.wav" "$APP/Contents/Resources/"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
if [[ "${1:-}" == "run" ]]; then
  shift
  open -n "$APP" --args "$@"
fi
