#!/bin/sh
# platform: host-agnostic
#   usage: stage-runtime.sh <built-lib-dir> <out-dir> <license-file> <notice-file>
#          Lays out the runtime .pkg's payload under <out-dir>: libswiftCore.dylib,
#          libswiftSwiftOnoneSupport.dylib, libswiftDarwin.dylib, libswiftObjectiveC.dylib, libswiftDispatch.dylib,
#          libswiftCoreFoundation.dylib, libswiftCoreGraphics.dylib, libswiftFoundation.dylib and libswiftAppKit.dylib (the
#          overlays every program importing Darwin, ObjectiveC, Dispatch, CoreFoundation, CoreGraphics, Foundation or
#          AppKit loads) and libswift_Concurrency.dylib (every program
#          that uses Concurrency loads it; swiftc imports _Concurrency implicitly) from <built-lib-dir> in
#          usr/local/mavergreen/swift-runtime/lib/swift/, with libswiftCompatibilitySpan.dylib beside them
#          as a link to libswiftCore.dylib, and <license-file> as
#          usr/local/mavergreen/swift-runtime/share/doc/LICENSE.txt, and <notice-file> beside it as NOTICE (it
#          names what the runtime holds besides Swift, Recaulk among them, whose license asks for its
#          notice in every copy). Only the dylibs: the swiftmodules ship in the toolchains.
#          The stdlib build also leaves libswift_Builtin_float.dylib in <built-lib-dir>; it is never staged (what
#          it exports, libswiftDarwin defines: build.sh's step 7 checks that), so no client links it.
#          <out-dir> persists between builds, so everything an earlier layout left under usr/ (and a stray LICENSE.txt at
#          the payload root) is removed first; <out-dir>/Library belongs to package.sh and is
#          left alone. Every entry it stages is 0755 (0644 for the license and notice), <out-dir> included, whatever
#          the host's umask: a pkg installs each mode as staged, the payload root's onto / itself.
set -eu
# platform: a Linux desktop's umask is 002, a Mac's 022; the pkg must not depend on which host staged it.
umask 022
[ $# -eq 4 ] || { echo "usage: stage-runtime.sh <built-lib-dir> <out-dir> <license-file> <notice-file>" >&2; exit 2; }
BUILT="$1"; OUT="$2"; LICENSE="$3"; NOTICE="$4"
. "$(dirname "$0")/outdir.sh"
refuse_root_outdir stage-runtime "$OUT"
# One list for the refusal and the copy. build.sh's SHIPPED_DYLIBS names the same ten by path, for its
# pre-flight; it reads them from two places, so it stays its own variable.
RUNTIME_DYLIBS="libswiftCore.dylib libswiftSwiftOnoneSupport.dylib libswiftDarwin.dylib libswiftObjectiveC.dylib libswiftDispatch.dylib libswift_Concurrency.dylib libswiftCoreFoundation.dylib libswiftCoreGraphics.dylib libswiftFoundation.dylib libswiftAppKit.dylib"
for lib in $RUNTIME_DYLIBS; do
  [ -f "$BUILT/$lib" ] || { echo "stage-runtime: $BUILT has no $lib" >&2; exit 1; }
done
[ -f "$LICENSE" ] || { echo "stage-runtime: no license at $LICENSE" >&2; exit 1; }
[ -f "$NOTICE" ] || { echo "stage-runtime: no notice at $NOTICE" >&2; exit 1; }

PREFIX="$OUT/usr/local/mavergreen/swift-runtime"
rm -rf "$OUT/usr" "$OUT/LICENSE.txt"
mkdir -p "$PREFIX/lib/swift" "$PREFIX/share/doc"
# <out-dir> persists between builds, so it may predate this umask.
chmod 755 "$OUT"
for lib in $RUNTIME_DYLIBS; do cp "$BUILT/$lib" "$PREFIX/lib/swift/"; done
# Core's $ld$previous sends the Span types' symbols to @rpath/libswiftCompatibilitySpan.dylib for a client
# below macOS 26, and compiler patch 0003 opens Span for 10.9 with the rest of the stdlib. On an older OS
# that library is a back-deployment copy of Span; beside a Core that has Span, as ours (6.4) does, it is
# Core itself, and upstream's stdlib install makes it a link (stdlib/public/core/CMakeLists.txt). 10.9's
# dyld loads the one Core through either name. spec: INGREDIENTS.md "The compiler's runtime table".
ln -s libswiftCore.dylib "$PREFIX/lib/swift/libswiftCompatibilitySpan.dylib"
cp "$LICENSE" "$PREFIX/share/doc/LICENSE.txt"
cp "$NOTICE" "$PREFIX/share/doc/NOTICE"
