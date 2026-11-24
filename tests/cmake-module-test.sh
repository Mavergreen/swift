#!/bin/sh
# platform: macOS-only -- runs a Swift toolchain, CMake and Ninja, and reads Mach-O load commands
# usage: sh tests/cmake-module-test.sh
#   The toolchain's CMake package, MavergreenSwift (toolchain/cmake), builds tests/cmake/sample: a Swift
#   framework, Greeter, whose generated Objective-C header declares GRGreeter; its Swift sees a C function only
#   its umbrella header declares (its underlying module) and a macro only its bridging header defines; an
#   Objective-C program that calls it, recording minOS 10.9, the installed runtime's rpath and
#   @loader_path/../Frameworks, and that prints "Hello, 10.9" where this host can run it (x86_64, with the
#   runtime installed); and a Swift program whose @main links with PARSE_AS_LIBRARY and, without it, fails
#   with "cannot be used in a module that contains top-level code". The decoy stale/Greeter.swift, which
#   holds #error, is never compiled. A Swift compiler other than the toolchain's, and a generator other
#   than Ninja, are refused with the package's message. All of it builds again with the source and build
#   trees under a directory whose name holds a space. When the toolchain holds the package itself (a staged
#   one), CMAKE_PREFIX_PATH alone finds it there. The package's version is the Swift version in the
#   manifest beside it (6.4.2 of 6.4.2-mavericks.3), and suits a request of that major version, no newer.
#   Under shipyard's toolchain file (FAMILY_TOOLCHAIN), whose sysroot is the 10.9 SDK without
#   SDKSettings.json, the framework still records SDK 10.9, and so it does when SDKROOT names another SDK at
#   build time; a sysroot that is not the 10.9 SDK is refused. A second framework, whose module name is not its
#   umbrella header's, imports as a module (@import). After a change to Greeter's Swift that changes only its
#   generated header, one build recompiles the Objective-C that includes it.
#   The toolchain: SWIFT_TOOLCHAIN_PREFIX, else the staged cross toolchain (STAGE_HOST=arm64
#   scripts/stage-toolchain.sh), else the installed swift-toolchain (x86_64) or swift-toolchain-cross
#   (arm64). The package: MavergreenSwift_DIR, else this checkout's toolchain/cmake, given the toolchain
#   by MavergreenSwift_PREFIX. The toolchain's swiftc applies the SDK view the Foundation overlay was built
#   with, and since the generated header is written as that view shows the SDK, clang reads the SDK through
#   it too (CMAKE_OSX_SYSROOT the plain SDK it was made from, CMAKE_OBJC_FLAGS its overlay.json): SDK_VIEW, a
#   directory recaulk-materialize made, else the view the toolchain's swiftc names as its own (its -sdk, in
#   its -### output); SDK_VIEW set empty, or a swiftc that names none, hands clang no view. SKIPs (77) when there is no such
#   toolchain or it has no Foundation overlay (after the version cases), or no shipyard-cmake, ninja or
#   clang22.
#   SWIFT_RUNTIME_PREFIX names a runtime to run them on (DYLD_LIBRARY_PATH) other than the installed one.
#   Env: MAVERICKS_BUILD_ROOT, SWIFT_TOOLCHAIN_PREFIX, MavergreenSwift_DIR, SDK_VIEW, SDKROOT,
#   SWIFT_RUNTIME_PREFIX, FAMILY_TOOLCHAIN, CLANG22_PREFIX, OTOOL.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$REPO/lib.sh"     # -> $SWIFT_BUILD, macho_version, macho_rpaths
RUNTIME=/usr/local/mavergreen/swift-runtime/lib/swift
# The runtime the programs run on here: the installed one, or SWIFT_RUNTIME_PREFIX's (a staged one, newer).
RUN_LIB="${SWIFT_RUNTIME_PREFIX:-/usr/local/mavergreen/swift-runtime}/lib/swift"
command -v shipyard-cmake >/dev/null 2>&1 || { echo "no shipyard-cmake -- skipping"; exit 77; }
PKG="${MavergreenSwift_DIR:-$REPO/toolchain/cmake}"
FAMILY_TOOLCHAIN="${FAMILY_TOOLCHAIN:-/usr/local/mavergreen/shipyard/share/cmake/MavericksShipyard/MavericksToolchain.cmake}"
[ -f "$PKG/MavergreenSwiftConfig.cmake" ] || fail "no MavergreenSwiftConfig.cmake in $PKG"
T="$(mktemp -d "${TMPDIR:-/tmp}/cmake-module.XXXXXX")"
trap 'rm -rf "$T"' EXIT

echo "-- versionFromManifest: the toolchain's Swift version, from its pkg's manifest"
# version <manifest version, or - for none> <requested version, or -> -- prints the package's version and whether
# it suits the request, as find_package reads them.
version() {
  rm -rf "$T/v"; mkdir -p "$T/v/share/cmake"; cp -R "$PKG" "$T/v/share/cmake/MavergreenSwift"
  if [ "$1" != - ]; then
    printf '<plist version="1.0">\n<dict>\n  <key>version</key>\n  <string>%s</string>\n</dict>\n</plist>\n' "$1" > "$T/v/mavergreen.plist"
  fi
  printf '%s\n' "set(PACKAGE_FIND_VERSION \"$2\")" 'string(REGEX MATCH "^[0-9]+" PACKAGE_FIND_VERSION_MAJOR "${PACKAGE_FIND_VERSION}")' \
    'if(PACKAGE_FIND_VERSION STREQUAL "-")' '  set(PACKAGE_FIND_VERSION "")' 'endif()' \
    "include(\"$T/v/share/cmake/MavergreenSwift/MavergreenSwiftConfigVersion.cmake\")" \
    'message(STATUS "${PACKAGE_VERSION} ${PACKAGE_VERSION_COMPATIBLE}")' > "$T/v.cmake"
  shipyard-cmake -P "$T/v.cmake" 2>&1 | sed -n 's/^-- //p'
}
for c in "6.4.2-mavericks.3 - 6.4.2 TRUE" "6.4.2-mavericks.3 6.4 6.4.2 TRUE" "6.4.2-mavericks.3 6.4.2 6.4.2 TRUE" \
         "6.4.2-mavericks.3 6.5 6.4.2 FALSE" "6.4.2-mavericks.3 5.9 6.4.2 FALSE" "- - unknown TRUE" "- 6.4 unknown FALSE"; do
  # shellcheck disable=SC2086  # four space-free words
  set -- $c
  got="$(version "$1" "$2")"
  [ "$got" = "$3 $4" ] || fail "manifest $1, find_package version $2: '$got', not '$3 $4'"
done

TC="${SWIFT_TOOLCHAIN_PREFIX:-}"
if [ -z "$TC" ]; then
  for c in "$SWIFT_BUILD/payload/toolchain-cross/usr/local/mavergreen/swift-toolchain-cross" \
           /usr/local/mavergreen/swift-toolchain /usr/local/mavergreen/swift-toolchain-cross; do
    if [ -x "$c/bin/swiftc" ]; then TC="$c"; break; fi
  done
fi
[ -n "$TC" ] && [ -x "$TC/bin/swiftc" ] || { echo "no staged or installed Swift toolchain${TC:+ at $TC} -- skipping"; exit 77; }
[ -d "$TC/lib/swift/macosx/Foundation.swiftmodule" ] || { echo "$TC has no Foundation overlay -- skipping"; exit 77; }
command -v ninja >/dev/null 2>&1 || { echo "no ninja -- skipping"; exit 77; }
OBJC=""
for c in ${CLANG22_PREFIX:+"$CLANG22_PREFIX"} /usr/local/mavergreen/clang22 /usr/local/mavergreen/clang22-cross; do
  if [ -x "$c/bin/clang" ]; then OBJC="$c/bin/clang"; break; fi
done
[ -n "$OBJC" ] || { echo "no clang22 (CLANG22_PREFIX, or mavericks-clang-22's pkg) -- skipping"; exit 77; }
# platform: OS X 10.9 without the Command Line Tools has only a stub otool; clang22 ships llvm-otool.
if [ -z "${OTOOL:-}" ] && ! otool -l /bin/sh >/dev/null 2>&1; then OTOOL="$(dirname "$OBJC")/llvm-otool"; fi
OTOOL="${OTOOL:-otool}"; DYLDINFO=""; export OTOOL DYLDINFO
VIEW="${SDK_VIEW-}"
if [ -z "${SDK_VIEW+set}" ]; then
  : > "$T/v.swift"
  VIEW="$("$TC/bin/swiftc" -### -typecheck "$T/v.swift" 2>/dev/null | sed -n 's/.* -sdk "\{0,1\}\([^ "]*\)"\{0,1\} .*/\1/p' | sed -n 1p)"
  case "$VIEW" in */sdk/MacOSX10.9.sdk) VIEW="${VIEW%/sdk/MacOSX10.9.sdk}" ;; *) VIEW="" ;; esac
fi
[ -z "$VIEW" ] || [ -f "$VIEW/overlay.json" ] || fail "the SDK view $VIEW has no overlay.json"
# The SDK clang reads: through a view, the plain SDK it was made from, whose paths its overlay.json names (the
# view's sdk/ links into it); else the cached one with SDKSettings.json.
SDK="${SDKROOT:-}"
[ -n "$SDK" ] || [ -z "$VIEW" ] || SDK="$(CDPATH= cd -P -- "$VIEW/sdk/MacOSX10.9.sdk/System/.." && pwd -P)" \
  || fail "the SDK view $VIEW links to no plain SDK"
[ -n "$SDK" ] || SDK="$(MAVERICKS_SDK_SETTINGS_JSON=1 sh "$TC/libexec/mavergreen-swift/fetch_sdk.sh")" \
  || fail "could not obtain the Mac OS X 10.9 SDK"
echo "toolchain $TC; package $PKG; clang $OBJC; SDK $SDK; SDK view ${VIEW:-none}"

# configure <src> <build> [cmake args] -- configures the sample, its log in <build>.log.
configure() {
  _src="$1" _bld="$2"; shift 2
  set -- -S "$_src" -B "$_bld" -DCMAKE_OBJC_COMPILER="$OBJC" -DCMAKE_C_COMPILER="$OBJC" \
    -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_DEPLOYMENT_TARGET=10.9 -DCMAKE_OSX_ARCHITECTURES=x86_64 "$@"
  # platform: the importer's module cache is keyed on neither the API notes' contents nor a VFS overlay's,
  #           so one shared with other compiles (the host's default) can hand these a module imported another
  #           way; a private one cannot.
  if [ -n "$VIEW" ]; then
    set -- "$@" -DCMAKE_Swift_FLAGS="-module-cache-path $T/module-cache" -DCMAKE_OBJC_FLAGS="-ivfsoverlay $VIEW/overlay.json"
  else
    set -- "$@" -DCMAKE_Swift_FLAGS="-module-cache-path $T/module-cache"
  fi
  shipyard-cmake "$@" > "$_bld.log" 2>&1
}

# said <log> <text> -- <log> says <text>, however CMake wrapped its message's lines.
said() { tr '\n' ' ' < "$1" | tr -s ' ' | grep -qF "$2"; }

# cases <src> <build> -- every case, on the sample copied to <src>, built in <build>.
cases() {
  S="$1" B="$2"
  mkdir -p "$(dirname "$S")"; cp -R "$REPO/tests/cmake/sample" "$S"

  echo "-- wrongCompilerRefused ($B)"
  if configure "$S" "$B-false" -G Ninja -DMavergreenSwift_DIR="$PKG" -DMavergreenSwift_PREFIX="$TC" \
       -DCMAKE_Swift_COMPILER=/usr/bin/false; then
    fail "configured with CMAKE_Swift_COMPILER=/usr/bin/false: $(cat "$B-false.log")"
  fi
  said "$B-false.log" "MavergreenSwift: CMAKE_Swift_COMPILER is /usr/bin/false, not $TC/bin/swiftc" \
    || fail "refused /usr/bin/false without the package's message: $(cat "$B-false.log")"

  echo "-- makefilesRefused ($B)"
  if configure "$S" "$B-make" -G "Unix Makefiles" -DMavergreenSwift_DIR="$PKG" -DMavergreenSwift_PREFIX="$TC"; then
    fail "configured with Unix Makefiles: $(cat "$B-make.log")"
  fi
  said "$B-make.log" "MavergreenSwift: Swift builds with the Ninja generator" \
    || fail "refused Unix Makefiles without the package's message: $(cat "$B-make.log")"

  echo "-- frameworkBuilds, underlyingModule, bridgingHeader, staleNotCompiled, parseAsLibrary ($B)"
  configure "$S" "$B" -G Ninja -DMavergreenSwift_DIR="$PKG" -DMavergreenSwift_PREFIX="$TC" \
    || fail "could not configure: $(cat "$B.log")"
  shipyard-cmake --build "$B" > "$B.build.log" 2>&1 || fail "could not build: $(cat "$B.build.log")"
  if grep -q 'stale/Greeter.swift' "$B/build.ninja"; then
    fail "compiled stale/Greeter.swift"
  fi
  H="$B/Greeter.framework/Headers/Greeter-Swift.h"
  [ -f "$H" ] || fail "no $H"
  grep -q '^@interface GRGreeter' "$H" || fail "$H declares no @interface GRGreeter"
  grep -q 'shout' "$H" || fail "$H declares no shout, Shout.swift's (the underlying module's GRShoutLevel)"
  grep -q 'bridgeValue' "$H" || fail "$H declares no bridgeValue (the bridging header's BRIDGE_VALUE)"
  F="$B/Greeter.framework/Versions/A/Greeter"
  [ -f "$F" ] || fail "no $F"
  "$OTOOL" -D "$F" | grep -qx '@rpath/Greeter.framework/Versions/A/Greeter' \
    || fail "Greeter's install name is $("$OTOOL" -D "$F" | tail -1), not @rpath/Greeter.framework/Versions/A/Greeter"
  [ -f "$B/Greeter.framework/Modules/module.modulemap" ] || fail "Greeter.framework has no Modules/module.modulemap"

  echo "-- moduleNameDiffers: EngineKit.framework, whose umbrella header is Engine.h, imports as a module ($B)"
  [ -x "$B/modapp" ] || fail "no modapp, which does @import EngineKit: $(cat "$B.build.log")"
  m="$B/EngineKit.framework/Modules/module.modulemap"
  grep -q 'umbrella header "Engine.h"' "$m" || fail "$m does not name Engine.h: $(cat "$m")"
  [ -f "$B/EngineKit.framework/Headers/Engine.h" ] || fail "EngineKit.framework has no Headers/Engine.h"

  echo "-- objcCallerRuns ($B)"
  p="$(macho_version "$B/app")" || fail "could not read app's load commands"
  [ "${p%% *}" = 10.9 ] || fail "app's minOS is '${p%% *}', not 10.9"
  for f in "$B/app" "$F"; do
    r="$(macho_rpaths "$f")"
    for want in "$RUNTIME" @loader_path/../Frameworks; do
      printf '%s\n' "$r" | grep -qx "$want" || fail "$f records no rpath $want: $r"
    done
  done
  if [ "$(uname -m)" = x86_64 ] && [ -f "$RUN_LIB/libswiftCore.dylib" ]; then
    out="$(DYLD_LIBRARY_PATH="$RUN_LIB" "$B/app")" || fail "app failed: $out"
    [ "$(printf '%s\n' "$out" | head -1)" = "Hello, 10.9" ] || fail "app printed '$out', not 'Hello, 10.9'"
    [ "$(printf '%s\n' "$out" | sed -n 2p)" = "HELLO, 10.9!!! 42" ] || fail "app's second line is not 'HELLO, 10.9!!! 42': $out"
    [ "$(printf '%s\n' "$out" | sed -n 3p)" = "mood 1" ] || fail "app's third line is not 'mood 1': $out"
    out="$("$B/modapp")" || fail "modapp failed: $out"
    [ "$out" = 42 ] || fail "modapp printed '$out', not 42"
    out="$(DYLD_LIBRARY_PATH="$RUN_LIB" "$B/swiftapp")" || fail "swiftapp failed: $out"
    [ "$out" = "Hello from @main" ] || fail "swiftapp printed '$out'"
  else
    echo "skipped: running app, modapp and swiftapp: this host does not run x86_64 code with a runtime at $RUN_LIB"
  fi

  echo "-- incrementalHeader: one build after Greeter's generated header changes recompiles app against it ($B)"
  sed 's/case calm = 1/case calm = 2/' "$S/Greeter/Greeter.swift" > "$T/Greeter.swift" && cp "$T/Greeter.swift" "$S/Greeter/Greeter.swift"
  shipyard-cmake --build "$B" > "$B.incr.log" 2>&1 || fail "could not rebuild: $(cat "$B.incr.log")"
  grep -q 'GRMoodCalm = 2' "$H" || fail "$H was not regenerated with GRMoodCalm = 2"
  grep -q 'app/main.m.o' "$B.incr.log" || fail "the rebuild did not recompile app/main.m against the new header: $(cat "$B.incr.log")"
  if [ "$(uname -m)" = x86_64 ] && [ -f "$RUN_LIB/libswiftCore.dylib" ]; then
    out="$(DYLD_LIBRARY_PATH="$RUN_LIB" "$B/app")" || fail "app failed: $out"
    [ "$(printf '%s\n' "$out" | sed -n 3p)" = "mood 2" ] || fail "after the rebuild, app's third line is not 'mood 2': $out"
  fi

  echo "-- parseAsLibrary: without PARSE_AS_LIBRARY, @main is refused ($B)"
  if shipyard-cmake --build "$B" --target swiftapp_toplevel > "$B.toplevel.log" 2>&1; then
    fail "linked swiftapp_toplevel, @main without -parse-as-library"
  fi
  grep -q "cannot be used in a module that contains top-level code" "$B.toplevel.log" \
    || fail "swiftapp_toplevel failed otherwise: $(cat "$B.toplevel.log")"
}

cases "$T/plain/src" "$T/plain/build"
echo "-- pathWithSpace"
cases "$T/a b/src" "$T/a b/build"

echo "-- nonMavericksSysrootRefused"
SDK113="$(sh "$TC/libexec/mavergreen-swift/fetch_sdk.sh" --arch arm64)" || fail "could not obtain the macOS 11.3 SDK"
if configure "$T/plain/src" "$T/sdk113" -G Ninja -DMavergreenSwift_DIR="$PKG" -DMavergreenSwift_PREFIX="$TC" \
     -DCMAKE_OSX_SYSROOT="$SDK113"; then
  fail "configured with CMAKE_OSX_SYSROOT=$SDK113: $(cat "$T/sdk113.log")"
fi
said "$T/sdk113.log" "MavergreenSwift: CMAKE_OSX_SYSROOT $SDK113 is not the Mac OS X 10.9 SDK" \
  || fail "refused the 11.3 SDK without the package's message: $(cat "$T/sdk113.log")"

echo "-- familyToolchainFile: under shipyard's toolchain file, whose SDK has no SDKSettings.json, Swift records SDK 10.9"
if [ -f "$FAMILY_TOOLCHAIN" ]; then
  # Its sysroot is the bare SDK, which the view does not name, so neither compiler gets the view here.
  shipyard-cmake -S "$T/plain/src" -B "$T/family" -G Ninja -DCMAKE_TOOLCHAIN_FILE="$FAMILY_TOOLCHAIN" \
    -DCMAKE_OBJC_COMPILER="$OBJC" -DCMAKE_C_COMPILER="$OBJC" -DMavergreenSwift_DIR="$PKG" -DMavergreenSwift_PREFIX="$TC" \
    -DCMAKE_Swift_FLAGS="-module-cache-path $T/module-cache" > "$T/family.log" 2>&1 \
    || fail "could not configure with $FAMILY_TOOLCHAIN: $(cat "$T/family.log")"
  shipyard-cmake --build "$T/family" --target Greeter > "$T/family.build.log" 2>&1 \
    || fail "could not build Greeter with $FAMILY_TOOLCHAIN: $(cat "$T/family.build.log")"
  p="$(macho_version "$T/family/Greeter.framework/Versions/A/Greeter")" || fail "could not read Greeter's load commands"
  [ "$p" = "10.9 10.9" ] || fail "under $FAMILY_TOOLCHAIN, Greeter's minOS and SDK are '$p', not '10.9 10.9'"

  echo "-- sdkrootIgnored: SDKROOT at build time, here the bare 10.9 SDK, does not change the SDK Swift records"
  BARE="$(sh "$TC/libexec/mavergreen-swift/fetch_sdk.sh")" || fail "could not obtain the bare Mac OS X 10.9 SDK"
  # A change to the code, so that Greeter is relinked: a touched file compiles to the same objects.
  printf '%s\n' 'extension Greeter { @objc public func sdkCheck() -> Int { 109 } }' >> "$T/plain/src/Greeter/Shout.swift"
  SDKROOT="$BARE" shipyard-cmake --build "$T/family" --target Greeter > "$T/sdkroot.log" 2>&1 \
    || fail "could not rebuild with SDKROOT=$BARE: $(cat "$T/sdkroot.log")"
  grep -q 'Linking Swift shared library' "$T/sdkroot.log" || fail "the rebuild did not relink Greeter: $(cat "$T/sdkroot.log")"
  p="$(macho_version "$T/family/Greeter.framework/Versions/A/Greeter")" || fail "could not read Greeter's load commands"
  [ "$p" = "10.9 10.9" ] || fail "with SDKROOT=$BARE at build time, Greeter's minOS and SDK are '$p', not '10.9 10.9'"
else
  echo "skipped: familyToolchainFile: no $FAMILY_TOOLCHAIN"
fi

echo "-- foundByPrefix"
if [ -f "$TC/share/cmake/MavergreenSwift/MavergreenSwiftConfig.cmake" ]; then
  configure "$T/plain/src" "$T/prefix" -G Ninja -DCMAKE_PREFIX_PATH="$TC" \
    || fail "CMAKE_PREFIX_PATH=$TC did not find the package: $(cat "$T/prefix.log")"
  grep -q "^CMAKE_Swift_COMPILER:[A-Z]*=$TC/bin/swiftc\$" "$T/prefix/CMakeCache.txt" \
    || fail "the package found by CMAKE_PREFIX_PATH chose another swiftc: $(grep CMAKE_Swift_COMPILER "$T/prefix/CMakeCache.txt")"
else
  echo "skipped: foundByPrefix: $TC holds no share/cmake/MavergreenSwift"
fi
echo "PASS"
