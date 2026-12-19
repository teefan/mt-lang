import std.string as string
import std.str as text
import std.vec as vec

public struct Diag:
    code: string.String
    message: string.String
    line: int
    column: int


function is_digit(value: ubyte) -> bool:
    return value >= 48 and value <= 57


function parse_digits(value: str, start: ptr_uint, end: ptr_uint) -> Option[int]:
    if start >= end:
        return Option[int].none
    var index = start
    var result = 0
    while index < end:
        let byte_value = value.byte_at(index)
        if not is_digit(byte_value):
            return Option[int].none
        result = result * 10 + int<-byte_value - 48
        index += 1
    return Option[int].some(value = result)


function tail_line_column(value: str, start: ptr_uint, end: ptr_uint, out_line: ref[int], out_column: ref[int]) -> bool:
    if end <= start:
        return false
    var last_colon: ptr_uint = end
    var index = end
    while index > start:
        index -= 1
        if value.byte_at(index) == 58:
            last_colon = index
            break
    if last_colon >= end:
        return false
    var previous_colon: ptr_uint = last_colon
    index = last_colon
    while index > start:
        index -= 1
        if value.byte_at(index) == 58:
            previous_colon = index
            break
    if previous_colon >= last_colon:
        return false
    var line_number = 0
    index = previous_colon + 1
    while index < last_colon:
        let byte_value = value.byte_at(index)
        if not is_digit(byte_value):
            return false
        line_number = line_number * 10 + int<-byte_value - 48
        index += 1
    var column_number = 0
    index = last_colon + 1
    while index < end:
        let byte_value = value.byte_at(index)
        if not is_digit(byte_value):
            return false
        column_number = column_number * 10 + int<-byte_value - 48
        index += 1
    unsafe:
        read(out_line) = line_number
        read(out_column) = column_number
    return true


function normalize_message(message: str) -> string.String:
    let trimmed = message.trim_ascii_whitespace()
    var search_index: ptr_uint = 0
    while search_index < trimmed.len:
        let remaining = trimmed.slice(search_index, trimmed.len - search_index)
        let found = remaining.find_substring(" at ") else:
            break
        let at_position = search_index + found
        let suffix_start = at_position + 4
        let suffix = trimmed.slice(suffix_start, trimmed.len - suffix_start)
        var line_no: int = 0
        var col_no: int = 0
        if tail_line_column(suffix, 0, suffix.len, ref_of(line_no), ref_of(col_no)):
            let prefix = trimmed.slice(0, at_position)
            return string.String.from_str(prefix.trim_ascii_whitespace())
        search_index = at_position + 4
    return string.String.from_str(trimmed)


function parse_block_line(line: str) -> Option[Diag]:
    var prefix_len: ptr_uint = 0
    if line.starts_with("error["):
        prefix_len = 6
    else if line.starts_with("warning["):
        prefix_len = 8
    else if line.starts_with("hint["):
        prefix_len = 5
    else if line.starts_with("info["):
        prefix_len = 5
    else:
        return Option[Diag].none
    let bracket_end = line.find_byte(93) else:
        return Option[Diag].none
    if bracket_end <= prefix_len:
        return Option[Diag].none
    if bracket_end + 2 >= line.len or line.byte_at(bracket_end + 1) != 58 or line.byte_at(bracket_end + 2) != 32:
        return Option[Diag].none
    let code = line.slice(prefix_len, bracket_end - prefix_len)
    let rest_start = bracket_end + 3
    let rest = line.slice(rest_start, line.len - rest_start)
    let divider = rest.find_substring(" -- ") else:
        return Option[Diag].none
    let message = rest.slice(0, divider)
    let tail = rest.slice(divider + 4, rest.len - divider - 4)
    var line_no: int = 0
    var column_no: int = 0
    if not tail_line_column(tail, 0, tail.len, ref_of(line_no), ref_of(column_no)):
        return Option[Diag].none
    var normalized = normalize_message(message)
    return Option[Diag].some(value = Diag(
        code = string.String.from_str(code),
        message = normalized,
        line = line_no,
        column = column_no,
    ))


function valid_code_text(code: str) -> bool:
    if code.len == 0:
        return false
    var index: ptr_uint = 0
    while index < code.len:
        let byte_value = code.byte_at(index)
        let ok = (byte_value >= 97 and byte_value <= 122) or (byte_value >= 48 and byte_value <= 57) or byte_value == 45
        if not ok:
            return false
        index += 1
    return true


function find_substring_from(value: str, needle: str, start: ptr_uint) -> Option[ptr_uint]:
    if start > value.len:
        return Option[ptr_uint].none
    let slice = value.slice(start, value.len - start)
    let found = slice.find_substring(needle) else:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = start + found)


function parse_one_line(value: str) -> Option[Diag]:
    var search: ptr_uint = 0
    while search < value.len:
        let colon_space = find_substring_from(value, ": ", search) else:
            return Option[Diag].none
        let prefix = value.slice(0, colon_space)
        var last_colon: ptr_uint = colon_space
        var index = colon_space
        while index > 0:
            index -= 1
            if prefix.byte_at(index) == 58:
                last_colon = index
                break
        if last_colon < colon_space and last_colon > 0:
            var line_opt = parse_digits(prefix, last_colon + 1, colon_space)
            match line_opt:
                Option.some as line_value:
                    let after = value.slice(colon_space + 2, value.len - colon_space - 2)
                    let next_colon = after.find_substring(": ") else:
                        search = colon_space + 1
                        continue
                    let code = after.slice(0, next_colon)
                    if valid_code_text(code):
                        let message = after.slice(next_colon + 2, after.len - next_colon - 2)
                        var normalized = normalize_message(message)
                        return Option[Diag].some(value = Diag(
                            code = string.String.from_str(code),
                            message = normalized,
                            line = line_value.value,
                            column = 0,
                        ))
                Option.none:
                    pass
        search = colon_space + 1
    return Option[Diag].none


function parse_self_parse(value: str) -> Option[Diag]:
    let prefix = "parse error: L"
    if not value.starts_with(prefix):
        return Option[Diag].none
    var index: ptr_uint = prefix.len
    let line_start = index
    while index < value.len and is_digit(value.byte_at(index)):
        index += 1
    let line_opt = parse_digits(value, line_start, index)
    if index >= value.len or value.byte_at(index) != 58:
        return Option[Diag].none
    index += 1
    let column_start = index
    while index < value.len and is_digit(value.byte_at(index)):
        index += 1
    let column_opt = parse_digits(value, column_start, index)
    match line_opt:
        Option.some as line_value:
            match column_opt:
                Option.some as column_value:
                    let lexeme_marker = " lexeme='"
                    if not value.starts_with_at(index, lexeme_marker):
                        return Option[Diag].none
                    index += lexeme_marker.len
                    let kind_marker = "' kind="
                    let kind_pos = find_substring_from(value, kind_marker, index) else:
                        return Option[Diag].none
                    index = kind_pos + kind_marker.len
                    let kind_start = index
                    let separator = find_substring_from(value, ": ", index) else:
                        return Option[Diag].none
                    if separator <= kind_start:
                        return Option[Diag].none
                    let message = value.slice(separator + 2, value.len - separator - 2)
                    var normalized = normalize_message(message)
                    return Option[Diag].some(value = Diag(
                        code = string.String.from_str("parse/error"),
                        message = normalized,
                        line = line_value.value,
                        column = column_value.value,
                    ))
                Option.none:
                    pass
        Option.none:
            pass
    return Option[Diag].none


function parse_line_test(line: str, output: ref[vec.Vec[Diag]]) -> void:
    match parse_block_line(line):
        Option.some as block:
            output.push(block.value)
            return
        Option.none:
            pass
    match parse_one_line(line):
        Option.some as one_line:
            output.push(one_line.value)
            return
        Option.none:
            pass
    match parse_self_parse(line):
        Option.some as self_parse:
            output.push(self_parse.value)
            return
        Option.none:
            pass


function parse_text_lines(value: str, output: ref[vec.Vec[Diag]]) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= value.len:
        let at_end = index == value.len
        let newline = not at_end and value.byte_at(index) == 10
        if at_end or newline:
            if index > start or newline:
                var end = index
                if end > start and value.byte_at(end - 1) == 13:
                    end -= 1
                let line = value.slice(start, end - start)
                parse_line_test(line, output)
            if at_end:
                break
            start = index + 1
        index += 1


function compare_diags(left: Diag, right: Diag) -> int:
    let code_order = left.code.as_str().compare(right.code.as_str())
    if code_order != 0:
        return code_order
    let message_order = left.message.as_str().compare(right.message.as_str())
    if message_order != 0:
        return message_order
    if left.line != right.line:
        return if left.line < right.line: -1 else: 1
    if left.column != right.column:
        return if left.column < right.column: -1 else: 1
    return 0


function parse_check_text(value: str, output: ref[vec.Vec[Diag]]) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= value.len:
        let at_end = index == value.len
        let newline = not at_end and value.byte_at(index) == 10
        if at_end or newline:
            if index > start or newline:
                var end = index
                if end > start and value.byte_at(end - 1) == 13:
                    end -= 1
                let line = value.slice(start, end - start)
                match parse_check_line(line):
                    Option.some as parsed:
                        output.push(parsed.value)
                    Option.none:
                        pass
            if at_end:
                break
            start = index + 1
        index += 1


function parse_check_line(line: str) -> Option[Diag]:
    if not line.starts_with("error["):
        return Option[Diag].none
    let bracket_end = line.find_byte(93) else:
        return Option[Diag].none
    if bracket_end <= 6:
        return Option[Diag].none
    if bracket_end + 2 >= line.len or line.byte_at(bracket_end + 1) != 58 or line.byte_at(bracket_end + 2) != 32:
        return Option[Diag].none
    let code = line.slice(6, bracket_end - 6)
    let rest_start = bracket_end + 3
    let rest = line.slice(rest_start, line.len - rest_start)
    let divider = rest.find_substring(" -- ") else:
        return Option[Diag].none
    let message = rest.slice(0, divider)
    let tail = rest.slice(divider + 4, rest.len - divider - 4)
    var line_no: int = 0
    var column_no: int = 0
    if not tail_line_column(tail, 0, tail.len, ref_of(line_no), ref_of(column_no)):
        return Option[Diag].none
    return Option[Diag].some(value = Diag(
        code = string.String.from_str(code),
        message = string.String.from_str(message),
        line = line_no,
        column = column_no,
    ))


public function parse_check_errors(stdout: str, stderr: str) -> vec.Vec[Diag]:
    var output = vec.Vec[Diag].create()
    parse_check_text(stdout, ref_of(output))
    parse_check_text(stderr, ref_of(output))
    return output


public function parse_diagnostics(stdout: str, stderr: str) -> vec.Vec[Diag]:
    var output = vec.Vec[Diag].create()
    parse_text_lines(stderr, ref_of(output))
    parse_text_lines(stdout, ref_of(output))
    # Insertion sort keeps the tuple order deterministic without allocating a closure.
    var i: ptr_uint = 1
    while i < output.len():
        var j = i
        while j > 0:
            let left_ptr = output.get(j - 1) else:
                break
            let right_ptr = output.get(j) else:
                break
            if compare_diags(unsafe: read(left_ptr), unsafe: read(right_ptr)) <= 0:
                break
            output.swap(j - 1, j)
            j -= 1
        i += 1
    return output


public function release_diags(diags: ref[vec.Vec[Diag]]) -> void:
    var index: ptr_uint = 0
    while index < diags.len():
        let item = diags.get(index) else:
            break
        unsafe:
            var value = read(item)
            value.code.release()
            value.message.release()
        index += 1
    diags.release()
