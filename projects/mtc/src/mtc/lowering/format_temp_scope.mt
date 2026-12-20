## Statement-scoped marks for the compiler-temporary formatted-string arena.
##
## The arena is reset at the end of a simple statement that allocated a proven
## dead formatted-string temporary.  Nested statements and reentrant calls use
## their own stack-disciplined marks, so an outer temporary stays live until the
## outer statement finishes.

import std.vec as vec

import mtc.ir as ir
import mtc.parser.ast as ast
import mtc.semantic.types as types
import mtc.lowering.lowering as lowering


public function expr_has_early_exit(ep: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_unary_op as un:
                if un.operator == "?":
                    return true
                return expr_has_early_exit(un.operand)
            ast.Expr.expr_binary_op as bin:
                return expr_has_early_exit(bin.left) or expr_has_early_exit(bin.right)
            ast.Expr.expr_format_string as fmt:
                var i: ptr_uint = 0
                while i < fmt.parts.len:
                    match read(fmt.parts.data + i):
                        ast.FormatStringPart.fmt_expr as part:
                            if expr_has_early_exit(part.expression):
                                return true
                        _:
                            pass
                    i += 1
                return false
            ast.Expr.expr_member_access as ma:
                return expr_has_early_exit(ma.receiver)
            ast.Expr.expr_call as call:
                if expr_has_early_exit(call.callee):
                    return true
                var i: ptr_uint = 0
                while i < call.args.len:
                    if expr_has_early_exit(read(call.args.data + i).arg_value):
                        return true
                    i += 1
                return false
            ast.Expr.expr_index_access as ix:
                return expr_has_early_exit(ix.receiver) or expr_has_early_exit(ix.index)
            ast.Expr.expr_specialization as spec:
                return expr_has_early_exit(spec.callee)
            ast.Expr.expr_if as cond:
                return (
                    expr_has_early_exit(cond.condition)
                    or expr_has_early_exit(cond.then_expr)
                    or expr_has_early_exit(cond.else_expr)
                )
            ast.Expr.expr_match as match_expr:
                if expr_has_early_exit(match_expr.scrutinee):
                    return true
                var i: ptr_uint = 0
                while i < match_expr.arms.len:
                    if expr_has_early_exit(read(match_expr.arms.data + i).value):
                        return true
                    i += 1
                return false
            ast.Expr.expr_proc:
                return true
            ast.Expr.expr_await:
                return true
            ast.Expr.expr_detach:
                return true
            ast.Expr.expr_expression_list as list:
                var i: ptr_uint = 0
                while i < list.elements.len:
                    if expr_has_early_exit(list.elements.data + i):
                        return true
                    i += 1
                return false
            ast.Expr.expr_named as named:
                return expr_has_early_exit(named.value)
            ast.Expr.expr_range as range:
                return expr_has_early_exit(range.start_expr) or expr_has_early_exit(range.end_expr)
            ast.Expr.expr_prefix_cast as cast:
                return expr_has_early_exit(cast.expression)
            ast.Expr.expr_unsafe as unsafe_expr:
                return expr_has_early_exit(unsafe_expr.expression)
            _:
                return false


## 0 = do not scope, 1 = append reset after the statement, 2 = reset before
## every return (after hoisting its value).
public function statement_wrap_kind(sp: ptr[ast.Stmt]) -> int:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_expression:
                return 1
            ast.Stmt.stmt_local as loc:
                if loc.else_body != null or loc.destructure_bindings.is_some():
                    return 0
                if loc.value != null and expr_has_early_exit(ptr[ast.Expr]<-loc.value):
                    return 0
                return 1
            ast.Stmt.stmt_assignment as asg:
                if expr_has_early_exit(asg.value) or expr_has_early_exit(asg.target):
                    return 0
                return 1
            ast.Stmt.stmt_ret as ret:
                if ret.value != null and expr_has_early_exit(ptr[ast.Expr]<-ret.value):
                    return 0
                return 2
            _:
                return 0


function pointer_to_ptr_uint_ty() -> types.Type:
    return types.generic_type(
        name = "ptr",
        args = lowering.sp_type(types.primitive("ptr_uint")),
    )


function ptr_uint_name(name: str) -> ptr[ir.Expr]:
    return lowering.alloc_expr(ir.Expr.expr_name(
        name = name,
        ty = types.primitive("ptr_uint"),
        pointer = Option[bool].some(value = false),
    ))


function zero_ptr_uint() -> ptr[ir.Expr]:
    return lowering.alloc_expr(ir.Expr.expr_integer_literal(
        value = 0,
        ty = types.primitive("ptr_uint"),
    ))


function compiler_temp_reset_stmt(
    ctx: ref[lowering.LoweringContext],
    block: str,
    offset: str,
    token: str,
) -> ir.Stmt:
    var args = vec.Vec[ir.Expr].create()
    unsafe:
        args.push(read(ptr_uint_name(block)))
        args.push(read(ptr_uint_name(offset)))
        args.push(read(ptr_uint_name(token)))
    return ir.Stmt.stmt_expression(
        expression = lowering.alloc_expr(ir.Expr.expr_call(
            callee = "mt_compiler_temp_reset",
            arguments = args.as_span(),
            ty = types.primitive("void"),
        )),
        line = 0,
        source_path = "",
    )


function insert_mark_setup(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    base: ptr_uint,
    block: str,
    offset: str,
    token: str,
) -> void:
    let ptr_uint_ty = types.primitive("ptr_uint")
    let block_local = ir.Stmt.stmt_local(
        name = block,
        linkage_name = block,
        ty = ptr_uint_ty,
        value = zero_ptr_uint(),
        line = 0,
        source_path = "",
    )
    let off_local = ir.Stmt.stmt_local(
        name = offset,
        linkage_name = offset,
        ty = ptr_uint_ty,
        value = zero_ptr_uint(),
        line = 0,
        source_path = "",
    )
    let token_local = ir.Stmt.stmt_local(
        name = token,
        linkage_name = token,
        ty = ptr_uint_ty,
        value = zero_ptr_uint(),
        line = 0,
        source_path = "",
    )
    let addr_ty = pointer_to_ptr_uint_ty()
    let block_addr = lowering.alloc_expr(ir.Expr.expr_address_of(
        expression = ptr_uint_name(block),
        ty = addr_ty,
    ))
    let off_addr = lowering.alloc_expr(ir.Expr.expr_address_of(
        expression = ptr_uint_name(offset),
        ty = addr_ty,
    ))
    let token_addr = lowering.alloc_expr(ir.Expr.expr_address_of(
        expression = ptr_uint_name(token),
        ty = addr_ty,
    ))
    var call_args = vec.Vec[ir.Expr].create()
    unsafe:
        call_args.push(read(block_addr))
        call_args.push(read(off_addr))
        call_args.push(read(token_addr))
    let mark_call = ir.Stmt.stmt_expression(
        expression = lowering.alloc_expr(ir.Expr.expr_call(
            callee = "mt_compiler_temp_mark_state",
            arguments = call_args.as_span(),
            ty = types.primitive("void"),
        )),
        line = 0,
        source_path = "",
    )
    let _a = output.insert(base, block_local)
    let _b = output.insert(base + 1, off_local)
    let _c = output.insert(base + 2, token_local)
    let _d = output.insert(base + 3, mark_call)


function insert_resets_before_returns(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    base: ptr_uint,
    block: str,
    offset: str,
    token: str,
) -> void:
    var index = output.len()
    while index > base:
        index -= 1
        let stmt_ptr = output.get(index) else:
            break
        var stmt = unsafe: read(stmt_ptr)
        match stmt:
            ir.Stmt.stmt_return as ret:
                let reset = compiler_temp_reset_stmt(ctx, block, offset, token)
                if ret.value != null:
                    let value = ret.value else:
                        fatal(c"lowering: lost return value")
                    let value_ty = lowering.ir_expr_type(value)
                    if types.is_void(value_ty):
                        let eval_stmt = ir.Stmt.stmt_expression(
                            expression = value,
                            line = ret.line,
                            source_path = ret.source_path,
                        )
                        let void_ret = ir.Stmt.stmt_return(
                            value = null,
                            line = ret.line,
                            source_path = ret.source_path,
                        )
                        let _a = output.insert(index, eval_stmt)
                        let _b = output.insert(index + 1, reset)
                        let old_ptr = output.get(index + 2) else:
                            fatal(c"lowering: lost return statement")
                        unsafe: read(old_ptr) = void_ret
                    else:
                        var local_ty = ctx.current_fn_return_type
                        if types.is_void(local_ty) or types.is_error(local_ty):
                            local_ty = value_ty
                        let temp = lowering.fresh_c_temp_name(ctx, "ct_ret")
                        let local_stmt = ir.Stmt.stmt_local(
                            name = temp,
                            linkage_name = temp,
                            ty = local_ty,
                            value = value,
                            line = 0,
                            source_path = "",
                        )
                        let temp_ref = lowering.alloc_expr(ir.Expr.expr_name(
                            name = temp,
                            ty = local_ty,
                            pointer = Option[bool].some(value = false),
                        ))
                        let new_ret = ir.Stmt.stmt_return(
                            value = temp_ref,
                            line = ret.line,
                            source_path = ret.source_path,
                        )
                        let _a = output.insert(index, local_stmt)
                        let _b = output.insert(index + 1, reset)
                        let old_ptr = output.get(index + 2) else:
                            fatal(c"lowering: lost return statement")
                        unsafe: read(old_ptr) = new_ret
                else:
                    let _a = output.insert(index, reset)
            _:
                pass


## Wrap an already-emitted statement slice with a compiler-temporary mark and
## its matching reset.
public function wrap_statement(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    base: ptr_uint,
    kind: int,
) -> void:
    let block = lowering.fresh_c_temp_name(ctx, "ct_block")
    let offset = lowering.fresh_c_temp_name(ctx, "ct_off")
    let token = lowering.fresh_c_temp_name(ctx, "ct_token")
    if kind == 2:
        insert_resets_before_returns(ctx, output, base, block, offset, token)
    else:
        output.push(compiler_temp_reset_stmt(ctx, block, offset, token))
    insert_mark_setup(ctx, output, base, block, offset, token)
