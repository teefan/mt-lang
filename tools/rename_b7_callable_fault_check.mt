## B7 callable fault-injection probe.
##
## Runs the 9 hook fault classes on a cross-file CALLABLE rename (public
## function provider + open importer). Verifier must refuse every injected
## fault with zero edits and keep caches/buffers stable. Controls must
## produce exact edits.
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
        if live.parse_diagnostics.len() + live.lex_diagnostics.len() != old_diag:
            return base_code + 35
        i += 1
    return 0


function run_single_fault(
    ws: ref[workspace.Workspace],
    path: str,
    uri: str,
    src: str,
    line: ptr_uint,
    col: ptr_uint,
    fault_kind: ptr_uint,
    expect_verify: ptr_uint,
    base_code: int,
) -> int:
    var key = string.String.from_str(path)
    defer: key.release()
    let original = workspace.parsed_analysis_for(ws, path, src) else:
        return base_code + 1
    let old_hash = original.content_hash
    let old_diag = original.parse_diagnostics.len() + original.lex_diagnostics.len()
    var hook = rename.RenameTestHook(
        fault_kind = fault_kind,
        candidate_entries = 0,
        candidate_completions = 0,
    )
    rename.handle_rename_test_hook(
        ws, uri, line, col, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(hook)
    )
    if hook.candidate_entries != expect_verify or hook.candidate_completions != expect_verify:
        stdio.print_format(f"FAIL extra fault=#{fault_kind} entries=#{hook.candidate_entries} completions=#{hook.candidate_completions} expected=#{expect_verify}\n")
        return base_code + 2
    let ep = ws.parse_cache.get(key) else:
        return base_code + 3
    let live = unsafe: read(ep)
    if live.content_hash != old_hash:
        return base_code + 4
    var cur_src = ws.document_source(path) else:
        return base_code + 5
    let same_src = cur_src.as_str().equal(src)
    cur_src.release()
    if not same_src:
        return base_code + 6
    if live.parse_diagnostics.len() + live.lex_diagnostics.len() != old_diag:
        return base_code + 7
    return 0


function main() -> int:
    # A. Cross-file callable function: provider + open importer.
    var ws1 = workspace.Workspace.create("__ROOT1__")
    defer: ws1.release()
    ws1.set_root("__ROOT1__")
    let prov_p = "__ROOT1__/left.mt"
    let prov_u = "file://__ROOT1__/left.mt"
    let prov_s = "public function BONUS() -> int:\n    return 3\n# BONUS mention\n"
    let imp_p = "__ROOT1__/main.mt"
    let imp_u = "file://__ROOT1__/main.mt"
    let imp_s = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
    ws1.open(prov_u, prov_s)
    ws1.set_document_version(prov_p, 1)
    ws1.open(imp_u, imp_s)
    ws1.set_document_version(imp_p, 1)
    # Rename from use site in main (line 3, col 13 = 'B' of BONUS).
    let rc1 = run_fault_suite(ref_of(ws1), imp_p, imp_u, imp_s, 3, 13, 100)
    if rc1 != 0:
        return rc1
    # Extra: structurally valid comment edit must be rejected by semantic verifier.
    let rc1c = run_single_fault(ref_of(ws1), imp_p, imp_u, imp_s, 3, 13, rename.FAULT_EXTRA_COMMENT_EDIT, 1, 150)
    if rc1c != 0:
        return rc1c

    # B. Cross-file callable method: provider + open importer.
    var ws2 = workspace.Workspace.create("__ROOT2__")
    defer: ws2.release()
    ws2.set_root("__ROOT2__")
    let prov2_p = "__ROOT2__/left.mt"
    let prov2_u = "file://__ROOT2__/left.mt"
    let prov2_s = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n# BONUS mention\n"
    let imp2_p = "__ROOT2__/main.mt"
    let imp2_u = "file://__ROOT2__/main.mt"
    let imp2_s = "import left as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
    ws2.open(prov2_u, prov2_s)
    ws2.set_document_version(prov2_p, 1)
    ws2.open(imp2_u, imp2_s)
    ws2.set_document_version(imp2_p, 1)
    # Rename from use site in main (line 4, col 13 = 'B' of BONUS).
    let rc2 = run_fault_suite(ref_of(ws2), imp2_p, imp2_u, imp2_s, 4, 13, 200)
    if rc2 != 0:
        return rc2
    # Extra: structurally valid comment edit must be rejected by semantic verifier.
    let rc2c = run_single_fault(ref_of(ws2), imp2_p, imp2_u, imp2_s, 4, 13, rename.FAULT_EXTRA_COMMENT_EDIT, 1, 250)
    if rc2c != 0:
        return rc2c

    stdio.print_format("PASS faults=20 controls=2 cache=stable\n")
    return 0
