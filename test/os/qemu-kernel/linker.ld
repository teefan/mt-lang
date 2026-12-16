ENTRY(_start)
SECTIONS {
    . = 1M;
    .text : {
        KEEP(*(.multiboot))
        *(.text.entry)
        *(.text.boot)
        *(.text.stub)
        *(.text*)
    }
    .rodata : {
        __rodata_keep_start = .;
        *(.rodata.keep)
        __rodata_keep_end = .;
        *(.rodata*)
    }
    .data : {
        __data_keep_start = .;
        *(.data.keep)
        __data_keep_end = .;
        *(.data*)
    }
    .bss : {
        . = ALIGN(4096);
        *(.bss.page_tables)
        *(.bss.stack)
        *(.bss*) *(COMMON)
    }
}
