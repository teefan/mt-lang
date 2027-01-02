## Attribute resolution, validation, typed argument evaluation, and JSON
## serialization for `mtc.inspect.v1`.
##
## Every applied attribute on an inspected declaration or field is resolved to
## a project/imported `attribute` declaration or a compiler builtin.  Argument
## names, arity, targets, and parameter types are validated; literal arguments
## are evaluated into typed JSON values.  Unsupported expressions and types
## produce explicit diagnostics instead of being dropped.

import std.string as string
import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.attributes as attr_meta
import mtc.semantic.diagnostics as diag
import mtc.semantic.types as types
import mtc.inspect.context as inspect_ctx
import mtc.inspect.json as inspect_json
import mtc.inspect.source as inspect_source
import mtc.inspect.types as inspect_types


struct ParamSpec:
    name: str
    type_name: str


struct EvalArg:
    param_index: ptr_uint
    name: str
    type_name: str
    value_kind: str
    string_value: str
    int_value: long
    bool_value: bool
    double_value: double


struct AttrResolution:
    found: bool
    builtin: bool
    module_name: string.String
    declaration: ptr[ast.Decl]?


function is_builtin_attribute(name: str) -> bool:
    return attr_meta.is_builtin_attribute_name(name)


function find_attribute_decl(file: ast.SourceFile, name: str) -> ptr[ast.Decl]?:
    var index: ptr_uint = 0
    while index < file.declarations.len:
        let decl_ptr = unsafe: file.declarations.data + index
        match unsafe: read(decl_ptr):
            ast.Decl.decl_attribute as attr_decl:
                if attr_decl.name.equal(name):
                    return decl_ptr
            _:
                pass
        index += 1
    return null


function resolve_attribute(
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    app: ast.AttributeApplication,
    line: ptr_uint,
    column: ptr_uint,
    path: str,
) -> AttrResolution:
    var empty = string.String.create()
    let parts = app.name.parts
    if parts.len == 0:
        inspect_ctx.fail(ctx, path, line, column, "inspect/attribute", "attribute name is empty")
        return AttrResolution(found = false, builtin = false, module_name = empty, declaration = null)
    let simple_name = unsafe: read(parts.data + (parts.len - 1))
    if parts.len == 1:
        let local_decl = find_attribute_decl(file, simple_name)
        if local_decl != null:
            var owner = string.String.from_str(module_name)
            return AttrResolution(found = true, builtin = false, module_name = owner, declaration = local_decl)
        if is_builtin_attribute(simple_name):
            return AttrResolution(found = true, builtin = true, module_name = empty, declaration = null)
        var module_index: ptr_uint = 0
        while module_index < ctx.modules.len():
            let entry_ptr = ctx.modules.get(module_index) else:
                break
            module_index += 1
            let entry = unsafe: read(entry_ptr)
            if entry.name.equal(module_name):
                continue
            let candidate_file = unsafe: read(entry.loaded).source_file
            let imported_decl = find_attribute_decl(candidate_file, simple_name)
            if imported_decl != null:
                var owner = string.String.from_str(entry.name)
                return AttrResolution(
                    found = true, builtin = false, module_name = owner,
                    declaration = imported_decl,
                )
        var message = string.String.create()
        defer: message.release()
        message.append("unknown attribute '")
        message.append(simple_name)
        message.append("'")
        inspect_ctx.fail(ctx, path, line, column, "inspect/unknown-attribute", message.as_str())
        return AttrResolution(found = false, builtin = false, module_name = empty, declaration = null)
    if parts.len != 2:
        inspect_ctx.fail(ctx, path, line, column, "inspect/attribute", "attribute name has too many qualifiers")
        return AttrResolution(found = false, builtin = false, module_name = empty, declaration = null)
    let alias = unsafe: read(parts.data + 0)
    var target = inspect_ctx.import_target(file, alias)
    match target:
        Option.some as resolved:
            var target_name = resolved.value
            defer: target_name.release()
            let entry = inspect_ctx.find_module(ctx, target_name.as_str()) else:
                return AttrResolution(found = false, builtin = false, module_name = empty, declaration = null)
            let loaded = unsafe: read(entry)
            let target_file = unsafe: read(loaded.loaded).source_file
            let found = find_attribute_decl(target_file, simple_name)
            if found != null:
                var owner = string.String.from_str(target_name.as_str())
                return AttrResolution(found = true, builtin = false, module_name = owner, declaration = found)
            var message = string.String.create()
            defer: message.release()
            message.append("attribute '")
            message.append(simple_name)
            message.append("' is not declared in module '")
            message.append(target_name.as_str())
            message.append("'")
            inspect_ctx.fail(ctx, path, line, column, "inspect/unknown-attribute", message.as_str())
        Option.none:
            var message = string.String.create()
            defer: message.release()
            message.append("attribute qualifier '")
            message.append(alias)
            message.append("' is not an imported module alias")
            inspect_ctx.fail(ctx, path, line, column, "inspect/unknown-attribute", message.as_str())
            return AttrResolution(found = false, builtin = false, module_name = empty, declaration = null)
    return AttrResolution(found = false, builtin = false, module_name = empty, declaration = null)


function target_allowed_for_builtin(name: str, target: str) -> bool:
    return attr_meta.builtin_target_allowed(name, target)


function target_allowed_for_user(attr_decl: ast.Decl, target: str) -> bool:
    match attr_decl:
        ast.Decl.decl_attribute as decl:
            return attr_meta.user_target_allowed(decl.targets, target)
        _:
            return false


function push_builtin_params(name: str, params: ref[vec.Vec[ParamSpec]]) -> void:
    let count = attr_meta.builtin_param_count(name)
    var index: ptr_uint = 0
    while index < count:
        params.push(ParamSpec(
            name = attr_meta.builtin_param_name(name, index),
            type_name = attr_meta.builtin_param_type(name, index),
        ))
        index += 1


function push_user_params(
    ctx: ref[inspect_ctx.Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    attr_name: str,
    attr_decl: ast.Decl,
    params: ref[vec.Vec[ParamSpec]],
) -> void:
    match attr_decl:
        ast.Decl.decl_attribute as decl:
            var index: ptr_uint = 0
            while index < decl.attr_params.len:
                let param = unsafe: read(decl.attr_params.data + index)
                let type_name = inspect_types.simple_type_name(param.param_type)
                if not supported_param_type(type_name):
                    var message = string.String.create()
                    defer: message.release()
                    message.append("attribute '")
                    message.append(attr_name)
                    message.append("' parameter '")
                    message.append(param.name)
                    message.append("' has unsupported type for inspection")
                    inspect_ctx.fail(ctx, path, line, column, "inspect/attribute-type", message.as_str())
                params.push(ParamSpec(name = param.name, type_name = type_name))
                index += 1
        _:
            pass


function is_integer_type(name: str) -> bool:
    return (
        name == "byte" or name == "ubyte" or name == "char"
        or name == "short" or name == "ushort" or name == "int" or name == "uint"
        or name == "long" or name == "ulong" or name == "ptr_int" or name == "ptr_uint"
    )


function is_float_type(name: str) -> bool:
    return name == "float" or name == "double"


function supported_param_type(name: str) -> bool:
    return name == "str" or name == "cstr" or name == "bool" or is_integer_type(name) or is_float_type(name)


function expr_label(expr: ptr[ast.Expr]?) -> str:
    if expr == null:
        return "missing"
    unsafe:
        match read(expr):
            ast.Expr.expr_string_literal as item:
                return if item.is_cstring: "cstr" else: "str"
            ast.Expr.expr_integer_literal:
                return "int"
            ast.Expr.expr_float_literal:
                return "float"
            ast.Expr.expr_bool_literal:
                return "bool"
            ast.Expr.expr_unary_op:
                return "unary expression"
            ast.Expr.expr_identifier:
                return "identifier"
            ast.Expr.expr_binary_op:
                return "binary expression"
            _:
                return "expression"


function fail_type(
    ctx: ref[inspect_ctx.Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    attr_name: str,
    arg_name: str,
    expected: str,
    got: str,
) -> void:
    var message = string.String.create()
    defer: message.release()
    message.append("attribute '")
    message.append(attr_name)
    message.append("' argument '")
    message.append(arg_name)
    message.append("' expects ")
    message.append(expected)
    message.append(", got ")
    message.append(got)
    inspect_ctx.fail(ctx, path, line, column, "inspect/attribute-type", message.as_str())


function fail_value(
    ctx: ref[inspect_ctx.Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    attr_name: str,
    arg_name: str,
    detail: str,
) -> void:
    var message = string.String.create()
    defer: message.release()
    message.append("attribute '")
    message.append(attr_name)
    message.append("' argument '")
    message.append(arg_name)
    message.append("' ")
    message.append(detail)
    inspect_ctx.fail(ctx, path, line, column, "inspect/attribute-value", message.as_str())


function evaluate_arg(
    ctx: ref[inspect_ctx.Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    attr_name: str,
    spec: ParamSpec,
    arg_expr: ptr[ast.Expr]?,
    param_index: ptr_uint,
) -> Option[EvalArg]:
    if not supported_param_type(spec.type_name):
        return Option[EvalArg].none()
    if arg_expr == null:
        fail_value(ctx, path, line, column, attr_name, spec.name, "has no expression")
        return Option[EvalArg].none()
    let expr = arg_expr
    var int_value: long = 0
    var float_value: double = 0.0
    var bool_value = false
    var string_value = ""
    var kind = ""
    unsafe:
        match read(expr):
            ast.Expr.expr_string_literal as literal:
                let got = if literal.is_cstring: "cstr" else: "str"
                if spec.type_name != got:
                    fail_type(ctx, path, line, column, attr_name, spec.name, spec.type_name, got)
                    return Option[EvalArg].none()
                kind = "string"
                string_value = literal.value
            ast.Expr.expr_integer_literal as literal:
                if is_integer_type(spec.type_name):
                    if not types.integer_constant_fits(spec.type_name, literal.value):
                        fail_value(
                            ctx, path, line, column, attr_name, spec.name,
                            diag.attribute_argument_range_detail(spec.type_name, literal.value),
                        )
                        return Option[EvalArg].none()
                    kind = "integer"
                    int_value = literal.value
                else if is_float_type(spec.type_name):
                    kind = "float"
                    float_value = double<-literal.value
                else:
                    fail_type(ctx, path, line, column, attr_name, spec.name, spec.type_name, "int")
                    return Option[EvalArg].none()
            ast.Expr.expr_float_literal as literal:
                if not is_float_type(spec.type_name):
                    fail_type(ctx, path, line, column, attr_name, spec.name, spec.type_name, "float")
                    return Option[EvalArg].none()
                if not is_finite_double(literal.value):
                    fail_value(ctx, path, line, column, attr_name, spec.name, "is not a finite float")
                    return Option[EvalArg].none()
                kind = "float"
                float_value = literal.value
            ast.Expr.expr_bool_literal as literal:
                if not spec.type_name.equal("bool"):
                    fail_type(ctx, path, line, column, attr_name, spec.name, spec.type_name, "bool")
                    return Option[EvalArg].none()
                kind = "boolean"
                bool_value = literal.value
            ast.Expr.expr_unary_op as unary:
                return evaluate_unary_arg(
                    ctx, path, line, column, attr_name, spec, unary.operator, unary.operand, param_index
                )
            _:
                let got = expr_label(expr)
                fail_value(ctx, path, line, column, attr_name, spec.name, "uses unsupported " + got)
                return Option[EvalArg].none()
    return Option[EvalArg].some(value = EvalArg(
        param_index = param_index,
        name = spec.name,
        type_name = spec.type_name,
        value_kind = kind,
        string_value = string_value,
        int_value = int_value,
        bool_value = bool_value,
        double_value = float_value,
    ))


function is_finite_double(value: double) -> bool:
    return inspect_json.double_is_finite(value)


function evaluate_unary_arg(
    ctx: ref[inspect_ctx.Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    attr_name: str,
    spec: ParamSpec,
    operator: str,
    operand: ptr[ast.Expr],
    param_index: ptr_uint,
) -> Option[EvalArg]:
    if not operator.equal("-"):
        fail_value(ctx, path, line, column, attr_name, spec.name, "uses an unsupported unary operator")
        return Option[EvalArg].none()
    unsafe:
        match read(operand):
            ast.Expr.expr_integer_literal as literal:
                if not is_integer_type(spec.type_name):
                    fail_type(ctx, path, line, column, attr_name, spec.name, spec.type_name, "int")
                    return Option[EvalArg].none()
                let negated = -literal.value
                if not types.integer_constant_fits(spec.type_name, negated):
                    fail_value(
                        ctx, path, line, column, attr_name, spec.name,
                        diag.attribute_argument_range_detail(spec.type_name, negated),
                    )
                    return Option[EvalArg].none()
                return Option[EvalArg].some(value = EvalArg(
                    param_index = param_index,
                    name = spec.name,
                    type_name = spec.type_name,
                    value_kind = "integer",
                    string_value = "",
                    int_value = negated,
                    bool_value = false,
                    double_value = 0.0,
                ))
            ast.Expr.expr_float_literal as literal:
                if not is_float_type(spec.type_name):
                    fail_type(ctx, path, line, column, attr_name, spec.name, spec.type_name, "float")
                    return Option[EvalArg].none()
                let negated = -literal.value
                if not is_finite_double(negated):
                    fail_value(ctx, path, line, column, attr_name, spec.name, "is not a finite float")
                    return Option[EvalArg].none()
                return Option[EvalArg].some(value = EvalArg(
                    param_index = param_index,
                    name = spec.name,
                    type_name = spec.type_name,
                    value_kind = "float",
                    string_value = "",
                    int_value = 0,
                    bool_value = false,
                    double_value = negated,
                ))
            _:
                fail_value(ctx, path, line, column, attr_name, spec.name, "uses an unsupported unary expression")
                return Option[EvalArg].none()


function find_param_index(params: vec.Vec[ParamSpec], name: str) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < params.len():
        let item = params.get(index) else:
            break
        if unsafe: read(item).name.equal(name):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none()


function next_positional(assigned: vec.Vec[bool]) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < assigned.len():
        let used = assigned.get(index) else:
            break
        if not unsafe: read(used):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none()


function evaluate_arguments(
    ctx: ref[inspect_ctx.Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    attr_name: str,
    params: vec.Vec[ParamSpec],
    app_args: span[ast.Argument],
    evaluated: ref[vec.Vec[EvalArg]],
) -> void:
    var assigned = vec.Vec[bool].create()
    defer: assigned.release()
    var pi: ptr_uint = 0
    while pi < params.len():
        assigned.push(false)
        pi += 1
    var index: ptr_uint = 0
    while index < app_args.len:
        let argument = unsafe: read(app_args.data + index)
        var param_index: Option[ptr_uint] = Option[ptr_uint].none()
        match argument.arg_name:
            Option.some as named:
                match find_param_index(params, named.value):
                    Option.some as found:
                        param_index = Option[ptr_uint].some(value = found.value)
                    Option.none:
                        var message = string.String.create()
                        defer: message.release()
                        message.append("attribute '")
                        message.append(attr_name)
                        message.append("' has no argument '")
                        message.append(named.value)
                        message.append("'")
                        inspect_ctx.fail(ctx, path, line, column, "inspect/attribute", message.as_str())
            Option.none:
                param_index = next_positional(assigned)
                match param_index:
                    Option.none:
                        var message = string.String.create()
                        defer: message.release()
                        message.append("attribute '")
                        message.append(attr_name)
                        message.append("' has too many positional arguments")
                        inspect_ctx.fail(ctx, path, line, column, "inspect/attribute", message.as_str())
                    Option.some:
                        pass
        match param_index:
            Option.some as chosen:
                let slot = assigned.get(chosen.value) else:
                    break
                let param_ptr = params.get(chosen.value) else:
                    break
                if unsafe: read(slot):
                    var message = string.String.create()
                    defer: message.release()
                    message.append("attribute '")
                    message.append(attr_name)
                    message.append("' assigns argument '")
                    message.append(unsafe: read(param_ptr).name)
                    message.append("' more than once")
                    inspect_ctx.fail(ctx, path, line, column, "inspect/attribute", message.as_str())
                else:
                    unsafe:
                        read(slot) = true
                    let spec = unsafe: read(param_ptr)
                    match evaluate_arg(
                        ctx, path, line, column, attr_name, spec, argument.arg_value, chosen.value
                    ):
                        Option.some as prepared:
                            evaluated.push(prepared.value)
                        Option.none:
                            pass
            Option.none:
                pass
        index += 1


function write_arg_value(output: ref[string.String], arg: EvalArg) -> void:
    if arg.value_kind.equal("string"):
        inspect_json.value_string(output, arg.string_value)
    else if arg.value_kind.equal("integer"):
        inspect_json.value_long(output, arg.int_value)
    else if arg.value_kind.equal("boolean"):
        inspect_json.value_bool(output, arg.bool_value)
    else:
        inspect_json.value_double(output, arg.double_value)


function write_evaluated_args(
    output: ref[string.String],
    params: vec.Vec[ParamSpec],
    evaluated: vec.Vec[EvalArg],
) -> void:
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var param_index: ptr_uint = 0
    while param_index < params.len():
        var eindex: ptr_uint = 0
        while eindex < evaluated.len():
            let item = evaluated.get(eindex) else:
                break
            let arg = unsafe: read(item)
            if arg.param_index == param_index:
                if emitted > 0:
                    output.push_byte(44)
                emitted += 1
                output.append("{\"name\":")
                inspect_json.value_string(output, arg.name)
                output.append(",\"type\":")
                inspect_json.value_string(output, arg.type_name)
                output.append(",\"value\":")
                write_arg_value(output, arg)
                output.push_byte(125)
                break
            eindex += 1
        param_index += 1
    output.push_byte(93)


function write_one_attribute(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    target_kind: str,
    target_line: ptr_uint,
    target_column: ptr_uint,
    app: ast.AttributeApplication,
    path: str,
) -> void:
    let parts = app.name.parts
    if parts.len == 0:
        output.append("{}")
        return
    let attr_name = unsafe: read(parts.data + (parts.len - 1))
    var resolved = resolve_attribute(ctx, module_name, file, app, app.line, app.column, path)
    defer: resolved.module_name.release()
    if not resolved.found:
        output.append("{}")
        return
    if resolved.builtin:
        if attr_meta.is_contract_attribute_name(attr_name):
            if not attr_meta.is_implemented_contract_attribute_name(attr_name):
                var pending_message = string.String.create()
                defer: pending_message.release()
                pending_message.append("contract @[")
                pending_message.append(attr_name)
                pending_message.append("] is not implemented or approved")
                inspect_ctx.fail(
                    ctx, path, app.line, app.column, "inspect/attribute-target",
                    pending_message.as_str(),
                )
                output.append("{}")
                return
            if attr_meta.is_reserved_contract_name(attr_name) and app.arguments.len != 0:
                var args_message = string.String.create()
                defer: args_message.release()
                args_message.append("contract @[")
                args_message.append(attr_name)
                args_message.append("] takes no arguments")
                inspect_ctx.fail(
                    ctx, path, app.line, app.column, "inspect/attribute", args_message.as_str(),
                )
                output.append("{}")
                return
        if not target_allowed_for_builtin(attr_name, target_kind):
            var message = string.String.create()
            defer: message.release()
            message.append("attribute @[")
            message.append(attr_name)
            message.append("] is not valid on ")
            message.append(target_kind)
            message.append(" declarations")
            inspect_ctx.fail(ctx, path, target_line, target_column, "inspect/attribute-target", message.as_str())
    else:
        let decl_ptr = resolved.declaration else:
            output.append("{}")
            return
        if not target_allowed_for_user(unsafe: read(decl_ptr), target_kind):
            var message = string.String.create()
            defer: message.release()
            message.append("attribute '")
            message.append(attr_name)
            message.append("' does not target ")
            message.append(target_kind)
            message.append(" declarations")
            inspect_ctx.fail(ctx, path, target_line, target_column, "inspect/attribute-target", message.as_str())
    var params = vec.Vec[ParamSpec].create()
    defer: params.release()
    if resolved.builtin:
        push_builtin_params(attr_name, ref_of(params))
    else:
        let decl_ptr = resolved.declaration else:
            output.append("{}")
            return
        push_user_params(
            ctx, path, app.line, app.column, attr_name, unsafe: read(decl_ptr), ref_of(params)
        )
    var evaluated = vec.Vec[EvalArg].create()
    defer: evaluated.release()
    evaluate_arguments(
        ctx, path, app.line, app.column, attr_name, params, app.arguments, ref_of(evaluated)
    )
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", attr_name)
    if resolved.builtin:
        inspect_json.key_null(output, ref_of(first), "module")
        inspect_json.key_null(output, ref_of(first), "qualified_name")
        inspect_json.key_bool(output, ref_of(first), "builtin", true)
        inspect_json.key_bool(output, ref_of(first), "external", false)
    else:
        let owner = resolved.module_name.as_str()
        inspect_json.key_string(output, ref_of(first), "module", owner)
        var qualified = string.String.create()
        defer: qualified.release()
        qualified.append(owner)
        qualified.push_byte(46)
        qualified.append(attr_name)
        inspect_json.key_string(output, ref_of(first), "qualified_name", qualified.as_str())
        inspect_json.key_bool(output, ref_of(first), "builtin", false)
        inspect_json.key_bool(output, ref_of(first), "external", inspect_ctx.module_is_external(ctx, owner))
    inspect_json.key(output, ref_of(first), "arguments")
    write_evaluated_args(output, params, evaluated)
    inspect_json.key(output, ref_of(first), "range")
    let start_offset = inspect_source.position_offset(view, app.line, app.column)
    let end_offset = inspect_source.single_line_range_end(view, app.line)
    inspect_source.write_range(output, view, start_offset, end_offset)
    output.push_byte(125)


public function check_generic_contracts(
    ctx: ref[inspect_ctx.Context],
    path: str,
    attrs: span[ast.AttributeApplication],
) -> void:
    var index: ptr_uint = 0
    while index < attrs.len:
        let app = unsafe: read(attrs.data + index)
        if app.name.parts.len == 1:
            let name = unsafe: read(app.name.parts.data + 0)
            if attr_meta.is_implemented_contract_attribute_name(name):
                var message = string.String.create()
                defer: message.release()
                message.append("contract @[")
                message.append(name)
                message.append("] is not supported on generic declarations yet")
                inspect_ctx.fail(
                    ctx, path, app.line, app.column, "inspect/attribute-target",
                    message.as_str(),
                )
        index += 1


function previous_contract_in_span(
    attrs: span[ast.AttributeApplication], upto: ptr_uint, name: str,
) -> bool:
    var index: ptr_uint = 0
    while index < upto:
        let app = unsafe: read(attrs.data + index)
        if app.name.parts.len == 1:
            if unsafe: read(app.name.parts.data + 0) == name:
                return true
        index += 1
    return false


## Emit a JSON array of validated attribute applications.
public function write_attribute_list(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    module_name: str,
    file: ast.SourceFile,
    view: ref[inspect_source.SourceView],
    target_kind: str,
    target_line: ptr_uint,
    target_column: ptr_uint,
    attrs: span[ast.AttributeApplication],
    path: str,
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < attrs.len:
        if index > 0:
            output.push_byte(44)
        let app = unsafe: read(attrs.data + index)
        if app.name.parts.len == 1:
            let attr_name = unsafe: read(app.name.parts.data + 0)
            if (
                attr_meta.is_contract_attribute_name(attr_name)
                and previous_contract_in_span(attrs, index, attr_name)
            ):
                var duplicate_message = string.String.create()
                defer: duplicate_message.release()
                duplicate_message.append("contract @[")
                duplicate_message.append(attr_name)
                duplicate_message.append("] is applied more than once to this declaration")
                inspect_ctx.fail(
                    ctx, path, app.line, app.column, "inspect/attribute",
                    duplicate_message.as_str(),
                )
        write_one_attribute(
            output, ctx, module_name, file, view, target_kind,
            target_line, target_column, app, path,
        )
        index += 1
    output.push_byte(93)
