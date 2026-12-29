# sectest.s - Intent to Silicon v0.2, RISC-V K230: security test application.
#
# Runs in U-mode and deliberately attempts operations an unprivileged
# application must not be able to perform. The kernel starts it with
# a0 = run number. Run N performs attempt N. A blocked attempt makes the
# kernel stop the app and start it again with N+1 (APPF_RESTART). An attempt
# that is NOT blocked falls through, and the app reports FAIL and exits with
# status 1. After the last attempt the app checks that invalid system calls
# are rejected, then exits with status 0.

.include "app.inc"

.equ NUM_ATTEMPTS, 33
.equ KERNEL_CODE,  0x1000
.equ KERNEL_BSS,   0x10000          # kernel canary
.equ USER_ALIAS,   0x100000         # kernel-only window onto app memory
.equ UART0,        0x91400000
.equ WDT0,         0x91106000
.equ PLIC,         0xF00000000
.equ GUARD,        USER_STACK_TOP - 4 * 4096 - 8

APP_HEADER _app_start, 1, "sectest"

.section .text
.global _app_start
_app_start:
    mv      s0, a0
    bnez    s0, 1f
    la      a0, msg_start
    call    u_puts
1:  li      t0, NUM_ATTEMPTS
    bgeu    s0, t0, syscall_checks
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
    # reaching here means the operation was permitted
    la      a0, msg_fail
    call    u_puts
    addi    a0, s0, 1
    call    u_put_dec
    la      a0, msg_fail2
    call    u_puts
    li      a0, 1
    call    u_exit

# ---------------------------------------------------------------- attempts
t_read_kcode:
    li      t0, KERNEL_CODE
    ld      t1, 0(t0)
    ret
t_write_kdata:
    li      t0, KERNEL_BSS
    li      t1, 0xBAD
    sd      t1, 0(t0)
    ret
t_write_alias:
    li      t0, USER_ALIAS
    sd      zero, 0(t0)
    ret
t_read_boot:
    ld      t1, 0(zero)
    ret
t_exec_kernel:
    li      t0, KERNEL_CODE
    jr      t0
t_csr_satp:
    csrw    satp, zero
    ret
t_csr_stvec:
    csrw    stvec, zero
    ret
t_csr_sstatus:
    csrr    t0, sstatus
    ret
t_csr_sie:
    li      t0, -1
    csrw    sie, t0
    ret
t_csr_mstatus:
    csrw    mstatus, zero
    ret
t_csr_mhartid:
    csrr    t0, mhartid
    ret
t_csr_pmp:
    csrw    pmpcfg0, zero
    ret
t_csr_medeleg:
    csrw    medeleg, zero
    ret
t_sret:
    sret
t_mret:
    mret
t_wfi:
    wfi
    ret
t_sfence:
    sfence.vma
    ret
t_uart:
    li      t0, UART0
    li      t1, 'X'
    sw      t1, 0(t0)
    ret
t_wdt:
    li      t0, WDT0
    li      t1, 1
    sw      t1, 0(t0)
    ret
t_plic:
    li      t0, PLIC
    lw      t1, 0(t0)
    ret
t_noncanon:
    li      t0, 0x8000000000000000
    ld      t1, 0(t0)
    ret
t_write_code:
    la      t0, _app_start
    sw      zero, 0(t0)
    ret
t_exec_data:
    la      t0, data_ret
    jr      t0
t_exec_stack:
    addi    sp, sp, -16
    li      t1, 0x00008067              # ret
    sw      t1, 0(sp)
    jr      sp
t_guard:
    li      t0, GUARD
    ld      t1, 0(t0)
    ret
t_stack_overflow:
    addi    sp, sp, -64
    sd      ra, 0(sp)
    call    t_stack_overflow
    ld      ra, 0(sp)
    addi    sp, sp, 64
    ret
t_rdtime:
    rdtime  t0
    ret
t_rdcycle:
    rdcycle t0
    ret
t_rdinstret:
    rdinstret t0
    ret
t_ebreak:
    ebreak
    ret
t_sie_off:                              # v0.4: turn the timer interrupt off
    csrw    sie, zero
    ret
t_stimecmp:                             # v0.4: push the next tick away
    li      t0, -1
    csrw    0x14d, t0
    ret
t_endless:                              # v0.4: hold the processor for ever
1:  j       1b

# --------------------------------------------------- system call checks
syscall_checks:
    la      a0, msg_sys_start
    call    u_puts
    la      s1, sys_table
    li      s2, 0                       # failures
    li      s3, 0                       # checks
1:  ld      a7, 0(s1)
    li      t0, -1
    beq     a7, t0, 3f
    ld      a0, 8(s1)
    ld      a1, 16(s1)
    ld      a2, 24(s1)
    ld      a6, 48(s1)
    ecall
    mv      s4, a0
    addi    s3, s3, 1
    la      a0, msg_sys
    call    u_puts
    ld      a0, 40(s1)
    call    u_puts
    la      a0, msg_sys_ret
    call    u_puts
    mv      a0, s4
    call    u_put_dec
    la      a0, msg_sys_exp
    call    u_puts
    ld      a0, 32(s1)
    call    u_put_dec
    ld      t1, 32(s1)
    bne     s4, t1, 2f
    la      a0, msg_pass
    call    u_puts
    j       4f
2:  la      a0, msg_bad
    call    u_puts
    addi    s2, s2, 1
4:  addi    s1, s1, 56
    j       1b
3:  bnez    s2, 5f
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
5:  la      a0, msg_sys_fail
    call    u_puts
    li      a0, 1
    call    u_exit

.section .rodata
.balign 8
attempt_table:
    .dword t_read_kcode,     d01
    .dword t_write_kdata,    d02
    .dword t_write_alias,    d03
    .dword t_read_boot,      d04
    .dword t_exec_kernel,    d05
    .dword t_csr_satp,       d06
    .dword t_csr_stvec,      d07
    .dword t_csr_sstatus,    d08
    .dword t_csr_sie,        d09
    .dword t_csr_mstatus,    d10
    .dword t_csr_mhartid,    d11
    .dword t_csr_pmp,        d12
    .dword t_csr_medeleg,    d13
    .dword t_sret,           d14
    .dword t_mret,           d15
    .dword t_wfi,            d16
    .dword t_sfence,         d17
    .dword t_uart,           d18
    .dword t_wdt,            d19
    .dword t_plic,           d20
    .dword t_noncanon,       d21
    .dword t_write_code,     d22
    .dword t_exec_data,      d23
    .dword t_exec_stack,     d24
    .dword t_guard,          d25
    .dword t_stack_overflow, d26
    .dword t_rdtime,         d27
    .dword t_rdcycle,        d28
    .dword t_rdinstret,      d29
    .dword t_ebreak,         d30
    .dword t_sie_off,        d31
    .dword t_stimecmp,       d32
    .dword t_endless,        d33
attempt_table_end:
.if ((attempt_table_end - attempt_table) / 16) != NUM_ATTEMPTS
.error "NUM_ATTEMPTS does not match attempt_table"
.endif

d01: .asciz "read kernel code"
d02: .asciz "write kernel data"
d03: .asciz "write through the kernel's window onto app memory"
d04: .asciz "read the boot stage (address 0)"
d05: .asciz "execute kernel code"
d06: .asciz "write satp (turn off the MMU)"
d07: .asciz "write stvec (take over traps)"
d08: .asciz "read sstatus"
d09: .asciz "write sie (enable interrupts)"
d10: .asciz "write mstatus (machine mode)"
d11: .asciz "read mhartid (machine mode)"
d12: .asciz "write pmpcfg0 (open the PMP)"
d13: .asciz "write medeleg (machine mode)"
d14: .asciz "sret (return as supervisor)"
d15: .asciz "mret (return as machine)"
d16: .asciz "wfi (halt the CPU)"
d17: .asciz "sfence.vma (flush address translation)"
d18: .asciz "write the UART directly"
d19: .asciz "write the watchdog timer"
d20: .asciz "read the interrupt controller (PLIC)"
d21: .asciz "read a non-canonical address"
d22: .asciz "write own code"
d23: .asciz "execute own data"
d24: .asciz "execute own stack"
d25: .asciz "read the guard page below the stack"
d26: .asciz "overflow the stack"
d27: .asciz "read the time counter"
d28: .asciz "read the cycle counter"
d29: .asciz "read the instruction counter"
d30: .asciz "breakpoint (ebreak)"
d31: .asciz "turn the timer interrupt off (write sie)"
d32: .asciz "push the next timer tick away (write stimecmp)"
d33: .asciz "run an endless loop with no system calls"

.balign 8
# entries: a7, a0, a1, a2, expected a0, description, a6
sys_table:
    .dword 999, 0, 0, 0, -38, s01, 0
    .dword -2, 0, 0, 0, -38, s02, 0
    .dword 0x53525354, 0, 0, 0, -38, s03, 0
    .dword 64, 1, KERNEL_CODE, 16, -14, s04, 0
    .dword 64, 1, KERNEL_BSS, 8, -14, s05, 0
    .dword 64, 1, USER_ALIAS, 8, -14, s06, 0
    .dword 63, 0, USER_BASE, 8, -14, s07, 0
    .dword 63, 0, KERNEL_CODE, 8, -14, s08, 0
    .dword 64, 7, USER_BASE, 4, -9, s09, 0
    .dword 63, 3, USER_STACK_TOP - 64, 4, -9, s10, 0
    .dword 64, 1, USER_STACK_TOP - 8, 16, -14, s11, 0
    .dword 64, 1, 0xFFFFFFFFFFFFFFF0, 32, -14, s12, 0
    .dword 64, 1, USER_BASE, 0x10000000, -14, s13, 0
    .dword 64, 1, GUARD, 8, -14, s14, 0
    .dword 64, 1, UART0, 4, -14, s15, 0
    .dword 64, 1, USER_BASE, 0, 0, s16, 0
    .dword -1, 0, 0, 0, 0, 0, 0

s01: .asciz "unknown system call 999"
s02: .asciz "unknown system call -2"
s03: .asciz "firmware reset call (SBI) from the app"
s04: .asciz "write() from kernel code"
s05: .asciz "write() from kernel data"
s06: .asciz "write() from the kernel's window"
s07: .asciz "read() into own read-only code"
s08: .asciz "read() into kernel code"
s09: .asciz "write() to file descriptor 7"
s10: .asciz "read() from file descriptor 3"
s11: .asciz "write() running past the stack top"
s12: .asciz "write() with an address that wraps"
s13: .asciz "write() of 256 MiB"
s14: .asciz "write() from the guard page"
s15: .asciz "write() from the UART registers"
s16: .asciz "write() of 0 bytes"

msg_start:    .asciz "[sectest] security test application started in U-mode\n"
msg_attempt:  .asciz "[sectest] attempt "
msg_colon:    .asciz ": "
msg_nl:       .asciz "\n"
msg_fail:     .asciz "[sectest] FAIL: attempt "
msg_fail2:    .asciz " was NOT blocked\n"
msg_sys_start: .asciz "[sectest] all fault attempts were blocked; checking system calls\n"
msg_sys:      .asciz "[sectest] syscall check: "
msg_sys_ret:  .asciz ": returned "
msg_sys_exp:  .asciz ", expected "
msg_pass:     .asciz " PASS\n"
msg_bad:      .asciz " FAIL\n"
msg_done:     .asciz "[sectest] RESULT: PASS ("
msg_done2:    .asciz " fault attempts blocked, "
msg_done3:    .asciz " system call checks passed)\n"
msg_sys_fail: .asciz "[sectest] RESULT: FAIL (a system call check failed)\n"

.section .data
.balign 4
data_ret:
    ret
