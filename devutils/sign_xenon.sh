#!/usr/bin/env bash
# Re-signs a locally built Xenon.app with the stable local identity
# "Xenon Dev Signing" (self-signed, in the login keychain), so macOS privacy
# grants (Screen Recording, Microphone, Camera, ...) survive rebuilds.
# Ad-hoc signatures pin those grants to one build's cdhash; a certificate
# signature pins them to "identifier + certificate leaf", which stays the same.
#
# Usage: devutils/sign_xenon.sh <path/to/Xenon.app>
# Skips quietly (exit 0) when the identity is not in the keychain.
# Do not run it on an app that is running: rewriting the signature of code
# a live process maps makes macOS kill that process.
set -euo pipefail

app="${1:?usage: $0 <path/to/Xenon.app>}"
name="${XENON_SIGN_IDENTITY:-Xenon Dev Signing}"

[ "$(uname)" = Darwin ] || exit 0
[ -d "$app" ] || { echo "sign_xenon: no app at $app" >&2; exit 1; }

identity=$(security find-identity -p codesigning 2>/dev/null |
  awk -v n="\"$name\"" 'index($0, n) { print $2; exit }')
if [ -z "$identity" ]; then
  echo "sign_xenon: identity '$name' not found, leaving ad-hoc signature" >&2
  exit 0
fi

exe="$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$app/Contents/Info.plist")"
if pgrep -xf "$exe( .*)?" >/dev/null 2>&1; then
  echo "sign_xenon: $app is running, not re-signing (quit it and rerun)" >&2
  exit 0
fi

# Inside-out: --deep signs nested helpers, frameworks and dylibs first.
# Keep each piece's identifier, entitlements and flags; drop the ad-hoc
# designated requirement so the new one is certificate based.
codesign --force --deep --sign "$identity" \
  --preserve-metadata=identifier,entitlements,flags \
  "$app"
codesign --verify --deep --strict "$app"
echo "sign_xenon: signed $app with '$name'"
