import std.stdio as io


struct Pair:
    w: int
    h: ubyte


function accept(test: bool) -> bool:
    return test


function main() -> void:
    inline for f in fields_of (Pair):
        if accept(accept(f.type == int)):
            io.print_line("A")
        else:
            io.print_line("B")
