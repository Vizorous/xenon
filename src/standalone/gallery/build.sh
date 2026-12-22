#!/bin/bash
# Builds the Xenon element gallery: every element outside the main window
# chrome, hosted live from the real Xenon sources (same files as
# ../build.sh) and the mock engine.
#
#   ./build.sh            -> out/XenonGallery.app
#   ./build.sh run [args] -> build, then launch in the background (open -g -n)
#   XN_GALLERY_TESTING_DISPLAY=1 ./build.sh run   -> window on "Testing Display"
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
exec nice -n 10 bash "$HERE/../build.sh" --gallery "$@"
