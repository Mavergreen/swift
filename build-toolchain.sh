#!/bin/sh
# platform: host-agnostic -- a modern arm64 Mac (modern: xcrun, dyld_info) or OS X 10.9 (mavericks: clang22's llvm-otool), per MAVERICKS_MODE; and Linux for --host linux alone
# build-toolchain.sh [--host x86_64|arm64|linux] [--stop-after llvm] — build a Swift toolchain: a Swift compiler, lld and clang that
# target OS X 10.9 (x86_64) by default.
#   --host x86_64 (the default): the NATIVE toolchain, which RUNS on OS X 10.9 (x86_64). One recipe, two
#     modes (MAVERICKS_MODE, else shipyard's mavericks_mode.sh), the same bytes from both:
#       modern (CI, a modern arm64 Mac): mavericks-clang-22's CROSS clang compiles the C++ half, and
#         build-llvm.sh's arm64 TableGen and the native-helpers/ project run what the build cannot;
#       mavericks (OS X 10.9, self-host.sh): its NATIVE clang, nothing cross-compiled: the build makes and
#         runs its own TableGen and helpers.
#     Both: the compiler's Swift half is compiled by the toolchain SWIFT_HOST_TOOLCHAIN names (in CI the
#     same run's cross toolchain, never an earlier release; on 10.9 the installed previous release, the
#     default there, or self-host.sh's previous stage) against the pinned MacOSX11.3.sdk; everything links
#     against the pinned 10.9 SDK in its original stub form (lib.sh's sdk109_stubs); clang22's
#     llvm-libtool-darwin, llvm-ar and llvm-ranlib make every archive, and its llvm-lipo, llvm-otool,
#     llvm-nm and llvm-strings read the results for the checks (OS X 10.9 has no other without the
#     Command Line Tools); the build root is prefix-mapped.
#     The design and the evidence: docs/superpowers/specs/2026-09-25-t4-self-hosting-design.md and
#     docs/superpowers/spikes/2026-10-03-t4-self-hosting-FINDINGS.md (and, for the cross build's stages,
#     docs/superpowers/specs/2026-09-24-t1b-native-toolchain-design.md).
#   --host arm64: the CROSS toolchain, which RUNS on an Apple-silicon Mac (arm64, macOS 11.0 or later),
#     built by Apple's clang against the pinned MacOSX11.3.sdk, with nothing cross-compiled; its Swift half
#     is compiled by the swift.org compiler (build.sh's), the one seed CI starts from. Modern mode only.
#     The evidence: docs/superpowers/spikes/2026-09-27-t3-arm64-toolchain-FINDINGS.md.
#   --host linux: the compiler that builds the runtime on a Linux host (x86_64), which ships in no pkg. On
#     Linux it is the only host, and it builds nowhere else. swift.org's Linux toolchain (fetch-linux-seed.sh,
#     SHA-256- and signature-verified) is its seed: that toolchain's clang and clang++ compile the C++ half, and
#     its swiftc the Swift half (HOSTTOOLS); compiler patches as arm64's plus 0006; no Dispatch; pkg-config finds
#     libuuid (the host needs uuid-dev and pkg-config); the seed's lld links swift-frontend, with --gc-sections.
#     Its result is staged as a toolchain prefix, $SWIFT_WORK/toolchain-linux, laid out where build.sh reads the
#     cross toolchain's in CI, so build.sh takes it as SWIFT_HOST_TOOLCHAIN: bin/swift-frontend (bin/swiftc a
#     link to it), clang with clang.cfg and clang++.cfg, ld64.lld, dsymutil (swiftc -g's), lib/swift with the seed's libswiftCore.so in
#     lib/swift/linux (the frontend's RUNPATH), clang's headers and build-builtins.sh's archive.
# All three hosts' clang default to the lld beside them, with one pinned host linker version
# (HOST_LINK_VERSION below). They share every source, pin and patch but compiler patches 0002 (x86_64's
# alone) and 0006 (linux's alone; lib.sh's compiler_patches), and each has its own build dirs and compiler
# checkout (lib.sh's toolchain_host_select, and for linux the case arm below). The sources are GitHub's tarballs of the pinned commits, verified by pins.env's
# SHA-256s and patched with the OS's patch; no git runs, and LLVM's, clang's and lld's version stamps are
# forced to LLVM_SHA and its repository (Swift's own, which reaches no shipped byte, is off). Run after build-llvm.sh (and, for arm64, mirror-toolchain.sh and build.sh;
# for linux, build-builtins.sh, whose archive the prefix carries).
# --stop-after llvm stops once step 1's LLVM, clang, lld and dsymutil are built; run again without it, over the same
# build root, to build the rest. On Linux, the Darwin frontends need the completed --host linux build. The x86_64 build also needs build.sh's stdlib.
# STAGE_HOST=<host> scripts/stage-toolchain.sh lays the results out as that toolchain's pkg payload.
# MAVERICKS_USE_CCACHE=1 compiles through ccache (CI sets it). Env: MAVERICKS_BUILD_ROOT, SWIFT_WORK, JOBS,
# MAVERICKS_USE_CCACHE, MAVERICKS_MODE, SWIFT_HOST_TOOLCHAIN, SWIFT_INSTALLED_TOOLCHAIN (mavericks mode's default
# host toolchain, /usr/local/mavergreen/swift-toolchain unless set), CLANG22_PREFIX, MAVERICKS_SDK_CACHE,
# MAVERICKS_SOURCE_CACHE.
set -eu
HOST=x86_64; STOP_AFTER=""; HOST_NAMED=0
USAGE="usage: build-toolchain.sh [--host x86_64|arm64|linux] [--stop-after llvm]"
while [ $# -gt 0 ]; do
  case "$1" in
    --host) [ $# -ge 2 ] || { echo "$USAGE" >&2; exit 2; }
            HOST="$2"; HOST_NAMED=1; shift 2 ;;
    --stop-after) [ "${2:-}" = llvm ] || { echo "$USAGE" >&2; exit 2; }
            STOP_AFTER="$2"; shift 2 ;;
    *) echo "$USAGE" >&2; exit 2 ;;
  esac
done
BUILDER="$(uname -s)"
case "$BUILDER:$HOST_NAMED:$HOST" in
  Linux:1:linux|Linux:1:arm64|Linux:1:x86_64) ;;
  Linux:*) echo "FAIL: on Linux, name the compiler host with --host x86_64, --host arm64, or --host linux" >&2; exit 2 ;;
  *:*:linux) echo "FAIL: --host linux builds on Linux" >&2; exit 2 ;;
esac
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/pins.env"
. "$HERE/lib.sh"    # -> $SWIFT_BUILD, check_release_pin, toolchain_host_select, compiler_patches, the T4 helpers
# The linux host's compiler ships in no pkg, so it has build dirs and a checkout and no product or payload.
case "$HOST" in
  linux) TH_LLVM=llvm-linux; TH_CMARK=cmark-linux; TH_SWIFT=swift-linux; TH_CHECKOUT=swift-compiler-linux ;;
  *) toolchain_host_select "$HOST" || exit 2 ;;
esac
. "$HERE/msc.sh"    # -> $SHIPYARD (fetch_pinned_source.sh, fetch_sdk.sh, mavericks_mode.sh)
MODE="${MAVERICKS_MODE:-$(sh "$SHIPYARD/mavericks_mode.sh")}"
case "$MODE:$HOST" in
  modern:x86_64|modern:arm64|mavericks:x86_64|modern:linux) ;;
  mavericks:arm64) echo "FAIL: --host arm64 builds the cross toolchain on an Apple-silicon Mac, not on OS X 10.9" >&2; exit 2 ;;
  mavericks:linux) echo "FAIL: --host linux builds on Linux, not on OS X 10.9" >&2; exit 2 ;;
  *) echo "FAIL: mode '$MODE' is neither mavericks nor modern" >&2; exit 2 ;;
esac
# clang's Darwin driver picks some of the flags it passes a linker by that linker's version, which it
# reads, at configure time, from CMAKE_LINKER's -v (clang/CMakeLists.txt) unless CMAKE_LINKER is an lld:
# the runner's Xcode ld gave 1267, so the shipped clang passed -no_deduplicate, which 10.9's ld refuses.
# Every build now names the same value: 241.9, OS X 10.9's own ld64, the linker of the platform
# these toolchains build for. Their clang defaults to lld (CLANG_DEFAULT_LINKER), for which the version
# changes nothing, and `-fuse-ld=ld` on 10.9 gets the flags that ld understands. (lib.sh's HOST_LINK_VERSION.)
W="${SWIFT_WORK:-$SWIFT_BUILD/work}"; mkdir -p "$W"; cd "$W"
case "$BUILDER" in
  Linux) JOBS="${JOBS:-$(nproc)}" ;;
  *) JOBS="${JOBS:-$(sysctl -n hw.ncpu)}" ;;
esac
LAUNCHER=""
if [ "${MAVERICKS_USE_CCACHE:-0}" = 1 ] && command -v ccache >/dev/null 2>&1; then
  LAUNCHER="-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache"
fi
NATIVE="$W/llvm-build"; TC="$W/toolchain/usr"
# What the host must already hold (earlier stages' work, the host swiftc) is checked first, before anything
# is fetched or configured.
# platform: llvm patch 0007 is every host's compiler's: without it a coroutine frame's layout is the host C++ library's.
{ grep -q "swiftlang's fork refuses every Apple-platform input" llvm-project/lld/MachO/InputFiles.cpp \
  && grep -qF 'llvm::stable_sort(FrameData.Allocas' llvm-project/llvm/lib/Transforms/Coroutines/CoroFrame.cpp; } \
  || { echo "FAIL: llvm-project lacks patches/llvm -- run ./build-llvm.sh"; exit 1; }
# Each build dir below is kept only while the source trees it compiles are the ones it was built from
# (lib.sh's source_stamp and reuse_build_dir), with the same patches: a tarball's files carry its commit's
# date, so ninja, given an older commit's tree, or a file a patch no longer touches, would keep the objects
# built before. llvm-project is build-llvm.sh's.
LLVM_SRC="$(source_stamp llvm-project)" || { echo "FAIL: llvm-project is no source tree build-llvm.sh extracted -- run ./build-llvm.sh"; exit 1; }
if [ "$MODE" = modern ]; then
  [ -x "$NATIVE/bin/llvm-tblgen" ] || { echo "FAIL: no native TableGen -- run ./build-llvm.sh"; exit 1; }
  [ -f "$NATIVE/lib/libLLVMBitstreamReader.a" ] || { echo "FAIL: no native LLVMBitstreamReader -- run ./build-llvm.sh"; exit 1; }
fi
case "$HOST" in
x86_64)
  # The Swift half's host compiler: the wrapper by its real path, so HOSTTOOLS finds the host stdlib at
  # <bin>/../lib/swift/macosx, and CMake's test link gets the wrapper's SDK and linker.
  # Natively it defaults to the installed release (SWIFT_INSTALLED_TOOLCHAIN, which tests point elsewhere).
  if [ "$BUILDER" != Linux ]; then
    HTC="${SWIFT_HOST_TOOLCHAIN:-}"
    if [ -z "$HTC" ]; then
      [ "$MODE" = mavericks ] || { echo "FAIL: name the toolchain that compiles the Swift half with SWIFT_HOST_TOOLCHAIN (in CI, the same run's cross toolchain)"; exit 1; }
      HTC="${SWIFT_INSTALLED_TOOLCHAIN:-/usr/local/mavergreen/swift-toolchain}"
    fi
    [ -x "$HTC/bin/swiftc" ] || { echo "FAIL: no $HTC/bin/swiftc -- name the Swift toolchain that compiles the Swift half with SWIFT_HOST_TOOLCHAIN"; exit 1; }
    HOST_STAMP="$(host_swiftc_stamp "$HTC")" || { echo "FAIL: cannot stamp the host toolchain at $HTC"; exit 1; }
  elif [ "$STOP_AFTER" != llvm ]; then
    LINK_STDLIB="$W/stdlib-build/lib/swift/macosx/$ARCH"
    for lib in libswiftCore.dylib libswiftDarwin.dylib; do
      [ -f "$LINK_STDLIB/$lib" ] || { echo "FAIL: missing $LINK_STDLIB/$lib -- run ./build.sh" >&2; exit 1; }
    done
  fi
  ;;
arm64)
  if [ "$BUILDER" = Linux ]; then
    X="$(clang22_prefix cross "$HERE")/bin" || { echo "FAIL: no usable Linux mavericks-clang-22"; exit 1; }
  else
    [ -x "$TC/bin/swiftc" ] || { echo "FAIL: no host swiftc -- run ./build.sh"; exit 1; }
  fi
  ;;
linux)
  # platform: Linux's lib/Basic finds libuuid through pkg-config (FindUUID.cmake's pkg_check_modules).
  command -v pkg-config >/dev/null 2>&1 && pkg-config --exists uuid \
    || { echo "FAIL: the compiler's build needs pkg-config and libuuid's headers on Linux -- install pkg-config and uuid-dev"; exit 1; }
  SEED="$(sh "$HERE/fetch-linux-seed.sh" "$W/linux-seed")" || { echo "FAIL: could not fetch the swift.org Linux seed"; exit 1; }
  for t in clang clang++ swiftc swift-frontend; do
    [ -x "$SEED/bin/$t" ] || { echo "FAIL: the Linux seed at $SEED has no bin/$t"; exit 1; }
  done
  [ -f "$SEED/lib/swift/linux/libswiftCore.so" ] || { echo "FAIL: the Linux seed at $SEED has no lib/swift/linux/libswiftCore.so"; exit 1; }
  # Every Linux build dir is compiled by the seed, from the same path whatever the seed: its pin joins each stamp.
  SEED_STAMP="linux-seed $LINUX_SEED_SHA256"
  ;;
esac
PATCHES="$(compiler_patches "$HOST" "$HERE/patches/compiler")" || { echo "FAIL: no compiler patches for $HOST"; exit 1; }
L="$W/$TH_LLVM"; S="$W/$TH_SWIFT"; CM="$W/$TH_CMARK"; SC="$TH_CHECKOUT"
case "$BUILDER:$HOST:$STOP_AFTER" in
  *:linux:*|Linux:x86_64:llvm) ;;
  *) SDK113="$(sh "$SHIPYARD/fetch_sdk.sh" --arch arm64)" || { echo "FAIL: could not fetch the pinned MacOSX11.3.sdk"; exit 1; } ;;
esac
if [ "$HOST" = x86_64 ]; then
  # clang22_prefix's argument names a clang22 product variant (cross or native), not the build mode.
  case "$MODE" in mavericks) _c22=native ;; *) _c22=cross ;; esac
  X="$(clang22_prefix "$_c22" "$HERE")/bin" || { echo "FAIL: no usable mavericks-clang-22 ($MODE)"; exit 1; }
  SDK109="$(sdk109_stubs)" || { echo "FAIL: could not fetch the pinned 10.9 SDK"; exit 1; }
  # platform: a configure over a CMakeCache.txt (stage 2's and stage 3's, of stage 1's llvm-x86) hands LLVM's
  #           config.guess no CC, so it tries cc, gcc, c89 and c99, on OS X 10.9 the Command Line Tools'
  #           stubs: natively it gets clang22's clang. (The cached LLVM_HOST_TRIPLE wins either way.)
  if [ "$MODE" = mavericks ]; then CC_FOR_BUILD="$X/clang"; export CC_FOR_BUILD; fi
  PM="$(prefix_map_flags c "$W")" || { echo "FAIL: no prefix maps for $W"; exit 1; }
  # The Swift half imports the 11.3 SDK's Darwin overlay, whose force-load symbol lives in libswiftDarwin,
  # which neither a Mavergreen toolchain's lib/swift/macosx nor the 10.9 SDK has. A dir holding ONLY the
  # 11.3 SDK's libswiftDarwin.tbd: the whole SDK usr/lib/swift would come first on the link line and
  # supply a macOS 11.3 libswiftCore.tbd without the entry points the Swift half calls (spike blocker 1).
  if [ "$BUILDER" != Linux ] || [ "$STOP_AFTER" != llvm ]; then
    DARWIN_LIB="$W/swiftdarwin-x86"
    rm -rf "$DARWIN_LIB" && mkdir -p "$DARWIN_LIB" && ln -s "$SDK113/usr/lib/swift/libswiftDarwin.tbd" "$DARWIN_LIB/libswiftDarwin.tbd"
  fi
fi

case "$BUILDER:$HOST" in
  Linux:arm64|Linux:x86_64)
    for tool in llvm-libtool-darwin llvm-install-name-tool llvm-strip; do
      [ -x "$X/$tool" ] || { echo "FAIL: no $X/$tool in the pinned clang22 release"; exit 1; }
    done
    ;;
esac

# CMake 3.28 asks sw_vers for Darwin platform capabilities even when CMAKE_SYSTEM_NAME
# is set explicitly. Give only CMake the deployment release so @rpath is enabled.
darwin_cmake() (
  target_release="$1"; shift
  if [ "$BUILDER" = Linux ]; then
    darwin_tools="$(mktemp -d "$W/.cmake-darwin.XXXXXX")" || exit 1
    trap 'rm -rf "$darwin_tools"' EXIT
    {
      printf '%s\n' '#!/bin/sh' '[ "$#" -eq 1 ] && [ "$1" = -productVersion ] || exit 2'
      printf 'printf "%%s\\n" %s\n' "$target_release"
    } > "$darwin_tools/sw_vers"
    chmod +x "$darwin_tools/sw_vers"
    PATH="$darwin_tools:$PATH"; export PATH
  fi
  shipyard_cmake "$@"
)

# The x86_64 host, in either mode: clang22, its archivers and indexer, the 10.9 SDK's stubs, the prefix
# maps, and the answers to CMake's Apple probes (lib.sh's apple_probe_answers: no xcrun, no Command Line Tools
# name, in either mode). LLVM archives with CMAKE_LIBTOOL on an Apple host (llvm's UseLibtool.cmake; it would take xcrun's
# libtool), other projects with CMAKE_AR and CMAKE_RANLIB: an archive's symbol table orders what lld
# writes, and Apple's tools differ between 10.9 and a modern Mac, so all three are clang22's.
x86_cmake() {
  if [ "$MODE" = modern ]; then
    set -- -DCMAKE_CROSSCOMPILING=ON -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR=x86_64 "$@"
  fi
  if [ "$BUILDER" = Linux ]; then
    set -- -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER -DCMAKE_NM="$X/llvm-nm" \
      -DCMAKE_INSTALL_NAME_TOOL="$X/llvm-install-name-tool" "$@"
  fi
  # clang22's Linux clang++ config selects portable-ld, which links its static libc++.
  darwin_cmake "$DEPLOYMENT" -G Ninja $LAUNCHER -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$X/clang" -DCMAKE_CXX_COMPILER="$X/clang++" \
    -DCMAKE_AR="$X/llvm-ar" -DCMAKE_RANLIB="$X/llvm-ranlib" -DCMAKE_LIBTOOL="$X/llvm-libtool-darwin" \
    -DCMAKE_LINKER="$X/ld64.lld" $(apple_probe_answers "$X") \
    "-DCMAKE_C_FLAGS=$PM" "-DCMAKE_CXX_FLAGS=$PM" \
    -DCMAKE_OSX_SYSROOT="$SDK109" -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT" -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
    "-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw" \
    "$@"
}
# The arm64 compiler builds against the pinned MacOSX11.3.sdk. For a Linux build, the C/C++ driver
# uses the SDK's libc++ and the Mach-O LLVM tools from the pinned clang22 release.
host_cmake() {
  if [ "$BUILDER" = Linux ]; then
    LD_FLAGS="-fuse-ld=lld --ld-path=$X/ld64.lld"
    darwin_cmake 11.0 -G Ninja $LAUNCHER -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
      -DCMAKE_C_COMPILER="$X/clang" -DCMAKE_CXX_COMPILER="$X/clang++" \
      -DCMAKE_C_COMPILER_TARGET=arm64-apple-macos11.0 -DCMAKE_CXX_COMPILER_TARGET=arm64-apple-macos11.0 \
      -DCMAKE_C_FLAGS=--no-default-config "-DCMAKE_CXX_FLAGS=--no-default-config -nostdinc++ -isystem $SDK113/usr/include/c++/v1" \
      "-DCMAKE_EXE_LINKER_FLAGS=$LD_FLAGS" "-DCMAKE_SHARED_LINKER_FLAGS=$LD_FLAGS" "-DCMAKE_MODULE_LINKER_FLAGS=$LD_FLAGS" \
      -DCMAKE_AR="$X/llvm-ar" -DCMAKE_RANLIB="$X/llvm-ranlib" -DCMAKE_LIBTOOL="$X/llvm-libtool-darwin" \
      -DCMAKE_NM="$X/llvm-nm" -DCMAKE_INSTALL_NAME_TOOL="$X/llvm-install-name-tool" $(apple_probe_answers "$X") \
      -DCMAKE_OSX_SYSROOT="$SDK113" -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
      "-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw" \
      "$@"
    return
  fi
  shipyard_cmake -G Ninja $LAUNCHER -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
    -DCMAKE_OSX_SYSROOT="$SDK113" -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
    "-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw" \
    "$@"
}
# The linux host: the seed's clang and clang++, nothing cross-compiled, the host's own cmake (lib.sh's
# shipyard_cmake).
linux_cmake() {
  shipyard_cmake -G Ninja $LAUNCHER -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER="$SEED/bin/clang" -DCMAKE_CXX_COMPILER="$SEED/bin/clang++" \
    "-DCMAKE_IGNORE_PREFIX_PATH=/opt/pkg;/opt/homebrew;/usr/local;/opt/local;/sw" \
    "$@"
}

case "$BUILDER:$HOST" in
  Linux:linux) LLVM_SRC="$LLVM_SRC
$SEED_STAMP" ;;
  Linux:arm64|Linux:x86_64) LLVM_SRC="$LLVM_SRC
linux-$HOST clang22 $CLANG22_VERSION" ;;
esac
reuse_build_dir "$L" "$LLVM_SRC" || exit 1
case "$HOST" in
x86_64)
  echo "==> 1. LLVM + clang + lld for an $ARCH / $DEPLOYMENT host ($MODE: $X)"
  TBLGEN=""
  if [ "$MODE" = modern ]; then
    TBLGEN="-DLLVM_TABLEGEN=$NATIVE/bin/llvm-tblgen -DCLANG_TABLEGEN=$NATIVE/bin/clang-tblgen -DLLVM_NATIVE_TOOL_DIR=$NATIVE/bin"
  fi
  x86_cmake -S llvm-project/llvm -B "$L" \
    -DLLVM_HOST_TRIPLE=x86_64-apple-macosx10.9 -DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-apple-macosx10.9 \
    $TBLGEN \
    "-DLLVM_ENABLE_PROJECTS=clang;lld" -DLLVM_ENABLE_RUNTIMES= -DLLVM_TARGETS_TO_BUILD=X86 \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_TERMINFO=OFF \
    -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_ONDISK_CAS=OFF \
    -DLLVM_FORCE_VC_REVISION="$LLVM_SHA" -DLLVM_FORCE_VC_REPOSITORY="$LLVM_REPO_URL" -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON \
    -DCLANG_DEFAULT_LINKER=lld -DHOST_LINK_VERSION="$HOST_LINK_VERSION"
  ;;
arm64)
  # X86 alone, as in the native toolchain, so the two compilers carry the same code generator: the
  # toolchain emits nothing else. TableGen and the linker named for clang's version probe
  # come from build-llvm.sh and run on the build machine.
  ARM64_CC="Apple clang"
  if [ "$BUILDER" = Linux ]; then
    ARM64_CC="$X/clang"
    set -- -DLLVM_HOST_TRIPLE=arm64-apple-macosx11.0
  else
    set --
  fi
  echo "==> 1. LLVM + clang + lld for an arm64 / macOS 11.0 host ($ARM64_CC, $SDK113)"
  host_cmake -S llvm-project/llvm -B "$L" \
    "$@" -DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-apple-macosx10.9 \
    -DLLVM_TABLEGEN="$NATIVE/bin/llvm-tblgen" -DCLANG_TABLEGEN="$NATIVE/bin/clang-tblgen" \
    -DLLVM_NATIVE_TOOL_DIR="$NATIVE/bin" \
    "-DLLVM_ENABLE_PROJECTS=clang;lld" -DLLVM_ENABLE_RUNTIMES= -DLLVM_TARGETS_TO_BUILD=X86 \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_TERMINFO=OFF \
    -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_ONDISK_CAS=OFF \
    -DLLVM_FORCE_VC_REVISION="$LLVM_SHA" -DLLVM_FORCE_VC_REPOSITORY="$LLVM_REPO_URL" -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON \
    -DCMAKE_LINKER="$NATIVE/bin/ld64.lld" -DCLANG_DEFAULT_LINKER=lld -DHOST_LINK_VERSION="$HOST_LINK_VERSION"
  ;;
linux)
  # arm64's configuration on the seed's clang: X86 alone, build-llvm.sh's TableGen, the same clang defaults,
  # but no CMAKE_LINKER: arm64 names an lld only so that clang's CMake, on an Apple host, runs no `ld -v`.
  # llvm patch 0006 keeps the host's uname out of the default x86_64-apple-macosx10.9 triple.
  echo "==> 1. LLVM + clang + lld for a Linux x86_64 host (the seed's clang, $SEED)"
  linux_cmake -S llvm-project/llvm -B "$L" \
    -DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-apple-macosx10.9 \
    -DLLVM_TABLEGEN="$NATIVE/bin/llvm-tblgen" -DCLANG_TABLEGEN="$NATIVE/bin/clang-tblgen" \
    -DLLVM_NATIVE_TOOL_DIR="$NATIVE/bin" \
    "-DLLVM_ENABLE_PROJECTS=clang;lld" -DLLVM_ENABLE_RUNTIMES= -DLLVM_TARGETS_TO_BUILD=X86 \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_TERMINFO=OFF \
    -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_ENABLE_ONDISK_CAS=OFF \
    -DLLVM_FORCE_VC_REVISION="$LLVM_SHA" -DLLVM_FORCE_VC_REPOSITORY="$LLVM_REPO_URL" -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON \
    -DCLANG_DEFAULT_LINKER=lld -DHOST_LINK_VERSION="$HOST_LINK_VERSION"
  ;;
esac
printf '%s\n' "$LLVM_SRC" > "$L/mavergreen-inputs.stamp"
ninja -C "$L" -j "$JOBS" llvm-libraries clang-libraries clang-resource-headers lld clang dsymutil
# spec: release.yml's linux-compiler-llvm job -- a cold Linux build is longer than one CI job may run, so CI builds
#       LLVM in one job and the rest in the next, which runs this again without --stop-after over the same dirs.
if [ "$STOP_AFTER" = llvm ]; then
  if [ "$BUILDER" = Linux ] && [ "$HOST" != linux ]; then
    MAVERICKS_ALLOW_ARCHS="$HOST" MAVERICKS_DEVIATIONS_ROOT="$HERE" \
      OTOOL="$X/llvm-otool" LIPO="$X/llvm-lipo" NM="$X/llvm-nm" STRINGS="$X/llvm-strings" \
      sh "$HERE/scripts/guard.sh" "$L/bin/lld" "$L/bin/clang" "$L/bin/dsymutil"
    echo "OK: $HOST Mach-O LLVM tools at $L"
    exit 0
  fi
  echo "OK: LLVM, clang, lld and dsymutil for the $HOST host at $L; build-toolchain.sh without --stop-after finishes the compiler"
  exit 0
fi

if [ "$BUILDER" = Linux ] && [ "$HOST" != linux ]; then
  # These programs execute on the build machine. The arm64 tools in $L never do.
  HOST_SWIFT_TOOLS="$W/swift-linux/bin"
  for tool in swift-compatibility-symbols swift-def-to-strings-converter swift-serialize-diagnostics; do
    [ -x "$HOST_SWIFT_TOOLS/$tool" ] || { echo "FAIL: missing $HOST_SWIFT_TOOLS/$tool -- run ./build-toolchain.sh --host linux" >&2; exit 1; }
  done
  LIN_SWIFT="$(sh "$HERE/fetch-linux-seed.sh" "$W/linux-seed-$HOST")" || { echo "FAIL: could not fetch the swift.org Linux seed" >&2; exit 1; }
  DARWIN_USR="$(bash "$HERE/fetch-darwin-seed-resources.sh")" || { echo "FAIL: could not obtain the pinned Darwin Swift resources" >&2; exit 1; }
  TC="$W/swift-host-$HOST"
  mkdir -p "$TC/bin" "$TC/lib"
  case "$HOST" in
    arm64)
      SWIFT_TARGET=arm64-apple-macos11.0
      SWIFT_LINK_VERSION=macos,11.0,11.3
      ln -sfn "$DARWIN_USR/lib/swift" "$TC/lib/swift"
      ;;
    x86_64)
      SWIFT_TARGET=x86_64-apple-macos10.9
      SWIFT_LINK_VERSION=macos,10.9,10.9
      mkdir -p "$TC/lib/swift"
      ln -sfn "$LINK_STDLIB" "$TC/lib/swift/macosx"
      HTC="$TC"
      HOST_STAMP="$(shasum -a 256 "$LINK_STDLIB/libswiftCore.dylib" "$LINK_STDLIB/libswiftDarwin.dylib")" || exit 1
      ;;
  esac
  cat > "$TC/bin/swiftc" <<'BOOTSTRAP'
#!/bin/sh
set -eu
case " $* " in
  *' -version '*|*' --version '*) exec "$LIN_SWIFT/bin/swiftc" "$@" ;;
esac
if [ "$SWIFT_TARGET" = x86_64-apple-macos10.9 ]; then set -- -runtime-compatibility-version none "$@"; fi
exec "$LIN_SWIFT/bin/swiftc" -target "$SWIFT_TARGET" -sdk "$SDK113" \
  -resource-dir "$DARWIN_USR/lib/swift" -tools-directory "$LIN_SWIFT/bin" -use-ld=lld \
  -Xclang-linker "--ld-path=$X/ld64.lld" -Xclang-linker "-Wl,-platform_version,$SWIFT_LINK_VERSION" "$@"
BOOTSTRAP
  chmod +x "$TC/bin/swiftc"
  export LIN_SWIFT DARWIN_USR SDK113 X SWIFT_TARGET SWIFT_LINK_VERSION
fi

echo "==> 2. swift-cmark"
check_release_pin swift-cmark "$CMARK_SWIFT_RELEASE" "$CMARK_TAG" "$CMARK_SHA" "$CMARK_REPO_URL"
fetch_source cmark "$CMARK_REPO_URL" "$CMARK_SHA" "$CMARK_TARBALL_SHA256" CMARK_TARBALL_SHA256 || exit 1
CMARK_SRC="$(source_stamp cmark)" || exit 1
case "$BUILDER:$HOST" in
  Linux:linux) CMARK_SRC="$CMARK_SRC
$SEED_STAMP" ;;
  Linux:arm64|Linux:x86_64) CMARK_SRC="$CMARK_SRC
linux-$HOST clang22 $CLANG22_VERSION" ;;
esac
reuse_build_dir "$CM" "$CMARK_SRC" || exit 1
case "$HOST" in
  x86_64) x86_cmake -S cmark -B "$CM" -DBUILD_TESTING=OFF -DCMARK_TESTS=OFF -DBUILD_SHARED_LIBS=OFF ;;
  arm64) host_cmake -S cmark -B "$CM" -DBUILD_TESTING=OFF -DCMARK_TESTS=OFF -DBUILD_SHARED_LIBS=OFF ;;
  linux) linux_cmake -S cmark -B "$CM" -DBUILD_TESTING=OFF -DCMARK_TESTS=OFF -DBUILD_SHARED_LIBS=OFF ;;
esac
printf '%s\n' "$CMARK_SRC" > "$CM/mavergreen-inputs.stamp"
ninja -C "$CM" -j "$JOBS"

echo "==> 3. the compiler's own Swift source ($SC), extracted afresh, plus its patches/compiler"
fetch_source "$SC" "$SWIFT_REPO_URL" "$SWIFT_SHA" "$SWIFT_TARBALL_SHA256" SWIFT_TARBALL_SHA256 || exit 1
# The patch paths hold no newline (they are this checkout's), so newline alone splits them.
_ifs="$IFS"; IFS='
'
for p in $PATCHES; do
  patch_source "$W/$SC" "$p" || exit 1
done
IFS="$_ifs"
grep -q 'any macOS SDK back to 10.9 is accepted' "$SC/lib/Driver/Driver.cpp" || { echo "FAIL: compiler patch 0001 not applied"; exit 1; }
for f in lib/AST/Availability.cpp include/swift/AST/ASTContext.h lib/Serialization/Deserialization.cpp; do
  grep -q "Mavergreen: the 10.9 runtime is the pkgs'" "$SC/$f" || { echo "FAIL: compiler patch 0003 not applied ($f)"; exit 1; }
done
# Upstream's since 6.4.4 (swiftlang/swift 73f0ed4bacd6), Mavergreen's compiler patch 0004 before it: an optimized
# escaping-closure check passes a filename length of 0, not the source path's, which no prefix map reaches.
grep -q 'shouldOptimize ? 0 : loc.filename.size()' "$SC/lib/IRGen/GenHeap.cpp" \
  || { echo "FAIL: this Swift's IRGen passes an optimized escaping-closure check its source path's length"; exit 1; }
for f in lib/AST/Decl.cpp lib/Sema/TypeCheckExpr.cpp lib/Sema/TypeCheckDeclPrimary.cpp; do
  grep -q "Mavergreen: #isolation is the caller's" "$SC/$f" || { echo "FAIL: compiler patch 0005 not applied ($f)"; exit 1; }
done
grep -q "Mavergreen: an imported property's ObjC type is its header's" "$SC/lib/IRGen/GenObjC.cpp" \
  || { echo "FAIL: compiler patch 0007 not applied"; exit 1; }
if [ "$HOST" = x86_64 ]; then
  grep -q "host tools run on the toolchain's own bundled runtime" "$SC/cmake/modules/AddSwift.cmake" || { echo "FAIL: compiler patch 0002 not applied"; exit 1; }
elif grep -q "host tools run on the toolchain's own bundled runtime" "$SC/cmake/modules/AddSwift.cmake"; then
  echo "FAIL: compiler patch 0002 is in $SC: an $HOST frontend cannot load the x86_64 stdlib it would point at"; exit 1
fi
if [ "$HOST" = linux ]; then
  grep -q 'Mavergreen: no swift-stdlib target exists when SWIFT_BUILD_STDLIB is off' "$SC/stdlib/public/Cxx/libstdcxx/CMakeLists.txt" \
    || { echo "FAIL: compiler patch 0006 not applied"; exit 1; }
fi
# The native helpers compile the compiler's source against LLVM's headers; the Swift build, those and cmark's.
HELPERS_SRC="$(source_stamp "$SC" llvm-project)" || exit 1
SWIFT_SRC="$(source_stamp "$SC" llvm-project cmark)" || exit 1
case "$BUILDER:$HOST" in
  Linux:linux) SWIFT_SRC="$SWIFT_SRC
$SEED_STAMP" ;;
  Linux:arm64|Linux:x86_64) SWIFT_SRC="$SWIFT_SRC
linux-$HOST clang22 $CLANG22_VERSION seed $LINUX_SEED_SHA256 resources $DARWIN_SEED_PKG_SHA256" ;;
esac

if [ "$BUILDER" = Linux ] && [ "$HOST" != linux ]; then
  echo "==> 4. Swift build helpers from the Linux frontend build"
elif [ "$HOST:$MODE" = x86_64:modern ]; then
  echo "==> 4. native helper tools (the builder runs these while building the compiler)"
  reuse_build_dir "$W/native-helpers" "$HELPERS_SRC" || exit 1
  shipyard_cmake -G Ninja -S "$HERE/native-helpers" -B "$W/native-helpers" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
    -DLLVM_DIR="$NATIVE/lib/cmake/llvm" -DSWIFT_SOURCE_DIR="$W/$SC"
  printf '%s\n' "$HELPERS_SRC" > "$W/native-helpers/mavergreen-inputs.stamp"
  ninja -C "$W/native-helpers"
else
  echo "==> 4. no native helper tools: this build runs the helpers it builds"
fi

# Every host's Swift build: the revision stamp off (the source is a tarball, and its SwiftRevision.inc is
# dead-stripped from swift-frontend, T5a recheck row 3), and git, LibEdit and LibXml2 never looked for, nor,
# on the x86_64 and arm64 hosts, pkg-config, so what the host has on PATH changes nothing. Word-split on use:
# no spaces.
SWIFT_UNFOUND="-DSWIFT_APPEND_VC_REV=OFF -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON -DCMAKE_DISABLE_FIND_PACKAGE_LibEdit=ON -DCMAKE_DISABLE_FIND_PACKAGE_LibXml2=ON"
# platform: on Linux lib/Basic finds libuuid through pkg-config, so the linux host looks for pkg-config
#           (and refuses to start without it and uuid-dev, above).
case "$HOST" in
  linux) ;;
  *) SWIFT_UNFOUND="$SWIFT_UNFOUND -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON" ;;
esac
reuse_build_dir "$S" "$SWIFT_SRC" || exit 1
case "$HOST" in
x86_64)
  echo "==> 5. swift-frontend (HOSTTOOLS: $HTC compiles the Swift-written half)"
  HOST_FRONTEND="$HTC/bin/swift-frontend"
  SDK_FLAGS="-sdk;$SDK113;-Xcc;-D_LIBCPP_DISABLE_AVAILABILITY;-Xfrontend;-disable-availability-checking;-runtime-compatibility-version;none;-module-cache-path;$W/swift-x86-modcache"
  set --
  if [ "$BUILDER" = Linux ]; then
    HOST_FRONTEND="$LIN_SWIFT/bin/swift-frontend"
    SDK_FLAGS="$SDK_FLAGS;-resource-dir;$DARWIN_USR/lib/swift;-Xcc;-I$DARWIN_USR/lib;-Xcc;-I$SDK113/usr/include/c++/v1;-Xfrontend;-strict-implicit-module-context"
    set -- -DCMAKE_Swift_COMPILER_TARGET="$SWIFT_TARGET" -DLLVM_TABLEGEN="$NATIVE/bin/llvm-tblgen" \
      -DSWIFT_NATIVE_LLVM_TOOLS_PATH="$NATIVE/bin" -DSWIFT_NATIVE_CLANG_TOOLS_PATH="$X" \
      -DSWIFT_NATIVE_SWIFT_TOOLS_PATH="$HOST_SWIFT_TOOLS"
  elif [ "$MODE" = modern ]; then
    set -- -DLLVM_TABLEGEN="$NATIVE/bin/llvm-tblgen" -DSWIFT_NATIVE_LLVM_TOOLS_PATH="$NATIVE/bin" \
      -DSWIFT_NATIVE_CLANG_TOOLS_PATH="$HTC/bin" -DSWIFT_NATIVE_SWIFT_TOOLS_PATH="$W/native-helpers"
  else
    set -- -DLLVM_TABLEGEN="$L/bin/llvm-tblgen"
  fi
  "$HOST_FRONTEND" -version 2>&1 | sed 's/^/    host: /'
  # A changed host compiler is configured afresh and recompiles the Swift half, and only that (lib.sh).
  swift_half_reset "$S" "$HOST_STAMP" || exit 1
  # The Swift half compiles against the pinned 11.3 SDK: the 10.9 SDK's single Darwin module cannot
  # coexist with modular libc++ (T1 spike blocker 3), and a Mavergreen host needs the 11.3 SDK's
  # SwiftShims-era overlays. Its module cache stays in the build root. libc++ ABI v1 is
  # shared by both halves.
  x86_cmake -S "$SC" -B "$S" \
    -DCMAKE_Swift_COMPILER="$HTC/bin/swiftc" "-DCMAKE_EXE_LINKER_FLAGS=-L$DARWIN_LIB" -DSWIFT_LIPO="$X/llvm-lipo" \
    -DLLVM_DIR="$L/lib/cmake/llvm" -DClang_DIR="$L/lib/cmake/clang" \
    -DLLVM_BUILD_LIBRARY_DIR="$L/lib" -DLLVM_BUILD_BINARY_DIR="$L" \
    -DLLVM_BUILD_MAIN_SRC_DIR="$W/llvm-project/llvm" -DLLVM_MAIN_SRC_DIR="$W/llvm-project/llvm" \
    "$@" \
    -DSWIFT_PATH_TO_CMARK_SOURCE="$W/cmark" -DSWIFT_PATH_TO_CMARK_BUILD="$CM" \
    -DSWIFT_CMARK_LIBRARY_DIR="$CM/src" \
    -DBOOTSTRAPPING_MODE=HOSTTOOLS \
    -DSWIFT_HOST_VARIANT_SDK=OSX -DSWIFT_HOST_VARIANT_ARCH="$ARCH" \
    -DSWIFT_PRIMARY_VARIANT_SDK=OSX -DSWIFT_PRIMARY_VARIANT_ARCH="$ARCH" \
    -DSWIFT_SDKS=OSX -DSWIFT_DARWIN_SUPPORTED_ARCHS="$ARCH" \
    -DSWIFT_DARWIN_DEPLOYMENT_VERSION_OSX="$DEPLOYMENT" -DSWIFT_SDK_OSX_PATH="$SDK109" \
    -DSWIFT_THREADING_PACKAGE=OSX:pthreads \
    "-DSWIFT_COMPILER_SOURCES_SDK_FLAGS=$SDK_FLAGS" \
    -DSWIFT_INCLUDE_TOOLS=ON -DSWIFT_BUILD_STDLIB=OFF -DSWIFT_BUILD_DYNAMIC_STDLIB=OFF -DSWIFT_BUILD_STATIC_STDLIB=OFF \
    -DSWIFT_BUILD_SDK_OVERLAY=OFF -DSWIFT_BUILD_DYNAMIC_SDK_OVERLAY=OFF -DSWIFT_BUILD_STATIC_SDK_OVERLAY=OFF \
    -DSWIFT_BUILD_REMOTE_MIRROR=OFF -DSWIFT_BUILD_SOURCEKIT=OFF -DSWIFT_BUILD_SWIFT_SYNTAX=OFF \
    -DSWIFT_BUILD_REGEX_PARSER_IN_COMPILER=OFF -DSWIFT_ENABLE_BACKTRACING=OFF \
    -DSWIFT_INCLUDE_TESTS=OFF -DSWIFT_INCLUDE_DOCS=OFF -DSWIFT_BUILD_PERF_TESTSUITE=OFF -DSWIFT_ENABLE_LIBXML2=OFF \
    $SWIFT_UNFOUND
  printf '%s\n' "$HOST_STAMP" > "$S/mavergreen-host.stamp"
  ;;
arm64)
  echo "==> 5. swift-frontend (HOSTTOOLS: the swift.org compiler builds the Swift-written half), for arm64 / macOS 11.0"
  # Both halves compile against the same 11.3 SDK. Its libc++ (2021) marks <filesystem> strict-available
  # from 10.15, and rebuilding the swift.org toolchain's CxxStdlib.swiftinterface (recorded -target
  # arm64-apple-macosx10.9) then fails to build Clang module 'std': -D_LIBCPP_DISABLE_AVAILABILITY turns
  # that markup off (the C++ half, at 11.0, needs nothing), and -strict-implicit-module-context makes
  # the interface sub-build inherit it, which it otherwise drops (spike blocker 2). No
  # -runtime-compatibility-version none: this frontend runs on the OS's /usr/lib/swift, so the swift.org
  # compatibility shims link as upstream intends.
  SDK_FLAGS="-sdk;$SDK113;-Xcc;-D_LIBCPP_DISABLE_AVAILABILITY;-Xfrontend;-strict-implicit-module-context"
  set --
  if [ "$BUILDER" = Linux ]; then
    SDK_FLAGS="$SDK_FLAGS;-resource-dir;$DARWIN_USR/lib/swift;-Xcc;-I$SDK113/usr/include/c++/v1;-module-cache-path;$W/swift-arm64-modcache"
    set -- -DCMAKE_Swift_COMPILER_TARGET=arm64-apple-macos11.0 -DSWIFT_LIPO="$X/llvm-lipo" \
      -DSWIFT_NATIVE_LLVM_TOOLS_PATH="$NATIVE/bin" -DSWIFT_NATIVE_CLANG_TOOLS_PATH="$X" \
      -DSWIFT_NATIVE_SWIFT_TOOLS_PATH="$HOST_SWIFT_TOOLS"
  fi
  host_cmake -S "$SC" -B "$S" \
    -DCMAKE_Swift_COMPILER="$TC/bin/swiftc" "$@" \
    -DLLVM_DIR="$L/lib/cmake/llvm" -DClang_DIR="$L/lib/cmake/clang" \
    -DLLVM_BUILD_LIBRARY_DIR="$L/lib" -DLLVM_BUILD_BINARY_DIR="$L" \
    -DLLVM_BUILD_MAIN_SRC_DIR="$W/llvm-project/llvm" -DLLVM_MAIN_SRC_DIR="$W/llvm-project/llvm" \
    -DLLVM_TABLEGEN="$NATIVE/bin/llvm-tblgen" \
    -DSWIFT_PATH_TO_CMARK_SOURCE="$W/cmark" -DSWIFT_PATH_TO_CMARK_BUILD="$CM" \
    -DSWIFT_CMARK_LIBRARY_DIR="$CM/src" \
    -DBOOTSTRAPPING_MODE=HOSTTOOLS \
    -DSWIFT_HOST_VARIANT_SDK=OSX -DSWIFT_HOST_VARIANT_ARCH=arm64 \
    -DSWIFT_PRIMARY_VARIANT_SDK=OSX -DSWIFT_PRIMARY_VARIANT_ARCH=arm64 \
    -DSWIFT_SDKS=OSX -DSWIFT_DARWIN_SUPPORTED_ARCHS=arm64 \
    -DSWIFT_DARWIN_DEPLOYMENT_VERSION_OSX=11.0 -DSWIFT_SDK_OSX_PATH="$SDK113" \
    "-DSWIFT_COMPILER_SOURCES_SDK_FLAGS=$SDK_FLAGS" \
    -DSWIFT_INCLUDE_TOOLS=ON -DSWIFT_BUILD_STDLIB=OFF -DSWIFT_BUILD_DYNAMIC_STDLIB=OFF -DSWIFT_BUILD_STATIC_STDLIB=OFF \
    -DSWIFT_BUILD_SDK_OVERLAY=OFF -DSWIFT_BUILD_DYNAMIC_SDK_OVERLAY=OFF -DSWIFT_BUILD_STATIC_SDK_OVERLAY=OFF \
    -DSWIFT_BUILD_REMOTE_MIRROR=OFF -DSWIFT_BUILD_SOURCEKIT=OFF -DSWIFT_BUILD_SWIFT_SYNTAX=OFF \
    -DSWIFT_BUILD_REGEX_PARSER_IN_COMPILER=OFF -DSWIFT_ENABLE_BACKTRACING=OFF \
    -DSWIFT_INCLUDE_TESTS=OFF -DSWIFT_INCLUDE_DOCS=OFF -DSWIFT_BUILD_PERF_TESTSUITE=OFF -DSWIFT_ENABLE_LIBXML2=OFF \
    $SWIFT_UNFOUND
  ;;
linux)
  echo "==> 5. swift-frontend (HOSTTOOLS: the swift.org Linux seed builds the Swift-written half), for a Linux x86_64 host"
  "$SEED/bin/swift-frontend" -version 2>&1 | sed 's/^/    host: /'
  # arm64's configuration for a LINUX host SDK, and three Linux-only settings:
  #   SWIFT_ENABLE_DISPATCH=OFF  off Darwin it defaults on and wants a libdispatch ExternalProject, which
  #                              nothing here needs;
  #   SWIFT_USE_LINKER=lld, --gc-sections  the default gold, without dead stripping, keeps ASTContextBridging's
  #                              references to ASTGen's swift_Basic_* functions, which SWIFT_BUILD_SWIFT_SYNTAX=OFF
  #                              leaves undefined (ld64 strips them on a Mac).
  # platform: the seed's lld is built for Ubuntu 24.04 and needs its libxml2.so.2 and ICU 74, which a newer
  #           Linux (Ubuntu 26.04, GitHub's ubuntu-latest) does not have, so there it cannot start. The seed's
  #           clang runs the ld.lld beside it, ahead of PATH, so that name becomes step 1's lld: the same LLVM
  #           source, built here without libxml2. The seed is extracted afresh on every run.
  ln -sf "$L/bin/lld" "$SEED/bin/ld.lld" || { echo "FAIL: could not point the seed's ld.lld at $L/bin/lld"; exit 1; }
  LLD_V="$("$SEED/bin/clang" -fuse-ld=lld -Wl,--version -o /dev/null 2>&1)" || :
  case "$LLD_V" in
    LLD\ *) ;;
    *) printf '%s\n' "$LLD_V"; echo "FAIL: the seed's clang cannot link with lld ($SEED/bin/ld.lld -> $L/bin/lld)"; exit 1 ;;
  esac
  linux_cmake -S "$SC" -B "$S" \
    -DCMAKE_Swift_COMPILER="$SEED/bin/swiftc" \
    -DLLVM_DIR="$L/lib/cmake/llvm" -DClang_DIR="$L/lib/cmake/clang" \
    -DLLVM_BUILD_LIBRARY_DIR="$L/lib" -DLLVM_BUILD_BINARY_DIR="$L" \
    -DLLVM_BUILD_MAIN_SRC_DIR="$W/llvm-project/llvm" -DLLVM_MAIN_SRC_DIR="$W/llvm-project/llvm" \
    -DLLVM_TABLEGEN="$NATIVE/bin/llvm-tblgen" \
    -DSWIFT_PATH_TO_CMARK_SOURCE="$W/cmark" -DSWIFT_PATH_TO_CMARK_BUILD="$CM" \
    -DSWIFT_CMARK_LIBRARY_DIR="$CM/src" \
    -DBOOTSTRAPPING_MODE=HOSTTOOLS \
    -DSWIFT_HOST_VARIANT_SDK=LINUX -DSWIFT_HOST_VARIANT_ARCH=x86_64 \
    -DSWIFT_PRIMARY_VARIANT_SDK=LINUX -DSWIFT_PRIMARY_VARIANT_ARCH=x86_64 \
    -DSWIFT_SDKS=LINUX \
    -DSWIFT_INCLUDE_TOOLS=ON -DSWIFT_BUILD_STDLIB=OFF -DSWIFT_BUILD_DYNAMIC_STDLIB=OFF -DSWIFT_BUILD_STATIC_STDLIB=OFF \
    -DSWIFT_BUILD_SDK_OVERLAY=OFF -DSWIFT_BUILD_DYNAMIC_SDK_OVERLAY=OFF -DSWIFT_BUILD_STATIC_SDK_OVERLAY=OFF \
    -DSWIFT_BUILD_REMOTE_MIRROR=OFF -DSWIFT_BUILD_SOURCEKIT=OFF -DSWIFT_BUILD_SWIFT_SYNTAX=OFF \
    -DSWIFT_BUILD_REGEX_PARSER_IN_COMPILER=OFF -DSWIFT_ENABLE_BACKTRACING=OFF \
    -DSWIFT_INCLUDE_TESTS=OFF -DSWIFT_INCLUDE_DOCS=OFF -DSWIFT_BUILD_PERF_TESTSUITE=OFF -DSWIFT_ENABLE_LIBXML2=OFF \
    -DSWIFT_ENABLE_DISPATCH=OFF \
    -DSWIFT_USE_LINKER=lld -DLLVM_USE_LINKER=lld -DCMAKE_EXE_LINKER_FLAGS=-Wl,--gc-sections \
    $SWIFT_UNFOUND
  ;;
esac
printf '%s\n' "$SWIFT_SRC" > "$S/mavergreen-inputs.stamp"
ninja -C "$S" -j "$JOBS" swift-frontend

# platform: OS X 10.9 has no dyld_info (nor, without the Command Line Tools, an xcrun to find one); there
#           lib.sh's readers fall back to OTOOL, clang22's llvm-otool.
DI=""
# platform: guarded macOS-only call -- only modern Darwin can run xcrun and dyld_info.
if [ "$BUILDER:$MODE" = Darwin:modern ]; then DI="$(xcrun -f dyld_info 2>/dev/null || :)"; fi
case "$HOST" in
x86_64)
  echo "==> 6. check: minOS and SDK $DEPLOYMENT, 10.9-safe imports, the frontend's own rpath"
  OTOOL="$X/llvm-otool"; export OTOOL
  for b in "$S/bin/swift-frontend" "$L/bin/lld" "$L/bin/clang" "$L/bin/dsymutil"; do
    vers="$(DYLDINFO="$DI" macho_version "$b")" || { echo "FAIL: cannot read $b's minOS and SDK"; exit 1; }
    [ "$vers" = "$DEPLOYMENT $DEPLOYMENT" ] || { echo "FAIL: $b records minOS/SDK '$vers', not $DEPLOYMENT/$DEPLOYMENT"; exit 1; }
  done
  LIPO="$X/llvm-lipo" NM="$X/llvm-nm" STRINGS="$X/llvm-strings" \
    MAVERICKS_DEVIATIONS_ROOT="$HERE" sh "$HERE/scripts/guard.sh" "$S/bin/swift-frontend" "$L/bin/lld" "$L/bin/clang" \
    "$L/bin/dsymutil"
  RPATHS="$(DYLDINFO="$DI" macho_rpaths "$S/bin/swift-frontend")" || { echo "FAIL: cannot read swift-frontend's rpaths"; exit 1; }
  printf '%s\n' "$RPATHS" | grep -qx '@loader_path/../lib/swift/macosx' \
    || { echo "FAIL: swift-frontend's rpath is not @loader_path/../lib/swift/macosx"; exit 1; }
  echo "OK: swift-frontend, lld, clang and dsymutil for $ARCH / $DEPLOYMENT"
  ;;
arm64)
  echo "==> 6. check: arm64 at minOS 11.0 / SDK 11.3, the OS's Swift runtime, and only macOS 11 imports"
  if [ "$BUILDER" = Linux ]; then
    OTOOL="$X/llvm-otool"; LIPO="$X/llvm-lipo"; NM="$X/llvm-nm"; STRINGS="$X/llvm-strings"
    SWIFT_AUDIT_LLVM_BIN="$X"
    export OTOOL LIPO NM STRINGS SWIFT_AUDIT_LLVM_BIN
    DEPS="$("$OTOOL" -L "$S/bin/swift-frontend")" || { echo "FAIL: cannot read swift-frontend's dependents" >&2; exit 1; }
    DEPS="$(printf '%s\n' "$DEPS" | sed -n 's/^[[:space:]]*\([^[:space:]]*\.dylib\)[[:space:]].*/ \1/p')"
  else
    DEPS="$("$DI" -dependents "$S/bin/swift-frontend")" || { echo "FAIL: cannot read swift-frontend's dependents" >&2; exit 1; }
  fi
  # The guard holds each to arm64 alone and the family's arm64 pin (sdk-pins.sh: minos 11.0, sdk 11.3).
  MAVERICKS_ALLOW_ARCHS=arm64 MAVERICKS_DEVIATIONS_ROOT="$HERE" sh "$HERE/scripts/guard.sh" \
    "$S/bin/swift-frontend" "$L/bin/lld" "$L/bin/clang" "$L/bin/dsymutil"
  RPATHS="$(DYLDINFO="$DI" macho_rpaths "$S/bin/swift-frontend")" || { echo "FAIL: cannot read swift-frontend's rpaths"; exit 1; }
  printf '%s\n' "$DEPS" | grep -q ' /usr/lib/swift/libswiftCore\.dylib$' \
    || { echo "FAIL: swift-frontend does not load the OS's /usr/lib/swift/libswiftCore.dylib"; exit 1; }
  if printf '%s\n' "$DEPS" | grep -q '@rpath/libswift'; then
    echo "FAIL: swift-frontend loads a Swift library through @rpath, where the package's x86_64 stdlib could answer"; exit 1
  fi
  [ "$RPATHS" = /usr/lib/swift ] || { echo "FAIL: swift-frontend's rpaths are [$RPATHS], not /usr/lib/swift alone"; exit 1; }
  # HOSTTOOLS puts the swift.org toolchain's libswiftCore (built for macOS 13) ahead of the SDK's on the
  # link path, so the link alone proves nothing about macOS 11: every import is audited against the
  # pinned 11.3 SDK instead.
  python3 "$HERE/scripts/audit-imports.py" "$S/bin/swift-frontend" "$SDK113"
  echo "OK: swift-frontend, lld, clang and dsymutil for arm64 / macOS 11.0, targeting x86_64 / OS X 10.9"
  ;;
linux)
  P="$W/toolchain-linux"
  echo "==> 6. stage $P, the prefix build.sh takes as SWIFT_HOST_TOOLCHAIN, and check it"
  CLANG_INC="$(clang_resource_include "$L")" || { echo "FAIL: no one clang resource dir in $L"; exit 1; }
  CLANG_V="$(basename "$(dirname "$CLANG_INC")")"
  rm -rf "$P" && mkdir -p "$P/bin" "$P/lib/clang/$CLANG_V/lib/darwin" || exit 1
  # Copies, not links into the build dirs: the prefix stands alone. lib/swift's links into the compiler's
  # source are copied as files; the seed's libswiftCore.so is the one Swift library swift-frontend loads.
  # platform: swiftc -g links an executable through dsymutil, which the driver looks for beside swift-frontend
  #           (as the shipped toolchains carry theirs); clang22's Linux archive has none, so without this copy
  #           every -g link here (make-selftest.sh's upstream tests) fails at generate-dSYM.
  cp "$S/bin/swift-frontend" "$P/bin/swift-frontend" && ln -s swift-frontend "$P/bin/swiftc" \
    && cp "$L/bin/clang" "$P/bin/clang" && ln -s clang "$P/bin/clang++" \
    && cp "$HERE/toolchain/clang.cfg" "$P/bin/clang.cfg" && cp "$HERE/toolchain/clang.cfg" "$P/bin/clang++.cfg" \
    && cp "$L/bin/lld" "$P/bin/ld64.lld" && cp "$L/bin/dsymutil" "$P/bin/dsymutil" \
    && cp -RL "$S/lib/swift" "$P/lib/swift" && mkdir -p "$P/lib/swift/linux" \
    && cp "$SEED/lib/swift/linux/libswiftCore.so" "$P/lib/swift/linux/libswiftCore.so" \
    && cp -R "$CLANG_INC" "$P/lib/clang/$CLANG_V/include" && rm -rf "$P/lib/swift/clang" && ln -s "../clang/$CLANG_V" "$P/lib/swift/clang" \
    || { echo "FAIL: could not stage $P"; exit 1; }
  B="$W/builtins-x86/lib/darwin/libclang_rt.osx.a"; NO_BUILTINS=""
  if [ -f "$B" ]; then cp "$B" "$P/lib/clang/$CLANG_V/lib/darwin/libclang_rt.osx.a"
  else NO_BUILTINS=" (without builtins)"
       echo "    no builtins archive at $B: $P has none until you run build-builtins.sh and this again (build.sh needs it, or SWIFT_BUILTINS)"; fi
  # Both default targets must be the pinned triple, read where no flag can stand in for it: llvm patch 0006
  # keeps the host's uname out of it. clang without its cfgs, whose -mmacosx-version-min would mask a bad one.
  FE_V="$("$P/bin/swift-frontend" -version 2>&1)" || { printf '%s\n' "$FE_V"; echo "FAIL: $P/bin/swift-frontend does not run (its lib/swift/linux/libswiftCore.so?)"; exit 1; }
  printf '%s\n' "$FE_V" | sed 's/^/    staged: /'
  printf '%s\n' "$FE_V" | grep -qx 'Target: x86_64-apple-macosx10.9' \
    || { echo "FAIL: $P/bin/swift-frontend's default target is not x86_64-apple-macosx10.9 (llvm patch 0006?)"; exit 1; }
  TRIPLE="$("$P/bin/clang" --no-default-config -print-target-triple)" || { echo "FAIL: $P/bin/clang does not run"; exit 1; }
  [ "$TRIPLE" = x86_64-apple-macosx10.9 ] || { echo "FAIL: $P/bin/clang's default target is $TRIPLE, not x86_64-apple-macosx10.9 (llvm patch 0006?)"; exit 1; }
  echo "OK: the Linux toolchain prefix at $P (build.sh's SWIFT_HOST_TOOLCHAIN)$NO_BUILTINS, targeting x86_64 / OS X 10.9"
  ;;
esac
