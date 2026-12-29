#!/usr/bin/env python3
"""B7 symmetric provider-swap fault (method variant)."""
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
    with tempfile.TemporaryDirectory(prefix="mt_b7_swapm_") as td:
        r = os.path.join(td, "r")
        os.makedirs(r)
        left = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
        right = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
        with open(os.path.join(r, "left.mt"), "w") as f:
            f.write(left)
        with open(os.path.join(r, "right.mt"), "w") as f:
            f.write(right)
        with open(os.path.join(r, "main.mt"), "w") as f:
            f.write("import left as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n")
        with open(os.path.join(r, "main2.mt"), "w") as f:
            f.write("import right as b\n\nfunction main() -> int:\n    let y = b.Box(base = 5)\n    return y.BONUS()\n")
        # same-spelling decoy: different kind (free function), must not be selected as method alternate
        with open(os.path.join(r, "decoy.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 99\n")
        # same-kind third method provider (would confuse old non-deterministic scan)
        with open(os.path.join(r, "decoy2.mt"), "w") as f:
            f.write("public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n")
        src = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    let left_p = "__ROOT__/left.mt"
    let left_u = "file://__ROOT__/left.mt"
    let left_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let right_p = "__ROOT__/right.mt"
    let right_u = "file://__ROOT__/right.mt"
    let right_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let decoy_p = "__ROOT__/decoy.mt"
    let decoy_u = "file://__ROOT__/decoy.mt"
    let decoy_s = "public function BONUS() -> int:\n    return 99\n"
    let decoy2_p = "__ROOT__/decoy2.mt"
    let decoy2_u = "file://__ROOT__/decoy2.mt"
    let decoy2_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let main_p = "__ROOT__/main.mt"
    let main_u = "file://__ROOT__/main.mt"
    let main_s = "import left as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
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
    rename.handle_rename(ref_of(ws), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(right_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 2
    h.swap_requested_decl_line = 5
    h.swap_requested_decl_column = 21
    h.swap_requested_owner_module = string.String.from_str("right")
    h.swap_requested_owner_name = string.String.from_str("Box")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.candidate_entries != 0 or h.candidate_completions != 0:
        stdio.print("FAIL counters\n")
        return 1
    if h.swap_attempted != 1 or h.swap_applied != 1:
        stdio.print("FAIL swap not applied\n")
        return 10
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL wrong refusal stage\n")
        return 11
    var _rp = string.String.from_str(right_p)
    let _rp_ok = h.swap_actual_provider.equal(_rp)
    _rp.release()
    if not _rp_ok:
        stdio.print("FAIL actual provider not right\n")
        return 12
    var _lp_exp = string.String.from_str(left_p)
    let _lp_exp_ok = h.swap_expected_provider.equal(_lp_exp)
    _lp_exp.release()
    if not _lp_exp_ok:
        stdio.print("FAIL expected provider not left\n")
        return 121
    if h.swap_expected_kind != h.swap_actual_kind:
        stdio.print("FAIL method kind mismatch\n")
        return 122
    if h.swap_expected_decl_line != 5 or h.swap_expected_decl_column != 21 or h.swap_actual_decl_line != 5 or h.swap_actual_decl_column != 21:
        stdio.print("FAIL method decl span\n")
        return 123
    # owner identity must be concrete and match the swapped target
    if h.swap_expected_owner_module.len() == 0 or h.swap_actual_owner_module.len() == 0:
        stdio.print("FAIL method owner module empty\n")
        return 124
    if h.swap_expected_owner_name.len() == 0 or h.swap_actual_owner_name.len() == 0:
        stdio.print("FAIL method owner name empty\n")
        return 125
    var _lmod = string.String.from_str("left")
    let _lmod_ok = h.swap_expected_owner_module.equal(_lmod)
    _lmod.release()
    if not _lmod_ok:
        stdio.print("FAIL method expected owner module\n")
        return 126
    var _rmod = string.String.from_str("right")
    let _rmod_ok = h.swap_actual_owner_module.equal(_rmod)
    _rmod.release()
    if not _rmod_ok:
        stdio.print("FAIL method actual owner module\n")
        return 127
    var _box = string.String.from_str("Box")
    let _box_e = h.swap_expected_owner_name.equal(_box)
    let _box_a = h.swap_actual_owner_name.equal(_box)
    _box.release()
    if not _box_e or not _box_a:
        stdio.print("FAIL method owner name not Box\n")
        return 128

    # no-alternate setup failure (distinct)
    var ws2 = workspace.Workspace.create("__ROOT__")
    defer: ws2.release()
    ws2.set_root("__ROOT__")
    ws2.open(left_u, left_s)
    ws2.set_document_version(left_p, 1)
    ws2.open(main_u, main_s)
    ws2.set_document_version(main_p, 1)
    var hna = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(hna))
    rename.handle_rename_test_hook(ref_of(ws2), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hna))
    if hna.swap_attempted != 1 or hna.swap_applied != 0 or hna.swap_refusal_stage != rename.SWAP_REFUSAL_NO_ALTERNATE:
        stdio.print("FAIL no-alt\n")
        return 13

    let main2_p = "__ROOT__/main2.mt"
    let main2_u = "file://__ROOT__/main2.mt"
    let main2_s = "import right as b\n\nfunction main() -> int:\n    let y = b.Box(base = 5)\n    return y.BONUS()\n"
    ws.open(main2_u, main2_s)
    ws.set_document_version(main2_p, 1)
    rename.handle_rename(ref_of(ws), main2_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    var h2 = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h2))
    h2.swap_requested_provider = string.String.from_str(left_p)
    h2.swap_requested_name = string.String.from_str("BONUS")
    h2.swap_requested_kind = 2
    h2.swap_requested_decl_line = 5
    h2.swap_requested_decl_column = 21
    h2.swap_requested_owner_module = string.String.from_str("left")
    h2.swap_requested_owner_name = string.String.from_str("Box")
    rename.handle_rename_test_hook(ref_of(ws), main2_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h2))
    if h2.candidate_entries != 0 or h2.candidate_completions != 0:
        stdio.print("FAIL reverse counters\n")
        return 2
    if h2.swap_attempted != 1 or h2.swap_applied != 1 or h2.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL reverse evidence\n")
        return 20
    var _lp = string.String.from_str(left_p)
    let _lp_ok = h2.swap_actual_provider.equal(_lp)
    _lp.release()
    if not _lp_ok:
        stdio.print("FAIL reverse actual provider\n")
        return 21
    var _rp_exp = string.String.from_str(right_p)
    let _rp_exp_ok = h2.swap_expected_provider.equal(_rp_exp)
    _rp_exp.release()
    if not _rp_exp_ok:
        stdio.print("FAIL reverse expected provider not right\n")
        return 211
    if h2.swap_expected_kind != h2.swap_actual_kind:
        stdio.print("FAIL reverse method kind mismatch\n")
        return 212
    if h2.swap_expected_decl_line != 5 or h2.swap_expected_decl_column != 21 or h2.swap_actual_decl_line != 5 or h2.swap_actual_decl_column != 21:
        stdio.print("FAIL reverse method decl span\n")
        return 213
    var _rmod2 = string.String.from_str("right")
    let _rmod2_ok = h2.swap_expected_owner_module.equal(_rmod2)
    _rmod2.release()
    if not _rmod2_ok:
        stdio.print("FAIL reverse expected owner module\n")
        return 214
    var _lmod2 = string.String.from_str("left")
    let _lmod2_ok = h2.swap_actual_owner_module.equal(_lmod2)
    _lmod2.release()
    if not _lmod2_ok:
        stdio.print("FAIL reverse actual owner module\n")
        return 215
    var _box2 = string.String.from_str("Box")
    let _box2e = h2.swap_expected_owner_name.equal(_box2)
    let _box2a = h2.swap_actual_owner_name.equal(_box2)
    _box2.release()
    if not _box2e or not _box2a:
        stdio.print("FAIL reverse method owner name not Box\n")
        return 216
    stdio.print("PASS swap-method\n")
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
        if tail != "PASS swap-method":
            raise AssertionError(f"bad tail: {tail!r}\n{rrun.stdout.decode(errors='replace')}")
        if len(frames) != 5:
            raise AssertionError(f"expected 5 frames got {len(frames)}: {frames}")
        strict_changes(frames[0], [
            ("file://" + os.path.join(r, "left.mt"), 4, 20, 4, 25, "REWARD"),
            ("file://" + os.path.join(r, "main.mt"), 4, 13, 4, 18, "REWARD"),
        ], "left control")
        assert_refusal(frames[1], "provider-swap-method-left")
        assert_refusal(frames[2], "provider-swap-method-no-alternate")
        strict_changes(frames[3], [
            ("file://" + os.path.join(r, "right.mt"), 4, 20, 4, 25, "REWARD"),
            ("file://" + os.path.join(r, "main2.mt"), 4, 13, 4, 18, "REWARD"),
        ], "right control")
        assert_refusal(frames[4], "provider-swap-method-right")
        print("PASS symmetric provider-swap method refused (forward+reverse), no-alt distinct, swap applied+origin-key-mismatch evidenced (0/0 counters)")

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: rename_b7_provider_swap_method_check.py /abs/path/to/mtc", file=sys.stderr)
        sys.exit(2)
    run(sys.argv[1])
