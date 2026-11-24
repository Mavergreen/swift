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
#          staged toolchain --stdlib names), in lib/swift/apinotes,
#          the resource dir's apinotes the driver reads without a flag (skipped with the overlays under --overlays-optional);
#          the stamps of the SDK view AppKit was compiled through, swift-foundation and swift-appkit (build.sh's
#          $SWIFT_WORK/overlays/sdk-metadata/appkit/stamps, or the staged toolchain's lib/swift/sdk-view/stamps), each
#          `<name> <pins.env's RECAULK_VERSION> <sha256>`, in lib/swift/sdk-view/stamps, with lib/swift/sdk-view/modules.txt
#          beside them: one line per overlay compiled through an SDK view, `<module> <stamp>...`, the stamps it
#          was compiled against (under --overlays-optional, a missing stamp, or no overlay compiled through a view,
#          stages no lib/swift/sdk-view; a malformed stamp is refused all the same);
#          the swiftc and ld wrappers; shipyard's SDK fetcher and the two scripts it sources; clang's
#          clang.cfg and clang++.cfg; the CMake package MavergreenSwift (toolchain/cmake) in
#          share/cmake/MavergreenSwift, where find_package looks under a CMAKE_PREFIX_PATH entry. STAGE_HOST x86_64 (the default) is the native toolchain,
#          swift-toolchain; arm64 the cross toolchain, swift-toolchain-cross. Everything but what each
#          host's build makes itself (the three binaries, clang's headers, the helper outputs) is the same
#          bytes in both. <out-dir> persists between builds, so its usr/ is removed first;
#          <out-dir>/Library belongs to package-toolchain.sh and is left alone. A stdlib without an
#          overlay or without Concurrency is refused unless --overlays-optional (self-host.sh's pre toolchain only) says to
#          stage it without them.
#          Env: MAVERICKS_BUILD_ROOT, SWIFT_WORK, STAGE_HOST.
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
# spec: "The overlays" -- what a client's view must match: the stamps of the view AppKit was compiled through, which
#       holds the Foundation view's too (build.sh's step 5b), each naming the Recaulk release whose declarations
#       it shows, which is the one this toolchain carries. And which stamps each overlay was compiled against:
#       step 5b compiles CoreFoundation, CoreGraphics and Foundation through the swift-foundation view, and AppKit
#       through the swift-appkit view layered on it; the others through none. Under --overlays-optional a stdlib
#       without both stamps, or without any overlay compiled through a view, stages no lib/swift/sdk-view.
SDK_VIEW_MODULES="AppKit swift-foundation swift-appkit
CoreFoundation swift-foundation
CoreGraphics swift-foundation
Foundation swift-foundation"
if [ "$LAYOUT" = build ]; then _sv="$W/overlays/sdk-metadata/appkit/stamps"; else _sv="$STDLIB/sdk-view/stamps"; fi
STAMPS=""; _sv_miss=""
for _s in swift-foundation swift-appkit; do
  if [ ! -f "$_sv/$_s" ]; then
    if [ -n "$OVERLAYS_OPTIONAL" ]; then echo "stage-toolchain: no $_sv/$_s; --overlays-optional stages no lib/swift/sdk-view" >&2; _sv_miss=1; continue; fi
    echo "stage-toolchain: no $_sv/$_s -- run build.sh" >&2; exit 1
  fi
  if [ "$(wc -l < "$_sv/$_s" | tr -d ' ')" != 1 ] \
     || ! awk -v n="$_s" -v v="$RECAULK_VERSION" 'NF == 3 && $1 == n && $2 == v && length($3) == 64 && $3 !~ /[^0-9a-f]/ { ok = 1 } END { exit !ok }' "$_sv/$_s"; then
    echo "stage-toolchain: $_sv/$_s is not '$_s $RECAULK_VERSION <sha256>': $(cat "$_sv/$_s")" >&2; exit 1
  fi
  STAMPS="$STAMPS $_sv/$_s"
done
[ -z "$_sv_miss" ] || STAMPS=""
SDK_VIEW_STAGED="$(printf '%s\n' "$SDK_VIEW_MODULES" | while read -r _m _st; do case " $MODULES " in (*" $_m "*) printf '%s %s\n' "$_m" "$_st" ;; esac; done)"
[ -n "$SDK_VIEW_STAGED" ] || STAMPS=""

# spec: INGREDIENTS.md "Recaulk in every program" -- the toolchain carries the Recaulk release pins.env
#       names, the one the runtime's subsets come from, so both toolchains link the same bytes into every
#       program; its pkg's mavergreen.plist says which release a prefix is.
if [ -z "$RECAULK" ]; then
  RECAULK="$(sh "$HERE/fetch-recaulk.sh")" || { echo "stage-toolchain: could not fetch Recaulk $RECAULK_VERSION" >&2; exit 1; }
fi
for f in lib/librecaulk.a share/recaulk/notices.tsv mavergreen.plist include/recaulk/dispatch/dispatch.h include/recaulk/pthread/qos.h; do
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
# shellcheck disable=SC2086  # space-free paths: lib.sh refuses a build root with whitespace
if [ -n "$APINOTES" ]; then mkdir -p "$P/lib/swift/apinotes" && cp $APINOTES "$P/lib/swift/apinotes/"; fi
if [ -n "$STAMPS" ]; then
  mkdir -p "$P/lib/swift/sdk-view/stamps"
  # shellcheck disable=SC2086  # space-free paths: lib.sh refuses a build root with whitespace
  cp $STAMPS "$P/lib/swift/sdk-view/stamps/"
  printf '%s\n' "$SDK_VIEW_STAGED" > "$P/lib/swift/sdk-view/modules.txt"
fi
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
