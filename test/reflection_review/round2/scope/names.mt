import std.stdio as io

public attribute [struct] tool(name: str)
public attribute [field] doc(text: str)

@[tool("draw")]
struct Draw:
    @[doc("width")]
    w: int


struct Brush:
    @[doc("size")]
    s: int


function main() -> void:
    inline for outer in fields_of (Draw):
        inline for inner in fields_of (Brush):
            io.print_line(outer.name)
            io.print_line(inner.name)
            io.print_line(attribute_arg [str](attribute_of (outer, doc), text))
            io.print_line(attribute_arg [str](attribute_of (inner, doc), text))
        when has_attribute (outer, doc):
            true:
                io.print_line("restored")
