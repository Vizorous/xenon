#!/usr/bin/env bash
# Tests release_update.sh and sign_release.py. A copy of the scripts runs in a
# throwaway folder and every outside tool (Apple's, Sparkle's, gh) is a stub:
# no keychain, no network, nothing signed, notarized or published.
#
#   devutils/test_release_update.sh        exit 0 = all pass
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(dirname "$here")"
t="$(mktemp -d "${TMPDIR:-/tmp}/xenon-release-test.XXXXXX")"
trap 'rm -rf "$t"' EXIT
python="$(for p in python3 python3.14 python3.13 python3.12 python3.11 "$HOME/.local/bin/python3.12"; do
  "$p" -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null && command -v "$p" && break; done)"
[ -n "$python" ] || { echo "Python 3.11 or newer is needed"; exit 2; }
passed=0 failed=0
ok() { # description status
  if [ "$2" -eq 0 ]; then passed=$((passed + 1)); echo "PASS $1"
  else failed=$((failed + 1)); echo "FAIL $1"; sed 's/^/     | /' "$t/out.txt" 2>/dev/null; fi
}

team="$(sed -n 's/^team=//p' "$here/release_update.sh")"
grep -qxF "+MAC_TEAM_ID=$team" "$repo_root/patches/xenon/xenon-rebrand-core.patch"
ok "the build's team ID is the one that signs" $?

# ---- the copy and its stubs
root="$t/root" bin="$t/bin" log="$t/calls"
mkdir -p "$root/devutils" "$root/helium/resources" "$root/build/tools/sparkle/bin" "$bin"
cp "$here/release_update.sh" "$root/devutils/"
touch "$root/helium/resources/dmg_background.png" "$root/helium/resources/dmg_dsstore"
app="$t/product/Xenon.app"
mkdir -p "$app/Contents/MacOS" "$t/product/Xenon Packaging"
touch "$app/Contents/MacOS/Xenon"
plutil -create xml1 "$app/Contents/Info.plist"
plutil -insert CFBundleVersion -string 9.8.7 "$app/Contents/Info.plist"
plutil -insert SUPublicEDKey -string KEY "$app/Contents/Info.plist"
constraint="$t/product/Xenon Packaging/helper-library-constraint.plist"
out="$t/updates/v9.8.7" dmg="$t/updates/v9.8.7/Xenon_9.8.7_arm64.dmg" appcast="$t/updates/v9.8.7/appcast-arm64.xml"

stub() { # name: body on stdin; every call is logged
  { echo '#!/bin/bash'; echo "echo \"$(basename "$1") \$*\" >> '$log'"; cat; } > "$1"; chmod +x "$1"
}
ln -s "$python" "$bin/python3"
stub "$bin/lipo" <<<'echo arm64'
stub "$bin/gh" <<<'exit 0'
stub "$bin/codesign" <<<'exit 0'
stub "$bin/spctl" <<<'exit 0'
stub "$bin/hdiutil" <<<'[ "$1" != create ] || echo dmg > "${@: -1}"'
stub "$bin/security" <<<'cat "$FAKE/identities"'
# A stapled file has "<file>.ticket" beside it.
stub "$bin/xcrun" <<'STUB'
f="${@: -1}"
case "$1 $2" in
  "notarytool history") [ ! -e "$FAKE/no-login" ] ;;
  "notarytool submit") exit 0 ;;
  "stapler staple") [ ! -e "$FAKE/refused" ] && touch "$f.ticket" ;;
  "stapler validate") [ -e "$f.ticket" ] ;;
  *) exit 99 ;;
esac
STUB
stub "$root/build/tools/sparkle/bin/generate_keys" <<<'cat "$FAKE/key"'
stub "$root/build/tools/sparkle/bin/generate_appcast" <<'STUB'
while [ $# -gt 1 ]; do
  case "$1" in --download-url-prefix) prefix="$2" ;; -o) to="$2" ;; esac
  shift
done
echo "<enclosure url=\"$prefix$(cd "$1" && ls)\" sparkle:edSignature=\"x\"/>" > "$to"
STUB
cat > "$root/devutils/sign_release.py" <<'STUB'
import os, sys
open(os.environ["LOG"], "a").write("sign " + " ".join(sys.argv[1:]) + "\n")
os.makedirs(os.path.join(sys.argv[sys.argv.index("--output") + 1], "stable", "Xenon.app"))
STUB

reset() {
  rm -rf "$t/updates" "$t/fake"; mkdir "$t/fake"; : > "$log"
  printf '  1) AAA "Developer ID Application: Other (OTHERTEAM1)"\n  2) BBB "Developer ID Application: Us (%s)"\n' "$team" > "$t/fake/identities"
  echo KEY > "$t/fake/key"
  echo "<string>$team</string>" > "$constraint"
}
run() {
  env -u XENON_UPDATE_URL_PREFIX PATH="$bin:/usr/bin:/bin" FAKE="$t/fake" LOG="$log" XENON_APP="$app" \
    XENON_UPDATE_OUT="$t/updates" bash "$root/devutils/release_update.sh" "$@" > "$t/out.txt" 2>&1
}
called() { grep -q -- "$1" "$log"; }
refuses() { # description message [args]: fails with the message, publishes and leaves nothing
  local what="$1" message="$2"; shift 2
  ! run "$@" && grep -qF "$message" "$t/out.txt" && ! called '^gh ' && [ ! -e "$out" ]
  ok "$what" $?
}

# A repository with one pushed commit, one local one, and one without a license.
g() { git -C "$root" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
g init; g commit --allow-empty -m bare; bare="$(git -C "$root" rev-parse HEAD)"
touch "$root/LICENSE"; g add LICENSE; g commit -m pushed; pushed="$(git -C "$root" rev-parse HEAD)"
g update-ref refs/remotes/origin/main HEAD
g commit --allow-empty -m local; unpushed="$(git -C "$root" rev-parse HEAD)"

# ---- release_update.sh
reset
run --no-notarize && [ -f "$dmg" ] && [ -f "$appcast" ] && ! called notarytool && ! called stapler && ! called ' --notarize'
ok "--no-notarize makes the DMG and appcast without asking Apple" $?
called '^sign .*--identity BBB '
ok "signs with our team's certificate, not the first one" $?
! run --publish && grep -q 'not notarized' "$t/out.txt" && ! called '^gh '
ok "--publish refuses a DMG that is not notarized" $?

reset
run && [ -f "$dmg.ticket" ] && called 'sign .*--notarize staple --notary-arg=--keychain-profile=xenon-notary' &&
  called "^codesign --sign BBB .*Xenon_9.8.7_arm64.dmg" && called 'notarytool submit .*--wait'
ok "the default signs, notarizes and staples the app and the DMG" $?
! called '^gh '
ok "making an update publishes nothing" $?
[ -z "$(find "$out" -name '.stage*')" ]
ok "the staging folder is gone" $?
! run && grep -q 'exists already' "$t/out.txt" && [ -f "$dmg" ] && [ -f "$appcast" ]
ok "an existing version is kept, not overwritten" $?
for bad in "" nonsense "$bare" "$unpushed"; do
  ! run --publish $bad && ! called '^gh '
  ok "--publish refuses the commit \"${bad:0:8}\" (none, unknown, no license, not pushed)" $?
done
run --publish "$pushed" && called "^gh release create v9.8.7 .*--target $pushed .*$dmg $appcast"
ok "--publish uploads the notarized DMG and its appcast" $?
: > "$log"; echo '<enclosure url="http://localhost:1/x.dmg"/>' > "$appcast"
! run --publish "$pushed" && grep -q 'does not point at the GitHub release' "$t/out.txt" && ! called '^gh '
ok "--publish refuses an appcast made for a local test" $?

reset; refuses "--publish refuses when nothing was made" "release_update:" --publish
reset; refuses "an unknown option is refused" "unknown option --bogus" --bogus
reset; sed -i '' '/BBB/d' "$t/fake/identities"
refuses "no certificate for our team" "no valid Developer ID Application certificate"
reset; echo '<string>OTHERTEAM1</string>' > "$constraint"
refuses "an app built for another team" "made for another team"
reset; touch "$t/fake/no-login"; refuses "no notary login" "no working notary login"
reset; echo OTHER > "$t/fake/key"; refuses "another update key in the keychain" "is not the one in the app"
reset; touch "$t/fake/refused"
! run && called 'notarytool submit' && [ ! -e "$out" ]
ok "a DMG Apple refuses leaves nothing behind" $?

# ---- sign_release.py
mkdir -p "$t/packaging/signing"
touch "$t/packaging/signing/__init__.py"
printf 'class ChromiumCodeSignConfig:\n    run_spctl_assess = True\n' > "$t/packaging/signing/chromium_config.py"
printf 'from signing import chromium_config\ndef main(args):\n    print(chromium_config.ChromiumCodeSignConfig.run_spctl_assess, args)\n' > "$t/packaging/signing/driver.py"
"$python" "$here/sign_release.py" "$t/packaging" --input a --identity b > "$t/out.txt" 2>&1
[ "$(cat "$t/out.txt")" = "False ['--input', 'a', '--identity', 'b']" ]
ok "sign_release.py skips the early Gatekeeper check and passes the arguments on" $?

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
