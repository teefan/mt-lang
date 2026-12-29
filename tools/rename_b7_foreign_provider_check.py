#!/usr/bin/env python3
"""Regression: a foreign imported callable key in another module must not be
selected as a provider-swap alternate. Runs from repo root."""
from __future__ import annotations
import json, os, subprocess, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def _no_dup(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            raise AssertionError(f"duplicate JSON key: {k}")
        out[k] = v
    return out

def parse_frames(raw: bytes):
    frames = []
    pos = 0
    n = len(raw)
    while pos < n and raw[pos:pos+16] == b"Content-Length: ":
        hdr_end = raw.find(b"\r\n\r\n", pos)
        if hdr_end < 0:
            raise AssertionError("unterminated header")
        cl = int(raw[pos+16:hdr_end].decode("ascii").strip())
        body_start = hdr_end + 4
        body_end = body_start + cl
        if body_end > n:
            raise AssertionError("truncated body")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8"), object_pairs_hook=_no_dup))
        pos = body_end
    tail = raw[pos:].decode("utf-8", errors="replace").strip()
    return frames, tail

def assert_refusal(frame, label):
    if "result" in frame:
        raise AssertionError(f"{label}: unexpectedly has result: {frame}")
    err = frame.get("error")
    if not isinstance(err, dict) or "rename/" not in err.get("message", ""):
        raise AssertionError(f"{label}: bad refusal: {frame}")

def run(exe: str) -> None:
    with tempfile.TemporaryDirectory(prefix="mt_b7_foreign_") as td:
        r = os.path.join(td, "r")
        os.makedirs(r)
        with open(os.path.join(r, "right.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r, "left.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r, "main.mt"), "w") as f:
            f.write("import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
        # Decoy is the importer: it imports right and calls right.BONUS.
        # Only right declares BONUS; decoy's analysis includes an imported decl key.
        with open(os.path.join(r, "decoy.mt"), "w") as f:
            f.write("import right as b\n\npublic function other() -> int:\n    return b.BONUS()\n")

        src = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    let left_p = "__ROOT__/left.mt"
    let left_u = "file://__ROOT__/left.mt"
    let left_s = "public function BONUS() -> int:\n    return 4\n"
    let right_p = "__ROOT__/right.mt"
    let right_u = "file://__ROOT__/right.mt"
    let right_s = "public function BONUS() -> int:\n    return 4\n"
    let decoy_p = "__ROOT__/decoy.mt"
    let decoy_u = "file://__ROOT__/decoy.mt"
    let decoy_s = "import right as b\n\npublic function other() -> int:\n    return b.BONUS()\n"
    let main_p = "__ROOT__/main.mt"
    let main_u = "file://__ROOT__/main.mt"
    let main_s = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    ws.open(decoy_u, decoy_s)
    ws.set_document_version(decoy_p, 1)
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(decoy_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 1
    h.swap_requested_decl_line = 1
    h.swap_requested_decl_column = 17
    h.swap_requested_owner_module = string.String.from_str("")
    h.swap_requested_owner_name = string.String.from_str("")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.swap_attempted != 1:
        stdio.print("FAIL attempt\n")
        return 10
    if h.swap_applied != 0:
        stdio.print("FAIL applied\n")
        return 11
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_NO_ALTERNATE:
        stdio.print("FAIL stage\n")
        return 12
    if h.candidate_entries != 0 or h.candidate_completions != 0:
        stdio.print("FAIL counters\n")
        return 13
    stdio.print("PASS foreign imported key rejected as alternate\n")
    return 0
'''.replace('__ROOT__', r.replace('\\', '/'))
        src_path = os.path.join(td, "probe.mt")
        with open(src_path, "w") as f:
            f.write(src)
        env = os.environ.copy()
        env.pop("NO_COLOR", None)
        build = subprocess.run([exe, "build", src_path, "-I", os.path.join(REPO, "projects/mtc/src"), "-I", REPO, "--split", "--jobs", "3", "--no-cache", "-o", os.path.join(td, "check")], capture_output=True, text=True, env=env, cwd=REPO, timeout=600)
        assert build.returncode == 0, f"build failed:\n{build.stdout}\n{build.stderr}"
        proc = subprocess.run([os.path.join(td, "check")], capture_output=True, env=env, cwd=REPO, timeout=120)
        frames, tail = parse_frames(proc.stdout)
        assert proc.returncode == 0, f"probe failed (rc={proc.returncode}):\n{proc.stdout!r}\n{proc.stderr!r}\ntail={tail!r}"
        assert len(frames) == 1, f"expected exactly one response frame, got {len(frames)}: {frames!r}\n{tail!r}"
        assert_refusal(frames[0], "foreign-provider")
        assert "PASS foreign imported key rejected as alternate" in tail, tail
        print("OK foreign-provider regression")

if __name__ == "__main__":
    run(sys.argv[1])
