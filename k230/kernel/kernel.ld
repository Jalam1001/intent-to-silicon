/* kernel.ld - Intent to Silicon v0.2 K230 system image layout.
 * The whole image is loaded by QEMU (-bios) at DDR address 0 and runs from
 * there; the kernel is identity mapped, so no relocation is needed. */
OUTPUT_ARCH(riscv)
ENTRY(_boot)
SECTIONS
{
    . = 0x0;
    .boot : { KEEP(*(.boot)) }
    ASSERT(. <= 0x1000 - 256, "boot stage too large for its 4 KiB region (keep 256 B for its stack)")
    . = 0x1000;
    __ktext_start = .;
    .text : { KEEP(*(.text.kentry)) *(.text .text.*) }
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) }
    . = ALIGN(8);
    __image_end = .;
    /DISCARD/ : { *(.data .data.* .sdata .sdata.* .riscv.attributes .comment .note*) }
    ASSERT(__image_end <= 0x10000, "kernel image must end below 0x10000 (.bss is fixed there)")
    . = 0x10000;
    __kbss_start = .;
    .bss (NOLOAD) : { KEEP(*(.bss.canary)) *(.bss .bss.* .sbss .sbss.* COMMON) }
    . = ALIGN(4096);
    __kbss_end = .;
}
