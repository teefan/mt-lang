# In-language tests for volatile_read/volatile_write builtins.


@[test]
function test_volatile_round_trip_primitives() -> void:
    var value: uint = 0
    let p = ptr_of(value)
    unsafe: volatile_write(p, 0x1234ABCD)
    expect_eq(unsafe: volatile_read(p), 0x1234ABCD)
    expect_eq(value, 0x1234ABCD)

    var byte_value: ubyte = 0
    let bp = ptr_of(byte_value)
    unsafe: volatile_write(bp, 0xA5)
    expect_eq(unsafe: volatile_read(bp), 0xA5)

    var short_value: ushort = 0
    let sp = ptr_of(short_value)
    unsafe: volatile_write(sp, 0xBEEF)
    expect_eq(unsafe: volatile_read(sp), 0xBEEF)
    expect_eq(short_value, 0xBEEF)

    var long_value: ulong = 0
    let lp = ptr_of(long_value)
    unsafe: volatile_write(lp, 0x1122334455667788)
    expect_eq(unsafe: volatile_read(lp), 0x1122334455667788)


@[test]
function test_volatile_read_const_ptr() -> void:
    var value: uint = 77
    let cp = const_ptr_of(value)
    expect_eq(unsafe: volatile_read(cp), 77)


function volatile_read_generic[T](p: ptr[T]) -> T:
    return unsafe: volatile_read(p)


function volatile_write_generic[T](p: ptr[T], value: T) -> void:
    unsafe: volatile_write(p, value)


@[test]
function test_volatile_builtins_in_generic_functions() -> void:
    var value: uint = 0
    volatile_write_generic(ptr_of(value), 99)
    expect_eq(volatile_read_generic(ptr_of(value)), 99)
