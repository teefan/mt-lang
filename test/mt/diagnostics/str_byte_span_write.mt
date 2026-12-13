# expect-error: cannot assign through a read-only const_span view
import std.str as text


function main() -> int:
    var bytes = text.as_byte_span("hello")
    bytes[0] = 65
    return int<-bytes.len
