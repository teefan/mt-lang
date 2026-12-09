# Spec: docs/language-manual.md §6.4 Generics -- a method's receiver type
# arguments bind its body (`Box[str]` makes `this.value` a `str`).
struct Box[T]:
    value: T

extending Box[T]:
    function bad() -> int:
        return this.value

function main() -> int:
    let b = Box[str](value = "x")
    let n = b.bad()
    return 0
