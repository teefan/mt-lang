#!/usr/bin/env python3
"""B7 post-validation callable faults: role substitution, duplicate, out-of-order extra edit."""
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
def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_postval_") as td:
        r1=os.path.join(td,"r1"); os.makedirs(r1)
        with open(os.path.join(r1,"left.mt"),"w") as f: f.write("public function BONUS() -> int:\n    return 3\n")
        with open(os.path.join(r1,"main.mt"),"w") as f: f.write("import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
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
    let prov_s = "public function BONUS() -> int:\n    return 3\n"
    let imp_p = "__ROOT__/main.mt"
    let imp_u = "file://__ROOT__/main.mt"
    let imp_s = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
    ws.open(prov_u, prov_s)
    ws.set_document_version(prov_p, 1)
    ws.open(imp_u, imp_s)
    ws.set_document_version(imp_p, 1)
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
        stdio.print("FAIL order\n")
        return 3
    stdio.print("PASS postval\n")
    return 0
'''.replace("__ROOT__", r1)
        probe_mt=os.path.join(td,"probe.mt"); probe_bin=os.path.join(td,"probe")
        with open(probe_mt,"w") as f: f.write(src)
        b=subprocess.run([exe,"build",probe_mt,"-I",REPO,"-I",os.path.join(REPO,"projects/mtc/src"),"--single-file","--no-cache","-o",probe_bin],capture_output=True,text=True,timeout=120)
        if b.returncode!=0: raise AssertionError(f"build failed:\n{b.stdout}\n{b.stderr}")
        r=subprocess.run([probe_bin],capture_output=True,timeout=60)
        if r.returncode!=0: raise AssertionError(f"run failed:\n{r.stdout.decode(errors='replace')}\n{r.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(r.stdout)
        if tail!="PASS postval": raise AssertionError(f"bad tail: {tail!r}")
        if len(frames)!=3: raise AssertionError(f"expected 3 frames got {len(frames)}")
        for i,name in enumerate(["role-subst","duplicate","out-of-order-extra"]):
            assert_refusal(frames[i], name)
        print("PASS post-validation faults refused with zero edits (3/3), counters 1/1")
if __name__=="__main__":
    if len(sys.argv)<2: print("usage: rename_b7_postval_fault_check.py /abs/path/to/mtc", file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
