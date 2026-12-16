## External symbols provided by boot.S and linker.ld for the QEMU smoke kernel.


external var asm_boot_magic: ulong


external var ro_keep_start: uint = c"__rodata_keep_start"


external var ro_keep_end: uint = c"__rodata_keep_end"


external var data_keep_start: uint = c"__data_keep_start"


external var data_keep_end: uint = c"__data_keep_end"
