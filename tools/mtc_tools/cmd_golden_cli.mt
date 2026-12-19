import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.str as text
import std.vec as vec
import std.json as json
import std.process as process_mod
import std.fmt as fmt
import common as common_mod

const HELP_TEXT: str = "\ngolden_cli — replay the checked-in CLI golden fixture: stdout, stderr and\nexit status for every case's argv in its working directory.\n\nThe fixture in tools/golden/cli.json was recorded from the compiler's\nnormalized output.  `--expect` re-runs the same cases and fails on any\ndifference.\n\nUsage:\n  mtc-tools golden_cli --expect FILE [options]\n  mtc-tools golden_cli --record FILE [options]\n\nOptions:\n  --self PATH      compiler binary           (default: build/stage2/mtc)\n  --max-diffs N    failing cases to detail    (default: 25)\n  -q, --quiet      print only the summary\n  -f, --filter RE  only run cases whose name matches RE (expect mode only)\n  --record FILE    record the compiler's normalized results to FILE\n  --expect FILE    replay FILE and fail on any difference\n  -h, --help       show this message\n\nExit status: 0 when every comparable case matches, 1 otherwise.\n"

const DIFF_LIMIT: ptr_uint = 40

# ── a compact regex engine for --filter ─────────────────────────────────────
#
# Milk Tea has no built-in regex runtime in this tool harness, so --filter uses
# a small backtracking byte-oriented matcher.  It supports the syntax the Ruby
# filters use: literals, escapes (\d \w \s \n \t \xHH), ., character classes
# with ranges/negation, grouping (capturing and (?:...)), alternation, greedy
# and lazy quantifiers (* + ? {m} {m,} {m,n}), anchors (^ $ \A \z \Z \b), and
# positive/negative lookahead (?=...) (?!...).  Lookbehind and inline flags are
# rejected (the Ruby harness raises on invalid patterns as well).  Matching is
# byte-oriented; case names are ASCII in this fixture.


enum RegexAstKind: int
    empty_node = 0
    literal_node = 1
    any_node = 2
    class_node = 3
    anchor_start = 4
    anchor_end = 5
    anchor_bos = 6
    anchor_eos = 7
    anchor_eos_nl = 8
    word_boundary = 9
    concat_node = 10
    alternate_node = 11
    repeat_node = 12
    look_node = 13


enum RegexOp: int
    op_char = 0
    op_any = 1
    op_class = 2
    op_split = 3
    op_jmp = 4
    op_match = 5
    op_bol = 6
    op_eol = 7
    op_bos = 8
    op_eos = 9
    op_eos_nl = 10
    op_word_boundary = 11
    op_look_pos = 12
    op_look_neg = 13


struct RegexNode:
    kind: RegexAstKind
    byte_value: ubyte
    class_index: ptr_uint
    begin_child: ptr_uint
    child_count: ptr_uint
    min_count: int
    max_count: int
    lazy: bool
    positive: bool


struct RegexClass:
    negated: bool
    m0: ulong
    m1: ulong
    m2: ulong
    m3: ulong


struct RegexInstr:
    op: RegexOp
    byte_value: ubyte
    arg: int
    arg2: int
    class_index: ptr_uint


struct RegexProgram:
    pattern: str
    pos: ptr_uint
    ok: bool
    nodes: vec.Vec[RegexNode]
    child_ids: vec.Vec[int]
    classes: vec.Vec[RegexClass]
    instrs: vec.Vec[RegexInstr]


function regex_program_create() -> RegexProgram:
    return RegexProgram(
        pattern = "",
        pos = 0,
        ok = true,
        nodes = vec.Vec[RegexNode].create(),
        child_ids = vec.Vec[int].create(),
        classes = vec.Vec[RegexClass].create(),
        instrs = vec.Vec[RegexInstr].create(),
    )


function regex_program_release(prog: ref[RegexProgram]) -> void:
    prog.nodes.release()
    prog.child_ids.release()
    prog.classes.release()
    prog.instrs.release()


function regex_is_digit(byte_value: ubyte) -> bool:
    return byte_value >= 48 and byte_value <= 57


function regex_is_word(byte_value: ubyte) -> bool:
    return (byte_value >= 48 and byte_value <= 57) or (byte_value >= 65 and byte_value <= 90) or (byte_value >= 97 and byte_value <= 122) or byte_value == 95


function regex_is_space(byte_value: ubyte) -> bool:
    return byte_value == 32 or byte_value == 9 or byte_value == 10 or byte_value == 12 or byte_value == 13 or byte_value == 11


function regex_hex_value(byte_value: ubyte) -> int:
    if byte_value >= 48 and byte_value <= 57:
        return int<-byte_value - 48
    if byte_value >= 65 and byte_value <= 70:
        return int<-byte_value - 55
    if byte_value >= 97 and byte_value <= 102:
        return int<-byte_value - 87
    return -1


function regex_class_set(cls: ref[RegexClass], value: ubyte) -> void:
    let index = ptr_uint<-value
    let bit = ulong<-1 << ulong<-index
    if index < 64:
        cls.m0 = cls.m0 | bit
    else if index < 128:
        cls.m1 = cls.m1 | bit
    else if index < 192:
        cls.m2 = cls.m2 | bit
    else:
        cls.m3 = cls.m3 | bit


function regex_class_add_range(cls: ref[RegexClass], low: int, high: int) -> void:
    if low > high:
        return
    var value = low
    while value <= high and value <= 255:
        if value >= 0:
            regex_class_set(cls, ubyte<-value)
        value += 1


function regex_class_add_shorthand(cls: ref[RegexClass], code: ubyte) -> void:
    var value = 0
    while value < 256:
        let byte_value = ubyte<-value
        var matched = false
        if code == 100 or code == 68:
            matched = regex_is_digit(byte_value)
            if code == 68:
                matched = not matched
        else if code == 119 or code == 87:
            matched = regex_is_word(byte_value)
            if code == 87:
                matched = not matched
        else if code == 115 or code == 83:
            matched = regex_is_space(byte_value)
            if code == 83:
                matched = not matched
        if matched:
            regex_class_set(cls, byte_value)
        value += 1


function regex_escape_byte(code: ubyte) -> int:
    if code == 110:
        return 10
    if code == 114:
        return 13
    if code == 116:
        return 9
    if code == 102:
        return 12
    if code == 118:
        return 11
    if code == 97:
        return 7
    if code == 101:
        return 27
    if code == 98:
        return 8
    if code == 48:
        return 0
    return -1


function regex_parse_class_escape(pattern: str, pos: ref[ptr_uint]) -> Option[int]:
    # pos points at the byte after the backslash.
    if read(pos) >= pattern.len:
        return Option[int].none
    let code = pattern.byte_at(read(pos))
    read(pos) += 1
    if code == 120:
        var digits = 0
        var value = 0
        while digits < 2 and read(pos) < pattern.len:
            let hex = regex_hex_value(pattern.byte_at(read(pos)))
            if hex < 0:
                break
            value = value * 16 + hex
            read(pos) += 1
            digits += 1
        if digits == 0:
            return Option[int].none
        return Option[int].some(value = value)
    let mapped = regex_escape_byte(code)
    if mapped >= 0:
        return Option[int].some(value = mapped)
    return Option[int].some(value = int<-code)


function regex_parse_class(prog: ref[RegexProgram]) -> ptr_uint:
    let pattern = prog.pattern
    var pos = prog.pos
    # caller verified '[' at pos
    pos += 1
    var cls = zero[RegexClass]
    if pos < pattern.len and pattern.byte_at(pos) == 94:
        cls.negated = true
        pos += 1
    var first = true
    var closed = false
    while pos < pattern.len and prog.ok:
        let byte_value = pattern.byte_at(pos)
        if byte_value == 93 and not first:
            pos += 1
            closed = true
            break
        var start_byte = 0
        var start_ok = true
        if byte_value == 92:
            pos += 1
            if pos >= pattern.len:
                prog.ok = false
                break
            let esc_code = pattern.byte_at(pos)
            if (
                esc_code == 100
                or esc_code == 68
                or esc_code == 119
                or esc_code == 87
                or esc_code == 115
                or esc_code == 83
            ):
                regex_class_add_shorthand(ref_of(cls), esc_code)
                pos += 1
                first = false
                continue
            var esc_pos = pos
            match regex_parse_class_escape(pattern, ref_of(esc_pos)):
                Option.some as value:
                    start_byte = value.value
                Option.none:
                    prog.ok = false
                    break
            pos = esc_pos
        else:
            start_byte = int<-byte_value
            pos += 1
        if prog.ok and pos + 1 < pattern.len and pattern.byte_at(pos) == 45 and pattern.byte_at(pos + 1) != 93:
            pos += 1
            var end_byte = 0
            if pattern.byte_at(pos) == 92:
                pos += 1
                if pos >= pattern.len:
                    prog.ok = false
                    break
                var esc_pos = pos
                match regex_parse_class_escape(pattern, ref_of(esc_pos)):
                    Option.some as value:
                        end_byte = value.value
                    Option.none:
                        prog.ok = false
                        break
                pos = esc_pos
            else:
                end_byte = int<-pattern.byte_at(pos)
                pos += 1
            regex_class_add_range(ref_of(cls), start_byte, end_byte)
        else:
            regex_class_add_range(ref_of(cls), start_byte, start_byte)
        first = false
    if not closed:
        prog.ok = false
    if not prog.ok:
        return 0
    prog.classes.push(cls)
    prog.pos = pos
    return prog.classes.len() - 1


function regex_push_node(prog: ref[RegexProgram], node: RegexNode) -> int:
    prog.nodes.push(node)
    return int<-prog.nodes.len() - 1


function regex_make_shorthand_node(prog: ref[RegexProgram], code: ubyte) -> int:
    var cls = zero[RegexClass]
    regex_class_add_shorthand(ref_of(cls), code)
    prog.classes.push(cls)
    var node = zero[RegexNode]
    node.kind = RegexAstKind.class_node
    node.class_index = prog.classes.len() - 1
    return regex_push_node(prog, node)


function regex_parse_atom(prog: ref[RegexProgram]) -> int:
    let pattern = prog.pattern
    let byte_value = pattern.byte_at(prog.pos)
    if byte_value == 40:
        # (
        prog.pos += 1
        if prog.pos < pattern.len and pattern.byte_at(prog.pos) == 63:
            # (?...
            if pattern.starts_with_at(prog.pos, "?:"):
                prog.pos += 2
                let inner = regex_parse_alt(prog)
                if not prog.ok:
                    return inner
                if prog.pos >= pattern.len or pattern.byte_at(prog.pos) != 41:
                    prog.ok = false
                    return inner
                prog.pos += 1
                return inner
            if pattern.starts_with_at(prog.pos, "?=") or pattern.starts_with_at(prog.pos, "?!"):
                let positive = pattern.byte_at(prog.pos + 1) == 61
                prog.pos += 2
                let inner = regex_parse_alt(prog)
                if not prog.ok:
                    return inner
                if prog.pos >= pattern.len or pattern.byte_at(prog.pos) != 41:
                    prog.ok = false
                    return inner
                prog.pos += 1
                var node = zero[RegexNode]
                node.kind = RegexAstKind.look_node
                node.begin_child = prog.child_ids.len()
                node.child_count = 1
                node.positive = positive
                prog.child_ids.push(inner)
                return regex_push_node(prog, node)
            prog.ok = false
            return 0
        let inner = regex_parse_alt(prog)
        if not prog.ok:
            return inner
        if prog.pos >= pattern.len or pattern.byte_at(prog.pos) != 41:
            prog.ok = false
            return inner
        prog.pos += 1
        return inner
    if byte_value == 91:
        let class_index = regex_parse_class(prog)
        if not prog.ok:
            return 0
        var node = zero[RegexNode]
        node.kind = RegexAstKind.class_node
        node.class_index = class_index
        return regex_push_node(prog, node)
    if byte_value == 46:
        prog.pos += 1
        var node = zero[RegexNode]
        node.kind = RegexAstKind.any_node
        return regex_push_node(prog, node)
    if byte_value == 94:
        prog.pos += 1
        var node = zero[RegexNode]
        node.kind = RegexAstKind.anchor_start
        return regex_push_node(prog, node)
    if byte_value == 36:
        prog.pos += 1
        var node = zero[RegexNode]
        node.kind = RegexAstKind.anchor_end
        return regex_push_node(prog, node)
    if byte_value == 92:
        prog.pos += 1
        if prog.pos >= pattern.len:
            prog.ok = false
            return 0
        let code = pattern.byte_at(prog.pos)
        prog.pos += 1
        if code == 100 or code == 68 or code == 119 or code == 87 or code == 115 or code == 83:
            return regex_make_shorthand_node(prog, code)
        var anchor_kind = RegexAstKind.empty_node
        if code == 65:
            anchor_kind = RegexAstKind.anchor_bos
        else if code == 122:
            anchor_kind = RegexAstKind.anchor_eos
        else if code == 90:
            anchor_kind = RegexAstKind.anchor_eos_nl
        else if code == 98:
            anchor_kind = RegexAstKind.word_boundary
        if anchor_kind != RegexAstKind.empty_node:
            var node = zero[RegexNode]
            node.kind = anchor_kind
            return regex_push_node(prog, node)
        var literal_value = regex_escape_byte(code)
        if code == 120:
            var digits = 0
            var hex_value = 0
            while digits < 2 and prog.pos < pattern.len:
                let hex = regex_hex_value(pattern.byte_at(prog.pos))
                if hex < 0:
                    break
                hex_value = hex_value * 16 + hex
                prog.pos += 1
                digits += 1
            if digits == 0:
                prog.ok = false
                return 0
            literal_value = hex_value
        else if literal_value < 0:
            literal_value = int<-code
        var node = zero[RegexNode]
        node.kind = RegexAstKind.literal_node
        node.byte_value = ubyte<-literal_value
        return regex_push_node(prog, node)
    prog.pos += 1
    var node = zero[RegexNode]
    node.kind = RegexAstKind.literal_node
    node.byte_value = byte_value
    return regex_push_node(prog, node)


function regex_parse_quantifier(prog: ref[RegexProgram], atom: int) -> int:
    let pattern = prog.pattern
    if prog.pos >= pattern.len:
        return atom
    let byte_value = pattern.byte_at(prog.pos)
    var min_count = 0
    var max_count = 0
    var matched = false
    if byte_value == 42:
        min_count = 0
        max_count = -1
        prog.pos += 1
        matched = true
    else if byte_value == 43:
        min_count = 1
        max_count = -1
        prog.pos += 1
        matched = true
    else if byte_value == 63:
        min_count = 0
        max_count = 1
        prog.pos += 1
        matched = true
    else if byte_value == 123:
        var cursor = prog.pos + 1
        var low = 0
        var low_digits = 0
        while cursor < pattern.len and regex_is_digit(pattern.byte_at(cursor)):
            low = low * 10 + int<-pattern.byte_at(cursor) - 48
            cursor += 1
            low_digits += 1
        var high = -1
        var has_comma = false
        var high_digits = 0
        if cursor < pattern.len and pattern.byte_at(cursor) == 44:
            has_comma = true
            cursor += 1
            high = 0
            while cursor < pattern.len and regex_is_digit(pattern.byte_at(cursor)):
                high = high * 10 + int<-pattern.byte_at(cursor) - 48
                cursor += 1
                high_digits += 1
            if high_digits == 0:
                high = -1
        if (
            cursor < pattern.len
            and pattern.byte_at(cursor) == 125
            and (low_digits > 0 or (has_comma and high_digits > 0))
        ):
            if not has_comma:
                high = low
            min_count = low
            max_count = high
            prog.pos = cursor + 1
            matched = true
    if not matched:
        return atom
    var lazy = false
    if prog.pos < pattern.len and pattern.byte_at(prog.pos) == 63:
        lazy = true
        prog.pos += 1
    if max_count >= 0 and max_count < min_count:
        prog.ok = false
        return atom
    if min_count > 1024 or max_count > 1024:
        prog.ok = false
        return atom
    var node = zero[RegexNode]
    node.kind = RegexAstKind.repeat_node
    node.begin_child = prog.child_ids.len()
    node.child_count = 1
    node.min_count = min_count
    node.max_count = max_count
    node.lazy = lazy
    prog.child_ids.push(atom)
    return regex_push_node(prog, node)


function regex_parse_concat(prog: ref[RegexProgram]) -> int:
    let pattern = prog.pattern
    var items = vec.Vec[int].create()
    while prog.ok and prog.pos < pattern.len:
        let byte_value = pattern.byte_at(prog.pos)
        if byte_value == 124 or byte_value == 41:
            break
        var atom = regex_parse_atom(prog)
        if not prog.ok:
            items.release()
            return 0
        atom = regex_parse_quantifier(prog, atom)
        if not prog.ok:
            items.release()
            return 0
        items.push(atom)
    if items.len() == 0:
        items.release()
        var node = zero[RegexNode]
        node.kind = RegexAstKind.empty_node
        return regex_push_node(prog, node)
    if items.len() == 1:
        let only = items.get(0) else:
            items.release()
            return 0
        let result = unsafe: read(only)
        items.release()
        return result
    let begin_child = prog.child_ids.len()
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        prog.child_ids.push(unsafe: read(item))
        index += 1
    let count = items.len()
    items.release()
    var node = zero[RegexNode]
    node.kind = RegexAstKind.concat_node
    node.begin_child = begin_child
    node.child_count = count
    return regex_push_node(prog, node)


function regex_parse_alt(prog: ref[RegexProgram]) -> int:
    let pattern = prog.pattern
    var branches = vec.Vec[int].create()
    while prog.ok:
        let branch = regex_parse_concat(prog)
        if not prog.ok:
            branches.release()
            return 0
        branches.push(branch)
        if prog.pos < pattern.len and pattern.byte_at(prog.pos) == 124:
            prog.pos += 1
            continue
        break
    if branches.len() == 1:
        let only = branches.get(0) else:
            branches.release()
            return 0
        let result = unsafe: read(only)
        branches.release()
        return result
    let begin_child = prog.child_ids.len()
    var index: ptr_uint = 0
    while index < branches.len():
        let item = branches.get(index) else:
            break
        prog.child_ids.push(unsafe: read(item))
        index += 1
    let count = branches.len()
    branches.release()
    var node = zero[RegexNode]
    node.kind = RegexAstKind.alternate_node
    node.begin_child = begin_child
    node.child_count = count
    return regex_push_node(prog, node)


function regex_push_instr(prog: ref[RegexProgram], instr: RegexInstr) -> ptr_uint:
    prog.instrs.push(instr)
    return prog.instrs.len() - 1


function regex_set_instr_args(prog: ref[RegexProgram], index: ptr_uint, first: int, second: int) -> void:
    let instr_pointer = prog.instrs.get(index) else:
        return
    unsafe:
        read(instr_pointer).arg = first
        read(instr_pointer).arg2 = second


function regex_set_instr_arg(prog: ref[RegexProgram], index: ptr_uint, value: int) -> void:
    let instr_pointer = prog.instrs.get(index) else:
        return
    unsafe:
        read(instr_pointer).arg = value


function regex_set_instr_arg2(prog: ref[RegexProgram], index: ptr_uint, value: int) -> void:
    let instr_pointer = prog.instrs.get(index) else:
        return
    unsafe:
        read(instr_pointer).arg2 = value


function regex_emit(prog: ref[RegexProgram], node_id: int) -> void:
    let node_ptr = prog.nodes.get(ptr_uint<-node_id) else:
        prog.ok = false
        return
    let node = unsafe: read(node_ptr)
    match node.kind:
        RegexAstKind.empty_node:
            pass
        RegexAstKind.literal_node:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_char
            instr.byte_value = node.byte_value
            regex_push_instr(prog, instr)
        RegexAstKind.any_node:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_any
            regex_push_instr(prog, instr)
        RegexAstKind.class_node:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_class
            instr.class_index = node.class_index
            regex_push_instr(prog, instr)
        RegexAstKind.anchor_start:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_bol
            regex_push_instr(prog, instr)
        RegexAstKind.anchor_end:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_eol
            regex_push_instr(prog, instr)
        RegexAstKind.anchor_bos:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_bos
            regex_push_instr(prog, instr)
        RegexAstKind.anchor_eos:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_eos
            regex_push_instr(prog, instr)
        RegexAstKind.anchor_eos_nl:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_eos_nl
            regex_push_instr(prog, instr)
        RegexAstKind.word_boundary:
            var instr = zero[RegexInstr]
            instr.op = RegexOp.op_word_boundary
            regex_push_instr(prog, instr)
        RegexAstKind.concat_node:
            var index: ptr_uint = 0
            while index < node.child_count:
                let child = prog.child_ids.get(node.begin_child + index) else:
                    break
                regex_emit(prog, unsafe: read(child))
                index += 1
        RegexAstKind.alternate_node:
            if node.child_count == 0:
                pass
            else if node.child_count == 1:
                let child = prog.child_ids.get(node.begin_child) else:
                    return
                regex_emit(prog, unsafe: read(child))
            else:
                var jmp_positions = vec.Vec[int].create()
                var previous_split: ptr_uint = 0
                var has_previous = false
                var index: ptr_uint = 0
                while index < node.child_count:
                    let child = prog.child_ids.get(node.begin_child + index) else:
                        break
                    let child_id = unsafe: read(child)
                    if index + 1 == node.child_count:
                        if has_previous:
                            regex_set_instr_arg2(prog, previous_split, int<-prog.instrs.len())
                        regex_emit(prog, child_id)
                    else:
                        let split_index = prog.instrs.len()
                        var split_instr = zero[RegexInstr]
                        split_instr.op = RegexOp.op_split
                        split_instr.arg = int<-split_index + 1
                        regex_push_instr(prog, split_instr)
                        if has_previous:
                            regex_set_instr_arg2(prog, previous_split, int<-split_index)
                        previous_split = split_index
                        has_previous = true
                        regex_emit(prog, child_id)
                        let jmp_index = prog.instrs.len()
                        var jmp_instr = zero[RegexInstr]
                        jmp_instr.op = RegexOp.op_jmp
                        regex_push_instr(prog, jmp_instr)
                        jmp_positions.push(int<-jmp_index)
                    index += 1
                let end_pc = int<-prog.instrs.len()
                var ji: ptr_uint = 0
                while ji < jmp_positions.len():
                    let position_ptr = jmp_positions.get(ji) else:
                        break
                    let position_value = unsafe: read(position_ptr)
                    regex_set_instr_arg(prog, ptr_uint<-position_value, end_pc)
                    ji += 1
                jmp_positions.release()
        RegexAstKind.repeat_node:
            let child_ptr = prog.child_ids.get(node.begin_child) else:
                prog.ok = false
                return
            let child_id = unsafe: read(child_ptr)
            var mandatory = 0
            while mandatory < node.min_count:
                regex_emit(prog, child_id)
                mandatory += 1
            if node.max_count < 0:
                let split_index = prog.instrs.len()
                var split_instr = zero[RegexInstr]
                split_instr.op = RegexOp.op_split
                regex_push_instr(prog, split_instr)
                let body_start = int<-prog.instrs.len()
                regex_emit(prog, child_id)
                var jmp_instr = zero[RegexInstr]
                jmp_instr.op = RegexOp.op_jmp
                jmp_instr.arg = int<-split_index
                regex_push_instr(prog, jmp_instr)
                let after = int<-prog.instrs.len()
                if node.lazy:
                    regex_set_instr_args(prog, split_index, after, body_start)
                else:
                    regex_set_instr_args(prog, split_index, body_start, after)
            else:
                var optional = node.max_count - node.min_count
                while optional > 0:
                    let split_index = prog.instrs.len()
                    var split_instr = zero[RegexInstr]
                    split_instr.op = RegexOp.op_split
                    regex_push_instr(prog, split_instr)
                    let body_start = int<-prog.instrs.len()
                    regex_emit(prog, child_id)
                    let after = int<-prog.instrs.len()
                    if node.lazy:
                        regex_set_instr_args(prog, split_index, after, body_start)
                    else:
                        regex_set_instr_args(prog, split_index, body_start, after)
                    optional -= 1
        RegexAstKind.look_node:
            let look_index = prog.instrs.len()
            var look_instr = zero[RegexInstr]
            if node.positive:
                look_instr.op = RegexOp.op_look_pos
            else:
                look_instr.op = RegexOp.op_look_neg
            regex_push_instr(prog, look_instr)
            let child_start = int<-prog.instrs.len()
            let child_ptr = prog.child_ids.get(node.begin_child) else:
                prog.ok = false
                return
            regex_emit(prog, unsafe: read(child_ptr))
            var match_instr = zero[RegexInstr]
            match_instr.op = RegexOp.op_match
            regex_push_instr(prog, match_instr)
            let after = int<-prog.instrs.len()
            regex_set_instr_args(prog, look_index, child_start, after)
        _:
            prog.ok = false


function regex_compile(prog: ref[RegexProgram], pattern: str) -> bool:
    prog.pattern = pattern
    prog.pos = 0
    prog.ok = true
    let root = regex_parse_alt(prog)
    if prog.ok and prog.pos != pattern.len:
        prog.ok = false
    if not prog.ok:
        return false
    regex_emit(prog, root)
    if not prog.ok:
        return false
    var finish = zero[RegexInstr]
    finish.op = RegexOp.op_match
    regex_push_instr(prog, finish)
    return true


function regex_class_matches(prog: ref[RegexProgram], class_index: ptr_uint, byte_value: ubyte) -> bool:
    let class_pointer = prog.classes.get(class_index) else:
        return false
    let cls = unsafe: read(class_pointer)
    let index = ptr_uint<-byte_value
    var bit = false
    if index < 64:
        bit = (cls.m0 & (ulong<-1 << ulong<-index)) != 0
    else if index < 128:
        bit = (cls.m1 & (ulong<-1 << ulong<-index)) != 0
    else if index < 192:
        bit = (cls.m2 & (ulong<-1 << ulong<-index)) != 0
    else:
        bit = (cls.m3 & (ulong<-1 << ulong<-index)) != 0
    if cls.negated:
        return not bit
    return bit


function regex_exec(prog: ref[RegexProgram], start_pc: int, subject: str, start_pos: ptr_uint) -> Option[ptr_uint]:
    var pc = start_pc
    var pos = start_pos
    while true:
        let instr_ptr = prog.instrs.get(ptr_uint<-pc) else:
            return Option[ptr_uint].none
        let instr = unsafe: read(instr_ptr)
        match instr.op:
            RegexOp.op_char:
                if pos < subject.len and subject.byte_at(pos) == instr.byte_value:
                    pos += 1
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_any:
                if pos < subject.len and subject.byte_at(pos) != 10:
                    pos += 1
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_class:
                if pos < subject.len and regex_class_matches(prog, instr.class_index, subject.byte_at(pos)):
                    pos += 1
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_split:
                match regex_exec(prog, instr.arg, subject, pos):
                    Option.some as end_pos:
                        return Option[ptr_uint].some(value = end_pos.value)
                    Option.none:
                        pass
                pc = instr.arg2
                continue
            RegexOp.op_jmp:
                pc = instr.arg
                continue
            RegexOp.op_match:
                return Option[ptr_uint].some(value = pos)
            RegexOp.op_bol:
                if pos == 0 or subject.byte_at(pos - 1) == 10:
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_eol:
                if pos == subject.len or subject.byte_at(pos) == 10:
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_bos:
                if pos == 0:
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_eos:
                if pos == subject.len:
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_eos_nl:
                if pos == subject.len or (pos + 1 == subject.len and subject.byte_at(pos) == 10):
                    pc += 1
                    continue
                return Option[ptr_uint].none
            RegexOp.op_word_boundary:
                if pos == 0:
                    if not regex_is_word(subject.byte_at(0)):
                        return Option[ptr_uint].none
                else if pos == subject.len:
                    if not regex_is_word(subject.byte_at(pos - 1)):
                        return Option[ptr_uint].none
                else:
                    let before = regex_is_word(subject.byte_at(pos - 1))
                    let after = regex_is_word(subject.byte_at(pos))
                    if before == after:
                        return Option[ptr_uint].none
                pc += 1
                continue
            RegexOp.op_look_pos:
                match regex_exec(prog, instr.arg, subject, pos):
                    Option.some:
                        pc = instr.arg2
                        continue
                    Option.none:
                        return Option[ptr_uint].none
            RegexOp.op_look_neg:
                match regex_exec(prog, instr.arg, subject, pos):
                    Option.some:
                        return Option[ptr_uint].none
                    Option.none:
                        pc = instr.arg2
                        continue
            _:
                return Option[ptr_uint].none
    return Option[ptr_uint].none


function regex_matches(prog: ref[RegexProgram], subject: str) -> bool:
    var start: ptr_uint = 0
    while start <= subject.len:
        match regex_exec(prog, 0, subject, start):
            Option.some:
                return true
            Option.none:
                pass
        start += 1
    return false

# ── case data ───────────────────────────────────────────────────────────────


struct CaseSpec:
    name: string.String
    argv: vec.Vec[string.String]
    cwd: string.String
    isolate: bool
    ignore_rc: bool


function release_cases(cases: ref[vec.Vec[CaseSpec]]) -> void:
    var index: ptr_uint = 0
    while index < cases.len():
        let item = cases.get(index) else:
            break
        unsafe:
            var spec = read(item)
            spec.name.release()
            spec.cwd.release()
            common_mod.release_arg_strings(ref_of(spec.argv))
        index += 1
    cases.release()


function remove_tree_if_present(path: str) -> void:
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function create_directories_required(path: str) -> void:
    match fs.create_directories(path):
        Result.failure as failure:
            var error = failure.error
            var message = common_mod.build_message(array[str, 3](
                "error: cannot create directory ", path, f": #{error.message.as_str()}"
            ))
            error.release()
            common_mod.die(1, message.as_str())
        Result.success:
            pass


function materialize_fixtures(data_object: ptr[json.Object], fixroot: str) -> void:
    let fixtures = common_mod.json_require_array(data_object, "fixtures")
    remove_tree_if_present(fixroot)
    create_directories_required(fixroot)
    var index: ptr_uint = 0
    while index < unsafe: read(fixtures).len():
        let entry = common_mod.json_array_object(fixtures, index) else:
            common_mod.die(1, "error: malformed golden_cli fixture data")
            return
        var relative = common_mod.json_require_string(entry, "path")
        var content = common_mod.json_require_string(entry, "content")
        var path = path_ops.join(fixroot, relative.as_str())
        let parent = path_ops.dirname(path.as_str())
        if parent.len > 0 and not fs.is_directory(parent):
            create_directories_required(parent)
        common_mod.write_text_required(path.as_str(), content.as_str())
        path.release()
        relative.release()
        content.release()
        index += 1


function build_cases(
    data_object: ptr[json.Object],
    fixroot: str,
    filter_active: bool,
    filter_program: ref[RegexProgram],
) -> vec.Vec[CaseSpec]:
    var cases = vec.Vec[CaseSpec].create()
    let raw_cases = common_mod.json_require_array(data_object, "cases")
    var index: ptr_uint = 0
    while index < unsafe: read(raw_cases).len():
        let entry = common_mod.json_array_object(raw_cases, index) else:
            common_mod.die(1, "error: malformed golden_cli case data")
            return cases
        var name = common_mod.json_require_string(entry, "name")
        var selected = true
        if filter_active:
            selected = regex_matches(ref_of(filter_program), name.as_str())
        if not selected:
            name.release()
            index += 1
            continue
        let raw_argv = common_mod.json_require_array(entry, "argv")
        var argv = vec.Vec[string.String].create()
        var ai: ptr_uint = 0
        while ai < unsafe: read(raw_argv).len():
            match common_mod.json_array_string(raw_argv, ai):
                Option.some as token:
                    if token.value == "$FIXROOT":
                        argv.push(string.String.from_str(fixroot))
                    else:
                        argv.push(string.String.from_str(token.value))
                Option.none:
                    common_mod.die(1, "error: malformed golden_cli argv data")
            ai += 1
        var cwd_rel = common_mod.json_require_string(entry, "cwd")
        var cwd = string.String.from_str(fixroot)
        if cwd_rel.len() > 0:
            cwd.release()
            cwd = path_ops.join(fixroot, cwd_rel.as_str())
        cwd_rel.release()
        var isolate = false
        match common_mod.json_bool_field(entry, "isolate"):
            Option.some as value:
                isolate = value.value
            Option.none:
                pass
        var ignore_rc = false
        match common_mod.json_bool_field(entry, "ignore_rc"):
            Option.some as value:
                ignore_rc = value.value
            Option.none:
                pass
        cases.push(CaseSpec(
            name = name,
            argv = argv,
            cwd = cwd,
            isolate = isolate,
            ignore_rc = ignore_rc,
        ))
        index += 1
    return cases

# ── normalization ───────────────────────────────────────────────────────────

function ruby_is_space(byte_value: ubyte) -> bool:
    return regex_is_space(byte_value)


function tmpc_char(byte_value: ubyte) -> bool:
    return (byte_value >= 48 and byte_value <= 57) or (byte_value >= 65 and byte_value <= 90) or (byte_value >= 97 and byte_value <= 122) or byte_value == 95 or byte_value == 46


function tmp_char(byte_value: ubyte) -> bool:
    return tmpc_char(byte_value) or byte_value == 45


function replace_tmp_c_pattern(value: str) -> string.String:
    let prefix = "/tmp/mtc_build_"
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < value.len:
        let remaining = value.slice(index, value.len - index)
        let found_opt = remaining.find_substring(prefix)
        let found = found_opt else:
            result.append(remaining)
            break
        let position = index + found
        result.append(value.slice(index, position - index))
        let run_start = position + prefix.len
        var run_end = run_start
        while run_end < value.len and tmpc_char(value.byte_at(run_end)):
            run_end += 1
        let run_len = run_end - run_start
        var match_end: ptr_uint = 0
        var has_match = false
        if run_len >= 3:
            var cursor = run_len
            while cursor >= 2:
                if value.byte_at(run_start + cursor - 2) == 46 and value.byte_at(run_start + cursor - 1) == 99:
                    if cursor - 2 >= 1:
                        match_end = run_start + cursor
                        has_match = true
                        break
                cursor -= 1
        if has_match:
            result.append("<TMPC>")
            index = match_end
        else:
            result.push_byte(value.byte_at(position))
            index = position + 1
    return result


function replace_tmp_pattern(value: str) -> string.String:
    let prefix = "/tmp/"
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < value.len:
        let remaining = value.slice(index, value.len - index)
        let found_opt = remaining.find_substring(prefix)
        let found = found_opt else:
            result.append(remaining)
            break
        let position = index + found
        result.append(value.slice(index, position - index))
        let run_start = position + prefix.len
        var run_end = run_start
        while run_end < value.len and tmp_char(value.byte_at(run_end)):
            run_end += 1
        let run = value.slice(run_start, run_end - run_start)
        if run.contains_substring("mtc"):
            result.append("<TMP>")
            index = run_end
        else:
            result.push_byte(value.byte_at(position))
            index = position + 1
    return result


function replace_runner_pattern(value: str) -> string.String:
    let marker = "__mt_test_runner_"
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if ruby_is_space(byte_value):
            result.push_byte(byte_value)
            index += 1
            continue
        var token_end = index
        while token_end < value.len and not ruby_is_space(value.byte_at(token_end)):
            token_end += 1
        let token = value.slice(index, token_end - index)
        var scan: ptr_uint = 0
        var found = false
        var found_marker: ptr_uint = 0
        while scan < token.len:
            let remaining = token.slice(scan, token.len - scan)
            let relative = remaining.find_substring(marker) else:
                break
            let marker_pos = scan + relative
            let after = marker_pos + marker.len
            if after < token.len and regex_is_digit(token.byte_at(after)):
                found = true
                found_marker = after
            scan = marker_pos + 1
        if found:
            var digit_end = index + found_marker
            while digit_end < token_end and regex_is_digit(value.byte_at(digit_end)):
                digit_end += 1
            result.append("<RUNNER>")
            result.append(value.slice(digit_end, token_end - digit_end))
        else:
            result.append(token)
        index = token_end
    return result


function starts_with_digits_at(value: str, position: ptr_uint) -> ptr_uint:
    var cursor = position
    while cursor < value.len and regex_is_digit(value.byte_at(cursor)):
        cursor += 1
    return cursor


function transform_cache_counts(line: str) -> Option[string.String]:
    if not line.starts_with("cache"):
        return Option[string.String].none
    if line.len <= 5:
        return Option[string.String].none
    if not ruby_is_space(line.byte_at(5)):
        return Option[string.String].none
    var cursor: ptr_uint = 6
    while cursor < line.len and ruby_is_space(line.byte_at(cursor)):
        cursor += 1
    let group_end = cursor
    let first_digits_end = starts_with_digits_at(line, cursor)
    if first_digits_end == cursor:
        return Option[string.String].none
    let programs_phrase = " programs, "
    if not line.starts_with_at(first_digits_end, programs_phrase):
        return Option[string.String].none
    cursor = first_digits_end + programs_phrase.len
    let second_digits_end = starts_with_digits_at(line, cursor)
    if second_digits_end == cursor:
        return Option[string.String].none
    let binaries_phrase = " binaries"
    if not line.starts_with_at(second_digits_end, binaries_phrase):
        return Option[string.String].none
    cursor = second_digits_end + binaries_phrase.len
    if line.starts_with_at(cursor, ", "):
        let third_digits_end = starts_with_digits_at(line, cursor + 2)
        if third_digits_end > cursor + 2 and line.starts_with_at(third_digits_end, " objects"):
            cursor = third_digits_end + 8
    var result = string.String.create()
    result.append(line.slice(0, group_end))
    result.append("<N> programs, <N> binaries, <N> objects")
    result.append(line.slice(cursor, line.len - cursor))
    return Option[string.String].some(value = result)


function transform_cache_size(line: str) -> Option[string.String]:
    if not line.starts_with("cache"):
        return Option[string.String].none
    if line.len <= 5 or not ruby_is_space(line.byte_at(5)):
        return Option[string.String].none
    var cursor: ptr_uint = 6
    while cursor < line.len and ruby_is_space(line.byte_at(cursor)):
        cursor += 1
    let literal = "<N> programs, <N> binaries, <N> objects"
    if not line.starts_with_at(cursor, literal):
        return Option[string.String].none
    cursor += literal.len
    let whitespace_start = cursor
    while cursor < line.len and ruby_is_space(line.byte_at(cursor)):
        cursor += 1
    if cursor == whitespace_start:
        return Option[string.String].none
    if cursor >= line.len or line.byte_at(cursor) != 40:
        return Option[string.String].none
    if line.len == 0 or line.byte_at(line.len - 1) != 41:
        return Option[string.String].none
    if line.len <= cursor + 1:
        return Option[string.String].none
    var close_check = cursor + 1
    while close_check + 1 < line.len:
        if line.byte_at(close_check) == 41:
            return Option[string.String].none
        close_check += 1
    var result = string.String.create()
    result.append(line.slice(0, whitespace_start))
    result.append(" (<SIZE>)")
    return Option[string.String].some(value = result)


function transform_pcre2_line(line: str) -> Option[string.String]:
    var matched = false
    if line.starts_with("ok binding/pcre2: "):
        matched = true
    else if line.starts_with("fail binding/pcre2: "):
        matched = true
    if not matched:
        return Option[string.String].none
    return Option[string.String].some(value = string.String.from_str("binding/pcre2: <BUILD>"))


function transform_timing_line(line: str) -> Option[string.String]:
    var cursor: ptr_uint = 0
    while cursor < line.len and ruby_is_space(line.byte_at(cursor)):
        cursor += 1
    if cursor == 0 or cursor >= line.len:
        return Option[string.String].none
    let word_start = cursor
    while cursor < line.len and not ruby_is_space(line.byte_at(cursor)):
        cursor += 1
    if cursor == word_start:
        return Option[string.String].none
    if cursor >= line.len or line.byte_at(cursor - 1) != 58 or line.byte_at(cursor) != 32:
        return Option[string.String].none
    let prefix_end = cursor + 1
    var number_end = prefix_end
    while number_end < line.len and (regex_is_digit(line.byte_at(number_end)) or line.byte_at(number_end) == 46):
        number_end += 1
    if number_end == prefix_end:
        return Option[string.String].none
    if not line.starts_with_at(number_end, "ms"):
        return Option[string.String].none
    var after = number_end + 2
    var matched = false
    if after == line.len:
        matched = true
    else:
        let spaces_start = after
        while after < line.len and ruby_is_space(line.byte_at(after)):
            after += 1
        if (
            after > spaces_start
            and after < line.len
            and line.byte_at(after) == 40
            and line.len - 1 > after
            and line.byte_at(line.len - 1) == 41
        ):
            matched = true
    if not matched:
        return Option[string.String].none
    var result = string.String.create()
    result.append(line.slice(0, prefix_end))
    result.append("<MS>")
    return Option[string.String].some(value = result)


function transform_total_line(line: str) -> Option[string.String]:
    if not line.starts_with("Total: "):
        return Option[string.String].none
    var cursor: ptr_uint = 7
    let digits_start = cursor
    while cursor < line.len and (regex_is_digit(line.byte_at(cursor)) or line.byte_at(cursor) == 46):
        cursor += 1
    if cursor == digits_start:
        return Option[string.String].none
    if not line.starts_with_at(cursor, "ms") or cursor + 2 != line.len:
        return Option[string.String].none
    return Option[string.String].some(value = string.String.from_str("Total: <MS>"))


function transform_obj_binding_line(line: str) -> Option[string.String]:
    var cursor: ptr_uint = 0
    while cursor < line.len and ruby_is_space(line.byte_at(cursor)):
        cursor += 1
    if cursor == 0:
        return Option[string.String].none
    if not line.starts_with_at(cursor, "obj "):
        return Option[string.String].none
    let prefix_end = cursor + 4
    let digits_end = starts_with_digits_at(line, prefix_end)
    if digits_end == prefix_end:
        return Option[string.String].none
    let suffix = " → binding_id: "
    if not line.starts_with_at(digits_end, suffix):
        return Option[string.String].none
    let id_start = digits_end + suffix.len
    let id_end = starts_with_digits_at(line, id_start)
    if id_end == id_start or id_end != line.len:
        return Option[string.String].none
    var result = string.String.create()
    result.append(line.slice(0, prefix_end))
    result.append("<NODE>")
    result.append(line.slice(digits_end, line.len - digits_end))
    return Option[string.String].some(value = result)


function transform_built_cached_line(line: str) -> Option[string.String]:
    if line.starts_with("built ") and line.ends_with("[cached]"):
        return Option[string.String].some(value = string.String.from_str("built <TARGET> [cached]"))
    return Option[string.String].none


function transform_split_line(line: str) -> Option[string.String]:
    if not line.starts_with("split: "):
        return Option[string.String].none
    var cursor: ptr_uint = 7
    let first_end = starts_with_digits_at(line, cursor)
    if first_end == cursor:
        return Option[string.String].none
    let reused_phrase = " object(s) reused, "
    if not line.starts_with_at(first_end, reused_phrase):
        return Option[string.String].none
    cursor = first_end + reused_phrase.len
    let second_end = starts_with_digits_at(line, cursor)
    if second_end == cursor:
        return Option[string.String].none
    let compiled_phrase = " compiled"
    if not line.starts_with_at(second_end, compiled_phrase):
        return Option[string.String].none
    if second_end + compiled_phrase.len != line.len:
        return Option[string.String].none
    return Option[string.String].some(value = string.String.from_str("split: <SPLIT>"))


function apply_optional_transform(
    current: ref[string.String],
    transformed: Option[string.String],
) -> void:
    match transformed:
        Option.some as value:
            var old = unsafe: read(current)
            old.release()
            unsafe: read(current) = value.value
        Option.none:
            pass


function apply_normalize_line_rules(line: str) -> string.String:
    var current = string.String.from_str(line)
    apply_optional_transform(ref_of(current), transform_built_cached_line(current.as_str()))
    apply_optional_transform(ref_of(current), transform_split_line(current.as_str()))
    # `^\[cached\]\n` removal is handled by the caller.
    apply_optional_transform(ref_of(current), transform_cache_counts(current.as_str()))
    apply_optional_transform(ref_of(current), transform_cache_size(current.as_str()))
    apply_optional_transform(ref_of(current), transform_pcre2_line(current.as_str()))
    apply_optional_transform(ref_of(current), transform_timing_line(current.as_str()))
    apply_optional_transform(ref_of(current), transform_total_line(current.as_str()))
    apply_optional_transform(ref_of(current), transform_obj_binding_line(current.as_str()))
    return current


function normalize_lines(value: str) -> string.String:
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < value.len:
        let newline_opt = value.slice(index, value.len - index).find_byte(10)
        let newline = newline_opt else:
            let line = value.slice(index, value.len - index)
            var transformed = apply_normalize_line_rules(line)
            result.append(transformed.as_str())
            transformed.release()
            break
        if newline == 0:
            var transformed = apply_normalize_line_rules("")
            result.append(transformed.as_str())
            transformed.release()
            result.push_byte(10)
            index += 1
            continue
        let line = value.slice(index, newline)
        var transformed = apply_normalize_line_rules(line)
        let exact_cached = line.equal("[cached]")
        if exact_cached:
            # Ruby's `^\[cached\]\n` removes the line and its newline.
            transformed.release()
        else:
            result.append(transformed.as_str())
            transformed.release()
            result.push_byte(10)
        index += newline + 1
    return result


function normalize_text(
    raw: str,
    fixroot: str,
    root: str,
    self_bin: str,
) -> string.String:
    var current = string.String.from_str(raw)
    var next = common_mod.replace_all_text(current.as_str(), fixroot, "<FIXTURE>")
    current.release()
    current = next
    next = common_mod.replace_all_text(current.as_str(), root, "<ROOT>")
    current.release()
    current = next
    next = common_mod.replace_all_text(current.as_str(), self_bin, "<SELF>")
    current.release()
    current = next
    next = replace_tmp_c_pattern(current.as_str())
    current.release()
    current = next
    next = replace_tmp_pattern(current.as_str())
    current.release()
    current = next
    next = replace_runner_pattern(current.as_str())
    current.release()
    current = next
    next = normalize_lines(current.as_str())
    current.release()
    return next


function collapse_built_stdout(value: str) -> string.String:
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < value.len:
        let newline_opt = value.slice(index, value.len - index).find_byte(10)
        let newline = newline_opt else:
            let line = value.slice(index, value.len - index)
            if line.starts_with("built "):
                result.append("built <TARGET>")
            else:
                result.append(line)
            break
        let line = value.slice(index, newline)
        if line.starts_with("built "):
            result.append("built <TARGET>")
        else:
            result.append(line)
        result.push_byte(10)
        index += newline + 1
    return result

# ── process capture and isolate snapshots ───────────────────────────────────

function copy_dir_contents(source: str, target: str) -> void:
    match fs.list_entries(source):
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.some as name:
                        var child_source = path_ops.join(source, name.value)
                        var child_target = path_ops.join(target, name.value)
                        match fs.copy_entry(child_source.as_str(), child_target.as_str()):
                            Result.failure as failure:
                                var error = failure.error
                                var message = common_mod.build_message(array[str, 3](
                                    "error: cannot copy ", child_source.as_str(), f": #{error.message.as_str()}"
                                ))
                                error.release()
                                child_source.release()
                                child_target.release()
                                common_mod.die(1, message.as_str())
                            Result.success:
                                pass
                        child_source.release()
                        child_target.release()
                    Option.none:
                        pass
                index += 1
        Result.failure as failure:
            var error = failure.error
            var message = common_mod.build_message(array[str, 3](
                "error: cannot list ", source, f": #{error.message.as_str()}"
            ))
            error.release()
            common_mod.die(1, message.as_str())


function snapshot_dir(path: str) -> string.String:
    match fs.create_temporary_directory_in_system_temp("golden-cli-case-"):
        Result.failure as failure:
            var error = failure.error
            var message = common_mod.build_message(array[str, 3](
                "error: cannot create snapshot: ", error.message.as_str(), ""
            ))
            error.release()
            common_mod.die(1, message.as_str())
            return string.String.create()
        Result.success as payload:
            var backup = payload.value
            copy_dir_contents(path, backup.as_str())
            return backup


function restore_dir(path: str, backup: str) -> void:
    remove_tree_if_present(path)
    create_directories_required(path)
    copy_dir_contents(backup, path)


function capture_case(
    self_bin: str,
    spec: ptr[CaseSpec],
    cache_root: str,
) -> process_mod.CaptureResult:
    let case_value = unsafe: read(spec)
    var command = vec.Vec[str].create()
    command.push(self_bin)
    var index: ptr_uint = 0
    while index < case_value.argv.len():
        let item = case_value.argv.get(index) else:
            break
        command.push(unsafe: read(item).as_str())
        index += 1
    let env_entries = array[process_mod.EnvironmentEntry, 1](
        process_mod.EnvironmentEntry(name = "XDG_CACHE_HOME", value = cache_root),
    )
    var outcome = process_mod.capture_inheriting_env(
        command.as_span(),
        Option[str].some(value = case_value.cwd.as_str()),
        env_entries.as_span(),
    )
    command.release()
    match outcome:
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            var message = common_mod.build_message(array[str, 3](
                "error: command failed: ", error.message.as_str(), ""
            ))
            error.release()
            common_mod.die(1, message.as_str())
            return process_mod.CaptureResult(
                stdout = string.String.create(),
                stderr = string.String.create(),
                status = process_mod.ExitStatus(exit_code = -1, term_signal = 0),
            )

# ── JSON helpers ─────────────────────────────────────────────────────────────

function append_json_escaped(output: ref[string.String], value: str) -> void:
    output.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 34 or byte_value == 92:
            output.push_byte(92)
            output.push_byte(byte_value)
        else if byte_value == 8:
            output.append("\\b")
        else if byte_value == 9:
            output.append("\\t")
        else if byte_value == 10:
            output.append("\\n")
        else if byte_value == 12:
            output.append("\\f")
        else if byte_value == 13:
            output.append("\\r")
        else if byte_value < 32:
            output.append("\\u00")
            output.push_byte(json_hex_lower(byte_value >> 4))
            output.push_byte(json_hex_lower(byte_value & 15))
        else:
            output.push_byte(byte_value)
        index += 1
    output.push_byte(34)


function json_hex_lower(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value
    return 87 + value


function ruby_inspect_hex_upper(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value
    return 55 + value


function append_spaces(output: ref[string.String], count: ptr_uint) -> void:
    var index: ptr_uint = 0
    while index < count:
        output.push_byte(32)
        index += 1


function append_number_text(output: ref[string.String], value: double) -> void:
    if value >= -2147483648.0 and value <= 2147483647.0:
        let truncated = int<-value
        if double<-truncated == value:
            fmt.append_int(output, truncated)
            return
    fmt.append_double(output, value)


function append_ruby_pretty(output: ref[string.String], value: json.Value, indent: ptr_uint) -> void:
    match value.kind:
        json.ValueKind.null_:
            output.append("null")
        json.ValueKind.boolean:
            if value.boolean_value:
                output.append("true")
            else:
                output.append("false")
        json.ValueKind.number:
            append_number_text(output, value.number_value)
        json.ValueKind.string_:
            append_json_escaped(output, value.string_value.as_str())
        json.ValueKind.array_:
            let array = value.array_value else:
                output.append("[]")
                return
            let length = unsafe: read(array).len()
            if length == 0:
                output.append("[]")
                return
            output.append("[\n")
            var index: ptr_uint = 0
            while index < length:
                let item = unsafe: read(array).get(index) else:
                    break
                append_spaces(output, indent + 2)
                append_ruby_pretty(output, unsafe: read(item), indent + 2)
                if index + 1 < length:
                    output.append(",")
                output.append("\n")
                index += 1
            append_spaces(output, indent)
            output.append("]")
        json.ValueKind.object_:
            let object = value.object_value else:
                output.append("{}")
                return
            let length = unsafe: read(object).entries.len()
            if length == 0:
                output.append("{}")
                return
            output.append("{\n")
            var index: ptr_uint = 0
            while index < length:
                let entry = unsafe: read(object).entries.get(index) else:
                    break
                append_spaces(output, indent + 2)
                append_json_escaped(output, unsafe: read(entry).key.as_str())
                output.append(": ")
                append_ruby_pretty(output, unsafe: read(entry).value, indent + 2)
                if index + 1 < length:
                    output.append(",")
                output.append("\n")
                index += 1
            append_spaces(output, indent)
            output.append("}")


function render_ruby_pretty(value: json.Value) -> string.String:
    var output = string.String.create()
    append_ruby_pretty(ref_of(output), value, 0)
    return output


function append_ruby_inspect_string(output: ref[string.String], value: str) -> void:
    output.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 34:
            output.append("\\\"")
        else if byte_value == 92:
            output.append("\\\\")
        else if byte_value == 7:
            output.append("\\a")
        else if byte_value == 8:
            output.append("\\b")
        else if byte_value == 9:
            output.append("\\t")
        else if byte_value == 10:
            output.append("\\n")
        else if byte_value == 11:
            output.append("\\v")
        else if byte_value == 12:
            output.append("\\f")
        else if byte_value == 13:
            output.append("\\r")
        else if byte_value == 27:
            output.append("\\e")
        else if byte_value < 32:
            output.append("\\u00")
            output.push_byte(ruby_inspect_hex_upper(byte_value >> 4))
            output.push_byte(ruby_inspect_hex_upper(byte_value & 15))
        else:
            output.push_byte(byte_value)
        index += 1
    output.push_byte(34)


function append_ruby_inspect(output: ref[string.String], value: json.Value) -> void:
    match value.kind:
        json.ValueKind.null_:
            output.append("nil")
        json.ValueKind.boolean:
            if value.boolean_value:
                output.append("true")
            else:
                output.append("false")
        json.ValueKind.number:
            append_number_text(output, value.number_value)
        json.ValueKind.string_:
            append_ruby_inspect_string(output, value.string_value.as_str())
        json.ValueKind.array_:
            let array = value.array_value else:
                output.append("[]")
                return
            output.append("[")
            let length = unsafe: read(array).len()
            var index: ptr_uint = 0
            while index < length:
                if index > 0:
                    output.append(", ")
                let item = unsafe: read(array).get(index) else:
                    break
                append_ruby_inspect(output, unsafe: read(item))
                index += 1
            output.append("]")
        json.ValueKind.object_:
            let object = value.object_value else:
                output.append("{}")
                return
            output.append("{")
            let length = unsafe: read(object).entries.len()
            var index: ptr_uint = 0
            while index < length:
                if index > 0:
                    output.append(", ")
                let entry = unsafe: read(object).entries.get(index) else:
                    break
                append_ruby_inspect_string(output, unsafe: read(entry).key.as_str())
                output.append("=>")
                append_ruby_inspect(output, unsafe: read(entry).value)
                index += 1
            output.append("}")


function ruby_inspect_value(value: json.Value) -> string.String:
    var output = string.String.create()
    append_ruby_inspect(ref_of(output), value)
    return output


function string_list_contains(values: ref[vec.Vec[string.String]], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        unsafe:
            if read(item).as_str().equal(needle):
                return true
        index += 1
    return false


function collect_sorted_keys(
    expected: ptr[json.Object],
    actual: ptr[json.Object],
    filter_expected: bool,
) -> vec.Vec[string.String]:
    var keys = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    while index < unsafe: read(expected).entries.len():
        let entry = unsafe: read(expected).entries.get(index) else:
            break
        let key = unsafe: read(entry).key.as_str()
        if filter_expected and not unsafe: read(actual).contains(key):
            index += 1
            continue
        if not string_list_contains(ref_of(keys), key):
            keys.push(string.String.from_str(key))
        index += 1
    index = 0
    while index < unsafe: read(actual).entries.len():
        let entry = unsafe: read(actual).entries.get(index) else:
            break
        let key = unsafe: read(entry).key.as_str()
        if not string_list_contains(ref_of(keys), key):
            keys.push(string.String.from_str(key))
        index += 1
    keys.sort_by(proc(
        left: ptr[string.String],
        right: ptr[string.String],
    ) -> int: unsafe: read(left).as_str().compare(unsafe: read(right).as_str()))
    return keys


function add_diff_line(lines: ref[vec.Vec[string.String]], line: ref[string.String], limit: ptr_uint) -> void:
    var value = unsafe: read(line)
    if lines.len() >= limit:
        value.release()
        return
    lines.push(value)


function child_path_of(parent: str, key: str) -> string.String:
    var result = string.String.create()
    if parent.len > 0:
        result.append(parent)
        result.append(".")
    result.append(key)
    return result


function diff_value(
    expected: json.Value,
    actual: json.Value,
    path: str,
    lines: ref[vec.Vec[string.String]],
    limit: ptr_uint,
) -> void:
    if lines.len() >= limit:
        return
    if expected.kind == json.ValueKind.object_ and actual.kind == json.ValueKind.object_:
        let expected_object = expected.object_value else:
            return
        let actual_object = actual.object_value else:
            return
        diff_object_into(expected_object, actual_object, path, false, lines, limit)
        return
    if expected.kind == json.ValueKind.array_ and actual.kind == json.ValueKind.array_:
        let expected_array = expected.array_value else:
            return
        let actual_array = actual.array_value else:
            return
        let expected_len = unsafe: read(expected_array).len()
        let actual_len = unsafe: read(actual_array).len()
        if expected_len != actual_len:
            var line = string.String.create()
            if path.len == 0:
                line.append("<root>")
            else:
                line.append(path)
            line.append(": length ")
            var expected_text = common_mod.uint_string(expected_len)
            line.append(expected_text.as_str())
            expected_text.release()
            line.append(" != ")
            var actual_text = common_mod.uint_string(actual_len)
            line.append(actual_text.as_str())
            actual_text.release()
            add_diff_line(ref_of(lines), ref_of(line), limit)
        let count = if expected_len < actual_len: expected_len else: actual_len
        var index: ptr_uint = 0
        while index < count and lines.len() < limit:
            let expected_item = unsafe: read(expected_array).get(index) else:
                break
            let actual_item = unsafe: read(actual_array).get(index) else:
                break
            var child = string.String.create()
            child.append(path)
            child.append("[")
            var index_text = common_mod.uint_string(index)
            child.append(index_text.as_str())
            index_text.release()
            child.append("]")
            diff_value(unsafe: read(expected_item), unsafe: read(actual_item), child.as_str(), lines, limit)
            child.release()
            index += 1
        return
    if not common_mod.json_value_equal(expected, actual):
        var line = string.String.create()
        if path.len == 0:
            line.append("<root>")
        else:
            line.append(path)
        line.append(": expected ")
        var expected_text = ruby_inspect_value(expected)
        line.append(expected_text.as_str())
        expected_text.release()
        line.append(", got ")
        var actual_text = ruby_inspect_value(actual)
        line.append(actual_text.as_str())
        actual_text.release()
        add_diff_line(ref_of(lines), ref_of(line), limit)


function diff_object_into(
    expected: ptr[json.Object],
    actual: ptr[json.Object],
    path: str,
    filter_expected: bool,
    lines: ref[vec.Vec[string.String]],
    limit: ptr_uint,
) -> void:
    if lines.len() >= limit:
        return
    var keys = collect_sorted_keys(expected, actual, filter_expected)
    defer: release_key_list(ref_of(keys))
    var index: ptr_uint = 0
    while index < keys.len():
        if lines.len() >= limit:
            break
        let key = keys.get(index) else:
            break
        let key_str = unsafe: read(key).as_str()
        var child = child_path_of(path, key_str)
        let expected_ptr = unsafe: read(expected).get(key_str)
        let actual_ptr = unsafe: read(actual).get(key_str)
        if actual_ptr == null:
            var line = string.String.create()
            line.append(child.as_str())
            line.append(": missing")
            add_diff_line(ref_of(lines), ref_of(line), limit)
        else if expected_ptr == null:
            var line = string.String.create()
            line.append(child.as_str())
            line.append(": unexpected")
            add_diff_line(ref_of(lines), ref_of(line), limit)
        else:
            diff_value(unsafe: read(expected_ptr), unsafe: read(actual_ptr), child.as_str(), lines, limit)
        child.release()
        index += 1


function release_key_list(keys: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < keys.len():
        let item = keys.get(index) else:
            break
        var value = unsafe: read(item)
        value.release()
        index += 1
    keys.release()

# ── option helpers ──────────────────────────────────────────────────────────

function ruby_to_i(value: str) -> int:
    var index: ptr_uint = 0
    while index < value.len and ruby_is_space(value.byte_at(index)):
        index += 1
    var negative = false
    if index < value.len and (value.byte_at(index) == 45 or value.byte_at(index) == 43):
        negative = value.byte_at(index) == 45
        index += 1
    var result = 0
    while index < value.len and regex_is_digit(value.byte_at(index)):
        result = result * 10 + int<-value.byte_at(index) - 48
        index += 1
    if negative:
        return -result
    return result


function is_executable_file(path: str) -> bool:
    if not fs.is_file(path):
        return false
    match fs.metadata(path):
        Result.success as metadata:
            return (metadata.value.mode & 73) != 0
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function newest_source_mtime(root: str, out_seconds: ref[ptr_int], out_nanos: ref[ptr_int]) -> bool:
    var source_root = path_ops.join(root, "projects/mtc/src")
    defer: source_root.release()
    var found = false
    match fs.list_files_recursive(source_root.as_str()):
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.some as name:
                        if name.value.ends_with(".mt"):
                            match fs.metadata(name.value):
                                Result.success as metadata:
                                    let seconds = metadata.value.modified_seconds
                                    let nanos = metadata.value.modified_nanoseconds
                                    if (
                                        not found
                                        or seconds > read(out_seconds)
                                        or (seconds == read(out_seconds) and nanos > read(out_nanos))
                                    ):
                                        read(out_seconds) = seconds
                                        read(out_nanos) = nanos
                                        found = true
                                Result.failure as failure:
                                    var error = failure.error
                                    error.release()
                    Option.none:
                        pass
                index += 1
        Result.failure as failure:
            var error = failure.error
            error.release()
    return found


function warn_if_self_is_stale(root: str, self_path: str) -> void:
    var newest_seconds: ptr_int = 0
    var newest_nanos: ptr_int = 0
    if not newest_source_mtime(root, ref_of(newest_seconds), ref_of(newest_nanos)):
        return
    match fs.metadata(self_path):
        Result.success as metadata:
            let self_seconds = metadata.value.modified_seconds
            let self_nanos = metadata.value.modified_nanoseconds
            if self_seconds < newest_seconds or (self_seconds == newest_seconds and self_nanos < newest_nanos):
                var line = common_mod.build_message(array[str, 5](
                    "warning: ",
                    self_path,
                    " is older than the newest self-host source — rebuild it for an accurate replay.",
                    "",
                    "",
                ))
                io.print_err_line(line.as_str())
        Result.failure as failure:
            var error = failure.error
            error.release()

# ── main ────────────────────────────────────────────────────────────────────

public function run(args: span[str]) -> int:
    var self_arg = "build/stage2/mtc"
    var max_diffs = 25
    var quiet = false
    var filter_arg = ""
    var filter_active = false
    var record_arg = ""
    var record_active = false
    var expect_arg = ""
    var expect_active = false
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index < args.len:
                self_arg = unsafe: read(args.data + index)
                index += 1
            else:
                self_arg = "build/stage2/mtc"
        else if argument == "--max-diffs":
            if index < args.len:
                max_diffs = ruby_to_i(unsafe: read(args.data + index))
                index += 1
            else:
                max_diffs = 0
        else if argument == "-q" or argument == "--quiet":
            quiet = true
        else if argument == "-f" or argument == "--filter":
            if index < args.len:
                filter_arg = unsafe: read(args.data + index)
                filter_active = true
                index += 1
            else:
                filter_active = false
                filter_arg = ""
        else if argument == "--record":
            if index < args.len:
                record_arg = unsafe: read(args.data + index)
                record_active = true
                index += 1
            else:
                record_active = false
                record_arg = ""
        else if argument == "--expect":
            if index < args.len:
                expect_arg = unsafe: read(args.data + index)
                expect_active = true
                index += 1
            else:
                expect_active = false
                expect_arg = ""
        else if argument == "-h" or argument == "--help":
            io.print(HELP_TEXT)
            return 0
        else:
            var message = common_mod.build_message(array[str, 3]("unknown option: ", argument, ""))
            io.print_err_line(message.as_str())
            message.release()
            return 1

    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = common_mod.resolve_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not is_executable_file(self_path.as_str()):
        var line = common_mod.build_message(array[str, 3](
            "error: compiler not found or not executable: ", self_path.as_str(), ""
        ))
        io.print_err_line(line.as_str())
        line.release()
        io.print_err_line("       build it with tools/bootstrap.sh")
        return 1

    if record_active and expect_active:
        io.print_err_line("error: --record and --expect are mutually exclusive")
        return 1
    if not record_active and not expect_active:
        io.print_err_line("error: pass --expect FILE to replay the oracle or --record FILE to refresh it")
        return 1
    if record_active and filter_active:
        io.print_err_line("error: --record cannot be combined with --filter (it would truncate the fixture)")
        return 1

    warn_if_self_is_stale(root.as_str(), self_path.as_str())

    var filter_program = regex_program_create()
    if filter_active:
        if not regex_compile(ref_of(filter_program), filter_arg):
            regex_program_release(ref_of(filter_program))
            common_mod.die(1, "error: invalid --filter regular expression")
            return 1

    var data_path = path_ops.join(root.as_str(), "tools/mtc_tools/golden_cli_data.json")
    var data_root = common_mod.load_json_required(data_path.as_str())
    data_path.release()
    let data_object = data_root.object_value else:
        json.release_value(data_root)
        regex_program_release(ref_of(filter_program))
        common_mod.die(1, "error: golden_cli data is not an object")
        return 1

    var fixroot = path_ops.join(root.as_str(), "tmp/golden-cli/fixtures")
    defer: fixroot.release()
    materialize_fixtures(data_object, fixroot.as_str())
    var cases = build_cases(data_object, fixroot.as_str(), filter_active, ref_of(filter_program))
    json.release_value(data_root)
    regex_program_release(ref_of(filter_program))

    var tmp_root = path_ops.join(root.as_str(), "tmp/golden-cli")
    defer: tmp_root.release()
    var cache_root = path_ops.join(tmp_root.as_str(), "cache")
    defer: cache_root.release()
    remove_tree_if_present(cache_root.as_str())
    create_directories_required(cache_root.as_str())

    var actual_value = json.create_object_value()
    let actual_object = actual_value.object_value else:
        fatal(c"golden_cli missing actual object")
    var case_index: ptr_uint = 0
    while case_index < cases.len():
        let spec_ptr = cases.get(case_index) else:
            break
        let spec = unsafe: read(spec_ptr)
        var backup = string.String.create()
        if spec.isolate:
            backup.release()
            backup = snapshot_dir(spec.cwd.as_str())
        var capture = capture_case(self_path.as_str(), spec_ptr, cache_root.as_str())
        if spec.isolate:
            restore_dir(spec.cwd.as_str(), backup.as_str())
            remove_tree_if_present(backup.as_str())
        backup.release()

        var rc = int<-capture.status.exit_code
        if capture.status.term_signal != 0:
            rc = 128 + capture.status.term_signal
        if spec.ignore_rc:
            rc = 0
        var raw_stdout = capture.stdout.as_str()
        var raw_stderr = capture.stderr.as_str()
        var normalized_stdout = normalize_text(raw_stdout, fixroot.as_str(), root.as_str(), self_path.as_str())
        var collapsed_stdout = collapse_built_stdout(normalized_stdout.as_str())
        normalized_stdout.release()
        var normalized_stderr = normalize_text(raw_stderr, fixroot.as_str(), root.as_str(), self_path.as_str())
        capture.stdout.release()
        capture.stderr.release()

        var case_value = json.create_object_value()
        let case_object = case_value.object_value else:
            fatal(c"golden_cli missing case object")
        unsafe:
            read(case_object).set("stdout", json.string_from_str(collapsed_stdout.as_str()))
            read(case_object).set("stderr", json.string_from_str(normalized_stderr.as_str()))
            read(case_object).set("rc", json.number_value(double<-rc))
            read(actual_object).set(spec.name.as_str(), case_value)
        collapsed_stdout.release()
        normalized_stderr.release()
        case_index += 1

    if record_active:
        var record_path = common_mod.resolve_path(root.as_str(), record_arg)
        var payload = json.create_object_value()
        let payload_object = payload.object_value else:
            fatal(c"golden_cli missing payload object")
        unsafe:
            read(payload_object).set("format", json.number_value(1.0))
            read(payload_object).set("gate", json.string_from_str("golden_cli"))
            read(payload_object).set("data", actual_value)
        var rendered = render_ruby_pretty(payload)
        rendered.append("\n")
        common_mod.write_text_required(record_path.as_str(), rendered.as_str())
        rendered.release()
        json.release_value(payload)
        if not quiet:
            var line = common_mod.build_message(array[str, 6](
                "recorded ",
                common_mod.uint_string(cases.len()).as_str(),
                " case(s) -> ",
                record_path.as_str(),
                "",
                "",
            ))
            io.print_line(line.as_str())
            line.release()
        record_path.release()
        release_cases(ref_of(cases))
        return 0

    var cases_count = cases.len()
    var expect_path = common_mod.resolve_path(root.as_str(), expect_arg)
    var expected_root = common_mod.load_golden_root(expect_path.as_str(), "golden_cli")
    expect_path.release()
    let expected_root_object = expected_root.object_value else:
        json.release_value(expected_root)
        json.release_value(actual_value)
        release_cases(ref_of(cases))
        common_mod.die(1, "error: golden fixture is not an object")
        return 1
    let expected_object = common_mod.json_require_object(expected_root_object, "data")
    var expected_count: ptr_uint = 0
    if filter_active:
        var ei: ptr_uint = 0
        while ei < unsafe: read(expected_object).entries.len():
            let entry = unsafe: read(expected_object).entries.get(ei) else:
                break
            let key = unsafe: read(entry).key.as_str()
            if unsafe: read(actual_object).contains(key):
                expected_count += 1
            ei += 1
    else:
        expected_count = unsafe: read(expected_object).entries.len()

    var diff_lines = vec.Vec[string.String].create()
    diff_object_into(expected_object, actual_object, "", filter_active, ref_of(diff_lines), DIFF_LIMIT)

    var summary = common_mod.build_message(array[str, 8](
        "cases=",
        common_mod.uint_string(cases_count).as_str(),
        " golden=",
        common_mod.uint_string(expected_count).as_str(),
        " differ=",
        common_mod.uint_string(diff_lines.len()).as_str(),
        "",
    ))
    io.print_line(summary.as_str())
    summary.release()
    var di: ptr_uint = 0
    while di < diff_lines.len():
        if int<-di >= max_diffs:
            break
        let line = diff_lines.get(di) else:
            break
        var prefixed = common_mod.build_message(array[str, 3]("  ", unsafe: read(line).as_str(), ""))
        io.print_line(prefixed.as_str())
        prefixed.release()
        di += 1

    var status: int = if diff_lines.len() == 0: 0 else: 1
    var di2: ptr_uint = 0
    while di2 < diff_lines.len():
        let item = diff_lines.get(di2) else:
            break
        var value = unsafe: read(item)
        value.release()
        di2 += 1
    diff_lines.release()
    json.release_value(expected_root)
    json.release_value(actual_value)
    release_cases(ref_of(cases))
    return status
