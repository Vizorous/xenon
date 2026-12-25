// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Pathfinder's Chromium side: the rules live in local state (shared by every
// profile), main-frame navigations of every Xenon tab are fed to the
// coordinator, links are opened in other profiles through Navigate(), and the
// smart access check probes other loaded profiles with a GET through each
// profile's own network context (no cookies are ever copied).

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_PATHFINDER_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_PATHFINDER_H_

#import <Foundation/Foundation.h>

#include "base/files/file_path.h"

@class XNPathfinderCoordinator;
@class XNPathfinderSmartCheck;

namespace base {
class FilePath;
}

namespace content {
class WebContents;
}

namespace xenon {

// Installs the shared store (backed by local state), the coordinator, the host
// and the prober. Idempotent; safe before any window exists.
void EnsurePathfinder();

// Starts observing |contents|' main-frame navigations (once per contents).
void AttachPathfinder(content::WebContents* contents);

// The directory of the profile with id |identifier| ("Default").
base::FilePath PathfinderProfilePath(NSString* identifier);

// Self-test access.
XNPathfinderCoordinator* PathfinderCoordinator();
XNPathfinderSmartCheck* PathfinderSmartCheck();
// Whether |contents| was opened by a Pathfinder route.
bool PathfinderOpenedByRoute(content::WebContents* contents);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_CHROMIUM_PATHFINDER_H_
