import std.stdio as io


struct Model:
    width: int
    mark: ubyte


function main() -> void:
    inline for f in fields_of (Model):
        if f.type == int:
            io.print_line("integer")
        else:
            io.print_line("other")
