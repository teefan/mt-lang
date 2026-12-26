import std.stdio as io


struct Model:
    width: int


struct User:
    name: str


function main() -> void:
    let user = User(name = "Long")
    io.print_line(user.name)
    inline for f in fields_of (Model):
        io.print_line(user.name)
        io.print_line(f.name)
