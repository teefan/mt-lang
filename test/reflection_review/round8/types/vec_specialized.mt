import std.stdio as io

import std.vec as vec


struct Pair:
    first: vec.Vec[int]
    second: vec.Vec[ubyte]


function main() -> void:
    inline for f in fields_of (Pair):
        if f.type == vec.Vec[int]:
            io.print_line("int")
        else:
            io.print_line("other")
