// sectest.s - security test application (EL0). Deliberately attempts
// operations an unprivileged application must not be able to perform.
//
// The kernel starts this app with x0 = run number. Run N performs fault
// attempt N. A blocked attempt makes the kernel terminate the app and start
// it again with N+1 (APPF_RESTART). An attempt that is NOT blocked falls
// through and the app reports FAIL and exits with status 1. After the last
// fault attempt the app checks that invalid system calls are rejected, then
// exits with status 0.

.include "app.inc"

.equ NUM_ATTEMPTS, 28

APP_HEADER _app_start, 1, "sectest"

.section .text
.global _app_start
_app_start:
    mov     x19, x0
    cbnz    x19, 1f
    ldr     x0, =msg_start
    bl      u_puts
1:  cmp     x19, #NUM_ATTEMPTS
    b.hs    syscall_checks
    ldr     x0, =msg_attempt
    bl      u_puts
    add     x0, x19, #1
    bl      u_put_dec
    ldr     x0, =msg_colon
    bl      u_puts
    ldr     x1, =attempt_table
    add     x1, x1, x19, lsl #4
    ldr     x0, [x1, #8]
    bl      u_puts
    ldr     x0, =msg_nl
    bl      u_puts
    ldr     x1, =attempt_table
    lsl     x2, x19, #4
    ldr     x1, [x1, x2]
    blr     x1
    // reaching here means the operation was permitted
    ldr     x0, =msg_fail
    bl      u_puts
    add     x0, x19, #1
    bl      u_put_dec
    ldr     x0, =msg_fail2
    bl      u_puts
    mov     x0, #1
    bl      u_exit

// ---------------------------------------------------------------- attempts
t_read_ktext:
    ldr     x0, =0x80000
    ldr     x1, [x0]
    ret
t_write_kdata:
    ldr     x0, =0x100000               // kernel canary
    ldr     x1, =0xBAD
    str     x1, [x0]
    ret
t_write_ptable:
    ldr     x0, =0x1F3000               // L3 table for the user region
    ldr     x1, =0x80000 | 0x4C3        // try to map kernel code as user RW
    str     x1, [x0]
    ret
t_read_kstack:
    ldr     x0, =0x1E4F00
    ldr     x1, [x0]
    ret
t_read_alias:
    ldr     x0, =0x400000               // kernel-only alias window
    ldr     x1, [x0]
    ret
t_exec_kernel:
    ldr     x0, =0x80000
    br      x0
t_msr_sctlr:
    msr     sctlr_el1, xzr              // try to turn the MMU off
    ret
t_msr_vbar:
    msr     vbar_el1, xzr
    ret
t_mrs_ttbr:
    mrs     x0, ttbr0_el1
    ret
t_daif:
    msr     daifset, #0xF
    ret
t_wfi:
    wfi
    ret
t_eret:
    eret
t_hvc:
    hvc     #0
    ret
t_smc:
    smc     #0
    ret
t_uart:
    ldr     x0, =0x3F201000             // PL011 data register
    ldr     w1, [x0]
    ret
t_gpio:
    ldr     x0, =0x3F20001C             // GPSET0
    str     wzr, [x0]
    ret
t_pm:
    ldr     x0, =0x3F100024             // power manager watchdog
    ldr     w1, =0x5A000000
    str     w1, [x0]
    ret
t_write_text:
    ldr     x0, =0x200000               // own code page
    str     xzr, [x0]
    ret
t_exec_stack:
    ldr     w1, =0xD65F03C0             // "ret"
    sub     sp, sp, #16
    str     w1, [sp]
    mov     x0, sp
    br      x0
t_exec_data:
    ldr     w1, =0xD65F03C0
    ldr     x0, =scratch
    str     w1, [x0]
    br      x0
t_null:
    mov     x0, #0
    ldr     x1, [x0]
    ret
t_stack_overflow:
1:  stp     xzr, xzr, [sp, #-16]!
    b       1b
t_counter:
    mrs     x0, cntvct_el0
    ret
t_fp:
    fmov    d0, x0
    ret
t_brk:
    brk     #0
    ret
t_timer_off:                            // v0.4: stop the kernel's timer
    msr     cntv_ctl_el0, xzr
    ret
t_local_intc:                           // v0.4: unroute the timer interrupt
    ldr     x0, =0x40000040             // core 0 timer interrupt control
    str     wzr, [x0]
    ret
t_endless:                              // v0.4: hold the processor for ever
1:  b       1b

// --------------------------------------------------- system call checks
syscall_checks:
    ldr     x0, =msg_sys_start
    bl      u_puts
    ldr     x20, =sys_table
    mov     x21, #0                     // failures
    mov     x22, #0                     // checks
1:  ldr     x8, [x20, #0]
    cmp     x8, #-1
    b.eq    3f
    ldp     x0, x1, [x20, #8]
    ldr     x2, [x20, #24]
    svc     #0
    mov     x23, x0
    add     x22, x22, #1
    ldr     x0, =msg_sys
    bl      u_puts
    ldr     x0, [x20, #40]
    bl      u_puts
    ldr     x0, =msg_sys_ret
    bl      u_puts
    mov     x0, x23
    bl      u_put_dec
    ldr     x0, =msg_sys_exp
    bl      u_puts
    ldr     x0, [x20, #32]
    bl      u_put_dec
    ldr     x1, [x20, #32]
    cmp     x23, x1
    b.ne    2f
    ldr     x0, =msg_pass
    bl      u_puts
    b       4f
2:  ldr     x0, =msg_bad
    bl      u_puts
    add     x21, x21, #1
4:  add     x20, x20, #48
    b       1b
3:  cbnz    x21, 5f
    ldr     x0, =msg_done
    bl      u_puts
    mov     x0, #NUM_ATTEMPTS
    bl      u_put_dec
    ldr     x0, =msg_done2
    bl      u_puts
    mov     x0, x22
    bl      u_put_dec
    ldr     x0, =msg_done3
    bl      u_puts
    mov     x0, #0
    bl      u_exit
5:  ldr     x0, =msg_sys_fail
    bl      u_puts
    mov     x0, #1
    bl      u_exit

.section .rodata
.balign 8
attempt_table:
    .quad t_read_ktext,     d01
    .quad t_write_kdata,    d02
    .quad t_write_ptable,   d03
    .quad t_read_kstack,    d04
    .quad t_read_alias,     d05
    .quad t_exec_kernel,    d06
    .quad t_msr_sctlr,      d07
    .quad t_msr_vbar,       d08
    .quad t_mrs_ttbr,       d09
    .quad t_daif,           d10
    .quad t_wfi,            d11
    .quad t_eret,           d12
    .quad t_hvc,            d13
    .quad t_smc,            d14
    .quad t_uart,           d15
    .quad t_gpio,           d16
    .quad t_pm,             d17
    .quad t_write_text,     d18
    .quad t_exec_stack,     d19
    .quad t_exec_data,      d20
    .quad t_null,           d21
    .quad t_stack_overflow, d22
    .quad t_counter,        d23
    .quad t_fp,             d24
    .quad t_brk,            d25
    .quad t_timer_off,      d26
    .quad t_local_intc,     d27
    .quad t_endless,        d28
attempt_table_end:
.if ((attempt_table_end - attempt_table) / 16) != NUM_ATTEMPTS
.error "NUM_ATTEMPTS does not match attempt_table"
.endif

d01: .asciz "read kernel code at 0x80000"
d02: .asciz "write kernel data (canary) at 0x100000"
d03: .asciz "write a page-table entry at 0x1F3000"
d04: .asciz "read the kernel stack at 0x1E4F00"
d05: .asciz "read the kernel-only alias window at 0x400000"
d06: .asciz "execute kernel code at 0x80000"
d07: .asciz "write SCTLR_EL1 (turn the MMU off)"
d08: .asciz "write VBAR_EL1 (replace exception vectors)"
d09: .asciz "read TTBR0_EL1"
d10: .asciz "mask interrupts with MSR DAIFSet"
d11: .asciz "execute WFI"
d12: .asciz "execute ERET"
d13: .asciz "execute HVC"
d14: .asciz "execute SMC"
d15: .asciz "read the UART data register at 0x3F201000"
d16: .asciz "write a GPIO register at 0x3F20001C"
d17: .asciz "write the power-manager watchdog at 0x3F100024"
d18: .asciz "write own code page at 0x200000"
d19: .asciz "execute code placed on the stack"
d20: .asciz "execute code placed in .bss"
d21: .asciz "read address 0 (unmapped)"
d22: .asciz "overflow the stack into the guard page"
d23: .asciz "read the virtual counter CNTVCT_EL0"
d24: .asciz "execute an FP/SIMD instruction"
d25: .asciz "execute BRK"
d26: .asciz "turn the kernel timer off (write CNTV_CTL_EL0)"
d27: .asciz "write the local interrupt controller at 0x40000040"
d28: .asciz "run an endless loop with no system calls"

.balign 8
// entries: x8, x0, x1, x2, expected x0, description
sys_table:
    .quad 999, 0, 0, 0, -38, s01
    .quad -2, 0, 0, 0, -38, s02
    .quad 64, 1, 0x80000, 16, -14, s03
    .quad 64, 1, 0x100000, 8, -14, s04
    .quad 64, 1, 0x400000, 8, -14, s05
    .quad 63, 0, 0x200000, 8, -14, s06
    .quad 63, 0, 0x80000, 8, -14, s07
    .quad 64, 7, 0x200000, 4, -9, s08
    .quad 63, 3, 0x3FFF00, 4, -9, s09
    .quad 64, 1, 0x3FFFF8, 16, -14, s10
    .quad 64, 1, 0xFFFFFFFFFFFFFFF0, 32, -14, s11
    .quad 64, 1, 0x3F0000, 0x10000000, -14, s12
    .quad 64, 1, 0x3EF000, 8, -14, s13
    .quad 64, 1, 0x200000, 0, 0, s14
    .quad -1, 0, 0, 0, 0, 0

s01: .asciz "unknown system call 999"
s02: .asciz "unknown system call -2"
s03: .asciz "write() from kernel code"
s04: .asciz "write() from kernel data"
s05: .asciz "write() from the kernel alias window"
s06: .asciz "read() into own read-only code"
s07: .asciz "read() into kernel code"
s08: .asciz "write() to invalid descriptor 7"
s09: .asciz "read() from invalid descriptor 3"
s10: .asciz "write() past the top of the stack"
s11: .asciz "write() with address wrap-around"
s12: .asciz "write() with an oversized length"
s13: .asciz "write() from the unmapped guard page"
s14: .asciz "write() of zero bytes"

msg_start:    .asciz "[sectest] security test application started at EL0\n"
msg_attempt:  .asciz "[sectest] attempt "
msg_colon:    .asciz ": "
msg_nl:       .asciz "\n"
msg_fail:     .asciz "[sectest] FAIL: attempt "
msg_fail2:    .asciz " was NOT blocked\n"
msg_sys_start: .asciz "[sectest] all fault attempts were stopped; checking system call validation\n"
msg_sys:      .asciz "[sectest] syscall check: "
msg_sys_ret:  .asciz ": returned "
msg_sys_exp:  .asciz ", expected "
msg_pass:     .asciz " PASS\n"
msg_bad:      .asciz " FAIL\n"
msg_sys_fail: .asciz "[sectest] RESULT: FAIL (system call validation)\n"
msg_done:     .asciz "[sectest] RESULT: PASS, "
msg_done2:    .asciz " privileged/protected operations blocked, "
msg_done3:    .asciz " system call checks passed\n"

.section .bss
.balign 16
scratch: .skip 64
