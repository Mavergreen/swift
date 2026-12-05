#!/bin/sh
# platform: host-agnostic -- shipyard's seams build the pkg with stevedore, on Linux as on a Mac
# Package $OUT (from build.sh) into a distributable .pkg.
# shipyard's build_component_pkg.sh -> flat component pkg, then its set_install_floor.sh wraps it with a
# 10.9.5 install floor + self-checks it. A pkg's bytes depend only on the staged tree, the arguments and
# SOURCE_DATE_EPOCH (the commit time, below), so every host builds the same pkg from the same payload.
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib.sh"    # -> $SWIFT_BUILD
OUT="${OUT:-$SWIFT_BUILD/payload/runtime}"
DIST="${DIST:-$SWIFT_BUILD/dist}"
# The full version: reuses VERSION if the workflow already resolved it this run, else derives it
# from UPSTREAM_VERSION + the shipped tags. Never a committed file.
[ -f "$HERE/UPSTREAM_VERSION" ] || sh "$HERE/scripts/derive-upstream-version.sh" >/dev/null
. "$HERE/msc.sh"        # -> $SHIPYARD: resolve-version, stage_product, build_component_pkg and set_install_floor
VERSION="$(MAVERICKS_ROOT="$HERE" sh "$SHIPYARD/resolve-version.sh")"
export_source_date_epoch "$HERE"
IDENTIFIER="${PKG_IDENTIFIER:-dev.mavergreen.swift-runtime}"
NAME="swift-runtime-${VERSION}"
mkdir -p "$DIST"
[ -f "$OUT/usr/local/mavergreen/swift-runtime/lib/swift/libswiftCore.dylib" ] || { echo "no build in $OUT; run build.sh" >&2; exit 1; }

echo ">> resources (welcome + license shown at install)"
RES="$DIST/resources"; mkdir -p "$RES"
cp "$HERE/scripts/resources/Welcome.html" "$RES/"
LICENSE_TXT="$OUT/usr/local/mavergreen/swift-runtime/share/doc/LICENSE.txt"
[ -f "$LICENSE_TXT" ] || { echo "no $LICENSE_TXT; run build.sh (it vendors the license)" >&2; exit 1; }
cp "$LICENSE_TXT" "$RES/"

# Nothing installs at the root of the disk. The component pkg's --root "$OUT" --install-location / ships
# every file in $OUT, so a stray file here (the license once was) lands in / on every user's machine.
stray="$(find "$OUT" -mindepth 1 -maxdepth 1 ! -type d)"
[ -z "$stray" ] || { echo "files at the payload root would install into /: $stray" >&2; exit 1; }

echo ">> stage the manifest, install scripts, and the updater app + LaunchAgent (if built)"
UPD_APP="${UPD_APP:-$SWIFT_BUILD/build/updater/swift-runtime-updater.app}"
# Only this step puts anything under $OUT/Library, and $OUT persists between builds: clear it, or a
# previous run's updater ships alongside this one.
rm -rf "$OUT/Library"
SCR="$DIST/pkg-scripts"; rm -rf "$SCR"
set -- --stage "$OUT" --product swift-runtime --name "Mavericks Swift Runtime" --version "$VERSION" --scripts-out "$SCR"
# spec: INGREDIENTS.md "One C++ runtime" -- the runtime links libcxx22's
#       libc++, so the pkg requires libcxx22 at pins.env's CLANG22_VERSION or later
CLANG22_VERSION="$(sed -n 's/^CLANG22_VERSION="\([^"]*\)".*/\1/p' "$HERE/pins.env")"
[ -n "$CLANG22_VERSION" ] || { echo "no CLANG22_VERSION in $HERE/pins.env" >&2; exit 1; }
set -- "$@" --requires "libcxx22>=$CLANG22_VERSION"
if [ -d "$UPD_APP" ]; then
  set -- "$@" --updater-app "$UPD_APP"
elif [ "${REQUIRE_UPDATER:-}" = 1 ]; then
  echo "no updater app at $UPD_APP, and REQUIRE_UPDATER=1: a release never ships without its updater -- build it: shipyard-cmake --build \"\$SWIFT_BUILD/build/updater\" --target swift-runtime-updater" >&2
  exit 1
else
  echo "   (no updater app at $UPD_APP; packaging runtime only -- build it: shipyard-cmake --build \"\$SWIFT_BUILD/build/updater\")"
fi
sh "$SHIPYARD/stage_product.sh" "$@"
# The staged updater can inherit private modes from CMake or its input cache.
# The installed payload must be readable and its directories traversable.
find "$OUT" \( -type d -o -type f \) -exec chmod a+rX {} +
# A pkg installs each entry's mode as staged, the payload root's onto / itself, so nothing it ships may be
# writable by group or other. Checked here, on the final tree: stage-runtime.sh stages the runtime 0755 and
# 0644 under any umask, and stage_product.sh has just added the manifest, the updater and its LaunchAgent.
writable="$(find "$OUT" ! -type l \( -perm -020 -o -perm -002 \))"
[ -z "$writable" ] || { echo "group- or world-writable entries in $OUT would install so (restage it with build.sh, and stage the updater from a 0755 tree): $writable" >&2; exit 1; }

echo ">> flat component pkg (payload -> /usr/local/mavergreen/swift-runtime, /Library; shared helper)"
sh "$SHIPYARD/build_component_pkg.sh" --root "$OUT" --identifier "$IDENTIFIER" --version "$VERSION" \
  --scripts "$SCR" \
  --install-location / --out "$DIST/swift-runtime-component.pkg" >/dev/null

echo ">> product archive with 10.9.5 floor (shared helper)"
# The workflow names the Shipyard release used by this run. Linux's installed CMake metadata
# may carry the project's default version instead of that release's version.
set --
if [ -n "${SHIPYARD_VERSION:-}" ]; then set -- --base-version "$SHIPYARD_VERSION"; fi
sh "$SHIPYARD/set_install_floor.sh" \
  --identifier "$IDENTIFIER" \
  --title "Mavericks Swift Runtime — Swift core runtime for OS X 10.9" \
  --component "$DIST/swift-runtime-component.pkg" \
  --out "$DIST/${NAME}.pkg" \
  --resources "$RES" --welcome Welcome.html --license LICENSE.txt --host-arch x86_64 "$@" --require-scripts

# The component pkg is an intermediate (no 10.9.5 OS floor -- installing it directly would bypass the
# gate). Only the product archive ships; drop the intermediate so it can't leak into the release glob.
rm -f "$DIST/swift-runtime-component.pkg"

echo ">> checksums"
# platform: 10.9's sh (bash 3.2.53) has a set -e that does not stop for a failing ( ... ) subshell.
( cd "$DIST" && shasum -a 256 "${NAME}.pkg" > SHA256SUMS ) || exit 1
cat "$DIST/SHA256SUMS"
echo "OK -> $DIST/${NAME}.pkg"
