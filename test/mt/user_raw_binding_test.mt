## End-to-end proof that a user raw (`external`) module with C types builds,
## links, and runs.  The fixture is not under `std.c.*` and is not a `std.*`
## wrapper, so every name here goes through the raw-module C path.

import test.mt.fixtures.user_raw_lib as raw


@[test]
function test_raw_module_calls_libc() -> void:
    let length = raw.strlen(c"hello")
    expect_eq(length, ptr_uint<-5)

    var ts: raw.timespec
    let rc = raw.clock_gettime(0, ptr_of(ts))
    expect_eq(rc, 0)
    expect(ts.tv_sec > 0)
