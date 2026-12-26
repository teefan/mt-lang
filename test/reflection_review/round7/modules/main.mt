import std.stdio as io
import model as m


struct Pair:
    x: m.Item
    y: int


function main() -> void:
    inline for f in fields_of (Pair):
        if f.type == m.Item:
            io.print_line("item")
        else:
            io.print_line("int")
