#!/bin/sh
# platform: macOS-only -- shipyard-cmake and ninja on a modern Mac (CI's build-cross) or on OS X 10.9; the fixtures link AppKit
#   usage: build-cmake-fixtures.sh <corpus dir> <toolchain prefix> <clang> <prefix>
#          Builds each <corpus dir>/cmake/<name>/ that holds a BEHAVIOURS file (a self-test fixture;
#          tests/cmake/sample, which has none, is cmake-module-test.sh's) through the toolchain's CMake package,
#          MavergreenSwift, and installs it into <prefix>: its programs into bin/, bin/<name>_fixture among them, and
#          its frameworks beside them. Each is configured with `shipyard-cmake -G Ninja
#          -DCMAKE_PREFIX_PATH=<toolchain prefix>`, <clang> (clang22's) as its C and Objective-C compiler, the SDK
#          (SDKROOT, else the toolchain's fetch_sdk.sh's, with the SDKSettings.json swiftc records the SDK by), 10.9 and
#          x86_64. Writes <prefix>/fixtures, the names built, one per line. SELFTEST_CMAKE_BUILD=<dir> keeps each build
#          directory, <dir>/<name>, so a second run reuses its downloads; unset, they are temporary.
#          Exit 1, saying which, when one does not configure, build or install, or installs no bin/<name>_fixture.
#          make-selftest.sh's SWIFTC= mode runs it; release.yml's build-cross runs it for vm-test's bundle
#          (selftest-support's cmake-fixtures.tar.gz), as the 10.9 guest has no shipyard-cmake or ninja.
set -eu
[ $# -eq 4 ] || { echo "usage: $0 <corpus dir> <toolchain prefix> <clang> <prefix>" >&2; exit 2; }
CORPUS="$1"; TCP="$2"; CLANG="$3"; PREFIX="$4"
[ -f "$TCP/share/cmake/MavergreenSwift/MavergreenSwiftConfig.cmake" ] \
  || { echo "build-cmake-fixtures: $TCP has no share/cmake/MavergreenSwift" >&2; exit 1; }
[ -x "$CLANG" ] || { echo "build-cmake-fixtures: no clang at $CLANG" >&2; exit 1; }
for t in shipyard-cmake ninja; do
  command -v "$t" >/dev/null 2>&1 || { echo "build-cmake-fixtures: no $t on PATH" >&2; exit 1; }
done
SDK="${SDKROOT:-}"
if [ -z "$SDK" ]; then
  SDK="$(MAVERICKS_SDK_SETTINGS_JSON=1 sh "$TCP/libexec/mavergreen-swift/fetch_sdk.sh")" \
    || { echo "build-cmake-fixtures: no Mac OS X 10.9 SDK (SDKROOT)" >&2; exit 1; }
fi
BR="${SELFTEST_CMAKE_BUILD:-}"
if [ -z "$BR" ]; then
  BR="$(mktemp -d "${TMPDIR:-/tmp}/build-cmake-fixtures.XXXXXX")"; trap 'rm -rf "$BR"' EXIT
fi
mkdir -p "$PREFIX/bin"; : > "$PREFIX/fixtures"
for d in "$CORPUS"/cmake/*/; do
  [ -f "$d/BEHAVIOURS" ] && [ -f "$d/CMakeLists.txt" ] || continue
  d="${d%/}"; n="${d##*/}"; bd="$BR/$n"; mkdir -p "$bd"
  shipyard-cmake -G Ninja -S "$d" -B "$bd" -DCMAKE_PREFIX_PATH="$TCP" \
    -DCMAKE_C_COMPILER="$CLANG" -DCMAKE_OBJC_COMPILER="$CLANG" -DCMAKE_OSX_SYSROOT="$SDK" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=10.9 -DCMAKE_OSX_ARCHITECTURES=x86_64 >&2 \
    || { echo "build-cmake-fixtures: $n did not configure" >&2; exit 1; }
  shipyard-cmake --build "$bd" >&2 || { echo "build-cmake-fixtures: $n did not build" >&2; exit 1; }
  shipyard-cmake --install "$bd" --prefix "$PREFIX" >&2 || { echo "build-cmake-fixtures: $n did not install" >&2; exit 1; }
  [ -f "$PREFIX/bin/${n}_fixture" ] && [ -x "$PREFIX/bin/${n}_fixture" ] \
    || { echo "build-cmake-fixtures: $n installed no bin/${n}_fixture" >&2; exit 1; }
  echo "$n" >> "$PREFIX/fixtures"
  echo "built: cmake fixture $n" >&2
done
