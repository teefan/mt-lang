## M6 lowering explanation: matched lowered IR instances.

import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.ir as ir
import mtc.pretty_printer.ir_formatter as ir_formatter
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.explain_types as explain_types

const EXPLAIN_SCHEMA: str = "mtc.explain.v1"
const MAX_LOWER_BYTES: ptr_uint = 24576

const MAX_LOWER_INSTANCES: ptr_uint = 8


struct LoweredInstance:
    linkage_name: str
    name: str
    module_name: str
    text: string.String
    truncated: bool


public function render_lowering(
    query: str,
    symbol_index: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    ir_program_opt: Option[ir.Program],
    json_mode: bool,
) -> explain_types.ExplainRender:
    if ir_program_opt.is_none():
        return explain_types.render_topic_failure(
            json_mode, snapshot, "lowering", query,
            "explain/lowering-required", "lowering explanation requires lowered IR",
        )
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return explain_types.render_topic_failure(
            json_mode, snapshot, "lowering", query,
            "explain/target-not-found", "symbol not found",
        )
    let symbol = unsafe: read(sym_ptr)
    var invalid = explain_types.validate_explain_callable(
        json_mode, snapshot, "lowering", query, symbol,
    )
    if invalid.is_some():
        return invalid.unwrap()
    let ir_program = ir_program_opt.unwrap()
    var matched = explain_types.symbol_ir_indices(ir_program, symbol)
    defer: matched.release()
    if matched.len() == 0:
        return explain_types.render_topic_failure(
            json_mode, snapshot, "lowering", query,
            "explain/no-lowered-instance",
            "no lowered IR instance matches this symbol",
        )
    var instances = vec.Vec[LoweredInstance].create()
    var omitted: ptr_uint = 0
    if matched.len() > MAX_LOWER_INSTANCES:
        omitted = matched.len() - MAX_LOWER_INSTANCES
    var limit = matched.len()
    if limit > MAX_LOWER_INSTANCES:
        limit = MAX_LOWER_INSTANCES
    var any_truncated = false
    var i: ptr_uint = 0
    while i < limit:
        let idx_slot = matched.get(i) else:
            break
        let fn_index = unsafe: read(idx_slot)
        i += 1
        let fn_ptr = unsafe: ir_program.functions.data + fn_index
        let func = unsafe: read(fn_ptr)
        var text = ir_formatter.format_function(func)
        var truncated = false
        if text.len > MAX_LOWER_BYTES:
            let cut = output_mod.truncate_utf8_with_ellipsis(
                text.as_str(), MAX_LOWER_BYTES,
            )
            text.release()
            text = cut
            truncated = true
            any_truncated = true
        var module_name = ""
        match func.source_module:
            Option.some as source_mod:
                module_name = source_mod.value
            Option.none:
                pass
        instances.push(LoweredInstance(
            linkage_name = func.linkage_name,
            name = func.name,
            module_name = module_name,
            text = text,
            truncated = truncated,
        ))
    var complete = not any_truncated and omitted == 0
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
    if any_truncated:
        gaps.push(explain_types.Gap(
            code = "explain/lowering-truncated",
            message = string.String.from_str(
                "lowered IR was truncated at the per-instance byte limit",
            ),
        ))
    if omitted > 0:
        gaps.push(explain_types.Gap(
            code = "explain/lowering-instance-limit",
            message = string.String.from_str(
                "additional lowered instances were omitted at the instance limit",
            ),
        ))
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
        buf.append("\n\n  Lowered IR (")
        buf.append_format(f"#{instances.len()}")
        if instances.len() == 1:
            buf.append(" instance)\n")
        else:
            buf.append(" instances)\n")
        var ii: ptr_uint = 0
        while ii < instances.len():
            let inst_slot = instances.get(ii) else:
                break
            let inst = unsafe: read(inst_slot)
            ii += 1
            if instances.len() > 1:
                buf.append("\n  [")
                buf.append(inst.linkage_name)
                buf.append("]\n")
            else:
                buf.append("\n")
            buf.append(inst.text.as_str())
            let inst_text = inst.text.as_str()
            if inst_text.len == 0 or inst_text.byte_at(inst_text.len - 1) != 10:
                buf.append("\n")
            if inst.truncated:
                buf.append("  (truncated at ")
                buf.append_format(f"#{MAX_LOWER_BYTES}")
                buf.append(" bytes)\n")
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
        ii = 0
        while ii < instances.len():
            let inst_slot = instances.get(ii) else:
                break
            unsafe:
                read(inst_slot).text.release()
            ii += 1
        instances.release()
        return explain_types.ExplainRender(ok = true, complete = complete, text = buf)
    return render_lowering_json(
        query, symbol, ref_of(snapshot), instances, omitted, complete, gaps,
    )


function render_lowering_json(
    query: str,
    symbol: symbols.Symbol,
    snapshot: ref[snapshot_mod.Snapshot],
    instances: vec.Vec[LoweredInstance],
    omitted: ptr_uint,
    complete: bool,
    gaps: vec.Vec[explain_types.Gap],
) -> explain_types.ExplainRender:
    var output = string.String.create()
    explain_types.begin_explain_json(
        ref_of(output), "lowering", query, symbol, snapshot, complete,
    )
    var first = true
    inspect_json.key(ref_of(output), ref_of(first), "instances")
    output.push_byte(91)
    var ii: ptr_uint = 0
    while ii < instances.len():
        let slot = instances.get(ii)
        if slot == null:
            break
        let inst = unsafe: read(slot)
        ii += 1
        if ii > 1:
            output.push_byte(44)
        output.push_byte(123)
        var inst_first = true
        inspect_json.key_string(
            ref_of(output), ref_of(inst_first), "linkage_name", inst.linkage_name,
        )
        inspect_json.key_string(
            ref_of(output), ref_of(inst_first), "name", inst.name,
        )
        inspect_json.key_string(
            ref_of(output), ref_of(inst_first), "module", inst.module_name,
        )
        inspect_json.key_bool(
            ref_of(output), ref_of(inst_first), "truncated", inst.truncated,
        )
        inspect_json.key_string(
            ref_of(output), ref_of(inst_first), "lowered_ir", inst.text.as_str(),
        )
        output.push_byte(125)
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "omitted_instances")
    inspect_json.value_uint(ref_of(output), omitted)
    explain_types.close_explain_json(ref_of(output), gaps)
    var owned_instances = instances
    ii = 0
    while ii < owned_instances.len():
        let slot = owned_instances.get(ii)
        if slot == null:
            break
        unsafe:
            read(slot).text.release()
        ii += 1
    owned_instances.release()
    return explain_types.ExplainRender(ok = true, complete = complete, text = output)
