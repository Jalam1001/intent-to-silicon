# start.s - v0.7 chat application (U-mode): header, entry and system calls.
# The engine (engine.c) and the chat screen (chat.c) are freestanding C.
.equ SYS_READ,      63
.equ SYS_WRITE,     64
.equ SYS_EXIT,      93
.equ SYS_I2S_MODEL, 500
.equ SYS_I2S_TICKS, 501
.equ APPF_MODEL,    4

    .section .app_header, "a"
    .ascii  "I2SAPP01"
    .dword  _app_start
    .dword  __rx_size
    .dword  __rw_filesz
    .dword  __rw_memsz
    .dword  APPF_MODEL
1:  .ascii  "chat"
    .space  16 - (. - 1b), 0

.section .text
.global _app_start
_app_start:
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop
    call    chat_main
    li      a0, 0
    call    u_exit
1:  j       1b

# long u_write(const void *buf, u64 len): fd 1, at most 4096 bytes per call
.global u_write
u_write:
    mv      a2, a1
    mv      a1, a0
    li      a0, 1
    li      a7, SYS_WRITE
    ecall
    ret

# int u_getc(void): one byte from the console (waits), or -1
.global u_getc
u_getc:
    addi    sp, sp, -16
    sd      zero, 0(sp)
    li      a0, 0
    mv      a1, sp
    li      a2, 1
    li      a7, SYS_READ
    ecall
    blez    a0, 1f
    lbu     a0, 0(sp)
    addi    sp, sp, 16
    ret
1:  li      a0, -1
    addi    sp, sp, 16
    ret

# void u_exit(long status)
.global u_exit
u_exit:
    li      a7, SYS_EXIT
    ecall
1:  j       1b

# void *u_model(u64 out[4]): out = {model, size, arena, arena_size}; returns model or 0
.global u_model
u_model:
    mv      t0, a0
    li      a7, SYS_I2S_MODEL
    ecall
    bltz    a0, 1f
    sd      a0, 0(t0)
    sd      a1, 8(t0)
    sd      a2, 16(t0)
    sd      a3, 24(t0)
    ret
1:  sd      zero, 0(t0)
    sd      zero, 8(t0)
    sd      zero, 16(t0)
    sd      zero, 24(t0)
    li      a0, 0
    ret

# u64 u_ticks(void): the 10 MHz time counter (also tells the kernel's run timer
# that the app is alive: every system call starts a fresh 5 s budget)
.global u_ticks
u_ticks:
    li      a7, SYS_I2S_TICKS
    ecall
    ret
