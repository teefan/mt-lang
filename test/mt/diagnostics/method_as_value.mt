# expect-error: must be called: a method name is not a value
## A method is callable-only (manual §13.7).  Reading one without calling it used
## to return `ty_error` silently, and the generated C then read a struct field
## that does not exist: "`S` has no member named `get`".
##
## The supported spellings are a call, or a closure that calls it.
struct S:
    n: int

extending S:
    public function get() -> int:
        return this.n

function main() -> int:
    var s = S(n = 7)
    let f: fn(s: ref[S]) -> int = s.get
    return f(ref_of(s))
