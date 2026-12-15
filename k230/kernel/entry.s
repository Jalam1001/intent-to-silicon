# entry.s - S-mode kernel entry, trap entry and return to U-mode.
#
# While an application runs, sscratch holds the address of the trap frame.
# While the kernel runs, sscratch is 0, so a trap taken in S-mode is told
# apart from one taken in U-mode by the first instruction of trap_entry.

.include "platform.inc"

.equ TF_SEPC, 256
.equ TF_SIZE, 272

.section .text.kentry, "ax"
.global _kentry
_kentry:                                # from the boot stage: S-mode, MMU off, a1 = reset time
    mv      s1, a1
    la      t0, __kbss_start            # clear .bss (page tables, stacks, state)
    la      t1, __kbss_end
1:  bgeu    t0, t1, 2f
    sd      zero, 0(t0)
    addi    t0, t0, 8
    j       1b
2:  la      t0, boot_t0
    sd      s1, 0(t0)
    la      sp, kstack_top
    csrw    sscratch, zero
    la      t0, trap_entry
    csrw    stvec, t0
    csrw    sie, zero
    j       kmain

.section .text
.global trap_entry, user_return, trap_frame

.balign 4
trap_entry:
    csrrw   sp, sscratch, sp
    beqz    sp, kernel_trap             # sscratch was 0: trap from S-mode
    # from U-mode: sp = trap frame, sscratch = user sp
    sd      x1, 8(sp)
    sd      x3, 24(sp)
    sd      x4, 32(sp)
    sd      x5, 40(sp)
    sd      x6, 48(sp)
    sd      x7, 56(sp)
    sd      x8, 64(sp)
    sd      x9, 72(sp)
    sd      x10, 80(sp)
    sd      x11, 88(sp)
    sd      x12, 96(sp)
    sd      x13, 104(sp)
    sd      x14, 112(sp)
    sd      x15, 120(sp)
    sd      x16, 128(sp)
    sd      x17, 136(sp)
    sd      x18, 144(sp)
    sd      x19, 152(sp)
    sd      x20, 160(sp)
    sd      x21, 168(sp)
    sd      x22, 176(sp)
    sd      x23, 184(sp)
    sd      x24, 192(sp)
    sd      x25, 200(sp)
    sd      x26, 208(sp)
    sd      x27, 216(sp)
    sd      x28, 224(sp)
    sd      x29, 232(sp)
    sd      x30, 240(sp)
    sd      x31, 248(sp)
    csrr    t0, sscratch
    sd      t0, 16(sp)                  # user sp
    csrr    t0, sepc
    sd      t0, TF_SEPC(sp)
    csrw    sscratch, zero
    mv      a0, sp
    la      sp, kstack_top
    call    handle_user_trap            # returns a0 = frame to resume
    # fall through

# user_return(a0 = trap frame): resume U-mode from the frame
user_return:
    ld      t0, TF_SEPC(a0)
    csrw    sepc, t0
    csrw    sscratch, a0
    ld      x1, 8(a0)
    ld      x2, 16(a0)
    ld      x3, 24(a0)
    ld      x4, 32(a0)
    ld      x5, 40(a0)
    ld      x6, 48(a0)
    ld      x7, 56(a0)
    ld      x8, 64(a0)
    ld      x9, 72(a0)
    ld      x11, 88(a0)
    ld      x12, 96(a0)
    ld      x13, 104(a0)
    ld      x14, 112(a0)
    ld      x15, 120(a0)
    ld      x16, 128(a0)
    ld      x17, 136(a0)
    ld      x18, 144(a0)
    ld      x19, 152(a0)
    ld      x20, 160(a0)
    ld      x21, 168(a0)
    ld      x22, 176(a0)
    ld      x23, 184(a0)
    ld      x24, 192(a0)
    ld      x25, 200(a0)
    ld      x26, 208(a0)
    ld      x27, 216(a0)
    ld      x28, 224(a0)
    ld      x29, 232(a0)
    ld      x30, 240(a0)
    ld      x31, 248(a0)
    ld      x10, 80(a0)
    sret

# A trap taken in S-mode. The only expected one is the kernel's own PMP probe
# (see kmain); anything else is a kernel bug and stops the system.
kernel_trap:
    csrrw   sp, sscratch, sp            # back to the kernel stack, sscratch = 0
    addi    sp, sp, -32
    sd      t0, 0(sp)
    sd      t1, 8(sp)
    la      t0, probe_active
    ld      t1, 0(t0)
    beqz    t1, kernel_panic
    sd      zero, 0(t0)
    csrr    t1, scause
    la      t0, probe_cause
    sd      t1, 0(t0)
    csrr    t0, sepc
    addi    t0, t0, 4                   # the probe instruction is 4 bytes
    csrw    sepc, t0
    ld      t0, 0(sp)
    ld      t1, 8(sp)
    addi    sp, sp, 32
    sret

kernel_panic:
    la      a0, msg_panic
    call    k_puts
    csrr    a0, scause
    call    k_puthex
    la      a0, msg_sepc
    call    k_puts
    csrr    a0, sepc
    call    k_puthex
    la      a0, msg_stval
    call    k_puts
    csrr    a0, stval
    call    k_puthex
    li      a0, '\n'
    call    k_putc
    j       system_halt

.section .rodata
msg_panic: .asciz "\n[kernel] PANIC: trap in S-mode, scause "
msg_sepc:  .asciz " sepc "
msg_stval: .asciz " stval "

.section .bss
.balign 16
trap_frame: .space TF_SIZE
.balign 16
kstack:     .space 8192
kstack_top:
