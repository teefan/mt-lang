import std.stdio as io


struct Pair:
    a: int
    b: int


function main() -> void:
    let expected = offset_of (Pair, a)
    inline for f in fields_of (Pair):
        if offset_of (Pair, a) == expected:
            io.print_line("a")
        else:
            io.print_line("b")
