## Qualified symbol lookup for the query/context/impact commands.  A name
## lookup can return several candidates; operations that need one identity
## require a unique match or an explicit --select index.

import std.string as string
import std.vec as vec

import mtc.query.output as output_mod
import mtc.query.symbols as symbols

public struct CandidateSet:
    candidates: vec.Vec[ptr_uint]
    selected: Option[ptr_uint]
    ## "resolved", "candidates", "not-found", "invalid-selection"
    status: str


extending CandidateSet:
    public editable function release() -> void:
        this.candidates.release()


function kind_rank(kind: str) -> int:
    if kind == "function" or kind == "method":
        return 0
    if (
        kind == "struct" or kind == "union" or kind == "enum" or kind == "flags"
        or kind == "variant" or kind == "interface" or kind == "opaque"
        or kind == "type_alias"
    ):
        return 1
    if kind == "field" or kind == "enum_member" or kind == "flags_member" or kind == "variant_arm":
        return 2
    if kind == "const" or kind == "var" or kind == "event" or kind == "attribute":
        return 3
    return 4


function ends_with_dotted(qualified_name: str, query: str) -> bool:
    if query.len > qualified_name.len:
        return false
    let start = qualified_name.len - query.len
    if qualified_name.slice(start, query.len) != query:
        return false
    return start > 0 and qualified_name.byte_at(start - 1) == 46


function candidate_less(facts: ref[symbols.FactSet], left_idx: ptr_uint, right_idx: ptr_uint) -> bool:
    let left_ptr = facts.symbols.get(left_idx) else:
        return false
    let right_ptr = facts.symbols.get(right_idx) else:
        return true
    let left = unsafe: read(left_ptr)
    let right = unsafe: read(right_ptr)
    if left.is_external != right.is_external:
        return not left.is_external
    let left_rank = kind_rank(left.kind)
    let right_rank = kind_rank(right.kind)
    if left_rank != right_rank:
        return left_rank < right_rank
    let by_name = left.qualified_name.as_str().compare(right.qualified_name.as_str())
    if by_name != 0:
        return by_name < 0
    let by_path = left.path_rel.as_str().compare(right.path_rel.as_str())
    if by_path != 0:
        return by_path < 0
    if left.line != right.line:
        return left.line < right.line
    if left.column != right.column:
        return left.column < right.column
    return left.start_offset < right.start_offset


function sort_candidates(facts: ref[symbols.FactSet], candidates: ref[vec.Vec[ptr_uint]]) -> void:
    var i: ptr_uint = 1
    while i < candidates.len():
        let current_ptr = candidates.get(i) else:
            break
        let current = unsafe: read(current_ptr)
        var j = i
        while j > 0:
            let prev_ptr = candidates.get(j - 1) else:
                break
            if not candidate_less(ref_of(facts), current, unsafe: read(prev_ptr)):
                break
            let slot = candidates.get(j) else:
                break
            unsafe:
                read(slot) = unsafe: read(prev_ptr)
            j -= 1
        let target = candidates.get(j) else:
            break
        unsafe:
            read(target) = current
        i += 1


public function resolve_symbol(
    facts: ref[symbols.FactSet],
    query: str,
    select_index: Option[ptr_uint],
) -> CandidateSet:
    var exact = vec.Vec[ptr_uint].create()
    defer: exact.release()
    let query_has_dot = query.find_byte(46).is_some()
    var index: ptr_uint = 0
    while index < facts.symbols.len():
        let sym_ptr = facts.symbols.get(index) else:
            break
        let sym = unsafe: read(sym_ptr)
        if sym.qualified_name.as_str().equal(query):
            exact.push(index)
        index += 1

    var matches = vec.Vec[ptr_uint].create()
    if exact.len() > 0:
        var ei: ptr_uint = 0
        while ei < exact.len():
            let item = exact.get(ei) else:
                break
            matches.push(unsafe: read(item))
            ei += 1
    else:
        index = 0
        while index < facts.symbols.len():
            let sym_ptr = facts.symbols.get(index) else:
                break
            let sym = unsafe: read(sym_ptr)
            var matched = false
            if query_has_dot:
                matched = ends_with_dotted(sym.qualified_name.as_str(), query)
            else:
                matched = sym.name.as_str().equal(query)
            if matched:
                matches.push(index)
            index += 1
    sort_candidates(ref_of(facts), ref_of(matches))

    match select_index:
        Option.some as selected_opt:
            let one_based = selected_opt.value
            if one_based == 0 or one_based > matches.len():
                matches.release()
                return CandidateSet(
                    candidates = vec.Vec[ptr_uint].create(),
                    selected = Option[ptr_uint].none,
                    status = "invalid-selection",
                )
            let chosen = matches.get(one_based - 1) else:
                return CandidateSet(
                    candidates = matches,
                    selected = Option[ptr_uint].none,
                    status = "invalid-selection",
                )
            let value = unsafe: read(chosen)
            # Keep the candidate list for context around an explicit choice,
            # but mark the choice as the selected identity.
            return CandidateSet(
                candidates = matches,
                selected = Option[ptr_uint].some(value = value),
                status = "resolved",
            )
        Option.none:
            pass

    if matches.len() == 0:
        return CandidateSet(
            candidates = matches,
            selected = Option[ptr_uint].none,
            status = "not-found",
        )
    if matches.len() == 1:
        let only = matches.get(0) else:
            return CandidateSet(
                candidates = matches,
                selected = Option[ptr_uint].none,
                status = "not-found",
            )
        return CandidateSet(
            candidates = matches,
            selected = Option[ptr_uint].some(value = unsafe: read(only)),
            status = "resolved",
        )
    return CandidateSet(
        candidates = matches,
        selected = Option[ptr_uint].none,
        status = "candidates",
    )
