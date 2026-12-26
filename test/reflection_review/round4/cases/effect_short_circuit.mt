import std.stdio as io
import std.fmt as fmt

var probe_count: int = 0


struct Model:
    width: int
    mark: ubyte


function probe(value: bool) -> bool:
    probe_count = probe_count + 1
    io.print_line("probe")
    return value


function show(flag: bool) -> void:
    inline for f in fields_of (Model):
        if probe(flag) or f.type == int:
            io.print_line("flag")
        else:
            io.print_line("other")


function main() -> void:
    show(false)
    show(true)
    io.print_line(fmt.to_string_int(probe_count).as_str())
