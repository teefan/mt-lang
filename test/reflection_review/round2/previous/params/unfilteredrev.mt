import std.stdio as io
import right as r
import left as l


function main() -> void:
    inline for a in attributes_of (l.Box):
        io.print_line(attribute_arg [str](a, name))
    inline for b in attributes_of (r.Box):
        io.print_line(attribute_arg [str](b, name))
