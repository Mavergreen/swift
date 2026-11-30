# Swift for Mavericks

Swift runtime and toolchain for Mac OS X 10.9 Mavericks.

## Runtime

Included: strings, collections, closures, generics, protocols, classes, ARC, `if #available`, Concurrency, and the
`Darwin`, `ObjectiveC`, `Dispatch`, `CoreFoundation`, `CoreGraphics` and `Foundation` runtime libraries.

Not yet included: AppKit, Macros.

### Concurrency and the newer language and library

`async`/`await`, actors and task groups compile for 10.9 with no flags, and run on the runtime package's
`libswift_Concurrency`. The newer standard library works too: `Duration`, `Clock`, `Int128`, `InlineArray` and
`Span`, with typed throws and parameter packs. The toolchains' compiler treats a Swift 6.4 feature as available
when the runtime package provides it, for a target below macOS 10.14.4, where a program loads this runtime.
For a target of 10.14.4 and later the program loads the OS's own `/usr/lib/swift`, and upstream's rules and
availability apply unchanged. A program that uses any of this needs the runtime package of its toolchain's
release or later, and each toolchain package requires it. Programs link Recaulk, so `fma`, `fmal` and `truncl`
are correct, with the notice duty described under "Recaulk in every program", below. Still owed, and not in
this release's gate: upstream tests that set environment variables, that use `Synchronization`, that use
`@TaskLocal` (a macro; the toolchain has no macro plugins), or whose RUN: lines the gate does not translate.

An app that bundles this runtime must copy the `libswiftCompatibilitySpan.dylib` link, which points at
`libswiftCore.dylib`, along with the libraries. Under an rpath that finds another Core first, 10.9's dyld
can load the link as a second file, a second copy of Core.

Such an app also needs libcxx22 installed, and its executable must carry an LC_RPATH to
`/usr/local/mavergreen/libcxx22/lib` (link it with `-Xlinker -rpath -Xlinker /usr/local/mavergreen/libcxx22/lib`).
The runtime's libraries load libcxx22's libc++ as `@rpath/libc++.1.dylib`, through an rpath relative to the
package's own install location, which a copy inside an app does not have; dyld then searches the executable's
rpaths. No release bundles libc++ yet.

The runtime package carries only the libraries, which run programs already built. To compile a program
that does `import Darwin`, `import ObjectiveC`, `import Dispatch` or `import Foundation`, install a toolchain
package: the modules ship there.

`import Darwin` gives the C library as Swift sees it: `errno`, `getenv`, `exit`, the math functions,
`stat`, `open` and the rest of the C headers in the 10.9 SDK, with Swift's `Int32`-and-pointer overloads
over them. `import ObjectiveC` gives `NSObject` and the Objective-C runtime (`Selector`, `AnyClass`,
`ObjCBool`, `autoreleasepool`, `NSObjectProtocol`) and lets a Swift class inherit from `NSObject`,
without Foundation. Both are Swift 6.2's and 5.4's own sources, built against the 10.9 SDK.

`import Dispatch` gives Swift 5.4's Dispatch overlay over 10.9's own libdispatch: `DispatchQueue`, groups,
semaphores, `asyncAfter`, sources, `DispatchWorkItem`, `DispatchData` and QoS, with Recaulk supplying the
functions macOS 10.10 and 10.12 added: `dispatchPrecondition`, `DispatchWorkItem`'s `wait` and `notify`, the
`autoreleaseFrequency:` argument, `.initiallyInactive` and `activate()`. Not in this overlay, on any macOS:
`DispatchQueue.qos` and the user-data-replace source. INGREDIENTS.md lists them, what brings each back, and
how the restored APIs behave on 10.9 (and, on 10.10 and 10.11, that an initially inactive queue drops its QoS). Recaulk's Dispatch declarations follow the SDK `swiftc` uses by default,
or `SDKROOT`'s; a program built with its own `-sdk` gets that SDK's own Dispatch module map, without them.

`import Foundation` gives Swift 5.4's Foundation overlay over 10.9's own Foundation, with its CoreFoundation and
CoreGraphics overlays: `Data`, `URL`, `Date`, `Calendar`, `IndexPath`, `Notification`, `JSONEncoder` and
`JSONDecoder`, `PropertyListEncoder` and `PropertyListDecoder`, the bridging of `String`, `Array`, `Dictionary`
and `Set` to their `NS` classes, `CGRect`, `CGPoint` and the rest. What the 5.4 overlay builds on API that macOS
10.10 or later added, which the 10.9 SDK does not declare and Recaulk does not supply, is removed on every macOS:
`URLQueryItem`, `URLComponents`' `string` and ranges, URL person-name components, `URL` and `String` API past
what 10.9's `NSURL` and `NSString` declare, URL resource values whose keys are 10.10 to 10.13, `NSCoder`'s
top-level decoding, `UndoManager` registration with a handler, the ISO 8601 JSON date strategy, `Progress`
properties of 10.13, `URLRequest`'s network-access constraints, the `URLSession` extensions of 10.12 and 10.15,
`URLCache`'s directory initializer, `NSError`'s user-info provider and 10.15 keys, and the coders' Combine
conformances. `DateInterval` is there, but bridges to no class (`NSDateInterval` is 10.12). JSON top-level
fragments are read everywhere and written on macOS 10.15 and later. NOTICE lists each change made to the overlay's
sources for 10.9, and each removal's patch, under `patches/overlays/`, names the declaration that would bring it back.

`swiftc` reads the 10.9 SDK as this release's overlays were built against it: with Recaulk's declarations
over its headers (nullability, generics, properties), made once from your SDK into
`~/Library/Caches/mavergreen-swift/sdk-view`. So a Swift class overrides `NSObject`'s `hash` as a property,
`override var hash: Int`, and `NSObject()` is not optional, as with later SDKs; a program built with its own
`-sdk` reads that SDK's headers alone. If `swiftc` says the view there does not match its stamp, delete the
directory it names.

A program built with `-O` on 6.4.1-mavericks.8 or earlier carries a float-parsing bug (`Double("1.1")`
crashed, `Float(String)` hung) inlined into the program itself; recompile it with this release.

```sh
sudo installer -pkg swift-runtime-<version>.pkg -target /
```

## Compiling

### Directly on Mavericks

```sh
sudo installer -pkg swift-toolchain-<version>.pkg -target /
```

In a new Terminal:

```sh
swiftc hello.swift -o hello
./hello
```

Neither needs the Command Line Tools: the toolchain brings its own `clang`, `ld64.lld` and, for `swiftc -g`,
`dsymutil`.

### From Apple Silicon

```sh
sudo installer -pkg swift-toolchain-cross-<version>.pkg -target /
```

In a new Terminal:

```sh
swiftc hello.swift -o hello
scp hello your-mavericks-system:
```

### With CMake

Either toolchain package carries a CMake package, `MavergreenSwift`, which builds Swift frameworks and
programs for 10.9 with that toolchain's `swiftc`, with the Ninja generator (not Ninja Multi-Config):

```cmake
project(MyApp LANGUAGES C OBJC)
find_package(MavergreenSwift CONFIG REQUIRED)

mavergreen_swift_framework(Engine SOURCES Engine/Engine.swift UMBRELLA_HEADER Engine/Engine.h)
add_executable(myapp main.m)
target_link_libraries(myapp PRIVATE "-framework Foundation")
mavergreen_swift_link(myapp Engine)   # main.m: #import "Engine-Swift.h"
```

```sh
T=/usr/local/mavergreen/swift-toolchain-cross
cmake -G Ninja -DCMAKE_PREFIX_PATH=$T -DCMAKE_OSX_SYSROOT="$(sh $T/libexec/mavergreen-swift/fetch_sdk.sh)" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=10.9 -DCMAKE_OSX_ARCHITECTURES=x86_64 -S . -B build
```

On Mavericks the prefix is `/usr/local/mavergreen/swift-toolchain`. The sysroot must be the Mac OS X 10.9
SDK, which shipyard's `MavericksToolchain.cmake` also gives; anything else is refused. Swift reads the same
SDK whatever `SDKROOT` says when you build.

- `mavergreen_swift_framework(<target> SOURCES <swift>... UMBRELLA_HEADER <h> [MODULE_NAME <M>] [BRIDGING_HEADER <h>] [LINK <target>...])`
  builds `<M>.framework`. Its Swift sees its own umbrella header, which it ships under its own name, as its
  module map's umbrella header, and its generated Objective-C header is `Headers/<M>-Swift.h`. Its install name is `@rpath/<M>.framework/Versions/A/<M>`, and its rpaths are the
  installed runtime's and `@loader_path/../Frameworks`. Copying it into an app bundle is up to you.
- `mavergreen_swift_executable(<target> SOURCES <swift>... [PARSE_AS_LIBRARY] [LINK <target>...])` builds a
  Swift program. Give `PARSE_AS_LIBRARY` when its entry point is `@main` or `@NSApplicationMain` in a file
  not named `main.swift`. A framework named in either one's `LINK` can be `import`ed by its Swift.
- `mavergreen_swift_link(<target> <framework>)` lets an Objective-C or C target include the framework's
  headers, as `"<M>-Swift.h"` or `<M/M-Swift.h>`, and link it, with the same rpaths.

`find_package(MavergreenSwift 6.4)` asks for at least that Swift version. Objective-C++ can import a
generated header with or without `-fmodules`: clang 22 turns C++ modules off by its own configuration, as
Xcode 5's clang did, so `#import` stays textual there.

### From post-Mavericks-pre-Silicon

Install the matching [Swift.org toolchain](https://swift.org/install/).
Use the SDK provided by Xcode Command Line Tools:

```sh
/path/to/swift/toolchain/usr/bin/swiftc -sdk "$(xcrun --show-sdk-path)" \
    -target x86_64-apple-macosx10.9 -O -no-stdlib-rpath \
    -Xlinker -rpath \
    -Xlinker /usr/local/mavergreen/swift-runtime/lib/swift \
    hello.swift -o hello
scp hello your-mavericks-system:
```

That compiler links no Recaulk (below), so such a program takes 10.9's own `fma`, `fmal` and `truncl`.

### Recaulk in every program

Both toolchain packages' `swiftc`, and their bundled `clang` and `clang++`, link [Recaulk](https://github.com/Mavergreen/recaulk) statically into
every program and library they build, as mavericks-clang-22 does: a program takes Recaulk's correct `fma`,
`fmal` and `truncl` (10.9's get some results wrong, `Double.addingProduct` and `Float80.rounded(.towardZero)`
among them), and its versions of the newer APIs it declares itself (through `@_silgen_name` or its own C declarations; `import Darwin` reaches none of them), and everything else from the OS.
Most programs take only Recaulk's own code, under its ISC licence. A program that itself calls one of the few
APIs Recaulk builds from Apple's code (`openat` and the other `*at` calls, `fdopendir`, `fstatat`,
`utimensat`, `futimens`) carries that code's APSL notice in its binary; mention that notice in your
program's documentation. The toolchain's `lib/recaulk/notices.tsv` lists those parts and their notices.
