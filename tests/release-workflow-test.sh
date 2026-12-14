#!/bin/sh
# platform: host-agnostic
# usage: sh tests/release-workflow-test.sh
#   Keep the build check fail-closed, match the Linux packages to their native gates, and
#   preserve the compiler cache inputs, cold publishing, binary guards and release versioning.
#   The mutations below verify that removing a gate fails the test.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/release-workflow-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# Both shipped toolchain packages must be built on Linux, on a pinned ubuntu image (Renovate moves it). Only their target smoke and
# the upstream mirror's Apple signature verification need the Apple-silicon runner.
linux_cutover() {
  for job in build-cross build; do
    awk -v job="  $job:" '$0 == job { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" |
      grep -qE '^    runs-on: ubuntu-[0-9]+\.[0-9]+$' || { echo "$job must build the shipped toolchain on Linux"; return 1; }
  done
  awk '$0 == "  on-apple-silicon:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/apple"
  grep -qx '    runs-on: macos-26' "$T/apple" &&
    grep -q 'STAGE_HOST=arm64 sh tests/toolchain-smoke-test.sh' "$T/apple" &&
    grep -q './mirror-toolchain.sh' "$T/apple" ||
    { echo "Apple-silicon acceptance must execute the compiler and verify any first-release mirror"; return 1; }
  if grep -q 'run-repo-tests.sh' "$T/apple"; then echo "Apple-silicon acceptance runs the repo tests, which the tests job runs on Linux"; return 1; fi
}

# spec: QUEUE 261 -- the repo's tests run on Linux on every push; the ones Linux skips run in the 10.9 guest
#       and, path-scoped, on a modern Mac; collect waits for all three
repo_tests() {
  awk '$0 == "  tests:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/tj"
  grep -qx '    runs-on: ubuntu-latest' "$T/tj" && grep -q 'run-repo-tests.sh' "$T/tj" && ! grep -q '^    if:' "$T/tj" \
    || { echo "the tests job must run the repo's tests on Linux on every push"; return 1; }
  awk '$0 == "  macos-tests:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/mj"
  grep -qxF "    if: \${{ needs.macos-tests-scope.outputs.decision == 'run' }}" "$T/mj" && grep -q 'sh scripts/macos-tests.sh mac$' "$T/mj" \
    || { echo "macos-tests must run only the Mac's list, only when its scope says run"; return 1; }
  awk '$0 == "  macos-tests-scope:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/sj"
  grep -qx '    runs-on: ubuntu-latest' "$T/sj" && grep -qF 'sh scripts/macos-tests.sh scope "$BASE" "$GITHUB_SHA"' "$T/sj" \
    && grep -qF 'if [ "$PUBLISH" = yes ]; then line="run this run publishes"; fi' "$T/sj" \
    || { echo "macos-tests-scope must scope on Linux, and always run when publishing"; return 1; }
  awk '$0 == "  vm-test-prebuilt:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/gj"
  awk '/install clang22\/mavericks-clang-22-native/ { c = NR } /^            SHIPYARD_SCRIPTS="\$PWD\/.guest-shipyard" sh scripts\/macos-tests.sh guest$/ { g = NR } END { exit !(c && g > c) }' "$T/gj" \
    || { echo "the 10.9 guest must run its list with clang22 installed and shipyard's scripts"; return 1; }
  grep -qx '      - run: cp -R "$SHIPYARD_SCRIPTS" .guest-shipyard' "$T/gj" \
    || { echo "the 10.9 guest's shipyard scripts must come from the job's own install"; return 1; }
  awk '$0 == "  collect:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/colj"
  grep -q '^    needs: .*\btests, macos-tests-scope, macos-tests\]' "$T/colj" \
    && grep -qF "needs.tests.result == 'success' && needs.macos-tests-scope.result == 'success' && contains(fromJSON('[\"success\",\"skipped\"]'), needs.macos-tests.result)" "$T/colj" \
    || { echo "collect must wait for the tests, the scope and the macOS tests"; return 1; }
}

# The checks, on the workflow $1; the first that fails names itself on stdout.
check() {
  linux_cutover "$1" || return 1
  repo_tests "$1" || return 1
  awk '/^  build:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/job"
  awk '$0 == "  on-apple-silicon:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/apple"
  grep -qx '    needs: \[version, linux-compiler-probe, darwin-llvm, build-cross\]' "$T/job" || { echo "build must need exactly its Linux prerequisites, never a macOS job"; return 1; }
  grep -qxF "    if: \${{ !cancelled() && needs.build-cross.result == 'success' && needs.version.outputs.publish == 'yes' }}" "$T/apple" \
    || { echo "Apple-silicon acceptance must run only when the run publishes"; return 1; }
  awk '/^  publish:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/pub"
  grep -qx '    needs: \[collect, scan, vm-test, vm-test-prebuilt, on-apple-silicon\]' "$T/pub" \
    && grep -q "needs.on-apple-silicon.result == 'success'" "$T/pub" \
    || { echo "publish must wait for Apple-silicon acceptance"; return 1; }
  grep -qx '    if: ${{ !cancelled() }}' "$T/job" || { echo "build is skipped when a need fails"; return 1; }
  awk '/^    steps:$/ { s = 1; next } s && /^      - / { print; getline; print; exit }' "$T/job" > "$T/first"
  grep -qx '      - name: Fail unless both Linux builds can proceed' "$T/first" \
    && grep -qxF "        if: \${{ needs.version.result != 'success' || needs.linux-compiler-probe.result != 'success' || needs.darwin-llvm.result != 'success' || needs.build-cross.result != 'success' }}" "$T/first" \
    || { echo "build's first step is not the guard"; return 1; }
  awk '/^      - name: Fail unless both Linux builds can proceed$/ { g = 1; next } g && /^      - / { exit } g' "$T/job" > "$T/guard"
  grep -qx '          exit 1' "$T/guard" || { echo "the guard does not fail"; return 1; }
}

W="$REPO/.github/workflows/release.yml"
linux_cutover "$W" > "$T/why" || fail "$(cat "$T/why")"
check "$W" > "$T/why" || fail "release.yml: $(cat "$T/why")"

# The archives each toolchain bundles are not executable, so the guard steps' Mach-O lists miss them: each
# step guards its payload's builtins archive and Recaulk's (linked whole) by name.
archives() {
  for job in build-cross build; do
    awk -v j="  $job:" '$0 == j { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/$job"
    grep -q '^          \./scripts/guard\.sh .*/lib/clang/\*/lib/darwin/libclang_rt\.osx\.a$' "$T/$job" \
      || { echo "$job does not guard its builtins archive by name"; return 1; }
    grep -A1 '^          \./scripts/guard\.sh --linked-with ".*/bin/ld64\.lld"' "$T/$job" | grep -q '/lib/recaulk/librecaulk\.a"$' \
      || { echo "$job does not guard its Recaulk archive by name, linked whole"; return 1; }
  done
}
archives "$W" > "$T/why" || fail "release.yml: $(cat "$T/why")"
for job in build-cross build; do
  sed "/^  $job:\$/,/^  [a-z-]*:\$/{/--linked-with/d;}" "$W" > "$T/no-rk.yml"
  if archives "$T/no-rk.yml" > /dev/null; then fail "a $job without Recaulk's guard passed"; fi
done

# The Mach-O files of each toolchain payload: build-cross names its fourteen in the want list and guards the nine
# dylibs among them and recaulk-materialize; build, which finds its own, wants fourteen.
STDLIB_DYLIBS="libswiftCore libswiftSwiftOnoneSupport libswiftDarwin libswiftObjectiveC libswiftDispatch libswift_Concurrency libswiftCoreFoundation libswiftCoreGraphics libswiftFoundation"
machos() {
  awk '$0 == "  build-cross:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/bc"
  awk '/^      - name: Compat guard over the cross toolchain payload/ { on = 1; next } on && /^      - / { exit } on' "$T/bc" > "$T/bcg"
  grep -qx '          # Exactly these fourteen, so nothing new in the payload goes unguarded.' "$T/bcg" \
    || { echo "build-cross's want list does not say fourteen"; return 1; }
  sed -n '/^          printf /,/cross-want"$/p' "$T/bcg" > "$T/want"
  sed -n '/^          \.\/scripts\/guard\.sh "\$P\/lib\/swift\/macosx/,/[^\\]$/p' "$T/bcg" > "$T/gd"
  for l in $STDLIB_DYLIBS; do
    grep -q "\"\$P/lib/swift/macosx/$l\.dylib\"" "$T/want" || { echo "build-cross's want list lacks $l.dylib"; return 1; }
    grep -q "\"\$P/lib/swift/macosx/$l\.dylib\"" "$T/gd" || { echo "build-cross does not guard $l.dylib"; return 1; }
  done
  [ "$(grep -o '"\$P/[^"]*"' "$T/want" | wc -l | tr -d ' ')" = 14 ] || { echo "build-cross's want list does not name 14 files"; return 1; }
  grep -q '"\$P/lib/swift/sdk-view/bin/recaulk-materialize"' "$T/want" || { echo "build-cross's want list lacks recaulk-materialize"; return 1; }
  grep -qx '          MAVERICKS_ALLOW_ARCHS="arm64 x86_64" ./scripts/guard.sh "\$P/lib/swift/sdk-view/bin/recaulk-materialize"' "$T/bcg" \
    || { echo "build-cross does not guard recaulk-materialize"; return 1; }
  awk '$0 == "  build:" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/b"
  grep -q '^          \[ "\$n" -eq 14 \] ||' "$T/b" || { echo "build does not want 14 Mach-O files"; return 1; }
  grep -qx '          MAVERICKS_ALLOW_ARCHS="arm64 x86_64" ./scripts/guard.sh "\$RM"' "$T/b" || { echo "build does not guard recaulk-materialize"; return 1; }
}
machos "$W" > "$T/why" || fail "release.yml: $(cat "$T/why")"
for m in 's/ "\$P\/lib\/swift\/macosx\/libswiftFoundation\.dylib"//' 's/-eq 14 /-eq 13 /' 's/Exactly these fourteen/Exactly these/' \
         '/guard\.sh "\$P\/lib\/swift\/sdk-view\/bin\/recaulk-materialize"$/d' '/guard\.sh "\$RM"$/d'; do
  sed "$m" "$W" > "$T/mutant-m.yml"
  if machos "$T/mutant-m.yml" > "$T/why"; then fail "accepted a payload list mutated by $m"; fi
  echo "  refused $m: $(cat "$T/why")"
done

# The runtime and both toolchain updaters use pinned clang22 and refuse a Swift runtime link.
updater() {
  awk '/^  linux-runtime:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" | grep -qx '        run: sh scripts/build-runtime-updater.sh' \
    || { echo "linux-runtime does not build the updater with scripts/build-runtime-updater.sh"; return 1; }
  U="$2"
  ! grep -v '^[[:space:]]*#' "$U" | grep -q '/usr/bin/clang' || { echo "build-runtime-updater.sh builds the runtime's updater with /usr/bin/clang"; return 1; }
  grep -q 'CL="$(sh "$HERE/fetch-clang22.sh")"' "$U" || { echo "build-runtime-updater.sh does not take clang22 from fetch-clang22.sh"; return 1; }
  for a in '-DCMAKE_OBJC_COMPILER="$CL/bin/clang"' -DCMAKE_OBJC_COMPILER_TARGET=x86_64-apple-macos10.9 \
    -DCMAKE_OBJC_FLAGS=--no-default-config -DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld \
    '-DCMAKE_TOOLCHAIN_FILE="$SHIPYARD/../MavericksToolchain.cmake"'; do
    grep -qF -- "$a" "$U" || { echo "build-runtime-updater.sh does not configure $a"; return 1; }
  done
  grep -qF '"$CL/bin/llvm-otool" -L "$B/swift-runtime-updater.app/Contents/MacOS/swift-runtime-updater"' "$U" \
    && grep -q "| grep -q 'libswift' || { echo \"::error::updater links a Swift runtime library (self-update circularity)\" >&2; exit 1; }" "$U" \
    || { echo "build-runtime-updater.sh does not fail on an updater that links a Swift runtime library"; return 1; }
}
UPD="$REPO/scripts/build-runtime-updater.sh"
[ -f "$UPD" ] || fail "no scripts/build-runtime-updater.sh"
for gone in linux-build.yml linux-runtime.yml; do
  [ ! -e "$REPO/.github/workflows/$gone" ] || fail ".github/workflows/$gone is still here: release.yml's Linux jobs are the one Linux path per push"
done
updater "$W" "$UPD" > "$T/why" || fail "release.yml: $(cat "$T/why")"
upd_mutant() {
  sed "$2" "$UPD" > "$T/mutant.sh"
  if updater "$W" "$T/mutant.sh" > "$T/why"; then fail "accepted $1"; fi
  echo "  refused $1: $(cat "$T/why")"
}
upd_mutant "an updater built by Apple's clang" 's|-DCMAKE_OBJC_COMPILER="$CL/bin/clang"|-DCMAKE_OBJC_COMPILER=/usr/bin/clang|'
upd_mutant "an updater whose Swift link is not checked" "/grep -q 'libswift' .*updater links/d"
upd_mutant "an updater whose Swift link only warns" 's/self-update circularity)" >\&2; exit 1; }/self-update circularity)" >\&2; }/'
sed '/^  linux-runtime:$/,$ s|^        run: sh scripts/build-runtime-updater.sh$|        run: true|' "$W" > "$T/mutant.yml"
if updater "$T/mutant.yml" "$UPD" > /dev/null; then fail "accepted a linux-runtime that builds no updater with the shared script"; fi

# The required coroutine reproducer runs on both executable host compilers, after their prefixes exist.
coro() {
  awk '/^  on-apple-silicon:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/cjob"
  awk '/tar -xzf .*swift-arm64-smoke/ { unpack = NR } /CORO_FRAME_ORDER_REQUIRED=1 sh tests\/coro-frame-order-test.sh/ { coro = NR }
       END { exit !(unpack && coro > unpack) }' "$T/cjob" ||
    { echo "Apple-silicon acceptance does not run the required coroutine reproducer on the staged compiler"; return 1; }
}
coro "$W" > "$T/why" || fail "$(cat "$T/why")"
sed '/^  on-apple-silicon:$/,/^  build:$/ s/CORO_FRAME_ORDER_REQUIRED=1 sh tests/sh tests/' "$W" > "$T/mutant.yml"
if coro "$T/mutant.yml" > /dev/null; then fail "accepted a coroutine reproducer that may skip on Apple silicon"; fi

# Publishing skips both compiler-cache lookup and every ccache restore/save.
cold() {
  for cjob in darwin-llvm build-cross build; do
    awk -v job="  $cjob:" '$0 == job { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/cj"
    grep -qxF "      MAVERICKS_USE_CCACHE: \${{ needs.version.outputs.publish == 'yes' && '0' || '1' }}" "$T/cj" \
      || { echo "$cjob does not turn ccache off when publishing"; return 1; }
    awk '/- name:/ { guarded = 0 } /if: .*env.MAVERICKS_USE_CCACHE == \0471\047/ { guarded = 1 }
         /uses: actions\/cache\/(restore|save)@/ { n++; if (!guarded) exit 1 }
         END { if (n != 2) exit 1 }' "$T/cj" || { echo "$cjob has an unguarded or missing ccache operation"; return 1; }
  done
  grep -A2 '^      - name: Look the compiler up$' "$1" | grep -qxF "        if: needs.version.outputs.publish != 'yes'" \
    || { echo "publishing looks up a cached bootstrap"; return 1; }
  for cjob in linux-compiler-tools linux-compiler-llvm linux-compiler-swift; do
    awk -v job="  $cjob:" '$0 == job { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$1" > "$T/cj"
    grep -qF "      MAVERICKS_USE_CCACHE: \${{ needs.linux-compiler-probe.outputs.publish == 'yes' && '0' || '1' }}" "$T/cj" \
      || { echo "$cjob enables ccache for publishing"; return 1; }
    awk '/- name:/ { guarded = 0 } /if: .*env.MAVERICKS_USE_CCACHE == \0471\047/ { guarded = 1 }
         /uses: actions\/cache\/(restore|save)@/ && !guarded { exit 1 }' "$T/cj" ||
      { echo "$cjob has an unguarded ccache operation"; return 1; }
  done
  grep -qxF 'if [ "${MAVERICKS_USE_CCACHE:-0}" = 1 ] && command -v ccache >/dev/null 2>&1; then' "$2" ||
    { echo "build-toolchain.sh ignores MAVERICKS_USE_CCACHE"; return 1; }
}
BT="$REPO/build-toolchain.sh"
cold "$W" "$BT" > "$T/why" || fail "$(cat "$T/why")"
sed '/^  darwin-llvm:$/,/^  build-cross:$/ { /if: env.MAVERICKS_USE_CCACHE/d; }' "$W" > "$T/mutant.yml"
if cold "$T/mutant.yml" "$BT" > /dev/null; then fail "accepted a publishing LLVM build that restores ccache"; fi
sed "/^        if: needs.version.outputs.publish != 'yes'$/d" "$W" > "$T/mutant.yml"
if cold "$T/mutant.yml" "$BT" > /dev/null; then fail "accepted a publishing build that looks up the cached bootstrap"; fi

mutant() {
  sed "$2" "$W" > "$T/mutant.yml"
  if check "$T/mutant.yml" > "$T/why"; then fail "accepted $1"; fi
  echo "  refused $1: $(cat "$T/why")"
}
mutant "the Mac running the repo tests again" '/^  on-apple-silicon:$/,/^  [a-z]/ s|^      - uses: actions/download-artifact@v8$|      - run: sh "$SHIPYARD_SCRIPTS/run-repo-tests.sh"\
      - uses: actions/download-artifact@v8|'
mutant "a tests job on macOS" '/^  tests:$/,/^  macos-tests-scope:$/ s/^    runs-on: ubuntu-latest$/    runs-on: macos-26/'
mutant "macos-tests on every push" "/^  macos-tests:\$/,/^  [a-z]/ { /decision == 'run'/d; }"
mutant "a scope that skips publishing runs" '/line="run this run publishes"/d'
mutant "a guest without the list" '/^            SHIPYARD_SCRIPTS="\$PWD\/.guest-shipyard" sh scripts\/macos-tests.sh guest$/d'
mutant "a guest list without shipyard" 's|^            SHIPYARD_SCRIPTS="\$PWD/.guest-shipyard" sh scripts/macos-tests.sh guest$|            sh scripts/macos-tests.sh guest|'
mutant "a guest whose shipyard is never copied in" '/^      - run: cp -R "\$SHIPYARD_SCRIPTS" .guest-shipyard$/d'
mutant "collect that ignores the tests" "s/ \&\& needs.tests.result == 'success'//"
mutant "collect that ignores a failed macOS test" "s/contains(fromJSON('\[\"success\",\"skipped\"\]'), needs.macos-tests.result)/true/"
mutant "a build skipped on a failed need" '/^    if: \${{ !cancelled() }}$/d'
mutant "a guard that only warns" '/a prerequisite for the required Swift build failed/{n;s/exit 1/true/;}'
mutant "a guard after the checkout" '/^      - name: Fail unless both Linux builds can proceed$/,/^          exit 1$/d'
mutant "a build that waits for the macOS job" 's/^    needs: \[version, linux-compiler-probe, darwin-llvm, build-cross\]$/    needs: [version, linux-compiler-probe, darwin-llvm, build-cross, on-apple-silicon]/'
mutant "Apple-silicon acceptance on every run" "s/ \&\& needs.version.outputs.publish == 'yes' }}\$/ }}/"
mutant "a publish that does not wait for Apple-silicon acceptance" 's/^    needs: \[collect, scan, vm-test, vm-test-prebuilt, on-apple-silicon\]$/    needs: [collect, scan, vm-test, vm-test-prebuilt]/'

# The version: derived once, by shipyard's release-version.sh from INGREDIENTS.md's "## Versioning", and checked
# by a version-check job on Linux that every macOS job and publish reach through needs:. No pushed tag starts a
# run, and publish names the product its version is declared for, and the mode it was derived in.
versioning() {
  awk '/^on:$/ { o = 1; next } /^[a-z]/ { o = 0 } o' "$1" > "$T/on"
  if grep -qE '^ +tags(-ignore)?:' "$T/on"; then echo "a pushed tag starts a run"; return 1; fi
  grep -v '^ *#' "$1" > "$T/live"
  if grep -qE '(^|[^-[:alnum:]_])(resolve-|self-upstream-)?version\.sh' "$T/live"; then echo "a version comes from a deriver other than release-version.sh"; return 1; fi
  awk '/^  version:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/vj"
  grep -qF 'mode="$(sh "$SHIPYARD_SCRIPTS/release-mode.sh")"' "$T/vj" \
    && grep -qF 'VER="$(sh "$SHIPYARD_SCRIPTS/release-version.sh" --product swift-runtime --mode "$mode")"' "$T/vj" \
    && grep -qxF '          LOCAL_RELEASE: ${{ inputs.local_release }}' "$T/vj" \
    || { echo "the version job does not derive the version with release-version.sh in release-mode.sh's mode"; return 1; }
  awk '/^  version-check:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/vc"
  [ -s "$T/vc" ] || { echo "release.yml has no version-check job"; return 1; }
  grep -qx '    runs-on: ubuntu-latest' "$T/vc" || { echo "version-check does not run on Linux"; return 1; }
  grep -qx '          fetch-depth: 0' "$T/vc" || { echo "version-check's checkout is shallow"; return 1; }
  grep -qxF '          LOCAL_RELEASE: ${{ inputs.local_release }}' "$T/vc" \
    && grep -qF 'mode="$(sh "$SHIPYARD_SCRIPTS/release-mode.sh")"' "$T/vc" \
    && grep -qF 't="$(sh "$SHIPYARD_SCRIPTS/release-version.sh" --product swift-runtime --mode "$mode")"' "$T/vc" \
    || { echo "version-check does not derive the version with release-version.sh in release-mode.sh's mode"; return 1; }
  grep -qF 'sh "$SHIPYARD_SCRIPTS/check-release-version.sh" --product swift-runtime --version "$t" --sha "$GITHUB_SHA"' "$T/vc" \
    && grep -qF "            --mode \"\$mode\" --publishing \${{ needs.version.outputs.publish }}" "$T/vc" \
    || { echo "version-check does not run check-release-version.sh in the run's mode with --publishing"; return 1; }
  awk '
    /^jobs:$/ { j = 1; next }
    j && /^  [a-z0-9-]+:$/ { n = substr($0, 3); sub(/:$/, "", n); jobs[n] = 1; order[++m] = n; next }
    j && /^    needs: / { l = $0; sub(/^    needs: */, "", l); gsub(/[][,]/, " ", l); need[n] = l; next }
    j && /^    runs-on: / { if ($0 ~ /(macos|xcode)-/) mac[n] = 1 }
    END {
      for (o = 1; o <= m; o++) {
        s = order[o]
        if (!(s in mac) && s != "publish" && s != "collect") continue
        delete seen; todo = need[s]; ok = 0
        while (todo != "" && !ok) {
          k = split(todo, q, " "); todo = ""
          for (i = 1; i <= k; i++) {
            if (q[i] == "version-check") ok = 1
            if (q[i] in seen) continue
            seen[q[i]] = 1; todo = todo " " need[q[i]]
          }
          sub(/^ +/, "", todo)
        }
        if (!ok) { print s " does not reach version-check through needs:"; exit 1 }
      }
      if (!("publish" in jobs)) { print "release.yml has no publish job"; exit 1 }
    }' "$1" || return 1
  awk '/^  publish:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/pj"
  grep -qx '      product: swift-runtime' "$T/pj" || { echo "publish does not name the product swift-runtime"; return 1; }
  grep -qxF '      release-mode: ${{ needs.collect.outputs.mode }}' "$T/pj" \
    && grep -qxF '      mode: ${{ needs.version.outputs.mode }}' "$1" \
    || { echo "publish is not told the mode the version was derived in"; return 1; }
}
versioning "$W" > "$T/why" || fail "release.yml: $(cat "$T/why")"
ver_mutant() { sed "$2" "$W" > "$T/mutant.yml"; cmp -s "$W" "$T/mutant.yml" && fail "the mutant where $1 changed nothing"
  if versioning "$T/mutant.yml" > "$T/why"; then fail "accepted $1"; fi; echo "  refused $1: $(cat "$T/why")"; }
ver_mutant "a pushed tag starts a run" "s/^    branches: \['\*\*'\] .*\$/&\\
    tags: ['*-mavericks.*']/"
ver_mutant "no version-check job" 's/^  version-check:$/  version-gone:/'
ver_mutant "a version-check on macOS" '/^  version-check:$/,/^  build-cross:$/ s/^    runs-on: ubuntu-latest$/    runs-on: macos-26/'
ver_mutant "a shallow version-check" '/^  version-check:$/,/^  build-cross:$/ s/^          fetch-depth: 0$/          fetch-depth: 1/'
ver_mutant "a collect that reaches version-check through no need" '/^  collect:$/,/^  scan:$/ s/^    needs: .*$/    needs: [version]/'
ver_mutant "a publish that needs nothing" '/^  publish:$/,/^  vm-test:$/ { /^    needs: /d; }'
ver_mutant "a macOS job that needs nothing" 's/^  scan:$/  stray:\
    runs-on: macos-26\
    steps:\
      - run: true\
&/'
ver_mutant "a publish with no product" '/^      product: swift-runtime$/d'
ver_mutant "a publish of another product" 's/^      product: swift-runtime$/      product: swift-toolchain/'
ver_mutant "a publish not told the mode" '/^      release-mode: \${{ needs.collect.outputs.mode }}$/d'
ver_mutant "a check of the version in the default mode" 's/^            --mode "\$mode" --publishing /            --publishing /'
ver_mutant "a check that ignores whether the run publishes" "s/ --publishing \${{ needs.version.outputs.publish }}\$/ --publishing no/"
ver_mutant "a dispatch that is never local" '/^  version:$/,/^  version-check:$/ { /^          LOCAL_RELEASE: /d; }'
ver_mutant "a version from version.sh" 's|VER="$(sh "$SHIPYARD_SCRIPTS/release-version.sh" --product swift-runtime --mode "$mode")"|VER="$(sh "$SHIPYARD_SCRIPTS/version.sh" "$mode" \| sed -n "s/^FULL=//p")"|'
# The runtime and its test support must reach collect and the installed guest alongside two
# digested toolchains. Both guest gates and the Apple-silicon result must gate publishing.
linux() {
  awk '/^  linux-runtime:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/lj"
  grep -qxF '          VERSION_IN: ${{ needs.version.outputs.version }}' "$T/lj" ||
    { echo "linux-runtime does not build the run's version"; return 1; }
  for name in swift-linux swift-runtime-release swift-linux-darwin-inputs; do
    grep -qx "          name: $name" "$T/lj" || { echo "linux-runtime does not upload $name"; return 1; }
  done
  awk '/^  vm-test-prebuilt:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/vp"
  grep -qx '    needs: \[version, linux-runtime\]' "$T/vp" &&
    grep -qx '          prebuilt_artifact: swift-linux' "$T/vp" &&
    grep -qF "needs.linux-runtime.result == 'success'" "$T/vp" ||
    { echo "vm-test-prebuilt does not gate the same-run Linux runtime on a compiler-cache hit"; return 1; }
  awk '/^  vm-test:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/vi"
  grep -qx '          bundle_mode: compile' "$T/vi" && grep -q 'SWIFTC=/usr/local/mavergreen/bin/swiftc' "$T/vi" &&
    grep -q 'prev/swift-runtime-' "$T/vi" && grep -q 'tests/toolchain-smoke-test.sh' "$T/vi" ||
    { echo "the installed Mavericks upgrade gate was weakened"; return 1; }
  awk '/^  collect:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/cj"
  grep -q '^    needs: .*on-apple-silicon' "$T/cj" &&
    grep -q 'toolchain_digests_agree "$NATIVE_DIGEST" "$CROSS_DIGEST"' "$T/cj" &&
    grep -q 'check-artifact-conformance.sh' "$T/cj" && grep -q 'assert_appcast_upgradeable.sh' "$T/cj" ||
    { echo "collect lost native execution, package equivalence, or release conformance"; return 1; }
  awk '/^  publish:$/ { j = 1; next } /^  [a-z-]+:$/ { j = 0 } j' "$1" > "$T/pj"
  grep -qx '    needs: \[collect, scan, vm-test, vm-test-prebuilt, on-apple-silicon\]' "$T/pj" &&
    grep -qF "needs.vm-test.result == 'success' && needs.vm-test-prebuilt.result == 'success'" "$T/pj" ||
    { echo "publish can pass without the installed and prebuilt guest gates"; return 1; }
}
linux "$W" > "$T/why" || fail "release.yml: $(cat "$T/why")"
lin_mutant() {
  sed "$2" "$W" > "$T/mutant.yml"
  cmp -s "$W" "$T/mutant.yml" && fail "the mutant where $1 changed nothing"
  if linux "$T/mutant.yml" > "$T/why"; then fail "accepted $1"; fi
}
lin_mutant "a release without the Linux prebuilt guest gate" 's/\[collect, scan, vm-test, vm-test-prebuilt, on-apple-silicon\]/[collect, scan, vm-test, on-apple-silicon]/'
lin_mutant "an install gate that accepts a prebuilt bundle" 's/bundle_mode: compile/bundle_mode: prebuilt/'
lin_mutant "collect with no byte comparison" '/toolchain_digests_agree/d'
lin_mutant "collect with no Sparkle upgrade test" '/assert_appcast_upgradeable.sh/d'

# macOS runners: every job on one declares why, and when it leaves.
macos() {
  for wf in "$REPO"/.github/workflows/*.yml; do
    [ "${wf##*/}" = release.yml ] && wf="$1"
    awk -v w="$(basename "$wf")" '/^jobs:$/ { j = 1; next } j && /^  [A-Za-z][A-Za-z0-9_-]*:$/ { id = $1; sub(/:$/, "", id) }
      j && id && /^    runs-on:.*macos-/ { print (w == "" ? "release.yml" : w) ":" id }' "$wf"
  done | sed 's|^[^:]*/||' > "$T/macjobs"
  [ -s "$T/macjobs" ] || { echo "no macOS job found at all (the parser is broken)"; return 1; }
  sed -n '/^## Conformance deviations/,/^## /p' "$2" > "$T/devs"
  while IFS= read -r k; do
    case "$k" in mutant.yml:*) k="release.yml:${k#mutant.yml:}" ;; esac
    grep -q "^- macos-runner:$k: .*exit" "$T/devs" || { echo "$k runs on macOS with no '- macos-runner:$k: <reason, exit>' in INGREDIENTS.md"; return 1; }
  done < "$T/macjobs"
  for j in linux-compiler-probe linux-compiler-tools linux-compiler-llvm linux-compiler-swift linux-runtime darwin-llvm build-cross build vm-test-prebuilt collect; do
    if grep -qx "release.yml:$j" "$T/macjobs"; then echo "release.yml's $j runs on macOS"; return 1; fi
  done
}
ING="$REPO/INGREDIENTS.md"
macos "$W" "$ING" > "$T/why" || fail "$(cat "$T/why")"
for j in on-apple-silicon macos-tests; do grep -qx "release.yml:$j" "$T/macjobs" || fail "the macOS parser missed release.yml:$j"; done
# Both version derivation and collection run on Linux.
for j in version collect; do
  awk -v j="$j" '$0 == "  " j ":" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$W" \
    | grep -qx '    runs-on: ubuntu-latest' || fail "release.yml's $j job does not run on Linux"
done
for j in on-apple-silicon macos-tests; do
  sed "/^- macos-runner:release.yml:$j: /d" "$ING" > "$T/ing"
  if macos "$W" "$T/ing" > "$T/why"; then fail "accepted release.yml:$j on macOS undeclared"; fi
  echo "  refused $j undeclared: $(cat "$T/why")"
done
sed 's/^  scan:$/  extra:\
    runs-on: macos-26\
    steps: [{ run: true }]\
  scan:/' "$W" > "$T/mutant.yml"
if macos "$T/mutant.yml" "$ING" > "$T/why"; then fail "accepted a new macOS job undeclared"; fi
echo "  refused a new macOS job: $(cat "$T/why")"

# job <workflow> <id> -- the job's lines, without its id line
job() { awk -v j="  $2:" '/^jobs:$/ { in_ = 1; next } in_ && $0 == j { on = 1; next } in_ && /^  [A-Za-z][A-Za-z0-9_-]*:/ { on = 0 } on' "$1"; }
# step <job file> <name prefix> -- the step whose name starts so, from its "- " line to the next step's
step() { awk -v p="      - name: $2" 'index($0, p) == 1 { on = 1; print; next } on && /^      - / { exit } on' "$1"; }
# jobs <workflow> -- its job ids
jobs_of() { awk '/^jobs:$/ { in_ = 1; next } in_ && /^  [A-Za-z][A-Za-z0-9_-]*:$/ { sub(/^  /, ""); sub(/:$/, ""); print }' "$1"; }

# The compiler build: one named list, one key, three jobs on a miss, none on a hit.
check_lb() {
  for j in linux-compiler-probe linux-compiler-tools linux-compiler-llvm linux-compiler-swift linux-runtime; do
    # spec: build-toolchain.sh "the seed's lld is built for Ubuntu 24.04" -- a newer pinned image works (step 1's
    #       lld stands in for the seed's), so the image is any pinned ubuntu, never ubuntu-latest
    job "$1" "$j" | grep -qE '^    runs-on: ubuntu-[0-9]+\.[0-9]+$' || { echo "release.yml's $j does not run on a pinned ubuntu image"; return 1; }
  done
  # The Linux jobs only read the repo: release.yml's own contents: write is never theirs, and no checkout leaves
  # the token behind for a later step.
  for j in linux-compiler-probe linux-compiler-tools linux-compiler-llvm linux-compiler-swift linux-runtime; do
    job "$1" "$j" > "$T/perm"
    awk '/^    permissions:/ { p = 1; sub(/^    permissions: */, ""); if ($0 != "") print; next } p && /^      / { sub(/^ +/, ""); print; next } p { exit }' "$T/perm" > "$T/perms"
    sed -i.bak 's/ *#.*$//' "$T/perms"
    # spec: fc59fc0 "one ccache per leg, saved only by main" -- actions: write, only beside the gh cache delete
    #       that needs it, lets main replace its ccache; nothing else widens a Linux job's token
    case "$(cat "$T/perms")" in
      '{ contents: read }'|'contents: read') ;;
      '{ contents: read, actions: write }')
        grep -q 'gh cache delete' "$T/perm" \
          || { echo "release.yml's $j is given actions: write but deletes no cache"; return 1; } ;;
      *) echo "release.yml's $j is not given contents: read alone (it would inherit the workflow's contents: write)"; return 1 ;;
    esac
    awk '/uses: actions\/checkout@/ { c = 1; n++ } c && /persist-credentials: false/ { ok++; c = 0 } /^      - / && !/actions\/checkout@/ { c = 0 } END { exit !(n && n == ok) }' "$T/perm" \
      || { echo "release.yml's $j checks out with persist-credentials left on"; return 1; }
  done
  [ "$(grep -c '^  COMPILER_BUILD: ' "$1")" -eq 1 ] || { echo "release.yml does not name COMPILER_BUILD once, at the top"; return 1; }
  cb="$(sed -n 's/^  COMPILER_BUILD: *//p' "$1" | tr ' ' '\n' | grep . | LC_ALL=C sort)"
  for j in linux-compiler-probe linux-compiler-tools linux-compiler-llvm linux-compiler-swift linux-runtime; do
    jobs_of "$1" | grep -qx "$j" || { echo "release.yml has no job $j"; return 1; }
  done
  # What the compiler jobs run is COMPILER_BUILD, exactly.
  for j in linux-compiler-tools linux-compiler-llvm linux-compiler-swift; do job "$1" "$j"; done \
    | sed -n 's|^ *\(run: \)\{0,1\}\./\([A-Za-z0-9_/-]*\.sh\)\( .*\)\{0,1\}$|\2|p' | LC_ALL=C sort -u > "$T/ran"
  [ "$(cat "$T/ran")" = "$cb" ] || { echo "the compiler jobs run [$(tr '\n' ' ' < "$T/ran")], not COMPILER_BUILD [$(printf '%s' "$cb" | tr '\n' ' ')]"; return 1; }
  job "$1" linux-compiler-tools > "$T/j1"; job "$1" linux-compiler-llvm > "$T/j2"; job "$1" linux-compiler-swift > "$T/j3"; job "$1" linux-runtime > "$T/jr"; job "$1" linux-compiler-probe > "$T/jp"
  grep -qx '        run: ./build-toolchain.sh --host linux --stop-after llvm' "$T/j2" || { echo "linux-compiler-llvm does not stop build-toolchain.sh after LLVM"; return 1; }
  grep -qx '        run: ./build-toolchain.sh --host linux' "$T/j3" || { echo "linux-compiler-swift does not finish build-toolchain.sh"; return 1; }
  for j in j1 j2 j3; do
    grep -qx "    if: needs.linux-compiler-probe.outputs.hit != 'true'" "$T/$j" || { echo "a compiler job ($j) runs on a cache hit"; return 1; }
    t="$(sed -n 's/^    timeout-minutes: \([0-9]*\).*/\1/p' "$T/$j")"
    [ -n "$t" ] && [ "$t" -le 355 ] || { echo "a compiler job ($j) has no timeout within GitHub's 360 minutes"; return 1; }
    grep -q 'sudo apt-get install -y .*uuid-dev' "$T/$j" && grep -q 'sudo apt-get install -y .*pkg-config' "$T/$j" \
      || { echo "a compiler job ($j) does not install uuid-dev and pkg-config"; return 1; }
  done
  grep -qx '    needs: \[linux-compiler-probe\]' "$T/j1" && grep -qx '    needs: \[linux-compiler-probe, linux-compiler-tools\]' "$T/j2" \
    && grep -qx '    needs: \[linux-compiler-probe, linux-compiler-llvm\]' "$T/j3" && grep -qx '    needs: \[version, linux-compiler-probe, linux-compiler-swift\]' "$T/jr" \
    || { echo "the jobs do not run probe, tools, llvm, swift, runtime in that order"; return 1; }
  grep -qxF "    if: \${{ !cancelled() && needs.version.result == 'success' && needs.linux-compiler-probe.result == 'success' && (needs.linux-compiler-probe.outputs.hit == 'true' || needs.linux-compiler-swift.result == 'success') }}" "$T/jr" \
    || { echo "the runtime job does not run on a hit, or after a built compiler alone"; return 1; }
  # The handoffs: same-run artifacts, tools to llvm and swift, llvm to swift.
  grep -q 'name: linux-compiler-tools' "$T/j1" && grep -q 'name: linux-compiler-tools' "$T/j2" && grep -q 'name: linux-compiler-tools' "$T/j3" \
    && grep -q 'name: linux-compiler-llvm' "$T/j2" && grep -q 'name: linux-compiler-llvm' "$T/j3" \
    || { echo "the compiler jobs do not hand their work on as artifacts"; return 1; }
  # The key: the inputs script over COMPILER_BUILD. The probe's hash is the run's; every later job hashes again from
  # its own shipyard, after installing it, and a compiler job stops on a difference.
  grep -qxF '      hash: ${{ steps.inputs.outputs.hash }}' "$T/jp" || { echo "linux-compiler-probe does not output its hash"; return 1; }
  for j in jp j1 j2 j3 jr; do
    grep -qF 'h="$(sh scripts/compiler-cache-inputs.sh --hash $COMPILER_BUILD)"' "$T/$j" \
      || { echo "a job ($j) does not hash COMPILER_BUILD's inputs itself"; return 1; }
    awk '/uses: (Mavergreen\/shipyard|\.\/\.shipyard)\/\.github\/actions\/install(@|$)/ { i = NR } /--hash \$COMPILER_BUILD/ && !h { h = NR } END { exit !(i && i < h) }' "$T/$j" \
      || { echo "a job ($j) hashes before it installs shipyard"; return 1; }
  done
  for j in j1 j2 j3 jr; do
    grep -qxF '          PROBE_HASH: ${{ needs.linux-compiler-probe.outputs.hash }}' "$T/$j" && grep -q '\[ "\$h" = "\$PROBE_HASH" \] ||' "$T/$j" \
      && grep '\[ "\$h" = "\$PROBE_HASH" \] ||' "$T/$j" | grep -q '::error::.*\$h.*\$PROBE_HASH' \
      || { echo "a job ($j) does not compare its hash with linux-compiler-probe's, naming both in an ::error::"; return 1; }
  done
  for j in j1 j2 j3; do
    grep '\[ "\$h" = "\$PROBE_HASH" \] ||' "$T/$j" | grep -q 'exit 1; }$' || { echo "a compiler job ($j) goes on with a hash linux-compiler-probe did not look up"; return 1; }
  done
  awk '/\[ "\$h" = "\$PROBE_HASH" \] \|\|/ { e = NR } /fail-on-cache-miss: true/ { r = NR } END { exit !(e && e < r) }' "$T/jr" \
    || { echo "the runtime job does not compare the hashes before its restore"; return 1; }
  grep -qxF '          key: swift-linux-compiler-${{ runner.os }}-x86_64-${{ steps.inputs.outputs.hash }}' "$T/jp" \
    && grep -qxF '          key: swift-linux-compiler-${{ runner.os }}-x86_64-${{ steps.inputs.outputs.hash }}' "$T/jr" \
    || { echo "the probe and the restore do not key the compiler as swift-linux-compiler-<os>-x86_64-<their inputs hash>"; return 1; }
  grep -qxF '          key: swift-linux-compiler-${{ runner.os }}-x86_64-${{ needs.linux-compiler-probe.outputs.hash }}' "$T/j3" \
    || { echo "linux-compiler-swift does not save under the probe's hash"; return 1; }
  for j in jp j3 jr; do
    grep -qxF '          path: ${{ runner.temp }}/swift-linux-compiler.tar.zst' "$T/$j" ||
      { echo "a job ($j) does not use the shared compiler archive path"; return 1; }
  done
  # linux-compiler-swift says whether LLVM's ninja has anything left to do, before build-toolchain.sh.
  awk '/ninja -C "\$SWIFT_BUILD\/work\/llvm-linux" -n / { n = NR } /^        run: \.\/build-toolchain\.sh --host linux$/ { b = NR } END { exit !(n && n < b) }' "$T/j3" \
    || { echo "linux-compiler-swift does not log LLVM's ninja -n before it builds"; return 1; }
  grep -q 'uses: actions/cache/restore@' "$T/jp" && grep -qx '          lookup-only: true' "$T/jp" || { echo "the probe is not a lookup-only restore"; return 1; }
  grep -q 'uses: actions/cache/save@' "$T/j3" || { echo "linux-compiler-swift does not save the compiler"; return 1; }
  grep -q 'uses: actions/cache/restore@' "$T/jr" && grep -qx '          fail-on-cache-miss: true' "$T/jr" || { echo "the runtime job does not fail on a missing compiler"; return 1; }
  if grep -n 'hashFiles\|github\.action_ref\|SHIPYARD_VERSION\|ImageOS\|ImageVersion' "$T/jp" "$T/j3" "$T/jr" | grep -i key; then echo "a key hashes the runner image or shipyard's version"; return 1; fi
  # One shipyard per run: the probe alone resolves install@v1 and outputs the version it got; every later Linux
  # job checks shipyard out at that version's tag and installs from that checkout, and says so in
  # SHIPYARD_VERSION, so a shipyard published mid-run never reaches a later stage.
  grep -qx '        uses: Mavergreen/shipyard/.github/actions/install@v1' "$T/jp" || { echo "the probe does not resolve shipyard through install@v1"; return 1; }
  grep -qxF '      shipyard: ${{ steps.shipyard.outputs.version }}' "$T/jp" && grep -q 'echo "version=\$SHIPYARD_VERSION" >> "\$GITHUB_OUTPUT"' "$T/jp" \
    || { echo "the probe does not output the shipyard version install@v1 gave it"; return 1; }
  grep -q '\[ -n "\${SHIPYARD_VERSION:-}" \] || {.*::error::.*exit 1; }' "$T/jp" || { echo "the probe goes on without knowing its shipyard version"; return 1; }
  for j in j1 j2 j3 jr; do
    if grep -q 'Mavergreen/shipyard/.github/actions/install@' "$T/$j"; then echo "a stage after the probe ($j) resolves install@ itself"; return 1; fi
    grep -qxF '          ref: v${{ needs.linux-compiler-probe.outputs.shipyard }}' "$T/$j" && grep -qx '          repository: Mavergreen/shipyard' "$T/$j" \
      && grep -qx '          path: .shipyard' "$T/$j" || { echo "a stage after the probe ($j) does not check shipyard out at the probe's version"; return 1; }
    awk '/repository: Mavergreen\/shipyard/ { c = NR } /^        uses: \.\/\.shipyard\/\.github\/actions\/install$/ { u = NR } END { exit !(c && c < u) }' "$T/$j" \
      || { echo "a stage after the probe ($j) does not install from that checkout"; return 1; }
    grep -qxF '          PINNED: ${{ needs.linux-compiler-probe.outputs.shipyard }}' "$T/$j" && grep -q 'echo "SHIPYARD_VERSION=\$PINNED" >> "\$GITHUB_ENV"' "$T/$j" \
      || { echo "a stage after the probe ($j) does not set SHIPYARD_VERSION to the probe's"; return 1; }
    grep -q '^    needs: \[.*linux-compiler-probe.*\]$' "$T/$j" || { echo "a stage after the probe ($j) does not need it"; return 1; }
  done
  # clang22 at the pinned release, through the install action.
  for j in j1 jr; do
    grep -qF 'clang22="$(cat components/clang22/version)"' "$T/$j" && grep -qxF '          products: clang22@${{ steps.pins.outputs.clang22 }}' "$T/$j" \
      || { echo "a job ($j) does not install clang22 at components/clang22/version through install@v1"; return 1; }
  done
  # The runtime: build.sh on the cached compiler, the required reproducer after it, the pkg, the bundle when asked.
  awk '/fail-on-cache-miss: true/ { r = NR } /^          SWIFT_HOST_TOOLCHAIN_VERSION="\$\(cat VERSION\)" \.\/build\.sh$/ { b = NR }
       /^          CORO_FRAME_ORDER_REQUIRED=1 sh tests\/coro-frame-order-test\.sh$/ { c = NR }
       /REQUIRE_UPDATER=1 \.\/package\.sh/ { p = NR } /\.\/make-selftest\.sh/ { m = NR }
       END { exit !(r && r < b && b < c && c < p && p < m) }' "$T/jr" \
    || { echo "the runtime job does not restore the compiler, run build.sh, the required coroutine reproducer, package.sh and make-selftest.sh, in that order"; return 1; }
  grep -q 'echo "SWIFT_HOST_TOOLCHAIN=\$SWIFT_BUILD/work/toolchain-linux"' "$T/jr" || { echo "the runtime job does not build with the cached compiler"; return 1; }
  if step "$T/jr" 'Build the self-test bundle' | grep -q '^        if:'; then echo "the bundle vm-test-prebuilt gates is not always built"; return 1; fi
  grep -q 'name: swift-linux$' "$T/jr" && grep -qF '${{ env.SWIFT_BUILD }}/dist/swift-runtime-selftest.tar.gz' "$T/jr" \
    && grep -qF '${{ env.SWIFT_BUILD }}/dist/swift-runtime-*.pkg' "$T/jr" || { echo "the runtime job does not upload its pkg and bundle as swift-linux"; return 1; }
  grep -qxF '          VERSION_IN: ${{ needs.version.outputs.version }}' "$T/jr" && grep -qx '    needs: \[version, linux-compiler-probe, linux-compiler-swift\]' "$T/jr" \
    || { echo "the Linux runtime does not carry the run's version"; return 1; }
}
LB="$W"; VM="$REPO/.github/actions/vm-test/action.yml"
check_lb "$LB" > "$T/why" || fail "release.yml: $(cat "$T/why")"
lb_mutant() { sed "$2" "$LB" > "$T/m.yml"; if check_lb "$T/m.yml" > "$T/why"; then fail "the Linux-build check passed a release.yml where $1"; fi; }
# lb_first <why> <line> <replacement lines...> -- the first line from the Linux jobs on that is exactly <line>, replaced
lb_first() {
  why="$1"; line="$2"; shift 2
  R="$(printf '%s\n' "$@")" awk -v l="$line" '/^  linux-compiler-probe:$/ { on = 1 } on && !d && $0 == l { print ENVIRON["R"]; d = 1; next } { print }' "$LB" > "$T/m.yml"
  cmp -s "$LB" "$T/m.yml" && fail "the mutant where $why changed nothing"
  if check_lb "$T/m.yml" > "$T/why"; then fail "the Linux-build check passed a release.yml where $why"; fi
}
lb_first "a job runs on macOS" '    runs-on: ubuntu-26.04' '    runs-on: macos-26'
lb_first "a compiler job runs a script COMPILER_BUILD does not name" '        run: ./build-builtins.sh' '        run: ./build-builtins.sh' '      - name: x' '        run: ./mirror-toolchain.sh'
lb_mutant "COMPILER_BUILD omits a script the jobs run" 's/^  COMPILER_BUILD:.*$/  COMPILER_BUILD: build-llvm.sh build-toolchain.sh scripts\/linux-compiler-handoff.sh/'
lb_mutant "linux-compiler-llvm builds the whole compiler" 's/--host linux --stop-after llvm$/--host linux/'
lb_first "a compiler job runs on a hit" "    if: needs.linux-compiler-probe.outputs.hit != 'true'" '    if: true'
lb_mutant "the key forgets the inputs" 's/-x86_64-\${{ steps.inputs.outputs.hash }}$/-x86_64-v1/'
lb_mutant "the key hashes the runner image" 's/-x86_64-\${{ steps.inputs.outputs.hash }}$/-x86_64-${{ steps.inputs.outputs.hash }}-${{ env.ImageVersion }}/'
lb_first "a job takes the hash from another job's shipyard" '          h="$(sh scripts/compiler-cache-inputs.sh --hash $COMPILER_BUILD)"' '          h="${{ needs.linux-compiler-probe.outputs.hash }}"'
lb_mutant "the probe does not output its hash" '/^      hash: \${{ steps.inputs.outputs.hash }}$/d'
lb_mutant "linux-compiler-swift saves under its own hash" 's/^          key: swift-linux-compiler-\${{ runner.os }}-x86_64-\${{ needs.linux-compiler-probe.outputs.hash }}$/          key: swift-linux-compiler-${{ runner.os }}-x86_64-${{ steps.inputs.outputs.hash }}/'
lb_mutant "a compiler job only warns of a hash that moved" '/^  linux-compiler-llvm:$/,/^  linux-compiler-swift:$/ s/; exit 1; }$/; }/'
lb_mutant "no job compares the hashes" '/\[ "\$h" = "\$PROBE_HASH" \] ||/d'
lb_mutant "the runtime job says nothing of a hash that moved" '/^  linux-runtime:$/,/^  [a-z-]*:$/ { /\[ "\$h" = "\$PROBE_HASH" \] ||/d; }'
lb_mutant "linux-compiler-swift does not log LLVM's ninja -n" '/ninja -C "\$SWIFT_BUILD\/work\/llvm-linux" -n /d'

lb_mutant "the save names other paths" '/^  linux-compiler-swift:$/,/^  linux-runtime:$/ s|/swift-linux-compiler.tar.zst$|/compiler.tar.zst|'
lb_mutant "the runtime job builds on a miss with no compiler" '/^          fail-on-cache-miss: true$/d'
lb_mutant "the probe restores the whole compiler" '/^          lookup-only: true$/d'
lb_mutant "uuid-dev is not installed" 's/ uuid-dev//'
lb_mutant "clang22 is not the pinned one" 's/^          products: clang22@\${{ steps.pins.outputs.clang22 }}$/          products: clang22/'
lb_mutant "the reproducer may skip" 's/^          CORO_FRAME_ORDER_REQUIRED=1 sh tests/          sh tests/'
lb_mutant "build.sh runs on another compiler" 's|echo "SWIFT_HOST_TOOLCHAIN=$SWIFT_BUILD/work/toolchain-linux"|echo "SWIFT_HOST_TOOLCHAIN=/opt/swift"|'
lb_mutant "the bundle is built only when asked" 's|^      - name: Build the self-test bundle with the Linux-hosted compiler$|&\
        if: inputs.selftest|'
lb_first "a compiler job may outrun GitHub's limit" '    timeout-minutes: 355' '    timeout-minutes: 400'
lb_mutant "the probe outputs no shipyard version" '/^      shipyard: \${{ steps.shipyard.outputs.version }}$/d'
lb_mutant "the probe goes on with no shipyard version" 's/\[ -n "\${SHIPYARD_VERSION:-}" \] || {/true || {/'
lb_mutant "a later stage resolves @v1 itself" '/^  linux-compiler-llvm:$/,/^  linux-compiler-swift:$/ s|^        uses: ./.shipyard/.github/actions/install$|        uses: Mavergreen/shipyard/.github/actions/install@v1|'
lb_mutant "a later stage checks out shipyard's moving tag" '/^  linux-compiler-swift:$/,/^  linux-runtime:$/ s|^          ref: v\${{ needs.linux-compiler-probe.outputs.shipyard }}$|          ref: v1|'
lb_mutant "linux-runtime does not say which shipyard it has" '/^  linux-runtime:$/,/^  vm-test-prebuilt:$/ { /echo "SHIPYARD_VERSION=\$PINNED" >> "\$GITHUB_ENV"/d; }'
lb_first "a Linux job may write the repo" '    permissions: { contents: read }' '    permissions: { contents: write }'
lb_mutant "a Linux job widens its token with no cache to delete" '/^  linux-compiler-tools:$/,/^  linux-compiler-llvm:$/ s/^    permissions: { contents: read }$/    permissions: { contents: read, actions: write }/'
lb_mutant "a Linux job inherits the workflow's permissions" '/^  linux-compiler-llvm:$/,/^  linux-compiler-swift:$/ { /^    permissions: /d; }'
lb_mutant "a Linux checkout keeps the token" '/^  linux-runtime:$/,/^  vm-test-prebuilt:$/ s/persist-credentials: false/persist-credentials: true/'
lb_mutant "a Linux checkout says nothing of the token" '/^  linux-compiler-tools:$/,/^  linux-compiler-llvm:$/ s/^        with: { persist-credentials: false }$//'
lb_mutant "the runtime job runs whatever the compiler did" "s/ || needs.linux-compiler-swift.result == 'success'//"

# Same-run bundle: a download from another run must be checked for this commit and release.yml first.
crossrun() {
  awk -v d="$T" '/^      - / { n++ } n { print > (d "/cs." n) }' "$1"
  prev=""
  for f in $(ls "$T"/cs.* 2>/dev/null | sort -t. -k2 -n); do
    if grep -q 'uses: actions/download-artifact@' "$f" && grep -q '^ *run-id:' "$f"; then
      { [ -n "$prev" ] && grep -q 'gh api "repos/$GITHUB_REPOSITORY/actions/runs/' "$prev" \
        && grep -q '\.head_sha' "$prev" && grep -q '\.path' "$prev" && grep -q '\$GITHUB_SHA ' "$prev" && grep -q '\.github/workflows/release\.yml' "$prev"; } \
        || { echo "a download from another run is not checked for this commit and release.yml first"; rm -f "$T"/cs.*; return 1; }
    fi
    prev="$f"
  done
  rm -f "$T"/cs.*
}
# The action's steps, at a job's indentation.
awk '/^  steps:$/ { s = 1; next } s' "$VM" | sed 's/^/  /' > "$T/vmjob"
crossrun "$T/vmjob" > "$T/why" || fail "the vm-test action: $(cat "$T/why")"
grep -q 'name: ${{ inputs.prebuilt_artifact }}' "$T/vmjob" || fail "the vm-test action does not download the prebuilt artifact by name"
awk '{ print } $0 == "          name: ${{ inputs.prebuilt_artifact }}" {
       print "          run-id: ${{ inputs.run_id }}"; print "          github-token: ${{ github.token }}" }' "$T/vmjob" > "$T/xrun"
grep -q '^ *run-id:' "$T/xrun" || fail "the test could not make a cross-run download"
if crossrun "$T/xrun" > /dev/null; then fail "the check passed a cross-run download nobody checked"; fi
awk '/^      - name: Fetch the prebuilt/ && !d { print "      - name: Check the run the bundle comes from"
       print "        run: |"
       print "          r=\"$(gh api \"repos/$GITHUB_REPOSITORY/actions/runs/$RUN\" --jq '"'"'.head_sha + \" \" + .path'"'"')\""
       print "          [ \"$r\" = \"$GITHUB_SHA .github/workflows/release.yml\" ] || exit 1"; d = 1 } { print }' "$T/xrun" > "$T/xrun-ok"
grep -q 'Check the run the bundle comes from' "$T/xrun-ok" || fail "the test could not add the run check"
crossrun "$T/xrun-ok" > "$T/why" || fail "the check refused a cross-run download checked for its commit and workflow: $(cat "$T/why")"

echo "PASS"
