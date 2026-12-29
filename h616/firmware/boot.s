// boot.s - Layer 2: boot stage (BOOT0) for the Orange Pi Zero 2 (Allwinner H616).
//
// The H616 boot ROM reads BOOT0 from 8 KiB into the microSD card, checks the
// eGON header (magic, length, checksum), copies it to SRAM A1 at 0x20000 and
// jumps, in AArch32, to the target of the branch in the header's first word.
// A 64-bit BOOT0 must then switch to AArch64: the AArch32 stub below writes
// the AArch64 entry address to the RVBAR mapping and requests a warm reset
// through RMR, the same mechanism U-Boot's sunxi SPL uses (RVBAR mapping
// 0x09010040 for the H6/H616 generation). The core then restarts in AArch64
// at EL3 at that address. Under QEMU -M orangepi-zero2 the boot ROM model
// starts the core directly in that state (QEMU models RMR as read-only), so
// the AArch32 stub runs only on real hardware, where it is untested.
//
// From the AArch64 entry this stage parks any secondary core, sets the
// counter frequency, allows FP/SIMD below EL3, leaves EL3/EL2 for EL1 (where
// the kernel runs), sets the kernel stack, zeroes kernel memory, brings up
// the serial console, reports, and jumps to the kernel. No firmware files
// and no DRAM: everything runs from on-chip SRAM.

.include "platform.inc"

.section .text.boot, "ax"
.global _start
_start:                                 // eGON BOOT0 header (0x60 bytes)
    .word   0xea000016                  // AArch32 "b 0x60": over the header
    .ascii  "eGON.BT0"
    .word   0x5f0a6c39                  // checksum: filled in by tools/mkegon.py
    .word   0                           // length:   filled in by tools/mkegon.py
    .ascii  "SPL"
    .byte   2                           // SPL header version
    .space  0x60 - (. - _start), 0      // rest of the header, boot_media at 0x28

.global boot_entry
boot_entry:                             // 0x20060, BOOT0 entry in both states
    tst     x0, x0                      // = 0xea00001f, AArch32 "b boot_entry+0x84"
    b       a64_entry
    .space  0x84 - (. - boot_entry), 0
aarch32_switch:                         // AArch32 (hand-encoded, real hardware only)
    .word   0xe59f1020                  // ldr  r1, [pc, #32]    RVBAR mapping
    .word   0xe59f0020                  // ldr  r0, [pc, #32]    AArch64 entry
    .word   0xe5810000                  // str  r0, [r1]
    .word   0xf57ff04f                  // dsb  sy
    .word   0xf57ff06f                  // isb  sy
    .word   0xe3a00003                  // mov  r0, #3           RMR: AA64 | warm reset request
    .word   0xee0c0f50                  // mcr  p15, 0, r0, c12, c0, 2
    .word   0xf57ff06f                  // isb  sy
    .word   0xe320f003                  // 1: wfi
    .word   0xeafffffd                  // b    1b
    .word   0x09010040                  // RVBAR_EL3 mapping (C0_CPUX_CFG)
    .word   boot_entry

a64_entry:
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

    // EL3 owns the counter frequency and the FP/SIMD trap
    ldr     x0, =CNTFRQ_HZ
    msr     cntfrq_el0, x0
    msr     cptr_el3, xzr               // no FP/SIMD traps to EL3
    // v0.4: core 0's private interrupts (the timers) become Group 1, so the
    // non-secure EL1 kernel can enable and acknowledge its timer interrupt,
    // and the priority mask is opened (a non-secure write to GICC_PMR is
    // ignored while the mask holds a secure priority). Only secure accesses
    // can do either.
    ldr     x0, =GICD_BASE
    mov     w1, #-1
    str     w1, [x0, #GICD_IGROUPR0]
    ldr     x0, =GICC_BASE
    mov     w1, #0xFF
    str     w1, [x0, #GICC_PMR]
    // EL3 -> EL2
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
    .asciz  "Firmware initialized\n  BOOT0 (ARM64 assembly) from the H616 boot ROM: entered at EL"
boot_msg2:
    .asciz  ", switched to EL"
boot_msg3:
    .asciz  " on core 0, cores 1-3 parked, H616 UART0 (16550) at 115200 8N1\n"
