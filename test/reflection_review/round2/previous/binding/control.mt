import std.stdio as io

public attribute [struct] tool(name: str)
public attribute [field] doc(text: str)

@[tool("draw")]
struct Draw:
    @[doc("width")]
    w: int


function main() -> void:
    when has_attribute (Draw, tool):
        true:
            io.print_line("control")
    inline for f in fields_of (Draw):
        when has_attribute (Draw, tool):
            true:
                io.print_line("found draw")
        when has_attribute (f, doc):
            true:
                io.print_line("found width")
