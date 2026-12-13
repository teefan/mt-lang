## Fixture: a raw (`external`) module owned by a user package, not `std.c.*`.
## The end-to-end test imports it and calls the libc externs, so the compiler
## must render `struct timespec`, keep `clock_gettime`/`strlen` bare, and link
## without any `std.c.` name special-casing.


external

include "time.h"


struct timespec = c"struct timespec":
    tv_sec: ptr_int
    tv_nsec: ptr_int


opaque FILE = c"FILE"


external function clock_gettime(clock_id: int, value: ptr[timespec]) -> int
external function strlen(s: cstr) -> ptr_uint
