import std.stdio as io


struct Pair:
    w: int
    h: ubyte


function tick() -> bool:
    io.print_line("tick")
    return true


function accept(test: bool) -> bool:
    return test


function main() -> void:
    inline for f in fields_of (Pair):
        if accept(f.type == int):
            defer:
                io.print_line("cleanup A")
            io.print_line("A")
        else:
            defer:
                io.print_line("cleanup B")
            io.print_line("B")
        io.print_line("end")
