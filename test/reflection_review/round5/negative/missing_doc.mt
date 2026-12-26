import std.stdio as io

public attribute [field] doc(text: str)


struct Pair:
    @[doc("width")]
    w: int
    h: ubyte


function main() -> void:
    inline for f in fields_of (Pair):
        io.print_line(attribute_arg [str](attribute_of (f, doc), text))
