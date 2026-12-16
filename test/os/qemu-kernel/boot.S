# Multiboot 1 entry for a 64-bit Milk Tea kernel.
#
# QEMU's `-kernel` Multiboot loader accepts ELF32/EM_386 only.  The package is
# linked as ELF64, then converted with `objcopy -O elf32-i386`; this entry runs
# in 32-bit protected mode, builds identity page tables, enables long mode, and
# enters the 64-bit C ABI at `_start64`.
#
# The page tables and kernel stack are owned by src/main.mt and exposed to this
# assembly through `@[link_name(...)]` aliases (`boot_page_tables`,
# `kernel_stack`).

.section .multiboot, "a"
.align 4
.long 0x1BADB002
.long 0x00000000
.long -(0x1BADB002 + 0x00000000)

.section .text.entry, "ax"
.global _start
.type _start, @function
.code32
_start:
    cli
    cld

    # Zero the four 4 KiB page tables owned by src/main.mt (16 KiB total).
    lea boot_page_tables, %edi
    xor %eax, %eax
    mov $(4096 * 4 / 4), %ecx
    rep stosl

    # PML4[0] -> PDPT
    lea boot_page_tables, %eax
    lea boot_page_tables + 4096, %ebx
    or $0x3, %ebx
    mov %ebx, (%eax)

    # PDPT[0] -> PD
    lea boot_page_tables + 4096, %eax
    lea boot_page_tables + 8192, %ebx
    or $0x3, %ebx
    mov %ebx, (%eax)

    # PD[0] -> PT
    lea boot_page_tables + 8192, %eax
    lea boot_page_tables + 12288, %ebx
    or $0x3, %ebx
    mov %ebx, (%eax)

    # 512 x 4 KiB identity pages covering the first 2 MiB.
    lea boot_page_tables + 12288, %edi
    mov $0x3, %eax
    mov $512, %ecx
1:
    mov %eax, (%edi)
    movl $0, 4(%edi)
    add $0x1000, %eax
    add $8, %edi
    loop 1b

    # CR3 = PML4, CR4.PAE = 1, EFER.LME = 1, then CR0.PG | PE = 1.
    lea boot_page_tables, %eax
    mov %eax, %cr3
    mov %cr4, %eax
    or $0x20, %eax
    mov %eax, %cr4
    mov $0xC0000080, %ecx
    rdmsr
    or $0x100, %eax
    wrmsr
    lgdt gdt64_desc
    mov %cr0, %eax
    or $0x80000001, %eax
    mov %eax, %cr0

    ljmp $0x08, $_start64

.code64
_start64:
    mov $0x10, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    xor %ax, %ax
    mov %ax, %fs
    mov %ax, %gs
    lea kernel_stack + 16384(%rip), %rsp
    call kernel_main
2:
    cli
    hlt
    jmp 2b

.section .rodata
.align 8
gdt64:
    .quad 0x0000000000000000
    .quad 0x00AF9A000000FFFF
    .quad 0x00CF92000000FFFF
gdt64_end:
gdt64_desc:
    .word gdt64_end - gdt64 - 1
    .long gdt64

.section .data, "aw"
.align 8
.global asm_boot_magic
asm_boot_magic:
    .quad 0x1122334455667788
.global asm_main_magic
asm_main_magic:
    .quad 0x0F1E2D3C4B5A6978

.section .note.GNU-stack, "", @progbits
