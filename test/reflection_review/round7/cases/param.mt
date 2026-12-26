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


function check(Marker: int) -> void:
    show(Marker == 7)
    inline for f in fields_of (Pair):
        show(Marker == 7)


function main() -> void:
    check(7)
    check(8)
