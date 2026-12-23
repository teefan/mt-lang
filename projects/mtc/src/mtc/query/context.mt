## Bounded source-linked context for one unique symbol: declaration, signature,
## docs, direct callers/callees, type dependencies, evidence edges, relevant
## tests, nearby control flow, excerpts, coverage gaps and an exact byte budget.

import std.fmt as fmt
import std.fs as fs
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.inspect.source as inspect_source
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.facts as facts_mod
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.resolve as resolve_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public const CONTEXT_SCHEMA: str = "mtc.context.v1"
public const MIN_CONTEXT_BYTES: ptr_uint = 1536
public const MAX_CONTEXT_DEPTH: ptr_uint = 16
public const MAX_CONTEXT_NODES: ptr_uint = 512

const NO_PARENT: ptr_uint = 0


function context_symbol_ptr(facts: ref[symbols.FactSet], index: ptr_uint) -> ptr[symbols.Symbol]:
    let found = facts.symbols.get(index) else:
        fatal(c"query.context missing symbol")
    return found


function node_at(model: ref[ContextModel], index: ptr_uint) -> ptr[VisitNode]:
    let found = model.nodes.get(index) else:
        fatal(c"query.context missing node")
    return found


function flow_at(model: ref[ContextModel], index: ptr_uint) -> ptr[ControlFlowEntry]:
    let found = model.control_flow.get(index) else:
        fatal(c"query.context missing control flow")
    return found


function gap_at(model: ref[ContextModel], index: ptr_uint) -> ptr[string.String]:
    let found = model.gaps.get(index) else:
        fatal(c"query.context missing gap")
    return found


function fact_edge_at(facts: ref[symbols.FactSet], index: ptr_uint) -> ptr[symbols.Edge]:
    let found = facts.edges.get(index) else:
        fatal(c"query.context missing edge")
    return found


function u32_at(items: ref[vec.Vec[ptr_uint]], index: ptr_uint) -> ptr_uint:
    let found = items.get(index) else:
        fatal(c"query.context missing index")
    return unsafe: read(found)


struct VisitNode:
    symbol_index: ptr_uint
    depth: ptr_uint
    ## 1-based index of the parent VisitNode, or 0 for the target.
    parent_visit: ptr_uint
    ## Edge index connecting parent to this node (valid when parent_visit != 0).
    parent_edge: ptr_uint


struct ControlFlowEntry:
    kind: str
    line: ptr_uint
    text: string.String


extending ControlFlowEntry:
    public editable function release() -> void:
        this.text.release()


struct ContextModel:
    target: ptr_uint
    depth_limit: ptr_uint
    nodes: vec.Vec[VisitNode]
    edges: vec.Vec[ptr_uint]
    callers: vec.Vec[ptr_uint]
    callees: vec.Vec[ptr_uint]
    references: vec.Vec[ptr_uint]
    tests: vec.Vec[ptr_uint]
    types: vec.Vec[ptr_uint]
    related: vec.Vec[ptr_uint]
    control_flow: vec.Vec[ControlFlowEntry]
    gaps: vec.Vec[string.String]
    traversal_limited: bool


extending ContextModel:
    public editable function release() -> void:
        this.nodes.release()
        this.edges.release()
        this.callers.release()
        this.callees.release()
        this.references.release()
        this.tests.release()
        this.types.release()
        this.related.release()
        var index: ptr_uint = 0
        while index < this.control_flow.len():
            let item = this.control_flow.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.control_flow.release()
        index = 0
        while index < this.gaps.len():
            let item = this.gaps.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.gaps.release()


struct Selection:
    nodes: ptr_uint
    edges: ptr_uint
    callers: ptr_uint
    callees: ptr_uint
    references: ptr_uint
    tests: ptr_uint
    types: ptr_uint
    control_flow: ptr_uint
    excerpt_mode: int


struct Omissions:
    nodes: ptr_uint
    edges: ptr_uint
    callers: ptr_uint
    callees: ptr_uint
    references: ptr_uint
    tests: ptr_uint
    types: ptr_uint
    control_flow: ptr_uint
    excerpt_lines: ptr_uint
    truncated: bool


function min_cap(total: ptr_uint, limit: ptr_uint) -> ptr_uint:
    return if limit < total: limit else: total


function count_omitted(total: ptr_uint, limit: ptr_uint) -> ptr_uint:
    let used = min_cap(total, limit)
    return total - used


function selection_from_model(model: ref[ContextModel], excerpt_lines: ptr_uint) -> Selection:
    return Selection(
        nodes = model.related.len(),
        edges = model.edges.len(),
        callers = model.callers.len(),
        callees = model.callees.len(),
        references = model.references.len(),
        tests = model.tests.len(),
        types = model.types.len(),
        control_flow = model.control_flow.len(),
        excerpt_mode = if excerpt_lines > 0: 2 else: 0,
    )


function line_bounds(source: str, line_number: ptr_uint) -> (ptr_uint, ptr_uint):
    if line_number == 0:
        return (ptr_uint<-0, ptr_uint<-0)
    var line: ptr_uint = 1
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < source.len and line < line_number:
        if source.byte_at(index) == 10:
            line += 1
            start = index + 1
        index += 1
    var end = start
    while end < source.len and source.byte_at(end) != 10:
        end += 1
    if end > start and source.byte_at(end - 1) == 13:
        end -= 1
    return (start, end)


function symbol_source(snapshot: ref[snapshot_mod.Snapshot], sym: symbols.Symbol) -> Option[str]:
    let module_ptr = snapshot.find_module(sym.module_name.as_str()) else:
        return Option[str].none
    return Option[str].some(value = unsafe: read(module_ptr).source)


function excerpt_total_lines(snapshot: ref[snapshot_mod.Snapshot], sym: symbols.Symbol) -> ptr_uint:
    if sym.end_line < sym.line:
        return 0
    return sym.end_line - sym.line + 1


function control_flow_kind(line: str) -> str:
    let trimmed = line.trim_ascii_whitespace()
    if trimmed.starts_with("else if ") or trimmed.starts_with("if "):
        return "branch"
    if trimmed.starts_with("while ") or trimmed.starts_with("for ") or trimmed.starts_with("inline for "):
        return "loop"
    if trimmed.starts_with("match "):
        return "match"
    if trimmed.starts_with("return"):
        return "return"
    if (
        trimmed.starts_with("expect(")
        or trimmed.starts_with("expect_eq(")
        or trimmed.starts_with("expect_ne(")
        or trimmed.starts_with("assert(")
    ):
        return "assertion"
    if trimmed.starts_with("try ") or trimmed.starts_with("let "):
        if trimmed.contains_substring(" else:"):
            return "guard"
    if trimmed.starts_with("defer"):
        return "cleanup"
    if trimmed.starts_with("unsafe"):
        return "unsafe"
    return ""


function collect_control_flow(
    snapshot: ref[snapshot_mod.Snapshot],
    sym: symbols.Symbol,
    output: ref[vec.Vec[ControlFlowEntry]],
) -> void:
    if sym.kind != "function" and sym.kind != "method":
        return
    if not sym.has_body:
        return
    match symbol_source(ref_of(snapshot), sym):
        Option.some as source_opt:
            let source = source_opt.value
            var line = sym.line
            while line <= sym.end_line:
                let (start, end) = line_bounds(source, line)
                if end > start:
                    let text = source.slice(start, end - start)
                    let kind = control_flow_kind(text)
                    if kind.len > 0:
                        output.push(ControlFlowEntry(
                            kind = kind, line = line, text = string.String.from_str(text.trim_ascii_whitespace()),
                        ))
                line += 1
        Option.none:
            pass


function symbol_qname(facts: ref[symbols.FactSet], idx: ptr_uint) -> str:
    let sym_ptr = facts.symbols.get(idx) else:
        return ""
    return unsafe: read(sym_ptr).qualified_name.as_str()


function find_visit(nodes: ref[vec.Vec[VisitNode]], symbol_idx: ptr_uint) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < nodes.len():
        let node_ptr = nodes.get(index) else:
            break
        if unsafe: read(node_ptr).symbol_index == symbol_idx:
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


function edge_seen(seen: ref[vec.Vec[bool]], edge_index: ptr_uint) -> bool:
    let slot = seen.get(edge_index) else:
        return false
    return unsafe: read(slot)


function mark_edge_seen(seen: ref[vec.Vec[bool]], edge_index: ptr_uint) -> void:
    let slot = seen.get(edge_index) else:
        return
    unsafe:
        read(slot) = true


function is_call_kind(kind: str) -> bool:
    return kind == "call" or kind == "method_call"


function is_type_symbol_kind(kind: str) -> bool:
    return (
        kind == "struct" or kind == "union" or kind == "enum" or kind == "flags"
        or kind == "variant" or kind == "opaque" or kind == "type_alias" or kind == "interface"
    )


function is_reference_kind(kind: str) -> bool:
    return (
        kind == "call" or kind == "method_call" or kind == "value_reference"
        or kind == "type_reference" or kind == "member_access" or kind == "construction"
    )


function has_unresolved_call_from(facts: ref[symbols.FactSet], qualified: str) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.source.as_str().equal(qualified) and edge.certainty == "unresolved" and is_call_kind(edge.kind):
            return true
        index += 1
    return false


function has_any_unresolved_call(facts: ref[symbols.FactSet]) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.certainty == "unresolved" and is_call_kind(edge.kind):
            return true
        index += 1
    return false


function has_value_reference_use(facts: ref[symbols.FactSet], qualified: str) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.target.as_str().equal(qualified) and edge.kind == "value_reference":
            if (
                edge.reason == "callable-value"
                or edge.reason == "imported-callable-value"
                or edge.reason == "global-callable"
            ):
                return true
        index += 1
    return false


function add_gap(model: ref[ContextModel], code: str, message: str) -> void:
    # Avoid duplicate identical gap messages.
    var existing = false
    var index: ptr_uint = 0
    while index < model.gaps.len():
        let item = model.gaps.get(index) else:
            break
        if unsafe: read(item).as_str().equal(message):
            existing = true
            break
        index += 1
    if existing:
        return
    var text = string.String.create()
    text.append(code)
    text.push_byte(58)
    text.append(message)
    model.gaps.push(text)


function build_context_model(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    target_index: ptr_uint,
    depth_limit: ptr_uint,
) -> ContextModel:
    var model = ContextModel(
        target = target_index,
        depth_limit = depth_limit,
        nodes = vec.Vec[VisitNode].create(),
        edges = vec.Vec[ptr_uint].create(),
        callers = vec.Vec[ptr_uint].create(),
        callees = vec.Vec[ptr_uint].create(),
        references = vec.Vec[ptr_uint].create(),
        tests = vec.Vec[ptr_uint].create(),
        types = vec.Vec[ptr_uint].create(),
        related = vec.Vec[ptr_uint].create(),
        control_flow = vec.Vec[ControlFlowEntry].create(),
        gaps = vec.Vec[string.String].create(),
        traversal_limited = false,
    )
    # Root target.
    model.nodes.push(VisitNode(
        symbol_index = target_index, depth = 0, parent_visit = NO_PARENT, parent_edge = 0,
    ))
    let target_sym = unsafe: read(context_symbol_ptr(ref_of(facts), target_index))
    let target_q = target_sym.qualified_name.as_str()
    var seen = vec.Vec[bool].with_capacity_exact(facts.edges.len())
    var si: ptr_uint = 0
    while si < facts.edges.len():
        seen.push(false)
        si += 1
    defer: seen.release()

    var level: ptr_uint = 0
    while level < depth_limit:
        if model.nodes.len() >= MAX_CONTEXT_NODES:
            model.traversal_limited = true
            break
        # Frontier visits at this depth.
        var frontier = vec.Vec[ptr_uint].create()
        defer: frontier.release()
        var ni: ptr_uint = 0
        while ni < model.nodes.len():
            let node_ptr = model.nodes.get(ni) else:
                break
            if unsafe: read(node_ptr).depth == level:
                frontier.push(ni)
            ni += 1
        if frontier.len() == 0:
            break
        var edge_index: ptr_uint = 0
        while edge_index < facts.edges.len():
            if edge_seen(ref_of(seen), edge_index):
                edge_index += 1
                continue
            let edge_ptr = facts.edges.get(edge_index) else:
                break
            let edge = unsafe: read(edge_ptr)
            var matched_visit: Option[ptr_uint] = Option[ptr_uint].none
            var neighbor_q = ""
            var neighbor_side = ""
            var fi: ptr_uint = 0
            while fi < frontier.len():
                let visit_idx = u32_at(ref_of(frontier), fi)
                let visit = unsafe: read(node_at(ref_of(model), visit_idx))
                let q = symbol_qname(ref_of(facts), visit.symbol_index)
                if edge.source.as_str().equal(q) and edge.target.as_str().len > 0:
                    matched_visit = Option[ptr_uint].some(value = visit_idx)
                    neighbor_q = edge.target.as_str()
                    neighbor_side = "outgoing"
                    break
                if edge.target.as_str().equal(q) and edge.source.as_str().len > 0:
                    matched_visit = Option[ptr_uint].some(value = visit_idx)
                    neighbor_q = edge.source.as_str()
                    neighbor_side = "incoming"
                    break
                fi += 1
            match matched_visit:
                Option.some as parent_opt:
                    mark_edge_seen(ref_of(seen), edge_index)
                    model.edges.push(edge_index)
                    if neighbor_q.len > 0:
                        match facts.find_qname(neighbor_q):
                            Option.some as neighbor_idx_opt:
                                let neighbor_idx = neighbor_idx_opt.value
                                match find_visit(ref_of(model.nodes), neighbor_idx):
                                    Option.some:
                                        pass
                                    Option.none:
                                        if model.nodes.len() < MAX_CONTEXT_NODES:
                                            let visit_index = model.nodes.len()
                                            model.nodes.push(VisitNode(
                                                symbol_index = neighbor_idx,
                                                depth = level + 1,
                                                parent_visit = parent_opt.value + 1,
                                                parent_edge = edge_index,
                                            ))
                                            let neighbor_sym = unsafe: read(context_symbol_ptr(
                                                ref_of(facts), neighbor_idx
                                            ))
                                            if neighbor_sym.is_test:
                                                model.tests.push(visit_index)
                                            if is_type_symbol_kind(neighbor_sym.kind):
                                                model.types.push(visit_index)
                                        else:
                                            model.traversal_limited = true
                            Option.none:
                                pass
                    edge_index += 1
                    continue
                Option.none:
                    edge_index += 1
        level += 1

    # Related symbols exclude test/type nodes already presented in their own
    # dedicated sections so the default budget carries non-duplicated evidence.
    var node_cursor: ptr_uint = 1
    while node_cursor < model.nodes.len():
        let visit_ptr = model.nodes.get(node_cursor) else:
            break
        let visit = unsafe: read(visit_ptr)
        let sym_ptr = facts.symbols.get(visit.symbol_index) else:
            node_cursor += 1
            continue
        let sym = unsafe: read(sym_ptr)
        if not sym.is_test and not is_type_symbol_kind(sym.kind):
            model.related.push(node_cursor)
        node_cursor += 1

    # Direct evidence around the target.
    let edge_limit = facts.edges.len()
    var ei: ptr_uint = 0
    while ei < edge_limit:
        let edge_ptr = facts.edges.get(ei) else:
            break
        let edge = unsafe: read(edge_ptr)
        let source_eq = edge.source.as_str().equal(target_q)
        let target_eq = edge.target.as_str().equal(target_q)
        if source_eq and is_call_kind(edge.kind) and edge.kind != "member":
            model.callees.push(ei)
        if target_eq and is_call_kind(edge.kind) and edge.kind != "member":
            model.callers.push(ei)
        if target_eq and is_reference_kind(edge.kind):
            model.references.push(ei)
        ei += 1
    collect_control_flow(ref_of(snapshot), target_sym, ref_of(model.control_flow))

    if (target_sym.kind == "function" or target_sym.kind == "method") and has_unresolved_call_from(
        ref_of(facts), target_q
    ):
        add_gap(
            ref_of(model), "context/unresolved-call",
            "an unresolved indirect or dynamic call appears in this body",
        )
    if has_value_reference_use(ref_of(facts), target_q):
        add_gap(
            ref_of(model), "context/indirect-callers-possible",
            "this symbol is used as a callable value; callers through it are not statically resolved",
        )
    if (target_sym.kind == "method" or target_sym.kind == "interface_method") and has_any_unresolved_call(ref_of(facts)):
        add_gap(
            ref_of(model), "context/possible-dynamic-dispatch",
            "unresolved dynamic or callable dispatch in this project may reach this method",
        )
    if (target_sym.kind == "function" or target_sym.kind == "method" or target_sym.kind == "interface_method") and not target_sym.has_body:
        add_gap(
            ref_of(model), "context/missing-body",
            "this declaration has no project body; its implementation is external or abstract",
        )
    if model.traversal_limited:
        add_gap(
            ref_of(model), "context/traversal-limit",
            "context traversal stopped at the fixed node bound",
        )
    return model


function excerpt_selection(
    snapshot: ref[snapshot_mod.Snapshot],
    sym: symbols.Symbol,
    mode: int,
) -> (string.String, ptr_uint, ptr_uint, ptr_uint, ptr_uint, ptr_uint, ptr_uint, bool):
    # Returns (text, start_line, start_col, start_off, end_line, end_col, end_off, truncated)
    if mode <= 0:
        return (
            string.String.create(), ptr_uint<-0, ptr_uint<-0, ptr_uint<-0,
            ptr_uint<-0, ptr_uint<-0, ptr_uint<-0, false,
        )
    match symbol_source(ref_of(snapshot), sym):
        Option.some as source_opt:
            let source = source_opt.value
            var first_line = sym.line
            var last_line = sym.end_line
            if last_line < first_line:
                last_line = first_line
            let total = last_line - first_line + 1
            var shown = total
            var truncated = false
            if mode == 1 and total > 12:
                shown = 8
                truncated = true
                last_line = first_line + shown - 1
            let (start_off, line_end) = line_bounds(source, first_line)
            let (_, end_off) = line_bounds(source, last_line)
            var text = string.String.create()
            if end_off > start_off:
                text.append(source.slice(start_off, end_off - start_off))
            return (
                text, first_line, ptr_uint<-1, start_off, last_line,
                end_off - line_start_of_text(source, last_line) + 1,
                end_off, truncated,
            )
        Option.none:
            return (
                string.String.create(), ptr_uint<-0, ptr_uint<-0, ptr_uint<-0,
                ptr_uint<-0, ptr_uint<-0, ptr_uint<-0, false,
            )


function line_start_of_text(source: str, line_number: ptr_uint) -> ptr_uint:
    let (start, _) = line_bounds(source, line_number)
    return start


function compute_omissions(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    model: ref[ContextModel],
    selection: ref[Selection],
) -> Omissions:
    let target_sym = unsafe: read(context_symbol_ptr(ref_of(facts), model.target))
    let total_lines = excerpt_total_lines(ref_of(snapshot), target_sym)
    var shown_lines: ptr_uint = 0
    var excerpt_omitted: ptr_uint = 0
    if selection.excerpt_mode == 2:
        excerpt_omitted = 0
    else if selection.excerpt_mode == 1:
        shown_lines = if total_lines > 12: 8 else: total_lines
        excerpt_omitted = total_lines - shown_lines
    else:
        excerpt_omitted = total_lines
    let omitted = Omissions(
        nodes = count_omitted(model.related.len(), selection.nodes),
        edges = count_omitted(model.edges.len(), selection.edges),
        callers = count_omitted(model.callers.len(), selection.callers),
        callees = count_omitted(model.callees.len(), selection.callees),
        references = count_omitted(model.references.len(), selection.references),
        tests = count_omitted(model.tests.len(), selection.tests),
        types = count_omitted(model.types.len(), selection.types),
        control_flow = count_omitted(model.control_flow.len(), selection.control_flow),
        excerpt_lines = excerpt_omitted,
        truncated = false,
    )
    var truncated = (
        omitted.nodes > 0 or omitted.edges > 0 or omitted.callers > 0
        or omitted.callees > 0 or omitted.references > 0 or omitted.tests > 0
        or omitted.types > 0 or omitted.control_flow > 0 or omitted.excerpt_lines > 0
    )
    return Omissions(
        nodes = omitted.nodes, edges = omitted.edges, callers = omitted.callers,
        callees = omitted.callees, references = omitted.references,
        tests = omitted.tests, types = omitted.types, control_flow = omitted.control_flow,
        excerpt_lines = omitted.excerpt_lines, truncated = truncated,
    )


function write_omitted_object(output: ref[string.String], omitted: Omissions) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_int(output, ref_of(first), "related", int<-omitted.nodes)
    inspect_json.key_int(output, ref_of(first), "edges", int<-omitted.edges)
    inspect_json.key_int(output, ref_of(first), "callers", int<-omitted.callers)
    inspect_json.key_int(output, ref_of(first), "callees", int<-omitted.callees)
    inspect_json.key_int(output, ref_of(first), "references", int<-omitted.references)
    inspect_json.key_int(output, ref_of(first), "tests", int<-omitted.tests)
    inspect_json.key_int(output, ref_of(first), "types", int<-omitted.types)
    inspect_json.key_int(output, ref_of(first), "control_flow", int<-omitted.control_flow)
    inspect_json.key_int(output, ref_of(first), "excerpt_lines", int<-omitted.excerpt_lines)
    output.push_byte(125)


function write_edge_list(
    output: ref[string.String],
    facts: ref[symbols.FactSet],
    edges: vec.Vec[ptr_uint],
    limit: ptr_uint,
) -> void:
    output.push_byte(91)
    let count = min_cap(edges.len(), limit)
    var index: ptr_uint = 0
    while index < count:
        if index > 0:
            output.push_byte(44)
        let idx_ptr = edges.get(index) else:
            break
        let edge_idx = unsafe: read(idx_ptr)
        let edge_ptr = facts.edges.get(edge_idx) else:
            index += 1
            continue
        output_mod.write_edge_object(output, unsafe: read(edge_ptr))
        index += 1
    output.push_byte(93)


function test_chain(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    model: ref[ContextModel],
    visit_index: ptr_uint,
    chain_edges: ref[vec.Vec[ptr_uint]],
    path_text: ref[string.String],
) -> void:
    var current = visit_index
    let test_sym_idx = unsafe: read(node_at(ref_of(model), current)).symbol_index
    let test_sym = unsafe: read(context_symbol_ptr(ref_of(facts), test_sym_idx))
    path_text.append(test_sym.name.as_str())
    while true:
        let node_ptr = model.nodes.get(current) else:
            break
        let node = unsafe: read(node_ptr)
        if node.parent_visit == 0:
            break
        chain_edges.push(node.parent_edge)
        current = node.parent_visit - 1
        let parent_sym_idx = unsafe: read(node_at(ref_of(model), current)).symbol_index
        let parent_sym = unsafe: read(context_symbol_ptr(ref_of(facts), parent_sym_idx))
        path_text.append(" -> ")
        path_text.append(parent_sym.name.as_str())


function write_tests_array(
    output: ref[string.String],
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    model: ref[ContextModel],
    limit: ptr_uint,
) -> void:
    output.push_byte(91)
    let count = min_cap(model.tests.len(), limit)
    var index: ptr_uint = 0
    while index < count:
        if index > 0:
            output.push_byte(44)
        let visit_index = u32_at(ref_of(model.tests), index)
        let visit = unsafe: read(node_at(ref_of(model), visit_index))
        let sym_ptr = facts.symbols.get(visit.symbol_index) else:
            index += 1
            continue
        let sym = unsafe: read(sym_ptr)
        var chain = vec.Vec[ptr_uint].create()
        defer: chain.release()
        var path_text = string.String.create()
        defer: path_text.release()
        test_chain(ref_of(snapshot), ref_of(facts), ref_of(model), visit_index, ref_of(chain), ref_of(path_text))
        output.push_byte(123)
        var first = true
        inspect_json.key_string(output, ref_of(first), "qualified_name", sym.qualified_name.as_str())
        inspect_json.key_string(output, ref_of(first), "name", sym.name.as_str())
        inspect_json.key_string(output, ref_of(first), "path", sym.path_rel.as_str())
        inspect_json.key(output, ref_of(first), "range")
        output_mod.write_symbol_range_fields(output, sym)
        var runner_text = string.String.create()
        defer: runner_text.release()
        runner_text.append("mtc test ")
        runner_text.append(sym.path_rel.as_str())
        inspect_json.key_string(output, ref_of(first), "runner", runner_text.as_str())
        inspect_json.key_string(output, ref_of(first), "reason", path_text.as_str())
        inspect_json.key(output, ref_of(first), "chain")
        output.push_byte(91)
        var ci: ptr_uint = 0
        while ci < chain.len():
            if ci > 0:
                output.push_byte(44)
            let edge_idx = u32_at(ref_of(chain), ci)
            let edge_ptr = facts.edges.get(edge_idx) else:
                ci += 1
                continue
            output_mod.write_edge_brief(output, unsafe: read(edge_ptr))
            ci += 1
        output.push_byte(93)
        output.push_byte(125)
        index += 1
    output.push_byte(93)


function commit_text_from_env() -> void:
    pass


function render_context_json(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    model: ref[ContextModel],
    selection: ref[Selection],
    max_bytes: ptr_uint,
) -> string.String:
    let omitted = compute_omissions(ref_of(snapshot), ref_of(facts), ref_of(model), ref_of(selection))
    let target_sym = unsafe: read(context_symbol_ptr(ref_of(facts), model.target))
    let complete = not omitted.truncated and model.gaps.len() == 0
    var output = string.String.create()
    output_mod.begin_document(ref_of(output), CONTEXT_SCHEMA, true, complete, ref_of(snapshot))
    output.push_byte(44)
    var first = true
    inspect_json.key_int(ref_of(output), ref_of(first), "depth", int<-model.depth_limit)
    inspect_json.key(ref_of(output), ref_of(first), "budget")
    output.append("{\"max_bytes\":")
    inspect_json.value_uint(ref_of(output), max_bytes)
    output.append(",\"minimum_bytes\":")
    inspect_json.value_uint(ref_of(output), MIN_CONTEXT_BYTES)
    output.append(",\"truncated\":")
    inspect_json.value_bool(ref_of(output), omitted.truncated)
    output.append(",\"omitted\":")
    write_omitted_object(ref_of(output), omitted)
    output.append(",\"next\":")
    if omitted.truncated:
        var hint = string.String.create()
        defer: hint.release()
        hint.append("mtc context ")
        hint.append(target_sym.qualified_name.as_str())
        hint.append(" --depth ")
        fmt.append_ptr_uint(ref_of(hint), model.depth_limit + 1)
        hint.append(" --max-bytes ")
        fmt.append_ptr_uint(ref_of(hint), max_bytes * 2)
        inspect_json.value_string(ref_of(output), hint.as_str())
    else:
        inspect_json.value_null(ref_of(output))
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "symbol")
    output_mod.write_symbol_object(ref_of(output), target_sym)

    inspect_json.key(ref_of(output), ref_of(first), "control_flow")
    output.push_byte(91)
    let cf_count = min_cap(model.control_flow.len(), selection.control_flow)
    var cf_index: ptr_uint = 0
    while cf_index < cf_count:
        if cf_index > 0:
            output.push_byte(44)
        let cf = unsafe: read(flow_at(ref_of(model), cf_index))
        let (start_off, end_off) = line_bounds_for_symbol(snapshot, target_sym, cf.line)
        output.push_byte(123)
        var cf_first = true
        inspect_json.key_string(output, ref_of(cf_first), "kind", cf.kind)
        inspect_json.key_int(output, ref_of(cf_first), "line", int<-cf.line)
        inspect_json.key(ref_of(output), ref_of(cf_first), "path")
        inspect_json.value_string(ref_of(output), target_sym.path_rel.as_str())
        inspect_json.key(ref_of(output), ref_of(cf_first), "range")
        output.append("{\"start\":{\"line\":")
        inspect_json.value_uint(ref_of(output), cf.line)
        output.append(",\"column\":1,\"offset\":")
        inspect_json.value_uint(ref_of(output), start_off)
        output.append("},\"end\":{\"line\":")
        inspect_json.value_uint(ref_of(output), cf.line)
        output.append(",\"column\":")
        inspect_json.value_uint(ref_of(output), end_off - start_off + 1)
        output.append(",\"offset\":")
        inspect_json.value_uint(ref_of(output), end_off)
        output.append("}}")
        inspect_json.key_string(output, ref_of(cf_first), "text", cf.text.as_str())
        output.push_byte(125)
        cf_index += 1
    output.push_byte(93)

    inspect_json.key(ref_of(output), ref_of(first), "excerpt")
    let (
        excerpt_text, start_line, start_col, start_off, end_line, end_col, end_off, excerpt_truncated
    ) = excerpt_selection(
        ref_of(snapshot), target_sym, selection.excerpt_mode,
    )
    var owned_excerpt = excerpt_text
    defer: owned_excerpt.release()
    if selection.excerpt_mode > 0 and owned_excerpt.as_str().len > 0:
        output.push_byte(123)
        var ex_first = true
        inspect_json.key_string(output, ref_of(ex_first), "path", target_sym.path_rel.as_str())
        inspect_json.key(ref_of(output), ref_of(ex_first), "range")
        write_range_for_values(
            ref_of(output), start_line, start_col, start_off,
            end_line, if end_col > 0: end_col else: 1, end_off,
        )
        inspect_json.key_string(output, ref_of(ex_first), "text", owned_excerpt.as_str())
        inspect_json.key_bool(output, ref_of(ex_first), "truncated", excerpt_truncated)
        let total_lines = excerpt_total_lines(ref_of(snapshot), target_sym)
        let shown_lines = end_line - start_line + 1
        inspect_json.key_int(
            ref_of(output), ref_of(ex_first), "omitted_lines",
            int<-(if total_lines > shown_lines: total_lines - shown_lines else: 0),
        )
        output.push_byte(125)
    else:
        inspect_json.value_null(ref_of(output))

    inspect_json.key(ref_of(output), ref_of(first), "callers")
    write_edge_list(ref_of(output), ref_of(facts), model.callers, selection.callers)
    inspect_json.key(ref_of(output), ref_of(first), "callees")
    write_edge_list(ref_of(output), ref_of(facts), model.callees, selection.callees)
    inspect_json.key(ref_of(output), ref_of(first), "references")
    write_edge_list(ref_of(output), ref_of(facts), model.references, selection.references)
    inspect_json.key(ref_of(output), ref_of(first), "tests")
    write_tests_array(ref_of(output), ref_of(snapshot), ref_of(facts), ref_of(model), selection.tests)

    inspect_json.key(ref_of(output), ref_of(first), "types")
    output.push_byte(91)
    let type_count = min_cap(model.types.len(), selection.types)
    var ti: ptr_uint = 0
    while ti < type_count:
        if ti > 0:
            output.push_byte(44)
        let visit_index = u32_at(ref_of(model.types), ti)
        let visit = unsafe: read(node_at(ref_of(model), visit_index))
        let sym_ptr = facts.symbols.get(visit.symbol_index) else:
            ti += 1
            continue
        output_mod.write_symbol_object(ref_of(output), unsafe: read(sym_ptr))
        ti += 1
    output.push_byte(93)

    inspect_json.key(ref_of(output), ref_of(first), "related")
    output.push_byte(91)
    let related_count = min_cap(model.related.len(), selection.nodes)
    var ni: ptr_uint = 0
    while ni < related_count:
        if ni > 0:
            output.push_byte(44)
        let related_visit_index = u32_at(ref_of(model.related), ni)
        let visit = unsafe: read(node_at(ref_of(model), related_visit_index))
        let sym_ptr = facts.symbols.get(visit.symbol_index) else:
            ni += 1
            continue
        output.push_byte(123)
        var r_first = true
        inspect_json.key_int(ref_of(output), ref_of(r_first), "depth", int<-visit.depth)
        inspect_json.key(ref_of(output), ref_of(r_first), "symbol")
        output_mod.write_symbol_object(ref_of(output), unsafe: read(sym_ptr))
        inspect_json.key(ref_of(output), ref_of(r_first), "via")
        if visit.parent_visit != 0 and visit.parent_edge < facts.edges.len():
            output_mod.write_edge_brief(
                ref_of(output), unsafe: read(fact_edge_at(ref_of(facts), visit.parent_edge)),
            )
        else:
            inspect_json.value_null(ref_of(output))
        output.push_byte(125)
        ni += 1
    output.push_byte(93)

    inspect_json.key(ref_of(output), ref_of(first), "edges")
    write_edge_list(ref_of(output), ref_of(facts), model.edges, selection.edges)

    inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
    output.push_byte(91)
    var gi: ptr_uint = 0
    while gi < model.gaps.len():
        if gi > 0:
            output.push_byte(44)
        let gap = unsafe: read(gap_at(ref_of(model), gi))
        output.push_byte(123)
        var g_first = true
        let gap_text = gap.as_str()
        var colon = gap_text.len
        var scan: ptr_uint = 0
        while scan < gap_text.len:
            if gap_text.byte_at(scan) == 58:
                colon = scan
                break
            scan += 1
        inspect_json.key_string(output, ref_of(g_first), "code", gap_text.slice(0, colon))
        if colon + 1 < gap_text.len:
            inspect_json.key_string(
                output, ref_of(g_first), "message", gap_text.slice(colon + 1, gap_text.len - colon - 1)
            )
        else:
            inspect_json.key_string(output, ref_of(g_first), "message", "")
        output.push_byte(125)
        gi += 1
    output.push_byte(93)
    output_mod.close_document_empty(ref_of(output))
    return output


function write_range_for_values(
    output: ref[string.String],
    start_line: ptr_uint,
    start_column: ptr_uint,
    start_offset: ptr_uint,
    end_line: ptr_uint,
    end_column: ptr_uint,
    end_offset: ptr_uint,
) -> void:
    output.append("{\"start\":{\"line\":")
    inspect_json.value_uint(output, start_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, start_column)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, start_offset)
    output.append("},\"end\":{\"line\":")
    inspect_json.value_uint(output, end_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, end_column)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, end_offset)
    output.append("}}")


function line_bounds_for_symbol(
    snapshot: ref[snapshot_mod.Snapshot],
    sym: symbols.Symbol,
    line: ptr_uint,
) -> (ptr_uint, ptr_uint):
    match symbol_source(ref_of(snapshot), sym):
        Option.some as source_opt:
            return line_bounds(source_opt.value, line)
        Option.none:
            return (ptr_uint<-0, ptr_uint<-0)


function render_context_markdown(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    model: ref[ContextModel],
    selection: ref[Selection],
    max_bytes: ptr_uint,
) -> string.String:
    let omitted = compute_omissions(ref_of(snapshot), ref_of(facts), ref_of(model), ref_of(selection))
    let target_sym = unsafe: read(context_symbol_ptr(ref_of(facts), model.target))
    var doc_out = string.String.create()
    doc_out.append("# Context: ")
    doc_out.append(target_sym.qualified_name.as_str())
    doc_out.append("\n\n")
    append_fenced_code(ref_of(doc_out), target_sym.signature.as_str(), "milk-tea")
    doc_out.append("\n- `")
    doc_out.append(target_sym.qualified_name.as_str())
    doc_out.append("` — ")
    doc_out.append(target_sym.kind)
    doc_out.append(" in `")
    doc_out.append(target_sym.path_rel.as_str())
    doc_out.append("`:")
    append_uint_text(ref_of(doc_out), target_sym.line)
    doc_out.push_byte(58)
    append_uint_text(ref_of(doc_out), target_sym.column)
    doc_out.append("\n")
    if target_sym.doc.as_str().len > 0:
        doc_out.append("\n")
        let doc_text = target_sym.doc.as_str()
        var doc_start: ptr_uint = 0
        var doc_i: ptr_uint = 0
        while doc_i <= doc_text.len:
            if doc_i == doc_text.len or doc_text.byte_at(doc_i) == 10:
                doc_out.append("> ")
                doc_out.append(doc_text.slice(doc_start, doc_i - doc_start))
                doc_out.push_byte(10)
                doc_start = doc_i + 1
            doc_i += 1
    let (excerpt_text, start_line, _, _, end_line, _, _, excerpt_truncated) = excerpt_selection(
        ref_of(snapshot), target_sym, selection.excerpt_mode,
    )
    var owned_excerpt = excerpt_text
    defer: owned_excerpt.release()
    if selection.excerpt_mode > 0 and owned_excerpt.as_str().len > 0:
        doc_out.append("\n## Source\n\n")
        append_fenced_code(ref_of(doc_out), owned_excerpt.as_str(), "milk-tea")
        doc_out.push_byte(10)
        if excerpt_truncated:
            doc_out.append("\n_Excerpt lines ")
            append_uint_text(ref_of(doc_out), start_line)
            doc_out.append("-")
            append_uint_text(ref_of(doc_out), end_line)
            doc_out.append(" of ")
            append_uint_text(ref_of(doc_out), excerpt_total_lines(ref_of(snapshot), target_sym))
            doc_out.append("._\n")
    if selection.control_flow > 0 and model.control_flow.len() > 0:
        doc_out.append("\n## Control flow\n\n")
        let cf_count = min_cap(model.control_flow.len(), selection.control_flow)
        var ci: ptr_uint = 0
        while ci < cf_count:
            let cf = unsafe: read(flow_at(ref_of(model), ci))
            doc_out.append("- line ")
            append_uint_text(ref_of(doc_out), cf.line)
            doc_out.append(" (")
            doc_out.append(cf.kind)
            doc_out.append("): ")
            append_inline_code(ref_of(doc_out), cf.text.as_str())
            doc_out.push_byte(10)
            ci += 1
    if selection.callees > 0 and model.callees.len() > 0:
        doc_out.append("\n## Callees\n\n")
        append_edges_markdown(ref_of(doc_out), ref_of(facts), model.callees, selection.callees)
    if selection.callers > 0 and model.callers.len() > 0:
        doc_out.append("\n## Callers\n\n")
        append_edges_markdown(ref_of(doc_out), ref_of(facts), model.callers, selection.callers)
    if selection.tests > 0 and model.tests.len() > 0:
        doc_out.append("\n## Tests\n\n")
        let test_count = min_cap(model.tests.len(), selection.tests)
        var ti: ptr_uint = 0
        while ti < test_count:
            let visit_index = u32_at(ref_of(model.tests), ti)
            let visit = unsafe: read(node_at(ref_of(model), visit_index))
            let sym_ptr = facts.symbols.get(visit.symbol_index) else:
                ti += 1
                continue
            let sym = unsafe: read(sym_ptr)
            doc_out.append("- `")
            doc_out.append(sym.qualified_name.as_str())
            doc_out.append("` (`")
            doc_out.append(sym.path_rel.as_str())
            doc_out.append("`) — `mtc test ")
            doc_out.append(sym.path_rel.as_str())
            doc_out.append("`\n")
            ti += 1
    if selection.types > 0 and model.types.len() > 0:
        doc_out.append("\n## Types\n\n")
        let ty_count = min_cap(model.types.len(), selection.types)
        var tyi: ptr_uint = 0
        while tyi < ty_count:
            let visit_index = u32_at(ref_of(model.types), tyi)
            let visit = unsafe: read(node_at(ref_of(model), visit_index))
            let sym_ptr = facts.symbols.get(visit.symbol_index) else:
                tyi += 1
                continue
            let sym = unsafe: read(sym_ptr)
            doc_out.append("- `")
            doc_out.append(sym.qualified_name.as_str())
            doc_out.append("` — `")
            doc_out.append(sym.signature.as_str())
            doc_out.append("`\n")
            tyi += 1
    if model.gaps.len() > 0:
        doc_out.append("\n## Coverage gaps\n\n")
        var gi: ptr_uint = 0
        while gi < model.gaps.len():
            let gap = unsafe: read(gap_at(ref_of(model), gi))
            doc_out.append("- ")
            doc_out.append(gap.as_str())
            doc_out.push_byte(10)
            gi += 1
    doc_out.append("\n## Budget\n\n")
    doc_out.append("- maximum bytes: ")
    append_uint_text(ref_of(doc_out), max_bytes)
    doc_out.append("\n- truncated: ")
    doc_out.append(if omitted.truncated: "yes" else: "no")
    doc_out.append("\n- omitted: related=")
    append_uint_text(ref_of(doc_out), omitted.nodes)
    doc_out.append(", edges=")
    append_uint_text(ref_of(doc_out), omitted.edges)
    doc_out.append(", callers=")
    append_uint_text(ref_of(doc_out), omitted.callers)
    doc_out.append(", callees=")
    append_uint_text(ref_of(doc_out), omitted.callees)
    doc_out.append(", references=")
    append_uint_text(ref_of(doc_out), omitted.references)
    doc_out.append(", tests=")
    append_uint_text(ref_of(doc_out), omitted.tests)
    doc_out.append(", types=")
    append_uint_text(ref_of(doc_out), omitted.types)
    doc_out.append(", control_flow=")
    append_uint_text(ref_of(doc_out), omitted.control_flow)
    doc_out.append(", excerpt_lines=")
    append_uint_text(ref_of(doc_out), omitted.excerpt_lines)
    doc_out.push_byte(10)
    return doc_out


function append_edges_markdown(
    doc_out: ref[string.String],
    facts: ref[symbols.FactSet],
    edges: vec.Vec[ptr_uint],
    limit: ptr_uint,
) -> void:
    let count = min_cap(edges.len(), limit)
    var index: ptr_uint = 0
    while index < count:
        let edge_idx = u32_at(ref_of(edges), index)
        let edge_ptr = facts.edges.get(edge_idx) else:
            index += 1
            continue
        let edge = unsafe: read(edge_ptr)
        doc_out.append("- `")
        doc_out.append(edge.path_rel.as_str())
        doc_out.push_byte(58)
        append_uint_text(ref_of(doc_out), edge.line)
        doc_out.push_byte(58)
        append_uint_text(ref_of(doc_out), edge.column)
        doc_out.append("` `")
        doc_out.append(edge.kind)
        doc_out.append("` (")
        doc_out.append(edge.certainty)
        doc_out.append(", ")
        doc_out.append(edge.reason)
        doc_out.append(")")
        if edge.source.as_str().len > 0 and edge.target.as_str().len > 0:
            doc_out.append(" `")
            doc_out.append(edge.source.as_str())
            doc_out.append("` → `")
            doc_out.append(edge.target.as_str())
            doc_out.append("`")
        doc_out.push_byte(10)
        index += 1


function append_inline_code(doc_out: ref[string.String], text: str) -> void:
    var max_run: ptr_uint = 0
    var run: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 96:
            run += 1
            if run > max_run:
                max_run = run
        else:
            run = 0
        index += 1
    var delimiter_len = max_run + 1
    let needs_pad = (
        text.len > 0 and (
            text.byte_at(0) == 96 or text.byte_at(text.len - 1) == 96
            or text.byte_at(0) == 32 or text.byte_at(text.len - 1) == 32
        )
    )
    var delimiter_index: ptr_uint = 0
    while delimiter_index < delimiter_len:
        doc_out.push_byte(96)
        delimiter_index += 1
    if needs_pad:
        doc_out.push_byte(32)
    var content_index: ptr_uint = 0
    while content_index < text.len:
        let b = text.byte_at(content_index)
        if b == 10 or b == 13:
            doc_out.push_byte(32)
        else:
            doc_out.push_byte(b)
        content_index += 1
    if needs_pad:
        doc_out.push_byte(32)
    delimiter_index = 0
    while delimiter_index < delimiter_len:
        doc_out.push_byte(96)
        delimiter_index += 1


function append_fenced_code(doc_out: ref[string.String], text: str, language: str) -> void:
    var max_run: ptr_uint = 0
    var run: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 96:
            run += 1
            if run > max_run:
                max_run = run
        else:
            run = 0
        index += 1
    var fence_len = if max_run >= 3: max_run + 1 else: 3
    var fence = string.String.create()
    defer: fence.release()
    var fi: ptr_uint = 0
    while fi < fence_len:
        fence.push_byte(96)
        fi += 1
    doc_out.append(fence.as_str())
    doc_out.append(language)
    doc_out.push_byte(10)
    doc_out.append(text)
    if text.len > 0 and text.byte_at(text.len - 1) != 10:
        doc_out.push_byte(10)
    doc_out.append(fence.as_str())
    doc_out.push_byte(10)


function render_context_human(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    model: ref[ContextModel],
    selection: ref[Selection],
    max_bytes: ptr_uint,
) -> string.String:
    let omitted = compute_omissions(ref_of(snapshot), ref_of(facts), ref_of(model), ref_of(selection))
    let target_sym = unsafe: read(context_symbol_ptr(ref_of(facts), model.target))
    var doc_out = string.String.create()
    doc_out.append(target_sym.qualified_name.as_str())
    doc_out.append(" — ")
    doc_out.append(target_sym.kind)
    doc_out.append("  ")
    doc_out.append(target_sym.path_rel.as_str())
    doc_out.push_byte(58)
    append_uint_text(ref_of(doc_out), target_sym.line)
    doc_out.push_byte(58)
    append_uint_text(ref_of(doc_out), target_sym.column)
    doc_out.push_byte(10)
    doc_out.append("  ")
    doc_out.append(target_sym.signature.as_str())
    doc_out.push_byte(10)
    if target_sym.doc.as_str().len > 0:
        doc_out.append("  doc: ")
        doc_out.append(target_sym.doc.as_str())
        doc_out.push_byte(10)
    if selection.excerpt_mode > 0:
        let (excerpt_text, _, _, _, _, _, _, _) = excerpt_selection(
            ref_of(snapshot), target_sym, selection.excerpt_mode,
        )
        var owned = excerpt_text
        defer: owned.release()
        if owned.as_str().len > 0:
            doc_out.append("  source:\n")
            var prefix = owned.as_str()
            var line_start: ptr_uint = 0
            var i: ptr_uint = 0
            while i <= prefix.len:
                if i == prefix.len or prefix.byte_at(i) == 10:
                    doc_out.append("    ")
                    doc_out.append(prefix.slice(line_start, i - line_start))
                    doc_out.push_byte(10)
                    line_start = i + 1
                i += 1
    if selection.control_flow > 0 and model.control_flow.len() > 0:
        doc_out.append("  control_flow:\n")
        let count = min_cap(model.control_flow.len(), selection.control_flow)
        var ci: ptr_uint = 0
        while ci < count:
            let cf = unsafe: read(flow_at(ref_of(model), ci))
            doc_out.append("    ")
            append_uint_text(ref_of(doc_out), cf.line)
            doc_out.append("  ")
            doc_out.append(cf.text.as_str())
            doc_out.push_byte(10)
            ci += 1
    append_edges_human(ref_of(doc_out), ref_of(facts), "callers", model.callers, selection.callers)
    append_edges_human(ref_of(doc_out), ref_of(facts), "callees", model.callees, selection.callees)
    if selection.tests > 0 and model.tests.len() > 0:
        doc_out.append("  tests:\n")
        let count = min_cap(model.tests.len(), selection.tests)
        var ti: ptr_uint = 0
        while ti < count:
            let visit_index = u32_at(ref_of(model.tests), ti)
            let visit = unsafe: read(node_at(ref_of(model), visit_index))
            let sym_ptr = facts.symbols.get(visit.symbol_index) else:
                ti += 1
                continue
            let sym = unsafe: read(sym_ptr)
            doc_out.append("    ")
            doc_out.append(sym.qualified_name.as_str())
            doc_out.append("  ")
            doc_out.append(sym.path_rel.as_str())
            doc_out.push_byte(10)
            ti += 1
    if omitted.truncated:
        doc_out.append("  omitted: related=")
        append_uint_text(ref_of(doc_out), omitted.nodes)
        doc_out.append(" edges=")
        append_uint_text(ref_of(doc_out), omitted.edges)
        doc_out.append(" callers=")
        append_uint_text(ref_of(doc_out), omitted.callers)
        doc_out.append(" callees=")
        append_uint_text(ref_of(doc_out), omitted.callees)
        doc_out.append(" references=")
        append_uint_text(ref_of(doc_out), omitted.references)
        doc_out.append(" tests=")
        append_uint_text(ref_of(doc_out), omitted.tests)
        doc_out.append(" types=")
        append_uint_text(ref_of(doc_out), omitted.types)
        doc_out.append(" control_flow=")
        append_uint_text(ref_of(doc_out), omitted.control_flow)
        doc_out.append(" excerpt_lines=")
        append_uint_text(ref_of(doc_out), omitted.excerpt_lines)
        doc_out.push_byte(10)
    return doc_out


function append_edges_human(
    doc_out: ref[string.String],
    facts: ref[symbols.FactSet],
    label: str,
    edges: vec.Vec[ptr_uint],
    limit: ptr_uint,
) -> void:
    if limit == 0 or edges.len() == 0:
        return
    doc_out.append("  ")
    doc_out.append(label)
    doc_out.append(":\n")
    let count = min_cap(edges.len(), limit)
    var index: ptr_uint = 0
    while index < count:
        let edge_idx = u32_at(ref_of(edges), index)
        let edge_ptr = facts.edges.get(edge_idx) else:
            index += 1
            continue
        let edge = unsafe: read(edge_ptr)
        doc_out.append("    ")
        doc_out.append(edge.path_rel.as_str())
        doc_out.push_byte(58)
        append_uint_text(ref_of(doc_out), edge.line)
        doc_out.append("  ")
        doc_out.append(edge.kind)
        doc_out.append(" [")
        doc_out.append(edge.certainty)
        doc_out.append("] ")
        doc_out.append(edge.reason)
        doc_out.push_byte(10)
        index += 1


function append_uint_text(output: ref[string.String], value: ptr_uint) -> void:
    fmt.append_ptr_uint(output, value)


function next_selection(model: ref[ContextModel], selection: ref[Selection], omitted: ref[Omissions]) -> bool:
    if selection.excerpt_mode > 1:
        selection.excerpt_mode = 1
        return true
    if (
        selection.excerpt_mode == 1 and omitted.references == 0 and omitted.callers == 0
        and omitted.callees == 0 and omitted.control_flow == 0 and omitted.types == 0
        and omitted.edges == 0 and omitted.nodes == 0 and omitted.tests == 0
    ):
        selection.excerpt_mode = 0
        return true
    if selection.references > 0:
        selection.references = selection.references / 2
        return true
    if selection.callers > 0:
        selection.callers = selection.callers / 2
        return true
    if selection.callees > 0:
        selection.callees = selection.callees / 2
        return true
    if selection.tests > 0:
        selection.tests = selection.tests / 2
        return true
    if selection.types > 0:
        selection.types = selection.types / 2
        return true
    if selection.control_flow > 0:
        selection.control_flow = selection.control_flow / 2
        return true
    if selection.edges > 0:
        selection.edges = selection.edges / 2
        return true
    if selection.nodes > 0:
        selection.nodes = selection.nodes / 2
        return true
    if selection.excerpt_mode > 0:
        selection.excerpt_mode = 0
        return true
    return false


function render_with_budget(
    format: str,
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    model: ref[ContextModel],
    max_bytes: ptr_uint,
) -> Option[string.String]:
    let total_excerpt_lines = excerpt_total_lines(
        ref_of(snapshot), unsafe: read(context_symbol_ptr(ref_of(facts), model.target)),
    )
    var selection = selection_from_model(ref_of(model), total_excerpt_lines)
    var attempts: ptr_uint = 0
    while attempts < 128:
        attempts += 1
        var rendered = string.String.create()
        if format == "json":
            rendered.release()
            rendered = render_context_json(
                ref_of(snapshot), ref_of(facts), ref_of(model),
                ref_of(selection), max_bytes,
            )
        else if format == "markdown":
            rendered.release()
            rendered = render_context_markdown(
                ref_of(snapshot), ref_of(facts), ref_of(model),
                ref_of(selection), max_bytes,
            )
        else:
            rendered.release()
            rendered = render_context_human(
                ref_of(snapshot), ref_of(facts), ref_of(model),
                ref_of(selection), max_bytes,
            )
        if rendered.as_str().len + 1 <= max_bytes:
            return Option[string.String].some(value = rendered)
        rendered.release()
        var omitted = compute_omissions(
            ref_of(snapshot), ref_of(facts), ref_of(model), ref_of(selection),
        )
        if not next_selection(ref_of(model), ref_of(selection), ref_of(omitted)):
            return Option[string.String].none
    return Option[string.String].none


function emit_context_symbol_failure(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    query: str,
    code: str,
    message: str,
    candidates: vec.Vec[ptr_uint],
    facts: ref[symbols.FactSet],
) -> int:
    var diagnostics = vec.Vec[output_mod.Diagnostic].create()
    defer: output_mod.release_diagnostics(ref_of(diagnostics))
    diagnostics.push(output_mod.create_diagnostic("", 0, 0, 0, "error", code, message))
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(ref_of(output), CONTEXT_SCHEMA, false, false, snapshot)
        output.push_byte(44)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
        inspect_json.key(ref_of(output), ref_of(first), "candidates")
        output_mod.write_candidates_array(ref_of(output), facts, candidates)
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    print_context_diags(diagnostics)
    return 1


function print_context_diags(items: vec.Vec[output_mod.Diagnostic]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        let diag = unsafe: read(item)
        var line = string.String.create()
        defer: line.release()
        line.append(diag.severity.as_str())
        line.append("[")
        line.append(diag.code.as_str())
        line.append("]: ")
        line.append(diag.message.as_str())
        if diag.path.as_str().len > 0:
            line.append(" -- ")
            line.append(diag.path.as_str())
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), diag.line)
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), diag.column)
        main.eprint_line(line.as_str())
        index += 1


function run_context_resolved(
    query: str,
    format: str,
    max_bytes: ptr_uint,
    depth_limit: ptr_uint,
    json_mode: bool,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    target_index: ptr_uint,
) -> int:
    if max_bytes < MIN_CONTEXT_BYTES:
        var message = string.String.create()
        defer: message.release()
        message.append("max_bytes must be at least ")
        fmt.append_ptr_uint(ref_of(message), MIN_CONTEXT_BYTES)
        message.append(" for a valid context response")
        var no_candidates = vec.Vec[ptr_uint].create()
        defer: no_candidates.release()
        return emit_context_symbol_failure(
            json_mode, ref_of(snapshot), query, "context/budget-too-small",
            message.as_str(), no_candidates, ref_of(facts),
        )
    var model = build_context_model(ref_of(snapshot), ref_of(facts), target_index, depth_limit)
    defer: model.release()
    if not snapshot.is_fresh():
        return 2
    match render_with_budget(format, ref_of(snapshot), ref_of(facts), ref_of(model), max_bytes):
        Option.some as rendered:
            if not snapshot.is_fresh():
                rendered.value.release()
                return 2
            output_mod.print_text_line(rendered.value.as_str())
            rendered.value.release()
            return 0
        Option.none:
            var message = string.String.create()
            defer: message.release()
            message.append("context did not fit within --max-bytes ")
            fmt.append_ptr_uint(ref_of(message), max_bytes)
            message.append("; increase --max-bytes (minimum ")
            fmt.append_ptr_uint(ref_of(message), MIN_CONTEXT_BYTES)
            message.append(")")
            var no_candidates = vec.Vec[ptr_uint].create()
            defer: no_candidates.release()
            return emit_context_symbol_failure(
                json_mode, ref_of(snapshot), query, "context/budget-too-small",
                message.as_str(), no_candidates, ref_of(facts),
            )


public function run_context_target(
    query: str,
    format: str,
    max_bytes: ptr_uint,
    depth_limit: ptr_uint,
    select: Option[ptr_uint],
    target: ref[project_mod.Target],
) -> int:
    let json_mode = format == "json"
    var attempt: ptr_uint = 0
    while attempt < 2:
        attempt += 1
        var snapshot = snapshot_mod.open_snapshot(ref_of(target))
        if snapshot.has_errors():
            var diagnostics = vec.Vec[output_mod.Diagnostic].create()
            defer: output_mod.release_diagnostics(ref_of(diagnostics))
            output_mod.collect_program_diagnostics(ref_of(snapshot), ref_of(diagnostics))
            if json_mode:
                var output = string.String.create()
                defer: output.release()
                output_mod.begin_document(ref_of(output), CONTEXT_SCHEMA, false, false, ref_of(snapshot))
                output_mod.close_document(ref_of(output), diagnostics)
                output_mod.print_json_line(output.as_str())
            else:
                print_context_diags(diagnostics)
            snapshot.release()
            return 1
        var facts = facts_mod.build_facts(ref_of(snapshot))
        if not snapshot.is_fresh():
            facts.release()
            snapshot.release()
            continue
        var resolved = resolve_mod.resolve_symbol(ref_of(facts), query, select)
        defer: resolved.release()
        var code = 0
        match resolved.selected:
            Option.some as selected:
                code = run_context_resolved(
                    query, format, max_bytes, depth_limit, json_mode,
                    ref_of(facts), ref_of(snapshot), selected.value,
                )
                if code == 2:
                    if attempt >= 2:
                        if json_mode:
                            var output = string.String.create()
                            defer: output.release()
                            output_mod.write_snapshot_failure_document(
                                ref_of(output), CONTEXT_SCHEMA, ref_of(snapshot),
                                "context/stale-snapshot",
                                "source files changed while reading the snapshot; rerun the command",
                            )
                            output_mod.print_json_line(output.as_str())
                        else:
                            main.eprint_line("error[context/stale-snapshot]: source files changed while reading the snapshot")
                        facts.release()
                        snapshot.release()
                        return 1
                    facts.release()
                    snapshot.release()
                    continue
            Option.none:
                var message = string.String.create()
                defer: message.release()
                var diag_code = ""
                if resolved.status == "not-found":
                    diag_code = "query/target-not-found"
                    message.append("symbol not found: ")
                    message.append(query)
                else if resolved.status == "invalid-selection":
                    diag_code = "query/invalid-selection"
                    message.append("--select is outside the candidate list for ")
                    message.append(query)
                else:
                    diag_code = "query/ambiguous-target"
                    message.append("ambiguous symbol ")
                    message.append(query)
                    message.append(" (")
                    fmt.append_ptr_uint(ref_of(message), resolved.candidates.len())
                    message.append(" candidates); pass a qualified name or --select INDEX")
                code = emit_context_symbol_failure(
                    json_mode, ref_of(snapshot), query, diag_code, message.as_str(),
                    resolved.candidates, ref_of(facts),
                )
        facts.release()
        snapshot.release()
        return code
    var message = string.String.from_str("source files changed while reading the snapshot")
    defer: message.release()
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), CONTEXT_SCHEMA, target.target_label.as_str(),
            "context/stale-snapshot", message.as_str(),
        )
        output_mod.print_json_line(output.as_str())
    else:
        main.eprint_line("error[context/stale-snapshot]: source files changed while reading the snapshot")
    return 1
