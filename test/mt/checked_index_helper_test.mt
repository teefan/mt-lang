function checked_index_helper(value: int) -> int:
    return value + 1


@[test]
function test_helper_called_only_from_checked_index() -> void:
    var values: array[int, 3] = array[int, 3](10, 20, 30)
    expect_eq(values[checked_index_helper(0)], 20)
