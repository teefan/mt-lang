import std.stdio as io
import left as l
import right as r
public attribute [struct] tool(name: str)
public attribute [field] doc(text: str)


function main() -> void:
    io.print_line(attribute_arg [str](attribute_of (l.Box, tool), name))
    io.print_line(attribute_arg [str](attribute_of (r.Box, tool), name))
