import std.stdio as io


struct Pair:
    w: int
    h: ubyte


function accept(value: bool) -> bool:
    return value


function report_bool(value: bool) -> void:
    if value:
        io.print_line("A")
    else:
        io.print_line("B")


function first() -> bool:
    inline for f in fields_of (Pair):
        return f.type == int
    return false


function main() -> void:
    report_bool(first())
