#!/usr/bin/env python3
"""B7 pure-permutation post-validation fault for method callable (reverse open order + interleaving by doc identity)."""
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
    uris=list(changes.keys()); per_uri={u:len(changes[u]) for u in uris}
    edits=[]
    for u in uris:
        for e in changes[u]:
            edits.append((u.split('/')[-1], e['range']['start']['line'], e['range']['start']['character'], e['newText']))
    return {"uris":uris,"per_uri":per_uri,"total":sum(per_uri.values()),"edits":edits}

def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_perm_method_") as td:
        r1=os.path.join(td,"r1"); os.makedirs(r1)
        left = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n\npublic function internal(b: Box) -> int:\n    return b.BONUS()\n"
        main = "import left as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
        with open(os.path.join(r1,"left.mt"),"w") as f: f.write(left)
        with open(os.path.join(r1,"main.mt"),"w") as f: f.write(main)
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
    let prov_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n\npublic function internal(b: Box) -> int:\n    return b.BONUS()\n"
    let imp_p = "__ROOT__/main.mt"
    let imp_u = "file://__ROOT__/main.mt"
    let imp_s = "import left as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
    ws.open(prov_u, prov_s)
    ws.set_document_version(prov_p, 1)
    ws.open(imp_u, imp_s)
    ws.set_document_version(imp_p, 1)
    rename.handle_rename(ref_of(ws), imp_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    var hp = rename.RenameTestHook(fault_kind = rename.FAULT_POST_PERMUTED_EDITS, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hp))
    if hp.candidate_entries != 1 or hp.candidate_completions != 1:
        stdio.print("FAIL counters\n")
        return 10
    # reverse open order
    var ws2 = workspace.Workspace.create("__ROOT__")
    defer: ws2.release()
    ws2.set_root("__ROOT__")
    ws2.open(imp_u, imp_s)
    ws2.set_document_version(imp_p, 1)
    ws2.open(prov_u, prov_s)
    ws2.set_document_version(prov_p, 1)
    rename.handle_rename(ref_of(ws2), imp_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    var hp2 = rename.RenameTestHook(fault_kind = rename.FAULT_POST_PERMUTED_EDITS, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws2), imp_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hp2))
    if hp2.candidate_entries != 1 or hp2.candidate_completions != 1:
        stdio.print("FAIL rev counters\n")
        return 11
    stdio.print("PASS method-permute\n")
    return 0
'''.replace("__ROOT__", r1)
        probe_mt=os.path.join(td,"probe.mt"); probe_bin=os.path.join(td,"probe")
        with open(probe_mt,"w") as f: f.write(src)
        b=subprocess.run([exe,"build",probe_mt,"-I",REPO,"-I",os.path.join(REPO,"projects/mtc/src"),"--single-file","--no-cache","-o",probe_bin],capture_output=True,text=True,timeout=180)
        if b.returncode!=0: raise AssertionError(f"build failed:\n{b.stdout}\n{b.stderr}")
        r=subprocess.run([probe_bin],capture_output=True,timeout=120)
        if r.returncode!=0: raise AssertionError(f"run failed:\n{r.stdout.decode(errors='replace')}\n{r.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(r.stdout)
        if tail!="PASS method-permute": raise AssertionError(f"bad tail: {tail!r}\n{r.stdout.decode(errors='replace')}")
        if len(frames)!=4: raise AssertionError(f"expected 4 frames got {len(frames)}")
        expected = sorted([("left.mt",4,20,"REWARD"),("left.mt",8,13,"REWARD"),("main.mt",4,13,"REWARD")])
        c = changes_summary(frames[0])
        if c is None or c["total"]!=3 or len(c["uris"])!=2 or sorted(c["edits"])!=expected:
            raise AssertionError(f"method control bad: {c}")
        assert_refusal(frames[1], "method-permuted")
        c2 = changes_summary(frames[2])
        if c2 is None or c2["total"]!=3 or len(c2["uris"])!=2 or sorted(c2["edits"])!=expected:
            raise AssertionError(f"method reverse control bad: {c2}")
        assert_refusal(frames[3], "method-permuted-reverse")
        print("PASS method permutation refused (forward+reverse) control=3 edits/2 uris")
if __name__=="__main__":
    if len(sys.argv)<2: print("usage: ... /abs/path/to/mtc", file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
