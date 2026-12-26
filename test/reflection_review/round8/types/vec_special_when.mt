import std.stdio as io

import std.vec as vec


struct Pair:
    first: vec.Vec[int]
    second: vec.Vec[ubyte]


function main() -> void:
    inline for f in fields_of (Pair):
        when f.type == vec.Vec[int]:
            true:
                io.print_line("int")
            false:
                io.print_line("other")
