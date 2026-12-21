// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.

#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_autocomplete.h"

#include <algorithm>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "base/feature_list.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/time/time.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_scheme_classifier.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#import "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_browser_model.h"
#include "chrome/browser/ui/cocoa/xenon/chromium/xn_chromium_window.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_types.h"
#include "components/omnibox/browser/autocomplete_classifier.h"
#include "components/omnibox/browser/autocomplete_controller.h"
#include "components/omnibox/browser/autocomplete_controller_config.h"
#include "components/omnibox/browser/autocomplete_enums.h"
#include "components/omnibox/browser/autocomplete_input.h"
#include "components/omnibox/browser/autocomplete_match.h"
#include "components/omnibox/browser/autocomplete_match_type.h"
#include "components/omnibox/browser/autocomplete_result.h"
#include "components/omnibox/browser/shortcuts_backend.h"
#include "components/omnibox/common/omnibox_features.h"
#include "components/search_engines/template_url_service.h"
#include "content/public/browser/web_contents.h"
#include "third_party/metrics_proto/omnibox_event.pb.h"
#include "third_party/metrics_proto/omnibox_focus_type.pb.h"
#include "ui/base/page_transition_types.h"
#include "url/gurl.h"

@interface XNChromiumAutocompleteSession ()
- (void)resultChanged;
@end

namespace {

class Observer : public AutocompleteController::Observer {
 public:
  explicit Observer(XNChromiumAutocompleteSession* owner) : owner_(owner) {}
  void OnResultChanged(AutocompleteController* controller,
                       bool default_match_changed) override {
    [owner_ resultChanged];
  }

 private:
  __weak XNChromiumAutocompleteSession* owner_;
};

// Ranges of |text| styled MATCH by |classes| (a run-length list of styles).
NSArray<NSValue*>* MatchRanges(const std::u16string& text,
                               const ACMatchClassifications& classes) {
  NSMutableArray<NSValue*>* out = [NSMutableArray array];
  for (size_t i = 0; i < classes.size(); ++i) {
    if (!(classes[i].style & ACMatchClassification::MATCH)) {
      continue;
    }
    size_t start = classes[i].offset;
    size_t end = i + 1 < classes.size() ? classes[i + 1].offset : text.size();
    if (start < end && end <= text.size()) {
      [out addObject:[NSValue valueWithRange:NSMakeRange(start, end - start)]];
    }
  }
  return out;
}

bool IsTabSwitch(const AutocompleteMatch& m) {
  return m.has_tab_match.value_or(false) ||
         m.type == omnibox::AutocompleteMatchType::kOpenTab;
}

}  // namespace

@implementation XNChromiumAutocompleteSession {
  __weak XNChromiumBrowserModel* _model;
  raw_ptr<Profile> _profile;
  std::unique_ptr<ChromeAutocompleteSchemeClassifier> _schemeClassifier;
  std::unique_ptr<AutocompleteController> _controller;
  std::unique_ptr<Observer> _observer;
  AutocompleteInput _input;
  // The rows last published: autocomplete matches, or (empty input) recent
  // history pages with an empty match.
  std::vector<AutocompleteMatch> _shown;
  std::vector<GURL> _shownURLs;
  // Recent history for empty input.
  std::vector<std::pair<GURL, std::u16string>> _recent;
  base::CancelableTaskTracker _historyTracker;
  base::TimeTicks _startTime;
  BOOL _stopped;
}

@synthesize onUpdate = _onUpdate;

- (instancetype)initWithModel:(XNChromiumBrowserModel*)model
                      profile:(Profile*)profile {
  if ((self = [super init])) {
    _model = model;
    _profile = profile;
    _schemeClassifier = std::make_unique<ChromeAutocompleteSchemeClassifier>(profile);
    AutocompleteControllerConfig config{
        .provider_types = AutocompleteClassifier::DefaultOmniboxProviders()};
    _controller = std::make_unique<AutocompleteController>(
        std::make_unique<ChromeAutocompleteProviderClient>(profile), config);
    _observer = std::make_unique<Observer>(self);
    _controller->AddObserver(_observer.get());
  }
  return self;
}

- (void)dealloc {
  [self teardown];
}

- (void)teardown {
  _historyTracker.TryCancelAll();
  if (_controller) {
    _controller->Stop(AutocompleteStopReason::kClobbered);
    _controller->RemoveObserver(_observer.get());
  }
}

- (BOOL)stopped {
  return _stopped;
}

- (BOOL)done {
  return !_controller || _controller->done();
}

- (void)stop {
  if (_stopped) return;
  _stopped = YES;
  _onUpdate = nil;
  [self teardown];
}

- (void)startWithText:(NSString*)text
                   newTab:(BOOL)newTab
    preventInlineAutocomplete:(BOOL)preventInline {
  if (_stopped || !_controller) return;
  XNChromiumBrowserModel* model = _model;
  content::WebContents* active = model.activeContents;
  std::u16string utext = base::SysNSStringToUTF16(text ?: @"");
  using metrics::OmniboxEventProto;
  OmniboxEventProto::PageClassification page =
      newTab ? OmniboxEventProto::INSTANT_NTP_WITH_OMNIBOX_AS_STARTING_FOCUS
             : OmniboxEventProto::OTHER;
  bool https = base::FeatureList::IsEnabled(omnibox::kDefaultTypedNavigationsToHttps);
  _input = AutocompleteInput(utext, utext.size(), page, *_schemeClassifier,
                             utext.empty() ? false : https);
  if (!newTab && active) {
    _input.set_current_url(active->GetLastCommittedURL());
    _input.set_current_title(active->GetTitle());
  }
  _input.set_prevent_inline_autocomplete(preventInline);
  _historyTracker.TryCancelAll();
  _recent.clear();
  if (utext.empty()) {
    // Zero suggest (what the profile allows), topped up with recent history.
    _input.set_focus_type(metrics::OmniboxFocusType::INTERACTION_FOCUS);
    [self queryRecentHistory];
  }
  _startTime = base::TimeTicks::Now();
  _controller->Start(_input);
}

- (void)queryRecentHistory {
  history::HistoryService* history =
      _controller->autocomplete_provider_client()->GetHistoryService();
  if (!history) return;
  history::QueryOptions options;
  options.max_count = 24;
  options.duplicate_policy = history::QueryOptions::REMOVE_ALL_DUPLICATES;
  __weak XNChromiumAutocompleteSession* weakSelf = self;
  history->QueryHistory(
      std::u16string(), options,
      base::BindOnce(^(history::QueryResults results) {
        XNChromiumAutocompleteSession* strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_stopped) return;
        for (const history::URLResult& r : results) {
          const GURL& url = r.url();
          if (!url.SchemeIsHTTPOrHTTPS()) continue;
          strongSelf->_recent.emplace_back(url, r.title());
        }
        [strongSelf resultChanged];
      }),
      &_historyTracker);
}

// The open tab (in any Xenon window of this profile) showing |url|.
- (XNTab*)openTabForURL:(const GURL&)url model:(XNChromiumBrowserModel**)owner {
  TemplateURLService* turls =
      _controller->autocomplete_provider_client()->GetTemplateURLService();
  GURL want = AutocompleteMatch::GURLToStrippedGURL(url, _input, turls, std::u16string(),
                                                    /*keep_search_intent_params=*/true);
  XNChromiumBrowserModel* mine = _model;
  std::vector<XNChromiumBrowserModel*> models;
  if (mine) models.push_back(mine);
  for (xenon::XenonWindow* w : xenon::XenonWindow::All()) {
    if (w->model() && w->model() != mine && w->browser()->GetProfile() == _profile) {
      models.push_back(w->model());
    }
  }
  for (XNChromiumBrowserModel* m : models) {
    XNTab* found = [m tabWhereContents:^BOOL(content::WebContents* contents) {
      GURL have = AutocompleteMatch::GURLToStrippedGURL(
          contents->GetLastCommittedURL(), _input, turls, std::u16string(), true);
      return have == want;
    }];
    if (found) {
      if (owner) *owner = m;
      return found;
    }
  }
  return nil;
}

- (XNSuggestion*)suggestionForMatch:(const AutocompleteMatch&)m {
  XNSuggestion* s = [[XNSuggestion alloc] init];
  NSString* url = base::SysUTF8ToNSString(m.destination_url.spec());
  s.input = url;
  NSString* contents = base::SysUTF16ToNSString(m.contents);
  NSString* description = base::SysUTF16ToNSString(m.description);
  NSArray* contentsMatches = MatchRanges(m.contents, m.contents_class);
  NSArray* descriptionMatches = MatchRanges(m.description, m.description_class);
  if (AutocompleteMatch::IsSearchType(m.type)) {
    s.kind = m.type == omnibox::AutocompleteMatchType::kSearchWhatYouTyped
                 ? XNSuggestionKindTyped
                 : XNSuggestionKindSearch;
    s.symbol = @"magnifyingglass";
    s.title = contents;
    s.titleMatches = contentsMatches;
    s.subtitle = description.length ? description : @"Search";
    s.subtitleMatches = description.length ? descriptionMatches : nil;
  } else {
    s.kind = m.type == omnibox::AutocompleteMatchType::kUrlWhatYouTyped
                 ? XNSuggestionKindTyped
                 : XNSuggestionKindHistory;
    if (s.kind == XNSuggestionKindTyped) s.symbol = @"globe";
    // Arc style: page title first, then the URL.
    if (description.length) {
      s.title = description;
      s.titleMatches = descriptionMatches;
      s.subtitle = contents;
      s.subtitleMatches = contentsMatches;
    } else {
      s.title = contents;
      s.titleMatches = contentsMatches;
      s.subtitle = @"";
    }
  }
  if (IsTabSwitch(m)) {
    s.kind = XNSuggestionKindSwitchTab;
    s.tab = [self openTabForURL:m.destination_url model:nullptr];
    if (s.tab.title.length && !description.length) s.title = s.tab.title;
    s.subtitle = @"Switch to Tab";
    s.subtitleMatches = nil;
    s.symbol = nil;
  }
  return s;
}

- (void)resultChanged {
  if (_stopped || !_controller) return;
  const AutocompleteResult& result = _controller->result();
  std::vector<AutocompleteMatch> shown;
  std::vector<GURL> urls;
  NSMutableArray<XNSuggestion*>* rows = [NSMutableArray array];
  for (size_t i = 0; i < result.size() && rows.count < (NSUInteger)kXNCommandBarRowCount; ++i) {
    const AutocompleteMatch& m = result.match_at(i);
    if (!m.destination_url.is_valid()) continue;
    if (m.type == omnibox::AutocompleteMatchType::kNullResultMessage) continue;
    XNSuggestion* s = [self suggestionForMatch:m];
    s.matchIndex = (NSInteger)shown.size();
    shown.push_back(m);
    urls.push_back(m.destination_url);
    [rows addObject:s];
  }
  if (_input.text().empty()) {
    for (const auto& [url, title] : _recent) {
      if (rows.count >= (NSUInteger)kXNCommandBarRowCount) break;
      if (std::find(urls.begin(), urls.end(), url) != urls.end()) continue;
      XNSuggestion* s = [[XNSuggestion alloc] init];
      s.kind = XNSuggestionKindHistory;
      s.input = base::SysUTF8ToNSString(url.spec());
      s.title = title.empty() ? s.input : base::SysUTF16ToNSString(title);
      s.subtitle = s.input;
      s.matchIndex = (NSInteger)shown.size();
      shown.emplace_back();  // No match: opened as a plain URL.
      urls.push_back(url);
      [rows addObject:s];
    }
  }
  _shown = std::move(shown);
  _shownURLs = std::move(urls);
  NSString* inlineText = nil;
  const AutocompleteMatch* def = result.default_match();
  if (def && def->allowed_to_be_default_match && !def->inline_autocompletion.empty() &&
      !_input.prevent_inline_autocomplete() &&
      !_shown.empty() && _shown[0].destination_url == def->destination_url) {
    inlineText = base::SysUTF16ToNSString(def->inline_autocompletion);
  }
  if (_onUpdate) {
    _onUpdate(rows, inlineText);
  }
}

- (void)openSuggestion:(XNSuggestion*)suggestion newTab:(BOOL)newTab {
  XNChromiumBrowserModel* model = _model;
  NSInteger i = suggestion.matchIndex;
  if (!model || _stopped || i < 0 || i >= (NSInteger)_shown.size()) {
    return;
  }
  AutocompleteMatch match = _shown[i];
  GURL url = _shownURLs[i];
  AutocompleteProviderClient* client = _controller->autocomplete_provider_client();
  _controller->Stop(AutocompleteStopReason::kInteraction);
  if (!match.provider) {
    // Recent-history row (empty input).
    [model openAutocompleteURL:url
                    transition:ui::PAGE_TRANSITION_AUTO_BOOKMARK
                        newTab:newTab];
    return;
  }
  // Learning, as the omnibox does when a match is accepted: shortcuts, and
  // keyword usage for explicit keyword searches. History is recorded by the
  // navigation itself (TYPED / GENERATED from the address bar).
  if (scoped_refptr<ShortcutsBackend> shortcuts = client->GetShortcutsBackend()) {
    shortcuts->AddOrUpdateShortcut(_input.text(), match);
  }
  if (IsTabSwitch(match)) {
    XNChromiumBrowserModel* owner = nil;
    if (XNTab* tab = [self openTabForURL:match.destination_url model:&owner]) {
      [owner selectTab:tab];
      if (owner != model) {
        [owner activateWindow];
      }
      return;
    }
  }
  TemplateURLService* turls = client->GetTemplateURLService();
  if (TemplateURL* t = match.GetTemplateURL(turls)) {
    if (ui::PageTransitionTypeIncludingQualifiersIs(match.transition,
                                                    ui::PAGE_TRANSITION_KEYWORD)) {
      turls->IncrementUsageCount(t);
    }
  }
  _controller->UpdateMatchDestinationURLWithAdditionalSearchboxStats(
      base::TimeTicks::Now() - _startTime, &match);
  [model openAutocompleteURL:match.destination_url
                  transition:ui::PageTransitionFromInt(
                                 match.transition | ui::PAGE_TRANSITION_FROM_ADDRESS_BAR)
                      newTab:newTab];
}

@end
