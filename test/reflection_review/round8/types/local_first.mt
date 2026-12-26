import std.stdio as io
import model as m


struct Item:
    x: int


struct Pair:
    first: Item
    second: m.Item


function main() -> void:
    inline for f in fields_of (Pair):
        if f.type == Item:
            io.print_line("local")
        else:
            io.print_line("imported")
