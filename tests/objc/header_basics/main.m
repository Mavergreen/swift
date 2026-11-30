// main.m — an Objective-C caller of Lib.swift through its generated header, header_basics-Swift.h. Built
// six ways (lib.sh's objc_caller_build): MRC and ARC, each with and without -fmodules, and as ObjC++ (a copy
// named main.mm), likewise. Prints "objc_header_basics: OK" and exits 0 when every check holds; otherwise names
// each failed check and exits 1. It imports Cocoa first, then the generated header.
// platform: clang22's own clang.cfg turns C++ modules off (-fno-cxx-modules, as Xcode 5's clang), so the ObjC++
//           builds include both headers textually, -fmodules or not.
// (`expect`, as the 10.9 SDK's AssertMacros.h, which Cocoa includes, defines a `check` macro.)
#import <Cocoa/Cocoa.h>
#import <header_basics/header_basics-Swift.h>
#include <stdio.h>

static int failures = 0;
static void expect(BOOL ok, const char *what) {
  if (!ok) { printf("FAIL: objc_header_basics: %s\n", what); failures++; }
}

int main(void) {
  @autoreleasepool {
    HBThing *t = [[HBThing alloc] init];

    t.name = @"héllo";
    expect([t.name isEqualToString:@"héllo"], "bridgesName");

    expect([t items].count == 2, "bridgesArray");

    expect([t lookup:@"none"] == nil, "nilReturn");

    NSError *e = nil;
    expect([t fail:7 error:&e] == nil, "throwsToNSError (a result)");
    expect(e != nil && e.code == 7 && [e.domain hasSuffix:@".E"], "throwsToNSError");

    expect([t fail:7 error:NULL] == nil, "throwsWithNullErrorPointer");

    __block NSInteger got = 0;
    [t run:^(NSInteger v) { got = v; }];
    expect(got == 42, "blockCalled");

    expect(HBThing.shared == HBThing.shared && HBThing.shared != nil, "classProperty");

    expect(HBKindB == 1 && HBKindA == 0, "enumValue");

#if !__has_feature(objc_arc)
    [t release];
#endif
  }
  if (failures != 0) return 1;
  printf("objc_header_basics: OK\n");
  return 0;
}
