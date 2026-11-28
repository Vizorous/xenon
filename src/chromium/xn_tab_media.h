// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Media state of a WebContents for the Xenon tab rows' media buttons: the
// tab alert state (audible / muted) and the media session's playback state,
// plus "paused by the user" (Xenon's pause button) until the media plays
// again or the tab navigates. One watcher per WebContents (user data), so
// the state follows a tab into another window; models are told about changes
// through XNTabMediaDidChangeNotification.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_TAB_MEDIA_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_TAB_MEDIA_H_

#import <Foundation/Foundation.h>

#import "chrome/browser/ui/cocoa/xenon/xn_browser_model.h"

namespace content {
class WebContents;
}

// Posted (object nil) when a WebContents' audible / muted / playback state
// changed. userInfo[XNTabMediaContentsKey]: NSValue (pointer) of the
// WebContents; compare it only, never dereference a stale one.
extern NSNotificationName const XNTabMediaDidChangeNotification;
extern NSString* const XNTabMediaContentsKey;

namespace xenon {

struct TabMediaState {
  // Recently audible (tab alert AUDIO_PLAYING or AUDIO_MUTING).
  bool audible = false;
  bool muted = false;
  XNMediaPlaybackState playback = XNMediaPlaybackStateNone;
};

// Starts watching |contents| (idempotent) and returns its current state.
TabMediaState GetTabMediaState(content::WebContents* contents);
// Mutes / unmutes |contents| as the tab strip's speaker does.
void ToggleTabMute(content::WebContents* contents);
// Playing: suspends the media session (kUI) and marks it paused by the
// user. Paused by the user: resumes it.
void ToggleTabPlayPause(content::WebContents* contents);

}  // namespace xenon

#endif  // CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_TAB_MEDIA_H_
