import std.mem.scratch as scratch


function consume_hud_line(line: str) -> ptr_uint:
    return line.len


function run_one_frame(score: int, lines: int, level: int, spike: bool, early_exit: bool) -> ptr_uint:
    let frame_mark = scratch.mark()
    defer: scratch.reset(frame_mark)

    var total: ptr_uint = 0
    total += consume_hud_line(f"Score  #{score}")
    total += consume_hud_line(f"Lines  #{lines}")
    total += consume_hud_line(f"Level  #{level}")

    if early_exit:
        return total

    # Nested scratch scope with a 512 KiB transient spike
    let inner_mark = scratch.mark()
    defer: scratch.reset(inner_mark)
    if spike:
        let big = scratch.must_alloc_bytes(524288, 16)
        unsafe:
            let p = ptr[ubyte]<-big
            read(p) = ubyte<-42
            read(p + 524287) = ubyte<-99
    return total


@[test]
function test_hud_scratch_100k_iterations_and_nested_spike() -> void:
    scratch.release()
    expect_eq(scratch.used_bytes(), 0)
    expect_eq(scratch.reserved_bytes(), 0)

    # Outer scratch allocation that must survive all inner resets
    let outer_mark = scratch.mark()
    let outer_buf = scratch.must_alloc_bytes(64, 8)
    unsafe:
        let op = ptr[ubyte]<-outer_buf
        read(op) = ubyte<-0x5a
        read(op + 63) = ubyte<-0xa5
    let outer_used = scratch.used_bytes()
    expect(outer_used >= 64)

    var reserved_after_spike: ptr_uint = 0
    var checksum: ptr_uint = 0
    var i = 0
    while i < 100000:
        let is_spike = (i == 50)
        let is_early = (i % 7 == 0)
        checksum += run_one_frame(i * 10, i, i / 10, is_spike, is_early)
        expect_eq(scratch.used_bytes(), outer_used)
        if i == 50:
            reserved_after_spike = scratch.reserved_bytes()
            expect(reserved_after_spike >= 524288)
        else if i > 50:
            expect_eq(scratch.reserved_bytes(), reserved_after_spike)
        if i == 99999:
            break
        i += 1

    expect(checksum > 0)
    # Outer allocation must still be intact after 100,000 inner resets
    unsafe:
        let op = ptr[ubyte]<-outer_buf
        expect_eq(read(op), ubyte<-0x5a)
        expect_eq(read(op + 63), ubyte<-0xa5)

    scratch.reset(outer_mark)
    expect_eq(scratch.used_bytes(), 0)
    expect_eq(scratch.reserved_bytes(), reserved_after_spike)

    scratch.release()
    expect_eq(scratch.used_bytes(), 0)
    expect_eq(scratch.reserved_bytes(), 0)
