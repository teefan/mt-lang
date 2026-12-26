import std.stdio as io
import model as m
import other as o


struct Pair:
    first: m.Item
    second: o.Item
    count: int


function show[T]() -> void:
    inline for f in fields_of (Pair):
        when f.type == T:
            true:
                io.print_line(f.name)


function main() -> void:
    show[m.Item]()
    show[o.Item]()
    show[int]()
