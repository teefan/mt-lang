import std.stdio as io


struct Model:
    width: int
    mark: ubyte


function main() -> void:
    let label = "before"
    inline for f in fields_of (Model):
        if f.type == int:
            let label = "inside"
            io.print_line(label)
        io.print_line(label)
