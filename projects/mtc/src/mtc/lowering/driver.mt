## Whole-program lowering driver, extracted from lowering/lowering.mt (Wave 4.2).

import std.map as map_mod
import std.string as string
import std.mem.heap as heap
import std.vec as vec

import mtc.c_naming as naming
import mtc.ir as ir
import mtc.parser.ast as ast
import mtc.parser.state as pstate
import mtc.lexer.token as token_mod
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types
import mtc.loader.module_loader as loader
import mtc.loader.binder as binder
import mtc.loader.interface as interface_mod
import mtc.loader.interface_store as interface_store
import mtc.loader.path_resolver as resolver

import mtc.lowering.format_retention as format_retention
import mtc.lowering.contracts as contracts_mod
import mtc.lowering.include_scan as include_scan
import mtc.lowering.lowering as lowering
import mtc.lowering.monomorphized as monomorphized
import mtc.lowering.parallel as parallel_mod
import mtc.lowering.proc_renumber as proc_renumber
import mtc.lowering.type_helpers as type_helpers


function platform_pointer_size(platform: resolver.Platform) -> long:
    match platform:
        resolver.Platform.wasm:
            return 4
        _:
            return 8


public function lower_checked(program: loader.Program) -> lowering.LoweringOutcome:
    return lower_checked_impl(program, null, null, span[string.String](), 8)


## Whole-program lowering with the target's pointer width selected (4 for
## wasm32, 8 for the native 64-bit platforms).
public function lower_checked_for_platform(
    program: loader.Program,
    platform: resolver.Platform,
) -> lowering.LoweringOutcome:
    return lower_checked_impl(program, null, null, span[string.String](), platform_pointer_size(platform))


## Independent per-module lowering: construct a serialized interface for every
## module, re-check those interfaces into dependency analysis views, and lower
## each module with its own full analysis plus interface analyses for every
## other module.  Shared program-level tables and final fragment assembly keep
## the observable IR identical to the whole-program driver.
public function lower_checked_with_interfaces(
    program: loader.Program,
    platform: resolver.Platform,
) -> lowering.LoweringOutcome:
    return lower_checked_with_interfaces_mode(program, false, span[string.String](), platform)


## Independent per-module lowering that also persists the serialized `.mti`
## interfaces into the build cache (`mtc cache` root/interfaces).
public function lower_checked_with_interfaces_persist(
    program: loader.Program,
    platform: resolver.Platform,
) -> lowering.LoweringOutcome:
    return lower_checked_with_interfaces_mode(program, true, span[string.String](), platform)


public function lower_checked_with_interfaces_persist_skip(
    program: loader.Program,
    interface_only_modules: span[string.String],
    platform: resolver.Platform,
) -> lowering.LoweringOutcome:
    return lower_checked_with_interfaces_mode(program, true, interface_only_modules, platform)


function name_in_skip_list(names: span[string.String], target: str) -> bool:
    var i: ptr_uint = 0
    while i < names.len:
        unsafe:
            if read(names.data + i).as_str() == target:
                return true
        i += 1
    return false


function interface_dependencies_match(
    cached: vec.Vec[interface_mod.InterfaceDependency],
    current: vec.Vec[interface_mod.InterfaceDependency],
) -> bool:
    if cached.len() != current.len():
        return false
    var ci: ptr_uint = 0
    while ci < current.len():
        let cp = current.get(ci) else:
            return false
        let cur = unsafe: read(cp)
        var matched = false
        var fi: ptr_uint = 0
        while fi < cached.len():
            let fp = cached.get(fi) else:
                break
            let entry = unsafe: read(fp)
            if (
                entry.module_name.as_str() == cur.module_name.as_str()
                and entry.digest.as_str() == cur.digest.as_str()
                and entry.source_hash.as_str() == cur.source_hash.as_str()
            ):
                matched = true
                break
            fi += 1
        if not matched:
            return false
        ci += 1
    return true


function empty_parsed_interface() -> interface_mod.ParsedInterface:
    return interface_mod.ParsedInterface(
        compiler_identity = string.String.create(),
        platform = string.String.create(),
        module_name = string.String.create(),
        path = string.String.create(),
        source_hash = string.String.create(),
        digest = string.String.create(),
        is_raw = false,
        dependencies = vec.Vec[interface_mod.InterfaceDependency].create(),
        metadata = string.String.create(),
        source = string.String.create(),
    )


function lower_checked_with_interfaces_mode(
    program: loader.Program,
    persist_interfaces: bool,
    interface_only_modules: span[string.String],
    platform: resolver.Platform,
) -> lowering.LoweringOutcome:
    if program.analyses.len() == 0:
        return lower_checked(program)
    var interface_analyses = vec.Vec[analyzer.Analysis].create()
    var interface_modules = vec.Vec[loader.LoadedModule].create()
    build_interface_analysis_views(
        program,
        ref_of(interface_analyses),
        ref_of(interface_modules),
        persist_interfaces,
        platform,
    )
    let result = lower_checked_impl(
        program,
        ptr_of(interface_analyses),
        ptr_of(interface_modules),
        interface_only_modules,
        platform_pointer_size(platform),
    )
    interface_analyses.release()
    interface_modules.release()
    return result


function build_interface_analysis_views(
    program: loader.Program,
    interface_analyses: ref[vec.Vec[analyzer.Analysis]],
    interface_modules: ref[vec.Vec[loader.LoadedModule]],
    persist_interfaces: bool,
    platform: resolver.Platform,
) -> void:
    let count = program.analyses.len()
    var interface_only_names = map_mod.Map[str, bool].create()
    var digests = map_mod.Map[string.String, string.String].create()
    var source_hashes = map_mod.Map[string.String, string.String].create()
    var smi: ptr_uint = 0
    while smi < program.modules.len():
        let mp = program.modules.get(smi) else:
            break
        let loaded = unsafe: read(mp)
        if loaded.interface_only:
            interface_only_names.set(loaded.module_name.as_str(), true)
        var skey = string.String.from_str(loaded.module_name.as_str())
        source_hashes.set(skey, string.String.from_str(loaded.source_hash.as_str()))
        smi += 1
    var compiler_id = interface_store.compiler_identity()
    defer: compiler_id.release()
    let platform_name = resolver.platform_suffix(platform)
    var ai: ptr_uint = 0
    while ai < count:
        var a_ptr = program.analyses.get(ai) else:
            break
        var analysis: analyzer.Analysis
        unsafe:
            analysis = read(a_ptr)
        let digest = interface_mod.compute_interface_digest(analysis, program.analyses.as_span())
        var digest_key = string.String.from_str(analysis.module_name)
        digests.set(digest_key, digest)
        interface_analyses.push(analysis)
        ai += 1

    var parsed_list = vec.Vec[interface_mod.ParsedInterface].create()
    var ast_list = vec.Vec[ast.SourceFile].create()
    var has_iface = map_mod.Map[str, bool].create()
    var synthetic_by_name = map_mod.Map[str, loader.LoadedModule].create()
    ai = 0
    while ai < count:
        var a_ptr = program.analyses.get(ai) else:
            break
        var analysis: analyzer.Analysis
        unsafe:
            analysis = read(a_ptr)
        if interface_only_names.contains(analysis.module_name):
            parsed_list.push(empty_parsed_interface())
            ast_list.push(zero[ast.SourceFile])
            ai += 1
            continue
        var deps = vec.Vec[interface_mod.InterfaceDependency].create()
        var seen_dep = map_mod.Map[str, bool].create()
        var imports_iter = analysis.imports.values()
        while true:
            let dep_ptr = imports_iter.next() else:
                break
            let dep_name = unsafe: read(dep_ptr)
            if dep_name != analysis.module_name and not seen_dep.contains(dep_name):
                seen_dep.set(dep_name, true)
                var dep_key = string.String.from_str(dep_name)
                let dig_ptr = digests.get(dep_key)
                var dep_digest = string.String.from_str("")
                if dig_ptr != null:
                    dep_digest.release()
                    dep_digest = string.String.from_str(unsafe: read(dig_ptr).as_str())
                let dep_hash_ptr = source_hashes.get(dep_key)
                var dep_source_hash = string.String.from_str("")
                if dep_hash_ptr != null:
                    dep_source_hash.release()
                    dep_source_hash = string.String.from_str(unsafe: read(dep_hash_ptr).as_str())
                if dep_digest.len == 0 or dep_source_hash.len == 0:
                    dep_digest.release()
                    dep_source_hash.release()
                else:
                    deps.push(interface_mod.InterfaceDependency(
                        module_name = string.String.from_str(dep_name),
                        digest = dep_digest,
                        source_hash = dep_source_hash,
                    ))
        seen_dep.release()
        var module_key = string.String.from_str(analysis.module_name)
        var source_hash = string.String.create()
        let sh_ptr = source_hashes.get(module_key)
        if sh_ptr != null:
            source_hash.release()
            source_hash = string.String.from_str(unsafe: read(sh_ptr).as_str())
        else:
            source_hash.release()
            source_hash = interface_mod.hash_text(analysis.source_path)
        var own_digest_ptr = digests.get(module_key)
        var own_digest = string.String.from_str("")
        if own_digest_ptr != null:
            own_digest.release()
            own_digest = string.String.from_str(unsafe: read(own_digest_ptr).as_str())

        var parsed_opt: Option[interface_mod.ParsedInterface] = Option[interface_mod.ParsedInterface].none
        var used_cached = false
        if persist_interfaces:
            var cached_opt = interface_store.read_cached_interface(analysis.module_name, analysis.source_path)
            match cached_opt:
                Option.some as cached_ref:
                    if (
                        cached_ref.value.compiler_identity.as_str() == compiler_id.as_str()
                        and cached_ref.value.platform.as_str() == platform_name
                        and cached_ref.value.source_hash.as_str() == source_hash.as_str()
                        and cached_ref.value.digest.as_str() == own_digest.as_str()
                        and cached_ref.value.path.as_str() == analysis.source_path
                        and interface_dependencies_match(cached_ref.value.dependencies, deps)
                    ):
                        parsed_opt = Option[interface_mod.ParsedInterface].some(value = cached_ref.value)
                        used_cached = true
                    else:
                        interface_mod.release_parsed_interface(ref_of(cached_ref.value))
                Option.none:
                    pass
        if not used_cached:
            var iface_text = interface_mod.serialize_interface(
                analysis,
                analysis.source_path,
                source_hash.as_str(),
                deps.as_span(),
                program.analyses.as_span(),
                compiler_id.as_str(),
                platform_name,
            )
            if persist_interfaces:
                let _written = interface_store.write_interface_text(
                    analysis.module_name, analysis.source_path, iface_text.as_str()
                )
            parsed_opt = interface_mod.parse_interface(iface_text.as_str())
            iface_text.release()
        own_digest.release()
        source_hash.release()
        var di: ptr_uint = 0
        while di < deps.len():
            let dp = deps.get(di) else:
                break
            unsafe: read(dp).release()
            di += 1
        deps.release()

        match parsed_opt:
            Option.some as parsed_ref:
                var parsed = parsed_ref.value
                let iface_file = interface_mod.parse_interface_source(parsed)
                parsed_list.push(parsed)
                ast_list.push(iface_file)
                has_iface.set(parsed.module_name.as_str(), true)
                var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
                var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
                var synthetic = loader.LoadedModule(
                    module_name = string.String.from_str(parsed.module_name.as_str()),
                    path = string.String.from_str(parsed.path.as_str()),
                    source = string.String.from_str(parsed.source.as_str()),
                    source_file = iface_file,
                    parse_diagnostics = parse_diags,
                    lex_diagnostics = lex_diags,
                    source_hash = string.String.from_str(parsed.source_hash.as_str()),
                    interface_only = false,
                    interface_dependencies = vec.Vec[interface_mod.InterfaceDependency].create(),
                    uses_format_sink = false,
                )
                synthetic_by_name.set(synthetic.module_name.as_str(), synthetic)
            Option.none:
                parsed_list.push(empty_parsed_interface())
                ast_list.push(zero[ast.SourceFile])
        ai += 1

    var cycle_members = map_mod.Map[str, bool].create()
    var ci: ptr_uint = 0
    while ci < program.cycle_module_names.len():
        let cp = program.cycle_module_names.get(ci) else:
            break
        cycle_members.set(unsafe: read(cp), true)
        ci += 1

    let iface_bindings_ptr = heap.must_alloc[map_mod.Map[str, analyzer.ModuleBinding]](1)
    read(iface_bindings_ptr) = map_mod.Map[str, analyzer.ModuleBinding].create()

    # Which acyclic interfaces transitively import a cycle member?  Those must
    # wait until the cycle's two passes are complete; every other acyclic
    # interface is checked up front so cycle members see complete dependency
    # bindings (mirrors the loader's collect_cycle_dependencies phase).
    var depends_on_cycle = map_mod.Map[str, bool].create()
    var fp_changed = true
    while fp_changed:
        fp_changed = false
        ai = 0
        while ai < count:
            let ap = program.analyses.get(ai) else:
                break
            var analysis: analyzer.Analysis
            unsafe:
                analysis = read(ap)
            let module_name = analysis.module_name
            if not cycle_members.contains(module_name) and not depends_on_cycle.contains(module_name):
                var hit = false
                var imports_iter = analysis.imports.values()
                while true:
                    let dep_ptr = imports_iter.next() else:
                        break
                    let dep_name = unsafe: read(dep_ptr)
                    if dep_name != module_name:
                        if cycle_members.contains(dep_name) or depends_on_cycle.contains(dep_name):
                            hit = true
                if hit:
                    depends_on_cycle.set(module_name, true)
                    fp_changed = true
            ai += 1

    # Phase A: acyclic interfaces that do not depend on any cycle.
    ai = 0
    while ai < count:
        let ap = program.analyses.get(ai) else:
            break
        var analysis: analyzer.Analysis
        unsafe:
            analysis = read(ap)
        let module_name = analysis.module_name
        if (
            not cycle_members.contains(module_name)
            and not depends_on_cycle.contains(module_name)
            and has_iface.contains(module_name)
        ):
            let ast_ptr = ast_list.get(ai) else:
                break
            let ast_file = unsafe: read(ast_ptr)
            var iface_analysis = analyzer.check_module(
                ast_file, iface_bindings_ptr, module_name, analysis.source_path,
            )
            let binding = binder.bind_module(iface_analysis)
            unsafe: read(iface_bindings_ptr).set(module_name, binding)
            let slot = interface_analyses.get(ai) else:
                break
            unsafe:
                read(slot) = iface_analysis
        ai += 1

    # Phase B: present forward type bindings for cyclic interface members, then
    # analyze cycle members twice so cross-cycle signatures stabilize.
    ai = 0
    while ai < count:
        let ap = program.analyses.get(ai) else:
            break
        let module_name = unsafe: read(ap).module_name
        if cycle_members.contains(module_name) and has_iface.contains(module_name):
            let ast_ptr = ast_list.get(ai) else:
                break
            let ast_file = unsafe: read(ast_ptr)
            let fwd = binder.bind_forward_module(ast_file)
            unsafe: read(iface_bindings_ptr).set(module_name, fwd)
        ai += 1
    var pass_phase = 0
    while pass_phase < 2:
        ai = 0
        while ai < count:
            let ap = program.analyses.get(ai) else:
                break
            var analysis: analyzer.Analysis
            unsafe:
                analysis = read(ap)
            let module_name = analysis.module_name
            if cycle_members.contains(module_name) and has_iface.contains(module_name):
                let ast_ptr = ast_list.get(ai) else:
                    break
                let ast_file = unsafe: read(ast_ptr)
                var iface_analysis = analyzer.check_module(
                    ast_file, iface_bindings_ptr, module_name, analysis.source_path,
                )
                let binding = binder.bind_module(iface_analysis)
                unsafe: read(iface_bindings_ptr).set(module_name, binding)
                if pass_phase == 1:
                    let slot = interface_analyses.get(ai) else:
                        break
                    unsafe:
                        read(slot) = iface_analysis
            ai += 1
        pass_phase += 1

    # Phase C: acyclic interfaces that depend on cycle members, in canonical
    # order (their non-cycle dependencies are now bound).
    ai = 0
    while ai < count:
        let ap = program.analyses.get(ai) else:
            break
        var analysis: analyzer.Analysis
        unsafe:
            analysis = read(ap)
        let module_name = analysis.module_name
        if (
            not cycle_members.contains(module_name)
            and depends_on_cycle.contains(module_name)
            and has_iface.contains(module_name)
        ):
            let ast_ptr = ast_list.get(ai) else:
                break
            let ast_file = unsafe: read(ast_ptr)
            var iface_analysis = analyzer.check_module(
                ast_file, iface_bindings_ptr, module_name, analysis.source_path,
            )
            let binding = binder.bind_module(iface_analysis)
            unsafe: read(iface_bindings_ptr).set(module_name, binding)
            let slot = interface_analyses.get(ai) else:
                break
            unsafe:
                read(slot) = iface_analysis
        ai += 1

    # Align synthetic loaded modules with the parse-order program.modules span.
    var mi: ptr_uint = 0
    while mi < program.modules.len():
        let mp = program.modules.get(mi) else:
            break
        let loaded = unsafe: read(mp)
        let found = synthetic_by_name.get(loaded.module_name.as_str())
        if found != null:
            interface_modules.push(unsafe: read(found))
        else:
            interface_modules.push(loaded)
        mi += 1
    synthetic_by_name.release()
    depends_on_cycle.release()
    cycle_members.release()
    has_iface.release()
    ast_list.release()
    parsed_list.release()
    source_hashes.release()
    digests.release()
    interface_only_names.release()


function lower_checked_impl(
    program: loader.Program,
    interface_analyses: ptr[vec.Vec[analyzer.Analysis]]?,
    interface_modules: ptr[vec.Vec[loader.LoadedModule]]?,
    interface_only_modules: span[string.String],
    pointer_size: long,
) -> lowering.LoweringOutcome:
    lowering.set_target_pointer_size(pointer_size)
    defer: lowering.set_target_pointer_size(8)
    let count = program.analyses.len()
    if count == 0:
        return lowering.LoweringOutcome(
            program = ir.empty_program("(anonymous)", ""),
            failed = false,
            error = zero[lowering.LoweringError],
            diagnostics = span[contracts_mod.ContractDiagnostic](),
            contract_proof = Option[contracts_mod.ProgramProof].none,
        )
    let root_ptr = program.analyses.get(program.root_index) else:
        return lowering.LoweringOutcome(
            program = ir.empty_program("(anonymous)", ""),
            failed = false,
            error = zero[lowering.LoweringError],
            diagnostics = span[contracts_mod.ContractDiagnostic](),
            contract_proof = Option[contracts_mod.ProgramProof].none,
        )
    let root = unsafe: read(root_ptr)
    let root_name = root.module_name
    # Per-compile counters (the host resets these in `Lowering#initialize`).
    lowering.reset_lowering_counters()
    parallel_mod.reset_parallel_counter()

    # Raw (`external`) modules are ordinary declarations to the parser but their
    # types ARE the C types named in their headers.  Install the program-wide set
    # before any type is resolved so naming decisions can key on the parser's
    # ModuleKind instead of the module name.
    var raw_module_lookup = map_mod.Map[str, bool].create()
    var raw_modules = vec.Vec[str].create()
    var raw_i: ptr_uint = 0
    while raw_i < count:
        let raw_a_ptr = program.analyses.get(raw_i) else:
            raw_i += 1
            continue
        let raw_a = unsafe: read(raw_a_ptr)
        if lowering.is_raw_module(raw_a.module_kind):
            raw_module_lookup.set(raw_a.module_name, true)
            raw_modules.push(raw_a.module_name)
        raw_i += 1
    lowering.set_raw_module_names(ptr_of(raw_module_lookup))
    defer: lowering.set_raw_module_names(null)

    # Compute conservative non-retention summaries for direct formatted-string
    # arguments from full-source module bodies (stubbed interface analyses stay
    # on the retaining path).
    var interface_module_names = vec.Vec[str].create()
    defer: interface_module_names.release()
    var imi: ptr_uint = 0
    while imi < program.modules.len():
        let mp = program.modules.get(imi) else:
            break
        let loaded = unsafe: read(mp)
        if program.module_is_interface_only(loaded.module_name.as_str()):
            interface_module_names.push(loaded.module_name.as_str())
        else:
            interface_module_names.push("")
        imi += 1
    # Drop the placeholder entries: only real interface-loaded module names
    # must suppress summaries.
    var only_interfaces = vec.Vec[str].create()
    var oii: ptr_uint = 0
    while oii < interface_module_names.len():
        let item = interface_module_names.get(oii) else:
            break
        if unsafe: read(item).len > 0:
            only_interfaces.push(unsafe: read(item))
        oii += 1
    var retention = format_retention.compute_retention_table(
        program.analyses.as_span(), only_interfaces.as_span()
    )
    only_interfaces.release()
    lowering.set_format_retention_masks(ptr_of(retention.masks))
    defer: lowering.set_format_retention_masks(null)
    defer: retention.masks.release()

    # Shared cross-module function return types, keyed by C linkage name, so a
    # `mod.func(...)` call in one module can resolve the result type of a
    # function defined in another.
    var program_returns = map_mod.Map[str, types.Type].create()
    # Async cross-module functions, keyed by C linkage name, so the call lowering
    # does not rescan every module's declarations (and allocate a C name per
    # candidate) for every cross-module call.
    var program_async = map_mod.Map[str, bool].create()
    # Shared prelude arm-payload field types (see lowering.LoweringContext.prelude_arm_field_types).
    # Populated by `collect_program_returns` (which resolves every function's
    # return type, emitting the concrete Option/Result decls) so it is available
    # before any module body is lowered.
    var prelude_arm_field_types = map_mod.Map[str, types.Type].create()
    # Program-wide generic-struct instance registry, shared across every module's
    # lowering so a `Vec[T]` instance registered while qualifying one module's
    # types is visible to method resolution in every other module.
    var generic_instances = map_mod.Map[str, lowering.GenericReceiver].create()
    if interface_analyses != null and interface_modules != null:
        monomorphized.collect_program_returns_for_spans(
            unsafe: read(interface_analyses).as_span(),
            unsafe: read(interface_modules).as_span(),
            ref_of(program_returns),
            ref_of(program_async),
            ref_of(prelude_arm_field_types),
            ref_of(generic_instances),
        )
    else:
        monomorphized.collect_program_returns(
            program,
            ref_of(program_returns),
            ref_of(program_async),
            ref_of(prelude_arm_field_types),
            ref_of(generic_instances),
        )

    var constants = vec.Vec[ir.Constant].create()
    var globals = vec.Vec[ir.Global].create()
    var opaques = vec.Vec[ir.OpaqueDecl].create()
    var structs = vec.Vec[ir.StructDecl].create()
    var unions = vec.Vec[ir.UnionDecl].create()
    var enums = vec.Vec[ir.EnumDecl].create()
    var variants = vec.Vec[ir.VariantDecl].create()
    var static_asserts = vec.Vec[ir.StaticAssert].create()
    var type_aliases = vec.Vec[ir.TypeAlias].create()
    var functions = vec.Vec[ir.Function].create()

    var i: ptr_uint = 0
    var seen_structs = map_mod.Map[str, bool].create()
    var seen_variants = map_mod.Map[str, bool].create()
    var seen_functions = map_mod.Map[str, bool].create()
    var monomorphized_structs = vec.Vec[ir.StructDecl].create()
    var monomorphized_variants = vec.Vec[ir.VariantDecl].create()
    var pending_synthetic_structs = vec.Vec[ir.StructDecl].create()
    var external_structs = vec.Vec[ir.ExternalStructLayout].create()
    var seen_external_structs = map_mod.Map[str, bool].create()
    var external_functions = vec.Vec[ir.ExternalFunction].create()
    var seen_external_functions = map_mod.Map[str, bool].create()
    var external_globals = vec.Vec[ir.ExternalGlobal].create()
    var seen_external_globals = map_mod.Map[str, bool].create()
    var function_attributes = vec.Vec[ir.FunctionAttributes].create()
    var seen_function_attributes = map_mod.Map[str, bool].create()
    var data_attributes = vec.Vec[ir.DataAttributes].create()
    var seen_data_attributes = map_mod.Map[str, bool].create()
    var panic_handler: Option[str] = Option[str].none
    var duplicate_panic_handler = false
    var spec_infos = map_mod.Map[str, lowering.SpecInfo].create()
    # Each module's declaration list with module-level `when` blocks expanded in
    # place.  Lowering and the placement pass must share it: the host's
    # `expanded_declarations` expands in place for both.
    var expanded_decls = map_mod.Map[str, span[ast.Decl]].create()
    var module_fragments = vec.Vec[ir.Program].create()
    var module_analyses = vec.Vec[analyzer.Analysis].create()
    var lowering_error = zero[lowering.LoweringError]
    var lowering_failed = false
    var synthetic_functions = vec.Vec[ir.Function].create()
    var synthetic_enums = vec.Vec[ir.EnumDecl].create()
    # `emit`-produced declarations (the host's `@artifacts.emitted_declarations`),
    # appended after the synthetic declarations in lowering order.
    var emitted_functions = vec.Vec[ir.Function].create()
    var emitted_structs = vec.Vec[ir.StructDecl].create()
    var emitted_constants = vec.Vec[ir.Constant].create()
    while i < count:
        let a_ptr = program.analyses.get(i) else:
            i += 1
            continue
        let analysis = unsafe: read(a_ptr)
        if lowering.is_raw_module(analysis.module_kind):
            i += 1
            continue
        let is_root = i == program.root_index
        var active_analyses = program.analyses.as_span()
        var active_modules = program.modules.as_span()
        var swapped_analysis = false
        var swapped_module = false
        var target_module_index: ptr_uint = 0
        var saved_analysis = zero[analyzer.Analysis]
        var saved_module = zero[loader.LoadedModule]
        var skip_full_lowering = name_in_skip_list(interface_only_modules, analysis.module_name)
        var effective_analysis = analysis
        if interface_analyses != null:
            let ia = unsafe: read(interface_analyses)
            if i < ia.len():
                let slot = ia.get(i) else:
                    break
                active_analyses = ia.as_span()
                if skip_full_lowering:
                    # Lower the already-built interface analysis for an
                    # unchanged cached module; leave the full analysis out of
                    # the lowered fragment entirely.
                    effective_analysis = unsafe: read(slot)
                else:
                    unsafe:
                        saved_analysis = read(slot)
                        read(slot) = analysis
                    swapped_analysis = true
                # Replace the matching parse-order loaded module for this owner.
                var msi: ptr_uint = 0
                while msi < program.modules.len():
                    let mp = program.modules.get(msi) else:
                        break
                    if unsafe: read(mp).module_name.as_str() == analysis.module_name:
                        target_module_index = msi
                        break
                    msi += 1
            if interface_modules != null:
                let im = unsafe: read(interface_modules)
                active_modules = im.as_span()
                if (
                    not skip_full_lowering
                    and target_module_index < im.len()
                    and target_module_index < program.modules.len()
                ):
                    let im_slot = im.get(target_module_index) else:
                        break
                    let orig_slot = program.modules.get(target_module_index) else:
                        break
                    unsafe:
                        saved_module = read(im_slot)
                        read(im_slot) = read(orig_slot)
                    swapped_module = true
        let fragment = monomorphized.lower_module(
            effective_analysis,
            ref_of(program_returns),
            ref_of(program_async),
            ref_of(prelude_arm_field_types),
            is_root,
            active_analyses,
            active_modules,
            ref_of(generic_instances),
            ref_of(monomorphized_structs),
            ref_of(monomorphized_variants),
            ref_of(pending_synthetic_structs),
            ref_of(synthetic_functions),
            ref_of(synthetic_enums),
            ptr_of(emitted_functions),
            ptr_of(emitted_structs),
            ptr_of(emitted_constants),
            ref_of(spec_infos),
            ref_of(expanded_decls),
            ref_of(lowering_error),
            ref_of(lowering_failed),
        )
        if swapped_analysis and interface_analyses != null:
            let ia = unsafe: read(interface_analyses)
            let slot = ia.get(i) else:
                break
            unsafe:
                read(slot) = saved_analysis
        if swapped_module and interface_modules != null:
            let im = unsafe: read(interface_modules)
            let im_slot = im.get(target_module_index) else:
                break
            unsafe:
                read(im_slot) = saved_module
        if lowering_failed:
            return lowering.LoweringOutcome(
                program = ir.empty_program("(lowering failed)", ""),
                failed = true,
                error = lowering_error,
                diagnostics = span[contracts_mod.ContractDiagnostic](),
                contract_proof = Option[contracts_mod.ProgramProof].none,
            )
        module_fragments.push(fragment)
        module_analyses.push(effective_analysis)
        var gi_owned: ptr_uint = 0
        while gi_owned < fragment.globals.len:
            var owned_global = unsafe: read(fragment.globals.data + gi_owned)
            owned_global.source_module = Option[str].some(value = effective_analysis.module_name)
            globals.push(owned_global)
            gi_owned += 1
        opaques.append_span(fragment.opaques)
        lowering.dedup_append_structs(ref_of(structs), fragment.structs, ref_of(seen_structs))
        unions.append_span(fragment.unions)
        enums.append_span(fragment.enums)
        lowering.dedup_append_variants(ref_of(variants), fragment.variants, ref_of(seen_variants))
        static_asserts.append_span(fragment.static_asserts)
        var ci_owned: ptr_uint = 0
        while ci_owned < fragment.constants.len:
            var owned_constant = unsafe: read(fragment.constants.data + ci_owned)
            owned_constant.source_module = Option[str].some(value = effective_analysis.module_name)
            constants.push(owned_constant)
            ci_owned += 1
        # External-struct layouts for the C backend's equality helpers, deduped
        # across modules (several modules can compare the same raw struct type).
        var efx: ptr_uint = 0
        while efx < fragment.external_structs.len:
            let layout = unsafe: read(fragment.external_structs.data + efx)
            if not seen_external_structs.contains(layout.key):
                seen_external_structs.set(layout.key, true)
                external_structs.push(layout)
            efx += 1
        var exf: ptr_uint = 0
        while exf < fragment.external_functions.len:
            let ext_fn = unsafe: read(fragment.external_functions.data + exf)
            if not seen_external_functions.contains(ext_fn.c_name):
                seen_external_functions.set(ext_fn.c_name, true)
                external_functions.push(ext_fn)
            exf += 1
        var fai: ptr_uint = 0
        while fai < fragment.function_attributes.len:
            let fa = unsafe: read(fragment.function_attributes.data + fai)
            if not seen_function_attributes.contains(fa.linkage_name):
                seen_function_attributes.set(fa.linkage_name, true)
                function_attributes.push(fa)
            fai += 1
        var exg: ptr_uint = 0
        while exg < fragment.external_globals.len:
            let ext_global = unsafe: read(fragment.external_globals.data + exg)
            if not seen_external_globals.contains(ext_global.c_name):
                seen_external_globals.set(ext_global.c_name, true)
                external_globals.push(ext_global)
            exg += 1
        var dai: ptr_uint = 0
        while dai < fragment.data_attributes.len:
            let da = unsafe: read(fragment.data_attributes.data + dai)
            if not seen_data_attributes.contains(da.linkage_name):
                seen_data_attributes.set(da.linkage_name, true)
                data_attributes.push(da)
            dai += 1
        match fragment.panic_handler:
            Option.some as handler:
                match panic_handler:
                    Option.some:
                        duplicate_panic_handler = true
                    Option.none:
                        panic_handler = Option[str].some(value = handler.value)
            Option.none:
                pass
        # Functions are appended after the loop, reordered per module.
        i += 1

    # Synthetic enums and value structs follow the module declarations; the
    # `str_buffer[N]` structs ride the Program's separate field.
    let str_buffer_synthetic = lowering.append_synthetic_decls(
        ref_of(synthetic_enums), pending_synthetic_structs.as_span(), ref_of(emitted_structs),
        ref_of(enums), ref_of(structs), ref_of(seen_structs),
    )

    # Place every module's functions in the host's order (`lower_functions` and
    # its fixpoint): a declaration pass over all modules, then further passes
    # for instances created by later declaration visits.
    var all_by_linkage = map_mod.Map[str, ir.Function].create()
    var fi: ptr_uint = 0
    while fi < module_fragments.len():
        let frag_ptr = module_fragments.get(fi) else:
            break
        let frag = unsafe: read(frag_ptr)
        var ffi: ptr_uint = 0
        while ffi < frag.functions.len:
            var f: ir.Function
            unsafe:
                f = read(frag.functions.data + ffi)
            if not all_by_linkage.contains(f.linkage_name):
                all_by_linkage.set(f.linkage_name, f)
            ffi += 1
        fi += 1
    let ordered = monomorphized.order_module_functions(
        module_analyses.as_span(),
        module_fragments.as_span(),
        ref_of(all_by_linkage),
        ref_of(spec_infos),
        ref_of(expanded_decls),
    )
    lowering.dedup_append_functions(ref_of(functions), ordered.as_span(), ref_of(seen_functions))
    let module_fn_count = functions.len()
    # The host's program-level synthetic function list (proc invoke/release/
    # retain bodies and pfor/spawn workers) follows every module's functions.
    lowering.dedup_append_functions(ref_of(functions), synthetic_functions.as_span(), ref_of(seen_functions))
    var emf_i: ptr_uint = 0
    while emf_i < emitted_functions.len():
        let emf_ptr = emitted_functions.get(emf_i) else:
            break
        functions.push(unsafe: read(emf_ptr))
        emf_i += 1
    var emc_i: ptr_uint = 0
    while emc_i < emitted_constants.len():
        let emc_ptr = emitted_constants.get(emc_i) else:
            break
        constants.push(unsafe: read(emc_ptr))
        emc_i += 1

    if duplicate_panic_handler:
        return lowering.LoweringOutcome(
            program = ir.empty_program("(lowering failed)", ""),
            failed = true,
            error = lowering.LoweringError(
                message = "multiple @[panic_handler] functions declared in the program",
                line = 0,
                column = 0,
                path = "",
            ),
            diagnostics = span[contracts_mod.ContractDiagnostic](),
            contract_proof = Option[contracts_mod.ProgramProof].none,
        )

    # Collect type aliases from all non-raw modules; raw modules define C-level
    # types that already exist, and `std.c.*` targets get a typedef only when
    # they resolve to a known C name.
    lowering.collect_type_aliases(program, ref_of(monomorphized_structs), ref_of(type_aliases))

    let assembled = ir.Program(
        module_name = root_name,
        includes = include_scan.collect_includes(program),
        constants = constants.as_span(),
        globals = globals.as_span(),
        opaques = monomorphized.collect_opaque_decls(program),
        structs = structs.as_span(),
        unions = unions.as_span(),
        enums = enums.as_span(),
        variants = variants.as_span(),
        static_asserts = static_asserts.as_span(),
        functions = functions.as_span(),
        external_functions = external_functions.as_span(),
        function_attributes = function_attributes.as_span(),
        data_attributes = data_attributes.as_span(),
        external_globals = external_globals.as_span(),
        panic_handler = panic_handler,
        type_aliases = type_aliases.as_span(),
        source_path = root.source_path,
        raw_modules = raw_modules.as_span(),
        external_type_backings = monomorphized.collect_external_type_backings(program),
        monomorphized_structs = monomorphized_structs.as_span(),
        monomorphized_variants = monomorphized_variants.as_span(),
        external_structs = external_structs.as_span(),
        str_buffer_structs = str_buffer_synthetic.as_span(),
        arena = null,
    )
    let renumbered = proc_renumber.renumber_program_procs(assembled, module_fn_count)
    var proof_diagnostics = span[contracts_mod.ContractDiagnostic]()
    var contract_proof: Option[contracts_mod.ProgramProof] = Option[contracts_mod.ProgramProof].none
    var contract_failed = false
    var contract_error = zero[lowering.LoweringError]
    if contracts_mod.program_has_contracts(program):
        var interface_only = map_mod.Map[str, bool].create()
        var mi: ptr_uint = 0
        while mi < program.modules.len():
            let mp = program.modules.get(mi) else:
                break
            let loaded = unsafe: read(mp)
            if loaded.interface_only:
                interface_only.set(loaded.module_name.as_str(), true)
            mi += 1
        var si: ptr_uint = 0
        while si < interface_only_modules.len:
            interface_only.set(interface_only_modules[si].as_str(), true)
            si += 1
        let proof = contracts_mod.prove_program(program, renumbered, ref_of(interface_only))
        interface_only.release()
        proof_diagnostics = proof.diagnostics.as_span()
        if proof.diagnostics.len() > 0:
            contract_failed = true
            let first_ptr = proof.diagnostics.get(0)
            if first_ptr != null:
                contract_error = lowering.LoweringError(
                    message = unsafe: read(first_ptr).message,
                    line = unsafe: read(first_ptr).line,
                    column = unsafe: read(first_ptr).column,
                    path = unsafe: read(first_ptr).path,
                )
        contract_proof = Option[contracts_mod.ProgramProof].some(value = proof)
    return lowering.LoweringOutcome(
        program = renumbered,
        failed = contract_failed,
        error = contract_error,
        diagnostics = proof_diagnostics,
        contract_proof = contract_proof,
    )


public function build_root_main_entrypoint(
    ctx: ref[lowering.LoweringContext],
    name: str,
    params: span[ast.Param],
) -> Option[ir.Function]:
    let sig = type_helpers.find_fn_sig(ctx, name)
    let user_return = type_helpers.fn_sig_return_type(sig)
    if not (types.is_void(user_return) or type_helpers.is_int_type(user_return)):
        return Option[ir.Function].none

    let int_ty = types.primitive("int")
    let user_linkage = naming.qualified_c_name(ctx.module_name, name)

    if params.len == 0:
        let call = lowering.alloc_expr(ir.Expr.expr_call(
            callee = user_linkage, arguments = span[ir.Expr](), ty = user_return
        ))
        var body = vec.Vec[ir.Stmt].create()
        lowering.append_entry_call_and_return(ref_of(body), call, user_return, int_ty)
        return Option[ir.Function].some(value = ir.Function(
            source_module = Option[str].none,
            name = name, linkage_name = "main", params = span[ir.Param](),
            return_type = int_ty, body = body.as_span(), entry_point = true, public_export = false, method_receiver_param = false,
        ))

    # Single `span[str]` parameter: emit `int main(int argc, char** argv)`, build a
    # `span[str]` from argv via the runtime bridge, call the user main, then free.
    if params.len == 1 and lowering.main_param_is_span_str(ctx, params):
        let span_str_ty = types.generic_type(name = "span", args = lowering.sp_type(types.Type.ty_str))
        let items_ty = types.generic_type(name = "ptr", args = lowering.sp_type(types.Type.ty_str))
        let char_ptr_ptr = types.generic_type(
            name = "ptr",
            args = lowering.sp_type(types.generic_type(name = "ptr", args = lowering.sp_type(types.primitive("char")))),
        )

        var body = vec.Vec[ir.Stmt].create()
        # mt_str* __mt_args_items = NULL; (the host's null literal, not a `NULL`
        # name — the C backend renders the null literal as `NULL`).
        let items_null = lowering.alloc_expr(ir.Expr.expr_null_literal(ty = items_ty))
        body.push(ir.Stmt.stmt_local(
            name = "__mt_args_items",
            linkage_name = "__mt_args_items",
            ty = items_ty,
            value = items_null,
            line = 0,
            source_path = "",
        ))
        let items_ref = lowering.alloc_expr(ir.Expr.expr_name(
            name = "__mt_args_items",
            ty = items_ty,
            pointer = Option[bool].some(value = false),
        ))
        # mt_span_str __mt_args = mt_entry_argv_to_span_str(argc, argv, &__mt_args_items);
        let argc_expr = lowering.alloc_expr(ir.Expr.expr_name(
            name = "argc",
            ty = int_ty,
            pointer = Option[bool].some(value = false),
        ))
        let argv_expr = lowering.alloc_expr(ir.Expr.expr_name(
            name = "argv",
            ty = char_ptr_ptr,
            pointer = Option[bool].some(value = false),
        ))
        let items_addr = lowering.alloc_expr(ir.Expr.expr_address_of(
            expression = items_ref,
            ty = types.generic_type(name = "ptr", args = lowering.sp_type(items_ty)),
        ))
        var bridge_args = vec.Vec[ir.Expr].create()
        unsafe:
            bridge_args.push(read(argc_expr))
            bridge_args.push(read(argv_expr))
            bridge_args.push(read(items_addr))
        let bridge_call = lowering.alloc_expr(ir.Expr.expr_call(
            callee = "mt_entry_argv_to_span_str",
            arguments = bridge_args.as_span(),
            ty = span_str_ty,
        ))
        body.push(ir.Stmt.stmt_local(
            name = "__mt_args",
            linkage_name = "__mt_args",
            ty = span_str_ty,
            value = bridge_call,
            line = 0,
            source_path = "",
        ))
        let args_ref = lowering.alloc_expr(ir.Expr.expr_name(
            name = "__mt_args",
            ty = span_str_ty,
            pointer = Option[bool].some(value = false),
        ))

        var call_args = vec.Vec[ir.Expr].create()
        unsafe:
            call_args.push(read(args_ref))
        let call = lowering.alloc_expr(ir.Expr.expr_call(
            callee = user_linkage,
            arguments = call_args.as_span(),
            ty = user_return,
        ))

        # Capture the user result, free the argv strings, then return.
        if types.is_void(user_return):
            body.push(ir.Stmt.stmt_expression(expression = call, line = 0, source_path = ""))
            lowering.append_free_argv_items(ref_of(body), items_ref)
            let zero = lowering.alloc_expr(ir.Expr.expr_integer_literal(value = 0, ty = int_ty))
            body.push(ir.Stmt.stmt_return(value = zero, line = 0, source_path = ""))
        else:
            body.push(ir.Stmt.stmt_local(
                name = "__mt_result",
                linkage_name = "__mt_result",
                ty = int_ty,
                value = call,
                line = 0,
                source_path = "",
            ))
            lowering.append_free_argv_items(ref_of(body), items_ref)
            let exit_ref = lowering.alloc_expr(ir.Expr.expr_name(
                name = "__mt_result",
                ty = int_ty,
                pointer = Option[bool].some(value = false),
            ))
            body.push(ir.Stmt.stmt_return(value = exit_ref, line = 0, source_path = ""))

        var entry_params = vec.Vec[ir.Param].create()
        entry_params.push(ir.Param(
            name = "argc",
            linkage_name = "argc",
            ty = int_ty,
            pointer = Option[bool].some(value = false),
        ))
        entry_params.push(ir.Param(
            name = "argv",
            linkage_name = "argv",
            ty = char_ptr_ptr,
            pointer = Option[bool].some(value = false),
        ))
        return Option[ir.Function].some(value = ir.Function(
            source_module = Option[str].none,
            name = name, linkage_name = "main", params = entry_params.as_span(),
            return_type = int_ty, body = body.as_span(), entry_point = true, public_export = false, method_receiver_param = false,
        ))

    return Option[ir.Function].none
