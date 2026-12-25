// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_tab_media.h"

#include <optional>
#include <string>
#include <vector>

#include "base/callback_list.h"
#include "base/containers/flat_map.h"
#include "base/functional/bind.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/ui/recently_audible_helper.h"
#include "chrome/browser/ui/tabs/tab_muted_utils.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "mojo/public/cpp/bindings/receiver.h"
#include "services/media_session/public/mojom/media_session.mojom.h"

namespace xenon {
namespace {

using media_session::mojom::MediaPlaybackState;
using media_session::mojom::MediaSessionInfo;

// Watches one WebContents: its audio (RecentlyAudibleHelper, the source of
// the tab strip's AUDIO_PLAYING / AUDIO_MUTING alerts), its mute state and
// its media session.
class TabMediaWatcher
    : public content::WebContentsObserver,
      public content::WebContentsUserData<TabMediaWatcher>,
      public media_session::mojom::MediaSessionObserver {
 public:
  ~TabMediaWatcher() override = default;

  TabMediaState State(id<XNTabMediaObserver> owner) {
    if (owner_ != owner) owner_ = owner;
    content::WebContents* contents = web_contents();
    TabMediaState state;
    if (!contents) {
      return state;
    }
    RecentlyAudibleHelper* helper = RecentlyAudibleHelper::FromWebContents(contents);
    // RecentlyAudibleHelper may arrive after the contents.
    if (helper && !audible_subscription_) {
      audible_subscription_ = helper->RegisterRecentlyAudibleChangedCallback(
          base::BindRepeating(&TabMediaWatcher::OnRecentlyAudibleChanged, base::Unretained(this)));
    }
    state.audible = helper ? helper->WasRecentlyAudible() : contents->IsCurrentlyAudible();
    state.muted = contents->IsAudioMuted();
    if (paused_by_user_) {
      state.playback = XNMediaPlaybackStatePausedByUser;
    } else if (playing_) {
      state.playback = XNMediaPlaybackStatePlaying;
    }
    return state;
  }

  void TogglePlayPause() {
    content::MediaSession* session =
        content::MediaSession::GetIfExists(web_contents());
    if (!session) {
      return;
    }
    if (paused_by_user_) {
      // Shows "play" until the session reports it plays again.
      session->Resume(content::MediaSession::SuspendType::kUI);
      return;
    }
    if (!playing_) {
      return;
    }
    paused_by_user_ = true;
    session->Suspend(content::MediaSession::SuspendType::kUI);
    Notify();
    // A session that refuses the suspend never reports "paused": do not keep
    // showing "play" over media that still plays.
    verify_timer_.Start(FROM_HERE, base::Seconds(1.5),
                        base::BindOnce(&TabMediaWatcher::VerifyPaused,
                                       base::Unretained(this)));
  }

  void VerifyPaused() {
    if (paused_by_user_ && playing_) {
      paused_by_user_ = false;
      Notify();
    }
  }

  // content::WebContentsObserver:
  void MediaSessionCreated(content::MediaSession* session) override {
    ObserveSession(session);
  }
  void DidUpdateAudioMutingState(bool muted) override { Notify(); }
  void OnAudioStateChanged(bool audible) override { Notify(); }
  void DidFinishNavigation(content::NavigationHandle* handle) override {
    // A new page: its media is not "paused by the user".
    if (handle->IsInPrimaryMainFrame() && handle->HasCommitted() &&
        !handle->IsSameDocument() && paused_by_user_) {
      paused_by_user_ = false;
      Notify();
    }
  }

  // media_session::mojom::MediaSessionObserver:
  void MediaSessionInfoChanged(
      media_session::mojom::MediaSessionInfoPtr info) override {
    ApplyInfo(info);
  }
  void MediaSessionMetadataChanged(
      const std::optional<media_session::MediaMetadata>& metadata) override {}
  void MediaSessionActionsChanged(
      const std::vector<media_session::mojom::MediaSessionAction>& actions)
      override {}
  void MediaSessionImagesChanged(
      const base::flat_map<media_session::mojom::MediaSessionImageType,
                           std::vector<media_session::MediaImage>>& images)
      override {}
  void MediaSessionPositionChanged(
      const std::optional<media_session::MediaPosition>& position) override {}

 private:
  friend class content::WebContentsUserData<TabMediaWatcher>;

  explicit TabMediaWatcher(content::WebContents* contents)
      : content::WebContentsObserver(contents),
        content::WebContentsUserData<TabMediaWatcher>(*contents) {
    if (content::MediaSession* session =
            content::MediaSession::GetIfExists(contents)) {
      ObserveSession(session);
      ApplyInfo(session->GetMediaSessionInfoSync());
    }
  }

  void ObserveSession(content::MediaSession* session) {
    if (receiver_.is_bound()) {
      receiver_.reset();
    }
    session->AddObserver(receiver_.BindNewPipeAndPassRemote());
  }

  void OnRecentlyAudibleChanged(bool was_audible) { Notify(); }

  void ApplyInfo(const media_session::mojom::MediaSessionInfoPtr& info) {
    const bool active = info && info->state != MediaSessionInfo::SessionState::kInactive;
    const bool playing = active && info->playback_state == MediaPlaybackState::kPlaying;
    const bool paused_by_user = paused_by_user_ && active && !playing;
    if (playing == playing_ && paused_by_user == paused_by_user_) {
      return;
    }
    playing_ = playing;
    paused_by_user_ = paused_by_user;
    Notify();
  }

  void Notify() {
    if (auto* contents = web_contents()) [owner_ tabChangedForContents:contents];
  }

  __weak id<XNTabMediaObserver> owner_ = nil;
  bool playing_ = false;
  bool paused_by_user_ = false;
  base::OneShotTimer verify_timer_;
  base::CallbackListSubscription audible_subscription_;
  mojo::Receiver<media_session::mojom::MediaSessionObserver> receiver_{this};

  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

WEB_CONTENTS_USER_DATA_KEY_IMPL(TabMediaWatcher);

}  // namespace

TabMediaState GetTabMediaState(content::WebContents* contents, id<XNTabMediaObserver> owner) {
  if (!contents) {
    return {};
  }
  return TabMediaWatcher::GetOrCreateForWebContents(contents)->State(owner);
}

void ToggleTabMute(content::WebContents* contents) {
  if (!contents) {
    return;
  }
  SetTabAudioMuted(contents, !contents->IsAudioMuted(),
                   TabMutedReason::kAudioIndicator, std::string());
}

void ToggleTabPlayPause(content::WebContents* contents) {
  if (!contents) {
    return;
  }
  TabMediaWatcher::GetOrCreateForWebContents(contents)->TogglePlayPause();
}

}  // namespace xenon
