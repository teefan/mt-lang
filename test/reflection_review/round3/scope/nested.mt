import std.stdio as io


struct Pair:
    a: int
    b: int


function main() -> void:
    inline for outer in fields_of (Pair):
        let expected = offset_of (Pair, outer)
        inline for inner in fields_of (Pair):
            if offset_of (Pair, outer) == expected:
                io.print_line("ok")
            else:
                io.print_line("wrong")
