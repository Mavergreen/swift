#!/bin/sh
# platform: host-agnostic
#   usage: [STAGE_HOST=x86_64|arm64] stage-toolchain.sh [--overlays-optional] [--frontend <dir>] [--stdlib <dir>] [--builtins <file>] [--recaulk <prefix>] <out-dir>
#          Lays out a toolchain .pkg's payload under <out-dir>/usr/local/mavergreen/<product> from this
#          build: build-toolchain.sh --host $STAGE_HOST's lld, clang and clang's headers, and its compiler
#          and helper outputs (--frontend: the swift build dir holding bin/swift-frontend and
#          share/swift, default $SWIFT_WORK/<host's swift dir>); the stdlib, and the Darwin, ObjectiveC, Dispatch,
#          CoreFoundation, CoreGraphics, Foundation and AppKit overlays' and _Concurrency's modules and dylibs beside it (_Concurrency's with _Builtin_float's module, whose
#          dylib ships nowhere) (--stdlib: a stdlib build's lib/swift, default build.sh's $SWIFT_WORK/stdlib-build/lib/swift, or a staged toolchain's
#          lib/swift: CI's build job takes the cross toolchain pkg's, self-host.sh a stage's); compiler-rt's
#          builtins (--builtins, default build-builtins.sh's archive), where that clang looks for them;
#          Recaulk's librecaulk.a and its notices.tsv (--recaulk: a Recaulk prefix, default the one
#          fetch-recaulk.sh prints), in lib/recaulk with its VERSION, which must be pins.env's
#          RECAULK_VERSION (the ld wrapper links that archive into every program swiftc links); its
#          include/recaulk/dispatch/dispatch.h and pthread/qos.h, with toolchain/Dispatch.modulemap and the same
#          VERSION, in lib/swift/recaulk-importer (what the swiftc wrapper's VFS overlay shows the clang
#          importer, instead of the SDK's Dispatch module map alone); Dispatch.apinotes, Foundation.apinotes,
#          CoreGraphics.apinotes and AppKit.apinotes, overlay-sources.sh's patched copies ($SWIFT_WORK/overlays/src/apinotes, or the
#          staged toolchain --stdlib names), in lib/swift/apinotes; its bin/recaulk-materialize and
#          share/sdk-metadata/recipes.json and profiles.json, in lib/swift/sdk-view at those same relative paths,
#          with swift-foundation.stamp and swift-appkit.stamp, the line `recaulk-materialize --print-stamp --profile
#          <profile>` prints for them (what the swiftc wrapper materializes every program's SDK view with, and holds that
#          view to; no SDK bytes are staged), and modules.txt: one line per staged overlay build.sh compiles against
#          an SDK view, `<module> <profile>...`, the profiles of the views it was compiled against,
#          the resource dir's apinotes the driver reads without a flag (skipped with the overlays under --overlays-optional);
#          the swiftc and ld wrappers; shipyard's SDK fetcher and the two scripts it sources; clang's
#          clang.cfg and clang++.cfg; the CMake package MavergreenSwift (toolchain/cmake) in
#          share/cmake/MavergreenSwift, where find_package looks under a CMAKE_PREFIX_PATH entry. STAGE_HOST x86_64 (the default) is the native toolchain,
#          swift-toolchain; arm64 the cross toolchain, swift-toolchain-cross. Everything but what each
#          host's build makes itself (the three binaries, clang's headers, the helper outputs) is the same
#          bytes in both. <out-dir> persists between builds, so its usr/ is removed first;
#          <out-dir>/Library belongs to package-toolchain.sh and is left alone. A stdlib without an
#          overlay or without Concurrency is refused unless --overlays-optional (self-host.sh's pre toolchain only) says to
#          stage it without them. libswiftCore, libswiftSwiftOnoneSupport and libswift_Concurrency are staged
#          with the rpath that reaches the installed libcxx22 from lib/swift/macosx (lib.sh's
#          libcxx_rpath_retarget), which makes them differ from the runtime pkg's copies in that one string.
#          Env: MAVERICKS_BUILD_ROOT, SWIFT_WORK, STAGE_HOST, MAVERICKS_MODE, OTOOL, PERL.
set -eu
usage() { echo "usage: [STAGE_HOST=x86_64|arm64] stage-toolchain.sh [--overlays-optional] [--frontend <dir>] [--stdlib <dir>] [--builtins <file>] [--recaulk <prefix>] <out-dir>" >&2; exit 2; }
FRONTEND=""; STDLIB=""; BUILTINS=""; RECAULK=""; OVERLAYS_OPTIONAL=""
while [ $# -gt 1 ]; do
  case "$1" in
    --overlays-optional) OVERLAYS_OPTIONAL=1; shift ;;
    --frontend) FRONTEND="$2"; shift 2 ;;
    --stdlib) STDLIB="$2"; shift 2 ;;
    --builtins) BUILTINS="$2"; shift 2 ;;
    --recaulk) RECAULK="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ $# -eq 1 ] || usage
OUT="$1"
case "$OUT" in --*) usage ;; esac
HERE="$(cd "$(dirname "$0")/.." && pwd)"
. "$HERE/scripts/outdir.sh"
refuse_root_outdir stage-toolchain "$OUT"
. "$HERE/pins.env"   # -> $RECAULK_VERSION
. "$HERE/lib.sh"     # -> $SWIFT_BUILD, clang_resource_include, toolchain_host_select, stdlib_layout, recaulk_importer_layout
toolchain_host_select "${STAGE_HOST:-x86_64}" || exit 2
. "$HERE/msc.sh"     # -> $SHIPYARD (fetch_sdk.sh, mavericks_fetch.sh, sdk-pins.sh)
W="${SWIFT_WORK:-$SWIFT_BUILD/work}"
LB="$W/$TH_LLVM"; SB="${FRONTEND:-$W/$TH_SWIFT}"
STDLIB="${STDLIB:-$W/stdlib-build/lib/swift}"
BUILTINS="${BUILTINS:-$W/builtins-x86/lib/darwin/libclang_rt.osx.a}"
# A reused build root keeps the previous LLVM major's resource dir beside the new one; picking either
# silently could ship the wrong clang headers, so none, or more than one, is refused, named.
CLANG_INC="$(clang_resource_include "$LB")" || { echo "stage-toolchain: run build-toolchain.sh --host ${STAGE_HOST:-x86_64}" >&2; exit 1; }
for f in "$SB/bin/swift-frontend" "$LB/bin/lld" "$LB/bin/clang" "$LB/bin/dsymutil" "$BUILTINS" "$SB/share/swift/compatibility-symbols" \
         "$W/llvm-project/llvm/LICENSE.TXT" "$SHIPYARD/sdk-pins.sh"; do
  [ -e "$f" ] || { echo "stage-toolchain: missing $f -- run build-builtins.sh, build.sh and build-toolchain.sh --host ${STAGE_HOST:-x86_64}" >&2; exit 1; }
done
# A stdlib build keeps its dylibs in macosx/x86_64/, a staged toolchain in macosx/ (lib.sh).
LAYOUT="$(stdlib_layout "$STDLIB")" || { echo "stage-toolchain: $STDLIB is no stdlib -- run build.sh, or name one with --stdlib" >&2; exit 1; }
if [ "$LAYOUT" = build ]; then DYLIBS="$STDLIB/macosx/x86_64"; else DYLIBS="$STDLIB/macosx"; fi
# The overlays' API notes: overlay-sources.sh's patched copies in a build root; a staged toolchain's own beside its
# stdlib. Each is wanted, as its overlay is; --overlays-optional stages those it finds.
if [ "$LAYOUT" = build ]; then _an="$W/overlays/src/apinotes"; else _an="$STDLIB/apinotes"; fi
APINOTES=""
for _a in Dispatch Foundation CoreGraphics AppKit; do
  if [ -f "$_an/$_a.apinotes" ]; then APINOTES="$APINOTES $_an/$_a.apinotes"
  elif [ -n "$OVERLAYS_OPTIONAL" ]; then echo "stage-toolchain: no $_an/$_a.apinotes; --overlays-optional stages without" >&2
  else echo "stage-toolchain: no $_an/$_a.apinotes -- run build.sh" >&2; exit 1; fi
done
# The Darwin, ObjectiveC, Dispatch, CoreFoundation, CoreGraphics, Foundation and AppKit overlays (step 5b of build.sh) and _Concurrency (step 5): a module and a dylib each, in the
# same two places, and _Concurrency's _Builtin_float module beside it, with no dylib (it re-exports symbols
# libswiftDarwin defines, so nothing links it). Each is wanted whole. --overlays-optional stages those it finds
# and skips the rest: self-host.sh's pre toolchain, whose stdlib (a seed's from before the overlays, 6.4.1-mavericks.8
# say) only makes the stage's compiler run, since build.sh compiles the overlays against the stdlib it builds. A
# toolchain that ships or is compared never passes it.
MODULES=""; LIBS_STAGED=""
for o in Darwin ObjectiveC Dispatch CoreFoundation CoreGraphics Foundation AppKit _Concurrency _Builtin_float; do
  case "$o" in
    _Builtin_float) lib="" ;;
    _Concurrency) lib="libswift_Concurrency.dylib" ;;
    *) lib="libswift$o.dylib" ;;
  esac
  if [ -f "$STDLIB/macosx/$o.swiftmodule/x86_64-apple-macos.swiftmodule" ] && { [ -z "$lib" ] || [ -f "$DYLIBS/$lib" ]; }; then
    MODULES="$MODULES $o"; LIBS_STAGED="$LIBS_STAGED $lib"
  elif [ -n "$OVERLAYS_OPTIONAL" ]; then
    echo "stage-toolchain: $STDLIB has no $o; --overlays-optional stages it without" >&2
  else
    echo "stage-toolchain: $STDLIB has no $o.swiftmodule${lib:+ and $lib} -- run build.sh" >&2; exit 1
  fi
done
# spec: "The overlays" -- which views each overlay was compiled against: build.sh's step 5b compiles every overlay
#       but AppKit against the swift-foundation view, and AppKit against the swift-appkit view layered on it;
#       _Concurrency, built with the stdlib, against none.
SDK_VIEW_MODULES="AppKit swift-foundation swift-appkit
CoreFoundation swift-foundation
CoreGraphics swift-foundation
Darwin swift-foundation
Dispatch swift-foundation
Foundation swift-foundation
ObjectiveC swift-foundation"
SDK_VIEW_STAGED="$(printf '%s\n' "$SDK_VIEW_MODULES" | while read -r _m _st; do case " $MODULES " in (*" $_m "*) printf '%s %s\n' "$_m" "$_st" ;; esac; done)"

# spec: INGREDIENTS.md "One C++ runtime" -- the stdlib's C++ dylibs reach libcxx22 by @rpath, through an
#       rpath made for the runtime pkg's lib/swift; the toolchain's lib/swift/macosx is one directory deeper,
#       so the copies staged here take lib.sh's LIBCXX_RPATH_TOOLCHAIN (libcxx_rpath_retarget). They are read
#       with mavericks-clang-22's llvm-otool on both hosts (OTOOL names another): 10.9 has no otool without
#       the Command Line Tools.
if [ -z "${OTOOL:-}" ]; then
  # clang22_prefix's argument names a clang22 product variant (cross or native), not the build mode.
  _mode="${MAVERICKS_MODE:-$(sh "$SHIPYARD/mavericks_mode.sh")}"
  case "$_mode" in mavericks) _c22=native ;; *) _c22=cross ;; esac
  C22="$(clang22_prefix "$_c22" "$HERE")" \
    || { echo "stage-toolchain: no usable mavericks-clang-22, whose llvm-otool reads the stdlib's dylibs" >&2; exit 1; }
  OTOOL="$C22/bin/llvm-otool"
fi
export OTOOL
DYLDINFO=""   # macho_rpaths reads with OTOOL

# spec: INGREDIENTS.md "Recaulk in every program" -- the toolchain carries the Recaulk release pins.env
#       names, the one the runtime's subsets come from, so both toolchains link the same bytes into every
#       program; its pkg's mavergreen.plist says which release a prefix is.
if [ -z "$RECAULK" ]; then
  RECAULK="$(sh "$HERE/fetch-recaulk.sh")" || { echo "stage-toolchain: could not fetch Recaulk $RECAULK_VERSION" >&2; exit 1; }
fi
for f in lib/librecaulk.a share/recaulk/notices.tsv mavergreen.plist include/recaulk/dispatch/dispatch.h include/recaulk/pthread/qos.h \
         bin/recaulk-materialize share/sdk-metadata/recipes.json share/sdk-metadata/profiles.json; do
  [ -f "$RECAULK/$f" ] || { echo "stage-toolchain: no $RECAULK/$f -- is $RECAULK a Recaulk prefix?" >&2; exit 1; }
done
RK_V="$(sed -n '/<key>version<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$RECAULK/mavergreen.plist")"
[ "$RK_V" = "$RECAULK_VERSION" ] || {
  echo "stage-toolchain: $RECAULK is Recaulk ${RK_V:-of no version}, not pins.env's $RECAULK_VERSION" >&2; exit 1; }

P="$OUT/usr/local/mavergreen/$TH_PRODUCT"
rm -rf "$OUT/usr"
CLANG_V="$(basename "$(dirname "$CLANG_INC")")"
mkdir -p "$P/bin" "$P/libexec/mavergreen-swift" "$P/lib/swift/macosx" "$P/lib/clang/$CLANG_V/lib/darwin" "$P/lib/recaulk" \
  "$P/share/swift/diagnostics" "$P/share/doc"
cp "$SB/bin/swift-frontend" "$P/bin/swift-frontend"
cp "$LB/bin/lld" "$P/bin/ld64.lld"
cp "$LB/bin/clang" "$P/bin/clang"
# platform: swiftc -g links an executable through dsymutil, which the driver looks for beside swift-frontend
#           before xcrun; 10.9 without the Command Line Tools has none, so without this copy -g fails there.
cp "$LB/bin/dsymutil" "$P/bin/dsymutil"
ln -s clang "$P/bin/clang++"
# clang loads <driver>.cfg from its own bin/: clang.cfg for clang, clang++.cfg for clang++ (toolchain/clang.cfg).
cp "$HERE/toolchain/clang.cfg" "$P/bin/clang.cfg"
cp "$HERE/toolchain/clang.cfg" "$P/bin/clang++.cfg"
cp "$HERE/toolchain/swiftc" "$P/bin/swiftc"
cp "$HERE/toolchain/ld" "$P/libexec/mavergreen-swift/ld"
chmod 755 "$P/bin/swiftc" "$P/libexec/mavergreen-swift/ld"
cp "$SHIPYARD/fetch_sdk.sh" "$SHIPYARD/mavericks_fetch.sh" "$SHIPYARD/sdk-pins.sh" "$P/libexec/mavergreen-swift/"
cp -R "$STDLIB/macosx/Swift.swiftmodule" "$STDLIB/macosx/SwiftOnoneSupport.swiftmodule" "$P/lib/swift/macosx/"
cp "$STDLIB/macosx/layouts-x86_64.yaml" "$DYLIBS/libswiftCore.dylib" "$DYLIBS/libswiftSwiftOnoneSupport.dylib" "$P/lib/swift/macosx/"
for o in $MODULES; do cp -R "$STDLIB/macosx/$o.swiftmodule" "$P/lib/swift/macosx/"; done
for lib in $LIBS_STAGED; do cp "$DYLIBS/$lib" "$P/lib/swift/macosx/"; done
# The C++ dylibs' rpath moves to the toolchain's (above). One that loads @rpath/libc++.1.dylib through any
# other rpath is refused; one that names libcxx22 by its absolute path, as releases before
# 22.1.8-mavericks.28's did, is staged as it is only under --overlays-optional (self-host.sh's pre toolchain,
# from a seed: it runs, and never ships).
for lib in libswiftCore.dylib libswiftSwiftOnoneSupport.dylib libswift_Concurrency.dylib; do
  f="$P/lib/swift/macosx/$lib"
  [ -f "$f" ] || continue   # Concurrency, under --overlays-optional
  libcxx_rpath_retarget "$f" || exit 1
  deps="$("$OTOOL" -L "$f")" || { echo "stage-toolchain: could not list $f's libraries" >&2; exit 1; }
  if printf '%s\n' "$deps" | grep -q '^[[:space:]]*@rpath/libc++\.1\.dylib '; then
    libcxx_link_check "$f" "$LIBCXX_RPATH_TOOLCHAIN" || { echo "stage-toolchain: $f cannot reach libcxx22 from $P/lib/swift/macosx" >&2; exit 1; }
  elif [ -z "$OVERLAYS_OPTIONAL" ]; then
    libcxx_link_check "$f" "" || { echo "stage-toolchain: $f is an earlier release's; only --overlays-optional stages it" >&2; exit 1; }
  fi
done
cp -R "$STDLIB/shims" "$P/lib/swift/shims"
# clang finds its resource headers at <bin>/../lib/clang/<v>; Swift at lib/swift/clang, as in swift.org toolchains.
cp -R "$CLANG_INC" "$P/lib/clang/$CLANG_V/include"
# ...and its builtins at <resource dir>/lib/darwin, where clang's driver looks (so C's @available links),
# and where swiftc's does, through lib/swift/clang, linking it into every program as swift.org's does.
# build.sh on OS X 10.9 links the runtime with these same bytes.
cp "$BUILTINS" "$P/lib/clang/$CLANG_V/lib/darwin/libclang_rt.osx.a"
ln -s "../clang/$CLANG_V" "$P/lib/swift/clang"
# Where libexec/mavergreen-swift/ld finds the archive; notices.tsv beside it names the members whose
# licence asks a program's author for a notice (NOTICE, "Recaulk in every program").
cp "$RECAULK/lib/librecaulk.a" "$P/lib/recaulk/librecaulk.a"
cp "$RECAULK/share/recaulk/notices.tsv" "$P/lib/recaulk/notices.tsv"
echo "$RK_V" > "$P/lib/recaulk/VERSION"
recaulk_importer_layout "$RECAULK" "$HERE/toolchain/Dispatch.modulemap" "$RK_V" "$P/lib/swift/recaulk-importer" \
  || { echo "stage-toolchain: could not lay out $P/lib/swift/recaulk-importer" >&2; exit 1; }
# spec: "The overlays" -- every program sees the SDK view the overlays were built with: Recaulk's profiles of these
#       names over the user's own 10.9 SDK, which the swiftc wrapper materializes with this copy of Recaulk's tool
#       and data (never an installed Recaulk, whose release could differ), and holds to the stamps written here.
mkdir -p "$P/lib/swift/sdk-view/bin" "$P/lib/swift/sdk-view/share/sdk-metadata"
SV="$(cd "$P/lib/swift/sdk-view" && pwd -P)"   # absolute: the tool refuses relative --recipes and --profiles
cp "$RECAULK/bin/recaulk-materialize" "$SV/bin/recaulk-materialize"
cp "$RECAULK/share/sdk-metadata/recipes.json" "$RECAULK/share/sdk-metadata/profiles.json" "$SV/share/sdk-metadata/"
chmod 755 "$SV/bin/recaulk-materialize"
for SDK_VIEW_PROFILE in swift-foundation swift-appkit; do
  "$SV/bin/recaulk-materialize" --print-stamp --profile "$SDK_VIEW_PROFILE" --recipes "$SV/share/sdk-metadata/recipes.json" \
    --profiles "$SV/share/sdk-metadata/profiles.json" > "$SV/$SDK_VIEW_PROFILE.stamp" && [ -s "$SV/$SDK_VIEW_PROFILE.stamp" ] \
    || { echo "stage-toolchain: $SV/bin/recaulk-materialize printed no stamp for the profile $SDK_VIEW_PROFILE" >&2; exit 1; }
done
[ -z "$SDK_VIEW_STAGED" ] || printf '%s\n' "$SDK_VIEW_STAGED" > "$SV/modules.txt"
# shellcheck disable=SC2086  # space-free paths: lib.sh refuses a build root with whitespace
if [ -n "$APINOTES" ]; then mkdir -p "$P/lib/swift/apinotes" && cp $APINOTES "$P/lib/swift/apinotes/"; fi
cp "$SB/share/swift/compatibility-symbols" "$P/share/swift/"
for f in "$SB"/share/swift/diagnostics/*.db "$SB"/share/swift/diagnostics/*.strings \
         "$SB"/share/swift/diagnostics/*.yaml; do
  if [ -f "$f" ]; then cp "$f" "$P/share/swift/diagnostics/"; fi
done
mkdir -p "$P/share/cmake/MavergreenSwift"
cp "$HERE/toolchain/cmake/MavergreenSwiftConfig.cmake" "$HERE/toolchain/cmake/MavergreenSwiftConfigVersion.cmake" \
  "$P/share/cmake/MavergreenSwift/"
cp "$HERE/LICENSE" "$P/share/doc/LICENSE.txt"
cp "$W/llvm-project/llvm/LICENSE.TXT" "$P/share/doc/LICENSE-LLVM.txt"
cp "$HERE/NOTICE" "$P/share/doc/NOTICE"
