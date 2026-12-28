#!/usr/bin/env python3
"""B7 symmetric provider-swap fault: other same-named provider target substituted while keeping true request origin."""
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
    edits=[]
    for u in changes:
        for e in changes[u]:
            edits.append((u.split('/')[-1], e['range']['start']['line'], e['range']['start']['character'], e['newText']))
    return {"total":sum(len(changes[u]) for u in changes),"edits":sorted(edits)}
def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_swap_") as td:
        r=os.path.join(td,"r"); os.makedirs(r)
        with open(os.path.join(r,"left.mt"),"w") as f: f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r,"right.mt"),"w") as f: f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r,"main.mt"),"w") as f: f.write("import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
        with open(os.path.join(r,"main2.mt"),"w") as f: f.write("import right as b\n\nfunction main() -> int:\n    return b.BONUS()\n")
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
    let main_p = "__ROOT__/main.mt"
    let main_u = "file://__ROOT__/main.mt"
    let main_s = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    # control: left use (true origin = left)
    rename.handle_rename(ref_of(ws), main_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    # swap: origin is left use but target provider swapped to other same-named decl (right)
    var h = rename.RenameTestHook(fault_kind = rename.FAULT_PROVIDER_SWAP, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), main_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.candidate_entries != 0 or h.candidate_completions != 0:
        stdio.print("FAIL counters\n")
        return 1

    # reverse: main imports right, request right use, swap to left
    let main2_p = "__ROOT__/main2.mt"
    let main2_u = "file://__ROOT__/main2.mt"
    let main2_s = "import right as b\n\nfunction main() -> int:\n    return b.BONUS()\n"
    ws.open(main2_u, main2_s)
    ws.set_document_version(main2_p, 1)
    rename.handle_rename(ref_of(ws), main2_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    var h2 = rename.RenameTestHook(fault_kind = rename.FAULT_PROVIDER_SWAP, candidate_entries = 0, candidate_completions = 0)
    rename.handle_rename_test_hook(ref_of(ws), main2_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h2))
    if h2.candidate_entries != 0 or h2.candidate_completions != 0:
        stdio.print("FAIL reverse counters\n")
        return 2
    stdio.print("PASS swap\n")
    return 0
'''.replace("__ROOT__", r)
        probe_mt=os.path.join(td,"probe.mt"); probe_bin=os.path.join(td,"probe")
        with open(probe_mt,"w") as f: f.write(src)
        b=subprocess.run([exe,"build",probe_mt,"-I",REPO,"-I",os.path.join(REPO,"projects/mtc/src"),"--single-file","--no-cache","-o",probe_bin],capture_output=True,text=True,timeout=180)
        if b.returncode!=0: raise AssertionError(f"build failed:\n{b.stdout}\n{b.stderr}")
        rrun=subprocess.run([probe_bin],capture_output=True,timeout=120)
        if rrun.returncode!=0: raise AssertionError(f"run failed:\n{rrun.stdout.decode(errors='replace')}\n{rrun.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(rrun.stdout)
        if tail!="PASS swap": raise AssertionError(f"bad tail: {tail!r}\n{rrun.stdout.decode(errors='replace')}")
        if len(frames)!=4: raise AssertionError(f"expected 4 frames got {len(frames)}")
        c = changes_summary(frames[0])
        if c is None: raise AssertionError(f"left control not result: {frames[0]}")
        if c["edits"] != sorted([("left.mt",0,16,"REWARD"),("main.mt",3,13,"REWARD")]):
            raise AssertionError(f"left control wrong: {c}")
        assert_refusal(frames[1], "provider-swap-left-origin")
        c2 = changes_summary(frames[2])
        if c2 is None: raise AssertionError(f"right control not result: {frames[2]}")
        if c2["edits"] != sorted([("main2.mt",3,13,"REWARD"),("right.mt",0,16,"REWARD")]):
            raise AssertionError(f"right control wrong: {c2}")
        assert_refusal(frames[3], "provider-swap-right-origin")
        print("PASS symmetric provider-swap refused (forward+reverse), controls exact, rejection at origin/target-key stage (0/0 verify counters)")
if __name__=="__main__":
    if len(sys.argv)<2: print("usage: rename_b7_provider_swap_check.py /abs/path/to/mtc", file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
