external

include "x86_64_support.h"


external function mt_x86_inb(port: ushort) -> ubyte
external function mt_x86_outb(port: ushort, value: ubyte) -> void
external function mt_x86_inw(port: ushort) -> ushort
external function mt_x86_outw(port: ushort, value: ushort) -> void
external function mt_x86_inl(port: ushort) -> uint
external function mt_x86_outl(port: ushort, value: uint) -> void
external function mt_x86_cli() -> void
external function mt_x86_sti() -> void
external function mt_x86_hlt() -> void
external function mt_x86_pause() -> void
external function mt_x86_read_cr3() -> ptr_uint
external function mt_x86_write_cr3(value: ptr_uint) -> void
external function mt_x86_install_idt(handler: fn(frame: ptr[void]) -> void, vector: int) -> void
external function mt_x86_lidt(base: const_ptr[void], limit: ushort) -> void
external function mt_x86_lgdt(base: const_ptr[void], limit: ushort) -> void
external function mt_x86_ltr(selector: ushort) -> void
external function mt_x86_rdmsr(msr: uint) -> ulong
external function mt_x86_wrmsr(msr: uint, value: ulong) -> void
external function mt_x86_rdtsc() -> ulong
external function mt_x86_io_wait() -> void
