## Compile-time inline control flow — `when`, inline for, and
## inline-for substitution and condition folding.  Extracted from
## lowering/lowering.mt.

import std.vec as vec
import std.map as map_mod

import mtc.ir as ir
import mtc.parser.ast as ast
import mtc.semantic.types as types

import mtc.lowering.async_cps as async_cps
import mtc.lowering.comptime as comptime
import mtc.lowering.comptime_types as comptime_types
import mtc.lowering.const_eval as const_eval
import mtc.lowering.control_flow as control_flow
import mtc.lowering.lowering as lowering
import mtc.lowering.utils as utils


## Lower a `when` statement: evaluate the discriminant at compile time,
## find the matching branch, and only emit that branch's body.
public function lower_when_stmt(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    discriminant: ptr[ast.Expr],
    branches: span[ast.WhenBranch],
    else_body: ptr[ast.Stmt]?,
) -> void:
    match const_eval.try_evaluate_const_expr(ctx, discriminant):
        Option.some as val:
            var i: ptr_uint = 0
            while i < branches.len:
                var br: ast.WhenBranch
                unsafe:
                    br = read(branches.data + i)
                match const_eval.try_evaluate_const_expr(ctx, br.pattern):
                    Option.some as pv:
                        if comptime.const_values_equal(val.value, pv.value):
                            lowering.lower_span_stmts(ctx, output, br.body)
                            return
                    Option.none:
                        pass
                i += 1
            let eb = else_body
            if eb != null:
                lowering.lower_block_stmts(ctx, output, eb)
        Option.none:
            pass


## Lower an `inline for` statement: evaluate the iterable at compile time and
## unroll the loop body once per element, binding the loop variable to each
## element in turn.  Mirrors Ruby's lower_inline_for_stmt.
public function lower_inline_for_stmt(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    bindings: span[ast.ForBinding],
    iterables: span[ast.Expr],
    body_ptr: ptr[ast.Stmt]?,
) -> void:
    if bindings.len != 1 or iterables.len != 1:
        return
    var binding_name: str
    unsafe:
        binding_name = read(bindings.data + 0).name

    var first_iterable: ast.Expr
    unsafe:
        first_iterable = read(iterables.data + 0)
    match comptime.comptime_iterable_elements(ctx, ptr_of(first_iterable)):
        Option.some as elements:
            var i: ptr_uint = 0
            while i < elements.value.len:
                let bp = body_ptr
                if bp != null:
                    var elem: comptime_types.ComptimeElement
                    unsafe:
                        elem = read(elements.value.data + i)
                    # For struct fields: check if the body is a type-guard pattern
                    # `if field.type != X: return false` and evaluate at comptime.
                    lower_inline_for_iteration(ctx, output, binding_name, elem, bp)
                i += 1
        Option.none:
            pass


## Lower one iteration of an inline for loop.  For struct fields, detect and
## handle `size_of(field.type)` and `field.type != X` patterns at comptime.
## For enum members and attributes, emit the body with a dummy binding.
function lower_inline_for_iteration(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    binding_name: str,
    elem: comptime_types.ComptimeElement,
    body_ptr: ptr[ast.Stmt],
) -> void:
    match elem:
        comptime_types.ComptimeElement.ce_struct_field as f:
            lower_inline_for_field_iter(
                ctx, output, binding_name, f.name, f.field_type, f.owner, f.owner_module, body_ptr
            )
        _:
            var iter_stmts = vec.Vec[ir.Stmt].create()
            let binding_c = utils.c_local_name(binding_name)
            # The host binds the loop variable as a compile-time constant
            # (`const_value` + `substitute_const_value`): no local is declared;
            # member reads (`.name`, `.value`) are substituted.
            ctx.locals.push(lowering.LocalBinding(
                name = binding_name,
                c_name = binding_c,
                ty = types.primitive("int"),
                pointer = Option[bool].some(value = false),
                reflection = Option[comptime_types.ComptimeElement].some(value = elem),
            ))
            ctx.reflection_depth += 1
            lowering.lower_block_stmts(ctx, ref_of(iter_stmts), body_ptr)
            ctx.reflection_depth -= 1
            ctx.locals.pop()
            if iter_stmts.len() > 0:
                output.push(ir.Stmt.stmt_block(body = iter_stmts.as_span()))


## Lower one inline for iteration over a struct field, handling size_of(field.type).
function lower_inline_for_field_iter(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    binding_name: str,
    field_name: str,
    field_ty: types.Type,
    owner: str,
    owner_module: str,
    body_ptr: ptr[ast.Stmt],
) -> void:
    let elem = comptime_types.ComptimeElement.ce_struct_field(
        name = field_name,
        field_type = field_ty,
        owner = owner,
        owner_module = owner_module,
    )
    var iter_stmts = vec.Vec[ir.Stmt].create()
    let binding_c = utils.c_local_name(binding_name)
    # The host binds the field handle as a compile-time constant and declares no
    # local; `field.type` / `field.name` reads are substituted, and a body that
    # folds away entirely contributes no block.
    ctx.locals.push(lowering.LocalBinding(
        name = binding_name,
        c_name = binding_c,
        ty = field_ty,
        pointer = Option[bool].some(value = false),
        reflection = Option[comptime_types.ComptimeElement].some(value = elem),
    ))
    ctx.reflection_depth += 1
    lower_inline_for_field_body(ctx, ref_of(iter_stmts), body_ptr)
    ctx.reflection_depth -= 1
    ctx.locals.pop()
    if iter_stmts.len() > 0:
        output.push(ir.Stmt.stmt_block(body = iter_stmts.as_span()))


function lower_inline_for_field_body(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    body: ptr[ast.Stmt],
) -> void:
    var processed = false
    unsafe:
        match read(body):
            ast.Stmt.stmt_block as blk:
                lower_inline_for_field_stmts(ctx, output, blk.statements)
                processed = true
            _:
                pass
    if not processed:
        lowering.lower_stmt(ctx, output, body)


function lower_inline_for_field_stmts(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    stmts: span[ast.Stmt],
) -> void:
    var i: ptr_uint = 0
    while i < stmts.len:
        unsafe:
            lower_inline_for_field_body(ctx, output, stmts.data + i)
        i += 1


## While lowering an inline for body, detect member access on the loop variable
## (`.value` for enum members, `.type` for struct fields) and substitute the
## comptime-known value.
public function inline_for_member_subst(
    ctx: ref[lowering.LoweringContext],
    receiver: ptr[ast.Expr],
    member: str,
) -> Option[ptr[ir.Expr]]:
    unsafe:
        match read(receiver):
            ast.Expr.expr_identifier as id:
                match comptime.reflection_binding(ctx, id.name):
                    Option.some as elem_val:
                        match elem_val.value:
                            comptime_types.ComptimeElement.ce_enum_member as m:
                                if member == "value":
                                    return Option[ptr[ir.Expr]].some(value = lowering.alloc_expr(ir.Expr.expr_integer_literal(
                                        value = m.member_value,
                                        ty = types.primitive("int"),
                                    )))
                                if member == "name":
                                    return Option[ptr[ir.Expr]].some(value = lowering.alloc_expr(ir.Expr.expr_string_literal(
                                        value = m.name,
                                        ty = types.Type.ty_str,
                                        cstring = false,
                                    )))
                            comptime_types.ComptimeElement.ce_struct_field as f:
                                if member == "type":
                                    lowering.fail_lowering_cstr(
                                        ctx,
                                        c"lowering: field.type is compile-time only",
                                    )
                                    return Option[ptr[ir.Expr]].some(value = lowering.poison_expr())
                                if member == "name":
                                    return Option[ptr[ir.Expr]].some(value = lowering.alloc_expr(ir.Expr.expr_string_literal(
                                        value = f.name,
                                        ty = types.Type.ty_str,
                                        cstring = false,
                                    )))
                            _:
                                pass
                    Option.none:
                        pass
            _:
                pass
    return Option[ptr[ir.Expr]].none


## Resolve `field.type` in type position inside an inline for body: when the
## current comptime element is a struct field and the binding name matches,
## return the field's concrete type.
public function inline_for_type_subst(ctx: ref[lowering.LoweringContext], binding_name: str) -> types.Type:
    match comptime.reflection_binding(ctx, binding_name):
        Option.some as elem_val:
            match elem_val.value:
                comptime_types.ComptimeElement.ce_struct_field as f:
                    return f.field_type
                _:
                    pass
        Option.none:
            pass
    return types.Type.ty_error


## Compile-time value of an expression inside an inline-for body: literals, a
## type identifier, and the active comptime element's members (`field.name`,
## `field.type`, `member.name`, `member.value`).  The host evaluates the same
## way through the loop variable's `const_value` substitution.
function inline_for_eval_const(
    ctx: ref[lowering.LoweringContext],
    ep: ptr[ast.Expr],
) -> Option[comptime_types.ConstValue]:
    unsafe:
        match read(ep):
            ast.Expr.expr_integer_literal as lit:
                return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_int(value = lit.value))
            ast.Expr.expr_char_literal as c:
                return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_int(value = long<-c.value))
            ast.Expr.expr_bool_literal as b:
                return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_bool(value = b.value))
            ast.Expr.expr_string_literal as s:
                return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_str(value = s.value))
            ast.Expr.expr_identifier as id:
                if id.name == "true":
                    return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_bool(value = true))
                if id.name == "false":
                    return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_bool(value = false))
                match comptime.comptime_identifier_type(ctx, id.name):
                    Option.some as ty:
                        return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_type(ty = ty.value))
                    Option.none:
                        pass
            ast.Expr.expr_member_access as ma:
                match read(ma.receiver):
                    ast.Expr.expr_identifier as rid:
                        match comptime.reflection_binding(ctx, rid.name):
                            Option.some as elem_val:
                                match elem_val.value:
                                    comptime_types.ComptimeElement.ce_enum_member as m:
                                        if ma.member_name == "name":
                                            return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_str(value = m.name))
                                        if ma.member_name == "value":
                                            return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_int(value = m.member_value))
                                    comptime_types.ComptimeElement.ce_struct_field as f:
                                        if ma.member_name == "name":
                                            return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_str(value = f.name))
                                        if ma.member_name == "type":
                                            return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_type(ty = f.field_type))
                                    _:
                                        pass
                            Option.none:
                                pass
                    _:
                        pass
            ast.Expr.expr_call as call:
                unsafe:
                    match read(call.callee):
                        ast.Expr.expr_identifier as cid:
                            if cid.name == "has_attribute":
                                match comptime.comptime_has_attribute(ctx, call.args):
                                    Option.some as present:
                                        return Option[comptime_types.ConstValue].some(
                                            value = comptime_types.ConstValue.cv_bool(value = present.value)
                                        )
                                    Option.none:
                                        pass
                        _:
                            pass
            ast.Expr.expr_prefix_cast as pc:
                match inline_for_eval_const(ctx, pc.expression):
                    Option.some as inner:
                        let target_ty = lowering.resolve_type_ref(ctx, pc.target_type)
                        match inner.value:
                            comptime_types.ConstValue.cv_int as iv:
                                match target_ty:
                                    types.Type.ty_primitive as p:
                                        if p.name == "bool":
                                            return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_bool(value = iv.value != 0))
                                        if types.is_integer_type(target_ty):
                                            let width = types.integer_width(p.name)
                                            if width > 0:
                                                let wrapped = lowering.wrap_int_value(
                                                    iv.value,
                                                    width,
                                                    types.is_signed_integer_name(p.name),
                                                )
                                                return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_int(value = wrapped))
                                    _:
                                        pass
                            comptime_types.ConstValue.cv_bool as bv:
                                match target_ty:
                                    types.Type.ty_primitive as p:
                                        if p.name == "bool":
                                            return Option[comptime_types.ConstValue].some(value = inner.value)
                                        if types.is_integer_type(target_ty):
                                            return Option[comptime_types.ConstValue].some(value = comptime_types.ConstValue.cv_int(value = if bv.value: 1 else: 0))
                                    _:
                                        pass
                            _:
                                pass
                    Option.none:
                        pass
            _:
                pass
    return Option[comptime_types.ConstValue].none


## Compile-time truth value of an inline-for body condition.  The host lowers a
## bypass-sema body's `if` through `compile_time_const_value`, dropping the
## branches whose condition folds (`block.rb:606-652`).
function inline_for_eval_bool(ctx: ref[lowering.LoweringContext], cond: ptr[ast.Expr]) -> Option[bool]:
    unsafe:
        match read(cond):
            ast.Expr.expr_bool_literal as b:
                return Option[bool].some(value = b.value)
            ast.Expr.expr_unary_op as u:
                if u.operator == "not":
                    match inline_for_eval_bool(ctx, u.operand):
                        Option.some as v:
                            return Option[bool].some(value = not v.value)
                        Option.none:
                            pass
            ast.Expr.expr_binary_op as bin:
                if bin.operator == "==" or bin.operator == "!=":
                    match inline_for_eval_const(ctx, bin.left):
                        Option.some as lv:
                            match inline_for_eval_const(ctx, bin.right):
                                Option.some as rv:
                                    let eq = comptime.const_values_equal(lv.value, rv.value)
                                    if bin.operator == "==":
                                        return Option[bool].some(value = eq)
                                    return Option[bool].some(value = not eq)
                                Option.none:
                                    pass
                        Option.none:
                            pass
                if bin.operator == "and":
                    match inline_for_eval_bool(ctx, bin.left):
                        Option.some as lv:
                            if not lv.value:
                                return Option[bool].some(value = false)
                            return inline_for_eval_bool(ctx, bin.right)
                        Option.none:
                            pass
                if bin.operator == "or":
                    match inline_for_eval_bool(ctx, bin.left):
                        Option.some as lv:
                            if lv.value:
                                return Option[bool].some(value = true)
                            return inline_for_eval_bool(ctx, bin.right)
                        Option.none:
                            pass
            ast.Expr.expr_call:
                match inline_for_eval_const(ctx, cond):
                    Option.some as cv:
                        match cv.value:
                            comptime_types.ConstValue.cv_bool as b:
                                return Option[bool].some(value = b.value)
                            _:
                                pass
                    Option.none:
                        pass
            ast.Expr.expr_identifier:
                match inline_for_eval_const(ctx, cond):
                    Option.some as cv:
                        match cv.value:
                            comptime_types.ConstValue.cv_bool as b:
                                return Option[bool].some(value = b.value)
                            _:
                                pass
                    Option.none:
                        pass
            _:
                pass
    return Option[bool].none


variant InlinePred:
    ip_pure(value: bool)
    ip_unknown(condition: ptr[ast.Expr])
    ip_effects_false(condition: ptr[ast.Expr])
    ip_effects_true(condition: ptr[ast.Expr])


function alloc_inline_bool(value: bool, line: ptr_uint, column: ptr_uint) -> ptr[ast.Expr]:
    async_cps.alloc_ast_expr(ast.Expr.expr_bool_literal(value = value, line = line, column = column))


function alloc_inline_unary(operator: str, operand: ptr[ast.Expr]) -> ptr[ast.Expr]:
    async_cps.alloc_ast_expr(ast.Expr.expr_unary_op(operator = operator, operand = operand))


function alloc_inline_binary(
    operator: str,
    left: ptr[ast.Expr],
    right: ptr[ast.Expr],
    line: ptr_uint,
    column: ptr_uint,
) -> ptr[ast.Expr]:
    async_cps.alloc_ast_expr(ast.Expr.expr_binary_op(
        operator = operator,
        left = left,
        right = right,
        line = line,
        column = column,
    ))


function inline_expr_line(ep: ptr[ast.Expr]) -> ptr_uint:
    unsafe:
        match read(ep):
            ast.Expr.expr_bool_literal as b:
                return b.line
            ast.Expr.expr_binary_op as bin:
                return bin.line
            ast.Expr.expr_prefix_cast as pc:
                return pc.line
            ast.Expr.expr_unary_op as u:
                return inline_expr_line(u.operand)
            _:
                return 0


function inline_expr_column(ep: ptr[ast.Expr]) -> ptr_uint:
    unsafe:
        match read(ep):
            ast.Expr.expr_bool_literal as b:
                return b.column
            ast.Expr.expr_binary_op as bin:
                return bin.column
            ast.Expr.expr_prefix_cast as pc:
                return pc.column
            ast.Expr.expr_unary_op as u:
                return inline_expr_column(u.operand)
            _:
                return 0


function inline_empty_block() -> ptr[ast.Stmt]:
    async_cps.alloc_ast_stmt(ast.Stmt.stmt_block(
        statements = vec.Vec[ast.Stmt].create().as_span()
    ))


function simplify_inline_expr(ctx: ref[lowering.LoweringContext], ep: ptr[ast.Expr]) -> ptr[ast.Expr]:
    match classify_inline_pred(ctx, ep):
        InlinePred.ip_pure as pure:
            return alloc_inline_bool(pure.value, inline_expr_line(ep), inline_expr_column(ep))
        InlinePred.ip_unknown as residual:
            return residual.condition
        InlinePred.ip_effects_false as residual:
            return residual.condition
        InlinePred.ip_effects_true as residual:
            return residual.condition


function simplify_inline_call(ctx: ref[lowering.LoweringContext], ep: ptr[ast.Expr]) -> ptr[ast.Expr]:
    unsafe:
        match read(ep):
            ast.Expr.expr_call as call:
                var args = vec.Vec[ast.Argument].create()
                var i: ptr_uint = 0
                while i < call.args.len:
                    var arg = read(call.args.data + i)
                    arg.arg_value = simplify_inline_expr(ctx, arg.arg_value)
                    args.push(arg)
                    i += 1
                return async_cps.alloc_ast_expr(ast.Expr.expr_call(
                    callee = call.callee,
                    args = args.as_span(),
                ))
            _:
                return ep


public function simplify_inline_local_stmt(ctx: ref[lowering.LoweringContext], sp: ptr[ast.Stmt]) -> ptr[ast.Stmt]:
    if ctx.reflection_depth == 0:
        return sp
    unsafe:
        match read(sp):
            ast.Stmt.stmt_local as loc:
                var value_ptr = loc.value
                if value_ptr == null:
                    return sp
                let simplified = simplify_inline_expr(ctx, value_ptr)
                if simplified == value_ptr:
                    return sp
                return async_cps.alloc_ast_stmt(ast.Stmt.stmt_local(
                    is_let = loc.is_let,
                    name = loc.name,
                    stmt_type = loc.stmt_type,
                    value = simplified,
                    else_binding = loc.else_binding,
                    else_body = loc.else_body,
                    destructure_bindings = loc.destructure_bindings,
                    destructure_type_name = loc.destructure_type_name,
                    line = loc.line,
                    column = loc.column,
                    else_binding_line = loc.else_binding_line,
                    else_binding_column = loc.else_binding_column,
                ))
            _:
                return sp


function classify_inline_logical(
    ctx: ref[lowering.LoweringContext],
    operator: str,
    left: ptr[ast.Expr],
    right: ptr[ast.Expr],
    line: ptr_uint,
    column: ptr_uint,
) -> InlinePred:
    let lp = classify_inline_pred(ctx, left)
    match lp:
        InlinePred.ip_pure as lpure:
            if operator == "and":
                if not lpure.value:
                    return InlinePred.ip_pure(value = false)
                return classify_inline_pred(ctx, right)
            if lpure.value:
                return InlinePred.ip_pure(value = true)
            return classify_inline_pred(ctx, right)
        InlinePred.ip_effects_false as lres:
            if operator == "and":
                return InlinePred.ip_effects_false(condition = lres.condition)
            let rp = classify_inline_pred(ctx, right)
            match rp:
                InlinePred.ip_pure as rpure:
                    if rpure.value:
                        let true_lit = alloc_inline_bool(true, inline_expr_line(right), inline_expr_column(right))
                        return InlinePred.ip_effects_true(condition = alloc_inline_binary(
                            "or", lres.condition, true_lit, line, column
                        ))
                    return InlinePred.ip_effects_false(condition = lres.condition)
                InlinePred.ip_unknown as rres:
                    return InlinePred.ip_unknown(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
                InlinePred.ip_effects_false as rres:
                    return InlinePred.ip_effects_false(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
                InlinePred.ip_effects_true as rres:
                    return InlinePred.ip_effects_true(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
        InlinePred.ip_effects_true as lres:
            if operator == "or":
                return InlinePred.ip_effects_true(condition = lres.condition)
            let rp = classify_inline_pred(ctx, right)
            match rp:
                InlinePred.ip_pure as rpure:
                    if rpure.value:
                        return InlinePred.ip_effects_true(condition = lres.condition)
                    let false_lit = alloc_inline_bool(false, inline_expr_line(right), inline_expr_column(right))
                    return InlinePred.ip_effects_false(condition = alloc_inline_binary(
                        "and", lres.condition, false_lit, line, column
                    ))
                InlinePred.ip_unknown as rres:
                    return InlinePred.ip_unknown(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
                InlinePred.ip_effects_false as rres:
                    return InlinePred.ip_effects_false(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
                InlinePred.ip_effects_true as rres:
                    return InlinePred.ip_effects_true(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
        InlinePred.ip_unknown as lres:
            let rp = classify_inline_pred(ctx, right)
            if operator == "and":
                match rp:
                    InlinePred.ip_pure as rpure:
                        if rpure.value:
                            return InlinePred.ip_unknown(condition = lres.condition)
                        let false_lit = alloc_inline_bool(false, inline_expr_line(right), inline_expr_column(right))
                        return InlinePred.ip_effects_false(condition = alloc_inline_binary(
                            operator, lres.condition, false_lit, line, column
                        ))
                    InlinePred.ip_unknown as rres:
                        return InlinePred.ip_unknown(condition = alloc_inline_binary(
                            operator, lres.condition, rres.condition, line, column
                        ))
                    InlinePred.ip_effects_false as rres:
                        return InlinePred.ip_effects_false(condition = alloc_inline_binary(
                            operator, lres.condition, rres.condition, line, column
                        ))
                    InlinePred.ip_effects_true as rres:
                        return InlinePred.ip_unknown(condition = alloc_inline_binary(
                            operator, lres.condition, rres.condition, line, column
                        ))
            match rp:
                InlinePred.ip_pure as rpure:
                    if not rpure.value:
                        return InlinePred.ip_unknown(condition = lres.condition)
                    let true_lit = alloc_inline_bool(true, inline_expr_line(right), inline_expr_column(right))
                    return InlinePred.ip_effects_true(condition = alloc_inline_binary(
                        operator, lres.condition, true_lit, line, column
                    ))
                InlinePred.ip_unknown as rres:
                    return InlinePred.ip_unknown(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
                InlinePred.ip_effects_true as rres:
                    return InlinePred.ip_effects_true(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))
                InlinePred.ip_effects_false as rres:
                    return InlinePred.ip_unknown(condition = alloc_inline_binary(
                        operator, lres.condition, rres.condition, line, column
                    ))


function classify_inline_pred(ctx: ref[lowering.LoweringContext], ep: ptr[ast.Expr]) -> InlinePred:
    match inline_for_eval_bool(ctx, ep):
        Option.some as known:
            return InlinePred.ip_pure(value = known.value)
        Option.none:
            pass
    unsafe:
        match read(ep):
            ast.Expr.expr_unary_op as u:
                if u.operator == "not":
                    let inner = classify_inline_pred(ctx, u.operand)
                    match inner:
                        InlinePred.ip_pure as pure:
                            return InlinePred.ip_pure(value = not pure.value)
                        InlinePred.ip_unknown as residual:
                            return InlinePred.ip_unknown(condition = alloc_inline_unary(u.operator, residual.condition))
                        InlinePred.ip_effects_false as residual:
                            return InlinePred.ip_effects_true(condition = alloc_inline_unary(
                                u.operator, residual.condition
                            ))
                        InlinePred.ip_effects_true as residual:
                            return InlinePred.ip_effects_false(condition = alloc_inline_unary(
                                u.operator, residual.condition
                            ))
            ast.Expr.expr_binary_op as bin:
                if bin.operator == "and" or bin.operator == "or":
                    return classify_inline_logical(
                        ctx, bin.operator, bin.left, bin.right, bin.line, bin.column
                    )
            ast.Expr.expr_call:
                return InlinePred.ip_unknown(condition = simplify_inline_call(ctx, ep))
            _:
                pass
    return InlinePred.ip_unknown(condition = ep)


## Fold an `if` chain inside an inline-for body: a constant-true branch lowers
## alone, constant-false branches are dropped, and a runtime condition (none of
## the above) falls back to the ordinary chain from that branch.
public function lower_inline_for_if_fold(
    ctx: ref[lowering.LoweringContext],
    output: ref[vec.Vec[ir.Stmt]],
    branches: span[ast.IfBranch],
    else_body: ptr[ast.Stmt]?,
) -> void:
    var bi: ptr_uint = 0
    while bi < branches.len:
        var br: ast.IfBranch
        unsafe:
            br = read(branches.data + bi)
        match inline_for_eval_bool(ctx, br.condition):
            Option.some as cv:
                if cv.value:
                    let selected = lowering.lower_block(ctx, br.body)
                    if selected.len > 0:
                        output.push(ir.Stmt.stmt_block(body = selected))
                    return
                bi += 1
            Option.none:
                var remaining = vec.Vec[ast.IfBranch].create()
                var specialized_else = else_body
                var j = bi
                var stop_chain = false
                while j < branches.len and not stop_chain:
                    var orig_branch: ast.IfBranch
                    unsafe:
                        orig_branch = read(branches.data + j)
                    var specialized_branch = orig_branch
                    var keep_branch = true
                    let pred = classify_inline_pred(ctx, orig_branch.condition)
                    match pred:
                        InlinePred.ip_pure as pure:
                            if pure.value:
                                specialized_else = specialized_branch.body
                                keep_branch = false
                                stop_chain = true
                            else:
                                keep_branch = false
                        InlinePred.ip_effects_false as residual:
                            specialized_branch.condition = residual.condition
                            specialized_branch.body = inline_empty_block()
                        InlinePred.ip_effects_true as residual:
                            specialized_branch.condition = residual.condition
                            specialized_else = inline_empty_block()
                            stop_chain = true
                        InlinePred.ip_unknown as residual:
                            specialized_branch.condition = residual.condition
                    if keep_branch:
                        remaining.push(specialized_branch)
                    j += 1
                var prior_false = map_mod.Map[str, types.Type].create()
                control_flow.lower_if_chain_at(
                    ctx,
                    output,
                    remaining.as_span(),
                    0,
                    specialized_else,
                    ref_of(prior_false),
                    true,
                )
                return
    let else_stmts = lowering.lower_block(ctx, else_body)
    if else_stmts.len > 0:
        output.push(ir.Stmt.stmt_block(body = else_stmts))
