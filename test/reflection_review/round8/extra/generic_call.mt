import std.stdio as io


struct Pair:
    x: int


function show(b: bool) -> void:
    if b:
        io.print_line("yes")
    else:
        io.print_line("no")


function identity[T](value: T) -> T:
    return value


function main() -> void:
    show(identity[int](7) == 7)
    inline for f in fields_of (Pair):
        show(f.type == int and identity[int](7) == 7)
