import std.stdio as io
import red as red
import blue as blue

@[red.tool("red")]
struct Draw:
    w: int


function main() -> void:
    when has_attribute (Draw, red.tool):
        true:
            io.print_line("red")
    when has_attribute (Draw, blue.tool):
        true:
            io.print_line("blue")
