# Spec: docs/language-manual.md §8 Strings, C Strings, And Format Strings

function main() -> int:
    var buffer: str_buffer[16]
    buffer.assign("ab")
    buffer.append("cd")
    if buffer.len() != 4:
        return 1
    if buffer.as_str() != "abcd":
        return 2
    buffer.assign_format(f"x=#{7}")
    if buffer.as_str() != "x=7":
        return 3
    buffer.clear()
    if buffer.len() != 0:
        return 4
    return 0
