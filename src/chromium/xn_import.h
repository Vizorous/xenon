// Copyright 2026 The Xenon Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_IMPORT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_IMPORT_H_

#import <AppKit/AppKit.h>

@class XNImportSpace;
@class XNStoredSpace;
@protocol XNWelcomeImportSteps;

// Called after the result sheet closes if at least one space was created.
// searchFallback is the Welcome's default search engine keyword ("duckduckgo"), for
// profiles whose old engine cannot be kept; nil outside the Welcome.
void XNShowBrowserImport(NSWindow* window, NSString* _Nullable searchFallback, void (^finished)(void));
void XNPreviewBrowserImport(NSWindow* window,
                            NSArray<XNImportSpace*>* spaces,
                            BOOL routes,
                            NSString* _Nullable searchFallback,
                            void (^finished)(void));
// note, if any, is shown above the sign-in notice (for example a cookie error).
void XNPreviewBrowserImportWithNote(NSWindow* window,
                                    NSArray<XNImportSpace*>* spaces,
                                    BOOL routes,
                                    NSString* note,
                                    NSString* _Nullable searchFallback,
                                    void (^finished)(void));
// The same steps as a view for the Welcome's pane (XNWelcomeController's
// onImport). Prompts attach to |window|. |closed| runs when the person leaves
// the steps: YES after Done on a result with new spaces.
NSView<XNWelcomeImportSteps>* _Nullable XNEmbeddedBrowserImport(NSWindow* window,
                                                               NSString* _Nullable searchFallback,
                                                               void (^closed)(BOOL imported));
NSView<XNWelcomeImportSteps>* XNEmbeddedBrowserImportPreview(NSWindow* window,
                                                             NSArray<XNImportSpace*>* spaces,
                                                             BOOL routes,
                                                             NSString* _Nullable note,
                                                             NSString* _Nullable searchFallback,
                                                             void (^closed)(BOOL imported));
void XNImportSpaces(NSWindow* window,
                    NSArray<XNImportSpace*>* spaces,
                    BOOL routes,
                    NSString* _Nullable searchFallback,
                    void (^done)(NSArray<XNStoredSpace*>* created, NSArray<NSString*>* errors));
// Tests: jump the open import sheet to a step (choose, reading, review,
// importing, done, empty). Buttons are reachable by accessibility label.
void XNImportSheetShowStepForTesting(NSWindow* sheet, NSString* step);
void XNImportStepsShowForTesting(NSView* steps, NSString* step);  // Embedded.
void XNImportStepsSetSourceForTesting(NSView* steps, NSString* browser);
#endif
