#!/bin/sh
# platform: macOS-only -- shipyard's cmake materializer, the cached 10.9 SDK and its with-sdk-settings-json view
# usage: sh tests/sdk-metadata-vfs-test.sh
#   lib.sh's recaulk_sdk_metadata_vfs materializes Recaulk's sdk-metadata recipes (shipyard's
#   mavericks_materialize_sdk_metadata) for the SDK view build.sh compiles the overlays against: a clang
#   VFS overlay whose every header is named under that view, none under the plain SDK it links to, each
#   mapped onto an edited copy that exists. It finds that plain SDK from the view's System, refuses a view whose
#   System is no SDK's, and leaves no output for a recipe id the file lacks. With a stand-in materializer, in
#   any build root: the rewrite takes any spacing around a name's colon and a path holding regex and sed
#   metacharacters, and fails, leaving nothing, when it moves no name or leaves one under the plain SDK.
#   sdk_view_layered, on fixtures in any build root: a view layered on another names every header the other
#   names, onto the same bytes, and beyond them only AppKit's; one that lacks a header, maps it onto other
#   bytes, or names a header outside AppKit.framework the other does not, is refused, naming the header, and
#   so is an inner view that names none.
#   The rest skips, saying so, without the SDKs, Recaulk or shipyard.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$REPO/lib.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/sdk-metadata-vfs.XXXXXX")"
trap 'rm -rf "$T"' EXIT

echo "-- the name rewrite, with a stand-in materializer writing overlay.json as \$STUB_JSON says"
mkdir -p "$T/fake/shipyard/scripts" "$T/fake/p.sdk&[x]/System" "$T/fake/p.sdk&[x]/usr/include" "$T/fake/view.sdk"
: > "$T/fake/shipyard/MavericksSDKMetadata.cmake"
ln -s "$T/fake/p.sdk&[x]/System" "$T/fake/view.sdk/System"
FP="$(CDPATH='' cd -P -- "$T/fake/p.sdk&[x]" && pwd -P)"; FV="$T/fake/view.sdk"
cat > "$T/fake/cmake" <<'STUB'
#!/bin/sh
for a; do case "$a" in -DSDK=*) sdk="${a#-DSDK=}" ;; -DOUT=*) out="${a#-DOUT=}" ;; esac; done
rep="$(printf '%s\n' "$sdk" | sed 's/[\\&|]/\\&/g')"
mkdir -p "$out" && sed "s|@PLAIN@|$rep|g" "$STUB_JSON" > "$out/overlay.json"
STUB
chmod +x "$T/fake/cmake"
# In a subshell: sh keeps a function call's prefix assignments after it returns.
stub() { ( SHIPYARD="$T/fake/shipyard/scripts"; CMAKE="$T/fake/cmake"; STUB_JSON="$T/stub.json"; export STUB_JSON
           recaulk_sdk_metadata_vfs "${1:-$FV}" r.json "$T/sout" x-v1 ); }
printf '%s\n' '{ "roots" : [' '  { "name":"@PLAIN@/System/a.h", "external-contents" : "/e/a.h" },' \
  '  { "name"   :   "@PLAIN@/usr/include/b.h", "external-contents" : "/e/b.h" } ] }' > "$T/stub.json"
stub 2> "$T/slog" || { cat "$T/slog" >&2; fail "the rewrite failed on names spaced otherwise than shipyard spaces them"; }
grep -Fq "\"name\":\"$FV/System/a.h\"" "$T/sout/overlay.json" && grep -Fq "\"name\"   :   \"$FV/usr/include/b.h\"" "$T/sout/overlay.json" \
  || fail "the names were not moved under the view: $(cat "$T/sout/overlay.json")"
grep -Fq "$FP/" "$T/sout/overlay.json" && fail "a name is still under the plain SDK $FP"
echo "-- a rewrite that moves no name fails and leaves nothing"
printf '%s\n' '{ "roots" : [ { "name" : "/elsewhere/a.h", "external-contents" : "/e/a.h" } ] }' > "$T/stub.json"
rc=0; stub 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an overlay.json with no name under the plain SDK"; [ ! -e "$T/sout" ] || fail "left $T/sout"
echo "-- a name the rewrite leaves under the plain SDK fails and leaves nothing"
printf '%s\n' '{ "roots" : [ { "name" : "@PLAIN@/System/a.h" },' '  { "name" :' '    "@PLAIN@/usr/b.h" } ] }' > "$T/stub.json"
rc=0; stub 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an overlay.json still naming a header under the plain SDK"; [ ! -e "$T/sout" ] || fail "left $T/sout"
echo "-- a view whose System resolves into no SDK is refused"
mkdir -p "$T/fake/bad.sdk" "$T/fake/notsdk/System"; ln -s "$T/fake/notsdk/System" "$T/fake/bad.sdk/System"
rc=0; stub "$T/fake/bad.sdk" 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted a view whose System is in no SDK"; [ ! -e "$T/sout" ] || fail "left $T/sout"

echo "-- sdk_view_layered: every header the inner view names, the outer names onto the same bytes, and adds only AppKit's"
# view <dir> <name>=<bytes>...: a view as shipyard's materializer writes it, each name onto headers/<basename>.
view() {
  _v_d="$1"; shift; mkdir -p "$_v_d/headers"
  { printf '{\n  "case-sensitive" : "true",\n  "roots" : \n  [\n'; _v_sep=""
    for _v_p; do
      _v_n="${_v_p%%=*}"; _v_f="$_v_d/headers/$(basename "$_v_n")"; printf '%s\n' "${_v_p#*=}" > "$_v_f"
      printf '%s    {\n      "external-contents" : "%s",\n      "name" : "%s",\n      "type" : "file"\n    }' "$_v_sep" "$_v_f" "$_v_n"
      _v_sep=",
"
    done
    printf '\n  ],\n  "version" : 0\n}\n'; } > "$_v_d/overlay.json"
}
view "$T/l/inner" /sdk/A.h=a /sdk/B.h=b
view "$T/l/outer" /sdk/B.h=b /sdk/System/Library/Frameworks/AppKit.framework/Headers/C.h=c /sdk/A.h=a
sdk_view_layered "$T/l/inner" "$T/l/outer" 2> "$T/lerr" || fail "refused a view layered on another: $(cat "$T/lerr")"
view "$T/l/lacks" /sdk/A.h=a /sdk/System/Library/Frameworks/AppKit.framework/Headers/C.h=c
rc=0; sdk_view_layered "$T/l/inner" "$T/l/lacks" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that lacks /sdk/B.h"
grep -q '/sdk/B.h' "$T/lerr" || fail "the refusal did not name /sdk/B.h: $(cat "$T/lerr")"
view "$T/l/other" /sdk/A.h=a /sdk/B.h=changed
rc=0; sdk_view_layered "$T/l/inner" "$T/l/other" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that maps /sdk/B.h onto other bytes"
grep -q '/sdk/B.h' "$T/lerr" || fail "the refusal did not name /sdk/B.h: $(cat "$T/lerr")"
view "$T/l/extra" /sdk/A.h=a /sdk/B.h=b /sdk/System/Library/Frameworks/Foundation.framework/Headers/D.h=d
rc=0; sdk_view_layered "$T/l/inner" "$T/l/extra" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that adds a Foundation header the inner view lacks"
grep -q 'Foundation.framework/Headers/D.h' "$T/lerr" || fail "the refusal did not name Foundation's D.h: $(cat "$T/lerr")"
view "$T/l/beside" /sdk/A.h=a /sdk/B.h=b /sdk/System/Library/Frameworks/AppKitScripting.framework/Headers/E.h=e
rc=0; sdk_view_layered "$T/l/inner" "$T/l/beside" 2> "$T/lerr" || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an outer view that adds AppKitScripting.framework's header, which is not AppKit's"
grep -q 'AppKitScripting.framework/Headers/E.h' "$T/lerr" || fail "the refusal did not name E.h: $(cat "$T/lerr")"
view "$T/l/empty"
rc=0; sdk_view_layered "$T/l/empty" "$T/l/outer" 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an inner view that names no header"
rc=0; sdk_view_layered "$T/l/none" "$T/l/outer" 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an inner view with no overlay.json"

SHIPYARD="${SHIPYARD_SCRIPTS:-/usr/local/mavergreen/shipyard/share/cmake/MavericksShipyard/scripts}"
[ -f "$SHIPYARD/../MavericksSDKMetadata.cmake" ] || { echo "no shipyard MavericksSDKMetadata.cmake under $SHIPYARD/.. -- skipping"; exit 77; }
CACHE="${MAVERICKS_SDK_CACHE:-$HOME/Library/Caches/mavericks-sdk}"
PLAIN="$CACHE/MacOSX10.9.sdk"; VIEW="$CACHE/with-sdk-settings-json/MacOSX10.9.sdk"
[ -d "$PLAIN/System" ] && [ -d "$VIEW/System" ] || { echo "no 10.9 SDK and its with-sdk-settings-json view under $CACHE -- skipping"; exit 77; }
RECIPES=""
for d in /usr/local/mavergreen/recaulk "$HOME/Library/Caches/mavergreen-recaulk"/*/recaulk; do
  [ -f "$d/share/sdk-metadata/recipes.json" ] && RECIPES="$d/share/sdk-metadata/recipes.json"
done
[ -n "$RECIPES" ] || { echo "no Recaulk share/sdk-metadata/recipes.json -- skipping"; exit 77; }
command -v "${CMAKE:-shipyard-cmake}" >/dev/null 2>&1 || { echo "no ${CMAKE:-shipyard-cmake} -- skipping"; exit 77; }
echo "-- every header named under the view, mapped onto an edited copy"
recaulk_sdk_metadata_vfs "$VIEW" "$RECIPES" "$T/vfs" foundation-array-generics-v2 foundation-objcruntime-macros-v1 \
  > "$T/log" 2>&1 || { cat "$T/log" >&2; fail "recaulk_sdk_metadata_vfs failed"; }
J="$T/vfs/overlay.json"; [ -s "$J" ] || fail "no $J"
grep -q "\"name\" : \"$VIEW/System/Library/Frameworks/Foundation.framework/Headers/NSArray.h\"" "$J" || fail "NSArray.h is not named under the view"
grep -q "\"name\" : \"$PLAIN/" "$J" && fail "a header is still named under the plain SDK"
n=0
for f in $(sed -n 's/^ *"external-contents" : "\(.*\)",$/\1/p' "$J"); do
  [ -f "$f" ] || fail "the overlay maps onto $f, which does not exist"; n=$((n + 1))
done
[ "$n" -ge 2 ] || fail "only $n headers in the overlay"

echo "-- an unknown recipe id fails and leaves no output"
rc=0; recaulk_sdk_metadata_vfs "$VIEW" "$RECIPES" "$T/vfs3" no-such-recipe-v1 2>/dev/null || rc=$?
[ "$rc" -ne 0 ] || fail "accepted an unknown recipe id"; [ ! -e "$T/vfs3" ] || fail "left $T/vfs3 for an unknown recipe"
echo "PASS"
