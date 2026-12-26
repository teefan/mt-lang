import std.stdio as io
import model as m
import other as o


struct Pair:
    first: m.Item
    second: o.Item
    count: int


function main() -> void:
    inline for f in fields_of (Pair):
        if f.type == m.Item:
            io.print_line("m")
        else:
            if f.type == o.Item:
                io.print_line("o")
            else:
                io.print_line("int")
