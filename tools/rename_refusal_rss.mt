## Permanent refusal-after-candidate RSS / region-teardown loop (M5.1.15).
##
## Drives the REAL rename handler through the explicit in-process test entry
## point `rename.handle_rename_test_inject_bad_plan` with the injection flag
## true.  Each request threads a malformed edit span below the early filters,
## so it enters `candidate_binding_preserved`, runs an isolated speculative
## analysis inside a request-owned region, refuses AFTER candidate
## verification (rename/incomplete, zero edits), and tears the region down via
## its deferred end/release_all.  This is the after-candidate refusal loop; the
## seam-free early local-collision refusal loop lives in
## tools/rename_memory_check.py over stdio.  The env injection seam was removed
## from production request handling (MTC_TEST_INJECT_BAD_PLAN is ignored), so
## the explicit in-process entry point is the only deterministic trigger.
##
## The probe loops N refusals against one warmed workspace, then asserts the
## live parse-cache entry, source, BONUS binding and diagnostics are unchanged,
## so repeated candidate-region teardown cannot corrupt the live document.  The
## N error frames are drained and RSS-sampled by tools/rename_memory_check.py,
## which builds this probe `--single-file` (the default split-C backend has a
## pre-existing unit-ordering typedef issue for compiler-importing tools).
##
## Exit codes (mirror rename_cache_isolation.mt):
##   0  loop completed and the live workspace was preserved
##   11 initial parse failed
##   43 content hash changed after the refusal loop
##   44 live source changed
##   46 BONUS binding missing after the refusal loop
##   47 diagnostics changed
##   48 cache entry missing after the refusal loop
import std.string as string
import std.json as json
import mtc.lsp.workspace as workspace
import mtc.lsp.rename as rename
import mtc.query.rename as query_rename


function main() -> int:
    var ws = workspace.Workspace.create("/tmp")
    defer: ws.release()
    let path = "/tmp/mt_rename_refusal_rss.mt"
    let uri = "file:///tmp/mt_rename_refusal_rss.mt"
    let src = "const BONUS: int = 3\n\nfunction main() -> int:\n    return BONUS\n"
    ws.open(uri, src)
    var key = string.String.from_str(path)
    defer: key.release()

    let original = workspace.parsed_analysis_for(ref_of(ws), path, src) else:
        return 11
    let old_hash = original.content_hash
    let old_diag = original.parse_diagnostics.len() + original.lex_diagnostics.len()

    # Repeated post-candidate refusals: each enters and releases the candidate
    # region.  The malformed plan is injected per request and never mutates the
    # live workspace; the preview is read-only and the speculative analysis
    # runs on an in-region candidate string, never on the open buffer.
    var i: ptr_uint = 0
    while i < 1000:
        rename.handle_rename_test_inject_bad_plan(
            ref_of(ws), uri, 0, 6, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc()
        )
        i += 1

    let entry = ws.parse_cache.get(key) else:
        return 48
    let live = unsafe: read(entry)
    if live.content_hash != old_hash:
        return 43
    var src_now = ws.document_source(path) else:
        return 44
    defer: src_now.release()
    if not src_now.as_str().equal(src):
        return 44
    if live.analysis.value_binding_ids.get("BONUS") == null:
        return 46
    let diag = live.parse_diagnostics.len() + live.lex_diagnostics.len()
    if diag != old_diag:
        return 47
    return 0
