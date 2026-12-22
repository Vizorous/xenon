// Copyright 2026 The Lithium Authors
// Use of this source code is governed by a BSD-style license.
//
// Xenon's onboarding tour (docs/xenon-onboarding-plan.md): coach marks in the
// real browser window, run after the welcome's last page picked a track.
//
//   XNTourTrackFull  "Teach me everything": 13 steps in 3 chapters.
//   XNTourTrackArc   "I've used Arc": 5 steps, only what differs.
//   XNTourTrackNone  "Leave me alone": no steps, one quiet toast.
//
// XNTourController owns the steps and the state of one window; XNTourCalloutView
// is the glass bubble (arrow, spotlight, clip, setup line). The window
// controller gives anchors and reports what the person does through
// XNTourNoteAction (no Chromium types here: the same code runs in the
// standalone app). The overlay never takes first responder and passes every
// click outside the bubble through to the page.
//
// State: XNTourStore, {track, step, done, resumed, tips}. Standalone: the
// NSUserDefaults key XNOnboarding. Chromium: the local state pref
// xenon.onboarding (a JSON string), installed with -setLoader:saver:.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_XN_TOUR_H_
#define CHROME_BROWSER_UI_COCOA_XENON_XN_TOUR_H_

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, XNTourTrack) {
  XNTourTrackNone = 0,
  XNTourTrackFull,
  XNTourTrackArc,
};

// What a callout points at (the window controller maps each to a view).
typedef NS_ENUM(NSInteger, XNTourTarget) {
  XNTourTargetWindow = 0,  // Nothing: a centred callout, no arrow.
  XNTourTargetSidebar,
  XNTourTargetTabList,
  XNTourTargetPinnedArea,
  XNTourTargetFavorites,
  XNTourTargetCommandBar,
  XNTourTargetSpaceSwitcher,
  XNTourTargetSidebarEdge,
  XNTourTargetCustomize,
  XNTourTargetToolbar,
  XNTourTargetPage,
};

// What the person did, as the window controller reports it.
typedef NS_ENUM(NSInteger, XNTourAction) {
  XNTourActionNone = 0,
  XNTourActionSidebarHidden,
  XNTourActionSidebarShown,
  XNTourActionCommandBarOpened,
  XNTourActionTabPinned,
  XNTourActionFolderMade,
  XNTourActionSpaceCreated,
  XNTourActionSpaceSwitched,
  XNTourActionTabMovedToSpace,  // Dragged to the sidebar edge and dropped.
  XNTourActionSwitcherShown,    // Ctrl+Tab.
  XNTourActionPeekOpened,
  XNTourActionSplitOpened,
  XNTourActionSettingsOpened,
  XNTourActionCustomizeOpened,
  XNTourActionDemoSwitched,     // The staged Pathfinder popup's Switch.
  // First-time tips only.
  XNTourActionPathfinderShown,  // A real Pathfinder suggestion appeared.
  XNTourActionTabArchived,      // The first tab was auto-archived.
};

// Staging and settings the tour asks its host to do.
typedef NS_ENUM(NSInteger, XNTourCommand) {
  XNTourCommandNone = 0,
  XNTourCommandNewSpaceForm,     // New Space sheet, name filled in with "Work".
  XNTourCommandCustomizeSpace,
  XNTourCommandSampleTabs,       // At least two tabs for the switcher.
  XNTourCommandShowDemoPathfinder,
  XNTourCommandOpenSettings,     // Settings on the last used pane.
  XNTourCommandShowAccessPage,   // The bundled "You need access" page in a tab.
};

// Settings panes a setup line points at.
typedef NS_ENUM(NSInteger, XNTourSetup) {
  XNTourSetupNone = 0,
  XNTourSetupPeek,         // "Peek at the hidden sidebar", Settings > General.
  XNTourSetupArchive,      // "Archive tabs after", Settings > Profiles.
  XNTourSetupInvertMouse,  // "Invert mouse Space switching", Settings > General.
  XNTourSetupPathfinder,   // Enabled, and smart check or a rule, Settings > Links.
};

// A view and a rect in its own coordinates (empty: the whole view).
@interface XNTourAnchor : NSObject
+ (instancetype)anchorWithView:(NSView*)view rect:(NSRect)rect;
+ (instancetype)anchorWithView:(NSView*)view;
@property(nonatomic, readonly) NSView* view;
@property(nonatomic, readonly) NSRect rect;
@end

// What the window controller gives the tour. XNBrowserWindowController
// implements it (xn_browser_window_controller_tour.mm).
@protocol XNTourHost <NSObject>
// The window, as NSWindowController has it.
@property(nonatomic, readonly, nullable) NSWindow* window;
// The view the overlay goes into (above the page and the sidebar).
- (NSView*)tourOverlayHostView;
// A view to point at, or nil (centred callout).
- (nullable XNTourAnchor*)tourAnchorForTarget:(XNTourTarget)target;
// A private or guest window: no tour.
- (BOOL)tourIsPrivate;
// Numbers the tour reacts to (see the XNTourSnapshot keys in xn_tour.mm):
// spaces, spaceIndex, pinned, folders, tabs, favorites, archived,
// sidebarVisible, customizeOpen, archiveInterval.
- (NSDictionary<NSString*, NSNumber*>*)tourSnapshot;
// The name of the Space at |index| ("Work" when there is none).
- (NSString*)tourSpaceNameAtIndex:(NSInteger)index;
- (void)tourPerformCommand:(XNTourCommand)command;
// Settings on |section| (an XNSettingsSection) without counting as the
// person opening Settings.
- (void)tourOpenSettingsSection:(NSInteger)section;
@end

// One step. Immutable once built.
@interface XNTourStep : NSObject
@property(nonatomic, copy) NSString* identifier;
// Chapter index (Full only), -1 none.
@property(nonatomic) NSInteger chapter;
@property(nonatomic, copy) NSString* title;
@property(nonatomic, copy) NSString* body;
// "Try it" (live), "Example" (staged), "Watch" (clip).
@property(nonatomic, copy) NSString* presentation;
@property(nonatomic) XNTourTarget target;
// The actions that finish the step, in order (one: that; two: both in order).
// Empty: only Next finishes it.
@property(nonatomic, copy) NSArray<NSNumber*>* actions;
// The body once the first of |actions| happened (two-part steps).
@property(nonatomic, copy, nullable) NSString* bodyAfterFirstAction;
@property(nonatomic) XNTourSetup setup;
// A button on the callout that stages the step (nil title: none).
@property(nonatomic, copy, nullable) NSString* commandTitle;
@property(nonatomic) XNTourCommand command;
// The clip's name in resources/tour (without .mp4), nil: none.
@property(nonatomic, copy, nullable) NSString* clip;
@end

// Persistent state.
@interface XNTourStore : NSObject
// |loader| returns the stored dictionary (nil: none); |saver| writes it. nil
// loader and saver: NSUserDefaults key XNOnboarding.
+ (void)setLoader:(nullable NSDictionary* (^)(void))loader
            saver:(nullable void (^)(NSDictionary* state))saver;
+ (NSDictionary*)state;
+ (void)updateState:(void (^)(NSMutableDictionary* state))update;
+ (void)reset;
@end

// The glass bubble. Hosts no first responder; its buttons never take focus.
@interface XNTourCalloutView : NSView
@property(nonatomic, readonly) NSTextField* titleLabel;
@property(nonatomic, readonly) NSTextField* bodyLabel;
@property(nonatomic, readonly) NSButton* nextButton;
@property(nonatomic, readonly) NSButton* skipButton;
@property(nonatomic, readonly, nullable) NSButton* laterButton;
@property(nonatomic, readonly, nullable) NSButton* commandButton;
// The setup line and its "Open Settings" button (nil when hidden).
@property(nonatomic, readonly, nullable) NSTextField* setupLabel;
@property(nonatomic, readonly, nullable) NSButton* setupButton;
@property(nonatomic, readonly) NSView* arrowView;
@property(nonatomic, readonly) BOOL arrowShown;
// The video, when its file exists.
@property(nonatomic, readonly, nullable) NSView* clipView;
@property(nonatomic, readonly) BOOL checkmarkShown;
@end

@interface XNTourController : NSObject
// The controller of |window|'s tour, nil when none runs there.
+ (nullable XNTourController*)controllerForWindow:(nullable NSWindow*)window;
// Starts |track| in |host|'s window. None: no steps (only the quiet toast).
// Replaces a tour already running there. Not in private windows.
+ (nullable XNTourController*)startTrack:(XNTourTrack)track forHost:(id<XNTourHost>)host;
// After a quit mid-tour: continues once at the saved step; a second launch
// marks it done. Returns the controller, nil when nothing to resume.
+ (nullable XNTourController*)resumeForHost:(id<XNTourHost>)host;
// Starts |track| in the frontmost browser window (None: the saved track, Full
// when there is none). The Settings button and the menus use it. The default
// host is the first visible window whose controller is an XNTourHost; Chromium
// installs its own (shared windows have no window controller of their own).
+ (nullable XNTourController*)startTrackInFrontWindow:(XNTourTrack)track;
+ (void)setHostProvider:(nullable id<XNTourHost> _Nullable (^)(void))provider;

@property(nonatomic, readonly) XNTourTrack track;
@property(nonatomic, readonly) NSArray<XNTourStep*>* steps;
@property(nonatomic, readonly) NSInteger stepIndex;
@property(nonatomic, readonly, nullable) XNTourStep* currentStep;
@property(nonatomic, readonly, getter=isActive) BOOL active;
@property(nonatomic, readonly, nullable) XNTourCalloutView* callout;
@property(nonatomic, readonly, nullable) NSView* overlay;
// Spotlight cut-out, in the overlay's coordinates (empty: none).
@property(nonatomic, readonly) NSRect spotlightRect;
// The tour reached its end (or was skipped).
@property(nonatomic, readonly, getter=isFinished) BOOL finished;
// The callout's step is a tip (first-time tip or toast), not a tour step.
@property(nonatomic, readonly, getter=isShowingTip) BOOL showingTip;

- (void)next;
- (void)skip;
// "Finish later" (at a chapter end): stops, keeps the step for the next launch.
- (void)finishLater;
// The person did |action|: finishes the awaited step, or shows a tip.
- (void)noteAction:(XNTourAction)action;
// The model changed: compares the snapshot, reports derived actions, moves
// the callout.
- (void)noteReload;
// Runs the pending checkmark pause now (tests).
- (void)finishCheckmarkNow;
// Closes everything the tour put on screen.
- (void)stop;
// Tests: seconds the checkmark stays (default 0.6).
@property(class, nonatomic) NSTimeInterval checkmarkDuration;
@end

// Hooks. No-ops when |window| has no tour (a first-time tip can start one).
void XNTourNoteAction(NSWindow* _Nullable window, XNTourAction action);
void XNTourNoteReload(NSWindow* _Nullable window);

// Where the bundled tour files are (resources/tour: the clips, the access
// page), nil when missing.
NSString* _Nullable XNTourResourcePath(NSString* name, NSString* type);

// The step lists, for tests and the plan's tables.
NSArray<XNTourStep*>* XNTourStepsForTrack(XNTourTrack track);
NSArray<NSString*>* XNTourChapterTitles(void);

NS_ASSUME_NONNULL_END

#endif  // CHROME_BROWSER_UI_COCOA_XENON_XN_TOUR_H_
