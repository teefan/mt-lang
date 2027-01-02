## Reference/call/type-use edge extraction from a Snapshot's parsed, checked
## AST.  Resolution consumes existing analysis tables (recorded expression
## types, module bindings projected by the symbol table) and never re-checks
## source or executes project code.

import std.string as string
import std.vec as vec

import mtc.inspect.source as inspect_source
import mtc.parser.ast as ast
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types


struct OwnerRef:
    module: str
    name: str
    ## "named", "dynamic", "none"
    kind: str


## A statically tracked callable value.  `targets` are direct target symbols;
## `dep_binding` and `dep_return` name a binding or a function return summary
## that still has to be merged by the fixed-point resolver.  `tainted` keeps
## unresolved escapes fail-closed.
struct CallableSource:
    targets: vec.Vec[ptr_uint]
    tainted: bool
    callable: bool
    dep_binding: Option[ptr_uint]
    dep_return: Option[ptr_uint]
    dep_field: Option[ptr_uint]


struct BindingHint:
    ## "none", "type", "named", "builtin", "type_param", "dynamic", "event", "callable"
    kind: str
    ty: types.Type
    module: str
    name: str
    iface: Option[ptr_uint]
    call_return: ptr[types.Type]?


struct CalleeInfo:
    ## "none", "function", "method", "field", "construction", "local",
    ## "dynamic", "event", "builtin", "unknown"
    kind: str
    symbol_index: ptr_uint
    binding_id: ptr_uint
    member_name: str
    iface: Option[ptr_uint]
    event: Option[ptr_uint]


struct EdgeRange:
    start: ptr_uint
    end: ptr_uint


struct BindingInfo:
    name: str
    hint: BindingHint
    source: CallableSource
    is_param: bool
    param_callee: Option[ptr_uint]
    param_index: ptr_uint


struct PendingSite:
    ## "local", "field", "dynamic", "receiver", "event-emit"
    kind_code: str
    template: symbols.Edge
    binding_id: ptr_uint
    field_idx: ptr_uint
    iface_idx: Option[ptr_uint]
    event_idx: Option[ptr_uint]
    member_name: str


struct PendingDowngrade:
    edge_start: ptr_uint
    edge_end: ptr_uint
    resolved_reason: str
    ## "binding", "transfer", "field", "return", "event"
    owner_kind: str
    owner_index: ptr_uint


struct FieldSummary:
    field_idx: ptr_uint
    observed: bool
    source: CallableSource


struct ParamTransfer:
    callee_idx: ptr_uint
    param_index: ptr_uint
    source: CallableSource


struct ReturnSummary:
    func_idx: ptr_uint
    observed: bool
    source: CallableSource


struct EventSummary:
    event_idx: ptr_uint
    observed: bool
    source: CallableSource


struct SharedResolution:
    bindings: vec.Vec[BindingInfo]
    pending: vec.Vec[PendingSite]
    downgrades: vec.Vec[PendingDowngrade]
    fields: vec.Vec[FieldSummary]
    transfers: vec.Vec[ParamTransfer]
    returns: vec.Vec[ReturnSummary]
    events: vec.Vec[EventSummary]
    tainted_types: vec.Vec[string.String]


function callable_source_create() -> CallableSource:
    return CallableSource(
        targets = vec.Vec[ptr_uint].create(),
        tainted = false,
        callable = false,
        dep_binding = Option[ptr_uint].none,
        dep_return = Option[ptr_uint].none,
        dep_field = Option[ptr_uint].none,
    )


function callable_source_release(src: ref[CallableSource]) -> void:
    src.targets.release()


function callable_source_add_target(src: ref[CallableSource], target: ptr_uint) -> bool:
    var index: ptr_uint = 0
    while index < src.targets.len():
        let item = src.targets.get(index) else:
            break
        if unsafe: read(item) == target:
            return false
        index += 1
    src.targets.push(target)
    return true


function callable_source_merge_into_impl(
    dst: ref[CallableSource],
    src: ref[CallableSource],
    taint_dep_conflicts: bool,
) -> bool:
    var changed = false
    var index: ptr_uint = 0
    while index < src.targets.len():
        let item = src.targets.get(index) else:
            break
        if callable_source_add_target(ref_of(dst), unsafe: read(item)):
            changed = true
        index += 1
    if src.tainted and not dst.tainted:
        dst.tainted = true
        changed = true
    if src.callable and not dst.callable:
        dst.callable = true
        changed = true
    match src.dep_binding:
        Option.some as sid:
            match dst.dep_binding:
                Option.some as did:
                    if (
                        did.value != sid.value
                        and taint_dep_conflicts
                        and not dst.tainted
                    ):
                        dst.tainted = true
                        changed = true
                Option.none:
                    dst.dep_binding = Option[ptr_uint].some(value = sid.value)
                    changed = true
        Option.none:
            pass
    match src.dep_return:
        Option.some as rid:
            match dst.dep_return:
                Option.some as did:
                    if (
                        did.value != rid.value
                        and taint_dep_conflicts
                        and not dst.tainted
                    ):
                        dst.tainted = true
                        changed = true
                Option.none:
                    dst.dep_return = Option[ptr_uint].some(value = rid.value)
                    changed = true
        Option.none:
            pass
    match src.dep_field:
        Option.some as fid:
            match dst.dep_field:
                Option.some as did:
                    if (
                        did.value != fid.value
                        and taint_dep_conflicts
                        and not dst.tainted
                    ):
                        dst.tainted = true
                        changed = true
                Option.none:
                    dst.dep_field = Option[ptr_uint].some(value = fid.value)
                    changed = true
        Option.none:
            pass
    return changed


function callable_source_merge_into(dst: ref[CallableSource], src: ref[CallableSource]) -> bool:
    return callable_source_merge_into_impl(dst, src, true)


function callable_source_has_value(src: ref[CallableSource]) -> bool:
    if src.targets.len() > 0 or src.tainted:
        return true
    match src.dep_binding:
        Option.some:
            return true
        Option.none:
            pass
    match src.dep_return:
        Option.some:
            return true
        Option.none:
            pass
    match src.dep_field:
        Option.some:
            return true
        Option.none:
            pass
    return false


function binding_hint_none() -> BindingHint:
    return BindingHint(
        kind = "none", ty = types.Type.ty_error, module = "", name = "",
        iface = Option[ptr_uint].none, call_return = null,
    )


function shared_resolution_create() -> SharedResolution:
    return SharedResolution(
        bindings = vec.Vec[BindingInfo].create(),
        pending = vec.Vec[PendingSite].create(),
        downgrades = vec.Vec[PendingDowngrade].create(),
        fields = vec.Vec[FieldSummary].create(),
        transfers = vec.Vec[ParamTransfer].create(),
        returns = vec.Vec[ReturnSummary].create(),
        events = vec.Vec[EventSummary].create(),
        tainted_types = vec.Vec[string.String].create(),
    )


function shared_resolution_release(shared: ref[SharedResolution]) -> void:
    var index: ptr_uint = 0
    while index < shared.bindings.len():
        let ptr = shared.bindings.get(index) else:
            break
        callable_source_release(ref_of(unsafe: read(ptr).source))
        index += 1
    shared.bindings.release()
    index = 0
    while index < shared.pending.len():
        let ptr = shared.pending.get(index) else:
            break
        release_edge_owned(ref_of(unsafe: read(ptr).template))
        index += 1
    shared.pending.release()
    shared.downgrades.release()
    index = 0
    while index < shared.fields.len():
        let ptr = shared.fields.get(index) else:
            break
        callable_source_release(ref_of(unsafe: read(ptr).source))
        index += 1
    shared.fields.release()
    index = 0
    while index < shared.transfers.len():
        let ptr = shared.transfers.get(index) else:
            break
        callable_source_release(ref_of(unsafe: read(ptr).source))
        index += 1
    shared.transfers.release()
    index = 0
    while index < shared.returns.len():
        let ptr = shared.returns.get(index) else:
            break
        callable_source_release(ref_of(unsafe: read(ptr).source))
        index += 1
    shared.returns.release()
    index = 0
    while index < shared.events.len():
        let ptr = shared.events.get(index) else:
            break
        callable_source_release(ref_of(unsafe: read(ptr).source))
        index += 1
    shared.events.release()
    index = 0
    while index < shared.tainted_types.len():
        let ptr = shared.tainted_types.get(index) else:
            break
        unsafe:
            read(ptr).release()
        index += 1
    shared.tainted_types.release()


function release_edge_owned(edge: ref[symbols.Edge]) -> void:
    edge.source.release()
    edge.target.release()
    edge.module_name.release()
    edge.path_rel.release()


function edge_clone(template: ref[symbols.Edge], target: str, certainty: str, reason: str) -> symbols.Edge:
    return symbols.Edge(
        source = string.String.from_str(template.source.as_str()),
        target = string.String.from_str(target),
        kind = template.kind,
        certainty = certainty,
        reason = reason,
        module_name = string.String.from_str(template.module_name.as_str()),
        path_rel = string.String.from_str(template.path_rel.as_str()),
        line = template.line,
        column = template.column,
        start_offset = template.start_offset,
        end_offset = template.end_offset,
    )


struct WalkContext:
    facts: ref[symbols.FactSet]
    snapshot: ref[snapshot_mod.Snapshot]
    module_index: ptr_uint
    module: ptr[snapshot_mod.ModuleInfo]
    mf: ptr[symbols.ModuleFacts]
    view: ref[inspect_source.SourceView]
    scopes: vec.Vec[vec.Vec[ptr_uint]]
    type_params: vec.Vec[str]
    container: string.String
    shared: ref[SharedResolution]


function walk_context_release(ctx: ref[WalkContext]) -> void:
    var index: ptr_uint = 0
    while index < ctx.scopes.len():
        let frame = ctx.scopes.get(index) else:
            break
        unsafe:
            read(frame).release()
        index += 1
    ctx.scopes.release()
    ctx.type_params.release()
    ctx.container.release()


function scope_enter(ctx: ref[WalkContext]) -> void:
    ctx.scopes.push(vec.Vec[ptr_uint].create())


function scope_leave(ctx: ref[WalkContext]) -> void:
    match ctx.scopes.pop():
        Option.some as frame:
            var owned = frame.value
            owned.release()
        Option.none:
            pass


function scope_bind_info(
    ctx: ref[WalkContext],
    name: str,
    hint: BindingHint,
    source: CallableSource,
    is_param: bool,
    param_callee: Option[ptr_uint],
    param_index: ptr_uint,
) -> ptr_uint:
    let id = ctx.shared.bindings.len()
    ctx.shared.bindings.push(BindingInfo(
        name = name,
        hint = hint,
        source = source,
        is_param = is_param,
        param_callee = param_callee,
        param_index = param_index,
    ))
    if name.len > 0 and not name.equal("_"):
        let top = ctx.scopes.last() else:
            scope_enter(ref_of(ctx))
            let created = ctx.scopes.last() else:
                return id
            unsafe:
                read(created).push(id)
            return id
        unsafe:
            read(top).push(id)
    return id


function scope_bind(ctx: ref[WalkContext], name: str) -> void:
    let _ = scope_bind_info(
        ref_of(ctx), name, binding_hint_none(), callable_source_create(),
        false, Option[ptr_uint].none, ptr_uint<-0,
    )


function scope_lookup_binding(ctx: ref[WalkContext], name: str) -> Option[ptr_uint]:
    var index = ctx.scopes.len()
    while index > 0:
        index -= 1
        let frame_ptr = ctx.scopes.get(index) else:
            break
        let frame = unsafe: read(frame_ptr)
        var item_index = frame.len()
        while item_index > 0:
            item_index -= 1
            let item = frame.get(item_index) else:
                break
            let id = unsafe: read(item)
            let binding = ctx.shared.bindings.get(id) else:
                continue
            if unsafe: read(binding).name.equal(name):
                return Option[ptr_uint].some(value = id)
    return Option[ptr_uint].none


function scope_is_local(ctx: ref[WalkContext], name: str) -> bool:
    match scope_lookup_binding(ref_of(ctx), name):
        Option.some:
            return true
        Option.none:
            return false


function type_params_enter(ctx: ref[WalkContext]) -> ptr_uint:
    return ctx.type_params.len()


function type_params_leave(ctx: ref[WalkContext], saved: ptr_uint) -> void:
    while ctx.type_params.len() > saved:
        let _ = ctx.type_params.pop()


function bind_type_params(ctx: ref[WalkContext], params: span[ast.TypeParam]) -> void:
    var index: ptr_uint = 0
    while index < params.len:
        let param = unsafe: read(params.data + index)
        ctx.type_params.push(param.name)
        index += 1


function type_param_is_active(ctx: ref[WalkContext], name: str) -> bool:
    var index: ptr_uint = 0
    while index < ctx.type_params.len():
        let item = ctx.type_params.get(index) else:
            break
        if unsafe: read(item).equal(name):
            return true
        index += 1
    return false


function container_set(ctx: ref[WalkContext], qualified: str) -> void:
    ctx.container.release()
    ctx.container = string.String.from_str(qualified)


function emit_edge(
    ctx: ref[WalkContext],
    target: str,
    kind: str,
    certainty: str,
    reason: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
) -> void:
    var start: ptr_uint = 0
    var end: ptr_uint = 0
    if line > 0:
        start = inspect_source.line_column_offset(ctx.view, line, column)
        end = start + length
        if end > ctx.view.source.len:
            end = ctx.view.source.len
    let sym = unsafe: read(ctx.module)
    ctx.facts.edges.push(symbols.Edge(
        source = string.String.from_str(ctx.container.as_str()),
        target = string.String.from_str(target),
        kind = kind,
        certainty = certainty,
        reason = reason,
        module_name = string.String.from_str(sym.name),
        path_rel = string.String.from_str(sym.path_rel.as_str()),
        line = line,
        column = column,
        start_offset = start,
        end_offset = end,
    ))


function fact_symbol_ptr(facts: ref[symbols.FactSet], index: ptr_uint) -> ptr[symbols.Symbol]:
    let found = facts.symbols.get(index) else:
        fatal(c"query.refs missing symbol")
    return found


function recorded_expr_type(ctx: ref[WalkContext], ep: ptr[ast.Expr]) -> types.Type:
    let sym = unsafe: read(ctx.module)
    let analysis = unsafe: read(sym.analysis)
    let key = unsafe: reinterpret[ptr_uint](ep)
    let found = analysis.resolved_expr_types.get(key) else:
        return types.Type.ty_error
    return unsafe: read(found)


function emit_symbol_edge_by_index(
    ctx: ref[WalkContext],
    index: ptr_uint,
    kind: str,
    certainty: str,
    reason: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
) -> void:
    let sym_ptr = ctx.facts.symbols.get(index) else:
        return
    let sym = unsafe: read(sym_ptr)
    emit_edge(
        ref_of(ctx), sym.qualified_name.as_str(), kind, certainty, reason,
        line, column, length,
    )


function is_builtin_type_name(name: str) -> bool:
    if analyzer.is_primitive_type_name(name):
        return true
    if (
        name.equal("str") or name.equal("ptr") or name.equal("const_ptr")
        or name.equal("own") or name.equal("ref") or name.equal("span")
        or name.equal("const_span") or name.equal("array") or name.equal("str_buffer")
        or name.equal("atomic") or name.equal("Task") or name.equal("Option")
        or name.equal("Result") or name.equal("SoA") or name.equal("simd")
    ):
        return true
    return false


function owner_from_type(
    ctx: ref[WalkContext],
    t: types.Type,
    depth: ptr_uint,
) -> OwnerRef:
    if depth > 8:
        return OwnerRef(module = "", name = "", kind = "none")
    match t:
        types.Type.ty_named as n:
            let payload = unsafe: read(n.payload)
            var module_name = payload.module_name
            if module_name.len == 0:
                module_name = unsafe: read(ctx.module).name
            return OwnerRef(module = module_name, name = payload.name, kind = "named")
        types.Type.ty_imported as im:
            let payload = unsafe: read(im.payload)
            return OwnerRef(module = payload.module_name, name = payload.name, kind = "named")
        types.Type.ty_opaque as op:
            let payload = unsafe: read(op.payload)
            return OwnerRef(module = payload.module_name, name = payload.name, kind = "named")
        types.Type.ty_primitive as p:
            return OwnerRef(module = "", name = p.name, kind = "named")
        types.Type.ty_str:
            return OwnerRef(module = "", name = "str", kind = "named")
        types.Type.ty_generic as g:
            let payload = unsafe: read(g.payload)
            if payload.name.equal("Option"):
                return OwnerRef(module = "std.option", name = "Option", kind = "named")
            if payload.name.equal("Result"):
                return OwnerRef(module = "std.result", name = "Result", kind = "named")
            return OwnerRef(module = "", name = payload.name, kind = "named")
        types.Type.ty_nullable as nl:
            return owner_from_type(ctx, unsafe: read(nl.base), depth + 1)
        types.Type.ty_dyn:
            return OwnerRef(module = "", name = "", kind = "dynamic")
        types.Type.ty_dyn_vtable:
            return OwnerRef(module = "", name = "", kind = "dynamic")
        types.Type.ty_var as v:
            return OwnerRef(module = "", name = v.name, kind = "type_param")
        types.Type.ty_event as ev:
            let payload = unsafe: read(ev.payload)
            return OwnerRef(module = "", name = payload.name, kind = "event")
        _:
            return OwnerRef(module = "", name = "", kind = "none")


function owner_type_text(ctx: ref[WalkContext], owner: OwnerRef) -> string.String:
    var result = string.String.create()
    if owner.kind == "named" and owner.module.len > 0:
        result.append(owner.module)
        result.push_byte(46)
    result.append(owner.name)
    return result


function project_pointer_type(t: types.Type) -> Option[types.Type]:
    match t:
        types.Type.ty_generic as g:
            let payload = unsafe: read(g.payload)
            if (
                (payload.name.equal("ptr") or payload.name.equal("own")
                    or payload.name.equal("const_ptr")) and payload.args.len >= 1
            ):
                return Option[types.Type].some(value = unsafe: read(payload.args.data + 0))
            if payload.name.equal("ref") and payload.args.len >= 1:
                return Option[types.Type].some(
                    value = unsafe: read(payload.args.data + (payload.args.len - 1)),
                )
        types.Type.ty_nullable as nl:
            return project_pointer_type(unsafe: read(nl.base))
        _:
            pass
    return Option[types.Type].none


function method_lookup_text(ctx: ref[WalkContext], text: str, method_name: str) -> Option[ptr_uint]:
    match symbols.find_method_symbol(ctx.facts, text, method_name):
        Option.some as found:
            return Option[ptr_uint].some(value = found.value)
        Option.none:
            pass
    # Bare type-name fallback (`str`, `ptr`, `Vec` when the receiver arrived
    # without its declaring module).
    var dot: Option[ptr_uint] = Option[ptr_uint].none
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 46:
            dot = Option[ptr_uint].some(value = index)
        index += 1
    match dot:
        Option.some as at:
            let tail = text.slice(at.value + 1, text.len - at.value - 1)
            return symbols.find_method_by_type_name(ctx.facts, tail, method_name)
        Option.none:
            return Option[ptr_uint].none


function resolve_method_for_type(
    ctx: ref[WalkContext],
    t: types.Type,
    method_name: str,
    depth: ptr_uint,
) -> Option[ptr_uint]:
    if depth > 8:
        return Option[ptr_uint].none
    let owner = owner_from_type(ctx, t, 0)
    if owner.kind == "named" and owner.name.len > 0:
        var text = owner_type_text(ref_of(ctx), owner)
        defer: text.release()
        match method_lookup_text(ref_of(ctx), text.as_str(), method_name):
            Option.some as found:
                return Option[ptr_uint].some(value = found.value)
            Option.none:
                pass
    match project_pointer_type(t):
        Option.some as element:
            return resolve_method_for_type(ref_of(ctx), element.value, method_name, depth + 1)
        Option.none:
            pass
    return Option[ptr_uint].none


function type_is_builtin_receiver(t: types.Type, depth: ptr_uint) -> bool:
    if depth > 8:
        return false
    match t:
        types.Type.ty_primitive:
            return true
        types.Type.ty_str:
            return true
        types.Type.ty_generic as g:
            let payload = unsafe: read(g.payload)
            if is_builtin_type_name(payload.name):
                return true
            return false
        types.Type.ty_nullable as nl:
            return type_is_builtin_receiver(unsafe: read(nl.base), depth + 1)
        _:
            return false


function resolve_field_symbol(
    ctx: ref[WalkContext],
    owner_type: str,
    member_name: str,
) -> Option[ptr_uint]:
    var qname = string.String.create()
    defer: qname.release()
    qname.append(owner_type)
    qname.push_byte(46)
    qname.append(member_name)
    return ctx.facts.find_qname(qname.as_str())


function type_is_callable(t: types.Type) -> bool:
    match t:
        types.Type.ty_function:
            return true
        types.Type.ty_nullable as nl:
            return type_is_callable(unsafe: read(nl.base))
        _:
            return false


function resolve_dynamic_interface_text(ctx: ref[WalkContext], text: str) -> Option[ptr_uint]:
    if text.len == 0:
        return Option[ptr_uint].none
    match ctx.facts.find_qname(text):
        Option.some as found:
            let sym_ptr = fact_symbol_ptr(ctx.facts, found.value)
            if unsafe: read(sym_ptr).kind == "interface":
                return Option[ptr_uint].some(value = found.value)
            return Option[ptr_uint].none
        Option.none:
            pass
    let module_name = unsafe: read(ctx.module).name
    var current_q = string.String.create()
    defer: current_q.release()
    current_q.append(module_name)
    current_q.push_byte(46)
    current_q.append(text)
    match ctx.facts.find_qname(current_q.as_str()):
        Option.some as found:
            let sym_ptr = fact_symbol_ptr(ctx.facts, found.value)
            if unsafe: read(sym_ptr).kind == "interface":
                return Option[ptr_uint].some(value = found.value)
        Option.none:
            pass
    var dot: ptr_uint = 0
    var found_dot = false
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 46:
            dot = index
            found_dot = true
            break
        index += 1
    if found_dot:
        let alias = text.slice(0, dot)
        let rest = text.slice(dot + 1, text.len - dot - 1)
        let mf = unsafe: read(ctx.mf)
        let target_ptr = mf.imports.get(alias)
        if target_ptr != null:
            let target_index = unsafe: read(target_ptr)
            let modinfo_ptr = ctx.snapshot.modules.get(target_index)
            if modinfo_ptr != null:
                let target_name = unsafe: read(modinfo_ptr).name
                var q = string.String.create()
                defer: q.release()
                q.append(target_name)
                q.push_byte(46)
                q.append(rest)
                match ctx.facts.find_qname(q.as_str()):
                    Option.some as found:
                        let sym_ptr = fact_symbol_ptr(ctx.facts, found.value)
                        if unsafe: read(sym_ptr).kind == "interface":
                            return Option[ptr_uint].some(value = found.value)
                    Option.none:
                        pass
    return Option[ptr_uint].none


function hint_from_type(ctx: ref[WalkContext], t: types.Type) -> BindingHint:
    match t:
        types.Type.ty_primitive as p:
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = "", name = p.name,
                iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_str:
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = "", name = "str",
                iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_var as v:
            return BindingHint(
                kind = "type_param", ty = types.Type.ty_error, module = "", name = v.name,
                iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_function as f:
            let payload = unsafe: read(f.payload)
            return BindingHint(
                kind = "callable", ty = t, module = "", name = payload.name,
                iface = Option[ptr_uint].none, call_return = payload.return_type,
            )
        types.Type.ty_event as ev:
            let payload = unsafe: read(ev.payload)
            return BindingHint(
                kind = "event", ty = t, module = "", name = payload.name,
                iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_nullable as nl:
            return hint_from_type(ref_of(ctx), unsafe: read(nl.base))
        types.Type.ty_dyn as d:
            let payload = unsafe: read(d.payload)
            let iface = resolve_dynamic_interface_text(ref_of(ctx), payload.iface)
            return BindingHint(
                kind = "dynamic", ty = t, module = "", name = payload.iface,
                iface = iface, call_return = null,
            )
        types.Type.ty_dyn_vtable as d:
            let payload = unsafe: read(d.payload)
            let iface = resolve_dynamic_interface_text(ref_of(ctx), payload.interface_name)
            return BindingHint(
                kind = "dynamic", ty = t, module = "", name = payload.interface_name,
                iface = iface, call_return = null,
            )
        types.Type.ty_named as n:
            let payload = unsafe: read(n.payload)
            var module_name = payload.module_name
            if module_name.len == 0:
                module_name = unsafe: read(ctx.module).name
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = module_name,
                name = payload.name, iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_imported as im:
            let payload = unsafe: read(im.payload)
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = payload.module_name,
                name = payload.name, iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_opaque as op:
            let payload = unsafe: read(op.payload)
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = payload.module_name,
                name = payload.name, iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_generic as g:
            match project_pointer_type(t):
                Option.some as element:
                    return hint_from_type(ref_of(ctx), element.value)
                Option.none:
                    pass
            let payload = unsafe: read(g.payload)
            if payload.name.equal("Option"):
                return BindingHint(
                    kind = "named", ty = types.Type.ty_error, module = "std.option",
                    name = "Option", iface = Option[ptr_uint].none, call_return = null,
                )
            if payload.name.equal("Result"):
                return BindingHint(
                    kind = "named", ty = types.Type.ty_error, module = "std.result",
                    name = "Result", iface = Option[ptr_uint].none, call_return = null,
                )
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = "", name = payload.name,
                iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_tuple:
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = "", name = "tuple",
                iface = Option[ptr_uint].none, call_return = null,
            )
        types.Type.ty_variant_arm_payload as v:
            let payload = unsafe: read(v.payload)
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = payload.module_name,
                name = payload.variant_name, iface = Option[ptr_uint].none, call_return = null,
            )
        _:
            return binding_hint_none()


function hint_from_type_symbol(ctx: ref[WalkContext], symbol_index: ptr_uint) -> BindingHint:
    let sym = unsafe: read(fact_symbol_ptr(ctx.facts, symbol_index))
    if sym.kind == "type_alias":
        match ctx.facts.find_module(sym.module_name.as_str()):
            Option.some as module_index:
                let modinfo_ptr = ctx.snapshot.modules.get(module_index.value) else:
                    return binding_hint_none()
                let modinfo = unsafe: read(modinfo_ptr)
                let analysis = unsafe: read(modinfo.analysis)
                let alias_ptr = analysis.type_alias_types.get(sym.name.as_str()) else:
                    return binding_hint_none()
                return hint_from_type(ref_of(ctx), unsafe: read(alias_ptr))
            Option.none:
                return binding_hint_none()
    if is_type_kind(sym.kind) or sym.kind == "interface":
        return BindingHint(
            kind = "named", ty = types.Type.ty_error, module = "",
            name = sym.qualified_name.as_str(),
            iface = Option[ptr_uint].none, call_return = null,
        )
    return binding_hint_none()


function hint_from_type_ref(ctx: ref[WalkContext], tref: ast.TypeRef) -> BindingHint:
    if tref.is_dyn:
        let iface = resolve_type_qname(ref_of(ctx), tref.dyn_interface)
        var iface_name = ""
        if tref.dyn_interface.parts.len > 0:
            iface_name = unsafe: read(tref.dyn_interface.parts.data + (tref.dyn_interface.parts.len - 1))
        return BindingHint(
            kind = "dynamic", ty = types.Type.ty_error, module = "", name = iface_name,
            iface = iface, call_return = null,
        )
    if tref.is_fn or tref.is_proc:
        return BindingHint(
            kind = "callable", ty = types.Type.ty_error, module = "", name = "",
            iface = Option[ptr_uint].none, call_return = null,
        )
    if tref.is_tuple:
        return BindingHint(
            kind = "named", ty = types.Type.ty_error, module = "", name = "tuple",
            iface = Option[ptr_uint].none, call_return = null,
        )
    if tref.name.parts.len == 1:
        let name = unsafe: read(tref.name.parts.data + 0)
        if type_param_is_active(ref_of(ctx), name):
            return BindingHint(
                kind = "type_param", ty = types.Type.ty_error, module = "", name = name,
                iface = Option[ptr_uint].none, call_return = null,
            )
        if (
            name.equal("ptr") or name.equal("own") or name.equal("const_ptr")
            or name.equal("ref") or name.equal("span") or name.equal("const_span")
            or name.equal("atomic") or name.equal("Option") or name.equal("Result")
            or name.equal("array") or name.equal("str_buffer") or name.equal("Task")
            or name.equal("SoA") or name.equal("simd")
        ):
            if tref.arguments.len > 0:
                if (
                    name.equal("ptr") or name.equal("own") or name.equal("const_ptr")
                ):
                    return hint_from_type_ref(
                        ref_of(ctx), unsafe: read(tref.arguments.data + 0),
                    )
                if (
                    name.equal("ref") or name.equal("span") or name.equal("const_span")
                    or name.equal("Option") or name.equal("Result") or name.equal("Task")
                    or name.equal("SoA")
                ):
                    return hint_from_type_ref(
                        ref_of(ctx),
                        unsafe: read(tref.arguments.data + (tref.arguments.len - 1)),
                    )
            if name.equal("Option"):
                return BindingHint(
                    kind = "named", ty = types.Type.ty_error, module = "std.option",
                    name = "Option", iface = Option[ptr_uint].none, call_return = null,
                )
            if name.equal("Result"):
                return BindingHint(
                    kind = "named", ty = types.Type.ty_error, module = "std.result",
                    name = "Result", iface = Option[ptr_uint].none, call_return = null,
                )
            return BindingHint(
                kind = "named", ty = types.Type.ty_error, module = "", name = name,
                iface = Option[ptr_uint].none, call_return = null,
            )
    match resolve_type_qname(ref_of(ctx), tref.name):
        Option.some as found:
            return hint_from_type_symbol(ref_of(ctx), found.value)
        Option.none:
            return binding_hint_none()


function owner_text_for_hint(hint: BindingHint) -> string.String:
    var result = string.String.create()
    if hint.module.len > 0:
        result.append(hint.module)
        result.push_byte(46)
    result.append(hint.name)
    return result


function hint_resolve_method(
    ctx: ref[WalkContext],
    hint: BindingHint,
    member_name: str,
) -> Option[ptr_uint]:
    if hint.kind == "type":
        return resolve_method_for_type(ref_of(ctx), hint.ty, member_name, 0)
    if hint.kind == "named":
        var text = owner_text_for_hint(hint)
        defer: text.release()
        return method_lookup_text(ref_of(ctx), text.as_str(), member_name)
    return Option[ptr_uint].none


function hint_resolve_field(
    ctx: ref[WalkContext],
    hint: BindingHint,
    member_name: str,
) -> Option[ptr_uint]:
    if hint.kind == "type":
        let owner = owner_from_type(ref_of(ctx), hint.ty, 0)
        if owner.kind == "named" and owner.name.len > 0:
            var text = owner_type_text(ref_of(ctx), owner)
            defer: text.release()
            return resolve_field_symbol(ref_of(ctx), text.as_str(), member_name)
        return Option[ptr_uint].none
    if hint.kind == "named":
        var text = owner_text_for_hint(hint)
        defer: text.release()
        return resolve_field_symbol(ref_of(ctx), text.as_str(), member_name)
    return Option[ptr_uint].none


function hint_is_builtin_receiver(hint: BindingHint) -> bool:
    if hint.kind == "type":
        return type_is_builtin_receiver(hint.ty, 0)
    if hint.kind == "named" and hint.module.len == 0:
        return is_builtin_type_name(hint.name)
    return false


function hint_from_binding(ctx: ref[WalkContext], binding_id: ptr_uint) -> BindingHint:
    let binding = ctx.shared.bindings.get(binding_id) else:
        return binding_hint_none()
    return unsafe: read(binding).hint


function receiver_identifier_hint(ctx: ref[WalkContext], receiver: ptr[ast.Expr]) -> BindingHint:
    unsafe:
        match read(receiver):
            ast.Expr.expr_identifier as id:
                match scope_lookup_binding(ref_of(ctx), id.name):
                    Option.some as found:
                        return hint_from_binding(ref_of(ctx), found.value)
                    Option.none:
                        pass
            _:
                pass
    return binding_hint_none()


function expression_identifier_hint(ctx: ref[WalkContext], ep: ptr[ast.Expr]) -> BindingHint:
    return receiver_identifier_hint(ref_of(ctx), ep)


function recorded_owner_hint(ctx: ref[WalkContext], receiver: ptr[ast.Expr]) -> BindingHint:
    let recv_ty = recorded_expr_type(ref_of(ctx), receiver)
    match recv_ty:
        types.Type.ty_error:
            pass
        _:
            return hint_from_type(ref_of(ctx), recv_ty)
    return receiver_identifier_hint(ref_of(ctx), receiver)


function fn_sig_lookup(ctx: ref[WalkContext], symbol_index: ptr_uint) -> Option[analyzer.FnSig]:
    let sym = unsafe: read(fact_symbol_ptr(ctx.facts, symbol_index))
    match ctx.facts.find_module(sym.module_name.as_str()):
        Option.some as module_index:
            let modinfo_ptr = ctx.snapshot.modules.get(module_index.value) else:
                return Option[analyzer.FnSig].none()
            let modinfo = unsafe: read(modinfo_ptr)
            let analysis = unsafe: read(modinfo.analysis)
            if sym.kind == "function":
                let sig_ptr = analysis.functions.get(sym.name.as_str()) else:
                    return Option[analyzer.FnSig].none()
                return Option[analyzer.FnSig].some(value = unsafe: read(sig_ptr))
            if sym.kind == "method":
                var key = string.String.create()
                defer: key.release()
                key.append(sym.owner_type.as_str())
                key.push_byte(46)
                key.append(sym.name.as_str())
                let sig_ptr = analysis.method_sigs.get(key.as_str()) else:
                    var short_key = string.String.create()
                    defer: short_key.release()
                    let owner_text = sym.owner_type.as_str()
                    var short_start: ptr_uint = 0
                    var scan: ptr_uint = 0
                    while scan < owner_text.len:
                        if owner_text.byte_at(scan) == 46:
                            short_start = scan + 1
                        scan += 1
                    short_key.append(owner_text.slice(short_start, owner_text.len - short_start))
                    short_key.push_byte(46)
                    short_key.append(sym.name.as_str())
                    let short_ptr = analysis.method_sigs.get(short_key.as_str()) else:
                        return Option[analyzer.FnSig].none()
                    return Option[analyzer.FnSig].some(value = unsafe: read(short_ptr))
                return Option[analyzer.FnSig].some(value = unsafe: read(sig_ptr))
        Option.none:
            pass
    return Option[analyzer.FnSig].none()


function current_function_symbol(ctx: ref[WalkContext]) -> Option[ptr_uint]:
    return ctx.facts.find_qname(ctx.container.as_str())


function field_entry_lookup(
    ctx: ref[WalkContext],
    symbol_index: ptr_uint,
    field_name: str,
) -> Option[ptr[analyzer.FieldEntry]]:
    let sym = unsafe: read(fact_symbol_ptr(ctx.facts, symbol_index))
    match ctx.facts.find_module(sym.module_name.as_str()):
        Option.some as module_index:
            let modinfo_ptr = ctx.snapshot.modules.get(module_index.value) else:
                return Option[ptr[analyzer.FieldEntry]].none()
            let modinfo = unsafe: read(modinfo_ptr)
            let analysis = unsafe: read(modinfo.analysis)
            let fields_ptr = analysis.structs.get(sym.name.as_str()) else:
                return Option[ptr[analyzer.FieldEntry]].none()
            let fields = unsafe: read(fields_ptr)
            var index: ptr_uint = 0
            while index < fields.len:
                if unsafe: read(fields.data + index).name.equal(field_name):
                    return Option[ptr[analyzer.FieldEntry]].some(value = unsafe: fields.data + index)
                index += 1
        Option.none:
            pass
    return Option[ptr[analyzer.FieldEntry]].none()


function struct_fields_lookup(
    ctx: ref[WalkContext],
    symbol_index: ptr_uint,
) -> span[analyzer.FieldEntry]:
    let sym = unsafe: read(fact_symbol_ptr(ctx.facts, symbol_index))
    match ctx.facts.find_module(sym.module_name.as_str()):
        Option.some as module_index:
            let modinfo_ptr = ctx.snapshot.modules.get(module_index.value) else:
                return span[analyzer.FieldEntry]()
            let modinfo = unsafe: read(modinfo_ptr)
            let analysis = unsafe: read(modinfo.analysis)
            let fields_ptr = analysis.structs.get(sym.name.as_str()) else:
                return span[analyzer.FieldEntry]()
            return unsafe: read(fields_ptr)
        Option.none:
            pass
    return span[analyzer.FieldEntry]()


function resolve_type_text_qname_text(ctx: ref[WalkContext], text: str) -> Option[ptr_uint]:
    return resolve_dynamic_interface_text(ref_of(ctx), text)


function callee_info_none() -> CalleeInfo:
    return CalleeInfo(
        kind = "none", symbol_index = ptr_uint<-0, binding_id = ptr_uint<-0,
        member_name = "", iface = Option[ptr_uint].none, event = Option[ptr_uint].none,
    )


function event_symbol_for_receiver(
    ctx: ref[WalkContext],
    receiver: ptr[ast.Expr],
    recv_ty: types.Type,
) -> Option[ptr_uint]:
    var event_name = ""
    match recv_ty:
        types.Type.ty_event as ev:
            let payload = unsafe: read(ev.payload)
            event_name = payload.name
        _:
            pass
    if event_name.len == 0:
        unsafe:
            match read(receiver):
                ast.Expr.expr_identifier as id:
                    if not scope_is_local(ref_of(ctx), id.name):
                        event_name = id.name
                _:
                    pass
    if event_name.len == 0:
        return Option[ptr_uint].none
    match ctx.facts.find_qname(event_name):
        Option.some as found:
            let sym_ptr = fact_symbol_ptr(ctx.facts, found.value)
            if unsafe: read(sym_ptr).kind == "event":
                return Option[ptr_uint].some(value = found.value)
        Option.none:
            pass
    let module_name = unsafe: read(ctx.module).name
    var qualified = string.String.create()
    defer: qualified.release()
    qualified.append(module_name)
    qualified.push_byte(46)
    qualified.append(event_name)
    match ctx.facts.find_qname(qualified.as_str()):
        Option.some as found:
            let sym_ptr = fact_symbol_ptr(ctx.facts, found.value)
            if unsafe: read(sym_ptr).kind == "event":
                return Option[ptr_uint].some(value = found.value)
        Option.none:
            pass
    let mf = unsafe: read(ctx.mf)
    let value_ptr = mf.values.get(event_name)
    if value_ptr != null:
        let value_index = unsafe: read(value_ptr)
        let sym_ptr = fact_symbol_ptr(ctx.facts, value_index)
        if unsafe: read(sym_ptr).kind == "event":
            return Option[ptr_uint].some(value = value_index)
    return Option[ptr_uint].none


function dynamic_interface_for_type(ctx: ref[WalkContext], t: types.Type) -> Option[ptr_uint]:
    match t:
        types.Type.ty_dyn as d:
            let payload = unsafe: read(d.payload)
            return resolve_dynamic_interface_text(ref_of(ctx), payload.iface)
        types.Type.ty_dyn_vtable as d:
            let payload = unsafe: read(d.payload)
            return resolve_dynamic_interface_text(ref_of(ctx), payload.interface_name)
        types.Type.ty_nullable as nl:
            return dynamic_interface_for_type(ref_of(ctx), unsafe: read(nl.base))
        _:
            return Option[ptr_uint].none()


function peek_callee_info(ctx: ref[WalkContext], callee: ptr[ast.Expr]) -> CalleeInfo:
    match unsafe: read(callee):
        ast.Expr.expr_specialization as sp:
            return peek_callee_info(ref_of(ctx), sp.callee)
        ast.Expr.expr_unsafe as u:
            return peek_callee_info(ref_of(ctx), u.expression)
        ast.Expr.expr_named as named:
            return peek_callee_info(ref_of(ctx), named.value)
        ast.Expr.expr_identifier as id:
            match scope_lookup_binding(ref_of(ctx), id.name):
                Option.some as found:
                    var info = callee_info_none()
                    info.kind = "local"
                    info.binding_id = found.value
                    info.member_name = id.name
                    return info
                Option.none:
                    pass
            let mf = unsafe: read(ctx.mf)
            let fn_index = mf.functions.get(id.name)
            if fn_index != null:
                var info = callee_info_none()
                info.kind = "function"
                info.symbol_index = unsafe: read(fn_index)
                return info
            let type_index = mf.types.get(id.name)
            if type_index != null:
                var info = callee_info_none()
                info.kind = "construction"
                info.symbol_index = unsafe: read(type_index)
                return info
            if is_builtin_call_like(id.name):
                var info = callee_info_none()
                info.kind = "builtin"
                info.member_name = id.name
                return info
            return callee_info_none()
        ast.Expr.expr_member_access as ma:
            match imported_alias_module(ref_of(ctx), ma.receiver):
                Option.some as target_module:
                    let mf2_ptr = ctx.facts.modules.get(target_module.value) else:
                        return callee_info_none()
                    let mf2 = unsafe: read(mf2_ptr)
                    let fn_index = mf2.functions.get(ma.member_name)
                    if fn_index != null:
                        var info = callee_info_none()
                        info.kind = "function"
                        info.symbol_index = unsafe: read(fn_index)
                        return info
                    let type_index = mf2.types.get(ma.member_name)
                    if type_index != null:
                        var info = callee_info_none()
                        info.kind = "construction"
                        info.symbol_index = unsafe: read(type_index)
                        return info
                    return callee_info_none()
                Option.none:
                    pass
            # Static type receiver: `Type.method(...)`.
            match resolve_type_expr(ref_of(ctx), ma.receiver):
                Option.some as receiver_text:
                    let owner_text = receiver_text.value
                    match method_lookup_text(ref_of(ctx), owner_text.as_str(), ma.member_name):
                        Option.some as found:
                            let info = callee_info_none()
                            var result = info
                            result.kind = "method"
                            result.symbol_index = found.value
                            return result
                        Option.none:
                            pass
                    match find_static_member_symbol(ref_of(ctx), owner_text.as_str(), ma.member_name):
                        Option.some as found:
                            let member_sym = unsafe: read(fact_symbol_ptr(ctx.facts, found.value))
                            if member_sym.kind == "field":
                                var info = callee_info_none()
                                info.kind = "field"
                                info.symbol_index = found.value
                                info.member_name = ma.member_name
                                return info
                        Option.none:
                            pass
                    match ctx.facts.find_qname(owner_text.as_str()):
                        Option.some as owner_symbol:
                            if is_type_kind(unsafe: read(fact_symbol_ptr(ctx.facts, owner_symbol.value)).kind):
                                var info = callee_info_none()
                                info.kind = "construction"
                                info.symbol_index = owner_symbol.value
                                return info
                        Option.none:
                            pass
                    var info = callee_info_none()
                    info.kind = "unknown"
                    info.member_name = ma.member_name
                    return info
                Option.none:
                    pass
            let recv_ty = recorded_expr_type(ref_of(ctx), ma.receiver)
            match event_symbol_for_receiver(ref_of(ctx), ma.receiver, recv_ty):
                Option.some as event_index:
                    var info = callee_info_none()
                    info.kind = "event"
                    info.event = Option[ptr_uint].some(value = event_index.value)
                    info.member_name = ma.member_name
                    return info
                Option.none:
                    pass
            match resolve_method_for_type(ref_of(ctx), recv_ty, ma.member_name, 0):
                Option.some as found:
                    var info = callee_info_none()
                    info.kind = "method"
                    info.symbol_index = found.value
                    return info
                Option.none:
                    pass
            let owner = owner_from_type(ref_of(ctx), recv_ty, 0)
            if owner.kind == "dynamic":
                var info = callee_info_none()
                info.kind = "dynamic"
                info.iface = dynamic_interface_for_type(ref_of(ctx), recv_ty)
                info.member_name = ma.member_name
                return info
            if owner.kind == "named" and owner.name.len > 0:
                var text = owner_type_text(ref_of(ctx), owner)
                defer: text.release()
                match resolve_field_symbol(ref_of(ctx), text.as_str(), ma.member_name):
                    Option.some as field_index:
                        var info = callee_info_none()
                        info.kind = "field"
                        info.symbol_index = field_index.value
                        info.member_name = ma.member_name
                        return info
                    Option.none:
                        pass
                if ma.member_name.equal("with") or type_is_builtin_receiver(recv_ty, 0):
                    var info = callee_info_none()
                    info.kind = "builtin"
                    info.member_name = ma.member_name
                    return info
            # Missing/opaque receiver type: use lexical binding hints.
            let hint = recorded_owner_hint(ref_of(ctx), ma.receiver)
            if hint.kind == "dynamic":
                var info = callee_info_none()
                info.kind = "dynamic"
                info.iface = hint.iface
                info.member_name = ma.member_name
                return info
            if hint.kind == "type":
                match resolve_method_for_type(ref_of(ctx), hint.ty, ma.member_name, 0):
                    Option.some as found:
                        var info = callee_info_none()
                        info.kind = "method"
                        info.symbol_index = found.value
                        return info
                    Option.none:
                        pass
            match hint_resolve_method(ref_of(ctx), hint, ma.member_name):
                Option.some as found:
                    var info = callee_info_none()
                    info.kind = "method"
                    info.symbol_index = found.value
                    return info
                Option.none:
                    pass
            match hint_resolve_field(ref_of(ctx), hint, ma.member_name):
                Option.some as field_index:
                    var info = callee_info_none()
                    info.kind = "field"
                    info.symbol_index = field_index.value
                    info.member_name = ma.member_name
                    return info
                Option.none:
                    pass
            if hint.kind == "type" and type_is_builtin_receiver(hint.ty, 0):
                var info = callee_info_none()
                info.kind = "builtin"
                info.member_name = ma.member_name
                return info
            if hint_is_builtin_receiver(hint) or ma.member_name.equal("with"):
                var info = callee_info_none()
                info.kind = "builtin"
                info.member_name = ma.member_name
                return info
            var info = callee_info_none()
            info.kind = "unknown"
            info.member_name = ma.member_name
            return info
        _:
            return callee_info_none()


function source_from_expr(ctx: ref[WalkContext], ep: ptr[ast.Expr]) -> CallableSource:
    match unsafe: read(ep):
        ast.Expr.expr_identifier as id:
            match scope_lookup_binding(ref_of(ctx), id.name):
                Option.some as binding_found:
                    let binding_ptr = ctx.shared.bindings.get(binding_found.value) else:
                        return callable_source_create()
                    let binding = unsafe: read(binding_ptr)
                    var source = callable_source_create()
                    source.dep_binding = Option[ptr_uint].some(value = binding_found.value)
                    source.callable = (
                        binding.hint.kind == "callable"
                        or binding.source.callable or binding.source.tainted
                    )
                    if binding.hint.kind == "type" and type_is_callable(binding.hint.ty):
                        source.callable = true
                    return source
                Option.none:
                    pass
            let mf = unsafe: read(ctx.mf)
            let fn_index = mf.functions.get(id.name)
            if fn_index != null:
                var source = callable_source_create()
                source.callable = true
                let _ = callable_source_add_target(
                    ref_of(source), unsafe: read(fn_index),
                )
                return source
            var source = callable_source_create()
            if type_is_callable(recorded_expr_type(ref_of(ctx), ep)):
                source.callable = true
                source.tainted = true
            return source
        ast.Expr.expr_member_access as ma:
            var source = callable_source_create()
            match imported_alias_module(ref_of(ctx), ma.receiver):
                Option.some as target_module:
                    let mf2_ptr = ctx.facts.modules.get(target_module.value) else:
                        return source
                    let mf2 = unsafe: read(mf2_ptr)
                    let fn_idx = mf2.functions.get(ma.member_name)
                    if fn_idx != null:
                        source.callable = true
                        let _ = callable_source_add_target(
                            ref_of(source), unsafe: read(fn_idx),
                        )
                        return source
                    let type_idx = mf2.types.get(ma.member_name)
                    if type_idx != null:
                        return source
                Option.none:
                    pass
            var recv_ty = recorded_expr_type(ref_of(ctx), ma.receiver)
            match project_pointer_type(recv_ty):
                Option.some as inner:
                    recv_ty = inner.value
                Option.none:
                    pass
            var owner = owner_from_type(ref_of(ctx), recv_ty, 0)
            if owner.kind != "named" or owner.name.len == 0:
                let hint = recorded_owner_hint(ref_of(ctx), ma.receiver)
                match hint_resolve_method(ref_of(ctx), hint, ma.member_name):
                    Option.some as found:
                        source.callable = true
                        let _ = callable_source_add_target(ref_of(source), found.value)
                        return source
                    Option.none:
                        pass
                match hint_resolve_field(ref_of(ctx), hint, ma.member_name):
                    Option.some as found:
                        source.callable = true
                        source.dep_field = Option[ptr_uint].some(value = found.value)
                        return source
                    Option.none:
                        pass
                if type_is_callable(recorded_expr_type(ref_of(ctx), ep)):
                    source.callable = true
                    source.tainted = true
                return source
            var owner_text = owner_type_text(ref_of(ctx), owner)
            defer: owner_text.release()
            match method_lookup_text(ref_of(ctx), owner_text.as_str(), ma.member_name):
                Option.some as found:
                    source.callable = true
                    let _ = callable_source_add_target(ref_of(source), found.value)
                    return source
                Option.none:
                    pass
            match resolve_field_symbol(ref_of(ctx), owner_text.as_str(), ma.member_name):
                Option.some as found:
                    source.callable = true
                    source.dep_field = Option[ptr_uint].some(value = found.value)
                    return source
                Option.none:
                    pass
            if type_is_callable(recorded_expr_type(ref_of(ctx), ep)):
                source.callable = true
                source.tainted = true
            return source
        ast.Expr.expr_specialization as sp:
            return source_from_expr(ref_of(ctx), sp.callee)
        ast.Expr.expr_call as call:
            var source = callable_source_create()
            let info = peek_callee_info(ref_of(ctx), call.callee)
            if info.kind == "function" or info.kind == "method":
                match fn_sig_lookup(ref_of(ctx), info.symbol_index):
                    Option.some as sig:
                        if type_is_callable(sig.value.return_type):
                            source.callable = true
                            source.dep_return = Option[ptr_uint].some(value = info.symbol_index)
                            return source
                    Option.none:
                        pass
            # A call through a local callback value may itself return a callable.
            if info.kind == "local":
                unsafe:
                    match read(call.callee):
                        ast.Expr.expr_identifier as id:
                            match scope_lookup_binding(ref_of(ctx), id.name):
                                Option.some as bf:
                                    let binding_ptr = ctx.shared.bindings.get(bf.value) else:
                                        return source
                                    let binding = unsafe: read(binding_ptr)
                                    if binding.hint.call_return != null:
                                        let ret_ptr = binding.hint.call_return else:
                                            return source
                                        let ret_ty = unsafe: read(ret_ptr)
                                        if type_is_callable(ret_ty):
                                            source.callable = true
                                            source.tainted = true
                                            return source
                                Option.none:
                                    pass
                        _:
                            pass
            if type_is_callable(recorded_expr_type(ref_of(ctx), ep)):
                source.callable = true
                source.tainted = true
            return source
        ast.Expr.expr_prefix_cast as pc:
            let target_ty = recorded_expr_type(ref_of(ctx), ep)
            var source = source_from_expr(ref_of(ctx), pc.expression)
            if type_is_callable(target_ty):
                source.callable = true
                if not callable_source_has_value(ref_of(source)):
                    source.tainted = true
            return source
        ast.Expr.expr_unsafe as u:
            var source = source_from_expr(ref_of(ctx), u.expression)
            if type_is_callable(recorded_expr_type(ref_of(ctx), ep)):
                source.callable = true
                if not callable_source_has_value(ref_of(source)):
                    source.tainted = true
            return source
        ast.Expr.expr_named as named:
            return source_from_expr(ref_of(ctx), named.value)
        ast.Expr.expr_if as cond:
            var left = source_from_expr(ref_of(ctx), cond.then_expr)
            var right = source_from_expr(ref_of(ctx), cond.else_expr)
            defer: callable_source_release(ref_of(right))
            let _ = callable_source_merge_into(ref_of(left), ref_of(right))
            return left
        ast.Expr.expr_detach as det:
            return source_from_expr(ref_of(ctx), det.expression)
        ast.Expr.expr_await as await_expr:
            return source_from_expr(ref_of(ctx), await_expr.expression)
        _:
            var source = callable_source_create()
            if type_is_callable(recorded_expr_type(ref_of(ctx), ep)):
                source.callable = true
                source.tainted = true
            return source


function hint_for_expr_value(ctx: ref[WalkContext], ep: ptr[ast.Expr]) -> BindingHint:
    let rec_ty = recorded_expr_type(ref_of(ctx), ep)
    match rec_ty:
        types.Type.ty_error:
            pass
        _:
            return hint_from_type(ref_of(ctx), rec_ty)
    match unsafe: read(ep):
        ast.Expr.expr_unsafe as u:
            return hint_for_expr_value(ref_of(ctx), u.expression)
        ast.Expr.expr_named as named:
            return hint_for_expr_value(ref_of(ctx), named.value)
        ast.Expr.expr_specialization as sp:
            return hint_for_expr_value(ref_of(ctx), sp.callee)
        ast.Expr.expr_prefix_cast as pc:
            return hint_from_type_ref(ref_of(ctx), unsafe: read(pc.target_type))
        ast.Expr.expr_identifier as id:
            match scope_lookup_binding(ref_of(ctx), id.name):
                Option.some as found:
                    return hint_from_binding(ref_of(ctx), found.value)
                Option.none:
                    pass
        ast.Expr.expr_member_access as ma:
            let receiver_hint = recorded_owner_hint(ref_of(ctx), ma.receiver)
            match hint_resolve_method(ref_of(ctx), receiver_hint, ma.member_name):
                Option.some as method_index:
                    match fn_sig_lookup(ref_of(ctx), method_index.value):
                        Option.some as sig:
                            return hint_from_type(ref_of(ctx), sig.value.return_type)
                        Option.none:
                            pass
                Option.none:
                    pass
        ast.Expr.expr_call as call:
            let info = peek_callee_info(ref_of(ctx), call.callee)
            if info.kind == "function" or info.kind == "method":
                match fn_sig_lookup(ref_of(ctx), info.symbol_index):
                    Option.some as sig:
                        return hint_from_type(ref_of(ctx), sig.value.return_type)
                    Option.none:
                        pass
            if info.kind == "construction":
                return hint_from_type_symbol(ref_of(ctx), info.symbol_index)
            if info.kind == "local":
                unsafe:
                    match read(call.callee):
                        ast.Expr.expr_identifier as id:
                            match scope_lookup_binding(ref_of(ctx), id.name):
                                Option.some as bf:
                                    let binding_ptr = ctx.shared.bindings.get(bf.value) else:
                                        return binding_hint_none()
                                    let binding = unsafe: read(binding_ptr)
                                    if binding.hint.call_return != null:
                                        let ret_ptr = binding.hint.call_return else:
                                            return binding.hint
                                        return hint_from_type(ref_of(ctx), unsafe: read(ret_ptr))
                                    return binding.hint
                                Option.none:
                                    pass
                        _:
                            pass
        _:
            pass
    return binding_hint_none()


function shared_mark_type_tainted(ctx: ref[WalkContext], t: types.Type) -> void:
    let owner = owner_from_type(ref_of(ctx), t, 0)
    if owner.kind != "named" or owner.name.len == 0:
        return
    var text = owner_type_text(ref_of(ctx), owner)
    defer: text.release()
    var index: ptr_uint = 0
    while index < ctx.shared.tainted_types.len():
        let item = ctx.shared.tainted_types.get(index) else:
            break
        if unsafe: read(item).as_str().equal(text.as_str()):
            return
        index += 1
    ctx.shared.tainted_types.push(string.String.from_str(text.as_str()))


function shared_type_is_tainted(ctx: ref[WalkContext], owner_text: str) -> bool:
    var index: ptr_uint = 0
    while index < ctx.shared.tainted_types.len():
        let item = ctx.shared.tainted_types.get(index) else:
            break
        if unsafe: read(item).as_str().equal(owner_text):
            return true
        index += 1
    return false


function template_edge(
    ctx: ref[WalkContext],
    target: str,
    kind: str,
    certainty: str,
    reason: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
) -> symbols.Edge:
    var start: ptr_uint = 0
    var end: ptr_uint = 0
    if line > 0:
        start = inspect_source.line_column_offset(ctx.view, line, column)
        end = start + length
        if end > ctx.view.source.len:
            end = ctx.view.source.len
    let sym = unsafe: read(ctx.module)
    return symbols.Edge(
        source = string.String.from_str(ctx.container.as_str()),
        target = string.String.from_str(target),
        kind = kind,
        certainty = certainty,
        reason = reason,
        module_name = string.String.from_str(sym.name),
        path_rel = string.String.from_str(sym.path_rel.as_str()),
        line = line,
        column = column,
        start_offset = start,
        end_offset = end,
    )


function emit_pending_call(
    ctx: ref[WalkContext],
    target: str,
    kind: str,
    reason: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
    kind_code: str,
    binding_id: ptr_uint,
    field_idx: ptr_uint,
    iface_idx: Option[ptr_uint],
    event_idx: Option[ptr_uint],
    member_name: str,
) -> ptr_uint:
    let template = template_edge(
        ref_of(ctx), target, kind, "unresolved", reason, line, column, length,
    )
    let index = ctx.shared.pending.len()
    ctx.shared.pending.push(PendingSite(
        kind_code = kind_code,
        template = template,
        binding_id = binding_id,
        field_idx = field_idx,
        iface_idx = iface_idx,
        event_idx = event_idx,
        member_name = member_name,
    ))
    return index


function shared_record_downgrade(
    ctx: ref[WalkContext],
    range: EdgeRange,
    resolved_reason: str,
    owner_kind: str,
    owner_index: ptr_uint,
) -> void:
    if range.end <= range.start:
        return
    ctx.shared.downgrades.push(PendingDowngrade(
        edge_start = range.start,
        edge_end = range.end,
        resolved_reason = resolved_reason,
        owner_kind = owner_kind,
        owner_index = owner_index,
    ))


function record_param_transfer(
    ctx: ref[WalkContext],
    callee_idx: ptr_uint,
    param_index: ptr_uint,
    arg: ast.Argument,
    range: EdgeRange,
) -> void:
    var source = source_from_expr(ref_of(ctx), arg.arg_value)
    source.callable = true
    if not callable_source_has_value(ref_of(source)):
        source.tainted = true
    let index = ctx.shared.transfers.len()
    ctx.shared.transfers.push(ParamTransfer(
        callee_idx = callee_idx,
        param_index = param_index,
        source = source,
    ))
    shared_record_downgrade(
        ref_of(ctx), range, "callable-argument", "transfer", index,
    )


function record_call_arguments(
    ctx: ref[WalkContext],
    callee_idx: ptr_uint,
    args: span[ast.Argument],
    ranges: span[EdgeRange],
) -> void:
    let sig_opt = fn_sig_lookup(ref_of(ctx), callee_idx)
    match sig_opt:
        Option.some as sig:
            var arg_index: ptr_uint = 0
            while arg_index < args.len:
                let arg = unsafe: read(args.data + arg_index)
                var param_index = arg_index
                var matched = false
                match arg.arg_name:
                    Option.some as arg_name:
                        var search: ptr_uint = 0
                        while search < sig.value.params.len:
                            let p = unsafe: read(sig.value.params.data + search)
                            if p.name.equal(arg_name.value):
                                param_index = search
                                matched = true
                                break
                            search += 1
                        if not matched:
                            arg_index += 1
                            continue
                    Option.none:
                        pass
                if param_index < sig.value.params.len:
                    let param = unsafe: read(sig.value.params.data + param_index)
                    if type_is_callable(param.ty):
                        var range = EdgeRange(start = ptr_uint<-0, end = ptr_uint<-0)
                        if arg_index < ranges.len:
                            range = unsafe: read(ranges.data + arg_index)
                        record_param_transfer(
                            ref_of(ctx), callee_idx, param_index, arg, range,
                        )
                arg_index += 1
        Option.none:
            pass


function record_struct_initializer(
    ctx: ref[WalkContext],
    type_symbol_index: ptr_uint,
    args: span[ast.Argument],
    ranges: span[EdgeRange],
) -> void:
    let fields = struct_fields_lookup(ref_of(ctx), type_symbol_index)
    if fields.len == 0:
        return
    let type_sym = unsafe: read(fact_symbol_ptr(ctx.facts, type_symbol_index))
    var arg_index: ptr_uint = 0
    var positional: ptr_uint = 0
    while arg_index < args.len:
        let arg = unsafe: read(args.data + arg_index)
        var field_index: ptr_uint = 0
        var found = false
        match arg.arg_name:
            Option.some as arg_name:
                var search: ptr_uint = 0
                while search < fields.len:
                    let fld = unsafe: read(fields.data + search)
                    if fld.name.equal(arg_name.value):
                        field_index = search
                        found = true
                        break
                    search += 1
            Option.none:
                if positional < fields.len:
                    field_index = positional
                    found = true
                positional += 1
        if found:
            let fld = unsafe: read(fields.data + field_index)
            var field_qname = string.String.create()
            defer: field_qname.release()
            field_qname.append(type_sym.qualified_name.as_str())
            field_qname.push_byte(46)
            field_qname.append(fld.name)
            match ctx.facts.find_qname(field_qname.as_str()):
                Option.some as field_found:
                    if type_is_callable(fld.ty) or type_is_callable(recorded_expr_type(ref_of(ctx), arg.arg_value)):
                        var source = source_from_expr(ref_of(ctx), arg.arg_value)
                        source.callable = true
                        if not callable_source_has_value(ref_of(source)):
                            source.tainted = true
                        let summary_index = ctx.shared.fields.len()
                        ctx.shared.fields.push(FieldSummary(
                            field_idx = field_found.value,
                            observed = true,
                            source = source,
                        ))
                        if arg_index < ranges.len:
                            let range = unsafe: read(ranges.data + arg_index)
                            shared_record_downgrade(
                                ref_of(ctx), range, "callable-field-value", "field", summary_index,
                            )
                Option.none:
                    pass
        arg_index += 1


function record_return_value_opt(ctx: ref[WalkContext], value: ptr[ast.Expr]?, range: EdgeRange) -> void:
    let p = value else:
        return
    record_return_value(ctx, p, range)


function record_return_value(
    ctx: ref[WalkContext],
    value: ptr[ast.Expr],
    range: EdgeRange,
) -> void:
    let fn_opt = current_function_symbol(ref_of(ctx))
    match fn_opt:
        Option.some as fn_index:
            let value_ty = recorded_expr_type(ref_of(ctx), value)
            if not type_is_callable(value_ty):
                let source_test = source_from_expr(ref_of(ctx), value)
                let callable_value = source_test.callable
                var source = source_test
                callable_source_release(ref_of(source))
                if not callable_value:
                    return
            var source = source_from_expr(ref_of(ctx), value)
            source.callable = true
            if not callable_source_has_value(ref_of(source)):
                source.tainted = true
            let return_index = ctx.shared.returns.len()
            ctx.shared.returns.push(ReturnSummary(
                func_idx = fn_index.value,
                observed = true,
                source = source,
            ))
            shared_record_downgrade(
                ref_of(ctx), range, "callable-return", "return", return_index,
            )
        Option.none:
            pass


function record_event_subscription(
    ctx: ref[WalkContext],
    event_idx: ptr_uint,
    arg: ast.Argument,
    range: EdgeRange,
) -> void:
    var source = source_from_expr(ref_of(ctx), arg.arg_value)
    source.callable = true
    if not callable_source_has_value(ref_of(source)):
        source.tainted = true
    let event_index = ctx.shared.events.len()
    ctx.shared.events.push(EventSummary(
        event_idx = event_idx,
        observed = true,
        source = source,
    ))
    shared_record_downgrade(
        ref_of(ctx), range, "event-callback", "event", event_index,
    )


function record_field_assignment(
    ctx: ref[WalkContext],
    field_idx: ptr_uint,
    value: ptr[ast.Expr],
    range: EdgeRange,
) -> void:
    let fld_sym = unsafe: read(fact_symbol_ptr(ctx.facts, field_idx))
    var source = source_from_expr(ref_of(ctx), value)
    if not type_is_callable(recorded_expr_type(ref_of(ctx), value)) and not source.callable:
        callable_source_release(ref_of(source))
        return
    source.callable = true
    if not callable_source_has_value(ref_of(source)):
        source.tainted = true
    let summary_index = ctx.shared.fields.len()
    ctx.shared.fields.push(FieldSummary(
        field_idx = field_idx,
        observed = true,
        source = source,
    ))
    let _ = fld_sym
    shared_record_downgrade(
        ref_of(ctx), range, "callable-field-value", "field", summary_index,
    )


function shared_add_tainted_text(shared: ref[SharedResolution], text: str) -> void:
    var index: ptr_uint = 0
    while index < shared.tainted_types.len():
        let item = shared.tainted_types.get(index) else:
            break
        if unsafe: read(item).as_str().equal(text):
            return
        index += 1
    shared.tainted_types.push(string.String.from_str(text))


function shared_mark_expr_tainted(ctx: ref[WalkContext], ep: ptr[ast.Expr]) -> void:
    var text = string.String.create()
    defer: text.release()
    let ty = recorded_expr_type(ref_of(ctx), ep)
    match ty:
        types.Type.ty_error:
            let hint = hint_for_expr_value(ref_of(ctx), ep)
            if hint.kind == "named" and hint.name.len > 0:
                let owner = OwnerRef(module = hint.module, name = hint.name, kind = "named")
                text = owner_type_text(ref_of(ctx), owner)
        _:
            let owner = owner_from_type(ref_of(ctx), ty, 0)
            if owner.kind == "named" and owner.name.len > 0:
                text = owner_type_text(ref_of(ctx), owner)
    if text.len() == 0:
        return
    match ctx.facts.find_qname(text.as_str()):
        Option.some as found:
            let sym = unsafe: read(fact_symbol_ptr(ctx.facts, found.value))
            if sym.kind == "struct" or sym.kind == "union":
                shared_add_tainted_text(ctx.shared, text.as_str())
        Option.none:
            pass


function push_cloned_template_edge(
    facts: ref[symbols.FactSet],
    template: ref[symbols.Edge],
    target: str,
    certainty: str,
    reason: str,
) -> void:
    let edge = unsafe: read(template)
    facts.edges.push(symbols.Edge(
        source = string.String.from_str(edge.source.as_str()),
        target = string.String.from_str(target),
        kind = edge.kind,
        certainty = certainty,
        reason = reason,
        module_name = string.String.from_str(edge.module_name.as_str()),
        path_rel = string.String.from_str(edge.path_rel.as_str()),
        line = edge.line,
        column = edge.column,
        start_offset = edge.start_offset,
        end_offset = edge.end_offset,
    ))


function binding_owner_is_external(
    facts: ref[symbols.FactSet],
    binding: ref[BindingInfo],
) -> bool:
    match binding.param_callee:
        Option.some as callee:
            let sym_ptr = fact_symbol_ptr(ref_of(facts), callee.value)
            return unsafe: read(sym_ptr).is_external
        Option.none:
            return false


function transfer_callee_is_external(
    facts: ref[symbols.FactSet],
    transfer: ref[ParamTransfer],
) -> bool:
    let sym_ptr = fact_symbol_ptr(ref_of(facts), transfer.callee_idx)
    return unsafe: read(sym_ptr).is_external


function pending_source_is_external(facts: ref[symbols.FactSet], source: str) -> bool:
    match facts.find_qname(source):
        Option.some as found:
            let sym_ptr = fact_symbol_ptr(ref_of(facts), found.value)
            return unsafe: read(sym_ptr).is_external
        Option.none:
            return false


function shared_binding_transfer_matches(
    binding: ref[BindingInfo],
    transfer: ref[ParamTransfer],
) -> bool:
    if not binding.is_param:
        return false
    match binding.param_callee:
        Option.some as callee:
            if callee.value != transfer.callee_idx:
                return false
        Option.none:
            return false
    return binding.param_index == transfer.param_index


function resolve_source_dependencies(
    facts: ref[symbols.FactSet],
    shared: ref[SharedResolution],
    src: ref[CallableSource],
) -> bool:
    var changed = false
    match src.dep_binding:
        Option.some as dep:
            let binding_ptr = shared.bindings.get(dep.value)
            if binding_ptr == null:
                if not src.tainted:
                    src.tainted = true
                    changed = true
            else:
                if callable_source_merge_into(
                    src, ref_of(unsafe: read(binding_ptr).source),
                ):
                    changed = true
        Option.none:
            pass
    match src.dep_return:
        Option.some as dep:
            var observed = false
            var ri: ptr_uint = 0
            while ri < shared.returns.len():
                let rp = shared.returns.get(ri) else:
                    break
                let ret = unsafe: read(rp)
                if ret.func_idx == dep.value and ret.observed:
                    observed = true
                    if callable_source_merge_into(src, ref_of(unsafe: read(rp).source)):
                        changed = true
                ri += 1
            if not observed and not src.tainted:
                src.tainted = true
                changed = true
        Option.none:
            pass
    match src.dep_field:
        Option.some as dep:
            var observed = false
            var fi: ptr_uint = 0
            while fi < shared.fields.len():
                let fp = shared.fields.get(fi) else:
                    break
                let field = unsafe: read(fp)
                if field.field_idx == dep.value and field.observed:
                    observed = true
                    if callable_source_merge_into(src, ref_of(unsafe: read(fp).source)):
                        changed = true
                fi += 1
            if not observed and not src.tainted:
                src.tainted = true
                changed = true
        Option.none:
            pass
    return changed


function shared_resolve_sources(
    facts: ref[symbols.FactSet],
    shared: ref[SharedResolution],
) -> void:
    var iterations: ptr_uint = 0
    var changed = true
    while changed and iterations < 128:
        changed = false
        iterations += 1
        # Merge parameter transfers into their parameter bindings.
        var ti: ptr_uint = 0
        while ti < shared.transfers.len():
            let tp = shared.transfers.get(ti) else:
                break
            if resolve_source_dependencies(
                facts, ref_of(shared), ref_of(unsafe: read(tp).source),
            ):
                changed = true
            var bi: ptr_uint = 0
            while bi < shared.bindings.len():
                let bp = shared.bindings.get(bi) else:
                    break
                if shared_binding_transfer_matches(
                    ref_of(unsafe: read(bp)), ref_of(unsafe: read(tp)),
                ):
                    if callable_source_merge_into_impl(
                        ref_of(unsafe: read(bp).source),
                        ref_of(unsafe: read(tp).source),
                        not transfer_callee_is_external(
                            ref_of(facts), ref_of(unsafe: read(tp)),
                        ),
                    ):
                        changed = true
                bi += 1
            ti += 1
        # Resolve binding dependencies.  Parameter callbacks with no observed
        # project call site remain fail-closed unknown.
        var bj: ptr_uint = 0
        while bj < shared.bindings.len():
            let bp = shared.bindings.get(bj) else:
                break
            let binding = unsafe: read(bp)
            if binding.is_param:
                var matched = false
                var mi: ptr_uint = 0
                while mi < shared.transfers.len():
                    let mp = shared.transfers.get(mi) else:
                        break
                    if shared_binding_transfer_matches(
                        ref_of(unsafe: read(bp)), ref_of(unsafe: read(mp)),
                    ):
                        matched = true
                        break
                    mi += 1
                if (
                    not matched
                    and not binding.source.tainted
                    and not binding_owner_is_external(ref_of(facts), ref_of(binding))
                ):
                    unsafe: read(bp).source.tainted = true
                    changed = true
            if resolve_source_dependencies(
                facts, ref_of(shared), ref_of(unsafe: read(bp).source),
            ):
                changed = true
            bj += 1
        # Resolve return/field/event sources.
        var ri: ptr_uint = 0
        while ri < shared.returns.len():
            let rp = shared.returns.get(ri) else:
                break
            if resolve_source_dependencies(
                facts, ref_of(shared), ref_of(unsafe: read(rp).source),
            ):
                changed = true
            ri += 1
        var fi: ptr_uint = 0
        while fi < shared.fields.len():
            let fp = shared.fields.get(fi) else:
                break
            if resolve_source_dependencies(
                facts, ref_of(shared), ref_of(unsafe: read(fp).source),
            ):
                changed = true
            fi += 1
        var ei: ptr_uint = 0
        while ei < shared.events.len():
            let ep = shared.events.get(ei) else:
                break
            if resolve_source_dependencies(
                facts, ref_of(shared), ref_of(unsafe: read(ep).source),
            ):
                changed = true
            ei += 1
    if changed:
        # Fail closed on dependency cycles that did not stabilize.
        var bi: ptr_uint = 0
        while bi < shared.bindings.len():
            let bp = shared.bindings.get(bi) else:
                break
            unsafe: read(bp).source.tainted = true
            bi += 1


function apply_pending_downgrades(
    facts: ref[symbols.FactSet],
    shared: ref[SharedResolution],
) -> void:
    var di: ptr_uint = 0
    while di < shared.downgrades.len():
        let dp = shared.downgrades.get(di) else:
            break
        let downgrade = unsafe: read(dp)
        var resolved = false
        match downgrade.owner_kind:
            "binding":
                let sp = shared.bindings.get(downgrade.owner_index)
                if sp != null:
                    let src = unsafe: read(sp).source
                    resolved = src.callable and not src.tainted and callable_source_has_value(ref_of(src))
            "transfer":
                let sp = shared.transfers.get(downgrade.owner_index)
                if sp != null:
                    let src = unsafe: read(sp).source
                    resolved = src.callable and not src.tainted and callable_source_has_value(ref_of(src))
            "field":
                let sp = shared.fields.get(downgrade.owner_index)
                if sp != null:
                    let src = unsafe: read(sp).source
                    resolved = src.callable and not src.tainted and callable_source_has_value(ref_of(src))
            "return":
                let sp = shared.returns.get(downgrade.owner_index)
                if sp != null:
                    let src = unsafe: read(sp).source
                    resolved = src.callable and not src.tainted and callable_source_has_value(ref_of(src))
            "event":
                let sp = shared.events.get(downgrade.owner_index)
                if sp != null:
                    let src = unsafe: read(sp).source
                    resolved = src.callable and not src.tainted and callable_source_has_value(ref_of(src))
            _:
                pass
        if resolved:
            var ei: ptr_uint = downgrade.edge_start
            while ei < downgrade.edge_end and ei < facts.edges.len():
                let ep = facts.edges.get(ei) else:
                    break
                let edge = unsafe: read(ep)
                if edge.kind == "value_reference":
                    if (
                        edge.reason == "callable-value"
                        or edge.reason == "imported-callable-value"
                        or edge.reason == "global-callable"
                    ):
                        unsafe: read(ep).reason = downgrade.resolved_reason
                ei += 1
        di += 1


function candidate_methods_by_name(
    facts: ref[symbols.FactSet],
    member_name: str,
) -> vec.Vec[ptr_uint]:
    var result = vec.Vec[ptr_uint].create()
    var index: ptr_uint = 0
    while index < facts.symbols.len():
        let sp = facts.symbols.get(index) else:
            break
        let sym = unsafe: read(sp)
        if (
            (sym.kind == "method" or sym.kind == "interface_method")
            and sym.name.as_str().equal(member_name)
        ):
            add_unique_target(ref_of(result), index)
        index += 1
    return result


function add_unique_target(targets: ref[vec.Vec[ptr_uint]], index: ptr_uint) -> void:
    var i: ptr_uint = 0
    while i < targets.len():
        let item = targets.get(i) else:
            break
        if unsafe: read(item) == index:
            return
        i += 1
    targets.push(index)


function resolve_dynamic_targets(
    facts: ref[symbols.FactSet],
    iface_opt: Option[ptr_uint],
    member_name: str,
) -> vec.Vec[ptr_uint]:
    var targets = vec.Vec[ptr_uint].create()
    match iface_opt:
        Option.none:
            return targets
        Option.some as iface_found:
            let isym_ptr = fact_symbol_ptr(ref_of(facts), iface_found.value)
            let iface_qname = unsafe: read(isym_ptr).qualified_name.as_str()
            match symbols.find_method_symbol(ref_of(facts), iface_qname, member_name):
                Option.some as found:
                    add_unique_target(ref_of(targets), found.value)
                Option.none:
                    pass
            var ei: ptr_uint = 0
            while ei < facts.edges.len():
                let ep = facts.edges.get(ei) else:
                    break
                let edge = unsafe: read(ep)
                if (
                    edge.kind == "type_reference"
                    and edge.reason == "implementation"
                    and edge.target.as_str().equal(iface_qname)
                ):
                    let source_type = edge.source.as_str()
                    match symbols.find_method_symbol(ref_of(facts), source_type, member_name):
                        Option.some as found:
                            add_unique_target(ref_of(targets), found.value)
                        Option.none:
                            pass
                ei += 1
    return targets


function emit_pending_resolution(
    facts: ref[symbols.FactSet],
    template: ref[symbols.Edge],
    targets: ref[vec.Vec[ptr_uint]],
    certainty: str,
    reason: str,
) -> void:
    var i: ptr_uint = 0
    while i < targets.len():
        let tp = targets.get(i) else:
            break
        let target_idx = unsafe: read(tp)
        let sym_ptr = fact_symbol_ptr(ref_of(facts), target_idx)
        let qname = unsafe: read(sym_ptr).qualified_name.as_str()
        push_cloned_template_edge(ref_of(facts), template, qname, certainty, reason)
        i += 1


function field_symbol_owner_tainted(
    facts: ref[symbols.FactSet],
    shared: ref[SharedResolution],
    field_idx: ptr_uint,
) -> bool:
    let sym_ptr = fact_symbol_ptr(ref_of(facts), field_idx)
    let owner = unsafe: read(sym_ptr).owner_type.as_str()
    var i: ptr_uint = 0
    while i < shared.tainted_types.len():
        let tp = shared.tainted_types.get(i) else:
            break
        if unsafe: read(tp).as_str().equal(owner):
            return true
        i += 1
    return false


function resolve_pending_sites(
    facts: ref[symbols.FactSet],
    shared: ref[SharedResolution],
) -> void:
    var pi: ptr_uint = 0
    while pi < shared.pending.len():
        let pp = shared.pending.get(pi) else:
            break
        let pending = unsafe: read(pp)
        let template_ptr = ref_of(unsafe: read(pp).template)
        var resolved = false
        var kind = "call"
        var reason = pending.template.reason
        match pending.kind_code:
            "local":
                let bp = shared.bindings.get(pending.binding_id)
                if bp == null:
                    pass
                else:
                    let binding = unsafe: read(bp)
                    if binding.param_callee.is_none() and binding.is_param and not binding.source.tainted:
                        # A callback parameter with no callee (closure parameter)
                        # stays fail-closed.
                        pass
                    else:
                        let src = binding.source
                        if not src.tainted:
                            if src.targets.len() > 0:
                                emit_pending_resolution(
                                    ref_of(facts), template_ptr, ref_of(src.targets),
                                    "possible", "callable-local",
                                )
                                resolved = true
                            else if binding.is_param and not callable_source_has_value(ref_of(src)):
                                # Parameter with zero project call sites: closed-world
                                # has no target.
                                resolved = true
                            else if (
                                src.targets.len() == 0 and not src.tainted
                                and pending_source_is_external(
                                    ref_of(facts), pending.template.source.as_str(),
                                )
                            ):
                                # Source-available standard-library internals forward
                                # callbacks only from observed project call sites; no
                                # observed callable value means no target in this package.
                                resolved = true
            "field":
                if field_symbol_owner_tainted(
                    ref_of(facts), ref_of(shared), pending.field_idx,
                ):
                    pass
                else:
                    var combined = callable_source_create()
                    var observed = false
                    var fi: ptr_uint = 0
                    while fi < shared.fields.len():
                        let fp = shared.fields.get(fi) else:
                            break
                        let summary = unsafe: read(fp)
                        if summary.field_idx == pending.field_idx and summary.observed:
                            observed = true
                            let _ = callable_source_merge_into(
                                ref_of(combined), ref_of(unsafe: read(fp).source),
                            )
                        fi += 1
                    if observed and not combined.tainted:
                        kind = "method_call"
                        reason = "callable-field"
                        emit_pending_resolution(
                            ref_of(facts), template_ptr, ref_of(combined.targets),
                            "possible", reason,
                        )
                        resolved = true
                    callable_source_release(ref_of(combined))
            "dynamic":
                var targets = resolve_dynamic_targets(
                    ref_of(facts), pending.iface_idx, pending.member_name,
                )
                if targets.len() > 0:
                    kind = "method_call"
                    reason = "dynamic-dispatch"
                    emit_pending_resolution(
                        ref_of(facts), template_ptr, ref_of(targets),
                        "possible", reason,
                    )
                    resolved = true
                targets.release()
            "receiver":
                var targets = candidate_methods_by_name(ref_of(facts), pending.member_name)
                if targets.len() > 0:
                    kind = "method_call"
                    reason = "method-candidates"
                    emit_pending_resolution(
                        ref_of(facts), template_ptr, ref_of(targets),
                        "possible", reason,
                    )
                    resolved = true
                targets.release()
            "event-emit":
                var combined = callable_source_create()
                match pending.event_idx:
                    Option.some as event_found:
                        var ei: ptr_uint = 0
                        while ei < shared.events.len():
                            let ep = shared.events.get(ei) else:
                                break
                            let summary = unsafe: read(ep)
                            if summary.event_idx == event_found.value and summary.observed:
                                let _ = callable_source_merge_into(
                                    ref_of(combined), ref_of(unsafe: read(ep).source),
                                )
                            ei += 1
                        if not combined.tainted:
                            kind = "call"
                            reason = "event-dispatch"
                            if combined.targets.len() > 0:
                                emit_pending_resolution(
                                    ref_of(facts), template_ptr, ref_of(combined.targets),
                                    "possible", reason,
                                )
                            resolved = true
                    Option.none:
                        pass
                callable_source_release(ref_of(combined))
            _:
                pass
        if not resolved:
            # Keep the placeholder edge byte-for-byte as an honest gap.
            let edge = unsafe: read(template_ptr)
            push_cloned_template_edge(
                ref_of(facts), template_ptr, edge.target.as_str(),
                edge.certainty, edge.reason,
            )
        pi += 1


function resolve_shared_calls(
    facts: ref[symbols.FactSet],
    shared: ref[SharedResolution],
) -> void:
    shared_resolve_sources(ref_of(facts), ref_of(shared))
    apply_pending_downgrades(ref_of(facts), ref_of(shared))
    resolve_pending_sites(ref_of(facts), ref_of(shared))


function owner_qname_of_symbol(facts: ref[symbols.FactSet], idx: ptr_uint) -> string.String:
    let sym_opt = facts.symbols.get(idx)
    let sym = sym_opt else:
        return string.String.create()
    let value = unsafe: read(sym)
    return string.String.from_str(value.qualified_name.as_str())


function resolve_type_qname(ctx: ref[WalkContext], qname: ast.QualifiedName) -> Option[ptr_uint]:
    if qname.parts.len == 0:
        return Option[ptr_uint].none
    if qname.parts.len == 1:
        let name = unsafe: read(qname.parts.data + 0)
        if type_param_is_active(ref_of(ctx), name):
            return Option[ptr_uint].none
        if is_builtin_type_name(name):
            return Option[ptr_uint].none
        let mf = unsafe: read(ctx.mf)
        let found = mf.types.get(name) else:
            return Option[ptr_uint].none
        return Option[ptr_uint].some(value = unsafe: read(found))
    let alias = unsafe: read(qname.parts.data + 0)
    var rest = string.String.create()
    defer: rest.release()
    var index: ptr_uint = 1
    while index < qname.parts.len:
        if index > 1:
            rest.push_byte(46)
        rest.append(unsafe: read(qname.parts.data + index))
        index += 1
    let mf = unsafe: read(ctx.mf)
    let target_module_ptr = mf.imports.get(alias)
    if target_module_ptr != null:
        let target_module = unsafe: read(target_module_ptr)
        match symbols.module_type_symbol(ctx.facts, target_module, rest.as_str()):
            Option.some as found:
                return Option[ptr_uint].some(value = found.value)
            Option.none:
                pass
        let modinfo_ptr = ctx.snapshot.modules.get(target_module)
        if modinfo_ptr != null:
            var full = symbols.qualified_name_for(unsafe: read(modinfo_ptr).name, "", rest.as_str())
            defer: full.release()
            return ctx.facts.find_qname(full.as_str())
        return Option[ptr_uint].none
    var q = qualified_parts(unsafe: read(ctx.module).name, qname)
    defer: q.release()
    return ctx.facts.find_qname(q.as_str())


function qualified_parts(module_name: str, qname: ast.QualifiedName) -> string.String:
    var result = string.String.create()
    result.append(module_name)
    var index: ptr_uint = 0
    while index < qname.parts.len:
        result.push_byte(46)
        result.append(unsafe: read(qname.parts.data + index))
        index += 1
    return result


function qname_length(qname: ast.QualifiedName) -> ptr_uint:
    var total: ptr_uint = 0
    var index: ptr_uint = 0
    while index < qname.parts.len:
        if index > 0:
            total += 1
        total += unsafe: read(qname.parts.data + index).len
        index += 1
    return total


function emit_type_reference(
    ctx: ref[WalkContext],
    idx: Option[ptr_uint],
    reason: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
) -> void:
    match idx:
        Option.some as found:
            let sym_ptr = ctx.facts.symbols.get(found.value) else:
                return
            let sym = unsafe: read(sym_ptr)
            if not is_type_kind(sym.kind):
                return
            emit_edge(
                ref_of(ctx), sym.qualified_name.as_str(), "type_reference", "proven",
                reason, line, column, length,
            )
        Option.none:
            pass


function is_type_kind(kind: str) -> bool:
    return (
        kind == "struct" or kind == "union" or kind == "enum" or kind == "flags"
        or kind == "variant" or kind == "opaque" or kind == "type_alias"
        or kind == "interface"
    )


function walk_qname_type_ref(
    ctx: ref[WalkContext],
    qname: ast.QualifiedName,
    reason: str,
    fallback_line: ptr_uint,
    fallback_column: ptr_uint,
) -> void:
    let line = if qname.line > 0: qname.line else: fallback_line
    let column = if qname.column > 0: qname.column else: fallback_column
    let target = resolve_type_qname(ref_of(ctx), qname)
    emit_type_reference(
        ref_of(ctx), target, reason, line, column, qname_length(qname),
    )


function walk_type_ref(ctx: ref[WalkContext], tref: ast.TypeRef, reason: str) -> void:
    if tref.is_fn or tref.is_proc:
        var pi: ptr_uint = 0
        while pi < tref.fn_params.len:
            let param = unsafe: read(tref.fn_params.data + pi)
            walk_type_ref(ref_of(ctx), param.param_type, "callable-parameter")
            pi += 1
        let ret = tref.fn_return
        if ret != null:
            walk_type_ref(ref_of(ctx), unsafe: read(ret), "callable-return")
        return
    if tref.is_dyn:
        walk_qname_type_ref(
            ref_of(ctx), tref.dyn_interface, "dynamic-interface",
            tref.line, tref.column,
        )
        var di: ptr_uint = 0
        while di < tref.dyn_interface.type_arguments.len:
            walk_type_ref(
                ref_of(ctx),
                unsafe: read(tref.dyn_interface.type_arguments.data + di),
                "generic-argument",
            )
            di += 1
        return
    if tref.is_tuple:
        var ti: ptr_uint = 0
        while ti < tref.arguments.len:
            walk_type_ref(ref_of(ctx), unsafe: read(tref.arguments.data + ti), "tuple-element")
            ti += 1
        return
    let line = if tref.line > 0: tref.line else: tref.name.line
    let column = if tref.column > 0: tref.column else: tref.name.column
    let target = resolve_type_qname(ref_of(ctx), tref.name)
    emit_type_reference(
        ref_of(ctx), target, reason, tref.name.line,
        if tref.name.column > 0: tref.name.column else: column,
        qname_length(tref.name),
    )
    var ai: ptr_uint = 0
    while ai < tref.arguments.len:
        walk_type_ref(ref_of(ctx), unsafe: read(tref.arguments.data + ai), "generic-argument")
        ai += 1


function walk_type_param_constraints(ctx: ref[WalkContext], params: span[ast.TypeParam]) -> void:
    var index: ptr_uint = 0
    while index < params.len:
        let param = unsafe: read(params.data + index)
        var ci: ptr_uint = 0
        while ci < param.constraints.len:
            let constraint = unsafe: read(param.constraints.data + ci)
            walk_qname_type_ref(
                ref_of(ctx), constraint.interface_ref, "generic-constraint",
                param.line, param.column,
            )
            ci += 1
        let value_type = param.value_type
        if param.is_value and value_type != null:
            walk_type_ref(ref_of(ctx), unsafe: read(value_type), "generic-value-type")
        index += 1


function resolve_type_expr(ctx: ref[WalkContext], ep: ptr[ast.Expr]) -> Option[string.String]:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                if scope_is_local(ref_of(ctx), id.name):
                    return Option[string.String].none
                let mf = read(ctx.mf)
                let type_ptr = mf.types.get(id.name)
                if type_ptr != null:
                    let idx = read(type_ptr)
                    let sym_ptr = ctx.facts.symbols.get(idx) else:
                        return Option[string.String].none
                    let sym = read(sym_ptr)
                    return Option[string.String].some(value = string.String.from_str(sym.qualified_name.as_str()))
                if is_builtin_type_name(id.name):
                    return Option[string.String].some(value = string.String.from_str(id.name))
                return Option[string.String].none
            ast.Expr.expr_member_access as ma:
                match read(ma.receiver):
                    ast.Expr.expr_identifier as rid:
                        if not scope_is_local(ref_of(ctx), rid.name):
                            let mf = read(ctx.mf)
                            let mod_ptr = mf.imports.get(rid.name)
                            if mod_ptr != null:
                                let target_module = read(mod_ptr)
                                match symbols.module_type_symbol(ctx.facts, target_module, ma.member_name):
                                    Option.some as found:
                                        let sym_ptr = ctx.facts.symbols.get(found.value) else:
                                            return Option[string.String].none
                                        let sym = read(sym_ptr)
                                        return Option[string.String].some(
                                            value = string.String.from_str(sym.qualified_name.as_str()),
                                        )
                                    Option.none:
                                        pass
                                let modinfo_ptr = ctx.snapshot.modules.get(target_module)
                                if modinfo_ptr != null:
                                    var text = string.String.create()
                                    text.append(read(modinfo_ptr).name)
                                    text.push_byte(46)
                                    text.append(ma.member_name)
                                    return Option[string.String].some(value = text)
                                return Option[string.String].none
                    _:
                        pass
                match resolve_type_expr(ref_of(ctx), ma.receiver):
                    Option.some as receiver_type:
                        var text = string.String.create()
                        text.append(receiver_type.value.as_str())
                        text.push_byte(46)
                        text.append(ma.member_name)
                        receiver_type.value.release()
                        match ctx.facts.find_qname(text.as_str()):
                            Option.some as idx:
                                let sym_ptr = ctx.facts.symbols.get(idx.value) else:
                                    text.release()
                                    return Option[string.String].none
                                let sym = read(sym_ptr)
                                if is_type_kind(sym.kind):
                                    return Option[string.String].some(value = text)
                            Option.none:
                                pass
                        text.release()
                        return Option[string.String].none
                    Option.none:
                        return Option[string.String].none
            ast.Expr.expr_specialization as sp:
                return resolve_type_expr(ref_of(ctx), sp.callee)
            _:
                return Option[string.String].none


function module_name_at(snapshot: ref[snapshot_mod.Snapshot], index: ptr_uint) -> str:
    let mod_ptr = snapshot.modules.get(index) else:
        return ""
    return unsafe: read(mod_ptr).name


function find_static_member_symbol(
    ctx: ref[WalkContext],
    owner_type: str,
    member: str,
) -> Option[ptr_uint]:
    var key = string.String.create()
    defer: key.release()
    key.append(owner_type)
    key.push_byte(46)
    key.append(member)
    return ctx.facts.find_qname(key.as_str())


function emit_member_symbol_edge(
    ctx: ref[WalkContext],
    member_idx: ptr_uint,
    reason: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
) -> void:
    let sym_ptr = ctx.facts.symbols.get(member_idx) else:
        return
    let sym = unsafe: read(sym_ptr)
    emit_edge(
        ref_of(ctx), sym.qualified_name.as_str(), "member_access", "proven",
        reason, line, column, length,
    )


function imported_alias_module(ctx: ref[WalkContext], receiver: ptr[ast.Expr]) -> Option[ptr_uint]:
    unsafe:
        match read(receiver):
            ast.Expr.expr_identifier as id:
                if scope_is_local(ref_of(ctx), id.name):
                    return Option[ptr_uint].none
                let mf = read(ctx.mf)
                let found = mf.imports.get(id.name) else:
                    return Option[ptr_uint].none
                return Option[ptr_uint].some(value = read(found))
            _:
                return Option[ptr_uint].none


function emit_construction_or_call(
    ctx: ref[WalkContext],
    target_idx: ptr_uint,
    kind: str,
    reason: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
) -> void:
    let sym_ptr = ctx.facts.symbols.get(target_idx) else:
        return
    let sym = unsafe: read(sym_ptr)
    emit_edge(
        ref_of(ctx), sym.qualified_name.as_str(), kind, "proven",
        reason, line, column, length,
    )


function handle_member_call(
    ctx: ref[WalkContext],
    receiver: ptr[ast.Expr],
    member_name: str,
    line: ptr_uint,
    column: ptr_uint,
    has_specialization: bool,
) -> void:
    let reason_prefix = if has_specialization: "specialized-" else: ""
    # 1. Imported module member (`alias.fn(...)` / `alias.Type(...)`).
    match imported_alias_module(ref_of(ctx), receiver):
        Option.some as module_opt:
            let target_module = module_opt.value
            match symbols.module_function_symbol(ctx.facts, target_module, member_name):
                Option.some as found:
                    emit_construction_or_call(
                        ref_of(ctx), found.value, "call",
                        reason_prefix + "imported-alias",
                        line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            match symbols.module_type_symbol(ctx.facts, target_module, member_name):
                Option.some as found:
                    emit_construction_or_call(
                        ref_of(ctx), found.value, "construction",
                        reason_prefix + "type-construction",
                        line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            match symbols.module_value_symbol(ctx.facts, target_module, member_name):
                Option.some as found:
                    let sym = unsafe: read(fact_symbol_ptr(ctx.facts, found.value))
                    emit_edge(
                        ref_of(ctx), "", "call", "unresolved", "indirect-call",
                        line, column, member_name.len,
                    )
                    emit_edge(
                        ref_of(ctx), sym.qualified_name.as_str(), "value_reference",
                        "proven", "imported-value", line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            emit_edge(
                ref_of(ctx), "", "call", "unresolved", "unknown-imported-member",
                line, column, member_name.len,
            )
            return
        Option.none:
            pass

    # 2. Static type receiver (`Type.make(...)` / `alias.Type.arm(...)`).
    match resolve_type_expr(ref_of(ctx), receiver):
        Option.some as owner_opt:
            var owner = owner_opt.value
            defer: owner.release()
            match method_lookup_text(ref_of(ctx), owner.as_str(), member_name):
                Option.some as found:
                    emit_construction_or_call(
                        ref_of(ctx), found.value, "method_call", "static-method-call",
                        line, column, member_name.len,
                    )
                    walk_expr(ref_of(ctx), receiver)
                    return
                Option.none:
                    pass
            match find_static_member_symbol(ref_of(ctx), owner.as_str(), member_name):
                Option.some as member_idx:
                    let member_sym = unsafe: read(fact_symbol_ptr(ctx.facts, member_idx.value))
                    if member_sym.kind == "variant_arm":
                        emit_member_symbol_edge(
                            ref_of(ctx), member_idx.value, "variant-arm-construction",
                            line, column, member_name.len,
                        )
                        match ctx.facts.find_qname(owner.as_str()):
                            Option.some as owner_idx:
                                emit_construction_or_call(
                                    ref_of(ctx), owner_idx.value, "construction",
                                    "variant-arm-construction", line, column, member_name.len,
                                )
                            Option.none:
                                pass
                        walk_expr(ref_of(ctx), receiver)
                        return
                    if member_sym.kind == "enum_member" or member_sym.kind == "flags_member":
                        emit_member_symbol_edge(
                            ref_of(ctx), member_idx.value, "enum-member",
                            line, column, member_name.len,
                        )
                        walk_expr(ref_of(ctx), receiver)
                        return
                    if member_sym.kind == "field":
                        emit_member_symbol_edge(
                            ref_of(ctx), member_idx.value, "field-access",
                            line, column, member_name.len,
                        )
                        let _ = emit_pending_call(
                            ref_of(ctx), "", "call", "callable-field",
                            line, column, member_name.len, "field",
                            ptr_uint<-0, member_idx.value,
                            Option[ptr_uint].none(), Option[ptr_uint].none(),
                            member_name,
                        )
                        walk_expr(ref_of(ctx), receiver)
                        return
                    emit_member_symbol_edge(
                        ref_of(ctx), member_idx.value, "static-member",
                        line, column, member_name.len,
                    )
                    walk_expr(ref_of(ctx), receiver)
                    return
                Option.none:
                    pass
            if ctx.facts.find_qname(owner.as_str()).is_none():
                # Builtin/type-like receiver with no method symbol (e.g. a
                # language-level `with` or primitive helper).
                walk_expr(ref_of(ctx), receiver)
                return
            emit_edge(
                ref_of(ctx), "", "call", "unresolved", reason_prefix + "unknown-static-call",
                line, column, member_name.len,
            )
            walk_expr(ref_of(ctx), receiver)
            return
        Option.none:
            pass

    # 3. Instance method / callable field receiver.
    let recv_ty = recorded_expr_type(ref_of(ctx), receiver)
    match event_symbol_for_receiver(ref_of(ctx), receiver, recv_ty):
        Option.some as event_found:
            if member_name.equal("emit"):
                let _ = emit_pending_call(
                    ref_of(ctx), "", "call", "event-dispatch",
                    line, column, member_name.len, "event-emit",
                    ptr_uint<-0, ptr_uint<-0,
                    Option[ptr_uint].none(),
                    Option[ptr_uint].some(value = event_found.value),
                    member_name,
                )
            walk_expr(ref_of(ctx), receiver)
            return
        Option.none:
            pass
    var handled = false
    match resolve_method_for_type(ref_of(ctx), recv_ty, member_name, 0):
        Option.some as method_idx:
            emit_construction_or_call(
                ref_of(ctx), method_idx.value, "method_call",
                reason_prefix + "method-call",
                line, column, member_name.len,
            )
            handled = true
        Option.none:
            pass
    let owner = owner_from_type(ref_of(ctx), recv_ty, 0)
    if not handled and owner.kind == "dynamic":
        let iface = dynamic_interface_for_type(ref_of(ctx), recv_ty)
        let _ = emit_pending_call(
            ref_of(ctx), "", "call", "dynamic-dispatch",
            line, column, member_name.len, "dynamic",
            ptr_uint<-0, ptr_uint<-0, iface,
            Option[ptr_uint].none(), member_name,
        )
        handled = true
    if not handled and owner.kind == "named" and owner.name.len > 0:
        var text = owner_type_text(ref_of(ctx), owner)
        defer: text.release()
        match resolve_field_symbol(ref_of(ctx), text.as_str(), member_name):
            Option.some as field_idx:
                emit_member_symbol_edge(
                    ref_of(ctx), field_idx.value, "field-access",
                    line, column, member_name.len,
                )
                let _ = emit_pending_call(
                    ref_of(ctx), "", "call", "callable-field",
                    line, column, member_name.len, "field",
                    ptr_uint<-0, field_idx.value,
                    Option[ptr_uint].none(), Option[ptr_uint].none(),
                    member_name,
                )
                handled = true
            Option.none:
                pass
    if not handled:
        let hint = recorded_owner_hint(ref_of(ctx), receiver)
        if hint.kind == "dynamic":
            let _ = emit_pending_call(
                ref_of(ctx), "", "call", "dynamic-dispatch",
                line, column, member_name.len, "dynamic",
                ptr_uint<-0, ptr_uint<-0, hint.iface,
                Option[ptr_uint].none(), member_name,
            )
            handled = true
        if not handled and hint.kind == "type":
            match resolve_method_for_type(ref_of(ctx), hint.ty, member_name, 0):
                Option.some as method_idx:
                    emit_construction_or_call(
                        ref_of(ctx), method_idx.value, "method_call",
                        reason_prefix + "method-call",
                        line, column, member_name.len,
                    )
                    handled = true
                Option.none:
                    pass
        if not handled:
            match hint_resolve_method(ref_of(ctx), hint, member_name):
                Option.some as method_idx:
                    emit_construction_or_call(
                        ref_of(ctx), method_idx.value, "method_call",
                        reason_prefix + "method-call",
                        line, column, member_name.len,
                    )
                    handled = true
                Option.none:
                    pass
        if not handled:
            match hint_resolve_field(ref_of(ctx), hint, member_name):
                Option.some as field_idx:
                    emit_member_symbol_edge(
                        ref_of(ctx), field_idx.value, "field-access",
                        line, column, member_name.len,
                    )
                    let _ = emit_pending_call(
                        ref_of(ctx), "", "call", "callable-field",
                        line, column, member_name.len, "field",
                        ptr_uint<-0, field_idx.value,
                        Option[ptr_uint].none(), Option[ptr_uint].none(),
                        member_name,
                    )
                    handled = true
                Option.none:
                    pass
    if not handled:
        if member_name.equal("with") or type_is_builtin_receiver(recv_ty, 0):
            handled = true
        else:
            let hint = recorded_owner_hint(ref_of(ctx), receiver)
            if hint_is_builtin_receiver(hint):
                handled = true
    if not handled:
        let _ = emit_pending_call(
            ref_of(ctx), "", "call", reason_prefix + "unknown-receiver",
            line, column, member_name.len, "receiver",
            ptr_uint<-0, ptr_uint<-0,
            Option[ptr_uint].none(), Option[ptr_uint].none(), member_name,
        )
    walk_expr(ref_of(ctx), receiver)


function expr_position(ep: ptr[ast.Expr]) -> (ptr_uint, ptr_uint):
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return (id.line, id.column)
            ast.Expr.expr_member_access as ma:
                return (ma.line, ma.column)
            ast.Expr.expr_char_literal as ch:
                return (ch.line, ch.column)
            ast.Expr.expr_null_literal as nl:
                return (nl.line, nl.column)
            ast.Expr.expr_match as me:
                return (me.line, me.column)
            ast.Expr.expr_detach as de:
                return (de.line, de.column)
            ast.Expr.expr_expression_list as el:
                return (el.line, el.column)
            ast.Expr.expr_range as rg:
                return (rg.line, rg.column)
            ast.Expr.expr_prefix_cast as pc:
                return (pc.line, pc.column)
            ast.Expr.expr_unsafe as un:
                return (un.line, un.column)
            ast.Expr.expr_specialization as sp:
                return expr_position(sp.callee)
            ast.Expr.expr_call as call:
                return expr_position(call.callee)
            _:
                return (ptr_uint<-0, ptr_uint<-0)


function walk_identifier(ctx: ref[WalkContext], id_name: str, line: ptr_uint, column: ptr_uint) -> void:
    if scope_is_local(ref_of(ctx), id_name):
        return
    let mf = unsafe: read(ctx.mf)
    let fn_ptr = mf.functions.get(id_name)
    if fn_ptr != null:
        let idx = unsafe: read(fn_ptr)
        emit_symbol_edge_by_index(
            ref_of(ctx), idx, "value_reference", "proven", "callable-value",
            line, column, id_name.len,
        )
        return
    let val_ptr = mf.values.get(id_name)
    if val_ptr != null:
        let idx = unsafe: read(val_ptr)
        emit_symbol_edge_by_index(
            ref_of(ctx), idx, "value_reference", "proven", "value-reference",
            line, column, id_name.len,
        )
        return


function is_builtin_call_like(id_name: str) -> bool:
    if analyzer.is_builtin_call_name(id_name):
        return true
    if is_builtin_type_name(id_name):
        return true
    if id_name.equal("size_of") or id_name.equal("align_of") or id_name.equal("zero"):
        return true
    if id_name.equal("cast") or id_name.equal("reinterpret") or id_name.equal("adapt"):
        return true
    if id_name.equal("simd") or id_name.equal("move_value") or id_name.equal("type_of"):
        return true
    if id_name.equal("field_of") or id_name.equal("fields_of") or id_name.equal("attribute_of"):
        return true
    if id_name.equal("attributes_of") or id_name.equal("members_of") or id_name.equal("attribute_arg"):
        return true
    if id_name.equal("has_attribute") or id_name.equal("callable_of") or id_name.equal("static_assert"):
        return true
    if id_name.equal("read") or id_name.equal("volatile_read") or id_name.equal("volatile_write"):
        return true
    if id_name.equal("ptr_of") or id_name.equal("const_ptr_of") or id_name.equal("ref_of"):
        return true
    if id_name.equal("fatal") or id_name.equal("asm"):
        return true
    if id_name.equal("hash") or id_name.equal("equal") or id_name.equal("order") or id_name.equal("default"):
        return true
    if (
        id_name.equal("expect") or id_name.equal("expect_eq")
        or id_name.equal("expect_ne") or id_name.equal("assert")
    ):
        return true
    return false


function walk_identifier_call(
    ctx: ref[WalkContext],
    id_name: str,
    line: ptr_uint,
    column: ptr_uint,
    has_specialization: bool,
) -> void:
    if scope_is_local(ref_of(ctx), id_name):
        match scope_lookup_binding(ref_of(ctx), id_name):
            Option.some as binding_found:
                let _ = emit_pending_call(
                    ref_of(ctx), "", "call", "indirect-call",
                    line, column, id_name.len, "local",
                    binding_found.value, ptr_uint<-0,
                    Option[ptr_uint].none(), Option[ptr_uint].none(), id_name,
                )
            Option.none:
                emit_edge(
                    ref_of(ctx), "", "call", "unresolved", "indirect-call",
                    line, column, id_name.len,
                )
        return
    let mf = unsafe: read(ctx.mf)
    let fn_ptr = mf.functions.get(id_name)
    if fn_ptr != null:
        let idx = unsafe: read(fn_ptr)
        emit_construction_or_call(
            ref_of(ctx), idx, "call",
            if has_specialization: "specialized-direct-call" else: "direct-call",
            line, column, id_name.len,
        )
        return
    let type_ptr = mf.types.get(id_name)
    if type_ptr != null:
        let idx = unsafe: read(type_ptr)
        emit_construction_or_call(
            ref_of(ctx), idx, "construction", "type-construction",
            line, column, id_name.len,
        )
        return
    let val_ptr = mf.values.get(id_name)
    if val_ptr != null:
        let idx = unsafe: read(val_ptr)
        emit_edge(
            ref_of(ctx), "", "call", "unresolved", "indirect-call",
            line, column, id_name.len,
        )
        emit_symbol_edge_by_index(
            ref_of(ctx), idx, "value_reference", "proven", "global-callable",
            line, column, id_name.len,
        )
        return
    if is_builtin_call_like(id_name):
        return
    emit_edge(
        ref_of(ctx), "", "call", "unresolved", "unknown-callee",
        line, column, id_name.len,
    )


function walk_call(
    ctx: ref[WalkContext],
    call_expr: ptr[ast.Expr],
    callee: ptr[ast.Expr],
    args: span[ast.Argument],
) -> void:
    var actual_callee = callee
    var has_specialization = false
    unsafe:
        match read(actual_callee):
            ast.Expr.expr_specialization as sp:
                has_specialization = true
                var ti: ptr_uint = 0
                while ti < sp.arguments.len:
                    let arg = read(sp.arguments.data + ti)
                    walk_type_ref(ref_of(ctx), read(arg.value), "type-argument")
                    ti += 1
                actual_callee = sp.callee
            _:
                pass
        match read(actual_callee):
            ast.Expr.expr_identifier as id:
                walk_identifier_call(ref_of(ctx), id.name, id.line, id.column, has_specialization)
            ast.Expr.expr_member_access as ma:
                handle_member_call(
                    ref_of(ctx), ma.receiver, ma.member_name, ma.line, ma.column,
                    has_specialization,
                )
            _:
                let (line, column) = expr_position(actual_callee)
                emit_edge(
                    ref_of(ctx), "", "call", "unresolved", "indirect-call",
                    line, column, 0,
                )
                walk_expr(ref_of(ctx), actual_callee)
    var ranges = vec.Vec[EdgeRange].create()
    defer: ranges.release()
    var ai: ptr_uint = 0
    while ai < args.len:
        let arg = unsafe: read(args.data + ai)
        let start = ctx.facts.edges.len()
        walk_expr(ref_of(ctx), arg.arg_value)
        let finish = ctx.facts.edges.len()
        ranges.push(EdgeRange(start = start, end = finish))
        ai += 1
    let info = peek_callee_info(ref_of(ctx), actual_callee)
    if info.kind == "function" or info.kind == "method":
        record_call_arguments(
            ref_of(ctx), info.symbol_index, args, ranges.as_span(),
        )
    else if info.kind == "construction":
        record_struct_initializer(
            ref_of(ctx), info.symbol_index, args, ranges.as_span(),
        )
    else if info.kind == "event":
        match info.event:
            Option.some as event_found:
                if (
                    args.len > 0 and ranges.len() > 0
                    and (info.member_name.equal("subscribe")
                    or info.member_name.equal("subscribe_once"))
                ):
                    let range_ptr = ranges.get(0) else:
                        return
                    record_event_subscription(
                        ref_of(ctx), event_found.value,
                        unsafe: read(args.data),
                        unsafe: read(range_ptr),
                    )
            Option.none:
                pass
    else if info.kind == "local":
        let bp = ctx.shared.bindings.get(info.binding_id)
        if bp != null:
            let binding = unsafe: read(bp)
            if binding.source.tainted:
                shared_mark_expr_tainted(ref_of(ctx), call_expr)
    else if info.kind == "builtin":
        pass
    else if info.kind == "unknown":
        shared_mark_expr_tainted(ref_of(ctx), call_expr)


function walk_member_expr(
    ctx: ref[WalkContext],
    receiver: ptr[ast.Expr],
    member_name: str,
    line: ptr_uint,
    column: ptr_uint,
) -> void:
    if member_name.len == 0:
        walk_expr(ref_of(ctx), receiver)
        return
    # Imported module value/function/type access.
    match imported_alias_module(ref_of(ctx), receiver):
        Option.some as module_opt:
            let target_module = module_opt.value
            match symbols.module_function_symbol(ctx.facts, target_module, member_name):
                Option.some as found:
                    let sym = unsafe: read(fact_symbol_ptr(ctx.facts, found.value))
                    emit_edge(
                        ref_of(ctx), sym.qualified_name.as_str(), "value_reference",
                        "proven", "imported-callable-value", line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            match symbols.module_value_symbol(ctx.facts, target_module, member_name):
                Option.some as found:
                    let sym = unsafe: read(fact_symbol_ptr(ctx.facts, found.value))
                    emit_edge(
                        ref_of(ctx), sym.qualified_name.as_str(), "value_reference",
                        "proven", "imported-value", line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            match symbols.module_type_symbol(ctx.facts, target_module, member_name):
                Option.some as found:
                    emit_construction_or_call(
                        ref_of(ctx), found.value, "type_reference", "imported-type",
                        line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            return
        Option.none:
            pass
    # Static type member (`Color.red`, `Option.some`, `Type.CONST`).
    match resolve_type_expr(ref_of(ctx), receiver):
        Option.some as owner_opt:
            var owner = owner_opt.value
            defer: owner.release()
            match find_static_member_symbol(ref_of(ctx), owner.as_str(), member_name):
                Option.some as member_idx:
                    let member_sym = unsafe: read(fact_symbol_ptr(ctx.facts, member_idx.value))
                    var reason = "static-member"
                    if member_sym.kind == "enum_member" or member_sym.kind == "flags_member":
                        reason = "enum-member"
                    else if member_sym.kind == "variant_arm":
                        reason = "variant-arm"
                    else if member_sym.kind == "field":
                        reason = "field-access"
                    emit_member_symbol_edge(
                        ref_of(ctx), member_idx.value, reason, line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            # A generic specialization member like `Vec[int].none` resolves to
            # the type's arm through the same static lookup above; if absent,
            # try a static method reference used as a value.
            match method_lookup_text(ref_of(ctx), owner.as_str(), member_name):
                Option.some as found:
                    emit_symbol_edge_by_index(
                        ref_of(ctx), found.value, "value_reference", "proven",
                        "callable-value", line, column, member_name.len,
                    )
                Option.none:
                    pass
            return
        Option.none:
            pass
    # Instance field/member access.
    let recv_ty = recorded_expr_type(ref_of(ctx), receiver)
    let owner = owner_from_type(ref_of(ctx), recv_ty, 0)
    var field_found = false
    if owner.kind == "named" and owner.name.len > 0:
        var text = owner_type_text(ref_of(ctx), owner)
        defer: text.release()
        match resolve_field_symbol(ref_of(ctx), text.as_str(), member_name):
            Option.some as member_idx:
                let member_sym = unsafe: read(fact_symbol_ptr(ctx.facts, member_idx.value))
                var reason = "field-access"
                if member_sym.kind == "enum_member" or member_sym.kind == "flags_member":
                    reason = "enum-member"
                else if member_sym.kind == "variant_arm":
                    reason = "variant-arm"
                emit_member_symbol_edge(
                    ref_of(ctx), member_idx.value, reason, line, column, member_name.len,
                )
                field_found = true
            Option.none:
                pass
    if not field_found:
        let hint = recorded_owner_hint(ref_of(ctx), receiver)
        match hint_resolve_field(ref_of(ctx), hint, member_name):
            Option.some as member_idx:
                emit_member_symbol_edge(
                    ref_of(ctx), member_idx.value, "field-access",
                    line, column, member_name.len,
                )
                field_found = true
            Option.none:
                pass
    if not field_found:
        match resolve_method_for_type(ref_of(ctx), recv_ty, member_name, 0):
            Option.some as method_idx:
                emit_symbol_edge_by_index(
                    ref_of(ctx), method_idx.value, "value_reference", "proven",
                    "callable-value", line, column, member_name.len,
                )
                field_found = true
            Option.none:
                pass
    if not field_found:
        let hint = recorded_owner_hint(ref_of(ctx), receiver)
        match hint_resolve_method(ref_of(ctx), hint, member_name):
            Option.some as method_idx:
                emit_symbol_edge_by_index(
                    ref_of(ctx), method_idx.value, "value_reference", "proven",
                    "callable-value", line, column, member_name.len,
                )
            Option.none:
                pass
    walk_expr(ref_of(ctx), receiver)


function walk_expr(ctx: ref[WalkContext], ep: ptr[ast.Expr]) -> void:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                walk_identifier(ref_of(ctx), id.name, id.line, id.column)
            ast.Expr.expr_integer_literal:
                pass
            ast.Expr.expr_float_literal:
                pass
            ast.Expr.expr_string_literal:
                pass
            ast.Expr.expr_char_literal:
                pass
            ast.Expr.expr_bool_literal:
                pass
            ast.Expr.expr_null_literal as nl:
                let target = nl.target_type
                if target != null:
                    walk_type_ref(ref_of(ctx), read(target), "null-type")
            ast.Expr.expr_format_string as fs:
                var pi: ptr_uint = 0
                while pi < fs.parts.len:
                    let part = read(fs.parts.data + pi)
                    match part:
                        ast.FormatStringPart.fmt_expr as fe:
                            walk_expr(ref_of(ctx), fe.expression)
                        ast.FormatStringPart.fmt_text:
                            pass
                    pi += 1
            ast.Expr.expr_binary_op as bin:
                walk_expr(ref_of(ctx), bin.left)
                walk_expr(ref_of(ctx), bin.right)
            ast.Expr.expr_unary_op as un:
                walk_expr(ref_of(ctx), un.operand)
            ast.Expr.expr_member_access as ma:
                walk_member_expr(ref_of(ctx), ma.receiver, ma.member_name, ma.line, ma.column)
            ast.Expr.expr_call as call:
                walk_call(ref_of(ctx), ep, call.callee, call.args)
            ast.Expr.expr_index_access as ix:
                walk_expr(ref_of(ctx), ix.receiver)
                walk_expr(ref_of(ctx), ix.index)
            ast.Expr.expr_specialization as sp:
                var ti: ptr_uint = 0
                while ti < sp.arguments.len:
                    let arg = read(sp.arguments.data + ti)
                    walk_type_ref(ref_of(ctx), read(arg.value), "type-argument")
                    ti += 1
                walk_expr(ref_of(ctx), sp.callee)
            ast.Expr.expr_if as iff:
                walk_expr(ref_of(ctx), iff.condition)
                walk_expr(ref_of(ctx), iff.then_expr)
                walk_expr(ref_of(ctx), iff.else_expr)
            ast.Expr.expr_match as me:
                walk_expr(ref_of(ctx), me.scrutinee)
                var mi: ptr_uint = 0
                while mi < me.arms.len:
                    let arm = read(me.arms.data + mi)
                    scope_enter(ref_of(ctx))
                    match arm.binding_name:
                        Option.some as binding:
                            scope_bind(ref_of(ctx), binding.value)
                        Option.none:
                            pass
                    var pat = arm.pattern
                    if pat != null:
                        bind_pattern_bindings(ref_of(ctx), read(pat))
                    walk_expr(ref_of(ctx), arm.value)
                    scope_leave(ref_of(ctx))
                    mi += 1
            ast.Expr.expr_proc as pr:
                scope_enter(ref_of(ctx))
                var pi: ptr_uint = 0
                while pi < pr.method_params.len:
                    let param = read(pr.method_params.data + pi)
                    let hint = hint_from_type_ref(ref_of(ctx), param.param_type)
                    var source = callable_source_create()
                    if hint.kind == "callable" or type_is_callable(hint.ty):
                        source.callable = true
                    let _ = scope_bind_info(
                        ref_of(ctx), param.name, hint, source, true,
                        Option[ptr_uint].none(), ptr_uint<-0,
                    )
                    walk_type_ref(ref_of(ctx), param.param_type, "parameter-type")
                    pi += 1
                let ret = pr.return_type
                if ret != null:
                    walk_type_ref(ref_of(ctx), read(ret), "return-type")
                walk_stmt(ref_of(ctx), read(pr.body))
                scope_leave(ref_of(ctx))
            ast.Expr.expr_await as aw:
                walk_expr(ref_of(ctx), aw.expression)
            ast.Expr.expr_detach as det:
                walk_expr(ref_of(ctx), det.expression)
            ast.Expr.expr_expression_list as el:
                var ei: ptr_uint = 0
                while ei < el.elements.len:
                    walk_expr(ref_of(ctx), unsafe: el.elements.data + ei)
                    ei += 1
            ast.Expr.expr_named as nm:
                walk_expr(ref_of(ctx), nm.value)
            ast.Expr.expr_range as rg:
                walk_expr(ref_of(ctx), rg.start_expr)
                walk_expr(ref_of(ctx), rg.end_expr)
            ast.Expr.expr_prefix_cast as pc:
                walk_type_ref(ref_of(ctx), read(pc.target_type), "cast-type")
                walk_expr(ref_of(ctx), pc.expression)
                shared_mark_expr_tainted(ref_of(ctx), ep)
            ast.Expr.expr_unsafe as un:
                walk_expr(ref_of(ctx), un.expression)
            ast.Expr.expr_sizeof as sz:
                walk_type_ref(ref_of(ctx), read(sz.target_type), "sizeof-type")
            ast.Expr.expr_alignof as al:
                walk_type_ref(ref_of(ctx), read(al.target_type), "alignof-type")
            ast.Expr.expr_offsetof as off:
                walk_type_ref(ref_of(ctx), read(off.target_type), "offsetof-type")
            ast.Expr.expr_error:
                pass


function bind_pattern_bindings(ctx: ref[WalkContext], pattern: ast.Expr) -> void:
    match pattern:
        ast.Expr.expr_call as call:
            var i: ptr_uint = 0
            while i < call.args.len:
                let arg = unsafe: read(call.args.data + i)
                match arg.arg_name:
                    Option.none:
                        match unsafe: read(arg.arg_value):
                            ast.Expr.expr_identifier as id:
                                scope_bind(ref_of(ctx), id.name)
                            _:
                                pass
                    Option.some:
                        pass
                i += 1
        ast.Expr.expr_identifier as id:
            scope_bind(ref_of(ctx), id.name)
        _:
            pass


function recorded_expr_type_opt(ctx: ref[WalkContext], ep: ptr[ast.Expr]?) -> types.Type:
    let p = ep else:
        return types.Type.ty_error
    return recorded_expr_type(ctx, p)


function hint_for_expr_opt(ctx: ref[WalkContext], ep: ptr[ast.Expr]?) -> BindingHint:
    let p = ep else:
        return binding_hint_none()
    return hint_for_expr_value(ctx, p)


function source_from_expr_opt(ctx: ref[WalkContext], ep: ptr[ast.Expr]?) -> CallableSource:
    let p = ep else:
        return callable_source_create()
    return source_from_expr(ctx, p)


function walk_expr_opt(ctx: ref[WalkContext], ep: ptr[ast.Expr]?) -> void:
    let p = ep else:
        return
    walk_expr(ref_of(ctx), p)


function walk_stmt_opt(ctx: ref[WalkContext], sp: ptr[ast.Stmt]?) -> void:
    if sp != null:
        walk_stmt(ref_of(ctx), unsafe: read(sp))


function walk_span_stmts(ctx: ref[WalkContext], statements: span[ast.Stmt]) -> void:
    var index: ptr_uint = 0
    while index < statements.len:
        walk_stmt(ref_of(ctx), unsafe: read(statements.data + index))
        index += 1


function walk_stmt(ctx: ref[WalkContext], sp: ast.Stmt) -> void:
    match sp:
        ast.Stmt.stmt_block as blk:
            scope_enter(ref_of(ctx))
            walk_span_stmts(ref_of(ctx), blk.statements)
            scope_leave(ref_of(ctx))
        ast.Stmt.stmt_local as loc:
            match loc.destructure_type_name:
                Option.some as type_name:
                    var qname = string.String.create()
                    defer: qname.release()
                    qname.append(unsafe: read(ctx.module).name)
                    qname.push_byte(46)
                    qname.append(type_name.value)
                    match ctx.facts.find_qname(qname.as_str()):
                        Option.some as found:
                            emit_type_reference(
                                ref_of(ctx), Option[ptr_uint].some(value = found.value),
                                "destructure-type", loc.line, loc.column, type_name.value.len,
                            )
                        Option.none:
                            pass
                Option.none:
                    pass
            let declared_type = loc.stmt_type
            if declared_type != null:
                walk_type_ref(ref_of(ctx), unsafe: read(declared_type), "local-type")
            var range = EdgeRange(
                start = ctx.facts.edges.len(), end = ctx.facts.edges.len(),
            )
            var value_ty = types.Type.ty_error
            if loc.value != null:
                walk_expr_opt(ref_of(ctx), loc.value)
                value_ty = recorded_expr_type_opt(ref_of(ctx), loc.value)
            range.end = ctx.facts.edges.len()
            var hint = binding_hint_none()
            if declared_type != null:
                hint = hint_from_type_ref(ref_of(ctx), unsafe: read(declared_type))
            else if loc.value != null:
                hint = hint_for_expr_opt(ref_of(ctx), loc.value)
            var source = callable_source_create()
            if loc.value != null:
                source = source_from_expr_opt(ref_of(ctx), loc.value)
            let hint_callable = hint.kind == "callable" or type_is_callable(hint.ty)
            if hint_callable or type_is_callable(value_ty) or source.callable or source.tainted:
                source.callable = true
                if loc.value != null and not callable_source_has_value(ref_of(source)):
                    source.tainted = true
            let binding_id = scope_bind_info(
                ref_of(ctx), loc.name, hint, source, false,
                Option[ptr_uint].none(), ptr_uint<-0,
            )
            shared_record_downgrade(
                ref_of(ctx), range, "callable-binding", "binding", binding_id,
            )
            match loc.destructure_bindings:
                Option.some as bindings:
                    var bi: ptr_uint = 0
                    while bi < bindings.value.len:
                        scope_bind(ref_of(ctx), unsafe: read(bindings.value.data + bi))
                        bi += 1
                Option.none:
                    pass
            let else_body = loc.else_body
            if else_body != null:
                scope_enter(ref_of(ctx))
                match loc.else_binding:
                    Option.some as binding:
                        scope_bind(ref_of(ctx), binding.value)
                    Option.none:
                        pass
                walk_stmt(ref_of(ctx), unsafe: read(else_body))
                scope_leave(ref_of(ctx))
        ast.Stmt.stmt_assignment as assign:
            walk_expr(ref_of(ctx), assign.target)
            let assign_start = ctx.facts.edges.len()
            walk_expr(ref_of(ctx), assign.value)
            let assign_range = EdgeRange(
                start = assign_start, end = ctx.facts.edges.len(),
            )
            match unsafe: read(assign.target):
                ast.Expr.expr_identifier as target_id:
                    match scope_lookup_binding(ref_of(ctx), target_id.name):
                        Option.some as binding_found:
                            let bp = ctx.shared.bindings.get(binding_found.value)
                            if bp != null:
                                let value_ty = recorded_expr_type(
                                    ref_of(ctx), assign.value,
                                )
                                if (
                                    type_is_callable(unsafe: read(bp).hint.ty)
                                    or unsafe: read(bp).hint.kind == "callable"
                                    or type_is_callable(value_ty)
                                ):
                                    var incoming = source_from_expr(
                                        ref_of(ctx), assign.value,
                                    )
                                    incoming.callable = true
                                    if not callable_source_has_value(ref_of(incoming)):
                                        incoming.tainted = true
                                    let _ = callable_source_merge_into(
                                        ref_of(unsafe: read(bp).source),
                                        ref_of(incoming),
                                    )
                                    shared_record_downgrade(
                                        ref_of(ctx), assign_range, "callable-binding",
                                        "binding", binding_found.value,
                                    )
                                    callable_source_release(ref_of(incoming))
                        Option.none:
                            pass
                ast.Expr.expr_member_access as ma:
                    let recv_ty = recorded_expr_type(ref_of(ctx), ma.receiver)
                    var field_opt = Option[ptr_uint].none()
                    let owner = owner_from_type(ref_of(ctx), recv_ty, 0)
                    if owner.kind == "named" and owner.name.len > 0:
                        var text = owner_type_text(ref_of(ctx), owner)
                        defer: text.release()
                        match resolve_field_symbol(
                            ref_of(ctx), text.as_str(), ma.member_name,
                        ):
                            Option.some as found:
                                field_opt = Option[ptr_uint].some(value = found.value)
                            Option.none:
                                pass
                    if field_opt == Option[ptr_uint].none:
                        let hint = recorded_owner_hint(ref_of(ctx), ma.receiver)
                        match hint_resolve_field(
                            ref_of(ctx), hint, ma.member_name,
                        ):
                            Option.some as found:
                                field_opt = Option[ptr_uint].some(value = found.value)
                            Option.none:
                                pass
                    match field_opt:
                        Option.some as found:
                            record_field_assignment(
                                ref_of(ctx), found.value, assign.value, assign_range,
                            )
                        Option.none:
                            pass
                _:
                    pass
        ast.Stmt.stmt_if as iff:
            var bi: ptr_uint = 0
            while bi < iff.branches.len:
                let branch = unsafe: read(iff.branches.data + bi)
                walk_expr(ref_of(ctx), branch.condition)
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(branch.body))
                scope_leave(ref_of(ctx))
                bi += 1
            let else_body = iff.else_body
            if else_body != null:
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(else_body))
                scope_leave(ref_of(ctx))
        ast.Stmt.stmt_while as wh:
            walk_expr(ref_of(ctx), wh.condition)
            let body = wh.body
            if body != null:
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(body))
                scope_leave(ref_of(ctx))
        ast.Stmt.stmt_for as fr:
            var ii: ptr_uint = 0
            while ii < fr.iterables.len:
                walk_expr(ref_of(ctx), unsafe: fr.iterables.data + ii)
                ii += 1
            scope_enter(ref_of(ctx))
            var bi: ptr_uint = 0
            while bi < fr.bindings.len:
                let binding = unsafe: read(fr.bindings.data + bi)
                scope_bind(ref_of(ctx), binding.name)
                bi += 1
            let body = fr.body
            if body != null:
                walk_stmt(ref_of(ctx), unsafe: read(body))
            scope_leave(ref_of(ctx))
        ast.Stmt.stmt_match as m:
            walk_expr(ref_of(ctx), m.scrutinee)
            var ai: ptr_uint = 0
            while ai < m.arms.len:
                let arm = unsafe: read(m.arms.data + ai)
                scope_enter(ref_of(ctx))
                match arm.binding_name:
                    Option.some as binding:
                        scope_bind(ref_of(ctx), binding.value)
                    Option.none:
                        pass
                let pat = arm.pattern
                if pat != null:
                    bind_pattern_bindings(ref_of(ctx), unsafe: read(pat))
                let body = arm.body
                if body != null:
                    walk_stmt(ref_of(ctx), unsafe: read(body))
                scope_leave(ref_of(ctx))
                ai += 1
        ast.Stmt.stmt_ret as r:
            let ret_start = ctx.facts.edges.len()
            walk_expr_opt(ref_of(ctx), r.value)
            let ret_range = EdgeRange(
                start = ret_start, end = ctx.facts.edges.len(),
            )
            record_return_value_opt(ref_of(ctx), r.value, ret_range)
        ast.Stmt.stmt_break:
            pass
        ast.Stmt.stmt_continue:
            pass
        ast.Stmt.stmt_pass:
            pass
        ast.Stmt.stmt_defer as d:
            walk_expr_opt(ref_of(ctx), d.expression)
            let body = d.body
            if body != null:
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(body))
                scope_leave(ref_of(ctx))
        ast.Stmt.stmt_unsafe as u:
            let body = u.body
            if body != null:
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(body))
                scope_leave(ref_of(ctx))
        ast.Stmt.stmt_expression as ex:
            walk_expr(ref_of(ctx), ex.expression)
        ast.Stmt.stmt_static_assert as sa:
            walk_expr(ref_of(ctx), sa.condition)
            walk_expr_opt(ref_of(ctx), sa.message)
        ast.Stmt.stmt_emit as em:
            let decl = em.declaration
            if decl != null:
                walk_decl(ref_of(ctx), unsafe: read(decl), "")
        ast.Stmt.stmt_when as wh:
            walk_expr(ref_of(ctx), wh.discriminant)
            var bi: ptr_uint = 0
            while bi < wh.branches.len:
                let branch = unsafe: read(wh.branches.data + bi)
                scope_enter(ref_of(ctx))
                match branch.binding_name:
                    Option.some as binding:
                        scope_bind(ref_of(ctx), binding.value)
                    Option.none:
                        pass
                walk_span_stmts(ref_of(ctx), branch.body)
                scope_leave(ref_of(ctx))
                bi += 1
            let else_body = wh.else_body
            if else_body != null:
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(else_body))
                scope_leave(ref_of(ctx))
        ast.Stmt.stmt_parallel_block as pb:
            var pi: ptr_uint = 0
            while pi < pb.bodies.len:
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(pb.bodies.data + pi))
                scope_leave(ref_of(ctx))
                pi += 1
        ast.Stmt.stmt_gather as g:
            var gi: ptr_uint = 0
            while gi < g.handles.len:
                walk_expr(ref_of(ctx), unsafe: g.handles.data + gi)
                gi += 1
        ast.Stmt.stmt_error:
            pass
        ast.Stmt.stmt_error_block as eb:
            scope_enter(ref_of(ctx))
            walk_stmt(ref_of(ctx), unsafe: read(eb.body))
            scope_leave(ref_of(ctx))


function container_for_symbol(ctx: ref[WalkContext], qualified: str) -> void:
    match ctx.facts.find_qname(qualified):
        Option.some as found:
            let sym = unsafe: read(fact_symbol_ptr(ctx.facts, found.value))
            container_set(ref_of(ctx), sym.qualified_name.as_str())
        Option.none:
            pass


function walk_function_like(
    ctx: ref[WalkContext],
    qualified: str,
    type_params: span[ast.TypeParam],
    params: span[ast.Param],
    return_type: ptr[ast.TypeRef]?,
    body: ptr[ast.Stmt]?,
    bind_this: bool,
) -> void:
    container_for_symbol(ref_of(ctx), qualified)
    let fn_opt = current_function_symbol(ref_of(ctx))
    var sig_opt = Option[analyzer.FnSig].none()
    match fn_opt:
        Option.some as fn_index:
            match fn_sig_lookup(ref_of(ctx), fn_index.value):
                Option.some as sig:
                    sig_opt = Option[analyzer.FnSig].some(value = sig.value)
                Option.none:
                    pass
        Option.none:
            pass
    let tp_saved = type_params_enter(ref_of(ctx))
    bind_type_params(ref_of(ctx), type_params)
    walk_type_param_constraints(ref_of(ctx), type_params)
    var pi: ptr_uint = 0
    while pi < params.len:
        let param = unsafe: read(params.data + pi)
        walk_type_ref(ref_of(ctx), param.param_type, "parameter-type")
        pi += 1
    if return_type != null:
        walk_type_ref(ref_of(ctx), unsafe: read(return_type), "return-type")
    let body_ptr = body
    if body_ptr != null:
        scope_enter(ref_of(ctx))
        if bind_this:
            var this_hint = binding_hint_none()
            match fn_opt:
                Option.some as fn_index:
                    let owner_sym = unsafe: read(fact_symbol_ptr(ctx.facts, fn_index.value))
                    if owner_sym.owner_type.len > 0:
                        this_hint = BindingHint(
                            kind = "named", ty = types.Type.ty_error, module = "",
                            name = owner_sym.owner_type.as_str(),
                            iface = Option[ptr_uint].none(), call_return = null,
                        )
                Option.none:
                    pass
            let _ = scope_bind_info(
                ref_of(ctx), "this", this_hint, callable_source_create(),
                false, Option[ptr_uint].none(), ptr_uint<-0,
            )
        pi = 0
        while pi < params.len:
            let param = unsafe: read(params.data + pi)
            var hint = hint_from_type_ref(ref_of(ctx), param.param_type)
            match sig_opt:
                Option.some as sig:
                    if pi < sig.value.params.len:
                        let entry = unsafe: read(sig.value.params.data + pi)
                        hint = hint_from_type(ref_of(ctx), entry.ty)
                Option.none:
                    pass
            var source = callable_source_create()
            if hint.kind == "callable" or type_is_callable(hint.ty):
                source.callable = true
            let _ = scope_bind_info(
                ref_of(ctx), param.name, hint, source, true, fn_opt, pi,
            )
            pi += 1
        walk_stmt(ref_of(ctx), unsafe: read(body_ptr))
        scope_leave(ref_of(ctx))
    type_params_leave(ref_of(ctx), tp_saved)


function walk_decl(ctx: ref[WalkContext], decl: ast.Decl, prefix: str) -> void:
    let module_name = unsafe: read(ctx.module).name
    match decl:
        ast.Decl.decl_function as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            walk_function_like(
                ref_of(ctx), qualified.as_str(), item.type_params, item.method_params,
                item.return_type, item.body, false,
            )
        ast.Decl.decl_extern_function as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let tp_saved = type_params_enter(ref_of(ctx))
            bind_type_params(ref_of(ctx), item.type_params)
            walk_type_param_constraints(ref_of(ctx), item.type_params)
            var pi: ptr_uint = 0
            while pi < item.extern_params.len:
                let param = unsafe: read(item.extern_params.data + pi)
                walk_type_ref(ref_of(ctx), param.param_type, "parameter-type")
                pi += 1
            let ret = item.return_type
            if ret != null:
                walk_type_ref(ref_of(ctx), unsafe: read(ret), "return-type")
            type_params_leave(ref_of(ctx), tp_saved)
        ast.Decl.decl_foreign_function as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let tp_saved = type_params_enter(ref_of(ctx))
            bind_type_params(ref_of(ctx), item.type_params)
            walk_type_param_constraints(ref_of(ctx), item.type_params)
            var pi: ptr_uint = 0
            while pi < item.foreign_params.len:
                let param = unsafe: read(item.foreign_params.data + pi)
                walk_type_ref(ref_of(ctx), param.param_type, "parameter-type")
                pi += 1
            walk_type_ref(ref_of(ctx), unsafe: read(item.return_type), "return-type")
            type_params_leave(ref_of(ctx), tp_saved)
        ast.Decl.decl_struct as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let tp_saved = type_params_enter(ref_of(ctx))
            bind_type_params(ref_of(ctx), item.type_params)
            walk_type_param_constraints(ref_of(ctx), item.type_params)
            walk_impl_list(ref_of(ctx), item.impl_list)
            var member_prefix = string.String.create()
            defer: member_prefix.release()
            member_prefix.append(prefix)
            member_prefix.append(item.name)
            member_prefix.push_byte(46)
            var fi: ptr_uint = 0
            while fi < item.struct_fields.len:
                let field = unsafe: read(item.struct_fields.data + fi)
                var fq = symbols.qualified_name_for(module_name, member_prefix.as_str(), field.name)
                defer: fq.release()
                container_for_symbol(ref_of(ctx), fq.as_str())
                walk_type_ref(ref_of(ctx), field.field_type, "field-type")
                fi += 1
            var ni: ptr_uint = 0
            while ni < item.nested_types.len:
                walk_decl(ref_of(ctx), unsafe: read(item.nested_types.data + ni), member_prefix.as_str())
                ni += 1
            var ei: ptr_uint = 0
            while ei < item.struct_events.len:
                walk_decl(ref_of(ctx), unsafe: read(item.struct_events.data + ei), member_prefix.as_str())
                ei += 1
            type_params_leave(ref_of(ctx), tp_saved)
        ast.Decl.decl_union as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            var member_prefix = string.String.create()
            defer: member_prefix.release()
            member_prefix.append(prefix)
            member_prefix.append(item.name)
            member_prefix.push_byte(46)
            var fi: ptr_uint = 0
            while fi < item.union_fields.len:
                let field = unsafe: read(item.union_fields.data + fi)
                var fq = symbols.qualified_name_for(module_name, member_prefix.as_str(), field.name)
                defer: fq.release()
                container_for_symbol(ref_of(ctx), fq.as_str())
                walk_type_ref(ref_of(ctx), field.field_type, "field-type")
                fi += 1
        ast.Decl.decl_enum as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let backing = item.backing_type
            if backing != null:
                walk_type_ref(ref_of(ctx), unsafe: read(backing), "backing-type")
            var mi: ptr_uint = 0
            while mi < item.enum_members.len:
                let member = unsafe: read(item.enum_members.data + mi)
                walk_expr_opt(ref_of(ctx), member.value)
                mi += 1
        ast.Decl.decl_flags as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let backing = item.backing_type
            if backing != null:
                walk_type_ref(ref_of(ctx), unsafe: read(backing), "backing-type")
            var mi: ptr_uint = 0
            while mi < item.flags_members.len:
                let member = unsafe: read(item.flags_members.data + mi)
                walk_expr_opt(ref_of(ctx), member.value)
                mi += 1
        ast.Decl.decl_variant as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let tp_saved = type_params_enter(ref_of(ctx))
            bind_type_params(ref_of(ctx), item.type_params)
            walk_type_param_constraints(ref_of(ctx), item.type_params)
            var arm_prefix = string.String.create()
            defer: arm_prefix.release()
            arm_prefix.append(prefix)
            arm_prefix.append(item.name)
            arm_prefix.push_byte(46)
            var ai: ptr_uint = 0
            while ai < item.variant_arms.len:
                let arm = unsafe: read(item.variant_arms.data + ai)
                var arm_q = symbols.qualified_name_for(module_name, arm_prefix.as_str(), arm.name)
                defer: arm_q.release()
                container_for_symbol(ref_of(ctx), arm_q.as_str())
                var field_prefix = string.String.create()
                defer: field_prefix.release()
                field_prefix.append(arm_q.as_str())
                field_prefix.push_byte(46)
                var fi: ptr_uint = 0
                while fi < arm.arm_fields.len:
                    let field = unsafe: read(arm.arm_fields.data + fi)
                    var payload_q = string.String.create()
                    defer: payload_q.release()
                    payload_q.append(field_prefix.as_str())
                    payload_q.append(field.name)
                    container_for_symbol(ref_of(ctx), payload_q.as_str())
                    walk_type_ref(ref_of(ctx), field.field_type, "field-type")
                    fi += 1
                ai += 1
            type_params_leave(ref_of(ctx), tp_saved)
        ast.Decl.decl_opaque as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            walk_impl_list(ref_of(ctx), item.opaque_implements)
        ast.Decl.decl_type_alias as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            walk_type_ref(ref_of(ctx), unsafe: read(item.target), "alias-target")
        ast.Decl.decl_interface as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let tp_saved = type_params_enter(ref_of(ctx))
            bind_type_params(ref_of(ctx), item.type_params)
            walk_type_param_constraints(ref_of(ctx), item.type_params)
            var iface_prefix = string.String.create()
            defer: iface_prefix.release()
            iface_prefix.append(prefix)
            iface_prefix.append(item.name)
            iface_prefix.push_byte(46)
            var mi: ptr_uint = 0
            while mi < item.interface_methods.len:
                let method = unsafe: read(item.interface_methods.data + mi)
                var mq = symbols.qualified_name_for(module_name, iface_prefix.as_str(), method.name)
                defer: mq.release()
                container_for_symbol(ref_of(ctx), mq.as_str())
                var pi: ptr_uint = 0
                while pi < method.method_params.len:
                    let param = unsafe: read(method.method_params.data + pi)
                    walk_type_ref(ref_of(ctx), param.param_type, "parameter-type")
                    pi += 1
                let ret = method.return_type
                if ret != null:
                    walk_type_ref(ref_of(ctx), unsafe: read(ret), "return-type")
                mi += 1
            type_params_leave(ref_of(ctx), tp_saved)
        ast.Decl.decl_attribute as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            var pi: ptr_uint = 0
            while pi < item.attr_params.len:
                let param = unsafe: read(item.attr_params.data + pi)
                walk_type_ref(ref_of(ctx), param.param_type, "attribute-parameter")
                pi += 1
        ast.Decl.decl_event as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let payload = item.payload_type
            if payload != null:
                walk_type_ref(ref_of(ctx), unsafe: read(payload), "event-payload")
        ast.Decl.decl_const as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            walk_type_ref(ref_of(ctx), unsafe: read(item.const_type), "const-type")
            walk_expr_opt(ref_of(ctx), item.value)
            let body = item.block_body
            if body != null:
                scope_enter(ref_of(ctx))
                walk_stmt(ref_of(ctx), unsafe: read(body))
                scope_leave(ref_of(ctx))
        ast.Decl.decl_var as item:
            var qualified = symbols.qualified_name_for(module_name, prefix, item.name)
            defer: qualified.release()
            container_for_symbol(ref_of(ctx), qualified.as_str())
            let var_type = item.var_type
            if var_type != null:
                walk_type_ref(ref_of(ctx), unsafe: read(var_type), "var-type")
            walk_expr_opt(ref_of(ctx), item.value)
        ast.Decl.decl_extending_block as ext:
            var target_written = symbols.type_ref_written_name(unsafe: read(ext.type_name))
            defer: target_written.release()
            var method_prefix = string.String.create()
            defer: method_prefix.release()
            method_prefix.append(target_written.as_str())
            method_prefix.push_byte(46)
            let tp_saved = type_params_enter(ref_of(ctx))
            var ext_args = unsafe: read(ext.type_name).arguments
            var ai: ptr_uint = 0
            while ai < ext_args.len:
                let arg = unsafe: read(ext_args.data + ai)
                if arg.name.parts.len > 0:
                    let arg_name = unsafe: read(arg.name.parts.data + (arg.name.parts.len - 1))
                    ctx.type_params.push(arg_name)
                ai += 1
            var mi: ptr_uint = 0
            while mi < ext.methods.len:
                let method = unsafe: read(ext.methods.data + mi)
                var mq = symbols.qualified_name_for(module_name, method_prefix.as_str(), method.name)
                defer: mq.release()
                let bind_this = method.method_kind != ast.MethodKind.mk_static
                walk_function_like(
                    ref_of(ctx), mq.as_str(), method.type_params, method.method_params,
                    method.return_type, method.body, bind_this,
                )
                mi += 1
            type_params_leave(ref_of(ctx), tp_saved)
        ast.Decl.decl_when:
            pass
        ast.Decl.decl_static_assert:
            pass
        ast.Decl.decl_import:
            pass
        ast.Decl.decl_link:
            pass
        ast.Decl.decl_include:
            pass
        ast.Decl.decl_compiler_flag:
            pass


function walk_impl_list(ctx: ref[WalkContext], impl_list: span[ast.QualifiedName]) -> void:
    var index: ptr_uint = 0
    while index < impl_list.len:
        let iface = unsafe: read(impl_list.data + index)
        walk_qname_type_ref(ref_of(ctx), iface, "implementation", iface.line, iface.column)
        index += 1


function populate_fact_edges_scoped(
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    include_external: bool,
) -> void:
    var shared = shared_resolution_create()
    defer: shared_resolution_release(ref_of(shared))
    var module_index: ptr_uint = 0
    while module_index < snapshot.modules.len():
        let mod_ptr = snapshot.modules.get(module_index) else:
            break
        let modinfo = unsafe: read(mod_ptr)
        if include_external or not modinfo.is_external:
            let mf_ptr = facts.modules.get(module_index) else:
                module_index += 1
                continue
            var view = inspect_source.create_view(modinfo.source)
            defer: inspect_source.release_view(ref_of(view))
            var ctx = WalkContext(
                facts = ref_of(facts),
                snapshot = ref_of(snapshot),
                module_index = module_index,
                module = mod_ptr,
                mf = mf_ptr,
                view = ref_of(view),
                scopes = vec.Vec[vec.Vec[ptr_uint]].create(),
                type_params = vec.Vec[str].create(),
                container = string.String.create(),
                shared = ref_of(shared),
            )
            defer: walk_context_release(ref_of(ctx))
            let file = modinfo.source_file
            var decl_index: ptr_uint = 0
            while decl_index < file.declarations.len:
                let decl = unsafe: read(file.declarations.data + decl_index)
                walk_decl(ref_of(ctx), decl, "")
                decl_index += 1
        module_index += 1
    resolve_shared_calls(ref_of(facts), ref_of(shared))
    symbols.sort_fact_edges(ref_of(facts))


## Populate reference, call, construction, member and type-use edges for every
## non-external module in the snapshot.
public function populate_fact_edges(facts: ref[symbols.FactSet], snapshot: ref[snapshot_mod.Snapshot]) -> void:
    populate_fact_edges_scoped(facts, snapshot, false)


## Include source-available external modules when a consumer resolves callbacks
## through standard-library implementations (allocation explanations).
public function populate_fact_edges_including_external(
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
) -> void:
    populate_fact_edges_scoped(facts, snapshot, true)
