// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Test hooks for the quiet suite and the full-mode driver
// (docs/xenon-test-suite.md). Both are off unless their switch is given; they
// only observe (no input, no window, no activation).
//
// --xenon-perf-log=<path>   JSON lines, appended, one object per event:
//   {"event":"startup","ms":2614.2,"t":...}          process start -> first
//                                                      Xenon window attached
//   {"event":"space_switch_frame","ms":16.7,"t":...}  every display frame
//                                                      interval while a Space
//                                                      switch is in progress
//                                                      (a window opening or
//                                                      closing, or a quit, is
//                                                      not a switch)
//   {"event":"space_switch","ms":412.0,"frames":24,"worst_ms":33.1,
//    "dropped":2,"t":...}                              one per switch
//   {"event":"tab_open","ms":180.3,"url":"...","t":...}  tab inserted -> its
//                                                      first load finished
//   "t" is seconds since 1970. "ms" values are wall-clock milliseconds.
//
// --xenon-test-state=<path>  a JSON snapshot of Xenon's state, rewritten
//   atomically whenever it changes (checked every 250 ms and on every Xenon
//   State / Space registry notification). Schema in xn_test_hooks.mm
//   (XNTestStateDictionary): windows (frame, on-screen, shown Space, sidebar
//   visible), Spaces with rows (title, URL, pinned, active, loading),
//   favorites, the current Space, the Settings window (open, pane), profiles,
//   downloads; "seq" counts the writes.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_TEST_HOOKS_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_TEST_HOOKS_H_

namespace xenon {

// Starts the hooks the command line asks for. Idempotent; called when the
// first Xenon window attaches (from MaybeStartSelfTest()).
void MaybeStartTestHooks();

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_TEST_HOOKS_H_
