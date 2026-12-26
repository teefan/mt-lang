import std.stdio as io


struct Model:
    width: int
    mark: ubyte


function main() -> void:
    if ubyte<-257 == ubyte<-1:
        io.print_line("yes")
    inline for f in fields_of (Model):
        if ubyte<-257 == ubyte<-1:
            io.print_line("yes")
        else:
            io.print_line("no")
