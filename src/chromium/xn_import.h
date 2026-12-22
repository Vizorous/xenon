// Copyright 2026 The Xenon Authors
// Use of this source code is governed by a BSD-style license.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_IMPORT_H_
#define CHROME_BROWSER_UI_COCOA_XENON_CHROMIUM_XN_IMPORT_H_

#import <AppKit/AppKit.h>

@class XNImportSpace;
@class XNStoredSpace;

// Called after the result sheet closes if at least one space was created.
void XNShowBrowserImport(NSWindow* window, void (^finished)(void));
void XNPreviewBrowserImport(NSWindow* window,
                            NSArray<XNImportSpace*>* spaces,
                            BOOL routes,
                            void (^finished)(void));
// note, if any, is shown above the sign-in notice (for example a cookie error).
void XNPreviewBrowserImportWithNote(NSWindow* window,
                                    NSArray<XNImportSpace*>* spaces,
                                    BOOL routes,
                                    NSString* note,
                                    void (^finished)(void));
void XNImportSpaces(NSWindow* window,
                    NSArray<XNImportSpace*>* spaces,
                    BOOL routes,
                    void (^done)(NSArray<XNStoredSpace*>* created, NSArray<NSString*>* errors));
// Tests: jump the open import sheet to a step (choose, reading, review,
// importing, done, empty). Buttons are reachable by accessibility label.
void XNImportSheetShowStepForTesting(NSWindow* sheet, NSString* step);
#endif
