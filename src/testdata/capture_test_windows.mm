// Copyright 2026 The Lithium Authors
// Use of this source code is governed by the GPL-3.0 license, see LICENSE.
//
// Start from the authorized test runner, never from Xenon. Example:
//   xcrun clang++ -std=c++20 -fobjc-arc -mmacosx-version-min=14.0 \
//     -framework AppKit -framework ImageIO capture_test_windows.mm -o capture
//   dir=$(mktemp -d); ./capture "$dir" "$APP/Contents/MacOS/Xenon" "$XN_TEST_SCREEN" &
// Pass --env XN_TEST_CAPTURE_DIR="$dir" to open. Stop helper after the run.

#import "xn_test_capture.h"
#include <libproc.h>
#include <sys/stat.h>

static NSData* Capture(NSDictionary* request, NSString* executable, NSString* screen) {
  int pid = [request[@"pid"] intValue];
  char path[PROC_PIDPATHINFO_MAXSIZE];
  // Chromium's code-sign clone hard-links the main executable. proc_pidpath
  // can return either path. Require the exact same file on the same device.
  struct stat expected, actual;
  if (pid <= 0 || !proc_pidpath(pid, path, sizeof(path)) ||
      stat(executable.fileSystemRepresentation, &expected) || stat(path, &actual) ||
      expected.st_dev != actual.st_dev || expected.st_ino != actual.st_ino) {
    return nil;
  }
  CGRect bounds = CGRectNull;
  for (NSScreen* s in NSScreen.screens) {
    if ([s.localizedName isEqual:screen]) {
      bounds = CGDisplayBounds([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue]);
    }
  }
  NSArray* ids = request[@"ids"];
  if (CGRectIsNull(bounds) || !ids.count) {
    return nil;
  }
  CGRect crop = CGRectNull;
  for (NSNumber* number in ids) {
    NSArray* info = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionIncludingWindow, number.unsignedIntValue));
    NSDictionary* window = info.firstObject;
    CGRect frame;
    if (info.count != 1 || ![window[(id)kCGWindowNumber] isEqual:number] ||
        [window[(id)kCGWindowOwnerPID] intValue] != pid ||
        !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(id)kCGWindowBounds],
                                               &frame) ||
        !CGRectContainsRect(bounds, frame)) {
      return nil;
    }
    if (CGRectIsNull(crop) && [request[@"crop"] boolValue]) {
      crop = frame;
    }
  }
  CGImageRef image = XNCompositeTestWindows(ids, crop);
  if (!image) {
    return nil;
  }
  NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
  CGImageRelease(image);
  return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

int main(int argc, char** argv) {
  @autoreleasepool {
    struct stat st;
    if (argc != 4 || lstat(argv[1], &st) || !S_ISDIR(st.st_mode) ||
        st.st_uid != geteuid() || (st.st_mode & 077) || !CGPreflightScreenCaptureAccess()) {
      return 1;
    }
    NSString* dir = @(argv[1]);
    NSString* executable = [@(argv[2]) stringByResolvingSymlinksInPath];
    NSString* screen = @(argv[3]);
    if (![screen isEqual:@"Testing Display"] && ![screen hasPrefix:@"Testing Display ("]) {
      return 1;
    }
    NSString* file = [dir stringByAppendingPathComponent:@"request"];
    while (true) {
      @autoreleasepool {
        if (access(file.fileSystemRepresentation, F_OK)) {
          usleep(10000);
          continue;
        }
        NSDictionary* request = [NSDictionary dictionaryWithContentsOfFile:file];
        [NSFileManager.defaultManager removeItemAtPath:file error:nil];
        NSString* token = [[NSUUID alloc] initWithUUIDString:request[@"token"]].UUIDString;
        if (!token) {
          return 1;
        }
        NSData* data = Capture(request, executable, screen);
        fprintf(stderr, "pid %d: %lu window(s), %lu bytes\n", [request[@"pid"] intValue],
                (unsigned long)[request[@"ids"] count], (unsigned long)data.length);
        if (![(data ?: NSData.data) writeToFile:[dir stringByAppendingPathComponent:token]
                                    atomically:YES]) {
          return 1;
        }
      }
    }
  }
}
