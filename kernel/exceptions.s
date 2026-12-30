// exceptions.s - exception vectors, user-fault handling and system calls.
// Justification: EL0 code can enter the kernel only through these vectors;
// SVC is the only sanctioned entry (system calls), anything else from EL0
// terminates the application, anything unexpected at EL1 is a kernel panic.

.include "platform.inc"

.macro VENTRY target
    .balign 0x80
    b       \target
.endm

.macro SAVE_FRAME
    sub     sp, sp, #FRAME_SIZE
    stp     x0, x1, [sp, #0]
    stp     x2, x3, [sp, #16]
    stp     x4, x5, [sp, #32]
    stp     x6, x7, [sp, #48]
    stp     x8, x9, [sp, #64]
    stp     x10, x11, [sp, #80]
    stp     x12, x13, [sp, #96]
    stp     x14, x15, [sp, #112]
    stp     x16, x17, [sp, #128]
    stp     x18, x19, [sp, #144]
    stp     x20, x21, [sp, #160]
    stp     x22, x23, [sp, #176]
    stp     x24, x25, [sp, #192]
    stp     x26, x27, [sp, #208]
    stp     x28, x29, [sp, #224]
    mrs     x9, sp_el0
    stp     x30, x9, [sp, #FRAME_X30]
    mrs     x9, elr_el1
    mrs     x10, spsr_el1
    stp     x9, x10, [sp, #FRAME_ELR]
.endm

.macro RESTORE_FRAME
    ldp     x9, x10, [sp, #FRAME_ELR]
    msr     elr_el1, x9
    msr     spsr_el1, x10
    ldp     x30, x9, [sp, #FRAME_X30]
    msr     sp_el0, x9
    ldp     x0, x1, [sp, #0]
    ldp     x2, x3, [sp, #16]
    ldp     x4, x5, [sp, #32]
    ldp     x6, x7, [sp, #48]
    ldp     x8, x9, [sp, #64]
    ldp     x10, x11, [sp, #80]
    ldp     x12, x13, [sp, #96]
    ldp     x14, x15, [sp, #112]
    ldp     x16, x17, [sp, #128]
    ldp     x18, x19, [sp, #144]
    ldp     x20, x21, [sp, #160]
    ldp     x22, x23, [sp, #176]
    ldp     x24, x25, [sp, #192]
    ldp     x26, x27, [sp, #208]
    ldp     x28, x29, [sp, #224]
    add     sp, sp, #FRAME_SIZE
.endm

.section .text
.balign 2048
.global vectors
vectors:
    VENTRY  el1_unexpected              // current EL, SP0: sync
    VENTRY  el1_unexpected              //   irq
    VENTRY  el1_unexpected              //   fiq
    VENTRY  el1_unexpected              //   serror
    VENTRY  el1_unexpected              // current EL, SPx: sync
    VENTRY  el1_unexpected              //   irq
    VENTRY  el1_unexpected              //   fiq
    VENTRY  el1_unexpected              //   serror
    VENTRY  el0_sync                    // lower EL, AArch64: sync
    VENTRY  el0_irq                     //   irq
    VENTRY  el0_fiq                     //   fiq
    VENTRY  el0_serror                  //   serror
    VENTRY  el0_aarch32                 // lower EL, AArch32 (not supported)
    VENTRY  el0_aarch32
    VENTRY  el0_aarch32
    VENTRY  el0_aarch32
    .balign 0x80

el0_sync:
    SAVE_FRAME
    mrs     x1, esr_el1
    lsr     x2, x1, #26
    cmp     x2, #0x15                   // SVC from AArch64
    b.ne    1f
    mov     x0, sp
    bl      syscall_dispatch
    bl      timer_start                 // v0.4: the app asked the kernel: new time budget
    RESTORE_FRAME
    eret
1:  mov     x0, sp
    mov     x2, #0
    b       user_fault

// IRQ at EL0: the timer tick (v0.4). Anything else is still a user fault.
el0_irq:
    SAVE_FRAME
    mrs     x9, cntv_ctl_el0
    tbz     x9, #2, 1f                  // ISTATUS clear: not the timer
    bl      timer_tick
    cbnz    x0, 2f
    RESTORE_FRAME
    eret
2:  mov     x0, sp
    b       timer_stop                  // ran too long without a system call
1:  mov     x0, sp
    mrs     x1, esr_el1
    mov     x2, #1
    b       user_fault
el0_fiq:
    SAVE_FRAME
    mov     x0, sp
    mrs     x1, esr_el1
    mov     x2, #2
    b       user_fault
el0_serror:
    SAVE_FRAME
    mov     x0, sp
    mrs     x1, esr_el1
    mov     x2, #3
    b       user_fault
el0_aarch32:
    SAVE_FRAME
    mov     x0, sp
    mrs     x1, esr_el1
    mov     x2, #4
    b       user_fault

// Exception taken at EL1: a kernel bug. Report and halt.
el1_unexpected:
    ldr     x9, =__kstack_top           // the stack may be the cause
    mov     sp, x9
    ldr     x0, =msg_panic
    bl      kputs
    mrs     x0, esr_el1
    bl      kput_hex
    ldr     x0, =msg_elr
    bl      kputs
    mrs     x0, elr_el1
    bl      kput_hex
    ldr     x0, =msg_far
    bl      kputs
    mrs     x0, far_el1
    bl      kput_hex
    mov     w0, #10
    bl      kputc
    b       system_halt

// user_fault(x0 = frame, x1 = ESR, x2 = kind). Does not return.
user_fault:
    mov     x19, x0
    mov     x20, x1
    mov     x21, x2
    mrs     x22, far_el1
    ldr     x0, =msg_ufault
    bl      kputs
    ldr     x0, =app_name
    bl      kputs
    ldr     x0, =msg_ufault2
    bl      kputs
    cbz     x21, 1f
    ldr     x0, =msg_async
    cmp     x21, #4
    b.ne    2f
    ldr     x0, =msg_aarch32
2:  bl      kputs
    b       3f
1:  lsr     x0, x20, #26
    bl      ec_name
    bl      kputs
    ldr     x0, =msg_ec
    bl      kputs
    lsr     x0, x20, #26
    bl      kput_hex
    lsr     x0, x20, #26
    cmp     x0, #0x20
    b.eq    4f
    cmp     x0, #0x24
    b.ne    5f
4:  ldr     x0, =msg_comma
    bl      kputs
    and     x0, x20, #0x3F
    bl      fsc_print
5:  mov     w0, #')'
    bl      kputc
3:  ldr     x0, =msg_esr
    bl      kputs
    mov     x0, x20
    bl      kput_hex
    cbnz    x21, 6f                     // FAR is only valid for aborts
    lsr     x1, x20, #26                // EC 0x20/0x21 instruction abort,
    cmp     x1, #0x20                   // 0x24/0x25 data abort
    b.eq    7f
    cmp     x1, #0x21
    b.eq    7f
    cmp     x1, #0x24
    b.eq    7f
    cmp     x1, #0x25
    b.ne    6f
7:  ldr     x0, =msg_far
    bl      kputs
    mov     x0, x22
    bl      kput_hex
6:  ldr     x0, =msg_elr
    bl      kputs
    ldr     x0, [x19, #FRAME_ELR]
    bl      kput_hex
    mov     w0, #10
    bl      kputc
    mov     x0, #1
    mov     x1, x20
    b       app_terminated

// ec_name(x0 = EC) -> x0 = description string
ec_name:
    ldr     x1, =ec_table
1:  ldr     x2, [x1], #16
    cmn     x2, #1
    b.eq    2f
    cmp     x2, x0
    b.ne    1b
2:  ldur    x0, [x1, #-8]
    ret

// fsc_print(x0 = fault status code)
fsc_print:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    mov     x19, x0
    lsr     x1, x19, #2
    ldr     x0, =msg_fsc_trans
    cmp     x1, #1
    b.eq    1f
    ldr     x0, =msg_fsc_af
    cmp     x1, #2
    b.eq    1f
    ldr     x0, =msg_fsc_perm
    cmp     x1, #3
    b.eq    1f
    ldr     x0, =msg_fsc_other
    bl      kputs
    mov     x0, x19
    bl      kput_hex
    b       2f
1:  bl      kputs
    and     x0, x19, #3
    bl      kput_dec
2:  ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// ---------------------------------------------------------------- syscalls

// syscall_dispatch(x0 = frame). Number in x8, arguments x0-x2, result x0.
syscall_dispatch:
    stp     x29, x30, [sp, #-32]!
    str     x19, [sp, #16]
    mov     x19, x0
    ldr     x8, [x19, #FRAME_X8]
    ldp     x0, x1, [x19, #0]
    ldr     x2, [x19, #16]
    cmp     x8, #SYS_WRITE
    b.eq    1f
    cmp     x8, #SYS_READ
    b.eq    2f
    cmp     x8, #SYS_EXIT
    b.eq    sys_exit
.ifdef I2S_LLM
    cmp     x8, #SYS_I2S_MODEL
    b.eq    3f
    cmp     x8, #SYS_I2S_TICKS
    b.eq    5f
.endif
    mov     x0, #-ENOSYS
    b       9f
1:  bl      sys_write
    b       9f
2:  bl      sys_read
.ifdef I2S_LLM
    b       9f
3:  ldr     x0, =app_flags              // only for an app that declared APPF_MODEL
    ldr     x0, [x0]
    mov     x1, #0
    mov     x2, #0
    mov     x3, #0
    tbz     x0, #2, 4f
    ldr     x0, =model_ok
    ldr     x0, [x0]
    cbz     x0, 4f
    ldr     x0, =MODEL_BASE
    ldr     x1, =model_size
    ldr     x1, [x1]
    ldr     x2, =ARENA_BASE
    ldr     x3, =ARENA_SIZE
    stp     x1, x2, [x19, #8]
    str     x3, [x19, #24]
    b       9f
4:  mov     x0, #0
    stp     xzr, xzr, [x19, #8]
    str     xzr, [x19, #24]
    b       9f
5:  ldr     x0, =app_flags              // counter for timing tokens, APPF_MODEL apps only
    ldr     x0, [x0]
    tbz     x0, #2, 6f
    isb
    mrs     x0, cntvct_el0
    mrs     x1, cntfrq_el0
    cbnz    x1, 7f
    ldr     x1, =CNTFRQ_DEFAULT
7:  str     x1, [x19, #8]
    b       9f
6:  mov     x0, #-ENOSYS
.endif
9:  str     x0, [x19, #0]
    ldr     x19, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

sys_exit:
    mov     x1, x0
    mov     x0, #0
    b       app_terminated

// user_range_ok(x0 = addr, x1 = len, x2 = need_write) -> x0 = 1 ok, 0 bad
// The whole range must lie inside one mapped user segment with the needed
// access. Validated buffers are then accessed with LDTRB/STTRB, which use
// EL0 permissions even when executed by the kernel.
user_range_ok:
    cbz     x1, 8f
    adds    x3, x0, x1                  // x3 = end
    b.cs    9f
    ldr     x4, =USER_STACK_BASE        // stack: RW
    ldr     x5, =USER_STACK_TOP
    cmp     x0, x4
    b.lo    1f
    cmp     x3, x5
    b.hi    1f
    b       8f
1:  ldr     x6, =app_rx_size
    ldr     x6, [x6]
    ldr     x4, =USER_BASE
    add     x4, x4, x6                  // RW segment start
    ldr     x7, =app_rw_memsz
    ldr     x7, [x7]
    add     x5, x4, x7                  // RW segment end
    cmp     x0, x4
    b.lo    2f
    cmp     x3, x5
    b.hi    2f
    b       8f
2:  cbnz    x2, 9f                      // RX segment is read-only
    ldr     x4, =USER_BASE
    add     x5, x4, x6
    cmp     x0, x4
    b.lo    9f
    cmp     x3, x5
    b.hi    9f
8:  mov     x0, #1
    ret
9:  mov     x0, #0
    ret

// sys_write(fd, buf, len): fd 1 or 2 -> console
sys_write:
    stp     x29, x30, [sp, #-48]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    cmp     x0, #1
    b.eq    1f
    cmp     x0, #2
    b.eq    1f
    mov     x0, #-EBADF
    b       9f
1:  mov     x19, x1
    mov     x20, x2
    mov     x0, x1
    mov     x1, x2
    mov     x2, #0
    bl      user_range_ok
    cbnz    x0, 2f
    mov     x0, #-EFAULT
    b       9f
2:  mov     x21, #0
3:  cmp     x21, x20
    b.hs    4f
    add     x22, x19, x21
    ldtrb   w0, [x22]
    bl      kputc
    add     x21, x21, #1
    b       3b
4:  mov     x0, x20
9:  ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

// sys_read(fd, buf, len): fd 0 <- console, one line (canonical mode)
sys_read:
    stp     x29, x30, [sp, #-32]!
    stp     x19, x20, [sp, #16]
    cbz     x0, 1f
    mov     x0, #-EBADF
    b       9f
1:  mov     x19, x1
    mov     x20, x2
    mov     x0, x1
    mov     x1, x2
    mov     x2, #1
    bl      user_range_ok
    cbnz    x0, 2f
    mov     x0, #-EFAULT
    b       9f
2:  mov     x0, x19
    mov     x1, x20
    bl      tty_read
9:  ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #32
    ret

// tty_read(x0 = user buf, x1 = len) -> x0 = bytes. Line discipline:
// echo, backspace, CR/LF -> "\n", Ctrl-D at line start = end of input,
// Ctrl-C discards the line. Returns early if the buffer fills.
tty_read:
    stp     x29, x30, [sp, #-48]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    mov     x19, x0
    mov     x20, x1
    mov     x21, #0
    cbz     x20, 90f
1:  bl      uart_getc
    ldr     x9, =tty_last_cr
    ldrb    w10, [x9]
    strb    wzr, [x9]
    cmp     w0, #13
    b.eq    20f
    cmp     w0, #10
    b.ne    2f
    cbnz    w10, 1b                     // LF right after CR: already handled
    b       21f
20: mov     w10, #1
    strb    w10, [x9]
21: mov     w11, #10
    add     x12, x19, x21
    sttrb   w11, [x12]
    add     x21, x21, #1
    mov     w0, #10
    bl      kputc
    b       90f
2:  cmp     w0, #127
    b.eq    30f
    cmp     w0, #8
    b.eq    30f
    cmp     w0, #4
    b.eq    40f
    cmp     w0, #3
    b.eq    50f
    cmp     w0, #9
    b.eq    60f
    cmp     w0, #32
    b.lo    1b                          // ignore other control bytes
60: add     x12, x19, x21
    sttrb   w0, [x12]
    add     x21, x21, #1
    bl      kputc
    cmp     x21, x20
    b.lo    1b
    b       90f
30: cbz     x21, 1b
    sub     x21, x21, #1
    mov     w0, #8
    bl      kputc
    mov     w0, #' '
    bl      kputc
    mov     w0, #8
    bl      kputc
    b       1b
40: cbz     x21, 90f
    b       1b
50: ldr     x0, =msg_ctrlc
    bl      kputs
    mov     w11, #10
    sttrb   w11, [x19]
    mov     x21, #1
90: mov     x0, x21
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret

.section .rodata
.balign 8
ec_table:
    .quad 0x00, ec_00
    .quad 0x01, ec_01
    .quad 0x07, ec_07
    .quad 0x0E, ec_0e
    .quad 0x18, ec_18
    .quad 0x20, ec_20
    .quad 0x22, ec_22
    .quad 0x24, ec_24
    .quad 0x26, ec_26
    .quad 0x2F, ec_2f
    .quad 0x3C, ec_3c
    .quad -1,   ec_unknown
ec_00:  .asciz "undefined or privileged instruction"
ec_01:  .asciz "trapped WFI/WFE instruction"
ec_07:  .asciz "trapped FP/SIMD instruction"
ec_0e:  .asciz "illegal execution state"
ec_18:  .asciz "trapped system register access"
ec_20:  .asciz "instruction abort"
ec_22:  .asciz "PC alignment fault"
ec_24:  .asciz "data abort"
ec_26:  .asciz "SP alignment fault"
ec_2f:  .asciz "SError"
ec_3c:  .asciz "breakpoint instruction"
ec_unknown: .asciz "unexpected exception"
msg_panic:   .asciz "\nKERNEL PANIC: exception at EL1, ESR="
msg_ufault:  .asciz "[kernel] user fault in '"
msg_ufault2: .asciz "': "
msg_async:   .asciz "unexpected asynchronous exception"
msg_aarch32: .asciz "AArch32 execution is not supported"
msg_ec:      .asciz " (EC="
msg_comma:   .asciz ", "
msg_fsc_trans: .asciz "translation fault, level "
msg_fsc_af:    .asciz "access flag fault, level "
msg_fsc_perm:  .asciz "permission fault, level "
msg_fsc_other: .asciz "fault status "
msg_esr:     .asciz "\n[kernel]   ESR="
msg_far:     .asciz " FAR="
msg_elr:     .asciz " ELR="
msg_ctrlc:   .asciz "^C\n"
