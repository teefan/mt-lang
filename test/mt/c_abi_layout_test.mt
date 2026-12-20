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


@[test]
function test_proc_vs_fn_layout_and_callback() -> void:
    expect_eq(size_of (FnCb), 8)
    expect_eq(size_of (ProcCb), 32)
    expect_eq(cabi.mt_abi_call_cb(double_it, 21), 42)
    expect_eq(cabi.mt_abi_cstr_len(c"milk-tea"), 8)
