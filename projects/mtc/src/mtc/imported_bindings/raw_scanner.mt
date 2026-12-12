## Minimal scanner for raw external binding modules.
##
## External files have a constrained syntax — this scanner extracts the
## essential declaration metadata (names, types, mappings) without needing
## the full compiler parser.  It returns indexed vectors of type names,
## constant names, and function signatures in declaration order.

import std.str as text
import std.string as string
import std.vec as vec

# =============================================================================
#  Data types
# =============================================================================

public enum RawDeclKind: ubyte
    raw_type_alias = 0
    raw_struct = 1
    raw_union = 2
    raw_enum = 3
    raw_flags = 4
    raw_opaque = 5

public struct RawTypeInfo:
    kind: RawDeclKind
    name: string.String
    c_name: string.String
    target: string.String

public struct RawConstInfo:
    name: string.String
    const_type: string.String

public struct RawFuncParam:
    name: string.String
    param_type: string.String

public struct RawFuncInfo:
    name: string.String
    params: vec.Vec[RawFuncParam]
    return_type: string.String
    variadic: bool

public struct RawImportInfo:
    module_name: string.String
    alias: string.String

public struct RawModuleInfo:
    types: vec.Vec[RawTypeInfo]
    type_order: vec.Vec[string.String]
    consts: vec.Vec[RawConstInfo]
    const_order: vec.Vec[string.String]
    functions: vec.Vec[RawFuncInfo]
    func_order: vec.Vec[string.String]
    imports: vec.Vec[RawImportInfo]
    is_external: bool

# =============================================================================
#  Release helpers
# =============================================================================

extending RawTypeInfo:
    public editable function release() -> void:
        this.name.release()
        this.c_name.release()
        this.target.release()


extending RawConstInfo:
    public editable function release() -> void:
        this.name.release()
        this.const_type.release()


extending RawFuncParam:
    public editable function release() -> void:
        this.name.release()
        this.param_type.release()


extending RawFuncInfo:
    public editable function release() -> void:
        this.name.release()
        release_func_params(ref_of(this.params))
        this.return_type.release()


function release_func_params(v: ref[vec.Vec[RawFuncParam]]) -> void:
    var i: ptr_uint = 0
    while i < v.len():
        let p = v.get(i)
        if p != null:
            unsafe: read(p).release()
        i += 1
    v.release()


extending RawImportInfo:
    public editable function release() -> void:
        this.module_name.release()
        this.alias.release()


extending RawModuleInfo:
    public editable function release() -> void:
        release_type_infos(ref_of(this.types))
        release_string_vec(ref_of(this.type_order))
        release_const_infos(ref_of(this.consts))
        release_string_vec(ref_of(this.const_order))
        release_func_infos(ref_of(this.functions))
        release_string_vec(ref_of(this.func_order))
        release_import_infos(ref_of(this.imports))


function release_type_infos(v: ref[vec.Vec[RawTypeInfo]]) -> void:
    var i: ptr_uint = 0
    while i < v.len():
        let p = v.get(i)
        if p != null:
            unsafe: read(p).release()
        i += 1
    v.release()


function release_const_infos(v: ref[vec.Vec[RawConstInfo]]) -> void:
    var i: ptr_uint = 0
    while i < v.len():
        let p = v.get(i)
        if p != null:
            unsafe: read(p).release()
        i += 1
    v.release()


function release_func_infos(v: ref[vec.Vec[RawFuncInfo]]) -> void:
    var i: ptr_uint = 0
    while i < v.len():
        let p = v.get(i)
        if p != null:
            unsafe: read(p).release()
        i += 1
    v.release()


function release_import_infos(v: ref[vec.Vec[RawImportInfo]]) -> void:
    var i: ptr_uint = 0
    while i < v.len():
        let p = v.get(i)
        if p != null:
            unsafe: read(p).release()
        i += 1
    v.release()


function release_string_vec(v: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 0
    while i < v.len():
        let p = v.get(i)
        if p != null:
            unsafe: read(p).release()
        i += 1
    v.release()

# =============================================================================
#  Line-level scanning
# =============================================================================

function strip_indent(line: str) -> str:
    var i: ptr_uint = 0
    while i < line.len and (line.byte_at(i) == ' ' or line.byte_at(i) == '\t'):
        i += 1
    return line.slice(i, line.len - i)


function starts_with_keyword(line: str, kw: str) -> bool:
    let trimmed = strip_indent(line)
    return trimmed.starts_with(kw)


function extract_c_name(line: str) -> str:
    # Extract content between c" and " or between = c" and "
    let start = line.find_substring("c\"")
    let start_pos = start else:
        return ""
    let quote_pos = start_pos + 2
    var end = quote_pos
    while end < line.len and line.byte_at(end) != '"':
        end += 1
    if end <= quote_pos:
        return ""
    return line.slice(quote_pos, end - quote_pos)


function extract_identifier_after(line: str, keyword: str) -> string.String:
    let trimmed = strip_indent(line)
    if not trimmed.starts_with(keyword):
        return string.String.create()
    let rest = trimmed.slice(keyword.len, trimmed.len - keyword.len)
    var i: ptr_uint = 0
    while i < rest.len and rest.byte_at(i) == ' ':
        i += 1
    if i >= rest.len:
        return string.String.create()
    let name_start = i
    while i < rest.len:
        let ch = rest.byte_at(i)
        if ch == ' ' or ch == ':' or ch == '<' or ch == '(' or ch == '[' or ch == '\n':
            break
        i += 1
    return string.String.from_str(rest.slice(name_start, i - name_start))


function extract_const_type(line: str, kw: str, name: str) -> str:
    let trimmed = strip_indent(line)
    let name_end = kw.len
    var i = name_end
    while i < trimmed.len and trimmed.byte_at(i) != ':':
        i += 1
    if i >= trimmed.len:
        return ""
    i += 1
    while i < trimmed.len and trimmed.byte_at(i) == ' ':
        i += 1
    if i >= trimmed.len:
        return ""
    let type_start = i
    while i < trimmed.len:
        let ch = trimmed.byte_at(i)
        if ch == ' ' or ch == '=':
            break
        i += 1
    return trimmed.slice(type_start, i - type_start)


## The target of a bare `type Name = Target` alias, or "" when the target is
## not a simple identifier (the host only recurses through bare TypeRefs).
function extract_alias_target(line: str) -> str:
    let trimmed = strip_indent(line)
    var i: ptr_uint = 0
    while i < trimmed.len and trimmed.byte_at(i) != '=':
        i += 1
    if i >= trimmed.len:
        return ""
    i += 1
    while i < trimmed.len and trimmed.byte_at(i) == ' ':
        i += 1
    if i >= trimmed.len:
        return ""
    let start = i
    while i < trimmed.len and trimmed.byte_at(i) != ' ':
        i += 1
    let target = trimmed.slice(start, i - start)
    if target.len == 0:
        return ""

    var j: ptr_uint = 0
    while j < target.len:
        let ch = target.byte_at(j)
        let is_letter = (ch >= 65 and ch <= 90) or (ch >= 97 and ch <= 122) or ch == 95
        let is_digit = ch >= 48 and ch <= 57
        if not is_letter and not (j > 0 and is_digit):
            return ""
        j += 1
    let first = target.byte_at(0)
    if not ((first >= 65 and first <= 90) or (first >= 97 and first <= 122) or first == 95):
        return ""
    return target


function extract_func_sig(line: str, kw: str, name: str) -> (vec.Vec[RawFuncParam], str):
    let params = parse_func_params_from_line(line, kw)
    let return_type = extract_return_type(line)
    return (params, return_type)


function extract_return_type(line: str) -> str:
    let trimmed = strip_indent(line)

    # Find the outer parameter list's closing paren first; a nested `fn(...)`
    # parameter contains its own `->` that must not be mistaken for the
    # function's return arrow.
    var depth: int = 0
    var i: ptr_uint = 0
    var close_pos: ptr_uint = 0
    var found_close = false
    while i < trimmed.len:
        let ch = trimmed.byte_at(i)
        if ch == '(':
            depth += 1
        else if ch == ')':
            depth -= 1
            if depth == 0:
                close_pos = i + 1
                found_close = true
                break
        i += 1

    if not found_close:
        return "void"

    let tail = trimmed.slice(close_pos, trimmed.len - close_pos)
    let arrow = tail.find_substring("->")
    let arrow_pos = arrow else:
        return "void"

    var start = close_pos + arrow_pos + 2
    while start < trimmed.len and trimmed.byte_at(start) == ' ':
        start += 1
    if start >= trimmed.len:
        return "void"

    # The return type ends at the mapping separator ` = ` (or end of line).
    var stop = start
    while stop < trimmed.len:
        if trimmed.byte_at(stop) == ' ' and stop + 2 < trimmed.len and
                trimmed.byte_at(stop + 1) == '=' and trimmed.byte_at(stop + 2) == ' ':
            break
        stop += 1
    while stop > start and trimmed.byte_at(stop - 1) == ' ':
        stop -= 1
    return trimmed.slice(start, stop - start)


function parse_func_params_from_line(line: str, kw: str) -> vec.Vec[RawFuncParam]:
    var params = vec.Vec[RawFuncParam].create()
    let trimmed = strip_indent(line)
    # Find opening paren after keyword + name
    let after_kw = trimmed.slice(kw.len, trimmed.len - kw.len)
    var i: ptr_uint = 0
    while i < after_kw.len and after_kw.byte_at(i) != '(':
        i += 1
    if i >= after_kw.len:
        return params
    i += 1
    let params_start = i
    var depth: int = 1
    while i < after_kw.len and depth > 0:
        let ch = after_kw.byte_at(i)
        if ch == '(':
            depth += 1
        else if ch == ')':
            depth -= 1
        i += 1
    if params_start < i - 1:
        let params_text = after_kw.slice(params_start, i - 1 - params_start)
        var pos: ptr_uint = 0
        while pos < params_text.len:
            while pos < params_text.len and params_text.byte_at(pos) == ' ':
                pos += 1
            if pos >= params_text.len:
                break
            # Extract param name
            let name_start = pos
            while (
                pos < params_text.len
                and params_text.byte_at(pos) != ':'
                and params_text.byte_at(pos) != ' '
                and params_text.byte_at(pos) != ','
            ):
                pos += 1
            if pos <= name_start:
                break
            let pname = params_text.slice(name_start, pos - name_start)
            # Skip whitespace and colon
            while pos < params_text.len and (params_text.byte_at(pos) == ' ' or params_text.byte_at(pos) == ':'):
                pos += 1
            # Extract param type, splitting only on a comma at nesting depth 0
            # (`fn(...)` and `ptr[...]` types contain their own commas).
            let type_start = pos
            var depth: int = 0
            while pos < params_text.len:
                let ch = params_text.byte_at(pos)
                if ch == '[' or ch == '(' or ch == '{':
                    depth += 1
                else if ch == ']' or ch == ')' or ch == '}':
                    if depth > 0:
                        depth -= 1
                else if ch == ',' and depth == 0:
                    break
                pos += 1
            while pos > type_start and params_text.byte_at(pos - 1) == ' ':
                pos -= 1
            let ptype = params_text.slice(type_start, pos - type_start)
            if pname.len > 0 and ptype.len > 0:
                params.push(RawFuncParam(
                    name = string.String.from_str(pname),
                    param_type = string.String.from_str(ptype),
                ))
            # Skip comma
            while pos < params_text.len and params_text.byte_at(pos) == ' ':
                pos += 1
            if pos < params_text.len and params_text.byte_at(pos) == ',':
                pos += 1
    return params

# =============================================================================
#  Main scanner
# =============================================================================

## Scan a raw external .mt file and extract declaration metadata.
public function scan_raw_module(source: str) -> RawModuleInfo:
    var types = vec.Vec[RawTypeInfo].create()
    var type_order = vec.Vec[string.String].create()
    var consts = vec.Vec[RawConstInfo].create()
    var const_order = vec.Vec[string.String].create()
    var functions = vec.Vec[RawFuncInfo].create()
    var func_order = vec.Vec[string.String].create()
    var imports = vec.Vec[RawImportInfo].create()
    var is_external: bool = false

    # Split into lines and scan
    var pos: ptr_uint = 0
    var line_start: ptr_uint = 0
    while pos < source.len:
        if source.byte_at(pos) == '\n':
            let line = source.slice(line_start, pos - line_start)
            scan_line(
                line,
                ref_of(types),
                ref_of(type_order),
                ref_of(consts),
                ref_of(const_order),
                ref_of(functions),
                ref_of(func_order),
                ref_of(imports),
                ref_of(is_external),
            )
            line_start = pos + 1
        pos += 1

    # Handle last line if no trailing newline
    if line_start < source.len:
        let line = source.slice(line_start, source.len - line_start)
        scan_line(
            line,
            ref_of(types),
            ref_of(type_order),
            ref_of(consts),
            ref_of(const_order),
            ref_of(functions),
            ref_of(func_order),
            ref_of(imports),
            ref_of(is_external),
        )

    return RawModuleInfo(
        types = types,
        type_order = type_order,
        consts = consts,
        const_order = const_order,
        functions = functions,
        func_order = func_order,
        imports = imports,
        is_external = is_external,
    )


function scan_line(
    line: str,
    types: ref[vec.Vec[RawTypeInfo]],
    type_order: ref[vec.Vec[string.String]],
    consts: ref[vec.Vec[RawConstInfo]],
    const_order: ref[vec.Vec[string.String]],
    functions: ref[vec.Vec[RawFuncInfo]],
    func_order: ref[vec.Vec[string.String]],
    imports: ref[vec.Vec[RawImportInfo]],
    is_external: ref[bool],
) -> void:
    let trimmed = strip_indent(line)
    if trimmed.len == 0:
        return

    # Check for external keyword
    if trimmed.equal("external"):
        read(is_external) = true
        return

    # Import declarations
    if starts_with_keyword(line, "import "):
        # Extract module path and alias
        let rest = trimmed.slice(7, trimmed.len - 7)
        var i: ptr_uint = 0
        while i < rest.len and rest.byte_at(i) == ' ':
            i += 1
        if i >= rest.len:
            return
        let path_start = i
        while i < rest.len and rest.byte_at(i) != ' ':
            i += 1
        let path = rest.slice(path_start, i - path_start)
        var alias_name: str = ""
        while i < rest.len and rest.byte_at(i) == ' ':
            i += 1
        if i + 3 < rest.len and rest.slice(i, rest.len - i).starts_with("as "):
            let alias_rest = rest.slice(i + 3, rest.len - i - 3)
            var j: ptr_uint = 0
            while j < alias_rest.len and alias_rest.byte_at(j) != ' ':
                j += 1
            alias_name = alias_rest.slice(0, j)
        if path.len > 0:
            imports.push(RawImportInfo(
                module_name = string.String.from_str(path),
                alias = string.String.from_str(alias_name),
            ))
        return

    # Type alias: public type Name = c.X
    if starts_with_keyword(line, "public type ") or starts_with_keyword(line, "type "):
        var name = extract_identifier_after(
            line,
            if starts_with_keyword(line, "public type "): "public type " else: "type ",
        )
        if name.len() > 0:
            let name_str = name.as_str()
            types.push(RawTypeInfo(
                kind = RawDeclKind.raw_type_alias,
                name = string.String.from_str(name_str),
                c_name = string.String.create(),
                target = string.String.from_str(extract_alias_target(line)),
            ))
            type_order.push(string.String.from_str(name_str))
        name.release()
        return

    # Opaque: public opaque Name = c"RawName"
    if starts_with_keyword(line, "public opaque ") or starts_with_keyword(line, "opaque "):
        var name = extract_identifier_after(
            line,
            if starts_with_keyword(line, "public opaque "): "public opaque " else: "opaque ",
        )
        if name.len() > 0:
            let c_name = extract_c_name(line)
            types.push(RawTypeInfo(
                kind = RawDeclKind.raw_opaque,
                name = string.String.from_str(name.as_str()),
                c_name = string.String.from_str(c_name),
                target = string.String.create(),
            ))
            type_order.push(string.String.from_str(name.as_str()))
        name.release()
        return

    # Struct/union/enum/flags declarations
    if starts_with_keyword(line, "public struct ") or starts_with_keyword(line, "struct "):
        let kw = if starts_with_keyword(line, "public struct "): "public struct " else: "struct "
        var name = extract_identifier_after(line, kw)
        if name.len() > 0:
            types.push(RawTypeInfo(
                kind = RawDeclKind.raw_struct,
                name = string.String.from_str(name.as_str()),
                c_name = string.String.create(),
                target = string.String.create(),
            ))
            type_order.push(string.String.from_str(name.as_str()))
        name.release()
        return

    if starts_with_keyword(line, "public union ") or starts_with_keyword(line, "union "):
        let kw = if starts_with_keyword(line, "public union "): "public union " else: "union "
        var name = extract_identifier_after(line, kw)
        if name.len() > 0:
            types.push(RawTypeInfo(
                kind = RawDeclKind.raw_union,
                name = string.String.from_str(name.as_str()),
                c_name = string.String.create(),
                target = string.String.create(),
            ))
            type_order.push(string.String.from_str(name.as_str()))
        name.release()
        return

    if starts_with_keyword(line, "public enum ") or starts_with_keyword(line, "enum "):
        let kw = if starts_with_keyword(line, "public enum "): "public enum " else: "enum "
        var name = extract_identifier_after(line, kw)
        if name.len() > 0:
            types.push(RawTypeInfo(
                kind = RawDeclKind.raw_enum,
                name = string.String.from_str(name.as_str()),
                c_name = string.String.create(),
                target = string.String.create(),
            ))
            type_order.push(string.String.from_str(name.as_str()))
        name.release()
        return

    if starts_with_keyword(line, "public flags ") or starts_with_keyword(line, "flags "):
        let kw = if starts_with_keyword(line, "public flags "): "public flags " else: "flags "
        var name = extract_identifier_after(line, kw)
        if name.len() > 0:
            types.push(RawTypeInfo(
                kind = RawDeclKind.raw_flags,
                name = string.String.from_str(name.as_str()),
                c_name = string.String.create(),
                target = string.String.create(),
            ))
            type_order.push(string.String.from_str(name.as_str()))
        name.release()
        return

    # Constants
    if starts_with_keyword(line, "public const ") or starts_with_keyword(line, "const "):
        let kw = if starts_with_keyword(line, "public const "): "public const " else: "const "
        var name = extract_identifier_after(line, kw)
        if name.len() > 0:
            let ctype = extract_const_type(line, kw, name.as_str())
            consts.push(RawConstInfo(
                name = string.String.from_str(name.as_str()),
                const_type = string.String.from_str(ctype),
            ))
            const_order.push(string.String.from_str(name.as_str()))
        name.release()
        return

    # External functions
    if starts_with_keyword(line, "public external function ") or starts_with_keyword(line, "external function "):
        let kw = if starts_with_keyword(
            line,
            "public external function ",
        ): "public external function " else: "external function "
        var name = extract_identifier_after(line, kw)
        if name.len() > 0:
            let (params_vec, return_type) = extract_func_sig(line, kw, name.as_str())
            functions.push(RawFuncInfo(
                name = string.String.from_str(name.as_str()),
                params = params_vec,
                return_type = string.String.from_str(return_type),
                variadic = line.find_substring("...").is_some(),
            ))
            func_order.push(string.String.from_str(name.as_str()))
        name.release()
        return
