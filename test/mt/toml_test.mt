# In-language tests for std.toml (migrated from
# test/std/std_toml_test.rb, run by `mtc test`).

import std.str as str
import std.string as string
import std.toml as toml

function parse_document(text_value: str) -> toml.Document:
    var parsed = toml.parse(text_value)
    if parsed.is_failure():
        var error = parsed.take_error()
        error.release()
        fatal(c"toml parse failed")
    return parsed.take_success()


@[test]
function test_toml_parse_query_render_roundtrip() -> void:
    var source = string.String.create()
    defer: source.release()
    source.append("schema_version = 2\n")
    source.append("root_package = \"snake_duel\"\n")
    source.append("active = true\n")
    source.append("\n")
    source.append("[dependencies]\n")
    source.append("\"teefan.ui\" = { path = \"../../libs/ui\", version = \"1.2.3\" }\n")
    source.append("\n")
    source.append("[[package]]\n")
    source.append("name = \"snake_duel\"\n")
    source.append("dependency_ids = [\"ui-v1\", \"ui-v2\"]\n")

    var document = parse_document(source.as_str())

    match document.get_integer("schema_version"):
        Option.some as int_payload:
            expect(int_payload.value == long<-2, "schema_version == 2")
        Option.none:
            expect(false, "schema_version missing")

    match document.get_boolean("active"):
        Option.some as bool_payload:
            expect(bool_payload.value)
        Option.none:
            expect(false, "active missing")

    let deps = document.get_table("dependencies")
    expect(deps != null, "dependencies table present")

    unsafe:
        let dep_spec = read(ptr[toml.Table]<-deps).get_object("teefan.ui")
        expect(dep_spec != null, "teefan.ui object present")
        match read(ptr[toml.Object]<-dep_spec).get_string("path"):
            Option.some as path_payload:
                expect(path_payload.value.equal("../../libs/ui"))
            Option.none:
                expect(false, "dependency path missing")
        match read(ptr[toml.Object]<-dep_spec).get_string("version"):
            Option.some as version_payload:
                expect(version_payload.value.equal("1.2.3"))
            Option.none:
                expect(false, "dependency version missing")

    let packages = document.get_array_table("package")
    expect(packages != null, "package array table present")

    unsafe:
        let packages_table = read(ptr[toml.ArrayTable]<-packages)
        expect(packages_table.len() == 1z, "one package entry")
        let first_package = packages_table.get(0)
        expect(first_package != null, "first package present")
        match read(ptr[toml.Object]<-first_package).get_string("name"):
            Option.some as name_payload:
                expect(name_payload.value.equal("snake_duel"))
            Option.none:
                expect(false, "package name missing")
        let dependency_ids = read(ptr[toml.Object]<-first_package).get_array("dependency_ids")
        expect(dependency_ids != null, "dependency_ids array present")
        let ids = read(ptr[toml.Array]<-dependency_ids)
        expect(ids.len() == 2z, "two dependency ids")
        match ids.get_string(1):
            Option.some as id_payload:
                expect(id_payload.value.equal("ui-v2"))
            Option.none:
                expect(false, "second dependency id missing")

    var rendered = toml.render(ref_of(document))
    defer: rendered.release()
    var reparsed = parse_document(rendered.as_str())
    match reparsed.get_string("root_package"):
        Option.some as root_payload:
            expect(root_payload.value.equal("snake_duel"))
        Option.none:
            expect(false, "root_package missing after reparse")

    var broken_result = toml.parse("[package")
    if broken_result.is_success():
        var broken = broken_result.take_success()
        expect(false, "malformed toml should fail to parse")
    else:
        var broken_error = broken_result.take_error()
        defer: broken_error.release()
        expect(broken_error.line == 1z, "error line == 1")
        expect(broken_error.column != 0z, "error column != 0")


@[test]
function test_toml_object_clone_is_independent() -> void:
    var source = string.String.create()
    defer: source.release()
    source.append("name = \"milk\"\n")
    source.append("nested = { ok = true }\n")
    var document = parse_document(source.as_str())
    var cloned = document.root.clone()
    match cloned.get_string("name"):
        Option.some as name:
            expect(name.value.equal("milk"))
        Option.none:
            expect(false, "cloned name missing")
    cloned.release()


@[test]
function test_toml_document_clone_is_independent() -> void:
    var source = string.String.create()
    defer: source.release()
    source.append("name = \"milk\"\n")
    source.append("[dependencies]\n")
    source.append("ui = { path = \"ui\" }\n")
    source.append("[[package]]\n")
    source.append("id = 1\n")
    var document = parse_document(source.as_str())
    var cloned = document.clone()
    match cloned.root.get_string("name"):
        Option.some as name:
            expect(name.value.equal("milk"))
        Option.none:
            expect(false, "cloned name missing")
    expect_eq(int<-cloned.tables.len(), 1)
    expect_eq(int<-cloned.array_tables.len(), 1)
