## Permanent rename-service cache isolation and ownership test (M5.1.14).
##
## Drives the REAL rename handler (`rename.handle_rename` with the query-engine
## service) against a warmed in-memory workspace and proves:
##
##   1. Success path: a normal preview emits WorkspaceEdit edits while the live
##      parse-cache entry, backing source, binding table and diagnostics are
##      unchanged.
##   2. Refusal path: the explicit test entry point
##      `rename.handle_rename_test_inject_bad_plan` threads a malformed edit
##      plan below the early filters, so candidate verification runs an
##      isolated speculative analysis and then refuses.  The live cache entry,
##      source, bindings and diagnostics are still unchanged, and the emitted
##      response is a rename/incomplete error with zero edits.  No env var is
##      read by production request handling.
##
## The two framed JSON-RPC responses (success WorkspaceEdit, then error) are
## emitted on stdout and asserted by tools/rename_cache_isolation_check.py,
## which runs this binary and parses the wire output; exit code alone only
## encodes the live-cache preservation checks below.
##
## Exit codes:
##   0  both paths preserved the live workspace
##   11 initial parse failed
##   13 cache entry missing after success
##   42 content hash changed after success
##   43 content hash changed after refusal
##   44 live source changed
##   45 BONUS binding missing after success
##   46 BONUS binding missing after refusal
##   47 diagnostics changed
##   48 cache entry missing after refusal
##
## This is a service-boundary probe, not a unit test of parsed_analysis_for.
## The standalone cache.mt experiment (parsed_analysis_for called twice with
## different source) exits 42 by design: that caching API replaces the entry
## for a path.  The production rename preview never uses that API for the
## candidate; it uses speculative_analysis in a request-owned region, which is
## what this binary exercises.
import std.string as string
import std.json as json
import mtc.lsp.workspace as workspace
import mtc.lsp.rename as rename
import mtc.query.rename as query_rename


function main() -> int:
    var ws = workspace.Workspace.create("/tmp")
    defer: ws.release()
    let path = "/tmp/mt_rename_cache_isolation.mt"
    let uri = "file:///tmp/mt_rename_cache_isolation.mt"
    let src = "const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n"
    ws.open(uri, src)
    var key = string.String.from_str(path)
    defer: key.release()

    let original = workspace.parsed_analysis_for(ref_of(ws), path, src) else:
        return 11
    let old_hash = original.content_hash
    let old_diag = original.parse_diagnostics.len() + original.lex_diagnostics.len()
    let old_bonus = original.analysis.value_binding_ids.get("BONUS") != null

    # --- Success path: normal preview, edits emitted, cache untouched. ---
    rename.handle_rename(ref_of(ws), uri, 0, 6, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())

    let entry1 = ws.parse_cache.get(key) else:
        return 13
    let live1 = unsafe: read(entry1)
    if live1.content_hash != old_hash:
        return 42
    var src1 = ws.document_source(path) else:
        return 44
    defer: src1.release()
    if not src1.as_str().equal(src):
        return 44
    if live1.analysis.value_binding_ids.get("BONUS") == null:
        return 45
    let diag1 = live1.parse_diagnostics.len() + live1.lex_diagnostics.len()
    if diag1 != old_diag:
        return 47

    # --- Refusal path: malformed plan injected via the explicit test entry
    #     point; candidate analysis runs in an isolated region and refuses;
    #     the live workspace is still untouched. ---
    rename.handle_rename_test_inject_bad_plan(
        ref_of(ws), uri, 0, 6, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc()
    )

    let entry2 = ws.parse_cache.get(key) else:
        return 48
    let live2 = unsafe: read(entry2)
    if live2.content_hash != old_hash:
        return 43
    var src2 = ws.document_source(path) else:
        return 44
    defer: src2.release()
    if not src2.as_str().equal(src):
        return 44
    if live2.analysis.value_binding_ids.get("BONUS") == null:
        return 46
    let diag2 = live2.parse_diagnostics.len() + live2.lex_diagnostics.len()
    if diag2 != old_diag:
        return 47

    return 0
