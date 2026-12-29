#!/usr/bin/env python3
"""B7 callable rename: shorter/longer rename in dirty buffers with non-ASCII before cursor."""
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

def edits_of(frame):
    ch = (frame.get("result") or {}).get("changes", {})
    out=[]
    for uri, edits in ch.items():
        for e in edits:
            r=e["range"]
            out.append((uri.split("/")[-1], r["start"]["line"], r["start"]["character"], r["end"]["line"], r["end"]["character"], e["newText"]))
    return sorted(out)

def run(exe):
    with tempfile.TemporaryDirectory(prefix="mt_b7_unicode_") as td:
        r1=os.path.join(td,"r1"); os.makedirs(r1)
        with open(os.path.join(r1,"left.mt"),"w",encoding="utf-8") as f:
            f.write("# café naïve\npublic function BONUS() -> int:\n    return 3\n")
        with open(os.path.join(r1,"main.mt"),"w",encoding="utf-8") as f:
            f.write("import left as a\n# résumé\nfunction main() -> int:\n    return a.BONUS()\n")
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
    let prov_s = "# café naïve\npublic function BONUS() -> int:\n    return 3\n"
    let imp_p = "__ROOT__/main.mt"
    let imp_u = "file://__ROOT__/main.mt"
    let imp_s = "import left as a\n# résumé\nfunction main() -> int:\n    return a.BONUS()\n"
    ws.open(prov_u, prov_s)
    ws.set_document_version(prov_p, 1)
    ws.open(imp_u, imp_s)
    ws.set_document_version(imp_p, 1)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "GO", json.null_value(), query_rename.lsp_rename_service_proc(), null)
    ws.open(prov_u, prov_s)
    ws.set_document_version(prov_p, 2)
    ws.open(imp_u, imp_s)
    ws.set_document_version(imp_p, 2)
    rename.handle_rename_test_hook(ref_of(ws), imp_u, 3, 13, "REWARDING", json.null_value(), query_rename.lsp_rename_service_proc(), null)
    stdio.print_format("PASS unicode\n")
    return 0
'''.replace("__ROOT__", r1)
        probe_mt=os.path.join(td,"probe.mt"); probe_bin=os.path.join(td,"probe")
        with open(probe_mt,"w",encoding="utf-8") as f: f.write(src)
        b=subprocess.run([exe,"build",probe_mt,"-I",REPO,"-I",os.path.join(REPO,"projects/mtc/src"),"--single-file","--no-cache","-o",probe_bin],capture_output=True,text=True,timeout=120)
        if b.returncode!=0: raise AssertionError(f"build failed:\n{b.stdout}\n{b.stderr}")
        r=subprocess.run([probe_bin],capture_output=True,timeout=60)
        if r.returncode!=0: raise AssertionError(f"run failed:\n{r.stdout.decode(errors='replace')}\n{r.stderr.decode(errors='replace')}")
        frames, tail = parse_frames_and_tail(r.stdout)
        if tail!="PASS unicode": raise AssertionError(f"bad tail: {tail!r}")
        if len(frames)!=2: raise AssertionError(f"expected 2 frames got {len(frames)}")
        expected_short = sorted([("left.mt",1,16,1,21,"GO"),("main.mt",3,13,3,18,"GO")])
        expected_long = sorted([("left.mt",1,16,1,21,"REWARDING"),("main.mt",3,13,3,18,"REWARDING")])
        if edits_of(frames[0])!=expected_short: raise AssertionError(f"short rename wrong: {edits_of(frames[0])}")
        if edits_of(frames[1])!=expected_long: raise AssertionError(f"long rename wrong: {edits_of(frames[1])}")
        print("PASS unicode callable rename: shorter+longer dirty-buffer non-ASCII before cursor (2/2 exact)")

if __name__=="__main__":
    if len(sys.argv)<2: print("usage: rename_b7_unicode_check.py /abs/path/to/mtc", file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
