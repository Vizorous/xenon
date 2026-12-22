# Importing browser data on macOS

After **Get Started**, choose **Import from another browser** to open the picker
immediately. Cancel returns to the choice. **Start fresh** skips import and
continues to Style. To import later, open a regular browser window and choose
**Xenon → Import…** in the macOS menu bar.

Close the source browser before reading its profile. Import is one sheet with
three pages: **1. Browser** (a card for every supported browser; those with data
come first, others are dimmed "Not found" and ask for a profile folder on
Continue), **2. Include** (switches: Stay signed in, Browsing history, Extensions,
Arc link rules for Arc), **3. Spaces** (reads every profile of the browser and
lists its spaces under a header per profile, each with count chips and a switch).
Return = Continue, Esc = Cancel. Cancel before **Import** to leave existing
profiles alone. Cancel before **Import** to
leave existing profiles alone. During setup, dismiss the result to continue
to Style. Going back after an import keeps the new spaces.

Each selected space gets a **new Chromium profile**, even if two source spaces
shared a profile. Repeating an import creates another copy. Pages load when
selected. Xenon keeps up to 12 favorites, moves extra favorites to pins, and
keeps up to 2,000 tabs and the latest 50 archive entries per space.

| Source | What to choose | Data |
| --- | --- | --- |
| Arc | Detected installation or Arc support folder | Spaces, profile favorites, pinned folders, Today, colors, icons, archive and optional link rules. Split panes become individual tabs. |
| Arc Markdown | Arc Data Export.md | Space and folder headings, links. Arc groups loose pins and Today with favorites in this export. |
| Chrome | A profile folder such as Default | Bookmark trees and the selected page of each saved tab in unencrypted SNSS v1/v3 sessions. |
| Brave, Edge, Opera, Opera GX, Vivaldi, Chromium, Helium | A detected profile | Same as Chrome. Profiles come from Local State and Default / Profile *n* folders; Opera's profile is its data folder. |
| Firefox | A profile folder | Places bookmarks, pins and open tabs from sessionstore. |
| Zen | A profile folder | Workspaces, folders, Essentials and tabs from zen-sessions.jsonlz4. Places bookmarks go to the first workspace. |
| Safari | Unpacked export folder | Bookmarks.html and optional History.json. |
| Dia | Dia support folder | Chromium bookmarks, history and extensions in Default and numbered profiles. Legacy tabs and archive go to Default. Legacy files can be stale. |
| Bookmarks HTML | A Netscape-style bookmark export | Links and their folders. |

Dia’s legacy files can be stale. Xenon does not open encrypted `tabs.db`.

Optional history copies URL, title, visit count and last visit when available.
A shared source profile supplies history to each selected space using that
profile. Arc link rules with one URL condition and a specific space destination
become Pathfinder suggestions.

**Xenon won’t import or save passwords.** Xenon is based on Helium, which
disables Chromium’s built-in password saving. Use a third-party password
manager to save and autofill passwords. You can choose one during setup.

### Cookies (stay signed in)

Turn on **Stay signed in** to copy cookies from Arc, Dia,
Firefox, Zen or any Chromium-based browser in the table. macOS asks for permission while Xenon reads the source:

- Chromium-based browsers encrypt cookies with a Keychain item, usually
  `<Name> Safe Storage` (Edge: `Microsoft Edge Safe Storage`, Helium:
  `Helium Storage Key`). macOS asks you to allow Xenon to use it. Choose **Allow**
  (once) rather than **Always Allow** unless you plan to import again.
- Firefox and Zen store cookies unencrypted, so Xenon asks you to confirm
  with Touch ID or your login password first.

If you deny access, the import continues without cookies and the preview says
why. Each space created from a source profile gets its own copy of that
profile's cookies. Xenon reads up to 10,000 unexpired cookies per profile,
skips partitioned and container cookies, and writes them through the new
profile's cookie store, which encrypts them with Xenon's own key. Chromium
rejects malformed cookies; the result shows how many each space received.
Sites that bind a session to the device or IP address may still ask you to
sign in again. Safari cookies and passwords are not imported.

The extension option requests fresh Chrome Web Store installs
with confirmation when Helium services and the extension proxy are enabled.
Where Chrome preferences list installed extensions, Xenon skips disabled,
unpacked and component entries. Without that list, Xenon checks the extension
directory for candidate IDs. Unavailable installs get review links when possible.
Extension settings do not transfer.

## Implementation and checks

The Foundation readers in `src/chromium/xn_import_reader.mm` adapt
[Cra](https://github.com/crabrowser/cra/tree/main/Sources/Cra/Services/Import)
under the [MIT license](../src/chromium/CRA_LICENSE). Source formats are
private to each browser. JSON, Markdown, HTML and session files have a
64 MiB read limit. Invalid links and unsupported records may be omitted.
Only HTTP(S) pages without embedded credentials are accepted. Cookie
databases are copied to an owner-only temporary folder, read there and
deleted; decrypted values stay in memory only until the import ends.

The reader test uses generated files in a temporary directory. Follow the
repository's build load checks before compiling.

```sh
mkdir -p build/tools
nice -n 10 xcrun clang++ -std=c++20 -fobjc-arc -framework Foundation \
  -framework Security -framework LocalAuthentication -lcompression -lsqlite3 src/chromium/xn_import_reader.mm \
  src/testdata/import_reader_test.mm -o build/tools/import_reader_test
build/tools/import_reader_test
```

Run `browser-import` followed by `browser-import-restart` with the quiet
runner on Testing Display following AGENTS.md. The first phase verifies
the application menu, onboarding choices, password warning, the cookie option
(off by default) and picker. It
uses synthetic spaces, mock Keychain and intercepted Web Store requests.
The second checks tab restoration, history, routing and profile isolation
after relaunch. The `profiles` and `welcome` phases cover the surrounding flows.
