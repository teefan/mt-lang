import std.stdio as io


struct Pair:
    x: int


function show(b: bool) -> void:
    if b:
        io.print_line("yes")
    else:
        io.print_line("no")


function main() -> void:
    let int = 7
    show(int == 7)
    inline for f in fields_of (Pair):
        show(int == 7)
