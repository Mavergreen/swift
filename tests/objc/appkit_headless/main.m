// main.m — AppKit's offscreen drawing on 10.9, with and without a window server (Aqua) session, from an
// Objective-C program that also loads Probe.swift's library. Built six ways (lib.sh's objc_caller_build).
// It decides for itself whether this process has a usable session: CGSessionCopyCurrentDictionary gives one that
// belongs to this user (kCGSessionUserIDKey == getuid()) and is on the console (kCGSessionOnConsoleKey). It
// prints which, and then:
//   bitmap  an NSBitmapImageRep drawn into through +[NSGraphicsContext graphicsContextWithBitmapImageRep:],
//           checked by pixel: tried and asserted either way, since it needs no window; and another filled by
//           Probe.swift's +fillRed:, through the AppKit overlay's NSRect.fill(), checked the same way;
//   window  [NSApplication sharedApplication], a borderless, buffered, deferred NSWindow never ordered front,
//           an NSView in it, drawn into a bitmap: only with a usable session. Without one it prints
//           "skipped: window: no window server session", and never counts as a pass (run-selftest.sh carries
//           that line into the binary's PASS line).
// Prints "objc_appkit_headless: OK" (and, if the window did not run, " (window skipped: no window server
// session)") and exits 0 when everything it ran held; otherwise names each failed check and exits 1.
// HL_FORCE_WINDOW=1 is test-only, never set in the gate: it runs the window part without a usable session, and
// the OK line then says "window forced without a session". Any other value is ignored.
// platform: a session dictionary exists for any process of a logged-in user's security session, and is no proof
//           that this process reaches the window server (another user's process, a daemon); the user and console
//           keys are the evidence this program asks for. Observed on 10.9.5 with no connection: NSApplication
//           only warns, and the window part still draws.
// platform: `expect`, as the 10.9 SDK's AssertMacros.h, which Cocoa includes, defines a `check` macro.
#import <Cocoa/Cocoa.h>
#import <appkit_headless/appkit_headless-Swift.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define HL_AUTORELEASE(x) (x)
#else
#define HL_AUTORELEASE(x) [(x) autorelease]
#endif

static int failures = 0;
static void expect(BOOL ok, const char *what) {
  if (!ok) { printf("FAIL: objc_appkit_headless: %s\n", what); fflush(stdout); failures++; }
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

// Probe.swift's +fillRed: fills the left half of the rep, through the AppKit overlay's NSRect.fill().
static void swiftFill(void) {
  NSBitmapImageRep *rep = newRep();
  expect(rep != nil && [rep bitmapData] != NULL, "swiftFillRepCreated");
  if (rep == nil || [rep bitmapData] == NULL) return;
  clear(rep);
  [HLProbe fillRed:rep];
  expect(pixelIs(rep, 1, 3, 255, 0, 0, 255), "swiftFilledPixelIsRed");
  expect(pixelIs(rep, 6, 3, 0, 0, 0, 0), "swiftUnfilledPixelIsClear");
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
  expect(ctx != nil, "windowBitmapContextCreated");
  if (ctx == nil) return;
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
    BOOL haveSession = NO;
    if (session != NULL) {
      CFNumberRef uid = (CFNumberRef)CFDictionaryGetValue(session, kCGSessionUserIDKey);
      CFBooleanRef console = (CFBooleanRef)CFDictionaryGetValue(session, kCGSessionOnConsoleKey);
      int u = -1;
      haveSession = uid != NULL && CFNumberGetValue(uid, kCFNumberIntType, &u) && u == (int)getuid()
                    && console != NULL && CFBooleanGetValue(console);
      CFRelease(session);
    }
    printf("objc_appkit_headless: window server session: %s\n", haveSession ? "yes" : "no");
    fflush(stdout);
    bitmapDrawing();
    swiftFill();
    const char *force = getenv("HL_FORCE_WINDOW");
    BOOL forced = !haveSession && force != NULL && strcmp(force, "1") == 0;
    BOOL windowRan = haveSession || forced;
    if (windowRan) {
      printf("objc_appkit_headless: window: running%s\n", forced ? " (forced without a session)" : ""); fflush(stdout);
      windowDrawing();
    } else {
      printf("skipped: window: no window server session\n");
    }
    if (failures != 0) return 1;
    printf("%s\n", forced ? "objc_appkit_headless: OK (window forced without a session)"
                          : windowRan ? "objc_appkit_headless: OK"
                          : "objc_appkit_headless: OK (window skipped: no window server session)");
  }
  return 0;
}
