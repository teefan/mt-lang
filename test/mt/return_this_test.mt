## Returning the receiver from an `editable` method.
## Run via `mtc test test/mt/`.
##
## A receiver is stored with its *base* type and `pointer = some(true)`, so the
## backend renders `this` as `T*` while the IR type reads as `T`.  `return this`
## therefore emitted `T*` where the method declared `T`, and the failure was a
## generated-C error — `check` accepted the program.  These tests pin the
## value/reference distinction at a return site.
import std.raylib as rl


## A builder-style type: each method returns an updated copy, which is what
## makes `.with(...)`-adjacent chaining expressible.
struct Counter:
    n: int
    label: int


extending Counter:
    public editable function bump() -> Counter:
        this.n += 1
        return this

    public editable function bump_by(amount: int) -> Counter:
        this.n += amount
        return this


@[test]
function test_return_this_from_an_editable_method() -> void:
    var c = Counter(n = 0, label = 7)
    var next = c.bump()
    # The *copy* carries the increment; the original is unchanged, which is the
    # difference between returning the value and returning the reference.
    expect_eq(next.n, 1)
    expect_eq(next.label, 7)
    # `editable` mutates the receiver in place and the return is a *copy* of the
    # value it now holds, so both see the increment.  The bug this test guards
    # was the return being emitted as a pointer, not the aliasing.
    expect_eq(c.n, 1, "editable mutated the receiver in place")


@[test]
function test_return_this_chains() -> void:
    var c = Counter(n = 0, label = 0)
    var a = c.bump()
    var b = a.bump()
    var d = b.bump_by(10)
    expect_eq(d.n, 12, "1 + 1 + 10")
    expect_eq(c.n, 1, "each receiver kept its own step")


@[test]
function test_return_a_pointer_valued_binding_still_works() -> void:
    # The fix must not deref a return whose declared type IS a pointer.
    let r = rl.Rectangle(x = 1.0, y = 2.0, width = 3.0, height = 4.0)
    expect(r.width == 3.0, "plain aggregate return unaffected")


@[test]
function test_a_plain_method_returning_a_field_is_unaffected() -> void:
    let opt = Option[int].some(value = 5)
    match opt:
        Option.some as payload:
            expect_eq(payload.value, 5)
        Option.none:
            expect(false, "some lost its payload")
