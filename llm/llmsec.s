// llmsec.s - security test application for the language model kernel (EL0).
// Like applications/sectest/sectest.s: run N makes fault attempt N, which the
// kernel must block (terminate + restart with N+1, APPF_RESTART). After the
// last attempt it checks what must work: the model information system call,
// reading the model, a zeroed arena after a restart, FP/SIMD, and that the
// kernel rejects a write() whose buffer is in the model file.

.include "app.inc"
.equ SYS_I2S_MODEL, 500
.equ MODEL_BASE,    0x08000000
.equ ARENA_BASE,    0x20000000
.equ ARENA_SIZE,    0x04000000
.equ NUM_ATTEMPTS,  7

APP_HEADER _app_start, 7, "llmsec"             // APPF_RESTART | APPF_FP | APPF_MODEL

.section .text
.global _app_start
_app_start:
    mov     x19, x0
    cbnz    x19, 1f
    ldr     x0, =msg_start
    bl      u_puts
1:  cmp     x19, #NUM_ATTEMPTS
    b.hs    checks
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
    ldr     x0, =msg_fail
    bl      u_puts
    add     x0, x19, #1
    bl      u_put_dec
    ldr     x0, =msg_fail2
    bl      u_puts
    mov     x0, #1
    bl      u_exit

// ---------------------------------------------------------------- attempts
t_write_model:
    ldr     x0, =MODEL_BASE
    str     xzr, [x0, #128]
    ret
t_exec_model:
    ldr     x0, =MODEL_BASE
    br      x0
t_exec_arena:
    ldr     x0, =ARENA_BASE
    ldr     w1, =0xd65f03c0                 // ret
    str     w1, [x0]
    ldr     x1, =0xA5A5A5A5A5A5A5A5         // marker: must be gone after the restart
    str     x1, [x0, #8]
    blr     x0
    ret
t_past_arena:
    ldr     x0, =(ARENA_BASE + ARENA_SIZE)
    ldr     x1, [x0]
    ret
t_past_model:
    sub     sp, sp, #32
    mov     x0, sp
    mov     x8, #SYS_I2S_MODEL
    svc     #0
    add     sp, sp, #32
    add     x0, x0, x1                      // end of the model file, rounded up to 2 MiB
    ldr     x2, =0x1FFFFF
    add     x0, x0, x2
    bic     x0, x0, x2
    ldr     x1, [x0]
    ret
t_write_kernel:
    ldr     x0, =0x100000
    str     xzr, [x0]
    ret
t_msr_cpacr:
    msr     cpacr_el1, xzr
    ret

// ------------------------------------------------------------ positive checks
checks:
    mov     x8, #SYS_I2S_MODEL
    svc     #0
    mov     x20, x0
    mov     x21, x1
    ldr     x9, =MODEL_BASE
    cmp     x0, x9
    b.ne    bad_info
    cbz     x1, bad_info
    ldr     x9, =ARENA_BASE
    cmp     x2, x9
    b.ne    bad_info
    ldr     x9, =ARENA_SIZE
    cmp     x3, x9
    b.ne    bad_info
    ldr     x0, =msg_info
    bl      u_puts
    mov     x0, x21
    bl      u_put_dec
    ldr     x0, =msg_bytes
    bl      u_puts
    // model readable, magic "I2SMDL01"
    ldr     x0, [x20]
    ldr     x1, =0x31304C444D533249
    cmp     x0, x1
    b.ne    bad_magic
    ldr     x0, =msg_magic
    bl      u_puts
    // arena zeroed after the restart that followed attempt 3
    ldr     x0, =ARENA_BASE
    ldp     x1, x2, [x0]
    orr     x1, x1, x2
    cbnz    x1, bad_arena
    ldr     x0, =msg_arena
    bl      u_puts
    // FP/SIMD allowed for this app: 1.5 + 2.25 = 3.75
    fmov    d0, #1.5
    fmov    d1, #2.25
    fadd    d2, d0, d1
    fmov    d3, #3.75
    fcmp    d2, d3
    b.ne    bad_fp
    ldr     x0, =msg_fp
    bl      u_puts
    // write() with a buffer in the model file is refused (-EFAULT)
    mov     x0, #1
    mov     x1, x20
    mov     x2, #8
    mov     x8, #64
    svc     #0
    cmn     x0, #14
    b.ne    bad_write
    ldr     x0, =msg_write
    bl      u_puts
    ldr     x0, =msg_done
    bl      u_puts
    mov     x0, #0
    bl      u_exit
bad_info:  ldr x0, =msg_bad_info
           b   bad
bad_magic: ldr x0, =msg_bad_magic
           b   bad
bad_arena: ldr x0, =msg_bad_arena
           b   bad
bad_fp:    ldr x0, =msg_bad_fp
           b   bad
bad_write: ldr x0, =msg_bad_write
bad:       bl  u_puts
           mov x0, #1
           bl  u_exit

.section .rodata
.balign 8
attempt_table:
    .quad t_write_model,  d1
    .quad t_exec_model,   d2
    .quad t_exec_arena,   d3
    .quad t_past_arena,   d4
    .quad t_past_model,   d5
    .quad t_write_kernel, d6
    .quad t_msr_cpacr,    d7
d1: .asciz "write to the model file"
d2: .asciz "execute the model file"
d3: .asciz "execute code written to the arena"
d4: .asciz "read past the end of the arena"
d5: .asciz "read past the end of the model file"
d6: .asciz "write kernel memory at 0x100000"
d7: .asciz "write CPACR_EL1 (FP/SIMD control)"
msg_start:     .asciz "[llmsec] model kernel security test\n"
msg_attempt:   .asciz "[llmsec] attempt "
msg_colon:     .asciz ": "
msg_nl:        .asciz "\n"
msg_fail:      .asciz "[llmsec] FAIL: attempt "
msg_fail2:     .asciz " was not blocked\n"
msg_info:      .asciz "[llmsec] PASS model information: model at 0x08000000, "
msg_bytes:     .asciz " bytes, arena 0x20000000, 67108864 bytes\n"
msg_magic:     .asciz "[llmsec] PASS model file readable (magic I2SMDL01)\n"
msg_arena:     .asciz "[llmsec] PASS arena zeroed after a restart\n"
msg_fp:        .asciz "[llmsec] PASS FP/SIMD works for an app that declares it\n"
msg_write:     .asciz "[llmsec] PASS write() from the model file refused (-EFAULT)\n"
msg_done:      .asciz "[llmsec] all model checks done\n"
msg_bad_info:  .asciz "[llmsec] FAIL model information system call\n"
msg_bad_magic: .asciz "[llmsec] FAIL model magic\n"
msg_bad_arena: .asciz "[llmsec] FAIL arena not zeroed after a restart\n"
msg_bad_fp:    .asciz "[llmsec] FAIL FP/SIMD\n"
msg_bad_write: .asciz "[llmsec] FAIL write() from the model file was accepted\n"
