#!/bin/sh
# platform: host-agnostic
#   usage: sh scripts/pin-source-tarballs.sh [--check]
#          Writes into pins.env the SHA-256 of GitHub's tarball of each pinned source commit: LLVM_SHA's,
#          SWIFT_SHA's and CMARK_SHA's, as LLVM_TARBALL_SHA256, SWIFT_TARBALL_SHA256 and
#          CMARK_TARBALL_SHA256, by which the builds verify the sources they fetch (lib.sh's
#          fetch_source). Renovate moves a commit but cannot compute a hash: run this on a Swift bump's
#          branch and commit pins.env. A hash is written only for a tarball that holds exactly its
#          commit's files: the commit is fetched with shipyard's clone_pinned.sh and compared, by git,
#          with the extracted tarball (so this runs where git is; the builds never run it). --check
#          writes nothing, and fails naming each pin that is not its tarball's SHA-256. pins.env is
#          written once, after every row is verified, by a rename from beside it: a failure or a
#          signal anywhere leaves it as it was, with no temp file behind.
#          Exits (the pins bot relies on them): 0 the pins are current (or were just written); 3 --check
#          found a pin that is not its tarball's; 1 any failure (a tarball not its commit's tree, a
#          failed fetch, a refused digest, a missing pin line, a failed command); 2 usage, and only
#          usage; 130/143 on INT/TERM.
#          LINUX_SEED_SHA256 is a fourth, different row: swift.org's Linux toolchain tarball for the bumped
#          SWIFT_VERSION (LINUX_SEED_URL) is downloaded, and its hash written only if fetch-linux-seed.sh's
#          signature check passes against the PINNED key fingerprint, never against the old hash. A tarball
#          that fails it writes nothing and exits 1. This downloads ~1.1 GB, and the bot runs it only when a
#          source pin moved (a Swift bump). Needs gpg for that row.
#          DARWIN_SEED_PKG_SHA256 is a fifth: swift.org's macOS installer for SWIFT_VERSION (TOOLCHAIN_URL) is
#          downloaded, and its hash written only if shipyard's verify-apple-pkg.sh passes it against the
#          PINNED TOOLCHAIN_SIGNER (Apple's chain, the signature and every file's checksum, on any host);
#          a pkg it refuses writes nothing and exits 1. Needs python3 and OpenSSL 1.1 or later for that row.
#          Needs curl, git, tar, shasum, gpg and shipyard (msc.sh).
set -eu
CHECK=0
case "$#:${1:-}" in
  0:) ;;
  1:--check) CHECK=1 ;;
  *) echo "usage: sh scripts/pin-source-tarballs.sh [--check]" >&2; exit 2 ;;
esac
# Every exit from here is one this script chose (finish), or becomes 1: a command's own status under
# set -e (shipyard's 2 for a refused digest, git's 128) or a shell's under set -u must not read as
# usage (2) or stale (3) to the bot.
T=""; NEW=""; want=""
trap 'rc=$?; [ -z "$T" ] || rm -rf "$T"; [ -z "$NEW" ] || rm -f "$NEW"; [ "$rc" = "$want" ] || rc=1; exit "$rc"' EXIT
trap 'want=130; exit 130' INT
trap 'want=143; exit 143' TERM
finish() { want=$1; exit "$1"; }
fail() { echo "FAIL: $*" >&2; finish 1; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
. "$HERE/pins.env"
. "$HERE/lib.sh"    # -> LLVM_REPO_URL, SWIFT_REPO_URL, CMARK_REPO_URL
. "$HERE/msc.sh"    # -> $SHIPYARD (fetch_pinned_source.sh --url, clone_pinned.sh, mavericks_fetch.sh's shipyard_curl)
[ -f "$SHIPYARD/fetch_pinned_source.sh" ] || fail "the shipyard at $SHIPYARD has no fetch_pinned_source.sh -- install a newer shipyard pkg"
[ -f "$SHIPYARD/mavericks_fetch.sh" ] || fail "the shipyard at $SHIPYARD has no mavericks_fetch.sh"
[ -f "$SHIPYARD/verify-apple-pkg.sh" ] || fail "the shipyard at $SHIPYARD has no verify-apple-pkg.sh -- install shipyard v1.0.1103 or later"
. "$SHIPYARD/mavericks_fetch.sh"
for pin in LLVM_TARBALL_SHA256 SWIFT_TARBALL_SHA256 CMARK_TARBALL_SHA256 LINUX_SEED_SHA256 DARWIN_SEED_PKG_SHA256; do
  grep -q "^$pin=\"[0-9a-f]*\"" "$HERE/pins.env" || fail "pins.env has no $pin=\"...\" line"
done
T="$(mktemp -d "${TMPDIR:-/tmp}/pin-source-tarballs.XXXXXX")"
NEW="$HERE/pins.env.new.$$"   # beside pins.env, so the one write is a rename within a file system
cp "$HERE/pins.env" "$T/pins.env"   # the rows' new pins gather here; pins.env is untouched until all pass
rc=0
for row in "LLVM_TARBALL_SHA256 $LLVM_REPO_URL $LLVM_SHA $LLVM_TAG" "SWIFT_TARBALL_SHA256 $SWIFT_REPO_URL $SWIFT_SHA $SWIFT_TAG" \
           "CMARK_TARBALL_SHA256 $CMARK_REPO_URL $CMARK_SHA $CMARK_TAG"; do
  # shellcheck disable=SC2086  # four space-free words
  set -- $row
  pin=$1; repo=$2; commit=$3; tag=$4
  url="$(sh "$SHIPYARD/fetch_pinned_source.sh" --url "$repo" "$commit")" || fail "shipyard has no tarball URL for $repo at '$commit'"
  echo "==> $pin: $url"
  shipyard_curl "$url" "$T/$pin.tar.gz" || fail "could not fetch $url"
  sha="$(shasum -a 256 < "$T/$pin.tar.gz" | cut -c1-64)"
  mkdir -p "$T/$pin.x" && tar xzf "$T/$pin.tar.gz" -C "$T/$pin.x" || fail "could not extract $url"
  top="$(ls -A "$T/$pin.x")"
  [ -d "$T/$pin.x/$top" ] && [ "$(printf '%s\n' "$top" | wc -l | tr -d ' ')" = 1 ] || fail "$url holds more than one directory: $top"
  tree="$T/$pin.x/$top"
  # platform: git status never looks at an entry named .git (a directory, or a gitdir file) and
  #           never reports an empty directory, so a tarball could carry either unseen. Neither is in
  #           a commit's tree: git tracks no directory, and none of the three repos has a submodule
  #           (whose gitlink git archive writes as an empty directory).
  extra="$(find "$tree" \( -name .git -o -type d -empty \) -print | head -5)"
  [ -z "$extra" ] || { printf '%s\n' "$extra" >&2; fail "$url is not commit $commit's tree: it holds the .git or empty directory above"; }
  sh "$SHIPYARD/clone_pinned.sh" "$repo" "$tag" "$commit" "$T/$pin.git" || fail "could not clone $repo at $commit"
  # Every path, mode, link and byte of the commit, compared with the tarball's: git status of the
  # tarball's tree against the commit, untracked and ignored files included.
  # platform: some macOS gits fail with iconv_open(UTF-8, UTF-8-MAC) on swift's unicode paths unless
  #           core.precomposeunicode is off. The rest make the comparison the same on every host: a
  #           macOS clone's own core.ignorecase=true would pass a name that differs only in case, and
  #           fileMode, symlinks and autocrlf are set rather than left to the host's git.
  diffs="$(git -c core.precomposeunicode=false -c core.ignorecase=false -c core.autocrlf=false -c core.fileMode=true \
    -c core.symlinks=true --git-dir="$T/$pin.git/.git" --work-tree="$tree" status --porcelain --untracked-files=all --ignored)" \
    || fail "git could not compare $url with commit $commit"
  [ -z "$diffs" ] || { printf '%s\n' "$diffs" | head -20 >&2; fail "$url is not commit $commit's tree (the differences above)"; }
  echo "    $sha (the commit's tree, file for file)"
  eval "pinned=\${$pin}"
  if [ "$CHECK" = 1 ]; then
    [ "$pinned" = "$sha" ] || { echo "FAIL: pins.env's $pin is $pinned, but $url is $sha -- run sh scripts/pin-source-tarballs.sh and commit pins.env" >&2; rc=3; }
  elif [ "$pinned" != "$sha" ]; then
    awk -v k="$pin" -v v="$sha" 'index($0, k "=\"") == 1 { sub(/="[0-9a-f]*"/, "=\"" v "\"") } { print }' \
      "$T/pins.env" > "$T/pins.env.next" && mv "$T/pins.env.next" "$T/pins.env" || fail "could not write $pin"
    grep -q "^$pin=\"$sha\"" "$T/pins.env" || fail "could not write $pin into pins.env"
    echo "    $pin moves"
  fi
  rm -rf "$T/$pin.tar.gz" "$T/$pin.x" "$T/$pin.git"
done
# The Linux seed: the hash is written only for a tarball swift.org signed with the pinned key.
. "$HERE/fetch-linux-seed.sh"
pin=LINUX_SEED_SHA256
echo "==> $pin: $LINUX_SEED_URL"
linux_seed_download "$LINUX_SEED_URL" "$T/seed.tar.gz" || fail "could not fetch $LINUX_SEED_URL"
linux_seed_verify_signature "$T/seed.tar.gz" || fail "$LINUX_SEED_URL is not signed by the pinned key: writing nothing"
sha="$(linux_seed_sha256 "$T/seed.tar.gz")" || fail "could not hash $LINUX_SEED_URL"
case "$sha" in *[!0-9a-f]*|'') fail "the Linux seed's hash '$sha' is not 64 lowercase hex digits: writing nothing" ;; esac
[ "${#sha}" -eq 64 ] || fail "the Linux seed's hash '$sha' is not 64 lowercase hex digits: writing nothing"
echo "    $sha (signed by $LINUX_SEED_KEY_FPR)"
if [ "$CHECK" = 1 ]; then
  [ "$LINUX_SEED_SHA256" = "$sha" ] || { echo "FAIL: pins.env's $pin is $LINUX_SEED_SHA256, but $LINUX_SEED_URL is $sha -- run sh scripts/pin-source-tarballs.sh and commit pins.env" >&2; rc=3; }
elif [ "$LINUX_SEED_SHA256" != "$sha" ]; then
  awk -v k="$pin" -v v="$sha" 'index($0, k "=\"") == 1 { sub(/="[0-9a-f]*"/, "=\"" v "\"") } { print }' \
    "$T/pins.env" > "$T/pins.env.next" && mv "$T/pins.env.next" "$T/pins.env" || fail "could not write $pin"
  grep -q "^$pin=\"$sha\"" "$T/pins.env" || fail "could not write $pin into pins.env"
  echo "    $pin moves"
fi
rm -f "$T/seed.tar.gz"
# The Darwin seed: the hash is written only for an installer Apple's chain says TOOLCHAIN_SIGNER signed.
pin=DARWIN_SEED_PKG_SHA256
echo "==> $pin: $TOOLCHAIN_URL"
shipyard_curl "$TOOLCHAIN_URL" "$T/seed.pkg" || fail "could not fetch $TOOLCHAIN_URL"
sh "$SHIPYARD/verify-apple-pkg.sh" "$T/seed.pkg" "$TOOLCHAIN_SIGNER" || fail "$TOOLCHAIN_URL is not signed by $TOOLCHAIN_SIGNER: writing nothing"
sha="$(shasum -a 256 < "$T/seed.pkg" | cut -c1-64)"
case "$sha" in *[!0-9a-f]*|'') fail "the Darwin seed's hash '$sha' is not 64 lowercase hex digits: writing nothing" ;; esac
[ "${#sha}" -eq 64 ] || fail "the Darwin seed's hash '$sha' is not 64 lowercase hex digits: writing nothing"
echo "    $sha (signed by $TOOLCHAIN_SIGNER)"
if [ "$CHECK" = 1 ]; then
  [ "$DARWIN_SEED_PKG_SHA256" = "$sha" ] || { echo "FAIL: pins.env's $pin is $DARWIN_SEED_PKG_SHA256, but $TOOLCHAIN_URL is $sha -- run sh scripts/pin-source-tarballs.sh and commit pins.env" >&2; rc=3; }
elif [ "$DARWIN_SEED_PKG_SHA256" != "$sha" ]; then
  awk -v k="$pin" -v v="$sha" 'index($0, k "=\"") == 1 { sub(/="[0-9a-f]*"/, "=\"" v "\"") } { print }' \
    "$T/pins.env" > "$T/pins.env.next" && mv "$T/pins.env.next" "$T/pins.env" || fail "could not write $pin"
  grep -q "^$pin=\"$sha\"" "$T/pins.env" || fail "could not write $pin into pins.env"
  echo "    $pin moves"
fi
rm -f "$T/seed.pkg"
[ "$CHECK" = 0 ] || finish "$rc"
if cmp -s "$T/pins.env" "$HERE/pins.env"; then echo "pins.env: unchanged"; finish 0; fi
cp "$T/pins.env" "$NEW" && mv "$NEW" "$HERE/pins.env" || fail "could not write pins.env"
echo "pins.env: wrote the moved pins"
finish 0
