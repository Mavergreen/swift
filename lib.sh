#!/bin/sh
# platform: host-agnostic -- the swift.org installer's check and expansion, guarded below, run pkgutil and
#           ditto on a Mac alone (build.sh refuses that branch on Linux); every other helper runs on a Mac and on Linux
# lib.sh — the build root and the swift.org installer check, shared by every build script (sourced
# after pins.env, which supplies TOOLCHAIN_SIGNER), and the helpers build.sh builds the runtime with on
# either host (the dirs it hands the compilers, the prefix maps, the preflight's Mach-O readers). One
# copy, so no two scripts disagree about where the build lives or what a trusted installer is.

# platform: a family checkout may live on NFS, where a build cost 11.16s wall / 25% CPU against
#           2.96s / 88% on local disk with identical user time -- the whole difference is I/O wait.
: "${MAVERICKS_BUILD_ROOT:=${TMPDIR:-/tmp}/mm-build}"
# A relative root is made absolute here, once, before any script cds: build.sh cds into the root and
# then named paths under it relative to the new cwd ("run ./build-llvm.sh" after it had run). A root
# holding whitespace is refused: the compile and link flags that name it are split on whitespace by
# CMake, and the build failed in CMake's compiler probe after build-llvm.sh's 28 minutes.
case "$MAVERICKS_BUILD_ROOT" in /*) ;; *) MAVERICKS_BUILD_ROOT="$(pwd)/$MAVERICKS_BUILD_ROOT" ;; esac
[ "$(printf '%s' "$MAVERICKS_BUILD_ROOT" | tr -d ' \t\n')" = "$MAVERICKS_BUILD_ROOT" ] || {
  echo "lib.sh: MAVERICKS_BUILD_ROOT '$MAVERICKS_BUILD_ROOT' holds whitespace, which the build's flags cannot carry -- choose a root without" >&2
  return 1 2>/dev/null || exit 1; }
# work/ (sources and build trees), out/llvm (LLVM build support), cache/ (the swift.org pkg),
# payload/<pkg> (each pkg's install root -- pkgbuild ships everything in it, so no build tree may live
# there), build/updater, dist/ (release assets).
SWIFT_BUILD="$MAVERICKS_BUILD_ROOT/swift"

# verify_toolchain_signature <pkg> -- fail closed unless the installer is signed by the pinned
# identity. Replaces a per-version SHA256 pin: the identity holds across releases, so a Swift bump
# needs no human to paste a hash. Records the observed digest for provenance.
verify_toolchain_signature() {
  _pkg="$1"
  # platform: guarded macOS-only call -- only mirror-toolchain.sh and build.sh's swift.org branch call it, both macOS-only
  pkgutil --check-signature "$_pkg" > "$_pkg.sigcheck" 2>&1 || {
    echo "FAIL: $_pkg is not a validly signed installer" >&2; cat "$_pkg.sigcheck" >&2; return 1; }
  grep -Fq "$TOOLCHAIN_SIGNER" "$_pkg.sigcheck" || {
    echo "FAIL: signed, but not by the pinned identity" >&2
    echo "  expected: $TOOLCHAIN_SIGNER" >&2
    sed -n "s/^ *1\\. */  found:    /p" "$_pkg.sigcheck" >&2
    return 1; }
  echo "OK: signed by $TOOLCHAIN_SIGNER"
  echo "    sha256 (recorded, not pinned): $(shasum -a 256 "$_pkg" | awk '{print $1}')"
  rm -f "$_pkg.sigcheck"
}

# expand_toolchain <pkg> <dir> -- <dir> holds exactly <pkg>'s payload. Expanded again when <dir> came
# from another installer (a Swift bump in a reused build root) or has lost any file: macOS's $TMPDIR
# cleaner deletes files under the build root, and a half-deleted toolchain fails far from the cause
# ("missing required module 'SwiftShims'").
expand_toolchain() {
  _rec="$2.expanded"
  if [ -f "$_rec" ] && [ "$(sed -n 1p "$_rec")" = "$(basename "$1")" ] \
     && sed 1d "$_rec" | ( cd "$2" 2>/dev/null || exit 1
          while IFS= read -r _f; do [ -e "$_f" ] || [ -L "$_f" ] || exit 1; done ); then
    return 0
  fi
  rm -rf "$2" "$2.x" "$_rec"
  # platform: guarded macOS-only call -- only build.sh's swift.org branch calls it, after verify_toolchain_signature
  pkgutil --expand "$1" "$2.x" || return 1
  _payload="$(find "$2.x" -name Payload | head -1)"
  [ -n "$_payload" ] || { echo "expand_toolchain: $1 has no payload" >&2; return 1; }
  mkdir -p "$2" && ditto -x -z "$_payload" "$2" || return 1
  # platform: a pkg built on a macOS 27 host lists AppleDouble ._* members for files carrying
  #           com.apple.provenance; ditto folds them into xattrs, so no such file exists to check for.
  { basename "$1"; lsbom -s "$(dirname "$_payload")/Bom" | grep -v '/\._'; } > "$_rec.tmp" || return 1
  rm -rf "$2.x"
  mv "$_rec.tmp" "$_rec"
}

# Where each pinned source lives; pins.env pins its release, its commit and the SHA-256 of GitHub's
# tarball of that commit. LLVM's is also what its version stamp names (`clang --version`).
LLVM_REPO_URL=https://github.com/swiftlang/llvm-project.git
SWIFT_REPO_URL=https://github.com/swiftlang/swift.git
CMARK_REPO_URL=https://github.com/swiftlang/swift-cmark.git

# check_release_pin <what> <release> <tag> <sha> <repo-url> -- fail unless <release> is SWIFT_VERSION
# and <sha> is the commit <repo-url>'s <tag> names. Source code cut for another Swift release builds
# fine and is wrong, which no later gate can see; this refuses it before anything is fetched. The tags
# are read with curl from <repo-url>'s ref advertisement (info/refs, what `git ls-remote` reads), so
# the check needs no git, which OS X 10.9 has only with Xcode's Command Line Tools, and no token:
# GitHub's REST API allows 60 unauthenticated requests an hour per address, and CI runners share theirs.
check_release_pin() {
  [ "$2" = "$SWIFT_VERSION" ] || {
    echo "FAIL: $1 is pinned at $3, but SWIFT_VERSION is $SWIFT_VERSION -- move its pins in pins.env" >&2; return 1; }
  { [ -n "${SHIPYARD:-}" ] && [ -f "$SHIPYARD/mavericks_fetch.sh" ] && . "$SHIPYARD/mavericks_fetch.sh"; } || {
    echo "FAIL: check_release_pin: no shipyard mavericks_fetch.sh (SHIPYARD: ${SHIPYARD:-unset}) -- source msc.sh first" >&2; return 1; }
  _rp_refs="$(mktemp "${TMPDIR:-/tmp}/release-pin.XXXXXX")" || {
    echo "FAIL: check_release_pin: could not make a temporary file in ${TMPDIR:-/tmp}" >&2; return 1; }
  shipyard_curl "${5%.git}.git/info/refs?service=git-upload-pack" "$_rp_refs" || {
    rm -f "$_rp_refs"; echo "FAIL: could not list $5's tags (curl)" >&2; return 1; }
  # platform: a ref advertisement starts with the pkt-line "001e# service=git-upload-pack" and a flush
  #           (0000); anything else (a proxy's or captive portal's page, served with a 200) is refused
  #           here, so it is not taken for a repository without the tag.
  [ "$(head -n 1 "$_rp_refs")" = "001e# service=git-upload-pack" ] || {
    rm -f "$_rp_refs"; echo "FAIL: $5's info/refs is not a git ref advertisement (a proxy or captive portal answered?)" >&2; return 1; }
  # platform: each ref is a pkt-line, <4 hex digits of length><40-hex sha> <ref>, with no newline between
  #           pkt-lines' framing: the first ref follows the flush directly (0000<length><sha> HEAD) and is
  #           followed by a NUL and the server's capabilities. So the SHA is the last 40 characters of the
  #           ref's first word, whatever precedes them. An annotated tag is listed twice, the tag object and
  #           then its peeled commit (refs/tags/T^{}); only the peeled one is comparable with a commit SHA.
  _sha="$(tr '\000' '\n' < "$_rp_refs" | awk -v t="refs/tags/$3" '
    $1 ~ /^[0-9a-f]+$/ && length($1) >= 44 { sha[$2] = substr($1, length($1) - 39) }
    END { if ((t "^{}") in sha) print sha[t "^{}"]; else if (t in sha) print sha[t] }')"
  rm -f "$_rp_refs"
  [ -n "$_sha" ] || { echo "FAIL: $5 has no tag $3" >&2; return 1; }
  [ "$_sha" = "$4" ] || { echo "FAIL: $1's pinned commit is $4, but $5's $3 is $_sha" >&2; return 1; }
}

# fetch_source <dir> <repo-url> <commit> <sha256> <pin> -- replaces <dir> with a fresh extraction of
# <repo-url>'s source at <commit>: GitHub's tarball of that commit, fetched once into shipyard's source
# cache and verified against <sha256> by shipyard's fetch_pinned_source.sh, which also writes
# <dir>/.mavergreen-source. Fresh on every call, so the patches applied next start from upstream's
# bytes, as `git reset --hard` and `git clean -fdx` once made them. Needs no git. <pin> names the
# pins.env variable that holds <sha256>, for the message a moved commit gets.
fetch_source() {
  [ -n "${SHIPYARD:-}" ] || {
    echo "FAIL: fetch_source: SHIPYARD is not set -- source msc.sh first" >&2; return 1; }
  [ -f "$SHIPYARD/fetch_pinned_source.sh" ] || {
    echo "FAIL: the shipyard at $SHIPYARD has no fetch_pinned_source.sh -- install a newer shipyard pkg" >&2; return 1; }
  sh "$SHIPYARD/fetch_pinned_source.sh" "$2" "$3" "$4" "$1" || {
    echo "FAIL: could not fetch $2 at $3 -- if pins.env moved that commit (a Swift bump), run sh scripts/pin-source-tarballs.sh and commit pins.env's $5" >&2
    return 1; }
}

# source_commit <dir> -- prints the commit of the source tree fetch_source extracted into <dir>, from the
# stamp shipyard's fetch_pinned_source.sh writes last; nothing for a tree it did not complete.
source_commit() {
  awk 'NR == 1 { print $2 }' "$1/.mavergreen-source" 2>/dev/null || :
}

# source_stamp <dir>... -- one line per source tree, `source <name> <repo> <commit> <sha256>`, from the
# .mavergreen-source fetch_source left in <dir>: the identity of each tree a build dir compiles, for its
# reuse_build_dir stamp, then `patch <name> <patch> <sha256>` for each patch patch_source applied to it, in
# order (its .mavergreen-patches). GitHub's tarball dates every file at its commit's time, so after a pin
# moves to an older commit every input is older than the outputs a reused dir holds, and ninja rebuilds
# nothing; and a file a changed patch set stops touching is extracted again with that old date, so the
# objects built from the patched file are kept. The dir is started afresh instead. Fails, naming it, for a
# tree fetch_source did not complete.
source_stamp() {
  for _ss_d in "$@"; do
    _ss_l="$(sed -n 1p "$_ss_d/.mavergreen-source" 2>/dev/null)" || _ss_l=""
    [ -n "$_ss_l" ] || { echo "source_stamp: no $_ss_d/.mavergreen-source -- a source tree fetch_source did not complete" >&2; return 1; }
    printf 'source %s %s\n' "${_ss_d##*/}" "$_ss_l"
    [ ! -f "$_ss_d/.mavergreen-patches" ] || sed "s|^|patch ${_ss_d##*/} |" "$_ss_d/.mavergreen-patches"
  done
}

# recaulk_vfs_yaml <sdk> <importer> <out.yaml> -- writes the clang VFS overlay (-Xcc -ivfsoverlay) that gives
# the importer Recaulk's dispatch declarations: <sdk>'s usr/include/dispatch/module.map is replaced by
# <importer>/Dispatch.modulemap (a toolchain's lib/swift/recaulk-importer), whose Dispatch lists, in this
# order, recaulk-dispatch.h (the virtual name here of <importer>/dispatch/dispatch.h, which the module map
# cannot name by an absolute path) and the SDK's dispatch.h; and <sdk>'s usr/include/pthread/qos.h, which the
# 10.9 SDK lacks, is <importer>/pthread/qos.h. Every other <sdk>/usr/include/dispatch/*.h is named too, as
# itself, so the whole module resolves inside the overlay (below). The roots are the SDK's absolute path, so this is written for
# each SDK. toolchain/swiftc carries a copy of these lines, which it cannot source this file to share
# (tests/swiftc-wrapper-test.sh keeps them the same). Fails for a path holding a quote, which would end a YAML
# string early.
# platform: 'case-sensitive' is 'false': on a case-insensitive host clang's module search reaches the SDK's own dispatch/module.map
#           through the real filesystem while this overlay names Dispatch; 'true' gives Dispatch two module maps (built in .../dispatch, now in .../Dispatch).
recaulk_vfs_yaml() {
  case "$1$2" in *\'*|*'
'*) echo "recaulk_vfs_yaml: a quote or newline in '$1' or '$2' cannot be written to a YAML string" >&2; return 1 ;; esac
  # platform: the overlay is case-insensitive, so clang, looking up module Dispatch, takes the overlay's
  #           dispatch dir for usr/include/Dispatch and records that spelling; a header the overlay does not
  #           name then falls through to the real filesystem as .../Dispatch/base.h, which only a
  #           case-insensitive one (macOS's) finds. Named here, each resolves in the overlay on any host.
  for _rv_h in "$1"/usr/include/dispatch/*.h; do
    case "${_rv_h##*/}" in *\'*|*'
'*) echo "recaulk_vfs_yaml: a quote or newline in the header name '${_rv_h##*/}' cannot be written to a YAML string" >&2; return 1 ;; esac
  done
  { printf '%s\n' '{' "  'version': 0," "  'case-sensitive': 'false'," "  'use-external-names': false," "  'roots': [" \
      "    { 'name': '$1/usr/include/dispatch', 'type': 'directory'," \
      "      'contents': [ { 'name': 'module.map', 'type': 'file', 'external-contents': '$2/Dispatch.modulemap' },"
    for _rv_h in "$1"/usr/include/dispatch/*.h; do
      [ ! -f "$_rv_h" ] || printf '%s\n' "                    { 'name': '${_rv_h##*/}', 'type': 'file', 'external-contents': '$_rv_h' },"
    done
    printf '%s\n' "                    { 'name': 'recaulk-dispatch.h', 'type': 'file', 'external-contents': '$2/dispatch/dispatch.h' } ] }," \
      "    { 'name': '$1/usr/include/pthread', 'type': 'directory'," \
      "      'contents': [ { 'name': 'qos.h', 'type': 'file', 'external-contents': '$2/pthread/qos.h' } ] }" \
      '  ]' '}'
  } > "$3"
}

# recaulk_importer_layout <recaulk-prefix> <Dispatch.modulemap> <version> <dir> -- lays out <dir> as
# recaulk_vfs_yaml's <importer> reads it: <recaulk-prefix>'s include/recaulk/dispatch/dispatch.h and
# pthread/qos.h, the module map (toolchain/Dispatch.modulemap) and a VERSION file holding <version>. A
# toolchain's lib/swift/recaulk-importer (stage-toolchain.sh) and the one build.sh's step 5b compiles the
# Dispatch overlay with are both made here, so the overlay sees the declarations every program will.
recaulk_importer_layout() {
  for _ril_f in "$1/include/recaulk/dispatch/dispatch.h" "$1/include/recaulk/pthread/qos.h" "$2"; do
    [ -f "$_ril_f" ] || { echo "recaulk_importer_layout: no $_ril_f" >&2; return 1; }
  done
  rm -rf "$4" && mkdir -p "$4/dispatch" "$4/pthread" || return 1
  cp "$1/include/recaulk/dispatch/dispatch.h" "$4/dispatch/dispatch.h" && cp "$1/include/recaulk/pthread/qos.h" "$4/pthread/qos.h" \
    && cp "$2" "$4/Dispatch.modulemap" && echo "$3" > "$4/VERSION"
}

# sdk_view_layered <inner-dir> <outer-dir> -- succeeds when every header the SDK view <inner-dir> names in its
# overlay.json (a view recaulk-materialize made in that --out) is named by the view <outer-dir> too, onto a copy of
# the same bytes, and the outer view names no other header outside System/Library/Frameworks/AppKit.framework/, so
# a module compiled against the inner view (every overlay but AppKit) reads the same declarations through the outer
# one. A view names each header twice, under the SDK it was made from and under its own sdk/<name>.sdk; the second
# is compared by its path in that SDK. It fails, naming each header that differs, is missing or is added, and
# when the inner view names none.
# platform: reads overlay.json as recaulk-materialize writes it, one root to a line; [ \t], not [[:space:]], for
#           10.9's awk.
sdk_view_layered() {
  for _svl_d in "$1" "$2"; do
    [ -f "$_svl_d/overlay.json" ] || { echo "sdk_view_layered: no $_svl_d/overlay.json" >&2; return 1; }
  done
  _svl_pi="$(CDPATH='' cd -P -- "$1" && pwd -P)" && _svl_po="$(CDPATH='' cd -P -- "$2" && pwd -P)" || return 1
  # One line per header: `L|<name>|<inner copy>|<outer copy, if any>` for each the inner view names, and
  # `X|<name>` for each outside AppKit.framework only the outer view names. | is no whitespace, so read keeps an
  # empty field where it is. A name under a view's own SDK is keyed `<view>/<path in that SDK>`.
  _svl_rows="$(awk -v i1="$1" -v i2="$_svl_pi" -v o1="$2" -v o2="$_svl_po" '
    function key(n, a, b,   p, d) {
      for (p = 1; p <= 2; p++) {
        d = (p == 1 ? a : b) "/sdk/"
        if (index(n, d) == 1) { n = substr(n, length(d) + 1); sub(/^[^\/]*\//, "", n); return "<view>/" n }
      }
      return n
    }
    /"name"[ \t]*:[ \t]*"/ {
      n = $0; sub(/.*"name"[ \t]*:[ \t]*"/, "", n); sub(/".*$/, "", n)
      e = $0; if (!sub(/.*"external-contents"[ \t]*:[ \t]*"/, "", e)) e = ""; sub(/".*$/, "", e)
      if (FILENAME == ARGV[1]) outer[key(n, o1, o2)] = e
      else { k = key(n, i1, i2); if (!(k in inner)) { inner[k] = 1; print "L|" k "|" e "|" outer[k] } }
    }
    END { for (n in outer) if (!(n in inner) && index(n, "/System/Library/Frameworks/AppKit.framework/") == 0) print "X|" n }
    ' "$2/overlay.json" "$1/overlay.json")"
  case "$_svl_rows" in L*) ;; *) echo "sdk_view_layered: $1/overlay.json names no header" >&2; return 1 ;; esac
  _svl_bad=0
  while IFS='|' read -r _svl_k _svl_n _svl_e _svl_o; do
    if [ "$_svl_k" = X ]; then
      echo "sdk_view_layered: $2 names $_svl_n, which $1 does not, outside AppKit.framework" >&2; _svl_bad=1
    elif [ -z "$_svl_o" ]; then
      echo "sdk_view_layered: $2 does not name $_svl_n, which $1 does" >&2; _svl_bad=1
    elif [ -z "$_svl_e" ] || ! cmp -s "$_svl_e" "$_svl_o"; then
      echo "sdk_view_layered: $2 maps $_svl_n onto other bytes than $1 does" >&2; _svl_bad=1
    fi
  done <<EOF
$_svl_rows
EOF
  return "$_svl_bad"
}

# patch_source <dir> <patch>... -- applies each <patch> (an absolute path) to the source tree <dir>, in order,
# at -p1 when its first --- path starts a/ (a patch shared byte for byte with a product that applies with
# shipyard's apply_patches.sh, -p1) and otherwise at -p0, as patches/ holds the rest, with the OS's patch:
# OS X 10.9's GNU patch 2.5.8 and a modern Mac's BSD patch 2.0 write the same bytes. Each is first tried with --dry-run, so one that does not
# apply fails, naming itself, before it changes anything; -N refuses one already applied instead of
# offering to reverse it; -F 0 refuses a hunk whose context has drifted, as `git apply` did (an offset is
# still accepted, as it was, except that GNU patch then holds a hunk with less context before than after
# to the start of the file, a shape diff -U3 makes only there); --no-backup-if-mismatch stops both from
# leaving a backup beside a file a hunk reached at an offset. Fails, too, when a .orig, .rej or ~ backup
# is left anywhere in <dir>. Each one applied is recorded, `<file name> <sha256>`, in <dir>/.mavergreen-patches,
# which source_stamp reads (fetch_source's fresh extraction has none).
patch_source() {
  _ps_dir="$1"; shift
  [ -d "$_ps_dir" ] || { echo "FAIL: no source tree at $_ps_dir to patch" >&2; return 1; }
  for _ps_p in "$@"; do
    case "$_ps_p" in /*) ;; *) echo "FAIL: patch_source: '$_ps_p' is not an absolute path" >&2; return 1 ;; esac
    case "$(awk '/^--- / { print $2; exit }' "$_ps_p")" in a/*) _ps_l=-p1 ;; *) _ps_l=-p0 ;; esac
    # platform: GNU patch 2.5.8 (OS X 10.9) reads -V none as a version-control name, not "no backups",
    #           and leaves file.~1~ at an offset; --no-backup-if-mismatch is honoured by it and by BSD 2.0.
    _ps_out="$(cd "$_ps_dir" && patch "$_ps_l" -N -F 0 --no-backup-if-mismatch --dry-run -i "$_ps_p" < /dev/null 2>&1)" || {
      printf '%s\n' "$_ps_out" >&2; echo "FAIL: patch did not apply: $_ps_p" >&2; return 1; }
    ( cd "$_ps_dir" && patch "$_ps_l" -N -F 0 --no-backup-if-mismatch -s -i "$_ps_p" < /dev/null ) || { echo "FAIL: patch did not apply: $_ps_p" >&2; return 1; }
    _ps_s="$(shasum -a 256 < "$_ps_p" | awk '{ print $1 }')"
    [ "${#_ps_s}" -eq 64 ] || { echo "FAIL: patch_source: could not hash $_ps_p" >&2; return 1; }
    printf '%s %s\n' "${_ps_p##*/}" "$_ps_s" >> "$_ps_dir/.mavergreen-patches"
  done
  _ps_left="$(cd "$_ps_dir" && find . \( -name '*.orig' -o -name '*.rej' -o -name '*~' \) -print)"
  [ -z "$_ps_left" ] || { printf '%s\n' "$_ps_left" >&2; echo "FAIL: patching left the files above in $_ps_dir" >&2; return 1; }
}

# prefix_map_flags c|swift <root> -- flags sending <root>, by both of its spellings, to /mavergreen-build,
# so no path of the machine that built it survives in the runtime: `c` prints -ffile-prefix-map words for
# CMAKE_C_FLAGS and CMAKE_CXX_FLAGS, `swift` a CMake list of -file-prefix-map pairs for
# SWIFT_EXPERIMENTAL_EXTRA_FLAGS. Both spellings, physical first: a compiler records the path it was
# handed, and CMake hands it sources by their resolved path (macOS's $TMPDIR is /var/..., a link into
# /private/var/...), so a map of one spelling misses the other (Demangler.cpp's __FILE__ did). The
# logical one is normalized as CMake normalizes it ($TMPDIR ends in /, so a root under it holds //).
prefix_map_flags() {
  case "$2" in /*) ;; *) echo "prefix_map_flags: '$2' is not an absolute path" >&2; return 1 ;; esac
  _pm_phys="$(CDPATH='' cd -P -- "$2" && pwd -P)" || { echo "prefix_map_flags: no directory '$2'" >&2; return 1; }
  _pm_log="$(CDPATH='' cd -L -- "$2" && pwd -L)" || return 1
  # CMake splits these flags on whitespace, so a spelling that holds any cannot be mapped.
  for _pm_s in "$_pm_phys" "$_pm_log"; do
    [ "$(printf '%s' "$_pm_s" | tr -d ' \t\n')" = "$_pm_s" ] || {
      echo "prefix_map_flags: '$_pm_s' holds whitespace, which a flag split on whitespace cannot carry" >&2; return 1; }
  done
  case "$1" in
    c) echo "-ffile-prefix-map=$_pm_phys=/mavergreen-build -ffile-prefix-map=$_pm_log=/mavergreen-build" ;;
    swift) echo "-file-prefix-map;$_pm_phys=/mavergreen-build;-file-prefix-map;$_pm_log=/mavergreen-build" ;;
    *) echo "prefix_map_flags: the kind is c or swift, not '$1'" >&2; return 2 ;;
  esac
}

# clang_resource_include <prefix> -- prints <prefix>/lib/clang/<v>/include, the ONE clang resource-header
# dir under <prefix>. None is refused, and so is more than one (a reused build root keeps the previous
# LLVM major's beside the new one, and picking either silently could pair a clang with the wrong
# headers), naming them.
clang_resource_include() {
  _cr_found=""; _cr_n=0
  for _cr_d in "$1"/lib/clang/*/include; do
    if [ -d "$_cr_d" ]; then _cr_found="$_cr_found${_cr_found:+ }$_cr_d"; _cr_n=$((_cr_n + 1)); fi
  done
  [ "$_cr_n" -eq 1 ] || {
    echo "$_cr_n clang resource dirs under $1/lib/clang, where one was expected (a stale LLVM major in a reused build root? remove it): $_cr_found" >&2
    return 1; }
  echo "$_cr_found"
}

# clang_resource_shim <clang-include-dir> <builtins-archive> <dir> -- lays out <dir> as a clang
# -resource-dir holding include -> <clang-include-dir> and lib/darwin/libclang_rt.osx.a ->
# <builtins-archive>, replacing whatever <dir> held. The runtime's link passes it, so the driver puts
# THAT archive where it puts its own, last, after -lSystem. Named earlier on the link line, the archive
# would supply ___divti3 and its three siblings, which libSystem supplies when it comes last.
clang_resource_shim() {
  for _cs_p in "$1" "$2" "$3"; do
    case "$_cs_p" in /*) ;; *) echo "clang_resource_shim: '$_cs_p' is not an absolute path" >&2; return 1 ;; esac
  done
  [ -d "$1" ] || { echo "clang_resource_shim: no clang resource headers at $1" >&2; return 1; }
  [ -f "$2" ] || { echo "clang_resource_shim: no builtins archive at $2" >&2; return 1; }
  rm -rf "$3" && mkdir -p "$3/lib/darwin" && ln -s "$1" "$3/include" \
    && ln -s "$2" "$3/lib/darwin/libclang_rt.osx.a"
}

# native_host_shim <toolchain-prefix> <dir> -- lays out <dir>/usr as the stdlib build's host toolchain on
# OS X 10.9, from an installed swift-toolchain, replacing whatever <dir> held. bin/swiftc and
# bin/swift-frontend are its BARE swift-frontend: the stdlib build passes its own -sdk, -target,
# -tools-directory and -runtime-compatibility-version, and the toolchain's bin/swiftc wrapper would add
# the 10.9 SDK, the installed runtime's rpath and an SDK fetch to every call. bin/clang and bin/clang++
# are scripts that exec its clang (as clang++, with --driver-mode=g++) with --no-default-config and
# --config=bin/<driver>.cfg here: its own clang.cfg or clang++.cfg less comments and every line naming
# librecaulk (empty when it has none). The cfgs' other flags (-mmacosx-version-min=10.9, -Wl,-U,...) reach the stdlib
# as before; their link-only Recaulk archive (INGREDIENTS.md "Recaulk in every program") must not: the
# runtime links its own hidden subset of Recaulk (build.sh), and the whole archive, before -lSystem,
# would bind the runtime's weak imports of the OS (os_signpost_enabled, _availability_version_check, ...)
# to Recaulk's, which step 7 refuses. bin/ld64.lld is its lld, and bin/ld a script that execs it under
# that name (lld takes its Mach-O personality from its name). usr/lib is its lib: the stdlib's CMake
# derives <tools>/../lib paths.
native_host_shim() {
  for _ns_p in "$1" "$2"; do
    case "$_ns_p" in /*) ;; *) echo "native_host_shim: '$_ns_p' is not an absolute path" >&2; return 1 ;; esac
  done
  for _ns_f in bin/swift-frontend bin/clang bin/ld64.lld lib/swift; do
    [ -e "$1/$_ns_f" ] || { echo "native_host_shim: $1 has no $_ns_f -- is swift-toolchain installed there?" >&2; return 1; }
  done
  rm -rf "$2" && mkdir -p "$2/usr/bin" || return 1
  for _ns_n in swiftc swift-frontend; do ln -s "$1/bin/swift-frontend" "$2/usr/bin/$_ns_n" || return 1; done
  for _ns_n in clang clang++; do
    if [ -f "$1/bin/$_ns_n.cfg" ]; then grep -v -e librecaulk -e "^#" "$1/bin/$_ns_n.cfg" || [ $? -eq 1 ]; fi > "$2/usr/bin/$_ns_n.cfg" || return 1
    _ns_m=""; [ "$_ns_n" = clang ] || _ns_m=" --driver-mode=g++"
    printf '#!/bin/sh\nexec "%s/bin/clang"%s --no-default-config "--config=%s/usr/bin/%s.cfg" "$@"\n' \
      "$1" "$_ns_m" "$2" "$_ns_n" > "$2/usr/bin/$_ns_n" && chmod 755 "$2/usr/bin/$_ns_n" || return 1
  done
  ln -s "$1/bin/ld64.lld" "$2/usr/bin/ld64.lld" && ln -s "$1/lib" "$2/usr/lib" || return 1
  printf '#!/bin/sh\nexec "%s/bin/ld64.lld" "$@"\n' "$1" > "$2/usr/bin/ld" && chmod 755 "$2/usr/bin/ld"
}

# host_toolchain_release <toolchain-prefix> -- prints `<release> (<where it was read>)` for the Swift
# toolchain at <prefix>, and fails, saying why, unless <release> is one of SWIFT_VERSION's
# (<SWIFT_VERSION>-mavericks.N). The stdlib is coupled to its compiler: this checkout's sources compiled
# by another release's compiler fail far from the cause, or build a runtime CI never builds. The release
# is the one the manifest of the pkg that installed <prefix> names, <prefix>/mavergreen.plist (its version
# and identifier, which are that pkg's version and id), so the cross toolchain's is read as the native
# one's is. A prefix with no mavergreen.plist (a stage, or a partial copy; a whole copy of an installed
# prefix carries its manifest) has SWIFT_HOST_TOOLCHAIN_VERSION declare its release, held to the same
# rule, and where there is a manifest it must agree with it.
# platform: the manifest reads the same on every host; a pkg receipt (pkgutil) exists only on a Mac.
host_toolchain_release() {
  _hr_v=""; _hr_id=""; _hr_m="$1/mavergreen.plist"
  if [ -f "$_hr_m" ]; then
    _hr_v="$(sed -n '/<key>version<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$_hr_m")"
    _hr_id="$(sed -n '/<key>identifier<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$_hr_m")"
    [ -n "$_hr_v" ] || { echo "FAIL: $_hr_m names no version" >&2; return 1; }
  fi
  _hr_how="pkg $_hr_id"
  if [ -n "${SWIFT_HOST_TOOLCHAIN_VERSION:-}" ]; then
    if [ -z "$_hr_v" ]; then
      _hr_v="$SWIFT_HOST_TOOLCHAIN_VERSION"; _hr_how="declared by SWIFT_HOST_TOOLCHAIN_VERSION"
    elif [ "$_hr_v" != "$SWIFT_HOST_TOOLCHAIN_VERSION" ]; then
      echo "FAIL: SWIFT_HOST_TOOLCHAIN_VERSION says $SWIFT_HOST_TOOLCHAIN_VERSION, but the manifest of $1 ($_hr_how) says $_hr_v" >&2
      return 1
    fi
  fi
  [ -n "$_hr_v" ] || {
    echo "FAIL: no pkg installed $1 (it has no mavergreen.plist), so its release is unknown -- install swift-toolchain's newest $SWIFT_VERSION release, or declare a copy's release with SWIFT_HOST_TOOLCHAIN_VERSION" >&2
    return 1; }
  case "$_hr_v" in
    "$SWIFT_VERSION"-?*) ;;
    *) echo "FAIL: the host toolchain at $1 is release $_hr_v ($_hr_how), but this checkout builds Swift $SWIFT_VERSION -- install swift-toolchain's newest $SWIFT_VERSION-mavericks.N release" >&2
       return 1 ;;
  esac
  printf '%s (%s)\n' "$_hr_v" "$_hr_how"
}

# host_inputs_stamp <swift-frontend> <clang> <builtins-archive> [<archiver> [<input>...]] -- five lines,
# `<role> <sha256>`, for the host compiler, the host clang, the clang.cfg and clang++.cfg that clang reads
# (`<role> none` for one that is absent) and the builtins archive a stdlib build is configured with,
# a sixth, `archiver <sha256>`, when <archiver> is given, and `input <sha256>` for each further file
# (libcxx22's dylib and headers, the Recaulk archive the runtime links). Their bytes reach the runtime, yet the
# build cannot see them change: nothing in the stdlib's CMake depends on an external
# SWIFT_NATIVE_SWIFT_TOOLS_PATH compiler, no C++ object on its compiler's bytes or flags from a cfg, no
# link on the archive -resource-dir names, and a configured tree keeps the CMAKE_AR it was first
# configured with whatever -DCMAKE_AR says later. clang reads <driver>.cfg from its real binary's
# directory, links resolved (the native host shim links the toolchain's clang), so the cfgs are looked
# for there. Fails, naming it, when one cannot be hashed.
host_inputs_stamp() {
  _hs_c="$2"; _hs_n=0
  while [ -L "$_hs_c" ]; do
    _hs_n=$((_hs_n + 1))
    [ "$_hs_n" -le 20 ] || { echo "host_inputs_stamp: too many links from $2" >&2; return 1; }
    _hs_l="$(readlink "$_hs_c")" || { echo "host_inputs_stamp: could not read the link $_hs_c" >&2; return 1; }
    case "$_hs_l" in /*) _hs_c="$_hs_l" ;; *) _hs_c="$(dirname "$_hs_c")/$_hs_l" ;; esac
  done
  _hs_d="$(dirname "$_hs_c")"
  _hs_1="$1" _hs_2="$2" _hs_3="$3" _hs_4="${4:-}"; shift 3; [ $# -eq 0 ] || shift
  set -- swift-frontend:"$_hs_1" clang:"$_hs_2" clang.cfg:"$_hs_d/clang.cfg" clang++.cfg:"$_hs_d/clang++.cfg" builtins:"$_hs_3" \
    ${_hs_4:+archiver:"$_hs_4"} "$@"
  for _hs_r in "$@"; do
    case "$_hs_r" in swift-frontend:*|clang:*|clang.cfg:*|clang++.cfg:*|builtins:*|archiver:*) ;; *) _hs_r="input:$_hs_r" ;; esac
    _hs_f="${_hs_r#*:}"
    case "${_hs_r%%:*}" in
      *.cfg) if [ ! -e "$_hs_f" ] && [ ! -L "$_hs_f" ]; then printf '%s none\n' "${_hs_r%%:*}"; continue; fi ;;
    esac
    [ -f "$_hs_f" ] || { echo "host_inputs_stamp: no $_hs_f" >&2; return 1; }
    _hs_s="$(shasum -a 256 < "$_hs_f" | awk '{ print $1 }')"
    [ "${#_hs_s}" -eq 64 ] || { echo "host_inputs_stamp: could not hash $_hs_f" >&2; return 1; }
    printf '%s %s\n' "${_hs_r%%:*}" "$_hs_s"
  done
}

# shipyard_cmake <arg>... -- runs the cmake that configures and installs this repo's builds: shipyard-cmake,
# the family's pinned CMake, on a Mac (and OS X 10.9), and the host's own cmake on Linux.
# platform: shipyard-cmake exists to give Macs one pinned CMake; on Linux the family uses the host's own
#           cmake by design, and shipyard installs no launcher there.
shipyard_cmake() {
  case "$(uname -s)" in
    Linux) cmake "$@" ;;
    *) shipyard-cmake "$@" ;;
  esac
}

# reuse_build_dir <dir> <stamp> -- keeps <dir> when its mavergreen-inputs.stamp holds exactly <stamp>;
# otherwise removes it, saying so (a dir with no stamp was built from inputs nobody recorded), so it is
# configured and built afresh. <stamp> is what the build cannot see change in a reused dir: the host
# tools a stdlib build is configured with (host_inputs_stamp), the options a tree was first configured
# with (CMake keeps the tools it found then, whatever -D says later), the source trees it compiles
# (source_stamp). The caller writes <stamp> there once it has configured <dir>. An empty <stamp> is
# refused: it would equal the empty read of a missing stamp.
reuse_build_dir() {
  [ -n "$2" ] || { echo "reuse_build_dir: an empty stamp for $1" >&2; return 1; }
  [ -d "$1" ] || return 0
  if [ "$(cat "$1/mavergreen-inputs.stamp" 2>/dev/null)" = "$2" ]; then return 0; fi
  echo "    removing $1: what its stamp records (mavergreen-inputs.stamp) changed, or went unrecorded"
  rm -rf "$1"
}

# macho_links_none_under <macho> <dir> -- fails, listing them, when <macho> links a library under <dir>.
# Fails too when ${OTOOL:-otool} cannot read <macho>'s libraries, or reads no libSystem, which every
# program links: on OS X 10.9 without the Command Line Tools, /usr/bin/otool is a stub that prints
# nothing, and an empty answer read as "nothing under <dir>" is a check that checked nothing. Natively the
# build names clang22's llvm-otool, whose -L prints what otool's does.
macho_links_none_under() {
  _ml_out="$("${OTOOL:-otool}" -L "$1")" || { echo "FAIL: could not read the libraries $1 links (${OTOOL:-otool})" >&2; return 1; }
  printf '%s\n' "$_ml_out" | grep -q '/usr/lib/libSystem\.B\.dylib' || {
    echo "FAIL: ${OTOOL:-otool} read no libSystem from $1, so it read nothing $1 links" >&2; return 1; }
  if printf '%s\n' "$_ml_out" | grep -F "$2"; then
    echo "FAIL: $1 links a library from $2 (listed above)" >&2; return 1
  fi
}

# runtime_patches_unlisted <dir> <number>... -- prints each <dir>/*.patch whose number (the name up to its
# first -) is none of <number>..., and fails when there is one, or when <dir> holds no patch. build.sh
# applies an explicit list (a number can be retired: 0006 was), so a patch added without its entry would
# be skipped in silence, by a local build and by CI's alike.
runtime_patches_unlisted() {
  _rp_dir="$1"; shift
  _rp_n=0; _rp_bad=0
  for _rp_p in "$_rp_dir"/*.patch; do
    [ -f "$_rp_p" ] || continue
    _rp_n=$((_rp_n + 1)); _rp_num="${_rp_p##*/}"; _rp_num="${_rp_num%%-*}"
    case " $* " in *" $_rp_num "*) ;; *) printf '%s\n' "$_rp_p"; _rp_bad=1 ;; esac
  done
  [ "$_rp_n" -gt 0 ] || { echo "runtime_patches_unlisted: no patches in $_rp_dir" >&2; return 1; }
  [ "$_rp_bad" -eq 0 ]
}

# sdk_stub_exports <sdk-root> <install-path> <outfile> -- appends to <outfile>, one per line, every symbol
# the SDK's stub for <install-path> exports, and those of each library it re-exports, as libSystem
# re-exports /usr/lib/system/*. A stub the SDK lacks adds nothing. ${NM:-nm} and ${OTOOL:-otool} read the
# stubs, with -arch x86_64 since they are fat (x86_64 and i386). scripts/imports-on-10.9.sh reads what
# 10.9 has with it, and build.sh what recaulk_subset leaves to libSystem.
sdk_stub_exports() {
  _sx_w="$(mktemp -d "${TMPDIR:-/tmp}/sdk-stub-exports.XXXXXX")" || return 1
  mkdir "$_sx_w/seen" && _sdk_stub_collect "$1" "$2" "$3" "$_sx_w"; _sx_rc=$?
  rm -rf "$_sx_w"; return "$_sx_rc"
}
# _sdk_stub_collect <sdk-root> <install-path> <outfile> <workdir> -- sdk_stub_exports' recursion.
_sdk_stub_collect() {
  _c_key="$(printf '%s' "$2" | tr '/' '_')"
  [ ! -e "$4/seen/$_c_key" ] || return 0
  : > "$4/seen/$_c_key"
  [ -f "$1$2" ] || return 0
  # An alias prints as `I _memcpy (indirect for __platform_memmove)`: libsystem_c's memcpy is one.
  # (nm's output is captured first: in a pipe, only awk's status would be seen.)
  _c_nm="$("${NM:-nm}" -arch x86_64 -gU "$1$2")" || return 1
  printf '%s\n' "$_c_nm" | awk '$1 == "I" { print $2; next } { print $NF }' >> "$3" || return 1
  "${OTOOL:-otool}" -arch x86_64 -l "$1$2" > "$4/lc" || return 1
  awk '$1 == "cmd" { r = ($2 == "LC_REEXPORT_DYLIB") } r && $1 == "name" { print $2 }' "$4/lc" > "$4/re.$_c_key"
  while read -r _c_re; do _sdk_stub_collect "$1" "$_c_re" "$3" "$4" || return 1; done < "$4/re.$_c_key"
}

# recaulk_subset <librecaulk.a> <out.a> <out.unexported> <symbol>... -- writes <out.a>, the members of
# <librecaulk.a> that define each <symbol> and, transitively, every symbol those members need that the
# archive defines (a forwarder's ___recaulk_impl_ body, ___recaulk_resolve), chosen by symbol and never by
# member name, in member-name order so the archive's bytes do not depend on the input's order; and
# <out.unexported>, every global those members define, one per line, sorted, for the link's
# -unexported_symbols_list. Fails, naming them, when a <symbol> is defined by no member, or when the
# members define a global that is neither a <symbol>, nor ___recaulk_-prefixed, nor a listed image-local
# shadow: libswiftCore takes the APIs it names and nothing more, since the whole archive would bind weak
# imports whose presence the runtime reads as "the OS has this" (os_signpost_enabled turns tracing on over
# a NULL os_log_create on 10.9). Recaulk prefixes its incidental globals (clang's block helpers in
# dispatch_modern, macports-legacy-support's best_fchdir in pthread_chdir), so any other global outside
# the rule is something to ask Recaulk to rename, not to hide here. The one exception is the file
# RECAULK_IMAGE_LOCAL_SHADOWS names, Recaulk's reviewed list of the system exports a member deliberately
# shadows inside the image that links it, one "<member> <symbol> <reason>" per line ("#" lines are
# comments): a (member, global) pair it lists is taken, and hidden like the rest. RECAULK_EXPECTED_SHADOWS,
# space-separated <member>:<symbol> pairs (none when unset), names the shadows the caller expects the
# subset to carry; it fails, naming each, when the pairs taken differ either way. RECAULK_IMAGE_LOCAL_SHADOWS unset, no
# shadow is taken; naming no file, it is an error. A file RECAULK_SYSTEM_EXPORTS names (sdk_stub_exports of 10.9's
# libSystem) lists what the OS defines itself: a member's need for one of those names, unless a <symbol>,
# binds to libSystem at the link, so it picks no member (Recaulk's socket_close defines close and dup2,
# which its os_system_version and macports-legacy-support's atcalls call). A <symbol> is always Recaulk's,
# the OS's or not (fma, fmal, truncl), and every member picked is still held to the rule above.
# ${NM:-nm} reads the archive (-A), ${AR:-ar} extracts and writes it.
recaulk_subset() {
  _rs_in="$1"; _rs_out="$2"; _rs_unx="$3"; shift 3
  [ $# -gt 0 ] || { echo "recaulk_subset: no symbols named" >&2; return 2; }
  [ -f "$_rs_in" ] || { echo "recaulk_subset: no archive $_rs_in" >&2; return 1; }
  case "$_rs_in" in /*) ;; *) _rs_in="$PWD/$_rs_in" ;; esac
  case "$_rs_out" in /*) ;; *) _rs_out="$PWD/$_rs_out" ;; esac
  _rs_sys="${RECAULK_SYSTEM_EXPORTS:-/dev/null}"
  [ -f "$_rs_sys" ] || [ "$_rs_sys" = /dev/null ] || { echo "recaulk_subset: RECAULK_SYSTEM_EXPORTS names no file: $_rs_sys" >&2; return 1; }
  # spec: Recaulk's share/recaulk/image-local-shadows.txt -- its dispatch_inactive member defines
  #       dispatch_activate's body beside hidden copies of dispatch_queue_create and dispatch_resume, which
  #       share one inactive/activated state across images and must not be split from it; a later Recaulk
  #       that adds a shadow to a member taken changes the caller's RECAULK_EXPECTED_SHADOWS, reviewed
  _rs_shf="${RECAULK_IMAGE_LOCAL_SHADOWS:-/dev/null}"
  [ -f "$_rs_shf" ] || [ "$_rs_shf" = /dev/null ] || { echo "recaulk_subset: RECAULK_IMAGE_LOCAL_SHADOWS names no file: $_rs_shf" >&2; return 1; }
  _rs_t="$(mktemp -d "${TMPDIR:-/tmp}/recaulk-subset.XXXXXX")" || return 1
  "${NM:-nm}" -A "$_rs_in" > "$_rs_t/nm" || { echo "recaulk_subset: ${NM:-nm} could not read $_rs_in" >&2; rm -rf "$_rs_t"; return 1; }
  # Each line is "<archive>:<member>: [value] <type> <name>": the member is the first word's second-last
  # colon-separated field.
  awk -v want="$*" -v members="$_rs_t/members" -v globals="$_rs_t/globals" -v sysf="$_rs_sys" \
      -v shf="$_rs_shf" -v expect="${RECAULK_EXPECTED_SHADOWS:-}" '
    BEGIN {
      while ((getline l < sysf) > 0) sys[l] = 1
      while ((getline l < shf) > 0) {
        if (l ~ /^#/ || l ~ /^[ \t]*$/) continue
        t = l; sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
        if (split(t, f, /[ \t]+/) < 3) { print "recaulk_subset: " shf ": not <member> <symbol> <reason>: " l > "/dev/stderr"; listbad = 1; exit 1 }
        shadow[f[1] " " f[2]] = 1
      }
    }
    { np = split($1, p, ":"); m = p[np - 1]; ty = $(NF - 1); n = $NF
      if (ty == "U") { und[m] = und[m] " " n } else if (ty ~ /^[A-Z]$/) { def[n] = m; glob[m] = glob[m] " " n } }
    END {
      if (listbad) exit 1
      nw = split(want, w, " "); bad = 0; nq = 0
      for (i = 1; i <= nw; i++) {
        if (!(w[i] in def)) { print "recaulk_subset: no member defines " w[i] > "/dev/stderr"; bad = 1; continue }
        if (!(def[w[i]] in sel)) { sel[def[w[i]]] = 1; q[++nq] = def[w[i]] }
      }
      for (j = 1; j <= nq; j++) {
        nu = split(und[q[j]], u, " ")
        for (k = 1; k <= nu; k++) if ((u[k] in def) && !(u[k] in sys) && !(def[u[k]] in sel)) { sel[def[u[k]]] = 1; q[++nq] = def[u[k]] }
      }
      for (m in sel) {
        print m > members
        ng = split(glob[m], g, " ")
        for (k = 1; k <= ng; k++) {
          ok = (g[k] ~ /^___recaulk_/); for (i = 1; i <= nw; i++) if (g[k] == w[i]) ok = 1
          if (!ok && ((m " " g[k]) in shadow)) { ok = 1; carried[m ":" g[k]] = 1 }
          if (!ok) { print "recaulk_subset: " m " also defines " g[k] ", which is not asked for" > "/dev/stderr"; bad = 1 }
          print g[k] > globals
        }
      }
      ne = split(expect, e, " "); for (i = 1; i <= ne; i++) expected[e[i]] = 1
      for (n in carried) if (!(n in expected)) { print "recaulk_subset: the subset carries the shadow " n ", which is not expected" > "/dev/stderr"; bad = 1 }
      for (n in expected) if (!(n in carried)) { print "recaulk_subset: expected the shadow " n ", which no member taken carries" > "/dev/stderr"; bad = 1 }
      exit bad
    }' "$_rs_t/nm" || { rm -rf "$_rs_t"; return 1; }
  # platform: OS X 10.9's sort and a modern macOS's order recaulk-dispatch.o and recaulk-dispatch_*.o apart in a
  #           UTF-8 locale; the members' order is the archive's, and so the link's, so it is the C locale's.
  _rs_m="$(LC_ALL=C sort "$_rs_t/members")"
  mkdir "$_rs_t/x"
  # shellcheck disable=SC2086  # member names are space-free words
  ( cd "$_rs_t/x" && "${AR:-ar}" x "$_rs_in" $_rs_m ) || { echo "recaulk_subset: ${AR:-ar} could not extract from $_rs_in" >&2; rm -rf "$_rs_t"; return 1; }
  rm -f "$_rs_out"
  # shellcheck disable=SC2086
  ( cd "$_rs_t/x" && "${AR:-ar}" rcs "$_rs_out" $_rs_m ) || { echo "recaulk_subset: ${AR:-ar} could not write $_rs_out" >&2; rm -rf "$_rs_t"; return 1; }
  LC_ALL=C sort -u "$_rs_t/globals" > "$_rs_unx"
  rm -rf "$_rs_t"
}

# recaulk_notices <notices.tsv> <subset.a> <dylib> <NOTICE> -- APSL 2.0 section 2.3 asks for the "source is
# available" notice in the code itself and in the documentation. Recaulk embeds it in each Apple-derived
# member (a no-dead-strip __TEXT,__recaulk_apsl string) and lists it in notices.tsv, whose columns are
# artifact, member, licence, covered-files, copyright, source-urls, notice. For each member of <subset.a>
# (recaulk_subset's pick) that the tsv lists under librecaulk.a with an APSL licence, the notice must be in
# <dylib>'s strings (${STRINGS:-strings} -a), so it survived the link, and in <NOTICE> with its whitespace
# folded, as NOTICE wraps it. Recaulk lists only its APSL members, so a linked member with no row is
# accepted only if it is Recaulk's own code; a linked mp-* member (built from MacPorts legacy-support,
# where Apple's files live) with no librecaulk.a row at all fails unless RECAULK_NOTICES_REVIEWED, a
# space-separated list of whole member names, says someone read its source's licence and NOTICE covers
# it: an Apple-derived member Recaulk forgot to list would otherwise ship with no notice anywhere.
# Prints each APSL member it checked, one per line; fails naming the file and the member at fault, on
# a tsv with other columns, and on a file it cannot read. ${AR:-ar} lists the archive.
recaulk_notices() {
  _rn_tsv="$1"; _rn_a="$2"; _rn_lib="$3"; _rn_doc="$4"
  [ -f "$_rn_tsv" ] || { echo "recaulk_notices: no $_rn_tsv" >&2; return 1; }
  [ "$(sed -n 1p "$_rn_tsv")" = "$(printf '# artifact\tmember\tlicence\tcovered-files\tcopyright\tsource-urls\tnotice')" ] \
    || { echo "recaulk_notices: $_rn_tsv does not have the columns artifact, member, licence, covered-files, copyright, source-urls, notice" >&2; return 1; }
  _rn_m="$("${AR:-ar}" t "$_rn_a" | grep -v '^__\.SYMDEF')" || { echo "recaulk_notices: ${AR:-ar} could not list $_rn_a" >&2; return 1; }
  _rn_s="$("${STRINGS:-strings}" -a "$_rn_lib")" || { echo "recaulk_notices: ${STRINGS:-strings} could not read $_rn_lib" >&2; return 1; }
  [ -f "$_rn_doc" ] || { echo "recaulk_notices: no $_rn_doc" >&2; return 1; }
  _rn_d="$(tr -s ' \t\n' '   ' < "$_rn_doc")" || { echo "recaulk_notices: could not read $_rn_doc" >&2; return 1; }
  _rn_bad=0
  for _rn_x in $_rn_m; do
    _rn_n="$(awk -F '\t' -v m="$_rn_x" 'NR > 1 && $1 == "librecaulk.a" && $2 == m && $3 ~ /^APSL/ { print $7; f = 1 } END { exit !f }' "$_rn_tsv")" || {
      case "$_rn_x" in
        mp-*)
          awk -F '\t' -v m="$_rn_x" 'NR > 1 && $1 == "librecaulk.a" && $2 == m { f = 1 } END { exit !f }' "$_rn_tsv" \
            || case " ${RECAULK_NOTICES_REVIEWED:-} " in
                 *" $_rn_x "*) ;;
                 *) echo "recaulk_notices: $_rn_x is MacPorts legacy-support's and $_rn_tsv has no row for it: read its source's licence, then ask Recaulk to list it (APSL) or name it in RECAULK_NOTICES_REVIEWED with NOTICE covering it" >&2; _rn_bad=1 ;;
               esac ;;
      esac
      continue
    }
    [ -n "$_rn_n" ] || { echo "recaulk_notices: $_rn_tsv gives APSL member $_rn_x no notice" >&2; _rn_bad=1; continue; }
    echo "$_rn_x"
    printf '%s\n' "$_rn_s" | grep -qF -- "$_rn_n" || { echo "recaulk_notices: $_rn_lib lacks the notice of $_rn_x, which it links" >&2; _rn_bad=1; }
    case "$_rn_d" in *"$_rn_n"*) ;; *) echo "recaulk_notices: $_rn_doc lacks the notice of $_rn_x" >&2; _rn_bad=1 ;; esac
  done
  [ "$_rn_bad" -eq 0 ]
}

# macho_minos <macho> -- the minimum macOS <macho> records: macho_version's first word. Prints nothing when
# the file records neither.
macho_minos() {
  macho_version "$1" | awk '{ print $1 }'   # the pipe's status is awk's, as before: a reader failure prints nothing
}

# macho_imports <macho> -- one line per symbol <macho> imports, `<symbol> [weak-import] (from <lib>)` for
# a weak one and `<symbol> (from <lib>)` otherwise: dyld_info -imports when $DYLDINFO names it, else nm
# (${NM:-nm}) -m -u rewritten to the same shape. Fails when the tool fails: an empty answer read as
# "imports nothing" is how a preflight passes having checked nothing.
macho_imports() {
  if [ -n "${DYLDINFO:-}" ]; then
    _mi_out="$("$DYLDINFO" -imports "$1")" || return 1
    printf '%s\n' "$_mi_out" | sed '1,2d; s/^ *//' | tr -s ' '
  else
    _mi_out="$("${NM:-nm}" -m -u "$1")" || return 1
    printf '%s\n' "$_mi_out" | sed -e 's/^ *(undefined) //' -e 's/^weak external \([^ ]*\)/\1 [weak-import]/' -e 's/^external //'
  fi
}

# toolchain_host_select x86_64|arm64 -- names what the toolchain that RUNS on that host is built in and
# shipped as, in six variables: TH_LLVM, TH_CMARK and TH_SWIFT (its build dirs under $SWIFT_WORK),
# TH_CHECKOUT (its own swift compiler checkout there, so neither host's patches land in the other's),
# TH_PRODUCT (its prefix under /usr/local/mavergreen and its pkg's short name) and TH_PAYLOAD (its
# payload root under $SWIFT_BUILD/payload). x86_64 is the native toolchain, which runs on OS X 10.9;
# arm64 the cross toolchain, which runs on an Apple-silicon Mac. Any other host returns 2, naming both.
toolchain_host_select() {
  case "$1" in
    x86_64) TH_LLVM=llvm-x86; TH_CMARK=cmark-x86; TH_SWIFT=swift-x86; TH_CHECKOUT=swift-compiler
            TH_PRODUCT=swift-toolchain; TH_PAYLOAD=toolchain ;;
    arm64)  TH_LLVM=llvm-arm64; TH_CMARK=cmark-arm64; TH_SWIFT=swift-arm64; TH_CHECKOUT=swift-compiler-arm64
            TH_PRODUCT=swift-toolchain-cross; TH_PAYLOAD=toolchain-cross ;;
    *) echo "the toolchain host is x86_64 (the native toolchain, for OS X 10.9) or arm64 (the cross toolchain, for an Apple-silicon Mac), not '$1'" >&2
       return 2 ;;
  esac
}

# compiler_patches x86_64|arm64|linux <dir> -- the patches in <dir> (patches/compiler) that host's compiler
# takes, one path per line, in order. 0002 is x86_64's alone: it gives the native swift-frontend the
# rpath @loader_path/../lib/swift/macosx, the bundled 10.9 runtime it runs on there. The cross
# package's lib/swift/macosx holds that same x86_64 stdlib, which an arm64 frontend cannot load; it
# runs on the OS's /usr/lib/swift, upstream's default without 0002. 0006 is linux's alone (the compiler
# build-toolchain.sh --host linux builds, which ships in no pkg): it lets the compiler configure without a
# stdlib on a Linux host, and touches nothing a Darwin host configures. linux takes arm64's set and 0006.
# Every other patch is every host's. Returns 2 for any other host, and 1 when <dir> holds no patch for it.
compiler_patches() {
  case "$1" in
    linux) ;;
    *) ( toolchain_host_select "$1" ) || return 2 ;;   # validates only: the caller's TH_* stay as they were
  esac
  _cp_n=0
  for _cp_p in "$2"/*.patch; do
    [ -f "$_cp_p" ] || continue
    case "$1:${_cp_p##*/}" in arm64:0002-*|linux:0002-*|x86_64:0006-*|arm64:0006-*) continue ;; esac
    printf '%s\n' "$_cp_p"; _cp_n=$((_cp_n + 1))
  done
  [ "$_cp_n" -gt 0 ] || { echo "compiler_patches: no $1 patches in $2" >&2; return 1; }
}

# selftest_corpus_without_view <tests-dir> <out-dir> -- copies each <tests-dir>/*.swift into <out-dir> but those
# whose leading comment lines hold `// selftest: needs the SDK view` (make-selftest.sh's usage), and prints the
# names of those it leaves out, each after a space, on one line: the tests SWIFTC= mode builds through SDK_VIEW,
# when that is set, and the corpus without them.
selftest_corpus_without_view() {
  mkdir -p "$2" || return 1
  _cv_left=""
  for _cv_f in "$1"/*.swift; do
    [ -f "$_cv_f" ] || continue
    if sed -n '/^\/\//!q; p' "$_cv_f" | grep -qx '// selftest: needs the SDK view'; then
      _cv_left="$_cv_left ${_cv_f##*/}"
    else
      cp "$_cv_f" "$2/" || return 1
    fi
  done
  printf '%s\n' "$_cv_left"
}

# clang_cxx_modules_off <clang> -- succeeds when the clang.cfg <clang> reads, beside its real path (as clang finds
# its default config), passes -fno-cxx-modules, as clang22 22.1.8-mavericks.28 and later do; otherwise fails,
# saying that Objective-C++ with -fmodules needs that clang22.
# platform: a clang22 before .28 leaves C++ modules on, and with the 10.9 SDK an Objective-C++ unit built with
#           -fmodules meets a module cycle, Darwin -> std_string_h -> Darwin; 10.9's readlink has no -f, so a
#           linked clang is resolved by hand.
clang_cxx_modules_off() {
  _cm_c="$1"
  [ -x "$_cm_c" ] || { echo "clang_cxx_modules_off: no clang at $1" >&2; return 1; }
  while [ -L "$_cm_c" ]; do
    _cm_l="$(readlink "$_cm_c")"; case "$_cm_l" in /*) _cm_c="$_cm_l" ;; *) _cm_c="$(dirname "$_cm_c")/$_cm_l" ;; esac
  done
  _cm_cfg="$(CDPATH='' cd -P -- "$(dirname "$_cm_c")" && pwd -P)/clang.cfg" || return 1
  grep -qx -- '-fno-cxx-modules' "$_cm_cfg" 2>/dev/null || {
    echo "$1 reads no -fno-cxx-modules from $_cm_cfg: Objective-C++ with -fmodules needs clang22 22.1.8-mavericks.28 or newer, whose clang.cfg turns C++ modules off" >&2
    return 1
  }
}

# objc_caller_build <swiftc> <clang> <dir> <out-dir> <variant> -- builds an Objective-C program that calls a Swift
# library through the header swiftc generates for it: <dir>'s *.swift into <out-dir>/lib<Dir>.dylib (install name
# @rpath/lib<Dir>.dylib) and <out-dir>/include/<Dir>/<Dir>-Swift.h, module <Dir> (<dir>'s name), with <swiftc>'s
# own defaults; then <dir>/main.m, compiled by <clang> with -I <out-dir>/include, and linked with Cocoa against that
# library, into <out-dir>/objc_<Dir>-<variant>, whose rpaths are @loader_path/. (the library beside it) and then
# ${SWIFT_RUNTIME_PREFIX:-/usr/local/mavergreen/swift-runtime}/lib/swift. <swiftc> and <clang> are commands (a
# shell function will do) that take a compiler's arguments. <variant> says how main.m is compiled:
#   mrc, arc                    Objective-C, without and with -fobjc-arc
#   mrc-modules, arc-modules    the same with -fmodules (its cache in <out-dir>)
#   objcxx, objcxx-modules      Objective-C++ (MRC), main.m copied to <out-dir>/main.mm, and linked as C++
#                               (--driver-mode=g++); the second with -fmodules (below)
# platform: clang22's own clang.cfg passes -fno-cxx-modules, as Xcode 5's clang did for the 10.9 SDK, so C++
#           modules are off in every C++ and Objective-C++ unit: the driver drops -fmodules there, @import is
#           refused and #import stays textual. objcxx-modules is ObjC++ with -fmodules all the same, which must
#           build and run as objcxx does; a caller holds <clang> to that first (clang_cxx_modules_off).
# platform: 10.9's dyld expands @loader_path in an LC_RPATH only as a prefix, "@loader_path/": a bare @loader_path
#           rpath stays literal, and the library beside the program was "image not found".
objc_caller_build() {
  _oc_sc="$1" _oc_cc="$2" _oc_d="${3%/}" _oc_o="$4" _oc_v="$5"
  _oc_n="${_oc_d##*/}"
  case "$_oc_v" in
    mrc|arc|mrc-modules|arc-modules|objcxx|objcxx-modules) ;;
    *) echo "objc_caller_build: the variant is mrc, arc, mrc-modules, arc-modules, objcxx or objcxx-modules, not '$_oc_v'" >&2; return 2 ;;
  esac
  [ -f "$_oc_d/main.m" ] || { echo "objc_caller_build: no $_oc_d/main.m" >&2; return 1; }
  mkdir -p "$_oc_o/include/$_oc_n" || return 1
  # platform: swiftc's install name is otherwise the -o path as given, which dyld would look up from the cwd.
  "$_oc_sc" -emit-library -emit-module -module-name "$_oc_n" -emit-objc-header-path "$_oc_o/include/$_oc_n/$_oc_n-Swift.h" \
    -emit-module-path "$_oc_o/$_oc_n.swiftmodule" -Xlinker -install_name -Xlinker "@rpath/lib$_oc_n.dylib" \
    "$_oc_d"/*.swift -o "$_oc_o/lib$_oc_n.dylib" || { echo "objc_caller_build: lib$_oc_n.dylib did not build" >&2; return 1; }
  _oc_src="$_oc_d/main.m"
  set --
  case "$_oc_v" in arc*) set -- "$@" -fobjc-arc ;; esac
  case "$_oc_v" in *-modules) set -- "$@" -fmodules "-fmodules-cache-path=$_oc_o/module-cache" ;; esac
  case "$_oc_v" in
    objcxx*) cp "$_oc_d/main.m" "$_oc_o/main.mm" || return 1; _oc_src="$_oc_o/main.mm"; set -- "$@" -x objective-c++ ;;
  esac
  # platform: an Objective-C++ object needs the C++ runtime (__gxx_personality_v0), which clang links only as clang++.
  _oc_l=""; case "$_oc_v" in objcxx*) _oc_l=--driver-mode=g++ ;; esac
  "$_oc_cc" "$@" -I "$_oc_o/include" -c "$_oc_src" -o "$_oc_o/main-$_oc_v.o" &&
    "$_oc_cc" ${_oc_l:+"$_oc_l"} "$_oc_o/main-$_oc_v.o" -L "$_oc_o" -l"$_oc_n" -framework Cocoa -Wl,-rpath,@loader_path/. \
      "-Wl,-rpath,${SWIFT_RUNTIME_PREFIX:-/usr/local/mavergreen/swift-runtime}/lib/swift" -o "$_oc_o/objc_$_oc_n-$_oc_v" \
    || { echo "objc_caller_build: objc_$_oc_n-$_oc_v did not build" >&2; return 1; }
}

# toolchain_digest <toolchain-prefix> -- one line of `<path>=<sha256>` entries, one space apart, sorted by
# <path> (relative to the prefix), for every file under toolchain_stdlib_trees with lib/clang/<v>/lib: the
# stdlib's dylibs, the swiftmodules whose inlinable code lands in every program a toolchain builds, the shims,
# the API notes (Dispatch's, Foundation's, CoreGraphics' and AppKit's) and Recaulk's dispatch declarations (what the
# importer shows every program of Dispatch), Recaulk's recaulk-materialize, data and stamps, and modules.txt (every
# program's SDK view, and which overlay was compiled against which), the builtins archive, and Recaulk's archive (which the ld
# wrapper links into every program) with its notices and version. The two toolchain pkgs must carry them byte for
# byte: in CI build-cross builds them once and stages them in the cross toolchain, and build stages the
# cross pkg's copy in the native one, so a difference is a staging fault; each job digests what it
# staged, and collect compares the two. Fails, naming it, when an anchor is missing (the ten dylibs; Swift's,
# Darwin's, ObjectiveC's, Dispatch's, CoreFoundation's, CoreGraphics', Foundation's, AppKit's, _Concurrency's and
# _Builtin_float's swiftmodule; the shims' module.modulemap; the four API notes; Recaulk's dispatch.h for the
# importer; the SDK views' two stamps and modules.txt; the builtins archive; Recaulk's archive and notices), or a tree holds a link, a
# path with a space, or a file that cannot be hashed: two jobs that each printed nothing, or less than
# the whole trees, must never compare equal.
toolchain_digest() {
  _td_inc="$(clang_resource_include "$1")" || return 1
  _td_cl="lib/clang/$(basename "$(dirname "$_td_inc")")/lib"
  for _td_f in lib/swift/macosx/libswiftCore.dylib lib/swift/macosx/libswiftSwiftOnoneSupport.dylib \
               lib/swift/macosx/libswiftDarwin.dylib lib/swift/macosx/libswiftObjectiveC.dylib \
               lib/swift/macosx/libswiftDispatch.dylib lib/swift/macosx/libswift_Concurrency.dylib \
               lib/swift/macosx/libswiftCoreFoundation.dylib lib/swift/macosx/libswiftCoreGraphics.dylib \
               lib/swift/macosx/libswiftFoundation.dylib lib/swift/macosx/libswiftAppKit.dylib \
               lib/swift/macosx/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule lib/swift/apinotes/AppKit.apinotes \
               lib/swift/sdk-view/swift-appkit.stamp lib/swift/sdk-view/modules.txt \
               lib/swift/macosx/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule \
               lib/swift/macosx/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule lib/swift/shims/module.modulemap \
               lib/swift/apinotes/Dispatch.apinotes lib/swift/apinotes/Foundation.apinotes \
               lib/swift/apinotes/CoreGraphics.apinotes lib/swift/recaulk-importer/dispatch/dispatch.h \
               lib/swift/sdk-view/swift-foundation.stamp "$_td_cl/darwin/libclang_rt.osx.a" lib/recaulk/librecaulk.a lib/recaulk/notices.tsv; do
    [ -f "$1/$_td_f" ] || { echo "toolchain_digest: no $1/$_td_f" >&2; return 1; }
  done
  _td_list="$(cd "$1" && find $(toolchain_stdlib_trees "$_td_cl") ! -type d)" \
    || { echo "toolchain_digest: could not list $1's stdlib, shims, apinotes, importer, SDK view, builtins and Recaulk" >&2; return 1; }
  _td_list="$(printf '%s\n' "$_td_list" | LC_ALL=C sort)"
  _td_line=""
  while IFS= read -r _td_f; do
    case "$_td_f" in *[[:space:]]*) echo "toolchain_digest: '$1/$_td_f' holds a space" >&2; return 1 ;; esac
    if [ -L "$1/$_td_f" ] || [ ! -f "$1/$_td_f" ]; then
      echo "toolchain_digest: $1/$_td_f is not a plain file" >&2; return 1
    fi
    _td_s="$(shasum -a 256 < "$1/$_td_f" | awk '{ print $1 }')"
    [ "${#_td_s}" -eq 64 ] || { echo "toolchain_digest: could not hash $1/$_td_f" >&2; return 1; }
    _td_line="$_td_line${_td_line:+ }$_td_f=$_td_s"
  done <<EOF
$_td_list
EOF
  printf '%s\n' "$_td_line"
}

# toolchain_digest_whole <line> -- 0 when <line> is a whole toolchain_digest line: `lib/<path>=<sha256>`
# entries one space apart, holding each anchor; otherwise 1, saying why.
toolchain_digest_whole() {
  [ -n "$1" ] || { echo "toolchain_digest: the line is empty" >&2; return 1; }
  case "$1" in
    ' '*|*' '|*'  '*) echo "toolchain_digest: the line holds an empty entry" >&2; return 1 ;;
  esac
  _tw_core=""; _tw_onone=""; _tw_mod=""; _tw_map=""; _tw_rt=""; _tw_dar=""; _tw_objc=""; _tw_dmod=""; _tw_omod=""; _tw_disp=""; _tw_dimod=""; _tw_conc=""; _tw_cmod=""; _tw_bmod=""; _tw_rk=""; _tw_rkn=""; _tw_apn=""; _tw_imp=""; _tw_sv=""
  _tw_cf=""; _tw_cg=""; _tw_fd=""; _tw_cfmod=""; _tw_cgmod=""; _tw_fdmod=""; _tw_fdapn=""; _tw_cgapn=""
  _tw_ak=""; _tw_akmod=""; _tw_akapn=""; _tw_sva=""; _tw_svm=""
  while IFS= read -r _tw_e; do
    _tw_h="${_tw_e#*=}"
    case "$_tw_e" in lib/?*=*) _tw_ok=1 ;; *) _tw_ok="" ;; esac
    case "$_tw_h" in *[!0-9a-f]*) _tw_ok="" ;; esac
    [ "${#_tw_h}" -eq 64 ] || _tw_ok=""
    [ -n "$_tw_ok" ] || { echo "toolchain_digest: '$_tw_e' is not a lib/<path>=<sha256> entry" >&2; return 1; }
    case "${_tw_e%%=*}" in
      lib/swift/macosx/libswiftCore.dylib) _tw_core=1 ;;
      lib/swift/macosx/libswiftSwiftOnoneSupport.dylib) _tw_onone=1 ;;
      lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_mod=1 ;;
      lib/swift/macosx/libswiftDarwin.dylib) _tw_dar=1 ;;
      lib/swift/macosx/libswiftObjectiveC.dylib) _tw_objc=1 ;;
      lib/swift/macosx/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_dmod=1 ;;
      lib/swift/macosx/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_omod=1 ;;
      lib/swift/macosx/libswiftDispatch.dylib) _tw_disp=1 ;;
      lib/swift/macosx/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_dimod=1 ;;
      lib/swift/macosx/libswift_Concurrency.dylib) _tw_conc=1 ;;
      lib/swift/macosx/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_cmod=1 ;;
      lib/swift/macosx/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_bmod=1 ;;
      lib/swift/shims/module.modulemap) _tw_map=1 ;;
      lib/swift/apinotes/Dispatch.apinotes) _tw_apn=1 ;;
      lib/swift/macosx/libswiftCoreFoundation.dylib) _tw_cf=1 ;;
      lib/swift/macosx/libswiftCoreGraphics.dylib) _tw_cg=1 ;;
      lib/swift/macosx/libswiftFoundation.dylib) _tw_fd=1 ;;
      lib/swift/macosx/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_cfmod=1 ;;
      lib/swift/macosx/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_cgmod=1 ;;
      lib/swift/macosx/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_fdmod=1 ;;
      lib/swift/apinotes/Foundation.apinotes) _tw_fdapn=1 ;;
      lib/swift/apinotes/CoreGraphics.apinotes) _tw_cgapn=1 ;;
      lib/swift/macosx/libswiftAppKit.dylib) _tw_ak=1 ;;
      lib/swift/macosx/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule) _tw_akmod=1 ;;
      lib/swift/apinotes/AppKit.apinotes) _tw_akapn=1 ;;
      lib/swift/sdk-view/swift-appkit.stamp) _tw_sva=1 ;;
      lib/swift/sdk-view/modules.txt) _tw_svm=1 ;;
      lib/swift/recaulk-importer/dispatch/dispatch.h) _tw_imp=1 ;;
      lib/swift/sdk-view/swift-foundation.stamp) _tw_sv=1 ;;
      lib/clang/*/lib/darwin/libclang_rt.osx.a) _tw_rt=1 ;;
      lib/recaulk/librecaulk.a) _tw_rk=1 ;;
      lib/recaulk/notices.tsv) _tw_rkn=1 ;;
    esac
  done <<EOF
$(printf '%s\n' "$1" | tr ' ' '\n')
EOF
  _tw_miss=""
  [ -n "$_tw_core" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftCore.dylib"
  [ -n "$_tw_onone" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftSwiftOnoneSupport.dylib"
  [ -n "$_tw_mod" ] || _tw_miss="$_tw_miss lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_dar" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftDarwin.dylib"
  [ -n "$_tw_objc" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftObjectiveC.dylib"
  [ -n "$_tw_dmod" ] || _tw_miss="$_tw_miss lib/swift/macosx/Darwin.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_omod" ] || _tw_miss="$_tw_miss lib/swift/macosx/ObjectiveC.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_disp" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftDispatch.dylib"
  [ -n "$_tw_dimod" ] || _tw_miss="$_tw_miss lib/swift/macosx/Dispatch.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_conc" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswift_Concurrency.dylib"
  [ -n "$_tw_cmod" ] || _tw_miss="$_tw_miss lib/swift/macosx/_Concurrency.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_bmod" ] || _tw_miss="$_tw_miss lib/swift/macosx/_Builtin_float.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_map" ] || _tw_miss="$_tw_miss lib/swift/shims/module.modulemap"
  [ -n "$_tw_apn" ] || _tw_miss="$_tw_miss lib/swift/apinotes/Dispatch.apinotes"
  [ -n "$_tw_cf" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftCoreFoundation.dylib"
  [ -n "$_tw_cg" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftCoreGraphics.dylib"
  [ -n "$_tw_fd" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftFoundation.dylib"
  [ -n "$_tw_cfmod" ] || _tw_miss="$_tw_miss lib/swift/macosx/CoreFoundation.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_cgmod" ] || _tw_miss="$_tw_miss lib/swift/macosx/CoreGraphics.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_fdmod" ] || _tw_miss="$_tw_miss lib/swift/macosx/Foundation.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_fdapn" ] || _tw_miss="$_tw_miss lib/swift/apinotes/Foundation.apinotes"
  [ -n "$_tw_cgapn" ] || _tw_miss="$_tw_miss lib/swift/apinotes/CoreGraphics.apinotes"
  [ -n "$_tw_ak" ] || _tw_miss="$_tw_miss lib/swift/macosx/libswiftAppKit.dylib"
  [ -n "$_tw_akmod" ] || _tw_miss="$_tw_miss lib/swift/macosx/AppKit.swiftmodule/x86_64-apple-macos.swiftmodule"
  [ -n "$_tw_akapn" ] || _tw_miss="$_tw_miss lib/swift/apinotes/AppKit.apinotes"
  [ -n "$_tw_sva" ] || _tw_miss="$_tw_miss lib/swift/sdk-view/swift-appkit.stamp"
  [ -n "$_tw_svm" ] || _tw_miss="$_tw_miss lib/swift/sdk-view/modules.txt"
  [ -n "$_tw_imp" ] || _tw_miss="$_tw_miss lib/swift/recaulk-importer/dispatch/dispatch.h"
  [ -n "$_tw_sv" ] || _tw_miss="$_tw_miss lib/swift/sdk-view/swift-foundation.stamp"
  [ -n "$_tw_rt" ] || _tw_miss="$_tw_miss lib/clang/<v>/lib/darwin/libclang_rt.osx.a"
  [ -n "$_tw_rk" ] || _tw_miss="$_tw_miss lib/recaulk/librecaulk.a"
  [ -n "$_tw_rkn" ] || _tw_miss="$_tw_miss lib/recaulk/notices.tsv"
  [ -z "$_tw_miss" ] || { echo "toolchain_digest: the line has no entry for:$_tw_miss" >&2; return 1; }
}

# toolchain_digests_agree <digest> <digest> -- 0 when two toolchain_digest lines are the same whole line;
# otherwise 1, saying why, and listing the entries that differ (`<` only in the first, `>` only in the
# second). An empty or partial line never agrees, not even with itself.
toolchain_digests_agree() {
  toolchain_digest_whole "$1" || { echo "toolchain_digests_agree: the first line is not a whole toolchain_digest line" >&2; return 1; }
  toolchain_digest_whole "$2" || { echo "toolchain_digests_agree: the second line is not a whole toolchain_digest line" >&2; return 1; }
  [ "$1" != "$2" ] || return 0
  echo "toolchain_digests_agree: they differ:" >&2
  awk -v a="$1" -v b="$2" 'BEGIN {
    n = split(a, x, " "); for (i = 1; i <= n; i++) inA[x[i]] = 1
    m = split(b, y, " "); for (i = 1; i <= m; i++) inB[y[i]] = 1
    for (i = 1; i <= n; i++) if (!(x[i] in inB)) print "  < " x[i]
    for (i = 1; i <= m; i++) if (!(y[i] in inA)) print "  > " y[i]
  }' >&2
  return 1
}

# clang22_prefix cross|native <repo> -- prints the prefix of the mavericks-clang-22 that compiles the
# 10.9-hosted toolchain and compiler-rt's builtins in that mode: cross, the CROSS toolchain
# <repo>/fetch-clang22.sh pins (pins.env's CLANG22_VERSION); native, the installed native one,
# ${CLANG22_PREFIX:-/usr/local/mavergreen/clang22}. Fails, naming it, when one of the tools both modes
# take from it is not there: clang, clang++ and ld64.lld, and llvm-ar, llvm-ranlib, llvm-libtool-darwin,
# llvm-lipo and llvm-nm -- one archiver, one indexer and one reader on both hosts, so the archives the
# build makes, and what links them, are the same bytes on both -- and llvm-otool
# and llvm-strings, the readers the build's checks run in place of the Command Line Tools' (T5a). On
# Linux, modern mode's clang22 is its Linux archive (fetch-clang22.sh), which the list below fits.
clang22_prefix() {
  case "$1" in
    cross) _cp="$(sh "$2/fetch-clang22.sh")" || { echo "clang22_prefix: $2/fetch-clang22.sh failed" >&2; return 1; } ;;
    native) _cp="${CLANG22_PREFIX:-/usr/local/mavergreen/clang22}" ;;
    *) echo "clang22_prefix: the mode is cross or native, not '$1'" >&2; return 2 ;;
  esac
  _ct_all="clang clang++ ld64.lld llvm-ar llvm-ranlib llvm-lipo llvm-nm llvm-otool llvm-strings"
  case "$(uname -s)" in
    # platform: clang22's Linux archive ships no llvm-libtool-darwin (shipyard asked clang-22 to add it,
    #           2026-11-22); build-builtins.sh archives with llvm-ar there, whose archives are
    #           llvm-libtool-darwin's bytes.
    Linux) ;;
    *) _ct_all="$_ct_all llvm-libtool-darwin" ;;
  esac
  for _ct in $_ct_all; do
    [ -x "$_cp/bin/$_ct" ] || { echo "clang22_prefix: no $_cp/bin/$_ct (mavericks-clang-22's $1 package provides it)" >&2; return 1; }
  done
  printf '%s\n' "$_cp"
}

# apple_probe_answers <clang22-bin> -- prints, space-separated (no spaces inside), the answers to the Apple
# probes CMake runs in every configure, which would otherwise ask xcrun or run a Command Line Tools name:
# OS X 10.9 has neither once the Command Line Tools are gone (T5a, D1). Every configure that compiles with
# mavericks-clang-22 passes them, in both modes (D7); modern mode's Apple-clang configures (build-llvm.sh's
# llvm-build, the arm64 host, the native helpers) keep asking Xcode, as they always have. None of the
# answers reaches a byte the builds ship (T5a Task 12b measured both hosts):
#   CMAKE_TAPI       the tool CMake makes .tbd text stubs with; no target here makes one, and /usr/bin/false
#                    would fail one loudly (CMakeFindBinUtils asks `xcrun --find tapi` without it)
#   CMAKE_STRIP      what `cmake --install --strip` would run; nothing here strips (CMake runs `strip -u -r`
#                    at generate time to learn its flavour, and found the Command Line Tools' strip on PATH)
#   LD64_EXECUTABLE  LLVM only prints it (config-ix.cmake asks `xcrun -find ld-classic`, then `ld`, without it)
apple_probe_answers() {
  printf '%s\n' "-DCMAKE_TAPI=/usr/bin/false -DCMAKE_STRIP=$1/llvm-strip -DLD64_EXECUTABLE=/usr/bin/false"
}

# HOST_LINK_VERSION -- the linker version every clang configure names (build-toolchain.sh's, and build-llvm.sh's
# natively): clang's CMake otherwise runs CMAKE_LINKER's -v for it, and its Darwin driver picks some of the
# flags it passes a linker by that version. 241.9 is OS X 10.9's own ld64: a newer version makes clang pass
# flags 10.9's ld refuses.
HOST_LINK_VERSION=241.9

# sdk109_stubs -- prints the pinned MacOSX10.9.sdk exactly as its tarball holds it, its libraries the
# original MH_DYLIB_STUB files, fetched and verified with shipyard's own pin (sdk-pins.sh) and fetcher
# (mavericks_fetch.sh) into the stubs/ dir of fetch_sdk.sh's cache (MAVERICKS_SDK_CACHE). fetch_sdk.sh
# converts those stubs to .tbd wherever tapi exists, which is every modern Mac and never OS X 10.9, and lld
# orders a .tbd's exports by name but a stub's in trie order, so a toolchain linked on each differed in
# its symbol table: both hosts link the toolchain against these. The
# tarball fetch_sdk.sh already cached is reused. Needs $SHIPYARD (msc.sh).
sdk109_stubs() {
  _ss_cache="${MAVERICKS_SDK_CACHE:-$HOME/Library/Caches/mavericks-sdk}"
  { . "$SHIPYARD/mavericks_fetch.sh" && . "$SHIPYARD/sdk-pins.sh"; } || {
    echo "sdk109_stubs: cannot source mavericks_fetch.sh and sdk-pins.sh from $SHIPYARD" >&2; return 1; }
  _ss_pin="$(shipyard_sdk_pin x86_64)" || { echo "sdk109_stubs: shipyard pins no x86_64 SDK" >&2; return 1; }
  # shellcheck disable=SC2086  # the pin is four space-free words by construction (sdk-pins.sh)
  set -- $_ss_pin
  _ss_dir="$_ss_cache/stubs"
  if [ ! -d "$_ss_dir/$4/usr/lib" ]; then
    mkdir -p "$_ss_dir" || return 1
    if [ ! -f "$_ss_dir/$3" ] && [ -f "$_ss_cache/$3" ]; then cp "$_ss_cache/$3" "$_ss_dir/$3" || return 1; fi
    shipyard_fetch_pinned "$1" "$2" "$_ss_dir" "$3" || { echo "sdk109_stubs: could not fetch and verify $3" >&2; return 1; }
  fi
  [ -d "$_ss_dir/$4/usr/lib" ] || { echo "sdk109_stubs: $_ss_dir/$4 has no usr/lib" >&2; return 1; }
  printf '%s\n' "$_ss_dir/$4"
}

# macho_version <macho> -- `<minOS> <SDK>` as <macho> records them, from ${OTOOL:-otool}'s
# LC_VERSION_MIN_MACOSX or LC_BUILD_VERSION, on every host; an SDK of 0 is `n/a`, as otool prints it.
# Never dyld_info, whatever $DYLDINFO says: dyld_info -platform prints the minOS in the SDK column when
# the SDK is 0, so a program linked with no SDK version read as recording SDK 10.9 (every swiftc-linked
# program did, and CI's checks passed it). Prints nothing when the file records neither; fails when the
# reader fails. The one parser: macho_minos is its first word.
macho_version() {
  _mv="$("${OTOOL:-otool}" -l "$1")" || return 1
  # platform: Apple's otool prints LC_BUILD_VERSION's minos before its sdk, clang22's llvm-otool the
  #           sdk first (and a header table before the load commands); a tool's own "version" line in
  #           LC_BUILD_VERSION is the linker's, not the minOS.
  printf '%s\n' "$_mv" | awk '$1 == "cmd" { c = $2; v = ""; s = "" }
    c == "LC_VERSION_MIN_MACOSX" && $1 == "version" { v = $2 }
    c == "LC_BUILD_VERSION" && $1 == "minos" { v = $2 }
    (c == "LC_VERSION_MIN_MACOSX" || c == "LC_BUILD_VERSION") && $1 == "sdk" { s = $2 }
    v != "" && s != "" { print v, s; exit }'
}

# macho_rpaths <macho> -- each LC_RPATH <macho> records, one per line, in order: dyld_info when $DYLDINFO
# names it, else ${OTOOL:-otool}. Fails when the reader fails.
macho_rpaths() {
  if [ -n "${DYLDINFO:-}" ]; then
    _mr="$("$DYLDINFO" -rpaths "$1")" || return 1
    printf '%s\n' "$_mr" | awk 'NR > 2 { print $1 }'
  else
    _mr="$("${OTOOL:-otool}" -l "$1")" || return 1
    printf '%s\n' "$_mr" | awk '$1 == "cmd" { c = $2 } c == "LC_RPATH" && $1 == "path" { print $2 }'
  fi
}

# spec: INGREDIENTS.md "One C++ runtime" -- the runtime's C++ dylibs load libcxx22's libc++ as
#       @rpath/libc++.1.dylib (its install name from 22.1.8-mavericks.28), through one LC_RPATH: the installed
#       /usr/local/mavergreen/libcxx22/lib, reached from the dylib's own install location. The runtime pkg's
#       sit in swift-runtime/lib/swift, the toolchains' copies one directory deeper, in
#       swift-toolchain[-cross]/lib/swift/macosx, so the two copies differ in that one string. Each climbs
#       to local/ and names mavergreen/libcxx22/lib from there, so both load commands are 64 bytes and
#       the toolchain's copy is the runtime's with that one field rewritten in place (libcxx_rpath_retarget).
LIBCXX_RPATH_RUNTIME='@loader_path/../../../../mavergreen/libcxx22/lib'
LIBCXX_RPATH_TOOLCHAIN='@loader_path/../../../../../mavergreen/libcxx22/lib'

# libcxx_link_check <dylib> <rpath> -- fails, saying why on stderr, when <dylib> names libcxx22 by any
# absolute path; and, when <rpath> is not empty, when it does not link @rpath/libc++.1.dylib or its
# LC_RPATHs are not exactly <rpath>. Reads with ${OTOOL:-otool} and macho_rpaths ($DYLDINFO).
libcxx_link_check() {
  [ -f "$1" ] || { echo "libcxx_link_check: no such file: $1" >&2; return 1; }
  _lc_deps="$("${OTOOL:-otool}" -L "$1" | sed 1d | sed 's/^[[:space:]]*//; s/ (compatibility.*//')" \
    || { echo "libcxx_link_check: could not list $1's libraries" >&2; return 1; }
  if printf '%s\n' "$_lc_deps" | grep -q '^/.*/libcxx22/'; then
    printf '%s\n' "$_lc_deps" >&2; echo "libcxx_link_check: $1 names libcxx22 by an absolute path (listed above)" >&2; return 1
  fi
  [ -n "$2" ] || return 0
  printf '%s\n' "$_lc_deps" | grep -qx '@rpath/libc++\.1\.dylib' \
    || { printf '%s\n' "$_lc_deps" >&2; echo "libcxx_link_check: $1 does not link @rpath/libc++.1.dylib (listed above)" >&2; return 1; }
  _lc_rp="$(macho_rpaths "$1")" || { echo "libcxx_link_check: could not read $1's rpaths" >&2; return 1; }
  [ "$_lc_rp" = "$2" ] \
    || { echo "libcxx_link_check: $1 has rpaths [$(printf '%s' "$_lc_rp" | tr '\n' ' ')], not [$2]" >&2; return 1; }
}

# libcxx_rpath_retarget <dylib> -- when <dylib>'s one LC_RPATH is the runtime's (LIBCXX_RPATH_RUNTIME),
# rewrites it to the toolchain's (LIBCXX_RPATH_TOOLCHAIN), in place; any other dylib is left as it is.
# platform: an x86_64 Mach-O load command, rewritten by ${PERL:-perl} (10.9 has /usr/bin/perl, and no
#           install_name_tool without the Command Line Tools). The two paths fill the same 64-byte
#           command, so nothing else moves: these are the bytes cctools' install_name_tool -rpath writes,
#           where mavericks-clang-22's llvm-install-name-tool rebuilds the whole string table.
libcxx_rpath_retarget() {
  _lr="$(macho_rpaths "$1")" || { echo "libcxx_rpath_retarget: could not read $1's rpaths" >&2; return 1; }
  [ "$_lr" = "$LIBCXX_RPATH_RUNTIME" ] || return 0
  "${PERL:-perl}" -e '
    my ($f, $old, $new) = @ARGV;
    sub cmd { my ($p) = @_; my $n = (12 + length($p) + 1 + 7) & ~7; return pack("VVV", 0x8000001c, $n, 12) . $p . ("\0" x ($n - 12 - length($p))); }
    my ($o, $n) = (cmd($old), cmd($new));
    length($o) == length($n) or die "the two rpaths need load commands of one size, not " . length($o) . " and " . length($n) . "\n";
    open(my $fh, "+<:raw", $f) or die "cannot open: $!\n";
    my $b = do { local $/; <$fh> };
    unpack("V", $b) == 0xfeedfacf or die "not a 64-bit little-endian Mach-O\n";
    my $end = 32 + unpack("V", substr($b, 20, 4));
    my ($at, $i, $count) = (-1, 0, 0);
    while (($i = index($b, $o, $i)) >= 0) { if ($i < $end) { $at = $i; $count++; } $i++; }
    $count == 1 or die "found the runtime rpath command $count times among the load commands\n";
    seek($fh, $at, 0) or die "cannot seek: $!\n"; print $fh $n or die "cannot write: $!\n"; close($fh) or die "cannot write: $!\n";
  ' "$1" "$LIBCXX_RPATH_RUNTIME" "$LIBCXX_RPATH_TOOLCHAIN" \
    || { echo "libcxx_rpath_retarget: could not rewrite $1's rpath" >&2; return 1; }
}

# host_swiftc_stamp <toolchain-prefix> -- four lines: `prefix <toolchain-prefix>` (CMake knows the host
# swiftc by its path), then `<role> <sha256>` for what a toolchain built with that host swiftc compiles
# its Swift half with and against: the host's swift-frontend, and the Swift.swiftmodule and
# libswiftCore.dylib in its lib/swift/macosx (the stdlib's inlinable code lands in the Swift half, and
# HOSTTOOLS links against that dylib). Fails, naming it, when one is missing.
host_swiftc_stamp() {
  printf 'prefix %s\n' "$1"
  for _hw_r in swift-frontend:bin/swift-frontend \
               swiftmodule:lib/swift/macosx/Swift.swiftmodule/x86_64-apple-macos.swiftmodule \
               libswiftCore:lib/swift/macosx/libswiftCore.dylib; do
    _hw_f="$1/${_hw_r#*:}"
    [ -f "$_hw_f" ] || { echo "host_swiftc_stamp: no $_hw_f -- is a Swift toolchain at $1?" >&2; return 1; }
    _hw_s="$(shasum -a 256 < "$_hw_f" | awk '{ print $1 }')"
    [ "${#_hw_s}" -eq 64 ] || { echo "host_swiftc_stamp: could not hash $_hw_f" >&2; return 1; }
    printf '%s %s\n' "${_hw_r%%:*}" "$_hw_s"
  done
}

# swift_half_reset <swift-build-dir> <stamp> -- leaves a configured <dir> as it is when its
# mavergreen-host.stamp holds exactly <stamp> (host_swiftc_stamp's); otherwise removes CMake's cache
# (CMakeCache.txt and CMakeFiles/) and the Swift half's objects (SwiftCompilerSources/*.o), saying so,
# and keeps the rest: the C++ half does not depend on the host swiftc. CMake, seeing CMAKE_Swift_COMPILER
# change to another path, drops its cache itself and reconfigures WITHOUT the command line's -D options
# (T4 spike blocker 2), and ninja sees a compiler only by its path, which a toolchain updated in place
# keeps. An empty <stamp> is refused: it would equal the empty read of a missing stamp. The caller writes
# <stamp> there once it has configured <dir>.
swift_half_reset() {
  [ -n "$2" ] || { echo "swift_half_reset: an empty stamp for $1" >&2; return 1; }
  [ -f "$1/CMakeCache.txt" ] || return 0
  if [ "$(cat "$1/mavergreen-host.stamp" 2>/dev/null)" = "$2" ]; then return 0; fi
  echo "    $1: its host swiftc changed, or went unrecorded: configuring it afresh, and recompiling the Swift half"
  rm -rf "$1/CMakeCache.txt" "$1/CMakeFiles" "$1/mavergreen-host.stamp" && rm -f "$1"/SwiftCompilerSources/*.o
}

# stdlib_layout <lib/swift dir> -- `build` when <dir> is a stdlib build's lib/swift (build.sh's
# stdlib-build: the two dylibs in macosx/x86_64/), `toolchain` when it is a staged toolchain's (the two
# dylibs in macosx/); both hold macosx/Swift.swiftmodule, macosx/SwiftOnoneSupport.swiftmodule,
# macosx/layouts-x86_64.yaml and shims/. Fails, naming what is missing, for anything else.
stdlib_layout() {
  for _sl_f in macosx/Swift.swiftmodule macosx/SwiftOnoneSupport.swiftmodule macosx/layouts-x86_64.yaml shims; do
    [ -e "$1/$_sl_f" ] || { echo "stdlib_layout: $1 has no $_sl_f" >&2; return 1; }
  done
  if [ -f "$1/macosx/x86_64/libswiftCore.dylib" ] && [ -f "$1/macosx/x86_64/libswiftSwiftOnoneSupport.dylib" ]; then
    echo build
  elif [ -f "$1/macosx/libswiftCore.dylib" ] && [ -f "$1/macosx/libswiftSwiftOnoneSupport.dylib" ]; then
    echo toolchain
  else
    echo "stdlib_layout: $1 holds libswiftCore.dylib and libswiftSwiftOnoneSupport.dylib in neither macosx/x86_64/ (a stdlib build) nor macosx/ (a toolchain)" >&2
    return 1
  fi
}

# toolchain_stdlib_trees [<clang-lib-dir>...] -- the trees, relative to a toolchain prefix, that a
# toolchain's build makes alike wherever it runs and that two toolchain pkgs must carry byte for byte, one
# per line: lib/swift/macosx and lib/swift/shims (the stdlib), lib/swift/apinotes and lib/swift/recaulk-importer
# (Dispatch.apinotes and Recaulk's dispatch declarations, which the importer reads for every program that imports
# Dispatch), lib/swift/sdk-view (Recaulk's recaulk-materialize, its recipes and profiles, the stamps and
# modules.txt, with which swiftc makes every program's SDK view), lib/recaulk (Recaulk's archive, which every program links), then each <clang-lib-dir> given (the
# builtins archive's lib/clang/<v>/lib, which the caller names: toolchain_digest the one its resource dir
# is, toolchain_release_files every one there is). One definition for both, so what is digested and what
# is compared cannot drift apart.
toolchain_stdlib_trees() {
  printf '%s\n' lib/swift/macosx lib/swift/shims lib/swift/apinotes lib/swift/recaulk-importer lib/swift/sdk-view lib/recaulk
  for _ts_c in "$@"; do printf '%s\n' "$_ts_c"; done
}

# toolchain_release_files <toolchain-prefix> -- the files of a Swift toolchain prefix that its build makes,
# one relative path per line, sorted: bin/swift-frontend, bin/clang and bin/ld64.lld, and every file under
# toolchain_stdlib_trees (the stdlib, the importer's apinotes and Recaulk declarations, the SDK-view stamps,
# Recaulk's archive, the builtins archive) and share/swift (the helpers' outputs). The
# rest of a prefix (the wrappers, the docs, shipyard's SDK fetcher, clang's headers) is copied from a
# checkout or the installed shipyard.
toolchain_release_files() {
  ( cd "$1" || exit 1
    for _rf in bin/swift-frontend bin/clang bin/ld64.lld; do if [ -f "$_rf" ]; then echo "$_rf"; fi; done
    # shellcheck disable=SC2046  # trees hold no space: the glob's matches are lib/clang/<version>/lib
    for _rd in $(toolchain_stdlib_trees lib/clang/*/lib) share/swift; do
      if [ -d "$_rd" ]; then find "$_rd" -type f; fi
    done ) | LC_ALL=C sort
}

# toolchain_cmp <prefix> <prefix> -- 0 when two Swift toolchain prefixes hold the same
# toolchain_release_files, byte for byte (cmp), and prints `same: <n> files`; otherwise 1, listing each
# file that differs (`differ: <path>`) or that only one prefix holds (`only in <prefix>: <path>`). Fails
# too, saying so, when either prefix has no bin/swift-frontend: two empty lists must never compare equal.
toolchain_cmp() {
  for _tc_p in "$1" "$2"; do
    [ -f "$_tc_p/bin/swift-frontend" ] || { echo "toolchain_cmp: $_tc_p has no bin/swift-frontend" >&2; return 1; }
  done
  _tc_all="$( { toolchain_release_files "$1"; toolchain_release_files "$2"; } | LC_ALL=C sort -u)"
  _tc_rc=0; _tc_n=0
  while IFS= read -r _tc_f; do
    if [ ! -f "$1/$_tc_f" ]; then echo "only in $2: $_tc_f"; _tc_rc=1
    elif [ ! -f "$2/$_tc_f" ]; then echo "only in $1: $_tc_f"; _tc_rc=1
    elif cmp -s "$1/$_tc_f" "$2/$_tc_f"; then _tc_n=$((_tc_n + 1))
    else echo "differ: $_tc_f"; _tc_rc=1
    fi
  done <<TCEOF
$_tc_all
TCEOF
  if [ "$_tc_rc" -eq 0 ]; then echo "same: $_tc_n files"; fi
  return "$_tc_rc"
}

# pkg_extract_product <pkg> <product> <dir> -- extracts, into <dir> (replaced), the payload of the one
# component of the product archive <pkg> that installs /usr/local/mavergreen/<product>, and prints that
# prefix, <dir>/usr/local/mavergreen/<product>; the rest of the payload (an updater under Library/, the
# family's base component) is left out. shipyard's stevedore (fetch_stevedore.sh) expands the archive and
# gzip and cpio unpack each payload, as shipyard's fetch_product_pkg.sh does, so it runs on a modern Mac,
# on OS X 10.9 and on Linux alike. Needs $SHIPYARD (msc.sh). Fails when no component installs that
# prefix, or more than one does, or a component carries an AppleDouble ._* member. <dir> is rm -rf'd first, so it is refused when relative, when it is
# $HOME, and when scripts/outdir.sh's refuse_root_outdir (which the caller has sourced) refuses it: / by
# any name.
pkg_extract_product() {
  case "$3" in /*) ;; *) echo "pkg_extract_product: '$3' is not an absolute path" >&2; return 1 ;; esac
  command -v refuse_root_outdir > /dev/null 2>&1 \
    || { echo "pkg_extract_product: source scripts/outdir.sh first (refuse_root_outdir guards the rm -rf of $3)" >&2; return 1; }
  [ -n "${SHIPYARD:-}" ] && [ -f "$SHIPYARD/fetch_stevedore.sh" ] \
    || { echo "pkg_extract_product: source msc.sh first (shipyard's fetch_stevedore.sh gives the stevedore that reads $1)" >&2; return 1; }
  ( refuse_root_outdir pkg_extract_product "$3" ) || return 1
  if [ -d "$3" ] && [ "$(CDPATH='' cd -P -- "$3" && pwd -P)" = "$(CDPATH='' cd -P -- "$HOME" && pwd -P)" ]; then
    echo "pkg_extract_product: refusing out-dir '$3' (it is \$HOME)" >&2; return 1
  fi
  [ -f "$1" ] || { echo "pkg_extract_product: no $1" >&2; return 1; }
  _pe_sd="$(sh "$SHIPYARD/fetch_stevedore.sh")" || { echo "pkg_extract_product: shipyard's fetch_stevedore.sh gave no stevedore" >&2; return 1; }
  rm -rf "$3" "$3.x" && mkdir -p "$3/usr/local/mavergreen" "$3.x" || return 1
  "$_pe_sd" expand "$1" "$3.x/pkg" >&2 || { echo "pkg_extract_product: stevedore could not expand $1" >&2; return 1; }
  _pe_n=0; _pe_hit=""
  for _pe_p in "$3.x"/pkg/*/Payload "$3.x"/pkg/Payload; do
    [ -f "$_pe_p" ] || continue
    _pe_n=$((_pe_n + 1)); _pe_t="$3.x/c$_pe_n"
    mkdir -p "$_pe_t" && ( cd "$_pe_t" && gzip -dc "$_pe_p" | cpio -id --quiet ) \
      || { echo "pkg_extract_product: could not extract $_pe_p" >&2; return 1; }
    # platform: pkgbuild on a macOS 27 host writes AppleDouble ._* members for files carrying
    #           com.apple.provenance; ditto folded them into xattrs, cpio writes them as files.
    _pe_ad="$(find "$_pe_t" -name '._*' | head -1)"; [ -z "$_pe_ad" ] || { echo "pkg_extract_product: $1 carries AppleDouble member ${_pe_ad#$_pe_t/} (Apple's packager on a macOS 27 host wrote it); build it with stevedore" >&2; return 1; }
    if [ -d "$_pe_t/usr/local/mavergreen/$2" ]; then
      [ -z "$_pe_hit" ] || { echo "pkg_extract_product: more than one component of $1 installs /usr/local/mavergreen/$2" >&2; return 1; }
      _pe_hit="$_pe_t"
    fi
  done
  [ -n "$_pe_hit" ] || { echo "pkg_extract_product: no component of $1 installs /usr/local/mavergreen/$2" >&2; return 1; }
  mv "$_pe_hit/usr/local/mavergreen/$2" "$3/usr/local/mavergreen/$2" && rm -rf "$3.x" || return 1
  printf '%s\n' "$3/usr/local/mavergreen/$2"
}

# export_source_date_epoch <repo> -- exports SOURCE_DATE_EPOCH, the pkg's file times in shipyard's pkg seams,
# as <repo>'s last commit time unless it is already set. The seams fall back to `git log` in their caller's
# working directory, so packaging from outside the checkout would find no history; this reads <repo>'s own.
# Without git (OS X 10.9 without the Command Line Tools) it exports nothing, and the seams ask for one.
export_source_date_epoch() {
  [ -n "${SOURCE_DATE_EPOCH:-}" ] || SOURCE_DATE_EPOCH="$(git -C "$1" log -1 --format=%ct 2>/dev/null)" || :
  [ -z "${SOURCE_DATE_EPOCH:-}" ] || export SOURCE_DATE_EPOCH
}
