## Freestanding QEMU/KVM dogfooding kernel.  It has no C `main`: boot.S calls
## the `@[link_name("kernel_main")]` entry directly, builds long mode using the
## Milk Tea page tables, and runs on the Milk Tea stack.

import std.arch.x86_64 as x86
import std.rt as rt

import abi
import console

@[packed]
struct DescriptorTablePtr:
    limit: ushort
    base: ulong

@[section(".bss.page_tables")]
@[align(4096)]
@[link_name("boot_page_tables")]
var boot_page_tables: array[ulong, 2048]

@[section(".bss.stack")]
@[align(16)]
@[link_name("kernel_stack")]
var kernel_stack: array[ubyte, 16384]

@[used]
@[section(".rodata.keep")]
@[align(32)]
const kept_ro_marker: uint = 0xCAFE1234

@[used]
@[section(".data.keep")]
@[align(16)]
var kept_rw_marker: uint = 0x55AA1234

@[used]
const used_only_marker: ulong = 0x13579BDF

@[export]
var exported_global: ulong = 0x2468ACE0


external var asm_main_magic: ulong

var counter: atomic[uint] = 0
var irq_hits: atomic[uint] = 0
var mmio_word: uint = 0
var good_index_storage: int = 1
var bad_index_storage: int = 2


@[naked]
@[section(".text.stub")]
@[align(16)]
function naked_add(a: int, b: int) -> int:  # lint: ignore(missing-return)
    unsafe: asm(<<-ASM
        mov %edi, %eax
        add %esi, %eax
        ret
    ASM
    )


@[naked]
function naked_ret() -> void:
    unsafe: asm(<<-ASM
        ret
    ASM
    )


@[section(".text.boot")]
@[align(16)]
function boot_note() -> void:
    unsafe: asm(<<-ASM
        nop
    ASM
    )


@[interrupt]
function irq_probe(frame: ptr[void]) -> void:
    let _ = frame
    let _ = irq_hits.add(1)


function good_index() -> int:
    return unsafe: volatile_read(ptr_of(good_index_storage))


@[panic_handler]
function kernel_panic(message: str) -> void:
    console.serial_puts("PANIC:")
    console.serial_puts(message)
    console.serial_puts("\n")
    console.exit_qemu(2)


@[link_name("kernel_main")]
function kmain() -> void:
    console.serial_init()
    console.serial_puts("BOOT\n")

    # std.rt C ABI runtime symbols are callable from Milk Tea too.
    var srcbuf: array[ubyte, 4] = (1, 2, 3, 4)
    var dstbuf: array[ubyte, 4] = (0, 0, 0, 0)
    let copied = rt.memcpy(
        unsafe: reinterpret[ptr[void]](ptr_of(dstbuf)),
        unsafe: reinterpret[const_ptr[void]](ptr_of(srcbuf)),
        4,
    )
    if copied == zero[ptr[void]] or dstbuf[2] != 3:
        console.fail("std.rt memcpy")
    rt.memset(unsafe: reinterpret[ptr[void]](ptr_of(dstbuf)), 0x2A, 4)
    if dstbuf[0] != 0x2A or dstbuf[3] != 0x2A:
        console.fail("std.rt memset")
    if rt.strlen(c"abc") != 3:
        console.fail("std.rt strlen")

    # atomic add/load/compare_exchange
    counter.store(41)
    let prev = counter.add(1)
    if prev != 41 or counter.load() != 42:
        console.fail("counter add")
    var expected: uint = 42
    if not counter.compare_exchange(expected, 43):
        console.fail("counter compare_exchange success")
    if counter.load() != 43:
        console.fail("counter value after compare_exchange")
    expected = 1
    if counter.compare_exchange(expected, 44):
        console.fail("counter compare_exchange failure result")
    if expected != 43 or counter.load() != 43:  # lint: ignore(constant-condition)
        console.fail("counter expected updated on failure")

    # volatile read/write around a global and VGA text memory
    let word_ptr = ptr_of(mmio_word)
    unsafe: volatile_write(word_ptr, 0x1234ABCD)
    if unsafe: volatile_read(word_ptr) != 0x1234ABCD or mmio_word != 0x1234ABCD:
        console.fail("volatile global")
    let vga_addr: ptr_uint = 0xB8000
    let vga = unsafe: reinterpret[ptr[ushort]](vga_addr)
    unsafe: volatile_write(vga, ushort<-'O' | 0x0700)
    unsafe: volatile_write(vga + 1, ushort<-'K' | 0x0700)

    # low-level function attributes and heredoc assembly
    boot_note()
    naked_ret()
    if naked_add(20, 22) != 42:
        console.fail("naked_add")

    # in-bounds checked array access
    let arr: array[int, 2] = (10, 20)
    if arr[good_index()] != 20:
        console.fail("array in bounds")

    # @[interrupt] handler and software INT via std.arch IDT setup
    irq_hits.store(0)
    x86.install_idt(irq_probe, 0x21)
    unsafe: asm("int $0x21")
    if irq_hits.load() != 1:
        console.fail("interrupt handler")

    let dtp = DescriptorTablePtr(limit = 0xFFFF, base = 0)
    if dtp.limit != 0xFFFF:
        console.fail("packed struct")

    # C-owned boot data: page tables and stack are referenced by boot.S.
    let page_tables_addr = unsafe: reinterpret[ptr_uint](ptr_of(boot_page_tables))
    if (page_tables_addr & 4095) != 0:
        console.fail("page table alignment")

    # Same-module external var from boot.S, read and written.
    if asm_main_magic != 0x0F1E2D3C4B5A6978:
        console.fail("same-module external var read")
    asm_main_magic = 0x78695A4B3C2D1E0F
    if unsafe: volatile_read(ptr_of(asm_main_magic)) != 0x78695A4B3C2D1E0F:
        console.fail("same-module external var write")

    # Unreferenced @[used] data markers stay emitted in their sections and are
    # found through linker-script external variables (cross-module).
    let ro_start = unsafe: reinterpret[ptr_uint](ptr_of(abi.ro_keep_start))
    let ro_end = unsafe: reinterpret[ptr_uint](ptr_of(abi.ro_keep_end))
    if ro_end - ro_start < 4:
        console.fail("ro keep size")
    if (ro_start & 31) != 0:
        console.fail("ro keep alignment")
    if unsafe: read(ptr_of(abi.ro_keep_start)) != 0xCAFE1234:
        console.fail("ro keep value")

    let rw_start = unsafe: reinterpret[ptr_uint](ptr_of(abi.data_keep_start))
    let rw_end = unsafe: reinterpret[ptr_uint](ptr_of(abi.data_keep_end))
    if rw_end - rw_start < 4:
        console.fail("data keep size")
    if (rw_start & 15) != 0:
        console.fail("data keep alignment")
    if unsafe: read(ptr_of(abi.data_keep_start)) != 0x55AA1234:
        console.fail("data keep value")

    # External variables provided by boot.S / linker.ld, read and written
    # across modules.
    if abi.asm_boot_magic != 0x1122334455667788:
        console.fail("external var read")
    abi.asm_boot_magic = 0x8877665544332211
    if unsafe: volatile_read(ptr_of(abi.asm_boot_magic)) != 0x8877665544332211:
        console.fail("external var write")

    console.serial_puts("TESTS OK\n")
    console.exit_qemu(0)
