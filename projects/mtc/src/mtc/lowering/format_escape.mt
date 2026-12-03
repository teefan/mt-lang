## Escape analysis for dynamic format-string locals.
##
## A direct `let text = f"..."` owns a heap buffer but exposes it as borrowed
## `str`. Releasing that buffer at scope exit is safe only when the view cannot
## leave the scope. This pass conservatively marks names that may escape and
## follows simple local aliases, so the format lowering can keep the release as
## a defer exactly when it is safe.
##
## The pass is intentionally conservative: a function containing a proc or an
## async body marks every local as escaped, because captures and suspend/resume
## frames can retain views past the lexical scope. False positives leak; false
## negatives must not free a live buffer.

import std.map as map_mod
import std.vec as vec

import mtc.parser.ast as ast

struct AliasEdge:
    dest: str
    source: str


struct Scan:
    escaped: map_mod.Map[str, bool]
    locals: map_mod.Map[str, bool]
    aliases: vec.Vec[AliasEdge]
    has_proc: bool


function mark(scan: ref[Scan], name: str) -> void:
    if name.len > 0:
        scan.escaped.set(name, true)


function add_local(scan: ref[Scan], name: str) -> void:
    if name.len > 0 and not name.equal("_"):
        scan.locals.set(name, true)


function add_alias(scan: ref[Scan], dest: str, source: str) -> void:
    if dest.len > 0 and source.len > 0 and not dest.equal(source):
        unsafe: scan.aliases.push(AliasEdge(dest = dest, source = source))


function mark_all_locals(scan: ref[Scan]) -> void:
    var iter = scan.locals.keys()
    while true:
        let key_ptr = iter.next() else:
            break
        scan.escaped.set(unsafe: read(key_ptr), true)


## Collect every local name declared in the body, including nested blocks,
## loop bindings, match bindings and destructuring targets.
function collect_locals_stmt(scan: ref[Scan], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    collect_locals_stmt(scan, block.statements.data + i)
                    i += 1
            ast.Stmt.stmt_local as local:
                add_local(scan, local.name)
                match local.destructure_bindings:
                    Option.some as names:
                        var i: ptr_uint = 0
                        while i < names.value.len:
                            add_local(scan, read(names.value.data + i))
                            i += 1
                    Option.none:
                        pass
                if local.else_body != null:
                    collect_locals_stmt(scan, ptr[ast.Stmt]<-local.else_body)
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    let branch = read(branch_stmt.branches.data + i)
                    if branch.body != null:
                        collect_locals_stmt(scan, ptr[ast.Stmt]<-branch.body)
                    i += 1
                if branch_stmt.else_body != null:
                    collect_locals_stmt(scan, ptr[ast.Stmt]<-branch_stmt.else_body)
            ast.Stmt.stmt_while as while_stmt:
                if while_stmt.body != null:
                    collect_locals_stmt(scan, ptr[ast.Stmt]<-while_stmt.body)
            ast.Stmt.stmt_for as for_stmt:
                var i: ptr_uint = 0
                while i < for_stmt.bindings.len:
                    add_local(scan, read(for_stmt.bindings.data + i).name)
                    i += 1
                if for_stmt.body != null:
                    collect_locals_stmt(scan, ptr[ast.Stmt]<-for_stmt.body)
            ast.Stmt.stmt_match as match_stmt:
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    match arm.binding_name:
                        Option.some as binding:
                            add_local(scan, binding.value)
                        Option.none:
                            pass
                    if arm.body != null:
                        collect_locals_stmt(scan, ptr[ast.Stmt]<-arm.body)
                    i += 1
            ast.Stmt.stmt_defer as defer_stmt:
                if defer_stmt.body != null:
                    collect_locals_stmt(scan, ptr[ast.Stmt]<-defer_stmt.body)
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    collect_locals_stmt(scan, ptr[ast.Stmt]<-unsafe_stmt.body)
            ast.Stmt.stmt_when as when_stmt:
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    let branch = read(when_stmt.branches.data + i)
                    match branch.binding_name:
                        Option.some as binding:
                            add_local(scan, binding.value)
                        Option.none:
                            pass
                    var j: ptr_uint = 0
                    while j < branch.body.len:
                        collect_locals_stmt(scan, branch.body.data + j)
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    collect_locals_stmt(scan, ptr[ast.Stmt]<-when_stmt.else_body)
            ast.Stmt.stmt_parallel_block as parallel_stmt:
                var i: ptr_uint = 0
                while i < parallel_stmt.bodies.len:
                    collect_locals_stmt(scan, parallel_stmt.bodies.data + i)
                    i += 1
            ast.Stmt.stmt_error_block as error_stmt:
                collect_locals_stmt(scan, error_stmt.body)
            _:
                pass


## Record every identifier referenced by `ep` as an alias source of `dest`.
## An empty `dest` means the expression escapes: mark every identifier instead.
function visit_identifiers(scan: ref[Scan], ep: ptr[ast.Expr], dest: str) -> void:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                if dest.len > 0:
                    add_alias(scan, dest, id.name)
                else:
                    mark(scan, id.name)
            ast.Expr.expr_format_string as fmt:
                var i: ptr_uint = 0
                while i < fmt.parts.len:
                    match read(fmt.parts.data + i):
                        ast.FormatStringPart.fmt_expr as part:
                            visit_identifiers(scan, part.expression, dest)
                        _:
                            pass
                    i += 1
            ast.Expr.expr_binary_op as op:
                visit_identifiers(scan, op.left, dest)
                visit_identifiers(scan, op.right, dest)
            ast.Expr.expr_unary_op as op:
                visit_identifiers(scan, op.operand, dest)
            ast.Expr.expr_member_access as access:
                visit_identifiers(scan, access.receiver, dest)
            ast.Expr.expr_call as call:
                visit_identifiers(scan, call.callee, dest)
                var i: ptr_uint = 0
                while i < call.args.len:
                    visit_identifiers(scan, read(call.args.data + i).arg_value, dest)
                    i += 1
            ast.Expr.expr_index_access as index:
                visit_identifiers(scan, index.receiver, dest)
                visit_identifiers(scan, index.index, dest)
            ast.Expr.expr_specialization as spec:
                visit_identifiers(scan, spec.callee, dest)
            ast.Expr.expr_if as cond:
                visit_identifiers(scan, cond.condition, dest)
                visit_identifiers(scan, cond.then_expr, dest)
                visit_identifiers(scan, cond.else_expr, dest)
            ast.Expr.expr_match as match_expr:
                visit_identifiers(scan, match_expr.scrutinee, dest)
                var i: ptr_uint = 0
                while i < match_expr.arms.len:
                    visit_identifiers(scan, read(match_expr.arms.data + i).value, dest)
                    i += 1
            ast.Expr.expr_proc as _proc:
                scan.has_proc = true
            ast.Expr.expr_await as awaited:
                visit_identifiers(scan, awaited.expression, dest)
            ast.Expr.expr_detach as detached:
                visit_identifiers(scan, detached.expression, dest)
            ast.Expr.expr_expression_list as list:
                var i: ptr_uint = 0
                while i < list.elements.len:
                    visit_identifiers(scan, list.elements.data + i, dest)
                    i += 1
            ast.Expr.expr_named as named:
                visit_identifiers(scan, named.value, dest)
            ast.Expr.expr_range as range:
                visit_identifiers(scan, range.start_expr, dest)
                visit_identifiers(scan, range.end_expr, dest)
            ast.Expr.expr_prefix_cast as cast:
                visit_identifiers(scan, cast.expression, dest)
            ast.Expr.expr_unsafe as unsafe_expr:
                visit_identifiers(scan, unsafe_expr.expression, dest)
            _:
                pass


function visit_all_expr(scan: ref[Scan], ep: ptr[ast.Expr]?) -> void:
    if ep == null:
        return
    unsafe:
        visit_identifiers(scan, ptr[ast.Expr]<-ep, "")


function is_safe_callee(ep: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return id.name == "assert" or id.name == "expect" or
                    id.name == "expect_eq" or id.name == "expect_ne" or
                    id.name == "size" or id.name == "fatal"
            _:
                return false


## Scan an expression that is evaluated in the current scope. `escaping`
## means the value itself can leave the scope (return, field/global store,
## user-call argument).
function scan_expr(scan: ref[Scan], ep: ptr[ast.Expr], escaping: bool) -> void:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                if escaping:
                    mark(scan, id.name)
            ast.Expr.expr_format_string as fmt:
                # Interpolation copies the rendered value into a fresh buffer;
                # it does not retain the source view.
                var i: ptr_uint = 0
                while i < fmt.parts.len:
                    match read(fmt.parts.data + i):
                        ast.FormatStringPart.fmt_expr as part:
                            scan_expr(scan, part.expression, false)
                        _:
                            pass
                    i += 1
            ast.Expr.expr_binary_op as op:
                scan_expr(scan, op.left, escaping)
                scan_expr(scan, op.right, escaping)
            ast.Expr.expr_unary_op as op:
                scan_expr(scan, op.operand, escaping)
            ast.Expr.expr_member_access as access:
                scan_expr(scan, access.receiver, escaping)
            ast.Expr.expr_call as call:
                if is_safe_callee(call.callee):
                    var i: ptr_uint = 0
                    while i < call.args.len:
                        scan_expr(scan, read(call.args.data + i).arg_value, false)
                        i += 1
                else:
                    scan_expr(scan, call.callee, false)
                    var i: ptr_uint = 0
                    while i < call.args.len:
                        scan_expr(scan, read(call.args.data + i).arg_value, true)
                        i += 1
            ast.Expr.expr_index_access as index:
                scan_expr(scan, index.receiver, escaping)
                scan_expr(scan, index.index, escaping)
            ast.Expr.expr_specialization as spec:
                scan_expr(scan, spec.callee, escaping)
            ast.Expr.expr_if as cond:
                scan_expr(scan, cond.condition, false)
                scan_expr(scan, cond.then_expr, escaping)
                scan_expr(scan, cond.else_expr, escaping)
            ast.Expr.expr_match as match_expr:
                scan_expr(scan, match_expr.scrutinee, false)
                var i: ptr_uint = 0
                while i < match_expr.arms.len:
                    scan_expr(scan, read(match_expr.arms.data + i).value, escaping)
                    i += 1
            ast.Expr.expr_proc as _proc:
                scan.has_proc = true
            ast.Expr.expr_await as awaited:
                scan_expr(scan, awaited.expression, escaping)
            ast.Expr.expr_detach as detached:
                scan_expr(scan, detached.expression, true)
            ast.Expr.expr_expression_list as list:
                var i: ptr_uint = 0
                while i < list.elements.len:
                    scan_expr(scan, list.elements.data + i, escaping)
                    i += 1
            ast.Expr.expr_named as named:
                scan_expr(scan, named.value, escaping)
            ast.Expr.expr_range as range:
                scan_expr(scan, range.start_expr, escaping)
                scan_expr(scan, range.end_expr, escaping)
            ast.Expr.expr_prefix_cast as cast:
                scan_expr(scan, cast.expression, escaping)
            ast.Expr.expr_unsafe as unsafe_expr:
                scan_expr(scan, unsafe_expr.expression, escaping)
            _:
                pass


function scan_stmt(scan: ref[Scan], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    scan_stmt(scan, block.statements.data + i)
                    i += 1
            ast.Stmt.stmt_local as local:
                if local.value != null:
                    visit_identifiers(scan, ptr[ast.Expr]<-local.value, local.name)
                    scan_expr(scan, ptr[ast.Expr]<-local.value, false)
                if local.else_body != null:
                    scan_stmt(scan, ptr[ast.Stmt]<-local.else_body)
            ast.Stmt.stmt_assignment as assignment:
                match read(assignment.target):
                    ast.Expr.expr_identifier as target:
                        if scan.locals.contains(target.name):
                            visit_identifiers(scan, assignment.value, target.name)
                            scan_expr(scan, assignment.value, false)
                        else:
                            visit_all_expr(scan, assignment.value)
                    _:
                        visit_all_expr(scan, assignment.value)
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    let branch = read(branch_stmt.branches.data + i)
                    scan_expr(scan, branch.condition, false)
                    if branch.body != null:
                        scan_stmt(scan, ptr[ast.Stmt]<-branch.body)
                    i += 1
                if branch_stmt.else_body != null:
                    scan_stmt(scan, ptr[ast.Stmt]<-branch_stmt.else_body)
            ast.Stmt.stmt_while as while_stmt:
                scan_expr(scan, while_stmt.condition, false)
                if while_stmt.body != null:
                    scan_stmt(scan, ptr[ast.Stmt]<-while_stmt.body)
            ast.Stmt.stmt_for as for_stmt:
                var i: ptr_uint = 0
                while i < for_stmt.iterables.len:
                    scan_expr(scan, for_stmt.iterables.data + i, false)
                    i += 1
                if for_stmt.body != null:
                    scan_stmt(scan, ptr[ast.Stmt]<-for_stmt.body)
            ast.Stmt.stmt_match as match_stmt:
                scan_expr(scan, match_stmt.scrutinee, false)
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    if arm.body != null:
                        scan_stmt(scan, ptr[ast.Stmt]<-arm.body)
                    i += 1
            ast.Stmt.stmt_ret as return_stmt:
                if return_stmt.value != null:
                    visit_all_expr(scan, return_stmt.value)
            ast.Stmt.stmt_defer as defer_stmt:
                if defer_stmt.expression != null:
                    scan_expr(scan, ptr[ast.Expr]<-defer_stmt.expression, false)
                if defer_stmt.body != null:
                    scan_stmt(scan, ptr[ast.Stmt]<-defer_stmt.body)
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    scan_stmt(scan, ptr[ast.Stmt]<-unsafe_stmt.body)
            ast.Stmt.stmt_expression as expression:
                scan_expr(scan, expression.expression, false)
            ast.Stmt.stmt_static_assert as assertion:
                scan_expr(scan, assertion.condition, false)
            ast.Stmt.stmt_when as when_stmt:
                scan_expr(scan, when_stmt.discriminant, false)
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    var body = read(when_stmt.branches.data + i).body
                    var j: ptr_uint = 0
                    while j < body.len:
                        scan_stmt(scan, body.data + j)
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    scan_stmt(scan, ptr[ast.Stmt]<-when_stmt.else_body)
            ast.Stmt.stmt_parallel_block as parallel_stmt:
                var i: ptr_uint = 0
                while i < parallel_stmt.bodies.len:
                    scan_stmt(scan, parallel_stmt.bodies.data + i)
                    i += 1
            ast.Stmt.stmt_gather as gather_stmt:
                var i: ptr_uint = 0
                while i < gather_stmt.handles.len:
                    scan_expr(scan, gather_stmt.handles.data + i, false)
                    i += 1
            ast.Stmt.stmt_error_block as error_stmt:
                scan_stmt(scan, error_stmt.body)
            _:
                pass


## Collect escape names for a function body. `conservative` disables cleanup
## for the whole body (async suspend/resume cannot prove lexical lifetime).
public function collect_format_escapes(
    body: ptr[ast.Stmt]?,
    conservative: bool
) -> map_mod.Map[str, bool]:
    var scan = Scan(
        escaped = map_mod.Map[str, bool].create(),
        locals = map_mod.Map[str, bool].create(),
        aliases = vec.Vec[AliasEdge].create(),
        has_proc = false
    )
    let body_ptr = body else:
        scan.locals.release()
        scan.aliases.release()
        return scan.escaped
    unsafe:
        collect_locals_stmt(ref_of(scan), ptr[ast.Stmt]<-body_ptr)
        if conservative:
            mark_all_locals(ref_of(scan))
            scan.locals.release()
            scan.aliases.release()
            return scan.escaped
        scan_stmt(ref_of(scan), ptr[ast.Stmt]<-body_ptr)
        if scan.has_proc:
            mark_all_locals(ref_of(scan))
        else:
            var changed = true
            while changed:
                changed = false
                var i: ptr_uint = 0
                while i < scan.aliases.len:
                    let edge = read(scan.aliases.data + i)
                    if scan.escaped.contains(edge.dest) and not scan.escaped.contains(edge.source):
                        scan.escaped.set(edge.source, true)
                        changed = true
                    i += 1
    scan.locals.release()
    scan.aliases.release()
    return scan.escaped


## True when a local initializer is a direct dynamic format string.
public function is_dynamic_format_init(init: ptr[ast.Expr]?) -> bool:
    let ep = init else:
        return false
    unsafe:
        match read(ep):
            ast.Expr.expr_format_string:
                return true
            ast.Expr.expr_unsafe as unsafe_expr:
                return is_dynamic_format_init(unsafe_expr.expression)
            _:
                return false
