## Tests for serialized module interfaces, interface-digest invalidation, the
## on-disk `.mti` store, and interface-driven independent lowering.

import std.fs as fs
import std.map as map_mod
import std.path as path_ops
import std.str
import std.string as string
import std.vec as vec

import mtc.c_backend.c_backend as c_backend
import mtc.loader.interface as interface_mod
import mtc.loader.interface_store as interface_store
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.lowering.driver as lowering_driver
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types


function cleanup_dir(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    dir.release()


function write_file(dir: str, relative: str, content: str) -> bool:
    var full = path_ops.join(dir, relative)
    defer: full.release()
    match fs.create_directories(path_ops.dirname(full.as_str())):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            pass
    match fs.write_text(full.as_str(), content):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            return true


function find_analysis(program: loader.Program, module_name: str) -> Option[analyzer.Analysis]:
    var i: ptr_uint = 0
    while i < program.analyses.len():
        let ap = program.analyses.get(i) else:
            break
        let analysis = unsafe: read(ap)
        if analysis.module_name == module_name:
            return Option[analyzer.Analysis].some(value = analysis)
        i += 1
    return Option[analyzer.Analysis].none

const LIB_SOURCE: str = <<-MT
public const SCALE: int = 3

public struct Point:
    x: int
    y: int

public function sum(p: Point) -> int:
    return p.x + p.y

public function scale_sum(p: Point) -> int:
    return sum(p) * SCALE

public function identity[T](x: T) -> T:
    return x
MT

const LIB_SOURCE_BODY_EDIT: str = <<-MT
public const SCALE: int = 3

public struct Point:
    x: int
    y: int

public function sum(p: Point) -> int:
    return p.y + p.x

public function scale_sum(p: Point) -> int:
    return sum(p) * SCALE

public function identity[T](x: T) -> T:
    return x
MT

const LIB_SOURCE_SIGNATURE_EDIT: str = <<-MT
public const SCALE: int = 4

public struct Point:
    x: int
    y: int

public function sum(p: Point) -> int:
    return p.x + p.y + 1

public function scale_sum(p: Point) -> int:
    return sum(p) * SCALE

public function identity[T](x: T) -> T:
    return x
MT

const MAIN_SOURCE: str = <<-MT
import lib

function main() -> int:
    let p = lib.Point(x = 2, y = 4)
    return lib.scale_sum(p)
MT


@[test]
function test_interface_roundtrip_preserves_abi_layout_and_bodies() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_iface_rt_") else:
        expect(false, "temp dir")
        return
    defer: cleanup_dir(ref_of(root))
    expect(write_file(root.as_str(), "lib.mt", LIB_SOURCE), "write lib")
    expect(write_file(root.as_str(), "main.mt", MAIN_SOURCE), "write main")
    let roots = array[str, 1](root.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(
        main_path.as_str(), roots.as_span(), resolver.Platform.linux
    )
    defer: program.release()
    expect_eq(int<-program.diagnostic_count(), 0)

    match find_analysis(program, "lib"):
        Option.none:
            expect(false, "lib analysis missing")
            return
        Option.some as lib_ref:
            let lib_analysis = lib_ref.value
            var deps = vec.Vec[interface_mod.InterfaceDependency].create()
            defer: deps.release()
            var digest = interface_mod.compute_interface_digest(
                lib_analysis, program.analyses.as_span()
            )
            defer: digest.release()
            var source_hash = interface_mod.hash_text(LIB_SOURCE)
            defer: source_hash.release()
            var text = interface_mod.serialize_interface(
                lib_analysis,
                "/tmp/lib.mt",
                source_hash.as_str(),
                deps.as_span(),
                program.analyses.as_span(),
            )
            defer: text.release()
            let full = text.as_str()
            expect(full.starts_with("MTI 1\n"), "magic header")
            expect(full.contains_substring("module=lib\n"), "module header")
            expect(full.contains_substring("layout=struct lib_Point size=8 align=4"), "struct layout")
            expect(full.contains_substring("field=lib_Point.x offset=0 size=4 align=4"), "field offset")
            expect(full.contains_substring("field=lib_Point.y offset=4 size=4 align=4"), "second offset")
            expect(full.contains_substring("abi=const lib.SCALE public=1 type=int value=3"), "const abi")
            expect(full.contains_substring("abi=function lib.sum public=1"), "function abi")
            expect(full.contains_substring("generic=1"), "generic metadata")
            # Generic body is retained; ordinary runtime bodies are stubbed.
            expect(full.contains_substring("function identity[T](x: T) -> T:\n    return x"), "generic body")
            expect(full.contains_substring("function sum(p: Point) -> int:\n    pass"), "stub body")
            expect(not full.contains_substring("p.x + p.y"), "implementation body excluded")

            match interface_mod.parse_interface(full):
                Option.none:
                    expect(false, "interface parse failed")
                Option.some as parsed_ref:
                    var parsed = parsed_ref.value
                    defer: interface_mod.release_parsed_interface(ref_of(parsed))
                    expect(parsed.module_name.as_str() == "lib", "module name")
                    expect(parsed.digest.as_str() == digest.as_str(), "digest roundtrip")
                    expect(parsed.source.len > 0, "interface source present")
                    let file = interface_mod.parse_interface_source(parsed)
                    expect(file.declarations.len > 0, "interface declarations parsed")
                    var standalone = analyzer.check_source_file(file)
                    expect_eq(int<-standalone.diagnostics.len(), 0)
                    expect(
                        parsed.metadata.as_str().contains_substring("layout=struct lib_Point"),
                        "metadata inspection",
                    )


@[test]
function test_interface_digest_ignores_ordinary_body_only_edits() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_iface_dig_") else:
        expect(false, "temp dir")
        return
    defer: cleanup_dir(ref_of(root))
    expect(write_file(root.as_str(), "lib.mt", LIB_SOURCE), "write lib")
    expect(write_file(root.as_str(), "main.mt", MAIN_SOURCE), "write main")
    let roots = array[str, 1](root.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var cache = loader.create_module_cache()
    defer: loader.release_module_cache(ref_of(cache))
    var first = loader.check_program_with_source(
        main_path.as_str(), roots.as_span(), resolver.Platform.linux, "", false, ptr_of(cache), null
    )
    expect_eq(int<-first.diagnostic_count(), 0)
    expect_eq(int<-cache.parse_count, 2)
    expect_eq(int<-cache.analysis_count, 2)
    match find_analysis(first, "lib"):
        Option.some as lib_ref:
            var d1 = interface_mod.compute_interface_digest(
                lib_ref.value, first.analyses.as_span()
            )
            defer: d1.release()
            expect_eq(int<-d1.len, 16)
        Option.none:
            expect(false, "lib missing")
    first.release()

    # Implementation-only edit: lib re-parses/re-analyzes, but its interface
    # digest is unchanged, so main keeps its cached analysis.
    expect(write_file(root.as_str(), "lib.mt", LIB_SOURCE_BODY_EDIT), "edit lib body")
    var second = loader.check_program_with_source(
        main_path.as_str(), roots.as_span(), resolver.Platform.linux, "", false, ptr_of(cache), null
    )
    expect_eq(int<-second.diagnostic_count(), 0)
    expect_eq(int<-cache.parse_count, 3)
    expect_eq(int<-cache.analysis_count, 3)
    match find_analysis(second, "lib"):
        Option.some as lib_ref:
            var d2 = interface_mod.compute_interface_digest(
                lib_ref.value, second.analyses.as_span()
            )
            defer: d2.release()
            expect_eq(int<-d2.len, 16)
        Option.none:
            expect(false, "lib missing")
    second.release()

    # Interface-visible constant change: lib and dependent main re-analyze.
    expect(write_file(root.as_str(), "lib.mt", LIB_SOURCE_SIGNATURE_EDIT), "edit lib sig")
    var third = loader.check_program_with_source(
        main_path.as_str(), roots.as_span(), resolver.Platform.linux, "", false, ptr_of(cache), null
    )
    expect_eq(int<-third.diagnostic_count(), 0)
    expect_eq(int<-cache.parse_count, 4)
    expect_eq(int<-cache.analysis_count, 5)
    third.release()


@[test]
function test_interface_store_write_read_matches_source_hash() -> void:
    let module_name = "__mtc_interface_store_probe"
    var text = string.String.from_str(
        "MTI 1\nmodule=__mtc_interface_store_probe\npath=/tmp/probe.mt\nsource=abcdef0123456789\ndigest=0123456789abcdef\nkind=ordinary\n--source--\nfunction main() -> int:\n    return 0\n"
    )
    defer: text.release()
    expect(interface_store.write_interface_text(module_name, text.as_str()), "write interface")
    match interface_store.read_cached_interface(module_name):
        Option.some as parsed_ref:
            var parsed = parsed_ref.value
            expect(parsed.module_name.as_str() == module_name, "read module")
            expect(parsed.source_hash.as_str() == "abcdef0123456789", "read source hash")
            expect(parsed.digest.as_str() == "0123456789abcdef", "read digest")
            interface_mod.release_parsed_interface(ref_of(parsed))
        Option.none:
            expect(false, "cached interface missing")
    var path = interface_store.interface_path(module_name)
    defer: path.release()
    match fs.remove(path.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()


@[test]
function test_independent_interface_lowering_matches_whole_program_ir() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_iface_lower_") else:
        expect(false, "temp dir")
        return
    defer: cleanup_dir(ref_of(root))
    expect(write_file(root.as_str(), "lib.mt", LIB_SOURCE), "write lib")
    expect(write_file(root.as_str(), "main.mt", MAIN_SOURCE), "write main")
    let roots = array[str, 1](root.as_str())
    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    var program = loader.check_program(
        main_path.as_str(), roots.as_span(), resolver.Platform.linux
    )
    defer: program.release()
    expect_eq(int<-program.diagnostic_count(), 0)

    var whole = lowering_driver.lower_checked(program)
    expect(not whole.failed, "whole lowering failed")
    var independent = lowering_driver.lower_checked_with_interfaces(program)
    expect(not independent.failed, "independent lowering failed")
    var whole_c = c_backend.generate_c(whole.program, false, false, false)
    defer: whole_c.release()
    var independent_c = c_backend.generate_c(independent.program, false, false, false)
    defer: independent_c.release()
    expect(whole_c.as_str().equal(independent_c.as_str()), "independent C matches whole")
