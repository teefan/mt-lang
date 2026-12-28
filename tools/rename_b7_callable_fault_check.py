#!/usr/bin/env python3
"""B7 callable fault-injection probe (function + method).

Runs tools/rename_b7_callable_fault_check.mt which exercises the 9 hook
fault classes over cross-file callable renames (use-origin), plus explicit
comment-edit fault cases. Asserts exact control edits and zero-edit refusals
for all fault frames.

Usage: python3 tools/rename_b7_callable_fault_check.py /abs/path/to/mtc
"""
import json
import os
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def _no_dup_object_pairs_hook(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            raise AssertionError(f"duplicate JSON key: {k}")
        out[k] = v
    return out

def parse_frames_and_tail(raw: bytes):
    frames = []
    pos = 0
    n = len(raw)
    while pos < n and raw[pos:pos + 16] == b"Content-Length: ":
        hdr_end = raw.find(b"\r\n\r\n", pos)
        if hdr_end < 0:
            raise AssertionError(f"unterminated LSP header at byte {pos}")
        cl = int(raw[pos + 16:hdr_end].decode("ascii").strip())
        body_start = hdr_end + 4
        body_end = body_start + cl
        if body_end > n:
            raise AssertionError(f"truncated LSP body at byte {pos}")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8"), object_pairs_hook=_no_dup_object_pairs_hook))
        pos = body_end
    tail = raw[pos:].decode("utf-8", errors="replace").strip()
    return frames, tail

def assert_refusal(frame, label):
    if "result" in frame:
        raise AssertionError(f"{label}: refused frame unexpectedly has result: {frame}")
    err = frame.get("error")
    if not isinstance(err, dict) or "rename/incomplete" not in err.get("message", ""):
        raise AssertionError(f"{label}: bad refusal: {frame}")

def edits_of(frame):
    ch = (frame.get("result") or {}).get("changes", {})
    out = []
    for uri, edits in ch.items():
        for e in edits:
            r = e["range"]
            out.append((uri.split("/")[-1], r["start"]["line"], r["start"]["character"], r["end"]["line"], r["end"]["character"], e["newText"]))
    return sorted(out)

def run_suite(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_callfault_") as td:
        r1 = os.path.join(td, "r1")
        r2 = os.path.join(td, "r2")
        os.makedirs(r1); os.makedirs(r2)
        # A fixture
        with open(os.path.join(r1, "left.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 3\n# BONUS mention\n")
        with open(os.path.join(r1, "main.mt"), "w") as f:
            f.write("import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
        # B fixture
        with open(os.path.join(r2, "left.mt"), "w") as f:
            f.write("public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n# BONUS mention\n")
        with open(os.path.join(r2, "main.mt"), "w") as f:
            f.write("import left as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n")

        src = open(os.path.join(REPO, "tools", "rename_b7_callable_fault_check.mt")).read()
        src = src.replace("__ROOT1__", r1).replace("__ROOT2__", r2)
        probe_mt = os.path.join(td, "probe.mt")
        probe_bin = os.path.join(td, "probe")
        with open(probe_mt, "w") as f: f.write(src)
        build = subprocess.run([exe, "build", probe_mt, "-I", REPO, "-I", os.path.join(REPO, "projects/mtc/src"), "--single-file", "--no-cache", "-o", probe_bin], capture_output=True, text=True, timeout=120)
        if build.returncode != 0:
            raise AssertionError(f"build failed ({build.returncode}):\n{build.stdout}\n{build.stderr}")
        run = subprocess.run([probe_bin], capture_output=True, timeout=60)
        if run.returncode != 0:
            raise AssertionError(f"run failed ({run.returncode}):\n{run.stdout.decode(errors='replace')}\n{run.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(run.stdout)
        if tail != "PASS faults=20 controls=2 cache=stable":
            raise AssertionError(f"unexpected tail: {tail!r}")
        if len(frames) != 22:
            raise AssertionError(f"expected 22 frames, got {len(frames)}")

        # Suite A (function), frames 0..10: control + 9 faults + 1 comment fault
        a_ctrl = edits_of(frames[0])
        expected_a = sorted([
            ("left.mt", 0, 16, 0, 21, "REWARD"),
            ("main.mt", 3, 13, 3, 18, "REWARD"),
        ])
        if a_ctrl != expected_a:
            raise AssertionError(f"suite A control edits wrong: {a_ctrl} != {expected_a}")
        for i in range(1, 10):
            assert_refusal(frames[i], f"suiteA fault#{i}")
        assert_refusal(frames[10], "suiteA comment-edit fault")

        # Suite B (method), frames 11..21
        b_ctrl = edits_of(frames[11])
        expected_b = sorted([
            ("left.mt", 4, 20, 4, 25, "REWARD"),
            ("main.mt", 4, 13, 4, 18, "REWARD"),
        ])
        if b_ctrl != expected_b:
            raise AssertionError(f"suite B control edits wrong: {b_ctrl} != {expected_b}")
        for i in range(12, 21):
            assert_refusal(frames[i], f"suiteB fault#{i-11}")
        assert_refusal(frames[21], "suiteB comment-edit fault")

        print("PASS callable fault-injection: 20/20 refused with zero edits, 2/2 controls exact, cache=stable")

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: rename_b7_callable_fault_check.py /abs/path/to/mtc", file=sys.stderr)
        sys.exit(2)
    run_suite(sys.argv[1])
