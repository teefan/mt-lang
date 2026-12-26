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
    show(Marker == 7)
    inline for f in fields_of (Pair):
        if Marker == 7:
            show(true)
        else:
            show(false)
