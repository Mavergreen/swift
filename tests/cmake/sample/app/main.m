#import <Foundation/Foundation.h>
#import "Greeter-Swift.h"
// The same header as the framework's, as a caller that includes it from its framework writes it.
#import <Greeter/Greeter-Swift.h>
#include <stdio.h>

int main(void) {
  @autoreleasepool {
    GRGreeter *g = [[GRGreeter alloc] init];
    printf("%s\n", [[g greeting] UTF8String]);
    printf("%s %ld\n", [[g shout] UTF8String], (long)[g bridgeValue]);
    printf("mood %ld\n", (long)GRMoodCalm);
    NSArray<NSString *> *names = [g names];
    (void)names;
    [g release];
  }
  return 0;
}
