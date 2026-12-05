# Spec: docs/language-manual.md §4.4 Defer

import std.stdio as stdio

function main() -> int:
    defer: stdio.print_line("outer")
    if true:
        defer: stdio.print_line("inner")
        stdio.print_line("body")
    return 0
