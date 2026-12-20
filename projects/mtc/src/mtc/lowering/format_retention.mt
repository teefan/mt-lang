## Conservative non-retention analysis for direct formatted-string arguments.
##
## A direct dynamic `f"..."` argument is currently scratch-backed and lives
## until the caller resets or releases the thread scratch arena.  The automatic
## HUD path may place such a temporary in the compiler-temporary arena and
## reclaim it after the enclosing statement only when the callee is proven not
## to retain the view.  This pass computes, per non-async non-generic top-level
## function, which `str` parameters cannot escape the call:
##
##   * a view copied into a new format/concat buffer does not escape;
##   * a view returned, stored into module/foreign/heap storage, captured by a
##     proc, or passed to a call without a verified non-retaining contract
##     escapes;
##   * foreign functions with a `str` plain/in boundary parameter and a scalar
##     or void return are the borrowed-FFI contract (temporary storage is valid
##     for the duration of the call);
##   * all other calls (ordinary Milk Tea functions, methods, indirect/proc/fn
##     calls, generic specializations, raw `external` calls) are conservatively
##     retaining when given a tainted view.
##
## Method bodies, generic bodies, async bodies, and interface-loaded modules
## (stubbed bodies) produce no summary entries and therefore stay on the
## conservative path.

import std.map as map_mod
import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types
import mtc.c_naming as naming

## Map from qualified C linkage name to a bitmask; bit `i` is set when
## parameter `i` is a `str` parameter proven non-retaining.
public struct RetentionTable:
    masks: map_mod.Map[str, ulong]


struct Analyst:
    analysis: analyzer.Analysis
    analyses: span[analyzer.Analysis]
    locals: map_mod.Map[str, bool]
    str_like: map_mod.Map[str, bool]
    taint: map_mod.Map[str, ulong]
    retained: ulong
    all_retained: bool
    changed: bool
    iteration_limit_hit: bool
    param_mask: ulong


function is_str_type_ref(tref: ptr[ast.TypeRef]) -> bool:
    unsafe:
        let tr = read(tref)
        if tr.nullable or tr.arguments.len != 0 or tr.name.parts.len != 1:
            return false
        return read(tr.name.parts.data + 0) == "str"


function is_scalar_or_void_type_ref(tref: ptr[ast.TypeRef]) -> bool:
    unsafe:
        let tr = read(tref)
        if tr.nullable or tr.arguments.len != 0 or tr.name.parts.len != 1:
            return false
        let name = read(tr.name.parts.data + 0)
        return (
            name == "void" or name == "bool" or name == "byte" or name == "short"
            or name == "int" or name == "long" or name == "ubyte" or name == "ushort"
            or name == "uint" or name == "ulong" or name == "char" or name == "float"
            or name == "double" or name == "ptr_int" or name == "ptr_uint"
        )


function taint_for(a: ref[Analyst], name: str) -> ulong:
    let found = a.taint.get(name) else:
        return 0ul
    return unsafe: read(found)


function merge_taint(a: ref[Analyst], name: str, mask: ulong) -> void:
    if name.len == 0 or name == "_":
        return
    if mask == 0ul:
        if not a.taint.contains(name):
            a.taint.set(name, 0ul)
        return
    let previous = taint_for(a, name)
    let merged = previous | mask
    if merged != previous:
        a.taint.set(name, merged)
        a.changed = true


function mark_retained(a: ref[Analyst], mask: ulong) -> void:
    if mask != 0ul:
        a.retained = a.retained | mask


function collect_local_names(a: ref[Analyst], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    collect_local_names(a, block.statements.data + i)
                    i += 1
            ast.Stmt.stmt_local as loc:
                if loc.name.len > 0 and loc.name != "_":
                    a.locals.set(loc.name, true)
                match loc.destructure_bindings:
                    Option.some as names:
                        var i: ptr_uint = 0
                        while i < names.value.len:
                            let name = read(names.value.data + i)
                            if name.len > 0 and name != "_":
                                a.locals.set(name, true)
                            i += 1
                    Option.none:
                        pass
                if loc.else_body != null:
                    collect_local_names(a, ptr[ast.Stmt]<-loc.else_body)
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    collect_local_names(a, read(branch_stmt.branches.data + i).body)
                    i += 1
                if branch_stmt.else_body != null:
                    collect_local_names(a, ptr[ast.Stmt]<-branch_stmt.else_body)
            ast.Stmt.stmt_while as while_stmt:
                if while_stmt.body != null:
                    collect_local_names(a, ptr[ast.Stmt]<-while_stmt.body)
            ast.Stmt.stmt_for as for_stmt:
                var i: ptr_uint = 0
                while i < for_stmt.bindings.len:
                    let name = read(for_stmt.bindings.data + i).name
                    if name.len > 0 and name != "_":
                        a.locals.set(name, true)
                    i += 1
                if for_stmt.body != null:
                    collect_local_names(a, ptr[ast.Stmt]<-for_stmt.body)
            ast.Stmt.stmt_match as match_stmt:
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    match arm.binding_name:
                        Option.some as binding:
                            a.locals.set(binding.value, true)
                        Option.none:
                            pass
                    if arm.body != null:
                        collect_local_names(a, ptr[ast.Stmt]<-arm.body)
                    i += 1
            ast.Stmt.stmt_defer as defer_stmt:
                if defer_stmt.body != null:
                    collect_local_names(a, ptr[ast.Stmt]<-defer_stmt.body)
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    collect_local_names(a, ptr[ast.Stmt]<-unsafe_stmt.body)
            ast.Stmt.stmt_when as when_stmt:
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    let branch = read(when_stmt.branches.data + i)
                    match branch.binding_name:
                        Option.some as binding:
                            a.locals.set(binding.value, true)
                        Option.none:
                            pass
                    var j: ptr_uint = 0
                    while j < branch.body.len:
                        collect_local_names(a, branch.body.data + j)
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    collect_local_names(a, ptr[ast.Stmt]<-when_stmt.else_body)
            ast.Stmt.stmt_parallel_block as parallel_stmt:
                var i: ptr_uint = 0
                while i < parallel_stmt.bodies.len:
                    collect_local_names(a, parallel_stmt.bodies.data + i)
                    i += 1
            ast.Stmt.stmt_error_block as error_stmt:
                collect_local_names(a, error_stmt.body)
            _:
                pass


function resolved_type_of(a: ref[Analyst], ep: ptr[ast.Expr]) -> Option[types.Type]:
    let key = unsafe: reinterpret[ptr_uint](ep)
    let tp = a.analysis.resolved_expr_types.get(key) else:
        return Option[types.Type].none
    let ty = unsafe: read(tp)
    if types.is_error(ty):
        return Option[types.Type].none
    return Option[types.Type].some(value = ty)


function type_is_str(ty: types.Type) -> bool:
    match ty:
        types.Type.ty_str:
            return true
        _:
            return false


function expr_is_str_like(a: ref[Analyst], ep: ptr[ast.Expr]) -> bool:
    match resolved_type_of(a, ep):
        Option.some as recorded:
            return type_is_str(recorded.value)
        Option.none:
            pass
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return a.str_like.contains(id.name)
            ast.Expr.expr_string_literal:
                return true
            ast.Expr.expr_format_string:
                return true
            ast.Expr.expr_index_access as ix:
                return expr_is_range(ix.index) and expr_is_str_like(a, ix.receiver)
            ast.Expr.expr_unsafe as unsafe_expr:
                return expr_is_str_like(a, unsafe_expr.expression)
            _:
                return false


function find_module_analysis(a: ref[Analyst], module_name: str) -> Option[analyzer.Analysis]:
    var i: ptr_uint = 0
    while i < a.analyses.len:
        let analysis = unsafe: read(a.analyses.data + i)
        if analysis.module_name == module_name:
            return Option[analyzer.Analysis].some(value = analysis)
        i += 1
    return Option[analyzer.Analysis].none


function find_foreign_decl_in(analysis: analyzer.Analysis, name: str) -> Option[ast.Decl]:
    var i: ptr_uint = 0
    let decls = analysis.source_file.declarations
    while i < decls.len:
        let d = unsafe: read(decls.data + i)
        match d:
            ast.Decl.decl_foreign_function as ff:
                if ff.name == name:
                    return Option[ast.Decl].some(value = d)
            _:
                pass
        i += 1
    return Option[ast.Decl].none


function has_ordinary_function_in(analysis: analyzer.Analysis, name: str) -> bool:
    var i: ptr_uint = 0
    let decls = analysis.source_file.declarations
    while i < decls.len:
        let d = unsafe: read(decls.data + i)
        match d:
            ast.Decl.decl_function as fun:
                if fun.name == name:
                    return true
            _:
                pass
        i += 1
    return false


function find_param_index(params: span[ast.ForeignParam], name: str) -> ptr_uint:
    var i: ptr_uint = 0
    while i < params.len:
        if unsafe: read(params.data + i).name == name:
            return i
        i += 1
    return params.len


function expr_is_range(ep: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_range:
                return true
            _:
                return false


function member_is_str_len(a: ref[Analyst], receiver: ptr[ast.Expr], member_name: str) -> bool:
    if member_name != "len":
        return false
    return expr_is_str_like(a, receiver)


function scan_foreign_args(
    a: ref[Analyst],
    params: span[ast.ForeignParam],
    variadic: bool,
    args: span[ast.Argument],
    return_ok: bool,
) -> ulong:
    var positional: ptr_uint = 0
    var i: ptr_uint = 0
    while i < args.len:
        let arg = unsafe: read(args.data + i)
        let mask = expr_mask(a, arg.arg_value)
        var param_index = positional
        match arg.arg_name:
            Option.some as named:
                param_index = find_param_index(params, named.value)
            Option.none:
                positional += 1
        var borrowed_ok = false
        if return_ok and param_index < params.len:
            let param = unsafe: read(params.data + param_index)
            let mode_ok = (
                param.param_mode == ast.ForeignParamMode.fmode_plain
                or param.param_mode == ast.ForeignParamMode.fmode_in
            )
            let type_ok = is_str_type_ref(ptr_of(param.param_type))
            borrowed_ok = mode_ok and type_ok
        if not borrowed_ok:
            if param_index >= params.len and not variadic:
                mark_retained(a, mask)
            else:
                mark_retained(a, mask)
        i += 1
    return 0ul


function scan_builtin_call(
    a: ref[Analyst],
    name: str,
    args: span[ast.Argument],
) -> Option[ulong]:
    if (
        name == "fatal" or name == "assert" or name == "expect"
        or name == "expect_eq" or name == "expect_ne"
    ):
        var i: ptr_uint = 0
        while i < args.len:
            let _m = expr_mask(a, unsafe: read(args.data + i).arg_value)
            i += 1
        return Option[ulong].some(value = 0ul)
    if name == "move_value":
        if args.len == 1:
            return Option[ulong].some(value = expr_mask(a, unsafe: read(args.data + 0).arg_value))
        return Option[ulong].some(value = 0ul)
    if name == "str":
        var combined: ulong = 0ul
        var i: ptr_uint = 0
        while i < args.len:
            combined = combined | expr_mask(a, unsafe: read(args.data + i).arg_value)
            i += 1
        return Option[ulong].some(value = combined)
    if name == "ptr_of" or name == "ref_of" or name == "const_ptr_of":
        if args.len >= 1:
            let mask = expr_mask(a, unsafe: read(args.data + 0).arg_value)
            mark_retained(a, mask)
        return Option[ulong].some(value = 0ul)
    if name == "read":
        if args.len >= 1:
            let mask = expr_mask(a, unsafe: read(args.data + 0).arg_value)
            mark_retained(a, mask)
        return Option[ulong].some(value = 0ul)
    if (
        name == "zero" or name == "default" or name == "size_of" or name == "align_of"
        or name == "offset_of" or name == "has_attribute" or name == "field_of"
        or name == "callable_of" or name == "attribute_of" or name == "fields_of"
        or name == "members_of" or name == "attributes_of"
    ):
        var i: ptr_uint = 0
        while i < args.len:
            let _m = expr_mask(a, unsafe: read(args.data + i).arg_value)
            i += 1
        return Option[ulong].some(value = 0ul)
    if (
        name == "adapt" or name == "reinterpret" or name == "hash"
        or name == "equal" or name == "order" or name == "get"
    ):
        var i: ptr_uint = 0
        while i < args.len:
            mark_retained(a, expr_mask(a, unsafe: read(args.data + i).arg_value))
            i += 1
        return Option[ulong].some(value = 0ul)
    return Option[ulong].none


function scan_imported_call(
    a: ref[Analyst],
    target_module: str,
    member: str,
    args: span[ast.Argument],
) -> ulong:
    match find_module_analysis(a, target_module):
        Option.some as imported:
            match find_foreign_decl_in(imported.value, member):
                Option.some as decl:
                    match decl.value:
                        ast.Decl.decl_foreign_function as ff:
                            let return_ok = is_scalar_or_void_type_ref(ff.return_type)
                            return scan_foreign_args(a, ff.foreign_params, ff.variadic, args, return_ok)
                        _:
                            pass
                Option.none:
                    pass
        Option.none:
            pass
    # Ordinary imported functions, methods, constructors and unknown targets are
    # conservatively retaining for every tainted argument.
    var i: ptr_uint = 0
    while i < args.len:
        mark_retained(a, expr_mask(a, unsafe: read(args.data + i).arg_value))
        i += 1
    return 0ul


function scan_call_expr(a: ref[Analyst], ep: ptr[ast.Expr]) -> ulong:
    unsafe:
        match read(ep):
            ast.Expr.expr_call as call:
                return scan_call(a, call.callee, call.args)
            _:
                return 0ul


function scan_call(
    a: ref[Analyst],
    callee: ptr[ast.Expr],
    args: span[ast.Argument],
) -> ulong:
    unsafe:
        match read(callee):
            ast.Expr.expr_identifier as id:
                match scan_builtin_call(a, id.name, args):
                    Option.some as builtin_result:
                        return builtin_result.value
                    Option.none:
                        pass
                match find_foreign_decl_in(a.analysis, id.name):
                    Option.some as decl:
                        match decl.value:
                            ast.Decl.decl_foreign_function as ff:
                                let return_ok = is_scalar_or_void_type_ref(ff.return_type)
                                return scan_foreign_args(
                                    a, ff.foreign_params, ff.variadic, args, return_ok
                                )
                            _:
                                pass
                    Option.none:
                        pass
                # A local/module callable (proc/fn) or unknown identifier is an
                # indirect/unknown call: conservative.
                if (
                    a.locals.contains(id.name)
                    or a.taint.contains(id.name)
                    or not has_ordinary_function_in(a.analysis, id.name)
                ):
                    var i: ptr_uint = 0
                    while i < args.len:
                        mark_retained(a, expr_mask(a, read(args.data + i).arg_value))
                        i += 1
                    return 0ul
                # Direct ordinary Milk Tea function call: retaining for any
                # tainted argument (unless analysis worked out a leaf callee,
                # which this call is not because it is itself a call).
                var i2: ptr_uint = 0
                while i2 < args.len:
                    mark_retained(a, expr_mask(a, read(args.data + i2).arg_value))
                    i2 += 1
                return 0ul
            ast.Expr.expr_member_access as ma:
                var receiver_mask = expr_mask(a, ma.receiver)
                match read(ma.receiver):
                    ast.Expr.expr_identifier as recv_id:
                        let mod_ptr = a.analysis.imports.get(recv_id.name)
                        if mod_ptr != null and not a.locals.contains(recv_id.name) and not a.taint.contains(
                            recv_id.name
                        ):
                            return scan_imported_call(a, read(mod_ptr), ma.member_name, args)
                    _:
                        pass
                # Method call on a value receiver: conservatively retaining for
                # tainted receiver/arguments.
                mark_retained(a, receiver_mask)
                var i: ptr_uint = 0
                while i < args.len:
                    mark_retained(a, expr_mask(a, read(args.data + i).arg_value))
                    i += 1
                return 0ul
            ast.Expr.expr_specialization as spec:
                let _callee_mask = expr_mask(a, spec.callee)
                var i: ptr_uint = 0
                while i < args.len:
                    mark_retained(a, expr_mask(a, read(args.data + i).arg_value))
                    i += 1
                return 0ul
            _:
                let callee_mask = expr_mask(a, callee)
                mark_retained(a, callee_mask)
                var i: ptr_uint = 0
                while i < args.len:
                    mark_retained(a, expr_mask(a, read(args.data + i).arg_value))
                    i += 1
                return 0ul


function scan_format_string(a: ref[Analyst], parts: span[ast.FormatStringPart]) -> ulong:
    var i: ptr_uint = 0
    while i < parts.len:
        match unsafe: read(parts.data + i):
            ast.FormatStringPart.fmt_expr as part:
                let _mask = expr_mask(a, part.expression)
            _:
                pass
        i += 1
    return 0ul


function scan_member(a: ref[Analyst], receiver: ptr[ast.Expr], member_name: str) -> ulong:
    let receiver_mask = expr_mask(a, receiver)
    if receiver_mask == 0ul:
        return 0ul
    if member_is_str_len(a, receiver, member_name):
        return 0ul
    return receiver_mask


function scan_index(a: ref[Analyst], receiver: ptr[ast.Expr], index: ptr[ast.Expr]) -> ulong:
    let receiver_mask = expr_mask(a, receiver)
    let _index_mask = expr_mask(a, index)
    if receiver_mask == 0ul:
        return 0ul
    if expr_is_str_like(a, receiver):
        if expr_is_range(index):
            return receiver_mask
        return 0ul
    return receiver_mask


function scan_binary(a: ref[Analyst], left: ptr[ast.Expr], right: ptr[ast.Expr]) -> ulong:
    let _left = expr_mask(a, left)
    let _right = expr_mask(a, right)
    # str comparisons read their operands; str `+` copies into a fresh buffer.
    # No binary operator returns an alias of a `str` operand.
    return 0ul


function scan_unary(a: ref[Analyst], operator: str, operand: ptr[ast.Expr]) -> ulong:
    let mask = expr_mask(a, operand)
    if operator == "not":
        return 0ul
    if operator == "-":
        return 0ul
    return mask


function scan_call_like(a: ref[Analyst], ep: ptr[ast.Expr]) -> ulong:
    unsafe:
        match read(ep):
            ast.Expr.expr_call as call:
                return scan_call(a, call.callee, call.args)
            _:
                return 0ul


public function expr_mask(a: ref[Analyst], ep: ptr[ast.Expr]) -> ulong:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return taint_for(a, id.name)
            ast.Expr.expr_format_string as fmt:
                return scan_format_string(a, fmt.parts)
            ast.Expr.expr_binary_op as bin:
                return scan_binary(a, bin.left, bin.right)
            ast.Expr.expr_unary_op as un:
                return scan_unary(a, un.operator, un.operand)
            ast.Expr.expr_member_access as ma:
                return scan_member(a, ma.receiver, ma.member_name)
            ast.Expr.expr_index_access as ix:
                return scan_index(a, ix.receiver, ix.index)
            ast.Expr.expr_call:
                return scan_call_like(a, ep)
            ast.Expr.expr_specialization as spec:
                let _m = expr_mask(a, spec.callee)
                return 0ul
            ast.Expr.expr_if as cond:
                let _c = expr_mask(a, cond.condition)
                return expr_mask(a, cond.then_expr) | expr_mask(a, cond.else_expr)
            ast.Expr.expr_match as match_expr:
                let _scrut = expr_mask(a, match_expr.scrutinee)
                var combined: ulong = 0ul
                var i: ptr_uint = 0
                while i < match_expr.arms.len:
                    let arm = read(match_expr.arms.data + i)
                    combined = combined | expr_mask(a, arm.value)
                    i += 1
                return combined
            ast.Expr.expr_proc:
                a.all_retained = true
                return 0ul
            ast.Expr.expr_await as awaited:
                a.all_retained = true
                let _m = expr_mask(a, awaited.expression)
                return 0ul
            ast.Expr.expr_detach as detached:
                a.all_retained = true
                let _m = expr_mask(a, detached.expression)
                return 0ul
            ast.Expr.expr_expression_list as list:
                var combined: ulong = 0ul
                var i: ptr_uint = 0
                while i < list.elements.len:
                    combined = combined | expr_mask(a, list.elements.data + i)
                    i += 1
                return combined
            ast.Expr.expr_named as named:
                return expr_mask(a, named.value)
            ast.Expr.expr_range as range:
                let _s = expr_mask(a, range.start_expr)
                let _e = expr_mask(a, range.end_expr)
                return 0ul
            ast.Expr.expr_prefix_cast as cast:
                return expr_mask(a, cast.expression)
            ast.Expr.expr_unsafe as unsafe_expr:
                return expr_mask(a, unsafe_expr.expression)
            _:
                return 0ul


function root_local_name(a: ref[Analyst], ep: ptr[ast.Expr]) -> Option[str]:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                if a.locals.contains(id.name):
                    return Option[str].some(value = id.name)
                return Option[str].none
            ast.Expr.expr_member_access as ma:
                return root_local_name(a, ma.receiver)
            ast.Expr.expr_index_access as ix:
                return root_local_name(a, ix.receiver)
            _:
                return Option[str].none


function scan_assignment(a: ref[Analyst], target: ptr[ast.Expr], value: ptr[ast.Expr]) -> void:
    let value_mask = expr_mask(a, value)
    match root_local_name(a, target):
        Option.some as local_name:
            let _target_mask = expr_mask(a, target)
            merge_taint(a, local_name.value, value_mask)
        Option.none:
            let target_mask = expr_mask(a, target)
            mark_retained(a, value_mask | target_mask)


function scan_local_stmt(a: ref[Analyst], loc: ast.Stmt) -> void:
    unsafe:
        match loc:
            ast.Stmt.stmt_local as local:
                var mask: ulong = 0ul
                if local.value != null:
                    let init = ptr[ast.Expr]<-local.value
                    mask = expr_mask(a, init)
                    if mask != 0ul and expr_is_str_like(a, init):
                        var name_opt = local.name
                        if name_opt.len > 0 and name_opt != "_":
                            a.str_like.set(name_opt, true)
                        match local.destructure_bindings:
                            Option.some as names:
                                var i: ptr_uint = 0
                                while i < names.value.len:
                                    let name = read(names.value.data + i)
                                    if name.len > 0 and name != "_":
                                        a.str_like.set(name, true)
                                    i += 1
                            Option.none:
                                pass
                match local.destructure_bindings:
                    Option.some as names:
                        var i: ptr_uint = 0
                        while i < names.value.len:
                            merge_taint(a, read(names.value.data + i), mask)
                            i += 1
                    Option.none:
                        merge_taint(a, local.name, mask)
                if local.else_body != null:
                    scan_stmt(a, ptr[ast.Stmt]<-local.else_body)
            _:
                pass


function scan_if_stmt(a: ref[Analyst], stmt: ast.Stmt) -> void:
    unsafe:
        match stmt:
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    let branch = read(branch_stmt.branches.data + i)
                    let _c = expr_mask(a, branch.condition)
                    scan_stmt(a, branch.body)
                    i += 1
                if branch_stmt.else_body != null:
                    scan_stmt(a, ptr[ast.Stmt]<-branch_stmt.else_body)
            _:
                pass


function scan_while_stmt(a: ref[Analyst], stmt: ast.Stmt) -> void:
    unsafe:
        match stmt:
            ast.Stmt.stmt_while as while_stmt:
                let _c = expr_mask(a, while_stmt.condition)
                if while_stmt.body != null:
                    scan_stmt(a, ptr[ast.Stmt]<-while_stmt.body)
            _:
                pass


function scan_for_stmt(a: ref[Analyst], stmt: ast.Stmt) -> void:
    unsafe:
        match stmt:
            ast.Stmt.stmt_for as for_stmt:
                if for_stmt.threaded or for_stmt.is_inline:
                    a.all_retained = true
                var i: ptr_uint = 0
                while i < for_stmt.iterables.len:
                    mark_retained(a, expr_mask(a, for_stmt.iterables.data + i))
                    i += 1
                i = 0
                while i < for_stmt.bindings.len:
                    merge_taint(a, read(for_stmt.bindings.data + i).name, 0ul)
                    i += 1
                if for_stmt.body != null:
                    scan_stmt(a, ptr[ast.Stmt]<-for_stmt.body)
            _:
                pass


function scan_match_stmt(a: ref[Analyst], stmt: ast.Stmt) -> void:
    unsafe:
        match stmt:
            ast.Stmt.stmt_match as match_stmt:
                let scrut_mask = expr_mask(a, match_stmt.scrutinee)
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    match arm.binding_name:
                        Option.some as binding:
                            merge_taint(a, binding.value, scrut_mask)
                        Option.none:
                            pass
                    if arm.body != null:
                        scan_stmt(a, ptr[ast.Stmt]<-arm.body)
                    i += 1
            _:
                pass


function scan_defer_stmt(a: ref[Analyst], stmt: ast.Stmt) -> void:
    unsafe:
        match stmt:
            ast.Stmt.stmt_defer as defer_stmt:
                if defer_stmt.expression != null:
                    let _m = expr_mask(a, ptr[ast.Expr]<-defer_stmt.expression)
                if defer_stmt.body != null:
                    scan_stmt(a, ptr[ast.Stmt]<-defer_stmt.body)
            _:
                pass


function scan_when_stmt(a: ref[Analyst], stmt: ast.Stmt) -> void:
    unsafe:
        match stmt:
            ast.Stmt.stmt_when as when_stmt:
                let _d = expr_mask(a, when_stmt.discriminant)
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    let branch = read(when_stmt.branches.data + i)
                    match branch.binding_name:
                        Option.some as binding:
                            merge_taint(a, binding.value, 0ul)
                        Option.none:
                            pass
                    var j: ptr_uint = 0
                    while j < branch.body.len:
                        scan_stmt(a, branch.body.data + j)
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    scan_stmt(a, ptr[ast.Stmt]<-when_stmt.else_body)
            _:
                pass


function scan_stmt(a: ref[Analyst], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    scan_stmt(a, block.statements.data + i)
                    i += 1
            ast.Stmt.stmt_local:
                scan_local_stmt(a, read(sp))
            ast.Stmt.stmt_assignment as assignment:
                scan_assignment(a, assignment.target, assignment.value)
            ast.Stmt.stmt_if:
                scan_if_stmt(a, read(sp))
            ast.Stmt.stmt_while:
                scan_while_stmt(a, read(sp))
            ast.Stmt.stmt_for:
                scan_for_stmt(a, read(sp))
            ast.Stmt.stmt_match:
                scan_match_stmt(a, read(sp))
            ast.Stmt.stmt_ret as return_stmt:
                if return_stmt.value != null:
                    mark_retained(a, expr_mask(a, ptr[ast.Expr]<-return_stmt.value))
            ast.Stmt.stmt_defer:
                scan_defer_stmt(a, read(sp))
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    scan_stmt(a, ptr[ast.Stmt]<-unsafe_stmt.body)
            ast.Stmt.stmt_expression as expression:
                let _m = expr_mask(a, expression.expression)
            ast.Stmt.stmt_static_assert as assertion:
                let _c = expr_mask(a, assertion.condition)
            ast.Stmt.stmt_when:
                scan_when_stmt(a, read(sp))
            ast.Stmt.stmt_parallel_block:
                a.all_retained = true
            ast.Stmt.stmt_gather as gather_stmt:
                var i: ptr_uint = 0
                while i < gather_stmt.handles.len:
                    mark_retained(a, expr_mask(a, gather_stmt.handles.data + i))
                    i += 1
            ast.Stmt.stmt_emit:
                a.all_retained = true
            ast.Stmt.stmt_error_block as error_stmt:
                scan_stmt(a, error_stmt.body)
            _:
                pass


function analyze_function(
    analysis: analyzer.Analysis,
    analyses: span[analyzer.Analysis],
    fun_name: str,
    params: span[ast.Param],
    body: ptr[ast.Stmt],
) -> ulong:
    if params.len > 62:
        return 0ul
    var param_mask: ulong = 0ul
    var i: ptr_uint = 0
    while i < params.len:
        let param = unsafe: read(params.data + i)
        if is_str_type_ref(ptr_of(param.param_type)):
            param_mask = param_mask | (1ul << i)
        i += 1
    if param_mask == 0ul:
        return 0ul
    var a = Analyst(
        analysis = analysis,
        analyses = analyses,
        locals = map_mod.Map[str, bool].create(),
        str_like = map_mod.Map[str, bool].create(),
        taint = map_mod.Map[str, ulong].create(),
        retained = 0ul,
        all_retained = false,
        changed = false,
        iteration_limit_hit = false,
        param_mask = param_mask,
    )
    defer:
        a.locals.release()
        a.str_like.release()
        a.taint.release()
    i = 0
    while i < params.len:
        let param = unsafe: read(params.data + i)
        if param.name.len > 0 and param.name != "_":
            a.locals.set(param.name, true)
        if is_str_type_ref(ptr_of(param.param_type)):
            a.taint.set(param.name, 1ul << i)
            a.str_like.set(param.name, true)
        i += 1
    collect_local_names(ref_of(a), body)
    var pass_count: ptr_uint = 0
    var stable = false
    while pass_count < 16 and not stable:
        a.changed = false
        scan_stmt(ref_of(a), body)
        stable = not a.changed
        pass_count += 1
    if not stable:
        a.iteration_limit_hit = true
    if a.all_retained or a.iteration_limit_hit:
        return 0ul
    return param_mask & ~a.retained


## Compute non-retaining summaries for every full-source module analysis.
## `interface_modules` are module names whose bodies were loaded from `.mti`
## stubs (or otherwise unavailable) and therefore must not produce summaries.
public function compute_retention_table(
    analyses: span[analyzer.Analysis],
    interface_modules: span[str],
) -> RetentionTable:
    var masks = map_mod.Map[str, ulong].create()
    var mi: ptr_uint = 0
    while mi < analyses.len:
        let analysis = unsafe: read(analyses.data + mi)
        var is_interface = false
        var ii: ptr_uint = 0
        while ii < interface_modules.len:
            if unsafe: read(interface_modules.data + ii) == analysis.module_name:
                is_interface = true
                break
            ii += 1
        if not is_interface:
            var di: ptr_uint = 0
            let decls = analysis.source_file.declarations
            while di < decls.len:
                let d = unsafe: read(decls.data + di)
                match d:
                    ast.Decl.decl_function as fun:
                        if (
                            not fun.is_async
                            and fun.type_params.len == 0
                            and fun.body != null
                        ):
                            let summary = analyze_function(
                                analysis,
                                analyses,
                                fun.name,
                                fun.method_params,
                                unsafe: ptr[ast.Stmt]<-fun.body,
                            )
                            if summary != 0ul:
                                masks.set(
                                    naming.qualified_c_name(analysis.module_name, fun.name),
                                    summary,
                                )
                    _:
                        pass
                di += 1
        mi += 1
    return RetentionTable(masks = masks)


## True when `ep` (with optional `unsafe` wrappers stripped) is a format
## string with at least one interpolation.
function is_direct_dynamic_format_expr(ep: ptr[ast.Expr]) -> bool:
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
            ast.Expr.expr_unsafe as us:
                return is_direct_dynamic_format_expr(us.expression)
            _:
                return false


function expr_uses_direct_dynamic_format_call(ep: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_call as call:
                var i: ptr_uint = 0
                while i < call.args.len:
                    let arg = read(call.args.data + i)
                    if is_direct_dynamic_format_expr(arg.arg_value):
                        return true
                    if expr_uses_direct_dynamic_format_call(arg.arg_value):
                        return true
                    i += 1
                return expr_uses_direct_dynamic_format_call(call.callee)
            ast.Expr.expr_format_string as fs:
                var i: ptr_uint = 0
                while i < fs.parts.len:
                    match read(fs.parts.data + i):
                        ast.FormatStringPart.fmt_expr as part:
                            if expr_uses_direct_dynamic_format_call(part.expression):
                                return true
                        _:
                            pass
                    i += 1
                return false
            ast.Expr.expr_binary_op as bin:
                return expr_uses_direct_dynamic_format_call(bin.left) or expr_uses_direct_dynamic_format_call(bin.right)
            ast.Expr.expr_unary_op as un:
                return expr_uses_direct_dynamic_format_call(un.operand)
            ast.Expr.expr_member_access as ma:
                return expr_uses_direct_dynamic_format_call(ma.receiver)
            ast.Expr.expr_index_access as ix:
                return expr_uses_direct_dynamic_format_call(ix.receiver) or expr_uses_direct_dynamic_format_call(ix.index)
            ast.Expr.expr_specialization as spec:
                return expr_uses_direct_dynamic_format_call(spec.callee)
            ast.Expr.expr_if as cond:
                return (
                    expr_uses_direct_dynamic_format_call(cond.condition)
                    or expr_uses_direct_dynamic_format_call(cond.then_expr)
                    or expr_uses_direct_dynamic_format_call(cond.else_expr)
                )
            ast.Expr.expr_match as match_expr:
                if expr_uses_direct_dynamic_format_call(match_expr.scrutinee):
                    return true
                var i: ptr_uint = 0
                while i < match_expr.arms.len:
                    if expr_uses_direct_dynamic_format_call(read(match_expr.arms.data + i).value):
                        return true
                    i += 1
                return false
            ast.Expr.expr_proc as pr:
                return stmt_uses_direct_dynamic_format_call(pr.body)
            ast.Expr.expr_await as aw:
                return expr_uses_direct_dynamic_format_call(aw.expression)
            ast.Expr.expr_detach as det:
                return expr_uses_direct_dynamic_format_call(det.expression)
            ast.Expr.expr_expression_list as list:
                var i: ptr_uint = 0
                while i < list.elements.len:
                    if expr_uses_direct_dynamic_format_call(list.elements.data + i):
                        return true
                    i += 1
                return false
            ast.Expr.expr_named as named:
                return expr_uses_direct_dynamic_format_call(named.value)
            ast.Expr.expr_range as range:
                return expr_uses_direct_dynamic_format_call(range.start_expr) or expr_uses_direct_dynamic_format_call(range.end_expr)
            ast.Expr.expr_prefix_cast as cast:
                return expr_uses_direct_dynamic_format_call(cast.expression)
            ast.Expr.expr_unsafe as us:
                return expr_uses_direct_dynamic_format_call(us.expression)
            _:
                return false


function stmt_uses_direct_dynamic_format_call(sp: ptr[ast.Stmt]) -> bool:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as block:
                var i: ptr_uint = 0
                while i < block.statements.len:
                    if stmt_uses_direct_dynamic_format_call(block.statements.data + i):
                        return true
                    i += 1
                return false
            ast.Stmt.stmt_local as loc:
                if loc.value != null and expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-loc.value):
                    return true
                if loc.else_body != null and stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-loc.else_body):
                    return true
                return false
            ast.Stmt.stmt_assignment as asg:
                return expr_uses_direct_dynamic_format_call(asg.target) or expr_uses_direct_dynamic_format_call(asg.value)
            ast.Stmt.stmt_if as branch_stmt:
                var i: ptr_uint = 0
                while i < branch_stmt.branches.len:
                    let branch = read(branch_stmt.branches.data + i)
                    if expr_uses_direct_dynamic_format_call(branch.condition):
                        return true
                    if stmt_uses_direct_dynamic_format_call(branch.body):
                        return true
                    i += 1
                if branch_stmt.else_body != null:
                    return stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-branch_stmt.else_body)
                return false
            ast.Stmt.stmt_while as while_stmt:
                if expr_uses_direct_dynamic_format_call(while_stmt.condition):
                    return true
                if while_stmt.body != null:
                    return stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-while_stmt.body)
                return false
            ast.Stmt.stmt_for as for_stmt:
                var i: ptr_uint = 0
                while i < for_stmt.iterables.len:
                    if expr_uses_direct_dynamic_format_call(for_stmt.iterables.data + i):
                        return true
                    i += 1
                if for_stmt.body != null:
                    return stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-for_stmt.body)
                return false
            ast.Stmt.stmt_match as match_stmt:
                if expr_uses_direct_dynamic_format_call(match_stmt.scrutinee):
                    return true
                var i: ptr_uint = 0
                while i < match_stmt.arms.len:
                    let arm = read(match_stmt.arms.data + i)
                    if arm.pattern != null and expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-arm.pattern):
                        return true
                    if arm.body != null and stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-arm.body):
                        return true
                    i += 1
                return false
            ast.Stmt.stmt_ret as ret:
                if ret.value != null:
                    return expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-ret.value)
                return false
            ast.Stmt.stmt_defer as defer_stmt:
                if (
                    defer_stmt.expression != null
                    and expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-defer_stmt.expression)
                ):
                    return true
                if defer_stmt.body != null:
                    return stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-defer_stmt.body)
                return false
            ast.Stmt.stmt_unsafe as unsafe_stmt:
                if unsafe_stmt.body != null:
                    return stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-unsafe_stmt.body)
                return false
            ast.Stmt.stmt_expression as expression:
                return expr_uses_direct_dynamic_format_call(expression.expression)
            ast.Stmt.stmt_static_assert as assertion:
                if expr_uses_direct_dynamic_format_call(assertion.condition):
                    return true
                if assertion.message != null:
                    return expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-assertion.message)
                return false
            ast.Stmt.stmt_when as when_stmt:
                if expr_uses_direct_dynamic_format_call(when_stmt.discriminant):
                    return true
                var i: ptr_uint = 0
                while i < when_stmt.branches.len:
                    let branch = read(when_stmt.branches.data + i)
                    if expr_uses_direct_dynamic_format_call(branch.pattern):
                        return true
                    var j: ptr_uint = 0
                    while j < branch.body.len:
                        if stmt_uses_direct_dynamic_format_call(branch.body.data + j):
                            return true
                        j += 1
                    i += 1
                if when_stmt.else_body != null:
                    return stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-when_stmt.else_body)
                return false
            ast.Stmt.stmt_parallel_block as parallel_stmt:
                var i: ptr_uint = 0
                while i < parallel_stmt.bodies.len:
                    if stmt_uses_direct_dynamic_format_call(parallel_stmt.bodies.data + i):
                        return true
                    i += 1
                return false
            ast.Stmt.stmt_gather as gather_stmt:
                var i: ptr_uint = 0
                while i < gather_stmt.handles.len:
                    if expr_uses_direct_dynamic_format_call(gather_stmt.handles.data + i):
                        return true
                    i += 1
                return false
            ast.Stmt.stmt_emit as emit_stmt:
                if emit_stmt.declaration != null:
                    return decl_uses_direct_dynamic_format_call(ptr[ast.Decl]<-emit_stmt.declaration)
                return false
            ast.Stmt.stmt_error_block as error_stmt:
                return stmt_uses_direct_dynamic_format_call(error_stmt.body)
            _:
                return false


function decl_uses_direct_dynamic_format_call(dp: ptr[ast.Decl]) -> bool:
    unsafe:
        match read(dp):
            ast.Decl.decl_function as fun:
                if fun.body != null and stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-fun.body):
                    return true
                var i: ptr_uint = 0
                while i < fun.method_params.len:
                    let p = read(fun.method_params.data + i)
                    if p.default_value != null and expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-p.default_value):
                        return true
                    i += 1
                return false
            ast.Decl.decl_const as c:
                if c.value != null and expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-c.value):
                    return true
                if c.block_body != null:
                    return stmt_uses_direct_dynamic_format_call(ptr[ast.Stmt]<-c.block_body)
                return false
            ast.Decl.decl_var as v:
                if v.value != null:
                    return expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-v.value)
                return false
            ast.Decl.decl_struct as st:
                var i: ptr_uint = 0
                while i < st.nested_types.len:
                    if decl_uses_direct_dynamic_format_call(st.nested_types.data + i):
                        return true
                    i += 1
                return false
            ast.Decl.decl_extending_block as ext:
                var i: ptr_uint = 0
                while i < ext.methods.len:
                    let m = read(ext.methods.data + i)
                    if stmt_uses_direct_dynamic_format_call(m.body):
                        return true
                    var pi: ptr_uint = 0
                    while pi < m.method_params.len:
                        let p = read(m.method_params.data + pi)
                        if (
                            p.default_value != null
                            and expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-p.default_value)
                        ):
                            return true
                        pi += 1
                    i += 1
                return false
            ast.Decl.decl_when as w:
                if expr_uses_direct_dynamic_format_call(w.discriminant):
                    return true
                var i: ptr_uint = 0
                while i < w.branches.len:
                    let branch = read(w.branches.data + i)
                    if expr_uses_direct_dynamic_format_call(branch.pattern):
                        return true
                    var j: ptr_uint = 0
                    while j < branch.body.len:
                        if decl_uses_direct_dynamic_format_call(branch.body.data + j):
                            return true
                        j += 1
                    i += 1
                var j: ptr_uint = 0
                while j < w.else_body.len:
                    if decl_uses_direct_dynamic_format_call(w.else_body.data + j):
                        return true
                    j += 1
                return false
            ast.Decl.decl_static_assert as assertion:
                if expr_uses_direct_dynamic_format_call(assertion.condition):
                    return true
                if assertion.message != null:
                    return expr_uses_direct_dynamic_format_call(ptr[ast.Expr]<-assertion.message)
                return false
            _:
                return false


## True when this module contains a call whose direct argument is a dynamic
## formatted string.  Such a call can consult a cross-module non-retaining
## summary, so the unit cache key pins its direct dependency source hashes.
public function analysis_uses_direct_dynamic_format_arg(analysis: analyzer.Analysis) -> bool:
    let decls = analysis.source_file.declarations
    var i: ptr_uint = 0
    while i < decls.len:
        var hit = false
        unsafe:
            hit = decl_uses_direct_dynamic_format_call(decls.data + i)
        if hit:
            return true
        i += 1
    return false
