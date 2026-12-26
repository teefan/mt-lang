#!/usr/bin/env python3
"""Permanent B6 fault-injection and candidate-counter frame validator.

Compiles and runs:
  1. tools/rename_b6_fault_injection_check.mt — exercises all 9 fault classes
     (stale bytes, wrong doc, unknown fact, conflicting role, overlap, omitted
     edit, extra edit, same-count swapped edit, stale freshness) + valid controls
     across both single-file and multi-file (provider + importer) workspaces.
     Parses ALL 20 JSON-RPC frames and asserts exact edits on the 2 controls
     and zero edits (error frame, NO `result` key) on all 18 refused plans.
  2. tools/rename_candidate_counter_check.mt — runs early control (0/0) +
     1000 late refusals (1000/1000) via test-scoped RenameTestHook and parses
     ALL 1001 JSON-RPC frames to assert every single frame is an error refusal
     with NO `result` key.

Usage: python3 tools/rename_b6_fault_injection_check.py /abs/path/to/mtc
"""
import json
import os
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


FAULT_NAMES = [
    "valid-control",
    "stale-bytes",
    "wrong-doc",
    "unknown-fact",
    "conflicting-role",
    "overlap",
    "omitted-edit",
    "extra-edit",
    "swapped-same-count",
    "stale-freshness",
]


def parse_frames_and_tail(raw: bytes):
    """Parse sequential Content-Length JSON-RPC frames followed by a summary line."""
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
            raise AssertionError(f"truncated LSP body at byte {pos}: need {cl}, have {n - body_start}")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8")))
        pos = body_end
    tail = raw[pos:].decode("utf-8", errors="replace").strip()
    return frames, tail


def assert_refusal_frame(frame: dict, label: str) -> None:
    if "result" in frame:
        raise AssertionError(f"{label}: refused frame unexpectedly has 'result': {frame}")
    err = frame.get("error")
    if not isinstance(err, dict):
        raise AssertionError(f"{label}: refused frame missing 'error' dict: {frame}")
    msg = err.get("message", "")
    if "rename/incomplete" not in msg:
        raise AssertionError(f"{label}: unexpected refusal message: {msg!r}")


def run_fault_suite(exe: str) -> None:
    with tempfile.TemporaryDirectory(prefix="mt_b6_faults_") as td:
        r1 = os.path.join(td, "single_ws")
        r2 = os.path.join(td, "multi_ws")
        os.makedirs(r1)
        os.makedirs(r2)
        with open(os.path.join(r1, "single.mt"), "w") as f:
            f.write("const BONUS: int = 3\n# comment mentioning BONUS\nfunction main() -> int:\n    return BONUS\n")
        with open(os.path.join(r2, "left.mt"), "w") as f:
            f.write("public const BONUS: int = 3\n# comment BONUS\npublic function read_b() -> int:\n    return BONUS\n")
        with open(os.path.join(r2, "main.mt"), "w") as f:
            f.write("import left as a\nstruct Box:\n    BONUS: int\nfunction main() -> int:\n    let b = Box(BONUS = 5)\n    return a.BONUS + b.BONUS\n")

        src_tpl = open(os.path.join(REPO, "tools", "rename_b6_fault_injection_check.mt")).read()
        src_inst = src_tpl.replace("__ROOT1__", r1).replace("__ROOT2__", r2)
        probe_mt = os.path.join(td, "fault_probe.mt")
        probe_bin = os.path.join(td, "fault_probe")
        with open(probe_mt, "w") as f:
            f.write(src_inst)

        build = subprocess.run(
            [exe, "build", probe_mt, "-I", REPO, "-I", os.path.join(REPO, "projects/mtc/src"),
             "--single-file", "--no-cache", "-o", probe_bin],
            capture_output=True, text=True, timeout=120,
        )
        if build.returncode != 0:
            raise AssertionError(f"fault probe build failed ({build.returncode}):\n{build.stdout}\n{build.stderr}")

        run = subprocess.run([probe_bin], capture_output=True, timeout=60)
        if run.returncode != 0:
            raise AssertionError(f"fault probe exited {run.returncode}:\n{run.stdout.decode(errors='replace')}\n{run.stderr.decode(errors='replace')}")

        frames, tail = parse_frames_and_tail(run.stdout)
        if tail != "PASS faults=18 controls=2 cache=stable":
            raise AssertionError(f"unexpected fault probe summary tail: {tail!r}")
        if len(frames) != 20:
            raise AssertionError(f"expected 20 JSON-RPC frames, got {len(frames)}")

        # Single-file block: frames[0..9]
        ok1 = frames[0]
        if "error" in ok1 or "result" not in ok1:
            raise AssertionError(f"single valid-control failed: {ok1}")
        ch1 = (ok1["result"] or {}).get("changes", {})
        edits1 = sorted(
            (e["range"]["start"]["line"], e["range"]["start"]["character"], e["range"]["end"]["character"], e["newText"])
            for items in ch1.values() for e in items
        )
        if len(ch1) != 1 or edits1 != [(0, 6, 11, "REWARD"), (3, 11, 16, "REWARD")]:
            raise AssertionError(f"single valid-control wrong edits: {ch1}")
        for idx in range(1, 10):
            assert_refusal_frame(frames[idx], f"single/{FAULT_NAMES[idx]}")

        # Multi-file block: frames[10..19]
        ok2 = frames[10]
        if "error" in ok2 or "result" not in ok2:
            raise AssertionError(f"multi valid-control failed: {ok2}")
        ch2 = (ok2["result"] or {}).get("changes", {})
        if len(ch2) != 2:
            raise AssertionError(f"multi valid-control expected 2 files, got {len(ch2)}: {ch2}")
        by_name = {
            os.path.basename(u): sorted(
                (e["range"]["start"]["line"], e["range"]["start"]["character"], e["range"]["end"]["character"], e["newText"])
                for e in items
            )
            for u, items in ch2.items()
        }
        exp_multi = {
            "left.mt": [(0, 13, 18, "REWARD"), (3, 11, 16, "REWARD")],
            "main.mt": [(5, 13, 18, "REWARD")],
        }
        if by_name != exp_multi:
            raise AssertionError(f"multi valid-control wrong edits: got {by_name}, expected {exp_multi}")
        for idx in range(1, 10):
            assert_refusal_frame(frames[10 + idx], f"multi/{FAULT_NAMES[idx]}")

        print("fault-injection: 18/18 faults refused with zero edits, 2/2 controls exact, cache=stable")


def run_counter_suite(exe: str) -> None:
    with tempfile.TemporaryDirectory(prefix="mt_b6_counter_") as td:
        src_tpl = open(os.path.join(REPO, "tools", "rename_candidate_counter_check.mt")).read()
        src_inst = src_tpl.replace("/tmp", td)
        probe_mt = os.path.join(td, "counter_probe.mt")
        probe_bin = os.path.join(td, "counter_probe")
        with open(probe_mt, "w") as f:
            f.write(src_inst)

        build = subprocess.run(
            [exe, "build", probe_mt, "-I", REPO, "-I", os.path.join(REPO, "projects/mtc/src"),
             "--single-file", "--no-cache", "-o", probe_bin],
            capture_output=True, text=True, timeout=120,
        )
        if build.returncode != 0:
            raise AssertionError(f"counter probe build failed ({build.returncode}):\n{build.stdout}\n{build.stderr}")

        run = subprocess.run([probe_bin], capture_output=True, timeout=60)
        if run.returncode != 0:
            raise AssertionError(f"counter probe exited {run.returncode}:\n{run.stdout.decode(errors='replace')}\n{run.stderr.decode(errors='replace')}")

        frames, tail = parse_frames_and_tail(run.stdout)
        if tail != "PASS early=0/0 late=1000/1000 cache=stable":
            raise AssertionError(f"unexpected counter summary tail: {tail!r}")
        if len(frames) != 1001:
            raise AssertionError(f"expected 1001 JSON-RPC frames, got {len(frames)}")
        for idx, frame in enumerate(frames):
            assert_refusal_frame(frame, f"counter-frame[{idx}]")
        print(f"counter-check: 1001/1001 refusal frames validated, {tail}")


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: rename_b6_fault_injection_check.py /abs/path/to/mtc", file=sys.stderr)
        return 2
    exe = os.path.abspath(sys.argv[1])
    run_fault_suite(exe)
    run_counter_suite(exe)
    print("rename_b6_fault_injection_check: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
