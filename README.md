# Xenon

A macOS browser with a native AppKit UI (sidebar tabs, Spaces, command bar),
built on [Helium](https://github.com/imputnet/helium-macos) and Chromium.

## Layout

| Path | What |
| --- | --- |
| `src/` | Xenon's UI source (Objective-C++). Linked into the Chromium tree at `chrome/browser/ui/cocoa/xenon`. |
| `patches/xenon/` | Small Chromium patches: hooks, branding, renames. Applied after Helium's patches, in `patches/xenon/series` order. |
| `patches/helium/` | Patches to Helium's packaging scripts. |
| `resources/` | Xenon icons and the helium-chromium rebrand patch. |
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

## Updating Helium

```bash
source dev.sh
he pull      # Helium -> latest upstream, then re-applies Xenon's patches
git add helium && git commit -m "helium: update"
```

Only Xenon's own patches can conflict; fix them in `patches/`.
