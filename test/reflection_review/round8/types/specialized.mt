import std.stdio as io


struct Box[T]:
    value: T


struct Pair:
    first: Box[int]
    second: Box[ubyte]


function main() -> void:
    inline for f in fields_of (Pair):
        if f.type == Box[int]:
            io.print_line("int")
        else:
            io.print_line("other")
