#!/bin/sh
# platform: host-agnostic -- scope runs on Linux (git), guest on OS X 10.9 (its sh and clang22), mac on a modern Mac
# usage: scripts/macos-tests.sh scope <base> <head>   prints "run <why>" or "skip <why>"
#        scripts/macos-tests.sh guest                 runs the guest's tests on OS X 10.9 with clang22's tools
#        scripts/macos-tests.sh mac                   runs the modern Mac's tests
#   The repo tests that Linux skips. GUEST_TESTS pass on OS X 10.9 with no Command Line Tools, clang22's
#   cc, ar, nm, otool, lipo and install_name_tool taking their names. MAC_TESTS need a modern Mac's own
#   tools (dyld_info, xcrun's SDK, pkgutil and PlistBuddy, cctools' output); each leaves this list when
#   it is ported to Linux (INGREDIENTS.md "macos-runner:release.yml:macos-tests", QUEUE 298). In both
#   lists a skip (77) is a failure.
set -eu
R="$(cd "$(dirname "$0")/.." && pwd)"
GUEST_TESTS="build-llvm-mode build-toolchain-host build-mavericks-host expand-toolchain macho-preflight recaulk-subset selftest-gate"
MAC_TESTS="audit-imports guard-archive imports-on-10.9 libcxx-rpath package-toolchain recaulk-notices stage-and-package"

each() {  # $@ = test names; runs each, a skip failing it
  bad=""
  for t in "$@"; do
    s=0; sh "$R/tests/$t-test.sh" || s=$?
    if [ "$s" -eq 0 ]; then echo "PASS $t"; else echo "FAIL $t (exit $s; 77, a skip, is a failure here)"; bad="$bad $t"; fi
  done
  [ -z "$bad" ] || { echo "failed:$bad"; exit 1; }
}

case "${1:-}" in
  scope)
    [ $# -eq 3 ] || { echo "usage: macos-tests.sh scope <base> <head>" >&2; exit 2; }
    case "$2" in ''|0000000000000000000000000000000000000000) echo "run no base to compare"; exit 0 ;; esac
    files="$(git -C "$R" diff --name-only "$2" "$3" 2>/dev/null)" || { echo "run base $2 is not in this clone"; exit 0; }
    pat="^(tests/($(echo "$MAC_TESTS" | sed 's/ /|/g'))-test\.sh|tests/lib/|scripts/|lib\.sh|msc\.sh|package\.sh|package-toolchain\.sh|pins\.env|VERSION|components/|\.github/workflows/release\.yml)"
    hit="$(printf '%s\n' "$files" | grep -E "$pat" | head -n 1)" || true
    if [ -n "$hit" ]; then echo "run $hit changed"; else echo "skip none of the macOS tests' inputs changed"; fi ;;
  guest)
    T="${TMPDIR:-/tmp}/macos-tests-tools"; rm -rf "$T"; mkdir -p "$T"
    C=/usr/local/mavergreen/clang22/bin
    for p in cc:clang c++:clang++ clang:clang clang++:clang++ ar:llvm-ar ranlib:llvm-ranlib nm:llvm-nm otool:llvm-otool \
             lipo:llvm-lipo strings:llvm-strings strip:strip size:llvm-size libtool:llvm-libtool-darwin \
             install_name_tool:llvm-install-name-tool; do
      [ -x "$C/${p#*:}" ] || { echo "no $C/${p#*:}: install clang22 first"; exit 1; }
      ln -s "$C/${p#*:}" "$T/${p%%:*}"
    done
    PATH="$T:$PATH"; export PATH
    # shellcheck disable=SC2086  # the lists are words
    each $GUEST_TESTS ;;
  mac)
    # shellcheck disable=SC2086
    each $MAC_TESTS ;;
  *) echo "usage: macos-tests.sh scope <base> <head> | guest | mac" >&2; exit 2 ;;
esac
