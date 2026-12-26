import std.stdio as io


struct Model:
    width: int
    mark: ubyte


function show(flag: bool) -> void:
    inline for f in fields_of (Model):
        if flag:
            io.print_line("flag")
        else if f.name == "width":
            io.print_line("integer")
        else:
            io.print_line("other")


function main() -> void:
    show(false)
    show(true)
