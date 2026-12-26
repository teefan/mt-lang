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


function tick() -> bool:
    io.print_line("tick")
    return true

var Marker: int = 7


function main() -> void:
    show(Marker == 7)
    inline for f in fields_of (Pair):
        show(Marker == 7 and tick())
