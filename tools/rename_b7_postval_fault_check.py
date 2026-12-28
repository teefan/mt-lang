#!/usr/bin/env python3
"""B7 post-validation callable faults: role substitution, duplicate, out-of-order extra edit,
and pure permutation (no add/remove/change) which must not produce duplicate document keys."""
import json, os, subprocess, sys, tempfile
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def _no_dup(pairs):
    out={}
    for k,v in pairs:
        if k in out: raise AssertionError(f"duplicate JSON key: {k}")
        out[k]=v
    return out
def parse_frames_and_tail(raw: bytes):
    frames=[]; pos=0; n=len(raw)
    while pos < n and raw[pos:pos+16] == b"Content-Length: ":
        hdr_end = raw.find(b"\r\n\r\n", pos)
        if hdr_end < 0: raise AssertionError("unterminated header")
        cl = int(raw[pos+16:hdr_end].decode("ascii").strip())
        body_start = hdr_end+4; body_end = body_start+cl
        if body_end > n: raise AssertionError("truncated body")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8"), object_pairs_hook=_no_dup))
        pos = body_end
    return frames, raw[pos:].decode("utf-8", errors="replace").strip()
def assert_refusal(frame, label):
    if "result" in frame: raise AssertionError(f"{label}: unexpectedly has result: {frame}")
    err = frame.get("error")
    if not isinstance(err, dict) or "rename/incomplete" not in err.get("message",""):
        raise AssertionError(f"{label}: bad refusal: {frame}")
def changes_summary(frame):
    result = frame.get("result")
    if not isinstance(result, dict): return None
    changes = result.get("changes")
    if not isinstance(changes, dict): return None
    uris = list(changes.keys())
    per_uri = {u: len(changes[u]) for u in uris}
    total = sum(per_uri.values())
    edits = []
    for u in uris:
        for e in changes[u]:
            edits.append((u.split("/")[-1], e["range"]["start"]["line"], e["range"]["start"]["character"], e["newText"]))
    return {"uris": uris, "per_uri": per_uri, "total": total, "edits": edits}
def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_postval_") as td:
        r1=os.path.join(td,"r1"); os.makedirs(r1)
        # Fixture includes an extra BONUS in a comment (actual extra span for OUT_OF_ORDER_EXTRA)
        # and an internal() call so permutation case has 3 valid edits.
        with open(os.path.join(r1,"left.mt"),"w") as f: f.write(
            "public function BONUS() -> int:\n    # BONUS note\n    return 3\n\npublic function internal() -> int:\n    return BONUS()\n")
        with open(os.path.join(r1,"main.mt"),"w") as f: f.write(
            "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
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
    let prov_p = "__ROOT__/left.mt"
    let prov_u = "file://__ROOT__/left.mt"
    let prov_s = "public function BONUS() -> int:\n    # BONUS note\n    return 3\n\npublic function internal() -> int:\n    return BONUS()\n"
    let imp_p = "__ROOT__/main.mt"
    let imp_u = "file://__ROOT__/main.mt"
    let imp_s = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
    ws.open(prov_u, prov_s)
    ws.set_document_version(prov_p, 1)
    ws.open(imp_u, imp_s)
    ws.set_document_version(imp_p, 1)
    # control: no fault, must produce exactly 3 edits across 2 URIs (left decl, left internal, main call)
    rename.handle_rename(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    # pure permutation fault (left/main/left interleaving)
    var hp = rename.RenameTestHook(fault_kind = rename.FAULT_POST_PERMUTED_EDITS, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hp))
    if hp.candidate_entries != 1 or hp.candidate_completions != 1:
        stdio.print("FAIL permute counters\n")
        return 10
    # reverse open order: open main first, then left
    var ws2 = workspace.Workspace.create("__ROOT__")
    defer: ws2.release()
    ws2.set_root("__ROOT__")
    ws2.open(imp_u, imp_s)
    ws2.set_document_version(imp_p, 1)
    ws2.open(prov_u, prov_s)
    ws2.set_document_version(prov_p, 1)
    rename.handle_rename(ref_of(ws2), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    var hp2 = rename.RenameTestHook(fault_kind = rename.FAULT_POST_PERMUTED_EDITS, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws2), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hp2))
    if hp2.candidate_entries != 1 or hp2.candidate_completions != 1:
        stdio.print("FAIL permute reverse counters\n")
        return 11
    # existing faults (role subst, duplicate, extra-edit with actual extra span)
    var h1 = rename.RenameTestHook(fault_kind = rename.FAULT_POST_ROLE_SUBSTITUTION, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h1))
    if h1.candidate_entries != 1 or h1.candidate_completions != 1:
        stdio.print("FAIL role\n")
        return 1
    var h2 = rename.RenameTestHook(fault_kind = rename.FAULT_POST_DUPLICATE_EDIT, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h2))
    if h2.candidate_entries != 1 or h2.candidate_completions != 1:
        stdio.print("FAIL dup\n")
        return 2
    var h3 = rename.RenameTestHook(fault_kind = rename.FAULT_POST_OUT_OF_ORDER_EXTRA, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h3))
    if h3.candidate_entries != 1 or h3.candidate_completions != 1:
        stdio.print("FAIL extra\n")
        return 3
    stdio.print("PASS postval\n")
    return 0
'''.replace("__ROOT__", r1)
        probe_mt=os.path.join(td,"probe.mt"); probe_bin=os.path.join(td,"probe")
        with open(probe_mt,"w") as f: f.write(src)
        b=subprocess.run([exe,"build",probe_mt,"-I",REPO,"-I",os.path.join(REPO,"projects/mtc/src"),"--single-file","--no-cache","-o",probe_bin],capture_output=True,text=True,timeout=180)
        if b.returncode!=0: raise AssertionError(f"build failed:\n{b.stdout}\n{b.stderr}")
        r=subprocess.run([probe_bin],capture_output=True,timeout=120)
        if r.returncode!=0: raise AssertionError(f"run failed:\n{r.stdout.decode(errors='replace')}\n{r.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(r.stdout)
        if tail!="PASS postval": raise AssertionError(f"bad tail: {tail!r}\nstdout:\n{r.stdout.decode(errors='replace')}")
        # Expected frames: control, permuted-refusal, control-reverse, permuted-reverse-refusal, role, dup, extra
        if len(frames)!=7: raise AssertionError(f"expected 7 frames got {len(frames)}: {frames}")
        c = changes_summary(frames[0])
        if c is None: raise AssertionError(f"control not a result: {frames[0]}")
        if c["total"] != 3: raise AssertionError(f"control total edits != 3: {c}")
        if len(c["uris"]) != 2: raise AssertionError(f"control unique uris != 2: {c}")
        if sum(c["per_uri"].values()) != 3: raise AssertionError(f"control sum bad: {c}")
        got = sorted(c["edits"])
        expected = sorted([("left.mt",0,16,"REWARD"),("left.mt",5,11,"REWARD"),("main.mt",3,13,"REWARD")])
        if got != expected: raise AssertionError(f"control edits mismatch:\n got={got}\n exp={expected}")
        assert_refusal(frames[1], "permuted-left-main-left")
        c2 = changes_summary(frames[2])
        if c2 is None: raise AssertionError(f"reverse control not a result: {frames[2]}")
        if c2["total"] != 3 or len(c2["uris"]) != 2: raise AssertionError(f"reverse control bad: {c2}")
        got2 = sorted(c2["edits"])
        if got2 != expected: raise AssertionError(f"reverse control edits mismatch: {got2}")
        assert_refusal(frames[3], "permuted-reverse-open-order")
        for i,name in enumerate(["role-subst","duplicate","out-of-order-extra-actual-span"], start=4):
            assert_refusal(frames[i], name)
        print("PASS post-validation faults refused (permute forward+reverse, role, dup, extra-span) controls=3 edits/2 uris")
if __name__=="__main__":
    if len(sys.argv)<2: print("usage: rename_b7_postval_fault_check.py /abs/path/to/mtc", file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
