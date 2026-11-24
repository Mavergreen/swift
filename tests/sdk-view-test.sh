#!/bin/sh
# platform: macOS-only -- the build root's swiftc, the cached 10.9 SDK and Recaulk's release
# usage: sh tests/sdk-view-test.sh
#   The two SDK views build.sh's step 5b leaves in the build root, overlays/sdk-metadata/foundation (Recaulk's
#   swift-foundation profile, which CoreFoundation, CoreGraphics and Foundation compile against) and
#   overlays/sdk-metadata/appkit (swift-appkit, which names every id swift-foundation does): the AppKit view is
#   layered on the Foundation one (lib.sh's sdk_view_layered: every header the Foundation view names, onto the
#   same bytes, and beyond them only AppKit's); each holds stamps/<its profile>, recaulk_sdk_view_stamp of
#   pins.env's Recaulk, and the AppKit view, which ships, holds stamps/swift-foundation too; and, through
#   the AppKit view and the overlays' laid-out API notes, AppKit's option sets and enums take the Swift names
#   later SDKs give them, nested in their classes (NSView.AutoresizingMask.width,
#   NSFontDescriptor.SymbolicTraits.monoSpace, NSWindow.StyleMask.resizable, ...), which the Foundation view,
#   lacking those types, does not give. SKIPs (77) without a build root that has run step 5b.
#   Env: MAVERICKS_BUILD_ROOT, SWIFT_WORK.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
. "$REPO/lib.sh"     # -> $SWIFT_BUILD, sdk_view_layered, recaulk_sdk_view_stamp, recaulk_vfs_yaml
. "$REPO/pins.env"   # -> $RECAULK_VERSION
W="${SWIFT_WORK:-$SWIFT_BUILD/work}"
V="$W/overlays/sdk-metadata"
SWIFTC="$W/toolchain/usr/bin/swiftc"; RES="$W/stdlib-build/lib/swift"
[ -f "$V/foundation/overlay.json" ] && [ -f "$V/appkit/overlay.json" ] && [ -x "$SWIFTC" ] && [ -d "$W/overlays/src/apinotes" ] \
  || { echo "no build root with both SDK views, a swiftc and the overlays' API notes under $W -- skipping"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/sdk-view.XXXXXX")"
trap 'rm -rf "$T"' EXIT

echo "-- the AppKit view is layered on the Foundation one"
sdk_view_layered "$V/foundation" "$V/appkit" || fail "the AppKit view is not layered on the Foundation view"

echo "-- each view's stamp is its profile's, and the AppKit view also holds the Foundation one, of pins.env's Recaulk $RECAULK_VERSION"
RECAULK="$(sh "$REPO/fetch-recaulk.sh")" || fail "could not fetch Recaulk $RECAULK_VERSION"
for p in foundation:swift-foundation appkit:swift-appkit appkit:swift-foundation; do
  want="$(recaulk_sdk_view_stamp "$RECAULK/share/sdk-metadata/profiles.json" "${p#*:}" "$RECAULK_VERSION")" \
    || fail "could not stamp ${p#*:}"
  [ "$(cat "$V/${p%%:*}/stamps/${p#*:}" 2>/dev/null)" = "$want" ] \
    || fail "$V/${p%%:*}/stamps/${p#*:} is '$(cat "$V/${p%%:*}/stamps/${p#*:}" 2>/dev/null)', not '$want'"
done
[ "$(ls "$V/foundation/stamps")" = swift-foundation ] && [ "$(ls "$V/appkit/stamps" | tr '\n' ' ')" = "swift-appkit swift-foundation " ] \
  || fail "the views hold other stamps: $(ls "$V/foundation/stamps" "$V/appkit/stamps")"

echo "-- through the AppKit view, AppKit's nested Swift names resolve"
. "$REPO/msc.sh"   # -> $SHIPYARD (fetch_sdk.sh)
SDK="$(MAVERICKS_SDK_SETTINGS_JSON=1 sh "$SHIPYARD/fetch_sdk.sh")" || fail "could not fetch the 10.9 SDK"
recaulk_vfs_yaml "$SDK" "$W/overlays/recaulk-importer" "$T/recaulk-vfs.yaml" || fail "could not write the importer's overlay"
cat > "$T/names.swift" <<'SWIFT'
import AppKit
func names() {
  let _: NSView.AutoresizingMask = [.width, .height, .minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
  let _: NSView.AutoresizingMask = .none
  let _: NSFontDescriptor.SymbolicTraits = [.monoSpace, .bold, .italic, .expanded, .condensed, .vertical, .UIOptimized]
  let _: NSWindow.StyleMask = [.resizable, .titled, .closable, .miniaturizable]
  let _: NSEvent.ModifierFlags = [.command, .shift]
  let _: NSCompositingOperation = .xor
}
SWIFT
# typecheck <view> <log>: names.swift through <view>, as make-selftest.sh compiles a test.
typecheck() {
  "$SWIFTC" -typecheck -sdk "$SDK" -target x86_64-apple-macosx10.9 -resource-dir "$RES" \
    -module-cache-path "$T/mc-$(basename "$(dirname "$1")")" -Xcc -ivfsoverlay -Xcc "$T/recaulk-vfs.yaml" \
    -Xcc -ivfsoverlay -Xcc "$1" -Xcc -iapinotes-modules -Xcc "$W/overlays/src/apinotes" "$T/names.swift" > "$2" 2>&1
}
typecheck "$V/appkit/overlay.json" "$T/appkit.log" || { cat "$T/appkit.log" >&2; fail "AppKit's nested names do not resolve through the AppKit view"; }
echo "-- through the Foundation view alone, they do not: the AppKit view is what gives them"
if typecheck "$V/foundation/overlay.json" "$T/foundation.log"; then fail "the nested names resolve without the AppKit view"; fi
grep -q 'AutoresizingMask' "$T/foundation.log" || fail "the Foundation view's typecheck failed for another reason: $(cat "$T/foundation.log")"
echo "PASS"
