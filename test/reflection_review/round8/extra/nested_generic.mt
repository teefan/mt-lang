import std.stdio as io


struct Box[T]:
    value: T


struct Wrap[T]:
    inner: T


struct Pair:
    first: Wrap[Box[int]]
    second: Wrap[Box[ubyte]]


function main() -> void:
    inline for f in fields_of (Pair):
        if f.type == Wrap[Box[int]]:
            io.print_line("int")
        else:
            io.print_line("other")
