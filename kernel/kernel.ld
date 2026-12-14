/* kernel.ld - fixed memory layout, see kernel/platform.inc */
ENTRY(_start)
SECTIONS
{
    . = 0x80000;
    __kernel_start = .;
    .text : { KEEP(*(.text.boot)) *(.text .text.*) }
    . = ALIGN(4096);
    __text_end = .;
    .rodata : { *(.rodata .rodata.*) }
    . = ALIGN(4096);
    __rodata_end = .;
    .data : { *(.data .data.*) }
    ASSERT(SIZEOF(.data) == 0, "kernel must not have initialized .data")
    ASSERT(__rodata_end <= 0x100000, "kernel text+rodata exceed 0x100000")

    . = 0x100000;
    .bss (NOLOAD) : {
        __bss_start = .;
        *(.bss.canary)
        *(.bss .bss.*) *(COMMON)
        . = ALIGN(4096);
        __bss_end = .;
    }
    ASSERT(__bss_end <= 0x1E0000, "kernel .bss too large")

    __kstack_guard  = 0x1E0000;
    __kstack_bottom = 0x1E1000;
    __kstack_top    = 0x1E5000;
    __pt_start      = 0x1F0000;
    __pt_end        = 0x1F4000;

    /DISCARD/ : { *(.comment) *(.note*) }
}
