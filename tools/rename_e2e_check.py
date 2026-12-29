#!/usr/bin/env python3
"""End-to-end runtime check for the semantic rename engine (M5.1.2).

Runs the built compiler on real single-file programs and executes them before
and after `mtc rename --apply`, asserting exit status, unchanged runtime
stdout, and the exact rewritten source.  A compiler that exits 0 can still
print the wrong answer: the M5.1.2 regression rewrote an interpolated named
argument `g(x = x)` to `g(y = y)` (32 -> 13) and a member `p.x` to `p.y`
(4 3 -> 9 3) while every validation indicator stayed green.  This is the
executable, runtime-level regression for those cases; the in-language unit
tests live in projects/mtc/test/rename_test.mt.

Stdlib only.

    tools/rename_e2e_check.py /path/to/mtc
"""

import json
import subprocess
import sys
import tempfile
from pathlib import Path

if len(sys.argv) != 2:
    print("usage: tools/rename_e2e_check.py /path/to/mtc", file=sys.stderr)
    sys.exit(2)

EXE = Path(sys.argv[1]).resolve()
FAILURES = []

HELPER = (
    "function g(x: int = 1, y: int = 2) -> int:\n"
    "    return x * 10 + y\n"
)
POINT = (
    "struct Point:\n"
    "    x: int\n"
    "    y: int\n"
)


def check(name, setup, expr, expected_expr, extra, expected_stdout):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        source_file = root / "main.mt"
        src = (
            "import std.stdio as io\n\n"
            "function main() -> int:\n"
            "    let x = 3\n"
            + setup
            + '    io.print_format(f"' + expr + '")\n'
            "    return 0\n\n"
            + extra
        )
        source_file.write_text(src)

        def run(*args):
            return subprocess.run(
                [EXE, *args], cwd=root, capture_output=True, timeout=35
            )

        def fail(message):
            FAILURES.append((name, message))

        before = run("run", "main.mt")
        if before.returncode != 0:
            fail(
                "before run rc=%d stderr=%s"
                % (before.returncode, before.stderr.decode(errors="replace")[:200])
            )
            return
        before_out = before.stdout.decode(errors="replace")
        if before_out != expected_stdout:
            fail("before stdout %r != known-good %r" % (before_out, expected_stdout))

        preview = run("rename", "main.mt", "4", "9", "y", "--format", "json")
        try:
            plan = json.loads(preview.stdout)
        except json.JSONDecodeError:
            fail(
                "preview non-JSON rc=%d out=%r err=%r"
                % (preview.returncode, preview.stdout[:200], preview.stderr[:200])
            )
            return
        if source_file.read_text() != src:
            fail("preview wrote the file; rename preview must be read-only")
        if not plan.get("ok"):
            fail("preview not ok: %r" % (plan.get("diagnostics"),))
            return

        applied = run(
            "rename", "main.mt", "4", "9", "y",
            "--format", "json", "--apply", plan["plan_id"],
        )
        try:
            applied_json = json.loads(applied.stdout)
        except json.JSONDecodeError:
            fail(
                "apply non-JSON rc=%d out=%r"
                % (applied.returncode, applied.stdout[:200])
            )
            return
        if not applied_json.get("ok"):
            fail("apply refused: %r" % (applied.stdout[:300],))
            return

        after = run("run", "main.mt")
        if after.returncode != 0:
            fail(
                "after run rc=%d stderr=%s"
                % (after.returncode, after.stderr.decode(errors="replace")[:200])
            )
        if after.stdout != before.stdout:
            fail("runtime stdout changed: %r -> %r" % (before.stdout, after.stdout))

        wanted = src.replace("let x = 3", "let y = 3").replace(expr, expected_expr)
        result = source_file.read_text()
        if result != wanted:
            fail(
                "exact source mismatch\n--- got ---\n%s\n--- wanted ---\n%s"
                % (result, wanted)
            )
        if not FAILURES or FAILURES[-1][0] != name:
            print("PASS %-16s stdout=%r" % (name, after.stdout.decode(errors="replace")))


check("ordinary", "", "#{x}", "#{y}", HELPER, "3")
check("label", "", "#{g(x = x)}", "#{g(x = y)}", HELPER, "32")
check(
    "label_unicode",
    "",
    "Điểm 🍵 #{g(x = x)} / #{x}",
    "Điểm 🍵 #{g(x = y)} / #{y}",
    HELPER,
    "Điểm 🍵 32 / 3",
)
check(
    "field",
    "    let p = Point(x = 4, y = 9)\n",
    "#{p.x} #{x}",
    "#{p.x} #{y}",
    POINT,
    "4 3",
)
check(
    "nested",
    "",
    "#{g(x = g(x = x))}",
    "#{g(x = g(x = y))}",
    HELPER,
    "322",
)
# M5.1.3 P0: a format string nested inside an interpolation expression
# (`#{size(f"#{x}")} / #{x}`).  The inner f-string's `#{x}` was missed by the
# interpolation traversal, so the rename produced two edits and the leftover
# reference silently rebound; complete traversal yields three edits and the
# runtime output is unchanged.
check(
    "nested_string",
    "",
    '#{size(f"#{x}")} / #{x}',
    '#{size(f"#{y}")} / #{y}',
    "function size(s: str) -> int:\n"
    "    return int<-s.len\n",
    "1 / 3",
)


# M5.1.4 issue 2: interpolation traversal keeps a bounded depth.  At 17 nested
# f-strings the deepest `#{x}` is beyond the bound; instead of silently dropping
# it (which let the leftover reference rebind to the outer `x = 777`, flipping
# `3 / 3` to `777 / 3`), the engine must refuse with zero edits and unchanged
# bytes, and `--apply` must not bypass the refused preview.
def check_depth_refused(n=17):
    name = "depth_limit_n%d" % n
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        source_file = root / "main.mt"
        expr = "#{x}"
        for _ in range(n):
            expr = '#{f"' + expr + '"}'
        expr += " / #{x}"
        src = (
            "import std.stdio as io\n\n"
            "function main() -> int:\n"
            "    let x = 777\n"
            "    if true:\n"
            "        let x = 3\n"
            '        io.print_format(f"' + expr + '")\n'
            "    return 0\n\n"
            "function size(s: str) -> int:\n"
            "    return int<-s.len\n"
        )
        source_file.write_text(src)

        def run(*args):
            return subprocess.run([EXE, *args], cwd=root, capture_output=True, timeout=60)

        def fail(message):
            FAILURES.append((name, message))

        before = run("run", "main.mt")
        if before.returncode != 0 or before.stdout.decode(errors="replace") != "3 / 3":
            fail(
                "before rc=%d out=%r err=%s"
                % (
                    before.returncode,
                    before.stdout[:120],
                    before.stderr.decode(errors="replace")[:200],
                )
            )
            return

        preview = run("rename", "main.mt", "6", "13", "y", "--format", "json")
        try:
            plan = json.loads(preview.stdout)
        except json.JSONDecodeError:
            fail(
                "preview non-JSON rc=%d out=%r err=%r"
                % (preview.returncode, preview.stdout[:200], preview.stderr[:200])
            )
            return

        if plan.get("ok"):
            fail("over-depth preview must refuse, got ok with edits=%r" % (plan.get("edits"),))
            return
        if plan.get("edits"):
            fail("refusal must carry zero edits, got %r" % (plan.get("edits"),))
        if not plan.get("diagnostics"):
            fail("refusal must carry a diagnostic")
        if source_file.read_text() != src:
            fail("refused preview wrote the source file")

        plan_id = plan.get("plan_id") or ""
        applied = run(
            "rename", "main.mt", "6", "13", "y",
            "--format", "json", "--apply", plan_id,
        )
        bypassed = False
        try:
            applied_json = json.loads(applied.stdout)
            bypassed = bool(applied_json.get("ok"))
        except json.JSONDecodeError:
            bypassed = applied.returncode == 0
        if bypassed:
            fail(
                "apply bypassed the refused preview: rc=%d out=%r"
                % (applied.returncode, applied.stdout[:200])
            )
        if source_file.read_text() != src:
            fail("refused apply changed the source bytes")

        after = run("run", "main.mt")
        if after.returncode != 0 or after.stdout.decode(errors="replace") != "3 / 3":
            fail(
                "after refusal rc=%d out=%r err=%s"
                % (
                    after.returncode,
                    after.stdout[:120],
                    after.stderr.decode(errors="replace")[:200],
                )
            )
            return
        if not FAILURES or FAILURES[-1][0] != name:
            print("PASS %-16s refused zero-edits, unchanged, apply blocked" % "depth_limit")


check_depth_refused()

if FAILURES:
    print("\n%d rename e2e failure(s):" % len(FAILURES))
    for name, message in FAILURES:
        print("[FAIL] %s: %s" % (name, message))
    sys.exit(1)

print("\nAll rename e2e runtime checks passed.")
