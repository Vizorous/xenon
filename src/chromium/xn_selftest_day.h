// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Headers of the day-to-day self-test phases (xn_selftest_day.inc). Included
// once at the top of xn_selftest.mm, outside any namespace; the phases
// themselves are textually included inside xn_selftest.mm's anonymous
// namespace so they share its helpers (Check, WaitFor, Env, ...). Kept apart so
// new phases touch only a few lines of xn_selftest.mm.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SELFTEST_DAY_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SELFTEST_DAY_H_

#include <libproc.h>
#include <signal.h>
#include <sys/proc_info.h>
#include <sys/resource.h>

#include <algorithm>
#include <string>
#include <vector>

#include "base/strings/string_number_conversions.h"
#include "components/download/public/common/download_item.h"
#include "components/tabs/public/tab_context_menu_command.h"
#include "content/public/browser/download_manager.h"

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_SELFTEST_DAY_H_
