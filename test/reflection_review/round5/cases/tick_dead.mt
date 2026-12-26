import std.stdio as io

public attribute [field] doc(text: str)


struct Pair:
    @[doc("width")]
    w: int
    h: ubyte


function tick(flag: bool) -> bool:
    io.print_line("tick")
    return flag


function show(flag: bool) -> void:
    inline for f in fields_of (Pair):
        if tick(flag) and f.type == int:
            io.print_line(attribute_arg [str](attribute_of (f, doc), text))
        else:
            io.print_line("plain")


function main() -> void:
    show(false)
    show(true)
