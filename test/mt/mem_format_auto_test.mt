# Automatic compiler-temporary formatting paths and their safety boundaries.

import std.async as aio
import std.mem.scratch as scratch
import test.mt.fixtures.hud_ffi_fixture as ffi
import test.mt.fixtures.scratch_teardown_fixture as probe

var g_saved_view: str = ""


struct SavedLine:
    text: str


struct Holder:
    line: SavedLine


foreign function borrowed_text(text: str as cstr) -> int = ffi.mt_hud_ffi_cstr_hash
foreign function borrowed_in(in text: str as cstr) -> int = ffi.mt_hud_ffi_cstr_hash
foreign function borrowed_pair(first: str as cstr, second: str as cstr) -> int = ffi.mt_hud_ffi_pair_hash
foreign function borrowed_echo(text: str as cstr) -> cstr = ffi.mt_hud_ffi_echo
foreign function unknown_retain(text: str) -> int = ffi.mt_hud_ffi_remember_text(text.data)
foreign function mixed_pair(first: str as cstr, second: str) -> int = ffi.mt_hud_ffi_pair_hash(first, second.data)
foreign function raw_cstr_hash(text: cstr) -> int = ffi.mt_hud_ffi_cstr_hash


function consume_line(line: str) -> ptr_uint:
    var total: ptr_uint = 0
    var i: ptr_uint = 0
    while i < line.len:
        total = total * 31 + ptr_uint<-line[i]
        i += 1
    return total


function consume_frame(score: int, lines: int, level: int, early: bool) -> ptr_uint:
    var total: ptr_uint = 0
    total += consume_line(f"Score  #{score}")
    total += consume_line(f"Lines  #{lines}")
    total += consume_line(f"Level  #{level}")
    if early:
        return total
    return total


function save_view(value: str) -> void:
    g_saved_view = value


function identity(value: str) -> str:
    return value


function allocate_and_return_len(line: str) -> ptr[ubyte]:
    let memory = scratch.must_alloc_bytes(64, 8)
    let bytes = unsafe: ptr[ubyte]<-memory
    unsafe:
        read(bytes + 0) = ubyte<-line.len
        read(bytes + 63) = ubyte<-0xa5
    return bytes


function reenter_with_callback(cb: proc() -> ptr_uint, line: str) -> ptr_uint:
    let nested = cb()
    return line.len + nested


function callback_formats() -> ptr_uint:
    return consume_line(f"callback #{77}")


function nested_format_checksum(n: int) -> ptr_uint:
    return consume_line(f"outer #{consume_line(f"inner #{n}")}")


function proc_capture_formats(n: int) -> ptr_uint:
    let callback = proc() -> ptr_uint:
        return consume_line(f"captured #{n}")
    return callback()


async function async_formats(n: int) -> ptr_uint:
    let _ = await aio.sleep(0)
    return consume_line(f"async #{n}")


function loop_with_control_flow(limit: int) -> ptr_uint:
    var total: ptr_uint = 0
    var i: int = 0
    while i < limit:
        if i % 5 == 0:
            i += 1
            continue
        total += consume_line(f"row #{i}:#{i * 3}")
        if i % 17 == 0:
            break
        i += 1
    return total


function remember(dst: ref[SavedLine], value: str) -> void:
    dst.text = value


function remember_alias(dst: ref[SavedLine], value: str) -> void:
    let alias = dst
    alias.text = value


function remember_nested(dst: ref[Holder], value: str) -> void:
    dst.line.text = value


function remember_indexed(dst: ref[array[SavedLine, 2]], value: str) -> void:
    read(dst)[0].text = value


function remember_span(lines: span[SavedLine], value: str) -> void:
    lines[0].text = value


function consume_local_copy(value: str) -> ptr_uint:
    let copy = value
    var total: ptr_uint = 0
    var i: ptr_uint = 0
    while i < copy.len:
        total = total * 31 + ptr_uint<-copy[i]
        i += 1
    return total


function save_with_sibling_local_first(value: str, flag: bool) -> void:
    if flag:
        let g_saved_view = "sibling-first"
        if g_saved_view.len == 0:
            fatal(c"unexpected empty local")
    g_saved_view = value
    if g_saved_view.len == 0:
        fatal(c"unexpected empty saved view")


function save_with_sibling_local_last(value: str, flag: bool) -> void:
    g_saved_view = value
    if g_saved_view.len == 0:
        fatal(c"unexpected empty saved view")
    if flag:
        var g_saved_view = "sibling-last"
        if g_saved_view.len == 0:
            fatal(c"unexpected empty local")


function retain_second(first: str, second: str) -> ptr_uint:
    g_saved_view = second
    return first.len


function inspect_match(value: str) -> int:
    return match value:
        "alpha1": 1
        _: 0


function borrowed_text_wrapper(text: str) -> int:
    return borrowed_text(text)


function borrowed_pair_wrapper(first: str, second: str) -> int:
    return borrowed_pair(first, second)


function unknown_retain_wrapper(text: str) -> int:
    return unknown_retain(text)


function mixed_pair_wrapper(first: str, second: str) -> int:
    return mixed_pair(first, second)


@[test]
function test_auto_format_checksum_content_and_statement_scope() -> void:
    probe.mt_scratch_probe_release_all()
    let baseline_public = probe.mt_scratch_probe_public_used()
    let baseline_compiler = probe.mt_scratch_probe_compiler_used()
    expect_eq(baseline_public, 0)
    expect_eq(baseline_compiler, 0)
    let expected = consume_line("Score  123")
    let actual = consume_line(f"Score  #{123}")
    expect_eq(actual, expected)
    let expected_pair = consume_line("Lines  7 Level  3")
    let actual_pair = consume_line(f"Lines  #{7} Level  #{3}")
    expect_eq(actual_pair, expected_pair)

    var checksum: ptr_uint = 0
    var i: int = 0
    var stable_reserved: ptr_uint = 0
    var stable_blocks: ptr_uint = 0
    while i < 2000:
        checksum += consume_frame(i * 10, i, i / 10, i % 7 == 0)
        if i == 0:
            stable_reserved = probe.mt_scratch_probe_compiler_reserved()
            stable_blocks = probe.mt_scratch_test_block_allocs()
        else:
            if probe.mt_scratch_probe_compiler_reserved() != stable_reserved:
                expect(false, "compiler temporary reserved capacity grew after warm-up")
            if probe.mt_scratch_test_block_allocs() != stable_blocks:
                expect(false, "compiler temporary heap block allocations grew after warm-up")
        i += 1
    checksum += loop_with_control_flow(60)
    checksum += nested_format_checksum(42)
    expect(checksum > 0, "checksum must be derived from formatted contents")
    expect_eq(probe.mt_scratch_probe_public_used(), 0)
    expect_eq(probe.mt_scratch_probe_public_reserved(), 0)
    expect_eq(probe.mt_scratch_probe_compiler_used(), 0)
    expect_eq(probe.mt_scratch_probe_compiler_reserved(), stable_reserved)


@[test]
function test_auto_format_retained_and_identity_views_stay_valid() -> void:
    probe.mt_scratch_probe_release_all()
    g_saved_view = ""
    save_view(f"saved #{123}")
    let expected_saved = consume_line("saved 123")
    let alias = identity(f"alias #{456}")
    let expected_alias = consume_line("alias 456")
    # Automatic formatting calls must not overwrite the public-scratch views.
    var j: int = 0
    while j < 100:
        let _ = nested_format_checksum(j)
        let _ = consume_line(f"later #{j}")
        j += 1
    expect_eq(consume_line(g_saved_view), expected_saved)
    expect_eq(g_saved_view, "saved 123")
    expect_eq(alias, "alias 456")
    expect_eq(consume_line(alias), expected_alias)
    expect(probe.mt_scratch_probe_public_used() > 0, "retained callee view stays in public scratch")
    scratch.release()


@[test]
function test_auto_format_outer_and_callee_scratch_survive() -> void:
    probe.mt_scratch_probe_release_all()
    let outer_mark = scratch.mark()
    defer: scratch.reset(outer_mark)
    let outer = scratch.must_alloc_bytes(64, 8)
    let outer_bytes = unsafe: ptr[ubyte]<-outer
    unsafe:
        read(outer_bytes + 0) = ubyte<-0x5a
        read(outer_bytes + 63) = ubyte<-0xa5
    let held = allocate_and_return_len(f"held #{7}")
    let _ = consume_line(f"after #{8}")
    let _ = nested_format_checksum(999)
    unsafe:
        expect_eq(read(outer_bytes + 0), ubyte<-0x5a)
        expect_eq(read(outer_bytes + 63), ubyte<-0xa5)
        expect_eq(read(held + 0), ubyte<-6)
        expect_eq(read(held + 63), ubyte<-0xa5)
    expect_eq(probe.mt_scratch_probe_compiler_used(), 0)


@[test]
function test_auto_format_reentrant_proc_and_async_boundaries() -> void:
    probe.mt_scratch_probe_release_all()
    let reentrant = reenter_with_callback(callback_formats, f"outer #{11}")
    let expected = ptr_uint<-8 + consume_line("callback 77")
    expect_eq(reentrant, expected)
    let captured = proc_capture_formats(9)
    expect_eq(captured, consume_line("captured 9"))
    expect_eq(probe.mt_scratch_probe_compiler_used(), 0)

    let async_value = aio.wait[ptr_uint](async_formats(42))
    expect_eq(async_value, consume_line("async 42"))
    # Async suspension keeps the conservative public-scratch path.
    expect(probe.mt_scratch_probe_public_used() > 0, "CPS async formatting stays on public scratch")
    scratch.release()
    expect_eq(probe.mt_scratch_probe_public_used(), 0)


@[test]
function test_auto_format_caller_owned_memory_store_escapes() -> void:
    probe.mt_scratch_probe_release_all()
    var dst = SavedLine(text = "")
    remember(ref_of(dst), f"saved #{123}")
    let checksum = consume_line(f"other #{123}")
    expect(checksum > 0)
    expect_eq(dst.text, "saved 123")
    var i = 0
    while i < 200:
        let _ = consume_line(f"reuse #{i}")
        i += 1
    expect_eq(dst.text, "saved 123")
    # Equal-length overwrite, then changing length, with compiler-arena reuse.
    remember(ref_of(dst), f"saved #{456}")
    i = 0
    while i < 200:
        let _ = consume_line(f"reuse2 #{i}")
        i += 1
    expect_eq(dst.text, "saved 456")
    remember(ref_of(dst), f"saved #{7}")
    expect_eq(dst.text, "saved 7")

    var line2 = SavedLine(text = "")
    remember_alias(ref_of(line2), f"alias #{321}")
    var holder = Holder(line = SavedLine(text = ""))
    remember_nested(ref_of(holder), f"nested #{654}")
    var lines = array[SavedLine, 2](SavedLine(text = ""), SavedLine(text = ""))
    remember_indexed(ref_of(lines), f"indexed #{987}")
    let line_span = span[SavedLine](data = ptr_of(lines[0]), len = 2)
    remember_span(line_span, f"span #{111}")
    i = 0
    while i < 500:
        let _ = consume_line(f"burst #{i}:#{i * 7}")
        i += 1
    expect_eq(line2.text, "alias 321")
    expect_eq(holder.line.text, "nested 654")
    expect_eq(lines[0].text, "span 111")
    expect_eq(lines[1].text, "")
    expect(probe.mt_scratch_probe_public_used() > 0, "stored caller views stay in public scratch")
    scratch.release()


@[test]
function test_auto_format_binding_identity_and_mask_positions() -> void:
    probe.mt_scratch_probe_release_all()
    let expected_copy = consume_line("copy 77")
    let copy_checksum = consume_local_copy(f"copy #{77}")
    expect_eq(copy_checksum, expected_copy)
    expect(probe.mt_scratch_probe_compiler_reserved() > 0, "true local copy consumer uses compiler temps")
    expect_eq(probe.mt_scratch_probe_public_used(), 0)

    g_saved_view = ""
    let first_len = retain_second(f"keep #{111}", f"stored #{222}")
    expect_eq(first_len, ptr_uint<-8)
    expect_eq(g_saved_view, "stored 222")
    expect(probe.mt_scratch_probe_public_used() > 0, "retained second argument uses public scratch")
    var i = 0
    while i < 100:
        let _ = consume_line(f"mask-reuse #{i}")
        i += 1
    expect_eq(g_saved_view, "stored 222")

    g_saved_view = ""
    let named_len = retain_second(second = f"named #{333}", first = f"read #{444}")
    expect_eq(named_len, ptr_uint<-8)
    expect_eq(g_saved_view, "named 333")

    save_with_sibling_local_first(f"first #{123}", true)
    i = 0
    while i < 100:
        let _ = consume_line(f"sibling-reuse-a #{i}:#{i * 13}")
        i += 1
    expect_eq(g_saved_view, "first 123")
    save_with_sibling_local_last(f"last #{456}", true)
    i = 0
    while i < 100:
        let _ = consume_line(f"sibling-reuse-b #{i}:#{i * 17}")
        i += 1
    expect_eq(g_saved_view, "last 456")

    let match_public_before = probe.mt_scratch_probe_public_used()
    let matched = inspect_match(f"alpha#{1}")
    expect_eq(matched, 1)
    expect(probe.mt_scratch_probe_public_used() > match_public_before)
    scratch.release()


@[test]
function test_auto_format_foreign_borrow_contract_and_wrappers() -> void:
    probe.mt_scratch_probe_release_all()
    let plain_expected = borrowed_text("value 5")
    let public_before = probe.mt_scratch_probe_public_used()
    let direct_plain = borrowed_text(f"value #{5}")
    expect_eq(direct_plain, plain_expected)
    expect_eq(probe.mt_scratch_probe_public_used(), public_before)
    let wrapped_plain = borrowed_text_wrapper(f"value #{5}")
    expect_eq(wrapped_plain, plain_expected)
    expect_eq(probe.mt_scratch_probe_public_used(), public_before)
    let in_value = borrowed_in(f"value #{5}")
    expect_eq(in_value, plain_expected)
    expect_eq(probe.mt_scratch_probe_public_used(), public_before)
    expect(probe.mt_scratch_probe_compiler_reserved() > 0, "borrowed plain/in FFI uses compiler temps")

    let pair_expected = borrowed_pair("left 2", "right 3")
    let direct_pair = borrowed_pair(f"left #{2}", f"right #{3}")
    expect_eq(direct_pair, pair_expected)
    expect_eq(probe.mt_scratch_probe_public_used(), public_before)
    let wrapped_pair = borrowed_pair_wrapper(f"left #{2}", f"right #{3}")
    expect_eq(wrapped_pair, pair_expected)
    expect_eq(probe.mt_scratch_probe_public_used(), public_before)
    let direct_named_pair = borrowed_pair(second = f"right #{3}", first = f"left #{2}")
    expect_eq(direct_named_pair, pair_expected)
    expect_eq(probe.mt_scratch_probe_public_used(), public_before)
    let external_named = ffi.mt_hud_ffi_pair_hash(second = "right 3", first = "left 2")
    expect_eq(external_named, pair_expected)
    let wrapped_named_pair = borrowed_pair_wrapper(second = f"right #{3}", first = f"left #{2}")
    expect_eq(wrapped_named_pair, pair_expected)
    expect_eq(probe.mt_scratch_probe_public_used(), public_before)

    # Unknown/no-cstr boundary: the wrapper must not promise a borrow contract
    # the C binding did not declare.  The FFI fixture retains the pointer.
    let stored_expected = borrowed_text("stored 77")
    let unknown_public_before = probe.mt_scratch_probe_public_used()
    let stored_hash = unknown_retain_wrapper(f"stored #{77}")
    expect_eq(stored_hash, stored_expected)
    expect(probe.mt_scratch_probe_public_used() > unknown_public_before)
    var i = 0
    while i < 200:
        let _ = consume_line(f"overwrite #{i}:#{i * 11}")
        i += 1
    expect_eq(ffi.mt_hud_ffi_remember_check(), stored_expected)

    # Two string parameters where only the first has the borrowed cstr
    # contract: only that argument may use the compiler arena.
    let mixed_expected = mixed_pair("left 8", "right 9")
    let mixed_public_before = probe.mt_scratch_probe_public_used()
    let mixed = mixed_pair_wrapper(f"left #{8}", f"right #{9}")
    expect_eq(mixed, mixed_expected)
    expect(probe.mt_scratch_probe_public_used() > mixed_public_before)
    let mixed_named = mixed_pair_wrapper(second = f"right #{9}", first = f"left #{8}")
    expect_eq(mixed_named, mixed_expected)
    expect(probe.mt_scratch_probe_public_used() > mixed_public_before)
    let mixed_direct_named = mixed_pair(second = "right 9", first = "left 8")
    expect_eq(mixed_direct_named, mixed_expected)

    # Non-scalar foreign return: the view escapes the call; stay on public
    # scratch and remain valid through the next statement.
    let echo_public_before = probe.mt_scratch_probe_public_used()
    let echoed = borrowed_echo(f"echo #{9}")
    expect(probe.mt_scratch_probe_public_used() > echo_public_before)
    expect_eq(raw_cstr_hash(echoed), raw_cstr_hash(c"echo 9"))
    scratch.release()
