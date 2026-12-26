import std.stdio as io


struct Pair:
    x: int


struct Marker:
    value: int


function show(b: bool) -> void:
    if b:
        io.print_line("yes")
    else:
        io.print_line("no")


function main() -> void:
    let Marker = 7
    show(7 == Marker)
    inline for f in fields_of (Pair):
        show(7 == Marker)
