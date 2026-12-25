# Automatic updates

Xenon updates itself with Sparkle, through Helium's silent updater
(`chrome/browser/mac/sparkle_glue.mm`): it checks at launch and every hour,
downloads and prepares the update in the background, and the new version runs
after the next quit or relaunch.

## Pieces

- **Feed:** `https://github.com/Vizorous/xenon/releases/latest/download/appcast-arm64.xml`,
  set by `patches/xenon/xenon-update-feed.patch`. It is an asset of the newest
  GitHub release, so every release must contain an appcast.
- **Release `args.gn`:** `enable_sparkle=true` and
  `sparkle_ed_key="h0wMrU6gU3Ji4z8rXcrI+7MjKRDuyqHpS9n2IBJ4guA="`. This is the
  public key. The dev build has no updater.
- **Private key:** in the login keychain, account `xenon`. Never commit it. If
  it is lost, installed copies reject every later update. Back it up with
  `build/tools/sparkle/bin/generate_keys --account xenon -x <file>`.
- **Tools:** `Sparkle-2.10.1.tar.xz` from Sparkle's GitHub releases, unpacked
  in `build/tools/sparkle` (same version as `helium/downloads.ini`).
- **Setting:** updates are off when Helium services or
  `helium.services.browser_updates` are off in every loaded profile.

## Making a release

1. Raise `version.txt`. It must be higher than the last release.
2. Sync the code to the Release tree (CLAUDE.md, "Build locations"), then run
   `devutils/release_update.sh --set-version`.
3. Build: `zsh build/release_build.zsh`.
4. `devutils/release_update.sh` signs a copy of the app with our Developer ID,
   has Apple notarize it and the DMG, and makes the DMG and the appcast in
   `build/updates/v<version>/`.
5. `devutils/release_update.sh --publish <commit>` (the pushed commit the app was
   built from; its source is the release's GPL-3.0 source) creates the GitHub release. This
   ships the update to every installed Xenon.

## Signing

- **Certificate:** "Developer ID Application", team `48TGPH7P8M`, in the login
  keychain with its private key; valid until January 2028. The key is only
  there: export both from Keychain Access as a `.p12` and keep it somewhere safe.
- **Notary login:** `xcrun notarytool store-credentials xenon-notary --team-id 48TGPH7P8M`,
  once per Mac, with an app-specific password.
- **Team ID in the build:** `MAC_TEAM_ID` in `patches/xenon/xenon-rebrand-core.patch`.
  The helpers may only load libraries of that team, so it must match the
  certificate.
- `devutils/sign_xenon.sh` (self-signed) is for local builds only.

## Testing locally

`devutils/test_release_update.sh` tests both release scripts with stubs: no
keychain, no Apple, nothing published. Run it after every change to them.

Make the update with `--no-notarize` and `XENON_UPDATE_URL_PREFIX=http://localhost:<port>/`, serve
its folder, and start an older copy with
`--custom-update-server-url=http://localhost:<port>/`, a throwaway
`--user-data-dir` and `--use-mock-keychain`. Quit it instead of relaunching:
Sparkle relaunches without those flags, so it would open the real profile.

Sparkle keeps one pending update per bundle ID, for all copies on the Mac. If
another Xenon has one waiting, the test copy never contacts the server. Give the
old copy its own ID first: change `CFBundleIdentifier` in its `Info.plist` and
sign the app again with "Xenon Dev Signing". Tested this way on 2026-12-24:
0.1.0.1 (self-signed) updates to 0.1.0.2 (Developer ID, notarized).
