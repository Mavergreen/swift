#!/bin/sh
# platform: host-agnostic
# usage: sh tests/swiftc-wrapper-test.sh
#   toolchain/swiftc must find its prefix through links -- the family link farm's relative one, an
#   absolute one, a chain -- put the 10.9 defaults before the user's arguments, honour SDKROOT without
#   fetching, ask the fetch for the plain SDK, and refuse to run on a failed SDK fetch or an SDK that is not a
#   directory. The driver's linker, libexec/mavergreen-swift/ld, must run ld64.lld with the toolchain's
#   Recaulk archive (lib/recaulk/librecaulk.a) just before the driver's -lobjc and -lSystem, so that every
#   program and dylib swiftc links defines the Recaulk fixes and back-fills it uses; leave a line without
#   -lSystem as it was; and refuse to link without the archive, or a line with a response file (@file),
#   which could hide the -lSystem.
#   The driver reads the SDK through the view the overlays were built against, one for all of them: Recaulk's
#   swift-appkit profile, layered on swift-foundation (its base, which the tool checks it carries), as one view:
#   -sdk its sdk/MacOSX10.9.sdk and -Xcc -ivfsoverlay its overlay.json, which the toolchain's
#   lib/swift/sdk-view/bin/recaulk-materialize makes in one call (--profile swift-appkit), given that directory's
#   recipes.json and profiles.json by absolute path, in the per-user cache's sdk-view/<sha256 of the toolchain's
#   swift-foundation.stamp, its swift-appkit.stamp, the SDK's real path and the toolchain's prefix>. A miss first
#   checks that the tool prints both staged stamps; a hit calls no tool, and holds the view's stamp.json (Recaulk's
#   stamp of the swift-appkit view) to the staged swift-appkit stamp. Either stamp's mismatch is refused before the
#   driver runs, naming the stamp and the modules (lib/swift/sdk-view/modules.txt) it would break: a
#   swift-foundation mismatch names Foundation, a swift-appkit one AppKit, and a view's names the view to delete.
#   A tool that cannot make the view, or a toolchain without a stamp, is refused too. The tool is given the plain
#   SDK by its real path (it writes the view's SDKSettings.json itself). Before the view's overlay the driver is given the importer's view
#   of Recaulk's dispatch declarations, the order make-selftest.sh gives them in: -Xcc -ivfsoverlay with a YAML that
#   names the view's SDK, each of that SDK's usr/include/dispatch/*.h, and the
#   toolchain's lib/swift/recaulk-importer, byte for byte the YAML lib.sh's recaulk_vfs_yaml writes, kept in
#   the cache beside the views, written whole (atomically) before the driver replaces the shell, so no
#   temporary file is left behind, whether the exec succeeds or fails; a toolchain without the importer's
#   directory, or a cache path the YAML could not quote, is refused before the driver runs. With HOME unset,
#   not a directory or read-only the cache is ${TMPDIR:-/tmp}/mavergreen-swift-<uid> (mode 700) instead, and
#   the compile goes on. The toolchain may be read-only: nothing is written under it.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/swiftc-wrapper.XXXXXX")"
trap 'rm -rf "$T"' EXIT
# platform: macOS's TMPDIR lives under /var, a symlink to /private/var; swiftc resolves its prefix
#           physically (pwd -P), so compare against the physical path.
T="$(cd "$T" && pwd -P)"
P="$T/mg/swift-toolchain"; mkdir -p "$P/bin" "$P/libexec/mavergreen-swift" "$T/mg/bin" "$T/links/deeper" \
  "$T/fake-sdk/System" "$T/fake-sdk/usr/include" "$T/other-sdk/System" "$T/other-sdk/usr/include" \
  "$P/lib/swift/sdk-view/bin" "$P/lib/swift/sdk-view/share/sdk-metadata"
cp "$REPO/toolchain/swiftc" "$P/bin/swiftc"
mkdir -p "$P/lib/swift/recaulk-importer" "$T/fake-sdk/usr/include/dispatch"
# The SDK's own dispatch headers, which the view copies and the YAML names, the view's copies (lib.sh's recaulk_vfs_yaml),
# beside files it does not.
for f in base.h dispatch.h queue.h introspection.d module.map; do : > "$T/fake-sdk/usr/include/dispatch/$f"; done
HOME="$T/home"; export HOME; CACHE="$HOME/Library/Caches/mavergreen-swift"
cat > "$P/bin/swift-frontend" <<EOF
#!/bin/sh
: > "$T/frontend-ran"
echo "OLD_DRIVER_QUIET=\${SWIFT_AVOID_WARNING_USING_OLD_DRIVER:-unset}"
for a in "\$@"; do echo "\$a"; done
EOF
cat > "$P/libexec/mavergreen-swift/fetch_sdk.sh" <<EOF
#!/bin/sh
echo "\${MAVERICKS_SDK_SETTINGS_JSON:-unset}" > "$T/fetched"
[ -f "$T/fetch-fails" ] && exit 1
[ -f "$T/fetch-empty" ] && exit 0
echo "$T/fake-sdk"
EOF
# A recaulk-materialize as Recaulk's answers: --print-stamp --profile P prints P's stamp (the file $T/tool-stamp-P,
# which a case changes to make the tool disagree with the staged one); --sdk S --out O --profile swift-appkit makes O
# (sdk/MacOSX10.9.sdk, overlay.json and stamp.json: swift-appkit's stamp with Recaulk's release after its format,
# and S after its recipes, as Recaulk writes it), or, for an O that exists, exits 0 if its stamp.json is that and 1
# if not. Each run's arguments go to $T/mat.log, one run a line; $T/mat-fails makes a materialization fail.
cat > "$P/lib/swift/sdk-view/bin/recaulk-materialize" <<EOF
#!/bin/sh
echo "\$*" >> "$T/mat.log"
sdk=""; out=""; ps=""; prof=""; rec=""; pro=""
while [ \$# -gt 0 ]; do case "\$1" in
  --print-stamp) ps=1; shift ;; --sdk) sdk="\$2"; shift 2 ;; --out) out="\$2"; shift 2 ;;
  --profile) prof="\$2"; shift 2 ;; --recipes) rec="\$2"; shift 2 ;; --profiles) pro="\$2"; shift 2 ;;
  *) echo "recaulk-materialize: \$1?" >&2; exit 2 ;; esac; done
case "\$prof:\$rec:\$pro" in swift-foundation:/*/recipes.json:/*/profiles.json|swift-appkit:/*/recipes.json:/*/profiles.json) ;;
  *) echo "recaulk-materialize: usage" >&2; exit 2 ;; esac
if [ -n "\$ps" ]; then cat "$T/tool-stamp-\$prof"; exit 0; fi
want="\$(sed -e 's/"format":1,/&"recaulk":"20261124.4",/' -e 's/}\$//' "$T/tool-stamp-\$prof"),\"sdk\":\"\$sdk\",\"files\":{}}"
if [ -e "\$out" ]; then
  [ "\$(cat "\$out/stamp.json")" = "\$want" ] && exit 0
  echo "recaulk-materialize: --out \$out holds a tree made for another stamp" >&2; exit 1
fi
[ ! -f "$T/mat-fails" ] || { echo "recaulk-materialize: recipe x does not apply" >&2; exit 1; }
# $T/mat-reorders: a later Recaulk format that writes stamp.json's keys in another order (schema moved to the end).
[ ! -f "$T/mat-reorders" ] || want="\$(printf '%s' "\$want" | sed -e 's/"schema":1,//' -e 's/,"sdk"/,"schema":1,"sdk"/')"
mkdir -p "\$out/sdk/MacOSX10.9.sdk" && echo '{}' > "\$out/overlay.json" && echo "\$want" > "\$out/stamp.json"
# The view's SDK holds the plain SDK's headers, as Recaulk's does (copies): here, its dispatch dir.
if [ -d "\$sdk/usr/include/dispatch" ]; then mkdir -p "\$out/sdk/MacOSX10.9.sdk/usr/include" && cp -R "\$sdk/usr/include/dispatch" "\$out/sdk/MacOSX10.9.sdk/usr/include/"; fi
EOF
H64a=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; H64b=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
echo '{"schema":1,"format":1,"profile":"swift-foundation","ids":["a-v1"],"recipes":"'$H64a'"}' > "$T/tool-stamp-swift-foundation"
echo '{"schema":1,"format":1,"profile":"swift-appkit","ids":["a-v1","k-v1"],"recipes":"'$H64b'"}' > "$T/tool-stamp-swift-appkit"
cp "$T/tool-stamp-swift-foundation" "$P/lib/swift/sdk-view/swift-foundation.stamp"
cp "$T/tool-stamp-swift-appkit" "$P/lib/swift/sdk-view/swift-appkit.stamp"
# stage-toolchain.sh's modules.txt: each overlay, and the profiles of the views it was compiled against.
printf '%s\n' "AppKit swift-foundation swift-appkit" "CoreFoundation swift-foundation" "Foundation swift-foundation" \
  > "$P/lib/swift/sdk-view/modules.txt"
echo '{}' > "$P/lib/swift/sdk-view/share/sdk-metadata/recipes.json"; echo '{}' > "$P/lib/swift/sdk-view/share/sdk-metadata/profiles.json"
chmod +x "$P/bin/"* "$P/lib/swift/sdk-view/bin/recaulk-materialize"
# The view's key: sha256 of the two stamps, the SDK's real path and the toolchain's prefix, a line each.
sha() { printf '%s\n%s\n%s\n%s\n' "$(cat "$P/lib/swift/sdk-view/swift-foundation.stamp")" \
  "$(cat "$P/lib/swift/sdk-view/swift-appkit.stamp")" "$1" "$P" | shasum -a 256 | awk '{ print $1 }'; }
# What the driver was handed: the value after the first <flag>, past a -Xcc (the frontend's flags come as pairs).
argv_after() { awk -v f="$1" 'prev == f && $0 != "-Xcc" { print; exit } $0 != "-Xcc" { prev = $0 }'; }
# The toolchain is read-only, as an installed one may be: the view and YAML are written in the cache, never there.
chmod -R a-w "$P"; trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT

out="$("$P/bin/swiftc" foo.swift -o foo)"
VIEW="$CACHE/sdk-view/$(sha "$T/fake-sdk")"
VFS="$(printf '%s\n' "$out" | argv_after -ivfsoverlay)"
[ -n "$VFS" ] || fail "no -ivfsoverlay in the driver's argv: $out"
want="OLD_DRIVER_QUIET=1
--driver-mode=swiftc
-target
x86_64-apple-macosx10.9
-sdk
$VIEW/sdk/MacOSX10.9.sdk
-tools-directory
$P/libexec/mavergreen-swift
-runtime-compatibility-version
none
-Xfrontend
-disable-implicit-string-processing-module-import
-no-stdlib-rpath
-Xlinker
-rpath
-Xlinker
/usr/local/mavergreen/swift-runtime/lib/swift
-Xcc
-ivfsoverlay
-Xcc
$VFS
-Xcc
-ivfsoverlay
-Xcc
$VIEW/overlay.json
foo.swift
-o
foo"
[ "$out" = "$want" ] || fail "argv is
$out
wanted
$want"
# The view brings its own SDKSettings.json, so the plain SDK is fetched.
[ "$(cat "$T/fetched")" = unset ] || fail "fetched the SDK with MAVERICKS_SDK_SETTINGS_JSON=$(cat "$T/fetched"), not unset"

echo "-- layeredView: one view, the swift-appkit profile layered on swift-foundation, made in one call, both stamps checked"
SV="$P/lib/swift/sdk-view"
DATA="--recipes $SV/share/sdk-metadata/recipes.json --profiles $SV/share/sdk-metadata/profiles.json"
[ "$(cat "$T/mat.log")" = "--print-stamp --profile swift-foundation $DATA
--print-stamp --profile swift-appkit $DATA
--sdk $T/fake-sdk --out $VIEW --profile swift-appkit $DATA" ] \
  || fail "a miss did not ask the tool for both stamps, then make the swift-appkit view from the SDK into $VIEW, with the toolchain's data: $(cat "$T/mat.log")"
grep -qF '"profile":"swift-appkit","ids":["a-v1","k-v1"]' "$VIEW/stamp.json" || fail "the view is not the swift-appkit one: $(cat "$VIEW/stamp.json")"
# Its overlay.json comes last, after the importer's (the argv above): make-selftest.sh's order.
[ "$(printf '%s\n' "$out" | grep -c -x -- -ivfsoverlay)" = 2 ] || fail "the driver was not given exactly two overlays: $out"

echo "-- cacheReused: a second run calls no tool, and gets the same view"
: > "$T/mat.log"
"$P/bin/swiftc" foo.swift | argv_after -sdk | grep -qxF "$VIEW/sdk/MacOSX10.9.sdk" || fail "a second run named another view"
[ ! -s "$T/mat.log" ] || fail "a second run called the tool: $(cat "$T/mat.log")"
# The SDK is handed to the tool as it is, by its real path: a link to it gets its view, and nothing else is resolved.
ln -s "$T/fake-sdk" "$T/sdk-link"; : > "$T/mat.log"
SDKROOT="$T/sdk-link" "$P/bin/swiftc" foo.swift | argv_after -sdk | grep -qxF "$VIEW/sdk/MacOSX10.9.sdk" \
  || fail "a link to the SDK did not get its view"
[ ! -s "$T/mat.log" ] || fail "a link to the SDK's view called the tool: $(cat "$T/mat.log")"
mv "$VIEW" "$T/view-away"
SDKROOT="$T/sdk-link" "$P/bin/swiftc" foo.swift > /dev/null || fail "a link to the SDK could not make its view"
grep -q "^--sdk $T/fake-sdk --out $VIEW " "$T/mat.log" || fail "the tool was not given the SDK's real path: $(cat "$T/mat.log")"
rm -rf "$VIEW"; mv "$T/view-away" "$VIEW"
# Another toolchain prefix (a copy) has its own view: the prefix is part of the key.
chmod -R u+w "$P"; cp -R "$P" "$T/mg/copy"; chmod -R a-w "$P" "$T/mg/copy"
"$T/mg/copy/bin/swiftc" foo.swift > "$T/out" || fail "a copied toolchain could not compile"
cv="$(argv_after -sdk < "$T/out")"; cv="${cv%/sdk/MacOSX10.9.sdk}"
[ -f "$cv/stamp.json" ] && [ "$cv" != "$VIEW" ] || fail "a copied toolchain shared the first's view ($cv)"
rm -rf "$cv" "$(argv_after -ivfsoverlay < "$T/out")"

echo "-- appkitStampMismatch: a view in the cache whose stamp is not swift-appkit's is refused, naming AppKit"
cp "$VIEW/stamp.json" "$T/stamp-away"
sed 's/"k-v1"/"k-v2"/' "$T/stamp-away" > "$VIEW/stamp.json"; rm -f "$T/frontend-ran"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" = 1 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the driver over a view made for another swift-appkit stamp (rc $rc)"
grep -qF "delete $VIEW" "$T/err" && grep -qF "$SV/swift-appkit.stamp" "$T/err" && grep -qw swift-appkit "$T/err" \
  && grep -qw AppKit "$T/err" || fail "a mismatched view was not explained, naming swift-appkit, AppKit and the view to delete: $(cat "$T/err")"
! grep -qw Foundation "$T/err" || fail "a swift-appkit mismatch named Foundation, which it does not break: $(cat "$T/err")"
# A view of the swift-foundation profile alone is not the layered view either.
sed 's/"profile":"swift-appkit"/"profile":"swift-foundation"/' "$T/stamp-away" > "$VIEW/stamp.json"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" = 1 ] && grep -qF "delete $VIEW" "$T/err" || fail "a swift-foundation view stood in for the swift-appkit one: $(cat "$T/err")"
cp "$T/stamp-away" "$VIEW/stamp.json"
rm -rf "$VIEW"
# A tool whose swift-appkit stamp is not the staged one (its data changed under it): refused, before any view.
cp "$T/tool-stamp-swift-appkit" "$T/stamp-away"
sed 's/"k-v1"/"k-v2"/' "$T/stamp-away" > "$T/tool-stamp-swift-appkit"; rm -f "$T/frontend-ran"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" = 1 ] && [ ! -f "$T/frontend-ran" ] && [ ! -e "$VIEW" ] || fail "made a view with a tool whose swift-appkit stamp is not the staged one"
grep -qF "$SV/swift-appkit.stamp" "$T/err" && grep -qw AppKit "$T/err" && grep -qF reinstall "$T/err" \
  || fail "a tool of another swift-appkit stamp was not explained, naming the stamp and AppKit: $(cat "$T/err")"
cp "$T/stamp-away" "$T/tool-stamp-swift-appkit"

echo "-- freshViewStampMismatch: a view just made whose stamp.json does not derive to the staged stamp is refused at once"
rm -rf "$VIEW"; touch "$T/mat-reorders"; rm -f "$T/frontend-ran"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
rm -f "$T/mat-reorders"
[ -f "$VIEW/stamp.json" ] || fail "the fake materializer made no view at $VIEW"
[ "$rc" = 1 ] && [ ! -f "$T/frontend-ran" ] || fail "the first compile ran over a fresh view whose stamp.json derives to the wrong stamp (rc $rc)"
grep -qF "delete $VIEW" "$T/err" && grep -qF "$SV/swift-appkit.stamp" "$T/err" && grep -qw AppKit "$T/err" && grep -qi "fresh" "$T/err" \
  || fail "a fresh view's mismatch was not refused with the hit's message, saying it is fresh: $(cat "$T/err")"
rm -rf "$VIEW"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" = 0 ] && [ -f "$T/frontend-ran" ] || fail "a view made in the staged order was refused (rc $rc): $(cat "$T/err")"
rm -rf "$VIEW"; rm -f "$T/frontend-ran"

echo "-- foundationStampMismatch: a swift-foundation stamp the tool does not print is refused, naming Foundation"
cp "$T/tool-stamp-swift-foundation" "$T/stamp-away"
sed 's/"a-v1"/"a-v2"/' "$T/stamp-away" > "$T/tool-stamp-swift-foundation"; rm -f "$T/frontend-ran"; : > "$T/mat.log"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" = 1 ] && [ ! -f "$T/frontend-ran" ] && [ ! -e "$VIEW" ] || fail "made a view with a tool whose swift-foundation stamp is not the staged one (rc $rc)"
grep -qF "$SV/swift-foundation.stamp" "$T/err" && grep -qw swift-foundation "$T/err" && grep -qw Foundation "$T/err" \
  && grep -qw CoreFoundation "$T/err" && grep -qw AppKit "$T/err" \
  || fail "a swift-foundation mismatch was not explained, naming the stamp and every module built against it: $(cat "$T/err")"
! grep -q -- "--sdk" "$T/mat.log" || fail "a swift-foundation mismatch still made a view: $(cat "$T/mat.log")"
cp "$T/stamp-away" "$T/tool-stamp-swift-foundation"
# Without modules.txt (a toolchain staged without overlays) the refusal still names the stamp.
chmod u+w "$SV"; mv "$SV/modules.txt" "$T/modules-away"
sed 's/"a-v1"/"a-v2"/' "$T/stamp-away" > "$T/tool-stamp-swift-foundation"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" = 1 ] && grep -qF "$SV/swift-foundation.stamp" "$T/err" || fail "without modules.txt a mismatch was not explained: $(cat "$T/err")"
cp "$T/stamp-away" "$T/tool-stamp-swift-foundation"; mv "$T/modules-away" "$SV/modules.txt"; chmod a-w "$SV"

echo "-- a view the tool cannot make, or a toolchain without a stamp: refused, before the driver"
: > "$T/mat-fails"; rm -f "$T/frontend-ran"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the driver when the view could not be made"
grep -q "recipe x does not apply" "$T/err" && grep -q "could not make the SDK view of $T/fake-sdk" "$T/err" \
  || fail "a failed view was not explained: $(cat "$T/err")"
rm -f "$T/mat-fails"
chmod u+w "$SV"
for s in swift-foundation swift-appkit; do
  mv "$SV/$s.stamp" "$T/stamp-away"; rm -f "$T/frontend-ran"; rc=0
  "$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
  [ "$rc" != 0 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the driver without the toolchain's $s stamp"
  grep -qF "no $SV/$s.stamp" "$T/err" || fail "a missing $s stamp was not explained: $(cat "$T/err")"
  mv "$T/stamp-away" "$SV/$s.stamp"
done
chmod a-w "$SV"
# Deleting the view, as the refusal says, is the fix: the next compile makes it again.
"$P/bin/swiftc" x.swift > /dev/null && [ -f "$VIEW/stamp.json" ] || fail "the next compile did not make the deleted view again"

echo "-- the importer's overlay: the view's SDK, lib.sh's YAML, one cached file a view, no temporary left"
case "$VFS" in "$CACHE"/importer-*.yaml) ;; *) fail "the YAML is at $VFS, not in $CACHE" ;; esac
[ -f "$VFS" ] || fail "the YAML $VFS is not there afterwards"
grep -qF "'$VIEW/sdk/MacOSX10.9.sdk/usr/include/dispatch'" "$VFS" || fail "the YAML does not name the view's usr/include/dispatch: $(cat "$VFS")"
grep -qF "'$P/lib/swift/recaulk-importer/dispatch/dispatch.h'" "$VFS" || fail "the YAML does not name the toolchain's importer: $(cat "$VFS")"
for f in base.h dispatch.h queue.h; do
  grep -qF "{ 'name': '$f', 'type': 'file', 'external-contents': '$VIEW/sdk/MacOSX10.9.sdk/usr/include/dispatch/$f' }" "$VFS" \
    || fail "the YAML does not name the SDK's dispatch/$f, which a case-sensitive filesystem would not find as Dispatch/$f: $(cat "$VFS")"
done
. "$REPO/lib.sh"
recaulk_vfs_yaml "$VIEW/sdk/MacOSX10.9.sdk" "$P/lib/swift/recaulk-importer" "$T/lib.yaml" || fail "recaulk_vfs_yaml failed"
cmp -s "$T/lib.yaml" "$VFS" || fail "the wrapper's YAML is not recaulk_vfs_yaml's:
$(diff "$T/lib.yaml" "$VFS")"
yamls() { ls -A "$CACHE" | grep -v '^sdk-view$' | wc -l | tr -d ' '; }
[ "$(yamls)" = 1 ] || fail "the cache holds more than the YAML and the views: $(ls -A "$CACHE")"
VFS2="$(SDKROOT="$T/other-sdk" "$P/bin/swiftc" foo.swift | argv_after -ivfsoverlay)"
[ -n "$VFS2" ] && [ "$VFS2" != "$VFS" ] || fail "another SDK's view shares the first's YAML ($VFS2)"
grep -qF "'$CACHE/sdk-view/$(sha "$T/other-sdk")/sdk/MacOSX10.9.sdk/usr/include/pthread'" "$VFS2" || fail "the other SDK's YAML does not name its view: $(cat "$VFS2")"
[ "$(yamls)" = 2 ] || fail "two views, not two YAMLs: $(ls -A "$CACHE")"
[ "$(ls -A "$CACHE/sdk-view" | wc -l | tr -d ' ')" = 2 ] || fail "two SDKs, not two views: $(ls -A "$CACHE/sdk-view")"
# Whether or not exec succeeds, nothing but the cached YAMLs and views is left: they are written before the exec.
chmod u+w "$P/bin" "$P/bin/swift-frontend"; chmod -x "$P/bin/swift-frontend"; rc=0
"$P/bin/swiftc" foo.swift > "$T/out" 2> "$T/err" || rc=$?
chmod +x "$P/bin/swift-frontend"; chmod a-w "$P/bin" "$P/bin/swift-frontend"
[ "$rc" != 0 ] || fail "a swiftc whose driver cannot run succeeded"
[ "$(yamls)" = 2 ] || fail "a failed exec left a file in the cache: $(ls -A "$CACHE")"
# A cache path with a quote would end the YAML's string early; refused, as a missing importer is, before the driver.
mkdir "$T/it's-home"; rm -f "$T/frontend-ran"; rc=0
HOME="$T/it's-home" "$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the driver with a quote in the YAML's paths"
grep -q "quote" "$T/err" || fail "a quoted path was not explained: $(cat "$T/err")"
chmod u+w "$P/lib/swift" "$P/lib/swift/recaulk-importer"; mv "$P/lib/swift/recaulk-importer" "$T/importer-away"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the driver without the importer's directory"
grep -qF "$P/lib/swift/recaulk-importer" "$T/err" || fail "a missing importer was not explained: $(cat "$T/err")"
mv "$T/importer-away" "$P/lib/swift/recaulk-importer"; chmod a-w "$P/lib/swift" "$P/lib/swift/recaulk-importer"
# Without a usable HOME (unset, no directory, read-only) the cache moves to ${TMPDIR:-/tmp}/mavergreen-swift-<uid>,
# mode 700, and the compile goes on, with the same YAML and nothing else there but the view.
mkdir -p "$T/tmpdir"; U="$(id -u)"; FB="$T/tmpdir/mavergreen-swift-$U"
fallback_check() {  # fallback_check <what> <command>... -- runs swiftc under it; the YAML and view must be in $FB
  _fc_w="$1"; shift
  rm -rf "$FB" "$T/frontend-ran"; rc=0
  "$@" > "$T/out" 2> "$T/err" || rc=$?
  [ "$rc" = 0 ] || fail "$_fc_w: swiftc failed: $(cat "$T/err")"
  [ -f "$T/frontend-ran" ] || fail "$_fc_w: the driver did not run"
  _fc_y="$(argv_after -ivfsoverlay < "$T/out")"
  case "$_fc_y" in "$FB"/importer-*.yaml) ;; *) fail "$_fc_w: the YAML is at '$_fc_y', not in $FB" ;; esac
  _fc_v="$FB/sdk-view/$(sha "$T/fake-sdk")"
  [ "$(argv_after -sdk < "$T/out")" = "$_fc_v/sdk/MacOSX10.9.sdk" ] || fail "$_fc_w: the view is not $_fc_v"
  recaulk_vfs_yaml "$_fc_v/sdk/MacOSX10.9.sdk" "$P/lib/swift/recaulk-importer" "$T/fb.yaml"
  cmp -s "$T/fb.yaml" "$_fc_y" || fail "$_fc_w: the fallback YAML is not lib.sh's"
  [ "$(ls -A "$FB" | wc -l | tr -d ' ')" = 2 ] || fail "$_fc_w: more than the YAML and the views in $FB: $(ls -A "$FB")"
  [ "$(ls -ld "$FB" | cut -c1-10)" = drwx------ ] || fail "$_fc_w: $FB is not mode 700: $(ls -ld "$FB")"
}
fallback_check "HOME unset" env -u HOME TMPDIR="$T/tmpdir" "$P/bin/swiftc" x.swift
echo "not a directory" > "$T/home-file"
fallback_check "HOME a file" env HOME="$T/home-file" TMPDIR="$T/tmpdir" "$P/bin/swiftc" x.swift
mkdir -p "$T/ro-home"; chmod 555 "$T/ro-home"
if [ "$U" != 0 ]; then fallback_check "HOME read-only" env HOME="$T/ro-home" TMPDIR="$T/tmpdir" "$P/bin/swiftc" x.swift; fi
chmod 755 "$T/ro-home"
# With a usable HOME the fallback is not touched.
rm -rf "$FB"; "$P/bin/swiftc" x.swift > /dev/null
[ ! -e "$FB" ] || fail "a usable HOME still made $FB"
# Neither usable: refused, naming it, before the driver.
rm -f "$T/frontend-ran"; rc=0
env -u HOME TMPDIR="$T/home-file" "$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the driver with no place to cache the view"
grep -q "could not write the SDK view or the importer's overlay" "$T/err" || fail "no cache place was not explained: $(cat "$T/err")"
chmod -R u+w "$P"

ln -s ../swift-toolchain/bin/swiftc "$T/mg/bin/swiftc"
ln -s "$P/bin/swiftc" "$T/links/abs-swiftc"
ln -s ../abs-swiftc "$T/links/deeper/chained-swiftc"
for s in "$T/mg/bin/swiftc" "$T/links/abs-swiftc" "$T/links/deeper/chained-swiftc"; do
  "$s" x.swift | grep -qx -- "$P/libexec/mavergreen-swift" || fail "through $s the prefix was not found"
done

# A relative link inside a directory reached through a symlinked directory: its ".." is the physical
# parent (real/), not the lexical one ($T), so a lexical cd walks out of the tree.
mkdir -p "$T/real/links"
ln -s ../../mg/swift-toolchain/bin/swiftc "$T/real/links/swiftc"
ln -s real/links "$T/alias"
"$T/alias/swiftc" x.swift | grep -qx -- "$P/libexec/mavergreen-swift" \
  || fail "through a symlinked directory ($T/alias/swiftc) the prefix was not found"

# An exported CDPATH makes a cd to a relative directory print where it went, into BIN.
( cd "$T" && CDPATH="$T" && export CDPATH && mg/bin/swiftc x.swift ) | grep -qx -- "$P/libexec/mavergreen-swift" \
  || fail "with CDPATH exported, run by a relative path, the prefix was not found"

rm -f "$T/fetched"
SDKROOT="$T/other-sdk" "$P/bin/swiftc" x.swift | grep -qx -- "$CACHE/sdk-view/$(sha "$T/other-sdk")/sdk/MacOSX10.9.sdk" \
  || fail "SDKROOT's view not used"
[ ! -f "$T/fetched" ] || fail "fetched the SDK although SDKROOT was set"

: > "$T/fetch-fails"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] || fail "ran the compiler after a failed SDK fetch: $(cat "$T/out")"
grep -q 'could not obtain the Mac OS X 10.9 SDK' "$T/err" || fail "failed fetch not explained"
rm -f "$T/fetch-fails"

# Neither a fetcher that succeeds without naming an SDK, nor an SDKROOT naming no directory, may reach
# the compiler, whose own complaint would not say that the SDK is what is missing.
: > "$T/fetch-empty"; rm -f "$T/frontend-ran"; rc=0
"$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the compiler although the fetcher named no SDK: $(cat "$T/out")"
grep -q "no Mac OS X 10.9 SDK at ''" "$T/err" || fail "an empty fetch was not explained: $(cat "$T/err")"
rm -f "$T/fetch-empty" "$T/frontend-ran"; rc=0
SDKROOT="$T/no-such-sdk" "$P/bin/swiftc" x.swift > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/frontend-ran" ] || fail "ran the compiler with SDKROOT naming no directory: $(cat "$T/out")"
grep -q "no Mac OS X 10.9 SDK at '$T/no-such-sdk'" "$T/err" || fail "a missing SDKROOT was not explained: $(cat "$T/err")"

echo "-- the driver's linker: Recaulk's archive before the driver's -lobjc -lSystem, nowhere else"
cp "$REPO/toolchain/ld" "$P/libexec/mavergreen-swift/ld"; chmod +x "$P/libexec/mavergreen-swift/ld"
cat > "$P/bin/ld64.lld" <<EOF
#!/bin/sh
: > "$T/lld-ran"
for a in "\$@"; do echo "\$a"; done
EOF
chmod +x "$P/bin/ld64.lld"
mkdir -p "$P/lib/recaulk"; : > "$P/lib/recaulk/librecaulk.a"
RK="$P/lib/recaulk/librecaulk.a"
LD="$P/libexec/mavergreen-swift/ld"
# The swift driver's line for a program (-dylib for -emit-library): its objects, the user's inputs, the
# builtins, -lobjc -lSystem, then the user's -L, -framework, -l and -Xlinker arguments.
got="$("$LD" /t/p.o u.o rt.a -syslibroot /sdk -lobjc -lSystem -arch x86_64 -L mydir -framework Foo -lfoo -lSystem -XL -o main)"
want="/t/p.o
u.o
rt.a
-syslibroot
/sdk
$RK
-lobjc
-lSystem
-arch
x86_64
-L
mydir
-framework
Foo
-lfoo
-lSystem
-XL
-o
main"
[ "$got" = "$want" ] || fail "ld's argv is
$got
wanted
$want"
got="$("$LD" /t/p.o -dylib rt.a -syslibroot /sdk -lSystem -o libp.dylib | tr '\n' ' ')"
[ "$got" = "/t/p.o -dylib rt.a -syslibroot /sdk $RK -lSystem -o libp.dylib " ] || fail "a dylib's link: $got"
# A line without -lSystem is no program the driver links (ld -v, say): it reaches lld as it was.
[ "$("$LD" -v | tr '\n' ' ')" = "-v " ] || fail "a line without -lSystem was changed: $("$LD" -v)"
[ -z "$("$LD")" ] || fail "an empty line was changed: $("$LD")"
# Through a link to the toolchain's libexec, the archive is still the toolchain's.
ln -s "$LD" "$T/links/ld"
"$T/links/ld" x.o -lSystem | grep -qxF -- "$RK" || fail "through a link, ld did not find $RK"
rm -f "$T/lld-ran"; mv "$RK" "$T/rk-away"; rc=0
"$LD" x.o -lSystem > "$T/out" 2> "$T/err" || rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/lld-ran" ] || fail "linked without the Recaulk archive: $(cat "$T/out")"
grep -qF "no Recaulk archive at $RK" "$T/err" || fail "a missing archive was not explained: $(cat "$T/err")"
mv "$T/rk-away" "$RK"
# A response file (-Xlinker @file) could hide the -lSystem the archive must precede: refused, never linked.
# An @-path that names no file (an rpath's @executable_path) is no response file, to lld or here.
got="$("$LD" x.o -rpath @executable_path/../lib -lSystem | tr '\n' ' ')"
[ "$got" = "x.o -rpath @executable_path/../lib $RK -lSystem " ] || fail "an @executable_path rpath: $got"
echo '-lSystem' > "$T/rsp"
for line in "@$T/rsp" "x.o @$T/rsp -lSystem"; do
  rm -f "$T/lld-ran"; rc=0
  # shellcheck disable=SC2086  # the line's words, as the driver passes them
  "$LD" $line > "$T/out" 2> "$T/err" || rc=$?
  [ "$rc" != 0 ] && [ ! -f "$T/lld-ran" ] || fail "linked a line with a response file ($line): $(cat "$T/out")"
  grep -qF "a response file ($T/rsp)" "$T/err" || fail "a response file was not explained: $(cat "$T/err")"
done
echo "PASS"
