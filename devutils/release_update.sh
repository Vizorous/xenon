#!/usr/bin/env bash
# Packages a built Release Xenon.app as an automatic update: signed app, DMG
# and Sparkle appcast (signed with the update key in the login keychain).
#
#   devutils/release_update.sh                 make build/updates/v<version>/
#   devutils/release_update.sh --publish       upload what was made to GitHub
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
  [ -f "$dmg" ] && [ -f "$appcast" ] || die "nothing made for $version yet; run without --publish first"
  grep -qF "url=\"https://github.com/$repo/releases/download/v$version/$(basename "$dmg")\"" "$appcast" ||
    die "$appcast does not point at the GitHub release"
  # Both files in one release: the feed URL is the newest release's appcast.
  exec gh release create "v$version" -R "$repo" --title "Xenon $version" --generate-notes "$dmg" "$appcast"
fi
[ $# -eq 0 ] || die "unknown option $1"

[ -x "$tools/generate_appcast" ] || die "Sparkle tools missing in $tools (docs/xenon-updates.md)"
# An app that carries another key would reject every update signed here.
[ "$("$tools/generate_keys" --account "$account" -p)" = "$key" ] ||
  die "the update key in the keychain is not the one in the app"
[ ! -e "$out" ] || die "$out exists already; raise version.txt, or remove that folder"

mkdir -p "$out"
stage="$(mktemp -d "$out/.stage.XXXXXX")"
# After a failure leave nothing behind that looks like a finished update.
trap 'rm -rf "$stage"; [ -f "$appcast" ] || rm -rf "$out"' EXIT

# Sign a copy, so a running app is never touched.
mkdir -p "$stage/layout/.background"
cp -cR "$app" "$stage/layout/Xenon.app"
"$root/devutils/sign_xenon.sh" "$stage/layout/Xenon.app"
signature="$(codesign -dvv "$stage/layout/Xenon.app" 2>&1)"
[[ "$signature" == *Authority=* ]] ||
  die "the app is not signed with a certificate"

cp "$root/helium/resources/dmg_background.png" "$stage/layout/.background/"
cp "$root/helium/resources/dmg_dsstore" "$stage/layout/.DS_Store"
ln -s /Applications "$stage/layout/Applications"
hdiutil create -quiet -srcfolder "$stage/layout" -volname Xenon -fs APFS -format ULMO "$dmg"
hdiutil verify -quiet "$dmg"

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
echo "Not published. To ship it: devutils/release_update.sh --publish"
