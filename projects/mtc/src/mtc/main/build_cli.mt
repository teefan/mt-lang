## `mtc build`, `mtc run`, and `mtc run-module` — build the C artifact (with
## packages, bundles/archives, wasm, and the cache) and execute it.  Extracted
## from main.mt.

import std.asset_pack as asset_pack
import std.fs as fs
import std.libc as libc
import std.map as map_mod
import std.parse as parse_mod
import std.path as path_ops
import std.process as process
import std.str as str
import std.string as string
import std.tar as tar
import std.terminal as terminal
import std.time as time
import std.vec as vec

import mtc.ir as ir
import mtc.lowering.lowering as lowering
import mtc.lowering.format_retention as format_retention
import mtc.lowering.driver as driver_mod
import mtc.loader.interface as interface_mod
import mtc.lowering.include_scan as include_scan
import mtc.loader.module_loader as loader
import mtc.semantic.analyzer as analyzer
import mtc.loader.package_manifest as package_manifest
import mtc.loader.path_resolver as resolver
import mtc.target as target_mod
import mtc.build as build_driver
import mtc.build_cache as build_cache
import mtc.ir_verify as ir_verify
import mtc.wasm_preview as wasm_preview
import mtc.android_pack as android_pack
import mtc.cli_help as cli_help
import mtc.main.format_cli as format_cli
import mtc.main.test_cli as test_cli
import mtc.main.watch_cli as watch_cli
import mtc.main as main


type WatchSignalHandler = fn(signum: int) -> void


external function signal(signum: int, handler: WatchSignalHandler) -> WatchSignalHandler

var watch_stop_requested: bool = false


function watch_handle_signal(signum: int) -> void:
    watch_stop_requested = true


## Which command's flag set is being parsed.  `build` also accepts `--clean`
## and `--kind`; `run` forwards everything after `--` to the program.
enum BuildCommandMode: ubyte
    build = 0
    run = 1


## Parsed `build`/`run` flags, shared by both commands.
struct BuildOptions:
    output_override: Option[str]
    keep_c_path: Option[str]
    c_compiler: str
    profile_name: str
    has_cli_profile: bool
    platform: resolver.Platform
    has_cli_platform: bool
    clean_mode: bool
    use_cache: bool
    sanitize: bool
    debug_guards: Option[bool]
    kind: build_driver.BuildKind
    bundle_mode: bool
    archive_mode: bool
    ## Android output format override (`--aab`); explicit .aab output wins too.
    android_aab: bool
    locked_flag: bool
    frozen_flag: bool
    strict_types: bool
    strict_inference: bool
    split: bool
    shared_runtime: bool
    verify_ir: bool
    jobs: ptr_uint
    freestanding: bool
    target: Option[str]
    linker_script: Option[str]
    explain: bool


## Persistent module unit-source plan computed after loading/checking: cached
## unchanged module units are loaded up front, and per-module keys are retained
## so newly generated units are stored back after a successful build.
struct UnitCachePlan:
    enabled: bool
    missing_interface_unit: bool
    force_parallel_runtime: bool
    force_scratch_runtime: bool
    override_modules: vec.Vec[string.String]
    override_sources: vec.Vec[string.String]
    cached_metadata: vec.Vec[string.String]
    key_modules: vec.Vec[string.String]
    key_values: vec.Vec[string.String]


function release_unit_cache_plan(plan: ref[UnitCachePlan]) -> void:
    var i: ptr_uint = 0
    while i < plan.override_modules.len():
        let p = plan.override_modules.get(i) else:
            break
        unsafe: read(p).release()
        i += 1
    i = 0
    while i < plan.override_sources.len():
        let p = plan.override_sources.get(i) else:
            break
        unsafe: read(p).release()
        i += 1
    i = 0
    while i < plan.cached_metadata.len():
        let p = plan.cached_metadata.get(i) else:
            break
        unsafe: read(p).release()
        i += 1
    i = 0
    while i < plan.key_modules.len():
        let p = plan.key_modules.get(i) else:
            break
        unsafe: read(p).release()
        i += 1
    i = 0
    while i < plan.key_values.len():
        let p = plan.key_values.get(i) else:
            break
        unsafe: read(p).release()
        i += 1
    plan.override_modules.release()
    plan.override_sources.release()
    plan.cached_metadata.release()
    plan.key_modules.release()
    plan.key_values.release()


function empty_unit_cache_plan() -> UnitCachePlan:
    return UnitCachePlan(
        enabled = false,
        missing_interface_unit = false,
        force_parallel_runtime = false,
        force_scratch_runtime = false,
        override_modules = vec.Vec[string.String].create(),
        override_sources = vec.Vec[string.String].create(),
        cached_metadata = vec.Vec[string.String].create(),
        key_modules = vec.Vec[string.String].create(),
        key_values = vec.Vec[string.String].create(),
    )


function build_effective_guards(options: BuildOptions) -> bool:
    var guards = options.profile_name == "debug"
    match options.debug_guards:
        Option.some as override:
            guards = override.value
        Option.none:
            pass
    return guards


function unit_cache_base_key(
    program: loader.Program,
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
    module_cache: ptr[loader.ModuleCache]?,
) -> string.String:
    var base = string.String.create()
    base.append("mtc-unit-source-v2\n")
    var exe_id = build_cache.compiler_identity()
    base.append("compiler:")
    base.append(exe_id.as_str())
    base.push_byte('\n')
    exe_id.release()
    base.append("profile:")
    base.append(options.profile_name)
    base.append("\nsanitize:")
    base.append(if options.sanitize: "1" else: "0")
    base.append("\nguards:")
    base.append(if build_effective_guards(options): "1" else: "0")
    base.append("\nexport_public:")
    base.append(if options.kind != build_driver.BuildKind.executable: "1" else: "0")
    let native = native_build_options(options, package_opt)
    base.append("\nfreestanding:")
    base.append(if native.freestanding: "1" else: "0")
    match native.target:
        Option.some as target:
            base.append("\ntarget:")
            base.append(target.value)
        Option.none:
            pass
    match native.linker_script:
        Option.some as script:
            base.append("\nlinker_script:")
            base.append(script.value)
        Option.none:
            pass
    base.append("\nshared_runtime:")
    base.append(if options.shared_runtime: "1" else: "0")
    base.append("\nplatform:")
    base.append(main.platform_label(options.platform))
    base.append("\nroot:")
    base.append(program.root_module_name())
    base.append("\nincludes:\n")
    let includes = include_scan.collect_includes(program)
    var ii: ptr_uint = 0
    while ii < includes.len:
        unsafe:
            base.append(read(includes.data + ii).header)
        base.push_byte('\n')
        ii += 1
    base.append("interfaces:\n")
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let ap = program.analyses.get(ai) else:
            break
        let analysis = unsafe: read(ap)
        let cached_digest = loader.cached_interface_digest(module_cache, analysis.source_path)
        var digest: string.String
        if cached_digest.len > 0:
            digest = string.String.from_str(cached_digest)
        else:
            digest = interface_mod.compute_interface_digest(analysis, program.analyses.as_span())
        base.append(analysis.module_name)
        base.push_byte('=')
        base.append(digest.as_str())
        base.push_byte('\n')
        digest.release()
        ai += 1
    return base


function find_program_analysis(program: loader.Program, module_name: str) -> Option[analyzer.Analysis]:
    var i: ptr_uint = 0
    while i < program.analyses.len():
        let ap = program.analyses.get(i) else:
            break
        let analysis = unsafe: read(ap)
        if analysis.module_name == module_name:
            return Option[analyzer.Analysis].some(value = analysis)
        i += 1
    return Option[analyzer.Analysis].none


## Append direct dependency source hashes to a module's unit-cache key when the
## module contains a call with a direct dynamic formatted-string argument.  The
## automatic path consults non-retaining callee-body summaries for such calls,
## so a body-only edit in a direct dependency (consuming <-> retaining) must
## invalidate the caller unit even when the dependency's interface digest is
## unchanged.
function append_direct_dependency_hashes(
    key: ref[string.String],
    program: loader.Program,
    loaded: loader.LoadedModule,
) -> void:
    match find_program_analysis(program, loaded.module_name.as_str()):
        Option.some as analysis_payload:
            if not format_retention.analysis_uses_direct_dynamic_format_arg(analysis_payload.value):
                return
            var dep_names = map_mod.Map[str, bool].create()
            defer: dep_names.release()
            var imports_iter = analysis_payload.value.imports.values()
            while true:
                let name_ptr = imports_iter.next() else:
                    break
                let dep_name = unsafe: read(name_ptr)
                if dep_name.len > 0 and dep_name != loaded.module_name.as_str():
                    dep_names.set(dep_name, true)
            if dep_names.len() > 0:
                key.append("\ndeps:\n")
                var mi: ptr_uint = 0
                while mi < program.modules.len():
                    let mp = program.modules.get(mi) else:
                        break
                    let dep = unsafe: read(mp)
                    if dep_names.contains(dep.module_name.as_str()):
                        key.append(dep.module_name.as_str())
                        key.push_byte('=')
                        key.append(dep.source_hash.as_str())
                        key.push_byte('\n')
                    mi += 1
        Option.none:
            pass


## Compute the unit-source cache plan for a split build.  When
## `use_cached_units` is true, unchanged modules with matching cached unit
## sources become overrides; an interface-only module without a cached unit sets
## `missing_interface_unit` so the caller reloads full sources.
function compute_unit_cache_plan(
    program: loader.Program,
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
    use_cached_units: bool,
    module_cache: ptr[loader.ModuleCache]?,
) -> UnitCachePlan:
    var plan = empty_unit_cache_plan()
    plan.enabled = true
    var base = unit_cache_base_key(program, options, package_opt, module_cache)
    defer: base.release()
    var mi: ptr_uint = 0
    while mi < program.modules.len():
        let mp = program.modules.get(mi) else:
            break
        let loaded = unsafe: read(mp)
        var key = string.String.create()
        key.append(base.as_str())
        key.append("module:")
        key.append(loaded.module_name.as_str())
        key.append("\npath:")
        key.append(loaded.path.as_str())
        key.append("\nsource:")
        key.append(loaded.source_hash.as_str())
        key.push_byte('\n')
        append_direct_dependency_hashes(ref_of(key), program, loaded)
        let module_name = string.String.from_str(loaded.module_name.as_str())
        let key_copy = string.String.from_str(key.as_str())
        plan.key_modules.push(module_name)
        plan.key_values.push(key_copy)
        var cache_hit = false
        var cached_no_unit = false
        if use_cached_units:
            match build_cache.unit_source_lookup(key.as_str()):
                Option.some as cached_ref:
                    var cached = cached_ref.value
                    let cached_source_empty = cached.source.len == 0
                    if cached_source_empty:
                        # A module with no translation unit in the prior build.
                        cached.source.release()
                        cached.metadata.release()
                        cached_no_unit = true
                    else:
                        if cached.metadata.as_str().contains_substring("parallel=1\n"):
                            plan.force_parallel_runtime = true
                        if cached.metadata.as_str().contains_substring("scratch=1\n"):
                            plan.force_scratch_runtime = true
                        plan.override_modules.push(string.String.from_str(loaded.module_name.as_str()))
                        plan.override_sources.push(cached.source)
                        plan.cached_metadata.push(cached.metadata)
                        cache_hit = true
                Option.none:
                    pass
        if not cache_hit and not cached_no_unit and loaded.interface_only:
            plan.missing_interface_unit = true
        key.release()
        mi += 1
    return plan


function unit_cache_config_for(plan: ref[UnitCachePlan]) -> build_driver.UnitCacheConfig:
    if not read(plan).enabled:
        return build_driver.empty_unit_cache_config()
    return build_driver.UnitCacheConfig(
        retain_all_functions = false,
        force_parallel_runtime = read(plan).force_parallel_runtime,
        force_scratch_runtime = read(plan).force_scratch_runtime,
        override_modules = read(plan).override_modules.as_span(),
        override_sources = read(plan).override_sources.as_span(),
        cached_metadata = read(plan).cached_metadata.as_span(),
        key_modules = read(plan).key_modules.as_span(),
        key_values = read(plan).key_values.as_span(),
        store_sources = true,
    )


## A fallback config that regenerates every unit (still populating the unit
## cache keys) after an incremental cache plan fails validation.
function unit_cache_config_regenerate(plan: ref[UnitCachePlan]) -> build_driver.UnitCacheConfig:
    if not read(plan).enabled:
        return build_driver.empty_unit_cache_config()
    return build_driver.UnitCacheConfig(
        retain_all_functions = false,
        force_parallel_runtime = read(plan).force_parallel_runtime,
        force_scratch_runtime = read(plan).force_scratch_runtime,
        override_modules = span[string.String](),
        override_sources = span[string.String](),
        cached_metadata = span[string.String](),
        key_modules = read(plan).key_modules.as_span(),
        key_values = read(plan).key_values.as_span(),
        store_sources = true,
    )


## The post-load build inputs shared by the one-shot path and the watch fork.
## All strings are borrowed from the caller's owners, which outlive the build.
struct BuildRun:
    options: BuildOptions
    roots: span[str]
    package_opt: Option[package_manifest.PackageBuild]
    build_template: Option[str]
    build_assets: span[string.String]
    project_name: str
    output_owner: str
    bundle_root: str
    display_path: str
    output_dir: str
    cache_enabled: bool
    cache_key: str
    unit_cache: build_driver.UnitCacheConfig
    skip_lowering_modules: span[string.String]


## Resolve the effective native link/freestanding configuration: CLI flags
## override package.toml values, while package `sources` are always included.
function native_build_options(
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
) -> build_driver.NativeBuildOptions:
    var freestanding = options.freestanding
    var target = options.target
    var linker_script = options.linker_script
    var extra_sources = span[string.String]()
    var compiler_flags = span[string.String]()
    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            if pkg.freestanding:
                freestanding = true
            match target:
                Option.some:
                    pass
                Option.none:
                    match pkg.target:
                        Option.some as pkg_target:
                            target = Option[str].some(value = pkg_target.value.as_str())
                        Option.none:
                            pass
            match linker_script:
                Option.some:
                    pass
                Option.none:
                    match pkg.linker_script:
                        Option.some as script:
                            linker_script = Option[str].some(value = script.value.as_str())
                        Option.none:
                            pass
            extra_sources = pkg.sources.as_span()
            compiler_flags = pkg.compiler_flags.as_span()
        Option.none:
            pass
    match target:
        Option.some as target_name:
            if target_mod.is_freestanding(target_name.value):
                freestanding = true
        Option.none:
            pass
    var android_min_sdk = 28
    var android_abi: str = android_pack.ANDROID_ABI
    var android_activity: str = "auto"
    match package_opt:
        Option.some as package_ref:
            android_min_sdk = package_ref.value.android_min_sdk
            android_activity = package_ref.value.android_activity
            let abi_ptr = package_ref.value.android_abis.get(0) else:
                fatal(c"Android ABI list is empty")
            android_abi = unsafe: read(abi_ptr).as_str()
        Option.none:
            pass
    return build_driver.NativeBuildOptions(
        freestanding = freestanding,
        target = target,
        linker_script = linker_script,
        extra_sources = extra_sources,
        compiler_flags = compiler_flags,
        android_min_sdk = android_min_sdk,
        android_abi = android_abi,
        android_activity = android_activity,
    )


function native_options_customized(
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
) -> bool:
    let native = native_build_options(options, package_opt)
    return (
        native.freestanding or native.target.is_some() or native.linker_script.is_some()
        or native.extra_sources.len > 0 or native.compiler_flags.len > 0
    )


## Parse the shared `build`/`run` flag set into [[BuildOptions]], appending
## positionals to `filtered` (seeded with the command name) and, in run mode,
## everything after `--` to `program_args`.  Prints the same errors as the two
## former inline parsers and returns none on failure.
function parse_command_options(
    args: span[str],
    mode: BuildCommandMode,
    command_name: str,
    filtered: ref[vec.Vec[str]],
    program_args: ref[vec.Vec[str]],
) -> Option[BuildOptions]:
    var options = BuildOptions(
        output_override = Option[str].none,
        keep_c_path = Option[str].none,
        c_compiler = "cc",
        profile_name = "debug",
        has_cli_profile = false,
        platform = resolver.Platform.linux,
        has_cli_platform = false,
        clean_mode = false,
        use_cache = true,
        sanitize = false,
        debug_guards = Option[bool].none,
        kind = build_driver.BuildKind.executable,
        bundle_mode = false,
        archive_mode = false,
        android_aab = false,
        locked_flag = false,
        frozen_flag = false,
        strict_types = true,
        strict_inference = false,
        # Native and wasm builds default to cc-style module objects;
        # --single-file is the monolithic reference/fixed-point path.
        split = true,
        shared_runtime = false,
        verify_ir = false,
        jobs = 0,
        freestanding = false,
        target = Option[str].none,
        linker_script = Option[str].none,
        explain = false,
    )
    read(filtered).push(command_name)
    var ai: ptr_uint = 1
    while ai < args.len:
        let arg = args[ai]
        if mode == BuildCommandMode.run and arg == "--":
            var rest = ai + 1
            while rest < args.len:
                read(program_args).push(args[rest])
                rest += 1
            break
        if arg == "-o" or arg == "--output":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return Option[BuildOptions].none
            options.output_override = Option[str].some(value = args[ai + 1])
            ai += 2
            continue
        if mode == BuildCommandMode.build and arg == "--clean":
            options.clean_mode = true
            ai += 1
            continue
        if mode == BuildCommandMode.build and arg == "--explain":
            options.explain = true
            ai += 1
            continue
        if arg == "--bundle":
            options.bundle_mode = true
            ai += 1
            continue
        if arg == "--archive":
            options.bundle_mode = true
            options.archive_mode = true
            ai += 1
            continue
        if arg == "--aab" and mode == BuildCommandMode.build:
            options.android_aab = true
            ai += 1
            continue
        if mode == BuildCommandMode.build and arg == "--kind":
            if ai + 1 >= args.len:
                main.eprint_line("missing value for --kind")
                cli_help.print_usage(true)
                return Option[BuildOptions].none
            let kind_name = args[ai + 1]
            if kind_name == "executable" or kind_name == "exe" or kind_name == "bin":
                options.kind = build_driver.BuildKind.executable
                ai += 2
                continue
            if kind_name == "static" or kind_name == "staticlib":
                options.kind = build_driver.BuildKind.kind_static
                ai += 2
                continue
            if kind_name == "shared" or kind_name == "dylib" or kind_name == "dll" or kind_name == "so":
                options.kind = build_driver.BuildKind.kind_shared
                ai += 2
                continue
            var bad_kind = string.String.create()
            defer: bad_kind.release()
            bad_kind.append("unknown build kind ")
            bad_kind.append(kind_name)
            bad_kind.append("; expected executable|static|shared")
            main.eprint_line(bad_kind.as_str())
            cli_help.print_usage(true)
            return Option[BuildOptions].none
        if arg == "--keep-c":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return Option[BuildOptions].none
            options.keep_c_path = Option[str].some(value = args[ai + 1])
            ai += 2
            continue
        if arg == "--cc":
            if ai + 1 >= args.len:
                main.eprint_line("missing value for --cc")
                cli_help.print_usage(true)
                return Option[BuildOptions].none
            options.c_compiler = args[ai + 1]
            ai += 2
            continue
        if arg == "--no-cache":
            options.use_cache = false
            ai += 1
            continue
        if arg == "-I" or arg == "--include-path":
            read(filtered).push(arg)
            if ai + 1 < args.len:
                read(filtered).push(args[ai + 1])
            ai += 2
            continue
        if arg == "--sanitize":
            options.sanitize = true
            options.use_cache = false
            ai += 1
            continue
        if arg == "--debug-guards":
            options.debug_guards = Option[bool].some(value = true)
            ai += 1
            continue
        if arg == "--no-debug-guards":
            options.debug_guards = Option[bool].some(value = false)
            ai += 1
            continue
        # Accepted for CLI compatibility; the Ruby build also ignores it.
        if arg == "--timings":
            ai += 1
            continue
        if arg == "--strict-types":
            options.strict_types = true
            ai += 1
            continue
        if arg == "--permissive-types":
            options.strict_types = false
            ai += 1
            continue
        if arg == "--strict-inference":
            options.strict_inference = true
            ai += 1
            continue
        if arg == "--split":
            options.split = true
            ai += 1
            continue
        if arg == "--single-file":
            options.split = false
            ai += 1
            continue
        if arg == "--shared-runtime" or arg == "--dedup-runtime":
            options.shared_runtime = true
            ai += 1
            continue
        if arg == "--jobs":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return Option[BuildOptions].none
            let digits = args[ai + 1]
            var job_count: ptr_uint = 0
            var digit_index: ptr_uint = 0
            var valid = digits.len > 0
            while digit_index < digits.len:
                let digit = digits.byte_at(digit_index)
                if digit < '0' or digit > '9':
                    valid = false
                    break
                if job_count < 4096:
                    job_count = job_count * 10 + ptr_uint<-(digit - '0')
                digit_index += 1
            if not valid or job_count == 0:
                main.eprint_line("--jobs requires a positive integer")
                return Option[BuildOptions].none
            options.jobs = job_count
            ai += 2
            continue
        if arg == "--verify-ir":
            options.verify_ir = true
            ai += 1
            continue
        if arg == "--freestanding":
            options.freestanding = true
            ai += 1
            continue
        if arg == "--target":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return Option[BuildOptions].none
            let target_name = args[ai + 1]
            if not target_mod.is_known(target_name):
                var message = string.String.create()
                defer: message.release()
                message.append("unknown target ")
                message.append(target_name)
                message.append("; supported: ")
                message.append(target_mod.supported_text())
                main.eprint_line(message.as_str())
                return Option[BuildOptions].none
            options.target = Option[str].some(value = target_name)
            ai += 2
            continue
        if arg == "--linker-script":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return Option[BuildOptions].none
            options.linker_script = Option[str].some(value = args[ai + 1])
            ai += 2
            continue
        if arg == "--locked":
            options.locked_flag = true
            ai += 1
            continue
        if arg == "--frozen":
            options.locked_flag = true
            options.frozen_flag = true
            ai += 1
            continue
        if arg == "--profile":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return Option[BuildOptions].none
            options.profile_name = args[ai + 1]
            if not options.profile_name == "debug" and not options.profile_name == "release":
                var bad_profile = string.String.create()
                defer: bad_profile.release()
                bad_profile.append("unknown profile ")
                bad_profile.append(options.profile_name)
                bad_profile.append("; expected debug|release")
                main.eprint_line(bad_profile.as_str())
                return Option[BuildOptions].none
            options.has_cli_profile = true
            ai += 2
            continue
        if arg == "--platform":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return Option[BuildOptions].none
            match main.parse_platform_name(args[ai + 1]):
                Option.some as plat:
                    options.platform = plat.value
                Option.none:
                    return Option[BuildOptions].none
            options.has_cli_platform = true
            ai += 2
            continue
        if arg.starts_with("-"):
            var unknown_opt = string.String.create()
            defer: unknown_opt.release()
            unknown_opt.append("unknown build option ")
            unknown_opt.append(arg)
            main.eprint_line(unknown_opt.as_str())
            cli_help.print_usage(true)
            return Option[BuildOptions].none
        read(filtered).push(arg)
        ai += 1
    return Option[BuildOptions].some(value = options)


## Build a program (`mtc build`).  Supports both single `.mt` files and package
## directory targets (reads package.toml for the entry point).
public function build_command(args: span[str]) -> int:
    return build_command_impl(args, null)


function load_build_program(
    effective: str,
    roots: span[str],
    platform: resolver.Platform,
    watch_cache: ptr[loader.ModuleCache]?,
    disk_cache: ptr[loader.ModuleCache]?,
    incremental_split: bool,
) -> loader.Program:
    if watch_cache != null:
        return loader.check_program_with_source(
            effective, roots, platform, "", false, watch_cache, null
        )
    if incremental_split:
        return loader.check_program_with_interface_cache(effective, roots, platform, disk_cache)
    return loader.check_program(effective, roots, platform)


## Build with an optional persistent module cache.  The watch command uses the
## cache for parse/analysis reuse; the one-shot command passes null.
function build_command_impl(args: span[str], watch_cache: ptr[loader.ModuleCache]?) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var owned_roots = vec.Vec[string.String].create()
    defer: owned_roots.release()
    var disk_cache = loader.create_module_cache()
    defer: loader.release_module_cache(ref_of(disk_cache))
    var filtered = vec.Vec[str].create()
    defer: filtered.release()
    var program_args = vec.Vec[str].create()
    defer: program_args.release()
    var options = parse_command_options(
        args, BuildCommandMode.build, "build", ref_of(filtered), ref_of(program_args)
    ) else:
        return 1
    analyzer.set_strict_assignability(options.strict_types)
    analyzer.set_strict_inference(options.strict_inference)
    let path = main.parse_source_operand(
        filtered.as_span(),
        ref_of(roots),
        ref_of(owned_roots),
        ref_of(options.platform),
    ) else:
        return 1

    if main.apply_package_resolution(
        path,
        options.locked_flag,
        options.frozen_flag,
        ref_of(roots),
        ref_of(owned_roots),
    ) != 0:
        return 1

    var entry_path_owner = string.String.create()
    defer: entry_path_owner.release()
    var source_root_owner = string.String.create()
    defer: source_root_owner.release()

    # Package manifest discovery: a directory operand uses its own manifest; a
    # source-file operand is a package build only when the manifest's entry is
    # that file (the host's `use_package_build_for?`).
    var package_opt = Option[package_manifest.PackageBuild].none
    var package_abs = loader.absolute_path(path)
    defer: package_abs.release()
    match package_manifest.load_package_for(package_abs.as_str()):
        Result.success as loaded:
            package_opt = loaded.value
        Result.failure as manifest_failure:
            let message = manifest_failure.error.as_str()
            main.eprint_line(message)
            manifest_failure.error.release()
            return 1
    defer: release_package_option(ref_of(package_opt))

    var build_template: Option[str] = Option[str].none
    var build_assets: span[string.String] = span[string.String]()
    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            match pkg.html_template:
                Option.some as template:
                    build_template = Option[str].some(value = template.value.as_str())
                Option.none:
                    pass
            build_assets = pkg.assets.as_span()
        Option.none:
            pass

    var project_name_owner = string.String.create()
    defer: project_name_owner.release()
    match package_opt:
        Option.some as package_ref:
            project_name_owner.append(package_ref.value.name.as_str())
        Option.none:
            let source_base = path_ops.basename(path)
            if source_base.ends_with(".mt"):
                project_name_owner.append(source_base.slice(0, source_base.len - 3))
            else:
                project_name_owner.append(source_base)
    if project_name_owner.len == 0:
        project_name_owner.append("app")

    var output_owner = string.String.create()
    defer: output_owner.release()
    var bundle_root = string.String.create()
    defer: bundle_root.release()
    var clean_target = string.String.create()
    defer: clean_target.release()
    let display_path = path

    let build_output = resolve_build_output(
        path, ref_of(options), package_opt, ref_of(roots), ref_of(entry_path_owner), ref_of(source_root_owner),
        ref_of(output_owner), ref_of(bundle_root), ref_of(clean_target),
    ) else:
        return 1
    let effective = build_output.effective
    if options.android_aab and options.platform != resolver.Platform.android:
        main.eprint_line("error: --aab is supported only for --platform android")
        return 1

    # --clean removes the generated output artifact without compiling.
    if options.clean_mode:
        return run_build_clean(clean_target.as_str(), build_output.clean_target_is_tree)

    let incremental_split = (
        options.split and options.use_cache
        and options.platform != resolver.Platform.wasm
        and options.platform != resolver.Platform.android
    )
    var program = load_build_program(
        effective, roots.as_span(), options.platform, watch_cache, ptr_of(disk_cache),
        incremental_split,
    )
    defer: program.release()

    let error_count = program.diagnostic_error_count()
    if error_count > 0 or (options.strict_types and program.diagnostic_warning_count() > 0):
        let _ = main.print_program_diagnostics(ref_of(program))
    if error_count > 0:
        return 1

    if main.reject_external_root(program):
        return 1

    var unit_plan = if incremental_split:
        compute_unit_cache_plan(program, options, package_opt, true, watch_cache)
    else:
        empty_unit_cache_plan()
    defer: release_unit_cache_plan(ref_of(unit_plan))

    # An unchanged dependency loaded from `.mti` with no persisted unit source
    # (first incremental build after an older compiler, partial cache eviction,
    # or an interrupted build) forces a full reload of the program before
    # lowering so every module body is available to regenerate its unit.
    if unit_plan.missing_interface_unit:
        program.release()
        program = loader.check_program(effective, roots.as_span(), options.platform)
        let full_error_count = program.diagnostic_error_count()
        if full_error_count > 0 or (options.strict_types and program.diagnostic_warning_count() > 0):
            let _ = main.print_program_diagnostics(ref_of(program))
        if full_error_count > 0:
            return 1
        if main.reject_external_root(program):
            return 1
        release_unit_cache_plan(ref_of(unit_plan))
        unit_plan = compute_unit_cache_plan(program, options, package_opt, true, watch_cache)

    let output_dir = path_ops.dirname(output_owner.as_str())
    match fs.create_directories(output_dir):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            var message = string.String.create()
            defer: message.release()
            message.append("error: cannot create output directory ")
            message.append(output_dir)
            message.append(": ")
            message.append(dir_error.message.as_str())
            dir_error.release()
            main.eprint_line(message.as_str())
            return 1
        Result.success:
            pass

    # Binary cache: an unchanged program (same mtc executable, C compiler,
    # configuration, and module sources) reuses the previously built binary.
    # --keep-c always rebuilds so the saved C matches the produced binary.
    # Libraries are not cached (the cache materializes executables and its key
    # does not encode the artifact kind).  Asset staging and the bundle archive
    # are re-run on a hit, as the host's `build_cached` does.
    # The cache stores a single executable; emcc's `.js`/`.wasm`/`.data`
    # sidecars are not cached, so wasm builds always recompile.
    let cache_enabled = options.use_cache and not options.split and options.keep_c_path.is_none() and options.kind == build_driver.BuildKind.executable and options.platform != resolver.Platform.wasm and not native_options_customized(
        options,
        package_opt,
    )
    if cache_enabled and options.platform == resolver.Platform.android:
        if not check_android_signing_for_cache(program, package_opt, project_name_owner.as_str()):
            return 1
    var cache_key = string.String.create()
    defer: cache_key.release()
    if cache_enabled:
        var computed_key = compute_build_cache_key(
            ref_of(program), options, roots.as_span(), package_opt, project_name_owner.as_str(),
            output_owner.as_str(),
        )
        defer: computed_key.release()
        cache_key.append(computed_key.as_str())
        match try_cached_build(
            options, package_opt, output_owner.as_str(), display_path, bundle_root.as_str(), cache_key.as_str()
        ):
            Option.some as status:
                return status.value
            Option.none:
                pass

    var prepared = BuildRun(
        options = options,
        roots = roots.as_span(),
        package_opt = package_opt,
        build_template = build_template,
        build_assets = build_assets,
        project_name = project_name_owner.as_str(),
        output_owner = output_owner.as_str(),
        bundle_root = bundle_root.as_str(),
        display_path = display_path,
        output_dir = output_dir,
        cache_enabled = cache_enabled,
        cache_key = cache_key.as_str(),
        unit_cache = unit_cache_config_for(ref_of(unit_plan)),
        skip_lowering_modules = unit_plan.override_modules.as_span(),
    )
    if watch_cache == null:
        var status = finish_build(program, prepared)
        if status == 2 and unit_plan.enabled:
            # Cache validation found a stale/missing symbol interaction between
            # the hybrid IR and persisted units: reload full sources and rebuild
            # every unit once, repopulating the cache under the same keys.
            program.release()
            program = loader.check_program(effective, roots.as_span(), options.platform)
            let full_error_count = program.diagnostic_error_count()
            if full_error_count > 0 or (options.strict_types and program.diagnostic_warning_count() > 0):
                let _ = main.print_program_diagnostics(ref_of(program))
            if full_error_count > 0:
                return 1
            if main.reject_external_root(program):
                return 1
            release_unit_cache_plan(ref_of(unit_plan))
            unit_plan = compute_unit_cache_plan(program, options, package_opt, false, watch_cache)
            prepared.unit_cache = unit_cache_config_for(ref_of(unit_plan))
            prepared.skip_lowering_modules = unit_plan.override_modules.as_span()
            status = finish_build(program, prepared)
        return status

    # The watch path keeps parse/analysis in this process and forks the
    # lowering/C/link phase.  The child's IR and compiler buffers die with it,
    # while this process retains the ModuleCache for the next edit.
    let _ = terminal.flush_stdout()
    let _ = terminal.flush_stderr()
    let child = libc.fork_process()
    if child < 0:
        main.eprint_line("error: fork failed")
        return 1
    if child == 0:
        var code = finish_build(program, prepared)
        if code == 2 and unit_plan.enabled:
            prepared.unit_cache = unit_cache_config_regenerate(ref_of(unit_plan))
            prepared.skip_lowering_modules = span[string.String]()
            code = finish_build(program, prepared)
        let _ = terminal.flush_stdout()
        let _ = terminal.flush_stderr()
        libc.exit_process(code)
        return code
    var wait_status: int = 0
    let waited = libc.wait_process(child, ptr_of(wait_status), 0)
    if waited < 0:
        main.eprint_line("error: waitpid failed")
        return 1
    if wait_status == 0:
        return 0
    return 1


function android_package_name(
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
) -> string.String:
    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            match pkg.android_package:
                Option.some as value:
                    return string.String.from_str(value.value.as_str())
                Option.none:
                    pass
        Option.none:
            pass
    return android_pack.default_package_name(project_name)


function android_requested_activity(
    package_opt: Option[package_manifest.PackageBuild],
) -> str:
    match package_opt:
        Option.some as package_ref:
            return package_ref.value.android_activity
        Option.none:
            pass
    return "auto"


struct AndroidBuildConfig:
    package_name: string.String
    label: string.String
    version_name: string.String
    abis: vec.Vec[string.String]
    format: string.String
    orientation: string.String
    activity: string.String
    signing: string.String
    keystore: string.String
    key_alias: string.String
    keystore_password_env: string.String
    key_password_env: string.String
    min_sdk: int
    target_sdk: int
    version_code: int


function release_android_string_list(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        unsafe: read(item).release()
        index += 1
    values.release()


function release_android_build_config(config: ref[AndroidBuildConfig]) -> void:
    config.package_name.release()
    config.label.release()
    config.version_name.release()
    release_android_string_list(ref_of(config.abis))
    config.format.release()
    config.orientation.release()
    config.activity.release()
    config.signing.release()
    config.keystore.release()
    config.key_alias.release()
    config.keystore_password_env.release()
    config.key_password_env.release()


function make_android_build_config(
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
    activity: str,
) -> AndroidBuildConfig:
    var config = AndroidBuildConfig(
        package_name = android_pack.default_package_name(project_name),
        label = string.String.from_str(project_name),
        version_name = string.String.from_str("1.0"),
        abis = vec.Vec[string.String].create(),
        format = string.String.from_str("apk"),
        orientation = string.String.from_str("unspecified"),
        activity = string.String.from_str(activity),
        signing = string.String.from_str("debug"),
        keystore = string.String.create(),
        key_alias = string.String.create(),
        keystore_password_env = string.String.create(),
        key_password_env = string.String.create(),
        min_sdk = 28,
        target_sdk = 36,
        version_code = 1,
    )
    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            match pkg.android_package:
                Option.some as value:
                    config.package_name.release()
                    config.package_name = string.String.from_str(value.value.as_str())
                Option.none:
                    pass
            match pkg.android_label:
                Option.some as value:
                    config.label.release()
                    config.label = string.String.from_str(value.value.as_str())
                Option.none:
                    pass
            match pkg.android_version_name:
                Option.some as value:
                    config.version_name.release()
                    config.version_name = string.String.from_str(value.value.as_str())
                Option.none:
                    pass
            var abi_index: ptr_uint = 0
            while abi_index < pkg.android_abis.len():
                let item = pkg.android_abis.get(abi_index) else:
                    break
                config.abis.push(string.String.from_str(unsafe: read(item).as_str()))
                abi_index += 1
            config.format.release()
            config.format = string.String.from_str(pkg.android_format)
            config.orientation.release()
            config.orientation = string.String.from_str(pkg.android_orientation)
            config.signing.release()
            config.signing = string.String.from_str(pkg.android_signing)
            match pkg.android_keystore:
                Option.some as value:
                    config.keystore.release()
                    config.keystore = string.String.from_str(value.value.as_str())
                Option.none:
                    pass
            match pkg.android_key_alias:
                Option.some as value:
                    config.key_alias.release()
                    config.key_alias = string.String.from_str(value.value.as_str())
                Option.none:
                    pass
            match pkg.android_keystore_password_env:
                Option.some as value:
                    config.keystore_password_env.release()
                    config.keystore_password_env = string.String.from_str(value.value.as_str())
                Option.none:
                    pass
            match pkg.android_key_password_env:
                Option.some as value:
                    config.key_password_env.release()
                    config.key_password_env = string.String.from_str(value.value.as_str())
                Option.none:
                    pass
            config.min_sdk = pkg.android_min_sdk
            config.target_sdk = pkg.android_target_sdk
            config.version_code = pkg.android_version_code
        Option.none:
            pass
    if config.abis.len() == 0:
        config.abis.push(string.String.from_str(android_pack.ANDROID_ABI))
    return config


function set_android_config_format(config: ref[AndroidBuildConfig], format: str) -> void:
    read(config).format.release()
    read(config).format = string.String.from_str(format)


function collect_android_permissions(
    program: loader.Program,
    package_opt: Option[package_manifest.PackageBuild],
) -> vec.Vec[string.String]:
    var permissions = vec.Vec[string.String].create()
    var has_internet = false
    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            var index: ptr_uint = 0
            while index < pkg.android_permissions.len():
                let item = pkg.android_permissions.get(index) else:
                    break
                let value = unsafe: read(item)
                if value.as_str().equal("android.permission.INTERNET"):
                    has_internet = true
                permissions.push(string.String.from_str(value.as_str()))
                index += 1
        Option.none:
            pass
    if not has_internet and build_driver.uses_network(program):
        permissions.push(string.String.from_str("android.permission.INTERNET"))
    return permissions


function package_config_from_android(
    config: AndroidBuildConfig,
    permissions: span[string.String],
) -> android_pack.PackageConfig:
    return android_pack.PackageConfig(
        package_name = config.package_name.as_str(),
        label = config.label.as_str(),
        min_sdk = config.min_sdk,
        target_sdk = config.target_sdk,
        version_code = config.version_code,
        version_name = config.version_name.as_str(),
        abis = config.abis.as_span(),
        format = config.format.as_str(),
        orientation = config.orientation.as_str(),
        activity = config.activity.as_str(),
        signing = config.signing.as_str(),
        keystore = config.keystore.as_str(),
        key_alias = config.key_alias.as_str(),
        keystore_password_env = config.keystore_password_env.as_str(),
        key_password_env = config.key_password_env.as_str(),
        permissions = permissions,
    )


function android_package_assets(package_opt: Option[package_manifest.PackageBuild]) -> span[string.String]:
    match package_opt:
        Option.some as package_ref:
            return package_ref.value.assets.as_span()
        Option.none:
            pass
    return span[string.String]()


function android_cache_material(
    program: loader.Program,
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
    output_path: str,
) -> string.String:
    let activity = build_driver.resolve_android_activity(program, android_requested_activity(package_opt))
    var config = make_android_build_config(package_opt, project_name, activity)
    defer: release_android_build_config(ref_of(config))
    set_android_config_format(ref_of(config), if output_path.ends_with(".aab"): "aab" else: "apk")
    var permissions = collect_android_permissions(program, package_opt)
    defer: release_android_string_list(ref_of(permissions))
    let package_config = package_config_from_android(config, permissions.as_span())
    var material = android_pack.package_key_material(package_config, android_package_assets(package_opt))
    match android_pack.ndk_cache_key():
        Result.success as key_payload:
            material.append("ndk:")
            material.append(key_payload.value.as_str())
            material.push_byte(10)
            key_payload.value.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
            material.append("ndk:unavailable\n")
    var abi_index: ptr_uint = 0
    while abi_index < config.abis.len():
        let item = config.abis.get(abi_index) else:
            break
        let abi = unsafe: read(item)
        material.append("ndk_compiler:")
        material.append(abi.as_str())
        material.push_byte(58)
        match android_pack.resolve_ndk_compiler(config.min_sdk, abi.as_str()):
            Result.success as compiler_payload:
                material.append(compiler_payload.value.as_str())
                material.push_byte(10)
                compiler_payload.value.release()
            Result.failure as failure:
                var error = failure.error
                error.release()
                material.append("unavailable\n")
        abi_index += 1
    return material


function check_android_signing_for_cache(
    program: loader.Program,
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
) -> bool:
    let activity = build_driver.resolve_android_activity(
        program, android_requested_activity(package_opt)
    )
    var config = make_android_build_config(package_opt, project_name, activity)
    defer: release_android_build_config(ref_of(config))
    let package_config = package_config_from_android(config, span[string.String]())
    match android_pack.validate_signing(package_config):
        Result.failure as failure:
            var error = failure.error
            defer: error.release()
            var line = string.String.create()
            defer: line.release()
            line.append("error: ")
            line.append(error.as_str())
            main.eprint_line(line.as_str())
            return false
        Result.success:
            return true


function package_android_artifact(
    native_libraries: span[android_pack.NativeLibrary],
    output_path: str,
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
    assets: span[string.String],
    activity: str,
    permissions: span[string.String],
) -> Result[bool, string.String]:
    var config = make_android_build_config(package_opt, project_name, activity)
    defer: release_android_build_config(ref_of(config))
    set_android_config_format(ref_of(config), if output_path.ends_with(".aab"): "aab" else: "apk")
    let package_config = package_config_from_android(config, permissions)
    return android_pack.package_artifact(native_libraries, output_path, package_config, assets)


## Build the final artifact for the selected platform.  Native and WASM builds
## call the build driver directly; Android builds one shared library per
## configured ABI into a temporary directory and packages them into the
## requested `.apk` or `.aab`.
function build_target(
    program: loader.Program,
    ir_program: ir.Program,
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
    output_path: str,
    roots: span[str],
    build_template: Option[str],
    build_assets: span[string.String],
    native_options: build_driver.NativeBuildOptions,
    unit_cache: build_driver.UnitCacheConfig,
    announce_split: bool,
    explain: bool,
) -> Result[string.String, string.String]:
    if options.platform != resolver.Platform.android:
        return build_driver.build(
            program, ir_program, output_path, options.c_compiler, roots, options.sanitize,
            options.profile_name, options.debug_guards, options.kind, options.platform, native_options,
            build_template, build_assets, options.keep_c_path, options.split, options.shared_runtime,
            options.use_cache, options.jobs, announce_split, unit_cache, explain,
        )

    var temp_dir = string.String.create()
    match fs.create_temporary_directory_in_system_temp("mtc_android_build_"):
        Result.failure as failure:
            temp_dir.release()
            return Result[string.String, string.String].failure(
                error = build_driver_error_text("could not create Android build directory", failure.error)
            )
        Result.success as payload:
            temp_dir.release()
            temp_dir = payload.value
    defer: temp_dir.release()
    defer:
        match fs.remove_tree(temp_dir.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass

    var abi_values = vec.Vec[str].create()
    defer: abi_values.release()
    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            var abi_index: ptr_uint = 0
            while abi_index < pkg.android_abis.len():
                let item = pkg.android_abis.get(abi_index) else:
                    break
                abi_values.push(unsafe: read(item).as_str())
                abi_index += 1
        Option.none:
            pass
    if abi_values.len() == 0:
        abi_values.push(android_pack.ANDROID_ABI)

    var library_paths = vec.Vec[string.String].create()
    defer: release_android_string_list(ref_of(library_paths))
    var abi_index: ptr_uint = 0
    while abi_index < abi_values.len():
        let abi_ptr = abi_values.get(abi_index) else:
            break
        let abi = unsafe: read(abi_ptr)
        var file_name = string.String.from_str("libmtapp-")
        file_name.append(abi)
        file_name.append(".so")
        var library_path = path_ops.join(temp_dir.as_str(), file_name.as_str())
        file_name.release()
        library_paths.push(library_path)
        abi_index += 1

    var libraries = vec.Vec[android_pack.NativeLibrary].create()
    defer: libraries.release()
    abi_index = 0
    while abi_index < abi_values.len():
        let abi_ptr = abi_values.get(abi_index) else:
            break
        let abi = unsafe: read(abi_ptr)
        let path_ptr = library_paths.get(abi_index) else:
            break
        let library_path = unsafe: read(path_ptr)
        var per_abi_native = native_options
        per_abi_native.android_abi = abi
        match build_driver.build(
            program, ir_program, library_path.as_str(), options.c_compiler, roots, options.sanitize,
            options.profile_name, options.debug_guards, options.kind, options.platform, per_abi_native,
            build_template, build_assets, options.keep_c_path, options.split, options.shared_runtime,
            options.use_cache, options.jobs, announce_split, unit_cache, explain,
        ):
            Result.failure as failure:
                return Result[string.String, string.String].failure(error = failure.error)
            Result.success as built:
                var ignored_output = built.value
                ignored_output.release()
        libraries.push(android_pack.NativeLibrary(abi = abi, path = library_path.as_str()))
        abi_index += 1

    let activity = build_driver.resolve_android_activity(
        program, android_requested_activity(package_opt)
    )
    var permissions = collect_android_permissions(program, package_opt)
    defer: release_android_string_list(ref_of(permissions))
    match package_android_artifact(
        libraries.as_span(), output_path, package_opt, project_name, build_assets, activity,
        permissions.as_span(),
    ):
        Result.failure as failure:
            return Result[string.String, string.String].failure(error = failure.error)
        Result.success:
            pass
    return Result[string.String, string.String].success(value = string.String.from_str(output_path))


function build_driver_error_text(prefix: str, failure: fs.Error) -> string.String:
    var error = failure
    var message = string.String.from_str(prefix)
    if error.message.len > 0:
        message.append(": ")
        message.append(error.message.as_str())
    error.release()
    return message


function deploy_android_apk(
    apk_path: str,
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
    activity: str,
    program_args: span[str],
) -> int:
    var package_name = android_package_name(package_opt, project_name)
    defer: package_name.release()
    match android_pack.deploy_apk(apk_path, package_name.as_str(), activity, program_args):
        Result.success:
            if not main.cli_is_quiet():
                var line = string.String.create()
                defer: line.release()
                line.append("launched ")
                line.append(package_name.as_str())
                if activity == "native":
                    line.append(" (NativeActivity)")
                else:
                    line.append(" (output in logcat tag ")
                    line.append(android_pack.ANDROID_CONSOLE_TAG)
                    line.append(")")
                main.eprint_line(line.as_str())
            return 0
        Result.failure as failure:
            var error = failure.error
            var line = string.String.create()
            defer: line.release()
            line.append("error: ")
            line.append(error.as_str())
            main.eprint_line(line.as_str())
            error.release()
            return 1


## The post-load half of a build.  The one-shot command calls it directly; the
## watch command calls it in a forked child so lowering/C/link allocations are
## released by process exit.
function finish_build(program: loader.Program, run: BuildRun) -> int:
    var lowering_outcome: lowering.LoweringOutcome
    if run.options.split:
        if run.options.use_cache:
            if run.skip_lowering_modules.len > 0:
                lowering_outcome = driver_mod.lower_checked_with_interfaces_persist_skip(
                    program, run.skip_lowering_modules, run.options.platform
                )
            else:
                lowering_outcome = driver_mod.lower_checked_with_interfaces_persist(
                    program, run.options.platform
                )
        else:
            lowering_outcome = driver_mod.lower_checked_with_interfaces(program, run.options.platform)
    else:
        lowering_outcome = driver_mod.lower_checked_for_platform(program, run.options.platform)
    if lowering_outcome.failed:
        lowering.print_lowering_outcome_failure(lowering_outcome)
        return 1
    let ir_program = lowering_outcome.program
    if run.options.verify_ir:
        match ir_verify.verify(ir_program):
            Option.some as verification_error:
                main.eprint_line(verification_error.value.as_str())
                verification_error.value.release()
                return 1
            Option.none:
                pass

    let native_options = native_build_options(run.options, run.package_opt)
    # Bare-metal/freestanding images may enter through a boot assembly stub and
    # exported `@[link_name]`/`@[export]` symbols without a hosted C `main`.
    if (
        run.options.kind == build_driver.BuildKind.executable
        and not native_options.freestanding
        and main.reject_missing_entrypoint(program, ir_program)
    ):
        return 1
    match build_target(
        program, ir_program, run.options, run.package_opt, run.project_name, run.output_owner, run.roots,
        run.build_template, run.build_assets, native_options, run.unit_cache,
        not main.cli_is_quiet(), run.options.explain,
    ):
        Result.success as built:
            var output = built.value
            defer: output.release()
            if run.cache_enabled:
                build_cache.store(run.cache_key, output.as_str())
            match stage_package_assets(
                run.package_opt, run.output_owner, run.options.bundle_mode, run.options.platform
            ):
                Result.success:
                    pass
                Result.failure as asset_failure:
                    var asset_error = asset_failure.error
                    var message = string.String.create()
                    defer: message.release()
                    message.append("error: ")
                    message.append(asset_error.as_str())
                    asset_error.release()
                    main.eprint_line(message.as_str())
                    return 1
            var archive_owner = string.String.create()
            defer: archive_owner.release()
            if run.options.archive_mode:
                match write_bundle_archive(run.bundle_root, ref_of(archive_owner)):
                    Result.success:
                        pass
                    Result.failure as archive_failure:
                        var archive_error = archive_failure.error
                        var message = string.String.create()
                        defer: message.release()
                        message.append("error: ")
                        message.append(archive_error.as_str())
                        archive_error.release()
                        main.eprint_line(message.as_str())
                        return 1
            if run.options.explain and not run.options.split:
                let binary_cache_state = if run.cache_enabled: "miss" else: "off"
                build_driver.print_single_file_build_plan(run.options.kind, binary_cache_state)
            if not main.cli_is_quiet():
                var built_line = string.String.create()
                defer: built_line.release()
                if run.options.bundle_mode:
                    built_line.append("built ")
                    built_line.append(run.display_path)
                    built_line.append(" -> ")
                    built_line.append(run.output_dir)
                    main.eprint_line(built_line.as_str())
                    built_line.clear()
                    built_line.append("entry executable ")
                    built_line.append(run.output_owner)
                    main.eprint_line(built_line.as_str())
                    if run.options.archive_mode:
                        built_line.clear()
                        built_line.append("archive ")
                        built_line.append(archive_owner.as_str())
                        main.eprint_line(built_line.as_str())
                else:
                    built_line.append("built ")
                    built_line.append(run.display_path)
                    built_line.append(" -> ")
                    built_line.append(run.output_owner)
                    main.eprint_line(built_line.as_str())
                if run.options.keep_c_path.is_some():
                    var saved_path = loader.absolute_path(run.options.keep_c_path.unwrap())
                    built_line.clear()
                    built_line.append("saved C to ")
                    built_line.append(saved_path.as_str())
                    main.eprint_line(built_line.as_str())
                    saved_path.release()
            return 0
        Result.failure as failure:
            var message = failure.error
            if message.as_str() == "__mtc_incremental_retry__":
                message.release()
                return 2
            defer: message.release()
            var line = string.String.create()
            defer: line.release()
            line.append("error: ")
            line.append(message.as_str())
            main.eprint_line(line.as_str())
            return 1


## Print one policy-free status line for the watch cache.  Parse/analysis counts
## are the ModuleCache's verification counters: a leaf edit should move them,
## a no-op save should not re-parse.
function print_watch_cache(cache: ref[loader.ModuleCache]) -> void:
    if main.cli_is_quiet():
        return
    var line = string.String.create()
    defer: line.release()
    line.append_format(f"watch: cache parse=#{cache.parse_count} analysis=#{cache.analysis_count}")
    main.eprint_line(line.as_str())


## Build once through the shared command parser and the persistent cache.  The
## child build is forked inside build_command_impl; this process only parses,
## analyzes, and keeps the cache.
function watch_build_once(build_args: span[str], cache: ref[loader.ModuleCache]) -> bool:
    let status = build_command_impl(build_args, ptr_of(cache))
    loader.drain_retired_regions(ref_of(cache))
    print_watch_cache(cache)
    return status == 0


function watch_remove_file(path: str) -> void:
    match fs.remove(path):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()


function watch_move_debug_sidecar(temporary_output: str, final_output: str) -> void:
    var temp_sidecar = string.String.from_str(temporary_output)
    defer: temp_sidecar.release()
    temp_sidecar.append(".mtdbg.json")
    var final_sidecar = string.String.from_str(final_output)
    defer: final_sidecar.release()
    final_sidecar.append(".mtdbg.json")
    if not fs.is_file(temp_sidecar.as_str()):
        return
    match fs.read_text(temp_sidecar.as_str()):
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            let old_name = path_ops.basename(temporary_output)
            let new_name = path_ops.basename(final_output)
            var old_needle = string.String.create()
            defer: old_needle.release()
            old_needle.append("\"binaryPath\":\"")
            append_json_quoted_fragment(ref_of(old_needle), old_name)
            old_needle.push_byte('"')
            var new_needle = string.String.create()
            defer: new_needle.release()
            new_needle.append("\"binaryPath\":\"")
            append_json_quoted_fragment(ref_of(new_needle), new_name)
            new_needle.push_byte('"')
            var updated = content.replace(old_needle.as_str(), new_needle.as_str())
            defer: updated.release()
            match fs.write_text(final_sidecar.as_str(), updated.as_str()):
                Result.success:
                    pass
                Result.failure as write_failure:
                    var write_error = write_failure.error
                    write_error.release()
        Result.failure as read_failure:
            var read_error = read_failure.error
            read_error.release()
    watch_remove_file(temp_sidecar.as_str())


function append_json_quoted_fragment(buffer: ref[string.String], value: str) -> void:
    var i: ptr_uint = 0
    while i < value.len:
        let b = value.byte_at(i)
        if b == 34:
            buffer.append("\\\"")
        else if b == 92:
            buffer.append("\\\\")
        else if b == 10:
            buffer.append("\\n")
        else if b == 13:
            buffer.append("\\r")
        else if b == 9:
            buffer.append("\\t")
        else:
            buffer.push_byte(b)
        i += 1


## Compile to a sibling temp path and atomically replace the final binary.  A
## user (or `--run`) can therefore never observe a partially written output.
function watch_build_atomic(
    build_args: span[str],
    cache: ref[loader.ModuleCache],
    temporary_output: str,
    final_output: str,
) -> bool:
    watch_remove_file(temporary_output)
    var temp_sidecar = generated_sidecar_path(temporary_output, ".mtdbg.json")
    defer: temp_sidecar.release()
    watch_remove_file(temp_sidecar.as_str())
    var temp_idsig = generated_sidecar_path(temporary_output, ".idsig")
    defer: temp_idsig.release()
    watch_remove_file(temp_idsig.as_str())
    if not watch_build_once(build_args, ref_of(cache)):
        watch_remove_file(temporary_output)
        watch_remove_file(temp_sidecar.as_str())
        watch_remove_file(temp_idsig.as_str())
        return false
    match fs.rename(temporary_output, final_output):
        Result.success:
            watch_move_debug_sidecar(temporary_output, final_output)
            watch_move_binary_sidecar(temporary_output, final_output, ".idsig")
            if not main.cli_is_quiet():
                var line = string.String.create()
                defer: line.release()
                line.append("watch: ready ")
                line.append(final_output)
                main.eprint_line(line.as_str())
            return true
        Result.failure as rename_failure:
            var error = rename_failure.error
            var message = string.String.create()
            defer: message.release()
            message.append("watch: could not replace ")
            message.append(final_output)
            message.append(": ")
            message.append(error.message.as_str())
            error.release()
            main.eprint_line(message.as_str())
            watch_remove_file(temporary_output)
            watch_remove_file(temp_sidecar.as_str())
            watch_remove_file(temp_idsig.as_str())
            return false


struct WatchChild:
    handle: process.ChildProcess
    active: bool
    stdout_open: bool
    stderr_open: bool


function watch_child_empty() -> WatchChild:
    return WatchChild(
        handle = process.ChildProcess(pid = 0, stdin_fd = -1, stdout_fd = -1, stderr_fd = -1),
        active = false,
        stdout_open = false,
        stderr_open = false,
    )


function watch_child_spawn(output_path: str, child: ref[WatchChild]) -> void:
    var command = vec.Vec[str].create()
    defer: command.release()
    var resolved = loader.absolute_path(output_path)
    defer: resolved.release()
    command.push(resolved.as_str())
    match process.spawn(command.as_span()):
        Result.success as payload:
            var spawned_process = payload.value
            let _ = spawned_process.close_stdin()
            read(child).handle = spawned_process
            read(child).active = true
            read(child).stdout_open = true
            read(child).stderr_open = true
        Result.failure as failure:
            var error = failure.error
            error.release()
            if not main.cli_is_quiet():
                main.eprint_line("watch: could not launch program")


function watch_child_drain(child: ref[WatchChild]) -> void:
    if read(child).stdout_open:
        var keep_stdout = true
        while keep_stdout:
            var handle = read(child).handle
            match handle.read_stdout(0):
                Result.success as payload:
                    var read_result = payload.value
                    let ready = read_result.ready
                    let closed = read_result.closed
                    if read_result.data.len > 0:
                        let view = unsafe: str(data = ptr[char]<-read_result.data.data, len = read_result.data.len)
                        let _ = terminal.write_stdout(view)
                        let _ = terminal.flush_stdout()
                    read_result.release()
                    if closed:
                        read(child).stdout_open = false
                        let _ = handle.close_stdout()
                        read(child).handle = handle
                        keep_stdout = false
                    else:
                        read(child).handle = handle
                        if not ready:
                            keep_stdout = false
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    read(child).stdout_open = false
                    let _ = handle.close_stdout()
                    read(child).handle = handle
                    keep_stdout = false
    if read(child).stderr_open:
        var keep_stderr = true
        while keep_stderr:
            var handle = read(child).handle
            match handle.read_stderr(0):
                Result.success as payload:
                    var read_result = payload.value
                    let ready = read_result.ready
                    let closed = read_result.closed
                    if read_result.data.len > 0:
                        let view = unsafe: str(data = ptr[char]<-read_result.data.data, len = read_result.data.len)
                        let _ = terminal.write_stderr(view)
                        let _ = terminal.flush_stderr()
                    read_result.release()
                    if closed:
                        read(child).stderr_open = false
                        let _ = handle.close_stderr()
                        read(child).handle = handle
                        keep_stderr = false
                    else:
                        read(child).handle = handle
                        if not ready:
                            keep_stderr = false
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    read(child).stderr_open = false
                    let _ = handle.close_stderr()
                    read(child).handle = handle
                    keep_stderr = false


function watch_child_reap_if_exited(child: ref[WatchChild]) -> void:
    if not read(child).active:
        return
    watch_child_drain(child)
    var handle = read(child).handle
    var exited = false
    match handle.try_wait():
        Result.success as payload:
            match payload.value:
                Option.some:
                    exited = true
                Option.none:
                    pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    read(child).handle = handle
    if not exited:
        return
    watch_child_drain(child)
    var finished = read(child).handle
    finished.release()
    read(child).handle = finished
    read(child).active = false
    read(child).stdout_open = false
    read(child).stderr_open = false


function watch_child_stop(child: ref[WatchChild]) -> void:
    if not read(child).active:
        return
    watch_child_drain(child)
    var handle = read(child).handle
    if handle.pid > 0:
        let _ = handle.kill(15)
    read(child).handle = handle
    var exited = false
    var waited: ptr_uint = 0
    while waited < 2000:
        handle = read(child).handle
        var got_exit = false
        match handle.try_wait():
            Result.success as payload:
                match payload.value:
                    Option.some:
                        got_exit = true
                        exited = true
                    Option.none:
                        pass
            Result.failure as failure:
                var error = failure.error
                error.release()
                got_exit = true
                exited = true
        read(child).handle = handle
        if got_exit:
            break
        watch_child_drain(child)
        let _ = time.sleep_milliseconds(10)
        waited += 10
    if not exited:
        handle = read(child).handle
        if handle.pid > 0:
            let _ = handle.kill(9)
        match handle.wait():
            Result.success as status:
                var ignored_status = status.value
                let _ = ignored_status
            Result.failure as failure:
                var error = failure.error
                error.release()
        read(child).handle = handle
    watch_child_drain(child)
    var finished = read(child).handle
    finished.release()
    read(child).handle = finished
    read(child).active = false
    read(child).stdout_open = false
    read(child).stderr_open = false


function release_watch_asset_paths(paths: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 0
    while i < paths.len():
        let entry = paths.get(i) else:
            break
        unsafe: read(entry).release()
        i += 1
    paths.release()


function load_watch_asset_paths(source: str, paths: ref[vec.Vec[string.String]]) -> void:
    var source_abs = loader.absolute_path(source)
    defer: source_abs.release()
    match package_manifest.load_package_for(source_abs.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_payload:
                    var package = package_payload.value
                    defer: package.release()
                    var ai: ptr_uint = 0
                    while ai < package.assets.len():
                        let asset = package.assets.get(ai) else:
                            break
                        paths.push(string.String.from_str(unsafe: read(asset).as_str()))
                        ai += 1
                Option.none:
                    pass
        Result.failure as failure:
            failure.error.release()


function watch_arg_value(build_args: ref[vec.Vec[str]], flag: str) -> Option[str]:
    var found: Option[str] = Option[str].none
    var i: ptr_uint = 1
    while i < build_args.len():
        let arg_ptr = build_args.get(i) else:
            break
        let arg = unsafe: read(arg_ptr)
        if arg.equal(flag) and i + 1 < build_args.len():
            let value_ptr = build_args.get(i + 1) else:
                break
            found = Option[str].some(value = unsafe: read(value_ptr))
            i += 2
            continue
        i += 1
    return found


function watch_platform_for(source: str, build_args: ref[vec.Vec[str]]) -> resolver.Platform:
    var platform = resolver.Platform.linux
    var source_abs = loader.absolute_path(source)
    defer: source_abs.release()
    match package_manifest.load_package_for(source_abs.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_payload:
                    var package = package_payload.value
                    defer: package.release()
                    match main.parse_platform_name(package.platform):
                        Option.some as parsed:
                            platform = parsed.value
                        Option.none:
                            pass
                Option.none:
                    pass
        Result.failure as failure:
            failure.error.release()
    match watch_arg_value(build_args, "--platform"):
        Option.some as value:
            match main.parse_platform_name(value.value):
                Option.some as parsed:
                    platform = parsed.value
                Option.none:
                    pass
        Option.none:
            pass
    return platform


function watch_temp_output_path(final_output: str, platform: resolver.Platform) -> string.String:
    if platform == resolver.Platform.android and final_output.ends_with(".apk"):
        var result = string.String.from_str(final_output.slice(0, final_output.len - 4))
        result.append(".watch-tmp.apk")
        return result
    if platform == resolver.Platform.android and final_output.ends_with(".aab"):
        var result = string.String.from_str(final_output.slice(0, final_output.len - 4))
        result.append(".watch-tmp.aab")
        return result
    if platform == resolver.Platform.wasm and final_output.ends_with(".html"):
        var result = string.String.from_str(final_output.slice(0, final_output.len - 5))
        result.append(".watch-tmp.html")
        return result
    var result = string.String.from_str(final_output)
    result.append(".watch-tmp")
    return result


function watch_has_flag(build_args: ref[vec.Vec[str]], flag: str) -> bool:
    var index: ptr_uint = 1
    while index < build_args.len():
        let arg_ptr = build_args.get(index) else:
            break
        if unsafe: read(arg_ptr).equal(flag):
            return true
        index += 1
    return false


function watch_android_default_format(source: str, build_args: ref[vec.Vec[str]]) -> str:
    if watch_has_flag(build_args, "--aab"):
        return "aab"
    var source_abs = loader.absolute_path(source)
    defer: source_abs.release()
    match package_manifest.load_package_for(source_abs.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_payload:
                    var package = package_payload.value
                    defer: package.release()
                    return package.android_format
                Option.none:
                    pass
        Result.failure as failure:
            failure.error.release()
    return "apk"


function watch_default_output_path(source: str, build_args: ref[vec.Vec[str]]) -> string.String:
    var source_abs = loader.absolute_path(source)
    defer: source_abs.release()
    let profile_override = watch_arg_value(build_args, "--profile")
    let platform_override = watch_arg_value(build_args, "--platform")
    match package_manifest.load_package_for(source_abs.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_payload:
                    var package = package_payload.value
                    defer: package.release()
                    var profile: str = package.profile
                    var platform: str = package.platform
                    match profile_override:
                        Option.some as value:
                            profile = value.value
                        Option.none:
                            pass
                    match platform_override:
                        Option.some as value:
                            platform = value.value
                        Option.none:
                            pass
                    match package.output_path:
                        Option.some as configured:
                            return string.String.from_str(configured.value.as_str())
                        Option.none:
                            pass
                    var computed = path_ops.join(package.root_dir.as_str(), "build/bin")
                    defer: computed.release()
                    var with_platform = path_ops.join(computed.as_str(), platform)
                    defer: with_platform.release()
                    var with_profile = path_ops.join(with_platform.as_str(), profile)
                    defer: with_profile.release()
                    var with_name = path_ops.join(with_profile.as_str(), package.name.as_str())
                    defer: with_name.release()
                    var result = string.String.from_str(with_name.as_str())
                    if platform == "windows":
                        result.append(".exe")
                    else if platform == "wasm":
                        result.append(".html")
                    else if platform == "android":
                        if package.android_format == "aab" or watch_has_flag(build_args, "--aab"):
                            result.append(".aab")
                        else:
                            result.append(".apk")
                    return result
                Option.none:
                    pass
        Result.failure as failure:
            failure.error.release()
    let base = path_ops.basename(source_abs.as_str())
    let stem = path_ops.stem(base)
    var build_dir = path_ops.join(path_ops.dirname(source_abs.as_str()), "build")
    defer: build_dir.release()
    var result = path_ops.join(build_dir.as_str(), stem)
    var android_format = if watch_has_flag(build_args, "--aab"): "aab" else: "apk"
    result.append(artifact_extension(watch_platform_for(source, build_args), android_format))
    return result


function watch_add_root(roots: ref[vec.Vec[string.String]], value: str) -> void:
    if value.len == 0:
        return
    if not watch_cli.watch_roots_has(roots, value):
        roots.push(string.String.from_str(value))


function watch_prepare_roots(
    source: str,
    build_args: ref[vec.Vec[str]],
    roots: ref[vec.Vec[string.String]],
) -> void:
    var source_abs = loader.absolute_path(source)
    defer: source_abs.release()
    if fs.is_directory(source_abs.as_str()):
        watch_add_root(roots, source_abs.as_str())
    else:
        watch_add_root(roots, path_ops.dirname(source_abs.as_str()))
    match package_manifest.load_package_for(source_abs.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_payload:
                    var package = package_payload.value
                    defer: package.release()
                    watch_add_root(roots, package.root_dir.as_str())
                    watch_add_root(roots, package.source_root.as_str())
                Option.none:
                    pass
        Result.failure as failure:
            failure.error.release()
    var bi: ptr_uint = 1
    while bi < build_args.len():
        let arg_ptr = build_args.get(bi) else:
            break
        let arg = unsafe: read(arg_ptr)
        if (arg == "-I" or arg == "--include-path") and bi + 1 < build_args.len():
            let value_ptr = build_args.get(bi + 1) else:
                break
            watch_add_root(roots, unsafe: read(value_ptr))
            bi += 2
            continue
        bi += 1


function watch_cleanup_temp(temporary_output: str) -> void:
    watch_remove_file(temporary_output)
    var temp_debug = generated_sidecar_path(temporary_output, ".mtdbg.json")
    defer: temp_debug.release()
    watch_remove_file(temp_debug.as_str())
    var temp_idsig = generated_sidecar_path(temporary_output, ".idsig")
    defer: temp_idsig.release()
    watch_remove_file(temp_idsig.as_str())


function watch_move_binary_sidecar(
    temporary_output: str,
    final_output: str,
    suffix: str,
) -> void:
    var temp_sidecar = generated_sidecar_path(temporary_output, suffix)
    defer: temp_sidecar.release()
    if not fs.is_file(temp_sidecar.as_str()):
        return
    var final_sidecar = generated_sidecar_path(final_output, suffix)
    defer: final_sidecar.release()
    if fs.exists(final_sidecar.as_str()):
        match fs.remove(final_sidecar.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
    match fs.rename(temp_sidecar.as_str(), final_sidecar.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


## `mtc watch [PATH] [--run [--restart]] [--interval MS] [BUILD OPTIONS]`.
## Without PATH, a package root defaults to `.`.  `--run` supervises the
## rebuilt program and streams its output; `--run --restart` stops and reaps
## the managed child before starting the new binary.  A failed rebuild leaves
## the previous child running.  Default outputs and debug metadata live under
## `build/` for raw sources and use the package build path for packages.
public function watch_command(args: span[str]) -> int:
    var start: ptr_uint = 0
    if args.len > 0 and args[0] == "watch":
        start = 1

    var source = string.String.create()
    defer: source.release()
    var build_args = vec.Vec[str].create()
    defer: build_args.release()
    build_args.push("build")
    var interval_ms: ptr_uint = 500
    var run_after_build = false
    var restart_mode = false
    var i: ptr_uint = start
    while i < args.len:
        let arg = args[i]
        if arg == "--interval":
            if i + 1 >= args.len:
                main.eprint_line("missing value for --interval")
                return 1
            let parsed = parse_mod.parse_int(args[i + 1], 10)
            if parsed <= 0:
                main.eprint_line("--interval must be a positive number of milliseconds")
                return 1
            interval_ms = ptr_uint<-parsed
            i += 2
            continue
        if arg == "--run":
            run_after_build = true
            i += 1
            continue
        if arg == "--restart":
            restart_mode = true
            i += 1
            continue
        if arg == "--shared":
            build_args.push("--kind")
            build_args.push("shared")
            i += 1
            continue
        if (
            arg == "-I" or arg == "--include-path"
            or arg == "-o" or arg == "--output"
            or arg == "--cc" or arg == "--profile"
            or arg == "--platform" or arg == "--keep-c" or arg == "--jobs"
            or arg == "--target" or arg == "--linker-script"
        ) and i + 1 < args.len:
            build_args.push(arg)
            build_args.push(args[i + 1])
            i += 2
            continue
        if not arg.starts_with("-") and source.len() == 0:
            source.append(arg)
        build_args.push(arg)
        i += 1
    if source.len() == 0:
        if fs.is_file("package.toml"):
            source.append(".")
            build_args.push(".")
        else:
            cli_help.print_command_help("watch", true)
            return 1
    if restart_mode and not run_after_build:
        main.eprint_line("watch: --restart requires --run")
        return 1
    let watch_platform_value = watch_platform_for(source.as_str(), ref_of(build_args))
    if run_after_build and watch_platform_value == resolver.Platform.android:
        main.eprint_line("watch: --run is not supported for android builds; use mtc run --platform android")
        return 1

    var output = string.String.create()
    defer: output.release()
    var has_output = false
    var bi: ptr_uint = 1
    while bi < build_args.len():
        let arg_ptr = build_args.get(bi) else:
            break
        let arg = unsafe: read(arg_ptr)
        if (arg == "-o" or arg == "--output") and bi + 1 < build_args.len():
            let value_ptr = build_args.get(bi + 1) else:
                break
            output.append(unsafe: read(value_ptr))
            has_output = true
            bi += 2
            continue
        bi += 1
    if not has_output:
        var default_output = watch_default_output_path(source.as_str(), ref_of(build_args))
        defer: default_output.release()
        output.append(default_output.as_str())
    if watch_platform_value == resolver.Platform.android:
        let android_format = watch_android_default_format(source.as_str(), ref_of(build_args))
        match normalize_android_output_path(
            ref_of(output), android_format, watch_has_flag(ref_of(build_args), "--aab")
        ):
            Result.failure as failure:
                main.eprint_line(failure.error.as_str())
                failure.error.release()
                return 1
            Result.success:
                pass
    else if watch_platform_value == resolver.Platform.wasm:
        match normalize_wasm_output_path(ref_of(output)):
            Result.failure as failure:
                main.eprint_line(failure.error.as_str())
                failure.error.release()
                return 1
            Result.success:
                pass
    if not has_output:
        build_args.push("-o")
        build_args.push(output.as_str())

    var temp_output = watch_temp_output_path(output.as_str(), watch_platform_value)
    defer: temp_output.release()

    # Clone the build arguments with the output redirected to the temp path.
    # The child builds there; the parent renames atomically on success.
    var atomic_args = vec.Vec[str].create()
    defer: atomic_args.release()
    bi = 0
    while bi < build_args.len():
        let arg_ptr = build_args.get(bi) else:
            break
        let arg = unsafe: read(arg_ptr)
        atomic_args.push(arg)
        if (arg == "-o" or arg == "--output") and bi + 1 < build_args.len():
            atomic_args.push(temp_output.as_str())
            bi += 2
            continue
        bi += 1

    var roots = vec.Vec[string.String].create()
    defer:
        var ri: ptr_uint = 0
        while ri < roots.len():
            let root_ptr = roots.get(ri) else:
                break
            unsafe: read(root_ptr).release()
            ri += 1
        roots.release()
    watch_prepare_roots(source.as_str(), ref_of(build_args), ref_of(roots))

    var asset_paths = vec.Vec[string.String].create()
    defer: release_watch_asset_paths(ref_of(asset_paths))
    load_watch_asset_paths(source.as_str(), ref_of(asset_paths))

    var cache = loader.create_module_cache()
    defer: loader.release_module_cache(ref_of(cache))

    watch_stop_requested = false
    let _ = signal(2, watch_handle_signal)
    let _ = signal(15, watch_handle_signal)

    # Snapshot before the first build so an edit made while the first child is
    # starting or running is observed.
    var files = vec.Vec[watch_cli.WatchFile].create()
    defer: watch_cli.watch_file_release(ref_of(files))
    watch_cli.collect_watch_files(ref_of(roots), ref_of(files))
    watch_cli.collect_watch_assets(ref_of(asset_paths), ref_of(files))

    var child = watch_child_empty()
    defer: watch_child_stop(ref_of(child))
    var pending_run = false

    var stabilizing = true
    var first_build_ok = false
    var first = true
    while stabilizing and not watch_stop_requested:
        if not first and not main.cli_is_quiet():
            main.eprint_line("source changed during rebuild; rebuilding")
        first = false
        first_build_ok = watch_build_atomic(
            atomic_args.as_span(), ref_of(cache), temp_output.as_str(), output.as_str()
        )
        var after = vec.Vec[watch_cli.WatchFile].create()
        watch_cli.collect_watch_files(ref_of(roots), ref_of(after))
        watch_cli.collect_watch_assets(ref_of(asset_paths), ref_of(after))
        stabilizing = watch_cli.snapshots_differ(ref_of(files), ref_of(after))
        watch_cli.watch_file_release(ref_of(files))
        files = after
    if watch_stop_requested:
        watch_cleanup_temp(temp_output.as_str())
        return 0
    if first_build_ok and run_after_build:
        watch_child_spawn(output.as_str(), ref_of(child))

    if not main.cli_is_quiet():
        var status_line = string.String.create()
        defer: status_line.release()
        status_line.append_format(
            f"watching #{files.len()} source/asset file(s); interval #{interval_ms} ms; output "
        )
        status_line.append(output.as_str())
        main.eprint_line(status_line.as_str())

    var next_poll_ms = format_cli.monotonic_ms() + double<-interval_ms
    while true:
        if watch_stop_requested:
            break
        watch_child_reap_if_exited(ref_of(child))
        if run_after_build and pending_run and not child.active:
            pending_run = false
            watch_child_spawn(output.as_str(), ref_of(child))
        let now_ms = format_cli.monotonic_ms()
        if now_ms >= next_poll_ms:
            next_poll_ms = now_ms + double<-interval_ms
            var fresh = vec.Vec[watch_cli.WatchFile].create()
            watch_cli.collect_watch_files(ref_of(roots), ref_of(fresh))
            watch_cli.collect_watch_assets(ref_of(asset_paths), ref_of(fresh))
            if watch_cli.snapshots_differ(ref_of(files), ref_of(fresh)):
                watch_cli.watch_file_release(ref_of(files))
                files = fresh
                var changed = true
                var stable_ok = false
                var announced = false
                while changed and not watch_stop_requested:
                    if not main.cli_is_quiet():
                        if announced:
                            main.eprint_line("source changed during rebuild; rebuilding")
                        else:
                            main.eprint_line("change detected; rebuilding")
                    announced = true
                    stable_ok = watch_build_atomic(
                        atomic_args.as_span(), ref_of(cache), temp_output.as_str(), output.as_str()
                    )
                    var after = vec.Vec[watch_cli.WatchFile].create()
                    watch_cli.collect_watch_files(ref_of(roots), ref_of(after))
                    watch_cli.collect_watch_assets(ref_of(asset_paths), ref_of(after))
                    changed = watch_cli.snapshots_differ(ref_of(files), ref_of(after))
                    watch_cli.watch_file_release(ref_of(files))
                    files = after
                if stable_ok and run_after_build and not watch_stop_requested:
                    if restart_mode:
                        watch_child_stop(ref_of(child))
                        watch_child_spawn(output.as_str(), ref_of(child))
                    else if child.active:
                        pending_run = true
                    else:
                        watch_child_spawn(output.as_str(), ref_of(child))
            else:
                watch_cli.watch_file_release(ref_of(fresh))
        let _ = time.sleep_milliseconds(10)
    watch_child_stop(ref_of(child))
    watch_cleanup_temp(temp_output.as_str())
    return 0


## Release the optional package manifest (its owned strings) at scope exit.
function release_package_option(option: ref[Option[package_manifest.PackageBuild]]) -> void:
    match read(option):
        Option.some as package:
            package.value.release()
        Option.none:
            pass


## The host's bundle path rules (`Build#initialize`): `-o` or the manifest
## output is the bundle root; otherwise `build/dist/<platform>/<profile>/<name>`.
## The entry executable is `<bundle_root>/<name><extension>`.
function resolve_bundle_paths(
    package: package_manifest.PackageBuild,
    output_override: Option[str],
    platform: resolver.Platform,
    profile_name: str,
    bundle_root: ref[string.String],
    entry_output: ref[string.String],
) -> void:
    match output_override:
        Option.some as explicit_root:
            bundle_root.append(explicit_root.value)
        Option.none:
            match package.output_path:
                Option.some as manifest_output:
                    bundle_root.append(manifest_output.value.as_str())
                Option.none:
                    var computed = path_ops.join(package.root_dir.as_str(), "build/dist")
                    defer: computed.release()
                    var with_platform = path_ops.join(computed.as_str(), main.platform_label(platform))
                    defer: with_platform.release()
                    var with_profile = path_ops.join(with_platform.as_str(), profile_name)
                    defer: with_profile.release()
                    var with_name = path_ops.join(with_profile.as_str(), package.name.as_str())
                    defer: with_name.release()
                    bundle_root.append(with_name.as_str())
    entry_output.append(bundle_root.as_str())
    entry_output.push_byte('/')
    entry_output.append(package.name.as_str())
    if platform == resolver.Platform.windows:
        entry_output.append(".exe")


function android_default_format(
    package_opt: Option[package_manifest.PackageBuild],
    cli_aab: bool,
) -> str:
    if cli_aab:
        return "aab"
    match package_opt:
        Option.some as package_ref:
            return package_ref.value.android_format
        Option.none:
            pass
    return "apk"


## The host's `Build#artifact_extension`: `.html` for wasm, `.apk`/`.aab` for
## android, `.exe` for windows.
function artifact_extension(platform: resolver.Platform, android_format: str) -> str:
    if platform == resolver.Platform.wasm:
        return ".html"
    if platform == resolver.Platform.android:
        if android_format == "aab":
            return ".aab"
        return ".apk"
    if platform == resolver.Platform.windows:
        return ".exe"
    return ""


## Normalize an android output path: `.apk`/`.aab` is required, an
## extensionless path gets the default format extension, any other extension
## is rejected.  `--aab` conflicts with an explicit `.apk` output path.
function normalize_android_output_path(
    path: ref[string.String],
    default_format: str,
    cli_aab: bool,
) -> Result[bool, string.String]:
    if read(path).ends_with(".apk"):
        if cli_aab:
            var conflict = string.String.from_str("android output path conflicts with --aab: ")
            conflict.append(read(path).as_str())
            return Result[bool, string.String].failure(error = conflict)
        return Result[bool, string.String].success(value = true)
    if read(path).ends_with(".aab"):
        return Result[bool, string.String].success(value = true)
    match path_ops.extension(read(path).as_str()):
        Option.some:
            var message = string.String.from_str(
                "android output path must end with .apk or .aab or omit the extension: "
            )
            message.append(read(path).as_str())
            return Result[bool, string.String].failure(error = message)
        Option.none:
            if default_format == "aab":
                read(path).append(".aab")
            else:
                read(path).append(".apk")
            return Result[bool, string.String].success(value = true)


## The host's `normalize_output_path` for a wasm target: `.html` is required,
## an extensionless path gets `.html`, any other extension is rejected.
function normalize_wasm_output_path(path: ref[string.String]) -> Result[bool, string.String]:
    if read(path).ends_with(".html"):
        return Result[bool, string.String].success(value = true)

    match path_ops.extension(read(path).as_str()):
        Option.some:
            var message = string.String.from_str("wasm output path must end with .html or omit the extension: ")
            message.append(read(path).as_str())
            return Result[bool, string.String].failure(error = message)
        Option.none:
            read(path).append(".html")
            return Result[bool, string.String].success(value = true)


## Stage the bundle's assets and, for `--archive`, its tarball.  The host's
## `Build.build` re-stages on a cache hit; `build` and `run` share this step.
function stage_run_bundle(
    package_opt: Option[package_manifest.PackageBuild],
    output_path: str,
    bundle_root: str,
    bundle_mode: bool,
    archive_mode: bool,
    platform: resolver.Platform,
) -> Result[bool, string.String]:
    if not bundle_mode:
        return Result[bool, string.String].success(value = true)

    match stage_package_assets(package_opt, output_path, true, platform):
        Result.failure as asset_failure:
            return Result[bool, string.String].failure(error = asset_failure.error)
        Result.success:
            pass

    if archive_mode:
        var archive_owner = string.String.create()
        defer: archive_owner.release()
        match write_bundle_archive(bundle_root, ref_of(archive_owner)):
            Result.failure as archive_failure:
                return Result[bool, string.String].failure(error = archive_failure.error)
            Result.success:
                pass

    return Result[bool, string.String].success(value = true)


function platform_from_manifest(label: str) -> resolver.Platform:
    if label == "windows":
        return resolver.Platform.windows
    if label == "wasm":
        return resolver.Platform.wasm
    if label == "android":
        return resolver.Platform.android
    return resolver.Platform.linux


function path_is_within(path: str, root: str) -> bool:
    if path.equal(root):
        return true
    if path.len <= root.len:
        return false
    if not path.slice(0, root.len).equal(root):
        return false
    return path.byte_at(root.len) == '/'


## Stage a package's `build.assets` beside the executable: packed into
## `assets.mtpack` in bundle mode, copied as-is otherwise (the host's
## `stage_runtime_assets`).
function stage_package_assets(
    option: Option[package_manifest.PackageBuild],
    output_path: str,
    bundle_mode: bool,
    platform: resolver.Platform,
) -> Result[bool, string.String]:
    # The host's `runtime_asset_mappings_for` is empty for wasm; emcc's
    # `--preload-file` packs the assets into the output `.data` instead.
    # Android assets are packed into the APK by the Android packager.
    if platform == resolver.Platform.wasm or platform == resolver.Platform.android:
        return Result[bool, string.String].success(value = true)

    match option:
        Option.none:
            return Result[bool, string.String].success(value = true)
        Option.some as package_ref:
            let package = package_ref.value
            if package.assets.len() == 0:
                return Result[bool, string.String].success(value = true)
            let output_dir = path_ops.dirname(output_path)
            if bundle_mode:
                var pack_path = path_ops.join(output_dir, "assets.mtpack")
                defer: pack_path.release()
                return asset_pack.write(pack_path.as_str(), package.assets.as_span())

            var i: ptr_uint = 0
            while i < package.assets.len():
                let asset_ptr = package.assets.get(i) else:
                    break
                let asset = unsafe: read(asset_ptr).as_str()
                var staged = path_ops.join(output_dir, path_ops.basename(asset))
                if staged.as_str().equal(asset):
                    staged.release()
                    i += 1
                    continue
                if fs.is_directory(asset) and path_is_within(staged.as_str(), asset):
                    var message = string.String.from_str("native runtime asset output would be written inside build.assets source tree: ")
                    message.append(staged.as_str())
                    staged.release()
                    return Result[bool, string.String].failure(error = message)
                if fs.exists(staged.as_str()):
                    match fs.remove_tree(staged.as_str()):
                        Result.failure as remove_failure:
                            var remove_error = remove_failure.error
                            let message = string.String.from_str(remove_error.message.as_str())
                            remove_error.release()
                            staged.release()
                            return Result[bool, string.String].failure(error = message)
                        Result.success:
                            pass
                match fs.copy_entry(asset, staged.as_str()):
                    Result.failure as copy_failure:
                        var copy_error = copy_failure.error
                        let message = string.String.from_str(copy_error.message.as_str())
                        copy_error.release()
                        staged.release()
                        return Result[bool, string.String].failure(error = message)
                    Result.success:
                        pass
                staged.release()
                i += 1
            return Result[bool, string.String].success(value = true)


## Write `<bundle_root>.tar.gz` (the host's `write_bundle_archive`).
function write_bundle_archive(bundle_root: str, archive_owner: ref[string.String]) -> Result[bool, string.String]:
    read(archive_owner).append(bundle_root)
    read(archive_owner).append(".tar.gz")
    match tar.archive_directory_gzip(bundle_root, path_ops.basename(bundle_root), true):
        Result.success as archive_payload:
            var data = archive_payload.value
            defer: data.release()
            match fs.write_bytes(read(archive_owner).as_str(), data.as_span()):
                Result.failure as write_failure:
                    var write_error = write_failure.error
                    var message = string.String.from_str("could not write archive: ")
                    message.append(write_error.message.as_str())
                    write_error.release()
                    return Result[bool, string.String].failure(error = message)
                Result.success:
                    return Result[bool, string.String].success(value = true)
        Result.failure as archive_failure:
            var archive_error = archive_failure.error
            let message = string.String.from_str(archive_error.message.as_str())
            archive_error.release()
            return Result[bool, string.String].failure(error = message)


## The resolved build destination: the effective source and what `--clean`
## removes.  The string owners stay in the caller.
struct BuildOutput:
    effective: str
    clean_target_is_tree: bool


## Resolve the effective source and the build/bundle/clean destinations.  A
## package manifest may override the CLI profile/platform and contribute the
## source root, so `options` is mutated through its ref.  Prints the same
## diagnostics as the former inline block and returns none on failure.
function resolve_build_output(
    path: str,
    options: ref[BuildOptions],
    package_opt: Option[package_manifest.PackageBuild],
    roots: ref[vec.Vec[str]],
    entry_path_owner: ref[string.String],
    source_root_owner: ref[string.String],
    output_owner: ref[string.String],
    bundle_root: ref[string.String],
    clean_target: ref[string.String],
) -> Option[BuildOutput]:
    var effective: str = ""
    var clean_target_is_tree = false

    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            if (
                pkg.kind == package_manifest.PackageKind.library
                and read(options).kind == build_driver.BuildKind.executable
            ):
                var message = string.String.create()
                defer: message.release()
                message.append("cannot build library package ")
                message.append(pkg.name.as_str())
                message.append(" as an executable")
                main.eprint_line(message.as_str())
                return Option[BuildOutput].none
            match pkg.source_path:
                Option.some as declared_source:
                    effective = declared_source.value.as_str()
                Option.none:
                    var message = string.String.create()
                    defer: message.release()
                    message.append("application package ")
                    message.append(pkg.name.as_str())
                    message.append(" has no build entry; set build.entry or create src/main.mt")
                    main.eprint_line(message.as_str())
                    return Option[BuildOutput].none
            read(roots).push(pkg.source_root.as_str())
            if not read(options).has_cli_profile:
                read(options).profile_name = pkg.profile
            if not read(options).has_cli_platform:
                read(options).platform = platform_from_manifest(pkg.platform)
            let extension = artifact_extension(
                read(options).platform,
                android_default_format(package_opt, read(options).android_aab),
            )
            if read(options).bundle_mode:
                if (
                    read(options).platform == resolver.Platform.wasm
                    or read(options).platform == resolver.Platform.android
                ):
                    main.eprint_line("bundle mode is supported only for native package builds")
                    return Option[BuildOutput].none
                resolve_bundle_paths(
                    pkg, read(options).output_override, read(options).platform, read(options).profile_name, bundle_root,
                    output_owner,
                )
                match read(options).output_override:
                    Option.some:
                        read(clean_target).append(read(bundle_root).as_str())
                        clean_target_is_tree = true
                    Option.none:
                        match pkg.output_path:
                            Option.some:
                                read(clean_target).append(read(bundle_root).as_str())
                                clean_target_is_tree = true
                            Option.none:
                                read(clean_target).append(pkg.root_dir.as_str())
                                read(clean_target).append("/build/dist")
                                clean_target_is_tree = true
            else:
                match read(options).output_override:
                    Option.some as explicit_output:
                        read(output_owner).append(explicit_output.value)
                        read(clean_target).append(explicit_output.value)
                    Option.none:
                        match pkg.output_path:
                            Option.some as manifest_output:
                                read(output_owner).append(manifest_output.value.as_str())
                                read(clean_target).append(manifest_output.value.as_str())
                            Option.none:
                                var computed = path_ops.join(pkg.root_dir.as_str(), "build/bin")
                                defer: computed.release()
                                var with_platform = path_ops.join(
                                    computed.as_str(),
                                    main.platform_label(read(options).platform),
                                )
                                defer: with_platform.release()
                                var with_profile = path_ops.join(with_platform.as_str(), read(options).profile_name)
                                defer: with_profile.release()
                                var with_name = path_ops.join(with_profile.as_str(), pkg.name.as_str())
                                defer: with_name.release()
                                read(output_owner).append(with_name.as_str())
                                read(output_owner).append(extension)
                                read(clean_target).append(pkg.root_dir.as_str())
                                read(clean_target).append("/build")
                                clean_target_is_tree = true
        Option.none:
            if read(options).bundle_mode:
                main.eprint_line("bundle mode requires a package build")
                return Option[BuildOutput].none
            let fallback = main.effective_source_path(path, roots, entry_path_owner, source_root_owner) else:
                return Option[BuildOutput].none
            effective = fallback
            match read(options).output_override:
                Option.some as explicit_output:
                    read(output_owner).append(explicit_output.value)
                    read(clean_target).append(explicit_output.value)
                Option.none:
                    var computed = format_cli.default_output_path(effective)
                    defer: computed.release()
                    read(output_owner).append(computed.as_str())
                    read(clean_target).append(computed.as_str())

    if read(options).platform == resolver.Platform.wasm:
        match normalize_wasm_output_path(output_owner):
            Result.failure as wasm_failure:
                let message = wasm_failure.error.as_str()
                main.eprint_line(message)
                wasm_failure.error.release()
                return Option[BuildOutput].none
            Result.success:
                pass
    if read(options).platform == resolver.Platform.android:
        match normalize_android_output_path(
            output_owner,
            android_default_format(package_opt, read(options).android_aab),
            read(options).android_aab,
        ):
            Result.failure as android_failure:
                let message = android_failure.error.as_str()
                main.eprint_line(message)
                android_failure.error.release()
                return Option[BuildOutput].none
            Result.success:
                pass
    if not clean_target_is_tree:
        read(clean_target).release()
        read(clean_target) = string.String.from_str(read(output_owner).as_str())

    if not fs.exists(effective):
        var missing = string.String.create()
        defer: missing.release()
        missing.append("source file not found: ")
        missing.append(path)
        main.eprint_line(missing.as_str())
        return Option[BuildOutput].none

    return Option[BuildOutput].some(value = BuildOutput(
        effective = effective,
        clean_target_is_tree = clean_target_is_tree,
    ))


function generated_sidecar_path(base: str, suffix: str) -> string.String:
    var result = string.String.from_str(base)
    result.append(suffix)
    return result


function remove_generated_sidecar_quiet(base: str, suffix: str) -> void:
    var sidecar = generated_sidecar_path(base, suffix)
    defer: sidecar.release()
    if fs.exists(sidecar.as_str()):
        match fs.remove(sidecar.as_str()):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass


function remove_generated_sidecar(base: str, suffix: str) -> int:
    var sidecar = generated_sidecar_path(base, suffix)
    defer: sidecar.release()
    if not fs.exists(sidecar.as_str()):
        return 0
    match fs.remove(sidecar.as_str()):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            var line = string.String.create()
            defer: line.release()
            line.append("error: cannot remove ")
            line.append(sidecar.as_str())
            main.eprint_line(line.as_str())
            return 1
        Result.success:
            return 0


## Remove the `--clean` target and report it unless quiet.
function run_build_clean(clean_target: str, is_tree: bool) -> int:
    if is_tree:
        if fs.exists(clean_target):
            match fs.remove_tree(clean_target):
                Result.failure as failure:
                    var message = failure.error
                    defer: message.release()
                    var line = string.String.create()
                    defer: line.release()
                    line.append("error: cannot remove ")
                    line.append(clean_target)
                    main.eprint_line(line.as_str())
                    return 1
                Result.success:
                    pass
    else:
        if fs.exists(clean_target):
            match fs.remove(clean_target):
                Result.failure as failure:
                    var message = failure.error
                    defer: message.release()
                    var line = string.String.create()
                    defer: line.release()
                    line.append("error: cannot remove ")
                    line.append(clean_target)
                    main.eprint_line(line.as_str())
                    return 1
                Result.success:
                    pass
        if remove_generated_sidecar(clean_target, ".idsig") != 0:
            return 1
    if not main.cli_is_quiet():
        var line = string.String.create()
        defer: line.release()
        line.append("cleaned ")
        line.append(clean_target)
        main.eprint_line(line.as_str())
    return 0


## Compute the binary-cache key, applying the manifest/CLI guard default,
## hashing local C headers the generated program includes, resolving the real
## target compiler (NDK Clang on Android), and including Android packaging
## inputs (ABI, SDK levels, manifest fields, permissions, assets, signing key).
function compute_build_cache_key(
    program: ref[loader.Program],
    options: BuildOptions,
    roots: span[str],
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
    output_path: str,
) -> string.String:
    var build_guards = options.profile_name == "debug"
    match options.debug_guards:
        Option.some as override:
            build_guards = override.value
        Option.none:
            pass
    var resolved_compiler = string.String.create()
    defer: resolved_compiler.release()
    var cache_compiler: str = options.c_compiler
    let native = native_build_options(options, package_opt)
    match build_driver.resolve_target_compiler(
        options.c_compiler, options.platform, native.android_min_sdk, native.android_abi
    ):
        Result.success as resolved:
            resolved_compiler.release()
            resolved_compiler = resolved.value
            cache_compiler = resolved_compiler.as_str()
        Result.failure as failure:
            var error = failure.error
            error.release()

    var header_fp = build_driver.program_header_fingerprint(
        read(program), roots, options.platform, native.android_min_sdk, native.android_abi
    )
    defer: header_fp.release()
    var target_material = string.String.create()
    defer: target_material.release()
    if options.platform == resolver.Platform.android:
        var material = android_cache_material(read(program), package_opt, project_name, output_path)
        target_material.release()
        target_material = material
    return build_cache.compute_key(
        program, cache_compiler, main.platform_label(options.platform), options.profile_name, options.sanitize,
        build_guards, header_fp.as_str(), target_material.as_str(),
    )


## On a cache hit, materialize the binary, stage assets/archive, report, and
## return the command status.  None means the caller must build.
function try_cached_build(
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
    output_path: str,
    display_path: str,
    bundle_root: str,
    cache_key: str,
) -> Option[int]:
    match build_cache.lookup(cache_key):
        Option.some as hit:
            var cached = hit.value
            let copied = build_cache.materialize(cached.as_str(), output_path)
            cached.release()
            if copied:
                if options.platform == resolver.Platform.android:
                    remove_generated_sidecar_quiet(output_path, ".idsig")
                let output_dir = path_ops.dirname(output_path)
                match stage_package_assets(package_opt, output_path, options.bundle_mode, options.platform):
                    Result.success:
                        pass
                    Result.failure as asset_failure:
                        var asset_error = asset_failure.error
                        var message = string.String.create()
                        defer: message.release()
                        message.append("error: ")
                        message.append(asset_error.as_str())
                        asset_error.release()
                        main.eprint_line(message.as_str())
                        return Option[int].some(value = 1)
                var cached_archive = string.String.create()
                defer: cached_archive.release()
                if options.archive_mode:
                    match write_bundle_archive(bundle_root, ref_of(cached_archive)):
                        Result.success:
                            pass
                        Result.failure as archive_failure:
                            var archive_error = archive_failure.error
                            var message = string.String.create()
                            defer: message.release()
                            message.append("error: ")
                            message.append(archive_error.as_str())
                            archive_error.release()
                            main.eprint_line(message.as_str())
                            return Option[int].some(value = 1)
                if options.explain:
                    build_driver.print_single_file_build_plan(options.kind, "hit")
                if not main.cli_is_quiet():
                    var built_line = string.String.create()
                    defer: built_line.release()
                    if options.bundle_mode:
                        built_line.append("built ")
                        built_line.append(display_path)
                        built_line.append(" -> ")
                        built_line.append(output_dir)
                        main.eprint_line(built_line.as_str())
                        built_line.clear()
                        built_line.append("entry executable ")
                        built_line.append(output_path)
                        main.eprint_line(built_line.as_str())
                        main.eprint_line("  [cached]")
                        if options.archive_mode:
                            built_line.clear()
                            built_line.append("archive ")
                            built_line.append(cached_archive.as_str())
                            main.eprint_line(built_line.as_str())
                    else:
                        built_line.append("built ")
                        built_line.append(display_path)
                        built_line.append(" -> ")
                        built_line.append(output_path)
                        built_line.append("  [cached]")
                        main.eprint_line(built_line.as_str())
                return Option[int].some(value = 0)
        Option.none:
            pass
    return Option[int].none


## Resolve the `run` output destination: the bundle entry, a wasm build beside
## the source/package, the explicit `-o`, or a unique temp path.  A wasm output
## is normalized to `.html`.  Returns false after printing a diagnostic.
function resolve_run_output(
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
    effective: str,
    bundle_root: ref[string.String],
    output_path: ref[string.String],
    run_temp_dir: ref[string.String],
) -> bool:
    if options.bundle_mode:
        match package_opt:
            Option.some as package_ref:
                let pkg = package_ref.value
                if (
                    options.platform == resolver.Platform.wasm
                    or options.platform == resolver.Platform.android
                ):
                    main.eprint_line("bundle mode is supported only for native package builds")
                    return false
                resolve_bundle_paths(
                    pkg, options.output_override, options.platform, options.profile_name, bundle_root, output_path
                )
            Option.none:
                main.eprint_line("bundle mode requires a package build")
                return false
    else if options.platform == resolver.Platform.wasm or options.platform == resolver.Platform.android:
        # The host's wasm run builds beside the source/package (a temp binary
        # makes no sense for a previewable `.html` + sidecars).  Android APKs
        # follow the same package-visible output convention.
        match options.output_override:
            Option.some as explicit:
                read(output_path).release()
                read(output_path) = string.String.from_str(explicit.value)
            Option.none:
                match package_opt:
                    Option.some as package_ref:
                        let pkg = package_ref.value
                        match pkg.output_path:
                            Option.some as manifest_output:
                                read(output_path).release()
                                read(output_path) = string.String.from_str(manifest_output.value.as_str())
                            Option.none:
                                read(output_path).release()
                                var computed = path_ops.join(pkg.root_dir.as_str(), "build/bin")
                                defer: computed.release()
                                var with_platform = path_ops.join(
                                    computed.as_str(),
                                    main.platform_label(options.platform),
                                )
                                defer: with_platform.release()
                                var with_profile = path_ops.join(with_platform.as_str(), options.profile_name)
                                defer: with_profile.release()
                                var with_name = path_ops.join(with_profile.as_str(), pkg.name.as_str())
                                defer: with_name.release()
                                read(output_path) = string.String.from_str(with_name.as_str())
                    Option.none:
                        var default_out = format_cli.default_output_path(effective)
                        defer: default_out.release()
                        read(output_path).release()
                        read(output_path) = string.String.from_str(default_out.as_str())
    else if options.output_override.is_some():
        read(output_path).release()
        read(output_path) = string.String.from_str(options.output_override.unwrap())
    else:
        # `mtc run` builds into a unique per-invocation temporary directory so
        # concurrent same-basename runs never share an output file: the old
        # basename + second-resolution timestamp path could collide, and one
        # process could rebuild or remove the binary another was about to
        # exec.  The caller removes the directory when the run finishes; an
        # explicit --output override takes the branch above and is never
        # cleaned up here.
        var default_out = format_cli.default_output_path(effective)
        defer: default_out.release()
        var run_base = path_ops.basename(default_out.as_str())
        var temp_dir = string.String.create()
        match fs.create_temporary_directory_in_system_temp("mtc_run_"):
            Result.failure as failure:
                temp_dir.release()
                var create_error = failure.error
                var message = string.String.create()
                message.append("error: could not create a temporary run directory: ")
                message.append(create_error.message.as_str())
                main.eprint_line(message.as_str())
                message.release()
                create_error.release()
                return false
            Result.success as payload:
                temp_dir.release()
                temp_dir = payload.value
        read(output_path).release()
        read(output_path) = path_ops.join(temp_dir.as_str(), run_base)
        read(run_temp_dir).release()
        read(run_temp_dir) = string.String.from_str(temp_dir.as_str())
        temp_dir.release()

    if options.platform == resolver.Platform.wasm:
        match normalize_wasm_output_path(output_path):
            Result.failure as wasm_failure:
                let message = wasm_failure.error.as_str()
                main.eprint_line(message)
                wasm_failure.error.release()
                return false
            Result.success:
                pass
    if options.platform == resolver.Platform.android:
        match normalize_android_output_path(output_path, "apk", false):
            Result.failure as android_failure:
                let message = android_failure.error.as_str()
                main.eprint_line(message)
                android_failure.error.release()
                return false
            Result.success:
                pass
        if read(output_path).ends_with(".aab"):
            main.eprint_line(
                "error: Android App Bundle (.aab) cannot be run directly; use mtc build --aab or upload it to Play"
            )
            return false
    return true


## On a run-cache hit, stage the bundle, execute the binary, and report the
## cached marker.  None means the caller must build.
function try_cached_run(
    options: BuildOptions,
    package_opt: Option[package_manifest.PackageBuild],
    project_name: str,
    android_activity: str,
    output_path: str,
    bundle_root: str,
    cache_key: str,
    program_args: ref[vec.Vec[str]],
) -> Option[int]:
    match build_cache.lookup(cache_key):
        Option.some as hit:
            var cached = hit.value
            let copied = build_cache.materialize(cached.as_str(), output_path)
            cached.release()
            if copied:
                if options.platform == resolver.Platform.android:
                    remove_generated_sidecar_quiet(output_path, ".idsig")
                var cached_output = string.String.from_str(output_path)
                defer: cached_output.release()
                match stage_run_bundle(
                    package_opt, output_path, bundle_root, options.bundle_mode, options.archive_mode, options.platform
                ):
                    Result.success:
                        pass
                    Result.failure as bundle_failure:
                        var bundle_error = bundle_failure.error
                        var message = string.String.create()
                        defer: message.release()
                        message.append("error: ")
                        message.append(bundle_error.as_str())
                        bundle_error.release()
                        main.eprint_line(message.as_str())
                        return Option[int].some(value = 1)
                if options.platform == resolver.Platform.android:
                    let deploy_status = deploy_android_apk(
                        cached_output.as_str(), package_opt, project_name, android_activity,
                        read(program_args).as_span(),
                    )
                    if not main.cli_is_quiet() and main.cli_is_verbose():
                        main.eprint_line("[cached]")
                    return Option[int].some(value = deploy_status)
                let run_status = execute_binary(cached_output.as_str(), program_args)
                if not main.cli_is_quiet() and main.cli_is_verbose():
                    main.eprint_line("[cached]")
                return Option[int].some(value = run_status)
        Option.none:
            pass
    return Option[int].none


## Run a program (`mtc run`).  Builds and then executes the binary.
public function run_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var owned_roots = vec.Vec[string.String].create()
    defer: owned_roots.release()
    var program_args = vec.Vec[str].create()
    defer: program_args.release()
    var filtered = vec.Vec[str].create()
    defer: filtered.release()
    var options = parse_command_options(
        args, BuildCommandMode.run, "run", ref_of(filtered), ref_of(program_args)
    ) else:
        return 1
    analyzer.set_strict_assignability(options.strict_types)
    analyzer.set_strict_inference(options.strict_inference)
    let path = main.parse_source_operand(
        filtered.as_span(),
        ref_of(roots),
        ref_of(owned_roots),
        ref_of(options.platform),
    ) else:
        return 1
    if main.apply_package_resolution(
        path,
        options.locked_flag,
        options.frozen_flag,
        ref_of(roots),
        ref_of(owned_roots),
    ) != 0:
        return 1
    var entry_path_owner = string.String.create()
    defer: entry_path_owner.release()
    var source_root_owner = string.String.create()
    defer: source_root_owner.release()
    let effective = main.effective_source_path(
        path,
        ref_of(roots),
        ref_of(entry_path_owner),
        ref_of(source_root_owner),
    ) else:
        return 1
    if not fs.exists(effective):
        var missing_abs = loader.absolute_path(path)
        defer: missing_abs.release()
        var missing = string.String.create()
        defer: missing.release()
        missing.append("source file not found: ")
        missing.append(missing_abs.as_str())
        main.eprint_line(missing.as_str())
        return 1

    # `--bundle`/`--archive` are package builds (the host's
    # `validate_bundle_mode!`); load the manifest for the bundle root, assets,
    # and entry name.  A plain run does not need it.
    var package_opt = Option[package_manifest.PackageBuild].none
    defer: release_package_option(ref_of(package_opt))
    var package_abs = loader.absolute_path(path)
    defer: package_abs.release()
    match package_manifest.load_package_for(package_abs.as_str()):
        Result.success as loaded:
            package_opt = loaded.value
            match package_opt:
                Option.some as loaded_package:
                    let pkg = loaded_package.value
                    if not options.has_cli_profile:
                        options.profile_name = pkg.profile
                    if not options.has_cli_platform:
                        options.platform = platform_from_manifest(pkg.platform)
                Option.none:
                    pass
        Result.failure as manifest_failure:
            let message = manifest_failure.error.as_str()
            main.eprint_line(message)
            manifest_failure.error.release()
            return 1
    var run_template: Option[str] = Option[str].none
    var run_assets: span[string.String] = span[string.String]()
    match package_opt:
        Option.some as package_ref:
            let pkg = package_ref.value
            match pkg.html_template:
                Option.some as template:
                    run_template = Option[str].some(value = template.value.as_str())
                Option.none:
                    pass
            run_assets = pkg.assets.as_span()
        Option.none:
            pass

    var run_project_name_owner = string.String.create()
    defer: run_project_name_owner.release()
    match package_opt:
        Option.some as package_ref:
            run_project_name_owner.append(package_ref.value.name.as_str())
        Option.none:
            let source_base = path_ops.basename(effective)
            if source_base.ends_with(".mt"):
                run_project_name_owner.append(source_base.slice(0, source_base.len - 3))
            else:
                run_project_name_owner.append(source_base)
    if run_project_name_owner.len == 0:
        run_project_name_owner.append("app")

    var program = loader.check_program(effective, roots.as_span(), options.platform)
    defer: program.release()

    let error_count = program.diagnostic_error_count()
    if error_count > 0 or (options.strict_types and program.diagnostic_warning_count() > 0):
        let _ = main.print_program_diagnostics(ref_of(program))
    if error_count > 0:
        return 1

    if main.reject_external_root(program):
        return 1

    if (
        options.platform == resolver.Platform.android
        and android_default_format(package_opt, false) == "aab"
    ):
        main.eprint_line(
            "error: Android App Bundle (.aab) cannot be run directly; use mtc build --aab or upload it to Play"
        )
        return 1

    let run_android_activity = build_driver.resolve_android_activity(
        program, android_requested_activity(package_opt)
    )
    if (
        options.platform == resolver.Platform.android
        and run_android_activity == "native"
        and program_args.len() > 0
    ):
        main.eprint_line("error: program arguments are not supported for android native (raylib) apps")
        return 1

    var bundle_root = string.String.create()
    defer: bundle_root.release()
    var output_path = string.String.create()
    defer: output_path.release()
    var run_temp_dir = string.String.create()
    defer: run_temp_dir.release()
    if not resolve_run_output(
        options, package_opt, effective, ref_of(bundle_root), ref_of(output_path), ref_of(run_temp_dir)
    ):
        return 1
    defer:
        if run_temp_dir.len() > 0:
            match fs.remove_tree(run_temp_dir.as_str()):
                Result.failure as cleanup_failure:
                    var cleanup_error = cleanup_failure.error
                    cleanup_error.release()
                Result.success:
                    pass

    let output_dir = path_ops.dirname(output_path.as_str())
    match fs.create_directories(output_dir):
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            var message = string.String.create()
            defer: message.release()
            message.append("error: cannot create output directory ")
            message.append(output_dir)
            message.append(": ")
            message.append(dir_error.message.as_str())
            dir_error.release()
            main.eprint_line(message.as_str())
            return 1
        Result.success:
            pass

    # Binary cache: reuse the previously built binary when nothing changed.
    # --keep-c always rebuilds so the saved C matches the produced binary.
    let run_cache_enabled = options.use_cache and options.keep_c_path.is_none() and options.platform != resolver.Platform.wasm and not native_options_customized(
        options,
        package_opt,
    )
    if run_cache_enabled and options.platform == resolver.Platform.android:
        if not check_android_signing_for_cache(program, package_opt, run_project_name_owner.as_str()):
            return 1
    var cache_key = string.String.create()
    defer: cache_key.release()
    if run_cache_enabled:
        var computed_key = compute_build_cache_key(
            ref_of(program), options, roots.as_span(), package_opt, run_project_name_owner.as_str(),
            output_path.as_str(),
        )
        defer: computed_key.release()
        cache_key.append(computed_key.as_str())
        match try_cached_run(
            options, package_opt, run_project_name_owner.as_str(), run_android_activity,
            output_path.as_str(), bundle_root.as_str(), cache_key.as_str(), ref_of(program_args),
        ):
            Option.some as status:
                return status.value
            Option.none:
                pass

    var lowering_outcome: lowering.LoweringOutcome
    if options.split:
        if options.use_cache:
            lowering_outcome = driver_mod.lower_checked_with_interfaces_persist(program, options.platform)
        else:
            lowering_outcome = driver_mod.lower_checked_with_interfaces(program, options.platform)
    else:
        lowering_outcome = driver_mod.lower_checked_for_platform(program, options.platform)
    if lowering_outcome.failed:
        lowering.print_lowering_outcome_failure(lowering_outcome)
        return 1
    let ir_program = lowering_outcome.program
    if options.verify_ir:
        match ir_verify.verify(ir_program):
            Option.some as verification_error:
                main.eprint_line(verification_error.value.as_str())
                verification_error.value.release()
                return 1
            Option.none:
                pass

    let run_native_options = native_build_options(options, package_opt)
    if not run_native_options.freestanding and main.reject_missing_entrypoint(program, ir_program):
        return 1
    match build_target(
        program, ir_program, options, package_opt, run_project_name_owner.as_str(), output_path.as_str(),
        roots.as_span(), run_template, run_assets, run_native_options,
        build_driver.empty_unit_cache_config(), false, false,
    ):
        Result.success as built:
            var built_path = built.value
            defer: built_path.release()
            var owned_output = string.String.from_str(output_path.as_str())
            defer: owned_output.release()
            match stage_run_bundle(
                package_opt, owned_output.as_str(), bundle_root.as_str(), options.bundle_mode, options.archive_mode,
                options.platform,
            ):
                Result.success:
                    pass
                Result.failure as bundle_failure:
                    var bundle_error = bundle_failure.error
                    var message = string.String.create()
                    defer: message.release()
                    message.append("error: ")
                    message.append(bundle_error.as_str())
                    bundle_error.release()
                    main.eprint_line(message.as_str())
                    return 1
            if run_cache_enabled:
                build_cache.store(cache_key.as_str(), owned_output.as_str())
            if options.platform == resolver.Platform.wasm:
                let preview_dir = path_ops.dirname(owned_output.as_str())
                return wasm_preview.serve_preview(preview_dir, 0)
            if options.platform == resolver.Platform.android:
                return deploy_android_apk(
                    owned_output.as_str(), package_opt, run_project_name_owner.as_str(), run_android_activity,
                    program_args.as_span(),
                )
            return execute_binary(owned_output.as_str(), ref_of(program_args))
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            var line = string.String.create()
            defer: line.release()
            line.append("error: ")
            line.append(message.as_str())
            main.eprint_line(line.as_str())
            return 1


## Execute a built binary with the forwarded program arguments, streaming its
## captured stdout/stderr and returning the normalized exit code.
function execute_binary(binary_path: str, program_args: ref[vec.Vec[str]]) -> int:
    var cmd = vec.Vec[str].create()
    defer: cmd.release()
    var resolved_binary = loader.absolute_path(binary_path)
    defer: resolved_binary.release()
    cmd.push(resolved_binary.as_str())
    var pai: ptr_uint = 0
    while pai < program_args.len():
        let pa_ptr = program_args.get(pai) else:
            break
        unsafe:
            cmd.push(read(pa_ptr))
        pai += 1

    match process.capture(cmd.as_span()):
        Result.success as captured:
            var capture_result = captured.value
            defer: capture_result.release()
            if capture_result.stdout.len > 0:
                let stdout_view = unsafe: str(
                    data = ptr[char]<-capture_result.stdout.data, len = capture_result.stdout.len
                )
                let _ = terminal.write_stdout(stdout_view)
                let _ = terminal.flush_stdout()
            if capture_result.stderr.len > 0:
                let stderr_view = unsafe: str(
                    data = ptr[char]<-capture_result.stderr.data, len = capture_result.stderr.len
                )
                let _ = terminal.write_stderr(stderr_view)
                let _ = terminal.flush_stderr()
            return capture_result.status.normalized_code()
        Result.failure:
            var line = string.String.create()
            defer: line.release()
            line.append("error: cannot execute '")
            line.append(binary_path)
            line.append("'")
            main.eprint_line(line.as_str())
            return 1


## Resolve, build, and run a module by name (`mtc run-module std.tool.x`).
## The module name maps to `<name with . as />.mt`, resolved against each
## module root as `<root>/std/<rel>` then `<root>/<rel>` — mirroring Ruby's
## resolve_app_module.  The resolved file then flows through the ordinary
## `run` path with all other arguments preserved.
public function run_module_command(args: span[str]) -> int:
    var module_name: Option[str] = Option[str].none
    var module_index: ptr_uint = 0
    var roots = vec.Vec[str].create()
    defer: roots.release()

    var ai: ptr_uint = 1
    var separator_index: ptr_uint = 0
    var has_separator = false
    while ai < args.len:
        let arg = args[ai]
        if arg == "--":
            # `parse_build_options` turns everything after `--` into positionals.
            if ai + 1 < args.len:
                module_name = Option[str].some(value = args[ai + 1])
                module_index = ai + 1
                separator_index = ai
                has_separator = true
            break
        if arg == "-I" or arg == "--include-path":
            if ai + 1 >= args.len:
                main.eprint_line("error: -I requires a directory")
                return 1
            roots.push(args[ai + 1])
            ai += 2
            continue
        if (
            arg == "-o"
            or arg == "--output"
            or arg == "--cc"
            or arg == "--profile"
            or arg == "--platform"
            or arg == "--keep-c"
        ):
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return 1
            ai += 2
            continue
        if arg == "--kind":
            if ai + 1 >= args.len:
                test_cli.eprint_missing_option_value(arg)
                return 1
            let kind_name = args[ai + 1]
            if not test_cli.is_known_build_kind(kind_name):
                var bad_kind = string.String.create()
                defer: bad_kind.release()
                bad_kind.append("unknown build kind ")
                bad_kind.append(kind_name)
                bad_kind.append("; expected executable|static|shared")
                main.eprint_line(bad_kind.as_str())
                cli_help.print_usage(true)
                return 1
            ai += 2
            continue
        if (
            arg == "--bundle"
            or arg == "--archive"
            or arg == "--locked"
            or arg == "--frozen"
            or arg == "--no-cache"
            or arg == "--timings"
            or arg == "--debug-guards"
            or arg == "--no-debug-guards"
        ):
            ai += 1
            continue
        if arg.starts_with("-"):
            var unknown_opt = string.String.create()
            defer: unknown_opt.release()
            unknown_opt.append("unknown build option ")
            unknown_opt.append(arg)
            main.eprint_line(unknown_opt.as_str())
            cli_help.print_usage(true)
            return 1
        module_name = Option[str].some(value = arg)
        module_index = ai
        break

    let name = module_name else:
        main.eprint_line("missing module name")
        cli_help.print_usage(true)
        return 1

    # Ambient roots: the current directory plus its enclosing project root.
    var cwd = string.String.create()
    var owned_roots = vec.Vec[string.String].create()
    defer: owned_roots.release()
    defer: cwd.release()
    match fs.current_directory():
        Result.success as dir_payload:
            cwd.release()
            cwd = dir_payload.value
        Result.failure as dir_failure:
            var dir_error = dir_failure.error
            dir_error.release()
    if cwd.len() > 0:
        roots.push(cwd.as_str())
        main.add_module_roots(cwd.as_str(), ref_of(roots), ref_of(owned_roots))

    var resolved = resolve_app_module(name, ref_of(roots)) else:
        var not_found = string.String.create()
        defer: not_found.release()
        not_found.append("run-module module not found: ")
        not_found.append(name)
        main.eprint_line(not_found.as_str())
        return 1
    defer: resolved.release()

    var run_args = vec.Vec[str].create()
    defer: run_args.release()
    run_args.push("run")
    var ri: ptr_uint = 1
    while ri < args.len:
        if has_separator and ri == separator_index:
            # `parse_build_options` drops the `--` itself.
            ri += 1
            continue
        if ri == module_index:
            run_args.push(resolved.as_str())
        else:
            run_args.push(args[ri])
        ri += 1
    return run_command(run_args.as_span())


## Resolve a module name (`a.b.c`) to a source file against the module roots,
## preferring `<root>/std/a/b/c.mt` over `<root>/a/b/c.mt`.
function resolve_app_module(name: str, roots: ref[vec.Vec[str]]) -> Option[string.String]:
    var relative = string.String.create()
    defer: relative.release()
    var ni: ptr_uint = 0
    while ni < name.len:
        let b = name.byte_at(ni)
        if b == '.':
            relative.push_byte('/')
        else:
            relative.push_byte(b)
        ni += 1
    relative.append(".mt")

    var i: ptr_uint = 0
    while i < roots.len():
        let root_ptr = roots.get(i) else:
            break
        let root = unsafe: read(root_ptr)
        var std_prefix = path_ops.join(root, "std")
        var std_candidate = path_ops.join(std_prefix.as_str(), relative.as_str())
        std_prefix.release()
        if fs.is_file(std_candidate.as_str()):
            return Option[string.String].some(value = std_candidate)
        std_candidate.release()
        var candidate = path_ops.join(root, relative.as_str())
        if fs.is_file(candidate.as_str()):
            return Option[string.String].some(value = candidate)
        candidate.release()
        i += 1
    return Option[string.String].none
