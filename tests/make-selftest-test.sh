#!/bin/sh
# platform: macOS-only -- xcrun finds dyld_info, which reads the built Mach-O binaries
# usage: sh tests/make-selftest-test.sh
#   Builds the self-test bundle with the toolchain build.sh expanded, and checks every binary is
#   x86_64 / minOS 10.9, records the 10.9 SDK, links its libswift* only by @rpath (the stdlib build's,
#   never an SDK's /usr/lib/swift), and has exactly one rpath: the runtime prefix. Every tests/*.swift
#   must compile there, the overlays' tests included, but those whose first line says they need this
#   repo's compiler (compiler patch 0003), or that skip themselves (`// selftest: skip: <reason>`), which must
#   be skipped; a test with a leading `// selftest: also -swift-version 6` line must have its -swift6 and
#   -swift6-Onone builds checked the same. Each tests/objc/<dir>/ must give bin/lib<dir>.dylib (minOS and SDK
#   10.9, libswiftCore by @rpath, the prefix its one rpath) and bin/objc_<dir>-<variant> for the six variants
#   (minOS and SDK 10.9, the library by @rpath, rpaths @loader_path/. then the prefix). SKIP when build.sh has not run.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
: "${MAVERICKS_BUILD_ROOT:=${TMPDIR:-/tmp}/mm-build}"
TC="$MAVERICKS_BUILD_ROOT/swift/work/toolchain/usr"
[ -x "$TC/bin/swiftc" ] || { echo "no toolchain at $TC (run build.sh) -- skipping"; exit 77; }
[ -f "$MAVERICKS_BUILD_ROOT/swift/work/stdlib-build/lib/swift/macosx/x86_64/libswiftCore.dylib" ] \
  || { echo "no stdlib build under $MAVERICKS_BUILD_ROOT (run build.sh) -- skipping"; exit 77; }
DI="$(xcrun -f dyld_info)"

T="$(mktemp -d "${TMPDIR:-/tmp}/make-selftest.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

PREFIX=/opt/example-runtime-prefix
tarball="$(DIST="$T/dist" SWIFT_RUNTIME_PREFIX="$PREFIX" sh "$REPO/make-selftest.sh" | tail -1)"
[ -f "$tarball" ] || fail "make-selftest.sh did not print an existing tarball (got '$tarball')"

# 10.9's libarchive 2.8.3 chokes on the pax xattr headers a modern host's bsdtar writes (e.g.
# com.apple.provenance), and on the AppleDouble ._ sidecar members it emits for a resource fork:
# `tar -tzf` there prints "Ignoring malformed pax extended attribute" and exits 1. Neither may
# appear in the archive make-selftest.sh builds.
if gzip -dc "$tarball" | grep -aq 'LIBARCHIVE\.xattr\.\|SCHILY\.xattr\.'; then
  fail "tarball carries a pax xattr header 10.9's libarchive 2.8.3 cannot parse"
fi
if tar -tzf "$tarball" | grep -q '/\._'; then
  fail "tarball carries an AppleDouble ._ member"
fi

tar -xzf "$tarball" -C "$T"
B="$T/swift-runtime-selftest"
[ -f "$B/run-selftest.sh" ] || fail "bundle has no run-selftest.sh"
cmp -s "$B/run-selftest.sh" "$REPO/tests/run-selftest.sh" || fail "bundled run-selftest.sh differs from tests/"

for src in "$REPO"/tests/*.swift; do
  n="$(basename "$src" .swift)"
  case "$(sed -n 1p "$src")" in
    "// selftest: needs this repo's compiler"*)
      [ ! -e "$B/bin/$n" ] && [ ! -e "$B/bin/$n-Onone" ] && [ ! -e "$B/bin/$n-swift6" ] && [ ! -e "$B/bin/$n-swift6-Onone" ] || fail "built $n, which needs this repo's compiler"
      continue ;;
    "// selftest: skip: "*)
      [ ! -e "$B/bin/$n" ] && [ ! -e "$B/bin/$n-Onone" ] && [ ! -e "$B/bin/$n-swift6" ] && [ ! -e "$B/bin/$n-swift6-Onone" ] || fail "built $n, whose first line skips it"
      continue ;;
  esac
  bins="$B/bin/$n $B/bin/$n-Onone"
  # a leading `// selftest: also -swift-version 6` line makes two more
  if [ -n "$(sed -n '/^\/\//!q; s/^\/\/ selftest: also //p' "$src")" ]; then bins="$bins $B/bin/$n-swift6 $B/bin/$n-swift6-Onone"; fi
  for bin in $bins; do
    [ -x "$bin" ] || fail "missing $bin"
    plat="$("$DI" -platform "$bin")" || fail "dyld_info -platform $bin"
    printf '%s\n' "$plat" | awk 'NR==4{ if ($2 != "10.9" || $3 != "10.9") exit 1 }' || fail "$bin is not minOS 10.9 and SDK 10.9: $plat"
    libs="$("$DI" -linked_dylibs "$bin" | tail -n +3 | awk '{ print $NF }')" || fail "dyld_info -linked_dylibs $bin"
    printf '%s\n' "$libs" | grep -qx '@rpath/libswiftCore.dylib' || fail "$bin does not link @rpath/libswiftCore.dylib: $libs"
    if printf '%s\n' "$libs" | grep 'libswift' | grep -v '^@rpath/'; then fail "$bin links a libswift* not by @rpath (listed above)"; fi
    rpaths="$("$DI" -rpaths "$bin" | tail -n +3 | sed 's/^ *//')" || fail "dyld_info -rpaths $bin"
    [ "$rpaths" = "$PREFIX/lib/swift" ] || fail "$bin rpaths are '$rpaths', wanted only $PREFIX/lib/swift"
  done
done

# Each tests/objc/<dir>/: lib<dir>.dylib, from its Swift, and objc_<dir>-<variant>, its main.m built six ways,
# which links that dylib by @rpath and finds it beside itself (@loader_path/.), and the runtime at the prefix.
[ -n "$(ls "$REPO/tests/objc")" ] || fail "no tests/objc/<dir>/"
for d in "$REPO"/tests/objc/*/; do
  n="$(basename "$d")"; lib="$B/bin/lib$n.dylib"
  [ -f "$lib" ] || fail "missing $lib"
  for bin in "$lib" "$B/bin/objc_$n-mrc" "$B/bin/objc_$n-arc" "$B/bin/objc_$n-mrc-modules" "$B/bin/objc_$n-arc-modules" \
             "$B/bin/objc_$n-objcxx" "$B/bin/objc_$n-objcxx-modules"; do
    [ "$bin" = "$lib" ] || [ -x "$bin" ] || fail "missing $bin"
    plat="$("$DI" -platform "$bin")" || fail "dyld_info -platform $bin"
    printf '%s\n' "$plat" | awk 'NR==4{ if ($2 != "10.9" || $3 != "10.9") exit 1 }' || fail "$bin is not minOS 10.9 and SDK 10.9: $plat"
    libs="$("$DI" -linked_dylibs "$bin" | tail -n +3 | awk '{ print $NF }')" || fail "dyld_info -linked_dylibs $bin"
    rpaths="$("$DI" -rpaths "$bin" | tail -n +3 | sed 's/^ *//' | tr '\n' ' ')" || fail "dyld_info -rpaths $bin"
    if [ "$bin" = "$lib" ]; then
      printf '%s\n' "$libs" | grep -qx '@rpath/libswiftCore.dylib' || fail "$bin does not link @rpath/libswiftCore.dylib: $libs"
      [ "$rpaths" = "$PREFIX/lib/swift " ] || fail "$bin rpaths are '$rpaths', wanted only $PREFIX/lib/swift"
    else
      printf '%s\n' "$libs" | grep -qx "@rpath/lib$n.dylib" || fail "$bin does not link @rpath/lib$n.dylib: $libs"
      [ "$rpaths" = "@loader_path/. $PREFIX/lib/swift " ] || fail "$bin rpaths are '$rpaths', wanted @loader_path/., then $PREFIX/lib/swift"
    fi
    if printf '%s\n' "$libs" | grep 'libswift' | grep -v '^@rpath/'; then fail "$bin links a libswift* not by @rpath (listed above)"; fi
  done
done
echo "PASS"
