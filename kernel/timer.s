// timer.s - Layer 3 kernel timer (v0.4).
// Justification: before v0.4 the kernel got control back only when the
// application made a system call or faulted, so an endless loop at EL0 held
// the processor for ever. Now the EL1 virtual timer interrupts the
// application every 10 ms. The kernel counts the ticks since the
// application last entered the kernel; after RUN_LIMIT_S seconds without a
// system call it stops the application, exactly like a fault.
//
// The timer interrupt can only be taken at EL0: the kernel always runs with
// interrupts masked (PSTATE.I is set on every exception entry and the kernel
// never clears it), so kernel code is never interrupted. EL0 cannot mask
// interrupts (SCTLR_EL1.UMA = 0) and cannot touch the timer (CNTKCTL_EL1 = 0).

.include "platform.inc"

.section .text

// timer_init: called once from kernel_main with the MMU still off (so the
// local interrupt controller needs no mapping). Works out the tick length
// from the counter frequency and routes the core 0 virtual timer to IRQ.
.global timer_init
timer_init:
    mrs     x0, cntfrq_el0
    cbnz    x0, 1f
    ldr     x0, =CNTFRQ_DEFAULT
1:  ldr     x1, =timer_freq
    str     x0, [x1]
    mov     x2, #TICK_HZ
    udiv    x0, x0, x2
    ldr     x1, =tick_interval
    str     x0, [x1]
    msr     cntv_ctl_el0, xzr           // off until an application runs
    isb
    ldr     x1, =LOCAL_BASE
    mov     w2, #LOCAL_CNTV_IRQ
    str     w2, [x1, #LOCAL_TIMER_CNTL0]
    ret

// timer_start: called just before the application is entered at EL0 and
// on every return from a system call: a full time budget, first tick in
// 10 ms. (So time spent waiting in the kernel, for example for a key press,
// never counts against the application.) Clobbers x0 only.
.global timer_start
timer_start:
    ldr     x0, =run_ticks
    str     xzr, [x0]
    ldr     x0, =tick_interval
    ldr     x0, [x0]
    msr     cntv_tval_el0, x0
    mov     x0, #1                      // ENABLE, interrupt not masked
    msr     cntv_ctl_el0, x0
    isb
    ret

// timer_tick -> x0 = 1 if the application has used up its time, else 0.
// Called from the EL0 IRQ vector when CNTV_CTL_EL0.ISTATUS is set.
.global timer_tick
timer_tick:
    ldr     x0, =tick_interval
    ldr     x0, [x0]
    msr     cntv_tval_el0, x0           // next tick; clears the condition
    isb
    ldr     x1, =ticks_total
    ldr     x2, [x1]
    add     x2, x2, #1
    str     x2, [x1]
    ldr     x1, =run_ticks
    ldr     x2, [x1]
    add     x2, x2, #1
    str     x2, [x1]
    cmp     x2, #RUN_LIMIT_TICKS
    cset    x0, hs
    ret

// timer_stop(x0 = exception frame): the application ran RUN_LIMIT_S seconds
// at EL0 without a system call. Report it and terminate the application
// through the same path as a fault. Does not return.
.global timer_stop
timer_stop:
    mov     x19, x0
    msr     cntv_ctl_el0, xzr
    isb
    ldr     x0, =msg_tstop
    bl      kputs
    ldr     x0, =app_name
    bl      kputs
    ldr     x0, =msg_tstop2
    bl      kputs
    mov     x0, #RUN_LIMIT_S
    bl      kput_dec
    ldr     x0, =msg_tstop3
    bl      kputs
    ldr     x0, [x19, #FRAME_ELR]
    bl      kput_hex
    mov     w0, #10
    bl      kputc
    mov     x0, #1
    mov     x1, #0
    b       app_terminated

// timer_report: the boot line that says the timer is on.
.global timer_report
timer_report:
    stp     x29, x30, [sp, #-16]!
    ldr     x0, =msg_timer
    bl      kputs
    ldr     x0, =timer_freq
    ldr     x0, [x0]
    bl      kput_dec
    ldr     x0, =msg_timer2
    bl      kputs
    mov     x0, #RUN_LIMIT_S
    bl      kput_dec
    ldr     x0, =msg_timer3
    bl      kputs
    ldp     x29, x30, [sp], #16
    ret

.section .rodata
msg_timer:   .asciz "Timer enabled\n  EL1 virtual timer, 100 ticks per second from the "
msg_timer2:  .asciz " Hz counter: an application that runs "
msg_timer3:  .asciz " s at EL0 without a system call is stopped\n"
msg_tstop:   .asciz "[kernel] timer: '"
msg_tstop2:  .asciz "' ran "
msg_tstop3:  .asciz " s at EL0 without a system call, stopped at ELR="

.section .bss, "aw", %nobits
.balign 8
.global ticks_total, run_ticks
timer_freq:     .skip 8
tick_interval:  .skip 8
ticks_total:    .skip 8                 // ticks taken since boot
run_ticks:      .skip 8                 // ticks since the app last entered the kernel
