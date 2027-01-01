## M7 contract explanation (`mtc.explain.v1`, topic `contracts`).

import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.lowering.allocation_effect as effect_mod
import mtc.lowering.contracts as contracts_mod
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.explain_types as explain_types


function allocation_kind_names(mask: ubyte) -> vec.Vec[str]:
    var kinds = vec.Vec[str].create()
    if (mask & effect_mod.KIND_HEAP) != 0:
        kinds.push("heap")
    if (mask & effect_mod.KIND_SCRATCH) != 0:
        kinds.push("scratch")
    if (mask & effect_mod.KIND_TEMP) != 0:
        kinds.push("compiler-temp")
    return kinds


function find_contract_verdict(
    proof_opt: Option[contracts_mod.ProgramProof],
    qualified_name: str,
) -> Option[contracts_mod.ContractVerdict]:
    match proof_opt:
        Option.some as proof:
            var index: ptr_uint = 0
            while index < proof.value.verdicts.len():
                let verdict_ptr = proof.value.verdicts.get(index) else:
                    break
                let verdict = unsafe: read(verdict_ptr)
                index += 1
                if verdict.qualified_name == qualified_name:
                    return Option[contracts_mod.ContractVerdict].some(value = verdict)
        Option.none:
            pass
    return Option[contracts_mod.ContractVerdict].none


function release_gaps(gaps: ref[vec.Vec[explain_types.Gap]]) -> void:
    var index: ptr_uint = 0
    while index < gaps.len():
        let gap_ptr = gaps.get(index) else:
            break
        unsafe: explain_types.release_gap(read(gap_ptr))
        index += 1
    gaps.release()


function render_contracts_json_human(
    query: str,
    symbol: symbols.Symbol,
    snapshot: ref[snapshot_mod.Snapshot],
    verdict_opt: Option[contracts_mod.ContractVerdict],
    gaps: vec.Vec[explain_types.Gap],
    complete: bool,
    json_mode: bool,
) -> explain_types.ExplainRender:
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
        buf.append("\n\n  Behavioral contracts\n")
        match verdict_opt:
            Option.some as found:
                let verdict = found.value
                buf.append("  ")
                buf.append(verdict.contract_name)
                buf.append(" — ")
                buf.append(verdict.status)
                buf.append("\n")
                var kinds = allocation_kind_names(verdict.allocation_mask)
                defer: kinds.release()
                if kinds.len() > 0:
                    buf.append("    Allocation kinds: ")
                    var ki: ptr_uint = 0
                    while ki < kinds.len():
                        if ki > 0:
                            buf.append(", ")
                        let kind_ptr = kinds.get(ki) else:
                            break
                        buf.append(unsafe: read(kind_ptr))
                        ki += 1
                    buf.append("\n")
                if verdict.primary_code.len > 0:
                    buf.append("    ")
                    buf.append(verdict.primary_message)
                    buf.append("\n")
                var wi: ptr_uint = 0
                while wi < verdict.witnesses.len():
                    let witness_ptr = verdict.witnesses.get(wi) else:
                        break
                    let witness = unsafe: read(witness_ptr)
                    wi += 1
                    buf.append("    Witness: ")
                    buf.append(witness.kind)
                    if witness.operation.len > 0:
                        buf.append(" ")
                        buf.append(witness.operation)
                    buf.append("\n      ")
                    buf.append(witness.path)
                    buf.append("\n")
                var ri: ptr_uint = 0
                while ri < verdict.unknown_reasons.len():
                    let reason_ptr = verdict.unknown_reasons.get(ri) else:
                        break
                    buf.append("    Unknown: ")
                    buf.append(unsafe: read(reason_ptr))
                    buf.append("\n")
                    ri += 1
                ri = 0
                while ri < verdict.coverage_reasons.len():
                    let reason_ptr = verdict.coverage_reasons.get(ri) else:
                        break
                    buf.append("    Coverage: ")
                    buf.append(unsafe: read(reason_ptr))
                    buf.append("\n")
                    ri += 1
                if verdict.evidence_truncated:
                    buf.append("    Evidence truncated at the report bound\n")
            Option.none:
                buf.append("  No behavioral contract declared on this callable\n")
        if gaps.len() > 0:
            buf.append("\n  Coverage gaps\n")
            var gi: ptr_uint = 0
            while gi < gaps.len():
                let gap_ptr = gaps.get(gi) else:
                    break
                buf.append("    ")
                buf.append(unsafe: read(gap_ptr).message.as_str())
                buf.append("\n")
                gi += 1
        return explain_types.ExplainRender(ok = true, complete = complete, text = buf)
    var output = string.String.create()
    explain_types.begin_explain_json(
        ref_of(output), "contracts", query, symbol, snapshot, complete,
    )
    var first = true
    inspect_json.key(ref_of(output), ref_of(first), "contracts")
    output.push_byte(91)
    match verdict_opt:
        Option.some as found:
            let verdict = found.value
            output.push_byte(123)
            var contract_first = true
            inspect_json.key_string(ref_of(output), ref_of(contract_first), "name", verdict.contract_name)
            inspect_json.key_string(ref_of(output), ref_of(contract_first), "status", verdict.status)
            var kinds = allocation_kind_names(verdict.allocation_mask)
            defer: kinds.release()
            inspect_json.key(ref_of(output), ref_of(contract_first), "allocation_kinds")
            output.push_byte(91)
            var ki: ptr_uint = 0
            while ki < kinds.len():
                if ki > 0:
                    output.push_byte(44)
                let kind_ptr = kinds.get(ki) else:
                    break
                inspect_json.value_string(ref_of(output), unsafe: read(kind_ptr))
                ki += 1
            output.push_byte(93)
            inspect_json.key(ref_of(output), ref_of(contract_first), "witness_paths")
            output.push_byte(91)
            var wi: ptr_uint = 0
            while wi < verdict.witnesses.len():
                let witness_ptr = verdict.witnesses.get(wi) else:
                    break
                let witness = unsafe: read(witness_ptr)
                wi += 1
                if wi > 1:
                    output.push_byte(44)
                output.push_byte(123)
                var wf = true
                inspect_json.key_string(ref_of(output), ref_of(wf), "kind", witness.kind)
                inspect_json.key_string(ref_of(output), ref_of(wf), "operation", witness.operation)
                inspect_json.key_string(ref_of(output), ref_of(wf), "detail", witness.detail)
                inspect_json.key_string(ref_of(output), ref_of(wf), "path", witness.path)
                inspect_json.key_string(ref_of(output), ref_of(wf), "module", witness.module_name)
                inspect_json.key(ref_of(output), ref_of(wf), "line")
                inspect_json.value_uint(ref_of(output), witness.line)
                output.push_byte(125)
            output.push_byte(93)
            inspect_json.key(ref_of(output), ref_of(contract_first), "unknown_reasons")
            output.push_byte(91)
            var ri: ptr_uint = 0
            while ri < verdict.unknown_reasons.len():
                if ri > 0:
                    output.push_byte(44)
                let reason_ptr = verdict.unknown_reasons.get(ri) else:
                    break
                inspect_json.value_string(ref_of(output), unsafe: read(reason_ptr))
                ri += 1
            output.push_byte(93)
            inspect_json.key(ref_of(output), ref_of(contract_first), "coverage")
            output.push_byte(91)
            ri = 0
            while ri < verdict.coverage_reasons.len():
                if ri > 0:
                    output.push_byte(44)
                let reason_ptr = verdict.coverage_reasons.get(ri) else:
                    break
                inspect_json.value_string(ref_of(output), unsafe: read(reason_ptr))
                ri += 1
            output.push_byte(93)
            inspect_json.key(ref_of(output), ref_of(contract_first), "proof")
            output.push_byte(123)
            var pf = true
            inspect_json.key_string(ref_of(output), ref_of(pf), "code", verdict.primary_code)
            inspect_json.key_string(
                ref_of(output), ref_of(pf), "message", verdict.primary_message,
            )
            inspect_json.key_bool(
                ref_of(output), ref_of(pf), "evidence_truncated",
                verdict.evidence_truncated,
            )
            inspect_json.key(ref_of(output), ref_of(pf), "total_allocations")
            inspect_json.value_uint(ref_of(output), verdict.total_allocations)
            inspect_json.key(ref_of(output), ref_of(pf), "total_unknowns")
            inspect_json.value_uint(ref_of(output), verdict.total_unknowns)
            output.push_byte(125)
            output.push_byte(125)
        Option.none:
            pass
    output.push_byte(93)
    explain_types.close_explain_json(ref_of(output), gaps)
    return explain_types.ExplainRender(ok = true, complete = complete, text = output)


public function render_contracts(
    query: str,
    symbol_index: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    proof_opt: Option[contracts_mod.ProgramProof],
    json_mode: bool,
) -> explain_types.ExplainRender:
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return explain_types.render_topic_failure(
            json_mode, snapshot, "contracts", query,
            "explain/target-not-found", "symbol not found",
        )
    let symbol = unsafe: read(sym_ptr)
    var invalid = explain_types.validate_explain_callable(
        json_mode, snapshot, "contracts", query, symbol,
    )
    if invalid.is_some():
        return invalid.unwrap()
    let verdict_opt = find_contract_verdict(proof_opt, symbol.qualified_name.as_str())
    var gaps = vec.Vec[explain_types.Gap].create()
    defer: release_gaps(ref_of(gaps))
    var gaps_truncated = false
    var complete = true
    match verdict_opt:
        Option.some as found:
            let verdict = found.value
            if verdict.evidence_truncated:
                complete = false
                explain_types.push_plain_gap(
                    ref_of(gaps), ref_of(gaps_truncated),
                    "explain/contract-limit",
                    "contract witness evidence was truncated at the report bound",
                )
            if verdict.status == "unknown":
                complete = false
                var message = string.String.create()
                defer: message.release()
                message.append(verdict.primary_message)
                explain_types.push_plain_gap(
                    ref_of(gaps), ref_of(gaps_truncated),
                    "explain/contract-unknown", message.as_str(),
                )
        Option.none:
            pass
    return render_contracts_json_human(
        query, symbol, snapshot, verdict_opt, gaps, complete, json_mode,
    )
