## temp-string-escape — lint rule for dynamic `f"..."` and `str + str`
## temporaries whose views escape a statement or loop scope.
##
## The compiler keeps a root `f"..."` value heap-owned (and releases it only
## when escape analysis proves it cannot leave the scope), routes direct
## temporaries and `+` concatenations through the per-thread scratch allocator,
## and stores neither an owner nor a long-lived copy in a plain `str`. Storing
## one into a field, global, container, return value, proc capture, or a loop
## can therefore leak heap memory, dangle after `scratch.reset`, or grow the
## scratch high-water mark. This pass follows lexical bindings and reports the
## first escaping use of each temporary-string local, plus direct temporary
## expressions in escaping positions and loop bodies.

import std.str
import std.string as string
import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types

public struct Diag:
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint
    message: str
    severity: str

const TEMP_NONE: int = 0
const TEMP_FSTRING: int = 1
const TEMP_CONCAT: int = 2


struct Binding:
    name: str
    line: ptr_uint
    column: ptr_uint
    kind: int
    proc_depth: ptr_uint
    warned: bool


struct Checker:
    analysis: ptr[analyzer.Analysis]?
    diags: vec.Vec[Diag]
    bindings: vec.Vec[Binding]
    current_line: ptr_uint
    current_column: ptr_uint
    loop_depth: ptr_uint
    proc_depth: ptr_uint
    capture_only: bool


## Check a function or proc body. `params` seed non-temporary bindings so
## shadowing and global assignment targets resolve correctly.
public function check_function(
    params: span[ast.Param],
    body: ptr[ast.Stmt]?,
    analysis: ptr[analyzer.Analysis]?,
) -> vec.Vec[Diag]:
    var c = Checker(
        analysis = analysis,
        diags = vec.Vec[Diag].create(),
        bindings = vec.Vec[Binding].create(),
        current_line = 0,
        current_column = 0,
        loop_depth = 0,
        proc_depth = 0,
        capture_only = false,
    )
    var pi: ptr_uint = 0
    while pi < params.len:
        let p = unsafe: read(params.data + pi)
        push_binding(ref_of(c), p.name, p.line, p.column, TEMP_NONE)
        pi += 1
    walk_body(ref_of(c), body)
    c.bindings.release()
    return c.diags


## Check a module-level `const`/`var` initializer. A dynamic temporary stored
## in module storage is escaped by construction.
public function check_global_initializer(
    value: ptr[ast.Expr]?,
    line: ptr_uint,
    column: ptr_uint,
    analysis: ptr[analyzer.Analysis]?,
) -> vec.Vec[Diag]:
    var c = Checker(
        analysis = analysis,
        diags = vec.Vec[Diag].create(),
        bindings = vec.Vec[Binding].create(),
        current_line = line,
        current_column = column,
        loop_depth = 0,
        proc_depth = 0,
        capture_only = false,
    )
    let vp = value else:
        c.bindings.release()
        return c.diags
    check_expr(ref_of(c), vp, "into a global", true)
    c.bindings.release()
    return c.diags


function push_diag(
    c: ref[Checker],
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
    message: str,
    severity: str,
) -> void:
    c.diags.push(Diag(
        line = line,
        column = column,
        length = length,
        message = message,
        severity = severity,
    ))


function kind_name(kind: int) -> str:
    if kind == TEMP_FSTRING:
        return "f-string"
    return "concatenation"


function build_binding_message(name: str, kind: int, reason: str) -> str:
    var buf = string.String.create()
    buf.append("temporary ")
    buf.append(kind_name(kind))
    buf.append(" '")
    buf.append(name)
    buf.append("' may escape ")
    buf.append(reason)
    buf.append("; use `std.fmt.format` / `std.string.String` (or `str_buffer[N]`) for stored text")
    return buf.as_str()


function build_direct_message(kind: int, reason: str) -> str:
    var buf = string.String.create()
    buf.append("temporary ")
    buf.append(kind_name(kind))
    buf.append(" escapes ")
    buf.append(reason)
    buf.append("; copy into `std.string.String` or `str_buffer[N]` for persistent text")
    return buf.as_str()


function build_loop_message(kind: int) -> str:
    var buf = string.String.create()
    buf.append("temporary ")
    buf.append(kind_name(kind))
    buf.append(" allocated in a loop; reset scratch each frame/iteration or use `str_buffer[N]` / `std.fmt`")
    return buf.as_str()


function mark_binding_warned(c: ref[Checker], idx: ptr_uint, reason: str) -> void:
    let bp = c.bindings.get(idx) else:
        return
    let b = unsafe: read(bp)
    if b.kind == TEMP_NONE or b.warned:
        return
    unsafe:
        read(bp).warned = true
    let message = build_binding_message(b.name, b.kind, reason)
    push_diag(c, b.line, b.column, b.name.len, message, "warning")


function resolve_binding(c: ref[Checker], name: str) -> Option[ptr_uint]:
    var idx = c.bindings.len()
    while idx > 0:
        idx -= 1
        let bp = c.bindings.get(idx) else:
            break
        if unsafe: read(bp).name.equal(name):
            return Option[ptr_uint].some(value = idx)
    return Option[ptr_uint].none


function handle_binding_ref(c: ref[Checker], name: str, reason: str) -> void:
    let idx = resolve_binding(c, name) else:
        return
    let bp = c.bindings.get(idx) else:
        return
    let b = unsafe: read(bp)
    if b.kind == TEMP_NONE:
        return
    if b.proc_depth < c.proc_depth:
        mark_binding_warned(c, idx, "through a proc or parallel capture")
        return
    if not c.capture_only and reason.len > 0:
        mark_binding_warned(c, idx, reason)


function note_direct_temp(c: ref[Checker], kind: int, value_escapes: bool, reason: str) -> void:
    if c.capture_only:
        return
    if value_escapes:
        push_diag(
            c,
            c.current_line,
            c.current_column,
            0,
            build_direct_message(kind, reason),
            "warning",
        )
        return
    if c.loop_depth > 0:
        push_diag(
            c,
            c.current_line,
            c.current_column,
            0,
            build_loop_message(kind),
            "hint",
        )


function syntactic_str_expr(ep: ptr[ast.Expr]) -> bool:
    let inner = unwrap_temp_expr(ep)
    unsafe:
        match read(inner):
            ast.Expr.expr_string_literal as lit:
                return not lit.is_cstring
            ast.Expr.expr_format_string:
                return true
            ast.Expr.expr_binary_op as b:
                return (
                    b.operator.equal("+")
                    and syntactic_str_expr(b.left)
                    and syntactic_str_expr(b.right)
                )
            _:
                return false


function expr_type_is_str(c: ref[Checker], ep: ptr[ast.Expr]) -> bool:
    let ap = c.analysis else:
        return syntactic_str_expr(ep)
    let analysis = unsafe: read(ap)
    let tp = unsafe: analysis.resolved_expr_types.get(reinterpret[ptr_uint](ep)) else:
        return syntactic_str_expr(ep)
    match unsafe: read(tp):
        types.Type.ty_str:
            return true
        types.Type.ty_primitive as p:
            return p.name.equal("str")
        types.Type.ty_error:
            return syntactic_str_expr(ep)
        _:
            return false


function unwrap_temp_expr(ep: ptr[ast.Expr]) -> ptr[ast.Expr]:
    unsafe:
        match read(ep):
            ast.Expr.expr_unsafe as u:
                return unwrap_temp_expr(u.expression)
            ast.Expr.expr_named as n:
                return unwrap_temp_expr(n.value)
            ast.Expr.expr_prefix_cast as pc:
                return unwrap_temp_expr(pc.expression)
            _:
                return ep


function temp_kind_of_expr(c: ref[Checker], ep: ptr[ast.Expr]) -> int:
    let inner = unwrap_temp_expr(ep)
    unsafe:
        match read(inner):
            ast.Expr.expr_format_string as fs:
                var i: ptr_uint = 0
                while i < fs.parts.len:
                    match read(fs.parts.data + i):
                        ast.FormatStringPart.fmt_expr:
                            return TEMP_FSTRING
                        _:
                            pass
                    i += 1
                return TEMP_NONE
            ast.Expr.expr_binary_op as b:
                if (
                    b.operator.equal("+")
                    and expr_type_is_str(c, b.left)
                    and expr_type_is_str(c, b.right)
                ):
                    return TEMP_CONCAT
                return TEMP_NONE
            _:
                return TEMP_NONE
    return TEMP_NONE


function temp_kind_of_value(c: ref[Checker], ep: ptr[ast.Expr]) -> int:
    let direct = temp_kind_of_expr(c, ep)
    if direct != TEMP_NONE:
        return direct
    let inner = unwrap_temp_expr(ep)
    unsafe:
        match read(inner):
            ast.Expr.expr_identifier as id:
                let idx = resolve_binding(c, id.name) else:
                    return TEMP_NONE
                let bp = c.bindings.get(idx) else:
                    return TEMP_NONE
                return read(bp).kind
            ast.Expr.expr_index_access as ix:
                return temp_kind_of_value(c, ix.receiver)
            ast.Expr.expr_call as call:
                match read(call.callee):
                    ast.Expr.expr_member_access as ma:
                        if (
                            ma.member_name.equal("slice")
                            or ma.member_name.equal("trim")
                            or ma.member_name.equal("trim_ascii_whitespace")
                        ):
                            return temp_kind_of_value(c, ma.receiver)
                    _:
                        pass
                return TEMP_NONE
            ast.Expr.expr_if as iff:
                let tk = temp_kind_of_value(c, iff.then_expr)
                if tk != TEMP_NONE:
                    return tk
                return temp_kind_of_value(c, iff.else_expr)
            _:
                return TEMP_NONE
    return TEMP_NONE


function is_direct_format_sink_call(call: ast.Expr) -> bool:
    unsafe:
        match call:
            ast.Expr.expr_call as cl:
                match read(cl.callee):
                    ast.Expr.expr_member_access as ma:
                        if (
                            ma.member_name.equal("append_format")
                            or ma.member_name.equal("assign_format")
                            or ma.member_name.equal("format")
                        ):
                            return true
                    _:
                        pass
            _:
                pass
    return false


function body_has_scratch_reset(sp: ptr[ast.Stmt]?) -> bool:
    let bp = sp else:
        return false
    unsafe:
        match read(bp):
            ast.Stmt.stmt_block as blk:
                var i: ptr_uint = 0
                while i < blk.statements.len:
                    if body_has_scratch_reset(blk.statements.data + i):
                        return true
                    i += 1
            ast.Stmt.stmt_defer as d:
                if d.body != null and body_has_scratch_reset(ptr[ast.Stmt]<-d.body):
                    return true
                if d.expression != null:
                    match read(ptr[ast.Expr]<-d.expression):
                        ast.Expr.expr_call as cl:
                            match read(cl.callee):
                                ast.Expr.expr_member_access as ma:
                                    if ma.member_name.equal("reset") or ma.member_name.equal("release"):
                                        return true
                                _:
                                    pass
                        _:
                            pass
            ast.Stmt.stmt_expression as ex:
                match read(ex.expression):
                    ast.Expr.expr_call as cl:
                        match read(cl.callee):
                            ast.Expr.expr_member_access as ma:
                                if ma.member_name.equal("reset"):
                                    return true
                            _:
                                pass
                    _:
                        pass
            _:
                pass
    return false


function is_safe_callee(ep: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return (
                    id.name.equal("assert")
                    or id.name.equal("expect")
                    or id.name.equal("expect_eq")
                    or id.name.equal("expect_ne")
                    or id.name.equal("size")
                    or id.name.equal("fatal")
                )
            _:
                return false


function storing_method_name(callee: ptr[ast.Expr]) -> Option[str]:
    unsafe:
        match read(callee):
            ast.Expr.expr_member_access as m:
                if (
                    m.member_name.equal("push")
                    or m.member_name.equal("insert")
                    or m.member_name.equal("set")
                    or m.member_name.equal("put")
                    or m.member_name.equal("add")
                    or m.member_name.equal("enqueue")
                    or m.member_name.equal("push_back")
                    or m.member_name.equal("push_front")
                ):
                    return Option[str].some(value = m.member_name)
                return Option[str].none
            _:
                return Option[str].none


function push_binding(c: ref[Checker], name: str, line: ptr_uint, column: ptr_uint, kind: int) -> void:
    c.bindings.push(Binding(
        name = name,
        line = line,
        column = column,
        kind = kind,
        proc_depth = c.proc_depth,
        warned = false,
    ))


function pop_to(c: ref[Checker], target: ptr_uint) -> void:
    while c.bindings.len() > target:
        let _ = c.bindings.pop()


function check_expr(
    c: ref[Checker],
    ep: ptr[ast.Expr],
    binding_reason: str,
    value_escapes: bool,
) -> void:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                handle_binding_ref(c, id.name, binding_reason)
            ast.Expr.expr_format_string as fs:
                var dynamic = false
                var i: ptr_uint = 0
                while i < fs.parts.len:
                    match read(fs.parts.data + i):
                        ast.FormatStringPart.fmt_expr as fe:
                            dynamic = true
                            check_expr(c, fe.expression, "", false)
                        _:
                            pass
                    i += 1
                if dynamic:
                    let kind = TEMP_FSTRING
                    let reason = if binding_reason.len > 0: binding_reason else: "it is captured by an outer expression"
                    note_direct_temp(c, kind, value_escapes, reason)
            ast.Expr.expr_binary_op as b:
                let concat = b.operator.equal("+") and expr_type_is_str(c, b.left) and expr_type_is_str(c, b.right)
                if concat:
                    let reason = if binding_reason.len > 0: binding_reason else: "it is captured by an outer expression"
                    note_direct_temp(c, TEMP_CONCAT, value_escapes, reason)
                check_expr(c, b.left, binding_reason, false)
                check_expr(c, b.right, binding_reason, false)
            ast.Expr.expr_unary_op as u:
                check_expr(c, u.operand, binding_reason, false)
            ast.Expr.expr_member_access as m:
                if m.member_name.equal("len"):
                    check_expr(c, m.receiver, "", false)
                else:
                    if value_escapes:
                        let kind = temp_kind_of_expr(c, m.receiver)
                        if kind != TEMP_NONE:
                            note_direct_temp(c, kind, true, "through a member access")
                    check_expr(c, m.receiver, binding_reason, value_escapes)
            ast.Expr.expr_call as call:
                if is_direct_format_sink_call(read(ep)):
                    # Direct format sinks write into the target String/str_buffer
                    # without allocating a scratch temporary.
                    var si: ptr_uint = 0
                    while si < call.args.len:
                        let sarg = read(call.args.data + si)
                        match read(sarg.arg_value):
                            ast.Expr.expr_format_string as fs:
                                var fi: ptr_uint = 0
                                while fi < fs.parts.len:
                                    match read(fs.parts.data + fi):
                                        ast.FormatStringPart.fmt_expr as fe:
                                            check_expr(c, fe.expression, "", false)
                                        _:
                                            pass
                                    fi += 1
                            _:
                                check_expr(c, sarg.arg_value, "", false)
                        si += 1
                    return
                let safe = is_safe_callee(call.callee)
                let stores_arg = storing_method_name(call.callee).is_some()
                check_expr(c, call.callee, if value_escapes: binding_reason else: "", value_escapes)
                var i: ptr_uint = 0
                while i < call.args.len:
                    let arg = read(call.args.data + i)
                    if arg.arg_name.is_some():
                        let kind = temp_kind_of_expr(c, arg.arg_value)
                        if kind != TEMP_NONE:
                            note_direct_temp(c, kind, true, "into a named field or argument")
                        check_expr(c, arg.arg_value, "through a call argument", false)
                    else if stores_arg:
                        let kind = temp_kind_of_expr(c, arg.arg_value)
                        if kind != TEMP_NONE:
                            note_direct_temp(c, kind, true, "into a container")
                        check_expr(c, arg.arg_value, "through a call argument", false)
                    else if safe:
                        check_expr(c, arg.arg_value, "", false)
                    else:
                        check_expr(c, arg.arg_value, "through a call argument", false)
                    i += 1
            ast.Expr.expr_index_access as ix:
                check_expr(c, ix.receiver, binding_reason, false)
                check_expr(c, ix.index, "", false)
            ast.Expr.expr_specialization as sp:
                check_expr(c, sp.callee, "", false)
            ast.Expr.expr_if as iff:
                check_expr(c, iff.condition, "", false)
                check_expr(c, iff.then_expr, binding_reason, value_escapes)
                check_expr(c, iff.else_expr, binding_reason, value_escapes)
            ast.Expr.expr_match as mm:
                check_expr(c, mm.scrutinee, "", false)
                var ai: ptr_uint = 0
                while ai < mm.arms.len:
                    let arm = read(mm.arms.data + ai)
                    let scope = c.bindings.len()
                    match arm.binding_name:
                        Option.some as bn:
                            push_binding(c, bn.value, arm.binding_line, arm.binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    check_expr(c, arm.value, binding_reason, value_escapes)
                    pop_to(c, scope)
                    ai += 1
            ast.Expr.expr_proc as pr:
                let scope = c.bindings.len()
                let saved_capture = c.capture_only
                c.capture_only = true
                c.proc_depth += 1
                var pi: ptr_uint = 0
                while pi < pr.method_params.len:
                    let p = read(pr.method_params.data + pi)
                    push_binding(c, p.name, p.line, p.column, TEMP_NONE)
                    pi += 1
                walk_body(c, pr.body)
                c.proc_depth -= 1
                c.capture_only = saved_capture
                pop_to(c, scope)
            ast.Expr.expr_await as aw:
                check_expr(c, aw.expression, binding_reason, value_escapes)
            ast.Expr.expr_detach as dt:
                let saved_capture = c.capture_only
                c.capture_only = true
                c.proc_depth += 1
                check_expr(c, dt.expression, "through a detached task", false)
                c.proc_depth -= 1
                c.capture_only = saved_capture
            ast.Expr.expr_expression_list as el:
                var ei: ptr_uint = 0
                while ei < el.elements.len:
                    check_expr(c, el.elements.data + ei, binding_reason, value_escapes)
                    ei += 1
            ast.Expr.expr_named as nm:
                check_expr(c, nm.value, binding_reason, value_escapes)
            ast.Expr.expr_range as rg:
                check_expr(c, rg.start_expr, "", false)
                check_expr(c, rg.end_expr, "", false)
            ast.Expr.expr_prefix_cast as pc:
                check_expr(c, pc.expression, binding_reason, value_escapes)
            ast.Expr.expr_unsafe as us:
                check_expr(c, us.expression, binding_reason, value_escapes)
            _:
                pass


function walk_scoped_body(c: ref[Checker], body: ptr[ast.Stmt]?) -> void:
    let scope = c.bindings.len()
    walk_body(c, body)
    pop_to(c, scope)


function stmt_terminates(sp: ptr[ast.Stmt]) -> bool:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_ret:
                return true
            ast.Stmt.stmt_break:
                return true
            ast.Stmt.stmt_continue:
                return true
            _:
                return false


function walk_body(c: ref[Checker], body: ptr[ast.Stmt]?) -> void:
    let bp = body else:
        return
    unsafe:
        match read(bp):
            ast.Stmt.stmt_block as blk:
                walk_stmt_list(c, blk.statements)
            _:
                walk_stmt(c, bp)


function walk_stmt_list(c: ref[Checker], stmts: span[ast.Stmt]) -> void:
    var i: ptr_uint = 0
    while i < stmts.len:
        unsafe:
            walk_stmt(c, stmts.data + i)
            if stmt_terminates(stmts.data + i):
                return
        i += 1


function walk_local_stmt(c: ref[Checker], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_local as loc:
                c.current_line = loc.line
                c.current_column = loc.column
                if loc.value != null:
                    let init = ptr[ast.Expr]<-loc.value
                    check_expr(c, init, "", false)
                match loc.destructure_bindings:
                    Option.some as binds:
                        var bi: ptr_uint = 0
                        while bi < binds.value.len:
                            let name = read(binds.value.data + bi)
                            push_binding(c, name, loc.line, loc.column, TEMP_NONE)
                            bi += 1
                    Option.none:
                        var init_val: ptr[ast.Expr]?= null
                        if loc.value != null:
                            init_val = ptr[ast.Expr]<-loc.value
                        var kind = TEMP_NONE
                        if init_val != null:
                            kind = temp_kind_of_value(c, init_val)
                        push_binding(c, loc.name, loc.line, loc.column, kind)
                if loc.else_body != null or loc.else_binding.is_some():
                    let scope = c.bindings.len()
                    match loc.else_binding:
                        Option.some as bn:
                            push_binding(c, bn.value, loc.else_binding_line, loc.else_binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    walk_body(c, loc.else_body)
                    pop_to(c, scope)
            _:
                pass


function walk_assignment_stmt(c: ref[Checker], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_assignment as asg:
                c.current_line = asg.line
                c.current_column = asg.column
                let target_is_local = assignment_local_target(c, asg.target)
                let target_is_field = assignment_container_target(asg.target)
                check_expr(c, asg.target, "", false)
                if target_is_local:
                    let rhs_kind = temp_kind_of_value(c, asg.value)
                    match read(asg.target):
                        ast.Expr.expr_identifier as id:
                            match resolve_binding(c, id.name):
                                Option.some as idx:
                                    let bp = c.bindings.get(idx.value)
                                    if bp != null:
                                        read(bp).kind = rhs_kind
                                Option.none:
                                    pass
                        _:
                            pass
                    check_expr(c, asg.value, "", false)
                else if target_is_field:
                    check_expr(c, asg.value, "into a field or container", true)
                else:
                    check_expr(c, asg.value, "into a global", true)
            _:
                pass


function walk_stmt(c: ref[Checker], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as blk:
                let scope = c.bindings.len()
                walk_stmt_list(c, blk.statements)
                pop_to(c, scope)
            ast.Stmt.stmt_local:
                walk_local_stmt(c, sp)
            ast.Stmt.stmt_assignment:
                walk_assignment_stmt(c, sp)
            ast.Stmt.stmt_ret as r:
                c.current_line = r.line
                c.current_column = r.column
                if r.value != null:
                    check_expr(c, ptr[ast.Expr]<-r.value, "through a return", true)
            ast.Stmt.stmt_if as iff:
                var bi: ptr_uint = 0
                while bi < iff.branches.len:
                    let br = read(iff.branches.data + bi)
                    c.current_line = br.line
                    c.current_column = br.column
                    check_expr(c, br.condition, "", false)
                    walk_scoped_body(c, br.body)
                    bi += 1
                if iff.else_body != null:
                    c.current_line = iff.else_line
                    c.current_column = iff.else_column
                    walk_scoped_body(c, ptr[ast.Stmt]<-iff.else_body)
            ast.Stmt.stmt_while as wh:
                c.current_line = wh.line
                c.current_column = wh.column
                let resets_scratch = body_has_scratch_reset(wh.body)
                if not resets_scratch:
                    c.loop_depth += 1
                check_expr(c, wh.condition, "", false)
                walk_scoped_body(c, wh.body)
                if not resets_scratch:
                    c.loop_depth -= 1
            ast.Stmt.stmt_for as fr:
                c.current_line = fr.line
                c.current_column = fr.column
                var ii: ptr_uint = 0
                while ii < fr.iterables.len:
                    check_expr(c, fr.iterables.data + ii, "", false)
                    ii += 1
                let scope = c.bindings.len()
                var bi: ptr_uint = 0
                while bi < fr.bindings.len:
                    let b = read(fr.bindings.data + bi)
                    push_binding(c, b.name, b.line, b.column, TEMP_NONE)
                    bi += 1
                let resets_scratch_for = body_has_scratch_reset(fr.body)
                if not resets_scratch_for:
                    c.loop_depth += 1
                walk_body(c, fr.body)
                if not resets_scratch_for:
                    c.loop_depth -= 1
                pop_to(c, scope)
            ast.Stmt.stmt_match as mt:
                c.current_line = mt.line
                c.current_column = mt.column
                check_expr(c, mt.scrutinee, "", false)
                var ai: ptr_uint = 0
                while ai < mt.arms.len:
                    let arm = read(mt.arms.data + ai)
                    let scope = c.bindings.len()
                    match arm.binding_name:
                        Option.some as bn:
                            push_binding(c, bn.value, arm.binding_line, arm.binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    walk_body(c, arm.body)
                    pop_to(c, scope)
                    ai += 1
            ast.Stmt.stmt_defer as d:
                c.current_line = d.line
                c.current_column = d.column
                if d.expression != null:
                    check_expr(c, ptr[ast.Expr]<-d.expression, "", false)
                if d.body != null:
                    walk_body(c, ptr[ast.Stmt]<-d.body)
            ast.Stmt.stmt_unsafe as u:
                c.current_line = u.line
                c.current_column = u.column
                walk_scoped_body(c, u.body)
            ast.Stmt.stmt_expression as ex:
                c.current_line = ex.line
                c.current_column = 0
                check_expr(c, ex.expression, "", false)
            ast.Stmt.stmt_static_assert as sa:
                c.current_line = sa.line
                check_expr(c, sa.condition, "", false)
            ast.Stmt.stmt_when as wn:
                c.current_line = wn.line
                c.current_column = wn.column
                check_expr(c, wn.discriminant, "", false)
                var wi: ptr_uint = 0
                while wi < wn.branches.len:
                    let br = read(wn.branches.data + wi)
                    let scope = c.bindings.len()
                    match br.binding_name:
                        Option.some as bn:
                            push_binding(c, bn.value, br.binding_line, br.binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    walk_stmt_list(c, br.body)
                    pop_to(c, scope)
                    wi += 1
                if wn.else_body != null:
                    walk_scoped_body(c, ptr[ast.Stmt]<-wn.else_body)
            ast.Stmt.stmt_parallel_block as pb:
                let saved = c.capture_only
                c.capture_only = true
                c.proc_depth += 1
                var pi: ptr_uint = 0
                while pi < pb.bodies.len:
                    walk_stmt(c, pb.bodies.data + pi)
                    pi += 1
                c.proc_depth -= 1
                c.capture_only = saved
            ast.Stmt.stmt_gather as g:
                var gi: ptr_uint = 0
                while gi < g.handles.len:
                    check_expr(c, g.handles.data + gi, "", false)
                    gi += 1
            ast.Stmt.stmt_error_block as eb:
                walk_body(c, ptr[ast.Stmt]<-eb.body)
            _:
                pass


function assignment_local_target(c: ref[Checker], target: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(target):
            ast.Expr.expr_identifier as id:
                return resolve_binding(c, id.name).is_some()
            _:
                return false


## A member or indexed assignment stores its value in a field/element (or a
## container slot); a bare non-local identifier is a module global.
function assignment_container_target(target: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(target):
            ast.Expr.expr_member_access:
                return true
            ast.Expr.expr_index_access:
                return true
            _:
                return false
