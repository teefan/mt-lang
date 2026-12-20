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
import mtc.semantic.analyzer as analyzer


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
        scan.aliases.push(AliasEdge(dest = dest, source = source))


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
                    collect_locals_stmt(scan, branch.body)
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
    visit_identifiers(scan, ep, "")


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
                    # A method call like `store(s.slice(0, 5))` passes `s` as
                    # the receiver of `call.callee` into an escaping argument;
                    # propagate `escaping` to the callee receiver.
                    scan_expr(scan, call.callee, escaping)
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
                    scan_stmt(scan, branch.body)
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
                    let body = read(when_stmt.branches.data + i).body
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
    conservative: bool,
) -> map_mod.Map[str, bool]:
    var scan = Scan(
        escaped = map_mod.Map[str, bool].create(),
        locals = map_mod.Map[str, bool].create(),
        aliases = vec.Vec[AliasEdge].create(),
        has_proc = false,
    )
    let body_ptr = body else:
        scan.locals.release()
        scan.aliases.release()
        return scan.escaped
    collect_locals_stmt(ref_of(scan), body_ptr)
    if conservative:
        mark_all_locals(ref_of(scan))
        scan.locals.release()
        scan.aliases.release()
        return scan.escaped
    scan_stmt(ref_of(scan), body_ptr)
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

# =============================================================================
#  Async format-local ownership analysis
# =============================================================================
#
# A dynamic format local in an async function keeps one heap allocation behind a
# borrowed `str` view.  The view and its allocation have different identities:
# the binding may be overwritten with a literal or borrowed input while the old
# allocation is still owned by the frame.  This pass finds plain local bindings
# (by analyzer binding id) that ever receive a direct dynamic format value and
# records:
#
#   * the statements that must release the previous owned allocation before a
#     new value replaces it;
#   * the statements that expose a view (alias, slice, return, call argument,
#     capture, deferred use, ...), which must detach ownership instead of
#     freeing because another view may still refer to the bytes.
#
# It is deliberately conservative: names that are shadowed, parameters, locals
# in destructuring/guard forms, and unknown expression forms disable management.
# The lowering uses a separate owner slot (frame field or C local) so the owner
# is never confused with the current `str` view; frames release the owner slot
# on task completion/cancel and plain async locals release it from a defer.

public struct ClearSite:
    stmt: ptr_uint
    name: str

public struct AsyncFormatOwnership:
    decl_targets: map_mod.Map[ptr_uint, str]
    assign_targets: map_mod.Map[ptr_uint, str]
    clear_sites: vec.Vec[ClearSite]


public function empty_async_format_ownership() -> AsyncFormatOwnership:
    return AsyncFormatOwnership(
        decl_targets = map_mod.Map[ptr_uint, str].create(),
        assign_targets = map_mod.Map[ptr_uint, str].create(),
        clear_sites = vec.Vec[ClearSite].create(),
    )


public function build_binding_table(sites: span[analyzer.BindingSite]) -> map_mod.Map[ptr_uint, ptr_uint]:
    var table = map_mod.Map[ptr_uint, ptr_uint].create()
    var i: ptr_uint = 0
    while i < sites.len:
        let site = unsafe: read(sites.data + i)
        table.set(site.node, site.id)
        i += 1
    return table


struct OwnDecl:
    node: ptr_uint
    binding_id: ptr_uint
    name: str


struct OwnAssignSite:
    node: ptr_uint
    binding_id: ptr_uint


struct OwnScan:
    identifier_bindings: ptr[map_mod.Map[ptr_uint, ptr_uint]]
    declaration_bindings: ptr[map_mod.Map[ptr_uint, ptr_uint]]
    reserved: ptr[map_mod.Map[str, bool]]
    decls: vec.Vec[OwnDecl]
    plain_binding_ids: map_mod.Map[ptr_uint, bool]
    name_counts: map_mod.Map[str, ptr_uint]
    candidates: map_mod.Map[ptr_uint, bool]
    managed_bindings: map_mod.Map[ptr_uint, str]
    assign_sites: vec.Vec[OwnAssignSite]
    clear_sites: vec.Vec[ClearSite]
    disable_all: bool


function own_identifier_binding(scan: ref[OwnScan], ep: ptr[ast.Expr]) -> ptr_uint:
    let node = unsafe: reinterpret[ptr_uint](ep)
    let table = unsafe: read(scan.identifier_bindings)
    let found = table.get(node) else:
        return 0
    return unsafe: read(found)


function own_declaration_binding(scan: ref[OwnScan], line: ptr_uint, column: ptr_uint) -> ptr_uint:
    let key = analyzer.binding_key(line, column)
    let table = unsafe: read(scan.declaration_bindings)
    let found = table.get(key) else:
        return 0
    return unsafe: read(found)


function own_bump_name(scan: ref[OwnScan], name: str) -> void:
    if name.len == 0 or name == "_":
        return
    var count: ptr_uint = 0
    let found = scan.name_counts.get(name)
    if found != null:
        count = unsafe: read(found)
    scan.name_counts.set(name, count + 1)


function is_dynamic_format_value(init: ptr[ast.Expr]?) -> bool:
    let ep = init else:
        return false
    unsafe:
        match read(ep):
            ast.Expr.expr_format_string as fs:
                var i: ptr_uint = 0
                while i < fs.parts.len:
                    match read(fs.parts.data + i):
                        ast.FormatStringPart.fmt_expr:
                            return true
                        _:
                            pass
                    i += 1
                return false
            ast.Expr.expr_unsafe as u:
                return is_dynamic_format_value(u.expression)
            _:
                return false


function collect_owned_decls(scan: ref[OwnScan], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    collect_owned_decls(scan, block.statements.data + i)
                    i += 1
            ast.Stmt.stmt_local as loc:
                match loc.destructure_bindings:
                    Option.some as names:
                        var i: ptr_uint = 0
                        while i < names.value.len:
                            own_bump_name(scan, read(names.value.data + i))
                            i += 1
                    Option.none:
                        if loc.name != "_":
                            own_bump_name(scan, loc.name)
                            if loc.else_body == null:
                                let id = own_declaration_binding(scan, loc.line, loc.column)
                                if id != 0:
                                    scan.decls.push(OwnDecl(
                                        node = reinterpret[ptr_uint](sp),
                                        binding_id = id,
                                        name = loc.name,
                                    ))
                                    scan.plain_binding_ids.set(id, true)
                if loc.else_body != null:
                    collect_owned_decls(scan, ptr[ast.Stmt]<-loc.else_body)
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    collect_owned_decls(scan, read(branch_stmt.branches.data + i).body)
                    i += 1
                if branch_stmt.else_body != null:
                    collect_owned_decls(scan, ptr[ast.Stmt]<-branch_stmt.else_body)
            ast.Stmt.stmt_while as while_stmt:
                if while_stmt.body != null:
                    collect_owned_decls(scan, ptr[ast.Stmt]<-while_stmt.body)
            ast.Stmt.stmt_for as for_stmt:
                var i: ptr_uint = 0
                while i < for_stmt.bindings.len:
                    own_bump_name(scan, read(for_stmt.bindings.data + i).name)
                    i += 1
                if for_stmt.body != null:
                    collect_owned_decls(scan, ptr[ast.Stmt]<-for_stmt.body)
            ast.Stmt.stmt_match as match_stmt:
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    match arm.binding_name:
                        Option.some as binding:
                            own_bump_name(scan, binding.value)
                        Option.none:
                            pass
                    if arm.body != null:
                        collect_owned_decls(scan, ptr[ast.Stmt]<-arm.body)
                    i += 1
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    collect_owned_decls(scan, ptr[ast.Stmt]<-unsafe_stmt.body)
            ast.Stmt.stmt_when as when_stmt:
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    let branch = read(when_stmt.branches.data + i)
                    match branch.binding_name:
                        Option.some as binding:
                            own_bump_name(scan, binding.value)
                        Option.none:
                            pass
                    var j: ptr_uint = 0
                    while j < branch.body.len:
                        collect_owned_decls(scan, branch.body.data + j)
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    collect_owned_decls(scan, ptr[ast.Stmt]<-when_stmt.else_body)
            ast.Stmt.stmt_error_block as error_stmt:
                collect_owned_decls(scan, error_stmt.body)
            _:
                pass


function collect_owned_candidates(scan: ref[OwnScan], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    collect_owned_candidates(scan, block.statements.data + i)
                    i += 1
            ast.Stmt.stmt_local as loc:
                var is_plain = false
                match loc.destructure_bindings:
                    Option.some:
                        pass
                    Option.none:
                        if loc.else_body == null and loc.name != "_":
                            is_plain = true
                if is_plain and loc.value != null:
                    let id = own_declaration_binding(scan, loc.line, loc.column)
                    if id != 0 and scan.plain_binding_ids.contains(id) and
                        is_dynamic_format_value(ptr[ast.Expr]<-loc.value):
                        scan.candidates.set(id, true)
                if loc.else_body != null:
                    collect_owned_candidates(scan, ptr[ast.Stmt]<-loc.else_body)
            ast.Stmt.stmt_assignment as asg:
                match read(asg.target):
                    ast.Expr.expr_identifier:
                        let bid = own_identifier_binding(scan, asg.target)
                        if bid != 0 and scan.plain_binding_ids.contains(bid):
                            if asg.operator == "=":
                                scan.assign_sites.push(OwnAssignSite(
                                    node = reinterpret[ptr_uint](sp),
                                    binding_id = bid,
                                ))
                                if is_dynamic_format_value(asg.value):
                                    scan.candidates.set(bid, true)
                    _:
                        pass
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    collect_owned_candidates(scan, read(branch_stmt.branches.data + i).body)
                    i += 1
                if branch_stmt.else_body != null:
                    collect_owned_candidates(scan, ptr[ast.Stmt]<-branch_stmt.else_body)
            ast.Stmt.stmt_while as while_stmt:
                if while_stmt.body != null:
                    collect_owned_candidates(scan, ptr[ast.Stmt]<-while_stmt.body)
            ast.Stmt.stmt_for as for_stmt:
                if for_stmt.body != null:
                    collect_owned_candidates(scan, ptr[ast.Stmt]<-for_stmt.body)
            ast.Stmt.stmt_match as match_stmt:
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    if arm.body != null:
                        collect_owned_candidates(scan, ptr[ast.Stmt]<-arm.body)
                    i += 1
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    collect_owned_candidates(scan, ptr[ast.Stmt]<-unsafe_stmt.body)
            ast.Stmt.stmt_when as when_stmt:
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    let branch = read(when_stmt.branches.data + i)
                    var j: ptr_uint = 0
                    while j < branch.body.len:
                        collect_owned_candidates(scan, branch.body.data + j)
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    collect_owned_candidates(scan, ptr[ast.Stmt]<-when_stmt.else_body)
            ast.Stmt.stmt_error_block as error_stmt:
                collect_owned_candidates(scan, error_stmt.body)
            _:
                pass


function finalize_owned_managed(scan: ref[OwnScan]) -> void:
    var i: ptr_uint = 0
    while i < scan.decls.len:
        let decl = read(scan.decls.data + i)
        if scan.candidates.contains(decl.binding_id):
            var count: ptr_uint = 0
            let count_ptr = scan.name_counts.get(decl.name)
            if count_ptr != null:
                count = unsafe: read(count_ptr)
            let reserved = unsafe: read(scan.reserved).contains(decl.name)
            if count == 1 and not reserved:
                scan.managed_bindings.set(decl.binding_id, decl.name)
        i += 1


function note_owned_exposure(scan: ref[OwnScan], stmt_key: ptr_uint, name: str) -> void:
    var i: ptr_uint = 0
    while i < scan.clear_sites.len:
        let site = read(scan.clear_sites.data + i)
        if site.stmt == stmt_key and site.name.equal(name):
            return
        i += 1
    scan.clear_sites.push(ClearSite(stmt = stmt_key, name = name))


function walk_owned_expr(
    scan: ref[OwnScan],
    ep: ptr[ast.Expr],
    result_escapes: bool,
    capture_all: bool,
    stmt_key: ptr_uint,
) -> void:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier:
                let id = own_identifier_binding(scan, ep)
                if id != 0:
                    let name_ptr = scan.managed_bindings.get(id)
                    if name_ptr != null and (result_escapes or capture_all):
                        note_owned_exposure(scan, stmt_key, read(name_ptr))
            ast.Expr.expr_format_string as fs:
                var i: ptr_uint = 0
                while i < fs.parts.len:
                    match read(fs.parts.data + i):
                        ast.FormatStringPart.fmt_expr as part:
                            walk_owned_expr(scan, part.expression, false, capture_all, stmt_key)
                        _:
                            pass
                    i += 1
            ast.Expr.expr_binary_op as op:
                walk_owned_expr(scan, op.left, false, capture_all, stmt_key)
                walk_owned_expr(scan, op.right, false, capture_all, stmt_key)
            ast.Expr.expr_unary_op as op:
                walk_owned_expr(scan, op.operand, result_escapes, capture_all, stmt_key)
            ast.Expr.expr_member_access as ma:
                if ma.member_name.equal("len"):
                    walk_owned_expr(scan, ma.receiver, false, capture_all, stmt_key)
                else:
                    walk_owned_expr(scan, ma.receiver, true, capture_all, stmt_key)
            ast.Expr.expr_call as call:
                match read(call.callee):
                    ast.Expr.expr_member_access as ma:
                        walk_owned_expr(scan, ma.receiver, true, capture_all, stmt_key)
                    _:
                        walk_owned_expr(scan, call.callee, false, capture_all, stmt_key)
                let safe = is_safe_callee(call.callee)
                var i: ptr_uint = 0
                while i < call.args.len:
                    let arg = read(call.args.data + i)
                    if safe:
                        walk_owned_expr(scan, arg.arg_value, false, capture_all, stmt_key)
                    else:
                        walk_owned_expr(scan, arg.arg_value, true, capture_all, stmt_key)
                    i += 1
            ast.Expr.expr_index_access as ix:
                match read(ix.index):
                    ast.Expr.expr_range as rng:
                        walk_owned_expr(scan, ix.receiver, true, capture_all, stmt_key)
                        walk_owned_expr(scan, rng.start_expr, false, capture_all, stmt_key)
                        walk_owned_expr(scan, rng.end_expr, false, capture_all, stmt_key)
                    _:
                        walk_owned_expr(scan, ix.receiver, false, capture_all, stmt_key)
                        walk_owned_expr(scan, ix.index, false, capture_all, stmt_key)
            ast.Expr.expr_specialization as spec:
                walk_owned_expr(scan, spec.callee, false, capture_all, stmt_key)
            ast.Expr.expr_if as cond:
                walk_owned_expr(scan, cond.condition, false, capture_all, stmt_key)
                walk_owned_expr(scan, cond.then_expr, result_escapes, capture_all, stmt_key)
                walk_owned_expr(scan, cond.else_expr, result_escapes, capture_all, stmt_key)
            ast.Expr.expr_match as match_expr:
                walk_owned_expr(scan, match_expr.scrutinee, false, capture_all, stmt_key)
                var i: ptr_uint = 0
                while i < match_expr.arms.len:
                    let arm = read(match_expr.arms.data + i)
                    walk_owned_expr(scan, arm.value, result_escapes, capture_all, stmt_key)
                    i += 1
            ast.Expr.expr_proc as proc_expr:
                walk_owned_stmt(scan, proc_expr.body, stmt_key, true)
            ast.Expr.expr_await as awaited:
                walk_owned_expr(scan, awaited.expression, result_escapes, capture_all, stmt_key)
            ast.Expr.expr_detach as detached:
                walk_owned_expr(scan, detached.expression, true, true, stmt_key)
            ast.Expr.expr_expression_list as list:
                var i: ptr_uint = 0
                while i < list.elements.len:
                    walk_owned_expr(scan, list.elements.data + i, result_escapes, capture_all, stmt_key)
                    i += 1
            ast.Expr.expr_named as named:
                walk_owned_expr(scan, named.value, result_escapes, capture_all, stmt_key)
            ast.Expr.expr_range as rng:
                walk_owned_expr(scan, rng.start_expr, false, capture_all, stmt_key)
                walk_owned_expr(scan, rng.end_expr, false, capture_all, stmt_key)
            ast.Expr.expr_prefix_cast as cast:
                walk_owned_expr(scan, cast.expression, result_escapes, capture_all, stmt_key)
            ast.Expr.expr_unsafe as unsafe_expr:
                walk_owned_expr(scan, unsafe_expr.expression, result_escapes, capture_all, stmt_key)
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
            ast.Expr.expr_null_literal:
                pass
            ast.Expr.expr_sizeof:
                pass
            ast.Expr.expr_alignof:
                pass
            ast.Expr.expr_offsetof:
                pass
            ast.Expr.expr_error:
                pass
            _:
                scan.disable_all = true


function walk_owned_stmt(
    scan: ref[OwnScan],
    sp: ptr[ast.Stmt],
    forced_key: ptr_uint,
    capture_all: bool,
) -> void:
    let stmt_key = if forced_key != 0: forced_key else: unsafe: reinterpret[ptr_uint](sp)
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    walk_owned_stmt(scan, block.statements.data + i, forced_key, capture_all)
                    i += 1
            ast.Stmt.stmt_local as local:
                if local.value != null:
                    walk_owned_expr(scan, ptr[ast.Expr]<-local.value, true, capture_all, stmt_key)
                if local.else_body != null:
                    walk_owned_stmt(scan, ptr[ast.Stmt]<-local.else_body, forced_key, capture_all)
            ast.Stmt.stmt_assignment as assignment:
                match read(assignment.target):
                    ast.Expr.expr_identifier:
                        if assignment.operator != "=":
                            walk_owned_expr(scan, assignment.target, true, capture_all, stmt_key)
                    _:
                        walk_owned_expr(scan, assignment.target, false, capture_all, stmt_key)
                walk_owned_expr(scan, assignment.value, true, capture_all, stmt_key)
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    let branch = read(branch_stmt.branches.data + i)
                    walk_owned_expr(scan, branch.condition, false, capture_all, stmt_key)
                    walk_owned_stmt(scan, branch.body, forced_key, capture_all)
                    i += 1
                if branch_stmt.else_body != null:
                    walk_owned_stmt(scan, ptr[ast.Stmt]<-branch_stmt.else_body, forced_key, capture_all)
            ast.Stmt.stmt_while as while_stmt:
                walk_owned_expr(scan, while_stmt.condition, false, capture_all, stmt_key)
                if while_stmt.body != null:
                    walk_owned_stmt(scan, ptr[ast.Stmt]<-while_stmt.body, forced_key, capture_all)
            ast.Stmt.stmt_for as for_stmt:
                var i: ptr_uint = 0
                while i < for_stmt.iterables.len:
                    walk_owned_expr(scan, for_stmt.iterables.data + i, false, capture_all, stmt_key)
                    i += 1
                if for_stmt.body != null:
                    walk_owned_stmt(scan, ptr[ast.Stmt]<-for_stmt.body, forced_key, capture_all)
            ast.Stmt.stmt_match as match_stmt:
                walk_owned_expr(scan, match_stmt.scrutinee, false, capture_all, stmt_key)
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    if arm.body != null:
                        walk_owned_stmt(scan, ptr[ast.Stmt]<-arm.body, forced_key, capture_all)
                    i += 1
            ast.Stmt.stmt_ret as return_stmt:
                if return_stmt.value != null:
                    walk_owned_expr(scan, ptr[ast.Expr]<-return_stmt.value, true, capture_all, stmt_key)
            ast.Stmt.stmt_defer as defer_stmt:
                # A defer does not capture the value of a managed local: its
                # expression/body is replayed at scope exit and reads the
                # binding's current value then.  Only an escaping use inside
                # that deferred code needs an ownership detach.
                if defer_stmt.expression != null:
                    walk_owned_expr(scan, ptr[ast.Expr]<-defer_stmt.expression, false, capture_all, stmt_key)
                if defer_stmt.body != null:
                    walk_owned_stmt(scan, ptr[ast.Stmt]<-defer_stmt.body, forced_key, capture_all)
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    walk_owned_stmt(scan, ptr[ast.Stmt]<-unsafe_stmt.body, forced_key, capture_all)
            ast.Stmt.stmt_expression as expression:
                walk_owned_expr(scan, expression.expression, false, capture_all, stmt_key)
            ast.Stmt.stmt_static_assert as assertion:
                walk_owned_expr(scan, assertion.condition, false, capture_all, stmt_key)
                if assertion.message != null:
                    walk_owned_expr(scan, ptr[ast.Expr]<-assertion.message, false, capture_all, stmt_key)
            ast.Stmt.stmt_when as when_stmt:
                walk_owned_expr(scan, when_stmt.discriminant, false, capture_all, stmt_key)
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    let body = read(when_stmt.branches.data + i).body
                    var j: ptr_uint = 0
                    while j < body.len:
                        walk_owned_stmt(scan, body.data + j, forced_key, capture_all)
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    walk_owned_stmt(scan, ptr[ast.Stmt]<-when_stmt.else_body, forced_key, capture_all)
            ast.Stmt.stmt_parallel_block as parallel_stmt:
                var i: ptr_uint = 0
                while i < parallel_stmt.bodies.len:
                    walk_owned_stmt(scan, parallel_stmt.bodies.data + i, stmt_key, true)
                    i += 1
            ast.Stmt.stmt_gather as gather_stmt:
                var i: ptr_uint = 0
                while i < gather_stmt.handles.len:
                    walk_owned_expr(scan, gather_stmt.handles.data + i, false, capture_all, stmt_key)
                    i += 1
            ast.Stmt.stmt_error_block as error_stmt:
                walk_owned_stmt(scan, error_stmt.body, forced_key, capture_all)
            ast.Stmt.stmt_break:
                pass
            ast.Stmt.stmt_continue:
                pass
            ast.Stmt.stmt_pass:
                pass
            ast.Stmt.stmt_emit:
                pass
            ast.Stmt.stmt_error:
                pass
            _:
                scan.disable_all = true


## Analyze one function body's async format-local ownership.
public function collect_async_format_ownership(
    body: ptr[ast.Stmt]?,
    identifier_bindings: ptr[map_mod.Map[ptr_uint, ptr_uint]],
    declaration_bindings: ptr[map_mod.Map[ptr_uint, ptr_uint]],
    reserved_names: ptr[map_mod.Map[str, bool]],
) -> AsyncFormatOwnership:
    var scan = OwnScan(
        identifier_bindings = identifier_bindings,
        declaration_bindings = declaration_bindings,
        reserved = reserved_names,
        decls = vec.Vec[OwnDecl].create(),
        plain_binding_ids = map_mod.Map[ptr_uint, bool].create(),
        name_counts = map_mod.Map[str, ptr_uint].create(),
        candidates = map_mod.Map[ptr_uint, bool].create(),
        managed_bindings = map_mod.Map[ptr_uint, str].create(),
        assign_sites = vec.Vec[OwnAssignSite].create(),
        clear_sites = vec.Vec[ClearSite].create(),
        disable_all = false,
    )
    let body_ptr = body else:
        scan.decls.release()
        scan.plain_binding_ids.release()
        scan.name_counts.release()
        scan.candidates.release()
        scan.managed_bindings.release()
        scan.assign_sites.release()
        scan.clear_sites.release()
        return empty_async_format_ownership()
    collect_owned_decls(ref_of(scan), body_ptr)
    collect_owned_candidates(ref_of(scan), body_ptr)
    finalize_owned_managed(ref_of(scan))
    var any_managed = false
    if scan.managed_bindings.len() > 0:
        any_managed = true
    if any_managed:
        walk_owned_stmt(ref_of(scan), body_ptr, 0, false)
    var result = empty_async_format_ownership()
    if any_managed and not scan.disable_all:
        var i: ptr_uint = 0
        while i < scan.decls.len:
            let decl = unsafe: read(scan.decls.data + i)
            let name_ptr = scan.managed_bindings.get(decl.binding_id)
            if name_ptr != null:
                result.decl_targets.set(decl.node, unsafe: read(name_ptr))
            i += 1
        i = 0
        while i < scan.assign_sites.len:
            let site = unsafe: read(scan.assign_sites.data + i)
            let name_ptr = scan.managed_bindings.get(site.binding_id)
            if name_ptr != null:
                result.assign_targets.set(site.node, unsafe: read(name_ptr))
            i += 1
        i = 0
        while i < scan.clear_sites.len:
            result.clear_sites.push(unsafe: read(scan.clear_sites.data + i))
            i += 1
    scan.decls.release()
    scan.plain_binding_ids.release()
    scan.name_counts.release()
    scan.candidates.release()
    scan.managed_bindings.release()
    scan.assign_sites.release()
    scan.clear_sites.release()
    return result
