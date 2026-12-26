import std.stdio as io


struct Pair:
    w: int
    h: ubyte


function report_bool(value: bool) -> void:
    if value:
        io.print_line("A")
    else:
        io.print_line("B")


function get_flag(value: bool) -> bool:
    io.print_line("flag")
    return value


function show(flag: bool) -> void:
    inline for f in fields_of (Pair):
        if (f.type == int) == get_flag(flag):
            report_bool(true)
        else:
            report_bool(false)


function main() -> void:
    show(true)
    show(false)
