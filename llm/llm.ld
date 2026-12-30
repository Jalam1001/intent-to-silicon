/* llm.ld - EL0 layout of the language model application (like
   applications/lib/app.ld, with the compiler's section names). */
ENTRY(_app_start)
SECTIONS
{
    . = 0x200000;
    .text : { KEEP(*(.app_header)) *(.text .text.*) *(.rodata .rodata.*) . = ALIGN(4096); }
    . = ALIGN(4096);
    __rx_end = .;
    .data : { *(.data .data.*) *(.sdata .sdata.*) }
    __data_end = .;
    .bss (NOLOAD) : { *(.bss .bss.*) *(.sbss .sbss.*) *(COMMON) }
    . = ALIGN(4096);
    __rw_end = .;
    __rx_size   = __rx_end - 0x200000;
    __rw_filesz = __data_end - __rx_end;
    __rw_memsz  = __rw_end - __rx_end;
    /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame*) *(.got*) }
}
