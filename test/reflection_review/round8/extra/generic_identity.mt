import std.stdio as io
import gmodel as gm
import gother as go


struct Pair:
    first: gm.Box[int]
    second: go.Box[int]
    count: int


function main() -> void:
    inline for f in fields_of (Pair):
        if f.type == gm.Box[int]:
            io.print_line("m")
        else:
            if f.type == go.Box[int]:
                io.print_line("o")
            else:
                io.print_line("int")
