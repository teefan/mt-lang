import std.stdio as io
import model as m


struct Item:
    x: int


struct Pair:
    first: Item
    second: m.Item


function main() -> void:
    inline for f in fields_of (Pair):
        when f.type == m.Item:
            true:
                io.print_line("imported")
            false:
                io.print_line("local")
