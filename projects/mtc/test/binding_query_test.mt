## Native regression tests for M5.3A shared read-only local binding discovery.
## The query resolves one ordinary function-local `let`/`var` binding and
## returns owned declaration/occurrence facts without edits or write authority.
## Run with: mtc test projects/mtc

import std.crypto as crypto
import std.fs as fs
import std.path as path_ops
import std.str as text_ops
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.lsp.rename as rename_mod
import mtc.query.binding as binding_query
import mtc.query.rename as rename_query
import mtc.query.rename_scope as rename_scope

const TEST_OPTIONS_MODE: str = "auto"


function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


function remove_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function write_in(root: str, rel: str, content: str) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("fixture dirs")
    fs.write_text(path.as_str(), content).expect("fixture write")


function make_package(prefix: str, source: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"scorelib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(root.as_str(), "src/score.mt", source)
    return root


function inspect_binding_with_overrides(
    root: str,
    rel: str,
    line: ptr_uint,
    column: ptr_uint,
    overrides: span[rename_mod.RenameSourceOverride],
) -> binding_query.LocalBindingResult:
    var path = path_ops.join(root, rel)
    defer: path.release()
    var source = fs.read_text(path.as_str()).expect("fixture read")
    defer: source.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    return binding_query.inspect_local_binding(
        source.as_str(), path.as_str(), rel, root, line, column,
        resolver.Platform.linux, TEST_OPTIONS_MODE, roots.as_span(), overrides,
    )


function inspect_binding(
    root: str,
    rel: str,
    line: ptr_uint,
    column: ptr_uint,
) -> binding_query.LocalBindingResult:
    var empty = vec.Vec[rename_mod.RenameSourceOverride].create()
    defer: empty.release()
    return inspect_binding_with_overrides(root, rel, line, column, empty.as_span())


function range_key(r: binding_query.BindingRange) -> string.String:
    var s = string.String.create()
    s.append_format(f"L#{r.line}:C#{r.column}@#{r.start_byte}..#{r.end_byte}")
    return s


function occs_text(result: ref[binding_query.LocalBindingResult]) -> string.String:
    var buf = string.String.create()
    var i: ptr_uint = 0
    while i < result.occurrences.len():
        let p = result.occurrences.get(i) else:
            break
        let r = unsafe: read(p)
        if i > 0:
            buf.append("|")
        var k = range_key(r)
        buf.append(k.as_str())
        k.release()
        i += 1
    return buf


## A refused result must publish no semantic ranges at all: no declaration,
## no selected range, no occurrences. Source identity/spelling may survive.
function expect_refused_clean(result: ref[binding_query.LocalBindingResult]) -> void:
    expect(not result.ok, "refused result ok must be false")
    expect(not result.complete, "refused result complete must be false")
    expect(result.declaration.line == 0, "refused declaration line must be zero")
    expect(result.declaration.column == 0, "refused declaration column must be zero")
    expect(result.declaration.start_byte == 0, "refused declaration start_byte must be zero")
    expect(result.declaration.end_byte == 0, "refused declaration end_byte must be zero")
    expect(result.selected.line == 0, "refused selected line must be zero")
    expect(result.selected.column == 0, "refused selected column must be zero")
    expect(result.selected.start_byte == 0, "refused selected start_byte must be zero")
    expect(result.selected.end_byte == 0, "refused selected end_byte must be zero")
    expect(result.occurrences.len() == 0, "refused result must have zero occurrences")


function expect_diag_code(result: ref[binding_query.LocalBindingResult], expected: str, label: str) -> void:
    expect(result.diagnostics.len() > 0, label)
    let diag_ptr = result.diagnostics.get(0) else:
        expect(false, label)
        return
    let diag = unsafe: read(diag_ptr)
    expect(diag.code.as_str().equal(expected), label)
    expect(diag.severity.as_str().equal("error"), label)


function expect_range(
    r: binding_query.BindingRange,
    line: ptr_uint,
    column: ptr_uint,
    start_byte: ptr_uint,
    end_byte: ptr_uint,
    label: str,
) -> void:
    expect(r.line == line, label)
    expect(r.column == column, label)
    expect(r.start_byte == start_byte, label)
    expect(r.end_byte == end_byte, label)


function occurrence_range(result: ref[binding_query.LocalBindingResult], index: ptr_uint) -> binding_query.BindingRange:
    let occ_ptr = result.occurrences.get(index) else:
        return binding_query.BindingRange(start_byte = 0, end_byte = 0, line = 0, column = 0)
    return unsafe: read(occ_ptr)


function expect_source_hash(result: ref[binding_query.LocalBindingResult], source: str) -> void:
    var expected = crypto.sha256_to_str(text_ops.as_byte_span(source))
    defer: expected.release()
    expect(
        result.source_hash.as_str().equal(expected.as_str()),
        "source_hash must equal sha256 over the exact source bytes",
    )


@[test]
function test_binding_query_decl_use_interpolation_share_occurrences() -> void:
    let source = "function score() -> int:\n    let x = 1\n    let y = x + 1\n    io.print_format(f\"x=#{x}\\n\")\n    return x + y\n"
    var root = make_package("mt-bindq-origins-", source)
    defer: remove_temp(ref_of(root))

    var decl = inspect_binding(root.as_str(), "src/score.mt", 2, 9)
    defer: decl.release()
    expect(decl.ok, "declaration binding query must succeed")
    expect(decl.complete, "declaration binding query must be complete")
    expect(decl.spelling.as_str().equal("x"), "spelling must be x")
    expect(decl.declaration.line == 2, "decl line")
    expect(decl.declaration.column == 9, "decl column")
    expect(decl.selected.line == 2, "selected decl line")
    expect(decl.selected.column == 9, "selected decl column")
    expect(decl.occurrences.len() == 4, "x has 4 occurrences (decl/use/interp/use)")
    expect_range(decl.declaration, 2, 9, 33, 34, "decl declaration exact range")
    expect_range(decl.selected, 2, 9, 33, 34, "decl selected exact range")
    expect_range(occurrence_range(ref_of(decl), 0), 2, 9, 33, 34, "decl occurrence 0 exact")
    expect_range(occurrence_range(ref_of(decl), 1), 3, 13, 51, 52, "decl occurrence 1 exact")
    expect_range(occurrence_range(ref_of(decl), 2), 4, 27, 83, 84, "decl occurrence 2 exact")
    expect_range(occurrence_range(ref_of(decl), 3), 5, 12, 101, 102, "decl occurrence 3 exact")
    expect_source_hash(ref_of(decl), source)

    var use_site = inspect_binding(root.as_str(), "src/score.mt", 3, 13)
    defer: use_site.release()
    expect(use_site.ok, "use-site binding query must succeed")
    expect(use_site.complete, "use-site binding query must be complete")
    expect(use_site.declaration.line == decl.declaration.line, "same decl line")
    expect(use_site.declaration.column == decl.declaration.column, "same decl column")
    expect(use_site.declaration.start_byte == decl.declaration.start_byte, "same decl start")
    expect(use_site.declaration.end_byte == decl.declaration.end_byte, "same decl end")
    expect(use_site.selected.line == 3, "selected use line")
    expect(use_site.selected.column == 13, "selected use column")
    expect_range(use_site.selected, 3, 13, 51, 52, "use selected exact range")
    expect_range(use_site.declaration, 2, 9, 33, 34, "use declaration exact range")
    var decl_keys = occs_text(ref_of(decl))
    defer: decl_keys.release()
    var use_keys = occs_text(ref_of(use_site))
    defer: use_keys.release()
    expect(use_keys.as_str().equal(decl_keys.as_str()), "use query must return same occurrence set")

    var interp = inspect_binding(root.as_str(), "src/score.mt", 4, 27)
    defer: interp.release()
    expect(interp.ok, "interpolation binding query must succeed")
    expect(interp.complete, "interpolation binding query must be complete")
    expect(interp.declaration.start_byte == decl.declaration.start_byte, "interp same decl start")
    expect(interp.selected.line == 4, "interp selected line")
    expect(interp.selected.column == 27, "interp selected column")
    expect_range(interp.selected, 4, 27, 83, 84, "interp selected exact range")
    var interp_keys = occs_text(ref_of(interp))
    defer: interp_keys.release()
    expect(interp_keys.as_str().equal(decl_keys.as_str()), "interpolation query must return same occurrence set")
    expect(interp.source_hash.as_str().equal(decl.source_hash.as_str()), "same source hash")


@[test]
function test_binding_query_refuses_label_and_missing() -> void:
    let source = "function g(x: int) -> int:\n    return x\n\nfunction main() -> void:\n    let x = 1\n    let _y = g(x = x)\n"
    var root = make_package("mt-bindq-refuse-", source)
    defer: remove_temp(ref_of(root))

    var label = inspect_binding(root.as_str(), "src/score.mt", 6, 16)
    defer: label.release()
    expect(not label.ok, "label must be refused")
    expect(not label.complete, "label refusal is incomplete/failed")
    expect(label.occurrences.len() == 0, "refusal has no occurrences")
    expect_refused_clean(ref_of(label))
    expect_diag_code(ref_of(label), "rename/unsupported-target", "label refusal code must be unsupported-target")

    var missing = inspect_binding(root.as_str(), "src/score.mt", 6, 1)
    defer: missing.release()
    expect(not missing.ok, "no-identifier must be refused")
    expect(missing.occurrences.len() == 0, "missing has no occurrences")
    expect_refused_clean(ref_of(missing))
    expect_diag_code(ref_of(missing), "rename/no-identifier", "no-identifier refusal code")


function inspect_rename(
    root: str,
    rel: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
) -> rename_query.RenamePlan:
    var path = path_ops.join(root, rel)
    defer: path.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    return rename_query.inspect_file(
        path.as_str(), rel, root, line, column, new_name,
        "platform=linux-x86_64;mode=auto;roots=", resolver.Platform.linux, "auto", roots.as_span(),
    )


function rename_edits_text(plan: ref[rename_query.RenamePlan]) -> string.String:
    var buf = string.String.create()
    var i: ptr_uint = 0
    while i < plan.edits.len():
        let p = plan.edits.get(i) else:
            break
        let e = unsafe: read(p)
        if i > 0:
            buf.append("|")
        buf.append_format(f"L#{e.line}:C#{e.column}@#{e.start_byte}..#{e.end_byte}")
        i += 1
    return buf


function assert_binding_matches_rename(root: str, rel: str, line: ptr_uint, column: ptr_uint, new_name: str) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    var before = fs.read_text(path.as_str()).expect("read before")
    defer: before.release()
    var b = inspect_binding(root, rel, line, column)
    defer: b.release()
    var r = inspect_rename(root, rel, line, column, new_name)
    defer: r.release()
    expect(b.ok, "binding query should succeed")
    expect(r.ok, "rename preview should succeed")
    var bkeys = occs_text(ref_of(b))
    defer: bkeys.release()
    var rkeys = rename_edits_text(ref_of(r))
    defer: rkeys.release()
    expect(bkeys.as_str().equal(rkeys.as_str()), "binding occurrences must match rename edits exactly")
    var after = fs.read_text(path.as_str()).expect("read after")
    defer: after.release()
    expect(after.as_str().equal(before.as_str()), "query must not change source bytes")


@[test]
function test_binding_query_shadowing_and_writes() -> void:
    let source = "function score() -> int:\n    let x = 1\n    var y = 0\n    y = y + x\n    if true:\n        let x = 2\n        y = y + x\n    return y + x\n"
    var root = make_package("mt-bindq-shadow-", source)
    defer: remove_temp(ref_of(root))

    var outer = inspect_binding(root.as_str(), "src/score.mt", 2, 9)
    defer: outer.release()
    expect(outer.ok, "outer x ok")
    var outer_keys = occs_text(ref_of(outer))
    defer: outer_keys.release()
    # outer x: decl line2, use line4, use line8 (inner x is different)
    expect(outer.occurrences.len() == 3, "outer x has 3 occurrences")
    expect(outer.declaration.line == 2, "outer decl line")
    expect(outer.declaration.column == 9, "outer decl col")
    expect_range(outer.declaration, 2, 9, 33, 34, "outer declaration exact range")
    expect_range(outer.selected, 2, 9, 33, 34, "outer selected exact range")
    expect_range(occurrence_range(ref_of(outer), 1), 4, 13, 65, 66, "outer occurrence 1 exact")
    expect_range(occurrence_range(ref_of(outer), 2), 8, 16, 131, 132, "outer occurrence 2 exact")
    expect_source_hash(ref_of(outer), source)

    var inner = inspect_binding(root.as_str(), "src/score.mt", 6, 13)
    defer: inner.release()
    expect(inner.ok, "inner x ok")
    expect(inner.occurrences.len() == 2, "inner x has 2 occurrences")
    expect(inner.declaration.line == 6, "inner decl line")
    expect_range(inner.declaration, 6, 13, 92, 93, "inner declaration exact range")
    expect_range(occurrence_range(ref_of(inner), 1), 7, 17, 114, 115, "inner occurrence 1 exact")

    # write target (var y) should include decl + assignments + reads
    var y_decl = inspect_binding(root.as_str(), "src/score.mt", 3, 9)
    defer: y_decl.release()
    expect(y_decl.ok, "y ok")
    expect(y_decl.occurrences.len() == 6, "y decl+write+read+write+read+read")
    expect_range(y_decl.declaration, 3, 9, 47, 48, "y declaration exact range")
    expect_range(occurrence_range(ref_of(y_decl), 1), 4, 5, 57, 58, "y write target exact")
    expect_range(occurrence_range(ref_of(y_decl), 2), 4, 9, 61, 62, "y read exact")
    expect_range(occurrence_range(ref_of(y_decl), 5), 8, 12, 127, 128, "y final read exact")

    # all origins for same binding produce same sets
    var outer_use = inspect_binding(root.as_str(), "src/score.mt", 8, 16)
    defer: outer_use.release()
    expect(outer_use.ok, "outer use ok")
    var outer_use_keys = occs_text(ref_of(outer_use))
    defer: outer_use_keys.release()
    expect(outer_use_keys.as_str().equal(outer_keys.as_str()), "outer use same set")

    assert_binding_matches_rename(root.as_str(), "src/score.mt", 2, 9, "outer")
    assert_binding_matches_rename(root.as_str(), "src/score.mt", 6, 13, "inner")
    assert_binding_matches_rename(root.as_str(), "src/score.mt", 3, 9, "counter")


@[test]
function test_binding_query_multiline_crlf_utf8_and_interpolation() -> void:
    let source = "function score() -> int:\r\n    let x = 1\r\n    let msg = f\"🍵 #{x}\"\r\n    let y = (\r\n        x +\r\n        1\r\n    )\r\n    return x + y\r\n"
    var root = make_package("mt-bindq-crlf-", source)
    defer: remove_temp(ref_of(root))

    var decl = inspect_binding(root.as_str(), "src/score.mt", 2, 9)
    defer: decl.release()
    expect(decl.ok, "crlf decl ok")
    expect(decl.complete, "crlf complete")
    expect(decl.occurrences.len() == 4, "x decl + interp + multiline use + return")
    expect_range(decl.declaration, 2, 9, 34, 35, "crlf declaration exact range")
    expect_range(occurrence_range(ref_of(decl), 1), 3, 24, 64, 65, "crlf interp occurrence exact")
    expect_range(occurrence_range(ref_of(decl), 2), 5, 9, 92, 93, "crlf multiline occurrence exact")
    expect_range(occurrence_range(ref_of(decl), 3), 8, 12, 126, 127, "crlf return occurrence exact")
    expect_source_hash(ref_of(decl), source)

    var interp = inspect_binding(root.as_str(), "src/score.mt", 3, 24)
    defer: interp.release()
    expect(interp.ok, "interp on utf8 line ok")
    expect(interp.selected.line == 3, "selected interp line")
    expect(interp.selected.column == 24, "selected interp column (byte)")
    expect_range(interp.selected, 3, 24, 64, 65, "crlf interp selected exact range")
    var dk = occs_text(ref_of(decl))
    defer: dk.release()
    var ik = occs_text(ref_of(interp))
    defer: ik.release()
    expect(ik.as_str().equal(dk.as_str()), "crlf/utf8 interpolation same occurrence set")

    # multiline use
    var multi = inspect_binding(root.as_str(), "src/score.mt", 5, 9)
    defer: multi.release()
    expect(multi.ok, "multiline use ok")
    var mk = occs_text(ref_of(multi))
    defer: mk.release()
    expect(mk.as_str().equal(dk.as_str()), "multiline use same occurrence set")

    assert_binding_matches_rename(root.as_str(), "src/score.mt", 2, 9, "total")
    assert_binding_matches_rename(root.as_str(), "src/score.mt", 3, 24, "total")


@[test]
function test_binding_query_label_value_member_literal() -> void:
    let source = "function g(x: int) -> int:\n    return x\n\nfunction main() -> void:\n    let x = 1\n    let p = g(x = x)\n    io.print(p)\n"
    var root = make_package("mt-bindq-label-", source)
    defer: remove_temp(ref_of(root))

    # value x (second x on line 6) should resolve to local x, not label
    var value = inspect_binding(root.as_str(), "src/score.mt", 6, 19)
    defer: value.release()
    expect(value.ok, "value x ok")
    expect(value.spelling.as_str().equal("x"), "value spelling")
    expect(value.declaration.line == 5, "local x decl")
    expect(value.occurrences.len() == 2, "decl + value use only; label not included")
    var vk = occs_text(ref_of(value))
    defer: vk.release()
    expect(value.occurrences.len() == 2, "decl + value only")
    expect(value.selected.line == 6, "selected is value use line")
    expect(value.selected.column == 19, "selected is value use col")
    expect_range(value.declaration, 5, 9, 74, 75, "value declaration exact range")
    expect_range(value.selected, 6, 19, 98, 99, "value selected exact range")
    expect_source_hash(ref_of(value), source)

    # label x must be refused
    var label = inspect_binding(root.as_str(), "src/score.mt", 6, 15)
    defer: label.release()
    expect(not label.ok, "label refused")
    expect(label.occurrences.len() == 0, "no partial occurrences")
    expect_refused_clean(ref_of(label))
    expect_diag_code(ref_of(label), "rename/unsupported-target", "label refusal code must be unsupported-target")

    # member name / literal / missing
    let source2 = "function main() -> void:\n    let obj = 1\n    let y = obj\n    io.print(\"obj\")\n"
    var root2 = make_package("mt-bindq-member-", source2)
    defer: remove_temp(ref_of(root2))
    var lit = inspect_binding(root2.as_str(), "src/score.mt", 4, 15)
    defer: lit.release()
    expect(not lit.ok, "literal/string position refused or no identifier")
    expect(lit.occurrences.len() == 0, "literal no occurrences")
    expect_refused_clean(ref_of(lit))


@[test]
function test_binding_query_real_member_cursor_refused() -> void:
    let source = "struct P:\n    x: int\n\nfunction f(p: P) -> int:\n    return p.x\n"
    var root = make_package("mt-bindq-realmember-", source)
    defer: remove_temp(ref_of(root))

    # Click directly on the member name x after `.` (line 5, byte column 14).
    var member = inspect_binding(root.as_str(), "src/score.mt", 5, 14)
    defer: member.release()
    expect(not member.ok, "real member cursor must be refused")
    expect(member.spelling.as_str().equal("x"), "member refusal preserves clicked spelling")
    expect(member.identity_retry, "member refusal is identity-retryable")
    expect_refused_clean(ref_of(member))
    expect_diag_code(ref_of(member), "rename/unsupported-target", "member refusal code must be unsupported-target")

    # The base value p is a parameter binding, also refused but not retryable.
    var base = inspect_binding(root.as_str(), "src/score.mt", 5, 12)
    defer: base.release()
    expect(not base.ok, "parameter base must be refused")
    expect(not base.identity_retry, "parameter refusal is not identity-retryable")
    expect_refused_clean(ref_of(base))
    expect_diag_code(ref_of(base), "rename/unsupported-target", "parameter refusal code")


@[test]
function test_binding_query_missing_and_malformed_dependency() -> void:
    # Missing dependency: import refers to module that does not exist.
    let missing = "import missing_dep\n\nfunction main() -> void:\n    let x = 1\n    io.print_line(x)\n"
    var root = make_package("mt-bindq-missing-", missing)
    defer: remove_temp(ref_of(root))
    var res = inspect_binding(root.as_str(), "src/score.mt", 4, 9)
    defer: res.release()
    expect(not res.ok, "missing dependency must refuse")
    expect(not res.complete, "missing dependency not complete")
    expect(res.occurrences.len() == 0, "no occurrences on missing dep")
    expect(res.declaration.line == 0, "refused missing dep leaked declaration")
    expect_refused_clean(ref_of(res))
    expect_diag_code(ref_of(res), "rename/incomplete-graph", "missing dep diagnostic code must be incomplete-graph")
    expect(res.spelling.as_str().equal("x"), "missing dep refusal preserves clicked spelling")
    expect_source_hash(ref_of(res), missing)
    # diagnostic should be structured
    expect(res.diagnostics.len() > 0, "has diagnostic")

    # Malformed dependency: imported module exists but is broken.
    var root2 = make_temp("mt-bindq-baddep-")
    defer: remove_temp(ref_of(root2))
    write_in(root2.as_str(), "package.toml",
        "[package]\nname = \"scorelib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n")
    write_in(root2.as_str(), "src/dep.mt", "function broken( -> int:\n    return 1\n")
    write_in(
        root2.as_str(), "src/score.mt", "import dep\n\nfunction main() -> void:\n    let x = 1\n    io.print_line(x)\n"
    )
    var res2 = inspect_binding(root2.as_str(), "src/score.mt", 4, 9)
    defer: res2.release()
    expect(not res2.ok, "malformed dependency must refuse")
    expect(res2.occurrences.len() == 0, "no occurrences on malformed dep")
    expect(res2.declaration.line == 0, "refused malformed dep leaked declaration")
    expect_refused_clean(ref_of(res2))
    expect_diag_code(ref_of(res2), "rename/malformed-dependency", "malformed dep diagnostic code")
    expect(res2.diagnostics.len() > 0, "has diagnostic")


@[test]
function test_binding_query_depth_boundary() -> void:
    # At depth 17 the deepest interpolation reference is beyond the bounded
    # traversal, so both rename and binding query must refuse with no partial set.
    var expr = string.String.from_str("#{x}")
    var i = 0
    while i < 17:
        var next = string.String.create()
        next.append("#{f\"")
        next.append(expr.as_str())
        next.append("\"}")
        expr.release()
        expr = next
        i += 1
    var source = string.String.create()
    source.append("import std.stdio as io\n\n")
    source.append("function main() -> int:\n")
    source.append("    let x = 777\n")
    source.append("    if true:\n")
    source.append("        let x = 3\n")
    source.append("        io.print_format(f\"")
    source.append(expr.as_str())
    source.append(" / #{x}\")\n")
    source.append("    return 0\n")
    defer:
        expr.release()
        source.release()

    var root = make_package("mt-bindq-depth-", source.as_str())
    defer: remove_temp(ref_of(root))

    var res = inspect_binding(root.as_str(), "src/score.mt", 6, 13)
    defer: res.release()
    expect(not res.ok, "depth overflow must refuse")
    expect(not res.complete, "depth overflow is incomplete")
    expect(res.occurrences.len() == 0, "no partial occurrences on depth overflow")
    expect(res.declaration.line == 0, "refused depth overflow leaked declaration")
    expect_refused_clean(ref_of(res))
    expect(res.diagnostics.len() > 0, "depth refusal has diagnostic")


@[test]
function test_binding_query_depth16_success() -> void:
    # One nesting level below the bound: the deepest interpolation reference
    # to the inner x is reachable, so the query succeeds completely.
    var expr = string.String.from_str("#{x}")
    var i = 0
    while i < 16:
        var next = string.String.create()
        next.append("#{f\"")
        next.append(expr.as_str())
        next.append("\"}")
        expr.release()
        expr = next
        i += 1
    var source = string.String.create()
    source.append("import std.stdio as io\n\n")
    source.append("function main() -> int:\n")
    source.append("    let x = 777\n")
    source.append("    if true:\n")
    source.append("        let x = 3\n")
    source.append("        io.print_format(f\"")
    source.append(expr.as_str())
    source.append(" / #{x}\")\n")
    source.append("    return 0\n")
    defer:
        expr.release()
        source.release()

    var root = make_package("mt-bindq-depth16-", source.as_str())
    defer: remove_temp(ref_of(root))

    var res = inspect_binding(root.as_str(), "src/score.mt", 6, 13)
    defer: res.release()
    expect(res.ok, "depth 16 nesting must succeed")
    expect(res.complete, "depth 16 query must be complete")
    expect(res.spelling.as_str().equal("x"), "depth16 spelling")
    expect(res.declaration.line == 6, "depth16 declaration line")
    expect(res.declaration.column == 13, "depth16 declaration column")
    expect(res.selected.line == 6, "depth16 selected line")
    expect(res.selected.column == 13, "depth16 selected column")
    expect(res.occurrences.len() == 3, "depth16 occurrences: decl + deepest interp + trailing interp")


@[test]
function test_binding_query_conflicting_alias_override_then_repair() -> void:
    let source = "function score() -> int:\n    let x = 1\n    return x\n"
    var root = make_package("mt-bindq-alias-", source)
    defer: remove_temp(ref_of(root))

    # A second open buffer for the same physical file (via a `./` alias path)
    # whose bytes differ from the requested source must refuse cleanly.
    var alias_path = path_ops.join(root.as_str(), "src/./score.mt")
    defer: alias_path.release()
    var conflicting = vec.Vec[rename_mod.RenameSourceOverride].create()
    defer: conflicting.release()
    conflicting.push(rename_mod.RenameSourceOverride(
        path = alias_path.as_str(),
        source = "function score() -> int:\n    let x = 999\n    return x\n",
    ))
    var refused = inspect_binding_with_overrides(root.as_str(), "src/score.mt", 2, 9, conflicting.as_span())
    defer: refused.release()
    expect(not refused.ok, "conflicting physical alias override must refuse")
    expect(
        refused.declaration.line == 0, "refused alias conflict leaked declaration"
    )
    expect_refused_clean(ref_of(refused))
    expect_diag_code(ref_of(refused), "rename/target-alias-conflict", "alias conflict diagnostic code")

    # Repair: the alias buffer now matches the requested bytes exactly.
    var repaired = vec.Vec[rename_mod.RenameSourceOverride].create()
    defer: repaired.release()
    repaired.push(rename_mod.RenameSourceOverride(path = alias_path.as_str(), source = source))
    var ok_res = inspect_binding_with_overrides(root.as_str(), "src/score.mt", 2, 9, repaired.as_span())
    defer: ok_res.release()
    expect(ok_res.ok, "repaired alias override must succeed")
    expect(ok_res.complete, "repaired alias query must be complete")
    expect_range(ok_res.declaration, 2, 9, 33, 34, "repaired declaration exact range")
    expect(ok_res.occurrences.len() == 2, "repaired alias occurrences decl+use")
    expect_source_hash(ref_of(ok_res), source)


@[test]
function test_binding_query_result_survives_source_and_workspace_release() -> void:
    let source = "function score() -> int:\n    let x = 1\n    return x\n"
    var root = make_package("mt-bindq-survive-", source)
    var res = inspect_binding(root.as_str(), "src/score.mt", 2, 9)
    defer: res.release()
    # The helper already released its source copy and the query released its
    # internal workspace. Now delete the whole package (and release the root
    # string); the owned result must remain fully readable afterwards.
    remove_temp(ref_of(root))
    expect(res.ok, "surviving result ok after workspace release")
    expect(res.complete, "surviving result complete after workspace release")
    expect(res.spelling.as_str().equal("x"), "surviving spelling after release")
    expect(res.path_rel.as_str().equal("src/score.mt"), "surviving path_rel after release")
    expect_range(res.declaration, 2, 9, 33, 34, "surviving declaration exact range")
    expect_range(res.selected, 2, 9, 33, 34, "surviving selected exact range")
    expect(res.occurrences.len() == 2, "surviving occurrences after release")
    var keys = occs_text(ref_of(res))
    defer: keys.release()
    expect(keys.as_str().equal("L2:C9@33..34|L3:C12@50..51"), "surviving occurrence ranges after release")


function range_at(
    start_byte: ptr_uint,
    end_byte: ptr_uint,
    line: ptr_uint,
    column: ptr_uint,
) -> binding_query.BindingRange:
    return binding_query.BindingRange(start_byte = start_byte, end_byte = end_byte, line = line, column = column)


@[test]
function test_binding_canonicalize_duplicates_and_order() -> void:
    # Out of order with an exact duplicate: canonicalization must sort
    # deterministically and collapse only exact duplicates.
    var provisional = vec.Vec[binding_query.BindingRange].create()
    defer: provisional.release()
    let decl = range_at(10, 11, 2, 5)
    let use_a = range_at(30, 31, 4, 3)
    let use_b = range_at(50, 51, 6, 7)
    provisional.push(use_b)
    provisional.push(decl)
    provisional.push(use_a)
    provisional.push(use_a)  # exact duplicate
    var canonical = binding_query.canonicalize_binding_ranges_for_test(provisional.as_span(), decl, use_a)
    defer: canonical.release()
    expect(canonical.ok, "duplicate/out-of-order set should canonicalize")
    expect(canonical.occurrences.len() == 3, "exact duplicate collapsed")
    let c0 = canonical.occurrences.get(0) else:
        expect(false, "canonical[0] missing")
        return
    let c1 = canonical.occurrences.get(1) else:
        expect(false, "canonical[1] missing")
        return
    let c2 = canonical.occurrences.get(2) else:
        expect(false, "canonical[2] missing")
        return
    expect_range(unsafe: read(c0), 2, 5, 10, 11, "canonical[0] decl")
    expect_range(unsafe: read(c1), 4, 3, 30, 31, "canonical[1] use_a")
    expect_range(unsafe: read(c2), 6, 7, 50, 51, "canonical[2] use_b")
    expect_range(canonical.declaration, 2, 5, 10, 11, "canonical declaration preserved")
    expect_range(canonical.selected, 4, 3, 30, 31, "canonical selected preserved")


@[test]
function test_binding_canonicalize_overlap_conflict_refused() -> void:
    # Overlapping but not identical ranges are conflicting and must refuse.
    var provisional = vec.Vec[binding_query.BindingRange].create()
    defer: provisional.release()
    let decl = range_at(10, 12, 2, 5)
    let overlap = range_at(11, 13, 2, 6)
    provisional.push(decl)
    provisional.push(overlap)
    var refused = binding_query.canonicalize_binding_ranges_for_test(provisional.as_span(), decl, decl)
    defer: refused.release()
    expect(not refused.ok, "overlapping ranges must refuse")
    expect(refused.occurrences.len() == 0, "overlap refusal exposes no occurrences")
    expect(refused.declaration.line == 0, "overlap refusal leaks no declaration")
    expect(refused.diagnostics.len() > 0, "overlap refusal diagnostic")
    let diag_ptr = refused.diagnostics.get(0) else:
        expect(false, "overlap refusal diag missing")
        return
    let diag = unsafe: read(diag_ptr)
    expect(diag.code.as_str().equal("rename/overlapping-reference"), "overlap refusal code")


@[test]
function test_binding_canonicalize_conflicting_coordinates_refused() -> void:
    # Same byte span but different line/column is a coordinate conflict.
    var provisional = vec.Vec[binding_query.BindingRange].create()
    defer: provisional.release()
    let decl = range_at(10, 11, 2, 5)
    let conflicting = range_at(10, 11, 9, 9)
    provisional.push(decl)
    provisional.push(conflicting)
    var refused = binding_query.canonicalize_binding_ranges_for_test(provisional.as_span(), decl, decl)
    defer: refused.release()
    expect(not refused.ok, "conflicting coordinates must refuse")
    expect(refused.occurrences.len() == 0, "coordinate conflict exposes no occurrences")
    let diag_ptr = refused.diagnostics.get(0) else:
        expect(false, "coordinate conflict diag missing")
        return
    let diag = unsafe: read(diag_ptr)
    expect(diag.code.as_str().equal("rename/overlapping-reference"), "coordinate conflict code")


@[test]
function test_binding_canonicalize_membership_validated() -> void:
    # Declaration/selected must be present in the final canonical set.
    var provisional = vec.Vec[binding_query.BindingRange].create()
    defer: provisional.release()
    let decl = range_at(10, 11, 2, 5)
    let use_a = range_at(30, 31, 4, 3)
    let missing_selected = range_at(99, 100, 8, 1)
    provisional.push(use_a)
    provisional.push(decl)
    var refused = binding_query.canonicalize_binding_ranges_for_test(provisional.as_span(), decl, missing_selected)
    defer: refused.release()
    expect(not refused.ok, "missing selected membership must refuse")
    expect(refused.occurrences.len() == 0, "membership refusal exposes no occurrences")
    let diag_ptr = refused.diagnostics.get(0) else:
        expect(false, "missing selected diag missing")
        return
    let diag = unsafe: read(diag_ptr)
    expect(diag.code.as_str().equal("rename/partial-reference"), "missing selected code")


@[test]
function test_binding_and_rename_consumer_correspondence() -> void:
    # One canonical occurrence set must drive both consumers: binding
    # projection and rename edit ranges are identical, in the same order.
    let source = "function score() -> int:\n    let x = 1\n    let y = x + 1\n    return x + y\n"
    var root = make_package("mt-bindq-correspond-", source)
    defer: remove_temp(ref_of(root))

    var binding = inspect_binding(root.as_str(), "src/score.mt", 2, 9)
    defer: binding.release()
    expect(binding.ok, "correspondence binding ok")
    # Independent expected ranges (decl, y-init use, return use).
    expect(binding.occurrences.len() == 3, "correspondence occurrence count")
    let o0 = binding.occurrences.get(0) else:
        expect(false, "corr0 missing")
        return
    let o1 = binding.occurrences.get(1) else:
        expect(false, "corr1 missing")
        return
    let o2 = binding.occurrences.get(2) else:
        expect(false, "corr2 missing")
        return
    expect_range(unsafe: read(o0), 2, 9, 33, 34, "correspondence decl")
    expect_range(unsafe: read(o1), 3, 13, 51, 52, "correspondence use1")
    expect_range(unsafe: read(o2), 4, 12, 68, 69, "correspondence use2")

    var rename_plan = inspect_rename(root.as_str(), "src/score.mt", 4, 12, "renamed")
    defer: rename_plan.release()
    expect(rename_plan.ok, "correspondence rename ok")
    expect(rename_plan.edits.len() == binding.occurrences.len(), "consumer count matches")
    var index: ptr_uint = 0
    while index < binding.occurrences.len():
        let occ_ptr = binding.occurrences.get(index) else:
            expect(false, "corr occ missing")
            return
        let edit_ptr = rename_plan.edits.get(index) else:
            expect(false, "corr edit missing")
            return
        let occ = unsafe: read(occ_ptr)
        let edit = unsafe: read(edit_ptr)
        expect(edit.start_byte == occ.start_byte, "correspondence start_byte")
        expect(edit.end_byte == occ.end_byte, "correspondence end_byte")
        expect(edit.line == occ.line, "correspondence line")
        expect(edit.column == occ.column, "correspondence column")
        index += 1


function slow_depth_at(source: str, line: ptr_uint) -> ptr_uint:
    # Old linear oracle: scan entries in order.
    var map = rename_scope.build_block_map(source)
    defer: rename_scope.release_block_map(ref_of(map))
    var depth: ptr_uint = 0
    var index: ptr_uint = 0
    while index < map.entries.len():
        let entry_ptr = map.entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        index += 1
        if entry.line > line:
            break
        depth = entry.depth
    return depth


function slow_block_end(source: str, line: ptr_uint, depth: ptr_uint) -> ptr_uint:
    # Old linear oracle: probe each subsequent line via depth_at.
    var map = rename_scope.build_block_map(source)
    defer: rename_scope.release_block_map(ref_of(map))
    var probe = line + 1
    while probe <= map.last_line:
        # old depth_at logic inlined (linear scan)
        var d: ptr_uint = 0
        var index: ptr_uint = 0
        while index < map.entries.len():
            let entry_ptr = map.entries.get(index) else:
                break
            let entry = unsafe: read(entry_ptr)
            index += 1
            if entry.line > probe:
                break
            d = entry.depth
        if d < depth:
            return probe - 1
        probe += 1
    return map.last_line


function assert_block_map_matches_oracle(source: str) -> void:
    var map = rename_scope.build_block_map(source)
    defer: rename_scope.release_block_map(ref_of(map))
    var line: ptr_uint = 1
    while line <= map.last_line + 2:
        let got = rename_scope.depth_at(ref_of(map), line)
        let want = slow_depth_at(source, line)
        expect(got == want, "depth_at mismatch")
        line += 1
    # Check block_end for every entry line at its own depth, plus some arbitrary depths.
    var i: ptr_uint = 0
    while i < map.entries.len():
        let entry_ptr = map.entries.get(i) else:
            break
        let entry = unsafe: read(entry_ptr)
        let got_end = rename_scope.block_end(ref_of(map), entry.line, entry.depth)
        let want_end = slow_block_end(source, entry.line, entry.depth)
        expect(got_end == want_end, "block_end mismatch at entry")
        # arbitrary depth argument: depth+1 (deeper than effective) and 0
        let got_deeper = rename_scope.block_end(ref_of(map), entry.line, entry.depth + 1)
        let want_deeper = slow_block_end(source, entry.line, entry.depth + 1)
        expect(got_deeper == want_deeper, "block_end mismatch arbitrary deeper")
        let got_zero = rename_scope.block_end(ref_of(map), entry.line, 0)
        let want_zero = slow_block_end(source, entry.line, 0)
        expect(got_zero == want_zero, "block_end mismatch depth0")
        # blank/continuation-like query: line after entry
        let got_next = rename_scope.block_end(ref_of(map), entry.line + 1, entry.depth)
        let want_next = slow_block_end(source, entry.line + 1, entry.depth)
        expect(got_next == want_next, "block_end mismatch inherited line")
        i += 1


@[test]
function test_block_map_indexed_matches_slow_oracle() -> void:
    let nested = "function main() -> int:\n    let x = 1\n\n    if true:\n        let y = x\n        # comment\n        let z = y\n\n        if true:\n            let w = z\n        let after = w\n    let tail = x\n    return tail\n"
    assert_block_map_matches_oracle(nested)

    let continuation = "function main() -> int:\n    let x = foo(\n        1,\n        2)\n    let y = x\n    return y\n"
    assert_block_map_matches_oracle(continuation)

    let sibling = "function a() -> int:\n    let x = 1\n    return x\n\nfunction b() -> int:\n    let y = 2\n    return y\n"
    assert_block_map_matches_oracle(sibling)

    let deep = "function main() -> int:\n    if true:\n        if true:\n            if true:\n                let x = 1\n                return x\n    return 0\n"
    assert_block_map_matches_oracle(deep)
