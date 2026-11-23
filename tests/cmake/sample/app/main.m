#import <Foundation/Foundation.h>
#import "Greeter-Swift.h"
#include <stdio.h>

int main(void) {
  @autoreleasepool {
    GRGreeter *g = [[GRGreeter alloc] init];
    printf("%s\n", [[g greeting] UTF8String]);
    printf("%s %ld\n", [[g shout] UTF8String], (long)[g bridgeValue]);
    [g release];
  }
  return 0;
}
