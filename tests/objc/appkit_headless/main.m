// main.m — AppKit's offscreen drawing on 10.9, with and without a window server (Aqua) session, from an
// Objective-C program that also loads Probe.swift's library. Built six ways (lib.sh's objc_caller_build).
// It decides for itself whether it has a session (CGSessionCopyCurrentDictionary), prints which, and then:
//   bitmap  an NSBitmapImageRep drawn into through +[NSGraphicsContext graphicsContextWithBitmapImageRep:],
//           checked by pixel: tried and asserted either way, since it needs no window;
//   window  [NSApplication sharedApplication], a borderless, buffered, deferred NSWindow never ordered front,
//           an NSView in it, drawn into a bitmap: only with a session. Without one it prints
//           "skipped: window: no window server session", and never counts as a pass.
// Prints "objc_appkit_headless: OK" (and, if the window did not run, " (window skipped: no window server
// session)") and exits 0 when everything it ran held; otherwise names each failed check and exits 1.
// HL_FORCE_WINDOW=1 tries the window part without a session, to see what happens.
// platform: -[NSBitmapImageRep initWithBitmapDataPlanes:...] and AppKit's drawing take no window; the window
//           part is what needs the window server, whose absence (an ssh login, the CI VM) NSApplication may not survive.
// (`expect`, as the 10.9 SDK's AssertMacros.h, which Cocoa includes, defines a `check` macro.)
#import <Cocoa/Cocoa.h>
#import <appkit_headless/appkit_headless-Swift.h>
#include <stdio.h>
#include <stdlib.h>

#if __has_feature(objc_arc)
#define HL_AUTORELEASE(x) (x)
#else
#define HL_AUTORELEASE(x) [(x) autorelease]
#endif

static int failures = 0;
static void expect(BOOL ok, const char *what) {
  if (!ok) { printf("FAIL: objc_appkit_headless: %s\n", what); failures++; }
}

@interface HLRedView : NSView
@end
@implementation HLRedView
- (void)drawRect:(NSRect)r {
  [[NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1] setFill];
  NSRectFill(self.bounds);
}
@end

static NSBitmapImageRep *newRep(void) {
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:8 pixelsHigh:8
      bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
      bytesPerRow:0 bitsPerPixel:32];
  return HL_AUTORELEASE(rep);
}

// The pixel at (x, y) is r, g, b, a (bytes), as bitmapData holds it.
static BOOL pixelIs(NSBitmapImageRep *rep, int x, int y, int r, int g, int b, int a) {
  unsigned char *p = [rep bitmapData] + y * [rep bytesPerRow] + x * 4;
  return p[0] == r && p[1] == g && p[2] == b && p[3] == a;
}

static void clear(NSBitmapImageRep *rep) {
  unsigned char *d = [rep bitmapData];
  for (NSInteger i = 0; i < [rep bytesPerRow] * [rep pixelsHigh]; i++) d[i] = 0;
}

static void bitmapDrawing(void) {
  NSBitmapImageRep *rep = newRep();
  expect(rep != nil && [rep bitmapData] != NULL, "bitmapRepCreated");
  if (rep == nil || [rep bitmapData] == NULL) return;
  clear(rep);
  NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  expect(ctx != nil, "bitmapContextCreated");
  if (ctx == nil) return;
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:ctx];
  [[NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1] setFill];
  NSRectFill(NSMakeRect(0, 0, 4, 8));
  [ctx flushGraphics];
  [NSGraphicsContext restoreGraphicsState];
  expect(pixelIs(rep, 1, 3, 255, 0, 0, 255), "filledPixelIsRed");
  expect(pixelIs(rep, 6, 3, 0, 0, 0, 0), "unfilledPixelIsClear");
  NSColor *c = [rep colorAtX:1 y:3];
  expect(c != nil && fabs([c redComponent] - 1) < 0.01 && fabs([c greenComponent]) < 0.01, "colorAtXIsRed");
}

static void windowDrawing(void) {
  NSApplication *app = [NSApplication sharedApplication];
  expect(app != nil && NSApp == app, "sharedApplication");
  NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 8, 8) styleMask:NSBorderlessWindowMask
      backing:NSBackingStoreBuffered defer:YES];
  w = HL_AUTORELEASE(w);
  expect(w != nil, "windowCreated");
  if (w == nil) return;
  HLRedView *v = HL_AUTORELEASE([[HLRedView alloc] initWithFrame:NSMakeRect(0, 0, 8, 8)]);
  [[w contentView] addSubview:v];
  expect([v window] == w, "viewIsInWindow");
  expect(![w isVisible], "windowNotOrderedFront");
  NSBitmapImageRep *rep = newRep();
  clear(rep);
  NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:ctx];
  [v displayRectIgnoringOpacity:[v bounds] inContext:ctx];
  [NSGraphicsContext restoreGraphicsState];
  expect(pixelIs(rep, 3, 3, 255, 0, 0, 255), "viewDrawnIntoBitmap");
}

int main(void) {
  @autoreleasepool {
    expect([HLProbe ok], "swiftLibraryLoaded");
    CFDictionaryRef session = CGSessionCopyCurrentDictionary();
    BOOL haveSession = session != NULL;
    if (session != NULL) CFRelease(session);
    printf("objc_appkit_headless: window server session: %s\n", haveSession ? "yes" : "no");
    fflush(stdout);
    bitmapDrawing();
    BOOL windowRan = haveSession || getenv("HL_FORCE_WINDOW") != NULL;
    if (windowRan) {
      printf("objc_appkit_headless: window: running\n"); fflush(stdout);
      windowDrawing();
    } else {
      printf("skipped: window: no window server session\n");
    }
    if (failures != 0) return 1;
    printf(windowRan ? "objc_appkit_headless: OK\n"
                     : "objc_appkit_headless: OK (window skipped: no window server session)\n");
  }
  return 0;
}
