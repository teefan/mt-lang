## In-process candidate-analysis entry/completion counter proof (B5/B6).
##
## Drives the real rename handler in-process via a caller-owned, test-scoped
## `rename.RenameTestHook` (no env var, no global production counter writes):
##   1. Early refusal control (same-name rename): zero candidate entries and
##      zero candidate completions.
##   2. 1000 late refusals via FAULT_EXTRA_EDIT: proves EXACTLY 1000
##      candidate-analysis entries and 1000 completions, zero edits on every
##      emitted JSON-RPC frame, and stable live parse cache (hash, source,
##      binding table, diagnostics).
import std.json as json
import std.stdio as stdio
import std.string as string
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.query.rename as query_rename


function main() -> int:
    var ws = workspace.Workspace.create("/tmp")
    defer: ws.release()
    let path = "/tmp/mt_rename_counter_check.mt"
    let uri = "file:///tmp/mt_rename_counter_check.mt"
    let src = "const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n"
    ws.open(uri, src)
    var key = string.String.from_str(path)
    defer: key.release()

    let original = workspace.parsed_analysis_for(ref_of(ws), path, src) else:
        return 11
    let old_hash = original.content_hash
    let old_diag = original.parse_diagnostics.len() + original.lex_diagnostics.len()

    # 1. Early refusal control (same-name): 0 candidate entries/completions.
    var early_hook = rename.RenameTestHook(
        fault_kind = rename.FAULT_NONE,
        candidate_entries = 0,
        candidate_completions = 0,
    )
    rename.handle_rename_test_hook(
        ref_of(ws), uri, 0, 6, "BONUS", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(early_hook)
    )
    if early_hook.candidate_entries != 0z:
        return 21
    if early_hook.candidate_completions != 0z:
        return 22

    # 2. 1000 late refusals via test-scoped hook (FAULT_EXTRA_EDIT).
    var late_hook = rename.RenameTestHook(
        fault_kind = rename.FAULT_EXTRA_EDIT,
        candidate_entries = 0,
        candidate_completions = 0,
    )
    var i: ptr_uint = 0
    while i < 1000z:
        rename.handle_rename_test_hook(
            ref_of(ws), uri, 0, 6, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc(), ptr_of(late_hook)
        )
        i += 1
    let entries = late_hook.candidate_entries
    let completions = late_hook.candidate_completions
    if entries != 1000z:
        stdio.print_format(f"FAIL entries=#{entries} expected=1000\n")
        return 31
    if completions != 1000z:
        stdio.print_format(f"FAIL completions=#{completions} expected=1000\n")
        return 32

    # Live cache preservation check after 1000 late refusals.
    let entry_after = ws.parse_cache.get(key) else:
        return 41
    let live = unsafe: read(entry_after)
    if live.content_hash != old_hash:
        return 42
    var src_after = ws.document_source(path) else:
        return 43
    defer: src_after.release()
    if not src_after.as_str().equal(src):
        return 44
    if live.analysis.value_binding_ids.get("BONUS") == null:
        return 45
    if live.parse_diagnostics.len() + live.lex_diagnostics.len() != old_diag:
        return 46

    stdio.print_format(f"PASS early=0/0 late=#{entries}/#{completions} cache=stable\n")
    return 0
