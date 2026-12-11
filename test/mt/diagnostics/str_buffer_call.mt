# expect-error: builtin type str_buffer cannot be called
## `str_buffer[N]()` used to type as `error` silently: `mtc check` passed and
## the C backend emitted a `void` declaration plus calls to a function that did
## not exist, so the failure surfaced only as a C compiler error.  The supported
## form is a typed declaration without an initializer.
function main() -> int:
    var buffer = str_buffer[64]()
    buffer.assign_format("ok")
    return 0
