# expect-error: must be called: a method name is not a value
## The static form: `Type.method` read as a value.  `static_member_types` covers
## enums/flags/variants, so a struct's static method fell through to the ordinary
## member path and reached C as `expected expression before 'S'`.
struct S:
    n: int

extending S:
    public static function make(n: int) -> S:
        return S(n = n)

function main() -> int:
    let f: fn(n: int) -> S = S.make
    var s = f(3)
    return s.n
