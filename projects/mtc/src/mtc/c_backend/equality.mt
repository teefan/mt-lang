## C equality helper codegen, extracted from c_backend/c_backend.mt.

import std.map as map_mod
import std.string as string
import std.vec as vec

import mtc.ir as ir
import mtc.semantic.types as types
import mtc.strings
import mtc.c_backend.c_backend as c_backend


public function emit_str_equality_helper(e: ref[c_backend.Emitter]) -> void:
    c_backend.emit_helper_line(e, "static bool mt_str_equal(mt_str left, mt_str right) {")
    c_backend.emit_line(e, "  if (left.len != right.len) return false;")
    c_backend.emit_line(e, "  for (uintptr_t index = 0; index < left.len; index++) {")
    c_backend.emit_line(e, "    if (left.data[index] != right.data[index]) return false;")
    c_backend.emit_line(e, "  }")
    c_backend.emit_line(e, "  return true;")
    c_backend.emit_line(e, "}")


public function uses_str_equality(functions: span[ir.Function]) -> bool:
    var i: ptr_uint = 0
    while i < functions.len:
        unsafe:
            if body_has_str_equality(read(functions.data + i).body):
                return true
        i += 1
    return false


function body_has_str_equality(body: span[ir.Stmt]) -> bool:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            if stmt_has_str_equality(body.data + i):
                return true
        i += 1
    return false


function stmt_has_str_equality(sp: ptr[ir.Stmt]) -> bool:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_return as r:
                let value = r.value else:
                    return false
                return expr_has_str_equality(value)
            ir.Stmt.stmt_local as loc:
                return expr_has_str_equality(loc.value)
            ir.Stmt.stmt_assignment as asg:
                return expr_has_str_equality(asg.target) or expr_has_str_equality(asg.value)
            ir.Stmt.stmt_expression as ex:
                return expr_has_str_equality(ex.expression)
            ir.Stmt.stmt_block as blk:
                return body_has_str_equality(blk.body)
            ir.Stmt.stmt_if as iff:
                return expr_has_str_equality(iff.condition) or body_has_str_equality(iff.then_body) or body_has_str_equality(c_backend.else_stmts_or_empty(iff.else_body))
            ir.Stmt.stmt_while as w:
                return expr_has_str_equality(w.condition) or body_has_str_equality(w.body)
            ir.Stmt.stmt_for as f:
                return expr_has_str_equality(f.condition) or body_has_str_equality(f.body)
            ir.Stmt.stmt_switch as sw:
                if expr_has_str_equality(sw.expression):
                    return true
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    let sc = read(sw.cases.data + ci)
                    if body_has_str_equality(sc.body):
                        return true
                    ci += 1
                return false
            _:
                return false


function expr_has_str_equality(ep: ptr[ir.Expr]) -> bool:
    unsafe:
        match read(ep):
            ir.Expr.expr_binary as bin:
                if is_str_equality(bin.operator, bin.left, bin.right):
                    return true
                return expr_has_str_equality(bin.left) or expr_has_str_equality(bin.right)
            ir.Expr.expr_unary as un:
                return expr_has_str_equality(un.operand)
            ir.Expr.expr_call as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    if expr_has_str_equality(call.arguments.data + i):
                        return true
                    i += 1
                return false
            ir.Expr.expr_call_indirect as call:
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    if expr_has_str_equality(call.arguments.data + i):
                        return true
                    i += 1
                return false
            ir.Expr.expr_conditional as cond:
                return expr_has_str_equality(cond.condition) or expr_has_str_equality(cond.then_expression) or expr_has_str_equality(cond.else_expression)
            _:
                return false

# =============================================================================
#  Type mapping (mirrors c_backend/type_system.rb)
# =============================================================================

public function is_str_equality(operator: str, left: ptr[ir.Expr], right: ptr[ir.Expr]) -> bool:
    if not (operator == "==" or operator == "!="):
        return false
    return c_backend.is_str_type(c_backend.expr_result_type(left)) and c_backend.is_str_type(c_backend.expr_result_type(right))


## True when the binary expression is `==` / `!=` comparing two variant values.
## The type must be pre-registered in `e.variant_eq_set` by `scan_variant_equality`.
public function is_variant_equality(
    operator: str,
    left: ptr[ir.Expr],
    right: ptr[ir.Expr],
    e: ref[c_backend.Emitter],
) -> bool:
    if not (operator == "==" or operator == "!="):
        return false
    # Compare by C type name, not the IR type: the two operands may carry the
    # generic form (`Option[int]`) on one side and the collapsed concrete form
    # (`ty_named("std_option_Option_int")`) on the other.
    let lc = c_backend.variant_c_name_for_type(c_backend.expr_result_type(left))
    let rc = c_backend.variant_c_name_for_type(c_backend.expr_result_type(right))
    if lc.len == 0 or lc != rc:
        return false
    return e.variant_eq_set.contains(lc)


## Static helper generation for variant equality (mirrors Ruby's
## `variant_equality_helper_name`).
public function variant_equality_helper_name(variant_c_name: str) -> str:
    return strings.join_three("mt_variant_eq_", variant_c_name, "")


## Walk every reachable function's IR body and register every variant type
## that participates in an `==` / `!=` comparison.  This populates
## `e.variant_eq_set` before function emission so helper generation can run
## first.
public function scan_variant_equality(e: ref[c_backend.Emitter], funcs: span[ir.Function], program: ir.Program) -> void:
    # Register each aggregate type found in equality comparisons.
    var fi: ptr_uint = 0
    while fi < funcs.len:
        unsafe:
            scan_stmts_for_variant_eq(e, read(funcs.data + fi).body, program)
        fi += 1


function scan_stmts_for_variant_eq(e: ref[c_backend.Emitter], body: span[ir.Stmt], program: ir.Program) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            scan_stmt_for_variant_eq(e, body.data + i, program)
        i += 1


function scan_stmt_for_variant_eq(e: ref[c_backend.Emitter], stmt_ptr: ptr[ir.Stmt], program: ir.Program) -> void:
    unsafe:
        match read(stmt_ptr):
            ir.Stmt.stmt_local as loc:
                scan_expr_for_variant_eq(e, loc.value, program)
            ir.Stmt.stmt_expression as es:
                scan_expr_for_variant_eq(e, es.expression, program)
            ir.Stmt.stmt_assignment as a:
                scan_expr_for_variant_eq(e, a.target, program)
                scan_expr_for_variant_eq(e, a.value, program)
            ir.Stmt.stmt_block as block:
                scan_stmts_for_variant_eq(e, block.body, program)
            ir.Stmt.stmt_return as r:
                let v = r.value else:
                    return
                scan_expr_for_variant_eq(e, v, program)
            ir.Stmt.stmt_if as ifs:
                scan_expr_for_variant_eq(e, ifs.condition, program)
                scan_stmts_for_variant_eq(e, ifs.then_body, program)
                let eb = c_backend.else_stmts_or_empty(ifs.else_body)
                if eb.len > 0:
                    scan_stmts_for_variant_eq(e, eb, program)
            ir.Stmt.stmt_switch as sw:
                scan_expr_for_variant_eq(e, sw.expression, program)
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    scan_stmts_for_variant_eq(e, read(sw.cases.data + ci).body, program)
                    ci += 1
            ir.Stmt.stmt_while as w:
                scan_expr_for_variant_eq(e, w.condition, program)
                scan_stmts_for_variant_eq(e, w.body, program)
            ir.Stmt.stmt_for as fs:
                scan_stmt_for_variant_eq(e, fs.init, program)
                scan_expr_for_variant_eq(e, fs.condition, program)
                scan_stmt_for_variant_eq(e, fs.post, program)
                scan_stmts_for_variant_eq(e, fs.body, program)
            ir.Stmt.stmt_static_assert as sa:
                scan_expr_for_variant_eq(e, sa.condition, program)
                scan_expr_for_variant_eq(e, sa.message, program)
            _:
                pass


function scan_expr_for_variant_eq(e: ref[c_backend.Emitter], ep: ptr[ir.Expr], program: ir.Program) -> void:
    unsafe:
        match read(ep):
            ir.Expr.expr_binary as bin:
                # A null check (`x == null`) is not a value comparison: the
                # null-literal branch handles it, so registering the nullable
                # type here would emit a spurious (and, for recursive variants,
                # uncompilable) equality helper.
                if (bin.operator == "==" or bin.operator == "!=") and not c_backend.is_null_literal_expr(bin.left) and not c_backend.is_null_literal_expr(bin.right):
                    register_equality_type(e, c_backend.expr_result_type(bin.left), program)
                    register_equality_type(e, c_backend.expr_result_type(bin.right), program)
                scan_expr_for_variant_eq(e, bin.left, program)
                scan_expr_for_variant_eq(e, bin.right, program)
            ir.Expr.expr_unary as un:
                scan_expr_for_variant_eq(e, un.operand, program)
            ir.Expr.expr_call as call:
                var ci: ptr_uint = 0
                while ci < call.arguments.len:
                    unsafe:
                        scan_expr_for_variant_eq(e, call.arguments.data + ci, program)
                    ci += 1
            ir.Expr.expr_call_indirect as ci:
                scan_expr_for_variant_eq(e, ci.callee, program)
                var ai: ptr_uint = 0
                while ai < ci.arguments.len:
                    unsafe:
                        scan_expr_for_variant_eq(e, ci.arguments.data + ai, program)
                    ai += 1
            ir.Expr.expr_member as m:
                scan_expr_for_variant_eq(e, m.receiver, program)
            ir.Expr.expr_cast as c:
                scan_expr_for_variant_eq(e, c.expression, program)
            ir.Expr.expr_conditional as cond:
                scan_expr_for_variant_eq(e, cond.condition, program)
                scan_expr_for_variant_eq(e, cond.then_expression, program)
                scan_expr_for_variant_eq(e, cond.else_expression, program)
            ir.Expr.expr_index as ix:
                scan_expr_for_variant_eq(e, ix.receiver, program)
                scan_expr_for_variant_eq(e, ix.index, program)
            ir.Expr.expr_address_of as a:
                scan_expr_for_variant_eq(e, a.expression, program)
            ir.Expr.expr_checked_index as ci:
                scan_expr_for_variant_eq(e, ci.receiver, program)
                scan_expr_for_variant_eq(e, ci.index, program)
            ir.Expr.expr_checked_span_index as cs:
                scan_expr_for_variant_eq(e, cs.receiver, program)
                scan_expr_for_variant_eq(e, cs.index, program)
            ir.Expr.expr_aggregate_literal as agg:
                var fi: ptr_uint = 0
                while fi < agg.fields.len:
                    scan_expr_for_variant_eq(e, unsafe: read(agg.fields.data + fi).value, program)
                    fi += 1
            ir.Expr.expr_array_literal as arr:
                var ei: ptr_uint = 0
                while ei < arr.elements.len:
                    unsafe:
                        scan_expr_for_variant_eq(e, arr.elements.data + ei, program)
                    ei += 1
            _:
                pass


## Emit static `mt_variant_eq_<name>` helper functions for every variant type
## registered during the pre-scan.  Each helper compares discriminants first,
## then switches on the arm to compare payload fields.
public function emit_variant_equality_helpers(e: ref[c_backend.Emitter]) -> void:
    var keys = e.variant_eq_set.keys()
    while true:
        let kp = keys.next() else:
            break
        let variant_name = unsafe: read(kp)
        let vd_ptr = e.variant_decl_by_name.get(variant_name) else:
            continue
        let vd = unsafe: read(vd_ptr)
        emit_variant_eq_helper(e, vd)
        c_backend.emit_line(e, "")


## Emit one `mt_variant_eq_<name>` function for a single variant declaration.
function emit_variant_eq_helper(e: ref[c_backend.Emitter], vd: ir.VariantDecl) -> void:
    let outer_c = vd.linkage_name
    let fn_name = variant_equality_helper_name(outer_c)
    let struct_ty = strings.join_three("struct ", outer_c, "")
    c_backend.emit_append(e, strings.join_five("static bool ", fn_name, "(", struct_ty, " left, "))
    c_backend.emit_append(e, struct_ty)
    c_backend.emit_append(e, " right) {")
    c_backend.emit_newline(e)

    # Compare discriminants first.
    c_backend.emit_append(e, "  if (left.kind != right.kind) return false;")
    c_backend.emit_newline(e)

    # Switch on left.kind.
    c_backend.emit_append(e, "  switch (left.kind) {")
    c_backend.emit_newline(e)
    var ai: ptr_uint = 0
    while ai < vd.arms.len:
        var arm: ir.VariantArm
        unsafe:
            arm = read(vd.arms.data + ai)
        let kind_name = strings.join_four(outer_c, "_kind_", arm.name, "")
        c_backend.emit_append(e, strings.join_three("    case ", kind_name, ":"))
        c_backend.emit_newline(e)
        if arm.fields.len > 0:
            c_backend.emit_append(e, "      {")
            c_backend.emit_newline(e)
            var fi: ptr_uint = 0
            while fi < arm.fields.len:
                var field: ir.Field
                unsafe:
                    field = read(arm.fields.data + fi)
                let left_expr = strings.join_five(
                    "left.data.", arm.name, ".", c_backend.c_safe_field_name(field.name), ""
                )
                let right_expr = strings.join_five(
                    "right.data.", arm.name, ".", c_backend.c_safe_field_name(field.name), ""
                )
                c_backend.emit_variant_field_compare(e, left_expr, right_expr, field.ty)
                fi += 1
            c_backend.emit_append(e, "      }")
            c_backend.emit_newline(e)
        c_backend.emit_append(e, "      break;")
        c_backend.emit_newline(e)
        ai += 1
    c_backend.emit_append(e, "  }")
    c_backend.emit_newline(e)
    c_backend.emit_append(e, "  return true;")
    c_backend.emit_newline(e)
    c_backend.emit_append(e, "}")
    c_backend.emit_newline(e)


## Register the equality helper required to compare values of `ty`.  Structs
## and variants register their helper and recursively register the helpers
## their fields need; arrays and value nullables recurse into their element and
## base types.  Primitive, str, and pointer-like types need no helper.
function register_equality_type(e: ref[c_backend.Emitter], ty: types.Type, program: ir.Program) -> void:
    let base = ty
    if types.is_nullable_type(base):
        let inner = types.unwrap_nullable(base)
        if c_backend.is_pointer_like_for_nullable(inner):
            return
        register_equality_type(e, inner, program)
        return
    if c_backend.is_array_type(base):
        register_equality_type(e, c_backend.array_element_type(base), program)
        return
    let cname = c_backend.c_type(base)
    if cname.len == 0 or cname == "void" or cname == "mt_str":
        return
    match c_backend.find_variant_decl_by_c_name(e, cname):
        Option.some as vd:
            if not e.variant_eq_set.contains(cname):
                e.variant_eq_set.set(cname, true)
                var ai: ptr_uint = 0
                while ai < vd.value.arms.len:
                    var arm: ir.VariantArm
                    unsafe:
                        arm = read(vd.value.arms.data + ai)
                    var fi: ptr_uint = 0
                    while fi < arm.fields.len:
                        register_equality_type(e, unsafe: read(arm.fields.data + fi).ty, program)
                        fi += 1
                    ai += 1
            return
        Option.none:
            pass
    match c_backend.find_struct_decl_by_c_name(program, cname):
        Option.some as sd:
            if not e.struct_eq_set.contains(cname):
                e.struct_eq_set.set(cname, true)
                var sfi: ptr_uint = 0
                while sfi < sd.value.fields.len:
                    register_equality_type(e, unsafe: read(sd.value.fields.data + sfi).ty, program)
                    sfi += 1
            return
        Option.none:
            pass
    # An external (raw-module ABI) struct has no IR declaration; its layout
    # rides `Program.external_structs` (the host reads the fields from the type
    # object).
    match c_backend.external_struct_layout_for_type(program, base):
        Option.some as layout:
            if not e.struct_eq_set.contains(cname):
                e.struct_eq_set.set(cname, true)
                e.external_eq_fields.set(cname, layout.value.fields)
                var efi: ptr_uint = 0
                while efi < layout.value.fields.len:
                    register_equality_type(e, unsafe: read(layout.value.fields.data + efi).ty, program)
                    efi += 1
            return
        Option.none:
            pass


## The field layout an equality helper needs for the C struct `name`: the IR
## declaration when the struct lowered one, else the external layout recorded in
## `external_eq_fields` (raw-module ABI structs have no IR declaration).
function equality_fields_for(e: ref[c_backend.Emitter], program: ir.Program, name: str) -> Option[span[ir.Field]]:
    match c_backend.find_struct_decl_by_c_name(program, name):
        Option.some as sd:
            return Option[span[ir.Field]].some(value = sd.value.fields)
        Option.none:
            pass
    let external_fields = e.external_eq_fields.get(name)
    if external_fields != null:
        return Option[span[ir.Field]].some(value = unsafe: read(external_fields))
    return Option[span[ir.Field]].none


## True when any registered aggregate equality helper compares a `str` field
## (directly, in an array element, or through a value nullable), so the
## `mt_str_equal` helper must be emitted.
public function equality_helpers_need_str(e: ref[c_backend.Emitter], program: ir.Program) -> bool:
    var keys = e.variant_eq_set.keys()
    while true:
        let kp = keys.next() else:
            break
        let name = unsafe: read(kp)
        match c_backend.find_variant_decl_by_c_name(e, name):
            Option.some as vd:
                var ai: ptr_uint = 0
                while ai < vd.value.arms.len:
                    var arm: ir.VariantArm
                    unsafe:
                        arm = read(vd.value.arms.data + ai)
                    var fi: ptr_uint = 0
                    while fi < arm.fields.len:
                        if equality_type_needs_str(unsafe: read(arm.fields.data + fi).ty):
                            return true
                        fi += 1
                    ai += 1
            Option.none:
                pass
    keys = e.struct_eq_set.keys()
    while true:
        let kp = keys.next() else:
            break
        let name = unsafe: read(kp)
        match equality_fields_for(e, program, name):
            Option.some as fields:
                var sfi: ptr_uint = 0
                while sfi < fields.value.len:
                    if equality_type_needs_str(unsafe: read(fields.value.data + sfi).ty):
                        return true
                    sfi += 1
            Option.none:
                pass
    return false


function equality_type_needs_str(ty: types.Type) -> bool:
    if c_backend.is_str_type(ty):
        return true
    if types.is_nullable_type(ty):
        return equality_type_needs_str(types.unwrap_nullable(ty))
    if c_backend.is_array_type(ty):
        return equality_type_needs_str(c_backend.array_element_type(ty))
    return false


## Forward declarations for every aggregate equality helper, so helpers can
## call one another regardless of definition order.
public function emit_equality_forward_decls(e: ref[c_backend.Emitter], program: ir.Program) -> void:
    var keys = e.variant_eq_set.keys()
    while true:
        let kp = keys.next() else:
            break
        let name = unsafe: read(kp)
        let struct_ty = strings.join_three("struct ", name, "")
        c_backend.emit_line(
            e,
            strings.join_six(
                "static bool ",
                variant_equality_helper_name(name),
                "(",
                struct_ty,
                " left, ",
                strings.join_three(struct_ty, " right);", ""),
            ),
        )
    keys = e.struct_eq_set.keys()
    while true:
        let kp = keys.next() else:
            break
        let name = unsafe: read(kp)
        let struct_ty = strings.join_three("struct ", name, "")
        c_backend.emit_line(
            e,
            strings.join_six(
                "static bool ",
                struct_equality_helper_name(name),
                "(",
                struct_ty,
                " left, ",
                strings.join_three(struct_ty, " right);", ""),
            ),
        )
    c_backend.emit_line(e, "")


public function struct_equality_helper_name(struct_c_name: str) -> str:
    return strings.join_three("mt_struct_eq_", struct_c_name, "")


## Emit one `mt_struct_eq_<name>` helper per registered struct type.
public function emit_struct_equality_helpers(e: ref[c_backend.Emitter], program: ir.Program) -> void:
    var keys = e.struct_eq_set.keys()
    while true:
        let kp = keys.next() else:
            break
        let name = unsafe: read(kp)
        match equality_fields_for(e, program, name):
            Option.some as fields:
                emit_struct_eq_helper(e, name, fields.value)
                c_backend.emit_line(e, "")
            Option.none:
                pass


function emit_struct_eq_helper(e: ref[c_backend.Emitter], outer_c: str, fields: span[ir.Field]) -> void:
    let fn_name = struct_equality_helper_name(outer_c)
    let struct_ty = strings.join_three("struct ", outer_c, "")
    c_backend.emit_append(e, strings.join_five("static bool ", fn_name, "(", struct_ty, " left, "))
    c_backend.emit_append(e, struct_ty)
    c_backend.emit_append(e, " right) {")
    c_backend.emit_newline(e)
    var fi: ptr_uint = 0
    while fi < fields.len:
        var field: ir.Field
        unsafe:
            field = read(fields.data + fi)
        if not c_backend.is_void_type(field.ty):
            emit_eq_field_guard(
                e,
                strings.join_three("left.", c_backend.c_safe_field_name(field.name), ""),
                strings.join_three("right.", c_backend.c_safe_field_name(field.name), ""),
                field.ty,
                1,
            )
        fi += 1
    c_backend.emit_append(e, "  return true;")
    c_backend.emit_newline(e)
    c_backend.emit_append(e, "}")
    c_backend.emit_newline(e)


## Emit one component comparison for a built-in vector field.
function emit_eq_component(
    e: ref[c_backend.Emitter],
    left_expr: str,
    right_expr: str,
    component: str,
    indent: ptr_uint,
) -> void:
    let pad = c_backend.indent_c(indent)
    c_backend.emit_append(e, strings.join_six(
        pad,
        "if (",
        strings.join_three(left_expr, ".", component),
        " != ",
        strings.join_three(right_expr, ".", component),
        ") return false;",
    ))
    c_backend.emit_newline(e)


## Emit the `count` float/int components of one built-in vector expression.
function emit_eq_vec_components(
    e: ref[c_backend.Emitter],
    left_expr: str,
    right_expr: str,
    count: int,
    indent: ptr_uint,
) -> void:
    emit_eq_component(e, left_expr, right_expr, "x", indent)
    if count >= 2:
        emit_eq_component(e, left_expr, right_expr, "y", indent)
    if count >= 3:
        emit_eq_component(e, left_expr, right_expr, "z", indent)
    if count >= 4:
        emit_eq_component(e, left_expr, right_expr, "w", indent)


## Built-in vec/mat/quat values are C structs but have no IR struct declaration,
## so no `mt_struct_eq_*` helper is registered for them.  Compare components: a
## plain `!=` on the aggregate is invalid C, and a byte compare would make -0.0
## differ from 0.0 while a scalar float field compares equal.
function emit_builtin_aggregate_eq_guard(
    e: ref[c_backend.Emitter],
    left_expr: str,
    right_expr: str,
    field_ty: types.Type,
    indent: ptr_uint,
) -> void:
    match field_ty:
        types.Type.ty_primitive as p:
            let name = p.name
            if name == "vec2" or name == "ivec2":
                emit_eq_vec_components(e, left_expr, right_expr, 2, indent)
            else if name == "vec3" or name == "ivec3":
                emit_eq_vec_components(e, left_expr, right_expr, 3, indent)
            else if name == "vec4" or name == "ivec4" or name == "quat":
                emit_eq_vec_components(e, left_expr, right_expr, 4, indent)
            else if name == "mat3":
                emit_eq_vec_components(
                    e, strings.join_two(left_expr, ".col0"), strings.join_two(right_expr, ".col0"), 3, indent
                )
                emit_eq_vec_components(
                    e, strings.join_two(left_expr, ".col1"), strings.join_two(right_expr, ".col1"), 3, indent
                )
                emit_eq_vec_components(
                    e, strings.join_two(left_expr, ".col2"), strings.join_two(right_expr, ".col2"), 3, indent
                )
            else if name == "mat4":
                emit_eq_vec_components(
                    e, strings.join_two(left_expr, ".col0"), strings.join_two(right_expr, ".col0"), 4, indent
                )
                emit_eq_vec_components(
                    e, strings.join_two(left_expr, ".col1"), strings.join_two(right_expr, ".col1"), 4, indent
                )
                emit_eq_vec_components(
                    e, strings.join_two(left_expr, ".col2"), strings.join_two(right_expr, ".col2"), 4, indent
                )
                emit_eq_vec_components(
                    e, strings.join_two(left_expr, ".col3"), strings.join_two(right_expr, ".col3"), 4, indent
                )
        _:
            pass


## Emit the C guard comparing one field (or nested element) by type:
##   str                 → mt_str_equal
##   struct / variant    → the corresponding helper
##   value nullable      → has_value flag, then the wrapped value
##   array               → element-wise loop
##   vec/mat/quat        → component comparisons
##   anything else       → `!=`
public function emit_eq_field_guard(
    e: ref[c_backend.Emitter],
    left_expr: str,
    right_expr: str,
    field_ty: types.Type,
    indent: ptr_uint,
) -> void:
    let pad = c_backend.indent_c(indent)
    if c_backend.is_str_type(field_ty):
        c_backend.emit_append(e, strings.join_five(
            pad,
            "if (!mt_str_equal(",
            left_expr,
            ", ",
            strings.join_five(right_expr, ")) return false;", "", "", ""),
        ))
    else if (
        types.is_nullable_type(field_ty)
        and not c_backend.is_pointer_like_for_nullable(types.unwrap_nullable(field_ty))
    ):
        let base = types.unwrap_nullable(field_ty)
        c_backend.emit_append(e, strings.join_six(
            pad,
            "if (",
            left_expr,
            ".has_value != ",
            right_expr,
            strings.join_three(".has_value) return false;", "", ""),
        ))
        c_backend.emit_newline(e)
        c_backend.emit_append(e, strings.join_four(pad, "if (", left_expr, ".has_value) {"))
        c_backend.emit_newline(e)
        emit_eq_field_guard(
            e,
            strings.join_three(left_expr, ".value", ""),
            strings.join_three(right_expr, ".value", ""),
            base,
            indent + 1,
        )
        c_backend.emit_append(e, strings.join_two(pad, "}"))
        c_backend.emit_newline(e)
    else if c_backend.is_array_type(field_ty):
        let elem_ty = c_backend.array_element_type(field_ty)
        let count = c_backend.array_length(field_ty)
        c_backend.emit_append(e, strings.join_four(
            pad,
            "for (uintptr_t index = 0; index < ",
            c_backend.long_to_str(count),
            "; index++) {",
        ))
        c_backend.emit_newline(e)
        emit_eq_field_guard(
            e,
            strings.join_five(left_expr, "[index]", "", "", ""),
            strings.join_five(right_expr, "[index]", "", "", ""),
            elem_ty,
            indent + 1,
        )
        c_backend.emit_append(e, strings.join_two(pad, "}"))
        c_backend.emit_newline(e)
    else if c_backend.is_builtin_aggregate_type(field_ty):
        emit_builtin_aggregate_eq_guard(e, left_expr, right_expr, field_ty, indent)
    else:
        let cname = c_backend.c_type(field_ty)
        if e.variant_eq_set.contains(cname):
            c_backend.emit_append(e, strings.join_six(
                pad,
                "if (!",
                variant_equality_helper_name(cname),
                "(",
                left_expr,
                strings.join_five(", ", right_expr, ")) return false;", "", ""),
            ))
        else if e.struct_eq_set.contains(cname):
            c_backend.emit_append(e, strings.join_six(
                pad,
                "if (!",
                struct_equality_helper_name(cname),
                "(",
                left_expr,
                strings.join_five(", ", right_expr, ")) return false;", "", ""),
            ))
        else:
            c_backend.emit_append(e, strings.join_six(
                pad,
                "if (",
                left_expr,
                " != ",
                right_expr,
                strings.join_three(") return false;", "", ""),
            ))
        c_backend.emit_newline(e)


## True when the binary expression is a struct `==` / `!=` comparison whose
## struct type has a registered equality helper.
public function is_struct_equality(
    operator: str,
    left: ptr[ir.Expr],
    right: ptr[ir.Expr],
    e: ref[c_backend.Emitter],
) -> bool:
    if not (operator == "==" or operator == "!="):
        return false
    # Compare by C type name; one operand may be the generic form and the other
    # the collapsed concrete form of the same struct.
    let lc = c_backend.variant_c_name_for_type(c_backend.expr_result_type(left))
    let rc = c_backend.variant_c_name_for_type(c_backend.expr_result_type(right))
    if lc.len == 0 or lc != rc:
        return false
    return e.struct_eq_set.contains(lc)
