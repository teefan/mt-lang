## Tests for serialized module interfaces, interface-digest invalidation, the
## on-disk `.mti` store, and interface-driven independent lowering.

import std.fs as fs
import std.map as map_mod
import std.path as path_ops
import std.str
import std.string as string
import std.vec as vec

import mtc.c_backend.c_backend as c_backend
import mtc.build_cache as build_cache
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


@[test]
function test_interface_preserves_default_parameter_values() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_iface_defaults_") else:
        expect(false, "temp dir")
        return
    defer: cleanup_dir(ref_of(root))
    let lib_source = "public function scaled(x: int, factor: int = 3) -> int:\n    return x * factor\n"
    let main_source = "import ifacedeflib\n\nfunction main() -> int:\n    return ifacedeflib.scaled(2) - 6\n"
    expect(write_file(root.as_str(), "ifacedeflib.mt", lib_source), "write lib")
    expect(write_file(root.as_str(), "ifacedefmain.mt", main_source), "write main")
    let roots = array[str, 1](root.as_str())
    var main_path = path_ops.join(root.as_str(), "ifacedefmain.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_count(), 0)

    match find_analysis(program, "ifacedeflib"):
        Option.none:
            expect(false, "lib analysis missing")
        Option.some as lib_ref:
            var source_hash = interface_mod.hash_text(lib_source)
            defer: source_hash.release()
            var deps = vec.Vec[interface_mod.InterfaceDependency].create()
            defer: deps.release()
            var text = interface_mod.serialize_interface(
                lib_ref.value,
                "/tmp/ifacedeflib.mt",
                source_hash.as_str(),
                deps.as_span(),
                program.analyses.as_span(),
            )
            defer: text.release()
            expect(
                text.as_str().contains_substring("factor: int = 3"),
                "interface source keeps default parameter",
            )

    var whole = lowering_driver.lower_checked(program)
    expect(not whole.failed, "whole lowering failed")
    var independent = lowering_driver.lower_checked_with_interfaces(program)
    expect(not independent.failed, "independent lowering failed")
    var whole_c = c_backend.generate_c(whole.program, false, false, false)
    defer: whole_c.release()
    var independent_c = c_backend.generate_c(independent.program, false, false, false)
    defer: independent_c.release()
    expect(
        whole_c.as_str().equal(independent_c.as_str()),
        "independent C fills default arguments like whole-program lowering",
    )


@[test]
function test_interface_loader_reads_unchanged_modules_from_mti() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_iface_load_") else:
        expect(false, "temp dir")
        return
    defer: cleanup_dir(ref_of(root))
    let lib_name = "ifacefrontlib"
    let main_name = "ifacefrontmain"
    let lib_source = "public function answer(v: int) -> int:\n    return v + 1\n"
    let main_source = "import ifacefrontlib\n\nfunction main() -> int:\n    return ifacefrontlib.answer(2)\n"
    expect(write_file(root.as_str(), "ifacefrontlib.mt", lib_source), "write lib")
    expect(write_file(root.as_str(), "ifacefrontmain.mt", main_source), "write main")
    let roots = array[str, 1](root.as_str())
    var main_path = path_ops.join(root.as_str(), "ifacefrontmain.mt")
    defer: main_path.release()
    var full = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: full.release()
    expect_eq(int<-full.diagnostic_count(), 0)

    # Persist serialized interfaces for both modules.
    var wrote_lib = false
    var wrote_main = false
    var i: ptr_uint = 0
    while i < full.analyses.len():
        let ap = full.analyses.get(i) else:
            break
        let analysis = unsafe: read(ap)
        var source_hash = interface_mod.hash_text(iface_source_for(find_module_source(analysis.module_name)))
        var deps = vec.Vec[interface_mod.InterfaceDependency].create()
        var text = interface_mod.serialize_interface(
            analysis,
            analysis.source_path,
            source_hash.as_str(),
            deps.as_span(),
            full.analyses.as_span(),
        )
        let written = interface_store.write_interface_text(analysis.module_name, text.as_str())
        if analysis.module_name == lib_name:
            wrote_lib = written
        if analysis.module_name == main_name:
            wrote_main = written
        text.release()
        deps.release()
        source_hash.release()
        i += 1
    expect(wrote_lib, "write lib interface")
    expect(wrote_main, "write main interface")
    var lib_iface_path = interface_store.interface_path(lib_name)
    defer:
        match fs.remove(lib_iface_path.as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        lib_iface_path.release()
    var main_iface_path = interface_store.interface_path(main_name)
    defer:
        match fs.remove(main_iface_path.as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        main_iface_path.release()

    var cache = loader.create_module_cache()
    defer: loader.release_module_cache(ref_of(cache))
    var cached = loader.check_program_with_interface_cache(
        main_path.as_str(), roots.as_span(), resolver.Platform.linux, ptr_of(cache)
    )
    defer: cached.release()
    expect_eq(int<-cached.diagnostic_count(), 0)
    expect(cached.module_is_interface_only(lib_name), "lib loaded from mti")
    expect(cached.module_is_interface_only(main_name), "main loaded from mti")
    expect_eq(int<-cache.parse_count, 2)


function find_module_source(name: str) -> str:
    if name == "ifacefrontlib":
        return "public function answer(v: int) -> int:\n    return v + 1\n"
    return "import ifacefrontlib\n\nfunction main() -> int:\n    return ifacefrontlib.answer(2)\n"


function iface_source_for(text: str) -> str:
    return text


@[test]
function test_interface_metadata_specializes_generic_layouts_and_opaque() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_iface_glayout_") else:
        expect(false, "temp dir")
        return
    defer: cleanup_dir(ref_of(root))
    let mod_name = "ifacegenmod"
    let source = <<-MT
public struct Box[T]:
    value: T
    tag: int

public variant Outcome[T]:
    ok(value: T)
    fail(code: T)

public opaque Handle

public struct Holder:
    box: Box[int]
    opt: Option[int]
    out: Outcome[str]
    num: Outcome[int]
    h: Handle

public function make(v: int) -> Holder:
    return Holder(box = Box[int](value = v, tag = 1), opt = Option[int].some(value = v), out = Outcome[str].ok(value = "x"), num = Outcome[int].ok(value = v), h = zero[Handle])
MT
    expect(write_file(root.as_str(), "ifacegenmod.mt", source), "write gen")
    expect(
        write_file(root.as_str(), "ifacegenmain.mt", "import ifacegenmod\n\nfunction main() -> int:\n    return 0\n"),
        "write main",
    )
    let roots = array[str, 2](root.as_str(), ".")
    var main_path = path_ops.join(root.as_str(), "ifacegenmain.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_count(), 0)
    match find_analysis(program, mod_name):
        Option.none:
            expect(false, "gen analysis missing")
        Option.some as analysis_ref:
            var source_hash = interface_mod.hash_text(source)
            defer: source_hash.release()
            var deps = vec.Vec[interface_mod.InterfaceDependency].create()
            defer: deps.release()
            var text = interface_mod.serialize_interface(
                analysis_ref.value,
                "/tmp/ifacegenmod.mt",
                source_hash.as_str(),
                deps.as_span(),
                program.analyses.as_span(),
            )
            defer: text.release()
            let meta = text.as_str()
            expect(
                meta.contains_substring("layout=struct ifacegenmod_Box_int size=8 align=4"),
                "concrete generic struct layout",
            )
            expect(
                meta.contains_substring("field=ifacegenmod_Box_int.value offset=0 size=4 align=4"),
                "concrete generic struct field",
            )
            expect(
                meta.contains_substring("layout=variant ifacegenmod_Outcome_str size=24 align=8"),
                "concrete generic variant layout",
            )
            expect(
                meta.contains_substring("layout=variant ifacegenmod_Outcome_int size=8 align=4"),
                "concrete generic variant int layout",
            )
            expect(
                meta.contains_substring("layout=variant std_option_Option_int size=8 align=4"),
                "prelude option concrete layout",
            )
            expect(
                meta.contains_substring("layout=struct ifacegenmod_Holder size=56 align=8"),
                "holder layout resolves opaque",
            )
            expect(
                meta.contains_substring("field=ifacegenmod_Holder.h offset=48 size=8 align=8"),
                "opaque field pointer layout",
            )


@[test]
function test_unit_source_cache_roundtrip_and_key_mismatch() -> void:
    let key = "mtc-unit-test-v1\nmodule=probe\nsource=abc\n"
    let source = "int probe_main(void) { return 0; }\n"
    let metadata = "parallel=1\nsym:probe_main\n"
    build_cache.unit_source_store(key, source, metadata)
    match build_cache.unit_source_lookup(key):
        Option.some as cached_ref:
            var cached = cached_ref.value
            expect(cached.source.as_str() == source, "cached unit source")
            expect(cached.metadata.as_str() == metadata, "cached unit metadata")
            cached.source.release()
            cached.metadata.release()
        Option.none:
            expect(false, "unit source cache lookup missed")
    match build_cache.unit_source_lookup("different-key"):
        Option.some as unexpected:
            var cached = unexpected.value
            cached.source.release()
            cached.metadata.release()
            expect(false, "unit source cache matched wrong key")
        Option.none:
            pass


@[test]
function test_cross_module_default_enum_argument_lowers_to_qualified_constant() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_iface_enum_default_") else:
        expect(false, "temp dir")
        return
    defer: cleanup_dir(ref_of(root))
    let lib_source = "public enum Choice: int\n    first = 1\n    second = 2\n\npublic function pick(value: Choice = Choice.second) -> int:\n    match value:\n        Choice.first:\n            return 1\n        Choice.second:\n            return 2\n        _:\n            return 0\n"
    let main_source = "import ifacedefenumlib\n\nfunction main() -> int:\n    return ifacedefenumlib.pick() - 2\n"
    expect(write_file(root.as_str(), "ifacedefenumlib.mt", lib_source), "write lib")
    expect(write_file(root.as_str(), "ifacedefenummain.mt", main_source), "write main")
    let roots = array[str, 1](root.as_str())
    var main_path = path_ops.join(root.as_str(), "ifacedefenummain.mt")
    defer: main_path.release()
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_count(), 0)
    var whole = lowering_driver.lower_checked(program)
    expect(not whole.failed, "enum default lowering failed")
    var whole_c = c_backend.generate_c(whole.program, false, false, false)
    defer: whole_c.release()
    let generated = whole_c.as_str()
    expect(
        generated.contains_substring("ifacedefenumlib_Choice_second"),
        "default enum argument uses the qualified C constant",
    )
    expect(
        not generated.contains_substring("Choice.second"),
        "default enum argument does not emit source-dotted syntax",
    )
