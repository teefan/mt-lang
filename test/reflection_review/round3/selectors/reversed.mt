import std.stdio as io
import red as red
import blue as blue

@[blue.tool("blue")]
@[red.tool("red")]
struct Draw:
    w: int


function main() -> void:
    io.print_line(attribute_arg [str](attribute_of (Draw, tool), name))
