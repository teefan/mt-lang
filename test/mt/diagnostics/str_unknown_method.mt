# expect-error: unknown method str.as_cstr
## `as_cstr` belongs to `str_buffer[N]`, not `str` (manual §8).  Before the
## `str` member check existed, this was accepted by `check` and only failed at
## `build` with `implicit declaration of function '<module>_mt_as_cstr'`.
##
## The same rule a struct gets applies here: anything that is not a
## `StringView` field (`data`, `len`) must be a method declared in an
## `extending str:` block, and those require `import std.str`.
function main() -> int:
    let text = "hello"
    let raw = text.as_cstr()
    let _ = raw
    return 0
