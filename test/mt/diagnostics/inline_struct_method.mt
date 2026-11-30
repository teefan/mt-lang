# expect-error: methods must be declared in an extending block

struct S:
    id: int

    function f() -> int:
        return 1
