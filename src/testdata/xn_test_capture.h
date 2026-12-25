// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.

#ifndef CHROME_BROWSER_UI_COCOA_XENON_TESTDATA_XN_TEST_CAPTURE_H_
#define CHROME_BROWSER_UI_COCOA_XENON_TESTDATA_XN_TEST_CAPTURE_H_

#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>

// Window IDs in front-to-back order. Never include unrelated windows below.
inline CGImageRef XNCompositeTestWindows(NSArray<NSNumber*>* ids, CGRect crop) {
  CFMutableArrayRef list = CFArrayCreateMutable(nullptr, 0, nullptr);
  for (NSNumber* number in ids) {
    CFArrayAppendValue(list, reinterpret_cast<const void*>(number.unsignedIntegerValue));
  }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#pragma clang diagnostic ignored "-Wunguarded-availability-new"
  CGImageRef image = CGWindowListCreateImageFromArray(crop, list, kCGWindowImageBoundsIgnoreFraming);
#pragma clang diagnostic pop
  CFRelease(list);
  return image;
}

// Synchronous test thread, one request at a time. The runner owns a fresh
// private directory. Never fall back to in-app capture on a runner error.
inline CGImageRef XNTestImage(NSArray<NSWindow*>* windows, bool cropToFirst = false) {
  if (!windows.count) {
    return nullptr;
  }
  NSMutableArray* ids = [NSMutableArray arrayWithCapacity:windows.count];
  for (NSWindow* w in windows) {
    if (w.windowNumber <= 0) {
      return nullptr;
    }
    [ids addObject:@(w.windowNumber)];
  }
  NSString* dir = NSProcessInfo.processInfo.environment[@"XN_TEST_CAPTURE_DIR"];
  if (!dir.length) {
    NSRect f = windows.firstObject.frame;
    f.origin.y = NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(f);
    return XNCompositeTestWindows(ids, cropToFirst ? f : CGRectNull);
  }
  NSString* token = NSUUID.UUID.UUIDString;
  NSString* reply = [dir stringByAppendingPathComponent:token];
  NSDictionary* request = @{@"pid": @(NSProcessInfo.processInfo.processIdentifier),
                            @"ids": ids, @"crop": @(cropToFirst), @"token": token};
  if (![request writeToFile:[dir stringByAppendingPathComponent:@"request"] atomically:YES]) {
    return nullptr;
  }
  for (int i = 0; i < 400; ++i) {
    NSData* data = [NSData dataWithContentsOfFile:reply];
    if (data) {
      [NSFileManager.defaultManager removeItemAtPath:reply error:nil];
      CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
      if (!src) {
        return nullptr;
      }
      CGImageRef image = CGImageSourceCreateImageAtIndex(src, 0, nullptr);
      CFRelease(src);
      return image;
    }
    [NSThread sleepForTimeInterval:0.005];
  }
  return nullptr;
}

#endif  // CHROME_BROWSER_UI_COCOA_XENON_TESTDATA_XN_TEST_CAPTURE_H_
