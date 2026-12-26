import std.stdio as io


struct Pair:
    w: int
    h: ubyte


function main() -> void:
    inline for f in fields_of (Pair):
        let handle = f.type
        io.print_line("unreachable")
