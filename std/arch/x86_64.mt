## x86_64 bare-metal/OS primitives: port I/O, interrupt flag control, halt,
## descriptor-table loads, control-register/ MSR access, and timestamp reads.
##
## This wrapper keeps the raw compiler-inline C support header in
## `std/c/x86_64_support.h`, so freestanding kernels written in Milk Tea do not
## need a package-local C `shim.c`.

import std.c.x86_64 as raw


public function inb(port: ushort) -> ubyte:
    return raw.mt_x86_inb(port)


public function outb(port: ushort, value: ubyte) -> void:
    raw.mt_x86_outb(port, value)


public function inw(port: ushort) -> ushort:
    return raw.mt_x86_inw(port)


public function outw(port: ushort, value: ushort) -> void:
    raw.mt_x86_outw(port, value)


public function inl(port: ushort) -> uint:
    return raw.mt_x86_inl(port)


public function outl(port: ushort, value: uint) -> void:
    raw.mt_x86_outl(port, value)


public function interrupts_disable() -> void:
    raw.mt_x86_cli()


public function interrupts_enable() -> void:
    raw.mt_x86_sti()


public function halt() -> void:
    raw.mt_x86_hlt()


public function pause() -> void:
    raw.mt_x86_pause()


public function read_cr3() -> ptr_uint:
    return raw.mt_x86_read_cr3()


public function write_cr3(value: ptr_uint) -> void:
    raw.mt_x86_write_cr3(value)


public function install_idt(handler: fn(frame: ptr[void]) -> void, vector: int) -> void:
    raw.mt_x86_install_idt(handler, vector)


public function load_idt(base: const_ptr[void], limit: ushort) -> void:
    raw.mt_x86_lidt(base, limit)


public function load_gdt(base: const_ptr[void], limit: ushort) -> void:
    raw.mt_x86_lgdt(base, limit)


public function load_task_register(selector: ushort) -> void:
    raw.mt_x86_ltr(selector)


public function read_msr(msr: uint) -> ulong:
    return raw.mt_x86_rdmsr(msr)


public function write_msr(msr: uint, value: ulong) -> void:
    raw.mt_x86_wrmsr(msr, value)


public function read_tsc() -> ulong:
    return raw.mt_x86_rdtsc()


public function io_wait() -> void:
    raw.mt_x86_io_wait()
