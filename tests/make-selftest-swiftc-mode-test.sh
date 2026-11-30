#!/bin/sh
# platform: host-agnostic
# usage: sh tests/make-selftest-swiftc-mode-test.sh
#   make-selftest.sh with SWIFTC= must invoke that compiler with nothing but -O|-Onone, the source and
#   -o, for every tests/*.swift (this repo's toolchain has the Darwin and ObjectiveC overlays), and after
#   them the flags of a `// swiftc: <flags>` line among the test's leading comment lines, which may name
#   only -parse-as-library (any other flag fails the bundle); a leading `// selftest: also -swift-version 6`
#   line builds the test again, those flags last, into <name>-swift6 and <name>-swift6-Onone (any other
#   flags on that line fail the bundle); a test whose first line is
#   `// selftest: skip: <reason>` is not built, in any mode, and the reason is printed. A test whose leading
#   comment lines hold `// selftest: needs the SDK view` (lib.sh's selftest_corpus_without_view) is built like any
#   other, with the compiler's own flags only, as its swiftc applies the AppKit view itself, and nothing is
#   reported skipped for it; with SDK_VIEW (a directory recaulk-materialize made) it is built through that view
#   instead, after its own flags: -sdk <view>/sdk/MacOSX10.9.sdk, the importer's
#   YAML (lib.sh's recaulk_vfs_yaml, of RECAULK_IMPORTER) for that SDK, and <view>/overlay.json, the other tests
#   still without it; so is an objc/<dir>/ caller one of whose Swift files is so marked. With
#   SWIFT_RUNTIME_PREFIX set too, each
#   compile must also ask for header padding, and each binary's installed-runtime rpath must be replaced
#   by the prefix's; a replacement that fails must fail the bundle, and a prefix that is relative or holds
#   no libswiftCore.dylib is refused before anything is compiled. The replacement is INSTALL_NAME_TOOL's,
#   else clang22's llvm-install-name-tool where CLANG22_PREFIX has one (OS X 10.9's install_name_tool is a
#   Command Line Tools stub), else install_name_tool's from PATH. With SELFTEST_SUPPORT=<dir> too
#   (scripts/stage-selftest-support.sh's layout), each upstream/<layer>/<path>.args test must also be built,
#   at -O and -Onone, with its compile-line's arguments kept one apiece and the support modules and
#   libraries searched, into upstream/bin/<layer>-<name>[-Onone], whose rpath reaches the bundle's lib/
#   (a test's further variants, <path>.<n>.args, into <layer>-<name>-v<n>[-Onone]),
#   where <dir>/lib is copied; a variant with a <path>.check (<path>.<n>.check) also gets
#   upstream/check/<name>.args, its FileCheck options (the .check less its first line), and
#   upstream/check/<name>.swift, the source FileCheck reads (for a .gyb, the .gyb itself), one for both
#   -O and -Onone, named as the binary less -Onone; two tests of one name, or a <dir> without lib/, are refused before anything
#   is compiled. Upstream's concurrency layer is built in SWIFTC= mode and skipped, saying so, in the default
#   mode, whose swift.org compiler refuses its 10.9 async code. A layer staged with upstream/<layer>/needs-the-SDK-view
#   (its list is marked so) is built like any other in SWIFTC= mode, and with SDK_VIEW it is built through that
#   view (as above), the other layers still without it. Each objc/<dir>/ beside the tests is built by
#   lib.sh's objc_caller_build, six ways, with CLANG22_PREFIX's clang: its library's swiftc call takes the header
#   and install-name flags (and, with SWIFT_RUNTIME_PREFIX, the padding and rpath replacement), each variant's
#   compile its -fobjc-arc, -fmodules and -x objective-c++ as named, and never -fno-cxx-modules or an
#   OBJC_CALLER_NOTE (clang22's own clang.cfg turns C++ modules off, and a clang22 whose clang.cfg does not, one
#   before 22.1.8-mavericks.28, is refused before any caller is built, naming the clang22 it needs). The clang22 is
#   CLANG22_PREFIX's, else the mode's (MAVERICKS_MODE, else shipyard's mavericks_mode.sh): the native
#   /usr/local/mavergreen/clang22 for mavericks, fetch-clang22.sh's for modern; another mode is refused. Each link
#   Cocoa and the
#   rpaths @loader_path/. and the runtime's, an ObjC++ one as C++; each clang compile reads the SDK through a view
#   (-isysroot <view>/sdk/MacOSX10.9.sdk -ivfsoverlay <view>/overlay.json): SDK_VIEW, which reaches the library's
#   swiftc too, or without it the view SWIFTC applies of its own (the -sdk its -### names), the objcxx compiles'
#   as every other's (OBJCXX_SDK_VIEW, retired, changes nothing); a missing clang22, or a caller that does not build, fails the bundle, naming it.
#   With SWIFT_HOST_TOOLCHAIN (a toolchain prefix, as build.sh's) the default mode compiles with that prefix's swift-frontend, this repo's compiler, and so
#   builds every test, those that need compiler patch 0003 and upstream's concurrency tests included, on a Mac
#   and on Linux; a prefix without bin/dsymutil (which swiftc -g links through) is refused before anything is
#   compiled. On Linux (a fake uname) the default mode without SWIFT_HOST_TOOLCHAIN is refused before
#   anything is compiled, and SWIFTC= mode's rpath replacement is INSTALL_NAME_TOOL's or clang22's
#   llvm-install-name-tool, never install_name_tool's from PATH: without either it is refused before anything
#   is compiled. Each cmake/<dir>/ beside the tests that holds a BEHAVIOURS file (the iTerm2 fixture; the module's
#   sample, which has none, is left alone) is configured in SWIFTC= mode with shipyard-cmake -G Ninja, the toolchain
#   prefix SWIFTC's link leads to as CMAKE_PREFIX_PATH, CLANG22_PREFIX's clang, the SDK of the toolchain's fetch_sdk.sh
#   (with SDKSettings.json), 10.9 and x86_64, then built and installed into the bundle: bin/iterm2_fixture and both
#   frameworks beside it, each binary (no link, no resource) with the staged runtime's rpath; SELFTEST_CMAKE_BUILD
#   keeps the build directory. Without shipyard-cmake on PATH, and in the default mode, the fixtures are skipped,
#   saying so. A fake compiler, a fake clang, a fake shipyard-cmake and fake install_name_tools record their calls.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/swiftc-mode.XXXXXX")"
trap 'rm -rf "$T"' EXIT
cat > "$T/fake-swiftc" <<EOF2
#!/bin/sh
case " \$* " in *" -### "*) echo "$T/fake-frontend -frontend -typecheck -sdk $T/own-view/sdk/MacOSX10.9.sdk -module-name v"; exit 0 ;; esac
echo "\$*" >> "$T/calls"
printf '<%s>' "\$@" >> "$T/argv"; echo >> "$T/argv"
while [ \$# -gt 0 ]; do case "\$1" in -o) printf '#!/bin/sh\nexit 0\n' > "\$2"; chmod +x "\$2"; shift 2;; *) shift;; esac; done
EOF2
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "$*" >> "%s/int-calls"\nexit "${FAKE_INT_RC:-0}"\n' "$T" > "$T/bin/install_name_tool"
mkdir -p "$T/c22/bin"
printf '#!/bin/sh\necho "llvm $*" >> "%s/int-calls"\n' "$T" > "$T/c22/bin/llvm-install-name-tool"
printf '#!/bin/sh\necho "named $*" >> "%s/int-calls"\n' "$T" > "$T/named-int"
chmod +x "$T/fake-swiftc" "$T/bin/install_name_tool" "$T/c22/bin/llvm-install-name-tool" "$T/named-int"
# The fake clang22's clang.cfg, as clang22 22.1.8-mavericks.28 and later write it: C++ modules off.
printf '%s\n' --target=x86_64-apple-macos -fno-cxx-modules > "$T/c22/bin/clang.cfg"
# Unless a case says otherwise, a Mac (a fake uname: the Linux cases put theirs first), so the cases read the
# same on either host, and no clang22 (the box has one installed, at the default prefix).
mkdir -p "$T/darwin"; printf '#!/bin/sh\necho Darwin\n' > "$T/darwin/uname"; chmod +x "$T/darwin/uname"
PATH="$T/darwin:$PATH"; export PATH; unset SWIFT_HOST_TOOLCHAIN
CLANG22_PREFIX="$T/no-clang22"; export CLANG22_PREFIX; unset INSTALL_NAME_TOOL SDK_VIEW OBJCXX_SDK_VIEW SDKROOT
# SDK views as recaulk-materialize makes them: SDK_VIEW's, another and the one the fake swiftc's -### names
# as its own; and the importer directory SDK_VIEW's YAML is written of.
for d in view cxx-view own-view; do mkdir -p "$T/$d/sdk/MacOSX10.9.sdk"; echo '{}' > "$T/$d/overlay.json"; done
mkdir -p "$T/imp"; RECAULK_IMPORTER="$T/imp"; export RECAULK_IMPORTER
# norm_calls: $T/calls with each temporary importer YAML named <yaml>.
norm_calls() { sed 's|-Xcc -ivfsoverlay -Xcc [^ ]*/recaulk-vfs\.yaml|-Xcc -ivfsoverlay -Xcc <yaml>|g' "$T/calls" > "$T/calls.n" && mv "$T/calls.n" "$T/calls"; }
VF="-sdk $T/view/sdk/MacOSX10.9.sdk -Xcc -ivfsoverlay -Xcc <yaml> -Xcc -ivfsoverlay -Xcc $T/view/overlay.json"
B="$T/dist/swift-runtime-selftest/bin"
# The corpus.
mkdir -p "$T/src"; cp "$REPO"/tests/*.swift "$T/src/"
printf '%s\n' '// zz_flags_test.swift -- a fixture' '// swiftc: -parse-as-library' '' '@main struct M { static func main() {} }' \
  > "$T/src/zz_flags_test.swift"
printf '%s\n' '// zz_also_test.swift -- a fixture' '// selftest: also -swift-version 6' '' 'print(1)' > "$T/src/zz_also_test.swift"
printf '%s\n' '// selftest: skip: waits for a fixture library' 'print(1)' > "$T/src/zz_skip_test.swift"
SELFTEST_SRC="$T/src"; export SELFTEST_SRC
# flags_of <src> -- what its `// swiftc:` line asks for, among its leading comment lines
flags_of() { sed -n '/^\/\//!q; s/^\/\/ swiftc: //p' "$1"; }
also_of() { sed -n '/^\/\//!q; s/^\/\/ selftest: also //p' "$1"; }
skipped() { sed -n 1p "$1" | grep -q '^// selftest: skip: '; }
needs_view() { sed -n '/^\/\//!q; p' "$1" | grep -qx '// selftest: needs the SDK view'; }
# no_view_skip <file> -- nothing in the output says a test was left out for want of the SDK view
no_view_skip() { if grep -q 'needs the SDK view' "$1"; then fail "$2: $(cat "$1")"; fi; if grep -q '^skipped [0-9]' "$1"; then fail "$2 (count): $(cat "$1")"; fi; }

echo "-- SWIFTC alone: exactly -O|-Onone <file> -o <out>, no rpath rewrite"
tarball="$(unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
[ -f "$tarball" ] || fail "no tarball (got '$tarball')"
for src in "$T/src"/*.swift; do
  n="$(basename "$src" .swift)"; f="$(flags_of "$src")"
  if skipped "$src"; then
    if grep -q -- "/$n.swift " "$T/calls"; then fail "built $n, which it leaves out: $(grep -- "/$n.swift " "$T/calls")"; fi
    continue
  fi
  grep -qx -- "-O $src -o $B/$n${f:+ $f}" "$T/calls" || fail "no exact -O call for $n: $(cat "$T/calls")"
  grep -qx -- "-Onone $src -o $B/$n-Onone${f:+ $f}" "$T/calls" || fail "no exact -Onone call for $n"
done
grep -qx -- "-O $T/src/zz_flags_test.swift -o $B/zz_flags_test -parse-as-library" "$T/calls" || fail "the // swiftc: line's flag was not passed"
for src in "$T/src"/*.swift; do
  n="$(basename "$src" .swift)"; a="$(also_of "$src")"
  if [ -z "$a" ]; then
    ! grep -q -- "$B/$n-swift6" "$T/calls" || fail "built $n-swift6 without the marker"
    continue
  fi
  f="$(flags_of "$src")"
  grep -qx -- "-O $src -o $B/$n-swift6${f:+ $f} $a" "$T/calls" || fail "no exact -O Swift 6 call for $n: $(cat "$T/calls")"
  grep -qx -- "-Onone $src -o $B/$n-swift6-Onone${f:+ $f} $a" "$T/calls" || fail "no exact -Onone Swift 6 call for $n"
done
grep -q -- "$B/zz_also_test-swift6 -swift-version 6" "$T/calls" || fail "the fixture's marker built no Swift 6 binary"
tar -tzf "$tarball" | grep -q 'bin/zz_also_test-swift6-Onone$' || fail "bundle lacks zz_also_test-swift6-Onone"
tarball_err="$(unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" DIST="$T/dist" sh "$REPO/make-selftest.sh" 2>&1 >/dev/null)"
printf '%s\n' "$tarball_err" | grep -qxF 'skipped: zz_skip_test (waits for a fixture library)' || fail "did not say why zz_skip_test was skipped: $tarball_err"
if tar -tzf "$tarball" | grep -q 'bin/zz_skip_test'; then fail "the bundle has the skipped test"; fi
[ ! -f "$T/int-calls" ] || fail "rewrote an rpath without SWIFT_RUNTIME_PREFIX: $(cat "$T/int-calls")"
tar -tzf "$tarball" | grep -q 'swift-runtime-selftest/run-selftest.sh' || fail "bundle lacks run-selftest.sh"
for n in objc_interop_test darwin_overlay_test appkit_overlay_test; do
  tar -tzf "$tarball" | grep -q "bin/$n\$" || fail "bundle lacks $n"
done
# The fake swiftc applies a view of its own (its -### names one), as the installed swiftc does: a test that needs
# the view is built with it, by that swiftc alone, no -sdk or overlay of ours, and none is reported skipped.
for src in "$T/src"/*.swift; do needs_view "$src" || continue; n="$(basename "$src" .swift)"
  grep -qx -- "-O $src -o $B/$n" "$T/calls" || fail "$n, which needs the SDK view, was not built by the swiftc alone: $(cat "$T/calls")"
done
printf '%s\n' "$tarball_err" > "$T/out"; no_view_skip "$T/out" "SWIFTC= mode without SDK_VIEW left a test out"
if grep -q -- '-ivfsoverlay' "$T/calls"; then fail "SWIFTC= mode without SDK_VIEW added a view: $(grep -- '-ivfsoverlay' "$T/calls")"; fi

echo "-- SWIFTC with SDK_VIEW: the tests that need the view are built through it, the others as before"
rm -f "$T/calls"
( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SDK_VIEW="$T/view" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 \
  || fail "SWIFTC= mode with SDK_VIEW failed: $(cat "$T/out")"
norm_calls
for src in "$T/src"/*.swift; do
  n="$(basename "$src" .swift)"; f="$(flags_of "$src")"; a="$(also_of "$src")"
  ! skipped "$src" || continue
  v=""; ! needs_view "$src" || v=" $VF"
  grep -qx -- "-O $src -o $B/$n${f:+ $f}$v" "$T/calls" || fail "no -O call for $n${v:+ through the view}: $(cat "$T/calls")"
  grep -qx -- "-Onone $src -o $B/$n-Onone${f:+ $f}$v" "$T/calls" || fail "no -Onone call for $n${v:+ through the view}"
  [ -z "$a" ] || grep -qx -- "-O $src -o $B/$n-swift6${f:+ $f}$v $a" "$T/calls" || fail "no -O Swift 6 call for $n${v:+ through the view}"
done
no_view_skip "$T/out" "SWIFTC= mode with SDK_VIEW left a test out"

echo "-- SWIFTC with SWIFT_RUNTIME_PREFIX: header padding, then the prefix's rpath replaces the installed one"
rm -f "$T/calls"
P="$T/staged/usr/local/mavergreen/swift-runtime"
mkdir -p "$P/lib/swift"; : > "$P/lib/swift/libswiftCore.dylib"
PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" DIST="$T/dist" sh "$REPO/make-selftest.sh" > /dev/null
for src in "$T/src"/*.swift; do
  n="$(basename "$src" .swift)"; f="$(flags_of "$src")"
  ! skipped "$src" || continue
  for o in O Onone; do
    out="$B/$n"; [ "$o" = O ] || out="$B/$n-Onone"
    grep -qx -- "-$o -Xlinker -headerpad_max_install_names $src -o $out${f:+ $f}" "$T/calls" || fail "no padded -$o call for $n: $(cat "$T/calls")"
    grep -qx -- "-rpath /usr/local/mavergreen/swift-runtime/lib/swift $P/lib/swift $out" "$T/int-calls" \
      || fail "no rpath replacement for $out: $(cat "$T/int-calls" 2>/dev/null)"
  done
done

echo "-- clang22's llvm-install-name-tool where CLANG22_PREFIX has one; INSTALL_NAME_TOOL before either"
rm -f "$T/int-calls"
PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" DIST="$T/dist" sh "$REPO/make-selftest.sh" > /dev/null
[ "$(cut -d' ' -f1 "$T/int-calls" | sort -u)" = llvm ] || fail "did not rewrite with clang22's llvm-install-name-tool: $(cat "$T/int-calls")"
rm -f "$T/int-calls"
PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" INSTALL_NAME_TOOL="$T/named-int" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" DIST="$T/dist" \
  sh "$REPO/make-selftest.sh" > /dev/null
[ "$(cut -d' ' -f1 "$T/int-calls" | sort -u)" = named ] || fail "did not rewrite with INSTALL_NAME_TOOL: $(cat "$T/int-calls")"

echo "-- a // swiftc: line naming any flag but -parse-as-library fails the bundle"
mkdir -p "$T/src2"; printf '%s\n' '// swiftc: -Xfrontend -disable-availability-checking' 'print(1)' > "$T/src2/bad_test.swift"
if ( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/src2" DIST="$T/dist" \
     sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a bundle whose test asks for -disable-availability-checking"; fi
grep -q 'bad_test.*-Xfrontend' "$T/err" || fail "did not name the refused flag: $(cat "$T/err")"

echo "-- a // selftest: also line naming any flags but -swift-version 6 fails the bundle"
for bad in '-swift-version 5' '-swift-version 6 -Ounchecked' '-Xfrontend -disable-availability-checking'; do
  printf '%s\n' "// selftest: also $bad" 'print(1)' > "$T/src2/bad_test.swift"
  if ( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/src2" DIST="$T/dist" \
       sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a bundle whose test asks to also build with '$bad'"; fi
  grep -q "bad_test.*also.*$bad" "$T/err" || fail "did not name the refused flags '$bad': $(cat "$T/err")"
done
rm -f "$T/src2/bad_test.swift"

echo "-- a replacement that fails fails the bundle"
if PATH="$T/bin:$PATH" FAKE_INT_RC=1 SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" DIST="$T/dist" \
     sh "$REPO/make-selftest.sh" > /dev/null 2>&1; then
  fail "make-selftest.sh succeeded although install_name_tool failed"
fi
echo "-- a prefix that is relative, or holds no runtime, is refused before any compile"
rm -f "$T/calls"
for bad in staged/usr/local/mavergreen/swift-runtime "$T/swift/payload/runtime/usr/local/mavergreen/swift-runtime"; do
  if ( cd "$T" && PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$bad" DIST="$T/dist" \
       sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then
    fail "made a bundle with SWIFT_RUNTIME_PREFIX=$bad"
  fi
  grep -q 'SWIFT_RUNTIME_PREFIX' "$T/err" || fail "did not say why $bad was refused: $(cat "$T/err")"
done
[ ! -f "$T/calls" ] || fail "compiled before refusing the prefix: $(cat "$T/calls")"

echo "-- SELFTEST_SUPPORT: upstream's tests too, with their compile-lines, and the support libraries in lib/"
SUP="$T/support"
mkdir -p "$SUP/lib" "$SUP/modules/StdlibUnittest.swiftmodule" "$SUP/upstream/darwin/test/stdlib" "$SUP/upstream/objectivec/validation-test/stdlib"
: > "$SUP/lib/libswiftStdlibUnittest.dylib"; : > "$SUP/lib/libswiftSwiftPrivate.dylib"
: > "$SUP/upstream/darwin/test/stdlib/Foo.swift"
printf '%s\n' -swift-version 4 -Xfrontend -define-availability -Xfrontend 'SwiftStdlib 5.1:macOS 10.15' -module-name main \
  > "$SUP/upstream/darwin/test/stdlib/Foo.swift.args"
: > "$SUP/upstream/objectivec/validation-test/stdlib/Bar.swift.gyb"; : > "$SUP/upstream/objectivec/validation-test/stdlib/Bar.swift"
printf '%s\n' -swift-version 4 -parse-stdlib > "$SUP/upstream/objectivec/validation-test/stdlib/Bar.swift.gyb.args"
printf '%s\n' -swift-version 5 -module-name main > "$SUP/upstream/darwin/test/stdlib/Foo.swift.2.args"
rm -f "$T/calls" "$T/argv"
tarball="$(unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SUPPORT="$SUP" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
[ -f "$tarball" ] || fail "no tarball with SELFTEST_SUPPORT (got '$tarball')"
U="$T/dist/swift-runtime-selftest/upstream/bin"
TAIL="-I $SUP/modules -L $SUP/lib -Xlinker -rpath -Xlinker @executable_path/../../lib"
for o in O Onone; do
  sfx=""; [ "$o" = O ] || sfx=-Onone
  grep -qxF -- "-$o $SUP/upstream/darwin/test/stdlib/Foo.swift -o $U/darwin-Foo$sfx -swift-version 4 -Xfrontend -define-availability -Xfrontend SwiftStdlib 5.1:macOS 10.15 -module-name main $TAIL" "$T/calls" \
    || fail "no -$o call for darwin's Foo: $(cat "$T/calls")"
  grep -qxF -- "-$o $SUP/upstream/objectivec/validation-test/stdlib/Bar.swift -o $U/objectivec-Bar$sfx -swift-version 4 -parse-stdlib $TAIL" "$T/calls" \
    || fail "no -$o call for objectivec's Bar (its gyb output): $(cat "$T/calls")"
  grep -qxF -- "-$o $SUP/upstream/darwin/test/stdlib/Foo.swift -o $U/darwin-Foo-v2$sfx -swift-version 5 -module-name main $TAIL" "$T/calls" \
    || fail "no -$o call for darwin's Foo, variant 2: $(cat "$T/calls")"
done
grep -qF '<-define-availability><-Xfrontend><SwiftStdlib 5.1:macOS 10.15><-module-name>' "$T/argv" || fail "an argument with spaces was split: $(cat "$T/argv")"
for f in upstream/bin/darwin-Foo upstream/bin/darwin-Foo-Onone upstream/bin/darwin-Foo-v2 upstream/bin/darwin-Foo-v2-Onone upstream/bin/objectivec-Bar upstream/bin/objectivec-Bar-Onone \
         lib/libswiftStdlibUnittest.dylib lib/libswiftSwiftPrivate.dylib; do
  tar -tzf "$tarball" | grep -q "swift-runtime-selftest/$f\$" || fail "bundle lacks $f: $(tar -tzf "$tarball")"
done
tarball="$(unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
if tar -tzf "$tarball" | grep -q 'swift-runtime-selftest/upstream/\|swift-runtime-selftest/lib/'; then fail "a bundle without SELFTEST_SUPPORT has upstream/ or lib/"; fi

echo "-- SELFTEST_SUPPORT: variant check names -- a variant's .check becomes upstream/check/<name>.args and .swift"
CK="$SUP/upstream/concurrency/test/Concurrency"; mkdir -p "$CK"
printf '%s\n' '// FC source' > "$CK/FC.swift"
printf '%s\n' -swift-version 5 > "$CK/FC.swift.args"; printf '%s\n' -swift-version 6 > "$CK/FC.swift.2.args"
printf '%s\n' filecheck --dump-input=always > "$CK/FC.swift.check"; printf '%s\n' filecheck --dump-input always > "$CK/FC.swift.2.check"
printf '%s\n' '// gyb source' > "$CK/G.swift.gyb"; printf '%s\n' '// gyb output' > "$CK/G.swift"
printf '%s\n' -swift-version 5 > "$CK/G.swift.gyb.args"; printf '%s\n' filecheck --check-prefix=X > "$CK/G.swift.gyb.check"
tarball="$(unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SUPPORT="$SUP" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
tar -xzf "$tarball" -C "$T/dist"; K="$T/dist/swift-runtime-selftest/upstream/check"
[ "$(cat "$K/concurrency-FC.args")" = --dump-input=always ] || fail "concurrency-FC.args: $(cat "$K/concurrency-FC.args" 2>&1)"
[ "$(cat "$K/concurrency-FC-v2.args")" = "--dump-input
always" ] || fail "concurrency-FC-v2.args: $(cat "$K/concurrency-FC-v2.args" 2>&1)"
cmp -s "$K/concurrency-FC.swift" "$CK/FC.swift" && cmp -s "$K/concurrency-FC-v2.swift" "$CK/FC.swift" || fail "FC's check source is not FC.swift: $(ls "$K")"
[ "$(cat "$K/concurrency-G.args")" = --check-prefix=X ] || fail "concurrency-G.args: $(cat "$K/concurrency-G.args" 2>&1)"
cmp -s "$K/concurrency-G.swift" "$CK/G.swift.gyb" || fail "a gyb test's check source is not its .gyb: $(ls "$K")"
[ -z "$(ls "$K" | grep Onone || :)" ] || fail "a check for an -Onone twin: $(ls "$K")"
[ ! -e "$K/concurrency-Baz.args" ] || fail "a check for a test with no .check"
rm -r "$CK"

echo "-- SELFTEST_SUPPORT: upstream's concurrency tests are built by SWIFTC= (this repo's compiler), and skipped,"
echo "   saying why, by the default mode's swift.org compiler, which refuses their 10.9 async code"
mkdir -p "$SUP/upstream/concurrency/test/Concurrency"
: > "$SUP/upstream/concurrency/test/Concurrency/Baz.swift"
printf '%s\n' -swift-version 5 -parse-as-library > "$SUP/upstream/concurrency/test/Concurrency/Baz.swift.args"
rm -f "$T/calls"
( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SUPPORT="$SUP" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 \
  || fail "SWIFTC= mode failed with a concurrency layer: $(cat "$T/out")"
grep -q -- "-O $SUP/upstream/concurrency/test/Concurrency/Baz.swift -o $U/concurrency-Baz " "$T/calls" || fail "SWIFTC= mode did not build concurrency's Baz: $(cat "$T/calls")"
mkdir -p "$T/tc/bin" "$T/work/stdlib-build/lib/swift/macosx/x86_64" "$T/shipyard"
cp "$T/fake-swiftc" "$T/tc/bin/swiftc"; : > "$T/work/stdlib-build/lib/swift/macosx/x86_64/libswiftCore.dylib"
printf '#!/bin/sh\necho %s/MacOSX10.9.sdk\n' "$T" > "$T/shipyard/fetch_sdk.sh"
rm -f "$T/calls"
( unset SWIFT_RUNTIME_PREFIX SWIFTC; TC="$T/tc" SWIFT_WORK="$T/work" SHIPYARD_SCRIPTS="$T/shipyard" SELFTEST_SUPPORT="$SUP" DIST="$T/dist" \
    sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 || fail "the default mode failed with a concurrency layer: $(cat "$T/out")"
grep -q -- "$SUP/upstream/darwin/test/stdlib/Foo.swift -o $U/darwin-Foo " "$T/calls" || fail "the default mode did not build darwin's Foo: $(cat "$T/calls")"
if grep -q 'concurrency' "$T/calls"; then fail "the default mode built an upstream concurrency test: $(grep concurrency "$T/calls")"; fi
grep -q "skipped: upstream's concurrency tests (they need this repo's compiler, not the swift.org one)" "$T/out" \
  || fail "the default mode did not say it skips upstream's concurrency tests: $(cat "$T/out")"
rm -r "$SUP/upstream/concurrency"

echo "-- SELFTEST_SUPPORT: a layer that needs the SDK view is built by SWIFTC= mode alone without SDK_VIEW, nothing skipped,"
echo "   and through the view with it"
KD="$SUP/upstream/appkit/test/Interpreter/SDK"; mkdir -p "$KD"; : > "$SUP/upstream/appkit/needs-the-SDK-view"
: > "$KD/Kit.swift"; printf '%s\n' -swift-version 4 -module-name main > "$KD/Kit.swift.args"; cp "$KD/Kit.swift.args" "$KD/Kit.swift.2.args"
rm -f "$T/calls"
( unset SWIFT_RUNTIME_PREFIX SDK_VIEW; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SUPPORT="$SUP" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 \
  || fail "SWIFTC= mode failed with a layer that needs the view: $(cat "$T/out")"
grep -q -- "$SUP/upstream/darwin/test/stdlib/Foo.swift -o $U/darwin-Foo " "$T/calls" || fail "SWIFTC= mode without SDK_VIEW left out darwin's Foo: $(cat "$T/calls")"
for n in appkit-Kit appkit-Kit-v2; do
  grep -q -- "$KD/Kit.swift -o $U/$n " "$T/calls" || fail "SWIFTC= mode without SDK_VIEW did not build $n: $(cat "$T/calls")"
  grep -qxF "built: upstream/bin/$n" "$T/out" || fail "SWIFTC= mode without SDK_VIEW did not say it built $n: $(cat "$T/out")"
done
if grep "upstream/appkit/" "$T/calls" | grep -q -- '-ivfsoverlay'; then fail "SWIFTC= mode without SDK_VIEW added a view to the appkit layer: $(grep upstream/appkit/ "$T/calls")"; fi
no_view_skip "$T/out" "SWIFTC= mode without SDK_VIEW left the appkit layer out"
rm -f "$T/calls"
( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SDK_VIEW="$T/view" SELFTEST_SUPPORT="$SUP" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 \
  || fail "SWIFTC= mode with SDK_VIEW failed with a layer that needs the view: $(cat "$T/out")"
norm_calls
for o in O Onone; do
  sfx=""; [ "$o" = O ] || sfx=-Onone
  for n in appkit-Kit appkit-Kit-v2; do
    grep -qxF -- "-$o $KD/Kit.swift -o $U/$n$sfx $VF -swift-version 4 -module-name main $TAIL" "$T/calls" \
      || fail "no -$o call through the view for $n: $(cat "$T/calls")"
  done
done
if grep -- "darwin-Foo" "$T/calls" | grep -q -- '-ivfsoverlay'; then fail "a layer that does not need the view got it: $(grep darwin-Foo "$T/calls")"; fi
no_view_skip "$T/out" "SWIFTC= mode with SDK_VIEW left the appkit layer out"
rm -r "$SUP/upstream/appkit"

echo "-- SWIFT_HOST_TOOLCHAIN: the default mode compiles with the named prefix's swift-frontend, this repo's compiler,"
echo "   and builds every test, on a Mac and on Linux"
mkdir -p "$T/linux" "$T/htc/bin" "$T/htc/lib/swift" "$T/htc/lib/recaulk"
# The prefix's own Recaulk archive, so no fetch: tests/make-selftest-recaulk-test.sh holds the link to it.
: > "$T/htc/lib/recaulk/librecaulk.a"
printf '#!/bin/sh\necho Linux\n' > "$T/linux/uname"; chmod +x "$T/linux/uname"
cp "$T/fake-swiftc" "$T/htc/bin/swift-frontend"; : > "$T/htc/bin/clang"; : > "$T/htc/bin/ld64.lld"
echo "   a prefix with no dsymutil (swiftc -g links through it) is refused before any compile"
rm -f "$T/calls"
if ( unset SWIFT_RUNTIME_PREFIX SWIFTC TC; SWIFT_HOST_TOOLCHAIN="$T/htc" SWIFT_WORK="$T/work" SHIPYARD_SCRIPTS="$T/shipyard" \
     DIST="$T/dist" sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a bundle with a prefix that has no dsymutil"; fi
grep -q 'dsymutil.*build-toolchain.sh --host linux' "$T/err" || fail "did not say the prefix needs restaging for its dsymutil: $(cat "$T/err")"
[ ! -f "$T/calls" ] || fail "compiled before refusing a prefix with no dsymutil: $(cat "$T/calls")"
printf '#!/bin/sh\nexit 0\n' > "$T/htc/bin/dsymutil"; chmod +x "$T/htc/bin/dsymutil"
mkdir -p "$SUP/upstream/concurrency/test/Concurrency"
: > "$SUP/upstream/concurrency/test/Concurrency/Baz.swift"
printf '%s\n' -swift-version 5 -parse-as-library > "$SUP/upstream/concurrency/test/Concurrency/Baz.swift.args"
for host in mac linux; do
  hp="$PATH"; [ "$host" = mac ] || hp="$T/linux:$PATH"
  rm -f "$T/calls"
  ( unset SWIFT_RUNTIME_PREFIX SWIFTC TC; PATH="$hp" SWIFT_HOST_TOOLCHAIN="$T/htc" SWIFT_WORK="$T/work" SHIPYARD_SCRIPTS="$T/shipyard" \
      SELFTEST_SUPPORT="$SUP" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 \
    || fail "$host: the default mode failed with SWIFT_HOST_TOOLCHAIN: $(cat "$T/out")"
  for src in "$T/src"/*.swift; do
    n="$(basename "$src" .swift)"; ! skipped "$src" || continue
    grep -q -- "-target x86_64-apple-macosx10.9 .*-O $src -o $B/$n\( \|\$\)" "$T/calls" || fail "$host: SWIFT_HOST_TOOLCHAIN's compiler did not build $n: $(cat "$T/out")"
  done
  grep -q -- "-target x86_64-apple-macosx10.9 .*-o $B/typed_throws_test\( \|\$\)" "$T/calls" || fail "$host: typed_throws_test was not built for 10.9: $(cat "$T/calls")"
  grep -q -- "-target x86_64-apple-macosx10.9 .*-O $SUP/upstream/concurrency/test/Concurrency/Baz.swift -o $U/concurrency-Baz " "$T/calls" \
    || fail "$host: SWIFT_HOST_TOOLCHAIN's compiler did not build concurrency's Baz: $(cat "$T/out")"
  if grep -q 'skipped: .*not the swift.org one' "$T/out"; then fail "$host: skipped a test SWIFT_HOST_TOOLCHAIN's compiler builds: $(cat "$T/out")"; fi
done
rm -r "$SUP/upstream/concurrency"

echo "-- Linux: the default mode without SWIFT_HOST_TOOLCHAIN is refused before any compile"
rm -f "$T/calls"
if ( unset SWIFT_RUNTIME_PREFIX SWIFTC SWIFT_HOST_TOOLCHAIN; PATH="$T/linux:$PATH" TC="$T/tc" SWIFT_WORK="$T/work" SHIPYARD_SCRIPTS="$T/shipyard" \
     DIST="$T/dist" sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a Linux bundle without SWIFT_HOST_TOOLCHAIN"; fi
grep -q 'SWIFT_HOST_TOOLCHAIN' "$T/err" || fail "did not say why the Linux default mode was refused: $(cat "$T/err")"
[ ! -f "$T/calls" ] || fail "compiled before refusing the Linux default mode: $(cat "$T/calls")"

echo "-- Linux: SWIFTC= mode rewrites rpaths with clang22's llvm-install-name-tool or INSTALL_NAME_TOOL, never install_name_tool"
rm -f "$T/int-calls" "$T/calls"
if ( PATH="$T/linux:$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" DIST="$T/dist" \
     sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a Linux bundle with install_name_tool from PATH"; fi
grep -q 'llvm-install-name-tool' "$T/err" || fail "did not say the Linux rewrite needs clang22's llvm-install-name-tool: $(cat "$T/err")"
[ ! -f "$T/calls" ] && [ ! -f "$T/int-calls" ] || fail "compiled before refusing the Linux rewrite: $(cat "$T/calls" "$T/int-calls" 2>/dev/null)"
PATH="$T/linux:$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" DIST="$T/dist" sh "$REPO/make-selftest.sh" > /dev/null
[ "$(cut -d' ' -f1 "$T/int-calls" | sort -u)" = llvm ] || fail "Linux did not rewrite with clang22's llvm-install-name-tool: $(cat "$T/int-calls")"
rm -f "$T/int-calls"
PATH="$T/linux:$T/bin:$PATH" INSTALL_NAME_TOOL="$T/named-int" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" DIST="$T/dist" sh "$REPO/make-selftest.sh" > /dev/null
[ "$(cut -d' ' -f1 "$T/int-calls" | sort -u)" = named ] || fail "Linux did not rewrite with INSTALL_NAME_TOOL: $(cat "$T/int-calls")"

echo "-- SELFTEST_SUPPORT: a dir without lib/, or two tests of one name, is refused before any compile"
mkdir -p "$T/nolib/modules" "$T/nolib/upstream"
rm -f "$T/calls"
if ( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SUPPORT="$T/nolib" DIST="$T/dist" \
     sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a bundle with a SELFTEST_SUPPORT that has no lib/"; fi
grep -q 'SELFTEST_SUPPORT' "$T/err" && grep -q 'lib/' "$T/err" || fail "did not say why $T/nolib was refused: $(cat "$T/err")"
[ ! -f "$T/calls" ] || fail "compiled before refusing SELFTEST_SUPPORT: $(cat "$T/calls")"
mkdir -p "$SUP/upstream/darwin/validation-test/stdlib"
: > "$SUP/upstream/darwin/validation-test/stdlib/Foo.swift"; cp "$SUP/upstream/darwin/test/stdlib/Foo.swift.args" "$SUP/upstream/darwin/validation-test/stdlib/"
if ( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" SWIFTC="$T/fake-swiftc" SELFTEST_SUPPORT="$SUP" DIST="$T/dist" \
     sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a bundle with two darwin tests named Foo"; fi
grep -q 'darwin-Foo' "$T/err" || fail "did not name the clash: $(cat "$T/err")"
[ ! -f "$T/calls" ] || fail "compiled before refusing the clash: $(cat "$T/calls")"

echo "-- tests/objc/<dir>/: its Swift a library with a generated header, its main.m an ObjC caller, six ways (lib.sh's objc_caller_build)"
mkdir -p "$T/osrc/objc/hb"; printf '%s\n' 'import Foundation' > "$T/osrc/objc/hb/Lib.swift"; printf '%s\n' 'int main(void){return 0;}' > "$T/osrc/objc/hb/main.m"
printf '%s\n' '// zz_test.swift' 'print(1)' > "$T/osrc/zz_test.swift"
printf '#!/bin/sh\necho "$*" >> "%s/cc-calls"\nwhile [ $# -gt 0 ]; do case "$1" in -o) : > "$2"; chmod +x "$2"; shift 2;; *) shift;; esac; done\n' "$T" > "$T/c22/bin/clang"
chmod +x "$T/c22/bin/clang"
VARIANTS="mrc arc mrc-modules arc-modules objcxx objcxx-modules"
# objc_checks <runtime lib dir> -- every variant's compile and link, as $T/cc-calls recorded them, and the bundle's files
objc_checks() {
  grep -Eq -- "-emit-library -emit-module -module-name hb -emit-objc-header-path ([^ ]*)/include/hb/hb-Swift\.h -emit-module-path [^ ]*/hb\.swiftmodule -Xlinker -install_name -Xlinker @rpath/libhb\.dylib $T/osrc/objc/hb/Lib\.swift -o [^ ]*/libhb\.dylib" "$T/calls" \
    || fail "no library-and-header swiftc call for hb: $(cat "$T/calls")"
  [ "$(grep -c -- '-module-name hb ' "$T/calls")" = 6 ] || fail "hb's library was not built once per variant: $(cat "$T/calls")"
  for v in $VARIANTS; do
    c="$(grep -- "-c [^ ]* -o [^ ]*/main-$v\.o\$" "$T/cc-calls")" || fail "no compile for $v: $(cat "$T/cc-calls")"
    case "$v" in arc*) want=1 ;; *) want=0 ;; esac
    [ "$(printf '%s\n' "$c" | grep -c -- '-fobjc-arc')" = "$want" ] || fail "$v: -fobjc-arc is wrong: $c"
    case "$v" in *-modules) want=1 ;; *) want=0 ;; esac
    [ "$(printf '%s\n' "$c" | grep -c -- '-fmodules -fmodules-cache-path=')" = "$want" ] || fail "$v: -fmodules is wrong: $c"
    # clang22's own clang.cfg turns C++ modules off, so no variant adds that, or a note saying so.
    if printf '%s\n' "$c" | grep -q -e '-fno-cxx-modules' -e 'OBJC_CALLER_NOTE'; then fail "$v: adds -fno-cxx-modules or OBJC_CALLER_NOTE: $c"; fi
    case "$v" in
      objcxx*) printf '%s\n' "$c" | grep -q -- "-x objective-c++ .*-c [^ ]*/main\.mm " || fail "$v is not ObjC++ from a main.mm: $c" ;;
      *) printf '%s\n' "$c" | grep -q -- "-c $T/osrc/objc/hb/main\.m " || fail "$v does not compile main.m as it is: $c"
         if printf '%s\n' "$c" | grep -q -- '-x objective-c++'; then fail "$v is ObjC++: $c"; fi ;;
    esac
    printf '%s\n' "$c" | grep -q -- "-I [^ ]*/include -c" || fail "$v: no -I for the generated header: $c"
    case "$v" in objcxx*) l="--driver-mode=g++ " ;; *) l="" ;; esac
    k="$(grep -- "/main-$v\.o -L" "$T/cc-calls")" || fail "no link for $v: $(cat "$T/cc-calls")"
    [ "$(printf '%s\n' "$k" | grep -c -- '--driver-mode=g++')" = "$([ -n "$l" ] && echo 1 || echo 0)" ] || fail "$v: --driver-mode=g++ is wrong: $k"
    printf ' %s\n' "$k" | grep -q -- " $l[^ ]*/main-$v\.o -L [^ ]* -lhb -framework Cocoa -Wl,-rpath,@loader_path/\. -Wl,-rpath,$1 -o [^ ]*/objc_hb-$v\$" \
      || fail "no link for $v (${l:-as C}) with Cocoa, @loader_path/. and $1: $(cat "$T/cc-calls")"
    tar -tzf "$tarball" | grep -q "bin/objc_hb-$v\$" || fail "bundle lacks objc_hb-$v"
  done
  tar -tzf "$tarball" | grep -q "bin/libhb\.dylib\$" || fail "bundle lacks libhb.dylib"
}
rm -f "$T/calls" "$T/cc-calls" "$T/int-calls"
tarball="$(unset SWIFT_RUNTIME_PREFIX SDK_VIEW; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/osrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
objc_checks /usr/local/mavergreen/swift-runtime/lib/swift
if grep -q -- '-ivfsoverlay\|-sdk ' "$T/calls"; then fail "a view or SDK for the library's swiftc without SDK_VIEW: $(cat "$T/calls")"; fi
# platform: the generated header names the SDK as its library's swiftc saw it, through that swiftc's own view.
[ "$(grep -c -- "^-isysroot $T/own-view/sdk/MacOSX10.9.sdk -ivfsoverlay $T/own-view/overlay.json .* -c " "$T/cc-calls")" = 6 ] \
  || fail "the caller's compiles do not read the SDK through the swiftc's own view: $(cat "$T/cc-calls")"
[ ! -f "$T/int-calls" ] || fail "rewrote an rpath without SWIFT_RUNTIME_PREFIX: $(cat "$T/int-calls")"

echo "-- tests/objc/: with SWIFT_RUNTIME_PREFIX, the library's rpath is the prefix's and the caller's second rpath too"
rm -f "$T/calls" "$T/cc-calls" "$T/int-calls"
tarball="$(unset SDK_VIEW; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SWIFT_RUNTIME_PREFIX="$P" SELFTEST_SRC="$T/osrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
objc_checks "$P/lib/swift"
grep -q -- "^-Xlinker -headerpad_max_install_names -emit-library .* -o [^ ]*/libhb\.dylib\$" "$T/calls" || fail "the library was not padded: $(cat "$T/calls")"
[ "$(grep -c -- "^llvm -rpath /usr/local/mavergreen/swift-runtime/lib/swift $P/lib/swift [^ ]*/libhb\.dylib\$" "$T/int-calls")" = 6 ] \
  || fail "the library's rpath was not replaced after each build: $(cat "$T/int-calls")"

echo "-- tests/objc/: SDK_VIEW reaches both the library's swiftc and the caller's clang, which reads the SDK through it"
rm -f "$T/calls" "$T/cc-calls"
tarball="$(unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SDK_VIEW="$T/view" \
  SELFTEST_SRC="$T/osrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
norm_calls
objc_checks /usr/local/mavergreen/swift-runtime/lib/swift
[ "$(grep -c -- "^$VF -emit-library " "$T/calls")" = 6 ] || fail "the library's swiftc lacks the view: $(cat "$T/calls")"
[ "$(grep -c -- "^-isysroot $T/view/sdk/MacOSX10.9.sdk -ivfsoverlay $T/view/overlay.json .* -c " "$T/cc-calls")" = 6 ] || fail "the caller's compile lacks the SDK or view: $(cat "$T/cc-calls")"
grep -q -- "-O $T/osrc/zz_test.swift -o $B/zz_test\$" "$T/calls" || fail "a tests/*.swift took the view in SWIFTC= mode: $(cat "$T/calls")"

echo "-- tests/objc/: OBJCXX_SDK_VIEW, retired, takes no compile from SDK_VIEW, objcxx's included"
rm -f "$T/calls" "$T/cc-calls"
tarball="$(unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SDK_VIEW="$T/view" \
  OBJCXX_SDK_VIEW="$T/cxx-view" SELFTEST_SRC="$T/osrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" | tail -1)"
norm_calls
objc_checks /usr/local/mavergreen/swift-runtime/lib/swift
[ "$(grep -c -- "^$VF -emit-library .*-module-name hb " "$T/calls")" = 6 ] \
  || fail "the library's builds do not all read SDK_VIEW: $(cat "$T/calls")"
for v in $VARIANTS; do
  want="$T/view"
  grep -q -- "^-isysroot $want/sdk/MacOSX10.9.sdk -ivfsoverlay $want/overlay.json .* -o [^ ]*/main-$v\.o\$" "$T/cc-calls" || fail "$v's compile does not read $want: $(cat "$T/cc-calls")"
done

echo "-- tests/objc/: no clang22 fails the bundle, naming it"
if ( unset SWIFT_RUNTIME_PREFIX SDK_VIEW; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/no-clang22" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/osrc" DIST="$T/dist" \
     sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a bundle with ObjC callers and no clang22"; fi
grep -q "$T/no-clang22/bin/clang" "$T/err" || fail "did not name the missing clang: $(cat "$T/err")"

echo "-- tests/objc/: a clang22 whose clang.cfg leaves C++ modules on (before 22.1.8-mavericks.28) is refused before any"
echo "   caller is built, naming the clang22 it needs; so is one with no clang.cfg"
mkdir -p "$T/c22old/bin"
printf '#!/bin/sh\necho "$*" >> "%s/cc-calls"\n' "$T" > "$T/c22old/bin/clang"; chmod +x "$T/c22old/bin/clang"
printf '%s\n' --target=x86_64-apple-macos --mavergreen-own-libcxx > "$T/c22old/bin/clang.cfg"
for cfg in old none; do
  [ "$cfg" = old ] || rm "$T/c22old/bin/clang.cfg"
  rm -f "$T/calls" "$T/cc-calls"
  if ( unset SWIFT_RUNTIME_PREFIX SDK_VIEW; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22old" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/osrc" DIST="$T/dist" \
       sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "$cfg cfg: made a bundle with a clang22 that leaves C++ modules on"; fi
  grep -q "clang22 22.1.8-mavericks.28 or newer, whose clang.cfg turns C++ modules off" "$T/err" \
    || fail "$cfg cfg: did not name the clang22 the callers need: $(cat "$T/err")"
  grep -q "$T/c22old/bin/clang" "$T/err" || fail "$cfg cfg: did not name the refused clang: $(cat "$T/err")"
  [ ! -f "$T/cc-calls" ] || fail "$cfg cfg: compiled a caller before refusing the clang: $(cat "$T/cc-calls")"
  if grep -q 'objc/hb/' "$T/calls" 2>/dev/null; then fail "$cfg cfg: built hb's library before refusing the clang: $(cat "$T/calls")"; fi
done

echo "-- tests/objc/: without CLANG22_PREFIX the callers' clang22 is the mode's, as build.sh's: modern takes"
echo "   fetch-clang22.sh's (lib.sh's clang22_prefix cross), mavericks the native /usr/local/mavergreen/clang22;"
echo "   the mode is MAVERICKS_MODE, else shipyard's mavericks_mode.sh; CLANG22_PREFIX wins over either"
# A checkout whose fetch-clang22.sh is a fake, printing a whole clang22 (every tool clang22_prefix asks for).
mkdir -p "$T/repo" "$T/c22x/bin" "$T/shipmode"
for f in make-selftest.sh lib.sh msc.sh tests; do ln -s "$REPO/$f" "$T/repo/$f"; done
printf '#!/bin/sh\necho called >> "%s/fetch-c22"\necho "%s/c22x"\n' "$T" "$T" > "$T/repo/fetch-clang22.sh"
for t in clang++ ld64.lld llvm-ar llvm-ranlib llvm-lipo llvm-nm llvm-otool llvm-strings llvm-libtool-darwin; do
  printf '#!/bin/sh\nexit 0\n' > "$T/c22x/bin/$t"; chmod +x "$T/c22x/bin/$t"
done
cp "$T/c22/bin/clang" "$T/c22/bin/clang.cfg" "$T/c22x/bin/"
printf '#!/bin/sh\necho modern\n' > "$T/shipmode/mavericks_mode.sh"
# c22run <env>... -- the checkout's make-selftest.sh in SWIFTC= mode with the ObjC caller, CLANG22_PREFIX unset
c22run() {
  rm -f "$T/fetch-c22" "$T/cc-calls"
  ( unset SWIFT_RUNTIME_PREFIX SDK_VIEW CLANG22_PREFIX MAVERICKS_MODE; export PATH="$T/bin:$PATH"
    env "$@" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/osrc" DIST="$T/dist" sh "$T/repo/make-selftest.sh" ) > "$T/out" 2>&1
}
c22run MAVERICKS_MODE=modern || fail "modern mode did not build the callers with fetch-clang22.sh's clang22: $(cat "$T/out")"
grep -qxF "make-selftest: the Objective-C callers' clang: $T/c22x/bin/clang" "$T/out" && [ -f "$T/fetch-c22" ] \
  || fail "modern mode did not take fetch-clang22.sh's clang22: $(cat "$T/out")"
grep -q -- "-o [^ ]*/main-objcxx-modules\.o\$" "$T/cc-calls" || fail "modern mode's clang22 built no objcxx-modules caller: $(cat "$T/cc-calls")"
c22run SHIPYARD_SCRIPTS="$T/shipmode" || fail "shipyard's modern mode did not build the callers: $(cat "$T/out")"
grep -qxF "make-selftest: the Objective-C callers' clang: $T/c22x/bin/clang" "$T/out" \
  || fail "the mode was not shipyard's mavericks_mode.sh's (modern): $(cat "$T/out")"
c22run MAVERICKS_MODE=mavericks || :   # this box may have no native clang22: only which one is asked for counts
grep -q "/usr/local/mavergreen/clang22/bin/" "$T/out" || fail "mavericks mode did not take the native /usr/local/mavergreen/clang22: $(cat "$T/out")"
[ ! -f "$T/fetch-c22" ] || fail "mavericks mode ran fetch-clang22.sh: $(cat "$T/out")"
if grep -q "$T/c22x" "$T/out"; then fail "mavericks mode took fetch-clang22.sh's clang22: $(cat "$T/out")"; fi
for m in modern mavericks; do
  c22run MAVERICKS_MODE=$m CLANG22_PREFIX="$T/c22" || fail "$m mode with CLANG22_PREFIX failed: $(cat "$T/out")"
  grep -qxF "make-selftest: the Objective-C callers' clang: $T/c22/bin/clang" "$T/out" && [ ! -f "$T/fetch-c22" ] \
    || fail "$m mode did not take CLANG22_PREFIX's clang22 over its own: $(cat "$T/out")"
done
c22run MAVERICKS_MODE=cross && fail "made a bundle in mode cross, shipyard's old name"
grep -q "mode 'cross' is neither mavericks nor modern" "$T/out" || fail "did not refuse mode cross, naming it: $(cat "$T/out")"

echo "-- tests/objc/: a caller that does not build fails the bundle, naming it"
printf '#!/bin/sh\nexit 1\n' > "$T/c22/bin/clang"
if ( unset SWIFT_RUNTIME_PREFIX SDK_VIEW; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/osrc" DIST="$T/dist" \
     sh "$REPO/make-selftest.sh" > /dev/null 2> "$T/err" ); then fail "made a bundle although a caller did not build"; fi
grep -q 'objc_hb-mrc' "$T/err" || fail "did not name the caller that failed: $(cat "$T/err")"
rm -f "$T/c22/bin/clang"

echo "-- tests/objc/<dir>/: a caller whose Swift is marked as needing the SDK view is built by SWIFTC= mode without"
echo "   SDK_VIEW, its clang reading the view the swiftc applies, and through SDK_VIEW with it"
mkdir -p "$T/ksrc/objc/kit" "$T/ksrc/objc/hb"; cp "$T/osrc/objc/hb/"* "$T/ksrc/objc/hb/"
printf '%s\n' '// Kit.swift -- a fixture' '// selftest: needs the SDK view' 'import AppKit' > "$T/ksrc/objc/kit/Kit.swift"
printf '%s\n' 'int main(void){return 0;}' > "$T/ksrc/objc/kit/main.m"
printf '%s\n' '// zz_test.swift' 'print(1)' > "$T/ksrc/zz_test.swift"
printf '#!/bin/sh\necho "$*" >> "%s/cc-calls"\nwhile [ $# -gt 0 ]; do case "$1" in -o) : > "$2"; chmod +x "$2"; shift 2;; *) shift;; esac; done\n' "$T" > "$T/c22/bin/clang"
chmod +x "$T/c22/bin/clang"
rm -f "$T/calls" "$T/cc-calls"
( unset SWIFT_RUNTIME_PREFIX SDK_VIEW; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SELFTEST_SRC="$T/ksrc" DIST="$T/dist" \
    sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 || fail "SWIFTC= mode failed with a caller that needs the view: $(cat "$T/out")"
grep -q 'objc/hb/Lib.swift' "$T/calls" || fail "SWIFTC= mode without SDK_VIEW left out the hb caller: $(cat "$T/calls")"
grep -q 'objc/kit/Kit.swift' "$T/calls" || fail "SWIFTC= mode without SDK_VIEW did not build the kit caller: $(cat "$T/calls")"
if grep 'objc/kit/' "$T/calls" | grep -q -- '-ivfsoverlay'; then fail "SWIFTC= mode without SDK_VIEW added a view to the kit library: $(grep 'objc/kit/' "$T/calls")"; fi
for v in mrc arc mrc-modules arc-modules objcxx objcxx-modules; do
  grep -qxF "built: objc_kit-$v" "$T/out" || fail "SWIFTC= mode without SDK_VIEW did not build objc_kit-$v: $(cat "$T/out")"
done
[ "$(grep -c -- "-isysroot $T/own-view/sdk/MacOSX10.9.sdk -ivfsoverlay $T/own-view/overlay.json .*main.m" "$T/cc-calls")" -ge 6 ] \
  || fail "the kit caller's clang did not read the view the swiftc applies (its -### names): $(cat "$T/cc-calls")"
no_view_skip "$T/out" "SWIFTC= mode without SDK_VIEW left a caller out"
rm -f "$T/calls" "$T/cc-calls"
( unset SWIFT_RUNTIME_PREFIX; PATH="$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/fake-swiftc" SDK_VIEW="$T/view" \
    SELFTEST_SRC="$T/ksrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 || fail "SWIFTC= mode with SDK_VIEW failed with the kit caller: $(cat "$T/out")"
norm_calls
[ "$(grep -c -- "^$VF -emit-library .*-module-name kit " "$T/calls")" = 6 ] || fail "the kit caller's library was not built through the view: $(cat "$T/calls")"
for v in mrc arc mrc-modules arc-modules objcxx objcxx-modules; do
  grep -qxF "built: objc_kit-$v" "$T/out" || fail "SWIFTC= mode with SDK_VIEW did not build objc_kit-$v: $(cat "$T/out")"
done
no_view_skip "$T/out" "SWIFTC= mode with SDK_VIEW left something out"

echo "-- tests/cmake/<dir>/ with a BEHAVIOURS file: configured, built and installed through shipyard-cmake"
echo "   (scripts/build-cmake-fixtures.sh), its programs and frameworks in bin/, named in cmake-fixtures; tests/cmake/sample"
echo "   (no BEHAVIOURS) is not built"
mkdir -p "$T/msrc/cmake" "$T/tc/bin" "$T/tc/share/cmake/MavergreenSwift" "$T/tc/libexec/mavergreen-swift" "$T/inst/bin" "$T/cm/bin"
cp "$T/src/zz_flags_test.swift" "$T/msrc/"
cp -R "$REPO/tests/cmake/iterm2" "$REPO/tests/cmake/sample" "$T/msrc/cmake/"
# A toolchain prefix: its swiftc, reached through a link as the installed one is, and its CMake package and fetch_sdk.sh.
cp "$T/fake-swiftc" "$T/tc/bin/swiftc"; ln -s ../../tc/bin/swiftc "$T/inst/bin/swiftc"
: > "$T/tc/share/cmake/MavergreenSwift/MavergreenSwiftConfig.cmake"
mkdir -p "$T/fsdk/MacOSX10.9.sdk"
printf '#!/bin/sh\necho "fetch_sdk MAVERICKS_SDK_SETTINGS_JSON=$MAVERICKS_SDK_SETTINGS_JSON $*" >> "%s/cmake-calls"\necho "%s/fsdk/MacOSX10.9.sdk"\n' "$T" "$T" \
  > "$T/tc/libexec/mavergreen-swift/fetch_sdk.sh"
# shipyard-cmake: logs each call; --install writes what the iTerm2 fixture installs (two programs, two frameworks) under
# --prefix, as cmake does.
cat > "$T/cm/bin/shipyard-cmake" <<EOF2
#!/bin/sh
echo "\$*" >> "$T/cmake-calls"
[ "\$1" = --install ] || exit 0
bd="\$2"; p="\$4"; mkdir -p "\$p/bin"; : > "\$bd/install_manifest.txt"
for x in iterm2_fixture iterm2_combo_filter; do printf '#!/bin/sh\n' > "\$p/bin/\$x"; chmod +x "\$p/bin/\$x"; done
for f in BetterFontPicker SearchableComboListView; do
  v="\$p/bin/\$f.framework/Versions/A"; mkdir -p "\$v/Resources"
  printf x > "\$v/\$f"; chmod +x "\$v/\$f"; printf x > "\$v/Resources/Info.plist"
  ln -s A "\$p/bin/\$f.framework/Versions/Current"; ln -s Versions/Current/\$f "\$p/bin/\$f.framework/\$f"
done
EOF2
printf '#!/bin/sh\nexit 0\n' > "$T/cm/bin/ninja"; chmod +x "$T/cm/bin/shipyard-cmake" "$T/cm/bin/ninja"
BUNDLED="bin/iterm2_fixture bin/iterm2_combo_filter bin/BetterFontPicker.framework/Versions/A/BetterFontPicker
         bin/SearchableComboListView.framework/Versions/A/SearchableComboListView"
# bundled <tarball> <what> -- the bundle holds the fixture's programs, frameworks (their links links) and cmake-fixtures.
bundled() {
  [ -f "$1" ] || fail "$2: no tarball"
  for f in $BUNDLED; do tar -tzf "$1" | grep -q "swift-runtime-selftest/$f\$" || fail "$2: the bundle lacks $f: $(tar -tzf "$1")"; done
  rm -rf "$T/xb"; mkdir -p "$T/xb"; tar -xzf "$1" -C "$T/xb"
  [ -L "$T/xb/swift-runtime-selftest/bin/BetterFontPicker.framework/BetterFontPicker" ] || fail "$2: the framework's link is not a link"
  [ "$(cat "$T/xb/swift-runtime-selftest/cmake-fixtures")" = iterm2 ] || fail "$2: cmake-fixtures does not name iterm2 alone"
}
rm -f "$T/cmake-calls" "$T/int-calls"
tarball="$( PATH="$T/cm/bin:$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/inst/bin/swiftc" SWIFT_RUNTIME_PREFIX="$P" \
  SELFTEST_SRC="$T/msrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" 2> "$T/out" | tail -1)" || fail "SWIFTC= mode with a cmake fixture failed: $(cat "$T/out")"
[ -f "$tarball" ] || fail "no tarball with a cmake fixture: $(cat "$T/out")"
c="$(grep -- '^-G Ninja ' "$T/cmake-calls" || :)"
[ "$(printf '%s\n' "$c" | grep -c .)" = 1 ] || fail "not one configure (the sample has no BEHAVIOURS): $(cat "$T/cmake-calls")"
# The prefix the link leads to, as cd ... && pwd spells it.
tcp="$(cd "$T/tc" && pwd)"
for want in "-S $T/msrc/cmake/iterm2 " "-DCMAKE_PREFIX_PATH=$tcp " "-DCMAKE_C_COMPILER=$T/c22/bin/clang " \
            "-DCMAKE_OBJC_COMPILER=$T/c22/bin/clang " "-DCMAKE_OSX_SYSROOT=$T/fsdk/MacOSX10.9.sdk " \
            "-DCMAKE_OSX_DEPLOYMENT_TARGET=10.9 " "-DCMAKE_OSX_ARCHITECTURES=x86_64"; do
  case "$c " in *"$want"*) ;; *) fail "the configure lacks '$want': $c" ;; esac
done
grep -qx 'fetch_sdk MAVERICKS_SDK_SETTINGS_JSON=1 ' "$T/cmake-calls" || fail "the SDK is not the toolchain's fetch_sdk.sh's with SDKSettings.json: $(cat "$T/cmake-calls")"
bd="$(printf '%s\n' "$c" | sed 's/.* -B \([^ ]*\) .*/\1/')"
grep -qx -- "--build $bd" "$T/cmake-calls" || fail "no build of $bd: $(cat "$T/cmake-calls")"
grep -q -- "^--install $bd --prefix " "$T/cmake-calls" || fail "no install: $(cat "$T/cmake-calls")"
[ ! -d "$bd" ] || fail "the build directory $bd was left behind"
bundled "$tarball" "built here"
for f in $BUNDLED; do
  grep -qx -- "llvm -rpath /usr/local/mavergreen/swift-runtime/lib/swift $P/lib/swift $T/dist/swift-runtime-selftest/$f" "$T/int-calls" \
    || fail "no rpath replacement for $f: $(cat "$T/int-calls")"
done
if grep -q -e 'Info\.plist' -e 'framework/BetterFontPicker$' "$T/int-calls"; then fail "rewrote a non-binary or a link: $(cat "$T/int-calls")"; fi
grep -qxF 'built: cmake fixture iterm2' "$T/out" || fail "did not say it built the fixture: $(cat "$T/out")"

echo "-- tests/cmake/: SELFTEST_CMAKE_BUILD keeps the build directory"
rm -f "$T/cmake-calls"
( unset SWIFT_RUNTIME_PREFIX; PATH="$T/cm/bin:$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFTC="$T/inst/bin/swiftc" SELFTEST_CMAKE_BUILD="$T/keep" \
  SELFTEST_SRC="$T/msrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 || fail "SELFTEST_CMAKE_BUILD failed: $(cat "$T/out")"
grep -q -- "-B $T/keep/iterm2 " "$T/cmake-calls" && [ -f "$T/keep/iterm2/install_manifest.txt" ] \
  || fail "the build directory is not $T/keep/iterm2, kept: $(cat "$T/cmake-calls")"

echo "-- tests/cmake/: without shipyard-cmake and ninja, SELFTEST_SUPPORT's cmake-fixtures.tar.gz (build-cross's) goes in"
echo "   instead; without that either, none does, saying so, and cmake-fixtures still names the fixture"
# PATH without each directory that holds a shipyard-cmake or a ninja, as the 10.9 guest's.
NOCM="$(printf '%s\n' "$T/darwin:$T/bin:$PATH" | tr ':' '\n' | while IFS= read -r d; do
  [ -n "$d" ] && [ ! -x "$d/shipyard-cmake" ] && [ ! -x "$d/ninja" ] && printf '%s:' "$d"; done)"; NOCM="${NOCM%:}"
FXS="$T/fxsup"; mkdir -p "$FXS/lib" "$FXS/modules/StdlibUnittest.swiftmodule" "$FXS/upstream" "$T/fxp"
: > "$FXS/lib/libswiftStdlibUnittest.dylib"; : > "$FXS/lib/libswiftSwiftPrivate.dylib"
# What build-cross packs: the fixture's install (the fake shipyard-cmake's), bin/ and all.
mkdir -p "$T/fxbd"; PATH="$T/cm/bin:$PATH" shipyard-cmake --install "$T/fxbd" --prefix "$T/fxp"
( cd "$T/fxp" && tar -czf "$FXS/cmake-fixtures.tar.gz" bin )
rm -f "$T/cmake-calls" "$T/int-calls"
tarball="$( PATH="$NOCM" CLANG22_PREFIX="$T/c22" SWIFTC="$T/inst/bin/swiftc" SWIFT_RUNTIME_PREFIX="$P" \
  SELFTEST_SUPPORT="$FXS" SELFTEST_SRC="$T/msrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" 2> "$T/out" | tail -1)" \
  || fail "SWIFTC= mode with a prebuilt fixture failed: $(cat "$T/out")"
[ -f "$tarball" ] || fail "no tarball with a prebuilt fixture: $(cat "$T/out")"
[ ! -f "$T/cmake-calls" ] || fail "ran shipyard-cmake without it on PATH: $(cat "$T/cmake-calls")"
grep -q "the cmake fixtures are $FXS/cmake-fixtures.tar.gz's, built elsewhere (no shipyard-cmake and ninja on PATH here)" "$T/out" \
  || fail "did not say the fixtures are SELFTEST_SUPPORT's: $(cat "$T/out")"
bundled "$tarball" "prebuilt"
for f in $BUNDLED; do
  grep -qx -- "llvm -rpath /usr/local/mavergreen/swift-runtime/lib/swift $P/lib/swift $T/dist/swift-runtime-selftest/$f" "$T/int-calls" \
    || fail "prebuilt: no rpath replacement for $f: $(cat "$T/int-calls")"
done
tarball="$( unset SWIFT_RUNTIME_PREFIX; PATH="$NOCM" CLANG22_PREFIX="$T/c22" SWIFTC="$T/inst/bin/swiftc" \
  SELFTEST_SRC="$T/msrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" 2> "$T/out" | tail -1)" || fail "SWIFTC= mode without shipyard-cmake failed: $(cat "$T/out")"
[ -f "$tarball" ] || fail "no tarball without shipyard-cmake: $(cat "$T/out")"
grep -qF 'make-selftest: the cmake fixtures were not built (no shipyard-cmake and ninja on PATH) and SELFTEST_SUPPORT has no cmake-fixtures.tar.gz: the bundle'"'"'s gate will fail each' "$T/out" \
  || fail "did not say the fixtures are missing: $(cat "$T/out")"
if tar -tzf "$tarball" | grep -q 'bin/iterm2_fixture$'; then fail "a bundle with no fixture built holds one"; fi
tar -xzf "$tarball" -C "$T/xb" swift-runtime-selftest/cmake-fixtures && [ "$(cat "$T/xb/swift-runtime-selftest/cmake-fixtures")" = iterm2 ] \
  || fail "a bundle missing its fixture does not name it in cmake-fixtures"

echo "-- tests/cmake/: the default mode skips the fixtures, saying so"
rm -f "$T/cmake-calls"
( unset SWIFT_RUNTIME_PREFIX SWIFTC TC; PATH="$T/cm/bin:$T/bin:$PATH" CLANG22_PREFIX="$T/c22" SWIFT_HOST_TOOLCHAIN="$T/htc" \
  SWIFT_WORK="$T/work" SHIPYARD_SCRIPTS="$T/shipyard" SELFTEST_SRC="$T/msrc" DIST="$T/dist" sh "$REPO/make-selftest.sh" ) > "$T/out" 2>&1 \
  || fail "the default mode failed with a cmake fixture: $(cat "$T/out")"
grep -qxF 'skipped: cmake fixtures need an installed or staged toolchain' "$T/out" || fail "the default mode did not skip the fixtures, saying so: $(cat "$T/out")"
[ ! -f "$T/cmake-calls" ] || fail "the default mode ran shipyard-cmake: $(cat "$T/cmake-calls")"

# lib.sh's selftest_corpus_without_view: the tests SDK_VIEW applies to in SWIFTC= mode: every test but those whose leading comment lines hold
# `// selftest: needs the SDK view`, whose names it prints, sorted; a marker past the leading comments is no marker.
# In this repo, the tests that import AppKit or Cocoa, which need the AppKit view, are the marked ones.
. "$REPO/lib.sh"
mkdir -p "$T/cv/src"
printf '%s\n' '// selftest: also -swift-version 6' '// selftest: needs the SDK view' 'import Foundation' > "$T/cv/src/b.swift"
printf '%s\n' '// selftest: needs the SDK view' 'print(1)' > "$T/cv/src/a.swift"
printf '%s\n' '// a plain test' 'print(2)' '// selftest: needs the SDK view' > "$T/cv/src/c.swift"
printf '%s\n' 'print(3)' > "$T/cv/src/d.swift"
left="$(selftest_corpus_without_view "$T/cv/src" "$T/cv/out")" || fail "selftest_corpus_without_view failed"
[ "$left" = " a.swift b.swift" ] || fail "it left out [$left], not [ a.swift b.swift]"
[ "$(ls "$T/cv/out" | tr '\n' ' ')" = "c.swift d.swift " ] || fail "the corpus holds $(ls "$T/cv/out" | tr '\n' ' ')"
cmp -s "$T/cv/src/c.swift" "$T/cv/out/c.swift" || fail "c.swift was not copied as it is"
left="$(selftest_corpus_without_view "$REPO/tests" "$T/cv/repo")" || fail "selftest_corpus_without_view failed on tests/"
[ "$left" = " appkit_overlay_test.swift" ] || fail "in tests/, it left out [$left]"
for f in "$T"/cv/repo/*.swift; do
  if grep -q '^import \(AppKit\|Cocoa\)$' "$f"; then fail "${f##*/} imports AppKit or Cocoa, and is not marked as needing the SDK view"; fi
done
echo "PASS"
