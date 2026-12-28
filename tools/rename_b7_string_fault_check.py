#!/usr/bin/env python3
"""B7 callable fault: extra string-literal edit containing old name must be refused."""
import json, os, subprocess, sys, tempfile
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def parse_frames_and_tail(raw: bytes):
    frames=[]; pos=0; n=len(raw)
    while pos < n and raw[pos:pos+16] == b"Content-Length: ":
        hdr_end = raw.find(b"\r\n\r\n", pos)
        if hdr_end < 0: raise AssertionError("unterminated header")
        cl = int(raw[pos+16:hdr_end].decode("ascii").strip())
        body_start = hdr_end+4; body_end = body_start+cl
        if body_end > n: raise AssertionError("truncated body")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8")))
        pos = body_end
    return frames, raw[pos:].decode("utf-8", errors="replace").strip()

def assert_refusal(frame, label):
    if "result" in frame:
        raise AssertionError(f"{label}: unexpectedly has result: {frame}")
    err = frame.get("error")
    if not isinstance(err, dict) or "rename/incomplete" not in err.get("message",""):
        raise AssertionError(f"{label}: bad refusal: {frame}")

def edits_of(frame):
    ch = (frame.get("result") or {}).get("changes", {})
    out=[]
    for uri, edits in ch.items():
        for e in edits:
            r=e["range"]
            out.append((uri.split("/")[-1], r["start"]["line"], r["start"]["character"], r["end"]["line"], r["end"]["character"], e["newText"]))
    return sorted(out)

def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_strfault_") as td:
        r1=os.path.join(td,"r1"); os.makedirs(r1)
        with open(os.path.join(r1,"left.mt"),"w") as f:
            f.write('public function BONUS() -> int:\n    let msg = "BONUS"\n    return 3\n# BONUS mention\n')
        with open(os.path.join(r1,"main.mt"),"w") as f:
            f.write("import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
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
    let prov_s = "public function BONUS() -> int:\n    let msg = \"BONUS\"\n    return 3\n# BONUS mention\n"
    let imp_p = "__ROOT__/main.mt"
    let imp_u = "file://__ROOT__/main.mt"
    let imp_s = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
    ws.open(prov_u, prov_s)
    ws.set_document_version(prov_p, 1)
    ws.open(imp_u, imp_s)
    ws.set_document_version(imp_p, 1)
    var h0 = rename.RenameTestHook(fault_kind = rename.FAULT_NONE, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h0))
    var h1 = rename.RenameTestHook(fault_kind = rename.FAULT_EXTRA_STRING_EDIT, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h1))
    var h2 = rename.RenameTestHook(fault_kind = rename.FAULT_EXTRA_COMMENT_EDIT, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h2))
    stdio.print_format("PASS string+comment\n")
    return 0
'''.replace("__ROOT__", r1)
        probe_mt=os.path.join(td,"probe.mt"); probe_bin=os.path.join(td,"probe")
        with open(probe_mt,"w") as f: f.write(src)
        b=subprocess.run([exe,"build",probe_mt,"-I",REPO,"-I",os.path.join(REPO,"projects/mtc/src"),"--single-file","--no-cache","-o",probe_bin],capture_output=True,text=True,timeout=120)
        if b.returncode!=0: raise AssertionError(f"build failed:\n{b.stdout}\n{b.stderr}")
        r=subprocess.run([probe_bin],capture_output=True,timeout=60)
        if r.returncode!=0: raise AssertionError(f"run failed:\n{r.stdout.decode(errors='replace')}\n{r.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(r.stdout)
        if tail!="PASS string+comment": raise AssertionError(f"bad tail: {tail!r}")
        if len(frames)!=3: raise AssertionError(f"expected 3 frames got {len(frames)}")
        expected = sorted([("left.mt",0,16,0,21,"REWARD"),("main.mt",3,13,3,18,"REWARD")])
        if edits_of(frames[0])!=expected: raise AssertionError(f"control wrong: {edits_of(frames[0])}")
        assert_refusal(frames[1], "string-edit fault")
        assert_refusal(frames[2], "comment-edit fault")
        print("PASS string+comment extra-edit faults refused with zero edits (2/2), control exact")

if __name__=="__main__":
    if len(sys.argv)<2: print("usage: rename_b7_string_fault_check.py /abs/path/to/mtc", file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
