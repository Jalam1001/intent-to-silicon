/* kernel.ld - BOOT0 image layout in H616 on-chip SRAM, see platform.inc */
ENTRY(_start)
SECTIONS
{
    . = 0x20000;
    __kernel_start = .;
    .text : { KEEP(*(.text.boot)) *(.text .text.*) }
    . = ALIGN(4096);
    __text_end = .;
    .rodata : { *(.rodata .rodata.*) }
    __image_end = .;
    . = ALIGN(4096);
    __rodata_end = .;
    .data : { *(.data .data.*) }
    ASSERT(SIZEOF(.data) == 0, "kernel must not have initialized .data")
    ASSERT(__rodata_end <= 0x2C000, "BOOT0 exceeds 48 KiB (0x20000-0x2BFFF)")

    . = 0x2C000;
    .bss (NOLOAD) : {
        __bss_start = .;
        *(.bss.canary)
        *(.bss .bss.*) *(COMMON)
        . = ALIGN(4096);
        __bss_end = .;
    }
    ASSERT(__bss_end <= 0x2D000, "kernel .bss too large")

    __kstack_guard  = 0x2D000;
    __kstack_bottom = 0x2E000;
    __kstack_top    = 0x30000;
    __pt_start      = 0x30000;
    __pt_end        = 0x33000;

    /DISCARD/ : { *(.comment) *(.note*) }
}
