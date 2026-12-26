import std.stdio as io


struct Model:
    width: int
    mark: ubyte


function main() -> void:
    inline for f in fields_of (Model):
        let label = "before"
        if f.name == "width":
            let label = "inside"
            io.print_line(label)
        io.print_line(label)
