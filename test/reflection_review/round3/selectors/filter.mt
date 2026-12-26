import std.stdio as io
import red as red
import blue as blue

@[red.tool("red")]
struct Draw:
    w: int


function main() -> void:
    inline for a in attributes_of (Draw, red.tool):
        io.print_line(attribute_arg [str](a, name))
    inline for b in attributes_of (Draw, blue.tool):
        io.print_line("wrong")
