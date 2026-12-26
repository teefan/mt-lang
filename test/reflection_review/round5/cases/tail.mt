import std.stdio as io

public attribute [field] doc(text: str)


struct Pair:
    @[doc("width")]
    w: int
    h: ubyte


function show(flag: bool) -> void:
    inline for f in fields_of (Pair):
        if flag:
            io.print_line("flag")
        else if f.type != int:
            io.print_line("plain")
        else:
            io.print_line(attribute_arg [str](attribute_of (f, doc), text))


function main() -> void:
    show(false)
    show(true)
