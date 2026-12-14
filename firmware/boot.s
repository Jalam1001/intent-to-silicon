// boot.s - Layer 2: boot stage for the Raspberry Pi 3 Model B.
//
// On real hardware the closed VideoCore firmware (bootcode.bin, start.elf)
// loads this image to 0x80000, parks cores 1-3 on the spin table at 0xD8 and
// starts core 0 at EL2. Under QEMU -M raspi3b, QEMU performs those same steps
// itself. Everything from here on is our own code.
//
// This stage: parks any secondary core that reaches it, leaves EL3/EL2 for
// EL1 (where the kernel runs), sets a known SCTLR_EL1, sets the kernel stack,
// zeroes kernel memory, brings up the serial console, reports, and jumps to
// the kernel.

.include "platform.inc"

.section .text.boot, "ax"
.global _start
_start:
    mrs     x1, mpidr_el1
    and     x1, x1, #0xFF
    cbz     x1, primary
park:                                   // secondary cores never run the system
    wfe
    b       park

primary:
    mrs     x19, CurrentEL
    lsr     x19, x19, #2
    and     x19, x19, #3                // x19 = exception level at entry
    cmp     x19, #3
    b.ne    from_el2

    // EL3 -> EL2 (only if a platform starts us at EL3)
    ldr     x0, =0x5B1                  // SCR_EL3: NS, RES1, SMD, HCE, RW
    msr     scr_el3, x0
    mov     x0, #0x3C9                  // EL2h, DAIF masked
    msr     spsr_el3, x0
    adr     x0, from_el2
    msr     elr_el3, x0
    eret

from_el2:
    mrs     x0, CurrentEL
    lsr     x0, x0, #2
    and     x0, x0, #3
    cmp     x0, #2
    b.ne    at_el1

    // EL2 -> EL1
    mov     x0, #(1 << 31)              // HCR_EL2.RW: EL1 is AArch64
    msr     hcr_el2, x0
    mrs     x0, cnthctl_el2
    orr     x0, x0, #3                  // EL1 may use the physical counter
    msr     cnthctl_el2, x0
    msr     cntvoff_el2, xzr
    mov     x0, #0x33FF                 // CPTR_EL2: no traps to EL2
    msr     cptr_el2, x0
    msr     hstr_el2, xzr
    mrs     x0, midr_el1
    msr     vpidr_el2, x0
    mrs     x0, mpidr_el1
    msr     vmpidr_el2, x0
    ldr     x0, =0x30D00800             // SCTLR_EL1: MMU/caches off, RES1 bits
    msr     sctlr_el1, x0
    mov     x0, #0x3C5                  // EL1h, DAIF masked
    msr     spsr_el2, x0
    adr     x0, at_el1
    msr     elr_el2, x0
    eret

at_el1:
    ldr     x0, =0x30D00800
    msr     sctlr_el1, x0
    isb
    ldr     x0, =__kstack_top
    mov     sp, x0

    // zero kernel .bss, stack and translation tables
    ldr     x0, =__bss_start
    ldr     x1, =__bss_end
    bl      zero_range
    ldr     x0, =__kstack_bottom
    ldr     x1, =__kstack_top
    bl      zero_range
    ldr     x0, =__pt_start
    ldr     x1, =__pt_end
    bl      zero_range

    bl      uart_init

    ldr     x0, =boot_banner
    bl      kputs
    ldr     x0, =boot_msg1
    bl      kputs
    mov     x0, x19
    bl      kput_dec
    ldr     x0, =boot_msg2
    bl      kputs
    mrs     x0, CurrentEL
    lsr     x0, x0, #2
    and     x0, x0, #3
    bl      kput_dec
    ldr     x0, =boot_msg3
    bl      kputs

    mov     x0, x19
    b       kernel_main

// zero_range(x0 = start, x1 = end), both 8-byte aligned
.global zero_range
zero_range:
    cmp     x0, x1
    b.hs    1f
    str     xzr, [x0], #8
    b       zero_range
1:  ret

.section .rodata
boot_banner:
    .ascii  "\nIntent to Silicon v"
    .include "version.inc"
    .asciz  "\n\n"
boot_msg1:
    .asciz  "Firmware initialized\n  boot stage (ARM64 assembly): entered at EL"
boot_msg2:
    .asciz  ", switched to EL"
boot_msg3:
    .asciz  " on core 0, cores 1-3 parked, PL011 UART0 at 115200 8N1\n"
