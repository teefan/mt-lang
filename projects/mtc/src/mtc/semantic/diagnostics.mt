## Diagnostic message builders — pure leaf functions extracted from the semantic
## analyzer.  These depend only on `types.type_to_string` and `string.String`,
## never on `Context`/`Scope` or other analyzer-internal state.

import std.fmt as fmt
import std.string as string
import std.str

import mtc.semantic.types as types
import mtc.strings as strings


public function return_mismatch_message(expected: types.Type, got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("return type mismatch: expected ")
    buf.append(types.type_to_diagnostic_string(expected))
    buf.append(", got ")
    buf.append(types.type_to_diagnostic_string(got))
    return buf.as_str()


public function local_mismatch_message(expected: types.Type, got: types.Type, name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot assign ")
    buf.append(types.type_to_string(got))
    buf.append(" to ")
    buf.append(name)
    buf.append(": expected ")
    buf.append(types.type_to_string(expected))
    return buf.as_str()


## The `let … else:` guard requires a nullable, `Option[T]` or `Result[T, E]`
## initializer (the host's `check_local_decl_let_else`).
public function let_else_initializer_message(name: str, got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("let-else initializer for ")
    buf.append(name)
    buf.append(" must be nullable, Option[T], or Result[T, E], got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


## Postfix `?` accepts only `Option[T]` or `Result[T, E]` (the host's
## `infer_propagate_expression`).
public function propagation_message(got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("propagation expects Result[T, E] or Option[T], got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


## Postfix `?` is forbidden inside `defer` cleanup bodies.
public function propagation_defer_message() -> str:
    return "propagation is not allowed inside a defer block"


## Postfix `?` must return the failure through an Option/Result enclosing
## function, method, or proc.
public function propagation_return_message(expected: types.Type) -> str:
    var buf = string.String.create()
    buf.append("propagation requires an Option or Result return type, got ")
    buf.append(types.type_to_string(expected))
    return buf.as_str()


## A Result propagation must preserve the enclosing Result's error type.
public function propagation_error_type_message(expected: types.Type, got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("propagation error type mismatch: expected ")
    buf.append(types.type_to_string(expected))
    buf.append(", got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


## An `own` binding was moved and then used again.
public function moved_value_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("use of moved value ")
    buf.append(name)
    buf.append("; own values are move-only")
    return buf.as_str()


## The host's `validate_read_call_arguments!`.
public function read_arity_message(got: ptr_uint) -> str:
    var buf = string.String.create()
    buf.append("read expects 1 argument, got ")
    buf.append(uint_to_str(got))
    return buf.as_str()


## The host's `infer_reference_value_type` fallthrough: only `ref[T]`, `ptr[T]`
## and `own[T]` are read sources (a nullable pointer is not).
public function read_operand_message(got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("read expects ref[...] or ptr[...], got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


public function assign_message(target: types.Type, value: types.Type) -> str:
    var buf = string.String.create()
    buf.append("cannot assign ")
    buf.append(types.type_to_string(value))
    buf.append(" to ")
    buf.append(types.type_to_string(target))
    return buf.as_str()


## `cannot assign to immutable <name>` — the host's identifier-assignment check
## (`expressions.rb:16`).
public function assign_to_let_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot assign to immutable ")
    buf.append(name)
    return buf.as_str()


## `cannot assign to immutable <name>` for a reference-like binding: the value
## must be written through `read(name)`, not rebound.
public function assign_to_reference_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot assign to immutable ")
    buf.append(name)
    buf.append("; write through it with read(")
    buf.append(name)
    buf.append(") = ...")
    return buf.as_str()


## A direct write to a module `const` binding (`N = 6`).
public function assign_to_const_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot assign to constant ")
    buf.append(name)
    return buf.as_str()


## A write through a `const` binding's member/index path (`PAIRS[0].a = 5`).
public function assign_through_const_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot assign through constant ")
    buf.append(name)
    return buf.as_str()


## Safe code must not form a mutable pointer/reference/view over `const` storage:
## a missing qualifier in C would otherwise let the write reach `.rodata`.
public function const_borrow_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot borrow constant ")
    buf.append(name)
    buf.append(" mutably")
    return buf.as_str()


## A write through a `const_span[T]` view.  The view is read-only even when its
## binding is a `var`.
public function readonly_view_assign_message() -> str:
    return "cannot assign through a read-only const_span view"


## An editable method call reached through a `const_span[T]` view.
public function editable_on_readonly_view_message(method: str) -> str:
    var buf = string.String.create()
    buf.append("cannot call editable method ")
    buf.append(method)
    buf.append(" through a read-only const_span view")
    return buf.as_str()


## A mutable borrow (`ref_of`, `ptr_of`, a `ref`/`span` parameter) reached
## through a `const_span[T]` view.
public function readonly_view_borrow_message() -> str:
    return "cannot borrow through a read-only const_span view"


## A directional FFI parameter (`out`/`inout`) writes through a pointer; a
## `const` argument would hand it read-only storage.
public function directional_const_message(mode: str, name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot pass constant ")
    buf.append(name)
    buf.append(" to an `")
    buf.append(mode)
    buf.append("` parameter; it requires a mutable lvalue")
    return buf.as_str()


## A directional FFI parameter needs an expression whose address the boundary
## can take.
public function directional_lvalue_message(mode: str, name: str) -> str:
    var buf = string.String.create()
    buf.append("`")
    buf.append(mode)
    buf.append("` parameter ")
    buf.append(name)
    buf.append(" requires an addressable lvalue")
    return buf.as_str()


## A mutating (`editable`) method call on a `const` receiver.
public function editable_on_const_message(method: str, name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot call editable method ")
    buf.append(method)
    buf.append(" on constant ")
    buf.append(name)
    return buf.as_str()


## An editable method reached through `read(const_ptr[T])`: the read-only view
## must be forged into a mutable pointer explicitly before ownership is consumed.
public function editable_through_const_ptr_message(method: str) -> str:
    var buf = string.String.create()
    buf.append("cannot call editable method ")
    buf.append(method)
    buf.append(" through a const_ptr read; cast to ptr[T] in unsafe code to take ownership")
    return buf.as_str()


## `cannot call editable method push on immutable x; ...` — name the receiver
## and tell the caller how to make the binding mutable.
public function editable_on_immutable_message(name: str, method: str) -> str:
    var buf = string.String.create()
    buf.append("cannot call editable method ")
    buf.append(method)
    buf.append(" on immutable ")
    buf.append(name)
    buf.append("; declare it with var to make it mutable")
    return buf.as_str()


public function def_assign_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("variable '")
    buf.append(name)
    buf.append("' is read before definite assignment")
    return buf.as_str()


public function missing_cases_message(type_name: str, cases: str) -> str:
    var buf = string.String.create()
    buf.append("match on ")
    buf.append(type_name)
    buf.append(" is missing cases: ")
    buf.append(cases)
    return buf.as_str()


public function integer_wildcard_message(type_name: str) -> str:
    var buf = string.String.create()
    buf.append("match on integer type ")
    buf.append(type_name)
    buf.append(" requires a wildcard arm (_:)")
    return buf.as_str()


public function str_wildcard_message() -> str:
    return "match on str requires a wildcard arm (_:)"


public function dup_case_message(type_name: str, member: str) -> str:
    var buf = string.String.create()
    buf.append("duplicate match arm ")
    buf.append(type_name)
    buf.append(".")
    buf.append(member)
    return buf.as_str()


public function dup_value_message(value: int) -> str:
    var buf = string.String.create()
    buf.append("duplicate match arm value ")
    buf.append(int_to_str(value))
    return buf.as_str()


public function int_to_str(value: int) -> str:
    if value < 0:
        return neg_int_to_str(value)
    return uint_to_str(ptr_uint<-value)


public function neg_int_to_str(value: int) -> str:
    var buf = string.String.create()
    buf.append("-")
    buf.append(uint_to_str(ptr_uint<-(-value)))
    return buf.as_str()


public function condition_message(keyword: str, got: types.Type) -> str:
    var buf = string.String.create()
    buf.append(keyword)
    buf.append(" condition must be bool, got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


public function arity_message(name: str, expected: ptr_uint, got: ptr_uint) -> str:
    var buf = string.String.create()
    buf.append("function ")
    buf.append(name)
    buf.append(" expects ")
    buf.append(uint_to_str(expected))
    buf.append(" arguments, got ")
    buf.append(uint_to_str(got))
    return buf.as_str()


## The `for` lockstep form takes one iterable per binding.  A count mismatch is
## rejected here rather than zipped: `for a in xs, ys` used to ignore `ys`, and
## `for i, v in xs` (the enumerate shape) used to pass `check` and abort in
## lowering.
public function for_arity_message(bindings: ptr_uint, iterables: ptr_uint) -> str:
    var buf = string.String.create()
    buf.append("for loop has ")
    buf.append(uint_to_str(iterables))
    if iterables == 1:
        buf.append(" iterable")
    else:
        buf.append(" iterables")
    buf.append(" for ")
    buf.append(uint_to_str(bindings))
    if bindings == 1:
        buf.append(" binding")
    else:
        buf.append(" bindings")
    buf.append("; the lockstep form takes one iterable per binding")
    return buf.as_str()


public function unknown_member_message(kind: str, type_name: str, member: str) -> str:
    var buf = string.String.create()
    buf.append("unknown ")
    buf.append(kind)
    buf.append(" ")
    buf.append(type_name)
    buf.append(".")
    buf.append(member)
    return buf.as_str()


## A tuple literal names every field or none; a mix has no type identity.
public function partial_tuple_literal_message() -> str:
    return "tuple literal names some fields but not others; name every field or none"


public function duplicate_tuple_field_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("duplicate tuple field '")
    buf.append(name)
    buf.append("'")
    return buf.as_str()


## Tuple values have no `==`/`!=` (or ordering) operator.
public function tuple_comparison_message(op: str) -> str:
    var buf = string.String.create()
    buf.append("tuples cannot be compared with '")
    buf.append(op)
    buf.append("'; compare their fields")
    return buf.as_str()


## Unknown tuple member access.  The valid field list makes the named/positional
## rule explicit: `.x` works only on named fields, `._0` only on positional.
public function tuple_unknown_field_message(t: types.Type, member: str) -> str:
    var buf = string.String.create()
    buf.append("unknown tuple field ")
    buf.append(types.type_to_string(t))
    buf.append(".")
    buf.append(member)
    buf.append("; valid fields: ")
    match t:
        types.Type.ty_tuple as tup:
            let tup_bp = unsafe: read(tup.payload)
            var i: ptr_uint = 0
            while i < tup_bp.elements.len:
                if i > 0:
                    buf.append(", ")
                buf.append(types.tuple_field_name_at(tup_bp.field_names, i))
                i += 1
        _:
            pass
    return buf.as_str()


## `alias.member` where the alias resolves to a module that exports nothing
## named `member`.  The message outlives the analysis like every other builder
## here (one compilation per process).
public function unknown_module_member_message(alias: str, member: str) -> str:
    var buf = string.String.create()
    buf.append("unknown member ")
    buf.append(member)
    buf.append(" on module ")
    buf.append(alias)
    return buf.as_str()


## `alias.member` where the member exists but is not exported (`private` or
## omitted `public`).
public function private_module_member_message(alias: str, member: str) -> str:
    var buf = string.String.create()
    buf.append("member ")
    buf.append(member)
    buf.append(" on module ")
    buf.append(alias)
    buf.append(" is private")
    return buf.as_str()


## `array[T, N].len`.  The length of a fixed array is its compile-time `N`;
## there is no `len` field to read, and the lowering has none to emit.  A
## `const` array cannot form a span, so only mutable storage has `as_span()`.
public function array_has_no_len_message() -> str:
    return "array has no member 'len': a fixed array's length is its compile-time N; use `N` directly, or `as_span().len`"


public function missing_method_message(type_name: str, iface_name: str, method: str) -> str:
    var buf = string.String.create()
    buf.append(type_name)
    buf.append(" does not implement ")
    buf.append(iface_name)
    buf.append(": missing method ")
    buf.append(method)
    return buf.as_str()


public function method_mismatch_message(
    type_name: str,
    iface_name: str,
    method: str,
    expected: str,
    found: str,
) -> str:
    var buf = string.String.create()
    buf.append(type_name)
    buf.append(".")
    buf.append(method)
    buf.append(" does not match interface ")
    buf.append(iface_name)
    buf.append(": expected ")
    buf.append(expected)
    buf.append(", found ")
    buf.append(found)
    return buf.as_str()


public function compound_assignment_message(operator: str, target: types.Type, value: types.Type) -> str:
    var buf = string.String.create()
    buf.append("compound assignment '")
    buf.append(operator)
    buf.append("' is not supported for ")
    buf.append(types.type_to_string(target))
    buf.append(" and ")
    buf.append(types.type_to_string(value))
    return buf.as_str()


public function hook_missing_message(hook_name: str, type_name: str) -> str:
    var buf = string.String.create()
    buf.append(hook_name)
    buf.append("[")
    buf.append(type_name)
    buf.append("] requires ")
    buf.append(type_name)
    buf.append(".")
    buf.append(hook_name)
    return buf.as_str()


public function constraint_unsatisfied_message(type_name: str, iface_name: str) -> str:
    var buf = string.String.create()
    buf.append("type argument ")
    buf.append(type_name)
    buf.append(" does not implement ")
    buf.append(iface_name)
    return buf.as_str()


public function argument_message(param_name: str, fn_name: str, expected: types.Type, got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("argument ")
    buf.append(param_name)
    buf.append(" to ")
    buf.append(fn_name)
    buf.append(" expects ")
    buf.append(types.type_to_string(expected))
    buf.append(", got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


public function uint_to_str(value: ptr_uint) -> str:
    return strings.uint_to_str(value)


public function named_args_required_message(struct_name: str) -> str:
    var buf = string.String.create()
    buf.append("construction of ")
    buf.append(struct_name)
    buf.append(" requires named arguments")
    return buf.as_str()


## The host's `check_aggregate_field_arguments` wording for an *aggregate*
## construction (a builtin `span[T](…)`, whose context is "aggregate
## construction").
public function aggregate_named_args_required_message(struct_name: str) -> str:
    var buf = string.String.create()
    buf.append("aggregate construction for ")
    buf.append(struct_name)
    buf.append(" requires named arguments")
    return buf.as_str()


public function array_named_args_message() -> str:
    return "array construction does not support named arguments"


public function array_arity_message(length: long, got: ptr_uint) -> str:
    var buf = string.String.create()
    buf.append("array expects at most ")
    buf.append(uint_to_str(ptr_uint<-length))
    buf.append(" elements, got ")
    buf.append(uint_to_str(got))
    return buf.as_str()


public function array_element_message(expected: types.Type, got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("array element expects ")
    buf.append(types.type_to_string(expected))
    buf.append(", got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


public function duplicate_field_message(struct_name: str, field: str) -> str:
    var buf = string.String.create()
    buf.append("duplicate field ")
    buf.append(struct_name)
    buf.append(".")
    buf.append(field)
    return buf.as_str()


public function field_type_mismatch_message(struct_name: str, field: str, expected: types.Type, got: types.Type) -> str:
    var buf = string.String.create()
    buf.append("field ")
    buf.append(struct_name)
    buf.append(".")
    buf.append(field)
    buf.append(" expects ")
    buf.append(types.type_to_string(expected))
    buf.append(", got ")
    buf.append(types.type_to_string(got))
    return buf.as_str()


public function dup_param_message(func_name: str, param: str) -> str:
    var buf = string.String.create()
    buf.append("duplicate parameter ")
    buf.append(param)
    buf.append(" in function ")
    buf.append(func_name)
    return buf.as_str()


## The host's `<kind> <name> uses reserved built-in type name <name>`.
public function reserved_value_message(kind_label: str, name: str) -> str:
    var buf = string.String.create()
    buf.append(kind_label)
    buf.append(" ")
    buf.append(name)
    buf.append(" uses reserved built-in type name ")
    buf.append(name)
    return buf.as_str()


## Explicit type arguments on a foreign function (`rl.set_shader_value[float](…)`).
##
## The foreign signature is a boundary projection, so there is no generic
## declaration to instantiate: lowering used to die on exactly this call with
## "could not find generic function decl" and a SIGABRT.
public function foreign_type_args_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("cannot supply type arguments to foreign function ")
    buf.append(name)
    return buf.as_str()


## Explicit type arguments on a function that declares no type parameters
## (`helper[int](x)`), which is a mistake rather than an unsupported form.
public function non_generic_type_args_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("function ")
    buf.append(name)
    buf.append(" does not take type arguments")
    return buf.as_str()


## A call on a builtin type that has no call constructor (`str_buffer[64]()`).
##
## The type is zero-initialized through a declaration instead
## (`var buffer: str_buffer[64]`).  This is a diagnostic, not a codegen path:
## before it existed the call typed as `error`, `check` passed, and the C backend
## emitted a `void` declaration plus calls to a function that did not exist.
public function builtin_type_call_message(name: str) -> str:
    var buf = string.String.create()
    buf.append("builtin type ")
    buf.append(name)
    buf.append(" cannot be called; declare a value of that type instead")
    return buf.as_str()


## An operator that has no floating-point form was given a float operand.
##
## `% & | ^ << >>` are integer-only in C and in the manual (which restricts `%`
## to integer lanes even for SIMD), but the analyzer promoted a float sibling to
## the common numeric type, so `check` accepted what the C compiler then rejected
## with "invalid operands to binary".
public function integer_only_operator_message(op: str, left: types.Type, right: types.Type) -> str:
    var buf = string.String.create()
    buf.append("operator '")
    buf.append(op)
    buf.append("' requires integer operands, got ")
    buf.append(types.type_to_string(left))
    buf.append(" and ")
    buf.append(types.type_to_string(right))
    return buf.as_str()


## Shared attribute-argument range diagnostic detail (`value 300 is out of
## range for ubyte`), used by both the compiler and `mtc inspect`.
public function attribute_argument_range_detail(type_name: str, value: long) -> str:
    var buf = string.String.create()
    buf.append("value ")
    fmt.append_long(ref_of(buf), value)
    buf.append(" is out of range for ")
    buf.append(type_name)
    return buf.as_str()


public function attribute_argument_range_message(
    attr_name: str,
    arg_name: str,
    type_name: str,
    value: long,
) -> str:
    var buf = string.String.create()
    buf.append("attribute '")
    buf.append(attr_name)
    buf.append("' argument '")
    buf.append(arg_name)
    buf.append("' ")
    buf.append(attribute_argument_range_detail(type_name, value))
    return buf.as_str()
