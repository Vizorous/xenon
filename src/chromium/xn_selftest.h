// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// In-process self-test of Xenon attached to real Chromium browser windows
// (`--xenon-selftest[=<out dir>]`). Mirrors standalone/xn_ui_tests.mm but
// checks real Chromium state (TabStripModel counts, active index, URLs,
// titles). Never takes over the desktop: synthesized NSEvents are delivered
// only through -[NSWindow sendEvent:], app activation is disabled for the
// run, and snapshots capture only this process's own windows. Logs TAP-style
// PASS / FAIL lines to stderr and quits the browser when done.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SELFTEST_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SELFTEST_H_

namespace xenon {

// Starts the self-test once, after the first Xenon window attached, when the
// `--xenon-selftest` switch is present. No-op otherwise.
void MaybeStartSelfTest();

// `--xenon-selftest=app` (launched with --app=<url>): no normal window, so
// no Xenon window ever starts the test; called for every browser window's
// contents frame instead.
void MaybeStartSelfTestWithoutXenonWindow();

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SELFTEST_H_
