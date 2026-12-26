import std.stdio as io
import model as model
import decoy as ann


function main() -> void:
    inline for a in attributes_of (model.Draw):
        io.print_line(attribute_arg [str](a, name))
