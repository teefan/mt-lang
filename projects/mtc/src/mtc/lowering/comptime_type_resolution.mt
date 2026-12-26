## Compile-time type expression and identifier resolution.  Extracted from
## comptime.mt so reflection type identity shares one qualification path.

import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.types as types

import mtc.lowering.type_helpers as type_helpers
import mtc.lowering.lowering as lowering


function comptime_generic_constructor_name(name: str) -> bool:
    return (
        name == "ptr" or name == "const_ptr" or name == "own" or name == "ref" or name == "span"
        or name == "const_span" or name == "array" or name == "str_buffer" or name == "atomic"
        or name == "Task" or name == "Option" or name == "Result" or name == "SoA" or name == "simd"
    )


function comptime_identifier_is_type_name(ctx: ref[lowering.LoweringContext], name: str) -> bool:
    if ctx.type_substitution.contains(name):
        return true
    if name == "str" or name == "type" or name == "dyn":
        return true
    if lowering.is_builtin_type_name(name):
        return true
    if comptime_generic_constructor_name(name):
        return true
    return (
        ctx.analysis.type_names.contains(name)
        or ctx.analysis.type_aliases.contains(name)
        or ctx.analysis.type_const_values.contains(name)
    )


function comptime_qualified_type_name_is_known(ctx: ref[lowering.LoweringContext], parts: span[str]) -> bool:
    if parts.len == 0:
        return false
    if parts.len == 1:
        return comptime_identifier_is_type_name(ctx, unsafe: read(parts.data + 0))
    if parts.len == 2:
        let alias = unsafe: read(parts.data + 0)
        let member = unsafe: read(parts.data + 1)
        let mod_ptr = ctx.analysis.imports.get(alias)
        if mod_ptr != null:
            match lowering.find_imported_analysis(ctx, unsafe: read(mod_ptr)):
                Option.some as owner:
                    let imported = owner.value
                    return (
                        imported.type_names.contains(member)
                        or imported.type_aliases.contains(member)
                        or imported.type_alias_types.contains(member)
                        or imported.type_const_values.contains(member)
                    )
                Option.none:
                    return false
        return lowering.local_nested_type(ctx, parts).is_some()
    return lowering.local_nested_type(ctx, parts).is_some()


function comptime_collect_member_parts(ep: ptr[ast.Expr], parts: ref[vec.Vec[str]]) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                parts.push(id.name)
                return true
            ast.Expr.expr_member_access as ma:
                if comptime_collect_member_parts(ma.receiver, parts):
                    parts.push(ma.member_name)
                    return true
                return false
            _:
                return false


function comptime_make_named_type_ref(
    parts: span[str],
    arguments: span[ast.TypeRef],
    line: ptr_uint,
    column: ptr_uint,
) -> ast.TypeRef:
    return ast.TypeRef(
        name = ast.QualifiedName(
            parts = parts,
            type_arguments = span[ast.TypeRef](),
            line = line,
            column = column,
        ),
        arguments = arguments,
        nullable = false,
        lifetime = Option[str].none,
        line = line,
        column = column,
        length = 0,
        lifetime_line = 0,
        lifetime_column = 0,
        fn_params = span[ast.Param](),
        fn_return = null,
        is_proc = false,
        is_fn = false,
        dyn_interface = ast.QualifiedName(
            parts = span[str](),
            type_arguments = span[ast.TypeRef](),
            line = 0,
            column = 0,
        ),
        is_dyn = false,
        is_tuple = false,
        tuple_field_names = span[str](),
    )


## Resolve a compile-time type expression (`Box`, `string.String`,
## `vec.Vec[int]`, or a primitive/type parameter) to its resolved type.
## Returns none for value expressions.
public function comptime_type_expr(ctx: ref[lowering.LoweringContext], ep: ptr[ast.Expr]) -> Option[types.Type]:
    var parts = vec.Vec[str].create()
    var arguments = span[ast.TypeRef]()
    var line: ptr_uint = 0
    var column: ptr_uint = 0
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                parts.push(id.name)
                line = id.line
                column = id.column
            ast.Expr.expr_member_access as ma:
                if not comptime_collect_member_parts(ep, ref_of(parts)):
                    return Option[types.Type].none
                line = ma.line
                column = ma.column
            ast.Expr.expr_specialization as sp:
                if not comptime_collect_member_parts(sp.callee, ref_of(parts)):
                    return Option[types.Type].none
                var args_vec = vec.Vec[ast.TypeRef].create()
                var ai: ptr_uint = 0
                while ai < sp.arguments.len:
                    let arg = read(sp.arguments.data + ai)
                    args_vec.push(read(arg.value))
                    ai += 1
                arguments = args_vec.as_span()
                match read(sp.callee):
                    ast.Expr.expr_member_access as callee_ma:
                        line = callee_ma.line
                        column = callee_ma.column
                    ast.Expr.expr_identifier as callee_id:
                        line = callee_id.line
                        column = callee_id.column
                    _:
                        pass
            _:
                return Option[types.Type].none
    let parts_span = parts.as_span()
    if parts.len > 0:
        let root = unsafe: read(parts_span.data + 0)
        match type_helpers.find_local_binding(ctx, root):
            Option.some:
                return Option[types.Type].none
            Option.none:
                pass
    if not comptime_qualified_type_name_is_known(ctx, parts_span):
        return Option[types.Type].none
    var tref = comptime_make_named_type_ref(parts_span, arguments, line, column)
    let ty = lowering.resolve_type_ref(ctx, ptr_of(tref))
    if types.is_error(ty):
        return Option[types.Type].none
    return Option[types.Type].some(value = lowering.qualify_type(ctx, ty))


function comptime_analysis_binding_type(
    ctx: ref[lowering.LoweringContext],
    binding_id: ptr_uint,
) -> Option[types.Type]:
    var i: ptr_uint = 0
    while i < ctx.analysis.binding_types.len:
        let entry_ptr = ctx.analysis.binding_types.get(i) else:
            break
        let entry = unsafe: read(entry_ptr)
        if entry.id == binding_id:
            return Option[types.Type].some(value = entry.ty)
        i += 1
    return Option[types.Type].none


## Resolve a bare identifier to a compile-time type value: an in-scope generic
## type parameter (via the active substitution), a primitive/`str` type name,
## or a declared/imported type name.  Returns none for ordinary value
## identifiers.
public function comptime_identifier_type(
    ctx: ref[lowering.LoweringContext],
    ep: ptr[ast.Expr],
    name: str,
) -> Option[types.Type]:
    let site_ptr = ctx.identifier_bindings.get(unsafe: reinterpret[ptr_uint](ep))
    if site_ptr != null:
        let site_id = unsafe: read(site_ptr)
        match comptime_analysis_binding_type(ctx, site_id):
            Option.some as site_ty:
                match site_ty.value:
                    types.Type.ty_type_meta:
                        pass
                    _:
                        return Option[types.Type].none
            Option.none:
                pass
    match type_helpers.find_local_binding(ctx, name):
        Option.some:
            return Option[types.Type].none
        Option.none:
            pass
    let value_ty_ptr = ctx.analysis.value_types.get(name)
    if value_ty_ptr != null:
        match unsafe: read(value_ty_ptr):
            types.Type.ty_type_meta:
                pass
            _:
                return Option[types.Type].none
    let subst = ctx.type_substitution.get(name)
    if subst != null:
        return Option[types.Type].some(value = unsafe: read(subst))
    if name == "str":
        return Option[types.Type].some(value = types.Type.ty_str)
    if (
        types.is_numeric_name(name)
        or types.is_integer_name(name)
        or name == "float"
        or name == "double"
        or name == "bool"
        or name == "char"
        or name == "void"
        or name == "cstr"
    ):
        return Option[types.Type].some(value = types.primitive(name))
    if not comptime_identifier_is_type_name(ctx, name):
        return Option[types.Type].none
    var parts = vec.Vec[str].create()
    parts.push(name)
    var tref = comptime_make_named_type_ref(parts.as_span(), span[ast.TypeRef](), 0, 0)
    let ty = lowering.resolve_type_ref(ctx, ptr_of(tref))
    if types.is_error(ty):
        return Option[types.Type].none
    return Option[types.Type].some(value = ty)


public function comptime_expr_to_type(ctx: ref[lowering.LoweringContext], ep: ptr[ast.Expr]) -> types.Type:
    match comptime_type_expr(ctx, ep):
        Option.some as ty:
            return ty.value
        Option.none:
            return types.Type.ty_error
