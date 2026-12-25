// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#include "chrome/browser/ui/cocoa/xenon/chromium/xn_welcome_favicons.h"

#import <AppKit/AppKit.h>

#include <memory>
#include <optional>
#include <utility>

#include "base/containers/flat_set.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/favicon/core/favicon_service.h"
#include "components/favicon_base/favicon_types.h"
#include "components/keyed_service/core/service_access_type.h"
#include "net/base/load_flags.h"
#include "net/traffic_annotation/network_traffic_annotation.h"
#include "services/network/public/cpp/resource_request.h"
#include "services/network/public/cpp/shared_url_loader_factory.h"
#include "services/network/public/cpp/simple_url_loader.h"
#include "services/network/public/mojom/fetch_api.mojom.h"
#include "ui/gfx/image/image.h"
#include "url/gurl.h"

namespace xenon {

namespace {

constexpr size_t kMaxPageBytes = 512 * 1024;
constexpr size_t kMaxIconBytes = 1024 * 1024;

constexpr net::NetworkTrafficAnnotationTag kAnnotation = net::DefineNetworkTrafficAnnotation(
    "xenon_welcome_app_icons", R"(
      semantics {
        sender: "Xenon welcome"
        description:
          "On first launch the welcome lets the user pick apps for their "
          "sidebar favorites. For each picked app only, the browser loads the "
          "app's page once to find its icon (apple-touch-icon or link "
          "rel=icon, else /favicon.ico) and loads that icon, so the new "
          "favorites show real icons in the first window."
        trigger: "Leaving the welcome's Apps page with apps picked."
        data: "The page and icon URLs. No cookies or credentials."
        destination: WEBSITE
      }
      policy {
        cookies_allowed: NO
        setting: "Pick no apps in the welcome (Skip for now)."
        policy_exception_justification: "Not implemented."
      })");

std::unique_ptr<network::SimpleURLLoader> MakeLoader(const GURL& url, const char* accept) {
  auto request = std::make_unique<network::ResourceRequest>();
  request->url = url;
  request->method = "GET";
  request->credentials_mode = network::mojom::CredentialsMode::kOmit;
  request->load_flags = net::LOAD_DO_NOT_SAVE_COOKIES;
  request->headers.SetHeader("Accept", accept);
  return network::SimpleURLLoader::Create(std::move(request), kAnnotation);
}

// |image| drawn at 16 pt with 1x and 2x pixels (what the favicon database
// stores), or nil when it does not decode.
NSImage* FaviconSized(NSData* data) {
  NSImage* source = data.length ? [[NSImage alloc] initWithData:data] : nil;
  if (!source || source.size.width <= 0 || source.size.height <= 0) {
    return nil;
  }
  NSImage* out = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
  for (NSInteger pixels : {16, 32}) {
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:nullptr
                      pixelsWide:pixels
                      pixelsHigh:pixels
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    rep.size = NSMakeSize(16, 16);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    [source drawInRect:NSMakeRect(0, 0, 16, 16)
              fromRect:NSZeroRect
             operation:NSCompositingOperationCopy
              fraction:1];
    [NSGraphicsContext restoreGraphicsState];
    [out addRepresentation:rep];
  }
  return out;
}

// One page: its HTML, then its icon, then the store. Owns itself until done.
class IconFetch {
 public:
  IconFetch(Profile* profile, GURL page, base::OnceCallback<void(bool)> done)
      : profile_(profile->GetWeakPtr()), page_(std::move(page)), done_(std::move(done)) {}

  void Start() {
    loader_ = MakeLoader(page_, "text/html");
    loader_->SetAllowHttpErrorResults(false);
    loader_->DownloadToString(profile_->GetURLLoaderFactory().get(),
                              base::BindOnce(&IconFetch::OnPage, base::Unretained(this)),
                              kMaxPageBytes);
  }

 private:
  void OnPage(std::optional<std::string> body) {
    if (!profile_) {
      return Finish(false);
    }
    const GURL final_url = loader_->GetFinalURL().is_valid() ? loader_->GetFinalURL() : page_;
    std::string icon = body ? WelcomeIconURLFromHTML(*body, final_url.spec()) : std::string();
    GURL icon_url(icon);
    if (!icon_url.is_valid() || !icon_url.SchemeIsHTTPOrHTTPS()) {
      icon_url = final_url.GetWithEmptyPath().Resolve("/favicon.ico");
      tried_ico_ = true;
    }
    FetchIcon(icon_url);
  }

  void FetchIcon(const GURL& icon_url) {
    icon_url_ = icon_url;
    loader_ = MakeLoader(icon_url, "image/*");
    loader_->DownloadToString(profile_->GetURLLoaderFactory().get(),
                              base::BindOnce(&IconFetch::OnIcon, base::Unretained(this)),
                              kMaxIconBytes);
  }

  void OnIcon(std::optional<std::string> body) {
    if (!profile_) {
      return Finish(false);
    }
    NSImage* image = nil;
    if (body && !body->empty()) {
      image = FaviconSized([NSData dataWithBytes:body->data() length:body->size()]);
    }
    if (!image) {
      // The named icon failed (or is SVG on an old macOS): /favicon.ico once.
      if (!tried_ico_) {
        tried_ico_ = true;
        return FetchIcon(page_.GetWithEmptyPath().Resolve("/favicon.ico"));
      }
      return Finish(false);
    }
    favicon::FaviconService* service = FaviconServiceFactory::GetForProfile(
        profile_.get(), ServiceAccessType::EXPLICIT_ACCESS);
    if (!service) {
      return Finish(false);
    }
    service->SetFavicons({page_}, icon_url_, favicon_base::IconType::kFavicon, gfx::Image(image));
    Finish(true);
  }

  void Finish(bool stored) {
    std::move(done_).Run(stored);
    delete this;
  }

  base::WeakPtr<Profile> profile_;
  const GURL page_;
  GURL icon_url_;
  bool tried_ico_ = false;
  std::unique_ptr<network::SimpleURLLoader> loader_;
  base::OnceCallback<void(bool)> done_;
};

// A link tag's attribute value (lowercased name), unquoted.
NSString* Attribute(NSString* tag, NSString* name) {
  NSString* pattern = [NSString
      stringWithFormat:@"\\s%@\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", name];
  NSRegularExpression* re =
      [NSRegularExpression regularExpressionWithPattern:pattern
                                                options:NSRegularExpressionCaseInsensitive
                                                  error:nil];
  NSTextCheckingResult* m = [re firstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
  if (!m) {
    return nil;
  }
  for (NSUInteger i = 1; i <= 3; i++) {
    NSRange r = [m rangeAtIndex:i];
    if (r.location != NSNotFound) {
      return [tag substringWithRange:r];
    }
  }
  return nil;
}

// The largest edge in a sizes="..." value (0 = unknown, "any" = big).
NSInteger LargestSize(NSString* sizes) {
  if ([sizes.lowercaseString containsString:@"any"]) {
    return 1024;
  }
  NSInteger best = 0;
  for (NSString* part in [sizes componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
    best = MAX(best, [[part.lowercaseString componentsSeparatedByString:@"x"].firstObject integerValue]);
  }
  return best;
}

}  // namespace

std::string WelcomeIconURLFromHTML(const std::string& html, const std::string& page_url) {
  @autoreleasepool {
    NSString* text = [[NSString alloc] initWithBytes:html.data()
                                              length:html.size()
                                            encoding:NSUTF8StringEncoding]
                         ?: [[NSString alloc] initWithBytes:html.data()
                                                     length:html.size()
                                                   encoding:NSISOLatin1StringEncoding];
    if (!text.length) {
      return std::string();
    }
    NSRegularExpression* links =
        [NSRegularExpression regularExpressionWithPattern:@"<link\\b[^>]*>"
                                                  options:NSRegularExpressionCaseInsensitive
                                                    error:nil];
    NSString* touch = nil;
    NSInteger touchSize = -1;
    NSString* icon = nil;
    NSInteger iconSize = -1;
    for (NSTextCheckingResult* m in [links matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
      NSString* tag = [text substringWithRange:m.range];
      NSString* rel = Attribute(tag, @"rel").lowercaseString;
      NSString* href = Attribute(tag, @"href");
      if (!rel.length || !href.length) {
        continue;
      }
      NSArray* rels = [rel componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
      const NSInteger size = LargestSize(Attribute(tag, @"sizes") ?: @"");
      if ([rels containsObject:@"apple-touch-icon"] ||
          [rels containsObject:@"apple-touch-icon-precomposed"]) {
        if (size > touchSize) {
          touch = href;
          touchSize = size;
        }
      } else if ([rels containsObject:@"icon"]) {
        if (size > iconSize) {
          icon = href;
          iconSize = size;
        }
      }
    }
    NSString* chosen = touch ?: icon;
    if (!chosen) {
      return std::string();
    }
    chosen = [chosen stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    GURL resolved = GURL(page_url).Resolve(base::SysNSStringToUTF8(chosen));
    return resolved.is_valid() && resolved.SchemeIsHTTPOrHTTPS() ? resolved.spec() : std::string();
  }
}

void PrefetchWelcomeFavicons(Profile* profile,
                             NSArray<NSString*>* page_urls,
                             void (^completion)(NSArray<NSString*>* stored)) {
  void (^done)(NSArray<NSString*>*) = [completion copy];
  NSMutableArray<NSString*>* pages = [NSMutableArray array];
  for (NSString* url in page_urls) {
    GURL gurl(base::SysNSStringToUTF8(url));
    if (gurl.is_valid() && gurl.SchemeIsHTTPOrHTTPS() && ![pages containsObject:url]) {
      [pages addObject:url];
    }
  }
  if (!profile || !pages.count) {
    if (done) {
      dispatch_async(dispatch_get_main_queue(), ^{
        done(@[]);
      });
    }
    return;
  }
  __block NSInteger pending = (NSInteger)pages.count;
  NSMutableArray<NSString*>* stored = [NSMutableArray array];
  for (NSString* url in pages) {
    auto* fetch = new IconFetch(profile, GURL(base::SysNSStringToUTF8(url)),
                                base::BindOnce(^(bool ok) {
                                  if (ok) {
                                    [stored addObject:url];
                                  }
                                  if (--pending == 0 && done) {
                                    done([stored copy]);
                                  }
                                }));
    fetch->Start();
  }
}

}  // namespace xenon
