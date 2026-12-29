#!/usr/bin/env python3
"""Regression: a foreign imported callable key in another module must not be
selected as a provider-swap alternate. Runs from repo root."""
from __future__ import annotations
import json, os, subprocess, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def fail(msg: str) -> None:
    print(msg, file=sys.stderr)
    sys.exit(1)

def _no_dup(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            fail(f"FAIL duplicate JSON key: {k}")
        out[k] = v
    return out

def parse_frames(raw: bytes):
    frames = []
    pos = 0
    n = len(raw)
    while pos < n and raw[pos:pos+16] == b"Content-Length: ":
        hdr_end = raw.find(b"\r\n\r\n", pos)
        if hdr_end < 0:
            fail("FAIL unterminated header")
        cl = int(raw[pos+16:hdr_end].decode("ascii").strip())
        body_start = hdr_end + 4
        body_end = body_start + cl
        if body_end > n:
            fail("FAIL truncated body")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8"), object_pairs_hook=_no_dup))
        pos = body_end
    tail = raw[pos:].decode("utf-8", errors="replace").strip()
    return frames, tail

EXACT_REFUSAL = {
    "jsonrpc": "2.0",
    "id": None,
    "error": {
        "code": -32603,
        "message": "rename/incomplete: the resolved declaration and all proven references could not be renamed together; the exact declaration span or a bound reference is missing from the proven edit set, so no WorkspaceEdit was produced",
    },
}

def assert_refusal(frame, label):
    if not isinstance(frame, dict):
        fail(f"FAIL {label}: frame is not object: {frame!r}")
    if "result" in frame:
        fail(f"FAIL {label}: unexpectedly has result: {frame!r}")
    if frame != EXACT_REFUSAL:
        fail(f"FAIL {label}: refusal mismatch\nexpected={EXACT_REFUSAL!r}\nactual={frame!r}")

def build_and_run(exe: str, td: str, name: str, src: str):
    src_path = os.path.join(td, name + ".mt")
    with open(src_path, "w") as f:
        f.write(src)
    env = os.environ.copy()
    env.pop("NO_COLOR", None)
    build = subprocess.run([exe, "build", src_path, "-I", os.path.join(REPO, "projects/mtc/src"), "-I", REPO, "--split", "--jobs", "3", "--no-cache", "-o", os.path.join(td, name)], capture_output=True, text=True, env=env, cwd=REPO, timeout=600)
    if build.returncode != 0:
        fail(f"FAIL {name}: build failed:\n{build.stdout}\n{build.stderr}")
    proc = subprocess.run([os.path.join(td, name)], capture_output=True, env=env, cwd=REPO, timeout=120)
    frames, tail = parse_frames(proc.stdout)
    return proc, frames, tail

def expect_no_alt(exe: str, td: str, name: str, src: str, pass_tail: str) -> None:
    proc, frames, tail = build_and_run(exe, td, name, src)
    if proc.returncode != 0:
        fail(f"FAIL {name}: rc={proc.returncode}\nstdout={proc.stdout!r}\nstderr={proc.stderr!r}\ntail={tail!r}")
    if len(frames) != 1:
        fail(f"FAIL {name}: expected exactly one frame, got {len(frames)}: {frames!r}\ntail={tail!r}")
    assert_refusal(frames[0], name)
    if tail != pass_tail:
        fail(f"FAIL {name}: tail mismatch\nexpected={pass_tail!r}\nactual={tail!r}")

def run(exe: str) -> None:
    with tempfile.TemporaryDirectory(prefix="mt_b7_foreign_") as td:
        r = os.path.join(td, "r")
        os.makedirs(r)
        # Function fixtures
        with open(os.path.join(r, "right.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r, "left.mt"), "w") as f:
            f.write("public function BONUS() -> int:\n    return 4\n")
        with open(os.path.join(r, "main.mt"), "w") as f:
            f.write("import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n")
        with open(os.path.join(r, "decoy.mt"), "w") as f:
            f.write("import right as b\n\npublic function other() -> int:\n    return b.BONUS()\n")

        # Method fixtures
        right_method = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
        left_method = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
        with open(os.path.join(r, "right_m.mt"), "w") as f:
            f.write(right_method)
        with open(os.path.join(r, "left_m.mt"), "w") as f:
            f.write(left_method)
        with open(os.path.join(r, "main_m.mt"), "w") as f:
            f.write("import left_m as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n")
        with open(os.path.join(r, "decoy_m.mt"), "w") as f:
            f.write("import right_m as b\n\npublic function other() -> int:\n    let y = b.Box(base = 1)\n    return y.BONUS()\n")

        root = r.replace('\\', '/')

        # --- Function: foreign imported decoy (existing case) ---
        fn_decoy = r'''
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
'''.replace('__ROOT__', root)
        expect_no_alt(exe, td, "fn_foreign_decoy", fn_decoy, "PASS foreign imported key rejected as alternate")

        # --- Method: foreign imported decoy, decoy opened last / first ---
        method_decoy_template = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    let left_p = "__ROOT__/left_m.mt"
    let left_u = "file://__ROOT__/left_m.mt"
    let left_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let right_p = "__ROOT__/right_m.mt"
    let right_u = "file://__ROOT__/right_m.mt"
    let right_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let decoy_p = "__ROOT__/decoy_m.mt"
    let decoy_u = "file://__ROOT__/decoy_m.mt"
    let decoy_s = "import right_m as b\n\npublic function other() -> int:\n    let y = b.Box(base = 1)\n    return y.BONUS()\n"
    let main_p = "__ROOT__/main_m.mt"
    let main_u = "file://__ROOT__/main_m.mt"
    let main_s = "import left_m as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
__OPEN_ORDER__
    let decoy_entry_ptr = workspace.analysis_entry_for(ref_of(ws), decoy_p) else:
        stdio.print("FAIL no decoy entry\n")
        return 20
    let decoy_entry = unsafe: read(decoy_entry_ptr)
    var decoy_ana = decoy_entry.analysis
    var found_imported: ptr_uint = 0
    var di: ptr_uint = 0
    while di < decoy_ana.callable_decls.len():
        let d = unsafe: read(decoy_ana.callable_decls.data + di)
        if d.name.equal("BONUS") and d.kind == 2 and d.owner_name.equal("Box") and d.provider_module.equal("right_m") and d.line == 5 and d.column == 21:
            found_imported = found_imported + 1
        di = di + 1
    if found_imported != 1:
        stdio.print("FAIL imported fact missing\n")
        return 21
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(decoy_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 2
    h.swap_requested_decl_line = 5
    h.swap_requested_decl_column = 21
    h.swap_requested_owner_module = string.String.from_str("right_m")
    h.swap_requested_owner_name = string.String.from_str("Box")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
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
    stdio.print("PASS foreign imported method key rejected as alternate\n")
    return 0
'''.replace('__ROOT__', root)
        open_last = """    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    ws.open(decoy_u, decoy_s)
    ws.set_document_version(decoy_p, 1)"""
        open_first = """    ws.open(decoy_u, decoy_s)
    ws.set_document_version(decoy_p, 1)
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)"""
        expect_no_alt(exe, td, "method_foreign_decoy_last", method_decoy_template.replace("__OPEN_ORDER__", open_last), "PASS foreign imported method key rejected as alternate")
        expect_no_alt(exe, td, "method_foreign_decoy_first", method_decoy_template.replace("__OPEN_ORDER__", open_first), "PASS foreign imported method key rejected as alternate")

        # --- Method: wrong kind (function kind requested for method decl) ---
        wrong_kind = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    let left_p = "__ROOT__/left_m.mt"
    let left_u = "file://__ROOT__/left_m.mt"
    let left_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let right_p = "__ROOT__/right_m.mt"
    let right_u = "file://__ROOT__/right_m.mt"
    let right_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let main_p = "__ROOT__/main_m.mt"
    let main_u = "file://__ROOT__/main_m.mt"
    let main_s = "import left_m as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(right_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 1
    h.swap_requested_decl_line = 5
    h.swap_requested_decl_column = 21
    h.swap_requested_owner_module = string.String.from_str("right_m")
    h.swap_requested_owner_name = string.String.from_str("Box")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.swap_attempted != 1:
        stdio.print("FAIL attempt\n")
        return 10
    if h.swap_applied != 0:
        stdio.print("FAIL applied\n")
        return 11
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_NO_ALTERNATE:
        stdio.print("FAIL stage\n")
        return 12
    stdio.print("PASS wrong kind rejected\n")
    return 0
'''.replace('__ROOT__', root)
        expect_no_alt(exe, td, "method_wrong_kind", wrong_kind, "PASS wrong kind rejected")

        # --- Method: requesting original provider ---
        orig_provider = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    let left_p = "__ROOT__/left_m.mt"
    let left_u = "file://__ROOT__/left_m.mt"
    let left_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let right_p = "__ROOT__/right_m.mt"
    let right_u = "file://__ROOT__/right_m.mt"
    let right_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let main_p = "__ROOT__/main_m.mt"
    let main_u = "file://__ROOT__/main_m.mt"
    let main_s = "import left_m as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(left_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 2
    h.swap_requested_decl_line = 5
    h.swap_requested_decl_column = 21
    h.swap_requested_owner_module = string.String.from_str("left_m")
    h.swap_requested_owner_name = string.String.from_str("Box")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.swap_attempted != 1:
        stdio.print("FAIL attempt\n")
        return 10
    if h.swap_applied != 0:
        stdio.print("FAIL applied\n")
        return 11
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_NO_ALTERNATE:
        stdio.print("FAIL stage\n")
        return 12
    stdio.print("PASS original provider rejected\n")
    return 0
'''.replace('__ROOT__', root)
        expect_no_alt(exe, td, "method_original_provider", orig_provider, "PASS original provider rejected")

        # --- Positive swaps both ways (function) ---
        fn_pos = r'''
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
    if h.swap_attempted != 1 or h.swap_applied != 1:
        stdio.print("FAIL not applied\n")
        return 10
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL wrong stage\n")
        return 11
    stdio.print("PASS fn positive swap\n")
    return 0
'''.replace('__ROOT__', root)
        expect_no_alt(exe, td, "fn_positive_swap", fn_pos, "PASS fn positive swap")

        # --- Positive swaps both ways (method) ---
        method_pos = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    let left_p = "__ROOT__/left_m.mt"
    let left_u = "file://__ROOT__/left_m.mt"
    let left_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let right_p = "__ROOT__/right_m.mt"
    let right_u = "file://__ROOT__/right_m.mt"
    let right_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let main_p = "__ROOT__/main_m.mt"
    let main_u = "file://__ROOT__/main_m.mt"
    let main_s = "import left_m as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(right_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 2
    h.swap_requested_decl_line = 5
    h.swap_requested_decl_column = 21
    h.swap_requested_owner_module = string.String.from_str("right_m")
    h.swap_requested_owner_name = string.String.from_str("Box")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.swap_attempted != 1 or h.swap_applied != 1:
        stdio.print("FAIL not applied\n")
        return 10
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL wrong stage\n")
        return 11
    stdio.print("PASS method positive swap\n")
    return 0
'''.replace('__ROOT__', root)
        expect_no_alt(exe, td, "method_positive_swap", method_pos, "PASS method positive swap")

        # --- Positive swap reverse (function: import right, swap to left) ---
        fn_pos_rev = r'''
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
    let main_p = "__ROOT__/main_r.mt"
    let main_u = "file://__ROOT__/main_r.mt"
    let main_s = "import right as b\n\nfunction main() -> int:\n    return b.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(left_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 1
    h.swap_requested_decl_line = 1
    h.swap_requested_decl_column = 17
    h.swap_requested_owner_module = string.String.from_str("")
    h.swap_requested_owner_name = string.String.from_str("")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 3, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.swap_attempted != 1 or h.swap_applied != 1:
        stdio.print("FAIL not applied\n")
        return 10
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL wrong stage\n")
        return 11
    stdio.print("PASS fn positive swap reverse\n")
    return 0
'''.replace('__ROOT__', root)
        expect_no_alt(exe, td, "fn_positive_swap_rev", fn_pos_rev, "PASS fn positive swap reverse")

        # --- Positive swap reverse (method) ---
        method_pos_rev = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename
function main() -> int:
    let left_p = "__ROOT__/left_m.mt"
    let left_u = "file://__ROOT__/left_m.mt"
    let left_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let right_p = "__ROOT__/right_m.mt"
    let right_u = "file://__ROOT__/right_m.mt"
    let right_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
    let main_p = "__ROOT__/main_mr.mt"
    let main_u = "file://__ROOT__/main_mr.mt"
    let main_s = "import right_m as b\n\nfunction main() -> int:\n    let y = b.Box(base = 5)\n    return y.BONUS()\n"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    ws.open(right_u, right_s)
    ws.set_document_version(right_p, 1)
    ws.open(main_u, main_s)
    ws.set_document_version(main_p, 1)
    ws.open(left_u, left_s)
    ws.set_document_version(left_p, 1)
    var h = rename.make_rename_test_hook(rename.FAULT_PROVIDER_SWAP)
    defer: rename.release_rename_test_hook(ref_of(h))
    h.swap_requested_provider = string.String.from_str(left_p)
    h.swap_requested_name = string.String.from_str("BONUS")
    h.swap_requested_kind = 2
    h.swap_requested_decl_line = 5
    h.swap_requested_decl_column = 21
    h.swap_requested_owner_module = string.String.from_str("left_m")
    h.swap_requested_owner_name = string.String.from_str("Box")
    rename.handle_rename_test_hook(ref_of(ws), main_u, 4, 13, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(h))
    if h.swap_attempted != 1 or h.swap_applied != 1:
        stdio.print("FAIL not applied\n")
        return 10
    if h.swap_refusal_stage != rename.SWAP_REFUSAL_ORIGIN_KEY_MISMATCH:
        stdio.print("FAIL wrong stage\n")
        return 11
    stdio.print("PASS method positive swap reverse\n")
    return 0
'''.replace('__ROOT__', root)
        expect_no_alt(exe, td, "method_positive_swap_rev", method_pos_rev, "PASS method positive swap reverse")

        print("OK foreign-provider regression")

if __name__ == "__main__":
    run(sys.argv[1])
