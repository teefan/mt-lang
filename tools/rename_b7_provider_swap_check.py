#!/usr/bin/env python3
"""B7 symmetric provider-swap fault: other same-named provider target substituted while keeping true request origin."""
from rename_b7_control import strict_changes
import json, os, subprocess, sys, tempfile
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def _no_dup(pairs):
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
    return frames, raw[pos:].decode("utf-8", errors="replace").strip()

def assert_refusal(frame, label):
    if "result" in frame:
        raise AssertionError(f"{label}: unexpectedly has result: {frame}")
    err = frame.get("error")
    if not isinstance(err, dict) or "rename/incomplete" not in err.get("message", ""):
        raise AssertionError(f"{label}: bad refusal: {frame}")

def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_swap_") as td:
        r = os.path.join(td, "r")
        os.makedirs(r)
        with open(os.path.join(r, "left.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r, "right.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r, "main.mt"), "w") as f:
            f.write("import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
        with open(os.path.join(r, "main2.mt"), "w") as f:
            f.write("import right as b\n\nfunction main() -> int:\n    return b.BONUS()\n")
        # same-spelling decoy: different kind (const), must not be selected as function alternate
        with open(os.path.join(r, "decoy.mt"), "w") as f:
            f.write("public const BONUS: int = 99\n")
        # same-kind third provider decoy (would confuse old non-deterministic scan)
        with open(os.path.join(r, "decoy2.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 99\n")
        src = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    # Two same-coordinate providers, both valid.
    let left_p = "__ROOT__/left.mt"
    let left_u = "file://__ROOT__/left.mt"
    let left_s = "public function BONUS() -> int:\n    return 4\n"
    let right_p = "__ROOT__/right.mt"
    let right_u = "file://__ROOT__/right.mt"
    let right_s = "public function BONUS() -> int:\n    return 4\n"
    let decoy_p = "__ROOT__/decoy.mt"
    let decoy_u = "file://__ROOT__/decoy.mt"
    let decoy_s = "public const BONUS: int = 99\n"
    let decoy2_p = "__ROOT__/decoy2.mt"
    let decoy2_u = "file://__ROOT__/decoy2.mt"
    let decoy2_s = "public function BONUS() -> int:\n    return 99\n"
    let main_p = "__ROOT__/main.mt"
    let main_u = "file://__ROOT__/main.mt"
    let main_s = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(decoy2_u, decoy2_s)
    ws.set_document_version(decoy2_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    ws.open(decoy_u, decoy_s)
    ws.set_document_version(decoy_p, 1)
    # control: left use (true origin = left)
    rename.handle_rename(ref_of(ws), main_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    # swap: origin is left use but target provider swapped to explicitly requested other decl (right)
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(right_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 1
    h.swap_requested_decl_line = 1
    h.swap_requested_decl_column = 17
    h.swap_requested_owner_module = string.String.from_str("")
    h.swap_requested_owner_name = string.String.from_str("")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.candidate_entries != 0 or h.candidate_completions != 0:
        stdio.print("FAIL counters\n")
        return 1
    if h.swap_attempted != 1 or h.swap_applied != 1:
        stdio.print("FAIL swap not applied\n")
        return 10
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL wrong refusal stage\n")
        return 11
    if h.swap_actual_provider.equal(h.swap_expected_provider):
        stdio.print("FAIL providers same\n")
        return 12
    var _rp = string.String.from_str(right_p)
    let _rp_ok = h.swap_actual_provider.equal(_rp)
    _rp.release()
    if not _rp_ok:
        stdio.print("FAIL actual provider not right\n")
        return 13
    var _lp_exp = string.String.from_str(left_p)
    let _lp_exp_ok = h.swap_expected_provider.equal(_lp_exp)
    _lp_exp.release()
    if not _lp_exp_ok:
        stdio.print("FAIL expected provider not left\n")
        return 131
    if h.swap_expected_kind != h.swap_actual_kind:
        stdio.print("FAIL kind mismatch\n")
        return 14
    if h.swap_expected_decl_line != 1 or h.swap_expected_decl_column != 17 or h.swap_actual_decl_line != 1 or h.swap_actual_decl_column != 17:
        stdio.print("FAIL decl span\n")
        return 15

    # no-alternate setup failure (distinct from real swap refusal)
    var ws2 = workspace.Workspace.create("__ROOT__")
    defer: ws2.release()
    ws2.set_root("__ROOT__")
    ws2.open(left_u, left_s)
    ws2.set_document_version(left_p, 1)
    ws2.open(main_u, main_s)
    ws2.set_document_version(main_p, 1)
    var hna = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(hna))
    rename.handle_rename_test_hook(ref_of(ws2), main_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hna))
    if hna.swap_attempted != 1 or hna.swap_applied != 0:
        stdio.print("FAIL no-alt evidence\n")
        return 16
    if hna.swap_refusal_stage != rename.SWAP_REFUSAL_NO_ALTERNATE:
        stdio.print("FAIL no-alt stage\n")
        return 17
    if hna.candidate_entries != 0 or hna.candidate_completions != 0:
        stdio.print("FAIL no-alt counters\n")
        return 18

    # reverse: main imports right, request right use, swap to left
    let main2_p = "__ROOT__/main2.mt"
    let main2_u = "file://__ROOT__/main2.mt"
    let main2_s = "import right as b\n\nfunction main() -> int:\n    return b.BONUS()\n"
    ws.open(main2_u, main2_s)
    ws.set_document_version(main2_p, 1)
    rename.handle_rename(ref_of(ws), main2_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    var h2 = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h2))
    h2.swap_requested_provider = string.String.from_str(left_p)
    h2.swap_requested_name = string.String.from_str("BONUS")
    h2.swap_requested_kind = 1
    h2.swap_requested_decl_line = 1
    h2.swap_requested_decl_column = 17
    h2.swap_requested_owner_module = string.String.from_str("")
    h2.swap_requested_owner_name = string.String.from_str("")
    rename.handle_rename_test_hook(ref_of(ws), main2_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h2))
    if h2.candidate_entries != 0 or h2.candidate_completions != 0:
        stdio.print("FAIL reverse counters\n")
        return 2
    if h2.swap_attempted != 1 or h2.swap_applied != 1:
        stdio.print("FAIL reverse not applied\n")
        return 20
    if h2.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL reverse stage\n")
        return 21
    var _lp = string.String.from_str(left_p)
    let _lp_ok = h2.swap_actual_provider.equal(_lp)
    _lp.release()
    if not _lp_ok:
        stdio.print("FAIL reverse actual provider\n")
        return 22
    var _rp_exp = string.String.from_str(right_p)
    let _rp_exp_ok = h2.swap_expected_provider.equal(_rp_exp)
    _rp_exp.release()
    if not _rp_exp_ok:
        stdio.print("FAIL reverse expected provider not right\n")
        return 221
    stdio.print("PASS swap\n")
    return 0
'''.replace("__ROOT__", r)
        probe_mt = os.path.join(td, "probe.mt")
        probe_bin = os.path.join(td, "probe")
        with open(probe_mt, "w") as f:
            f.write(src)
        b = subprocess.run([exe, "build", probe_mt, "-I", REPO, "-I", os.path.join(REPO, "projects/mtc/src"), "--single-file", "--no-cache", "-o", probe_bin], capture_output=True, text=True, timeout=180)
        if b.returncode != 0:
            raise AssertionError(f"build failed:\n{b.stdout}\n{b.stderr}")
        rrun = subprocess.run([probe_bin], capture_output=True, timeout=120)
        if rrun.returncode != 0:
            raise AssertionError(f"run failed (rc={rrun.returncode}):\n{rrun.stdout.decode(errors='replace')}\n{rrun.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(rrun.stdout)
        if tail != "PASS swap":
            raise AssertionError(f"bad tail: {tail!r}\n{rrun.stdout.decode(errors='replace')}")
        # frames: left control, swap-left refusal, no-alt refusal, right control, swap-right refusal
        if len(frames) != 5:
            raise AssertionError(f"expected 5 frames got {len(frames)}: {frames}")
        strict_changes(frames[0], [
            ("file://" + os.path.join(r, "left.mt"), 0, 16, 0, 21, "REWARD"),
            ("file://" + os.path.join(r, "main.mt"), 3, 13, 3, 18, "REWARD"),
        ], "left control")
        assert_refusal(frames[1], "provider-swap-left-origin")
        assert_refusal(frames[2], "provider-swap-no-alternate")
        strict_changes(frames[3], [
            ("file://" + os.path.join(r, "right.mt"), 0, 16, 0, 21, "REWARD"),
            ("file://" + os.path.join(r, "main2.mt"), 3, 13, 3, 18, "REWARD"),
        ], "right control")
        assert_refusal(frames[4], "provider-swap-right-origin")
        print("PASS symmetric provider-swap refused (forward+reverse), controls exact, no-alt distinct, swap applied+origin-key-mismatch evidenced (0/0 counters)")

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: rename_b7_provider_swap_check.py /abs/path/to/mtc", file=sys.stderr)
        sys.exit(2)
    run(sys.argv[1])
