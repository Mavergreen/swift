# platform: host-agnostic
#   usage: . tests/lib/fake-toolchain-build.sh; fake_toolchain_build <work-dir> [x86_64|arm64]
#          Lays out, under <work-dir>, a fake of every build output scripts/stage-toolchain.sh reads for
#          that toolchain host (default x86_64): build.sh's stdlib-build, build-toolchain.sh's swift-x86
#          and llvm-x86 (arm64: swift-arm64 and llvm-arm64), build-builtins.sh's builtins-x86, the
#          llvm-project checkout, overlays/src/apinotes (overlay-sources.sh's Dispatch.apinotes, Foundation.apinotes, CoreGraphics.apinotes and AppKit.apinotes); each file holds its own relative path. Called for both hosts, the two
#          share the rest. Build.sh's AppKit SDK view's two stamps, overlays/sdk-metadata/appkit/stamps/swift-foundation
#          and swift-appkit, each `<name> <pins.env's RECAULK_VERSION> <a sha256>`. And <work-dir>/recaulk, a Recaulk prefix as fetch-recaulk.sh prints one, at
#          $REPO/pins.env's RECAULK_VERSION, with its include/recaulk/dispatch/dispatch.h and pthread/qos.h (the caller sets REPO). Run stage-toolchain.sh over it with
#          SWIFT_WORK=<work-dir> and --recaulk <work-dir>/recaulk. Shared, so a test
#          that needs a staged payload gets the one stage-toolchain.sh really lays out, not a copy that
#          could drift from it.
fake_toolchain_build() {
  _fw="$1"
  case "${2:-x86_64}" in
    x86_64) _fs=swift-x86; _fl=llvm-x86 ;;
    arm64) _fs=swift-arm64; _fl=llvm-arm64 ;;
    *) echo "fake_toolchain_build: no host '$2'" >&2; return 2 ;;
  esac
  mkdir -p "$_fw/$_fs/bin" "$_fw/$_fs/share/swift/diagnostics" "$_fw/$_fl/bin" \
    "$_fw/$_fl/lib/clang/21/include" "$_fw/stdlib-build/lib/swift/macosx/x86_64" \
    "$_fw/stdlib-build/lib/swift/macosx/Swift.swiftmodule" "$_fw/stdlib-build/lib/swift/macosx/SwiftOnoneSupport.swiftmodule" \
    "$_fw/stdlib-build/lib/swift/macosx/Darwin.swiftmodule" "$_fw/stdlib-build/lib/swift/macosx/ObjectiveC.swiftmodule" \
    "$_fw/stdlib-build/lib/swift/macosx/Dispatch.swiftmodule" "$_fw/stdlib-build/lib/swift/macosx/CoreFoundation.swiftmodule" \
    "$_fw/stdlib-build/lib/swift/macosx/CoreGraphics.swiftmodule" "$_fw/stdlib-build/lib/swift/macosx/Foundation.swiftmodule" \
    "$_fw/stdlib-build/lib/swift/macosx/AppKit.swiftmodule" \
    "$_fw/stdlib-build/lib/swift/macosx/_Concurrency.swiftmodule" "$_fw/stdlib-build/lib/swift/macosx/_Builtin_float.swiftmodule" \
    "$_fw/stdlib-build/lib/swift/shims" "$_fw/llvm-project/llvm" "$_fw/builtins-x86/lib/darwin"
  for _ff in $_fs/bin/swift-frontend $_fl/bin/lld $_fl/bin/clang $_fl/bin/dsymutil $_fl/lib/clang/21/include/stdint.h \
    stdlib-build/lib/swift/macosx/x86_64/libswiftCore.dylib stdlib-build/lib/swift/macosx/x86_64/libswiftSwiftOnoneSupport.dylib \
    stdlib-build/lib/swift/macosx/x86_64/libswiftDarwin.dylib stdlib-build/lib/swift/macosx/x86_64/libswiftObjectiveC.dylib \
    stdlib-build/lib/swift/macosx/x86_64/libswiftDispatch.dylib stdlib-build/lib/swift/macosx/x86_64/libswiftCoreFoundation.dylib \
    stdlib-build/lib/swift/macosx/x86_64/libswiftCoreGraphics.dylib stdlib-build/lib/swift/macosx/x86_64/libswiftFoundation.dylib \
    stdlib-build/lib/swift/macosx/x86_64/libswiftAppKit.dylib \
    stdlib-build/lib/swift/macosx/x86_64/libswift_Concurrency.dylib stdlib-build/lib/swift/macosx/x86_64/libswift_Builtin_float.dylib \
    stdlib-build/lib/swift/macosx/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/SwiftOnoneSupport.swiftmodule/x86_64-apple-macos.swiftmodule \
    stdlib-build/lib/swift/macosx/layouts-x86_64.yaml stdlib-build/lib/swift/shims/module.modulemap \
    $_fs/share/swift/compatibility-symbols $_fs/share/swift/diagnostics/en.db \
    $_fs/share/swift/diagnostics/en.strings $_fs/share/swift/diagnostics/.gitkeep \
    $_fs/share/swift/diagnostics/generated llvm-project/llvm/LICENSE.TXT \
    builtins-x86/lib/darwin/libclang_rt.osx.a recaulk/lib/librecaulk.a recaulk/share/recaulk/notices.tsv \
    recaulk/include/recaulk/dispatch/dispatch.h recaulk/include/recaulk/pthread/qos.h \
    overlays/src/apinotes/Dispatch.apinotes overlays/src/apinotes/Foundation.apinotes overlays/src/apinotes/CoreGraphics.apinotes \
    overlays/src/apinotes/AppKit.apinotes; do
    mkdir -p "$(dirname "$_fw/$_ff")"; echo "$_ff" > "$_fw/$_ff"
  done
  _fv="$(sed -n 's/^RECAULK_VERSION="\([^"]*\)".*/\1/p' "$REPO/pins.env")"
  fake_recaulk_plist "$_fv" > "$_fw/recaulk/mavergreen.plist"
  mkdir -p "$_fw/overlays/sdk-metadata/appkit/stamps"
  echo "swift-foundation $_fv 1111111111111111111111111111111111111111111111111111111111111111" > "$_fw/overlays/sdk-metadata/appkit/stamps/swift-foundation"
  echo "swift-appkit $_fv 2222222222222222222222222222222222222222222222222222222222222222" > "$_fw/overlays/sdk-metadata/appkit/stamps/swift-appkit"
  unset _fw _ff _fs _fl _fv
}

# fake_recaulk_plist <version> -- a Recaulk prefix's mavergreen.plist, as its pkg installs it, of <version>.
fake_recaulk_plist() {
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0">' '<dict>' \
    '  <key>identifier</key>' '  <string>dev.mavergreen.recaulk</string>' \
    '  <key>version</key>' "  <string>$1</string>" '</dict>' '</plist>'
}
