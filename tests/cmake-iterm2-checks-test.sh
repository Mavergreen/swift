#!/bin/sh
# platform: macOS-only -- nib-classes.cmake reads a nib with plutil
# usage: sh tests/cmake-iterm2-checks-test.sh
#   The iTerm2 fixture's own checks (tests/cmake/iterm2), each run alone through `cmake -P` on made-up inputs, so a
#   check that never fails is caught: checks.cmake's check_listed passes a project whose phases list exactly the
#   given files and fails one that lists another; check_no_stale fails a target given a .swift from the stale
#   directory and passes one without; nib-classes.cmake passes when every class a nib names (an NSClassSwapper's) is
#   one `otool -o` prints at a class's 21 spaces, and fails, naming it, when one is not; load-commands.cmake passes
#   a binary whose AppKit load command is LC_LOAD_DYLIB and whose weak AppKit imports the allowlist names, and fails
#   one loading AppKit with LC_LOAD_WEAK_DYLIB, one loading no AppKit, and one importing an unlisted symbol weakly.
#   Exit 0 PASS, 1 FAIL, 77 when there is no shipyard-cmake or plutil.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
D="$REPO/tests/cmake/iterm2"
command -v shipyard-cmake >/dev/null 2>&1 || { echo "no shipyard-cmake -- skipping"; exit 77; }
command -v plutil >/dev/null 2>&1 || { echo "no plutil -- skipping"; exit 77; }
T="$(mktemp -d "${TMPDIR:-/tmp}/cmake-iterm2-checks-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
# passes <what> <cmake -P args...> / fails <what> <expected message> <cmake -P args...>
passes() { w="$1"; shift; shipyard-cmake "$@" > "$T/out" 2>&1 || fail "$w: refused: $(cat "$T/out")"; }
fails() {
  w="$1"; m="$2"; shift 2
  if shipyard-cmake "$@" > "$T/out" 2>&1; then fail "$w: accepted"; fi
  tr '\n' ' ' < "$T/out" | grep -qF -- "$m" || fail "$w: did not say '$m': $(cat "$T/out")"
  echo "  refused $w"
}

echo "-- checks.cmake: check_listed and check_no_stale"
mkdir -p "$T/P.xcodeproj"
cat > "$T/P.xcodeproj/project.pbxproj" <<'PBX'
		A1 /* A.swift in Sources */ = {isa = PBXBuildFile; fileRef = B1 /* A.swift */; };
		A2 /* B.nib in Resources */ = {isa = PBXBuildFile; fileRef = B2 /* B.nib */; };
PBX
passes "check_listed, the same files" -P "$(printf 'include("%s/checks.cmake")\ncheck_listed("%s/P.xcodeproj" x/A.swift y/B.nib)\n' "$D" "$T" > "$T/c1.cmake"; echo "$T/c1.cmake")"
fails "check_listed, another file" "sources and resources phases list [A.swift;B.nib], not [A.swift;C.swift]" \
  -P "$(printf 'include("%s/checks.cmake")\ncheck_listed("%s/P.xcodeproj" x/A.swift x/C.swift)\n' "$D" "$T" > "$T/c2.cmake"; echo "$T/c2.cmake")"
passes "check_no_stale, no stale copy" -P "$(printf 'include("%s/checks.cmake")\ncheck_no_stale(t /s /s/V/A.swift /s/x.h)\n' "$D" > "$T/c3.cmake"; echo "$T/c3.cmake")"
fails "check_no_stale, a stale copy" "t would compile the stale copy /s/A.swift" \
  -P "$(printf 'include("%s/checks.cmake")\ncheck_no_stale(t /s /s/V/A.swift /s/A.swift)\n' "$D" > "$T/c4.cmake"; echo "$T/c4.cmake")"

echo "-- nib-classes.cmake: an NSClassSwapper's class, defined and not"
cat > "$T/nib.xml" <<'NIB'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>$archiver</key>
	<string>NSKeyedArchiver</string>
	<key>$objects</key>
	<array>
		<string>$null</string>
		<dict>
			<key>$class</key>
			<dict>
				<key>CF$UID</key>
				<integer>4</integer>
			</dict>
			<key>NSClassName</key>
			<dict>
				<key>CF$UID</key>
				<integer>2</integer>
			</dict>
			<key>NSOriginalClassName</key>
			<dict>
				<key>CF$UID</key>
				<integer>3</integer>
			</dict>
		</dict>
		<string>_TtC3Mod7MyTable</string>
		<string>NSTableView</string>
		<dict>
			<key>$classname</key>
			<string>NSClassSwapper</string>
		</dict>
	</array>
	<key>$top</key>
	<dict/>
	<key>$version</key>
	<integer>100000</integer>
</dict>
</plist>
NIB
plutil -convert binary1 -o "$T/keyedobjects.nib" "$T/nib.xml"
: > "$T/fw"
# otool -o: <name> at a class_ro_t's 21 spaces, and a method's name, tab-indented, which must not count.
printf '#!/bin/sh\nprintf "data\\n                     name 0x1000 %%s\\n\\t\\tname 0x2000 _TtC3Mod7MyTable\\n" "$NAME"\n' > "$T/otool-o"
chmod +x "$T/otool-o"
NAME=_TtC3Mod7MyTable passes "nib-classes, the class defined" "-DNIBS=$T/keyedobjects.nib" "-DFRAMEWORKS=$T/fw" "-DOTOOL=$T/otool-o" \
  "-DAWK=$D/nib-classes.awk" "-DOUT=$T/nib.ok" -P "$D/nib-classes.cmake"
grep -qx '_TtC3Mod7MyTable' "$T/nib.ok" || fail "nib-classes: the stamp does not list the class: $(cat "$T/nib.ok")"
export NAME=_TtC3Mod5Other
fails "nib-classes, the class not defined (only a method of its name)" "define no class named      _TtC3Mod7MyTable (" \
  "-DNIBS=$T/keyedobjects.nib" "-DFRAMEWORKS=$T/fw" "-DOTOOL=$T/otool-o" "-DAWK=$D/nib-classes.awk" "-DOUT=$T/nib.ok" -P "$D/nib-classes.cmake"

echo "-- load-commands.cmake: AppKit's load command and its weak imports"
AK=/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit
# otool -l and nm -m, fakes reading the binary's name: <kind>-<weak symbol>.
printf '#!/bin/sh\ncase "${2##*/}" in weak-*) k=LC_LOAD_WEAK_DYLIB ;; *) k=LC_LOAD_DYLIB ;; esac\nn=%s; case "${2##*/}" in noappkit-*) n=/usr/lib/libobjc.A.dylib ;; esac\nprintf "Load command 9\\n          cmd %%s\\n      cmdsize 88\\n         name %%s (offset 24)\\n" "$k" "$n"\n' "$AK" > "$T/otool-l"
printf '#!/bin/sh\ns="${2##*-}"; [ "$s" = none ] || printf "                 (undefined) weak external %%s (from AppKit)\\n" "$s"\nprintf "                 (undefined) external _OBJC_CLASS_\\$_NSView (from AppKit)\\n"\n' > "$T/nm-m"
chmod +x "$T/otool-l" "$T/nm-m"
printf '# allow\nok-_Allowed _Allowed -- f.swift:1\n' > "$T/allow"
for b in ok-_Allowed ok-none weak-none noappkit-none ok-_Unlisted; do : > "$T/$b"; done
passes "load-commands, LC_LOAD_DYLIB and a listed weak import" "-DBINARIES=$T/ok-_Allowed;$T/ok-none" "-DOTOOL=$T/otool-l" "-DNM=$T/nm-m" \
  "-DALLOW=$T/allow" "-DOUT=$T/lc.ok" -P "$D/load-commands.cmake"
grep -qx 'ok-_Allowed: AppKit LC_LOAD_DYLIB, weak from AppKit: _Allowed' "$T/lc.ok" || fail "load-commands: the stamp: $(cat "$T/lc.ok")"
fails "load-commands, LC_LOAD_WEAK_DYLIB" "loads AppKit with LC_LOAD_WEAK_DYLIB, not LC_LOAD_DYLIB" "-DBINARIES=$T/ok-none;$T/weak-none" \
  "-DOTOOL=$T/otool-l" "-DNM=$T/nm-m" "-DALLOW=$T/allow" "-DOUT=$T/lc.ok" -P "$D/load-commands.cmake"
fails "load-commands, no AppKit" "noappkit-none: loads no $AK" "-DBINARIES=$T/noappkit-none" \
  "-DOTOOL=$T/otool-l" "-DNM=$T/nm-m" "-DALLOW=$T/allow" "-DOUT=$T/lc.ok" -P "$D/load-commands.cmake"
fails "load-commands, an unlisted weak import" "imports _Unlisted weakly from AppKit" "-DBINARIES=$T/ok-_Unlisted" \
  "-DOTOOL=$T/otool-l" "-DNM=$T/nm-m" "-DALLOW=$T/allow" "-DOUT=$T/lc.ok" -P "$D/load-commands.cmake"

echo PASS
