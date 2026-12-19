# In-language tests for std.mem.scratch (run by `mtc test`).

import std.mem.scratch as scratch


@[test]
function test_scratch_mark_reset_reuses_memory() -> void:
    let frame = scratch.mark()
    defer: scratch.reset(frame)
    let first = scratch.must_alloc_bytes(64, 16)
    let second = scratch.must_alloc_bytes(64, 16)
    let first_addr = unsafe: reinterpret[ptr_uint](first)
    let second_addr = unsafe: reinterpret[ptr_uint](second)
    expect(first_addr != second_addr, "allocations must not overlap")
    expect((first_addr & 15) == 0, "16-byte alignment")
    expect((second_addr & 15) == 0, "16-byte alignment")

    scratch.reset(frame)
    let reused = scratch.must_alloc_bytes(64, 16)
    expect(
        unsafe: reinterpret[ptr_uint](reused) == first_addr,
        "reset must rewind the bump cursor",
    )


@[test]
function test_scratch_grows_beyond_one_block() -> void:
    let frame = scratch.mark()
    defer: scratch.reset(frame)
    let large = scratch.must_alloc_bytes(200000, 8)
    let bytes = unsafe: ptr[ubyte]<-large
    unsafe:
        read(bytes) = 17
        read(bytes + 199999) = 23
        expect(read(bytes) == 17)
        expect(read(bytes + 199999) == 23)
    let tail = scratch.must_alloc_bytes(128, 8)
    let tail_bytes = unsafe: ptr[ubyte]<-tail
    unsafe:
        read(tail_bytes) = 31
        expect(read(tail_bytes) == 31)

    scratch.reset(frame)
    let again = scratch.must_alloc_bytes(200000, 8)
    expect(
        unsafe: reinterpret[ptr_uint](again) == reinterpret[ptr_uint](large),
        "reset must reuse the first block",
    )


@[test]
function test_scratch_typed_and_invalid_requests() -> void:
    let frame = scratch.mark()
    defer: scratch.reset(frame)
    expect(scratch.alloc_bytes(0, 1) == null, "zero-size request is null")
    expect(scratch.alloc_bytes(8, 3) == null, "non-power-of-two alignment is null")
    let values = scratch.must_alloc[int](4)
    unsafe:
        var i: ptr_uint = 0
        while i < 4:
            read(values + i) = int<-i + 10
            i += 1
        expect(read(values) == 10)
        expect(read(values + 3) == 13)


@[test]
function test_scratch_and_concat_share_thread_state() -> void:
    let frame = scratch.mark()
    defer: scratch.reset(frame)
    let first = scratch.must_alloc_bytes(32, 8)
    let first_addr = unsafe: reinterpret[ptr_uint](first)
    scratch.reset(frame)
    let joined = "ab" + "cd"
    expect_eq(joined, "abcd")
    let joined_addr = unsafe: reinterpret[ptr_uint](joined.data)
    expect(joined_addr == first_addr, "str + str must allocate from the same thread scratch")
