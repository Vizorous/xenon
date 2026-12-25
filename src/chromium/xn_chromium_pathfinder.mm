// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_pathfinder.h"

#import <AppKit/AppKit.h>

#include <memory>
#include <optional>
#include <string>

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_attributes_entry.h"
#include "chrome/browser/profiles/profile_attributes_storage.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xenon_prefs.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#include "chrome/browser/ui/navigator/browser_navigator.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "components/prefs/pref_service.h"
#include "components/tabs/public/tab_interface.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "net/base/isolation_info.h"
#include "net/base/net_errors.h"
#include "net/cookies/site_for_cookies.h"
#include "net/http/http_response_headers.h"
#include "net/traffic_annotation/network_traffic_annotation.h"
#include "services/network/public/cpp/resource_request.h"
#include "services/network/public/cpp/simple_url_loader.h"
#include "services/network/public/mojom/fetch_api.mojom.h"
#include "services/network/public/mojom/url_response_head.mojom.h"
#include "url/gurl.h"
#include "url/origin.h"

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_window_host.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_space_registry.h"
#import "chrome/browser/ui/cocoa/xenon/xn_browser_window_controller.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder.h"
#import "chrome/browser/ui/cocoa/xenon/xn_pathfinder_popup.h"
#import "chrome/browser/ui/cocoa/xenon/xn_space_pattern.h"
#import "chrome/browser/ui/cocoa/xenon/xn_theme.h"

// The context handed to the coordinator: a weak handle on the tab.
@interface XNPFContext : NSObject {
 @public
  base::WeakPtr<content::WebContents> contents;
}
@end
@implementation XNPFContext
@end

namespace xenon {

namespace {

XNPathfinderCoordinator* g_coordinator = nil;
XNPathfinderSmartCheck* g_smart = nil;
id g_host = nil;
id g_prober = nil;
bool g_installed = false;

std::string ProfileIdOf(Profile* profile) {
  return profile->GetPath().BaseName().AsUTF8Unsafe();
}

base::FilePath PathOfProfile(NSString* identifier) {
  return g_browser_process->profile_manager()->user_data_dir().Append(
      base::FilePath::FromUTF8Unsafe(base::SysNSStringToUTF8(identifier)));
}

// The Space's own colour (its first background point), or the macOS accent
// when it has none.
NSColor* ColorForSpace(XNStoredSpace* space) {
  NSString* hex = space.backgroundHexes.firstObject;
  return (hex ? XNColorFromHexString(hex) : nil) ?: XNTheme.accent;
}

NSArray<XNPathfinderProfile*>* ListProfiles() {
  ProfileManager* pm = g_browser_process->profile_manager();
  NSMutableArray* out = [NSMutableArray array];
  for (ProfileAttributesEntry* entry :
       pm->GetProfileAttributesStorage().GetAllProfilesAttributesSortedByNameWithCheck()) {
    if (entry->IsOmitted()) {
      continue;
    }
    NSString* name = base::SysUTF16ToNSString(entry->GetName());
    NSString* ident = base::SysUTF8ToNSString(entry->GetPath().BaseName().AsUTF8Unsafe());
    XNStoredSpace* space = [XNSpaceRegistry.shared spaceForProfileDir:ident];
    // The Space's icon (emoji or symbol); the name's initial outside a Space.
    NSString* glyph = space.emoji.length ? space.emoji
                      : name.length      ? [[name substringToIndex:1] uppercaseString]
                                         : @"?";
    const bool loaded = pm->GetProfileByPath(entry->GetPath()) != nullptr;
    [out addObject:[XNPathfinderProfile profileWithID:ident
                                                 name:name
                                                glyph:glyph
                                                color:ColorForSpace(space)
                                               loaded:loaded]];
  }
  return out;
}

BOOL IsPrivate(Profile* profile) {
  return profile->IsOffTheRecord() || profile->IsGuestSession();
}

// ---- Per-tab observer -------------------------------------------------------

class PathfinderTab : public content::WebContentsObserver,
                      public content::WebContentsUserData<PathfinderTab> {
 public:
  ~PathfinderTab() override = default;
  bool opened_by_route = false;

 private:
  friend class content::WebContentsUserData<PathfinderTab>;
  explicit PathfinderTab(content::WebContents* contents)
      : content::WebContentsObserver(contents),
        content::WebContentsUserData<PathfinderTab>(*contents) {}

  XNPFContext* Context() {
    XNPFContext* ctx = [[XNPFContext alloc] init];
    ctx->contents = web_contents()->GetWeakPtr();
    return ctx;
  }

  void DidFinishNavigation(content::NavigationHandle* handle) override {
    if (!handle->IsInPrimaryMainFrame() || !handle->HasCommitted() || handle->IsSameDocument()) {
      return;
    }
    pending_ = nil;
    if (!g_coordinator) {
      return;
    }
    Profile* profile = Profile::FromBrowserContext(web_contents()->GetBrowserContext());
    XNPathfinderNavigation* nav = [[XNPathfinderNavigation alloc] init];
    const auto& chain = handle->GetRedirectChain();
    nav.url = base::SysUTF8ToNSString((chain.empty() ? handle->GetURL() : chain.front()).spec());
    if (!chain.empty() && chain.front() != handle->GetURL()) {
      nav.finalURL = base::SysUTF8ToNSString(handle->GetURL().spec());
    }
    nav.sourceProfileID = base::SysUTF8ToNSString(ProfileIdOf(profile));
    nav.privateWindow = IsPrivate(profile);
    nav.mainFrame = YES;
    nav.openedByRoute = opened_by_route;
    nav.responseStatus =
        handle->GetResponseHeaders() ? handle->GetResponseHeaders()->response_code() : 0;
    nav.title = nav.responseStatus == 200 ? nil : @"";
    XNPathfinderDecision* d = [g_coordinator handleNavigation:nav context:Context()];
    if (d.kind == XNPathfinderDecisionNone && nav.awaitingTitle) {
      pending_ = nav;  // A 200: the title decides, at the end of the load.
    }
  }

  void DidStopLoading() override {
    XNPathfinderNavigation* nav = pending_;
    pending_ = nil;
    if (!nav || !g_coordinator) {
      return;
    }
    nav.title = base::SysUTF16ToNSString(web_contents()->GetTitle());
    [g_coordinator handleNavigation:nav context:Context()];
  }

  XNPathfinderNavigation* pending_ = nil;
  WEB_CONTENTS_USER_DATA_KEY_DECL();
};

WEB_CONTENTS_USER_DATA_KEY_IMPL(PathfinderTab);

BrowserWindowInterface* BrowserOf(content::WebContents* contents) {
  tabs::TabInterface* tab = tabs::TabInterface::MaybeGetFromContents(contents);
  return tab ? tab->GetBrowserWindowInterface() : nullptr;
}

void CloseTab(content::WebContents* contents) {
  BrowserWindowInterface* b = contents ? BrowserOf(contents) : nullptr;
  if (!b) {
    return;
  }
  TabStripModel* strip = b->GetTabStripModel();
  const int index = strip->GetIndexOfWebContents(contents);
  if (index >= 0 && strip->count() > 1) {
    strip->CloseWebContentsAt(index, TabCloseTypes::CLOSE_NONE);
  }
}

}  // namespace

}  // namespace xenon

// ---- Host -------------------------------------------------------------------

@interface XNPFHost : NSObject <XNPathfinderHost>
@end

@implementation XNPFHost

- (void)pathfinder:(XNPathfinderCoordinator*)coordinator
    showSuggestion:(XNPathfinderSuggestion*)suggestion
        forContext:(XNPFContext*)context {
  content::WebContents* contents = context->contents.get();
  BrowserWindowInterface* b = contents ? xenon::BrowserOf(contents) : nullptr;
  if (!b) {
    return;
  }
  tabs::TabInterface* active = b->GetActiveTabInterface();
  if (!active || active->GetContents() != contents) {
    return;  // Only the tab the user is looking at is worth a popup.
  }
  xenon::XenonWindow* xw = xenon::XenonWindow::FromBrowser(b);
  // One window for every Space: a route already switching the window to
  // another Space (Auto) shows its toast there, where the user looks.
  if (XNWindowHost* host = [XNWindowHost hostOfBrowser:b]) {
    if (xenon::XenonWindow* target = [host windowForSpace:host.targetSpaceID]) {
      xw = target;
    }
  }
  if (xw && xw->ShellShowsThis()) {
    [xw->controller() showPathfinderSuggestion:suggestion];
  }
}

- (void)pathfinder:(XNPathfinderCoordinator*)coordinator
           openURL:(NSString*)url
         inProfile:(XNPathfinderProfile*)profile
        forContext:(XNPFContext*)context
     closeOriginal:(BOOL)closeOriginal
        completion:(void (^)(dispatch_block_t))completion {
  base::WeakPtr<content::WebContents> original = context->contents;
  const GURL gurl(base::SysNSStringToUTF8(url));
  void (^done)(dispatch_block_t) = [completion copy];
  // Spaces are profiles: a target profile that backs a Space of the source
  // tab's Xenon window opens there (the window switches to that Space),
  // never as a separate browser window.
  if (content::WebContents* source = original.get()) {
    BrowserWindowInterface* b = xenon::BrowserOf(source);
    xenon::XenonWindow* xw = b ? xenon::XenonWindow::FromBrowser(b) : nullptr;
    XNWindowHost* group = xw ? [XNWindowHost hostOfModel:xw->model()] : nil;
    XNStoredSpace* space = [XNSpaceRegistry.shared spaceForProfileDir:profile.identifier];
    if (group && space && [group isSpaceReady:space.identifier]) {
      content::WebContents* opened = [group openURL:gurl inSpace:space.identifier];
      if (opened) {
        xenon::PathfinderTab::CreateForWebContents(opened);
        xenon::PathfinderTab::FromWebContents(opened)->opened_by_route = true;
        if (closeOriginal && source->GetController().GetEntryCount() <= 1) {
          xenon::CloseTab(source);
        }
        base::WeakPtr<content::WebContents> opened_weak = opened->GetWeakPtr();
        done(^{
          xenon::CloseTab(opened_weak.get());
        });
        return;
      }
    }
  }
  g_browser_process->profile_manager()->LoadProfileByPath(
      xenon::PathfinderProfilePath(profile.identifier), false,
      base::BindOnce(
          [](GURL gurl, base::WeakPtr<content::WebContents> original, bool close_original,
             void (^done)(dispatch_block_t), Profile* target) {
            if (!target) {
              done(nil);
              return;
            }
            NavigateParams params(target, gurl, ui::PAGE_TRANSITION_LINK);
            params.disposition = WindowOpenDisposition::kNewForegroundTab;
            params.window_action = NavigateParams::WindowAction::kShowWindow;
            Navigate(&params);
            content::WebContents* opened = params.navigated_or_inserted_contents;
            base::WeakPtr<content::WebContents> opened_weak =
                opened ? opened->GetWeakPtr() : nullptr;
            if (opened) {
              xenon::PathfinderTab::CreateForWebContents(opened);
              xenon::PathfinderTab::FromWebContents(opened)->opened_by_route = true;
            }
            if (close_original && original &&
                original->GetController().GetEntryCount() <= 1) {
              xenon::CloseTab(original.get());
            }
            if (opened_weak) {
              done(^{ xenon::CloseTab(opened_weak.get()); });
            } else {
              done(nil);
            }
          },
          gurl, original, closeOriginal, done));
}

@end

// ---- Prober -----------------------------------------------------------------

@interface XNPFProber : NSObject <XNPathfinderProber>
@end

@implementation XNPFProber

- (void)probeURL:(NSString*)url
       inProfile:(XNPathfinderProfile*)profile
      completion:(void (^)(XNPathfinderProbeResult*))completion {
  void (^done)(XNPathfinderProbeResult*) = [completion copy];
  g_browser_process->profile_manager()->LoadProfileByPath(
      xenon::PathfinderProfilePath(profile.identifier), false,
      base::BindOnce(
          [](GURL gurl, void (^done)(XNPathfinderProbeResult*), Profile* target) {
            if (!target) {
              done([XNPathfinderProbeResult resultWithStatus:0 finalURL:nil body:nil]);
              return;
            }
            net::NetworkTrafficAnnotationTag tag = net::DefineNetworkTrafficAnnotation(
                "xenon_pathfinder_access_probe", R"(
              semantics {
                sender: "Xenon Pathfinder"
                description:
                  "When the opt-in 'Check access across profiles' setting is on and a "
                  "Google document link ended at a sign-in or access-denied page, the "
                  "browser asks the same address once with each other open profile's own "
                  "sign-in, to suggest a profile that can open it."
                trigger: "A page load ending in 401, 403, a sign-in redirect or a "
                         "'You need access' title, on a Google document site."
                data: "The document URL. No body, no cookies from other profiles."
                destination: GOOGLE_OWNED_SERVICE
              }
              policy {
                cookies_allowed: YES
                cookies_store: "The probed profile's own cookie store."
                setting: "Settings > Pathfinder > Check access across profiles (off by default)."
                policy_exception_justification: "Not implemented."
              })");
            auto request = std::make_unique<network::ResourceRequest>();
            request->url = gurl;
            request->method = "GET";
            request->credentials_mode = network::mojom::CredentialsMode::kInclude;
            const url::Origin origin = url::Origin::Create(gurl);
            request->site_for_cookies = net::SiteForCookies::FromUrl(gurl);
            request->is_outermost_main_frame = true;
            request->trusted_params = network::ResourceRequest::TrustedParams();
            request->trusted_params->isolation_info = net::IsolationInfo::Create(
                net::IsolationInfo::RequestType::kMainFrame, origin, origin,
                request->site_for_cookies);
            request->headers.SetHeader("Accept", "text/html");
            std::unique_ptr<network::SimpleURLLoader> loader =
                network::SimpleURLLoader::Create(std::move(request), tag);
            loader->SetAllowHttpErrorResults(true);
            loader->SetAllowPartialResults(true);
            network::SimpleURLLoader* raw = loader.get();
            raw->DownloadToString(
                target->GetURLLoaderFactory().get(),
                base::BindOnce(
                    [](std::unique_ptr<network::SimpleURLLoader> loader,
                       void (^done)(XNPathfinderProbeResult*), std::optional<std::string> body) {
                      int status = 0;
                      if (loader->ResponseInfo() && loader->ResponseInfo()->headers) {
                        status = loader->ResponseInfo()->headers->response_code();
                      }
                      done([XNPathfinderProbeResult
                          resultWithStatus:status
                                  finalURL:base::SysUTF8ToNSString(loader->GetFinalURL().spec())
                                      body:body.has_value() ? base::SysUTF8ToNSString(*body) : nil]);
                    },
                    std::move(loader), done),
                256 * 1024);
          },
          GURL(base::SysNSStringToUTF8(url)), done));
}

@end

namespace xenon {

base::FilePath PathfinderProfilePath(NSString* identifier) {
  return PathOfProfile(identifier);
}

void EnsurePathfinder() {
  if (g_installed || !g_browser_process || !g_browser_process->local_state()) {
    return;
  }
  g_installed = true;
  XNPathfinderStore* store = [[XNPathfinderStore alloc]
      initWithLoader:^NSDictionary* {
        PrefService* ls = g_browser_process->local_state();
        if (!ls) {
          return nil;
        }
        NSString* json = base::SysUTF8ToNSString(ls->GetString(xprefs::kPathfinder));
        NSData* data = [json dataUsingEncoding:NSUTF8StringEncoding];
        id obj = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
      }
      saver:^(NSDictionary* dict) {
        PrefService* ls = g_browser_process->local_state();
        NSData* data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
        if (ls && data) {
          ls->SetString(xprefs::kPathfinder,
                        std::string(static_cast<const char*>(data.bytes), data.length));
        }
      }];
  store.profilesProvider = ^NSArray<XNPathfinderProfile*>* {
    return ListProfiles();
  };
  XNPathfinderStore.shared = store;
  g_smart = [[XNPathfinderSmartCheck alloc] init];
  g_prober = [[XNPFProber alloc] init];
  g_smart.prober = g_prober;
  g_coordinator = [[XNPathfinderCoordinator alloc] initWithStore:store smartCheck:g_smart];
  g_host = [[XNPFHost alloc] init];
  g_coordinator.host = g_host;
  [NSNotificationCenter.defaultCenter addObserverForName:@"XNPathfinderClearAccessCache"
                                                  object:nil
                                                   queue:nil
                                              usingBlock:^(NSNotification*) {
                                                [g_smart clearCache];
                                              }];
}

void AttachPathfinder(content::WebContents* contents) {
  if (!contents) {
    return;
  }
  EnsurePathfinder();
  PathfinderTab::CreateForWebContents(contents);
}

XNPathfinderCoordinator* PathfinderCoordinator() { return g_coordinator; }
XNPathfinderSmartCheck* PathfinderSmartCheck() { return g_smart; }

bool PathfinderOpenedByRoute(content::WebContents* contents) {
  PathfinderTab* tab = contents ? PathfinderTab::FromWebContents(contents) : nullptr;
  return tab && tab->opened_by_route;
}

}  // namespace xenon
