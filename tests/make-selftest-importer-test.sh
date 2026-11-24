#!/bin/sh
# platform: host-agnostic
# usage: sh tests/make-selftest-importer-test.sh
#   make-selftest.sh's default mode (the swift.org compiler, whose swiftc is not this repo's wrapper) must hand
#   the compiler `-Xcc -ivfsoverlay -Xcc <yaml>` when RECAULK_IMPORTER names a toolchain's
#   lib/swift/recaulk-importer, the YAML lib.sh's recaulk_vfs_yaml writes for the 10.9 SDK and that directory,
#   then `-Xcc -ivfsoverlay -Xcc <json>` when SDK_VIEW names the SDK view the overlays were built with (unset, the
#   build root's overlays/sdk-metadata/appkit/overlay.json, the AppKit view, when there;
#   when not, a one-line warning naming it, even with the Foundation view there), and
#   `-Xcc -iapinotes-modules -Xcc <dir>` when APINOTES does, on every compile; none, when none is set and the build root has no overlays/ (else that root's importer directory, SDK view and apinotes); every compile has its own private -module-cache-path, which is removed;
#   a name that is no directory (no file, for SDK_VIEW and OBJCXX_SDK_VIEW) is refused before anything is compiled; and no temporary YAML is left behind.
#   An objc/<dir>/ caller's library, every build of it, and its mrc, arc, mrc-modules and arc-modules compiles read
#   SDK_VIEW's view; its objcxx and objcxx-modules compiles (clang's) read OBJCXX_SDK_VIEW's (unset, and SDK_VIEW the
#   build root's AppKit view, the build root's overlays/sdk-metadata/foundation/overlay.json, else SDK_VIEW's), and
#   each compile reads one view.
#   A fake compiler records its arguments and reads the YAML while it runs, and a fake clang its own. SKIPs without a shipyard.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
( . "$REPO/msc.sh" ) >/dev/null 2>&1 || { echo "no shipyard -- skipping"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/make-selftest-importer.XXXXXX")"
trap 'rm -rf "$T"' EXIT
. "$REPO/msc.sh"
SDK="$(MAVERICKS_SDK_SETTINGS_JSON=1 sh "$SHIPYARD/fetch_sdk.sh")" || { echo "no 10.9 SDK -- skipping"; exit 77; }
mkdir -p "$T/tc/usr/bin" "$T/work/stdlib-build/lib/swift/macosx/x86_64" "$T/src" "$T/imp" "$T/apn" "$T/tmp"
: > "$T/work/stdlib-build/lib/swift/macosx/x86_64/libswiftCore.dylib"
printf 'print(1)\n' > "$T/src/t.swift"
cat > "$T/tc/usr/bin/swiftc" <<EOF2
#!/bin/sh
printf '<%s>' "\$@" >> "$T/argv"; echo >> "$T/argv"
y=""; while [ \$# -gt 0 ]; do case "\$1" in -ivfsoverlay) [ -n "\$y" ] || y="\$3"; shift ;; -o) printf '#!/bin/sh\nexit 0\n' > "\$2"; chmod +x "\$2"; shift ;; esac; shift; done
[ -z "\$y" ] || cp "\$y" "$T/yaml-seen"
EOF2
chmod +x "$T/tc/usr/bin/swiftc"
run() {  # run <env assignments>... -- the default mode over the fake toolchain
  env TC="$T/tc/usr" SWIFT_WORK="$T/work" DIST="$T/dist" SELFTEST_SRC="$T/src" TMPDIR="$T/tmp" "$@" sh "$REPO/make-selftest.sh" > "$T/log" 2>&1
}

rm -f "$T/argv"
run || { cat "$T/log"; fail "make-selftest.sh failed with no importer"; }
! grep -q -e '-ivfsoverlay\|-iapinotes-modules' "$T/argv" || fail "importer flags without the variables: $(cat "$T/argv")"
[ "$(grep -c "$T/work/overlays/sdk-metadata/appkit/overlay.json" "$T/log")" = 1 ] \
  || fail "no one-line warning naming the missing SDK view: $(cat "$T/log")"

rm -f "$T/argv" "$T/yaml-seen"
run RECAULK_IMPORTER="$T/imp" APINOTES="$T/apn" || { cat "$T/log"; fail "make-selftest.sh failed with the importer"; }
[ "$(grep -c . "$T/argv")" = 2 ] || fail "not two compiles (-O, -Onone): $(cat "$T/argv")"
while IFS= read -r line; do
  case "$line" in *"<-Xcc><-ivfsoverlay><-Xcc><"*"><-Xcc><-iapinotes-modules><-Xcc><$T/apn>"*) ;; *) fail "a compile lacks the flags: $line" ;; esac
done < "$T/argv"
. "$REPO/lib.sh"
recaulk_vfs_yaml "$SDK" "$T/imp" "$T/want.yaml" || fail "recaulk_vfs_yaml failed"
cmp -s "$T/want.yaml" "$T/yaml-seen" || fail "the compiler read another YAML than lib.sh's: $(cat "$T/yaml-seen")"
[ -z "$(ls -A "$T/tmp")" ] || fail "a temporary file is left in TMPDIR: $(ls -A "$T/tmp")"

# Unset, the build root's own (build.sh leaves them under work/overlays), and always a private module cache.
grep -q '<-module-cache-path><' "$T/argv" || fail "no private -module-cache-path: $(cat "$T/argv")"
mkdir -p "$T/work/overlays/recaulk-importer" "$T/work/overlays/src/apinotes"
rm -f "$T/argv" "$T/yaml-seen"
run || { cat "$T/log"; fail "make-selftest.sh failed with the build root's importer"; }
while IFS= read -r line; do
  case "$line" in *"<-Xcc><-ivfsoverlay><-Xcc><"*"><-Xcc><-iapinotes-modules><-Xcc><$T/work/overlays/src/apinotes>"*) ;; *) fail "a compile lacks the build root's importer flags: $line" ;; esac
done < "$T/argv"
[ -s "$T/yaml-seen" ] || fail "the compiler read no YAML from the build root's importer"
[ -z "$(ls -A "$T/tmp")" ] || fail "a temporary file is left in TMPDIR: $(ls -A "$T/tmp")"
grep -q "$T/work/overlays/sdk-metadata/appkit/overlay.json" "$T/log" || fail "no warning naming the build root's missing SDK view: $(cat "$T/log")"

# The SDK view the overlays were built with: the build root's AppKit view (layered on the Foundation one), after
# the importer's YAML, and SDK_VIEW overrides it.
FV="$T/work/overlays/sdk-metadata/foundation/overlay.json" AV="$T/work/overlays/sdk-metadata/appkit/overlay.json"
mkdir -p "$T/work/overlays/sdk-metadata/foundation" "$T/work/overlays/sdk-metadata/appkit"
echo '{}' > "$FV"
rm -f "$T/argv"
run || { cat "$T/log"; fail "make-selftest.sh failed with the Foundation view alone"; }
! grep -q -e "sdk-metadata/foundation" "$T/argv" || fail "a test took the Foundation view, not the AppKit one: $(cat "$T/argv")"
grep -q "$AV" "$T/log" || fail "no warning naming the missing AppKit view: $(cat "$T/log")"
echo '{}' > "$AV"; echo '{}' > "$T/other-view.json"
rm -f "$T/argv" "$T/yaml-seen"
run || { cat "$T/log"; fail "make-selftest.sh failed with the build root's SDK view"; }
[ "$(grep -c . "$T/argv")" = 2 ] || fail "not two compiles (-O, -Onone): $(cat "$T/argv")"
while IFS= read -r line; do
  case "$line" in *"<-Xcc><-ivfsoverlay><-Xcc><"*"><-Xcc><-ivfsoverlay><-Xcc><$AV><-Xcc><-iapinotes-modules><-Xcc><$T/work/overlays/src/apinotes>"*) ;;
    *) fail "a compile lacks the build root's SDK view after the importer's YAML: $line" ;; esac
done < "$T/argv"
[ -s "$T/yaml-seen" ] && ! cmp -s "$T/yaml-seen" "$AV" || fail "the importer's YAML is not the first overlay"
! grep -q "sdk-metadata/.*overlay.json" "$T/log" || fail "warned of an SDK view that is there: $(cat "$T/log")"
rm -f "$T/argv"
run SDK_VIEW="$T/other-view.json" || { cat "$T/log"; fail "make-selftest.sh failed with SDK_VIEW"; }
while IFS= read -r line; do
  case "$line" in *"<-ivfsoverlay><-Xcc><$T/other-view.json>"*) ;; *) fail "SDK_VIEW did not override the build root's: $line" ;; esac
  case "$line" in *"$AV"*) fail "the build root's SDK view, though SDK_VIEW names another: $line" ;; esac
done < "$T/argv"

# An Objective-C caller (objc/<dir>/): its library and its plain-Objective-C compiles read the AppKit view; its
# Objective-C++ compiles, the Foundation view (OBJCXX_SDK_VIEW overrides it).
mkdir -p "$T/osrc/objc/hb" "$T/c22/bin"
printf '%s\n' 'import Foundation' > "$T/osrc/objc/hb/Lib.swift"; printf '%s\n' 'int main(void){return 0;}' > "$T/osrc/objc/hb/main.m"
printf '#!/bin/sh\nprintf "<%%s>" "$@" >> "%s/cc-argv"; echo >> "%s/cc-argv"\nwhile [ $# -gt 0 ]; do case "$1" in -o) : > "$2"; chmod +x "$2"; shift 2;; *) shift;; esac; done\n' "$T" "$T" > "$T/c22/bin/clang"
chmod +x "$T/c22/bin/clang"
objc_views() {  # objc_views <view of the library and of mrc..arc-modules> <view of objcxx, objcxx-modules>
  [ "$(grep -c -- '<-module-name><hb>' "$T/argv")" = 6 ] || fail "hb's library was not built once per variant: $(cat "$T/argv")"
  grep -- '<-module-name><hb>' "$T/argv" > "$T/hb-argv"
  while IFS= read -r line; do
    case "$line" in *"<-Xcc><-ivfsoverlay><-Xcc><$1><"*) ;; *) fail "a build of hb's library does not read $1: $line" ;; esac
  done < "$T/hb-argv"
  for v in mrc arc mrc-modules arc-modules objcxx objcxx-modules; do
    want="$1"; case "$v" in objcxx*) want="$2" ;; esac
    c="$(grep -- "/main-$v\.o>\$" "$T/cc-argv")" || fail "no compile for $v: $(cat "$T/cc-argv")"
    case "$c" in *"<-ivfsoverlay><$want>"*) ;; *) fail "$v's compile does not read $want: $c" ;; esac
    [ "$(printf '%s\n' "$c" | grep -o '<-ivfsoverlay>' | wc -l | tr -d ' ')" = 1 ] || fail "$v's compile reads more than one view: $c"
  done
}
rm -f "$T/argv" "$T/cc-argv"
run SELFTEST_SRC="$T/osrc" CLANG22_PREFIX="$T/c22" || { cat "$T/log"; fail "make-selftest.sh failed with an ObjC caller"; }
objc_views "$AV" "$FV"
rm -f "$T/argv" "$T/cc-argv"
run SELFTEST_SRC="$T/osrc" CLANG22_PREFIX="$T/c22" OBJCXX_SDK_VIEW="$T/other-view.json" || { cat "$T/log"; fail "make-selftest.sh failed with OBJCXX_SDK_VIEW"; }
objc_views "$AV" "$T/other-view.json"
rm -f "$T/argv" "$T/cc-argv"
run SELFTEST_SRC="$T/osrc" CLANG22_PREFIX="$T/c22" SDK_VIEW="$T/other-view.json" || { cat "$T/log"; fail "make-selftest.sh failed with SDK_VIEW and an ObjC caller"; }
objc_views "$T/other-view.json" "$T/other-view.json"
rm -f "$T/argv" "$T/cc-argv"
rm "$FV"
run SELFTEST_SRC="$T/osrc" CLANG22_PREFIX="$T/c22" || { cat "$T/log"; fail "make-selftest.sh failed with an ObjC caller and no Foundation view"; }
objc_views "$AV" "$AV"
rm -f "$T/argv"
if run OBJCXX_SDK_VIEW="$T/no-such-view.json"; then fail "OBJCXX_SDK_VIEW naming no file was accepted"; fi
grep -q "$T/no-such-view.json" "$T/log" || fail "OBJCXX_SDK_VIEW's missing file was not named: $(cat "$T/log")"
[ ! -e "$T/argv" ] || fail "compiled with OBJCXX_SDK_VIEW naming no file"
rm -rf "$T/work/overlays"

for v in RECAULK_IMPORTER APINOTES; do
  rm -f "$T/argv"
  if run "$v=$T/no-such-dir"; then fail "$v naming no directory was accepted"; fi
  grep -q "$T/no-such-dir" "$T/log" || fail "$v's missing directory was not named: $(cat "$T/log")"
  [ ! -e "$T/argv" ] || fail "compiled with $v naming no directory"
done
rm -f "$T/argv"
if run SDK_VIEW="$T/no-such-view.json"; then fail "SDK_VIEW naming no file was accepted"; fi
grep -q "$T/no-such-view.json" "$T/log" || fail "SDK_VIEW's missing file was not named: $(cat "$T/log")"
[ ! -e "$T/argv" ] || fail "compiled with SDK_VIEW naming no file"
echo PASS
