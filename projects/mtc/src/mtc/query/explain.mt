## M6 compiler explanations: public render entry dispatching to topic modules.

import std.string as string

import mtc.inspect.json as inspect_json
import mtc.ir as ir
import mtc.lowering.contracts as contracts_mod
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.explain_types as explain_types
import mtc.query.explain_alloc as explain_alloc
import mtc.query.explain_own as explain_own
import mtc.query.explain_dispatch as explain_dispatch
import mtc.query.explain_lowering as explain_lowering
import mtc.query.explain_contracts as explain_contracts


public function render_explain(
    topic: str,
    query: str,
    symbol_index: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    ir_program: Option[ir.Program],
    json_mode: bool,
) -> explain_types.ExplainRender:
    if topic == "ownership":
        return explain_own.render_ownership(
            query, symbol_index, facts, snapshot, json_mode,
        )
    if topic == "allocations":
        return explain_alloc.render_allocations(
            query, symbol_index, facts, snapshot, ir_program, json_mode,
        )
    if topic == "dispatch":
        return explain_dispatch.render_dispatch(
            query, symbol_index, facts, snapshot, json_mode,
        )
    if topic == "lowering":
        return explain_lowering.render_lowering(
            query, symbol_index, facts, snapshot, ir_program, json_mode,
        )
    var message = string.String.create()
    message.append("unknown explain topic: ")
    message.append(topic)
    if json_mode:
        var output = string.String.create()
        output_mod.begin_document(ref_of(output), explain_types.EXPLAIN_SCHEMA, false, false, snapshot)
        output.push_byte(44)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "topic", topic)
        inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
        inspect_json.key_bool(ref_of(output), ref_of(first), "resolved", false)
        inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
        output.append("[{\"code\":")
        inspect_json.value_string(ref_of(output), "explain/unknown-topic")
        output.append(",\"message\":")
        inspect_json.value_string(ref_of(output), message.as_str())
        output.append("}]")
        output_mod.close_document_empty(ref_of(output))
        message.release()
        return explain_types.ExplainRender(ok = false, complete = false, text = output)
    return explain_types.ExplainRender(ok = false, complete = false, text = message)


public function render_explain_with_proof(
    topic: str,
    query: str,
    symbol_index: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    ir_program: Option[ir.Program],
    proof_opt: Option[contracts_mod.ProgramProof],
    json_mode: bool,
) -> explain_types.ExplainRender:
    if topic == "contracts":
        return explain_contracts.render_contracts(
            query, symbol_index, facts, snapshot, proof_opt, json_mode,
        )
    return render_explain(
        topic, query, symbol_index, facts, snapshot, ir_program, json_mode,
    )
