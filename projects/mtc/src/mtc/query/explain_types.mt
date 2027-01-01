## Shared M6 explanation result type, limits, failure envelopes and callable helpers.

import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.ir as ir
import mtc.c_naming as naming
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public struct ExplainRender:
    ok: bool
    complete: bool
    text: string.String


extending ExplainRender:
    public editable function release() -> void:
        this.text.release()

public struct Gap:
    code: str
    message: string.String

public const EXPLAIN_SCHEMA: str = "mtc.explain.v1"

const MAX_GAPS: ptr_uint = 24


public function release_gap(g: ref[Gap]) -> void:
    g.message.release()


function is_primitive_owner_name(name: str) -> bool:
    return (
        name == "bool" or name == "byte" or name == "ubyte" or name == "char"
        or name == "short" or name == "ushort" or name == "int" or name == "uint"
        or name == "long" or name == "ulong" or name == "ptr_int" or name == "ptr_uint"
        or name == "float" or name == "double" or name == "void" or name == "cstr"
        or name == "str" or name == "vec2" or name == "vec3" or name == "vec4"
        or name == "ivec2" or name == "ivec3" or name == "ivec4"
        or name == "mat3" or name == "mat4" or name == "quat"
    )


public function owner_short_name(owner_type: str) -> str:
    var i = owner_type.len
    while i > 0:
        if owner_type.byte_at(i - 1) == 46:
            return owner_type.slice(i, owner_type.len - i)
        i -= 1
    return owner_type


function valid_linkage_suffix(rest: str) -> bool:
    if rest.len == 0:
        return true
    if rest == "_static":
        return true
    if rest.len >= 8 and rest.starts_with("_static__"):
        return true
    return rest.starts_with("__")


function ir_name_matches(fn_name: str, sym_name: str) -> bool:
    if fn_name == sym_name:
        return true
    let suffix_len: ptr_uint = 8
    if fn_name.len == sym_name.len + suffix_len and fn_name.starts_with(sym_name):
        return fn_name.slice(sym_name.len, suffix_len) == "__resume"
    return false


public function symbol_ir_indices(
    prog: ir.Program,
    sym: symbols.Symbol,
) -> vec.Vec[ptr_uint]:
    var matched = vec.Vec[ptr_uint].create()
    if sym.kind != "function" and sym.kind != "method":
        return matched
    var prefix = string.String.create()
    if sym.kind == "method":
        let short_owner = owner_short_name(sym.owner_type.as_str())
        if is_primitive_owner_name(short_owner):
            prefix.append(short_owner)
            prefix.push_byte(95)
            prefix.append(sym.name.as_str())
        else:
            prefix.append(naming.qualified_member_c_name(sym.module_name.as_str(), short_owner, sym.name.as_str()))
    else:
        prefix.append(naming.qualified_c_name(sym.module_name.as_str(), sym.name.as_str()))
    var i: ptr_uint = 0
    while i < prog.functions.len:
        let fptr = unsafe: prog.functions.data + i
        let func = unsafe: read(fptr)
        i += 1
        match func.source_module:
            Option.none:
                if func.name.len != sym.name.len + 8:
                    continue
                if not func.name.starts_with(sym.name.as_str()):
                    continue
                if func.name.slice(sym.name.len, 8) != "__resume":
                    continue
            Option.some as source_mod:
                if source_mod.value != sym.module_name.as_str():
                    continue
        if not ir_name_matches(func.name, sym.name.as_str()):
            continue
        if not func.linkage_name.starts_with(prefix.as_str()):
            continue
        let rest = func.linkage_name.slice(prefix.len, func.linkage_name.len - prefix.len)
        if not valid_linkage_suffix(rest):
            continue
        matched.push(i - 1)
    prefix.release()
    return matched


public function module_relative_path_for_snapshot(
    snapshot: ref[snapshot_mod.Snapshot], module_name: str, fallback: str,
) -> str:
    if (
        fallback.len > 0
        and not fallback.starts_with("..")
        and not fallback.starts_with("/")
    ):
        return fallback
    return module_name


public function push_plain_gap(
    gaps: ref[vec.Vec[Gap]],
    truncated: ref[bool],
    code: str,
    message: str,
) -> void:
    var i: ptr_uint = 0
    while i < gaps.len():
        let existing = gaps.get(i) else:
            break
        let item = unsafe: read(existing)
        if item.code == code and item.message.as_str() == message:
            return
        i += 1
    if gaps.len() >= MAX_GAPS:
        read(truncated) = true
        return
    gaps.push(Gap(code = code, message = string.String.from_str(message)))


public function render_topic_failure(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    topic: str,
    query: str,
    code: str,
    message: str,
) -> ExplainRender:
    if json_mode:
        var output = string.String.create()
        output_mod.begin_document(ref_of(output), EXPLAIN_SCHEMA, false, false, snapshot)
        output.push_byte(44)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "topic", topic)
        inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
        inspect_json.key_bool(ref_of(output), ref_of(first), "resolved", false)
        inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
        output.append("[{\"code\":")
        inspect_json.value_string(ref_of(output), code)
        output.append(",\"message\":")
        inspect_json.value_string(ref_of(output), message)
        output.append("}]")
        output_mod.close_document_empty(ref_of(output))
        return ExplainRender(ok = false, complete = false, text = output)
    var line = string.String.create()
    line.append("error[")
    line.append(code)
    line.append("]: ")
    line.append(message)
    return ExplainRender(ok = false, complete = false, text = line)


public function validate_explain_callable(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    topic: str,
    query: str,
    symbol: symbols.Symbol,
) -> Option[ExplainRender]:
    if symbol.kind == "function" or symbol.kind == "method":
        if symbol.is_external:
            return Option[ExplainRender].some(value = render_topic_failure(
                json_mode, snapshot, topic, query, "explain/unsupported-target",
                "explain analyzes symbols in the target package, not external modules",
            ))
        if not symbol.has_body:
            return Option[ExplainRender].some(value = render_topic_failure(
                json_mode, snapshot, topic, query, "explain/unsupported-target",
                "explain requires a symbol with a body",
            ))
        return Option[ExplainRender].none
    var message = string.String.create()
    message.append("explain supports function and method symbols, not ")
    message.append(symbol.kind)
    let rendered = render_topic_failure(
        json_mode, snapshot, topic, query, "explain/unsupported-target",
        message.as_str(),
    )
    message.release()
    return Option[ExplainRender].some(value = rendered)


public function begin_explain_json(
    output: ref[string.String],
    topic: str,
    query: str,
    symbol: symbols.Symbol,
    snapshot: ref[snapshot_mod.Snapshot],
    complete: bool,
) -> void:
    output_mod.begin_document(
        output, EXPLAIN_SCHEMA, true, complete, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(output, ref_of(first), "topic", topic)
    inspect_json.key_string(output, ref_of(first), "query", query)
    inspect_json.key_bool(output, ref_of(first), "resolved", true)
    inspect_json.key(output, ref_of(first), "symbol")
    output_mod.write_symbol_object(output, symbol)
    inspect_json.key(output, ref_of(first), "explanation")
    output.push_byte(123)


public function close_explain_json(
    output: ref[string.String],
    gaps: vec.Vec[Gap],
) -> void:
    output.push_byte(125)
    output.append(",\"coverage_gaps\":[")
    var i: ptr_uint = 0
    while i < gaps.len():
        let gap_slot = gaps.get(i) else:
            break
        let gap = unsafe: read(gap_slot)
        i += 1
        if i > 1:
            output.push_byte(44)
        output.push_byte(123)
        var first = true
        inspect_json.key_string(output, ref_of(first), "code", gap.code)
        inspect_json.key_string(
            output, ref_of(first), "message", gap.message.as_str(),
        )
        output.push_byte(125)
    output.push_byte(93)
    output_mod.close_document_empty(output)
