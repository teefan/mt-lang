# Format sinks on `String` lower through `std.fmt` helpers.  The module used to
# be added only when the user imported it, so a program that called
# `String.assign_format(f"...")` without `import std.fmt` passed `check` and
# failed at the C compiler with an undeclared `std_fmt_append_int`.  The loader
# now seeds `std.fmt` whenever a source calls a sink method.

import std.string as string


@[test]
function test_string_sink_without_explicit_fmt_import() -> void:
    var text = string.String.create()
    defer: text.release()
    text.assign_format(f"x=#{42}")
    expect_eq(text.as_str(), "x=42")


@[test]
function test_string_sink_append_without_explicit_fmt_import() -> void:
    var text = string.String.create()
    defer: text.release()
    text.assign("head")
    text.append_format(f"|n=#{7}|b=#{true}")
    expect_eq(text.as_str(), "head|n=7|b=true")
