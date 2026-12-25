# Xenon

A macOS browser with a native AppKit UI (sidebar tabs, Spaces, command bar),
built on [Helium](https://github.com/imputnet/helium-macos) and Chromium.

Requires **macOS 26 or later**. The sidebar, toolbar and selection surfaces use native Liquid Glass.

## Layout

| Path | What |
| --- | --- |
| `src/` | Xenon's UI source (Objective-C++). Linked into the Chromium tree at `chrome/browser/ui/cocoa/xenon`. |
| `patches/xenon/` | Small Chromium patches: hooks, branding, renames. Applied after Helium's patches, in `patches/xenon/series` order. |
| `patches/helium/` | Patches to Helium's packaging scripts. |
| `resources/` | Xenon icons. |
| `devutils/` | `xenon_names.py`: the name pass (Helium -> Xenon in strings, run after Helium's name substitution and translations), signing script. |
| `helium/` | Helium, as a git submodule. Kept unmodified in git; `dev.sh` puts Xenon on top of it. |
| `testdata/`, `tools/`, `docs/` | Test runners, prototypes, design notes. |

## Building

```bash
git clone --recurse-submodules <this repo> xenon
cd xenon
source dev.sh
he setup     # download Chromium, apply Helium + Xenon patches, link src/
he build
he run
```

## Release build

Helium's strings say Helium. `he namesub` / `he sub` and `he translate` run Helium's steps and then `devutils/xenon_names.py`, which renames the browser to Xenon and keeps "Helium services" (undo: `he nameunsub` / `he unsub`). A full release prep from scratch is `he release` (Helium's `build.sh` steps with Xenon's patches, icons and name pass). helium-chromium is never modified.

## Updating Helium

```bash
source dev.sh
he pull      # Helium -> latest upstream, then re-applies Xenon's patches
git add helium && git commit -m "helium: update"
```

Only Xenon's own patches can conflict; fix them in `patches/`.

## License

Copyright 2026 The Xenon Authors.

Xenon is free software, licensed under the GNU General Public License,
version 3 (GPL-3.0). It comes with no warranty. See [LICENSE](LICENSE).
This also applies to every earlier version of Xenon in this repository,
including release 0.1.0.1.

Content from other projects keeps its own license: Helium (GPL-3.0),
ungoogled-chromium and Chromium (BSD 3-Clause), Ardia
([GPL-3.0](src/chromium/ARDIA_LICENSE)), Cra ([MIT](src/chromium/CRA_LICENSE))
and the Poppins font ([OFL](src/resources/welcome/Fonts/OFL.txt)). Third-party
logos and names belong to their owners; see the `NOTICE.txt` files beside them.
