# expect-error: unknown field span.bogus
## `span[T]` exposes exactly `.data` and `.len`.  Anything else is a miss, and
## silently returning `ty_error` let `s.slice(0z, 2z)` -- a method that does not
## exist -- through `check` and into the generated C as a call to a missing
## function.
##
## A span is reached through a parameter here because that is the path where the
## member check runs today; a member on a `let`-bound span from `as_span()` is
## still unchecked (recorded in docs/game-framework.md §6f).
function take_len(s: span[int]) -> int:
    return int<-s.bogus

function main() -> int:
    var a: array[int, 3] = array[int, 3](1, 2, 3)
    return take_len(a.as_span())
