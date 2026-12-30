# boot_rv.S - spike: M-mode start on QEMU k230 (C908 hart 0). FPU on, stack, call bm_main.
.section .text.boot, "ax"
.global _start
_start:
    csrr    t0, mhartid
    bnez    t0, 1f
    li      sp, 0x00800000
    li      t0, (1 << 13)          # mstatus.FS = Initial
    csrs    mstatus, t0
    csrw    fcsr, zero
    la      t0, __bss_start
    la      t1, __bss_end
2:  bgeu    t0, t1, 3f
    sd      zero, 0(t0)
    addi    t0, t0, 8
    j       2b
3:  call    bm_main
1:  wfi
    j       1b
