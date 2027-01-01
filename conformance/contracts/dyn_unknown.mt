# Spec: docs/language-manual.md §3.4c Behavioral contracts

interface Greeter:
    function speak() -> int

@[no_heap]
function dynamic_call(greeter: dyn[Greeter]) -> int:
    return greeter.speak()

function main() -> int:
    return 0
