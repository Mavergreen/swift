// main.m — Swift subclasses of AppKit classes, made and subclassed from Objective-C, on 10.9. Views.swift's library
// declares ASView (an NSView subclass that overrides only -initWithFrame: and -initWithCoder:) and ASController (an
// NSViewController subclass whose -loadView makes an ASView). Built six ways (lib.sh's objc_caller_build). Checks:
//   newViaInit           [[ASView alloc] init], NSView's own -init, reaches the Swift -initWithFrame: with the zero
//                        frame, and does not trap as an unimplemented initializer;
//   newViaInitWithFrame  -initWithFrame: keeps its frame;
//   isKindOfNSView       an ASView is an NSView;
//   controllerLoadsView  -view of an ASController made with no nib runs its Swift -loadView;
//   subclassInObjC       an Objective-C subclass of ASView, ASObjCView, is made and is an ASView, and its
//                        -drawRect: is its own; with a usable window server session, AppKit calls that override when
//                        it draws the view.
// platform: swiftc's generated header marks every Swift class objc_subclassing_restricted, open or not, so clang
//           refuses `@interface ASObjCView : ASView`; the subclass is made at run time (objc_allocateClassPair, then
//           class_addMethod), as Key-Value Observing makes its subclass of an observed Swift class.
// platform: 10.9's objc_allocateClassPair copies no Swift metadata or vtable, so ASObjCView must only ever get
//           Objective-C messages; ASView has no Swift-dispatched member to call on it.
// platform: drawing a view needs a window, so this program decides, as tests/objc/appkit_headless does, whether it
//           has a usable session: CGSessionCopyCurrentDictionary gives one that belongs to this user
//           (kCGSessionUserIDKey == getuid()) and is on the console (kCGSessionOnConsoleKey). Without one it prints
//           "skipped: subclassInObjC: drawRect: no window server session", which run-selftest.sh carries into the
//           binary's PASS line.
// Prints "objc_appkit_subclass: OK" (with OBJC_CALLER_NOTE, if defined, after it) and exits 0 when everything it
// ran held; otherwise names each failed check and exits 1.
// platform: `expect`, as the 10.9 SDK's AssertMacros.h, which Cocoa includes, defines a `check` macro.
#import <Cocoa/Cocoa.h>
#import <appkit_subclass/appkit_subclass-Swift.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <unistd.h>

#if __has_feature(objc_arc)
#define AS_AUTORELEASE(x) (x)
#else
#define AS_AUTORELEASE(x) [(x) autorelease]
#endif

static int failures = 0;
static void expect(BOOL ok, const char *what) {
  if (!ok) { printf("FAIL: objc_appkit_subclass: %s\n", what); fflush(stdout); failures++; }
}

// ASObjCView's -drawRect:, which says that it ran.
static BOOL objcViewDrew = NO;
static void objcViewDrawRect(id self, SEL _cmd, NSRect r) { (void)self; (void)_cmd; (void)r; objcViewDrew = YES; }

static Class objcSubclassOfASView(void) {
  Class c = objc_allocateClassPair([ASView class], "ASObjCView", 0);
  if (c == Nil) return Nil;
  Method m = class_getInstanceMethod([NSView class], @selector(drawRect:));
  if (m == NULL || !class_addMethod(c, @selector(drawRect:), (IMP)objcViewDrawRect, method_getTypeEncoding(m))) return Nil;
  objc_registerClassPair(c);
  return c;
}

static BOOL haveWindowSession(void) {
  CFDictionaryRef session = CGSessionCopyCurrentDictionary();
  if (session == NULL) return NO;
  CFNumberRef uid = (CFNumberRef)CFDictionaryGetValue(session, kCGSessionUserIDKey);
  CFBooleanRef console = (CFBooleanRef)CFDictionaryGetValue(session, kCGSessionOnConsoleKey);
  int u = -1;
  BOOL ok = uid != NULL && CFNumberGetValue(uid, kCFNumberIntType, &u) && u == (int)getuid()
            && console != NULL && CFBooleanGetValue(console);
  CFRelease(session);
  return ok;
}

static void newViaInit(void) {
  ASView *v = AS_AUTORELEASE([[ASView alloc] init]);
  expect(v != nil, "newViaInit");
  expect(v != nil && NSEqualRects([v frame], NSZeroRect), "newViaInit: the zero frame");
}

static void newViaInitWithFrame(void) {
  ASView *v = AS_AUTORELEASE([[ASView alloc] initWithFrame:NSMakeRect(1, 2, 30, 40)]);
  expect(v != nil && NSEqualRects([v frame], NSMakeRect(1, 2, 30, 40)), "newViaInitWithFrame");
}

static void isKindOfNSView(void) {
  ASView *v = AS_AUTORELEASE([[ASView alloc] initWithFrame:NSZeroRect]);
  expect([v isKindOfClass:[NSView class]] && [ASView isSubclassOfClass:[NSView class]], "isKindOfNSView");
}

static void controllerLoadsView(void) {
  ASController *c = AS_AUTORELEASE([[ASController alloc] initWithNibName:nil bundle:nil]);
  expect(c != nil, "controllerLoadsView: initWithNibName:nil bundle:nil");
  NSView *v = [c view];
  expect(v != nil && [v isKindOfClass:[ASView class]] && NSWidth([v frame]) == 10, "controllerLoadsView");
}

static void subclassInObjC(void) {
  Class c = objcSubclassOfASView();
  expect(c != Nil && class_getSuperclass(c) == [ASView class], "subclassInObjC: ASObjCView made, under ASView");
  if (c == Nil) return;
  expect(class_getMethodImplementation(c, @selector(drawRect:)) == (IMP)objcViewDrawRect, "subclassInObjC: -drawRect: is its own");
  ASView *v = AS_AUTORELEASE([[c alloc] initWithFrame:NSMakeRect(0, 0, 8, 8)]);
  expect(v != nil && [v isKindOfClass:[ASView class]] && NSEqualRects([v frame], NSMakeRect(0, 0, 8, 8)), "subclassInObjC");
  if (v == nil) return;
  if (!haveWindowSession()) {
    printf("skipped: subclassInObjC: drawRect: no window server session\n");
    return;
  }
  expect([NSApplication sharedApplication] != nil, "subclassInObjC: sharedApplication");
  NSWindow *w = AS_AUTORELEASE([[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 8, 8)
      styleMask:NSBorderlessWindowMask backing:NSBackingStoreBuffered defer:YES]);
  [[w contentView] addSubview:v];
  NSBitmapImageRep *rep = AS_AUTORELEASE([[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:8
      pixelsHigh:8 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
      bytesPerRow:0 bitsPerPixel:32]);
  NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  expect(ctx != nil, "subclassInObjC: a bitmap context");
  if (ctx == nil) return;
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext setCurrentContext:ctx];
  [v displayRectIgnoringOpacity:[v bounds] inContext:ctx];
  [NSGraphicsContext restoreGraphicsState];
  expect(objcViewDrew, "subclassInObjC: AppKit called the -drawRect: override");
}

int main(void) {
  @autoreleasepool {
    newViaInit();
    newViaInitWithFrame();
    isKindOfNSView();
    controllerLoadsView();
    subclassInObjC();
    if (failures != 0) return 1;
#ifdef OBJC_CALLER_NOTE
    printf("objc_appkit_subclass: OK (%s)\n", OBJC_CALLER_NOTE);
#else
    printf("objc_appkit_subclass: OK\n");
#endif
  }
  return 0;
}
