#!/usr/bin/env bash
# Packages a built Release Xenon.app as an automatic update: app and DMG signed
# with our Developer ID and notarized by Apple, and the Sparkle appcast (signed
# with the update key in the login keychain).
#
#   devutils/release_update.sh                 make build/updates/v<version>/
#   devutils/release_update.sh --no-notarize   the same without Apple, for local
#                                              tests; --publish refuses it
#   devutils/release_update.sh --publish <commit>
#                                              upload what was made to GitHub, tagged
#                                              at the commit the app was built from
#
# The version is the one inside the app. Before building a new release, raise
# version.txt and run `devutils/release_update.sh --set-version`, which puts it
# into the Release tree; then build (build/release_build.zsh) and run this.
#
# --publish ships the update to every installed Xenon. See docs/xenon-updates.md.
#
# Environment (for tests): XENON_APP, XENON_UPDATE_OUT, XENON_UPDATE_URL_PREFIX.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tree="$root/build/release-tree/build/src"
app="${XENON_APP:-$tree/out/Default/Xenon.app}"
tools="$root/build/tools/sparkle/bin"
account=xenon
team=48TGPH7P8M
notary_profile=xenon-notary
repo=Vizorous/xenon

die() { echo "release_update: $*" >&2; exit 1; }

if [ "${1:-}" = --set-version ]; then
  version="$(tr -d '[:space:]' < "$root/version.txt")"
  [[ "$version" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || die "bad version in version.txt: $version"
  file="$tree/chrome/VERSION"
  if ! grep -qxF "XENON_VERSION=$version" "$file"; then
    sed -i '' '/^XENON_VERSION=/d' "$file"
    echo "XENON_VERSION=$version" >> "$file"
  fi
  cp "$root/version.txt" "$root/build/release-tree/version.txt"
  echo "release_update: Release tree is at version $version; build it now"
  exit 0
fi

[ -d "$app" ] || die "no app at $app"
plist="$app/Contents/Info.plist"
version="$(plutil -extract CFBundleVersion raw "$plist")"
key="$(plutil -extract SUPublicEDKey raw "$plist" 2>/dev/null)" ||
  die "the app has no updater (enable_sparkle and sparkle_ed_key in args.gn)"
arch="$(lipo -archs "$app/Contents/MacOS/Xenon")"
out="${XENON_UPDATE_OUT:-$root/build/updates}/v$version"
dmg="$out/Xenon_${version}_$arch.dmg"
appcast="$out/appcast-$arch.xml"
prefix="${XENON_UPDATE_URL_PREFIX:-https://github.com/$repo/releases/download/v$version/}"

if [ "${1:-}" = --publish ]; then
  xcrun stapler validate -q "$dmg" || die "$dmg is not notarized"
  [ -f "$dmg" ] && [ -f "$appcast" ] || die "nothing made for $version yet; run without --publish first"
  grep -qF "url=\"https://github.com/$repo/releases/download/v$version/$(basename "$dmg")\"" "$appcast" ||
    die "$appcast does not point at the GitHub release"
  # Both files in one release: the feed URL is the newest release's appcast.
  # The tag is the public source of what we ship (GPL-3.0): the commit the app
  # was built from, never whatever main is at.
  commit="$(git -C "$root" rev-parse --verify -q "${2:-}^{commit}")" ||
    die "name the commit the app was built from: --publish <commit>"
  git -C "$root" cat-file -e "$commit:LICENSE" 2>/dev/null || die "$commit has no LICENSE"
  [ -n "$(git -C "$root" branch -r --contains "$commit")" ] || die "push $commit first; its source must be public"
  exec gh release create "v$version" -R "$repo" --target "$commit" --title "Xenon $version" --generate-notes "$dmg" "$appcast"
fi
notarize=1
if [ "${1:-}" = --no-notarize ]; then
  notarize=
  shift
fi
[ $# -eq 0 ] || die "unknown option $1"

identity="$(security find-identity -v -p codesigning |
  awk -v t="($team)" '/"Developer ID Application: / && index($0, t) { print $2; exit }')"
[ -n "$identity" ] || die "no valid Developer ID Application certificate for team $team in the keychain"
packaging="$(dirname "$app")/Xenon Packaging"
grep -q "<string>$team</string>" "$packaging/helper-library-constraint.plist" 2>/dev/null ||
  die "$packaging is missing or made for another team; build with build/release_build.zsh"
# Chromium's signing scripts need Python 3.11; macOS has 3.9.
python=
for p in python3 python3.14 python3.13 python3.12 python3.11 "$HOME/.local/bin/python3.12"; do
  if "$p" -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null; then
    python="$p"
    break
  fi
done
[ -n "$python" ] || die "Python 3.11 or newer is needed for signing"
if [ -n "$notarize" ]; then
  xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>&1 ||
    die "no working notary login; run: xcrun notarytool store-credentials $notary_profile --team-id $team"
fi

[ -x "$tools/generate_appcast" ] || die "Sparkle tools missing in $tools (docs/xenon-updates.md)"
# An app that carries another key would reject every update signed here.
[ "$("$tools/generate_keys" --account "$account" -p)" = "$key" ] ||
  die "the update key in the keychain is not the one in the app"
[ ! -e "$out" ] || die "$out exists already; raise version.txt, or remove that folder"

mkdir -p "$out"
stage="$(mktemp -d "$out/.stage.XXXXXX")"
# After a failure leave nothing behind that looks like a finished update.
trap 'rm -rf "$stage"; [ -f "$appcast" ] || rm -rf "$out"' EXIT

# Chromium's signer works on a copy, so a running app is never touched. It
# gives every helper its own entitlements, and notarizes and staples the app.
sign_args=(--input "$(dirname "$app")" --output "$stage/signed" --identity "$identity" --disable-packaging)
if [ -n "$notarize" ]; then
  sign_args+=(--notarize staple "--notary-arg=--keychain-profile=$notary_profile")
fi
"$python" "$root/devutils/sign_release.py" "$packaging" "${sign_args[@]}" >"$stage/sign.log" 2>&1 ||
  { tail -40 "$stage/sign.log" >&2; die "signing failed"; }
mkdir -p "$stage/layout/.background"
mv "$stage/signed/stable/Xenon.app" "$stage/layout/Xenon.app"
codesign --verify --deep --strict "$stage/layout/Xenon.app"
[ -z "$notarize" ] || spctl --assess -vv "$stage/layout/Xenon.app"

cp "$root/helium/resources/dmg_background.png" "$stage/layout/.background/"
cp "$root/helium/resources/dmg_dsstore" "$stage/layout/.DS_Store"
ln -s /Applications "$stage/layout/Applications"
hdiutil create -quiet -srcfolder "$stage/layout" -volname Xenon -fs APFS -format ULMO "$dmg"
hdiutil verify -quiet "$dmg"
if [ -n "$notarize" ]; then
  codesign --sign "$identity" --timestamp --identifier com.vizorous.xenon "$dmg"
  xcrun notarytool submit "$dmg" --keychain-profile "$notary_profile" --wait
  # Fails when Apple refused the DMG: there is no ticket then.
  xcrun stapler staple -q "$dmg"
  spctl --assess --type open --context context:primary-signature -vv "$dmg"
fi

# generate_appcast reads every archive in its folder; give it only this one.
mkdir "$stage/feed"
cp -c "$dmg" "$stage/feed/"
"$tools/generate_appcast" --account "$account" --download-url-prefix "$prefix" \
  --maximum-deltas 0 -o "$stage/appcast.xml" "$stage/feed"
grep -q 'sparkle:edSignature=' "$stage/appcast.xml" || die "the appcast has no signature"
mv "$stage/appcast.xml" "$appcast"

echo "release_update: made"
echo "  $dmg"
echo "  $appcast"
if [ -n "$notarize" ]; then
  echo "Notarized. Not published. To ship it: devutils/release_update.sh --publish <commit it was built from>"
else
  echo "Not notarized: for local tests only"
fi
