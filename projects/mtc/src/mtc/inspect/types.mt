## Structural type serialization for `mtc.inspect.v1`.
##
## Types are emitted as structured objects rather than opaque strings so that
## aliases, generic parameters, builtin references/pointers, and same-named
## declarations from different modules remain distinguishable.

import std.string as string
import std.vec as vec

import mtc.parser.ast as ast
import mtc.inspect.context as inspect_ctx
import mtc.inspect.json as inspect_json

const TYPE_DEPTH_LIMIT: ptr_uint = 8


## Normalized language name of a simple named type reference, or "" when the
## reference is not a single unqualified name.
public function simple_type_name(tref: ast.TypeRef) -> str:
    if tref.is_tuple or tref.is_fn or tref.is_proc or tref.is_dyn:
        return ""
    if tref.name.parts.len != 1 or tref.nullable:
        return ""
    unsafe:
        return read(tref.name.parts.data + 0)


function all_digits(text: str) -> bool:
    if text.len == 0:
        return false
    var index: ptr_uint = 0
    while index < text.len:
        let current = text.byte_at(index)
        if current < 48 or current > 57:
            return false
        index += 1
    return true


function decimal_digits(text: str) -> long:
    var value: long = 0
    var index: ptr_uint = 0
    while index < text.len:
        value = value * 10 + long<-(text.byte_at(index) - 48)
        index += 1
    return value


function is_primitive_name(name: str) -> bool:
    return (
        name == "bool" or name == "byte" or name == "ubyte" or name == "char"
        or name == "short" or name == "ushort" or name == "int" or name == "uint"
        or name == "long" or name == "ulong" or name == "ptr_int" or name == "ptr_uint"
        or name == "float" or name == "double" or name == "void" or name == "cstr"
        or name == "vec2" or name == "vec3" or name == "vec4"
        or name == "ivec2" or name == "ivec3" or name == "ivec4"
        or name == "mat3" or name == "mat4" or name == "quat"
    )


function is_pointer_constructor(name: str) -> bool:
    return name == "ptr" or name == "const_ptr" or name == "own"


function is_reference_constructor(name: str) -> bool:
    return name == "ref" or name == "span" or name == "const_span"


function is_generic_constructor(name: str) -> bool:
    return (
        name == "array" or name == "str_buffer" or name == "atomic"
        or name == "Task" or name == "SoA" or name == "simd"
    )


function prelude_type_module(name: str) -> str:
    if name == "Option":
        return "std.option"
    if name == "Result":
        return "std.result"
    return ""


function find_type_decl_kind(file: ast.SourceFile, name: str) -> Option[str]:
    var index: ptr_uint = 0
    while index < file.declarations.len:
        var decl: ast.Decl
        unsafe:
            decl = read(file.declarations.data + index)
        match decl:
            ast.Decl.decl_struct as item:
                if item.name.equal(name):
                    return Option[str].some(value = "struct")
            ast.Decl.decl_union as item:
                if item.name.equal(name):
                    return Option[str].some(value = "union")
            ast.Decl.decl_enum as item:
                if item.name.equal(name):
                    return Option[str].some(value = "enum")
            ast.Decl.decl_flags as item:
                if item.name.equal(name):
                    return Option[str].some(value = "flags")
            ast.Decl.decl_variant as item:
                if item.name.equal(name):
                    return Option[str].some(value = "variant")
            ast.Decl.decl_interface as item:
                if item.name.equal(name):
                    return Option[str].some(value = "interface")
            ast.Decl.decl_opaque as item:
                if item.name.equal(name):
                    return Option[str].some(value = "opaque")
            ast.Decl.decl_type_alias as item:
                if item.name.equal(name):
                    return Option[str].some(value = "type_alias")
            ast.Decl.decl_event as item:
                if item.name.equal(name):
                    return Option[str].some(value = "event")
            _:
                pass
        index += 1
    return Option[str].none()


function find_alias_target(file: ast.SourceFile, name: str) -> Option[ast.TypeRef]:
    var index: ptr_uint = 0
    while index < file.declarations.len:
        var decl: ast.Decl
        unsafe:
            decl = read(file.declarations.data + index)
        match decl:
            ast.Decl.decl_type_alias as item:
                if item.name.equal(name):
                    return Option[ast.TypeRef].some(value = unsafe: read(item.target))
            _:
                pass
        index += 1
    return Option[ast.TypeRef].none()


function type_param_index(params: span[ast.TypeParam], name: str) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < params.len:
        if unsafe: read(params.data + index).name.equal(name):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none()


function append_lifetime_and_nullable(
    output: ref[string.String],
    first: ref[bool],
    tref: ast.TypeRef,
) -> void:
    inspect_json.key_bool(output, first, "nullable", tref.nullable)
    match tref.lifetime:
        Option.some as lifetime:
            inspect_json.key(output, first, "lifetime")
            output.push_byte(34)
            output.push_byte(64)
            output.append(lifetime.value)
            output.push_byte(34)
        Option.none:
            inspect_json.key_null(output, first, "lifetime")


function write_arguments_array(
    output: ref[string.String],
    first: ref[bool],
    key_name: str,
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    arguments: span[ast.TypeRef],
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    inspect_json.key(output, first, key_name)
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < arguments.len:
        if index > 0:
            output.push_byte(44)
        var argument: ast.TypeRef
        unsafe:
            argument = read(arguments.data + index)
        write_type(output, ctx, module_name, file, argument, type_params, depth)
        index += 1
    output.push_byte(93)


function make_qualified(module_name: str, name: str) -> string.String:
    var result = string.String.create()
    result.append(module_name)
    result.push_byte(46)
    result.append(name)
    return result


public function write_interface_reference(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    qname: ast.QualifiedName,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    var name_owner = string.String.create()
    defer: name_owner.release()
    if qname.parts.len > 0:
        let first_part = unsafe: read(qname.parts.data + 0)
        if qname.parts.len == 1:
            name_owner.append(first_part)
        else:
            var rest_parts = unsafe: span[str](data = qname.parts.data + 1, len = qname.parts.len - 1)
            var rest = inspect_ctx.merge_parts(rest_parts)
            defer: rest.release()
            name_owner.append(rest.as_str())
    let name = name_owner.as_str()
    output.append("{\"name\":")
    inspect_json.value_string(output, name)
    var first = false
    var resolved_module = string.String.create()
    defer: resolved_module.release()
    var resolved_qualified = string.String.create()
    defer: resolved_qualified.release()
    var resolved_kind = ""
    var is_external = false
    var has_resolved = false
    if qname.parts.len == 1:
        match find_type_decl_kind(file, name):
            Option.some as kind:
                resolved_module.append(module_name)
                resolved_qualified.append(make_qualified(module_name, name).as_str())
                resolved_kind = kind.value
                has_resolved = true
            Option.none:
                pass
    else if qname.parts.len > 1:
        let alias = unsafe: read(qname.parts.data + 0)
        var target_owner = inspect_ctx.import_target(file, alias)
        match target_owner:
            Option.some as target:
                var target_text = target.value
                defer: target_text.release()
                resolved_module.append(target_text.as_str())
                var qualified = make_qualified(target_text.as_str(), name)
                defer: qualified.release()
                resolved_qualified.append(qualified.as_str())
                is_external = inspect_ctx.module_is_external(ctx, target_text.as_str())
                let target_entry = inspect_ctx.find_module(ctx, target_text.as_str())
                if target_entry != null:
                    let loaded = unsafe: read(target_entry)
                    let target_file = unsafe: read(loaded.loaded).source_file
                    let first_rest = unsafe: read(qname.parts.data + 1)
                    match find_type_decl_kind(target_file, first_rest):
                        Option.some as kind:
                            resolved_kind = kind.value
                        Option.none:
                            pass
                has_resolved = true
            Option.none:
                pass
    if has_resolved:
        inspect_json.key_string(output, ref_of(first), "module", resolved_module.as_str())
        inspect_json.key_string(output, ref_of(first), "qualified_name", resolved_qualified.as_str())
        if resolved_kind.len > 0:
            inspect_json.key_string(output, ref_of(first), "declaration_kind", resolved_kind)
        else:
            inspect_json.key_null(output, ref_of(first), "declaration_kind")
        inspect_json.key_bool(output, ref_of(first), "external", is_external)
    else:
        inspect_json.key_null(output, ref_of(first), "module")
        inspect_json.key_null(output, ref_of(first), "qualified_name")
        inspect_json.key_null(output, ref_of(first), "declaration_kind")
        inspect_json.key_bool(output, ref_of(first), "external", false)
    write_arguments_array(
        output,
        ref_of(first),
        "arguments",
        ctx,
        module_name,
        file,
        qname.type_arguments,
        type_params,
        depth,
    )
    output.push_byte(125)


## Serialize one `ast.TypeRef` with the enclosing generic parameter scope.
public function write_type(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    if tref.is_fn or tref.is_proc:
        write_callable_type(output, ctx, module_name, file, tref, type_params, depth)
        return
    if tref.is_dyn:
        write_dyn_type(output, ctx, module_name, file, tref, type_params, depth)
        return
    if tref.is_tuple:
        write_tuple_type(output, ctx, module_name, file, tref, type_params, depth)
        return
    if tref.name.parts.len == 1:
        let simple = unsafe: read(tref.name.parts.data + 0)
        if all_digits(simple):
            write_literal_int_type(output, tref, simple)
            return
    write_named_or_builtin_type(output, ctx, module_name, file, tref, type_params, depth)


function write_literal_int_type(output: ref[string.String], tref: ast.TypeRef, raw: str) -> void:
    output.append("{\"kind\":\"literal_int\",\"name\":")
    inspect_json.value_string(output, raw)
    output.append(",\"value\":")
    inspect_json.value_long(output, decimal_digits(raw))
    output.append(",\"nullable\":")
    inspect_json.value_bool(output, tref.nullable)
    output.append(",\"lifetime\":null}")


function write_callable_type(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    let kind = if tref.is_proc: "proc" else: "function"
    output.append("{\"kind\":")
    inspect_json.value_string(output, kind)
    var first = false
    inspect_json.key(output, ref_of(first), "parameters")
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < tref.fn_params.len:
        if index > 0:
            output.push_byte(44)
        var param: ast.Param
        unsafe:
            param = read(tref.fn_params.data + index)
        output.append("{\"name\":")
        inspect_json.value_string(output, param.name)
        output.append(",\"type\":")
        write_type(output, ctx, module_name, file, param.param_type, type_params, depth + 1)
        output.push_byte(125)
        index += 1
    output.push_byte(93)
    inspect_json.key(output, ref_of(first), "return_type")
    let fn_return_opt = tref.fn_return
    if fn_return_opt != null:
        let return_type = unsafe: read(fn_return_opt)
        write_type(output, ctx, module_name, file, return_type, type_params, depth + 1)
    else:
        write_void_type(output)
    append_lifetime_and_nullable(output, ref_of(first), tref)
    output.push_byte(125)


function write_dyn_type(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    output.append("{\"kind\":\"dyn\"")
    var first = false
    inspect_json.key(output, ref_of(first), "interface")
    write_interface_reference(output, ctx, module_name, file, tref.dyn_interface, type_params, depth + 1)
    append_lifetime_and_nullable(output, ref_of(first), tref)
    output.push_byte(125)


function write_tuple_type(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    output.append("{\"kind\":\"tuple\"")
    var first = false
    inspect_json.key(output, ref_of(first), "elements")
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < tref.arguments.len:
        if index > 0:
            output.push_byte(44)
        var element: ast.TypeRef
        unsafe:
            element = read(tref.arguments.data + index)
        write_type(output, ctx, module_name, file, element, type_params, depth + 1)
        index += 1
    output.push_byte(93)
    inspect_json.key(output, ref_of(first), "field_names")
    if tref.tuple_field_names.len == 0:
        inspect_json.value_null(output)
    else:
        output.push_byte(91)
        var name_index: ptr_uint = 0
        while name_index < tref.tuple_field_names.len:
            if name_index > 0:
                output.push_byte(44)
            inspect_json.value_string(output, unsafe: read(tref.tuple_field_names.data + name_index))
            name_index += 1
        output.push_byte(93)
    append_lifetime_and_nullable(output, ref_of(first), tref)
    output.push_byte(125)


function write_void_type(output: ref[string.String]) -> void:
    write_primitive_type(output, "void")


## Emit a primitive type object with no arguments.
public function write_primitive_type(output: ref[string.String], name: str) -> void:
    output.append("{\"kind\":\"primitive\",\"name\":")
    inspect_json.value_string(output, name)
    output.append(",\"nullable\":false,\"lifetime\":null}")


function write_arguments_for_named(
    output: ref[string.String],
    first: ref[bool],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    write_arguments_array(
        output,
        first,
        "arguments",
        ctx,
        module_name,
        file,
        tref.arguments,
        type_params,
        depth + 1,
    )


function write_parameter_type(
    output: ref[string.String],
    index: ptr_uint,
    param_decl: ast.TypeParam,
    name: str,
    tref: ast.TypeRef,
) -> void:
    let kind = if param_decl.is_lifetime: "lifetime_parameter" else: if param_decl.is_value: "value_parameter" else: "type_parameter"
    output.append("{\"kind\":")
    inspect_json.value_string(output, kind)
    output.append(",\"name\":")
    inspect_json.value_string(output, name)
    output.append(",\"index\":")
    inspect_json.value_uint(output, index)
    output.append(",\"nullable\":")
    inspect_json.value_bool(output, tref.nullable)
    output.append(",\"lifetime\":null}")


function write_named_or_builtin_type(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    let parts = tref.name.parts
    if parts.len == 0:
        output.append("{\"kind\":\"unresolved\",\"name\":\"\",\"nullable\":")
        inspect_json.value_bool(output, tref.nullable)
        output.append(",\"lifetime\":null}")
        return
    let first_name = unsafe: read(parts.data + 0)
    if parts.len == 1:
        match type_param_index(type_params, first_name):
            Option.some as index:
                let param_decl = unsafe: read(type_params.data + index.value)
                write_parameter_type(output, index.value, param_decl, first_name, tref)
                return
            Option.none:
                pass
        if first_name.equal("str"):
            output.append("{\"kind\":\"str\",\"name\":\"str\"")
            var first = false
            append_lifetime_and_nullable(output, ref_of(first), tref)
            output.push_byte(125)
            return
        if is_primitive_name(first_name) or first_name.equal("type"):
            output.append("{\"kind\":\"primitive\",\"name\":")
            inspect_json.value_string(output, first_name)
            var first = false
            append_lifetime_and_nullable(output, ref_of(first), tref)
            output.push_byte(125)
            return
        if is_pointer_constructor(first_name):
            write_constructor_type(output, ctx, module_name, file, tref, type_params, depth, "pointer", first_name)
            return
        if is_reference_constructor(first_name):
            write_constructor_type(output, ctx, module_name, file, tref, type_params, depth, "reference", first_name)
            return
        if is_generic_constructor(first_name):
            write_constructor_type(output, ctx, module_name, file, tref, type_params, depth, "generic", first_name)
            return
        match find_type_decl_kind(file, first_name):
            Option.some as kind:
                var qualified = make_qualified(module_name, first_name)
                defer: qualified.release()
                output.append("{\"kind\":\"named\",\"name\":")
                inspect_json.value_string(output, first_name)
                var first = false
                inspect_json.key_string(output, ref_of(first), "module", module_name)
                inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
                inspect_json.key_string(output, ref_of(first), "declaration_kind", kind.value)
                inspect_json.key_bool(output, ref_of(first), "external", false)
                write_arguments_for_named(
                    output, ref_of(first), ctx, module_name, file, tref, type_params, depth
                )
                append_lifetime_and_nullable(output, ref_of(first), tref)
                if kind.value.equal("type_alias") and depth < TYPE_DEPTH_LIMIT:
                    match find_alias_target(file, first_name):
                        Option.some as target:
                            inspect_json.key(output, ref_of(first), "alias_target")
                            write_type(output, ctx, module_name, file, target.value, type_params, depth + 1)
                        Option.none:
                            inspect_json.key_null(output, ref_of(first), "alias_target")
                output.push_byte(125)
                return
            Option.none:
                pass
        let prelude_module = prelude_type_module(first_name)
        if prelude_module.len > 0:
            write_named_resolved_type(
                output, ctx, module_name, file, prelude_module, first_name,
                first_name, "variant", true, tref, type_params, depth,
            )
            return
        write_named_unresolved_type(output, first_name, tref)
        return
    let alias = first_name
    var target_owner = inspect_ctx.import_target(file, alias)
    match target_owner:
        Option.some as target:
            var target_module = target.value
            defer: target_module.release()
            let target_name = target_module.as_str()
            var rest_owner = inspect_ctx.merge_parts(
                unsafe: span[str](data = parts.data + 1, len = parts.len - 1)
            )
            defer: rest_owner.release()
            let rest = rest_owner.as_str()
            var kind = ""
            var target_external = true
            let target_entry = inspect_ctx.find_module(ctx, target_name)
            if target_entry != null:
                let loaded = unsafe: read(target_entry)
                target_external = loaded.is_external
                let target_file = unsafe: read(loaded.loaded).source_file
                let first_rest = unsafe: read(parts.data + 1)
                match find_type_decl_kind(target_file, first_rest):
                    Option.some as found_kind:
                        kind = found_kind.value
                    Option.none:
                        pass
            write_named_resolved_type(
                output, ctx, module_name, file, target_name, rest, rest, kind,
                target_external, tref, type_params, depth,
            )
        Option.none:
            var owner = inspect_ctx.merge_parts(parts)
            defer: owner.release()
            var kind = ""
            match find_type_decl_kind(file, first_name):
                Option.some as found:
                    kind = found.value
                Option.none:
                    pass
            write_named_resolved_type(
                output, ctx, module_name, file, module_name, owner.as_str(), owner.as_str(),
                kind, false, tref, type_params, depth,
            )


function write_constructor_type(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
    kind: str,
    name: str,
) -> void:
    output.append("{\"kind\":")
    inspect_json.value_string(output, kind)
    var first = false
    inspect_json.key_string(output, ref_of(first), "name", name)
    write_arguments_for_named(output, ref_of(first), ctx, module_name, file, tref, type_params, depth)
    append_lifetime_and_nullable(output, ref_of(first), tref)
    output.push_byte(125)


function write_named_resolved_type(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    owner_module: str,
    name: str,
    qualified_tail: str,
    declaration_kind: str,
    is_external: bool,
    tref: ast.TypeRef,
    type_params: span[ast.TypeParam],
    depth: ptr_uint,
) -> void:
    output.append("{\"kind\":\"named\",\"name\":")
    inspect_json.value_string(output, name)
    var first = false
    inspect_json.key_string(output, ref_of(first), "module", owner_module)
    var qualified = string.String.create()
    defer: qualified.release()
    qualified.append(owner_module)
    qualified.push_byte(46)
    qualified.append(qualified_tail)
    inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
    if declaration_kind.len > 0:
        inspect_json.key_string(output, ref_of(first), "declaration_kind", declaration_kind)
    else:
        inspect_json.key_null(output, ref_of(first), "declaration_kind")
    inspect_json.key_bool(output, ref_of(first), "external", is_external)
    write_arguments_for_named(output, ref_of(first), ctx, module_name, file, tref, type_params, depth)
    append_lifetime_and_nullable(output, ref_of(first), tref)
    output.push_byte(125)


function write_named_unresolved_type(
    output: ref[string.String],
    name: str,
    tref: ast.TypeRef,
) -> void:
    output.append("{\"kind\":\"named\",\"name\":")
    inspect_json.value_string(output, name)
    var first = false
    inspect_json.key_null(output, ref_of(first), "module")
    inspect_json.key_null(output, ref_of(first), "qualified_name")
    inspect_json.key_null(output, ref_of(first), "declaration_kind")
    inspect_json.key_bool(output, ref_of(first), "external", false)
    inspect_json.key(output, ref_of(first), "arguments")
    output.append("[]")
    append_lifetime_and_nullable(output, ref_of(first), tref)
    output.push_byte(125)
