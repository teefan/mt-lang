## Checked array/span index helper emission, extracted from c_backend/c_backend.mt.

import std.string as string

import mtc.c_naming as naming
import mtc.ir as ir
import mtc.semantic.types as types
import mtc.strings
import mtc.c_backend.c_backend as c_backend


public function emit_checked_index_helper(
    e: ref[c_backend.Emitter],
    receiver_type: types.Type,
    nullable: bool,
    read_only: bool,
) -> void:
    let elem_type = c_backend.array_element_type(receiver_type)
    let const_ok = read_only and const_index_capable(elem_type)
    let qualifier = if const_ok: "const " else: ""
    let helper_name = if nullable: nullable_array_index_helper_name(receiver_type) else: checked_array_index_helper_name(
        receiver_type,
        read_only,
    )
    # When the element is itself an array (e.g. array[array[float, 2], 6]) the
    # parameter and the return type are *pointers to the element* (the host's
    # nested declarator) and the call passes the receiver decayed:
    #   static inline float (*name(float (*array)[2], uintptr_t index))[2]
    #     { … return &array[index]; }
    if c_backend.is_array_type(elem_type):
        let inner_c = c_backend.c_type(c_backend.array_element_type(elem_type))
        let m = c_backend.long_to_str(c_backend.array_length(elem_type))
        let name_arr = helper_name
        var asig = string.String.create()
        asig.append("static inline ")
        asig.append(qualifier)
        asig.append(inner_c)
        asig.append(" (*")
        asig.append(name_arr)
        asig.append("(")
        asig.append(qualifier)
        asig.append(inner_c)
        asig.append(" (*array)[")
        asig.append(m)
        asig.append("], uintptr_t index))[")
        asig.append(m)
        asig.append("] {")
        c_backend.emit_line(e, asig.as_str())
        c_backend.emit_line(
            e, c_backend.index_bounds_body(c_backend.long_to_str(c_backend.array_length(receiver_type)), nullable)
        )
        c_backend.emit_line(e, "  return &array[index];")
        c_backend.emit_line(e, "}")
        return
    let elem_c = c_backend.c_type(elem_type)
    let n = c_backend.long_to_str(c_backend.array_length(receiver_type))
    let name = helper_name
    # A raw function-pointer element needs the nested declarator spelled out; a
    # proc element is the synthesized closure *struct* (`mt_proc_*`) and uses
    # the ordinary pointer declarator (`c_type` renders the struct name).
    var raw_fn = false
    match elem_type:
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            raw_fn = not fnt_ft.is_proc
        _:
            pass
    var sig = string.String.create()
    sig.append("static inline ")
    if raw_fn:
        match elem_type:
            types.Type.ty_function as fnt:
                let fnt_ft = unsafe: read(fnt.payload)
                #   static inline RET (**name(RET (*array)[N], uintptr_t index))(params)
                unsafe:
                    sig.append(c_backend.c_type(read(fnt_ft.return_type)))
                sig.append(" (**")
                sig.append(name)
                sig.append("(")
                # The parameter is a pointer to the element (a function pointer):
                # `RET (**array)(params)` — every call passes the receiver decayed
                # (session 44, item 6a).
                sig.append(c_backend.c_fn_ptr_declarator(elem_type, "*array"))
                sig.append(", uintptr_t index))(")
                var fpi: ptr_uint = 0
                while fpi < fnt_ft.params.len:
                    if fpi > 0:
                        sig.append(", ")
                    unsafe:
                        sig.append(c_backend.c_type(read(fnt_ft.params.data + fpi)))
                    fpi += 1
                if fnt_ft.params.len == 0 and not fnt_ft.variadic:
                    sig.append("void")
                if fnt_ft.variadic:
                    if fnt_ft.params.len > 0:
                        sig.append(", ")
                    sig.append("...")
                sig.append(") {")
            _:
                pass
    else:
        sig.append(qualifier)
        sig.append(elem_c)
        sig.append(" *")
        sig.append(name)
        sig.append("(")
        sig.append(qualifier)
        sig.append(elem_c)
        sig.append(" *array, uintptr_t index) {")
    c_backend.emit_line(e, sig.as_str())
    c_backend.emit_line(e, c_backend.index_bounds_body(n, nullable))
    c_backend.emit_line(e, "  return &array[index];")
    c_backend.emit_line(e, "}")


public function emit_checked_span_index_helper(
    e: ref[c_backend.Emitter],
    receiver_type: types.Type,
    nullable: bool,
) -> void:
    let elem = c_backend.array_element_type(receiver_type)
    let elem_c = c_backend.c_type(elem)
    let span_c = c_backend.c_type(receiver_type)
    let read_only = c_backend.is_const_span_type(receiver_type)
    let ret_qualifier = if read_only: "const " else: ""
    let name = if nullable: nullable_span_index_helper_name(receiver_type) else: checked_span_index_helper_name(receiver_type)
    var raw_fn = false
    match elem:
        types.Type.ty_function as fnt:
            let fnt_ft = unsafe: read(fnt.payload)
            raw_fn = not fnt_ft.is_proc
        _:
            pass
    var sig = string.String.create()
    sig.append("static inline ")
    if raw_fn:
        # A raw function-pointer element needs the nested declarator:
        #   static inline RET (**name(SPAN span, uintptr_t index))(params)
        match elem:
            types.Type.ty_function as fnt:
                let fnt_ft = unsafe: read(fnt.payload)
                unsafe:
                    sig.append(c_backend.c_type(read(fnt_ft.return_type)))
                sig.append(" (**")
                sig.append(name)
                sig.append("(")
                sig.append(span_c)
                sig.append(" span, uintptr_t index))(")
                var fpi: ptr_uint = 0
                while fpi < fnt_ft.params.len:
                    if fpi > 0:
                        sig.append(", ")
                    unsafe:
                        sig.append(c_backend.c_type(read(fnt_ft.params.data + fpi)))
                    fpi += 1
                if fnt_ft.params.len == 0 and not fnt_ft.variadic:
                    sig.append("void")
                if fnt_ft.variadic:
                    if fnt_ft.params.len > 0:
                        sig.append(", ")
                    sig.append("...")
                sig.append(") {")
            _:
                pass
    else:
        sig.append(ret_qualifier)
        sig.append(elem_c)
        sig.append(" *")
        sig.append(name)
        sig.append("(")
        sig.append(span_c)
        sig.append(" span, uintptr_t index) {")
    c_backend.emit_line(e, sig.as_str())
    c_backend.emit_line(e, c_backend.span_index_bounds_body(nullable))
    c_backend.emit_line(e, "  return &span.data[index];")
    c_backend.emit_line(e, "}")


## Whether the element type can be spelled with a `const` qualifier in the
## helper signature.  A function/proc leaf needs a `const`-qualified
## pointer-to-function declarator, which the shared C declarator does not build;
## such arrays keep the mutable helper (the checker still rejects writes, so this
## only leaves a C qualifier warning for an exotic type).
function const_index_capable(elem: types.Type) -> bool:
    return not c_backend.array_leaf_is_function(elem)


public function checked_array_index_helper_name(receiver_type: types.Type, read_only: bool) -> str:
    let elem = c_backend.array_element_type(receiver_type)
    var buf = string.String.create()
    buf.append("mt_checked_index_array_")
    match elem:
        types.Type.ty_function:
            # The host names a function/proc element after its C declaration
            # with a placeholder name (`c_backend.c_decl(element, "value")`), e.g.
            # `mt_proc_proc_int value` -> `mt_proc_proc_int_value`.
            buf.append(naming.sanitize_c_identifier(c_backend.c_decl(elem, "value")))
        _:
            buf.append(naming.type_c_key(elem))
    buf.append("_")
    buf.append(c_backend.long_to_str(c_backend.array_length(receiver_type)))
    if read_only and const_index_capable(elem):
        buf.append("_const")
    return buf.as_str()


public function checked_span_index_helper_name(receiver_type: types.Type) -> str:
    match receiver_type:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if g_bp.name == "span" and g_bp.args.len > 0:
                let elem = unsafe: read(g_bp.args.data + 0)
                match elem:
                    types.Type.ty_function:
                        return strings.join_two(
                            "mt_checked_span_index_",
                            naming.sanitize_c_identifier(c_backend.c_decl(elem, "value")),
                        )
                    _:
                        pass
            # A const span gets its own helper: `type_c_key(const_span[int])`
            # already includes the `const_span` name, so the writable and
            # read-only helpers never collide.
            if g_bp.name == "const_span" and g_bp.args.len > 0:
                return strings.join_two("mt_checked_span_index_", naming.type_c_key(receiver_type))
        _:
            pass
    return strings.join_two("mt_checked_span_index_", naming.type_c_key(receiver_type))


## The host's `nullable_array_index_helper_name` (`reinterpret.rb:141`): the
## bounds-checked accessor that returns NULL instead of aborting (`get()`).
public function nullable_array_index_helper_name(receiver_type: types.Type) -> str:
    let elem = c_backend.array_element_type(receiver_type)
    var buf = string.String.create()
    buf.append("mt_nullable_index_array_")
    match elem:
        types.Type.ty_function:
            buf.append(naming.sanitize_c_identifier(c_backend.c_decl(elem, "value")))
        _:
            buf.append(naming.type_c_key(elem))
    buf.append("_")
    buf.append(c_backend.long_to_str(c_backend.array_length(receiver_type)))
    return buf.as_str()


public function nullable_span_index_helper_name(receiver_type: types.Type) -> str:
    match receiver_type:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if g_bp.name == "span" and g_bp.args.len > 0:
                let elem = unsafe: read(g_bp.args.data + 0)
                match elem:
                    types.Type.ty_function:
                        return strings.join_two(
                            "mt_nullable_span_index_",
                            naming.sanitize_c_identifier(c_backend.c_decl(elem, "value")),
                        )
                    _:
                        pass
            if g_bp.name == "const_span" and g_bp.args.len > 0:
                return strings.join_two("mt_nullable_span_index_", naming.type_c_key(receiver_type))
        _:
            pass
    return strings.join_two("mt_nullable_span_index_", naming.type_c_key(receiver_type))

# =============================================================================
#  Checked-index helper generation
# =============================================================================
