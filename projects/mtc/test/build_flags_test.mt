## In-language tests for the build flag collectors.
## Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.build as build
import mtc.loader.module_loader as loader
import mtc.loader.package_manifest as package_manifest
import mtc.loader.path_resolver as resolver


function write_file(dir: str, name: str, content: str) -> bool:
    var path = path_ops.join(dir, name)
    defer: path.release()

    match fs.create_directories(path_ops.dirname(path.as_str())):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            pass

    match fs.write_text(path.as_str(), content):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            return true


function release_flags(owned_flags: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 0
    while i < owned_flags.len():
        let flag_ptr = owned_flags.get(i) else:
            break
        unsafe:
            read(flag_ptr).release()
        i += 1
    owned_flags.release()


@[test]
function test_compiler_flags_split_compile_and_link() -> void:
    ## `compiler_flag` used to be parsed and stored but never read.  A compile
    ## flag must reach every unit; `-L`/`-l`/`-Wl,` must reach only the link.
    var root = fs.create_temporary_directory_in_system_temp("mtc_bf_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    let lib_source = <<-SRC
        external

        compiler_flag "-DMT_PROBE=1"
        compiler_flag "-L/tmp/probe-lib"
        compiler_flag "-Wl,-rpath,/tmp/probe-lib"
    SRC
    let main_source = <<-SRC
        import lib as c

        function main() -> int:
            return 0
    SRC
    if not write_file(root.as_str(), "lib.mt", lib_source):
        expect(false, "write lib")
        return
    if not write_file(root.as_str(), "main.mt", main_source):
        expect(false, "write main")
        return

    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    let roots = array[str, 1](root.as_str())
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()

    var compile_flags = vec.Vec[string.String].create()
    defer: release_flags(ref_of(compile_flags))
    var link_flags = vec.Vec[string.String].create()
    defer: release_flags(ref_of(link_flags))
    build.collect_compiler_flags(program, ref_of(compile_flags), ref_of(link_flags))

    expect_eq(int<-compile_flags.len(), 1)
    expect_eq(int<-link_flags.len(), 2)
    let compile_ptr = compile_flags.get(0) else:
        expect(false, "missing compile flag")
        return
    expect_eq(unsafe: read(compile_ptr).as_str(), "-DMT_PROBE=1")
    let link_ptr = link_flags.get(0) else:
        expect(false, "missing link flag")
        return
    expect_eq(unsafe: read(link_ptr).as_str(), "-L/tmp/probe-lib")


@[test]
function test_header_fingerprint_tracks_local_header_content() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_header_fp_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    let lib_source = <<-SRC
        external

        include "probe.h"
    SRC
    let main_source = <<-SRC
        import lib as c

        function main() -> int:
            return 0
    SRC
    if not write_file(root.as_str(), "probe.h", "typedef int probe_t;\n"):
        expect(false, "write header")
        return
    if not write_file(root.as_str(), "lib.mt", lib_source):
        expect(false, "write lib")
        return
    if not write_file(root.as_str(), "main.mt", main_source):
        expect(false, "write main")
        return

    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    let roots = array[str, 1](root.as_str())
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_count(), 0)

    var before = build.program_header_fingerprint(program, roots.as_span())
    defer: before.release()
    expect(before.as_str().contains_substring("header:probe.h="), "fingerprint names the local header")
    expect(not before.as_str().contains_substring("header:probe.h=missing"), "local header resolved")

    if not write_file(root.as_str(), "probe.h", "typedef long probe_t;\n"):
        expect(false, "rewrite header")
        return
    var after = build.program_header_fingerprint(program, roots.as_span())
    defer: after.release()
    expect(not before.as_str().equal(after.as_str()), "header content changes the fingerprint")


@[test]
function test_package_manifest_parses_native_freestanding_fields() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_native_pkg_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    if not write_file(root.as_str(), "boot.S", ".text\n"):
        expect(false, "write boot.S")
        return
    if not write_file(root.as_str(), "shim.c", "void shim(void) {}\n"):
        expect(false, "write shim.c")
        return
    if not write_file(root.as_str(), "linker.ld", "ENTRY(_start)\n"):
        expect(false, "write linker.ld")
        return
    let manifest_text = <<-SRC
        [package]
        name = "native_pkg"
        source_root = "src"

        [build]
        entry = "src/main.mt"
        freestanding = true
        target = "x86_64-unknown-none"
        linker_script = "linker.ld"
        sources = ["boot.S", "shim.c"]
        compiler_flags = ["-mno-red-zone", "-Wl,--gc-sections"]
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_opt:
                    var pkg = package_opt.value
                    defer: pkg.release()
                    expect(pkg.freestanding, "freestanding flag parsed")
                    match pkg.target:
                        Option.some as target_name:
                            expect_eq(target_name.value.as_str(), "x86_64-unknown-none")
                        Option.none:
                            expect(false, "target missing")
                    expect_eq(int<-pkg.sources.len(), 2)
                    expect_eq(int<-pkg.compiler_flags.len(), 2)
                    match pkg.linker_script:
                        Option.some as script:
                            var expected = path_ops.join(root.as_str(), "linker.ld")
                            defer: expected.release()
                            expect_eq(script.value.as_str(), expected.as_str())
                        Option.none:
                            expect(false, "linker script missing")
                    let flag_ptr = pkg.compiler_flags.get(0) else:
                        expect(false, "missing compiler flag")
                        return
                    expect_eq(unsafe: read(flag_ptr).as_str(), "-mno-red-zone")
                Option.none:
                    expect(false, "package did not load")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(false, message.as_str())


@[test]
function test_package_manifest_rejects_unknown_target() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_bad_target_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    let manifest_text = <<-SRC
        [package]
        name = "bad_target"
        source_root = "src"

        [build]
        entry = "src/main.mt"
        target = "bogus-unknown-none"
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "unknown target should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("unknown build.target bogus-unknown-none"))
