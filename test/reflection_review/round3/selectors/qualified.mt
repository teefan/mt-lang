import std.stdio as io
import red as red
import blue as blue

@[red.tool("red")]
@[blue.tool("blue")]
struct Draw:
    w: int


function main() -> void:
    io.print_line(attribute_arg [str](attribute_of (Draw, blue.tool), name))
