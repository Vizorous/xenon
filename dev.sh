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
#   resources/helium-chromium/xenon-rebrand.patch
#                          the rebrand of helium-chromium (product name,
#                          bundle id, name substitution, translations).
#   helium-chromium.rev    optional helium-chromium commit to build with.
#
# Every Helium command (`he`) still works; the ones below are replaced or
# added. Helium's own dev.sh is loaded first.

if [ -n "${BASH_VERSION:-}" ]; then
    _xenon_self="${BASH_SOURCE[0]}"
else
    _xenon_self="$0"   # zsh sets $0 to the sourced file
fi
_xenon_root="$(cd "$(dirname "$_xenon_self")" && pwd)"
_xenon_helium="$_xenon_root/helium"

# Tool shims (greadlink, timeout) and Helium's Python venv, when present.
for _xenon_bin in "$_xenon_helium/build/tools/bin" "$_xenon_helium/build/venv/bin"; do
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
# root resolves there in both bash and zsh.
_xenon_pwd="$PWD"
cd "$_xenon_helium" && source ./dev.sh
cd "$_xenon_pwd"
unset _xenon_pwd _xenon_bin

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
    ___xenon_apply "$_xenon_helium/helium-chromium" \
        "$_xenon_root/resources/helium-chromium/xenon-rebrand.patch" || return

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
    ___xenon_unapply "$_xenon_helium/helium-chromium" \
        "$_xenon_root/resources/helium-chromium/xenon-rebrand.patch"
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
    ln -sfn ../../../../../../../src "$link"
}

___helium_setup() {
    ___helium_setup_presetup "$@" || return
    ___xenon_prepare || return
    "$_root_dir/devutils/update_patches.sh" merge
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
    "$_root_dir/devutils/update_patches.sh" merge
    ___helium_link_xenon || return
    cd "$_src_dir" && quilt push -a --refresh
    echo "xenon: Helium is now $(git -C "$_xenon_helium" describe --tags --always)."
    echo "  Commit it: git -C $_xenon_root add helium && git -C $_xenon_root commit"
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
        pull|update-helium) shift; (___helium_pull "$@") ;;
        "")
            (__helium_menu)
            echo "\nxenon:" >&2
            echo "\tlink - links src/ into the Chromium tree" >&2
            echo "\tprepare - puts Xenon's patches, icons and rebrand on helium/" >&2
            echo "\tunprepare - takes them off again" >&2
            echo "\tpull | update-helium [rev] - updates Helium (default origin/main) and re-applies Xenon" >&2
            ;;
        *) (__helium_menu "$@") ;;
    esac
}
