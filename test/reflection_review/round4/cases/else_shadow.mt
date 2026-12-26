import std.stdio as io


struct Model:
    width: int


function main() -> void:
    inline for f in fields_of (Model):
        let label = "before"
        if f.type == ubyte:
            io.print_line("then")
        else:
            let label = "inside"
            io.print_line(label)
        io.print_line(label)
