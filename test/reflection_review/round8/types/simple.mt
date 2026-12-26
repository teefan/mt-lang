import std.stdio as io


struct Box[T]:
    value: T


struct Pair:
    first: int
    second: Box[ubyte]


function main() -> void:
    inline for f in fields_of (Pair):
        when f.type == int:
            true:
                io.print_line("int")
            false:
                io.print_line("other")
