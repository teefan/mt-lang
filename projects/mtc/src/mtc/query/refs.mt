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


struct WalkContext:
    facts: ref[symbols.FactSet]
    snapshot: ref[snapshot_mod.Snapshot]
    module_index: ptr_uint
    module: ptr[snapshot_mod.ModuleInfo]
    mf: ptr[symbols.ModuleFacts]
    view: ref[inspect_source.SourceView]
    scopes: vec.Vec[vec.Vec[str]]
    type_params: vec.Vec[str]
    container: string.String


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
    ctx.scopes.push(vec.Vec[str].create())


function scope_leave(ctx: ref[WalkContext]) -> void:
    match ctx.scopes.pop():
        Option.some as frame:
            var owned = frame.value
            owned.release()
        Option.none:
            pass


function scope_bind(ctx: ref[WalkContext], name: str) -> void:
    if name.len == 0 or name.equal("_"):
        return
    let top = ctx.scopes.last() else:
        scope_enter(ref_of(ctx))
        let created = ctx.scopes.last() else:
            return
        unsafe:
            read(created).push(name)
        return
    unsafe:
        read(top).push(name)


function scope_is_local(ctx: ref[WalkContext], name: str) -> bool:
    var index = ctx.scopes.len()
    while index > 0:
        index -= 1
        let frame_ptr = ctx.scopes.get(index) else:
            break
        let frame = unsafe: read(frame_ptr)
        var item_index: ptr_uint = 0
        while item_index < frame.len():
            let item = frame.get(item_index) else:
                break
            if unsafe: read(item).equal(name):
                return true
            item_index += 1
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
                        return
                    if member_sym.kind == "enum_member" or member_sym.kind == "flags_member":
                        emit_member_symbol_edge(
                            ref_of(ctx), member_idx.value, "enum-member",
                            line, column, member_name.len,
                        )
                        return
                    if member_sym.kind == "field":
                        emit_member_symbol_edge(
                            ref_of(ctx), member_idx.value, "field-access",
                            line, column, member_name.len,
                        )
                        emit_edge(
                            ref_of(ctx), "", "call", "unresolved", "callable-field",
                            line, column, member_name.len,
                        )
                        return
                    emit_member_symbol_edge(
                        ref_of(ctx), member_idx.value, "static-member",
                        line, column, member_name.len,
                    )
                    return
                Option.none:
                    pass
            if ctx.facts.find_qname(owner.as_str()).is_none():
                # Builtin/type-like receiver with no method symbol (e.g. a
                # language-level `with` or primitive helper).
                return
            emit_edge(
                ref_of(ctx), "", "call", "unresolved", reason_prefix + "unknown-static-call",
                line, column, member_name.len,
            )
            return
        Option.none:
            pass

    # 3. Instance method / callable field receiver.
    let recv_ty = recorded_expr_type(ref_of(ctx), receiver)
    match resolve_method_for_type(ref_of(ctx), recv_ty, member_name, 0):
        Option.some as method_idx:
            emit_construction_or_call(
                ref_of(ctx), method_idx.value, "method_call",
                reason_prefix + "method-call",
                line, column, member_name.len,
            )
        Option.none:
            let owner = owner_from_type(ref_of(ctx), recv_ty, 0)
            if owner.kind == "dynamic":
                emit_edge(
                    ref_of(ctx), "", "call", "unresolved", "dynamic-dispatch",
                    line, column, member_name.len,
                )
            else if owner.kind == "named" and owner.name.len > 0:
                var text = owner_type_text(ref_of(ctx), owner)
                defer: text.release()
                match resolve_field_symbol(ref_of(ctx), text.as_str(), member_name):
                    Option.some as field_idx:
                        emit_member_symbol_edge(
                            ref_of(ctx), field_idx.value, "callable-field",
                            line, column, member_name.len,
                        )
                        emit_edge(
                            ref_of(ctx), "", "call", "unresolved", "callable-field",
                            line, column, member_name.len,
                        )
                    Option.none:
                        if not type_is_builtin_receiver(recv_ty, 0):
                            emit_edge(
                                ref_of(ctx), "", "call", "unresolved", "unknown-receiver",
                                line, column, member_name.len,
                            )
            else if not type_is_builtin_receiver(recv_ty, 0):
                emit_edge(
                    ref_of(ctx), "", "call", "unresolved", "unknown-receiver",
                    line, column, member_name.len,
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


function walk_call(ctx: ref[WalkContext], callee: ptr[ast.Expr], args: span[ast.Argument]) -> void:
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
    var ai: ptr_uint = 0
    while ai < args.len:
        let arg = unsafe: read(args.data + ai)
        walk_expr(ref_of(ctx), arg.arg_value)
        ai += 1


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
            # fall through to receiver walking only when it is not a type.
            return
        Option.none:
            pass
    # Instance field/member access.
    let recv_ty = recorded_expr_type(ref_of(ctx), receiver)
    let owner = owner_from_type(ref_of(ctx), recv_ty, 0)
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
                walk_call(ref_of(ctx), call.callee, call.args)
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
                    scope_bind(ref_of(ctx), param.name)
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
            walk_expr_opt(ref_of(ctx), loc.value)
            scope_bind(ref_of(ctx), loc.name)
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
            walk_expr(ref_of(ctx), assign.value)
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
            walk_expr_opt(ref_of(ctx), r.value)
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
            scope_bind(ref_of(ctx), "this")
        pi = 0
        while pi < params.len:
            let param = unsafe: read(params.data + pi)
            scope_bind(ref_of(ctx), param.name)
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


## Populate reference, call, construction, member and type-use edges for every
## non-external module in the snapshot.
public function populate_fact_edges(facts: ref[symbols.FactSet], snapshot: ref[snapshot_mod.Snapshot]) -> void:
    var module_index: ptr_uint = 0
    while module_index < snapshot.modules.len():
        let mod_ptr = snapshot.modules.get(module_index) else:
            break
        let modinfo = unsafe: read(mod_ptr)
        if not modinfo.is_external:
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
                scopes = vec.Vec[vec.Vec[str]].create(),
                type_params = vec.Vec[str].create(),
                container = string.String.create(),
            )
            defer: walk_context_release(ref_of(ctx))
            let file = modinfo.source_file
            var decl_index: ptr_uint = 0
            while decl_index < file.declarations.len:
                let decl = unsafe: read(file.declarations.data + decl_index)
                walk_decl(ref_of(ctx), decl, "")
                decl_index += 1
        module_index += 1
    symbols.sort_fact_edges(ref_of(facts))
