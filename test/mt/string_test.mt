# In-language tests for std.string (run by `mtc test`).

import std.string as string


@[test]
function test_string_from_str_round_trips() -> void:
    var s = string.String.from_str("milk")
    expect_eq(s.as_str(), "milk")
    s.release()


@[test]
function test_string_append_concatenates() -> void:
    var s = string.String.create()
    s.append("milk")
    s.append("tea")
    expect_eq(s.as_str(), "milktea")
    s.release()


@[test]
function test_string_equal_compares_contents() -> void:
    var a = string.String.from_str("abc")
    var b = string.String.from_str("abc")
    let same = a.equal(b)
    a.release()
    b.release()
    expect(same, "equal strings should compare equal")


@[test]
function test_string_insert_and_remove_range_edit_in_place() -> void:
    var s = string.String.from_str("milk")
    defer: s.release()
    s.insert(4z, "tea")
    expect_eq(s.as_str(), "milktea")
    s.insert(0z, "[")
    s.insert(1z, "!")
    expect_eq(s.as_str(), "[!milktea")
    s.remove_range(1z, 1z)
    expect_eq(s.as_str(), "[milktea")
    s.remove_range(5z, 3z)
    expect_eq(s.as_str(), "[milk")
    s.remove_range(5z, 0z)
    expect_eq(s.as_str(), "[milk")


@[test]
function test_string_shrink_to_fit() -> void:
    var s = string.String.with_capacity(128)
    defer: s.release()
    s.append("hello")
    s.append(" world")
    expect(s.capacity() >= 128z, "capacity inflated")
    expect(s.len() == 11z, "len == 11")

    s.shrink_to_fit()
    expect(s.capacity() == 11z, "capacity == len")
    expect_eq(s.as_str(), "hello world")

    s.clear()
    s.shrink_to_fit()
    expect(s.capacity() == 0z, "capacity zero after clear + shrink")
    expect(s.is_empty())

    s.append("x")
    expect(s.capacity() == 4z, "auto-grow to base 4 after zeroed shrink")


@[test] @[expect_fatal]
function test_str_concat_exceeds_scratch_budget() -> void:
    var big = string.String.with_capacity(300000z)
    let limit: ptr_uint = 300000
    var i: ptr_uint = 0
    while i < limit:
        big.push_byte('a')
        i += 1
    let text = big.as_str()
    let _ = text + "b"
