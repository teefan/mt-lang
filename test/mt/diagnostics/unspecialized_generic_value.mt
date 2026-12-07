# expect-error: generic function apply must be called
## An unspecialized generic function is not a value (manual §13.7).  Before this
## diagnostic the program passed `check` and the bare name reached the generated
## C as an undeclared identifier — a late failure in codegen rather than an
## error at the value reference.
##
## The supported spellings are an explicit specialization (`f[T]`, when a call
## site supplies the type) or a non-generic wrapper.
function apply[T](x: int) -> int:
    return x

function main() -> int:
    # The annotated form is where the rule is enforced: an `fn(...)` expected
    # type is required for a function name to be a value at all, and a generic
    # one has no single specialized signature to coerce to.
    let f: fn(v: int) -> int = apply
    let _ = f
    return f(1)
