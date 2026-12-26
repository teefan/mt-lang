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
        if flag == (f.type == int):
            report_bool(true)
        else:
            report_bool(false)


function main() -> void:
    show(true)
    show(false)
