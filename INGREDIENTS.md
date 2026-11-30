# Build ingredients

Everything baked into what this repo publishes, and how a change to it reaches a release. An
*ingredient* is an input to the product; the *own upstream* is the thing this repo ports: Swift.

This one repo builds every Swift artifact for Mavericks from one pin: the runtime `.pkg`, the native
toolchain `.pkg` (it runs on OS X 10.9) and the cross toolchain `.pkg` (it runs on an Apple-silicon
Mac). `Mavergreen/swift-toolchain`, which used to publish the LLVM build support this repo consumed,
was merged in (2026-09) and deleted (2026-10). Its 6.4.0 installer mirror is now attached to this repo's
`6.4.0-mavericks.1` release.

| Ingredient | Pinned in | Renovate | On a bump |
|---|---|---|---|
| Swift release (own upstream) | `SWIFT_VERSION` + `SWIFT_SHA` + `SWIFT_TARBALL_SHA256` in `pins.env` | ✅ `github-tags` on `swiftlang/swift`, grouped with llvm-project; patch, minor and major alike merge on green, the real-10.9 gate included (below); the tarball's SHA-256 is written on the PR's branch by the pins bot (below) | auto-cuts `<upstream>-mavericks.1` on the push to main |
| swiftlang/llvm-project commit | `LLVM_SWIFT_RELEASE` + `LLVM_SHA` + `LLVM_TARBALL_SHA256` in `pins.env` | ✅ `github-tags` on `swiftlang/llvm-project`, in the same "Swift release" PR; the SHA-256 as for Swift | moves only WITH the Swift pin: `build-llvm.sh` fails unless `LLVM_SWIFT_RELEASE` equals `SWIFT_VERSION` and `LLVM_SHA` is llvm-project's `swift-<SWIFT_VERSION>-RELEASE` |
| swiftlang/swift-cmark commit | `CMARK_SWIFT_RELEASE` + `CMARK_SHA` + `CMARK_TARBALL_SHA256` in `pins.env` | ✅ `github-tags` on `swiftlang/swift-cmark`, in the same "Swift release" PR; the SHA-256 as for Swift | moves only WITH the Swift pin: `build-toolchain.sh` runs `check_release_pin` on it |
| mavericks-clang-22 cross toolchain (compiles the 10.9-hosted toolchain and compiler-rt's builtins, and its `llvm-libtool-darwin`, `llvm-ar`, `llvm-ranlib` and `llvm-lipo` make their archives, and its `FileCheck` checks the upstream tests' output in the gate; on OS X 10.9, `self-host.sh` uses the native package of the same release, and vm-test installs it before the gate is built) | `CLANG22_VERSION` in `pins.env`, and `components/clang22/version` (the same release, for shipyard's `fetch_clang22.sh` on Linux; `tests/pins-test.sh` holds them equal) | ✅ `github-releases` on `Mavergreen/clang-22`, `-mavericks.N` versioning; one branch moves both files | auto-repackages `-mavericks.(N+1)` |
| libcxx22, the family's shared libc++ (the stdlib's C++ compiles against the pinned clang22's libc++ headers and links libcxx22's `libc++.1.dylib`, by `@rpath`; the runtime and native toolchain pkgs require it at install) | `CLANG22_VERSION` in `pins.env`: one clang-22 release publishes clang22, clang22-cross and libcxx22 under one version | ✅ with the clang22 pin (`github-releases` on `Mavergreen/clang-22`) | auto-repackages `-mavericks.(N+1)`, and the pkgs then require that libcxx22 or later |
| Recaulk, the family's back-fills of post-10.9 OS APIs (libswiftCore links Recaulk's definitions of the APIs `build.sh`'s `RECAULK_RUNTIME_SYMBOLS` names, and only those, statically, and libswiftDarwin, libswift_Concurrency and libswiftDispatch their own subsets: below; every overlay but AppKit, the test support and every program the toolchains' `swiftc` compiles read the 10.9 SDK through one SDK view, which Recaulk's `recaulk-materialize` makes from its `share/sdk-metadata/profiles.json` profile `swift-foundation`, and the AppKit overlay through the view of its profile `swift-appkit`, which names every recipe `swift-foundation` does, so it shows each of that view's headers byte for byte, and no other header outside AppKit's (`lib.sh`'s `sdk_view_layered`): `build.sh` runs the pinned Recaulk's tool for both, and both toolchains ship that binary, its `recipes.json` and `profiles.json`, the stamp it prints for each profile and `modules.txt`, which overlay was compiled against which, under `lib/swift/sdk-view`, where `swiftc` makes the view once per user, SDK and stamp) | `RECAULK_VERSION` in `pins.env` | ✅ `github-releases` on `Mavergreen/recaulk`, `YYYYMMDD.N` versioning | auto-repackages `-mavericks.(N+1)`; nothing is required at install, since the link is static |
| LLVM and compiler source patches (`patches/llvm/`, `patches/compiler/`: llvm `0006` keeps a host's `uname` release out of a macOS default target's version on a non-Apple host, so the Linux-hosted compiler's clang defaults to `x86_64-apple-macosx10.9`, and changes nothing built on an Apple host; llvm `0007`, every host's, sorts a coroutine frame's allocas stably, so no host's C++ library decides the frame's layout; compiler `0006`, the Linux-hosted compiler's alone, guards the libstdcxx modulemap copies' `add_dependencies` on a stdlib target that a build without the stdlib has not; compiler `0003` maps the compiler's runtime table, and the stdlib's own declarations, to OS X 10.9 for targets below 10.14.4, below; `0004` stops an optimized escaping-closure check from passing the length of the source's path, which no prefix map reaches, so libswift_Concurrency is the same bytes from any build root; `0005` makes a `#isolation` default argument the caller's isolation, evaluated at each call as upstream's macro is, where the compiler, built without swift-syntax, had evaluated it in the callee as nil, and with it the stdlib's own `#isolation` defaults, `withTaskGroup`'s among them; `0007` gives an imported property its header's Objective-C type wherever its Swift type cannot be lowered back to one, as an imported method's encoding already is, where the compiler had crashed emitting the ObjC record of an imported protocol a 10.9 program names, NSObject's under the SDK view in Swift 6 mode without Foundation) | this repo | n/a | auto-repackages `-mavericks.(N+1)`: they change what ships |
| swift.org toolchain `.pkg` (CI's one seed: it compiles the cross toolchain's Swift half, and a first stdlib that only makes that toolchain runnable; everything the release ships is compiled by this repo's own compilers, below) | `TOOLCHAIN_URL`, derived from `SWIFT_VERSION` | ✅ moves with the Swift pin | verified by **signer identity**, not a hash (below) |
| swift.org Linux toolchain `.tar.gz` (the seed whose clang and swiftc build the Linux-hosted compiler, `build-toolchain.sh --host linux`; its `libswiftCore.so`, which that compiler's `swift-frontend` loads, is copied into the prefix it stages, which ships in no pkg) | `LINUX_SEED_URL`, derived from `SWIFT_VERSION`, and `LINUX_SEED_SHA256` in `pins.env`, fetched by `fetch-linux-seed.sh` | ✅ the URL moves with the Swift pin; the pins bot writes the SHA-256 on the bump's branch, only for a tarball signed by the pinned key, and a stale one fails closed | verified by **SHA-256, then a GPG signature** whose primary key must be `LINUX_SEED_KEY_FPR`, swift.org's 6.x release signing key (`all-keys.asc` is fetched fresh, never pinned) |
| Runtime source patches (`patches/runtime/`; `0012` to `0016` are libswift_Concurrency's: its deployment floor follows the stdlib's 10.9, not upstream's 10.15; `0013` the link-flags hook for its Recaulk subset; `0014` maps QoS classes to the priorities 10.9's libdispatch knows; `0015` guards the one tracing call that lacked its `ENSURE_LOGS`; `0016` expresses a continuous-clock deadline as an uptime one, which 10.9's libdispatch fires) | this repo | n/a | auto-repackages `-mavericks.(N+1)`: they change what ships |
| swift-6.2 Darwin overlay source (`stdlib/public/Platform`) | `SWIFT62_SHA` + `SWIFT62_TARBALL_SHA256` in `pins.env`, fetched by `fetch_source` into `swift-6.2` | ❌ untrackable: frozen, since upstream removed the files in 6.3 and Mavergreen owns them; no `renovate:` marker, and no updater (Renovate, the pins bot, `pin-source-tarballs.sh`) names the pin | n/a: moves only by a deliberate edit |
| swift-5.4 ObjectiveC, Dispatch, CoreFoundation, CoreGraphics and Foundation overlay sources (`stdlib/public/Darwin/ObjectiveC`, `stdlib/public/Darwin/Dispatch` and its shims header, `stdlib/public/SwiftShims/DispatchOverlayShims.h`; `stdlib/public/Darwin/CoreFoundation`, `CoreGraphics` and `Foundation`, with their shims headers and the `utils/gyb` that generates `CGFloat.swift` and `NSValue.swift`) | `SWIFT54_SHA` + `SWIFT54_TARBALL_SHA256` in `pins.env`, fetched by `fetch_source` into `swift-5.4` | ❌ untrackable: frozen, since upstream removed the files in 5.5 and Mavergreen owns them; as for swift-6.2 | n/a: moves only by a deliberate edit |
| swift-4.0 API notes (`apinotes/Foundation.apinotes`, `apinotes/CoreGraphics.apinotes` and, later, `apinotes/AppKit.apinotes`): API notes for the Foundation, CoreGraphics and AppKit overlays (Apache 2.0); 10.9's SDK predates Swift and has none | `SWIFT40_SHA` + `SWIFT40_TARBALL_SHA256` in `pins.env`, fetched by `fetch_source` into `swift-4.0` | ❌ untrackable: frozen: the pin is for those three files only, and Mavergreen owns it; no `renovate:` marker, and no updater (Renovate, the pins bot, `pin-source-tarballs.sh`) names the pin | n/a: moves only by a deliberate edit |
| swift-5.2.5 AppKit overlay source (`stdlib/public/Darwin/AppKit`), the last tree with it | `SWIFT525_SHA` + `SWIFT525_TARBALL_SHA256` in `pins.env`, fetched by `fetch_source` into `swift-5.2.5` | ❌ untrackable: frozen, since upstream removed the files after 5.2 and Mavergreen owns them; as for swift-6.2 | n/a: moves only by a deliberate edit |
| Overlay source patches (`patches/overlays/`, applied with `-p0` from a tree root: `0002`, to the `SWIFT_SHA` tree's `apinotes/Dispatch.apinotes`, marks `dispatch_sync` and `dispatch_barrier_sync`'s block `NoEscape` and `dispatch_block_flags_t` a `SwiftWrapper` struct; `0014`, to the same file after `0002`, marks `dispatch_group_create` and `dispatch_semaphore_create` as returning non-nil, so `DispatchGroup()` and `DispatchSemaphore(value:)` are not failable initializers; `0015` declares the Dispatch types `Sendable` (unchecked) exactly where Apple's newest SDK does (5.4 predates it; not `DispatchWorkItem`, nor a source's event flags), so a Swift 6 client can capture a queue or a semaphore in a `@Sendable` closure; `0016`, to `Dispatch.swift` and the apinotes, declares `activate()` at 10.9 over `dispatch_activate`, imported as `__activate()`, so a program calls libswiftDispatch, which links Recaulk's, not the C function, which 10.9 lacks; `0003` to `0013`, to the swift-5.4 tree's Dispatch overlay sources and shims: `0003` maps `DispatchQueue.global(qos:)`'s QoS class to a 10.9 queue priority below macOS 10.10, `0004` `0005` `0006` `0008` lower to 10.9 what macOS 10.12 added and Recaulk declares and defines (the autorelease frequencies, `initiallyInactive`, the target passed at creation, `dispatchPrecondition`; `0005` also drops an initially inactive queue's QoS on macOS 10.10 and 10.11), `0009` `0010` remove `DispatchQueue.qos`, which Recaulk cannot read back, and the DATA_REPLACE source, which no 10.9 or Recaulk header declares, `0011` unwraps what the nullability-free 10.9 headers import as optionals in `DispatchData` and `DispatchIO`, `0012` lowers to 10.9 the availability of what Recaulk defines and declares (`DispatchWorkItem` with its `wait` and `notify`, the QoS types, a source's `activate()`), `0013` submits barrier-flagged work, and a barrier-flagged notification, as a barrier below macOS 10.10 since Recaulk's `dispatch_block_create` drops its flags; the other flags (detached, assignCurrentContext, noQoS, inheritQoS, enforceQoS) are dropped there, 10.9 having no vouchers or QoS; `0007` is retired; `0017` to `0021`, `0044` and `0048`, to the swift-4.0 tree's `CoreGraphics.apinotes` and `Foundation.apinotes`, name what the 5.4 overlays read and 10.9 declares (the CoreGraphics getters, `CGColorSpaceModel`, `CGRectEdge`, `NSCalendarUnit`'s cases), name `CGRectNull` and `CGRectInfinite` `CGRect.null` and `CGRect.infinite`, as later SDKs do, mark non-nil, and NoEscape, what the overlay relies on, and make `checkResourceIsReachable` non-throwing; `0022` to `0041`, `0043`, `0045` and `0046`, to the swift-5.4 tree's Foundation overlay sources and shims, rename what 5.4 spells as a later SDK does to 10.9's spelling, or name by value a constant neither declares, and remove what neither the 10.9 SDK nor Recaulk declares, each removal naming the Recaulk declaration that would restore it; `0047`, to its `NSDictionary.swift`, bridges an empty `NSDictionary` to an empty `Dictionary`, as the 6.4 stdlib it is built against hands 5.4's in-place bridges no buffers for one, where they trapped; `0062`, to the same `NSStringAPI.swift` after `0034`, restores `localizedLowercase`, `localizedUppercase` and `localizedCapitalized` at 10.9, each calling NSString's 10.8 `*WithLocale:` method with the current locale, which is what NSString documents its 10.11 getters to be (the overlay backs them itself; `localizedStandardContains` and `localizedStandardRange` stay removed); `0049` to `0055` and `0057`, to the swift-5.2.5 tree's AppKit overlay sources, keep what 10.9 declares and remove what it does not, each removal naming what would restore it: `0049` no playground quick looks of `NSCursor` and `NSView` (deprecated since Swift 4.2), `0050` `NSApplicationMain` passes on `argv` as 10.9 declares it, with no nullability, `0051` no numeric `RawRepresentable` conformances (10.9 declares none of the seven types a Swift wrapper type), `0052` no URL resource thumbnails (10.10), `0053` the grays fill draws through the graphics context's `graphicsPort` and saves and restores the `CGContext` by its C functions, `0054` no `NSWindow.Depth` depths (10.9's `NSWindowDepth` is a plain `int`), `0055` no `NSAnimationEffect.show` (10.9's `NSAnimationEffect` is a plain integer), `0057` the colors fill passes 10.9's list of optional `NSColor`s; `0056`, `0058` to `0061` and `0063`, to the swift-4.0 tree's `AppKit.apinotes`, make the C functions the overlay wraps private to Swift, and give the Swift names later SDKs' API notes give: `makeView(withIdentifier:owner:)`, `NSView.frameDidChangeNotification` and `NSFont.fontSetChangedNotification`, AppKit's option sets and enums nested in their classes (`NSEvent.ModifierFlags`, `NSWindow.StyleMask`, ...), its string types (`NSImage.Name`, `NSNib.Name`, `NSFontDescriptor.AttributeName` and its `family`), and, as `0063`, `NSFontDescriptor.SymbolicTraits`' `monoSpace` and the rest, `NSColor.separatorColor`, `NSView.AutoresizingMask`'s `width` and the rest, and `NSCompositingOperation.xor`, each taking effect where the SDK view declares the type it names; `0001` and `0042` are retired) | this repo | n/a | auto-repackages `-mavericks.(N+1)`: they change what ships |
| Sparkle framework, MacOSX10.9 SDK (the toolchains link against its original stub files, fetched with shipyard's pin by `lib.sh`'s `sdk109_stubs`, on every host: below) | `Mavergreen/shipyard@v1` | ✅ github-actions manager tracks the tag | `@v1` is a moving tag; nothing auto-repackages |
| MacOSX11.3.sdk, the pinned modern SDK the runtime builds against (CI and OS X 10.9 alike), and the cross toolchain's arm64 binaries too | `Mavergreen/shipyard@v1` (`sdk-pins.sh`'s arm64 pin, fetched by `fetch_sdk.sh --arch arm64`) | ✅ github-actions manager tracks the tag | `@v1` is a moving tag; nothing auto-repackages |
| Apple clang, the `macos-26` runner's Command Line Tools (compiles the cross toolchain's LLVM, clang, lld and the C++ half of `swift-frontend`) | the runner image, not pinned | ❌ untrackable: no datasource for a hosted runner's Command Line Tools. The pinned MacOSX11.3.sdk bounds what those binaries record (minOS 11.0, SDK 11.3, checked by the compat guard), and `scripts/audit-imports.py` checks every Swift, C++ and ObjC runtime import of `swift-frontend` against it (it audits only a binary that links libswiftCore, so not `clang` or `ld64.lld`, whose libc++ imports nothing checks) | a runner-image change reaches the next release; those checks run on every build |

## One C++ runtime: libcxx22, on the OS's own libc++abi

The runtime is C++ as well as Swift, and the family keeps one shared libc++ in every process, its own,
never the OS's (`/usr/lib/libc++.1.dylib`, which predates clang22's headers and belongs to Apple's code).
So the stdlib's C++ compiles against the pinned clang22's own libc++ headers (`-nostdinc++ -isystem`, the
directory prefix-mapped, since cross and native find it in different places) and `-nostdlib++` links
libcxx22's `libc++.1.dylib` by path: `-L` would be searched inside the SDK first, `-isysroot`'s doing, and
find the SDK's libc++, which on 10.9 is the OS's. Runtime patch 0009 drops `Metadata.cpp`'s `-lc++`
autolink, which exists for a statically linked libswiftCore (never built here) and would load the OS's
libc++ beside libcxx22's. libcxx22 re-exports the OS's `/usr/lib/libc++abi.dylib`, so a process has one
C++ exception runtime: two copies crash when one catches what the other threw, which is why the pin must be
22.1.8-mavericks.5 or later, the first libcxx22 built that way (`tests/pins-test.sh` refuses older).
`build.sh` refuses a runtime dylib that does not link libcxx22's libc++, links the OS's beside it, or
defines a C++ ABI symbol of its own. libobjc on 10.9 itself links the OS's libc++, so a Swift process
loads both libc++ dylibs; they coexist under different install names, and share the one libc++abi.

From 22.1.8-mavericks.28 libcxx22's `libc++.1.dylib` is named `@rpath/libc++.1.dylib` (it loads its
`libc++abi.1.dylib` by `@loader_path`, which ld64.lld follows beside the fetched file, so the link needs no
second `-syslibroot`). 10.9's dyld loads the first image of that name for every request spelled `@rpath/`,
whatever file a later rpath would reach, so a process keeps one libc++ while some consumers still name the
old absolute path, as long as each `@rpath` reaches the installed file. So libswiftCore,
libswiftSwiftOnoneSupport and libswift_Concurrency (and the libswiftCompatibilitySpan.dylib link to Core)
link `@rpath/libc++.1.dylib` and carry exactly one LC_RPATH, the installed `/usr/local/mavergreen/libcxx22/lib`
reached from their own install location: `@loader_path/../../../../mavergreen/libcxx22/lib` from the runtime
pkg's `lib/swift`, `@loader_path/../../../../../mavergreen/libcxx22/lib` from the toolchains' `lib/swift/macosx`,
one directory deeper. `build.sh` links the first and refuses any shipped dylib that names libcxx22 by an
absolute path; `scripts/stage-toolchain.sh` rewrites it to the second in place (both paths fill a 64-byte
load command, so nothing else moves, and the bytes are what cctools' `install_name_tool -rpath` writes:
10.9 has none without the Command Line Tools). The toolchains' three dylibs are therefore not the runtime
pkg's bytes, in that one field; the native and cross toolchains' are still each other's, and `self-host.sh`
links the installed libcxx22 beside each stage it runs, outside the prefix it compares. No pkg bundles a
copy of libcxx22 yet: a bundled copy beside a consumer that still names the absolute path would load a
second libc++.

The runtime pkg and the native toolchain pkg (whose stdlib dylibs are the runtime's, loaded on 10.9)
require libcxx22 at the pin or later (`--requires "libcxx22>=$CLANG22_VERSION"`: shipyard's generated
preinstall refuses a missing or older one before installing anything); the cross toolchain only links against its copies, on a modern Mac, and requires nothing. The
path `/usr/local/mavergreen/libcxx22/lib` lasts until the family's flag day, when libcxx22 becomes the
unlined `libcxx` under `/opt` and this runtime, moving there too, takes the rpath that reaches it.

## Recaulk: the OS APIs 10.9 lacks, one owner

Where the runtime calls an API OS X 10.9 lacks, and the family's Recaulk back-fills it, libswiftCore links
Recaulk's definition instead of carrying a patch of its own: `os_system_version_get_current_version`
(macOS 10.12), which runtime patch 0002 used to guard with a CoreFoundation plist read, and
`objc_readClassPair` (10.11), for which patch 0003 used to realize runtime-instantiated classes itself.
Each definition is a forwarder: where the OS has the function, it calls the OS's; on 10.9, Recaulk's
body. Recaulk's realization does what 0003's did and more: it carries the superclass's custom
retain/release and allocWithZone flags, without which objc_retain counts in libobjc's side table while
Swift counts in the object, and attaches the class's own methods, without which a bridged Dictionary
or Set answers nothing (`tests/objc_refcount_bridging_test.swift`; both failed on 0003's path). Not
`_objc_realizeClassFromSwift`: upstream keeps its legacy, fragile-layout path when that is absent, which
is what a 10.9 deployment target's class metadata is built for; revisit if a 10.9 consumer reports
"does not have a fragile layout" or needs resilient ObjC class stubs. A known gap, 0003's too: on 10.9 a
runtime-realized class is not linked into its superclass's subclass list, so a method swizzled, replaced or
added by a category on an ancestor after the class has cached that selector is not flushed from its cache;
don't rely on swizzling or KVO in such ancestries on 10.9 until a Recaulk release links its realized classes into
libobjc's class tables. Patch 0005 asks libobjc itself,
not the weak import, whether it has `objc_readClassPair`, since Recaulk's realization slides no ivars
either. For the OS version, upstream's own failure value stays (0.0.0, never a guessed 10.9.0):
`#available` does not go through it, compiler-rt's `__isPlatformVersionAtLeast` in each binary does, and
only `_swift_stdlib_operatingSystemVersion`, an ABI entry point kept for old binaries, calls it
(`tests/availability_test.swift` holds both to 10.9.5 on 10.9.5).

libswiftCore also takes Recaulk's `fma`, `fmal` and `truncl`, which 10.9's libm has but gets wrong: `fma`
gives a cancellation the wrong sign (`Double.addingProduct` calls it at -Onone) and tiny results the wrong
zero, `fmal` misrounds (Recaulk measured 5484 of 80124 roundings wrong on 10.9; `Float80.addingProduct`
calls it), and `truncl` gives `-0` and small negatives `+0` (`Float80.round(.towardZero)`). Recaulk's are
correct, and used on every macOS, as no later x86_64 libm is known to be right (its PROVENANCE, "fma, fmal
and truncl"). No other shipped dylib imports any of them. That fixes only the calls compiled into
libswiftCore, such as a generic `addingProduct` at -Onone that goes through its witness: the stdlib's
floating-point operations are inlinable, so a program's own code calls `fma`, `fmal` and `truncl` too, and
would bind them to libSystem's, so the toolchains link Recaulk into every program too (below, "Recaulk in
every program"). Upstream's `test/stdlib/FloatingPoint.swift.gyb`, which found `fma` and `truncl`, passes on
10.9 since.

`build.sh` links a subset of `librecaulk.a`, never the whole archive, which would bind six of
libswiftCore's weak imports where it means one: the runtime reads a weak import's presence as "the OS has
this", so `os_signpost_enabled` would turn its tracing on and then call the `os_log_create` and
`os_signpost_id_generate` no 10.9 has, and `objc_readClassPair` and `_objc_realizeClassFromSwift` would
flip the realization paths upstream and patch 0005 choose by. `lib.sh`'s `recaulk_subset` picks, by symbol,
the members that define each name in `RECAULK_RUNTIME_SYMBOLS` and what they need from the archive, and
refuses a member that defines any other API, unless Recaulk lists it as an image-local shadow (below). A
name those members need that OS X 10.9's libSystem defines (the 10.9 SDK's stubs say which) binds to
libSystem unless a `RECAULK_*_SYMBOLS` names it: since 20261118.1 Recaulk's `socket_close` member shadows
`close` and `dup2`, which its `os_system_version` member and legacy-support's `atcalls.c` call, and no dylib
here takes those shadows. The link hides every global they define (`-unexported_symbols_list`), so
libswiftCore exports what it did before. Step 7 refuses a runtime that
still imports a Recaulk-supplied API, does not define it, exports it or any `___recaulk_` name, or no
longer weak-imports the APIs whose presence the runtime reads from the OS. The archive's SHA-256 is one of
the stdlib build's stamped inputs, so a Recaulk bump starts that build afresh. Recaulk's notice is in
`NOTICE`.

libswiftDarwin takes a subset of the same archive the same way, for `openat` (macOS 10.10): the overlay
calls it, so on 10.9 it would be a strong import that fails to load. `build.sh` links `recaulk_subset`'s
pick into libswiftDarwin and hides every global it defines, so the dylib exports what the overlay sources
define and nothing of Recaulk's. Its members are Recaulk's forwarder and resolver and two files of
macports-legacy-support, `atcalls.c` (under the APSL 2.0) and `pthread_chdir.c` (MIT). Every global they
define is `openat` or `___recaulk_`-prefixed: since 20261108.3 Recaulk also prefixes the incidental globals
it once left bare (clang's block helpers in its dispatch member, legacy-support's `best_fchdir`), so a stray
global is a request to Recaulk. Step 7 checks libswiftDarwin as it does libswiftCore: `openat` defined in it,
exported by nothing, and no longer an import.

`recaulk_subset` has one list of exceptions, and it is Recaulk's: `share/recaulk/image-local-shadows.txt`
(since 20261120.3; `fetch-recaulk.sh` refuses a Recaulk without it, and `build.sh` hands it over as
`RECAULK_IMAGE_LOCAL_SHADOWS`). Each line, `<member> <symbol> <reason>`, is a name 10.9's libSystem already
exports that the member deliberately defines again, hidden and weak, so that it binds only inside the image
that links the member. A global a picked member defines is taken when it is a named API, `___recaulk_`-prefixed,
or a (member, symbol) pair the list names; anything else is still refused, naming the member and the symbol.
Each subset also names the shadows it expects to carry, as `<member>:<symbol>` pairs
(`RECAULK_CONCURRENCY_SHADOWS`, `RECAULK_DISPATCH_SHADOWS`; none for libswiftCore and libswiftDarwin), and the
build fails when the pairs taken differ in either direction, so a later Recaulk cannot add a shadow to a member
we link, or move one to another member, unseen. The shadows go into the unexported list with the rest. Step 7
holds libswiftDispatch's to its image: each shadow and its `___recaulk_` name defined in the dylib and
non-external. Which libraries carry which:
- libswift_Concurrency: `dispatch_queue_create` and `dispatch_resume`, from the member that holds
  `dispatch_activate`'s 10.9 body (`recaulk-dispatch_inactive.o`). Recaulk keeps that member's
  inactive/activated state where every image's copy finds it (associated objects under process-unique
  selectors, guarded by `objc_sync`), so `dispatch_activate` must not be split from the two. On Apple platforms
  libswift_Concurrency calls neither itself, so its link drops both copies: the shipped dylib holds
  `dispatch_activate`'s body and none of the shadows, and the subset's expected pairs are the only check.
- libswiftDispatch: those two, and `dispatch_get_global_queue` (`recaulk-dispatch_global_qos.o`), which gives a
  QoS class a global queue where 10.9's answers NULL. Recaulk's `dispatch.h`, which the overlay compiles against,
  renames the three calls to `___recaulk_dispatch_get_global_queue`, `___recaulk_dispatch_queue_create` and
  `___recaulk_dispatch_resume`, which `RECAULK_DISPATCH_SYMBOLS` names, so the overlay takes those members.

`atcalls.c` is Apple's code under the APSL 2.0, whose section 2.3 asks for the "source is available"
notice "in the code itself as well as in related documentation". Since 20261108.3 Recaulk compiles that
notice into each Apple-derived member, as a string the linker may not dead-strip, and lists it in
`share/recaulk/notices.tsv` (the same file as the release's `recaulk-notices.tsv`, verified with the pkg by
the release's `SHA256SUMS`). Step 7 holds every dylib that links a Recaulk subset to it (`lib.sh`'s
`recaulk_notices`): each member the subset links that the tsv lists under the APSL must still have its
notice in the dylib's strings after our link, and in `NOTICE`, whitespace aside. Today that is
libswiftDarwin's `mp-atcalls.o`; libswiftCore links only Recaulk's own ISC code. A bump that pulls in
another APSL member fails the build until `NOTICE` carries its notice too. The tsv lists only APSL
members, so a linked MacPorts `mp-*` member with no row fails too, unless `build.sh`'s
`RECAULK_NOTICES_REVIEWED` names it: someone read its source's licence and `NOTICE` carries it
(`tests/notice-test.sh` holds `NOTICE` to each name). Today that is `mp-pthread_chdir.o`, under
legacy-support's MIT LICENSE, and libswift_Concurrency's `mp-time.o` (below), under its own ISC-style grant. An Apple-derived member Recaulk forgot to list cannot pass silently.

libswift_Concurrency takes a third subset, `RECAULK_CONCURRENCY_SYMBOLS`: `voucher_copy` and `voucher_adopt`,
which it imports strongly, so without them it does not load on 10.9; `qos_class_self`, `clock_gettime`,
`clock_getres` and `dispatch_activate`, weak but called with no check (every task, every clock read and
`Task.sleep`, a sleep with tolerance); `os_release`, once a voucher is non-NULL; and
`dispatch_assert_queue$V2`, weak and called with no check from `MainActor.assumeIsolated`,
`preconditionIsolated` and `assertIsolated` off the main queue's own job (Recaulk's traps only where the
thread is provably off the queue, as 10.9's libdispatch cannot always tell). Runtime patch 0013
gives Concurrency's link a hook, `MAVERGREEN_CONCURRENCY_LINK_FLAGS`, so this subset and its unexported
list reach that dylib alone. The members include legacy-support's `src/time.c` (`clock_gettime`,
`clock_getres`), whose own notice is in `NOTICE`; it has no notices-list row (it is not APSL), so
`RECAULK_NOTICES_REVIEWED` names `mp-time.o` and step 7's notice check runs over libswift_Concurrency too.
Every global the subset defines is a named API, `___recaulk_`-prefixed (the dispatch member's block helpers
among them), or one of its two image-local shadows (above). Step 7 checks libswift_Concurrency
as it does libswiftCore, and holds its tracing's weak imports (`os_signpost_*`, `_os_log_create`) to the OS's.

libswiftDispatch takes a fourth, `RECAULK_DISPATCH_SYMBOLS`: `dispatch_block_create` and
`dispatch_block_create_with_qos_class` (every `DispatchWorkItem`), `dispatch_block_cancel`,
`dispatch_block_testcancel`, `dispatch_block_wait` and `dispatch_block_notify` (its `cancel()`, `isCancelled`,
`wait` and `notify`), `dispatch_queue_attr_make_with_qos_class`, `_with_autorelease_frequency` and
`_initially_inactive` (a queue made with a QoS, an autorelease frequency or `.initiallyInactive`),
`dispatch_queue_create_with_target$V2` (every queue the initializer makes), `dispatch_activate`
(`activate()`), and `dispatch_assert_queue$V2`, `dispatch_assert_queue_not$V2` and
`dispatch_assert_queue_barrier` (`dispatchPrecondition`): the APIs macOS 10.10 and 10.12 added that overlay
patches 0004 to 0012 make the overlay's 10.9 API; and the
`___recaulk_` definitions of `dispatch_get_global_queue`, `dispatch_queue_create` and `dispatch_resume`, which
Recaulk's `dispatch.h` binds the overlay's calls to (above). The overlay calls them, so on 10.9 they would be
imports that fail to load. `build.sh` links them into libswiftDispatch alone and hides every global they define, as for libswiftDarwin,
and step 7 checks libswiftDispatch as it does the others. The members are Recaulk's own code; its block member
keeps the cancel flag in a `CFData`, so libswiftDispatch links CoreFoundation, as libswift_Concurrency does. The overlay is
compiled against the declarations every program's `swiftc` shows the importer (`recaulk-importer`, built from the
same Recaulk by `lib.sh`'s `recaulk_importer_layout`) and the patched `Dispatch.apinotes`, so it declares what a
program sees.

Each image that links Recaulk has its own copy of it, and since 20261120 those copies share a block's cancel
state, as they share a queue's activation: Recaulk keys both by process-unique selectors, so a raw C block the
program's own copy of Recaulk created (the toolchains link one into every program, below) and the overlay's copy
cancels, or the reverse, is cancelled.

What a program loses of Swift 5.4's Dispatch overlay, on any macOS; each comes back when Recaulk declares, and
defines as the API needs, the C function it calls, and the overlay patch that removes it is dropped:
- `DispatchQueue.qos` (patch `0009`): Recaulk declares and defines `dispatch_queue_get_qos_class`, but it
  answers `QOS_CLASS_UNSPECIFIED` whatever class the queue was made with (10.9 keeps none), so `qos` could
  not read back what was set.
- The user-data-replace source, `DispatchSource.makeUserDataReplaceSource` (`0010`):
  `DISPATCH_SOURCE_TYPE_DATA_REPLACE`.

What macOS 10.10 and 10.12 added past `DispatchWorkItem` itself, which the overlay gives 10.9 programs through
Recaulk (patches `0004`, `0005`, `0006`, `0008`, `0012` and `0016`), and how each behaves there:
- `dispatchPrecondition`, all three conditions: Recaulk's `dispatch_assert_queue` and `_not` tell the queue a
  block runs on through a queue-specific value they set on it, its targets included, and trap with
  libdispatch's message when it is the wrong one. They are lenient: where 10.9 cannot tell which queue is
  current (the main queue once the main thread has exited, say, or code on no queue at all), they return, so a
  precondition traps only where Recaulk can prove the thread is on the wrong queue. `.onQueueAsBarrier` checks
  only that the block is on the queue, not that it runs as a barrier. The upstream Concurrency tests that use
  `dispatchPrecondition` therefore check less below macOS 10.12 than on it and later.
- `DispatchWorkItem.wait` and `notify`: Recaulk's `dispatch_block_wait` and `dispatch_block_notify` wait for,
  and notify after, the work item's block. A barrier-flagged notification is submitted as a barrier below
  macOS 10.10 (`0013`), as work is.
- The `autoreleaseFrequency:` argument: below macOS 10.12 Recaulk's
  `dispatch_queue_attr_make_with_autorelease_frequency` returns the attribute unchanged, so `.workItem` and
  `.never` run as `.inherit` does, and a queue drains autoreleased objects as 10.9's libdispatch always has.
- `DispatchQueue.Attributes.initiallyInactive` and `activate()`, on a queue or a source (the overlay's, so
  a program never imports `dispatch_activate`, which 10.9 lacks): Recaulk's queue made inactive runs nothing until `activate()`, which starts it, or a
  source, once; a source's first `resume()` counts as its activation, so an `activate()` after it does not
over-resume (as from 10.12 on, where a `resume()` of a queue made inactive traps; Recaulk lets a queue's pass),
  for programs built with a toolchain at this Recaulk (an older `librecaulk.a`'s `resume()` does not mark the
  activation). A known limit until Recaulk composes the two: on macOS 10.10 and 10.11, where the OS has QoS
  attributes but no inactive one, a queue asked for both is made inactive without its QoS (`0005`), as the OS's
  `dispatch_queue_attr_make_with_qos_class` cannot take Recaulk's inactive attribute and Recaulk's
  `dispatch_queue_attr_make_initially_inactive` would make an OS QoS attribute's queue serial; 10.9 and 10.12
  and later are unaffected.
- `DispatchQueue(label:qos:attributes:target:)` passes `target:` at creation, as upstream does on 10.12, through
  Recaulk's `dispatch_queue_create_with_target$V2`, which creates the queue and sets its target before
  returning it (before suspending it, for an inactive one).

With this overlay, every dispatch source is one Objective-C class, `OS_dispatch_source`, and the overlay adds each
per-kind protocol to it, so a dynamic cast cannot tell a source's kind: a timer is `as? DispatchSourceTimer`,
and `as? DispatchSourceRead` too (checked on 10.9.5). Keep the type the `DispatchSource.make...Source`
function returns; nothing Recaulk declares changes this.

Step 7 also holds every dylib it ships, and the test-support libraries, to what OS X 10.9 has
(`scripts/imports-on-10.9.sh`): each symbol imported from `/usr/lib` or a framework must be exported by
that library's stub in the 10.9 SDK, or be weak and listed in `scripts/resources/weak-absent-on-10.9.txt`
beside the guard that reads it first. A strong import that 10.9 lacks otherwise links against the 11.3 SDK
without complaint and fails in dyld on a real 10.9 box.

## Recaulk in every program

Both toolchains link Recaulk into every program and dylib their `swiftc` builds, as mavericks-clang-22 links
it into every program its clang builds. The stdlib's floating-point operations are inlinable, so a program's
own code calls `fma`, `fmal` and `truncl`, which 10.9's libm gets wrong (above); libswiftCore's hidden copies
reach only libswiftCore's own calls. Each toolchain pkg carries its own copy of `librecaulk.a` at pins.env's
`RECAULK_VERSION`, in `lib/recaulk/` with Recaulk's `notices.tsv` and a `VERSION` file:
`scripts/stage-toolchain.sh` takes them from `fetch-recaulk.sh` (the pkg verified against its release's
`SHA256SUMS`) and refuses a Recaulk prefix whose `mavergreen.plist` names another release. `toolchain_digest`
covers `lib/recaulk`, the importer's `lib/swift/recaulk-importer` and `lib/swift/apinotes`, and the SDK view's
`lib/swift/sdk-view` (Recaulk's `recaulk-materialize`, its `recipes.json` and `profiles.json`, and
`swift-foundation.stamp`, the line that binary prints for `--print-stamp`), so both pkgs carry the same bytes.
`swiftc` gives the tool those two files by absolute path, never an installed Recaulk's, and keys each view by
the stamp and the SDK's real path; a view whose `stamp.json` the tool refuses is refused, naming the directory
to delete.

The driver's linker, `libexec/mavergreen-swift/ld` (`toolchain/ld`), puts the archive on the line just before
the driver's first `-lobjc` or `-lSystem`. ld pulls a member only for a symbol still undefined there, so a
program defines Recaulk's weak, hidden `fma`, `fmal` and `truncl`, plus any back-fill it calls itself (a
function it declares with `@_silgen_name` or in its own C: the overlay's `openat` binds libswiftDarwin's
hidden copy, so `import Darwin` reaches none), and binds everything else to libSystem as before. The archive must precede
`-lSystem`: after it, ld has already taken libSystem's definition (the A1 probe: `-Xlinker <archive>` lands
after `-lSystem` and does nothing). It goes in the linker wrapper, not among `swiftc`'s inputs, because only a
link reaches that program: as an input it broke `-c`, `-typecheck`, `-emit-module` and the module name
`-emit-library` infers, and `swiftc -v` tried to link the archive alone. A line without `-lSystem` (`ld -v`)
reaches lld unchanged; `-emit-library -static` runs libtool, not ld, so a static library takes no copy and the
program that links it takes one. A user's own inputs, `-l`, `-L` and `-Xlinker` arguments stay where the
driver puts them. A dylib takes its own copy, as Recaulk wants ("every image gets its own copy"). Only the
libm members (`fma`, `fmal`, `truncl`) are private externs, so two images never share those. Recaulk's
back-fill forwarders and `___recaulk_impl_*` are external: a user dylib that uses a back-fill exports them.

The bundled `clang` and `clang++` link Recaulk too, through `toolchain/clang.cfg` (installed as `clang.cfg`
and `clang++.cfg`), as mavericks-clang-22's cfg does: its link-only `$-Wl,<CFGDIR>/../lib/recaulk/librecaulk.a`
(`<CFGDIR>` is the cfg's directory, so it moves with the toolchain; a compile never sees it) precedes the
driver's `-lSystem`. One path per driver, so the archive is never added twice: clang runs `bin/ld64.lld`
itself, never the `libexec/mavergreen-swift/ld` wrapper, so the cfg is the only path for clang and the
wrapper the only one for swiftc. `tests/toolchain-smoke-test.sh` pins the archive once on clang's and
clang++'s link lines, defining `fmal` hidden, with `clang -c` clean and a copied toolchain naming its own copy.
The runtime is the exception: `build.sh`, given a host toolchain of ours, compiles and links the stdlib with
`lib.sh`'s `native_host_shim`, whose `clang` and `clang++` run that toolchain's clang with
`--no-default-config` and the cfgs' other lines (the 10.9 floor, `-U __availability_version_check`), never
this one. The whole archive would bind the runtime's weak imports of the OS (above) to Recaulk's; the
runtime links only its subset. The smoke test pins that the shim's link lines name no `librecaulk.a`.

Most programs take only Recaulk's own members, under its ISC licence. A program that itself calls an API Recaulk
builds from Apple's code (`openat` and the other `*at` calls, `fdopendir`, `fstatat`, `utimensat`,
`futimens`) links an APSL member, which carries its notice as a string in the program; its author should
repeat that notice in the program's documentation (the README says so). `lib/recaulk/notices.tsv` lists those
members and their notices. The toolchain pkgs redistribute the archive itself, so `NOTICE` carries Recaulk's
licence, the notice of every APSL member in it and the licence of every other MacPorts member; step 7 of
`build.sh` holds `NOTICE` to the whole archive (`recaulk_notices` over `librecaulk.a`, with
`RECAULK_ARCHIVE_REVIEWED` naming the MacPorts members that have no row).

## The compiler's runtime table: 10.9's Swift runtime is the pkgs'

Upstream's compiler maps each Swift runtime version to the OS release that first shipped it
(`RuntimeVersions.def`), and refuses, for an older target, anything that needs a newer runtime: `async`
and actors (5.1 to 5.5), parameter packs in generic types (5.9), typed-throws function types (6.0). A
client built for a macOS below 10.14.4 records `@rpath/libswiftCore.dylib` (Core's `$ld$previous`), and
on a Mavergreen 10.9 the runtime it loads is the swift-runtime pkg's, 6.4, not the OS's. Compiler patch
`0003` (`patches/compiler/0003-runtime-versions-macos-10.9.patch`, both toolchains) makes the table depend
on the target, in one place (`lib/AST/Availability.cpp`), by one rule: **a gate opens when what it guards
ships in our pkgs, and stays closed when what it guards is the OS's.** Below 10.14.4, every released
Swift version is available from 10.9. From 10.14.4, where clients load the OS's `/usr/lib/swift`,
upstream's table holds exactly, so a binary built for 10.15 imports nothing that 10.15's runtime lacks.
What the OS's libobjc provides keeps upstream's table on every target, and so stays closed for 10.9:
`ObjCMetadataUpdateCallback` (which also keeps the legacy-layout path that runtime patch 0007 and
Recaulk's `objc_readClassPair` realization depend on), `ObjCGetClassHook`, `ObjCClassStubs`,
`ObjCIsUniquelyReferenced`, and three callers that read a Swift version directly for an OS need
(`objc_opt_self`, `@objc @implementation`, ObjC protocol emission). The two `.def` files stay upstream's.
The same rule covers the library's own declarations. Swift's `@available(SwiftStdlib N, *)` macros stay
upstream's, so `Task.sleep(for:)` still reads macOS 13.0 and `InlineArray` 26.0 in the modules we ship, for
every target; so do the declarations marked `StdlibDeploymentTarget N` (`Duration`, the clocks), which
`build.sh` builds with `SWIFT_STDLIB_ENABLE_STRICT_AVAILABILITY` (without it the stdlib's CMake writes the
deployment target, 10.9, into them, and a client built for 10.15 could use `Duration`, which 10.15's own
runtime lacks). Below 10.14.4 only, the compiler reads a declaration of a module the runtime pkg ships
Swift code for (`Swift`, `_Concurrency`, `SwiftOnoneSupport`, `_Builtin_float`) as available from 10.9
when its macOS version is a released runtime's (`RuntimeVersions.def`, 5.0 through 6.4): the deserializer
moves that one `introduced:` version as it reads the attribute. `Darwin` and `ObjectiveC` stay as written,
since their availability is the OS's APIs'; deprecations, obsoletions and unavailability never move.
`Span` is opened with the rest: Core's `$ld$previous` sends its symbols to
`@rpath/libswiftCompatibilitySpan.dylib` for any client below macOS 26, and the runtime pkg ships that name
as a link to `libswiftCore.dylib`, as upstream's own stdlib install does beside a Core that has Span. So a
program built for 10.9 that uses Span needs a runtime pkg that has the link, as one using any other new API
needs a runtime that has it, and an app that bundles our runtime must bundle the link with it.
`_Concurrency` is imported implicitly, as Apple's swiftc does: the toolchains ship `_Concurrency.swiftmodule`
and `_Builtin_float.swiftmodule` and `libswift_Concurrency.dylib`, the runtime pkg that dylib alone. `_Builtin_float`
is a module only. Its dylib is a stub whose every export (but its force-load symbol) libswiftDarwin
defines, so no pkg ships it and no program links it; step 7 checks that, so a Darwin that lost a symbol fails
the build, not a client. Below 10.14.4 the rule above lets a program built for 10.9 strongly import
whatever this release's runtime pkg provides: `libswift_Concurrency.dylib`, which a program that uses
Concurrency links (one that does not, a plain or Darwin or ObjectiveC program, links no Concurrency even
though swiftc imports the module), the Span link, Core's newer entry points. On an earlier runtime such a
program fails to load, so it needs this release's runtime or newer, and a toolchain pkg requires the runtime
pkg of its own release or later. `-disable-implicit-string-processing-module-import` stays: `_StringProcessing` ships nowhere.
Every feature's class, with the symbol it needs and the compiler code that reads it, and the declaration
rule, are in `patches/compiler/0003-AUDIT.md`, and `tests/compiler-patch-audit-test.sh` holds the patch to
them. The proof programs are `tests/typed_throws_test.swift`, `tests/parameter_packs_test.swift` and
`tests/stdlib_availability_test.swift` (Core's newer APIs, Span among them, unmodified): only this repo's
compiler builds them, so `make-selftest.sh`'s swift.org-compiler mode skips them by their first line.

## Two seeds, one result

CI seeds from the swift.org compiler alone: it compiles the cross toolchain's Swift half (`build-cross`),
and the cross toolchain then compiles the standard library every package ships and the 10.9 toolchain's
Swift half (`build`). CI never builds with an earlier Mavergreen release. On OS X 10.9, `self-host.sh`
rebuilds the 10.9 toolchain with the previous release, and the result must be the release's bytes
(`self-host.sh --compare`; DEVELOPING.md). These settings, none of them an ingredient Renovate moves, keep
the two hosts' builds the same bytes:

- **Archives:** clang22's `llvm-libtool-darwin`, `llvm-ar` and `llvm-ranlib` in `build-toolchain.sh`, its
  `llvm-libtool-darwin` and `llvm-lipo` in `build-builtins.sh`, and its `llvm-ar` and `llvm-ranlib` for the
  standard library's archive in `build.sh`, never the host's Apple tools.
- **Sources:** GitHub's tarballs of the pinned commits, verified by `pins.env`'s SHA-256s and extracted
  afresh on every build, patched with the OS's `patch` (OS X 10.9's GNU patch 2.5.8 and a modern Mac's BSD
  patch 2.0 write the same bytes, and the same as `git apply` did).
- **Version stamps:** LLVM's, clang's and lld's are forced to `LLVM_SHA` and
  `https://github.com/swiftlang/llvm-project.git` (`LLVM_FORCE_VC_REVISION` and
  `LLVM_FORCE_VC_REPOSITORY`), the strings git read from a checkout; Swift's own (`SWIFT_APPEND_VC_REV`) is
  off: it reaches no shipped byte.
- **The 10.9 SDK's stubs:** `lib.sh`'s `sdk109_stubs` fetches shipyard's pinned tarball with shipyard's
  own `sdk-pins.sh` and `mavericks_fetch.sh`, and leaves its `MH_DYLIB_STUB` files as they are.
  `fetch_sdk.sh` converts them to `.tbd` where `tapi` exists, which is every modern Mac and never 10.9,
  and lld orders a `.tbd`'s exports differently from a stub's.
- **clang's linker:** `HOST_LINK_VERSION=241.9` (10.9's ld64) and `CLANG_DEFAULT_LINKER=lld`, in
  `build-toolchain.sh`, for both toolchains.
- **Paths:** the build root is mapped to `/mavergreen-build` in every compile.

A native build on 10.9 is byte-identical to CI's only with a toolchain that carries compiler patch `0004`: an
escaping-closure check in `libswift_Concurrency` takes the length of its source's path, which no prefix map reaches,
so a toolchain of 6.4.1-mavericks.9 or earlier gives a `libswift_Concurrency` whose bytes depend on the build root's
length. `self-host.sh --compare` against such a seed shows that difference, and it is the seed's, not a bug in the build.

## Why the sources are tarballs, and their SHA-256s a script's

The builds run on OS X 10.9 with nothing from Xcode's Command Line Tools, and 10.9's only git is one of
their stubs. So they fetch each pinned commit as GitHub's tarball of it (shipyard's
`fetch_pinned_source.sh`), verified by a SHA-256 in `pins.env`, and check the tags with `curl` against the
repository's ref advertisement (`<repo>/info/refs`, what `git ls-remote` reads). Renovate moves a commit
but cannot compute a hash, so a bot writes them on the Swift bump's own branch
(`.github/workflows/pins-bot.yml`, on pushes to `renovate/**`). Its first job, with read access only,
runs `scripts/pin-source-tarballs.sh`: it fetches each tarball and, with git, the commit itself, and
computes the SHA-256 only for a tarball that holds exactly the commit's tree (and, for the Linux seed, one signed by the pinned key: `LINUX_SEED_SHA256`); upstream's bytes never sit
beside a token that can write. Its second job, which reads no upstream byte, writes those four values
into `pins.env` (`scripts/pins-bot.sh`), commits them as `mavergreen-pins-bot[bot]` and pushes with a
token of the Mavergreen pins-bot GitHub App (`contents: write` on this repository alone; org variable
`PINS_BOT_CLIENT_ID`, org secret `PINS_BOT_PRIVATE_KEY`). A push made with `GITHUB_TOKEN` would start no
workflow, and a run it dispatched would not count for the PR; the App's push starts `release.yml` like any
push, that run's `build` is the check `main` requires, on the new head, and a Swift patch bump automerges
on green as the family rule says (minor and major still wait for a human, below). `build` fails, never
skips, when `build-cross` fails (GitHub counts a skipped required check as passed), so a bump cannot merge
on the stale pins before the bot has pushed. The token rule is the bot's two jobs': the `release.yml` run
builds upstream with the permissions every `release.yml` run has (`contents: write` workflow-wide, its
checkouts keeping the token), as the push that opened the branch already did. `gitIgnoredAuthors` in
`.github/renovate.json` keeps the bot's commit from marking the branch as edited by someone else. Until
the bot has run, CI fails at the first fetch, naming the pin; if the bot fails, `sh
scripts/pin-source-tarballs.sh` on the branch does by hand what it does, and `--check` writes nothing. GitHub's
generated archives have been byte-stable (10.9's curl and a modern Mac's fetched the same SHA-256s); if
GitHub ever regenerates them, the fetch fails rather than build other bytes.

## Versioning

- port

One tag, `<upstream>-mavericks.N`, names all three pkgs, so one entry covers the repo. `UPSTREAM_VERSION`
is not committed: shipyard's `release-version.sh` makes it with `scripts/derive-upstream-version.sh`
from `SWIFT_VERSION` in `pins.env`. `release.yml` derives the version once, with that script and
`--product swift-runtime`, and its `version-check` job checks it, and a publishing run's notes under
`release-notes/swift-runtime/<tag>/`, before any macOS runner starts. A push to main runs in mode `auto`; a
`local_release=true` dispatch runs in mode `local`, which is the only way to cut `-mavericks.(N+1)`.

## How a bump reaches a release

- **`SWIFT_VERSION` moved** → a new upstream. `release-version.sh` derives `-mavericks.1`, a tag that
  does not exist yet, so the push to main auto-cuts it.
- **a Swift bump's tarball SHA-256s** move with it, in the same push: still a new upstream.
- **any other pin in `pins.env`, or anything under `patches/`, moved** → an ingredient bump.
  `repackage-on-ingredient-bump.yml` dispatches `release.yml` with `local_release=true`, which cuts
  `-mavericks.(N+1)`.

The caller declares `own-upstream-paths: pins.env:SWIFT_VERSION` — a *key*, not a path, because both
kinds of pin live in one file. Without it a Swift bump would publish twice.

A run that publishes, either way, builds cold: `build-cross` and `build` restore no ccache, compile without
it and save none, and their `ccache statistics` step says so. Only a run that does not publish (a pull
request's, a push whose release already exists, a dispatch without `local_release`) compiles through ccache,
for quicker feedback.

## Every Swift bump merges on green, the real-10.9 gate included

The runtime patches are cut against specific stdlib and runtime internals, so a bump that merely builds
proves nothing about 10.9. A minor or major bump used to wait for a human for that reason, until CI could
run the real-10.9 gate. It does: `vm-test`, a required check, installs each run's pkgs on Mac OS X 10.9
(`Mavergreen/mavericks-vm`) and gates them there, so a bump whose patches apply and whose gate passes
merges like any other, as the family's default has it.

The gate is sized, so that upstream's tests can grow. `run-selftest.sh --gate` runs our own binaries 500x plus 10x
under Guard Malloc (40 of them) and upstream's, each included test at -O and -Onone and once per variant
(`SELFTEST_UPSTREAM_RUNS`, default 20, plus 1 under Guard Malloc), after a `--loads` run. The lists include 8
Darwin, 31 ObjectiveC and 75 Concurrency tests (most of the Concurrency tests built twice: lit runs them again in
Swift 5 mode with NonisolatedNonsendingByDefault; two ObjectiveC tests lit builds twice too), 182 builds, 364
upstream binaries, 404 with ours. 55 of those tests have their output checked with FileCheck, 198 of the binaries.

Measured on the real box (ultimate-hat, 12 cores, shared: load 3 to 5.5): the whole `--gate`, 274 binaries, took
70 min 41 s and passed; 280 binaries, 65 min 1 s; 310, with the Dispatch tests, 79 min 32 s (load 2 to 3; the
bundle's 310 compiles there took 3 min 39 s); 334, with the six tests that use dispatchPrecondition, 128 min 35 s
(load 13 to 25 for its first hour, another session's build, then 2 to 5; the 334 compiles took 8 min 32 s). Of
that, our dispatch_overlay_test's four binaries took 42 min: a run took 0.8 s, nearly all of it asleep (0.26 s at
310). Its sleeps and its waits that must time out were then cut to a few ms, as on a correct path no check of
theirs can fail however long they last, and its child is polled every 2 ms: a run takes 0.31 s (its four binaries'
500x + 10x Guard Malloc, 10 min 32 s). 404, with the Foundation overlay (30 more upstream tests, 27 of them
ObjectiveC's, and our foundation_overlay_test's four binaries), 105 min 52 s (load about 4; the 404 compiles took
6 min 27 s). Upstream's runs have their own limit, `SELFTEST_UPSTREAM_TIMEOUT`, 180 s. Every binary's slowest
single run on the box: clock's Guard Malloc runs take 40 to 45 s (its unguarded runs 1.3 to 1.8 s), and
cancellation_handler_concurrent's -Onone Guard Malloc run takes 65 s (100,000 tasks; 16 s at -O).
async_task_cancellation_while_running takes 13.1 s a run, asleep, and async_task_executor_default_actor_funcs 6.0
s, asleep. UnicodeUTFEncoders' Guard Malloc runs take 24 to 25 s (its unguarded runs 2.1 s). Everything else is
under 5 s, ours included. So 180 s is three to four times the box's worst. A hang still fails, three minutes
later.

One test pair is too much for the VM under Guard Malloc. cancellation_handler_concurrent's Guard Malloc runs cost
about 100 CPU-seconds at -O and 540 at -Onone, mostly in the kernel. The CI guest has 2 vCPUs, so the -Onone run
outlasts the 180 s limit, or the guest stops answering ssh. vm-test and vm-test-prebuilt therefore give that pair its 20 plain runs and no
Guard Malloc run (`SELFTEST_NO_GMALLOC`), declared below as `on-target:cancellation-gmalloc`. Its Guard Malloc runs
are taken on real 10.9 instead.

The VM estimate has to tell sleeping from computing, because a VM is no faster at sleeping. Seven suites are
sleep-bound: basic_future (4 binaries x 21 runs x 4.4 s, about 370 s), clock's unguarded runs (4 x 20 x 1.55 s,
about 125 s), async_task_cancellation_while_running (4 x 21 x 13.1 s, about 1100 s), async_task_sleep (4 x 21 x
1.55 s, about 130 s), async_task_sleep_cancel and sleep_executor (4 x 21 x 0.79 s and 0.43 s, about 100 s),
async_task_executor_default_actor_funcs (4 x 21 x 6.0 s, about 505 s), and our dispatch_overlay_test (4 x 510 x
0.31 s, about 630 s), so about 2960 s. The rest is CPU-bound: 465 s of the original upstream tests', about 320 s
of ours (foundation_overlay_test's four binaries 134 s of it), 230 s of the 66 binaries the Foundation overlay
brought (UnicodeUTFEncoders' four 132 s of it; one run of each, plain and under Guard Malloc, timed on the box)
and 1722 s of the 44 FileCheck tests' (their 134 s a run, less 52 s of that sleeping, x 21: the 55 FileCheck tests
less the six new ones, actor_detach, task_immediate_mainactor_isolation, EmptyCollectionSingletonRealization,
NSObject, Nil and objc-array-slice, counted among the 66 binaries above, and less the 5 the Dispatch tests
brought, of which async_task_sleep and async_task_sleep_cancel are counted among the sleep-bound suites above and
custom_executors_globalActor, mainactor and async_task_executor_unstructured_task_ownership run in next to no
time, as do the other new executor tests), about 2735 s. At Release 1's VM-to-box CPU ratio of 0.42 (run
40272925587), that rest would take about 1150 s, and the VM gate about 2960 + 1150 = 4110 s, 69 min. The VM
measured more: in run 46149316821 its `--loads` and `--gate` took 95 min (3 min 57 s and 91 min 12 s). From the
`--gate`'s 91 min, (5472 - 2960) / 2735, this gate's CPU-bound part ran there at about 0.92 of the box's time, not
0.42, and the budget takes the measured 95 min. Compiling in the VM is allowed a pessimistic 15 s a binary, 101
min for 404 (that run's took about 4 min). Install and smoke are allowed 18 min, a pessimistic allowance (the old
estimate's hour less its compiles and gate; that run's took about 6 min). Install, compiles, gate and smoke total
about 214 min at the worst; the whole vm-test took 106 min in that run, and vm-test-prebuilt, which compiles
nothing, 96. `vm-test`'s `timeout-minutes` is 355, the most under GitHub's 360: 1.7 times that worst case, where
it used to be twice. 20 runs stay: 20 plus 1 under Guard Malloc is a short, deterministic-test budget.

The 355 minutes cannot grow, so before tests add to the worst case, the gate must first be made shorter by what
they add: each added binary is 15 s of compiles plus its run time x 21 (x 510 for one of ours). Re-deriving the
compile allowance from measured guest compiles would give the most room back.

Owed: upstream tests the gate excludes because 10.9 or this release lacks something, each owed
until its blocker goes (the reasons are in `tests/upstream/*.list`):
- `test/stdlib/PrintFloat16.swift`: its regex literal needs `_StringProcessing`, which this release does not ship.
- POSIX.swift and mmap.swift hand the test a temp directory (`%t`), which the gate does not supply.
- `test/Concurrency/Runtime/cancellation_handler_only_once.swift` imports `Synchronization`, which this release does
  not ship.
- The 9 Concurrency tests that use `@TaskLocal` and that upstream's REQUIRES: would otherwise run on 10.9 (8 of
  them name `%swift-plugin-dir`): it is a macro, and the toolchain is built without swift-syntax, so it has no
  macro plugins.
- The Concurrency tests whose RUN: line sets an environment variable with `env` (14, the isolation-mode
  overrides and `SWIFT_DEBUG_VALIDATE_UNCHECKED_CONTINUATIONS` among them): the gate sets no variable.
- The tests whose RUN: line the gate does not translate: among them `%target-future-triple`, a dylib build, stderr
  merged into FileCheck's input, arguments handed to the test, and the flags `-enable-experimental-move-only`,
  `-enable-copy-propagation` and `-enable-actor-data-race-checks`.
- The site that reads Mirror's 6.2 availability: untested on 10.9, since the only upstream test that reaches it
  uses a C++ foreign reference, which this gate does not build.
- Tests of the environment variables above are owed with their blockers, as listed.
- Upstream's own test of the Dispatch overlay, `test/stdlib/DispatchData.swift`, the one of them that runs: the
  survey's layers (Darwin, ObjectiveC, Concurrency) do not pick it, as it imports neither Darwin nor ObjectiveC.
- `test/Concurrency/Runtime/actor_dynamic_subclass.swift`: the 10.9 SDK has no nullability, so it does not compile
  (line 32).

## Why LLVM is pinned by release tag, and checked against the Swift pin

LLVM build support cut for one Swift release and used for another builds fine and is wrong. It used
to be a branch pin (`swift/release/<minor>`) tracked by `git-refs`, which can only follow the branch
it names; from 6.4 swiftlang cuts a branch per release, so a Swift patch bump would have automerged
against the previous release's LLVM. llvm-project tags every Swift release with the same
`swift-X.Y.Z-RELEASE` name swiftlang/swift uses, so LLVM is pinned by that tag. Its release is its own
literal, `LLVM_SWIFT_RELEASE`, only because Renovate needs a value of its own to move `LLVM_SHA` by;
`build-llvm.sh` refuses to start unless the two are equal and `LLVM_SHA` is the commit the tag names.

## Why the swift.org toolchain is verified by signature, not a pinned hash

A hash can only vouch for bytes someone has already seen, so every version bump needed a human to
paste a new one. The signing identity is stable across releases, so `TOOLCHAIN_SIGNER` verifies a
version that does not exist yet. Upstream publishes no GPG signature for the macOS `.pkg`; it is an
Apple-signed installer, so `pkgutil` is the check that exists.

## Automatic publishing does not mean automatic acceptance

A macOS 26 runner is structurally blind to the 10.9-only behaviour this runtime exists to fix, so an
auto-cut release can reach a 10.9 user through Sparkle before anyone has run it on real hardware. The
trade accepted: shipping promptly and fixing real-hardware breakage forward in `-mavericks.(N+1)`.
CI green is still not acceptance: real-10.9 validation (`run-selftest.sh --gate`) is the bar for
believing a release is good; it is not the bar for publishing one.

## Conformance deviations

`check-artifact-conformance.sh` holds a release's artifacts to the family's schemes, and the compat
guard (`scripts/guard.sh`) reads the `sdk-pin` entries too. These departures are deliberate, and
each is scoped to the artifact it concerns: the first ten to the stdlib dylibs (libswiftCore,
libswiftSwiftOnoneSupport and libswift_Concurrency: the runtime pkg's, with the libswiftCompatibilitySpan.dylib link to
Core, and the same bytes but for one rpath in both toolchain pkgs), the next to the cross toolchain pkg's install floor, the
next to vm-test's upgrade from the newest release, the next to the one test the VM gates without Guard Malloc, the next ones to the swift.org mirror attached to
`-mavericks.1` releases, the next four to the iTerm2 self-test fixture's per-repo workarounds of gaps in Recaulk's SDK view
(tests/cmake/iterm2; each names the Recaulk change that retires it), and the last to the release notes' build-ingredients list, where our own patches have no upstream to link.

- sdk-pin:*/swift-runtime/lib/swift/libswiftCore.dylib: the Swift runtime cannot be built against the 10.9 SDK, which has no libc++ headers at all (only libstdc++ 4.2.1) while Swift 6.4 requires C++17, and which lacks declarations of post-10.9 APIs the runtime calls behind availability checks. Its build uses a modern SDK, pinned: MacOSX11.3.sdk, shipyard's arm64 pin (`fetch_sdk.sh --arch arm64`), the same in CI and on 10.9, so a runtime built on 10.9 is byte-identical to CI's. These two record sdk 11.3 (the Darwin, ObjectiveC and Dispatch overlays beside them compile against the 10.9 SDK, record sdk 10.9, and take no exemption); their libc++ is libcxx22's, not the SDK's ("One C++ runtime", above). minos stays 10.9, and the real-10.9 gate is its acceptance. Revisit if the gate gains per-product pins.
- sdk-pin:*/swift-runtime/lib/swift/libswiftSwiftOnoneSupport.dylib: the same stdlib build and the same reason as libswiftCore.dylib's, above.
- sdk-pin:*/swift-runtime/lib/swift/libswift_Concurrency.dylib: the same stdlib build and the same reason as libswiftCore.dylib's, above: Concurrency's runtime is C++17 as Core's is, and records sdk 11.3 and minos 10.9 (runtime patch 0012 lowers the 10.15 its build forced).
- sdk-pin:*/swift-runtime/lib/swift/libswiftCompatibilitySpan.dylib: a link to libswiftCore.dylib in the same directory (scripts/stage-runtime.sh; "The compiler's runtime table", above), so it is libswiftCore's bytes, and the compat guard, given the runtime's lib/swift/*.dylib, follows it and reads Core's sdk 11.3: libswiftCore.dylib's reason, above, verbatim. The toolchains ship no such link (a program's link reaches the name through Core's $ld$previous, not a file).
- sdk-pin:*/swift-toolchain/lib/swift/macosx/libswiftCore.dylib: the toolchain's stdlib dylibs are the runtime's own bytes but for the one rpath that reaches libcxx22 ("One C++ runtime", above), staged from the one stdlib build (scripts/stage-toolchain.sh), so the runtime's reason above applies verbatim. The compiler, lld and clang beside them record the pinned 10.9 SDK and take no exemption.
- sdk-pin:*/swift-toolchain/lib/swift/macosx/libswiftSwiftOnoneSupport.dylib: the same stdlib build and the same reason as libswiftCore.dylib's, above.
- sdk-pin:*/swift-toolchain/lib/swift/macosx/libswift_Concurrency.dylib: the runtime's own bytes too but for that rpath, from the same stdlib build, and the same reason as libswiftCore.dylib's, above; the toolchain ships it so a program's link finds it, as it ships Core's.
- sdk-pin:*/swift-toolchain-cross/lib/swift/macosx/libswiftCore.dylib: the cross toolchain's stdlib dylibs are the runtime's own bytes too but for that rpath: CI's build-cross job builds the one stdlib, with that cross toolchain, and stages it into all three pkgs, and collect refuses a release whose two toolchains' stdlib and builtins trees differ in a byte, so the runtime's reason above applies verbatim. The compiler, lld and clang beside them are arm64 and record the family's arm64 pin (minOS 11.0, SDK 11.3) and take no exemption.
- sdk-pin:*/swift-toolchain-cross/lib/swift/macosx/libswiftSwiftOnoneSupport.dylib: the same stdlib build and the same reason as libswiftCore.dylib's, above.
- sdk-pin:*/swift-toolchain-cross/lib/swift/macosx/libswift_Concurrency.dylib: the runtime's own bytes too, staged from the one stdlib build into all three pkgs and compared byte for byte by collect, as libswiftCore.dylib's are; the same reason as its, above.
- floor:swift-toolchain-cross-*.pkg: the cross toolchain runs on an Apple-silicon Mac with macOS 11 or later and only targets 10.9, so its archive's install floor is 11.0 (arm64), not 10.9.5; clang22-cross and rust-cross declare the same.
- unpinned:.github/actions/vm-test/action.yml: bundle_mode compile (release.yml's vm-test) installs the newest published release's runtime and native toolchain pkgs (`gh release view`, then SHA256SUMS-verified), and this run's over them, because that is the upgrade a user makes: from whatever they have, which is the latest release. A pin would test an upgrade from a version nobody upgrades from once the next one ships. Reconsider if the family keeps more than one supported line at once, when each line's latest is the one to upgrade from. Longboat, which mavericks-clang-22's pkg needs (the gate's FileCheck and the native smoke), comes the same way (`gh release view`, then SHA256SUMS-verified), because clang22's pkg sends a user to Longboat's latest release.
- on-target:cancellation-gmalloc: vm-test and vm-test-prebuilt run upstream's cancellation_handler_concurrent (-O and -Onone) 20 times each but not under Guard Malloc. In the 2-vCPU guest that run outlasts its 180 s limit or takes the guest's ssh down ("Every Swift bump merges on green", above). On real 10.9 (12 CPUs) it passes in 18 s and 63 s. Exit: drop the skip when the guest gets more vCPUs or gets faster, or if a Guard Malloc bug turns up in task cancellation.
- macos-runner:release.yml:build-cross: builds the cross toolchain, which runs on an Apple-silicon Mac, natively on this arm64 runner (its smoke runs there too), and the stdlib and runtime every pkg ships with it; release.yml's linux-runtime job builds the same runtime on Linux, and its equivalence job compares the two; exit: LLVM and the Swift compiler cross-build as darwin binaries on Linux.
- macos-runner:release.yml:build: builds the native toolchain, a 10.9 x86_64 program, with build-cross's cross toolchain, which runs only on macOS; exit: LLVM and the Swift compiler cross-build as darwin binaries on Linux.
- macos-runner:release.yml:collect: checks that the two toolchain pkgs carry one stdlib, signs the three pkgs, renders their appcasts and runs artifact conformance over them; the toolchain pkgs are pkgbuild's and their updaters Apple's clang's (package-toolchain.sh and build's and build-cross's toolchain updater steps), so the conformance that reads them runs on the macOS that made them; exit: the toolchain updaters build with clang22 and the toolchain pkgs through build_component_pkg.sh.
- version:upstream-swift-*.pkg: mirrored verbatim from swift.org, so its version is upstream's own
  (`6.4.20260913101` for 6.4.0). Rewriting it would break the correspondence with download.swift.org
  that the mirror exists to keep checkable.
- floor:upstream-swift-*.pkg: upstream ships a 10.11 floor. We do not restamp a mirrored package.
- identifier:upstream-swift-*.pkg: `org.swift.*` is upstream's identifier; claiming
  `dev.mavergreen.*` for bytes we did not build would be a lie.
- install-path:Library/Developer/Toolchains/swift-*.xctoolchain/*: upstream's pkg, verbatim, installs where Xcode finds toolchains.
- manifest:upstream-swift-*.pkg: mirrored verbatim from swift.org; it is a build input
  build.sh expands, never installed by the family, so there is no product tree for a manifest to describe.
- bundle-id:org.swift.*: upstream's own bundles, verbatim in upstream's pkg (sourcekitd, sourcekitdInProc, PlaygroundLogger).
- bundle-id:com.apple.dt.*: PlaygroundSupport and XCPlayground frameworks, verbatim in upstream's pkg under Apple's ids.
- bundle-id:com.apple.LLDB.framework: LLDB.framework, verbatim in upstream's pkg under Apple's id.
- bundle-id:swift-build.*: SwiftPM's SwiftBuild_*.bundle resource bundles, verbatim in upstream's pkg (6.4 renamed their ids from `SwiftBuild.*`).
- bundle-id:swiftpm.*: SwiftPM's own SwiftPM_*.bundle resource bundles (SBOMModel), verbatim in upstream's pkg.
- bundle-id:swift-crypto.*: SwiftPM's swift-crypto_*.bundle resource bundles, verbatim in upstream's pkg.
- sdk-pin:Library/Developer/Toolchains/swift-*.xctoolchain/*: swift.org's own installer, mirrored verbatim and never recompiled or re-signed by us, so its binaries record whatever SDK and floor swift.org built them against (the same scope as the install-path and bundle-id deviations above)
- workaround:tests/cmake/iterm2/patches/0001-*: the iTerm2 fixture patches BetterFontPicker's and SearchableComboListView's `override func willOpenMenu(_:with:)` into an `@objc(willOpenMenu:withEvent:)` method, because Recaulk's SDK view declares no `-[NSView willOpenMenu:withEvent:]` (10.11) for it to override; exit: Recaulk's swift-appkit declares `-[NSView willOpenMenu:withEvent:]` with 10.11 availability, as it declares NSViewController's `viewWillAppear` with 10.10's, and the patch is deleted.
- workaround:tests/cmake/iterm2/patches/0006-*: the iTerm2 fixture marks BetterFontPicker's and SearchableComboListView's `viewDidLayout` overrides available from 10.10, because Recaulk's SDK view declares NSViewController's `-viewDidLayout` with 10.10 availability and Swift refuses their unguarded `super.viewDidLayout()` (Objective-C's super call compiles; the `viewWillAppear` overrides, which call no super, need nothing); exit: Recaulk's swift-appkit declares `-viewDidLayout` so that Swift's super call compiles at a 10.9 deployment target (librecaulk-objc.a's AppKit root giving NSViewController an empty `-viewDidLayout` on 10.9), and the patch is deleted.
- workaround:tests/cmake/iterm2/patches/0007-*: the iTerm2 fixture patches `textField.lineBreakMode = .byTruncatingTail` into the cell's `setLineBreakMode`, because Recaulk's SDK view declares no `-[NSControl lineBreakMode]` (10.10); exit: Recaulk's swift-appkit declares NSControl's `lineBreakMode` with 10.10 availability and librecaulk-objc.a's AppKit root provides it on 10.9 through the control's cell, as both already do for NSControl's `usesSingleLineMode`, and the patch is deleted.
- workaround:tests/cmake/iterm2/AppKit-NSVisualEffectView.tbd: the iTerm2 fixture links SearchableComboListView, whose `SearchableComboVibrantVisualEffectView` subclasses `NSVisualEffectView` (10.10), against its own AppKit link stub exporting that class, because Recaulk's SDK view declares the class but the 10.9 SDK's AppKit exports nothing for a subclass to link to; the stub makes the reference a weak import from AppKit, and the fixture's build checks AppKit's load command stays LC_LOAD_DYLIB; exit: a Recaulk link stub for NSVisualEffectView, beside its declaration, and the fixture's stub is deleted.
- unlinked:patches/*: our own patch, described in NOTICE
