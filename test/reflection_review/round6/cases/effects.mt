import std.stdio as io

public attribute [field] doc(text: str)


struct Pair:
    @[doc("width")]
    w: int
    h: ubyte


function tick(tag: str, value: bool) -> bool:
    io.print_line(tag)
    return value


function main() -> void:
    inline for f in fields_of (Pair):
        if (tick("test", true) and has_attribute (f, doc)) or (tick("fallback", false) and false):
            defer:
                io.print_line("done")
            io.print_line(attribute_arg [str](attribute_of (f, doc), text))
        else:
            io.print_line("plain")
        io.print_line("next")
