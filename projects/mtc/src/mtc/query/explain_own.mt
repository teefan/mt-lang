## M6 ownership explanation: analyzer ownership facts and AST bindings.

import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.parser.ast as ast
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.explain_types as explain_types
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types

const EXPLAIN_SCHEMA: str = "mtc.explain.v1"
const MAX_GAPS: ptr_uint = 24
const MAX_OWN_ITEMS: ptr_uint = 128


struct OwnershipBinding:
    name: str
    kind: str
    role: str
    type_text: str
    mutable: bool
    line: ptr_uint
    column: ptr_uint


struct OwnershipSite:
    name: str
    role: str
    line: ptr_uint
    column: ptr_uint


struct OwnershipReturn:
    name: str
    role: str
    line: ptr_uint
    column: ptr_uint


struct ReturnFact:
    name: str
    line: ptr_uint
    column: ptr_uint


struct CallableAst:
    found: bool
    params: span[ast.Param]
    body: ptr[ast.Stmt]?
    return_type: ptr[ast.TypeRef]?
    method_kind: int


struct OwnershipAnalysis:
    snapshot: ref[snapshot_mod.Snapshot]
    facts: ref[symbols.FactSet]
    analysis: analyzer.Analysis
    path_rel: str
    source: str
    line_starts: vec.Vec[ptr_uint]
    bindings: vec.Vec[OwnershipBinding]
    moves: vec.Vec[OwnershipSite]
    transfers: vec.Vec[OwnershipSite]
    borrows: vec.Vec[OwnershipSite]
    returns: vec.Vec[ReturnFact]
    returned_views: vec.Vec[OwnershipReturn]
    returned_values: vec.Vec[OwnershipReturn]
    gaps: vec.Vec[explain_types.Gap]
    gaps_truncated: bool
    text_heap: vec.Vec[string.String]
    receiver_present: bool
    receiver_role: str
    receiver_type: str
    return_type_text: str
    return_role: str


function empty_callable_ast() -> CallableAst:
    return CallableAst(
        found = false, params = span[ast.Param](), body = null,
        return_type = null, method_kind = -1,
    )


function owner_short(owner_type: str) -> str:
    return explain_types.owner_short_name(owner_type)


function find_callable_ast(
    snapshot: ref[snapshot_mod.Snapshot], sym: symbols.Symbol,
) -> CallableAst:
    let mod_ptr = snapshot.find_module(sym.module_name.as_str())
    if mod_ptr == null:
        return empty_callable_ast()
    let modinfo = unsafe: read(ptr[snapshot_mod.ModuleInfo]<-mod_ptr)
    var index: ptr_uint = 0
    while index < modinfo.source_file.declarations.len:
        let decl_ptr = unsafe: modinfo.source_file.declarations.data + index
        let decl = unsafe: read(decl_ptr)
        index += 1
        match decl:
            ast.Decl.decl_function as fdecl:
                if fdecl.name != sym.name.as_str() or fdecl.line != sym.line:
                    continue
                return CallableAst(
                    found = true,
                    params = fdecl.method_params,
                    body = fdecl.body,
                    return_type = fdecl.return_type,
                    method_kind = 0,
                )
            ast.Decl.decl_extending_block as ext:
                let type_ref = unsafe: read(ext.type_name)
                if type_ref.name.parts.len == 0:
                    continue
                let last = unsafe: read(
                    type_ref.name.parts.data + type_ref.name.parts.len - 1
                )
                if last != owner_short(sym.owner_type.as_str()):
                    continue
                var mi: ptr_uint = 0
                while mi < ext.methods.len:
                    let method = unsafe: read(ext.methods.data + mi)
                    mi += 1
                    if method.name != sym.name.as_str() or method.line != sym.line:
                        continue
                    var kind_code: int = 0
                    if method.method_kind == ast.MethodKind.mk_editable:
                        kind_code = 1
                    else if method.method_kind == ast.MethodKind.mk_static:
                        kind_code = 2
                    return CallableAst(
                        found = true,
                        params = method.method_params,
                        body = method.body,
                        return_type = method.return_type,
                        method_kind = kind_code,
                    )
            _:
                pass
    return empty_callable_ast()


function store_owned_text(a: ref[OwnershipAnalysis], buf: string.String) -> str:
    a.text_heap.push(buf)
    let stored = a.text_heap.get(a.text_heap.len() - 1)
    if stored == null:
        return ""
    return unsafe: read(stored).as_str()


function render_type_ref_text(a: ref[OwnershipAnalysis], tref: ast.TypeRef) -> str:
    var buf = string.String.create()
    symbols.append_type_ref(ref_of(buf), tref)
    return store_owned_text(ref_of(a), buf)


function role_from_type_text(text: str) -> str:
    if text.starts_with("own[") or text == "own" or text.starts_with("own?"):
        return "owned"
    if text.starts_with("ref[") or text == "ref" or text.starts_with("ref?"):
        return "borrowed-reference"
    if (
        text.starts_with("span[")
        or text.starts_with("const_span[")
        or text == "span"
        or text == "const_span"
    ):
        return "borrowed-span"
    if text == "str" or text.starts_with("str?"):
        return "borrowed-text-view"
    if text == "cstr" or text.starts_with("cstr?"):
        return "borrowed-c-string"
    if text.starts_with("dyn["):
        return "borrowed-interface"
    if (
        text.starts_with("std.string.String")
        or text.starts_with("string.String")
        or text == "String"
    ):
        return "owned-text"
    return "value"


function push_own_gap(a: ref[OwnershipAnalysis], code: str, message: str) -> void:
    var i: ptr_uint = 0
    while i < a.gaps.len():
        let existing = a.gaps.get(i) else:
            break
        let item = unsafe: read(existing)
        if item.code == code and item.message.as_str() == message:
            return
        i += 1
    if a.gaps.len() >= MAX_GAPS:
        a.gaps_truncated = true
        return
    a.gaps.push(explain_types.Gap(code = code, message = string.String.from_str(message)))


function resolved_type_text(
    a: ref[OwnershipAnalysis], ep: ptr[ast.Expr],
) -> str:
    let key = unsafe: reinterpret[ptr_uint](ep)
    let found = a.analysis.resolved_expr_types.get(key)
    if found == null:
        return ""
    let ty = unsafe: read(ptr[types.Type]<-found)
    if types.is_nullable_type(ty):
        let inner = types.unwrap_nullable(ty)
        var buf = string.String.create()
        buf.append(types.type_to_string(inner))
        buf.push_byte(63)
        return store_owned_text(ref_of(a), buf)
    return types.type_to_string(ty)


function own_limit_gap(a: ref[OwnershipAnalysis]) -> void:
    push_own_gap(
        ref_of(a), "explain/ownership-limit",
        "ownership facts were truncated at the report limit",
    )


function add_binding(
    a: ref[OwnershipAnalysis],
    name: str,
    kind: str,
    type_text: str,
    mutable: bool,
    line: ptr_uint,
    column: ptr_uint,
) -> void:
    if a.bindings.len() >= MAX_OWN_ITEMS:
        own_limit_gap(ref_of(a))
        return
    a.bindings.push(OwnershipBinding(
        name = name, kind = kind, role = role_from_type_text(type_text),
        type_text = type_text, mutable = mutable, line = line, column = column,
    ))


function collect_param_bindings(
    a: ref[OwnershipAnalysis], params: span[ast.Param],
) -> void:
    var i: ptr_uint = 0
    while i < params.len:
        let param = unsafe: read(params.data + i)
        i += 1
        let type_text = render_type_ref_text(ref_of(a), param.param_type)
        add_binding(
            ref_of(a), param.name, "parameter", type_text, false,
            param.line, param.column,
        )


function collect_stmt_ownership(
    a: ref[OwnershipAnalysis], sp: ptr[ast.Stmt],
) -> void:
    let stmt = unsafe: read(sp)
    match stmt:
        ast.Stmt.stmt_block as block:
            var i: ptr_uint = 0
            while i < block.statements.len:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), block.statements.data + i,
                    )
                i += 1
        ast.Stmt.stmt_local as loc:
            if loc.destructure_bindings.is_some():
                push_own_gap(
                    ref_of(a), "explain/ownership-destructuring",
                    "destructured local bindings are not enumerated by explain",
                )
            else:
                var type_text = ""
                if loc.stmt_type != null:
                    type_text = render_type_ref_text(
                        ref_of(a), unsafe: read(ptr[ast.TypeRef]<-loc.stmt_type),
                    )
                else if loc.value != null:
                    let vptr = unsafe: ptr[ast.Expr]<-loc.value
                    type_text = resolved_type_text(ref_of(a), vptr)
                add_binding(
                    ref_of(a), loc.name, "local", type_text, not loc.is_let,
                    loc.line, loc.column,
                )
            if loc.else_body != null:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), ptr[ast.Stmt]<-loc.else_body,
                    )
        ast.Stmt.stmt_if as item:
            var bi: ptr_uint = 0
            while bi < item.branches.len:
                let branch = unsafe: read(item.branches.data + bi)
                bi += 1
                collect_stmt_ownership(ref_of(a), branch.body)
            if item.else_body != null:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), ptr[ast.Stmt]<-item.else_body,
                    )
        ast.Stmt.stmt_while as item:
            if item.body != null:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), ptr[ast.Stmt]<-item.body,
                    )
        ast.Stmt.stmt_for as item:
            var bi: ptr_uint = 0
            while bi < item.bindings.len:
                let binding = unsafe: read(item.bindings.data + bi)
                bi += 1
                add_binding(
                    ref_of(a), binding.name, "loop-binding", "", false,
                    binding.line, binding.column,
                )
            if item.body != null:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), ptr[ast.Stmt]<-item.body,
                    )
        ast.Stmt.stmt_match as item:
            var ai: ptr_uint = 0
            while ai < item.arms.len:
                let arm = unsafe: read(item.arms.data + ai)
                ai += 1
                if arm.body != null:
                    unsafe:
                        collect_stmt_ownership(
                            ref_of(a), ptr[ast.Stmt]<-arm.body,
                        )
        ast.Stmt.stmt_ret as item:
            if item.value != null:
                let vptr = unsafe: ptr[ast.Expr]<-item.value
                let value = unsafe: read(vptr)
                match value:
                    ast.Expr.expr_identifier as id:
                        if a.returns.len() < MAX_OWN_ITEMS:
                            a.returns.push(ReturnFact(
                                name = id.name, line = id.line, column = id.column,
                            ))
                        else:
                            own_limit_gap(ref_of(a))
                    _:
                        pass
        ast.Stmt.stmt_defer as item:
            if item.body != null:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), ptr[ast.Stmt]<-item.body,
                    )
        ast.Stmt.stmt_unsafe as item:
            if item.body != null:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), ptr[ast.Stmt]<-item.body,
                    )
        ast.Stmt.stmt_when as item:
            var bi: ptr_uint = 0
            while bi < item.branches.len:
                let branch = unsafe: read(item.branches.data + bi)
                bi += 1
                var si: ptr_uint = 0
                while si < branch.body.len:
                    unsafe:
                        collect_stmt_ownership(
                            ref_of(a), branch.body.data + si,
                        )
                    si += 1
            if item.else_body != null:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), ptr[ast.Stmt]<-item.else_body,
                    )
        ast.Stmt.stmt_parallel_block as item:
            var bi: ptr_uint = 0
            while bi < item.bodies.len:
                unsafe:
                    collect_stmt_ownership(
                        ref_of(a), item.bodies.data + bi,
                    )
                bi += 1
        ast.Stmt.stmt_error_block as item:
            collect_stmt_ownership(ref_of(a), item.body)
        _:
            pass


function role_for_binding_at(
    a: ref[OwnershipAnalysis], name: str, line: ptr_uint,
) -> str:
    var best_role = "value"
    var best_line: ptr_uint = 0
    var found = false
    var i: ptr_uint = 0
    while i < a.bindings.len():
        let slot_1788 = a.bindings.get(i) else:
            break
        let binding = unsafe: read(slot_1788)
        i += 1
        if binding.name != name:
            continue
        if binding.line <= line and (not found or binding.line >= best_line):
            found = true
            best_line = binding.line
            best_role = binding.role
    if found:
        return best_role
    i = 0
    while i < a.bindings.len():
        let slot_1800 = a.bindings.get(i) else:
            break
        let binding = unsafe: read(slot_1800)
        i += 1
        if binding.name == name:
            return binding.role
    return "value"


function collect_ownership_sites(a: ref[OwnershipAnalysis], sym: symbols.Symbol) -> void:
    var iter = a.analysis.own_move_exprs.entries()
    var move_sites = vec.Vec[OwnershipSite].create()
    while iter.next():
        let entry = iter.current()
        let node_key = unsafe: read(ptr[ptr_uint]<-entry.key)
        let ep = unsafe: reinterpret[ptr[ast.Expr]](node_key)
        let expr = unsafe: read(ep)
        match expr:
            ast.Expr.expr_identifier as id:
                if id.line < sym.line or id.line > sym.end_line:
                    continue
                if move_sites.len() >= MAX_OWN_ITEMS:
                    own_limit_gap(ref_of(a))
                    continue
                move_sites.push(OwnershipSite(
                    name = id.name, role = "", line = id.line, column = id.column,
                ))
            _:
                pass
    var mi: ptr_uint = 0
    while mi < move_sites.len():
        let slot_1825 = move_sites.get(mi) else:
            break
        let site = unsafe: read(slot_1825)
        mi += 1
        if a.moves.len() >= MAX_OWN_ITEMS:
            continue
        a.moves.push(OwnershipSite(
            name = site.name,
            role = role_for_binding_at(ref_of(a), site.name, site.line),
            line = site.line, column = site.column,
        ))
    move_sites.release()
    var ki: ptr_uint = 0
    while ki < a.bindings.len():
        let slot_1835 = a.bindings.get(ki) else:
            break
        let binding = unsafe: read(slot_1835)
        ki += 1
        var key = string.String.create()
        defer: key.release()
        key.append(sym.name.as_str())
        key.push_byte(58)
        key.append(binding.name)
        let found = a.analysis.own_transfer_names.get(key.as_str())
        if found == null:
            continue
        var duplicate = false
        var ti: ptr_uint = 0
        while ti < a.transfers.len():
            let slot_1848 = a.transfers.get(ti) else:
                break
            let old = unsafe: read(slot_1848)
            ti += 1
            if old.name == binding.name:
                duplicate = true
                break
        if duplicate:
            continue
        if a.transfers.len() >= MAX_OWN_ITEMS:
            own_limit_gap(ref_of(a))
            continue
        a.transfers.push(OwnershipSite(
            name = binding.name,
            role = binding.role,
            line = binding.line,
            column = binding.column,
        ))
    var bi: ptr_uint = 0
    while bi < a.analysis.borrow_argument_sites.len():
        let slot_1863 = a.analysis.borrow_argument_sites.get(bi) else:
            break
        let site = unsafe: read(slot_1863)
        bi += 1
        if site.line < sym.line or site.line > sym.end_line:
            continue
        if a.borrows.len() >= MAX_OWN_ITEMS:
            own_limit_gap(ref_of(a))
            continue
        a.borrows.push(OwnershipSite(
            name = site.name,
            role = role_for_binding_at(ref_of(a), site.name, site.line),
            line = site.line, column = site.column,
        ))


function classify_returns(a: ref[OwnershipAnalysis]) -> void:
    var i: ptr_uint = 0
    while i < a.returns.len():
        let slot_1876 = a.returns.get(i) else:
            break
        let ret = unsafe: read(slot_1876)
        i += 1
        let role = role_for_binding_at(ref_of(a), ret.name, ret.line)
        if role.starts_with("borrowed"):
            if a.returned_views.len() < MAX_OWN_ITEMS:
                a.returned_views.push(OwnershipReturn(
                    name = ret.name, role = role, line = ret.line, column = ret.column,
                ))
            else:
                own_limit_gap(ref_of(a))
        else:
            if a.returned_values.len() < MAX_OWN_ITEMS:
                a.returned_values.push(OwnershipReturn(
                    name = ret.name, role = role, line = ret.line, column = ret.column,
                ))
            else:
                own_limit_gap(ref_of(a))


function release_ownership_analysis(a: ref[OwnershipAnalysis]) -> void:
    a.line_starts.release()
    a.bindings.release()
    a.moves.release()
    a.transfers.release()
    a.borrows.release()
    a.returns.release()
    a.returned_views.release()
    a.returned_values.release()
    var i: ptr_uint = 0
    while i < a.gaps.len():
        let gp = a.gaps.get(i) else:
            break
        unsafe:
            explain_types.release_gap(read(gp))
        i += 1
    a.gaps.release()
    i = 0
    while i < a.text_heap.len():
        let sp = a.text_heap.get(i) else:
            break
        unsafe:
            read(sp).release()
        i += 1
    a.text_heap.release()


function ownership_offset_for(
    a: ref[OwnershipAnalysis], line: ptr_uint, column: ptr_uint,
) -> ptr_uint:
    if line == 0 or column == 0:
        return 0
    let index = line - 1
    if index >= a.line_starts.len():
        return a.source.len
    let start_slot = a.line_starts.get(index) else:
        return a.source.len
    let start = unsafe: read(start_slot)
    return start + (column - 1)


function write_own_range(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    line: ptr_uint,
    column: ptr_uint,
    byte_len: ptr_uint,
) -> void:
    let start_line = if line > 0: line else: 1
    let start_col = if column > 0: column else: 1
    let start_off = ownership_offset_for(ref_of(a), line, column)
    let end_off = start_off + byte_len
    output.append("{\"start\":{\"line\":")
    inspect_json.value_uint(output, start_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, start_col)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, start_off)
    output.append("},\"end\":{\"line\":")
    inspect_json.value_uint(output, start_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, start_col + byte_len)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, end_off)
    output.append("}}")


function write_location_prefix(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    line: ptr_uint,
    column: ptr_uint,
    byte_len: ptr_uint,
    first: ref[bool],
) -> void:
    inspect_json.key_string(
        output, first, "path", a.path_rel,
    )
    inspect_json.key(output, first, "range")
    write_own_range(output, a, line, column, byte_len)


function binding_state(a: ref[OwnershipAnalysis], name: str) -> str:
    var i: ptr_uint = 0
    while i < a.transfers.len():
        let slot_1967 = a.transfers.get(i) else:
            break
        let site = unsafe: read(slot_1967)
        i += 1
        if site.name == name:
            return "transferred-to-raw"
    i = 0
    while i < a.moves.len():
        let slot_1973 = a.moves.get(i) else:
            break
        let site = unsafe: read(slot_1973)
        i += 1
        if site.name == name:
            return "moved"
    return "in-scope"


function return_disposition(role: str) -> str:
    if role == "owned" or role == "owned-text":
        return "ownership-transferred-to-caller"
    if role.starts_with("borrowed"):
        return "borrowed-view-bounded-by-owner"
    return "returned-by-value"


function write_binding_object(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    binding: OwnershipBinding,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", binding.name)
    inspect_json.key_string(output, ref_of(first), "binding_kind", binding.kind)
    inspect_json.key_string(output, ref_of(first), "role", binding.role)
    inspect_json.key_string(output, ref_of(first), "type", binding.type_text)
    inspect_json.key_bool(output, ref_of(first), "mutable", binding.mutable)
    inspect_json.key_string(
        output, ref_of(first), "state", binding_state(ref_of(a), binding.name),
    )
    write_location_prefix(
        output, ref_of(a), binding.line, binding.column, binding.name.len,
        ref_of(first),
    )
    output.push_byte(125)


function write_site_object(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    site: OwnershipSite,
    detail: str,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", site.name)
    inspect_json.key_string(output, ref_of(first), "role", site.role)
    inspect_json.key_string(output, ref_of(first), "detail", detail)
    write_location_prefix(
        output, ref_of(a), site.line, site.column, site.name.len, ref_of(first),
    )
    output.push_byte(125)


function write_return_site_object(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    ret: OwnershipReturn,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", ret.name)
    inspect_json.key_string(output, ref_of(first), "role", ret.role)
    inspect_json.key_string(
        output, ref_of(first), "disposition", return_disposition(ret.role),
    )
    write_location_prefix(
        output, ref_of(a), ret.line, ret.column, ret.name.len, ref_of(first),
    )
    output.push_byte(125)


function render_ownership_failure(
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
        inspect_json.key_string(ref_of(output), ref_of(first), "topic", "ownership")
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


function render_ownership_human(
    symbol: symbols.Symbol,
    a: ref[OwnershipAnalysis],
    complete: bool,
) -> explain_types.ExplainRender:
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
    buf.append("\n\n  Ownership analysis\n")
    if a.receiver_present:
        buf.append("  receiver\n    this  ")
        buf.append(a.receiver_type)
        buf.append("  ")
        buf.append(a.receiver_role)
        buf.append("\n")
    buf.append("  parameters\n")
    var pi: ptr_uint = 0
    while pi < a.bindings.len():
        let slot_2095 = a.bindings.get(pi) else:
            break
        let binding = unsafe: read(slot_2095)
        pi += 1
        if binding.kind != "parameter":
            continue
        buf.append("    ")
        buf.append(binding.name)
        buf.append("  ")
        buf.append(binding.type_text)
        buf.append("  ")
        buf.append(binding.role)
        buf.append("  ")
        buf.append(binding.name)
        buf.append_format(f" @#{binding.line}:#{binding.column}")
        buf.append("\n")
    buf.append("  return type\n    ")
    if a.return_type_text.len > 0:
        buf.append(a.return_type_text)
        buf.append("  ")
    buf.append(a.return_role)
    buf.append("\n  bindings\n")
    var bi: ptr_uint = 0
    while bi < a.bindings.len():
        let slot_2117 = a.bindings.get(bi) else:
            break
        let binding = unsafe: read(slot_2117)
        bi += 1
        if binding.kind == "parameter":
            continue
        buf.append("    ")
        buf.append(binding.name)
        buf.append("  ")
        buf.append(binding.kind)
        buf.append("  ")
        buf.append(binding.type_text)
        buf.append("  ")
        buf.append(binding.role)
        buf.append("  ")
        buf.append(binding_state(ref_of(a), binding.name))
        if binding.mutable:
            buf.append("  mutable")
        buf.append("\n")
    buf.append("  moves\n")
    var mi: ptr_uint = 0
    while mi < a.moves.len():
        let slot_2137 = a.moves.get(mi) else:
            break
        let site = unsafe: read(slot_2137)
        mi += 1
        buf.append("    ")
        buf.append(site.name)
        buf.append("  ")
        buf.append(site.role)
        buf.append("  moved (compiler suppresses source cleanup)\n")
    buf.append("  transfers\n")
    var ti: ptr_uint = 0
    while ti < a.transfers.len():
        let slot_2147 = a.transfers.get(ti) else:
            break
        let site = unsafe: read(slot_2147)
        ti += 1
        buf.append("    ")
        buf.append(site.name)
        buf.append("  ")
        buf.append(site.role)
        buf.append("  transferred to raw pointer/manual owner\n")
    buf.append("  implicit borrows\n")
    var br: ptr_uint = 0
    while br < a.borrows.len():
        let slot_2157 = a.borrows.get(br) else:
            break
        let site = unsafe: read(slot_2157)
        br += 1
        buf.append("    ")
        buf.append(site.name)
        buf.append("  ")
        buf.append(site.role)
        buf.append("  mutable borrow at ")
        buf.append(a.path_rel)
        buf.push_byte(58)
        buf.append_format(f"#{site.line}:#{site.column}\n")
    buf.append("  returned views\n")
    var vi: ptr_uint = 0
    while vi < a.returned_views.len():
        let slot_2170 = a.returned_views.get(vi) else:
            break
        let ret = unsafe: read(slot_2170)
        vi += 1
        buf.append("    ")
        buf.append(ret.name)
        buf.append("  ")
        buf.append(ret.role)
        buf.append("  bounded by its owner\n")
    buf.append("  returned values\n")
    var rv: ptr_uint = 0
    while rv < a.returned_values.len():
        let slot_2180 = a.returned_values.get(rv) else:
            break
        let ret = unsafe: read(slot_2180)
        rv += 1
        buf.append("    ")
        buf.append(ret.name)
        buf.append("  ")
        buf.append(ret.role)
        buf.append("  ")
        buf.append(return_disposition(ret.role))
        buf.append("\n")
    buf.append("  escape check\n    ")
    buf.append("A checked reference cannot outlive its owner.\n")
    if complete:
        buf.append("    The snapshot has no ownership diagnostics.\n")
    else:
        buf.append("    Ownership facts are incomplete (see coverage gaps).\n")
    if a.gaps.len() > 0:
        buf.append("\n  Coverage gaps\n")
        var gi: ptr_uint = 0
        while gi < a.gaps.len():
            let gp = a.gaps.get(gi) else:
                break
            unsafe:
                buf.append("    ")
                buf.append(read(gp).message.as_str())
                buf.append("\n")
            gi += 1
        if a.gaps_truncated:
            buf.append("    additional coverage gaps omitted\n")
    return explain_types.ExplainRender(ok = true, complete = complete, text = buf)


public function render_ownership(
    query: str,
    symbol_index: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    json_mode: bool,
) -> explain_types.ExplainRender:
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return render_ownership_failure(
            json_mode, snapshot, query, "explain/target-not-found",
            "symbol not found",
        )
    let symbol = unsafe: read(sym_ptr)
    if symbol.kind != "function" and symbol.kind != "method":
        var message = string.String.create()
        defer: message.release()
        message.append("explain supports function and method symbols, not ")
        message.append(symbol.kind)
        return render_ownership_failure(
            json_mode, snapshot, query, "explain/unsupported-target", message.as_str(),
        )
    if symbol.is_external:
        return render_ownership_failure(
            json_mode, snapshot, query, "explain/unsupported-target",
            "explain analyzes symbols in the target package, not external modules",
        )
    if not symbol.has_body:
        return render_ownership_failure(
            json_mode, snapshot, query, "explain/unsupported-target",
            "explain requires a symbol with a body",
        )
    let mod_ptr = snapshot.find_module(symbol.module_name.as_str())
    if mod_ptr == null:
        return render_ownership_failure(
            json_mode, snapshot, query, "explain/target-not-found",
            "target module is missing from the snapshot",
        )
    let modinfo = unsafe: read(ptr[snapshot_mod.ModuleInfo]<-mod_ptr)
    var line_starts = vec.Vec[ptr_uint].create()
    line_starts.push(0)
    var li: ptr_uint = 0
    while li < modinfo.source.len:
        if modinfo.source.byte_at(li) == 10:
            line_starts.push(li + 1)
        li += 1
    var a = OwnershipAnalysis(
        snapshot = snapshot,
        facts = facts,
        analysis = unsafe: read(modinfo.analysis),
        path_rel = explain_types.module_relative_path_for_snapshot(
            snapshot, symbol.module_name.as_str(), modinfo.path_rel.as_str(),
        ),
        source = modinfo.source,
        line_starts = line_starts,
        bindings = vec.Vec[OwnershipBinding].create(),
        moves = vec.Vec[OwnershipSite].create(),
        transfers = vec.Vec[OwnershipSite].create(),
        borrows = vec.Vec[OwnershipSite].create(),
        returns = vec.Vec[ReturnFact].create(),
        returned_views = vec.Vec[OwnershipReturn].create(),
        returned_values = vec.Vec[OwnershipReturn].create(),
        gaps = vec.Vec[explain_types.Gap].create(),
        gaps_truncated = false,
        text_heap = vec.Vec[string.String].create(),
        receiver_present = false,
        receiver_role = "none",
        receiver_type = "",
        return_type_text = "",
        return_role = "value",
    )
    defer: release_ownership_analysis(ref_of(a))
    let callable = find_callable_ast(ref_of(snapshot), symbol)
    if not callable.found:
        return render_ownership_failure(
            json_mode, snapshot, query, "explain/ast-unavailable",
            "target declaration was not found in the module AST",
        )
    collect_param_bindings(ref_of(a), callable.params)
    if callable.method_kind == 1:
        a.receiver_present = true
        a.receiver_role = "mutable-borrow"
        a.receiver_type = symbol.owner_type.as_str()
    else if callable.method_kind == 0 and symbol.kind == "method":
        a.receiver_present = true
        a.receiver_role = "immutable-receiver"
        a.receiver_type = symbol.owner_type.as_str()
    if callable.return_type != null:
        let rtref = unsafe: read(ptr[ast.TypeRef]<-callable.return_type)
        a.return_type_text = render_type_ref_text(ref_of(a), rtref)
        a.return_role = role_from_type_text(a.return_type_text)
    if callable.body != null:
        collect_stmt_ownership(
            ref_of(a), unsafe: ptr[ast.Stmt]<-callable.body,
        )
    collect_ownership_sites(ref_of(a), symbol)
    classify_returns(ref_of(a))
    let complete = a.gaps.len() == 0 and not a.gaps_truncated
    if not json_mode:
        return render_ownership_human(symbol, ref_of(a), complete)
    return write_ownership_json(
        query, symbol, ref_of(snapshot), ref_of(a), complete,
    )


function write_ownership_binding_list(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    only_parameters: bool,
) -> ptr_uint:
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var i: ptr_uint = 0
    while i < a.bindings.len():
        let slot = a.bindings.get(i)
        if slot == null:
            break
        let binding = unsafe: read(slot)
        i += 1
        let is_param = binding.kind == "parameter"
        if only_parameters != is_param:
            continue
        if emitted > 0:
            output.push_byte(44)
        write_binding_object(output, ref_of(a), binding)
        emitted += 1
    output.push_byte(93)
    return emitted


function write_ownership_site_list(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    kind: str,
) -> ptr_uint:
    var items = a.borrows
    if kind == "moves":
        items = a.moves
    else if kind == "transfers":
        items = a.transfers
    var detail = "implicit mutable borrow to a ref or mutable span parameter"
    if kind == "moves":
        detail = "owned value moved out of this binding read"
    else if kind == "transfers":
        detail = "ownership transferred to a raw pointer or manual owner"
    output.push_byte(91)
    var i: ptr_uint = 0
    while i < items.len():
        let slot = items.get(i)
        if slot == null:
            break
        let site = unsafe: read(slot)
        i += 1
        if i > 1:
            output.push_byte(44)
        write_site_object(output, ref_of(a), site, detail)
    output.push_byte(93)
    return items.len()


function write_ownership_return_list(
    output: ref[string.String],
    a: ref[OwnershipAnalysis],
    views: bool,
) -> ptr_uint:
    var items = if views: a.returned_views else: a.returned_values
    output.push_byte(91)
    var i: ptr_uint = 0
    while i < items.len():
        let slot = items.get(i)
        if slot == null:
            break
        let ret = unsafe: read(slot)
        i += 1
        if i > 1:
            output.push_byte(44)
        write_return_site_object(output, ref_of(a), ret)
    output.push_byte(93)
    return items.len()


function write_ownership_json(
    query: str,
    symbol: symbols.Symbol,
    snapshot: ref[snapshot_mod.Snapshot],
    a: ref[OwnershipAnalysis],
    complete: bool,
) -> explain_types.ExplainRender:
    var output = string.String.create()
    explain_types.begin_explain_json(
        ref_of(output), "ownership", query, symbol, snapshot, complete,
    )
    var first = true
    inspect_json.key(ref_of(output), ref_of(first), "receiver")
    output.push_byte(123)
    var recv_first = true
    inspect_json.key_bool(
        ref_of(output), ref_of(recv_first), "present", a.receiver_present,
    )
    inspect_json.key_string(
        ref_of(output), ref_of(recv_first), "role", a.receiver_role,
    )
    inspect_json.key_string(
        ref_of(output), ref_of(recv_first), "type", a.receiver_type,
    )
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "parameters")
    let params_emitted = write_ownership_binding_list(
        ref_of(output), ref_of(a), true,
    )
    inspect_json.key(ref_of(output), ref_of(first), "return_type")
    output.push_byte(123)
    var ret_type_first = true
    inspect_json.key_string(
        ref_of(output), ref_of(ret_type_first), "type", a.return_type_text,
    )
    inspect_json.key_string(
        ref_of(output), ref_of(ret_type_first), "role", a.return_role,
    )
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "bindings")
    let bindings_emitted = write_ownership_binding_list(
        ref_of(output), ref_of(a), false,
    )
    inspect_json.key(ref_of(output), ref_of(first), "moves")
    let moves_emitted = write_ownership_site_list(ref_of(output), ref_of(a), "moves")
    inspect_json.key(ref_of(output), ref_of(first), "transfers")
    let transfers_emitted = write_ownership_site_list(ref_of(output), ref_of(a), "transfers")
    inspect_json.key(ref_of(output), ref_of(first), "implicit_borrows")
    let borrows_emitted = write_ownership_site_list(ref_of(output), ref_of(a), "borrows")
    inspect_json.key(ref_of(output), ref_of(first), "escapes")
    output.push_byte(123)
    var esc_first = true
    inspect_json.key_bool(
        ref_of(output), ref_of(esc_first), "can_reference_outlive_owner", false,
    )
    inspect_json.key_string(
        ref_of(output), ref_of(esc_first), "basis",
        "checked ownership rules; the snapshot has no ownership diagnostics",
    )
    inspect_json.key(ref_of(output), ref_of(esc_first), "returned_views")
    let views_emitted = write_ownership_return_list(
        ref_of(output), ref_of(a), true,
    )
    inspect_json.key(ref_of(output), ref_of(esc_first), "returned_values")
    let values_emitted = write_ownership_return_list(
        ref_of(output), ref_of(a), false,
    )
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "summary")
    output.push_byte(123)
    var sum_first = true
    inspect_json.key(ref_of(output), ref_of(sum_first), "parameters")
    inspect_json.value_uint(ref_of(output), params_emitted)
    inspect_json.key(ref_of(output), ref_of(sum_first), "bindings")
    inspect_json.value_uint(ref_of(output), bindings_emitted)
    inspect_json.key(ref_of(output), ref_of(sum_first), "moves")
    inspect_json.value_uint(ref_of(output), moves_emitted)
    inspect_json.key(ref_of(output), ref_of(sum_first), "transfers")
    inspect_json.value_uint(ref_of(output), transfers_emitted)
    inspect_json.key(ref_of(output), ref_of(sum_first), "implicit_borrows")
    inspect_json.value_uint(ref_of(output), borrows_emitted)
    inspect_json.key(ref_of(output), ref_of(sum_first), "returned_views")
    inspect_json.value_uint(ref_of(output), views_emitted)
    inspect_json.key(ref_of(output), ref_of(sum_first), "returned_values")
    inspect_json.value_uint(ref_of(output), values_emitted)
    output.push_byte(125)
    explain_types.close_explain_json(ref_of(output), a.gaps)
    return explain_types.ExplainRender(ok = true, complete = complete, text = output)
