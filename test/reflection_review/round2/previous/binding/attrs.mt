import std.stdio as io
public attribute [struct] tool(name: str)
@[tool("draw")]
struct Draw:
    x: int
@[tool("erase")]
struct Erase:
    x: int


function main() -> void:
    inline for a in attributes_of (Draw, tool):
        inline for b in attributes_of (Erase, tool):
            io.print_line(attribute_arg [str](a, name))
            io.print_line(attribute_arg [str](b, name))
