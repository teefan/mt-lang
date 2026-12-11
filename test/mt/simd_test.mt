# In-language tests for simd[E, N] builtin methods (run by `mtc test`).

function replace_lane(values: ref[simd[int, 4]]) -> simd[int, 4]:
    return values.with(0, 7)


@[test]
function test_simd_with_through_a_ref_receiver() -> void:
    var values: simd[int, 4]
    values[0] = 3
    values[1] = 4
    let updated = replace_lane(ref_of(values))
    expect_eq(updated[0], 7)
    expect_eq(updated[1], 4)
    expect_eq(updated[2], 0)
    expect_eq(updated[3], 0)
