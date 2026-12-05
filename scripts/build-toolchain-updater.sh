#!/bin/sh
# platform: host-agnostic -- uses clang22 Mach-O tools and the Shipyard CMake toolchain
# usage: sh scripts/build-toolchain-updater.sh x86_64|arm64
set -eu

case "${1:-}:$#" in
  x86_64:1) product=swift-toolchain; payload=toolchain; deployment=10.9 ;;
  arm64:1) product=swift-toolchain-cross; payload=toolchain-cross; deployment=11.0 ;;
  *) echo "usage: $0 x86_64|arm64" >&2; exit 2 ;;
esac
arch="$1"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
. "$HERE/lib.sh"
. "$HERE/msc.sh"
CL="$(sh "$HERE/fetch-clang22.sh")"
export LIPO="$CL/bin/llvm-lipo" OTOOL="$CL/bin/llvm-otool" NM="$CL/bin/llvm-nm" STRINGS="$CL/bin/llvm-strings"
B="$SWIFT_BUILD/build/updater-$payload"
cd "$HERE"
shipyard_cmake -S . -B "$B" -G Ninja ${MavericksShipyard_DIR:+"-DMavericksShipyard_DIR=$MavericksShipyard_DIR"} \
  -DCMAKE_TOOLCHAIN_FILE="$SHIPYARD/../MavericksToolchain.cmake" -DSWIFT_UPDATER_PRODUCT="$product" \
  -DCMAKE_OBJC_COMPILER="$CL/bin/clang" -DCMAKE_OBJC_COMPILER_TARGET="$arch-apple-macos$deployment" \
  -DCMAKE_OBJC_FLAGS=--no-default-config "-DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld --ld-path=$CL/bin/ld64.lld"
shipyard_cmake --build "$B" --target "$product-updater"

U="$B/$product-updater.app/Contents/MacOS/$product-updater"
actual="$("$LIPO" -archs "$U" | awk '{$1=$1; print}')"
[ "$actual" = "$arch" ] || { echo "FAIL: $product updater is $actual, expected $arch" >&2; exit 1; }
loads="$("$OTOOL" -L "$U")"
printf '%s\n' "$loads"
! printf '%s\n' "$loads" | grep -q libswift ||
  { echo "FAIL: $product updater links a Swift runtime library" >&2; exit 1; }
MAVERICKS_ALLOW_ARCHS="$arch" sh scripts/guard.sh "$U"
