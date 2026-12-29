# timer.s - Intent to Silicon v0.4, RISC-V K230: the kernel timer.
#
# Before v0.4 the kernel got control back only when the application made a
# system call or faulted, so an endless loop in U-mode held the processor for
# ever. Now the supervisor timer (Sstc stimecmp) interrupts the application
# every 10 ms. The boot stage delegates only this interrupt to S-mode. The
# kernel counts the ticks since the application last entered the kernel;
# after RUN_LIMIT_S seconds without a system call it stops the application,
# exactly like a fault.
#
# The interrupt is only ever taken from U-mode: the kernel runs with
# sstatus.SIE clear, and in U-mode supervisor interrupts are always on
# (privileged spec 3.1.6.1), so the application cannot mask them. U-mode
# cannot read or write sie, stimecmp or the time CSR (scounteren = 0). The
# kernel uses no floating-point registers, so an interrupted calculator's
# FP state is left exactly as it was.

.include "platform.inc"

.section .text
.global timer_init, timer_start, timer_tick

# timer_init: no timer event until an application runs; let the supervisor
# timer interrupt through sie.
timer_init:
    li      t0, -1
    csrw    0x14d, t0                   # stimecmp: never
.ifndef MUT_NO_TIMER
    li      t0, SIE_STIE
    csrs    sie, t0
.endif
    ret

# timer_start: called each time an application is loaded and on every
# return from a system call: a full time budget, first tick in 10 ms. (So
# time spent waiting in the kernel, for example for a key press, never
# counts against the application.) Clobbers t0 and t1 only.
timer_start:
    la      t0, run_ticks
    sd      zero, 0(t0)
    rdtime  t0
    li      t1, TICK_STEPS
    add     t0, t0, t1
    csrw    0x14d, t0
    ret

# timer_tick -> a0 = 1 if the application has used up its time, else 0.
timer_tick:
    rdtime  t0
    li      t1, TICK_STEPS
    add     t0, t0, t1
    csrw    0x14d, t0                   # next tick; clears the pending interrupt
    la      t0, run_ticks
    ld      t1, 0(t0)
    addi    t1, t1, 1
    sd      t1, 0(t0)
    li      t2, RUN_LIMIT_TICKS
    sltu    a0, t1, t2
    xori    a0, a0, 1
    ret

.section .bss
.balign 8
.global run_ticks
run_ticks:  .space 8                    # ticks since the app last entered the kernel
