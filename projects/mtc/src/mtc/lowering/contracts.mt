## M7 `@[no_heap]` behavioral-contract proof over the lowered IR.
## This inherits closedness from `allocation_effect` and adds:
##   * declared contract targets from checked AST declarations,
##   * lowered instance matching (functions, methods, async resume),
##   * unbounded reachable call-graph traversal with cycle convergence,
##   * deterministic one-witness diagnostics and bounded explain evidence.

import std.map as map_mod
import std.string as string
import std.vec as vec

import mtc.c_naming as naming
import mtc.ir as ir
import mtc.loader.module_loader as loader
import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer
import mtc.semantic.attributes as attr_meta
import mtc.semantic.types as types
import mtc.lowering.allocation_effect as effect_mod

public const MAX_CONTRACT_WITNESSES: ptr_uint = 8
public const MAX_CONTRACT_REASONS: ptr_uint = 8

public struct ContractDiagnostic:
    code: str
    message: str
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint
    path: str

public struct ContractWitness:
    kind: str
    operation: str
    detail: str
    path: str
    module_name: str
    line: ptr_uint

public struct ContractVerdict:
    contract_name: str
    qualified_name: str
    module_name: str
    kind: str
    status: str
    allocation_mask: ubyte
    primary_code: str
    primary_message: str
    primary_line: ptr_uint
    primary_column: ptr_uint
    primary_path: str
    witnesses: vec.Vec[ContractWitness]
    unknown_reasons: vec.Vec[str]
    coverage_reasons: vec.Vec[str]
    evidence_truncated: bool
    total_allocations: ptr_uint
    total_unknowns: ptr_uint

public struct ProgramProof:
    verdicts: vec.Vec[ContractVerdict]
    diagnostics: vec.Vec[ContractDiagnostic]


struct ContractTarget:
    module_name: str
    qualified_name: str
    name: str
    kind: str
    type_name: str
    method_kind: ast.MethodKind
    source_path: str
    attr_line: ptr_uint
    attr_column: ptr_uint
    decl_line: ptr_uint
    decl_column: ptr_uint
    is_generic: bool
    has_receiver_ty: bool
    receiver_ty: types.Type


struct AttrLocation:
    line: ptr_uint
    column: ptr_uint


struct ProofState:
    prog: ir.Program
    by_linkage: map_mod.Map[str, ptr_uint]
    computed: vec.Vec[bool]
    facts: vec.Vec[effect_mod.FunctionEffectFacts]
    module_paths: map_mod.Map[str, str]
    raw_modules: map_mod.Map[str, bool]


struct Discovery:
    fn_index: ptr_uint
    has_parent: bool
    parent: ptr_uint
    depth: ptr_uint
    edge_line: ptr_uint
    edge_path: str


struct Candidate:
    found: bool
    depth: ptr_uint
    code: str
    message: str
    line: ptr_uint
    column: ptr_uint
    path: str


struct TargetAccum:
    allocation_mask: ubyte
    alloc_candidate: Candidate
    coverage_candidate: Candidate
    unknown_candidate: Candidate
    witnesses: vec.Vec[ContractWitness]
    unknown_reasons: vec.Vec[str]
    coverage_reasons: vec.Vec[str]
    evidence_truncated: bool
    total_allocations: ptr_uint
    total_unknowns: ptr_uint
    total_coverage: ptr_uint


function no_candidate() -> Candidate:
    return Candidate(
        found = false, depth = 0, code = "", message = "", line = 0, column = 0, path = "",
    )


function attrs_have_contract(
    attrs: span[ast.AttributeApplication], name: str,
) -> bool:
    var index: ptr_uint = 0
    while index < attrs.len:
        let app = unsafe: read(attrs.data + index)
        if app.name.parts.len == 1:
            if unsafe: read(app.name.parts.data + 0) == name:
                return true
        index += 1
    return false


function contract_attr_location(
    attrs: span[ast.AttributeApplication], name: str, fallback_line: ptr_uint,
    fallback_column: ptr_uint,
) -> AttrLocation:
    var index: ptr_uint = 0
    while index < attrs.len:
        let app = unsafe: read(attrs.data + index)
        if app.name.parts.len == 1:
            if unsafe: read(app.name.parts.data + 0) == name:
                return AttrLocation(
                    line = if app.line > 0: app.line else: fallback_line,
                    column = if app.column > 0: app.column else: fallback_column,
                )
        index += 1
    return AttrLocation(line = fallback_line, column = fallback_column)


function qname_text(name: ast.QualifiedName) -> str:
    var buf = string.String.create()
    var index: ptr_uint = 0
    while index < name.parts.len:
        if index > 0:
            buf.push_byte(46)
        unsafe: buf.append(read(name.parts.data + index))
        index += 1
    return buf.as_str()


function last_segment(text: str) -> str:
    var index: ptr_uint = text.len
    while index > 0:
        if text.byte_at(index - 1) == 46:
            return text.slice(index, text.len - index)
        index -= 1
    return text


function receiver_ref_is_generic(analysis: analyzer.Analysis, tref: ast.TypeRef) -> bool:
    if tref.arguments.len > 0 or tref.name.type_arguments.len > 0:
        return true
    if tref.name.parts.len == 1:
        let name = unsafe: read(tref.name.parts.data + 0)
        if analysis.type_param_names.contains(name):
            let params_ptr = analysis.type_param_names.get(name)
            if params_ptr != null and unsafe: read(params_ptr).len > 0:
                return true
    return false


function decl_span_has_contract(decls: span[ast.Decl]) -> bool:
    var di: ptr_uint = 0
    while di < decls.len:
        var decl: ast.Decl
        unsafe: decl = read(decls.data + di)
        di += 1
        match decl:
            ast.Decl.decl_function as f:
                if attrs_have_contract(f.attributes, attr_meta.CONTRACT_NO_HEAP):
                    return true
            ast.Decl.decl_extending_block as ex:
                var mi: ptr_uint = 0
                while mi < ex.methods.len:
                    let m = unsafe: read(ex.methods.data + mi)
                    if attrs_have_contract(m.attributes, attr_meta.CONTRACT_NO_HEAP):
                        return true
                    mi += 1
            _:
                pass
    return false


function scanned_target_module_has_contract(program: loader.Program) -> bool:
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let a_ptr = program.analyses.get(ai) else:
            break
        let analysis = unsafe: read(a_ptr)
        ai += 1
        if decl_span_has_contract(analysis.source_file.declarations):
            return true
        if decl_span_has_contract(analysis.when_declarations):
            return true
    return false


public function program_has_contracts(program: loader.Program) -> bool:
    return scanned_target_module_has_contract(program)


function collect_contract_targets_from_decls(
    analysis: analyzer.Analysis,
    decls: span[ast.Decl],
    targets: ref[vec.Vec[ContractTarget]],
) -> void:
    var di: ptr_uint = 0
    while di < decls.len:
        var decl: ast.Decl
        unsafe: decl = read(decls.data + di)
        di += 1
        match decl:
            ast.Decl.decl_function as f:
                if attrs_have_contract(f.attributes, attr_meta.CONTRACT_NO_HEAP):
                    let loc = contract_attr_location(
                        f.attributes, attr_meta.CONTRACT_NO_HEAP, f.line, f.column
                    )
                    var qualified = string.String.create()
                    qualified.append(analysis.module_name)
                    qualified.push_byte(46)
                    qualified.append(f.name)
                    targets.push(ContractTarget(
                        module_name = analysis.module_name,
                        qualified_name = qualified.as_str(),
                        name = f.name,
                        kind = "function",
                        type_name = "",
                        method_kind = ast.MethodKind.mk_plain,
                        source_path = analysis.source_path,
                        attr_line = loc.line,
                        attr_column = loc.column,
                        decl_line = f.line,
                        decl_column = f.column,
                        is_generic = f.type_params.len > 0,
                        has_receiver_ty = false,
                        receiver_ty = types.Type.ty_error,
                    ))
            ast.Decl.decl_extending_block as ex:
                let type_tref = unsafe: read(ex.type_name)
                let base = qname_text(type_tref.name)
                let receiver_generic = receiver_ref_is_generic(analysis, type_tref)
                var mi: ptr_uint = 0
                while mi < ex.methods.len:
                    let m = unsafe: read(ex.methods.data + mi)
                    mi += 1
                    if not attrs_have_contract(m.attributes, attr_meta.CONTRACT_NO_HEAP):
                        continue
                    let loc = contract_attr_location(
                        m.attributes, attr_meta.CONTRACT_NO_HEAP, m.line, m.column
                    )
                    let key = analyzer.method_key(base, m.name)
                    let recv_ptr = analysis.method_receiver_types.get(key)
                    var receiver_ty = types.Type.ty_error
                    var has_receiver = false
                    if recv_ptr != null:
                        receiver_ty = unsafe: read(recv_ptr)
                        has_receiver = true
                    var qualified = string.String.create()
                    qualified.append(analysis.module_name)
                    qualified.push_byte(46)
                    qualified.append(base)
                    qualified.push_byte(46)
                    qualified.append(m.name)
                    targets.push(ContractTarget(
                        module_name = analysis.module_name,
                        qualified_name = qualified.as_str(),
                        name = m.name,
                        kind = "method",
                        type_name = base,
                        method_kind = m.method_kind,
                        source_path = analysis.source_path,
                        attr_line = loc.line,
                        attr_column = loc.column,
                        decl_line = m.line,
                        decl_column = m.column,
                        is_generic = receiver_generic or m.type_params.len > 0,
                        has_receiver_ty = has_receiver,
                        receiver_ty = receiver_ty,
                    ))
            _:
                pass


function collect_contract_targets(program: loader.Program) -> vec.Vec[ContractTarget]:
    var targets = vec.Vec[ContractTarget].create()
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let a_ptr = program.analyses.get(ai) else:
            break
        let analysis = unsafe: read(a_ptr)
        ai += 1
        collect_contract_targets_from_decls(
            analysis, analysis.source_file.declarations, ref_of(targets)
        )
        collect_contract_targets_from_decls(
            analysis, analysis.when_declarations, ref_of(targets)
        )
    return targets


function create_proof_state(program: loader.Program, prog: ir.Program) -> ProofState:
    var by_linkage = map_mod.Map[str, ptr_uint].create()
    var computed = vec.Vec[bool].create()
    var facts = vec.Vec[effect_mod.FunctionEffectFacts].create()
    var index: ptr_uint = 0
    while index < prog.functions.len:
        let func = unsafe: read(prog.functions.data + index)
        by_linkage.set(func.linkage_name, index + 1)
        computed.push(false)
        facts.push(effect_mod.FunctionEffectFacts(
            direct = vec.Vec[effect_mod.EffectSite].create(),
            callees = vec.Vec[effect_mod.CalleeEdge].create(),
            unknowns = vec.Vec[effect_mod.UnknownEffect].create(),
        ))
        index += 1
    var module_paths = map_mod.Map[str, str].create()
    var raw_modules = map_mod.Map[str, bool].create()
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let a_ptr = program.analyses.get(ai) else:
            break
        let analysis = unsafe: read(a_ptr)
        module_paths.set(analysis.module_name, analysis.source_path)
        if analysis.module_kind == ast.ModuleKind.module_raw:
            raw_modules.set(analysis.module_name, true)
        ai += 1
    return ProofState(
        prog = prog,
        by_linkage = by_linkage,
        computed = computed,
        facts = facts,
        module_paths = module_paths,
        raw_modules = raw_modules,
    )


function release_slot_facts(slot: ptr[effect_mod.FunctionEffectFacts]) -> void:
    unsafe:
        var facts = read(slot)
        facts.direct.release()
        facts.callees.release()
        facts.unknowns.release()


function release_proof_state(state: ref[ProofState]) -> void:
    var index: ptr_uint = 0
    while index < state.facts.len():
        let slot = state.facts.get(index) else:
            break
        release_slot_facts(slot)
        index += 1
    state.by_linkage.release()
    state.computed.release()
    state.facts.release()
    state.module_paths.release()
    state.raw_modules.release()


function ensure_proof_facts(state: ref[ProofState], fn_index: ptr_uint) -> void:
    let computed_ptr = state.computed.get(fn_index) else:
        return
    if unsafe: read(computed_ptr):
        return
    let slot = state.facts.get(fn_index) else:
        return
    release_slot_facts(slot)
    let fn_ptr = unsafe: state.prog.functions.data + fn_index
    let func = unsafe: read(fn_ptr)
    let fresh = effect_mod.collect_effect_facts(func, ref_of(state.by_linkage))
    unsafe:
        read(slot) = fresh
        read(computed_ptr) = true


function receiver_c_type_text(
    receiver_ty: types.Type, raw_modules: ref[map_mod.Map[str, bool]],
) -> Option[str]:
    match receiver_ty:
        types.Type.ty_imported as im:
            let payload = unsafe: read(im.payload)
            if payload.args.len > 0 or payload.module_name.len == 0:
                return Option[str].none
            let raw = unsafe: read(raw_modules).contains(payload.module_name)
            if raw:
                return Option[str].some(value = payload.name)
            return Option[str].some(value = naming.qualified_c_name(payload.module_name, payload.name))
        types.Type.ty_named as named:
            let payload = unsafe: read(named.payload)
            match payload.linkage_name:
                Option.some as linked:
                    return Option[str].some(value = linked.value)
                Option.none:
                    pass
            if payload.module_name.len == 0:
                return Option[str].none
            let raw = unsafe: read(raw_modules).contains(payload.module_name)
            if raw:
                return Option[str].some(value = payload.name)
            return Option[str].some(value = naming.qualified_c_name(payload.module_name, payload.name))
        _:
            return Option[str].none


function static_suffix(method_kind: ast.MethodKind) -> str:
    return if method_kind == ast.MethodKind.mk_static: "_static" else: ""


function target_linkage_prefix(
    target: ContractTarget, raw_modules: ref[map_mod.Map[str, bool]],
) -> str:
    if target.kind == "function":
        return naming.qualified_c_name(target.module_name, target.name)
    let suffix = static_suffix(target.method_kind)
    if target.has_receiver_ty:
        match receiver_c_type_text(target.receiver_ty, raw_modules):
            Option.some as ctype:
                var linked = string.String.create()
                linked.append(ctype.value)
                linked.push_byte(95)
                linked.append(target.name)
                linked.append(suffix)
                return linked.as_str()
            Option.none:
                pass
    let owner_name = last_segment(target.type_name)
    if is_primitive_method_owner_name(owner_name):
        var primitive = string.String.create()
        primitive.append(owner_name)
        primitive.push_byte(95)
        primitive.append(target.name)
        primitive.append(suffix)
        return primitive.as_str()
    if owner_name == "Option" or owner_name == "Result":
        var prelude = string.String.create()
        prelude.append(owner_name)
        prelude.push_byte(95)
        prelude.append(target.name)
        prelude.append(suffix)
        return prelude.as_str()
    var nominal = string.String.create()
    nominal.append(naming.qualified_member_c_name(target.module_name, owner_name, target.name))
    nominal.append(suffix)
    return nominal.as_str()


function valid_linkage_suffix(rest: str) -> bool:
    if rest.len == 0:
        return true
    if rest == "_static":
        return true
    if rest.len >= 8 and rest.starts_with("_static__"):
        return true
    return rest.starts_with("__")


function ir_name_matches(fn_name: str, target_name: str) -> bool:
    if fn_name == target_name:
        return true
    let resume_len: ptr_uint = 8
    if fn_name.len == target_name.len + resume_len and fn_name.starts_with(target_name):
        return fn_name.slice(target_name.len, resume_len) == "__resume"
    return false


function is_primitive_method_owner_name(name: str) -> bool:
    return (
        name == "bool" or name == "byte" or name == "ubyte" or name == "char"
        or name == "short" or name == "ushort" or name == "int" or name == "uint"
        or name == "long" or name == "ulong" or name == "ptr_int" or name == "ptr_uint"
        or name == "float" or name == "double" or name == "void" or name == "cstr"
        or name == "str" or name == "vec2" or name == "vec3" or name == "vec4"
        or name == "ivec2" or name == "ivec3" or name == "ivec4"
        or name == "mat3" or name == "mat4" or name == "quat"
    )


function match_target_instances(
    prog: ir.Program, target: ContractTarget, raw_modules: ref[map_mod.Map[str, bool]],
) -> vec.Vec[ptr_uint]:
    var matched = vec.Vec[ptr_uint].create()
    let prefix = target_linkage_prefix(target, raw_modules)
    var index: ptr_uint = 0
    while index < prog.functions.len:
        let func = unsafe: read(prog.functions.data + index)
        if not ir_name_matches(func.name, target.name):
            index += 1
            continue
        match func.source_module:
            Option.none:
                if func.name.len == target.name.len + 8 and func.name.starts_with(target.name):
                    if func.name.slice(target.name.len, 8) != "__resume":
                        index += 1
                        continue
                else:
                    index += 1
                    continue
            Option.some as source_mod:
                if source_mod.value != target.module_name:
                    index += 1
                    continue
        if func.linkage_name.len < prefix.len or not func.linkage_name.starts_with(prefix):
            index += 1
            continue
        let rest = func.linkage_name.slice(prefix.len, func.linkage_name.len - prefix.len)
        if not valid_linkage_suffix(rest):
            index += 1
            continue
        matched.push(index)
        index += 1
    return matched


function module_relative_path(module_name: str) -> str:
    var path = string.String.create()
    var index: ptr_uint = 0
    while index < module_name.len:
        let b = module_name.byte_at(index)
        if b == 46:
            path.push_byte(47)
        else:
            path.push_byte(b)
        index += 1
    path.append(".mt")
    return path.as_str()


function source_path_for_module(
    state: ref[ProofState], target: ContractTarget, module_name: str,
) -> str:
    let found = state.module_paths.get(module_name)
    if found != null:
        return unsafe: read(found)
    if module_name == target.module_name:
        return target.source_path
    return module_relative_path(module_name)


function function_module_name(
    state: ref[ProofState], target: ContractTarget, fn_index: ptr_uint,
) -> str:
    let func = unsafe: read(state.prog.functions.data + fn_index)
    match func.source_module:
        Option.some as source_mod:
            return source_mod.value
        Option.none:
            return target.module_name


function function_label(
    state: ref[ProofState], fn_index: ptr_uint,
) -> str:
    let func = unsafe: read(state.prog.functions.data + fn_index)
    match func.source_module:
        Option.some as source_mod:
            let top_level_linkage = naming.qualified_c_name(source_mod.value, func.name)
            if func.linkage_name == top_level_linkage:
                var label = string.String.create()
                label.append(source_mod.value)
                label.push_byte(46)
                label.append(func.name)
                return label.as_str()
            return func.linkage_name
        Option.none:
            return func.linkage_name


function build_witness_chain(
    state: ref[ProofState],
    discoveries: ref[vec.Vec[Discovery]],
    disc_index: ptr_uint,
    suffix_text: str,
) -> str:
    var parts = vec.Vec[str].create()
    var current = disc_index
    var has_current = true
    while has_current:
        let d_ptr = discoveries.get(current) else:
            break
        let d = unsafe: read(d_ptr)
        parts.push(function_label(ref_of(state), d.fn_index))
        has_current = d.has_parent
        current = d.parent
    var chain = string.String.create()
    var index: ptr_uint = parts.len()
    while index > 0:
        index -= 1
        let part_ptr = parts.get(index) else:
            break
        chain.append(unsafe: read(part_ptr))
        if index > 0:
            chain.append(" -> ")
    if suffix_text.len > 0:
        if parts.len() > 0:
            chain.append(" -> ")
        chain.append(suffix_text)
    parts.release()
    return chain.as_str()


function occurrence_location(
    state: ref[ProofState],
    target: ContractTarget,
    discoveries: ref[vec.Vec[Discovery]],
    disc_index: ptr_uint,
    module_name: str,
    site_line: ptr_uint,
) -> (ptr_uint, ptr_uint, str):
    let no_column: ptr_uint = 0
    if site_line > 0:
        return (
            site_line, no_column,
            source_path_for_module(ref_of(state), target, module_name),
        )
    var current = disc_index
    var has_current = true
    while has_current:
        let d_ptr = discoveries.get(current) else:
            break
        let d = unsafe: read(d_ptr)
        if d.edge_line > 0:
            return (d.edge_line, no_column, d.edge_path)
        has_current = d.has_parent
        current = d.parent
    return (
        target.attr_line, target.attr_column, target.source_path,
    )


function unknown_reason_text(reason: str, name: str) -> str:
    var buf = string.String.create()
    if reason == "indirect-call":
        buf.append("indirect or callback call")
    else if reason == "external-call":
        buf.append("external or foreign call")
    else if reason == "unclassified-runtime-call":
        buf.append("unclassified runtime helper")
    else if reason == "unsupported-ir-node":
        buf.append("unsupported lowered IR node")
    else:
        buf.append("unknown effect")
    if name.len > 0:
        buf.append(" `")
        buf.append(name)
        buf.append("`")
    return buf.as_str()


function record_allocation(
    acc: ref[TargetAccum],
    target: ContractTarget,
    state: ref[ProofState],
    discoveries: ref[vec.Vec[Discovery]],
    disc_index: ptr_uint,
    site: effect_mod.EffectSite,
) -> void:
    let disc_ptr = discoveries.get(disc_index) else:
        return
    let d = unsafe: read(disc_ptr)
    acc.total_allocations += 1
    acc.allocation_mask = acc.allocation_mask | site.mask
    let module_name = function_module_name(ref_of(state), target, d.fn_index)
    let chain = build_witness_chain(ref_of(state), ref_of(discoveries), disc_index, site.operation)
    let (line, column, path_value) = occurrence_location(
        ref_of(state), target, ref_of(discoveries), disc_index, module_name, site.line
    )
    if acc.witnesses.len() < MAX_CONTRACT_WITNESSES:
        acc.witnesses.push(ContractWitness(
            kind = site.kind,
            operation = site.operation,
            detail = site.detail,
            path = chain,
            module_name = module_name,
            line = line,
        ))
    else:
        acc.evidence_truncated = true
    if acc.alloc_candidate.found:
        return
    var message = string.String.create()
    message.append("contract @[no_heap] for '")
    message.append(target.qualified_name)
    message.append("' violated: ")
    message.append(site.kind)
    message.append(" allocation via ")
    message.append(site.operation)
    message.append(" path: ")
    message.append(chain)
    acc.alloc_candidate = Candidate(
        found = true,
        depth = d.depth,
        code = "contract/no-heap",
        message = message.as_str(),
        line = line,
        column = column,
        path = path_value,
    )


function record_unknown(
    acc: ref[TargetAccum],
    target: ContractTarget,
    state: ref[ProofState],
    discoveries: ref[vec.Vec[Discovery]],
    disc_index: ptr_uint,
    unknown: effect_mod.UnknownEffect,
) -> void:
    let disc_ptr = discoveries.get(disc_index) else:
        return
    let d = unsafe: read(disc_ptr)
    acc.total_unknowns += 1
    let reason = unknown_reason_text(unknown.reason, unknown.name)
    if acc.unknown_reasons.len() < MAX_CONTRACT_REASONS:
        acc.unknown_reasons.push(reason)
    else:
        acc.evidence_truncated = true
    if acc.unknown_candidate.found:
        return
    let module_name = function_module_name(ref_of(state), target, d.fn_index)
    let chain = build_witness_chain(ref_of(state), ref_of(discoveries), disc_index, "")
    let (line, column, path_value) = occurrence_location(
        ref_of(state), target, ref_of(discoveries), disc_index, module_name, unknown.line
    )
    var message = string.String.create()
    message.append("contract @[no_heap] cannot be proven for '")
    message.append(target.qualified_name)
    message.append("': unknown effect (")
    message.append(reason)
    message.append(") path: ")
    message.append(chain)
    acc.unknown_candidate = Candidate(
        found = true,
        depth = d.depth,
        code = "contract/unknown-effect",
        message = message.as_str(),
        line = line,
        column = column,
        path = path_value,
    )


function record_coverage(
    acc: ref[TargetAccum],
    target: ContractTarget,
    state: ref[ProofState],
    discoveries: ref[vec.Vec[Discovery]],
    disc_index: ptr_uint,
    callee_module: str,
    line_value: ptr_uint,
    path_value: str,
    depth_value: ptr_uint,
) -> void:
    acc.total_coverage += 1
    var reason = string.String.create()
    reason.append("unverified interface-only body for module '")
    reason.append(callee_module)
    reason.append("'")
    if acc.coverage_reasons.len() < MAX_CONTRACT_REASONS:
        acc.coverage_reasons.push(reason.as_str())
    else:
        acc.evidence_truncated = true
    if acc.coverage_candidate.found:
        return
    let chain = build_witness_chain(ref_of(state), ref_of(discoveries), disc_index, callee_module)
    var use_line = line_value
    var use_path = path_value
    var use_column: ptr_uint = 0
    let disc_ptr = discoveries.get(disc_index) else:
        return
    var d = unsafe: read(disc_ptr)
    if use_line == 0:
        let (fallback_line, fallback_column, fallback_path) = occurrence_location(
            ref_of(state), target, ref_of(discoveries), disc_index,
            function_module_name(ref_of(state), target, d.fn_index), 0,
        )
        use_line = fallback_line
        use_column = fallback_column
        use_path = fallback_path
    var message = string.String.create()
    message.append("contract @[no_heap] cannot be proven for '")
    message.append(target.qualified_name)
    message.append("': coverage gap (")
    message.append(reason.as_str())
    message.append(") path: ")
    message.append(chain)
    acc.coverage_candidate = Candidate(
        found = true,
        depth = depth_value,
        code = "contract/coverage",
        message = message.as_str(),
        line = use_line,
        column = use_column,
        path = use_path,
    )


function best_unknown_or_coverage(acc: ref[TargetAccum]) -> Candidate:
    let cov = acc.coverage_candidate
    let unk = acc.unknown_candidate
    if cov.found and unk.found:
        if cov.depth <= unk.depth:
            return cov
        return unk
    if cov.found:
        return cov
    return unk


function simple_verdict(
    target: ContractTarget,
    status: str,
    code: str,
    message: str,
) -> ContractVerdict:
    return ContractVerdict(
        contract_name = attr_meta.CONTRACT_NO_HEAP,
        qualified_name = target.qualified_name,
        module_name = target.module_name,
        kind = target.kind,
        status = status,
        allocation_mask = 0,
        primary_code = code,
        primary_message = message,
        primary_line = if target.attr_line > 0: target.attr_line else: target.decl_line,
        primary_column = if target.attr_column > 0: target.attr_column else: target.decl_column,
        primary_path = target.source_path,
        witnesses = vec.Vec[ContractWitness].create(),
        unknown_reasons = vec.Vec[str].create(),
        coverage_reasons = vec.Vec[str].create(),
        evidence_truncated = false,
        total_allocations = 0,
        total_unknowns = 0,
    )


function verify_target(
    target: ContractTarget,
    state: ref[ProofState],
    interface_only: ref[map_mod.Map[str, bool]],
) -> ContractVerdict:
    if target.is_generic:
        var generic_msg = string.String.create()
        generic_msg.append("contract @[no_heap] is not supported on generic declaration '")
        generic_msg.append(target.qualified_name)
        generic_msg.append("'")
        return simple_verdict(target, "unknown", "contract/unsupported-generic", generic_msg.as_str())
    var matched = match_target_instances(state.prog, target, ref_of(state.raw_modules))
    defer: matched.release()
    if matched.len() == 0:
        var missing_msg = string.String.create()
        missing_msg.append("contract @[no_heap] cannot be proven for '")
        missing_msg.append(target.qualified_name)
        missing_msg.append("': coverage gap (no lowered instance)")
        return simple_verdict(target, "unknown", "contract/coverage", missing_msg.as_str())
    if interface_only.contains(target.module_name):
        var stub_msg = string.String.create()
        stub_msg.append("contract @[no_heap] cannot be proven for '")
        stub_msg.append(target.qualified_name)
        stub_msg.append("': coverage gap (unverified interface-only declaration module)")
        return simple_verdict(target, "unknown", "contract/coverage", stub_msg.as_str())
    var index: ptr_uint = 0
    while index < matched.len():
        let fn_ptr = matched.get(index) else:
            break
        let fn_idx = unsafe: read(fn_ptr)
        index += 1
        let module_name = function_module_name(ref_of(state), target, fn_idx)
        if interface_only.contains(module_name):
            var stub_msg = string.String.create()
            stub_msg.append("contract @[no_heap] cannot be proven for '")
            stub_msg.append(target.qualified_name)
            stub_msg.append("': coverage gap (unverified interface-only lowered body)")
            return simple_verdict(target, "unknown", "contract/coverage", stub_msg.as_str())
    var visited = vec.Vec[bool].with_capacity_exact(state.prog.functions.len)
    defer: visited.release()
    var vi: ptr_uint = 0
    while vi < state.prog.functions.len:
        visited.push(false)
        vi += 1
    var discoveries = vec.Vec[Discovery].create()
    defer: discoveries.release()
    index = 0
    while index < matched.len():
        let fn_ptr = matched.get(index) else:
            break
        let fn_idx = unsafe: read(fn_ptr)
        index += 1
        let visited_ptr = visited.get(fn_idx)
        if visited_ptr != null:
            unsafe: read(visited_ptr) = true
        discoveries.push(Discovery(
            fn_index = fn_idx, has_parent = false, parent = 0, depth = 0,
            edge_line = 0, edge_path = "",
        ))
    var acc = TargetAccum(
        allocation_mask = 0,
        alloc_candidate = no_candidate(),
        coverage_candidate = no_candidate(),
        unknown_candidate = no_candidate(),
        witnesses = vec.Vec[ContractWitness].create(),
        unknown_reasons = vec.Vec[str].create(),
        coverage_reasons = vec.Vec[str].create(),
        evidence_truncated = false,
        total_allocations = 0,
        total_unknowns = 0,
        total_coverage = 0,
    )
    var head: ptr_uint = 0
    while head < discoveries.len():
        let d_ptr = discoveries.get(head) else:
            break
        let d = unsafe: read(d_ptr)
        let current_disc = head
        head += 1
        ensure_proof_facts(ref_of(state), d.fn_index)
        let facts_ptr = state.facts.get(d.fn_index) else:
            continue
        let facts = unsafe: read(facts_ptr)
        var si: ptr_uint = 0
        while si < facts.direct.len():
            let site_ptr = facts.direct.get(si) else:
                break
            let site = unsafe: read(site_ptr)
            si += 1
            record_allocation(
                ref_of(acc), target, ref_of(state), ref_of(discoveries), current_disc, site,
            )
        si = 0
        while si < facts.unknowns.len():
            let unknown_ptr = facts.unknowns.get(si) else:
                break
            let unknown = unsafe: read(unknown_ptr)
            si += 1
            record_unknown(
                ref_of(acc), target, ref_of(state), ref_of(discoveries), current_disc, unknown,
            )
        si = 0
        while si < facts.callees.len():
            let edge_ptr = facts.callees.get(si) else:
                break
            let edge = unsafe: read(edge_ptr)
            si += 1
            let callee_module = function_module_name(ref_of(state), target, edge.callee_index)
            let caller_module = function_module_name(ref_of(state), target, d.fn_index)
            if interface_only.contains(callee_module):
                record_coverage(
                    ref_of(acc), target, ref_of(state), ref_of(discoveries), current_disc,
                    callee_module, edge.line,
                    source_path_for_module(ref_of(state), target, caller_module),
                    d.depth + 1,
                )
                continue
            let visited_ptr = visited.get(edge.callee_index) else:
                continue
            if unsafe: read(visited_ptr):
                continue
            unsafe: read(visited_ptr) = true
            discoveries.push(Discovery(
                fn_index = edge.callee_index,
                has_parent = true,
                parent = current_disc,
                depth = d.depth + 1,
                edge_line = edge.line,
                edge_path = source_path_for_module(ref_of(state), target, caller_module),
            ))
    var selected = no_candidate()
    var status = "proven"
    if acc.alloc_candidate.found:
        selected = acc.alloc_candidate
        status = "violated"
    else:
        let fallback = best_unknown_or_coverage(ref_of(acc))
        if fallback.found:
            selected = fallback
            status = "unknown"
    return ContractVerdict(
        contract_name = attr_meta.CONTRACT_NO_HEAP,
        qualified_name = target.qualified_name,
        module_name = target.module_name,
        kind = target.kind,
        status = status,
        allocation_mask = acc.allocation_mask,
        primary_code = selected.code,
        primary_message = selected.message,
        primary_line = selected.line,
        primary_column = selected.column,
        primary_path = selected.path,
        witnesses = acc.witnesses,
        unknown_reasons = acc.unknown_reasons,
        coverage_reasons = acc.coverage_reasons,
        evidence_truncated = acc.evidence_truncated,
        total_allocations = acc.total_allocations,
        total_unknowns = acc.total_unknowns,
    )


public function prove_program(
    program: loader.Program,
    prog: ir.Program,
    interface_only: ref[map_mod.Map[str, bool]],
) -> ProgramProof:
    var state = create_proof_state(program, prog)
    defer: release_proof_state(ref_of(state))
    var targets = collect_contract_targets(program)
    defer: targets.release()
    var verdicts = vec.Vec[ContractVerdict].create()
    var diagnostics = vec.Vec[ContractDiagnostic].create()
    var index: ptr_uint = 0
    while index < targets.len():
        let target_ptr = targets.get(index) else:
            break
        let target = unsafe: read(target_ptr)
        index += 1
        let verdict = verify_target(target, ref_of(state), ref_of(interface_only))
        if verdict.primary_code.len > 0:
            diagnostics.push(ContractDiagnostic(
                code = verdict.primary_code,
                message = verdict.primary_message,
                line = verdict.primary_line,
                column = verdict.primary_column,
                length = 0,
                path = verdict.primary_path,
            ))
        verdicts.push(verdict)
    return ProgramProof(verdicts = verdicts, diagnostics = diagnostics)
