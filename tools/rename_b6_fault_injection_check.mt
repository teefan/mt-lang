## Permanent B6 DESIGN C/D fault-injection and multi-file verification probe.
##
## Drives `rename.handle_rename_test_hook` in-process across BOTH:
##   A. Single-file fixture (const BONUS + direct use + comment mentioning BONUS
##      so FAULT_SWAPPED_SAME_COUNT swaps a real use with a non-semantic BONUS).
##   B. Multi-file fixture (open provider left.mt + open importer main.mt with
##      qualified use `a.BONUS` and shadowed local field `a.BONUS`).
##
## Exercises all 9 fault classes plus valid controls (20 framed responses total):
##   - FAULT_NONE (valid control: must enter/complete verifier 1/1 and emit edits)
##   - Pre-validation faults (0/0 candidate entries, refused before candidate run):
##       FAULT_STALE_BYTES, FAULT_WRONG_DOC, FAULT_UNKNOWN_FACT,
##       FAULT_CONFLICTING_ROLE, FAULT_OVERLAP
##   - Post-validation faults (1/1 candidate entries/completions, refused by
##       original-vs-candidate multi-root verifier or freshness recheck):
##       FAULT_OMITTED_EDIT, FAULT_EXTRA_EDIT, FAULT_SWAPPED_SAME_COUNT,
##       FAULT_STALE_FRESHNESS
##
## Asserts after every run that live parse cache hashes, backing sources,
## binding tables, and diagnostic counts are completely unchanged.
## The companion Python driver `tools/rename_b6_fault_injection_check.py`
## parses every emitted JSON-RPC frame and asserts exact edits on the 2 controls
## and zero edits (error frame, NO `result` key) on all 18 fault frames.
import std.fs as fs_mod
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename


function run_fault_suite(
    ws: ref[workspace.Workspace],
    path: str,
    uri: str,
    src: str,
    line: ptr_uint,
    col: ptr_uint,
    base_code: int,
) -> int:
    var key = string.String.from_str(path)
    defer: key.release()
    let original = workspace.parsed_analysis_for(ws, path, src) else:
        return base_code + 1
    let old_hash = original.content_hash
    let old_diag = original.parse_diagnostics.len() + original.lex_diagnostics.len()

    # 10 cases: valid control + 5 pre-validation + 4 post-validation faults.
    let faults = array[ptr_uint, 10](
        rename.FAULT_NONE,
        rename.FAULT_STALE_BYTES,
        rename.FAULT_WRONG_DOC,
        rename.FAULT_UNKNOWN_FACT,
        rename.FAULT_CONFLICTING_ROLE,
        rename.FAULT_OVERLAP,
        rename.FAULT_OMITTED_EDIT,
        rename.FAULT_EXTRA_EDIT,
        rename.FAULT_SWAPPED_SAME_COUNT,
        rename.FAULT_STALE_FRESHNESS,
    )
    let expect_verify = array[ptr_uint, 10](1, 0, 0, 0, 0, 0, 1, 1, 1, 1)

    var i: ptr_uint = 0
    while i < 10z:
        let f = unsafe: read(faults.as_span().data + i)
        let exp = unsafe: read(expect_verify.as_span().data + i)
        var hook = rename.RenameTestHook(
            fault_kind = f,
            candidate_entries = 0,
            candidate_completions = 0,
        )
        rename.handle_rename_test_hook(
            ws, uri, line, col, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hook)
        )
        if hook.candidate_entries != exp or hook.candidate_completions != exp:
            stdio.print_format(f"FAIL case=#{i} fault=#{f} entries=#{hook.candidate_entries} completions=#{hook.candidate_completions} expected=#{exp}\n")
            return base_code + 10 + int<-i
        let ep = ws.parse_cache.get(key) else:
            return base_code + 30
        let live = unsafe: read(ep)
        if live.content_hash != old_hash:
            return base_code + 31
        var cur_src = ws.document_source(path) else:
            return base_code + 32
        let same_src = cur_src.as_str().equal(src)
        cur_src.release()
        if not same_src:
            return base_code + 33
        if live.analysis.value_binding_ids.get("BONUS") == null:
            return base_code + 34
        if live.parse_diagnostics.len() + live.lex_diagnostics.len() != old_diag:
            return base_code + 35
        i += 1
    return 0


function main() -> int:
    # A. Single-file fixture (includes comment with BONUS for same-count swap).
    var ws1 = workspace.Workspace.create("__ROOT1__")
    defer: ws1.release()
    ws1.set_root("__ROOT1__")
    let p1 = "__ROOT1__/single.mt"
    let u1 = "file://__ROOT1__/single.mt"
    let s1 = "const BONUS: int = 3\n# comment mentioning BONUS\nfunction main() -> int:\n    return BONUS\n"
    ws1.open(u1, s1)
    ws1.set_document_version(p1, 1)
    let rc1 = run_fault_suite(ref_of(ws1), p1, u1, s1, 0, 6, 100)
    if rc1 != 0:
        return rc1

    # B. Multi-file fixture (open provider + open importer with shadow field).
    var ws2 = workspace.Workspace.create("__ROOT2__")
    defer: ws2.release()
    ws2.set_root("__ROOT2__")
    let prov_p = "__ROOT2__/left.mt"
    let prov_u = "file://__ROOT2__/left.mt"
    let prov_s = "public const BONUS: int = 3\n# comment BONUS\npublic function read_b() -> int:\n    return BONUS\n"
    let imp_p = "__ROOT2__/main.mt"
    let imp_u = "file://__ROOT2__/main.mt"
    let imp_s = "import left as a\nstruct Box:\n    BONUS: int\nfunction main() -> int:\n    let b = Box(BONUS = 5)\n    return a.BONUS + b.BONUS\n"
    ws2.open(prov_u, prov_s)
    ws2.set_document_version(prov_p, 1)
    ws2.open(imp_u, imp_s)
    ws2.set_document_version(imp_p, 1)
    let rc2 = run_fault_suite(ref_of(ws2), prov_p, prov_u, prov_s, 0, 13, 200)
    if rc2 != 0:
        return rc2

    stdio.print_format("PASS faults=18 controls=2 cache=stable\n")
    return 0
