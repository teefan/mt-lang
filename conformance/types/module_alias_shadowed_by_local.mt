# Spec: docs/language-manual.md §4 (scopes) -- a local binding shadows an imported
# module alias of the same name.  `text.as_str()` is a method on the local, not a
# member of `std.render.text`; the C backend used to emit a module-qualified symbol
# (`std_render_text_as_str`) and the program failed in the C compiler despite
# `check` accepting it.
import std.render.text as text
import std.string as string
import std.stdio as stdio

function describe(source: str) -> int:
    var text = string.String.from_str(source)
    defer:
        text.release()
    stdio.print_line(text.as_str())
    return 0

function main() -> int:
    return describe("shadowed")
