/* app.ld - EL0 application layout. RX segment (header, code, read-only
   data) starts at USER_BASE 0x34000; RW segment (data, bss) follows on the next page.
   __rx_size is the RX byte count without page padding: build.sh packs RX and
   .data back to back and the kernel pads RX to its page with zeros when it loads it. */
ENTRY(_app_start)
SECTIONS
{
    . = 0x34000;
    .text : { KEEP(*(.app_header)) *(.text .text.*) *(.rodata .rodata.*) }
    __rx_file_end = .;
    . = ALIGN(4096);
    __rx_end = .;
    .data : { *(.data .data.*) }
    __data_end = .;
    .bss (NOLOAD) : { *(.bss .bss.*) *(COMMON) }
    . = ALIGN(4096);
    __rw_end = .;
    __rx_size   = __rx_file_end - 0x34000;
    __rw_filesz = __data_end - __rx_end;
    __rw_memsz  = __rw_end - __rx_end;
    /DISCARD/ : { *(.comment) *(.note*) }
}
