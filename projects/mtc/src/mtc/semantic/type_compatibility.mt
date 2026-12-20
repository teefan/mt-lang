## Full type assignability — determines whether a value of `actual` type may be
## stored into a binding/parameter/field of `expected` type.
##
## Mirrors Ruby's `types_compatible?` (type_compatibility.rb): a positive chain
## of explicit coercions, with a fallback to `definitely_incompatible`.  Any pair
## that is NOT provably incompatible is treated as compatible (permissive).

import std.map as map_mod
import std.str
import std.string as string

import mtc.parser.ast as ast
import mtc.semantic.types as types


## Integer evaluation of a constant expression, folded against a `const` table:
## integer/char literals, named constants, unary `-`/`~`, and the integer
## arithmetic/bitwise operators.  Mirrors the host's
## `evaluate_compile_time_const_value` reach for the value-range coercion: any
## expression with a statically-known integer value (a literal, a named const,
## or arithmetic over them) is subject to the same range test.
public function fold_int_constant(
    const_values: ptr[map_mod.Map[str, ptr[ast.Expr]]]?,
    ep: ptr[ast.Expr]?,
) -> Option[long]:
    return fold_int_constant_depth(const_values, ep, 0)


function fold_int_constant_depth(
    const_values: ptr[map_mod.Map[str, ptr[ast.Expr]]]?,
    ep: ptr[ast.Expr]?,
    depth: int,
) -> Option[long]:
    if depth > 32:
        return Option[long].none
    let p = ep else:
        return Option[long].none
    unsafe:
        match read(p):
            ast.Expr.expr_integer_literal as lit:
                return Option[long].some(value = lit.value)
            ast.Expr.expr_char_literal as ch:
                return Option[long].some(value = long<-ch.value)
            ast.Expr.expr_identifier as id:
                let table_ptr = const_values else:
                    return Option[long].none
                let chain = unsafe: read(table_ptr).get(id.name)
                if chain != null:
                    return fold_int_constant_depth(const_values, read(chain), depth + 1)
                return Option[long].none
            ast.Expr.expr_member_access as ma:
                # An imported constant (`sdl.ALPHA_OPAQUE`) is recorded under
                # its qualified source name by `record_imported_constants`.
                let table_ptr = const_values else:
                    return Option[long].none
                unsafe:
                    match read(ma.receiver):
                        ast.Expr.expr_identifier as rid:
                            var key = string.String.create()
                            key.append(rid.name)
                            key.append(".")
                            key.append(ma.member_name)
                            let chain = read(table_ptr).get(key.as_str())
                            if chain != null:
                                return fold_int_constant_depth(const_values, read(chain), depth + 1)
                            return Option[long].none
                        _:
                            return Option[long].none
            ast.Expr.expr_unary_op as un:
                let v = fold_int_constant_depth(const_values, un.operand, depth + 1) else:
                    return Option[long].none
                if un.operator == "-":
                    return Option[long].some(value = -v)
                if un.operator == "~":
                    return Option[long].some(value = ~v)
                if un.operator == "+":
                    return Option[long].some(value = v)
                return Option[long].none
            ast.Expr.expr_binary_op as bin:
                let l = fold_int_constant_depth(const_values, bin.left, depth + 1) else:
                    return Option[long].none
                let r = fold_int_constant_depth(const_values, bin.right, depth + 1) else:
                    return Option[long].none
                if bin.operator == "+":
                    return Option[long].some(value = l + r)
                if bin.operator == "-":
                    return Option[long].some(value = l - r)
                if bin.operator == "*":
                    return Option[long].some(value = l * r)
                if bin.operator == "/":
                    if r == 0:
                        return Option[long].none
                    return Option[long].some(value = l / r)
                if bin.operator == "%":
                    if r == 0:
                        return Option[long].none
                    return Option[long].some(value = l % r)
                if bin.operator == "<<":
                    if r < 0 or r >= 64:
                        return Option[long].none
                    return Option[long].some(value = l << r)
                if bin.operator == ">>":
                    if r < 0 or r >= 64:
                        return Option[long].none
                    return Option[long].some(value = l >> r)
                if bin.operator == "|":
                    return Option[long].some(value = l | r)
                if bin.operator == "&":
                    return Option[long].some(value = l & r)
                if bin.operator == "^":
                    return Option[long].some(value = l ^ r)
                return Option[long].none
            _:
                return Option[long].none


## True when the expression is a compile-time numeric literal (integer, float,
## or char), including a unary-minus literal like `-42`.  The host's
## `exact_compile_time_numeric_compatibility?` folds the value and requires it
## to fit the target; an unevaluable *chain* is not accepted for an integer
## target.  This predicate gates the contextual int→float / char forms, where
## the value range is not folded by the self.
public function is_numeric_literal_expr(ep: ptr[ast.Expr]?) -> bool:
    let p = ep else:
        return false
    unsafe:
        match read(p):
            ast.Expr.expr_integer_literal:
                return true
            ast.Expr.expr_float_literal:
                return true
            ast.Expr.expr_char_literal:
                return true
            ast.Expr.expr_unary_op as u:
                if u.operator == "-":
                    return is_numeric_literal_expr(u.operand)
                return false
            _:
                return false


## True when `ep` is a numeric literal, or an `if` expression whose branches
## are all numeric literals.  The self's expected-type inference types such a
## chain at the target type, so the chain itself clears the host's range test
## only for the contextual int→float and char forms.
public function is_numeric_literal_valued_expr(ep: ptr[ast.Expr]?) -> bool:
    let p = ep else:
        return false
    unsafe:
        match read(p):
            ast.Expr.expr_if as iff:
                return is_numeric_literal_valued_expr(iff.then_expr) and is_numeric_literal_valued_expr(iff.else_expr)
            _:
                return is_numeric_literal_expr(p)


## True when `ep` is a binary operator expression.
public function is_binary_op_expr(ep: ptr[ast.Expr]?) -> bool:
    let p = ep else:
        return false
    unsafe:
        match read(p):
            ast.Expr.expr_binary_op:
                return true
            _:
                return false


## The primitive name of `t` when it is a primitive integer, else the empty
## string (which `is_fixed_width_integer_name` rejects).
function integer_primitive_name(t: types.Type) -> str:
    match t:
        types.Type.ty_primitive as p:
            return p.name
        _:
            return ""


## The host's `exact_compile_time_numeric_compatibility?` as a tri-state:
## `some(true)` when `source_expr` folds to an integer constant that fits the
## numeric `target`'s range, `some(false)` when it folds to a value that does
## NOT fit (the host rejects it), and `none` when the value is not
## statically-known (fall through to the structural rules).
public function constant_fits_target(
    target: types.Type,
    source_expr: ptr[ast.Expr]?,
    const_values: ptr[map_mod.Map[str, ptr[ast.Expr]]]?,
) -> Option[bool]:
    let target_name = integer_primitive_name(target)
    if not types.is_fixed_width_integer_name(target_name):
        return Option[bool].none
    # A literal (or an expression over literals) folds without a `const` table;
    # the table is only needed to resolve named constants.
    match fold_int_constant(const_values, source_expr):
        Option.some as folded:
            return Option[bool].some(value = types.integer_constant_fits(target_name, folded.value))
        Option.none:
            return Option[bool].none


## Returns true when a value of `actual` type is assignable to `expected`.
## `source_expr` carries the source expression for the compile-time numeric
## coercion and `const_values` is the `const` table that coercion folds against;
## pass a null expression when the source is not available (recursive type-arg
## calls) — the coercion then cannot fire.
##
## Rules are checked in order; the first match wins.
public function types_compatible(expected: types.Type, actual: types.Type, source_expr: ptr[ast.Expr]?) -> bool:
    return types_compatible_with_consts(expected, actual, source_expr, null)


## As `types_compatible`, with an explicit `const` table for the compile-time
## numeric coercion.  `const_values` null disables the coercion (the literal-only
## form still applies).  A parenthesized value list coerces to an array or span
## at every expected-type boundary; the lowering materializes it there.
public function types_explicitly_compatible_with_consts(
    expected: types.Type,
    actual: types.Type,
    source_expr: ptr[ast.Expr]?,
    const_values: ptr[map_mod.Map[str, ptr[ast.Expr]]]?,
) -> bool:
    # 1  Compile-time numeric sources: the host's
    #    `exact_compile_time_numeric_compatibility?` — an expression whose value
    #    folds to an integer constant is assignable to a numeric target whose
    #    range holds that value (`let x: ubyte = 200` fits, `256` does not, and
    #    a named constant is folded the same way).  A binary operator is *not*
    #    folded here: the host types its literal operands with the expected type
    #    (`propagating_expected_type` + `harmonize_binary_integer_literal_types`),
    #    so the binary's own type already carries the answer.  A literal-valued
    #    branch chain stays permissive for the same reason.
    #
    #    The range test only applies when the source type is not already the
    #    target: the host's `types_compatible?` returns on
    #    `actual_type == expected_type` before reaching the numeric coercion, so
    #    a `ulong` literal the parser stores as a negative `long`
    #    (`14695981039346656037`) keeps its declared type and passes.
    #    A literal-valued `if` chain is not a substitute for the range test: the
    #    host accepts `let x: ubyte = if c: 32 else: 200` because both branches
    #    *fit* (the expected-type inference does that), and rejects
    #    `if c: 300 else: 200` because one branch does not.  So an integer
    #    target only accepts a source whose folded value fits — an unevaluable
    #    chain falls through to the structural rules.  Float targets keep the
    #    contextual int→float coercion for a literal chain, which has no range
    #    fold on the self side.
    #
    #    A *nullable* target does not run the compile-time numeric coercion at
    #    all: the host's `exact_compile_time_numeric_compatibility?` requires a
    #    primitive target, and its only nullable rule is exact-base auto-wrap
    #    (`T` -> `T?`).  `let x: ubyte? = 200` is therefore invalid.
    if source_expr != null and not types.is_nullable_type(expected) and not types.type_equals(expected, actual):
        let bare = types.unwrap_nullable(expected)
        if types.is_char_type(bare):
            # An integer-valued source is assignable to `char` when the value is
            # in `[0, 255]` — reject non-integer binary ops and float literals.
            if is_binary_op_expr(source_expr):
                return types.is_integer_type(actual) or types.is_char_type(actual)
            match constant_fits_target(bare, source_expr, const_values):
                Option.some as fits:
                    return fits.value
                Option.none:
                    return false
        else if types.is_numeric(bare):
            if not is_binary_op_expr(source_expr):
                match constant_fits_target(bare, source_expr, const_values):
                    Option.some as fits:
                        return fits.value
                    Option.none:
                        if types.is_float_type(bare) and is_numeric_literal_valued_expr(source_expr):
                            return true

    # 2  Unresolved types never force a mismatch — including types that merely
    #     contain an unresolved component (e.g. `Keys[<error>, ptr_uint]` from
    #     an unsubstituted type parameter).
    if types.contains_error(expected) or types.contains_error(actual):
        return true

    # 3  Structural identity — the common fast path.
    if types.type_equals(expected, actual):
        return true

    # 3b Null literal: only a nullable target accepts it.  A typed null must
    #    match the nullable base (`null[ptr[int]]` into `ptr[int]?`); the host's
    #    `null_assignable_to?`.  External typed-null pointer compatibility is a
    #    foreign-call concern handled by the call site.
    match actual:
        types.Type.ty_null as nt:
            if not types.is_nullable_type(expected):
                return false
            let target = nt.target
            if target == null:
                return true
            var target_type: types.Type
            unsafe:
                target_type = read(target)
            return types_compatible_with_consts(types.unwrap_nullable(expected), target_type, null, const_values)
        _:
            pass

    # 3c Direct task expression passed where a `proc() -> Task[...]` root is
    #    expected (`aio.wait(async_fn())`, `aio.run(async_fn())`): the lowering
    #    bridges the task into a root proc, so this is explicitly compatible and
    #    must not fall through to the permissive fallback (which strict-types
    #    would warn about).
    if task_root_proc_bridge_compatible(expected, actual):
        return true

    # 4  ref[T] ↔ ref[T]: compare referenced pointee types.
    let e_is_ref = types.is_ref_type(expected)
    let a_is_ref = types.is_ref_type(actual)
    if e_is_ref and a_is_ref:
        let e_elem = types.pointer_element(expected)
        let a_elem = types.pointer_element(actual)
        return types_compatible_with_consts(e_elem, a_elem, null, const_values)

    # 5  Auto-wrap:  T  →  T?   (non-nullable stored into an optional).  The
    #    host's only nullable rule is exact base equality plus its pointer
    #    coercions (`expected_type.is_a?(Nullable) && actual_type ==
    #    expected_type.base`, then mutable-to-const / owning-to-raw); a numeric
    #    literal does not coerce into a nullable numeric target.
    let e_nullable = types.is_nullable_type(expected)
    let a_nullable = types.is_nullable_type(actual)
    if e_nullable and not a_nullable:
        let base = types.unwrap_nullable(expected)
        if types.type_equals(base, actual):
            return true
        return nullable_base_pointer_compatible(base, actual)

    # 6  Both nullable: the bases must be equal, or a pointer coercion.
    if e_nullable and a_nullable:
        let expected_base = types.unwrap_nullable(expected)
        let actual_base = types.unwrap_nullable(actual)
        if types.type_equals(expected_base, actual_base):
            return true
        return nullable_base_pointer_compatible(expected_base, actual_base)

    # 6b A nullable target accepts nothing else.  Continuing into the pointer,
    #    array/span and str/cstr rules would let a non-nullable source through
    #    a nullable target the host rejects (`cstr?` from `str`).
    if e_nullable:
        return false

    # 7  ptr[T]  →  const_ptr[T]   (mutable-to-const pointer coercion).
    match actual:
        types.Type.ty_generic as ag:
            let ag_bp = unsafe: read(ag.payload)
            if ag_bp.name == "ptr":
                match expected:
                    types.Type.ty_generic as eg:
                        let eg_bp = unsafe: read(eg.payload)
                        if eg_bp.name == "const_ptr" and eg_bp.args.len >= 1 and ag_bp.args.len >= 1:
                            return types_compatible_with_consts(
                                unsafe: read(eg_bp.args.data + 0),
                                unsafe: read(ag_bp.args.data + 0),
                                null,
                                const_values,
                            )
                    _:
                        pass
        _:
            pass

    # 8  own[T]  →  ptr[T] / const_ptr[T]   (owning-to-raw pointer coercion).
    match actual:
        types.Type.ty_generic as ag:
            let ag_bp = unsafe: read(ag.payload)
            if ag_bp.name == "own":
                match expected:
                    types.Type.ty_generic as eg:
                        let eg_bp = unsafe: read(eg.payload)
                        if (eg_bp.name == "ptr" or eg_bp.name == "const_ptr") and eg_bp.args.len >= 1 and ag_bp.args.len >= 1:
                            return types_compatible_with_consts(
                                unsafe: read(eg_bp.args.data + 0),
                                unsafe: read(ag_bp.args.data + 0),
                                null,
                                const_values,
                            )
                    _:
                        pass
        _:
            pass

    # 9  array[T, N]  →  span[T] / const_span[T]  (fixed array coerces to a
    #    slice; a read-only view is always safe, a writable one only for
    #    mutable storage, which the const-storage check enforces at the site).
    match actual:
        types.Type.ty_generic as ag2:
            let ag2_bp = unsafe: read(ag2.payload)
            if ag2_bp.name == "array":
                match expected:
                    types.Type.ty_generic as eg2:
                        let eg2_bp = unsafe: read(eg2.payload)
                        if (eg2_bp.name == "span" or eg2_bp.name == "const_span") and
                            eg2_bp.args.len >= 1 and ag2_bp.args.len >= 1:
                            return types_compatible_with_consts(
                                unsafe: read(eg2_bp.args.data + 0),
                                unsafe: read(ag2_bp.args.data + 0),
                                null,
                                const_values,
                            )
                    _:
                        pass
        _:
            pass

    # 9b span[T]  →  const_span[T]   (a writable view widens to read-only).
    match actual:
        types.Type.ty_generic as asg:
            let asg_bp = unsafe: read(asg.payload)
            if asg_bp.name == "span" and asg_bp.args.len >= 1:
                match expected:
                    types.Type.ty_generic as esg:
                        let esg_bp = unsafe: read(esg.payload)
                        if esg_bp.name == "const_span" and esg_bp.args.len >= 1:
                            return types_compatible_with_consts(
                                unsafe: read(esg_bp.args.data + 0),
                                unsafe: read(asg_bp.args.data + 0),
                                null,
                                const_values,
                            )
                    _:
                        pass
        _:
            pass

    # 10  str  →  cstr   (Milk Tea string view passed where a C string is expected).
    match actual:
        types.Type.ty_str:
            match expected:
                types.Type.ty_primitive as ep:
                    if ep.name == "cstr":
                        return true
                _:
                    pass
        _:
            pass

    # 11  Explicit runtime coercions the compiler relies on: numeric widening,
    #     shared borrows (`ref[T] <- T`), interface erasure (`dyn[I] -> dyn`),
    #     and structurally equal function/tuple types.  Each rule is a subset of
    #     the pairs the permissive fallback already accepted, so it removes a
    #     strict warning without changing compatibility.
    if numeric_widening_compatible(expected, actual):
        return true
    if ref_borrow_compatible(expected, actual):
        return true
    if dyn_compatible(expected, actual):
        return true
    if same_function_type(expected, actual):
        return true
    if same_tuple_type(expected, actual):
        return true
    if tuple_literal_to_array_compatible(expected, actual, source_expr):
        return true
    if tuple_literal_to_span_compatible(expected, actual, source_expr):
        return true

    # 12  The permissive negative-only fallback lives in
    #     `types_compatibility_status`; this function is the explicit rule chain.
    return false


function primitive_name(t: types.Type) -> Option[str]:
    match t:
        types.Type.ty_primitive as p:
            return Option[str].some(value = p.name)
        _:
            return Option[str].none


function integer_rank_name(name: str) -> int:
    if name == "byte" or name == "ubyte":
        return 1
    if name == "short" or name == "ushort":
        return 2
    if name == "int" or name == "uint":
        return 3
    if name == "long" or name == "ulong" or name == "ptr_int" or name == "ptr_uint":
        return 4
    return 0


function signed_integer_name(name: str) -> bool:
    return name == "byte" or name == "short" or name == "int" or name == "long" or name == "ptr_int"


function unsigned_integer_name(name: str) -> bool:
    return name == "ubyte" or name == "ushort" or name == "uint" or name == "ulong" or name == "ptr_uint"


function numeric_widening_compatible(expected: types.Type, actual: types.Type) -> bool:
    let an = primitive_name(actual) else:
        return false
    let en = primitive_name(expected) else:
        return false
    if types.is_integer_name(an) and (en == "float" or en == "double"):
        return true
    if an == "float" and en == "double":
        return true
    if types.is_integer_name(an) and types.is_integer_name(en):
        let ar = integer_rank_name(an)
        let er = integer_rank_name(en)
        if ar == 0 or er == 0 or er < ar:
            return false
        if er > ar:
            # Widening may cross into a signed target (ubyte -> int), but a
            # negative signed value must not silently become unsigned.
            return not (signed_integer_name(an) and unsigned_integer_name(en))
        # Same width: only a same-signedness conversion is implicit (`int ->
        # uint` and `uint -> int` require a cast).
        return (
            (signed_integer_name(an) and signed_integer_name(en))
            or (unsigned_integer_name(an) and unsigned_integer_name(en))
        )
    return false


## A shared borrow is assignable from its referent: `ref[T] <- T`.  A `ref`
## argument list may start with an explicit lifetime, so the referent is last.
function ref_borrow_compatible(expected: types.Type, actual: types.Type) -> bool:
    match expected:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if g_bp.name != "ref" or g_bp.args.len < 1:
                return false
            let referent = unsafe: read(g_bp.args.data + (g_bp.args.len - 1))
            return types.type_equals(referent, actual)
        _:
            return false


function is_bare_dyn(t: types.Type) -> bool:
    match t:
        types.Type.ty_named as n:
            return unsafe: read(n.payload).name == "dyn"
        _:
            return false


## `dyn[Iface]` erases to the untyped `dyn`; a typed-to-typed match must agree
## on the interface and its arguments.
function dyn_compatible(expected: types.Type, actual: types.Type) -> bool:
    if is_bare_dyn(expected):
        match actual:
            types.Type.ty_dyn:
                return true
            types.Type.ty_named:
                return is_bare_dyn(actual)
            _:
                return false
    match expected:
        types.Type.ty_dyn:
            match actual:
                types.Type.ty_dyn:
                    return types.type_equals(expected, actual)
                _:
                    return false
        _:
            return false


## The inner payload type of a `Task[T]` (generic or imported alias), or none.
function task_inner_type(t: types.Type) -> Option[types.Type]:
    match t:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            if g_bp.name == "Task" and g_bp.args.len == 1:
                return Option[types.Type].some(value = unsafe: read(g_bp.args.data + 0))
            return Option[types.Type].none
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            if im_bp.name == "Task" and im_bp.args.len == 1:
                return Option[types.Type].some(value = unsafe: read(im_bp.args.data + 0))
            return Option[types.Type].none
        _:
            return Option[types.Type].none


## `proc() -> Task[T]` accepts a direct `Task[T]` expression in `wait`/`run`
## call positions; the lowering wraps the task in a task-root proc.
function task_root_proc_bridge_compatible(expected: types.Type, actual: types.Type) -> bool:
    match expected:
        types.Type.ty_function as ft:
            let ft_ft = unsafe: read(ft.payload)
            if not ft_ft.is_proc or ft_ft.params.len != 0:
                return false
            let inner_expected = task_inner_type(unsafe: read(ft_ft.return_type)) else:
                return false
            let inner_actual = task_inner_type(actual) else:
                return false
            if types.contains_type_var(inner_expected) or types.contains_error(inner_expected):
                return true
            return types.type_equals(inner_expected, inner_actual)
        _:
            return false


function same_function_type(expected: types.Type, actual: types.Type) -> bool:
    match expected:
        types.Type.ty_function as ef:
            match actual:
                types.Type.ty_function as af:
                    if types.type_equals(expected, actual):
                        return true
                    let ef_ft = unsafe: read(ef.payload)
                    let af_ft = unsafe: read(af.payload)
                    # Allow explicit `fn -> proc` lifting when signatures match exactly.
                    if ef_ft.is_proc and not af_ft.is_proc:
                        if ef_ft.variadic != af_ft.variadic:
                            return false
                        if ef_ft.params.len != af_ft.params.len:
                            return false
                        var i: ptr_uint = 0
                        while i < ef_ft.params.len:
                            if not types.type_equals(
                                unsafe: read(ef_ft.params.data + i),
                                unsafe: read(af_ft.params.data + i),
                            ):
                                return false
                            i += 1
                        return types.type_equals(
                            unsafe: read(ef_ft.return_type),
                            unsafe: read(af_ft.return_type),
                        )
                    return false
                _:
                    return false
        _:
            return false


function same_tuple_type(expected: types.Type, actual: types.Type) -> bool:
    match expected:
        types.Type.ty_tuple:
            match actual:
                types.Type.ty_tuple:
                    return types.type_equals(expected, actual)
                _:
                    return false
        _:
            return false


## A parenthesized value list is the language's array/span literal form:
## `var a: array[int, 3] = (1, 2, 3)` and `span_range = (1.0, 2.0)`.
## Accept it only when the source expression really is an expression list and
## the target's element type agrees; a tuple-valued variable is not a literal.
function tuple_literal_source(source_expr: ptr[ast.Expr]?) -> bool:
    let ep = source_expr else:
        return false
    match unsafe: read(ep):
        ast.Expr.expr_expression_list:
            return true
        ast.Expr.expr_named as named:
            return tuple_literal_source(named.value)
        _:
            return false


## A nested array/span element cannot be initialized from another array value
## in C; parenthesized literals of those element types stay unsupported rather
## than passing `check` and failing in the C compiler.
function collection_literal_element_unsupported(elem_ty: types.Type) -> bool:
    match elem_ty:
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            return g_bp.name == "array" or g_bp.name == "span" or g_bp.name == "const_span"
        _:
            return false


function tuple_literal_to_array_compatible(
    expected: types.Type,
    actual: types.Type,
    source_expr: ptr[ast.Expr]?,
) -> bool:
    if not tuple_literal_source(source_expr):
        return false
    match actual:
        types.Type.ty_tuple as t:
            let t_bp = unsafe: read(t.payload)
            match expected:
                types.Type.ty_generic as g:
                    let g_bp = unsafe: read(g.payload)
                    if g_bp.name != "array" or g_bp.args.len < 2:
                        return false
                    let elem_ty = unsafe: read(g_bp.args.data + 0)
                    if collection_literal_element_unsupported(elem_ty):
                        return false
                    let len_ty = unsafe: read(g_bp.args.data + 1)
                    match len_ty:
                        types.Type.ty_literal_int as lit:
                            if lit.value != long<-t_bp.elements.len:
                                return false
                        _:
                            return false
                    var i: ptr_uint = 0
                    while i < t_bp.elements.len:
                        unsafe:
                            if not types_compatible_with_consts(
                                elem_ty,
                                read(t_bp.elements.data + i),
                                null,
                                null,
                            ):
                                return false
                        i += 1
                    return true
                _:
                    return false
        _:
            return false


function tuple_literal_to_span_compatible(
    expected: types.Type,
    actual: types.Type,
    source_expr: ptr[ast.Expr]?,
) -> bool:
    if not tuple_literal_source(source_expr):
        return false
    match actual:
        types.Type.ty_tuple as t:
            let t_bp = unsafe: read(t.payload)
            match expected:
                types.Type.ty_generic as g:
                    let g_bp = unsafe: read(g.payload)
                    if (g_bp.name != "span" and g_bp.name != "const_span") or g_bp.args.len < 1:
                        return false
                    let elem_ty = unsafe: read(g_bp.args.data + 0)
                    if collection_literal_element_unsupported(elem_ty):
                        return false
                    var i: ptr_uint = 0
                    while i < t_bp.elements.len:
                        unsafe:
                            if not types_compatible_with_consts(
                                elem_ty,
                                read(t_bp.elements.data + i),
                                null,
                                null,
                            ):
                                return false
                        i += 1
                    return true
                _:
                    return false
        _:
            return false

## Compatibility plus whether the answer came only from the permissive
## negative-only fallback.  `--strict-types` reports the latter as warnings; the
## normal compatibility API ignores the distinction.
public struct CompatibilityStatus:
    compatible: bool
    used_fallback: bool


public function types_compatibility_status(
    expected: types.Type,
    actual: types.Type,
    source_expr: ptr[ast.Expr]?,
    const_values: ptr[map_mod.Map[str, ptr[ast.Expr]]]?,
) -> CompatibilityStatus:
    if types_explicitly_compatible_with_consts(expected, actual, source_expr, const_values):
        return CompatibilityStatus(compatible = true, used_fallback = false)
    if not types.definitely_incompatible(expected, actual):
        return CompatibilityStatus(compatible = true, used_fallback = true)
    return CompatibilityStatus(compatible = false, used_fallback = false)


public function types_compatible_with_consts(
    expected: types.Type,
    actual: types.Type,
    source_expr: ptr[ast.Expr]?,
    const_values: ptr[map_mod.Map[str, ptr[ast.Expr]]]?,
) -> bool:
    return types_compatibility_status(expected, actual, source_expr, const_values).compatible


## External/foreign call argument compatibility: the structural assignability
## rule plus the FFI boundary coercions the host's
## `argument_types_compatible?(external: true)` adds.  The call site passes the
## declared public parameter type, not the lowering's boundary projection.
public function types_compatibility_external_status(
    expected: types.Type,
    actual: types.Type,
    source_expr: ptr[ast.Expr]?,
    const_values: ptr[map_mod.Map[str, ptr[ast.Expr]]]?,
) -> CompatibilityStatus:
    let status = types_compatibility_status(expected, actual, source_expr, const_values)
    if status.compatible:
        return status
    if external_cstr_argument_compatible(expected, actual):
        return CompatibilityStatus(compatible = true, used_fallback = false)
    if external_void_pointer_argument_compatible(expected, actual):
        return CompatibilityStatus(compatible = true, used_fallback = false)
    return CompatibilityStatus(compatible = false, used_fallback = false)


## A `str` public parameter with a `cstr` boundary (`str as cstr`) accepts a
## `cstr` argument as well as `str` (the host's
## `foreign_cstr_argument_compatible?`).
function external_cstr_argument_compatible(expected: types.Type, actual: types.Type) -> bool:
    match actual:
        types.Type.ty_primitive as ap:
            if ap.name != "cstr":
                return false
        _:
            return false
    match expected:
        types.Type.ty_str:
            return true
        types.Type.ty_primitive as ep:
            return ep.name == "str"
        _:
            return false


## The host's `external_void_pointer_argument_compatibility?`: a pointer
## argument may cross an FFI boundary when either pointee is `void`, except a
## const pointer narrowed to a mutable one.  Nullable wrappers compare their
## bases; an actual nullable into a non-null target is rejected.
function external_void_pointer_argument_compatible(expected: types.Type, actual: types.Type) -> bool:
    match expected:
        types.Type.ty_nullable as en:
            match actual:
                types.Type.ty_nullable as an:
                    return external_void_pointer_argument_compatible(unsafe: read(en.base), unsafe: read(an.base))
                _:
                    return external_void_pointer_argument_compatible(unsafe: read(en.base), actual)
        _:
            pass
    match actual:
        types.Type.ty_nullable:
            return false
        _:
            pass
    if not types.is_pointer_type(expected) or not types.is_pointer_type(actual):
        return false
    # Never implicitly construct an owning `own[T]` from a raw void pointer.
    if types.is_own_type(expected):
        return false
    match actual:
        types.Type.ty_generic as ag:
            let ag_bp = unsafe: read(ag.payload)
            if ag_bp.name == "const_ptr":
                match expected:
                    types.Type.ty_generic as eg:
                        let eg_bp = unsafe: read(eg.payload)
                        if eg_bp.name == "ptr":
                            return false
                    _:
                        pass
        _:
            pass
    return types.is_void(types.pointer_element(expected)) or types.is_void(types.pointer_element(actual))


## The pointer coercions a nullable target accepts on non-nullable bases:
## `ptr[T]` -> `const_ptr[T]` and `own[T]` -> `ptr[T]`/`const_ptr[T]` (the
## host's `mutable_to_const_pointer_compatibility?` and
## `own_to_raw_pointer_compatibility?`).
function nullable_base_pointer_compatible(expected_base: types.Type, actual_base: types.Type) -> bool:
    # The self checks a method's declared signature before substituting the
    # receiver's type arguments; a type variable is permissive until the
    # lowering resolves it (the host compares the substituted types).
    if types.contains_type_var(expected_base) or types.contains_type_var(actual_base):
        return true
    unsafe:
        match actual_base:
            types.Type.ty_generic as ag:
                let ag_bp = unsafe: read(ag.payload)
                if ag_bp.args.len < 1:
                    return false
                let actual_element = read(ag_bp.args.data + 0)
                if ag_bp.name == "ptr":
                    match expected_base:
                        types.Type.ty_generic as eg:
                            let eg_bp = unsafe: read(eg.payload)
                            if eg_bp.name == "const_ptr" and eg_bp.args.len >= 1:
                                return types_compatible_with_consts(
                                    read(eg_bp.args.data + 0),
                                    actual_element,
                                    null,
                                    null,
                                )
                        _:
                            pass
                if ag_bp.name == "own":
                    match expected_base:
                        types.Type.ty_generic as eg2:
                            let eg2_bp = unsafe: read(eg2.payload)
                            if (eg2_bp.name == "ptr" or eg2_bp.name == "const_ptr") and eg2_bp.args.len >= 1:
                                return types_compatible_with_consts(
                                    read(eg2_bp.args.data + 0),
                                    actual_element,
                                    null,
                                    null,
                                )
                        _:
                            pass
            _:
                pass
    return false
