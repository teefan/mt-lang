## Fixture: a cross-module const array indexed at runtime.
##
## `lib.TABLE[i]` must parse as an index access, not as a generic
## specialization of `TABLE`; the type arguments of a value specialization are
## types, so an ordinary lower-case binding is an index.

public struct Cell:
    x: int
    y: int

public const DIRS: array[Cell, 2] = (
    Cell(x = 1, y = 0),
    Cell(x = -1, y = 0)
)

public const NUMS: array[int, 3] = (10, 20, 30)


public function identity[T](value: T) -> T:
    return value

public enum Mode: ubyte
    idle = 0
    active = 1

public struct Holder:
    mode: Mode
    level: int


public function make_holder() -> Holder:
    return Holder(mode = Mode.active, level = 3)
