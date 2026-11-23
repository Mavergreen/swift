// Greeter's umbrella header: what Objective-C callers and Greeter's own Swift (its underlying module) see.
#import <Foundation/Foundation.h>

// Declared only here, so Shout.swift compiles only if Greeter imports its underlying module.
static inline int GRShoutLevel(void) { return 3; }
