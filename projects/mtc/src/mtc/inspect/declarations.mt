## Declaration serialization for `mtc.inspect.v1`.
##
## Declarations keep source order; fields, parameters, enum members, variant
## arms, and attributes preserve their authored order.  Every declaration and
## member carries a real source range, documentation comment text, qualified
## identity, visibility, and validated attributes.

import std.string as string
import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.attributes as attr_meta
import mtc.inspect.attributes as inspect_attributes
import mtc.inspect.context as inspect_ctx
import mtc.inspect.json as inspect_json
import mtc.inspect.source as inspect_source
import mtc.inspect.types as inspect_types


public function visibility_text(visible: bool) -> str:
    return if visible: "public" else: "private"


function first_attribute_line(attrs: span[ast.AttributeApplication], fallback: ptr_uint) -> ptr_uint:
    var result = fallback
    var index: ptr_uint = 0
    while index < attrs.len:
        let attr = unsafe: read(attrs.data + index)
        if attr.line > 0 and (result == fallback or attr.line < result):
            result = attr.line
        index += 1
    return result


function write_doc_and_range_at(
    output: ref[string.String],
    first: ref[bool],
    view: ref[inspect_source.SourceView],
    line: ptr_uint,
    column: ptr_uint,
    end_line: ptr_uint,
    attrs: span[ast.AttributeApplication],
) -> void:
    inspect_json.key(output, first, "doc")
    let anchor = first_attribute_line(attrs, line)
    var doc = inspect_source.doc_comment(view, anchor)
    defer: doc.release()
    inspect_json.value_string(output, doc.as_str())
    inspect_json.key(output, first, "range")
    let start_offset = inspect_source.position_offset(view, line, column)
    let end_offset = inspect_source.line_end_offset(view, end_line)
    inspect_source.write_range(output, view, start_offset, end_offset)


function qualified_with_prefix(module_name: str, prefix: str, name: str) -> string.String:
    var result = string.String.create()
    result.append(module_name)
    result.push_byte(46)
    result.append(prefix)
    result.append(name)
    return result


function write_generics(
    output: ref[string.String],
    first: ref[bool],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    type_params: span[ast.TypeParam],
    lifetime_params: span[str],
) -> void:
    inspect_json.key(output, first, "generics")
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var index: ptr_uint = 0
    while index < type_params.len:
        let param = unsafe: read(type_params.data + index)
        if emitted > 0:
            output.push_byte(44)
        emitted += 1
        output.push_byte(123)
        var inner = true
        inspect_json.key_string(output, ref_of(inner), "name", param.name)
        let kind = if param.is_lifetime: "lifetime" else: if param.is_value: "value" else: "type"
        inspect_json.key_string(output, ref_of(inner), "kind", kind)
        inspect_json.key(output, ref_of(inner), "constraints")
        output.push_byte(91)
        var cindex: ptr_uint = 0
        while cindex < param.constraints.len:
            if cindex > 0:
                output.push_byte(44)
            let constraint = unsafe: read(param.constraints.data + cindex)
            inspect_types.write_interface_reference(
                output, ctx, module_name, file, constraint.interface_ref, type_params, 0
            )
            cindex += 1
        output.push_byte(93)
        inspect_json.key(output, ref_of(inner), "value_type")
        let value_type_ptr = param.value_type
        if value_type_ptr != null:
            let value_type = unsafe: read(value_type_ptr)
            inspect_types.write_type(output, ctx, module_name, file, value_type, type_params, 0)
        else:
            inspect_json.value_null(output)
        if param.line > 0 and param.column > 0:
            inspect_json.key(output, ref_of(inner), "range")
            inspect_source.write_range(
                output,
                view,
                inspect_source.position_offset(view, param.line, param.column),
                inspect_source.line_end_offset(view, param.line),
            )
        else:
            inspect_json.key_null(output, ref_of(inner), "range")
        output.push_byte(125)
        index += 1
    index = 0
    while index < lifetime_params.len:
        if emitted > 0:
            output.push_byte(44)
        emitted += 1
        output.append("{\"name\":")
        let name = unsafe: read(lifetime_params.data + index)
        inspect_json.value_string(output, name)
        output.append(",\"kind\":\"lifetime\",\"constraints\":[],\"value_type\":null,\"range\":null}")
        index += 1
    output.push_byte(93)


function write_params(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    owner_qualified: str,
    params: span[ast.Param],
    type_params: span[ast.TypeParam],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < params.len:
        if index > 0:
            output.push_byte(44)
        let param = unsafe: read(params.data + index)
        output.push_byte(123)
        var first = true
        inspect_json.key_string(output, ref_of(first), "name", param.name)
        var qualified = string.String.create()
        defer: qualified.release()
        qualified.append(owner_qualified)
        qualified.push_byte(46)
        qualified.append(param.name)
        inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
        inspect_json.key(output, ref_of(first), "type")
        inspect_types.write_type(output, ctx, module_name, file, param.param_type, type_params, 0)
        inspect_json.key_bool(output, ref_of(first), "has_default", param.default_value != null)
        inspect_json.key(output, ref_of(first), "range")
        let start = inspect_source.position_offset(view, param.line, param.column)
        let end = inspect_source.line_end_offset(view, param.line)
        inspect_source.write_range(output, view, start, end)
        output.push_byte(125)
        index += 1
    output.push_byte(93)


function write_field(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    owner_qualified: str,
    field: ast.Field,
    type_params: span[ast.TypeParam],
    path: str,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", field.name)
    var qualified = string.String.create()
    defer: qualified.release()
    qualified.append(owner_qualified)
    qualified.push_byte(46)
    qualified.append(field.name)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(field.visibility))
    inspect_json.key(output, ref_of(first), "type")
    inspect_types.write_type(output, ctx, module_name, file, field.field_type, type_params, 0)
    write_doc_and_range_at(
        output, ref_of(first), view, field.line, field.column, field.line, field.attributes
    )
    inspect_json.key(output, ref_of(first), "attributes")
    inspect_attributes.write_attribute_list(
        output, ctx, module_name, file, view, "field", field.line, field.column,
        field.attributes, path,
    )
    output.push_byte(125)


function write_fields(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    owner_qualified: str,
    fields: span[ast.Field],
    type_params: span[ast.TypeParam],
    path: str,
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < fields.len:
        if index > 0:
            output.push_byte(44)
        let field = unsafe: read(fields.data + index)
        write_field(output, ctx, module_name, file, view, owner_qualified, field, type_params, path)
        index += 1
    output.push_byte(93)


function write_implements(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    impl_list: span[ast.QualifiedName],
    type_params: span[ast.TypeParam],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < impl_list.len:
        if index > 0:
            output.push_byte(44)
        let name = unsafe: read(impl_list.data + index)
        inspect_types.write_interface_reference(output, ctx, module_name, file, name, type_params, 0)
        index += 1
    output.push_byte(93)


function write_nested_types(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    nested: span[ast.Decl],
    local_prefix: str,
) -> void:
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var index: ptr_uint = 0
    while index < nested.len:
        let item = unsafe: read(nested.data + index)
        if can_emit_decl(item):
            if emitted > 0:
                output.push_byte(44)
            emitted += 1
            write_decl(output, ctx, entry, view, item, local_prefix)
        index += 1
    output.push_byte(93)


function write_struct_body_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    name: str,
    type_params: span[ast.TypeParam],
    lifetime_params: span[str],
    impl_list: span[ast.QualifiedName],
    fields: span[ast.Field],
    nested_types: span[ast.Decl],
    struct_events: span[ast.Decl],
    attrs: span[ast.AttributeApplication],
    visibility: bool,
    line: ptr_uint,
    column: ptr_uint,
    kind: str,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    var qualified = qualified_with_prefix(module_name, qualified_prefix, name)
    defer: qualified.release()
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "kind", kind)
    inspect_json.key_string(output, ref_of(first), "name", name)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(visibility))
    write_generics(
        output, ref_of(first), ctx, module_name, file, view, type_params, lifetime_params
    )
    inspect_json.key(output, ref_of(first), "implements")
    write_implements(output, ctx, module_name, file, impl_list, type_params)
    write_doc_and_range_at(
        output, ref_of(first), view, line, column,
        inspect_source.block_end_line(view, line), attrs,
    )
    inspect_json.key(output, ref_of(first), "attributes")
    inspect_attributes.write_attribute_list(
        output, ctx, module_name, file, view, kind, line, column, attrs, path
    )
    inspect_json.key(output, ref_of(first), "fields")
    write_fields(
        output, ctx, module_name, file, view, qualified.as_str(), fields, type_params, path
    )
    inspect_json.key(output, ref_of(first), "nested_types")
    var local_prefix = nested_prefix(module_name, qualified.as_str(), qualified_prefix, name)
    defer: local_prefix.release()
    write_nested_types(output, ctx, entry, view, nested_types, local_prefix.as_str())
    inspect_json.key(output, ref_of(first), "events")
    write_nested_types(output, ctx, entry, view, struct_events, local_prefix.as_str())
    output.push_byte(125)


function nested_prefix(module_name: str, qualified: str, parent_prefix: str, name: str) -> string.String:
    let _ = qualified
    var result = string.String.create()
    result.append(parent_prefix)
    result.append(name)
    result.push_byte(46)
    return result


function write_struct_like(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    match decl:
        ast.Decl.decl_struct as item:
            write_struct_body_decl(
                output, ctx, entry, view, item.name, item.type_params, item.lifetime_params,
                item.impl_list, item.struct_fields, item.nested_types, item.struct_events,
                item.struct_attrs, item.visibility, item.line, item.column, "struct",
                qualified_prefix,
            )
        ast.Decl.decl_union as item:
            write_struct_body_decl(
                output, ctx, entry, view, item.name, span[ast.TypeParam](),
                span[str](), span[ast.QualifiedName](), item.union_fields,
                span[ast.Decl](), span[ast.Decl](), item.union_attrs,
                item.visibility, item.line, item.column, "union", qualified_prefix,
            )
        _:
            pass


function write_enum_value(
    output: ref[string.String],
    first: ref[bool],
    member: ast.EnumMember,
) -> void:
    inspect_json.key_bool(output, first, "explicit", member.value_explicit)
    inspect_json.key(output, first, "value")
    let value_opt = member.value
    if value_opt == null:
        inspect_json.value_null(output)
        return
    let value = unsafe: read(value_opt)
    match value:
        ast.Expr.expr_integer_literal as literal:
            inspect_json.value_long(output, literal.value)
        ast.Expr.expr_unary_op as unary:
            let operand = unsafe: read(unary.operand)
            match operand:
                ast.Expr.expr_integer_literal as literal:
                    if unary.operator.equal("-"):
                        inspect_json.value_long(output, -literal.value)
                    else:
                        inspect_json.value_null(output)
                _:
                    inspect_json.value_null(output)
        _:
            inspect_json.value_null(output)


function write_enum_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    is_flags: bool,
    qualified_prefix: str,
) -> void:
    let _ = is_flags
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    var kind = "enum"
    var name = ""
    var backing_opt: ptr[ast.TypeRef]?= null
    var attrs = span[ast.AttributeApplication]()
    var visibility = false
    var line: ptr_uint = 0
    var column: ptr_uint = 0
    var members = span[ast.EnumMember]()
    match decl:
        ast.Decl.decl_enum as item:
            kind = "enum"
            name = item.name
            visibility = item.visibility
            attrs = item.enum_attrs
            line = item.line
            column = item.column
            members = item.enum_members
            backing_opt = item.backing_type
        ast.Decl.decl_flags as item:
            kind = "flags"
            name = item.name
            visibility = item.visibility
            attrs = item.flags_attrs
            line = item.line
            column = item.column
            members = item.flags_members
            backing_opt = item.backing_type
        _:
            pass
    var qualified = qualified_with_prefix(module_name, qualified_prefix, name)
    defer: qualified.release()
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "kind", kind)
    inspect_json.key_string(output, ref_of(first), "name", name)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(visibility))
    inspect_json.key(output, ref_of(first), "backing_type")
    if backing_opt != null:
        let backing = unsafe: read(backing_opt)
        inspect_types.write_type(output, ctx, module_name, file, backing, span[ast.TypeParam](), 0)
    else:
        inspect_types.write_primitive_type(output, "int")
    write_doc_and_range_at(
        output, ref_of(first), view, line, column,
        inspect_source.block_end_line(view, line), attrs,
    )
    inspect_json.key(output, ref_of(first), "attributes")
    inspect_attributes.write_attribute_list(
        output, ctx, module_name, file, view, kind, line, column, attrs, path
    )
    inspect_json.key(output, ref_of(first), "members")
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < members.len:
        if index > 0:
            output.push_byte(44)
        let member = unsafe: read(members.data + index)
        output.push_byte(123)
        var inner = true
        inspect_json.key_string(output, ref_of(inner), "name", member.name)
        var member_qualified = qualified_with_prefix(module_name, qualified_prefix, name)
        defer: member_qualified.release()
        member_qualified.push_byte(46)
        member_qualified.append(member.name)
        inspect_json.key_string(output, ref_of(inner), "qualified_name", member_qualified.as_str())
        write_enum_value(output, ref_of(inner), member)
        inspect_json.key(output, ref_of(inner), "doc")
        var doc = inspect_source.doc_comment(view, member.line)
        defer: doc.release()
        inspect_json.value_string(output, doc.as_str())
        inspect_json.key(output, ref_of(inner), "range")
        inspect_source.write_range(
            output, view,
            inspect_source.position_offset(view, member.line, member.column),
            inspect_source.line_end_offset(view, member.line),
        )
        output.push_byte(125)
        index += 1
    output.push_byte(93)
    output.push_byte(125)


function find_variant_arm_line(
    view: ref[inspect_source.SourceView],
    start_line: ptr_uint,
    end_line: ptr_uint,
    arm_name: str,
) -> ptr_uint:
    var line = start_line
    while line <= end_line:
        let text = inspect_source.line_text(view, line)
        let trimmed = text.trim_ascii_whitespace()
        if trimmed.len > 0 and trimmed.byte_at(0) != 35 and trimmed.starts_with(arm_name):
            if trimmed.len == arm_name.len:
                return line
            let next = trimmed.byte_at(arm_name.len)
            if next == 40 or next == 32 or next == 9 or next == 58:
                return line
        line += 1
    return 0


function write_variant_arm(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    owner_qualified: str,
    arm: ast.VariantArm,
    arm_line: ptr_uint,
    type_params: span[ast.TypeParam],
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", arm.name)
    var qualified = string.String.create()
    defer: qualified.release()
    qualified.append(owner_qualified)
    qualified.push_byte(46)
    qualified.append(arm.name)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    inspect_json.key(output, ref_of(first), "doc")
    var doc = inspect_source.doc_comment(view, arm_line)
    defer: doc.release()
    inspect_json.value_string(output, doc.as_str())
    inspect_json.key(output, ref_of(first), "range")
    let line_text_value = inspect_source.line_text(view, arm_line)
    let start_offset = inspect_source.line_start_offset(view, arm_line) + inspect_source.leading_spaces(line_text_value)
    let end_offset = inspect_source.line_end_offset(view, arm_line)
    inspect_source.write_range(output, view, start_offset, end_offset)
    inspect_json.key(output, ref_of(first), "payload")
    write_fields(
        output, ctx, module_name, file, view, qualified.as_str(), arm.arm_fields, type_params, path
    )
    output.push_byte(125)


function write_variant_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_variant as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            let end_line = inspect_source.block_end_line(view, item.line)
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "variant")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            write_generics(
                output, ref_of(first), ctx, module_name, file, view, item.type_params, span[str]()
            )
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column, end_line, item.variant_attrs
            )
            inspect_json.key(output, ref_of(first), "attributes")
            inspect_attributes.write_attribute_list(
                output, ctx, module_name, file, view, "variant", item.line, item.column,
                item.variant_attrs, path,
            )
            inspect_json.key(output, ref_of(first), "arms")
            output.push_byte(91)
            var search_line = item.line + 1
            var index: ptr_uint = 0
            while index < item.variant_arms.len:
                if index > 0:
                    output.push_byte(44)
                let arm = unsafe: read(item.variant_arms.data + index)
                var arm_line = find_variant_arm_line(view, search_line, end_line, arm.name)
                if arm_line == 0:
                    arm_line = item.line
                else:
                    search_line = arm_line + 1
                write_variant_arm(
                    output, ctx, entry, view, qualified.as_str(), arm, arm_line, item.type_params
                )
                index += 1
            output.push_byte(93)
            output.push_byte(125)
        _:
            pass


function write_foreign_params(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    owner_qualified: str,
    params: span[ast.ForeignParam],
    type_params: span[ast.TypeParam],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < params.len:
        if index > 0:
            output.push_byte(44)
        let param = unsafe: read(params.data + index)
        output.push_byte(123)
        var first = true
        inspect_json.key_string(output, ref_of(first), "name", param.name)
        inspect_json.key(output, ref_of(first), "type")
        inspect_types.write_type(output, ctx, module_name, file, param.param_type, type_params, 0)
        inspect_json.key_string(output, ref_of(first), "mode", foreign_mode_text(param.param_mode))
        inspect_json.key_bool(output, ref_of(first), "has_default", false)
        inspect_json.key_null(output, ref_of(first), "range")
        output.push_byte(125)
        index += 1
    output.push_byte(93)


function foreign_mode_text(mode: ast.ForeignParamMode) -> str:
    match mode:
        ast.ForeignParamMode.fmode_out:
            return "out"
        ast.ForeignParamMode.fmode_in:
            return "in"
        ast.ForeignParamMode.fmode_inout:
            return "inout"
        ast.ForeignParamMode.fmode_consuming:
            return "consuming"
        _:
            return "plain"


function write_function_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_function as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "function")
            inspect_json.key_string(output, ref_of(first), "flavor", "milk")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            inspect_json.key_bool(output, ref_of(first), "is_async", item.is_async)
            inspect_json.key_bool(output, ref_of(first), "is_const", item.is_const)
            inspect_json.key_bool(output, ref_of(first), "variadic", false)
            inspect_json.key_bool(output, ref_of(first), "has_body", item.body != null)
            write_generics(
                output, ref_of(first), ctx, module_name, file, view, item.type_params, span[str]()
            )
            inspect_json.key(output, ref_of(first), "parameters")
            write_params(
                output, ctx, module_name, file, view, qualified.as_str(),
                item.method_params, item.type_params,
            )
            inspect_json.key(output, ref_of(first), "return_type")
            let return_type_opt = item.return_type
            if return_type_opt != null:
                let return_type = unsafe: read(return_type_opt)
                inspect_types.write_type(output, ctx, module_name, file, return_type, item.type_params, 0)
            else:
                inspect_types.write_primitive_type(output, "void")
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column,
                inspect_source.block_end_line(view, item.line), item.attributes,
            )
            inspect_json.key(output, ref_of(first), "attributes")
            if item.type_params.len > 0:
                inspect_attributes.check_generic_contracts(ctx, path, item.attributes)
            inspect_attributes.write_attribute_list(
                output, ctx, module_name, file, view, "function", item.line, item.column,
                item.attributes, path,
            )
            output.push_byte(125)
        ast.Decl.decl_extern_function as item:
            write_external_function(
                output, ctx, entry, view, item.name, item.type_params, item.extern_params,
                item.return_type, item.variadic, item.attrs, true, item.line,
                qualified_prefix,
            )
        ast.Decl.decl_foreign_function as item:
            write_external_function(
                output, ctx, entry, view, item.name, item.type_params, item.foreign_params,
                item.return_type, item.variadic, item.attrs, item.visibility, item.line,
                qualified_prefix,
            )
        _:
            pass


function write_external_function(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    name: str,
    type_params: span[ast.TypeParam],
    params: span[ast.ForeignParam],
    return_type: ptr[ast.TypeRef]?,
    variadic: bool,
    attrs: span[ast.AttributeApplication],
    visibility: bool,
    line: ptr_uint,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    var qualified = qualified_with_prefix(module_name, qualified_prefix, name)
    defer: qualified.release()
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "kind", "function")
    inspect_json.key_string(output, ref_of(first), "flavor", "external")
    inspect_json.key_string(output, ref_of(first), "name", name)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(visibility))
    inspect_json.key_bool(output, ref_of(first), "is_async", false)
    inspect_json.key_bool(output, ref_of(first), "is_const", false)
    inspect_json.key_bool(output, ref_of(first), "variadic", variadic)
    inspect_json.key_bool(output, ref_of(first), "has_body", false)
    write_generics(output, ref_of(first), ctx, module_name, file, view, type_params, span[str]())
    inspect_json.key(output, ref_of(first), "parameters")
    write_foreign_params(
        output, ctx, module_name, file, view, qualified.as_str(), params, type_params
    )
    inspect_json.key(output, ref_of(first), "return_type")
    if return_type != null:
        let resolved_return = unsafe: read(return_type)
        inspect_types.write_type(output, ctx, module_name, file, resolved_return, type_params, 0)
    else:
        inspect_types.write_primitive_type(output, "void")
    write_doc_and_range_at(output, ref_of(first), view, line, 1, line, attrs)
    inspect_json.key(output, ref_of(first), "attributes")
    inspect_attributes.write_attribute_list(
        output, ctx, module_name, file, view, "external function", line, 1, attrs, path
    )
    output.push_byte(125)


function write_const_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_const as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            let end_line = if item.block_body != null: inspect_source.block_end_line(view, item.line) else: item.line
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "const")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            inspect_json.key(output, ref_of(first), "type")
            let const_type = unsafe: read(item.const_type)
            inspect_types.write_type(output, ctx, module_name, file, const_type, span[ast.TypeParam](), 0)
            inspect_json.key_bool(output, ref_of(first), "has_block_body", item.block_body != null)
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column, end_line, item.attributes
            )
            inspect_json.key(output, ref_of(first), "attributes")
            inspect_attributes.write_attribute_list(
                output, ctx, module_name, file, view, "const", item.line, item.column,
                item.attributes, path,
            )
            output.push_byte(125)
        _:
            pass


function write_var_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_var as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "var")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            inspect_json.key_bool(output, ref_of(first), "is_external", item.is_external)
            inspect_json.key(output, ref_of(first), "type")
            let var_type_opt = item.var_type
            if var_type_opt != null:
                let var_type = unsafe: read(var_type_opt)
                inspect_types.write_type(output, ctx, module_name, file, var_type, span[ast.TypeParam](), 0)
            else:
                inspect_json.value_null(output)
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column, item.line, item.attributes
            )
            inspect_json.key(output, ref_of(first), "attributes")
            let var_target_kind = if item.is_external: "external var" else: "var"
            inspect_attributes.write_attribute_list(
                output, ctx, module_name, file, view, var_target_kind, item.line, item.column,
                item.attributes, path,
            )
            output.push_byte(125)
        _:
            pass


function write_event_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_event as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "event")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            inspect_json.key_int(output, ref_of(first), "capacity", item.capacity)
            inspect_json.key(output, ref_of(first), "payload_type")
            let payload_opt = item.payload_type
            if payload_opt != null:
                let payload = unsafe: read(payload_opt)
                inspect_types.write_type(output, ctx, module_name, file, payload, span[ast.TypeParam](), 0)
            else:
                inspect_json.value_null(output)
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column, item.line, item.attrs
            )
            inspect_json.key(output, ref_of(first), "attributes")
            inspect_attributes.write_attribute_list(
                output, ctx, module_name, file, view, "event", item.line, item.column,
                item.attrs, path,
            )
            output.push_byte(125)
        _:
            pass


function write_type_alias_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    match decl:
        ast.Decl.decl_type_alias as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "type_alias")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            inspect_json.key(output, ref_of(first), "target")
            let target = unsafe: read(item.target)
            inspect_types.write_type(output, ctx, module_name, file, target, span[ast.TypeParam](), 0)
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column, item.line,
                span[ast.AttributeApplication](),
            )
            inspect_json.key(output, ref_of(first), "attributes")
            output.append("[]")
            output.push_byte(125)
        _:
            pass


function write_opaque_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    match decl:
        ast.Decl.decl_opaque as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "opaque")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            inspect_json.key(output, ref_of(first), "implements")
            write_implements(
                output, ctx, module_name, file, item.opaque_implements, span[ast.TypeParam]()
            )
            inspect_json.key(output, ref_of(first), "c_name")
            match item.c_name:
                Option.some as c_name:
                    inspect_json.value_string(output, c_name.value)
                Option.none:
                    inspect_json.value_null(output)
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column, item.line,
                span[ast.AttributeApplication](),
            )
            inspect_json.key(output, ref_of(first), "attributes")
            output.append("[]")
            output.push_byte(125)
        _:
            pass


function write_interface_method(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    owner_qualified: str,
    method: ast.InterfaceMethod,
    type_params: span[ast.TypeParam],
    path: str,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "kind", "method")
    inspect_json.key_string(output, ref_of(first), "name", method.name)
    var qualified = string.String.create()
    defer: qualified.release()
    qualified.append(owner_qualified)
    qualified.push_byte(46)
    qualified.append(method.name)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    inspect_json.key_bool(output, ref_of(first), "is_async", method.is_async)
    inspect_json.key_string(output, ref_of(first), "method_kind", method_kind_text(method.method_kind))
    inspect_json.key(output, ref_of(first), "parameters")
    write_params(
        output, ctx, module_name, file, view, qualified.as_str(), method.method_params, type_params
    )
    inspect_json.key(output, ref_of(first), "return_type")
    let method_return_opt = method.return_type
    if method_return_opt != null:
        let return_type = unsafe: read(method_return_opt)
        inspect_types.write_type(output, ctx, module_name, file, return_type, type_params, 0)
    else:
        inspect_types.write_primitive_type(output, "void")
    write_doc_and_range_at(
        output, ref_of(first), view, method.line, method.column, method.line, method.attributes
    )
    inspect_json.key(output, ref_of(first), "attributes")
    inspect_attributes.write_attribute_list(
        output, ctx, module_name, file, view, "interface method", method.line, method.column,
        method.attributes, path,
    )
    output.push_byte(125)


function method_kind_text(kind: ast.MethodKind) -> str:
    match kind:
        ast.MethodKind.mk_editable:
            return "editable"
        ast.MethodKind.mk_static:
            return "static"
        _:
            return "plain"


function write_interface_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_interface as item:
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "interface")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            write_generics(
                output, ref_of(first), ctx, module_name, file, view, item.type_params, span[str]()
            )
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column,
                inspect_source.block_end_line(view, item.line), span[ast.AttributeApplication](),
            )
            inspect_json.key(output, ref_of(first), "attributes")
            output.append("[]")
            inspect_json.key(output, ref_of(first), "methods")
            output.push_byte(91)
            var index: ptr_uint = 0
            while index < item.interface_methods.len:
                if index > 0:
                    output.push_byte(44)
                let method = unsafe: read(item.interface_methods.data + index)
                write_interface_method(
                    output, ctx, module_name, file, view, qualified.as_str(), method,
                    item.type_params, path,
                )
                index += 1
            output.push_byte(93)
            output.push_byte(125)
        _:
            pass


function type_ref_written_name(tref: ast.TypeRef) -> string.String:
    var result = string.String.create()
    if tref.is_fn:
        result.append("fn")
        return result
    if tref.is_proc:
        result.append("proc")
        return result
    if tref.is_dyn:
        result.append("dyn")
        return result
    if tref.is_tuple:
        result.append("tuple")
        return result
    var index: ptr_uint = 0
    while index < tref.name.parts.len:
        if index > 0:
            result.push_byte(46)
        result.append(unsafe: read(tref.name.parts.data + index))
        index += 1
    if result.len() == 0:
        result.append("type")
    return result


function write_extending_method(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    owner_qualified: str,
    method: ast.Method,
    receiver_generic: bool,
    path: str,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "kind", "method")
    inspect_json.key_string(output, ref_of(first), "name", method.name)
    var qualified = string.String.create()
    defer: qualified.release()
    qualified.append(owner_qualified)
    qualified.push_byte(46)
    qualified.append(method.name)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(method.visibility))
    inspect_json.key_bool(output, ref_of(first), "is_async", method.is_async)
    inspect_json.key_bool(output, ref_of(first), "is_const", method.is_const)
    inspect_json.key_string(output, ref_of(first), "method_kind", method_kind_text(method.method_kind))
    write_generics(
        output, ref_of(first), ctx, module_name, file, view, method.type_params, span[str]()
    )
    inspect_json.key(output, ref_of(first), "parameters")
    write_params(
        output, ctx, module_name, file, view, qualified.as_str(), method.method_params,
        method.type_params,
    )
    inspect_json.key(output, ref_of(first), "return_type")
    let method_return_opt = method.return_type
    if method_return_opt != null:
        let return_type = unsafe: read(method_return_opt)
        inspect_types.write_type(output, ctx, module_name, file, return_type, method.type_params, 0)
    else:
        inspect_types.write_primitive_type(output, "void")
    write_doc_and_range_at(
        output, ref_of(first), view, method.line, method.column,
        inspect_source.block_end_line(view, method.line), method.attributes,
    )
    inspect_json.key(output, ref_of(first), "attributes")
    if receiver_generic or method.type_params.len > 0:
        inspect_attributes.check_generic_contracts(ctx, path, method.attributes)
    inspect_attributes.write_attribute_list(
        output, ctx, module_name, file, view, "method", method.line, method.column,
        method.attributes, path,
    )
    output.push_byte(125)


function write_extending_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_extending_block as item:
            var target_name = type_ref_written_name(unsafe: read(item.type_name))
            defer: target_name.release()
            var qualified = qualified_with_prefix(module_name, qualified_prefix, target_name.as_str())
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "extending")
            inspect_json.key_string(output, ref_of(first), "name", target_name.as_str())
            var extending_qualified = string.String.create()
            defer: extending_qualified.release()
            extending_qualified.append(qualified.as_str())
            extending_qualified.append(".extending")
            inspect_json.key_string(output, ref_of(first), "qualified_name", extending_qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", "public")
            inspect_json.key(output, ref_of(first), "target")
            write_type_for_target(output, ctx, module_name, file, unsafe: read(item.type_name))
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column,
                inspect_source.block_end_line(view, item.line),
                span[ast.AttributeApplication](),
            )
            inspect_json.key(output, ref_of(first), "attributes")
            output.append("[]")
            inspect_json.key(output, ref_of(first), "methods")
            output.push_byte(91)
            let type_tref = unsafe: read(item.type_name)
            let receiver_generic = type_tref.arguments.len > 0 or type_tref.name.type_arguments.len > 0
            var index: ptr_uint = 0
            while index < item.methods.len:
                if index > 0:
                    output.push_byte(44)
                let method = unsafe: read(item.methods.data + index)
                write_extending_method(
                    output, ctx, module_name, file, view, qualified.as_str(), method,
                    receiver_generic, path,
                )
                index += 1
            output.push_byte(93)
            output.push_byte(125)
        _:
            pass


function write_type_for_target(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
) -> void:
    inspect_types.write_type(output, ctx, module_name, file, tref, span[ast.TypeParam](), 0)


function write_attribute_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> void:
    let loaded = unsafe: read(entry)
    let module_name = loaded.name
    let file = unsafe: read(loaded.loaded).source_file
    let path = loaded.path_rel.as_str()
    match decl:
        ast.Decl.decl_attribute as item:
            if attr_meta.is_reserved_contract_name(item.name):
                var reserved = string.String.create()
                defer: reserved.release()
                reserved.append("attribute '")
                reserved.append(item.name)
                reserved.append("' is reserved for a compiler contract and cannot be declared")
                inspect_ctx.fail(
                    ctx, path, item.line, item.column, "inspect/attribute", reserved.as_str()
                )
            var qualified = qualified_with_prefix(module_name, qualified_prefix, item.name)
            defer: qualified.release()
            output.push_byte(123)
            var first = true
            inspect_json.key_string(output, ref_of(first), "kind", "attribute")
            inspect_json.key_string(output, ref_of(first), "name", item.name)
            inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
            inspect_json.key_string(output, ref_of(first), "visibility", visibility_text(item.visibility))
            inspect_json.key(output, ref_of(first), "targets")
            output.push_byte(91)
            var index: ptr_uint = 0
            while index < item.targets.len:
                if index > 0:
                    output.push_byte(44)
                inspect_json.value_string(output, unsafe: read(item.targets.data + index))
                index += 1
            output.push_byte(93)
            inspect_json.key(output, ref_of(first), "parameters")
            write_params(
                output, ctx, module_name, file, view, qualified.as_str(), item.attr_params,
                span[ast.TypeParam](),
            )
            inspect_json.key(output, ref_of(first), "attributes")
            output.append("[]")
            write_doc_and_range_at(
                output, ref_of(first), view, item.line, item.column, item.line,
                span[ast.AttributeApplication](),
            )
            output.push_byte(125)
        _:
            pass


## Serialize one declaration; returns false for forms with no serialized
## representation (imports/directives/static_assert/when are handled as module
## metadata or intentionally omitted).
public function write_decl(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
    decl: ast.Decl,
    qualified_prefix: str,
) -> bool:
    match decl:
        ast.Decl.decl_struct:
            write_struct_like(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_union:
            write_struct_like(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_enum:
            write_enum_decl(output, ctx, entry, view, decl, false, qualified_prefix)
            return true
        ast.Decl.decl_flags:
            write_enum_decl(output, ctx, entry, view, decl, true, qualified_prefix)
            return true
        ast.Decl.decl_variant:
            write_variant_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_function:
            write_function_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_extern_function:
            write_function_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_foreign_function:
            write_function_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_const:
            write_const_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_var:
            write_var_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_event:
            write_event_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_type_alias:
            write_type_alias_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_opaque:
            write_opaque_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_interface:
            write_interface_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_extending_block:
            write_extending_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        ast.Decl.decl_attribute:
            write_attribute_decl(output, ctx, entry, view, decl, qualified_prefix)
            return true
        _:
            return false


## True for declaration forms this contract serializes.
function can_emit_decl(decl: ast.Decl) -> bool:
    match decl:
        ast.Decl.decl_struct:
            return true
        ast.Decl.decl_union:
            return true
        ast.Decl.decl_enum:
            return true
        ast.Decl.decl_flags:
            return true
        ast.Decl.decl_variant:
            return true
        ast.Decl.decl_function:
            return true
        ast.Decl.decl_extern_function:
            return true
        ast.Decl.decl_foreign_function:
            return true
        ast.Decl.decl_const:
            return true
        ast.Decl.decl_var:
            return true
        ast.Decl.decl_event:
            return true
        ast.Decl.decl_type_alias:
            return true
        ast.Decl.decl_opaque:
            return true
        ast.Decl.decl_interface:
            return true
        ast.Decl.decl_extending_block:
            return true
        ast.Decl.decl_attribute:
            return true
        _:
            return false


## Emit the JSON array of top-level declarations for one module.
public function write_module_declarations(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
    view: ref[inspect_source.SourceView],
) -> void:
    let loaded = unsafe: read(entry)
    let file = unsafe: read(loaded.loaded).source_file
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var index: ptr_uint = 0
    while index < file.declarations.len:
        let decl = unsafe: read(file.declarations.data + index)
        if can_emit_decl(decl):
            if emitted > 0:
                output.push_byte(44)
            emitted += 1
            write_decl(output, ctx, entry, view, decl, "")
        index += 1
    output.push_byte(93)
