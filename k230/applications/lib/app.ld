/* app.ld - layout of a K230 U-mode application. Code and read-only data
 * start at USER_BASE (header first); data and .bss start on the next page.
 * build.sh packs the two parts back to back in the system image. */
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
    .data : { *(.data .data.* .sdata .sdata.*) }
    __rw_filesz = . - __rw_start;
    .bss : { *(.bss .bss.* .sbss .sbss.* COMMON) }
    . = ALIGN(8);
    __rw_memsz = . - __rw_start;
    /DISCARD/ : { *(.riscv.attributes .comment .note*) }
}
