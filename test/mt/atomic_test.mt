# In-language tests for atomic[T].compare_exchange (run by `mtc test`).

function exercise_atomic_ref(value: ref[atomic[int]]) -> int:
    value.store(40)
    let _ = value.add(2)
    let _ = value.sub(1)
    let _ = value.exchange(41)
    var expected: int = 41
    let _ = value.compare_exchange(ref_of(expected), 42)
    return value.load()


@[test]
function test_atomic_methods_through_a_ref_receiver() -> void:
    var value: atomic[int]
    expect_eq(exercise_atomic_ref(ref_of(value)), 42)


@[test]
function test_atomic_compare_exchange_success_and_failure() -> void:
    var value: atomic[int]
    value.store(5)

    var expected: int = 5
    let succeeded = value.compare_exchange(ref_of(expected), 9)
    expect(succeeded, "compare_exchange succeeds on a matching expected value")
    expect_eq(value.load(), 9)

    expected = 4
    let failed = value.compare_exchange(ref_of(expected), 11)
    expect(not failed, "compare_exchange fails on a mismatched expected value")
    expect_eq(value.load(), 9)
    expect_eq(expected, 9)


@[test]
function test_atomic_compare_exchange_implicit_borrow() -> void:
    var value: atomic[int]
    value.store(12)

    var expected: int = 12
    let succeeded = value.compare_exchange(expected, 21)
    expect(succeeded, "implicitly borrowed expected succeeds on a match")
    expect_eq(value.load(), 21)

    expected = 3
    let failed = value.compare_exchange(expected, 33)
    expect(not failed, "implicitly borrowed expected fails on a mismatch")
    expect_eq(value.load(), 21)
    expect_eq(expected, 21)


@[test]
function test_atomic_bool_and_global() -> void:
    var flag: atomic[bool]
    flag.store(false)
    expect(not flag.load(), "atomic bool starts false")
    expect(not flag.exchange(true), "exchange returns the previous value")
    expect(flag.load(), "atomic bool stores the new value")
