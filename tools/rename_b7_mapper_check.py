#!/usr/bin/env python3
"""Direct differential/oracle checks for B7 callable span mappers."""
import os, subprocess, sys, tempfile, shutil
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

PROBE = r'''
import std.stdio as stdio
import std.string as string
import std.vec as vec
import std.map as map_mod
import mtc.lsp.rename as rename
import mtc.lsp.utils as utils
import mtc.lsp.navigation as navigation
import mtc.loader.path_resolver as resolver

function make_plan(new_name: str) -> rename.RenamePlan:
    return rename.RenamePlan(
        callable = true,
        edits = vec.Vec[rename.RenamePlanEdit].create(),
        old_name = "BONUS",
        new_name = new_name,
        decl_doc_index = 0,
        decl_line = 1,
        decl_column = 1,
        has_decl = true,
        validated = true,
    )

function push_edit(plan: ref[rename.RenamePlan], doc_index: ptr_uint, line: ptr_uint, column: ptr_uint, start_byte: ptr_uint, length: ptr_uint) -> void:
    plan.edits.push(rename.RenamePlanEdit(
        doc_index = doc_index, line = line, column = column,
        start_byte = start_byte, length = length,
        role = 4, binding_id = 0, provider_doc_index = 0,
    ))

function fail(msg: str) -> int:
    stdio.print("FAIL ")
    stdio.print(msg)
    stdio.print("\n")
    return 1

function expect_map(
    label: str,
    orig: str,
    cand: str,
    plan: ref[rename.RenamePlan],
    doc_index: ptr_uint,
    line: ptr_uint,
    column: ptr_uint,
    want_ok: bool,
    want_line: ptr_uint,
    want_col: ptr_uint,
    want_edited: bool,
) -> int:
    var orig_starts = utils.build_line_starts(orig)
    var cand_starts = utils.build_line_starts(cand)
    defer:
        orig_starts.release()
        cand_starts.release()
    let a = rename.map_orig_span_to_cand(orig_starts.as_span(), cand_starts.as_span(), orig, cand, plan, doc_index, line, column)
    var idx = rename.build_doc_delta_index(plan, doc_index)
    defer: rename.release_doc_delta_index(ref_of(idx))
    let b = rename.map_orig_span_to_cand_indexed(orig_starts.as_span(), cand_starts.as_span(), orig, cand, plan, ref_of(idx), line, column)
    if a.ok != b.ok or a.line != b.line or a.column != b.column or a.is_edited != b.is_edited:
        return fail(label)
    if a.ok != want_ok:
        return fail(label)
    if not want_ok:
        return 0
    if a.line != want_line or a.column != want_col or a.is_edited != want_edited:
        return fail(label)
    return 0

function case_nl_alias() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    return expect_map("nl-alias", "a\nb", "a\nb", ref_of(plan), 0, 1, 3, false, 0, 0, false)
function case_nl_eol() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    return expect_map("nl-eol-boundary", "a\nb", "a\nb", ref_of(plan), 0, 1, 2, true, 1, 2, false)
function case_nl_line2() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    return expect_map("nl-line2", "a\nb", "a\nb", ref_of(plan), 0, 2, 1, true, 2, 1, false)
function case_crlf_alias() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    return expect_map("crlf-alias", "a\r\nb", "a\r\nb", ref_of(plan), 0, 1, 3, false, 0, 0, false)
function case_crlf_eol() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    return expect_map("crlf-eol", "a\r\nb", "a\r\nb", ref_of(plan), 0, 1, 2, true, 1, 2, false)
function case_empty() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    return expect_map("empty", "", "", ref_of(plan), 0, 1, 1, true, 1, 1, false)
function case_zero() -> int:
    var plan = make_plan("X")
    defer: plan.edits.release()
    var orig_starts = utils.build_line_starts("ab")
    var cand_starts = utils.build_line_starts("ab")
    defer:
        orig_starts.release()
        cand_starts.release()
    let a = rename.map_orig_span_to_cand(orig_starts.as_span(), cand_starts.as_span(), "ab", "ab", ref_of(plan), 0, 0, 1)
    var idx = rename.build_doc_delta_index(ref_of(plan), 0)
    defer: rename.release_doc_delta_index(ref_of(idx))
    let b = rename.map_orig_span_to_cand_indexed(orig_starts.as_span(), cand_starts.as_span(), "ab", "ab", ref_of(plan), ref_of(idx), 0, 1)
    if a.ok or b.ok:
        return fail("zero-line")
    return 0
function case_oob_line() -> int:
    var plan = make_plan("X")
    defer: plan.edits.release()
    return expect_map("oob-line", "ab", "ab", ref_of(plan), 0, 5, 1, false, 0, 0, false)
function case_extreme_col() -> int:
    var plan = make_plan("X")
    defer: plan.edits.release()
    return expect_map("extreme-col", "ab", "ab", ref_of(plan), 0, 1, 999999, false, 0, 0, false)
function case_edit_span() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    push_edit(ref_of(plan), 0, 1, 3, 2, 5)
    let orig = "xxBONUSyy"
    let cand = "xxREWARDyy"
    let r0 = expect_map("edit-start", orig, cand, ref_of(plan), 0, 1, 3, true, 1, 3, true)
    if r0 != 0: return r0
    let r1 = expect_map("edit-interior", orig, cand, ref_of(plan), 0, 1, 4, false, 0, 0, false)
    if r1 != 0: return r1
    return expect_map("edit-exclusive-end", orig, cand, ref_of(plan), 0, 1, 8, true, 1, 9, false)
function case_adjacent() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    push_edit(ref_of(plan), 0, 1, 1, 0, 5)
    push_edit(ref_of(plan), 0, 1, 6, 5, 5)
    let orig = "BONUSBONUS"
    let cand = "REWARDREWARD"
    let r0 = expect_map("adj-first-start", orig, cand, ref_of(plan), 0, 1, 1, true, 1, 1, true)
    if r0 != 0: return r0
    let r1 = expect_map("adj-first-end-exclusive", orig, cand, ref_of(plan), 0, 1, 6, true, 1, 7, true)
    if r1 != 0: return r1
    return expect_map("adj-second-start", orig, cand, ref_of(plan), 0, 1, 6, true, 1, 7, true)
function case_shifts() -> int:
    var plan_grow = make_plan("LONGNAME")
    defer: plan_grow.edits.release()
    push_edit(ref_of(plan_grow), 0, 1, 1, 0, 2)
    let r0 = expect_map("grow-shift", "ab cd", "LONGNAME cd", ref_of(plan_grow), 0, 1, 4, true, 1, 10, false)
    if r0 != 0: return r0
    var plan_shrink = make_plan("X")
    defer: plan_shrink.edits.release()
    push_edit(ref_of(plan_shrink), 0, 1, 1, 0, 5)
    return expect_map("shrink-shift", "BONUS cd", "X cd", ref_of(plan_shrink), 0, 1, 7, true, 1, 3, false)
function case_eof() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    let r = expect_map("last-byte", "abc", "abc", ref_of(plan), 0, 1, 4, true, 1, 4, false)
    if r != 0: return r
    return expect_map("past-eof", "abc", "abc", ref_of(plan), 0, 1, 5, false, 0, 0, false)
function case_other_doc() -> int:
    var plan = make_plan("REWARD")
    defer: plan.edits.release()
    push_edit(ref_of(plan), 1, 1, 1, 0, 5)
    return expect_map("other-doc", "BONUS", "BONUS", ref_of(plan), 0, 1, 1, true, 1, 1, false)
function case_two_edits() -> int:
    var plan = make_plan("X")
    defer: plan.edits.release()
    push_edit(ref_of(plan), 0, 1, 1, 0, 2)
    push_edit(ref_of(plan), 0, 1, 4, 3, 2)
    return expect_map("two-edits", "ab cd ef", "X X ef", ref_of(plan), 0, 1, 7, true, 1, 5, false)

function make_snapshot_one(src: str) -> navigation.FrozenProgramSnapshot:
    var docs = vec.Vec[navigation.FrozenDoc].create()
    var roots = vec.Vec[string.String].create()
    docs.push(navigation.FrozenDoc(
        path = string.String.from_str("p.mt"),
        canonical_path = string.String.from_str("p.mt"),
        is_open = true,
        has_source = true,
        source = string.String.from_str(src),
        content_hash = 0,
        has_version = false,
        version = 0,
        roots = roots,
        has_unresolved_import = false,
    ))
    return navigation.FrozenProgramSnapshot(
        docs = docs,
        edges = vec.Vec[navigation.FrozenEdge].create(),
        rev_indices = vec.Vec[ptr_uint].create(),
        open_overrides = map_mod.Map[string.String, string.String].create(),
        platform = resolver.Platform.linux,
        dependency_resolution_mode = string.String.from_str("explicit"),
        position_encoding_utf16 = false,
        provider_index = 0,
        has_provider = true,
        incomplete = false,
    )

function case_reversed_then_sorted() -> int:
    # reversed discovery order -> real validator canonicalizes; mapping must succeed.
    var plan = make_plan("X")
    defer: plan.edits.release()
    # source "BONUS cd BONUS": "BONUS" at (1,1) start 0 len 5, "BONUS" at (1,10) start 9 len 5
    plan.old_name = "BONUS"
    plan.new_name = "X"
    plan.decl_doc_index = 0
    plan.decl_line = 1
    plan.decl_column = 1
    plan.has_decl = true
    plan.validated = false
    # reversed: later edit first
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=10, start_byte=9, length=5, role=4, binding_id=0, provider_doc_index=0))
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=5, role=1, binding_id=0, provider_doc_index=0))
    var snap = make_snapshot_one("BONUS cd BONUS")
    defer: snap.release()
    if not rename.validate_rename_plan(ref_of(plan), ref_of(snap)):
        return fail("reversed-then-sorted: validator rejected valid reversed edits")
    if not plan.validated or plan.edits.len() != 2:
        return fail("reversed-then-sorted: not validated/canonicalized")
    let e0 = unsafe: read(plan.edits.data + 0)
    let e1 = unsafe: read(plan.edits.data + 1)
    if e0.start_byte != 0 or e1.start_byte != 9:
        return fail("reversed-then-sorted: not canonical order")
    if e0.role != 1 or e1.role != 4:
        return fail("reversed-then-sorted: roles scrambled")
    # 'c' at orig line 1 col 7 maps to line 1 col 3 in "X cd X"
    return expect_map("reversed-then-sorted", "BONUS cd BONUS", "X cd X", ref_of(plan), 0, 1, 7, true, 1, 3, false)

function case_malformed_large_values() -> int:
    # validation must reject malformed/representability-bad edits before any mapping/indexing.
    var snap = make_snapshot_one("ab cd ef")
    defer: snap.release()
    # start_byte beyond source length
    var p1 = make_plan("ab")
    p1.old_name = "ab"
    p1.new_name = "X"
    p1.decl_doc_index = 0
    p1.decl_line = 1
    p1.decl_column = 1
    p1.has_decl = true
    p1.validated = false
    p1.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=999999, length=2, role=1, binding_id=0, provider_doc_index=0))
    if rename.validate_rename_plan(ref_of(p1), ref_of(snap)):
        p1.edits.release()
        return fail("malformed-large: accepted start beyond source")
    p1.edits.release()
    # length beyond source length minus start (end overflow by addition)
    var p2 = make_plan("ab")
    p2.old_name = "ab"
    p2.new_name = "X"
    p2.decl_doc_index = 0
    p2.decl_line = 1
    p2.decl_column = 1
    p2.has_decl = true
    p2.validated = false
    p2.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=999999, role=1, binding_id=0, provider_doc_index=0))
    if rename.validate_rename_plan(ref_of(p2), ref_of(snap)):
        p2.edits.release()
        return fail("malformed-large: accepted length overflow")
    p2.edits.release()
    # maximum representable offset/length (ptr_uint max) must be rejected, never indexed.
    let maxv: ptr_uint = 0 - 1
    var p3 = make_plan("ab")
    p3.old_name = "ab"
    p3.new_name = "X"
    p3.decl_doc_index = 0
    p3.decl_line = 1
    p3.decl_column = 1
    p3.has_decl = true
    p3.validated = false
    p3.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=maxv, length=2, role=1, binding_id=0, provider_doc_index=0))
    if rename.validate_rename_plan(ref_of(p3), ref_of(snap)):
        p3.edits.release()
        return fail("malformed-large: accepted max start")
    p3.edits.release()
    var p4 = make_plan("ab")
    p4.old_name = "ab"
    p4.new_name = "X"
    p4.decl_doc_index = 0
    p4.decl_line = 1
    p4.decl_column = 1
    p4.has_decl = true
    p4.validated = false
    p4.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=maxv, role=1, binding_id=0, provider_doc_index=0))
    if rename.validate_rename_plan(ref_of(p4), ref_of(snap)):
        p4.edits.release()
        return fail("malformed-large: accepted max length")
    p4.edits.release()
    return 0

function make_snapshot_two(src0: str, src1: str) -> navigation.FrozenProgramSnapshot:
    var docs = vec.Vec[navigation.FrozenDoc].create()
    var roots0 = vec.Vec[string.String].create()
    docs.push(navigation.FrozenDoc(
        path = string.String.from_str("p0.mt"),
        canonical_path = string.String.from_str("p0.mt"),
        is_open = true,
        has_source = true,
        source = string.String.from_str(src0),
        content_hash = 0,
        has_version = false,
        version = 0,
        roots = roots0,
        has_unresolved_import = false,
    ))
    var roots1 = vec.Vec[string.String].create()
    docs.push(navigation.FrozenDoc(
        path = string.String.from_str("p1.mt"),
        canonical_path = string.String.from_str("p1.mt"),
        is_open = true,
        has_source = true,
        source = string.String.from_str(src1),
        content_hash = 0,
        has_version = false,
        version = 0,
        roots = roots1,
        has_unresolved_import = false,
    ))
    return navigation.FrozenProgramSnapshot(
        docs = docs,
        edges = vec.Vec[navigation.FrozenEdge].create(),
        rev_indices = vec.Vec[ptr_uint].create(),
        open_overrides = map_mod.Map[string.String, string.String].create(),
        platform = resolver.Platform.linux,
        dependency_resolution_mode = string.String.from_str("explicit"),
        position_encoding_utf16 = false,
        provider_index = 0,
        has_provider = true,
        incomplete = false,
    )

function case_duplicate_dedup_count() -> int:
    # Identical duplicate facts must be deduped (counted once), not rejected.
    var plan = make_plan("X")
    defer: plan.edits.release()
    plan.old_name = "BONUS"
    plan.new_name = "X"
    plan.decl_doc_index = 0
    plan.decl_line = 1
    plan.decl_column = 1
    plan.has_decl = true
    plan.validated = false
    # decl at (1,1) start 0
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=5, role=1, binding_id=0, provider_doc_index=0))
    # identical duplicate decl fact
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=5, role=1, binding_id=0, provider_doc_index=0))
    # second unique edit later in same doc
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=10, start_byte=9, length=5, role=4, binding_id=0, provider_doc_index=0))
    # duplicate of second
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=10, start_byte=9, length=5, role=4, binding_id=0, provider_doc_index=0))
    var snap = make_snapshot_one("BONUS cd BONUS")
    defer: snap.release()
    if not rename.validate_rename_plan(ref_of(plan), ref_of(snap)):
        return fail("duplicate-dedup: validator rejected identical duplicates")
    if not plan.validated or plan.edits.len() != 2:
        return fail("duplicate-dedup: duplicates not deduped")
    let e0 = unsafe: read(plan.edits.data + 0)
    let e1 = unsafe: read(plan.edits.data + 1)
    if e0.start_byte != 0 or e1.start_byte != 9:
        return fail("duplicate-dedup: wrong surviving edits")
    return 0

function case_mixed_doc_boundary() -> int:
    # Mixed-document plan: per-doc shift/count is independent and reset on doc change.
    var plan = make_plan("X")
    defer: plan.edits.release()
    plan.old_name = "BONUS"
    plan.new_name = "X"
    plan.decl_doc_index = 0
    plan.decl_line = 1
    plan.decl_column = 1
    plan.has_decl = true
    plan.validated = false
    # doc 0 decl
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=5, role=1, binding_id=0, provider_doc_index=0))
    # doc 1 reference (out of doc order on purpose to exercise sort+reset)
    plan.edits.push(rename.RenamePlanEdit(doc_index=1, line=1, column=1, start_byte=0, length=5, role=4, binding_id=0, provider_doc_index=0))
    # doc 0 second edit (reversed order relative to doc 1 push)
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=10, start_byte=9, length=5, role=4, binding_id=0, provider_doc_index=0))
    var snap = make_snapshot_two("BONUS cd BONUS", "BONUS")
    defer: snap.release()
    if not rename.validate_rename_plan(ref_of(plan), ref_of(snap)):
        return fail("mixed-doc: validator rejected valid mixed-doc plan")
    if not plan.validated or plan.edits.len() != 3:
        return fail("mixed-doc: wrong edit count")
    let a = unsafe: read(plan.edits.data + 0)
    let b = unsafe: read(plan.edits.data + 1)
    let c = unsafe: read(plan.edits.data + 2)
    if a.doc_index != 0 or b.doc_index != 0 or c.doc_index != 1:
        return fail("mixed-doc: not canonical doc order")
    if a.start_byte != 0 or b.start_byte != 9 or c.start_byte != 0:
        return fail("mixed-doc: wrong canonical offsets")
    return 0

function case_mixed_doc_duplicate() -> int:
    # Duplicate in mixed-doc plan: deduped per doc identity, not cross-doc.
    var plan = make_plan("X")
    defer: plan.edits.release()
    plan.old_name = "BONUS"
    plan.new_name = "X"
    plan.decl_doc_index = 0
    plan.decl_line = 1
    plan.decl_column = 1
    plan.has_decl = true
    plan.validated = false
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=5, role=1, binding_id=0, provider_doc_index=0))
    plan.edits.push(rename.RenamePlanEdit(doc_index=0, line=1, column=1, start_byte=0, length=5, role=1, binding_id=0, provider_doc_index=0))
    plan.edits.push(rename.RenamePlanEdit(doc_index=1, line=1, column=1, start_byte=0, length=5, role=4, binding_id=0, provider_doc_index=0))
    plan.edits.push(rename.RenamePlanEdit(doc_index=1, line=1, column=1, start_byte=0, length=5, role=4, binding_id=0, provider_doc_index=0))
    var snap = make_snapshot_two("BONUS", "BONUS")
    defer: snap.release()
    if not rename.validate_rename_plan(ref_of(plan), ref_of(snap)):
        return fail("mixed-doc-dup: validator rejected dedupable mixed-doc plan")
    if plan.edits.len() != 2:
        return fail("mixed-doc-dup: wrong deduped count")
    let a = unsafe: read(plan.edits.data + 0)
    let b = unsafe: read(plan.edits.data + 1)
    if a.doc_index != 0 or b.doc_index != 1:
        return fail("mixed-doc-dup: wrong docs")
    return 0

function main() -> int:
    var r = case_nl_alias()
    if r != 0: return r
    r = case_nl_eol()
    if r != 0: return r
    r = case_nl_line2()
    if r != 0: return r
    r = case_crlf_alias()
    if r != 0: return r
    r = case_crlf_eol()
    if r != 0: return r
    r = case_empty()
    if r != 0: return r
    r = case_zero()
    if r != 0: return r
    r = case_oob_line()
    if r != 0: return r
    r = case_extreme_col()
    if r != 0: return r
    r = case_edit_span()
    if r != 0: return r
    r = case_adjacent()
    if r != 0: return r
    r = case_reversed_then_sorted()
    if r != 0: return r
    r = case_malformed_large_values()
    if r != 0: return r
    r = case_duplicate_dedup_count()
    if r != 0: return r
    r = case_mixed_doc_boundary()
    if r != 0: return r
    r = case_mixed_doc_duplicate()
    if r != 0: return r
    r = case_shifts()
    if r != 0: return r
    r = case_eof()
    if r != 0: return r
    r = case_other_doc()
    if r != 0: return r
    r = case_two_edits()
    if r != 0: return r
    stdio.print("PASS mapper direct\n")
    return 0
'''

def _coord(raw, pos):
    return raw[:pos].count(b'\n') + 1, pos - raw.rfind(b'\n', 0, pos)

def _literal(b):
    import json
    return json.dumps(b.decode(), ensure_ascii=False)

def _oracle_scenario(k, source, replacement):
    raw = source.encode()
    out = b''
    mapping = {}
    ranges = []
    i = 0
    while i < len(raw):
        edited = raw.startswith(b'BONUS', i)
        mapping[i] = (len(out), edited)
        if edited:
            ranges.append(i)
            out += replacement.encode()
            i += 5
        else:
            out += raw[i:i+1]
            i += 1
    mapping[len(raw)] = (len(out), False)
    result = [f'function oracle_{k}() -> int:',
              f'    var plan = make_plan("{replacement}")',
              '    defer: plan.edits.release()',
              '    push_edit(ref_of(plan), 0, 1, 1, 0, 5)']
    for start in ranges:
        l, c = _coord(raw, start)
        result.append(f'    push_edit(ref_of(plan), 1, {l}, {c}, {start}, 5)')
    result.append('    push_edit(ref_of(plan), 2, 1, 1, 0, 5)')
    for pos in range(len(raw) + 1):
        l, c = _coord(raw, pos)
        valid = pos in mapping and not (pos and raw[pos-1:pos+1] == b'\r\n')
        m, edit = mapping.get(pos, (0, False))
        ll, cc = _coord(out, m) if valid else (0, 0)
        result.append(
            f'    if expect_map("oracle{k}-byte{pos}", {_literal(raw)}, {_literal(out)}, ref_of(plan), 1, {l}, {c}, {str(valid).lower()}, {ll}, {cc}, {str(edit and valid).lower()}) != 0: return 1'
        )
    result.append('    return 0')
    return '\n'.join(result)

def _oracle_cases():
    cases = [_oracle_scenario(i, s, r) for i, (s, r) in enumerate([
        ('BONUSBONUS', 'X'),
        ('BONUSBONUS', 'REWARD'),
        ('🍵 BONUS\r\nBONUS.BONUS\r\n', 'PRIZE'),
        ('café BONUS\nBONUSBONUS', 'ELONGATED_REWARD'),
        ('BONUS' * 8 + '\nend', 'X'),
        ('', 'X'),
        ('a\r\nb\n', 'REWARD'),
    ])]
    body = '\n\n'.join(cases)
    calls = ''.join(f'    if oracle_{i}() != 0: return 1\n' for i in range(len(cases)))
    count = sum(c.count('if expect_map') for c in cases)
    return body, calls, count

def run(exe):
    body, calls, count = _oracle_cases()
    probe = PROBE.split('function main()')[0] + body + '''

function main() -> int:
    if not rename.shift_fits(1, 32769, 65535, 65536): return fail("growth below limit")
    if rename.shift_fits(1, 32769, 65536, 65536): return fail("growth overflow")
    if rename.shift_fits(32769, 1, 65536, 2147549184z): return fail("shrink overflow")
    if not rename.shift_fits(1, 2, 2147483647z, 2147483647z): return fail("exact limit")
    if not rename.shift_fits(5, 5, 8, 40): return fail("equal lengths")
    let max_size: ptr_uint = 0 - 1
    if rename.shift_fits(1, 2, 1, max_size): return fail("size overflow")

''' + calls + PROBE.split('function main() -> int:')[1]
    print(f'{count} independently computed byte positions')
    with tempfile.TemporaryDirectory(prefix="mt_b7_mapper_") as td:
        # copy src tree and make mapper symbols public
        src = os.path.join(td, "src")
        shutil.copytree(os.path.join(REPO, "projects/mtc/src"), src)
        rename_mt = os.path.join(src, "mtc/lsp/rename.mt")
        s = open(rename_mt).read()
        for old, new in [
            ("function shift_fits(", "public function shift_fits("),
            ("struct MappedPosition:", "public struct MappedPosition:"),
            ("struct DocDeltaIndex:", "public struct DocDeltaIndex:"),
            ("function map_orig_span_to_cand_indexed(", "public function map_orig_span_to_cand_indexed("),
            ("function map_orig_span_to_cand(", "public function map_orig_span_to_cand("),
            ("function build_doc_delta_index(", "public function build_doc_delta_index("),
            ("function release_doc_delta_index(", "public function release_doc_delta_index("),
        ]:
            if new in s:
                continue
            assert old in s, old
            s = s.replace(old, new)
        open(rename_mt, "w").write(s)

        probe_mt = os.path.join(td, "probe.mt")
        probe_bin = os.path.join(td, "probe")
        with open(probe_mt, "w") as f: f.write(probe)
        b = subprocess.run([exe, "build", probe_mt, "-I", src, "-I", REPO, "--single-file", "--no-cache", "-o", probe_bin], capture_output=True, text=True, timeout=240)
        if b.returncode != 0:
            print(b.stdout)
            print(b.stderr)
            raise SystemExit(f"build failed rc={b.returncode}")
        r = subprocess.run([probe_bin], capture_output=True, text=True, timeout=120)
        print(r.stdout, end="")
        if r.returncode != 0:
            print(r.stderr)
            raise SystemExit(f"run failed rc={r.returncode}")
        if "PASS mapper direct" not in r.stdout:
            raise SystemExit("missing PASS marker")

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: rename_b7_mapper_check.py /abs/path/to/mtc", file=sys.stderr)
        sys.exit(2)
    run(sys.argv[1])
