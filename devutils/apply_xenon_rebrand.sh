#!/bin/bash -e
# Applies the Xenon rebrand (product name, bundle id, xenon:// scheme, name
# substitution, translations) to the helium-chromium submodule, which stays
# upstream Helium in git. Idempotent: does nothing if already applied.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
REPO="$ROOT/helium-chromium"
PATCH="$ROOT/resources/helium-chromium/xenon-rebrand.patch"

if git -C "$REPO" apply --reverse --check "$PATCH" 2>/dev/null; then
    echo "xenon rebrand: already applied"
    exit 0
fi
if ! git -C "$REPO" apply --check "$PATCH"; then
    echo "xenon rebrand: does not apply to helium-chromium (upstream changed?)." >&2
    echo "Refresh it: apply by hand, fix conflicts, then" >&2
    echo "  git -C helium-chromium diff --binary > resources/helium-chromium/xenon-rebrand.patch" >&2
    exit 1
fi
git -C "$REPO" apply "$PATCH"
echo "xenon rebrand: applied"
