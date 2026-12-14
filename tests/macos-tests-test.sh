#!/bin/sh
# platform: host-agnostic -- git and sh
# usage: sh tests/macos-tests-test.sh
#   scripts/macos-tests.sh's lists name tests that exist, each once; scope runs the macOS job when one of
#   its tests' inputs changed, when there is no base, and when the base is not in the clone, and skips it
#   when only other files changed.
set -eu
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/macos-tests.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $1"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "no git -- skipping"; exit 77; }

lists="$(sed -n -e 's/^GUEST_TESTS="\(.*\)"$/\1/p' -e 's/^MAC_TESTS="\(.*\)"$/\1/p' "$R/scripts/macos-tests.sh")"
[ "$(printf '%s\n' "$lists" | wc -l | tr -d ' ')" -eq 2 ] || fail "no GUEST_TESTS and MAC_TESTS lists"
for t in $lists; do [ -f "$R/tests/$t-test.sh" ] || fail "no tests/$t-test.sh"; done
# shellcheck disable=SC2086  # the lists are words
dup="$(printf '%s\n' $lists | sort | uniq -d)"
[ -z "$dup" ] || fail "listed twice: $dup"

mkdir -p "$T/repo/scripts" "$T/repo/tests"
cp "$R/scripts/macos-tests.sh" "$T/repo/scripts/"
cd "$T/repo"
git init -q . && git config user.email t@t && git config user.name t
echo a > README.md; echo a > tests/notes.txt; echo a > tests/guard-archive-test.sh; echo a > lib.sh
git add -A && git commit -qm base
base="$(git rev-parse HEAD)"
scope() { sh scripts/macos-tests.sh scope "$@"; }
change() { echo b >> "$1"; git add -A; git commit -qm "$1"; git rev-parse HEAD; }

h="$(change README.md)"
case "$(scope "$base" "$h")" in skip*) ;; *) fail "README.md alone ran the macOS job: $(scope "$base" "$h")" ;; esac
h2="$(change tests/notes.txt)"
case "$(scope "$h" "$h2")" in skip*) ;; *) fail "a file no macOS test reads ran it" ;; esac
for f in tests/guard-archive-test.sh lib.sh; do
  b="$(git rev-parse HEAD)"; h="$(change "$f")"
  case "$(scope "$b" "$h")" in "run $f changed") ;; *) fail "$f changed, but scope said: $(scope "$b" "$h")" ;; esac
done
case "$(scope 0000000000000000000000000000000000000000 "$h")" in run*) ;; *) fail "a new branch (no base) skipped" ;; esac
case "$(scope "" "$h")" in run*) ;; *) fail "an empty base skipped" ;; esac
case "$(scope 1111111111111111111111111111111111111111 "$h")" in run*) ;; *) fail "a base not in the clone skipped" ;; esac
echo "PASS: macos-tests"
