#!/bin/sh
# platform: macOS-only -- the build root's swiftc, the cached 10.9 SDK and Recaulk's release
# usage: sh tests/sdk-view-test.sh
#   The two SDK views build.sh's step 5b makes with Recaulk's recaulk-materialize. First, in any checkout:
#   build.sh names each profile once, swift-foundation and swift-appkit, and copies no recipe id; every overlay
#   but AppKit is compiled against the swift-foundation view, and AppKit alone, by build_overlay --view, against the
#   swift-appkit one. lib.sh's sdk_view_layered, on fixtures written as recaulk-materialize writes overlay.json
#   (each header named under the SDK the view was made from and under the view's own sdk/<name>.sdk): a view
#   layered on another names every header the other names, onto the same bytes, and beyond them only AppKit's;
#   one that lacks a header, maps it onto other bytes, or names a header outside AppKit.framework the other does
#   not, is refused, naming the header, and so is an inner view that names none. With pins.env's Recaulk fetched,
#   its swift-appkit profile names every recipe its swift-foundation profile does (by --print-stamp's ids).
#   lib.sh's clang_cxx_modules_off accepts a clang (or a link to one) whose clang.cfg beside its real path passes
#   -fno-cxx-modules, and refuses, naming clang22 22.1.8-mavericks.28 or newer, one whose clang.cfg does not (in a
#   comment, or as a longer flag, does not count), a link into such a clang's directory, one with no clang.cfg, and
#   no clang at all.
#   Then, in a build root that has run step 5b: overlays/sdk-view (swift-foundation) and
#   overlays/sdk-view-appkit (swift-appkit): the AppKit view is layered on the Foundation one; each view's
#   stamp.json names its profile and pins.env's Recaulk; and, through the AppKit view and the overlays' laid-out API
#   notes, AppKit's option sets and enums take the Swift names later SDKs give them, nested in their classes
#   (NSView.AutoresizingMask.width, NSFontDescriptor.SymbolicTraits.monoSpace, NSWindow.StyleMask.resizable, ...),
#   which the Foundation view, lacking those types, does not give, and NSApplication.shared is a class property; and
#   with clang22 (CLANG22_PREFIX, else mavericks-clang-22's pkg), Objective-C++ that imports Cocoa compiles through
#   the AppKit view, with and without modules, as make-selftest.sh's objcxx and objcxx-modules callers do, and a
#   clang22 whose clang.cfg leaves C++ modules on fails it. That part SKIPs (77) without such a build root.
#   Env: MAVERICKS_BUILD_ROOT, SWIFT_WORK, CLANG22_PREFIX.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$REPO/lib.sh"     # -> $SWIFT_BUILD, sdk_view_layered, recaulk_vfs_yaml
. "$REPO/pins.env"   # -> $RECAULK_VERSION
T="$(mktemp -d "${TMPDIR:-/tmp}/sdk-view.XXXXXX")"
trap 'rm -rf "$T"' EXIT

echo "-- build.sh names each profile once, by one name, and copies no recipe id"
[ "$(grep -c '^SDK_VIEW_PROFILE="swift-foundation"$' "$REPO/build.sh")" -eq 1 ] \
  || fail "build.sh does not set SDK_VIEW_PROFILE=\"swift-foundation\" exactly once"
[ "$(grep -v '^ *#' "$REPO/build.sh" | grep -c 'swift-foundation')" -eq 1 ] || fail "build.sh's code names swift-foundation more than once"
[ "$(grep -c '^APPKIT_SDK_VIEW_PROFILE="swift-appkit"$' "$REPO/build.sh")" -eq 1 ] \
  || fail "build.sh does not set APPKIT_SDK_VIEW_PROFILE=\"swift-appkit\" exactly once"
[ "$(grep -v '^ *#' "$REPO/build.sh" | grep -c 'swift-appkit')" -eq 1 ] || fail "build.sh's code names swift-appkit more than once"
grep -nE '(foundation|appkit|objc|coregraphics|corefoundation|cf|cg)-[a-z0-9.-]*-v[0-9]+' "$REPO/build.sh" \
  && fail "build.sh holds a recipe id of its own"
echo "-- every overlay but AppKit compiles against the swift-foundation view; AppKit alone against the swift-appkit one"
# bo <module>: build.sh's build_overlay call for <module>, its continuation lines included.
bo() { awk -v m="$1" '$1 == "build_overlay" && ($2 == m || ($2 == "--view" && $4 == m)) { on = 1 } on { print } on && !/\\$/ { on = 0 }' "$REPO/build.sh"; }
for m in Darwin ObjectiveC Dispatch CoreFoundation CoreGraphics Foundation; do
  BO="$(bo "$m")"; [ -n "$BO" ] || fail "build.sh has no build_overlay $m"
  printf '%s\n' "$BO" | grep -q -- '--view' && fail "build_overlay $m names a view other than the swift-foundation one"
done
BO="$(bo AppKit)"; [ -n "$BO" ] || fail "build.sh has no build_overlay AppKit"
printf '%s\n' "$BO" | grep -q '^build_overlay --view "\$APPKIT_SDK_VIEW" AppKit ' || fail "build_overlay AppKit is not --view \"\$APPKIT_SDK_VIEW\""
[ "$(grep -c '^build_overlay --view' "$REPO/build.sh")" -eq 1 ] || fail "an overlay other than AppKit names a view of its own"
grep -q '^  _bo_v="\$SDK_VIEW"; if \[ "\$1" = --view \]' "$REPO/build.sh" || fail "build_overlay's view is not the swift-foundation one unless --view names another"

echo "-- sdk_view_layered: every header the inner view names, the outer names onto the same bytes, and adds only AppKit's"
# view <dir> <path>=<bytes>...: a view as recaulk-materialize writes it, made from /sdk: each header named under /sdk
# and under <dir>/sdk/MacOSX10.9.sdk, onto headers/<basename>.
view() {
  _v_d="$1"; shift; mkdir -p "$_v_d/headers" "$_v_d/sdk/MacOSX10.9.sdk"
  { printf '{"version":0,"case-sensitive":"true","roots":[\n'; _v_sep=""
    for _v_p; do
      _v_n="${_v_p%%=*}"; _v_f="$_v_d/headers/$(basename "$_v_n")"; printf '%s\n' "${_v_p#*=}" > "$_v_f"
      for _v_r in /sdk "$_v_d/sdk/MacOSX10.9.sdk"; do
        printf '%s{"type":"file","name":"%s%s","external-contents":"%s"}' "$_v_sep" "$_v_r" "$_v_n" "$_v_f"
        _v_sep=",
"
      done
    done
    printf '\n]}\n'; } > "$_v_d/overlay.json"
}
AK=/System/Library/Frameworks/AppKit.framework/Headers
view "$T/l/inner" /A.h=a /B.h=b
view "$T/l/outer" /B.h=b "$AK/C.h=c" /A.h=a
sdk_view_layered "$T/l/inner" "$T/l/outer" 2> "$T/lerr" || fail "refused a view layered on another: $(cat "$T/lerr")"
view "$T/l/lacks" /A.h=a "$AK/C.h=c"
rc=0; sdk_view_layered "$T/l/inner" "$T/l/lacks" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that lacks /B.h"
grep -q '/B.h' "$T/lerr" || fail "the refusal did not name /B.h: $(cat "$T/lerr")"
view "$T/l/other" /A.h=a /B.h=changed
rc=0; sdk_view_layered "$T/l/inner" "$T/l/other" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that maps /B.h onto other bytes"
grep -q '/B.h' "$T/lerr" || fail "the refusal did not name /B.h: $(cat "$T/lerr")"
view "$T/l/extra" /A.h=a /B.h=b /System/Library/Frameworks/Foundation.framework/Headers/D.h=d
rc=0; sdk_view_layered "$T/l/inner" "$T/l/extra" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that adds a Foundation header the inner view lacks"
grep -q 'Foundation.framework/Headers/D.h' "$T/lerr" || fail "the refusal did not name Foundation's D.h: $(cat "$T/lerr")"
view "$T/l/beside" /A.h=a /B.h=b /System/Library/Frameworks/AppKitScripting.framework/Headers/E.h=e
rc=0; sdk_view_layered "$T/l/inner" "$T/l/beside" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that adds AppKitScripting.framework's header, which is not AppKit's"
grep -q 'AppKitScripting.framework/Headers/E.h' "$T/lerr" || fail "the refusal did not name E.h: $(cat "$T/lerr")"
view "$T/l/empty"
rc=0; sdk_view_layered "$T/l/empty" "$T/l/outer" 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an inner view that names no header"
rc=0; sdk_view_layered "$T/l/none" "$T/l/outer" 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an inner view with no overlay.json"

echo "-- clang_cxx_modules_off: a clang22 whose clang.cfg (beside its real path) passes -fno-cxx-modules, and no other"
mkdir -p "$T/cm/new/bin" "$T/cm/old/bin" "$T/cm/bare/bin" "$T/cm/links"
for d in new old bare; do printf '#!/bin/sh\nexit 0\n' > "$T/cm/$d/bin/clang"; chmod +x "$T/cm/$d/bin/clang"; done
printf '%s\n' --target=x86_64-apple-macos -fno-cxx-modules > "$T/cm/new/bin/clang.cfg"
printf '%s\n' --target=x86_64-apple-macos --mavergreen-own-libcxx > "$T/cm/old/bin/clang.cfg"   # before .28
printf '%s\n' '# -fno-cxx-modules' -fno-cxx-modules-x > "$T/cm/bare/bin/clang.cfg"   # the flag only in a comment, or longer
cp "$T/cm/new/bin/clang.cfg" "$T/cm/links/clang.cfg"
ln -s "$T/cm/new/bin/clang" "$T/cm/links/to-new"; ln -s ../old/bin/clang "$T/cm/links/to-old"
clang_cxx_modules_off "$T/cm/new/bin/clang" || fail "refused a clang22 whose clang.cfg turns C++ modules off"
clang_cxx_modules_off "$T/cm/links/to-new" || fail "refused a link to a clang22 whose clang.cfg turns C++ modules off"
for c in old/bin/clang bare/bin/clang links/to-old nowhere/bin/clang; do
  rc=0; clang_cxx_modules_off "$T/cm/$c" 2> "$T/cmerr" || rc=$?
  [ "$rc" -ne 0 ] || fail "accepted $c, whose clang.cfg leaves C++ modules on (or which is not there)"
done
clang_cxx_modules_off "$T/cm/old/bin/clang" 2> "$T/cmerr" || :
grep -q 'clang22 22.1.8-mavericks.28 or newer, whose clang.cfg turns C++ modules off' "$T/cmerr" \
  || fail "the refusal did not name the clang22 it needs: $(cat "$T/cmerr")"
rm "$T/cm/old/bin/clang.cfg"
if clang_cxx_modules_off "$T/cm/old/bin/clang" 2>/dev/null; then fail "accepted a clang with no clang.cfg"; fi

echo "-- pins.env's Recaulk $RECAULK_VERSION: swift-appkit names every recipe swift-foundation does"
RECAULK="$(sh "$REPO/fetch-recaulk.sh" 2>/dev/null)" && [ -x "$RECAULK/bin/recaulk-materialize" ] \
  || { echo "no Recaulk $RECAULK_VERSION with recaulk-materialize -- skipping"; exit 77; }
# ids <profile>: the recipe ids --print-stamp names for <profile>, one per line, sorted.
ids() {
  "$RECAULK/bin/recaulk-materialize" --print-stamp --profile "$1" --recipes "$RECAULK/share/sdk-metadata/recipes.json" \
    --profiles "$RECAULK/share/sdk-metadata/profiles.json" | sed -n 's/.*"ids":\[\([^]]*\)\].*/\1/p' | tr ',' '\n' | tr -d '"' | LC_ALL=C sort
}
ids swift-foundation > "$T/f" && ids swift-appkit > "$T/a" || fail "could not read the profiles' ids"
grep -qx 'foundation-array-v[0-9]*' "$T/f" || fail "swift-foundation has no foundation-array recipe: $(cat "$T/f")"
grep -q '^appkit-' "$T/a" || fail "swift-appkit has no appkit recipe: $(cat "$T/a")"
missing="$(LC_ALL=C comm -23 "$T/f" "$T/a")"
[ -z "$missing" ] || fail "swift-appkit lacks swift-foundation's $(printf '%s\n' "$missing" | tr '\n' ' ')"

W="${SWIFT_WORK:-$SWIFT_BUILD/work}"
FV="$W/overlays/sdk-view"; AV="$W/overlays/sdk-view-appkit"
SWIFTC="$W/toolchain/usr/bin/swiftc"; RES="$W/stdlib-build/lib/swift"
[ -f "$FV/overlay.json" ] && [ -f "$AV/overlay.json" ] && [ -x "$SWIFTC" ] && [ -d "$W/overlays/src/apinotes" ] \
  || { echo "no build root with both SDK views, a swiftc and the overlays' API notes under $W -- skipping"; exit 77; }

echo "-- the build root's AppKit view is layered on its Foundation one"
sdk_view_layered "$FV" "$AV" || fail "the AppKit view is not layered on the Foundation view"

echo "-- each view's stamp.json names its profile and pins.env's Recaulk $RECAULK_VERSION"
for p in "$FV":swift-foundation "$AV":swift-appkit; do
  st="$(cat "${p%:*}/stamp.json")" || fail "no ${p%:*}/stamp.json"
  case "$st" in *'"recaulk":"'"$RECAULK_VERSION"'"'*'"profile":"'"${p##*:}"'"'*) ;;
    *) fail "${p%:*}/stamp.json is not Recaulk $RECAULK_VERSION's ${p##*:}: $st" ;; esac
done

echo "-- through the AppKit view, AppKit's nested Swift names resolve"
cat > "$T/names.swift" <<'SWIFT'
import AppKit
func names() {
  let _: NSView.AutoresizingMask = [.width, .height, .minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
  let _: NSView.AutoresizingMask = .none
  let _: NSFontDescriptor.SymbolicTraits = [.monoSpace, .bold, .italic, .expanded, .condensed, .vertical, .UIOptimized]
  let _: NSWindow.StyleMask = [.resizable, .titled, .closable, .miniaturizable]
  let _: NSEvent.ModifierFlags = [.command, .shift]
  let _: NSCompositingOperation = .xor
  let _: NSApplication = NSApplication.shared
}
SWIFT
# typecheck <view> <log>: names.swift through <view>, as make-selftest.sh compiles a test.
typecheck() {
  recaulk_vfs_yaml "$1/sdk/MacOSX10.9.sdk" "$W/overlays/recaulk-importer" "$T/recaulk-vfs.yaml" || fail "could not write the importer's overlay"
  "$SWIFTC" -typecheck -sdk "$1/sdk/MacOSX10.9.sdk" -target x86_64-apple-macosx10.9 -resource-dir "$RES" \
    -module-cache-path "$T/mc-$(basename "$1")" -Xcc -ivfsoverlay -Xcc "$T/recaulk-vfs.yaml" \
    -Xcc -ivfsoverlay -Xcc "$1/overlay.json" -Xcc -iapinotes-modules -Xcc "$W/overlays/src/apinotes" "$T/names.swift" > "$2" 2>&1
}
typecheck "$AV" "$T/appkit.log" || { cat "$T/appkit.log" >&2; fail "AppKit's nested names do not resolve through the AppKit view"; }
echo "-- through the Foundation view alone, they do not: the AppKit view is what gives them"
if typecheck "$FV" "$T/foundation.log"; then fail "the nested names resolve without the AppKit view"; fi
grep -q 'AutoresizingMask' "$T/foundation.log" || fail "the Foundation view's typecheck failed for another reason: $(cat "$T/foundation.log")"

echo "-- through the AppKit view, Objective-C++ that imports Cocoa compiles, with modules and without"
OBJC=""
for c in ${CLANG22_PREFIX:+"$CLANG22_PREFIX"} /usr/local/mavergreen/clang22 /usr/local/mavergreen/clang22-cross; do
  if [ -x "$c/bin/clang" ]; then OBJC="$c/bin/clang"; break; fi
done
[ -n "$OBJC" ] || { echo "no clang22 (CLANG22_PREFIX, or mavericks-clang-22's pkg) -- skipping"; exit 77; }
clang_cxx_modules_off "$OBJC" || fail "the clang22 at $OBJC cannot check Objective-C++ with -fmodules (CLANG22_PREFIX)"
cat > "$T/cocoa.mm" <<'OBJCXX'
#import <Cocoa/Cocoa.h>
#include <string>
int main() {
  NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
  [image setTemplate:YES];
  std::string s([[NSApplication sharedApplication].className UTF8String]);
  return [image isTemplate] && !s.empty() ? 0 : 1;
}
OBJCXX
# platform: as make-selftest.sh's objcxx-modules caller, -fmodules alone: clang22's own clang.cfg turns C++ modules off.
for m in "" "-fmodules -fmodules-cache-path=$T/objcxx-mc"; do
  # shellcheck disable=SC2086  # $m's words are space-free
  "$OBJC" -x objective-c++ -fsyntax-only -target x86_64-apple-macos10.9 -isysroot "$AV/sdk/MacOSX10.9.sdk" \
    -ivfsoverlay "$AV/overlay.json" $m "$T/cocoa.mm" > "$T/objcxx.log" 2>&1 \
    || { cat "$T/objcxx.log" >&2; fail "Objective-C++ importing Cocoa does not compile through the AppKit view${m:+ ($m)}"; }
done
echo "PASS"
