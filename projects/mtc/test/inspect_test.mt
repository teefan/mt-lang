# In-language contract tests for `mtc inspect` (`mtc.inspect.v1`).
# Run with: mtc test projects/mtc -I .

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.inspect as inspect_mod
import mtc.inspect.json as inspect_json
import mtc.loader.package_manifest as package_manifest
import mtc.loader.path_resolver as resolver
import mtc.query.project as project_mod
import mtc.query.snapshot as snapshot_mod


function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


function write_in(root: str, rel: str, content: str) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("directories")
    fs.write_text(path.as_str(), content).expect("write fixture")


function remove_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function inspect_fixture(root: string.String, rel: str) -> inspect_mod.Outcome:
    var entry = path_ops.join(root.as_str(), rel)
    defer: entry.release()
    var roots = span[str]()
    return inspect_mod.inspect_path_with_abi(entry.as_str(), roots, resolver.Platform.linux, "")


@[test]
function test_inspect_json_escapes_control_and_unicode() -> void:
    var output_text = string.String.create()
    defer: output_text.release()
    inspect_json.append_string(ref_of(output_text), "a\"b\\c\n\té")
    expect_eq(output_text.as_str(), "\"a\\\"b\\\\c\\n\\té\"")
    output_text.clear()
    var input = string.String.create()
    defer: input.release()
    input.append("x")
    input.push_byte(1)
    inspect_json.append_string(ref_of(output_text), input.as_str())
    expect_eq(output_text.as_str(), "\"x\\u0001\"")


@[test]
function test_inspect_basic_contract_docs_ranges_attributes() -> void:
    var root = make_temp("mtc-inspect-basic-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(),
        "schema.mt",
        "public attribute[struct] boba_component(id: str, description: str)\n"
        "public attribute[field] boba_field(id: str)\n"
        "public attribute[field] boba_default_int(value: long)\n"
        "\n"
        "## Health component.\n"
        "@[boba_component(id = \"demo.health\", description = \"Hit points.\")]\n"
        "public struct Health:\n"
        "    ## Current hit points.\n"
        "    @[boba_field(id = \"hp.current\")]\n"
        "    @[boba_default_int(value = 50)]\n"
        "    current: int\n"
        "\n"
        "@[boba_component(id = \"demo.gear\", description = \"Gear.\")]\n"
        "public struct Gear:\n"
        "    @[boba_default_int(value = 9223372036854775807)]\n"
        "    count: int\n",
    )
    var outcome = inspect_fixture(root, "schema.mt")
    defer: outcome.release()
    if not outcome.ok:
        if outcome.diagnostics.len() > 0:
            let first = outcome.diagnostics.get(0) else:
                expect(false, "inspection failed without diagnostic")
                return
            expect(false, unsafe: read(first).message.as_str())
        expect(false, "inspection failed")
        return
    let text = outcome.json.as_str()
    expect(text.contains_substring("\"schema\":\"mtc.inspect.v1\""))
    expect(text.contains_substring("\"root_module\":\"schema\""))
    expect(text.contains_substring("\"qualified_name\":\"schema.Health\""))
    expect(text.contains_substring("\"qualified_name\":\"schema.Health.current\""))
    expect(text.contains_substring("\"doc\":\"Health component.\""))
    expect(text.contains_substring("\"doc\":\"Current hit points.\""))
    expect(text.contains_substring("\"type\":\"long\",\"value\":50"))
    expect(text.contains_substring("\"type\":\"long\",\"value\":9223372036854775807"))
    expect(text.contains_substring("\"start\":{\"line\":7,\"column\":15,"))
    expect(text.contains_substring("\"start\":{\"line\":11,\"column\":5,"))
    expect(text.contains_substring("\"name\":\"boba_field\",\"module\":\"schema\""))


@[test]
function test_inspect_validation_diagnostics() -> void:
    var root = make_temp("mtc-inspect-errors-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(),
        "bad_attr.mt",
        "public attribute[field] boba_range(min: int, max: int)\n"
        "public struct Bad:\n"
        "    @[boba_range(min = \"zero\", max = 10)]\n"
        "    value: int\n",
    )
    write_in(
        root.as_str(),
        "missing.mt",
        "import no.such.module as missing\n"
        "public function main() -> int:\n"
        "    return 0\n",
    )
    write_in(
        root.as_str(),
        "semantic.mt",
        "public struct Dup:\n"
        "    value: int\n"
        "public struct Dup:\n"
        "    other: int\n",
    )
    var attr_outcome = inspect_fixture(root, "bad_attr.mt")
    defer: attr_outcome.release()
    expect(not attr_outcome.ok)
    expect_eq(attr_outcome.json.as_str(), "")
    expect_eq(attr_outcome.diagnostics.len(), 1)
    let attr_diag = attr_outcome.diagnostics.get(0) else:
        expect(false, "missing attribute diagnostic")
        return
    expect_eq(unsafe: read(attr_diag).code.as_str(), "inspect/attribute-type")
    expect_eq(unsafe: read(attr_diag).path.as_str(), "bad_attr.mt")
    expect_eq(unsafe: read(attr_diag).line, 3)

    var import_outcome = inspect_fixture(root, "missing.mt")
    defer: import_outcome.release()
    expect(not import_outcome.ok)
    expect(import_outcome.diagnostics.len() > 0)
    let import_diag = import_outcome.diagnostics.get(0) else:
        expect(false, "missing import diagnostic")
        return
    expect_eq(unsafe: read(import_diag).code.as_str(), "module/error")
    expect_eq(unsafe: read(import_diag).path.as_str(), "missing.mt")

    var semantic_outcome = inspect_fixture(root, "semantic.mt")
    defer: semantic_outcome.release()
    expect(not semantic_outcome.ok)
    expect(semantic_outcome.diagnostics.len() > 0)
    let semantic_diag = semantic_outcome.diagnostics.get(0) else:
        expect(false, "semantic diagnostic")
        return
    expect_eq(unsafe: read(semantic_diag).code.as_str(), "sema/error")


@[test]
function test_inspect_rejects_out_of_range_attribute_argument() -> void:
    var root = make_temp("mtc-inspect-range-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(),
        "range.mt",
        "public attribute[field] spawn(count: ubyte)\n"
        "public struct Enemy:\n"
        "    @[spawn(count = 300)]\n"
        "    hp: int\n",
    )
    var outcome = inspect_fixture(root, "range.mt")
    defer: outcome.release()
    expect(not outcome.ok)
    expect_eq(outcome.json.as_str(), "")
    expect(outcome.diagnostics.len() > 0)
    var found = false
    var index: ptr_uint = 0
    while index < outcome.diagnostics.len():
        let item = outcome.diagnostics.get(index) else:
            break
        let message = unsafe: read(item).message.as_str()
        if message.contains_substring("spawn") and message.contains_substring("out of range for ubyte"):
            found = true
            break
        index += 1
    expect(found, "inspect range diagnostic names attribute and type")


@[test]
function test_inspect_modules_types_determinism() -> void:
    var root_a = make_temp("mtc-inspect-determinism-a-")
    defer: remove_temp(ref_of(root_a))
    var root_b = make_temp("mtc-inspect-determinism-b-")
    defer: remove_temp(ref_of(root_b))
    var package_text = string.String.create()
    defer: package_text.release()
    package_text.append("[package]\nname = \"inspect_pkg\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n")
    package_text.append("[build]\nentry = \"src/main.mt\"\n")
    var types_text = string.String.create()
    defer: types_text.release()
    types_text.append("public type Id = int\n")
    types_text.append("public struct Health:\n    current: int\n")
    types_text.append("public struct Box[T]:\n    item: T\n")
    types_text.append("public struct Holder:\n    id: Id\n    box: Box[int]\n    ref_value: ref[int]\n    ptr_value: ptr[ubyte]?\n")
    var other_text = string.String.create()
    defer: other_text.release()
    other_text.append("public struct Health:\n    maximum: int\n")
    var main_text = string.String.create()
    defer: main_text.release()
    main_text.append("import demo.types as types\nimport demo.other as other\n")
    main_text.append("public struct Pair:\n    a: types.Health\n    b: other.Health\n")
    write_in(root_a.as_str(), "package.toml", package_text.as_str())
    write_in(root_a.as_str(), "src/demo/types.mt", types_text.as_str())
    write_in(root_a.as_str(), "src/demo/other.mt", other_text.as_str())
    write_in(root_a.as_str(), "src/main.mt", main_text.as_str())
    write_in(root_b.as_str(), "package.toml", package_text.as_str())
    write_in(root_b.as_str(), "src/demo/types.mt", types_text.as_str())
    write_in(root_b.as_str(), "src/demo/other.mt", other_text.as_str())
    write_in(root_b.as_str(), "src/main.mt", main_text.as_str())

    var entry_a = path_ops.join(root_a.as_str(), "src/main.mt")
    defer: entry_a.release()
    var entry_b = path_ops.join(root_b.as_str(), "src/main.mt")
    defer: entry_b.release()
    var src_a = path_ops.join(root_a.as_str(), "src")
    defer: src_a.release()
    var src_b = path_ops.join(root_b.as_str(), "src")
    defer: src_b.release()
    let roots_a = array[str, 1](src_a.as_str())
    let roots_b = array[str, 1](src_b.as_str())
    var outcome_a = inspect_mod.inspect_path_with_abi(
        entry_a.as_str(), roots_a.as_span(), resolver.Platform.linux, ""
    )
    defer: outcome_a.release()
    var outcome_b = inspect_mod.inspect_path_with_abi(
        entry_b.as_str(), roots_b.as_span(), resolver.Platform.linux, ""
    )
    defer: outcome_b.release()
    expect(outcome_a.ok)
    expect(outcome_b.ok)
    expect_eq(outcome_a.json.as_str(), outcome_b.json.as_str())
    let text = outcome_a.json.as_str()
    expect(text.contains_substring("\"name\":\"demo.other\""))
    expect(text.contains_substring("\"name\":\"demo.types\""))
    expect(text.find_substring("\"name\":\"demo.other\"").unwrap() < text.find_substring("\"name\":\"demo.types\"").unwrap())
    expect(text.contains_substring("\"qualified_name\":\"demo.types.Health\""))
    expect(text.contains_substring("\"qualified_name\":\"demo.other.Health\""))
    expect(text.contains_substring("\"kind\":\"type_alias\""))
    expect(text.contains_substring("\"alias_target\":{\"kind\":\"primitive\",\"name\":\"int\""))
    expect(text.contains_substring("\"kind\":\"type_parameter\",\"name\":\"T\",\"index\":0"))
    expect(text.contains_substring("\"kind\":\"reference\",\"name\":\"ref\""))
    expect(text.contains_substring("\"kind\":\"pointer\",\"name\":\"ptr\""))
    expect(text.contains_substring("\"module\":\"demo.types\",\"qualified_name\":\"demo.types.Health\""))
    expect(text.contains_substring("\"module\":\"demo.other\",\"qualified_name\":\"demo.other.Health\""))


@[test]
function test_inspect_android_target_label_uses_abi() -> void:
    var root = make_temp("mtc-inspect-android-abi-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "main.mt", "function main() -> int:\n    return 0\n")
    var entry = path_ops.join(root.as_str(), "main.mt")
    defer: entry.release()
    var roots = span[str]()
    var outcome = inspect_mod.inspect_path_with_abi(
        entry.as_str(), roots, resolver.Platform.android, "x86_64"
    )
    defer: outcome.release()
    expect(outcome.ok, outcome.json.as_str())
    expect(outcome.json.as_str().contains_substring("\"target\":\"android-x86_64\""))

    var multi = inspect_mod.inspect_path_with_abi(
        entry.as_str(), roots, resolver.Platform.android, "arm64-v8a+x86_64"
    )
    defer: multi.release()
    expect(multi.ok, multi.json.as_str())
    expect(multi.json.as_str().contains_substring("\"target\":\"android-arm64-v8a+x86_64\""))


@[test]
function test_inspect_private_declaration_and_cli_help() -> void:
    var root = make_temp("mtc-inspect-private-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(),
        "private.mt",
        "public attribute[struct] marked()\n"
        "@[marked]\n"
        "struct Secret:\n"
        "    value: int\n",
    )
    var outcome = inspect_fixture(root, "private.mt")
    defer: outcome.release()
    expect(outcome.ok, outcome.json.as_str())
    expect(outcome.json.as_str().contains_substring("\"name\":\"Secret\""))
    expect(outcome.json.as_str().contains_substring("\"visibility\":\"private\""))
    expect(cli_help.has_command("inspect"))


@[test]
function test_inspect_bare_user_attribute_resolves_loaded_module() -> void:
    var root = make_temp("mtc-inspect-bare-attr-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "attrs.mt",
        "public attribute[field] marked(value: int)\n",
    )
    write_in(
        root.as_str(), "domain.mt",
        "public struct Thing:\n"
        "    @[marked(value = 7)]\n"
        "    field: int\n",
    )
    write_in(
        root.as_str(), "main.mt",
        "import attrs\n"
        "import domain\n\n"
        "public function main() -> int:\n"
        "    return 0\n",
    )
    var entry = path_ops.join(root.as_str(), "main.mt")
    defer: entry.release()
    let roots = array[str, 1](root.as_str())
    var outcome = inspect_mod.inspect_path_with_abi(
        entry.as_str(), roots.as_span(), resolver.Platform.linux, "",
    )
    defer: outcome.release()
    expect(outcome.ok, outcome.json.as_str())
    let text = outcome.json.as_str()
    expect(
        text.contains_substring(
            "\"name\":\"marked\",\"module\":\"attrs\",\"qualified_name\":\"attrs.marked\"",
        ),
        text,
    )
    expect(text.contains_substring("\"type\":\"int\",\"value\":7"), text)


@[test]
function test_inspect_multiline_signature_range_covers_body() -> void:
    var root = make_temp("mtc-inspect-multiline-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "multi.mt",
        "public function compute(\n"
        "    x: int,\n"
        "    y: int,\n"
        ") -> int:\n"
        "    let z = x + y\n"
        "    return z\n",
    )
    var outcome = inspect_fixture(root, "multi.mt")
    defer: outcome.release()
    expect(outcome.ok, outcome.json.as_str())
    let text = outcome.json.as_str()
    expect(text.contains_substring("\"qualified_name\":\"multi.compute\""), text)
    expect(text.contains_substring("\"end\":{\"line\":6,\"column\":13,"), text)


@[test]
function test_inspect_library_package_without_umbrella_covers_full_module_set() -> void:
    var root = make_temp("mtc-inspect-library-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"inspect_lib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(root.as_str(), "src/alpha.mt", "public function alpha() -> int:\n    return 1\n")
    write_in(root.as_str(), "src/beta.mt", "public function beta() -> int:\n    return 2\n")
    write_in(
        root.as_str(), "src/nested/gamma.mt",
        "public function gamma() -> int:\n    return 3\n",
    )
    var source_root = path_ops.join(root.as_str(), "src")
    defer: source_root.release()
    expect(
        package_manifest.find_library_umbrella(
            source_root.as_str(), "inspect_lib", resolver.Platform.linux,
        ).is_none(),
        "library package without umbrella",
    )
    var primary = package_manifest.find_library_primary(
        source_root.as_str(), "inspect_lib", resolver.Platform.linux,
    ) else:
        expect(false, "library primary")
        return
    defer: primary.release()
    expect(primary.as_str().ends_with("src/alpha.mt"), primary.as_str())
    var empty_roots = vec.Vec[str].create()
    defer: empty_roots.release()
    var target = project_mod.resolve_target(
        Option[str].some(value = root.as_str()), empty_roots.as_span(),
        resolver.Platform.linux, true, false, false,
    ).expect("library target")
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    var outcome = inspect_mod.inspect_loaded_program_with_abi(
        ref_of(snapshot.program), target.path_root.as_str(),
        target.root_module.as_str(), target.entry_rel.as_str(),
        "__mt_snapshot_root", resolver.Platform.linux, "",
    )
    defer: outcome.release()
    expect(outcome.ok, outcome.json.as_str())
    let text = outcome.json.as_str()
    expect(text.contains_substring("\"root_module\":\"alpha\""), text)
    expect(text.contains_substring("\"name\":\"alpha\",\"path\":\"src/alpha.mt\""), text)
    expect(text.contains_substring("\"name\":\"beta\",\"path\":\"src/beta.mt\""), text)
    expect(text.contains_substring("\"name\":\"nested.gamma\",\"path\":\"src/nested/gamma.mt\""), text)
