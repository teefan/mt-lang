## temp-string-escape — lint rule for dynamic `f"..."` and `str + str`
## temporaries whose views escape a statement or loop scope.
##
## A root `f"..."` value is a compiler-owned heap buffer exposed as a borrowed
## `str`; direct temporaries and `+` concatenations use the per-thread scratch
## allocator. Storing either view into a field, global, container, return value,
## proc capture, or a loop can dangle after scope release/`scratch.reset` or
## grow the scratch high-water mark. This pass follows lexical bindings and
## reports the first escaping use of each temporary-string local, plus direct
## temporary expressions in escaping positions and loop bodies.
##
## The loader turns warning-severity diagnostics from this pass into mandatory
## Option 1 compile errors (`temp-string-escape`); loop hints stay advisory and
## remain available through `mtc lint --select temp-string-escape`.

import std.str
import std.string as string
import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types

public struct Diag:
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint
    message: str
    severity: str
    ## Optional safe repair span/text (`mtc lint --fix`).
    repair_line: ptr_uint
    repair_column: ptr_uint
    repair_length: ptr_uint
    repair_text: str

const TEMP_NONE: int = 0
const TEMP_FSTRING: int = 1
const TEMP_CONCAT: int = 2


struct Binding:
    name: str
    line: ptr_uint
    column: ptr_uint
    kind: int
    proc_depth: ptr_uint
    warned: bool
    repair_line: ptr_uint
    repair_column: ptr_uint
    repair_length: ptr_uint
    repair_text: str


struct Checker:
    analysis: ptr[analyzer.Analysis]?
    diags: vec.Vec[Diag]
    bindings: vec.Vec[Binding]
    source: str
    current_line: ptr_uint
    current_column: ptr_uint
    pending_repair_line: ptr_uint
    pending_repair_column: ptr_uint
    pending_repair_length: ptr_uint
    pending_repair_text: str
    loop_depth: ptr_uint
    proc_depth: ptr_uint
    capture_only: bool


## Check a function or proc body. `params` seed non-temporary bindings so
## shadowing and global assignment targets resolve correctly.
public function check_function(
    params: span[ast.Param],
    body: ptr[ast.Stmt]?,
    analysis: ptr[analyzer.Analysis]?,
    source: str,
) -> vec.Vec[Diag]:
    var c = Checker(
        analysis = analysis,
        diags = vec.Vec[Diag].create(),
        bindings = vec.Vec[Binding].create(),
        source = source,
        current_line = 0,
        current_column = 0,
        pending_repair_line = 0,
        pending_repair_column = 0,
        pending_repair_length = 0,
        pending_repair_text = "",
        loop_depth = 0,
        proc_depth = 0,
        capture_only = false,
    )
    var pi: ptr_uint = 0
    while pi < params.len:
        let p = unsafe: read(params.data + pi)
        push_binding(ref_of(c), p.name, p.line, p.column, TEMP_NONE)
        pi += 1
    walk_body(ref_of(c), body)
    c.bindings.release()
    return c.diags


function append_collected_diags(
    target: ref[vec.Vec[Diag]],
    collected: vec.Vec[Diag],
) -> void:
    var i: ptr_uint = 0
    while i < collected.len():
        let dp = collected.get(i) else:
            break
        target.push(unsafe: read(dp))
        i += 1
    var owned = collected
    owned.release()


function check_decl_list(
    decls: span[ast.Decl],
    analysis: ptr[analyzer.Analysis]?,
    source: str,
    target: ref[vec.Vec[Diag]],
) -> void:
    unsafe:
        var i: ptr_uint = 0
        while i < decls.len:
            match read(decls.data + i):
                ast.Decl.decl_function as fun:
                    append_collected_diags(
                        target,
                        check_function(fun.method_params, fun.body, analysis, source),
                    )
                ast.Decl.decl_extending_block as ex:
                    var j: ptr_uint = 0
                    while j < ex.methods.len:
                        let m = read(ex.methods.data + j)
                        append_collected_diags(
                            target,
                            check_function(m.method_params, m.body, analysis, source),
                        )
                        j += 1
                ast.Decl.decl_const as c:
                    append_collected_diags(
                        target,
                        check_global_initializer(c.value, c.line, c.column, analysis, source),
                    )
                ast.Decl.decl_var as v:
                    append_collected_diags(
                        target,
                        check_global_initializer(v.value, v.line, v.column, analysis, source),
                    )
                ast.Decl.decl_when as w:
                    var bi: ptr_uint = 0
                    while bi < w.branches.len:
                        let branch = read(w.branches.data + bi)
                        check_decl_list(branch.body, analysis, source, target)
                        bi += 1
                    check_decl_list(w.else_body, analysis, source, target)
                _:
                    pass
            i += 1


## Check every function, method and module initializer in a parsed source file.
## The compiler loader uses the warning-severity diagnostics as mandatory
## Option 1 errors: escaping compiler-owned formatted text is rejected.
public function check_source_file(
    file: ast.SourceFile,
    analysis: ptr[analyzer.Analysis]?,
    source: str,
) -> vec.Vec[Diag]:
    var target = vec.Vec[Diag].create()
    check_decl_list(file.declarations, analysis, source, ref_of(target))
    return target


## Check a module-level `const`/`var` initializer. A dynamic temporary stored
## in module storage is escaped by construction.
public function check_global_initializer(
    value: ptr[ast.Expr]?,
    line: ptr_uint,
    column: ptr_uint,
    analysis: ptr[analyzer.Analysis]?,
    source: str,
) -> vec.Vec[Diag]:
    var c = Checker(
        analysis = analysis,
        diags = vec.Vec[Diag].create(),
        bindings = vec.Vec[Binding].create(),
        source = source,
        current_line = line,
        current_column = column,
        pending_repair_line = 0,
        pending_repair_column = 0,
        pending_repair_length = 0,
        pending_repair_text = "",
        loop_depth = 0,
        proc_depth = 0,
        capture_only = false,
    )
    let vp = value else:
        c.bindings.release()
        return c.diags
    set_pending_literal_concat_repair(ref_of(c), line, column, vp)
    check_expr(ref_of(c), vp, "into a global", true)
    c.bindings.release()
    return c.diags


function push_diag(
    c: ref[Checker],
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
    message: str,
    severity: str,
    repair_line: ptr_uint,
    repair_column: ptr_uint,
    repair_length: ptr_uint,
    repair_text: str,
) -> void:
    c.diags.push(Diag(
        line = line,
        column = column,
        length = length,
        message = message,
        severity = severity,
        repair_line = repair_line,
        repair_column = repair_column,
        repair_length = repair_length,
        repair_text = repair_text,
    ))


## Source line text (1-based), without trailing newline/CR.
function source_line_text(source: str, line: ptr_uint) -> Option[str]:
    if line == 0:
        return Option[str].none
    var current: ptr_uint = 1
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i < source.len:
        if source.byte_at(i) == 10:
            if current == line:
                var end = i
                if end > start and source.byte_at(end - 1) == 13:
                    end -= 1
                return Option[str].some(value = source.slice(start, end - start))
            current += 1
            start = i + 1
        i += 1
    if current == line:
        var end = source.len
        if end > start and source.byte_at(end - 1) == 13:
            end -= 1
        return Option[str].some(value = source.slice(start, end - start))
    return Option[str].none


## Collect a pure string-literal `+` tree into a folded owned buffer.
function collect_literal_concat(
    ep: ptr[ast.Expr],
    buf: ref[string.String],
    count: ref[ptr_uint],
) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_string_literal as lit:
                if lit.is_cstring:
                    return false
                buf.append(lit.value)
                read(count) += 1
                return true
            ast.Expr.expr_binary_op as b:
                if not b.operator.equal("+"):
                    return false
                if not collect_literal_concat(b.left, buf, count):
                    return false
                return collect_literal_concat(b.right, buf, count)
            _:
                return false


function literal_concat_folded(ep: ptr[ast.Expr]) -> Option[string.String]:
    unsafe:
        match read(ep):
            ast.Expr.expr_binary_op as b:
                if not b.operator.equal("+"):
                    return Option[string.String].none
                var buf = string.String.create()
                var count: ptr_uint = 0
                if not collect_literal_concat(ep, ref_of(buf), ref_of(count)) or count < 2:
                    buf.release()
                    return Option[string.String].none
                return Option[string.String].some(value = buf)
            _:
                return Option[string.String].none


## Escape folded text as a Milk Tea string literal; returns none for bytes with
## no string-literal escape (those repairs are skipped conservatively).
function escape_milk_tea_literal(value: str) -> Option[string.String]:
    var escaped_buf = string.String.create()
    escaped_buf.push_byte(34)
    var i: ptr_uint = 0
    while i < value.len:
        let b = value.byte_at(i)
        if b == 34:
            escaped_buf.append("\\\"")
        else if b == 92:
            escaped_buf.append("\\\\")
        else if b == 10:
            escaped_buf.append("\\n")
        else if b == 13:
            escaped_buf.append("\\r")
        else if b == 9:
            escaped_buf.append("\\t")
        else if b == 0:
            escaped_buf.append("\\0")
        else if b < 32 or b == 127:
            escaped_buf.release()
            return Option[string.String].none
        else:
            escaped_buf.push_byte(b)
        i += 1
    escaped_buf.push_byte(34)
    return Option[string.String].some(value = escaped_buf)


function find_byte_in_line(text: str, byte_value: int, start: ptr_uint) -> Option[ptr_uint]:
    var i = start
    while i < text.len:
        if int<-text.byte_at(i) == byte_value:
            return Option[ptr_uint].some(value = i)
        i += 1
    return Option[ptr_uint].none


## Build a repair `line.rhs` replacement for a declaration/global whose
## initializer is a pure string-literal concatenation on one line.
function literal_concat_line_repair(
    source: str,
    line: ptr_uint,
    column: ptr_uint,
    init: ptr[ast.Expr],
) -> Option[Diag]:
    var folded = literal_concat_folded(init) else:
        return Option[Diag].none
    defer: folded.release()
    var escaped = escape_milk_tea_literal(folded.as_str()) else:
        return Option[Diag].none
    let text = source_line_text(source, line) else:
        escaped.release()
        return Option[Diag].none
    var search_start: ptr_uint = 0
    if column > 0:
        search_start = column - 1
    let eq = find_byte_in_line(text, 61, search_start) else:
        escaped.release()
        return Option[Diag].none
    if eq + 1 < text.len and int<-text.byte_at(eq + 1) == 61:
        escaped.release()
        return Option[Diag].none
    var rhs = eq + 1
    while rhs < text.len and (int<-text.byte_at(rhs) == 32 or int<-text.byte_at(rhs) == 9):
        rhs += 1
    var end = text.len
    while end > rhs and (int<-text.byte_at(end - 1) == 32 or int<-text.byte_at(end - 1) == 9):
        end -= 1
    if end <= rhs:
        escaped.release()
        return Option[Diag].none
    var i = rhs
    while i < end:
        if int<-text.byte_at(i) == 35:
            escaped.release()
            return Option[Diag].none
        i += 1
    let repair_text = escaped.as_str()
    return Option[Diag].some(value = Diag(
        line = 0,
        column = 0,
        length = 0,
        message = "",
        severity = "",
        repair_line = line,
        repair_column = rhs + 1,
        repair_length = end - rhs,
        repair_text = repair_text,
    ))


function set_pending_literal_concat_repair(
    c: ref[Checker],
    line: ptr_uint,
    column: ptr_uint,
    init: ptr[ast.Expr],
) -> void:
    let repair = literal_concat_line_repair(c.source, line, column, init) else:
        return
    c.pending_repair_line = repair.repair_line
    c.pending_repair_column = repair.repair_column
    c.pending_repair_length = repair.repair_length
    c.pending_repair_text = repair.repair_text


function clear_pending_repair(c: ref[Checker]) -> void:
    c.pending_repair_line = 0
    c.pending_repair_column = 0
    c.pending_repair_length = 0
    c.pending_repair_text = ""


function kind_name(kind: int) -> str:
    if kind == TEMP_FSTRING:
        return "f-string"
    return "concatenation"


function build_binding_message(name: str, kind: int, reason: str) -> str:
    var buf = string.String.create()
    buf.append("temporary ")
    buf.append(kind_name(kind))
    buf.append(" '")
    buf.append(name)
    buf.append("' may escape ")
    buf.append(reason)
    buf.append("; use `std.fmt.format` / `std.string.String` (or `str_buffer[N]`) for stored text")
    return buf.as_str()


function build_direct_message(kind: int, reason: str) -> str:
    var buf = string.String.create()
    buf.append("temporary ")
    buf.append(kind_name(kind))
    buf.append(" escapes ")
    buf.append(reason)
    buf.append("; copy into `std.string.String` or `str_buffer[N]` for persistent text")
    return buf.as_str()


function build_loop_message(kind: int) -> str:
    var buf = string.String.create()
    buf.append("temporary ")
    buf.append(kind_name(kind))
    buf.append(" allocated in a loop; reset scratch each frame/iteration or use `str_buffer[N]` / `std.fmt`")
    return buf.as_str()


function mark_binding_warned(
    c: ref[Checker],
    idx: ptr_uint,
    reason: str,
    use_line: ptr_uint,
    use_column: ptr_uint,
    use_length: ptr_uint,
) -> void:
    let bp = c.bindings.get(idx) else:
        return
    let b = unsafe: read(bp)
    if b.kind == TEMP_NONE or b.warned:
        return
    unsafe:
        read(bp).warned = true
    let message = build_binding_message(b.name, b.kind, reason)
    let line = if use_line > 0: use_line else: b.line
    let column = if use_line > 0: use_column else: b.column
    let length = if use_line > 0: use_length else: b.name.len
    push_diag(
        c,
        line,
        column,
        length,
        message,
        "warning",
        b.repair_line,
        b.repair_column,
        b.repair_length,
        b.repair_text,
    )


function resolve_binding(c: ref[Checker], name: str) -> Option[ptr_uint]:
    var idx = c.bindings.len()
    while idx > 0:
        idx -= 1
        let bp = c.bindings.get(idx) else:
            break
        if unsafe: read(bp).name.equal(name):
            return Option[ptr_uint].some(value = idx)
    return Option[ptr_uint].none


function handle_binding_ref(
    c: ref[Checker],
    name: str,
    reason: str,
    use_line: ptr_uint,
    use_column: ptr_uint,
) -> void:
    let idx = resolve_binding(c, name) else:
        return
    let bp = c.bindings.get(idx) else:
        return
    let b = unsafe: read(bp)
    if b.kind == TEMP_NONE:
        return
    if b.proc_depth < c.proc_depth:
        mark_binding_warned(c, idx, "through a proc or parallel capture", use_line, use_column, name.len)
        return
    if not c.capture_only and reason.len > 0:
        mark_binding_warned(c, idx, reason, use_line, use_column, name.len)


function note_direct_temp(c: ref[Checker], kind: int, value_escapes: bool, reason: str) -> void:
    if c.capture_only:
        return
    var rline: ptr_uint = 0
    var rcolumn: ptr_uint = 0
    var rlength: ptr_uint = 0
    var rtext = ""
    if kind == TEMP_CONCAT and c.pending_repair_line > 0:
        rline = c.pending_repair_line
        rcolumn = c.pending_repair_column
        rlength = c.pending_repair_length
        rtext = c.pending_repair_text
        clear_pending_repair(c)
    if value_escapes:
        push_diag(
            c,
            c.current_line,
            c.current_column,
            0,
            build_direct_message(kind, reason),
            "warning",
            rline,
            rcolumn,
            rlength,
            rtext,
        )
        return
    if c.loop_depth > 0:
        push_diag(
            c,
            c.current_line,
            c.current_column,
            0,
            build_loop_message(kind),
            "hint",
            rline,
            rcolumn,
            rlength,
            rtext,
        )


function syntactic_str_expr(ep: ptr[ast.Expr]) -> bool:
    let inner = unwrap_temp_expr(ep)
    unsafe:
        match read(inner):
            ast.Expr.expr_string_literal as lit:
                return not lit.is_cstring
            ast.Expr.expr_format_string:
                return true
            ast.Expr.expr_binary_op as b:
                return (
                    b.operator.equal("+")
                    and syntactic_str_expr(b.left)
                    and syntactic_str_expr(b.right)
                )
            _:
                return false


function expr_type_is_str(c: ref[Checker], ep: ptr[ast.Expr]) -> bool:
    let ap = c.analysis else:
        return syntactic_str_expr(ep)
    let analysis = unsafe: read(ap)
    let tp = unsafe: analysis.resolved_expr_types.get(reinterpret[ptr_uint](ep)) else:
        return syntactic_str_expr(ep)
    match unsafe: read(tp):
        types.Type.ty_str:
            return true
        types.Type.ty_primitive as p:
            return p.name.equal("str")
        types.Type.ty_error:
            return syntactic_str_expr(ep)
        _:
            return false


function unwrap_temp_expr(ep: ptr[ast.Expr]) -> ptr[ast.Expr]:
    unsafe:
        match read(ep):
            ast.Expr.expr_unsafe as u:
                return unwrap_temp_expr(u.expression)
            ast.Expr.expr_named as n:
                return unwrap_temp_expr(n.value)
            ast.Expr.expr_prefix_cast as pc:
                return unwrap_temp_expr(pc.expression)
            _:
                return ep


function temp_kind_of_expr(c: ref[Checker], ep: ptr[ast.Expr]) -> int:
    let inner = unwrap_temp_expr(ep)
    unsafe:
        match read(inner):
            ast.Expr.expr_format_string as fs:
                var i: ptr_uint = 0
                while i < fs.parts.len:
                    match read(fs.parts.data + i):
                        ast.FormatStringPart.fmt_expr:
                            return TEMP_FSTRING
                        _:
                            pass
                    i += 1
                return TEMP_NONE
            ast.Expr.expr_binary_op as b:
                if (
                    b.operator.equal("+")
                    and expr_type_is_str(c, b.left)
                    and expr_type_is_str(c, b.right)
                ):
                    return TEMP_CONCAT
                return TEMP_NONE
            _:
                return TEMP_NONE
    return TEMP_NONE


function temp_kind_of_value(c: ref[Checker], ep: ptr[ast.Expr]) -> int:
    let direct = temp_kind_of_expr(c, ep)
    if direct != TEMP_NONE:
        return direct
    let inner = unwrap_temp_expr(ep)
    unsafe:
        match read(inner):
            ast.Expr.expr_identifier as id:
                let idx = resolve_binding(c, id.name) else:
                    return TEMP_NONE
                let bp = c.bindings.get(idx) else:
                    return TEMP_NONE
                return read(bp).kind
            ast.Expr.expr_index_access as ix:
                return temp_kind_of_value(c, ix.receiver)
            ast.Expr.expr_call as call:
                match read(call.callee):
                    ast.Expr.expr_member_access as ma:
                        if (
                            ma.member_name.equal("slice")
                            or ma.member_name.equal("trim")
                            or ma.member_name.equal("trim_ascii_whitespace")
                        ):
                            return temp_kind_of_value(c, ma.receiver)
                    _:
                        pass
                return TEMP_NONE
            ast.Expr.expr_if as iff:
                let tk = temp_kind_of_value(c, iff.then_expr)
                if tk != TEMP_NONE:
                    return tk
                return temp_kind_of_value(c, iff.else_expr)
            _:
                return TEMP_NONE
    return TEMP_NONE


function is_direct_format_sink_call(call: ast.Expr) -> bool:
    unsafe:
        match call:
            ast.Expr.expr_call as cl:
                match read(cl.callee):
                    ast.Expr.expr_member_access as ma:
                        if (
                            ma.member_name.equal("append_format")
                            or ma.member_name.equal("assign_format")
                            or ma.member_name.equal("format")
                        ):
                            return true
                    _:
                        pass
            _:
                pass
    return false


function body_has_scratch_reset(sp: ptr[ast.Stmt]?) -> bool:
    let bp = sp else:
        return false
    unsafe:
        match read(bp):
            ast.Stmt.stmt_block as blk:
                var i: ptr_uint = 0
                while i < blk.statements.len:
                    if body_has_scratch_reset(blk.statements.data + i):
                        return true
                    i += 1
            ast.Stmt.stmt_defer as d:
                if d.body != null and body_has_scratch_reset(ptr[ast.Stmt]<-d.body):
                    return true
                if d.expression != null:
                    match read(ptr[ast.Expr]<-d.expression):
                        ast.Expr.expr_call as cl:
                            match read(cl.callee):
                                ast.Expr.expr_member_access as ma:
                                    if ma.member_name.equal("reset") or ma.member_name.equal("release"):
                                        return true
                                _:
                                    pass
                        _:
                            pass
            ast.Stmt.stmt_expression as ex:
                match read(ex.expression):
                    ast.Expr.expr_call as cl:
                        match read(cl.callee):
                            ast.Expr.expr_member_access as ma:
                                if ma.member_name.equal("reset"):
                                    return true
                            _:
                                pass
                    _:
                        pass
            _:
                pass
    return false


function is_safe_callee(ep: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return (
                    id.name.equal("assert")
                    or id.name.equal("expect")
                    or id.name.equal("expect_eq")
                    or id.name.equal("expect_ne")
                    or id.name.equal("size")
                    or id.name.equal("fatal")
                )
            ast.Expr.expr_specialization as spec:
                match read(spec.callee):
                    ast.Expr.expr_identifier as id:
                        return id.name.equal("reinterpret") or id.name.equal("size_of") or
                            id.name.equal("align_of") or id.name.equal("offset_of")
                    _:
                        return false
            _:
                return false


## True for read-only `str` extension methods whose result is not a borrowed
## view of the receiver, so propagating an escaping result must not mark the
## receiver binding as escaping.
function is_readonly_str_method_call(call: ast.Expr) -> bool:
    unsafe:
        match call:
            ast.Expr.expr_call as cl:
                match read(cl.callee):
                    ast.Expr.expr_member_access as ma:
                        let name = ma.member_name
                        return (
                            name.equal("equal")
                            or name.equal("starts_with")
                            or name.equal("starts_with_at")
                            or name.equal("ends_with")
                            or name.equal("contains_substring")
                            or name.equal("find_substring")
                            or name.equal("find_byte")
                            or name.equal("compare")
                            or name.equal("byte_at")
                            or name.equal("is_valid_utf8")
                        )
                    _:
                        return false
            _:
                return false


## True when named arguments on this call are ordinary function/method
## parameters rather than fields of a struct/variant construction. The linter
## has only the local analysis, so local functions and methods on value
## receivers are recognized; imported calls and constructors stay on the
## conservative named-field path unless normal call resolution identified them.
function call_uses_named_parameters(
    c: ref[Checker],
    call: ast.Expr,
) -> bool:
    unsafe:
        match call:
            ast.Expr.expr_call as cl:
                match read(cl.callee):
                    ast.Expr.expr_identifier as id:
                        let ap = c.analysis
                        if ap != null:
                            let analysis = read(ap)
                            if analysis.functions.contains(id.name):
                                return true
                        return false
                    ast.Expr.expr_member_access as ma:
                        match read(ma.receiver):
                            ast.Expr.expr_identifier as rid:
                                if resolve_binding(c, rid.name).is_some():
                                    return true
                                let ap = c.analysis
                                if ap != null:
                                    let analysis = read(ap)
                                    if analysis.value_names.contains(rid.name) or
                                        analysis.value_types.contains(rid.name):
                                        return true
                                return false
                            _:
                                return true
                    _:
                        return false
            _:
                return false


## Explicit non-`str` annotations (for example an erroneous `let c: char =
## "a" + "b"`) must not turn the binding into a temporary-string binding.
function local_annotation_allows_temp_string(
    stmt_type: ptr[ast.TypeRef]?,
    init: ptr[ast.Expr]?,
) -> bool:
    let tp = stmt_type else:
        return true
    if init == null:
        return false
    unsafe:
        let tr = read(tp)
        if tr.arguments.len == 0 and tr.name.parts.len == 1:
            let name = read(tr.name.parts.data + 0)
            return name.equal("str")
        return true


function storing_method_name(callee: ptr[ast.Expr]) -> Option[str]:
    unsafe:
        match read(callee):
            ast.Expr.expr_member_access as m:
                if (
                    m.member_name.equal("push")
                    or m.member_name.equal("insert")
                    or m.member_name.equal("set")
                    or m.member_name.equal("put")
                    or m.member_name.equal("add")
                    or m.member_name.equal("enqueue")
                    or m.member_name.equal("push_back")
                    or m.member_name.equal("push_front")
                ):
                    return Option[str].some(value = m.member_name)
                return Option[str].none
            _:
                return Option[str].none


function push_binding(c: ref[Checker], name: str, line: ptr_uint, column: ptr_uint, kind: int) -> void:
    c.bindings.push(Binding(
        name = name,
        line = line,
        column = column,
        kind = kind,
        proc_depth = c.proc_depth,
        warned = false,
        repair_line = 0,
        repair_column = 0,
        repair_length = 0,
        repair_text = "",
    ))


function pop_to(c: ref[Checker], target: ptr_uint) -> void:
    while c.bindings.len() > target:
        let _ = c.bindings.pop()


function check_expr(
    c: ref[Checker],
    ep: ptr[ast.Expr],
    binding_reason: str,
    value_escapes: bool,
) -> void:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                handle_binding_ref(c, id.name, binding_reason, id.line, id.column)
            ast.Expr.expr_format_string as fs:
                var dynamic = false
                var i: ptr_uint = 0
                while i < fs.parts.len:
                    match read(fs.parts.data + i):
                        ast.FormatStringPart.fmt_expr as fe:
                            dynamic = true
                            check_expr(c, fe.expression, "", false)
                        _:
                            pass
                    i += 1
                if dynamic:
                    let kind = TEMP_FSTRING
                    let reason = if binding_reason.len > 0: binding_reason else: "it is captured by an outer expression"
                    note_direct_temp(c, kind, value_escapes, reason)
            ast.Expr.expr_binary_op as b:
                let concat = b.operator.equal("+") and expr_type_is_str(c, b.left) and expr_type_is_str(c, b.right)
                if concat:
                    let reason = if binding_reason.len > 0: binding_reason else: "it is captured by an outer expression"
                    note_direct_temp(c, TEMP_CONCAT, value_escapes, reason)
                check_expr(c, b.left, binding_reason, false)
                check_expr(c, b.right, binding_reason, false)
            ast.Expr.expr_unary_op as u:
                check_expr(c, u.operand, binding_reason, false)
            ast.Expr.expr_member_access as m:
                if m.member_name.equal("len"):
                    check_expr(c, m.receiver, "", false)
                else:
                    if value_escapes:
                        let kind = temp_kind_of_expr(c, m.receiver)
                        if kind != TEMP_NONE:
                            note_direct_temp(c, kind, true, "through a member access")
                    check_expr(c, m.receiver, binding_reason, value_escapes)
            ast.Expr.expr_call as call:
                if is_direct_format_sink_call(read(ep)):
                    # Direct format sinks write into the target String/str_buffer
                    # without allocating a scratch temporary.
                    var si: ptr_uint = 0
                    while si < call.args.len:
                        let sarg = read(call.args.data + si)
                        match read(sarg.arg_value):
                            ast.Expr.expr_format_string as fs:
                                var fi: ptr_uint = 0
                                while fi < fs.parts.len:
                                    match read(fs.parts.data + fi):
                                        ast.FormatStringPart.fmt_expr as fe:
                                            check_expr(c, fe.expression, "", false)
                                        _:
                                            pass
                                    fi += 1
                            _:
                                check_expr(c, sarg.arg_value, "", false)
                        si += 1
                    return
                let readonly_str_method = is_readonly_str_method_call(read(ep))
                let safe = is_safe_callee(call.callee) or readonly_str_method
                let stores_arg = storing_method_name(call.callee).is_some()
                let named_call = call_uses_named_parameters(c, read(ep))
                if readonly_str_method:
                    check_expr(c, call.callee, "", false)
                else:
                    check_expr(c, call.callee, if value_escapes: binding_reason else: "", value_escapes)
                var i: ptr_uint = 0
                while i < call.args.len:
                    let arg = read(call.args.data + i)
                    if arg.arg_name.is_some() and not named_call:
                        let kind = temp_kind_of_expr(c, arg.arg_value)
                        if kind != TEMP_NONE:
                            note_direct_temp(c, kind, true, "into a named field or argument")
                        check_expr(c, arg.arg_value, "through a call argument", false)
                    else if stores_arg:
                        let kind = temp_kind_of_expr(c, arg.arg_value)
                        if kind != TEMP_NONE:
                            note_direct_temp(c, kind, true, "into a container")
                        check_expr(c, arg.arg_value, "through a call argument", false)
                    else if safe:
                        check_expr(c, arg.arg_value, "", false)
                    else:
                        check_expr(c, arg.arg_value, "through a call argument", false)
                    i += 1
            ast.Expr.expr_index_access as ix:
                check_expr(c, ix.receiver, binding_reason, false)
                check_expr(c, ix.index, "", false)
            ast.Expr.expr_specialization as sp:
                check_expr(c, sp.callee, "", false)
            ast.Expr.expr_if as iff:
                check_expr(c, iff.condition, "", false)
                check_expr(c, iff.then_expr, binding_reason, value_escapes)
                check_expr(c, iff.else_expr, binding_reason, value_escapes)
            ast.Expr.expr_match as mm:
                check_expr(c, mm.scrutinee, "", false)
                var ai: ptr_uint = 0
                while ai < mm.arms.len:
                    let arm = read(mm.arms.data + ai)
                    let scope = c.bindings.len()
                    match arm.binding_name:
                        Option.some as bn:
                            push_binding(c, bn.value, arm.binding_line, arm.binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    check_expr(c, arm.value, binding_reason, value_escapes)
                    pop_to(c, scope)
                    ai += 1
            ast.Expr.expr_proc as pr:
                let scope = c.bindings.len()
                let saved_capture = c.capture_only
                c.capture_only = true
                c.proc_depth += 1
                var pi: ptr_uint = 0
                while pi < pr.method_params.len:
                    let p = read(pr.method_params.data + pi)
                    push_binding(c, p.name, p.line, p.column, TEMP_NONE)
                    pi += 1
                walk_body(c, pr.body)
                c.proc_depth -= 1
                c.capture_only = saved_capture
                pop_to(c, scope)
            ast.Expr.expr_await as aw:
                check_expr(c, aw.expression, binding_reason, value_escapes)
            ast.Expr.expr_detach as dt:
                let saved_capture = c.capture_only
                c.capture_only = true
                c.proc_depth += 1
                check_expr(c, dt.expression, "through a detached task", false)
                c.proc_depth -= 1
                c.capture_only = saved_capture
            ast.Expr.expr_expression_list as el:
                var ei: ptr_uint = 0
                while ei < el.elements.len:
                    check_expr(c, el.elements.data + ei, binding_reason, value_escapes)
                    ei += 1
            ast.Expr.expr_named as nm:
                check_expr(c, nm.value, binding_reason, value_escapes)
            ast.Expr.expr_range as rg:
                check_expr(c, rg.start_expr, "", false)
                check_expr(c, rg.end_expr, "", false)
            ast.Expr.expr_prefix_cast as pc:
                check_expr(c, pc.expression, binding_reason, value_escapes)
            ast.Expr.expr_unsafe as us:
                check_expr(c, us.expression, binding_reason, value_escapes)
            _:
                pass


function expression_anchor_column(ep: ptr[ast.Expr]) -> ptr_uint:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return id.column
            ast.Expr.expr_call as call:
                return expression_anchor_column(call.callee)
            ast.Expr.expr_member_access as ma:
                return ma.column
            ast.Expr.expr_specialization as spec:
                return expression_anchor_column(spec.callee)
            ast.Expr.expr_unary_op as un:
                return expression_anchor_column(un.operand)
            ast.Expr.expr_prefix_cast as pc:
                return expression_anchor_column(pc.expression)
            ast.Expr.expr_unsafe as us:
                return expression_anchor_column(us.expression)
            ast.Expr.expr_named as nm:
                return expression_anchor_column(nm.value)
            _:
                return 0


function walk_scoped_body(c: ref[Checker], body: ptr[ast.Stmt]?) -> void:
    let scope = c.bindings.len()
    walk_body(c, body)
    pop_to(c, scope)


function stmt_terminates(sp: ptr[ast.Stmt]) -> bool:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_ret:
                return true
            ast.Stmt.stmt_break:
                return true
            ast.Stmt.stmt_continue:
                return true
            _:
                return false


function walk_body(c: ref[Checker], body: ptr[ast.Stmt]?) -> void:
    let bp = body else:
        return
    unsafe:
        match read(bp):
            ast.Stmt.stmt_block as blk:
                walk_stmt_list(c, blk.statements)
            _:
                walk_stmt(c, bp)


function walk_stmt_list(c: ref[Checker], stmts: span[ast.Stmt]) -> void:
    var i: ptr_uint = 0
    while i < stmts.len:
        unsafe:
            walk_stmt(c, stmts.data + i)
            if stmt_terminates(stmts.data + i):
                return
        i += 1


function walk_local_stmt(c: ref[Checker], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_local as loc:
                c.current_line = loc.line
                c.current_column = loc.column
                if loc.value != null:
                    let init = ptr[ast.Expr]<-loc.value
                    check_expr(c, init, "", false)
                match loc.destructure_bindings:
                    Option.some as binds:
                        var bi: ptr_uint = 0
                        while bi < binds.value.len:
                            let name = read(binds.value.data + bi)
                            push_binding(c, name, loc.line, loc.column, TEMP_NONE)
                            bi += 1
                    Option.none:
                        var init_val: ptr[ast.Expr]?= null
                        if loc.value != null:
                            init_val = ptr[ast.Expr]<-loc.value
                        var kind = TEMP_NONE
                        if init_val != null and local_annotation_allows_temp_string(loc.stmt_type, init_val):
                            kind = temp_kind_of_value(c, init_val)
                        push_binding(c, loc.name, loc.line, loc.column, kind)
                        if kind == TEMP_CONCAT and init_val != null:
                            let repair_opt = literal_concat_line_repair(
                                c.source, loc.line, loc.column, init_val
                            )
                            match repair_opt:
                                Option.some as r:
                                    let idx_opt = resolve_binding(c, loc.name)
                                    match idx_opt:
                                        Option.some as idx:
                                            let bp = c.bindings.get(idx.value)
                                            if bp != null:
                                                read(bp).repair_line = r.value.repair_line
                                                read(bp).repair_column = r.value.repair_column
                                                read(bp).repair_length = r.value.repair_length
                                                read(bp).repair_text = r.value.repair_text
                                        Option.none:
                                            pass
                                Option.none:
                                    pass
                if loc.else_body != null or loc.else_binding.is_some():
                    let scope = c.bindings.len()
                    match loc.else_binding:
                        Option.some as bn:
                            push_binding(c, bn.value, loc.else_binding_line, loc.else_binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    walk_body(c, loc.else_body)
                    pop_to(c, scope)
            _:
                pass


function walk_assignment_stmt(c: ref[Checker], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_assignment as asg:
                c.current_line = asg.line
                c.current_column = asg.column
                let target_is_local = assignment_local_target(c, asg.target)
                let target_is_field = assignment_container_target(asg.target)
                check_expr(c, asg.target, "", false)
                if target_is_local:
                    let rhs_kind = temp_kind_of_value(c, asg.value)
                    match read(asg.target):
                        ast.Expr.expr_identifier as id:
                            match resolve_binding(c, id.name):
                                Option.some as idx:
                                    let bp = c.bindings.get(idx.value)
                                    if bp != null:
                                        read(bp).kind = rhs_kind
                                        if rhs_kind != TEMP_CONCAT:
                                            read(bp).repair_line = 0
                                            read(bp).repair_column = 0
                                            read(bp).repair_length = 0
                                            read(bp).repair_text = ""
                                Option.none:
                                    pass
                        _:
                            pass
                    check_expr(c, asg.value, "", false)
                else if target_is_field:
                    check_expr(c, asg.value, "into a field or container", true)
                else:
                    check_expr(c, asg.value, "into a global", true)
            _:
                pass


function walk_stmt(c: ref[Checker], sp: ptr[ast.Stmt]) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as blk:
                let scope = c.bindings.len()
                walk_stmt_list(c, blk.statements)
                pop_to(c, scope)
            ast.Stmt.stmt_local:
                walk_local_stmt(c, sp)
            ast.Stmt.stmt_assignment:
                walk_assignment_stmt(c, sp)
            ast.Stmt.stmt_ret as r:
                c.current_line = r.line
                c.current_column = r.column
                if r.value != null:
                    check_expr(c, ptr[ast.Expr]<-r.value, "through a return", true)
            ast.Stmt.stmt_if as iff:
                var bi: ptr_uint = 0
                while bi < iff.branches.len:
                    let br = read(iff.branches.data + bi)
                    c.current_line = br.line
                    c.current_column = br.column
                    check_expr(c, br.condition, "", false)
                    walk_scoped_body(c, br.body)
                    bi += 1
                if iff.else_body != null:
                    c.current_line = iff.else_line
                    c.current_column = iff.else_column
                    walk_scoped_body(c, ptr[ast.Stmt]<-iff.else_body)
            ast.Stmt.stmt_while as wh:
                c.current_line = wh.line
                c.current_column = wh.column
                let resets_scratch = body_has_scratch_reset(wh.body)
                let saved_loop_depth = c.loop_depth
                if resets_scratch:
                    c.loop_depth = 0
                else:
                    c.loop_depth += 1
                check_expr(c, wh.condition, "", false)
                walk_scoped_body(c, wh.body)
                c.loop_depth = saved_loop_depth
            ast.Stmt.stmt_for as fr:
                c.current_line = fr.line
                c.current_column = fr.column
                var ii: ptr_uint = 0
                while ii < fr.iterables.len:
                    check_expr(c, fr.iterables.data + ii, "", false)
                    ii += 1
                let scope = c.bindings.len()
                var bi: ptr_uint = 0
                while bi < fr.bindings.len:
                    let b = read(fr.bindings.data + bi)
                    push_binding(c, b.name, b.line, b.column, TEMP_NONE)
                    bi += 1
                let resets_scratch_for = body_has_scratch_reset(fr.body)
                let saved_loop_depth_for = c.loop_depth
                if resets_scratch_for:
                    c.loop_depth = 0
                else:
                    c.loop_depth += 1
                walk_body(c, fr.body)
                c.loop_depth = saved_loop_depth_for
                pop_to(c, scope)
            ast.Stmt.stmt_match as mt:
                c.current_line = mt.line
                c.current_column = mt.column
                check_expr(c, mt.scrutinee, "", false)
                var ai: ptr_uint = 0
                while ai < mt.arms.len:
                    let arm = read(mt.arms.data + ai)
                    let scope = c.bindings.len()
                    match arm.binding_name:
                        Option.some as bn:
                            push_binding(c, bn.value, arm.binding_line, arm.binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    walk_body(c, arm.body)
                    pop_to(c, scope)
                    ai += 1
            ast.Stmt.stmt_defer as d:
                c.current_line = d.line
                c.current_column = d.column
                if d.expression != null:
                    check_expr(c, ptr[ast.Expr]<-d.expression, "", false)
                if d.body != null:
                    walk_body(c, ptr[ast.Stmt]<-d.body)
            ast.Stmt.stmt_unsafe as u:
                c.current_line = u.line
                c.current_column = u.column
                walk_scoped_body(c, u.body)
            ast.Stmt.stmt_expression as ex:
                c.current_line = ex.line
                c.current_column = expression_anchor_column(ex.expression)
                check_expr(c, ex.expression, "", false)
            ast.Stmt.stmt_static_assert as sa:
                c.current_line = sa.line
                check_expr(c, sa.condition, "", false)
            ast.Stmt.stmt_when as wn:
                c.current_line = wn.line
                c.current_column = wn.column
                check_expr(c, wn.discriminant, "", false)
                var wi: ptr_uint = 0
                while wi < wn.branches.len:
                    let br = read(wn.branches.data + wi)
                    let scope = c.bindings.len()
                    match br.binding_name:
                        Option.some as bn:
                            push_binding(c, bn.value, br.binding_line, br.binding_column, TEMP_NONE)
                        Option.none:
                            pass
                    walk_stmt_list(c, br.body)
                    pop_to(c, scope)
                    wi += 1
                if wn.else_body != null:
                    walk_scoped_body(c, ptr[ast.Stmt]<-wn.else_body)
            ast.Stmt.stmt_parallel_block as pb:
                let saved = c.capture_only
                c.capture_only = true
                c.proc_depth += 1
                var pi: ptr_uint = 0
                while pi < pb.bodies.len:
                    walk_stmt(c, pb.bodies.data + pi)
                    pi += 1
                c.proc_depth -= 1
                c.capture_only = saved
            ast.Stmt.stmt_gather as g:
                var gi: ptr_uint = 0
                while gi < g.handles.len:
                    check_expr(c, g.handles.data + gi, "", false)
                    gi += 1
            ast.Stmt.stmt_error_block as eb:
                walk_body(c, ptr[ast.Stmt]<-eb.body)
            _:
                pass


function assignment_local_target(c: ref[Checker], target: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(target):
            ast.Expr.expr_identifier as id:
                return resolve_binding(c, id.name).is_some()
            _:
                return false


## A member or indexed assignment stores its value in a field/element (or a
## container slot); a bare non-local identifier is a module global.
function assignment_container_target(target: ptr[ast.Expr]) -> bool:
    unsafe:
        match read(target):
            ast.Expr.expr_member_access:
                return true
            ast.Expr.expr_index_access:
                return true
            _:
                return false
