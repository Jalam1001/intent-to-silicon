/* chat.ld - layout of the v0.7 chat app (like applications/lib/app.ld, with
 * the C compiler's section names). Code and read-only data start at
 * USER_BASE (header first); data and .bss start on the next page. */
OUTPUT_ARCH(riscv)
ENTRY(_app_start)
SECTIONS
{
    . = 0x40000000;
    .app_header : { KEEP(*(.app_header)) }
    .text : { *(.text .text.*) }
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) }
    __rx_size = . - 0x40000000;
    . = ALIGN(4096);
    __rw_start = .;
    .data : { *(.data .data.*) __global_pointer$ = . + 0x800; *(.sdata .sdata.*) }
    __rw_filesz = . - __rw_start;
    .bss : { *(.sbss .sbss.* .bss .bss.* COMMON) }
    . = ALIGN(8);
    __rw_memsz = . - __rw_start;
    /DISCARD/ : { *(.riscv.attributes .comment .note* .eh_frame* .debug*) }
}
