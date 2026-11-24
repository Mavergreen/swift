#!/usr/bin/env python3
# platform: host-agnostic -- python3, standard library only (run as python3 -I)
#   usage: upstream-tests.py survey <tree> <layer>
#          upstream-tests.py check <tree> <layer> <list>
#          upstream-tests.py variants <tree> <path>
#          upstream-tests.py compile-line <tree> <path> [<variant>]
#          upstream-tests.py check-line <tree> <path> [<variant>]
#          Upstream Swift's own tests for a layer of the API stack, as the 10.9 gate runs them (spec: "Upstream
#          tests"; the spike's 50-survey-tests.py, productized). <tree> is the pinned swift source; <layer> is
#          darwin, objectivec, concurrency or appkit.
#            survey        prints every candidate, sorted: each .swift or .swift.gyb under test/stdlib,
#                          test/Concurrency/Runtime and validation-test/stdlib (no Inputs/) with a RUN: line,
#                          as lit runs only those, that the layer's classifier picks. Darwin: it imports Darwin
#                          (or Glibc), or is one of upstream's Darwin-named files (tgmath, POSIX, PrintFloat,
#                          ...); ObjectiveC: it imports ObjectiveC or REQUIRES objc_interop (not Observation's);
#                          Concurrency: test/Concurrency/Runtime, or REQUIRES concurrency; AppKit: it imports
#                          AppKit or Cocoa (or a submodule of one), under test/Interpreter/SDK as well, where
#                          upstream keeps its AppKit programs.
#            check         fails unless <list> names every candidate exactly once, as `include <path>` or
#                          `exclude <path> -- <reason>`, names no path that is not one, and each include's
#                          compile-line translates. build.sh's step 5b runs it on each tests/upstream/*.list,
#                          so a Swift bump that adds a test, or gives an included test a RUN: form, flag or
#                          REQUIRES:/UNSUPPORTED: this script does not know, stops the build. (A change
#                          to a flag's value it allows, or to the test's source, does not: the gate runs it.)
#            variants      prints how many builds of the test lit runs: one per %target-run-simple-* line
#                          (upstream's Concurrency tests run each twice, the second in Swift 5 mode with
#                          -strict-concurrency=complete and NonisolatedNonsendingByDefault, which changes where
#                          nonisolated async code runs), else 1; fails as compile-line does.
#            compile-line  prints, one argument per line, the swiftc arguments lit would compile the test
#                          with, less the source, -o, -target/-sdk (the toolchain's defaults) and the
#                          optimization level (make-selftest.sh builds each test at -O and at -Onone): lit's
#                          -swift-version 4 and -define-availability list (utils/availability-macros.def,
#                          each StdlibDeploymentTarget clamped to 10.9, as lit clamps it to the OS it runs
#                          on), then the RUN: line's own flags, then lit's -module-name main for the
#                          %target-run-simple-* forms; of <variant> (default 1), the nth of its several
#                          %target-run-simple-* lines. It knows %target-run-simple-swift[(<flags>)],
#                          %target-run-simple-swiftgyb[(<flags>)], %target-run-stdlib-swift[(<flags>)] (lit's
#                          simple form plus -disable-access-control), and the explicit %empty-directory /
#                          [%gyb %s -o] / %target-build-swift / %target-codesign / %target-run sequence (each
#                          optionally behind %line-directive), %target-swift-<x.y>-abi-triple (lit's first
#                          OS whose runtime has that Swift's ABI: for this gate 10.9, as the runtime pkg brings
#                          every released one there, compiler patch 0003's table below 10.14.4; lit's own
#                          10.15 and up would build a program for the OS's runtime, not this one), and
#                          %import-libdispatch, empty on Darwin (lit gives it a value only for
#                          swift-corelibs-libdispatch). lit's private module cache, %empty-directory(%t/cache)
#                          and -module-cache-path %t/cache, is dropped (either alone too): the gate names no
#                          cache; make-selftest.sh's default mode compiles with a fresh one of its own, SWIFTC=
#                          mode with its compiler's default. Beside an executable step it passes over a
#                          %target-typecheck-verify-swift step: that runs no code, only the compiler's
#                          diagnostics on the build host, which no 10.9 run can add to. It refuses,
#                          saying why, anything else: another substitution,
#                          another command (env among them: the gate sets no variable), arguments or input
#                          or a redirection handed to the test (but for upstream's stray
#                          -strict-concurrency=complete, which the test ignores), more than one executable
#                          step or build but for several %target-run-simple-* lines, a second source, a
#                          compiler flag outside an explicit allowlist (PLAIN_FLAGS, VALUED_FLAGS), a
#                          REQUIRES: that does not hold on 10.9 or an UNSUPPORTED: that does (FEATURES, each
#                          comma-separated term as lit reads it); so the list must exclude that test.
#                          An executable step may pipe into `%FileCheck %s` (check-line prints what it checks
#                          with); the pipe is no argument or redirection handed to the test. The tail is
#                          refused, saying why, unless its options are --dump-input=always (or --dump-input
#                          always), --check-prefix=<P> (or -check-prefix=<P>) and --check-prefixes=<P,...>,
#                          with %target-cpu as x86_64, and its one check file is %s; so are a step whose
#                          stderr is merged into the pipe (2>&1), a build piped into it (it would check the
#                          compiler's output, IR with -emit-ir: no code runs on 10.9) and a pipe into
#                          anything but FileCheck.
#            check-line    prints, for the same <variant>, `filecheck` and then the FileCheck options of that
#                          variant's RUN step, one per line, less the check file (%s: the caller appends the
#                          source); nothing, and exit 0, when the step has no FileCheck pipe, so "no check"
#                          and "check with no options" differ. Refuses as compile-line does.
#          Exit 0, 1 (check failed, or compile-line or check-line refused), 2 usage.
import os
import re
import shlex
import sys

DEPLOYMENT = "10.9"   # pins.env's DEPLOYMENT: what StdlibDeploymentTarget is clamped to, as lit clamps it to the OS it runs on
ROOTS = ["test/stdlib", "test/Concurrency/Runtime", "validation-test/stdlib"]
LAYERS = ["darwin", "objectivec", "concurrency", "appkit"]
LAYER_ROOTS = {"appkit": ROOTS + ["test/Interpreter/SDK"]}   # spec: "Upstream tests" -- the layer's own programs


class Refused(Exception):
    pass


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def has(pat, text):
    return re.search(pat, text, re.M) is not None


def requires(text):
    return " ".join(re.findall(r"^\s*//\s*REQUIRES:\s*(.*)$", text, re.M))


def layers_of(path, text):
    req = requires(text)
    out = []
    if has(r"^\s*(@[_a-zA-Z]+\s+)*import\s+(Darwin|Glibc)\b", text) or \
            re.search(r"stdlib/(Darwin|POSIX|tgmath|MachError|Glibc|Platform|PrintFloat|FloatingPoint)", path, re.I):
        out.append("darwin")
    if (has(r"^\s*(@[_a-zA-Z]+\s+)*import\s+ObjectiveC\b", text) or "objc_interop" in req) and "/Observation/" not in path:
        out.append("objectivec")
    if path.startswith("test/Concurrency/Runtime/") or re.search(r"\bconcurrency\b", req):
        out.append("concurrency")
    if has(r"^\s*(@[_a-zA-Z]+\s+)*import\s+(AppKit|Cocoa)\b", text):
        out.append("appkit")
    return out


def survey(tree, layer):
    found = []
    for root in LAYER_ROOTS.get(layer, ROOTS):
        for d, dirs, files in os.walk(os.path.join(tree, root)):
            dirs[:] = [x for x in dirs if x != "Inputs"]
            for f in files:
                if not (f.endswith(".swift") or f.endswith(".swift.gyb")):
                    continue
                p = os.path.join(d, f)
                text = read(p)
                if not has(r"^\s*//\s*RUN:", text):
                    continue
                rel = os.path.relpath(p, tree)
                if layer in layers_of(rel, text):
                    found.append(rel)
    return sorted(found)


def run_commands(text):
    """lit's RUN: lines, a trailing backslash joining a line to the next, split at &&."""
    cmds, cur = [], None
    for line in re.findall(r"^\s*//\s*RUN:(.*)$", text, re.M):
        line = line.strip()
        cont = line.endswith("\\")
        if cont:
            line = line[:-1].strip()
        cur = line if cur is None else cur + " " + line
        if not cont:
            cmds.append(cur)
            cur = None
    if cur is not None:
        cmds.append(cur)
    out = []
    for c in cmds:
        out.extend(x.strip() for x in c.split("&&") if x.strip())
    return out


def availability(tree):
    """lit.cfg's load_availability_macros and availability_macro_to_current, for macOS at DEPLOYMENT."""
    def newer(a, b):
        x = [int(n) for n in a.split(".")]
        y = [int(n) for n in b.split(".")]
        n = max(len(x), len(y))
        return x + [0] * (n - len(x)) > y + [0] * (n - len(y))
    args, abi = [], {}
    for line in read(os.path.join(tree, "utils/availability-macros.def")).splitlines():
        if re.fullmatch(r"\s*(#.*)?", line):
            continue
        args += ["-Xfrontend", "-define-availability", "-Xfrontend", line]
        m = re.match(r"\s*SwiftStdlib\s+([0-9.]+)\s*:\s*(.*)$", line)
        if not m:
            continue
        vers, spec = m.group(1), m.group(2)
        by = dict(re.findall(r"(\w+) ([0-9.]+)", spec))
        mac = by.get("macOS", by.get("anyAppleOS"))
        cur = "StdlibDeploymentTarget %s:%s" % (vers, spec)
        if mac is not None and mac != "9999" and newer(mac, DEPLOYMENT):
            cur = "StdlibDeploymentTarget %s:macOS %s" % (vers, DEPLOYMENT)
        args += ["-Xfrontend", "-define-availability", "-Xfrontend", cur]
        if mac is not None:
            abi[vers] = mac
    return args, abi


# The compiler flags a RUN: line may carry, and no others: what the included tests use today, and the brief's
# known forms. A flag outside it is refused, so a Swift bump that gives an included test -enable-experimental-
# feature <something else>, -Xllvm, -sanitize=... or -D... stops `check` until a reviewer extends the list.
# (-strict-concurrency=complete and NonisolatedNonsendingByDefault: the second variant of upstream's Concurrency
# tests; -sil-verify-all: a compile-time check of the optimizer, actor_counters'.)
PLAIN_FLAGS = {"-parse-as-library", "-parse-stdlib", "-O", "-Onone", "-Ounchecked", "-g", "-strict-concurrency=complete"}
VALUED_FLAGS = {   # flag -> what its value must match
    "-swift-version": r"[0-9]+(\.[0-9]+)?",
    "-module-name": r"[A-Za-z_][A-Za-z0-9_]*",
    "-enable-experimental-feature": r"Extern",
    "-enable-upcoming-feature": r"NonisolatedNonsendingByDefault",
    "-Xfrontend": r"-disable-availability-checking|-sil-verify-all",
    "-target": r"x86_64-apple-macosx10\.9",   # only reachable through %target-swift-<x.y>-abi-triple
}


def translate(words, abi):
    sub, words = [], list(words)
    # lit's private module cache: the gate's compile names none (see the usage).
    while "-module-cache-path" in words:
        i = words.index("-module-cache-path")
        if i + 1 >= len(words) or words[i + 1] != "%t/cache":
            raise Refused("RUN uses -module-cache-path %s, which no included test is known to need" %
                          (words[i + 1] if i + 1 < len(words) else ""))
        del words[i:i + 2]
    for w in words:
        if w == "%import-libdispatch":   # lit's value on Darwin: empty (see the usage)
            continue
        m = re.fullmatch(r"%target-swift-([0-9]+(?:\.[0-9]+)*)-abi-triple", w)
        if m:
            v = abi.get(m.group(1))
            if v is None or v == "9999":
                raise Refused("RUN uses %s, which names no macOS release" % w)
            sub.append("x86_64-apple-macosx%s" % DEPLOYMENT)   # (see the usage)
            continue
        s = re.search(r"%[\w.-]+", w)
        if s:
            raise Refused("RUN uses %s" % s.group(0))
        sub.append(w)
    out, i = [], 0
    while i < len(sub):
        w = sub[i]
        if w in PLAIN_FLAGS:
            out.append(w)
        elif w in VALUED_FLAGS:
            if i + 1 >= len(sub) or not re.fullmatch(VALUED_FLAGS[w], sub[i + 1]):
                raise Refused("RUN uses %s %s, which no included test is known to need" % (w, sub[i + 1] if i + 1 < len(sub) else ""))
            out += [w, sub[i + 1]]
            i += 1
        else:
            raise Refused("RUN uses the flag %s, which no included test is known to need" % w)
        i += 1
    return out


# lit's feature set for this gate (10.9 x86_64, a stdlib built -O with reflection, the Extern feature and
# Concurrency on, on an OS with libdispatch; foundation, which lit's Darwin configuration always sets and which
# holds here as the runtime ships the Foundation overlay; a compiler that knows the upcoming feature
# NonisolatedNonsendingByDefault, as lit.swift-features.cfg.inc adds every upcoming feature, and is built
# without asserts): REQUIRES/UNSUPPORTED expressions are evaluated against it. A name it does not list is
# false. The gate runs the tests against the runtime it installs, not against an OS's runtime or an older
# back-deployment library: lit's default configuration, "the just-built libraries", where
# back_deployment_runtime, back_deploy_concurrency and use_os_stdlib are false and concurrency_runtime true.
FEATURES = {"executable_test", "objc_interop", "OS=macosx", "VENDOR=apple", "CPU=x86_64", "optimized_stdlib",
            "reflection", "swift_feature_Extern", "stress_test", "concurrency", "concurrency_runtime",
            "libdispatch", "foundation", "swift_feature_NonisolatedNonsendingByDefault"}


def lit_eval(expr, true_names, what):
    toks = re.findall(r"&&|\|\||!|\(|\)|[-+=._a-zA-Z0-9]+|\S", expr)
    pos = [0]

    def peek():
        return toks[pos[0]] if pos[0] < len(toks) else None

    def take():
        pos[0] += 1
        return toks[pos[0] - 1]

    def expr_():
        v = term()
        while peek() == "||":
            take()
            v = term() or v
        return v

    def term():
        v = unary()
        while peek() == "&&":
            take()
            v = unary() and v
        return v

    def unary():
        t = peek()
        if t is None:
            raise Refused("%s: does not parse (%s)" % (what, expr))
        if t == "!":
            take()
            return not unary()
        if t == "(":
            take()
            v = expr_()
            if peek() != ")":
                raise Refused("%s: does not parse (%s)" % (what, expr))
            take()
            return v
        if re.fullmatch(r"[-+=._a-zA-Z0-9]+", t):
            take()
            return t in true_names
        raise Refused("%s: does not parse (%s)" % (what, expr))
    v = expr_()
    if pos[0] != len(toks):
        raise Refused("%s: does not parse (%s)" % (what, expr))
    return v


def terms(kind, text):
    """Each expression of every `// <kind>:` line: lit reads a line as a comma-separated list of them."""
    return [e.strip() for line in re.findall(r"^\s*//\s*%s:\s*(.*)$" % kind, text, re.M) for e in line.split(",")]


def conditions(text):
    """REQUIRES: every term must hold on 10.9; UNSUPPORTED: none may (lit's meaning, at this gate's features)."""
    for e in terms("REQUIRES", text):
        if not lit_eval(e, FEATURES, "REQUIRES"):
            raise Refused("REQUIRES: %s does not hold on 10.9" % e)
    for e in terms("UNSUPPORTED", text):
        if lit_eval(e, FEATURES, "UNSUPPORTED"):
            raise Refused("UNSUPPORTED: %s holds on 10.9" % e)


def split(s):
    try:
        return shlex.split(s)
    except ValueError as e:
        raise Refused("RUN does not parse (%s)" % e)


def split_pipe(c):
    """c cut at its top-level | (outside quotes and parentheses; || is no pipe): (step, FileCheck tail or None)."""
    quote, depth, cuts = None, 0, []
    for i, ch in enumerate(c):
        if quote:
            quote = None if ch == quote else quote
        elif ch in "'\"":
            quote = ch
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif ch == "|" and depth == 0 and c[i - 1:i] != "|" and c[i + 1:i + 2] != "|":
            cuts.append(i)
    if not cuts:
        return c.strip(), None
    if len(cuts) > 1:
        raise Refused("RUN pipes more than once")
    return c[:cuts[0]].strip(), c[cuts[0] + 1:].strip()


# platform: FileCheck's own option spellings (llvm FileCheck --help; it takes -x and --x alike). The allowlist:
# no option beyond these is known to be what a gate test needs.
PREFIX = r"[A-Za-z][A-Za-z0-9_-]*"


def check_args(tail):
    """The options of a `%FileCheck <opts> %s` tail, as the box passes them (%target-cpu is x86_64)."""
    w = split(tail)
    if not w or w[0] != "%FileCheck":
        raise Refused("RUN pipes into %s" % (w[0] if w else "nothing"))
    opts, files, i = [], [], 1
    while i < len(w):
        a = w[i]
        a = a.replace("%target-cpu", "x86_64")
        if a == "--dump-input" and i + 1 < len(w) and w[i + 1] == "always":
            opts += [a, "always"]
            i += 1
        elif a == "--dump-input=always":
            opts.append(a)
        elif re.fullmatch(r"--?check-prefix=%s" % PREFIX, a):
            opts.append(a)
        elif re.fullmatch(r"--check-prefixes=%s(,%s)*" % (PREFIX, PREFIX), a):
            opts.append(a)
        elif a.startswith("-"):
            raise Refused("RUN uses the FileCheck option %s, which no included test is known to need" % a)
        else:
            files.append(a)
        i += 1
    if not files:
        raise Refused("RUN's FileCheck reads no test file")
    if files != ["%s"]:
        raise Refused("RUN's FileCheck reads a file other than the test (%s)" % " ".join(files))
    return opts


REDIRECT = re.compile(r"^(\||<|>|[0-9]>|&>|2>&1)")
SIMPLE = re.compile(r"^%target-run-(simple|stdlib)-swift(gyb)?(?![\w-])")


def tail_refusal(rest):
    rest = rest.strip()
    if not rest or rest == "-strict-concurrency=complete":
        # (upstream's POSIXErrorCode writes this after a bare %target-run-simple-swift, where lit hands it to
        # the test binary, not the compiler: StdlibUnittest ignores it, so the run without it is the same run.)
        return None
    if REDIRECT.match(rest):
        return "RUN redirects the test's input or output (%s)" % rest
    return "RUN hands the test arguments (%s)" % rest


def variants_of(tree, path):
    """Every variant, in RUN: order, as (compile-line, FileCheck options or None) (see the usage's variants)."""
    text = read(os.path.join(tree, path))
    cmds = run_commands(text)
    if not cmds:
        raise Refused("no RUN: line")
    conditions(text)
    base, abi = availability(tree)
    base = ["-swift-version", "4"] + base
    runs, builds, flags, gyb_out, built, simple, verify, run_check = 0, 0, None, None, None, [], False, None
    for c in cmds:
        c, tail = split_pipe(c)
        m = re.match(r"^%line-directive\s+\S+\s+--\s+(.*)$", c)
        if m:
            c = m.group(1).strip()
        if not c:
            raise Refused("RUN pipes no command into FileCheck")
        if tail is not None and not (SIMPLE.match(c) or re.match(r"%target-run(\s|$)", c)):
            w0 = split(c)[0]
            if w0 == "%target-build-swift":
                raise Refused("RUN's FileCheck checks the compiler's %s, which runs no code on 10.9" %
                              ("IR output" if "-emit-ir" in split(c) else "output"))
            raise Refused("RUN pipes %s into FileCheck, which runs no code on 10.9" % w0)
        m = SIMPLE.match(c)
        if m:
            rest = c[m.end():]
            inner = ""
            if rest.startswith("("):
                depth, i = 0, 0
                for i, ch in enumerate(rest):
                    depth += (ch == "(") - (ch == ")")
                    if depth == 0:
                        break
                if depth != 0:
                    raise Refused("RUN has an unbalanced %s(" % m.group(0))
                inner, rest = rest[1:i], rest[i + 1:]
            if tail is not None and rest.strip().endswith("2>&1"):
                raise Refused("RUN merges the test's stderr into FileCheck's input")
            why = tail_refusal(rest)
            if why:
                raise Refused(why)
            if m.group(2) and not path.endswith(".gyb"):
                raise Refused("RUN gybs a file that is no .gyb")
            f = translate(split(inner), abi) + ["-module-name", "main"]
            if m.group(1) == "stdlib":
                f += ["-Xfrontend", "-disable-access-control"]
            simple.append((f, None if tail is None else check_args(tail)))
            continue
        if re.fullmatch(r"%empty-directory\(%t(/cache)?\)|mkdir -p %t", c):
            continue
        m = re.fullmatch(r"%gyb %s -o (%t/[\w.-]+\.swift)", c)
        if m and path.endswith(".gyb"):
            gyb_out = m.group(1)
            continue
        w = split(c)
        if w[0] == "%target-typecheck-verify-swift":
            verify = True
            continue
        if w[0] == "%target-build-swift":
            builds += 1
            rest, out, sources = [], None, []
            i = 1
            while i < len(w):
                if w[i] == "-o" and i + 1 < len(w):
                    out = w[i + 1]
                    i += 2
                    continue
                if w[i] == "%s" or (gyb_out is not None and w[i] == gyb_out):
                    sources.append(w[i])
                elif re.search(r"\.(swift|o|m|c|a|dylib)$", w[i]) and not w[i].startswith("-"):
                    raise Refused("RUN compiles more than the test file (%s)" % w[i])
                else:
                    rest.append(w[i])
                i += 1
            if sources != [gyb_out if path.endswith(".gyb") else "%s"]:
                raise Refused("RUN's %target-build-swift does not compile the test file itself")
            if out is None or not out.startswith("%t"):
                raise Refused("RUN's %target-build-swift writes no %t executable")
            flags, built = translate(rest, abi), out
            continue
        if w[0] == "%target-codesign":
            continue
        if w[0] == "%target-run":
            runs += 1
            if len(w) < 2 or w[1] != built:
                raise Refused("RUN runs something it did not build")
            rest = c.split(w[1], 1)[1]
            if tail is not None and rest.strip().endswith("2>&1"):
                raise Refused("RUN merges the test's stderr into FileCheck's input")
            why = tail_refusal(rest)
            if why:
                raise Refused(why)
            run_check = None if tail is None else check_args(tail)
            continue
        if w[0].startswith("%"):
            raise Refused("RUN uses %s" % re.match(r"%[\w-]+", w[0]).group(0))
        raise Refused("RUN runs %s" % w[0])
    if simple and (runs or builds):
        raise Refused("more than one executable step")
    if simple:
        return [(base + f, chk) for f, chk in simple]
    if runs > 1:
        raise Refused("more than one executable step")
    if builds > 1:
        raise Refused("RUN builds more than one product")
    if runs == 0 or flags is None:
        if verify:
            raise Refused("RUN uses %target-typecheck-verify-swift, and runs no executable")
        raise Refused("RUN runs no executable")
    return [(base + flags, run_check)]


def compile_lines(tree, path):
    return [line for line, _ in variants_of(tree, path)]


def variant(tree, path, n):
    vs = variants_of(tree, path)
    if not 1 <= n <= len(vs):
        raise Refused("has %d variants, not a variant %d" % (len(vs), n))
    return vs[n - 1]


def compile_line(tree, path, n=1):
    return variant(tree, path, n)[0]


def check(tree, layer, listfile):
    cands = set(survey(tree, layer))
    seen, errs = {}, []
    for n, line in enumerate(read(listfile).splitlines(), 1):
        if re.fullmatch(r"\s*(#.*)?", line):
            continue
        m = re.fullmatch(r"(include|exclude) (\S+)(?: -- (.*))?", line)
        if not m:
            errs.append("%s:%d: unknown line: %s" % (listfile, n, line))
            continue
        verb, p, why = m.group(1), m.group(2), (m.group(3) or "").strip()
        if p in seen:
            errs.append("%s: listed more than once (lines %d and %d)" % (p, seen[p], n))
            continue
        seen[p] = n
        if p not in cands:
            errs.append("%s: not a %s candidate" % (p, layer))
            continue
        if verb == "exclude" and not why:
            errs.append('%s: an exclude needs " -- <reason>"' % p)
        if verb == "include":
            if m.group(3) is not None:
                errs.append("%s: an include takes no reason" % p)
            try:
                compile_lines(tree, p)
            except Refused as e:
                errs.append("%s: an include whose compile-line refuses: %s" % (p, e))
    for p in sorted(cands - set(seen)):
        errs.append("%s: not in the list" % p)
    for e in errs:
        print(e, file=sys.stderr)
    if errs:
        print("upstream-tests.py: %s does not cover the %s candidates of %s (above)" % (listfile, layer, tree), file=sys.stderr)
        return 1
    print("%s: %d candidates, %d included" % (listfile, len(cands),
          sum(1 for line in read(listfile).splitlines() if line.startswith("include "))))
    return 0


def usage():
    print("usage: upstream-tests.py survey <tree> <layer> | check <tree> <layer> <list> | variants <tree> <path>"
          " | compile-line <tree> <path> [<variant>] | check-line <tree> <path> [<variant>]", file=sys.stderr)
    return 2


def main(argv):
    if len(argv) < 3:
        return usage()
    cmd, tree = argv[1], argv[2]
    if not os.path.isfile(os.path.join(tree, "utils/availability-macros.def")):
        print("upstream-tests.py: %s is no swift tree (no utils/availability-macros.def)" % tree, file=sys.stderr)
        return 2
    if cmd in ("survey", "check"):
        if len(argv) != (4 if cmd == "survey" else 5) or argv[3] not in LAYERS:
            return usage()
        if cmd == "survey":
            for p in survey(tree, argv[3]):
                print(p)
            return 0
        return check(tree, argv[3], argv[4])
    if cmd == "variants" and len(argv) == 4:
        try:
            print(len(compile_lines(tree, argv[3])))
        except Refused as e:
            print("upstream-tests.py: %s: %s" % (argv[3], e), file=sys.stderr)
            return 1
        return 0
    if cmd in ("compile-line", "check-line") and len(argv) in (4, 5):
        if len(argv) == 5 and not re.fullmatch(r"[0-9]+", argv[4]):
            print("upstream-tests.py: %s: a variant is a number, not %s" % (argv[3], argv[4]), file=sys.stderr)
            return 1
        try:
            n = int(argv[4]) if len(argv) == 5 else 1
            if cmd == "compile-line":
                out = compile_line(tree, argv[3], n)
            else:
                chk = variant(tree, argv[3], n)[1]
                out = [] if chk is None else ["filecheck"] + chk
            for a in out:
                print(a)
        except Refused as e:
            print("upstream-tests.py: %s: %s" % (argv[3], e), file=sys.stderr)
            return 1
        return 0
    return usage()


if __name__ == "__main__":
    sys.exit(main(sys.argv))
