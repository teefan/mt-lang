import std.stdio as io


struct Model:
    width: int


struct User:
    name: str


function main() -> void:
    let user = User(name = "Long")
    io.print_line(user.name)
    inline for f in fields_of (Model):
        if true:
            let f = User(name = "shadow")
            io.print_line(f.name)
        io.print_line(f.name)
