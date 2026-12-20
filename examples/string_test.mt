# examples/string_test.mt
#
# String API regression test covering the current surface:
#   - str comparison, slicing, searching, trimming
#   - string.String builder operations and format sinks
#   - std.fmt direct formatting and f-strings
#   - cstr interop and conversion
#   - nullable strings with let-else guards
#
# Each check returns a boolean; main counts failures and returns the count.

import std.fmt as fmt
import std.str as str
import std.string as string

# ============================================================
# Section 1 — str literals and comparison
# ============================================================

function test_str_equality() -> bool:
    let a = "hello"
    let b = "hello"
    let c = "world"
    return a.equal(b) and not a.equal(c)


function test_str_starts_ends() -> bool:
    let s = "hello world"
    return s.starts_with("hello") and s.ends_with("world")


function test_str_contains() -> bool:
    let s = "hello world"
    return s.contains_substring("lo wo") and not s.contains_substring("xyz")


function test_str_slice() -> bool:
    let s = "hello world"
    let sub = s.slice(0, 5)
    return sub.equal("hello")


function test_str_trim() -> bool:
    let s = "  hello  "
    let trimmed = s.trim_ascii_whitespace()
    return trimmed.equal("hello")


function test_str_find() -> bool:
    let hello = "hello"
    let found = hello.find_byte("h".byte_at(0))
    match found:
        Option[ptr_uint].some as idx:
            return idx.value == 0
        Option[ptr_uint].none:
            return false

# ============================================================
# Section 2 — string.String builder
# ============================================================

function test_string_create_empty() -> bool:
    var s = string.String.create()
    defer: s.release()
    return s.is_empty()


function test_string_from_str() -> bool:
    var s = string.String.from_str("hello")
    defer: s.release()
    return s.as_str().equal("hello")


function test_string_append_and_clear() -> bool:
    var s = string.String.create()
    defer: s.release()
    s.append("hello")
    s.append(" ")
    s.append("world")
    if not s.as_str().equal("hello world"):
        return false
    s.clear()
    return s.is_empty()


function test_string_assign() -> bool:
    var s = string.String.create()
    defer: s.release()
    s.assign("hello")
    return s.as_str().equal("hello")


function test_string_starts_ends() -> bool:
    var s = string.String.from_str("hello world")
    defer: s.release()
    return s.starts_with("hello") and s.ends_with("world")


function test_string_len_capacity() -> bool:
    var s = string.String.with_capacity(128)
    defer: s.release()
    s.append("hello")
    return s.len() == 5 and s.capacity() >= 5

# ============================================================
# Section 3 — std.fmt and direct format sinks
# ============================================================

function test_fmt_format_str() -> bool:
    var s = fmt.format(f"hello")
    defer: s.release()
    return s.as_str().equal("hello")


function test_fmt_append_int() -> bool:
    var s = string.String.create()
    defer: s.release()
    fmt.append_int(ref_of(s), 42)
    return s.as_str().equal("42")


function test_fmt_append_bool() -> bool:
    var s = string.String.create()
    defer: s.release()
    fmt.append_int(ref_of(s), 123)
    fmt.append_str(ref_of(s), " ")
    fmt.append_bool(ref_of(s), true)
    return s.as_str().equal("123 true")


function test_fmt_append_multiple() -> bool:
    var s = string.String.create()
    defer: s.release()
    fmt.append_str(ref_of(s), "count=")
    fmt.append_int(ref_of(s), 5)
    fmt.append_str(ref_of(s), " ok=")
    fmt.append_bool(ref_of(s), true)
    return s.as_str().equal("count=5 ok=true")


function test_fmt_direct_sinks() -> bool:
    let value: uint = 26
    var s = string.String.create()
    defer: s.release()
    fmt.assign_format(ref_of(s), f"hex=#{value:x}")
    fmt.append_format(ref_of(s), f" bin=#{value:b}")
    s.append_format(f" oct=#{value:o}")
    s.assign_format(f"upper=#{value:X}")
    if s.as_str() != "upper=1A":
        return false

    var buffer: str_buffer[64]
    buffer.assign_format(f"#{value:x}")
    buffer.append_format(f" {{braces}} #{value:b}")
    if buffer.as_str() != "1a {{braces}} 11010":
        return false
    return true


function test_format_literal_braces() -> bool:
    let value = 7
    var text = fmt.format(f"literal { braces } and value=#{value}")
    defer: text.release()
    return text.as_str().equal("literal { braces } and value=7")

# ============================================================
# Section 4 — cstr interop
# ============================================================

function test_cstr_basic() -> bool:
    let c = c"hello"
    let same = c
    return c == same


function test_cstr_as_str() -> bool:
    let c = c"hello"
    let s = str.cstr_as_str(c)
    return s.equal("hello")


function test_cstr_len() -> bool:
    let c = c"hello"
    return str.cstr_len(c) == 5

# ============================================================
# Section 5 — Nullable strings with let-else
# ============================================================

function test_nullable_string_assignment() -> bool:
    var opt: string.String?= null
    opt = string.String.from_str("hello")
    var val = opt else:
        return false
    let ok = val.as_str().equal("hello")
    val.release()
    opt = null
    return ok and opt == null


function test_nullable_string_passed_to_function() -> bool:
    var opt: string.String?= string.String.from_str("world")
    var val = opt else:
        return false
    let ok = consume_string(val)
    val.release()
    opt = null
    return ok and opt == null


function consume_string(s: string.String) -> bool:
    return s.as_str().equal("world")

# ============================================================
# Section 6 — String helpers and Option guards
# ============================================================

function test_string_split() -> bool:
    var s = string.String.from_str("a,b,c")
    defer: s.release()
    var parts = s.split(",")
    defer: parts.release()
    return parts.len() == 3


function test_string_replace() -> bool:
    var s = string.String.from_str("hello world")
    defer: s.release()
    var result = s.replace("world", "there")
    defer: result.release()
    return result.as_str().equal("hello there")


function test_str_lifetime_safe_in_scope() -> bool:
    var s = string.String.from_str("hello")
    defer: s.release()
    let borrowed = s.as_str()
    return borrowed.equal("hello")


function test_string_equal() -> bool:
    var a = string.String.from_str("one")
    defer: a.release()
    var b = string.String.from_str("one")
    defer: b.release()
    return a.equal(b)


function test_empty_string_as_str_valid() -> bool:
    var s = string.String.create()
    defer: s.release()
    return s.as_str().equal("")


function test_option_methods() -> bool:
    var s = string.String.from_str("hello")
    defer: s.release()
    let found = s.find_substring("ell")
    let idx = found else:
        return false
    if idx != 1:
        return false
    let missing = s.find_substring("xyz")
    return missing.is_none() and not missing.is_some()

# ============================================================
# main — run all sections and return the failure count
# ============================================================

function main() -> int:
    var failures: int = 0

    ## Section 1 — str comparison
    if not test_str_equality():
        failures = failures + 1
    if not test_str_starts_ends():
        failures = failures + 1
    if not test_str_contains():
        failures = failures + 1
    if not test_str_slice():
        failures = failures + 1
    if not test_str_trim():
        failures = failures + 1
    if not test_str_find():
        failures = failures + 1

    ## Section 2 — string.String builder
    if not test_string_create_empty():
        failures = failures + 1
    if not test_string_from_str():
        failures = failures + 1
    if not test_string_append_and_clear():
        failures = failures + 1
    if not test_string_assign():
        failures = failures + 1
    if not test_string_starts_ends():
        failures = failures + 1
    if not test_string_len_capacity():
        failures = failures + 1

    ## Section 3 — fmt format and sinks
    if not test_fmt_format_str():
        failures = failures + 1
    if not test_fmt_append_int():
        failures = failures + 1
    if not test_fmt_append_bool():
        failures = failures + 1
    if not test_fmt_append_multiple():
        failures = failures + 1
    if not test_fmt_direct_sinks():
        failures = failures + 1
    if not test_format_literal_braces():
        failures = failures + 1

    ## Section 4 — cstr interop
    if not test_cstr_basic():
        failures = failures + 1
    if not test_cstr_as_str():
        failures = failures + 1
    if not test_cstr_len():
        failures = failures + 1

    ## Section 5 — nullable strings
    if not test_nullable_string_assignment():
        failures = failures + 1
    if not test_nullable_string_passed_to_function():
        failures = failures + 1

    ## Section 6 — helpers and Option
    if not test_string_split():
        failures = failures + 1
    if not test_string_replace():
        failures = failures + 1
    if not test_str_lifetime_safe_in_scope():
        failures = failures + 1
    if not test_string_equal():
        failures = failures + 1
    if not test_empty_string_as_str_valid():
        failures = failures + 1
    if not test_option_methods():
        failures = failures + 1

    return failures
