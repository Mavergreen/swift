#!/usr/bin/env python3
# platform: host-agnostic -- uses dyld_info by default. Set SWIFT_AUDIT_LLVM_BIN to the pinned
#           clang22 bin directory to audit thin Mach-O files with classic binding tables on Linux.
#   usage: audit-imports.py <macho> <sdk>
#          Fails unless every NON-weak symbol <macho> imports from a Swift library in /usr/lib/swift, from
#          libc++ or from libobjc is exported, for <macho>'s own arch, by <sdk>'s .tbd for that library.
#          The cross toolchain's swift-frontend links the swift.org toolchain's libswiftCore (built for
#          macOS 13) ahead of the SDK's, so its link proves nothing about macOS 11; this audit against
#          the pinned MacOSX11.3.sdk is the check. A weak import may be absent (the compiler guards it).
#          A Swift library the SDK has no .tbd for fails, unless every import from it is weak. Reading
#          zero hard imports from libswiftCore also fails: a misread binary (a dyld_info format change,
#          say) must not pass as if it were a clean one.
import os
import re
import subprocess
import sys
from pathlib import Path

TBD_LISTS = ("symbols", "weak-symbols", "thread-local-symbols", "objc-classes", "objc-eh-types", "objc-ivars")


def tbd_exports(path, target):
    """Every symbol a .tbd (every document in it) exports or re-exports for <target>, e.g. arm64-macos."""
    text = open(path).read()
    out = set()
    section = None      # the top-level key we are in (exports, reexports, ...)
    targets = []        # the current export block's targets
    key = None          # the list key being read, possibly across lines
    buf = ""
    for line in text.splitlines():
        if line.startswith("---"):
            section, targets, key = None, [], None
            continue
        top = re.match(r"^([A-Za-z-]+):", line)
        if top:
            section, key = top.group(1), None
            continue
        if section not in ("exports", "reexports"):
            continue
        m = re.match(r"^\s*(-\s+)?([a-z-]+):\s*(.*)$", line)
        if m and key is None:
            if m.group(1):
                targets = []
            key, buf = m.group(2), m.group(3)
        elif key is not None:
            buf += " " + line.strip()
        if key is not None and "]" in buf:
            items = [s.strip().strip("'\"") for s in buf.strip().strip("[]").split(",")]
            items = [s for s in items if s]
            if key == "targets":
                targets = items
            elif key in TBD_LISTS and target in targets:
                if key == "objc-classes":
                    out.update(p + s for s in items for p in ("_OBJC_CLASS_$_", "_OBJC_METACLASS_$_"))
                elif key == "objc-eh-types":
                    out.update("_OBJC_EHTYPE_$_" + s for s in items)
                elif key == "objc-ivars":
                    out.update("_OBJC_IVAR_$_" + s for s in items)
                else:
                    out.update(items)
            key, buf = None, ""
    return out


def dyld_info(flag, macho):
    return subprocess.run(["dyld_info", flag, macho], capture_output=True, text=True, check=True).stdout


def llvm_output(llvm_bin, tool, *args):
    result = subprocess.run([str(llvm_bin / tool), *args], capture_output=True, text=True, check=True)
    if result.stderr.strip():
        raise ValueError(f"{tool}: {result.stderr.strip()}")
    return result.stdout


def lazy_bindings(macho, load_commands):
    """Read the symbol and weak-import flag for each classic lazy bind."""
    if not re.search(r"^\s*cmd LC_DYLD_INFO(?:_ONLY)?$", load_commands, re.M):
        raise ValueError("missing LC_DYLD_INFO")
    fields = re.search(r"^\s*lazy_bind_off\s+(\d+)\n\s*lazy_bind_size\s+(\d+)$", load_commands, re.M)
    if not fields:
        raise ValueError("missing lazy binding offset or size")
    offset, size = map(int, fields.groups())
    with open(macho, "rb") as executable:
        executable.seek(offset)
        data = executable.read(size)
    if len(data) != size:
        raise ValueError("truncated lazy bindings")

    index = 0
    symbol = None
    while index < len(data):
        byte = data[index]
        index += 1
        opcode, operand = byte & 0xf0, byte & 0x0f
        if opcode == 0x00:  # DONE; each lazy entry ends independently.
            symbol = None
        elif opcode in (0x10, 0x30, 0x50):  # Set ordinal or type from the low nibble.
            continue
        elif opcode in (0x20, 0x60, 0x70, 0x80):  # One LEB128 ordinal, addend or address.
            while index < len(data) and data[index] & 0x80:
                index += 1
            if index == len(data):
                raise ValueError("truncated lazy binding operand")
            index += 1
        elif opcode == 0x40:  # BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM
            end = data.find(b"\0", index)
            if end < 0:
                raise ValueError("unterminated lazy binding symbol")
            symbol = data[index:end].decode(), bool(operand & 1)  # BIND_SYMBOL_FLAGS_WEAK_IMPORT
            index = end + 1
        elif opcode == 0x90 and symbol is not None:  # DO_BIND
            yield symbol
        else:
            raise ValueError(f"unsupported lazy binding opcode 0x{byte:02x}")


def llvm_imports(llvm_bin, macho):
    load_commands = llvm_output(llvm_bin, "llvm-otool", "-l", macho)
    if "LC_DYLD_CHAINED_FIXUPS" in load_commands:
        raise ValueError("the LLVM reader requires classic Mach-O binding tables")
    # llvm-objdump prints weakness on regular binds, but omits it on lazy rows.
    # Pair each lazy row with its opcode record and refuse any disagreement.
    lazy = iter(lazy_bindings(macho, load_commands))
    section = None
    for line in llvm_output(llvm_bin, "llvm-objdump", "--macho", "--bind", "--lazy-bind", macho).splitlines():
        if line in ("Bind table:", "Lazy bind table:"):
            section = line
        elif section and line.strip() and not line.startswith("segment "):
            words = line.split()
            weak = words[-1] == "(weak_import)"
            if weak:
                words.pop()
            expected = 7 if section == "Bind table:" else 5
            if len(words) != expected or not words[2].startswith("0x"):
                raise ValueError(f"unreadable Mach-O bind row {line!r}")
            library, symbol = words[-2:]
            if section == "Lazy bind table:":
                entry = next(lazy, None)
                if entry is None or entry[0] != symbol:
                    raise ValueError(f"lazy binding opcode and row disagree for {symbol}")
                weak = entry[1]
            yield symbol, weak, library
    if next(lazy, None) is not None:
        raise ValueError("extra unread lazy binding records")


def native_imports(macho):
    for line in dyld_info("-imports", macho).splitlines():
        # Chained fixups (the default for macOS 12+) have a leading fixup index.
        match = re.match(r"\s+(?:0x[0-9a-f]+\s+)?(\S+)\s+(\[weak-import\]\s+)?\(from (\S+)\)", line)
        if match:
            yield match[1], bool(match[2]), match[3]


def leaf(install_name):
    """dyld_info's (from <leaf>): the file name without .dylib and without a trailing version letter."""
    base = install_name.rsplit("/", 1)[-1]
    base = re.sub(r"\.dylib$", "", base)
    return re.sub(r"\.[A-Z0-9]$", "", base)


def main():
    if len(sys.argv) != 3:
        print("usage: audit-imports.py <macho> <sdk>", file=sys.stderr)
        return 2
    macho, sdk = sys.argv[1], sys.argv[2].rstrip("/")
    llvm_bin = os.environ.get("SWIFT_AUDIT_LLVM_BIN")
    if llvm_bin:
        llvm_bin = Path(llvm_bin)
        archs = llvm_output(llvm_bin, "llvm-lipo", "-archs", macho).split()
        if len(archs) != 1:
            raise ValueError("the LLVM reader requires a thin Mach-O")
        arch = archs[0]
        deps = llvm_output(llvm_bin, "llvm-otool", "-L", macho)
        imports = llvm_imports(llvm_bin, macho)
    else:
        deps = dyld_info("-dependents", macho)
        header = re.search(r"\[(\w+)\]:", deps)
        if not header:
            raise ValueError(f"cannot read {macho}'s arch")
        arch = header[1]
        imports = native_imports(macho)
    target = arch + "-macos"
    audited = {}  # leaf -> the SDK .tbd its imports are checked against
    for m in re.finditer(r"(/usr/lib/\S+\.dylib)", deps):
        name = m.group(1)
        if name.startswith("/usr/lib/swift/") or leaf(name) in ("libc++", "libobjc"):
            audited[leaf(name)] = sdk + re.sub(r"\.dylib$", ".tbd", name)
    if "libswiftCore" not in audited:
        print(f"audit-imports: {macho} does not link /usr/lib/swift/libswiftCore.dylib -- nothing to audit is itself a failure", file=sys.stderr)
        return 1
    hard, weak = {}, []
    for symbol, weak_import, library in imports:
        if library in audited:
            if weak_import:
                weak.append(f"{symbol} ({library})")
            else:
                hard.setdefault(library, []).append(symbol)
    if not hard.get("libswiftCore"):
        print("libswiftCore: 0 imports read -- nothing audited (a misread binary is not a clean one)")
        return 1
    bad = 0
    for lib in sorted(audited):
        imps = hard.get(lib, [])
        try:
            exported = tbd_exports(audited[lib], target)
        except OSError:
            exported = set()
            if imps:
                print(f"{lib}: {len(imps)} imports, and {sdk} has no {audited[lib]}")
                bad += len(imps)
                continue
        missing = [s for s in imps if s not in exported]
        print(f"{lib}: {len(imps)} imports, {len(missing)} not exported for {target} by {sdk.rsplit('/', 1)[-1]}")
        for s in missing:
            print("   missing:", s)
        bad += len(missing)
    print("weak imports (allowed absent):", ", ".join(weak) if weak else "none")
    return 1 if bad else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"audit-imports: {error}", file=sys.stderr)
        sys.exit(1)
