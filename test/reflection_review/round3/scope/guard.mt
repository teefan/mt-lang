import std.stdio as io

public attribute [struct] tool(name: str)
public attribute [field] doc(text: str)

@[tool("draw")]
struct Draw:
    @[doc("width")]
    w: int


struct Brush:
    @[doc("size")]
    s: ubyte


function main() -> void:
    inline for outer in fields_of (Draw):
        inline for inner in fields_of (Brush):
            if outer.type == int:
                io.print_line("outer int guard")
            if outer.type == ubyte:
                io.print_line("wrong")
            if size_of (outer.type) == size_of (int):
                io.print_line("outer int")
            if size_of (inner.type) == size_of (ubyte):
                io.print_line("inner byte")
            io.print_line(attribute_arg [str](attribute_of (outer, doc), text))
            io.print_line(attribute_arg [str](attribute_of (inner, doc), text))
        when has_attribute (outer, doc):
            true:
                io.print_line("restored")
