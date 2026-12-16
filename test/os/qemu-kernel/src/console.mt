## Minimal COM1 console helpers for the QEMU OS smoke kernel.

import std.arch.x86_64 as x86


function serial_putc(ch: ubyte) -> void:
    while (x86.inb(0x3FD) & 0x20) == 0:
        x86.pause()
    x86.outb(0x3F8, ch)


public function serial_init() -> void:
    x86.outb(0x3F9, 0x00)
    x86.outb(0x3FB, 0x80)
    x86.outb(0x3F8, 0x01)
    x86.outb(0x3F9, 0x00)
    x86.outb(0x3FB, 0x03)
    x86.outb(0x3FA, 0xC7)
    x86.outb(0x3FC, 0x0B)


public function serial_puts(text: str) -> void:
    var i: ptr_uint = 0
    while i < text.len:
        let b = unsafe: ubyte<-text.data[i]
        serial_putc(b)
        i += 1


public function exit_qemu(code: int) -> void:
    x86.outb(0x501, ubyte<-code)
    while true:
        x86.halt()


public function fail(what: str) -> void:
    serial_puts("FAIL:")
    serial_puts(what)
    serial_puts("\n")
    exit_qemu(3)
