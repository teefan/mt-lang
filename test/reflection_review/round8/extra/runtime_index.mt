import std.stdio as io


struct Pair:
    x: int


function show(b: bool) -> void:
    if b:
        io.print_line("yes")
    else:
        io.print_line("no")


function main() -> void:
    let values = array[int, 2](7, 8)
    show(values[0] == 7)
    inline for f in fields_of (Pair):
        show(f.type == int and values[0] == 7)
