#!/bin/sh
# platform: host-agnostic
# usage: sh tests/toolchain-host-test.sh
#   lib.sh's helpers for building a toolchain for either host: toolchain_host_select must name each
#   host's build dirs, checkout, product and payload and refuse any other host; compiler_patches must
#   give x86_64 every patch but 0006, arm64 every one but 0002 and 0006, and linux every one but 0002, in order;
#   toolchain_digest must hash every file of the stdlib, shims, apinotes, Recaulk importer, SDK view (tool, data,
#   stamps, modules.txt), builtins and Recaulk trees the two toolchain pkgs share, sorted, and fail on a missing
#   anchor file, a link or a path with a space; toolchain_digests_agree must accept only two equal, whole digest
#   lines, and name what differs. Two prefixes that differ only in the swift-appkit stamp differ by
#   toolchain_digest and by toolchain_cmp.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/toolchain-host.XXXXXX")"
trap 'rm -rf "$T"' EXIT
. "$REPO/lib.sh"

echo "-- toolchain_host_select: each host's names, and a refusal"
toolchain_host_select x86_64
[ "$TH_LLVM $TH_CMARK $TH_SWIFT $TH_CHECKOUT $TH_PRODUCT $TH_PAYLOAD" = "llvm-x86 cmark-x86 swift-x86 swift-compiler swift-toolchain toolchain" ] \
  || fail "x86_64: $TH_LLVM $TH_CMARK $TH_SWIFT $TH_CHECKOUT $TH_PRODUCT $TH_PAYLOAD"
toolchain_host_select arm64
[ "$TH_LLVM $TH_CMARK $TH_SWIFT $TH_CHECKOUT $TH_PRODUCT $TH_PAYLOAD" = "llvm-arm64 cmark-arm64 swift-arm64 swift-compiler-arm64 swift-toolchain-cross toolchain-cross" ] \
  || fail "arm64: $TH_LLVM $TH_CMARK $TH_SWIFT $TH_CHECKOUT $TH_PRODUCT $TH_PAYLOAD"
rc=0; toolchain_host_select x86 2> "$T/err" || rc=$?
[ "$rc" -eq 2 ] || fail "host 'x86': exit $rc, not 2"
grep -q "not 'x86'" "$T/err" || fail "did not name the bad host: $(cat "$T/err")"

echo "-- compiler_patches: the repo's patches/compiler, per host"
got="$(compiler_patches x86_64 "$REPO/patches/compiler" | sed 's|.*/||' | tr '\n' ' ')"
[ "$got" = "0001-accept-10.9-sdk.patch 0002-hosttools-rpath-loader-path.patch 0003-runtime-versions-macos-10.9.patch 0004-escaping-closure-check-filename-length.patch 0005-isolation-default-arg-caller-side.patch 0007-imported-property-objc-type-from-header.patch " ] || fail "x86_64 takes [$got]"
got="$(compiler_patches arm64 "$REPO/patches/compiler" | sed 's|.*/||' | tr '\n' ' ')"
[ "$got" = "0001-accept-10.9-sdk.patch 0003-runtime-versions-macos-10.9.patch 0004-escaping-closure-check-filename-length.patch 0005-isolation-default-arg-caller-side.patch 0007-imported-property-objc-type-from-header.patch " ] || fail "arm64 takes [$got]"
got="$(compiler_patches linux "$REPO/patches/compiler" | sed 's|.*/||' | tr '\n' ' ')"
[ "$got" = "0001-accept-10.9-sdk.patch 0003-runtime-versions-macos-10.9.patch 0004-escaping-closure-check-filename-length.patch 0005-isolation-default-arg-caller-side.patch 0006-linux-libstdcxx-no-stdlib-target.patch 0007-imported-property-objc-type-from-header.patch " ] || fail "linux takes [$got]"
mkdir -p "$T/p"; for n in 0001-a 0002-b 0003-c; do : > "$T/p/$n.patch"; done
got="$(compiler_patches arm64 "$T/p" | sed 's|.*/||' | tr '\n' ' ')"
[ "$got" = "0001-a.patch 0003-c.patch " ] || fail "arm64 takes [$got] of 0001-0003: a later patch is both hosts'"
rc=0; compiler_patches ppc "$T/p" > /dev/null 2>&1 || rc=$?; [ "$rc" -eq 2 ] || fail "host 'ppc': exit $rc, not 2"
mkdir -p "$T/none"
rc=0; compiler_patches x86_64 "$T/none" > /dev/null 2>&1 || rc=$?; [ "$rc" -eq 1 ] || fail "no patches: exit $rc, not 1"
rm "$T/p/0001-a.patch" "$T/p/0003-c.patch"
rc=0; compiler_patches arm64 "$T/p" > /dev/null 2>&1 || rc=$?; [ "$rc" -eq 1 ] || fail "only 0002 left, arm64: exit $rc, not 1"

echo "-- toolchain_digest: every file of the shared trees, sorted by path, or a failure naming what is wrong"
P="$T/tc"; M="$P/lib/swift/macosx"
mkdir -p "$M/Swift.swiftmodule" "$M/Darwin.swiftmodule" "$M/ObjectiveC.swiftmodule" "$M/Dispatch.swiftmodule" "$M/CoreFoundation.swiftmodule" "$M/CoreGraphics.swiftmodule" "$M/Foundation.swiftmodule" "$M/AppKit.swiftmodule" "$M/_Concurrency.swiftmodule" "$M/_Builtin_float.swiftmodule" "$P/lib/swift/shims" "$P/lib/swift/apinotes" "$P/lib/swift/recaulk-importer/dispatch" "$P/lib/swift/sdk-view/bin" "$P/lib/clang/21/include" "$P/lib/clang/21/lib/darwin" "$P/lib/recaulk" "$P/bin"
echo core > "$M/libswiftCore.dylib"; echo onone > "$M/libswiftSwiftOnoneSupport.dylib"; echo lay > "$M/layouts-x86_64.yaml"
echo dar > "$M/libswiftDarwin.dylib"; echo objc > "$M/libswiftObjectiveC.dylib"
echo conc > "$M/libswift_Concurrency.dylib"; echo disp > "$M/libswiftDispatch.dylib"; echo dimod > "$M/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule"
echo cf > "$M/libswiftCoreFoundation.dylib"; echo cg > "$M/libswiftCoreGraphics.dylib"; echo fd > "$M/libswiftFoundation.dylib"
echo cfmod > "$M/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule"; echo cgmod > "$M/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule"
echo fdmod > "$M/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule"
echo ak > "$M/libswiftAppKit.dylib"; echo akmod > "$M/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule"
echo akapn > "$P/lib/swift/apinotes/AppKit.apinotes"; echo svmods > "$P/lib/swift/sdk-view/modules.txt"
echo sva > "$P/lib/swift/sdk-view/swift-appkit.stamp"
echo cmod > "$M/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule"; echo bmod > "$M/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule"
echo dmod > "$M/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule"; echo omod > "$M/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule"
echo mod > "$M/Swift.swiftmodule/x86_64-apple-macos.swiftmodule"; echo api > "$M/Swift.swiftmodule/x86_64-apple-macos.swiftinterface"
echo map > "$P/lib/swift/shims/module.modulemap"; echo int > "$P/lib/swift/shims/SwiftStdint.h"
echo cgapn > "$P/lib/swift/apinotes/CoreGraphics.apinotes"; echo fdapn > "$P/lib/swift/apinotes/Foundation.apinotes"
echo apn > "$P/lib/swift/apinotes/Dispatch.apinotes"; echo imp > "$P/lib/swift/recaulk-importer/dispatch/dispatch.h"
echo impm > "$P/lib/swift/recaulk-importer/Dispatch.modulemap"
echo svb > "$P/lib/swift/sdk-view/bin/recaulk-materialize"; echo svs > "$P/lib/swift/sdk-view/swift-foundation.stamp"
echo rt > "$P/lib/clang/21/lib/darwin/libclang_rt.osx.a"
echo rk > "$P/lib/recaulk/librecaulk.a"; echo rkn > "$P/lib/recaulk/notices.tsv"; echo rkv > "$P/lib/recaulk/VERSION"
# Not shared, so not digested: clang's headers (each LLVM build's own), the tools, and the link to clang's dir.
echo hdr > "$P/lib/clang/21/include/stddef.h"; echo fe > "$P/bin/swift-frontend"; ln -s ../clang/21 "$P/lib/swift/clang"
h() { printf '%s\n' "$1" | shasum -a 256 | awk '{ print $1 }'; }
want="lib/clang/21/lib/darwin/libclang_rt.osx.a=$(h rt)"
want="$want lib/recaulk/VERSION=$(h rkv) lib/recaulk/librecaulk.a=$(h rk) lib/recaulk/notices.tsv=$(h rkn)"
want="$want lib/swift/apinotes/AppKit.apinotes=$(h akapn)"
want="$want lib/swift/apinotes/CoreGraphics.apinotes=$(h cgapn) lib/swift/apinotes/Dispatch.apinotes=$(h apn)"
want="$want lib/swift/apinotes/Foundation.apinotes=$(h fdapn)"
want="$want lib/swift/macosx/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule=$(h akmod)"
want="$want lib/swift/macosx/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule=$(h cfmod)"
want="$want lib/swift/macosx/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule=$(h cgmod)"
want="$want lib/swift/macosx/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule=$(h dmod)"
want="$want lib/swift/macosx/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule=$(h dimod)"
want="$want lib/swift/macosx/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule=$(h fdmod)"
want="$want lib/swift/macosx/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule=$(h omod)"
want="$want lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftinterface=$(h api)"
want="$want lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule=$(h mod)"
want="$want lib/swift/macosx/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule=$(h bmod)"
want="$want lib/swift/macosx/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule=$(h cmod)"
want="$want lib/swift/macosx/layouts-x86_64.yaml=$(h lay)"
want="$want lib/swift/macosx/libswiftAppKit.dylib=$(h ak)"
want="$want lib/swift/macosx/libswiftCore.dylib=$(h core) lib/swift/macosx/libswiftCoreFoundation.dylib=$(h cf)"
want="$want lib/swift/macosx/libswiftCoreGraphics.dylib=$(h cg) lib/swift/macosx/libswiftDarwin.dylib=$(h dar)"
want="$want lib/swift/macosx/libswiftDispatch.dylib=$(h disp) lib/swift/macosx/libswiftFoundation.dylib=$(h fd)"
want="$want lib/swift/macosx/libswiftObjectiveC.dylib=$(h objc) lib/swift/macosx/libswiftSwiftOnoneSupport.dylib=$(h onone)"
want="$want lib/swift/macosx/libswift_Concurrency.dylib=$(h conc)"
want="$want lib/swift/recaulk-importer/Dispatch.modulemap=$(h impm) lib/swift/recaulk-importer/dispatch/dispatch.h=$(h imp)"
want="$want lib/swift/sdk-view/bin/recaulk-materialize=$(h svb) lib/swift/sdk-view/modules.txt=$(h svmods)"
want="$want lib/swift/sdk-view/swift-appkit.stamp=$(h sva) lib/swift/sdk-view/swift-foundation.stamp=$(h svs)"
want="$want lib/swift/shims/SwiftStdint.h=$(h int) lib/swift/shims/module.modulemap=$(h map)"
got="$(toolchain_digest "$P")" || fail "toolchain_digest failed on a whole tree"
[ "$got" = "$want" ] || fail "digest is
  '$got', not
  '$want'"
echo mod2 > "$M/Swift.swiftmodule/x86_64-apple-macos.swiftmodule"
[ "$(toolchain_digest "$P")" != "$want" ] || fail "a changed swiftmodule left the digest as it was"
echo mod > "$M/Swift.swiftmodule/x86_64-apple-macos.swiftmodule"
for a in lib/clang/21/lib/darwin/libclang_rt.osx.a lib/recaulk/librecaulk.a lib/recaulk/notices.tsv lib/swift/macosx/libswiftCore.dylib \
         lib/swift/macosx/libswiftSwiftOnoneSupport.dylib lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule \
         lib/swift/shims/module.modulemap lib/swift/macosx/libswiftDarwin.dylib lib/swift/macosx/libswiftObjectiveC.dylib \
         lib/swift/macosx/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule \
         lib/swift/macosx/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule lib/swift/macosx/libswift_Concurrency.dylib \
         lib/swift/macosx/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule \
         lib/swift/macosx/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule lib/swift/macosx/libswiftDispatch.dylib \
         lib/swift/macosx/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule lib/swift/apinotes/Dispatch.apinotes \
         lib/swift/recaulk-importer/dispatch/dispatch.h lib/swift/macosx/libswiftCoreFoundation.dylib \
         lib/swift/macosx/libswiftCoreGraphics.dylib lib/swift/macosx/libswiftFoundation.dylib \
         lib/swift/macosx/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule \
         lib/swift/macosx/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule \
         lib/swift/macosx/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule lib/swift/apinotes/Foundation.apinotes \
         lib/swift/apinotes/CoreGraphics.apinotes lib/swift/macosx/libswiftAppKit.dylib \
         lib/swift/macosx/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule lib/swift/apinotes/AppKit.apinotes \
         lib/swift/sdk-view/swift-foundation.stamp lib/swift/sdk-view/swift-appkit.stamp lib/swift/sdk-view/modules.txt; do
  mv "$P/$a" "$T/held"
  if toolchain_digest "$P" > "$T/out" 2> "$T/err"; then fail "digested a prefix without $a: $(cat "$T/out")"; fi
  grep -q "$P/$a" "$T/err" || fail "did not name the missing $a: $(cat "$T/err")"
  mv "$T/held" "$P/$a"
done
ln -s libswiftCore.dylib "$M/libswiftCompat.dylib"
if toolchain_digest "$P" > "$T/out" 2> "$T/err"; then fail "digested a tree holding a link: $(cat "$T/out")"; fi
grep -q 'libswiftCompat.dylib' "$T/err" || fail "did not name the link: $(cat "$T/err")"
rm "$M/libswiftCompat.dylib"
echo sp > "$P/lib/swift/shims/Sp ace.h"
if toolchain_digest "$P" > "$T/out" 2> "$T/err"; then fail "digested a path holding a space: $(cat "$T/out")"; fi
grep -q 'Sp ace.h' "$T/err" || fail "did not name the path holding a space: $(cat "$T/err")"
rm "$P/lib/swift/shims/Sp ace.h"
[ "$(toolchain_digest "$P")" = "$want" ] || fail "the restored tree's digest is not the first one"

echo "-- two prefixes that differ only in the swift-appkit stamp: the digests disagree, naming it, and toolchain_cmp says so"
cp -R "$P" "$T/tc2"
echo sva2 > "$T/tc2/lib/swift/sdk-view/swift-appkit.stamp"
d2="$(toolchain_digest "$T/tc2")" || fail "toolchain_digest failed on the second prefix"
if toolchain_digests_agree "$want" "$d2" 2> "$T/err"; then fail "the digests agree across two swift-appkit stamps"; fi
grep -q "> lib/swift/sdk-view/swift-appkit.stamp=$(h sva2)" "$T/err" || fail "did not name the swift-appkit stamp: $(cat "$T/err")"
if toolchain_cmp "$P" "$T/tc2" > "$T/out"; then fail "toolchain_cmp accepted two swift-appkit stamps: $(cat "$T/out")"; fi
[ "$(cat "$T/out")" = "differ: lib/swift/sdk-view/swift-appkit.stamp" ] || fail "toolchain_cmp said: $(cat "$T/out")"

echo "-- toolchain_digests_agree: equal whole lines only, naming what differs"
toolchain_digests_agree "$want" "$want" || fail "refused two equal lines"
other="$(printf '%s\n' "$want" | sed "s|layouts-x86_64.yaml=$(h lay)|layouts-x86_64.yaml=$(h other)|")"
[ "$other" != "$want" ] || fail "the test's other line is the same line"
if toolchain_digests_agree "$want" "$other" 2> "$T/err"; then fail "accepted two different lines"; fi
grep -q 'they differ' "$T/err" || fail "did not say they differ: $(cat "$T/err")"
grep -q "layouts-x86_64.yaml=$(h other)" "$T/err" || fail "did not name the entry that differs: $(cat "$T/err")"
if grep -q "libswiftCore.dylib=" "$T/err"; then fail "named an entry that agrees: $(cat "$T/err")"; fi
if toolchain_digests_agree "" "" 2>/dev/null; then fail "accepted two empty lines"; fi
if toolchain_digests_agree "$want x=$(h x)" "$want x=$(h x)" 2>/dev/null; then fail "accepted two equal lines with an entry outside lib/"; fi
# Partial: each anchor dropped, a hash cut short, and the three-file line this check once took.
for a in 'lib/clang/21/lib/darwin/libclang_rt.osx.a' 'lib/recaulk/librecaulk.a' 'lib/recaulk/notices.tsv' 'lib/swift/macosx/libswiftCore.dylib' \
         'lib/swift/macosx/libswiftSwiftOnoneSupport.dylib' 'lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule' \
         'lib/swift/shims/module.modulemap' 'lib/swift/macosx/libswiftDarwin.dylib' 'lib/swift/macosx/libswiftObjectiveC.dylib' \
         'lib/swift/macosx/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule' \
         'lib/swift/macosx/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule' 'lib/swift/macosx/libswift_Concurrency.dylib' \
         'lib/swift/macosx/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule' \
         'lib/swift/macosx/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule' 'lib/swift/macosx/libswiftDispatch.dylib' \
         'lib/swift/macosx/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule' 'lib/swift/apinotes/Dispatch.apinotes' \
         'lib/swift/recaulk-importer/dispatch/dispatch.h' 'lib/swift/macosx/libswiftCoreFoundation.dylib' \
         'lib/swift/macosx/libswiftCoreGraphics.dylib' 'lib/swift/macosx/libswiftFoundation.dylib' \
         'lib/swift/macosx/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule' \
         'lib/swift/macosx/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule' \
         'lib/swift/macosx/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule' 'lib/swift/apinotes/Foundation.apinotes' \
         'lib/swift/apinotes/CoreGraphics.apinotes' 'lib/swift/macosx/libswiftAppKit.dylib' \
         'lib/swift/macosx/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule' 'lib/swift/apinotes/AppKit.apinotes' \
         'lib/swift/sdk-view/swift-foundation.stamp' 'lib/swift/sdk-view/swift-appkit.stamp' 'lib/swift/sdk-view/modules.txt'; do
  part="$(printf '%s\n' "$want" | tr ' ' '\n' | grep -v "^$a=" | tr '\n' ' ' | sed 's/ $//')"
  [ "$part" != "$want" ] || fail "the test did not drop $a"
  if toolchain_digests_agree "$part" "$part" 2> "$T/err"; then fail "accepted two equal lines without $a"; fi
  grep -q "${a##*/}" "$T/err" || fail "did not name the missing $a: $(cat "$T/err")"
done
if toolchain_digests_agree "$part" "$want" 2> "$T/err"; then fail "accepted a partial line against a whole one"; fi
grep -q "the first line is not" "$T/err" || fail "did not say the first line is partial: $(cat "$T/err")"
if toolchain_digests_agree "$want" "$part" 2> "$T/err"; then fail "accepted a whole line against a partial one"; fi
grep -q "the second line is not" "$T/err" || fail "did not say the second line is partial: $(cat "$T/err")"
cut="${want%?}"
zs="zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz"
nothex="$(printf '%s\n' "$want" | sed "s|layouts-x86_64.yaml=$(h lay)|layouts-x86_64.yaml=$zs|")"
[ "$nothex" != "$want" ] || fail "the test did not replace a hash"
if toolchain_digests_agree "$nothex" "$nothex" 2>/dev/null; then fail "accepted two equal lines with a hash that is not hex"; fi
if toolchain_digests_agree "$cut" "$cut" 2>/dev/null; then fail "accepted two equal lines whose last hash is cut short"; fi
if toolchain_digests_agree "$want " "$want " 2>/dev/null; then fail "accepted two equal lines with an empty entry"; fi
old="libswiftCore.dylib=$(h core) libswiftSwiftOnoneSupport.dylib=$(h onone) libclang_rt.osx.a=$(h rt)"
if toolchain_digests_agree "$old" "$old" 2>/dev/null; then fail "accepted two equal three-file lines"; fi
echo "PASS"
