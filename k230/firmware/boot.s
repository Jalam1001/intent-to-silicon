# boot.s - Intent to Silicon v0.2, RISC-V K230: layer 1, the M-mode boot stage.
#
# QEMU's k230 machine resets the C908 core into its boot ROM, which jumps to
# the image given with -bios (loaded at DDR address 0) in machine mode.
# This stage is the only code that ever runs in M-mode. It:
#   1. sets up UART0 (8N1, FIFOs on) and prints one line,
#   2. programs PMP so S- and U-mode cannot touch this boot region at all,
#      can use only the first 2 MiB of DDR, and can reach UART0 and nothing
#      else (no watchdog, timers, interrupt controllers or other devices),
#   3. delegates exceptions and the supervisor timer interrupt to S-mode,
#      lets S-mode read the time CSR and program its timer (Sstc, v0.4),
#   4. drops to S-mode at the kernel entry with mret.
# Afterwards it serves one SBI call from the kernel: SRST (system reset).
# It arms the watchdog, which resets the chip; QEMU run with -no-reboot exits.

.include "platform.inc"

.section .boot, "ax"
.global _boot
_boot:
    rdtime  s1                          # time at entry (10 MHz), passed to the kernel
    csrr    t0, mhartid
    bnez    t0, park                    # the k230 machine has one hart; be safe
    li      sp, BOOT_STACK_TOP
    csrw    mscratch, sp                # M-mode trap stack
    la      t0, m_trap
    csrw    mtvec, t0
    csrw    mie, zero

    # UART0: 8N1, divisor 27 (115200 baud from the 50 MHz UART clock on the
    # real chip; QEMU ignores the divisor), FIFOs enabled and cleared.
    li      t0, UART0_BASE
    sw      zero, UART_IER(t0)
    li      t1, 0x80
    sw      t1, UART_LCR(t0)
    li      t1, 27
    sw      t1, UART_DLL(t0)
    sw      zero, UART_DLM(t0)
    li      t1, 0x03
    sw      t1, UART_LCR(t0)
    li      t1, 0x07
    sw      t1, UART_FCR(t0)
    li      t1, 0x03
    sw      t1, UART_MCR(t0)

    la      a0, msg_boot
    call    m_puts

    # PMP (NAPOT regions; the lowest-numbered matching entry wins, and an
    # S/U access that matches no entry fails):
    #   entry 0: boot region [0, BOOT_SIZE)        no access for S/U
    #   entry 1: DDR [0, 2 MiB)                    RWX for S/U (page tables refine it)
    #   entry 2: UART0 [0x91400000, +4 KiB)        RW  for S/U
    li      t0, (BOOT_SIZE / 2 - 1) >> 2
    csrw    pmpaddr0, t0
    li      t0, (RAM_WINDOW_SIZE / 2 - 1) >> 2
    csrw    pmpaddr1, t0
    li      t0, (UART0_BASE + 0x7FF) >> 2
    csrw    pmpaddr2, t0
    li      t0, 0x1B1F18                # cfg2=NAPOT|R|W, cfg1=NAPOT|R|W|X, cfg0=NAPOT
.ifdef I2S_LLM
    # v0.7 chat image: entry 3: arena [0x30000000, +256 MiB) RW, entry 4:
    # model region [0x40000000, +1 GiB) read-only, for S/U
    li      t1, (ARENA_PA + ARENA_SIZE / 2 - 1) >> 2
    csrw    pmpaddr3, t1
    li      t1, (MODEL_INFO_PA + MODEL_REGION / 2 - 1) >> 2
    csrw    pmpaddr4, t1
    li      t0, 0x191B1B1F18            # cfg4=NAPOT|R, cfg3=NAPOT|R|W, then as above
.endif
.ifdef MUT_PMP_OPEN
    li      t0, 0x1B1F1F                # test-only mutant: boot region open (RWX)
.endif
    csrw    pmpcfg0, t0

    # Delegate to S-mode: misaligned, access faults, illegal instruction,
    # breakpoint, ecall from U-mode and page faults. Ecall from S-mode
    # (the SBI call) stays here. The only interrupt used is the supervisor
    # timer (v0.4): it is delegated to S-mode, and menvcfg.STCE lets S-mode
    # program it through the stimecmp CSR (Sstc).
    li      t0, 0xB1FF
    csrw    medeleg, t0
.ifdef MUT_NO_STI_DELEG
    csrw    mideleg, zero               # test-only mutant: timer not delegated
.else
    li      t0, (1 << 5)                # STI: supervisor timer interrupt
    csrw    mideleg, t0
.endif
    li      t0, 1
    slli    t0, t0, 63                  # menvcfg.STCE
    csrs    0x30a, t0
    li      t0, 2                       # S-mode may read the time CSR (not cycle/instret)
    csrw    mcounteren, t0              # (TM also opens stimecmp to S-mode)

    # mret target: S-mode (MPP=01), FP unit on (FS=Initial), MMU off.
    li      t0, (3 << 11)
    csrc    mstatus, t0
    li      t0, (1 << 11) | (1 << 13)
    csrs    mstatus, t0
    csrw    satp, zero
    la      t0, _kentry
    csrw    mepc, t0
    li      a0, 0
    mv      a1, s1
    mret

park:
    wfi
    j       park

# ---------------------------------------------------------------- M-mode trap
.balign 4
m_trap:
    csrrw   sp, mscratch, sp
    addi    sp, sp, -32
    sd      t0, 0(sp)
    sd      t1, 8(sp)
    sd      ra, 16(sp)
    csrr    t0, mcause
    li      t1, 9                       # environment call from S-mode
    bne     t0, t1, m_unexpected
    li      t1, SBI_EXT_SRST
    beq     a7, t1, m_reset
    li      a0, SBI_ERR_NOT_SUPPORTED
    li      a1, 0
    csrr    t0, mepc
    addi    t0, t0, 4
    csrw    mepc, t0
    ld      t0, 0(sp)
    ld      t1, 8(sp)
    ld      ra, 16(sp)
    addi    sp, sp, 32
    csrrw   sp, mscratch, sp
    mret

m_unexpected:
    la      a0, msg_trap
    call    m_puts
    csrr    a0, mcause
    call    m_puthex
    la      a0, msg_at
    call    m_puts
    csrr    a0, mepc
    call    m_puthex
m_reset:
    la      a0, msg_reset
    call    m_puts
    li      t0, WDT0_BASE
    sw      zero, WDT_TORR(t0)          # timeout 2^16 ticks of 32768 Hz = 2 s
    li      t1, 1
    sw      t1, WDT_CR(t0)              # enable, reset mode
1:  wfi
    j       1b

# ---------------------------------------------------------------- M-mode UART
m_puts:
    li      t0, UART0_BASE
1:  lbu     t1, 0(a0)
    beqz    t1, 3f
2:  lw      t2, UART_LSR(t0)
    andi    t2, t2, LSR_THRE
    beqz    t2, 2b
    sw      t1, UART_THR(t0)
    addi    a0, a0, 1
    j       1b
3:  ret

m_puthex:                               # a0 = value, 16 hex digits
    li      t0, UART0_BASE
    li      t3, 60
1:  srl     t1, a0, t3
    andi    t1, t1, 15
    addi    t1, t1, '0'
    li      t2, '9'
    ble     t1, t2, 2f
    addi    t1, t1, 'a' - '9' - 1
2:  lw      t2, UART_LSR(t0)
    andi    t2, t2, LSR_THRE
    beqz    t2, 2b
    sw      t1, UART_THR(t0)
    addi    t3, t3, -4
    bgez    t3, 1b
    ret

msg_boot:  .asciz "[boot] M-mode: PMP set, traps delegated, entering S-mode kernel\r\n"
msg_trap:  .asciz "\r\n[boot] unexpected M-mode trap, mcause 0x"
msg_at:    .asciz " mepc 0x"
msg_reset: .asciz "[boot] reset requested: watchdog armed (2 s)\r\n"
