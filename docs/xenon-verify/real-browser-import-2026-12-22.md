# Real browser import checks on macOS

Tested the native importer in the 05:58 Xenon development build on December 22, 2026. The import files match commit `a716c97`. The workspace merged onboarding changes during testing. The ten-browser matrix covers that build. The selective-import follow-up below used the freshly built 06:15 development app.

## Results

The final picker detected ten browser sources. One run imported each into a different profile, then closed and reopened Xenon. The ten profiles retained all 14 HTTP(S) history entries, including URLs, titles and visit counts. All 30 source bookmark URLs appeared as pins. The saved tab records and queried history were unchanged after restart.

| Source | Version | Open tabs | Pins | History | Notes |
| --- | --- | ---: | ---: | ---: | --- |
| Brave | 159.1.101.67 | 1 | 0 | 1 | Example Domain |
| Edge | 159.0.4402.72 | 1 | 0 | 1 | IANA on retry. First source profile had no visits. |
| Opera | 142.0 | 1 | 0 | 1 | Default profile detected |
| Opera GX | 142.0 | 1 | 1 | 1 | GX Corner also appeared in the source session. No bookmark URLs in source. |
| Vivaldi | 8.3.4191.64 | 1 | 22 | 1 | All 22 source bookmark URLs, five folders |
| Helium | 0.23.4.1 | 1 | 0 | 1 | Example Domain |
| Ungoogled Chromium | 159.0.8154.112 | 1 | 0 | 1 | Chromium picker entry. Stock snapshot failed signature verification and was never launched. |
| Google Chrome | 159.0.8154.113 | 1 | 0 | 1 | Example Domain |
| Firefox | 162.0.2 | 2 | 4 | 2 | Both visited pages and four bookmark URLs |
| Zen | 1.27.1b | 0 | 4 | 4 | Both visits present. Neither saved session file had any tab URLs, so this run could not test recovery. See the snapshot follow-up below. |

## Multiple profiles from one browser

A separate Helium 0.23.4.1 run used two real profiles with different pages. Xenon detected both, grouped them under Default and Profile 1, and changed the Import button count from two to one when one was deselected. After reselecting both, the importer created two distinct profiles. Before and after restart the first history contained only Example Domain, the second only IANA, and the original Xenon profile had neither. Both reopened profiles retained the correct tab URL.

### Selective import with history disabled

On the 06:15 development build, both profiles appeared in the preview with history and extensions disabled and Stay signed in off. I deselected Default and confirmed the remaining profile. Xenon created one space containing only the IANA tab. The original profile and the new profile both had zero history rows with visits before and after restart. The deselected Example Domain tab was absent. Both launches passed the display watchdog.

## Findings

1. **Cookie choice follows the user to another browser.** In the final picker select Chrome, Continue, enable Stay signed in, go Back, select Firefox and Continue. The switch was off initially and on for Firefox. I turned it off and cancelled. No extra profile appeared. Require a fresh choice when the source changes.
2. **Cancel may still lead to an authorization request.** Code inspection only. Cancelling the reading page increments a token. The background loop checks it only when showing results, after requesting access and iterating profiles. See [the reading loop](../../src/chromium/xn_import_sheet.mm#L672). Check cancellation before requesting access and before starting another profile.
3. **Missing picker entries.** Safari, Arc Markdown and Bookmarks HTML are documented but absent from the current [source list](../../src/chromium/xn_import_sheet.mm#L437). The HTML reader alone returned four pins from Firefox's bundled default bookmarks document.
4. **Symlinked test paths can silently drop history.** The same closed Chrome profile returned one tab and zero visits through the macOS /tmp alias, then one tab and one visit via a direct path. The reader opens SQLite with the no-follow flag and silently ignores open errors. Keep the protection and surface a read error to the user. All final tests used direct paths.

## Coverage and limits of the original matrix

- Launched browsers serially in headless mode with fresh profiles, opened public Example Domain or IANA pages and let the browsers write their databases and session files. Staged only non-credential files under an isolated test home. Used browser-provided bookmarks. No hand-authored import records or personal browser profiles.
- Used macOS Accessibility actions on Xenon's welcome window and native sheet on Testing Display. Selected each source, enabled history, reviewed counts, imported, dismissed results and returned from Style. History off returned zero entries for every source in separate reader checks. The application menu was not separately exercised in this final pass.
- Stay signed in and Extensions were off during every import. The ten destination cookie stores had zero rows after restart. No live account, cookie transfer, Keychain approval, Touch ID, authorization denial or live Web Store installation was tested. Empty destinations do not prove sign-in migration.
- Arc and Dia appeared as Not found in the isolated home. No fresh signed-out native source was available. Arc spaces, archive, themes, rules and shared-profile migration remain unverified with real data. Safari export, Arc Markdown, and installed extension transfer remain unverified. Multiple source profiles were checked with Helium only.

## Snapshot follow-up, December 22 at 07:34–07:36 EST

Used only `~/xenon-snapshot/Xenon.app` and its adjacent libraries for the Xenon follow-up. No rebuild. All three launches, including the preliminary picker check and restart, passed the Testing Display watchdog. Used a new isolated home and separate disposable destination directories. No personal browser profiles, accounts or authorization prompts were accessed. The source browsers had already run in isolated profiles before the switch to snapshot-only testing.

### Zen open tabs passed

Zen 1.27.1b saved two active entries in `zen-sessions.jsonlz4`. The preview showed two tabs, four pins and four history entries. After restart, the two unpinned URLs matched the source in order, `https://zen-browser.app/welcome/` and `https://zen-browser.app/privacy-policy/`. The four bookmarks remained pinned. Both local pages on port 19781, `/one` and `/two`, appeared only in history, consistent with Zen's saved session. Each of the four history URLs had one visit. The original Xenon profile stayed empty.

### Extensions passed the exclusion check only

Selected Extensions and Browsing history for Helium 0.23.4.1 and verified both switches were on. Helium listed uBlock Origin, extstore-fixups and Chromium PDF Viewer as bundled components (location 5). The preview offered one tab and one history entry, with no extension candidates. After restart the imported profile retained the local tab and visit. Its extension preferences showed only three bundled components, just like the untouched destination profile.

No isolated source had an eligible user-installed Web Store extension. To test review and installation, provide a disposable Chromium profile with one enabled Web Store extension and allow store access for that run. No personal profile or sign-in data needed.

### Stay signed in and Cancel remain blocked

A loopback server set a harmless display preference at `127.0.0.1:19781`. Zen stored one matching cookie. Left the cookie database out of the staged home. Verified **Stay signed in** changed from off to on, then used Back and Cancel in the picker. On reopening, the switch was off. Both completed imports ran with it off. All three destination cookie stores were empty after restart.

No authorization request was triggered. Zen requires macOS owner authentication before reading cookies and Chromium sources use Keychain. Testing transfer needs an attended run with the owner handling the system prompt on Testing Display and a fresh local test cookie.

**Cancel during Reading was not reproduced.** Picker cancellation occurs before reading starts. The [reading loop](../../src/chromium/xn_import_sheet.mm#L672) still checks cancellation only when returning results. In a separate attended trial, cancel during Reading and record whether a prompt first appears afterward. A prompt already visible before Cancel would not confirm this finding.

### Arc, Dia and file imports remain blocked

- The snapshot showed Arc and Dia as **Not found** in the isolated home. Testing needs browser-generated disposable data. For Arc, include two spaces sharing a profile, themes, archived items and routing rules in `StorableSidebar.json`, `StorableArchiveItems.json` and `StorableLinkRouting.json`. For Dia, include `StorableProfileContainers.json`, `StorableAutoArchive.json` and corresponding profile bookmarks. No cookies, passwords or personal data needed.
- The welcome picker listed twelve browsers and offered no Safari export, Arc Markdown or Bookmarks HTML option. The Firefox bookmarks HTML document was available but could not be selected. The earlier four-pin result covered only the reader. End-to-end checks need a snapshot exposing file import and disposable Safari and Arc exports.

## Arc and Dia folder follow-up, December 22

**The reported loss of ordinary Arc pinned folders did not reproduce with fixtures.** This run used the snapshot only, an isolated home, no account data and Stay signed in off. Two early attempts lost focus before import. The next run used Accessibility actions scoped to the snapshot window on Testing Display. All seven launches passed the display watchdog.

Imported through Welcome, quit, restarted and opened each imported profile directly. Compared the sidebar's accessible rows with folder IDs, parent IDs and pinned tab membership in each saved Xenon State after closing the profile.

| Input | Observed after restart and opening the space |
|---|---|
| Arc Home from [Cra’s Arc fixture](https://github.com/crabrowser/cra/blob/b19b132e8c10df77701d7733522f201d4dd483d4/Tests/Fixtures/Arc/StorableSidebar.json) | Reading expanded with News and My blog pinned inside. |
| Arc Work with additional pinned lists | Projects contained Design and a direct pin. Design contained the nested pin. Empty appeared as an expanded folder. |
| Arc group and split | A one-child tab group became one loose pin. The two open split panes appeared as individual tabs, Docs and Tracker. |
| Dia fixture with Chromium bookmarks and a legacy sidebar tab | Projects → Design → Dia pin survived. The empty bookmark folder disappeared. The legacy sidebar tab appeared as a regular tab. Modern Dia sidebar folders remain untested. |

**Preview limitation.** The review cards showed two pins for Home, three for Work and one for Dia. [The preview](../../src/chromium/xn_import_sheet.mm#L734) has no folder count. Check the imported space itself when diagnosing missing folders.

### Comparison with Cra and Ardia

- [Xenon](../../src/chromium/xn_import_reader.mm#L158) and [Cra](https://github.com/crabrowser/cra/blob/b19b132e8c10df77701d7733522f201d4dd483d4/Sources/Cra/Services/Import/Importers.swift#L285-L385) both select the largest eligible Arc container and recursively traverse pinned lists through `childrenIds`. Xenon creates folders only for pinned `data.list` nodes. Cra also retains folder icons, live-folder metadata and multi-pane splits. Xenon flattens splits and tab groups.
- [Xenon's Dia reader](../../src/chromium/xn_import_reader.mm#L683) reads legacy containers and Chromium bookmarks. [Cra](https://github.com/crabrowser/cra/blob/b19b132e8c10df77701d7733522f201d4dd483d4/Sources/Cra/Services/Import/Importers.swift#L505-L556) has an additional modern sidebar reader. [Ardia documents](https://ardia.dev/docs/import) nested Arc folders, splits and modern Dia sidebar folders, with limits for older Dia profiles. Ardia comparison covers published behavior only.
- To isolate the reported Arc failure, use a redacted excerpt from a failing sidebar with one space's pinned container ID, its child IDs, a missing folder and one child tab. Preserve data keys and matching references. Replace titles, IDs and URLs consistently. No full profile, credentials or personal browsing history needed.

## Combined ARM64 release check, December 22

The installed app had saved pins and valid folder references even where the sidebar showed folders without pins. The exact runtime ownership of those tabs could not be confirmed from the saved state. The importer previously chose an arbitrary window model per space. [Import now prefers the initiating window](../../src/chromium/xn_import.mm#L103). On display, [a space claims any unowned tabs](../../src/chromium/xn_window_host.mm#L1091) and leaves tabs belonging to another window alone.

The new two-window test imports a folder pin and a loose pin into the second window. It verifies both before restart, simulates a lost owner, switches to the space and checks recovery and isolation. This is an isolated regression test. No personal profile was used to run the release or confirm recovery.

Combined the pin fix with the permission fix and download and popup changes through `9cf6aaf`. Tested a separate signed copy on Testing Display with disposable profiles. All seven display watchdogs passed. All 220 checks passed with zero failures or gaps.

| Phase | Passed |
|---|---:|
| Browser import | 60 |
| Import after restart | 18 |
| Downloads | 16 |
| Popover clicks | 23 |
| Prompts | 42 |
| Permissions | 25 |
| Tab switcher | 36 |

`build/Xenon_0.23.4.1_arm64_pins.dmg` passed image checksum verification. The mounted app passed strict deep signature verification and its framework matched the tested build. Local ad-hoc signature only. No notarization or external publication.

SHA-256 `000389a23cc441f5953a1fe076cecece8e2959fe3117cab63fdcaa8760a6a451`
