## M6 dispatch explanation: call-edge dispatch modes and mechanisms.

import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.explain_types as explain_types

const EXPLAIN_SCHEMA: str = "mtc.explain.v1"
const MAX_DISPATCH_CALLS: ptr_uint = 256


function dispatch_reason_base(reason: str) -> str:
    if reason.starts_with("specialized-") and reason.len >= 12:
        return reason.slice(12, reason.len - 12)
    return reason


function dispatch_mechanism(base: str) -> str:
    if base == "imported-alias":
        return "imported-function"
    if base == "direct-call":
        return "direct-function"
    if base == "method-call":
        return "instance-method"
    if base == "static-method-call":
        return "static-method"
    if base == "dynamic-dispatch":
        return "interface-dispatch"
    if base == "indirect-call":
        return "indirect-callable"
    if base == "callable-field":
        return "callable-field"
    return "unresolved"


function dispatch_mode(base: str, certainty: str) -> str:
    if base == "dynamic-dispatch" or base == "indirect-call" or base == "callable-field":
        return "dynamic"
    if (
        base == "imported-alias"
        or base == "direct-call"
        or base == "method-call"
        or base == "static-method-call"
    ) and certainty == "proven":
        return "static"
    return "unknown"


public function render_dispatch(
    query: str,
    symbol_index: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    json_mode: bool,
) -> explain_types.ExplainRender:
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return explain_types.render_topic_failure(
            json_mode, snapshot, "dispatch", query,
            "explain/target-not-found", "symbol not found",
        )
    let symbol = unsafe: read(sym_ptr)
    var invalid = explain_types.validate_explain_callable(
        json_mode, snapshot, "dispatch", query, symbol,
    )
    if invalid.is_some():
        return invalid.unwrap()
    var calls: ptr_uint = 0
    var static_count: ptr_uint = 0
    var dynamic_count: ptr_uint = 0
    var unknown_count: ptr_uint = 0
    var gaps = vec.Vec[explain_types.Gap].create()
    defer:
        var dgi: ptr_uint = 0
        while dgi < gaps.len():
            let dgp = gaps.get(dgi) else:
                break
            unsafe:
                explain_types.release_gap(read(dgp))
            dgi += 1
        gaps.release()
    var gaps_truncated = false
    var dispatch_truncated = false
    var ei: ptr_uint = 0
    while ei < facts.edges.len():
        let eptr = facts.edges.get(ei) else:
            break
        let edge = unsafe: read(eptr)
        ei += 1
        if not (edge.kind == "call" or edge.kind == "method_call"):
            continue
        if edge.source.as_str() != symbol.qualified_name.as_str():
            continue
        if calls >= MAX_DISPATCH_CALLS:
            dispatch_truncated = true
            explain_types.push_plain_gap(
                ref_of(gaps), ref_of(gaps_truncated),
                "explain/dispatch-limit",
                "additional dispatch calls were truncated at the report limit",
            )
            break
        calls += 1
        let base = dispatch_reason_base(edge.reason)
        let mode = dispatch_mode(base, edge.certainty)
        if mode == "static":
            static_count += 1
        else if mode == "dynamic":
            dynamic_count += 1
        else:
            unknown_count += 1
            var message = string.String.create()
            defer: message.release()
            message.append("call in ")
            message.append(symbol.qualified_name.as_str())
            message.append(" at ")
            message.append(edge.path_rel.as_str())
            message.push_byte(58)
            message.append_format(f"#{edge.line}:#{edge.column}")
            message.append(" is not statically resolved (")
            message.append(edge.reason)
            message.append(")")
            explain_types.push_plain_gap(
                ref_of(gaps), ref_of(gaps_truncated),
                "explain/dispatch-unknown", message.as_str(),
            )
    let complete = unknown_count == 0 and not gaps_truncated and not dispatch_truncated
    if not json_mode:
        var buf = string.String.create()
        buf.append(symbol.qualified_name.as_str())
        buf.append(" — ")
        buf.append(symbol.kind)
        buf.append(" (")
        buf.append(symbol.path_rel.as_str())
        buf.push_byte(58)
        buf.append_format(f"#{symbol.line}:#{symbol.column}")
        buf.append(")\n  ")
        buf.append(symbol.signature.as_str())
        buf.append("\n\n  Dispatch analysis\n")
        var human_emitted: ptr_uint = 0
        ei = 0
        while ei < facts.edges.len():
            let eptr = facts.edges.get(ei) else:
                break
            let edge = unsafe: read(eptr)
            ei += 1
            if not (edge.kind == "call" or edge.kind == "method_call"):
                continue
            if edge.source.as_str() != symbol.qualified_name.as_str():
                continue
            if human_emitted >= calls:
                break
            human_emitted += 1
            let base = dispatch_reason_base(edge.reason)
            let mode = dispatch_mode(base, edge.certainty)
            buf.append("    ")
            buf.append(edge.path_rel.as_str())
            buf.push_byte(58)
            buf.append_format(f"#{edge.line}:#{edge.column}  ")
            buf.append(mode)
            buf.append("  ")
            buf.append(dispatch_mechanism(base))
            if edge.reason.starts_with("specialized-"):
                buf.append(" (specialized)")
            buf.append("  -> ")
            if edge.target.as_str().len > 0:
                buf.append(edge.target.as_str())
            else:
                buf.append("<unresolved>")
            buf.append("\n")
        buf.append("  summary: calls=")
        buf.append_format(f"#{calls}")
        buf.append(" (static=")
        buf.append_format(f"#{static_count}")
        buf.append(", dynamic=")
        buf.append_format(f"#{dynamic_count}")
        buf.append(", unknown=")
        buf.append_format(f"#{unknown_count}")
        buf.append(")\n")
        if gaps.len() > 0:
            buf.append("\n  Coverage gaps\n")
            var gi: ptr_uint = 0
            while gi < gaps.len():
                let gap_slot = gaps.get(gi) else:
                    break
                let gap = unsafe: read(gap_slot)
                gi += 1
                buf.append("    ")
                buf.append(gap.message.as_str())
                buf.append("\n")
        return explain_types.ExplainRender(ok = true, complete = complete, text = buf)
    return render_dispatch_json(
        query, symbol, ref_of(facts), ref_of(snapshot), calls,
        static_count, dynamic_count, unknown_count, gaps, complete,
    )


function render_dispatch_json(
    query: str,
    symbol: symbols.Symbol,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    calls: ptr_uint,
    static_count: ptr_uint,
    dynamic_count: ptr_uint,
    unknown_count: ptr_uint,
    gaps: vec.Vec[explain_types.Gap],
    complete: bool,
) -> explain_types.ExplainRender:
    var output = string.String.create()
    explain_types.begin_explain_json(
        ref_of(output), "dispatch", query, symbol, snapshot, complete,
    )
    var first = true
    inspect_json.key(ref_of(output), ref_of(first), "calls")
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var ei: ptr_uint = 0
    while ei < facts.edges.len():
        let edge_slot = facts.edges.get(ei)
        if edge_slot == null:
            break
        let edge = unsafe: read(edge_slot)
        ei += 1
        if not (edge.kind == "call" or edge.kind == "method_call"):
            continue
        if edge.source.as_str() != symbol.qualified_name.as_str():
            continue
        if emitted >= calls:
            break
        if emitted > 0:
            output.push_byte(44)
        emitted += 1
        let base = dispatch_reason_base(edge.reason)
        let mode = dispatch_mode(base, edge.certainty)
        output.push_byte(123)
        var call_first = true
        inspect_json.key_string(ref_of(output), ref_of(call_first), "mode", mode)
        inspect_json.key_string(
            ref_of(output), ref_of(call_first), "mechanism",
            dispatch_mechanism(base),
        )
        inspect_json.key_bool(
            ref_of(output), ref_of(call_first), "specialized",
            edge.reason.starts_with("specialized-"),
        )
        inspect_json.key_string(
            ref_of(output), ref_of(call_first), "certainty", edge.certainty,
        )
        inspect_json.key_string(
            ref_of(output), ref_of(call_first), "reason", edge.reason,
        )
        inspect_json.key(ref_of(output), ref_of(call_first), "callee")
        if edge.target.as_str().len > 0:
            inspect_json.value_string(ref_of(output), edge.target.as_str())
        else:
            inspect_json.value_null(ref_of(output))
        inspect_json.key_string(
            ref_of(output), ref_of(call_first), "edge_kind", edge.kind,
        )
        inspect_json.key_string(
            ref_of(output), ref_of(call_first), "path", edge.path_rel.as_str(),
        )
        inspect_json.key(ref_of(output), ref_of(call_first), "range")
        output_mod.write_edge_range(ref_of(output), edge)
        output.push_byte(125)
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "summary")
    output.push_byte(123)
    var sum_first = true
    inspect_json.key(ref_of(output), ref_of(sum_first), "calls")
    inspect_json.value_uint(ref_of(output), calls)
    inspect_json.key(ref_of(output), ref_of(sum_first), "static")
    inspect_json.value_uint(ref_of(output), static_count)
    inspect_json.key(ref_of(output), ref_of(sum_first), "dynamic")
    inspect_json.value_uint(ref_of(output), dynamic_count)
    inspect_json.key(ref_of(output), ref_of(sum_first), "unknown")
    inspect_json.value_uint(ref_of(output), unknown_count)
    output.push_byte(125)
    explain_types.close_explain_json(ref_of(output), gaps)
    return explain_types.ExplainRender(ok = true, complete = complete, text = output)
