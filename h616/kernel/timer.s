// timer.s - Layer 3 kernel timer (v0.4), Orange Pi Zero 2 (H616).
// Justification: before v0.4 the kernel got control back only when the
// application made a system call or faulted, so an endless loop at EL0 held
// the processor for ever. Now the EL1 virtual timer interrupts the
// application every 10 ms through the GIC-400. The kernel counts the ticks
// since the application last entered the kernel; after RUN_LIMIT_S seconds
// without a system call it stops the application, exactly like a fault.
//
// The interrupt can only be taken at EL0: the kernel always runs with
// interrupts masked (PSTATE.I is set on every exception entry and the kernel
// never clears it). EL0 cannot mask interrupts (SCTLR_EL1.UMA = 0), cannot
// touch the timer (CNTKCTL_EL1 = 0) and cannot reach the GIC (kernel-only
// device memory). The kernel uses no FP/SIMD registers, so an interrupted
// calculator's FP state is left exactly as it was.
// The boot stage (EL3) puts core 0's private interrupts in Group 1, so this
// non-secure EL1 kernel can configure and acknowledge them.

.include "platform.inc"

.section .text

// timer_init: called once from kernel_main, MMU on (the GIC is in the
// kernel-only device block). GIC distributor and CPU interface on, timer
// interrupt enabled. The tick is CNTFRQ_HZ / TICK_HZ counter steps: the boot
// stage programs CNTFRQ_EL0 to the H616's 24 MHz, so the kernel uses the
// constant (this keeps the kernel's code inside two 4 KiB pages).
.global timer_init
timer_init:
    msr     cntv_ctl_el0, xzr           // off until an application runs
    isb
    ldr     x1, =GICD_BASE
    mov     w2, #0xA0                   // priority (non-secure view)
    strb    w2, [x1, #(GICD_IPRIORITYR + TIMER_INTID)]
    mov     w2, #(1 << TIMER_INTID)
    str     w2, [x1, #GICD_ISENABLER0]
    mov     w2, #1                      // forward Group 1 interrupts
    str     w2, [x1, #GICD_CTLR]
    ldr     x1, =GICC_BASE
    mov     w2, #0xF0                   // let priority 0xA0 through
    str     w2, [x1, #GICC_PMR]
    mov     w2, #1                      // CPU interface on (Group 1 -> IRQ)
    str     w2, [x1, #GICC_CTLR]
    dsb     sy
    ret

// timer_start: called just before the application is entered at EL0 and
// on every return from a system call: a full time budget, first tick in
// 10 ms. (So time spent waiting in the kernel, for example for a key press,
// never counts against the application.) Clobbers x0 only.
.global timer_start
timer_start:
    adr     x0, run_ticks
    str     xzr, [x0]
    ldr     x0, =TICK_STEPS
    msr     cntv_tval_el0, x0
    mov     x0, #1                      // ENABLE, interrupt not masked
    msr     cntv_ctl_el0, x0
    isb
    ret

// timer_irq -> x0 = 0 resume the application, 1 its time is up,
// 2 not the timer (an unexpected interrupt). Called from the EL0 IRQ vector.
.global timer_irq
timer_irq:
    ldr     x3, =GICC_BASE
    ldr     w4, [x3, #GICC_IAR]         // acknowledge
    and     w5, w4, #0x3FF
    mov     x0, #0
    cmp     w5, #GIC_SPURIOUS
    b.eq    9f                          // nothing pending after all
    mov     x0, #2
    cmp     w5, #TIMER_INTID
    b.ne    8f
    ldr     x0, =TICK_STEPS
    msr     cntv_tval_el0, x0           // next tick; clears the condition
    isb
    adr     x1, run_ticks
    ldr     x2, [x1]
    add     x2, x2, #1
    str     x2, [x1]
    cmp     x2, #RUN_LIMIT_TICKS
    cset    x0, hs
8:  str     w4, [x3, #GICC_EOIR]        // end of interrupt
9:  ret

// timer_stop(x0 = exception frame): the application ran RUN_LIMIT_S seconds
// at EL0 without a system call. Report it and terminate the application
// through the same path as a fault. Does not return.
.global timer_stop
timer_stop:
    mov     x19, x0
    msr     cntv_ctl_el0, xzr
    isb
    adr     x0, msg_tstop
    bl      kputs
    ldr     x0, =app_name
    bl      kputs
    adr     x0, msg_tstop2
    bl      kputs
    ldr     x0, [x19, #FRAME_ELR]
    bl      kput_hex
    mov     w0, #10
    bl      kputc
    mov     x0, #1
    mov     x1, #0
    b       app_terminated

.section .rodata
.global msg_timer
msg_timer:   .ascii "Timer enabled\n  EL1 virtual timer via the GIC-400, 100 ticks per second from the "
             .ascii "24000000 Hz counter: an application that runs "
             .byte  '0' + RUN_LIMIT_S
             .asciz " s at EL0 without a system call is stopped\n"
msg_tstop:   .asciz "[kernel] timer: '"
msg_tstop2:  .ascii "' ran "
             .byte  '0' + RUN_LIMIT_S
             .asciz " s at EL0 without a system call, stopped at ELR="

.section .bss, "aw", %nobits
.balign 8
.global run_ticks
run_ticks:      .skip 8                 // ticks since the app last entered the kernel
