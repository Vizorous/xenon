# Xenon development environment.
#
#   source dev.sh
#   he setup | build | run | link | prepare | pull | ...
#
# Helium (imputnet/helium-macos, with helium-chromium inside it) is the
# helium/ submodule and stays untouched in git. Everything Xenon changes is
# kept in this repo and put on top of Helium here:
#
#   src/                   Xenon's source, linked into the Chromium tree at
#                          chrome/browser/ui/cocoa/xenon (`he link`).
#   patches/xenon/         Chromium patches, applied after Helium's patches
#                          (listed in helium/patches/series by `he prepare`).
#   patches/helium/        patches to Helium's own scripts (packaging).
#   resources/assets/      Xenon's icons, copied over Helium's.
#   resources/branding/    Xenon's in-browser logos, copied over Helium's
#                          (list: resources/xenon_resources.txt).
#   version.txt            Xenon's version, shown instead of Helium's.
#   devutils/xenon_names.py
#                          the name pass: after Helium's name substitution and
#                          translations it turns Helium (the browser) into Xenon
#                          in grd/grdp/xtb strings, keeping "Helium services".
#                          Wired into `he namesub|nameunsub|translate|sub|unsub`
#                          and `prepare_sources` below. helium-chromium stays
#                          untouched.
#   helium-chromium.rev    optional helium-chromium commit to build with.
#
# Every Helium command (`he`) still works; the ones below are replaced or
# added. Helium's own dev.sh is loaded first.

if [ -z "${ZSH_VERSION:-}" ]; then   # Helium's dev.sh is zsh only
    echo "dev.sh requires zsh; run 'source dev.sh' from zsh." >&2
    return 1 2>/dev/null || exit 1
fi
_xenon_self="$0"   # zsh sets $0 to the sourced file
_xenon_root="$(cd "$(dirname "$_xenon_self")" && pwd)"
_xenon_helium="$_xenon_root/helium"

# Tool shims (greadlink, timeout) and Helium's Python venv, when present.
for _xenon_bin in "$_xenon_root/build/tools/bin" "$_xenon_root/build/venv/bin"; do
    case ":$PATH:" in
        *":$_xenon_bin:"*) ;;
        *) [ -d "$_xenon_bin" ] && PATH="$_xenon_bin:$PATH" ;;
    esac
done
export PATH
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [ ! -f "$_xenon_helium/dev.sh" ]; then
    echo "helium/ is empty: run 'git submodule update --init --recursive'" >&2
    return 1 2>/dev/null || exit 1
fi

# Helium's dev.sh finds its root from $0; load it from inside helium/ so the
# root resolves there.
_xenon_pwd="$PWD"
cd "$_xenon_helium" && source ./dev.sh
cd "$_xenon_pwd"
unset _xenon_pwd _xenon_bin

# The Chromium tree lives in build/ at the top of this repo, not inside the
# helium/ submodule (Helium's env.sh would put it at helium/build).
_download_cache="$_xenon_root/build/download_cache"
_src_dir="$_xenon_root/build/src"
_out_dir="$_src_dir/out/Default"
_subs_cache="$_xenon_root/build/subs.tar.gz"
_namesubs_cache="$_xenon_root/build/namesubs.tar"
_depot_tools_dir="$_src_dir/third_party/depot_tools"
_siso_path="$_src_dir/third_party/siso/cipd/siso"
_gn_path="$_src_dir/buildtools/mac/gn"

# Applies a patch to a git checkout unless it is already applied.
___xenon_apply() {
    local repo="$1" patch="$2"
    if git -C "$repo" apply --reverse --check "$patch" 2>/dev/null; then
        return 0
    fi
    if ! git -C "$repo" apply --check "$patch"; then
        echo "xenon: $(basename "$patch") does not apply to $repo (upstream changed?)" >&2
        echo "  fix it by hand, then regenerate it with git -C $repo diff" >&2
        return 1
    fi
    git -C "$repo" apply "$patch" && echo "xenon: applied $(basename "$patch")"
}

# Reverts a patch applied by ___xenon_apply, if it is applied.
___xenon_unapply() {
    local repo="$1" patch="$2"
    if git -C "$repo" apply --reverse --check "$patch" 2>/dev/null; then
        git -C "$repo" apply --reverse "$patch" && echo "xenon: reverted $(basename "$patch")"
    fi
}

# helium-chromium.rev, when present, pins helium-chromium to a commit other
# than the one helium/ records (Helium's submodule pointer can't be changed
# from here). `he pull` removes it, since a new Helium brings its own pin.
___xenon_pin_helium_chromium() {
    local pin="$_xenon_root/helium-chromium.rev" repo="$_xenon_helium/helium-chromium" rev
    [ -s "$pin" ] || return 0
    rev="$(tr -d '[:space:]' < "$pin")"
    [ "$(git -C "$repo" rev-parse HEAD)" = "$rev" ] && return 0
    if [ -n "$(git -C "$repo" status --porcelain)" ]; then
        echo "xenon: helium-chromium has local changes; run 'he unprepare' first" >&2
        return 1
    fi
    git -C "$repo" cat-file -e "$rev^{commit}" 2>/dev/null || git -C "$repo" fetch origin "$rev" || return
    git -C "$repo" checkout -q --detach "$rev" && echo "xenon: helium-chromium pinned to ${rev:0:8}"
}

# Puts Xenon on top of the helium/ checkout. Idempotent.
___xenon_prepare() {
    local p
    ___xenon_pin_helium_chromium || return
    for p in "$_xenon_root"/patches/helium/*.patch; do
        [ -e "$p" ] || continue
        ___xenon_apply "$_xenon_helium" "$p" || return
    done
    if [ -n "$(git -C "$_xenon_helium/helium-chromium" status --porcelain)" ]; then
        echo "xenon: helium-chromium has local changes (an old Xenon rebrand?); it must be pristine:" >&2
        echo "  git -C $_xenon_helium/helium-chromium checkout -- ." >&2
        return 1
    fi

    # Icons.
    rsync -a "$_xenon_root/resources/assets/" "$_xenon_helium/resources/assets/"

    # Chromium patches: helium/patches/xenon -> patches/xenon, listed after
    # Helium's own patches. When the patches are merged, series.orig is the
    # file unmerge rebuilds series from, so it gets the lines too.
    ln -sfn ../../patches/xenon "$_xenon_helium/patches/xenon"
    local series line
    for series in "$_xenon_helium/patches/series" "$_xenon_helium/patches/series.orig" "$_xenon_helium/patches/series.merged"; do
        [ -f "$series" ] || continue
        [ -z "$(tail -c1 "$series")" ] || echo >> "$series"   # end with a newline
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            grep -qxF "$line" "$series" || echo "$line" >> "$series"
        done < "$_xenon_root/patches/xenon/series"
    done
}

# Takes Xenon off the helium/ checkout again (before updating Helium).
# Helium's patches must not be merged (`he unmerge`).
___xenon_unprepare() {
    local p
    for p in "$_xenon_root"/patches/helium/*.patch; do
        [ -e "$p" ] || continue
        ___xenon_unapply "$_xenon_helium" "$p"
    done
    git -C "$_xenon_helium" checkout -- resources/assets patches/series 2>/dev/null
    git -C "$_xenon_helium" clean -fdq -- resources/assets
    rm -f "$_xenon_helium/patches/xenon"
}

# chrome/browser/ui/cocoa/xenon -> src/ (relative, so the repo can move).
___helium_link_xenon() {
    local link="$_src_dir/chrome/browser/ui/cocoa/xenon"
    if [ ! -d "$_src_dir/chrome/browser/ui/cocoa" ]; then
        echo "xenon: no Chromium tree at $_src_dir yet" >&2
        return 1
    fi
    if [ -e "$link" ] && [ ! -L "$link" ]; then
        echo "xenon: $link is a real directory; move it away first" >&2
        return 1
    fi
    ln -sfn ../../../../../../src "$link"
}

___helium_setup() {
    ___xenon_prepare || return   # first: presetup copies the icons into the tree
    ___helium_setup_presetup "$@" || return
    "$_root_dir/devutils/update_patches.sh" merge || return
    ___helium_mount || return
    ___helium_link_xenon || return
    cd "$_src_dir"
    quilt push -a --refresh
    gn_gen --export-compile-commands
}

# Updates Helium to the latest upstream (or $1, a helium-macos commit or tag),
# then puts Xenon back on top. Commit the new helium/ pointer afterwards.
___helium_pull() {
    if [ -f "$_subs_cache" ]; then
        echo "source files are substituted, please run 'he unsub' first" >&2
        return 1
    fi
    local target="${1:-origin/main}"
    (cd "$_src_dir" && quilt pop -a) || true
    "$_root_dir/devutils/update_patches.sh" unmerge || true
    ___xenon_unprepare
    git -C "$_xenon_helium" fetch origin || return
    git -C "$_xenon_helium" checkout --detach "$target" || return
    git -C "$_xenon_helium" submodule update --init --recursive || return
    rm -f "$_xenon_root/helium-chromium.rev"
    ___xenon_prepare || return
    "$_root_dir/devutils/update_patches.sh" merge || return
    ___helium_mount || return
    ___helium_link_xenon || return
    cd "$_src_dir" && quilt push -a --refresh
    echo "xenon: Helium is now $(git -C "$_xenon_helium" describe --tags --always)."
    echo "  Commit it: git -C $_xenon_root add helium && git -C $_xenon_root commit"
}

# ---------------------------------------------------------------------------
# Xenon name pass (devutils/xenon_names.py)
#
# Helium's name substitution (Chrome/Chromium -> Helium) and translations run
# first; the Xenon pass then turns the browser's name into Xenon ("Helium
# services" stay). Helium's functions are wrapped, not edited: the originals
# are kept as ___xenon_orig<name>.
# ---------------------------------------------------------------------------

# Keeps Helium's definition of a function as ___xenon_orig<name> (once).
___xenon_wrap() {
    local name="$1" saved="___xenon_orig$1"
    typeset -f "$saved" >/dev/null 2>&1 && return 0   # dev.sh sourced twice
    if [ -n "${ZSH_VERSION:-}" ]; then
        functions -c "$name" "$saved"
    else
        eval "$(declare -f "$name" | sed "1s/^$name /$saved /")"
    fi
}

# ___xenon_names sub|xtb|unsub: run the pass on $_src_dir. The backup, the
# fingerprint map and the report sit next to Helium's namesubs.tar.
___xenon_names() {
    local dir cache state report
    dir="$(dirname "$_namesubs_cache")"
    cache="$dir/xenon-namesubs.tar" state="$dir/xenon-namesubs.json" report="$dir/xenon-names-report.txt"
    case "$1" in
        sub)
            python3 "$_xenon_root/devutils/xenon_names.py" --sub -t "$_src_dir" \
                --backup-path "$cache" --state "$state" --report "$report" || return
            echo "xenon: name pass done; report: $report" ;;
        xtb)   # after `he translate`: move the new translations over too
            [ -f "$state" ] || return 0
            python3 "$_xenon_root/devutils/xenon_names.py" --sub --xtb-only -t "$_src_dir" \
                --backup-path "$cache" --state "$state" --report "$report" ;;
        unsub)
            [ -f "$cache" ] || return 0
            python3 "$_xenon_root/devutils/xenon_names.py" --unsub -t "$_src_dir" \
                --backup-path "$cache" --state "$state" ;;
    esac
}

___xenon_wrap ___helium_name_substitution
___helium_name_substitution() {
    case "${1:-}" in
        nameunsub)
            ___xenon_names unsub || return
            ___xenon_orig___helium_name_substitution "$@" ;;
        namesub)
            # Helium refuses (and says why) when its backup exists; then so do we.
            if [ -f "$_namesubs_cache" ]; then
                ___xenon_orig___helium_name_substitution "$@"
                return
            fi
            ___xenon_orig___helium_name_substitution "$@" || return
            ___xenon_names sub ;;
        *) ___xenon_orig___helium_name_substitution "$@" ;;
    esac
}

___xenon_wrap ___helium_apply_translations
___helium_apply_translations() {
    ___xenon_orig___helium_apply_translations "$@" || return
    ___xenon_names xtb
}

# Xenon's in-browser logos (About page, chrome://version, vector icons), copied
# over the ones Helium's resources step puts in the tree. Covers `he resources`,
# `he setup` and prepare_sources, which all call helium_resources.
___xenon_wrap helium_resources
helium_resources() {
    ___xenon_orighelium_resources "$@" || return
    python3 "$_main_repo/utils/replace_resources.py" "$_xenon_root/resources/xenon_resources.txt" \
        "$_xenon_root/resources" "$_src_dir" || return
    ___xenon_version
}

# Xenon's own version (version.txt) goes into chrome/VERSION as XENON_VERSION,
# next to Helium's; xenon-version.patch shows it. After a change: `he resources`.
___xenon_version() {
    local file="$_src_dir/chrome/VERSION" line
    line="XENON_VERSION=$(tr -d '[:space:]' < "$_xenon_root/version.txt")"
    grep -qxF "$line" "$file" && return 0
    sed -i.bak '/^XENON_VERSION=/d' "$file" && rm -f "$file.bak" && echo "$line" >> "$file"
}

# Helium's release prepare (patches, domain and name substitution, translations,
# version, resources), then the Xenon name pass.
___xenon_wrap prepare_sources
prepare_sources() {
    ___xenon_origprepare_sources "$@" || return
    python3 "$_xenon_root/devutils/xenon_names.py" --sub -t "$_src_dir" \
        --report "$(dirname "$_namesubs_cache")/xenon-names-report.txt"
}

# Helium's release build (helium/build.sh), with the Xenon pieces: Xenon's
# patches and icons first, then prepare_sources (name pass included). It wipes
# out/ and unpacks Chromium over $_src_dir: use a separate checkout, or set
# XENON_RELEASE_WIPE=1.
___xenon_release() {
    local arch="${1:-arm64}"
    if [ -d "$_src_dir/out" ] && [ -z "${XENON_RELEASE_WIPE:-}" ]; then
        echo "xenon: $_src_dir/out exists; release prep wipes it. Set XENON_RELEASE_WIPE=1 to go on." >&2
        return 1
    fi
    ___xenon_prepare || return
    prepare_sources true || return
    ___helium_link_xenon || return
    configure_build "$arch" release || return
    helium_build chrome/installer/mac || return
    "$_root_dir/sign_and_package_app.sh"
}

___helium_run() {
    "$_out_dir/Xenon.app/Contents/MacOS/Xenon" \
    --user-data-dir="$HOME/Library/Application Support/com.vizorous.xenon.dev" \
    --enable-ui-devtools \
    --use-mock-keychain \
    --disable-features=DialMediaRouteProvider
}

# Helium's build, then a stable local signature so macOS privacy grants
# survive rebuilds.
helium_build() {
    cd "$_src_dir"
    local SISO_PATH="${SISO_PATH:-$_siso_path}"
    export SISO_PATH
    python3 "$_depot_tools_dir/autoninja.py" -C "$_out_dir" chrome chromedriver "$@" || return
    if [ -d "$_out_dir/Xenon.app" ]; then
        "$_xenon_root/devutils/sign_xenon.sh" "$_out_dir/Xenon.app" || true
    fi
}

he() {
    case "${1:-}" in
        link) ___helium_link_xenon ;;
        prepare) ___xenon_prepare ;;
        unprepare) ___xenon_unprepare ;;
        release) shift; (___xenon_release "$@") ;;
        pull|update-helium) shift; (___helium_pull "$@") ;;
        "")
            (___helium_menu)
            echo "\nxenon:" >&2
            echo "\tlink - links src/ into the Chromium tree" >&2
            echo "\tprepare - puts Xenon's patches and icons on helium/" >&2
            echo "\tunprepare - takes them off again" >&2
            echo "\trelease [arm64|x86_64] - Helium's release build with Xenon's patches, icons and name pass" >&2
            echo "\tpull | update-helium [rev] - updates Helium (default origin/main) and re-applies Xenon" >&2
            ;;
        *) (___helium_menu "$@") ;;
    esac
}
