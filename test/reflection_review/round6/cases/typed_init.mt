import std.stdio as io


struct Pair:
    w: int
    h: ubyte


function report_bool(value: bool) -> void:
    if value:
        io.print_line("A")
    else:
        io.print_line("B")


function show(flag: bool) -> void:
    inline for f in fields_of (Pair):
        let expected: bool = f.type == int
        report_bool(expected)


function main() -> void:
    show(true)
    show(false)
