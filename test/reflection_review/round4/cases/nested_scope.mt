import std.stdio as io


struct Model:
    width: int


function main() -> void:
    inline for f in fields_of (Model):
        if f.type == int:
            let label = "outer"
            io.print_line(label)
            if true:
                let label = "inner"
                io.print_line(label)
            io.print_line(label)
