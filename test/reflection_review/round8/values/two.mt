import std.stdio as io


struct Pair:
    x: int


struct Marker:
    value: int


struct Another:
    value: int


function show(b: bool) -> void:
    if b:
        io.print_line("yes")
    else:
        io.print_line("no")


function tick() -> bool:
    io.print_line("tick")
    return true


function main() -> void:
    let Marker = 7
    let Another = 8
    show(Marker != Another)
    inline for f in fields_of (Pair):
        show(Marker != Another and tick())
