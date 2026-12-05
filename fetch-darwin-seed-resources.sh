#!/bin/bash
# platform: host-agnostic -- the Linux build calls this with bsdtar to extract Darwin resources
# with bsdtar. The installer digest comes from a macOS signature-verified copy.
# usage: bash fetch-darwin-seed-resources.sh    prints the extracted toolchain's usr directory
set -euo pipefail

[ "$#" -eq 0 ] || { echo "usage: bash fetch-darwin-seed-resources.sh" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/pins.env"
. "$HERE/lib.sh"
. "$HERE/msc.sh"
. "$SHIPYARD/mavericks_fetch.sh"

command -v bsdtar >/dev/null 2>&1 || { echo "FAIL: Darwin Swift resources require bsdtar" >&2; exit 1; }
cache="$SWIFT_BUILD/cache"
shipyard_fetch_verified "$TOOLCHAIN_URL" "$DARWIN_SEED_PKG_SHA256" "$cache" "$TOOLCHAIN_ASSET" || exit 1
dest="$cache/darwin-resources-$DARWIN_SEED_PKG_SHA256"

has_resources() {
  for arch in arm64 x86_64; do
    [ -f "$1/usr/lib/swift/macosx/Swift.swiftmodule/$arch-apple-macos.swiftinterface" ] || return 1
  done
  [ -f "$1/usr/lib/swift/macosx/libswiftCore.dylib" ] && [ -f "$1/usr/lib/swift/shims/Visibility.h" ] \
    && [ -f "$1/usr/lib/swift/clang/include/stddef.h" ]
}

if ! has_resources "$dest"; then
  [ ! -e "$dest" ] || { echo "FAIL: incomplete Darwin Swift resources at $dest" >&2; exit 1; }
  scratch="$(mktemp -d "$cache/.darwin-resources.XXXXXX")"
  trap 'rm -rf "$scratch"' EXIT
  bsdtar -xOf "$cache/$TOOLCHAIN_ASSET" "${SWIFT_TAG}-osx-package.pkg/Payload*" \
    | bsdtar -xf - -C "$scratch" ./usr/lib/swift ./usr/lib/clang
  has_resources "$scratch" || { echo "FAIL: Darwin Swift resources incomplete in $TOOLCHAIN_ASSET" >&2; exit 1; }
  mv -T "$scratch" "$dest" 2>/dev/null || has_resources "$dest"
fi
printf '%s\n' "$dest/usr"
