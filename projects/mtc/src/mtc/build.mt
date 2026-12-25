## Build driver — lower the checked program to IR, generate C, write it to a
## temporary file, compile it, and link it against any required vendored static
## libraries.  Mirrors the Ruby Build orchestration (lib/milk_tea/tooling/build.rb).
## Build-cache checks and package-graph resolution are handled by the CLI layer
## (main.mt).

import std.env as env
import std.fs as fs
import std.fmt as fmt
import std.libuv as libuv
import std.log as log
import std.path as path_ops
import std.process as process
import std.string as string
import std.stdio as stdio
import std.str
import std.vec as vec

import mtc.debug_map as debug_map
import mtc.build_cache as build_cache
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.ir as ir
import mtc.target as target_mod
import mtc.upstream_sources as upstream_sources
import mtc.c_backend.c_backend as c_backend
import mtc.loader.interface as interface_mod
import mtc.parser.ast as ast
import mtc.strings
import mtc.wasm_shell as wasm_shell
import mtc.lowering.include_scan as include_scan
import mtc.android_pack as android_pack

## What the build produces: an executable (the default), a static archive
## (`ar rcs`), or a shared object (`cc -shared`).  Mirrors the host's
## `Build` kind option; the host's own static/shared paths call a missing
## `generate_header`, so the self implements the rest of that flow.
public enum BuildKind: ubyte
    executable = 0
    kind_static = 1
    kind_shared = 2

## Native link/freestanding configuration resolved from package.toml and CLI
## overrides.  `extra_sources` are absolute paths to additional .c/.S files
## compiled and linked alongside the generated C.
public struct NativeBuildOptions:
    freestanding: bool
    target: Option[str]
    linker_script: Option[str]
    extra_sources: span[string.String]
    compiler_flags: span[string.String]
    ## Minimum Android API level used to select the NDK Clang wrapper.
    android_min_sdk: int
    ## Target Android ABI (`arm64-v8a` or `x86_64`).
    android_abi: str
    ## Requested Android activity mode (`auto`, `console`, or `native`).
    android_activity: str

## Persistent per-module C unit-source reuse inputs/outputs for split builds.
## `override_*` replace unchanged module units with cached C source; `key_*`
## maps generated unit module names to unit-cache keys for post-build storage.
public struct UnitCacheConfig:
    retain_all_functions: bool
    force_parallel_runtime: bool
    force_scratch_runtime: bool
    override_modules: span[string.String]
    override_sources: span[string.String]
    cached_metadata: span[string.String]
    key_modules: span[string.String]
    key_values: span[string.String]
    store_sources: bool


public function empty_unit_cache_config() -> UnitCacheConfig:
    return UnitCacheConfig(
        retain_all_functions = false,
        force_parallel_runtime = false,
        force_scratch_runtime = false,
        override_modules = span[string.String](),
        override_sources = span[string.String](),
        cached_metadata = span[string.String](),
        key_modules = span[string.String](),
        key_values = span[string.String](),
        store_sources = false,
    )


## Build a checked program to `output_path` using `c_compiler`.  `roots` are the
## module search roots (as passed on the CLI): the one containing `std/c` supplies
## the C ABI header include path.  `ir_program` is the caller-lowered IR (the CLI
## lowers once, so the entrypoint check and the build share a single lowering).
## When `sanitize` is true, the binary is compiled with AddressSanitizer and UBSan.
## On success the success value is the output path; on failure the error is a
## human-readable message.
public function build(
    program: loader.Program,
    ir_program: ir.Program,
    output_path: str,
    c_compiler: str,
    roots: span[str],
    sanitize: bool,
    profile: str,
    debug_guards: Option[bool],
    kind: BuildKind,
    platform: resolver.Platform,
    native: NativeBuildOptions,
    html_template: Option[str],
    assets: span[string.String],
    keep_c_path: Option[str],
    split: bool,
    shared_runtime: bool,
    object_cache: bool,
    jobs: ptr_uint,
    announce_split: bool,
    unit_cache: UnitCacheConfig,
    explain: bool,
) -> Result[string.String, string.String]:
    let is_wasm = platform == resolver.Platform.wasm
    let is_android = platform == resolver.Platform.android
    var effective_native = native
    match native.target:
        Option.some as target_name:
            if not target_mod.is_known(target_name.value):
                var message = string.String.from_str("unknown target ")
                message.append(target_name.value)
                message.append("; supported: ")
                message.append(target_mod.supported_text())
                return Result[string.String, string.String].failure(error = message)
            if target_mod.is_freestanding(target_name.value):
                effective_native.freestanding = true
        Option.none:
            pass
    if is_wasm and effective_native.freestanding:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("freestanding builds are not supported for the wasm platform")
        )
    if is_android and effective_native.freestanding:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("freestanding builds are not supported for the android platform")
        )
    if is_android and kind != BuildKind.executable:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("android target supports executable builds only")
        )
    if is_android and sanitize:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("sanitizer builds are not supported for the android platform")
        )
    if is_android and effective_native.linker_script.is_some():
        return Result[string.String, string.String].failure(
            error = string.String.from_str("linker_script is not supported for the android platform")
        )
    var android_activity: str = "console"
    if is_android:
        match validate_android_program(program, effective_native.android_min_sdk):
            Result.failure as unsupported:
                return Result[string.String, string.String].failure(error = unsupported.error)
            Result.success:
                pass
        android_activity = resolve_android_activity(program, effective_native.android_activity)
        if android_activity == "native" and not uses_vendored_raylib(program):
            return Result[string.String, string.String].failure(
                error = string.String.from_str(
                    "android.activity = \"native\" requires std.raylib (NativeActivity glue is supplied by raylib)"
                ),
            )
        if android_activity == "console" and uses_vendored_raylib(program):
            return Result[string.String, string.String].failure(
                error = string.String.from_str(
                    "raylib programs require android.activity = \"auto\" or \"native\""
                ),
            )
    if (
        kind == BuildKind.kind_static
        and (effective_native.linker_script.is_some() or effective_native.extra_sources.len > 0)
    ):
        return Result[string.String, string.String].failure(
            error = string.String.from_str("linker_script and extra_sources are not supported with --kind static")
        )
    let toolchain = prepare_build_toolchain(
        program, roots, c_compiler, output_path, platform, kind,
        effective_native.android_min_sdk, effective_native.android_abi,
    )
    var compiler_owner = string.String.create()
    defer: compiler_owner.release()
    match toolchain:
        Result.success as prepared:
            compiler_owner.release()
            compiler_owner = prepared.value
        Result.failure as failure:
            return Result[string.String, string.String].failure(error = failure.error)
    let compiler = compiler_owner.as_str()

    # Debug profile: `-g -O0`, `#line` directives, and per-loop iteration
    # guards; release: `-O3 -DNDEBUG`.  `--debug-guards`/`--no-debug-guards`
    # override the guard default (mirrors Ruby's Build#profile_compiler_flags /
    # #debug_guards_enabled?).
    let is_debug = profile == "debug"
    var guards = is_debug
    match debug_guards:
        Option.some as override:
            guards = override.value
        Option.none:
            pass

    var c_source = string.String.create()
    defer: c_source.release()
    var single_keep_c = keep_c_path
    if split:
        single_keep_c = Option[str].none
    match generate_build_c_source(ir_program, is_debug, guards, kind, effective_native.freestanding, single_keep_c):
        Result.success as generated:
            c_source.release()
            c_source = generated.value
        Result.failure as failure:
            return Result[string.String, string.String].failure(error = failure.error)

    var c_path = string.String.create()
    defer: c_path.release()
    match write_temp_c_source(output_path, c_source.as_str()):
        Result.success as written:
            c_path.release()
            c_path = written.value
        Result.failure as failure:
            return Result[string.String, string.String].failure(error = failure.error)

    var shell_path = string.String.create()
    defer: remove_shell_file(ref_of(shell_path))
    match prepare_wasm_shell(html_template, output_path, is_wasm):
        Result.success as prepared_shell:
            shell_path.release()
            shell_path = prepared_shell.value
        Result.failure as failure:
            return Result[string.String, string.String].failure(error = failure.error)

    var android_shim_path = string.String.create()
    defer: remove_shell_file(ref_of(android_shim_path))
    var android_extra_owners = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(android_extra_owners))
    if is_android and android_activity == "console":
        match fs.create_temporary_file_in_system_temp("mtc_android_shim_", ".c"):
            Result.failure as failure:
                var error = failure.error
                var message = string.String.from_str("could not create Android JNI shim file: ")
                message.append(error.message.as_str())
                error.release()
                return Result[string.String, string.String].failure(error = message)
            Result.success as created:
                android_shim_path.release()
                android_shim_path = created.value
        match android_pack.write_jni_shim(android_shim_path.as_str()):
            Result.failure as failure:
                return Result[string.String, string.String].failure(error = failure.error)
            Result.success:
                pass
        var esi: ptr_uint = 0
        while esi < effective_native.extra_sources.len:
            let source = unsafe: read(effective_native.extra_sources.data + esi)
            android_extra_owners.push(string.String.from_str(source.as_str()))
            esi += 1
        android_extra_owners.push(string.String.from_str(android_shim_path.as_str()))
        effective_native.extra_sources = android_extra_owners.as_span()
    else if is_android and android_activity == "native":
        match fs.create_temporary_file_in_system_temp("mtc_android_native_shim_", ".c"):
            Result.failure as failure:
                var error = failure.error
                var message = string.String.from_str("could not create Android native shim file: ")
                message.append(error.message.as_str())
                error.release()
                return Result[string.String, string.String].failure(error = message)
            Result.success as created:
                android_shim_path.release()
                android_shim_path = created.value
        match android_pack.write_native_shim(android_shim_path.as_str(), assets):
            Result.failure as failure:
                return Result[string.String, string.String].failure(error = failure.error)
            Result.success:
                pass
        var esi: ptr_uint = 0
        while esi < effective_native.extra_sources.len:
            let source = unsafe: read(effective_native.extra_sources.data + esi)
            android_extra_owners.push(string.String.from_str(source.as_str()))
            esi += 1
        android_extra_owners.push(string.String.from_str(android_shim_path.as_str()))
        effective_native.extra_sources = android_extra_owners.as_span()

    var command = vec.Vec[str].create()
    defer: command.release()

    # C ABI struct definitions (`fs_support.h`, etc.) live under `<root>/std/c`;
    # add the include path from whichever root contains that directory.
    var include_flag = std_c_include_flag(roots)
    defer: include_flag.release()

    # Binding build flags (include paths and implementation defines) that the
    # raw std.c.* modules require but do not express as source directives — e.g.
    # raygui needs its header include path plus -DRAYGUI_IMPLEMENTATION.  These
    # mirror the Ruby raw-binding registry entries.  They are needed to compile
    # the generated C, so they precede the input in every kind.
    #
    var android_ndk_key = string.String.create()
    defer: android_ndk_key.release()
    if is_android:
        match android_pack.ndk_cache_key():
            Result.success as key_payload:
                android_ndk_key.release()
                android_ndk_key = key_payload.value
            Result.failure as failure:
                return Result[string.String, string.String].failure(error = failure.error)

    # The `*_IMPLEMENTATION` subset is tracked separately because a split build
    # must compile the header implementation exactly once: every self-contained
    # unit includes those headers, so passing the define to every unit would define
    # every raygui/GL helper in every object (`multiple definition` at link).
    var binding_impl_flags = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(binding_impl_flags))
    var binding_flags = collect_binding_flags(
        program, roots, ref_of(binding_impl_flags), unit_cache.force_parallel_runtime, platform,
        effective_native.android_min_sdk, effective_native.android_abi, android_ndk_key.as_str(),
    )
    defer: release_owned_strings(ref_of(binding_flags))

    # Link libraries declared via `link "..."` directives in external modules
    # (e.g. `link "uv"` in std.c.fs → `-luv`) and the vendored static-library
    # search paths plus their system dependencies.  Collected once for both the
    # wasm and native command shapes; released after the compiler runs.  The
    # vendored `-L` flags must precede the `-l` flags so a vendored static
    # archive wins over a same-named system shared library.
    var link_flags = collect_link_flags(program, unit_cache.force_parallel_runtime, platform)
    defer: release_owned_strings(ref_of(link_flags))
    var vendored_flags = collect_vendored_link_flags(
        program, roots, platform, effective_native.android_abi, effective_native.android_min_sdk,
        android_ndk_key.as_str(),
    )
    defer: release_owned_strings(ref_of(vendored_flags))
    # `compiler_flag "..."` directives.  Compile flags reach every unit; link
    # flags (`-L`, `-l`, `-Wl,`) reach only the final link command.
    var compiler_flags = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(compiler_flags))
    var compiler_link_flags = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(compiler_link_flags))
    collect_compiler_flags(program, ref_of(compiler_flags), ref_of(compiler_link_flags))
    var nfi: ptr_uint = 0
    while nfi < effective_native.compiler_flags.len:
        let raw_flag = unsafe: read(effective_native.compiler_flags.data + nfi).as_str()
        if compiler_flag_is_link_only(raw_flag):
            if not owned_flag_seen(ref_of(compiler_link_flags), raw_flag):
                compiler_link_flags.push(string.String.from_str(raw_flag))
        else:
            if not owned_flag_seen(ref_of(compiler_flags), raw_flag):
                compiler_flags.push(string.String.from_str(raw_flag))
        nfi += 1
    push_target_compiler_flags(effective_native, platform, ref_of(compiler_flags))
    if (is_android or platform == resolver.Platform.windows) and uses_binding_module(program, "std.c.tls"):
        match vendored_source_root(roots, "mbedtls-upstream"):
            Option.some as mbed_root:
                var include_dir = path_ops.join(mbed_root.value, "third_party/mbedtls-upstream/include")
                var include_flag = string.String.from_str("-I")
                include_flag.append(include_dir.as_str())
                compiler_flags.push(include_flag)
                include_dir.release()
            Option.none:
                pass
    if (is_android or platform == resolver.Platform.windows) and uses_binding_module(program, "std.c.sqlite3"):
        match vendored_source_root(roots, "sqlite3-upstream"):
            Option.some as sqlite_root:
                var include_dir = path_ops.join(sqlite_root.value, "third_party/sqlite3-upstream")
                var include_flag = string.String.from_str("-I")
                include_flag.append(include_dir.as_str())
                compiler_flags.push(include_flag)
                include_dir.release()
            Option.none:
                pass
    if is_android and include_flag.starts_with("-I") and include_flag.len > 2:
        var compat_path = path_ops.join(
            include_flag.as_str().slice(2, include_flag.len - 2), "android_compat.h"
        )
        if fs.is_file(compat_path.as_str()):
            compiler_flags.push(string.String.from_str("-include"))
            compiler_flags.push(compat_path)
        else:
            compat_path.release()
    if is_android and android_activity == "native":
        match android_pack.native_app_glue_dir():
            Result.failure as failure:
                return Result[string.String, string.String].failure(error = failure.error)
            Result.success as glue_payload:
                var glue_dir = glue_payload.value
                defer: glue_dir.release()
                var glue_flag = string.String.from_str("-I")
                glue_flag.append(glue_dir.as_str())
                compiler_flags.push(glue_flag)

    if split and shared_runtime and is_wasm and not is_emscripten_compiler(compiler):
        return Result[string.String, string.String].failure(
            error = string.String.from_str("--shared-runtime requires an Emscripten compiler for wasm")
        )
    if not split and shared_runtime:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("--shared-runtime requires module object mode (omit --single-file)")
        )
    if shared_runtime and effective_native.freestanding:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("--shared-runtime is not supported with freestanding builds")
        )
    if split:
        match fs.remove(c_path.as_str()):
            Result.success:
                pass
            Result.failure:
                pass
        return build_split(
            program,
            ir_program,
            output_path,
            compiler,
            platform,
            roots,
            is_wasm,
            shell_path.as_str(),
            assets,
            is_debug,
            guards,
            sanitize,
            kind,
            effective_native,
            include_flag.as_str(),
            ref_of(binding_flags),
            ref_of(binding_impl_flags),
            ref_of(compiler_flags),
            ref_of(compiler_link_flags),
            ref_of(link_flags),
            ref_of(vendored_flags),
            keep_c_path,
            shared_runtime,
            object_cache,
            jobs,
            announce_split,
            unit_cache,
            explain,
        )

    var owned_args = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(owned_args))

    let is_static = kind == BuildKind.kind_static
    var object_path = string.String.create()
    defer: object_path.release()

    push_compile_arguments(
        ref_of(command), compiler, is_wasm, is_android, is_debug, sanitize, is_static, kind, effective_native,
        include_flag.as_str(), ref_of(binding_flags), ref_of(compiler_flags), ref_of(compiler_link_flags),
        ref_of(link_flags), ref_of(vendored_flags), ref_of(owned_args), assets,
        c_path.as_str(), output_path, shell_path.as_str(), ref_of(object_path),
    )

    match process.capture(command.as_span()):
        Result.success as captured:
            var result = captured.value
            defer: result.stdout.release()
            defer: result.stderr.release()
            if result.status.exit_code != 0:
                var details = string.String.from_str(result.stdout.as_str())
                details.append(result.stderr.as_str())
                if details.len() == 0:
                    details.release()
                    return Result[string.String, string.String].failure(
                        error = string.String.from_str("C compiler failed")
                    )
                var message = string.String.from_str("C compiler failed:\n")
                message.append(details.as_str())
                details.release()
                return Result[string.String, string.String].failure(error = message)

            if is_static:
                # `ar rcs` replaces a member of the same name but keeps stale
                # members from earlier objects; the generated object's name is
                # build-unique, so start from a clean archive.
                if fs.exists(output_path):
                    match fs.remove(output_path):
                        Result.success:
                            pass
                        Result.failure as stale_failure:
                            var stale_error = stale_failure.error
                            var message = string.String.create()
                            message.append("archiver failed:\n")
                            message.append(stale_error.message.as_str())
                            stale_error.release()
                            return Result[string.String, string.String].failure(error = message)
                var archive_cmd = vec.Vec[str].create()
                defer: archive_cmd.release()
                archive_cmd.push("ar")
                archive_cmd.push("rcs")
                archive_cmd.push(output_path)
                archive_cmd.push(object_path.as_str())
                match process.capture(archive_cmd.as_span()):
                    Result.success as archived:
                        var archive_result = archived.value
                        defer: archive_result.stdout.release()
                        defer: archive_result.stderr.release()
                        if archive_result.status.exit_code != 0:
                            var message = string.String.from_str("archiver failed:\n")
                            message.append(archive_result.stdout.as_str())
                            message.append(archive_result.stderr.as_str())
                            return Result[string.String, string.String].failure(error = message)
                    Result.failure as archive_failure:
                        var archive_error = archive_failure.error
                        archive_error.release()
                        return Result[string.String, string.String].failure(
                            error = string.String.from_str("could not launch archiver 'ar'")
                        )
                match fs.remove(object_path.as_str()):
                    Result.success:
                        pass
                    Result.failure as rm_failure:
                        var rm_err = rm_failure.error
                        rm_err.release()

            # The generated C is no longer needed; a failed compile keeps it on
            # disk so the reported path stays inspectable.
            match fs.remove(c_path.as_str()):
                Result.success:
                    pass
                Result.failure as rm_failure:
                    var rm_err = rm_failure.error
                    rm_err.release()
            if kind == BuildKind.executable:
                write_debug_map(ir_program, output_path)
            return Result[string.String, string.String].success(value = string.String.from_str(output_path))
        Result.failure as failure:
            var err = failure.error
            err.release()
            var message = string.String.from_str("C compiler not found: ")
            message.append(compiler)
            return Result[string.String, string.String].failure(error = message)


## True when a module loaded from a cached `.mti` interface contributes a
## translation unit that was not restored from the persisted unit-source cache.
function output_has_interface_only_unit(
    program: loader.Program,
    output: ref[c_backend.SplitOutput],
    unit_cache: UnitCacheConfig,
) -> bool:
    var ui: ptr_uint = 0
    while ui < read(output).units.len():
        let unit_ptr = read(output).units.get(ui) else:
            break
        let unit = unsafe: read(unit_ptr)
        let name = unit.module_name.as_str()
        if (
            not module_name_in_list(unit_cache.override_modules, name)
            and program.module_is_interface_only(name)
        ):
            return true
        ui += 1
    return false


## cc-style multi-unit build: write one self-contained C translation unit per
## owning module, compile each to an object (in parallel, with per-unit object
## cache reuse), then link them (or archive them for `--kind static`).
## Single-file output remains the default for `emit-c`/fixed-point builds.
function build_split(
    program: loader.Program,
    ir_program: ir.Program,
    output_path: str,
    compiler: str,
    platform: resolver.Platform,
    roots: span[str],
    is_wasm: bool,
    shell_path: str,
    assets: span[string.String],
    is_debug: bool,
    guards: bool,
    sanitize: bool,
    kind: BuildKind,
    native: NativeBuildOptions,
    include_flag: str,
    binding_flags: ref[vec.Vec[string.String]],
    binding_impl_flags: ref[vec.Vec[string.String]],
    compiler_flags: ref[vec.Vec[string.String]],
    compiler_link_flags: ref[vec.Vec[string.String]],
    link_flags: ref[vec.Vec[string.String]],
    vendored_flags: ref[vec.Vec[string.String]],
    keep_c_path: Option[str],
    shared_runtime: bool,
    object_cache: bool,
    jobs: ptr_uint,
    announce_split: bool,
    unit_cache: UnitCacheConfig,
    explain: bool,
) -> Result[string.String, string.String]:
    let is_android = platform == resolver.Platform.android
    var output = c_backend.create_split_output()
    defer: c_backend.release_split_output(ref_of(output))
    c_backend.generate_c_split_cached(
        ir_program,
        is_debug,
        guards,
        kind != BuildKind.executable,
        native.freestanding,
        shared_runtime,
        unit_cache.retain_all_functions,
        unit_cache.force_parallel_runtime,
        unit_cache.force_scratch_runtime,
        unit_cache.override_modules,
        unit_cache.override_sources,
        ref_of(output),
    )

    # The root unit carries the program's scratch-runtime definitions.  A cached
    # root unit may predate a dependency body edit that added or removed scratch
    # helper use (possibly transitively), even though the root unit's own key is
    # unchanged.  Rebuild from full sources when the cached root's runtime
    # surface disagrees with the lowered program so the cached root is replaced
    # under the same key.
    if not shared_runtime:
        let root_name = program.root_module_name()
        let program_needs_scratch = (
            c_backend.uses_scratch_runtime(ir_program) or unit_cache.force_scratch_runtime
        )
        if module_name_in_list(unit_cache.override_modules, root_name):
            var root_source = ""
            var ui: ptr_uint = 0
            while ui < output.units.len():
                let up = output.units.get(ui) else:
                    break
                let unit = unsafe: read(up)
                if unit.is_root:
                    root_source = unit.source.as_str()
                    break
                ui += 1
            if root_source.len > 0:
                let cached_has_runtime = root_source.contains_substring("MT_SCRATCH_DEFAULT_BLOCK_SIZE")
                if cached_has_runtime != program_needs_scratch:
                    return Result[string.String, string.String].failure(
                        error = string.String.from_str("__mtc_incremental_retry__")
                    )

    if not validate_cached_units(ref_of(output), unit_cache, unit_cache.cached_metadata):
        return Result[string.String, string.String].failure(
            error = string.String.from_str("__mtc_incremental_retry__")
        )
    # An interface-loaded module that now produces a translation unit but was
    # not restored from a cached unit source would be emitted with stubbed
    # bodies (e.g., a previously unused module pulled in by a body-only edit).
    # Retry from full sources; the failed attempt is not persisted.
    if output_has_interface_only_unit(program, ref_of(output), unit_cache):
        return Result[string.String, string.String].failure(
            error = string.String.from_str("__mtc_incremental_retry__")
        )

    var split_dir = string.String.create()
    defer: split_dir.release()
    let keep_tree = keep_c_path.is_some()
    match keep_c_path:
        Option.some as path:
            split_dir.append(path.value)
        Option.none:
            match create_split_directory(object_cache):
                Option.some as created:
                    split_dir.append(created.value.as_str())
                    created.value.release()
                Option.none:
                    return Result[string.String, string.String].failure(
                        error = string.String.from_str("could not create split build directory")
                    )
    defer:
        if not keep_tree:
            match fs.remove_tree(split_dir.as_str()):
                Result.success:
                    pass
                Result.failure:
                    pass

    match fs.create_directories(split_dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            let message = string.String.from_str(error.message.as_str())
            error.release()
            return Result[string.String, string.String].failure(error = message)
        Result.success:
            pass

    var c_paths = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(c_paths))
    match list_split_paths(ref_of(output), split_dir.as_str(), ref_of(c_paths)):
        Result.success:
            pass
        Result.failure as failure:
            return Result[string.String, string.String].failure(error = failure.error)

    var object_dir = path_ops.join(split_dir.as_str(), "obj")
    defer: object_dir.release()
    match fs.create_directories(object_dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            let message = string.String.from_str(error.message.as_str())
            error.release()
            return Result[string.String, string.String].failure(error = message)
        Result.success:
            pass

    if object_cache:
        build_cache.object_prune()

    # The shared part of the binding flags is what every unit compiles with;
    # the header-implementation defines belong to the root unit alone.  Keeping
    # the implementation defines out of the base key means a unit that must not
    # see them can never reuse an object that was compiled with them (the
    # pre-0.31.2 raygui objects, for example), while the root unit's key gains
    # the suffix and recompiles.
    var shared_binding_flags = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(shared_binding_flags))
    var impl_key = string.String.create()
    defer: impl_key.release()
    filter_binding_flags(
        ref_of(binding_flags),
        ref_of(binding_impl_flags),
        ref_of(shared_binding_flags),
        ref_of(impl_key),
    )

    var header_dirs = vec.Vec[str].create()
    defer: header_dirs.release()
    append_flag_include_dirs(binding_flags, ref_of(header_dirs))
    append_flag_include_dirs(compiler_flags, ref_of(header_dirs))
    if include_flag.starts_with("-I") and include_flag.len > 2:
        header_dirs.push(include_flag.slice(2, include_flag.len - 2))
    var header_fp = include_scan.header_fingerprint(program, roots, header_dirs.as_span())
    defer: header_fp.release()

    var key_base = split_object_key_base(
        compiler,
        platform,
        is_wasm,
        is_debug,
        sanitize,
        kind,
        native.freestanding,
        include_flag,
        ref_of(shared_binding_flags),
        compiler_flags,
        header_fp.as_str(),
    )
    defer: key_base.release()

    var base_name = string.String.create()
    defer: base_name.release()
    var object_paths = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(object_paths))
    var misses = vec.Vec[SplitMiss].create()
    defer: release_split_misses(ref_of(misses))
    var object_reused = vec.Vec[bool].create()
    defer: object_reused.release()

    var reused: ptr_uint = 0
    var cache_enabled = false
    match prepare_split_objects(
        ref_of(output),
        ref_of(c_paths),
        object_dir.as_str(),
        key_base.as_str(),
        impl_key.as_str(),
        object_cache,
        ref_of(object_paths),
        ref_of(misses),
        ref_of(object_reused),
        ref_of(base_name),
    ):
        Result.failure as failed:
            return Result[string.String, string.String].failure(error = failed.error)
        Result.success as prepared:
            reused = prepared.value.reused
            cache_enabled = prepared.value.cache_enabled

    var write_index: ptr_uint = 0
    while write_index < c_paths.len():
        let reused_ptr = object_reused.get(write_index) else:
            break
        let reused_object = unsafe: read(reused_ptr)
        if keep_tree or not reused_object:
            let c_path_ptr = c_paths.get(write_index) else:
                break
            let c_path = unsafe: read(c_path_ptr).as_str()
            match write_split_source(ref_of(output), write_index, c_path):
                Result.failure as write_failure:
                    return Result[string.String, string.String].failure(error = write_failure.error)
                Result.success:
                    pass
        write_index += 1

    var compiled: ptr_uint = 0
    if misses.len() > 0:
        match compile_split_misses(
            compiler,
            is_wasm,
            is_android,
            is_debug,
            sanitize,
            kind,
            native.freestanding,
            include_flag,
            ref_of(binding_flags),
            compiler_flags,
            ref_of(shared_binding_flags),
            split_dir.as_str(),
            ref_of(c_paths),
            ref_of(object_paths),
            ref_of(misses),
            jobs,
            cache_enabled,
        ):
            Result.failure as failed:
                return Result[string.String, string.String].failure(error = failed.error)
            Result.success as compiled_count:
                compiled = compiled_count.value

    # Static archives skip the C link driver: package the compiled unit
    # objects directly with `ar`.  This is the cc-style object path for
    # `--kind static` (previously rejected because the shared data/header
    # model could not represent independent library objects).
    if kind == BuildKind.kind_static:
        if fs.exists(output_path):
            match fs.remove(output_path):
                Result.success:
                    pass
                Result.failure as stale_failure:
                    var stale_error = stale_failure.error
                    var message = string.String.from_str("archiver failed:\n")
                    message.append(stale_error.message.as_str())
                    stale_error.release()
                    return Result[string.String, string.String].failure(error = message)
        var archive_cmd = vec.Vec[str].create()
        defer: archive_cmd.release()
        archive_cmd.push("ar")
        archive_cmd.push("rcs")
        archive_cmd.push(output_path)
        var oi: ptr_uint = 0
        while oi < object_paths.len():
            let op = object_paths.get(oi) else:
                break
            archive_cmd.push(unsafe: read(op).as_str())
            oi += 1
        match process.capture(archive_cmd.as_span()):
            Result.failure as failure:
                var error = failure.error
                let message = string.String.from_str(error.message.as_str())
                error.release()
                return Result[string.String, string.String].failure(error = message)
            Result.success as archived:
                var archive_result = archived.value
                defer: archive_result.stdout.release()
                defer: archive_result.stderr.release()
                if archive_result.status.exit_code != 0:
                    var message = string.String.from_str("archiver failed:\n")
                    message.append(archive_result.stdout.as_str())
                    message.append(archive_result.stderr.as_str())
                    return Result[string.String, string.String].failure(error = message)
        store_generated_units(ref_of(output), unit_cache)
        if explain:
            emit_split_build_plan(
                program,
                ref_of(output),
                unit_cache,
                ref_of(object_reused),
                reused,
                compiled,
                cache_enabled,
                kind,
            )
        if announce_split:
            var split_line = string.String.create()
            defer: split_line.release()
            split_line.append_format(f"split: #{reused} object(s) reused, #{compiled} compiled")
            stdio.print_err_line(split_line.as_str())
        return Result[string.String, string.String].success(value = string.String.from_str(output_path))

    var owned_args = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(owned_args))
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push(compiler)
    command.push("-std=c11")
    command.push("-fwrapv")
    if is_wasm:
        # Emscripten links the per-module objects into one wasm executable with
        # the same profile/feature flags as the single-file path.
        if is_debug:
            command.push("-g")
            command.push("-O0")
        else:
            command.push("-O3")
            command.push("-DNDEBUG")
        if include_flag.len > 0:
            command.push(include_flag)
        push_owned_flags(ref_of(command), binding_flags)
        push_owned_flags(ref_of(command), compiler_flags)
        push_owned_flags(ref_of(command), compiler_link_flags)
        var wasm_link_index: ptr_uint = 0
        while wasm_link_index < object_paths.len():
            let path_ptr = object_paths.get(wasm_link_index) else:
                break
            command.push(unsafe: read(path_ptr).as_str())
            wasm_link_index += 1
        command.push("-o")
        command.push(output_path)
        command.push("--shell-file")
        command.push(shell_path)
        command.push("-sINCOMING_MODULE_JS_API=canvas,print,printErr")
        push_wasm_preloads(ref_of(command), ref_of(owned_args), assets)
        push_link_line(ref_of(command), vendored_flags, link_flags)
    else:
        if sanitize:
            command.push("-fsanitize=address,undefined")
            command.push("-fno-sanitize-recover=all")
            command.push("-fno-omit-frame-pointer")
        if is_debug:
            command.push("-g")
        if kind == BuildKind.kind_shared:
            command.push("-fPIC")
            command.push("-shared")
        if is_android:
            command.push("-fPIC")
            command.push("-shared")
            command.push("-Wl,-z,max-page-size=16384")
        if native.freestanding:
            push_freestanding_compile_flags(ref_of(command))
            push_freestanding_link_flags(ref_of(command))
        # Compile flags can carry link-affecting options (`-nostdlib`, `-no-pie`,
        # `-static`, ...).  Single-unit builds pass them on their one compile+link
        # driver call, so the split link must receive them too.
        push_owned_flags(ref_of(command), compiler_flags)
        var link_index: ptr_uint = 0
        while link_index < object_paths.len():
            let path_ptr = object_paths.get(link_index) else:
                break
            command.push(unsafe: read(path_ptr).as_str())
            link_index += 1
        push_extra_sources(ref_of(command), native.extra_sources)
        command.push("-o")
        command.push(output_path)
        push_link_line(ref_of(command), vendored_flags, link_flags)
        if is_android:
            command.push("-llog")
        push_linker_script_flag(ref_of(command), ref_of(owned_args), native.linker_script)
        push_owned_flags(ref_of(command), compiler_link_flags)

    match process.capture(command.as_span()):
        Result.success as captured:
            var result = captured.value
            defer: result.stdout.release()
            defer: result.stderr.release()
            if result.status.exit_code != 0:
                var details = string.String.from_str(result.stdout.as_str())
                details.append(result.stderr.as_str())
                var message = string.String.from_str("C compiler failed:\n")
                message.append(details.as_str())
                details.release()
                return Result[string.String, string.String].failure(error = message)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Result[string.String, string.String].failure(
                error = string.String.from_str("C compiler not found: ")
            )

    store_generated_units(ref_of(output), unit_cache)
    if explain:
        emit_split_build_plan(
            program,
            ref_of(output),
            unit_cache,
            ref_of(object_reused),
            reused,
            compiled,
            cache_enabled,
            kind,
        )
    if announce_split:
        var split_line = string.String.create()
        defer: split_line.release()
        split_line.append_format(f"split: #{reused} object(s) reused, #{compiled} compiled")
        stdio.print_err_line(split_line.as_str())
    if kind == BuildKind.executable:
        write_debug_map(ir_program, output_path)
    return Result[string.String, string.String].success(value = string.String.from_str(output_path))


## Human-readable kind name for `--explain` plan lines.
function build_kind_text(kind: BuildKind) -> str:
    if kind == BuildKind.kind_static:
        return "static"
    if kind == BuildKind.kind_shared:
        return "shared"
    return "executable"


## Print the single-file build plan line for `--explain`.
public function print_single_file_build_plan(kind: BuildKind, binary_cache_state: str) -> void:
    let kind_text = build_kind_text(kind)
    stdio.print_format(
        c"plan: mode=single-file kind=%.*s binary-cache=%.*s\n",
        int<-kind_text.len,
        kind_text.data,
        int<-binary_cache_state.len,
        binary_cache_state.data,
    )


function plan_reuse_flag(values: ref[vec.Vec[bool]], index: ptr_uint) -> bool:
    if index >= values.len():
        return false
    let flag_ptr = values.get(index) else:
        return false
    return unsafe: read(flag_ptr)


## Print the per-unit split build plan for `--explain`, after the final
## validation and compilation succeed (never for a discarded retry attempt).
function emit_split_build_plan(
    program: loader.Program,
    output: ref[c_backend.SplitOutput],
    unit_cache: UnitCacheConfig,
    object_reused: ref[vec.Vec[bool]],
    reused: ptr_uint,
    compiled: ptr_uint,
    object_cache_enabled: bool,
    kind: BuildKind,
) -> void:
    let kind_text = build_kind_text(kind)
    let runtime_text = if read(output).has_runtime: "on" else: "off"
    let unit_cache_text = if unit_cache.store_sources: "on" else: "off"
    let object_cache_text = if object_cache_enabled: "on" else: "off"
    stdio.print_format(
        c"plan: mode=split kind=%.*s runtime=%.*s unit-cache=%.*s object-cache=%.*s\n",
        int<-kind_text.len,
        kind_text.data,
        int<-runtime_text.len,
        runtime_text.data,
        int<-unit_cache_text.len,
        unit_cache_text.data,
        int<-object_cache_text.len,
        object_cache_text.data,
    )
    var ui: ptr_uint = 0
    while ui < read(output).units.len():
        let unit_ptr = read(output).units.get(ui) else:
            break
        let unit = unsafe: read(unit_ptr)
        let module_name = unit.module_name.as_str()
        let frontend_text = if program.module_is_interface_only(module_name): "mti" else: "source"
        let cached_unit = module_name_in_list(unit_cache.override_modules, module_name)
        let lowering_text = if cached_unit: "interface" else: "full"
        let unit_c_text = if cached_unit: "hit" else: "miss"
        let object_text = if plan_reuse_flag(object_reused, ui): "hit" else: "miss"
        stdio.print_format(
            c"plan: unit %.*s frontend=%.*s lowering=%.*s unit-c=%.*s object=%.*s\n",
            int<-module_name.len,
            module_name.data,
            int<-frontend_text.len,
            frontend_text.data,
            int<-lowering_text.len,
            lowering_text.data,
            int<-unit_c_text.len,
            unit_c_text.data,
            int<-object_text.len,
            object_text.data,
        )
        ui += 1
    if read(output).has_runtime:
        let runtime_object_text = if plan_reuse_flag(object_reused, read(output).units.len()): "hit" else: "miss"
        stdio.print_format(
            c"plan: runtime object=%.*s\n",
            int<-runtime_object_text.len,
            runtime_object_text.data,
        )
    stdio.print_format(
        c"plan: totals objects=%zu reused=%zu compiled=%zu\n",
        object_reused.len(),
        reused,
        compiled,
    )


## Find `needle` among newline-delimited lines of `text`.
function text_line_contains(text: str, needle: str) -> bool:
    var pos: ptr_uint = 0
    while pos <= text.len:
        var end = pos
        while end < text.len and text.byte_at(end) != 10:
            end += 1
        let line = text.slice(pos, end - pos)
        if line == needle:
            return true
        if end >= text.len:
            break
        pos = end + 1
    return false


function module_name_in_list(modules: span[string.String], name: str) -> bool:
    var i: ptr_uint = 0
    while i < modules.len:
        unsafe:
            if read(modules.data + i).as_str() == name:
                return true
        i += 1
    return false


function build_unit_symbol_metadata(unit: c_backend.SplitUnit) -> string.String:
    var meta = string.String.create()
    meta.append("parallel=")
    meta.append(if unit.needs_parallel: "1" else: "0")
    meta.push_byte('\n')
    meta.append("scratch=")
    meta.append(if unit.needs_scratch: "1" else: "0")
    meta.push_byte('\n')
    meta.append(unit.symbols.as_str())
    return meta


## Persist generated module-unit C sources and their symbol metadata after a
## successful split build (skipped for units restored from cache).
function store_generated_units(output: ref[c_backend.SplitOutput], config: UnitCacheConfig) -> void:
    if not config.store_sources:
        return
    var ui: ptr_uint = 0
    while ui < output.units.len():
        let unit_ptr = output.units.get(ui) else:
            break
        let unit = unsafe: read(unit_ptr)
        if module_name_in_list(config.override_modules, unit.module_name.as_str()):
            ui += 1
            continue
        var key: str = ""
        var ki: ptr_uint = 0
        while ki < config.key_modules.len and ki < config.key_values.len:
            var key_module: str
            var key_value: string.String
            unsafe:
                key_module = read(config.key_modules.data + ki).as_str()
                key_value = read(config.key_values.data + ki)
            if key_module == unit.module_name.as_str():
                key = key_value.as_str()
                break
            ki += 1
        if key.len > 0:
            var metadata = build_unit_symbol_metadata(unit)
            build_cache.unit_source_store(key, unit.source.as_str(), metadata.as_str())
            metadata.release()
        ui += 1
    # Record modules that legitimately produced no translation unit (e.g.
    # prelude modules contributing only generic/comptime bodies) so a later
    # interface-only load does not mistake them for evicted unit sources.
    var ki: ptr_uint = 0
    while ki < config.key_modules.len and ki < config.key_values.len:
        var key_module: str
        var key_value: string.String
        unsafe:
            key_module = read(config.key_modules.data + ki).as_str()
            key_value = read(config.key_values.data + ki)
        var has_unit = false
        var scan: ptr_uint = 0
        while scan < output.units.len():
            let up = output.units.get(scan) else:
                break
            if unsafe: read(up).module_name.as_str() == key_module:
                has_unit = true
                break
            scan += 1
        if not has_unit:
            build_cache.unit_source_store(key_value.as_str(), "", "parallel=0\nscratch=0\n")
        ki += 1


## Validate cached unit surfaces against the freshly lowered hybrid IR:
##   * every symbol the hybrid view assigns to a cached module must already be
##     defined in its cached unit (no missing synthetics/specializations), and
##   * no symbol a newly generated unit defines may already be defined by a
##     cached unit (no duplicate external definitions).
function validate_cached_units(
    output: ref[c_backend.SplitOutput],
    config: UnitCacheConfig,
    cached_metadata: span[string.String],
) -> bool:
    if config.override_modules.len == 0:
        return true
    var ci: ptr_uint = 0
    while ci < output.units.len():
        let unit_ptr = output.units.get(ci) else:
            break
        let unit = unsafe: read(unit_ptr)
        var matched_override = false
        var meta_text: str = ""
        var mi: ptr_uint = 0
        while mi < config.override_modules.len:
            let namep = unsafe: read(config.override_modules.data + mi)
            if namep.as_str() == unit.module_name.as_str():
                matched_override = true
                if mi < cached_metadata.len:
                    unsafe:
                        meta_text = read(cached_metadata.data + mi).as_str()
                break
            mi += 1
        if matched_override:
            # Every symbol expected from the hybrid IR view must be defined in
            # the cached module C.  Symbol metadata lines are `sym:<name>`.
            var pos: ptr_uint = 0
            let sym_text = unit.symbols.as_str()
            while pos <= sym_text.len:
                var end = pos
                while end < sym_text.len and sym_text.byte_at(end) != 10:
                    end += 1
                let line = sym_text.slice(pos, end - pos)
                if line.len > 0 and not text_line_contains(meta_text, line):
                    return false
                if end >= sym_text.len:
                    break
                pos = end + 1
        else:
            # A newly generated unit must not collide with any symbol cached
            # in an unchanged module's unit.
            var oi: ptr_uint = 0
            while oi < config.override_modules.len and oi < cached_metadata.len:
                unsafe:
                    let cached = read(cached_metadata.data + oi)
                    var pos: ptr_uint = 0
                    let own = unit.symbols.as_str()
                    while pos <= own.len:
                        var end = pos
                        while end < own.len and own.byte_at(end) != 10:
                            end += 1
                        let line = own.slice(pos, end - pos)
                        if line.len > 0 and text_line_contains(cached.as_str(), line):
                            return false
                        if end >= own.len:
                            break
                        pos = end + 1
                oi += 1
        ci += 1
    return true


struct SplitPreparation:
    reused: ptr_uint
    cache_enabled: bool


## The generated C text for unit `index`, including the optional shared
## runtime unit that follows the module units.
function split_source_text(output: ref[c_backend.SplitOutput], index: ptr_uint) -> str:
    if index < output.units.len():
        let unit_ptr = output.units.get(index) else:
            return ""
        return unsafe: read(unit_ptr).source.as_str()
    if output.has_runtime:
        return output.runtime_source.as_str()
    return ""


## Paths for every generated unit plus the optional runtime unit, without
## writing any files yet; object-cache hits do not need their `.c` files.
function list_split_paths(
    output: ref[c_backend.SplitOutput],
    dir: str,
    c_paths: ref[vec.Vec[string.String]],
) -> Result[bool, string.String]:
    var ui: ptr_uint = 0
    while ui < output.units.len():
        let _unit_ptr = output.units.get(ui) else:
            break
        var file_name = string.String.create()
        file_name.append("unit_")
        file_name.append(strings.uint_to_str(ui))
        file_name.append(".c")
        var unit_path = path_ops.join(dir, file_name.as_str())
        file_name.release()
        read(c_paths).push(unit_path)
        ui += 1
    if output.has_runtime:
        read(c_paths).push(path_ops.join(dir, "runtime.c"))
    return Result[bool, string.String].success(value = true)


function write_split_source(
    output: ref[c_backend.SplitOutput],
    index: ptr_uint,
    path: str,
) -> Result[bool, string.String]:
    let source = split_source_text(output, index)
    match fs.write_text(path, source):
        Result.failure as failure:
            var error = failure.error
            let message = string.String.from_str(error.message.as_str())
            error.release()
            return Result[bool, string.String].failure(error = message)
        Result.success:
            return Result[bool, string.String].success(value = true)


## Materialize cached objects for a split build and collect the misses.  The
## base blob is written once and verified before any per-object lookup.
function prepare_split_objects(
    output: ref[c_backend.SplitOutput],
    c_paths: ref[vec.Vec[string.String]],
    object_dir: str,
    key_base: str,
    impl_key: str,
    object_cache: bool,
    object_paths: ref[vec.Vec[string.String]],
    misses: ref[vec.Vec[SplitMiss]],
    object_reused: ref[vec.Vec[bool]],
    base_name: ref[string.String],
) -> Result[SplitPreparation, string.String]:
    var cache_enabled = object_cache
    if cache_enabled:
        match build_cache.object_base_prepare(key_base):
            Option.some as prepared_base:
                read(base_name).append(prepared_base.value.as_str())
                prepared_base.value.release()
            Option.none:
                cache_enabled = false

    var reused: ptr_uint = 0
    var ci: ptr_uint = 0
    while ci < c_paths.len():
        var object_path = string.String.create()
        object_path.append(object_dir)
        object_path.append("/part_")
        object_path.append(strings.uint_to_str(ci))
        object_path.append(".o")

        var key = string.String.create()
        var used_cache = false
        if cache_enabled:
            let source = split_source_text(output, ci)
            key.append("base:")
            key.append(read(base_name).as_str())
            # The root module unit (index 0) is the one compiled with the
            # header-implementation defines; its key must carry them or a stale
            # object built without them could be reused after this split.
            if ci == 0 and impl_key.len > 0:
                key.append("\nunit-impl:\n")
                key.append(impl_key)
            key.append("\nsource:\n")
            key.append(source)
            match build_cache.object_lookup(key.as_str()):
                Option.some as cached:
                    if build_cache.object_materialize(cached.value.as_str(), object_path.as_str()):
                        reused += 1
                        used_cache = true
                    cached.value.release()
                Option.none:
                    pass
        read(object_paths).push(object_path)
        if used_cache:
            read(object_reused).push(true)
            key.release()
        else:
            read(object_reused).push(false)
            read(misses).push(SplitMiss(index = ci, key = key))
        ci += 1
    return Result[SplitPreparation, string.String].success(
        value = SplitPreparation(reused = reused, cache_enabled = cache_enabled)
    )


## Compile the cache misses with at most `jobs` in flight.  The batch returns
## results in miss order, so the first failure is the first object in input
## order; successful objects are stored back under their material.
function compile_split_misses(
    compiler: str,
    is_wasm: bool,
    is_android: bool,
    is_debug: bool,
    sanitize: bool,
    kind: BuildKind,
    freestanding: bool,
    include_flag: str,
    binding_flags: ref[vec.Vec[string.String]],
    compiler_flags: ref[vec.Vec[string.String]],
    shared_flags: ref[vec.Vec[string.String]],
    split_dir: str,
    c_paths: ref[vec.Vec[string.String]],
    object_paths: ref[vec.Vec[string.String]],
    misses: ref[vec.Vec[SplitMiss]],
    jobs: ptr_uint,
    cache_enabled: bool,
) -> Result[ptr_uint, string.String]:
    var command_sets = vec.Vec[vec.Vec[str]].create()
    defer: release_command_sets(ref_of(command_sets))
    var batch = vec.Vec[process.BatchCommand].create()
    defer: batch.release()

    # Header-implementation defines (`-DRAYGUI_IMPLEMENTATION`, the GL registry
    # helpers) reach the root unit only.  Every self-contained unit includes the
    # binding headers it needs, so putting the defines on every unit would
    # define every helper in every object (`multiple definition`).
    var mi: ptr_uint = 0
    while mi < misses.len():
        let miss_ptr = misses.get(mi) else:
            break
        let miss = unsafe: read(miss_ptr)
        let source_ptr = c_paths.get(miss.index) else:
            break
        let object_ptr = object_paths.get(miss.index) else:
            break
        let source_path = unsafe: read(source_ptr).as_str()
        let object_path = unsafe: read(object_ptr).as_str()
        var command: vec.Vec[str]
        if miss.index == 0:
            command = split_object_command(
                compiler,
                source_path,
                object_path,
                is_wasm,
                is_android,
                is_debug,
                sanitize,
                kind,
                freestanding,
                include_flag,
                binding_flags,
                compiler_flags,
                split_dir,
            )
        else:
            command = split_object_command(
                compiler,
                source_path,
                object_path,
                is_wasm,
                is_android,
                is_debug,
                sanitize,
                kind,
                freestanding,
                include_flag,
                ref_of(shared_flags),
                compiler_flags,
                split_dir,
            )
        command_sets.push(command)
        batch.push(process.BatchCommand(command = command.as_span(), cwd = Option[str].none))
        mi += 1

    var jobs_now = jobs
    if jobs_now == 0:
        jobs_now = process.cpu_count()
        if jobs_now > 8:
            jobs_now = 8
    if jobs_now > 64:
        jobs_now = 64

    match process.capture_batch(batch.as_span(), jobs_now):
        Result.failure as failure:
            var error = failure.error
            let message = string.String.from_str(error.message.as_str())
            error.release()
            return Result[ptr_uint, string.String].failure(error = message)
        Result.success as payload:
            var results = payload.value
            defer: release_capture_results(ref_of(results))
            var compiled: ptr_uint = 0
            var ri: ptr_uint = 0
            while ri < results.len():
                let result_ptr = results.get(ri) else:
                    break
                let result = unsafe: read(result_ptr)
                if not result.status.success():
                    var details = string.String.from_str(result.stdout.as_str())
                    details.append(result.stderr.as_str())
                    var message = string.String.from_str("C compiler failed:\n")
                    message.append(details.as_str())
                    details.release()
                    return Result[ptr_uint, string.String].failure(error = message)
                let miss_ptr = misses.get(ri) else:
                    break
                let miss = unsafe: read(miss_ptr)
                if cache_enabled:
                    let object_ptr = object_paths.get(miss.index) else:
                        break
                    build_cache.object_store(miss.key.as_str(), unsafe: read(object_ptr).as_str())
                compiled += 1
                ri += 1
            return Result[ptr_uint, string.String].success(value = compiled)


## Key material shared by every object in one split build: compiler identity,
## profile/sanitizer/shared flags, include flags and configuration defines, a
## format version.  Header-implementation defines are deliberately absent:
## they belong to the root unit only, and that unit's key adds them
## (`prepare_split_objects`).  The per-source suffix is added by the caller.
function append_flag_include_dirs(flag_values: ref[vec.Vec[string.String]], dirs: ref[vec.Vec[str]]) -> void:
    var i: ptr_uint = 0
    while i < flag_values.len():
        let fp = flag_values.get(i) else:
            break
        let flag = unsafe: read(fp).as_str()
        if flag.starts_with("-I") and flag.len > 2:
            dirs.push(flag.slice(2, flag.len - 2))
        i += 1


## Fingerprint of local C headers for the binary cache, plus the inputs of the
## vendored Clay archive when the program links it.  Binding include flags are
## derived exactly as `build()` derives them; package/native compiler flags
## disable binary caching and are therefore not needed here.
public function program_header_fingerprint(
    program: loader.Program,
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
) -> string.String:
    var ndk_key = string.String.create()
    defer: ndk_key.release()
    if platform == resolver.Platform.android:
        match android_pack.ndk_cache_key():
            Result.success as key_payload:
                ndk_key.release()
                ndk_key = key_payload.value
            Result.failure as failure:
                var error = failure.error
                error.release()
    var impl_flags = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(impl_flags))
    var binding_flags = collect_binding_flags(
        program, roots, ref_of(impl_flags), false, platform,
        android_min_sdk, android_abi, ndk_key.as_str(),
    )
    defer: release_owned_strings(ref_of(binding_flags))
    var dirs = vec.Vec[str].create()
    defer: dirs.release()
    append_flag_include_dirs(ref_of(binding_flags), ref_of(dirs))
    var fingerprint = include_scan.header_fingerprint(program, roots, dirs.as_span())
    # A cache hit returns before `build()` prepares the vendored libraries, so
    # the Clay archive's inputs (`clay_archive_material`) must travel in the
    # key: otherwise a binary linked against an old adapter could be reused
    # after an adapter or pin edit.
    if uses_binding_module(program, "std.c.clay"):
        var material = clay_archive_material(roots)
        var digest = interface_mod.hash_text(material.as_str())
        material.release()
        fingerprint.append("\nclay-archive:")
        fingerprint.append(digest.as_str())
        digest.release()
    return fingerprint


function split_object_key_base(
    compiler: str,
    platform: resolver.Platform,
    is_wasm: bool,
    is_debug: bool,
    sanitize: bool,
    kind: BuildKind,
    freestanding: bool,
    include_flag: str,
    binding_flags: ref[vec.Vec[string.String]],
    compiler_flags: ref[vec.Vec[string.String]],
    header_fingerprint: str,
) -> string.String:
    var key = string.String.create()
    key.append("mtc-object-cache-v3\n")
    var ccid = build_cache.cc_identity(compiler)
    key.append(ccid.as_str())
    ccid.release()
    key.append("\ncc:")
    key.append(compiler)
    key.append("\nplatform:")
    key.append(resolver.platform_suffix(platform))
    key.append("\nwasm:")
    if is_wasm:
        key.append("1")
    else:
        key.append("0")
    key.append("\nprofile:")
    if is_debug:
        key.append("debug")
    else:
        key.append("release")
    key.append("\nsanitize:")
    if sanitize:
        key.append("1")
    else:
        key.append("0")
    key.append("\nshared:")
    if kind == BuildKind.kind_shared:
        key.append("1")
    else:
        key.append("0")
    key.append("\nfreestanding:")
    if freestanding:
        key.append("1")
    else:
        key.append("0")
    key.append("\ninclude:")
    key.append(include_flag)
    var i: ptr_uint = 0
    while i < binding_flags.len():
        let flag_ptr = binding_flags.get(i) else:
            break
        key.append("\nbinding:")
        key.append(unsafe: read(flag_ptr).as_str())
        i += 1
    i = 0
    while i < compiler_flags.len():
        let flag_ptr = compiler_flags.get(i) else:
            break
        key.append("\ncompiler:")
        key.append(unsafe: read(flag_ptr).as_str())
        i += 1
    key.append("\nheaders:\n")
    key.append(header_fingerprint)
    return key


function split_object_command(
    compiler: str,
    source_path: str,
    object_path: str,
    is_wasm: bool,
    is_android: bool,
    is_debug: bool,
    sanitize: bool,
    kind: BuildKind,
    freestanding: bool,
    include_flag: str,
    binding_flags: ref[vec.Vec[string.String]],
    compiler_flags: ref[vec.Vec[string.String]],
    split_dir: str,
) -> vec.Vec[str]:
    var command = vec.Vec[str].create()
    command.push(compiler)
    command.push("-std=c11")
    command.push("-fwrapv")
    if not is_wasm:
        command.push("-D_GNU_SOURCE")
    if freestanding:
        push_freestanding_compile_flags(ref_of(command))
    if sanitize:
        command.push("-fsanitize=address,undefined")
        command.push("-fno-sanitize-recover=all")
        command.push("-fno-omit-frame-pointer")
    if is_debug:
        command.push("-g")
        command.push("-O0")
    else:
        command.push("-O3")
        command.push("-DNDEBUG")
    if include_flag.len > 0:
        command.push(include_flag)
    command.push("-I")
    command.push(split_dir)
    push_owned_flags(ref_of(command), binding_flags)
    push_owned_flags(ref_of(command), compiler_flags)
    if kind == BuildKind.kind_shared or is_android:
        command.push("-fPIC")
    command.push("-c")
    command.push(source_path)
    command.push("-o")
    command.push(object_path)
    return command


## One object that missed the cache, keyed by its compact material.
struct SplitMiss:
    index: ptr_uint
    key: string.String


function release_split_misses(misses: ref[vec.Vec[SplitMiss]]) -> void:
    var i: ptr_uint = 0
    while i < misses.len():
        let miss_ptr = misses.get(i) else:
            break
        unsafe: read(miss_ptr).key.release()
        i += 1
    misses.release()


function release_command_sets(sets: ref[vec.Vec[vec.Vec[str]]]) -> void:
    var i: ptr_uint = 0
    while i < sets.len():
        let set_ptr = sets.get(i) else:
            break
        unsafe: read(set_ptr).release()
        i += 1
    sets.release()


function release_capture_results(results: ref[vec.Vec[process.CaptureResult]]) -> void:
    var i: ptr_uint = 0
    while i < results.len():
        let result_ptr = results.get(i) else:
            break
        unsafe: read(result_ptr).release()
        i += 1
    results.release()


## Create the split build's working directory.  With the object cache on, it
## lives under the cache root so cached objects can be hard-linked into place
## instead of copied (the system temp directory is often another filesystem).
## Fall back to the system temp directory when the cache root is unusable.
function create_split_directory(object_cache: bool) -> Option[string.String]:
    if object_cache:
        var root = build_cache.cache_root_path()
        defer: root.release()
        var work_dir = string.String.create()
        defer: work_dir.release()
        work_dir.append(root.as_str())
        work_dir.append("/work")
        match fs.create_directories(work_dir.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                match fs.create_temporary_directory(work_dir.as_str(), "split-"):
                    Result.success as created:
                        return Option[string.String].some(value = created.value)
                    Result.failure as failure:
                        var error = failure.error
                        error.release()

    match fs.create_temporary_directory_in_system_temp("mtc_split_"):
        Result.success as created:
            return Option[string.String].some(value = created.value)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none


## Reject Android combinations whose native integration is unavailable or
## needs an API level newer than the target.
function validate_android_program(program: loader.Program, min_sdk: int) -> Result[bool, string.String]:
    if uses_libuv_support(program) and min_sdk < 28:
        return Result[bool, string.String].failure(
            error = string.String.from_str(
                "Android libuv/parallel-for modules (std.fs/net/thread/sync/async/process) require android.min_sdk >= 28"
            ),
        )
    let unsupported = array[str, 8](
        "std.c.glfw",
        "std.c.tracy",
        "std.c.sdl3",
        "std.c.steamworks",
        "std.c.stable_diffusion",
        "std.c.curl",
        "std.c.enet",
        "std.c.zstd",
    )
    var mi: ptr_uint = 0
    while mi < program.analyses.len():
        let a_ptr = program.analyses.get(mi) else:
            break
        let analysis = unsafe: read(a_ptr)
        var i: ptr_uint = 0
        while i < 8:
            if analysis.module_name == unsupported[i]:
                var message = string.String.from_str("module ")
                message.append(analysis.module_name)
                message.append(" is not supported for android builds yet")
                return Result[bool, string.String].failure(error = message)
            i += 1
        mi += 1
    return Result[bool, string.String].success(value = true)


## Resolve the Android activity mode for a program: explicit `native`/`console`
## wins; `auto` selects NativeActivity for raylib programs and the console shell
## for everything else.
public function resolve_android_activity(program: loader.Program, requested: str) -> str:
    if requested == "native":
        return "native"
    if requested == "console":
        return "console"
    if uses_vendored_raylib(program):
        return "native"
    return "console"


## Resolve the effective C/C++ compiler for a target: Android uses the NDK
## Clang wrapper matching the ABI/min_sdk unless `--cc` explicitly overrides it;
## wasm maps the default compiler to `$EMCC`; hosted targets use the request as
## given.
public function resolve_target_compiler(
    c_compiler: str,
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
) -> Result[string.String, string.String]:
    if platform == resolver.Platform.android:
        let default_cc = env_or_default("CC", "cc")
        if c_compiler.equal("cc") or c_compiler.equal(default_cc):
            return android_pack.resolve_ndk_compiler(android_min_sdk, android_abi)
        let base = path_ops.basename(c_compiler)
        let is_android_compiler = (
            base.starts_with("aarch64-linux-android")
            or base.starts_with("x86_64-linux-android")
        )
        if not is_android_compiler:
            var unsupported = string.String.from_str("unsupported C compiler for android target: ")
            unsupported.append(c_compiler)
            unsupported.append("; use the default NDK Clang or pass an NDK android-target compiler")
            return Result[string.String, string.String].failure(error = unsupported)
        return Result[string.String, string.String].success(value = string.String.from_str(c_compiler))
    if platform == resolver.Platform.windows:
        let default_cc = env_or_default("CC", "cc")
        if c_compiler.equal("cc") or c_compiler.equal(default_cc):
            if compiler_available("x86_64-w64-mingw32-gcc"):
                return Result[
                    string.String, string.String
                ].success(value = string.String.from_str("x86_64-w64-mingw32-gcc"))
        return Result[
            string.String, string.String
        ].success(value = string.String.from_str(c_compiler))
    let is_wasm = platform == resolver.Platform.wasm
    return Result[
        string.String, string.String
    ].success(value = string.String.from_str(resolve_compiler(c_compiler, is_wasm)))


## Derive the matching C++ cross-compiler for Windows MinGW builds.
function windows_cxx_compiler(c_compiler: str) -> string.String:
    if c_compiler.ends_with("gcc"):
        var result = string.String.from_str(c_compiler.slice(0, c_compiler.len - 3))
        result.append("g++")
        return result
    if c_compiler.ends_with("clang"):
        return string.String.from_str(c_compiler)
    return string.String.from_str("x86_64-w64-mingw32-g++")


## Validate the target, resolve the C compiler, and prepare the vendored
## libraries.  Returns the compiler binary on success.
function prepare_build_toolchain(
    program: loader.Program,
    roots: span[str],
    c_compiler: str,
    output_path: str,
    platform: resolver.Platform,
    kind: BuildKind,
    android_min_sdk: int,
    android_abi: str,
) -> Result[string.String, string.String]:
    let is_wasm = platform == resolver.Platform.wasm
    let is_android = platform == resolver.Platform.android
    if is_wasm and not output_path.ends_with(".html"):
        var message = string.String.from_str("wasm output path must end with .html or omit the extension: ")
        message.append(output_path)
        return Result[string.String, string.String].failure(error = message)
    if is_wasm and kind != BuildKind.executable:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("wasm target supports executable builds only")
        )

    var compiler = string.String.create()
    match resolve_target_compiler(c_compiler, platform, android_min_sdk, android_abi):
        Result.success as resolved:
            compiler.release()
            compiler = resolved.value
        Result.failure as failure:
            compiler.release()
            return Result[string.String, string.String].failure(error = failure.error)

    if not compiler_available(compiler.as_str()):
        var message = string.String.from_str("C compiler not found: ")
        message.append(compiler.as_str())
        compiler.release()
        return Result[string.String, string.String].failure(error = message)
    if is_wasm and not is_emscripten_compiler(compiler.as_str()):
        var message = string.String.from_str("unsupported C compiler backend for wasm target: ")
        message.append(compiler.as_str())
        message.append("; use Emscripten emcc")
        compiler.release()
        return Result[string.String, string.String].failure(error = message)

    # Vendored static libraries (GLFW, the Tracy client, raylib) must exist
    # before the link step; build them on demand for raw bindings that require
    # them.
    match prepare_vendored_libraries(
        program, roots, platform, android_min_sdk, android_abi, compiler.as_str()
    ):
        Result.failure as prep_failure:
            compiler.release()
            return Result[string.String, string.String].failure(error = prep_failure.error)
        Result.success:
            pass
    return Result[string.String, string.String].success(value = compiler)


## Generate the compiled C source and, for `--keep-c`, the inspectable
## rendering.  Returns the owned compiled source.
function generate_build_c_source(
    ir_program: ir.Program,
    is_debug: bool,
    guards: bool,
    kind: BuildKind,
    freestanding: bool,
    keep_c_path: Option[str],
) -> Result[string.String, string.String]:
    var c_source = c_backend.generate_c_with_options(
        ir_program, is_debug, guards, kind != BuildKind.executable, freestanding
    )

    # `--keep-c` saves the host's inspectable rendering: no `#line` directives
    # and no debug loop guards, while the compiled source is the profile's
    # source (the host's `CBackend.emit(..., emit_line_directives: false,
    # debug_guards: false)`).
    if keep_c_path.is_some():
        let keep_path = keep_c_path.unwrap()
        var saved_source = c_backend.generate_c_with_options(
            ir_program, false, false, kind != BuildKind.executable, freestanding
        )
        defer: saved_source.release()
        let keep_dir = path_ops.dirname(keep_path)
        match fs.create_directories(keep_dir):
            Result.failure as dir_failure:
                var dir_error = dir_failure.error
                var message = string.String.from_str("could not write C to ")
                message.append(keep_path)
                message.append(": ")
                message.append(dir_error.message.as_str())
                dir_error.release()
                c_source.release()
                return Result[string.String, string.String].failure(error = message)
            Result.success:
                pass
        match fs.write_text(keep_path, saved_source.as_str()):
            Result.failure as write_failure:
                var write_error = write_failure.error
                var message = string.String.from_str("could not write C to ")
                message.append(keep_path)
                message.append(": ")
                message.append(write_error.message.as_str())
                write_error.release()
                c_source.release()
                return Result[string.String, string.String].failure(error = message)
            Result.success:
                pass
    return Result[string.String, string.String].success(value = c_source)


## Write the compiled source to a temporary path derived from its content.  A
## content hash keeps concurrent builds from clobbering each other without
## embedding a build timestamp in the binary: the C compiler records the source
## path in the object's `STT_FILE` symbol, so a time-based name made independent
## rebuilds differ.
function write_temp_c_source(output_path: str, c_source: str) -> Result[string.String, string.String]:
    var c_path = string.String.from_str("/tmp/mtc_build_")
    c_path.append(path_ops.basename(output_path))
    c_path.push_byte('_')
    var hash_value: uint = 0x811C9DC5
    var hi: ptr_uint = 0
    while hi < c_source.len:
        hash_value = (hash_value ^ uint<-c_source.byte_at(hi)) * 0x01000193
        hi += 1
    fmt.append_long_hex(ref_of(c_path), long<-hash_value)
    c_path.append(".c")
    match fs.write_text(c_path.as_str(), c_source):
        Result.success:
            return Result[string.String, string.String].success(value = c_path)
        Result.failure as failure:
            var err = failure.error
            err.release()
            c_path.release()
            return Result[string.String, string.String].failure(
                error = string.String.from_str("could not write generated C source")
            )


## Render and materialize the wasm shell (empty for native targets) and clear
## stale wasm sidecars.
function prepare_wasm_shell(
    html_template: Option[str],
    output_path: str,
    is_wasm: bool,
) -> Result[string.String, string.String]:
    var shell_path = string.String.create()
    if not is_wasm:
        return Result[string.String, string.String].success(value = shell_path)

    var template_owner = string.String.create()
    defer: template_owner.release()
    var template_path: str = "<embedded wasm shell>"
    match html_template:
        Option.some as declared:
            template_path = declared.value
            match fs.read_text(declared.value):
                Result.success as payload:
                    template_owner.release()
                    template_owner = payload.value
                Result.failure as read_failure:
                    var read_error = read_failure.error
                    var message = string.String.from_str("could not read wasm HTML template: ")
                    message.append(declared.value)
                    read_error.release()
                    shell_path.release()
                    return Result[string.String, string.String].failure(error = message)
        Option.none:
            template_owner.assign(wasm_shell.DEFAULT_TEMPLATE)

    match wasm_shell.render(template_owner.as_str(), template_path):
        Result.failure as render_failure:
            shell_path.release()
            return Result[string.String, string.String].failure(error = render_failure.error)
        Result.success as rendered:
            var shell_source = rendered.value
            defer: shell_source.release()
            match fs.create_temporary_file_in_system_temp("milk-tea-shell", ".html"):
                Result.success as created:
                    shell_path.release()
                    shell_path = created.value
                Result.failure as create_failure:
                    var create_error = create_failure.error
                    var message = string.String.from_str("could not create wasm shell file: ")
                    message.append(create_error.message.as_str())
                    create_error.release()
                    shell_path.release()
                    return Result[string.String, string.String].failure(error = message)
            match fs.write_text(shell_path.as_str(), shell_source.as_str()):
                Result.failure as write_failure:
                    var write_error = write_failure.error
                    var message = string.String.from_str("could not write wasm shell file: ")
                    message.append(write_error.message.as_str())
                    write_error.release()
                    shell_path.release()
                    return Result[string.String, string.String].failure(error = message)
                Result.success:
                    pass
    clean_wasm_artifacts(output_path)
    return Result[string.String, string.String].success(value = shell_path)


## Add target-profile defaults to the compiler flag set.  Flags land in the
## shared compile vector so single-unit, split, and object-cache keys all agree.
function push_target_compiler_flags(
    native: NativeBuildOptions,
    platform: resolver.Platform,
    compiler_flags: ref[vec.Vec[string.String]],
) -> void:
    match native.target:
        Option.some as target_name:
            if target_name.value == target_mod.X86_64_UNKNOWN_NONE:
                if not owned_flag_seen(compiler_flags, "-mno-red-zone"):
                    compiler_flags.push(string.String.from_str("-mno-red-zone"))
        Option.none:
            pass
    if platform == resolver.Platform.windows:
        if not owned_flag_seen(compiler_flags, "-static"):
            compiler_flags.push(string.String.from_str("-static"))


## Build the compiler command line for the selected target and artifact kind.
function push_freestanding_compile_flags(command: ref[vec.Vec[str]]) -> void:
    read(command).push("-ffreestanding")
    read(command).push("-fno-builtin")
    read(command).push("-fno-stack-protector")
    read(command).push("-fno-pie")
    read(command).push("-fno-pic")
    read(command).push("-fno-asynchronous-unwind-tables")


function push_freestanding_link_flags(command: ref[vec.Vec[str]]) -> void:
    read(command).push("-nostdlib")
    read(command).push("-nostartfiles")
    read(command).push("-no-pie")


function push_extra_sources(command: ref[vec.Vec[str]], extra_sources: span[string.String]) -> void:
    var i: ptr_uint = 0
    while i < extra_sources.len:
        let source = unsafe: read(extra_sources.data + i)
        read(command).push(source.as_str())
        i += 1


function push_linker_script_flag(
    command: ref[vec.Vec[str]],
    owned_args: ref[vec.Vec[string.String]],
    linker_script: Option[str],
) -> void:
    match linker_script:
        Option.some as script:
            var flag = string.String.from_str("-Wl,-T,")
            flag.append(script.value)
            let flag_text = flag.as_str()
            owned_args.push(flag)
            read(command).push(flag_text)
        Option.none:
            pass


function push_compile_arguments(
    command: ref[vec.Vec[str]],
    compiler: str,
    is_wasm: bool,
    is_android: bool,
    is_debug: bool,
    sanitize: bool,
    is_static: bool,
    kind: BuildKind,
    native: NativeBuildOptions,
    include_flag: str,
    binding_flags: ref[vec.Vec[string.String]],
    compiler_flags: ref[vec.Vec[string.String]],
    compiler_link_flags: ref[vec.Vec[string.String]],
    link_flags: ref[vec.Vec[string.String]],
    vendored_flags: ref[vec.Vec[string.String]],
    owned_args: ref[vec.Vec[string.String]],
    assets: span[string.String],
    c_path: str,
    output_path: str,
    shell_path: str,
    object_path: ref[string.String],
) -> void:
    read(command).push(compiler)
    read(command).push("-std=c11")
    read(command).push("-fwrapv")

    if is_wasm:
        if is_debug:
            read(command).push("-g")
            read(command).push("-O0")
        else:
            read(command).push("-O3")
            read(command).push("-DNDEBUG")
        if include_flag.len > 0:
            read(command).push(include_flag)
        push_owned_flags(command, binding_flags)
        push_owned_flags(command, compiler_flags)
        push_owned_flags(command, compiler_link_flags)
        read(command).push(c_path)
        read(command).push("-o")
        read(command).push(output_path)
        read(command).push("--shell-file")
        read(command).push(shell_path)
        read(command).push("-sINCOMING_MODULE_JS_API=canvas,print,printErr")
        push_wasm_preloads(command, owned_args, assets)
        push_link_line(command, vendored_flags, link_flags)
    else:
        read(command).push("-D_GNU_SOURCE")
        if sanitize:
            read(command).push("-fsanitize=address,undefined")
            read(command).push("-fno-sanitize-recover=all")
            read(command).push("-fno-omit-frame-pointer")
        if is_debug:
            read(command).push("-g")
            read(command).push("-O0")
        else:
            read(command).push("-O3")
            read(command).push("-DNDEBUG")

        if include_flag.len > 0:
            read(command).push(include_flag)
        push_owned_flags(command, binding_flags)
        push_owned_flags(command, compiler_flags)
        if native.freestanding:
            push_freestanding_compile_flags(command)

        if is_static:
            read(object_path).append(c_path.slice(0, c_path.len - 2))
            read(object_path).append(".o")
            read(command).push("-c")
            read(command).push("-o")
            read(command).push(read(object_path).as_str())
            read(command).push(c_path)
        else:
            if kind == BuildKind.kind_shared:
                read(command).push("-fPIC")
                read(command).push("-shared")
            if is_android:
                read(command).push("-fPIC")
                read(command).push("-shared")
                read(command).push("-Wl,-z,max-page-size=16384")
            if native.freestanding:
                push_freestanding_link_flags(command)
            read(command).push("-o")
            read(command).push(output_path)
            read(command).push(c_path)
            push_extra_sources(command, native.extra_sources)
            push_link_line(command, vendored_flags, link_flags)
            if is_android:
                read(command).push("-llog")
            push_linker_script_flag(command, owned_args, native.linker_script)
            push_owned_flags(command, compiler_link_flags)


function env_or_default(name: str, fallback: str) -> str:
    match env.get(name):
        Option.some as value:
            if value.value.len > 0:
                return value.value
        Option.none:
            pass
    return fallback


## The host's `Build#resolve_compiler`: a wasm build with the default C
## compiler uses `$EMCC` (default `emcc`); an explicit `--cc` is honoured.
function resolve_compiler(requested: str, is_wasm: bool) -> str:
    if not is_wasm:
        return requested
    let default_cc = env_or_default("CC", "cc")
    if requested.equal("cc") or requested.equal(default_cc):
        return env_or_default("EMCC", "emcc")
    return requested


function is_executable_file(path: str) -> bool:
    if not fs.is_file(path):
        return false
    match fs.metadata(path):
        Result.success as metadata:
            return (metadata.value.mode & 73) != 0
        Result.failure:
            return false


## The host's `compiler_available?`: a path is checked directly; a bare name is
## searched on `$PATH`.
function compiler_available(compiler: str) -> bool:
    if compiler.len == 0:
        return false

    var index: ptr_uint = 0
    while index < compiler.len:
        if compiler.byte_at(index) == 47:
            return is_executable_file(compiler)
        index += 1

    match env.get("PATH"):
        Option.some as path:
            let value = path.value
            var start: ptr_uint = 0
            var position: ptr_uint = 0
            while position <= value.len:
                if position == value.len or value.byte_at(position) == 58:
                    let segment = value.slice(start, position - start)
                    var candidate = path_ops.join(segment, compiler)
                    let found = is_executable_file(candidate.as_str())
                    candidate.release()
                    if found:
                        return true
                    start = position + 1
                position += 1
            return false
        Option.none:
            return false


function ascii_lower_byte(value: ubyte) -> ubyte:
    if value >= 65 and value <= 90:
        return value + 32
    return value


function is_compiler_separator(value: ubyte) -> bool:
    return value == 45 or value == 95 or value == 46


## The host's `emscripten_backend?`: the basename (without a known executable
## suffix) split on `-_.` must contain an `emcc` token.
function is_emscripten_compiler(compiler: str) -> bool:
    let base = path_ops.basename(compiler)
    var end = base.len

    var dot = base.len
    var index: ptr_uint = 0
    while index < base.len:
        if base.byte_at(index) == 46:
            dot = index
        index += 1
    if dot < base.len:
        let suffix = base.slice(dot, base.len - dot)
        if (
            suffix.equal(".exe")
            or suffix.equal(".bat")
            or suffix.equal(".cmd")
            or suffix.equal(".com")
            or suffix.equal(".sh")
            or suffix.equal(".py")
        ):
            end = dot

    var start: ptr_uint = 0
    index = 0
    while index <= end:
        if index == end or is_compiler_separator(base.byte_at(index)):
            let token = base.slice(start, index - start)
            if token.len == 4:
                if (
                    ascii_lower_byte(token.byte_at(0)) == 101
                    and ascii_lower_byte(token.byte_at(1)) == 109
                    and ascii_lower_byte(token.byte_at(2)) == 99
                    and ascii_lower_byte(token.byte_at(3)) == 99
                ):
                    return true
            start = index + 1
        index += 1
    return false


## Append the link line in static-link order: `-L` search paths, then the
## libraries the program names (`-lbox2d` from its `link` directive), then the
## vendored libraries' own dependencies (`-lm` and friends).
##
## Order matters: a static archive must be named before the libraries that
## satisfy its symbols, or the linker drops them.  `vendored_flags` mixes both
## kinds, so emitting it as one block put `-lm` *before* `-lbox2d` — which GNU
## ld tolerates on Arch (its libm.so is a linker script that pulls libmvec) and
## rejects on Ubuntu 24.04, where `box2d_smoke` failed with `undefined
## reference to sqrtf`.
function push_link_line(
    command: ref[vec.Vec[str]],
    vendored_flags: ref[vec.Vec[string.String]],
    link_flags: ref[vec.Vec[string.String]],
) -> void:
    push_owned_flags_where(command, vendored_flags, "-L", true)
    push_owned_flags(command, link_flags)
    push_owned_flags_where(command, vendored_flags, "-L", false)


## Append the owned flags whose `-L`-prefix test equals `want_search_path`.
## `-L` names a search directory, not a library, so it belongs before the
## archive that needs it; everything else in `vendored_flags` is a dependency
## of those archives and belongs after.
function push_owned_flags_where(
    command: ref[vec.Vec[str]],
    values: ref[vec.Vec[string.String]],
    prefix: str,
    want_search_path: bool,
) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value = values.get(index) else:
            break
        unsafe:
            let text = read(value).as_str()
            if text.starts_with(prefix) == want_search_path:
                command.push(text)
        index += 1


function push_owned_flags(command: ref[vec.Vec[str]], values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value = values.get(index) else:
            break
        unsafe:
            command.push(read(value).as_str())
        index += 1


## `--preload-file <abs>@/<basename>` per `build.assets` entry (the host's
## `wasm_asset_flags`).  The mapping strings are owned by `owned` so the `str`
## views in `command` stay valid until the compiler runs.
function push_wasm_preloads(
    command: ref[vec.Vec[str]],
    owned: ref[vec.Vec[string.String]],
    assets: span[string.String],
) -> void:
    var index: ptr_uint = 0
    while index < assets.len:
        let asset = assets[index]
        let asset_path = asset.as_str()
        var mapping = string.String.with_capacity(asset_path.len + 2)
        mapping.append(asset_path)
        mapping.push_byte(64)
        mapping.push_byte(47)
        mapping.append(path_ops.basename(asset_path))
        command.push("--preload-file")
        command.push(mapping.as_str())
        owned.push(mapping)
        index += 1


function release_owned_strings(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value = values.get(index) else:
            break
        unsafe:
            read(value).release()
        index += 1
    values.release()


function remove_shell_file(path: ref[string.String]) -> void:
    if read(path).len > 0:
        match fs.remove(read(path).as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
    read(path).release()


## The host's `clean_output_artifacts`: remove the target and the sidecars an
## earlier emcc run may have left beside it.
function clean_wasm_artifacts(output_path: str) -> void:
    match fs.remove(output_path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass

    let base = output_path.slice(0, output_path.len - 5)
    let extensions: array[str, 6] = array[str, 6](
        ".js", ".wasm", ".data", ".worker.js", ".symbols", ".wasm.map"
    )
    var index: ptr_uint = 0
    while index < 6:
        var sidecar = string.String.from_str(base)
        sidecar.append(extensions[index])
        match fs.remove(sidecar.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
        sidecar.release()
        index += 1


## Write the `<output>.mtdbg.json` sidecar from the lowered IR.  A sidecar
## write failure must not fail the build: the binary is the deliverable, and
## the DAP bridge merely loses frame-name mapping without the map.
function write_debug_map(ir_program: ir.Program, output_path: str) -> void:
    var program_copy = ir_program
    var sidecar = debug_map.sidecar_path_for(output_path)
    defer: sidecar.release()
    var map = debug_map.from_ir(ref_of(program_copy), output_path)
    defer: debug_map.release(ref_of(map))
    match debug_map.write(ref_of(map), sidecar.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var message = failure.error
            log.warn(message.as_str())
            message.release()


## The `-I<root>/std/c` flag for the first root that contains a `std/c` directory,
## or an empty string when none do.  Mirrors Ruby's `std_c_include_flag`.
function std_c_include_flag(roots: span[str]) -> string.String:
    var i: ptr_uint = 0
    while i < roots.len:
        var root: str
        unsafe:
            root = read(roots.data + i)
        var candidate = path_ops.join(root, "std/c")
        if fs.is_directory(candidate.as_str()):
            var flag = string.String.from_str("-I")
            flag.append(candidate.as_str())
            candidate.release()
            return flag
        candidate.release()
        i += 1
    return string.String.create()


## Collect `-l<lib>` flags from every `link "<lib>"` directive in the program's
## raw external modules.  Mirrors Ruby's link-library collection.  Also adds
## `-luv` when any module uses parallel-for (libuv thread pool).
function collect_link_flags(
    program: loader.Program,
    force_parallel: bool,
    platform: resolver.Platform,
) -> vec.Vec[string.String]:
    var link_libs = vec.Vec[string.String].create()
    var uses_parallel = force_parallel
    var mi: ptr_uint = 0
    while mi < program.analyses.len():
        let a_ptr = program.analyses.get(mi) else:
            break
        let analysis = unsafe: read(a_ptr)
        if analysis.uses_parallel_for:
            uses_parallel = true
        var di: ptr_uint = 0
        while di < analysis.directives.len:
            var directive: ast.Decl
            unsafe:
                directive = read(analysis.directives.data + di)
            match directive:
                ast.Decl.decl_link as link_decl:
                    if (
                        platform == resolver.Platform.windows
                        and (
                            link_decl.value.equal("dl")
                            or link_decl.value.equal("pthread")
                            or link_decl.value.equal("rt")
                        )
                    ):
                        pass
                    else:
                        var flag = string.String.create()
                        if platform == resolver.Platform.android and link_decl.value.equal("pthread"):
                            flag.append("-pthread")
                        else:
                            flag.append("-l")
                            flag.append(link_decl.value)
                        if not link_lib_seen(ref_of(link_libs), flag.as_str()):
                            link_libs.push(flag)
                        else:
                            flag.release()
                _:
                    pass
            di += 1
        mi += 1
    if uses_parallel:
        var uv_flag = string.String.from_str("-luv")
        if not link_lib_seen(ref_of(link_libs), uv_flag.as_str()):
            link_libs.push(uv_flag)
        else:
            uv_flag.release()
    return link_libs


## True when `flag` is a linker-only `compiler_flag` value.  These must not be
## passed to a `-c` compile unit; they belong on the final link command.  Every
## other value (`-I`, `-D`, `-include`, warnings, ...) is a compile flag.
function compiler_flag_is_link_only(flag: str) -> bool:
    return flag.starts_with("-L") or flag.starts_with("-l") or flag.starts_with("-Wl,")


## Collect `compiler_flag "..."` directives from every module.  Raw modules are
## the only ones the parser gives directives, but the traversal mirrors
## `collect_link_flags` and tolerates a directive on any analysis.  Link-only
## values go to `link_flags`; everything else goes to `compile_flags`.
public function collect_compiler_flags(
    program: loader.Program,
    compile_flags: ref[vec.Vec[string.String]],
    link_flags: ref[vec.Vec[string.String]],
) -> void:
    var mi: ptr_uint = 0
    while mi < program.analyses.len():
        let a_ptr = program.analyses.get(mi) else:
            break
        let analysis = unsafe: read(a_ptr)
        var di: ptr_uint = 0
        while di < analysis.directives.len:
            var directive: ast.Decl
            unsafe:
                directive = read(analysis.directives.data + di)
            match directive:
                ast.Decl.decl_compiler_flag as compiler_decl:
                    if compiler_flag_is_link_only(compiler_decl.value):
                        if not owned_flag_seen(link_flags, compiler_decl.value):
                            link_flags.push(string.String.from_str(compiler_decl.value))
                    else if not owned_flag_seen(compile_flags, compiler_decl.value):
                        compile_flags.push(string.String.from_str(compiler_decl.value))
                _:
                    pass
            di += 1
        mi += 1


## True when an owned flag string is already collected (dedup).
function owned_flag_seen(owned_flags: ref[vec.Vec[string.String]], flag: str) -> bool:
    var i: ptr_uint = 0
    while i < owned_flags.len():
        let flag_ptr = owned_flags.get(i) else:
            break
        unsafe:
            if read(flag_ptr).as_str() == flag:
                return true
        i += 1
    return false


## True when a `-l<lib>` flag is already collected (dedup).
function link_lib_seen(link_libs: ref[vec.Vec[string.String]], flag: str) -> bool:
    var i: ptr_uint = 0
    while i < link_libs.len():
        let f_ptr = link_libs.get(i) else:
            break
        unsafe:
            if read(f_ptr).as_str() == flag:
                return true
        i += 1
    return false


## Split the binding flags into the part every unit compiles with and the
## header-implementation defines that only the root module unit may see.  The
## implementation defines are also joined into `impl_key` for the root unit's
## object-cache key.
function filter_binding_flags(
    all: ref[vec.Vec[string.String]],
    impl: ref[vec.Vec[string.String]],
    shared: ref[vec.Vec[string.String]],
    impl_key: ref[string.String],
) -> void:
    var i: ptr_uint = 0
    while i < all.len():
        let flag_ptr = all.get(i) else:
            return
        let flag = unsafe: read(flag_ptr)
        if flag_list_contains(impl, flag.as_str()):
            if read(impl_key).len > 0:
                read(impl_key).push_byte('\n')
            read(impl_key).append(flag.as_str())
        else:
            read(shared).push(string.String.from_str(flag.as_str()))
        i += 1


## True when `needle` is one of the owned flags in `flags`.  Used to split the
## header-implementation defines out of the per-unit compile flags.
function flag_list_contains(items: ref[vec.Vec[string.String]], needle: str) -> bool:
    var i: ptr_uint = 0
    while i < items.len():
        let flag_ptr = items.get(i) else:
            return false
        if unsafe: read(flag_ptr).as_str() == needle:
            return true
        i += 1
    return false


## Collect binding-specific C build flags (include paths and implementation
## defines) required by raw `std.c.*` modules that do not carry them as source
## directives.  These mirror the essential entries of the Ruby raw-binding
## registry: raylib-family modules compile against the vendored raylib headers
## with the vendored archive's build defines (`-DPLATFORM_DESKTOP_GLFW
## -DGRAPHICS_API_OPENGL_43`, matching how tmp/vendored-raylib-opengl43 is
## built), raygui needs its vendored header include path plus
## `-DRAYGUI_IMPLEMENTATION -DGRAPHICS_API_OPENGL_43`, rlgl-facing modules
## need `-DGRAPHICS_API_OPENGL_43 -DMT_LANG_GL_REGISTRY_HAVE_RAYLIB`, glfw needs
## the vendored GLFW headers (the pinned tree defines constants such as
## `GLFW_UNLIMITED_MOUSE_BUTTONS` that system headers may lack), and tracy needs
## the vendored TracyC.h include paths plus `-DTRACY_ENABLE`.  Header paths are
## resolved relative to whichever module root contains the vendored tree, so no
## absolute machine path is baked in.
function collect_binding_flags(
    program: loader.Program,
    roots: span[str],
    impl_flags: ref[vec.Vec[string.String]],
    force_libuv: bool,
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    android_ndk_key: str,
) -> vec.Vec[string.String]:
    var result = vec.Vec[string.String].create()
    var uses_raylib = false
    var uses_raymath = false
    var uses_raygui = false
    var uses_rlgl = false
    var uses_gl = false
    var uses_glfw = false
    var uses_tracy = false
    var uses_cjson = false
    var uses_box2d = false
    var uses_box3d = false
    var uses_sdl3 = false
    var uses_flecs = false
    var uses_pcre2 = false
    var uses_steamworks = false
    var uses_libuv = force_libuv
    var uses_stb = false
    var uses_stb_image = false
    var uses_stb_image_write = false
    var uses_stb_image_resize2 = false
    var uses_stb_rect_pack = false
    var uses_stb_truetype = false
    var uses_stb_vorbis = false
    var uses_miniaudio = false
    var uses_rres = false
    var uses_rpng = false
    var uses_cgltf = false
    var uses_stable_diffusion = false
    var mi: ptr_uint = 0
    while mi < program.analyses.len():
        let a_ptr = program.analyses.get(mi) else:
            break
        let analysis = unsafe: read(a_ptr)
        if analysis.module_name == "std.c.raylib":
            uses_raylib = true
        if analysis.module_name == "std.c.raymath":
            uses_raymath = true
        if analysis.module_name == "std.c.raygui":
            uses_raygui = true
        if analysis.module_name == "std.c.rlgl":
            uses_rlgl = true
        if analysis.module_name == "std.c.gl":
            uses_gl = true
        if analysis.module_name == "std.c.glfw":
            uses_glfw = true
        if analysis.module_name == "std.c.tracy":
            uses_tracy = true
        if analysis.module_name == "std.cjson":
            uses_cjson = true
        if analysis.module_name == "std.c.box2d":
            uses_box2d = true
        if analysis.module_name == "std.c.box3d":
            uses_box3d = true
        if analysis.module_name == "std.c.sdl3":
            uses_sdl3 = true
        if analysis.module_name == "std.c.flecs":
            uses_flecs = true
        if analysis.module_name == "std.c.pcre2":
            uses_pcre2 = true
        if analysis.module_name == "std.c.steamworks":
            uses_steamworks = true
        if (
            analysis.module_name == "std.c.stb_image"
            or analysis.module_name == "std.c.stb_truetype"
            or analysis.module_name == "std.c.stb_image_write"
            or analysis.module_name == "std.c.stb_image_resize2"
            or analysis.module_name == "std.c.stb_rect_pack"
            or analysis.module_name == "std.c.stb_vorbis"
        ):
            uses_stb = true
        if analysis.module_name == "std.c.stb_image":
            uses_stb_image = true
        if analysis.module_name == "std.c.stb_image_write":
            uses_stb_image_write = true
        if analysis.module_name == "std.c.stb_image_resize2":
            uses_stb_image_resize2 = true
        if analysis.module_name == "std.c.stb_rect_pack":
            uses_stb_rect_pack = true
        if analysis.module_name == "std.c.stb_truetype":
            uses_stb_truetype = true
        if analysis.module_name == "std.c.stb_vorbis":
            uses_stb_vorbis = true
        if analysis.module_name == "std.c.miniaudio":
            uses_miniaudio = true
        if analysis.module_name == "std.c.rres":
            uses_rres = true
        if analysis.module_name == "std.c.rpng":
            uses_rpng = true
        if analysis.module_name == "std.c.cgltf":
            uses_cgltf = true
        if analysis.module_name == "std.c.stable_diffusion":
            uses_stable_diffusion = true
        if is_libuv_support_module(analysis.module_name) or analysis.uses_parallel_for:
            uses_libuv = true
        mi += 1

    # Any raylib-family binding compiles against the vendored raylib headers
    # (the source the bindings were generated from) with the same defines the
    # vendored archive is built with, so the TU and the linked libraylib.a
    # agree on platform (GLFW) and GL version (4.3).
    if uses_raylib or uses_raygui or uses_rlgl:
        var raylib_src = vendored_raylib_include(roots, "src")
        defer: raylib_src.release()
        if raylib_src.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", raylib_src.as_str())))
        result.push(string.String.from_str("-DMT_LANG_GL_REGISTRY_HAVE_RAYLIB"))
        if platform == resolver.Platform.android:
            result.push(string.String.from_str("-DPLATFORM_ANDROID"))
            result.push(string.String.from_str("-DGRAPHICS_API_OPENGL_ES2"))
        else:
            result.push(string.String.from_str("-DPLATFORM_DESKTOP_GLFW"))
            result.push(string.String.from_str("-DGRAPHICS_API_OPENGL_43"))

    if uses_raymath:
        result.push(string.String.from_str("-DRAYMATH_STATIC_INLINE"))

    if uses_raygui:
        var include_dir = vendored_raylib_include(roots, "examples/shapes")
        defer: include_dir.release()
        if include_dir.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", include_dir.as_str())))
        read(impl_flags).push(string.String.from_str("-DRAYGUI_IMPLEMENTATION"))
        result.push(string.String.from_str("-DRAYGUI_IMPLEMENTATION"))
        if platform == resolver.Platform.android:
            result.push(string.String.from_str("-DGRAPHICS_API_OPENGL_ES2"))
        else:
            result.push(string.String.from_str("-DGRAPHICS_API_OPENGL_43"))

    if uses_rlgl:
        if platform == resolver.Platform.android:
            result.push(string.String.from_str("-DGRAPHICS_API_OPENGL_ES2"))
        else:
            result.push(string.String.from_str("-DGRAPHICS_API_OPENGL_43"))
        result.push(string.String.from_str("-DMT_LANG_GL_REGISTRY_HAVE_RAYLIB"))

    # `std.c.gl` includes the header-only OpenGL registry helpers; the
    # `..._IMPLEMENTATION` define compiles the loader/wrapper bodies (GL entry
    # points are resolved dynamically through raylib's loader, so no `-lGL` is
    # needed), matching the Ruby gl binding's implementation_define.
    if uses_gl:
        read(impl_flags).push(string.String.from_str("-DMT_LANG_GL_REGISTRY_HELPERS_IMPLEMENTATION"))
        result.push(string.String.from_str("-DMT_LANG_GL_REGISTRY_HELPERS_IMPLEMENTATION"))

    if uses_glfw:
        var glfw_include = vendored_tree_path(roots, "glfw-upstream/include")
        defer: glfw_include.release()
        if glfw_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", glfw_include.as_str())))
        result.push(string.String.from_str("-DMT_LANG_GL_REGISTRY_HAVE_GLFW"))

    if uses_tracy:
        var tracy_inner = vendored_tree_path(roots, "tracy-upstream/public/tracy")
        defer: tracy_inner.release()
        if tracy_inner.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", tracy_inner.as_str())))
        var tracy_public = vendored_tree_path(roots, "tracy-upstream/public")
        defer: tracy_public.release()
        if tracy_public.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", tracy_public.as_str())))
        result.push(string.String.from_str("-DTRACY_ENABLE"))

    if uses_cjson:
        var cjson_include = vendored_tree_path(roots, "cjson-upstream")
        defer: cjson_include.release()
        if cjson_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", cjson_include.as_str())))

    if uses_box2d:
        var box2d_include = vendored_tree_path(roots, "box2d-upstream/include")
        defer: box2d_include.release()
        if box2d_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", box2d_include.as_str())))

    if uses_box3d:
        var box3d_include = vendored_tree_path(roots, "box3d-upstream/include")
        defer: box3d_include.release()
        if box3d_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", box3d_include.as_str())))

    if uses_stable_diffusion:
        match stable_diffusion_prefix(roots):
            Option.some as prefix:
                var include_dir = path_ops.join(prefix.value.as_str(), "include")
                result.push(string.String.from_str(strings.join_two("-I", include_dir.as_str())))
                include_dir.release()
                prefix.value.release()
            Option.none:
                pass

    if uses_sdl3:
        var sdl3_include = vendored_tree_path(roots, "sdl3-upstream/include")
        defer: sdl3_include.release()
        if sdl3_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", sdl3_include.as_str())))
        result.push(string.String.from_str("-DSDL_MAIN_HANDLED"))
        result.push(string.String.from_str("-DMT_LANG_GL_REGISTRY_HAVE_SDL3"))

    if uses_flecs:
        var flecs_include = vendored_tree_path(roots, "flecs-upstream/distr")
        defer: flecs_include.release()
        if flecs_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", flecs_include.as_str())))

    if uses_pcre2:
        match vendored_source_root(roots, "pcre2-upstream"):
            Option.some as pcre2_root:
                var pcre2_include: string.String
                if platform == resolver.Platform.android:
                    var pcre2_prefix = android_vendored_cmake_prefix(
                        pcre2_root.value, "pcre2", android_abi, android_min_sdk, android_ndk_key
                    )
                    pcre2_include = path_ops.join(pcre2_prefix.as_str(), "include")
                    pcre2_prefix.release()
                else if platform == resolver.Platform.windows:
                    pcre2_include = path_ops.join(pcre2_root.value, "tmp/vendored-pcre2-windows-prefix/include")
                else:
                    pcre2_include = path_ops.join(pcre2_root.value, "tmp/vendored-pcre2-prefix/include")
                var include_flag = string.String.from_str("-I")
                include_flag.append(pcre2_include.as_str())
                pcre2_include.release()
                result.push(include_flag)
                result.push(string.String.from_str("-DPCRE2_CODE_UNIT_WIDTH=8"))
                if platform == resolver.Platform.windows:
                    result.push(string.String.from_str("-DPCRE2_STATIC"))
            Option.none:
                pass

    if uses_steamworks:
        var sw_include = vendored_tree_path(roots, "steamworks-sdk-upstream/public")
        defer: sw_include.release()
        if sw_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", sw_include.as_str())))

    if uses_libuv:
        var uv_include = vendored_tree_path(roots, "libuv-upstream/include")
        defer: uv_include.release()
        if uv_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", uv_include.as_str())))

    # Header-only bindings: declarations include the vendored header directly
    # and need its directory on the C include path.
    if uses_stb:
        var stb_include = vendored_tree_path(roots, "stb-upstream")
        defer: stb_include.release()
        if stb_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", stb_include.as_str())))
        # Header-only bindings need one implementation unit.  Raylib already
        # embeds the stb readers, writer, resizer, and rect packer (with global
        # symbols for the last), so define ours for those only when raylib is
        # absent.  Raylib's bundled stb_truetype is compiled with STBTT_STATIC,
        # so its symbols stay file-local and cannot satisfy std.stb_truetype;
        # always emit a truetype implementation unit.
        if uses_stb_truetype:
            read(impl_flags).push(string.String.from_str("-DSTB_TRUETYPE_IMPLEMENTATION"))
            result.push(string.String.from_str("-DSTB_TRUETYPE_IMPLEMENTATION"))
        if uses_stb_vorbis:
            read(impl_flags).push(string.String.from_str("-DSTB_VORBIS_IMPLEMENTATION"))
            result.push(string.String.from_str("-DSTB_VORBIS_IMPLEMENTATION"))
        if not uses_raylib:
            if uses_stb_image:
                read(impl_flags).push(string.String.from_str("-DSTB_IMAGE_IMPLEMENTATION"))
                result.push(string.String.from_str("-DSTB_IMAGE_IMPLEMENTATION"))
            if uses_stb_image_write:
                read(impl_flags).push(string.String.from_str("-DSTB_IMAGE_WRITE_IMPLEMENTATION"))
                result.push(string.String.from_str("-DSTB_IMAGE_WRITE_IMPLEMENTATION"))
            if uses_stb_image_resize2:
                read(impl_flags).push(string.String.from_str("-DSTB_IMAGE_RESIZE2_IMPLEMENTATION"))
                result.push(string.String.from_str("-DSTB_IMAGE_RESIZE2_IMPLEMENTATION"))
            if uses_stb_rect_pack:
                read(impl_flags).push(string.String.from_str("-DSTB_RECT_PACK_IMPLEMENTATION"))
                result.push(string.String.from_str("-DSTB_RECT_PACK_IMPLEMENTATION"))

    if uses_miniaudio:
        var miniaudio_include = vendored_tree_path(roots, "miniaudio-upstream")
        defer: miniaudio_include.release()
        if miniaudio_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", miniaudio_include.as_str())))
        read(impl_flags).push(string.String.from_str("-DMINIAUDIO_IMPLEMENTATION"))
        result.push(string.String.from_str("-DMINIAUDIO_IMPLEMENTATION"))

    if uses_rres:
        var rres_include = vendored_tree_path(roots, "rres-upstream/src")
        defer: rres_include.release()
        if rres_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", rres_include.as_str())))
        read(impl_flags).push(string.String.from_str("-DRRES_IMPLEMENTATION"))
        result.push(string.String.from_str("-DRRES_IMPLEMENTATION"))

    if uses_rpng:
        var rpng_include = vendored_tree_path(roots, "rpng-upstream/src")
        defer: rpng_include.release()
        if rpng_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", rpng_include.as_str())))
        read(impl_flags).push(string.String.from_str("-DRPNG_IMPLEMENTATION"))
        result.push(string.String.from_str("-DRPNG_IMPLEMENTATION"))
        read(impl_flags).push(string.String.from_str("-DRPNG_DEFLATE_IMPLEMENTATION"))
        result.push(string.String.from_str("-DRPNG_DEFLATE_IMPLEMENTATION"))

    if uses_cgltf:
        var cgltf_include = vendored_tree_path(roots, "cgltf-upstream")
        defer: cgltf_include.release()
        if cgltf_include.len() > 0:
            result.push(string.String.from_str(strings.join_two("-I", cgltf_include.as_str())))
        read(impl_flags).push(string.String.from_str("-DCGLTF_IMPLEMENTATION"))
        result.push(string.String.from_str("-DCGLTF_IMPLEMENTATION"))

    return result


## Absolute path to a subdirectory of the vendored raylib tree
## (`third_party/raylib-upstream/<sub>`), searched under each module root.
## Returns an empty string when no root contains the vendored tree.
function vendored_raylib_include(roots: span[str], sub: str) -> string.String:
    return vendored_tree_path(roots, strings.join_two("raylib-upstream/", sub))


## Absolute path to `third_party/<sub>` under whichever module root contains it,
## or an empty string when none do.
function vendored_tree_path(roots: span[str], sub: str) -> string.String:
    var i: ptr_uint = 0
    while i < roots.len:
        var root: str
        unsafe:
            root = read(roots.data + i)
        var relative = string.String.from_str("third_party/")
        relative.append(sub)
        var candidate = path_ops.join(root, relative.as_str())
        relative.release()
        if fs.is_directory(candidate.as_str()):
            return candidate
        candidate.release()
        i += 1
    return string.String.create()


## The module root that contains `third_party/<sub>`, or none.  Vendored builds
## write their artifacts under `<that root>/tmp/`, sharing the layout (and any
## already-built archives) with the Ruby compiler's vendored-library flow.
function vendored_source_root(roots: span[str], sub: str) -> Option[str]:
    var i: ptr_uint = 0
    while i < roots.len:
        var root: str
        unsafe:
            root = read(roots.data + i)
        var relative = string.String.from_str("third_party/")
        relative.append(sub)
        var candidate = path_ops.join(root, relative.as_str())
        relative.release()
        let found = fs.is_directory(candidate.as_str())
        candidate.release()
        if found:
            return Option[str].some(value = root)
        i += 1
    return Option[str].none


## True when the program's module closure includes the named raw binding module.
function uses_binding_module(program: loader.Program, name: str) -> bool:
    var mi: ptr_uint = 0
    while mi < program.analyses.len():
        let a_ptr = program.analyses.get(mi) else:
            break
        unsafe:
            if read(a_ptr).module_name == name:
                return true
        mi += 1
    return false


## The raw libuv module and the fs/process/sync support headers all include
## <uv.h> and link libuv, so each one needs the vendored include and archive.
function is_libuv_support_module(name: str) -> bool:
    return (
        name == "std.c.libuv"
        or name == "std.c.fs"
        or name == "std.c.process"
        or name == "std.c.sync"
        or name == "std.c.thread"
        or name == "std.c.net"
    )


function uses_libuv_support(program: loader.Program) -> bool:
    var mi: ptr_uint = 0
    while mi < program.analyses.len():
        let a_ptr = program.analyses.get(mi) else:
            break
        unsafe:
            if read(a_ptr).uses_parallel_for:
                return true
        mi += 1
    if uses_binding_module(program, "std.c.libuv"):
        return true
    if uses_binding_module(program, "std.c.fs"):
        return true
    if uses_binding_module(program, "std.c.process"):
        return true
    if uses_binding_module(program, "std.c.sync"):
        return true
    if uses_binding_module(program, "std.c.thread"):
        return true
    return uses_binding_module(program, "std.c.net")


## True when the program's module closure performs network I/O and therefore
## needs Android's INTERNET manifest permission.
public function uses_network(program: loader.Program) -> bool:
    if uses_binding_module(program, "std.net"):
        return true
    if uses_binding_module(program, "std.http"):
        return true
    return false


## Locate `third_party/<sub>` across `roots` or the compiler's data root,
## fetching it into the data root when neither has it.  The data root is where
## `mtc toolchain bootstrap` puts its trees, so the two agree, and it keeps
## upstream sources out of the user's project — a module root can be the
## program's own `src/`.
function ensure_vendored_source(roots: span[str], sub: str, name: str) -> Result[bool, string.String]:
    if vendored_source_root(roots, sub).is_some():
        return Result[bool, string.String].success(value = true)

    var data_root = upstream_sources.data_root_dir(upstream_sources.compiler_root())
    defer: data_root.release()

    var data_roots = array[str, 1](data_root.as_str())
    if vendored_source_root(data_roots, sub).is_some():
        return Result[bool, string.String].success(value = true)

    var message = string.String.create()
    defer: message.release()
    match upstream_sources.ensure_source(name, data_root.as_str(), ref_of(message)):
        Option.some:
            return Result[bool, string.String].success(value = true)
        Option.none:
            var error = string.String.from_str("vendored ")
            error.append(name)
            error.append(" source is missing and could not be fetched into ")
            error.append(data_root.as_str())
            error.append(". Run `mtc toolchain bootstrap`, or set the network/proxy that git needs. ")
            if message.len() > 0:
                error.append("(")
                error.append(message.as_str())
                error.append(")")
            return Result[bool, string.String].failure(error = error)


## The module roots to prepare vendored libraries against: the program's roots
## plus the compiler's data root, so a tree fetched there is found by the build
## steps that follow.  The returned views borrow `owned`, which the caller must
## keep alive — a `str` into a temporary `String` would dangle.
function vendored_roots(roots: span[str], owned: ref[vec.Vec[string.String]]) -> vec.Vec[str]:
    var result = vec.Vec[str].create()
    var i: ptr_uint = 0
    while i < roots.len:
        let abs_root = loader.absolute_path(unsafe: read(roots.data + i))
        owned.push(abs_root)
        let root_ptr = owned.get(owned.len() - 1) else:
            return result
        result.push(unsafe: read(root_ptr).as_str())
        i += 1
    owned.push(upstream_sources.data_root_dir(upstream_sources.compiler_root()))
    let data_root = owned.get(owned.len() - 1) else:
        return result
    result.push(unsafe: read(data_root).as_str())
    return result


## Build the vendored static libraries required by the program's raw bindings
## when their archives are not already present.  The vendored sources are pinned
## trees, so an existing archive is reused as-is.  Supported libraries:
##   - raylib family, glfw, tracy, cjson, box2d, box3d, sdl3,
##     flecs, pcre2, steamworks, libuv, stable-diffusion.cpp.
##   - clay, which additionally embeds the project-owned adapter
##     `std/c/mt_clay.c` and is keyed on its inputs (`clay_archive_key`).
## A missing source tree is fetched on demand (`ensure_vendored_source`), so a
## release install builds a vendored binding without a manual bootstrap step.
## Mirrors Ruby's VendoredCLibrary CMake/Archive `prepare!` flow in minimal form.
## The first module root with a `third_party` tree also owns `tmp/vendored-*`;
## its `tmp/` is where a cross-process build lock lives.  None when the program
## has no vendored root (nothing to serialize).
function vendored_build_lock_path(roots: span[str]) -> Option[string.String]:
    var i: ptr_uint = 0
    while i < roots.len:
        let root = unsafe: read(roots.data + i)
        var third_party = path_ops.join(root, "third_party")
        let has_tree = fs.is_directory(third_party.as_str())
        third_party.release()
        if has_tree:
            var tmp = path_ops.join(root, "tmp")
            match fs.create_directories(tmp.as_str()):
                Result.success:
                    var lock_path = path_ops.join(tmp.as_str(), "mtc-vendored-build.lock")
                    tmp.release()
                    return Option[string.String].some(value = lock_path)
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    tmp.release()
                    return Option[string.String].none
        i += 1
    return Option[string.String].none


## Record this process as the lock owner, so a waiter can tell a live build from
## a lock left behind by a crashed one.
function write_vendored_lock_owner(lock_dir: str) -> void:
    var owner_path = path_ops.join(lock_dir, "owner")
    defer: owner_path.release()
    var owner_text = string.String.create()
    defer: owner_text.release()
    owner_text.append_format(f"#{libuv.os_getpid()}")
    match fs.write_text(owner_path.as_str(), owner_text.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()


## True when the lock's recorded owner is still running.  Unknown state (no
## owner file, or no `/proc` on this platform) reports alive so a waiter never
## steals a lock it cannot judge.
function vendored_lock_owner_alive(lock_dir: str) -> bool:
    if not fs.is_directory("/proc/self"):
        return true
    var owner_path = path_ops.join(lock_dir, "owner")
    defer: owner_path.release()
    match fs.read_text(owner_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return true
        Result.success as payload:
            var owner_text = payload.value
            defer: owner_text.release()
            let pid_text = owner_text.as_str().trim_ascii_whitespace()
            if pid_text.len == 0:
                return true
            var proc_path = string.String.create()
            proc_path.append("/proc/")
            proc_path.append(pid_text)
            let alive = fs.is_directory(proc_path.as_str())
            proc_path.release()
            return alive


## Acquire the vendored build lock by creating its directory (`mkdir` fails on
## an existing directory, atomically).  Returns the held path.  A crashed owner
## is detected by pid and its directory is removed; after five minutes even an
## owner that still looks alive is treated as stale so a damaged build tree
## cannot block every later build forever.
function acquire_vendored_build_lock(roots: span[str]) -> Option[string.String]:
    match vendored_build_lock_path(roots):
        Option.none:
            return Option[string.String].none
        Option.some as path:
            var command = vec.Vec[str].create()
            defer: command.release()
            command.push("mkdir")
            command.push(path.value.as_str())
            var waited_ms: ptr_uint = 0
            while waited_ms < 300000:
                match process.capture(command.as_span()):
                    Result.success as captured:
                        var result = captured.value
                        let acquired = result.status.success()
                        result.release()
                        if acquired:
                            write_vendored_lock_owner(path.value.as_str())
                            return Option[string.String].some(value = path.value)
                        if not vendored_lock_owner_alive(path.value.as_str()):
                            # The owner died; clear its directory and retry now.
                            var removed = false
                            match fs.remove_tree(path.value.as_str()):
                                Result.success:
                                    removed = true
                                Result.failure as failure:
                                    var error = failure.error
                                    error.release()
                            if removed:
                                continue
                    Result.failure as failed:
                        # No usable mkdir: run without a lock rather than hang.
                        var error = failed.error
                        error.release()
                        path.value.release()
                        return Option[string.String].none
                libuv.sleep(50)
                waited_ms += 50
            let _ = fs.remove_tree(path.value.as_str())
            path.value.release()
            return Option[string.String].none


## The stable-diffusion.cpp backend for this build.  `MTC_SD_BACKEND=cpu|cuda`
## overrides; otherwise CUDA is used when `nvcc` and a visible GPU are present,
## and CPU otherwise (CI, non-NVIDIA machines).
function stable_diffusion_backend() -> str:
    match env.get("MTC_SD_BACKEND"):
        Option.some as value:
            if value.value.equal("cpu") or value.value.equal("cuda"):
                return value.value
        Option.none:
            pass
    if compiler_available("nvcc"):
        var arch = detect_cuda_arch()
        let has_arch = arch.len > 0
        arch.release()
        if has_arch:
            return "cuda"
    return "cpu"


## The GPU's CUDA compute capability as CMake spells it (`7.5` -> `75`).
## `MTC_SD_CUDA_ARCH` overrides; an empty result means no usable GPU was found.
function detect_cuda_arch() -> string.String:
    match env.get("MTC_SD_CUDA_ARCH"):
        Option.some as value:
            if value.value.len > 0:
                return string.String.from_str(value.value)
        Option.none:
            pass
    let command = array[str, 3]("nvidia-smi", "--query-gpu=compute_cap", "--format=csv,noheader")
    match process.capture(command.as_span()):
        Result.success as captured:
            var result = captured.value
            defer: result.release()
            match result.stdout_text():
                Option.some as text:
                    var arch = string.String.create()
                    var i: ptr_uint = 0
                    while i < text.value.len:
                        let b = text.value.byte_at(i)
                        if b != 46 and b != 10 and b != 13 and b != 32:
                            arch.push_byte(b)
                        i += 1
                    return arch
                Option.none:
                    pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    return string.String.create()


## The vendored stable-diffusion.cpp install prefix for the selected backend.
function stable_diffusion_prefix(roots: span[str]) -> Option[string.String]:
    let root = vendored_source_root(roots, "stable-diffusion.cpp-upstream") else:
        return Option[string.String].none
    let backend = stable_diffusion_backend()
    var sub = string.String.from_str("tmp/vendored-sdcpp-")
    sub.append(backend)
    sub.append("-prefix")
    var prefix = path_ops.join(root, sub.as_str())
    sub.release()
    # The prefix usually resolves through a relative module root (`.`); an
    # rpath must be absolute or the binary only runs from that same directory.
    match fs.canonicalize(prefix.as_str()):
        Result.success as canonical:
            prefix.release()
            return Option[string.String].some(value = canonical.value)
        Result.failure as failure:
            var error = failure.error
            error.release()
    return Option[string.String].some(value = prefix)


## The vendored stable-diffusion.cpp CMake build directory for the selected
## backend.  Separate from the prefix so a backend switch cannot reuse the other
## backend's CMake cache.
function stable_diffusion_build_dir(roots: span[str]) -> Option[string.String]:
    let root = vendored_source_root(roots, "stable-diffusion.cpp-upstream") else:
        return Option[string.String].none
    let backend = stable_diffusion_backend()
    var sub = string.String.from_str("tmp/vendored-sdcpp-")
    sub.append(backend)
    sub.append("-build")
    var build_dir = path_ops.join(root, sub.as_str())
    sub.release()
    return Option[string.String].some(value = build_dir)


function prepare_vendored_libraries(
    program: loader.Program,
    program_roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    # Include the compiler's data root so a tree fetched there is visible to the
    # `prepare_vendored_*` steps below.
    var root_owners = vec.Vec[string.String].create()
    defer: root_owners.release()
    var owned_roots = vendored_roots(program_roots, ref_of(root_owners))
    defer: owned_roots.release()
    let roots = owned_roots.as_span()

    # Parallel test workers (and concurrent `mtc build` processes) share the
    # `tmp/vendored-*` source and build trees.  Two CMake configures in one
    # build directory corrupt it (the second deletes the first's
    # CMakeFiles/.../CMakeCXXCompiler.cmake), so serialize preparation.
    var lock_path = string.String.create()
    var lock_held = false
    match acquire_vendored_build_lock(roots):
        Option.some as acquired_lock:
            lock_path.release()
            lock_path = acquired_lock.value
            lock_held = true
        Option.none:
            pass
    defer:
        if lock_held:
            # The owner file lives inside the lock directory, so remove the
            # tree, not the bare path.
            let _ = fs.remove_tree(lock_path.as_str())
        lock_path.release()

    if uses_vendored_raylib(program):
        match ensure_vendored_source(roots, "raylib-upstream", "raylib"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_raylib(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.glfw"):
        match ensure_vendored_source(roots, "glfw-upstream", "glfw"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_glfw(roots, platform, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.tracy"):
        match ensure_vendored_source(roots, "tracy-upstream", "tracy"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_tracy(roots, platform, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.cjson"):
        match ensure_vendored_source(roots, "cjson-upstream", "cjson"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_cjson(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.box2d"):
        match ensure_vendored_source(roots, "box2d-upstream", "box2d"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_box2d(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.box3d"):
        match ensure_vendored_source(roots, "box3d-upstream", "box3d"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_box3d(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.clay"):
        match ensure_vendored_source(roots, "clay-upstream", "clay"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_clay(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.stable_diffusion"):
        match ensure_vendored_source(roots, "stable-diffusion.cpp-upstream", "stable_diffusion_cpp"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_stable_diffusion(roots):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.sdl3"):
        match ensure_vendored_source(roots, "sdl3-upstream", "sdl3"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_sdl3(roots, platform, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.flecs"):
        match ensure_vendored_source(roots, "flecs-upstream", "flecs"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_flecs(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.pcre2"):
        match ensure_vendored_source(roots, "pcre2-upstream", "pcre2"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_pcre2(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.miniaudio"):
        match ensure_vendored_source(roots, "miniaudio-upstream", "miniaudio"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass

    if uses_binding_module(program, "std.c.steamworks"):
        match ensure_vendored_source(roots, "steamworks-sdk-upstream", "steamworks_sdk"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_steamworks(roots):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if uses_libuv_support(program):
        match ensure_vendored_source(roots, "libuv-upstream", "libuv"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        match prepare_vendored_libuv(roots, platform, android_min_sdk, android_abi, c_compiler):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

    if (
        platform == resolver.Platform.android or platform == resolver.Platform.windows
    ) and uses_binding_module(program, "std.c.sqlite3"):
        match ensure_vendored_source(roots, "sqlite3-upstream", "sqlite3"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        if platform == resolver.Platform.android:
            match prepare_vendored_sqlite3_android(roots, android_min_sdk, android_abi):
                Result.failure as failure:
                    return Result[bool, string.String].failure(error = failure.error)
                Result.success:
                    pass
        else:
            match prepare_vendored_sqlite3_windows(roots, c_compiler):
                Result.failure as failure:
                    return Result[bool, string.String].failure(error = failure.error)
                Result.success:
                    pass

    if (platform == resolver.Platform.android or platform == resolver.Platform.windows) and uses_binding_module(
        program, "std.c.tls"
    ):
        match ensure_vendored_source(roots, "mbedtls-upstream", "mbedtls"):
            Result.failure as missing:
                return Result[bool, string.String].failure(error = missing.error)
            Result.success:
                pass
        if platform == resolver.Platform.android:
            match prepare_vendored_mbedtls_android(roots, android_min_sdk, android_abi):
                Result.failure as failure:
                    return Result[bool, string.String].failure(error = failure.error)
                Result.success:
                    pass
        else:
            match prepare_vendored_mbedtls_windows(roots, c_compiler):
                Result.failure as failure:
                    return Result[bool, string.String].failure(error = failure.error)
                Result.success:
                    pass

    return Result[bool, string.String].success(value = true)


## True when the program uses a binding backed by the vendored raylib archive
## (the raylib, raygui, and rlgl bindings in Ruby's registry all set
## `vendored_library: vendored_raylib_library`).
function uses_vendored_raylib(program: loader.Program) -> bool:
    if uses_binding_module(program, "std.c.raylib"):
        return true
    if uses_binding_module(program, "std.c.raygui"):
        return true
    return uses_binding_module(program, "std.c.rlgl")


function prepare_vendored_raylib(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    if platform == resolver.Platform.android:
        return prepare_vendored_raylib_android(roots, android_min_sdk, android_abi)
    let root = vendored_source_root(roots, "raylib-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored raylib source not found: the raylib binding needs third_party/raylib-upstream to build libraylib"
        ))
    let is_windows = platform == resolver.Platform.windows

    var build_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-raylib-windows" else: "tmp/vendored-raylib-opengl43"
    )
    defer: build_dir.release()
    var archive = path_ops.join(build_dir.as_str(), "libraylib.a")
    defer: archive.release()
    # A stale archive built before rglfw.c joined the object set lacks the
    # bundled GLFW symbols; require its object marker before reusing one.  The
    # media-codecs marker invalidates archives built without the full
    # image/font/audio decoder set.
    var rglfw_object = path_ops.join(build_dir.as_str(), "rglfw.c.o")
    defer: rglfw_object.release()
    var media_marker = path_ops.join(build_dir.as_str(), "media-codecs-v1")
    defer: media_marker.release()
    if (
        fs.is_file(archive.as_str())
        and fs.is_file(rglfw_object.as_str())
        and fs.is_file(media_marker.as_str())
    ):
        return Result[bool, string.String].success(value = true)

    match fs.create_directories(build_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create tmp/vendored-raylib-opengl43 for the vendored raylib build"
            ))
        Result.success:
            pass

    var src_dir = path_ops.join(root, "third_party/raylib-upstream/src")
    defer: src_dir.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(src_dir.as_str())
    defer: include_flag.release()
    var glfw_include_dir = path_ops.join(src_dir.as_str(), "external/glfw/include")
    defer: glfw_include_dir.release()
    var glfw_include_flag = string.String.from_str("-I")
    glfw_include_flag.append(glfw_include_dir.as_str())
    defer: glfw_include_flag.release()

    let sources = array[str, 7](
        "rcore.c",
        "rshapes.c",
        "rtextures.c",
        "rtext.c",
        "rmodels.c",
        "raudio.c",
        "rglfw.c",
    )

    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push("ar")
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())

    var si: ptr_uint = 0
    while si < 7:
        let source_name = sources[si]
        let source_file = strings.join_two(src_dir.as_str(), strings.join_two("/", source_name))
        let object_file = strings.join_two(
            build_dir.as_str(),
            strings.join_two("/", strings.join_two(source_name, ".o")),
        )

        var compile = vec.Vec[str].create()
        defer: compile.release()
        compile.push(if is_windows: c_compiler else: "cc")
        compile.push("-c")
        compile.push(source_file)
        compile.push(include_flag.as_str())
        compile.push(glfw_include_flag.as_str())
        # raylib's rglfw.c compiles its bundled GLFW into the archive, so no
        # system GLFW headers or shared library are needed.  Select the host
        # desktop backend: X11 on Linux, Win32 on Windows cross builds.
        if is_windows:
            compile.push("-D_GLFW_WIN32")
        else:
            compile.push("-D_GLFW_X11")
        compile.push("-DPLATFORM_DESKTOP_GLFW")
        compile.push("-DGRAPHICS_API_OPENGL_43")
        append_raylib_media_defines(ref_of(compile))
        compile.push("-o")
        compile.push(object_file)
        match run_build_tool(compile.as_span(), "vendored raylib compile"):
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass

        ar_cmd.push(object_file)
        si += 1

    match run_build_tool(ar_cmd.as_span(), "vendored raylib archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored raylib build did not produce libraylib.a"
        ))
    match fs.write_text(media_marker.as_str(), "1\n"):
        Result.failure as marker_failure:
            var marker_error = marker_failure.error
            var message = string.String.from_str("could not write raylib media marker: ")
            message.append(marker_error.message.as_str())
            marker_error.release()
            return Result[bool, string.String].failure(error = message)
        Result.success:
            pass

    return Result[bool, string.String].success(value = true)


## raylib's config.h disables several image, font, and audio decoders by
## default.  The `std.raylib` binding exposes LoadImage/LoadFont/LoadSound, so
## a documented format the vendored archive omits is a std defect.  Both the
## desktop and Android archives enable the full media set so they behave the
## same way.
function append_raylib_media_defines(compile: ref[vec.Vec[str]]) -> void:
    read(compile).push("-DSUPPORT_FILEFORMAT_TGA=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_JPG=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_PSD=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_HDR=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_KTX=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_ASTC=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_PKM=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_PVR=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_BDF=1")
    read(compile).push("-DSUPPORT_FILEFORMAT_FLAC=1")


function append_raylib_android_defines(compile: ref[vec.Vec[str]]) -> void:
    read(compile).push("-DPLATFORM_ANDROID")
    read(compile).push("-DGRAPHICS_API_OPENGL_ES2")
    append_raylib_media_defines(compile)


function prepare_vendored_raylib_android(
    roots: span[str],
    android_min_sdk: int,
    android_abi: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "raylib-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored raylib source not found: the raylib binding needs third_party/raylib-upstream to build libraylib"
        ))
    var ndk_key = (try android_pack.ndk_cache_key())
    defer: ndk_key.release()

    var build_dir = string.String.create()
    build_dir.append(root)
    build_dir.append("/tmp/vendored-raylib-android-")
    build_dir.append(android_abi)
    build_dir.push_byte('-')
    fmt.append_int(ref_of(build_dir), android_min_sdk)
    build_dir.push_byte('-')
    build_dir.append(ndk_key.as_str())
    defer: build_dir.release()
    var archive = path_ops.join(build_dir.as_str(), "libraylib.a")
    defer: archive.release()
    var glue_marker = path_ops.join(build_dir.as_str(), "android_native_app_glue.c.o")
    defer: glue_marker.release()
    var media_marker = path_ops.join(build_dir.as_str(), "media-codecs-v1")
    defer: media_marker.release()
    if (
        fs.is_file(archive.as_str())
        and fs.is_file(glue_marker.as_str())
        and fs.is_file(media_marker.as_str())
    ):
        return Result[bool, string.String].success(value = true)

    match fs.create_directories(build_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create Android vendored raylib build directory"
            ))
        Result.success:
            pass

    var compiler = (try android_pack.resolve_ndk_compiler(android_min_sdk, android_abi))
    defer: compiler.release()
    var ar = (try android_pack.resolve_ndk_ar())
    defer: ar.release()
    var glue_dir = (try android_pack.native_app_glue_dir())
    defer: glue_dir.release()

    var src_dir = path_ops.join(root, "third_party/raylib-upstream/src")
    defer: src_dir.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(src_dir.as_str())
    defer: include_flag.release()
    var glue_include_flag = string.String.from_str("-I")
    glue_include_flag.append(glue_dir.as_str())
    defer: glue_include_flag.release()

    let sources = array[str, 6](
        "rcore.c",
        "rshapes.c",
        "rtextures.c",
        "rtext.c",
        "rmodels.c",
        "raudio.c",
    )
    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    var object_owners = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(object_owners))
    ar_cmd.push(ar.as_str())
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())

    var si: ptr_uint = 0
    while si < 6:
        let source_name = sources[si]
        var source_file = path_ops.join(src_dir.as_str(), source_name)
        var object_file = path_ops.join(build_dir.as_str(), strings.join_two(source_name, ".o"))
        var compile = vec.Vec[str].create()
        compile.push(compiler.as_str())
        compile.push("-c")
        compile.push(source_file.as_str())
        compile.push("-fPIC")
        compile.push("-O2")
        compile.push(include_flag.as_str())
        compile.push(glue_include_flag.as_str())
        append_raylib_android_defines(ref_of(compile))
        compile.push("-o")
        compile.push(object_file.as_str())
        match run_build_tool(compile.as_span(), "vendored Android raylib compile"):
            Result.failure as failure:
                compile.release()
                source_file.release()
                object_file.release()
                return Result[bool, string.String].failure(error = failure.error)
            Result.success:
                pass
        compile.release()
        let object_view = object_file.as_str()
        object_owners.push(object_file)
        ar_cmd.push(object_view)
        source_file.release()
        si += 1

    var glue_source = path_ops.join(glue_dir.as_str(), "android_native_app_glue.c")
    defer: glue_source.release()
    var glue_object = path_ops.join(build_dir.as_str(), "android_native_app_glue.c.o")
    defer: glue_object.release()
    var glue_compile = vec.Vec[str].create()
    defer: glue_compile.release()
    glue_compile.push(compiler.as_str())
    glue_compile.push("-c")
    glue_compile.push(glue_source.as_str())
    glue_compile.push("-fPIC")
    glue_compile.push("-O2")
    glue_compile.push(glue_include_flag.as_str())
    glue_compile.push("-o")
    glue_compile.push(glue_object.as_str())
    match run_build_tool(glue_compile.as_span(), "vendored Android native_app_glue compile"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    ar_cmd.push(glue_object.as_str())

    match run_build_tool(ar_cmd.as_span(), "vendored Android raylib archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Android raylib build did not produce libraylib.a"
        ))
    match fs.write_text(media_marker.as_str(), "1\n"):
        Result.failure as marker_failure:
            var marker_error = marker_failure.error
            var message = string.String.from_str("could not write Android raylib media marker: ")
            message.append(marker_error.message.as_str())
            marker_error.release()
            return Result[bool, string.String].failure(error = message)
        Result.success:
            pass
    return Result[bool, string.String].success(value = true)


function prepare_vendored_glfw(
    roots: span[str],
    platform: resolver.Platform,
    c_compiler: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "glfw-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored GLFW source not found: the glfw binding needs third_party/glfw-upstream to build libglfw3"
        ))

    let is_windows = platform == resolver.Platform.windows
    var prefix = path_ops.join(
        root, if is_windows: "tmp/vendored-glfw-windows-prefix" else: "tmp/vendored-glfw-prefix"
    )
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libglfw3.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    var source_dir = path_ops.join(root, "third_party/glfw-upstream")
    defer: source_dir.release()
    var build_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-glfw-windows" else: "tmp/vendored-glfw"
    )
    defer: build_dir.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()
    var compiler_define = string.String.from_str("-DCMAKE_C_COMPILER=")
    compiler_define.append(c_compiler)
    defer: compiler_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DBUILD_SHARED_LIBS=OFF")
    configure.push("-DGLFW_BUILD_EXAMPLES=OFF")
    configure.push("-DGLFW_BUILD_TESTS=OFF")
    configure.push("-DGLFW_BUILD_DOCS=OFF")
    if is_windows:
        configure.push("-DCMAKE_SYSTEM_NAME=Windows")
        configure.push(compiler_define.as_str())
    match run_build_tool(configure.as_span(), "vendored GLFW cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored GLFW build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored GLFW build did not produce lib/libglfw3.a"
        ))

    return Result[bool, string.String].success(value = true)


function prepare_vendored_tracy(
    roots: span[str],
    platform: resolver.Platform,
    c_compiler: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "tracy-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Tracy source not found: the tracy binding needs third_party/tracy-upstream to build libtracyclient"
        ))

    let is_windows = platform == resolver.Platform.windows
    var lib_dir = path_ops.join(
        root, if is_windows: "tmp/tracy-lib-windows" else: "tmp/tracy-lib"
    )
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), "libtracyclient.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create tmp/tracy-lib for the vendored Tracy client"
            ))
        Result.success:
            pass

    var public_dir = path_ops.join(root, "third_party/tracy-upstream/public")
    defer: public_dir.release()
    var source_file = path_ops.join(public_dir.as_str(), "TracyClient.cpp")
    defer: source_file.release()
    var object_file = path_ops.join(lib_dir.as_str(), "TracyClient.o")
    defer: object_file.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(public_dir.as_str())
    defer: include_flag.release()
    var cxx_compiler = windows_cxx_compiler(c_compiler)
    defer: cxx_compiler.release()

    var compile = vec.Vec[str].create()
    defer: compile.release()
    compile.push(if is_windows: cxx_compiler.as_str() else: "c++")
    compile.push("-c")
    compile.push(source_file.as_str())
    compile.push(include_flag.as_str())
    compile.push("-DTRACY_ENABLE")
    if is_windows:
        compile.push("-O2")
    compile.push("-o")
    compile.push(object_file.as_str())
    match run_build_tool(compile.as_span(), "vendored Tracy client compile"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push("ar")
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())
    ar_cmd.push(object_file.as_str())
    match run_build_tool(ar_cmd.as_span(), "vendored Tracy client archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Tracy build did not produce libtracyclient.a"
        ))

    return Result[bool, string.String].success(value = true)


## The directory holding one target's `libmt_clay.a` and its key stamp
## (`libmt_clay.key`), under the root that owns `third_party/clay-upstream`.
function clay_lib_dir(
    root: str,
    platform: resolver.Platform,
    android_abi: str,
    android_min_sdk: int,
    android_ndk_key: str,
) -> string.String:
    if platform == resolver.Platform.android:
        return android_vendored_flat_dir(root, "clay", android_abi, android_min_sdk, android_ndk_key)
    if platform == resolver.Platform.windows:
        return path_ops.join(root, "tmp/vendored-clay-windows")
    return path_ops.join(root, "tmp/vendored-clay")


## The `std/c` directory of the first root that ships the Clay adapter, which
## is the one the generated units include `mt_clay.h` from (`std_c_include_flag`).
function clay_adapter_dir(roots: span[str]) -> Option[string.String]:
    var i: ptr_uint = 0
    while i < roots.len:
        var root: str
        unsafe:
            root = read(roots.data + i)
        var source = path_ops.join(root, "std/c/mt_clay.c")
        let found = fs.is_file(source.as_str())
        source.release()
        if found:
            return Option[string.String].some(value = path_ops.join(root, "std/c"))
        i += 1
    return Option[string.String].none


## `<label>=<digest>` for one archive input, or `<label>=unreadable`.
function append_file_digest(target: ref[string.String], label: str, path: str) -> void:
    target.append(label)
    target.push_byte('=')
    match fs.read_text(path):
        Result.success as payload:
            var text = payload.value
            defer: text.release()
            var digest = interface_mod.hash_text(text.as_str())
            target.append(digest.as_str())
            digest.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
            target.append("unreadable")
    target.push_byte('\n')


## The target-independent inputs of `libmt_clay.a`: the pinned Clay revision
## and the bytes of `clay.h`, `mt_clay.h` and `mt_clay.c`.  Shared by the
## archive's key stamp and the binary cache key (`program_header_fingerprint`).
## An unreadable file is recorded as `unreadable`, which matches no stored
## stamp, so the rebuild that follows reports the real compile error.  Empty
## when the checkout or the adapter is missing; the caller reports that.
function clay_archive_material(roots: span[str]) -> string.String:
    var result = string.String.create()
    let root = vendored_source_root(roots, "clay-upstream") else:
        return result
    var adapter = clay_adapter_dir(roots) else:
        return result
    defer: adapter.release()

    result.append("pin:")
    var data_root = upstream_sources.data_root_dir(upstream_sources.compiler_root())
    defer: data_root.release()
    var overrides = upstream_sources.load_overrides(data_root.as_str())
    defer: upstream_sources.release_overrides(ref_of(overrides))
    var index: ptr_uint = 0
    while index < upstream_sources.source_count():
        let src = upstream_sources.source_at(index)
        if src.name.equal("clay"):
            result.append(upstream_sources.revision_for(src, ref_of(overrides)))
            break
        index += 1
    result.push_byte('\n')

    var checkout = path_ops.join(root, "third_party/clay-upstream")
    defer: checkout.release()
    var header = path_ops.join(checkout.as_str(), "clay.h")
    defer: header.release()
    append_file_digest(ref_of(result), "clay.h", header.as_str())
    var adapter_header = path_ops.join(adapter.as_str(), "mt_clay.h")
    defer: adapter_header.release()
    append_file_digest(ref_of(result), "mt_clay.h", adapter_header.as_str())
    var adapter_source = path_ops.join(adapter.as_str(), "mt_clay.c")
    defer: adapter_source.release()
    append_file_digest(ref_of(result), "mt_clay.c", adapter_source.as_str())
    return result


## The adapter is compiled with the generated units' language flags
## (`split_object_command`), so both sides share one C standard and signed
## overflow model; `-fPIC` lets the archive link into executables and shared
## objects alike.  One list feeds both the compile command and the archive key.
function push_clay_compile_flags(command: ref[vec.Vec[str]]) -> void:
    command.push("-std=c11")
    command.push("-fwrapv")
    command.push("-D_GNU_SOURCE")
    command.push("-O2")
    command.push("-fPIC")


## The complete identity of one `libmt_clay.a`: `clay_archive_material` plus
## the target, the C compiler and the compile flags.  Stored beside the
## archive; a differing stamp rebuilds it.
function clay_archive_key(
    material: str,
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    android_ndk_key: str,
    c_compiler: str,
) -> string.String:
    var key = string.String.create()
    key.append("mtc-clay-archive-v1\n")
    key.append(material)
    key.append("platform:")
    key.append(resolver.platform_suffix(platform))
    key.push_byte('\n')
    if platform == resolver.Platform.android:
        key.append("android:")
        key.append(android_abi)
        key.push_byte('-')
        fmt.append_int(ref_of(key), android_min_sdk)
        key.push_byte('-')
        key.append(android_ndk_key)
        key.push_byte('\n')
    var compile_flags = vec.Vec[str].create()
    defer: compile_flags.release()
    push_clay_compile_flags(ref_of(compile_flags))
    var i: ptr_uint = 0
    while i < compile_flags.len():
        key.append("flag:")
        key.append(unsafe: read(compile_flags.data + i))
        key.push_byte('\n')
        i += 1
    var ccid = build_cache.cc_identity(c_compiler)
    key.append("cc:")
    key.append(ccid.as_str())
    ccid.release()
    return key


## True when the stamp file holds exactly `key`.
function clay_stamp_matches(stamp_path: str, key: str) -> bool:
    match fs.read_text(stamp_path):
        Result.failure:
            return false
        Result.success as payload:
            var text = payload.value
            defer: text.release()
            return text.as_str().equal(key)


## Build the vendored Clay archive: the pinned `clay.h` plus the project-owned
## adapter `std/c/mt_clay.c` — the single unit that defines
## `CLAY_IMPLEMENTATION` — compiled once per target into libmt_clay.a.  Unlike
## the other vendored recipes, which reuse a pinned tree's archive by
## existence, this one is keyed on its inputs (`clay_archive_key`), because the
## adapter is project code that changes.
function prepare_vendored_clay(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "clay-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Clay source not found: std.clay needs third_party/clay-upstream to build libmt_clay"
        ))
    var adapter = clay_adapter_dir(roots) else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Clay adapter not found: std.clay needs std/c/mt_clay.c and std/c/mt_clay.h"
        ))
    defer: adapter.release()
    var ndk_key = string.String.create()
    defer: ndk_key.release()
    var ar = string.String.from_str("ar")
    defer: ar.release()
    if platform == resolver.Platform.android:
        match android_pack.ndk_cache_key():
            Result.success as key_payload:
                ndk_key.release()
                ndk_key = key_payload.value
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)
        match android_pack.resolve_ndk_ar():
            Result.success as resolved_ar:
                ar.release()
                ar = resolved_ar.value
            Result.failure as failure:
                return Result[bool, string.String].failure(error = failure.error)

    var material = clay_archive_material(roots)
    defer: material.release()
    if material.len == 0:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Clay archive inputs not found: could not read third_party/clay-upstream/clay.h or std/c/mt_clay.*"
        ))
    var key = clay_archive_key(
        material.as_str(), platform, android_min_sdk, android_abi, ndk_key.as_str(), c_compiler,
    )
    defer: key.release()
    var lib_dir = clay_lib_dir(root, platform, android_abi, android_min_sdk, ndk_key.as_str())
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), "libmt_clay.a")
    defer: archive.release()
    var stamp = path_ops.join(lib_dir.as_str(), "libmt_clay.key")
    defer: stamp.release()
    if fs.is_file(archive.as_str()) and clay_stamp_matches(stamp.as_str(), key.as_str()):
        return Result[bool, string.String].success(value = true)

    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create the vendored Clay build directory"
            ))
        Result.success:
            pass

    var checkout = path_ops.join(root, "third_party/clay-upstream")
    defer: checkout.release()
    var clay_include = string.String.from_str("-I")
    clay_include.append(checkout.as_str())
    defer: clay_include.release()
    var adapter_include = string.String.from_str("-I")
    adapter_include.append(adapter.as_str())
    defer: adapter_include.release()
    var source_file = path_ops.join(adapter.as_str(), "mt_clay.c")
    defer: source_file.release()
    var object_file = path_ops.join(lib_dir.as_str(), "mt_clay.o")
    defer: object_file.release()

    var compile = vec.Vec[str].create()
    defer: compile.release()
    compile.push(c_compiler)
    compile.push("-c")
    compile.push(source_file.as_str())
    push_clay_compile_flags(ref_of(compile))
    compile.push(clay_include.as_str())
    compile.push(adapter_include.as_str())
    compile.push("-o")
    compile.push(object_file.as_str())
    match run_build_tool(compile.as_span(), "vendored Clay adapter compile"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push(ar.as_str())
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())
    ar_cmd.push(object_file.as_str())
    match run_build_tool(ar_cmd.as_span(), "vendored Clay adapter archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Clay build did not produce libmt_clay.a"
        ))
    match fs.write_text(stamp.as_str(), key.as_str()):
        Result.failure as stamp_failure:
            var stamp_error = stamp_failure.error
            stamp_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not write the vendored Clay archive key"
            ))
        Result.success:
            pass
    return Result[bool, string.String].success(value = true)


function android_vendored_flat_dir(
    root: str,
    name: str,
    android_abi: str,
    android_min_sdk: int,
    android_ndk_key: str,
) -> string.String:
    var dir = string.String.from_str(root)
    dir.append("/tmp/vendored-")
    dir.append(name)
    dir.append("-android-")
    dir.append(android_abi)
    dir.push_byte('-')
    fmt.append_int(ref_of(dir), android_min_sdk)
    dir.push_byte('-')
    dir.append(android_ndk_key)
    return dir


function android_vendored_cmake_prefix(
    root: str,
    name: str,
    android_abi: str,
    android_min_sdk: int,
    android_ndk_key: str,
) -> string.String:
    var prefix = android_vendored_flat_dir(root, name, android_abi, android_min_sdk, android_ndk_key)
    prefix.append("-prefix")
    return prefix


## Build a vendored CMake static library for Android with the NDK toolchain.
## The prefix and build directories include ABI, min_sdk, and NDK identity so
## incompatible target configurations never reuse each other's archives.
function prepare_vendored_cmake_android(
    roots: span[str],
    source_tree_name: str,
    vendor_name: str,
    label: str,
    archive_rel: str,
    source_subdir: str,
    extra_args: span[str],
    android_min_sdk: int,
    android_abi: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, source_tree_name) else:
        var missing = string.String.from_str("vendored ")
        missing.append(label)
        missing.append(" source not found")
        return Result[bool, string.String].failure(error = missing)
    var ndk_key = (try android_pack.ndk_cache_key())
    defer: ndk_key.release()
    var prefix = android_vendored_cmake_prefix(root, vendor_name, android_abi, android_min_sdk, ndk_key.as_str())
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), archive_rel)
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)
    var build_dir = android_vendored_flat_dir(root, vendor_name, android_abi, android_min_sdk, ndk_key.as_str())
    defer: build_dir.release()
    var source_dir = path_ops.join(root, source_subdir)
    defer: source_dir.release()
    var toolchain_file = (try android_pack.ndk_cmake_toolchain_file())
    defer: toolchain_file.release()
    var abi_define = string.String.from_str("-DANDROID_ABI=")
    abi_define.append(android_abi)
    defer: abi_define.release()
    var platform_define = string.String.from_str("-DANDROID_PLATFORM=android-")
    fmt.append_int(ref_of(platform_define), android_min_sdk)
    defer: platform_define.release()
    var toolchain_define = string.String.from_str("-DCMAKE_TOOLCHAIN_FILE=")
    toolchain_define.append(toolchain_file.as_str())
    defer: toolchain_define.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(toolchain_define.as_str())
    configure.push(abi_define.as_str())
    configure.push(platform_define.as_str())
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DBUILD_SHARED_LIBS=OFF")
    var arg_index: ptr_uint = 0
    while arg_index < extra_args.len:
        configure.push(unsafe: read(extra_args.data + arg_index))
        arg_index += 1
    var configure_label = string.String.from_str("vendored Android ")
    configure_label.append(label)
    configure_label.append(" cmake configure")
    match run_build_tool(configure.as_span(), configure_label.as_str()):
        Result.failure as failure:
            configure_label.release()
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            configure_label.release()

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    var build_label = string.String.from_str("vendored Android ")
    build_label.append(label)
    build_label.append(" build")
    match run_build_tool(build_cmd.as_span(), build_label.as_str()):
        Result.failure as failure:
            build_label.release()
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            build_label.release()
    if not fs.is_file(archive.as_str()):
        var message = string.String.from_str("vendored Android ")
        message.append(label)
        message.append(" build did not produce ")
        message.append(archive_rel)
        return Result[bool, string.String].failure(error = message)
    return Result[bool, string.String].success(value = true)


## Build a vendored single-source C library for Android with the NDK compiler.
function prepare_vendored_single_source_android(
    roots: span[str],
    source_tree_name: str,
    vendor_name: str,
    label: str,
    archive_name: str,
    source_subdir: str,
    source_file_name: str,
    include_subdir: str,
    extra_args: span[str],
    android_min_sdk: int,
    android_abi: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, source_tree_name) else:
        var missing = string.String.from_str("vendored ")
        missing.append(label)
        missing.append(" source not found")
        return Result[bool, string.String].failure(error = missing)
    var ndk_key = (try android_pack.ndk_cache_key())
    defer: ndk_key.release()
    var lib_dir = android_vendored_flat_dir(root, vendor_name, android_abi, android_min_sdk, ndk_key.as_str())
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), archive_name)
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)
    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            var message = string.String.from_str("could not create Android vendored ")
            message.append(label)
            message.append(" build directory: ")
            message.append(dir_error.message.as_str())
            dir_error.release()
            return Result[bool, string.String].failure(error = message)
        Result.success:
            pass
    var compiler = (try android_pack.resolve_ndk_compiler(android_min_sdk, android_abi))
    defer: compiler.release()
    var ar = (try android_pack.resolve_ndk_ar())
    defer: ar.release()
    var source_dir = path_ops.join(root, source_subdir)
    defer: source_dir.release()
    var source_file = path_ops.join(source_dir.as_str(), source_file_name)
    defer: source_file.release()
    var include_dir = path_ops.join(root, include_subdir)
    defer: include_dir.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(include_dir.as_str())
    defer: include_flag.release()
    var object_file = path_ops.join(lib_dir.as_str(), source_file_name)
    defer: object_file.release()
    object_file.append(".o")

    var compile = vec.Vec[str].create()
    defer: compile.release()
    compile.push(compiler.as_str())
    compile.push("-c")
    compile.push(source_file.as_str())
    compile.push("-fPIC")
    compile.push("-O2")
    compile.push("-std=gnu99")
    compile.push(include_flag.as_str())
    var arg_index: ptr_uint = 0
    while arg_index < extra_args.len:
        compile.push(unsafe: read(extra_args.data + arg_index))
        arg_index += 1
    compile.push("-o")
    compile.push(object_file.as_str())
    var compile_label = string.String.from_str("vendored Android ")
    compile_label.append(label)
    compile_label.append(" compile")
    match run_build_tool(compile.as_span(), compile_label.as_str()):
        Result.failure as failure:
            compile_label.release()
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            compile_label.release()

    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push(ar.as_str())
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())
    ar_cmd.push(object_file.as_str())
    var archive_label = string.String.from_str("vendored Android ")
    archive_label.append(label)
    archive_label.append(" archive")
    match run_build_tool(ar_cmd.as_span(), archive_label.as_str()):
        Result.failure as failure:
            archive_label.release()
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            archive_label.release()
    if not fs.is_file(archive.as_str()):
        var message = string.String.from_str("vendored Android ")
        message.append(label)
        message.append(" build did not produce ")
        message.append(archive_name)
        return Result[bool, string.String].failure(error = message)
    return Result[bool, string.String].success(value = true)


## Build the vendored cJSON static library from third_party/cjson-upstream when
## the program imports `std.cjson`.  cJSON is a single-source C library; we
## compile cJSON.c and archive it as libcjson.a.
function prepare_vendored_cjson(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    if platform == resolver.Platform.android:
        return prepare_vendored_single_source_android(
            roots, "cjson-upstream", "cjson", "cJSON", "libcjson.a",
            "third_party/cjson-upstream", "cJSON.c", "third_party/cjson-upstream",
            span[str](), android_min_sdk, android_abi,
        )
    let root = vendored_source_root(roots, "cjson-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored cJSON source not found: std.json needs third_party/cjson-upstream to build libcjson"
        ))
    let is_windows = platform == resolver.Platform.windows
    var lib_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-cjson-windows" else: "tmp/vendored-cjson"
    )
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), "libcjson.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create tmp/vendored-cjson for the vendored cJSON build"
            ))
        Result.success:
            pass

    var src_dir = path_ops.join(root, "third_party/cjson-upstream")
    defer: src_dir.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(src_dir.as_str())
    defer: include_flag.release()

    var source_file = path_ops.join(src_dir.as_str(), "cJSON.c")
    defer: source_file.release()
    var object_file = path_ops.join(lib_dir.as_str(), "cJSON.o")
    defer: object_file.release()

    var compile = vec.Vec[str].create()
    defer: compile.release()
    compile.push(if is_windows: c_compiler else: "cc")
    compile.push("-c")
    compile.push(source_file.as_str())
    compile.push(include_flag.as_str())
    compile.push("-o")
    compile.push(object_file.as_str())
    match run_build_tool(compile.as_span(), "vendored cJSON compile"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push("ar")
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())
    ar_cmd.push(object_file.as_str())
    match run_build_tool(ar_cmd.as_span(), "vendored cJSON archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored cJSON build did not produce libcjson.a"
        ))

    return Result[bool, string.String].success(value = true)


## Build the vendored Box2D static library from third_party/box2d-upstream via
## CMake + Ninja.  Produces tmp/vendored-box2d-prefix/lib/libbox2d.a.
function prepare_vendored_box2d(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    if platform == resolver.Platform.android:
        let box2d_android_args = array[str, 6](
            "-DBOX2D_SAMPLES=OFF",
            "-DBOX2D_BENCHMARKS=OFF",
            "-DBOX2D_DOCS=OFF",
            "-DBOX2D_PROFILE=OFF",
            "-DBOX2D_VALIDATE=OFF",
            "-DBOX2D_UNIT_TESTS=OFF",
        )
        return prepare_vendored_cmake_android(
            roots, "box2d-upstream", "box2d", "Box2D", "lib/libbox2d.a",
            "third_party/box2d-upstream", box2d_android_args.as_span(),
            android_min_sdk, android_abi,
        )
    let root = vendored_source_root(roots, "box2d-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Box2D source not found: the box2d binding needs third_party/box2d-upstream to build libbox2d"
        ))

    let is_windows = platform == resolver.Platform.windows
    var prefix = path_ops.join(
        root, if is_windows: "tmp/vendored-box2d-windows-prefix" else: "tmp/vendored-box2d-prefix"
    )
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libbox2d.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    var source_dir = path_ops.join(root, "third_party/box2d-upstream")
    defer: source_dir.release()
    var build_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-box2d-windows" else: "tmp/vendored-box2d"
    )
    defer: build_dir.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()
    var compiler_define = string.String.from_str("-DCMAKE_C_COMPILER=")
    compiler_define.append(c_compiler)
    defer: compiler_define.release()
    var cxx_compiler = windows_cxx_compiler(c_compiler)
    defer: cxx_compiler.release()
    var cxx_define = string.String.from_str("-DCMAKE_CXX_COMPILER=")
    cxx_define.append(cxx_compiler.as_str())
    defer: cxx_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DBUILD_SHARED_LIBS=OFF")
    configure.push("-DBOX2D_SAMPLES=OFF")
    configure.push("-DBOX2D_BENCHMARKS=OFF")
    configure.push("-DBOX2D_DOCS=OFF")
    configure.push("-DBOX2D_PROFILE=OFF")
    configure.push("-DBOX2D_VALIDATE=OFF")
    configure.push("-DBOX2D_UNIT_TESTS=OFF")
    if is_windows:
        configure.push("-DCMAKE_SYSTEM_NAME=Windows")
        configure.push(compiler_define.as_str())
        configure.push(cxx_define.as_str())
    match run_build_tool(configure.as_span(), "vendored Box2D cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored Box2D build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Box2D build did not produce lib/libbox2d.a"
        ))

    return Result[bool, string.String].success(value = true)


## Build the vendored stable-diffusion.cpp engine from
## third_party/stable-diffusion.cpp-upstream via CMake + Ninja.  Produces
## tmp/vendored-sdcpp-<backend>-prefix/lib/libstable-diffusion.so and the
## installed header.  CUDA is selected when `nvcc` and a visible GPU are present;
## CPU is the fallback and the CI path.  Vulkan is deliberately not wired yet.
function prepare_vendored_stable_diffusion(roots: span[str]) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "stable-diffusion.cpp-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored stable-diffusion.cpp source not found: the binding needs third_party/stable-diffusion.cpp-upstream"
        ))
    let backend = stable_diffusion_backend()
    let is_cuda = backend.equal("cuda")
    if is_cuda and not compiler_available("nvcc"):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "MTC_SD_BACKEND=cuda requires nvcc on PATH; use MTC_SD_BACKEND=cpu or install the CUDA toolkit"
        ))
    var arch = detect_cuda_arch()
    defer: arch.release()
    if is_cuda and arch.len == 0:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "MTC_SD_BACKEND=cuda found no GPU compute capability; set MTC_SD_CUDA_ARCH (e.g. 75)"
        ))

    var prefix = stable_diffusion_prefix(roots) else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "could not resolve the vendored stable-diffusion.cpp install prefix"
        ))
    defer: prefix.release()
    var build_dir = stable_diffusion_build_dir(roots) else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "could not resolve the vendored stable-diffusion.cpp build directory"
        ))
    defer: build_dir.release()

    var archive = path_ops.join(prefix.as_str(), "lib/libstable-diffusion.so")
    defer: archive.release()
    var header = path_ops.join(prefix.as_str(), "include/stable-diffusion.h")
    defer: header.release()
    if fs.is_file(archive.as_str()) and fs.is_file(header.as_str()):
        return Result[bool, string.String].success(value = true)

    var source_dir = path_ops.join(root, "third_party/stable-diffusion.cpp-upstream")
    defer: source_dir.release()
    var ggml_dir = path_ops.join(source_dir.as_str(), "ggml")
    defer: ggml_dir.release()
    if not fs.is_directory(ggml_dir.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored stable-diffusion.cpp is missing its ggml submodule; run `mtc toolchain bootstrap`"
        ))

    var note = string.String.from_str("preparing stable-diffusion.cpp (")
    note.append(backend)
    note.append("); the first build can take several minutes")
    log.info(note.as_str())
    note.release()

    var cuda_define = "-DSD_CUDA=OFF"
    if is_cuda:
        cuda_define = "-DSD_CUDA=ON"
    let prefix_define = strings.join_two("-DCMAKE_INSTALL_PREFIX=", prefix.as_str())
    let ggml_define = strings.join_two(
        "-DSD_GGML_SOURCE_DIR=",
        strings.join_two(source_dir.as_str(), "/ggml"),
    )

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define)
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DSD_BUILD_SHARED_LIBS=ON")
    configure.push("-DSD_BUILD_EXAMPLES=OFF")
    configure.push("-DSD_WEBP=OFF")
    configure.push("-DSD_WEBM=OFF")
    configure.push("-DSD_OPENSSL=OFF")
    configure.push("-DSD_BUILD_PCH=OFF")
    configure.push(ggml_define)
    configure.push(cuda_define)
    if is_cuda:
        configure.push("-DSD_CUDA_CUTLASS_PATH=")
        configure.push("-DGGML_CUDA_NCCL=OFF")
        configure.push(strings.join_two("-DCMAKE_CUDA_ARCHITECTURES=", arch.as_str()))

    match run_build_tool(configure.as_span(), "vendored stable-diffusion.cpp cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    build_cmd.push("--parallel")
    match run_build_tool(build_cmd.as_span(), "vendored stable-diffusion.cpp build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored stable-diffusion.cpp build did not produce lib/libstable-diffusion.so"
        ))
    if not fs.is_file(header.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored stable-diffusion.cpp install did not produce include/stable-diffusion.h"
        ))
    return Result[bool, string.String].success(value = true)


## Build the vendored Box3D static library from third_party/box3d-upstream via
## CMake + Ninja.  Produces tmp/vendored-box3d-prefix/lib/libbox3d.a.
function prepare_vendored_box3d(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    if platform == resolver.Platform.android:
        let box3d_android_args = array[str, 6](
            "-DBOX3D_SAMPLES=OFF",
            "-DBOX3D_BENCHMARKS=OFF",
            "-DBOX3D_DOCS=OFF",
            "-DBOX3D_PROFILE=OFF",
            "-DBOX3D_VALIDATE=OFF",
            "-DBOX3D_UNIT_TESTS=OFF",
        )
        return prepare_vendored_cmake_android(
            roots, "box3d-upstream", "box3d", "Box3D", "lib/libbox3d.a",
            "third_party/box3d-upstream", box3d_android_args.as_span(),
            android_min_sdk, android_abi,
        )
    let root = vendored_source_root(roots, "box3d-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Box3D source not found: the box3d binding needs third_party/box3d-upstream to build libbox3d"
        ))

    let is_windows = platform == resolver.Platform.windows
    var prefix = path_ops.join(
        root, if is_windows: "tmp/vendored-box3d-windows-prefix" else: "tmp/vendored-box3d-prefix"
    )
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libbox3d.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    var source_dir = path_ops.join(root, "third_party/box3d-upstream")
    defer: source_dir.release()
    var build_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-box3d-windows" else: "tmp/vendored-box3d"
    )
    defer: build_dir.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()
    var compiler_define = string.String.from_str("-DCMAKE_C_COMPILER=")
    compiler_define.append(c_compiler)
    defer: compiler_define.release()
    var cxx_compiler = windows_cxx_compiler(c_compiler)
    defer: cxx_compiler.release()
    var cxx_define = string.String.from_str("-DCMAKE_CXX_COMPILER=")
    cxx_define.append(cxx_compiler.as_str())
    defer: cxx_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DBUILD_SHARED_LIBS=OFF")
    configure.push("-DBOX3D_SAMPLES=OFF")
    configure.push("-DBOX3D_BENCHMARKS=OFF")
    configure.push("-DBOX3D_DOCS=OFF")
    configure.push("-DBOX3D_PROFILE=OFF")
    configure.push("-DBOX3D_VALIDATE=OFF")
    configure.push("-DBOX3D_UNIT_TESTS=OFF")
    if is_windows:
        configure.push("-DCMAKE_SYSTEM_NAME=Windows")
        configure.push(compiler_define.as_str())
        configure.push(cxx_define.as_str())
    match run_build_tool(configure.as_span(), "vendored Box3D cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored Box3D build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Box3D build did not produce lib/libbox3d.a"
        ))

    return Result[bool, string.String].success(value = true)


## Build the vendored SDL3 static library from third_party/sdl3-upstream via
## CMake + Ninja.  Produces tmp/vendored-sdl3-prefix/lib/libSDL3.a.
function prepare_vendored_sdl3(
    roots: span[str],
    platform: resolver.Platform,
    c_compiler: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "sdl3-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored SDL3 source not found: the sdl3 binding needs third_party/sdl3-upstream to build libSDL3"
        ))

    let is_windows = platform == resolver.Platform.windows
    var prefix = path_ops.join(
        root, if is_windows: "tmp/vendored-sdl3-windows-prefix" else: "tmp/vendored-sdl3-prefix"
    )
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libSDL3.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    var source_dir = path_ops.join(root, "third_party/sdl3-upstream")
    defer: source_dir.release()
    var build_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-sdl3-windows" else: "tmp/vendored-sdl3"
    )
    defer: build_dir.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()
    var compiler_define = string.String.from_str("-DCMAKE_C_COMPILER=")
    compiler_define.append(c_compiler)
    defer: compiler_define.release()
    var cxx_compiler = windows_cxx_compiler(c_compiler)
    defer: cxx_compiler.release()
    var cxx_define = string.String.from_str("-DCMAKE_CXX_COMPILER=")
    cxx_define.append(cxx_compiler.as_str())
    defer: cxx_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DSDL_SHARED=OFF")
    configure.push("-DSDL_STATIC=ON")
    configure.push("-DSDL_TEST_LIBRARY=OFF")
    configure.push("-DSDL_TESTS=OFF")
    configure.push("-DSDL_EXAMPLES=OFF")
    if is_windows:
        configure.push("-DCMAKE_SYSTEM_NAME=Windows")
        configure.push(compiler_define.as_str())
        configure.push(cxx_define.as_str())
    match run_build_tool(configure.as_span(), "vendored SDL3 cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored SDL3 build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored SDL3 build did not produce lib/libSDL3.a"
        ))

    return Result[bool, string.String].success(value = true)


## Build the vendored Flecs static library from third_party/flecs-upstream.
## Flecs ships a single-source amalgamation in distr/flecs.c.  Produces
## tmp/vendored-flecs/libflecs.a.
function prepare_vendored_flecs(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    if platform == resolver.Platform.android:
        return prepare_vendored_single_source_android(
            roots, "flecs-upstream", "flecs", "Flecs", "libflecs.a",
            "third_party/flecs-upstream/distr", "flecs.c",
            "third_party/flecs-upstream/distr", span[str](), android_min_sdk, android_abi,
        )
    let root = vendored_source_root(roots, "flecs-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Flecs source not found: the flecs binding needs third_party/flecs-upstream to build libflecs"
        ))

    let is_windows = platform == resolver.Platform.windows
    var lib_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-flecs-windows" else: "tmp/vendored-flecs"
    )
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), "libflecs.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create tmp/vendored-flecs for the vendored Flecs build"
            ))
        Result.success:
            pass

    var src_dir = path_ops.join(root, "third_party/flecs-upstream/distr")
    defer: src_dir.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(src_dir.as_str())
    defer: include_flag.release()

    var source_file = path_ops.join(src_dir.as_str(), "flecs.c")
    defer: source_file.release()
    var object_file = path_ops.join(lib_dir.as_str(), "flecs.o")
    defer: object_file.release()

    var compile = vec.Vec[str].create()
    defer: compile.release()
    compile.push(if is_windows: c_compiler else: "cc")
    compile.push("-c")
    compile.push(source_file.as_str())
    compile.push(include_flag.as_str())
    compile.push("-std=gnu99")
    if is_windows:
        compile.push("-O2")
    compile.push("-o")
    compile.push(object_file.as_str())
    match run_build_tool(compile.as_span(), "vendored Flecs compile"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push("ar")
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())
    ar_cmd.push(object_file.as_str())
    match run_build_tool(ar_cmd.as_span(), "vendored Flecs archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Flecs build did not produce libflecs.a"
        ))

    return Result[bool, string.String].success(value = true)


## Build the vendored PCRE2 static library from third_party/pcre2-upstream via
## CMake + Ninja.  Produces tmp/vendored-pcre2-prefix/lib/libpcre2-8.a.
function prepare_vendored_pcre2(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    if platform == resolver.Platform.android:
        let pcre2_android_args = array[str, 6](
            "-DPCRE2_BUILD_PCRE2_8=ON",
            "-DPCRE2_BUILD_PCRE2_16=OFF",
            "-DPCRE2_BUILD_PCRE2_32=OFF",
            "-DPCRE2_BUILD_PCRE2GREP=OFF",
            "-DPCRE2_BUILD_PCRE2TEST=OFF",
            "-DPCRE2_BUILD_TESTS=OFF",
        )
        return prepare_vendored_cmake_android(
            roots, "pcre2-upstream", "pcre2", "PCRE2", "lib/libpcre2-8.a",
            "third_party/pcre2-upstream", pcre2_android_args.as_span(),
            android_min_sdk, android_abi,
        )
    let root = vendored_source_root(roots, "pcre2-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored PCRE2 source not found: the pcre2 binding needs third_party/pcre2-upstream to build libpcre2-8"
        ))

    let is_windows = platform == resolver.Platform.windows
    var prefix = path_ops.join(
        root, if is_windows: "tmp/vendored-pcre2-windows-prefix" else: "tmp/vendored-pcre2-prefix"
    )
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libpcre2-8.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    var source_dir = path_ops.join(root, "third_party/pcre2-upstream")
    defer: source_dir.release()
    var build_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-pcre2-windows" else: "tmp/vendored-pcre2"
    )
    defer: build_dir.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()
    var compiler_define = string.String.from_str("-DCMAKE_C_COMPILER=")
    compiler_define.append(c_compiler)
    defer: compiler_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DBUILD_SHARED_LIBS=OFF")
    configure.push("-DPCRE2_BUILD_PCRE2_8=ON")
    configure.push("-DPCRE2_BUILD_PCRE2_16=OFF")
    configure.push("-DPCRE2_BUILD_PCRE2_32=OFF")
    configure.push("-DPCRE2_BUILD_PCRE2GREP=OFF")
    configure.push("-DPCRE2_BUILD_PCRE2TEST=OFF")
    configure.push("-DPCRE2_BUILD_TESTS=OFF")
    if is_windows:
        configure.push("-DCMAKE_SYSTEM_NAME=Windows")
        configure.push(compiler_define.as_str())
    match run_build_tool(configure.as_span(), "vendored PCRE2 cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored PCRE2 build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored PCRE2 build did not produce lib/libpcre2-8.a"
        ))

    return Result[bool, string.String].success(value = true)


## Stage the vendored Steamworks SDK shared library for linking.  Copies
## libsteam_api.so from third_party/steamworks-sdk-upstream into
## tmp/vendored-steamworks/.
function prepare_vendored_steamworks(roots: span[str]) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "steamworks-sdk-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Steamworks SDK not found: the steamworks binding needs third_party/steamworks-sdk-upstream"
        ))

    var lib_dir = path_ops.join(root, "tmp/vendored-steamworks")
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), "libsteam_api.so")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)

    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create tmp/vendored-steamworks for the vendored Steamworks SDK"
            ))
        Result.success:
            pass

    var sdk_dir = path_ops.join(root, "third_party/steamworks-sdk-upstream/redistributable_bin/linux64")
    defer: sdk_dir.release()
    var source_file = path_ops.join(sdk_dir.as_str(), "libsteam_api.so")
    defer: source_file.release()

    if not fs.is_file(source_file.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "Steamworks SDK libsteam_api.so not found in third_party/steamworks-sdk-upstream/redistributable_bin/linux64"
        ))

    var copy_cmd = vec.Vec[str].create()
    defer: copy_cmd.release()
    copy_cmd.push("cp")
    copy_cmd.push(source_file.as_str())
    copy_cmd.push(archive.as_str())
    match run_build_tool(copy_cmd.as_span(), "vendored Steamworks SDK copy"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Steamworks staging did not produce libsteam_api.so"
        ))

    return Result[bool, string.String].success(value = true)


## A shared libuv left in the prefix by an older build shadows the static
## archive on the `-L` search path and silently restores the runtime dependency
## on a system `libuv.so`.  The vendored contract is a static archive, so remove
## any such leftovers.
function remove_stale_shared_libuv(prefix: str) -> void:
    var lib_dir = path_ops.join(prefix, "lib")
    defer: lib_dir.release()
    match fs.list_entries(lib_dir.as_str()):
        Result.failure as failure:
            var err = failure.error
            err.release()
        Result.success as entries_payload:
            var entries = entries_payload.value
            defer: entries.release()
            var i: ptr_uint = 0
            while i < entries.len():
                let entry = entries.get(i) else:
                    break
                if entry.starts_with("libuv.so"):
                    var path = path_ops.join(lib_dir.as_str(), entry)
                    match fs.remove(path.as_str()):
                        Result.failure as failure:
                            var err = failure.error
                            err.release()
                        Result.success:
                            pass
                    path.release()
                i += 1


## Build the vendored libuv static library for Android with the NDK CMake
## toolchain.  Prefix and build directories are keyed by ABI and min_sdk so
## different target configurations do not reuse each other's archive.
function prepare_vendored_libuv_android(
    root: str,
    source_dir: str,
    android_min_sdk: int,
    android_abi: str,
) -> Result[bool, string.String]:
    var ndk_key = (try android_pack.ndk_cache_key())
    defer: ndk_key.release()
    var suffix = string.String.from_str("-")
    suffix.append(android_abi)
    suffix.push_byte('-')
    fmt.append_int(ref_of(suffix), android_min_sdk)
    suffix.push_byte('-')
    suffix.append(ndk_key.as_str())
    defer: suffix.release()
    var prefix = string.String.from_str(root)
    prefix.append("/tmp/vendored-libuv-android")
    prefix.append(suffix.as_str())
    prefix.append("-prefix")
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libuv.a")
    defer: archive.release()
    var build_dir = string.String.from_str(root)
    build_dir.append("/tmp/vendored-libuv-android")
    build_dir.append(suffix.as_str())
    defer: build_dir.release()
    if fs.is_file(archive.as_str()):
        remove_stale_shared_libuv(prefix.as_str())
        return Result[bool, string.String].success(value = true)
    var toolchain_file = (try android_pack.ndk_cmake_toolchain_file())
    defer: toolchain_file.release()
    var abi_define = string.String.from_str("-DANDROID_ABI=")
    abi_define.append(android_abi)
    defer: abi_define.release()
    # bionic only declares posix_spawn() at API 28+, while libuv compiles its
    # posix_spawn path unconditionally; build the archive against at least API
    # 28 headers.  Programs that do not call spawn paths never pull those
    # objects in, and std.process requires min_sdk >= 28 on Android.
    var libuv_api = if android_min_sdk < 28: 28 else: android_min_sdk
    var platform_define = string.String.from_str("-DANDROID_PLATFORM=android-")
    fmt.append_int(ref_of(platform_define), libuv_api)
    defer: platform_define.release()
    var toolchain_define = string.String.from_str("-DCMAKE_TOOLCHAIN_FILE=")
    toolchain_define.append(toolchain_file.as_str())
    defer: toolchain_define.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir)
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(toolchain_define.as_str())
    configure.push(abi_define.as_str())
    configure.push(platform_define.as_str())
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DBUILD_SHARED_LIBS=OFF")
    configure.push("-DLIBUV_BUILD_SHARED=OFF")
    configure.push("-DLIBUV_BUILD_TESTS=OFF")
    configure.push("-DLIBUV_BUILD_BENCH=OFF")
    match run_build_tool(configure.as_span(), "vendored Android libuv cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored Android libuv build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(
            error = string.String.from_str("vendored Android libuv build did not produce lib/libuv.a")
        )
    remove_stale_shared_libuv(prefix.as_str())
    return Result[bool, string.String].success(value = true)


## Build the vendored libuv static library from third_party/libuv-upstream via
## CMake + Ninja.  Produces tmp/vendored-libuv-prefix/lib/libuv.a on the host,
## tmp/vendored-libuv-windows-prefix/lib/libuv.a for Windows cross builds, or
## the per-ABI/toolchain-prefixed Android archive on Android.
function prepare_vendored_libuv(
    roots: span[str],
    platform: resolver.Platform,
    android_min_sdk: int,
    android_abi: str,
    c_compiler: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "libuv-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored libuv source not found: the libuv binding needs third_party/libuv-upstream to build libuv"
        ))

    if platform == resolver.Platform.android:
        var android_source_dir = path_ops.join(root, "third_party/libuv-upstream")
        defer: android_source_dir.release()
        return prepare_vendored_libuv_android(
            root, android_source_dir.as_str(), android_min_sdk, android_abi
        )

    let is_windows = platform == resolver.Platform.windows
    var prefix = path_ops.join(
        root, if is_windows: "tmp/vendored-libuv-windows-prefix" else: "tmp/vendored-libuv-prefix"
    )
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libuv.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        remove_stale_shared_libuv(prefix.as_str())
        return Result[bool, string.String].success(value = true)

    var source_dir = path_ops.join(root, "third_party/libuv-upstream")
    defer: source_dir.release()
    var build_dir = path_ops.join(
        root, if is_windows: "tmp/vendored-libuv-windows" else: "tmp/vendored-libuv"
    )
    defer: build_dir.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()

    var windows_compiler_define = string.String.from_str("-DCMAKE_C_COMPILER=")
    windows_compiler_define.append(c_compiler)
    defer: windows_compiler_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DBUILD_SHARED_LIBS=OFF")
    configure.push("-DLIBUV_BUILD_SHARED=OFF")
    configure.push("-DLIBUV_BUILD_TESTS=OFF")
    configure.push("-DLIBUV_BUILD_BENCH=OFF")
    if is_windows:
        configure.push("-DCMAKE_SYSTEM_NAME=Windows")
        configure.push(windows_compiler_define.as_str())
    match run_build_tool(configure.as_span(), "vendored libuv cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored libuv build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored libuv build did not produce lib/libuv.a"
        ))

    remove_stale_shared_libuv(prefix.as_str())
    return Result[bool, string.String].success(value = true)


## Build the vendored SQLite amalgamation static library for Android.
## Produces tmp/vendored-sqlite3-android-<abi>-<min_sdk>-<ndk-key>/libsqlite3.a.
function prepare_vendored_sqlite3_android(
    roots: span[str],
    android_min_sdk: int,
    android_abi: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "sqlite3-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored SQLite source not found: the sqlite3 binding needs third_party/sqlite3-upstream"
        ))
    var ndk_key = (try android_pack.ndk_cache_key())
    defer: ndk_key.release()
    var lib_dir = string.String.create()
    lib_dir.append(root)
    lib_dir.append("/tmp/vendored-sqlite3-android-")
    lib_dir.append(android_abi)
    lib_dir.push_byte('-')
    fmt.append_int(ref_of(lib_dir), android_min_sdk)
    lib_dir.push_byte('-')
    lib_dir.append(ndk_key.as_str())
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), "libsqlite3.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)
    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create Android vendored SQLite build directory"
            ))
        Result.success:
            pass
    var compiler = (try android_pack.resolve_ndk_compiler(android_min_sdk, android_abi))
    defer: compiler.release()
    var ar = (try android_pack.resolve_ndk_ar())
    defer: ar.release()
    var source_dir = path_ops.join(root, "third_party/sqlite3-upstream")
    defer: source_dir.release()
    var source_file = path_ops.join(source_dir.as_str(), "sqlite3.c")
    defer: source_file.release()
    var object_file = path_ops.join(lib_dir.as_str(), "sqlite3.o")
    defer: object_file.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(source_dir.as_str())
    defer: include_flag.release()
    var compile = vec.Vec[str].create()
    defer: compile.release()
    compile.push(compiler.as_str())
    compile.push("-c")
    compile.push(source_file.as_str())
    compile.push("-fPIC")
    compile.push("-O2")
    compile.push(include_flag.as_str())
    compile.push("-DSQLITE_THREADSAFE=1")
    compile.push("-DSQLITE_OMIT_LOAD_EXTENSION=1")
    compile.push("-o")
    compile.push(object_file.as_str())
    match run_build_tool(compile.as_span(), "vendored Android SQLite compile"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push(ar.as_str())
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())
    ar_cmd.push(object_file.as_str())
    match run_build_tool(ar_cmd.as_span(), "vendored Android SQLite archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Android SQLite build did not produce libsqlite3.a"
        ))
    return Result[bool, string.String].success(value = true)


## Build the vendored SQLite amalgamation static library for Windows MinGW.
## Produces tmp/vendored-sqlite3-windows/libsqlite3.a.
function prepare_vendored_sqlite3_windows(
    roots: span[str],
    c_compiler: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "sqlite3-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored SQLite source not found: the sqlite3 binding needs third_party/sqlite3-upstream"
        ))
    var lib_dir = path_ops.join(root, "tmp/vendored-sqlite3-windows")
    defer: lib_dir.release()
    var archive = path_ops.join(lib_dir.as_str(), "libsqlite3.a")
    defer: archive.release()
    if fs.is_file(archive.as_str()):
        return Result[bool, string.String].success(value = true)
    match fs.create_directories(lib_dir.as_str()):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
            return Result[bool, string.String].failure(error = string.String.from_str(
                "could not create vendored SQLite Windows build directory"
            ))
        Result.success:
            pass
    var source_dir = path_ops.join(root, "third_party/sqlite3-upstream")
    defer: source_dir.release()
    var source_file = path_ops.join(source_dir.as_str(), "sqlite3.c")
    defer: source_file.release()
    var object_file = path_ops.join(lib_dir.as_str(), "sqlite3.o")
    defer: object_file.release()
    var include_flag = string.String.from_str("-I")
    include_flag.append(source_dir.as_str())
    defer: include_flag.release()
    var compile = vec.Vec[str].create()
    defer: compile.release()
    compile.push(c_compiler)
    compile.push("-c")
    compile.push(source_file.as_str())
    compile.push("-O2")
    compile.push(include_flag.as_str())
    compile.push("-DSQLITE_THREADSAFE=1")
    compile.push("-DSQLITE_OMIT_LOAD_EXTENSION=1")
    compile.push("-o")
    compile.push(object_file.as_str())
    match run_build_tool(compile.as_span(), "vendored Windows SQLite compile"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    var ar_cmd = vec.Vec[str].create()
    defer: ar_cmd.release()
    ar_cmd.push("ar")
    ar_cmd.push("rcs")
    ar_cmd.push(archive.as_str())
    ar_cmd.push(object_file.as_str())
    match run_build_tool(ar_cmd.as_span(), "vendored Windows SQLite archive"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    if not fs.is_file(archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Windows SQLite build did not produce libsqlite3.a"
        ))
    return Result[bool, string.String].success(value = true)


## Build the vendored mbedTLS static libraries for Android with the NDK CMake
## toolchain.  The prefix is keyed by ABI, min_sdk, and NDK identity so target
## configurations reuse only compatible archives.
function prepare_vendored_mbedtls_android(
    roots: span[str],
    android_min_sdk: int,
    android_abi: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "mbedtls-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored mbedTLS source not found: the tls binding needs third_party/mbedtls-upstream"
        ))
    var ndk_key = (try android_pack.ndk_cache_key())
    defer: ndk_key.release()
    var suffix = string.String.from_str("-")
    suffix.append(android_abi)
    suffix.push_byte('-')
    fmt.append_int(ref_of(suffix), android_min_sdk)
    suffix.push_byte('-')
    suffix.append(ndk_key.as_str())
    defer: suffix.release()
    var prefix = string.String.from_str(root)
    prefix.append("/tmp/vendored-mbedtls-android")
    prefix.append(suffix.as_str())
    prefix.append("-prefix")
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libmbedtls.a")
    defer: archive.release()
    var x509_archive = path_ops.join(prefix.as_str(), "lib/libmbedx509.a")
    defer: x509_archive.release()
    var crypto_archive = path_ops.join(prefix.as_str(), "lib/libmbedcrypto.a")
    defer: crypto_archive.release()
    if (
        fs.is_file(archive.as_str())
        and fs.is_file(x509_archive.as_str())
        and fs.is_file(crypto_archive.as_str())
    ):
        return Result[bool, string.String].success(value = true)
    var build_dir = string.String.from_str(root)
    build_dir.append("/tmp/vendored-mbedtls-android")
    build_dir.append(suffix.as_str())
    defer: build_dir.release()
    var toolchain_file = (try android_pack.ndk_cmake_toolchain_file())
    defer: toolchain_file.release()
    var abi_define = string.String.from_str("-DANDROID_ABI=")
    abi_define.append(android_abi)
    defer: abi_define.release()
    var platform_define = string.String.from_str("-DANDROID_PLATFORM=android-")
    fmt.append_int(ref_of(platform_define), android_min_sdk)
    defer: platform_define.release()
    var toolchain_define = string.String.from_str("-DCMAKE_TOOLCHAIN_FILE=")
    toolchain_define.append(toolchain_file.as_str())
    defer: toolchain_define.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()
    var source_dir = path_ops.join(root, "third_party/mbedtls-upstream")
    defer: source_dir.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(toolchain_define.as_str())
    configure.push(abi_define.as_str())
    configure.push(platform_define.as_str())
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DUSE_SHARED_MBEDTLS_LIBRARY=OFF")
    configure.push("-DUSE_STATIC_MBEDTLS_LIBRARY=ON")
    configure.push("-DENABLE_PROGRAMS=OFF")
    configure.push("-DENABLE_TESTING=OFF")
    configure.push("-DMBEDTLS_FATAL_WARNINGS=OFF")
    match run_build_tool(configure.as_span(), "vendored Android mbedTLS cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored Android mbedTLS build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    if not fs.is_file(archive.as_str()) or not fs.is_file(crypto_archive.as_str()):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Android mbedTLS build did not produce static libraries"
        ))
    return Result[bool, string.String].success(value = true)


## Build the vendored mbedTLS static libraries for a Windows MinGW target via
## CMake + Ninja.  Produces tmp/vendored-mbedtls-windows-prefix/lib/.
function prepare_vendored_mbedtls_windows(
    roots: span[str],
    c_compiler: str,
) -> Result[bool, string.String]:
    let root = vendored_source_root(roots, "mbedtls-upstream") else:
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored mbedTLS source not found: the tls binding needs third_party/mbedtls-upstream"
        ))
    var prefix = path_ops.join(root, "tmp/vendored-mbedtls-windows-prefix")
    defer: prefix.release()
    var archive = path_ops.join(prefix.as_str(), "lib/libmbedtls.a")
    defer: archive.release()
    var x509_archive = path_ops.join(prefix.as_str(), "lib/libmbedx509.a")
    defer: x509_archive.release()
    var crypto_archive = path_ops.join(prefix.as_str(), "lib/libmbedcrypto.a")
    defer: crypto_archive.release()
    if (
        fs.is_file(archive.as_str())
        and fs.is_file(x509_archive.as_str())
        and fs.is_file(crypto_archive.as_str())
    ):
        return Result[bool, string.String].success(value = true)
    var build_dir = path_ops.join(root, "tmp/vendored-mbedtls-windows")
    defer: build_dir.release()
    var source_dir = path_ops.join(root, "third_party/mbedtls-upstream")
    defer: source_dir.release()
    var prefix_define = string.String.from_str("-DCMAKE_INSTALL_PREFIX=")
    prefix_define.append(prefix.as_str())
    defer: prefix_define.release()
    var compiler_define = string.String.from_str("-DCMAKE_C_COMPILER=")
    compiler_define.append(c_compiler)
    defer: compiler_define.release()

    var configure = vec.Vec[str].create()
    defer: configure.release()
    configure.push("cmake")
    configure.push("-S")
    configure.push(source_dir.as_str())
    configure.push("-B")
    configure.push(build_dir.as_str())
    configure.push("-G")
    configure.push("Ninja")
    configure.push(prefix_define.as_str())
    configure.push("-DCMAKE_BUILD_TYPE=Release")
    configure.push("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    configure.push("-DUSE_SHARED_MBEDTLS_LIBRARY=OFF")
    configure.push("-DUSE_STATIC_MBEDTLS_LIBRARY=ON")
    configure.push("-DENABLE_PROGRAMS=OFF")
    configure.push("-DENABLE_TESTING=OFF")
    configure.push("-DMBEDTLS_FATAL_WARNINGS=OFF")
    # mbedTLS 3.6.3 relies on partial union initialization zeroing the whole
    # PSA MAC operation context, which GCC 15+ leaves indeterminate; zero-init
    # automatic variables so the TLS 1.3 finished-message HMAC setup starts
    # from a clean hash context.
    configure.push("-DCMAKE_C_FLAGS=-ftrivial-auto-var-init=zero")
    configure.push("-DCMAKE_SYSTEM_NAME=Windows")
    configure.push(compiler_define.as_str())
    match run_build_tool(configure.as_span(), "vendored Windows mbedTLS cmake configure"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass

    var build_cmd = vec.Vec[str].create()
    defer: build_cmd.release()
    build_cmd.push("cmake")
    build_cmd.push("--build")
    build_cmd.push(build_dir.as_str())
    build_cmd.push("--target")
    build_cmd.push("install")
    match run_build_tool(build_cmd.as_span(), "vendored Windows mbedTLS build"):
        Result.failure as failure:
            return Result[bool, string.String].failure(error = failure.error)
        Result.success:
            pass
    if (
        not fs.is_file(archive.as_str())
        or not fs.is_file(x509_archive.as_str())
        or not fs.is_file(crypto_archive.as_str())
    ):
        return Result[bool, string.String].failure(error = string.String.from_str(
            "vendored Windows mbedTLS build did not produce static libraries"
        ))
    return Result[bool, string.String].success(value = true)


## Vendored library link flags: the `-L` search path for each vendored archive
## the program's raw bindings need, plus the static-link system dependencies the
## vendored pkg-config metadata declares (GLFW's `Libs.private: -lrt -lm -ldl`).
## The `-l<lib>` flags themselves come from the bindings' `link "..."` directives
## (`glfw3`, `tracyclient`, `stdc++`); GNU ld applies `-L` to all `-l` options
## regardless of command-line order.
function collect_vendored_link_flags(
    program: loader.Program,
    roots: span[str],
    platform: resolver.Platform,
    android_abi: str,
    android_min_sdk: int,
    android_ndk_key: str,
) -> vec.Vec[string.String]:
    var result = vec.Vec[string.String].create()

    # `-lraylib` (from the bindings' `link "raylib"` directive) must resolve to
    # the vendored static archive, not the system libraylib.so.  On desktop the
    # archive includes raylib's bundled GLFW (rglfw.c), so no system libglfw is
    # linked; only the Linux desktop X11 dependencies remain.  On Android the
    # archive is built for NativeActivity with OpenGL ES and links the Android
    # EGL/log/OpenSLES system libraries plus raylib's fopen asset wrapper.
    if uses_vendored_raylib(program):
        match vendored_source_root(roots, "raylib-upstream"):
            Option.some as raylib_root:
                var lib_dir = string.String.create()
                if platform == resolver.Platform.android:
                    lib_dir.append(raylib_root.value)
                    lib_dir.append("/tmp/vendored-raylib-android-")
                    lib_dir.append(android_abi)
                    lib_dir.push_byte('-')
                    fmt.append_int(ref_of(lib_dir), android_min_sdk)
                    lib_dir.push_byte('-')
                    lib_dir.append(android_ndk_key)
                else if platform == resolver.Platform.windows:
                    lib_dir.append(raylib_root.value)
                    lib_dir.append("/tmp/vendored-raylib-windows")
                else:
                    lib_dir.append(raylib_root.value)
                    lib_dir.append("/tmp/vendored-raylib-opengl43")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                result.push(string.String.from_str("-lm"))
                if platform == resolver.Platform.android:
                    result.push(string.String.from_str("-landroid"))
                    result.push(string.String.from_str("-llog"))
                    result.push(string.String.from_str("-lEGL"))
                    result.push(string.String.from_str("-lGLESv2"))
                    result.push(string.String.from_str("-lOpenSLES"))
                    result.push(string.String.from_str("-Wl,--wrap=fopen"))
                    result.push(string.String.from_str("-Wl,-u,ANativeActivity_onCreate"))
                    result.push(string.String.from_str("-Wl,--wrap=android_main"))
                else if platform == resolver.Platform.windows:
                    result.push(string.String.from_str("-lopengl32"))
                    result.push(string.String.from_str("-lgdi32"))
                    result.push(string.String.from_str("-lwinmm"))
                    result.push(string.String.from_str("-luser32"))
                    result.push(string.String.from_str("-lshell32"))
                else:
                    result.push(string.String.from_str("-ldl"))
                    result.push(string.String.from_str("-lpthread"))
                    result.push(string.String.from_str("-lrt"))
                    result.push(string.String.from_str("-lX11"))
            Option.none:
                pass

    if uses_binding_module(program, "std.c.glfw"):
        match vendored_source_root(roots, "glfw-upstream"):
            Option.some as glfw_root:
                var lib_dir = path_ops.join(
                    glfw_root.value,
                    if platform == resolver.Platform.windows: "tmp/vendored-glfw-windows-prefix/lib" else: "tmp/vendored-glfw-prefix/lib",
                )
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                if platform == resolver.Platform.windows:
                    result.push(string.String.from_str("-lopengl32"))
                    result.push(string.String.from_str("-lgdi32"))
                    result.push(string.String.from_str("-luser32"))
                    result.push(string.String.from_str("-lshell32"))
                else:
                    result.push(string.String.from_str("-lrt"))
                    result.push(string.String.from_str("-lm"))
                    result.push(string.String.from_str("-ldl"))
            Option.none:
                pass

    if uses_binding_module(program, "std.c.tracy"):
        match vendored_source_root(roots, "tracy-upstream"):
            Option.some as tracy_root:
                var lib_dir = path_ops.join(
                    tracy_root.value,
                    if platform == resolver.Platform.windows: "tmp/tracy-lib-windows" else: "tmp/tracy-lib",
                )
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                if platform == resolver.Platform.windows:
                    result.push(string.String.from_str("-lws2_32"))
                    result.push(string.String.from_str("-ldbghelp"))
                    result.push(string.String.from_str("-lsecur32"))
            Option.none:
                pass

    if uses_binding_module(program, "std.cjson"):
        match vendored_source_root(roots, "cjson-upstream"):
            Option.some as cjson_root:
                var lib_dir: string.String
                if platform == resolver.Platform.android:
                    lib_dir = android_vendored_flat_dir(
                        cjson_root.value, "cjson", android_abi, android_min_sdk, android_ndk_key
                    )
                else if platform == resolver.Platform.windows:
                    lib_dir = path_ops.join(cjson_root.value, "tmp/vendored-cjson-windows")
                else:
                    lib_dir = path_ops.join(cjson_root.value, "tmp/vendored-cjson")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                if platform == resolver.Platform.android:
                    result.push(string.String.from_str("-lm"))
            Option.none:
                pass

    if uses_binding_module(program, "std.c.box3d"):
        match vendored_source_root(roots, "box3d-upstream"):
            Option.some as box3d_root:
                var box3d_lib_dir: string.String
                if platform == resolver.Platform.android:
                    var box3d_prefix = android_vendored_cmake_prefix(
                        box3d_root.value, "box3d", android_abi, android_min_sdk, android_ndk_key
                    )
                    box3d_lib_dir = path_ops.join(box3d_prefix.as_str(), "lib")
                    box3d_prefix.release()
                else if platform == resolver.Platform.windows:
                    box3d_lib_dir = path_ops.join(box3d_root.value, "tmp/vendored-box3d-windows-prefix/lib")
                else:
                    box3d_lib_dir = path_ops.join(box3d_root.value, "tmp/vendored-box3d-prefix/lib")
                var box3d_lib_flag = string.String.from_str("-L")
                box3d_lib_flag.append(box3d_lib_dir.as_str())
                result.push(box3d_lib_flag)
                result.push(string.String.from_str("-lbox3d"))
                result.push(string.String.from_str("-lm"))
                box3d_lib_dir.release()
            Option.none:
                pass

    if uses_binding_module(program, "std.c.box2d"):
        match vendored_source_root(roots, "box2d-upstream"):
            Option.some as box2d_root:
                var lib_dir: string.String
                if platform == resolver.Platform.android:
                    var box2d_prefix = android_vendored_cmake_prefix(
                        box2d_root.value, "box2d", android_abi, android_min_sdk, android_ndk_key
                    )
                    lib_dir = path_ops.join(box2d_prefix.as_str(), "lib")
                    box2d_prefix.release()
                else if platform == resolver.Platform.windows:
                    lib_dir = path_ops.join(box2d_root.value, "tmp/vendored-box2d-windows-prefix/lib")
                else:
                    lib_dir = path_ops.join(box2d_root.value, "tmp/vendored-box2d-prefix/lib")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                result.push(string.String.from_str("-lm"))
            Option.none:
                pass

    if uses_binding_module(program, "std.c.clay"):
        match vendored_source_root(roots, "clay-upstream"):
            Option.some as clay_root:
                # `-lmt_clay` comes from std.c.clay's `link "mt_clay"` directive.
                var lib_dir = clay_lib_dir(
                    clay_root.value, platform, android_abi, android_min_sdk, android_ndk_key
                )
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
            Option.none:
                pass

    if uses_binding_module(program, "std.c.sdl3"):
        match vendored_source_root(roots, "sdl3-upstream"):
            Option.some as sdl3_root:
                var lib_dir = path_ops.join(
                    sdl3_root.value,
                    if platform == resolver.Platform.windows: "tmp/vendored-sdl3-windows-prefix/lib" else: "tmp/vendored-sdl3-prefix/lib",
                )
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                if platform == resolver.Platform.windows:
                    result.push(string.String.from_str("-lkernel32"))
                    result.push(string.String.from_str("-luser32"))
                    result.push(string.String.from_str("-lgdi32"))
                    result.push(string.String.from_str("-lwinmm"))
                    result.push(string.String.from_str("-limm32"))
                    result.push(string.String.from_str("-lole32"))
                    result.push(string.String.from_str("-loleaut32"))
                    result.push(string.String.from_str("-lversion"))
                    result.push(string.String.from_str("-luuid"))
                    result.push(string.String.from_str("-ladvapi32"))
                    result.push(string.String.from_str("-lsetupapi"))
                    result.push(string.String.from_str("-lshell32"))
                    result.push(string.String.from_str("-ldinput8"))
                    result.push(string.String.from_str("-lm"))
                else:
                    # The static SDL3 archive's own dependencies (the vendored
                    # build's `sdl3.pc` lists `Libs: -lSDL3 -pthread -lm`).
                    result.push(string.String.from_str("-pthread"))
                    result.push(string.String.from_str("-lm"))
            Option.none:
                pass

    if uses_binding_module(program, "std.c.flecs"):
        match vendored_source_root(roots, "flecs-upstream"):
            Option.some as flecs_root:
                var lib_dir: string.String
                if platform == resolver.Platform.android:
                    lib_dir = android_vendored_flat_dir(
                        flecs_root.value, "flecs", android_abi, android_min_sdk, android_ndk_key
                    )
                else if platform == resolver.Platform.windows:
                    lib_dir = path_ops.join(flecs_root.value, "tmp/vendored-flecs-windows")
                else:
                    lib_dir = path_ops.join(flecs_root.value, "tmp/vendored-flecs")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                if platform == resolver.Platform.android:
                    result.push(string.String.from_str("-ldl"))
                else if platform == resolver.Platform.windows:
                    result.push(string.String.from_str("-lws2_32"))
                    result.push(string.String.from_str("-ldbghelp"))
                else:
                    result.push(string.String.from_str("-lrt"))
                    result.push(string.String.from_str("-lpthread"))
                result.push(string.String.from_str("-lm"))
            Option.none:
                pass

    if uses_binding_module(program, "std.c.pcre2"):
        match vendored_source_root(roots, "pcre2-upstream"):
            Option.some as pcre2_root:
                var lib_dir: string.String
                if platform == resolver.Platform.android:
                    var pcre2_prefix = android_vendored_cmake_prefix(
                        pcre2_root.value, "pcre2", android_abi, android_min_sdk, android_ndk_key
                    )
                    lib_dir = path_ops.join(pcre2_prefix.as_str(), "lib")
                    pcre2_prefix.release()
                else if platform == resolver.Platform.windows:
                    lib_dir = path_ops.join(pcre2_root.value, "tmp/vendored-pcre2-windows-prefix/lib")
                else:
                    lib_dir = path_ops.join(pcre2_root.value, "tmp/vendored-pcre2-prefix/lib")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                result.push(string.String.from_str("-lm"))
            Option.none:
                pass

    if uses_binding_module(program, "std.c.stb_image") or uses_binding_module(
        program, "std.c.stb_image_resize2"
    ):
        result.push(string.String.from_str("-lm"))

    if platform == resolver.Platform.windows and uses_binding_module(program, "std.c.miniaudio"):
        result.push(string.String.from_str("-lwinmm"))
        result.push(string.String.from_str("-lole32"))
        result.push(string.String.from_str("-ladvapi32"))

    if uses_binding_module(program, "std.c.steamworks"):
        match vendored_source_root(roots, "steamworks-sdk-upstream"):
            Option.some as sw_root:
                var lib_dir = path_ops.join(sw_root.value, "tmp/vendored-steamworks")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
            Option.none:
                pass

    if uses_binding_module(program, "std.c.stable_diffusion"):
        match stable_diffusion_prefix(roots):
            Option.some as sd_prefix:
                var lib_dir = path_ops.join(sd_prefix.value.as_str(), "lib")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                result.push(search_flag)
                # The engine is a C++ shared library; its runtime deps are
                # carried by the .so, but the rpath keeps the prefix findable
                # after install and -lstdc++ covers the linker's C++ runtime.
                result.push(string.String.from_str(strings.join_two("-Wl,-rpath,", lib_dir.as_str())))
                result.push(string.String.from_str("-lstdc++"))
                lib_dir.release()
                sd_prefix.value.release()
            Option.none:
                pass

    if platform == resolver.Platform.android and uses_binding_module(program, "std.c.tls"):
        match vendored_source_root(roots, "mbedtls-upstream"):
            Option.some as mbed_root:
                var lib_dir = string.String.create()
                lib_dir.append(mbed_root.value)
                lib_dir.append("/tmp/vendored-mbedtls-android-")
                lib_dir.append(android_abi)
                lib_dir.push_byte('-')
                fmt.append_int(ref_of(lib_dir), android_min_sdk)
                lib_dir.push_byte('-')
                lib_dir.append(android_ndk_key)
                lib_dir.append("-prefix/lib")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                result.push(string.String.from_str("-lm"))
            Option.none:
                pass

    if platform == resolver.Platform.windows and uses_binding_module(program, "std.c.tls"):
        match vendored_source_root(roots, "mbedtls-upstream"):
            Option.some as mbed_root:
                var lib_dir = path_ops.join(mbed_root.value, "tmp/vendored-mbedtls-windows-prefix/lib")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                result.push(string.String.from_str("-lws2_32"))
                result.push(string.String.from_str("-lcrypt32"))
                result.push(string.String.from_str("-lbcrypt"))
            Option.none:
                pass

    if platform == resolver.Platform.android and uses_binding_module(program, "std.c.sqlite3"):
        match vendored_source_root(roots, "sqlite3-upstream"):
            Option.some as sqlite_root:
                var lib_dir = string.String.create()
                lib_dir.append(sqlite_root.value)
                lib_dir.append("/tmp/vendored-sqlite3-android-")
                lib_dir.append(android_abi)
                lib_dir.push_byte('-')
                fmt.append_int(ref_of(lib_dir), android_min_sdk)
                lib_dir.push_byte('-')
                lib_dir.append(android_ndk_key)
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                result.push(string.String.from_str("-lm"))
            Option.none:
                pass

    if platform == resolver.Platform.windows and uses_binding_module(program, "std.c.sqlite3"):
        match vendored_source_root(roots, "sqlite3-upstream"):
            Option.some as sqlite_root:
                var lib_dir = path_ops.join(sqlite_root.value, "tmp/vendored-sqlite3-windows")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                result.push(string.String.from_str("-lws2_32"))
                result.push(string.String.from_str("-ladvapi32"))
            Option.none:
                pass

    if uses_libuv_support(program):
        match vendored_source_root(roots, "libuv-upstream"):
            Option.some as uv_root:
                var lib_dir = string.String.create()
                if platform == resolver.Platform.android:
                    lib_dir.append(uv_root.value)
                    lib_dir.append("/tmp/vendored-libuv-android-")
                    lib_dir.append(android_abi)
                    lib_dir.push_byte('-')
                    fmt.append_int(ref_of(lib_dir), android_min_sdk)
                    lib_dir.push_byte('-')
                    lib_dir.append(android_ndk_key)
                    lib_dir.append("-prefix/lib")
                else if platform == resolver.Platform.windows:
                    lib_dir.append(uv_root.value)
                    lib_dir.append("/tmp/vendored-libuv-windows-prefix/lib")
                else:
                    lib_dir.append(uv_root.value)
                    lib_dir.append("/tmp/vendored-libuv-prefix/lib")
                var search_flag = string.String.from_str("-L")
                search_flag.append(lib_dir.as_str())
                lib_dir.release()
                result.push(search_flag)
                if platform == resolver.Platform.android:
                    result.push(string.String.from_str("-ldl"))
                    result.push(string.String.from_str("-llog"))
                if platform == resolver.Platform.windows:
                    result.push(string.String.from_str("-lpsapi"))
                    result.push(string.String.from_str("-luser32"))
                    result.push(string.String.from_str("-ladvapi32"))
                    result.push(string.String.from_str("-liphlpapi"))
                    result.push(string.String.from_str("-luserenv"))
                    result.push(string.String.from_str("-lws2_32"))
                    result.push(string.String.from_str("-ldbghelp"))
                    result.push(string.String.from_str("-lole32"))
                    result.push(string.String.from_str("-lshell32"))
                    result.push(string.String.from_str("-lsynchronization"))
            Option.none:
                pass

    return result


## Run an external build tool to completion, returning a readable error message
## (including the tool's stderr) on a non-zero exit or launch failure.
function run_build_tool(command: span[str], label: str) -> Result[bool, string.String]:
    match process.capture(command):
        Result.success as captured:
            var result = captured.value
            defer: result.stdout.release()
            defer: result.stderr.release()
            if result.status.exit_code == 0:
                return Result[bool, string.String].success(value = true)
            var message = string.String.from_str(label)
            message.append(" failed:\n")
            message.append(result.stderr.as_str())
            return Result[bool, string.String].failure(error = message)
        Result.failure as failure:
            var err = failure.error
            err.release()
            var message = string.String.from_str("could not launch ")
            message.append(label)
            return Result[bool, string.String].failure(error = message)

## Multi-string join helper (mirrors c_backend j2).
