import std.stdio as io


struct Model:
    width: int


function main() -> void:
    inline for f in fields_of (Model):
        if f.type == int:
            io.print_line("inside")
            defer:
                io.print_line("cleanup")
        io.print_line("after")
