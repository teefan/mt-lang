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


function show(flag: bool) -> void:
    inline for f in fields_of (Pair):
        let b = (f.type == int) == flag
        report_bool(b)


function main() -> void:
    show(true)
    show(false)
