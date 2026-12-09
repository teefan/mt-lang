# Spec: docs/language-manual.md §6.4 Generics -- an imported generic body is
# re-checked in its defining module with the caller's arguments.
import test.mt.fixtures.generic_bad as fixture

function main() -> int:
    let _ = fixture.bad("x")
    return 0
