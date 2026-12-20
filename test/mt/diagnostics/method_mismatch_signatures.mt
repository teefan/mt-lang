# expect-error: S.f does not match interface I: expected function f(x: int) -> int, found function f(x: int) -> bool

interface I:
    function f(x: int) -> int


struct S implements I:
    y: int


extending S:
    function f(x: int) -> bool:
        return true
