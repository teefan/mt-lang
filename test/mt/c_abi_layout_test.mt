import test.mt.fixtures.c_abi_fixture as cabi


function double_it(x: int) -> int:
    return x * 2


struct MtPlain:
    tag: ubyte
    value: int
    weight: double

@[packed]
struct MtPacked:
    tag: ubyte
    value: int
    flags: ushort

@[align(16)]
struct MtAligned16:
    x: float
    y: float


@[test]
function test_c_abi_struct_layouts_match_c() -> void:
    expect_eq(size_of (MtPlain), cabi.mt_abi_plain_size())
    expect_eq(align_of (MtPlain), cabi.mt_abi_plain_align())
    expect_eq(offset_of (MtPlain, value), cabi.mt_abi_plain_offset_value())
    expect_eq(offset_of (MtPlain, weight), cabi.mt_abi_plain_offset_weight())

    expect_eq(size_of (MtPacked), cabi.mt_abi_packed_size())
    expect_eq(offset_of (MtPacked, value), cabi.mt_abi_packed_offset_value())
    expect_eq(offset_of (MtPacked, flags), cabi.mt_abi_packed_offset_flags())

    expect_eq(size_of (MtAligned16), cabi.mt_abi_aligned16_size())
    expect_eq(align_of (MtAligned16), cabi.mt_abi_aligned16_align())


type FnCb = fn(x: int) -> int


type ProcCb = proc(x: int) -> int

const FN_SIZE: ptr_uint = size_of (FnCb)
const PROC_SIZE: ptr_uint = size_of (ProcCb)
const PROC_ALIGN: ptr_uint = align_of (ProcCb)
const PROC_ENV_OFFSET: ptr_uint = offset_of (ProcCb, env)
const PROC_INVOKE_OFFSET: ptr_uint = offset_of (ProcCb, invoke)
const PROC_RELEASE_OFFSET: ptr_uint = offset_of (ProcCb, release)
const PROC_RETAIN_OFFSET: ptr_uint = offset_of (ProcCb, retain)


function invoke_proc(cb: ProcCb, x: int) -> int:
    return cb(x)


@[test]
function test_proc_vs_fn_layout_and_callback() -> void:
    # Compare against the target C sizeof/_Alignof for the emitted pointer and
    # closure-struct representations instead of host constants.
    expect_eq(size_of (FnCb), cabi.mt_abi_fn_size())
    expect_eq(align_of (FnCb), cabi.mt_abi_fn_align())
    expect_eq(size_of (ProcCb), cabi.mt_abi_proc_size())
    expect_eq(align_of (ProcCb), cabi.mt_abi_proc_align())
    expect_eq(FN_SIZE, cabi.mt_abi_fn_size())
    expect_eq(PROC_SIZE, cabi.mt_abi_proc_size())
    expect_eq(PROC_ALIGN, cabi.mt_abi_proc_align())
    expect_eq(PROC_ENV_OFFSET, cabi.mt_abi_proc_offset_env())
    expect_eq(PROC_INVOKE_OFFSET, cabi.mt_abi_proc_offset_invoke())
    expect_eq(PROC_RELEASE_OFFSET, cabi.mt_abi_proc_offset_release())
    expect_eq(PROC_RETAIN_OFFSET, cabi.mt_abi_proc_offset_retain())
    expect_eq(cabi.mt_abi_call_cb(double_it, 21), 42)
    let delta = 5
    let captured: ProcCb = proc(x: int) -> int: x + delta
    expect_eq(captured(37), 42)
    expect_eq(invoke_proc(captured, 37), 42)
    expect_eq(invoke_proc(proc(x: int) -> int: x * 2, 21), 42)
    expect_eq(cabi.mt_abi_cstr_len(c"milk-tea"), 8)
