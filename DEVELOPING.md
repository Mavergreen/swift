# Developing Swift for Mavericks

How this repo builds what it ships, and how to build it yourself: on OS X 10.9, where the runtime and
the toolchain both build natively, and on an Apple-silicon Mac. [README.md](README.md) is for people who
install the packages.

## How a release is built

One pin (`pins.env`), three packages: the runtime, the toolchain that runs on 10.9, and the cross
toolchain that runs on an Apple-silicon Mac. CI (`.github/workflows/release.yml`) builds them in two
jobs, one after the other:

1. `build-cross`: the swift.org compiler of the pinned release compiles the cross toolchain's Swift half.
   That is CI's one seed. The cross toolchain then builds the standard library and the runtime, once,
   for all three packages.
2. `build`: the same run's cross toolchain compiles the 10.9 toolchain's Swift half. Its C++ half is
   compiled by mavericks-clang-22. Its standard library and builtins are the cross package's own bytes.

A run that publishes builds both jobs cold. Only a run that does not publish, whatever started it,
compiles through ccache (INGREDIENTS.md says when a run publishes).

CI never builds with an earlier Mavergreen release. On OS X 10.9, `self-host.sh` rebuilds the 10.9
toolchain with the previous release, the only Swift compiler that runs there. The two chains share no
seed, so a 10.9 rebuild that is the release's bytes shows that neither seed changed what it built.

Two builds of one source agree only when nothing of the machine that built them reaches the output.
Each of these pins removes one such difference:

- the same mavericks-clang-22 release on both hosts: its cross package in CI, its native package on
  10.9;
- its `llvm-libtool-darwin`, `llvm-ar`, `llvm-ranlib` and `llvm-lipo` make every archive the toolchains
  and the standard library link. Apple's tools differ between 10.9 and a modern Mac, and an archive's
  symbol table orders what lld writes;
- the sources as GitHub's tarballs of the pinned commits (`pins.env`'s `*_SHA`), verified by the
  SHA-256s beside them, extracted afresh on every build and patched with the OS's `patch` (10.9's GNU
  patch 2.5.8 and a modern Mac's BSD patch 2.0 write the same bytes);
- LLVM's, clang's and lld's version stamp, forced to the pinned llvm-project commit and its repository
  (`clang --version` names them), where git used to read them from a checkout;
- the 10.9 SDK in its original stub form (`lib.sh`'s `sdk109_stubs`). shipyard's `fetch_sdk.sh` converts
  the stubs to `.tbd` on a modern Mac but not on 10.9, and lld orders the two forms' symbols differently;
- the pinned MacOSX11.3.sdk for the compiler's Swift half and for the standard library;
- clang's host linker version, `HOST_LINK_VERSION=241.9` (10.9's ld64), and its default linker, the
  `ld64.lld` beside it;
- the build root, mapped to `/mavergreen-build` in every compile.

## Developing on OS X 10.9

The runtime and the toolchain build on a 10.9 Mac from this checkout, and the results are byte-identical
to what CI builds from the same commit. The build scripts run the same recipe on both hosts and pick
their inputs by host: shipyard's `mavericks_mode.sh` says `mavericks` on OS X 10.9 and `modern` on any
other host, and `MAVERICKS_MODE` overrides it with one of those two words.

Once, install:

- the toolchain package of the newest release of the Swift version in `pins.env` (`SWIFT_VERSION`). For
  6.4.0 that is the newest `6.4.0-mavericks.N`. `build.sh` prints the release it builds with, and refuses
  one of another Swift version. The same release's runtime package runs the programs its `swiftc`
  builds; the gate below needs none;
- mavericks-clang-22's native package, the release `pins.env`'s `CLANG22_VERSION` names (it compiles LLVM,
  clang, lld and compiler-rt's builtins; `self-host.sh` refuses any other release's receipt), and libcxx22
  from the same release, the family's shared libc++, which the runtime links (`fetch-libcxx22.sh` fetches it
  for the build when it is not installed; installing the runtime needs it installed);
- the shipyard package (`shipyard-cmake`);
- the ninja package (`Mavergreen/ninja`), which every CMake configure here generates for;
- the Python package (`Mavergreen/python-315`), whose `python3` runs gyb, line-directive and LLVM's CMake.

Nothing else: no pkgsrc, no git, no pkg-config or libxml2, and none of Xcode's Command Line Tools. A
build directory configured with other tools caches their paths, so after switching to these, start it
fresh or point its `CMakeCache.txt` at them. The build fetches its sources with 10.9's
own `curl`, unpacks them with its `tar`, patches them with its `patch`, and reads the Mach-O files it
checks with mavericks-clang-22's `llvm-otool`, `llvm-nm`, `llvm-lipo` and `llvm-strings`. CMake picks
gyb's python, and `build.sh` names it; 3.15 and 3.13 on 10.9, 3.14 in CI and 3.9 on a modern Mac have
built the same runtime.

No git is needed for the checkout either. 10.9's `curl` and `tar` unpack any commit, branch or tag:

```sh
curl -fsSL https://github.com/Mavergreen/swift/archive/refs/heads/main.tar.gz | tar xzf -   # into swift-main/
```

Run everything in a Terminal window (a login shell, so `/usr/local/mavergreen/bin` is on `PATH`), from
the checkout, with the build root on local disk:

```sh
export MAVERICKS_BUILD_ROOT="$HOME/mm-build"   # not /tmp (a reboot wipes it), not the checkout; no spaces
export SHIPYARD_SCRIPTS=/usr/local/mavergreen/shipyard/share/cmake/MavericksShipyard/scripts
```

`SHIPYARD_SCRIPTS` names the shipyard package's scripts, as CI names them. Without it each script asks
CMake where shipyard is, with a probe that names no SDK, and CMake then asks `xcrun` for one: 10.9 has no
`xcrun` to ask without the Command Line Tools.

### The runtime

```sh
./build-llvm.sh     # LLVM build support and lld, with clang-22: about 31 min the first time
./build.sh          # the runtime, with the installed toolchain: about 5 min
S="$MAVERICKS_BUILD_ROOT/swift"; R="$S/gate-runtime/usr/local/mavergreen/swift-runtime"
rm -rf "$S/gate-runtime"; mkdir -p "${R%/*}"; cp -R "$S/payload/runtime/usr/local/mavergreen/swift-runtime" "$R"
ln -s /usr/local/mavergreen/libcxx22 "${R%/*}/libcxx22"
SWIFTC=/usr/local/mavergreen/bin/swiftc SWIFT_RUNTIME_PREFIX="$R" SELFTEST_SUPPORT="$S/payload/selftest-support" \
  DIST="$S/dist" sh make-selftest.sh
( cd "$S/dist" && tar -xzf swift-runtime-selftest.tar.gz && SWIFT_RUNTIME_PREFIX="$R" sh swift-runtime-selftest/run-selftest.sh --gate )
```

The runtime finds libcxx22's libc++ through an rpath relative to its own directory (INGREDIENTS.md "One C++
runtime"), at `../libcxx22` beside its prefix, so the gate runs a copy beside a link to the installed
libcxx22, never the payload itself, which `package.sh` packages whole.

`make-selftest.sh` there compiles every `tests/*.swift` with the installed toolchain, so that toolchain
must have compiler patch 0003 (INGREDIENTS.md): an earlier release refuses `typed_throws_test.swift`,
`parameter_packs_test.swift` and `stdlib_availability_test.swift`. Before such a release is installed, name `self-host.sh`'s stage-2
toolchain as `SWIFTC` instead (it prints the command).

From nothing to a gated runtime takes about 35 minutes on a 6-core Mac Pro. `build-llvm.sh` is the long
one-time step; each later runtime build takes about 5 minutes. The first runs also fetch the two SDKs and
GitHub's tarballs of llvm-project (250 MB) and swift (39 MB) into `~/Library/Caches/mavericks-sources`
(`MAVERICKS_SOURCE_CACHE`), about 40 seconds on the Mac Pro's connection.

`build.sh` extracts its swift source afresh from the cached tarball and applies `patches/runtime/` on
every run, so a change to the runtime is a patch there. A new patch also needs its number in `build.sh`'s `RUNTIME_PATCHES` and
a marker grep after the list (`build.sh` refuses a patch file the list lacks). After adding one, rerun
`./build.sh` and the last three commands.

A reused build root keeps CMake's cached probe results across a rebuild. `build.sh` starts
`$MAVERICKS_BUILD_ROOT/swift/work/stdlib-build` afresh by itself when the host compiler, its clang, the
`clang.cfg` beside it or the builtins archive changed (a toolchain update, say). After changing any other
compiler or linker setting, remove that directory first, so `build.sh` reconfigures from scratch. The
self-test binaries load the runtime just built, not the installed one (`DYLD_PRINT_LIBRARIES=1` shows
it). `--gate` runs each 500 times, then 10 more under Guard Malloc, and checks upstream tests' output with clang22's
FileCheck (default `/usr/local/mavergreen/clang22/bin/FileCheck`, overridable with `SELFTEST_FILECHECK`). `SELFTEST_SUPPORT` adds the upstream
tests `tests/upstream/*.list` includes, which `build.sh` stages with the test-support libraries they load
from the bundle's `lib/`. Of `objectivec.list`, three are included, and only one imports ObjectiveC, for
`autoreleasepool` alone (Bridgeable.swift tests the standard library's `_ObjectiveCBridgeable`; the third is Unicode; the excluded tests say why), so
none exercises the overlay and its acceptance is `tests/objc_overlay_test.swift` beside
our other ObjC tests. A test `concurrency.list` includes is built once per `%target-run-simple-*` line
(`upstream/bin/concurrency-<name>-v2` is the second); `--gate` runs each `SELFTEST_UPSTREAM_RUNS` times, then once
under Guard Malloc (none for a test `SELFTEST_NO_GMALLOC` lists; vm-test and vm-test-prebuilt list one pair, INGREDIENTS.md's `on-target:cancellation-gmalloc`), each run within `SELFTEST_UPSTREAM_TIMEOUT` (180 s; ours, `SELFTEST_TIMEOUT`, 60 s). `make-selftest.sh` skips a test whose first line is `// selftest: skip: <reason>`
(none today). The staged modules are binary: build the bundle with the toolchain that ran `build.sh`.

### The toolchain: self-hosting

```sh
./self-host.sh
```

`self-host.sh` rebuilds this checkout's toolchain three times over, and checks that the third build is
the second one, file for file:

- **Seed:** the installed toolchain, `/usr/local/mavergreen/swift-toolchain` (the previous release), or
  the toolchain `SWIFT_HOST_TOOLCHAIN` names.
- **Once:** `build-llvm.sh`, and compiler-rt's builtins (`build-builtins.sh`).
- **Stage 1:** LLVM, clang, lld, cmark and the compiler's C++ half (`build-toolchain.sh`), which do not
  depend on the seed. The compiler's Swift half is compiled by the seed. The new compiler then builds its
  own standard library and runtime (`build.sh`), and the stage's toolchain is staged with them.
- **Stages 2 and 3:** the same build dirs. Each stage reconfigures the compiler for its new host (the
  previous stage), recompiles only the Swift half, and builds and stages again. `build.sh` reuses the previous stdlib build
  when the compiler's bytes (and the other inputs it stamps) are unchanged, so at a fixed point stage 3's
  stdlib is mostly stage 2's.
- **The fixed point:** stage 2's and stage 3's toolchains are the same files (the compiler, clang, lld,
  the standard library, the builtins archive, the helpers' outputs). `self-host.sh` checks only that stage 2
  equals stage 3. Seeded by the same release, stage 1 is expected to equal them too, as it did in the T4 runs, but
  nothing checks it. Stage 3 is what makes the check independent of the seed.

The stages land in `$MAVERICKS_BUILD_ROOT/swift/self-host/s<N>/` (`toolchain/`, the package's payload,
and `runtime/`), each with a link to the installed libcxx22 beside its prefix, where its stdlib's rpath
looks. `self-host.sh` prints the gate's commands at the end: the self-test bundle built by
stage 2's `swiftc`, run against stage 2's runtime.

Budget on a 6-core Mac Pro (Xeon E5-1650 v2, 12 threads), from nothing:

| step | wall time |
|---|---|
| `build-llvm.sh` (first time) | about 31 min |
| builtins | under a minute |
| stage 1: LLVM, clang, lld and the compiler | about 106 min |
| each stage's standard library and runtime | 3 to 5 min |
| stages 2 and 3: the compiler's Swift half | about 6 min each |
| in all | about 2 h 40 min |

It needs about 8 GB under the build root, and 1 GB more for the two SDKs (fetched once into
`~/Library/Caches/mavericks-sdk`) and 300 MB for the source tarballs. A later run reuses LLVM, clang, lld and the compiler's C++ half,
so it should take much less; that is an estimate, not a measurement.

Since the seed must compile this checkout's compiler, a seed of an earlier Swift release (6.4 building
6.5) is untested until the next Swift bump.

### Verifying a release

To check, on your own 10.9 Mac, that the installed release is what its source builds, first install the
mavericks-clang-22 release that tag's `pins.env` names as `CLANG22_VERSION` (`self-host.sh` fails when the
installed one differs). A release before 6.4.0-mavericks.11 builds only with git and the Command Line Tools installed.

```sh
V="$(pkgutil --pkg-info dev.mavergreen.swift-toolchain | sed -n 's/^version: //p')"   # the installed release
curl -fsSL "https://github.com/Mavergreen/swift/archive/refs/tags/$V.tar.gz" | tar xzf - && cd "swift-$V"
./self-host.sh --compare /usr/local/mavergreen/swift-toolchain
```

`SAME: /usr/local/mavergreen/swift-toolchain is what this checkout builds` means that the release's
compiler, clang, lld, standard library, builtins archive and helper outputs are the bytes this Mac built
from the release's source. The same release's runtime package carries those same `libswiftCore.dylib` and
`libswiftSwiftOnoneSupport.dylib` (the toolchain's `lib/swift/macosx` holds them too), and `cmp` shows that
this Mac built them (install that release's runtime package first):

```sh
S="$MAVERICKS_BUILD_ROOT/swift/self-host/s2/runtime/usr/local/mavergreen/swift-runtime/lib/swift"
for f in libswiftCore.dylib libswiftSwiftOnoneSupport.dylib; do cmp "$S/$f" "/usr/local/mavergreen/swift-runtime/lib/swift/$f" && echo "same: $f"; done
```

## Building on an Apple-silicon Mac

The same scripts, in CI's order (`.github/workflows/release.yml`), with `MAVERICKS_BUILD_ROOT` on local
disk:

```sh
./build-llvm.sh && ./mirror-toolchain.sh && ./build-builtins.sh
./build.sh                                   # a first stdlib, with the swift.org compiler
./build-toolchain.sh --host arm64            # the cross toolchain
S="$MAVERICKS_BUILD_ROOT/swift"; X=usr/local/mavergreen/swift-toolchain-cross
STAGE_HOST=arm64 sh scripts/stage-toolchain.sh "$S/payload/toolchain-cross-seed"
V="$(. ./pins.env && echo "$SWIFT_VERSION")-local"    # the release a toolchain no pkg installed declares
SWIFT_HOST_TOOLCHAIN="$S/payload/toolchain-cross-seed/$X" SWIFT_HOST_TOOLCHAIN_VERSION="$V" ./build.sh   # the stdlib, with the cross toolchain
STAGE_HOST=arm64 sh scripts/stage-toolchain.sh "$S/payload/toolchain-cross"
SWIFT_HOST_TOOLCHAIN="$S/payload/toolchain-cross/$X" ./build-toolchain.sh                                            # the 10.9 toolchain
sh scripts/stage-toolchain.sh --stdlib "$S/payload/toolchain-cross/$X/lib/swift" \
  --builtins "$(ls "$S/payload/toolchain-cross/$X"/lib/clang/*/lib/darwin/libclang_rt.osx.a)" "$S/payload/toolchain"
```

`build.sh` holds a host toolchain to this checkout's Swift: `SWIFT_HOST_TOOLCHAIN_VERSION` declares the
release of a prefix with no `mavergreen.plist` (a stage, or a partial copy). The 10.9 toolchain cannot run on a modern Mac (its compiler loads
its own 10.9 runtime beside the OS's, and crashes), so it is tested on 10.9, and CI runs only a
translated smoke of it (`tests/toolchain-smoke-test.sh`).

## Building the runtime on Linux

An x86_64 Linux host (Ubuntu 24.04) builds the same runtime payload as a Mac's modern mode. It needs:

- `uuid-dev` and `pkg-config` (the Linux-hosted compiler finds libuuid through them), `cmake`, `ninja`,
  `python3`, `curl`, `patch` and `tar`;
- shipyard v1.0.822 or later, with `SHIPYARD_SCRIPTS` naming its `scripts` directory: its
  `fetch_clang22.sh` supplies mavericks-clang-22's Linux archive, at the release
  `components/clang22/version` pins (`fetch-clang22.sh` refuses an older shipyard).

```sh
./build-llvm.sh                       # LLVM build support and ld64.lld, with the swift.org Linux seed's clang
./build-builtins.sh                   # compiler-rt's builtins, with clang22's Linux archive
./build-toolchain.sh --host linux     # the Linux-hosted compiler, staged as a prefix with those builtins
P="${SWIFT_WORK:-$MAVERICKS_BUILD_ROOT/swift/work}/toolchain-linux"
V="$(. ./pins.env && echo "$SWIFT_VERSION")-local"    # the release a prefix with no mavergreen.plist declares
SWIFT_HOST_TOOLCHAIN="$P" SWIFT_HOST_TOOLCHAIN_VERSION="$V" ./build.sh
SWIFT_HOST_TOOLCHAIN="$P" SELFTEST_SUPPORT="$MAVERICKS_BUILD_ROOT/swift/payload/selftest-support" ./make-selftest.sh
```

`build-builtins.sh` comes before `build-toolchain.sh --host linux`, whose prefix carries its archive (without
it, the prefix is staged without builtins and says so). On Linux `build.sh` runs in modern mode alone and
refuses to run without `SWIFT_HOST_TOOLCHAIN`: the swift.org seed branch needs `pkgutil` and `ditto`. It
reads Mach-O with clang22's `llvm-otool`, `llvm-nm` and `llvm-strings`, and stages the payload in
`$MAVERICKS_BUILD_ROOT/swift/payload/runtime`, as on a Mac. The Linux-hosted compiler ships in no package.

`make-selftest.sh` builds the self-test bundle with that same prefix's compiler, so every test is built, the
ones that need compiler patch 0003 and upstream's concurrency tests included; the prefix's `dsymutil` links
the `-g` ones, and a prefix without one is refused (restage it with `build-toolchain.sh --host linux`).
Without `SWIFT_HOST_TOOLCHAIN` it refuses to run on Linux. Its `SWIFTC=` mode rewrites rpaths there with
clang22's `llvm-install-name-tool` (`CLANG22_PREFIX`) or `INSTALL_NAME_TOOL`. No Linux-built bundle has run on
10.9 yet. With the same inputs and paths, `-O` builds of async code once laid out their coroutine frames
differently by host, by the order the C++ library that built the compiler sorts in; llvm patch 0007 makes
every host's compiler lay them out alike (`tests/coro-frame-order-test.sh`), and a Linux-built bundle has
not been compared byte for byte with a Mac-built one since. `.github/actions/vm-test`'s
`bundle_mode: prebuilt` is for gating such a bundle against a runtime pkg, for iteration only; a release is
always gated by the bundle compiled in the guest (`compile`).

The runtime pkg builds on Linux as on a Mac. Its updater is built by `scripts/build-runtime-updater.sh`, which
release.yml's build-cross runs too, clang22's on either host; Linux has no `shipyard-cmake`, so `cmake` with
`-DMavericksShipyard_DIR` naming the shipyard checkout stands in. Then `REQUIRE_UPDATER=1 ./package.sh`.
shipyard's `build_component_pkg.sh` and `set_install_floor.sh` build the pkg, so the same payload, updater and
`SOURCE_DATE_EPOCH` give the same bytes on both hosts. A pkg installs each mode as staged, so `stage-runtime.sh`
stages under umask 022, and `package.sh` refuses a group- or world-writable entry.

### In CI

release.yml does all of this on every push, at the run's version, in jobs on Linux runners only, off the release's
path: `linux-runtime` builds the pkg and the bundle, `vm-test-prebuilt` gates them on 10.9, and `equivalence`
compares that runtime pkg with build-cross's (`scripts/equivalence-warnings.sh`: warnings, never a failure).
publish waits for none of them. The Linux-hosted compiler is cached under a key `scripts/compiler-cache-inputs.sh`
computes from every file its build reads (`COMPILER_BUILD`, in release.yml's `env`, names the scripts), so only a
change to one of them rebuilds it: cold, in three `linux-compiler-*` jobs
(`build-toolchain.sh --stop-after llvm` ends the second), because the whole build is longer than one job may run.

## Building the Darwin toolchains on Linux

Run the Linux runtime build above first in the same build root. Keep the ELF LLVM build tools and
the completed `swift-linux/bin` in its work directory. The Darwin builds use those executables for
TableGen and Swift build helpers. They produce Mach-O compilers for arm64 macOS 11.0 and x86_64 OS X
10.9. The x86_64 frontend links against the standard library from that same runtime build.

Use the pinned Shipyard SDKs (11.3 and 10.9), the clang22 Linux archive, `gpg` for the Linux seed
signature, and `bsdtar` (Ubuntu's `libarchive-tools`) for the Swift.org macOS installer. Linux verifies
the installer against `DARWIN_SEED_PKG_SHA256` and extracts its Swift and Clang resources. The pin is
the digest of an installer verified with `pkgutil` on macOS. To update it, verify the new installer
using `mirror-toolchain.sh` on macOS before recording its digest.

```sh
./build-toolchain.sh --host arm64
./build-toolchain.sh --host x86_64
S="$MAVERICKS_BUILD_ROOT/swift"
STAGE_HOST=arm64 sh scripts/stage-toolchain.sh "$S/payload/toolchain-cross"
STAGE_HOST=x86_64 sh scripts/stage-toolchain.sh "$S/payload/toolchain"
(
  . ./lib.sh
  native=$(toolchain_digest "$S/payload/toolchain/usr/local/mavergreen/swift-toolchain") || exit 1
  cross=$(toolchain_digest "$S/payload/toolchain-cross/usr/local/mavergreen/swift-toolchain-cross") || exit 1
  toolchain_digests_agree "$native" "$cross"
)
```

Use `--stop-after llvm` to separate LLVM, Clang, LLD and dsymutil from the frontend builds. Run the
staged arm64 smoke on an Apple-silicon Mac. Run the installed-toolchain acceptance and upgrade
gates on OS X 10.9.5.

## A Swift bump

Renovate moves the Swift, llvm-project and swift-cmark pins together, in one pull request. It cannot
compute the SHA-256 of GitHub's tarball of each new commit; `.github/workflows/pins-bot.yml` does, on
the PR's branch, pushing as the pins-bot GitHub App so that `release.yml` runs on its commit
(INGREDIENTS.md says how). If that bot failed, do
by hand on the branch what it does, and push the `pins.env` this writes:

```sh
sh scripts/pin-source-tarballs.sh     # needs git: it checks each tarball is its commit's tree
```

Until the pins are right CI fails at the first fetch, naming the pin. `sh scripts/pin-source-tarballs.sh
--check` writes nothing and says which pin is stale.
