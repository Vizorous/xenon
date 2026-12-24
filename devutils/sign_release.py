#!/usr/bin/env python3
"""Runs Chromium's sign_chrome.py for release_update.sh.

Usage: sign_release.py <Xenon Packaging folder> <sign_chrome.py arguments>

Chromium asks Gatekeeper about the app right after signing it. A Developer ID
app that is not notarized yet is always refused there, so that check is left
out; release_update.sh makes it after notarization.
"""

import sys

sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])

from signing import chromium_config, driver  # noqa: E402

chromium_config.ChromiumCodeSignConfig.run_spctl_assess = False
driver.main(sys.argv[2:])
