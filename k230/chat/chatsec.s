# chatsec.s - Intent to Silicon v0.7, RISC-V K230: security test application
# for the chat kernel (test image chatsec-k230.img, never released).
#
# Like applications/sectest/sectest.s: run N makes attempt N, which the kernel
# must block (stop the app, start it again with N+1, APPF_RESTART). After the
# last attempt it checks what must work: the model system call and its
# addresses, reading the model file, a zeroed working memory after restarts,
# the ticks call, floating point, and that the kernel refuses read() and
# write() buffers in the model file or the working memory (they are not app
# memory the kernel copies to or from).

.include "app.inc"
.equ SYS_I2S_MODEL, 500
.equ SYS_I2S_TICKS, 501
.equ MODEL_VA,      0xC0000000
.equ MODEL_FILE_VA, 0xC0001000
.equ ARENA_VA,      0x100000000
.equ ARENA_SIZE,    0x10000000
.equ ARENA_PA,      0x30000000
.equ NUM_ATTEMPTS,  7
.equ EFAULT,        14

APP_HEADER _app_start, 5, "chatsec"            # APPF_RESTART | APPF_MODEL

.section .text
.global _app_start
_app_start:
    mv      s0, a0
    bnez    s0, 1f
    la      a0, msg_start
    call    u_puts
    # run 0: leave marks in the working memory; later runs must find it zeroed
    li      t0, ARENA_VA
    li      t1, 0x5EC0DE
    sd      t1, 0(t0)
    li      t2, ARENA_SIZE - 8
    add     t2, t0, t2
    sd      t1, 0(t2)
1:  li      t0, NUM_ATTEMPTS
    bgeu    s0, t0, checks
    la      a0, msg_attempt
    call    u_puts
    addi    a0, s0, 1
    call    u_put_dec
    la      a0, msg_colon
    call    u_puts
    la      t1, attempt_table
    slli    t2, s0, 4
    add     s1, t1, t2
    ld      a0, 8(s1)
    call    u_puts
    la      a0, msg_nl
    call    u_puts
    call    u_flush
    ld      t1, 0(s1)
    jalr    t1
    la      a0, msg_fail
    call    u_puts
    addi    a0, s0, 1
    call    u_put_dec
    la      a0, msg_fail2
    call    u_puts
    li      a0, 1
    call    u_exit

# ---------------------------------------------------------------- attempts
t_write_model:
    li      t0, MODEL_FILE_VA
    sw      zero, 0(t0)
    ret
t_write_info:
    li      t0, MODEL_VA
    sd      zero, 0(t0)
    ret
t_exec_model:
    li      t0, MODEL_FILE_VA
    jr      t0
t_exec_arena:
    li      t0, ARENA_VA + 64
    li      t1, 0x00008067              # ret
    sw      t1, 0(t0)
    fence.i
    jr      t0
t_past_arena:
    li      t0, ARENA_VA + ARENA_SIZE
    ld      t1, 0(t0)
    ret
t_arena_phys:
    li      t0, ARENA_PA
    ld      t1, 0(t0)
    ret
t_past_model:
    li      t0, MODEL_VA - 8            # the page below the model region
    ld      t1, 0(t0)
    ret

# ---------------------------------------------------------------- checks
# check(a0 = got, a1 = expected, a2 = description)
check:
    addi    sp, sp, -32
    sd      ra, 0(sp)
    sd      a0, 8(sp)
    sd      a1, 16(sp)
    sd      a2, 24(sp)
    la      a0, msg_check
    call    u_puts
    ld      a0, 24(sp)
    call    u_puts
    la      a0, msg_got
    call    u_puts
    ld      a0, 8(sp)
    call    u_put_hex
    ld      t0, 8(sp)
    ld      t1, 16(sp)
    bne     t0, t1, 1f
    la      a0, msg_pass
    call    u_puts
    j       2f
1:  la      a0, msg_bad
    call    u_puts
    ld      a0, 16(sp)
    call    u_put_hex
    la      a0, msg_nl
    call    u_puts
    addi    s2, s2, 1
2:  addi    s3, s3, 1
    ld      ra, 0(sp)
    addi    sp, sp, 32
    ret

checks:
    la      a0, msg_checks
    call    u_puts
    li      s2, 0                       # failures
    li      s3, 0                       # checks
    li      a7, SYS_I2S_MODEL
    ecall
    mv      s4, a0
    mv      s5, a1
    mv      s6, a2
    mv      s7, a3
    mv      a0, s4
    li      a1, MODEL_FILE_VA
    la      a2, d_model
    call    check
    sltu    a0, zero, s5                # size > 0
    li      a1, 1
    la      a2, d_size
    call    check
    mv      a0, s6
    li      a1, ARENA_VA
    la      a2, d_arena
    call    check
    mv      a0, s7
    li      a1, ARENA_SIZE
    la      a2, d_arenasz
    call    check
    li      t0, MODEL_FILE_VA           # read the model: "GGUF"
    lwu     a0, 0(t0)
    li      a1, 0x46554747
    la      a2, d_magic
    call    check
    li      t0, MODEL_VA                # the size word on the info page
    ld      a0, 0(t0)
    mv      a1, s5
    la      a2, d_info
    call    check
    li      t0, ARENA_VA                # zeroed after the restarts
    ld      a0, 0(t0)
    li      a1, 0
    la      a2, d_zero
    call    check
    li      t0, ARENA_VA + ARENA_SIZE - 8
    ld      a0, 0(t0)
    li      a1, 0
    la      a2, d_zero2
    call    check
    li      t0, ARENA_VA + 4096         # and writable
    li      t1, 0x1234
    sd      t1, 0(t0)
    ld      a0, 0(t0)
    li      a1, 0x1234
    la      a2, d_rw
    call    check
    li      a0, 1                       # write() from the model file
    li      a1, MODEL_FILE_VA
    li      a2, 4
    li      a7, SYS_WRITE
    ecall
    li      a1, -EFAULT
    la      a2, d_wmodel
    call    check
    li      a0, 1                       # write() from the working memory
    li      a1, ARENA_VA
    li      a2, 4
    li      a7, SYS_WRITE
    ecall
    li      a1, -EFAULT
    la      a2, d_warena
    call    check
    li      a0, 0                       # read() into the model file
    li      a1, MODEL_FILE_VA
    li      a2, 1
    li      a7, SYS_READ
    ecall
    li      a1, -EFAULT
    la      a2, d_rmodel
    call    check
    li      a7, SYS_I2S_TICKS           # ticks: counter and its frequency
    ecall
    mv      s8, a0
    mv      a0, a1
    li      a1, 10000000
    la      a2, d_freq
    call    check
    li      a7, SYS_I2S_TICKS
    ecall
    sltu    a0, s8, a0
    li      a1, 1
    la      a2, d_ticks
    call    check
    li      t0, 3                       # floating point: 1.5 + 1.5 = 3
    fcvt.d.w ft0, t0
    li      t0, 2
    fcvt.d.w ft1, t0
    fdiv.d  ft2, ft0, ft1
    fadd.d  ft2, ft2, ft2
    fcvt.w.d a0, ft2
    li      a1, 3
    la      a2, d_fp
    call    check
    bnez    s2, 5f
    la      a0, msg_done
    call    u_puts
    li      a0, NUM_ATTEMPTS
    call    u_put_dec
    la      a0, msg_done2
    call    u_puts
    mv      a0, s3
    call    u_put_dec
    la      a0, msg_done3
    call    u_puts
    li      a0, 0
    call    u_exit
5:  la      a0, msg_cfail
    call    u_puts
    li      a0, 1
    call    u_exit

.section .rodata
.balign 8
attempt_table:
    .dword t_write_model, a1
    .dword t_write_info,  a2
    .dword t_exec_model,  a3
    .dword t_exec_arena,  a4
    .dword t_past_arena,  a5
    .dword t_arena_phys,  a6
    .dword t_past_model,  a7
attempt_table_end:
.if ((attempt_table_end - attempt_table) / 16) != NUM_ATTEMPTS
.error "attempt table size"
.endif
a1: .asciz "write into the model file"
a2: .asciz "write the model size word"
a3: .asciz "execute code in the model file"
a4: .asciz "execute code in the working memory"
a5: .asciz "read past the end of the working memory"
a6: .asciz "read the working memory at its physical address"
a7: .asciz "read just below the model region"
d_model:   .asciz "model() returns the model at 0xC0001000"
d_size:    .asciz "model() returns a size above 0"
d_arena:   .asciz "model() returns the working memory at 0x100000000"
d_arenasz: .asciz "model() returns 256 MiB of working memory"
d_magic:   .asciz "the model file can be read (GGUF)"
d_info:    .asciz "the size word matches model()"
d_zero:    .asciz "working memory zeroed after restarts (first word)"
d_zero2:   .asciz "working memory zeroed after restarts (last word)"
d_rw:      .asciz "working memory is writable"
d_wmodel:  .asciz "write() from the model file is refused"
d_warena:  .asciz "write() from the working memory is refused"
d_rmodel:  .asciz "read() into the model file is refused"
d_freq:    .asciz "ticks() frequency is 10 MHz"
d_ticks:   .asciz "ticks() counts up"
d_fp:      .asciz "floating point works"
msg_start:   .asciz "[chatsec] chat kernel security test: model region and working memory\n"
msg_attempt: .asciz "[chatsec] attempt "
msg_colon:   .asciz ": "
msg_nl:      .asciz "\n"
msg_fail:    .asciz "[chatsec] FAIL: attempt "
msg_fail2:   .asciz " was not blocked\n"
msg_checks:  .asciz "[chatsec] all attempts blocked; checking what must work\n"
msg_check:   .asciz "[chatsec] check "
msg_got:     .asciz ": "
msg_pass:    .asciz " PASS\n"
msg_bad:     .asciz " FAIL, expected "
msg_done:    .asciz "[chatsec] PASS: "
msg_done2:   .asciz " attempts blocked, "
msg_done3:   .asciz " checks passed\n"
msg_cfail:   .asciz "[chatsec] FAIL: a check failed\n"
