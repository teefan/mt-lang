import std.stdio as io


struct Box[T]:
    value: T


function check[T]() -> void:
    when T == Box[int]:
        true:
            io.print_line("int")
        false:
            io.print_line("other")


function main() -> void:
    check[Box[int]]()
    check[Box[ubyte]]()
