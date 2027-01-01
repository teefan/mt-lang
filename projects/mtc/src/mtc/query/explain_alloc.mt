## M6 allocation explanation: lowered IR allocation facts and query call paths.

import std.map as map_mod
import std.string as string
import std.vec as vec

import mtc.c_naming as naming
import mtc.inspect.json as inspect_json
import mtc.ir as ir
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.explain_types as explain_types

const EXPLAIN_SCHEMA: str = "mtc.explain.v1"
const KIND_HEAP: ubyte = 1
const KIND_SCRATCH: ubyte = 2
const KIND_TEMP: ubyte = 4
const MAX_PATHS: ptr_uint = 64
const MAX_DEPTH: ptr_uint = 8
const MAX_UNKNOWN: ptr_uint = 24
const MAX_GAPS: ptr_uint = 24
const MAX_DIRECT_SITES: ptr_uint = 64


struct AllocKindInfo:
    kind: str
    mask: ubyte
    detail: str


struct AllocSite:
    kind: str
    mask: ubyte
    operation: str
    detail: str
    path_rel: str
    line: ptr_uint


struct UnknownCall:
    reason: str
    name: str
    path_rel: str
    line: ptr_uint


struct FunctionIrFacts:
    computed: bool
    direct: vec.Vec[AllocSite]
    callees: vec.Vec[ptr_uint]
    unknowns: vec.Vec[UnknownCall]


struct SymbolAllocSummary:
    matched: bool
    instances: vec.Vec[str]
    direct: vec.Vec[AllocSite]
    direct_truncated: bool
    mask: ubyte
    has_sample: bool
    sample: AllocSite
    unknowns: vec.Vec[UnknownCall]
    unknown_truncated: bool


struct PathStep:
    symbol_idx: ptr_uint
    has_edge: bool
    edge_idx: ptr_uint
    external: bool
    is_leaf: bool
    leaf_kind: str
    leaf_mask: ubyte
    leaf_operation: str
    leaf_detail: str
    leaf_path: str
    leaf_line: ptr_uint


struct AllocPath:
    steps: vec.Vec[PathStep]


struct AllocAnalysis:
    snapshot: ref[snapshot_mod.Snapshot]
    facts: ref[symbols.FactSet]
    prog: ir.Program
    by_linkage: map_mod.Map[str, ptr_uint]
    fn_facts: vec.Vec[FunctionIrFacts]
    visit_stamp: vec.Vec[ptr_uint]
    generation: ptr_uint
    summary_cache: map_mod.Map[ptr_uint, ptr_uint]
    summaries: vec.Vec[SymbolAllocSummary]
    gaps: vec.Vec[explain_types.Gap]
    gaps_truncated: bool
    paths: vec.Vec[AllocPath]
    paths_truncated: bool
    stack: vec.Vec[ptr_uint]
    path_stack: vec.Vec[PathStep]
    path_strings: vec.Vec[string.String]


function empty_site() -> AllocSite:
    return AllocSite(
        kind = "", mask = 0, operation = "", detail = "", path_rel = "", line = 0,
    )


function empty_step() -> PathStep:
    return PathStep(
        symbol_idx = 0, has_edge = false, edge_idx = 0, external = false,
        is_leaf = false, leaf_kind = "", leaf_mask = 0, leaf_operation = "",
        leaf_detail = "", leaf_path = "", leaf_line = 0,
    )


function classify_alloc_helper(callee: str) -> Option[AllocKindInfo]:
    if callee == "mt_format_str_make":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "heap", mask = KIND_HEAP,
            detail = "formatted string heap buffer (released by compiler cleanup)",
        ))
    if callee == "mt_format_str_make_scratch":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "scratch", mask = KIND_SCRATCH,
            detail = "formatted temporary in the thread scratch arena",
        ))
    if callee == "mt_format_str_make_compiler_temp":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "compiler-temp", mask = KIND_TEMP,
            detail = "statement-scoped compiler-temporary formatted buffer",
        ))
    if callee == "mt_str_concat":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "scratch", mask = KIND_SCRATCH,
            detail = "concatenated str in the thread scratch arena",
        ))
    if callee == "mt_async_alloc":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "heap", mask = KIND_HEAP,
            detail = "async frame or proc capture environment allocated with calloc",
        ))
    if callee == "mt_detach_run":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "heap", mask = KIND_HEAP,
            detail = "detached-thread handle allocated with malloc",
        ))
    if callee == "mt_entry_argv_to_span_str":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "heap", mask = KIND_HEAP,
            detail = "process argv span backing array allocated with malloc",
        ))
    if callee == "mt_foreign_str_to_cstr_temp":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "heap", mask = KIND_HEAP,
            detail = "foreign str-to-cstr temporary allocated with malloc for one call",
        ))
    if callee == "mt_scratch_alloc":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "scratch", mask = KIND_SCRATCH,
            detail = "thread-local scratch arena allocation",
        ))
    if callee == "mt_compiler_temp_alloc":
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "compiler-temp", mask = KIND_TEMP,
            detail = "statement-scoped compiler-temporary arena allocation",
        ))
    if (
        callee == "mt_heap_alloc"
        or callee == "mt_heap_calloc"
        or callee == "mt_heap_realloc"
        or callee == "mt_heap_alloc_aligned"
    ):
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "heap", mask = KIND_HEAP,
            detail = "heap allocator request through the compiler heap gateway",
        ))
    if (
        callee == "malloc"
        or callee == "calloc"
        or callee == "realloc"
        or callee == "reallocarray"
        or callee == "valloc"
        or callee == "aligned_alloc"
        or callee == "posix_memalign"
        or callee == "strdup"
        or callee == "strndup"
    ):
        return Option[AllocKindInfo].some(value = AllocKindInfo(
            kind = "heap", mask = KIND_HEAP,
            detail = "C heap allocator request from the standard library",
        ))
    return Option[AllocKindInfo].none


function push_gap(ctx: ref[AllocAnalysis], code: str, message: str) -> void:
    var i: ptr_uint = 0
    while i < ctx.gaps.len():
        let existing = ctx.gaps.get(i) else:
            break
        let item = unsafe: read(existing)
        if item.code == code and item.message.as_str() == message:
            return
        i += 1
    if ctx.gaps.len() >= MAX_GAPS:
        ctx.gaps_truncated = true
        return
    ctx.gaps.push(explain_types.Gap(code = code, message = string.String.from_str(message)))


function module_relative_path(
    ctx: ref[AllocAnalysis], module_name: str, fallback: str,
) -> str:
    if (
        fallback.len > 0
        and not fallback.starts_with("..")
        and not fallback.starts_with("/")
    ):
        return fallback
    var buf = string.String.create()
    var i: ptr_uint = 0
    while i < module_name.len:
        let b = module_name.byte_at(i)
        if b == 46:
            buf.push_byte(47)
        else:
            buf.push_byte(b)
        i += 1
    buf.append(".mt")
    ctx.path_strings.push(buf)
    let stored = ctx.path_strings.get(ctx.path_strings.len() - 1)
    if stored == null:
        return ""
    return unsafe: read(stored).as_str()


function infer_module_from_linkage(ctx: ref[AllocAnalysis], linkage: str) -> str:
    var best = ""
    var best_len: ptr_uint = 0
    var index: ptr_uint = 0
    while index < ctx.snapshot.module_count():
        let mod_ptr = ctx.snapshot.module_at(index)
        index += 1
        if mod_ptr == null:
            continue
        let mod_name = unsafe: read(ptr[snapshot_mod.ModuleInfo]<-mod_ptr).name
        var prefix = string.String.create()
        prefix.append(naming.module_c_prefix(mod_name))
        prefix.push_byte(95)
        if linkage.starts_with(prefix.as_str()) and prefix.len > best_len:
            best = mod_name
            best_len = prefix.len
        prefix.release()
    return best


function module_path_for_ir(
    ctx: ref[AllocAnalysis], source_module: Option[str], linkage: str,
) -> str:
    match source_module:
        Option.some as mod_name:
            let found = ctx.snapshot.find_module(mod_name.value)
            if found != null:
                let fallback = unsafe: read(found).path_rel.as_str()
                return module_relative_path(ctx, mod_name.value, fallback)
            return mod_name.value
        Option.none:
            let inferred = infer_module_from_linkage(ctx, linkage)
            if inferred.len == 0:
                return ""
            let found = ctx.snapshot.find_module(inferred)
            if found != null:
                let fallback = unsafe: read(found).path_rel.as_str()
                return module_relative_path(ctx, inferred, fallback)
            return inferred


function walk_expr_calls(
    ctx: ref[AllocAnalysis],
    ep: ptr[ir.Expr],
    line: ptr_uint,
    path_rel: str,
    direct: ref[vec.Vec[AllocSite]],
    callees: ref[vec.Vec[ptr_uint]],
    unknowns: ref[vec.Vec[UnknownCall]],
) -> void:
    let expr = unsafe: read(ep)
    match expr:
        ir.Expr.expr_call as call:
            let callee = call.callee
            match classify_alloc_helper(callee):
                Option.some as info:
                    direct.push(AllocSite(
                        kind = info.value.kind, mask = info.value.mask,
                        operation = callee, detail = info.value.detail,
                        path_rel = path_rel, line = line,
                    ))
                Option.none:
                    let found = ctx.by_linkage.get(callee)
                    if found != null:
                        callees.push(unsafe: read(found) - 1)
                    else if callee.starts_with("mt_"):
                        pass
                    else:
                        unknowns.push(UnknownCall(
                            reason = "external-call", name = callee,
                            path_rel = path_rel, line = line,
                        ))
            var ai: ptr_uint = 0
            while ai < call.arguments.len:
                unsafe:
                    walk_expr_calls(
                        ctx, call.arguments.data + ai, line,
                        path_rel, direct, callees, unknowns,
                    )
                ai += 1
        ir.Expr.expr_call_indirect as call:
            unknowns.push(UnknownCall(
                reason = "indirect-call", name = "",
                path_rel = path_rel, line = line,
            ))
            walk_expr_calls(ctx, call.callee, line, path_rel, direct, callees, unknowns)
            var ai: ptr_uint = 0
            while ai < call.arguments.len:
                unsafe:
                    walk_expr_calls(
                        ctx, call.arguments.data + ai, line,
                        path_rel, direct, callees, unknowns,
                    )
                ai += 1
        ir.Expr.expr_member as member:
            walk_expr_calls(ctx, member.receiver, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_index as item:
            walk_expr_calls(ctx, item.receiver, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.index, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_checked_index as item:
            walk_expr_calls(ctx, item.receiver, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.index, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_checked_span_index as item:
            walk_expr_calls(ctx, item.receiver, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.index, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_nullable_index as item:
            walk_expr_calls(ctx, item.receiver, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.index, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_nullable_span_index as item:
            walk_expr_calls(ctx, item.receiver, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.index, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_unary as item:
            walk_expr_calls(ctx, item.operand, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_binary as item:
            walk_expr_calls(ctx, item.left, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.right, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_conditional as item:
            walk_expr_calls(ctx, item.condition, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.then_expression, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.else_expression, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_reinterpret as item:
            let payload = unsafe: read(item.payload)
            walk_expr_calls(ctx, payload.expression, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_address_of as item:
            walk_expr_calls(ctx, item.expression, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_cast as item:
            walk_expr_calls(ctx, item.expression, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_aggregate_literal as item:
            var fi: ptr_uint = 0
            while fi < item.fields.len:
                unsafe:
                    walk_expr_calls(
                        ctx, read(item.fields.data + fi).value, line, path_rel,
                        direct, callees, unknowns,
                    )
                fi += 1
        ir.Expr.expr_variant_literal as item:
            var fi: ptr_uint = 0
            while fi < item.fields.len:
                unsafe:
                    walk_expr_calls(
                        ctx, read(item.fields.data + fi).value, line, path_rel,
                        direct, callees, unknowns,
                    )
                fi += 1
        ir.Expr.expr_array_literal as item:
            var ei: ptr_uint = 0
            while ei < item.elements.len:
                unsafe:
                    walk_expr_calls(
                        ctx, item.elements.data + ei, line,
                        path_rel, direct, callees, unknowns,
                    )
                ei += 1
        ir.Expr.expr_stmt_expr as item:
            var si: ptr_uint = 0
            while si < item.setup.len:
                unsafe:
                    walk_stmt_calls(
                        ctx, item.setup.data + si, line,
                        path_rel, direct, callees, unknowns,
                    )
                si += 1
            walk_expr_calls(ctx, item.result, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_assignment as item:
            walk_expr_calls(ctx, item.target, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.value, line, path_rel, direct, callees, unknowns)
        ir.Expr.expr_simd_lane_with as item:
            walk_expr_calls(ctx, item.src, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.index, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.value, line, path_rel, direct, callees, unknowns)
        _:
            pass


function walk_stmt_calls(
    ctx: ref[AllocAnalysis],
    sp: ptr[ir.Stmt],
    line: ptr_uint,
    path_rel: str,
    direct: ref[vec.Vec[AllocSite]],
    callees: ref[vec.Vec[ptr_uint]],
    unknowns: ref[vec.Vec[UnknownCall]],
) -> void:
    let stmt = unsafe: read(sp)
    match stmt:
        ir.Stmt.stmt_local as item:
            walk_expr_calls(
                ctx, item.value, item.line, path_rel, direct, callees, unknowns,
            )
        ir.Stmt.stmt_assignment as item:
            walk_expr_calls(ctx, item.target, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.value, line, path_rel, direct, callees, unknowns)
        ir.Stmt.stmt_block as item:
            var i: ptr_uint = 0
            while i < item.body.len:
                unsafe:
                    walk_stmt_calls(
                        ctx, item.body.data + i, line,
                        path_rel, direct, callees, unknowns,
                    )
                i += 1
        ir.Stmt.stmt_if as item:
            walk_expr_calls(ctx, item.condition, line, path_rel, direct, callees, unknowns)
            var i: ptr_uint = 0
            while i < item.then_body.len:
                unsafe:
                    walk_stmt_calls(
                        ctx, item.then_body.data + i, line,
                        path_rel, direct, callees, unknowns,
                    )
                i += 1
            match item.else_body:
                Option.some as else_body:
                    var ei: ptr_uint = 0
                    while ei < else_body.value.len:
                        unsafe:
                            walk_stmt_calls(
                                ctx, else_body.value.data + ei, line,
                                path_rel, direct, callees, unknowns,
                            )
                        ei += 1
                Option.none:
                    pass
        ir.Stmt.stmt_switch as item:
            walk_expr_calls(ctx, item.expression, line, path_rel, direct, callees, unknowns)
            var ci: ptr_uint = 0
            while ci < item.cases.len:
                unsafe:
                    let sc = read(item.cases.data + ci)
                    var bi: ptr_uint = 0
                    while bi < sc.body.len:
                        walk_stmt_calls(
                            ctx, sc.body.data + bi, line,
                            path_rel, direct, callees, unknowns,
                        )
                        bi += 1
                ci += 1
        ir.Stmt.stmt_while as item:
            walk_expr_calls(ctx, item.condition, line, path_rel, direct, callees, unknowns)
            var i: ptr_uint = 0
            while i < item.body.len:
                unsafe:
                    walk_stmt_calls(
                        ctx, item.body.data + i, line,
                        path_rel, direct, callees, unknowns,
                    )
                i += 1
        ir.Stmt.stmt_for as item:
            walk_stmt_calls(ctx, item.init, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.condition, line, path_rel, direct, callees, unknowns)
            walk_stmt_calls(ctx, item.post, line, path_rel, direct, callees, unknowns)
            var i: ptr_uint = 0
            while i < item.body.len:
                unsafe:
                    walk_stmt_calls(
                        ctx, item.body.data + i, line,
                        path_rel, direct, callees, unknowns,
                    )
                i += 1
        ir.Stmt.stmt_static_assert as item:
            walk_expr_calls(ctx, item.condition, line, path_rel, direct, callees, unknowns)
            walk_expr_calls(ctx, item.message, line, path_rel, direct, callees, unknowns)
        ir.Stmt.stmt_return as item:
            if item.value != null:
                unsafe:
                    walk_expr_calls(
                        ctx, ptr[ir.Expr]<-item.value, item.line, path_rel,
                        direct, callees, unknowns,
                    )
        ir.Stmt.stmt_expression as item:
            walk_expr_calls(
                ctx, item.expression, item.line, path_rel, direct, callees, unknowns,
            )
        _:
            pass


function ensure_fn_facts(ctx: ref[AllocAnalysis], fn_index: ptr_uint) -> void:
    let fptr = ctx.fn_facts.get(fn_index) else:
        return
    if unsafe: read(fptr).computed:
        return
    var direct = vec.Vec[AllocSite].create()
    var callees = vec.Vec[ptr_uint].create()
    var unknowns = vec.Vec[UnknownCall].create()
    if fn_index >= ctx.prog.functions.len:
        direct.release()
        callees.release()
        unknowns.release()
        return
    let fn_ptr = unsafe: ctx.prog.functions.data + fn_index
    let func = unsafe: read(fn_ptr)
    let path_rel = module_path_for_ir(ref_of(ctx), func.source_module, func.linkage_name)
    var i: ptr_uint = 0
    while i < func.body.len:
        unsafe:
            walk_stmt_calls(
                ref_of(ctx), func.body.data + i, 0,
                path_rel, ref_of(direct), ref_of(callees), ref_of(unknowns),
            )
        i += 1
    var existing = unsafe: read(fptr)
    existing.direct.release()
    existing.callees.release()
    existing.unknowns.release()
    unsafe:
        read(fptr) = FunctionIrFacts(
            computed = true, direct = direct, callees = callees, unknowns = unknowns,
        )


function release_summary(s: ref[SymbolAllocSummary]) -> void:
    s.instances.release()
    s.direct.release()
    s.unknowns.release()


function compute_symbol_summary(ctx: ref[AllocAnalysis], sym_idx: ptr_uint) -> ptr_uint:
    let cached = ctx.summary_cache.get(sym_idx)
    if cached != null:
        return unsafe: read(cached) - 1
    let sym_ptr = ctx.facts.symbols.get(sym_idx) else:
        return 0
    let sym = unsafe: read(sym_ptr)
    var summary = SymbolAllocSummary(
        matched = false,
        instances = vec.Vec[str].create(),
        direct = vec.Vec[AllocSite].create(),
        direct_truncated = false,
        mask = 0,
        has_sample = false,
        sample = empty_site(),
        unknowns = vec.Vec[UnknownCall].create(),
        unknown_truncated = false,
    )
    var matched = explain_types.symbol_ir_indices(ctx.prog, sym)
    if matched.len() > 0:
        summary.matched = true
    var fi: ptr_uint = 0
    while fi < matched.len():
        let fp = matched.get(fi) else:
            break
        let fn_index = unsafe: read(fp)
        fi += 1
        ensure_fn_facts(ref_of(ctx), fn_index)
        let fn_ptr = unsafe: ctx.prog.functions.data + fn_index
        let func = unsafe: read(fn_ptr)
        summary.instances.push(func.linkage_name)
        let facts_ptr = ctx.fn_facts.get(fn_index) else:
            continue
        let facts = unsafe: read(facts_ptr)
        var di: ptr_uint = 0
        while di < facts.direct.len():
            let site_ptr = facts.direct.get(di) else:
                break
            let site = unsafe: read(site_ptr)
            di += 1
            var duplicate = false
            var di2: ptr_uint = 0
            while di2 < summary.direct.len():
                let old_ptr = summary.direct.get(di2) else:
                    break
                let old = unsafe: read(old_ptr)
                if (
                    old.kind == site.kind
                    and old.operation == site.operation
                    and old.line == site.line
                    and old.path_rel == site.path_rel
                ):
                    duplicate = true
                    break
                di2 += 1
            if not duplicate:
                if summary.direct.len() < MAX_DIRECT_SITES:
                    summary.direct.push(site)
                else:
                    summary.direct_truncated = true
    ctx.generation += 1
    let generation = ctx.generation
    var queue = vec.Vec[ptr_uint].create()
    defer: queue.release()
    fi = 0
    while fi < matched.len():
        let fp = matched.get(fi) else:
            break
        let fn_index = unsafe: read(fp)
        fi += 1
        let stamp_ptr = ctx.visit_stamp.get(fn_index) else:
            continue
        if unsafe: read(stamp_ptr) == generation:
            continue
        unsafe:
            read(stamp_ptr) = generation
        queue.push(fn_index)
    matched.release()
    var qhead: ptr_uint = 0
    while qhead < queue.len():
        let qptr = queue.get(qhead) else:
            break
        let fn_index = unsafe: read(qptr)
        qhead += 1
        ensure_fn_facts(ref_of(ctx), fn_index)
        let facts_ptr = ctx.fn_facts.get(fn_index) else:
            continue
        let facts = unsafe: read(facts_ptr)
        var di: ptr_uint = 0
        while di < facts.direct.len():
            let site_ptr = facts.direct.get(di) else:
                break
            let site = unsafe: read(site_ptr)
            di += 1
            summary.mask = summary.mask | site.mask
            if not summary.has_sample:
                summary.has_sample = true
                summary.sample = site
        var ui: ptr_uint = 0
        while ui < facts.unknowns.len():
            let unk_ptr = facts.unknowns.get(ui) else:
                break
            let unk = unsafe: read(unk_ptr)
            ui += 1
            if summary.unknowns.len() < MAX_UNKNOWN:
                summary.unknowns.push(unk)
            else:
                summary.unknown_truncated = true
        var ci: ptr_uint = 0
        while ci < facts.callees.len():
            let callee_ptr = facts.callees.get(ci) else:
                break
            let callee_idx = unsafe: read(callee_ptr)
            ci += 1
            let stamp_ptr = ctx.visit_stamp.get(callee_idx) else:
                continue
            if unsafe: read(stamp_ptr) == generation:
                continue
            unsafe:
                read(stamp_ptr) = generation
            queue.push(callee_idx)
    let summary_index = ctx.summaries.len()
    ctx.summaries.push(summary)
    ctx.summary_cache.set(sym_idx, summary_index + 1)
    return summary_index


function summary_unknown_gaps(
    ctx: ref[AllocAnalysis], sym: symbols.Symbol, summary: SymbolAllocSummary,
) -> void:
    var i: ptr_uint = 0
    while i < summary.unknowns.len():
        let unk_ptr = summary.unknowns.get(i) else:
            break
        let unk = unsafe: read(unk_ptr)
        i += 1
        var message = string.String.create()
        defer: message.release()
        message.append(sym.qualified_name.as_str())
        message.append(" has an unresolved allocation path")
        if unk.path_rel.len > 0 or unk.line > 0:
            message.append(" at ")
            if unk.path_rel.len > 0:
                message.append(unk.path_rel)
                if unk.line > 0:
                    message.push_byte(58)
            if unk.line > 0:
                message.append_format(f"#{unk.line}")
        message.append(": ")
        message.append(unk.reason)
        if unk.name.len > 0:
            message.append(" `")
            message.append(unk.name)
            message.append("`")
        push_gap(ref_of(ctx), "explain/allocation-unknown", message.as_str())
    if summary.unknown_truncated:
        push_gap(
            ref_of(ctx), "explain/allocation-unknown-truncated",
            "additional unresolved allocation paths were omitted",
        )


function leaf_step_for_symbol(
    ctx: ref[AllocAnalysis],
    sym_idx: ptr_uint,
    has_edge: bool,
    edge_idx: ptr_uint,
    summary: SymbolAllocSummary,
) -> PathStep:
    let sym_ptr = ctx.facts.symbols.get(sym_idx) else:
        return empty_step()
    let sym = unsafe: read(sym_ptr)
    var step = empty_step()
    step.symbol_idx = sym_idx
    step.has_edge = has_edge
    step.edge_idx = edge_idx
    step.external = sym.is_external
    step.is_leaf = true
    step.leaf_mask = summary.mask
    if summary.has_sample:
        step.leaf_kind = summary.sample.kind
        step.leaf_operation = summary.sample.operation
        step.leaf_detail = summary.sample.detail
        step.leaf_path = summary.sample.path_rel
        step.leaf_line = summary.sample.line
    return step


function path_has_symbol(stack: vec.Vec[ptr_uint], sym_idx: ptr_uint) -> bool:
    var i: ptr_uint = 0
    while i < stack.len():
        let stack_ptr = stack.get(i) else:
            break
        if unsafe: read(stack_ptr) == sym_idx:
            return true
        i += 1
    return false


function append_current_path(ctx: ref[AllocAnalysis]) -> void:
    if ctx.paths.len() >= MAX_PATHS:
        ctx.paths_truncated = true
        return
    var steps = vec.Vec[PathStep].create()
    var i: ptr_uint = 0
    while i < ctx.path_stack.len():
        let step_ptr = ctx.path_stack.get(i) else:
            break
        steps.push(unsafe: read(step_ptr))
        i += 1
    ctx.paths.push(AllocPath(steps = steps))


function visit_callee(
    ctx: ref[AllocAnalysis],
    callee_idx: ptr_uint,
    edge_idx: ptr_uint,
    depth: ptr_uint,
) -> void:
    if depth > MAX_DEPTH:
        push_gap(
            ref_of(ctx), "explain/allocation-depth-limit",
            "allocation call path exceeded the depth limit; deeper paths omitted",
        )
        return
    let sym_ptr = ctx.facts.symbols.get(callee_idx) else:
        return
    let callee = unsafe: read(sym_ptr)
    let summary_index = compute_symbol_summary(ref_of(ctx), callee_idx)
    let summary_ptr = ctx.summaries.get(summary_index) else:
        return
    let summary = unsafe: read(summary_ptr)
    summary_unknown_gaps(ref_of(ctx), callee, summary)
    if summary.matched:
        if summary.mask == 0:
            return
        let step = leaf_step_for_symbol(
            ref_of(ctx), callee_idx, true, edge_idx, summary,
        )
        let is_project = (
            not callee.is_external
            and callee.has_body
            and (callee.kind == "function" or callee.kind == "method")
        )
        if not is_project:
            ctx.path_stack.push(step)
            append_current_path(ref_of(ctx))
            let _ = ctx.path_stack.pop()
        else:
            if summary.direct.len() > 0:
                ctx.path_stack.push(step)
                append_current_path(ref_of(ctx))
                let _ = ctx.path_stack.pop()
            if path_has_symbol(ctx.stack, callee_idx):
                if summary.direct.len() == 0:
                    ctx.path_stack.push(step)
                    append_current_path(ref_of(ctx))
                    let _ = ctx.path_stack.pop()
            else:
                var mid = empty_step()
                mid.symbol_idx = step.symbol_idx
                mid.has_edge = step.has_edge
                mid.edge_idx = step.edge_idx
                mid.external = step.external
                mid.is_leaf = false
                ctx.path_stack.push(mid)
                ctx.stack.push(callee_idx)
                visit_function_calls(ref_of(ctx), callee_idx, depth + 1)
                let _ = ctx.stack.pop()
                let _ = ctx.path_stack.pop()
        return
    match classify_alloc_helper(callee.name.as_str()):
        Option.some as info:
            var step = empty_step()
            step.symbol_idx = callee_idx
            step.has_edge = true
            step.edge_idx = edge_idx
            step.external = true
            step.is_leaf = true
            step.leaf_kind = info.value.kind
            step.leaf_mask = info.value.mask
            step.leaf_operation = callee.name.as_str()
            step.leaf_detail = info.value.detail
            step.leaf_path = module_relative_path(
                ref_of(ctx), callee.module_name.as_str(), callee.path_rel.as_str(),
            )
            step.leaf_line = callee.line
            ctx.path_stack.push(step)
            append_current_path(ref_of(ctx))
            let _ = ctx.path_stack.pop()
            return
        Option.none:
            pass
    var message = string.String.create()
    defer: message.release()
    message.append("cannot determine allocation behavior of ")
    message.append(callee.qualified_name.as_str())
    push_gap(ref_of(ctx), "explain/allocation-unclassified", message.as_str())


function visit_function_calls(
    ctx: ref[AllocAnalysis], sym_idx: ptr_uint, depth: ptr_uint,
) -> void:
    if ctx.paths.len() >= MAX_PATHS:
        ctx.paths_truncated = true
        return
    let sym_ptr = ctx.facts.symbols.get(sym_idx) else:
        return
    let caller = unsafe: read(sym_ptr)
    var edge_i: ptr_uint = 0
    while edge_i < ctx.facts.edges.len():
        if ctx.paths.len() >= MAX_PATHS:
            ctx.paths_truncated = true
            return
        let eptr = ctx.facts.edges.get(edge_i) else:
            break
        let edge = unsafe: read(eptr)
        let this_edge = edge_i
        edge_i += 1
        if not (edge.kind == "call" or edge.kind == "method_call"):
            continue
        if edge.source.as_str() != caller.qualified_name.as_str():
            continue
        if edge.certainty != "proven" or edge.target.as_str().len == 0:
            var gap_message = string.String.create()
            defer: gap_message.release()
            gap_message.append("call in ")
            gap_message.append(caller.qualified_name.as_str())
            gap_message.append(" at ")
            gap_message.append(edge.path_rel.as_str())
            gap_message.push_byte(58)
            gap_message.append_format(f"#{edge.line}:#{edge.column}")
            gap_message.append(" is not statically resolved (")
            gap_message.append(edge.reason)
            gap_message.append("); allocation cannot be ruled out")
            push_gap(ref_of(ctx), "explain/unresolved-call", gap_message.as_str())
            continue
        let target_opt = ctx.facts.find_qname(edge.target.as_str())
        let callee_idx = match target_opt:
            Option.some as found: found.value
            Option.none: ctx.facts.symbols.len()
        if callee_idx >= ctx.facts.symbols.len():
            var missing = string.String.create()
            defer: missing.release()
            missing.append("call target ")
            missing.append(edge.target.as_str())
            missing.append(" is missing from query facts")
            push_gap(ref_of(ctx), "explain/allocation-unclassified", missing.as_str())
            continue
        visit_callee(ref_of(ctx), callee_idx, this_edge, depth)


function release_alloc_analysis(a: ref[AllocAnalysis]) -> void:
    a.by_linkage.release()
    var i: ptr_uint = 0
    while i < a.fn_facts.len():
        let fp = a.fn_facts.get(i) else:
            break
        var facts = unsafe: read(fp)
        facts.direct.release()
        facts.callees.release()
        facts.unknowns.release()
        i += 1
    a.fn_facts.release()
    a.visit_stamp.release()
    a.summary_cache.release()
    i = 0
    while i < a.summaries.len():
        let sp = a.summaries.get(i) else:
            break
        unsafe:
            release_summary(read(sp))
        i += 1
    a.summaries.release()
    i = 0
    while i < a.gaps.len():
        let gp = a.gaps.get(i) else:
            break
        unsafe:
            explain_types.release_gap(read(gp))
        i += 1
    a.gaps.release()
    i = 0
    while i < a.paths.len():
        let pp = a.paths.get(i) else:
            break
        unsafe:
            read(pp).steps.release()
        i += 1
    a.paths.release()
    a.stack.release()
    a.path_stack.release()
    i = 0
    while i < a.path_strings.len():
        let sp = a.path_strings.get(i) else:
            break
        unsafe:
            read(sp).release()
        i += 1
    a.path_strings.release()


function render_allocations_failure(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    query: str,
    code: str,
    message: str,
) -> explain_types.ExplainRender:
    if json_mode:
        var output = string.String.create()
        output_mod.begin_document(ref_of(output), EXPLAIN_SCHEMA, false, false, snapshot)
        output.push_byte(44)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "topic", "allocations")
        inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
        inspect_json.key_bool(ref_of(output), ref_of(first), "resolved", false)
        inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
        output.append("[{\"code\":")
        inspect_json.value_string(ref_of(output), code)
        output.append(",\"message\":")
        inspect_json.value_string(ref_of(output), message)
        output.append("}]")
        output_mod.close_document_empty(ref_of(output))
        return explain_types.ExplainRender(ok = false, complete = false, text = output)
    var line = string.String.create()
    line.append("error[")
    line.append(code)
    line.append("]: ")
    line.append(message)
    return explain_types.ExplainRender(ok = false, complete = false, text = line)


function primary_kind_label(kind: str) -> str:
    if kind == "heap":
        return "Heap allocation"
    if kind == "scratch":
        return "Scratch allocation"
    if kind == "compiler-temp":
        return "Compiler-temporary allocation"
    return "Allocation"


function kind_label_for_mask(mask: ubyte) -> str:
    if (mask & KIND_HEAP) != 0:
        return "Heap allocation"
    if (mask & KIND_SCRATCH) != 0:
        return "Scratch allocation"
    if (mask & KIND_TEMP) != 0:
        return "Compiler-temporary allocation"
    return "No allocation"


function append_kinds_array(output: ref[string.String], mask: ubyte, first: ref[bool]) -> void:
    inspect_json.key(output, first, "allocation_kinds")
    output.push_byte(91)
    var inner_first = true
    if (mask & KIND_HEAP) != 0:
        inspect_json.value_string(output, "heap")
        inner_first = false
    if (mask & KIND_SCRATCH) != 0:
        if not inner_first:
            output.push_byte(44)
        inspect_json.value_string(output, "scratch")
        inner_first = false
    if (mask & KIND_TEMP) != 0:
        if not inner_first:
            output.push_byte(44)
        inspect_json.value_string(output, "compiler-temp")
    output.push_byte(93)


function write_alloc_site_json(output: ref[string.String], site: AllocSite) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "kind", site.kind)
    inspect_json.key_string(output, ref_of(first), "operation", site.operation)
    inspect_json.key_string(output, ref_of(first), "detail", site.detail)
    inspect_json.key_string(output, ref_of(first), "path", site.path_rel)
    inspect_json.key(output, ref_of(first), "line")
    inspect_json.value_uint(output, site.line)
    output.push_byte(125)


function write_padding(output: ref[string.String], name: str, width: ptr_uint) -> void:
    output.append(name)
    var pad = width
    if name.len < pad:
        pad = pad - name.len
    else:
        pad = 1
    while pad > 0:
        output.push_byte(32)
        pad -= 1


function render_allocations_human(
    query: str,
    symbol: symbols.Symbol,
    ctx: ref[AllocAnalysis],
    summary_index: ptr_uint,
    complete: bool,
) -> explain_types.ExplainRender:
    let summary_ptr = ctx.summaries.get(summary_index) else:
        return explain_types.ExplainRender(ok = true, complete = complete, text = string.String.create())
    let summary = unsafe: read(summary_ptr)
    var buf = string.String.create()
    buf.append(symbol.qualified_name.as_str())
    buf.append(" — ")
    buf.append(symbol.kind)
    buf.append(" (")
    buf.append(symbol.path_rel.as_str())
    buf.push_byte(58)
    buf.append_format(f"#{symbol.line}:#{symbol.column}")
    buf.append(")\n  ")
    buf.append(symbol.signature.as_str())
    buf.append("\n\n  Allocation analysis\n")
    var root_label = if summary.direct.len() > 0:
        primary_kind_label(summary.sample.kind)
    else:
        "No direct allocation"
    buf.append("  ")
    write_padding(ref_of(buf), symbol.qualified_name.as_str(), 28)
    buf.append(root_label)
    buf.append("\n")
    var pi: ptr_uint = 0
    var locations_first = true
    var locations_count: ptr_uint = 0
    while pi < ctx.paths.len():
        let path_ptr = ctx.paths.get(pi) else:
            break
        let path = unsafe: read(path_ptr)
        pi += 1
        var si: ptr_uint = 1
        while si < path.steps.len():
            let step_ptr = path.steps.get(si) else:
                break
            let step = unsafe: read(step_ptr)
            let sym_ptr = ctx.facts.symbols.get(step.symbol_idx) else:
                si += 1
                continue
            let step_sym = unsafe: read(sym_ptr)
            var spaces = 2 + si * 2
            while spaces > 0:
                buf.push_byte(32)
                spaces -= 1
            write_padding(ref_of(buf), step_sym.qualified_name.as_str(), 26)
            if step.is_leaf:
                buf.append(primary_kind_label(step.leaf_kind))
            else:
                buf.append("Possible allocation")
            buf.append("\n")
            si += 1
    pi = 0
    while pi < ctx.paths.len() and locations_count < 8:
        let path_ptr = ctx.paths.get(pi) else:
            break
        let path = unsafe: read(path_ptr)
        pi += 1
        if path.steps.len() == 0:
            continue
        let last_ptr = path.steps.get(path.steps.len() - 1)
        if last_ptr != null:
            let leaf = unsafe: read(ptr[PathStep]<-last_ptr)
            if leaf.has_edge and locations_count < 8:
                let edge_ptr = ctx.facts.edges.get(leaf.edge_idx) else:
                    continue
                let edge = unsafe: read(edge_ptr)
                if locations_first:
                    buf.append("\n  Location\n")
                    locations_first = false
                buf.append("    ")
                buf.append(edge.path_rel.as_str())
                buf.push_byte(58)
                buf.append_format(f"#{edge.line}:#{edge.column}\n")
                locations_count += 1
    var di: ptr_uint = 0
    while di < summary.direct.len() and locations_count < 8:
        let site_ptr = summary.direct.get(di) else:
            break
        let site = unsafe: read(site_ptr)
        di += 1
        if locations_first:
            buf.append("\n  Location\n")
            locations_first = false
        buf.append("    ")
        buf.append(site.path_rel)
        if site.line > 0:
            buf.push_byte(58)
            buf.append_format(f"#{site.line}")
        buf.append("  ")
        buf.append(site.operation)
        buf.append("\n")
        locations_count += 1
    buf.append("\n  Confidence\n")
    if summary.mask != 0 or ctx.paths.len() > 0:
        buf.append("    Proven allocation on the reported path\n")
    else if complete:
        buf.append("    No allocation found in the analyzed body\n")
    else:
        buf.append("    Allocation sources are not fully known\n")
    if ctx.gaps.len() > 0:
        buf.append("\n  Coverage gaps\n")
        var gi: ptr_uint = 0
        while gi < ctx.gaps.len():
            let gp = ctx.gaps.get(gi) else:
                break
            unsafe:
                buf.append("    ")
                buf.append(read(gp).message.as_str())
                buf.append("\n")
            gi += 1
        if ctx.gaps_truncated:
            buf.append("    additional coverage gaps omitted\n")
    return explain_types.ExplainRender(ok = true, complete = complete, text = buf)


public function render_allocations(
    query: str,
    symbol_index: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    irp_opt: Option[ir.Program],
    json_mode: bool,
) -> explain_types.ExplainRender:
    if irp_opt.is_none():
        return render_allocations_failure(
            json_mode, snapshot, query, "explain/lowering-required",
            "allocations explanation requires lowered IR",
        )
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return render_allocations_failure(
            json_mode, snapshot, query, "explain/target-not-found",
            "symbol not found",
        )
    let symbol = unsafe: read(sym_ptr)
    if symbol.kind != "function" and symbol.kind != "method":
        var message = string.String.create()
        defer: message.release()
        message.append("explain supports function and method symbols, not ")
        message.append(symbol.kind)
        return render_allocations_failure(
            json_mode, snapshot, query, "explain/unsupported-target", message.as_str(),
        )
    if symbol.is_external:
        return render_allocations_failure(
            json_mode, snapshot, query, "explain/unsupported-target",
            "explain analyzes symbols in the target package, not external modules",
        )
    if not symbol.has_body:
        return render_allocations_failure(
            json_mode, snapshot, query, "explain/unsupported-target",
            "explain requires a symbol with a body",
        )
    let ir_program = irp_opt.unwrap()
    var ctx = AllocAnalysis(
        snapshot = snapshot,
        facts = facts,
        prog = ir_program,
        by_linkage = map_mod.Map[str, ptr_uint].create(),
        fn_facts = vec.Vec[FunctionIrFacts].create(),
        visit_stamp = vec.Vec[ptr_uint].create(),
        generation = 0,
        summary_cache = map_mod.Map[ptr_uint, ptr_uint].create(),
        summaries = vec.Vec[SymbolAllocSummary].create(),
        gaps = vec.Vec[explain_types.Gap].create(),
        gaps_truncated = false,
        paths = vec.Vec[AllocPath].create(),
        paths_truncated = false,
        stack = vec.Vec[ptr_uint].create(),
        path_stack = vec.Vec[PathStep].create(),
        path_strings = vec.Vec[string.String].create(),
    )
    defer: release_alloc_analysis(ref_of(ctx))
    var fi: ptr_uint = 0
    while fi < ctx.prog.functions.len:
        let fptr = unsafe: ctx.prog.functions.data + fi
        let func = unsafe: read(fptr)
        ctx.by_linkage.set(func.linkage_name, fi + 1)
        ctx.fn_facts.push(FunctionIrFacts(
            computed = false,
            direct = vec.Vec[AllocSite].create(),
            callees = vec.Vec[ptr_uint].create(),
            unknowns = vec.Vec[UnknownCall].create(),
        ))
        ctx.visit_stamp.push(0)
        fi += 1
    let summary_index = compute_symbol_summary(ref_of(ctx), symbol_index)
    let summary_ptr = ctx.summaries.get(summary_index) else:
        return render_allocations_failure(
            json_mode, snapshot, query, "explain/allocation-analysis-failed",
            "could not summarize lowered allocation facts",
        )
    let summary = unsafe: read(summary_ptr)
    if not summary.matched:
        return render_allocations_failure(
            json_mode, snapshot, query, "explain/no-lowered-instance",
            "no lowered IR instance matches this symbol",
        )
    var root_step = empty_step()
    root_step.symbol_idx = symbol_index
    ctx.path_stack.push(root_step)
    ctx.stack.push(symbol_index)
    visit_function_calls(ref_of(ctx), symbol_index, 1)
    let _ = ctx.stack.pop()
    let _ = ctx.path_stack.pop()
    if summary.direct_truncated:
        push_gap(
            ref_of(ctx), "explain/allocation-direct-limit",
            "direct allocation sites were truncated at the report limit",
        )
    if ctx.paths_truncated:
        push_gap(
            ref_of(ctx), "explain/allocation-path-limit",
            "allocation call paths were truncated at the report limit",
        )
    let final_complete = ctx.gaps.len() == 0 and not ctx.gaps_truncated and not ctx.paths_truncated
    if not json_mode:
        let rendered = render_allocations_human(query, symbol, ref_of(ctx), summary_index, final_complete)
        return rendered
    return render_allocations_json(
        query, symbol, ref_of(facts), ref_of(ctx), summary_index,
        final_complete, ref_of(snapshot),
    )


function render_allocations_json(
    query: str,
    symbol: symbols.Symbol,
    facts: ref[symbols.FactSet],
    ctx: ref[AllocAnalysis],
    summary_index: ptr_uint,
    complete: bool,
    snapshot: ref[snapshot_mod.Snapshot],
) -> explain_types.ExplainRender:
    let summary_ptr = ctx.summaries.get(summary_index) else:
        return explain_types.ExplainRender(
            ok = true, complete = complete, text = string.String.create(),
        )
    let summary = unsafe: read(summary_ptr)
    var output = string.String.create()
    explain_types.begin_explain_json(
        ref_of(output), "allocations", query, symbol, snapshot, complete,
    )
    var first = true
    inspect_json.key(ref_of(output), ref_of(first), "instances")
    output.push_byte(91)
    var ii: ptr_uint = 0
    while ii < summary.instances.len():
        if ii > 0:
            output.push_byte(44)
        let inst_slot = summary.instances.get(ii)
        if inst_slot == null:
            break
        inspect_json.value_string(ref_of(output), unsafe: read(inst_slot))
        ii += 1
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "direct_allocations")
    output.push_byte(91)
    var di: ptr_uint = 0
    while di < summary.direct.len():
        if di > 0:
            output.push_byte(44)
        let site_slot = summary.direct.get(di)
        if site_slot == null:
            break
        let site = unsafe: read(site_slot)
        di += 1
        write_alloc_site_json(ref_of(output), site)
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "paths")
    output.push_byte(91)
    var pi: ptr_uint = 0
    while pi < ctx.paths.len():
        let path_slot = ctx.paths.get(pi)
        if path_slot == null:
            break
        let path = unsafe: read(path_slot)
        pi += 1
        if pi > 1:
            output.push_byte(44)
        output.push_byte(123)
        var path_first = true
        inspect_json.key_string(
            ref_of(output), ref_of(path_first), "confidence", "proven",
        )
        inspect_json.key(ref_of(output), ref_of(path_first), "steps")
        output.push_byte(91)
        var si: ptr_uint = 0
        while si < path.steps.len():
            let step_slot = path.steps.get(si)
            if step_slot == null:
                break
            let step = unsafe: read(step_slot)
            let sym_ptr = facts.symbols.get(step.symbol_idx)
            if sym_ptr == null:
                break
            let step_sym = unsafe: read(sym_ptr)
            if si > 0:
                output.push_byte(44)
            si += 1
            output.push_byte(123)
            var step_first = true
            inspect_json.key_string(
                ref_of(output), ref_of(step_first), "symbol",
                step_sym.qualified_name.as_str(),
            )
            inspect_json.key_string(
                ref_of(output), ref_of(step_first), "kind", step_sym.kind,
            )
            inspect_json.key_string(
                ref_of(output), ref_of(step_first), "module",
                step_sym.module_name.as_str(),
            )
            inspect_json.key_bool(
                ref_of(output), ref_of(step_first), "external", step.external,
            )
            inspect_json.key(ref_of(output), ref_of(step_first), "call_site")
            if step.has_edge:
                let edge_ptr = facts.edges.get(step.edge_idx)
                if edge_ptr != null:
                    output_mod.write_edge_object(
                        ref_of(output), unsafe: read(ptr[symbols.Edge]<-edge_ptr),
                    )
                else:
                    inspect_json.value_null(ref_of(output))
            else:
                inspect_json.value_null(ref_of(output))
            inspect_json.key(ref_of(output), ref_of(step_first), "allocation")
            if step.is_leaf:
                output.push_byte(123)
                var leaf_first = true
                inspect_json.key_string(
                    ref_of(output), ref_of(leaf_first), "kind", step.leaf_kind,
                )
                inspect_json.key_string(
                    ref_of(output), ref_of(leaf_first), "operation",
                    step.leaf_operation,
                )
                inspect_json.key_string(
                    ref_of(output), ref_of(leaf_first), "detail", step.leaf_detail,
                )
                inspect_json.key_string(
                    ref_of(output), ref_of(leaf_first), "path", step.leaf_path,
                )
                inspect_json.key(ref_of(output), ref_of(leaf_first), "line")
                inspect_json.value_uint(ref_of(output), step.leaf_line)
                output.push_byte(125)
            else:
                inspect_json.value_null(ref_of(output))
            output.push_byte(125)
        output.push_byte(93)
        output.push_byte(125)
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "summary")
    output.push_byte(123)
    var sum_first = true
    inspect_json.key_bool(
        ref_of(output), ref_of(sum_first), "direct_allocation",
        summary.direct.len() > 0,
    )
    inspect_json.key_bool(
        ref_of(output), ref_of(sum_first), "may_allocate", summary.mask != 0,
    )
    append_kinds_array(ref_of(output), summary.mask, ref_of(sum_first))
    output.push_byte(125)
    explain_types.close_explain_json(ref_of(output), ctx.gaps)
    return explain_types.ExplainRender(ok = true, complete = complete, text = output)
