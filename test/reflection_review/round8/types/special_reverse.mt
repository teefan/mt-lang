import std.stdio as io


struct Box[T]:
    value: T


struct Pair:
    first: Box[int]
    second: Box[ubyte]


function main() -> void:
    inline for f in fields_of (Pair):
        when Box[int] == f.type:
            true:
                io.print_line("int")
            false:
                io.print_line("other")
