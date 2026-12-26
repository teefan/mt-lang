import meta as meta
import std.stdio as io


public function show[T]() -> void:
    io.print_line(attribute_arg [str](attribute_of (T, meta.tool), name))
    inline for f in fields_of (T):
        when has_attribute (f, meta.doc):
            true:
                io.print_line(attribute_arg [str](attribute_of (f, meta.doc), text))
