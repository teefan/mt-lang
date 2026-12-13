## In-language tests for the build flag collectors.
## Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.build as build
import mtc.loader.module_loader as loader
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
